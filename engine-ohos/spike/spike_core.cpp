// P0.5 spike core: measure the SpektraLab Vulkan engine on the device it runs on.
//
// v4 (2026-11-02): adds the two interaction-budget blanks v3 left open:
//   * stage 5 -- the print-LUT fast path at the `live` tier (1600 long edge);
//   * stage 6 -- continuous-drag throughput (10 print-exposure steps then 10
//     m_filter_shift steps), with the pool total printed every round;
//   * stage 7 -- the cold cost of a film swap / effect toggle at 1600 long edge;
//   * stage 8 -- M5-1: are scene latitude and the digital intermediate reachable
//     now that P-01 lifted the non-Apple refusal (return codes, not timings).
//   * stage 9 -- M5-2: does P-02's contrast mask reach the live render path now
//     that its host half compiles here and both Vulkan kernels are in the table.
//   * stage 10 -- M7a: P-03a's overscan geometry (no glyphs, no kernels yet).
//   * stage 11 -- M7c: P-03c's coverage rasteriser, driven with the layout the
//     engine reports (bbox, even-odd fill, blur, determinism).
//   * stage 12 -- M7f: P-03f's text raster. The 135 edge imprint string goes
//     through `ovs_text_width` and `ovs_rasterise` on the device: width in mm
//     and px, bbox, peak coverage, elapsed time.
// v3 (2026-11-02): the v2 probe returned the whole report only after the full
// matrix finished. On a real device an OOM kill near the end therefore lost
// every earlier measurement. This file now:
//   * appends every output line to `log_path` and flushes it immediately, so a
//     killed process leaves a complete log up to the last printed line;
//   * runs ONE stage per call (0 = base matrix, 1/2/3 = 12/24/45 MP, 4 = rerun
//     stage 0, 5/6/7 = live interaction budgets), with a fresh engine/session
//     per stage that is fully destroyed before the next one starts.
//
// Everything in the report is measured here; nothing is configured or guessed.
// Every data point is one line, so a screenshot / exported log reads cleanly.

#include "spike_core.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdarg>
#include <cstdio>
#include <cstring>
#include <ctime>
#include <new>
#include <vector>

#include "volk.h"
#include "spektrafilm/spk_engine.h"
#include "min_compute.h"
// Upstream's own wire-schema validator, used only for the preflight below: it
// is the same acceptance test `spk_open` applies to the same JSON string.
#include "core/params.hpp"
// P-03a's layout and P-03c's host rasteriser, called directly by stage 11: the
// geometry JSON is the only way to reach them through the C ABI, so the stage
// rebuilds `OverscanLayout` from the corners the engine reports.
#include "pipeline/pipeline.hpp"
#include "pipeline/overscan_host.hpp"
// P-01's gate itself, called directly by stage 8: the engine's own
// `windows_unported_delta_error`, which `spk_open` and `spk_set_params` consult
// before any GPU work. Unreachable through the C ABI on a host whose Vulkan the
// math probe refuses -- which is what the emulator is.
#include "pipeline/windows_unported.hpp"

