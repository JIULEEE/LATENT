// 16bit TIFF 解码器的实现（声明与「为什么自己写」见 tiff16_reader.h）。
//
// 代码组织：① 字节层（读文件 / 小端取数）→ ② IFD 解析与校验（每个拒绝都点名 tag）
// → ③ strip 解压（none / LZW / Deflate）→ ④ predictor 反差分 → ⑤ 三通道展开。
#include "tiff16_reader.h"

#include <cstdio>
#include <cstdlib>
#include <cstring>

#if defined(__has_include)
#if __has_include(<zlib.h>)
#include <zlib.h>
#define LATENT_HAVE_ZLIB 1
#endif
#endif

namespace latent_tiff16 {
namespace {

constexpr uint32_t kMaxPixels = 64000000u;

// ---- ① 字节层 --------------------------------------------------------------

inline uint16_t le16(const unsigned char* p) {
    return static_cast<uint16_t>(p[0] | (p[1] << 8));
}
inline uint32_t le32(const unsigned char* p) {
    return uint32_t(p[0]) | (uint32_t(p[1]) << 8) | (uint32_t(p[2]) << 16) |
           (uint32_t(p[3]) << 24);
}

bool read_file(const std::string& path, std::vector<unsigned char>* out) {
    std::FILE* f = std::fopen(path.c_str(), "rb");
    if (f == nullptr) return false;
    std::fseek(f, 0, SEEK_END);
    const long size = std::ftell(f);
    if (size < 0) {
        std::fclose(f);
        return false;
    }
    std::fseek(f, 0, SEEK_SET);
    out->resize(static_cast<size_t>(size));
    const size_t got = size > 0 ? std::fread(out->data(), 1, out->size(), f) : 0;
    std::fclose(f);
    return got == out->size();
}

// ---- ② IFD 解析 ------------------------------------------------------------

// TIFF 字段类型 → 元素字节数。只认会用到的四种；其它类型按 0（未知，忽略）。
uint32_t type_size(uint16_t type) {
    switch (type) {
        case 1: return 1;  // BYTE
        case 3: return 2;  // SHORT
        case 4: return 4;  // LONG
        case 5: return 8;  // RATIONAL（只可能出现在被我们忽略的 tag 上）
        default: return 0;
    }
}

struct Field {
    uint16_t tag = 0;
    uint16_t type = 0;
    uint32_t count = 0;
    const unsigned char* inline_bytes = nullptr;  // 字段里那 4 字节
    const unsigned char* data = nullptr;          // 指向真实数据（inline 或 offset 处）
};

struct Directory {
    Info info;
    std::vector<uint32_t> strip_offsets;
    std::vector<uint32_t> strip_counts;
    uint32_t rows_per_strip = 0;
    bool has_extra_samples = false;
};

// `bytes` 至少要有 8 字节（probe_bytes 已保证）。
Status parse_ifd(const std::vector<unsigned char>& bytes, Directory* dir) {
    const unsigned char* b = bytes.data();
    const size_t n = bytes.size();
    if (n < 8) return {false, reason::kUnreadable};

    const bool little = b[0] == 'I' && b[1] == 'I';
    const bool big = b[0] == 'M' && b[1] == 'M';
    if (!little && !big) return {false, reason::kBadMagic};
    if (big) return {false, reason::kBigEndian};
    if (le16(b + 2) != 42) return {false, reason::kBadVersion};

    const uint32_t ifd = le32(b + 4);
    if (ifd == 0) return {false, reason::kNoIfd};
    if (size_t(ifd) + 2 > n) return {false, reason::kTruncated};

    const uint16_t count = le16(b + ifd);
    if (size_t(ifd) + 2u + size_t(count) * 12u + 4u > n) return {false, reason::kTruncated};

    // 先把用得上的 tag 收集成 Field，再统一解释（TIFF 的 tag 顺序没有保证）。
    Field bits{}, sp{}, photometric{}, compression{}, sample_format{}, planar{},
        predictor{}, orientation{}, extra{}, tile_w{}, tile_l{}, tile_off{}, transfer{};
    bool has_bits = false, has_sp = false, has_photo = false, has_compression = false,
         has_format = false, has_planar = false, has_predictor = false, has_orient = false,
         has_tile_w = false, has_tile_l = false, has_tile_off = false, has_transfer = false;
    Field width{}, height{}, strip_off{}, strip_cnt{}, rows_per_strip{};

    for (uint16_t i = 0; i < count; ++i) {
        const unsigned char* e = b + ifd + 2u + size_t(i) * 12u;
        Field f;
        f.tag = le16(e);
        f.type = le16(e + 2);
        f.count = le32(e + 4);
        f.inline_bytes = e + 8;
        // 34675 (ICC profile) 只记「存在」：类型是 UNDEFINED(7)、载荷可能几十 KB，我们
        // 不解色管，只用它回答「没写 301 时这份文件到底想表达什么」（见 FR-103）。
        if (f.tag == 34675) {
            dir->info.has_icc = true;
            continue;
        }
        const uint32_t elem = type_size(f.type);
        if (elem == 0) continue;  // 不认识的类型：与我们关心的语义无关
        const uint64_t need = uint64_t(f.count) * elem;
        if (need <= 4) {
            f.data = f.inline_bytes;
        } else {
            const uint32_t off = le32(e + 8);
            if (size_t(off) + need > n) return {false, reason::kTruncated};
            f.data = b + off;
        }
        switch (f.tag) {
            case 256: width = f; break;
            case 257: height = f; break;
            case 258: bits = f; has_bits = true; break;
            case 259: compression = f; has_compression = true; break;
            case 262: photometric = f; has_photo = true; break;
            case 273: strip_off = f; break;
            case 274: orientation = f; has_orient = true; break;
            case 277: sp = f; has_sp = true; break;
            case 278: rows_per_strip = f; break;
            case 279: strip_cnt = f; break;
            case 284: planar = f; has_planar = true; break;
            case 301: transfer = f; has_transfer = true; break;  // TransferFunction
            case 317: predictor = f; has_predictor = true; break;
            case 322: tile_w = f; has_tile_w = true; break;
            case 323: tile_l = f; has_tile_l = true; break;
            case 324: tile_off = f; has_tile_off = true; break;
            case 338: extra = f; dir->has_extra_samples = true; break;
            case 339: sample_format = f; has_format = true; break;
            default: break;
        }
    }

    auto u32 = [](const Field& f) -> uint32_t {
        if (f.type == 3) return le16(f.data);
        return le32(f.data);
    };
    auto vec_u32 = [](const Field& f) {
        std::vector<uint32_t> v;
        v.reserve(f.count);
        for (uint32_t i = 0; i < f.count; ++i) {
            v.push_back(f.type == 3 ? le16(f.data + size_t(i) * 2)
                                    : le32(f.data + size_t(i) * 4));
        }
        return v;
    };

    Info& info = dir->info;
    info.little_endian = true;
    info.tiled = has_tile_w || has_tile_l || has_tile_off;
    if (info.tiled) return {false, reason::kTiled};

    if (width.data == nullptr || height.data == nullptr || !has_photo)
        return {false, reason::kTruncated};
    info.width = u32(width);
    info.height = u32(height);
    // 277 缺省 = 1（TIFF 6.0 默认值；libtiff 写灰度图时会整条省略这个 tag，若把它当
    // “文件缺东西”就会把一堆正常灰度 TIFF 判成截断）。
    info.samples_per_pixel = has_sp ? static_cast<uint16_t>(u32(sp)) : 1;
    // 258 的规范缺省是 1 bit——对我们就等于“位深不是 8/16”，按位深不支持拒绝。
    if (!has_bits) return {false, reason::kBits};
    info.photometric = static_cast<uint16_t>(u32(photometric));
    info.compression = has_compression ? static_cast<uint16_t>(u32(compression)) : 1;
    info.sample_format = has_format ? static_cast<uint16_t>(u32(sample_format)) : 1;
    info.planar_config = has_planar ? static_cast<uint16_t>(u32(planar)) : 1;
    info.predictor = has_predictor ? static_cast<uint16_t>(u32(predictor)) : 1;
    info.orientation = has_orient ? static_cast<uint16_t>(u32(orientation)) : 1;
    // 301 缺省 = 「未指定」，不是「线性」——TIFF 6.0 把缺省留给读者猜，所以这里只
    // 在文件明写「identity(1)」时才敢说线性（FR-103）。
    if (has_transfer) {
        info.has_transfer_function = true;
        info.transfer_function = transfer.count > 0 ? u32(transfer) : 0;
    }
    info.bits_per_sample = static_cast<uint16_t>(u32(bits));

    if (info.width == 0 || info.height == 0) return {false, reason::kTruncated};
    if (uint64_t(info.width) * info.height > kMaxPixels) return {false, reason::kTooLarge};

    // BitsPerSample 有三个分量时必须一致（不一致的 TIFF 我们没见过，也不猜）。
    if (bits.count > 1) {
        const std::vector<uint32_t> all = vec_u32(bits);
        for (uint32_t v : all)
            if (v != all[0]) return {false, reason::kBits};
        info.bits_per_sample = static_cast<uint16_t>(all[0]);
    }

    // 先看 photometric 再看样本数：CMYK 天生 4 通道，若先判 alpha 会把 CMYK 误报成
    // 「4 通道 alpha」，用户看到的拒绝原因就指错了地方。
    switch (info.photometric) {
        case 0: return {false, reason::kPhotometricWhiteIsZero};
        case 3: return {false, reason::kPhotometricPalette};
        case 5: return {false, reason::kPhotometricCmyk};
        case 6: return {false, reason::kPhotometricYcc};
        case 2:
        case 1: break;
        default: return {false, reason::kPhotometricOther};
    }
    if (dir->has_extra_samples) return {false, reason::kExtraSamples};
    if (info.samples_per_pixel == 4) return {false, reason::kAlpha};
    if (info.photometric == 2 && info.samples_per_pixel != 3) return {false, reason::kSamples};
    if (info.photometric == 1 && info.samples_per_pixel != 1) return {false, reason::kSamples};
    if (info.bits_per_sample != 8 && info.bits_per_sample != 16)
        return {false, reason::kBits};
    if (info.sample_format == 3) return {false, reason::kFloat};
    if (info.sample_format != 1 && info.sample_format != 2)
        return {false, reason::kSampleFormat};
    if (info.planar_config != 1) return {false, reason::kPlanar};
    if (info.predictor == 3) return {false, reason::kPredictor};
    if (info.predictor != 1 && info.predictor != 2)
        return {false, "tag 317 (Predictor): only 1 (none) and 2 (horizontal) are supported"};
    switch (info.compression) {
        case 1:
        case 5:
        case 8:
        case 32946: break;
        default: return {false, reason::kCompression};
    }

    if (strip_off.data == nullptr || strip_cnt.data == nullptr) return {false, reason::kNoStrips};
    dir->strip_offsets = vec_u32(strip_off);
    dir->strip_counts = vec_u32(strip_cnt);
    if (dir->strip_offsets.size() != dir->strip_counts.size() ||
        dir->strip_offsets.empty())
        return {false, reason::kNoStrips};
    dir->rows_per_strip = rows_per_strip.data != nullptr ? u32(rows_per_strip) : info.height;
    if (dir->rows_per_strip == 0 || dir->rows_per_strip > info.height)
        dir->rows_per_strip = info.height;

    return {true, {}};
}

// ---- ③ strip 解压 ----------------------------------------------------------

// MSB-first 位读取器（LZW 用的位序；TIFF 的 LZW 与 Deflate 都是高位在前）。
struct MsbBits {
    const unsigned char* p = nullptr;
    size_t n = 0;
    size_t pos = 0;
    uint32_t buf = 0;
    int bits = 0;

