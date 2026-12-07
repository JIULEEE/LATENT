#include "napi_state.h"

#include <algorithm>
#include <fstream>

#include "colourConvert.h"
#include "raw_source.h"
#include "tiff16_reader.h"

namespace latent_napi {
namespace {

// 线性光 -> sRGB 编码，**只用于 UI 预览图**。引擎拿到的永远是上面那份 float：
// 预览若直接截断成 8bit 只会让回放发灰，不会改变实际计算精度。
// 实现放在 colourConvert.h，宿主机单测用同一份（预览与缓冲的对照才有证明力）。
using latent_colour::encode_srgb8;

bool write_preview_rgba8(const std::vector<float>& lin, uint32_t w, uint32_t h,
                         const std::string& path) {
    if (path.empty() || w == 0 || h == 0) return false;
    std::vector<unsigned char> out(size_t(w) * h * 4);
    for (size_t i = 0, n = size_t(w) * h; i < n; ++i) {
        out[i * 4 + 0] = encode_srgb8(lin[i * 3 + 0]);
        out[i * 4 + 1] = encode_srgb8(lin[i * 3 + 1]);
        out[i * 4 + 2] = encode_srgb8(lin[i * 3 + 2]);
        out[i * 4 + 3] = 255;
    }
    std::ofstream f(path, std::ios::binary | std::ios::trunc);
    if (!f) return false;
    f.write(reinterpret_cast<const char*>(out.data()), std::streamsize(out.size()));
    return bool(f);
}

}  // namespace

// ---------------------------------------------------------------------------
// M6 / FR-20 — 16bit 输入
// probeImage(path)                     -> {ok,width,height,channels,bitDepth,
//                                          dynamicRange,compression,photometric,
//                                          predictor,reason}
// prepare(tiffPath, optsJson, logPath) -> {ok,token,width,height,fileBits,
//                                          bufferBits,dynamicRange,gamut,levels,
//                                          scaled,previewPath,trace,reason}
// inspectPrepared(token)               -> {ok,width,height,fileBits,codes,floats}
// releasePrepared(token)               -> {ok}
//
// 为什么要有 `prepare` 这一步：16bit TIFF 必须先由我们自己解码（Image Kit 只
// 认内嵌预览），而解码结果是一份 24MP×3 的 float 缓冲。把它留在这里、只把 token
// 交给 ArkTS，中间就不用再过一次 8bit 打包/拷贝 —— 这正是 FR-20 要省掉的那一步。
// ---------------------------------------------------------------------------
napi_value ProbeImage(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    const std::string path = argc >= 1 ? get_string_arg(env, args[0]) : std::string();
    if (!is_ascii_path(path)) {
        return make_string(env,
            "{\"ok\":false,\"reason\":\"probeImage(path): path must be a non-empty ASCII path\"}");
    }
    latent_tiff16::Info tinfo;
    const latent_tiff16::Status st = latent_tiff16::probe_file(path, &tinfo);
    if (!st.ok) {
        return make_string(env, fmt_string("{\"ok\":false,\"reason\":\"%s\"}",
                                           json_escape(st.reason).c_str()));
    }
    // 16bit TIFF 一律当线性光；8bit 走的是 sRGB 编码值，两者不能混。
    // v0.34.4 / FR-103：16bit 还得**明写** tag 301=identity 才算线性——没有 301 就
    // 按显示参考（sRGB）解，否则一张 16bit sRGB TIFF 会在引擎里被当成线性光。
    const latent_linear::Transfer transfer =
        latent_linear::transfer_of(tinfo.bits_per_sample, tinfo.has_transfer_function,
                                   tinfo.transfer_function);
    const char* dr = transfer == latent_linear::Transfer::kLinear ? "linear" : "sdr8";
    const char* reason = latent_linear::transfer_reason(
        tinfo.bits_per_sample, tinfo.has_transfer_function, tinfo.transfer_function,
        tinfo.has_icc);
    return make_string(env, fmt_string(
        "{\"ok\":true,\"width\":%u,\"height\":%u,\"channels\":%u,\"bitDepth\":%u,"
        "\"dynamicRange\":\"%s\",\"transfer\":\"%s\",\"transferReason\":\"%s\","
        "\"compression\":%u,\"photometric\":%u,\"predictor\":%u,"
        "\"reason\":\"\"}",
        tinfo.width, tinfo.height, unsigned(tinfo.samples_per_pixel),
        unsigned(tinfo.bits_per_sample), dr, latent_linear::transfer_name(transfer),
        json_escape(reason).c_str(), unsigned(tinfo.compression),
        unsigned(tinfo.photometric), unsigned(tinfo.predictor)));
}

napi_value PrepareImage(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc < 3) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"args\",\"error\":\"prepare(tiffPath, optsJson, logPath) requires 3 arguments\"}");
    }
    const std::string path = get_string_arg(env, args[0]);
    const std::string opts = get_string_arg(env, args[1]);
    const std::string log_path = get_string_arg(env, args[2]);
    if (!is_ascii_path(path) || !is_ascii_path(log_path) || path.empty()) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"args\",\"error\":\"tiffPath and logPath must be ASCII paths\"}");
    }
    if (opts.empty() || opts.front() != '{' || !is_ascii_path(opts)) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"args\",\"error\":\"optsJson must be one ASCII line of JSON\"}");
    }

    std::string gamut_name = json_string_field(opts, "inputGamut");
    if (gamut_name.empty()) gamut_name = "srgb";  // 默认 sRGB：显示器侧 TIFF 绝大多数不是广色域
    const latent_colour::Gamut gamut = latent_colour::gamut_from_name(gamut_name);
    uint64_t max_pixels = json_u64(opts.c_str(), "maxPixels");
    if (max_pixels == 0) max_pixels = 24000000;  // 与 ArkTS 的 OPEN_PIXELS_HIGH 同值，UI 会显式传
    const std::string preview_path = json_string_field(opts, "previewPath");

    std::FILE* log = std::fopen(log_path.c_str(), "a");
    const double start = now_ms();
    g_last_log_path = log_path;
    log_line(log, start, "prepare", "start path=%s gamut=%s max_pixels=%llu", path.c_str(),
             latent_colour::gamut_name(gamut), static_cast<unsigned long long>(max_pixels));

    latent_tiff16::Image image;
    const double t_decode0 = now_ms();
    const latent_tiff16::Status st = latent_tiff16::decode_file(path, &image);
    const double decode_ms = now_ms() - t_decode0;
    if (!st.ok) {
        log_line(log, start, "decode", "FAILED in %.1f ms: %s", decode_ms, st.reason.c_str());
        if (log) std::fclose(log);
        return make_string(env,
                           fmt_string("{\"ok\":false,\"stage\":\"decode\",\"decode_ms\":%.1f,"
                                      "\"reason\":\"%s\"}",
                                      decode_ms, json_escape(st.reason).c_str()));
    }

    // 16bit + tag 301(identity) 才是线性光；8bit（以及没写 301 的 16bit）装的是
    // 显示参考的 sRGB 码值，必须先在归一化码值上套 sRGB EOTF（FR-103）。
    const latent_linear::Transfer transfer =
        latent_linear::transfer_of(image.info.bits_per_sample, image.info.has_transfer_function,
                                   image.info.transfer_function);
    const char* transfer_reason =
        latent_linear::transfer_reason(image.info.bits_per_sample,
                                       image.info.has_transfer_function,
                                       image.info.transfer_function, image.info.has_icc);
    const latent_linear::Fidelity fid = latent_linear::measure(image);
    std::vector<float> lin = latent_linear::to_linear_rgb(image, transfer);
    // 保真度必须在换基色**之前**量：矩阵一动，码值就不再等于输入码值了。
    const uint32_t buffer_bits = latent_linear::representable_bits(fid.bit_depth);
    log_line(log, start, "decode",
             "OK %ux%u bits=%u transfer=%s (%s) in %.1f ms levels=%u min=%u max=%u bits_ok=%u",
             image.width(), image.height(), unsigned(image.info.bits_per_sample),
             latent_linear::transfer_name(transfer), transfer_reason, decode_ms,
             fid.distinct_levels, fid.min_code, fid.max_code, buffer_bits);

    const double t_colour0 = now_ms();
    latent_colour::convert_in_place(latent_colour::to_srgb_matrix(gamut), lin.data(),
                                    size_t(image.width()) * image.height());
    const double colour_ms = now_ms() - t_colour0;

    // 超预算才缩，且只缩整数倍：两次不同倍率的缩放会让「平均光」的权重不再均匀。
    uint32_t w = image.width();
    uint32_t h = image.height();
    uint32_t scaled = 1;
    while (uint64_t(w) * h > max_pixels && w >= 2 && h >= 2) {
        latent_linear::box_downscale(&lin, &w, &h, 2);
        scaled *= 2;
    }
    const double t_preview0 = now_ms();
    const bool preview_ok =
        preview_path.empty() ? false : write_preview_rgba8(lin, w, h, preview_path);
    log_line(log, start, "colour", "gamut=%s -> linear sRGB in %.1f ms; scaled=%u -> %ux%u; preview=%s %.1f ms",
             latent_colour::gamut_name(gamut), colour_ms, scaled, w, h,
             preview_ok ? "ok" : "skip", now_ms() - t_preview0);

    PreparedSlot slot;
    slot.width = w;
    slot.height = h;
    slot.file_bits = image.info.bits_per_sample;
    slot.gamut = latent_colour::gamut_name(gamut);
    slot.fidelity = fid;
    slot.rgb = std::move(lin);

    // 探针：把缓冲里前 4 个像素的码值/浮点原样带出去，宿主据此自证没有 /255。
    std::string trace_codes;
    std::string trace_floats;
    const size_t probe_n = std::min<size_t>(12, slot.rgb.size());
    for (size_t i = 0; i < probe_n; ++i) {
        if (i) {
            trace_codes += ",";
            trace_floats += ",";
        }
        trace_codes += std::to_string(latent_linear::unit_to_code(slot.rgb[i], 16));
        trace_floats += fmt_string("%.9f", double(slot.rgb[i]));
    }

    std::lock_guard<std::mutex> lock(g_mu);
    const std::string token = std::to_string(++g_next_token);
    g_prepared[token] = std::move(slot);
    log_line(log, start, "prepare", "OK token=%s in %.1f ms", token.c_str(), now_ms() - start);
    if (log) std::fclose(log);

    return make_string(env, fmt_string(
        "{\"ok\":true,\"token\":\"%s\",\"width\":%u,\"height\":%u,\"fileBits\":%u,"
        "\"bufferBits\":%u,\"dynamicRange\":\"%s\",\"transfer\":\"%s\","
        "\"transferReason\":\"%s\",\"gamut\":\"%s\",\"levels\":%u,"
        "\"scaled\":%u,\"previewPath\":\"%s\",\"previewBytes\":%u,"
        "\"trace\":{\"codes\":[%s],\"floats\":[%s]},\"reason\":\"\"}",
        token.c_str(), w, h, unsigned(image.info.bits_per_sample), buffer_bits,
        image.info.bits_per_sample >= 16 ? "linear" : "sdr8",
        latent_linear::transfer_name(transfer), json_escape(transfer_reason).c_str(),
        latent_colour::gamut_name(gamut), fid.distinct_levels, scaled,
        json_escape(preview_path).c_str(), preview_ok ? unsigned(size_t(w) * h * 4) : 0u,
        trace_codes.c_str(), trace_floats.c_str()));
}

