# LibRaw 接入实施报告（FR-20b · 步骤 1–4）

> 时间：2026-11-06 · 执行范围：`qa_tmp/report-libraw-plan.md` §6 的**步骤 1–4**（LibRaw 入库 / CMake 挂接 /
> `raw_source.{h,cpp}` / NAPI + ArkTS 接线），步骤 5–8 明确未做（见 §7）。
> 环境：真机离线（无 hdc 连接），交付物 = 编译通过 + 宿主单测 + 静态证据。
> 改动文件：`app/entry/src/main/cpp/**`（含 `third_party/libraw/`、`types/liblatent/index.d.ts`）、
> `app/entry/src/main/ets/services/{imageService,engineService}.ets`、`model/{types,rawGuard}.ets`、
> 新建 `doc/05-开发文档/87-FR20b-LibRaw接入.md`。
> **未改**：引擎（`engine-ohos/`）、`S1Home/S2Editor/S7Market/S6Settings/EditorGuidePage/SampleMatrixPage`、
> `module.json5`、`app.json5`、`EntryAbility`、版本号（仍是 v0.33.0）。

---

## 1 入库与许可

### 1.1 入了什么

`app/entry/src/main/cpp/third_party/libraw/`（101 个文件 / 2.1 MB）：

| 内容 | 说明 |
|---|---|
| `libraw/`（7 头） / `internal/`（11 头） / `src/`（78 个 .cpp） | LibRaw **0.22.2** 源码，**逐字未改** |
| `COPYRIGHT` / `LICENSE.LGPL` / `LICENSE.CDDL` | 上游授权文件，逐字保留（LGPL §1 要求） |
| `Changelog.txt` / `README.md` | 版本可追溯 |

- 版本钉死 0.22.2 的理由：引擎侧 `engine-ohos/upstream/engine/setup-libraw.sh` 已经把 zip sha256 /
  commit / tree 三个哈希钉死，`LibRaw.cmake:8-13` 对非 0.22.2 直接 `FATAL_ERROR`。App 与引擎同版本，
  同一张 DNG 在两条路上的尺寸/颜色才能互相对照。
- 归档 sha256（实测，与 pin 逐字一致）：`02275a04cf0d1477ab9fd7ee231ddea59e7b14497458da6e3ba957517d6655c7`
- 来源：`https://www.libraw.org/data/LibRaw-0.22.2.zip`

### 1.2 裁了什么（只动文件列表，不动源码）

| 删 | 理由 |
|---|---|
| `src/x3f/`（4 个 .cpp，~2.9k 行） | Foveon X3F；`NODEPS` 下也解不了，无样张 |
| `src/integration/`（2 个 .cpp，~0.9k 行） | DNG SDK / RawSpeed 胶水，未启用即空壳 |
| `src/*_ph.cpp`（3 个） | 占位实现与真实现同类同名，同编会 `multiple definition`；CMake 用 `_ph\.cpp$` 正则剔除 |
| `src/Makefile` | 上游 GNU make 脚本，与 CMake 无关 |

**一行源码都没改**；`-DNODEPS -DUSE_ZLIB -DLIBRAW_NODLL -D_GNU_SOURCE`，无 OpenMP，无 `-fopenmp`。

### 1.3 许可：LGPL-2.1（双许可的另一半 CDDL-1.0 不可用）

`COPYRIGHT:5-11` 给 LGPL-2.1 / CDDL-1.0 双许可。**CDDL-1.0 与 GPL 双向不兼容**，本项目整体 GPL-3.0，
所以只能选 LGPL-2.1。这与 `doc/05-开发文档/31-第三方许可清单.md:30` 与 `doc/01:199` 的既有登记一致。

**GPL-3.0 ↔ LGPL-2.1 兼容性结论**：未修改 LibRaw、未把 LibRaw 编进 `liblatent.so`，HAP 里是两个独立 `.so`，
`liblatent.so` 的 `DT_NEEDED` 写的是 `libraw.so`。这种「用库」关系由 LGPL-2.1 **§6** 管辖（不是 §2 的
「基于库的作品」），§6 允许按自己的条件分发使用方，只要：①附 LGPL 全文；②保留声明；③告知使用了 LibRaw；
④允许用户替换该库并重跑。四条逐条落地见 `doc/05-开发文档/87-FR20b-LibRaw接入.md §2.2`，
其中④的技术形态已用 `llvm-readelf -d` 取证（§6.3）。**因此项目整体仍可按 GPL-3.0 分发。**
反之，一旦把 `add_library(raw SHARED)` 改成 `STATIC`，合规立刻失效 —— 已写进 CMake 注释与 `doc/87 §2.2`。

