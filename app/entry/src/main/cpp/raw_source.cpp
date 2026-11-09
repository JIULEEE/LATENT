// FR-20b / M7：LibRaw 封装。接口与理由见 raw_source.h 顶部注释。
//
// 这个文件只做四件事：①参数集（照抄引擎侧 configure_compatible）②错误码 → 人话
// ③把 dcraw_make_mem_image 的 16bit 结果搬进 float ④把时间花在哪记下来（报告要用）。
#include "raw_source.h"

#include <libraw/libraw.h>

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <exception>
#include <memory>

namespace latent_raw {
namespace {

// 拒绝原因常量：单测与 UI 引用同一份文本（与 tiff16_reader 的 reason 命名空间同风格）。
namespace reason {
inline constexpr const char* kLossyDng =
    "compression 34892 (lossy DNG / JPEG): this LibRaw build has no JPEG decoder "
    "(NODEPS) and cannot unpack it; convert to lossless DNG or export TIFF";
inline constexpr const char* kCorrupt =
    "libraw: unpack/postprocess reported internal errors (file is probably truncated)";
inline constexpr const char* kBadOutput =
    "libraw: postprocess did not produce a 16bit RGB image";
inline constexpr const char* kUnknownException = "libraw: unknown decoder exception";
inline constexpr const char* kNoPixels = "raw: decoded image has zero pixels";
}  // namespace reason

double now_ms() {
    using clock = std::chrono::steady_clock;
    static const clock::time_point t0 = clock::now();
    return std::chrono::duration<double, std::milli>(clock::now() - t0).count();
}

std::string fixed_string(const char* s, size_t cap) {
    if (!s) return std::string();
    size_t n = 0;
    while (n < cap && s[n] != '\0') ++n;
    std::string out(s, n);
    while (!out.empty() && (out.back() == ' ' || out.back() == '\t')) out.pop_back();
    return out;
}

// LibRaw 的错误码是负数枚举；strerror 给的是英文原文，直接拼进去，UI 能看出是哪一层拒的。
std::string libraw_error(int code) {
    const char* text = LibRaw::strerror(code);
    char buf[256];
    std::snprintf(buf, sizeof(buf), "libraw: %s (%d)",
                  text ? text : "unknown error", code);
    return std::string(buf);
}

// --- DNG/TIFF 首个 IFD 的最小读取器（probe 预判用，不依赖 unpack） ----------------
// 为什么自己读：Compression=34892 是「有损 DNG」的唯一判定依据，但它在 open_file 里
// 只是被塞进 LibRaw 的内部字段；某些损坏/半截文件 open_file 会先失败，这时我们仍然
// 需要按头部给出「这是有损 DNG」而不是一句泛泛的 libraw 错误。这里只读第一个 IFD，
// 不碰像素数据，失败也只是 valid=false，绝不影响后面的 LibRaw 探测。
//
// DNG 规则：DNGVersion(50706) 是 4 个 BYTE（1,4,0,0 = 1.4.0.0，字节序不随 TIFF
// 端序交换）；有损压缩由 Compression(259)=34892 表示——DNG 1.4 没有独立的
// “LossyCompression” tag，LossyCompression 只是规范里的概念名。
// CFARepeatPatternDim(33421)=6x6 或 CFAPattern(33422) 有 36 个格子 = X-Trans。
struct DngHeader {
    bool valid = false;
    uint16_t compression = 0;
    uint32_t dng_version = 0;
    uint32_t cfa_repeat_w = 0;
    uint32_t cfa_repeat_h = 0;
    uint32_t cfa_pattern_len = 0;
};

bool read_at(std::FILE* f, uint32_t off, void* dst, size_t n) {
    return std::fseek(f, static_cast<long>(off), SEEK_SET) == 0 &&
           std::fread(dst, 1, n, f) == n;
}

uint16_t read_u16(const unsigned char* p, bool le) {
    return le ? static_cast<uint16_t>(p[0] | (p[1] << 8))
              : static_cast<uint16_t>((p[0] << 8) | p[1]);
}

uint32_t read_u32(const unsigned char* p, bool le) {
    if (le) {
        return static_cast<uint32_t>(p[0]) | (static_cast<uint32_t>(p[1]) << 8) |
               (static_cast<uint32_t>(p[2]) << 16) | (static_cast<uint32_t>(p[3]) << 24);
    }
    return (static_cast<uint32_t>(p[0]) << 24) | (static_cast<uint32_t>(p[1]) << 16) |
           (static_cast<uint32_t>(p[2]) << 8) | static_cast<uint32_t>(p[3]);
}

// 只处理我们关心的 1/3/4 型；其它类型返回 0（调用方会跳过）。
uint32_t unsigned_value(const unsigned char* p, uint16_t type, bool le) {
    switch (type) {
        case 1: return p[0];
        case 3: return read_u16(p, le);
        case 4: return read_u32(p, le);
        default: return 0;
    }
}

DngHeader read_dng_header(const std::string& path) {
    DngHeader h;
    std::FILE* f = std::fopen(path.c_str(), "rb");
    if (!f) return h;
    unsigned char head[8];
    if (std::fread(head, 1, sizeof(head), f) != sizeof(head)) {
        std::fclose(f);
        return h;
    }
    bool le = false;
    if (head[0] == 'I' && head[1] == 'I') {
        le = true;
    } else if (head[0] == 'M' && head[1] == 'M') {
        le = false;
    } else {
        std::fclose(f);  // RAF/CR2 等自有容器：交给 LibRaw 判断
        return h;
    }
    if (read_u16(head + 2, le) != 42) {
        std::fclose(f);  // 不处理 BigTIFF：DNG 规范不用它
        return h;
    }
    const uint32_t ifd = read_u32(head + 4, le);
    unsigned char count_buf[2];
    if (ifd < 8 || !read_at(f, ifd, count_buf, sizeof(count_buf))) {
        std::fclose(f);
        return h;
    }
    const uint16_t entries = read_u16(count_buf, le);
    if (entries == 0 || entries > 4096) {
        std::fclose(f);
        return h;
    }
    h.valid = true;
    for (uint16_t i = 0; i < entries; ++i) {
        unsigned char entry[12];
        if (!read_at(f, ifd + 2 + uint32_t(i) * 12, entry, sizeof(entry))) break;
        const uint16_t tag = read_u16(entry, le);
        const uint16_t type = read_u16(entry + 2, le);
        const uint32_t count = read_u32(entry + 4, le);
        size_t elem = 0;
        switch (type) {
            case 1: case 2: case 6: case 7: elem = 1; break;
            case 3: case 8: elem = 2; break;
            case 4: case 9: case 11: elem = 4; break;
            case 5: case 10: case 12: elem = 8; break;
            default: continue;
        }
        const uint64_t bytes = uint64_t(elem) * uint64_t(count);
        unsigned char inline_or_external[64];
        const unsigned char* value = entry + 8;
        if (bytes > 4) {
            // 只搬我们需要的短数组（DNGVersion 4B / CFARepeatPatternDim 4B /
            // CFAPattern 36B）；更长的数据与预判无关。
            if (bytes > sizeof(inline_or_external)) continue;
            const uint32_t off = read_u32(entry + 8, le);
            if (!read_at(f, off, inline_or_external, size_t(bytes))) continue;
            value = inline_or_external;
        }
        switch (tag) {
            case 259:  // Compression
                h.compression = static_cast<uint16_t>(unsigned_value(value, type, le));
                break;
            case 50706:  // DNGVersion：4 个 BYTE，按语义顺序拼
                if (count >= 4) {
                    h.dng_version = (uint32_t(value[0]) << 24) | (uint32_t(value[1]) << 16) |
                                    (uint32_t(value[2]) << 8) | uint32_t(value[3]);
                }
                break;
            case 33421:  // CFARepeatPatternDim
                if (count >= 2) {
                    h.cfa_repeat_w = unsigned_value(value, type, le);
                    h.cfa_repeat_h = unsigned_value(value + elem, type, le);
                }
                break;
            case 33422:  // CFAPattern
                h.cfa_pattern_len = count;
                break;
            default:
                break;
        }
    }
    std::fclose(f);
    return h;
}

bool header_says_xtrans(const DngHeader& h) {
    return (h.cfa_repeat_w >= 6 && h.cfa_repeat_h >= 6) || h.cfa_pattern_len >= 36;
}

bool is_xtrans(const LibRaw& raw) {
    // LibRaw 用 filters==9 表示 X-Trans：没有 2x2 周期，fcol() 与 half_size 都不成立。
    return raw.imgdata.idata.filters == 9;
}

bool is_full_colour(const LibRaw& raw) {
    // 0xffffffff = 无 CFA（线性 DNG / Foveon 转出的三通道），0 = 信息缺失。
    const unsigned f = raw.imgdata.idata.filters;
    return f == 0xffffffffu || f == 0;
}

bool is_lossy_dng(LibRaw& raw, const DngHeader& header) {
    // 34892 = 有损 JPEG 压缩的 DNG（iPhone ProRAW / Adobe lossy）。NODEPS 构建没有
    // jpeg 解码器，unpack 一定会失败，但失败信息是 "unsupported" 级别的噪音，
    // 在 probe 阶段就点名能让用户直接换格式。两条来源都看：文件头是权威，LibRaw
    // 的解析结果用于非 TIFF 容器 / 我们解析器没覆盖到的写法。
    if (header.compression == 34892) return true;
    const libraw_internal_data_t* internal = raw.get_internal_data_pointer();
    return internal != nullptr && internal->unpacker_data.tiff_compress == 34892;
}

// 与 engine-ohos/upstream/engine/src/io/raw_decoder.cpp:46 的 configure_compatible()
// 逐条相同，唯一差别是 output_color：上游给桌面引擎的是 4=ProPhoto，因为引擎自己
// 再做一次基色转换；这里给 app 的是 1=sRGB——DNG 的相机矩阵本来就往 sRGB 落，
// 配 gamm=(1,1) 得到「线性 sRGB」，正好是 colourConvert.h 的 Gamut::Linear（单位阵），
// 于是 RAW 与 JPEG/TIFF 在同一张画布上显色一致。
void configure_compatible(libraw_output_params_t& params) {
    params.user_qual = 3;  // AHD（X-Trans 由 LibRaw 内部换成它自己的路径）
    params.half_size = 0;  // 由 half_size_for() 按像素预算决定
    params.four_color_rgb = 0;
    params.output_color = 1;  // sRGB 基色
    params.output_bps = 16;
    params.gamm[0] = params.gamm[1] = 1.0;  // 恒等曲线 → 输出是线性光
    params.no_auto_bright = 1;              // 不做自动提亮：亮度由引擎的曝光参数决定
    params.no_auto_scale = 0;               // 仍按 white_level 归一化到 65535
    params.adjust_maximum_thr = 0.0f;
    params.bright = 1.0f;
    params.use_camera_wb = 1;  // 用厂商白平衡（≠ 用户的创意调色，后者在引擎里做）
    params.use_auto_wb = 0;
    params.use_camera_matrix = 1;
    std::fill(std::begin(params.user_mul), std::end(params.user_mul), 0.0f);
    params.user_black = -1;
    std::fill(std::begin(params.user_cblack), std::end(params.user_cblack), -1000001);
    params.user_sat = -1;
    params.user_flip = -1;  // 按 EXIF Orientation 摆正
    params.highlight = 0;   // 0 = 截断；1/2 的补色重建会改变高光滚降，先关掉
    params.exp_correc = 0;
    params.exp_shift = 1.0f;
    params.exp_preser = 0.0f;
    params.threshold = 0.0f;
    params.med_passes = 0;  // 中值去斑会抹掉暗部细节（我们要留着给引擎提亮）
    params.fbdd_noiserd = 0;
    params.dcb_iterations = 0;
    params.dcb_enhance_fl = 0;
    params.no_interpolation = 0;
    params.output_profile = nullptr;
    params.camera_profile = nullptr;
}

// open_file 之后的公共尾巴：unpack → dcraw_process → 16bit → float。
// decode() 与 decode_bayer() 都走这里，保证「合成缓冲」和「真样张」经过的是同一段代码。
Status finish(LibRaw& raw, const Options& opts, Image& out) {
    const auto& sizes = raw.imgdata.sizes;
    const uint64_t raw_pixels = uint64_t(sizes.raw_width) * uint64_t(sizes.raw_height);
    const bool half = !is_xtrans(raw) && half_size_for(raw_pixels, opts);
    raw.imgdata.params.half_size = half ? 1 : 0;
    out.scale = half ? 2 : 1;
    if (!opts.apply_orientation) raw.imgdata.params.user_flip = 0;

    double t = now_ms();
    int st = raw.unpack();
    out.unpack_ms = now_ms() - t;
    if (st != LIBRAW_SUCCESS) return Status{false, libraw_error(st)};
    if (raw.error_count() != 0) return Status{false, reason::kCorrupt};

    // NODEPS 构建里 Nikon HE/HE* 会走到这个 unpacker 然后解不出来；提前点名比让用户
    // 看 "unsupported" 有用。
    const char* unpacker = raw.unpack_function_name();
    if (unpacker && std::strstr(unpacker, "nikon_he") != nullptr) {
        return Status{false,
                      std::string("Nikon HE/HE* compression is not supported by LibRaw ") +
                          LibRaw::version() + "; shoot lossless-compressed NEF or convert"};
    }

    t = now_ms();
    st = raw.dcraw_process();
    out.process_ms = now_ms() - t;
    if (st != LIBRAW_SUCCESS) return Status{false, libraw_error(st)};
    if (raw.error_count() != 0) return Status{false, reason::kCorrupt};

    int mem_err = 0;
    std::unique_ptr<libraw_processed_image_t, void (*)(libraw_processed_image_t*)> mem(
        raw.dcraw_make_mem_image(&mem_err), &LibRaw::dcraw_clear_mem);
    if (mem_err != LIBRAW_SUCCESS || !mem) return Status{false, libraw_error(mem_err)};
    if (mem->type != LIBRAW_IMAGE_BITMAP || mem->bits != 16 || mem->colors < 3 ||
        mem->width == 0 || mem->height == 0) {
        return Status{false, reason::kBadOutput};
    }

    const size_t pixels = size_t(mem->width) * size_t(mem->height);
    const size_t samples = pixels * 3;
    // dcraw_make_mem_image 用 malloc 分配，天然按 max_align 对齐，所以这里按 uint16 读
    // 是安全的（不需要再拷一份 144MB 的临时缓冲——45MP 机身经不起这个峰值）。
    const uint16_t* codes = reinterpret_cast<const uint16_t*>(mem->data);
    out.source_bits = bits_for_white_level(raw.imgdata.color.maximum);

    t = now_ms();
    // 码值域固定 16bit（LibRaw 已按 white_level 归一化到 65535）；传感器位数单独记，
    // 报告里 fileBits 报 12、bufferBits 报 16 才不会自相矛盾。
    out.fidelity = latent_linear::measure(codes, samples, 16);
    out.fidelity.source_bits = out.source_bits;
    out.rgb = latent_linear::to_linear_rgb(codes, samples, 16);
    out.convert_ms = now_ms() - t;

    out.width = mem->width;
    out.height = mem->height;
    if (out.rgb.size() != samples) return Status{false, reason::kNoPixels};
    return Status{true, std::string()};
}

}  // namespace

uint32_t bits_for_white_level(uint32_t white_level) {
    if (white_level == 0) return 16;  // DNG 没写 WhiteLevel：报满量程，别假报 12
    uint32_t bits = 0;
    while ((uint64_t(1) << bits) - 1 < uint64_t(white_level)) ++bits;
    if (bits < 8) bits = 8;
    if (bits > 16) bits = 16;
    return bits;
}

bool half_size_for(uint64_t raw_pixels, const Options& opts) {
    switch (opts.half_size) {
        case HalfSize::kOff: return false;
        case HalfSize::kForce: return true;
        case HalfSize::kAuto: break;
    }
    if (opts.max_pixels == 0) return false;  // 没有预算 = 不设上限
    // 严格「超一个像素就降」：半解的峰值只有全解的 ~1/4（45MP: 817MB → 204MB），
    // 而全解多出来的那部分像素最后必定被 box_downscale 丢掉。
    return raw_pixels > opts.max_pixels;
}

int cfa_from_filters(int f00, int f01, int f11) {
    // 用 (0,0) 与 (0,1) 定位行内布局，(1,1) 用来交叉验证，避免把 4x4 的非 Bayer
    // 图案误判成 2x2。通道序号：0=R 1=G1 2=B 3=G2。
    if (f00 == 0 && f01 == 1 && f11 == 2) return 0;  // RGGB
    if (f00 == 2 && f01 == 3 && f11 == 0) return 1;  // BGGR
    if (f00 == 1 && f01 == 0 && f11 == 2) return 2;  // GRBG
    if (f00 == 1 && f01 == 2 && f11 == 0) return 3;  // GBRG
    return -1;
}

const char* cfa_name(int cfa) {
    switch (cfa) {
        case 0: return "RGGB";
        case 1: return "BGGR";
        case 2: return "GRBG";
        case 3: return "GBRG";
        default: break;
    }
    return "unknown";
}

const char* libraw_version() { return LibRaw::version(); }

Status probe(const std::string& path, ProbeInfo& out) {
    out = ProbeInfo{};
    // 先读文件头：即使 LibRaw 打不开这张有损 DNG，也能给出准确原因。
    const DngHeader header = read_dng_header(path);
    try {
        LibRaw raw(LIBRAW_OPTIONS_NO_DATAERR_CALLBACK);
        const double t0 = now_ms();
        const int st = raw.open_file(path.c_str());
        (void)t0;
        if (st != LIBRAW_SUCCESS) {
            if (header.compression == 34892) {
                // 保留结构化状态供 UI/日志引用，再返回可读原因。
                out.compression = 34892;
                out.dng_version = header.dng_version;
                out.lossy_dng = true;
                return Status{false, reason::kLossyDng};
            }
            return Status{false, libraw_error(st)};
        }

        const auto& idata = raw.imgdata.idata;
        const auto& sizes = raw.imgdata.sizes;
        const auto& color = raw.imgdata.color;
        out.raw_width = sizes.raw_width;
        out.raw_height = sizes.raw_height;
        out.width = sizes.width;
        out.height = sizes.height;
        out.white_level = color.maximum;
        out.black_level = color.black;
        out.bits = bits_for_white_level(color.maximum);
        out.make = fixed_string(idata.make, sizeof(idata.make));
        out.model = fixed_string(idata.model, sizeof(idata.model));
        const char* unpacker = raw.unpack_function_name();
        out.decoder = unpacker ? unpacker : "";
        out.libraw_version = LibRaw::version();
        out.compression = header.compression;
        if (out.compression == 0) {
            const libraw_internal_data_t* internal = raw.get_internal_data_pointer();
            if (internal != nullptr) {
                out.compression = static_cast<uint16_t>(internal->unpacker_data.tiff_compress);
            }
        }
        out.dng_version = header.dng_version;
        out.lossy_dng = is_lossy_dng(raw, header);
        out.xtrans = is_xtrans(raw) || header_says_xtrans(header);
        if (out.xtrans || is_full_colour(raw)) {
            out.cfa = -1;
        } else {
            out.cfa = cfa_from_filters(raw.fcol(0, 0), raw.fcol(0, 1), raw.fcol(1, 1));
        }
        return Status{true, std::string()};
    } catch (const std::exception& e) {
        return Status{false, std::string("libraw: exception: ") + e.what()};
    } catch (...) {
        return Status{false, reason::kUnknownException};
    }
}

Status decode(const std::string& path, const Options& opts, Image& out) {
    out = Image{};
    try {
        // NO_DATAERR_CALLBACK：LibRaw 默认把 "Unexpected end of file" 之类直接打到
        // stderr，真机上就进了 hilog 的噪音里；错误码我们自己取。
        LibRaw raw(LIBRAW_OPTIONS_NO_DATAERR_CALLBACK);
        configure_compatible(raw.imgdata.params);
        const double t0 = now_ms();
        const int st = raw.open_file(path.c_str());
        out.open_ms = now_ms() - t0;
        if (st != LIBRAW_SUCCESS) return Status{false, libraw_error(st)};
        if (is_lossy_dng(raw, read_dng_header(path))) return Status{false, reason::kLossyDng};
        return finish(raw, opts, out);
    } catch (const std::exception& e) {
        // LibRaw 抛的是枚举 LibRaw_exceptions（不是 std::exception），两个 catch 都要有。
        return Status{false, std::string("libraw: exception: ") + e.what()};
    } catch (...) {
        return Status{false, reason::kUnknownException};
    }
}

Status decode_bayer(const uint16_t* cfa, uint32_t raw_width, uint32_t raw_height,
                    int cfa_layout, const Options& opts, Image& out) {
    out = Image{};
    if (cfa == nullptr || raw_width < 32 || raw_height < 32) {
        return Status{false, "bayer: buffer is null or smaller than 32x32"};
    }
    // LibRaw::open_bayer 的 bayer_pattern 是「一个字节的 filters 低位」：
    // 0x94=RGGB 0x61=GRBG 0x49=GBRG 0x16=BGGR（由 fcol() 实测反推，见报告 §5）。
    unsigned char pattern = 0;
    switch (cfa_layout) {
        case 0: pattern = 0x94; break;
        case 1: pattern = 0x16; break;
        case 2: pattern = 0x61; break;
        case 3: pattern = 0x49; break;
        default: return Status{false, "bayer: unknown CFA layout"};
    }
    try {
        LibRaw raw(LIBRAW_OPTIONS_NO_DATAERR_CALLBACK);
        configure_compatible(raw.imgdata.params);
        const size_t bytes = size_t(raw_width) * size_t(raw_height) * 2;
        const int st = raw.open_bayer(reinterpret_cast<const unsigned char*>(cfa),
                                      static_cast<unsigned>(bytes), static_cast<ushort>(raw_width),
                                      static_cast<ushort>(raw_height), 0, 0, 0, 0, 0, pattern,
                                      0, 0, 0);
        if (st != LIBRAW_SUCCESS) return Status{false, libraw_error(st)};
        return finish(raw, opts, out);
    } catch (const std::exception& e) {
        return Status{false, std::string("libraw: exception: ") + e.what()};
    } catch (...) {
        return Status{false, reason::kUnknownException};
    }
}

}  // namespace latent_raw
