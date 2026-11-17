# LibRaw 接进 LATENT 鸿蒙版：施工方案（FR-20b 完整 RAW 导入）

> 只读调研报告 · 2026-11-06 · 根 `D:/12423/Documents/project/SpektraLab-oh`
> 决策前提（用户 2026-11-06）：FR-20b 要做，方案 = 接 LibRaw，LGPL-2.1 动态链接可接受。
> 证据标注约定：`文件:行` 指本仓库；`LibRaw-0.22.3:文件:行` 指官方源码树（本次实测下载解包于 `/tmp/lr/LibRaw-0.22.3`）；
> 「需实测」= 本机无法在不构建的前提下确认。

---

## §0 结论

**做，但不要从零写解码器——仓库里已经有一份验证过的 LibRaw 集成，照着抄参数集即可。**
`engine-ohos/upstream/engine/src/io/raw_decoder.cpp:46-80` 的 `configure_compatible()`
就是本项目对「RAW → 16bit 线性」已经拍过板的全部策略（full-size AHD、`output_bps=16`、
`gamm=(1,1)` 恒等曲线、`no_auto_bright=1`、`use_camera_wb=1`），上游还有两个现成的宿主测试
（`engine-ohos/upstream/engine/tests/raw_decoder_errors.cpp`、`tests/raw_headroom.cpp`）。
所以我们新增的 `raw_source.{h,cpp}` 只是「把这份策略搬进 app 侧 + 按像素预算缩放 + 吐
`latent_linear` 认得的 float」这一层薄壳，**约 300 行，不是 1500 行**。

构建上有三条硬事实（都实测过，不是估计）：
1. **`-DNODEPS` 是编译必需**：LibRaw 的 `internal/defines.h:65-78` 在未定义 `NO_JPEG`/`NO_LCMS`
   时会 `#include <jpeglib.h>` / `<lcms2.h>`，而本机 NDK（`D:/Software/DevEco Studio/sdk/default/openharmony/native`，
   API 24 / 6.1.1.125）**这两个头都不存在**（`zlib.h` 存在，`libz.so` 存在）。
2. **OpenMP 必须关，而且它没有 CMake 选项**：LibRaw 只有 `LIBRAW_USE_OPENMP` 宏
   （`LibRaw-0.22.3:src/decoders/crx.cpp:209` 等），没有 `-DUSE_OPENMP=OFF` 这种东西；
   NDK sysroot 里没有 libomp（`ls .../sysroot/usr/lib/aarch64-linux-ohos | grep omp` 为空）。
3. **LibRaw 官方不支持 CMake**（`LibRaw-0.22.3:README.cmake:1-5`：2014-10-23 起脚本移到
   `LibRaw-cmake` 仓库），所以 `add_subdirectory(LibRaw)` 这条路不存在，只能用
   `file(GLOB_RECURSE src/*.cpp)` + 自己的宏——引擎的 `engine-ohos/upstream/engine/cmake/LibRaw.cmake:17-35`
   正是这么干的，直接复用这个写法。

一处**必须先拍板的颜色分歧**：上游 RAW 走 `output_color = 4`（**线性 ProPhoto**，
`raw_decoder.cpp:50` + `raw_decoder.hpp:62-64` 注释），而 app 侧现有 16bit TIFF 路径把一切
换算到**线性 sRGB**（`app/entry/src/main/cpp/colourConvert.h`，全文没有 ProPhoto 矩阵）。
同一个引擎输入口，桌面喂 ProPhoto、app 喂 sRGB —— RAW 在 app 里应选哪个，见 §4，建议 **sRGB**。

总量：**3.5 人日**（7 个 0.5 人日步骤，§6），另有 0.5 人日缓冲。包体 +1.5–3 MB（需实测）。
主验收样本已入库且是真样张：`engine-ohos/tests/fixtures/sample-raw.dng`
（Canon EOS 350D 的 DNG，raw 3516×2328 → 可见 3456×2304，12bit，RGGB），
对比 Image Kit 只给的 1024×683，长边 **3.375×**、像素 **11.4×**，§7 的「≥3×」指标可证。

---

## §1 版权与版本

### 1.1 版本：跟仓库既有 pin 走 0.22.2，别自己升

| 事实 | 证据 |
|---|---|
| 上游当前稳定版 | **0.22.3**，`published_at 2026-10-26T11:27:10Z`（GitHub releases API 实测，`0.22.2 = 2026-07-16`，`0.22.1 = 2026-04-06`） |
| 本仓库 pin | **0.22.2**，死锁三重校验：zip SHA-256 / commit / tree id（`engine-ohos/upstream/engine/setup-libraw.sh:30-32`：`version=0.22.2`、`zip_sha256=02275a04cf0d1477ab9fd7ee231ddea59e7b14497458da6e3ba957517d6655c7`、`git_commit=b93f6e45c194f5df9b02a43b1af9a54b4f41f33f`、`git_tree=0fd7d10c62714db90d9fa922230916a030c2d6d3`） |
| CMake 侧的硬校验 | `engine-ohos/upstream/engine/cmake/LibRaw.cmake:8-13`：非 `0.22.2` 直接 `FATAL_ERROR "This RAW integration is validated with LibRaw 0.22.2 only"` |
| 官方源码树里没有 `CMakeLists.txt` | `LibRaw-0.22.3`：根目录只有 `configure.ac`/`Makefile.dist`/`Makefile.am`/`*.pro`/`buildfiles/`；`README.cmake:1-5` 声明 CMake 不由官方维护 |

**建议**：app 侧也用 **0.22.2**。理由不是保守，是可回归性——桌面端 RAW 出图是 0.22.2 解出来的，
手机端用 0.22.3 的话「同一张 RAW，两端不一样」会变成**解码器版本差**，以后任何出图差异都无法归因。
要升 0.22.3 就两端一个 PR 一起升，并把 `LibRaw.cmake:8-13` 的三处版本断言同步改掉。

### 1.2 许可：双许可，我们选 LGPL-2.1（与 `doc/05-31` / `doc/01` R9 一致）

`LibRaw-0.22.3:COPYRIGHT:5-11` 原文：「LibRaw is free software; you can redistribute it and/or
modify it under the terms of the one of two licenses as you choose: 1. GNU LESSER GENERAL PUBLIC
LICENSE version 2.1 … 2. COMMON DEVELOPMENT AND DISTRIBUTION LICENSE (CDDL) Version 1.0」。
两份全文在源码根：`LICENSE.LGPL`、`LICENSE.CDDL`（`LibRaw.cmake:36-39` 已经把这两个 notice
`configure_file` 到产物目录，app 侧照抄这一段即可，别自己写文案）。

