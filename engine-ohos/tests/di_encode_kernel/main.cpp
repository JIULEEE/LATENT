// 做什么：FR-15 / M5 的宿主侧验收——
//   ① 把 `src/shaders/vulkan/spk_di_encode.comp` 的算术**逐行镜像**成 C++（float），
//      和一份 double 精度的独立 Cineon 参考比同一个像素的码值（相对误差 < 1e-3）；
//   ② 用**同一份**落盘器（`app/entry/src/main/cpp/di_writer.h`）真的写出一个 16bit TIFF
//      和一个 `.cube`，再把字节读回来校验头字段与格点顺序。
// 为什么：宿主没有 Vulkan ICD（`tests/overscan_raster/run.sh`、`tests/scene_latitude_kernel`
//         都踩过），真机是唯一的 SPIR-V 执行环境；但 kernel 是纯逐像素函数，可以在这里钉住。
//         ② 的动机不同：设备掉线时没法导一张真 TIFF，而"头字段对不对"是可以在这里证明的，
//         只要测的是**生产代码**而不是测试里另抄的一份（所以写盘器被抽成了 di_writer.h）。
// 契约：kernel 与参考的**唯一**允许差异是 float vs double 与 `log(x)*log10(e)` vs `log10(x)`；
//       矩阵、参数下标、求值顺序两边必须一致，否则误差没有意义。
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iterator>
#include <string>
#include <vector>

#include "core/blob.hpp"
#include "di_writer.h"

// 峰值 RSS：FR-103 要"新旧写盘器的峰值内存各是多少"，只有进程级数字可信。
#if defined(_WIN32)
#include <windows.h>
#include <psapi.h>
#else
#include <sys/resource.h>
#endif

