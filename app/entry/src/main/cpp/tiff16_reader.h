// FR-20 / M6：16bit TIFF **输入**解码器（宿主可编译）。
//
// 为什么自己写而不是用 Image Kit / 引擎的 `io/image_writer.cpp`：
//   1) Image Kit 解 TIFF 只保证 8bit（RAW 更只会给内嵌预览），16bit 的 1024 级灰阶
//      到它手里就被压成 256 级——这正是 M6 要消灭的那一步；
//   2) 引擎侧 `src/io/image_writer.cpp:129-137` 只有 Windows 分支，读盘器本来就不存在。
//
// 支持面（刻意窄，宁可明确拒绝也不猜）：
//   压缩：1 = 无压缩、5 = LZW、8 = Deflate、32946 = Deflate(旧码)
//   光度：2 = RGB、1 = BlackIsZero 灰度（复制成三通道）
//   位深：8 或 16（`BitsPerSample` 三个分量必须相同）
//   样本格式：1 = uint、2 = int（SampleFormat 缺省按 1）
//   组织：strip（可多 strip）、chunky（PlanarConfiguration=1）、predictor 1 或 2
//   字节序：只收 `II`（小端）。`MM` 明确拒绝——16bit 大端 TIFF 在本项目里没有生产来源，
//   为一个不存在的输入写一套字节交换分支，等于给没人走的路留测试义务。
//
// 拒绝时 `Status::reason` 一定点名**是哪个 tag、为什么**，形如
//   `tag 322 (TileWidth): tiled TIFF is not supported (strip-based only)`
// 这样 UI 能把原因原样给用户，单测也能逐字断言（见 engine-ohos/tests/tiff16_reader）。
#ifndef LATENT_TIFF16_READER_H_
#define LATENT_TIFF16_READER_H_

#include <cstdint>
#include <string>
#include <vector>

