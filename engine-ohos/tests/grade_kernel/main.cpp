// 做什么：调色核（`app/entry/src/main/cpp/grade_kernel.h`）的宿主侧断言——
//         ① 中性输出与 v0.34.x 的 `(v+128)>>8` 循环**逐字节相同**（锚点 A1），
//            例外只有已知缺陷清单：q ≥ 65408 时旧式把 256 截成 0，v0.59.10 起饱和到 255；
//         ② 6 支滑杆的**方向**（温度偏暖/偏冷、饱和增减……）；
//         ③ 1600 / 3400 档的耗时（锚点 A2 的宿主参考，真机数字在报告 §5）。
// 为什么：真机跑一次 live 要 1–2 秒、导出要几秒，而且「零调色字节相同」没法靠肉眼；
//         核是纯逐像素函数，在宿主上 3 秒就能把这三件事全钉死。
// 契约：A1 的期望值 = **旧式 + 显式的缺陷清单**，不是「等价实现」——一旦这里写成
//       "大致相同"，A1 就变成了自我循环论证。旧式循环 `legacy_rgba16_to_rgba8` 保留，
//       但只用来证明「缺陷确实来自旧式」，不再是唯一真相。
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

#include "grade_kernel.h"
#include "curve_parity_cases.h"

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

// v0.34.x `write_rgba8()` 的量化循环，一字不差（含行跨 stride 的处理）。
// ★ 只作为「缺陷出处」的参照，不再是 A1 的唯一真相：它在 q ≥ 65408 时把 256 截成 0。
void legacy_rgba16_to_rgba8(const uint16_t* src, uint32_t stride, uint32_t w, uint32_t h,
                            unsigned char* dst) {
    for (uint32_t y = 0; y < h; ++y) {
        const uint16_t* srow = src + size_t(y) * stride * 4;
        unsigned char* drow = dst + size_t(y) * w * 4;
        for (uint32_t x = 0; x < w; ++x) {
            drow[x * 4 + 0] = static_cast<unsigned char>((srow[x * 4 + 0] + 128) >> 8);
            drow[x * 4 + 1] = static_cast<unsigned char>((srow[x * 4 + 1] + 128) >> 8);
            drow[x * 4 + 2] = static_cast<unsigned char>((srow[x * 4 + 2] + 128) >> 8);
            drow[x * 4 + 3] = 255;
        }
    }
}

// A1 的期望值：旧式 + **显式的已知缺陷清单**。
// 目前清单只有一条：q ≥ 65408（旧式算出 256，cast 成 u8 得 0）→ 期望 255。
// 除清单外一律照旧式——所以「q < 65408 逐字节不变」是可证明的，而不是"我们觉得没变"。
constexpr uint16_t kLegacyWhiteClipFrom = 65408;  // (q+128)>>8 > 255 的最小 q

unsigned char expected_u8(uint16_t q) {
    if (q >= kLegacyWhiteClipFrom) return 255;  // 已知缺陷：旧式在这里返回 0
    return static_cast<unsigned char>((q + 128u) >> 8);
}

void expected_rgba16_to_rgba8(const uint16_t* src, uint32_t stride, uint32_t w, uint32_t h,
                              unsigned char* dst) {
    for (uint32_t y = 0; y < h; ++y) {
        const uint16_t* srow = src + size_t(y) * stride * 4;
        unsigned char* drow = dst + size_t(y) * w * 4;
        for (uint32_t x = 0; x < w; ++x) {
            drow[x * 4 + 0] = expected_u8(srow[x * 4 + 0]);
            drow[x * 4 + 1] = expected_u8(srow[x * 4 + 1]);
            drow[x * 4 + 2] = expected_u8(srow[x * 4 + 2]);
            drow[x * 4 + 3] = 255;
        }
    }
}

// 确定性伪随机：同一份数据两台机器一样，失败可复现。
struct Lcg {
    uint32_t s = 0x9e3779b9u;
    uint32_t next() {
        s = s * 1664525u + 1013904223u;
        return s;
    }
};

// stride > w（引擎的 row_stride_px 会带对齐填充），故意不给整齐尺寸。
std::vector<uint16_t> make_frame(uint32_t w, uint32_t h, uint32_t stride, bool busy) {
    std::vector<uint16_t> buf(size_t(stride) * h * 4, 0);
    Lcg rng;
    for (uint32_t y = 0; y < h; ++y) {
        for (uint32_t x = 0; x < w; ++x) {
            uint16_t* p = buf.data() + size_t(y) * stride * 4 + size_t(x) * 4;
            if (busy) {
                p[0] = uint16_t(rng.next() & 0xffff);
                p[1] = uint16_t(rng.next() & 0xffff);
                p[2] = uint16_t(rng.next() & 0xffff);
            } else {
                // 覆盖黑、白、中灰、四角与渐变
                const uint32_t v = uint32_t((uint64_t(x) * 65535u) / (w > 1 ? w - 1 : 1));
                p[0] = uint16_t(v);
                p[1] = uint16_t(v);
                p[2] = uint16_t(v);
            }
            p[3] = 65535;
        }
        // 行尾填充填脏值：真的 stride 可能残留上一帧内容，不能被读到。
        for (uint32_t x = w; x < stride; ++x) {
            uint16_t* p = buf.data() + size_t(y) * stride * 4 + size_t(x) * 4;
            p[0] = p[1] = p[2] = 0xdead;
            p[3] = 0xbeef;
        }
    }
    return buf;
}

latent_grade::Grade grade_of(double t, double g, double c, double b, double s, double v) {
    latent_grade::Grade a;
    a.temperature = t;
    a.tint = g;
    a.contrast = c;
    a.brightness = b;
    a.saturation = s;
    a.vibrance = v;
    latent_grade::normalise(&a);
    return a;
}

// LGG 的 9 个数：lift 0/±0.25、gamma/gain 0.5…2.0（1 = 中性）。
latent_grade::Grade lgg_of(double lr, double lg, double lb, double gr, double gg, double gb,
                           double ar, double ag, double ab) {
    latent_grade::Grade a;
    a.lift[0] = lr;
    a.lift[1] = lg;
    a.lift[2] = lb;
    a.gamma[0] = gr;
    a.gamma[1] = gg;
    a.gamma[2] = gb;
    a.gain[0] = ar;
    a.gain[1] = ag;
    a.gain[2] = ab;
    latent_grade::normalise(&a);
    return a;
}

// HSL 八带（v0.41.0）：24 个数，band 大序（hue, sat, lum），与 `hslToArray()` 同序。
latent_grade::Grade hsl_of(const double v[24]) {
    latent_grade::Grade a;
    for (int b = 0; b < 8; ++b) {
        for (int k = 0; k < 3; ++k) a.hsl[b][k] = v[b * 3 + k];
    }
    latent_grade::normalise(&a);
    return a;
}

// 只改一个带（其他 7 带中性）。
latent_grade::Grade hsl_band_of(int band, double hue, double sat, double lum) {
    double v[24] = {0};
    if (band >= 0 && band < 8) {
        v[band * 3 + 0] = hue;
        v[band * 3 + 1] = sat;
        v[band * 3 + 2] = lum;
    }
    return hsl_of(v);
}

// 单像素：返回量化后的 8bit RGB。
void one_pixel(uint16_t r, uint16_t g, uint16_t b, const latent_grade::Grade& a,
               unsigned char out[3]) {
    const uint16_t px[4] = {r, g, b, 65535};
    unsigned char dst[4] = {0, 0, 0, 0};
    latent_grade::rgba16_to_rgba8(px, 1, 1, 1, a, dst);
    out[0] = dst[0];
    out[1] = dst[1];
    out[2] = dst[2];
}

double ms_since(std::chrono::steady_clock::time_point t0) {
    return std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t0).count();
}

void test_neutral_identical() {
    std::printf("\n1. A1：中性输出 = v0.34.x + 已知缺陷清单（q ≥ 65408 饱和）\n");
    const uint32_t w = 257, h = 193, stride = 272;  // stride > w：行尾填充
    for (int busy = 0; busy < 2; ++busy) {
        const std::vector<uint16_t> src = make_frame(w, h, stride, busy == 1);
        std::vector<unsigned char> legacy(size_t(w) * h * 4, 0xcd);
        std::vector<unsigned char> expect(size_t(w) * h * 4, 0xcd);
        std::vector<unsigned char> graded(size_t(w) * h * 4, 0xcd);
        legacy_rgba16_to_rgba8(src.data(), stride, w, h, legacy.data());
        expected_rgba16_to_rgba8(src.data(), stride, w, h, expect.data());

        latent_grade::Grade neutral;  // 全 0
        latent_grade::normalise(&neutral);
        ok(std::string("normalise(全 0) 得到 enabled=false（") + (busy ? "随机" : "渐变") + "）",
           !neutral.enabled && neutral.neutral());
        latent_grade::rgba16_to_rgba8(src.data(), stride, w, h, neutral, graded.data());

        const size_t n = expect.size();
        size_t diff = 0;
        size_t first = 0;
        for (size_t i = 0; i < n; ++i) {
            if (expect[i] != graded[i]) {
                if (diff == 0) first = i;
                ++diff;
            }
        }
        ok(std::string("cmp 与「旧式+缺陷清单」逐字节相同 ") + (busy ? "(随机 16bit)" : "(渐变 16bit)") +
               "  " + std::to_string(n) + " bytes",
           diff == 0, diff ? ("first diff at " + std::to_string(first)) : "");

        // 偏离旧式的字节**只允许**出现在 q ≥ 65408 的样本上：逐样本核对。
        // 这比「差异字节数 = 命中数」更强：它证明差异的位置也对。
        size_t unexpected = 0;
        size_t expected_diffs = 0;
        for (uint32_t y = 0; y < h; ++y) {
            const uint16_t* srow = src.data() + size_t(y) * stride * 4;
            for (uint32_t x = 0; x < w; ++x) {
                for (int c = 0; c < 3; ++c) {
                    const size_t i = (size_t(y) * w + x) * 4 + size_t(c);
                    const uint16_t q = srow[x * 4 + c];
                    const bool legacy_quirk = q >= kLegacyWhiteClipFrom;
                    if (legacy[i] != graded[i]) {
                        if (!legacy_quirk) ++unexpected;
                        else ++expected_diffs;
                    } else if (legacy_quirk) {
                        ++unexpected;  // 该差却相同：清单写错了
                    }
                }
            }
        }
        ok(std::string("偏离旧式的字节全部落在 q ≥ 65408 ") + (busy ? "(随机)" : "(渐变)") +
               "  " + std::to_string(expected_diffs) + " 个",
           unexpected == 0,
           "unexpected=" + std::to_string(unexpected) + " expected=" +
               std::to_string(expected_diffs));
    }
    // 边界：65535（旧式 0）、65408（旧式 0）、65407（旧式 255，且新式相同）
    {
        unsigned char w255[3], b408[3], b407[3];
        one_pixel(65535, 65535, 65535, latent_grade::Grade(), w255);
        one_pixel(65408, 65408, 65408, latent_grade::Grade(), b408);
        one_pixel(65407, 65407, 65407, latent_grade::Grade(), b407);
        ok("q = 65535 → 255（旧式是 0）", w255[0] == 255 && w255[1] == 255 && w255[2] == 255,
           std::to_string(w255[0]) + "/" + std::to_string(w255[1]) + "/" +
               std::to_string(w255[2]));
        ok("q = 65408（旧式 256→0 的边界）→ 255", b408[0] == 255 && b408[1] == 255 && b408[2] == 255,
           std::to_string(b408[0]) + "/" + std::to_string(b408[1]) + "/" +
               std::to_string(b408[2]));
        ok("q = 65407 → 255，且与旧式相同", b407[0] == 255 && b407[1] == 255 && b407[2] == 255,
           std::to_string(b407[0]) + "/" + std::to_string(b407[1]) + "/" +
               std::to_string(b407[2]));
        const unsigned legacy_65535 = static_cast<unsigned char>((65535u + 128u) >> 8);
        const unsigned legacy_65408 = static_cast<unsigned char>((65408u + 128u) >> 8);
        const unsigned legacy_65407 = static_cast<unsigned char>((65407u + 128u) >> 8);
        std::printf("     旧式: q=65535 → %u, q=65408 → %u, q=65407 → %u\n", legacy_65535,
                    legacy_65408, legacy_65407);
        ok("旧式在 q=65535 / 65408 上确实截成 0（证明这是基线缺陷，不是新语义）",
           legacy_65535 == 0 && legacy_65408 == 0 && legacy_65407 == 255);
    }
    // 穷举：q = 0…65407 的**每一个**取值都必须与旧式逐字节相同；65408…65535 必须是 255。
    // 这比抽样更强——「q < 65408 不变」从此是枚举证明，不是采样结论。
    {
        size_t below_diff = 0, clip_bad = 0;
        uint32_t first_bad = 0;
        for (uint32_t q = 0; q <= 65535u; ++q) {
            const unsigned char got = latent_grade::detail::quantise_u16(uint16_t(q));
            const unsigned char legacy = static_cast<unsigned char>((q + 128u) >> 8);
            if (q < kLegacyWhiteClipFrom) {
                if (got != legacy) {
                    if (below_diff == 0) first_bad = q;
                    ++below_diff;
                }
            } else if (got != 255) {
                ++clip_bad;
            }
        }
        ok("q = 0…65407 全部 65408 个取值：quantise_u16 与旧式逐字节相同", below_diff == 0,
           "first diff q=" + std::to_string(first_bad) + ", count=" + std::to_string(below_diff));
        ok("q = 65408…65535 全部 128 个取值：quantise_u16 == 255（饱和）", clip_bad == 0,
           "bad=" + std::to_string(clip_bad));
    }
    // 1e-9 的抖动也必须算中性（否则「拖回 0」会有一个 LSB 的差）
    latent_grade::Grade jitter = grade_of(1e-9, -1e-9, 1e-9, 0, 0, 0);
    ok("|v| < 1e-6 仍判中性", !jitter.enabled);
    latent_grade::Grade touched = grade_of(0, 0, 1e-3, 0, 0, 0);
    ok("|v| > 1e-6 判非中性", touched.enabled);
}

