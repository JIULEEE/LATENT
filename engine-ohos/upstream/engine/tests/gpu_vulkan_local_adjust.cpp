// Headless checks for FR-16's local mask (`spk_local_mask_apply`).
//
// The shape contract is deliberately narrow: 0/1 are the existing linear
// gradient (shape 1 used to be radial in this repo, but the app-side radial
// mode is now 2), 2 is a circular radial mask with its radius normalised by
// the frame's long edge, and anything else is the identity. The old linear
// output is pinned by a SHA-256 anchor so a refactor of the branch cannot
// silently move every rendered frame.
#include "gpu/gpu.hpp"
#include "gpu_vulkan_read.hpp"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <memory>
#include <string>
#include <vector>

namespace {
using spk::gpu::Arg;
using spk::gpu::BufferRef;
using spk::gpu::Gpu;

struct Image {
    uint32_t width;
    uint32_t height;
    std::vector<float> rgb;  // 3 floats per pixel
};

// --- SHA-256 (FIPS 180-4), only for the regression anchors -----------------
uint32_t rotr(uint32_t x, int n) { return (x >> n) | (x << (32 - n)); }

std::string sha256_hex(const std::vector<float>& values) {
    static const uint32_t k[64] = {
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1,
        0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
        0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
        0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
        0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
        0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
        0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
        0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
        0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2};
    uint32_t h[8] = {0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
                     0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19};
    const uint8_t* bytes = reinterpret_cast<const uint8_t*>(values.data());
    const size_t byte_count = values.size() * sizeof(float);
    const size_t padded = ((byte_count + 8) / 64 + 1) * 64;
    std::vector<uint8_t> message(padded, 0);
    if (byte_count) std::memcpy(message.data(), bytes, byte_count);
    message[byte_count] = 0x80;
    const uint64_t bits = uint64_t(byte_count) * 8;
    for (int i = 0; i < 8; ++i) message[padded - 1 - i] = uint8_t(bits >> (8 * i));
    for (size_t block = 0; block < padded; block += 64) {
        uint32_t w[64];
        for (int i = 0; i < 16; ++i) {
            const uint8_t* p = &message[block + 4 * i];
            w[i] = (uint32_t(p[0]) << 24) | (uint32_t(p[1]) << 16) |
                   (uint32_t(p[2]) << 8) | uint32_t(p[3]);
        }
        for (int i = 16; i < 64; ++i) {
            const uint32_t s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3);
            const uint32_t s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10);
            w[i] = w[i - 16] + s0 + w[i - 7] + s1;
        }
        uint32_t a = h[0], b = h[1], c = h[2], d = h[3];
        uint32_t e = h[4], f = h[5], g = h[6], hh = h[7];
        for (int i = 0; i < 64; ++i) {
            const uint32_t s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
            const uint32_t ch = (e & f) ^ (~e & g);
            const uint32_t t1 = hh + s1 + ch + k[i] + w[i];
            const uint32_t s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
            const uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
            const uint32_t t2 = s0 + maj;
            hh = g; g = f; f = e; e = d + t1;
            d = c; c = b; b = a; a = t1 + t2;
        }
        h[0] += a; h[1] += b; h[2] += c; h[3] += d;
        h[4] += e; h[5] += f; h[6] += g; h[7] += hh;
    }
    char out[65];
    for (int i = 0; i < 8; ++i) std::snprintf(out + 8 * i, 9, "%08x", h[i]);
    return std::string(out, 64);
}