// ---------------------------------------------------------------------------
// FR-20b / M7：RAW（DNG/CR2/CR3/NEF/ARW/RAF/ORF/RW2）
//
// probeRaw(path)                        -> 只读头部，<50ms，导入前判断能不能解
// prepareRaw(path, optsJson, logPath)   -> 解码 + 降采样 + 预览，产出与 `prepare` 同形状的 token
//
// 为什么单独两个函数而不改 `prepare`：`prepare` 的入参是一份已经解好的 16bit 缓冲语义
// （TIFF 由我们自己解），而 RAW 要走 LibRaw 的 open_file；混在一起就得在 `prepare` 里按
// 扩展名分支，一个函数的契约会变成两套。两条路最后都落到同一个 `PreparedSlot`，所以
// `openSessionLinear` / `inspectPrepared` / `releasePrepared` 一个字都不用改。
// ---------------------------------------------------------------------------
napi_value ProbeRaw(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    const std::string path = argc >= 1 ? get_string_arg(env, args[0]) : std::string();
    if (!is_ascii_path(path)) {
        return make_string(env,
            "{\"ok\":false,\"reason\":\"probeRaw(path): path must be a non-empty ASCII path\"}");
    }
    latent_raw::ProbeInfo rinfo;
    const latent_raw::Status st = latent_raw::probe(path, rinfo);
    if (!st.ok) {
        // 打不开也要把预判字段带出去：有损 DNG 在 open_file 失败时压缩值仍是
        // 一手证据，UI 才能直接给「换相机 DNG / TIFF」，不用解析英文错误串。
        return make_string(env, fmt_string(
            "{\"ok\":false,\"reason\":\"%s\",\"compression\":%u,"
            "\"dngVersion\":\"%u.%u.%u.%u\",\"lossyDng\":%s,\"xtrans\":%s}",
            json_escape(st.reason).c_str(), unsigned(rinfo.compression),
            unsigned((rinfo.dng_version >> 24) & 0xff), unsigned((rinfo.dng_version >> 16) & 0xff),
            unsigned((rinfo.dng_version >> 8) & 0xff), unsigned(rinfo.dng_version & 0xff),
            rinfo.lossy_dng ? "true" : "false", rinfo.xtrans ? "true" : "false"));
    }
    // cfa 同时给数字（0..3，稳定接口）和串（人读）。-1 = 非 2x2 Bayer（X-Trans / 线性 DNG），
    // 这时仍然可以解，只是 UI 不该说“RGGB”。xtrans 单独再给一个布尔：cfa=-1 还包含
    // 线性 DNG / 未知排列，不能拿它当 X-Trans 的判据。compression/dngVersion 是
    // probe 直接读 IFD 得到的一手证据（有损 DNG 的 34892 就写在这里）。
    return make_string(env, fmt_string(
        "{\"ok\":true,\"width\":%u,\"height\":%u,\"rawWidth\":%u,\"rawHeight\":%u,"
        "\"bitDepth\":%u,\"cfa\":%d,\"cfaPattern\":\"%s\",\"xtrans\":%s,"
        "\"whiteLevel\":%u,\"blackLevel\":%u,\"make\":\"%s\",\"model\":\"%s\","
        "\"decoder\":\"%s\",\"libraw\":\"%s\",\"compression\":%u,"
        "\"dngVersion\":\"%u.%u.%u.%u\",\"lossyDng\":%s,\"reason\":\"\"}",
        rinfo.width, rinfo.height, rinfo.raw_width, rinfo.raw_height, rinfo.bits, rinfo.cfa,
        latent_raw::cfa_name(rinfo.cfa), rinfo.xtrans ? "true" : "false",
        rinfo.white_level, rinfo.black_level,
        json_escape(rinfo.make).c_str(), json_escape(rinfo.model).c_str(),
        json_escape(rinfo.decoder).c_str(), json_escape(rinfo.libraw_version).c_str(),
        unsigned(rinfo.compression), unsigned((rinfo.dng_version >> 24) & 0xff),
        unsigned((rinfo.dng_version >> 16) & 0xff), unsigned((rinfo.dng_version >> 8) & 0xff),
        unsigned(rinfo.dng_version & 0xff), rinfo.lossy_dng ? "true" : "false"));
}

