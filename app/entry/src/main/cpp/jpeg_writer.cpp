// 导出用 baseline JPEG 编码（固定 4:4:4）。见 jpeg_writer.h 里"为什么自己编码"的说明。
//
// 实现要点（全部按 ITU-T T.81 / JFIF 1.01）：
//   - RGB → YCbCr（BT.601 全范围），三通道 8×8 分块，采样因子恒为 1×1；
//   - 浮点前向 DCT（可分离，两次 8 点变换），量化后四舍五入；
//   - 标准量化表按 IJG 公式随质量缩放（1..100），标准 Huffman 表；
//   - APP1(Exif) 透传调用方给的 TIFF 块；APP2(ICC_PROFILE) 按需分片；
//   - 熵编码后回读 SOF0 自证采样因子，绝不"假设"自己是 4:4:4。
#include "jpeg_writer.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <new>

namespace latent_jpeg {
namespace {

// ---------------------------------------------------------------------------
// 标准表（ITU-T T.81 Annex K）
// ---------------------------------------------------------------------------

// 自然序（行优先）的基准量化表。
const int kLumaQuant[64] = {
    16, 11, 10, 16, 24, 40, 51, 61,
    12, 12, 14, 19, 26, 58, 60, 55,
    14, 13, 16, 24, 40, 57, 69, 56,
    14, 17, 22, 29, 51, 87, 80, 62,
    18, 22, 37, 56, 68, 109, 103, 77,
    24, 35, 55, 64, 81, 104, 113, 92,
    49, 64, 78, 87, 103, 121, 120, 101,
    72, 92, 95, 98, 112, 100, 103, 99,
};

const int kChromaQuant[64] = {
    17, 18, 24, 47, 99, 99, 99, 99,
    18, 21, 26, 66, 99, 99, 99, 99,
    24, 26, 56, 99, 99, 99, 99, 99,
    47, 66, 99, 99, 99, 99, 99, 99,
    99, 99, 99, 99, 99, 99, 99, 99,
    99, 99, 99, 99, 99, 99, 99, 99,
    99, 99, 99, 99, 99, 99, 99, 99,
    99, 99, 99, 99, 99, 99, 99, 99,
};

// zigzag 序号 → 自然序下标（标准 T.81 扫描顺序）。
const uint8_t kZigZag[64] = {
    0, 1, 8, 16, 9, 2, 3, 10,
    17, 24, 32, 25, 18, 11, 4, 5,
    12, 19, 26, 33, 40, 48, 41, 34,
    27, 20, 13, 6, 7, 14, 21, 28,
    35, 42, 49, 56, 57, 50, 43, 36,
    29, 22, 15, 23, 30, 37, 44, 51,
    58, 59, 52, 45, 38, 31, 39, 46,
    53, 60, 61, 54, 47, 55, 62, 63,
};

// Huffman 表：bits[len] = 该码长的符号数（len 1..16），vals = 按码长排列的符号。
const uint8_t kDcLumaBits[17] = {0, 0, 1, 5, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0};
const uint8_t kDcLumaVals[12] = {0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11};

const uint8_t kDcChromaBits[17] = {0, 0, 3, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0};
const uint8_t kDcChromaVals[12] = {0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11};

const uint8_t kAcLumaBits[17] = {0, 0, 2, 1, 3, 3, 2, 4, 3, 5, 5, 4, 4, 0, 0, 1, 125};
const uint8_t kAcLumaVals[162] = {
    0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0a,
    0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17, 0x18, 0x19, 0x1a, 0x21, 0x22, 0x23, 0x24, 0x25,
    0x26, 0x27, 0x28, 0x29, 0x2a, 0x31, 0x32, 0x33, 0x34, 0x35, 0x36, 0x37, 0x38, 0x39, 0x3a,
    0x41, 0x42, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48, 0x49, 0x4a, 0x51, 0x52, 0x53, 0x54, 0x55,
    0x56, 0x57, 0x58, 0x59, 0x5a, 0x61, 0x62, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69, 0x6a,
    0x71, 0x72, 0x73, 0x74, 0x75, 0x76, 0x77, 0x78, 0x79, 0x7a, 0x81, 0x82, 0x83, 0x84, 0x85,
    0x86, 0x87, 0x88, 0x89, 0x8a, 0x91, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9a,
    0xa1, 0xa2, 0xa3, 0xa4, 0xa5, 0xa6, 0xa7, 0xa8, 0xa9, 0xaa, 0xb1, 0xb2, 0xb3, 0xb4, 0xb5,
    0xb6, 0xb7, 0xb8, 0xb9, 0xba, 0xc1, 0xc2, 0xc3, 0xc4, 0xc5, 0xc6, 0xc7, 0xc8, 0xc9, 0xca,
    0xd1, 0xd2, 0xd3, 0xd4, 0xd5, 0xd6, 0xd7, 0xd8, 0xd9, 0xda, 0xe1, 0xe2, 0xe3, 0xe4, 0xe5,
    0xe6, 0xe7, 0xe8, 0xe9, 0xea, 0xf0, 0xf1, 0xf2, 0xf3, 0xf4, 0xf5, 0xf6, 0xf7, 0xf8, 0xf9,
    0xfa,
};

const uint8_t kAcChromaBits[17] = {0, 0, 2, 1, 2, 4, 4, 3, 4, 7, 5, 4, 4, 0, 1, 2, 119};
const uint8_t kAcChromaVals[162] = {
    0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0a,
    0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17, 0x18, 0x19, 0x1a, 0x21, 0x22, 0x23, 0x24, 0x25,
    0x26, 0x27, 0x28, 0x29, 0x2a, 0x31, 0x32, 0x33, 0x34, 0x35, 0x36, 0x37, 0x38, 0x39, 0x3a,
    0x41, 0x42, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48, 0x49, 0x4a, 0x51, 0x52, 0x53, 0x54, 0x55,
    0x56, 0x57, 0x58, 0x59, 0x5a, 0x61, 0x62, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69, 0x6a,
    0x71, 0x72, 0x73, 0x74, 0x75, 0x76, 0x77, 0x78, 0x79, 0x7a, 0x81, 0x82, 0x83, 0x84, 0x85,
    0x86, 0x87, 0x88, 0x89, 0x8a, 0x91, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9a,
    0xa1, 0xa2, 0xa3, 0xa4, 0xa5, 0xa6, 0xa7, 0xa8, 0xa9, 0xaa, 0xb1, 0xb2, 0xb3, 0xb4, 0xb5,
    0xb6, 0xb7, 0xb8, 0xb9, 0xba, 0xc1, 0xc2, 0xc3, 0xc4, 0xc5, 0xc6, 0xc7, 0xc8, 0xc9, 0xca,
    0xd1, 0xd2, 0xd3, 0xd4, 0xd5, 0xd6, 0xd7, 0xd8, 0xd9, 0xda, 0xe1, 0xe2, 0xe3, 0xe4, 0xe5,
    0xe6, 0xe7, 0xe8, 0xe9, 0xea, 0xf0, 0xf1, 0xf2, 0xf3, 0xf4, 0xf5, 0xf6, 0xf7, 0xf8, 0xf9,
    0xfa,
};

struct HuffCode {
    uint16_t code;
    uint8_t len;
};

HuffCode g_dc_luma[256];
HuffCode g_dc_chroma[256];
HuffCode g_ac_luma[256];
HuffCode g_ac_chroma[256];

void build_codes(const uint8_t bits[17], const uint8_t* vals, int count, HuffCode table[256]) {
    uint32_t code = 0;
    int k = 0;
    for (int len = 1; len <= 16; ++len) {
        for (int i = 0; i < bits[len]; ++i) {
            if (k >= count) {
                return;
            }
            table[vals[k]].code = static_cast<uint16_t>(code);
            table[vals[k]].len = static_cast<uint8_t>(len);
            ++code;
            ++k;
        }
        code <<= 1;
    }
}

struct TablesInit {
    TablesInit() {
        build_codes(kDcLumaBits, kDcLumaVals, 12, g_dc_luma);
        build_codes(kDcChromaBits, kDcChromaVals, 12, g_dc_chroma);
        build_codes(kAcLumaBits, kAcLumaVals, 162, g_ac_luma);
        build_codes(kAcChromaBits, kAcChromaVals, 162, g_ac_chroma);
    }
};
const TablesInit g_tables_init;

// DCT 余弦表：cos_tab[u][x] = cos((2x+1)·u·π/16)
double g_cos_tab[8][8];
struct CosInit {
    CosInit() {
        for (int u = 0; u < 8; ++u) {
            for (int x = 0; x < 8; ++x) {
                g_cos_tab[u][x] = std::cos((2.0 * x + 1.0) * u * 3.14159265358979323846 / 16.0);
            }
        }
    }
};
const CosInit g_cos_init;

// ---------------------------------------------------------------------------
// 输出小工具
// ---------------------------------------------------------------------------

void put_u16(std::vector<uint8_t>& out, int v) {
    out.push_back(static_cast<uint8_t>((v >> 8) & 0xFF));
    out.push_back(static_cast<uint8_t>(v & 0xFF));
}

void put_marker(std::vector<uint8_t>& out, uint8_t marker) {
    out.push_back(0xFF);
    out.push_back(marker);
}

/** 写一个无载荷段：FFxx + 长度(=2)。 */
void put_segment(std::vector<uint8_t>& out, uint8_t marker, const uint8_t* body, size_t size) {
    put_marker(out, marker);
    put_u16(out, static_cast<int>(size + 2));
    if (size > 0) {
        out.insert(out.end(), body, body + size);
    }
}

// ---------------------------------------------------------------------------
// 位流（含 0xFF 填充）
// ---------------------------------------------------------------------------

struct BitWriter {
    std::vector<uint8_t>& out;
    uint32_t buf = 0;
    int bits = 0;