### 1.4 需要别人补的一次编辑（不在本次允许清单内）

`doc/05-开发文档/31-第三方许可清单.md:30` 仍写「v1 **未启用**」，`:80` 的待办「LibRaw 若在 M8 启用，
改为动态链接并更新本表」也未勾。动态链接已做到，但该文件不在允许改动范围，**留待步骤 6 收尾**。

---

## 2 CMake 挂接

`app/entry/src/main/cpp/CMakeLists.txt`，在 `add_library(latent …)` **之前**插入 LibRaw 段（关键行）：

```cmake
set(LIBRAW_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/third_party/libraw")
file(GLOB_RECURSE LIBRAW_SOURCES CONFIGURE_DEPENDS "${LIBRAW_ROOT}/src/*.cpp")
foreach(_src IN LISTS LIBRAW_SOURCES)          # 剔除 *_ph.cpp（占位实现会撞符号）
    if(_src MATCHES "_ph\\.cpp$") list(REMOVE_ITEM LIBRAW_SOURCES "${_src}") endif()
endforeach()
list(LENGTH LIBRAW_SOURCES _libraw_count)      # 兜底：源码树不完整就早失败
if(_libraw_count LESS 40) message(FATAL_ERROR …) endif()
add_library(raw SHARED ${LIBRAW_SOURCES})      # SHARED 是 LGPL 合规要求，不是风格选择
target_include_directories(raw PUBLIC "${LIBRAW_ROOT}")
target_compile_definitions(raw PRIVATE LIBRAW_NODLL NODEPS USE_ZLIB _GNU_SOURCE)
set_target_properties(raw PROPERTIES CXX_STANDARD 11 CXX_STANDARD_REQUIRED ON POSITION_INDEPENDENT_CODE ON)
target_compile_options(raw PRIVATE -w)         # 上游 -Wsign-compare 级告警成百上千
target_link_libraries(raw PRIVATE libz.so)     # NDK 无 libm.so，math 在 libc.so 里
```
latent 侧：源列表加 `raw_source.cpp`，`target_link_libraries(latent PUBLIC … raw …)`。

| 决定 | 理由（踩过的具体坑） |
|---|---|
| `GLOB_RECURSE` 而非显式文件列表 | 上游无 CMake（`README.cmake:1-5`），78 个文件手写会漏；与引擎侧 `cmake/LibRaw.cmake:17-35` 同风格 |
| `foreach + REMOVE_ITEM` 而非 `list(FILTER)` | 本工程 `cmake_minimum_required(VERSION 3.5)`，`list(FILTER)` 需 3.6 |
| `_GNU_SOURCE` | 缺它则 `src/decoders/decoders_dcraw.cpp:780,794` 的 `M_PI`/`M_SQRT1_2` 未声明（`-std=c++11` strict ANSI），编译直接失败 |
| 不加 `-fopenmp` | OpenMP 只由 `LIBRAW_USE_OPENMP` 打开（`libraw/libraw_alloc.h:91-121`），NDK 无 `libomp` → 链接失败。这是方案 §5 风险 3，已遵守 |
| 不加 `-fvisibility=hidden` | 方案 §2 提过，但隐藏符号会削弱「可替换 + 可审计」，且会让 `llvm-strings` 验收证据变弱；stripped_native_libs 已经把体积降下来了（7.4 MB → 1.94 MB） |
| 两套 ABI | `--abi x86_64` 也打包成功（§6.4），arm64/x86_64 的 `libraw.so` 都在各自 HAP 里 |

**包体实测**：`libraw.so` stripped **1,943,400 B（1.94 MB）**，落在方案 §1.5 预估的 1.5–3.0 MB 区间内。
HAP（unsigned）26,925,590 B。

---

## 3 `raw_source.{h,cpp}`

### 3.1 接口（`namespace latent_raw`）