napi_value PrepareRaw(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc < 3) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"args\",\"error\":\"prepareRaw(rawPath, optsJson, logPath) requires 3 arguments\"}");
    }
    const std::string path = get_string_arg(env, args[0]);
    const std::string opts = get_string_arg(env, args[1]);
    const std::string log_path = get_string_arg(env, args[2]);
    if (!is_ascii_path(path) || !is_ascii_path(log_path) || path.empty()) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"args\",\"error\":\"rawPath and logPath must be ASCII paths\"}");
    }
    if (opts.empty() || opts.front() != '{' || !is_ascii_path(opts)) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"args\",\"error\":\"optsJson must be one ASCII line of JSON\"}");
    }

    latent_raw::Options ropts;
    const uint64_t max_pixels = json_u64(opts.c_str(), "maxPixels");
    if (max_pixels != 0) ropts.max_pixels = max_pixels;  // 0 = 保留默认 24MP
    // v0.34.4 / FR-103：半尺寸不再靠 `opts.find("\"allowHalfSize\":false")` 子串猜。
    // 传 "force" / "off" 才是显式要求，其余（含缺省）都是 "auto"：按 maxPixels 预算自判。
    std::string half_mode = json_string_field(opts, "halfSize");
    if (half_mode == "force") {
        ropts.half_size = latent_raw::HalfSize::kForce;
    } else if (half_mode == "off") {
        ropts.half_size = latent_raw::HalfSize::kOff;
    } else {
        if (!half_mode.empty() && half_mode != "auto") {
            half_mode = "auto";  // 拼错就当 auto，不让一个 typo 把 45MP 变成全解
        }
        half_mode = "auto";
        ropts.half_size = latent_raw::HalfSize::kAuto;
    }
    const std::string preview_path = json_string_field(opts, "previewPath");
    // G9：RAW 解码白平衡。缺省（键不存在 / wbTemp=0）保持 use_camera_wb=1，旧结果不变。
    // 范围由 native 的 wb_user_mul() 再夹一次；日志里记原始请求值，便于排查 UI 传错。
    const uint64_t wb_temp_request = json_u64(opts.c_str(), "\"wbTemp\"");
    const double wb_tint_request = json_number(opts.c_str(), "\"wbTint\"");
    ropts.wb_temp = static_cast<uint32_t>(wb_temp_request);
    ropts.wb_tint = static_cast<float>(wb_tint_request);
    // RAW 一定是线性 sRGB（LibRaw output_color=1 + gamm=(1,1)），传别的基色只可能是调用方
    // 搞错了，忽略并记一行日志，不去做一个没有意义的矩阵乘法。
    std::string gamut_name = json_string_field(opts, "inputGamut");
    if (gamut_name.empty()) gamut_name = "linear";

    std::FILE* log = std::fopen(log_path.c_str(), "a");
    const double start = now_ms();
    g_last_log_path = log_path;
    log_line(log, start, "prepareRaw",
             "start path=%s gamut=%s max_pixels=%llu half_size=%s wb_temp=%llu wb_tint=%.1f",
             path.c_str(), gamut_name.c_str(), static_cast<unsigned long long>(ropts.max_pixels),
             half_mode.c_str(), static_cast<unsigned long long>(wb_temp_request),
             wb_tint_request);
    if (gamut_name != "linear") {
        log_line(log, start, "prepareRaw", "ignoring inputGamut=%s (RAW output is linear sRGB)",
                 gamut_name.c_str());
    }

    latent_raw::Image image;
    const latent_raw::Status st = latent_raw::decode(path, ropts, image);
    if (!st.ok) {
        log_line(log, start, "decode", "FAILED in %.1f ms: %s", now_ms() - start, st.reason.c_str());
        if (log) std::fclose(log);
        return make_string(env,
                           fmt_string("{\"ok\":false,\"stage\":\"decode\",\"decode_ms\":%.1f,"
                                      "\"reason\":\"%s\"}",
                                      now_ms() - start, json_escape(st.reason).c_str()));
    }
    const latent_linear::Fidelity fid = image.fidelity;
    std::vector<float> lin = std::move(image.rgb);
    const uint32_t buffer_bits = latent_linear::representable_bits(fid.bit_depth);
    log_line(log, start, "decode",
             "OK %ux%u scale=%u bits=%u/16 levels=%u min=%u max=%u bits_ok=%u "
             "open=%.1f unpack=%.1f process=%.1f convert=%.1f ms",
             image.width, image.height, image.scale, unsigned(image.source_bits),
             fid.distinct_levels, unsigned(fid.min_code), unsigned(fid.max_code), buffer_bits,
             image.open_ms,
             image.unpack_ms, image.process_ms, image.convert_ms);

    uint32_t w = image.width;
    uint32_t h = image.height;
    uint32_t scaled = 1;
    while (uint64_t(w) * h > ropts.max_pixels && w >= 2 && h >= 2) {
        latent_linear::box_downscale(&lin, &w, &h, 2);
        scaled *= 2;
    }
    const double t_preview0 = now_ms();
    const bool preview_ok =
        preview_path.empty() ? false : write_preview_rgba8(lin, w, h, preview_path);
    log_line(log, start, "preview", "scaled=%u -> %ux%u; preview=%s %.1f ms", scaled, w, h,
             preview_ok ? "ok" : "skip", now_ms() - t_preview0);

    PreparedSlot slot;
    slot.width = w;
    slot.height = h;
    // fileBits 报**传感器**位深（12/14），bufferBits 报 16：两个数不能混成一个。
    slot.file_bits = static_cast<uint16_t>(image.source_bits);
    slot.gamut = "linear";
    slot.fidelity = fid;
    slot.rgb = std::move(lin);

    std::string trace_codes;
    std::string trace_floats;
    const size_t probe_n = std::min<size_t>(12, slot.rgb.size());
    for (size_t i = 0; i < probe_n; ++i) {
        if (i) {
            trace_codes += ",";
            trace_floats += ",";
        }
        trace_codes += std::to_string(latent_linear::unit_to_code(slot.rgb[i], 16));
        trace_floats += fmt_string("%.9f", double(slot.rgb[i]));
    }

    std::lock_guard<std::mutex> lock(g_mu);
    const std::string token = std::to_string(++g_next_token);
    g_prepared[token] = std::move(slot);
    log_line(log, start, "prepareRaw", "OK token=%s in %.1f ms", token.c_str(), now_ms() - start);
    if (log) std::fclose(log);

    return make_string(env, fmt_string(
        "{\"ok\":true,\"token\":\"%s\",\"width\":%u,\"height\":%u,\"fileBits\":%u,"
        "\"bufferBits\":%u,\"dynamicRange\":\"linear\",\"gamut\":\"linear\",\"levels\":%u,"
        "\"scaled\":%u,\"halfSize\":%u,\"halfSizeMode\":\"%s\",\"previewPath\":\"%s\",\"previewBytes\":%u,"
        "\"wbTemp\":%llu,\"wbTint\":%.1f,"
        "\"trace\":{\"codes\":[%s],\"floats\":[%s]},\"reason\":\"\"}",
        token.c_str(), w, h, unsigned(image.source_bits), buffer_bits, fid.distinct_levels,
        scaled, image.scale > 1 ? 1u : 0u, half_mode.c_str(), json_escape(preview_path).c_str(),
        preview_ok ? unsigned(size_t(w) * h * 4) : 0u,
        static_cast<unsigned long long>(wb_temp_request), wb_tint_request,
        trace_codes.c_str(), trace_floats.c_str()));
}