namespace {

double now_ms() {
    using clock = std::chrono::steady_clock;
    static const auto t0 = clock::now();
    return std::chrono::duration<double, std::milli>(clock::now() - t0).count();
}

std::string g_out;
std::FILE* g_log = nullptr;
int g_live_engines = 0;   // engines created but not yet destroyed
int g_last_stage = -1;    // stage that ran before the current one
int g_previous_stage = -1;  // previous stage as seen by the current call

// Every report line goes through here: append to the in-memory report for the
// UI *and* write+flush to the log file. fflush() is what makes the file
// survive an OOM kill -- without it the last ~4 KB would still be in stdio's
// buffer and lost with the process.
void out(const char* fmt, ...) {
    char buf[4096];
    va_list ap;
    va_start(ap, fmt);
    const int n = std::vsnprintf(buf, sizeof buf, fmt, ap);
    va_end(ap);
    if (n <= 0) return;
    const size_t len = size_t(n) < sizeof buf ? size_t(n) : sizeof buf - 1;
    g_out.append(buf, len);
    if (g_log) {
        std::fwrite(buf, 1, len, g_log);
        std::fflush(g_log);
    }
}

std::string timestamp_now() {
    std::time_t t = std::time(nullptr);
    std::tm tm{};
#if defined(_WIN32)
    localtime_s(&tm, &t);
#else
    localtime_r(&t, &tm);
#endif
    char buf[64];
    std::strftime(buf, sizeof buf, "%Y-%m-%dT%H:%M:%S", &tm);
    return buf;
}

const char* device_type_name(VkPhysicalDeviceType t) {
    switch (t) {
        case VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU: return "integrated_gpu";
        case VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU:   return "discrete_gpu";
        case VK_PHYSICAL_DEVICE_TYPE_VIRTUAL_GPU:    return "virtual_gpu";
        case VK_PHYSICAL_DEVICE_TYPE_CPU:            return "cpu";
        default:                                     return "other";
    }
}

std::string version_string(uint32_t v) {
    char buf[64];
    std::snprintf(buf, sizeof buf, "%u.%u.%u (0x%08x)", VK_VERSION_MAJOR(v), VK_VERSION_MINOR(v),
                  VK_VERSION_PATCH(v), v);
    return buf;
}

void probe_vulkan() {
    out("\n=== [1] Vulkan physical device ===\n");
    VkResult r = volkInitialize();
    if (r != VK_SUCCESS) {
        out("volkInitialize failed: VkResult %d (no libvulkan.so?)\n", int(r));
        return;
    }
    VkApplicationInfo app{VK_STRUCTURE_TYPE_APPLICATION_INFO};
    app.apiVersion = VK_API_VERSION_1_0;
    VkInstanceCreateInfo ci{VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO};
    ci.pApplicationInfo = &app;
    VkInstance instance = VK_NULL_HANDLE;
    r = vkCreateInstance(&ci, nullptr, &instance);
    if (r != VK_SUCCESS) {
        out("vkCreateInstance failed: VkResult %d\n", int(r));
        return;
    }
    volkLoadInstance(instance);
    uint32_t count = 0;
    r = vkEnumeratePhysicalDevices(instance, &count, nullptr);
    out("vkEnumeratePhysicalDevices: %s, count=%u\n", r == VK_SUCCESS ? "OK" : "FAIL", count);
    if (r == VK_SUCCESS && count > 0) {
        std::vector<VkPhysicalDevice> devices(count);
        vkEnumeratePhysicalDevices(instance, &count, devices.data());
        for (uint32_t i = 0; i < count; ++i) {
            VkPhysicalDeviceProperties p{};
            vkGetPhysicalDeviceProperties(devices[i], &p);
            out("\n-- device[%u] --\n", i);
            out("deviceName        : %s\n", p.deviceName);
            out("deviceType        : %s (%d)\n", device_type_name(p.deviceType), int(p.deviceType));
            out("apiVersion        : %s\n", version_string(p.apiVersion).c_str());
            out("driverVersion     : %s\n", version_string(p.driverVersion).c_str());
            out("vendorID/deviceID : 0x%04x / 0x%04x\n", p.vendorID, p.deviceID);
            const VkPhysicalDeviceLimits& l = p.limits;
            out("maxStorageBufferRange              : %u  (%.2f MB)\n", l.maxStorageBufferRange,
                double(l.maxStorageBufferRange) / (1024.0 * 1024.0));
            out("maxComputeWorkGroupInvocations     : %u\n", l.maxComputeWorkGroupInvocations);
            out("maxComputeWorkGroupSize            : [%u, %u, %u]\n", l.maxComputeWorkGroupSize[0],
                l.maxComputeWorkGroupSize[1], l.maxComputeWorkGroupSize[2]);
            out("maxComputeWorkGroupCount           : [%u, %u, %u]\n", l.maxComputeWorkGroupCount[0],
                l.maxComputeWorkGroupCount[1], l.maxComputeWorkGroupCount[2]);
            out("maxPerStageDescriptorStorageBuffers: %u\n", l.maxPerStageDescriptorStorageBuffers);
            out("maxDescriptorSetStorageBuffers     : %u\n", l.maxDescriptorSetStorageBuffers);
            out("maxPerStageDescriptorSamplers      : %u\n", l.maxPerStageDescriptorSamplers);
            out("maxComputeSharedMemorySize         : %u\n", l.maxComputeSharedMemorySize);
            out("maxMemoryAllocationCount           : %u\n", l.maxMemoryAllocationCount);
            out("minStorageBufferOffsetAlignment    : %llu\n",
                (unsigned long long)l.minStorageBufferOffsetAlignment);
            out("nonCoherentAtomSize                : %llu\n",
                (unsigned long long)l.nonCoherentAtomSize);
        }
    }
    vkDestroyInstance(instance, nullptr);
}

// A synthetic frame: smooth gradient plus deterministic high-frequency noise,
// so grain/denoise paths see real detail. Float32 in [0,1]; `ch` is 3 or 4.
std::vector<float> make_frame(uint32_t w, uint32_t h, uint32_t ch) {
    std::vector<float> px(size_t(w) * h * ch);
    uint32_t seed = 0x12345678u;
    for (uint32_t y = 0; y < h; ++y) {
        for (uint32_t x = 0; x < w; ++x) {
            seed = seed * 1664525u + 1013904223u;
            const float n = float(seed >> 8) / float(1u << 24) - 0.5f;
            const float u = w > 1 ? float(x) / float(w - 1) : 0.0f;
            const float v = h > 1 ? float(y) / float(h - 1) : 0.0f;
            float* p = &px[(size_t(y) * w + x) * ch];
            p[0] = std::clamp(0.05f + 0.75f * u + 0.05f * n, 0.0f, 1.0f);
            p[1] = std::clamp(0.05f + 0.65f * v + 0.05f * n, 0.0f, 1.0f);
            p[2] = std::clamp(0.10f + 0.45f * (u * v) + 0.05f * n, 0.0f, 1.0f);
            if (ch == 4) p[3] = 1.0f;
        }
    }
    return px;
}

void print_error(spk_engine* engine, const char* what, spk_status st) {
    out("!! %s failed: status %d, error: %s\n", what, int(st), spk_last_error(engine));
}

void print_mem(spk_engine* engine, const char* tag) {
    out("  memory[%s]: %s\n", tag, spk_memory_report(engine));
}

// One measured case: three sequential renders. `force_first` makes run 1 call
// `spk_render` (which throws away the cached negative and re-develops it) and
// runs 2-3 call `spk_reprint` (the cached-negative fast path). Without it all
// three are reprints. Run 2's number is reported on its own because it is the
// steady-state reprint a UI edit actually pays.
struct Series {
    double   ms[3]     = {0, 0, 0};
    double   wall[3]   = {0, 0, 0};
    int      reprint[3] = {0, 0, 0};
    int      cached[3] = {0, 0, 0};
    uint32_t w[3]      = {0, 0, 0};
    uint32_t h[3]      = {0, 0, 0};
    bool     ok[3]     = {false, false, false};
    double   median    = 0;
    int      ok_count  = 0;
};

Series render_series(spk_engine* engine, spk_session* session, const char* tier, bool force_first,
                     const char* label) {
    Series s{};
    out("\n  [%s] tier=%s  path=%s\n", label, tier,
        force_first ? "run1 spk_render (cold negative), run2-3 spk_reprint"
                    : "run1-3 spk_reprint");
    for (int i = 0; i < 3; ++i) {
        spk_result r{};
        const double t0 = now_ms();
        const bool first = (i == 0 && force_first);
        const spk_status st = first ? spk_render(session, tier, &r) : spk_reprint(session, tier, &r);
        const double wall = now_ms() - t0;
        if (st != SPK_OK) {
            print_error(engine, first ? "spk_render" : "spk_reprint", st);
            continue;
        }
        s.ok[i] = true;
        s.ms[i] = r.elapsed_ms;
        s.wall[i] = wall;
        s.reprint[i] = r.reprint;
        s.cached[i] = r.negative_was_cached;
        s.w[i] = r.width;
        s.h[i] = r.height;
        out("    run %d: engine %9.2f ms  wall %9.2f ms  %ux%u  reprint=%d cached=%d\n", i + 1,
            r.elapsed_ms, wall, r.width, r.height, r.reprint, r.negative_was_cached);
        spk_result_free(&r);
        out("      memory after free: %s\n", spk_memory_report(engine));
    }
    std::vector<double> vals;
    for (int i = 0; i < 3; ++i) if (s.ok[i]) vals.push_back(s.ms[i]);
    s.ok_count = int(vals.size());
    if (!vals.empty()) {
        std::sort(vals.begin(), vals.end());
        s.median = vals[vals.size() / 2];
    }
    out("    => median(3): %.2f ms | run2(reprint): %.2f ms | ok %d/3\n", s.median,
        s.ok[1] ? s.ms[1] : -1.0, s.ok_count);
    return s;
}

// The emulator has no usable Vulkan (spk_engine_create refuses it at the math
// probe), so `spk_open` cannot be reached there. This runs the exact delta
// through the engine's own `validate_delta` before any GPU work, which is the
// same acceptance test `spk_open` applies -- so the parameter spelling is
// verified even on a host with no renderable device.
bool param_preflight(const char* delta_json) {
    spk::Json delta;
    std::string error, param;
    if (!spk::Json::parse(delta_json, delta, error)) {
        out("!! PARAM PREFLIGHT parse failed: %s\n", error.c_str());
        return false;
    }
    if (!spk::validate_delta(delta, error, param)) {
        out("!! PARAM PREFLIGHT rejected: %s (param '%s')\n", error.c_str(), param.c_str());
        return false;
    }
    out("PARAM PREFLIGHT: %s accepted by validate_delta (kFields)\n", delta_json);
    return true;
}

// Release helpers: keep the live-engine count in sync so the next stage can
// assert that the previous one really returned its memory.
void destroy_engine(spk_engine*& engine, const char* tag) {
    if (!engine) return;
    print_mem(engine, tag);
    spk_engine_destroy(engine);
    engine = nullptr;
    if (g_live_engines > 0) --g_live_engines;
    out("  engine destroyed; live_engines=%d (0 == all memory returned)\n", g_live_engines);
}

void release_session(spk_session*& session, const char* tag) {
    if (!session) return;
    spk_session_release(session);
    session = nullptr;
    out("  session released (%s); live_engines=%d\n", tag, g_live_engines);
}

void stage_precondition(int stage, const char* what) {
    const bool ok = (g_live_engines == 0);
    out("PRECONDITION stage %d (%s): live_engines=%d (expect 0), previous_stage=%d -> %s\n", stage,
        what, g_live_engines, g_previous_stage, ok ? "OK" : "BLOCKED");
}

bool stage0_allowed() {
    if (g_live_engines != 0) {
        out("!! refusing to start: %d engine(s) still live; a previous stage did not clean up\n",
            g_live_engines);
        return false;
    }
    return true;
}

// Stage 0 (and 4): device limits, create/warm up, 8 MP tier matrix, effect
// toggles, print LUTs, solver. No large-frame work here.
void run_stage0(const char* resources, bool quick, bool rerun) {
    const int stage = rerun ? 4 : 0;
    out("\n### STAGE %d: %s\n", stage,
        rerun ? "base matrix rerun (engine already warm from earlier stages)"
              : "base matrix (device limits, create, warm_up, 8 MP tiers, toggles, LUT, solve)");
    stage_precondition(stage, rerun ? "rerun base" : "base matrix");
    if (!stage0_allowed()) return;

    param_preflight("{\"preview_long_edge\":1600}");
    probe_vulkan();

    out("\n=== [2] engine create ===\n");
    const double t_create0 = now_ms();
    spk_engine* engine = spk_engine_create(resources, nullptr);
    const double t_create = now_ms() - t_create0;
    if (!engine) {
        out("!! spk_engine_create returned NULL: %s", spk_last_error(nullptr));
        out("%s", run_min_compute().c_str());
        out("\n");
        return;
    }
    ++g_live_engines;
    out("spk_engine_create: OK in %.2f ms\n", t_create);
    out("capabilities: %s\n", spk_capabilities(engine));
    print_mem(engine, "after create");

    out("\n=== [3] warm up ===\n");
    char* warm_json = nullptr;
    const double t_warm0 = now_ms();
    spk_status st = spk_warm_up(engine, "kodak_portra_400", "kodak_portra_endura", &warm_json);
    const double t_warm = now_ms() - t_warm0;
    out("spk_warm_up: status %d in %.2f ms\n", int(st), t_warm);
    if (warm_json) {
        out("warm_up reply: %s\n", warm_json);
        spk_string_free(warm_json);
    }
    if (st != SPK_OK) print_error(engine, "spk_warm_up", st);
    print_mem(engine, "after warm_up");

    const uint32_t BASE_W = quick ? 1024 : 3264;
    const uint32_t BASE_H = quick ? 768 : 2448;
    out("\n=== [4] base synthetic frame %ux%u (%.1f MP, RGBA) ===\n", BASE_W, BASE_H,
        double(BASE_W) * BASE_H / 1e6);
    std::vector<float> base_pixels;
    try {
        base_pixels = make_frame(BASE_W, BASE_H, 4);
    } catch (const std::exception& e) {
        out("!! make_frame failed: %s\n", e.what());
        destroy_engine(engine, "before engine destroy");
        return;
    }
    spk_image image{base_pixels.data(), BASE_W, BASE_H, 4};

    // The engine's params_delta is a FLAT map of field names, not a nested
    // object: `io.preview_long_edge` reaches the wire as `preview_long_edge`
    // (params.cpp kFields). `spk_open` already applies the delta, so no
    // follow-up `spk_set_params` is needed.
    out("\n=== [5] open session (params: preview_long_edge=1600) ===\n");
    const double t_open0 = now_ms();
    char* open_json = nullptr;
    spk_session* session =
        spk_open(engine, &image, "{\"preview_long_edge\":1600}", &open_json);
    const double t_open = now_ms() - t_open0;
    if (!session) {
        out("!! spk_open returned NULL: %s\n", spk_last_error(engine));
        destroy_engine(engine, "before engine destroy");
        return;
    }
    out("spk_open: %.2f ms (status OK)\n", t_open);
    if (open_json) {
        out("open reply (first 700 chars): %.700s\n", open_json);
        spk_string_free(open_json);
    }
    {
        char* pj = nullptr;
        if (spk_get_params(session, &pj) == SPK_OK && pj) {
            out("get_params (first 700 chars): %.700s\n", pj);
            spk_string_free(pj);
        } else {
            print_error(engine, "spk_get_params", SPK_ERR_INTERNAL);
        }
    }
    print_mem(engine, "after open");

    // --- the matrix -----------------------------------------------------
    out("\n=== [6] tier matrix on the 8 MP frame (3 runs each) ===\n");
    const Series live_first = render_series(engine, session, "live", true, "6.1 live first");
    const double cold_total = t_create + t_open + live_first.ms[0];
    out("\n  COLD START = create %.2f + open %.2f + first live render %.2f = %.2f ms\n", t_create,
        t_open, live_first.ok[0] ? live_first.ms[0] : -1.0, cold_total);
    print_mem(engine, "after live first");

    render_series(engine, session, "live", false, "6.2 live reprint");
    render_series(engine, session, "preview", true, "6.3 preview first");
    render_series(engine, session, "preview", false, "6.4 preview reprint");
    const Series full8 = render_series(engine, session, "full", true, "6.5 full 8.0 MP first");
    render_series(engine, session, "full", false, "6.6 full 8.0 MP reprint");

    // --- shoot/print toggles on the same 8 MP full frame -----------------
    out("\n=== [7] effect toggles on the 8 MP full frame ===\n");
    out("  (grain / halation / dir_couplers are SHOOT-layer fields, so each change\n"
        "   drops the cached negative; run1 re-develops, run2-3 reprint.)\n");
    const char* toggles[] = {"grain_active", "halation_active", "dir_couplers_active"};
    for (const char* key : toggles) {
        for (int pass = 0; pass < 2; ++pass) {
            const bool value = pass == 0 ? false : true;
            char delta[128];
            std::snprintf(delta, sizeof delta, "{\"%s\":%s}", key, value ? "true" : "false");
            char* pj = nullptr;
            const double t0 = now_ms();
            const spk_status sst = spk_set_params(session, delta, &pj);
            const double set_ms = now_ms() - t0;
            if (sst != SPK_OK) {
                print_error(engine, "spk_set_params", sst);
                break;
            }
            out("\n  set_params %s in %.2f ms -> %.260s\n", delta, set_ms, pj ? pj : "(null)");
            if (pj) spk_string_free(pj);
            char label[128];
            std::snprintf(label, sizeof label, "7 %s=%s", key, value ? "true" : "false");
            render_series(engine, session, "full", true, label);
        }
    }

    // --- print-LUT fast path --------------------------------------------
    out("\n=== [8] print-LUT fast path (spk_preview_stock_lut, full tier) ===\n");
    out("catalog: %s\n", spk_print_lut_catalog(engine));
    const char* kPrintStocks[] = {
        "fujifilm_crystal_archive_typeii", "kodak_2383",        "kodak_2393",
        "kodak_ektacolor_edge",            "kodak_endura_premier", "kodak_portra_endura",
        "kodak_supra_endura",              "kodak_ultra_endura"};
    for (const char* stock : kPrintStocks) {
        spk_result r{};
        char* lj = nullptr;
        const double t0 = now_ms();
        const spk_status lst = spk_preview_stock_lut(session, stock, "full", &r, &lj);
        const double wall = now_ms() - t0;
        if (lst != SPK_OK) {
            print_error(engine, stock, lst);
            if (lj) spk_string_free(lj);
            continue;
        }
        out("  stock %-32s engine %8.2f ms  wall %8.2f ms  reprint=%d  %.220s\n", stock,
            r.elapsed_ms, wall, r.reprint, lj ? lj : "");
        if (lj) spk_string_free(lj);
        spk_result_free(&r);
        out("    memory after free: %s\n", spk_memory_report(engine));
    }
    out("  -- repeat kodak_portra_endura 3x for a median --\n");
    {
        double lut_ms[3] = {0, 0, 0};
        int n = 0;
        for (int i = 0; i < 3; ++i) {
            spk_result r{};
            char* lj = nullptr;
            const spk_status lst =
                spk_preview_stock_lut(session, "kodak_portra_endura", "full", &r, &lj);
            if (lst == SPK_OK) {
                lut_ms[n++] = r.elapsed_ms;
                out("    lut run %d: engine %8.2f ms\n", i + 1, r.elapsed_ms);
                spk_result_free(&r);
            } else {
                print_error(engine, "spk_preview_stock_lut", lst);
            }
            if (lj) spk_string_free(lj);
        }
        if (n > 0) {
            std::sort(lut_ms, lut_ms + n);
            out("    => LUT median(%d): %.2f ms\n", n, lut_ms[n / 2]);
        }
    }

    // --- solver + LUT catalog -------------------------------------------
    out("\n=== [9] spk_solve (3 runs each) and spk_print_lut_catalog ===\n");
    {
        const char* targets[] = {"exposure", "filter_pack", "both"};
        for (const char* target : targets) {
            double ms[3] = {0, 0, 0};
            int n = 0;
            for (int i = 0; i < 3; ++i) {
                char* sj = nullptr;
                const double t0 = now_ms();
                const spk_status sst = spk_solve(session, target, &sj);
                const double wall = now_ms() - t0;
                if (sst != SPK_OK) {
                    print_error(engine, "spk_solve", sst);
                    if (sj) spk_string_free(sj);
                    continue;
                }
                ms[n++] = wall;
                out("  solve %-11s run %d: %9.2f ms  reply: %.200s\n", target, i + 1, wall,
                    sj ? sj : "(null)");
                if (sj) spk_string_free(sj);
            }
            if (n > 0) {
                std::sort(ms, ms + n);
                out("  => solve %-11s median(%d): %.2f ms\n", target, n, ms[n / 2]);
            }
        }
        const char* catalog = spk_print_lut_catalog(engine);
        out("  print_lut_catalog: %s\n", (catalog && *catalog) ? catalog : "{}");
    }

    out("\n=== [10] stage %d final memory report ===\n%s\n", stage, spk_memory_report(engine));
    release_session(session, "stage end");
    destroy_engine(engine, "before engine destroy (stage end)");
}

// Stages 1/2/3: one full-tier render at one large size, in a fresh engine.
void run_stage_big(const char* resources, int stage, uint32_t w, uint32_t h, const char* label,
                   bool high_risk) {
    out("\n### STAGE %d: full @ %s (%ux%u, %.1f MP)%s\n", stage, label, w, h,
        double(w) * h / 1e6, high_risk ? "  [HIGH RISK: may be OOM-killed]" : "");
    stage_precondition(stage, label);
    if (g_live_engines != 0) {
        out("!! stage %d aborted: previous stage has not released its engine\n", stage);
        return;
    }
    if (high_risk) {
        out("  risk note: this is the largest frame; if the process dies here the\n"
            "  log up to this line is already on disk (incremental flush).\n");
    }

    out("\n=== [1] engine create ===\n");
    const double t_create0 = now_ms();
    spk_engine* engine = spk_engine_create(resources, nullptr);
    const double t_create = now_ms() - t_create0;
    if (!engine) {
        out("!! spk_engine_create returned NULL: %s\n", spk_last_error(nullptr));
        out("%s", run_min_compute().c_str());
        out("\n");
        return;
    }
    ++g_live_engines;
    out("spk_engine_create: OK in %.2f ms\n", t_create);
    out("capabilities: %s\n", spk_capabilities(engine));
    print_mem(engine, "start (after create)");

    out("\n=== [2] warm up ===\n");
    char* warm_json = nullptr;
    const double t_warm0 = now_ms();
    const spk_status wst =
        spk_warm_up(engine, "kodak_portra_400", "kodak_portra_endura", &warm_json);
    out("spk_warm_up: status %d in %.2f ms\n", int(wst), now_ms() - t_warm0);
    if (warm_json) spk_string_free(warm_json);
    if (wst != SPK_OK) print_error(engine, "spk_warm_up", wst);
    print_mem(engine, "after warm_up");

    out("\n=== [3] synthetic frame %ux%u (%.1f MP, RGB) ===\n", w, h, double(w) * h / 1e6);
    std::vector<float> pixels;
    try {
        // RGB for the large frames: the engine drops a 4th channel anyway, and
        // at 45 MP this is 537 MB rather than 716 MB.
        pixels = make_frame(w, h, 3);
    } catch (const std::exception& e) {
        out("!! make_frame(%ux%u) failed: %s\n", w, h, e.what());
        destroy_engine(engine, "before engine destroy");
        return;
    }
    spk_image img{pixels.data(), w, h, 3};

    out("\n=== [4] open session ===\n");
    char* oj = nullptr;
    const double t_open0 = now_ms();
    spk_session* session = spk_open(engine, &img, nullptr, &oj);
    const double open_ms = now_ms() - t_open0;
    if (!session) {
        out("!! spk_open(%ux%u) returned NULL: %s\n", w, h, spk_last_error(engine));
        if (oj) spk_string_free(oj);
        pixels.clear();
        pixels.shrink_to_fit();
        destroy_engine(engine, "before engine destroy");
        return;
    }
    out("spk_open: %.2f ms\n", open_ms);
    if (oj) spk_string_free(oj);
    print_mem(engine, "after open");

    char rlabel[128];
    std::snprintf(rlabel, sizeof rlabel, "%d full %s", stage, label);
    render_series(engine, session, "full", true, rlabel);

    // One result at a time: render_series frees each spk_result immediately,
    // so the only large allocations left are the session and our source frame.
    release_session(session, "stage end");
    print_mem(engine, "after session release (before engine destroy)");
    pixels.clear();
    pixels.shrink_to_fit();
    destroy_engine(engine, "before engine destroy");
}

// --- stages 5/6/7: the live interaction budgets -------------------------
//
// All three use the same setup as stage 0's live row: an 8.0 MP 4:3 source and
// `preview_long_edge:1600`, so the `live` tier is 1600x1200 and the numbers are
// directly comparable with the 2314 / 348 ms already measured on Maleoon 910.

struct LiveSetup {
    spk_engine* engine = nullptr;
    spk_session* session = nullptr;
    double create_ms = 0;
    double open_ms = 0;
};

bool open_live_setup(const char* resources, LiveSetup* ls,
                     const char* open_delta = "{\"preview_long_edge\":1600}") {
    const double tc0 = now_ms();
    spk_engine* engine = spk_engine_create(resources, nullptr);
    ls->create_ms = now_ms() - tc0;
    if (!engine) {
        out("!! spk_engine_create returned NULL: %s", spk_last_error(nullptr));
        out("%s", run_min_compute().c_str());
        out("\n");
        return false;
    }
    ++g_live_engines;
    out("spk_engine_create: OK in %.2f ms\n", ls->create_ms);
    out("capabilities (first 300): %.300s\n", spk_capabilities(engine));
    print_mem(engine, "after create");

    char* warm_json = nullptr;
    const double tw0 = now_ms();
    const spk_status wst =
        spk_warm_up(engine, "kodak_portra_400", "kodak_portra_endura", &warm_json);
    out("spk_warm_up: status %d in %.2f ms\n", int(wst), now_ms() - tw0);
    if (warm_json) spk_string_free(warm_json);
    if (wst != SPK_OK) print_error(engine, "spk_warm_up", wst);

    const uint32_t W = 3264, H = 2448;  // same 8.0 MP source as stage 0
    std::vector<float> pixels;
    try {
        pixels = make_frame(W, H, 4);
    } catch (const std::exception& e) {
        out("!! make_frame(%ux%u) failed: %s\n", W, H, e.what());
        destroy_engine(engine, "before engine destroy");
        return false;
    }
    spk_image image{pixels.data(), W, H, 4};
    char* open_json = nullptr;
    const double to0 = now_ms();
    spk_session* session =
        spk_open(engine, &image, open_delta, &open_json);
    ls->open_ms = now_ms() - to0;
    if (open_json) spk_string_free(open_json);
    if (!session) {
        out("!! spk_open(8.0 MP source, preview_long_edge=1600) returned NULL: %s\n",
            spk_last_error(engine));
        pixels.clear();
        pixels.shrink_to_fit();
        destroy_engine(engine, "before engine destroy");
        return false;
    }
    out("spk_open: %.2f ms (live tier = 1600 long edge)\n", ls->open_ms);
    print_mem(engine, "after open");
    ls->engine = engine;
    ls->session = session;
    return true;
}

void close_live_setup(LiveSetup* ls, const char* tag) {
    if (ls->session) release_session(ls->session, tag);
    if (ls->engine) destroy_engine(ls->engine, "before engine destroy (stage end)");
}

// `spk_memory_report` is JSON; pull the two totals a trend line needs. The
// pool total is the one that would grow monotonically if a drag loop leaked
// per-render buffers, so stage 6 prints it every round.
void memory_totals(spk_engine* engine, double* pool_bytes, double* total_bytes, int* idle_trims) {
    *pool_bytes = -1;
    *total_bytes = -1;
    *idle_trims = 0;
    const char* report = spk_memory_report(engine);
    spk::Json j;
    std::string error;
    if (!report || !spk::Json::parse(report, j, error)) return;
    *total_bytes = j.at("total_bytes").as_double(-1);
    *pool_bytes = j.at("pool").at("total_bytes").as_double(-1);
    *idle_trims = j.at("pressure").at("idle_trims").as_int(0);
}

struct LutRun {
    bool   ok = false;
    double wall_ms = 0;
    double engine_ms = 0;
    double apply_ms = -1;
    std::string tier;
};

LutRun lut_run(spk_engine* engine, spk_session* session, const char* stock, const char* tier) {
    LutRun s{};
    spk_result r{};
    char* lj = nullptr;
    const double t0 = now_ms();
    const spk_status st = spk_preview_stock_lut(session, stock, tier, &r, &lj);
    s.wall_ms = now_ms() - t0;
    if (st != SPK_OK) {
        print_error(engine, stock, st);
        if (lj) spk_string_free(lj);
        return s;
    }
    s.ok = true;
    s.engine_ms = r.elapsed_ms;
    spk::Json j;
    std::string error;
    if (lj && spk::Json::parse(lj, j, error)) {
        s.apply_ms = j.at("apply_ms").as_double(-1);
        s.tier = j.at("tier").as_string();
    }
    out("  %-34s tier=%-7s engine %8.2f ms  wall %8.2f ms  apply_ms %7.2f  reprint=%d\n",
        stock, s.tier.empty() ? tier : s.tier.c_str(), s.engine_ms, s.wall_ms, s.apply_ms,
        r.reprint);
    if (lj && lj[0]) {
        out("    reply (first 220): %.220s\n", lj);
    }
    if (lj) spk_string_free(lj);
    spk_result_free(&r);
    return s;
}

bool set_params_timed(spk_engine* engine, spk_session* session, const char* delta, double* ms) {
    char* pj = nullptr;
    const double t0 = now_ms();
    const spk_status st = spk_set_params(session, delta, &pj);
    *ms = now_ms() - t0;
    if (st != SPK_OK) {
        print_error(engine, "spk_set_params", st);
        if (pj) spk_string_free(pj);
        return false;
    }
    if (pj) spk_string_free(pj);
    return true;
}

// Stage 5: how fast is a paper swap at the resolution the user actually drags
// at? Three stocks once each, then kodak_portra_endura five times for a median.
void run_stage5(const char* resources) {
    out("\n### STAGE 5: live-tier print-LUT paper swap (1600 long edge)\n");
    stage_precondition(5, "live LUT");
    if (!stage0_allowed()) return;

    LiveSetup ls;
    if (!open_live_setup(resources, &ls)) return;

    out("\n=== [1] warm the live negative (one spk_render) ===\n");
    {
        spk_result r{};
        const double t0 = now_ms();
        const spk_status st = spk_render(ls.session, "live", &r);
        const double wall = now_ms() - t0;
        if (st != SPK_OK) {
            print_error(ls.engine, "spk_render live", st);
        } else {
            out("  live render: engine %8.2f ms  wall %8.2f ms  %ux%u  reprint=%d\n",
                r.elapsed_ms, wall, r.width, r.height, r.reprint);
            spk_result_free(&r);
        }
    }

    out("\n=== [2] one LUT per print stock (live tier) ===\n");
    const char* stocks[] = {"kodak_portra_endura", "fujifilm_crystal_archive_typeii",
                            "ilford_multigrade_iv_rc"};
    for (const char* stock : stocks) {
        lut_run(ls.engine, ls.session, stock, "live");
    }

    out("\n=== [3] kodak_portra_endura x5 for a median (live tier) ===\n");
    double apply_ms[5] = {0, 0, 0, 0, 0};
    double wall_ms[5] = {0, 0, 0, 0, 0};
    int n = 0;
    for (int i = 0; i < 5; ++i) {
        const LutRun lr = lut_run(ls.engine, ls.session, "kodak_portra_endura", "live");
        if (!lr.ok) continue;
        apply_ms[n] = lr.apply_ms >= 0 ? lr.apply_ms : lr.wall_ms;
        wall_ms[n] = lr.wall_ms;
        ++n;
    }
    if (n > 0) {
        std::sort(apply_ms, apply_ms + n);
        std::sort(wall_ms, wall_ms + n);
        out("    => live LUT median(%d): apply_ms %.2f | wall %.2f\n", n, apply_ms[n / 2],
            wall_ms[n / 2]);
    }

    out("\n=== [4] cross-tier reference ===\n");
    out("  full 8.0 MP LUT: wall 209.0 ms (apply_ms 36-53 ms) -- earlier Maleoon 910 run\n");
    if (n > 0) {
        const double live_wall = wall_ms[n / 2];
        out("  live 1600x1200 LUT: wall %.2f ms (apply_ms %.2f)\n", live_wall,
            apply_ms[n / 2]);
        if (live_wall > 0.01) {
            out("  ratio full/live: %.2fx\n", 209.0 / live_wall);
        }
    }

    out("\n=== [5] stage 5 final memory report ===\n%s\n", spk_memory_report(ls.engine));
    close_live_setup(&ls, "stage 5 end");
}

// Stage 6: a slider dragged ten times in a row. Each round is one
// spk_set_params + one spk_reprint at the live tier, and every round is
// printed so a first-fast-then-slow trend or jitter is visible.
void run_stage6(const char* resources) {
    out("\n### STAGE 6: continuous drag throughput (live 1600x1200)\n");
    stage_precondition(6, "continuous drag");
    if (!stage0_allowed()) return;

    LiveSetup ls;
    if (!open_live_setup(resources, &ls)) return;

    out("\n=== [1] warm the live negative (one spk_render) ===\n");
    {
        spk_result r{};
        const double t0 = now_ms();
        const spk_status st = spk_render(ls.session, "live", &r);
        const double wall = now_ms() - t0;
        if (st != SPK_OK) {
            print_error(ls.engine, "spk_render live", st);
        } else {
            out("  live render: engine %8.2f ms  wall %8.2f ms  %ux%u  reprint=%d\n",
                r.elapsed_ms, wall, r.width, r.height, r.reprint);
            spk_result_free(&r);
        }
    }

    double pool_vals[20] = {0};
    int pool_n = 0;

    out("\n=== [2] print_exposure drag, 10 rounds ===\n");
    out("  round  delta                          set_ms   engine_ms    wall_ms  reprint   pool_MB  total_MB trims\n");
    for (int i = 0; i < 10; ++i) {
        const double exposure = 0.80 + i * 0.04;
        char delta[96];
        std::snprintf(delta, sizeof delta, "{\"print_exposure\":%.2f}", exposure);
        double set_ms = 0;
        if (!set_params_timed(ls.engine, ls.session, delta, &set_ms)) continue;

        spk_result r{};
        const double t0 = now_ms();
        const spk_status st = spk_reprint(ls.session, "live", &r);
        const double wall = now_ms() - t0;
        if (st != SPK_OK) {
            print_error(ls.engine, "spk_reprint live", st);
            continue;
        }
        double pool = -1, total = -1;
        int trims = 0;
        memory_totals(ls.engine, &pool, &total, &trims);
        if (pool_n < 20) pool_vals[pool_n++] = pool;
        out("  %5d  print_exposure=%.2f          %6.2f  %9.2f  %9.2f  %7d  %8.1f  %8.1f  %5d\n",
            i + 1, exposure, set_ms, r.elapsed_ms, wall, r.reprint, pool / (1024.0 * 1024.0),
            total / (1024.0 * 1024.0), trims);
        spk_result_free(&r);
    }

    out("\n=== [3] m_filter_shift drag, 10 rounds (+/-0.05 steps) ===\n");
    out("  round  delta                          set_ms   engine_ms    wall_ms  reprint   pool_MB  total_MB trims\n");
    for (int i = 0; i < 10; ++i) {
        const double shift = (i % 2 == 0 ? 1.0 : -1.0) * (0.05 * (i / 2 + 1));
        char delta[96];
        std::snprintf(delta, sizeof delta, "{\"m_filter_shift\":%.2f}", shift);
        double set_ms = 0;
        if (!set_params_timed(ls.engine, ls.session, delta, &set_ms)) continue;

        spk_result r{};
        const double t0 = now_ms();
        const spk_status st = spk_reprint(ls.session, "live", &r);
        const double wall = now_ms() - t0;
        if (st != SPK_OK) {
            print_error(ls.engine, "spk_reprint live", st);
            continue;
        }
        double pool = -1, total = -1;
        int trims = 0;
        memory_totals(ls.engine, &pool, &total, &trims);
        if (pool_n < 20) pool_vals[pool_n++] = pool;
        out("  %5d  m_filter_shift=%+.2f            %6.2f  %9.2f  %9.2f  %7d  %8.1f  %8.1f  %5d\n",
            i + 1, shift, set_ms, r.elapsed_ms, wall, r.reprint, pool / (1024.0 * 1024.0),
            total / (1024.0 * 1024.0), trims);
        spk_result_free(&r);
    }

    out("\n=== [4] stage 6 final memory report ===\n%s\n", spk_memory_report(ls.engine));
    if (pool_n > 0) {
        double lo = pool_vals[0], hi = pool_vals[0];
        for (int i = 1; i < pool_n; ++i) {
            lo = std::min(lo, pool_vals[i]);
            hi = std::max(hi, pool_vals[i]);
        }
        out("  pool.total_bytes over %d rounds: min %.1f MB, max %.1f MB, spread %.1f MB -> %s\n",
            pool_n, lo / (1024.0 * 1024.0), hi / (1024.0 * 1024.0),
            (hi - lo) / (1024.0 * 1024.0), (hi - lo) <= 1.0 ? "stable" : "CHANGED");
    }
    close_live_setup(&ls, "stage 6 end");
}

// Stage 7: what a cold re-develop costs at the live tier when the change is a
// SHOOT-layer one (film stock / halation / dir couplers). Each change drops the
// cached negative, so this is the full spk_render price, not a reprint.
void run_stage7(const char* resources) {
    out("\n### STAGE 7: live-tier film swap / effect toggles (cold spk_render)\n");
    stage_precondition(7, "live film swap");
    if (!stage0_allowed()) return;

    LiveSetup ls;
    if (!open_live_setup(resources, &ls)) return;

    auto cold_change = [&](const char* label, const char* delta) {
        double set_ms = 0;
        if (!set_params_timed(ls.engine, ls.session, delta, &set_ms)) return;
        spk_result r{};
        const double t0 = now_ms();
        const spk_status st = spk_render(ls.session, "live", &r);
        const double wall = now_ms() - t0;
        if (st != SPK_OK) {
            print_error(ls.engine, "spk_render live", st);
            return;
        }
        out("  %-38s set %6.2f ms | render engine %8.2f ms wall %8.2f ms  %ux%u  reprint=%d\n",
            label, set_ms, r.elapsed_ms, wall, r.width, r.height, r.reprint);
        spk_result_free(&r);
    };

    out("\n=== [1] film_stock kodak_portra_400 -> kodak_gold_200 ===\n");
    cold_change("film_stock -> kodak_gold_200", "{\"film_stock\":\"kodak_gold_200\"}");

    out("\n=== [2] halation_active true -> false ===\n");
    cold_change("halation_active -> false", "{\"halation_active\":false}");

    out("\n=== [3] dir_couplers_active true -> false ===\n");
    cold_change("dir_couplers_active -> false", "{\"dir_couplers_active\":false}");

    out("\n=== [4] stage 7 final memory report ===\n%s\n", spk_memory_report(ls.engine));
    close_live_setup(&ls, "stage 7 end");
}

// Stage 8 (M5-1: P-01 + P-06): are the two ported effects reachable from the C
// ABI? Three things that used to be refused behind `#ifndef __APPLE__`, each
// reported by return code:
//   [1] `spk_open` + `spk_render live` without scene latitude, plus the DI
//       export (which refused outright before rendering);
//   [2] the same open with `scene_latitude_active: true` in the delta, then a
//       `spk_set_params` toggle, which is the delta gate itself;
//   [3] the two rows side by side.
// Times are printed because a refusal and a success would otherwise read alike;
// on the emulator there is no Vulkan and they mean nothing. `spk_progress` is
// polled after each render -- that is the read side of P-06, and it has to stay
// callable whether the render succeeded, failed or was refused.
void run_stage8(const char* resources) {
    out("\n### STAGE 8: P-01 ported features on the live tier (scene latitude / digital intermediate)\n");
    stage_precondition(8, "ported features");
    if (!stage0_allowed()) return;

    // [0] The gate itself, with no engine: `spk_engine_create` refuses this
    // emulator's Vulkan at the math probe, so `spk_open` and `spk_set_params`
    // cannot be reached there. These are the exact functions both of them call,
    // so P-01's accept/refuse path is observable on a host with no device.
    out("\n=== [0] delta gate without an engine (windows_unported_delta_error) ===\n");
    struct GateCheck {
        const char* flag;
        const char* delta;
    };
    const GateCheck gates[] = {
        {"scene_latitude_active", "{\"scene_latitude_active\":true}"},
        {"digital_intermediate", "{\"digital_intermediate\":true}"},
        {"contrast_mask_active", "{\"contrast_mask_active\":true}"},
        {"overscan_active", "{\"overscan_active\":true}"},
        {"date_imprint_active", "{\"date_imprint_active\":true}"},
    };
    for (const GateCheck& gate : gates) {
        spk::Json delta;
        std::string error;
        if (!spk::Json::parse(gate.delta, delta, error)) {
            out("  %-22s !! parse failed: %s\n", gate.flag, error.c_str());
            continue;
        }
        const char* refusal = spk::windows_unported_delta_error(delta);
        out("  %-22s %s\n", gate.flag, refusal ? refusal : "accepted");
    }

    // The capabilities list is the third place P-01 shows: both effects used to
    // be advertised under `unsupported_features`.
    {
        spk_engine* probe = spk_engine_create(resources, nullptr);
        if (probe) {
            const char* caps = spk_capabilities(probe);
            const char* at = caps ? std::strstr(caps, "\"unsupported_features\"") : nullptr;
            out("capabilities: %s\n", at ? at : "(no unsupported_features key)");
            spk_engine_destroy(probe);
        } else {
            out("!! spk_engine_create returned NULL: %s\n", spk_last_error(nullptr));
        }
    }

    double open_off = -1, render_off = -1, open_on = -1, render_on = -1;
    spk_status di_status = SPK_ERR_USER;
    bool di_attempted = false;
    bool have_off = false, have_on = false;

    out("\n=== [1] open + render live, scene latitude OFF ===\n");
    {
        LiveSetup ls;
        if (open_live_setup(resources, &ls)) {
            have_off = true;
            open_off = ls.open_ms;
            spk_result r{};
            const double t0 = now_ms();
            const spk_status st = spk_render(ls.session, "live", &r);
            render_off = now_ms() - t0;
            out("  spk_render status %d | engine %8.2f ms | wall %8.2f ms | %ux%u | reprint=%d\n",
                int(st), r.elapsed_ms, render_off, r.width, r.height, r.reprint);
            if (st != SPK_OK) print_error(ls.engine, "spk_render live", st);
            char* pj = nullptr;
            const spk_status pst = spk_progress(ls.session, r.progress_id, &pj);
            out("  spk_progress status %d | %.300s\n", int(pst), pj ? pj : "(null)");
            if (pj) spk_string_free(pj);
            // P-01's other half: this returned SPK_ERR_USER with "digital
            // intermediate is not implemented ..." before any rendering.
            spk_result d{};
            char* dj = nullptr;
            const double td0 = now_ms();
            di_attempted = true;
            di_status = spk_render_digital_intermediate(ls.session, &d, &dj);
            out("  spk_render_digital_intermediate status %d | %8.2f ms | %.200s\n",
                int(di_status), now_ms() - td0,
                di_status == SPK_OK ? (dj ? dj : "(no json)") : spk_last_error(ls.engine));
            if (dj) spk_string_free(dj);
            spk_result_free(&d);
            spk_result_free(&r);
            close_live_setup(&ls, "stage 8 baseline end");
        }
    }

    out("\n=== [2] open + render live, scene_latitude_active: true ===\n");
    {
        LiveSetup ls;
        if (open_live_setup(resources, &ls,
                            "{\"preview_long_edge\":1600,\"scene_latitude_active\":true}")) {
            have_on = true;
            open_on = ls.open_ms;
            spk_result r{};
            const double t0 = now_ms();
            const spk_status st = spk_render(ls.session, "live", &r);
            render_on = now_ms() - t0;
            out("  spk_render status %d | engine %8.2f ms | wall %8.2f ms | %ux%u | reprint=%d\n",
                int(st), r.elapsed_ms, render_on, r.width, r.height, r.reprint);
            if (st != SPK_OK) print_error(ls.engine, "spk_render live", st);
            char* pj = nullptr;
            const spk_status pst = spk_progress(ls.session, r.progress_id, &pj);
            out("  spk_progress status %d | %.300s\n", int(pst), pj ? pj : "(null)");
            if (pj) spk_string_free(pj);
            spk_result_free(&r);

            // The delta gate on its own, with no rebuild behind it: this is the
            // path `windows_unported_delta_error` guards.
            double set_ms = 0;
            const bool set_ok =
                set_params_timed(ls.engine, ls.session,
                                 "{\"scene_latitude_active\":false}", &set_ms);
            out("  spk_set_params scene_latitude_active=false -> %s | %6.2f ms\n",
                set_ok ? "accepted" : "REFUSED", set_ms);
            close_live_setup(&ls, "stage 8 ported end");
        }
    }

    out("\n=== [3] comparison (emulator numbers are not a measurement) ===\n");
    if (have_off && have_on) {
        out("  spk_open    off %8.2f ms | on %8.2f ms | delta %+8.2f ms\n", open_off, open_on,
            open_on - open_off);
        out("  spk_render  off %8.2f ms | on %8.2f ms | delta %+8.2f ms\n", render_off,
            render_on, render_on - render_off);
    } else {
        out("  one of the two opens failed -- no comparison (%s/%s)\n",
            have_off ? "off ok" : "off FAILED", have_on ? "on ok" : "on FAILED");
    }
    out("  digital intermediate: %s\n",
        !di_attempted ? "not attempted (no engine on this host)"
                      : di_status == SPK_ERR_USER ? "refused" : "reached the render path");
}

// Stage 9 (M5-2: P-02): the virtual contrast mask used to be refused on this
// backend by windows_unported_error(). The host half (contrast_mask.cpp) now
// compiles here and the Vulkan table has spk_mask_reduce/spk_mask_epilogue, so
// the live tier should render it. A status alone cannot tell "ran" from
// "silently skipped", so the progress JSON and a follow-up set_params are
// printed too -- and the capability list must no longer carry the name.
void run_stage9(const char* resources) {
    out("\n### STAGE 9: P-02 contrast mask on the live tier\n");
    stage_precondition(9, "contrast mask");
    if (!stage0_allowed()) return;

    out("\n=== [0] delta gate without an engine (windows_unported_delta_error) ===\n");
    {
        spk::Json delta;
        std::string error;
        const char* delta_text = "{\"contrast_mask_active\":true}";
        if (!spk::Json::parse(delta_text, delta, error)) {
            out("  %-22s !! parse failed: %s\n", "contrast_mask_active", error.c_str());
        } else {
            const char* refusal = spk::windows_unported_delta_error(delta);
            out("  %-22s %s\n", "contrast_mask_active", refusal ? refusal : "accepted");
        }
    }

    out("\n=== [1] capabilities: contrast mask must not be advertised unsupported ===\n");
    {
        spk_engine* probe = spk_engine_create(resources, nullptr);
        if (probe) {
            const char* caps = spk_capabilities(probe);
            spk::Json j;
            std::string error;
            bool listed = false;
            if (caps && spk::Json::parse(caps, j, error)) {
                const spk::Json& unported = j.at("backend").at("unsupported_features");
                for (const spk::Json& feature : unported.items()) {
                    if (feature.as_string() == "contrast_mask") listed = true;
                }
                out("  unsupported_features: %s\n", unported.dump().c_str());
            } else {
                out("  !! capabilities parse failed: %s\n", error.c_str());
            }
            out("  contrast_mask advertised unsupported: %s\n", listed ? "YES (stale)" : "no");
            spk_engine_destroy(probe);
        } else {
            out("  !! spk_engine_create returned NULL: %s\n", spk_last_error(nullptr));
        }
    }

    double open_off = -1, render_off = -1, open_on = -1, render_on = -1;
    bool have_off = false, have_on = false;
    spk_status mask_status = SPK_ERR_USER;
    bool mask_attempted = false;

    out("\n=== [2] open + render live, contrast mask OFF ===\n");
    {
        LiveSetup ls;
        if (open_live_setup(resources, &ls)) {
            have_off = true;
            open_off = ls.open_ms;
            spk_result r{};
            const double t0 = now_ms();
            const spk_status st = spk_render(ls.session, "live", &r);
            render_off = now_ms() - t0;
            out("  spk_render status %d | engine %8.2f ms | wall %8.2f ms | %ux%u | reprint=%d\n",
                int(st), r.elapsed_ms, render_off, r.width, r.height, r.reprint);
            if (st != SPK_OK) print_error(ls.engine, "spk_render live (mask off)", st);
            spk_result_free(&r);
            close_live_setup(&ls, "stage 9 baseline end");
        }
    }

    out("\n=== [3] open + render live, contrast_mask_active=true, highlights=1.0 ===\n");
    {
        LiveSetup ls;
        if (open_live_setup(resources, &ls,
                            "{\"preview_long_edge\":1600,\"contrast_mask_active\":true,"
                            "\"contrast_mask_highlights\":1.0}")) {
            have_on = true;
            open_on = ls.open_ms;
            spk_result r{};
            const double t0 = now_ms();
            const spk_status st = spk_render(ls.session, "live", &r);
            render_on = now_ms() - t0;
            mask_attempted = true;
            mask_status = st;
            out("  spk_render status %d | engine %8.2f ms | wall %8.2f ms | %ux%u | reprint=%d\n",
                int(st), r.elapsed_ms, render_on, r.width, r.height, r.reprint);
            if (st != SPK_OK) print_error(ls.engine, "spk_render live (contrast mask)", st);
            char* pj = nullptr;
            const spk_status pst = spk_progress(ls.session, r.progress_id, &pj);
            out("  spk_progress status %d | %.300s\n", int(pst), pj ? pj : "(null)");
            if (pj) spk_string_free(pj);
            spk_result_free(&r);

            // The delta gate on its own, with no reprint behind it: this is the
            // path `windows_unported_delta_error` guards in spk_set_params.
            double set_ms = 0;
            const bool set_ok = set_params_timed(ls.engine, ls.session,
                                                 "{\"contrast_mask_active\":false}", &set_ms);
            out("  spk_set_params contrast_mask_active=false -> %s | %6.2f ms\n",
                set_ok ? "accepted" : "REFUSED", set_ms);
            close_live_setup(&ls, "stage 9 contrast mask end");
        }
    }

    out("\n=== [4] comparison (emulator numbers are not a measurement) ===\n");
    if (have_off && have_on) {
        out("  spk_open    off %8.2f ms | on %8.2f ms | delta %+8.2f ms\n", open_off, open_on,
            open_on - open_off);
        out("  spk_render  off %8.2f ms | on %8.2f ms | delta %+8.2f ms\n", render_off,
            render_on, render_on - render_off);
    } else {
        out("  one of the two opens failed -- no comparison (%s/%s)\n",
            have_off ? "off ok" : "off FAILED", have_on ? "on ok" : "on FAILED");
    }
    out("  contrast mask: %s\n",
        !mask_attempted
            ? "not attempted (no engine on this host)"
            : mask_status == SPK_OK
                  ? "reached the live render path (values still need a device)"
                  : "REFUSED/failed -- see status and last_error above");
}

}  // namespace

