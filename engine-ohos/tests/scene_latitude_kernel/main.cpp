// 做什么：FR-14 / M4 的宿主侧数值对照——把
//         `src/shaders/vulkan/spk_scene_latitude.comp` 的算术**逐行镜像**成 C++（float，
//         同精度、同求值顺序），再和 CPU 参考 `slm::delta()`（`core/latitude_fit.cpp`，double）
//         比同一组输入下的增益。
// 为什么：宿主没有 Vulkan ICD（`engine-ohos/tests/overscan_raster/run.sh` 已经踩过这一点），
//         真机是唯一的 Vulkan 执行环境；但 kernel 是纯函数，可以在这里钉住。改 `.comp` 时
//         先在宿主上跑这一组断言，就不用拿真机当编译器（设计 §3.4：Metal/lavapipe 逐像素
//         最大绝对误差 ≤ 1/65535，这里用相对误差 ≤ 1e-3 作为等价的紧度代理）。
// 契约：kernel 与参考的**唯一**允许差异是 float vs double；E / norm / split 的选取两边
//       必须完全一致，否则误差就没有意义（所以镜像函数是照抄的，不是"大致相同"）。
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <string>

#include "core/latitude_fit.hpp"

namespace {

using spk::SceneLatitudeParams;

// scene_latitude.cpp 上传的 19 个 float，字段含义见 .comp 的头注释。
struct Params19 {
    float v[19];
};

struct Rgb {
    float r = 0.0f;
    float g = 0.0f;
    float b = 0.0f;
};

// 与 `slm_departure()` 一字不差（含三个分支和求值顺序）。
float departure_g(float D, float H, float m) {
    if (!(D > 0.0f)) return 0.0f;
    if (m == 2.0f) {
        const float r = std::sqrt(H * H + D * D);
        return -(D * D * D) / (r * (H + r));
    }
    if (m == 1.0f) return -(D * D) / (H + D);
    return D * (H / std::pow(std::pow(H, m) + std::pow(D, m), 1.0f / m) - 1.0f);
}

// 主函数体：除了写 buffer，和 .comp 的 `main()` 逐句对应。
float kernel_gain(uint32_t i, uint32_t w, uint32_t h, const Rgb& c, const Params19& p) {
    const float r = c.r, g = c.g, b = c.b;
    const float cr = std::fmax(r, 0.0f), cg = std::fmax(g, 0.0f), cb = std::fmax(b, 0.0f);

    float v = 0.0f;
    const uint32_t norm = static_cast<uint32_t>(p.v[6]);
    if (norm == 1u) {
        v = p.v[7] * cr + p.v[8] * cg + p.v[9] * cb;
    } else if (norm == 2u) {
        v = std::fmax(cr, std::fmax(cg, cb));
    } else {
        const float s2 = cr * cr + cg * cg + cb * cb;
        v = s2 > 0.0f ? (cr * cr * cr + cg * cg * cg + cb * cb * cb) / s2 : 0.0f;
    }

    float k = 1.0f;
    if (v > 0.0f && !std::isnan(v) && !std::isinf(v)) {
        const float n_ref = p.v[10];
        const float E = std::fmin(std::fmax(std::log2(std::fmax(v, n_ref * std::exp2(-24.0f)) / n_ref),
                                            -24.0f), 24.0f);
        float d = 0.0f;
        float Kh = p.v[0], Hh = p.v[1];
        float Ks = p.v[2], Hs = p.v[3];
        if (p.v[13] > 0.0f) {
            const float along = w >= h
                ? (static_cast<float>(i % w) + 0.5f) / static_cast<float>(w)
                : (static_cast<float>(i / w) + p.v[18] + 0.5f) / static_cast<float>(h);
            if (along >= p.v[13]) {
                Kh = p.v[14];
                Hh = p.v[15];
                Ks = p.v[16];
                Hs = p.v[17];
            }
        }
        if (Hh > 0.0f && E > Kh) {
            d = departure_g(E - Kh, Hh, p.v[4]);
        } else if (Hs > 0.0f && E < Ks) {
            d = -departure_g(Ks - E, Hs, p.v[4]);
        }
        if (d > 0.0f) {
            const float L = p.v[5];
            d = d * L / std::sqrt(L * L + d * d);
        }
        k = std::fmin(std::fmax(std::exp2(d), std::exp2(-30.0f)), std::exp2(30.0f));
    }
    return k;
}

// 同一组输入 + 同一套 E / norm / split 选择，曲线换成 CPU 的 double 实现。
// 返回值是增益（`2^delta`），和 kernel 的 k 直接可比。
double reference_gain(uint32_t i, uint32_t w, uint32_t h, const Rgb& c, const Params19& p) {
    const double r = c.r, g = c.g, b = c.b;
    const double cr = std::fmax(r, 0.0), cg = std::fmax(g, 0.0), cb = std::fmax(b, 0.0);

    double v = 0.0;
    const uint32_t norm = static_cast<uint32_t>(p.v[6]);
    if (norm == 1u) {
        v = double(p.v[7]) * cr + double(p.v[8]) * cg + double(p.v[9]) * cb;
    } else if (norm == 2u) {
        v = std::fmax(cr, std::fmax(cg, cb));
    } else {
        const double s2 = cr * cr + cg * cg + cb * cb;
        v = s2 > 0.0 ? (cr * cr * cr + cg * cg * cg + cb * cb * cb) / s2 : 0.0;
    }
    if (!(v > 0.0) || std::isnan(v) || std::isinf(v)) return 1.0;

    const double n_ref = p.v[10];
    const double E = std::fmin(std::fmax(std::log2(std::fmax(v, n_ref * std::exp2(-24.0)) / n_ref), -24.0), 24.0);

    SceneLatitudeParams curve;
    curve.highlight_knee = p.v[0];
    curve.highlight_room = p.v[1];
    curve.shadow_knee = p.v[2];
    curve.shadow_room = p.v[3];
    curve.rolloff = p.v[4];
    curve.max_lift = p.v[5];
    if (p.v[13] > 0.0) {
        const double along = w >= h ? (double(i % w) + 0.5) / double(w)
                                    : (double(i / w) + double(p.v[18]) + 0.5) / double(h);
        if (along >= double(p.v[13])) {
            curve.highlight_knee = p.v[14];
            curve.highlight_room = p.v[15];
            curve.shadow_knee = p.v[16];
            curve.shadow_room = p.v[17];
        }
    }
    return std::exp2(spk::slm::delta(E, curve));
}

int g_failures = 0;
int g_checks = 0;

void report(const std::string& what, double worst, int n) {
    g_checks += n;
    const bool ok = worst < 1e-3;
    if (!ok) ++g_failures;
    std::printf("%s %-46s checks=%5d max_rel_err=%.3e\n", ok ? "PASS" : "FAIL", what.c_str(), n, worst);
}

// 一组参数 + 一条 rgb 扫描线：灰阶（norm 三分支都退化成同一个 c）覆盖 E 的整个
// 定义域，另外再撒一点非灰的采样点，把 max() / 幂平均两条分支也压上。
void sweep(const std::string& name, const Params19& p, uint32_t w, uint32_t h,
           const std::vector<Rgb>& extra) {
    double worst = 0.0;
    int n = 0;
    auto one = [&](uint32_t i, const Rgb& c) {
        const double kd = reference_gain(i, w, h, c, p);
        const double kf = kernel_gain(i, w, h, c, p);
        if (!(kd > 0.0)) return;
        const double rel = std::fabs(kf - kd) / kd;
        if (rel > worst) worst = rel;
        ++n;
    };
    // E 从 -24 到 +24，每 0.02 档一个点：灰 = n_ref * 2^E，power 分支下 v 恰好等于 c。
    for (int s = 0; s <= 2400; ++s) {
        const double E = -24.0 + 0.02 * double(s);
        const float c = static_cast<float>(spk::slm::kMidgray * std::exp2(E));
        one(0u, Rgb{c, c, c});
    }
    // 域外：0 / 极小 / 极大 / 负分量 / NaN 走 k=1 的通道，两边都得是 1。
    const Rgb edges[] = {Rgb{0.0f, 0.0f, 0.0f}, Rgb{-0.5f, 0.25f, 0.1f}, Rgb{1e-9f, 0.0f, 0.0f},
                         Rgb{1e6f, 1e6f, 1e6f}, Rgb{0.0f, 0.0f, 1.0f}, Rgb{0.05f, 0.4f, 0.9f}};
    for (const Rgb& c : edges) one(0u, c);
    for (const Rgb& c : extra) one(0u, c);
    // split：沿长边扫一遍，两个半帧的曲线不同，覆盖 along 的比较与 i%w / i/w 两条路径。
    for (uint32_t i = 0; i < w * h; ++i) {
        const float c = static_cast<float>(spk::slm::kMidgray * std::exp2(-2.0 + 6.0 * double(i % 7) / 7.0));
        one(i, Rgb{c, c, c});
    }
    report(name, worst, n);
}

Params19 base_params() {
    Params19 p{};
    for (float& v : p.v) v = 0.0f;
    p.v[0] = 2.0f;   // K_h
    p.v[1] = 0.0f;   // H_h (off)
    p.v[2] = -2.0f;  // K_s
    p.v[3] = 0.0f;   // H_s (off)
    p.v[4] = 2.0f;   // m
    p.v[5] = 4.0f;   // L_max
    p.v[6] = 0.0f;   // norm = power
    p.v[7] = 0.2126f; p.v[8] = 0.7152f; p.v[9] = 0.0722f;   // rec.709 的 Y 行
    p.v[10] = static_cast<float>(spk::slm::kMidgray);
    p.v[11] = 0.0f;  // width（split 才会读）
    p.v[12] = 0.0f;
    p.v[13] = 0.0f;  // split = 0 → 单帧
    return p;
}

}  // namespace