内部第三方代码（都在 `COPYRIGHT:13-30`，不额外增加义务）：
dcraw.c（Dave Coffin，LibRaw **不使用**其 RESTRICTED 部分）、DCB/FBDD 去马赛克与降噪（BSD-3）、
X3F（BSD-3）、Adobe DNG SDK 片段（MIT）。

对应仓库现有记录：
- `doc/05-开发文档/31-第三方许可清单.md:30` 已登记「LibRaw 0.22.2（可选）**LGPL-2.1**，v1 未启用；启用时必须**动态链接** `libraw.so`；若启用：单独 .so、可替换、`关于` 页登记」。
- 同表 `:80` 待办：「LibRaw 若在 M8 启用，改为动态链接并更新本表」。
- `doc/01-可行性评估与风险.md:199`：「LibRaw（若启用）LGPL-2.1 → 动态链接 + 可替换」。

### 1.3 源码体积

| 项 | 数值 | 怎么量的 |
|---|---|---|
| 发布包 | **612,705 B**（`.tar.gz`，GitHub codeload） | 实测下载 |
| 解包后整棵树 | **3.4 MB** | `du -sh LibRaw-0.22.3` |
| `src/` 目录 | 1.9 MB，**53,738 行 C++** | `find src -name '*.cpp' \| xargs wc -l` |
| 最大的几个文件 | `metadata/identify.cpp` 3,403 行、`decoders/crx.cpp` 2,785、`metadata/sony.cpp` 2,448、`metadata/tiff.cpp` 2,434、`x3f/x3f_utils_patched.cpp` 2,206、`tables/colordata.cpp` 1,931、`decoders/decoders_dcraw.cpp` 1,583 | 同上 |
| 不参与编译的目录 | `RawSpeed/`、`RawSpeed3/`、`GoPro/`、`samples/`、`bin/`、`doc/`、`buildfiles/`、`m4/`、`object/` | 靠宏 `USE_RAWSPEED`/`USE_DNGSDK`/`USE_X3FTOOLS` 开关 |

### 1.4 「只保留必要解码器」的实际答案：裁不动

LibRaw 是单体库：`open_buffer → unpack() → dcraw_process()` 这条链几乎调到 `src/` 下每个文件
（`identify.cpp` 认机型、`tables/cameralist.cpp` 机型表、`tables/colordata.cpp` 色彩表、
`decoders/*` 各厂解压、`demosaic/*` 去马赛克）。能安全剔除的只有两块：

| 可剔除 | 行数 | 宏 | 代价 |
|---|---|---|---|
| `src/x3f/`（Sigma Foveon） | 2,947 | 不定义 `USE_X3FTOOLS`（`src/x3f/x3f_utils_patched.cpp:1` 全文在 `#ifdef` 内；`metadata/identify.cpp:690` 注释「Does nothing if USE_X3FTOOLS is not defined」） | 不支持 Sigma Foveon（引擎的 headroom 通路本来就拒 `is_foveon`，`raw_decoder.cpp:349`） |
| `src/integration/`（DNG SDK / RawSpeed glue） | 867 | `USE_DNGSDK`/`USE_RAWSPEED` 均未定义 | 无（本来就不参与） |

`*_ph.cpp`（`src/postprocessing/postprocessing_ph.cpp`、`src/preprocessing/preprocessing_ph.cpp`、
`src/write/write_ph.cpp`）是「无后处理构建」的替换占位，**必须按 `LibRaw.cmake:19-21` 的做法
用 `list(FILTER ... EXCLUDE REGEX "/[^_]*_ph\.cpp$")` 排除**，否则和真实现重复符号。

### 1.5 `.so` 增量：**1.5–3.0 MB（arm64 / `-O2` / stripped）——需实测**

推导：53,738 行 C++，其中静态表约 3,300 行（`tables/colordata.cpp` + `cameralist.cpp`，纯数据 ≈ 40–80 KB），
代码按 20–35 B/行臂 64 估 ≈ 1.0–1.9 MB，加符号表/异常表/字符串（每台机型一个名字串）。
交叉参考：`doc/05-开发文档/26-M8-RAW与分块导出计划.md:63` 自己估的是「包体 +3–5 MB」，偏保守。
现有基线：`liblatent.so` stripped = **1,324,536 B**（`app/entry/build/default/intermediates/stripped_native_libs/default/arm64-v8a/`）。
实测命令（施工时填回本表）：

```bash
# 构建后
"$OHOS_NDK/llvm/bin/llvm-size" -A app/entry/build/default/intermediates/cmake/default/obj/arm64-v8a/libraw.so | tail -5
"$OHOS_NDK/llvm/bin/llvm-readelf" -d app/.../libraw.so | grep NEEDED
unzip -l qa_tmp/LATENT-v*.hap | grep '\.so'
```

---

## §2 构建方案

### 2.1 三个方案，推荐「同工程内编 SHARED」

| 方案 | 做法 | 判决 |
|---|---|---|
| **A（推荐）同工程编 `libraw.so`** | 在 `app/entry/src/main/cpp/CMakeLists.txt` 里 `file(GLOB_RECURSE)` 上游 `src/*.cpp` → `add_library(raw SHARED …)` → `target_link_libraries(latent PRIVATE raw)` | ✅ 同一工具链、同一 `CMAKE_CXX_FLAGS`、hvigor 自动把 `libraw.so` 打进 `libs/arm64-v8a/`；天然满足 LGPL「独立 .so、可替换」；x86_64 与 arm64 都免费支持 |
| B 预编译静态库 `.a` 链进 `liblatent.so` | 像引擎那样 `spk_libraw STATIC` | ❌ **禁止**。违反 `doc/05-31:30`「必须动态链接」；LGPL-2.1 §6 要求静态链接时提供可重链接对象（.o），我们不会想维护那套；而且引擎已有的 `LibRaw.cmake:31` 就是静态，别把它接进 ohos |
| C 预编译 `.so` + `IMPORTED` | 仓库里存 arm64/x86_64 两份二进制 | ⚠️ 备选。要求把 ~2 MB 二进制入库、CI 不可复现、升级要手工重编两次。只有在「拿不到源码树」时才用 |

A 方案为什么可行（而不是「add_subdirectory」）：**LibRaw 官方没有 CMake**（§1.1 最后一行）。
我们自己列的源文件 + 宏，正是 `engine-ohos/upstream/engine/cmake/LibRaw.cmake:17-35` 已验证过的写法。

### 2.2 具体挂接点与片段

