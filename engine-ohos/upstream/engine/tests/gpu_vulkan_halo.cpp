// Coupler halo calibration (M7 S7).
//
// How many rows of context does an IIR gaussian mixture need before the rows it
// owns stop depending on where its buffer ends? `Blur::iir_warmup` answers that
// analytically (a part in a million of the seed, measured off the recurrence's
// homogeneous solution). This probe answers it *empirically* on the shipped
// `Blur::mixture` path, which is the only way to say what a band boundary
// actually costs in pixels: the analytic number is a bound on the seed's decay,
// and the backward pass smooths the forward one's transient on top of it, so the
// measured k is expected to be smaller -- and the question S7 has to answer is
// whether it is smaller *enough* to pay for itself.
//
// The measurement is the band itself. A band is a crop: the kernels seed their
// forward pass at row 0 and the backward pass at the last row of whatever buffer
// they are handed, so cropping to [r0-k, r0+B+k) *is* the warmed band -- same
// kernels, same order, same clamping at the crop's own ends. Compare its rows
// [k, k+B) against the whole plane's and the difference is exactly what a
// boundary would have added.
//
// Content is deterministic broadband noise with no smooth ramp: a ramp hides a
// missing tail because the quantiser eats the difference (`tests/strip_fir.py`
// learned that, which is why its fixture adds a 5-row ripple).
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

#include "gpu/gpu.hpp"
#include "gpu_vulkan_read.hpp"
#include "pipeline/blur.hpp"

