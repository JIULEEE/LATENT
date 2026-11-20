// NAPI bridge for LATENT: create the engine once, keep render sessions alive,
// and keep an incrementally flushed log on disk.
//
// M1 shipped `renderSample` (one cold open+render per call). M2b adds the
// session API — `openSession` / `setParams` / `render` / `closeSession` — so a
// print-layer tweak is a 348 ms `spk_reprint` instead of a 2.3 s `spk_open`.
// `renderSample` is kept because the diagnostics page still uses it.
//
// All entry points return strings (JSON) instead of throwing across the NAPI
// boundary. Every call is synchronous and is made from a taskpool worker, so a
// long live render never blocks the UI thread.
#include <napi/native_api.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdarg>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <map>
#include <mutex>
#include <set>
#include <string>
#include <thread>
#include <vector>

#include "colourConvert.h"
#include "di_writer.h"
// G7：线性 DNG（Adobe DNG 1.4 / LinearRaw）。同样是纯头文件，宿主测试直接 include。
#include "dng_writer.h"
// FR-104：调色层（6 支滑杆）。插在 16bit→8bit 那一趟里，纯头文件、宿主可跑
// （A1 的逐字节断言在 engine-ohos/tests/grade_kernel/ 里直接 include 它）。
#include "grade_kernel.h"
#include "jpeg_writer.h"
#include "linear_input.h"
#include "raw_source.h"
#include "spektrafilm/spk_engine.h"
// v0.47.4：sRGB EOTF 查表 + 分带并行（真机 convert 1651 ms → 见 设计文档 123）
#include "srgb_lut.h"
#include "tiff16_reader.h"

// `validate_delta` is not on the C surface. The preflight below calls the same
// function `spk_set_params` calls, so a bad key is rejected before the engine's
// parameter tree is touched (设计文档 01 §3.5).
#include "core/json.hpp"
#include "core/params.hpp"

namespace {

std::mutex g_mu;
spk_engine* g_engine = nullptr;
std::string g_init_json = "{\"ok\":false,\"error\":\"engineInit has not run\"}";
std::string g_last_log_path;

// One entry per `openSession`. Tokens are a self-incrementing integer rendered
// as a string; the map (and every field in it) is guarded by `g_mu`.
struct SessionSlot {
    spk_session* session = nullptr;
    std::string log_path;
    // Which tiers already hold a negative in *this* session. `spk_reprint` on a
    // tier without one silently runs the film side and reports reprint=0
    // (engine.cpp:1232), so `render(reprint=true)` on a cold tier is downgraded
    // to `spk_render` here instead of pretending to be a 348 ms reprint.
    std::set<std::string> ready_tiers;

    // FR-105①：撤销调色不许再进引擎，所以最近一次 live 的 16bit 帧留在这里。
    // 只留一档（后一次 render 覆盖前一次），且只在 live 档且体积可控时留——
    // 3400/6000 档动辄 60–100 MB，留着就破了 PRD §7.5 的内存预算。
    std::vector<uint16_t> grade16;
    uint32_t grade_w = 0;
    uint32_t grade_h = 0;
    uint32_t grade_stride = 0;
    std::string grade_tier;

    // v0.54.1 / B3：live 档的 RGBA8 直接从内存交给 ArkTS，**不落盘再读回**。
    // 为什么：旧链路是 `write_rgba8` 写 `<log>.rgba`，ArkTS 再 `fs.readSync` 整帧读回
    // 去 `createPixelMapSync` —— 每帧多一次整帧写盘 + 一次整帧读盘（1600 档 13.6 MB，
    // 24 MP 档 192 MB），这就是「每帧卡顿」与「导出末段卡死」的来源。
    // 现在同一趟转换直接写进这个 vector，`takeFrame` 以 **external ArrayBuffer**
    // （零拷贝）交出去，交出去的同时把所有权转给 ArrayBuffer 的 finalizer。
    std::vector<unsigned char> frame8;
    uint32_t frame_w = 0;
    uint32_t frame_h = 0;

