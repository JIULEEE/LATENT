// FR-20b / M7 步骤 6：RAW 解码的宿主侧性能与内存实测。
//
// 目的：真机离线（设备掉线）时，也要有「全尺寸解码多久、峰值 RSS 多少、half_size 什么时候触发」
// 三个数字，而且必须能被下一个人复跑。所以这里不 mock LibRaw、不复用单测里的断言代码，
// 直接调 `latent_raw::decode()` / `decode_bayer()`，量的是同一份 native 代码。
//
// 为什么一个进程只跑一个 case：峰值 RSS 是「进程生命周期内的高水位」，跑完 45 MP 再跑 12 MP
// 就量不到 12 MP 自己的峰值了。所以脚本每个档位起一次进程，`peak_rss_mb` 才是这一档的峰值
// （含解释器启动的 ~10 MB 基线，`rss_before_mb` 同时打印出来，可自行扣掉）。
//
// 用法：raw_perf.exe <case> [fixturesDir]
//   case = sample（真样张 sample-raw.dng，约 8 MP）
//         | mp12 | mp24 | mp45（合成 CFA：4000x3000 / 6000x4000 / 8256x5504，24 MP 预算）
//         | mp45half（同 45 MP，但预算 12 MP → 触发 half_size，作对照）
// 退出码：0 = 跑完；2 = 参数/文件问题；3 = 解码失败
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <chrono>
#include <string>
#include <vector>

#include "raw_source.h"

#ifdef _WIN32
#include <windows.h>
#include <psapi.h>
#else
#include <sys/resource.h>
#endif

namespace {

#ifdef _WIN32
double peak_rss_mb() {
    PROCESS_MEMORY_COUNTERS_EX pmc;
    std::memset(&pmc, 0, sizeof(pmc));
    if (!GetProcessMemoryInfo(GetCurrentProcess(),
                              reinterpret_cast<PROCESS_MEMORY_COUNTERS*>(&pmc), sizeof(pmc))) {
        return -1;
    }
    return static_cast<double>(pmc.PeakWorkingSetSize) / (1024.0 * 1024.0);
}
double rss_mb() {
    PROCESS_MEMORY_COUNTERS_EX pmc;
    std::memset(&pmc, 0, sizeof(pmc));
    if (!GetProcessMemoryInfo(GetCurrentProcess(),
                              reinterpret_cast<PROCESS_MEMORY_COUNTERS*>(&pmc), sizeof(pmc))) {
        return -1;
    }
    return static_cast<double>(pmc.WorkingSetSize) / (1024.0 * 1024.0);
}
#else
double peak_rss_mb() {
    struct rusage ru;
    if (getrusage(RUSAGE_SELF, &ru) != 0) return -1;
    // Linux 的 ru_maxrss 是 KB；macOS 是字节。宿主只用 Linux/Windows。
    return static_cast<double>(ru.ru_maxrss) / 1024.0;
}
double rss_mb() { return peak_rss_mb(); }
#endif

double now_ms() {
    using clock = std::chrono::steady_clock;
    return std::chrono::duration<double, std::milli>(clock::now().time_since_epoch()).count();
}

// 合成 CFA：不做随机数（保证可复现），但要有横向/纵向梯度与一点点高频，
// 免得去马赛克在「全同值」图上走极端分支。
std::vector<uint16_t> make_cfa(uint32_t w, uint32_t h) {
    std::vector<uint16_t> src(static_cast<size_t>(w) * h);
    for (uint32_t y = 0; y < h; ++y) {
        for (uint32_t x = 0; x < w; ++x) {
            const uint32_t v = 600u + ((x * 7u + y * 13u) % 2600u) + ((x ^ y) & 0x3fu);
            src[static_cast<size_t>(y) * w + x] = static_cast<uint16_t>(v);
        }
    }
    return src;
}

void report(const char* name, const std::string& mode, const latent_raw::Image& img,
            uint64_t raw_pixels, const latent_raw::Options& opts, double wall_ms,
            double rss_before) {
    const bool half = latent_raw::half_size_for(raw_pixels, opts);
    std::printf("perf case=%s mode=%s raw_px=%llu budget=%llu half=%d scale=%u out=%ux%u "
                "open_ms=%.1f unpack_ms=%.1f process_ms=%.1f convert_ms=%.1f wall_ms=%.1f "
                "out_floats=%zu rss_before_mb=%.1f peak_rss_mb=%.1f\n",
                name, mode.c_str(), static_cast<unsigned long long>(raw_pixels),
                static_cast<unsigned long long>(opts.max_pixels), half ? 1 : 0, img.scale,
                img.width, img.height, img.open_ms, img.unpack_ms, img.process_ms,
                img.convert_ms, wall_ms, img.rgb.size(), rss_before, peak_rss_mb());
}

}  // namespace