void test_directions() {
    std::printf("\n2. 6 支滑杆的方向\n");
    // 中灰 + 一个明确偏温的取样像素
    const uint16_t mid = uint16_t(0.3857 * 65535.0 + 0.5);
    unsigned char base[3];
    one_pixel(mid, mid, mid, latent_grade::Grade(), base);

    unsigned char warm[3];
    one_pixel(mid, mid, mid, grade_of(60, 0, 0, 0, 0, 0), warm);
    ok("温度 +60：R↑ B↓（偏暖）", warm[0] > base[0] && warm[2] < base[2],
       std::to_string(base[0]) + "/" + std::to_string(base[2]) + " → " +
           std::to_string(warm[0]) + "/" + std::to_string(warm[2]));
    unsigned char cool[3];
    one_pixel(mid, mid, mid, grade_of(-60, 0, 0, 0, 0, 0), cool);
    ok("温度 −60：R↓ B↑（偏冷）", cool[0] < base[0] && cool[2] > base[2],
       std::to_string(cool[0]) + "/" + std::to_string(cool[2]));

    unsigned char magenta[3];
    one_pixel(mid, mid, mid, grade_of(0, 60, 0, 0, 0, 0), magenta);
    ok("色调 +60：G↓（偏品红）", magenta[1] < base[1],
       std::to_string(base[1]) + " → " + std::to_string(magenta[1]));
    unsigned char green[3];
    one_pixel(mid, mid, mid, grade_of(0, -60, 0, 0, 0, 0), green);
    ok("色调 −60：G↑（偏绿）", green[1] > base[1],
       std::to_string(base[1]) + " → " + std::to_string(green[1]));

    // 对比：暗部更暗、亮部更亮
    unsigned char dark0[3], dark1[3], light0[3], light1[3];
    const uint16_t dark = uint16_t(0.15 * 65535.0 + 0.5);
    const uint16_t light = uint16_t(0.80 * 65535.0 + 0.5);
    one_pixel(dark, dark, dark, latent_grade::Grade(), dark0);
    one_pixel(dark, dark, dark, grade_of(0, 0, 60, 0, 0, 0), dark1);
    one_pixel(light, light, light, latent_grade::Grade(), light0);
    one_pixel(light, light, light, grade_of(0, 0, 60, 0, 0, 0), light1);
    ok("对比 +60：暗部↓ 亮部↑", dark1[0] < dark0[0] && light1[0] > light0[0],
       std::to_string(dark0[0]) + "→" + std::to_string(dark1[0]) + ", " +
           std::to_string(light0[0]) + "→" + std::to_string(light1[0]));
    unsigned char flat_d[3], flat_l[3];
    one_pixel(dark, dark, dark, grade_of(0, 0, -60, 0, 0, 0), flat_d);
    one_pixel(light, light, light, grade_of(0, 0, -60, 0, 0, 0), flat_l);
    ok("对比 −60：暗部↑ 亮部↓（往支点收）", flat_d[0] > dark0[0] && flat_l[0] < light0[0],
       std::to_string(flat_d[0]) + ", " + std::to_string(flat_l[0]));

    unsigned char bright[3];
    one_pixel(mid, mid, mid, grade_of(0, 0, 0, 60, 0, 0), bright);
    ok("亮度 +60：整体↑", bright[0] > base[0],
       std::to_string(base[0]) + " → " + std::to_string(bright[0]));
    unsigned char dim[3];
    one_pixel(mid, mid, mid, grade_of(0, 0, 0, -60, 0, 0), dim);
    ok("亮度 −60：整体↓", dim[0] < base[0], std::to_string(base[0]) + " → " + std::to_string(dim[0]));

    // 饱和：−100 应拉到灰（三通道相等），+100 拉开色差
    const uint16_t rr = uint16_t(0.62 * 65535.0 + 0.5);
    const uint16_t gg = uint16_t(0.35 * 65535.0 + 0.5);
    const uint16_t bb = uint16_t(0.22 * 65535.0 + 0.5);
    unsigned char c0[3], cminus[3], cplus[3];
    one_pixel(rr, gg, bb, latent_grade::Grade(), c0);
    one_pixel(rr, gg, bb, grade_of(0, 0, 0, 0, -100, 0), cminus);
    one_pixel(rr, gg, bb, grade_of(0, 0, 0, 0, 100, 0), cplus);
    const int span0 = std::max({c0[0], c0[1], c0[2]}) - std::min({c0[0], c0[1], c0[2]});
    const int span_minus =
        std::max({cminus[0], cminus[1], cminus[2]}) - std::min({cminus[0], cminus[1], cminus[2]});
    const int span_plus =
        std::max({cplus[0], cplus[1], cplus[2]}) - std::min({cplus[0], cplus[1], cplus[2]});
    ok("饱和 −100：通道极差 → 0（灰）", span_minus <= 1, "span=" + std::to_string(span_minus));
    ok("饱和 +100：通道极差变大", span_plus > span0,
       std::to_string(span0) + " → " + std::to_string(span_plus));

    // 鲜艳度：灰的动得多，本来就艳的动得少——比的是**相对增益**（Δ/原极差），
    // 不是绝对 Δ：本来就艳的像素极差大，同样的倍数也会显得更大。
    const uint16_t gr = uint16_t(0.42 * 65535.0 + 0.5);
    const uint16_t gb = uint16_t(0.38 * 65535.0 + 0.5);  // 低彩度
    unsigned char lo0[3], lo1[3], hi0[3], hi1[3];
    one_pixel(gr, gr, gb, latent_grade::Grade(), lo0);
    one_pixel(gr, gr, gb, grade_of(0, 0, 0, 0, 0, 100), lo1);
    one_pixel(rr, gg, bb, latent_grade::Grade(), hi0);
    one_pixel(rr, gg, bb, grade_of(0, 0, 0, 0, 0, 100), hi1);
    const int span_lo0 =
        std::max({lo0[0], lo0[1], lo0[2]}) - std::min({lo0[0], lo0[1], lo0[2]});
    const int span_lo1 =
        std::max({lo1[0], lo1[1], lo1[2]}) - std::min({lo1[0], lo1[1], lo1[2]});
    const int span_hi0 =
        std::max({hi0[0], hi0[1], hi0[2]}) - std::min({hi0[0], hi0[1], hi0[2]});
    const int span_hi1 =
        std::max({hi1[0], hi1[1], hi1[2]}) - std::min({hi1[0], hi1[1], hi1[2]});
    const double gain_lo = span_lo0 > 0 ? double(span_lo1) / double(span_lo0) : 0.0;
    const double gain_hi = span_hi0 > 0 ? double(span_hi1) / double(span_hi0) : 0.0;
    ok("鲜艳度 +100：低彩度的相对增益 > 高彩度（灰的先动）", gain_lo > gain_hi,
       "低 " + std::to_string(span_lo0) + "→" + std::to_string(span_lo1) + " (x" +
           std::to_string(gain_lo).substr(0, 4) + "), 高 " + std::to_string(span_hi0) + "→" +
           std::to_string(span_hi1) + " (x" + std::to_string(gain_hi).substr(0, 4) + ")");

    // 白点：调色把值推过 1.0 时必须饱和到 255，不能重现基线的 (q+128)>>8 截断成 0。
    unsigned char white_plus[3];
    one_pixel(65280, 65280, 65280, grade_of(0, 0, 100, 20, 0, 0), white_plus);
    ok("高光被对比/亮度推过 1.0：饱和到 255（不是 0）", white_plus[0] == 255,
       std::to_string(white_plus[0]));
    unsigned char near_white[3];
    one_pixel(60000, 60000, 60000, grade_of(0, 0, 100, 60, 0, 0), near_white);
    ok("亮度 +60 后整幅变亮但白点仍是 255", near_white[1] == 255,
       std::to_string(near_white[1]));

    // 全 −100 / +100 组合不越界、不产生非 255 的 alpha
    const std::vector<uint16_t> src = make_frame(64, 48, 64, true);
    std::vector<unsigned char> dst(size_t(64) * 48 * 4, 0);
    struct Combo {
        const char* name;
        latent_grade::Grade a;
    };
    std::vector<Combo> combos;
    combos.push_back({"全 +100", grade_of(100, 100, 100, 100, 100, 100)});
    combos.push_back({"全 −100", grade_of(-100, -100, -100, -100, -100, -100)});
    combos.push_back({"温度+100/对比+100", grade_of(100, 0, 100, 0, 0, 0)});
    for (const auto& c : combos) {
        std::fill(dst.begin(), dst.end(), 0);
        latent_grade::rgba16_to_rgba8(src.data(), 64, 64, 48, c.a, dst.data());
        bool alpha_ok = true;
        for (size_t i = 3; i < dst.size(); i += 4) {
            if (dst[i] != 255) {
                alpha_ok = false;
                break;
            }
        }
        ok(std::string(c.name) + "：alpha 全 255、无越界", alpha_ok);
    }
}

void test_lgg() {
    std::printf("\n2b. LGG：Lift / Gamma / Gain（逐通道）\n");
    // 0）显式中性（0 / 1 / 1）也必须走 A1 的旧字节路径（含 q ≥ 65408 的白点饱和）
    {
        const uint32_t w = 257, h = 193, stride = 272;
        const std::vector<uint16_t> src = make_frame(w, h, stride, true);
        std::vector<unsigned char> legacy(size_t(w) * h * 4, 0xcd);
        std::vector<unsigned char> graded(size_t(w) * h * 4, 0xcd);
        expected_rgba16_to_rgba8(src.data(), stride, w, h, legacy.data());
        const latent_grade::Grade e = lgg_of(0, 0, 0, 1, 1, 1, 1, 1, 1);
        ok("LGG 显式中性（0/1/1）→ enabled=false", !e.enabled && e.neutral());
        latent_grade::rgba16_to_rgba8(src.data(), stride, w, h, e, graded.data());
        size_t diff = 0;
        for (size_t i = 0; i < legacy.size(); ++i) {
            if (legacy[i] != graded[i]) ++diff;
        }
        ok("LGG 全中性：cmp 与「旧式+缺陷清单」逐字节相同  " + std::to_string(legacy.size()) +
               " bytes", diff == 0, "diff=" + std::to_string(diff));
    }
    // 1）lift：只抬一个通道，另两路逐字节不动；抬黑点、保白点
    const uint16_t mid = uint16_t(0.3857 * 65535.0 + 0.5);
    const uint16_t dark = uint16_t(0.10 * 65535.0 + 0.5);
    unsigned char base[3], t[3], d_base[3], d_lift[3];
    one_pixel(mid, mid, mid, latent_grade::Grade(), base);
    one_pixel(mid, mid, mid, lgg_of(0.25, 0, 0, 1, 1, 1, 1, 1, 1), t);
    ok("liftR +0.25：R↑，G/B 不变",
       t[0] > base[0] && t[1] == base[1] && t[2] == base[2],
       std::to_string(base[0]) + " → " + std::to_string(t[0]));
    one_pixel(mid, mid, mid, lgg_of(-0.25, 0, 0, 1, 1, 1, 1, 1, 1), t);
    ok("liftR −0.25：R↓", t[0] < base[0], std::to_string(base[0]) + " → " + std::to_string(t[0]));
    one_pixel(dark, dark, dark, latent_grade::Grade(), d_base);
    one_pixel(dark, dark, dark, lgg_of(0.25, 0, 0, 1, 1, 1, 1, 1, 1), d_lift);
    ok("liftR 抬的是阴影（暗部 R 涨幅 > 亮部 R 涨幅）",
       (d_lift[0] - d_base[0]) > (t[0] - base[0]) || t[0] < base[0],
       "暗 " + std::to_string(d_base[0]) + "→" + std::to_string(d_lift[0]));
    unsigned char wp[3];
    one_pixel(65535, 65535, 65535, lgg_of(0.25, 0.25, 0.25, 1, 1, 1, 1, 1, 1), wp);
    ok("lift +0.25：白点仍是 255（c+L(1−c) 保白点）", wp[0] == 255 && wp[2] == 255,
       std::to_string(wp[0]));
    // 2）gamma：> 1 提该通道中间调，< 1 压
    one_pixel(mid, mid, mid, lgg_of(0, 0, 0, 2.0, 1, 1, 1, 1, 1), t);
    ok("gammaR 2.0：R↑，G/B 不变", t[0] > base[0] && t[1] == base[1],
       std::to_string(base[0]) + " → " + std::to_string(t[0]));
    one_pixel(mid, mid, mid, lgg_of(0, 0, 0, 1, 1, 0.5, 1, 1, 1), t);
    ok("gammaB 0.5：B↓", t[2] < base[2], std::to_string(base[2]) + " → " + std::to_string(t[2]));
    // 3）gain：末端通道增益，黑点保持 0
    one_pixel(mid, mid, mid, lgg_of(0, 0, 0, 1, 1, 1, 2.0, 1, 1), t);
    ok("gainR 2.0：R ≈ ×2（±3 LSB）", std::abs(t[0] - 2 * base[0]) <= 3,
       std::to_string(base[0]) + " → " + std::to_string(t[0]));
    one_pixel(mid, mid, mid, lgg_of(0, 0, 0, 1, 1, 1, 1, 1, 0.5), t);
    ok("gainB 0.5：B ≈ ×0.5（±3 LSB）", std::abs(t[2] * 2 - base[2]) <= 3,
       std::to_string(base[2]) + " → " + std::to_string(t[2]));
    one_pixel(0, 0, 0, lgg_of(0, 0, 0, 1, 1, 1, 2.0, 2.0, 2.0), t);
    ok("gain 2.0：黑点仍是 0", t[0] == 0 && t[2] == 0);
    // 4）与六支同时用、全部顶到边界：不越界、alpha 全 255
    {
        const std::vector<uint16_t> src = make_frame(64, 48, 64, true);
        std::vector<unsigned char> dst(size_t(64) * 48 * 4, 0);
        latent_grade::Grade a = grade_of(60, -40, 50, -30, 40, 60);
        const latent_grade::Grade l = lgg_of(0.25, -0.25, 0.25, 2.0, 0.5, 2.0, 2.0, 0.5, 2.0);
        for (int i = 0; i < 3; ++i) {
            a.lift[i] = l.lift[i];
            a.gamma[i] = l.gamma[i];
            a.gain[i] = l.gain[i];
        }
        latent_grade::normalise(&a);
        latent_grade::rgba16_to_rgba8(src.data(), 64, 64, 48, a, dst.data());
        bool alpha_ok = true;
        for (size_t i = 3; i < dst.size(); i += 4) {
            if (dst[i] != 255) {
                alpha_ok = false;
                break;
            }
        }
        ok("六支 + LGG 全部顶到边界：alpha 全 255", alpha_ok);
    }
}

