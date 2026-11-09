// 做什么：v0.47.4 线性化提速的宿主侧断言——
//         ① 256 个 8bit 码值：查表 vs 旧公式（逐像素 std::pow）**逐位相同**；
//         ② 65536 个 16bit 码值：查表 vs 旧公式**逐位相同**；
//         ③ 4640×3472 随机图（真机 16.1 MP 尺寸）：新旧输出 memcmp 为 0、sha256 相同，
//            且 threads=1/2/4 输出完全一致；
//         ④ 计时：旧实现 vs 新实现各 3 次取中位数，要求新 ≤ 旧/5。
//         ⑤ v0.49.2（P-A）持久缓冲：预分配「更大」的脏缓冲直接 `_into`，输出与
//            resize 路径逐位相同；复用同一缓冲（填脏）再跑一次仍相同；尾部
//            容量未被越界写；非 16 字节对齐的 dst 也一致。
// 为什么：真机 `[0.0] convert: RGBA8 -> linear f32 in 1651.3 ms` 是 48 M 次 pow。
//         提速若改了任何一个 LSB，下游所有影调断言全部失效——所以必须逐位证明，
//         不能只靠"肉眼没差"。
// 契约：`legacy_*` 是 v0.47.3 生产代码的**照抄**，不是"等价实现"。
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

#include "srgb_lut.h"

namespace {

int g_pass = 0;
int g_fail = 0;

void ok(const std::string& name, bool cond, const std::string& detail = "") {
    if (cond) {
        ++g_pass;
        std::printf("  ok   %s\n", name.c_str());
    } else {
        ++g_fail;
        std::printf("  FAIL %s%s%s\n", name.c_str(), detail.empty() ? "" : "  ", detail.c_str());
    }
}

// v0.47.3 `napi_init.cpp:427-438` / `:321-331` 的循环，一字不差。
void legacy_rgba8_to_linear(const unsigned char* src, uint32_t width, uint32_t height,
                            std::vector<float>& linear) {
    linear.resize(size_t(width) * height * 3);
    for (size_t i = 0, n = size_t(width) * height; i < n; ++i) {
        for (int c = 0; c < 3; ++c) {
            const float v = float(src[i * 4 + size_t(c)]) / 255.0f;
            linear[i * 3 + size_t(c)] =
                v <= 0.04045f ? v / 12.92f : std::pow((v + 0.055f) / 1.055f, 2.4f);
        }
    }
}

// v0.47.3 `linear_input.h:143`（16bit sRGB 分支）的逐像素公式。
float legacy_srgb_code16(uint32_t code) {
    const float v = static_cast<float>(code) / 65535.0f;
    if (!(v > 0.0f)) return 0.0f;
    if (v <= 0.04045f) return v / 12.92f;
    return std::pow((v + 0.055f) / 1.055f, 2.4f);
}

// ---- SHA-256（自包含，避免依赖 coreutils 的 sha256sum） --------------------
struct Sha256 {
    uint32_t h[8] = {0x6a09e667u, 0xbb67ae85u, 0x3c6ef372u, 0xa54ff53au,
                     0x510e527fu, 0x9b05688cu, 0x1f83d9abu, 0x5be0cd19u};
    uint64_t len = 0;
    unsigned char buf[64] = {0};
    size_t used = 0;

    static uint32_t rotr(uint32_t x, int n) { return (x >> n) | (x << (32 - n)); }

