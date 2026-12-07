#include "napi_state.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <fstream>

// `validate_delta` is not on the C surface. The preflight below calls the same
// function `spk_set_params` calls, so a bad key is rejected before the engine's
// parameter tree is touched (设计文档 01 §3.5).
#include "core/json.hpp"
#include "core/params.hpp"
// FR-104：调色层（6 支滑杆）。插在 16bit→8bit 那一趟里，纯头文件、宿主可跑
// （A1 的逐字节断言在 engine-ohos/tests/grade_kernel/ 里直接 include 它）。
#include "grade_kernel.h"
// v0.47.4：sRGB EOTF 查表 + 分带并行（真机 convert 1651 ms → 见 设计文档 123）
#include "srgb_lut.h"

namespace latent_napi {
namespace {

// 调色数组：temperature, tint, contrast, brightness, saturation, vibrance（必填 6 个），
// 后面可选 black_point, white_point, vignette, vignette_mid（v0.59.13 / G6），
// 再可选 highlights, shadows（v0.59.16 / G6），
// 再可选 4 区平衡 12 个（v0.59.17 / G6：hue, sat, lum × master/shadows/midtones/highlights）。
// 缺参数 / 不是数组 / 不足 6 个数 = 中性（老调用方一个都不用改）；6…9 / 10…11 / 12…23 个数 = 缺失键中性。
// ★ 不写进 `spk_set_params`：引擎没有这些键，upstream 也不许改（FR-104③）。
bool read_grade(napi_env env, napi_value arg, latent_grade::Grade* out) {
    *out = latent_grade::Grade();
    if (arg == nullptr) return false;
    bool is_array = false;
    if (napi_is_array(env, arg, &is_array) != napi_ok || !is_array) return false;
    uint32_t n = 0;
    napi_get_array_length(env, arg, &n);
    if (n < 6) return false;
    // v0.59.13 / G6：从「恰好 6 个」扩成「至少 6 个，可选 10 个」；
    // v0.59.16 再扩到可选 12 个（下标 10/11 = highlights, shadows）；
    // v0.59.17 再扩到可选 24 个（下标 12…23 = 4 区平衡，顺序 master/shadows/midtones/highlights）。
    // 下标 6…9 是 black_point, white_point, vignette, vignette_mid（= `GRADE_KEYS` 的尾巴）。
    // 只传 6 / 10 / 12 个数的旧调用方一个字节都不变（多出的键保持中性），
    // 所以 `render` / `regrade` / `gradeRgba8` 的签名不用动。
    const uint32_t take = latent_grade::grade_take(n);
    double v[24] = {};
    v[9] = 50.0;  // vignette_mid 的中性是 50，不是 0
    for (uint32_t i = 0; i < take; ++i) {
        napi_value item = nullptr;
        napi_valuetype type = napi_undefined;
        if (napi_get_element(env, arg, i, &item) != napi_ok || item == nullptr) return false;
        napi_typeof(env, item, &type);
        if (type != napi_number) return false;
        napi_get_value_double(env, item, &v[i]);
        if (!(v[i] > -1e9 && v[i] < 1e9)) v[i] = 0.0;  // NaN / inf 一律当中性
    }
    out->temperature = v[0];
    out->tint = v[1];
    out->contrast = v[2];
    out->brightness = v[3];
    out->saturation = v[4];
    out->vibrance = v[5];
    if (take >= 10u) {
        // 量纲在这里再夹一次（NAPI 是公共边界，不能只靠 ArkTS 夹）。
        out->black_point = std::clamp(v[6], 0.0, 50.0);
        out->white_point = std::clamp(v[7], 0.0, 50.0);
        out->vignette = std::clamp(v[8], -100.0, 100.0);
        out->vignette_mid = std::clamp(v[9], 0.0, 100.0);
    }
    if (take >= 12u) {
        // v0.59.16 / G6：高光 / 阴影（−100…100，0 = 中性）。
        out->highlights = std::clamp(v[10], -100.0, 100.0);
        out->shadows = std::clamp(v[11], -100.0, 100.0);
    }
    if (take >= 24u) {
        // v0.59.17 / G6：4 区色彩平衡（色相 0…360 / 饱和 0…100 / 明暗 −100…100）。
        for (int z = 0; z < 4; ++z) {
            out->balance_hue[z] = std::clamp(v[12 + z * 3 + 0], 0.0, 360.0);
            out->balance_sat[z] = std::clamp(v[12 + z * 3 + 1], 0.0, 100.0);
            out->balance_lum[z] = std::clamp(v[12 + z * 3 + 2], -100.0, 100.0);
        }
    }
    latent_grade::normalise(out);
    return true;
}

// LGG（v0.38.0）：liftR/G/B, gammaR/G/B, gainR/G/B（= `LGG_KEYS` 的顺序）。
// 这是 `render` / `regrade` / `gradeRgba8` 的**可选下一个**参数：缺参、不是数组、不足 9 个数、
// 任何一项不是 number ⇒ 不写、保持中性，于是只传 6 个数的旧调用方针字节不变（向后兼容）。
// ★ 范围在这里再夹一次（lift ±0.25、gamma/gain 0.5…2.0）：NAPI 是公共边界，不能只靠 ArkTS 夹。
bool read_lgg(napi_env env, napi_value arg, latent_grade::Grade* out) {
    if (arg == nullptr) return false;
    bool is_array = false;
    if (napi_is_array(env, arg, &is_array) != napi_ok || !is_array) return false;
    uint32_t n = 0;
    napi_get_array_length(env, arg, &n);
    if (n < 9) return false;
    double v[9] = {0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0};
    for (uint32_t i = 0; i < 9; ++i) {
        napi_value item = nullptr;
        napi_valuetype type = napi_undefined;
        if (napi_get_element(env, arg, i, &item) != napi_ok || item == nullptr) return false;
        napi_typeof(env, item, &type);
        if (type != napi_number) return false;
        napi_get_value_double(env, item, &v[i]);
        if (!(v[i] > -1e9 && v[i] < 1e9)) v[i] = 0.0;  // NaN / inf 交给下面的夹取归中性
    }
    for (int c = 0; c < 3; ++c) {
        out->lift[c] = std::clamp(v[c], -0.25, 0.25);
        out->gamma[c] = std::clamp(v[3 + c], 0.5, 2.0);
        out->gain[c] = std::clamp(v[6 + c], 0.5, 2.0);
    }
    latent_grade::normalise(out);
    return true;
}

// LGG 是否真的非中性（只给日志/JSON 用；`enabled` 是六支+LGG 的合取）。
bool lgg_on(const latent_grade::Grade& g) {
    for (int i = 0; i < 3; ++i) {
        if (std::fabs(g.lift[i]) > 1e-6 || std::fabs(g.gamma[i] - 1.0) > 1e-6 ||
            std::fabs(g.gain[i] - 1.0) > 1e-6) {
            return true;
        }
    }
    return false;
}

// 曲线：顺序 = `curveToArray()`，通道 rgb / r / g / b。两种长度都收：
//   - ≥ 40（v0.55.0）：每通道 5 个控制点的 (x, y) 交错，共 4×10 = 40 个数。x 原样进核，
//     `curve_at()` 按真实 x 求值，与界面画的折线是同一条。
//   - 20…39（v0.39.0 的旧 ABI）：每通道 5 个 y，x 视为等距 0/.25/.5/.75/1。
// 同样是对外**可选**的尾参：缺参、不足 20 个数、任何一项不是 number ⇒ 不写、保持中性，
// 于是只传 6 / 15 个数的旧调用完全不受影响。
// ★ 逐个通道做单调修正（y 不许逆序）：NAPI 是公共边界，不能只靠 ArkTS 夹；
//   非单调的曲线会让 LUT 出现反折（同亮度两个输出），画面起色带。
// ★ 首末点的 y 不再钉 0 / 1（v0.42.0）：ArkTS 允许把黑点/白点整体抬起，重采样后
//   由这里原样接收；只保留 [0,1] 夹取 + 前向单调。
bool read_curves(napi_env env, napi_value arg, latent_grade::Grade* out) {
    if (arg == nullptr) return false;
    bool is_array = false;
    if (napi_is_array(env, arg, &is_array) != napi_ok || !is_array) return false;
    uint32_t n = 0;
    napi_get_array_length(env, arg, &n);
    if (n < 20) return false;
    const bool with_x = n >= 40;
    const uint32_t count = with_x ? 40 : 20;
    double v[40];
    for (uint32_t i = 0; i < count; ++i) {
        // 该位置的中性值：带 x 时 (x, y) 都是 点号×0.25；旧格式是 y = 点号×0.25。
        const double neutral = with_x ? double((i % 10) / 2) * 0.25 : double(i % 5) * 0.25;
        napi_value item = nullptr;
        napi_valuetype type = napi_undefined;
        if (napi_get_element(env, arg, i, &item) != napi_ok || item == nullptr) return false;
        napi_typeof(env, item, &type);
        if (type != napi_number) return false;
        v[i] = neutral;
        napi_get_value_double(env, item, &v[i]);
        if (!(v[i] > -1e9 && v[i] < 1e9)) v[i] = neutral;  // NaN / inf ⇒ 中性
    }
    for (int ch = 0; ch < 4; ++ch) {
        double* y = out->curve[ch];
        double* x = out->curve_x[ch];
        for (int i = 0; i < 5; ++i) {
            if (with_x) {
                x[i] = std::clamp(v[ch * 10 + i * 2], 0.0, 1.0);
                y[i] = std::clamp(v[ch * 10 + i * 2 + 1], 0.0, 1.0);
            } else {
                x[i] = double(i) * 0.25;
                y[i] = std::clamp(v[ch * 5 + i], 0.0, 1.0);
            }
        }
        // x：首末锁定、前向不减（ArkTS `clampCurve()` 已保证严格递增；这里是公共边界的兜底，
        // 相邻相等时 `curve_at_xy()` 的 span 保护会把那一段当成跳变，不会除零）。
        x[0] = 0.0;
        x[4] = 1.0;
        for (int i = 1; i < 4; ++i) {
            if (x[i] < x[i - 1]) x[i] = x[i - 1];
        }
        for (int i = 1; i < 5; ++i) {
            if (y[i] < y[i - 1]) y[i] = y[i - 1];
            if (y[i] > 1.0) y[i] = 1.0;
        }
    }
    latent_grade::normalise(out);
    return true;
}

// 曲线是否真的非中性（只给日志/JSON 用）。
bool curves_on(const latent_grade::Grade& g) {
    for (int ch = 0; ch < 4; ++ch) {
        for (int i = 0; i < 5; ++i) {
            if (std::fabs(g.curve[ch][i] - g.curve_x[ch][i]) > 1e-6) return true;
        }
    }
    return false;
}

// HSL 八带（v0.41.0）：24 个数。的顺序 = `hslToArray()` = [红,橙,黄,绿,青,蓝,紫,品红] 叠 [色相,饱和,明度]。
// 也是尾参里的**可选下一个**：缺参、不是数组、不足 24 个数、任一项不是 number ⇒ 不写、保持中性，
// 于是只传 6 / 15 / 20 个数的旧调用完全不受影响（字节不变，见实例 A1）。
// ★ 范围在这里再夹一次（色相 ±30°、饱和/明度 −100…100）：NAPI 是公共边界，不能只靠 ArkTS 夹。
bool read_hsl(napi_env env, napi_value arg, latent_grade::Grade* out) {
    if (arg == nullptr) return false;
    bool is_array = false;
    if (napi_is_array(env, arg, &is_array) != napi_ok || !is_array) return false;
    uint32_t n = 0;
    napi_get_array_length(env, arg, &n);
    if (n < 24) return false;
    double v[24] = {0.0};
    for (uint32_t i = 0; i < 24; ++i) {
        napi_value item = nullptr;
        napi_valuetype type = napi_undefined;
        if (napi_get_element(env, arg, i, &item) != napi_ok || item == nullptr) return false;
        napi_typeof(env, item, &type);
        if (type != napi_number) return false;
        napi_get_value_double(env, item, &v[i]);
        if (!(v[i] > -1e9 && v[i] < 1e9)) v[i] = 0.0;  // NaN / inf ⇒ 中性
    }
    for (int b = 0; b < 8; ++b) {
        out->hsl[b][0] = std::clamp(v[b * 3 + 0], -30.0, 30.0);
        out->hsl[b][1] = std::clamp(v[b * 3 + 1], -100.0, 100.0);
        out->hsl[b][2] = std::clamp(v[b * 3 + 2], -100.0, 100.0);
    }
    latent_grade::normalise(out);
    return true;
}

// HSL 是否真的非中性（只给日志/JSON 用）。
bool hsl_on(const latent_grade::Grade& g) {
    for (int b = 0; b < 8; ++b) {
        for (int k = 0; k < 3; ++k) {
            if (std::fabs(g.hsl[b][k]) > 1e-6) return true;
        }
    }
    return false;
}

// RGBA16 -> RGBA8 by row, honouring `row_stride_px` (which may exceed width).
// Writes the file `render` hands back to ArkTS as `rgba_path`.
// ★ 调色就在 `latent_grade::rgba16_to_rgba8` 里、与量化同一趟；`grade` 中性时
//   逐字节等于 v0.34.x 的历史输出（锚点 A1）。
// v0.54.1 / B3：转换（回读 + 调色 + 量化）单独一步，落盘只是一层可选的外壳。
bool materialise_rgba8(const spk_result& result, const latent_grade::Grade& grade,
                       std::vector<unsigned char>* out, uint32_t* out_w, uint32_t* out_h,
                       double* out_grade_ms) {
    if (result.rgba16 == nullptr || result.width == 0 || result.height == 0) return false;
    const uint32_t rw = result.width;
    const uint32_t rh = result.height;
    const uint32_t stride = result.row_stride_px > 0 ? result.row_stride_px : rw;
    out->resize(size_t(rw) * rh * 4);
    const double t_grade0 = now_ms();
    latent_grade::rgba16_to_rgba8(result.rgba16, stride, rw, rh, grade, out->data());
    if (out_grade_ms) *out_grade_ms = now_ms() - t_grade0;
    if (out_w) *out_w = rw;
    if (out_h) *out_h = rh;
    return true;
}

bool write_rgba8(const spk_result& result, const std::string& path,
                 const latent_grade::Grade& grade, uint32_t* out_w, uint32_t* out_h,
                 double* out_grade_ms) {
    std::vector<unsigned char> rgba8;
    if (!materialise_rgba8(result, grade, &rgba8, out_w, out_h, out_grade_ms)) return false;
    std::ofstream out(path, std::ios::binary | std::ios::trunc);
    if (!out) return false;
    out.write(reinterpret_cast<const char*>(rgba8.data()), std::streamsize(rgba8.size()));
    if (!out) return false;
    return true;
}

void free_owned_frame(napi_env /*env*/, void* /*data*/, void* hint) {
    delete static_cast<std::vector<unsigned char>*>(hint);
}

}  // namespace

// ---------------------------------------------------------------------------
// Session API (M2b).
//
// openSession(rgba, width, height, paramsJson, logPath) -> {ok, token, width,
//   height, open_ms, caps}
// setParams(token, paramsJson) -> {ok, applied:[keys], ms, invalidated}
// render(token, tier, reprint, logPath) -> {ok, tier, width, height,
//   elapsed_ms, reprint, total_bytes, rgba_path}
// closeSession(token) -> {ok}
// ---------------------------------------------------------------------------

// RGBA8 (sRGB) -> tightly packed linear float32 RGB, the engine's input space.
// sRGB EOTF, not 2.2: the two differ visibly in the shadows.
//
// v0.47.4: 旧实现逐像素 3 次 `std::pow`（4640×3472 = 48 M 次，真机 1651 ms）。
// 现在走 `latent_srgb::rgba8_to_linear_into`：256 项查表（表项由同一公式算出，逐位
// 等价）+ 按行分带 `std::thread`（上限 4）。缓冲由 `LinearLease` 持久持有，
// 这里不再每次 `new`/`delete`（v0.49.2 / P-A）。
napi_value OpenSession(napi_env env, napi_callback_info info) {
    size_t argc = 5;
    napi_value args[5] = {nullptr, nullptr, nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc < 5) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"args\",\"error\":\"openSession(rgba, width, height, paramsJson, logPath) requires 5 arguments\"}");
    }

    bool is_buffer = false;
    napi_is_arraybuffer(env, args[0], &is_buffer);
    void* raw = nullptr;
    size_t bytes = 0;
    uint32_t width = 0;
    uint32_t height = 0;
    if (!is_buffer ||
        napi_get_arraybuffer_info(env, args[0], &raw, &bytes) != napi_ok ||
        napi_get_value_uint32(env, args[1], &width) != napi_ok ||
        napi_get_value_uint32(env, args[2], &height) != napi_ok) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"args\",\"error\":\"argument 1 must be an RGBA ArrayBuffer\"}");
    }
    const std::string log_path = get_string_arg(env, args[4]);
    if (!is_ascii_path(log_path) || width == 0 || height == 0) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"args\",\"error\":\"logPath must be ASCII; width/height must be positive\"}");
    }
    const size_t need = size_t(width) * height * 4;
    if (bytes < need) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"args\",\"error\":\"RGBA buffer is shorter than width*height*4\"}");
    }

    std::string params = "{\"input_color_space\":\"sRGB\",\"output_color_space\":\"sRGB\","
                         "\"film_stock\":\"kodak_portra_400\",\"print_stock\":\"kodak_portra_endura\","
                         "\"preview_long_edge\":1600}";
    const std::string given = get_string_arg(env, args[3]);
    if (!given.empty()) {
        if (given.front() != '{' || !is_ascii_path(given) ||
            given.find('\n') != std::string::npos) {
            return make_string(env,
                "{\"ok\":false,\"stage\":\"args\",\"error\":\"paramsJson must be one ASCII line of JSON\"}");
        }
        params = given;
    }

    // v0.49.2 / P-A：持久线性缓冲（见 `napi_state.cpp` 上方注释）。
    // 租约只释放在函数末尾 —— `spk_open` 上传期间需要 `data()` 指向的内存。
    LinearLease linear(size_t(width) * height * 3);
    const double t_fill0 = now_ms();
    const int convert_threads =
        latent_srgb::rgba8_to_linear_into(raw, width, height, linear.data());
    const double fill_ms = now_ms() - t_fill0;
    const double convert_ms = linear.alloc_ms() + fill_ms;

    std::lock_guard<std::mutex> lock(g_mu);
    if (g_engine == nullptr) {
        return make_string(env, "{\"ok\":false,\"stage\":\"engine\",\"error\":\"engine not initialised\"}");
    }

    std::FILE* log = std::fopen(log_path.c_str(), "a");
    const double start = now_ms();
    g_last_log_path = log_path;
    log_line(log, start, "openSession", "start input=%ux%u (%zu bytes)", width, height, bytes);
    log_line(log, start, "convert",
             "RGBA8 -> linear f32 in %.1f ms (alloc_ms=%.1f fill_ms=%.1f) px=%zu threads=%d reuse=%d",
             convert_ms, linear.alloc_ms(), fill_ms, size_t(width) * height, convert_threads,
             linear.reused() ? 1 : 0);

    spk_image image{linear.data(), width, height, 3};
    char* open_json = nullptr;
    const double t_open0 = now_ms();
    spk_session* session = spk_open(g_engine, &image, params.c_str(), &open_json);
    const double open_ms = now_ms() - t_open0;
    if (session == nullptr) {
        const std::string error = engine_error(g_engine);
        log_line(log, start, "spk_open", "FAILED in %.1f ms: %s", open_ms, error.c_str());
        if (open_json) spk_string_free(open_json);
        if (log) std::fclose(log);
        return make_string(env, "{\"ok\":false,\"stage\":\"open\",\"error\":\"" +
                                    json_escape(error) + "\"}");
    }
    if (open_json) spk_string_free(open_json);

    const char* caps = spk_capabilities(g_engine);
    const std::string capabilities = caps ? caps : "{}";

    const std::string token = std::to_string(++g_next_token);
    SessionSlot slot;
    slot.session = session;
    slot.log_path = log_path;
    slot.open_convert_ms = convert_ms;
    slot.open_ms = open_ms;
    g_sessions[token] = std::move(slot);

    log_line(log, start, "openSession", "OK token=%s in %.1f ms", token.c_str(), open_ms);
    if (log) std::fclose(log);

    const std::string neutral = neutral_fragment(session);
    return make_string(env, fmt_string(
                  "{\"ok\":true,\"token\":\"%s\",\"width\":%u,\"height\":%u,"
                  "\"open_ms\":%.1f,%s%s\"caps\":%s}",
                  token.c_str(), width, height, open_ms, neutral.c_str(), neutral.empty() ? "" : ",",
                  capabilities.c_str()));
}