```cpp
struct Status { bool ok; std::string reason; };
struct ProbeInfo { uint32_t raw_width, raw_height, width, height, bits;
                   int cfa;                       // 0=RGGB 1=BGGR 2=GRBG 3=GBRG，-1=非 2x2 Bayer
                   uint32_t white_level, black_level;
                   std::string make, model, decoder, libraw_version; bool lossy_dng; };
struct Options { uint64_t max_pixels = 24000000; bool allow_half_size = true; bool apply_orientation = true; };
struct Image  { uint32_t width, height; std::vector<float> rgb;
                uint32_t source_bits; latent_linear::Fidelity fidelity; uint32_t scale = 1;
                double open_ms, unpack_ms, process_ms, convert_ms; };

Status probe (const std::string& path, ProbeInfo&);           // 只 open_file，不解像素
Status decode(const std::string& path, const Options&, Image&);
Status decode_bayer(const uint16_t* cfa, uint32_t w, uint32_t h, int layout, const Options&, Image&);
bool   half_size_for(uint64_t raw_pixels, const Options&);
uint32_t bits_for_white_level(uint32_t);  int cfa_from_filters(int,int,int);  const char* cfa_name(int);
```

### 3.2 参数集 = 照抄 `engine-ohos/upstream/engine/src/io/raw_decoder.cpp:46-80`

`user_qual=3`、`output_bps=16`、`no_auto_bright=1`、`no_auto_scale=0`、`use_camera_wb=1`、
`use_camera_matrix=1`、`gamm[0]=gamm[1]=1.0`、`adjust_maximum_thr=0`、`bright=1.0f`、
`user_black=-1`、`user_cblack[4]=-1000001`、`user_sat=-1`、`user_flip=-1`、`highlight=0`、
`exp_shift=1.0f`、`med_passes=0`、`fbdd_noiserd=0`、`dcb_* = 0`、`output_profile=camera_profile=nullptr`。

**唯一有意的差别**：`output_color = 1`（sRGB）而非上游的 `4`（ProPhoto）。理由：app 内 RAW 要与
JPEG/TIFF 同一画布显色，且 `colourConvert.h` 的 `Gamut::Linear` 是单位阵，`output_color=1`+`gamm=(1,1)`
直接给出线性 sRGB，转换全程 identity。这条差别写在 `raw_source.cpp` 的注释里（方案 §4.2 的决定）。

### 3.3 流程与错误映射

`decode()` = `open_file` → `is_lossy_dng()`（compression==34892 直接拒，NODEPS 无 JPEG 解码器）→
`finish()`：`unpack` → `error_count()` → 挡 `nikon_he` → `dcraw_process` → `error_count()` →
`dcraw_make_mem_image()`（自带 flip + 恒等 gamma）→ 校验 `type==BITMAP && bits==16 && colors>=3` →
`measure(codes, samples, 16)` + `to_linear_rgb(codes, samples, 16)`。

- **`catch (const std::exception&)` 与 `catch (...)` 两个都在**：LibRaw 抛的是枚举 `LibRaw_exceptions`，
  只抓 `std::exception` 会漏（上游 `raw_decoder.cpp:321-326` 同样写两段）。
- 错误文案统一 `libraw: <strerror 原文> (<code>)`，实测：
  - 截断 CR2 → `libraw: Unsupported file format or not RAW file (-2)`
  - 截断 RAF → `libraw: Input/output error (-100009)`
- **`half_size` 判定**：`raw_pixels > 2 × max_pixels`（`half_size_for`），且 X-Trans/非 Bayer 不降。
  24 MP 预算 → 阈值 48 MP；所以 45 MP 机身**不触发**、100 MP 触发。这是任务书指定的规则，
  已逐字实现（测试里有「正好 2×」与「2×+1」两个边界）。副作用（45 MP 全解峰值内存偏紧）见 §8。

### 3.4 `linear_input.h` 的重载（不复制循环）

新增 `Fidelity::source_bits`（**码值域位深 vs 传感器位深是两个数**，RAW 是 16/12），
`measure(const uint16_t*, size_t count, uint32_t code_bits)` 与 `to_linear_rgb(const uint16_t*, size_t, uint32_t)`
两个重载，原 `latent_tiff16::Image` 版本变成薄包装。`to_linear_rgb` 仍是**全仓唯一一处 `/65535`**。
踩坑：最初把 12 当 `code_bits` 传进 `measure`，会让 `seen` 只分配 256 项而码值到 65535 → **越界写**。

