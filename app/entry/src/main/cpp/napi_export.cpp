#include "napi_state.h"

#include <cstring>
#include <fstream>

#include "di_writer.h"
// G7：线性 DNG（Adobe DNG 1.4 / LinearRaw）。同样是纯头文件，宿主测试直接 include。
#include "dng_writer.h"
#include "jpeg_writer.h"

namespace latent_napi {
namespace {

// 可选的元数据：`make|model|software|description|date_time|exposure|fnum|iso|focal|lens`
// （v0.33.0 起前 5 段；v0.49.0 追加源图参数 5 段，旧调用少传的段按空串处理）。
// 用竖线而不是 JSON：定长字段不需要解析器，而 NAPI 边界上少一个 JSON 依赖就少
// 一处能崩的地方（描述里不可能出现 `|`，日期/品牌名都是我们自己的字面量）。
bool parse_di_meta(const std::string& packed, latent_di::Meta* meta) {
    if (packed.empty()) return false;
    std::string* slots[10] = {&meta->make, &meta->model, &meta->software, &meta->description,
                              &meta->date_time, &meta->exposure_time, &meta->f_number,
                              &meta->iso, &meta->focal_length, &meta->lens_model};
    size_t at = 0;
    for (int i = 0; i < 10 && at <= packed.size(); ++i) {
        const size_t bar = packed.find('|', at);
        const size_t end = bar == std::string::npos ? packed.size() : bar;
        *slots[i] = packed.substr(at, end - at);
        at = end + 1;
    }
    return !meta->date_time.empty();
}

}  // namespace

// ---------------------------------------------------------------------------
// FR-15 / M5: the Digital Intermediate (16-bit TIFF), Linear DNG (G7),
// .cube LUT, and 4:4:4 JPEG export.
// ---------------------------------------------------------------------------

// 导出 JPEG（4:4:4）：入参是 RGBA8 的 ArrayBuffer，出参是编码后的 JPEG 字节。
// 唯一一个不返回 JSON 字符串的入口 —— 20 MB 的字节流走 base64 要多搬两遍；
// 失败时用 `napi_throw_error` 抛，ArkTS 侧 try/catch 接住后回落系统 ImagePacker。
// 可选第 5/6 参：ICC profile 字节、TIFF 块（编码器补 "Exif\0\0"）——
// 两段都在编码时写进段链，不再回 ArkTS 二次拼段。
napi_value EncodeJpeg444(napi_env env, napi_callback_info info) {
    size_t argc = 6;
    napi_value args[6] = {nullptr, nullptr, nullptr, nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc < 4) {
        napi_throw_error(env, "4441", "encodeJpeg444(buffer, width, height, quality, icc?, exif?)");
        return nullptr;
    }
    napi_valuetype type = napi_undefined;
    napi_typeof(env, args[0], &type);
    if (type != napi_object) {
        napi_throw_error(env, "4442", "buffer must be an ArrayBuffer of RGBA8 pixels");
        return nullptr;
    }
    void* data = nullptr;
    size_t length = 0;
    if (napi_get_arraybuffer_info(env, args[0], &data, &length) != napi_ok || data == nullptr) {
        napi_throw_error(env, "4443", "buffer is detached");
        return nullptr;
    }
    int32_t width = 0;
    int32_t height = 0;
    int32_t quality = 0;
    napi_get_value_int32(env, args[1], &width);
    napi_get_value_int32(env, args[2], &height);
    napi_get_value_int32(env, args[3], &quality);
    if (width <= 0 || height <= 0) {
        napi_throw_error(env, "4444", "width/height must be positive");
        return nullptr;
    }
    const size_t need = static_cast<size_t>(width) * static_cast<size_t>(height) * 4;
    if (length < need) {
        napi_throw_error(env, "4445", "buffer is smaller than width*height*4");
        return nullptr;
    }
    // 可选段：undefined / null 视为不写。
    auto optional_buffer = [&env](napi_value v, const char* what, const uint8_t** out,
                                  size_t* out_size) -> bool {
        napi_valuetype t = napi_undefined;
        napi_typeof(env, v, &t);
        if (t == napi_undefined || t == napi_null) {
            return true;
        }
        if (t != napi_object) {
            napi_throw_error(env, "4448", what);
            return false;
        }
        void* buf_data = nullptr;
        size_t n = 0;
        if (napi_get_arraybuffer_info(env, v, &buf_data, &n) != napi_ok || (buf_data == nullptr && n > 0)) {
            napi_throw_error(env, "4449", "optional metadata buffer is detached");
            return false;
        }
        *out = static_cast<const uint8_t*>(buf_data);
        *out_size = n;
        return true;
    };
    const uint8_t* icc = nullptr;
    size_t icc_size = 0;
    const uint8_t* exif = nullptr;
    size_t exif_size = 0;
    if (!optional_buffer(args[4], "icc must be an ArrayBuffer", &icc, &icc_size)) {
        return nullptr;
    }
    if (!optional_buffer(args[5], "exif must be an ArrayBuffer containing a TIFF block", &exif,
                         &exif_size)) {
        return nullptr;
    }
    const latent_jpeg::Result result = latent_jpeg::encode_rgba8_444(
        static_cast<const uint8_t*>(data), width, height, quality, icc, icc_size, exif, exif_size);
    if (!result.ok) {
        napi_throw_error(env, "4446", result.error.c_str());
        return nullptr;
    }
    napi_value out = nullptr;
    void* out_data = nullptr;
    if (napi_create_arraybuffer(env, result.bytes.size(), &out_data, &out) != napi_ok) {
        napi_throw_error(env, "4447", "out of memory");
        return nullptr;
    }
    std::memcpy(out_data, result.bytes.data(), result.bytes.size());
    return out;
}

napi_value RenderDI(napi_env env, napi_callback_info info) {
    size_t argc = 5;
    napi_value args[5] = {nullptr, nullptr, nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc < 3) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"args\",\"error\":\"renderDI(token, tiffPath, logPath[, meta[, tagging]])\"}");
    }
    const std::string token = get_string_arg(env, args[0]);
    const std::string tiff_path = get_string_arg(env, args[1]);
    const std::string log_path = get_string_arg(env, args[2]);
    latent_di::Meta meta;
    const bool has_meta = argc >= 4 ? parse_di_meta(get_string_arg(env, args[3]), &meta) : false;
    if (!is_ascii_path(tiff_path) || !is_ascii_path(log_path)) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"args\",\"error\":\"tiffPath/logPath must be ASCII\"}");
    }
    // 可选的输出语义（v0.34.4 / FR-103）：`srgb` 写出 v0.33.0 的显示参考字节
    // （ColorSpace=1、无 tag 301），其余（含缺省）写线性 DI（tag 301=identity、
    // ColorSpace=0xFFFF）。不是 JSON，理由同上：两个定长字段不值得一个解析器。
    latent_di::Tagging tagging = latent_di::Tagging::kLinearDi;
    if (argc >= 5 && get_string_arg(env, args[4]) == "srgb") {
        tagging = latent_di::Tagging::kSrgbLegacy;
    }

    std::lock_guard<std::mutex> lock(g_mu);
    auto it = g_sessions.find(token);
    if (it == g_sessions.end()) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"session\",\"error\":\"unknown session token\"}");
    }

    std::FILE* log = std::fopen(log_path.c_str(), "a");
    const double start = now_ms();
    g_last_log_path = log_path;
    log_line(log, start, "renderDI", "token=%s out=%s tagging=%s", token.c_str(),
             tiff_path.c_str(), tagging == latent_di::Tagging::kLinearDi ? "linear" : "srgb");

    spk_result result{};
    char* out_json = nullptr;
    const double t0 = now_ms();
    const spk_status st = spk_render_digital_intermediate(it->second.session, &result, &out_json);
    const double render_ms = now_ms() - t0;
    if (st != SPK_OK) {
        const std::string error = engine_error(g_engine);
        if (out_json) spk_string_free(out_json);
        log_line(log, start, "renderDI", "FAILED status=%d in %.1f ms: %s", int(st), render_ms,
                 error.c_str());
        if (log) std::fclose(log);
        return make_string(env, "{\"ok\":false,\"stage\":\"digital_intermediate\",\"status\":" +
                                    std::to_string(int(st)) + ",\"error\":\"" + json_escape(error) +
                                    "\"}");
    }
    const std::string engine_reply = out_json ? out_json : "{}";
    if (out_json) spk_string_free(out_json);

    const double t_write0 = now_ms();
    uint64_t bytes = 0;
    double mean_code[3] = {0.0, 0.0, 0.0};
    const bool wrote = latent_di::write_tiff16(result.rgba16, result.width, result.height,
                                               result.row_stride_px, tiff_path, &bytes, mean_code,
                                               has_meta ? &meta : nullptr, tagging);
    const double write_ms = now_ms() - t_write0;
    const uint32_t rw = result.width;
    const uint32_t rh = result.height;
    spk_result_free(&result);

    // The mean code is the cheapest proof the file holds Cineon codes rather
    // than a display image: the film base lands on code 95 (95/1023 * 65535 =
    // 6086), so a frame whose mean sits near 0.09..0.5 is a DI, and one near
    // 0.8 would mean the encode never ran.
    log_line(log, start, "renderDI", "%s %ux%u engine %.1f ms write %.1f ms bytes=%llu "
             "mean_code=%.4f,%.4f,%.4f encoding=%s",
             wrote ? "OK" : "WRITE FAILED", rw, rh, render_ms, write_ms,
             static_cast<unsigned long long>(bytes), mean_code[0], mean_code[1], mean_code[2],
             engine_reply.c_str());
    if (log) std::fclose(log);
    if (!wrote) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"tiff\",\"error\":\"rgba16 was empty or the TIFF could not be written\"}");
    }

    return make_string(env, fmt_string(
        "{\"ok\":true,\"width\":%u,\"height\":%u,\"bytes\":%llu,\"path\":\"%s\","
        "\"elapsed_ms\":%.1f,\"mean_code\":[%.5f,%.5f,%.5f],\"tagging\":\"%s\",\"engine\":%s}",
        rw, rh, static_cast<unsigned long long>(bytes), json_escape(tiff_path).c_str(),
        render_ms, mean_code[0], mean_code[1], mean_code[2],
        tagging == latent_di::Tagging::kLinearDi ? "linear" : "srgb", engine_reply.c_str()));
}

