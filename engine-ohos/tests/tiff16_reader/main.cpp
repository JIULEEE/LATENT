// 做什么：`tiff16_reader` 的宿主任主单测（不需要设备、不需要 OHOS NDK）。
//   ① 用本文件里的 TIFF 写手造 4 个样本：无压缩 16bit RGB（多 strip）、Deflate+predictor2
//      16bit RGB、LZW 16bit RGB、Gray8——断言解码后**逐点等于原值**（误差 0）；
//   ② 用 libtiff（经 Pillow）压出来的 fixture 反解——这是外部真值，专门钉死 LZW 的
//      「提前一位换宽」与 raw deflate 这两处容易自洽跑偏的约定；
//   ③ 4 个非法样本断言**逐字**命中预期 reason（tiled / CMYK / 4 通道 alpha / 大端 / 浮点）。
// 为什么不用引擎的 `io/image_writer.cpp` 造样本：它只有 Windows 分支，而且拿写盘器造读盘样本
//   等于让两边共用一个错误假设；单测要的是「一份独立的字节构造」。
#include <algorithm>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

#include <zlib.h>

#include "colourConvert.h"
#include "linear_input.h"
#include "tiff16_reader.h"

namespace {

int g_pass = 0;
int g_fail = 0;
std::string g_section;

void check(bool ok, const std::string& what, const std::string& detail = "") {
    if (ok) {
        ++g_pass;
        return;
    }
    ++g_fail;
    std::printf("FAIL   [%s] %s", g_section.c_str(), what.c_str());
    if (!detail.empty()) std::printf("  -> %s", detail.c_str());
    std::printf("\n");
}

void section(const char* name) {
    g_section = name;
    std::printf("== %s\n", name);
}

// ---- 字节工具 --------------------------------------------------------------

void put16(std::string& s, uint16_t v) {
    s.push_back(static_cast<char>(v & 0xff));
    s.push_back(static_cast<char>((v >> 8) & 0xff));
}
void put32(std::string& s, uint32_t v) {
    for (int i = 0; i < 4; ++i) s.push_back(static_cast<char>((v >> (8 * i)) & 0xff));
}
// ---- LZW 编码器（TIFF 约定：MSB 先出、9..12bit、**提前一位换宽**、CLEAR=256/EOI=257）----

struct BitWriter {
    std::string out;
    uint32_t buf = 0;
    int bits = 0;
    void put(uint32_t code, int nbits) {
        buf = (buf << nbits) | (code & ((uint32_t(1) << nbits) - 1u));
        bits += nbits;
        while (bits >= 8) {
            out.push_back(static_cast<char>((buf >> (bits - 8)) & 0xff));
            bits -= 8;
        }
    }
    void flush() {
        if (bits > 0) {
            out.push_back(static_cast<char>((buf << (8 - bits)) & 0xff));
            bits = 0;
        }
    }
};

std::string lzw_encode(const std::string& in) {
    constexpr int kClear = 256;
    constexpr int kEoi = 257;
    BitWriter w;
    std::vector<int32_t> dict(size_t(4096) * 256, -1);
    int nbits = 9;
    int maxcode = (1 << nbits) - 2;  // 与解码器同一条早期换宽规则
    int next = 258;
    w.put(kClear, nbits);
    if (in.empty()) {
        w.put(kEoi, nbits);
        w.flush();
        return w.out;
    }
    int cur = static_cast<unsigned char>(in[0]);
    for (size_t i = 1; i < in.size(); ++i) {
        const int b = static_cast<unsigned char>(in[i]);
        const int32_t hit = dict[size_t(cur) * 256 + size_t(b)];
        if (hit >= 0) {
            cur = hit;
            continue;
        }
        w.put(static_cast<uint32_t>(cur), nbits);
        if (next < 4096) {
            dict[size_t(cur) * 256 + size_t(b)] = next;
            ++next;
            if (next > maxcode && nbits < 12) {
                ++nbits;
                maxcode = (1 << nbits) - 2;
            }
        } else {
            w.put(kClear, nbits);
            std::fill(dict.begin(), dict.end(), -1);
            next = 258;
            nbits = 9;
            maxcode = (1 << nbits) - 2;
        }
        cur = b;
    }
    w.put(static_cast<uint32_t>(cur), nbits);
    w.put(kEoi, nbits);
    w.flush();
    return w.out;
}

std::string deflate_raw(const std::string& in) {
    z_stream z;
    std::memset(&z, 0, sizeof z);
    // -15 = raw deflate（TIFF 的 Adobe Deflate 不带 zlib 头）。
    if (deflateInit2(&z, 6, Z_DEFLATED, -15, 8, Z_DEFAULT_STRATEGY) != Z_OK) return std::string();
    std::string out;
    out.resize(in.size() + 64);
    z.next_in = reinterpret_cast<Bytef*>(const_cast<char*>(in.data()));
    z.avail_in = static_cast<uInt>(in.size());
    z.next_out = reinterpret_cast<Bytef*>(&out[0]);
    z.avail_out = static_cast<uInt>(out.size());
    const int rc = deflate(&z, Z_FINISH);
    const size_t produced = out.size() - z.avail_out;
    deflateEnd(&z);
    if (rc != Z_STREAM_END) return std::string();
    out.resize(produced);
    return out;
}

// ---- TIFF 写手（只为造样本；故意把 tag 写全，好让解码器走真实分支）----------

struct TiffSpec {
    uint32_t width = 0;
    uint32_t height = 0;
    uint16_t spp = 3;
    uint16_t bits = 16;
    uint16_t photometric = 2;
    uint16_t compression = 1;
    uint16_t predictor = 1;
    uint16_t sample_format = 1;
    uint32_t rows_per_strip = 0;  // 0 = 一条 strip 装下全图
    bool add_tile_tags = false;   // 非法样本：只为触发 tiled 拒绝
    bool big_endian = false;      // 非法样本：只为触发大端拒绝
    int transfer_function = -1;   // FR-103：>=0 时写 tag 301（1 = identity ⇒ 线性）
    bool add_icc = false;         // FR-103：写一个 132 字节的假 ICC（type 7 = UNDEFINED）
    std::vector<uint16_t> samples;  // 行主序、已按 spp 展开、未做 predictor
};

struct Entry {
    uint16_t tag = 0;
    uint16_t type = 0;
    uint32_t count = 0;
    std::string data;  // count * elem_size 字节（小端）
};

Entry mk_shorts(uint16_t tag, const std::vector<uint16_t>& v) {
    Entry e;
    e.tag = tag;
    e.type = 3;
    e.count = static_cast<uint32_t>(v.size());
    for (uint16_t x : v) put16(e.data, x);
    return e;
}
Entry mk_longs(uint16_t tag, const std::vector<uint32_t>& v) {
    Entry e;
    e.tag = tag;
    e.type = 4;
    e.count = static_cast<uint32_t>(v.size());
    for (uint32_t x : v) put32(e.data, x);
    return e;
}

Entry mk_undefined(uint16_t tag, size_t n) {
    Entry e;
    e.tag = tag;
    e.type = 7;  // UNDEFINED（ICC profile 就是这个类型）
    e.count = static_cast<uint32_t>(n);
    for (size_t i = 0; i < n; ++i) e.data.push_back(static_cast<char>(i & 0xFF));
    return e;
}

std::string build_tiff(const TiffSpec& s) {
    const uint32_t spp = s.spp;
    const uint32_t bps = s.bits / 8u;
    uint32_t rps = s.rows_per_strip != 0 ? s.rows_per_strip : s.height;
    if (rps > s.height) rps = s.height;
    const uint32_t nstrips = (s.height + rps - 1) / rps;

    // ① 每条 strip 的压缩后字节（含 predictor 正变换：encoder 侧做差分）。
    std::vector<std::string> strips;
    for (uint32_t y0 = 0; y0 < s.height; y0 += rps) {
        const uint32_t rows = std::min(rps, s.height - y0);
        std::string raw;
        for (uint32_t y = y0; y < y0 + rows; ++y) {
            std::vector<uint32_t> row(size_t(s.width) * spp);
            for (uint32_t i = 0; i < s.width * spp; ++i)
                row[i] = s.samples[size_t(y) * s.width * spp + i];
            if (s.predictor == 2) {
                const uint32_t mask = s.bits == 16 ? 0xFFFFu : 0xFFu;
                for (size_t i = row.size(); i > spp; --i)
                    row[i - 1] = (row[i - 1] - row[i - 1 - spp]) & mask;
            }
            for (uint32_t v : row) {
                if (bps == 1)
                    raw.push_back(static_cast<char>(v & 0xff));
                else
                    put16(raw, static_cast<uint16_t>(v));
            }
        }
        if (s.compression == 1)
            strips.push_back(raw);
        else if (s.compression == 5)
            strips.push_back(lzw_encode(raw));
        else
            strips.push_back(deflate_raw(raw));
    }

    // ② IFD 条目（按 tag 升序，和 libtiff 的输出一致）。
    std::vector<Entry> entries;
    entries.push_back(mk_longs(256, {s.width}));
    entries.push_back(mk_longs(257, {s.height}));
    entries.push_back(mk_shorts(258, std::vector<uint16_t>(spp, s.bits)));
    entries.push_back(mk_shorts(259, {s.compression}));
    entries.push_back(mk_shorts(262, {s.photometric}));
    entries.push_back(mk_longs(273, std::vector<uint32_t>(nstrips, 0)));  // 稍后 patch
    entries.push_back(mk_shorts(274, {1}));
    entries.push_back(mk_shorts(277, {s.spp}));
    entries.push_back(mk_longs(278, {rps}));
    std::vector<uint32_t> counts;
    for (const std::string& t : strips) counts.push_back(static_cast<uint32_t>(t.size()));
    entries.push_back(mk_longs(279, counts));
    entries.push_back(mk_shorts(284, {1}));
    entries.push_back(mk_shorts(317, {s.predictor}));
    entries.push_back(mk_shorts(339, std::vector<uint16_t>(spp, s.sample_format)));
    // FR-103：301 = TransferFunction（1 = identity，即数据本身就是线性的）。
    if (s.transfer_function >= 0)
        entries.push_back(mk_shorts(301, {static_cast<uint16_t>(s.transfer_function)}));
    // FR-103：34675 = ICC profile（type 7）。解码器只记「存在」，不解析。
    if (s.add_icc) entries.push_back(mk_undefined(34675, 132));
    if (s.add_tile_tags) {
        entries.push_back(mk_longs(322, {s.width}));
        entries.push_back(mk_longs(323, {s.height}));
        entries.push_back(mk_longs(324, {0}));
    }
    std::sort(entries.begin(), entries.end(),
              [](const Entry& a, const Entry& b) { return a.tag < b.tag; });

    // ③ 布局：header(8) | IFD | 大于 4 字节的 tag 值 | strip 数据
    const size_t ifd_off = 8;
    const size_t ifd_size = 2 + entries.size() * 12 + 4;
    size_t extra = ifd_off + ifd_size;
    std::vector<size_t> extra_at(entries.size(), 0);
    for (size_t i = 0; i < entries.size(); ++i) {
        if (entries[i].data.size() > 4) {
            extra_at[i] = extra;
            extra += entries[i].data.size();
        }
    }
    size_t strip_at = extra;
    std::vector<uint32_t> strip_offsets;
    for (const std::string& t : strips) {
        strip_offsets.push_back(static_cast<uint32_t>(strip_at));
        strip_at += t.size();
    }
    // StripOffsets 是 entries 里的 tag 273：直接把真实偏移填进去。
    for (Entry& e : entries) {
        if (e.tag != 273) continue;
        e.data.clear();
        for (uint32_t off : strip_offsets) put32(e.data, off);
    }

    // ④ 落字节
    std::string out;
    out.push_back(s.big_endian ? 'M' : 'I');
    out.push_back(s.big_endian ? 'M' : 'I');
    put16(out, 42);
    put32(out, static_cast<uint32_t>(ifd_off));
    put16(out, static_cast<uint16_t>(entries.size()));
    for (size_t i = 0; i < entries.size(); ++i) {
        const Entry& e = entries[i];
        put16(out, e.tag);
        put16(out, e.type);
        put32(out, e.count);
        if (e.data.size() > 4)
            put32(out, static_cast<uint32_t>(extra_at[i]));
        else {
            std::string v = e.data;
            v.resize(4, '\0');
            out += v;
        }
    }
    put32(out, 0);  // 没有下一个 IFD
    for (size_t i = 0; i < entries.size(); ++i)
        if (entries[i].data.size() > 4) out += entries[i].data;
    for (const std::string& t : strips) out += t;
    return out;
}

// ---- 断言工具 --------------------------------------------------------------

bool write_tmp(const std::string& path, const std::string& bytes) {
    std::FILE* f = std::fopen(path.c_str(), "wb");
    if (f == nullptr) return false;
    const size_t n = std::fwrite(bytes.data(), 1, bytes.size(), f);
    std::fclose(f);
    return n == bytes.size();
}

void expect_pixels(const std::string& tag, const latent_tiff16::Image& img,
                   const std::vector<uint32_t>& want_rgb, uint32_t w, uint32_t h) {
    check(img.info.width == w && img.info.height == h, tag + ": 尺寸",
          std::to_string(img.info.width) + "x" + std::to_string(img.info.height));
    if (img.rgb.size() != want_rgb.size()) {
        check(false, tag + ": 三通道缓冲长度",
              std::to_string(img.rgb.size()) + " vs " + std::to_string(want_rgb.size()));
        return;
    }
    for (size_t i = 0; i < want_rgb.size(); ++i) {
        if (img.rgb[i] != uint16_t(want_rgb[i])) {
            check(false, tag + ": 像素不符",
                  "idx " + std::to_string(i) + " got " + std::to_string(img.rgb[i]) +
                      " want " + std::to_string(want_rgb[i]));
            return;
        }
    }
    check(true, tag + ": " + std::to_string(want_rgb.size()) + " 个通道值逐点相等");
}

void expect_reject(const std::string& tag, const std::string& path, const char* want_reason) {
    latent_tiff16::Info info;
    const latent_tiff16::Status st = latent_tiff16::probe_file(path, &info);
    check(!st.ok, tag + ": 应被拒绝但被接受了");
    if (st.ok) return;
    check(st.reason == want_reason, tag + ": reason 原文",
          "got 「" + st.reason + "」 want 「" + std::string(want_reason) + "」");
    if (st.reason == want_reason) std::printf("       -- %-22s reason: %s\n", tag.c_str(), st.reason.c_str());
    // decode_file 也必须给同样的 reason（probe 与 decode 共用同一个 parse_ifd）
    latent_tiff16::Image img;
    const latent_tiff16::Status st2 = latent_tiff16::decode_file(path, &img);
    check(!st2.ok && st2.reason == want_reason, tag + ": decode 路径 reason 一致", st2.reason);
}

}  // namespace