    // v0.47.5：诊断页要按阶段显示耗时。convert/open 在 openSession 里就测过，
    // 但当时只写进日志；存一份快照让 render 的返回 JSON 能带出去（不必二次测量）。
    double open_convert_ms = 0.0;
    double open_ms = 0.0;
};

// 缓存上限：按 live 档（长边 1600）的 3:2 与 1:1 都放得下，宽于 48 MB 就不留。
constexpr size_t kGradeCacheMaxBytes = 48u << 20;

std::map<std::string, SessionSlot> g_sessions;
uint64_t g_next_token = 0;

// ---------------------------------------------------------------------------
// v0.54.0 / B1 + B2：渲染期的**真实进度**与**取消**，都不许拿 `g_mu`。
//
// 为什么：`RenderSession` 从 `spk_render` 到 `write_rgba8` 全程持有 `g_mu`，ArkTS 侧
// 之前只能靠 `setInterval` 假爬进度（`EditorVM.startCreep`），所以进度条「前面慢、
// 后面一下跳满」。真进度必须能在渲染进行中读到 `spk_progress` 的快照；取消必须能在
// 渲染进行中打到 `spk_cancel`（引擎侧本来就从另一线程调，见 spk_engine.h:384）。
//
// 锁与生命周期：
//   · `g_active.session` / `g_active.token` 由渲染线程在**持有 g_mu 时**发布，也在
//     持锁时清空；轮询/取消只读原子量，永不阻塞渲染。
//   · `g_active.pollers` 是租约计数：轮询/取消先 +1、再复查指针、用完 -1。
//     `CloseSession` 在释放 `spk_session` 之前先把指针置空，再等计数归零 ——
//     于是「轮询拿着旧指针时会话被关掉」这个 use-after-free 被排除了。
// ---------------------------------------------------------------------------
struct ActiveRender {
    std::atomic<spk_session*> session{nullptr};
    std::atomic<uint64_t> token{0};
    std::atomic<int> pollers{0};
};
ActiveRender g_active;

// 拿到一份「会话还在、且不会被释放」的渲染期句柄；nullptr = 当前没有在渲染。
spk_session* acquire_active(uint64_t token_filter) {
    g_active.pollers.fetch_add(1, std::memory_order_acquire);
    spk_session* s = g_active.session.load(std::memory_order_acquire);
    if (s == nullptr ||
        (token_filter != 0 && g_active.token.load(std::memory_order_relaxed) != token_filter)) {
        g_active.pollers.fetch_sub(1, std::memory_order_release);
        return nullptr;
    }
    return s;
}

void release_active() {
    g_active.pollers.fetch_sub(1, std::memory_order_release);
}

// 渲染线程在持 g_mu 时调用：发布 / 撤回当前在途渲染。
void publish_active(spk_session* s, uint64_t token) {
    g_active.token.store(token, std::memory_order_relaxed);
    g_active.session.store(s, std::memory_order_release);
}

void withdraw_active() {
    g_active.session.store(nullptr, std::memory_order_release);
    g_active.token.store(0, std::memory_order_relaxed);
    while (g_active.pollers.load(std::memory_order_acquire) != 0) {
        std::this_thread::sleep_for(std::chrono::microseconds(200));
    }
}

uint64_t token_number(const std::string& token) {
    return std::strtoull(token.c_str(), nullptr, 10);
}

// 作用域租约：进入 = 发布「这个会话正在渲染」，离开 = 撤回并等轮询者放手。
struct ActiveLease {
    ActiveLease(spk_session* s, uint64_t token) { publish_active(s, token); }
    ~ActiveLease() { withdraw_active(); }
    ActiveLease(const ActiveLease&) = delete;
    ActiveLease& operator=(const ActiveLease&) = delete;
};

double now_ms() {
    using clock = std::chrono::steady_clock;
    static const auto t0 = clock::now();
    return std::chrono::duration<double, std::milli>(clock::now() - t0).count();
}

// v0.49.2 / P-A：进程级持久线性缓冲。
//
// 为什么：16 MP（4640×3472）的 f32×3 是 193.3 MB。改前每次 openSession 都建一个
// 局部 `std::vector<float>`：`resize` 分配 → 值初始化把 193.3 MB 全写成 0 → 转换器再
// 把每个元素覆盖一遍 → 函数返回即 munmap。清零这一趟下游从不读（每个元素都会被查表
// 值覆盖），是纯浪费；同尺寸第二次导入还要再付一遍 mmap 与 ~47k 次缺页。
//
// 现在按容量只增不减地复用：`size() >= need` 时 resize 是 0 次分配、0 次清零；仅在
// 需要更大时才增长（只清零新增的尾巴）。不 shrink —— 缩小画幅时尾部留着不读，换回
// 大画幅时再省一次分配。
//
// 锁：taskpool 上的 openSession / renderSample 可能并发，转换与 `spk_open` 上传期间
// 必须独占这块缓冲（`spk_open` 不持有调用方指针，返回后即可复用，见 engine.cpp:187）。
std::mutex g_linear_mu;
std::vector<float> g_linear_buf;

// 持锁的缓冲租约：构造 = 等待 + 必要时扩容（alloc_ms 含清零），析构 = 解锁。
// 生命周期必须覆盖 `spk_open`（那一步读 `data()` 上传），因此调用点用函数作用域持有。
class LinearLease {
public:
    explicit LinearLease(size_t need) : lock_(g_linear_mu), reused_(g_linear_buf.size() >= need) {
        const double t0 = now_ms();
        if (!reused_) g_linear_buf.resize(need);
        alloc_ms_ = now_ms() - t0;
    }
    ~LinearLease() = default;
    LinearLease(const LinearLease&) = delete;
    LinearLease& operator=(const LinearLease&) = delete;