namespace latent_tiff16 {

// 拒绝原因常量：单测与 UI 都引用同一份文本，避免"报告里说会拒绝、代码里换了句话"。
namespace reason {
inline constexpr const char* kUnreadable = "file: cannot be opened or is shorter than 8 bytes";
inline constexpr const char* kBadMagic =
    "header: not a TIFF (first two bytes are neither 'II' nor 'MM')";
inline constexpr const char* kBigEndian =
    "header 'MM': big-endian TIFF is not supported (little-endian 'II' only)";
inline constexpr const char* kBadVersion = "header: TIFF version field is not 42";
inline constexpr const char* kNoIfd = "header: first IFD offset is 0 (no image directory)";
inline constexpr const char* kTruncated = "file: truncated while reading tags or pixel data";
inline constexpr const char* kTiled =
    "tag 322 (TileWidth): tiled TIFF is not supported (strip-based only)";
inline constexpr const char* kCompression =
    "tag 259 (Compression): only none(1), LZW(5) and Deflate(8/32946) are supported";
inline constexpr const char* kPhotometricCmyk =
    "tag 262 (PhotometricInterpretation)=5: CMYK is not supported";
inline constexpr const char* kPhotometricYcc =
    "tag 262 (PhotometricInterpretation)=6: YCbCr is not supported";
inline constexpr const char* kPhotometricPalette =
    "tag 262 (PhotometricInterpretation)=3: palette (indexed) is not supported";
inline constexpr const char* kPhotometricWhiteIsZero =
    "tag 262 (PhotometricInterpretation)=0: WhiteIsZero is not supported";
inline constexpr const char* kPhotometricOther =
    "tag 262 (PhotometricInterpretation): only RGB(2) and BlackIsZero gray(1) are supported";
inline constexpr const char* kAlpha =
    "tag 277 (SamplesPerPixel)=4: 4-channel (alpha) TIFF is not supported";
inline constexpr const char* kSamples =
    "tag 277 (SamplesPerPixel): RGB needs 3 samples, gray needs 1";
inline constexpr const char* kExtraSamples =
    "tag 338 (ExtraSamples): alpha/extra samples are not supported";
inline constexpr const char* kBits =
    "tag 258 (BitsPerSample): only 8 and 16 are supported, and all samples must match";
inline constexpr const char* kFloat =
    "tag 339 (SampleFormat)=3: floating point samples are not supported";
inline constexpr const char* kSampleFormat =
    "tag 339 (SampleFormat): only unsigned(1) and signed(2) integers are supported";
inline constexpr const char* kPredictor =
    "tag 317 (Predictor)=3: floating point predictor is not supported";
inline constexpr const char* kPlanar =
    "tag 284 (PlanarConfiguration)=2: planar TIFF is not supported (chunky only)";
inline constexpr const char* kTooLarge =
    "tag 256/257 (ImageWidth/ImageLength): more than 64000000 pixels";
inline constexpr const char* kNoStrips = "tag 273/279 (StripOffsets/StripByteCounts): missing";
inline constexpr const char* kLzwCorrupt = "tag 259 (Compression)=5: LZW stream is corrupt";
inline constexpr const char* kDeflateCorrupt = "tag 259 (Compression)=8: Deflate stream is corrupt";
inline constexpr const char* kSizeMismatch =
    "tag 279 (StripByteCounts): decoded bytes do not cover width*height*samples";
}  // namespace reason

// 支持的压缩方式（数值即 TIFF tag 259 的值）。
enum class Compression : uint16_t {
    None = 1,
    Lzw = 5,
    Deflate = 8,
    DeflateOld = 32946,
};

// 一个 TIFF 目录里与"能不能读、读出来是什么"有关的全部字段。
struct Info {
    uint32_t width = 0;
    uint32_t height = 0;
    uint16_t bits_per_sample = 0;    // 258
    uint16_t samples_per_pixel = 0;  // 277
    uint16_t photometric = 0;        // 262
    uint16_t compression = 0;        // 259
    uint16_t sample_format = 1;      // 339, 缺省 unsigned
    uint16_t planar_config = 1;      // 284, 缺省 chunky
    uint16_t predictor = 1;          // 317, 缺省 none
    uint16_t orientation = 1;        // 274, 只用于报告（不做旋转）
    // v0.34.4 / FR-103：色彩语义标签。301 = TransferFunction（1 = identity，即线性），
    // 34675 = ICC profile。没写 301 的 TIFF 只能按「显示参考 sRGB」解，不能当线性。
    bool has_transfer_function = false;
    uint32_t transfer_function = 0;  // 301 的第一个值
    bool has_icc = false;            // tag 34675 存在（我们不解 ICC，只用来解释缺省）
    bool little_endian = true;
    bool tiled = false;              // 322/323/324 出现即 true
};

struct Status {
    bool ok = false;
    std::string reason;  // ok 时为空
};

// 解码结果。`rgb` 是 **chunky、三通道、原始样本值**：
//   16bit 文件 → 0..65535（不缩放、不 clamp，signed 时按 int16 位型解释后仍是 16bit 数）
//   8bit  文件 → 0..255（同样不放大到 0..65535；归一化由调用方按 bits 决定）
// 这样单测可以逐点比"解码后 == 写入的原始值"，而不是比"经过某次缩放之后的值"。
struct Image {
    Info info;
    std::vector<uint16_t> rgb;
    uint32_t width() const { return info.width; }
    uint32_t height() const { return info.height; }
    size_t pixel_count() const { return size_t(info.width) * info.height; }
};

// 只读 tag，不解像素（UI 选图后先问一句"这文件能不能进"）。
Status probe_file(const std::string& path, Info* info);
// 解 tag + 解全部 strip + 展开成三通道。
Status decode_file(const std::string& path, Image* image);
// 同一套逻辑的内存版：单测造完字节直接喂，不落盘也能跑。
Status probe_bytes(const std::vector<unsigned char>& bytes, Info* info);
Status decode_bytes(const std::vector<unsigned char>& bytes, Image* image);

}  // namespace latent_tiff16

#endif  // LATENT_TIFF16_READER_H_
