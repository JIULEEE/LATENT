// G7 / 线性 DNG 导出：引擎的 16bit DI 帧 → Adobe DNG 1.4（未压缩、16bit、3 通道、LinearRaw）。
//
// 为什么单独成头文件（与 di_writer.h 同一个理由）：纯字节变换，不碰 NAPI、不碰
// spk_session，宿主单测（engine-ohos/tests/dng_writer）能编译**同一份**代码写出真的
// DNG，再用自写解析器把每个 tag 读回来——真机掉线时这是唯一能证明 IFD 写对了的办法。
//
// 色彩语义（这是本文件最要紧的一条）：
//   `spk_render_digital_intermediate` 交回来的是 **Cineon 对数码**（`engine.cpp:1746`
//   自报 `encoding:"cineon"`，编码式见 `core/digital_intermediate.hpp:33-59`）。
//   DNG 的 LinearRaw 要求**线性光**，所以写盘前必须用 Kodak Cineon 的精确反函数解回
//   线性：`di_cineon_decode()`（digital_intermediate.hpp:56-59）。
//   刻意**不做** sRGB 编码 —— DNG 里塞 sRGB 显示值会让 Lightroom 再套一条色调曲线。
//   解码后 0..1 之外的线性值（高光可到 ~13.4）不裁掉：16bit 码按 `kLinearWhite=16`
//   缩放，即 WhiteLevel(65535) ↔ 线性 16.0，恰好覆盖 Cineon 码 1.0 的 13.4，留 0.25
//   stop 余量。源本身是 1023 级对数量化（1 code ≈ 0.35% 线性），16.0 量程下的
//   16bit 线性步长（2.4e-4）远细于源精度，所以这个缩放不损失信息。
//
// `decode_cineon=false` 是给测试/排查用的：直接把 Cineon 码当线性值装进 DNG
// （"DNG 仅作容器"）。生产路径永远是 `true`。
#ifndef LATENT_DNG_WRITER_H_
#define LATENT_DNG_WRITER_H_

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <string>
#include <vector>

#include "di_writer.h"  // latent_di::Meta（与 TIFF 导出共用同一套元数据）