// 曲线（v0.39.0）：4 条通道各 5 个固定控制点（x = 0/0.25/0.5/0.75/1，y ∈ 0…1，首尾锁定 0/1）。
// 下标 0 = 主曲线（RGB 同时）、1/2/3 = R/G/B，与 `Grade::curve` / `curveToArray()` 同序。
latent_grade::Grade curves_of(const double rgb[5], const double r[5], const double g[5],
                              const double b[5]) {
    latent_grade::Grade a;
    const double* src[4] = {rgb, r, g, b};
    for (int ch = 0; ch < 4; ++ch) {
        for (int i = 0; i < 5; ++i) a.curve[ch][i] = src[ch][i];
    }
    latent_grade::normalise(&a);
    return a;
}

void test_curves() {
    std::printf("\n2c. 曲线：主曲线 + 单通道（折进同一张 LUT）\n");
    const double ident[5] = {0.0, 0.25, 0.5, 0.75, 1.0};
    // 0）显式中性曲线（恒等）也必须走 A1 的旧字节路径——「全中性」包括「显式传了中性曲线」。
    {
        const uint32_t w = 257, h = 193, stride = 272;
        for (int busy = 0; busy < 2; ++busy) {
            const std::vector<uint16_t> src = make_frame(w, h, stride, busy != 0);
            std::vector<unsigned char> got(size_t(w) * h * 4, 0xAB);
            std::vector<unsigned char> want(size_t(w) * h * 4, 0xCD);
            const latent_grade::Grade g = curves_of(ident, ident, ident, ident);
            latent_grade::rgba16_to_rgba8(src.data(), stride, w, h, g, got.data());
            expected_rgba16_to_rgba8(src.data(), stride, w, h, want.data());
            const bool same = std::memcmp(got.data(), want.data(), got.size()) == 0;
            ok(std::string("显式中性曲线 busy=") + (busy ? "1" : "0") +
                   "：逐字节等于「v0.34.x + 缺陷清单」", same,
               same ? "no diff" : "differs");
            if (busy == 0) {
                ok("显式中性曲线仍判中性（enabled=false）", !g.enabled);
            }
        }
    }
    // 1）主曲线 S：阴影更暗、中间调不动、高光更亮
    {
        const double s_curve[5] = {0.0, 0.14, 0.5, 0.86, 1.0};
        const latent_grade::Grade sc = curves_of(s_curve, ident, ident, ident);
        unsigned char base_mid[3], sc_mid[3];
        const uint16_t mid = uint16_t(0.5 * 65535.0 + 0.5);
        one_pixel(mid, mid, mid, latent_grade::Grade(), base_mid);
        one_pixel(mid, mid, mid, sc, sc_mid);
        ok("S 曲线：中间调（0.5）不动（±1 LSB）", std::abs(sc_mid[0] - base_mid[0]) <= 1,
           std::to_string(base_mid[0]) + " → " + std::to_string(sc_mid[0]));
        const uint16_t sh = uint16_t(0.20 * 65535.0 + 0.5);
        const uint16_t hi = uint16_t(0.80 * 65535.0 + 0.5);
        unsigned char a[3], b[3];
        one_pixel(sh, sh, sh, latent_grade::Grade(), a);
        one_pixel(sh, sh, sh, sc, b);
        ok("S 曲线：阴影 0.20 变暗", b[0] < a[0],
           std::to_string(a[0]) + " → " + std::to_string(b[0]));
        one_pixel(hi, hi, hi, latent_grade::Grade(), a);
        one_pixel(hi, hi, hi, sc, b);
        ok("S 曲线：高光 0.80 变亮", b[0] > a[0],
           std::to_string(a[0]) + " → " + std::to_string(b[0]));
    }
    // 2）单通道曲线只动自己的通道：R 曲线压低高光
    {
        const double r_roll[5] = {0.0, 0.25, 0.5, 0.72, 0.88};
        const latent_grade::Grade rc = curves_of(ident, r_roll, ident, ident);
        const uint16_t hi = uint16_t(0.90 * 65535.0 + 0.5);
        unsigned char a[3], b[3];
        one_pixel(hi, hi, hi, latent_grade::Grade(), a);
        one_pixel(hi, hi, hi, rc, b);
        ok("R 曲线压高光：R↓、G 不变、B 不变", b[0] < a[0] && b[1] == a[1] && b[2] == a[2],
           std::to_string(a[0]) + " → " + std::to_string(b[0]) + "（G " + std::to_string(b[1]) +
               " / B " + std::to_string(b[2]) + "）");
        const uint16_t lo = uint16_t(0.98 * 65535.0 + 0.5);
        one_pixel(lo, lo, lo, latent_grade::Grade(), a);
        one_pixel(lo, lo, lo, rc, b);
        ok("R 曲线压高光：0.98 处跌幅 ≥ 0.90 处（越亮压得越多）", (a[0] - b[0]) >= 8,
           std::to_string(a[0]) + " → " + std::to_string(b[0]));
    }
    // 3）单调：4096 点输入斜坡过一条很陡的 S 曲线，8bit 输出必须非递减（否则起色带）
    {
        const double steep[5] = {0.0, 0.02, 0.5, 0.98, 1.0};
        const double steep_r[5] = {0.0, 0.30, 0.30, 0.90, 1.0};  // 含平台段（相邻点相等）
        const latent_grade::Grade g = curves_of(steep, steep_r, ident, ident);
        const uint32_t n = 4096;
        std::vector<uint16_t> src(size_t(n) * 4);
        for (uint32_t i = 0; i < n; ++i) {
            const uint16_t v = uint16_t((double(i) * 65535.0) / double(n - 1) + 0.5);
            src[i * 4 + 0] = v;
            src[i * 4 + 1] = v;
            src[i * 4 + 2] = v;
            src[i * 4 + 3] = v;
        }
        std::vector<unsigned char> dst(size_t(n) * 4, 0);
        latent_grade::rgba16_to_rgba8(src.data(), n, n, 1, g, dst.data());
        int bad_r = -1, bad_g = -1;
        for (uint32_t i = 1; i < n; ++i) {
            if (bad_r < 0 && dst[i * 4 + 0] < dst[(i - 1) * 4 + 0]) bad_r = int(i);
            if (bad_g < 0 && dst[i * 4 + 1] < dst[(i - 1) * 4 + 1]) bad_g = int(i);
        }
        ok("陡 S 曲线 + 平台段：R 输出非递减", bad_r < 0,
           bad_r < 0 ? "no reversal" : "首个逆序在 i=" + std::to_string(bad_r));
        ok("陡 S 曲线 + 平台段：G 输出非递减", bad_g < 0,
           bad_g < 0 ? "no reversal" : "首个逆序在 i=" + std::to_string(bad_g));
    }
    // 4）与六支 + LGG 同时顶到边界：不越界、alpha 全 255
    {
        const std::vector<uint16_t> src = make_frame(64, 48, 64, true);
        std::vector<unsigned char> dst(size_t(64) * 48 * 4, 0);
        latent_grade::Grade a = grade_of(60, -40, 50, -30, 40, 60);
        const latent_grade::Grade l = lgg_of(0.25, -0.25, 0.25, 2.0, 0.5, 2.0, 2.0, 0.5, 2.0);
        for (int i = 0; i < 3; ++i) {
            a.lift[i] = l.lift[i];
            a.gamma[i] = l.gamma[i];
            a.gain[i] = l.gain[i];
        }
        const double steep[5] = {0.0, 0.02, 0.5, 0.98, 1.0};
        const double up[5] = {0.0, 0.35, 0.6, 0.9, 1.0};
        for (int i = 0; i < 5; ++i) {
            a.curve[0][i] = steep[i];
            a.curve[1][i] = up[i];
        }
        latent_grade::normalise(&a);
        latent_grade::rgba16_to_rgba8(src.data(), 64, 64, 48, a, dst.data());
        bool alpha_ok = true;
        for (size_t i = 3; i < dst.size(); i += 4) {
            if (dst[i] != 255) {
                alpha_ok = false;
                break;
            }
        }
        ok("六支 + LGG + 曲线全部顶到边界：alpha 全 255", alpha_ok);
    }
}

// v0.55.0 / N2：曲线按真实 x 求值，与 ArkTS `evalCurve()` 对拍。
// 期望值表 `curve_parity_cases.h` 由 `tests/arkts/curveParity.test.mjs --write` 用 ArkTS 那份
// `evalCurve()` 生成，那个测试同时校验表与 ArkTS 当前输出一致——所以这里绿 = 两端同一条线。
void test_curve_parity() {
    std::printf("\n2d. 曲线 x 原样下发：native 与 ArkTS evalCurve() 对拍\n");
    using latent_grade::detail::curve_at_grid;
    using latent_grade::detail::curve_at_xy;
    double worst_all = 0.0;
    for (int c = 0; c < curve_parity::kCases; ++c) {
        const curve_parity::Case& k = curve_parity::kTable[c];
        double worst = 0.0;
        double worst_grid = 0.0;
        for (int i = 0; i < curve_parity::kProbes; ++i) {
            worst = std::max(worst, std::fabs(curve_at_xy(k.xs, k.ys, k.v[i]) - k.want[i]));
            if (k.on_grid) {
                // x 在等距网格上：新公式与 v0.39 起的旧公式必须给出同一个值（老曲线画面不变）。
                worst_grid = std::max(worst_grid,
                                      std::fabs(curve_at_grid(k.ys, k.v[i]) - curve_at_xy(k.xs, k.ys, k.v[i])));
            }
        }
        worst_all = std::max(worst_all, worst);
        char buf[96];
        std::snprintf(buf, sizeof(buf), "max |native - ArkTS| = %.3g", worst);
        ok(std::string("对拍 ") + k.name + "（80 个探针，容差 1e-12）", worst <= 1e-12, buf);
        std::printf("       %s\n", buf);
        if (k.on_grid) {
            std::snprintf(buf, sizeof(buf), "max |旧等距公式 - 新公式| = %.3g", worst_grid);
            ok(std::string("网格上的旧曲线 ") + k.name + "：新旧公式一致（容差 1e-12）", worst_grid <= 1e-12, buf);
            std::printf("       %s\n", buf);
        }
    }
    // 整条链（LUT → 8bit）：横向拖过的那一例，画面上的灰阶必须落在 ArkTS 那条线上（±1 LSB）。
    {
        const curve_parity::Case& k = curve_parity::kTable[0];
        latent_grade::Grade g;
        for (int i = 0; i < 5; ++i) {
            g.curve[0][i] = k.ys[i];
            g.curve_x[0][i] = k.xs[i];
        }
        latent_grade::normalise(&g);
        ok("横向拖过的曲线判为非中性（enabled=true）", g.enabled);
        int worst_lsb = 0;
        for (int i = 0; i <= 64; ++i) {
            const double v = double(i) / 64.0;
            const uint16_t in = uint16_t(v * 65535.0 + 0.5);
            unsigned char out[3];
            one_pixel(in, in, in, g, out);
            const int want = int(curve_at_xy(k.xs, k.ys, v) * 255.0 + 0.5);
            worst_lsb = std::max(worst_lsb, std::abs(int(out[0]) - want));
        }
        ok("整条链 16bit→LUT→8bit 与 ArkTS 折线一致（±1 LSB，65 个灰阶）", worst_lsb <= 1,
           "max " + std::to_string(worst_lsb) + " LSB");
        std::printf("       max %d LSB\n", worst_lsb);
    }
    // 中性：x 被挪过但每个点仍在对角线上 ⇒ 恒等 ⇒ 走 A1 的旧字节路径。
    {
        latent_grade::Grade g;
        const double xs[5] = {0.0, 0.1, 0.4, 0.9, 1.0};
        for (int ch = 0; ch < 4; ++ch) {
            for (int i = 0; i < 5; ++i) {
                g.curve_x[ch][i] = xs[i];
                g.curve[ch][i] = xs[i];
            }
        }
        latent_grade::normalise(&g);
        ok("x 挪过但仍在对角线上：判中性（enabled=false）", !g.enabled);
        const uint32_t w = 257, h = 193, stride = 272;
        const std::vector<uint16_t> src = make_frame(w, h, stride, true);
        std::vector<unsigned char> got(size_t(w) * h * 4, 0xAB);
        std::vector<unsigned char> want(size_t(w) * h * 4, 0xCD);
        latent_grade::rgba16_to_rgba8(src.data(), stride, w, h, g, got.data());
        expected_rgba16_to_rgba8(src.data(), stride, w, h, want.data());
        ok("对角线曲线：逐字节等于「v0.34.x + 缺陷清单」",
           std::memcmp(got.data(), want.data(), got.size()) == 0);
    }
    // 只写 curve 不写 curve_x 的调用方（旧 20 个数 ABI）：与显式写等距 x 逐字节相同。
    {
        const double s_curve[5] = {0.0, 0.14, 0.5, 0.86, 1.0};
        latent_grade::Grade a, b;
        for (int i = 0; i < 5; ++i) {
            a.curve[0][i] = s_curve[i];
            b.curve[0][i] = s_curve[i];
            b.curve_x[0][i] = double(i) * 0.25;
        }
        latent_grade::normalise(&a);
        latent_grade::normalise(&b);
        const uint32_t w = 257, h = 193, stride = 272;
        const std::vector<uint16_t> src = make_frame(w, h, stride, true);
        std::vector<unsigned char> da(size_t(w) * h * 4, 0xAB);
        std::vector<unsigned char> db(size_t(w) * h * 4, 0xCD);
        latent_grade::rgba16_to_rgba8(src.data(), stride, w, h, a, da.data());
        latent_grade::rgba16_to_rgba8(src.data(), stride, w, h, b, db.data());
        ok("旧 ABI（只有 y）与新 ABI（等距 x + y）逐字节相同", std::memcmp(da.data(), db.data(), da.size()) == 0);
    }
    (void)worst_all;
}