---

## 4 NAPI 与 ArkTS 接线

### 4.1 `napi_init.cpp`

`ProbeRaw(path)` → `{"ok":true,width,height,rawWidth,rawHeight,bitDepth,cfa,cfaPattern,whiteLevel,blackLevel,make,model,decoder,libraw,lossyDng,reason}`；
`PrepareRaw(rawPath,optsJson,logPath)` → 与 `prepare` **同形状**的
`{"ok":true,token,width,height,fileBits,bufferBits,dynamicRange:"linear",gamut:"linear",levels,scaled,halfSize,previewPath,previewBytes,trace{codes,floats},reason}`，
失败 `{"ok":false,stage:"decode",decode_ms,reason}`。两者都落同一个 `PreparedSlot`，所以
`openSessionLinear` / `inspectPrepared` / `releasePrepared` **一个字没改**。
`Init()` 的 `desc[]` 在 `{"prepare"}` 之后注册两条。

### 4.2 ArkTS

| 文件 | 改动 |
|---|---|
| `cpp/types/liblatent/index.d.ts` | 加 `probeRaw` / `prepareRaw` 声明并挂到 `declare const latent` —— **漏了这步会让 ArkTS 编译直接报 `Property 'probeRaw' does not exist`**（已实测踩到一次） |
| `services/engineService.ets` | `probeRawTask` / `prepareRawTask`（`@Concurrent`）+ `probeRawFile` / `prepareRawNative`（taskpool 包装） |
| `model/types.ets` | `RawProbeReport`、`RawPrepareReport extends TiffPrepareReport`（多一个 `halfSize`） |
| `services/imageService.ets` | `probeRaw()`、`prepareRaw(context, rawPath, logPath, maxPixels)`、`prepareImported(context, path, logPath, gamut, maxPixels)`（分流口）；`rawFailureMessage()` 里才用 `rawGuard.probeVerdict` |
| `model/rawGuard.ets` | 新增 `LIBRAW_EXTENSIONS` + `isLibRawName()`：`.dng/.cr2/.cr3/.nef/.arw/.srf/.sr2/.orf/.raf/.rw2/.pef/.srw`。**不含** `.tif/.tiff`（走 `tiff16_reader`）与 `.heic/.heif`（HEIF 不是 RAW） |

`prepareRaw` 的 `PreparedImage` 契约与 TIFF 那条完全一致（`rgba/width/height/sourcePixels/budgetPixels/
downscaled/bits/nativeToken/dynamicRange`），`downscaled` 把 `halfSize` 也算进去。
`rawGuard` 的最小边过滤（`MIN_SIDE=200` 等）**只在解码失败时**用于生成人话文案，正常路径不拦。

### 4.3 没有改 `S1Home.ets`（与任务书冲突，需裁决）

任务步骤 4 要求「在 `stageIncoming → readPhoto → decodeOne` 附近对 RAW 后缀走 RAW 分支」，
但 `S1Home.ets` 在「**不许改**」清单里。本轮的处置：

- 分流逻辑做在 `imageService.prepareImported()`（新导出函数），并在 `imageService` 内完成
  `stageIncoming` 之后的一切；
- `S1Home.decodeOne`（`app/entry/src/main/ets/pages/S1Home.ets:632`）需要的改动**只有一行**，
  留给步骤 5 由有权限的人落：

```ts
// S1Home.ets:632 decodeOne()，把 TIFF 分支换成两分支
if (isTiffUri(uri) || isLibRawName(uri)) {           // 原来是只判 .tif
  const path = this.tiffPathFor(uri);                // 仍是 stageIncoming 的产物
  return { prepared: await prepareImported(this.context, path, this.logPath()), tifPath: path };
}
```
配套：在 `S1Home.ets` 顶部加 `import { isLibRawName } from '../model/rawGuard'` 与
`prepareImported` 的导入；`pickRawDocument()` 的 `fileSuffixFilters` 已含 `.DNG/.CR2/.NEF/.ARW/.ORF/.RAF`，
`.CR3/.RW2/.PEF/.SRW` 建议补上（同样是步骤 5 的事）。

---

## 5 单测输出

### 5.1 怎么跑