namespace {

// pipeline.cpp:1643 上传的 42 个 float，字段含义见 .comp 的头注释。
struct Params42 {
    float v[42];
};

struct Rgb {
    float r = 0.0f;
    float g = 0.0f;
    float b = 0.0f;
};

float spk_log10(float v) { return std::log(v) * 0.4342944819032518f; }

// `spk_di_encode.comp` 的 `main()` 逐句镜像（不含 buffer 读写与边界判断）。
Rgb kernel_encode(const Params42& p, float y0, float y1, float y2) {
    const float lift0 = std::pow(10.0f, y0 + p.v[9]);
    const float lift1 = std::pow(10.0f, y1 + p.v[10]);
    const float lift2 = std::pow(10.0f, y2 + p.v[11]);
    float px = lift0, py = lift1, pz = lift2;
    px -= p.v[40] * lift0;
    py -= p.v[40] * lift1;
    pz -= p.v[40] * lift2;

    float lx = px * p.v[0] + py * p.v[3] + pz * p.v[6];
    float ly = px * p.v[1] + py * p.v[4] + pz * p.v[7];
    float lz = px * p.v[2] + py * p.v[5] + pz * p.v[8];

    if (p.v[30] != 0.0f) {
        float m0 = p.v[12] * lx + p.v[13] * ly + p.v[14] * lz;
        float m1 = p.v[15] * lx + p.v[16] * ly + p.v[17] * lz;
        float m2 = p.v[18] * lx + p.v[19] * ly + p.v[20] * lz;
        m0 = std::pow(std::fmax(m0, 0.0f), 1.0f / 3.0f);
        m1 = std::pow(std::fmax(m1, 0.0f), 1.0f / 3.0f);
        m2 = std::pow(std::fmax(m2, 0.0f), 1.0f / 3.0f);
        const float L = 0.2104542553f * m0 + 0.7936177850f * m1 - 0.0040720468f * m2;
        float a = 1.9779984951f * m0 - 2.4285922050f * m1 + 0.4505937099f * m2;
        float b = 0.0259040371f * m0 + 0.7827717662f * m1 - 0.8086757660f * m2;
        const float C = std::sqrt(a * a + b * b);
        const float h = std::atan2(b, a) * 57.29577951308232f;
        const float d = std::fmod(h - p.v[33] + 540.0f, 360.0f) - 180.0f;
        float w = std::fabs(d) < p.v[34] ? 0.5f * (1.0f + std::cos(3.14159265358979f * d / p.v[34]))
                                        : 0.0f;
        const float g = std::fmin(
            std::fmax((C - p.v[35]) / (p.v[36] - p.v[35]), 0.0f), 1.0f);
        w *= g * g * (3.0f - 2.0f * g);
        if (w > 0.0f) {
            const float h2 = (h + w * p.v[31]) * 0.017453292519943295f;
            const float C2 = C * (1.0f + w * (p.v[32] - 1.0f));
            a = C2 * std::cos(h2);
            b = C2 * std::sin(h2);
            const float q0 = L + 0.3963377774f * a + 0.2158037573f * b;
            const float q1 = L - 0.1055613458f * a - 0.0638541728f * b;
            const float q2 = L - 0.0894841775f * a - 1.2914855480f * b;
            m0 = q0 * q0 * q0;
            m1 = q1 * q1 * q1;
            m2 = q2 * q2 * q2;
            lx = p.v[21] * m0 + p.v[22] * m1 + p.v[23] * m2;
            ly = p.v[24] * m0 + p.v[25] * m1 + p.v[26] * m2;
            lz = p.v[27] * m0 + p.v[28] * m1 + p.v[29] * m2;
        }
    }
    const float off = p.v[41];
    Rgb code;
    code.r = std::fmin(std::fmax((p.v[37] + p.v[38] * spk_log10(std::fmax(lx, 0.0f) * (1.0f - off) + off)) / p.v[39], 0.0f), 1.0f);
    code.g = std::fmin(std::fmax((p.v[37] + p.v[38] * spk_log10(std::fmax(ly, 0.0f) * (1.0f - off) + off)) / p.v[39], 0.0f), 1.0f);
    code.b = std::fmin(std::fmax((p.v[37] + p.v[38] * spk_log10(std::fmax(lz, 0.0f) * (1.0f - off) + off)) / p.v[39], 0.0f), 1.0f);
    return code;
}

// 同一套公式的 double 版，log10 用真正的 std::log10（不是 log*常数）：
// 两条路径的浮点舍入不同，这正是要钉住的那种"改 kernel 顺手改了常量"的漂移。
Rgb reference_encode(const Params42& p, float y0, float y1, float y2) {
    auto p10 = [](double v) { return std::pow(10.0, v); };
    const double L0 = p10(double(y0) + p.v[9]);
    const double L1 = p10(double(y1) + p.v[10]);
    const double L2 = p10(double(y2) + p.v[11]);
    double px = L0 - double(p.v[40]) * L0;
    double py = L1 - double(p.v[40]) * L1;
    double pz = L2 - double(p.v[40]) * L2;

    double lx = px * p.v[0] + py * p.v[3] + pz * p.v[6];
    double ly = px * p.v[1] + py * p.v[4] + pz * p.v[7];
    double lz = px * p.v[2] + py * p.v[5] + pz * p.v[8];

    if (p.v[30] != 0.0) {
        double m0 = p.v[12] * lx + p.v[13] * ly + p.v[14] * lz;
        double m1 = p.v[15] * lx + p.v[16] * ly + p.v[17] * lz;
        double m2 = p.v[18] * lx + p.v[19] * ly + p.v[20] * lz;
        m0 = std::cbrt(std::fmax(m0, 0.0));
        m1 = std::cbrt(std::fmax(m1, 0.0));
        m2 = std::cbrt(std::fmax(m2, 0.0));
        const double L = 0.2104542553 * m0 + 0.7936177850 * m1 - 0.0040720468 * m2;
        double a = 1.9779984951 * m0 - 2.4285922050 * m1 + 0.4505937099 * m2;
        double b = 0.0259040371 * m0 + 0.7827717662 * m1 - 0.8086757660 * m2;
        const double C = std::sqrt(a * a + b * b);
        const double h = std::atan2(b, a) * 57.29577951308232;
        const double d = std::fmod(h - double(p.v[33]) + 540.0, 360.0) - 180.0;
        double w = std::fabs(d) < double(p.v[34])
                       ? 0.5 * (1.0 + std::cos(3.14159265358979 * d / double(p.v[34])))
                       : 0.0;
        const double g =
            std::fmin(std::fmax((C - double(p.v[35])) / (double(p.v[36]) - double(p.v[35])), 0.0), 1.0);
        w *= g * g * (3.0 - 2.0 * g);
        if (w > 0.0) {
            const double h2 = (h + w * double(p.v[31])) * 0.017453292519943295;
            const double C2 = C * (1.0 + w * (double(p.v[32]) - 1.0));
            a = C2 * std::cos(h2);
            b = C2 * std::sin(h2);
            const double q0 = L + 0.3963377774 * a + 0.2158037573 * b;
            const double q1 = L - 0.1055613458 * a - 0.0638541728 * b;
            const double q2 = L - 0.0894841775 * a - 1.2914855480 * b;
            m0 = q0 * q0 * q0;
            m1 = q1 * q1 * q1;
            m2 = q2 * q2 * q2;
            lx = p.v[21] * m0 + p.v[22] * m1 + p.v[23] * m2;
            ly = p.v[24] * m0 + p.v[25] * m1 + p.v[26] * m2;
            lz = p.v[27] * m0 + p.v[28] * m1 + p.v[29] * m2;
        }
    }
    const double off = p.v[41];
    auto cineon = [&](double lin) {
        const double x = std::log10(std::fmax(lin, 0.0) * (1.0 - off) + off);
        return std::fmin(std::fmax((double(p.v[37]) + double(p.v[38]) * x) / double(p.v[39]), 0.0), 1.0);
    };
    Rgb code;
    code.r = static_cast<float>(cineon(lx));
    code.g = static_cast<float>(cineon(ly));
    code.b = static_cast<float>(cineon(lz));
    return code;
}

int g_failures = 0;
int g_checks = 0;

void report(const std::string& what, double worst, int n) {
    g_checks += n;
    const bool ok = worst < 1e-3;
    if (!ok) ++g_failures;
    std::printf("%s %-52s checks=%5d max_rel_err=%.3e\n", ok ? "PASS" : "FAIL", what.c_str(), n,
                worst);
}

// 相对误差的分母用 max(|ref|, 1e-6)：码值是 0..1 的 Cineon 归一化值，参考值可能正好
// 被 clamp 到 0（黑场），那时纯相对误差会除以 0，用这个地板才是"码值的 1/65535 量级"。
double rel_err(const Rgb& a, const Rgb& b) {
    double worst = 0.0;
    const float x[] = {a.r, a.g, a.b};
    const float y[] = {b.r, b.g, b.b};
    for (int i = 0; i < 3; ++i) {
        const double den = std::fmax(std::fabs(double(y[i])), 1e-6);
        worst = std::fmax(worst, std::fabs(double(x[i]) - double(y[i])) / den);
    }
    return worst;
}

// 一条按 log10 从 -4 到 +1 的扫描线：负片的动态范围就落在这里。
// 每 0.01 一档，三通道各带一点偏移，避免只测灰轴。
void sweep(const std::string& name, const Params42& p) {
    double worst = 0.0;
    int n = 0;
    for (int s = 0; s <= 500; ++s) {
        const float y = -4.0f + 0.01f * float(s);
        const Rgb a = kernel_encode(p, y, y + 0.13f, y - 0.21f);
        const Rgb b = reference_encode(p, y, y + 0.13f, y - 0.21f);
        worst = std::fmax(worst, rel_err(a, b));
        ++n;
    }
    // 饱和/黑场的 clamp 分支：0 与 1 两侧都要覆盖。
    const float edges[] = {0.0f, 1e-8f, -3.0f, 0.95f, 1.2f};
    for (int i = 0; i < 5; ++i) {
        const Rgb a = kernel_encode(p, edges[i], edges[i], edges[i]);
        const Rgb b = reference_encode(p, edges[i], edges[i], edges[i]);
        worst = std::fmax(worst, rel_err(a, b));
        ++n;
        // 灰轴：C≈0 → 蓝区补偿必须完全不动它（w=0），这是最容易写错的一支。
        const Rgb ag = kernel_encode(p, 0.4f, 0.4f, 0.4f);
        const Rgb bg = reference_encode(p, 0.4f, 0.4f, 0.4f);
        worst = std::fmax(worst, rel_err(ag, bg));
        ++n;
    }
    report(name, worst, n);
}

Params42 base_params() {
    Params42 p{};
    for (float& v : p.v) v = 0.0f;
    // 负片 → working RGB：单位阵 + 一点点串色（模拟真实 di_.matrix 的非对角项）。
    p.v[0] = 1.02f; p.v[3] = -0.01f; p.v[6] = -0.005f;
    p.v[1] = -0.004f; p.v[4] = 0.995f; p.v[7] = 0.008f;
    p.v[2] = 0.006f; p.v[5] = -0.012f; p.v[8] = 1.01f;
    p.v[9] = 0.0f; p.v[10] = 0.0f; p.v[11] = 0.0f;
    // Oklab 的 M1（linear → LMS）与其逆，值取自 Ottosson 2020。
    p.v[12] = 0.4122214708f; p.v[13] = 0.5363325363f; p.v[14] = 0.0514459929f;
    p.v[15] = 0.2119034982f; p.v[16] = 0.6806995451f; p.v[17] = 0.1073969566f;
    p.v[18] = 0.0883024619f; p.v[19] = 0.2817188376f; p.v[20] = 0.6299787005f;
    p.v[21] = 4.0767416621f; p.v[22] = -3.3077115913f; p.v[23] = 0.2309699292f;
    p.v[24] = -1.2684380046f; p.v[25] = 2.6097574011f; p.v[26] = -0.3413193965f;
    p.v[27] = -0.0041960863f; p.v[28] = -0.7034186147f; p.v[29] = 1.7076147010f;
    p.v[30] = 0.0f;
    p.v[31] = 0.0f; p.v[32] = 1.0f;
    p.v[33] = 280.0f; p.v[34] = 40.0f; p.v[35] = 0.01f; p.v[36] = 0.06f;
    p.v[37] = 685.0f; p.v[38] = 300.0f; p.v[39] = 1023.0f;
    p.v[40] = 0.0002f;
    p.v[41] = 0.0108f;
    return p;
}

// ---- ② 落盘器：真的写一个 TIFF / .cube 再读回来 ----

std::vector<unsigned char> slurp(const std::string& path) {
    std::ifstream in(path, std::ios::binary);
    return std::vector<unsigned char>((std::istreambuf_iterator<char>(in)),
                                      std::istreambuf_iterator<char>());
}

uint16_t rd16(const std::vector<unsigned char>& b, size_t o) {
    return static_cast<uint16_t>(b[o] | (b[o + 1] << 8));
}
uint32_t rd32(const std::vector<unsigned char>& b, size_t o) {
    return uint32_t(b[o]) | (uint32_t(b[o + 1]) << 8) | (uint32_t(b[o + 2]) << 16) |
           (uint32_t(b[o + 3]) << 24);
}

void tiff_test(const std::string& dir) {
    // 4x3 的合成图：三个通道各给一条已知梯度，方便回读比对与 mean 校验。
    const uint32_t w = 4, h = 3;
    std::vector<uint16_t> img(size_t(w) * h * 4, 0);
    for (uint32_t y = 0; y < h; ++y)
        for (uint32_t x = 0; x < w; ++x) {
            const size_t i = (size_t(y) * w + x) * 4;
            img[i + 0] = static_cast<uint16_t>(6086 + x * 1000);
            img[i + 1] = static_cast<uint16_t>(30000 - y * 1000);
            img[i + 2] = static_cast<uint16_t>(65535 - x * 7 - y * 11);
            img[i + 3] = 65535;
        }
    const std::string path = dir + "/di16_writer_test.tif";
    uint64_t bytes = 0;
    double mean[3] = {0.0, 0.0, 0.0};
    const bool wrote = latent_di::write_tiff16(img.data(), w, h, w, path, &bytes, mean,
                                               nullptr, latent_di::Tagging::kSrgbLegacy);
    int checks = 0, fails = 0;
    auto check = [&](bool ok, const char* what) {
        ++checks;
        if (!ok) {
            ++fails;
            std::printf("FAIL   tiff: %s\n", what);
        }
    };
    check(wrote, "write_tiff16 returned true");
    const std::vector<unsigned char> b = slurp(path);
    check(bytes == b.size(), "reported byte count matches the file");
    // 头 8 字节：'I','I',42,IFD @ 8。
    check(b.size() > 200 && b[0] == 'I' && b[1] == 'I', "II*\\0 little-endian magic");
    check(rd16(b, 2) == 42, "version word == 42");
    check(rd32(b, 4) == 8, "first IFD offset == 8");
    // 11 个 tag，必须升序且唯一（TIFF 阅读器很多靠折半查找）。
    const uint16_t nfields = rd16(b, 8);
    check(nfields == 11, "IFD has 11 fields");
    const uint16_t want[] = {256, 257, 258, 259, 262, 273, 277, 278, 279, 284, 339};
    bool ascending = true, present = true;
    for (uint16_t i = 0; i < nfields; ++i) {
        const uint16_t tag = rd16(b, 10 + size_t(i) * 12);
        if (i + 1 < nfields && tag >= rd16(b, 10 + size_t(i + 1) * 12)) ascending = false;
        if (i < 11 && tag != want[i]) present = false;
    }
    check(ascending, "tags are strictly ascending");
    check(present, "the 11 expected tags are present");
    auto find = [&](uint16_t tag, uint32_t* type, uint32_t* count, uint32_t* value) {
        for (uint16_t i = 0; i < nfields; ++i) {
            const size_t o = 10 + size_t(i) * 12;
            if (rd16(b, o) == tag) {
                *type = rd16(b, o + 2);
                *count = rd32(b, o + 4);
                *value = rd32(b, o + 8);
                return true;
            }
        }
        return false;
    };
    uint32_t type = 0, count = 0, value = 0;
    check(find(256, &type, &count, &value) && type == 4 && count == 1 && value == w, "ImageWidth");
    check(find(257, &type, &count, &value) && type == 4 && count == 1 && value == h, "ImageLength");
    // BitsPerSample 是 3 个 SHORT，不在 IFD 里，靠 offset 指出去。
    check(find(258, &type, &count, &value) && type == 3 && count == 3, "BitsPerSample is 3 x SHORT");
    const uint32_t bits_off = value;
    check(bits_off + 6 <= b.size() && rd16(b, bits_off) == 16 && rd16(b, bits_off + 2) == 16 &&
              rd16(b, bits_off + 4) == 16,
          "bitsPerSample == 16,16,16");
    check(find(259, &type, &count, &value) && value == 1, "Compression == none");
    check(find(262, &type, &count, &value) && value == 2, "photometric == RGB (2)");
    check(find(277, &type, &count, &value) && value == 3, "SamplesPerPixel == 3");
    check(find(284, &type, &count, &value) && value == 1, "PlanarConfiguration == chunky");
    check(find(339, &type, &count, &value) && type == 3 && count == 3, "SampleFormat is 3 x SHORT");
    const uint32_t fmt_off = value;
    check(fmt_off + 6 <= b.size() && rd16(b, fmt_off) == 1 && rd16(b, fmt_off + 2) == 1 &&
              rd16(b, fmt_off + 4) == 1,
          "sampleFormat == unsigned int x3");
    // 无 ICC、无 EXIF：PRD 要求 DI 不带色彩配置文件。
    uint32_t t2 = 0, c2 = 0, v2 = 0;
    check(!find(34675, &t2, &c2, &v2), "no ICC profile tag (34675)");
    check(!find(34665, &t2, &c2, &v2), "no EXIF pointer tag (34665)");
    // strip 覆盖整张图，字节数 = w*h*6。
    uint32_t soff = 0, scount = 0;
    check(find(273, &type, &count, &soff) && find(279, &type, &count, &scount) &&
              scount == w * h * 6,
          "one strip covering w*h*6 bytes");
    check(soff + scount <= b.size(), "strip fits in the file");
    // 回读像素：写进去的码值必须原样出来（无压缩、无 endian 反转）。
    bool pixels_ok = true;
    for (uint32_t y = 0; y < h; ++y)
        for (uint32_t x = 0; x < w; ++x) {
            const size_t o = soff + (size_t(y) * w + x) * 6;
            const size_t i = (size_t(y) * w + x) * 4;
            if (rd16(b, o) != img[i] || rd16(b, o + 2) != img[i + 1] || rd16(b, o + 4) != img[i + 2])
                pixels_ok = false;
        }
    check(pixels_ok, "RGB16 pixels round-trip exactly");
    check(std::fabs(mean[0] - 7586.0) < 1e-9 && std::fabs(mean[1] - 29000.0) < 1e-9,
          "mean_code is the true channel mean");
    g_checks += checks;
    if (fails > 0) ++g_failures;
    std::printf("%s %-52s checks=%5d fails=%d bytes=%llu\n", fails == 0 ? "PASS" : "FAIL",
                "16bit TIFF header (writer)", checks, fails,
                static_cast<unsigned long long>(b.size()));
}

// v0.33.0 的 DI 元数据：同一个写盘器、多传一个 `Meta`，IFD0 就要多出 10 个 tag 加一个
// Exif 子 IFD，而且**仍然按 tag 升序**；像素区一个字节都不能动。
void tiff_meta_test(const std::string& dir) {
    const uint32_t w = 4, h = 3;
    std::vector<uint16_t> img(size_t(w) * h * 4, 40000u);
    latent_di::Meta meta;
    meta.make = "LATENT";
    meta.model = "潜影";
    meta.software = "潜影 v0.33.0";
    meta.description = "胶片: Kodak Ektar 100 × 相纸: Kodak Endura Premier · 画幅: 135";
    meta.date_time = "2026:11:06 09:30:00";
    const std::string path = dir + "/di16_meta_test.tif";
    uint64_t bytes = 0;
    double mean[3] = {0.0, 0.0, 0.0};
    const bool wrote = latent_di::write_tiff16(img.data(), w, h, w, path, &bytes, mean, &meta,
                                               latent_di::Tagging::kSrgbLegacy);
    int checks = 0, fails = 0;
    auto check = [&](bool ok, const char* what) {
        ++checks;
        if (!ok) {
            ++fails;
            std::printf("FAIL   tiff-meta: %s\n", what);
        }
    };
    check(wrote, "write_tiff16(meta) returned true");
    const std::vector<unsigned char> b = slurp(path);
    check(bytes == b.size() && b.size() > 200, "byte count matches the file");
    const uint16_t nfields = rd16(b, 8);
    check(nfields == 21, "IFD has 21 fields with metadata");
    bool ascending = true;
    for (uint16_t i = 0; i + 1 < nfields; ++i)
        if (rd16(b, 10 + size_t(i) * 12) >= rd16(b, 10 + size_t(i + 1) * 12)) ascending = false;
    check(ascending, "the 21 tags are still strictly ascending");
    auto find = [&](uint16_t tag, uint32_t* type, uint32_t* count, uint32_t* value) {
        for (uint16_t i = 0; i < nfields; ++i) {
            const size_t o = 10 + size_t(i) * 12;
            if (rd16(b, o) == tag) {
                *type = rd16(b, o + 2);
                *count = rd32(b, o + 4);
                *value = rd32(b, o + 8);
                return true;
            }
        }
        return false;
    };
    auto text_at = [&](uint32_t off, uint32_t len) {
        std::string s;
        for (uint32_t i = 0; i < len && off + i < b.size(); ++i) {
            if (b[off + i] == 0) break;
            s.push_back(static_cast<char>(b[off + i]));
        }
        return s;
    };
    uint32_t type = 0, count = 0, value = 0;
    check(find(270, &type, &count, &value) && type == 2 &&
              text_at(value, count).find("Ektar 100") != std::string::npos,
          "ImageDescription carries the film line");
    check(find(271, &type, &count, &value) && type == 2 && text_at(value, count) == "LATENT",
          "Make == LATENT");
    check(find(272, &type, &count, &value) && count == uint32_t(std::string("潜影").size()) + 1u,
          "Model is the UTF-8 brand string");
    check(find(274, &type, &count, &value) && value == 1, "Orientation == 1");
    check(find(282, &type, &count, &value) && type == 5 && count == 1, "XResolution is RATIONAL");
    const uint32_t xres_off = value;
    check(xres_off + 8 <= b.size() && rd32(b, xres_off) == 72 && rd32(b, xres_off + 4) == 1,
          "XResolution == 72/1");
    check(find(283, &type, &count, &value) && type == 5, "YResolution is RATIONAL");
    check(find(296, &type, &count, &value) && value == 2, "ResolutionUnit == inch");
    check(find(305, &type, &count, &value) && text_at(value, count).rfind("潜影 v", 0) == 0,
          "Software starts with the brand");
    check(find(306, &type, &count, &value) && text_at(value, count) == meta.date_time,
          "DateTime round-trips");
    // Sprint C1-b 最小用例：四个 ASCII tag（Make/Model/Software/DateTime）同时可读回，
    // 类型必须是 ASCII(2)、长度 ≥1、内容非空——这是 EXIF 读写链路的底线。
    {
        const uint32_t ascii_tags[4] = {271, 272, 305, 306};
        const char* ascii_names[4] = {"Make", "Model", "Software", "DateTime"};
        for (int k = 0; k < 4; ++k) {
            const bool present = find(ascii_tags[k], &type, &count, &value);
            const std::string text = present ? text_at(value, count) : std::string();
            const std::string label = std::string("ASCII tag ") + ascii_names[k] + " readable";
            check(present && type == 2 && count >= 1 && !text.empty(), label.c_str());
        }
    }
    // Exif 子 IFD：2 个条目，36867 指向上面的 DateTime 串，40961 == 1。
    check(find(34665, &type, &count, &value) && type == 4, "ExifIFDPointer present");
    const uint32_t sub = value;
    check(sub + 2 + 2 * 12 + 4 <= b.size() && rd16(b, sub) == 2, "Exif sub-IFD has 2 entries");
    check(rd16(b, sub + 2) == 36867 && rd16(b, sub + 4) == 2 &&
              text_at(rd32(b, sub + 10), 19) == meta.date_time,
          "DateTimeOriginal points at the same string");
    check(rd16(b, sub + 14) == 40961 && rd16(b, sub + 16) == 3 && rd32(b, sub + 22) == 1,
          "ColorSpace == 1 (sRGB)");
    // 像素区仍在 StripOffsets 处、长度 w*h*6。
    uint32_t soff = 0, scount = 0;
    check(find(273, &type, &count, &soff) && find(279, &type, &count, &scount) &&
              scount == w * h * 6 && soff + scount == b.size(),
          "pixel strip still covers the whole file tail");
    g_checks += checks;
    if (fails > 0) ++g_failures;
    std::printf("%s %-52s checks=%5d fails=%d bytes=%llu\n", fails == 0 ? "PASS" : "FAIL",
                "16bit TIFF EXIF tags (v0.33.0)", checks, fails,
                static_cast<unsigned long long>(b.size()));
}

// v0.49.0 / 源图 EXIF 保留：TIFF 分支补 33434/33437/34855/37386/42036。
// 没有这些值时仍走旧的 2 条目子 IFD（上面 tiff_meta_test 的断言不变）。
void tiff_source_exif_test(const std::string& dir) {
    const uint32_t w = 4, h = 3;
    std::vector<uint16_t> img(size_t(w) * h * 4, 40000u);
    latent_di::Meta meta;
    meta.make = "FUJIFILM";
    meta.model = "X-T5";
    meta.software = "LATENT 0.48";
    meta.description = "胶片: Kodak Ektar 100";
    meta.date_time = "2026:11:08 19:20:30";
    meta.exposure_time = "1/250";
    meta.f_number = "1.8";
    meta.iso = "400";
    meta.focal_length = "35";
    meta.lens_model = "XF 35mmF1.4 R";
    const std::string path = dir + "/di16_source_exif_test.tif";
    uint64_t bytes = 0;
    double mean[3] = {0.0, 0.0, 0.0};
    const bool wrote = latent_di::write_tiff16(img.data(), w, h, w, path, &bytes, mean, &meta,
                                               latent_di::Tagging::kLinearDi);
    int checks = 0, fails = 0;
    auto check = [&](bool ok, const char* what) {
        ++checks;
        if (!ok) {
            ++fails;
            std::printf("FAIL   tiff-source-exif: %s\n", what);
        }
    };
    check(wrote, "write_tiff16(source EXIF) returned true");
    const std::vector<unsigned char> b = slurp(path);
    check(bytes == b.size(), "byte count matches the file");
    const uint16_t nfields = rd16(b, 8);
    check(nfields == 22, "IFD still has 22 fields (21 + linear TransferFunction)");
    auto find = [&](uint16_t tag, uint32_t* type, uint32_t* count, uint32_t* value) {
        for (uint16_t i = 0; i < nfields; ++i) {
            const size_t o = 10 + size_t(i) * 12;
            if (rd16(b, o) == tag) {
                *type = rd16(b, o + 2);
                *count = rd32(b, o + 4);
                *value = rd32(b, o + 8);
                return true;
            }
        }
        return false;
    };
    auto text_at = [&](uint32_t off, uint32_t len) {
        std::string s;
        for (uint32_t i = 0; i < len && off + i < b.size(); ++i) {
            if (b[off + i] == 0) break;
            s.push_back(static_cast<char>(b[off + i]));
        }
        return s;
    };
    uint32_t type = 0, count = 0, value = 0;
    check(find(271, &type, &count, &value) && text_at(value, count) == "FUJIFILM",
          "Make == FUJIFILM");
    check(find(272, &type, &count, &value) && text_at(value, count) == "X-T5",
          "Model == X-T5");
    check(find(34665, &type, &count, &value) && type == 4, "ExifIFDPointer present");
    const uint32_t sub = value;
    check(sub + 2 + 7 * 12 + 4 <= b.size() && rd16(b, sub) == 7,
          "Exif sub-IFD has 7 entries");
    auto sub_find = [&](uint16_t tag, uint32_t* type, uint32_t* count, uint32_t* value) {
        const uint16_t n = rd16(b, sub);
        for (uint16_t i = 0; i < n; ++i) {
            const size_t o = sub + 2 + size_t(i) * 12;
            if (rd16(b, o) == tag) {
                *type = rd16(b, o + 2);
                *count = rd32(b, o + 4);
                *value = rd32(b, o + 8);
                return true;
            }
        }
        return false;
    };
    check(sub_find(33434, &type, &count, &value) && type == 5 && count == 1 &&
              rd32(b, value) == 1 && rd32(b, value + 4) == 250,
          "ExposureTime == 1/250 (RATIONAL)");
    check(sub_find(33437, &type, &count, &value) && type == 5 && count == 1 &&
              rd32(b, value) == 18 && rd32(b, value + 4) == 10,
          "FNumber == 18/10 (RATIONAL)");
    check(sub_find(34855, &type, &count, &value) && type == 3 && count == 1 && value == 400,
          "ISOSpeedRatings == 400 (SHORT)");
    check(sub_find(36867, &type, &count, &value) && text_at(value, count) == meta.date_time,
          "DateTimeOriginal round-trips");
    check(sub_find(37386, &type, &count, &value) && type == 5 && count == 1 &&
              rd32(b, value) == 35 && rd32(b, value + 4) == 1,
          "FocalLength == 35/1 (RATIONAL)");
    check(sub_find(42036, &type, &count, &value) && type == 2 &&
              text_at(value, count) == "XF 35mmF1.4 R",
          "LensModel round-trips (ASCII)");
    check(sub_find(40961, &type, &count, &value) && value == 0xFFFFu,
          "ColorSpace == uncalibrated for linear DI");
    g_checks += checks;
    if (fails > 0) ++g_failures;
    std::printf("%s %-52s checks=%5d fails=%d bytes=%llu\n", fails == 0 ? "PASS" : "FAIL",
                "16bit TIFF source EXIF tags (v0.49.0)", checks, fails,
                static_cast<unsigned long long>(b.size()));
}

// ---- ③ v0.34.4 / FR-103：线性 DI 的语义标签 + 流式写的逐字节回归 ------------------
//
// 两件事在这里钉死：
//   ① `Tagging::kLinearDi`（生产默认）必须写 PhotometricInterpretation=RGB(2) +
//      TransferFunction(301)=1(identity) + Exif ColorSpace(40961)=0xFFFF；
//      `kSrgbLegacy` 必须仍是 v0.33.0 的字节（无 301、ColorSpace=1）。
//   ② 流式写（header 落盘 + 逐行 append）与 v0.33.0 的"整张 vector"实现，对同一帧输入
//      必须**逐字节**相同。所以这里内联一份旧实现当基准，比 sha256 而不是"看起来一样"。

// FIPS 180-4 的最小实现：只为了给新旧字节留一个可复现的指纹（SHA-256）。
struct Sha256 {
    uint32_t h[8] = {0x6a09e667u, 0xbb67ae85u, 0x3c6ef372u, 0xa54ff53au,
                     0x510e527fu, 0x9b05688cu, 0x1f83d9abu, 0x5be0cd19u};