    float* data() { return g_linear_buf.data(); }
    double alloc_ms() const { return alloc_ms_; }
    bool reused() const { return reused_; }

private:
    std::unique_lock<std::mutex> lock_;
    bool reused_ = false;
    double alloc_ms_ = 0.0;
};

bool is_ascii_path(const std::string& s) {
    if (s.empty()) return false;
    for (unsigned char c : s) {
        if (c < 0x20 || c > 0x7e) return false;
    }
    return true;
}

std::string json_escape(const std::string& in) {
    std::string out;
    out.reserve(in.size() + 16);
    for (char c : in) {
        switch (c) {
            case '"': out += "\\\""; break;
            case '\\': out += "\\\\"; break;
            case '\n': out += "\\n"; break;
            case '\r': out += "\\r"; break;
            case '\t': out += "\\t"; break;
            default:
                if (static_cast<unsigned char>(c) < 0x20) {
                    char buf[8];
                    std::snprintf(buf, sizeof buf, "\\u%04x", static_cast<unsigned char>(c));
                    out += buf;
                } else {
                    out += c;
                }
        }
    }
    return out;
}

napi_value make_string(napi_env env, const std::string& s) {
    napi_value ret = nullptr;
    napi_create_string_utf8(env, s.c_str(), s.size(), &ret);
    return ret;
}

std::string get_string_arg(napi_env env, napi_value value) {
    size_t len = 0;
    if (napi_get_value_string_utf8(env, value, nullptr, 0, &len) != napi_ok) return {};
    std::string out(len, '\0');
    if (len > 0 && napi_get_value_string_utf8(env, value, &out[0], len + 1, &len) != napi_ok) {
        return {};
    }
    out.resize(len);
    return out;
}

// Every line is written and flushed immediately: an OOM kill loses nothing
// that was already measured.
void log_line(std::FILE* log, double start, const char* tag, const char* fmt, ...) {
    if (!log) return;
    char detail[2048];
    va_list ap;
    va_start(ap, fmt);
    std::vsnprintf(detail, sizeof detail, fmt, ap);
    va_end(ap);
    std::fprintf(log, "[%.1f] %s: %s\n", now_ms() - start, tag, detail);
    std::fflush(log);
}

// 定长 `char buf[N]` + snprintf 是本项目踩过的坑：`setParams` 的 applied 列表在
// 首帧会带上全部 27 个键（约 600 字节），512 字节的缓冲会把 JSON 从中间截断，
// 宿主只报 `Unexpected end Text in JSON`，日志里却显示 "applied 27 项、成功"。
// 这里一律先量长度再分配，不再猜上限。
std::string fmt_string(const char* fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    const int needed = std::vsnprintf(nullptr, 0, fmt, ap);
    va_end(ap);
    if (needed <= 0) return std::string();
    std::string out;
    out.resize(static_cast<size_t>(needed));
    va_start(ap, fmt);
    std::vsnprintf(&out[0], out.size() + 1, fmt, ap);
    va_end(ap);
    return out;
}

// v0.54.0 审计 A6/A8：会话里引擎**实际**在用的 C/M/Y 中性滤镜值。
// 开会话与换相纸都会跑 digest()，按内置滤镜表覆盖这三个值；ArkTS 原来写死 0/65/55，
// 界面读数与引擎对不上，换相纸后用户手调的值也会被静默丢掉。这里把真值交回去。
// 返回 `"neutral":{"c":..,"m":..,"y":..}`（不含外层花括号）；读不到时返回空串。
std::string neutral_fragment(spk_session* session) {
    char* params_json = nullptr;
    if (spk_get_params(session, &params_json) != SPK_OK || params_json == nullptr) return std::string();
    spk::Json params;
    std::string parse_error;
    const bool parsed = spk::Json::parse(params_json, params, parse_error);
    spk_string_free(params_json);
    if (!parsed || !params.has("c_filter_neutral") || !params.has("m_filter_neutral") ||
        !params.has("y_filter_neutral")) {
        return std::string();
    }
    return fmt_string("\"neutral\":{\"c\":%.4f,\"m\":%.4f,\"y\":%.4f}",
                      params.at("c_filter_neutral").as_double(),
                      params.at("m_filter_neutral").as_double(),
                      params.at("y_filter_neutral").as_double());
}

bool is_tier_name(const std::string& tier) {
    return tier == "live" || tier == "preview" || tier == "full";
}

uint64_t json_u64(const char* json, const char* key) {
    if (!json) return 0;
    const char* p = std::strstr(json, key);
    if (!p) return 0;
    p = std::strchr(p, ':');
    if (!p) return 0;
    return std::strtoull(p + 1, nullptr, 10);
}

// G9：带符号的数值字段（色调 −100..100；json_u64 会把负号吃掉）。
// 与 json_u64 一样只认「一行 ASCII JSON」里的第一个匹配键，不做完整解析。
double json_number(const char* json, const char* key) {
    if (!json) return 0.0;
    const char* p = std::strstr(json, key);
    if (!p) return 0.0;
    p = std::strchr(p, ':');
    if (!p) return 0.0;
    return std::strtod(p + 1, nullptr);
}

std::string engine_error(spk_engine* engine) {
    const char* e = spk_last_error(engine);
    return e ? std::string(e) : std::string("unknown engine error");
}

napi_value EngineInit(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc < 1) {
        return make_string(env, "{\"ok\":false,\"stage\":\"args\",\"error\":\"engineInit(resourcesDir)\"}");
    }
    const std::string resources = get_string_arg(env, args[0]);
    if (!is_ascii_path(resources)) {
        return make_string(env,
            "{\"ok\":false,\"stage\":\"args\",\"error\":\"resources dir must be a non-empty ASCII path\"}");
    }