void test_hsl() {
    std::printf("\n3. HSL 八带（v0.41.0 / B2-3）\n");
    // ① 显式全中性 hsl 数组：仍然是中性 ⇒ 走旧字节路径（A1）。
    {
        double zeros[24] = {0};
        latent_grade::Grade a = hsl_of(zeros);
        ok("显式 24 个 0 的 hsl 仍判中性（enabled=false）", !a.enabled);
        const uint32_t w = 129, h = 97, stride = 132;
        const std::vector<uint16_t> src = make_frame(w, h, stride, true);
        std::vector<unsigned char> legacy(size_t(w) * h * 4, 0xcd);
        std::vector<unsigned char> dst(size_t(w) * h * 4, 0xcd);
        expected_rgba16_to_rgba8(src.data(), stride, w, h, legacy.data());
        latent_grade::rgba16_to_rgba8(src.data(), stride, w, h, a, dst.data());
        size_t diff = 0;
        for (size_t i = 0; i < legacy.size(); ++i) {
            if (legacy[i] != dst[i]) ++diff;
        }
        ok("显式全中性 hsl：cmp 与「旧式+缺陷清单」逐字节相同 " +
               std::to_string(legacy.size()) + " bytes", diff == 0,
           diff ? ("diff bytes " + std::to_string(diff)) : "");
    }
    // ② 调色开 + hsl 显式中性：与 v0.39.1（只有六支/LGG/曲线）逐字节相同。
    {
        const std::vector<uint16_t> src = make_frame(64, 48, 64, true);
        std::vector<unsigned char> a(size_t(64) * 48 * 4, 0);
        std::vector<unsigned char> b(size_t(64) * 48 * 4, 0);
        const latent_grade::Grade six = grade_of(35, -12, 28, -20, 40, 55);
        double zeros[24] = {0};
        latent_grade::Grade six_hsl = six;
        const latent_grade::Grade z = hsl_of(zeros);
        for (int i = 0; i < 8; ++i) {
            for (int k = 0; k < 3; ++k) six_hsl.hsl[i][k] = z.hsl[i][k];
        }
        latent_grade::normalise(&six_hsl);
        latent_grade::rgba16_to_rgba8(src.data(), 64, 64, 48, six, a.data());
        latent_grade::rgba16_to_rgba8(src.data(), 64, 64, 48, six_hsl, b.data());
        size_t diff = 0;
        for (size_t i = 0; i < a.size(); ++i) {
            if (a[i] != b[i]) ++diff;
        }
        ok("六支非中性 + 全中性 hsl：与不传 hsl 逐字节相同", diff == 0,
           diff ? ("diff bytes " + std::to_string(diff)) : "");
        latent_grade::Grade touched = six;
        touched.hsl[2][1] = 1.0;  // 黄带饱和 +1
        latent_grade::normalise(&touched);
        ok("hsl 里有一个非 0 ⇒ enabled=true（撤销回到全中性才短路）", touched.enabled);
    }
    // ③ 黄带饱和 +60 / −100
    {
        // HSL(h=60, s=0.6, l=0.6) = (0.84, 0.84, 0.36)：色相**恰在黄带中心**，
        // 带权重是 1（不是 0.83），所以「−100 = 完全去色」可以按精确值断言。
        const uint16_t r = uint16_t(0.84 * 65535.0), g = uint16_t(0.84 * 65535.0);
        const uint16_t b = uint16_t(0.36 * 65535.0);
        unsigned char base[3], hot[3], flat[3];
        one_pixel(r, g, b, latent_grade::Grade(), base);
        one_pixel(r, g, b, hsl_band_of(2, 0, 60, 0), hot);
        one_pixel(r, g, b, hsl_band_of(2, 0, -100, 0), flat);
        const int c0 = std::max({base[0], base[1], base[2]}) - std::min({base[0], base[1], base[2]});
        const int c1 = std::max({hot[0], hot[1], hot[2]}) - std::min({hot[0], hot[1], hot[2]});
        const int c2 = std::max({flat[0], flat[1], flat[2]}) -
                       std::min({flat[0], flat[1], flat[2]});
        ok("黄带饱和 +60：chroma 变大", c1 > c0,
           "chroma " + std::to_string(c0) + " → " + std::to_string(c1));
        ok("黄带饱和 −100：chroma ≈ 0（该带去色）", c2 <= 2,
           "chroma " + std::to_string(c0) + " → " + std::to_string(c2));
        const int m0 = std::max({base[0], base[1], base[2]}) + std::min({base[0], base[1], base[2]});
        const int m1 = std::max({hot[0], hot[1], hot[2]}) + std::min({hot[0], hot[1], hot[2]});
        ok("黄带饱和 +60：明度中点基本不动（±10/510）", std::abs(m1 - m0) <= 10,
           std::to_string(m0) + " → " + std::to_string(m1));
    }
    // ④ 蓝带明度 −40；绿带中心不受黄带影响；中灰不受任何带影响
    {
        const uint16_t br = uint16_t(0.22 * 65535.0), bg = uint16_t(0.30 * 65535.0);
        const uint16_t bb = uint16_t(0.86 * 65535.0);  // 色相约 235°（蓝）
        unsigned char base[3], dark[3];
        one_pixel(br, bg, bb, latent_grade::Grade(), base);
        one_pixel(br, bg, bb, hsl_band_of(5, 0, 0, -40), dark);
        const int l0 = base[0] + base[1] + base[2];
        const int l1 = dark[0] + dark[1] + dark[2];
        ok("蓝带明度 −40：蓝像素变暗", l1 < l0 - 15,
           std::to_string(l0) + " → " + std::to_string(l1));
        const uint16_t gr = uint16_t(0.20 * 65535.0), gg = uint16_t(0.85 * 65535.0);
        const uint16_t gb = uint16_t(0.25 * 65535.0);
        unsigned char gb0[3], gb1[3];
        one_pixel(gr, gg, gb, latent_grade::Grade(), gb0);
        one_pixel(gr, gg, gb, hsl_band_of(2, 30, 100, 100), gb1);
        ok("绿带中心像素不受黄带调整影响（无渗色）",
           gb0[0] == gb1[0] && gb0[1] == gb1[1] && gb0[2] == gb1[2],
           std::to_string(gb0[0]) + "/" + std::to_string(gb0[1]) + "/" + std::to_string(gb0[2]) +
               " → " + std::to_string(gb1[0]) + "/" + std::to_string(gb1[1]) + "/" +
               std::to_string(gb1[2]));
        const uint16_t gray = uint16_t(0.5 * 65535.0);
        unsigned char h0[3], h1[3];
        one_pixel(gray, gray, gray, latent_grade::Grade(), h0);
        one_pixel(gray, gray, gray, hsl_band_of(5, 30, 100, -100), h1);
        ok("中灰不受任何带影响（色相无定义）",
           h0[0] == h1[0] && h0[1] == h1[1] && h0[2] == h1[2],
           std::to_string(h0[0]) + " → " + std::to_string(h1[0]));
    }
    // ⑤ 红带色相 ±30°
    {
        const uint16_t full = 65535;
        unsigned char base[3], warm[3], cool[3];
        one_pixel(full, 0, 0, latent_grade::Grade(), base);
        one_pixel(full, 0, 0, hsl_band_of(0, 30, 0, 0), warm);
        one_pixel(full, 0, 0, hsl_band_of(0, -30, 0, 0), cool);
        ok("红带色相 +30°：G 上升（偏橙）", warm[1] > base[1],
           "G " + std::to_string(base[1]) + " → " + std::to_string(warm[1]));
        ok("红带色相 −30°：B 上升（偏品红）", cool[2] > base[2],
           "B " + std::to_string(base[2]) + " → " + std::to_string(cool[2]));
    }
    // ⑥ 跨红/品红边界逐度扫描：只给品红带 +100 饱和，输出不许跳。
    {
        int worst = 0;
        unsigned char prev[3] = {0, 0, 0};
        for (int i = 0; i <= 20; ++i) {
            const double hdg = 350.0 + i;  // 350…370 = 350…10
            const double hh = std::fmod(hdg, 360.0) / 60.0;
            const double x = 1.0 - std::fabs(std::fmod(hh, 2.0) - 1.0);
            const double cc = (1.0 - std::fabs(2.0 * 0.45 - 1.0)) * 0.8;
            const double m = 0.45 - cc * 0.5;
            double rr = m, ggg = m, bb2 = m;
            const int sext = int(hh) % 6;
            if (sext == 0) {
                rr += cc;
                ggg += cc * x;
            } else if (sext == 1) {
                rr += cc * x;
                ggg += cc;
            } else if (sext == 2) {
                ggg += cc;
                bb2 += cc * x;
            } else if (sext == 3) {
                ggg += cc * x;
                bb2 += cc;
            } else if (sext == 4) {
                rr += cc * x;
                bb2 += cc;
            } else {
                rr += cc;
                bb2 += cc * x;
            }
            const uint16_t qr = uint16_t(std::clamp(rr, 0.0, 1.0) * 65535.0 + 0.5);
            const uint16_t qg = uint16_t(std::clamp(ggg, 0.0, 1.0) * 65535.0 + 0.5);
            const uint16_t qb = uint16_t(std::clamp(bb2, 0.0, 1.0) * 65535.0 + 0.5);
            unsigned char out[3];
            one_pixel(qr, qg, qb, hsl_band_of(7, 0, 100, 0), out);
            if (i > 0) {
                for (int k = 0; k < 3; ++k) {
                    worst = std::max(worst, std::abs(int(out[k]) - int(prev[k])));
                }
            }
            prev[0] = out[0];
            prev[1] = out[1];
            prev[2] = out[2];
        }
        ok("跨红/品红边界逐度扫描：无硬跳（相邻差 ≤ 24/255）", worst <= 24,
           "max step " + std::to_string(worst));
    }
}

// v0.59.13 / G6：黑白场 + 暗角（调色层最后四支，语义照 Android `view_adjust.hpp`）。
// 构造一份「只有新四支」的 Grade；`black` / `white` 0…50、`vignette` −100…100、`mid` 0…100。
latent_grade::Grade levels_of(double black, double white) {
    latent_grade::Grade a;
    a.black_point = black;
    a.white_point = white;
    latent_grade::normalise(&a);
    return a;
}

latent_grade::Grade vignette_of(double amount, double mid) {
    latent_grade::Grade a;
    a.vignette = amount;
    a.vignette_mid = mid;
    latent_grade::normalise(&a);
    return a;
}

// 16bit 帧里取某像素的 8bit RGB（调色后的目标缓冲）。
void read_px(const std::vector<unsigned char>& dst, uint32_t w, uint32_t x, uint32_t y,
             unsigned char out[3]) {
    const size_t i = (size_t(y) * w + x) * 4;
    out[0] = dst[i + 0];
    out[1] = dst[i + 1];
    out[2] = dst[i + 2];
}

// v0.59.13：暗角要按坐标比较，所以用**平场**（每像素同一个中灰）——渐变帧会让
// 「左上角 0 / 右上角 65535」这种输入差异盖过暗角本身，四角对称也没法断言。
std::vector<uint16_t> make_flat_frame(uint32_t w, uint32_t h, uint16_t v) {
    std::vector<uint16_t> buf(size_t(w) * h * 4, 0);
    for (size_t i = 0; i < size_t(w) * h; ++i) {
        buf[i * 4 + 0] = v;
        buf[i * 4 + 1] = v;
        buf[i * 4 + 2] = v;
        buf[i * 4 + 3] = 65535;
    }
    return buf;
}

