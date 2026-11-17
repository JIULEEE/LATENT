/**
 * 做什么：调色层（GRADE）的逐像素核——10 支滑杆 + LGG 三色轮（9 个数）的等价实现，以及
 *         16bit→8bit 转换与调色合并成同一趟的那个循环（`rgba16_to_rgba8`）。
 * 依赖谁：无（不依赖引擎、不依赖 NAPI、不依赖文件系统）。
 * 被谁用：`napi_init.cpp`（`RenderSample` / `write_rgba8` / `Regrade`），以及宿主侧
 *         `engine-ohos/tests/grade_kernel/`（A1 逐字节、A2 耗时、方向断言）。
 *
 * ★ 为什么是独立头文件而不是写进 napi_init.cpp：调色核必须能在宿主上直接跑
 *   （锚点 A1 要 `cmp`、A2 要耗时表），而 napi_init.cpp 依赖 node_api.h 编不了宿主。
 *   这里仍然只有一份实现，napi_init.cpp 里只是「读参数 → 调这一支」。
 *
 * 语义照 `SpektraLab-Android-master/app/src/main/cpp/view_adjust.hpp`（它又是
 * `spk_view_grade_body.glsl` 的移植）：`kPivot = 0.3857`、温度/色调的 gain
 * `{1+0.35t, 1-0.22g, 1-0.35t}`、对比 `(c-kPivot)*(1+k*1.2)+kPivot`、
 * 亮度 `pow(max(c,0), 1/(1+b*0.8))`、饱和 `l+(c-l)*(1+s/100)`、
 * 鲜艳度 `k = 1 + v/100*(1-clamp(chroma,0,1))`。顺序也照它：
 * gain → 对比 → 亮度 → LGG → 黑场 → 白场 → 曲线 → luma 饱和/鲜艳度 → 4 区平衡 → HSL → 暗角。
 * （曝光 / 高光 / 阴影 / 平衡那几支不进 UI，所以整段跳过，不是"先算再乘 0"。）
 *
 * ★ 中性必须逐字节等于不调色：`Grade::enabled == false` 时走的是**原封不动**的那条整数路径
 *   `(v + 128) >> 8`，一个 double 都不出现（锚点 A1）。v0.59.10 起该路径把 q ≥ 65408 的
 *   结果饱和到 255（基线会截成 0，见下），q < 65408 仍逐字节相同。
 * ★ 量化只发生一次：输入是引擎给的 16bit，输出 8bit，中间没有再落盘/再量化。
 * ★ v0.41.0 加 HSL 八带：它**不是**逐通道 1D（要看 r/g/b 合起来的色相角才知属于哪一带），
 *   所以折不进 LUT，只能是 `apply_tone()` 之后、`quantise()` 之前的一小段跨通道循环
 *   （`apply_hsl()`）；24 个数全中性时 `do_hsl=false`，整段跳过（A1/A6 的快速路径）。
 * ★ v0.38.0 加 LGG（Lift/Gamma/Gain，逐通道）：这九个数是纯 1D 的，所以**折进同一张
 *   3×4096 表**（`tone_at` 尾部），内层仍是「一次采样」，没有增加每像素开销（报告 §2 有对比）。
 * ★ v0.59.13 / G6 补上 Android 的两支：黑白场（逐通道 1D，折进同一张 LUT，在 LGG 之后、
 *   曲线之前）与暗角（依赖像素坐标，只能在内层循环，在 HSL 之后、量化之前）。
 *   顺序与 `view_adjust.hpp` 一致：gain → 对比 → 亮度 → LGG → 黑场 → 白场 → 曲线 →
 *   饱和/鲜艳度 → HSL → 暗角。四项全中性时 `do_black/do_white/do_vignette` 都是 false，
 *   内层一个 double 都不多（A1 锚点）。
 *   LGG 在量化之前、在跨通道的 luma/饱和之前；全中性时 `enabled` 仍为 false ⇒ A1 字节不变。
 * ★ 为什么最后一步要饱和到 255 而不是照抄 `(q+128)>>8` 的截断：基线的整数式在
 *   q ≥ 65408 时算出 256，`static_cast<unsigned char>` 会截成 **0**（引擎对夹到 1.0 的
 *   像素正好写 65535，见 `shaders/util.metal:127`）——这是改动前就存在的白点截断缺陷。
 *   调色会把大量像素推到 1.0 以上，若沿用截断，拉一点对比就会出现黑色麻点。
 *   所以两条路径都饱和到 255。
 * ★ v0.59.10：**中性路径现在也饱和**。它原先为了锚点 A1「与 v0.34.x 逐字节相同」
 *   原样保留了截断，但 `io.source_direct`（v0.59.0 的默认态直出）会把源图纯白原样
 *   透传成 65535，于是每个纯白像素在 App 里都变成纯黑——这不是"历史行为"，是缺陷。
 *   偏离 v0.34.x 的范围**仅限 q ≥ 65408**（256 被钳到 255），q < 65408 仍然逐字节
 *   相同（仍是 `(q+128)>>8`）。A1 的判据相应收窄为「q < 65408 不变 + 白点饱和」。
 *   差异见 `测试报告` §5「白点」与 §7。
 */
#pragma once

#include <algorithm>
#include <cmath>
#include <cstdint>
// v0.54.1 / B6：调色按行分给多个线程（见 rgba16_to_rgba8 尾部注释）。
#include <thread>
#include <vector>