```bash
bash app/entry/src/main/cpp/tests/run.sh            # 首次会编 LibRaw（~40s），之后走缓存
bash app/entry/src/main/cpp/tests/run.sh --force    # 强编
```
脚本自选编译器（`$CXX, g++, clang++, /c/msys64/mingw64/bin/g++.exe, /mingw64/bin/g++.exe`），
把 `TMPDIR/TMP/TEMP` 钉到 `engine-ohos/build-verify/host-tests/tmp`（否则 gcc 中间文件落 `%TEMP%`
会静默失败），产物落 `engine-ohos/build-verify/host-tests/`。完整日志：`qa_tmp/host-raw-test.log`。

### 5.2 真实输出（**73 项检查，0 项失败**）

```
== raw_source 宿主单测 ==
LibRaw: 0.22.2-Release
[ok]   half_size: 正好 2×预算 → 不降采样
[ok]   half_size: 2×+1 → 降采样
[ok]   half_size: 45MP 对 24MP 预算 → 不降（阈值是 2×）
[ok]   half_size: 100MP 对 24MP 预算 → 降采样
[ok]   half_size: allow_half_size=false 时永不降
[ok]   bits: 4095 → 12 / 16383 → 14 / 65535 → 16 / 缺失(0) → 保守 16
[ok]   cfa: RGGB / BGGR / GRBG / GBRG / 非 2x2 图案 → -1
[ok]   probe: 不存在的路径返回错误而不是崩
[ok]   probe: 非 RAW 字节返回错误
[ok]   decode: 非 RAW 字节返回错误
[ok]   decode: 失败时不留下半个缓冲
       RGGB 128x128 scale=1 levels=135 min=0.0592 max=0.0664 mean=0.0629
       RGGB 线性性: mean 0.0629 → 0.1258  ratio=2.000
[ok]   decode_bayer(BGGR/GRBG/GBRG) 同样走通 + 同样线性
[ok]   decode_bayer: 小于 32x32 / null / 未知布局 被明确拒绝
       probe: 3474x2314 (raw 3516x2328) bits=12 cfa=RGGB white=4095 black=257 Canon EOS 350D DIGITAL
       decode: 3474x2314 scale=1 bits=12/16 levels=65138 min=0.0000 max=1.0000 mean=0.0631
               R=0.0687 G=0.0630 B=0.0577  0.2/105.2/557.7/44.4 ms
       half: 1737x1157 scale=2
       reason: libraw: Unsupported file format or not RAW file (-2)
       reason: libraw: Input/output error (-100009)
== 73 项检查，0 项失败 ==
```

三项必测的对应关系：

| 任务要求 | 覆盖它的检查 | 结论 |
|---|---|---|
| ① 非法文件返回错误码不崩 | 不存在路径 / 4096 字节 'A' / 截断 CR2 / 截断 RAF / 失败不留半缓冲 | `status=false` + reason 原文，**无崩溃、无半成品缓冲** |
| ② 合成最小 CFA 走通 unpack→16bit | `decode_bayer()` ×4 种 CFA 布局（128×128，`open_bayer` 驱动**生产转换代码**） | 尺寸不变、值全在 0..1、有结构、**输入 ×2 → 输出 ×2（ratio=2.000，证明没做 gamma/8bit 化）** |
| ③ `half_size` 边界 | 正好 2× → 不降；2×+1 → 降；45MP；100MP；`allow_half_size=false` | 全部按规则 |

额外：真样张 `engine-ohos/tests/fixtures/sample-raw.dng` 的**逐字断言**（位深 12 / CFA RGGB /
`lossy_dng=false` / `levels>255` / 码值不是 `v*257` / `R>G>B` / `max>0.99`）。
`sample-raw.dng` 的 `distinct_levels=65138`（去马赛克后近连续），而合成的 `135` 是 3 个基色 + 梯度
能造出的上限 —— 两者都远大于 255，正是「不是 8bit 化过的图」的判据。

### 5.3 一处与方案不符的地方（有意为之）