挂接位置：`app/entry/src/main/cpp/CMakeLists.txt:44-48`（`add_library(latent SHARED …)` 之后、
`:56-65` 的 `target_link_libraries(latent PUBLIC …)` 之前）。追加：

```cmake
# ---- FR-20b：LibRaw（LGPL-2.1，必须是独立 .so，见 doc/05-31:30） --------
# 源码树由环保变量给（和引擎侧 SPEKTRALAB_LIBRAW_SOURCE 同名，避免两套约定）
set(SPEKTRALAB_LIBRAW_SOURCE "$ENV{SPEKTRALAB_LIBRAW_SOURCE}" CACHE PATH "LibRaw 源码根（含 libraw/libraw.h）")
option(LATENT_WITH_RAW "构建 LibRaw 解码（FR-20b）" ON)
if(LATENT_WITH_RAW)
    if(NOT EXISTS "${SPEKTRALAB_LIBRAW_SOURCE}/libraw/libraw.h")
        message(FATAL_ERROR "LATENT_WITH_RAW=ON 但缺 LibRaw 源码："
            "bash engine-ohos/upstream/engine/setup-libraw.sh 后 export SPEKTRALAB_LIBRAW_SOURCE=<dir>")
    endif()
    file(GLOB_RECURSE LIBRAW_SOURCES CONFIGURE_DEPENDS "${SPEKTRALAB_LIBRAW_SOURCE}/src/*.cpp")
    list(FILTER LIBRAW_SOURCES EXCLUDE REGEX "/[^/]*_ph\.cpp$")   # 占位文件，见 LibRaw.cmake:19-21
    list(FILTER LIBRAW_SOURCES EXCLUDE REGEX "/src/x3f/")           # Foveon，省 2947 行
    list(FILTER LIBRAW_SOURCES EXCLUDE REGEX "/src/integration/")   # DNG SDK / RawSpeed glue
    add_library(raw SHARED ${LIBRAW_SOURCES})
    set_target_properties(raw PROPERTIES
        OUTPUT_NAME raw
        CXX_STANDARD 11 CXX_STANDARD_REQUIRED ON        # 上游按 C++11 验证；本工程是 20，别拿 20 去编它
        POSITION_INDEPENDENT_CODE ON)
    target_include_directories(raw PUBLIC "${SPEKTRALAB_LIBRAW_SOURCE}")
    # NODEPS = NO_JPEG + NO_LCMS，NDK 里两者都没有头文件（本机实测），不定义就编不过
    target_compile_definitions(raw PRIVATE NODEPS USE_ZLIB LIBRAW_NODLL)
    target_compile_options(raw PRIVATE -w -fvisibility=hidden -fexceptions)
    target_link_libraries(raw PRIVATE libz.so m)
    target_link_libraries(latent PRIVATE raw)
    # LGPL 义务：随包附许可全文，格式照 LibRaw.cmake:36-39
    foreach(notice LICENSE.LGPL COPYRIGHT)
        configure_file("${SPEKTRALAB_LIBRAW_SOURCE}/${notice}"
                       "${CMAKE_CURRENT_BINARY_DIR}/third-party/LibRaw/${notice}" COPYONLY)
    endforeach()
endif()
```

`SPEKTRALAB_LIBRAW_SOURCE` 怎么传进 hvigor：`app/entry/build-profile.json5:6` 的
`externalNativeOptions.arguments` 现在只有 `-DSPEKTRALAB_BUILD_EXTERNAL=ON`，可以并列加
`-DSPEKTRALAB_LIBRAW_SOURCE=<绝对路径>`；但更稳的是**只用环境变量**（`$ENV{}` 在 cmake 配置期展开，
hvigor 继承 `build-hap.sh` 的环境）。注意 `env.sh` 里没有这个变量，需要 `export`，或用
`setup-libraw.sh` 最后一行吐出的目录。

### 2.3 编译选项逐条结论

| 选项 | 判决 | 证据 |
|---|---|---|
| `NODEPS`（= `NO_JPEG` + `NO_LCMS`） | **必须** | `LibRaw-0.22.3:internal/defines.h:65-78`：`#ifndef NO_JPEG #include <jpeglib.h>` / `#ifndef NO_LCMS … #include <lcms2.h>`；本机 NDK `sysroot/usr/include` 下 `jpeglib.h`、`lcms2.h` **均不存在**（`zlib.h` 存在） |
| `USE_ZLIB` | **建议开** | Deflate 压缩 DNG 需要（`configure.ac:66-83`）；NDK 有 `zlib.h` + `libz.so`，且 `CMakeLists.txt:63` 已经在链 `libz.so` |
| `LIBRAW_NOTHREADS` | **第一版不加**（保持并行 unpack），需实测 | 宏名就是 `LIBRAW_NOTHREADS`（`src/decoders/decoders_dcraw.cpp:24`）；NDK 有 `pthread.h` → 能并行。⚠️ 引擎侧**加了**这个宏（`LibRaw.cmake:34`），两端不一致只影响速度不影响像素值（AHD 按行独立） |
| `LIBRAW_USE_OPENMP` | **绝对不能定义** | 这是**宏**不是 CMake 选项（`src/decoders/crx.cpp:209`、`fuji_compressed.cpp:235`、`pana8.cpp:81`）；NDK sysroot 无 libomp（实测 `ls lib/aarch64-linux-ohos \| grep -i omp` 为空）。问题清单里的 `-DUSE_OPENMP=OFF` / `-DLIBRAW_USE_OPENMP=OFF` **不存在**，写上去 cmake 只会静默忽略 |
| `LIBRAW_NODLL` | 无害，建议带 | Windows 下控制 `__declspec(dllimport)`；OHOS 下空转（沿用 `LibRaw.cmake:34`） |
| `USE_JPEG` | 不开 | 见 §5 风险 4（lossy DNG 不支持） |
| `-fexceptions` | **必须显式写上** | LibRaw 抛的是枚举 `LibRaw_exceptions`（`libraw/libraw_const.h:757-769`），若全局 `-fno-exceptions` 会从 `throw` 处直接 abort |
| `-fvisibility=hidden` + `-w` | 建议 | 避免 `libraw_*` C API 污染动态符号表（与 `liblatent.so` 里的引擎符号隔离）；上游源码不归我们管警告（同 `LibRaw.cmake:42-44`） |

---

## §3 接口设计

### 3.1 `raw_source.{h,cpp}`（新增，放 `app/entry/src/main/cpp/`）