    std::lock_guard<std::mutex> lock(g_mu);
    if (g_engine != nullptr) {
        return make_string(env, g_init_json);
    }

    const double t_create0 = now_ms();
    spk_engine* engine = spk_engine_create(resources.c_str(), nullptr);
    const double create_ms = now_ms() - t_create0;
    if (engine == nullptr) {
        const std::string error = engine_error(nullptr);
        g_init_json = "{\"ok\":false,\"stage\":\"create\",\"create_ms\":" +
                      std::to_string(create_ms) + ",\"error\":\"" + json_escape(error) + "\"}";
        return make_string(env, g_init_json);
    }

    const char* caps = spk_capabilities(engine);
    const std::string capabilities = caps ? caps : "{}";

    const double t_warm0 = now_ms();
    char* warm_json = nullptr;
    const spk_status warm_st =
        spk_warm_up(engine, "kodak_portra_400", "kodak_portra_endura", &warm_json);
    const double warm_ms = now_ms() - t_warm0;
    const std::string warm_error = warm_st == SPK_OK ? "" : engine_error(engine);
    if (warm_json) spk_string_free(warm_json);

    if (warm_st != SPK_OK) {
        spk_engine_destroy(engine);
        g_init_json = "{\"ok\":false,\"stage\":\"warm_up\",\"create_ms\":" +
                      std::to_string(create_ms) + ",\"warm_up_ms\":" +
                      std::to_string(warm_ms) + ",\"error\":\"" +
                      json_escape(warm_error) + "\"}";
        return make_string(env, g_init_json);
    }

    g_engine = engine;
    g_init_json = "{\"ok\":true,\"create_ms\":" + std::to_string(create_ms) +
                  ",\"warm_up_ms\":" + std::to_string(warm_ms) +
                  ",\"capabilities\":" + capabilities + "}";
    return make_string(env, g_init_json);
}

napi_value EngineStatus(napi_env env, napi_callback_info) {
    std::lock_guard<std::mutex> lock(g_mu);
    return make_string(env, g_init_json);
}

napi_value MemoryReport(napi_env env, napi_callback_info) {
    std::lock_guard<std::mutex> lock(g_mu);
    if (g_engine == nullptr) {
        return make_string(env, "{\"ok\":false,\"error\":\"engine not initialised\"}");
    }
    const char* report = spk_memory_report(g_engine);
    return make_string(env, report ? report : "{\"total_bytes\":0}");
}

// v0.47.5：诊断页在渲染后重新读一次能力面。`engineInit` 的 caps 是冷启动快照，
// 那时 `session_cache.hits/misses` 必然是 0；渲染后再读才是「本次渲染」的计数。
napi_value EngineCapabilities(napi_env env, napi_callback_info) {
    std::lock_guard<std::mutex> lock(g_mu);
    if (g_engine == nullptr) {
        return make_string(env, "{\"ok\":false,\"error\":\"engine not initialised\"}");
    }
    const char* caps = spk_capabilities(g_engine);
    return make_string(env, caps ? caps : "{}");
}

