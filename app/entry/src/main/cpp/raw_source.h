// FR-20b / M7：RAW（DNG/CR2/CR3/NEF/ARW/RAF/ORF/RW2）→ 线性 sRGB float 缓冲。
//
// 为什么不是自己写解码器：CFA 去马赛克 + 相机矩阵 + 黑电平 + 坏点，任何一项写错都
// 只是「看起来能出图」，色偏却要用户去猜。这里用 LibRaw（LGPL-2.1，独立 libraw.so，
// 见 设计文档），参数集逐字照抄引擎侧的
// `engine-ohos/upstream/engine/src/io/raw_decoder.cpp:46` 的 `configure_compatible()`，
// 只把 `output_color` 从 4(ProPhoto) 改成 1(sRGB)——理由见下。
//
// 输出契约与 16bit TIFF 路径完全一致：交错 RGB float、0..1 线性光、**唯一一处 /65535**
// 走 `latent_linear::to_linear_rgb`，下游（colourConvert / box_downscale / 引擎）不需要
// 知道自己吃的是 RAW 还是 TIFF。
//
// host 单测（app/entry/src/main/cpp/tests/raw_source_test.cpp）直接编译同一份 .cpp，
// 不 mock LibRaw：合成的 CFA 缓冲走 `decode_bayer()`（LibRaw::open_bayer 的封装），
// 真样张走 `decode()`，两条路最后都汇到同一个 `finish()`。
#ifndef LATENT_RAW_SOURCE_H_
#define LATENT_RAW_SOURCE_H_

#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

#include "linear_input.h"