    static uint32_t ror(uint32_t x, int n) { return (x >> n) | (x << (32 - n)); }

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
        for (int i = 0; i < 16; ++i)
            w[i] = (uint32_t(p[i * 4]) << 24) | (uint32_t(p[i * 4 + 1]) << 16) |
                   (uint32_t(p[i * 4 + 2]) << 8) | uint32_t(p[i * 4 + 3]);
        for (int i = 16; i < 64; ++i) {
            const uint32_t s0 = ror(w[i - 15], 7) ^ ror(w[i - 15], 18) ^ (w[i - 15] >> 3);
            const uint32_t s1 = ror(w[i - 2], 17) ^ ror(w[i - 2], 19) ^ (w[i - 2] >> 10);
            w[i] = w[i - 16] + s0 + w[i - 7] + s1;
        }
        uint32_t a = h[0], b = h[1], c = h[2], d = h[3];
        uint32_t e = h[4], f = h[5], g = h[6], hh = h[7];
        for (int i = 0; i < 64; ++i) {
            const uint32_t s1 = ror(e, 6) ^ ror(e, 11) ^ ror(e, 25);
            const uint32_t ch = (e & f) ^ (~e & g);
            const uint32_t t1 = hh + s1 + ch + k[i] + w[i];
            const uint32_t s0 = ror(a, 2) ^ ror(a, 13) ^ ror(a, 22);
            const uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
            const uint32_t t2 = s0 + maj;
            hh = g; g = f; f = e; e = d + t1;
            d = c; c = b; b = a; a = t1 + t2;
        }
        h[0] += a; h[1] += b; h[2] += c; h[3] += d;
        h[4] += e; h[5] += f; h[6] += g; h[7] += hh;
    }

