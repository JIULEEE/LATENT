// FR-20b / M7：raw_source 宿主单测（不需要设备、不需要 OHOS NDK，只用 mingw/g++ + 系统 zlib）。
//
// 为什么在宿主上验：LibRaw 的数值正确性与「真机是否在线」无关。设备掉线不该挡住算术
// 验证，真机上只需再验「这条路被 ArkTS 走通」。这里刻意**不 mock LibRaw**——mock 过的
// 去马赛克不是去马赛克，证明不了参数集配错、位深算错这类问题。
//
// 三条主线：
//   ① 失败必须是一句人话，不能崩：不存在的路径 / 非 RAW 字节 / 截断的 CR2 / 截断的 RAF。
//   ② 合成 CFA 走通全链（unpack → dcraw_process → 16bit → float）：4 种 Bayer 布局各一遍，
//      并验证「输入翻倍 → 输出翻倍」（线性光，没有偷偷 gamma 过）。
//   ③ 真样张 engine-ohos/tests/fixtures/sample-raw.dng 的尺寸/位深/CFA/统计量逐项断言。
// 用法：bash app/entry/src/main/cpp/tests/run.sh
// 退出码：0 = 全过；1 = 有 FAIL（FAIL 行就是失败项）
#include <cmath>
#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

#include "raw_source.h"

#ifdef _WIN32
#include <windows.h>
#include <psapi.h>
#else
#include <sys/resource.h>
#endif