// exportDng(token, dngPath, logPath[, meta[, mode]]) -> JSON.
//
// G7：把会话负片渲成 DI 帧，再落成**线性** DNG。像素来源与 renderDI 完全相同
// （`spk_render_digital_intermediate` 的 rgba16），区别只在落盘器：
//   * DNG 是 LinearRaw，必须装线性光，所以写盘前用 Cineon 的精确反函数解码
//     （`dng_writer.h` / `core/digital_intermediate.hpp:56`），不做 sRGB 编码；
//   * 16bit、未压缩、3 通道、RowsPerStrip=64 流式写（24 MP 峰值只多一个 2.3 MB 条带）。
// `mode` 缺省 `linear`（生产路径）；`code` 把 Cineon 码原样装进 DNG，仅供对照/排查。
napi_value ExportDng(napi_env env, napi_callback_info info) {
    size_t argc = 5;
    napi_value args[5] = {nullptr, nullptr, nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc < 3) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"args\",\"error\":\"exportDng(token, dngPath, logPath[, meta[, mode]])\"}");
    }
    const std::string token = get_string_arg(env, args[0]);
    const std::string dng_path = get_string_arg(env, args[1]);
    const std::string log_path = get_string_arg(env, args[2]);
    // 与 RenderDI 同一套 10 段竖线格式（make|model|software|description|date_time|…）。
    latent_di::Meta meta;
    const bool has_meta = argc >= 4 ? parse_di_meta(get_string_arg(env, args[3]), &meta) : false;
    if (!is_ascii_path(dng_path) || !is_ascii_path(log_path)) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"args\",\"error\":\"dngPath/logPath must be ASCII\"}");
    }
    latent_dng::Options opt;
    opt.decode_cineon = true;
    if (argc >= 5 && get_string_arg(env, args[4]) == "code") {
        opt.decode_cineon = false;
    }

    std::lock_guard<std::mutex> lock(g_mu);
    auto it = g_sessions.find(token);
    if (it == g_sessions.end()) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"session\",\"error\":\"unknown session token\"}");
    }

    std::FILE* log = std::fopen(log_path.c_str(), "a");
    const double start = now_ms();
    g_last_log_path = log_path;
    log_line(log, start, "exportDng", "token=%s out=%s mode=%s", token.c_str(),
             dng_path.c_str(), opt.decode_cineon ? "linear" : "code");

    spk_result result{};
    char* out_json = nullptr;
    const double t0 = now_ms();
    const spk_status st = spk_render_digital_intermediate(it->second.session, &result, &out_json);
    const double render_ms = now_ms() - t0;
    if (st != SPK_OK) {
        const std::string error = engine_error(g_engine);
        if (out_json) spk_string_free(out_json);
        log_line(log, start, "exportDng", "FAILED status=%d in %.1f ms: %s", int(st), render_ms,
                 error.c_str());
        if (log) std::fclose(log);
        return make_string(env, "{\"ok\":false,\"stage\":\"digital_intermediate\",\"status\":" +
                                    std::to_string(int(st)) + ",\"error\":\"" + json_escape(error) +
                                    "\"}");
    }
    const std::string engine_reply = out_json ? out_json : "{}";
    if (out_json) spk_string_free(out_json);

    const double t_write0 = now_ms();
    uint64_t bytes = 0;
    double mean_code[3] = {0.0, 0.0, 0.0};
    std::string write_error;
    std::string dng_log;
    const bool wrote = latent_dng::write_dng16(
        result.rgba16, result.width, result.height, int32_t(result.row_stride_px), dng_path, &bytes,
        mean_code, has_meta ? &meta : nullptr, opt, &write_error, &dng_log);
    const double write_ms = now_ms() - t_write0;
    const uint32_t rw = result.width;
    const uint32_t rh = result.height;
    spk_result_free(&result);

    log_line(log, start, "exportDng",
             "%s %ux%u engine %.1f ms write %.1f ms %s mean_code=%.4f,%.4f,%.4f encoding=%s",
             wrote ? "OK" : "WRITE FAILED", rw, rh, render_ms, write_ms,
             dng_log.empty() ? write_error.c_str() : dng_log.c_str(), mean_code[0], mean_code[1],
             mean_code[2], engine_reply.c_str());
    if (log) std::fclose(log);
    if (!wrote) {
        return make_string(env, "{\"ok\":false,\"stage\":\"dng\",\"error\":\"" +
                                    json_escape(write_error.empty() ? "DNG could not be written"
                                                                    : write_error) +
                                    "\"}");
    }

    return make_string(env, fmt_string(
        "{\"ok\":true,\"width\":%u,\"height\":%u,\"bytes\":%llu,\"path\":\"%s\","
        "\"elapsed_ms\":%.1f,\"mean_code\":[%.5f,%.5f,%.5f],\"linear\":%s,\"mode\":\"%s\","
        "\"log\":\"%s\",\"engine\":%s}",
        rw, rh, static_cast<unsigned long long>(bytes), json_escape(dng_path).c_str(), render_ms,
        mean_code[0], mean_code[1], mean_code[2], opt.decode_cineon ? "true" : "false",
        opt.decode_cineon ? "linear" : "code", json_escape(dng_log).c_str(),
        engine_reply.c_str()));
}

