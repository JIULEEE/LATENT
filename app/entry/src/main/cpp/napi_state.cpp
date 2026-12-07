#include "napi_state.h"

#include <cstdarg>
#include <cstdlib>
#include <cstring>
#include <thread>

#include "core/json.hpp"

namespace latent_napi {

std::mutex g_mu;
spk_engine* g_engine = nullptr;
std::string g_init_json = "{\"ok\":false,\"error\":\"engineInit has not run\"}";
std::string g_last_log_path;

std::map<std::string, SessionSlot> g_sessions;
std::map<std::string, PreparedSlot> g_prepared;
uint64_t g_next_token = 0;

ActiveRender g_active;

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

double now_ms() {
    using clock = std::chrono::steady_clock;
    static const auto t0 = clock::now();
    return std::chrono::duration<double, std::milli>(clock::now() - t0).count();
}

LinearLease::LinearLease(size_t need) : lock_(g_linear_mu), reused_(g_linear_buf.size() >= need) {
    const double t0 = now_ms();
    if (!reused_) g_linear_buf.resize(need);
    alloc_ms_ = now_ms() - t0;
}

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

std::string engine_error(spk_engine* engine) {
    const char* e = spk_last_error(engine);
    return e ? std::string(e) : std::string("unknown engine error");
}

}  // namespace latent_napi
