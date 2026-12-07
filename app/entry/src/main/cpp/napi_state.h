// Internal shared state, lease guards, and NAPI/JSON helpers for liblatent.so.
// Split from napi_init.cpp so domain translation units only include the headers
// they actually consume (e.g. grade_kernel.h in napi_session.cpp, dng/di_writer.h
// in napi_export.cpp, raw_source.h/tiff16_reader.h in napi_input.cpp).
#ifndef LATENT_NAPI_STATE_H_
#define LATENT_NAPI_STATE_H_

#include <napi/native_api.h>

#include <atomic>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <map>
#include <mutex>
#include <set>
#include <string>
#include <vector>

#include "linear_input.h"
#include "spektrafilm/spk_engine.h"

namespace latent_napi {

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
inline constexpr size_t kGradeCacheMaxBytes = 48u << 20;

struct PreparedSlot {
    std::vector<float> rgb;  // 0..1 线性光 sRGB，3 通道交错
    uint32_t width = 0;
    uint32_t height = 0;
    uint16_t file_bits = 0;  // 源文件位深；缓冲本身是 float32
    std::string gamut = "srgb";
    latent_linear::Fidelity fidelity{};
};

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

extern std::mutex g_mu;
extern spk_engine* g_engine;
extern std::string g_init_json;
extern std::string g_last_log_path;
extern std::map<std::string, SessionSlot> g_sessions;
extern std::map<std::string, PreparedSlot> g_prepared;
extern uint64_t g_next_token;
extern ActiveRender g_active;
extern std::mutex g_linear_mu;
extern std::vector<float> g_linear_buf;

// 拿到一份「会话还在、且不会被释放」的渲染期句柄；nullptr = 当前没有在渲染。
spk_session* acquire_active(uint64_t token_filter);
void release_active();
// 渲染线程在持 g_mu 时调用：发布 / 撤回当前在途渲染。
void publish_active(spk_session* s, uint64_t token);
void withdraw_active();
uint64_t token_number(const std::string& token);

// 作用域租约：进入 = 发布「这个会话正在渲染」，离开 = 撤回并等轮询者放手。
struct ActiveLease {
    ActiveLease(spk_session* s, uint64_t token) { publish_active(s, token); }
    ~ActiveLease() { withdraw_active(); }
    ActiveLease(const ActiveLease&) = delete;
    ActiveLease& operator=(const ActiveLease&) = delete;
};

double now_ms();

// 持锁的缓冲租约：构造 = 等待 + 必要时扩容（alloc_ms 含清零），析构 = 解锁。
// 生命周期必须覆盖 `spk_open`（那一步读 `data()` 上传），因此调用点用函数作用域持有。
class LinearLease {
public:
    explicit LinearLease(size_t need);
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

bool is_ascii_path(const std::string& s);
std::string json_escape(const std::string& in);
napi_value make_string(napi_env env, const std::string& s);
std::string get_string_arg(napi_env env, napi_value value);
void log_line(std::FILE* log, double start, const char* tag, const char* fmt, ...);
std::string fmt_string(const char* fmt, ...);
std::string neutral_fragment(spk_session* session);
bool is_tier_name(const std::string& tier);
uint64_t json_u64(const char* json, const char* key);
double json_number(const char* json, const char* key);
std::string json_string_field(const std::string& json, const char* key);
std::string engine_error(spk_engine* engine);

// Engine lifecycle & diagnostics (napi_engine.cpp)
napi_value EngineInit(napi_env env, napi_callback_info info);
napi_value EngineStatus(napi_env env, napi_callback_info info);
napi_value MemoryReport(napi_env env, napi_callback_info info);
napi_value EngineCapabilities(napi_env env, napi_callback_info info);
napi_value TrimPool(napi_env env, napi_callback_info info);
napi_value ExportLog(napi_env env, napi_callback_info info);

// Input probing & 16-bit/RAW preparation (napi_input.cpp)
napi_value ProbeImage(napi_env env, napi_callback_info info);
napi_value PrepareImage(napi_env env, napi_callback_info info);
napi_value ProbeRaw(napi_env env, napi_callback_info info);
napi_value PrepareRaw(napi_env env, napi_callback_info info);
napi_value InspectPrepared(napi_env env, napi_callback_info info);
napi_value ReleasePrepared(napi_env env, napi_callback_info info);

// Session lifecycle, rendering & grading (napi_session.cpp)
napi_value OpenSession(napi_env env, napi_callback_info info);
napi_value OpenSessionLinear(napi_env env, napi_callback_info info);
napi_value SetParams(napi_env env, napi_callback_info info);
napi_value RenderSession(napi_env env, napi_callback_info info);
napi_value Regrade(napi_env env, napi_callback_info info);
napi_value GradeRgba8(napi_env env, napi_callback_info info);
napi_value RenderProgress(napi_env env, napi_callback_info info);
napi_value CancelRender(napi_env env, napi_callback_info info);
napi_value TakeFrame(napi_env env, napi_callback_info info);
napi_value CloseSession(napi_env env, napi_callback_info info);
napi_value SolveSession(napi_env env, napi_callback_info info);
napi_value SceneLatitude(napi_env env, napi_callback_info info);

// Export & encoding (napi_export.cpp)
napi_value EncodeJpeg444(napi_env env, napi_callback_info info);
napi_value RenderDI(napi_env env, napi_callback_info info);
napi_value ExportDng(napi_env env, napi_callback_info info);
napi_value ExportCube(napi_env env, napi_callback_info info);

}  // namespace latent_napi

#endif  // LATENT_NAPI_STATE_H_