napi_value InspectPrepared(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    const std::string token = argc >= 1 ? get_string_arg(env, args[0]) : std::string();
    std::lock_guard<std::mutex> lock(g_mu);
    const auto it = g_prepared.find(token);
    if (token.empty() || it == g_prepared.end()) {
        return make_string(env, fmt_string("{\"ok\":false,\"reason\":\"prepared token %s not found\"}",
                                           json_escape(token).c_str()));
    }
    const PreparedSlot& slot = it->second;
    std::string codes;
    std::string floats;
    const size_t n = std::min<size_t>(12, slot.rgb.size());
    for (size_t i = 0; i < n; ++i) {
        if (i) {
            codes += ",";
            floats += ",";
        }
        codes += std::to_string(latent_linear::unit_to_code(slot.rgb[i], 16));
        floats += fmt_string("%.9f", double(slot.rgb[i]));
    }
    return make_string(env, fmt_string(
        "{\"ok\":true,\"width\":%u,\"height\":%u,\"fileBits\":%u,\"bufferBits\":%u,"
        "\"gamut\":\"%s\",\"levels\":%u,\"codes\":[%s],\"floats\":[%s]}",
        slot.width, slot.height, unsigned(slot.file_bits),
        latent_linear::representable_bits(16), slot.gamut.c_str(), slot.fidelity.distinct_levels,
        codes.c_str(), floats.c_str()));
}

napi_value ReleasePrepared(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    const std::string token = argc >= 1 ? get_string_arg(env, args[0]) : std::string();
    std::lock_guard<std::mutex> lock(g_mu);
    const size_t erased = g_prepared.erase(token);
    return make_string(env, fmt_string("{\"ok\":%s}", erased ? "true" : "false"));
}

}  // namespace latent_napi