namespace {

int g_failures = 0;
int g_checks = 0;

void fail(const std::string& name, const std::string& detail) {
    ++g_failures;
    std::printf("[FAIL] %s: %s\n", name.c_str(), detail.c_str());
}

void ok(const std::string& name) { std::printf("[ok]   %s\n", name.c_str()); }

void check(bool cond, const std::string& name, const std::string& detail = "") {
    ++g_checks;
    if (cond) {
        ok(name);
    } else {
        fail(name, detail.empty() ? "condition is false" : detail);
    }
}

std::string fmt(const char* f, ...) {
    va_list ap;
    va_start(ap, f);
    int n = std::vsnprintf(nullptr, 0, f, ap);
    va_end(ap);
    if (n <= 0) return std::string();
    std::string s(size_t(n), '\0');
    va_start(ap, f);
    std::vsnprintf(&s[0], size_t(n) + 1, f, ap);
    va_end(ap);
    return s;
}

struct Stats {
    double mean = 0, mn = 0, mx = 0, r = 0, g = 0, b = 0;
    bool in_unit = true;
};

double rmse_rgb(const latent_raw::Image& a, const latent_raw::Image& b) {
    if (a.rgb.size() != b.rgb.size() || a.rgb.empty()) return -1.0;
    double acc = 0.0;
    for (size_t i = 0; i < a.rgb.size(); ++i) {
        const double d = double(a.rgb[i]) - double(b.rgb[i]);
        acc += d * d;
    }
    return std::sqrt(acc / double(a.rgb.size()));
}

Stats stats_of(const latent_raw::Image& img) {
    Stats s;
    if (img.rgb.empty()) return s;
    s.mn = 1e9;
    double acc = 0, ar = 0, ag = 0, ab = 0;
    const size_t px = img.rgb.size() / 3;
    for (size_t i = 0; i + 2 < img.rgb.size(); i += 3) {
        ar += img.rgb[i];
        ag += img.rgb[i + 1];
        ab += img.rgb[i + 2];
        for (int c = 0; c < 3; ++c) {
            const float v = img.rgb[i + size_t(c)];
            acc += v;
            if (v < s.mn) s.mn = v;
            if (v > s.mx) s.mx = v;
            if (!(v >= 0.0f && v <= 1.0f)) s.in_unit = false;
        }
    }
    s.mean = acc / double(img.rgb.size());
    s.r = ar / double(px);
    s.g = ag / double(px);
    s.b = ab / double(px);
    return s;
}

// 写一个必定解不开的文件（全 0x41），用来证明「错误路径不会崩」。
std::string write_garbage(const std::string& dir) {
    const std::string path = dir + "/garbage.bin";
    std::FILE* f = std::fopen(path.c_str(), "wb");
    if (!f) return std::string();
    std::vector<char> buf(4096, 'A');
    std::fwrite(buf.data(), 1, buf.size(), f);
    std::fclose(f);
    return path;
}

// 合成 CFA：R/G/B 三个基值 + 一点梯度，够去马赛克出结构就行。
std::vector<uint16_t> make_cfa(uint32_t w, uint32_t h, int layout, int gain) {
    std::vector<uint16_t> cfa(size_t(w) * h);
    // layout: 0=RGGB 1=BGGR 2=GRBG 3=GBRG；通道序号 0=R 1=G1 2=B 3=G2
    static const int kPattern[4][4] = {
        {0, 1, 3, 2},  // RGGB
        {2, 3, 1, 0},  // BGGR
        {1, 0, 2, 3},  // GRBG
        {3, 2, 0, 1},  // GBRG
    };
    for (uint32_t y = 0; y < h; ++y) {
        for (uint32_t x = 0; x < w; ++x) {
            const int ch = kPattern[layout & 3][((y & 1) << 1) | (x & 1)];
            const int base = ch == 0 ? 4000 : (ch == 2 ? 2000 : 3000);
            cfa[size_t(y) * w + x] = uint16_t((base + int((x + y) % 32) * 8) * gain);
        }
    }
    return cfa;
}

void test_probe_failures(const std::string& scratch) {
    latent_raw::ProbeInfo info;
    auto st = latent_raw::probe(scratch + "/definitely-not-here.dng", info);
    check(!st.ok && !st.reason.empty(), "probe: 不存在的路径返回错误而不是崩",
          "ok=" + std::to_string(int(st.ok)) + " reason=" + st.reason);

    const std::string junk = write_garbage(scratch);
    st = latent_raw::probe(junk, info);
    check(!st.ok && !st.reason.empty(), "probe: 非 RAW 字节返回错误", "reason=" + st.reason);

    latent_raw::Image img;
    st = latent_raw::decode(junk, latent_raw::Options{}, img);
    check(!st.ok && !st.reason.empty(), "decode: 非 RAW 字节返回错误",
          "reason=" + st.reason);
    check(img.rgb.empty() && img.width == 0, "decode: 失败时不留下半个缓冲",
          "w=" + std::to_string(img.width) + " samples=" + std::to_string(img.rgb.size()));
}

// 造一张「Compression=34892」的 DNG：不改数据区、不重排 IFD，只把样本里一个
// 无关紧要的 tag（0x132 Software）改写成 Compression(259)，同时把 DNGVersion
// 改成 1.4.0.0。这样 LibRaw 仍然能 open_file，probe 必须凭文件头直接判出有损。
bool write_lossy_dng(const std::string& src, const std::string& dst) {
    std::FILE* f = std::fopen(src.c_str(), "rb");
    if (!f) return false;
    std::fseek(f, 0, SEEK_END);
    const long size = std::ftell(f);
    std::fseek(f, 0, SEEK_SET);
    if (size <= 8) {
        std::fclose(f);
        return false;
    }
    std::vector<unsigned char> buf(static_cast<size_t>(size));
    const size_t got = std::fread(buf.data(), 1, buf.size(), f);
    std::fclose(f);
    if (got != buf.size()) return false;
    const bool le = buf[0] == 'I' && buf[1] == 'I';
    auto u16 = [le](const unsigned char* p) -> unsigned {
        return le ? unsigned(p[0] | (p[1] << 8)) : unsigned((p[0] << 8) | p[1]);
    };
    auto u32 = [le](const unsigned char* p) -> unsigned {
        return le ? unsigned(p[0]) | (unsigned(p[1]) << 8) | (unsigned(p[2]) << 16) |
                        (unsigned(p[3]) << 24)
                  : (unsigned(p[0]) << 24) | (unsigned(p[1]) << 16) | (unsigned(p[2]) << 8) |
                        unsigned(p[3]);
    };
    if (u16(buf.data() + 2) != 42) return false;
    const unsigned ifd = u32(buf.data() + 4);
    if (ifd + 2 > buf.size()) return false;
    const unsigned entries = u16(buf.data() + ifd);
    bool patched_compression = false;
    for (unsigned i = 0; i < entries; ++i) {
        const size_t at = size_t(ifd) + 2 + size_t(i) * 12;
        if (at + 12 > buf.size()) return false;
        unsigned char* e = buf.data() + at;
        const unsigned tag = u16(e);
        if (tag == 0x103) {  // Compression：样本原来是 1（未压缩），改成 34892
            e[8] = le ? 0x4c : 0x88;
            e[9] = le ? 0x88 : 0x4c;
            e[10] = 0;
            e[11] = 0;
            patched_compression = true;
        } else if (tag == 0xc612) {  // DNGVersion 1.2.0.0 -> 1.4.0.0
            if (e[8] == 1 && e[9] == 2) e[9] = 4;
        }
    }
    if (!patched_compression) return false;
    std::FILE* out = std::fopen(dst.c_str(), "wb");
    if (!out) return false;
    const size_t wrote = std::fwrite(buf.data(), 1, buf.size(), out);
    std::fclose(out);
    return wrote == buf.size();
}

// 造一张「CFARepeatPatternDim=6x6」的 DNG：LibRaw 在 tiff.cpp:785 看到 6,6 会把
// filters 置为 9（X-Trans）；我们的头部读取器也会把 CFARepeatPatternDim>=6x6 当
// X-Trans。两条判据都能在这张样本上被验证。
bool write_xtrans_dng(const std::string& src, const std::string& dst) {
    std::FILE* f = std::fopen(src.c_str(), "rb");
    if (!f) return false;
    std::fseek(f, 0, SEEK_END);
    const long size = std::ftell(f);
    std::fseek(f, 0, SEEK_SET);
    if (size <= 8) {
        std::fclose(f);
        return false;
    }
    std::vector<unsigned char> buf(static_cast<size_t>(size));
    const size_t got = std::fread(buf.data(), 1, buf.size(), f);
    std::fclose(f);
    if (got != buf.size()) return false;
    const bool le = buf[0] == 'I' && buf[1] == 'I';
    auto u16 = [le](const unsigned char* p) -> unsigned {
        return le ? unsigned(p[0] | (p[1] << 8)) : unsigned((p[0] << 8) | p[1]);
    };
    auto u32 = [le](const unsigned char* p) -> unsigned {
        return le ? unsigned(p[0]) | (unsigned(p[1]) << 8) | (unsigned(p[2]) << 16) |
                        (unsigned(p[3]) << 24)
                  : (unsigned(p[0]) << 24) | (unsigned(p[1]) << 16) | (unsigned(p[2]) << 8) |
                        unsigned(p[3]);
    };
    if (u16(buf.data() + 2) != 42) return false;
    const unsigned ifd = u32(buf.data() + 4);
    if (ifd + 2 > buf.size()) return false;
    const unsigned entries = u16(buf.data() + ifd);
    bool patched = false;
    for (unsigned i = 0; i < entries; ++i) {
        const size_t at = size_t(ifd) + 2 + size_t(i) * 12;
        if (at + 12 > buf.size()) return false;
        unsigned char* e = buf.data() + at;
        if (u16(e) == 0x132) {  // Software -> CFARepeatPatternDim(33421) = 6,6
            e[0] = le ? 0x8d : 0x82;
            e[1] = le ? 0x82 : 0x8d;
            e[2] = le ? 0x03 : 0x00;
            e[3] = 0;
            e[4] = le ? 0x02 : 0x00;
            e[5] = 0;
            e[6] = 0;
            e[7] = 0;
            e[8] = le ? 0x06 : 0x00;
            e[9] = 0;
            e[10] = le ? 0x06 : 0x00;
            e[11] = 0;
            patched = true;
        }
    }
    if (!patched) return false;
    std::FILE* out = std::fopen(dst.c_str(), "wb");
    if (!out) return false;
    const size_t wrote = std::fwrite(buf.data(), 1, buf.size(), out);
    std::fclose(out);
    return wrote == buf.size();
}

// probe 预判：无损 DNG 正常、伪造的 34892 有损 DNG 在 open 阶段就识别、
// X-Trans 用 filters==9 / CFARepeatPatternDim 6x6 判定。
void test_preflight(const std::string& scratch, const std::string& fixtures) {
    const std::string dng = fixtures + "/sample-raw.dng";
    latent_raw::ProbeInfo info;
    auto st = latent_raw::probe(dng, info);
    check(st.ok, "preflight: 无损 DNG probe 成功", st.reason);
    if (st.ok) {
        check(info.compression == 1, "preflight: 无损 DNG Compression(259)=1",
              fmt("compression=%u", unsigned(info.compression)));
        check(info.dng_version == 0x01020000u,
              "preflight: DNGVersion(50706)=1.2.0.0",
              fmt("0x%08x", info.dng_version));
        check(!info.lossy_dng && !info.xtrans, "preflight: 无损 Bayer DNG 不误报");
    }

    const std::string lossy = scratch + "/lossy-34892.dng";
    check(write_lossy_dng(dng, lossy), "preflight: 造出 Compression=34892 的 DNG 样本");
    latent_raw::ProbeInfo linfo;
    st = latent_raw::probe(lossy, linfo);
    check(st.ok, "preflight: 有损 DNG 仍能 open_file（判定不依赖 unpack）", st.reason);
    if (st.ok) {
        check(linfo.lossy_dng, "preflight: 34892 在导入前被判为有损 DNG");
        check(linfo.compression == 34892, "preflight: 头部 Compression 实测=34892",
              fmt("compression=%u", unsigned(linfo.compression)));
        check(linfo.dng_version == 0x01040000u,
              "preflight: 伪造样本 DNGVersion=1.4.0.0",
              fmt("0x%08x", linfo.dng_version));
    }
    latent_raw::Image limg;
    const auto lst = latent_raw::decode(lossy, latent_raw::Options{}, limg);
    check(!lst.ok && lst.reason.find("34892") != std::string::npos,
          "preflight: 有损 DNG decode 被拦下且原因带 34892", lst.reason);

    // 截断的 RAF 仍能 open 到头部：LibRaw filters==9 → probe 必须标 xtrans。
    latent_raw::ProbeInfo rinfo;
    const auto rst = latent_raw::probe(fixtures + "/FujiFilm.raf", rinfo);
    std::printf("       RAF probe: ok=%d make=%s model=%s cfa=%s xtrans=%d reason=%s\n",
                int(rst.ok), rinfo.make.c_str(), rinfo.model.c_str(),
                latent_raw::cfa_name(rinfo.cfa), int(rinfo.xtrans), rst.reason.c_str());
    if (rst.ok) {
        // 这份 38KB 的 RAF 是截断样本，LibRaw 把它识别成 S5Pro（filters=0），
        // 不是 X-Trans；decode 也会失败（见 test_real_fixtures），不能拿它当 X-Trans 证据。
        check(!rinfo.xtrans, "preflight: 未知/残缺 RAF 不被误报成 X-Trans");
    }

    const std::string xtrans = scratch + "/xtrans-6x6.dng";
    check(write_xtrans_dng(dng, xtrans), "preflight: 造出 CFARepeatPatternDim=6x6 的 DNG 样本");
    latent_raw::ProbeInfo xinfo;
    st = latent_raw::probe(xtrans, xinfo);
    check(st.ok, "preflight: X-Trans DNG probe 成功", st.reason);
    if (st.ok) {
        check(xinfo.xtrans, "preflight: CFARepeatPatternDim 6x6 被判为 X-Trans",
              fmt("cfa=%d", xinfo.cfa));
        check(xinfo.cfa == -1, "preflight: X-Trans 的 cfa 不是 2x2 Bayer",
              fmt("cfa=%d", xinfo.cfa));
        check(!xinfo.lossy_dng, "preflight: X-Trans 不被误报成有损 DNG");
    }
}

void test_real_fixtures(const std::string& fixtures) {
    const std::string dng = fixtures + "/sample-raw.dng";
    latent_raw::ProbeInfo info;
    auto st = latent_raw::probe(dng, info);
    check(st.ok, "probe(sample-raw.dng) 成功", st.reason);
    if (st.ok) {
        std::printf("       probe: %ux%u (raw %ux%u) bits=%u cfa=%s white=%u black=%u %s %s\n",
                    info.width, info.height, info.raw_width, info.raw_height, info.bits,
                    latent_raw::cfa_name(info.cfa), info.white_level, info.black_level,
                    info.make.c_str(), info.model.c_str());
        check(info.bits == 12, "probe: WhiteLevel=4095 → 12bit",
              "bits=" + std::to_string(info.bits));
        check(info.cfa == 0, "probe: CFAPattern 0,1,1,2 → RGGB(0)",
              "cfa=" + std::to_string(info.cfa));
        // LibRaw 0.22.2 忽略 DefaultCropSize/Origin，按 21px 边距给 3474x2314（不是 3456x2304）。
        // 这个断言钉住「实测值」，换 LibRaw 版本时它会主动响。
        check(info.width == 3474 && info.height == 2314,
              "probe: 尺寸 3474x2314（LibRaw 0.22.2 的实际 crop 行为）",
              fmt("%ux%u", info.width, info.height));
        check(info.lossy_dng == false, "probe: lossless DNG 不被误判成有损");
        check(std::string(latent_raw::libraw_version()).find("0.22") != std::string::npos,
              "probe: 版本串是 0.22.x", latent_raw::libraw_version());
    }

    latent_raw::Image img;
    st = latent_raw::decode(dng, latent_raw::Options{}, img);
    check(st.ok, "decode(sample-raw.dng) 成功", st.reason);
    if (!st.ok) return;
    const Stats s = stats_of(img);
    std::printf("       decode: %ux%u scale=%u bits=%u/%u levels=%u min=%.4f max=%.4f "
                "mean=%.4f R=%.4f G=%.4f B=%.4f  %.1f/%.1f/%.1f/%.1f ms\n",
                img.width, img.height, img.scale, img.source_bits, img.fidelity.bit_depth,
                img.fidelity.distinct_levels, s.mn, s.mx, s.mean, s.r, s.g, s.b, img.open_ms,
                img.unpack_ms, img.process_ms, img.convert_ms);
    check(img.rgb.size() == size_t(img.width) * img.height * 3,
          "decode: 缓冲长度 = w*h*3",
          fmt("%zu vs %u", img.rgb.size(), img.width * img.height * 3));
    check(s.in_unit, "decode: 所有样本都在 0..1（线性光，没有溢出）");
    check(img.source_bits == 12, "decode: source_bits=12",
          "bits=" + std::to_string(img.source_bits));
    check(img.fidelity.bit_depth == 16, "decode: 码值域 16bit",
          "code_bits=" + std::to_string(img.fidelity.bit_depth));
    check(img.fidelity.source_bits == 12, "decode: fidelity.source_bits=12",
          "fidelity.source_bits=" + std::to_string(img.fidelity.source_bits));
    check(img.fidelity.distinct_levels > 255,
          "decode: 去马赛克后不同码值 > 255（不是 8bit 化过的图）",
          "levels=" + std::to_string(img.fidelity.distinct_levels));
    check(!img.fidelity.all_codes_are_8bit_multiples,
          "decode: 码值不是 v*257（没有 8bit 往返痕迹）");
    check(img.scale == 1 && img.width == 3474 && img.height == 2314,
          "decode: 全尺寸 3474x2314", fmt("%ux%u", img.width, img.height));
    check(s.mx > 0.99, "decode: 高光到满量程（no_auto_bright 但 no_auto_scale）",
          fmt("max=%.4f", s.mx));
    check(s.mean > 0.02 && s.mean < 0.20, "decode: 平均亮度落在合理区间",
          fmt("mean=%.4f", s.mean));
    // 这张样张是偏暖的场景（4000K 左右），相机白平衡之后 R>G>B 是物理上应有的次序。
    check(s.r > s.g && s.g > s.b, "decode: 相机白平衡下 R>G>B（色序没搞反）",
          fmt("R=%.4f G=%.4f B=%.4f", s.r, s.g, s.b));

    // G9：缺省路径必须逐字节等于旧行为。`Options{}` 与显式「temp=0/tint=0」都要走
    // use_camera_wb=1；两次独立解码的 float 缓冲逐字节相同，才能证明新增分支没有碰它。
    {
        latent_raw::Options explicit_zero;
        explicit_zero.wb_temp = 0;
        explicit_zero.wb_tint = 0.0f;
        latent_raw::Image zero;
        const auto zst = latent_raw::decode(dng, explicit_zero, zero);
        check(zst.ok, "wb: 显式 temp=0 仍能解码", zst.reason);
        const bool same = zst.ok && zero.rgb.size() == img.rgb.size() &&
            std::memcmp(zero.rgb.data(), img.rgb.data(), img.rgb.size() * sizeof(float)) == 0;
        check(same, "wb: 缺省与 temp=0/tint=0 逐字节一致（旧行为不变）");
        std::printf("       default bytes=%zu\n", img.rgb.size() * sizeof(float));
    }

    // G9：两组创意白平衡。不猜场景色温，只断言「参数生效 + 方向正确 + 可复现」。
    {
        latent_raw::Options wo;
        wo.wb_temp = 2856;
        wo.wb_tint = 0.0f;
        latent_raw::Options co;
        co.wb_temp = 8000;
        co.wb_tint = 0.0f;
        latent_raw::Image wimg, cimg;
        const auto wst = latent_raw::decode(dng, wo, wimg);
        const auto cst = latent_raw::decode(dng, co, cimg);
        check(wst.ok && cst.ok, "wb: 2856K / 8000K 两次解码都成功",
              wst.reason + " | " + cst.reason);
        if (wst.ok && cst.ok) {
            const Stats ws = stats_of(wimg);
            const Stats cs = stats_of(cimg);
            const double rmse = rmse_rgb(wimg, cimg);
            std::printf("       wb 2856K: mean=%.6f R=%.6f G=%.6f B=%.6f\n"
                        "       wb 8000K: mean=%.6f R=%.6f G=%.6f B=%.6f\n"
                        "       wb RMSE(2856 vs 8000)=%.6f\n",
                        ws.mean, ws.r, ws.g, ws.b, cs.mean, cs.r, cs.g, cs.b, rmse);
            check(ws.r < cs.r, "wb: 2856K 的 R 均值低于 8000K（低 K 更冷）",
                  fmt("R %.6f vs %.6f", ws.r, cs.r));
            check(ws.b > cs.b, "wb: 2856K 的 B 均值高于 8000K（低 K 更蓝）",
                  fmt("B %.6f vs %.6f", ws.b, cs.b));
            check(rmse > 0.001, "wb: 两组参数的输出确实不同（RMSE > 0.001）",
                  fmt("rmse=%.6f", rmse));

            // 5500K 是相对增益零点：应回到相机白平衡（与缺省逐字节一致）。
            latent_raw::Options no;
            no.wb_temp = 5500;
            latent_raw::Image nimg;
            const auto nst = latent_raw::decode(dng, no, nimg);
            const bool same_default = nst.ok && nimg.rgb.size() == img.rgb.size() &&
                std::memcmp(nimg.rgb.data(), img.rgb.data(),
                            img.rgb.size() * sizeof(float)) == 0;
            check(same_default, "wb: 5500K（零点）与缺省相机白平衡逐字节一致");

            // 可复现：同参数再解一次，逐字节相同。
            latent_raw::Image again;
            const auto ast = latent_raw::decode(dng, wo, again);
            const bool same = ast.ok && again.rgb.size() == wimg.rgb.size() &&
                std::memcmp(again.rgb.data(), wimg.rgb.data(),
                            wimg.rgb.size() * sizeof(float)) == 0;
            check(same, "wb: 2856K 重复解码逐字节一致（可复现）");
        }

        // 只调色调：在相机白平衡上只乘绿色增益，必须与缺省不同。
        latent_raw::Options to;
        to.wb_temp = 0;
        to.wb_tint = 100.0f;
        latent_raw::Image timg;
        const auto tst = latent_raw::decode(dng, to, timg);
        check(tst.ok, "wb: tint-only（temp=0, tint=100）解码成功", tst.reason);
        if (tst.ok) {
            const Stats ts = stats_of(timg);
            std::printf("       wb camera+tint100: mean=%.6f R=%.6f G=%.6f B=%.6f\n",
                        ts.mean, ts.r, ts.g, ts.b);
            check(timg.rgb.size() == img.rgb.size() &&
                      std::memcmp(timg.rgb.data(), img.rgb.data(),
                                  img.rgb.size() * sizeof(float)) != 0,
                  "wb: tint-only 与相机白平衡输出不同");
            check(ts.g > s.g, "wb: tint +100 抬高 G 均值",
                  fmt("G %.6f vs %.6f", ts.g, s.g));
        }
    }

    // 半尺寸开关必须只影响尺寸，不影响「能不能解」。
    latent_raw::Options small;
    small.max_pixels = 2;  // 任何 RAW 都被判成超预算
    latent_raw::Image half;
    st = latent_raw::decode(dng, small, half);
    check(st.ok, "decode(half_size) 仍能成功", st.reason);
    if (st.ok) {
        std::printf("       half: %ux%u scale=%u\n", half.width, half.height, half.scale);
        check(half.scale == 2, "half_size: scale=2", "scale=" + std::to_string(half.scale));
        check(half.width == img.width / 2 && half.height == img.height / 2,
              "half_size: 输出边长正好一半",
              fmt("%ux%u", half.width, half.height));
    }

    // 截断的 CR2 / RAF：LibRaw 会分别以 -2（不认识）和 unpack 失败告终，两条路都不能崩。
    struct Case {
        const char* file;
        const char* label;
    } cases[] = {
        {"/CanonRaw.cr2", "decode(截断的 CR2) 返回错误而不是崩"},
        {"/FujiFilm.raf", "decode(截断的 RAF) 返回错误而不是崩"},
    };
    for (const Case& c : cases) {
        latent_raw::Image bad;
        const auto bs = latent_raw::decode(fixtures + c.file, latent_raw::Options{}, bad);
        check(!bs.ok && !bs.reason.empty(), c.label, "reason=" + bs.reason);
        std::printf("       reason: %s\n", bs.reason.c_str());
    }
}

void test_synthetic_cfa() {
    const uint32_t w = 128, h = 128;
    for (int layout = 0; layout < 4; ++layout) {
        auto buf = make_cfa(w, h, layout, 1);
        latent_raw::Image img;
        auto st = latent_raw::decode_bayer(buf.data(), w, h, layout, latent_raw::Options{}, img);
        const std::string name = "decode_bayer(" + std::string(latent_raw::cfa_name(layout)) + ")";
        check(st.ok, name + " 走通 unpack→16bit→float", st.reason);
        if (!st.ok) continue;
        const Stats s = stats_of(img);
        std::printf("       %s %ux%u scale=%u levels=%u min=%.4f max=%.4f mean=%.4f\n",
                    latent_raw::cfa_name(layout), img.width, img.height, img.scale,
                    img.fidelity.distinct_levels, s.mn, s.mx, s.mean);
        check(img.width == w && img.height == h, name + ": 输出尺寸不变",
              fmt("%ux%u", img.width, img.height));
        check(s.in_unit, name + ": 输出在 0..1");
        check(s.mx > s.mn, name + ": 有结构（不是常数图）", fmt("%.4f..%.4f", s.mn, s.mx));

        // 线性性：输入整体 ×2 → 输出整体 ×2（±3%）。任何偷偷的 gamma / tone curve 都会破坏它。
        auto buf2 = make_cfa(w, h, layout, 2);
        latent_raw::Image img2;
        auto st2 =
            latent_raw::decode_bayer(buf2.data(), w, h, layout, latent_raw::Options{}, img2);
        check(st2.ok, name + " ×2 输入仍能解", st2.reason);
        if (st2.ok) {
            const Stats s2 = stats_of(img2);
            const double ratio = s2.mean / s.mean;
            std::printf("       %s 线性性: mean %.4f → %.4f  ratio=%.3f\n",
                        latent_raw::cfa_name(layout), s.mean, s2.mean, ratio);
            check(std::fabs(ratio - 2.0) < 0.06, name + ": 输入×2 → 输出×2（线性光）",
                  fmt("ratio=%.3f", ratio));
        }
    }
    // 布局映射错了会造成串色：把 RGGB 的第 0 个像素当 B 读，通道均值会整体漂。
    auto buf = make_cfa(w, h, 0, 1);
    latent_raw::Image bad;
    auto st = latent_raw::decode_bayer(buf.data(), 16, h, 0, latent_raw::Options{}, bad);
    check(!st.ok, "decode_bayer: 小于 32x32 的缓冲被明确拒绝", "reason=" + st.reason);
    st = latent_raw::decode_bayer(nullptr, w, h, 0, latent_raw::Options{}, bad);
    check(!st.ok, "decode_bayer: null 缓冲被明确拒绝", "reason=" + st.reason);
    st = latent_raw::decode_bayer(buf.data(), w, h, 9, latent_raw::Options{}, bad);
    check(!st.ok, "decode_bayer: 未知 CFA 布局被明确拒绝", "reason=" + st.reason);
}

void test_boundaries() {
    latent_raw::Options o;  // max_pixels = 24000000，half_size = kAuto
    const uint64_t k24 = 24000000ull;
    // v0.34.4 / FR-103：阈值从「2 倍预算」降到「1 倍预算」。旧规则让 24MP 预算下的
    // 45.4MP 机身走全解（mem_image 272MB + float 545MB），解完再丢 3/4。
    check(!latent_raw::half_size_for(k24, o), "half_size: 正好 24MP 预算 → 不降（不超预算）");
    check(latent_raw::half_size_for(k24 + 1, o), "half_size: 超一个像素 → 降");
    check(latent_raw::half_size_for(2 * k24, o), "half_size: 正好 2×预算 → 降（旧版此处不降）");
    check(latent_raw::half_size_for(45ull * 1000 * 1000, o),
          "half_size: 45MP 对 24MP 预算 → 降（M1 的根因分支）");
    check(latent_raw::half_size_for(8256ull * 5504, o), "half_size: 45.4MP(8256×5504) → 降");
    check(latent_raw::half_size_for(100ull * 1000 * 1000, o),
          "half_size: 100MP 对 24MP 预算 → 降采样");
    o.half_size = latent_raw::HalfSize::kOff;
    check(!latent_raw::half_size_for(200ull * 1000 * 1000, o), "half_size: kOff 时永不降");
    o.half_size = latent_raw::HalfSize::kForce;
    check(latent_raw::half_size_for(1000, o), "half_size: kForce 时必降（哪怕只有 1000 px）");
    o.half_size = latent_raw::HalfSize::kAuto;
    o.max_pixels = 0;
    check(!latent_raw::half_size_for(200ull * 1000 * 1000, o), "half_size: max_pixels=0 时永不降");

    check(latent_raw::bits_for_white_level(255) == 8, "bits: 255 → 8");
    check(latent_raw::bits_for_white_level(1023) == 10, "bits: 1023 → 10");
    check(latent_raw::bits_for_white_level(4095) == 12, "bits: 4095 → 12");
    check(latent_raw::bits_for_white_level(16383) == 14, "bits: 16383 → 14");
    check(latent_raw::bits_for_white_level(65535) == 16, "bits: 65535 → 16");
    check(latent_raw::bits_for_white_level(0) == 16, "bits: 缺失(0) → 保守 16");

    check(latent_raw::cfa_from_filters(0, 1, 2) == 0, "cfa: RGGB");
    check(latent_raw::cfa_from_filters(2, 3, 0) == 1, "cfa: BGGR");
    check(latent_raw::cfa_from_filters(1, 0, 2) == 2, "cfa: GRBG");
    check(latent_raw::cfa_from_filters(1, 2, 0) == 3, "cfa: GBRG");
    check(latent_raw::cfa_from_filters(0, 1, 1) == -1, "cfa: 非 2x2 图案(1,1) → -1");
    check(latent_raw::cfa_from_filters(3, 3, 3) == -1, "cfa: 全绿 → -1");
}

// G9：白平衡纯函数。这些性质是「UI 的 2000–12000K / −100..100」与 native 的契约：
// 归一到 G=1、暖光抬 R 压 B、tint 只动 G、0 表示「不接管」。
void test_white_balance_math() {
    float m[4] = {0, 0, 0, 0};
    check(!latent_raw::wb_user_mul(0, 100, m), "wb: temp=0 返回 false（旧 use_camera_wb 路径）");
    check(latent_raw::wb_user_mul(5000, 0, m), "wb: 5000K 可计算");
    check(std::fabs(m[1] - 1.0f) < 1e-6f && std::fabs(m[3] - 1.0f) < 1e-6f,
          "wb: tint=0 时 G 归一到 1（G1=G2）", fmt("G1=%.6f G2=%.6f", double(m[1]), double(m[3])));
    check(m[0] > 0 && m[1] > 0 && m[2] > 0, "wb: 三个增益均为正",
          fmt("R=%.4f G=%.4f B=%.4f", double(m[0]), double(m[1]), double(m[2])));

    float warm[4], cool[4];
    latent_raw::wb_user_mul(2856, 0, warm);   // 白炽灯（UI 低色温 = 画面变冷）
    latent_raw::wb_user_mul(8000, 0, cool);   // 阴天/蓝（UI 高色温 = 画面变暖）
    std::printf("       wb 2856K: R=%.4f G=%.4f B=%.4f\n       wb 8000K: R=%.4f G=%.4f B=%.4f\n",
                double(warm[0]), double(warm[1]), double(warm[2]),
                double(cool[0]), double(cool[1]), double(cool[2]));
    // 约定与 Lightroom 温标一致：低 K = 更蓝（压 R 抬 B），高 K = 更暖（抬 R 压 B）。
    check(warm[0] < cool[0], "wb: 2856K 的 R 相对增益 < 8000K",
          fmt("%.4f vs %.4f", double(warm[0]), double(cool[0])));
    check(warm[2] > cool[2], "wb: 2856K 的 B 相对增益 > 8000K",
          fmt("%.4f vs %.4f", double(warm[2]), double(cool[2])));
    // 5500K 是相对增益的零点（不改变相机白平衡）。
    float daylight[4];
    latent_raw::wb_user_mul(5500, 0, daylight);
    check(std::fabs(daylight[0] - 1.0f) < 1e-4f && std::fabs(daylight[2] - 1.0f) < 1e-4f,
          "wb: 5500K 是零点（R/B 相对增益 = 1）",
          fmt("R=%.6f B=%.6f", double(daylight[0]), double(daylight[2])));

    float green[4], magenta[4], neutral[4];
    latent_raw::wb_user_mul(5000, 0, neutral);
    latent_raw::wb_user_mul(5000, 100, green);
    latent_raw::wb_user_mul(5000, -100, magenta);
    check(green[1] > 1.0f && magenta[1] < 1.0f,
          "wb: tint 正抬高 G、负压低 G",
          fmt("+100=%.4f -100=%.4f", double(green[1]), double(magenta[1])));
    check(std::fabs(green[0] - neutral[0]) < 1e-6f &&
              std::fabs(green[2] - neutral[2]) < 1e-6f,
          "wb: tint 不动 R/B");
    check(std::fabs(green[1] / magenta[1] - 2.0f) < 1e-4f,
          "wb: tint ±100 的 G 增益相差 2 倍（各 ±0.5 EV）",
          fmt("ratio=%.6f", double(green[1] / magenta[1])));

    // 范围/异常输入：0 以外的极端值必须夹在 [0.05,20]。
    for (int t : {1, 1000, 2000, 12000, 100000}) {
        float e[4] = {0, 0, 0, 0};
        const bool okv = latent_raw::wb_user_mul(uint32_t(t), 0, e);
        check(okv && e[0] >= 0.05f && e[0] <= 20.0f && e[2] >= 0.05f && e[2] <= 20.0f,
              "wb: 温度 " + std::to_string(t) + " 的增益在 [0.05,20]",
              fmt("R=%.4f B=%.4f", double(e[0]), double(e[2])));
    }

    // tint-only：在厂商 cam_mul 上只乘绿色增益。
    const float cam[4] = {2.0f, 1.0f, 1.5f, 1.0f};
    float ct[4] = {0, 0, 0, 0};
    check(latent_raw::wb_camera_tint_mul(cam, 100, ct),
          "wb: 相机 tint 可计算（cam_mul 有效）", "");
    check(std::fabs(ct[0] - cam[0]) < 1e-6f && std::fabs(ct[2] - cam[2]) < 1e-6f,
          "wb: 相机 tint 不动 R/B");
    check(std::fabs(ct[1] - std::sqrt(2.0f)) < 1e-4f && std::fabs(ct[3] - std::sqrt(2.0f)) < 1e-4f,
          "wb: 相机 tint +100 → G1/G2 ×√2",
          fmt("G1=%.4f G2=%.4f", double(ct[1]), double(ct[3])));
    const float bad[4] = {0, 0, 0, 0};
    check(!latent_raw::wb_camera_tint_mul(bad, 50, ct),
          "wb: cam_mul 为 0 时拒绝（保持 use_camera_wb）");
    // 3 色相机的 cam_mul[3] 常为 0：G2 必须补成 G1，而不是判无效。
    const float three[4] = {2.0f, 1.0f, 1.5f, 0.0f};
    float c3[4] = {0, 0, 0, 0};
    check(latent_raw::wb_camera_tint_mul(three, 0, c3) &&
              std::fabs(c3[3] - c3[1]) < 1e-6f,
          "wb: cam_mul[3]=0 → G2 沿用 G1",
          fmt("G1=%.4f G2=%.4f", double(c3[1]), double(c3[3])));
}

}  // namespace