// renderSample(rgba, width, height, logPath, paramsJson) -> JSON.
//
// `rgba` is the tightly packed RGBA_8888 ArrayBuffer produced by ImageKit on
// the ArkTS side. It is converted to linear float32 here (sRGB EOTF, alpha
// dropped), which is exactly what `spk_open` expects.
//
// `paramsJson` is the flat spk_open parameter object built by engineService
// (`{"film_stock":..,"print_stock":..,"preview_long_edge":..,..}`). It is passed
// through verbatim so the UI can switch stock without a second native entry
// point; a missing 5th argument keeps the M1 defaults.
napi_value RenderSample(napi_env env, napi_callback_info info) {
    size_t argc = 5;
    napi_value args[5] = {nullptr, nullptr, nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc < 4) {
        return make_string(env,
            "{\"ok\":false,\"error\":\"renderSample(rgba, width, height, logPath[, paramsJson]) requires 4 arguments\"}");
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
        return make_string(env, "{\"ok\":false,\"error\":\"argument 1 must be an RGBA ArrayBuffer\"}");
    }
    const std::string log_path = get_string_arg(env, args[3]);
    if (!is_ascii_path(log_path) || width == 0 || height == 0) {
        return make_string(env,
            "{\"ok\":false,\"error\":\"logPath must be ASCII; width/height must be positive\"}");
    }
    const size_t need = size_t(width) * height * 4;
    if (bytes < need) {
        return make_string(env, "{\"ok\":false,\"error\":\"RGBA buffer is shorter than width*height*4\"}");
    }

    // One line of JSON, ASCII only: the engine parses it as UTF-8 and the log
    // file keeps `[ms] tag: detail` one-line format.
    std::string params =
        "{\"input_color_space\":\"sRGB\",\"output_color_space\":\"sRGB\","
        "\"film_stock\":\"kodak_portra_400\",\"print_stock\":\"kodak_portra_endura\","
        "\"preview_long_edge\":1600}";
    if (argc >= 5) {
        const std::string given = get_string_arg(env, args[4]);
        if (!given.empty()) {
            if (given.front() != '{' || !is_ascii_path(given) ||
                given.find('\n') != std::string::npos) {
                return make_string(env,
                    "{\"ok\":false,\"stage\":\"args\",\"error\":\"paramsJson must be one ASCII line of JSON\"}");
            }
            params = given;
        }
    }

    // v0.49.2 / P-A：转换要拿持久缓冲锁，而下面的引擎调用要拿 `g_mu`。
    // 两把锁的顺序统一为「先缓冲锁、后 g_mu」（openSession 同序），否则与持有
    // `g_mu` 再等缓冲锁的路径会死锁。先在短临界区里确认引擎在，避免白转一遍。
    {
        std::lock_guard<std::mutex> guard(g_mu);
        if (g_engine == nullptr) {
            return make_string(env, "{\"ok\":false,\"error\":\"engine not initialised\"}");
        }
    }
    const double start = now_ms();

    // sRGB EOTF, not 2.2. The engine's input space is linear float32 RGB.
    // v0.47.4: 256-entry LUT + row-banded threads (was 48 M std::pow = 1.6 s).
    // v0.49.2: 持久缓冲复用；alloc_ms（分配/清零）与 fill_ms（纯转换）分开计时。
    LinearLease linear(size_t(width) * height * 3);
    const double t_fill0 = now_ms();
    const int convert_threads =
        latent_srgb::rgba8_to_linear_into(raw, width, height, linear.data());
    const double fill_ms = now_ms() - t_fill0;
    const double convert_ms = linear.alloc_ms() + fill_ms;

    std::lock_guard<std::mutex> lock(g_mu);
    if (g_engine == nullptr) {
        return make_string(env, "{\"ok\":false,\"error\":\"engine not initialised\"}");
    }

    std::FILE* log = std::fopen(log_path.c_str(), "a");
    g_last_log_path = log_path;
    log_line(log, start, "render", "start input=%ux%u (%zu bytes)", width, height, bytes);
    log_line(log, start, "convert",
             "RGBA8 -> linear f32 in %.1f ms (alloc_ms=%.1f fill_ms=%.1f) px=%zu threads=%d reuse=%d",
             convert_ms, linear.alloc_ms(), fill_ms, size_t(width) * height, convert_threads,
             linear.reused() ? 1 : 0);

    spk_image image{linear.data(), width, height, 3};
    log_line(log, start, "params", "%s", params.c_str());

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
    log_line(log, start, "spk_open", "OK in %.1f ms", open_ms);
    if (open_json) spk_string_free(open_json);

    spk_result result{};
    const double t_render0 = now_ms();
    const spk_status st = spk_render(session, "live", &result);
    const double wall_ms = now_ms() - t_render0;
    if (st != SPK_OK) {
        const std::string error = engine_error(g_engine);
        log_line(log, start, "spk_render", "FAILED status=%d in %.1f ms: %s", int(st), wall_ms,
                 error.c_str());
        spk_session_release(session);
        if (log) std::fclose(log);
        return make_string(env, "{\"ok\":false,\"stage\":\"render\",\"status\":" +
                                    std::to_string(int(st)) + ",\"error\":\"" +
                                    json_escape(error) + "\"}");
    }

    const uint32_t rw = result.width;
    const uint32_t rh = result.height;
    const uint32_t stride = result.row_stride_px > 0 ? result.row_stride_px : rw;
    const double result_ms = result.elapsed_ms;
    const int reprint = int(result.reprint);
    log_line(log, start, "render", "engine %.1f ms wall %.1f ms result=%ux%u stride=%u",
             result_ms, wall_ms, rw, rh, stride);

    // RGBA16 -> RGBA8 by row, honoring row_stride_px (which may exceed width).
    // ★ 走同一支核：`renderSample` 是诊断页用的，不带调色参数，因此永远是中性
    //   路径（输出与 v0.34.x 逐字节相同）；带调色的路径是 `render` / `regrade`。
    std::vector<unsigned char> rgba8(size_t(rw) * rh * 4);
    latent_grade::rgba16_to_rgba8(result.rgba16, stride, rw, rh, latent_grade::Grade(),
                                  rgba8.data());
    const std::string rgba_path = log_path + ".rgba";
    bool wrote_pixels = false;
    {
        std::ofstream out(rgba_path, std::ios::binary | std::ios::trunc);
        if (out) {
            out.write(reinterpret_cast<const char*>(rgba8.data()),
                      std::streamsize(rgba8.size()));
            wrote_pixels = static_cast<bool>(out);
        }
    }
    log_line(log, start, "pixels", "%s (%ux%u RGBA8) %s", rgba_path.c_str(), rw, rh,
             wrote_pixels ? "written" : "WRITE FAILED");

    const char* mem = spk_memory_report(g_engine);
    const uint64_t total_bytes = json_u64(mem, "\"total_bytes\"");
    log_line(log, start, "RENDER OK", "tier=live %ux%u %.1fms pool=%llu", rw, rh,
             result_ms, static_cast<unsigned long long>(total_bytes));

    spk_result_free(&result);
    spk_session_release(session);

    if (log) std::fclose(log);

    return make_string(env, fmt_string(
                  "{\"ok\":true,\"tier\":\"live\",\"width\":%u,\"height\":%u,"
                  "\"elapsed_ms\":%.1f,\"reprint\":%d,\"total_bytes\":%llu,"
                  "\"rgba_path\":\"%s\",\"log_path\":\"%s\"}",
                  rw, rh, result_ms, reprint,
                  static_cast<unsigned long long>(total_bytes),
                  json_escape(rgba_path).c_str(), json_escape(log_path).c_str()));
}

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

    // v0.49.2 / P-A：持久线性缓冲（见文件上方 `LinearLease` 注释）。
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