napi_value OpenSessionLinear(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value args[4] = {nullptr, nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc < 3) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"args\",\"error\":\"openSessionLinear(token, paramsJson, logPath) requires 3 arguments\"}");
    }
    const std::string prepared_token = get_string_arg(env, args[0]);
    const std::string log_path = get_string_arg(env, args[2]);
    if (prepared_token.empty() || !is_ascii_path(log_path)) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"args\",\"error\":\"token and logPath are required (ASCII logPath)\"}");
    }
    std::string params = "{\"input_color_space\":\"sRGB\",\"output_color_space\":\"sRGB\","
                         "\"film_stock\":\"kodak_portra_400\",\"print_stock\":\"kodak_portra_endura\","
                         "\"preview_long_edge\":1600}";
    const std::string given = get_string_arg(env, args[1]);
    if (!given.empty()) {
        if (given.front() != '{' || !is_ascii_path(given) ||
            given.find('\n') != std::string::npos) {
            return make_string(env,
                "{\"ok\":false,\"stage\":\"args\",\"error\":\"paramsJson must be one ASCII line of JSON\"}");
        }
        params = given;
    }

    std::lock_guard<std::mutex> lock(g_mu);
    if (g_engine == nullptr) {
        return make_string(env,
                           "{\"ok\":false,\"stage\":\"engine\",\"error\":\"engine not initialised\"}");
    }
    const auto it = g_prepared.find(prepared_token);
    if (it == g_prepared.end()) {
        return make_string(env,
                           fmt_string("{\"ok\":false,\"stage\":\"args\",\"error\":\"prepare token %s not found\"}",
                                      json_escape(prepared_token).c_str()));
    }
    PreparedSlot& slot = it->second;

    std::FILE* log = std::fopen(log_path.c_str(), "a");
    const double start = now_ms();
    g_last_log_path = log_path;
    log_line(log, start, "openSessionLinear", "start %ux%u bits=%u gamut=%s buffer=f32 (no 8bit hop)",
             slot.width, slot.height, unsigned(slot.file_bits), slot.gamut.c_str());

    // v0.55.0 borderfix：可选第 4 参 `"x,y,w,h"`（像素）= 片门取景。引擎的片门形状闸量的是
    // 会话输入图的形状，所以取景必须在进 `spk_open` 之前裁好。裁的是 float 缓冲本身（位深不变），
    // 裁出的那份只活到 `spk_open` 返回——引擎在调用内把像素拷上 GPU（spk_engine.h：borrowed for
    // the duration of the call），槽里那份完整缓冲不动，换画幅 / 关边框不用重新解码。
    const std::string crop_arg = argc >= 4 ? get_string_arg(env, args[3]) : std::string();
    std::vector<float> cropped;
    const float* pixels = slot.rgb.data();
    uint32_t open_w = slot.width;
    uint32_t open_h = slot.height;
    if (!crop_arg.empty()) {
        unsigned cx = 0, cy = 0, cw = 0, ch = 0;
        const bool parsed = std::sscanf(crop_arg.c_str(), "%u,%u,%u,%u", &cx, &cy, &cw, &ch) == 4;
        if (!parsed || !latent_linear::crop_rect(slot.rgb, slot.width, slot.height, cx, cy, cw, ch,
                                                 &cropped)) {
            log_line(log, start, "openSessionLinear", "FAILED bad crop '%s' for %ux%u",
                     crop_arg.c_str(), slot.width, slot.height);
            if (log) std::fclose(log);
            return make_string(env,
                "{\"ok\":false,\"stage\":\"args\",\"error\":\"crop rect is outside the prepared image\"}");
        }
        pixels = cropped.data();
        open_w = cw;
        open_h = ch;
        log_line(log, start, "openSessionLinear", "gate crop x=%u y=%u -> %ux%u (f32 rows copied, bits kept)",
                 cx, cy, cw, ch);
    }

    spk_image image{pixels, open_w, open_h, 3};
    char* open_json = nullptr;
    const double t_open0 = now_ms();
    spk_session* session = spk_open(g_engine, &image, params.c_str(), &open_json);
    const double open_ms = now_ms() - t_open0;
    if (session == nullptr) {
        const std::string error = engine_error(g_engine);
        log_line(log, start, "spk_open", "FAILED in %.1f ms: %s", open_ms, error.c_str());
        if (open_json) spk_string_free(open_json);
        if (log) std::fclose(log);
        return make_string(env, "{\"ok\":false,\"stage\":\"open\",\"error\":\"" +
                                    json_escape(error) + "\"}");
    }
    if (open_json) spk_string_free(open_json);

    const char* caps = spk_capabilities(g_engine);
    const std::string capabilities = caps ? caps : "{}";

    const std::string token = std::to_string(++g_next_token);
    SessionSlot s;
    s.session = session;
    s.log_path = log_path;
    g_sessions[token] = std::move(s);

    log_line(log, start, "openSessionLinear", "OK token=%s in %.1f ms", token.c_str(), open_ms);
    if (log) std::fclose(log);

    const std::string neutral = neutral_fragment(session);
    return make_string(env, fmt_string(
                  "{\"ok\":true,\"token\":\"%s\",\"width\":%u,\"height\":%u,\"fileBits\":%u,"
                  "\"dynamicRange\":\"linear\",\"open_ms\":%.1f,%s%s\"caps\":%s}",
                  token.c_str(), open_w, open_h, unsigned(slot.file_bits), open_ms,
                  neutral.c_str(), neutral.empty() ? "" : ",", capabilities.c_str()));
}

