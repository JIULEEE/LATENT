// 导出 JPEG 4:4:4 / APP1 / APP2 的宿主侧验收（不需要真机）。
//
// 验的是**生产编码器**（app/entry/src/main/cpp/jpeg_writer.cpp），落盘后由
// Python/PIL 独立解析（见 measure.py）：
//   ① 质量 92/60 都必须是 4:4:4（三个分量 0x11），质量不被偷偷抬高；
//   ② 体积随质量单调（q92 > q60）；
//   ③ 带 ICC 时 APP2 段字节可回读（sRGB + Display P3 各一份）；
//   ④ 带 EXIF 时 APP1 里的 TIFF 可被 PIL 读到 Make/Model/ISO；
//   ⑤ 明确失败路径（空指针/超尺寸/EXIF 过大）。
//
// 用法：bash engine-ohos/tests/jpeg444/run.sh
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

#include "jpeg_writer.h"

namespace {

int g_fail = 0;
int g_pass = 0;

void check(bool cond, const std::string& what) {
    if (cond) {
        g_pass++;
        std::printf("PASS  %s\n", what.c_str());
    } else {
        g_fail++;
        std::printf("FAIL  %s\n", what.c_str());
    }
}

/**
 * 造一张"胶片样"的图：低频色相渐变 + 每像素独立的色度噪声（颗粒/染料云）。
 * 4:2:0 会把 2×2 的色度平均掉，正好抹掉第二项 —— 这也是选它做样本的原因。
 */
std::vector<uint8_t> film_like(int w, int h) {
    std::vector<uint8_t> px(static_cast<size_t>(w) * h * 4);
    uint32_t seed = 20261106u;
    auto rnd = [&seed]() {
        seed = seed * 1664525u + 1013904223u;
        return static_cast<int>((seed >> 16) & 0xFF) - 128;
    };
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            const double u = double(x) / double(w);
            const double v = double(y) / double(h);
            double r = 40.0 + 150.0 * u + 20.0 * v;
            double g = 30.0 + 90.0 * v + 40.0 * (1.0 - u);
            double b = 35.0 + 120.0 * (1.0 - u) + 30.0 * u;
            // 颗粒：亮度为主 + 少量色度抖动（幅度接近真实胶片扫描，不是满幅噪声）。
            const double lum = rnd() * 0.014;
            const double jitter = rnd() * 0.02;
            const double g1 = lum + jitter;
            const double g2 = lum - jitter * 0.5;
            const double g3 = lum + jitter * 0.5;
            // 彩边细节：中间一条 2px 宽的红/绿交替竖条 —— 4:2:0 会把相邻两列
            // 的色度平均掉，这正是"颗粒与染料云"之外最容易被丢的高频色度。
            if (x >= 180 && x < 460 && y >= 160 && y < 320) {
                const bool even = ((x - 180) / 2) % 2 == 0;
                r = even ? 190.0 : 70.0;
                g = even ? 70.0 : 150.0;
                b = even ? 70.0 : 90.0;
            }
            auto clamp8 = [](double t) {
                return static_cast<uint8_t>(t < 0.0 ? 0 : (t > 255.0 ? 255 : t));
            };
            const size_t i = (static_cast<size_t>(y) * w + x) * 4;
            px[i + 0] = clamp8(r + g1);
            px[i + 1] = clamp8(g + g2);
            px[i + 2] = clamp8(b + g3);
            px[i + 3] = 255;
        }
    }
    return px;
}

void put16(std::vector<uint8_t>& b, int v) {
    b.push_back(static_cast<uint8_t>(v & 0xFF));
    b.push_back(static_cast<uint8_t>((v >> 8) & 0xFF));
}

void put32(std::vector<uint8_t>& b, uint32_t v) {
    b.push_back(static_cast<uint8_t>(v & 0xFF));
    b.push_back(static_cast<uint8_t>((v >> 8) & 0xFF));
    b.push_back(static_cast<uint8_t>((v >> 16) & 0xFF));
    b.push_back(static_cast<uint8_t>((v >> 24) & 0xFF));
}