// ---------------------------------------------------------------------------
// M6 / FR-20 — 16bit 输入
// probeImage(path)                     -> {ok,width,height,channels,bitDepth,
//                                          dynamicRange,compression,photometric,
//                                          predictor,reason}
// prepare(tiffPath, optsJson, logPath) -> {ok,token,width,height,fileBits,
//                                          bufferBits,dynamicRange,gamut,levels,
//                                          scaled,previewPath,trace,reason}
// openSessionLinear(token, paramsJson, logPath) -> openSession 的同一份返回
// inspectPrepared(token)               -> {ok,width,height,fileBits,codes,floats}
// releasePrepared(token)               -> {ok}
//
// 为什么要有 `prepare` 这一步：16bit TIFF 必须先由我们自己解码（Image Kit 只
// 认内嵌预览），而解码结果是一份 24MP×3 的 float 缓冲。把它留在这里、只把 token
// 交给 ArkTS，中间就不用再过一次 8bit 打包/拷贝 —— 这正是 FR-20 要省掉的那一步。
// ---------------------------------------------------------------------------

struct PreparedSlot {
    std::vector<float> rgb;  // 0..1 线性光 sRGB，3 通道交错
    uint32_t width = 0;
    uint32_t height = 0;
    uint16_t file_bits = 0;  // 源文件位深；缓冲本身是 float32
    std::string gamut = "srgb";
    latent_linear::Fidelity fidelity{};
};

std::map<std::string, PreparedSlot> g_prepared;