```cpp
// raw_source.h —— FR-20b：RAW → 线性 RGB float，语义与 tiff16_reader 对齐。
#ifndef LATENT_RAW_SOURCE_H_
#define LATENT_RAW_SOURCE_H_

#include <cstdint>
#include <string>
#include <vector>

#include "linear_input.h"   // 复用 latent_linear::Fidelity

namespace latent_raw {

// 与 latent_tiff16::Status 同形，UI 也是直接显示 reason。
struct Status { bool ok; std::string reason; };

struct ProbeInfo {
    uint32_t raw_width = 0, raw_height = 0;   // 传感器全尺寸（含 mask 边）
    uint32_t width = 0, height = 0;           // DefaultCropSize 之后的可见尺寸
    uint16_t bits = 0;                        // 有效位深 = ceil(log2(white_level+1))，非容器位深
    int      cfa = -1;                        // 0=RGGB 1=BGGR 2=GRBG 3=GBRG, -1=非 Bayer
    uint32_t white_level = 0, black_level = 0;
    float    cam_mul[4] = {0,0,0,0};
    std::string make, model, decoder, libraw_version;
    bool lossy_dng = false;                   // DNG compression==34892，需 libjpeg
};

struct Options {
    uint64_t max_pixels = 24'000'000;         // 与 OPEN_PIXELS_HIGH 一致
    bool     allow_half_size = true;          // 超预算时用 LibRaw 的 half_size=1
    bool     apply_orientation = true;
};

struct Image {
    uint32_t width = 0, height = 0;
    std::vector<float> rgb;                   // 紧排 RGB，0..1，线性，顶行在前
    uint16_t source_bits = 0;
    latent_linear::Fidelity fidelity;
    uint32_t scale = 1;                       // 1=全尺寸 2=half_size（报给 UI 的 scaled）
    double open_ms = 0, unpack_ms = 0, process_ms = 0, convert_ms = 0;
};

// 只 open_file 读头，不 unpack：必须 <50 ms（首帧反馈用）。
Status probe(const std::string& path, ProbeInfo& out);
// open → unpack → dcraw_process → 16bit → float，失败时 out 不变。
Status decode(const std::string& path, const Options& opts, Image& out);

}  // namespace latent_raw
#endif
```

**关键实现点（每条都来自已经踩过的坑，别自己重新发现一遍）**

| 点 | 做法 | 依据 |
|---|---|---|
| 参数集 | 逐字照抄 `configure_compatible()`，只改 `output_color`（见 §4） | `engine-ohos/upstream/engine/src/io/raw_decoder.cpp:46-80` |
| 打开方式 | `open_file()`，**不要** `open_buffer()` | `raw_decoder.cpp:244`；`open_buffer` 要把 25–50 MB 文件整个拷进库内，白占内存（`libraw/libraw.h:104` vs `:209`） |
| 坏文件判定 | `unpack()`/`dcraw_process()` 之后必须 `raw.error_count() != 0` → 失败 | `raw_decoder.cpp:253`、`:264`；不查就会把截断文件解成垃圾图当成功 |
| 压缩支持探测 | 用 `unpack_function_name()`（`raw_decoder.cpp:33-45` 拿它挡 Nikon HE/HE*） | `libraw/libraw.h:220` 区域 |
| 异常 | **必须 `catch (...)`**：LibRaw 抛的是枚举（`libraw_const.h:757-769`），`catch (std::exception)` 抓不到，会一路穿透到 NAPI → 进程 abort | 上游同款 `raw_decoder.cpp:321-326` |
| 方向 | 第一版用 `dcraw_make_mem_image()`（自带 orientation + 恒等 gamma），语义完整；若要省内存再改 `user_flip=0` + 直接读 `imgdata.image` | `raw_decoder.cpp:290-296`；后者见 `:190-196` 注释（引擎 headroom 通路就是这么省掉一份拷贝的） |
| 位深上报 | `bits = ceil(log2(white_level+1))`（不是 16）。`sample-raw.dng` 的 `WhiteLevel=4095` → **12**，这才是诚实值 | 见 §7 的 IFD 实测 |

### 3.2 内存账（先看这个再决定 `half_size`）

`imgdata.image` 是 `ushort (*image)[4]`（`libraw/libraw_types.h:1114`）→ **8 B/像素**；
`dcraw_make_mem_image` 再出一份 16bit RGB = 6 B/像素；我们的 float = 12 B/像素。

| 尺寸 | raw 缓冲(2B) | `image[4]`(8B) | 16bit 输出(6B) | float RGB(12B) | 峰值合计 |
|---|---|---|---|---|---|
| 12 MP | 24 MB | 96 MB | 72 MB | 144 MB | **≈ 340 MB** |
| 24 MP | 48 MB | 192 MB | 144 MB | 288 MB | **≈ 670 MB** |
| 45 MP | 90 MB | 358 MB | 268 MB | 537 MB | **≈ 1.25 GB**（+ mem_image 另一份 268 MB ≈ 1.5 GB） |

结论：**45 MP 不能按全尺寸解**。策略：`raw_pixels > 2 × max_pixels` → `params.half_size = 1`
（LibRaw 的 2×2 binning 去马赛克，边长减半、像素 1/4）。45 MP + 24 MP 预算 → half_size 后
22.5 MP ≤ 24 MP ✓，峰值降到 ≈ 700 MB（raw 缓冲 90 MB 不变）。
`max_pixels` 直接取 `openPixelBudget()`（`app/entry/src/main/ets/services/imageService.ets:93`，
默认 `OPEN_PIXELS_HIGH = 24_000_000`，`:64`）。

### 3.3 与 `linear_input.h` 的关系：加一个重载，不要复制

`latent_linear::to_linear_rgb(const latent_tiff16::Image&)` 的入参绑死了 TIFF 类型
（`app/entry/src/main/cpp/linear_input.h`）。建议**加一个重载**而不是在 `raw_source.cpp` 里再写一遍 `/65535.0f`：

```cpp
// linear_input.h 追加：16bit RGB（紧排、无 alpha）→ 0..1 float
inline std::vector<float> to_linear_rgb(const std::uint16_t* rgb, std::size_t pixel_count);
```

理由：M6 的核心资产就是「唯一一处 16bit→0..1 的除法」和它的单测
（`doc/05-开发文档/76-M6-16bit全链路.md:6`：`(65535,257,32768)` 往返无损）。第二条除法的
出现就是第二处未来的 bug。`box_downscale(rgb,w,h,factor)` 与 `measure()` 直接复用，不用改。
`Fidelity` 也复用（RAW 的 16bit 是 LibRaw 量化来的，`distinct_levels` 会 >255，正好能证明不是 8bit）。

### 3.4 NAPI 表面最小增量

新增 2 个（**不要改 `prepare`**，理由见下）：

