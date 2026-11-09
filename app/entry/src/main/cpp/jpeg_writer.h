// 导出用的 baseline JPEG 编码器（4:4:4）。
//
// 为什么不直接用 OHOS 的 `ImagePacker`：`PackingOption` 只有 format/quality，
// 没有采样因子开关，系统编码器默认出 4:2:0 —— 对胶片模拟是致命的：颗粒是
// 单像素级的高频色噪声，染料云的色相过渡也全在色度通道，4:2:0 会把每 2×2
// 像素的色度合成一个值，正好抹掉这两样东西。所以导出的最后一公里自己编码。
//
// 为什么不用 stb_image_write：它的 4:4:4 是质量阈值的副作用
// （`subsample = quality <= 90`）—— 想要 4:4:4 就必须把质量抬到 91 以上，
// 低质量档位不可用。这里自写 baseline 编码器：量化表随质量 1..100 缩放，
// 采样因子恒为 1×1，并可选写 APP1(Exif) / APP2(ICC)。
#pragma once

#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

namespace latent_jpeg {

/** 导出默认质量。 */
constexpr int kExportQuality = 95;

/** 合法质量区间：两端都钳住，中间的 60/92 等档位不会被偷偷改值。 */
constexpr int kMinQuality = 1;
constexpr int kMaxQuality = 100;

/** 失败原因（`Result.code`），便于日志区分而不是只有一个 false。 */
enum ErrorCode {
    kOk = 0,
    kNullInput = 1,
    kBadDimensions = 2,
    kTooLarge = 3,
    kIccTooLarge = 4,
    kExifTooLarge = 5,
    kSelfCheckFailed = 6,
    kOutOfMemory = 7,
};

struct Result {
    bool ok = false;
    int code = kOk;
    std::vector<uint8_t> bytes;
    /** 实际生效的质量（只做 1..100 钳位，不会为了采样因子抬质量）。 */
    int quality = 0;
    /** 回读 SOF0 得到的采样因子：1 = 4:4:4。编码完立刻自证，不靠"应该"。 */
    int h_samp = 0;
    int v_samp = 0;
    /** 写进去的 ICC 字节数与 APP2 分片数（0 = 没写段）。 */
    size_t icc_bytes = 0;
    int icc_chunks = 0;
    /** 写进去的 EXIF TIFF 字节数（0 = 没写段）。 */
    size_t exif_bytes = 0;
    std::string error;
};

/**
 * RGBA8 → baseline JPEG（**固定 4:4:4**）。
 *
 * `rgba` 必须正好 `width*height*4` 字节（引擎的 RGBA 输出与 `readPixelsToBuffer`
 * 都是这个布局）；alpha 不参与编码。
 *
 * `icc` 是完整 ICC profile 字节（>64 KB 会自动切成多个 APP2 段），
 * `exif_tiff` 是 TIFF 头开始的那一段（不带 "Exif\0\0"，由编码器补）。
 * 两者都可为空。失败时 `ok=false`，`code` 给出原因、`error` 是给人看的一句话。
 */
Result encode_rgba8_444(const uint8_t* rgba, int width, int height, int quality,
                        const uint8_t* icc = nullptr, size_t icc_size = 0,
                        const uint8_t* exif_tiff = nullptr, size_t exif_size = 0);

/** 从 JPEG 字节里读第一个 SOF 的 Y 分量采样因子；找不到返回 false。 */
bool read_sampling(const uint8_t* jpeg, size_t size, int* h_samp, int* v_samp);

/** 给日志用：'4:4:4' / '4:2:0' / '4:2:2' / '?'。 */
const char* sampling_name(int h_samp, int v_samp);

}  // namespace latent_jpeg