int main(int argc, char** argv) {
    if (argc < 2) {
        std::fprintf(stderr, "usage: raw_perf <sample|mp12|mp24|mp45> [fixturesDir]\n");
        return 2;
    }
    const std::string bucket = argv[1];
    std::string fixtures = (argc > 2) ? argv[2] : "engine-ohos/tests/fixtures";
    if (!fixtures.empty() && fixtures.back() == '/') fixtures.pop_back();

    latent_raw::Options opts;  // 默认 24 MP 预算，与 imageService.openPixelBudget() 的默认一致
    const double rss_before = rss_mb();
    latent_raw::Image img;
    latent_raw::Status st;

    if (bucket == "sample") {
        const std::string path = fixtures + "/sample-raw.dng";
        latent_raw::ProbeInfo info;
        const double tp = now_ms();
        const latent_raw::Status ps = latent_raw::probe(path, info);
        const double probe_ms = now_ms() - tp;
        if (ps.ok) {
            std::printf("probe ok=1 ms=%.1f raw=%ux%u visible=%ux%u bits=%u cfa=%d(%s) "
                        "white=%u black=%u make=\"%s\" model=\"%s\" decoder=%s version=%s lossy=%d\n",
                        probe_ms, info.raw_width, info.raw_height, info.width, info.height,
                        info.bits, info.cfa, latent_raw::cfa_name(info.cfa), info.white_level,
                        info.black_level, info.make.c_str(), info.model.c_str(),
                        info.decoder.c_str(), latent_raw::libraw_version(),
                        info.lossy_dng ? 1 : 0);
        } else {
            std::printf("probe ok=0 ms=%.1f reason=%s\n", probe_ms, ps.reason.c_str());
        }
        const double t0 = now_ms();
        st = latent_raw::decode(path, opts, img);
        const double wall = now_ms() - t0;
        if (!st.ok) {
            std::fprintf(stderr, "decode failed: %s\n", st.reason.c_str());
            return 3;
        }
        // half_size_for 判的是传感器读出像素，不是有效画面：优先用 probe 的 raw_*。
        const uint64_t raw_px = info.raw_width > 0 && info.raw_height > 0
            ? static_cast<uint64_t>(info.raw_width) * info.raw_height
            : static_cast<uint64_t>(img.width) * img.height;
        report("sample", "file", img, raw_px, opts, wall, rss_before);
        return 0;
    }

    struct Case { const char* name; uint32_t w; uint32_t h; };
    const Case cases[] = {
        {"mp12", 4000, 3000},
        {"mp24", 6000, 4000},
        {"mp45", 8256, 5504},
        // 12 MP 预算下的 45 MP 机身：raw_px(45.4M) > 12M 预算 → 触发 half_size（v0.34.4 起阈值是 1 倍）。
        // 这一档是专门用来量「半尺寸到底省多少内存/时间」的对照行。
        {"mp45half", 8256, 5504},
    };
    const Case* chosen = nullptr;
    for (const Case& c : cases) {
        if (bucket == c.name) chosen = &c;
    }
    if (chosen == nullptr) {
        std::fprintf(stderr, "unknown case: %s\n", bucket.c_str());
        return 2;
    }
    if (bucket == "mp45half") opts.max_pixels = 12000000;

    std::vector<uint16_t> cfa = make_cfa(chosen->w, chosen->h);
    const uint64_t raw_px = static_cast<uint64_t>(chosen->w) * chosen->h;
    const double t0 = now_ms();
    st = latent_raw::decode_bayer(cfa.data(), chosen->w, chosen->h, 0 /* RGGB */, opts, img);
    const double wall = now_ms() - t0;
    if (!st.ok) {
        std::fprintf(stderr, "decode_bayer failed: %s\n", st.reason.c_str());
        return 3;
    }
    report(chosen->name, "synthetic-cfa", img, raw_px, opts, wall, rss_before);
    return 0;
}
