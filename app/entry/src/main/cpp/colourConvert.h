// FR-20 / M6：把「非 sRGB 的线性 16bit 输入」换算到引擎要的线性 sRGB 基色。
//
// 为什么是矩阵而不是曲线：引擎的输入缓冲是**线性光**（8bit 路径里 `rgba8_to_linear`
// 已经用 sRGB EOTF 解过编码值），所以 16bit 线性 TIFF 只在基色上不同——`inputGamut`
// 只选基色，不再施加任何 EOTF。写错成「先 gamma 再矩阵」会把中间调整体压亮，
// 这是这类转换最常见的错法。
//
// 矩阵来源（全部 D65 白点，目标 = 线性 sRGB）：
//   M = XYZ→sRGB · XYZ→<gamut>⁻¹ ，即把 gamut 的三基色先拼成 XYZ 转换矩阵再求逆。
//   sRGB    primaries: R(0.64,0.33) G(0.30,0.60) B(0.15,0.06)
//   P3      primaries: R(0.680,0.320) G(0.265,0.690) B(0.150,0.060)
//   AdobeRGB primaries: R(0.64,0.33) G(0.21,0.71) B(0.15,0.06)
//   Rec2020 primaries: R(0.708,0.292) G(0.170,0.797) B(0.131,0.046)
// 每个矩阵都满足 M·(1,1,1)ᵀ = (1,1,1)ᵀ（白点不变），单测里逐行断言了这一点。
#ifndef LATENT_COLOUR_CONVERT_H_
#define LATENT_COLOUR_CONVERT_H_

#include <cmath>
#include <cstddef>
#include <string>

namespace latent_colour {

enum class Gamut { Srgb, DisplayP3, AdobeRgb, Rec2020, Linear };

struct Mat3 {
    float m[9];  // 行主序
};

inline constexpr Mat3 kIdentity = {
    {1.0f, 0.0f, 0.0f, 0.0f, 1.0f, 0.0f, 0.0f, 0.0f, 1.0f}};

// Display P3 → sRGB。绿色行幅度最大（-0.042），说明 P3 的绿更饱和，进 sRGB 要收回来。
inline constexpr Mat3 kP3ToSrgb = {{1.224940176f, -0.224940176f, 0.0f,
                                    -0.042056955f, 1.042056955f, 0.0f,
                                    -0.019637555f, -0.078636046f, 1.098273600f}};

// AdobeRGB(1998) → sRGB。红绿互换明显（AdobeRGB 绿基色更靠上），蓝通道几乎不动。
inline constexpr Mat3 kAdobeRgbToSrgb = {{1.398355744f, -0.398355744f, 0.0f,
                                          0.0f, 1.0f, 0.0f,
                                          0.0f, -0.042928989f, 1.042928989f}};

// Rec.2020 → sRGB。跨度最大，蓝行有 -0.100（2020 的蓝更纯，转 sRGB 要抽掉一部分）。
inline constexpr Mat3 kRec2020ToSrgb = {{1.660491002f, -0.587641139f, -0.072849863f,
                                         -0.124550475f, 1.132899897f, -0.008349423f,
                                         -0.018150763f, -0.100578898f, 1.118729661f}};

// 名字 → 枚举。UI 传上来的就是这些字符串，未知串一律当 sRGB（保守：不猜用户的意图）。
inline Gamut gamut_from_name(const std::string& name) {
    if (name == "p3" || name == "display-p3" || name == "displayp3") return Gamut::DisplayP3;
    if (name == "adobergb" || name == "adobe-rgb" || name == "argb") return Gamut::AdobeRgb;
    if (name == "rec2020" || name == "rec.2020" || name == "bt2020") return Gamut::Rec2020;
    if (name == "linear" || name == "linearsrgb") return Gamut::Linear;
    return Gamut::Srgb;
}

inline const char* gamut_name(Gamut g) {
    switch (g) {
        case Gamut::DisplayP3: return "p3";
        case Gamut::AdobeRgb: return "adobergb";
        case Gamut::Rec2020: return "rec2020";
        case Gamut::Linear: return "linear";
        case Gamut::Srgb: break;
    }
    return "srgb";
}

inline const Mat3& to_srgb_matrix(Gamut g) {
    switch (g) {
        case Gamut::DisplayP3: return kP3ToSrgb;
        case Gamut::AdobeRgb: return kAdobeRgbToSrgb;
        case Gamut::Rec2020: return kRec2020ToSrgb;
        case Gamut::Srgb:
        case Gamut::Linear: break;
    }
    return kIdentity;  // sRGB 输入与「已声明是线性 sRGB」的输入都用单位阵
}

inline float clamp01(float v) {
    if (!(v > 0.0f)) return 0.0f;  // 顺手吃掉 NaN
    return v > 1.0f ? 1.0f : v;
}

// 就地换算**交错** RGB float（每 3 个一组）。越界色必须 clamp：引擎只接受 0..1，
// 不 clamp 的负值会在后续色调运算里被当成「比黑还黑」，出现彩色脏边。
inline void convert_in_place(const Mat3& m, float* rgb, size_t pixel_count) {
    for (size_t i = 0; i < pixel_count; ++i) {
        float* p = rgb + i * 3;
        const float r = p[0];
        const float g = p[1];
        const float b = p[2];
        p[0] = clamp01(m.m[0] * r + m.m[1] * g + m.m[2] * b);
        p[1] = clamp01(m.m[3] * r + m.m[4] * g + m.m[5] * b);
        p[2] = clamp01(m.m[6] * r + m.m[7] * g + m.m[8] * b);
    }
}

/**
 * 线性光 → sRGB 编码（0..1）。
 *
 * **只用于 8bit 预览**：引擎输入永远是线性 float。预览不走真正的 OETF 会整体发灰，
 * 让用户以为 16bit 导入反而更差。与解码端的 EOTF（`rgba8_to_linear`）严格互逆。
 */
inline float encode_srgb(float v) {
    const float c = clamp01(v);
    return c <= 0.0031308f ? c * 12.92f : 1.055f * std::pow(c, 1.0f / 2.4f) - 0.055f;
}

inline unsigned char encode_srgb8(float v) {
    return static_cast<unsigned char>(encode_srgb(v) * 255.0f + 0.5f);
}

}  // namespace latent_colour

#endif  // LATENT_COLOUR_CONVERT_H_