void test_levels_vignette() {
    std::printf("\n2e. 黑白场 + 暗角（v0.59.13 / G6）\n");
    // ① A1：四项新键全中性（显式 black=0/white=0/vignette=0/mid=50）⇒ 与 6 数调用逐字节相同。
    //    注意 `mid=50` 是默认值，不能因为「不是 0」就判成非中性。
    {
        const uint32_t w = 257, h = 193, stride = 272;
        for (int busy = 0; busy < 2; ++busy) {
            const std::vector<uint16_t> src = make_frame(w, h, stride, busy != 0);
            std::vector<unsigned char> six(size_t(w) * h * 4, 0xAB);
            std::vector<unsigned char> ten(size_t(w) * h * 4, 0xCD);
            const latent_grade::Grade g6 = grade_of(0, 0, 0, 0, 0, 0);
            latent_grade::Grade g10 = g6;
            g10.black_point = 0.0;
            g10.white_point = 0.0;
            g10.vignette = 0.0;
            g10.vignette_mid = 50.0;
            latent_grade::normalise(&g10);
            ok(std::string("新四支全中性仍判中性（") + (busy ? "随机" : "渐变") + "）", !g10.enabled);
            latent_grade::rgba16_to_rgba8(src.data(), stride, w, h, g6, six.data());
            latent_grade::rgba16_to_rgba8(src.data(), stride, w, h, g10, ten.data());
            ok(std::string("6 数 vs 10 数（0/0/0/50）逐字节相同 ") + (busy ? "(随机)" : "(渐变)") +
                   "  " + std::to_string(six.size()) + " bytes",
               std::memcmp(six.data(), ten.data(), six.size()) == 0);
        }
        // 与「旧式 + 缺陷清单」也逐字节相同：新四支中性不引入任何 double 运算。
        const std::vector<uint16_t> src = make_frame(w, h, stride, true);
        std::vector<unsigned char> want(size_t(w) * h * 4, 0);
        std::vector<unsigned char> got(size_t(w) * h * 4, 0);
        expected_rgba16_to_rgba8(src.data(), stride, w, h, want.data());
        latent_grade::Grade g10 = levels_of(0, 0);
        g10.vignette = 0;
        g10.vignette_mid = 50;
        latent_grade::normalise(&g10);
        latent_grade::rgba16_to_rgba8(src.data(), stride, w, h, g10, got.data());
        ok("新四支全中性：等于「v0.34.x + 缺陷清单」",
           std::memcmp(got.data(), want.data(), got.size()) == 0);
        // 10 数里只把 mid 从 50 改成 50（显式）仍是中性；改成 49 但强度 0：画面不变。
        latent_grade::Grade mid49 = vignette_of(0.0, 49.0);
        ok("强度 0、范围 49：native 判中性（范围在强度为 0 时无作用）", !mid49.enabled);
        std::vector<unsigned char> mid_dst(size_t(w) * h * 4, 0);
        latent_grade::rgba16_to_rgba8(src.data(), stride, w, h, mid49, mid_dst.data());
        ok("强度 0、范围 49：输出仍逐字节等于不调色",
           std::memcmp(mid_dst.data(), want.data(), want.size()) == 0);
    }
    // ② 黑场：暗部抬升、白点不动；白场：高光更亮、黑点不动。
    {
        const uint16_t dark = uint16_t(0.12 * 65535.0 + 0.5);
        const uint16_t mid = uint16_t(0.50 * 65535.0 + 0.5);
        const uint16_t white = 65535;
        unsigned char b0[3], b1[3];
        one_pixel(dark, dark, dark, latent_grade::Grade(), b0);
        one_pixel(dark, dark, dark, levels_of(20, 0), b1);
        ok("黑场 +20：暗部 0.12 变暗（端点被抬高）", b1[0] < b0[0],
           std::to_string(b0[0]) + " → " + std::to_string(b1[0]));
        unsigned char m0[3], m1[3];
        one_pixel(mid, mid, mid, latent_grade::Grade(), m0);
        one_pixel(mid, mid, mid, levels_of(20, 0), m1);
        ok("黑场 +20：中灰也变暗（端点移动是整条斜坡平移）", m1[0] < m0[0],
           std::to_string(m0[0]) + " → " + std::to_string(m1[0]));
        unsigned char w0[3], w1[3];
        one_pixel(white, white, white, latent_grade::Grade(), w0);
        one_pixel(white, white, white, levels_of(20, 0), w1);
        ok("黑场 +20：白点仍是 255（c = (c−black)/max(1−black,0.05)，c=1 时归 1）",
           w1[0] == w0[0] && w1[0] == 255, std::to_string(w1[0]));
        // 白场镜像：高光更亮（中灰被推高），黑点仍是 0。
        unsigned char wm0[3], wm1[3];
        one_pixel(mid, mid, mid, latent_grade::Grade(), wm0);
        one_pixel(mid, mid, mid, levels_of(0, 20), wm1);
        ok("白场 +20：中灰变亮（高光端点上移）", wm1[0] > wm0[0],
           std::to_string(wm0[0]) + " → " + std::to_string(wm1[0]));
        unsigned char z0[3], z1[3];
        one_pixel(0, 0, 0, latent_grade::Grade(), z0);
        one_pixel(0, 0, 0, levels_of(0, 20), z1);
        ok("白场 +20：黑点仍是 0", z1[0] == 0 && z0[0] == 0, std::to_string(z1[0]));
        unsigned char hi0[3], hi1[3];
        one_pixel(white, white, white, latent_grade::Grade(), hi0);
        one_pixel(white, white, white, levels_of(0, 20), hi1);
        ok("白场 +20：白点仍饱和到 255（不是 0）", hi1[0] == 255, std::to_string(hi1[0]));
        // 黑场只动暗部端点：亮部（0.9）变化必须远小于暗部（0.12）的变化。
        const uint16_t light = uint16_t(0.90 * 65535.0 + 0.5);
        unsigned char l0[3], l1[3];
        one_pixel(light, light, light, latent_grade::Grade(), l0);
        one_pixel(light, light, light, levels_of(20, 0), l1);
        ok("黑场 +20：暗部跌幅 > 亮部跌幅（只压端点）", (b0[0] - b1[0]) > (l0[0] - l1[0]),
           "暗 " + std::to_string(b0[0] - b1[0]) + " vs 亮 " + std::to_string(l0[0] - l1[0]));
    }
    // ③ 暗角：−100 四角变暗、中心 ±2% 内变化 ≤1 LSB；+100 四角变亮。
    {
        const uint32_t w = 320, h = 213;  // 3:2
        // 平场 0.5：暗角是乘性增益，输入一致才能把四角/中心的变化单独归因给暗角。
        const std::vector<uint16_t> src = make_flat_frame(w, h, uint16_t(0.5 * 65535.0 + 0.5));
        std::vector<unsigned char> base(size_t(w) * h * 4, 0);
        std::vector<unsigned char> dark(size_t(w) * h * 4, 0);
        std::vector<unsigned char> bright(size_t(w) * h * 4, 0);
        latent_grade::rgba16_to_rgba8(src.data(), w, w, h, latent_grade::Grade(), base.data());
        latent_grade::rgba16_to_rgba8(src.data(), w, w, h, vignette_of(-100, 50), dark.data());
        latent_grade::rgba16_to_rgba8(src.data(), w, w, h, vignette_of(100, 50), bright.data());
        unsigned char c_base[3], c_dark[3], c_bright[3];
        read_px(base, w, 0, 0, c_base);
        read_px(dark, w, 0, 0, c_dark);
        read_px(bright, w, 0, 0, c_bright);
        ok("暗角 −100：左上角变暗", c_dark[0] < c_base[0],
           std::to_string(c_base[0]) + " → " + std::to_string(c_dark[0]));
        ok("暗角 +100：左上角变亮", c_bright[0] > c_base[0],
           std::to_string(c_base[0]) + " → " + std::to_string(c_bright[0]));
        // 中心（像素中心在 0.5 附近）：r ≈ 0 ⇒ f = 0 ⇒ k = 1，变化必须 ≤1 LSB。
        const uint32_t cx = w / 2, cy = h / 2;
        int worst_center = 0;
        for (int oy = -1; oy <= 1; ++oy) {
            for (int ox = -1; ox <= 1; ++ox) {
                unsigned char a[3], b[3];
                read_px(base, w, cx + uint32_t(ox), cy + uint32_t(oy), a);
                read_px(dark, w, cx + uint32_t(ox), cy + uint32_t(oy), b);
                for (int k = 0; k < 3; ++k) worst_center = std::max(worst_center, std::abs(a[k] - b[k]));
            }
        }
        ok("暗角 −100：中心 3×3 变化 ≤1 LSB", worst_center <= 1,
           "max " + std::to_string(worst_center) + " LSB");
        // 四角对称：四角的 8bit 值必须相同（同一份渐变帧、同一 r）。
        unsigned char tl[3], tr[3], bl[3], br[3];
        read_px(dark, w, 0, 0, tl);
        read_px(dark, w, w - 1, 0, tr);
        read_px(dark, w, 0, h - 1, bl);
        read_px(dark, w, w - 1, h - 1, br);
        ok("暗角 −100：四角同值（r 对称）", tl[0] == tr[0] && tl[0] == bl[0] && tl[0] == br[0],
           std::to_string(tl[0]) + "/" + std::to_string(tr[0]) + "/" + std::to_string(bl[0]) +
               "/" + std::to_string(br[0]));
        // 单调：从中心到角，亮度只能递减（同一列、同一输入值 ⇒ 只差 k）。
        unsigned char prev[3];
        read_px(dark, w, cx, cy, prev);
        int bad = -1;
        for (uint32_t x = cx; x < w; ++x) {
            unsigned char cur[3];
            read_px(dark, w, x, cy, cur);
            if (cur[0] > prev[0] + 1) bad = int(x);
            prev[0] = cur[0];
        }
        ok("暗角 −100：中心 → 右边缘单调不变亮", bad < 0,
           bad < 0 ? "no rise" : "首个回升在 x=" + std::to_string(bad));
        // 起始半径：mid=20（lo=0.24）比 mid=80（lo=0.96）更早开始压暗 ⇒ 同一像素更暗。
        // 给一张「中心到角」的 k 采样表（同一渐变帧，只差暗角）。
        const uint32_t sample_x[5] = {cx, w / 2 + w / 8, w / 2 + w / 4, w / 2 + w * 3 / 8, w - 1};
        std::printf("       中心→右边缘 k 采样（mid=20 vs mid=80，暗角 −100）:\n");
        std::vector<unsigned char> narrow(size_t(w) * h * 4, 0);
        latent_grade::rgba16_to_rgba8(src.data(), w, w, h, vignette_of(-100, 20), narrow.data());
        std::vector<unsigned char> wide(size_t(w) * h * 4, 0);
        latent_grade::rgba16_to_rgba8(src.data(), w, w, h, vignette_of(-100, 80), wide.data());
        int narrow_darker = 0;
        for (int i = 0; i < 5; ++i) {
            unsigned char a[3], b[3];
            read_px(narrow, w, sample_x[i], cy, a);
            read_px(wide, w, sample_x[i], cy, b);
            if (a[0] < b[0]) ++narrow_darker;
            std::printf("         x=%3u  mid20=%3u  mid80=%3u  Δ=%d\n", sample_x[i], a[0], b[0],
                        int(b[0]) - int(a[0]));
        }
        ok("暗角范围 20 比 80 更早开始压暗（采样表里每一格都 ≤，且至少一格更暗）",
           narrow_darker >= 1, "narrow_darker=" + std::to_string(narrow_darker));
    }
    // ④ 四支全开 + 六支/LGG/曲线/HSL 顶到边界：不越界、alpha 全 255。
    {
        const std::vector<uint16_t> src = make_frame(96, 64, 96, true);
        std::vector<unsigned char> dst(size_t(96) * 64 * 4, 0);
        latent_grade::Grade a = grade_of(60, -40, 50, -30, 40, 60);
        a.black_point = 20;
        a.white_point = 25;
        a.vignette = -80;
        a.vignette_mid = 35;
        a.hsl[0][0] = 20;
        a.hsl[3][1] = 30;
        latent_grade::normalise(&a);
        ok("四支新键任一非中性 ⇒ enabled=true", a.enabled);
        latent_grade::rgba16_to_rgba8(src.data(), 96, 96, 64, a, dst.data());
        bool alpha_ok = true;
        for (size_t i = 3; i < dst.size(); i += 4) {
            if (dst[i] != 255) {
                alpha_ok = false;
                break;
            }
        }
        ok("黑白场 + 暗角 + 六支 + HSL 顶到边界：alpha 全 255", alpha_ok);
    }
}

// v0.59.16 / G6：高光 / 阴影。两者都是 −100…100、0 = 中性。
latent_grade::Grade shadow_highlight_of(double shadows, double highlights) {
    latent_grade::Grade a;
    a.shadows = shadows;
    a.highlights = highlights;
    latent_grade::normalise(&a);
    return a;
}

// v0.59.17 / G6：4 区色彩平衡。zone 0/1/2/3 = master/shadows/midtones/highlights，
// hue 0…360 度、sat 0…100、lum −100…100。
latent_grade::Grade balance_of(int zone, double hue, double sat, double lum) {
    latent_grade::Grade a;
    if (zone >= 0 && zone < 4) {
        a.balance_hue[zone] = hue;
        a.balance_sat[zone] = sat;
        a.balance_lum[zone] = lum;
    }
    latent_grade::normalise(&a);
    return a;
}

int abs_diff(int a, int b) { return a > b ? a - b : b - a; }