int main(int argc, char** argv) {
    const std::string out_dir = argc > 1 ? argv[1] : ".";
    const std::string fixtures = argc > 2 ? argv[2] : out_dir;

    // ---- ① 自造样本 --------------------------------------------------------
    section("自造样本往返（误差 0）");
    // 期望像素：故意含 65535 / 257 / 32768 这类「8bit 化会撞车或截断」的值。
    const std::vector<uint32_t> rgb16 = {
        65535, 257,   32768,   // 8bit 化会变 255,1,128 —— 257 与 1 会撞
        0,     1,     65534,   // 1 与 0 在 8bit 后不可区分
        12345, 54321, 7,       //
        256,   511,   1023,    // 4 个值 8bit 后全变 1 或 2
        65534, 2,     40000,   //
        9,     10,    11,      //
    };

    {
        TiffSpec s;
        s.width = 3;
        s.height = 2;
        s.spp = 3;
        s.bits = 16;
        s.photometric = 2;
        s.compression = 1;
        s.rows_per_strip = 1;  // 2 条 strip：验多 strip 拼接
        s.samples = {65535, 257, 32768, 0, 1, 65534, 12345, 54321, 7,
                     256,   511, 1023,  65534, 2, 40000, 9, 10, 11};
        // 3x2 = 6 像素 × 3 = 18 个样本；上面只给了 18 个 ✓
        const std::string path = out_dir + "/t_none16.tiff";
        check(write_tmp(path, build_tiff(s)), "写 t_none16.tiff");
        latent_tiff16::Image img;
        const latent_tiff16::Status st = latent_tiff16::decode_file(path, &img);
        check(st.ok, "t_none16: 解码", st.reason);
        if (st.ok) {
            check(img.info.bits_per_sample == 16, "t_none16: bitsPerSample=16");
            check(img.info.compression == 1, "t_none16: compression=none");
            expect_pixels("t_none16", img, rgb16, 3, 2);
        }
    }
    {
        TiffSpec s;
        s.width = 3;
        s.height = 2;
        s.compression = 8;
        s.predictor = 2;  // Deflate + 水平差分：验 undo_predictor
        s.samples = {65535, 257, 32768, 0, 1, 65534, 12345, 54321, 7,
                     256,   511, 1023,  65534, 2, 40000, 9, 10, 11};
        const std::string path = out_dir + "/t_deflate16.tiff";
        check(write_tmp(path, build_tiff(s)), "写 t_deflate16.tiff");
        latent_tiff16::Image img;
        const latent_tiff16::Status st = latent_tiff16::decode_file(path, &img);
        check(st.ok, "t_deflate16: 解码", st.reason);
        if (st.ok) {
            check(img.info.compression == 8, "t_deflate16: compression=Deflate");
            check(img.info.predictor == 2, "t_deflate16: predictor=2");
            expect_pixels("t_deflate16", img, rgb16, 3, 2);
        }
    }
    {
        TiffSpec s;
        s.width = 3;
        s.height = 2;
        s.compression = 5;
        s.samples = {65535, 257, 32768, 0, 1, 65534, 12345, 54321, 7,
                     256,   511, 1023,  65534, 2, 40000, 9, 10, 11};
        const std::string path = out_dir + "/t_lzw16.tiff";
        check(write_tmp(path, build_tiff(s)), "写 t_lzw16.tiff");
        latent_tiff16::Image img;
        const latent_tiff16::Status st = latent_tiff16::decode_file(path, &img);
        check(st.ok, "t_lzw16: 解码", st.reason);
        if (st.ok) {
            check(img.info.compression == 5, "t_lzw16: compression=LZW");
            expect_pixels("t_lzw16", img, rgb16, 3, 2);
        }
    }
    {
        TiffSpec s;
        s.width = 4;
        s.height = 2;
        s.spp = 1;
        s.bits = 8;
        s.photometric = 1;  // Gray → 复制三通道
        s.samples = {0, 1, 2, 127, 128, 200, 254, 255};
        const std::string path = out_dir + "/t_gray8.tiff";
        check(write_tmp(path, build_tiff(s)), "写 t_gray8.tiff");
        latent_tiff16::Image img;
        const latent_tiff16::Status st = latent_tiff16::decode_file(path, &img);
        check(st.ok, "t_gray8: 解码", st.reason);
        if (st.ok) {
            check(img.info.bits_per_sample == 8, "t_gray8: bitsPerSample=8");
            check(img.info.samples_per_pixel == 1, "t_gray8: samplesPerPixel=1");
            std::vector<uint32_t> want;
            for (uint32_t v : s.samples) {
                want.push_back(v);
                want.push_back(v);
                want.push_back(v);
            }
            expect_pixels("t_gray8", img, want, 4, 2);
        }
    }

    // ---- ② 外部真值（libtiff 压的位流）------------------------------------
    section("libtiff fixture（外部真值：LZW 提早换宽 / raw deflate）");
    auto check_fixture = [&](const char* name, const std::vector<uint32_t>& want1ch,
                             uint32_t w, uint32_t h) {
        const std::string path = fixtures + "/" + name;
        latent_tiff16::Image img;
        const latent_tiff16::Status st = latent_tiff16::decode_file(path, &img);
        check(st.ok, std::string(name) + ": 解码", st.reason);
        if (!st.ok) return;
        std::vector<uint32_t> want;
        for (uint32_t v : want1ch) {
            want.push_back(v);
            want.push_back(v);
            want.push_back(v);
        }
        expect_pixels(name, img, want, w, h);
    };
    check_fixture("pil_lzw_gray16.tiff",
                  {0, 1, 255, 256, 257, 32768, 65534, 65535, 1000, 2000, 3000, 4000, 5000, 6000,
                   7000, 8000, 65535, 65535, 65535, 65535, 257, 257, 257, 257, 9, 99, 999, 9999,
                   9999, 9999, 99, 9},
                  8, 4);
    check_fixture("pil_deflate_gray16.tiff",
                  {0, 1, 255, 256, 257, 32768, 65534, 65535, 1000, 2000, 3000, 4000, 5000, 6000,
                   7000, 8000, 65535, 65535, 65535, 65535, 257, 257, 257, 257, 9, 99, 999, 9999,
                   9999, 9999, 99, 9},
                  8, 4);
    check_fixture("pil_lzw_gray8.tiff",
                  {0, 1, 2, 127, 128, 200, 254, 255, 3, 4, 5, 6, 7, 8, 9, 10, 255, 255, 255, 255,
                   128, 128, 128, 128, 11, 22, 33, 44, 44, 44, 22, 11},
                  8, 4);
    {
        // 96×96：位流足够长，LZW 会经历 9→10→11→12 bit 与 CLEAR；像素由 LCG 公式给出。
        const uint32_t W = 96, H = 96;
        std::vector<uint32_t> want(W * H);
        for (uint32_t i = 0; i < W * H; ++i) want[i] = (i * 2654435761u) & 0xFFFFu;
        check_fixture("pil_lzw_gray16_big.tiff", want, W, H);
        check_fixture("pil_deflate_gray16_big.tiff", want, W, H);
    }

    // ---- ③ 非法样本 --------------------------------------------------------
    section("非法样本拒绝（reason 逐字）");
    {
        TiffSpec s;
        s.width = 3;
        s.height = 2;
        s.add_tile_tags = true;
        s.samples = {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18};
        const std::string p = out_dir + "/t_bad_tiled.tiff";
        write_tmp(p, build_tiff(s));
        expect_reject("tiled", p, latent_tiff16::reason::kTiled);
    }
    {
        TiffSpec s;
        s.width = 2;
        s.height = 1;
        s.spp = 4;
        s.photometric = 5;  // CMYK
        s.samples = {1, 2, 3, 4, 5, 6, 7, 8};
        const std::string p = out_dir + "/t_bad_cmyk.tiff";
        write_tmp(p, build_tiff(s));
        expect_reject("cmyk", p, latent_tiff16::reason::kPhotometricCmyk);
    }
    {
        TiffSpec s;
        s.width = 2;
        s.height = 1;
        s.spp = 4;  // RGBA：多出来的通道没有 ExtraSamples 也照样拒绝
        s.photometric = 2;
        s.samples = {1, 2, 3, 65535, 5, 6, 7, 8};
        const std::string p = out_dir + "/t_bad_alpha.tiff";
        write_tmp(p, build_tiff(s));
        expect_reject("rgba", p, latent_tiff16::reason::kAlpha);
    }
    {
        TiffSpec s;
        s.width = 2;
        s.height = 1;
        s.big_endian = true;  // 'MM'：字节序分支不存在，必须明确拒绝
        s.samples = {1, 2, 3, 4, 5, 6};
        const std::string p = out_dir + "/t_bad_be.tiff";
        write_tmp(p, build_tiff(s));
        expect_reject("big-endian", p, latent_tiff16::reason::kBigEndian);
    }
    {
        TiffSpec s;
        s.width = 2;
        s.height = 1;
        s.sample_format = 3;  // IEEE float
        s.samples = {1, 2, 3, 4, 5, 6};
        const std::string p = out_dir + "/t_bad_float.tiff";
        write_tmp(p, build_tiff(s));
        expect_reject("float", p, latent_tiff16::reason::kFloat);
    }
    {
        // 非 TIFF 字节：连 magic 都不对
        const std::string p = out_dir + "/t_bad_magic.bin";
        write_tmp(p, std::string("\x89PNG\r\n\x1a\n", 8));
        expect_reject("not-tiff", p, latent_tiff16::reason::kBadMagic);
    }

    // ---- ④ 归一化与保真度（生产代码与单测共用 linear_input.h）----------------
    section("16bit → 0..1 归一化与保真度（线性缓冲未截断）");
    {
        // 全码值往返：任何 16bit 编码值 → float → 编码值都必须回到自己。
        uint32_t bad = 0;
        for (uint32_t c = 0; c <= 65535u; ++c) {
            if (latent_linear::unit_to_code(latent_linear::code_to_unit(c, 16), 16) != c) ++bad;
        }
        check(bad == 0, "65536 个 16bit 码值 → float → 码值 全部往返相等",
              std::to_string(bad) + " 个不符");
        check(latent_linear::code_to_unit(65535, 16) == 1.0f, "65535 → 1.0f（满量程除 65535）");
        check(latent_linear::code_to_unit(257, 16) == 257.0f / 65535.0f, "257 → 257/65535");
        // 8bit 化会拆散的两对：>>8 之后完全相同，但只要缓冲是 16bit 就必须仍然不同。
        check(latent_linear::code_to_unit(65535, 16) != latent_linear::code_to_unit(65534, 16),
              "65535 与 65534 归一化后仍不同（>>8 会撞成 255/255）");
        check(latent_linear::code_to_unit(257, 16) != latent_linear::code_to_unit(256, 16),
              "257 与 256 归一化后仍不同（>>8 会撞成 1/1）");
    }
    {
        // 造一个 4×1 的 16bit RGB，跑真实链路：解码 → 归一化 → 读回码值。
        TiffSpec s;
        s.width = 4;
        s.height = 1;
        // R 通道 = 65535/65534/257/256：前两个与后两个在 >>8 之后各自撞成同一个值
        s.samples = {65535, 32768, 1, 65534, 32769, 0, 257, 65535, 65534, 256, 1, 2};
        const std::string p = out_dir + "/t_trace16.tiff";
        check(write_tmp(p, build_tiff(s)), "写 t_trace16.tiff");
        latent_tiff16::Image img;
        const latent_tiff16::Status st = latent_tiff16::decode_file(p, &img);
        check(st.ok, "t_trace16: 解码", st.reason);
        if (st.ok) {
            const latent_linear::Fidelity fid = latent_linear::measure(img);
            check(fid.bit_depth == 16, "t_trace16: 缓冲位深 = 16");
            check(fid.distinct_levels == 9, "t_trace16: 9 个不同编码值 (" +
                                                  std::to_string(fid.distinct_levels) + ")");
            check(!fid.all_codes_are_8bit_multiples,
                  "t_trace16: 未呈现 8bit→16bit 展开指纹（code 存在非 257 倍数）");
            check(fid.max_code == 65535, "t_trace16: 最大码值 65535（最深层未截断）");

            const std::vector<float> lin = latent_linear::to_linear_rgb(img);
            std::printf("       输入码值 → 线性缓冲 → 读回码值（R 通道，4 像素）:\n");
            for (size_t i = 0; i < 4; ++i) {
                const uint32_t in = img.rgb[i * 3];
                const float f = lin[i * 3];
                const uint32_t back = latent_linear::unit_to_code(f, 16);
                std::printf("         %5u -> %.9f -> %5u\n", in, double(f), back);
                check(back == in, "t_trace16: 像素" + std::to_string(i) + " 往返相等",
                      std::to_string(in) + " vs " + std::to_string(back));
            }
            check(lin[0] != lin[1], "t_trace16: 65535 与 65534 在 float 缓冲里仍可区分");
            check(lin[2] != lin[3], "t_trace16: 257 与 256 在 float 缓冲里仍可区分");
        }
    }
    {
        // 8bit→16bit 展开（v*257）必须被指纹识别出来：这是「看着像 16bit 其实不是」的唯一判据。
        latent_tiff16::Image img;
        img.info.bits_per_sample = 16;
        img.info.width = 3;
        img.info.height = 1;
        for (uint16_t v : {uint16_t(0), uint16_t(1), uint16_t(255)}) {
            img.rgb.push_back(uint16_t(v * 257));
            img.rgb.push_back(uint16_t(v * 257));
            img.rgb.push_back(uint16_t(v * 257));
        }
        const latent_linear::Fidelity fid = latent_linear::measure(img);
        check(fid.all_codes_are_8bit_multiples, "8bit 展开样本被识别为「已是 8bit」指纹");
        check(fid.distinct_levels == 3, "8bit 展开样本只有 3 个不同码值",
              std::to_string(fid.distinct_levels));
    }

    // ---- ⑤ 基色矩阵（colourConvert.h）--------------------------------------
    section("inputGamut → 线性 sRGB 矩阵");
    {
        const latent_colour::Gamut gs[] = {latent_colour::Gamut::Srgb, latent_colour::Gamut::Linear,
                                          latent_colour::Gamut::DisplayP3,
                                          latent_colour::Gamut::AdobeRgb,
                                          latent_colour::Gamut::Rec2020};
        for (latent_colour::Gamut g : gs) {
            const latent_colour::Mat3& m = latent_colour::to_srgb_matrix(g);
            // 白点不变：M·(1,1,1)ᵀ 每一行和都必须 = 1（推导自 D65 白点，误差 < 1e-6）。
            for (int r = 0; r < 3; ++r) {
                const float sum = m.m[r * 3] + m.m[r * 3 + 1] + m.m[r * 3 + 2];
                check(std::fabs(sum - 1.0f) < 1e-6f,
                      std::string("白点保持：") + latent_colour::gamut_name(g) + " row " +
                          std::to_string(r),
                      std::to_string(sum));
            }
            // 中性灰换算后必须还是中性灰（三通道相等），否则整幅图会偏色。
            float grey[3] = {0.25f, 0.25f, 0.25f};
            latent_colour::convert_in_place(m, grey, 1);
            const float dev = std::fmax(std::fabs(grey[0] - grey[1]), std::fabs(grey[1] - grey[2]));
            check(dev < 1e-6f, std::string("中性灰不偏色：") + latent_colour::gamut_name(g),
                  std::to_string(dev));
        }
        // 越界色必须 clamp：P3 纯红进 sRGB 后绿/蓝是**负**的，不 clamp 会变脏边。
        float red[3] = {1.0f, 0.0f, 0.0f};
        latent_colour::convert_in_place(latent_colour::kP3ToSrgb, red, 1);
        check(red[0] == 1.0f && red[1] == 0.0f && red[2] == 0.0f,
              "P3 纯红 → sRGB 越界部分被 clamp 成 0（无负值）");
        check(latent_colour::gamut_from_name("p3") == latent_colour::Gamut::DisplayP3 &&
                  latent_colour::gamut_from_name("nonsense") == latent_colour::Gamut::Srgb,
              "inputGamut 名称解析（未知串回落 sRGB）");
    }
    {
        // box 缩小：4×4 全 0.5 的图缩 2 倍还是 0.5；只有右下角 1.0 时，1 个像素应得 1/4…
        std::vector<float> px(4 * 4 * 3, 0.0f);
        for (size_t i = 0; i < px.size(); ++i) px[i] = 0.5f;
        uint32_t w = 4, h = 4;
        latent_linear::box_downscale(&px, &w, &h, 2);
        check(w == 2 && h == 2, "box_downscale: 4x4 → 2x2");
        check(px.size() == 2 * 2 * 3 && px[0] == 0.5f, "box_downscale: 均匀值保持不变");
        std::vector<float> one(4 * 4 * 3, 0.0f);
        one[(0 * 4 + 0) * 3] = 1.0f;
        uint32_t w2 = 4, h2 = 4;
        latent_linear::box_downscale(&one, &w2, &h2, 2);
        check(std::fabs(one[0] - 0.25f) < 1e-6f, "box_downscale: 单点 1.0 在 2x2 块里 → 0.25",
              std::to_string(one[0]));
    }

    // ---- ⑥ 全链路：与 napi `prepare` 完全相同的顺序 -------------------------
    // 顺序必须与 `PrepareImage`（napi_init.cpp）一致：解码 → measure → to_linear_rgb →
    // 基色矩阵 → （超预算才 box_downscale）→ 预览 8bit。任何一步偷偷 >>8 或不 /65535
    // 都会在这里断掉，所以这一段就是「未发生 /255 截断」的直接证据。
    section("16bit 全链路（prepare 生产顺序）· (65535,257,32768) 数值轨迹");
    {
        TiffSpec s;
        s.width = 2;
        s.height = 1;
        // 一个像素三通道正好取报告里的三个值；第二个像素重复一份，只为别让图退化成 1×1。
        s.samples = {65535, 257, 32768, 65535, 257, 32768};
        const std::string p = out_dir + "/t_pipeline16.tiff";
        check(write_tmp(p, build_tiff(s)), "写 t_pipeline16.tiff");
        latent_tiff16::Image img;
        const latent_tiff16::Status st = latent_tiff16::decode_file(p, &img);
        check(st.ok, "t_pipeline16: 解码", st.reason);
        if (st.ok) {
            const latent_linear::Fidelity fid = latent_linear::measure(img);
            check(latent_linear::representable_bits(fid.bit_depth) == 16,
                  "t_pipeline16: 缓冲位深 = 16（65536 个码值往返验证后）");
            check(fid.distinct_levels == 3, "t_pipeline16: 3 个不同编码值",
                  std::to_string(fid.distinct_levels));
            std::vector<float> lin = latent_linear::to_linear_rgb(img);
            latent_colour::convert_in_place(
                latent_colour::to_srgb_matrix(latent_colour::Gamut::Srgb), lin.data(),
                size_t(img.width()) * img.height());
            const uint32_t in_codes[3] = {65535, 257, 32768};
            uint32_t back[3] = {0, 0, 0};
            unsigned char preview[3] = {0, 0, 0};
            for (int c = 0; c < 3; ++c) {
                back[c] = latent_linear::unit_to_code(lin[c], 16);
                preview[c] = latent_colour::encode_srgb8(lin[c]);
            }
            std::printf("       输入码值   (65535, 257, 32768)\n");
            std::printf("       线性缓冲   (%.9f, %.9f, %.9f)\n", double(lin[0]), double(lin[1]),
                        double(lin[2]));
            std::printf("       读回码值   (%u, %u, %u)\n", back[0], back[1], back[2]);
            std::printf("       预览 8bit  (%u, %u, %u)  ← 只给 UI，不是引擎输入\n",
                        unsigned(preview[0]), unsigned(preview[1]), unsigned(preview[2]));
            for (int c = 0; c < 3; ++c) {
                check(back[c] == in_codes[c],
                      std::string("t_pipeline16: 通道") + std::to_string(c) + " 码值往返相等",
                      std::to_string(in_codes[c]) + " vs " + std::to_string(back[c]));
            }
            check(std::fabs(lin[1] - 257.0f / 65535.0f) < 1e-9f &&
                      std::fabs(lin[2] - 32768.0f / 65535.0f) < 1e-9f,
                  "t_pipeline16: 归一化除数就是 65535（不是 255、不是 256）");
            // 8bit 预览的期望值是 sRGB OETF 后的真值：说明预览也没走错曲线。
            check(preview[0] == 255 && std::abs(int(preview[1]) - 13) <= 1 &&
                      std::abs(int(preview[2]) - 188) <= 1,
                  "t_pipeline16: 预览 8bit 走的是 sRGB OETF（255/13/188）",
                  std::to_string(preview[0]) + "/" + std::to_string(preview[1]) + "/" +
                      std::to_string(preview[2]));
            // 反向证明：真按 /255.0f 处理的话，三个通道会撞成同一个码值，信息全丢。
            float old_path[3] = {65535.0f / 255.0f, 257.0f / 255.0f, 32768.0f / 255.0f};
            for (int c = 0; c < 3; ++c) {
                if (old_path[c] > 1.0f) old_path[c] = 1.0f;
            }
            std::printf("       旧 /255.0f 路径 → (1.000000, 1.000000, 1.000000) → 码值 "
                        "(65535, 65535, 65535)，三个通道撞成一个\n");
            check(latent_linear::unit_to_code(old_path[0], 16) ==
                          latent_linear::unit_to_code(old_path[1], 16) &&
                      latent_linear::unit_to_code(old_path[1], 16) ==
                          latent_linear::unit_to_code(old_path[2], 16),
                  "旧路径确实会把三个通道撞成同一个码值（所以必须禁止）");
        }
    }

    // ---- ⑦ 输入语义判定（FR-103）------------------------------------------
    // 8bit 显示参考 TIFF 必须先过 sRGB EOTF 反解：把「显示值」当线性会让中间调整体抬亮
    // （0.5 的灰会被当成 0.502 线性，而它实际是 0.216 的光）。只有 16bit + tag 301=1
    // 才是文件自己声明了「我是线性」。
    section("FR-103 输入语义：8bit sRGB / 16bit 线性 / 无标签");
    {
        struct SemCase {
            const char* name;
            uint16_t bits;
            int tf;  // -1 = 不写 tag 301
            bool icc;
            latent_linear::Transfer want;
            const char* reason_part;
        };
        const SemCase cases[] = {
            {"8bit 无 301（显示参考）", 8, -1, false, latent_linear::Transfer::kSrgb, "8bit container"},
            {"8bit 无 301 + ICC", 8, -1, true, latent_linear::Transfer::kSrgb, "8bit container"},
            {"16bit + 301=1（声明线性）", 16, 1, false, latent_linear::Transfer::kLinear, "identity"},
            {"16bit 无 301 无 ICC（无标签）", 16, -1, false, latent_linear::Transfer::kSrgb, "301/34675"},
            {"16bit 无 301 + ICC（只记存在）", 16, -1, true, latent_linear::Transfer::kSrgb,
             "ICC present but not applied"},
            {"16bit + 301=2（非 identity）", 16, 2, false, latent_linear::Transfer::kSrgb, "!= 1"},
        };
        for (const SemCase& c : cases) {
            TiffSpec s;  // 2x1 RGB：全部取「≈ 0.5」的编码值
            s.width = 2;
            s.height = 1;
            s.bits = c.bits;
            s.transfer_function = c.tf;
            s.add_icc = c.icc;
            const uint16_t mid = c.bits == 16 ? uint16_t(32768) : uint16_t(128);
            s.samples = {mid, mid, mid, mid, mid, mid};
            char stem[64];
            std::snprintf(stem, sizeof(stem), "t_sem_%u_%d%s.tiff", unsigned(c.bits), c.tf,
                          c.icc ? "i" : "");
            const std::string p = out_dir + "/" + stem;
            check(write_tmp(p, build_tiff(s)), std::string(c.name) + ": 写样本");
            latent_tiff16::Image img;
            const latent_tiff16::Status st = latent_tiff16::decode_file(p, &img);
            check(st.ok, std::string(c.name) + ": 解码", st.reason);
            if (!st.ok) continue;
            const latent_tiff16::Info& in = img.info;
            check(in.has_transfer_function == (c.tf >= 0),
                  std::string(c.name) + ": 301 存在性",
                  std::string("has_transfer_function=") +
                      (in.has_transfer_function ? "true" : "false"));
            if (c.tf >= 0)
                check(in.transfer_function == uint32_t(c.tf),
                      std::string(c.name) + ": 301 的值", std::to_string(in.transfer_function));
            check(in.has_icc == c.icc, std::string(c.name) + ": 34675 存在性",
                  std::string("has_icc=") + (in.has_icc ? "true" : "false"));

            const latent_linear::Transfer got = latent_linear::transfer_of(
                in.bits_per_sample, in.has_transfer_function, in.transfer_function);
            check(got == c.want,
                  std::string(c.name) + ": 路径判定 = " +
                      latent_linear::transfer_name(c.want) + "（实际 " +
                      latent_linear::transfer_name(got) + "）");
            const std::string why = latent_linear::transfer_reason(
                in.bits_per_sample, in.has_transfer_function, in.transfer_function, in.has_icc);
            check(why.find(c.reason_part) != std::string::npos,
                  std::string(c.name) + ": 依据串含「" + c.reason_part + "」", why);

            const std::vector<float> lin = latent_linear::to_linear_rgb(img, got);
            const float code_unit = c.bits == 16 ? float(mid) / 65535.0f : float(mid) / 255.0f;
            std::printf("       %-32s bits=%2u 301=%-2d icc=%d → %-6s code %u → %.6f\n",
                        c.name, unsigned(c.bits), c.tf, c.icc ? 1 : 0,
                        latent_linear::transfer_name(got), unsigned(mid), double(lin[0]));
            if (c.want == latent_linear::Transfer::kLinear) {
                check(std::fabs(lin[0] - code_unit) < 1e-6f,
                      std::string(c.name) + ": 线性路径直接除位深满量程",
                      std::to_string(lin[0]));
            } else {
                const float want_lin = latent_linear::srgb_eotf(code_unit);
                check(std::fabs(lin[0] - want_lin) < 1e-6f,
                      std::string(c.name) + ": 按 sRGB EOTF 反解",
                      std::to_string(lin[0]) + " vs " + std::to_string(want_lin));
                check(lin[0] < 0.25f,
                      std::string(c.name) + ": 没被当成线性（应 < 0.25，不是 " +
                          std::to_string(code_unit) + "）",
                      std::to_string(lin[0]));
            }
        }
    }

    // ---- v0.55.0 borderfix：片门取景裁切（16bit 会话输入，float 原样逐行拷贝）--------
    {
        const uint32_t W = 7, H = 5;
        std::vector<float> src(size_t(W) * H * 3);
        for (size_t i = 0; i < src.size(); ++i) src[i] = 0.001f * float(i) + 1.0f / 65535.0f;
        std::vector<float> cut;
        const bool done = latent_linear::crop_rect(src, W, H, 2, 1, 4, 3, &cut);
        check(done && cut.size() == size_t(4) * 3 * 3, "crop_rect: 4x3 输出尺寸",
              std::to_string(cut.size()));
        bool exact = done;
        for (uint32_t y = 0; y < 3 && exact; ++y) {
            for (uint32_t x = 0; x < 4 * 3; ++x) {
                if (cut[size_t(y) * 12 + x] != src[(size_t(y + 1) * W + 2) * 3 + x]) exact = false;
            }
        }
        check(exact, "crop_rect: float 逐位相等（不量化，16bit 精度保持）", "");
        std::vector<float> whole;
        check(latent_linear::crop_rect(src, W, H, 0, 0, W, H, &whole) && whole == src,
              "crop_rect: 满幅 = 原样", "");
        std::vector<float> bad;
        check(!latent_linear::crop_rect(src, W, H, 4, 0, 4, 5, &bad), "crop_rect: 右越界拒绝", "");
        check(!latent_linear::crop_rect(src, W, H, 0, 3, 7, 3, &bad), "crop_rect: 下越界拒绝", "");
        check(!latent_linear::crop_rect(src, W, H, 0, 0, 0, 5, &bad), "crop_rect: 零宽拒绝", "");
        check(!latent_linear::crop_rect(src, W + 1, H, 0, 0, 2, 2, &bad),
              "crop_rect: 缓冲比声明的小时拒绝", "");
    }

    std::printf("\n== 结果：%d passed, %d failed\n", g_pass, g_fail);
    return g_fail == 0 ? 0 : 1;
}