// Stage 10 (M7a, P-03a): overscan used to be refused on this backend by
// windows_unported_error(). Its film renderer (`overscan.cpp`) now compiles
// here with the text rasteriser behind `overscan_host.hpp`, and Stage A draws
// nothing and adds no kernel -- what it produces is the *geometry* the rest of
// the chain already depends on: the pixel pitch every micrometre-specified
// effect converts with, the frame size the session caches for a rebuild, and
// the normalised gate corners a crop overlay or a meter reads.
//
// So this stage asserts the layout, not the picture: what used to be
// `{"valid":false}` must now be the real canvas and pitch, stable across
// seeds, for every format the table has. The one render it drives is expected
// to stop at `spk_overscan_canvas` -- that kernel is Stage B -- but the layout
// is made before the dispatch, which is what lets geometry be read out of a
// failed render. Glyphs are absent by construction: `ovs_rasterise` answers
// false, so no group is ever dispatched.
namespace {

struct GeoProbe {
    bool opened = false;
    bool valid = false;
    spk_status render_status = SPK_ERR_GPU;
    std::string render_error;
    std::string json;
    uint32_t canvas_w = 0, canvas_h = 0;
    double mm_per_px = 0.0;
    bool vertical = false;
    std::string format;
};

// One session, one live render, then the geometry reply. A failed render is not
// a failed probe: the layout exists by then, and the failure is the missing
// canvas kernel of Stage B.
GeoProbe probe_overscan(spk_engine* engine, uint32_t w, uint32_t h, const std::string& delta) {
    GeoProbe g;
    std::vector<float> pixels;
    try {
        pixels = make_frame(w, h, 3);
    } catch (const std::exception& e) {
        g.render_error = std::string("make_frame: ") + e.what();
        return g;
    }
    const spk_image image{pixels.data(), w, h, 3};
    char* open_json = nullptr;
    spk_session* session = spk_open(engine, &image, delta.c_str(), &open_json);
    if (open_json) spk_string_free(open_json);
    pixels.clear();
    pixels.shrink_to_fit();
    if (!session) {
        const char* e = spk_last_error(engine);
        g.render_error = e ? e : "(null)";
        return g;
    }
    g.opened = true;
    spk_result r{};
    g.render_status = spk_render(session, "live", &r);
    if (g.render_status != SPK_OK) {
        const char* e = spk_last_error(engine);
        g.render_error = e ? e : "(null)";
    }
    spk_result_free(&r);
    char* gj = nullptr;
    if (spk_overscan_geometry(session, &gj) == SPK_OK && gj) g.json = gj;
    if (gj) spk_string_free(gj);
    spk_session_release(session);

    spk::Json j;
    std::string error;
    if (!g.json.empty() && spk::Json::parse(g.json, j, error)) {
        g.valid = j.at("valid").as_bool(false);
        g.canvas_w = uint32_t(j.at("canvas_w").as_int(0));
        g.canvas_h = uint32_t(j.at("canvas_h").as_int(0));
        g.mm_per_px = j.at("mm_per_px").as_double(0.0);
        g.vertical = j.at("vertical").as_bool(false);
        g.format = j.at("format").as_string();
    }
    return g;
}

void run_stage10(const char* resources) {
    out("\n### STAGE 10: P-03a overscan geometry (no glyphs, no kernels)\n");
    stage_precondition(10, "overscan geometry");
    if (!stage0_allowed()) return;

    int fails = 0;
    auto check = [&](const char* name, bool ok, const std::string& detail) {
        if (!ok) ++fails;
        out("  %s %-62s %s\n", ok ? "PASS" : "FAIL", name, detail.c_str());
    };
    constexpr const char* kDateRefusal =
        "date imprint is not implemented by the Windows Vulkan backend yet";

    out("\n=== [0] delta gate without an engine (windows_unported_delta_error) ===\n");
    {
        const char* texts[2] = {"{\"overscan_active\":true}",
                                "{\"date_imprint_active\":true}"};
        const char* names[2] = {"overscan_active", "date_imprint_active"};
        const char* refusals[2] = {nullptr, nullptr};
        std::string shown[2];
        for (int i = 0; i < 2; ++i) {
            spk::Json delta;
            std::string error;
            if (!spk::Json::parse(texts[i], delta, error)) {
                out("  %-20s !! parse failed: %s\n", names[i], error.c_str());
                continue;
            }
            refusals[i] = spk::windows_unported_delta_error(delta);
            shown[i] = refusals[i] ? refusals[i] : "accepted";
            out("  %-20s %s\n", names[i], shown[i].c_str());
        }
        check("overscan accepted, date imprint refused in the old words",
              refusals[0] == nullptr && refusals[1] != nullptr && shown[1] == kDateRefusal,
              shown[1]);
    }

    out("\n=== [1] capabilities: overscan must not be advertised unsupported ===\n");
    spk_engine* engine = spk_engine_create(resources, nullptr);
    if (!engine) {
        out("!! spk_engine_create returned NULL: %s\n", spk_last_error(nullptr));
        out("  the geometry rows need an engine: NOT RUN on this host\n");
        out("\n=== STAGE 10 RESULT: %s (geometry not run) ===\n", fails ? "FAIL" : "PARTIAL");
        return;
    }
    ++g_live_engines;
    {
        const char* caps = spk_capabilities(engine);
        spk::Json j;
        std::string error;
        std::string all;
        int count = 0;
        bool overscan_listed = false, date_listed = false;
        if (caps && spk::Json::parse(caps, j, error)) {
            const spk::Json& unported = j.at("backend").at("unsupported_features");
            for (const spk::Json& feature : unported.items()) {
                const std::string name = feature.as_string();
                if (!all.empty()) all += ", ";
                all += name;
                ++count;
                if (name == "overscan") overscan_listed = true;
                if (name == "date_imprint") date_listed = true;
            }
        } else {
            out("  !! capabilities parse failed: %s\n", error.c_str());
        }
        out("  unsupported_features: [%s]\n", all.c_str());
        check("unsupported_features == [date_imprint]",
              count == 1 && date_listed && !overscan_listed, "[" + all + "]");
    }

    out("\n=== [2] R7: spk_warm_up and spk_open while overscan is active ===\n");
    {
        char* warm_json = nullptr;
        const spk_status wst =
            spk_warm_up(engine, "kodak_portra_400", "kodak_portra_endura", &warm_json);
        out("  spk_warm_up status %d | %.900s\n", int(wst), warm_json ? warm_json : "(null)");
        if (warm_json) spk_string_free(warm_json);
        // R7 (plan Section 5): a warm-up step that runs the film chain fails
        // because its 64 x 64 probe frame is not the gate's shape. That is a
        // known side effect of Stage A, not a refusal: warm-up keeps its
        // contract (a failed step is not fatal) and spk_open still answers.
        check("spk_warm_up keeps its contract (a failed step is not fatal)",
              wst == SPK_OK, "");
    }

    const std::string s135 =
        "{\"preview_long_edge\":1200,\"overscan_active\":true,"
        "\"overscan_format\":\"135\",\"overscan_edge_text\":\"KODAK PORTRA 400\"}";

    out("\n=== [3] 135 geometry on a 1200 x 800 frame (px = 36.25/1200) ===\n");
    {
        const GeoProbe g = probe_overscan(engine, 1200, 800, s135);
        const double px = 36.25 / 1200.0;
        const double across_mm = g.canvas_h * g.mm_per_px;
        const double along_mm = g.canvas_w * g.mm_per_px;
        const double edge_to_gate = (double(g.canvas_h) - 800.0) / 2.0 * g.mm_per_px;
        out("  open=%s | spk_render status %d | geometry %.700s\n",
            g.opened ? "ok" : "FAILED", int(g.render_status), g.json.c_str());
        out("  render error: %.200s\n", g.render_error.empty() ? "(none)" : g.render_error.c_str());
        out("  canvas %u x %u | mm/px %.9g | vertical %d | format %s\n", g.canvas_w,
            g.canvas_h, g.mm_per_px, g.vertical ? 1 : 0, g.format.c_str());
        check("spk_open under overscan_active returns a session (R7)", g.opened,
              g.opened ? "" : g.render_error);
        check("geometry valid, canvas_w/h > 0", g.valid && g.canvas_w > 0 && g.canvas_h > 0,
              g.json);
        check("mm_per_px == 36.25 / 1200", std::fabs(g.mm_per_px - px) < 1e-9,
              std::to_string(g.mm_per_px));
        check("135 canvas spans the film's width, (34.8, 35.2] mm",
              34.8 < across_mm && across_mm <= 35.2, std::to_string(across_mm));
        check("135 canvas is the frame plus two part-gaps",
              36.25 + 1.4 < along_mm && along_mm < 36.25 + 2.0, std::to_string(along_mm));
        check("135 gate sits ~0.6 mm inside the perforations",
              5.3 < edge_to_gate && edge_to_gate < 5.45, std::to_string(edge_to_gate));
    }

    out("\n=== [4] seeds: same seed twice is byte-identical; frame_seed moves the film ===\n");
    {
        const GeoProbe a = probe_overscan(engine, 1200, 800, s135);
        const GeoProbe b = probe_overscan(engine, 1200, 800, s135);
        const std::string seeded =
            "{\"preview_long_edge\":1200,\"overscan_active\":true,"
            "\"overscan_format\":\"135\",\"overscan_edge_text\":\"KODAK PORTRA 400\","
            "\"overscan_frame_seed\":2}";
        const GeoProbe c = probe_overscan(engine, 1200, 800, seeded);
        out("  same seed twice: %s\n  frame_seed=2: %s\n", a.json == b.json ? "identical" : "DIFFERENT",
            c.json != a.json ? "moves the film" : "NO CHANGE");
        check("same seed, byte-identical geometry", !a.json.empty() && a.json == b.json, "");
        check("another frame seed moves the film", !a.json.empty() && c.json != a.json, "");
    }

    out("\n=== [5] 120_6x6 geometry on a 1000 x 1000 frame (px = 56/1000) ===\n");
    {
        const std::string d =
            "{\"preview_long_edge\":1000,\"overscan_active\":true,"
            "\"overscan_format\":\"120_6x6\",\"overscan_edge_text\":\"KODAK 200\"}";
        const GeoProbe g = probe_overscan(engine, 1000, 1000, d);
        const double px = 56.0 / 1000.0;
        const double across_mm = g.canvas_h * g.mm_per_px;
        out("  open=%s | render status %d | canvas %u x %u | mm/px %.9g | %.300s\n",
            g.opened ? "ok" : "FAILED", int(g.render_status), g.canvas_w, g.canvas_h,
            g.mm_per_px, g.render_error.c_str());
        check("120 canvas spans the film's width, (60.7, 61.3) mm",
              60.7 < across_mm && across_mm < 61.3, std::to_string(across_mm));
        check("6x6 mm_per_px == 56 / 1000", std::fabs(g.mm_per_px - px) < 1e-9,
              std::to_string(g.mm_per_px));
    }

    out("\n=== [6] 10 formats x orientation x pair ===\n");
    out("  (a valid layout may still fail the render at spk_overscan_canvas: Stage B's kernel)\n");
    {
        // The format table, mirrored from overscan.cpp's kFormats (name, along,
        // across). Fixture data for the matrix, not a second implementation.
        struct Fmt { const char* name; double along, across; };
        static const Fmt kFmt[] = {
            {"135", 36.25, 24.3},     {"135_half", 18.0, 24.0}, {"120_645", 41.5, 56.0},
            {"120_6x6", 56.0, 56.0},  {"120_6x7", 69.5, 56.0},  {"120_6x8", 76.0, 56.0},
            {"120_6x9", 84.0, 56.0},  {"135_xpan", 65.0, 24.0}, {"120_6x12", 112.0, 56.0},
            {"120_6x17", 168.0, 56.0},
        };
        int laid = 0, laid_expected = 0;
        int pairs_laid = 0, pairs_expected = 0;
        int pairs_refused = 0, pairs_refused_expected = 0;
        int surprises = 0;
        for (const Fmt& f : kFmt) {
            for (int orientation = 0; orientation < 2; ++orientation) {
                for (int pair = 0; pair < 2; ++pair) {
                    const bool half_pair = pair && std::string(f.name) == "135_half";
                    const bool expect_layout = !pair || half_pair;
                    const double long_mm = pair ? f.along + 19.0 : std::max(f.along, f.across);
                    const double short_mm = pair ? f.across : std::min(f.along, f.across);
                    const uint32_t long_px = 1200;
                    uint32_t short_px = uint32_t(std::lround(double(long_px) * short_mm / long_mm));
                    if (short_px < 1) short_px = 1;
                    const bool vertical = orientation == 1;
                    const uint32_t w = vertical ? short_px : long_px;
                    const uint32_t h = vertical ? long_px : short_px;
                    char delta[300];
                    std::snprintf(delta, sizeof delta,
                                  "{\"preview_long_edge\":%u,\"overscan_active\":true,"
                                  "\"overscan_format\":\"%s\",\"overscan_pair\":%s}",
                                  long_px, f.name, pair ? "true" : "false");
                    const GeoProbe g = probe_overscan(engine, w, h, delta);
                    const bool pair_rule =
                        g.render_error.find("a pair is two half frames") != std::string::npos;
                    const bool overscan_error = g.render_error.find("overscan:") != std::string::npos;
                    if (expect_layout) {
                        ++laid_expected;
                        if (pair) ++pairs_expected;
                        const bool ok = g.valid && g.canvas_w > 0 && g.canvas_h > 0 &&
                                        g.format == f.name &&
                                        std::fabs(g.mm_per_px - long_mm / double(long_px)) < 1e-9;
                        if (ok) { if (pair) ++pairs_laid; else ++laid; }
                        else ++surprises;
                        out("  %-9s %-9s pair=%d -> %s canvas %ux%u  mm/px %.6g  %s\n", f.name,
                            vertical ? "vertical" : "landscape", pair,
                            ok ? "laid out" : "FAILED", g.canvas_w, g.canvas_h, g.mm_per_px,
                            ok ? "" : g.render_error.c_str());
                    } else {
                        ++pairs_refused_expected;
                        if (!g.valid && pair_rule) ++pairs_refused;
                        else ++surprises;
                        out("  %-9s %-9s pair=1 -> %s  %s\n", f.name,
                            vertical ? "vertical" : "landscape",
                            pair_rule ? "refused as documented" : "UNEXPECTED",
                            g.render_error.c_str());
                    }
                    (void)overscan_error;
                }
            }
        }
        out("  layouts %d/%d (of which pairs %d/%d), pair refusals %d/%d, surprises %d\n", laid,
            laid_expected - pairs_expected, pairs_laid, pairs_expected, pairs_refused,
            pairs_refused_expected, surprises);
        check("every format laid out in both orientations",
              laid == laid_expected - pairs_expected, std::to_string(laid));
        check("135_half pairs laid out", pairs_laid == pairs_expected,
              std::to_string(pairs_laid));
        check("a pair is refused outside 135_half", pairs_refused == pairs_refused_expected,
              std::to_string(pairs_refused));
        check("no unexpected layout failure", surprises == 0, std::to_string(surprises));
    }

    out("\n=== [7] unknown format is refused with the format list ===\n");
    {
        const std::string d =
            "{\"preview_long_edge\":1200,\"overscan_active\":true,\"overscan_format\":\"110\"}";
        const GeoProbe g = probe_overscan(engine, 1200, 800, d);
        out("  error: %.260s\n", g.render_error.c_str());
        check("error names the format and lists the table",
              g.render_error.find("overscan: unknown format '110'") != std::string::npos &&
                  g.render_error.find("120_6x17") != std::string::npos,
              g.render_error);
        check("no geometry for a refused format", !g.valid, g.json);
    }

    out("\n=== [8] summary ===\n");
    out("  Stage A scope: geometry only. ovs_rasterise() refused every group, so no glyph\n");
    out("  was drawn; the four overscan kernels are stages B-D and no .comp was added (36\n");
    out("  SPIR-V modules), so a render stops at spk_overscan_canvas by design.\n");
    out("  Stage A assertions failed: %d\n", fails);
    destroy_engine(engine, "stage 10 end");
    out("\n=== STAGE 10 RESULT: %s ===\n", fails == 0 ? "PASS" : "FAIL");
}

// ---------------------------------------------------------------------------
// Stage 11 (M7c): P-03c's coverage rasteriser. Stage 10 proved the layout; this
// stage drives `ovs_rasterise` with the layout the engine itself reports, so the
// host fill (bbox, even-odd spans, analytic circle, separable blur) runs on the
// device instead of only in the host harness. Nothing here is a second
// implementation of the layout: the gate corners come out of
// `spk_overscan_geometry`, and the film -> canvas map is rebuilt from them, so a
// wrong reconstruction would show up as a bbox that misses the expected window.
void run_stage11(const char* resources) {
    out("\n### STAGE 11: P-03c overscan coverage rasteriser\n");
    stage_precondition(11, "overscan coverage rasteriser");
    if (!stage0_allowed()) return;

    int fails = 0;
    auto check = [&](const char* name, bool ok, const std::string& detail) {
        if (!ok) ++fails;
        out("  %s %-62s %s\n", ok ? "PASS" : "FAIL", name, detail.c_str());
    };

    out("  text_ready=%d -> Text ops are skipped (Stage F shapes the glyphs; no glyph is\n",
        int(spk::ovs_text_ready()));
    out("  invented here, and a skipped Text op writes nothing into cov)\n");

    const std::string s135 =
        "{\"preview_long_edge\":1200,\"overscan_active\":true,"
        "\"overscan_format\":\"135\",\"overscan_edge_text\":\"KODAK PORTRA 400\"}";

    spk_engine* engine = spk_engine_create(resources, nullptr);
    if (!engine) {
        out("!! spk_engine_create returned NULL: %s\n", spk_last_error(nullptr));
        out("  the rasteriser rows need the geometry: NOT RUN on this host\n");
        out("\n=== STAGE 11 RESULT: %s (rasteriser not run) ===\n", fails ? "FAIL" : "PARTIAL");
        return;
    }
    ++g_live_engines;

    out("\n=== [1] the layout the engine reports for 135 at 1200 x 800 ===\n");
    const GeoProbe geo = probe_overscan(engine, 1200, 800, s135);
    out("  open=%s | render status %d | canvas %u x %u | mm/px %.9g | %.300s\n",
        geo.opened ? "ok" : "FAILED", int(geo.render_status), geo.canvas_w, geo.canvas_h,
        geo.mm_per_px, geo.render_error.c_str());
    check("geometry valid, canvas_w/h > 0 (stage 10 restated)",
          geo.valid && geo.canvas_w > 0 && geo.canvas_h > 0, geo.json);

    spk::Json gj;
    std::string jerr;
    double gw = 0.0, gh = 0.0;
    double q[8] = {0, 0, 0, 0, 0, 0, 0, 0};
    bool corners_ok = false;
    const bool parsed = !geo.json.empty() && spk::Json::parse(geo.json, gj, jerr);
    if (parsed) {
        const spk::Json& gm = gj.at("gate_mm");
        if (gm.items().size() == 2) {
            gw = gm.items()[0].as_double();
            gh = gm.items()[1].as_double();
        }
        const spk::Json& gates = gj.at("gates");
        if (!gates.items().empty() && gates.items()[0].items().size() == 8) {
            for (int i = 0; i < 8; ++i) q[i] = gates.items()[0].items()[size_t(i)].as_double();
            corners_ok = true;
        }
    } else {
        out("  !! geometry parse failed: %s\n", jerr.c_str());
    }
    check("geometry JSON carries gate_mm and one 4-corner gate",
          corners_ok && gw > 0.0 && gh > 0.0,
          "gate_mm " + std::to_string(gw) + " x " + std::to_string(gh));

    out("\n=== [2] rebuild film -> canvas from the reported gate corners ===\n");
    // The reported corners are normalised canvas px in film order
    // (s0,t0), (s1,t0), (s1,t1), (s0,t1). Put the film origin on corner 0 and
    // solve the affine map: canvas_px = e + al*s + be*t, z + ga*s + de*t.
    const double cw = double(geo.canvas_w), ch = double(geo.canvas_h);
    const double e = q[0] * cw, z = q[1] * ch;
    const double al = (q[2] * cw - e) / gw, ga = (q[3] * ch - z) / gw;
    const double be = (q[6] * cw - e) / gh, de = (q[7] * ch - z) / gh;
    out("  canvas_px = (%.6g,%.6g) + [[%.9g,%.9g],[%.9g,%.9g]] * (s,t) mm\n", e, z, al, be, ga,
        de);

    spk::OverscanLayout L{};
    L.valid = true;
    L.format = geo.format;
    L.px = geo.mm_per_px;
    L.canvas_w = geo.canvas_w;
    L.canvas_h = geo.canvas_h;
    L.vertical = geo.vertical;
    L.gate_s0 = 0.0;
    L.gate_t0 = 0.0;
    L.gate_along = gw;
    L.gate_across = gh;
    // `ovs_rasterise` maps film -> canvas as (A^-1 (s-cs, t-ct) + (cu,cv)) / px,
    // so A^-1 is the px-scaled affine map above and A is its inverse.
    const double m00 = L.px * al, m01 = L.px * be, m10 = L.px * ga, m11 = L.px * de;
    const double det = m00 * m11 - m01 * m10;
    bool layout_ok = corners_ok && std::fabs(det) > 0.0 && L.px > 0.0;
    if (layout_ok) {
        L.A[0] = m11 / det;
        L.A[1] = -m01 / det;
        L.A[2] = -m10 / det;
        L.A[3] = m00 / det;
        L.cu = L.px * e;
        L.cv = L.px * z;
        L.cs = 0.0;
        L.ct = 0.0;
    }
    check("film -> canvas map is invertible", layout_ok, "det " + std::to_string(det));
    if (!layout_ok) {
        destroy_engine(engine, "stage 11 end");
        out("\n=== STAGE 11 RESULT: %s (layout not rebuilt) ===\n", fails == 0 ? "PASS" : "FAIL");
        return;
    }

    out("\n=== [3] one gate-rect Poly covering the centre 80%% of the frame ===\n");
    // The imprint groups' blur (overscan.cpp:2036), so the separable pass runs.
    spk::Group g;
    g.blur_mm = 0.015;
    {
        spk::Op op;
        op.kind = spk::Op::Poly;
        op.gain = 0.7;
        op.pts = {0.1 * gw, 0.1 * gh, 0.9 * gw, 0.1 * gh, 0.9 * gw, 0.9 * gh, 0.1 * gw, 0.9 * gh};
        g.ops.push_back(op);
    }
    const double pad = 3.0 + 3.0 * g.blur_mm / L.px;
    double exmin = 1e30, eymin = 1e30, exmax = -1e30, eymax = -1e30;
    for (int k = 0; k < 4; ++k) {
        const double s = (k == 0 || k == 3) ? 0.1 * gw : 0.9 * gw;
        const double t = (k < 2) ? 0.1 * gh : 0.9 * gh;
        const double x = e + al * s + be * t, y = z + ga * s + de * t;
        exmin = std::min(exmin, x);
        exmax = std::max(exmax, x);
        eymin = std::min(eymin, y);
        eymax = std::max(eymax, y);
    }

    std::vector<float> cov, cov2;
    int x0 = 0, y0 = 0, w = 0, h = 0;
    int x0b = 0, y0b = 0, wb = 0, hb = 0;
    const double t0 = now_ms();
    const bool ok = spk::ovs_rasterise(L, g, cov, x0, y0, w, h);
    const double ms = now_ms() - t0;
    const bool ok2 = spk::ovs_rasterise(L, g, cov2, x0b, y0b, wb, hb);

    out("  bbox (%d,%d) %d x %d | expected x [%.2f,%.2f] y [%.2f,%.2f] +-pad %.2f | %.2f ms\n", x0,
        y0, w, h, exmin, exmax, eymin, eymax, pad, ms);
    check("ovs_rasterise returns true with w, h > 0", ok && w > 0 && h > 0,
          std::to_string(w) + " x " + std::to_string(h));
    check("x0, y0, x0+w, y0+h lie inside the canvas",
          ok && x0 >= 0 && y0 >= 0 && x0 + w <= int(L.canvas_w) && y0 + h <= int(L.canvas_h),
          "(" + std::to_string(x0) + "," + std::to_string(y0) + ")");
    check("cov.size() == w * h", ok && cov.size() == size_t(w) * size_t(h),
          std::to_string(cov.size()));
    check("bbox covers the 80% gate window (+-2 px)",
          ok && std::fabs(double(x0) - (exmin - pad)) <= 2.0 &&
              std::fabs(double(y0) - (eymin - pad)) <= 2.0 &&
              std::fabs(double(x0 + w) - (exmax + pad)) <= 2.0 &&
              std::fabs(double(y0 + h) - (eymax + pad)) <= 2.0,
          "");

    if (ok && w > 0 && h > 0) {
        double sum = 0.0, mx = 0.0;
        for (float v : cov) {
            sum += double(v);
            mx = std::max(mx, double(v));
        }
        const double mean = sum / double(cov.size());
        const float centre = cov[size_t(h / 2) * size_t(w) + size_t(w / 2)];
        const float c00 = cov[0], c10 = cov[size_t(w) - 1];
        const float c01 = cov[size_t(h - 1) * size_t(w)];
        const float c11 = cov[size_t(h - 1) * size_t(w) + size_t(w) - 1];
        out("  mean %.6f | max %.6f | centre %.6f (gain 0.7) | corners %.3g %.3g %.3g %.3g\n",
            mean, mx, double(centre), double(c00), double(c10), double(c01), double(c11));
        check("centre pixel == gain +-0.02", std::fabs(double(centre) - 0.7) <= 0.02,
              std::to_string(centre));
        check("four window corners outside the bbox are 0",
              c00 == 0.0f && c10 == 0.0f && c01 == 0.0f && c11 == 0.0f, "");
        check("mean sits between the 80% area share and gain",
              mean > 0.25 && mean <= 0.700001, std::to_string(mean));
    } else {
        check("centre pixel == gain +-0.02", false, "no coverage");
        check("four window corners outside the bbox are 0", false, "no coverage");
        check("mean sits between the 80% area share and gain", false, "no coverage");
    }

    out("\n=== [4] determinism: the same Group twice ===\n");
    const bool same_geom = ok && ok2 && x0 == x0b && y0 == y0b && w == wb && h == hb &&
                           cov.size() == cov2.size();
    check("second run returns the same bbox and size", same_geom, "");
    check("second run is byte-identical (memcmp)",
          same_geom && !cov.empty() &&
              std::memcmp(cov.data(), cov2.data(), cov.size() * sizeof(float)) == 0,
          std::to_string(cov.size() * sizeof(float)) + " bytes");

    out("\n=== [5] text_ready ===\n");
    out("  text_ready=%d -> Stage F loads the bundled fonts at create, so a Text op\n",
        int(spk::ovs_text_ready()));
    out("  now shapes glyphs instead of being skipped; stage 12 exercises that.\n");
    check("ovs_text_ready() == 1 once Stage F ships the fonts", spk::ovs_text_ready(), "");

    destroy_engine(engine, "stage 11 end");
    out("\n=== STAGE 11 RESULT: %s ===\n", fails == 0 ? "PASS" : "FAIL");
}

// ---------------------------------------------------------------------------
// Stage 12 (M7f): P-03f's text raster. The 135 edge imprint string is measured
// through `ovs_text_width` and shaped through `ovs_rasterise` on the device, so
// the stb_truetype path (hmtx advances, glyf outlines, even-odd fill) runs on
// the same fonts the app ships. The layout is rebuilt from the gate corners the
// engine reports, exactly as stage 11 does, so a wrong reconstruction shows up
// as a bbox that misses the string.
void run_stage12(const char* resources) {
    out("\n### STAGE 12: P-03f overscan text raster\n");
    stage_precondition(12, "overscan text raster");
    if (!stage0_allowed()) return;

    int fails = 0;
    auto check = [&](const char* name, bool ok, const std::string& detail) {
        if (!ok) ++fails;
        out("  %s %-62s %s\n", ok ? "PASS" : "FAIL", name, detail.c_str());
    };

    // The imprint string and the numbers the layout uses for 135 (`overscan.cpp`
    // edge text: 1 mm caps, 0.04 mm tracking).
    const char* kText = "KODAK 400TX";
    const char* kFont = "HelveticaNeue";
    const double kSize = 1.0;
    const double kTracking = 0.04;

    out("\n=== [1] text_ready and the width ===\n");
    out("  text_ready=%d before spk_engine_create (create sets the font dir)\n",
        int(spk::ovs_text_ready()));

    const std::string s135 =
        "{\"preview_long_edge\":1200,\"overscan_active\":true,"
        "\"overscan_format\":\"135\",\"overscan_edge_text\":\"KODAK PORTRA 400\"}";

    spk_engine* engine = spk_engine_create(resources, nullptr);
    if (!engine) {
        out("!! spk_engine_create returned NULL: %s\n", spk_last_error(nullptr));
        out("  the rasteriser rows need the geometry: NOT RUN on this host\n");
        out("\n=== STAGE 12 RESULT: %s (rasteriser not run) ===\n", fails ? "FAIL" : "PARTIAL");
        return;
    }
    ++g_live_engines;

    // `spk_engine_create` is what calls `ovs_set_font_dir(<resources>/fonts)`,
    // so text is only ready after it. Everything text-related goes below this
    // line, never above it.
    out("  text_ready=%d after spk_engine_create (fonts are read lazily)\n",
        int(spk::ovs_text_ready()));
    check("ovs_text_ready() == 1", spk::ovs_text_ready(), "");

    // AFM advances in 1/1000 em: K 667 O 778 D 722 A 667 K 667 space 278
    // 4 556 0 556 0 556 T 611 X 667 => 6.725 mm, plus 11 * 0.04 = 0.44 mm.
    const double expect_mm = 7.165;
    const double w_mm = spk::ovs_text_width(kFont, kSize, kText, kTracking, 1.0);
    check("width == 7.165 mm (AFM, <=0.5%)",
          std::fabs(w_mm - expect_mm) <= 0.005 * expect_mm,
          "got " + std::to_string(w_mm) + " mm");

    out("\n=== [2] the layout the engine reports for 135 at 1200 x 800 ===\n");
    const GeoProbe geo = probe_overscan(engine, 1200, 800, s135);
    out("  open=%s | render status %d | canvas %u x %u | mm/px %.9g | %.300s\n",
        geo.opened ? "ok" : "FAILED", int(geo.render_status), geo.canvas_w, geo.canvas_h,
        geo.mm_per_px, geo.render_error.c_str());

    spk::Json gj;
    std::string jerr;
    double gw = 0.0, gh = 0.0;
    double q[8] = {0, 0, 0, 0, 0, 0, 0, 0};
    bool corners_ok = false;
    const bool parsed = !geo.json.empty() && spk::Json::parse(geo.json, gj, jerr);
    if (parsed) {
        const spk::Json& gm = gj.at("gate_mm");
        if (gm.items().size() == 2) {
            gw = gm.items()[0].as_double();
            gh = gm.items()[1].as_double();
        }
        const spk::Json& gates = gj.at("gates");
        if (!gates.items().empty() && gates.items()[0].items().size() == 8) {
            for (int i = 0; i < 8; ++i) q[i] = gates.items()[0].items()[size_t(i)].as_double();
            corners_ok = true;
        }
    } else {
        out("  !! geometry parse failed: %s\n", jerr.c_str());
    }
    check("geometry valid, gate_mm and one 4-corner gate",
          geo.valid && geo.canvas_w > 0 && geo.canvas_h > 0 && corners_ok && gw > 0.0 &&
              gh > 0.0,
          "gate_mm " + std::to_string(gw) + " x " + std::to_string(gh));

    const double cw = double(geo.canvas_w), ch = double(geo.canvas_h);
    const double e = q[0] * cw, z = q[1] * ch;
    const double al = (q[2] * cw - e) / gw, ga = (q[3] * ch - z) / gw;
    const double be = (q[6] * cw - e) / gh, de = (q[7] * ch - z) / gh;

    spk::OverscanLayout L{};
    L.valid = true;
    L.format = geo.format;
    L.px = geo.mm_per_px;
    L.canvas_w = geo.canvas_w;
    L.canvas_h = geo.canvas_h;
    L.vertical = geo.vertical;
    L.gate_s0 = 0.0;
    L.gate_t0 = 0.0;
    L.gate_along = gw;
    L.gate_across = gh;
    const double m00 = L.px * al, m01 = L.px * be, m10 = L.px * ga, m11 = L.px * de;
    const double det = m00 * m11 - m01 * m10;
    bool layout_ok = corners_ok && std::fabs(det) > 0.0 && L.px > 0.0;
    if (layout_ok) {
        L.A[0] = m11 / det;
        L.A[1] = -m01 / det;
        L.A[2] = -m10 / det;
        L.A[3] = m00 / det;
        L.cu = L.px * e;
        L.cv = L.px * z;
        L.cs = 0.0;
        L.ct = 0.0;
    }
    check("film -> canvas map is invertible", layout_ok, "det " + std::to_string(det));
    if (!layout_ok) {
        destroy_engine(engine, "stage 12 end");
        out("\n=== STAGE 12 RESULT: %s (layout not rebuilt) ===\n", fails == 0 ? "PASS" : "FAIL");
        return;
    }

    out("\n=== [3] one Text op on the gate centre ===\n");
    spk::Group g;
    {
        spk::Op op;
        op.kind = spk::Op::Text;
        op.text = kText;
        op.font = kFont;
        op.size_mm = kSize;
        op.gain = 1.0;
        op.tracking_mm = kTracking;
        op.s = 0.5 * gw;
        op.t = 0.5 * gh;
        g.ops.push_back(op);
    }

    std::vector<float> cov, cov2;
    int x0 = 0, y0 = 0, w = 0, h = 0;
    int x0b = 0, y0b = 0, wb = 0, hb = 0;
    const double t0 = now_ms();
    const bool ok = spk::ovs_rasterise(L, g, cov, x0, y0, w, h);
    const double ms = now_ms() - t0;
    const bool ok2 = spk::ovs_rasterise(L, g, cov2, x0b, y0b, wb, hb);

    out("  width %.6f mm = %.2f px (size %.3f mm, tracking %.3f mm)\n", w_mm, w_mm / L.px,
        kSize, kTracking);
    out("  bbox (%d,%d) %d x %d | %.2f ms (fill + no blur)\n", x0, y0, w, h, ms);
    check("ovs_rasterise returns true with w, h > 0", ok && w > 0 && h > 0,
          std::to_string(w) + " x " + std::to_string(h));
    check("bbox lies inside the canvas",
          ok && x0 >= 0 && y0 >= 0 && x0 + w <= int(L.canvas_w) && y0 + h <= int(L.canvas_h),
          "(" + std::to_string(x0) + "," + std::to_string(y0) + ")");

    double mx = 0.0, sum = 0.0;
    int inked = 0;
    if (ok) {
        for (float v : cov) {
            mx = std::max(mx, double(v));
            sum += double(v);
            if (v >= 0.5f) ++inked;
        }
    }
    out("  max cov %.6f | ink pixels %d | mean %.6f\n", mx, inked,
        cov.empty() ? 0.0 : sum / double(cov.size()));
    check("0 < max cov <= gain", ok && mx > 0.0 && mx <= 1.0 + 1e-6, std::to_string(mx));
    check("glyphs put ink on the page", ok && inked > 0, std::to_string(inked) + " px >= 0.5");

    const bool same_geom = ok && ok2 && x0 == x0b && y0 == y0b && w == wb && h == hb &&
                           cov.size() == cov2.size();
    check("second run is byte-identical (memcmp)",
          same_geom && !cov.empty() &&
              std::memcmp(cov.data(), cov2.data(), cov.size() * sizeof(float)) == 0,
          std::to_string(cov.size() * sizeof(float)) + " bytes");

    destroy_engine(engine, "stage 12 end");
    out("\n=== STAGE 12 RESULT: %s ===\n", fails == 0 ? "PASS" : "FAIL");
}

// Stage 13 (P-03e): the date back with and without the overscan switch.
//
// `date_imprint` is no longer refused -- it left `kUnported` and
// `windows_unported_error` -- so the question here is what it does when
// `overscan.active` is false. `node_overscan` carries a date-only path
// (`date_only`: an identity layout over the bare frame, `overscan.cpp:2220`),
// so `placement = frame` with the `lcd` face must render. The requests that
// path cannot serve (`rebate`, the `data` face, `data_text`, a 120 format) must
// come back as a readable dependency error rather than an in-frame date.
void run_stage13(const char* resources) {
    out("\n### STAGE 13: P-03e date imprint\n");
    stage_precondition(13, "date imprint");
    if (!stage0_allowed()) return;

    int fails = 0;
    auto check = [&](const char* name, bool ok, const std::string& detail) {
        if (!ok) ++fails;
        out("  %s %-62s %s\n", ok ? "PASS" : "FAIL", name, detail.c_str());
    };

    // The string the app formats: `'26 9 28` (year, month, day) on the LCD face,
    // bottom-right corner, 1 mm caps.
    const std::string kDateOff =
        "{\"preview_long_edge\":1200,\"date_imprint_active\":true,"
        "\"date_imprint_text\":\"'26 9 28\",\"date_imprint_style\":\"lcd\","
        "\"date_imprint_corner\":\"br\",\"date_imprint_size\":1.0}";
    const std::string kDateOn =
        "{\"preview_long_edge\":1200,\"overscan_active\":true,"
        "\"overscan_format\":\"135\",\"date_imprint_active\":true,"
        "\"date_imprint_text\":\"'26 9 28\",\"date_imprint_style\":\"lcd\","
        "\"date_imprint_corner\":\"br\",\"date_imprint_size\":1.0}";
    // The one request the date-only path cannot serve: the rebate sits in the
    // inter-frame gap, and with the edge print off there is no gap to sit in.
    const std::string kDateRebate =
        "{\"preview_long_edge\":1200,\"date_imprint_active\":true,"
        "\"date_imprint_text\":\"'26 9 28\",\"date_imprint_style\":\"lcd\","
        "\"date_imprint_placement\":\"rebate\"}";

    out("\n=== [1] the delta and the capability list ===\n");
    const bool accepted_off = param_preflight(kDateOff.c_str());
    const bool accepted_on = param_preflight(kDateOn.c_str());
    check("validate_delta accepts date_imprint (overscan off and on)",
          accepted_off && accepted_on,
          accepted_off && accepted_on ? "" : "see PARAM PREFLIGHT above");

    spk_engine* engine = spk_engine_create(resources, nullptr);
    if (!engine) {
        out("!! spk_engine_create returned NULL: %s\n", spk_last_error(nullptr));
        out("  the render rows need a device: NOT RUN on this host\n");
        out("\n=== STAGE 13 RESULT: %s (renders not run) ===\n", fails ? "FAIL" : "PARTIAL");
        return;
    }
    ++g_live_engines;

    // `spk_engine_create` is what calls `ovs_set_font_dir(<resources>/fonts)`, so
    // the rasteriser is only known after it -- and the date is drawn by it.
    out("  text_ready=%d (0 == no glyph would ever be drawn)\n", int(spk::ovs_text_ready()));
    check("ovs_text_ready() == 1", spk::ovs_text_ready(), "");

    // `capabilities` is what a UI greys a control out with; the date must not be
    // on that list any more.
    const char* caps_raw = spk_capabilities(engine);
    const std::string caps = caps_raw ? caps_raw : "";
    spk::Json cj;
    std::string cerr;
    std::string unported;
    bool caps_ok = false;
    if (!caps.empty() && spk::Json::parse(caps, cj, cerr)) {
        const spk::Json& u = cj.at("unsupported_features");
        caps_ok = u.items().empty();
        for (size_t i = 0; i < u.items().size(); ++i) {
            if (i) unported += ", ";
            unported += u.items()[i].as_string();
        }
    } else {
        unported = "capabilities unparsable: " + cerr;
    }
    out("  unsupported_features: [%s]\n", unported.c_str());
    check("capabilities lists no unsupported feature", caps_ok, "[" + unported + "]");

    // One session, one live render, the raw error text on any failure.
    struct Probe {
        bool opened = false;
        std::string open_error;
        spk_status status = SPK_ERR_GPU;
        std::string render_error;
        double ms = 0.0;
        int reprint = 0;
        uint32_t w = 0, h = 0;
    };
    auto probe = [&](const std::string& delta) {
        Probe p;
        std::vector<float> pixels = make_frame(1200, 800, 3);
        const spk_image image{pixels.data(), 1200, 800, 3};
        char* open_json = nullptr;
        spk_session* session = spk_open(engine, &image, delta.c_str(), &open_json);
        if (open_json) spk_string_free(open_json);
        pixels.clear();
        pixels.shrink_to_fit();
        if (!session) {
            const char* e = spk_last_error(engine);
            p.open_error = e ? e : "(null)";
            return p;
        }
        p.opened = true;
        spk_result r{};
        p.status = spk_render(session, "live", &r);
        if (p.status != SPK_OK) {
            const char* e = spk_last_error(engine);
            p.render_error = e ? e : "(null)";
        } else {
            p.ms = r.elapsed_ms;
            p.reprint = r.reprint;
            p.w = r.width;
            p.h = r.height;
        }
        spk_result_free(&r);
        spk_session_release(session);
        return p;
    };

    out("\n=== [2] overscan off: the date on the bare frame ===\n");
    const Probe off = probe(kDateOff);
    out("  open=%s | render status %d | %ux%u | %.2f ms | reprint=%d\n",
        off.opened ? "ok" : "FAILED", int(off.status), off.w, off.h, off.ms, off.reprint);
    if (!off.open_error.empty()) out("  open error: %s\n", off.open_error.c_str());
    if (!off.render_error.empty()) out("  render error: %s\n", off.render_error.c_str());
    check("date renders with overscan off (spk_open + spk_render)",
          off.opened && off.status == SPK_OK,
          off.opened ? off.render_error : off.open_error);

    out("\n=== [3] overscan on: the date over the canvas ===\n");
    const Probe on = probe(kDateOn);
    out("  open=%s | render status %d | %ux%u | %.2f ms | reprint=%d\n",
        on.opened ? "ok" : "FAILED", int(on.status), on.w, on.h, on.ms, on.reprint);
    if (!on.open_error.empty()) out("  open error: %s\n", on.open_error.c_str());
    if (!on.render_error.empty()) out("  render error: %s\n", on.render_error.c_str());
    check("date renders with overscan on (spk_open + spk_render)",
          on.opened && on.status == SPK_OK, on.opened ? on.render_error : on.open_error);

    out("\n=== [4] the refusal that keeps 'rebate' honest ===\n");
    const Probe rebate = probe(kDateRebate);
    out("  open=%s | %s\n", rebate.opened ? "ok" : "refused",
        rebate.opened ? rebate.render_error.c_str() : rebate.open_error.c_str());
    check("placement 'rebate' without overscan is refused, not moved in-frame",
          !rebate.opened, rebate.opened ? "opened a session: silent downgrade" : rebate.open_error);

    destroy_engine(engine, "stage 13 end");
    out("\n=== STAGE 13 RESULT: %s ===\n", fails == 0 ? "PASS" : "FAIL");
}

// Stage 14 (P-03d): the perforations' light path -- `spk_overscan_film_present`
// (where the holes are) and `spk_overscan_light` (the light through them, or
// the print's black). Two questions: `overscan` is no longer refused, so
// `capabilities` must not list it; and the holes must read as holes -- light
// with `holes = white`, the print's black with `holes = black` -- without the
// knife edge the two kernels exist to avoid.
//
// The measurement is `tests/overscan_checks.py`'s `perf_values`: the band 2.3 to
// 4.5 mm from the film's long edge (the top perforation row, between the edge
// and the gate), per-pixel mean of RGB, 99th percentile. `carrier = none` is
// the default and makes the canvas the film's width, so a canvas row is a film
// millimetre through `mm_per_px`. Without a Vulkan device `spk_engine_create`
// fails; that reason is printed as it came and nothing here is invented.
struct HoleProbe {
    bool opened = false;
    std::string open_error, render_error;
    spk_status status = SPK_ERR_GPU;
    double ms = 0.0;
    uint32_t w = 0, h = 0;
    std::vector<uint16_t> rgba;   // RGBA16, rows packed to w * 4
    uint32_t canvas_w = 0, canvas_h = 0;
    double mm_per_px = 0.0;
    bool vertical = false, valid = false;
};

HoleProbe probe_holes(spk_engine* engine, uint32_t fw, uint32_t fh, const std::string& delta) {
    HoleProbe p;
    std::vector<float> pixels = make_frame(fw, fh, 3);
    const spk_image image{pixels.data(), fw, fh, 3};
    char* open_json = nullptr;
    spk_session* session = spk_open(engine, &image, delta.c_str(), &open_json);
    if (open_json) spk_string_free(open_json);
    pixels.clear();
    pixels.shrink_to_fit();
    if (!session) {
        const char* e = spk_last_error(engine);
        p.open_error = e ? e : "(null)";
        return p;
    }
    p.opened = true;
    spk_result r{};
    const double t0 = now_ms();
    p.status = spk_render(session, "live", &r);
    p.ms = now_ms() - t0;
    if (p.status != SPK_OK) {
        const char* e = spk_last_error(engine);
        p.render_error = e ? e : "(null)";
    } else if (r.rgba16 && r.width && r.height) {
        p.w = r.width;
        p.h = r.height;
        p.rgba.resize(size_t(p.w) * size_t(p.h) * 4u);
        for (uint32_t y = 0; y < p.h; ++y)
            std::memcpy(p.rgba.data() + size_t(y) * p.w * 4u,
                        r.rgba16 + size_t(y) * r.row_stride_px * 4u,
                        size_t(p.w) * 4u * sizeof(uint16_t));
    }
    spk_result_free(&r);
    char* gj = nullptr;
    if (spk_overscan_geometry(session, &gj) == SPK_OK && gj) {
        spk::Json j;
        std::string error;
        if (spk::Json::parse(gj, j, error)) {
            p.valid = j.at("valid").as_bool(false);
            p.canvas_w = uint32_t(j.at("canvas_w").as_int(0));
            p.canvas_h = uint32_t(j.at("canvas_h").as_int(0));
            p.mm_per_px = j.at("mm_per_px").as_double(0.0);
            p.vertical = j.at("vertical").as_bool(false);
        }
        spk_string_free(gj);
    }
    spk_session_release(session);
    return p;
}

struct BandStats {
    size_t n = 0;
    double p1 = 0.0, p50 = 0.0, p99 = 0.0;
};

// The band the reference test reads: 2.3-4.5 mm out from the film's long edge,
// the perforation row. Rows for a horizontal film, columns for a vertical one
// (`mm_per_px` is isotropic, and with no carrier the canvas is the film's
// width, so the band starts at the canvas' own edge).
BandStats perforation_band(const HoleProbe& p) {
    BandStats s;
    if (!p.valid || p.mm_per_px <= 0.0 || p.rgba.empty()) return s;
    const int lo = int(std::lround(2.3 / p.mm_per_px));
    const int hi = int(std::lround(4.5 / p.mm_per_px));
    std::vector<double> v;
    auto take = [&](uint32_t x, uint32_t y) {
        const uint16_t* q = &p.rgba[(size_t(y) * p.w + x) * 4u];
        v.push_back((double(q[0]) + double(q[1]) + double(q[2])) / 3.0);
    };
    if (!p.vertical) {
        const int y0 = std::max(0, lo), y1 = std::min(int(p.h), hi);
        for (int y = y0; y < y1; ++y)
            for (uint32_t x = 0; x < p.w; ++x) take(x, uint32_t(y));
    } else {
        const int x0 = std::max(0, lo), x1 = std::min(int(p.w), hi);
        for (uint32_t y = 0; y < p.h; ++y)
            for (int x = x0; x < x1; ++x) take(uint32_t(x), y);
    }
    if (v.empty()) return s;
    std::sort(v.begin(), v.end());
    // Nearest-rank percentiles: numpy interpolates, this does not; on a 70-row
    // band of an 800 px canvas the difference is a code or two of 65535.
    const size_t last = v.size() - 1;
    s.n = v.size();
    s.p1 = v[size_t(0.01 * double(last))];
    s.p50 = v[size_t(0.50 * double(last))];
    s.p99 = v[size_t(0.99 * double(last))];
    return s;
}

void run_stage14(const char* resources) {
    out("\n### STAGE 14: P-03d perforation light path\n");
    stage_precondition(14, "perforation light path");
    if (!stage0_allowed()) return;

    int fails = 0;
    auto check = [&](const char* name, bool ok, const std::string& detail) {
        if (!ok) ++fails;
        out("  %s %-62s %s\n", ok ? "PASS" : "FAIL", name, detail.c_str());
    };
    auto num = [](double v) {
        char b[48];
        std::snprintf(b, sizeof b, "%.0f", v);
        return std::string(b);
    };

    const std::string kWhite =
        "{\"preview_long_edge\":1200,\"overscan_active\":true,"
        "\"overscan_format\":\"135\",\"overscan_holes\":\"white\","
        "\"overscan_carrier\":\"none\"}";
    const std::string kBlack =
        "{\"preview_long_edge\":1200,\"overscan_active\":true,"
        "\"overscan_format\":\"135\",\"overscan_holes\":\"black\","
        "\"overscan_carrier\":\"none\"}";
    const std::string kCarrierBlack =
        "{\"preview_long_edge\":1200,\"overscan_active\":true,"
        "\"overscan_format\":\"135\",\"overscan_holes\":\"white\","
        "\"overscan_carrier\":\"black\"}";
    const std::string kCarrierOpen =
        "{\"preview_long_edge\":1200,\"overscan_active\":true,"
        "\"overscan_format\":\"135\",\"overscan_holes\":\"white\","
        "\"overscan_carrier\":\"open\"}";

    out("\n=== [1] engine create and the capability list ===\n");
    const double t_create0 = now_ms();
    spk_engine* engine = spk_engine_create(resources, nullptr);
    const double t_create = now_ms() - t_create0;
    if (!engine) {
        out("!! spk_engine_create returned NULL: %s\n", spk_last_error(nullptr));
        out("  the render rows need a Vulkan device: NOT RUN on this host\n");
        out("\n=== STAGE 14 RESULT: %s (renders not run) ===\n", fails ? "FAIL" : "PARTIAL");
        return;
    }
    ++g_live_engines;
    out("  created in %.1f ms\n", t_create);

    // `unsupported_features` is what a UI greys a control out with; the holes'
    // kernels are in, so `overscan` must be off that list (only `date_imprint`
    // may remain, and even that is P-03e's).
    const char* caps_raw = spk_capabilities(engine);
    const std::string caps = caps_raw ? caps_raw : "";
    std::string listed;
    bool caps_parsed = false, overscan_listed = false;
    {
        spk::Json cj;
        std::string cerr;
        if (!caps.empty() && spk::Json::parse(caps, cj, cerr)) {
            caps_parsed = true;
            const spk::Json& u = cj.at("unsupported_features");
            for (size_t i = 0; i < u.items().size(); ++i) {
                const std::string f = u.items()[i].as_string();
                if (i) listed += ", ";
                listed += f;
                if (f == "overscan") overscan_listed = true;
            }
        } else {
            listed = "capabilities unparsable: " + cerr;
        }
    }
    out("  unsupported_features: [%s]\n", listed.c_str());
    check("capabilities no longer lists overscan", caps_parsed && !overscan_listed, "[" + listed + "]");

    out("\n=== [2] holes = white: the scan's light through them ===\n");
    const HoleProbe white = probe_holes(engine, 1200, 800, kWhite);
    const BandStats bw = perforation_band(white);
    out("  open=%s | render status %d | %ux%u | %.2f ms\n", white.opened ? "ok" : "FAILED",
        int(white.status), white.w, white.h, white.ms);
    out("  canvas %u x %u | mm/px %.6f | band %zu px | p1 %.0f | p50 %.0f | p99 %.0f\n",
        white.canvas_w, white.canvas_h, white.mm_per_px, bw.n, bw.p1, bw.p50, bw.p99);
    if (!white.open_error.empty()) out("  open error: %s\n", white.open_error.c_str());
    if (!white.render_error.empty()) out("  render error: %s\n", white.render_error.c_str());
    check("135 / holes=white / carrier=none renders",
          white.opened && white.status == SPK_OK && white.w > 0,
          white.opened ? white.render_error : white.open_error);
    check("the holes show the light (p99 > 0.9 of full scale)",
          bw.n > 0 && bw.p99 > 0.9 * 65535.0, num(bw.p99) + " of 65535");

    out("\n=== [3] holes = black: the print's black, darker than the rebate ===\n");
    const HoleProbe black = probe_holes(engine, 1200, 800, kBlack);
    const BandStats bb = perforation_band(black);
    out("  open=%s | render status %d | %ux%u | %.2f ms\n", black.opened ? "ok" : "FAILED",
        int(black.status), black.w, black.h, black.ms);
    out("  band %zu px | p1 %.0f | p50 %.0f | p99 %.0f\n", bb.n, bb.p1, bb.p50, bb.p99);
    if (!black.open_error.empty()) out("  open error: %s\n", black.open_error.c_str());
    if (!black.render_error.empty()) out("  render error: %s\n", black.render_error.c_str());
    check("135 / holes=black / carrier=none renders",
          black.opened && black.status == SPK_OK && black.w > 0,
          black.opened ? black.render_error : black.open_error);
    check("black holes stay dark (p99 < 0.25 of full scale)",
          bb.n > 0 && bb.p99 < 0.25 * 65535.0, num(bb.p99) + " of 65535");
    check("black holes read: the hood is below half the rebate",
          bb.n > 0 && bb.p50 > 0.0 && bb.p1 < 0.5 * bb.p50,
          "p1 " + num(bb.p1) + " vs median " + num(bb.p50));

    out("\n=== [4] the same seeds render the same pixels ===\n");
    const HoleProbe white2 = probe_holes(engine, 1200, 800, kWhite);
    const bool same_shape = white.w == white2.w && white.h == white2.h && white.w > 0;
    const bool same_bytes =
        same_shape && !white.rgba.empty() && white.rgba.size() == white2.rgba.size() &&
        std::memcmp(white.rgba.data(), white2.rgba.data(), white.rgba.size() * sizeof(uint16_t)) == 0;
    out("  %ux%u vs %ux%u | %s\n", white.w, white.h, white2.w, white2.h,
        same_bytes ? "byte-identical" : "differs");
    check("two renders of one request are byte-identical (memcmp)", same_bytes,
          std::to_string(white.rgba.size() * sizeof(uint16_t)) + " bytes");

    out("\n=== [5] the carrier: black and open still render ===\n");
    const HoleProbe cb = probe_holes(engine, 1200, 800, kCarrierBlack);
    out("  carrier=black: open=%s status %d %ux%u %.2f ms%s%s\n", cb.opened ? "ok" : "FAILED",
        int(cb.status), cb.w, cb.h, cb.ms,
        cb.open_error.empty() ? "" : " | ", cb.open_error.c_str());
    check("carrier=black renders", cb.opened && cb.status == SPK_OK && cb.w > 0,
          cb.opened ? cb.render_error : cb.open_error);
    const HoleProbe co = probe_holes(engine, 1200, 800, kCarrierOpen);
    out("  carrier=open:  open=%s status %d %ux%u %.2f ms%s%s\n", co.opened ? "ok" : "FAILED",
        int(co.status), co.w, co.h, co.ms,
        co.open_error.empty() ? "" : " | ", co.open_error.c_str());
    check("carrier=open renders", co.opened && co.status == SPK_OK && co.w > 0,
          co.opened ? co.render_error : co.open_error);

    destroy_engine(engine, "stage 14 end");
    out("\n=== STAGE 14 RESULT: %s ===\n", fails == 0 ? "PASS" : "FAIL");
}

}  // namespace