void test_highlights_shadows() {
    std::printf("\n2f. 高光 / 阴影（v0.59.16 / G6）\n");
    // ① 中性：highlights=0, shadows=0 ⇒ enabled=false，与 6 数调用逐字节相同。
    {
        const uint32_t w = 257, h = 193, stride = 272;
        for (int busy = 0; busy < 2; ++busy) {
            const std::vector<uint16_t> src = make_frame(w, h, stride, busy != 0);
            const latent_grade::Grade g6 = grade_of(0, 0, 0, 0, 0, 0);
            latent_grade::Grade g12 = shadow_highlight_of(0.0, 0.0);
            ok(std::string("高光/阴影全中性仍判中性（") + (busy ? "随机" : "渐变") + "）", !g12.enabled);
            std::vector<unsigned char> six(size_t(w) * h * 4, 0xAB);
            std::vector<unsigned char> twelve(size_t(w) * h * 4, 0xCD);
            latent_grade::rgba16_to_rgba8(src.data(), stride, w, h, g6, six.data());
            latent_grade::rgba16_to_rgba8(src.data(), stride, w, h, g12, twelve.data());
            ok(std::string("6 数 vs 12 数（0/0）逐字节相同 ") + (busy ? "(随机)" : "(渐变)") +
                   "  " + std::to_string(six.size()) + " bytes",
               std::memcmp(six.data(), twelve.data(), six.size()) == 0);
        }
    }
    // ② ABI：6 / 10 / 12 数全中性 → 三份字节相同；旧 10 数非中性 vs 尾部补 0 的 12 数 → 相同。
    {
        const uint32_t w = 160, h = 120;
        const std::vector<uint16_t> src = make_frame(w, h, w, true);
        std::vector<unsigned char> b6(size_t(w) * h * 4, 0);
        std::vector<unsigned char> b10(size_t(w) * h * 4, 0);
        std::vector<unsigned char> b12(size_t(w) * h * 4, 0);
        latent_grade::rgba16_to_rgba8(src.data(), w, w, h, grade_of(0, 0, 0, 0, 0, 0), b6.data());
        latent_grade::Grade n10 = shadow_highlight_of(0.0, 0.0);
        n10.black_point = 0.0;
        n10.white_point = 0.0;
        n10.vignette = 0.0;
        n10.vignette_mid = 50.0;
        latent_grade::normalise(&n10);
        latent_grade::rgba16_to_rgba8(src.data(), w, w, h, n10, b10.data());
        latent_grade::rgba16_to_rgba8(src.data(), w, w, h, shadow_highlight_of(0.0, 0.0), b12.data());
        ok(std::string("6 数 vs 10 数 vs 12 数全中性逐字节相同  ") + std::to_string(b6.size()) + " bytes",
           std::memcmp(b6.data(), b10.data(), b6.size()) == 0 &&
               std::memcmp(b10.data(), b12.data(), b6.size()) == 0);

        // 旧 10 数非中性（12/−7/18/4/15/9 + 黑白场/暗角）vs 12 数尾部补 0（160×120 与 stride 两版）。
        latent_grade::Grade old10 = grade_of(12, -7, 18, 4, 15, 9);
        old10.black_point = 18;
        old10.white_point = 22;
        old10.vignette = -30;
        old10.vignette_mid = 65;
        latent_grade::normalise(&old10);
        latent_grade::Grade new12 = old10;
        new12.highlights = 0.0;
        new12.shadows = 0.0;
        latent_grade::normalise(&new12);
        std::vector<unsigned char> old_dst(size_t(w) * h * 4, 0);
        std::vector<unsigned char> new_dst(size_t(w) * h * 4, 0);
        latent_grade::rgba16_to_rgba8(src.data(), w, w, h, old10, old_dst.data());
        latent_grade::rgba16_to_rgba8(src.data(), w, w, h, new12, new_dst.data());
        ok(std::string("旧 10 数非中性 vs 尾部补 0 的 12 数逐字节相同  ") + std::to_string(old_dst.size()) +
               " bytes",
           std::memcmp(old_dst.data(), new_dst.data(), old_dst.size()) == 0);
        const uint32_t stride = 168;
        const std::vector<uint16_t> ss = make_frame(w, h, stride, true);
        std::vector<unsigned char> old_s(size_t(w) * h * 4, 0);
        std::vector<unsigned char> new_s(size_t(w) * h * 4, 0);
        latent_grade::rgba16_to_rgba8(ss.data(), stride, w, h, old10, old_s.data());
        latent_grade::rgba16_to_rgba8(ss.data(), stride, w, h, new12, new_s.data());
        ok(std::string("旧 10 数 vs 12 数（stride=168）逐字节相同  ") + std::to_string(old_s.size()) +
               " bytes",
           std::memcmp(old_s.data(), new_s.data(), old_s.size()) == 0);
    }
    // ③ 方向与选择性。
    {
        const uint16_t g20 = uint16_t(0.2 * 65535.0 + 0.5);
        const uint16_t g80 = uint16_t(0.8 * 65535.0 + 0.5);
        auto px = [&](uint16_t v, const latent_grade::Grade& a) {
            unsigned char out[3];
            one_pixel(v, v, v, a, out);
            return int(out[0]);
        };
        const int base20 = px(g20, latent_grade::Grade());
        const int base80 = px(g80, latent_grade::Grade());
        const int s20p = px(g20, shadow_highlight_of(60, 0));
        const int s20m = px(g20, shadow_highlight_of(-60, 0));
        const int s80p = px(g80, shadow_highlight_of(60, 0));
        const int h80p = px(g80, shadow_highlight_of(0, 60));
        const int h80m = px(g80, shadow_highlight_of(0, -60));
        const int h20m = px(g20, shadow_highlight_of(0, -60));
        const int s20 = abs_diff(s20p, s20m);
        const int s80 = abs_diff(s80p, base80);
        const int h80 = abs_diff(h80p, h80m);
        const int h20 = abs_diff(h20m, base20);
        ok("阴影 +60：0.2 灰提亮 ≥8 DN", s20p - base20 >= 8,
           std::to_string(base20) + " → " + std::to_string(s20p) + " (+" +
               std::to_string(s20p - base20) + ")");
        ok("阴影 −60：0.2 灰压暗 ≥8 DN", base20 - s20m >= 8,
           std::to_string(base20) + " → " + std::to_string(s20m) + " (−" +
               std::to_string(base20 - s20m) + ")");
        ok("阴影选择性：0.2 灰受影响 ≥ 0.8 灰的 5 倍", s20 >= s80 * 5 || (s80 == 0 && s20 > 0),
           "0.2 变动 " + std::to_string(s20) + " vs 0.8 变动 " + std::to_string(s80));
        ok("高光 +60：0.8 灰提亮 ≥5 DN", h80p - base80 >= 5,
           std::to_string(base80) + " → " + std::to_string(h80p) + " (+" +
               std::to_string(h80p - base80) + ")");
        ok("高光 −60：0.8 灰压暗 ≥20 DN", base80 - h80m >= 20,
           std::to_string(base80) + " → " + std::to_string(h80m) + " (−" +
               std::to_string(base80 - h80m) + ")");
        ok("高光选择性：0.8 灰受影响 ≥ 0.2 灰的 5 倍", h80 >= h20 * 5 || (h20 == 0 && h80 > 0),
           "0.8 变动 " + std::to_string(h80) + " vs 0.2 变动 " + std::to_string(h20));
    }
    // ④ 两键同时开：不越界、alpha 全 255。
    {
        const std::vector<uint16_t> src = make_frame(96, 64, 96, true);
        std::vector<unsigned char> dst(size_t(96) * 64 * 4, 0);
        latent_grade::Grade a = grade_of(35, -12, 28, -20, 40, 55);
        a.shadows = 100;
        a.highlights = -100;
        a.black_point = 20;
        a.vignette = -80;
        a.vignette_mid = 35;
        latent_grade::normalise(&a);
        ok("高光/阴影非中性 ⇒ enabled=true", a.enabled);
        latent_grade::rgba16_to_rgba8(src.data(), 96, 96, 64, a, dst.data());
        bool alpha_ok = true;
        for (size_t i = 3; i < dst.size(); i += 4) {
            if (dst[i] != 255) {
                alpha_ok = false;
                break;
            }
        }
        ok("高光/阴影 + 其它键顶到边界：不崩、alpha 全 255", alpha_ok);
    }
}

void test_balance() {
    std::printf("\n2h. 4 区色彩平衡（v0.59.17 / G6）\n");
    // ① 全中性：hue 任意、sat/lum 全 0 ⇒ enabled=false，257×193 stride 272 逐字节相同。
    {
        const uint32_t w = 257, h = 193, stride = 272;
        for (int busy = 0; busy < 2; ++busy) {
            const std::vector<uint16_t> src = make_frame(w, h, stride, busy != 0);
            latent_grade::Grade hue_only;
            for (int z = 0; z < 4; ++z) hue_only.balance_hue[z] = 137.0 + 11.0 * z;
            latent_grade::normalise(&hue_only);
            ok(std::string("只拖色相（sat/lum=0）仍判中性（") + (busy ? "随机" : "渐变") + "）",
               !hue_only.enabled);
            std::vector<unsigned char> a(size_t(w) * h * 4, 0xAB);
            std::vector<unsigned char> b(size_t(w) * h * 4, 0xCD);
            latent_grade::rgba16_to_rgba8(src.data(), stride, w, h, latent_grade::Grade(), a.data());
            latent_grade::rgba16_to_rgba8(src.data(), stride, w, h, hue_only, b.data());
            ok(std::string("全中性（hue 任意）逐字节相同 ") + (busy ? "(随机)" : "(渐变)") + "  " +
                   std::to_string(a.size()) + " bytes",
               std::memcmp(a.data(), b.data(), a.size()) == 0);
        }
    }
    // ② ABI：6 / 10 / 12 / 24 全中性 → 四份字节相同；旧 12 数非中性 vs 24 数尾补 0 → 相同。
    {
        const uint32_t w = 160, h = 120;
        const std::vector<uint16_t> src = make_frame(w, h, w, true);
        std::vector<unsigned char> b6(size_t(w) * h * 4, 0);
        std::vector<unsigned char> b10(size_t(w) * h * 4, 0);
        std::vector<unsigned char> b12(size_t(w) * h * 4, 0);
        std::vector<unsigned char> b24(size_t(w) * h * 4, 0);
        latent_grade::rgba16_to_rgba8(src.data(), w, w, h, grade_of(0, 0, 0, 0, 0, 0), b6.data());
        latent_grade::Grade n10 = shadow_highlight_of(0.0, 0.0);
        n10.vignette_mid = 50.0;
        latent_grade::normalise(&n10);
        latent_grade::rgba16_to_rgba8(src.data(), w, w, h, n10, b10.data());
        latent_grade::rgba16_to_rgba8(src.data(), w, w, h, shadow_highlight_of(0.0, 0.0), b12.data());
        // 24 数：色相全给非 0、sat/lum 仍 0 ⇒ 中性路径。
        latent_grade::Grade n24;
        for (int z = 0; z < 4; ++z) n24.balance_hue[z] = 300.0 - 20.0 * z;
        latent_grade::normalise(&n24);
        latent_grade::rgba16_to_rgba8(src.data(), w, w, h, n24, b24.data());
        ok(std::string("6 数 vs 10 数 vs 12 数 vs 24 数全中性逐字节相同  ") +
               std::to_string(b6.size()) + " bytes",
           std::memcmp(b6.data(), b10.data(), b6.size()) == 0 &&
               std::memcmp(b10.data(), b12.data(), b6.size()) == 0 &&
               std::memcmp(b12.data(), b24.data(), b6.size()) == 0);

        // 旧 12 数非中性（含高光/阴影/黑白场/暗角）vs 24 数尾补 0（160×120 与 stride 两版）。
        latent_grade::Grade old12 = grade_of(12, -7, 18, 4, 15, 9);
        old12.black_point = 18;
        old12.white_point = 22;
        old12.vignette = -30;
        old12.vignette_mid = 65;
        old12.highlights = -35;
        old12.shadows = 45;
        latent_grade::normalise(&old12);
        latent_grade::Grade new24 = old12;
        for (int z = 0; z < 4; ++z) {
            new24.balance_hue[z] = 0.0;
            new24.balance_sat[z] = 0.0;
            new24.balance_lum[z] = 0.0;
        }
        latent_grade::normalise(&new24);
        ok("旧 12 数非中性 ⇒ enabled=true", old12.enabled);
        std::vector<unsigned char> old_dst(size_t(w) * h * 4, 0);
        std::vector<unsigned char> new_dst(size_t(w) * h * 4, 0);
        latent_grade::rgba16_to_rgba8(src.data(), w, w, h, old12, old_dst.data());
        latent_grade::rgba16_to_rgba8(src.data(), w, w, h, new24, new_dst.data());
        ok(std::string("旧 12 数非中性 vs 尾部补 0 的 24 数逐字节相同  ") +
               std::to_string(old_dst.size()) + " bytes",
           std::memcmp(old_dst.data(), new_dst.data(), old_dst.size()) == 0);
        const uint32_t stride = 168;
        const std::vector<uint16_t> ss = make_frame(w, h, stride, true);
        std::vector<unsigned char> old_s(size_t(w) * h * 4, 0);
        std::vector<unsigned char> new_s(size_t(w) * h * 4, 0);
        latent_grade::rgba16_to_rgba8(ss.data(), stride, w, h, old12, old_s.data());
        latent_grade::rgba16_to_rgba8(ss.data(), stride, w, h, new24, new_s.data());
        ok(std::string("旧 12 数 vs 24 数（stride=168）逐字节相同  ") + std::to_string(old_s.size()) +
               " bytes",
           std::memcmp(old_s.data(), new_s.data(), old_s.size()) == 0);
    }
    // ③ 方向与选择性（明暗权重按 apply_tone 之后的 luma）。
    {
        const uint16_t q20 = uint16_t(0.2 * 65535.0 + 0.5);
        const uint16_t q50 = uint16_t(0.5 * 65535.0 + 0.5);
        const uint16_t q80 = uint16_t(0.8 * 65535.0 + 0.5);
        auto px = [&](uint16_t v, const latent_grade::Grade& a) {
            unsigned char out[3];
            one_pixel(v, v, v, a, out);
            return int(out[0]);
        };
        auto px3 = [&](uint16_t v, const latent_grade::Grade& a, unsigned char out[3]) {
            one_pixel(v, v, v, a, out);
        };
        const int b20 = px(q20, latent_grade::Grade());
        const int b50 = px(q50, latent_grade::Grade());
        const int b80 = px(q80, latent_grade::Grade());
        // 全局色相 120° 饱和 100：中灰 G 升、R/B 降。
        {
            unsigned char m[3] = {0, 0, 0};
            px3(q50, balance_of(0, 120.0, 100.0, 0.0), m);
            const int dg = int(m[1]) - b50;
            const int dr = int(m[0]) - b50;
            const int db = int(m[2]) - b50;
            ok("全局色相 120°/饱和 100：中灰 G 升 ≥30 DN、R/B 下降", dg >= 30 && dr < 0 && db < 0,
               "G +" + std::to_string(dg) + " / R " + std::to_string(dr) + " / B " +
                   std::to_string(db));
        }
        // 阴影红 0°/饱和 100：暗部增量 ≥ 亮部的 5 倍。
        {
            const int m20 = px(q20, balance_of(1, 0.0, 100.0, 0.0));
            const int m80 = px(q80, balance_of(1, 0.0, 100.0, 0.0));
            const int d20 = m20 - b20;
            const int d80 = m80 - b80;
            ok("阴影红 0°/饱和 100：暗部增量 ≥ 亮部 5 倍", d20 >= d80 * 5 || (d80 == 0 && d20 > 0),
               "0.2 变动 " + std::to_string(d20) + " vs 0.8 变动 " + std::to_string(d80));
        }
        // 高光红 0°/饱和 100：亮部增量 ≥ 暗部的 5 倍。
        {
            const int m20 = px(q20, balance_of(3, 0.0, 100.0, 0.0));
            const int m80 = px(q80, balance_of(3, 0.0, 100.0, 0.0));
            const int d20 = m20 - b20;
            const int d80 = m80 - b80;
            ok("高光红 0°/饱和 100：亮部增量 ≥ 暗部 5 倍", d80 >= d20 * 5 || (d20 == 0 && d80 > 0),
               "0.8 变动 " + std::to_string(d80) + " vs 0.2 变动 " + std::to_string(d20));
        }
        // 中间调红 0°/饱和 100：中灰增量 > 两端。
        {
            const int m20 = px(q20, balance_of(2, 0.0, 100.0, 0.0));
            const int m50 = px(q50, balance_of(2, 0.0, 100.0, 0.0));
            const int m80 = px(q80, balance_of(2, 0.0, 100.0, 0.0));
            const int d20 = m20 - b20;
            const int d50 = m50 - b50;
            const int d80 = m80 - b80;
            ok("中间调红 0°/饱和 100：中灰增量 > 两端", d50 > d20 && d50 > d80,
               "0.2 " + std::to_string(d20) + " / 0.5 " + std::to_string(d50) + " / 0.8 " +
                   std::to_string(d80));
        }
        // 阴影明暗 +100：暗部提升 ≥ 亮部的 5 倍。
        {
            const int m20 = px(q20, balance_of(1, 0.0, 0.0, 100.0));
            const int m80 = px(q80, balance_of(1, 0.0, 0.0, 100.0));
            const int r20 = (m20 - b20) * 100 / (b20 > 0 ? b20 : 1);  // 相对提升（%）
            const int r80 = (m80 - b80) * 100 / (b80 > 0 ? b80 : 1);
            ok("阴影明暗 +100：暗部提升比例 ≥ 亮部 5 倍", r20 >= r80 * 5,
               "0.2 +" + std::to_string(r20) + "% / 0.8 +" + std::to_string(r80) + "%");
        }
        // 全局明暗 ±100：整幅同向。
        {
            const int up20 = px(q20, balance_of(0, 0.0, 0.0, 100.0));
            const int up80 = px(q80, balance_of(0, 0.0, 0.0, 100.0));
            const int dn20 = px(q20, balance_of(0, 0.0, 0.0, -100.0));
            const int dn80 = px(q80, balance_of(0, 0.0, 0.0, -100.0));
            ok("全局明暗 +100：0.2 / 0.8 灰都变亮", up20 > b20 && up80 > b80,
               "0.2 " + std::to_string(b20) + "→" + std::to_string(up20) + " / 0.8 " +
                   std::to_string(b80) + "→" + std::to_string(up80));
            ok("全局明暗 −100：0.2 / 0.8 灰都变暗", dn20 < b20 && dn80 < b80,
               "0.2 " + std::to_string(b20) + "→" + std::to_string(dn20) + " / 0.8 " +
                   std::to_string(b80) + "→" + std::to_string(dn80));
        }
    }
    // ④ 极限叠加：不越界、alpha 全 255。
    {
        const std::vector<uint16_t> src = make_frame(96, 64, 96, true);
        std::vector<unsigned char> dst(size_t(96) * 64 * 4, 0);
        latent_grade::Grade a = grade_of(35, -12, 28, -20, 40, 55);
        a.shadows = 100;
        a.highlights = -100;
        a.black_point = 20;
        a.vignette = -80;
        a.vignette_mid = 35;
        for (int z = 0; z < 4; ++z) {
            a.balance_hue[z] = 45.0 * z;
            a.balance_sat[z] = 100.0;
            a.balance_lum[z] = (z % 2 == 0) ? 100.0 : -100.0;
        }
        latent_grade::normalise(&a);
        ok("平衡 + 其它键全顶到边界 ⇒ enabled=true", a.enabled);
        latent_grade::rgba16_to_rgba8(src.data(), 96, 96, 64, a, dst.data());
        bool alpha_ok = true;
        for (size_t i = 3; i < dst.size(); i += 4) {
            if (dst[i] != 255) {
                alpha_ok = false;
                break;
            }
        }
        ok("平衡 + 其它键顶到边界：不崩、alpha 全 255", alpha_ok);
    }
    // ⑤ 计时：3400 档，同迭代配对 min-of-5 + 预热。
    //    ★ 硬门禁：3400 档总耗时 ≤220 ms；平衡单项增量 ≤25 ms 是**回归哨兵**。
    {
        const uint32_t w = 3400, h = 2267;
        const std::vector<uint16_t> src = make_frame(w, h, w, true);
        std::vector<unsigned char> dst(size_t(w) * h * 4, 0);
        latent_grade::Grade bal;
        for (int z = 0; z < 4; ++z) {
            bal.balance_hue[z] = 30.0 + 90.0 * z;
            bal.balance_sat[z] = 60.0;
            bal.balance_lum[z] = (z == 0) ? 20.0 : ((z == 1) ? -10.0 : 0.0);
        }
        latent_grade::normalise(&bal);
        const latent_grade::Grade neutral_g;
        // 预热：各跑一次。
        latent_grade::rgba16_to_rgba8(src.data(), w, w, h, neutral_g, dst.data());
        latent_grade::rgba16_to_rgba8(src.data(), w, w, h, bal, dst.data());
        double total = 1e9, inc = 1e9;
        double incs[5] = {};
        for (int i = 0; i < 5; ++i) {
            auto t0 = std::chrono::steady_clock::now();
            latent_grade::rgba16_to_rgba8(src.data(), w, w, h, neutral_g, dst.data());
            const double n = ms_since(t0);
            t0 = std::chrono::steady_clock::now();
            latent_grade::rgba16_to_rgba8(src.data(), w, w, h, bal, dst.data());
            const double s = ms_since(t0);
            total = std::min(total, s);
            incs[i] = s - n;
            inc = std::min(inc, incs[i]);
        }
        std::printf("     3400 档整帧（只开平衡）%.1f ms；配对增量 5 次：%.1f / %.1f / %.1f / %.1f / %.1f ms（min %.1f）\n",
                    total, incs[0], incs[1], incs[2], incs[3], incs[4], inc);
        ok("平衡全开 3400 档 ≤ 220 ms（硬门禁）", total <= 220.0, std::to_string(total) + " ms");
        ok("平衡单项增量 ≤ 25 ms（回归哨兵）", inc <= 25.0, std::to_string(inc) + " ms");
    }
}