    void block(const unsigned char* p) {
        static const uint32_t k[64] = {
            0x428a2f98u, 0x71374491u, 0xb5c0fbcfu, 0xe9b5dba5u, 0x3956c25bu, 0x59f111f1u,
            0x923f82a4u, 0xab1c5ed5u, 0xd807aa98u, 0x12835b01u, 0x243185beu, 0x550c7dc3u,
            0x72be5d74u, 0x80deb1feu, 0x9bdc06a7u, 0xc19bf174u, 0xe49b69c1u, 0xefbe4786u,
            0x0fc19dc6u, 0x240ca1ccu, 0x2de92c6fu, 0x4a7484aau, 0x5cb0a9dcu, 0x76f988dau,
            0x983e5152u, 0xa831c66du, 0xb00327c8u, 0xbf597fc7u, 0xc6e00bf3u, 0xd5a79147u,
            0x06ca6351u, 0x14292967u, 0x27b70a85u, 0x2e1b2138u, 0x4d2c6dfcu, 0x53380d13u,
            0x650a7354u, 0x766a0abbu, 0x81c2c92eu, 0x92722c85u, 0xa2bfe8a1u, 0xa81a664bu,
            0xc24b8b70u, 0xc76c51a3u, 0xd192e819u, 0xd6990624u, 0xf40e3585u, 0x106aa070u,
            0x19a4c116u, 0x1e376c08u, 0x2748774cu, 0x34b0bcb5u, 0x391c0cb3u, 0x4ed8aa4au,
            0x5b9cca4fu, 0x682e6ff3u, 0x748f82eeu, 0x78a5636fu, 0x84c87814u, 0x8cc70208u,
            0x90befffau, 0xa4506cebu, 0xbef9a3f7u, 0xc67178f2u};
        uint32_t w[64];
        for (int i = 0; i < 16; ++i) {
            w[i] = (uint32_t(p[i * 4]) << 24) | (uint32_t(p[i * 4 + 1]) << 16) |
                   (uint32_t(p[i * 4 + 2]) << 8) | uint32_t(p[i * 4 + 3]);
        }
        for (int i = 16; i < 64; ++i) {
            const uint32_t s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3);
            const uint32_t s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10);
            w[i] = w[i - 16] + s0 + w[i - 7] + s1;
        }
        uint32_t a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], hh = h[7];
        for (int i = 0; i < 64; ++i) {
            const uint32_t s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
            const uint32_t ch = (e & f) ^ (~e & g);
            const uint32_t t1 = hh + s1 + ch + k[i] + w[i];
            const uint32_t s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
            const uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
            const uint32_t t2 = s0 + maj;
            hh = g; g = f; f = e; e = d + t1; d = c; c = b; b = a; a = t1 + t2;
        }
        h[0] += a; h[1] += b; h[2] += c; h[3] += d;
        h[4] += e; h[5] += f; h[6] += g; h[7] += hh;
    }

    void update(const void* data, size_t n) {
        const unsigned char* p = static_cast<const unsigned char*>(data);
        len += n;
        while (n > 0) {
            const size_t take = std::min(n, size_t(64) - used);
            std::memcpy(buf + used, p, take);
            used += take;
            p += take;
            n -= take;
            if (used == 64) {
                block(buf);
                used = 0;
            }
        }
    }

    std::string hex() {
        const uint64_t bits = len * 8;
        unsigned char pad = 0x80;
        update(&pad, 1);
        const unsigned char zero = 0;
        while (used != 56) update(&zero, 1);
        unsigned char be[8];
        for (int i = 0; i < 8; ++i) be[i] = static_cast<unsigned char>(bits >> (56 - 8 * i));
        // 直接把长度写进最后一个块，不走 update（否则 len 又被改）。
        std::memcpy(buf + 56, be, 8);
        block(buf);
        char out[65];
        for (int i = 0; i < 8; ++i) std::snprintf(out + i * 8, 9, "%08x", h[i]);
        out[64] = '\0';
        return std::string(out);
    }
};

std::string sha256_float_vec(const std::vector<float>& v) {
    Sha256 s;
    s.update(v.data(), v.size() * sizeof(float));
    return s.hex();
}

double now_ms() {
    using clock = std::chrono::steady_clock;
    return std::chrono::duration<double, std::milli>(clock::now().time_since_epoch()).count();
}

}  // namespace