| 函数 | 签名 | 返回 JSON |
|---|---|---|
| `probeRaw` | `(path: string) => string` | `{ok, width, height, rawWidth, rawHeight, bitDepth, cfa, make, model, whiteLevel, blackLevel, libraw, reason?}` |
| `prepareRaw` | `(path: string, optsJson: string, logPath: string) => string` | `{ok, token, width, height, fileBits, bufferBits, dynamicRange, gamut, levels, scaled, previewPath, previewBytes, halfSize, trace{codes,floats}, reason?, stage?}` |

为什么不塞进现有 `prepare`（`app/entry/src/main/cpp/napi_init.cpp:641`）：
那一整套 `reason` 文案是 TIFF 的拒绝面（`tiff16_reader.h` 的 `namespace reason`，
`doc/05-76 §3` 逐字表），RAW 的拒绝理由完全不同（`lossy DNG 需要 libjpeg`、`Nikon HE 不支持`、
`Foveon 不支持`）。混在一起会让「拒绝文案唯一」这条约定失效。

复用、完全不用动的：`inspectPrepared`（`:833`）、`releasePrepared`（`:864`）、
`openSessionLinear`（`:753`）。`g_prepared` 是 `std::map<std::string, PreparedSlot>`（`:577`），
token 形状、`PreparedSlot`（`:568`）都不用改——RAW 解出来就是同一个 struct
（`std::vector<float> rgb` + w/h + `Fidelity`）。
`optsJson` 复用现有的扁平解析（`json_string_field`/`json_u64`）：`inputGamut`（RAW 固定 `"linear"`）、
`maxPixels`、`previewPath`，外加可选 `"halfSize":0|1`。
`is_ascii_path` 的限制不变：路径只能 0x20–0x7e（`napi_init.cpp` 里的守卫），沙箱路径本来就满足。

### 3.5 ArkTS 接入点

| 文件 | 改动 |
|---|---|
| `services/imageService.ets` | ①把 `prepareTiff`（`:292`）里「读预览文件成 ArrayBuffer」那段（`:303-318`）抽成 `readPreview(path,w,h)`；②新增 `prepareRaw(context, rawPath, logPath, maxPixels)`，与 `prepareTiff` 并列、结构同形（probe → native → 读预览 → `PreparedImage`）；③`probeRaw(path)` 薄包装 |
| `services/engineService.ets` | 加 `probeRawNative` / `prepareRawNative`，照 `:157-180` 的 `@Concurrent` + `taskpool.execute` 写法（RAW 解码 0.6–2 s，必须在 taskpool） |
| `model/types.ets` | 加 `interface RawPrepareReport`（照 `:254-271` 的 `TiffPrepareReport` 加 `cfa/make/model/halfSize`） |
| `pages/S1Home.ets` | `decodeOne`（`:632`）改成三分支：`isRawUri(uri) → stageIncoming + prepareRaw`；`isTiffUri → stageTiff + prepareTiff`；其余 → `prepareImage`。`readPhoto`（`:611`）保持给 Image Kit 分支用 |
| `model/rawGuard.ets` | **不用改**。`probeVerdict` 阈值（`MIN_SIDE=200`、`PREVIEW_LONG_EDGE=1200`）对 RAW 全分辨率自然通过 |

沙箱拷贝：`stageIncoming`（`imageService.ets:242`）已经能拷任意后缀（`extOf` 保留扩展名），
直接复用，**不要新写**。native `fopen` 只认沙箱路径，picker 给的 `file://` 授权会过期——
这条注释在 `:212-218` 已经写清楚了。

`S1Home.pickRawDocument` 的 `fileSuffixFilters`（`:572-574`）已经列全 `.DNG/.CR2/.NEF/.ARW/.ORF/.RAF`，
不用改。

---

## §4 色彩链路

### 4.1 LibRaw 的 `output_color` 全表（源码里的真表，不是猜的）

`LibRaw-0.22.3:src/postprocessing/postprocessing_utils_dcrdefs.cpp:29-32`：

```
static const char *name[] = {"sRGB", "Adobe RGB (1998)", "WideGamut D65", "ProPhoto D65",
                             "XYZ", "ACES", "DCI-P3 D65", "Rec. 2020"};
```

`output_color` = 索引+1：`0`=不转换（raw_color）、`1`=sRGB、`2`=AdobeRGB、`3`=WideGamut D65、
`4`=ProPhoto D65、`5`=XYZ、`6`=ACES、`7`=DCI-P3 D65、`8`=Rec.2020。
`<1 || >8` 直接走 `raw_color`（同文件 `:55`）。
**没有「相机原生」选项**——`0` 是「不做矩阵」，不是「输出相机空间」。

### 4.2 建议：`output_color = 1` + `gamm = (1,1)` → 线性 sRGB，`colourConvert` 全程 identity

```cpp
params.output_color = 1;                        // sRGB 基色
params.output_bps   = 16;
params.gamm[0] = params.gamm[1] = 1.0;          // gamma_curve(1,1) 是恒等曲线
params.no_auto_bright = 1;
params.use_camera_wb = 1;
params.use_camera_matrix = 1;
params.output_profile = params.camera_profile = nullptr;   // 不用 ICC
```

`gamma_curve(gamm[0], gamm[1])` 在 `postprocessing_utils_dcrdefs.cpp:50` 被调用；`gamm=(1,1)`
时曲线为恒等，所以输出值 = **线性 sRGB 基色、16bit**，与 `colourConvert.h` 的
`Gamut::Linear`（identity，`gamut_from_name("linear")`，`colourConvert.h:49`）完全对齐。

**分工（一句话）**：矩阵由 **LibRaw 做一次**（camera → sRGB，用 DNG 的 ColorMatrix/ForwardMatrix
或 dcraw 内建表），gamma/线性化由 `gamm=(1,1)` **关掉**，`colourConvert.h` **不做任何事**
（`to_srgb_matrix(Gamut::Linear)` 返回 `kIdentity`，`convert_in_place` 空转）。
所以 `prepareRaw` 传 `inputGamut: "linear"`。

### 4.3 另一条路（与桌面逐位可比，但和 app 内 JPEG 不一致）：`output_color = 4`（ProPhoto）

上游桌面端就是这么干的：`raw_decoder.cpp:50` `params.output_color = 4;`，
`raw_decoder.hpp:62-64` 注释写明「Linear LibRaw ProPhoto (output_color=4)」。
如果 app 要**与桌面 RAW 出图可比**，就得也吐 ProPhoto，代价是：