`probe` 报的可见尺寸是 **3474×2314**，不是方案 §7.2 预期的 **3456×2304**。原因：LibRaw 0.22.2 在
`open_file` 阶段就按 21px 边距裁掉了黑边，**不理会 `DefaultCropSize/Origin`**，`dcraw_make_mem_image`
出来也是 3474×2314。这不是我们的 bug（同一进程内直连 LibRaw 的对照程序给出同一个数），
所以测试断言写的是实测值，并在注释里标明出处。方案 §5 风险 11 预判了这一点，这里给出实测答案。

---

## 6 构建与 HAP 回读

### 6.1 验收命令 1（探针 HAP，任务书原文）

```bash
bash engine-ohos/scripts/build-hap.sh --rebuild-engine     # EXIT=0
```
> 注意：不带 `--app` 时该脚本打的是**探针 HAP**（`engine-ohos/hap`，模块 `entry`，产物 `libentry.so`），
> 里面**不含** app 侧的 `libraw.so`。要验证 LibRaw 必须打 `--app`（模块 `latent`）。

### 6.2 验收命令 2（app HAP，LibRaw 证据）

```bash
bash engine-ohos/scripts/build-hap.sh --app                # EXIT=0，BUILD SUCCESSFUL in 13s
dist/LATENT-v0.33.0-arm64-unsigned.hap   26,925,590 B  sha256 7924594b
dist/LATENT-v0.33.0-arm64-sign.hap       27,036,173 B  sha256 9b4aa92b
HAP 内 .spv: 44（期望 44）
```
（ArkTS 编译通过，`COMPILE RESULT: SUCCESS`；这条同时验证了 §4 的四个 `.ets` 与 `index.d.ts`。）

### 6.3 HAP 内 `.so` 回读（`llvm-strings` / `llvm-readelf`）

```
$ unzip -l LATENT-v0.33.0-arm64-sign.hap | grep libs/
   libs/arm64-v8a/libc++_shared.so   1,262,504
   libs/arm64-v8a/liblatent.so       1,392,728
   libs/arm64-v8a/libraw.so          1,943,400      ← 独立 .so（LGPL 可替换）

$ llvm-strings libs/arm64-v8a/libraw.so | grep -E "^(libraw_…)$|^0\.22\.2"
0.22.2-Release
libraw_dcraw_make_mem_image
libraw_dcraw_process
libraw_init
libraw_open_buffer
libraw_open_file
libraw_unpack
libraw_version

$ llvm-strings libs/arm64-v8a/liblatent.so | grep ^_ZN6LibRaw
_ZN6LibRaw10open_bayerEPKhjtttttthhjjj      ← open_bayer（合成 CFA 测试入口）
_ZN6LibRaw11error_countEv                   ← unpack/process 后必查
_ZN6LibRaw13dcraw_processEv
_ZN6LibRaw15dcraw_clear_memEP24libraw_processed_image_t
_ZN6LibRaw20unpack_function_nameEv          ← 挡 Nikon HE
_ZN6LibRaw25get_internal_data_pointerEv     ← 读 tiff_compress（有损 DNG 判定）
_ZN6LibRaw4fcolEii                          ← CFA 运行时推导

$ llvm-readelf -d libs/arm64-v8a/liblatent.so | grep -E "NEEDED|SONAME"
NEEDED  libraw.so                           ← 动态依赖（不是静态链入）
NEEDED  libace_napi.z.so / libhilog_ndk.z.so / libz.so / libc++_shared.so / libc.so
SONAME  liblatent.so

$ llvm-readelf -d libs/arm64-v8a/libraw.so | grep -E "NEEDED|SONAME"
SONAME  libraw.so
NEEDED  libz.so / libc++_shared.so / libc.so      ← 没有 libomp、没有 libm
$ llvm-nm -D --defined-only libs/arm64-v8a/libraw.so | grep -c " T "
611
```

结论：**`libraw_open_buffer` / `dcraw_process` 类符号与版本串 `0.22.2-Release` 都在 HAP 内，
且是 DT_NEEDED 动态链接** —— 符号 + 许可形态双证据。

### 6.4 两套 ABI

```bash
bash engine-ohos/scripts/build-hap.sh --app --abi x86_64   # EXIT=0
dist/LATENT-v0.33.0-x86_64-sign.hap  27,171,777 B  sha256 54cc1c5e
  libs/x86_64/liblatent.so   1,590,592
  libs/x86_64/libraw.so      1,854,440
  llvm-strings libraw.so → 0.22.2-Release / libraw_open_buffer / libraw_dcraw_process
```
`--abi x86_64` 会临时改写 `app/entry/build-profile.json5` 的 abiFilters，脚本结束后已还原
（回读确认仍是 `["arm64-v8a"]`）。