    explicit BitWriter(std::vector<uint8_t>& o) : out(o) {}

    void put(uint32_t code, int len) {
        buf = (buf << len) | (code & ((1u << len) - 1u));
        bits += len;
        while (bits >= 8) {
            bits -= 8;
            const uint8_t byte = static_cast<uint8_t>((buf >> bits) & 0xFF);
            out.push_back(byte);
            if (byte == 0xFF) {
                out.push_back(0x00);  // 字节填充，避免被当成标记
            }
        }
    }

    /** 写入 n 位的幅值（负数按 one's complement）。 */
    void put_amplitude(int value, int n) {
        if (n == 0) {
            return;
        }
        const int encoded = value < 0 ? value + (1 << n) - 1 : value;
        put(static_cast<uint32_t>(encoded), n);
    }

    void flush() {
        if (bits > 0) {
            const int pad = 8 - bits;
            put((1u << pad) - 1u, pad);
        }
        buf = 0;
        bits = 0;
    }
};

int bit_length(int v) {
    unsigned int a = v < 0 ? static_cast<unsigned int>(-v) : static_cast<unsigned int>(v);
    int n = 0;
    while (a) {
        a >>= 1;
        ++n;
    }
    return n;
}

// ---------------------------------------------------------------------------
// DCT / 量化
// ---------------------------------------------------------------------------

/** 8×8 浮点前向 DCT，输入是已经 level-shift（-128）的样本。 */
void fdct(const double in[64], double out[64]) {
    double tmp[64];
    // 行变换：tmp[y][u] = 0.5·Cu·Σx in[y][x]·cos
    for (int y = 0; y < 8; ++y) {
        for (int u = 0; u < 8; ++u) {
            double s = 0.0;
            for (int x = 0; x < 8; ++x) {
                s += in[y * 8 + x] * g_cos_tab[u][x];
            }
            const double cu = (u == 0) ? 0.70710678118654752440 : 1.0;
            tmp[y * 8 + u] = 0.5 * cu * s;
        }
    }
    // 列变换
    for (int u = 0; u < 8; ++u) {
        for (int v = 0; v < 8; ++v) {
            double s = 0.0;
            for (int y = 0; y < 8; ++y) {
                s += tmp[y * 8 + u] * g_cos_tab[v][y];
            }
            const double cv = (v == 0) ? 0.70710678118654752440 : 1.0;
            out[v * 8 + u] = 0.5 * cv * s;
        }
    }
}

/** IJG 质量缩放：quality 1..100 → 量化步长 1..255。 */
int scaled_quant(int base, int quality) {
    const int scale = quality < 50 ? 5000 / quality : 200 - quality * 2;
    int v = (base * scale + 50) / 100;
    return std::min(255, std::max(1, v));
}

void quantize(const double in[64], const int q[64], int out[64]) {
    for (int i = 0; i < 64; ++i) {
        const double v = in[i] / static_cast<double>(q[i]);
        out[i] = static_cast<int>(v < 0.0 ? std::ceil(v - 0.5) : std::floor(v + 0.5));
    }
}

// ---------------------------------------------------------------------------
// 熵编码
// ---------------------------------------------------------------------------

void encode_block(BitWriter& bw, const int coef[64], const HuffCode dc_table[256],
                  const HuffCode ac_table[256], int& pred_dc) {
    const int dc = coef[0];
    const int diff = dc - pred_dc;
    pred_dc = dc;
    const int dc_cat = bit_length(diff);
    bw.put(dc_table[dc_cat].code, dc_table[dc_cat].len);
    bw.put_amplitude(diff, dc_cat);

    int run = 0;
    for (int k = 1; k < 64; ++k) {
        const int v = coef[kZigZag[k]];
        if (v == 0) {
            ++run;
            continue;
        }
        while (run > 15) {
            bw.put(ac_table[0xF0].code, ac_table[0xF0].len);  // ZRL
            run -= 16;
        }
        const int cat = bit_length(v);
        const int sym = (run << 4) | cat;
        bw.put(ac_table[sym].code, ac_table[sym].len);
        bw.put_amplitude(v, cat);
        run = 0;
    }
    if (run > 0) {
        bw.put(ac_table[0x00].code, ac_table[0x00].len);  // EOB
    }
}

void append_icc(std::vector<uint8_t>& out, const uint8_t* icc, size_t size, Result& r) {
    // APP2 载荷上限 = 65533（长度字段另占 2 字节），ICC 头 14 字节。
    constexpr size_t kChunk = 65533 - 14;
    const size_t chunks = (size + kChunk - 1) / kChunk;
    for (size_t i = 0; i < chunks; ++i) {
        const size_t offset = i * kChunk;
        const size_t n = std::min(kChunk, size - offset);
        std::vector<uint8_t> body;
        body.reserve(14 + n);
        static const char kId[12] = {'I', 'C', 'C', '_', 'P', 'R', 'O', 'F', 'I', 'L', 'E', '\0'};
        body.insert(body.end(), kId, kId + 12);
        body.push_back(static_cast<uint8_t>(i + 1));
        body.push_back(static_cast<uint8_t>(chunks));
        body.insert(body.end(), icc + offset, icc + offset + n);
        put_segment(out, 0xE2, body.data(), body.size());
    }
    r.icc_bytes = size;
    r.icc_chunks = static_cast<int>(chunks);
}

}  // namespace

bool read_sampling(const uint8_t* jpeg, size_t size, int* h_samp, int* v_samp) {
    if (!jpeg || size < 4 || jpeg[0] != 0xFF || jpeg[1] != 0xD8) {
        return false;
    }
    size_t at = 2;
    while (at + 4 <= size) {
        if (jpeg[at] != 0xFF) {
            return false;
        }
        const uint8_t marker = jpeg[at + 1];
        if (marker == 0xD8 || marker == 0xD9 || marker == 0xDA) {
            return false;
        }
        if (marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) {
            at += 2;
            continue;
        }
        const size_t seg_len = (size_t(jpeg[at + 2]) << 8) | jpeg[at + 3];
        if (seg_len < 2 || at + 2 + seg_len > size) {
            return false;
        }
        const bool is_sof = marker >= 0xC0 && marker <= 0xCF && marker != 0xC4 &&
                            marker != 0xC8 && marker != 0xCC;
        if (is_sof && seg_len >= 8) {
            const size_t nf = jpeg[at + 9];
            if (nf < 1 || at + 10 + 3 > at + 2 + seg_len) {
                return false;
            }
            *h_samp = jpeg[at + 11] >> 4;
            *v_samp = jpeg[at + 11] & 0x0F;
            return *h_samp > 0 && *v_samp > 0;
        }
        at += 2 + seg_len;
    }
    return false;
}

const char* sampling_name(int h_samp, int v_samp) {
    if (h_samp == 1 && v_samp == 1) return "4:4:4";
    if (h_samp == 2 && v_samp == 2) return "4:2:0";
    if (h_samp == 2 && v_samp == 1) return "4:2:2";
    if (h_samp == 1 && v_samp == 2) return "4:4:0";
    return "?";
}

Result encode_rgba8_444(const uint8_t* rgba, int width, int height, int quality,
                        const uint8_t* icc, size_t icc_size,
                        const uint8_t* exif_tiff, size_t exif_size) {
    Result r;
    if (!rgba) {
        r.code = kNullInput;
        r.error = "RGBA 缓冲为空";
        return r;
    }
    if (width <= 0 || height <= 0) {
        r.code = kBadDimensions;
        r.error = "尺寸非法";
        return r;
    }
    // SOF0 用 16 位写宽高，超过 65535 会截断成错误尺寸。
    if (width > 65535 || height > 65535) {
        r.code = kTooLarge;
        r.error = "尺寸超出 JPEG 上限（65535）";
        return r;
    }
    if (quality < kMinQuality) {
        quality = kMinQuality;
    }
    if (quality > kMaxQuality) {
        quality = kMaxQuality;
    }
    r.quality = quality;

    if (icc_size > 0 && !icc) {
        r.code = kIccTooLarge;
        r.error = "ICC 指针为空但长度非零";
        return r;
    }
    if (exif_size > 0 && !exif_tiff) {
        r.code = kExifTooLarge;
        r.error = "EXIF 指针为空但长度非零";
        return r;
    }
    // APP1 载荷 = 2(长度) + 6("Exif\0\0") + TIFF ≤ 65535
    if (exif_size + 2 + 6 > 0xFFFF) {
        r.code = kExifTooLarge;
        r.error = "EXIF 段超过 APP1 上限（65527 字节）";
        return r;
    }
    // APP2 段数最多 255；单段载荷 65533。
    if (icc_size > (65533 - 14) * 255) {
        r.code = kIccTooLarge;
        r.error = "ICC 超过 255 个 APP2 分片的上限";
        return r;
    }

    try {
        const size_t pixels = static_cast<size_t>(width) * static_cast<size_t>(height);
        std::vector<uint8_t> y_plane(pixels);
        std::vector<uint8_t> cb_plane(pixels);
        std::vector<uint8_t> cr_plane(pixels);
        for (size_t i = 0; i < pixels; ++i) {
            const double rr = rgba[i * 4 + 0];
            const double gg = rgba[i * 4 + 1];
            const double bb = rgba[i * 4 + 2];
            const double y = 0.299 * rr + 0.587 * gg + 0.114 * bb;
            const double cb = -0.168736 * rr - 0.331264 * gg + 0.5 * bb + 128.0;
            const double cr = 0.5 * rr - 0.418688 * gg - 0.081312 * bb + 128.0;
            auto clamp8 = [](double v) {
                return static_cast<uint8_t>(v < 0.0 ? 0.0 : (v > 255.0 ? 255.0 : v + 0.5));
            };
            y_plane[i] = clamp8(y);
            cb_plane[i] = clamp8(cb);
            cr_plane[i] = clamp8(cr);
        }

        int q_luma[64];
        int q_chroma[64];
        for (int i = 0; i < 64; ++i) {
            q_luma[i] = scaled_quant(kLumaQuant[i], quality);
            q_chroma[i] = scaled_quant(kChromaQuant[i], quality);
        }

        std::vector<uint8_t>& out = r.bytes;
        out.reserve(pixels + pixels / 2 + 4096);
        put_marker(out, 0xD8);  // SOI

        // APP0 JFIF 1.01（density 1×1，无缩略图）
        {
            static const uint8_t kJfif[14] = {'J', 'F', 'I', 'F', 0, 1, 1, 0, 0, 1, 0, 1, 0, 0};
            put_segment(out, 0xE0, kJfif, sizeof(kJfif));
        }
        // APP1 Exif（TIFF 块透传）
        if (exif_size > 0) {
            std::vector<uint8_t> body;
            body.reserve(6 + exif_size);
            static const uint8_t kExifId[6] = {'E', 'x', 'i', 'f', 0, 0};
            body.insert(body.end(), kExifId, kExifId + 6);
            body.insert(body.end(), exif_tiff, exif_tiff + exif_size);
            put_segment(out, 0xE1, body.data(), body.size());
            r.exif_bytes = exif_size;
        }
        // APP2 ICC（可多片）
        if (icc_size > 0) {
            append_icc(out, icc, icc_size, r);
        }

        // DQT ×2（zigzag 序）
        for (int t = 0; t < 2; ++t) {
            const int* table = (t == 0) ? q_luma : q_chroma;
            uint8_t body[65];
            body[0] = static_cast<uint8_t>(t);  // 8 位精度、表号 t
            for (int i = 0; i < 64; ++i) {
                body[1 + i] = static_cast<uint8_t>(table[kZigZag[i]]);
            }
            put_segment(out, 0xDB, body, sizeof(body));
        }

        // SOF0：3 分量，全部 1×1（4:4:4）
        {
            uint8_t body[15];
            body[0] = 8;  // precision
            body[1] = static_cast<uint8_t>((height >> 8) & 0xFF);
            body[2] = static_cast<uint8_t>(height & 0xFF);
            body[3] = static_cast<uint8_t>((width >> 8) & 0xFF);
            body[4] = static_cast<uint8_t>(width & 0xFF);
            body[5] = 3;
            body[6] = 1;   body[7] = 0x11; body[8] = 0;   // Y
            body[9] = 2;   body[10] = 0x11; body[11] = 1;  // Cb
            body[12] = 3;  body[13] = 0x11; body[14] = 1;  // Cr
            put_segment(out, 0xC0, body, sizeof(body));
        }

        // DHT ×4
        struct HTable {
            uint8_t class_id;
            const uint8_t* bits;
            const uint8_t* vals;
            int count;
        };
        const HTable tables[4] = {
            {0x00, kDcLumaBits, kDcLumaVals, 12},
            {0x10, kAcLumaBits, kAcLumaVals, 162},
            {0x01, kDcChromaBits, kDcChromaVals, 12},
            {0x11, kAcChromaBits, kAcChromaVals, 162},
        };
        for (int t = 0; t < 4; ++t) {
            std::vector<uint8_t> body;
            body.reserve(1 + 16 + tables[t].count);
            body.push_back(tables[t].class_id);
            body.insert(body.end(), tables[t].bits + 1, tables[t].bits + 17);
            body.insert(body.end(), tables[t].vals, tables[t].vals + tables[t].count);
            put_segment(out, 0xC4, body.data(), body.size());
        }

        // SOS
        {
            uint8_t body[12];
            body[0] = 3;
            body[1] = 1; body[2] = 0x00;  // Y: DC0/AC0
            body[3] = 2; body[4] = 0x11;  // Cb: DC1/AC1
            body[5] = 3; body[6] = 0x11;  // Cr: DC1/AC1
            body[7] = 0; body[8] = 63; body[9] = 0;
            put_segment(out, 0xDA, body, 10);
        }

        // 熵编码：每个 8×8 块就是一个 MCU（1×1 采样）
        BitWriter bw(out);
        int pred_y = 0;
        int pred_cb = 0;
        int pred_cr = 0;
        const int bx = (width + 7) / 8;
        const int by = (height + 7) / 8;
        double block[64];
        double freq[64];
        int coef[64];
        for (int my = 0; my < by; ++my) {
            for (int mx = 0; mx < bx; ++mx) {
                for (int c = 0; c < 3; ++c) {
                    const std::vector<uint8_t>& plane =
                        (c == 0) ? y_plane : (c == 1 ? cb_plane : cr_plane);
                    for (int y = 0; y < 8; ++y) {
                        const int sy = std::min(height - 1, my * 8 + y);
                        for (int x = 0; x < 8; ++x) {
                            const int sx = std::min(width - 1, mx * 8 + x);
                            block[y * 8 + x] = static_cast<double>(plane[sy * width + sx]) - 128.0;
                        }
                    }
                    fdct(block, freq);
                    quantize(freq, (c == 0) ? q_luma : q_chroma, coef);
                    if (c == 0) {
                        encode_block(bw, coef, g_dc_luma, g_ac_luma, pred_y);
                    } else if (c == 1) {
                        encode_block(bw, coef, g_dc_chroma, g_ac_chroma, pred_cb);
                    } else {
                        encode_block(bw, coef, g_dc_chroma, g_ac_chroma, pred_cr);
                    }
                }
            }
        }
        bw.flush();
        put_marker(out, 0xD9);  // EOI

        if (out.size() < 128) {
            r.code = kSelfCheckFailed;
            r.error = "编码输出过短";
            r.bytes.clear();
            return r;
        }
        if (!read_sampling(out.data(), out.size(), &r.h_samp, &r.v_samp)) {
            r.code = kSelfCheckFailed;
            r.error = "回读 SOF0 失败";
            r.bytes.clear();
            return r;
        }
        if (r.h_samp != 1 || r.v_samp != 1) {
            r.code = kSelfCheckFailed;
            r.error = std::string("编码器返回了 ") + sampling_name(r.h_samp, r.v_samp);
            r.bytes.clear();
            return r;
        }
        r.ok = true;
        r.code = kOk;
        return r;
    } catch (const std::bad_alloc&) {
        r.code = kOutOfMemory;
        r.error = "内存不足";
        r.bytes.clear();
        return r;
    }
}

}  // namespace latent_jpeg