// 只认 `"key":"value"` 这种扁平字符串，够用且不引第三方 JSON 库。
std::string json_string_field(const std::string& json, const char* key) {
    const std::string needle = std::string("\"") + key + "\"";
    size_t p = json.find(needle);
    if (p == std::string::npos) return {};
    p = json.find(':', p + needle.size());
    if (p == std::string::npos) return {};
    ++p;
    while (p < json.size() && (json[p] == ' ' || json[p] == '\t')) ++p;
    if (p >= json.size() || json[p] != '"') return {};
    const size_t e = json.find('"', p + 1);
    if (e == std::string::npos) return {};
    return json.substr(p + 1, e - p - 1);
}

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
    // 8 = 4 个必填 + grade/lgg/curves/hsl。少写一个的代价是**静默丢参**：napi_get_cb_info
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
    // `rgba_path` 回空串，ArkTS 侧据此知道「这一帧不在地磁盘上」。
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
        return make_string(env, "{\"ok\":false,\"stage\":\"pixels\",\"error\":\"rgba16 was empty or the file could not be written\"}");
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
static void free_owned_frame(napi_env /*env*/, void* /*data*/, void* hint) {
    delete static_cast<std::vector<unsigned char>*>(hint);
}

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

napi_value FrameSize(napi_env env, napi_callback_info info) {
    // `{width, height}` of the frame currently held in memory (0,0 = none).
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc < 1) return make_string(env, "{\"ok\":false,\"error\":\"frameSize(token)\"}");
    const std::string token = get_string_arg(env, args[0]);
    std::lock_guard<std::mutex> lock(g_mu);
    auto it = g_sessions.find(token);
    if (it == g_sessions.end()) {
        return make_string(env, "{\"ok\":false,\"stage\":\"session\"}");
    }
    return make_string(env, fmt_string("{\"ok\":true,\"width\":%u,\"height\":%u,\"bytes\":%zu}",
                                       it->second.frame_w, it->second.frame_h,
                                       it->second.frame8.size()));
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

