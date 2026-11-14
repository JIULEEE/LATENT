// FR-20 / M6：16bit 样本 → 引擎输入（0..1 线性 float RGB），以及「没被 8bit 化」的自证工具。
//
// 为什么单独一个头文件：归一化（/65535）与保真度度量必须被**生产代码和单测共用同一份实现**。
// 报告里贴的「缓冲位深 16、未截断」如果来自测试里另抄的一段循环，就没有证明力。
#ifndef LATENT_LINEAR_INPUT_H_
#define LATENT_LINEAR_INPUT_H_

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <vector>

#include "srgb_lut.h"
#include "tiff16_reader.h"

namespace latent_linear {

struct Fidelity {
    // 缓冲里**码值**的满量程位深（8 或 16）。TIFF 的 16bit/8bit 容器直接对应；RAW 永远是
    // 16（LibRaw 按 white_level 归一化到 65535），传感器本身可能是 12/14，见 source_bits。
    uint32_t bit_depth = 0;
    // 传感器/文件的真实位数（RAW 才有意义：12 或 14）。0 = 与 bit_depth 相同。
    uint32_t source_bits = 0;
    uint32_t distinct_levels = 0;  // 输入里出现过的不同编码值个数（0..65535）
    uint32_t min_code = 0;
    uint32_t max_code = 0;
    // 8bit→16bit 的展开只有一个形状：code = v*257。全部命中就说明上游已经 8bit 化过，
    // 这时「位深 16」是假的（Image Kit 或某段 /255 之后又乘回来的典型痕迹）。
    bool all_codes_are_8bit_multiples = false;
};

// 编码值 → 0..1。除数就是 (1<<bits)-1：8bit 是 255，16bit 是 65535。
// 用 65535 而不是 65536：TIFF 的 16bit 满量程就是 65535，除 65536 会让 65535 停在
// 0.99998，白点永远不到 1，后面所有「白场/黑场」判断都会差一点点。
inline float code_to_unit(uint32_t code, uint32_t bits) {
    const uint32_t max = bits >= 16 ? 65535u : 255u;
    return static_cast<float>(code) / static_cast<float>(max);
}

// ---- FR-103：输入到底是「显示参考（sRGB 编码）」还是「线性光」 -------------------
//
// 8bit TIFF 里装的是**显示参考**的 sRGB 码值（截图、相机直出、导出图都是），直接当线性
// 进引擎会让中间调凭空亮 2~3 倍（sRGB 编码 0.5 ≈ 线性 0.214）。16bit TIFF 只有**明写**了
// tag 301 (TransferFunction)=1（identity）的才算线性；没写就按显示参考解。
enum class Transfer { kLinear = 0, kSrgb = 1 };

// sRGB EOTF（IEC 61966-2-1，编码值 → 线性光）：分段点 0.04045，斜率 12.92，幂 2.4。
// 用精确公式而不是 gamma 2.2：两者在暗部差 ~5%，恰好是胶片阴影最难对的地方。
// ★ v0.47.4 起 `to_linear_rgb` 走 `latent_srgb::srgb_eotf_code` 查表（256/65536 项，
//   表项就是本函数算出来的 float，逐位等价）；这里保留公式作为唯一真相与兜底。
inline float srgb_eotf(float c) {
    if (!(c > 0.0f)) return 0.0f;  // 顺手吃掉 NaN 与负零
    if (c <= 0.04045f) return c / 12.92f;
    return std::pow((c + 0.055f) / 1.055f, 2.4f);
}

// 语义判定（纯函数，napi 与宿主单测共用同一份）：
//   · 16bit + tag 301 存在且值 = 1  → 线性
//   · 其余（8bit / 没写 301 / 301 值非 1）→ 显示参考 sRGB
// 有 ICC 但我们不解 ICC：此时「按 sRGB 解」比「宣称线性」错得更近——多套一条 EOTF 只是
// 色域差不多，而把显示值当线性会让整张图的黑场全错。
inline Transfer transfer_of(uint32_t bits, bool has_transfer_function,
                            uint32_t transfer_value) {
    if (bits >= 16 && has_transfer_function && transfer_value == 1) return Transfer::kLinear;
    return Transfer::kSrgb;
}

inline const char* transfer_name(Transfer t) {
    return t == Transfer::kLinear ? "linear" : "srgb";
}

// 一句话依据，直接写进日志/报告，省得事后靠猜。
inline const char* transfer_reason(uint32_t bits, bool has_transfer_function,
                                  uint32_t transfer_value, bool has_icc) {
    if (bits < 16) return "8bit container: display-referred sRGB";
    if (!has_transfer_function)
        return has_icc ? "16bit without tag 301: sRGB (ICC present but not applied)"
                       : "16bit without tag 301/34675: sRGB by default";
    if (transfer_value == 1) return "16bit + tag 301=1 (identity): linear";
    return "16bit with tag 301 != 1: display-referred sRGB";
}


// 0..1 → 编码值（四舍五入）。报告里的「读回内部缓冲」用的就是它：
// 缓冲里仍是 float，反算出的 code 必须等于输入 code，才能证明中间没有 /255 截断。
inline uint32_t unit_to_code(float v, uint32_t bits) {
    const uint32_t max = bits >= 16 ? 65535u : 255u;
    float c = v * static_cast<float>(max);
    if (!(c > 0.0f)) return 0;  // 顺手吃掉 NaN 与负零
    if (c > static_cast<float>(max)) c = static_cast<float>(max);
    return static_cast<uint32_t>(c + 0.5f);
}

// 「这份 float 缓冲到底保住了多少位」——由**实际跑一遍往返**得出，不写死常量。
// 8bit 源数据也走 16bit 说法会夸大精度，所以按源位深校验：源是 16bit 就验 65536 个
// 码值全能无歧义往返，源是 8bit 就只验 256 个（并如实报 8）。返回 0 表示连源位深
// 都保不住（说明有人在这条路上做了 >>8 之类的截断），调用方应当报警而不是掩盖。
inline uint32_t representable_bits(uint32_t source_bits) {
    const uint32_t bits = source_bits >= 16 ? 16u : 8u;
    const uint32_t max = bits >= 16 ? 65535u : 255u;
    for (uint32_t c = 0; c <= max; ++c) {
        if (unit_to_code(code_to_unit(c, bits), bits) != c) return 0;
    }
    return bits;
}

// 只依赖「一块 uint16 码值 + 码值域位深」，所以 RAW 的 mem_image 缓冲能直接丢进来，
// 不必先拷成 latent_tiff16::Image（45MP×3×2B 的临时拷贝在真机上就是一次 OOM 风险）。
inline Fidelity measure(const uint16_t* rgb, size_t count, uint32_t code_bits) {
    Fidelity f;
    f.bit_depth = code_bits;
    const uint32_t max_code = f.bit_depth >= 16 ? 65535u : 255u;
    std::vector<uint8_t> seen(size_t(max_code) + 1, 0);
    uint32_t levels = 0;
    f.min_code = max_code;
    bool all_8bit_multiples = true;
    for (size_t i = 0; i < count; ++i) {
        const uint16_t v = rgb[i];
        if (seen[v] == 0) {
            seen[v] = 1;
            ++levels;
        }
        if (v < f.min_code) f.min_code = v;
        if (v > f.max_code) f.max_code = v;
        if (f.bit_depth >= 16 && (v % 257u) != 0) all_8bit_multiples = false;
    }
    f.distinct_levels = levels;
    f.all_codes_are_8bit_multiples = f.bit_depth >= 16 && all_8bit_multiples;
    return f;
}

inline Fidelity measure(const latent_tiff16::Image& img) {
    Fidelity f = measure(img.rgb.data(), img.rgb.size(), img.info.bits_per_sample);
    f.source_bits = img.info.bits_per_sample;
    return f;
}

// 交错 RGB float（0..1）。`Transfer::kLinear` 时**这是唯一一处把 16bit 变成 0..1 的地方**，
// 除数 65535，没有中间 8bit 缓冲、没有 >>8、没有 round；`Transfer::kSrgb` 时先在归一化的
// 0..1 码值上套 sRGB EOTF（FR-103）。
inline std::vector<float> to_linear_rgb(const uint16_t* rgb, size_t count, uint32_t bits,
                                       Transfer transfer) {
    std::vector<float> out(count);
    if (transfer == Transfer::kLinear) {
        for (size_t i = 0; i < count; ++i) out[i] = code_to_unit(rgb[i], bits);
    } else {
        // v0.47.4：查表代替逐像素 pow（16bit 65536 项 / 8bit 256 项，逐位等价）。
        for (size_t i = 0; i < count; ++i) out[i] = latent_srgb::srgb_eotf_code(rgb[i], bits);
    }
    return out;
}

inline std::vector<float> to_linear_rgb(const uint16_t* rgb, size_t count, uint32_t bits) {
    return to_linear_rgb(rgb, count, bits, Transfer::kLinear);
}

inline std::vector<float> to_linear_rgb(const latent_tiff16::Image& img) {
    return to_linear_rgb(img.rgb.data(), img.rgb.size(), img.info.bits_per_sample,
                         Transfer::kLinear);
}

// FR-103：按文件自己声明的语义解（napi 的 TIFF 分支走这条）。
inline std::vector<float> to_linear_rgb(const latent_tiff16::Image& img, Transfer transfer) {
    return to_linear_rgb(img.rgb.data(), img.rgb.size(), img.info.bits_per_sample, transfer);
}

// 整数倍 box 缩小（在 float 缓冲上做，平均的是**光**，不是 gamma 后的显示值）。
// 只在超出像素预算时才调用；factor 必须是 >=2 的整数，避免引入分数相位导致预览与
// 缓冲的几何对不上（UI 的选框是按缓冲尺寸算的）。
inline void box_downscale(std::vector<float>* rgb, uint32_t* w, uint32_t* h, uint32_t factor) {
    if (factor < 2 || *w < factor || *h < factor) return;
    const uint32_t nw = *w / factor;
    const uint32_t nh = *h / factor;
    std::vector<float> dst(size_t(nw) * nh * 3, 0.0f);
    const float inv = 1.0f / static_cast<float>(factor * factor);
    for (uint32_t y = 0; y < nh; ++y) {
        for (uint32_t x = 0; x < nw; ++x) {
            float acc[3] = {0.0f, 0.0f, 0.0f};
            for (uint32_t dy = 0; dy < factor; ++dy) {
                const float* row = rgb->data() + (size_t(y * factor + dy) * (*w) + size_t(x * factor)) * 3;
                for (uint32_t dx = 0; dx < factor; ++dx)
                    for (int c = 0; c < 3; ++c) acc[c] += row[size_t(dx) * 3 + size_t(c)];
            }
            float* p = dst.data() + (size_t(y) * nw + x) * 3;
            for (int c = 0; c < 3; ++c) p[c] = acc[c] * inv;
        }
    }
    *rgb = std::move(dst);
    *w = nw;
    *h = nh;
}

// 片门取景（v0.55.0 borderfix）：从 3 通道 float 缓冲里按行拷出一块像素矩形。
// 为什么在这里裁：引擎的片门形状闸量的是**会话输入图**的形状（overscan.cpp:2251/535），
// 几何裁切改变不了它；16bit 源又不能退回 ArkTS 的 8bit 缓冲去裁。逐行 memcpy，float 原样，
// 位深不变。矩形越界 / 为空时返回 false 且不动 dst。
inline bool crop_rect(const std::vector<float>& rgb, uint32_t w, uint32_t h, uint32_t x, uint32_t y,
                      uint32_t cw, uint32_t ch, std::vector<float>* dst) {
    if (cw == 0 || ch == 0 || x >= w || y >= h || cw > w - x || ch > h - y) return false;
    if (rgb.size() < size_t(w) * h * 3) return false;
    dst->resize(size_t(cw) * ch * 3);
    for (uint32_t row = 0; row < ch; ++row) {
        const float* from = rgb.data() + (size_t(y + row) * w + x) * 3;
        std::copy(from, from + size_t(cw) * 3, dst->data() + size_t(row) * cw * 3);
    }
    return true;
}

}  // namespace latent_linear

#endif  // LATENT_LINEAR_INPUT_H_