1. 引擎输入口喂的是 ProPhoto 却被 app 当成「线性 sRGB」——`colourConvert.h` 里**没有 ProPhoto 矩阵**
   （全文 grep 无 ProPhoto），要么新加 `kProPhotoToSrgb`（多一次 3×3 乘 + 一段新单测），
   要么干脆不转换、直接把 ProPhoto 当引擎输入（等于接受「同一个引擎，输入基色视来源而变」，桌面现在就是这样）。
2. 同一张照片的 RAW 与 JPEG 在 app 里会**显色不同**（ProPhoto 更饱和）。用户切换输入格式看到颜色跳，最容易被当成 bug。

**建议**：app 选 **`output_color=1`（线性 sRGB）**，把「与桌面 RAW 逐位可比」列为已知不做的事——
`doc/05-开发文档/26-M8-RAW与分块导出计划.md:75-77` 已经拍过板：「两条 RAW 路径出图不同，
不能互相回归」。这条建议需要用户 5 分钟确认（写进 §8）。

### 4.4 要不要 LCMS：不要

`NO_LCMS` 是**编译必需**（NDK 无 `lcms2.h`，§2.3）。功能上 LCMS 只用于
`output_profile`/`camera_profile`（`postprocessing/dcraw_process.cpp:243`、`write/apply_profile.cpp:21`
都在 `#ifndef NO_LCMS` 里），而 `configure_compatible()` 把两个 profile 都显式置 `nullptr`
（`raw_decoder.cpp:76-77`）。RAW 的相机矩阵走 DNG 元数据，不走 ICC。

### 4.5 不做自动提亮，但要在 UI 侧补偿

`no_auto_bright=1` + `bright=1.0` + `adjust_maximum_thr=0`：刻意不做自适应提亮，否则
同一张 RAW 每次解码亮度可能不同，破坏「同一配方可复现」。代价是欠曝 RAW 的预览偏暗。
补偿放在 UI 层（固定 EV 基线），**不要**用 LibRaw 的 `auto_bright_thr`。
高光：`highlight=0`（clip）。真要 headroom 得上游 `decode_raw_headroom`（LibRaw 的 float 通路，
`raw_decoder.cpp:330+`），那是另一个 2 人日的活，本方案不做（§8）。

---

## §5 风险清单

| # | 风险 | 触发条件 | 缓解 |
|---|---|---|---|
| 1 | **内存爆** | 45 MP 全尺寸解码（§3.2 算术：≈1.5 GB 峰值），叠加引擎 24 MP 的 2.0 GB 峰值 | `half_size=1` when `raw_pixels > 2×maxPixels`；`maxPixels` 取 `OPEN_PIXELS_HIGH=24_000_000`（`imageService.ets:64`）；45 MP 单帧本来就被 M8 §2.1 判定不做（真机 `VK_ERROR_DEVICE_LOST` 证据在 `doc/05-26 §2.1`）；`onMemoryLevel` 时 `releasePrepared` |
| 2 | **C++ 异常穿透** | LibRaw 抛枚举（`libraw_const.h:757-769`），`catch (std::exception)` 抓不到 → 跨 NAPI 边界 → 进程 abort | `catch (...)` 必须写（照 `raw_decoder.cpp:321-326`）；CMAKE 显式 `-fexceptions` |
| 3 | **OpenMP / 鸿蒙 NDK** | 有人照「常识」加 `-fopenmp` 或定义 `LIBRAW_USE_OPENMP` → 链接失败（无 libomp） | 什么都不定义（默认关）；在 CMake 注释里写死「不要加 -fopenmp」（§2.3） |
| 4 | **jpeglib/lcms2 缺失的副作用** | `-DNODEPS` 后 **Adobe lossy DNG（compression=34892）解不了**（iPhone ProRAW 的 DNG 常见） | `probe()` 里就判 `compression==34892` → 直接给文案「这张 DNG 是有损压缩，需要 libjpeg 支持」；不要等 `unpack` 抛 `LIBRAW_EXCEPTION_DECODE_JPEG(3)` 才报「文件损坏」。后续要做就单独引 libjpeg-turbo（+0.5 MB / 1 人日） |
| 5 | **GPL 传染性审查** | 任何人把 LibRaw 静态链进 `liblatent.so`（比如照抄引擎的 `spk_libraw STATIC`，`LibRaw.cmake:31`），或改了 LibRaw 源码 | **明确结论：动态链接 LGPL-2.1 不影响本项目 GPL-3.0-or-later 的许可**（`doc/05-31:12` 项目许可是 GPL-3.0-or-later）。但这条**只成立于「独立作品」边界**：①必须独立 `.so`（不静态链）；②不修改 LibRaw 源码（改了就是 LGPL 衍生作品，要公开修改）；③`.so` 单独在 `libs/<abi>/`，用户可替换；④`关于` 页登记 + 随包附 `LICENSE.LGPL` / `COPYRIGHT`。⚠️ 法务细节：FSF 立场是 **LGPL-2.1 与 GPLv3 不能组成「结合作品」**，所以「动态链接=独立作品」这条边界是全部法律基础，不能松。更保险的备选：LibRaw 还有 **CDDL-1.0** 分支（文件级 copyleft，不触及我们的代码），二选一需法务定（`doc/01` R12 本来就是待复核项） |
| 6 | **包体** | +1.5–3 MB（§1.5），HAP 现 24–26 MB（`qa_tmp/v306-mine.hap`） | 可接受；`-fvisibility=hidden` + hvigor 的 stripped_native_libs 步骤（现有产物已 stripped）；若紧张可关 `x3f/`（§2.2 已关） |
| 7 | **ABI** | `abiFilters` 只有 `arm64-v8a`（`app/entry/build-profile.json5:8`）；x86_64 只在 `build-hap.sh --abi x86_64` 时临时改写 | glob 方案天然支持两套；但 `SPEKTRALAB_LIBRAW_SOURCE` 必须在两种调用下都能拿到（用 `$ENV{}`，别写死在 arguments 里） |
| 8 | **HAL 权限 / URI** | native `open()` 不认 `content://`；picker 的 `file://` 授权会过期 | `stageIncoming`（`imageService.ets:242`）先拷进 `cacheDir`（零权限、沙箱内），再传沙箱路径。**不要**申请 `READ_IMAGEVIDEO` |
| 9 | **`std::filesystem`** | 若走「直接编译上游 `raw_decoder.cpp`」路线会用到（`raw_decoder.cpp:210` 的 `std::filesystem::path`） | 自写 `raw_source.cpp` 用 `std::string` 路径即可完全避开（推荐路线不受影响）；复用路线需实测 ohos libc++ |
| 10 | **首帧太慢** | 12 MP JPEG 的 `open_ms = 197 ms`（`doc/05-26 §1.2`），RAW 解码+去马赛克 3–8× → 0.6–1.6 s，45 MP 更久 | `probe()` 只 `open_file`（<50 ms）先出尺寸/机型；解码走 taskpool + **带进度的遮罩**（>200 ms 必须有可见反馈），不能沿用现在那个转圈 |
| 11 | **`sample-raw.dng` 的 crop tag 异常** | 该文件 `DefaultCropOrigin=(10,5)`、`DefaultCropSize=(3456,2304)`、raw 3516×2328（IFD 实测，见 §7）。若 LibRaw 对 tiled/JPEG 路径的处理与预期不同，`sizes.width/height` 可能不是 3456×2304 | 第一件事就是跑 `probe()` 核对这四个数；对不上先看 `imgdata.sizes.raw_width/raw_height` 与 `tiff_ifd` 的解析，别急着怀疑去马赛克 |