    std::string hex(const std::vector<unsigned char>& msg) {
        std::vector<unsigned char> m = msg;
        const uint64_t bits = uint64_t(msg.size()) * 8u;
        m.push_back(0x80);
        while (m.size() % 64 != 56) m.push_back(0);
        for (int i = 7; i >= 0; --i)
            m.push_back(static_cast<unsigned char>((bits >> (i * 8)) & 0xFFu));
        for (size_t o = 0; o + 64 <= m.size(); o += 64) block(m.data() + o);
        char out[65];
        for (int i = 0; i < 8; ++i) std::snprintf(out + i * 8, 9, "%08x", h[i]);
        out[64] = '\0';
        return std::string(out);
    }
};

// v0.33.0 的写盘器原文（整张进 `std::vector` + 逐字节 push_back）。只作为“逐字节相同”
// 的基准，不参与生产；任何格式改动都必须让这两个实现的输出**一起**变。
bool legacy_v0330_write_tiff16(const uint16_t* rgba16, uint32_t w, uint32_t h,
                              uint32_t row_stride_px, const std::string& path,
                              uint64_t* out_bytes, double mean_code[3],
                              const latent_di::Meta* meta = nullptr) {
    if (rgba16 == nullptr || w == 0 || h == 0) return false;
    const uint32_t stride = row_stride_px > 0 ? row_stride_px : w;
    const uint64_t pixels = uint64_t(w) * h;
    if (pixels > (uint64_t(0xFFFFFFFFu) - 4096u) / 6u) return false;
    const uint32_t image_bytes = uint32_t(pixels * 6u);

    const bool has_meta = meta != nullptr;
    const uint16_t kFields = has_meta ? 21 : 11;
    const uint32_t value_base = 8u + 2u + uint32_t(kFields) * 12u + 4u;

    std::vector<unsigned char> vals;
    auto vput16 = [&vals](uint16_t v) {
        vals.push_back(static_cast<unsigned char>(v & 0xFF));
        vals.push_back(static_cast<unsigned char>(v >> 8));
    };
    auto vput32 = [&vals](uint32_t v) {
        vals.push_back(static_cast<unsigned char>(v & 0xFF));
        vals.push_back(static_cast<unsigned char>((v >> 8) & 0xFF));
        vals.push_back(static_cast<unsigned char>((v >> 16) & 0xFF));
        vals.push_back(static_cast<unsigned char>((v >> 24) & 0xFF));
    };
    auto vput_ascii = [&vals](const std::string& s) {
        for (char c : s) vals.push_back(static_cast<unsigned char>(c));
        vals.push_back(0);
        if (vals.size() % 2u != 0u) vals.push_back(0);
    };

    const uint32_t bits_offset = value_base + uint32_t(vals.size());
    for (int i = 0; i < 3; ++i) vput16(16);
    const uint32_t format_offset = value_base + uint32_t(vals.size());
    for (int i = 0; i < 3; ++i) vput16(1);

    uint32_t xres_offset = 0;
    uint32_t yres_offset = 0;
    uint32_t make_offset = 0, model_offset = 0, software_offset = 0;
    uint32_t datetime_offset = 0, desc_offset = 0, exif_ifd_offset = 0;
    if (has_meta) {
        xres_offset = value_base + uint32_t(vals.size());
        vput32(72); vput32(1);
        yres_offset = value_base + uint32_t(vals.size());
        vput32(72); vput32(1);
        make_offset = value_base + uint32_t(vals.size());       vput_ascii(meta->make);
        model_offset = value_base + uint32_t(vals.size());      vput_ascii(meta->model);
        software_offset = value_base + uint32_t(vals.size());   vput_ascii(meta->software);
        datetime_offset = value_base + uint32_t(vals.size());   vput_ascii(meta->date_time);
        desc_offset = value_base + uint32_t(vals.size());       vput_ascii(meta->description);

        exif_ifd_offset = value_base + uint32_t(vals.size());
        vput16(2);
        vput16(36867); vput16(2); vput32(uint32_t(meta->date_time.size()) + 1u);
        vput32(datetime_offset);
        vput16(40961); vput16(3); vput32(1); vput32(1);
        vput32(0);
    }
    const uint32_t data_offset = (value_base + uint32_t(vals.size()) + 1u) & ~1u;

    std::vector<unsigned char> out;
    out.reserve(size_t(data_offset) + image_bytes);
    auto put16 = [&out](uint16_t v) {
        out.push_back(static_cast<unsigned char>(v & 0xFF));
        out.push_back(static_cast<unsigned char>(v >> 8));
    };
    auto put32 = [&out](uint32_t v) {
        out.push_back(static_cast<unsigned char>(v & 0xFF));
        out.push_back(static_cast<unsigned char>((v >> 8) & 0xFF));
        out.push_back(static_cast<unsigned char>((v >> 16) & 0xFF));
        out.push_back(static_cast<unsigned char>((v >> 24) & 0xFF));
    };
    auto field = [&](uint16_t tag, uint16_t type, uint32_t count, uint32_t value) {
        put16(tag);
        put16(type);
        put32(count);
        put32(value);
    };

    out.push_back('I');
    out.push_back('I');
    put16(42);
    put32(8);
    put16(kFields);
    field(256, 4, 1, w);
    field(257, 4, 1, h);
    field(258, 3, 3, bits_offset);
    field(259, 3, 1, 1);
    field(262, 3, 1, 2);
    if (has_meta) {
        field(270, 2, uint32_t(meta->description.size()) + 1u, desc_offset);
        field(271, 2, uint32_t(meta->make.size()) + 1u, make_offset);
        field(272, 2, uint32_t(meta->model.size()) + 1u, model_offset);
    }
    field(273, 4, 1, data_offset);
    if (has_meta) field(274, 3, 1, 1);
    field(277, 3, 1, 3);
    field(278, 4, 1, h);
    field(279, 4, 1, image_bytes);
    if (has_meta) {
        field(282, 5, 1, xres_offset);
        field(283, 5, 1, yres_offset);
    }
    field(284, 3, 1, 1);
    if (has_meta) {
        field(296, 3, 1, 2);
        field(305, 2, uint32_t(meta->software.size()) + 1u, software_offset);
        field(306, 2, uint32_t(meta->date_time.size()) + 1u, datetime_offset);
    }
    field(339, 3, 3, format_offset);
    if (has_meta) field(34665, 4, 1, exif_ifd_offset);
    put32(0);
    for (unsigned char c : vals) out.push_back(c);
    while (out.size() < data_offset) out.push_back(0);

    double sum[3] = {0.0, 0.0, 0.0};
    for (uint32_t y = 0; y < h; ++y) {
        const uint16_t* row = rgba16 + size_t(y) * stride * 4;
        for (uint32_t x = 0; x < w; ++x) {
            for (int c = 0; c < 3; ++c) {
                const uint16_t v = row[x * 4 + size_t(c)];
                sum[c] += double(v);
                put16(v);
            }
        }
    }
    for (int c = 0; c < 3; ++c) mean_code[c] = pixels ? sum[c] / double(pixels) : 0.0;

    std::ofstream file(path, std::ios::binary | std::ios::trunc);
    if (!file) return false;
    file.write(reinterpret_cast<const char*>(out.data()), std::streamsize(out.size()));
    file.close();
    if (!file) return false;
    if (out_bytes) *out_bytes = out.size();
    return true;
}