namespace {
using spk::Blur;
using spk::Image;

constexpr uint32_t kWidth = 64;   // columns: the horizontal pass is exact per row
constexpr uint32_t kHeight = 8192;  // rows: room for >2k of context either side
constexpr uint32_t kBand = 512;     // band depth = the 45 MP strip floor
constexpr uint32_t kBandRow0 = 3840;

std::vector<float> content(uint32_t height, uint32_t width) {
    std::vector<float> plane(size_t(height) * width * 3);
    for (uint32_t y = 0; y < height; ++y)
        for (uint32_t x = 0; x < width; ++x) {
            uint32_t h = (x + 1u) * 2654435761u ^ (y + 1u) * 2246822519u;
            h ^= h >> 15;
            h *= 2654435761u;
            h ^= h >> 13;
            // [0.2, 0.8]: a log-density-like range, nonnegative, no ramp.
            const float v = 0.2f + 0.6f * float(h & 0xffffu) / 65535.0f;
            for (uint32_t c = 0; c < 3; ++c) plane[(size_t(y) * width + x) * 3 + c] = v;
        }
    return plane;
}

std::vector<Blur::Component> components(const std::vector<std::pair<double, double>>& spec) {
    std::vector<Blur::Component> list;
    for (const auto& entry : spec) {
        Blur::Component c;
        for (int ch = 0; ch < 3; ++ch) {
            c.weight[ch] = entry.second;
            c.sigma[ch] = entry.first;
        }
        list.push_back(c);
    }
    return list;
}

// `mixture` over rows [row0, row0 + rows) of `src`, read back as floats.
bool run(spk::gpu::Gpu* gpu, Blur& blur, const std::vector<float>& src, uint32_t row0,
         uint32_t rows, const std::vector<Blur::Component>& comps, std::vector<float>& out,
         std::string& error) {
    std::vector<float> crop(size_t(rows) * kWidth * 3);
    std::memcpy(crop.data(), src.data() + size_t(row0) * kWidth * 3, crop.size() * sizeof(float));
    auto buffer = gpu->upload(crop.data(), crop.size() * sizeof(float), error);
    if (!buffer) return false;
    Image in;
    in.buf = buffer;
    in.h = rows;
    in.w = kWidth;
    in.c = 3;
    Image result;
    if (!blur.mixture(in, comps, result, error)) return false;
    return read_test_buffer(gpu, result.buf, out, error);
}

// Largest |band - whole| over the band's own rows, with `k` context rows taken
// from *inside* the crop above and below (clamped at the plane's ends, exactly
// as `band_from` clamps at top and bottom).
double band_error(spk::gpu::Gpu* gpu, Blur& blur, const std::vector<float>& src,
                  const std::vector<float>& whole, uint32_t k,
                  const std::vector<Blur::Component>& comps, std::string& error) {
    const uint32_t top = kBandRow0 >= k ? kBandRow0 - k : 0;
    const uint32_t bottom = std::min(kHeight, kBandRow0 + kBand + k);
    std::vector<float> out;
    if (!run(gpu, blur, src, top, bottom - top, comps, out, error)) return -1.0;
    double worst = 0.0;
    for (uint32_t y = kBandRow0; y < kBandRow0 + kBand; ++y)
        for (uint32_t x = 0; x < kWidth * 3; ++x) {
            const double a = out[size_t(y - top) * kWidth * 3 + x];
            const double b = whole[size_t(y) * kWidth * 3 + x];
            worst = std::max(worst, std::fabs(a - b));
        }
    return worst;
}

// The k scan is geometric because the error decays geometrically; 1-2 % of a
// step is well below the difference between neighbouring k's here.
std::vector<uint32_t> candidates() {
    std::vector<uint32_t> list;
    for (uint32_t k = 0; k <= 256; k += 8) list.push_back(k);
    for (uint32_t k = 288; k <= 768; k += 32) list.push_back(k);
    for (uint32_t k = 832; k <= 1536; k += 64) list.push_back(k);
    for (uint32_t k = 1600; k <= 3072; k += 128) list.push_back(k);
    return list;
}

struct Curve {
    uint32_t at_eps = 0;   // first k with error <= 1e-6   (the analytic target)
    uint32_t at_16bit = 0;  // first k with error <= 1/65535/2 (half a 16-bit code)
    uint32_t at_8bit = 0;   // first k with error <= 1/255/2  (half an 8-bit code)
    double at_warmup = 0;   // error at `Blur::iir_warmup`
    uint32_t warmup = 0;
    double worst_seen = 0;
};

bool curve(spk::gpu::Gpu* gpu, Blur& blur, const std::vector<float>& src,
           const std::vector<float>& whole, const std::vector<Blur::Component>& comps,
           uint32_t warm, Curve& result, std::string& error) {
    result.warmup = warm;
    const std::vector<uint32_t> ks = candidates();
    bool got_eps = false, got_16 = false, got_8 = false;
    for (uint32_t k : ks) {
        const double e = band_error(gpu, blur, src, whole, k, comps, error);
        if (e < 0.0) return false;
        result.worst_seen = std::max(result.worst_seen, e);
        if (!got_8 && e <= 1.0 / 255.0 / 2.0) { result.at_8bit = k; got_8 = true; }
        if (!got_16 && e <= 1.0 / 65535.0 / 2.0) { result.at_16bit = k; got_16 = true; }
        if (!got_eps && e <= 1e-6) { result.at_eps = k; got_eps = true; }
    }
    // Reported separately: the analytic warm-up is the number the executor would
    // actually be given, and the point is whether it is enough by itself.
    result.at_warmup = band_error(gpu, blur, src, whole, warm, comps, error);
    return result.at_warmup >= 0.0;
}

void report(const char* label, const Curve& c) {
    // `warmup` is `Blur::iir_warmup`, which returns the cap when the state had
    // not decayed by then -- so 512 here means "at least 512", not "512 is
    // enough" (`err@warmup` says which). The empirical columns are the ones
    // that answer the question, and they are measurements, not a re-derivation.
    std::printf("%-22s warmup(cap) %4u  k(1e-6) %5u  k(16bit) %5u  k(8bit) %5u  "
                "err@warmup %.3e  err@k=0 %.3e\n",
                label, c.warmup, c.at_eps, c.at_16bit, c.at_8bit, c.at_warmup, c.worst_seen);
}

void cost(const Curve& c, const char* what) {
    const double rows = double(c.at_eps);
    std::printf("    %s: k=%.0f rows = %.1f%% of a 5464-row frame; band(512)+2k = %.0f rows "
                "(%.0f%% of the frame); work x%.2f at strip 512, x%.2f at strip 1024\n",
                what, rows, 100.0 * rows / 5464.0, 512.0 + 2 * rows,
                100.0 * (512.0 + 2 * rows) / 5464.0, (512.0 + 2 * rows) / 512.0,
                (1024.0 + 2 * rows) / 1024.0);
}

}  // namespace