napi_value SetParams(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc < 2) {
        return make_string(env, "{\"ok\":false,\"error\":\"setParams(token, paramsJson)\"}");
    }
    const std::string token = get_string_arg(env, args[0]);
    const std::string delta_json = get_string_arg(env, args[1]);
    if (token.empty() || delta_json.empty() || delta_json.front() != '{' ||
        !is_ascii_path(delta_json)) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"args\",\"error\":\"delta must be one ASCII line of JSON\"}");
    }

    // Preflight: parse + validate with the engine's own table before the
    // session is looked up. A rejected delta never reaches `spk_set_params`,
    // so the session's parameter tree is untouched (设计文档 01 §3.5).
    spk::Json delta;
    std::string error;
    if (!spk::Json::parse(delta_json, delta, error)) {
        return make_string(env, "{\"ok\":false,\"stage\":\"parse\",\"error\":\"" +
                                    json_escape(error) + "\"}");
    }
    std::string message, param;
    if (!spk::validate_delta(delta, message, param)) {
        return make_string(env, "{\"ok\":false,\"stage\":\"validate\",\"param\":\"" +
                                    json_escape(param) + "\",\"error\":\"" +
                                    json_escape(message) + "\"}");
    }

    std::string applied = "[";
    bool first = true;
    for (const auto& kv : delta.fields()) {
        if (!first) applied += ',';
        applied += "\"" + json_escape(kv.first) + "\"";
        first = false;
    }
    applied += ']';

    std::lock_guard<std::mutex> lock(g_mu);
    auto it = g_sessions.find(token);
    if (it == g_sessions.end()) {
        return make_string(env, "{\"ok\":false,\"stage\":\"session\",\"error\":\"unknown session token\"}");
    }

    const double t0 = now_ms();
    char* out_json = nullptr;
    const spk_status st = spk_set_params(it->second.session, delta_json.c_str(), &out_json);
    const double ms = now_ms() - t0;
    if (st != SPK_OK) {
        const std::string engine_message = engine_error(g_engine);
        if (out_json) spk_string_free(out_json);
        return make_string(env, "{\"ok\":false,\"stage\":\"set_params\",\"status\":" +
                                    std::to_string(int(st)) + ",\"applied\":" + applied +
                                    ",\"error\":\"" + json_escape(engine_message) + "\"}");
    }

    std::string invalidated = "print";
    if (out_json) {
        spk::Json reply;
        std::string parse_error;
        if (spk::Json::parse(out_json, reply, parse_error)) {
            invalidated = reply.at("invalidated").as_string();
        }
        spk_string_free(out_json);
    }
    // A shoot-layer delta dropped every cached negative (engine.cpp:1790).
    // Forgetting that here is exactly the bug §4.2 warns about: the next
    // `render(reprint=true)` would claim a reprint it did not do.
    if (invalidated == "shoot") it->second.ready_tiers.clear();

    std::FILE* log = std::fopen(it->second.log_path.c_str(), "a");
    log_line(log, 0, "setParams", "token=%s applied=%s invalidated=%s in %.1f ms", token.c_str(),
             applied.c_str(), invalidated.c_str(), ms);
    if (log) std::fclose(log);

    const std::string neutral = neutral_fragment(it->second.session);
    return make_string(env, fmt_string(
                  "{\"ok\":true,\"applied\":%s,\"invalidated\":\"%s\",\"ms\":%.1f%s%s}",
                  applied.c_str(), invalidated.c_str(), ms, neutral.empty() ? "" : ",", neutral.c_str()));
}