int main() {
    std::printf("==> spk_scene_latitude：kernel 镜像 vs CPU slm::delta（相对误差上限 1e-3）\n");

    // 1) 曲线关掉：rooms 都是 0，两次都得给 k=1（这条最容易被"顺手优化"改坏）。
    {
        const Params19 p = base_params();
        sweep("rooms off (k must be 1)", p, 1u, 1u, {});
    }
    // 2) 高光侧，m = 2（kernel 的闭式分支）。
    {
        Params19 p = base_params();
        p.v[1] = 1.5f;
        sweep("highlight only, m=2", p, 1u, 1u, {Rgb{0.01f, 0.02f, 0.5f}, Rgb{0.9f, 0.85f, 0.8f}});
    }
    // 3) 阴影侧（负 departure 的那一支）。
    {
        Params19 p = base_params();
        p.v[3] = 2.0f;
        sweep("shadow only, m=2", p, 1u, 1u, {});
    }
    // 4) 两侧同时 + m = 1（有理分支）。
    {
        Params19 p = base_params();
        p.v[1] = 1.0f;
        p.v[3] = 1.0f;
        p.v[4] = 1.0f;
        sweep("both sides, m=1", p, 1u, 1u, {});
    }
    // 5) m = 3（一般 pow 分支）。
    {
        Params19 p = base_params();
        p.v[1] = 2.5f;
        p.v[3] = 2.5f;
        p.v[4] = 3.0f;
        sweep("both sides, m=3", p, 1u, 1u, {});
    }
    // 6) 小 max_lift：bound_lift 真在起作用（d*L/sqrt(L^2+d^2)）。
    {
        Params19 p = base_params();
        p.v[1] = 3.0f;
        p.v[3] = 3.0f;
        p.v[5] = 0.5f;
        sweep("both sides, bound L=0.5", p, 1u, 1u, {});
    }
    // 7) norm = Y（p[7..9] 加权）。
    {
        Params19 p = base_params();
        p.v[1] = 2.0f;
        p.v[6] = 1.0f;
        sweep("norm=Y", p, 1u, 1u, {Rgb{0.2f, 0.5f, 0.1f}, Rgb{0.9f, 0.9f, 0.1f}, Rgb{0.02f, 0.05f, 0.3f}});
    }
    // 8) norm = max（逐通道最大）。
    {
        Params19 p = base_params();
        p.v[3] = 2.0f;
        p.v[6] = 2.0f;
        sweep("norm=max", p, 1u, 1u, {Rgb{0.3f, 0.05f, 0.02f}, Rgb{0.01f, 0.02f, 0.8f}});
    }
    // 9) 半帧对（split=0.5，横向 8×2）：第二帧的 knee/room 走 p[14..17]。
    {
        Params19 p = base_params();
        p.v[1] = 1.5f;
        p.v[13] = 0.5f;
        p.v[14] = 1.0f; p.v[15] = 2.5f;
        p.v[16] = -1.0f; p.v[17] = 1.0f;
        p.v[11] = 8.0f; p.v[12] = 2.0f;
        sweep("split 0.5, landscape 8x2", p, 8u, 2u, {});
    }
    // 10) 同一对、竖向 2×8：along 走 i/w + p[18] 那条路径（条带渲染）。
    {
        Params19 p = base_params();
        p.v[1] = 1.5f;
        p.v[13] = 0.4f;
        p.v[14] = 0.5f; p.v[15] = 3.0f;
        p.v[16] = -2.0f; p.v[17] = 0.5f;
        p.v[11] = 2.0f; p.v[12] = 8.0f;
        p.v[18] = 4.0f;   // 不是第 0 条条带
        sweep("split 0.4, portrait 2x8, row0=4", p, 2u, 8u, {});
    }

    std::printf("==> %d 项断言，%d 项失败\n", g_checks, g_failures);
    return g_failures == 0 ? 0 : 1;
}