// The pre-radial linear kernel, transcribed from the shader as it stood before
// the radial branch: smoothstep over a band of width `length` centred on 0.
double linear_weight(double fx, double fy, const double p[9]) {
    const double angle = p[1] * 3.14159265358979323846 / 180.0;
    const double u = fx - p[4], v = fy - p[5];
    const double s = u * std::cos(angle) + v * std::sin(angle);
    const double half_band = std::max(0.5 * p[2], 1e-4);
    const double t = std::clamp((s + half_band) / (2.0 * half_band), 0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
}

// Radial weight exactly as the new shader defines it: pixel distance from the
// centre divided by the frame's long edge, then 1 - smoothstep over the
// feather band.
double radial_weight(double fx, double fy, const double p[9], uint32_t width, uint32_t height) {
    const double long_edge = double(std::max(width, height));
    const double dx = (fx - p[4]) * double(width);
    const double dy = (fy - p[5]) * double(height);
    const double d = std::sqrt(dx * dx + dy * dy) / long_edge;
    const double r = std::max(p[2], 0.0);
    const double feather = std::clamp(p[3], 0.0, 1.0);
    if (feather <= 1e-6) return d <= r ? 1.0 : 0.0;
    const double inner = r * (1.0 - feather);
    const double t = std::clamp((d - inner) / (r - inner), 0.0, 1.0);
    return 1.0 - t * t * (3.0 - 2.0 * t);
}

Image make_image(uint32_t width, uint32_t height) {
    Image image{width, height, std::vector<float>(size_t(width) * height * 3)};
    for (size_t i = 0; i < image.rgb.size(); ++i)
        image.rgb[i] = 0.05f + 1.9f * float((i * 37) % 101) / 100.0f;
    return image;
}

bool dispatch(Gpu* gpu, const Image& input, const double p[9], std::vector<float>& out,
              std::string& error) {
    const float params[9] = {float(p[0]), float(p[1]), float(p[2]), float(p[3]),
                             float(p[4]), float(p[5]), float(p[6]),
                             float(input.width), float(input.height)};
    const uint32_t n[] = {uint32_t(input.width * input.height)};
    auto in = gpu->upload(input.rgb.data(), input.rgb.size() * sizeof(float), error);
    auto pb = gpu->upload(params, sizeof params, error);
    auto ob = gpu->upload(std::vector<float>(input.rgb.size(), -12345.25f).data(),
                          input.rgb.size() * sizeof(float), error);
    if (!in || !pb || !ob) return false;
    if (!gpu->dispatch("spk_local_mask_apply",
                       {Arg::buf(in), Arg::buf(pb), Arg::inline_bytes(n, 1), Arg::buf(ob)},
                       input.width * input.height, error)) return false;
    if (!read_test_buffer(gpu, ob, out, error)) return false;
    return true;
}

bool bitwise_equal(const std::vector<float>& a, const std::vector<float>& b) {
    return a.size() == b.size() &&
           std::memcmp(a.data(), b.data(), a.size() * sizeof(float)) == 0;
}

size_t pixel_near(uint32_t width, uint32_t height, double fx, double fy) {
    const uint32_t x = std::min<uint32_t>(uint32_t(fx * width), width - 1);
    const uint32_t y = std::min<uint32_t>(uint32_t(fy * height), height - 1);
    return size_t(y) * width + x;
}

void make_radial_params(double p[9], double ev) {
    p[0] = ev;        // ev
    p[1] = 0;         // angle, ignored by radial
    p[2] = 0.30;      // radius, normalised by the long edge
    p[3] = 0.40;      // feather, fraction of the radius
    p[4] = 0.50;      // centre x
    p[5] = 0.50;      // centre y
    p[6] = 2;         // shape: radial
}

}  // namespace