napi_value RenderSession(napi_env env, napi_callback_info info) {
    // 9 = 4 个必填 + grade/lgg/curves/hsl/inMemory。少写一个的代价是**静默丢参**：napi_get_cb_info
    // 只按 argc 抄前 argc 个实参，`argc >= 8` 就永远为假，hsl 到了 JS 也进不来。
    size_t argc = 9;
    napi_value args[9] = {nullptr, nullptr, nullptr, nullptr, nullptr, nullptr, nullptr, nullptr,
                          nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc < 4) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"args\",\"error\":\"render(token, tier, reprint, logPath, grade?, lgg?, curves?, hsl?)\"}");
    }
    const std::string token = get_string_arg(env, args[0]);
    const std::string tier = get_string_arg(env, args[1]);
    bool want_reprint = false;
    napi_get_value_bool(env, args[2], &want_reprint);
    const std::string log_path = get_string_arg(env, args[3]);
    // 第 5 个参数是调色 6 滑杆（可缺），第 6 个是 LGG 9 个数（可缺）。
    // 两者都不经 `spk_set_params`：引擎不知道有这回事。
    latent_grade::Grade grade;
    if (argc >= 5) read_grade(env, args[4], &grade);
    if (argc >= 6) read_lgg(env, args[5], &grade);
    if (argc >= 7) read_curves(env, args[6], &grade);
    if (argc >= 8) read_hsl(env, args[7], &grade);
    // 第 9 个参数（v0.54.1 / B3）：live 档把 RGBA8 留在内存里给 `takeFrame`，不落盘。
    bool in_memory = false;
    if (argc >= 9) napi_get_value_bool(env, args[8], &in_memory);
    if (!is_tier_name(tier)) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"args\",\"error\":\"tier must be live | preview | full\"}");
    }
    if (!is_ascii_path(log_path)) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"args\",\"error\":\"logPath must be a non-empty ASCII path\"}");
    }

    std::lock_guard<std::mutex> lock(g_mu);
    auto it = g_sessions.find(token);
    if (it == g_sessions.end()) {
        return make_string(env, "{\"ok\":false,\"stage\":\"session\",\"error\":\"unknown session token\"}");
    }
    SessionSlot& slot = it->second;
    // B1/B2：从这一刻起 `renderProgress` / `cancelRender` 能看见这次渲染。
    // 作用域覆盖 `spk_render` 与 `write_rgba8`：调色核与写盘也算在进度条的后半段。
    ActiveLease active(slot.session, token_number(token));
    // Per-tier cache, not per-session: `live` having a negative says nothing
    // about `preview`. A cold tier is always a `spk_render`, never a hopeful
    // reprint (设计文档 01 §4.2).
    const bool cold = !want_reprint || slot.ready_tiers.count(tier) == 0;

    std::FILE* log = std::fopen(log_path.c_str(), "a");
    const double start = now_ms();
    g_last_log_path = log_path;
    log_line(log, start, "render", "token=%s tier=%s reprint=%s", token.c_str(), tier.c_str(),
             cold ? (want_reprint ? "downgraded-cold" : "no") : "yes");

    spk_result result{};
    const double t_render0 = now_ms();
    const spk_status st = cold ? spk_render(slot.session, tier.c_str(), &result)
                               : spk_reprint(slot.session, tier.c_str(), &result);
    const double wall_ms = now_ms() - t_render0;
    if (st != SPK_OK) {
        const std::string error = engine_error(g_engine);
        log_line(log, start, "render", "FAILED status=%d in %.1f ms: %s", int(st), wall_ms,
                 error.c_str());
        if (log) std::fclose(log);
        return make_string(env, "{\"ok\":false,\"stage\":\"render\",\"tier\":\"" + tier +
                                    "\",\"status\":" + std::to_string(int(st)) +
                                    ",\"error\":\"" + json_escape(error) + "\"}");
    }

    std::string rgba_path = log_path + ".rgba";
    uint32_t rw = 0;
    uint32_t rh = 0;
    double grade_ms = 0.0;
    // v0.47.5：materialise = 回读 + 调色核 + 写盘；grade_ms 只覆盖调色核，
    // 两者相减才是真正的「回读/写盘」时间。
    const double t_mat0 = now_ms();
    // v0.54.1 / B3：live 档且调用方要内存帧时，跳过整帧写盘 + 整帧读盘。
    // `rgba_path` 回空串，ArkTS 侧据此知道「这一帧不在磁盘上」。
    const bool keep_in_memory = in_memory && tier == "live";
    bool wrote = false;
    if (keep_in_memory) {
        slot.frame8.clear();
        slot.frame_w = slot.frame_h = 0;
        wrote = materialise_rgba8(result, grade, &slot.frame8, &rw, &rh, &grade_ms);
        if (wrote) {
            slot.frame_w = rw;
            slot.frame_h = rh;
        } else {
            slot.frame8.clear();
        }
        rgba_path.clear();
    } else {
        wrote = write_rgba8(result, rgba_path, grade, &rw, &rh, &grade_ms);
    }
    const double mat_wall_ms = now_ms() - t_mat0;
    const double materialise_ms = mat_wall_ms > grade_ms ? mat_wall_ms - grade_ms : 0.0;
    const double result_ms = result.elapsed_ms;
    // 引擎的 progress 快照：striped/strip_rows 只有分段执行时才存在，
    // first_frame 引擎从未上报，ArkTS 侧会明确写「未上报」。
    char* progress_json = nullptr;
    const spk_status pst = spk_progress(slot.session, result.progress_id, &progress_json);
    const std::string progress = (pst == SPK_OK && progress_json) ? progress_json : "{}";
    if (progress_json) spk_string_free(progress_json);
    // v0.55.0 / N1：片门在成片画布上的位置（`spk_overscan_geometry`，RFC-032），随渲染回包带回去。
    // 开着边框时成片比原图多一圈片基，对比视图要把原图只铺在「画面区」上才对得齐。
    // 这里本来就在渲染线程、本来就持着 `g_mu`，多一次纯读（不渲染、只拿会话锁读布局）——
    // 所以**不需要**单独的 NAPI 查询，UI 线程也就不会为它去等 `g_mu`。
    // 边框关 / 引擎没给：`{"valid":false}`，ArkTS 侧按「没有画面区」走原来的整幅对齐。
    char* overscan_json = nullptr;
    const spk_status ost = spk_overscan_geometry(slot.session, &overscan_json);
    const std::string overscan =
        (ost == SPK_OK && overscan_json) ? overscan_json : "{\"valid\":false}";
    if (overscan_json) spk_string_free(overscan_json);
    const int reprint = int(result.reprint);
    if (wrote) slot.ready_tiers.insert(tier);

    // FR-105①：留一份 16bit 帧给 `regrade`（撤销/调色滑杆走它，不进引擎）。
    // 只留 live 档且不超过上限；否则清空，让 `regrade` 明确报「没缓存」。
    // v0.47.6：重印（reprint=1）复用同一份负片，16bit 源逐字节不变 —— 直接保留上一份
    // 缓存，省掉每帧整帧 memcpy（live 1600 长边 13.6 MB/帧；24 MP 若真拷是 192 MB）。
    const bool keep_grade16 =
        result.reprint == 1 && tier == "live" && !slot.grade16.empty() &&
        slot.grade_tier == tier && slot.grade_w == rw && slot.grade_h == rh;
    const char* grade16_state = "skipped";
    const double t_copy0 = now_ms();
    if (keep_grade16) {
        grade16_state = "kept";
    } else {
        slot.grade16.clear();
        slot.grade_w = slot.grade_h = slot.grade_stride = 0;
        slot.grade_tier.clear();
        if (wrote && tier == "live" && result.rgba16 != nullptr &&
            size_t(rw) * rh * 8 <= kGradeCacheMaxBytes) {
            const uint32_t stride =
                result.row_stride_px > 0 ? result.row_stride_px : rw;
            slot.grade16.resize(size_t(rw) * rh * 4);
            for (uint32_t y = 0; y < rh; ++y) {
                std::memcpy(slot.grade16.data() + size_t(y) * rw * 4,
                            result.rgba16 + size_t(y) * stride * 4, size_t(rw) * 4 * sizeof(uint16_t));
            }
            slot.grade_w = rw;
            slot.grade_h = rh;
            slot.grade_stride = rw;
            slot.grade_tier = tier;
            grade16_state = "copied";
        }
    }
    const double copy16_ms = now_ms() - t_copy0;

    log_line(log, start, "render",
             "%s %ux%u engine %.1f ms wall %.1f ms reprint=%d grade=%.1f ms lgg=%s curve=%s hsl=%s "
             "grade16=%s copy16=%.2f ms",
             wrote ? "OK" : "PIXELS FAILED", rw, rh, result_ms, wall_ms, reprint, grade_ms,
             lgg_on(grade) ? "on" : "neutral", curves_on(grade) ? "on" : "neutral",
             hsl_on(grade) ? "on" : "neutral", grade16_state, copy16_ms);

    const char* mem = spk_memory_report(g_engine);
    const uint64_t total_bytes = json_u64(mem, "\"total_bytes\"");
    spk_result_free(&result);
    if (log) std::fclose(log);

    if (!wrote) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"pixels\",\"error\":\"rgba16 was empty or could not be written\"}");
    }

    return make_string(env, fmt_string(
                  "{\"ok\":true,\"status\":0,\"tier\":\"%s\",\"width\":%u,\"height\":%u,"
                  "\"elapsed_ms\":%.1f,\"reprint\":%d,\"total_bytes\":%llu,"
                  "\"grade_ms\":%.1f,\"grade_enabled\":%s,\"lgg_enabled\":%s,"
                  "\"curves_enabled\":%s,\"hsl_enabled\":%s,"
                  "\"timings\":{\"convert_ms\":%.1f,\"open_ms\":%.1f,"
                  "\"engine_ms\":%.1f,\"render_wall_ms\":%.1f,"
                  "\"materialise_ms\":%.1f,\"grade_ms\":%.1f,\"total_ms\":%.1f},"
                  "\"progress\":%s,\"overscan\":%s,\"in_memory\":%s,"
                  "\"rgba_path\":\"%s\",\"log_path\":\"%s\"}",
                  tier.c_str(), rw, rh, result_ms, reprint,
                  static_cast<unsigned long long>(total_bytes), grade_ms,
                  grade.enabled ? "true" : "false", lgg_on(grade) ? "true" : "false",
                  curves_on(grade) ? "true" : "false", hsl_on(grade) ? "true" : "false",
                  slot.open_convert_ms, slot.open_ms, result_ms, wall_ms, materialise_ms,
                  grade_ms, slot.open_convert_ms + slot.open_ms + wall_ms,
                  progress.c_str(), overscan.c_str(), keep_in_memory ? "true" : "false",
                  json_escape(rgba_path).c_str(), json_escape(log_path).c_str()));
}