// v0.49.2 / P-C：trimPool() -> {ok, freed_bytes, ms}
// 只在「真的离开编辑器」时调用：`spk_session_release` 现在默认保留池（同尺寸重开
// 不再重付 773 MB 的首次触碰），所以回收由 App 显式发起。
napi_value TrimPool(napi_env env, napi_callback_info) {
    std::lock_guard<std::mutex> lock(g_mu);
    if (g_engine == nullptr) {
        return make_string(env, "{\"ok\":false,\"error\":\"engine not initialised\"}");
    }
    const double t0 = now_ms();
    const size_t freed = spk_trim_pool(g_engine);
    return make_string(env, fmt_string("{\"ok\":true,\"freed_bytes\":%lld,\"ms\":%.1f}",
                                      static_cast<long long>(freed), now_ms() - t0));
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

// ---------------------------------------------------------------------------
// FR-15 / M5: the Digital Intermediate (16-bit TIFF) and the .cube.
// ---------------------------------------------------------------------------

// Classic (little-endian) TIFF, uncompressed, 16 bits per sample, RGB, one
// strip, and **no ICC (tag 34675) and no EXIF IFD (tag 34665)**.
//
// Why hand-written bytes: the engine's own writer refuses to build outside
// Windows (`src/io/image_writer.cpp:129-137`), and it always embeds an sRGB
// profile -- exactly what a DI must not have. The pixels are Cineon codes in
// the session's working primaries, so a profile would make a viewer convert
// them silently and the file would no longer measure as the engine rendered.
//
// Tag order must be ascending (TIFF 6.0 §2); SHORT arrays with 3 samples do
// not fit the 4-byte inline value, so they live after the IFD.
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
        void* data = nullptr;
        size_t n = 0;
        if (napi_get_arraybuffer_info(env, v, &data, &n) != napi_ok || (data == nullptr && n > 0)) {
            napi_throw_error(env, "4449", "optional metadata buffer is detached");
            return false;
        }
        *out = static_cast<const uint8_t*>(data);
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
    // 可选的元数据：`make|model|software|description|date_time|exposure|fnum|iso|focal|lens`
    // （v0.33.0 起前 5 段；v0.49.0 追加源图参数 5 段，旧调用少传的段按空串处理）。
    // 用竖线而不是 JSON：定长字段不需要解析器，而 NAPI 边界上少一个 JSON 依赖就少
    // 一处能崩的地方（描述里不可能出现 `|`，日期/品牌名都是我们自己的字面量）。
    latent_di::Meta meta;
    bool has_meta = false;
    if (argc >= 4) {
        const std::string packed = get_string_arg(env, args[3]);
        if (!packed.empty()) {
            std::string* slots[10] = {&meta.make, &meta.model, &meta.software, &meta.description,
                                      &meta.date_time, &meta.exposure_time, &meta.f_number,
                                      &meta.iso, &meta.focal_length, &meta.lens_model};
            size_t at = 0;
            for (int i = 0; i < 10 && at <= packed.size(); ++i) {
                const size_t bar = packed.find('|', at);
                const size_t end = bar == std::string::npos ? packed.size() : bar;
                *slots[i] = packed.substr(at, end - at);
                at = end + 1;
            }
            has_meta = !meta.date_time.empty();
        }
    }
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
    bool has_meta = false;
    if (argc >= 4) {
        const std::string packed = get_string_arg(env, args[3]);
        if (!packed.empty()) {
            std::string* slots[10] = {&meta.make, &meta.model, &meta.software, &meta.description,
                                      &meta.date_time, &meta.exposure_time, &meta.f_number,
                                      &meta.iso, &meta.focal_length, &meta.lens_model};
            size_t at = 0;
            for (int i = 0; i < 10 && at <= packed.size(); ++i) {
                const size_t bar = packed.find('|', at);
                const size_t end = bar == std::string::npos ? packed.size() : bar;
                *slots[i] = packed.substr(at, end - at);
                at = end + 1;
            }
            has_meta = !meta.date_time.empty();
        }
    }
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

napi_value ExportLog(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    napi_value ret = nullptr;
    if (argc < 1) {
        napi_create_int32(env, -1, &ret);
        return ret;
    }
    const std::string target = get_string_arg(env, args[0]);
    napi_create_int32(env, -1, &ret);
    if (!is_ascii_path(target)) return ret;

    std::lock_guard<std::mutex> lock(g_mu);
    if (g_last_log_path.empty()) return ret;
    std::ifstream in(g_last_log_path, std::ios::binary);
    std::ofstream out(target, std::ios::binary | std::ios::trunc);
    if (!in || !out) return ret;
    out << in.rdbuf();
    if (!out) return ret;
    out.flush();
    const auto size = out.tellp();
    napi_create_int32(env, static_cast<int32_t>(size), &ret);
    return ret;
}

napi_value Init(napi_env env, napi_value exports) {
    napi_property_descriptor desc[] = {
        {"engineInit", nullptr, EngineInit, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"engineStatus", nullptr, EngineStatus, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"renderSample", nullptr, RenderSample, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"openSession", nullptr, OpenSession, nullptr, nullptr, nullptr, napi_default, nullptr},
        // M6 / FR-20：16bit TIFF 输入（自写解码 + 不经 8bit 中间态）
        {"probeImage", nullptr, ProbeImage, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"prepare", nullptr, PrepareImage, nullptr, nullptr, nullptr, napi_default, nullptr},
        // FR-20b / M7：RAW 输入（LibRaw 0.22.2，独立 libraw.so）
        {"probeRaw", nullptr, ProbeRaw, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"prepareRaw", nullptr, PrepareRaw, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"openSessionLinear", nullptr, OpenSessionLinear, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"inspectPrepared", nullptr, InspectPrepared, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"releasePrepared", nullptr, ReleasePrepared, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"setParams", nullptr, SetParams, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"render", nullptr, RenderSession, nullptr, nullptr, nullptr, napi_default, nullptr},
        // FR-104/105：调色快路径（16bit 帧重跑调色，不进引擎）
        {"regrade", nullptr, Regrade, nullptr, nullptr, nullptr, napi_default, nullptr},
        // mock 预览用：8bit 就地调色（展开 <<8，中性逐字节不变）
        {"gradeRgba8", nullptr, GradeRgba8, nullptr, nullptr, nullptr, napi_default, nullptr},
        // v0.54.0 / B1 + B2：渲染期真进度与取消（都不拿 g_mu）
        {"renderProgress", nullptr, RenderProgress, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"cancelRender", nullptr, CancelRender, nullptr, nullptr, nullptr, napi_default, nullptr},
        // v0.54.1 / B3：live 帧零拷贝回传（配合 render 的第 9 个参数 inMemory）
        {"takeFrame", nullptr, TakeFrame, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"frameSize", nullptr, FrameSize, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"closeSession", nullptr, CloseSession, nullptr, nullptr, nullptr, napi_default, nullptr},
        // v0.49.2 / P-C：离场显式归还空闲显存池（保留池策略的配套）
        {"trimPool", nullptr, TrimPool, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"solve", nullptr, SolveSession, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sceneLatitude", nullptr, SceneLatitude, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"renderDI", nullptr, RenderDI, nullptr, nullptr, nullptr, napi_default, nullptr},
        // G7：线性 DNG（16bit、未压缩、LinearRaw）
        {"exportDng", nullptr, ExportDng, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"encodeJpeg444", nullptr, EncodeJpeg444, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"exportCube", nullptr, ExportCube, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"memoryReport", nullptr, MemoryReport, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"engineCapabilities", nullptr, EngineCapabilities, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"exportLog", nullptr, ExportLog, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof desc / sizeof desc[0], desc);
    return exports;
}

}  // namespace

static napi_module latentModule = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = Init,
    .nm_modname = "latent",
    .nm_priv = nullptr,
    .reserved = {0},
};

extern "C" __attribute__((constructor)) void RegisterLatentModule(void) {
    napi_module_register(&latentModule);
}