int main(int argc, char** argv) {
    if (argc != 2) {
        std::fprintf(stderr, "usage: spk_vulkan_halo <resources>\n");
        return 2;
    }
    std::string error;
    spk::gpu::Gpu* gpu = spk::gpu::Gpu::create_vulkan(std::string(argv[1]) + "/vulkan", error);
    if (!gpu) {
        std::fprintf(stderr, "Vulkan device: %s\n", error.c_str());
        return 1;
    }
    std::printf("Vulkan device: %s\n", gpu->device_name().c_str());
    Blur blur(gpu);

    const std::vector<float> src = content(kHeight, kWidth);

    // The four sigmas `dir_coupler_diffusion()` asks for at 45 MP (pitch
    // 35000/8192 = 4.2725 um/px): the 20 um core and the 200 um tail's
    // three-term exponential fit. Weights are the fit's, so the mixture is the
    // node's, not a stand-in.
    const std::pair<double, double> coupler45[] = {
        {4.68, 0.94}, {25.09, 0.06 * 0.1633}, {71.32, 0.06 * 0.6496}, {129.59, 0.06 * 0.1870}};
    std::printf("band %u rows at row %u, plane %ux%u, noise content\n", kBand, kBandRow0,
                kWidth, kHeight);

    for (const auto& entry : coupler45) {
        const std::vector<Blur::Component> comps = components({{entry.first, 1.0}});
        std::vector<float> whole;
        if (!run(gpu, blur, src, 0, kHeight, comps, whole, error)) {
            std::fprintf(stderr, "sigma %.2f whole: %s\n", entry.first, error.c_str());
            return 1;
        }
        const double sigma[3] = {entry.first, entry.first, entry.first};
        const uint32_t warm = Blur::iir_warmup(entry.first);
        Curve c;
        if (!curve(gpu, blur, src, whole, comps, warm, c, error)) {
            std::fprintf(stderr, "sigma %.2f: %s\n", entry.first, error.c_str());
            return 1;
        }
        char label[32];
        std::snprintf(label, sizeof label, "sigma %.2f", entry.first);
        report(label, c);
        cost(c, "empirical");
        std::printf("    analytic warmup %u rows = %.1f%% of frame, work x%.2f at strip 512\n",
                    warm, 100.0 * warm / 5464.0, double(kBand + 2 * warm) / kBand);
        (void)sigma;
    }

    // The mixture as a whole, which is what `film_couplers_demand` sees: the
    // components are alternatives, so the widest one sets the number.
    std::vector<std::pair<double, double>> spec;
    for (const auto& entry : coupler45) spec.push_back(entry);
    const std::vector<Blur::Component> mix = components(spec);
    std::vector<float> whole;
    if (!run(gpu, blur, src, 0, kHeight, mix, whole, error)) {
        std::fprintf(stderr, "mixture whole: %s\n", error.c_str());
        return 1;
    }
    const Blur::Demand demand = Blur::demand(mix);
    std::printf("mixture demand: carried %d halo %u warmup %u\n", int(demand.carried),
                demand.halo, demand.warmup);
    Curve c;
    // `demand` refuses this mixture (warm-up >= cap), so calibrate against the
    // widest component's analytic warm-up, which is the number a plan would use.
    const uint32_t warm = Blur::iir_warmup(129.59);
    if (!curve(gpu, blur, src, whole, mix, warm, c, error)) {
        std::fprintf(stderr, "mixture: %s\n", error.c_str());
        return 1;
    }
    report("mixture 45MP", c);
    cost(c, "empirical");
    std::printf("    analytic warmup %u rows = %.1f%% of frame\n", warm,
                100.0 * warm / 5464.0);

    delete gpu;
    return 0;
}