std::string run_spike(const char* resources, const char* log_path, int stage) {
    g_out.clear();
    g_live_engines = 0;

    if (log_path && *log_path) {
        g_log = std::fopen(log_path, "a");
        if (g_log) {
            // Every line is explicitly flushed in out(); unbuffered mode also
            // covers formatting done between out() calls.
            std::setvbuf(g_log, nullptr, _IONBF, 0);
        }
    }

    const int previous_stage = g_last_stage;
    g_previous_stage = previous_stage;
    g_last_stage = stage;

    out("\n============================================================\n");
    out("spk spike v4 | stage %d | %s\n", stage, timestamp_now().c_str());
    out("build_info: %s\n", spk_build_info());
    out("resources: %s\n", resources ? resources : "(null)");
    out("log file: %s\n", (log_path && *log_path) ? log_path : "(none: memory only)");
    out("previous_stage: %d | live_engines: %d\n", previous_stage, g_live_engines);
    out("============================================================\n");

    const bool quick = false;
    switch (stage) {
        case 0: run_stage0(resources, quick, false); break;
        case 1: run_stage_big(resources, 1, 4000, 3000, "12MP", false); break;
        case 2: run_stage_big(resources, 2, 6000, 4000, "24MP", false); break;
        case 3: run_stage_big(resources, 3, 8192, 5464, "45MP", true); break;
        case 4: run_stage0(resources, quick, true); break;
        case 5: run_stage5(resources); break;
        case 6: run_stage6(resources); break;
        case 7: run_stage7(resources); break;
        case 8: run_stage8(resources); break;
        case 9: run_stage9(resources); break;
        case 10: run_stage10(resources); break;
        case 11: run_stage11(resources); break;
        case 12: run_stage12(resources); break;
        case 13: run_stage13(resources); break;
        case 14: run_stage14(resources); break;
        default:
            out("!! unknown stage %d (expected 0..14)\n", stage);
            break;
    }

    out("\n=== STAGE %d END | %s | live_engines=%d ===\n", stage, timestamp_now().c_str(),
        g_live_engines);
    out("DONE\n");

    if (g_log) {
        std::fflush(g_log);
        std::fclose(g_log);
        g_log = nullptr;
    }
    return g_out;
}