int main() {
    std::printf("== linear_lut（v0.47.4 线性化提速）==\n");

    // ① 256 个码值逐位相同
    {
        std::printf("[1] 256 个 8bit 码值\n");
        const float* lut = latent_srgb::table8();
        std::vector<float> legacy(256);
        for (uint32_t c = 0; c < 256; ++c) {
            const float v = float(c) / 255.0f;
            legacy[c] = v <= 0.04045f ? v / 12.92f : std::pow((v + 0.055f) / 1.055f, 2.4f);
        }
        ok("256 values bit-exact", std::memcmp(lut, legacy.data(), 256 * sizeof(float)) == 0);
    }

    // ② 65536 个 16bit 码值逐位相同（16bit TIFF sRGB 路径）
    {
        std::printf("[2] 65536 个 16bit 码值\n");
        bool same = true;
        uint32_t first_bad = 0;
        for (uint32_t c = 0; c < 65536; ++c) {
            const float a = latent_srgb::srgb_eotf_code(c, 16);
            const float b = legacy_srgb_code16(c);
            if (std::memcmp(&a, &b, sizeof(float)) != 0) {
                if (same) first_bad = c;
                same = false;
            }
        }
        ok("65536 values bit-exact", same,
           same ? "" : "first bad code=" + std::to_string(first_bad));
    }

    // ③ 4640×3472 随机图：新旧输出 memcmp / sha256 相同
    const uint32_t W = 4640, H = 3472;
    std::vector<unsigned char> rgba(size_t(W) * H * 4);
    {
        uint64_t s = 0x9E3779B97F4A7C15ull;
        for (size_t i = 0; i < rgba.size(); ++i) {
            s ^= s << 13; s ^= s >> 7; s ^= s << 17;
            rgba[i] = static_cast<unsigned char>(s >> 24);
        }
    }

    std::printf("[3] %ux%u 随机图（%.1f M 像素）\n", W, H, double(W) * H / 1e6);
    std::vector<float> old_out;
    std::vector<float> new_out;
    std::string sha_old;
    std::string sha_new;
    {
        const double t0 = now_ms();
        legacy_rgba8_to_linear(rgba.data(), W, H, old_out);
        const double ms = now_ms() - t0;
        sha_old = sha256_float_vec(old_out);
        std::printf("      legacy  %8.1f ms  sha256=%s\n", ms, sha_old.c_str());
    }
    {
        const double t0 = now_ms();
        latent_srgb::rgba8_to_linear(rgba.data(), W, H, new_out);
        const double ms = now_ms() - t0;
        sha_new = sha256_float_vec(new_out);
        std::printf("      new     %8.1f ms  sha256=%s\n", ms, sha_new.c_str());
    }
    ok("memcmp equal", std::memcmp(old_out.data(), new_out.data(),
                                  old_out.size() * sizeof(float)) == 0);
    ok("sha256 equal (" + sha_new + ")", sha_old == sha_new, "old=" + sha_old);

    for (int nt : {1, 2, 4}) {
        std::vector<float> out;
        latent_srgb::rgba8_to_linear(rgba.data(), W, H, out, nt);
        ok("threads=" + std::to_string(nt) + " bit-exact",
           std::memcmp(out.data(), old_out.data(), out.size() * sizeof(float)) == 0);
    }

    // ④ 计时：各 3 次取中位数
    auto median3 = [](std::vector<double> v) {
        std::sort(v.begin(), v.end());
        return v[1];
    };
    std::vector<double> t_old, t_new;
    for (int i = 0; i < 3; ++i) {
        std::vector<float> out;
        double t0 = now_ms();
        legacy_rgba8_to_linear(rgba.data(), W, H, out);
        t_old.push_back(now_ms() - t0);
        t0 = now_ms();
        latent_srgb::rgba8_to_linear(rgba.data(), W, H, out);
        t_new.push_back(now_ms() - t0);
    }
    const double m_old = median3(t_old);
    const double m_new = median3(t_new);
    std::printf("[4] 计时（3 次中位数，%ux%u）\n", W, H);
    std::printf("      old %.1f ms  new %.1f ms  speedup %.2fx  threads=%d\n", m_old, m_new,
                m_old / m_new, latent_srgb::thread_count(H));
    ok("speedup >= 5x", m_old / m_new >= 5.0,
       "got " + std::to_string(m_old / m_new));
    ok("new <= 250 ms", m_new <= 250.0, std::to_string(m_new) + " ms");

    // ⑤ 持久缓冲（v0.49.2 / P-A）：只增不减的复用缓冲必须与 resize 路径逐位等价
    {
        std::printf("[5] 持久缓冲复用（P-A）\n");
        const size_t need = size_t(W) * H * 3;
        // 模拟 `g_linear_buf`：容量大于需求，且尾部是对哨兵值（证明只写 need 个）。
        std::vector<float> buf(need + 4096, 123.25f);
        std::fill(buf.begin(), buf.begin() + static_cast<std::ptrdiff_t>(need), -999.0f);
        latent_srgb::rgba8_to_linear_into(rgba.data(), W, H, buf.data());
        Sha256 s1;
        s1.update(buf.data(), need * sizeof(float));
        const std::string sha_buf = s1.hex();
        ok("persistent buffer bit-exact",
           std::memcmp(buf.data(), old_out.data(), need * sizeof(float)) == 0);
        ok("persistent sha256 ==" + sha_buf + "", sha_buf == sha_old);
        bool tail_ok = true;
        for (size_t i = need; i < buf.size(); ++i) {
            if (buf[i] != 123.25f) { tail_ok = false; break; }
        }
        ok("no write past capacity", tail_ok);

        // 复用：整段填脏再跑一遍（真实路径不清零，全靠写满 need 个 float）。
        std::fill(buf.begin(), buf.begin() + static_cast<std::ptrdiff_t>(need), -1.0f);
        latent_srgb::rgba8_to_linear_into(rgba.data(), W, H, buf.data());
        Sha256 s2;
        s2.update(buf.data(), need * sizeof(float));
        const std::string sha_reuse = s2.hex();   // hex() 会改内部状态：只能调一次
        ok("reused buffer bit-exact",
           std::memcmp(buf.data(), old_out.data(), need * sizeof(float)) == 0);
        ok("reused sha256 =" + sha_reuse, sha_reuse == sha_old);

        // 非 16 字节对齐的 dst（vector 保证 4 字节，+1 float 即 4 字节偏移）。
        std::vector<float> shifted(need + 4, 7.5f);
        latent_srgb::rgba8_to_linear_into(rgba.data(), W, H, shifted.data() + 1);
        ok("unaligned dst bit-exact",
           std::memcmp(shifted.data() + 1, old_out.data(), need * sizeof(float)) == 0);
        ok("unaligned dst leaves head guard", shifted[0] == 7.5f);
    }

    std::printf("\n结果：%d passed, %d failed\n", g_pass, g_fail);
    if (g_fail == 0) {
        std::printf("SUMMARY: 256 values bit-exact / %ux%u sha256 equal (%s) / old %.1f ms "
                    "new %.1f ms speedup %.2fx\n",
                    W, H, sha_new.c_str(), m_old, m_new, m_old / m_new);
    }
    return g_fail == 0 ? 0 : 1;
}