    bool get(int need, uint32_t* out) {
        while (bits < need) {
            if (pos >= n) return false;
            buf = (buf << 8) | p[pos++];
            bits += 8;
        }
        *out = (buf >> (bits - need)) & ((uint32_t(1) << need) - 1u);
        bits -= need;
        return true;
    }
};

// TIFF 的 LZW：9..12 bit、MSB 先出、Clear=256 / EOI=257、**提前一位换宽**
// （libtiff 的 `maxcode = MAXCODE(nbits) - 1`：9 bit 用满 510 就升到 10 bit）。
bool lzw_decode(const unsigned char* src, size_t n, std::vector<unsigned char>* out) {
    constexpr int kClear = 256;
    constexpr int kEoi = 257;
    std::vector<uint16_t> prefix(4096, 0);
    std::vector<uint8_t> suffix(4096, 0);
    std::vector<uint16_t> length(4096, 0);
    for (int i = 0; i < 256; ++i) {
        prefix[size_t(i)] = 0xFFFF;
        suffix[size_t(i)] = static_cast<uint8_t>(i);
        length[size_t(i)] = 1;
    }

    MsbBits r;
    r.p = src;
    r.n = n;
    int nbits = 9;
    int next = 258;
    int maxcode = (1 << nbits) - 2;
    int prev = -1;
    std::vector<uint8_t> stack;
    stack.reserve(4096);

    for (;;) {
        uint32_t code = 0;
        if (!r.get(nbits, &code)) return false;
        if (code == uint32_t(kEoi)) break;
        if (code == uint32_t(kClear)) {
            nbits = 9;
            next = 258;
            maxcode = (1 << nbits) - 2;
            prev = -1;
            continue;
        }
        if (prev < 0) {
            if (code > 255) return false;
            out->push_back(static_cast<uint8_t>(code));
            prev = int(code);
            continue;
        }
        // 先按 code 展开成字节（code == next 时是 KwKwK 情形）。
        int cur = int(code);
        bool kwkwk = false;
        if (cur >= next) {
            if (cur != next) return false;
            kwkwk = true;
            cur = prev;
        }
        stack.clear();
        for (int c = cur; c != 0xFFFF && c >= 0; c = prefix[size_t(c)]) {
            stack.push_back(suffix[size_t(c)]);
            if (stack.size() > 4096) return false;
        }
        for (auto it = stack.rbegin(); it != stack.rend(); ++it) out->push_back(*it);
        if (kwkwk) out->push_back(stack.back());

        // 新词条 = prev 的串 + code 串的首字节。
        if (next < 4096) {
            prefix[size_t(next)] = static_cast<uint16_t>(prev);
            suffix[size_t(next)] = stack.back();
            length[size_t(next)] = static_cast<uint16_t>(length[size_t(prev)] + 1);
            ++next;
            if (next > maxcode && nbits < 12) {
                ++nbits;
                maxcode = (1 << nbits) - 2;
            }
        }
        prev = int(code);
    }
    return true;
}

// TIFF 的 Deflate 有两种真实写法：Adobe Deflate(8) 的历史实现（libtiff 的 tif_zip.c）
// 输出的是**带 zlib 头**的流，而不少写盘器输出的是裸 deflate。libtiff 自己两种都吃，
// 所以这里先试裸 deflate(-15)，失败再试带 zlib 头(15)——只为兼容，不猜内容。
bool deflate_inflate(const unsigned char* src, size_t n, int window_bits,
                     std::vector<unsigned char>* out) {
    z_stream s;
    std::memset(&s, 0, sizeof s);
    if (inflateInit2(&s, window_bits) != Z_OK) return false;
    s.next_in = const_cast<Bytef*>(src);
    s.avail_in = static_cast<uInt>(n);
    out->clear();
    unsigned char chunk[65536];
    int rc = Z_OK;
    bool saw_end = false;
    do {
        s.next_out = chunk;
        s.avail_out = sizeof chunk;
        rc = inflate(&s, Z_NO_FLUSH);
        if (rc != Z_OK && rc != Z_STREAM_END) break;
        out->insert(out->end(), chunk, chunk + (sizeof chunk - s.avail_out));
        if (rc == Z_STREAM_END) {
            saw_end = true;
            break;
        }
        if (s.avail_in == 0 && s.avail_out != 0) break;  // 流没结束但输入用完了
    } while (true);
    inflateEnd(&s);
    if (!saw_end) out->clear();
    return saw_end;
}

bool deflate_decode(const unsigned char* src, size_t n, std::vector<unsigned char>* out) {
#ifdef LATENT_HAVE_ZLIB
    if (deflate_inflate(src, n, -15, out)) return true;
    return deflate_inflate(src, n, 15, out);
#else
    (void)src;
    (void)n;
    (void)out;
    return false;  // 没有 zlib：编译期缺依赖，运行时明确失败（不静默降级）
#endif
}

// ---- ④ predictor 反差分 ----------------------------------------------------

// TIFF Predictor=2：每行按样本做水平差分。行首若干样本保持原值。
void undo_predictor(uint8_t* row, uint32_t row_samples, uint32_t bytes_per_sample,
                    uint32_t spp) {
    if (bytes_per_sample == 1) {
        for (uint32_t i = spp; i < row_samples; ++i) row[i] = uint8_t(row[i] + row[i - spp]);
    } else {
        uint16_t* v = reinterpret_cast<uint16_t*>(row);
        for (uint32_t i = spp; i < row_samples; ++i) {
            v[i] = static_cast<uint16_t>(v[i] + v[i - spp]);
        }
    }
}

}  // namespace

// ---- ⑤ 对外：解 tag / 解像素 ------------------------------------------------

Status probe_bytes(const std::vector<unsigned char>& bytes, Info* info) {
    Directory dir;
    const Status st = parse_ifd(bytes, &dir);
    if (!st.ok) return st;
    if (info) *info = dir.info;
    return {true, {}};
}

Status decode_bytes(const std::vector<unsigned char>& bytes, Image* image) {
    Directory dir;
    Status st = parse_ifd(bytes, &dir);
    if (!st.ok) return st;

    const Info& info = dir.info;
    const uint32_t spp = info.samples_per_pixel;
    const uint32_t bytes_per_sample = info.bits_per_sample / 8u;
    const uint32_t row_bytes = info.width * spp * bytes_per_sample;
    const uint64_t total_samples = uint64_t(info.width) * info.height * spp;

    std::vector<uint16_t> samples;
    samples.reserve(size_t(total_samples));

    uint32_t row_base = 0;  // 当前 strip 覆盖到的行号
    for (size_t s = 0; s < dir.strip_offsets.size(); ++s) {
        const uint32_t off = dir.strip_offsets[s];
        const uint32_t cnt = dir.strip_counts[s];
        if (size_t(off) + cnt > bytes.size()) return {false, reason::kTruncated};
        const unsigned char* p = bytes.data() + off;

        std::vector<unsigned char> raw;
        if (info.compression == 1) {
            raw.assign(p, p + cnt);
        } else if (info.compression == uint16_t(Compression::Lzw)) {
            if (!lzw_decode(p, cnt, &raw)) return {false, reason::kLzwCorrupt};
        } else {
            if (!deflate_decode(p, cnt, &raw)) return {false, reason::kDeflateCorrupt};
        }

        const uint32_t rows_here =
            (row_base + dir.rows_per_strip <= info.height) ? dir.rows_per_strip
                                                          : info.height - row_base;
        const size_t need = size_t(row_bytes) * rows_here;
        if (raw.size() < need) return {false, reason::kSizeMismatch};
        if (info.predictor == 2) {
            for (uint32_t y = 0; y < rows_here; ++y) {
                undo_predictor(raw.data() + size_t(y) * row_bytes,
                               info.width * spp, bytes_per_sample, spp);
            }
        }
        for (uint32_t y = 0; y < rows_here; ++y) {
            const unsigned char* row = raw.data() + size_t(y) * row_bytes;
            if (bytes_per_sample == 1) {
                for (uint32_t i = 0; i < info.width * spp; ++i)
                    samples.push_back(row[i]);
            } else {
                const uint16_t* v = reinterpret_cast<const uint16_t*>(row);
                for (uint32_t i = 0; i < info.width * spp; ++i) samples.push_back(v[i]);
            }
        }
        row_base += rows_here;
        if (row_base >= info.height) break;
    }
    if (samples.size() != size_t(total_samples)) return {false, reason::kSizeMismatch};

    // 三通道展开。灰度用同一个值复制三份——引擎只要 RGB。
    image->info = info;
    image->rgb.resize(size_t(info.width) * info.height * 3);
    if (spp == 3) {
        std::memcpy(image->rgb.data(), samples.data(), samples.size() * sizeof(uint16_t));
    } else {
        for (size_t i = 0, n = size_t(info.width) * info.height; i < n; ++i) {
            const uint16_t g = samples[i];
            image->rgb[i * 3 + 0] = g;
            image->rgb[i * 3 + 1] = g;
            image->rgb[i * 3 + 2] = g;
        }
    }
    return {true, {}};
}

Status probe_file(const std::string& path, Info* info) {
    std::vector<unsigned char> bytes;
    if (!read_file(path, &bytes)) return {false, reason::kUnreadable};
    return probe_bytes(bytes, info);
}

Status decode_file(const std::string& path, Image* image) {
    std::vector<unsigned char> bytes;
    if (!read_file(path, &bytes)) return {false, reason::kUnreadable};
    return decode_bytes(bytes, image);
}

}  // namespace latent_tiff16