namespace latent_dng {

// 线性值量程：65535 ↔ 16.0。见文件头注释。
constexpr double kLinearWhite = 16.0;

struct Options {
    bool decode_cineon = true;   // true = 真线性 DNG；false = 容器（码值原样）
    uint32_t rows_per_strip = 64;  // 流式写的条带高度；24MP 6000 宽时缓冲 2.3 MB
};

// Cineon 反函数，逐字对应 `engine-ohos/upstream/engine/src/core/digital_intermediate.hpp`
// 的 `di_cineon_decode()`。宿主测试会 grep 那个头文件，防止两边常量漂移。
inline double cineon_decode(double code01) {
    constexpr double kWhite = 685.0;
    constexpr double kBlack = 95.0;
    constexpr double kPerDecade = 300.0;
    constexpr double kMax = 1023.0;
    const double b = std::pow(10.0, (kBlack - kWhite) / kPerDecade);
    return (std::pow(10.0, (code01 * kMax - kWhite) / kPerDecade) - b) / (1.0 - b);
}

namespace detail {

struct ValueBlock {
    uint16_t tag = 0;
    uint16_t type = 0;   // 1 BYTE / 2 ASCII / 3 SHORT / 4 LONG / 5 RATIONAL / 10 SRATIONAL
    uint32_t count = 0;
    std::vector<unsigned char> data;
};

inline void put16(std::vector<unsigned char>& v, uint16_t x) {
    v.push_back(static_cast<unsigned char>(x & 0xFF));
    v.push_back(static_cast<unsigned char>(x >> 8));
}
inline void put32(std::vector<unsigned char>& v, uint32_t x) {
    v.push_back(static_cast<unsigned char>(x & 0xFF));
    v.push_back(static_cast<unsigned char>((x >> 8) & 0xFF));
    v.push_back(static_cast<unsigned char>((x >> 16) & 0xFF));
    v.push_back(static_cast<unsigned char>((x >> 24) & 0xFF));
}
inline void put_ascii(std::vector<unsigned char>& v, const std::string& s) {
    for (char c : s) v.push_back(static_cast<unsigned char>(c));
    v.push_back(0);
    if (v.size() % 2u != 0u) v.push_back(0);
}

// 当前进程 RSS（MB）。设备上峰值内存只有这个数字可信；拿不到（非 Linux）返回 -1。
inline double rss_mb() {
#if defined(__linux__) || defined(__ANDROID__)
    std::FILE* f = std::fopen("/proc/self/statm", "r");
    if (!f) return -1.0;
    unsigned long pages = 0, resident = 0;
    const int n = std::fscanf(f, "%lu %lu", &pages, &resident);
    std::fclose(f);
    if (n != 2) return -1.0;
    return double(resident) * 4096.0 / (1024.0 * 1024.0);
#else
    return -1.0;
#endif
}

}  // namespace detail

/**
 * 写一张线性 DNG。
 *
 * @param rgba16       引擎输出：`row_stride_px` 步长、每像素 4 个 uint16（RGBA）。
 * @param row_stride_px 行步长（像素），<=0 时取 w。
 * @param out_bytes    成功时写实际字节数。
 * @param mean_code    写盘时顺手统计的三通道平均 **Cineon 码**（0..1），与 TIFF 日志同义。
 * @param meta         可为空；非空时写 Make/Model/Software/DateTime/ImageDescription。
 * @param error        失败时写明确原因（"..."），成功清空。
 * @param log_out      成功时写一行 `dng: rows=64 ... peak_mb=...`。
 * @return 成功 true；任何一步失败 false 且 `*error` 有内容（绝不静默）。
 */
inline bool write_dng16(const uint16_t* rgba16, uint32_t w, uint32_t h, int32_t row_stride_px,
                        const std::string& path, uint64_t* out_bytes, double mean_code[3],
                        const latent_di::Meta* meta, const Options& opt, std::string* error,
                        std::string* log_out) {
    auto fail = [error](const char* what) {
        if (error) *error = what;
        return false;
    };
    if (error) error->clear();
    if (log_out) log_out->clear();
    if (rgba16 == nullptr) return fail("rgba16 buffer is null");
    if (w == 0 || h == 0) return fail("width/height must be non-zero");
    const uint32_t stride = row_stride_px > 0 ? uint32_t(row_stride_px) : w;
    if (stride < w) return fail("row_stride_px is smaller than width");
    const uint32_t rows = opt.rows_per_strip > 0 ? opt.rows_per_strip : 64;
    const uint64_t pixels = uint64_t(w) * h;
    // Classic TIFF 的 32 位偏移：每像素 6 字节，头部/条带表另留 4 KB 余量。
    if (pixels > (uint64_t(0xFFFFFFFFu) - 4096u) / 6u)
        return fail("image too large for 32-bit TIFF offsets");
    const uint64_t image_bytes = pixels * 6u;
    const uint32_t strips = uint32_t((h + rows - 1u) / rows);
    if (strips > (uint64_t(0xFFFFFFFFu) - 8192u) / 8u / 2u)
        return fail("too many strips for 32-bit TIFF offsets");

    // ---- 值区：先把所有 tag 的载荷算出来，偏移在知道 IFD 大小之后再定 ----
    std::vector<detail::ValueBlock> blocks;
    auto add16 = [&blocks](uint16_t tag, uint16_t v, uint32_t count = 1) {
        detail::ValueBlock b;
        b.tag = tag;
        b.type = 3;
        b.count = count;
        for (uint32_t i = 0; i < count; ++i) detail::put16(b.data, v);
        blocks.push_back(std::move(b));
    };
    auto add32 = [&blocks](uint16_t tag, uint32_t v, uint32_t count = 1) {
        detail::ValueBlock b;
        b.tag = tag;
        b.type = 4;
        b.count = count;
        for (uint32_t i = 0; i < count; ++i) detail::put32(b.data, v);
        blocks.push_back(std::move(b));
    };
    auto add_ascii = [&blocks](uint16_t tag, const std::string& s) {
        detail::ValueBlock b;
        b.tag = tag;
        b.type = 2;
        b.count = uint32_t(s.size()) + 1u;
        detail::put_ascii(b.data, s);
        blocks.push_back(std::move(b));
    };

    // 254 NewSubfileType = 0（完整分辨率）
    add32(254, 0);
    // 256/257 尺寸
    add32(256, w);
    add32(257, h);
    // 258 BitsPerSample = 16,16,16
    add16(258, 16, 3);
    // 259 Compression = 1（未压缩）
    add16(259, 1);
    // 262 PhotometricInterpretation = 34892 (LinearRaw)
    add16(262, 34892);
    if (meta != nullptr) {
        // 270/271/272 文本元数据（与 TIFF 导出同一套 Meta）
        add_ascii(270, meta->description);
        add_ascii(271, meta->make);
        add_ascii(272, meta->model);
    }
    // 273 StripOffsets：占位，真正偏移在 data_offset 定了之后填。
    {
        detail::ValueBlock b;
        b.tag = 273;
        b.type = 4;
        b.count = strips;
        for (uint32_t i = 0; i < strips; ++i) detail::put32(b.data, 0);
        blocks.push_back(std::move(b));
    }
    // 274 Orientation = 1（左上角原点）
    add16(274, 1);
    // 277 SamplesPerPixel = 3
    add16(277, 3);
    // 278 RowsPerStrip
    add32(278, rows);
    // 279 StripByteCounts：占位
    {
        detail::ValueBlock b;
        b.tag = 279;
        b.type = 4;
        b.count = strips;
        for (uint32_t i = 0; i < strips; ++i) detail::put32(b.data, 0);
        blocks.push_back(std::move(b));
    }
    // 284 PlanarConfiguration = 1（chunky：RGB RGB …）
    add16(284, 1);
    if (meta != nullptr) {
        add_ascii(305, meta->software);
        add_ascii(306, meta->date_time);
    }
    // 339 SampleFormat = 1,1,1（unsigned int）
    add16(339, 1, 3);

    // ---- DNG 必需 tag ----
    // 50706 DNGVersion = 1.4.0.0
    {
        detail::ValueBlock b;
        b.tag = 50706;
        b.type = 1;
        b.count = 4;
        b.data = {1, 4, 0, 0};
        blocks.push_back(std::move(b));
    }
    // 50707 DNGBackwardVersion = 1.1.0.0（LinearRaw 自 1.1 起）
    {
        detail::ValueBlock b;
        b.tag = 50707;
        b.type = 1;
        b.count = 4;
        b.data = {1, 1, 0, 0};
        blocks.push_back(std::move(b));
    }
    // 50708 UniqueCameraModel
    {
        std::string model = "LATENT Linear DNG";
        if (meta != nullptr && !meta->model.empty()) model = "LATENT " + meta->model;
        add_ascii(50708, model);
    }
    // 50714 BlackLevel = 0/1 x3（RATIONAL）
    {
        detail::ValueBlock b;
        b.tag = 50714;
        b.type = 5;
        b.count = 3;
        for (int i = 0; i < 3; ++i) {
            detail::put32(b.data, 0);
            detail::put32(b.data, 1);
        }
        blocks.push_back(std::move(b));
    }
    // 50717 WhiteLevel = 65535（线性量程上界，见 kLinearWhite）
    add16(50717, 65535);
    // 50719 DefaultCropOrigin = 0,0
    add32(50719, 0, 2);
    // 50720 DefaultCropSize = w,h（用 LONG，避免 >65535 的宽度被 SHORT 截断）
    {
        detail::ValueBlock b;
        b.tag = 50720;
        b.type = 4;
        b.count = 2;
        detail::put32(b.data, w);
        detail::put32(b.data, h);
        blocks.push_back(std::move(b));
    }
    // 50721 ColorMatrix1：**XYZ → 相机原生 RGB**（DNG 的定义方向），相机空间取线性 sRGB，
    // 所以这里写 sRGB→XYZ 的逆矩阵（D65）。
    {
        static const double kXyzToSrgb[9] = {
            3.2404542, -1.5371385, -0.4985314,
            -0.9692660, 1.8760108, 0.0415560,
            0.0556434, -0.2040259, 1.0572252,
        };
        detail::ValueBlock b;
        b.tag = 50721;
        b.type = 10;  // SRATIONAL
        b.count = 9;
        for (int i = 0; i < 9; ++i) {
            const double v = kXyzToSrgb[i];
            const int32_t num = int32_t(std::lround(v * 1000000.0));
            const int32_t den = 1000000;
            detail::put32(b.data, uint32_t(num));
            detail::put32(b.data, uint32_t(den));
        }
        blocks.push_back(std::move(b));
    }
    // 50728 AsShotNeutral = 1/1,1/1,1/1（交付的是已白平衡的工作空间线性 RGB）
    {
        detail::ValueBlock b;
        b.tag = 50728;
        b.type = 5;
        b.count = 3;
        for (int i = 0; i < 3; ++i) {
            detail::put32(b.data, 1);
            detail::put32(b.data, 1);
        }
        blocks.push_back(std::move(b));
    }
    // 50730 BaselineExposure = +4 EV（SRATIONAL）
    // WhiteLevel=65535 表示**饱和点**，但本文件的数据按 kLinearWhite=16.0 缩放：
    // 线性 1.0 写成 65535/16 = 4096。DNG 规范里没有其它 tag 说明这个 16x 量程，
    // 读图器只能把 4096 当成 1/16 饱和 → 整体暗 log2(16)=4 档（中灰 18% 只剩 1.1%）。
    // BaselineExposure 是「其它处理之前」施加在原始数据上的 EV 增益，这里必须写 +4
    // 才能让 Lightroom 等恢复正确亮度。见 qa_tmp/report-dng.md §6 第 3 条。
    // 值由 kLinearWhite 推出，不能用魔法数 4；改缩放时下面的 static_assert 会拦住。
    static_assert(kLinearWhite == 16.0,
                  "BaselineExposure assumes kLinearWhite == 16.0; update the +4 EV tag "
                  "when changing the scale");
    {
        detail::ValueBlock b;
        b.tag = 50730;
        b.type = 10;  // SRATIONAL
        b.count = 1;
        const int32_t ev_num = int32_t(std::lround(std::log2(kLinearWhite)));  // 16.0 → 4
        detail::put32(b.data, uint32_t(ev_num));
        detail::put32(b.data, 1);  // den = 1 → 精确 4/1
        blocks.push_back(std::move(b));
    }
    // 50778 CalibrationIlluminant1 = 21 (D65)
    add16(50778, 21);

    // TIFF 要求 IFD 按 tag 升序；值区顺序不重要，但每个值区起点要 2 字节对齐。
    std::sort(blocks.begin(), blocks.end(),
              [](const detail::ValueBlock& a, const detail::ValueBlock& b) { return a.tag < b.tag; });
    const uint32_t kFields = uint32_t(blocks.size());
    const uint32_t value_base = 8u + 2u + kFields * 12u + 4u;
    std::vector<uint32_t> value_off(blocks.size(), 0);
    uint32_t cursor = value_base;
    for (size_t i = 0; i < blocks.size(); ++i) {
        cursor = (cursor + 1u) & ~1u;  // word align
        value_off[i] = cursor;
        cursor += uint32_t(blocks[i].data.size());
    }
    const uint32_t data_offset = (cursor + 1u) & ~1u;

    // 条带偏移/字节数（条带在数据区里连续排列）。
    const uint64_t strip_bytes = uint64_t(rows) * w * 6u;
    for (size_t i = 0; i < blocks.size(); ++i) {
        if (blocks[i].tag == 273 || blocks[i].tag == 279) {
            blocks[i].data.clear();
            for (uint32_t s = 0; s < strips; ++s) {
                const uint32_t y0 = s * rows;
                const uint32_t rh = std::min(rows, h - y0);
                const uint32_t bytes = rh * w * 6u;
                detail::put32(blocks[i].data,
                              blocks[i].tag == 273
                                  ? uint32_t(data_offset + uint64_t(s) * strip_bytes)
                                  : bytes);
            }
        }
    }

    // ---- header（约 0.5 KB）----
    std::vector<unsigned char> out;
    out.reserve(size_t(data_offset));
    out.push_back('I');
    out.push_back('I');
    detail::put16(out, 42);
    detail::put32(out, 8);
    detail::put16(out, uint16_t(kFields));
    for (size_t i = 0; i < blocks.size(); ++i) {
        detail::put16(out, blocks[i].tag);
        detail::put16(out, blocks[i].type);
        detail::put32(out, blocks[i].count);
        if (blocks[i].data.size() <= 4u) {
            // 内联值：little-endian 低字节在前，不够补 0。
            unsigned char word[4] = {0, 0, 0, 0};
            std::memcpy(word, blocks[i].data.data(), blocks[i].data.size());
            for (int k = 0; k < 4; ++k) out.push_back(word[k]);
        } else {
            detail::put32(out, value_off[i]);
        }
    }
    detail::put32(out, 0);  // 没有下一个 IFD
    for (size_t i = 0; i < blocks.size(); ++i) {
        while (out.size() < value_off[i]) out.push_back(0);
        out.insert(out.end(), blocks[i].data.begin(), blocks[i].data.end());
    }
    while (out.size() < data_offset) out.push_back(0);

    std::ofstream file(path, std::ios::binary | std::ios::trunc);
    if (!file) return fail("cannot open the DNG for writing");
    file.write(reinterpret_cast<const char*>(out.data()), std::streamsize(out.size()));
    if (!file) return fail("failed to write the DNG header");

    // ---- 条带：一次只驻留 rows 行（24 MP / 6000 宽 → 2.3 MB），绝不整帧 ----
    std::vector<unsigned char> strip((static_cast<size_t>(strip_bytes)));
    const double scale = 65535.0 / kLinearWhite;
    double sum[3] = {0.0, 0.0, 0.0};
    double peak_mb = double(strip.size()) / (1024.0 * 1024.0);
    double rss_peak = detail::rss_mb();
    for (uint32_t s = 0; s < strips; ++s) {
        const uint32_t y0 = s * rows;
        const uint32_t rh = std::min(rows, h - y0);
        unsigned char* dst = strip.data();
        for (uint32_t y = y0; y < y0 + rh; ++y) {
            const uint16_t* src = rgba16 + size_t(y) * stride * 4;
            for (uint32_t x = 0; x < w; ++x) {
                for (int c = 0; c < 3; ++c) {
                    const uint16_t code = src[x * 4 + size_t(c)];
                    sum[c] += double(code);
                    double lin = double(code) / 65535.0;
                    if (opt.decode_cineon) {
                        // Cineon 码 → 线性光；*65535/16 落到 16bit 量程。
                        lin = cineon_decode(lin) * scale;
                    } else {
                        lin = double(code);
                    }
                    double q = std::floor(lin + 0.5);
                    if (q < 0.0) q = 0.0;
                    if (q > 65535.0) q = 65535.0;
                    const uint16_t v = static_cast<uint16_t>(q);
                    *dst++ = static_cast<unsigned char>(v & 0xFF);
                    *dst++ = static_cast<unsigned char>(v >> 8);
                }
            }
        }
        const uint32_t bytes = rh * w * 6u;
        file.write(reinterpret_cast<const char*>(strip.data()), std::streamsize(bytes));
        if (!file) return fail("failed to write a DNG strip");
        const double r = detail::rss_mb();
        if (r > rss_peak) rss_peak = r;
    }
    file.close();
    if (!file) return fail("failed to flush the DNG");

    for (int c = 0; c < 3; ++c) mean_code[c] = pixels ? sum[c] / double(pixels) : 0.0;
    if (out_bytes) *out_bytes = uint64_t(out.size()) + image_bytes;
    if (log_out) {
        char line[192];
        std::snprintf(line, sizeof line,
                      "dng: rows=%u strips=%u peak_mb=%.2f rss_peak_mb=%.2f linear_white=%.1f "
                      "decode=%d bytes=%llu",
                      rows, strips, peak_mb, rss_peak, kLinearWhite, opt.decode_cineon ? 1 : 0,
                      static_cast<unsigned long long>(uint64_t(out.size()) + image_bytes));
        *log_out = line;
    }
    return true;
}

}  // namespace latent_dng

#endif  // LATENT_DNG_WRITER_H_