int main(int argc, char** argv) {
    if (argc != 2) {
        std::fprintf(stderr, "usage: spk_vulkan_local_adjust <resources>\n");
        return 2;
    }
    std::string error;
    std::unique_ptr<Gpu> gpu(Gpu::create_vulkan(std::string(argv[1]) + "/vulkan", error));
    if (!gpu) {
        std::fprintf(stderr, "Vulkan device: %s\n", error.c_str());
        return 1;
    }
    std::printf("Vulkan device: %s\n", gpu->device_name().c_str());

    const Image input = make_image(64, 32);
    const size_t pixels = size_t(input.width) * input.height;

    // --- regression anchor: shape 0 (linear) and shape 1 (now also linear) --
    double linear[9] = {1.25, 30.0, 0.40, 0.30, 0.50, 0.40, 0.0};
    std::vector<float> shape0, shape1;
    if (!dispatch(gpu.get(), input, linear, shape0, error)) {
        std::fprintf(stderr, "local_adjust shape0: %s\n", error.c_str());
        return 1;
    }
    linear[6] = 1.0;
    if (!dispatch(gpu.get(), input, linear, shape1, error)) {
        std::fprintf(stderr, "local_adjust shape1: %s\n", error.c_str());
        return 1;
    }
    const std::string hash0 = sha256_hex(shape0);
    const std::string hash1 = sha256_hex(shape1);
    std::printf("linear shape0 sha256 %s\n", hash0.c_str());
    std::printf("linear shape1 sha256 %s\n", hash1.c_str());
    if (hash0 != "79850c7896b4af177f2d5099b4d3d63e4819942a4c10cb3c5cea1cac080c6dfa") {
        std::fprintf(stderr, "shape0 linear output moved: %s\n", hash0.c_str());
        return 1;
    }
    if (hash1 != hash0) {
        std::fprintf(stderr, "shape1 is not the linear mask: %s vs %s\n",
                     hash1.c_str(), hash0.c_str());
        return 1;
    }

    // The linear branch itself must still match its float64 transcription.
    for (size_t i = 0; i < pixels; ++i) {
        const double fx = (double(i % input.width) + 0.5) / input.width;
        const double fy = (double(i / input.width) + 0.5) / input.height;
        const double w = linear_weight(fx, fy, linear);
        const double expected = double(input.rgb[3 * i]) * std::exp2(linear[0] * w);
        if (std::fabs(double(shape1[3 * i]) - expected) > 2e-6) {
            std::fprintf(stderr, "linear mismatch at pixel %zu: got %.9g expected %.9g\n",
                         i, double(shape1[3 * i]), expected);
            return 1;
        }
    }

    // --- radial: full weight at the centre, zero outside the radius ----------
    double radial[9];
    make_radial_params(radial, 1.25);
    std::vector<float> radial_out;
    if (!dispatch(gpu.get(), input, radial, radial_out, error)) {
        std::fprintf(stderr, "local_adjust shape2: %s\n", error.c_str());
        return 1;
    }
    const size_t centre = pixel_near(input.width, input.height, 0.5, 0.5);
    const double centre_gain = double(radial_out[3 * centre]) / double(input.rgb[3 * centre]);
    if (std::fabs(centre_gain - std::exp2(radial[0])) > 2e-5) {
        std::fprintf(stderr, "radial centre gain %.9g, expected %.9g\n",
                     centre_gain, std::exp2(radial[0]));
        return 1;
    }

    // Corners are farther than the radius from the centre: the gain is exactly
    // one, so multiplying by it leaves every byte of those pixels untouched.
    for (uint32_t y = 0; y < input.height; ++y) {
        for (uint32_t x = 0; x < input.width; ++x) {
            const size_t i = size_t(y) * input.width + x;
            const double fx = (double(x) + 0.5) / input.width;
            const double fy = (double(y) + 0.5) / input.height;
            if (radial_weight(fx, fy, radial, input.width, input.height) != 0.0) continue;
            if (std::memcmp(&radial_out[3 * i], &input.rgb[3 * i], 3 * sizeof(float)) != 0) {
                std::fprintf(stderr, "radial wrote outside the mask at pixel %zu\n", i);
                return 1;
            }
        }
    }

    // Feather band must be monotone: gain falls as the radius grows.
    double previous = std::exp2(radial[0]);
    bool saw_partial = false;
    for (uint32_t x = uint32_t(0.5 * input.width); x < input.width; ++x) {
        const double fx = (double(x) + 0.5) / input.width;
        const double fy = (0.5 * input.height + 0.5) / input.height;
        const size_t i = size_t(0.5 * input.height) * input.width + x;
        const double w = radial_weight(fx, fy, radial, input.width, input.height);
        if (w > 0.0 && w < 1.0) saw_partial = true;
        const double gain = double(radial_out[3 * i]) / double(input.rgb[3 * i]);
        if (gain > previous + 2e-6) {
            std::fprintf(stderr, "radial feather is not monotone at x=%u: %.9g > %.9g\n",
                         x, gain, previous);
            return 1;
        }
        const double expected = std::exp2(radial[0] * w);
        if (std::fabs(gain - expected) > 2e-5) {
            std::fprintf(stderr, "radial mismatch at x=%u: got %.9g expected %.9g\n",
                         x, gain, expected);
            return 1;
        }
        previous = gain;
    }
    if (!saw_partial) {
        std::fprintf(stderr, "radial feather band produced no partial weights\n");
        return 1;
    }

    // --- neutral radial: ev = 0 is byte-identical to the input --------------
    make_radial_params(radial, 0.0);
    std::vector<float> neutral;
    if (!dispatch(gpu.get(), input, radial, neutral, error) || !bitwise_equal(neutral, input.rgb)) {
        std::fprintf(stderr, "radial ev=0 is not the identity: %s\n", error.c_str());
        return 1;
    }

    // --- unknown shapes are the identity -------------------------------------
    for (double invalid_shape : {3.0, -1.0}) {
        double unknown[9];
        make_radial_params(unknown, 1.25);
        unknown[6] = invalid_shape;
        std::vector<float> unknown_out;
        if (!dispatch(gpu.get(), input, unknown, unknown_out, error) ||
            !bitwise_equal(unknown_out, input.rgb)) {
            std::fprintf(stderr, "shape=%.0f is not the identity: %s\n",
                         invalid_shape, error.c_str());
            return 1;
        }
    }

    std::printf("local_adjust: %zu pixels, linear sha256 %s, radial centre gain %.9g, "
                "feather monotone, ev=0 and shapes 3/-1 byte-identical\n",
                pixels, hash0.c_str(), centre_gain);
    return 0;
}