// exportCube(printStock, cubePath) -> JSON.
//
// The 33^3 table the engine already bakes and validates (设计文档 §3.5), not
// a re-render of 33^3 grid points and not a recomputation in ArkTS: the table
// IS the engine's own print+scan answer for that stock, so it cannot disagree
// with the preview, and it needs no grid-point-through-a-spatial-pipeline
// trick that grain/glare would poison.
napi_value ExportCube(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc < 2) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"args\",\"error\":\"exportCube(printStock, cubePath)\"}");
    }
    const std::string stock = get_string_arg(env, args[0]);
    const std::string cube_path = get_string_arg(env, args[1]);
    if (stock.empty() || !is_ascii_path(cube_path)) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"args\",\"error\":\"printStock must be non-empty and cubePath ASCII\"}");
    }

    std::lock_guard<std::mutex> lock(g_mu);
    if (g_engine == nullptr) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"engine\",\"error\":\"engine not initialised\"}");
    }
    const float* table = nullptr;
    uint32_t size = 0;
    const spk_status st = spk_print_lut_table(g_engine, stock.c_str(), &table, &size);
    if (st != SPK_OK || table == nullptr || size == 0) {
        const std::string error = engine_error(g_engine);
        return make_string(env, "{\"ok\":false,\"stage\":\"print_lut_table\",\"status\":" +
                                    std::to_string(int(st)) + ",\"error\":\"" + json_escape(error) +
                                    "\"}");
    }
    const std::string text = latent_di::cube_text(table, size, stock);
    std::ofstream file(cube_path, std::ios::binary | std::ios::trunc);
    if (!file) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"io\",\"error\":\"cannot open the .cube for writing\"}");
    }
    file.write(text.data(), std::streamsize(text.size()));
    file.close();
    if (!file) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"io\",\"error\":\".cube write failed\"}");
    }
    // The first grid point is in the reply on purpose: the acceptance check
    // compares it against the engine's own reading (spk_print_lut_table[0]).
    return make_string(env, fmt_string(
        "{\"ok\":true,\"stock\":\"%s\",\"size\":%u,\"bytes\":%llu,\"path\":\"%s\","
        "\"first\":[%.6f,%.6f,%.6f]}",
        json_escape(stock).c_str(), size, static_cast<unsigned long long>(text.size()),
        json_escape(cube_path).c_str(), double(table[0]), double(table[1]), double(table[2])));
}

}  // namespace latent_napi
