// v0.47.4：sRGB EOTF 查表（8bit 256 项 / 16bit 65536 项）+ 按行分带并行。
//
// 为什么需要：真机日志 `[0.0] convert: RGBA8 -> linear f32 in 1651.3 ms`
// （16.1 MP = 4640×3472，8bit）。旧实现每个像素 3 次 `std::pow`，一张图
// 48 M 次 pow，1.6 秒全部花在这里。输入是 8bit，只有 256 个可能值，pow 的
// 结果只有 256 种——没有理由逐像素算。
//
// 为什么是**查表**而不是近似（多项式 / 快速 pow）：`项目约定` §2 要求逐位
// 等价，表里存的就是**原公式**算出来的 float，所以 `memcmp` 一定为 0。
// 用近似会改掉 LSB，进而改掉所有下游影调断言。
//
// 为什么不用 OpenMP：NDK 里没有 libomp（见 CMakeLists 的 LibRaw 注释），
// `std::thread` 是唯一不新增构建依赖的并行手段。
//
// 生产代码与宿主单测共用这一份实现（`engine-ohos/tests/linear_lut/` 直接
// include 它），否则"逐位等价"就变成自我循环论证。
#ifndef LATENT_SRGB_LUT_H_
#define LATENT_SRGB_LUT_H_

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <thread>
#include <vector>

namespace latent_srgb {

// 旧公式原文（IEC 61966-2-1，编码值 → 线性光）。这是唯一真相：
// 表的每一项都由它算出来，`srgb_eotf_ref` 也保留给 16bit 越界兜底。
inline float srgb_eotf_ref(float v) {
    if (!(v > 0.0f)) return 0.0f;  // 顺手吃掉 NaN 与负零
    if (v <= 0.04045f) return v / 12.92f;
    return std::pow((v + 0.055f) / 1.055f, 2.4f);
}

inline float code_to_unit(uint32_t code, uint32_t bits) {
    return static_cast<float>(code) / static_cast<float>(bits >= 16 ? 65535u : 255u);
}

// 256 项表（1 KB）：首次调用时建一次，之后只读。函数内 static 的初始化是
// 线程安全的（C++11 magic statics），不需要 once_flag。
inline const float* table8() {
    static const std::vector<float> t = [] {
        std::vector<float> v(256);
        for (uint32_t c = 0; c < 256; ++c) v[c] = srgb_eotf_ref(code_to_unit(c, 8));
        return v;
    }();
    return t.data();
}

// 65536 项表（256 KB）：16bit sRGB 输入（TIFF 16bit 未写 tag 301 的路径）。
// 直接建满表而不是"4096 项 + 插值"：插值会破坏逐位等价，而 256 KB 静态
// 内存在这台设备上完全不值得省。
inline const float* table16() {
    static const std::vector<float> t = [] {
        std::vector<float> v(65536);
        for (uint32_t c = 0; c < 65536; ++c) v[c] = srgb_eotf_ref(code_to_unit(c, 16));
        return v;
    }();
    return t.data();
}

// 码值 → 线性光，走表。与 `srgb_eotf_ref(code_to_unit(code, bits))` 逐位相同。
inline float srgb_eotf_code(uint32_t code, uint32_t bits) {
    if (bits >= 16) return table16()[code & 0xFFFFu];
    if (code <= 255u) return table8()[code];
    // 8bit 容器里出现 >255 的码值说明上游坏了；不改变语义，退回原公式。
    return srgb_eotf_ref(static_cast<float>(code) / 255.0f);
}

// 线程数上限 4：再多的收益被内存带宽吃掉，而且大小核混跑会让分带抖动。
inline int thread_count(uint32_t height) {
    unsigned hw = std::thread::hardware_concurrency();
    if (hw == 0) hw = 1;
    int n = static_cast<int>(hw > 4u ? 4u : hw);
    if (n > static_cast<int>(height)) n = static_cast<int>(height);
    return n < 1 ? 1 : n;
}

// 处理 [y0, y1) 行。各线程写的是不相交的行区间，所以结果与线程数无关，
// 也就与单线程版本逐位相同。
inline void rgba8_to_linear_rows(const unsigned char* src, float* dst, uint32_t width,
                                 uint32_t y0, uint32_t y1) {
    const float* lut = table8();
    for (uint32_t y = y0; y < y1; ++y) {
        const unsigned char* s = src + static_cast<size_t>(y) * width * 4;
        float* d = dst + static_cast<size_t>(y) * width * 3;
        for (uint32_t x = 0; x < width; ++x) {
            const size_t i = static_cast<size_t>(x) * 4;
            d[0] = lut[s[i]];
            d[1] = lut[s[i + 1]];
            d[2] = lut[s[i + 2]];
            d += 3;
        }
    }
}

// RGBA8（sRGB）→ 紧凑 linear float32 RGB，写入调用方给的缓冲。返回实际使用的线程数。
// v0.49.2（P-A）：把「分配/清零」留给调用方（持久缓冲只增不减），这里只做纯转换。
// 契约与 `rgba8_to_linear` 相同：写满 `width*height*3` 个 float，不读旧内容，
// 因此对同一输入与线程数逐位相同。
inline int rgba8_to_linear_into(const void* raw, uint32_t width, uint32_t height,
                                float* dst, int threads = 0) {
    if (width == 0 || height == 0) return 1;
    const unsigned char* src = static_cast<const unsigned char*>(raw);
    const int nt = threads > 0 ? std::min(threads, static_cast<int>(height))
                               : thread_count(height);
    // 小图开线程是负收益（线程创建 ~100 µs 比拷贝还贵）。
    if (nt <= 1 || height < 64) {
        rgba8_to_linear_rows(src, dst, width, 0, height);
        return 1;
    }
    const uint32_t band = (height + static_cast<uint32_t>(nt) - 1) / static_cast<uint32_t>(nt);
    std::vector<std::thread> pool;
    pool.reserve(static_cast<size_t>(nt) - 1);
    for (int i = 0; i < nt - 1; ++i) {
        const uint32_t y0 = static_cast<uint32_t>(i) * band;
        const uint32_t y1 = std::min(height, y0 + band);
        if (y0 >= y1) break;
        pool.emplace_back(rgba8_to_linear_rows, src, dst, width, y0, y1);
    }
    // 最后一带留在调用线程里做，省一次线程往返。
    const uint32_t last0 = static_cast<uint32_t>(nt - 1) * band;
    if (last0 < height) rgba8_to_linear_rows(src, dst, width, last0, height);
    for (std::thread& t : pool) t.join();
    return nt;
}

// RGBA8（sRGB）→ 紧凑 linear float32 RGB。返回实际使用的线程数（埋点用）。
// `threads` 只给单测用；0 = 自动（min(hardware_concurrency, 4)）。
inline int rgba8_to_linear(const void* raw, uint32_t width, uint32_t height,
                           std::vector<float>& linear, int threads = 0) {
    linear.resize(static_cast<size_t>(width) * height * 3);
    return rgba8_to_linear_into(raw, width, height, linear.data(), threads);
}

}  // namespace latent_srgb

#endif  // LATENT_SRGB_LUT_H_