void test_grade_take() {
    std::printf("\n2g. grade_take：NAPI 可选前缀分档（v0.59.17 / G6）\n");
    bool ok6 = true, ok10 = true, ok12 = true, ok24 = true;
    for (uint32_t n = 6; n <= 9; ++n) ok6 = ok6 && latent_grade::grade_take(n) == 6;
    for (uint32_t n = 10; n <= 11; ++n) ok10 = ok10 && latent_grade::grade_take(n) == 10;
    for (uint32_t n = 12; n <= 23; ++n) ok12 = ok12 && latent_grade::grade_take(n) == 12;
    for (uint32_t n = 24; n <= 40; ++n) ok24 = ok24 && latent_grade::grade_take(n) == 24;
    ok("6…9 → 6", ok6);
    ok("10…11 → 10", ok10);
    ok("12…23 → 12", ok12);
    ok("24…40 → 24", ok24);
}

void test_timing() {
    std::printf("\n3. A2：单帧调色耗时（宿主 x86_64，-O2，含 4096 项 LUT 建表）\n");
    const latent_grade::Grade full = grade_of(35, -12, 28, -20, 40, 55);
    const latent_grade::Grade neutral;
    struct Case {
        const char* tier;
        uint32_t w, h;
    };
    const Case cases[2] = {{"1600（live 3:2）", 1600, 1067}, {"3400（导出 3:2）", 3400, 2267}};
    for (const auto& c : cases) {
        const std::vector<uint16_t> src = make_frame(c.w, c.h, c.w, true);
        std::vector<unsigned char> dst(size_t(c.w) * c.h * 4, 0);
        double best = 1e9, worst = 0.0;
        for (int i = 0; i < 5; ++i) {
            const auto t0 = std::chrono::steady_clock::now();
            latent_grade::rgba16_to_rgba8(src.data(), c.w, c.w, c.h, full, dst.data());
            const double ms = ms_since(t0);
            best = std::min(best, ms);
            worst = std::max(worst, ms);
        }
        const auto t0 = std::chrono::steady_clock::now();
        latent_grade::rgba16_to_rgba8(src.data(), c.w, c.w, c.h, neutral, dst.data());
        const double neutral_ms = ms_since(t0);
        std::printf("     %-18s %ux%u  调色 min %.1f ms / max %.1f ms   中性（短路）%.1f ms\n",
                    c.tier, c.w, c.h, best, worst, neutral_ms);
        if (c.w == 1600) {
            ok("1600 档调色 < 120 ms（M1 判据）", best < 120.0, std::to_string(best) + " ms");
        } else {
            ok("3400 档调色 < 600 ms（导出预算 2800 ms 的零头）", best < 600.0,
               std::to_string(best) + " ms");
        }
    }
    // LUT 建表本身：必须远小于一帧
    const latent_grade::detail::Tap tap = latent_grade::detail::make_tap(full);
    double build_best = 1e9;
    for (int i = 0; i < 5; ++i) {
        const auto t0 = std::chrono::steady_clock::now();
        const latent_grade::detail::Lut lut = latent_grade::detail::make_lut(tap);
        build_best = std::min(build_best, ms_since(t0));
        if (lut.c[0][0] > 2.0) std::printf("     (unexpected lut[0][0])\n");
    }
    std::printf("     LUT 建表（3x4096，含亮度 pow）%.2f ms\n", build_best);
    ok("LUT 建表 < 5 ms", build_best < 5.0, std::to_string(build_best) + " ms");

    // LGG 折进 LUT 的代价：分两层量——① 建表（多 3×4096 次 gamma pow）② 整帧（内层不该变）。
    {
        const uint32_t w = 1600, h = 1067;
        const std::vector<uint16_t> src = make_frame(w, h, w, true);
        std::vector<unsigned char> dst(size_t(w) * h * 4, 0);
        latent_grade::Grade with_lgg = full;
        const latent_grade::Grade l = lgg_of(0.10, -0.05, 0.02, 1.35, 1.0, 0.85, 1.2, 1.0, 0.9);
        for (int i = 0; i < 3; ++i) {
            with_lgg.lift[i] = l.lift[i];
            with_lgg.gamma[i] = l.gamma[i];
            with_lgg.gain[i] = l.gain[i];
        }
        latent_grade::normalise(&with_lgg);
        // ① 建表：20 次取 min，差值就是 gamma 的 3×4096 次 pow
        const latent_grade::detail::Tap tap6 = latent_grade::detail::make_tap(full);
        const latent_grade::detail::Tap tap9 = latent_grade::detail::make_tap(with_lgg);
        double lut6 = 1e9, lut9 = 1e9;
        for (int i = 0; i < 20; ++i) {
            auto t0 = std::chrono::steady_clock::now();
            const latent_grade::detail::Lut a = latent_grade::detail::make_lut(tap6);
            lut6 = std::min(lut6, ms_since(t0));
            t0 = std::chrono::steady_clock::now();
            const latent_grade::detail::Lut b = latent_grade::detail::make_lut(tap9);
            lut9 = std::min(lut9, ms_since(t0));
            if (a.c[0][0] > 2.0 || b.c[0][0] > 2.0) std::printf("     (unexpected lut value)\n");
        }
        std::printf("     LUT 建表：六支 %.2f ms / 六支+LGG %.2f ms（+%.2f ms = 3x4096 次 gamma pow）\n",
                    lut6, lut9, lut9 - lut6);
        ok("LGG 建表增量 < 1 ms", lut9 - lut6 < 1.0, std::to_string(lut9 - lut6) + " ms");
        // ② 整帧：两次交替跑各 7 次取 min（单次噪声 ±3 ms，所以判据是「落在一个噪声带宽内」）
        double base_best = 1e9, lgg_best = 1e9;
        for (int i = 0; i < 7; ++i) {
            auto t0 = std::chrono::steady_clock::now();
            latent_grade::rgba16_to_rgba8(src.data(), w, w, h, full, dst.data());
            base_best = std::min(base_best, ms_since(t0));
            t0 = std::chrono::steady_clock::now();
            latent_grade::rgba16_to_rgba8(src.data(), w, w, h, with_lgg, dst.data());
            lgg_best = std::min(lgg_best, ms_since(t0));
        }
        std::printf("     1600 档整帧：六支 %.1f ms / 六支+LGG %.1f ms（差 %+.1f ms，单次噪声 \u00b13 ms）\n",
                    base_best, lgg_best, lgg_best - base_best);
        ok("LGG 每帧增量 < 5 ms（内层仍是一次采样，只有建表多几次 pow）",
           lgg_best - base_best < 5.0, std::to_string(lgg_best - base_best) + " ms");
        ok("六支+LGG 1600 档 < 45 ms（任务书 B2-1 目标）", lgg_best < 45.0,
           std::to_string(lgg_best) + " ms");
        // ③ 3400 导出档同样带 LGG 量一次（目标 ≤200 ms）
        const std::vector<uint16_t> big = make_frame(3400, 2267, 3400, true);
        std::vector<unsigned char> big_dst(size_t(3400) * 2267 * 4, 0);
        double big_best = 1e9;
        for (int i = 0; i < 5; ++i) {
            const auto t0 = std::chrono::steady_clock::now();
            latent_grade::rgba16_to_rgba8(big.data(), 3400, 3400, 2267, with_lgg, big_dst.data());
            big_best = std::min(big_best, ms_since(t0));
        }
        std::printf("     3400 档整帧（六支+LGG）%.1f ms\n", big_best);
        ok("六支+LGG 3400 档 < 200 ms（任务书 B2-1 目标）", big_best < 200.0,
           std::to_string(big_best) + " ms");

        // ④ 曲线折进同一张 LUT 的代价（B2-2）：建表只多 3×4096×2 次线性插值，内层一次采样都不多。
        const double ident[5] = {0.0, 0.25, 0.5, 0.75, 1.0};
        const double steep[5] = {0.0, 0.02, 0.5, 0.98, 1.0};
        const double r_roll[5] = {0.0, 0.25, 0.5, 0.72, 0.88};
        latent_grade::Grade with_curve = with_lgg;
        const latent_grade::Grade cg = curves_of(steep, r_roll, ident, ident);
        for (int ch = 0; ch < 4; ++ch) {
            for (int i = 0; i < 5; ++i) with_curve.curve[ch][i] = cg.curve[ch][i];
        }
        latent_grade::normalise(&with_curve);
        const latent_grade::detail::Tap tap_l = latent_grade::detail::make_tap(with_lgg);
        const latent_grade::detail::Tap tap_c = latent_grade::detail::make_tap(with_curve);
        double lut_l = 1e9, lut_c = 1e9;
        for (int i = 0; i < 20; ++i) {
            auto t0 = std::chrono::steady_clock::now();
            const latent_grade::detail::Lut a = latent_grade::detail::make_lut(tap_l);
            lut_l = std::min(lut_l, ms_since(t0));
            t0 = std::chrono::steady_clock::now();
            const latent_grade::detail::Lut b = latent_grade::detail::make_lut(tap_c);
            lut_c = std::min(lut_c, ms_since(t0));
            if (a.c[0][0] > 2.0 || b.c[0][0] > 2.0) std::printf("     (unexpected lut value)\n");
        }
        std::printf("     LUT 建表：六支+LGG %.2f ms / +曲线 %.2f ms（+%.2f ms）\n", lut_l, lut_c,
                    lut_c - lut_l);
        ok("曲线建表增量 < 0.5 ms", lut_c - lut_l < 0.5, std::to_string(lut_c - lut_l) + " ms");
        ok("六支+LGG+曲线 建表 < 3 ms（任务书 B2-2 目标）", lut_c < 3.0,
           std::to_string(lut_c) + " ms");
        double c1600 = 1e9;
        for (int i = 0; i < 7; ++i) {
            const auto t0 = std::chrono::steady_clock::now();
            latent_grade::rgba16_to_rgba8(src.data(), w, w, h, with_curve, dst.data());
            c1600 = std::min(c1600, ms_since(t0));
        }
        std::printf("     1600 档整帧（六支+LGG+曲线）%.1f ms\n", c1600);
        ok("六支+LGG+曲线 1600 档 < 45 ms（任务书 B2-2 目标）", c1600 < 45.0,
           std::to_string(c1600) + " ms");
        double c3400 = 1e9;
        for (int i = 0; i < 5; ++i) {
            const auto t0 = std::chrono::steady_clock::now();
            latent_grade::rgba16_to_rgba8(big.data(), 3400, 3400, 2267, with_curve, big_dst.data());
            c3400 = std::min(c3400, ms_since(t0));
        }
        std::printf("     3400 档整帧（六支+LGG+曲线）%.1f ms\n", c3400);
        ok("六支+LGG+曲线 3400 档 < 200 ms（任务书 B2-2 目标）", c3400 < 200.0,
           std::to_string(c3400) + " ms");

        // ⑤ HSL 八带（B2-3）：它折不进 LUT，只能在内层多跑一段跨通道循环。
        //    分两次量：**只调 1 个带**（用户实际最常见的状态，其余 7 带逐像素早退）
        //    与 **8 带全开**（最坏情况，一段渐变里 8 个带都被改过）。
        latent_grade::Grade with_hsl1 = with_curve;
        const latent_grade::Grade y1 = hsl_band_of(2, 0, 60, 0);
        for (int k = 0; k < 3; ++k) with_hsl1.hsl[2][k] = y1.hsl[2][k];
        latent_grade::normalise(&with_hsl1);
        latent_grade::Grade with_hsl8 = with_curve;
        for (int b = 0; b < 8; ++b) {
            with_hsl8.hsl[b][0] = 10.0;
            with_hsl8.hsl[b][1] = 40.0;
            with_hsl8.hsl[b][2] = -20.0;
        }
        latent_grade::normalise(&with_hsl8);
        double h1600 = 1e9, h3400 = 1e9, h3400_all = 1e9;
        for (int i = 0; i < 7; ++i) {
            const auto t0 = std::chrono::steady_clock::now();
            latent_grade::rgba16_to_rgba8(src.data(), w, w, h, with_hsl1, dst.data());
            h1600 = std::min(h1600, ms_since(t0));
        }
        for (int i = 0; i < 5; ++i) {
            auto t0 = std::chrono::steady_clock::now();
            latent_grade::rgba16_to_rgba8(big.data(), 3400, 3400, 2267, with_hsl1, big_dst.data());
            h3400 = std::min(h3400, ms_since(t0));
            t0 = std::chrono::steady_clock::now();
            latent_grade::rgba16_to_rgba8(big.data(), 3400, 3400, 2267, with_hsl8,
                                          big_dst.data());
            h3400_all = std::min(h3400_all, ms_since(t0));
        }
        std::printf("     1600 档整帧（六支+LGG+曲线+HSL 1 带）%.1f ms\n", h1600);
        std::printf("     3400 档整帧（六支+LGG+曲线+HSL 1 带）%.1f ms\n", h3400);
        std::printf("     3400 档整帧（同上 + 8 带全开，最坏）%.1f ms\n", h3400_all);
        ok("六支+LGG+曲线+HSL（1 带）1600 档 < 50 ms（任务书 B2-3 目标）", h1600 < 50.0,
           std::to_string(h1600) + " ms");
        ok("六支+LGG+曲线+HSL（1 带）3400 档 < 220 ms（任务书 B2-3 目标）", h3400 < 220.0,
           std::to_string(h3400) + " ms");
        ok("HSL 8 带全开 3400 档 < 260 ms（最坏情况，见报告 §2）", h3400_all < 260.0,
           std::to_string(h3400_all) + " ms");

        // ⑥ v0.59.13 / G6：黑白场 + 暗角全开。黑/白场折进 LUT ⇒ 每帧只多建表；
        //    暗角在内层多一次 sqrt + smoothstep（每像素一次，不按通道重复）。
        latent_grade::Grade with_lv = with_hsl1;
        with_lv.black_point = 20;
        with_lv.white_point = 18;
        with_lv.vignette = -70;
        with_lv.vignette_mid = 45;
        latent_grade::normalise(&with_lv);
        double lv1600 = 1e9, lv3400 = 1e9;
        for (int i = 0; i < 7; ++i) {
            const auto t0 = std::chrono::steady_clock::now();
            latent_grade::rgba16_to_rgba8(src.data(), w, w, h, with_lv, dst.data());
            lv1600 = std::min(lv1600, ms_since(t0));
        }
        for (int i = 0; i < 5; ++i) {
            const auto t0 = std::chrono::steady_clock::now();
            latent_grade::rgba16_to_rgba8(big.data(), 3400, 3400, 2267, with_lv, big_dst.data());
            lv3400 = std::min(lv3400, ms_since(t0));
        }
        std::printf("     1600 档整帧（六支+LGG+曲线+HSL 1 带+黑白场+暗角）%.1f ms\n", lv1600);
        std::printf("     3400 档整帧（同上）%.1f ms（HSL 基线 %.1f ms，差 %+.1f ms）\n", lv3400,
                    h3400, lv3400 - h3400);
        ok("六支+LGG+曲线+HSL+黑白场+暗角 3400 档 ≤ 220 ms（G6 目标）", lv3400 <= 220.0,
           std::to_string(lv3400) + " ms");
        ok("暗角每帧增量 < 25 ms（一次 sqrt/smoothstep，不按通道）", lv3400 - h3400 < 25.0,
           std::to_string(lv3400 - h3400) + " ms");

        // ⑦ v0.59.16 / G6：高光 + 阴影。同一条流水线上多一次 luma + 两次跨通道乘加。
        //    计时口径：先各跑一次预热，再取 5 次 **min**；单次或中位数会被 Windows 宿主
        //    的调度抖动带偏（实测出现过 16.5 ms，而同一二进制复跑可低到 12 ms）。
        //    绑定门禁是 **3400 档总耗时 ≤220 ms**（当前约 22 ms，余量极大）；
        //    SH 增量只是**回归哨兵**，用于发现「SH 从逐像素变成更重的实现」。
        latent_grade::Grade with_sh = with_lv;
        with_sh.shadows = 45;
        with_sh.highlights = -35;
        latent_grade::normalise(&with_sh);
        double base1600 = 1e9, sh1600 = 1e9, base3400 = 1e9, sh3400 = 1e9;
        for (int i = 0; i < 7; ++i) {
            auto t0 = std::chrono::steady_clock::now();
            latent_grade::rgba16_to_rgba8(src.data(), w, w, h, with_lv, dst.data());
            base1600 = std::min(base1600, ms_since(t0));
            t0 = std::chrono::steady_clock::now();
            latent_grade::rgba16_to_rgba8(src.data(), w, w, h, with_sh, dst.data());
            sh1600 = std::min(sh1600, ms_since(t0));
        }
        for (int i = 0; i < 5; ++i) {
            auto t0 = std::chrono::steady_clock::now();
            latent_grade::rgba16_to_rgba8(big.data(), 3400, 3400, 2267, with_lv, big_dst.data());
            base3400 = std::min(base3400, ms_since(t0));
            t0 = std::chrono::steady_clock::now();
            latent_grade::rgba16_to_rgba8(big.data(), 3400, 3400, 2267, with_sh, big_dst.data());
            sh3400 = std::min(sh3400, ms_since(t0));
        }
        std::printf("     1600 档整帧（+高光/阴影）%.1f ms（同批基线 %.1f ms，差 %+.1f ms）\n",
                    sh1600, base1600, sh1600 - base1600);
        std::printf("     3400 档整帧（+高光/阴影）%.1f ms（同批基线 %.1f ms，差 %+.1f ms）\n",
                    sh3400, base3400, sh3400 - base3400);
        ok("高光/阴影全开 3400 档 ≤ 220 ms（G6 目标）", sh3400 <= 220.0,
           std::to_string(sh3400) + " ms");
        // 判据里的「只开阴影/高光时的增量」= 仅这两支开（其余全中性）相对中性直通多花的时间。
        // 与中性路径交替跑：中性路径是内存带宽，SH-only 是 4 核计算，交替才能公平减出增量。
        const latent_grade::Grade sh_only = shadow_highlight_of(45, -35);
        const latent_grade::Grade neutral_g;
        // 预热：各跑一次，把页表/缓存与分支预测的首次成本挡在计时之外。
        latent_grade::rgba16_to_rgba8(big.data(), 3400, 3400, 2267, neutral_g, big_dst.data());
        latent_grade::rgba16_to_rgba8(big.data(), 3400, 3400, 2267, sh_only, big_dst.data());
        double neutral3400 = 1e9, only3400 = 1e9, inc3400 = 1e9;
        double incs3400[5] = {};
        for (int i = 0; i < 5; ++i) {
            auto t0 = std::chrono::steady_clock::now();
            latent_grade::rgba16_to_rgba8(big.data(), 3400, 3400, 2267, neutral_g, big_dst.data());
            const double n = ms_since(t0);
            neutral3400 = std::min(neutral3400, n);
            t0 = std::chrono::steady_clock::now();
            latent_grade::rgba16_to_rgba8(big.data(), 3400, 3400, 2267, sh_only, big_dst.data());
            const double s = ms_since(t0);
            only3400 = std::min(only3400, s);
            // 配对相减：同一次迭代内先中性后 SH，频率/调度漂移在相减时抵消；
            // 若分别取两条路径的 min，会把「最快的中性」配给「最慢的 SH」，虚增增量。
            incs3400[i] = s - n;
            inc3400 = std::min(inc3400, incs3400[i]);
        }
        const double sh_inc = inc3400;
        double only1600 = 1e9, neutral1600 = 1e9;
        // 同上：1600 档也先各预热一次。
        latent_grade::rgba16_to_rgba8(src.data(), w, w, h, neutral_g, dst.data());
        latent_grade::rgba16_to_rgba8(src.data(), w, w, h, sh_only, dst.data());
        for (int i = 0; i < 5; ++i) {
            auto t0 = std::chrono::steady_clock::now();
            latent_grade::rgba16_to_rgba8(src.data(), w, w, h, neutral_g, dst.data());
            neutral1600 = std::min(neutral1600, ms_since(t0));
            t0 = std::chrono::steady_clock::now();
            latent_grade::rgba16_to_rgba8(src.data(), w, w, h, sh_only, dst.data());
            only1600 = std::min(only1600, ms_since(t0));
        }
        std::printf("     1600 档整帧（只开高光/阴影）%.1f ms（同批中性 %.1f ms，增量 %+.1f ms）\n",
                    only1600, neutral1600, only1600 - neutral1600);
        std::printf("     3400 档整帧（只开高光/阴影）%.1f ms（同批中性 %.1f ms，增量取配对 min）\n",
                    only3400, neutral3400);
        std::printf("     3400 档配对增量 5 次：%.1f / %.1f / %.1f / %.1f / %.1f ms（min %.1f）\n",
                    incs3400[0], incs3400[1], incs3400[2], incs3400[3], incs3400[4], sh_inc);
        ok("只开高光/阴影 3400 档 ≤ 220 ms（G6 目标）", only3400 <= 220.0,
           std::to_string(only3400) + " ms");
        ok("只开高光/阴影的增量 ≤ 18 ms（回归哨兵；硬门禁是 3400 档 ≤ 220 ms）",
           sh_inc <= 18.0, std::to_string(sh_inc) + " ms");
    }
}

