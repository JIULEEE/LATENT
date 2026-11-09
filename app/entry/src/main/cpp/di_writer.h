// FR-15 / M5 的落盘器：引擎的 rgba16 输出 → 16bit TIFF，以及烘焙表 → `.cube`。
//
// 为什么单独成头文件（而不是留在 napi_init.cpp 里）：两者都是纯字节/纯文本变换，
// 不碰 NAPI、不碰 spk_session。抽出来之后宿主单测（engine-ohos/tests/di_encode_kernel）
// 能直接编译**同一份**代码、写一个真的 TIFF / .cube 再校验头字段，而不是校验测试里
// 另抄一遍的格式——设备掉线时这是唯一能证明头写对了的办法。
#ifndef LATENT_DI_WRITER_H_
#define LATENT_DI_WRITER_H_

#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <string>
#include <vector>

namespace latent_di {

// Classic TIFF（little-endian、chunky RGB、单 strip）。刻意**不写** ICC(34675)：PRD 要求
// DI 是"无 ICC 的线性中间片"，调色软件按自己的输入变换解释它。
//
// v0.33.0 起可选写一套 EXIF tag（`Meta`）：TIFF 没有"段"的概念，元数据只能住在 IFD 里，
// 所以不能像 JPEG 那样事后注 APP1 —— 必须建 IFD 的时候一起写。字段与 JPEG 那套对齐：
// Make(271) / Model(272) / Software(305) / DateTime(306) / ImageDescription(270) /
// Orientation(274)=1 / XResolution, YResolution(282,283)=72 / ResolutionUnit(296)=2，
// Exif 子 IFD(34665) 里放 DateTimeOriginal(36867) 与 ColorSpace(40961)。
//
// v0.34.4 / FR-103 改了两件事，都用 `Tagging` 显式选：
//   ① 线性 DI 不再自称 ColorSpace=1(sRGB)。码值是 Cineon 对数中间片，标成 sRGB 会让调色
//      软件多套一条 sRGB EOTF（中间调暗 ~1.6 倍）。默认值改成 `kLinearDi`：写
//      PhotometricInterpretation=RGB(2) + TransferFunction(301)=1(identity) +
//      Exif ColorSpace(40961)=0xFFFF(uncalibrated)，这才是「线性光」的规范写法。
//   ② 写盘不再整张进内存：header 一次写好，像素**一行一行** append（见函数里注释）。
//      传 `kSrgbLegacy` 时字节与 v0.33.0 **完全一致**（21/11 个 tag、ColorSpace=1、无 301），
//      宿主测试用它对同一帧输入断言 sha256 相等。
// mean_code 顺手统计三个通道的平均码值——胶片基片落在 code 95（≈6086），所以它也是
// "这真的是 Cineon 码值而不是一张显示图"的最廉价证据。
struct Meta {
    std::string make;
    std::string model;
    std::string software;
    std::string description;
    std::string date_time;  // `YYYY:MM:DD HH:mm:ss`，同时写进 306 与 36867
    // v0.49.0 / 源图 EXIF 保留：空串 = 不写该 tag，旧调用字节不变。
    std::string exposure_time;  // `1/250`
    std::string f_number;       // `1.8`
    std::string iso;            // `400`
    std::string focal_length;   // `35`
    std::string lens_model;     // `XF 35mmF1.4 R`
};

// 输出数据的色彩语义（FR-103）。napi 侧由 ArkTS 导出选项决定，宿主测试两个值都跑。
enum class Tagging : uint8_t { kLinearDi = 0, kSrgbLegacy = 1 };

inline bool write_tiff16(const uint16_t* rgba16, uint32_t w, uint32_t h, uint32_t row_stride_px,
                         const std::string& path, uint64_t* out_bytes, double mean_code[3],
                         const Meta* meta = nullptr,
                         Tagging tagging = Tagging::kLinearDi) {
    if (rgba16 == nullptr || w == 0 || h == 0) return false;
    const uint32_t stride = row_stride_px > 0 ? row_stride_px : w;
    const uint64_t pixels = uint64_t(w) * h;
    // Classic TIFF's 32-bit offsets: 6 bytes per pixel plus ~160 bytes of metadata.
    if (pixels > (uint64_t(0xFFFFFFFFu) - 4096u) / 6u) return false;
    const uint32_t image_bytes = uint32_t(pixels * 6u);

    const bool has_meta = meta != nullptr;
    const bool linear_tags = tagging == Tagging::kLinearDi;
    const bool has_extra_exif = has_meta && (!meta->exposure_time.empty() ||
        !meta->f_number.empty() || !meta->iso.empty() || !meta->focal_length.empty() ||
        !meta->lens_model.empty());
    const uint16_t kFields = uint16_t((has_meta ? 21u : 11u) + (linear_tags ? 1u : 0u));
    const uint32_t value_base = 8u + 2u + uint32_t(kFields) * 12u + 4u;

    // 值区（BitsPerSample / SampleFormat / 分辨率 / ASCII 串 / Exif 子 IFD）先拼进 vals，
    // 每个块的位置就是 value_base + 入队时的长度，最后整体贴在 IFD 后面。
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
    // ASCII 值：正文 + 结尾 NUL，TIFF 要求值区按 2 字节对齐。
    auto vput_ascii = [&vals](const std::string& s) {
        for (char c : s) vals.push_back(static_cast<unsigned char>(c));
        vals.push_back(0);
        if (vals.size() % 2u != 0u) vals.push_back(0);
    };

    const uint32_t bits_offset = value_base + uint32_t(vals.size());
    for (int i = 0; i < 3; ++i) vput16(16);      // BitsPerSample = 16,16,16
    const uint32_t format_offset = value_base + uint32_t(vals.size());
    for (int i = 0; i < 3; ++i) vput16(1);       // SampleFormat = unsigned int x3

    uint32_t xres_offset = 0;
    uint32_t yres_offset = 0;
    uint32_t make_offset = 0, model_offset = 0, software_offset = 0;
    uint32_t datetime_offset = 0, desc_offset = 0, exif_ifd_offset = 0;
    uint32_t exposure_offset = 0, fnumber_offset = 0, focal_offset = 0, lens_offset = 0;
    // RATIONAL = 两个 LONG；`1/250` 这样的文本在 NAPI 边界上最省解析。
    auto vput_rational = [&vput32](const std::string& s) {
        const size_t slash = s.find('/');
        uint32_t num = 0;
        uint32_t den = 1;
        if (slash != std::string::npos) {
            num = static_cast<uint32_t>(std::strtoul(s.substr(0, slash).c_str(), nullptr, 10));
            den = static_cast<uint32_t>(std::strtoul(s.substr(slash + 1).c_str(), nullptr, 10));
        } else {
            // ArkTS 侧的 FNumber/FocalLength 是十进制文本（`1.8` / `35`），
            // 这里按小数点后的位数放大成分数；没有小数点就是 n/1。
            const size_t dot = s.find('.');
            const double v = std::strtod(s.c_str(), nullptr);
            if (dot != std::string::npos) {
                for (size_t i = dot + 1; i < s.size(); ++i) den *= 10;
            }
            num = static_cast<uint32_t>(v * double(den) + 0.5);
        }
        if (den == 0) den = 1;
        vput32(num);
        vput32(den);
    };
    if (has_meta) {
        xres_offset = value_base + uint32_t(vals.size());
        vput32(72); vput32(1);                  // XResolution = 72/1
        yres_offset = value_base + uint32_t(vals.size());
        vput32(72); vput32(1);                  // YResolution = 72/1
        make_offset = value_base + uint32_t(vals.size());       vput_ascii(meta->make);
        model_offset = value_base + uint32_t(vals.size());      vput_ascii(meta->model);
        software_offset = value_base + uint32_t(vals.size());   vput_ascii(meta->software);
        datetime_offset = value_base + uint32_t(vals.size());   vput_ascii(meta->date_time);
        desc_offset = value_base + uint32_t(vals.size());       vput_ascii(meta->description);
        if (!meta->exposure_time.empty()) {
            exposure_offset = value_base + uint32_t(vals.size()); vput_rational(meta->exposure_time);
        }
        if (!meta->f_number.empty()) {
            fnumber_offset = value_base + uint32_t(vals.size());  vput_rational(meta->f_number);
        }
        if (!meta->focal_length.empty()) {
            focal_offset = value_base + uint32_t(vals.size());    vput_rational(meta->focal_length);
        }
        if (!meta->lens_model.empty()) {
            lens_offset = value_base + uint32_t(vals.size());     vput_ascii(meta->lens_model);
        }

        // Exif 子 IFD：36867 指向上面的 date_time 串，40961 内联 SHORT。
        // 40961 = ColorSpace：线性 DI 写 0xFFFF(uncalibrated)，显示参考仍写 1(sRGB)。
        // v0.49.0：有源图参数时按 tag 升序追加 33434/33437/34855/37386/42036；
        // 没有时保持旧的 2 条目字节序（宿主 sha256 断言依赖它）。
        exif_ifd_offset = value_base + uint32_t(vals.size());
        const uint32_t sub_base = exif_ifd_offset;
        if (!has_extra_exif) {
            vput16(2);
            vput16(36867); vput16(2); vput32(uint32_t(meta->date_time.size()) + 1u);
            vput32(datetime_offset);
            vput16(40961); vput16(3); vput32(1); vput32(linear_tags ? 0xFFFFu : 1u);
        } else {
            uint16_t extra_count = 0;
            if (!meta->exposure_time.empty()) ++extra_count;
            if (!meta->f_number.empty()) ++extra_count;
            if (!meta->iso.empty()) ++extra_count;
            if (!meta->focal_length.empty()) ++extra_count;
            if (!meta->lens_model.empty()) ++extra_count;
            vput16(uint16_t(2 + extra_count));
            if (!meta->exposure_time.empty()) {
                vput16(33434); vput16(5); vput32(1); vput32(exposure_offset);
            }
            if (!meta->f_number.empty()) {
                vput16(33437); vput16(5); vput32(1); vput32(fnumber_offset);
            }
            if (!meta->iso.empty()) {
                const uint32_t iso = static_cast<uint32_t>(std::strtoul(meta->iso.c_str(), nullptr, 10));
                vput16(34855); vput16(3); vput32(1); vput32(iso);
            }
            vput16(36867); vput16(2); vput32(uint32_t(meta->date_time.size()) + 1u);
            vput32(datetime_offset);
            if (!meta->focal_length.empty()) {
                vput16(37386); vput16(5); vput32(1); vput32(focal_offset);
            }
            vput16(40961); vput16(3); vput32(1); vput32(linear_tags ? 0xFFFFu : 1u);
            if (!meta->lens_model.empty()) {
                vput16(42036); vput16(2); vput32(uint32_t(meta->lens_model.size()) + 1u);
                vput32(lens_offset);
            }
        }
        vput32(0);                              // 子 IFD 后面没有下一个 IFD
        (void)sub_base;
    }
    const uint32_t data_offset = (value_base + uint32_t(vals.size()) + 1u) & ~1u;

    // v0.34.4 / FR-103：`out` 只装 header（≈400B）。所有偏移在写 header 之前就已定死
    // （data_offset 只取决于 kFields + 值区长度），所以不需要「先占位、最后 seekp 回填」。
    std::vector<unsigned char> out;
    out.reserve(size_t(data_offset));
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
    // SHORT(3) / LONG(4) / ASCII(2) / RATIONAL(5); a one-count SHORT sits in the low
    // half of the value word, little-endian, which is what put32(0x0000 | v) writes.
    auto field = [&](uint16_t tag, uint16_t type, uint32_t count, uint32_t value) {
        put16(tag);
        put16(type);
        put32(count);
        put32(value);
    };

    out.push_back('I');
    out.push_back('I');
    put16(42);
    put32(8);                       // the one and only IFD
    put16(kFields);
    // **按 tag 升序写**（TIFF 阅读器不强制，但 libtiff/exiftool 都假定有序）。
    field(256, 4, 1, w);                            // ImageWidth
    field(257, 4, 1, h);                            // ImageLength
    field(258, 3, 3, bits_offset);                  // BitsPerSample = 16,16,16
    field(259, 3, 1, 1);                            // Compression = none
    field(262, 3, 1, 2);                            // PhotometricInterpretation = RGB
    if (has_meta) {
        field(270, 2, uint32_t(meta->description.size()) + 1u, desc_offset);  // ImageDescription
        field(271, 2, uint32_t(meta->make.size()) + 1u, make_offset);          // Make
        field(272, 2, uint32_t(meta->model.size()) + 1u, model_offset);        // Model
    }
    field(273, 4, 1, data_offset);                  // StripOffsets
    if (has_meta) field(274, 3, 1, 1);              // Orientation = 左上角为原点
    field(277, 3, 1, 3);                            // SamplesPerPixel
    field(278, 4, 1, h);                            // RowsPerStrip = all of them
    field(279, 4, 1, image_bytes);                  // StripByteCounts
    if (has_meta) {
        field(282, 5, 1, xres_offset);              // XResolution 72/1
        field(283, 5, 1, yres_offset);              // YResolution 72/1
    }
    field(284, 3, 1, 1);                            // PlanarConfiguration = chunky
    if (has_meta) field(296, 3, 1, 2);              // ResolutionUnit = inch
    if (linear_tags) field(301, 3, 1, 1);           // TransferFunction = identity ⇒ 线性光
    if (has_meta) {
        field(305, 2, uint32_t(meta->software.size()) + 1u, software_offset);  // Software
        field(306, 2, uint32_t(meta->date_time.size()) + 1u, datetime_offset); // DateTime
    }
    field(339, 3, 3, format_offset);                // SampleFormat = unsigned int x3
    if (has_meta) field(34665, 4, 1, exif_ifd_offset);  // ExifIFDPointer
    put32(0);                       // no next IFD
    for (unsigned char c : vals) out.push_back(c);
    while (out.size() < data_offset) out.push_back(0);

    // 分块写：header 落盘后一次一行 append（24MP / 6000 宽的一行也只有 36KB）。
    // v0.33.0 是整张图进 `out` 再倍增扩容——24MP 峰值 = 144MB×2 = 288MB，真机一次 LMK；
    // 现在峰值 = header + 一行 = 条带级。字节序列不变，所以旧断言仍然成立。
    std::ofstream file(path, std::ios::binary | std::ios::trunc);
    if (!file) return false;
    file.write(reinterpret_cast<const char*>(out.data()), std::streamsize(out.size()));
    if (!file) return false;

    std::vector<unsigned char> line(size_t(w) * 6u);
    double sum[3] = {0.0, 0.0, 0.0};
    for (uint32_t y = 0; y < h; ++y) {
        const uint16_t* row = rgba16 + size_t(y) * stride * 4;
        unsigned char* dst = line.data();
        for (uint32_t x = 0; x < w; ++x) {
            for (int c = 0; c < 3; ++c) {
                const uint16_t v = row[x * 4 + size_t(c)];
                sum[c] += double(v);
                *dst++ = static_cast<unsigned char>(v & 0xFF);
                *dst++ = static_cast<unsigned char>(v >> 8);
            }
        }
        file.write(reinterpret_cast<const char*>(line.data()), std::streamsize(line.size()));
        if (!file) return false;
    }
    for (int c = 0; c < 3; ++c) mean_code[c] = pixels ? sum[c] / double(pixels) : 0.0;

    file.close();
    if (!file) return false;
    if (out_bytes) *out_bytes = uint64_t(out.size()) + image_bytes;
    return true;
}

// `.cube` from `spk_print_lut_table`'s (S,S,S,3) [r][g][b] table, domain 0..1 --
// the same line order as the engine's own host writer (`host/output.cpp:683`),
// so a LUT exported here and one baked on the desktop are byte-identical.
// The leading `#` block is PRD §8.2's hard requirement: a .cube we ship is a
// derivative of the CC BY-SA 4.0 profile data and must say so.
inline std::string cube_text(const float* table, uint32_t size, const std::string& stock) {
    std::string out;
    out.reserve(size_t(size) * size * size * 26 + 1024);
    out += "# SpektraLab print LUT -- " + stock + "\n";
    out += "# Domain: normalised negative density (0..1), the engine's own per-channel axes.\n";
    out += "# Spectral profiles and the 8 baked print-preview LUTs:\n";
    out += "#   (c) Andrea Volpato, licensed CC BY-SA 4.0.\n";
    out += "#   https://github.com/andreavolpato/spektrafilm\n";
    out += "#   Modified for HarmonyOS by the LATENT project (2026): exported from the\n";
    out += "#   engine's baked table, values unmodified. Share this file alike.\n";
    out += "TITLE \"SpektraLab print LUT " + stock + "\"\n";
    out += "LUT_3D_SIZE " + std::to_string(size) + "\n";
    out += "DOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\n";
    char line[96];
    for (uint32_t b = 0; b < size; ++b)
        for (uint32_t g = 0; g < size; ++g)
            for (uint32_t r = 0; r < size; ++r) {
                const float* v = table + ((size_t(r) * size + g) * size + b) * 3;
                std::snprintf(line, sizeof line, "%.6f %.6f %.6f\n", double(v[0]), double(v[1]),
                              double(v[2]));
                out += line;
            }
    return out;
}

}  // namespace latent_di

#endif  // LATENT_DI_WRITER_H_