### 6.5 门禁

```
bash engine-ohos/tests/arkts/run.sh        → exit 0（printui 21 passed / paramsContract 8 passed / pageMotionMath all passed …）
python engine-ohos/scripts/check-invisibles.py .   → 没有不可见字符（exit 0）
python engine-ohos/scripts/check-fr-table.py       → FR 表实现位置：检查 88 个引用，问题 0 个
```

### 6.6 真实样张 probe

仓库里只有 `engine-ohos/tests/fixtures/sample-raw.dng`（Canon EOS 350D，DNG lossless JPEG，
压缩帧类型 7）与两个**故意截断**的 `CanonRaw.cr2` / `FujiFilm.raf`（只验错误路径）。
真实样张的 probe 输出（宿主侧，`probe()` 原样）：

```
raw 3516x2328  visible 3474x2314  bits 12  cfa RGGB  white 4095  black 257
make/model: Canon / EOS 350D DIGITAL   decoder: lossless_dng_load_raw()   libraw: 0.22.2-Release
tiff_compress=7  cam_mul=2.250/1.000/1.494/0  pre_mul=2.352/0.917/1.168
```

**需用户提供样张**（全分辨率、≥20 MP，每类一张即可）：
`CR3`（Canon R5/R6/EOS R）、`NEF`（Nikon Z 系列，含一张 HE/HE\* 以验拒绝文案）、
`ARW`（Sony A7 IV/A7R V，含一张 A7R V 的 lossless compressed）、
`RAF`（Fuji X-T5，X-Trans 的 `cfa=-1` 路径）、`RW2`（Panasonic S5）、
`ORF`（OM System OM-1）、`DNG`（iPhone ProRAW 或 Adobe 有损 DNG，验 `lossyDng` 拒绝文案）。

---

## 7 未做（步骤 5–8）

| 步 | 内容 | 为什么本轮不做 |
|---|---|---|
| **5** | `S1Home.decodeOne` 三分支 + 进度遮罩 + `pickRawDocument` 后缀补全（§4.3 的一行 patch + 导入） | `S1Home.ets` 在「不许改」清单；需要在真机上看着遮罩调 |
| **6** | 文档收尾：`doc/05-31:30` 改「已启用」、`:80` 勾掉、`关于` 页登记 LGPL-2.1 + 源码链接、`doc/05/76` 补「RAW 入口」 | 都超出本次允许改动的文件清单（`31` 与 `关于` 页未授权） |
| **7** | 真机端到端 + 性能/内存实测：`memoryReport` 峰值、45 MP 机型实测、`half_size` 阈值复核、导入耗时（宿主 0.2/105/558/44 ms 只是 Windows 数字，不能当设备指标） | 真机离线 |
| **8** | 出包与截图验收：dist HAP 安装、3 张截图（导入遮罩/编辑器/关于页） | 同 7 |

---

## 8 未验证 / 已知风险

1. **真机全链路未跑**：`probeRaw`/`prepareRaw` 的 JSON 只在宿主侧验证了同一份 `raw_source` 代码；
   NAPI 层（`fmt_string` 的格式串、`taskpool` 传参、`g_prepared` 生命周期）**没有设备实测**。
   格式串已逐个人工核对参数个数与类型（`%u/%d/%s` 与实参一一对应）。
2. **45 MP 全解的内存**：阈值是 `raw_pixels > 2 × max_pixels`（24 MP 预算 → 48 MP），
   所以 45 MP 机身（8256×5504）**不触发** `half_size`，全解峰值约 `mem_image 270 MB + float 540 MB`。
   真机上大概率触发 LMK。若实测 OOM，把 `raw_source.cpp:half_size_for` 改成
   `raw_pixels > max_pixels`（一行），其余不动。
3. **`output_color=1` 的显色未做真机对照**：理论上 RAW 与同场景 JPEG 应一致，但没有设备并排比对。
4. **有损 DNG / Nikon HE 的拒绝路径**只验证了代码分支与文案，没有对应真实文件；`nikon_he` 的判定
   依赖 `unpack_function_name()` 的字符串匹配，若 LibRaw 改了名字会失效（升级时要重测）。