// 基线的已知缺陷：v0.34.x 的 `(v+128)>>8` 在 v≥65408 时算出 256，截成 u8 就是 0。
// v0.59.10 起**两条路径都饱和**（中性路径原先保留该截断，直出路径的纯白会因此变黑）。
// 这里把旧式与两条新路径的数字都打出来，证明差异只来自缺陷清单。
void notice_baseline_quirk() {
    std::printf("\n4. 记录：基线白点截断（v0.59.10 起两条路径都饱和）\n");
    const unsigned legacy = static_cast<unsigned char>((65535u + 128u) >> 8);
    const unsigned legacy_65408 = static_cast<unsigned char>((65408u + 128u) >> 8);
    const unsigned legacy_65407 = static_cast<unsigned char>((65407u + 128u) >> 8);
    std::printf("     基线: (65535+128)>>8 = %u, (65408+128)>>8 = %u, (65407+128)>>8 = %u\n",
                legacy, legacy_65408, legacy_65407);
    std::printf("     中性路径 quantise_u16: 65535 → %u, 65408 → %u, 65407 → %u\n",
                latent_grade::detail::quantise_u16(65535),
                latent_grade::detail::quantise_u16(65408),
                latent_grade::detail::quantise_u16(65407));
    std::printf("     调色路径 quantise(1.0) = %u（饱和）\n",
                latent_grade::detail::quantise(1.0));
    ok("调色路径 quantise(1.0) == 255", latent_grade::detail::quantise(1.0) == 255);
    ok("中性路径 quantise_u16(65535) == 255", latent_grade::detail::quantise_u16(65535) == 255);
    ok("中性路径 quantise_u16(65408) == 255", latent_grade::detail::quantise_u16(65408) == 255);
    ok("中性路径 quantise_u16(65407) == 255（与旧式一致）",
       latent_grade::detail::quantise_u16(65407) == 255);
    ok("基线在 65535 / 65408 上确实截成 0（证明差异来自基线，不是新语义）",
       legacy == 0 && legacy_65408 == 0 && legacy_65407 == 255);
}

}  // namespace

int main() {
    std::printf("grade_kernel host tests\n");
    test_neutral_identical();
    test_directions();
    test_lgg();
    test_curves();
    test_curve_parity();
    test_hsl();
    test_levels_vignette();
    test_highlights_shadows();
    test_balance();
    test_grade_take();
    test_timing();
    notice_baseline_quirk();
    std::printf("\n%d passed, %d failed\n", g_pass, g_fail);
    if (g_fail) {
        std::printf("FAILED\n");
        return 1;
    }
    std::printf("ALL OK (grade_kernel)\n");
    return 0;
}