// ---------------------------------------------------------------------------
// 调色快路径（FR-105①）：regrade(token, tier, grade[6], logPath)
//
// 拿 `render` 留在内存里的 16bit 帧重跑一遍调色核，写出**同一个** `<logPath>.rgba`。
// ★ 为什么不是第二份文件：FR-105③ 要求预览与导出共用同一份已调色字节；这里覆盖的
//   就是预览读的那个路径，导出读的还是它，没有「两份实现」。
// ★ 为什么不调引擎：撤销一次调色要 348–2300 ms 且会动 `ready_tiers`；调色是纯应用层
//   的事（FR-104②），A6 的判据就是「日志里没有 render 行」。
// ---------------------------------------------------------------------------
napi_value Regrade(napi_env env, napi_callback_info info) {
    size_t argc = 8;
    napi_value args[8] = {nullptr, nullptr, nullptr, nullptr, nullptr, nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc < 4) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"args\",\"error\":\"regrade(token, tier, grade, logPath, lgg?, curves?, hsl?, inMemory?)\"}");
    }
    const std::string token = get_string_arg(env, args[0]);
    const std::string tier = get_string_arg(env, args[1]);
    const std::string log_path = get_string_arg(env, args[3]);
    if (!is_tier_name(tier)) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"args\",\"error\":\"tier must be live | preview | full\"}");
    }
    if (!is_ascii_path(log_path)) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"args\",\"error\":\"logPath must be a non-empty ASCII path\"}");
    }
    latent_grade::Grade grade;
    if (!read_grade(env, args[2], &grade)) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"args\",\"error\":\"grade must be at least 6 numbers\"}");
    }
    // 第 5 参是 LGG 9 个数（可缺），第 6 参是曲线 20 个数（可缺）。
    // 缺省 = 中性，与 v0.37.0 / v0.38.0 的调用方完全一致。
    if (argc >= 5) read_lgg(env, args[4], &grade);
    if (argc >= 6) read_curves(env, args[5], &grade);
    if (argc >= 7) read_hsl(env, args[6], &grade);
    // 第 8 参（v0.54.1 / B3）：live 档不落盘，帧留在内存给 `takeFrame`。
    bool in_memory = false;
    if (argc >= 8) napi_get_value_bool(env, args[7], &in_memory);

    std::lock_guard<std::mutex> lock(g_mu);
    auto it = g_sessions.find(token);
    if (it == g_sessions.end()) {
        return make_string(env, "{\"ok\":false,\"stage\":\"session\",\"error\":\"unknown session token\"}");
    }
    SessionSlot& slot = it->second;
    if (slot.grade16.empty() || slot.grade_tier != tier) {
        return make_string(env, fmt_string(
            "{\"ok\":false,\"stage\":\"cache\",\"error\":\"no cached 16-bit frame for tier %s; "
            "call render() first\"}", tier.c_str()));
    }

    const uint32_t rw = slot.grade_w;
    const uint32_t rh = slot.grade_h;
    std::vector<unsigned char> rgba8(size_t(rw) * rh * 4);
    const double t0 = now_ms();
    latent_grade::rgba16_to_rgba8(slot.grade16.data(), slot.grade_stride, rw, rh, grade,
                                  rgba8.data());
    std::string rgba_path = log_path + ".rgba";
    bool wrote = false;
    if (in_memory && tier == "live") {
        // B3：滑杆/撤销这条路也要去文件化 —— 它比 render 更频繁（每次松手一帧）。
        slot.frame8 = std::move(rgba8);
        slot.frame_w = rw;
        slot.frame_h = rh;
        rgba_path.clear();
        wrote = true;
    } else {
        std::ofstream out(rgba_path, std::ios::binary | std::ios::trunc);
        if (out) {
            out.write(reinterpret_cast<const char*>(rgba8.data()), std::streamsize(rgba8.size()));
            wrote = static_cast<bool>(out);
        }
    }
    const double ms = now_ms() - t0;

    double curve[4][5];
    for (int ch = 0; ch < 4; ++ch) {
        for (int i = 0; i < 5; ++i) curve[ch][i] = grade.curve[ch][i];
    }
    std::FILE* log = std::fopen(log_path.c_str(), "a");
    log_line(log, 0, "regrade",
             "token=%s tier=%s enabled=%s lgg=%s curve=%s hsl=%s "
             "grade=[%.1f,%.1f,%.1f,%.1f,%.1f,%.1f] "
             "lgg=[%.3f,%.3f,%.3f|%.3f,%.3f,%.3f|%.3f,%.3f,%.3f] "
             "curve=[%.3f,%.3f,%.3f,%.3f,%.3f|%.3f,%.3f,%.3f,%.3f,%.3f|%.3f,%.3f,%.3f,%.3f,%.3f] "
             "%ux%u %.1f ms engine=0 ms %s",
             token.c_str(), tier.c_str(), grade.enabled ? "yes" : "no",
             lgg_on(grade) ? "on" : "neutral", curves_on(grade) ? "on" : "neutral",
             hsl_on(grade) ? "on" : "neutral",
             grade.temperature, grade.tint, grade.contrast, grade.brightness, grade.saturation,
             grade.vibrance, grade.lift[0], grade.lift[1], grade.lift[2], grade.gamma[0],
             grade.gamma[1], grade.gamma[2], grade.gain[0], grade.gain[1], grade.gain[2],
             curve[0][0], curve[0][1], curve[0][2], curve[0][3], curve[0][4], curve[1][0],
             curve[1][1], curve[1][2], curve[1][3], curve[1][4], curve[2][0], curve[2][1],
             curve[2][2], curve[2][3], curve[2][4], rw, rh, ms, wrote ? "written" : "WRITE FAILED");
    if (log) std::fclose(log);

    if (!wrote) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"pixels\",\"error\":\"regrade could not write the rgba file\"}");
    }
    return make_string(env, fmt_string(
                  "{\"ok\":true,\"tier\":\"%s\",\"width\":%u,\"height\":%u,"
                  "\"elapsed_ms\":%.1f,\"grade_ms\":%.1f,\"grade_enabled\":%s,\"reprint\":0,"
                  "\"lgg_enabled\":%s,\"curves_enabled\":%s,\"hsl_enabled\":%s,"
                  "\"rgba_path\":\"%s\",\"log_path\":\"%s\"}",
                  tier.c_str(), rw, rh, ms, ms, grade.enabled ? "true" : "false",
                  lgg_on(grade) ? "true" : "false", curves_on(grade) ? "true" : "false",
                  hsl_on(grade) ? "true" : "false",
                  json_escape(rgba_path).c_str(), json_escape(log_path).c_str()));
}