/** 最小 TIFF（小端）：IFD0 Make/Model + Exif 子 IFD 的 ISO。 */
std::vector<uint8_t> build_tiff() {
    std::vector<uint8_t> b;
    // header
    b.push_back('I');
    b.push_back('I');
    put16(b, 42);
    put32(b, 8);
    // IFD0 @8: 3 entries
    put16(b, 3);
    // Make (0x010F, ASCII) -> offset 68
    put16(b, 0x010F);
    put16(b, 2);
    put32(b, 7);   // "HUAWEI\0"
    put32(b, 68);
    // Model (0x0110, ASCII) -> offset 75
    put16(b, 0x0110);
    put16(b, 2);
    put32(b, 15);  // "LATENT-JPEG444\0"
    put32(b, 75);
    // ExifIFD pointer (0x8769, LONG) -> offset 50
    put16(b, 0x8769);
    put16(b, 4);
    put32(b, 1);
    put32(b, 50);
    put32(b, 0);   // next IFD
    // Exif IFD @50: 1 entry, ISO (0x8827, SHORT) = 640 inline
    put16(b, 1);
    put16(b, 0x8827);
    put16(b, 3);
    put32(b, 1);
    put16(b, 640);
    put16(b, 0);
    put32(b, 0);
    // strings @68 / @75
    const char* make = "HUAWEI";
    for (int i = 0; i < 7; ++i) b.push_back(static_cast<uint8_t>(i < 6 ? make[i] : 0));
    const char* model = "LATENT-JPEG444";
    for (int i = 0; i < 15; ++i) b.push_back(static_cast<uint8_t>(i < 14 ? model[i] : 0));
    return b;
}

std::vector<uint8_t> read_file(const std::string& path) {
    std::vector<uint8_t> out;
    std::FILE* f = std::fopen(path.c_str(), "rb");
    if (!f) return out;
    std::fseek(f, 0, SEEK_END);
    const long n = std::ftell(f);
    std::fseek(f, 0, SEEK_SET);
    if (n > 0) {
        out.resize(static_cast<size_t>(n));
        if (std::fread(out.data(), 1, out.size(), f) != out.size()) out.clear();
    }
    std::fclose(f);
    return out;
}

bool write_file(const std::string& path, const std::vector<uint8_t>& bytes) {
    std::FILE* f = std::fopen(path.c_str(), "wb");
    if (!f) return false;
    const size_t n = std::fwrite(bytes.data(), 1, bytes.size(), f);
    std::fclose(f);
    return n == bytes.size();
}

/** 扫 SOF0，确认 3 个分量都是 0x11（4:4:4）。 */
bool all_components_444(const std::vector<uint8_t>& j) {
    size_t at = 2;
    while (at + 4 < j.size()) {
        if (j[at] != 0xFF) return false;
        const uint8_t marker = j[at + 1];
        if (marker == 0xDA || marker == 0xD9) break;
        const size_t len = (size_t(j[at + 2]) << 8) | j[at + 3];
        if (marker == 0xC0) {
            const size_t nf = j[at + 9];
            if (nf != 3) return false;
            for (size_t i = 0; i < nf; ++i) {
                if (j[at + 10 + i * 3 + 1] != 0x11) return false;
            }
            return true;
        }
        at += 2 + len;
    }
    return false;
}

}  // namespace