// 峰值 RSS（MB）：Windows 读 PeakWorkingSetSize，其余读 ru_maxrss。
double peak_rss_mb() {
#if defined(_WIN32)
    PROCESS_MEMORY_COUNTERS pmc{};
    if (GetProcessMemoryInfo(GetCurrentProcess(), &pmc, sizeof pmc))
        return double(pmc.PeakWorkingSetSize) / (1024.0 * 1024.0);
    return 0.0;
#else
    struct rusage ru {};
    if (getrusage(RUSAGE_SELF, &ru) == 0) return double(ru.ru_maxrss) / 1024.0;
    return 0.0;
#endif
}

// 子进程模式：`--write-rss <old|new> <dir> <w> <h>`。新旧两个写法各起一个进程，
// 这样"峰值"不会被前一个实现抬高。
int write_rss_child(const char* mode, const std::string& dir, uint32_t w, uint32_t h) {
    std::vector<uint16_t> img(size_t(w) * h * 4);
    uint32_t seed = 0x9e3779b9u;
    for (size_t i = 0; i < img.size(); ++i) {
        seed = seed * 1664525u + 1013904223u;
        img[i] = static_cast<uint16_t>((seed >> 16) & 0xFFFFu);
    }
    double mean[3] = {0.0, 0.0, 0.0};
    uint64_t bytes = 0;
    const std::string path = dir + "/di_rss_" + mode + ".tif";
    bool ok = false;
    if (std::strcmp(mode, "old") == 0) {
        ok = legacy_v0330_write_tiff16(img.data(), w, h, w, path, &bytes, mean);
    } else {
        ok = latent_di::write_tiff16(img.data(), w, h, w, path, &bytes, mean, nullptr,
                                     latent_di::Tagging::kSrgbLegacy);
    }
    const double peak = peak_rss_mb();
    std::printf("RSS ok=%d mode=%s peak_mb=%.1f bytes=%llu px=%llu\n", ok ? 1 : 0, mode, peak,
                static_cast<unsigned long long>(bytes),
                static_cast<unsigned long long>(uint64_t(w) * h));
    return ok ? 0 : 1;
}