// ---------------------------------------------------------------------------
// gradeRgba8(buf, width, height, grade[6]) -> {ok, width, height, ms, enabled}
//
// 8bit 缓冲**就地**调色，只给 mock 预览用：模拟器没有 Vulkan（引擎跑不了），
// 拖动滑杆在模拟器上要看得到方向变化，就只能把那张假图也过一遍核。
// ★ 为什么不写一份 JS 实现：那正是 FR-105③ 担心的事（两份实现必然走神）。
// ★ 为什么展开用 `v << 8` 而不是 `v * 257`：`(256v + 128) >> 8 == v` 对 v∈[0,255]
//   逐个成立，所以 8→16→8 在中性时**逐字节不变**；`v*257` 会把 254 变成 255。
// ---------------------------------------------------------------------------
napi_value GradeRgba8(napi_env env, napi_callback_info info) {
    size_t argc = 7;
    napi_value args[7] = {nullptr, nullptr, nullptr, nullptr, nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc < 4) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"args\",\"error\":\"gradeRgba8(buf, width, height, grade, lgg?, curves?, hsl?)\"}");
    }
    bool is_buffer = false;
    napi_is_arraybuffer(env, args[0], &is_buffer);
    if (!is_buffer) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"args\",\"error\":\"gradeRgba8 needs an ArrayBuffer\"}");
    }
    int64_t w = 0;
    int64_t h = 0;
    napi_get_value_int64(env, args[1], &w);
    napi_get_value_int64(env, args[2], &h);
    if (w <= 0 || h <= 0 || w > 20000 || h > 20000) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"args\",\"error\":\"gradeRgba8 needs 1..20000 pixels per side\"}");
    }
    latent_grade::Grade grade;
    if (!read_grade(env, args[3], &grade)) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"args\",\"error\":\"grade must be at least 6 numbers\"}");
    }
    if (argc >= 5) read_lgg(env, args[4], &grade);
    if (argc >= 6) read_curves(env, args[5], &grade);
    if (argc >= 7) read_hsl(env, args[6], &grade);
    void* raw = nullptr;
    size_t len = 0;
    napi_get_arraybuffer_info(env, args[0], &raw, &len);
    const size_t need = size_t(w) * size_t(h) * 4;
    if (raw == nullptr || len < need) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"args\",\"error\":\"gradeRgba8 buffer is smaller than width*height*4\"}");
    }
    const double t0 = now_ms();
    if (grade.enabled) {
        std::vector<uint16_t> wide(need);
        const unsigned char* src = static_cast<const unsigned char*>(raw);
        for (size_t i = 0; i < need; ++i) wide[i] = uint16_t(src[i]) << 8;
        latent_grade::rgba16_to_rgba8(wide.data(), uint32_t(w), uint32_t(w), uint32_t(h), grade,
                                      static_cast<unsigned char*>(raw));
    }
    return make_string(env, fmt_string(
                  "{\"ok\":true,\"width\":%lld,\"height\":%lld,\"ms\":%.1f,\"enabled\":%s,"
                  "\"lgg_enabled\":%s,\"curves_enabled\":%s,\"hsl_enabled\":%s}",
                  static_cast<long long>(w), static_cast<long long>(h), now_ms() - t0,
                  grade.enabled ? "true" : "false", lgg_on(grade) ? "true" : "false",
                  curves_on(grade) ? "true" : "false", hsl_on(grade) ? "true" : "false"));
}