int main(int argc, char** argv) {
    const std::string out_dir = argc > 1 ? argv[1] : ".";
    const std::string srgb_path = argc > 2 ? argv[2] : "";
    const std::string p3_path = argc > 3 ? argv[3] : "";
    const int w = 640;
    const int h = 480;
    const std::vector<uint8_t> rgba = film_like(w, h);
    const std::vector<uint8_t> tiff = build_tiff();
    const std::vector<uint8_t> srgb = read_file(srgb_path);
    const std::vector<uint8_t> p3 = read_file(p3_path);

    std::printf("==> 生产编码器 latent_jpeg::encode_rgba8_444（%dx%d，%zu 字节 RGBA）\n",
                w, h, rgba.size());
    check(!srgb.empty(), "读到 sRGB ICC：" + srgb_path);
    check(!p3.empty(), "读到 Display P3 ICC：" + p3_path);

    // ① 质量 92 + sRGB ICC + EXIF
    const latent_jpeg::Result r92 = latent_jpeg::encode_rgba8_444(
        rgba.data(), w, h, 92, srgb.data(), srgb.size(), tiff.data(), tiff.size());
    check(r92.ok, "encode ok (q92)" + (r92.ok ? std::string() : "：" + r92.error));
    check(r92.quality == 92, "quality 原样保留（92）");
    check(r92.h_samp == 1 && r92.v_samp == 1,
          std::string("SOF0 采样因子 = ") + std::to_string(r92.h_samp) + "x" +
              std::to_string(r92.v_samp) + "（" + latent_jpeg::sampling_name(r92.h_samp, r92.v_samp) + "）");
    check(all_components_444(r92.bytes), "SOF0 三个分量都是 0x11（4:4:4）");
    check(r92.icc_bytes == srgb.size() && r92.icc_chunks == 1,
          "APP2 ICC 写入 " + std::to_string(r92.icc_bytes) + " B / " +
              std::to_string(r92.icc_chunks) + " 片");
    check(r92.exif_bytes == tiff.size(), "APP1 EXIF 写入 " + std::to_string(r92.exif_bytes) + " B TIFF");

    // ② 质量 60：仍然是 4:4:4，质量不被抬高
    const latent_jpeg::Result r60 =
        latent_jpeg::encode_rgba8_444(rgba.data(), w, h, 60, srgb.data(), srgb.size());
    check(r60.ok, "encode ok (q60)" + (r60.ok ? std::string() : "：" + r60.error));
    check(r60.quality == 60, "quality 原样保留（60，不为了 4:4:4 抬到 91）");
    check(r60.h_samp == 1 && r60.v_samp == 1, "q60 仍是 4:4:4");
    check(all_components_444(r60.bytes), "q60 三个分量都是 0x11");
    check(r92.bytes.size() > r60.bytes.size(),
          "体积单调：q92 " + std::to_string(r92.bytes.size()) + " B > q60 " +
              std::to_string(r60.bytes.size()) + " B");

    // ③ Display P3 ICC 独立一份
    const latent_jpeg::Result rp3 = latent_jpeg::encode_rgba8_444(
        rgba.data(), w, h, 92, p3.data(), p3.size());
    check(rp3.ok && rp3.icc_bytes == p3.size() && rp3.icc_chunks == 1,
          "Display P3 APP2 写入 " + std::to_string(rp3.icc_bytes) + " B");

    // ④ 失败路径必须明确报错
    const latent_jpeg::Result too_big = latent_jpeg::encode_rgba8_444(rgba.data(), 70000, 10, 95);
    check(!too_big.ok && too_big.code == latent_jpeg::kTooLarge, "70000 宽被拒绝：" + too_big.error);
    const latent_jpeg::Result empty = latent_jpeg::encode_rgba8_444(nullptr, 10, 10, 95);
    check(!empty.ok && empty.code == latent_jpeg::kNullInput, "空指针被拒绝：" + empty.error);
    const std::vector<uint8_t> huge_exif(70000, 0);
    const latent_jpeg::Result bad_exif = latent_jpeg::encode_rgba8_444(
        rgba.data(), w, h, 92, nullptr, 0, huge_exif.data(), huge_exif.size());
    check(!bad_exif.ok && bad_exif.code == latent_jpeg::kExifTooLarge,
          "超长 EXIF 被拒绝：" + bad_exif.error);

    // 落盘给 Python 独立测量
    check(write_file(out_dir + "/q92.jpg", r92.bytes), "写出 " + out_dir + "/q92.jpg");
    check(write_file(out_dir + "/q60.jpg", r60.bytes), "写出 " + out_dir + "/q60.jpg");
    check(write_file(out_dir + "/q92-p3.jpg", rp3.bytes), "写出 " + out_dir + "/q92-p3.jpg");
    check(write_file(out_dir + "/q92-orig.rgba", rgba), "写出 " + out_dir + "/q92-orig.rgba");

    std::printf("%d passed, %d failed\n", g_pass, g_fail);
    return g_fail == 0 ? 0 : 1;
}