namespace latent_grade {

/** 调色参数。前 6 支与高光 / 阴影都是 −100…100（0 = 中性），后几支量纲见各自注释。 */
struct Grade {
    double temperature = 0.0;  // 蓝 <-> 琥珀
    double tint = 0.0;         // 绿 <-> 品红
    double contrast = 0.0;
    double brightness = 0.0;
    double saturation = 0.0;
    double vibrance = 0.0;
    /**
     * 黑白场（v0.59.13 / G6）：`0…50`，0 = 中性。
     * 语义照 Android `view_adjust.hpp`：`black = v/100*0.3`、`c = (c-black)/max(1-black,0.05)`；
     * 白场是镜像 `c = c/max(1-white,0.05)`。黑场只抬暗部端点、白场只压高光端点，
     * 所以不像亮度那样整幅一起动。两者都是逐通道 1D ⇒ 折进同一张 LUT（`tone_at`）。
     */
    double black_point = 0.0;
    double white_point = 0.0;
    /**
     * 暗角（v0.59.13 / G6）：`vignette` −100…100（负=压暗四角、正=提亮四角，0 = 中性）；
     * `vignette_mid` 0…100 是起始半径，**中性是 50**（0.5），不是 0。
     * 它依赖像素坐标 ⇒ 折不进 LUT，只能在 `rgba16_to_rgba8` 的内层循环里算。
     */
    double vignette = 0.0;
    double vignette_mid = 50.0;
    /**
     * 高光 / 阴影（v0.59.16 / G6）：−100…100，0 = 中性。
     * 照 Android `view_adjust.hpp:147-155`：阴影只抬/压 `kPivot` 以下的 toned 暗部，
     * 高光只压/提 `kPivot` 以上的亮部；都是跨通道，折不进 LUT，只能在内层循环算。
     */
    double highlights = 0.0;
    double shadows = 0.0;
    /**
     * 4 区色彩平衡（v0.59.17 / G6）：顺序恒为 master / shadows / midtones / highlights。
     * `balance_hue` 是色相角 0…360 度、`balance_sat` 0…100、`balance_lum` −100…100。
     * ★ 判中性只看 sat / lum：sat=0 时色相不改变任何像素（`cb = cos(...) * 0`），
     *   把 hue 算进 `enabled` 会让「只拖色相」白跑 LUT 路径，反而让全中性画面差 1 LSB。
     */
    double balance_hue[4] = {0, 0, 0, 0};
    double balance_sat[4] = {0, 0, 0, 0};
    double balance_lum[4] = {0, 0, 0, 0};
    /**
     * LGG（v0.38.0 / Sprint B2-1）：逐通道的 Lift / Gamma / Gain，顺序恒为 R,G,B。
     * 量纲：lift ±0.25（0 = 抬起量 0）、gamma 0.5…2.0（1 = 不变）、gain 0.5…2.0（1 = 不变）。
     * ★ 中性是 `{0,0,0}` / `{1,1,1}` / `{1,1,1}`，不是 0——所以判中性要逐项比，不能看 |v|。
     */
    double lift[3] = {0.0, 0.0, 0.0};
    double gamma[3] = {1.0, 1.0, 1.0};
    double gain[3] = {1.0, 1.0, 1.0};
    /**
     * 曲线（v0.39.0 / Sprint B2-2）：4 条通道各 5 个固定控制点，x 恒为 0/0.25/0.5/0.75/1，
     * y ∈ 0…1，首尾锁定 0 / 1、且必须单调不减。下标 0 = 主曲线（RGB 三条同时）、1/2/3 = R/G/B。
     * ★ 中性是 `{0, .25, .5, .75, 1}`（恒等），不是全 0——判中性同样逐项比。
     */
    double curve[4][5] = {{0.0, 0.25, 0.5, 0.75, 1.0},
                          {0.0, 0.25, 0.5, 0.75, 1.0},
                          {0.0, 0.25, 0.5, 0.75, 1.0},
                          {0.0, 0.25, 0.5, 0.75, 1.0}};
    /**
     * 控制点的 x（v0.55.0）。界面允许横向拖控制点，原先 ArkTS 把曲线重采样到 5 个等距 x 再下发，
     * 挪过 x 的点两侧会偏（实测最大 0.17）。现在 x 原样下发，`curve_at()` 用与 ArkTS
     * `evalCurve()` 相同的分段线性公式求值——界面画的那条线就是 LUT 里的那条线。
     * 默认 = 等距网格，只写 `curve` 不写 `curve_x` 的调用方（旧 20 个数的 ABI、宿主测试）行为不变。
     * 约束：x[0] = 0、x[4] = 1、严格递增（NAPI `read_curves()` 负责夹）。
     */
    double curve_x[4][5] = {{0.0, 0.25, 0.5, 0.75, 1.0},
                            {0.0, 0.25, 0.5, 0.75, 1.0},
                            {0.0, 0.25, 0.5, 0.75, 1.0},
                            {0.0, 0.25, 0.5, 0.75, 1.0}};
    /**
     * HSL 八带（v0.41.0 / Sprint B2-3）：8 个色带 × {色相偏移(度 ±30), 饱和(−100…100),
     * 明度(−100…100)}。带顺序 = 红/橙/黄/绿/青/蓝/紫/品红，中心色相 0/30/60/120/180/240/280/320。
     * ★ 中性是全 0（与 6 支同口径）。全中性 ⇒ `do_hsl=false` ⇒ 内层那段跨通道循环不执行，
     *   所以 A1（逐字节）与 A6（撤销后不进引擎）都不受本版影响。
     * ★ 为什么不折进 LUT：LUT 是 1D（r 只看 r），而「属于哪个色带」要 r/g/b 一起才知道。
     */
    double hsl[8][3] = {{0.0, 0.0, 0.0},
                        {0.0, 0.0, 0.0},
                        {0.0, 0.0, 0.0},
                        {0.0, 0.0, 0.0},
                        {0.0, 0.0, 0.0},
                        {0.0, 0.0, 0.0},
                        {0.0, 0.0, 0.0},
                        {0.0, 0.0, 0.0}};
    /** 各支 + LGG + 曲线 + HSL 全中性时 false：调色整段跳过（A1 就是靠这一位）。 */
    bool enabled = false;