---

## §6 步骤与人日（0.5 人日为粒度）

| 步 | 人日 | 做什么（一句话） | 验收证据 |
|---|---|---|---|
| S1 | 0.5 | `bash engine-ohos/upstream/engine/setup-libraw.sh` 取 0.22.2 源码树，宿主机先编最小 `raw-identify` 验证 `-DNODEPS -DUSE_ZLIB` 能过 | 编译日志 0 error；`raw-identify` 对一个 DNG 打出 `LibRaw 0.22.2` |
| S2 | 0.5 | 按 §2.2 加 CMake 块，`build-hap.sh --abi all` 出包 | `unzip -l` HAP 里同时有 `libs/arm64-v8a/libraw.so` 与 `libs/x86_64/libraw.so`；`llvm-readelf -d` 的 NEEDED 只有 `libc++_shared/libz/libc/libm/libdl` |
| S3 | 0.5 | 写 `raw_source.h` + `probe()`（只 `open_file`），宿主单测对 `sample-raw.dng` 逐字断言 | `engine-ohos/tests/raw_source/run.sh` 输出 `raw 3516x2328 visible 3456x2304 bits 12 cfa RGGB white 4095 PASS` |
| S4 | 0.5 | `decode()`：`unpack → dcraw_process → mem_image → float`，含 `half_size` 决策；`linear_input.h` 加重载 | 同单测：均值/分位数达标、`distinct_levels > 255`；`CanonRaw.cr2` 返回 false 且 reason 含 `unpack`/`corrupt` |
| S5 | 0.5 | NAPI `probeRaw`/`prepareRaw` + `index.d.ts` + 预览落盘（复用 `write_preview_rgba8`） | 模拟器 `probeRaw('/data/.../sample-raw.dng')` 返回 JSON；`previewBytes == width*height*4` |
| S6 | 0.5 | ArkTS 接入（`imageService.prepareRaw` + `engineService` taskpool + `S1Home.decodeOne` 三分支 + 进度遮罩） | 真机导入 `sample-raw.dng`：首页显示 `3456×2304`、编辑器可渲染、`sourceBits=12` |
| S7 | 0.5 | 验收 + 文档（`doc/05-31:30` 改「已启用」、`:80` 勾掉、`关于` 页加 LGPL、`doc/05/76` 补「RAW 入口」）+ 出 HAP | HAP + 3 张截图（导入遮罩/编辑器/关于页）+ `memoryReport` 峰值日志 |
| — | **3.5** | 合计（+0.5 缓冲 = 4.0） | |

对比 `doc/05-26 §0` 的原估「LibRaw 路径 3–5 天 + 3 天集成」：本方案压到 3.5 天，省的是
「从零写解码策略 + 从零写宿主测试」——这两样上游已有（§0）。

---

## §7 验收标准

### 7.1 样张（仓库里现有的三个，IFD 全部实测过）

| 样张 | 路径 | 用途 | 实测事实 |
|---|---|---|---|
| **主样本** | `engine-ohos/tests/fixtures/sample-raw.dng`（6,372,698 B） | 正向验收 | Canon **EOS 350D** 的 DNG（`Make=Canon`、`Model=Canon EOS 350D DIGITAL`）；IFD0 = 256×171 8bit RGB 预览；**SubIFD0** = W 3516 / H 2328、bits 16、compression **7（lossless JPEG）**、photometric **32803（CFA）**、spp 1、`CFARepeatPatternDim=(2,2)`、`CFAPattern=0,1,1,2`（**RGGB**）、`WhiteLevel=4095`、`BlackLevelRepeatDim=(1,1)`、tiled 256×240 × 140 块；`DefaultCropOrigin=(10,5)`、`DefaultCropSize=(3456,2304)`；SubIFD1 = 1024×683 预览 |
| 坏文件 1 | `engine-ohos/tests/fixtures/CanonRaw.cr2`（277,402 B） | **只验错误路径** | 头里声明 8688×5792，但 strip 偏移 70,556 + 5,681,811 B 远超文件长度 → 截断。必须 `ok:false` + 明确 reason，不能崩 |
| 坏文件 2 | `engine-ohos/tests/fixtures/FujiFilm.raf`（38,452 B） | **只验错误路径** | 38 KB，截断；Image Kit 对它返回 8×8（`doc/05-26 §1.1` 表），LibRaw 应报 unpack 失败 |
| 缺 | 真机全分辨率 RAW（CR3 / NEF / ARW / RAF，≥20 MP 各 1 张） | 覆盖各厂解压器 | **需用户提供**。`doc/05-26 §1.1` 提到的 `RW图片.ARW`（25.3 MB，Sony）**不在仓库里**；建议放 `qa_tmp/raw-samples/`（`qa_tmp` 已被 .gitignore） |

### 7.2 期望的 `probe` 输出（主样本，逐字断言）

```json
{"ok":true,"rawWidth":3516,"rawHeight":2328,"width":3456,"height":2304,
 "bitDepth":12,"cfa":0,"make":"Canon","model":"Canon EOS 350D DIGITAL",
 "whiteLevel":4095,"libraw":"0.22.2"}
```

`cfa:0` = RGGB（`CFAPattern` 行主序 0,1,1,2）。`bitDepth` 是 **12** 不是 16——`WhiteLevel=4095`
才是诚实值，容器是 16bit。`make/model` 用 LibRaw 的 `imgdata.idata.make/model`，去 `\0` 尾
（取法见 `raw_decoder.cpp:95-100`）。

### 7.3 可量化指标