5. **X-Trans（RAF）`cfa=-1` 路径**无样张，未验证。
6. **方向**：用的是 `dcraw_make_mem_image()` 自带 flip（`user_flip=-1` 走文件里的 Orientation），
   但**没有一张带非 1 方向 tag 的样张**验证过。
7. **`half_size` 与 `scaled` 的 UI 文案**未接（`RawPrepareReport.halfSize` 已有数据，没人显示）。
8. **`doc/05-31` 的许可表状态未更新**（§1.4），LGPL「关于页登记」义务目前只在 `doc/87` 里成立，
   应用内还未落地 —— **这是当前唯一的合规缺口**，必须在步骤 6 补上。

---

## 摘要（15 行）

1. LibRaw **0.22.2** 逐字入库到 `app/entry/src/main/cpp/third_party/libraw/`（101 文件 / 2.1 MB），
   保留 `COPYRIGHT` / `LICENSE.LGPL` / `LICENSE.CDDL`；sha256 与引擎侧 pin 一致。
2. 选 **LGPL-2.1**（CDDL-1.0 与 GPL 不兼容）；**独立 `libraw.so` + DT_NEEDED** 满足 §6 可替换义务，
   项目整体仍按 GPL-3.0 分发；一旦改静态链接合规立即失效（已写进 CMake 注释）。
3. 瘦身只删 `x3f/`、`integration/`、`*_ph.cpp`、`src/Makefile`，**未改一行源码**。
4. 宏：`-DNODEPS -DUSE_ZLIB -DLIBRAW_NODLL -D_GNU_SOURCE`；**无 `-fopenmp`**（方案 §5 风险 3）；
   `_GNU_SOURCE` 是必需项（否则 `M_PI`/`M_SQRT1_2` 未声明）。
5. CMake 用 `GLOB_RECURSE` + `foreach` 剔除 `_ph.cpp`（`list(FILTER)` 需 3.6，本工程是 3.5）。
6. `raw_source.{h,cpp}`：参数集照抄 `raw_decoder.cpp:46-80`，唯一差别 `output_color=1`（线性 sRGB）；
   `catch(...)` 兜底在；错误文案 `libraw: <strerror> (<code>)`。
7. `half_size` = `raw_pixels > 2×max_pixels`（24 MP → 48 MP 阈值）；45 MP 不降（实测断言，风险见 §8）。
8. `linear_input.h` 加重载（不复制循环），`Fidelity.source_bits` 区分「码值域 16」与「传感器 12」，
   `to_linear_rgb` 仍是全仓唯一 `/65535`。
9. NAPI `probeRaw` / `prepareRaw` 落同一个 `PreparedSlot`，`openSessionLinear`/`inspectPrepared` 零改动。
10. ArkTS：`index.d.ts`（漏了会编译失败，实测踩到）、`engineService` 两个 taskpool、
    `types` 两个报告类型、`imageService.prepareRaw` + `prepareImported`、`rawGuard.isLibRawName`。
11. **`S1Home.ets` 未改**（在禁改清单）：分流做在 `imageService`，`decodeOne` 需的一行 patch 写在 §4.3。
12. 宿主单测 **73 项全绿**：非法文件不崩、合成 CFA 四布局走通且线性性 2.000、`half_size` 边界、
    真样张 `3474×2314 / 12bit / RGGB / 65138 个不同码值`（方案预期的 3456×2304 是 LibRaw 忽略 crop tag 的偏差）。
13. `build-hap.sh --rebuild-engine` 与 `--app` 均 EXIT=0；HAP 内 `libraw.so` 1.94 MB，
    `llvm-strings` 见 `0.22.2-Release` / `libraw_open_buffer` / `libraw_dcraw_process`，
    `llvm-readelf` 见 `NEEDED libraw.so`；x86_64 同样出包成功。
14. 门禁全过：`tests/arkts/run.sh`、`check-invisibles.py`、`check-fr-table.py`（88 引用 0 问题）。
15. 未做：步骤 5–8（S1Home 接线与真机验证 / 文档与关于页 / 性能内存实测 / 出包截图）；
    唯一合规缺口 = `doc/05-31:30` 的「未启用」状态与应用内 LGPL 登记。