namespace latent_raw {

// 与 latent_tiff16::Status 同形状：ok=false 时 reason 是给用户看的一句话（中文叙事 +
// 英文关键词，UI 直接显示），不是给开发者看的栈回溯。
struct Status {
    bool ok = false;
    std::string reason;
};

// probe 只 open_file（<50ms，不 unpack、不去马赛克），够 UI 在导入前判断
// 「这个文件能不能解、要不要提示换格式」。
struct ProbeInfo {
    uint32_t raw_width = 0;   // 传感器读出尺寸（含 margin），用于 half_size 判定
    uint32_t raw_height = 0;
    uint32_t width = 0;       // LibRaw 认为的「有效画面」尺寸
    uint32_t height = 0;
    uint32_t bits = 0;        // 由 white_level 推出的位深，不是猜的
    int cfa = -1;             // 0=RGGB 1=BGGR 2=GRBG 3=GBRG，-1=非 2x2 Bayer（X-Trans/线性）
    uint32_t white_level = 0;
    uint32_t black_level = 0;
    std::string make;
    std::string model;
    std::string decoder;      // LibRaw 的 unpack_function_name()，排查「哪种压缩解不了」用
    std::string libraw_version;
    bool lossy_dng = false;   // compression=34892（iPhone ProRAW）：NODEPS 构建解不了
    // 直接来自 TIFF/DNG 首个 IFD（不是猜的）：Compression(259) / DNGVersion(50706)。
    // 非 TIFF 容器（RAF/CR2 自有头）这两个字段保持 0，此时以 LibRaw 的 filters 为准。
    uint16_t compression = 0;  // 259；0 = 文件没写（TIFF 默认 1 = 未压缩）
    uint32_t dng_version = 0;  // 50706，按字节语义编码：1.4.0.0 -> 0x01040000
    // X-Trans：LibRaw filters==9，或 DNG 的 CFARepeatPatternDim(33421)=6x6 /
    // CFAPattern(33422) 是 36 字节的 6x6 排列。与 cfa=-1（非 2x2 Bayer）互相独立：
    // cfa=-1 还包含线性 DNG，xtrans 只标记真正的 X-Trans。
    bool xtrans = false;
};

// 半尺寸（LibRaw `params.half_size=1`）策略。v0.34.4 / FR-103 之前这里是
// `bool allow_half_size` + 「超过预算 2 倍才降」，于是 24MP 预算下 45.4MP 的机器走全解：
// mem_image 272 MB + float 545 MB，解完再 box_downscale 丢掉 3/4 —— 峰值换来的分辨率
// 一秒都没用上。现在改成显式三态，默认按预算一个像素都不多解。
enum class HalfSize : uint8_t {
    kAuto = 0,   // raw_width*raw_height > max_pixels 就半解（默认）
    kForce = 1,  // 调用方明确要半解（预览 / 诊断）
    kOff = 2,    // 调用方明确要全解（高像素导出：宁可贵也要分辨率）
};

struct Options {
    // 与 imageService 的 openPixelBudget() 对齐：12MP 常规 / 24MP 高预算。
    uint64_t max_pixels = 24000000;
    // 超预算就半解：45MP 全解 ~817 MB 峰值，半解 ~204 MB，而最终产物本来就在预算内。
    HalfSize half_size = HalfSize::kAuto;
    // 预览/编辑都要正立，所以默认让 LibRaw 按 EXIF Orientation 转（dcraw_make_mem_image 自带）。
    bool apply_orientation = true;
    // --- G9：RAW 解码白平衡（v0.60.0）----------------------------------------
    // 0 = 不接管，保持旧的 `use_camera_wb=1`（相机厂商白平衡）。非 0 时改成
    // `use_camera_wb=0/use_auto_wb=0` + `user_mul[]`，由调用方给创意白平衡。
    // 范围在 native 侧再夹一次（2000..12000K），不信任 UI 传值。
    uint32_t wb_temp = 0;
    // 色调 −100..100：0 = 中性。正数把绿通道增益抬高（画面偏绿），负数压低（偏品红）。
    float wb_tint = 0.0f;
};

struct Image {
    uint32_t width = 0;
    uint32_t height = 0;
    std::vector<float> rgb;   // 交错 RGB，0..1，线性光
    uint32_t source_bits = 0; // 传感器位深（12/14/16），用于 fidelity 自证
    latent_linear::Fidelity fidelity;
    uint32_t scale = 1;       // 1=全尺寸，2=half_size（UI 的「已降采样」提示用）
    double open_ms = 0;
    double unpack_ms = 0;
    double process_ms = 0;
    double convert_ms = 0;
};

// 只读头部信息。失败时 out 保持默认值，reason 可显示。
Status probe(const std::string& path, ProbeInfo& out);

// 完整解码。所有异常都在这里被吃掉（LibRaw 抛的是枚举 LibRaw_exceptions，
// catch(std::exception) 抓不到，必须有 catch(...)）。
Status decode(const std::string& path, const Options& opts, Image& out);

// --- 以下三条是纯函数，单测直接断言边界 ---------------------------------------

// raw_pixels > max_pixels 就半解（v0.34.4：阈值从 2 倍改成 1 倍，见 FR-103）。
// `opts.half_size` 为 kForce/kOff 时直接按显式值返回，不再看预算；max_pixels=0 表示
// 「没有预算」（合成 CFA 单测），此时 auto 不降。
bool half_size_for(uint64_t raw_pixels, const Options& opts);

// white_level=4095 → 12；0（某些 DNG 不写）→ 16（保守：宁可报高也不假报低）。
uint32_t bits_for_white_level(uint32_t white_level);

/**
 * G9：色温 + 色调 → LibRaw `user_mul[4]`（R/G/B/G2）。
 *
 * 返回 false = `temp_k == 0`，调用方必须保持 `use_camera_wb=1`（向后兼容：0 表示
 * 「不接管」，不是 0K）。返回 true 时 out 已填好，可直接写进
 * `libraw_output_params_t::user_mul`，并把 use_camera_wb / use_auto_wb 置 0。
 *
 * 推导（注释里也写了一遍，单测直接断言这些性质）：
 * 1. 普朗克黑体轨迹上按 Kim et al. (2002) 求 CCT → CIE 1931 xy；
 * 2. xyY 取 Y=1 → XYZ，再乘 sRGB(D65) 矩阵得到该光源的线性 sRGB 色度；
 * 3. 白平衡增益 = 光源 RGB 的倒数（把中性灰的 R=G=B 拉回相等），再**归一到 G=1**；
 * 4. tint 只动绿：正 tint 把 G 增益抬高（2^(tint/100 × 0.5)，即 ±100 约 ±0.5 EV），
 *    R/B 不动。LibRaw 只比较 user_mul 之间的相对比例，所以绝对值不影响结果。
 * 5. 每个增益夹在 [0.05, 20]；极端 CCT 下矩阵项可能为负/接近 0，不夹会放大噪点。
 */
bool wb_user_mul(uint32_t temp_k, float tint, float out[4]);

/**
 * G9 补充：色温仍是 0（相机白平衡）但用户只调了色调时，在厂商 `cam_mul` 上只乘
 * 绿色增益（正 tint 抬高 G）。`cam_mul` 无效（<=0 / 未解析）时返回 false，调用方
 * 保持 `use_camera_wb=1`。这条让「只拖色调」也有可见效果，而不是被静默吞掉。
 */
bool wb_camera_tint_mul(const float cam_mul[4], float tint, float out[4]);

// 2x2 Bayer 的通道布局 → cfa 枚举。**必须由 LibRaw 的 fcol() 运行时给出**：
// filters 的位模式随 crop/margin 变化（sample-raw.dng 的 filters 是 0xb4b4b4b4 而不是
// 教科书的 0x94949494），任何「魔术常量表」都会在这里错。返回 -1 = 不是 2x2 Bayer。
int cfa_from_filters(int f00, int f01, int f11);

const char* cfa_name(int cfa);

// LibRaw 的版本串（"0.22.2-Release"）。验收要求证明这个串真的在 .so 里。
const char* libraw_version();

// 合成/裸 CFA 缓冲走同一条解码链（unpack → dcraw_process → 16bit → float）。
// 单测用它证明「转换代码本身没问题」，把「样张/文件格式」这一层变量隔离出去。
Status decode_bayer(const uint16_t* cfa, uint32_t raw_width, uint32_t raw_height,
                    int cfa_layout, const Options& opts, Image& out);

}  // namespace latent_raw

#endif  // LATENT_RAW_SOURCE_H_