| # | 指标 | 阈值 | 怎么测 |
|---|---|---|---|
| 1 | 分辨率（核心卖点） | 像素 `3456×2304 / (1024×683)` = **11.4×** ≥ 10×；长边 **3.375×** ≥ 3× | `prepareRaw` 的 w×h vs `doc/05-26 §1.1` 表里 Image Kit 的 1024×683 |
| 2 | 位深 | `bufferBits == 16`（`representable_bits` 往返，同 M6 口径） | `inspectPrepared` 的 `trace.floats` |
| 3 | 真解了 RAW 而非内嵌预览 | `cfa == 0` 且 `rawWidth == 3516`（内嵌预览是 256×171 / 1024×683，无 CFA 元数据） | `probeRaw` |
| 4 | 不是全黑/全白 | 预览 8bit 的 `mean ∈ (5, 230)`，且 `p99/p50 ≥ 4` | 读预览 RGBA |
| 5 | 去马赛克真跑了 | R/G/B 三通道均值互不相等，且 `\|R−G\|/G < 0.35`（灰卡不该大偏色；偏色过大说明 cam_mul 没生效） | 同上 |
| 6 | 可复现 | 同一文件连解两次，`inspectPrepared` 的 `codes` 完全相同 | 单测断言 |
| 7 | 时间 | 12 MP ≤ 2.0 s；45 MP（half_size）≤ 6 s（真机 API 24）；`probe` ≤ 50 ms | native 的 `open_ms/unpack_ms/process_ms` |
| 8 | 内存 | 24 MP 会话进程峰值 < 1.8 GB（M8 §2.4 口径） | `memoryReport` |
| 9 | 坏文件 | cr2/raf 两样本 `ok:false`，UI 文案不含「文件损坏」歧义，进程不崩 | 手动导入两次 |
| 10 | 许可落地 | HAP 里能找到 `LICENSE.LGPL`；`关于` 页有 LibRaw 0.22.2 / LGPL-2.1 条目 | `unzip -l` + 截图 |

---

## §8 待用户 / 待实测

**待用户拍板（3 条）**

1. **颜色空间二选一**（§4.2 vs §4.3）：RAW 在 app 内走**线性 sRGB**（与现有 TIFF/JPEG 输入一致，
   但与桌面 RAW 出图不可比），还是走**线性 ProPhoto**（与桌面 RAW 逐位可比，但同一张照片的
   RAW 与 JPEG 在 app 里显色会跳）？建议前者。
2. **lossy DNG 不支持可以吗**（§5 风险 4）：iPhone ProRAW 导出的 DNG 常是 compression=34892，
   `-DNODEPS` 后解不了。要么明确不支持（0 额外成本），要么引 libjpeg-turbo（+0.5 MB / 1 人日）。
3. **真机样张**：CR3 / NEF / ARW / RAF 各一张全分辨率（≥20 MP）。现有三个 fixture 里
   只有 `sample-raw.dng` 完整，另两个是截断的坏文件。

**待实测（施工时逐条填回本文）**

| # | 待测 | 命令/方法 |
|---|---|---|
| 1 | `libraw.so` 实际增量与 `NEEDED` | `llvm-size -A libraw.so`、`llvm-readelf -d`（§1.5 给了命令） |
| 2 | `LIBRAW_NOTHREADS` 开/关的 unpack 时间与峰值 | 12 MP / 45 MP 各跑两遍，比 `unpack_ms` |
| 3 | 45 MP（half_size）在真机会不会 OOM | `memoryReport` + `onMemoryLevel` 日志 |
| 4 | `std::filesystem` 在 ohos libc++（API 24）可用性 | 只在「直接编译上游 `raw_decoder.cpp`」路线需要；自写 `raw_source.cpp` 可避开 |
| 5 | lossy DNG（comp 34892）的确切失败码 | 用一张 iPhone DNG 跑 `probe`，记 `LIBRAW_EXCEPTION_*` 编号（`libraw_const.h:757-769`） |
| 6 | x86_64 模拟器上 LibRaw 是否编得过 | `build-hap.sh --abi x86_64` |
| 7 | `sample-raw.dng` 的 `sizes.width/height` 到底是不是 3456×2304 | `probe()` 第一件事核这四个数（§5 风险 11） |

---

## 摘要（15 行）

1. 结论：做，但**别从零写**——`engine-ohos/upstream/engine/src/io/raw_decoder.cpp:46-80` 的 `configure_compatible()` 就是本项目对 RAW 的策略，抄它。
2. 版本用 **0.22.2**（`setup-libraw.sh:30-32` 三重校验已 pin；上游最新 0.22.3，2026-10-26）。
3. 许可双选 **LGPL-2.1 / CDDL-1.0**（`COPYRIGHT:5-11`），选 LGPL-2.1，与 `doc/05-31:30` 一致。
4. 源码 612 KB（tar.gz）/ 3.4 MB（解包）/ `src` 53,738 行 C++；`x3f/`（2,947 行）与 `integration/` 可剔。
5. LibRaw **官方没有 CMake**（`README.cmake:1-5`），所以没有 add_subdirectory——只能 glob 源文件。
6. `-DNODEPS` **是编译必需**：NDK 里没有 `jpeglib.h`/`lcms2.h`（本机实测），有 `zlib.h`/`libz.so`。
7. OpenMP 只有宏 `LIBRAW_USE_OPENMP`，NDK 无 libomp → **一个都别加**；`-DUSE_OPENMP=OFF` 不存在。
8. 构建走「同工程 `add_library(raw SHARED …)` + `target_link_libraries(latent PRIVATE raw)`」，产物自动进 HAP。
9. 新增 `raw_source.{h,cpp}`（probe/decode 两函数）+ NAPI `probeRaw`/`prepareRaw`，不动现有 5 个入口。
10. `linear_input.h` 加一个 `to_linear_rgb(const uint16_t*, size_t)` 重载，**不要**出现第二处 `/65535.0f`。
11. 色彩：`output_color=1` + `gamm=(1,1)` → 线性 sRGB，`colourConvert` 走 identity；矩阵由 LibRaw 做一次。
12. 内存：45 MP 全尺寸峰值 ≈1.5 GB → `raw_pixels > 2×maxPixels` 时 `half_size=1`；`maxPixels=24MP`。
13. 风险头条：LibRaw 抛**枚举**，必须 `catch (...)`；LGPL 合法性全押在「独立 .so、不改源码、可替换」。
14. 3.5 人日 / 7 步；主验收样本 `engine-ohos/tests/fixtures/sample-raw.dng`（Canon 350D，raw 3516×2328 → 3456×2304，12bit，RGGB）。
15. 量化：3456×2304 vs Image Kit 的 1024×683 = 长边 3.375×、像素 11.4×，「≥3×」可证；待用户拍板 2 件事（sRGB vs ProPhoto、lossy DNG 是否支持）。