// ---- FR-103 / M1：半尺寸路径 vs 全解路径的峰值 RSS -------------------------------
//
// `PeakWorkingSetSize` / `ru_maxrss` 是**进程级历史高水位**：同一个进程里先跑全解再跑
// 半解，两次读到的都是那个大数字。所以父进程用 system() 各起一次自己，一档一个进程，
// 每个进程只解一张图（这也是 raw_perf.sh 的做法）。
//
// 无 45MP 样张，所以用**合成 CFA**（8256×5504 = 45.4MP，A7R 系列读出尺寸）走 decode_bayer；
// 另加一组真样张 8.04MP + 强制 2MP 预算，验证「同一个 half_size 分支在两条解码链上都成立」。
namespace {

#ifdef _WIN32
double peak_rss_mb_now() {
    PROCESS_MEMORY_COUNTERS_EX pmc;
    std::memset(&pmc, 0, sizeof(pmc));
    if (!GetProcessMemoryInfo(GetCurrentProcess(),
                              reinterpret_cast<PROCESS_MEMORY_COUNTERS*>(&pmc),
                              sizeof(pmc))) {
        return -1;
    }
    return static_cast<double>(pmc.PeakWorkingSetSize) / (1024.0 * 1024.0);
}
#else
double peak_rss_mb_now() {
    struct rusage ru;
    if (getrusage(RUSAGE_SELF, &ru) != 0) return -1;
    return static_cast<double>(ru.ru_maxrss) / 1024.0;  // Linux: KB
}
#endif

// 子进程：解一张图，报本进程峰值。只打印一行 `RSS ok=1 peak_mb=..`，父进程照此解析。
int rss_child(const std::string& mode, const std::string& fixtures) {
    latent_raw::Options opts;
    latent_raw::Image img;
    latent_raw::Status st;
    if (mode == "synth-full" || mode == "synth-auto") {
        const uint32_t w = 8256, h = 5504;  // 45.4MP
        const std::vector<uint16_t> cfa = make_cfa(w, h, 0, 1);
        opts.max_pixels = 24000000;
        opts.half_size = mode == "synth-full" ? latent_raw::HalfSize::kOff
                                              : latent_raw::HalfSize::kAuto;
        st = latent_raw::decode_bayer(cfa.data(), w, h, 0, opts, img);
    } else if (mode == "sample-full" || mode == "sample-auto") {
        opts.max_pixels = 2000000;  // 8.04MP 样张 > 2MP 预算 ⇒ auto 半解
        opts.half_size = mode == "sample-full" ? latent_raw::HalfSize::kOff
                                               : latent_raw::HalfSize::kAuto;
        st = latent_raw::decode(fixtures + "/sample-raw.dng", opts, img);
    } else {
        std::printf("RSS ok=0 reason=unknown mode %s\n", mode.c_str());
        return 2;
    }
    if (!st.ok) {
        std::printf("RSS ok=0 reason=%s\n", st.reason.c_str());
        return 3;
    }
    std::printf("RSS ok=1 peak_mb=%.1f w=%u h=%u scale=%u\n", peak_rss_mb_now(), img.width,
                img.height, img.scale);
    return 0;
}

struct RssResult {
    bool ok = false;
    double peak_mb = -1;
    unsigned w = 0, h = 0, scale = 0;
    std::string raw;
};

// 子进程由 `run.sh` 起（这里不用 system()：MSYS 的 `/d/...` 路径在 cmd.exe 里是非法
// 语法，起不来）。本函数只负责把 `rss_<mode>.txt` 读回来。
RssResult read_rss_report(const std::string& mode, const std::string& scratch) {
    RssResult r;
    const std::string out_path = scratch + "/rss_" + mode + ".txt";
    std::FILE* f = std::fopen(out_path.c_str(), "rb");
    if (!f) {
        r.raw = "no " + out_path + "（先跑 run.sh，它负责起子进程）";
        return r;
    }
    char buf[512] = {0};
    const size_t n = std::fread(buf, 1, sizeof buf - 1, f);
    std::fclose(f);
    buf[n] = 0;
    r.raw = buf;
    const char* p = std::strstr(buf, "RSS ok=1 peak_mb=");
    if (p == nullptr) return r;
    double peak = 0;
    unsigned w = 0, h = 0, scale = 0;
    if (std::sscanf(p, "RSS ok=1 peak_mb=%lf w=%u h=%u scale=%u", &peak, &w, &h, &scale) != 4)
        return r;
    r.ok = true;
    r.peak_mb = peak;
    r.w = w;
    r.h = h;
    r.scale = scale;
    return r;
}

void test_half_size_rss(const std::string& scratch) {
    struct Case {
        const char* full;
        const char* aut;
        const char* label;
    } cases[] = {
        {"synth-full", "synth-auto", "45.4MP 合成 CFA（8256×5504）/ 24MP 预算"},
        {"sample-full", "sample-auto", "8.04MP 真样张 / 强制 2MP 预算（同一条 half_size 分支）"},
    };
    for (const Case& c : cases) {
        const RssResult full = read_rss_report(c.full, scratch);
        const RssResult half = read_rss_report(c.aut, scratch);
        check(full.ok && half.ok, std::string("RSS: ") + c.label + " 两档都解开",
              full.raw + " | " + half.raw);
        if (!full.ok || !half.ok) continue;
        const double ratio = half.peak_mb / full.peak_mb;
        std::printf("       %s\n"
                    "         全解   peak_rss=%7.1f MB  %ux%u scale=%u\n"
                    "         半尺寸 peak_rss=%7.1f MB  %ux%u scale=%u\n"
                    "         比值=%.3f（验收线 < 0.60）\n",
                    c.label, full.peak_mb, full.w, full.h, full.scale, half.peak_mb, half.w,
                    half.h, half.scale, ratio);
        check(full.scale == 1 && half.scale == 2,
              std::string("RSS: ") + c.label + " 确实是两条路径",
              fmt("full.scale=%u half.scale=%u", full.scale, half.scale));
        check(ratio < 0.60, std::string("RSS: ") + c.label + " 半尺寸峰值 < 全解的 60%",
              fmt("full=%.1fMB half=%.1fMB ratio=%.3f", full.peak_mb, half.peak_mb, ratio));
    }
}

}  // namespace

int main(int argc, char** argv) {
    if (argc >= 3 && std::strcmp(argv[1], "--rss") == 0) {
        return rss_child(argv[2], argc >= 4 ? argv[3] : std::string("engine-ohos/tests/fixtures"));
    }
    if (argc < 3) {
        std::printf("用法: %s <scratchDir> <fixturesDir>\n", argv[0]);
        return 2;
    }
    const std::string scratch = argv[1];
    const std::string fixtures = argv[2];
    std::printf("== raw_source 宿主单测 ==\nLibRaw: %s\nscratch: %s\nfixtures: %s\n\n",
                latent_raw::libraw_version(), scratch.c_str(), fixtures.c_str());

    test_boundaries();
    std::printf("\n");
    test_white_balance_math();
    std::printf("\n");
    test_probe_failures(scratch);
    std::printf("\n");
    test_preflight(scratch, fixtures);
    std::printf("\n");
    test_synthetic_cfa();
    std::printf("\n");
    test_real_fixtures(fixtures);
    std::printf("\n");
    test_half_size_rss(scratch);

    std::printf("\n== %d 项检查，%d 项失败 ==\n", g_checks, g_failures);
    return g_failures == 0 ? 0 : 1;
}