    bool neutral() const { return !enabled; }
};

/** 与 `view_adjust.hpp` 的 `normalise()` 同口径：任一 |v| > 1e-6 就算开了调色。 */
inline void normalise(Grade* g) {
    bool on = std::fabs(g->temperature) > 1e-6 || std::fabs(g->tint) > 1e-6 ||
              std::fabs(g->contrast) > 1e-6 || std::fabs(g->brightness) > 1e-6 ||
              std::fabs(g->saturation) > 1e-6 || std::fabs(g->vibrance) > 1e-6 ||
              std::fabs(g->black_point) > 1e-6 || std::fabs(g->white_point) > 1e-6 ||
              std::fabs(g->vignette) > 1e-6 || std::fabs(g->highlights) > 1e-6 ||
              std::fabs(g->shadows) > 1e-6;
    // ★ 4 区平衡只把 sat / lum 计入判据（v0.59.17）：色相单独不为 0 时颜色量恒为 0，
    //   画面一个字节都不会变；把它算进来只会让全中性画面走 LUT 路径并差 1 LSB。
    for (int z = 0; z < 4 && !on; ++z) {
        on = std::fabs(g->balance_sat[z]) > 1e-6 || std::fabs(g->balance_lum[z]) > 1e-6;
    }
    // ★ `vignette_mid` 不进判据：强度为 0 时起始半径没有任何作用（Android 也是
    //   `if (a.vignette != 0.0 ...)` 才用 mid），把它算进来只会让「只拖范围」白跑一趟 LUT
    //   路径，反而让全中性画面差出 1 LSB。
    for (int i = 0; i < 3 && !on; ++i) {
        on = std::fabs(g->lift[i]) > 1e-6 || std::fabs(g->gamma[i] - 1.0) > 1e-6 ||
             std::fabs(g->gain[i] - 1.0) > 1e-6;
    }
    for (int ch = 0; ch < 4 && !on; ++ch) {
        for (int i = 0; i < 5 && !on; ++i) {
            // 中性 = 每个控制点都在对角线上（y = x）。等距网格时与旧判据 `y - i*0.25` 完全相同；
            // 挪过 x 但仍在对角线上的曲线也是恒等，同样短路。
            on = std::fabs(g->curve[ch][i] - g->curve_x[ch][i]) > 1e-6;
        }
    }
    for (int b = 0; b < 8 && !on; ++b) {
        for (int k = 0; k < 3 && !on; ++k) on = std::fabs(g->hsl[b][k]) > 1e-6;
    }
    g->enabled = on;
}

/**
 * NAPI `read_grade()` 的可选前缀长度（v0.59.17 / G6）。
 * 6 = 老调用方（前 6 支），10 = v0.59.13（+ 黑白场 / 暗角），12 = v0.59.16（+ 高光 / 阴影），
 * 24 = v0.59.17（+ 4 区色彩平衡 12 项）。
 * 只认这四个长度，多传的尾巴一律忽略——保证旧 6 / 10 / 12 数调用逐字节不变。
 */
inline uint32_t grade_take(uint32_t n) {
    if (n >= 24) return 24;
    if (n >= 12) return 12;
    if (n >= 10) return 10;
    return 6;
}

namespace detail {

/** 与 kernel 的 `u[12]` 同一个数：中间调的支点。 */
constexpr double kPivot = 0.3857;

/** LUT 位数：4096 项（任务书 M1 给的方案）。 */
constexpr int kLutBits = 12;
constexpr int kLutSize = 1 << kLutBits;

inline double luma(double r, double g, double b) {
    return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

/**
 * 外层算一次、内层只查表的那份常数。
 * ★ 为什么必须预计算：1600 档 170 万像素 × 每像素 6 次除法/幂是几百毫秒；
 *   把 `/100`、`1/(1+b*0.8)`、gain 三个乘子提到循环外之后，内层只剩查表与乘法。
 */
/**
 * 八个色带的中心色相角（度）。顺序 = 红/橙/黄/绿/青/蓝/紫/品红。
 * ★ 不是均分 45°：真实色相轮上黄在 60、绿在 120；均分会把「黄带」放到 90（黄绿），
 *   用户选黄带却看到草变黄。间隔因此是 30/30/60/60/60/40/40/40 度。
 * ★ 与 ArkTS 侧 `HSL_BAND_CENTERS` 逐项相同（`gradeParams.test.mjs` 会比对两处）。
 */
constexpr double kHslCenters[8] = {0.0, 30.0, 60.0, 120.0, 180.0, 240.0, 280.0, 320.0};

/**
 * 色相角 → 相邻两带 + 段内位置。**与 ArkTS 的 `hslBandWeights()` 同构**。
 *
 * 找到 h 落在 [centers[k], centers[k+1]) 的那一段（最后一段 320…360），
 * 段内位置 f = (h − lo)/(hi − lo)；带 k 权重 1−f、带 (k+1)%8 权重 f。
 * ⇒ 每个角度只被两带影响、权重和恒 1、跨边界连续（硬切会在渐变里留下一条直边）。
 */
inline void band_weights(double h, int* i0, int* i1, double* f) {
    int k = 7;
    for (int i = 0; i < 7; ++i) {
        if (h < kHslCenters[i + 1]) {
            k = i;
            break;
        }
    }
    const double lo = kHslCenters[k];
    const double hi = (k == 7) ? 360.0 : kHslCenters[k + 1];
    *i0 = k;
    *i1 = (k + 1) & 7;
    *f = (h - lo) / (hi - lo);
}

/** 色相表格数：0.25° 一格，360 × 4。与 `kHslTableN / 360` 的乘数保持一致。 */
constexpr int kHslTableN = 1440;

struct Tap {
    double gain[3] = {1.0, 1.0, 1.0};
    double lift[3] = {0.0, 0.0, 0.0};   // LGG
    double gamma[3] = {1.0, 1.0, 1.0};  // LGG
    double gain_lgg[3] = {1.0, 1.0, 1.0};
    /** 曲线：0 = 主曲线，1/2/3 = R/G/B（与 `Grade::curve` 同一下标）。 */
    double curve[4][5] = {{0.0, 0.25, 0.5, 0.75, 1.0},
                          {0.0, 0.25, 0.5, 0.75, 1.0},
                          {0.0, 0.25, 0.5, 0.75, 1.0},
                          {0.0, 0.25, 0.5, 0.75, 1.0}};
    double curve_x[4][5] = {{0.0, 0.25, 0.5, 0.75, 1.0},
                            {0.0, 0.25, 0.5, 0.75, 1.0},
                            {0.0, 0.25, 0.5, 0.75, 1.0},
                            {0.0, 0.25, 0.5, 0.75, 1.0}};
    /** 该通道的 x 是否就是等距网格：是 ⇒ 走旧的等距公式，旧曲线的输出逐字节不变。 */
    bool curve_grid[4] = {true, true, true, true};
    bool do_curve = false;
    bool do_lift = false;
    bool do_gamma = false;
    bool do_gain = false;
    double contrast = 0.0;    // 已 /100
    double bright_exp = 1.0;  // 1/(1+brightness*0.8)
    double saturation = 1.0;  // 1 + s/100
    double vibrance = 0.0;    // 已 /100
    bool do_contrast = false;
    bool do_bright = false;
    bool do_vib = false;
    bool do_sat = false;  // saturation != 1 或 vibrance != 0 时才需要算 luma
    /**
     * 黑白场（v0.59.13 / G6）：都是逐通道 1D，折进 LUT。`do_black` / `do_white` 全中性时为 false，
     * `tone_at` 里那两行整段不执行（A1 的字节判据因此不受影响）。
     */
    double black = 0.0;   // 已 /100*0.3
    double white = 0.0;   // 已 /100*0.3
    bool do_black = false;
    bool do_white = false;
    /**
     * 暗角（v0.59.13 / G6）：只能在内层循环算。`do_vignette` 为 false 时整段跳过；
     * `vig_lo` 是起始半径（`vignette_mid/100*1.2`），`vig_hi` 恒 1.5，`vig_k` 是强度（`vignette/100`）。
     */
    double vig_lo = 0.6;
    double vig_hi = 1.5;
    double vig_k = 0.0;
    bool do_vignette = false;
    /**
     * 高光 / 阴影（v0.59.16 / G6）：已 /100。两者全中性时 false，内层整段跳过（A1 不受影响）。
     */
    double shadow = 0.0;
    double highlight = 0.0;
    bool do_shadow = false;
    bool do_highlight = false;
    /**
     * 4 区色彩平衡（v0.59.17 / G6）：`cb[z][c]` 已乘过量纲（sat/100×0.25 的余弦加权），
     * `cb_lum[z]` 是 lum/100×0.25。全中性时 `do_balance=false`，内层整段跳过。
     */
    double cb[4][3] = {};
    double cb_lum[4] = {0, 0, 0, 0};
    /**
     * 上面四个数组的**代数等价折叠**（v0.59.17）：内层用 `wm = 1-ws-wh` 把中间调折成常数项，
     * 每通道从「master + sh*ws + mid*wm + hi*wh」的 3 次乘法降到 2 次：
     * `base = master + mid`、`sm = sh - mid`、`hm = hi - mid`，内层只算 `base + sm*ws + hm*wh`。
     * 结果与直写公式在浮点上只差 ~1e-16（远小于 1 LSB），但 3400 档少 ~8 次乘法/像素。
     */
    double cb_base[3] = {0, 0, 0};
    double cb_sm[3] = {0, 0, 0};
    double cb_hm[3] = {0, 0, 0};
    double lum_base = 1.0;
    double lum_sm = 0.0;
    double lum_hm = 0.0;
    bool do_balance = false;
    /**
     * HSL 八带的 Tap 形态（已换算成内层直接可用的量，省掉每像素的除法）：
     * `hsl_dh` 度、`hsl_ds` 比例（sat/100）、`hsl_dl` 明度偏移（lum/100 × 0.35）。
     */
    double hsl_dh[8] = {0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0};
    double hsl_ds[8] = {0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0};
    double hsl_dl[8] = {0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0};
    bool do_hsl = false;
    /**
     * 逐带「这一带完全没动」的快查位（v0.41.0）。
     * ★ 为什么值得单开一个 bool 数组：用户通常只调 1–3 个带，其余 5–7 个带覆盖的色相
     *   在画面里占大头。有了它，那些像素算完色相角就返回，不必跑 HSL→RGB 往返
     *   （宿主实测：只调 1 带时 3400 档只比纯六支多 ~22 ms，报告 §2）。
     */
    bool hsl_zero[8] = {true, true, true, true, true, true, true, true};
    /**
     * 色相 → 相邻两带加权后的 Δh/Δs/Δl（v0.41.0，0.25° 一格，共 1440 格）。
     * ★ 为什么建表而不是每像素搜索：带中心不均分（30/30/60/60/60/40/40/40），
     *   逐像素找段要 1–7 次比较 + 一次除法，正好落在内层最贵的位置；
     *   建表只在 `make_tap()` 里跑 1440 次（<0.05 ms），内层退化成 3 次顺序查表。
     * ★ 0.25° 量化的代价：Δh 最多差 0.125°，比 8bit 的 1 LSB 小两个数量级。
     * ★ 用 float 存：三张表 17 KB，正好留在 L1；double 会翻到 34 KB 而出 L1。
     */
    float hsl_tab_dh[kHslTableN] = {};
    float hsl_tab_ds[kHslTableN] = {};
    float hsl_tab_dl[kHslTableN] = {};
    /** 该格覆盖的色相是否两带都没动（1 = 这个色相原样放过）。 */
    unsigned char hsl_tab_zero[kHslTableN] = {};
};


inline Tap make_tap(const Grade& a) {
    Tap t;
    const double temp = a.temperature / 100.0;
    const double tint = a.tint / 100.0;
    t.gain[0] = 1.0 + 0.35 * temp;
    t.gain[1] = 1.0 - 0.22 * tint;
    t.gain[2] = 1.0 - 0.35 * temp;
    t.contrast = a.contrast / 100.0;
    t.bright_exp = 1.0 / (1.0 + (a.brightness / 100.0) * 0.8);
    t.saturation = 1.0 + a.saturation / 100.0;
    t.vibrance = a.vibrance / 100.0;
    t.do_contrast = t.contrast != 0.0;
    t.do_bright = a.brightness != 0.0;
    t.do_vib = a.vibrance != 0.0;
    t.do_sat = t.saturation != 1.0 || t.do_vib;
    // 黑白场（v0.59.13）：量纲在 native 边界已夹过，这里再夹一次（宿主测试直接构造 Grade）。
    t.black = std::clamp(a.black_point, 0.0, 50.0) / 100.0 * 0.3;
    t.white = std::clamp(a.white_point, 0.0, 50.0) / 100.0 * 0.3;
    t.do_black = t.black > 0.0;
    t.do_white = t.white > 0.0;
    // 高光 / 阴影（v0.59.16）：量纲在这里再夹一次（宿主测试直接构造 Grade）。
    t.shadow = std::clamp(a.shadows, -100.0, 100.0) / 100.0;
    t.highlight = std::clamp(a.highlights, -100.0, 100.0) / 100.0;
    t.do_shadow = std::fabs(t.shadow) > 1e-9;
    t.do_highlight = std::fabs(t.highlight) > 1e-9;
    // 暗角：`vignette_mid` 的中性是 50（0.5），不是 0；`vignette` 的中性是 0。
    const double vig = std::clamp(a.vignette, -100.0, 100.0);
    const double vig_mid = std::clamp(a.vignette_mid, 0.0, 100.0);
    t.vig_k = vig / 100.0;
    t.vig_lo = vig_mid / 100.0 * 1.2;
    t.do_vignette = std::fabs(vig) > 1e-6;
    // 4 区色彩平衡（v0.59.17）：色相按 120° 均分三通道，饱和 / 明暗在这里乘好量纲。
    // ★ 只认 sat > 0 或 lum != 0 为「开了」；hue 单独不为 0 不改变任何像素（见 `normalise`）。
    constexpr double kPi = 3.14159265358979323846;
    for (int z = 0; z < 4; ++z) {
        const double hue = std::clamp(a.balance_hue[z], 0.0, 360.0) * kPi / 180.0;
        const double sat = std::clamp(a.balance_sat[z], 0.0, 100.0) / 100.0 * 0.25;
        const double lum = std::clamp(a.balance_lum[z], -100.0, 100.0) / 100.0 * 0.25;
        for (int c = 0; c < 3; ++c) t.cb[z][c] = std::cos(hue - 2.0 * kPi * c / 3.0) * sat;
        t.cb_lum[z] = lum;
        t.do_balance = t.do_balance || sat > 1e-9 || std::fabs(lum) > 1e-9;
    }
    // 折叠成常数项（见 Tap 注释）：base = master + mid、sm = shadows - mid、hm = highlights - mid。
    for (int c = 0; c < 3; ++c) {
        t.cb_base[c] = t.cb[0][c] + t.cb[2][c];
        t.cb_sm[c] = t.cb[1][c] - t.cb[2][c];
        t.cb_hm[c] = t.cb[3][c] - t.cb[2][c];
    }
    t.lum_base = 1.0 + t.cb_lum[0] + t.cb_lum[2];
    t.lum_sm = t.cb_lum[1] - t.cb_lum[2];
    t.lum_hm = t.cb_lum[3] - t.cb_lum[2];
    for (int i = 0; i < 3; ++i) {
        t.lift[i] = a.lift[i];
        t.gamma[i] = a.gamma[i];
        t.gain_lgg[i] = a.gain[i];
        t.do_lift = t.do_lift || std::fabs(t.lift[i]) > 1e-6;
        t.do_gamma = t.do_gamma || std::fabs(t.gamma[i] - 1.0) > 1e-6;
        t.do_gain = t.do_gain || std::fabs(t.gain_lgg[i] - 1.0) > 1e-6;
    }
    for (int ch = 0; ch < 4; ++ch) {
        for (int i = 0; i < 5; ++i) {
            t.curve[ch][i] = a.curve[ch][i];
            t.curve_x[ch][i] = a.curve_x[ch][i];
            t.curve_grid[ch] = t.curve_grid[ch] && std::fabs(t.curve_x[ch][i] - double(i) * 0.25) <= 1e-9;
            t.do_curve = t.do_curve || std::fabs(t.curve[ch][i] - t.curve_x[ch][i]) > 1e-6;
        }
    }
    // HSL：这里再夹一次量纲（NAPI 已夹过，宿主测试与内部调用方不一定夹）。
    for (int b = 0; b < 8; ++b) {
        const double dh = std::clamp(a.hsl[b][0], -30.0, 30.0);
        const double ds = std::clamp(a.hsl[b][1], -100.0, 100.0);
        const double dl = std::clamp(a.hsl[b][2], -100.0, 100.0);
        t.hsl_dh[b] = dh;
        t.hsl_ds[b] = ds / 100.0;
        t.hsl_dl[b] = dl / 100.0 * 0.35;
        const bool moved = std::fabs(dh) > 1e-6 || std::fabs(ds) > 1e-6 || std::fabs(dl) > 1e-6;
        t.hsl_zero[b] = !moved;
        t.do_hsl = t.do_hsl || moved;
    }
    // 建色相表：一次 1440 次「相邻带线性混合」，把内层的搜索/除法搬到建表里。
    if (t.do_hsl) {
        for (int i = 0; i < kHslTableN; ++i) {
            const double h = (double(i) + 0.5) * (360.0 / double(kHslTableN));
            int i0 = 0;
            int i1 = 0;
            double f = 0.0;
            band_weights(h, &i0, &i1, &f);
            const double w0 = 1.0 - f;
            t.hsl_tab_dh[i] = static_cast<float>(t.hsl_dh[i0] * w0 + t.hsl_dh[i1] * f);
            t.hsl_tab_ds[i] = static_cast<float>(t.hsl_ds[i0] * w0 + t.hsl_ds[i1] * f);
            t.hsl_tab_dl[i] = static_cast<float>(t.hsl_dl[i0] * w0 + t.hsl_dl[i1] * f);
            t.hsl_tab_zero[i] = (t.hsl_zero[i0] && t.hsl_zero[i1]) ? 1u : 0u;
        }
    }
    return t;
}

/**
 * 单通道：gain → 对比 → 亮度 → **lift → gamma → gain(LGG)**。
 * 七支全是逐通道 1D，所以整段都能折进同一张 LUT（见 `make_lut`）。
 * ★ LGG 放在影调之后、跨通道的 luma/饱和之前：lift 的 `c + L*(1-c)` 把黑点抬起、白点保持
 *   在 1（`L>0` 提阴影、`L<0` 压阴影且白点跟着过 1 再被 quantise 夹住）；gamma 用
 *   `pow(max(c,0), 1/g)`（正的 gamma 提亮中间调，与亮度同一支 pow 的写法）；gain 是末端的
 *   通道增益，只放大该通道并保持黑点为 0。顺序与 Scratch/LiftGammaGain 节点一致。
 */
inline double tone_at(double c, const Tap& t, int channel) {
    c *= t.gain[channel];
    if (t.do_contrast) c = (c - kPivot) * (1.0 + t.contrast * 1.2) + kPivot;
    if (t.do_bright) c = std::pow(std::max(c, 0.0), t.bright_exp);
    if (t.do_lift) c = c + t.lift[channel] * (1.0 - c);
    if (t.do_gamma) c = std::pow(std::max(c, 0.0), 1.0 / t.gamma[channel]);
    if (t.do_gain) c *= t.gain_lgg[channel];
    // 黑白场（v0.59.13 / G6）：顺序与 Android `view_adjust.hpp` 一致——LGG 之后、曲线之前。
    // 黑场只移动下限（白点留在 1），白场是镜像（黑点留在 0），所以不像亮度那样整幅一起动。
    if (t.do_black) c = (c - t.black) / std::max(1.0 - t.black, 0.05);
    if (t.do_white) c = c / std::max(1.0 - t.white, 0.05);
    return c;
}

/**
 * 等距网格上的单点求值：5 个等距控制点（x = 0/0.25/0.5/0.75/1）上的**单调分段线性**插值。
 * v0.39.0 起的原公式，一个字都没动——x 没挪过的曲线继续走它。
 * ★ 只在建表时调用（3×4096×2 次），每像素零成本。
 * ★ 越界的 x 夹到 [0,1]：`quantise` 本来就把 <0 / >1 夹住，所以夹在这里不改变 8bit 结果；
 *   中性曲线时 `do_curve=false` 整段跳过，A1 一个字节都不碰。
 */
inline double curve_at_grid(const double y[5], double x) {
    if (x <= 0.0) return y[0];
    if (x >= 1.0) return y[4];
    const double t = x * 4.0;
    int k = static_cast<int>(t);
    if (k > 3) k = 3;
    const double f = t - double(k);
    return y[k] + (y[k + 1] - y[k]) * f;
}

/**
 * 单点求值（v0.55.0）：5 个控制点 (xs[i], ys[i]) 上的分段线性插值，x 不必等距。
 * ★ 公式与 ArkTS `model/gradeParams.ets#evalCurve()` **逐行相同**（含 `span > 1e-9` 的退化保护
 *   与「v ≤ x[k+1] 就落在第 k 段」的分段规则），两端由 `curve_parity_cases.h` 对拍。
 * ★ 同样只在建表时调用，每像素零成本。
 */
inline double curve_at_xy(const double xs[5], const double ys[5], double v) {
    if (v <= 0.0) return ys[0];
    if (v >= 1.0) return ys[4];
    for (int k = 0; k < 4; ++k) {
        if (v <= xs[k + 1]) {
            const double span = xs[k + 1] - xs[k];
            const double f = span > 1e-9 ? (v - xs[k]) / span : 0.0;
            return ys[k] + (ys[k + 1] - ys[k]) * f;
        }
    }
    return ys[4];
}

/** 一条通道的曲线求值：x 在等距网格上用旧公式（旧曲线逐字节不变），否则按真实 x。 */
inline double curve_at(const Tap& t, int ch, double v) {
    return t.curve_grid[ch] ? curve_at_grid(t.curve[ch], v) : curve_at_xy(t.curve_x[ch], t.curve[ch], v);
}

/**
 * 4096 项的逐通道 LUT：输入是 16bit 的高 12 位，输出是「gain→对比→亮度→LGG」之后的值。
 * ★ 为什么可以塌成 1D：这七支都不跨通道（对比/亮度/gamma 在 kernel 里也是逐通道 pow），
 *   跨通道的只有 luma/饱和/鲜艳度，它们没有 pow，留在内层做。
 * ★ LGG 折进来是**零代价**：建表时多 3×4096 次 pow，每像素一次采样都不多（任务书 B2-1③）。
 * ★ 精度：4160 档输入 → 4096 档 LUT，取每档**中心**建表，量化误差 ≤ 8/65535 ≈ 0.03 个
 *   8bit LSB，远低于量化本身的 1 LSB（宿主 A1 之外的方向断言不受影响）。
 * ★ 代价：建表 3×4096 次 pow，实测 < 1 ms（报告 §5 有数字），换掉每帧 500 万次 pow。
 * ★ 曲线（B2-2）也折进**同一张表**：tone+LGG 之后按 `主曲线 → 本通道曲线` 复合，
 *   两条都是逐通道 1D，所以复合仍在 LUT 域内精确成立，每像素还是一次采样。
 *   建表只多 3×4096×2 次线性插值（约 5 flop），实测 +0.1 ms 级（报告 §1）。
 */
struct Lut {
    float c[3][kLutSize];
};

inline Lut make_lut(const Tap& t) {
    Lut lut;
    for (int i = 0; i < kLutSize; ++i) {
        // 档中心：idx 覆盖 [idx*16, idx*16+15]，取 +8
        const double x = (double(i) * 16.0 + 8.0) / 65535.0;
        for (int ch = 0; ch < 3; ++ch) {
            double v = tone_at(x, t, ch);
            if (t.do_curve) {
                v = curve_at(t, 0, v);       // 主曲线：三通道同时
                v = curve_at(t, ch + 1, v);  // 单通道曲线
            }
            lut.c[ch][i] = float(v);
        }
    }
    return lut;
}

/** luma → 饱和 → 鲜艳度。跨通道，留在内层（无 pow、无除法）。 */
inline void apply_tone(double& cr, double& cg, double& cb, const Tap& t) {
    if (!t.do_sat) return;
    const double l = luma(cr, cg, cb);
    if (t.saturation != 1.0) {
        cr = l + (cr - l) * t.saturation;
        cg = l + (cg - l) * t.saturation;
        cb = l + (cb - l) * t.saturation;
    }
    if (t.do_vib) {
        // chroma 取「拉开之前」的通道极差，权重 1-chroma：灰的东西动得多，艳的动得少。
        const double chroma = std::max({cr, cg, cb}) - std::min({cr, cg, cb});
        const double k = 1.0 + t.vibrance * (1.0 - std::clamp(chroma, 0.0, 1.0));
        cr = l + (cr - l) * k;
        cg = l + (cg - l) * k;
        cb = l + (cb - l) * k;
    }
}

/**
 * 4 区色彩平衡（v0.59.17 / G6）。照 Android `view_adjust.hpp:183-195`：
 * 按 `apply_tone` 之后的 luma 映射成 0…1 的 toned 坐标，阴影权重 `(1−x)²`、高光 `x²`、
 * 中间调取剩余权重；master 直接叠加、不乘权重。色相用 120° 均分的余弦环（`cb` 已在
 * `make_tap` 里算好），明暗是整通道的乘子。
 * ★ 顺序在 `apply_tone` 之后、`apply_hsl` 之前：Android 也是先饱和/鲜艳度、再平衡、
 *   再曲线/HSL；用 tone 后的 luma 才和参考实现一致。
 * ★ 全中性时 `do_balance=false`，连 luma 都不算（A1 逐字节不变）。
 */
inline void apply_balance(double& cr, double& cg, double& cb, const Tap& t, double l) {
    if (!t.do_balance) return;
    const double lt = l <= kPivot ? 0.5 * l / kPivot : 0.5 + 0.5 * (l - kPivot) / (1.0 - kPivot);
    const double ls = std::clamp(lt, 0.0, 1.0);
    const double ws = (1.0 - ls) * (1.0 - ls);
    const double wh = ls * ls;
    // 原式：wm = max(1-ws-wh,0)，值 = master + sh*ws + mid*wm + hi*wh。
    // 展开 wm 后 = (master+mid) + (sh-mid)*ws + (hi-mid)*wh；`cb_base/cb_sm/cb_hm` 是这四项的
    // 预折叠（`make_tap`），内层少一半乘法，结果只差 ~1e-16。
    const double k = t.lum_base + t.lum_sm * ws + t.lum_hm * wh;
    cr = (cr + t.cb_base[0] + t.cb_sm[0] * ws + t.cb_hm[0] * wh) * k;
    cg = (cg + t.cb_base[1] + t.cb_sm[1] * ws + t.cb_hm[1] * wh) * k;
    cb = (cb + t.cb_base[2] + t.cb_sm[2] * ws + t.cb_hm[2] * wh) * k;
}

/**
 * 高光 / 阴影（v0.59.16 / G6）。照 Android `view_adjust.hpp:147-155`：
 * 先把 luma 映射成「以 `kPivot` 为分界的 toned 坐标」，阴影权重 `(1−toned)²` 只作用于暗部，
 * 高光权重 `toned²` 只作用于亮部。正向都是往白推（`c += k(1−c)`），负向往黑拉（`c += k·c`）。
 * ★ 它必须放在 LUT 之后、`apply_tone`（饱和 / 鲜艳度）之前：LUT 是逐通道 1D，
 *   而这里的权重依赖三通道合成的 luma，折不进去；先调影调再动饱和，饱和才以新亮度为轴。
 * ★ 全中性时 `do_shadow/do_highlight` 都是 false，内层连 luma 都不算（A1 逐字节不变）。
 */
inline void apply_shadow_highlight(double& cr, double& cg, double& cb, const Tap& t, double l) {
    if (!t.do_shadow && !t.do_highlight) return;
    const double toned = l <= kPivot ? 0.5 * l / kPivot : 0.5 + 0.5 * (l - kPivot) / (1.0 - kPivot);
    if (t.do_shadow) {
        const double k = t.shadow * 0.25 * (1.0 - toned) * (1.0 - toned);
        cr += k * (1.0 - cr);
        cg += k * (1.0 - cg);
        cb += k * (1.0 - cb);
    }
    if (t.do_highlight) {
        const double k = t.highlight * 0.45 * toned * toned;
        if (t.highlight > 0.0) {
            cr += k * (1.0 - cr);
            cg += k * (1.0 - cg);
            cb += k * (1.0 - cb);
        } else {
            cr += k * cr;
            cg += k * cg;
            cb += k * cb;
        }
    }
}

/**
 * HSL 八带（v0.41.0 / Sprint B2-3）。**这是唯一一处不折进 LUT 的调色**：
 * 它要先知道像素的色相角（r/g/b 合起来才有），所以只能在 LUT 采样之后、量化之前，
 * 跨通道地做一次「rgb→HSL → 按带加权改 h/s/l → HSL→rgb」。
 *
 * 语义：
 * - 带权重按 `band_weights()` 线性混合（相邻两带，权重和 1）；
 * - 色相 h += Δh（度）；饱和 s *= 1 + Δs（−100 ⇒ 该带去色，+100 ⇒ 浓一倍）；
 *   明度 l += Δl × 0.35（±100 对应 ±0.35 的绝对明度偏移，够把该带压成暗调/提成亮调）；
 * - 三条都夹回合法域（s、l ∈ 0…1）。
 *
 * 跳过的三类像素（都不是"偷懒"，是对的结果）：
 * - `mx > 1`：已经过白（LGG gain / 曲线推出来的高光），带调整没有意义，交给 `quantise` 饱和；
 * - `mx <= 0`：全黑或负区（LGG 抬出的负值），色相无定义；
 * - `d < 1e-4`：中性灰/黑/白，色相无定义——灰不该被某个带染色（这也是 A1 之外最容易被
 *   用户看出来的一条：把「蓝带明度 −40」应用到灰墙上会变成脏斑）。
 *
 * 代价：每像素多一次 rgb→HSL、一次 hsl→rgb 与 3 次色相表查表（宿主实测见报告 §2）。
 * 全中性时 `do_hsl == false`，这段直接返回（A1：一个 double 都不碰）。
 */
inline void apply_hsl(double& cr, double& cg, double& cb, const Tap& t) {
    if (!t.do_hsl) return;
    const double mx = std::max({cr, cg, cb});
    const double mn = std::min({cr, cg, cb});
    if (mx > 1.0 || mx <= 0.0) return;  // 过白 / 全黑负区：色相无意义
    const double d = mx - mn;
    if (d < 1e-4) return;               // 中性灰：不该被某个带染色
    // 只做一次除法：色相位置、饱和、色度形状全用 1/d 乘回去。
    const double inv = 1.0 / d;
    const double l = (mx + mn) * 0.5;
    // 色相：用「60° 扇区坐标」hp ∈ [0,6) 代替 0…360 的度，省一次 ×60 / ÷60。
    double hp;
    if (mx == cr) {
        hp = (cg - cb) * inv;
    } else if (mx == cg) {
        hp = 2.0 + (cb - cr) * inv;
    } else {
        hp = 4.0 + (cr - cg) * inv;
    }
    if (hp < 0.0) hp += 6.0;
    // 色相 → 表下标：0.25° 一格 ⇒ 每扇区 240 格（1440 格共 360°）。
    int hi = static_cast<int>(hp * 240.0);
    if (hi < 0) hi = 0;
    if (hi >= kHslTableN) hi = kHslTableN - 1;
    if (t.hsl_tab_zero[hi]) return;  // 这个色相两带都没动：原样放过（只调 1–2 带时的大头）
    const double dh = t.hsl_tab_dh[hi];
    const double ds = t.hsl_tab_ds[hi];
    const double dl = t.hsl_tab_dl[hi];
    // 饱和：s = d / (1−|2l−1|)；明度：l += Δl。
    const double denom = 1.0 - std::fabs(2.0 * l - 1.0);
    const double s = std::min(1.0, d * (1.0 / denom) * (1.0 + ds));
    const double l2 = std::clamp(l + dl, 0.0, 1.0);
    const double cc = (1.0 - std::fabs(2.0 * l2 - 1.0)) * s;
    const double m2 = l2 - cc * 0.5;
    if (dh == 0.0) {
        // ★ 色相不动（只拉饱和/明度，占实际使用的大头）时不必重算扇区：
        //   HSL 里 RGB = m + C·F，F 是只跟**色相**有关的单位色度形状，色相不变 ⇒
        //   F 就是输入自己的 (c−mn)/d，用已经算好的 inv 直接乘回去。与下面的扇区写法
        //   数学等价（宿主单测逐次对过：−100 饱和仍能精确去色、明度中点不动）。
        const double kk = cc * inv;
        cr = m2 + (cr - mn) * kk;
        cg = m2 + (cg - mn) * kk;
        cb = m2 + (cb - mn) * kk;
        return;
    }
    // HSL → RGB：C = (1−|2l−1|)·s、X = C·f、m = l − C/2，再按 60° 扇区排 (C,X,0)。
    double hp2 = hp + dh * (1.0 / 60.0);
    if (hp2 < 0.0) hp2 += 6.0;
    if (hp2 >= 6.0) hp2 -= 6.0;
    int sext = static_cast<int>(hp2);
    if (sext > 5) sext = 5;
    // ★ X 在奇偶扇区里方向相反：偶扇区 X = C·f、奇扇区 X = C·(1−f)。
    //   写成统一的 C·f 会让 60–120/180–240/300–360 三段整体错位（宿主单测抓到过）。
    const double fr = hp2 - double(sext);
    const double x = cc * ((sext & 1) ? (1.0 - fr) : fr);
    switch (sext) {
        case 0:
            cr = cc + m2;
            cg = x + m2;
            cb = m2;
            break;
        case 1:
            cr = x + m2;
            cg = cc + m2;
            cb = m2;
            break;
        case 2:
            cr = m2;
            cg = cc + m2;
            cb = x + m2;
            break;
        case 3:
            cr = m2;
            cg = x + m2;
            cb = cc + m2;
            break;
        case 4:
            cr = x + m2;
            cg = m2;
            cb = cc + m2;
            break;
        default:
            cr = cc + m2;
            cg = m2;
            cb = x + m2;
            break;
    }
}

/**
 * 暗角（v0.59.13 / G6）。公式与 Android `view_adjust.hpp:207-218` 逐行相同：
 * `u=(x+0.5)/w, v=(y+0.5)/h, dx=(u−0.5)·2, dy=(v−0.5)·2, r=√(dx²+dy²)`,
 * `lo = vignette_mid/100·1.2, hi = 1.5`, `f = clamp((r−lo)/(hi−lo),0,1)`，再 smoothstep，
 * `k = 1 + vignette/100·f·0.9`，三通道乘 k。
 * ★ 为什么只能在内层：它要看像素坐标，折不进 1D LUT。
 * ★ 全中性（`vignette == 0`）时 `do_vignette == false`，这段整段不执行（A1 一个 double 都不多）。
 * ★ 变量名故意避开内层的 `v`（那是 16bit 像素值），这里用 `u` / `vv`。
 */
inline void apply_vignette(double& cr, double& cg, double& cb, uint32_t x, uint32_t y, uint32_t w,
                           uint32_t h, const Tap& t) {
    if (!t.do_vignette) return;
    if (w == 0 || h == 0) return;
    const double u = (double(x) + 0.5) / double(w);
    const double vv = (double(y) + 0.5) / double(h);
    const double dx = (u - 0.5) * 2.0;
    const double dy = (vv - 0.5) * 2.0;
    const double r = std::sqrt(dx * dx + dy * dy);
    double f = (r - t.vig_lo) / std::max(t.vig_hi - t.vig_lo, 1e-6);
    f = std::clamp(f, 0.0, 1.0);
    f = f * f * (3.0 - 2.0 * f);  // smoothstep
    const double k = 1.0 + t.vig_k * f * 0.9;
    cr *= k;
    cg *= k;
    cb *= k;
}

/**
 * 量化：先到 0…65535 的整数，再 `(q + 128) >> 8`——与既有路径**同一算术**，
 * 只把最后的 8bit 结果饱和到 255（见文件头「白点」说明）。
 * ★ 故意不用 `(v*255+0.5)`：中性路径走的是整数版，两条路必须是同一个舍入。
 */
inline unsigned char quantise(double v) {
    if (!(v > 0.0)) return 0;
    if (v > 1.0) v = 1.0;
    const unsigned q = static_cast<unsigned>(v * 65535.0 + 0.5);
    const unsigned v8 = (q + 128u) >> 8;
    return static_cast<unsigned char>(v8 > 255u ? 255u : v8);
}

/**
 * 中性路径的整数量化（v0.59.10）：与 `quantise()` 同一算术，但输入已经是 16bit 整数。
 * ★ `(q+128)>>8` 在 q ≥ 65408 时得 256，直接 cast 成 u8 就是 0；这里钳到 255。
 *   q < 65408 时 `(q+128)>>8 ≤ 255`，钳位不改变任何字节——所以 A1 的「逐字节相同」
 *   在 q < 65408 上仍然成立，只是白点从「黑」变成「白」。
 */
inline unsigned char quantise_u16(uint16_t q) {
    const unsigned v8 = (unsigned(q) + 128u) >> 8;
    return static_cast<unsigned char>(v8 > 255u ? 255u : v8);
}

}  // namespace detail

/**
 * 把 `src`（RGBA16，行跨 `src_stride_px`）转成 `dst`（RGBA8，紧凑 w×h×4），
 * 在同一个循环里把调色叠上去。`g.neutral()` 时逐字节等于不调色的历史行为。
 *
 * `src_stride_px` 是引擎 `spk_result::row_stride_px`（可能 > w，行尾有对齐填充），
 * `dst` 永远是紧凑的 w 像素/行。
 */
inline void rgba16_to_rgba8(const uint16_t* src, uint32_t src_stride_px, uint32_t w, uint32_t h,
                            const Grade& g, unsigned char* dst) {
    const uint32_t stride = src_stride_px > 0 ? src_stride_px : w;
    if (!g.enabled) {
        // ★ A1：q < 65408 时与 v0.34.x 的 `write_rgba8` 逐字节相同（含行尾填充不参与、
        //   alpha=255）。唯一的偏离是 q ≥ 65408：基线截成 0，这里饱和到 255（v0.59.10
        //   修的白点缺陷，见文件头）。
        for (uint32_t y = 0; y < h; ++y) {
            const uint16_t* srow = src + size_t(y) * stride * 4;
            unsigned char* drow = dst + size_t(y) * w * 4;
            for (uint32_t x = 0; x < w; ++x) {
                drow[x * 4 + 0] = detail::quantise_u16(srow[x * 4 + 0]);
                drow[x * 4 + 1] = detail::quantise_u16(srow[x * 4 + 1]);
                drow[x * 4 + 2] = detail::quantise_u16(srow[x * 4 + 2]);
                drow[x * 4 + 3] = 255;
            }
        }
        return;
    }
    const detail::Tap tap = detail::make_tap(g);
    const detail::Lut lut = detail::make_lut(tap);
    constexpr uint32_t kShift = 16 - detail::kLutBits;
    // v0.54.1 / B6：行是彼此无关的（每像素只读自己那一格、只写自己那一格），
    // 所以按行切片并行是最安全的那种并行 —— 不需要任何锁，切片边界与写入区间不重叠，
    // 结果与单线程逐字节相同（A1 的字节判据不受影响：中性路径根本进不到这里）。
    // 线程数上限 4：手机大核一般 3–4 个，再多只是抢调度；行太少（<64 行）不并行，
    // 免得线程创建开销盖过收益（小图 / 缩略图）。线程数取 min(4, h/64)，至少 1。
    const uint32_t threads = std::min<uint32_t>(4u, std::max<uint32_t>(1u, h / 64u));
    const auto band = [&](uint32_t y0, uint32_t y1) {
        for (uint32_t y = y0; y < y1; ++y) {
            const uint16_t* srow = src + size_t(y) * stride * 4;
            unsigned char* drow = dst + size_t(y) * w * 4;
            for (uint32_t x = 0; x < w; ++x) {
                // ★ 用三个局部变量而不是 `double c[3]`：数组取地址后 gcc 会把它摆在栈上，
                //   每像素多出两次存取（宿主反汇编看到 movsd/栈来回倒）。引用参数能被提升到 xmm。
                double c0 = lut.c[0][srow[x * 4 + 0] >> kShift];
                double c1 = lut.c[1][srow[x * 4 + 1] >> kShift];
                double c2 = lut.c[2][srow[x * 4 + 2] >> kShift];
                // 高光 / 阴影（v0.59.16 / G6）：顺序 = LUT → 阴影/高光 → apply_tone → 平衡 → HSL → 暗角。
                // 全中性时这次 bool 判断直接跳过，连 luma 都不算（A1 逐字节不变）。
                if (tap.do_shadow || tap.do_highlight) {
                    detail::apply_shadow_highlight(c0, c1, c2, tap, detail::luma(c0, c1, c2));
                }
                detail::apply_tone(c0, c1, c2, tap);
                // 4 区色彩平衡（v0.59.17 / G6）：用 apply_tone 之后的 luma（照 Android）。
                // 全中性时 do_balance=false，这次判断直接跳过，连 luma 都不算。
                if (tap.do_balance) {
                    detail::apply_balance(c0, c1, c2, tap, detail::luma(c0, c1, c2));
                }
                // HSL 八带（v0.41.0）：全中性时 do_hsl=false，这一行是一次 bool 判断就返回。
                detail::apply_hsl(c0, c1, c2, tap);
                // 暗角（v0.59.13 / G6）：顺序与 Android 一致——HSL 之后、量化之前。
                detail::apply_vignette(c0, c1, c2, x, y, w, h, tap);
                drow[x * 4 + 0] = detail::quantise(c0);
                drow[x * 4 + 1] = detail::quantise(c1);
                drow[x * 4 + 2] = detail::quantise(c2);
                drow[x * 4 + 3] = 255;
            }
        }
    };
    if (threads <= 1) {
        band(0, h);
        return;
    }
    std::vector<std::thread> pool;
    pool.reserve(threads - 1);
    const uint32_t chunk = (h + threads - 1) / threads;
    for (uint32_t t = 1; t < threads; ++t) {
        const uint32_t y0 = std::min(h, t * chunk);
        const uint32_t y1 = std::min(h, y0 + chunk);
        if (y0 >= y1) break;
        pool.emplace_back(band, y0, y1);
    }
    // 主线程自己领第一段：省一次线程创建，也让「栈热着」的那一段跑在主线程上。
    band(0, std::min(h, chunk));
    for (auto& th : pool) th.join();
}

}  // namespace latent_grade