// ---------------------------------------------------------------------------
// v0.54.0 / B1：`renderProgress(token)` —— 渲染进行中读引擎的真实进度快照。
//
// 刻意**不拿 `g_mu`**（渲染全程持有它，拿了就等于等渲染结束，进度永远是 0 或 100）。
// 引擎的 `spk_progress` 自己有一把 progress mutex，与渲染线程的写入互斥，
// 因此这里只负责会话生命周期（见 `acquire_active`）。
//
// 返回：`{"ok":true,"stage":"...","pct":12.3,...}`（引擎快照原样透出）；
// 没有在途渲染 / token 不匹配：`{"ok":false,"stage":"idle"}`。
// ---------------------------------------------------------------------------
napi_value RenderProgress(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    const uint64_t token = argc >= 1 ? token_number(get_string_arg(env, args[0])) : 0;
    spk_session* s = acquire_active(token);
    if (s == nullptr) {
        return make_string(env, "{\"ok\":false,\"stage\":\"idle\"}");
    }
    char* json = nullptr;
    const spk_status st = spk_progress(s, "", &json);
    std::string body;
    if (st == SPK_OK && json != nullptr) {
        body = json;
        spk_string_free(json);
    } else {
        release_active();
        return make_string(env, fmt_string("{\"ok\":false,\"stage\":\"progress\",\"status\":%d}",
                                           int(st)));
    }
    release_active();
    // 引擎 JSON 一定以 '{' 开头：拼上 ok 直接返回，避免二次解析/二次分配。
    if (body.size() >= 2 && body.front() == '{') body.erase(body.begin());
    return make_string(env, "{\"ok\":true," + body);
}