// 子进程的 RSS 报告由 `run.sh` 收好（这里只用 system() 起进程的话，MSYS 的 `/d/...`
// 路径在 cmd.exe 里是非法语法，所以子进程改由 bash 起）。这里只负责读回两条。
bool read_rss_report(const std::string& path, double* peak_mb, uint64_t* bytes) {
    std::ifstream in(path);
    if (!in) return false;
    const std::string text((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
    const size_t ok_at = text.find("RSS ok=");
    const size_t at = text.find("peak_mb=");
    const size_t by = text.find("bytes=");
    if (ok_at == std::string::npos || at == std::string::npos || by == std::string::npos) return false;
    *peak_mb = std::atof(text.c_str() + at + 8);
    *bytes = std::strtoull(text.c_str() + by + 6, nullptr, 10);
    return text.compare(ok_at, 8, "RSS ok=1") == 0 && *peak_mb > 0.0;
}

// ① 线性 DI 的标签（FR-103）；② 新旧写盘器逐字节相同。
void tiff_linear_semantics_test(const std::string& dir) {
    int checks = 0, fails = 0;
    auto check = [&](bool ok, const std::string& what) {
        ++checks;
        if (!ok) {
            ++fails;
            std::printf("FAIL   %s\n", what.c_str());
        }
    };
    auto tag_seq = [](const std::vector<unsigned char>& b) {
        std::vector<uint16_t> tags;
        const uint16_t n = rd16(b, 8);
        for (uint16_t i = 0; i < n; ++i) tags.push_back(rd16(b, 10 + size_t(i) * 12));
        return tags;
    };
    auto find = [](const std::vector<unsigned char>& b, uint16_t want, uint16_t* type,
                   uint32_t* count, uint32_t* value) {
        const uint16_t n = rd16(b, 8);
        for (uint16_t i = 0; i < n; ++i) {
            const size_t e = 10 + size_t(i) * 12;
            if (rd16(b, e) == want) {
                if (type) *type = rd16(b, e + 2);
                if (count) *count = rd32(b, e + 4);
                if (value) *value = rd32(b, e + 8);
                return true;
            }
        }
        return false;
    };

    const uint32_t w = 4, h = 3;
    std::vector<uint16_t> img(size_t(w) * h * 4, 20000u);
    for (uint32_t y = 0; y < h; ++y)
        for (uint32_t x = 0; x < w; ++x) {
            uint16_t* px = img.data() + (size_t(y) * w + x) * 4;
            px[0] = static_cast<uint16_t>(x * 1000u);
            px[1] = static_cast<uint16_t>(y * 8000u);
            px[2] = 6086u;  // film base / code 95
        }

    // ---- ① 不带 meta 的线性 DI ----
    {
        double mean[3] = {0.0, 0.0, 0.0};
        uint64_t bytes = 0;
        const std::string path = dir + "/di16_linear_nometa.tif";
        const bool wrote = latent_di::write_tiff16(img.data(), w, h, w, path, &bytes, mean);
        const std::vector<unsigned char> b = slurp(path);
        check(wrote && bytes == b.size(), "linear DI written (bytes match)");
        check(b.size() == 170u + size_t(w) * h * 6u,
              "12 fields => 170-byte header (158 + 12 value bytes) + pixels");
        check(rd16(b, 8) == 12, "IFD has 12 fields (11 + TransferFunction)");
        const std::vector<uint16_t> tags = tag_seq(b);
        bool ascending = true;
        for (size_t i = 1; i < tags.size(); ++i)
            if (tags[i] <= tags[i - 1]) ascending = false;
        check(ascending, "linear tags are strictly ascending");
        uint16_t type = 0;
        uint32_t count = 0, value = 0;
        check(find(b, 262, &type, &count, &value) && value == 2,
              "PhotometricInterpretation == RGB (2)");
        check(find(b, 301, &type, &count, &value) && type == 3 && count == 1 && value == 1,
              "TransferFunction(301) == 1 (identity) => linear");
        check(!find(b, 34675, &type, &count, &value), "still no ICC tag (34675)");
        check(!find(b, 34665, &type, &count, &value), "no Exif IFD without meta");
        std::printf("==> 线性 DI（无 meta，%llu B）前 96 字节：\n",
                    static_cast<unsigned long long>(b.size()));
        for (size_t i = 0; i < 96 && i < b.size(); i += 16) {
            std::printf("     %04zu:", i);
            for (size_t j = i; j < i + 16 && j < b.size(); ++j) std::printf(" %02x", b[j]);
            std::printf("\n");
        }
    }

    // ---- ② 带 meta 的线性 DI：Exif ColorSpace 必须是 0xFFFF ----
    {
        latent_di::Meta meta;
        meta.make = "LATENT";
        meta.model = "潜影";
        meta.software = "潜影 v0.34.4";
        meta.description = "胶片: Kodak Ektar 100";
        meta.date_time = "2026:11:06 09:30:00";
        double mean[3] = {0.0, 0.0, 0.0};
        uint64_t bytes = 0;
        const std::string path = dir + "/di16_linear_meta.tif";
        const bool wrote =
            latent_di::write_tiff16(img.data(), w, h, w, path, &bytes, mean, &meta);
        const std::vector<unsigned char> b = slurp(path);
        check(wrote && bytes == b.size(), "linear DI with meta written");
        check(rd16(b, 8) == 22, "IFD has 22 fields (21 + TransferFunction)");
        uint16_t type = 0;
        uint32_t count = 0, value = 0;
        check(find(b, 301, &type, &count, &value) && value == 1, "meta variant keeps 301 == 1");
        check(find(b, 34665, &type, &count, &value) && type == 4, "ExifIFDPointer present");
        const uint32_t sub = value;
        check(sub + 2 + 2 * 12 + 4 <= b.size() && rd16(b, sub) == 2, "Exif sub-IFD has 2 entries");
        check(rd16(b, sub + 14) == 40961 && rd32(b, sub + 22) == 0xFFFFu,
              "Exif ColorSpace == 0xFFFF (uncalibrated) for linear DI");
    }

    // ---- ③ 新旧写盘器逐字节相同（512x256 真实条带）----
    const uint32_t fw = 512, fh = 256;
    std::vector<uint16_t> frame(size_t(fw) * fh * 4);
    uint32_t seed = 0x12345678u;
    for (size_t i = 0; i < frame.size(); ++i) {
        seed = seed * 1664525u + 1013904223u;
        frame[i] = static_cast<uint16_t>((seed >> 16) & 0xFFFFu);
    }
    for (int variant = 0; variant < 2; ++variant) {
        latent_di::Meta meta;
        meta.make = "LATENT";
        meta.model = "潜影";
        meta.software = "潜影 v0.34.4";
        meta.description = "胶片: Kodak Portra 400 × 相纸: Kodak Endura Premier";
        meta.date_time = "2026:11:06 13:05:00";
        const latent_di::Meta* use = variant == 0 ? nullptr : &meta;
        double mean_old[3] = {0.0, 0.0, 0.0}, mean_new[3] = {0.0, 0.0, 0.0};
        uint64_t bytes_old = 0, bytes_new = 0;
        const std::string p_old = dir + "/di16_ref_v0330.tif";
        const std::string p_new = dir + "/di16_stream.tif";
        const bool ok_old =
            legacy_v0330_write_tiff16(frame.data(), fw, fh, fw, p_old, &bytes_old, mean_old, use);
        const bool ok_new = latent_di::write_tiff16(frame.data(), fw, fh, fw, p_new, &bytes_new,
                                                    mean_new, use,
                                                    latent_di::Tagging::kSrgbLegacy);
        const std::vector<unsigned char> b_old = slurp(p_old);
        const std::vector<unsigned char> b_new = slurp(p_new);
        const std::string name = variant == 0 ? "no meta" : "with meta";
        check(ok_old && ok_new, std::string("both writers succeeded (") + name + ")");
        check(bytes_old == bytes_new && b_old.size() == b_new.size(),
              std::string("byte counts agree (") + name + ")");
        check(b_old == b_new, std::string("byte-for-byte identical (") + name + ")");
        check(std::memcmp(mean_old, mean_new, sizeof mean_old) == 0,
              std::string("mean_code agrees (") + name + ")");
        Sha256 h1, h2;
        const std::string s_old = h1.hex(b_old);
        const std::string s_new = h2.hex(b_new);
        check(s_old == s_new, std::string("sha256 equal (") + name + ")");
        std::printf("     [%s] v0.33.0 sha256=%s\n", name.c_str(), s_old.c_str());
        std::printf("     [%s] v0.34.4 sha256=%s  bytes=%llu\n", name.c_str(), s_new.c_str(),
                    static_cast<unsigned long long>(bytes_new));
    }

    // ---- ④ 峰值内存：24 MP 一帧，新旧各起一个进程量 RSS（子进程由 run.sh 起）----
    double peak_old = 0.0, peak_new = 0.0;
    uint64_t bytes_old = 0, bytes_new = 0;
    const bool ran_old = read_rss_report(dir + "/di_rss_old.txt", &peak_old, &bytes_old);
    const bool ran_new = read_rss_report(dir + "/di_rss_new.txt", &peak_new, &bytes_new);
    check(ran_old && ran_new, "24 MP RSS reports present (run.sh 先跑 --write-rss old|new)");
    check(bytes_old == bytes_new, "24 MP: both writers produced the same byte count");
    std::printf("     24 MP (6000x4000) peak RSS: v0.33.0=%.1f MB  v0.34.4=%.1f MB  (%.0f%%, "
                "saved %.1f MB)\n",
                peak_old, peak_new, peak_old > 0.0 ? 100.0 * peak_new / peak_old : 0.0,
                peak_old - peak_new);
    check(peak_new < peak_old * 0.75, "streaming writer peaks well below the whole-file buffer");

    g_checks += checks;
    if (fails > 0) ++g_failures;
    std::printf("%s %-52s checks=%5d fails=%d\n", fails == 0 ? "PASS" : "FAIL",
                "linear DI tagging + streaming identity (FR-103)", checks, fails);
}

void cube_test(const std::string& dir) {
    // 33³ 的假表：值编码成 (r,g,b) 的线性组合，回读时能唯一确定格点顺序。
    const uint32_t S = 33;
    std::vector<float> table(size_t(S) * S * S * 3, 0.0f);
    for (uint32_t r = 0; r < S; ++r)
        for (uint32_t g = 0; g < S; ++g)
            for (uint32_t b = 0; b < S; ++b) {
                float* v = table.data() + ((size_t(r) * S + g) * S + b) * 3;
                v[0] = float(r) / float(S - 1);
                v[1] = float(g) / float(S - 1);
                v[2] = float(b) / float(S - 1);
            }
    const std::string text = latent_di::cube_text(table.data(), S, "kodak_portra_400");
    const std::string path = dir + "/lut33_writer_test.cube";
    {
        std::ofstream out(path, std::ios::binary | std::ios::trunc);
        out.write(text.data(), std::streamsize(text.size()));
    }
    std::vector<std::string> lines;
    for (size_t i = 0, start = 0; i <= text.size(); ++i)
        if (i == text.size() || text[i] == '\n') {
            lines.push_back(text.substr(start, i - start));
            start = i + 1;
        }
    int checks = 0, fails = 0;
    auto check = [&](bool ok, const char* what) {
        ++checks;
        if (!ok) {
            ++fails;
            std::printf("FAIL   cube: %s\n", what);
        }
    };
    check(lines.size() == 11 + size_t(S) * S * S + 1, "line count == 11 header + 33^3 + final empty");
    check(lines[0].rfind("# ", 0) == 0, "first line starts with '#'");
    bool attribution = false;
    for (int i = 0; i < 11; ++i)
        if (lines[i].find("CC BY-SA 4.0") != std::string::npos) attribution = true;
    check(attribution, "CC BY-SA 4.0 attribution present (PRD §8.2)");
    bool urls = false;
    for (int i = 0; i < 11; ++i)
        if (lines[i].find("github.com/andreavolpato/spektrafilm") != std::string::npos) urls = true;
    check(urls, "upstream URL present");
    check(lines[7] == "TITLE \"SpektraLab print LUT kodak_portra_400\"", "TITLE");
    check(lines[8] == "LUT_3D_SIZE 33", "LUT_3D_SIZE 33");
    check(lines[9] == "DOMAIN_MIN 0 0 0" && lines[10] == "DOMAIN_MAX 1 1 1", "domain 0..1");
    // 顺序必须是 b 外层、r 内层（与 host/output.cpp:683 一致，调色软件按这个读）。
    char buf[64];
    std::snprintf(buf, sizeof buf, "%.6f %.6f %.6f", 0.0, 0.0, 0.0);
    check(lines[11] == buf, "line 12 == grid (0,0,0)");
    // 表里第 n 格的值就是 n/32（S-1 = 32），所以每根轴前进一格都该是 0.031250。
    const double step = 1.0 / 32.0;
    std::snprintf(buf, sizeof buf, "%.6f %.6f %.6f", step, 0.0, 0.0);
    check(lines[12] == buf, "line 13 advances r fastest");
    std::snprintf(buf, sizeof buf, "%.6f %.6f %.6f", 0.0, step, 0.0);
    check(lines[11 + 33] == buf, "line 44 advances g");
    std::snprintf(buf, sizeof buf, "%.6f %.6f %.6f", 0.0, 0.0, step);
    check(lines[11 + 33 * 33] == buf, "line after 33^2 advances b");
    g_checks += checks;
    if (fails > 0) ++g_failures;
    std::printf("%s %-52s checks=%5d fails=%d lines=%zu\n", fails == 0 ? "PASS" : "FAIL",
                ".cube header + grid order (writer)", checks, fails, lines.size());
}

// 用**引擎自己的资源**喂生产的写盘器：`spektrafilm_constants.bin` 里的
// `print_lut/<stock>` 就是 `spk_print_lut_table` 返回的那张 (33,33,33,3) 表。
// 这样能钉住两件设备上才看得出来的事：格点顺序（r 最快）与 %.6f 格式化，
// 一旦 writer 与引擎的 host 写盘器分叉，这里立刻变红。
void engine_lut_test(const std::string& blob_path, const std::string& stock) {
    std::string error;
    spk::Blob blob;
    int checks = 0, fails = 0;
    auto check = [&](bool ok, const std::string& what) {
        ++checks;
        if (!ok) {
            ++fails;
            std::printf("FAIL   engine LUT: %s\n", what.c_str());
        }
    };
    if (!blob.open(blob_path, error)) {
        std::printf("FAIL   engine LUT: cannot open %s (%s)\n", blob_path.c_str(), error.c_str());
        ++g_failures;
        return;
    }
    std::vector<double> table, axes;
    uint32_t dims[4] = {0, 0, 0, 0};
    uint32_t ndim = 0;
    check(blob.get("print_lut/" + stock, table, dims, ndim, error), "print_lut/" + stock + " reads");
    check(ndim == 4 && dims[0] == 33 && dims[1] == 33 && dims[2] == 33 && dims[3] == 3,
          "table is (33,33,33,3)");
    if (fails > 0) {
        ++g_failures;
        std::printf("FAIL %-52s checks=%5d fails=%d\n", "engine LUT table", checks, fails);
        return;
    }
    std::printf("     engine dtype=double n=%zu; axes check: ", table.size());
    check(blob.get("print_lut_axes/" + stock, axes, dims, ndim, error) && ndim == 2 && dims[0] == 3 &&
              dims[1] == 33,
          "print_lut_axes reads as (3,33)");
    std::printf("%s\n", fails == 0 ? "ok" : "FAILED");

    const uint32_t S = 33;
    std::vector<float> f(table.size());
    for (size_t i = 0; i < table.size(); ++i) f[i] = static_cast<float>(table[i]);
    const std::string text = latent_di::cube_text(f.data(), S, stock);
    std::vector<std::string> lines;
    for (size_t i = 0, start = 0; i <= text.size(); ++i)
        if (i == text.size() || text[i] == '\n') {
            lines.push_back(text.substr(start, i - start));
            start = i + 1;
        }
    // 三个格点：(0,0,0)、(16,16,16)、(r=5,g=17,b=29) —— 最后一个专门用来抓转置。
    const uint32_t pts[3][3] = {{0, 0, 0}, {16, 16, 16}, {5, 17, 29}};
    char buf[96];
    for (int i = 0; i < 3; ++i) {
        const uint32_t r = pts[i][0], g = pts[i][1], b = pts[i][2];
        const double* v = table.data() + ((size_t(r) * S + g) * S + b) * 3;
        std::snprintf(buf, sizeof buf, "%.6f %.6f %.6f", v[0], v[1], v[2]);
        const size_t line = 11 + (size_t(b) * S + g) * S + r;
        check(line < lines.size() && lines[line] == buf,
              "grid (" + std::to_string(r) + "," + std::to_string(g) + "," + std::to_string(b) +
                  ") matches the engine table");
        std::printf("     grid(%u,%u,%u) engine=[%.6f %.6f %.6f] cube-line-%zu=%s\n", r, g, b, v[0],
                    v[1], v[2], line + 1, line < lines.size() ? lines[line].c_str() : "<missing>");
    }
    std::printf("==> .cube 前 20 行（%s）\n", stock.c_str());
    for (size_t i = 0; i < 20 && i < lines.size(); ++i) std::printf("     | %s\n", lines[i].c_str());
    g_checks += checks;
    if (fails > 0) ++g_failures;
    std::printf("%s %-52s checks=%5d fails=%d lines=%zu\n", fails == 0 ? "PASS" : "FAIL",
                ".cube vs engine table (real blob)", checks, fails, lines.size());
}

}  // namespace

int main(int argc, char** argv) {
    // 子进程模式（FR-103）：峰值内存必须一个实现一个进程，不能在同一个进程里先后量。
    if (argc >= 6 && std::string(argv[1]) == "--write-rss") {
        return write_rss_child(argv[2], argv[3], uint32_t(std::atoi(argv[4])),
                               uint32_t(std::atoi(argv[5])));
    }
    const std::string dir = argc > 1 ? argv[1] : ".";
    std::printf("==> spk_di_encode：kernel 镜像 vs double Cineon 参考（相对误差上限 1e-3）\n");

    // 1) 蓝区补偿关：只剩 log/矩阵/Cineon，最容易被"顺手简化"的那条路径。
    {
        const Params42 p = base_params();
        sweep("blue compensation off", p);
    }
    // 2) 蓝区补偿开（默认窗口 280°/±40°/C 0.01..0.06）+ 旋转 12°/饱和 1.2。
    {
        Params42 p = base_params();
        p.v[30] = 1.0f;
        p.v[31] = 12.0f;
        p.v[32] = 1.2f;
        sweep("blue compensation on, hue +12, chroma x1.2", p);
    }
    // 3) live 偏移非零（推冲/减冲）+ 更硬的窗口（半宽 8°），覆盖 |d| 的边界。
    {
        Params42 p = base_params();
        p.v[30] = 1.0f;
        p.v[9] = 0.12f; p.v[10] = 0.03f; p.v[11] = -0.08f;
        p.v[34] = 8.0f;
        p.v[35] = 0.03f; p.v[36] = 0.05f;
        sweep("live offsets + narrow window (8 deg)", p);
    }
    // 4) 饱和度为 0 的灰（C < lo）：w 必须为 0，补偿一字不动。
    {
        Params42 p = base_params();
        p.v[30] = 1.0f;
        p.v[33] = 0.0f;   // 窗口挪到红色，灰轴仍然不该被动
        double worst = 0.0;
        int n = 0;
        for (int s = 0; s <= 400; ++s) {
            const float y = -3.0f + 0.01f * float(s);
            worst = std::fmax(worst, rel_err(kernel_encode(p, y, y, y), reference_encode(p, y, y, y)));
            ++n;
        }
        report("neutral axis stays neutral (C < chroma lo)", worst, n);
    }

    tiff_test(dir);
    tiff_meta_test(dir);
    tiff_source_exif_test(dir);
    tiff_linear_semantics_test(dir);
    cube_test(dir);
    // 只有给了 blob 与 stock 才跑：资源可能没签出（引擎未 build 的机器上）。
    if (argc >= 5 && std::string(argv[2]) == "--lut") engine_lut_test(argv[3], argv[4]);

    std::printf("==> %d 项断言，%d 项失败\n", g_checks, g_failures);
    return g_failures == 0 ? 0 : 1;
}
