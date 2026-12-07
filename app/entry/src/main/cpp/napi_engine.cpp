#include "napi_state.h"

#include <fstream>

namespace latent_napi {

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

}  // namespace latent_napi