// ---------------------------------------------------------------------------
// v0.54.0 / B2：`cancelRender(token)` —— 取消在途渲染。
//
// 与进度同一条生命周期规则（不拿 `g_mu`，靠 `g_active` 的租约）。引擎在下一个节点
// 边界退出并返回 `SPK_ERR_CANCELLED`，`RenderSession` 原样把失败回给 ArkTS，
// 由 `EditorVM` 按「被超车」处理（不发布旧帧、不报错）。
// ---------------------------------------------------------------------------
napi_value CancelRender(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    const uint64_t token = argc >= 1 ? token_number(get_string_arg(env, args[0])) : 0;
    spk_session* s = acquire_active(token);
    if (s == nullptr) {
        return make_string(env, "{\"ok\":true,\"cancelled\":false,\"stage\":\"idle\"}");
    }
    spk_cancel(s, "");
    release_active();
    return make_string(env, "{\"ok\":true,\"cancelled\":true}");
}

// ---------------------------------------------------------------------------
// v0.54.1 / B3：`takeFrame(token)` -> ArrayBuffer | null —— 把 live 档那一帧
// **零拷贝**交出去，替掉「写 <log>.rgba 再读回来」。
//
// 为什么是 external ArrayBuffer：`napi_create_external_arraybuffer` 让 JS 直接看到
// 我们自己 malloc/vector 的那块内存，不做整帧拷贝；所有权随 finalizer 交给 ArkTS，
// 由 GC 在 PixelMap 用完（`createPixelMapSync` 会拷进 PixelMap 的私有内存）后释放。
// 这里把 vector **move 进堆上的一小块持有者**，所以 takeFrame 之后 slot.frame8 为空，
// 重复调用只会拿到 null（不会把同一帧交两次）。
// ---------------------------------------------------------------------------
napi_value TakeFrame(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc < 1) {
        napi_throw_error(env, "5401", "takeFrame(token)");
        return nullptr;
    }
    const std::string token = get_string_arg(env, args[0]);
    std::lock_guard<std::mutex> lock(g_mu);
    auto it = g_sessions.find(token);
    if (it == g_sessions.end() || it->second.frame8.empty()) {
        napi_value nil = nullptr;
        napi_get_null(env, &nil);
        return nil;
    }
    SessionSlot& slot = it->second;
    auto* holder = new std::vector<unsigned char>(std::move(slot.frame8));
    slot.frame8.clear();
    const size_t len = holder->size();
    napi_value ab = nullptr;
    const napi_status st = napi_create_external_arraybuffer(
        env, holder->data(), len, free_owned_frame, holder, &ab);
    if (st != napi_ok) {
        delete holder;
        napi_throw_error(env, "5402", "could not wrap the frame buffer");
        return nullptr;
    }
    return ab;
}

napi_value CloseSession(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc < 1) return make_string(env, "{\"ok\":false,\"error\":\"closeSession(token)\"}");
    const std::string token = get_string_arg(env, args[0]);

    std::lock_guard<std::mutex> lock(g_mu);
    auto it = g_sessions.find(token);
    if (it == g_sessions.end()) {
        return make_string(env, "{\"ok\":true,\"closed\":false}");
    }
    // B1/B2：先撤回在途句柄再释放。轮询/取消只拿租约不拿 g_mu，所以这里必须等它们放手，
    // 否则 `spk_progress` 会在已释放的会话上跑（use-after-free）。
    withdraw_active();
    if (it->second.session) spk_session_release(it->second.session);
    g_sessions.erase(it);
    return make_string(env, "{\"ok\":true,\"closed\":true}");
}

// spk_solve(session, "exposure" | "filter_pack") -> the engine's reply.
napi_value SolveSession(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc < 2) {
        return make_string(env, "{\"ok\":false,\"error\":\"solve(token, target)\"}");
    }
    const std::string token = get_string_arg(env, args[0]);
    const std::string target = get_string_arg(env, args[1]);

    std::lock_guard<std::mutex> lock(g_mu);
    auto it = g_sessions.find(token);
    if (it == g_sessions.end()) {
        return make_string(env, "{\"ok\":false,\"stage\":\"session\",\"error\":\"unknown session token\"}");
    }
    const double t0 = now_ms();
    char* out_json = nullptr;
    const spk_status st = spk_solve(it->second.session, target.c_str(), &out_json);
    const double ms = now_ms() - t0;
    if (st != SPK_OK) {
        const std::string error = engine_error(g_engine);
        if (out_json) spk_string_free(out_json);
        return make_string(env, "{\"ok\":false,\"stage\":\"solve\",\"status\":" +
                                    std::to_string(int(st)) + ",\"error\":\"" +
                                    json_escape(error) + "\"}");
    }
    const std::string reply = out_json ? out_json : "{}";
    if (out_json) spk_string_free(out_json);
    return make_string(env, "{\"ok\":true,\"target\":\"" + target + "\",\"ms\":" +
                                std::to_string(ms) + ",\"result\":" + reply + "}");
}

// spk_scene_latitude(session, request_json) -> RFC-023's Fit: the medium's
// boundaries, the scene statistic, and (when the fit is valid) the 8-key
// `params_delta` the UI sends back through `setParams`. Read-only on the
// session: no parameter is written here.
napi_value SceneLatitude(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc < 2) {
        return make_string(env, "{\"ok\":false,\"error\":\"sceneLatitude(token, requestJson)\"}");
    }
    const std::string token = get_string_arg(env, args[0]);
    const std::string request = get_string_arg(env, args[1]);

    std::lock_guard<std::mutex> lock(g_mu);
    auto it = g_sessions.find(token);
    if (it == g_sessions.end()) {
        return make_string(env, "{\"ok\":false,\"stage\":\"session\",\"error\":\"unknown session token\"}");
    }
    const double t0 = now_ms();
    char* out_json = nullptr;
    const spk_status st = spk_scene_latitude(it->second.session, request.empty() ? nullptr : request.c_str(),
                                            &out_json);
    const double ms = now_ms() - t0;
    if (st != SPK_OK) {
        const std::string error = engine_error(g_engine);
        if (out_json) spk_string_free(out_json);
        return make_string(env, "{\"ok\":false,\"stage\":\"scene_latitude\",\"status\":" +
                                    std::to_string(int(st)) + ",\"error\":\"" +
                                    json_escape(error) + "\"}");
    }
    const std::string reply = out_json ? out_json : "{}";
    if (out_json) spk_string_free(out_json);
    return make_string(env, "{\"ok\":true,\"ms\":" + std::to_string(ms) +
                                ",\"result\":" + reply + "}");
}

}  // namespace latent_napi
