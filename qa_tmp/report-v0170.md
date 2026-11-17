# v0.17.0 · M5 = FR-15 Digital Intermediate 实现报告

- 起始版本：v0.16.1（versionCode 1601）→ 目标 v0.17.0（versionCode 1700）
- 执行者：实现子代理（唯一构建者）
- 设备：**掉线**（`hdc list targets` 无输出）→ 真机项一律标「未验证」
- 本文件按步骤追加，避免中断丢结论。

---

## Step 0 改前事实（动手前核对）

```
$ grep -rn "di_encode" engine-ohos/upstream/engine --include=*.comp
（0 命中：src/shaders/vulkan/ 下只有 spk_di_normalise.comp）
$ ls engine-ohos/upstream/engine/src/shaders/vulkan/*.comp | wc -l   -> 42
$ grep -c "spk_di_encode" src/gpu/vulkan_gpu.cpp                       -> 0
```

引擎侧 `spk_di_encode` 只有两处存在：派发（`src/pipeline/pipeline.cpp:1677`）与 Metal 参考
（`src/shaders/nodes.metal:410`）。Vulkan 侧既无 `.comp`、无 `kKernels[]` 条目、无 `.spv`，
所以真机路径必报 `Vulkan kernel not ported: spk_di_encode`。

5 处计数的改前值：`vulkan_gpu.cpp` kKernels 42 条、`CMakeLists.txt` 42 个名字、
`build-engine.sh:147` 断言 42、`build-hap.sh:74` `EXPECTED_SPV=42`、
`resourceService.ets:30` `EXPECTED_FILES=130`；rawfile `spk/vulkan` 42 个 `.spv`、`spk/` 130 个文件。

---

## Step 1 kernel：`spk_di_encode.comp`

新文件 `engine-ohos/upstream/engine/src/shaders/vulkan/spk_di_encode.comp`，逐行镜像
`src/shaders/nodes.metal:410-465`（Metal 参考）：

- 4 个 binding，与派发一致：`Input`(in, 0) / `Parameters`(p[42], 1) / `Count`(n, 2) / `Output`(out, 3)；
  `local_size_x = 256`，`spk_global_index()` 与 `spk_boost.comp` 的折叠索引一致。
- 三段算术与 Metal 同序：`pow(10, y+live)` → 减胶片基（`p[40]`，按 live gain 缩放）→ `x@M`
  → 可选 Oklab 蓝区补偿（`p[30..36]`）→ Cineon 编码
  `code = (p[37] + p[38]·log10(L(1−b) + b)) / p[39]`，`clamp(0,1)`。
- **两处刻意的差异，都只有一种写法**：
  1. GLSL 无 `log10` → 用 `log(v) * 0.4342944819032518`，与引擎自己的
     `spk_log10_guarded.comp` 完全同一行，DI 与 DI-normalise 两条路才逐位可比。
  2. Metal 的 `fmod(h − p33 + 540, 360)` → GLSL `mod(...)`。`h ∈ (−180, 180]`、`p33 = 280`，
     被除数 ∈ (80, 440)，恒正，两者在定义域内同值（`mod` 只在被除数为负时与 `fmod` 分叉）。

`atan(b, a)` 就是 Metal 的 `atan2(b, a)`；`pow(max(lms, 0), 1/3)` 同 Metal。

## Step 2 五处注册（漏一处 = 启动/渲染失败）

| 位置 | 改动 |
|---|---|
| `src/gpu/vulkan_gpu.cpp` kKernels | 新增 `{"spk_di_encode", 4, kWorkgroup}`（带注释指向 `pipeline.cpp:1677`） |
| `upstream/engine/CMakeLists.txt` `SPEKTRALAB_VULKAN_KERNELS` | 新增 `spk_di_encode` |
| `engine-ohos/scripts/build-engine.sh:147` | 断言 `42` → `43` |
| `engine-ohos/scripts/build-hap.sh:74` | `EXPECTED_SPV=42` → `43` |
| `app/entry/src/main/ets/services/resourceService.ets:30` | `EXPECTED_FILES=130` → `131` |

顺带同步用户可见计数：`services/storageService.ets:16,117,329` 与 `pages/S8Storage.ets:104,129`
的「130 → 131」，以及 `app/AppScope/app.json5` versionCode/Name → 1700 / 0.17.0。

## Step 3 重编两套库（`bash engine-ohos/scripts/build-engine.sh --abi all --jobs 8`）

日志 `qa_tmp/build-engine-v0170.log`，`EXIT=0`。脚本自带断言全过（`spk_engine_create` 在、
架构对、SPIR-V 43 个），产物末行：

```
arm64 : SPIR-V: 43 个
x86_64: SPIR-V: 43 个
  build-verify/x86_64/.../spk_di_encode.spv   12728 B  8d3d67cb
```

`cmp` 两套 ABI 的 `spk_di_encode.spv`：**完全相同**（同一 glslang，字节一致）。
已把该 `.spv` 拷进 `app/entry/src/main/resources/rawfile/spk/vulkan/`：

```
$ ls app/entry/src/main/resources/rawfile/spk/vulkan | wc -l   -> 43
$ find app/entry/src/main/resources/rawfile/spk -type f | wc -l -> 131
```

## Step 4 NAPI：`renderDI` / `exportCube`（另外把落盘器抽成可宿主编译的头文件）

### 4.1 为什么把 `write_tiff16` / `cube_text` 抽到 `app/entry/src/main/cpp/di_writer.h`

原本这两个函数直接写在 `napi_init.cpp` 里，一动就要 NAPI + OHOS SDK 才能编译。设备这轮
掉线（`hdc list targets` → `[Empty]`），**没法在真机导一张 TIFF 出来验头字段**，而 TIFF 头
写错是"调色软件打不开/当成 8bit"的典型原因。把纯字节变换抽成头文件后，宿主单测能编译
**同一份生产代码**、真写文件再读回校验——这才是有意义的验证（不是校验测试里另抄的格式）。

`di_writer.h`：`namespace latent_di`，两个 `inline` 函数：
- `bool write_tiff16(const uint16_t* rgba16, uint32_t w, uint32_t h, uint32_t row_stride_px,
  const std::string& path, uint64_t* out_bytes, double mean_code[3])`
- `std::string cube_text(const float* table, uint32_t size, const std::string& stock)`

`napi_init.cpp:864` / `:929` 改为 `latent_di::write_tiff16(...)` / `latent_di::cube_text(...)`，
本地定义删除（`#include "di_writer.h"`）。行为零变化。

### 4.2 TIFF 头布局（写死在这里，单测逐字节校验）

经典 TIFF、little-endian、单 strip、11 个 tag 升序：

```
II*\0 / 42 / IFD@8 / 11 fields
256 ImageWidth          LONG  w
257 ImageLength         LONG  h
258 BitsPerSample       SHORT 3 → offset（16,16,16）
259 Compression         SHORT 1            (none)
262 Photometric         SHORT 2            (RGB)
273 StripOffsets        LONG  data_offset
277 SamplesPerPixel     SHORT 3
278 RowsPerStrip        LONG  h            (single strip)
279 StripByteCounts     LONG  w*h*6
284 PlanarConfiguration SHORT 1            (chunky)
339 SampleFormat        SHORT 3 → offset（1,1,1 = unsigned）
next IFD = 0
```

**刻意不写** 34675（ICC）与 34665（EXIF）：PRD 要求 DI 是「无 ICC 的线性中间片」，
调色软件应使用它自己的输入变换，而不是被塞一个 sRGB/Display P3 profile。tag 表里没有
`Orientation`(274) 也没有 `DateTime`(306)，所以文件里不存在任何描述性元数据。

### 4.3 `renderDI(handle, tiffPath, logPath)`

- 走 `spk_render_digital_intermediate`（`upstream/engine/src/pipeline/engine.cpp:1660`），
  它内部把 `params.io.digital_intermediate = true` 后用**临时 Pipeline** 跑 full 档，
  所以既有的 `render` 语义（8bit 显示链路）完全没被改。
- 返回 JSON：`{"ok":true,"width":…,"height":…,"bytes":…,"path":…,"elapsed_ms":…,
  "mean_code":[r,g,b],"engine":{…}}`，`engine` 原样带引擎的 `{"encoding":"cineon",
  "primaries":…,"printing_density_paper":…}`；失败回
  `{"ok":false,"stage":…,"status":…,"error":…}`。
- `mean_code` 是"这确实是 Cineon 码值"的证据：基片在 code 95 → 95/1023*65535 ≈ 6086。

### 4.4 `exportCube(printStock, cubePath)`

走 `spk_print_lut_table(engine, stock, &table, &size)`（**不是** ArkTS 侧复算），33³ 表，
`.cube` 文本由 `latent_di::cube_text` 生成，返回 `{"ok":true,"stock":…,"size":33,"bytes":…,
"path":…,"first":[r,g,b]}`。`first` 就是引擎表第 0 格，用来在 UI 日志里做一次自证。

### 4.5 `.cube` 为什么选 (a)（复用引擎表）而不是 (b)（ArkTS 复算）

设计里给的取舍是"33³ 个格点跑引擎（慢但准）"对"ArkTS 按 profile 复算（快但要证明一致）"。
实际引擎已经**烘焙好**这张表（`resources/print_luts.json` 索引 + `spektrafilm_constants.bin`
里的 `print_lut/<stock>`，33³×3 个 double），`spk_print_lut_table` 是常数时间读内存。
所以这里选 (a) 的**更强形式**：不跑 33³ 次渲染，也不复算，直接导出引擎自己那张表——
语义最准（与桌面版 `host/output.cpp:683 cube_text` 逐字节同格式）且不慢。
(b) 需要证明"ArkTS 复算 == 引擎数值"，这里直接消掉了这个证明义务。

## Step 5 ArkTS 接线

| 文件 | 改动 |
| --- | --- |
| `model/types.ets` | `DiEngineReport` / `DiReport` / `CubeReport` 三个接口（无索引签名——ArkTS 不支持） |
| `services/engineService.ets` | `@Concurrent renderDiTask` / `exportCubeTask` + `renderDigitalIntermediate()` / `exportPrintCube()`（都在 taskpool，不占 UI 线程） |
| `services/exportService.ets` | `exportDiTiff(context,token,filmId,logPath)` → `LATENT_<ts>_<filmId>_di16.tif`；`exportCube(context,printStock,logPath)` → `LATENT_<ts>_<stock>_lut33.cube`；都落 `filesDir/exports`（失败删半截文件） |
| `services/shareService.ets` | `shareImage(...,utdType='general.jpeg')` 新增可选参数 + `shareUtdFor(name)`：`.tif/.tiff`→`general.tiff`，`.cube`→`general.plain-text` |
| `components/ExportPanel.ets:314` | 分享时按 `vm.shareName` 选 UTD |
| `viewmodels/EditorVM.ets` | `exportDI()` / `exportLUT()` / `resetExportFields()`；复用既有 `exportState/exportPct/exportName/…`，成功后 `shareUri=fileUri.getUriFromPath(path)` |
| `pages/S2Editor.ets` | `exportModes()` 5 项；`diMode()`；`runDIExport()`；导出下拉里 DI/LUT 用普通 `Button`（**不用** `SaveButton`） |

两个刻意的设计选择：

1. **DI/LUT 不进图库**。相册会把 16bit TIFF 当普通图缩略、`.cube` 根本不是图；写进相册
   还会留下"删不掉的资产"。所以落 `filesDir/exports`，由导出页的「分享」按钮递出去。
2. **因此这两项不用 `SaveButton`**（安全控件的作用只是拿图库一次性授权）。下拉菜单里
   `if (this.diMode()) Button(...) else Column(){ SaveButton(...) }`——否则会出现
   "点了保存、拿了授权、什么资产也没建"的假语义。
3. **DI 导出后不 `releaseSession`**：引擎的 DI pipeline 是临时的，切回相纸只是 `reprint`
   级别的重渲（设计 §M5 验收 ③），关会话会让下一次编辑重新 `spk_open`（秒级）。

## Step 6 单测 `engine-ohos/tests/di_encode_kernel/run.sh`

两部分：

1. **kernel 数值对照**：`main.cpp` 把 `spk_di_encode.comp` 的 `main()` 逐句镜像成 C++（float，
   同求值顺序），与一份 double 精度的 Cineon 参考（用真 `std::log10`）比码值，相对误差上限
   `1e-3`（分母带 `1e-6` 地板，避免黑场被 clamp 到 0 时除以 0）。4 组参数覆盖：蓝区补偿关 /
   开（+12° 旋转、×1.2 饱和）/ live 偏移 + 8° 窄窗 / 灰轴（C < chroma lo，补偿必须一字不动）。
   另外 `run.sh` 用 `grep -F` 钉 `.comp` 里 5 个锚点（`log(v) * 0.4342944819032518`、
   `mod(h - parameters.value[33] + 540.0, 360.0) - 180.0`、`parameters.value[40]`、
   `parameters.value[41]`、`clamp(code, 0.0, 1.0)`），防止镜像与 shader 悄悄分叉。
2. **落盘器实写**：编译 `app/entry/src/main/cpp/di_writer.h`（生产代码），写一个 4×3 的
   16bit TIFF 与 33³ `.cube`，再读回字节校验（见下方输出）。
   若存在 `resources/spektrafilm_constants.bin`，再把**引擎自己那张表**喂给 writer，
   逐个格点比对（`(0,0,0)`、`(16,16,16)`、`(5,17,29)`——最后一个专门抓转置）。

```
$ bash engine-ohos/tests/di_encode_kernel/run.sh
==> kernel 源码自检（镜像会不会随 .comp 漂移）
PASS   .comp anchors (5 checks, 0 failed)
==> 运行（含 kodak_portra_endura 的引擎表对照）
==> spk_di_encode：kernel 镜像 vs double Cineon 参考（相对误差上限 1e-3）
PASS blue compensation off                                checks=  511 max_rel_err=7.767e-07
PASS blue compensation on, hue +12, chroma x1.2           checks=  511 max_rel_err=7.767e-07
PASS live offsets + narrow window (8 deg)                 checks=  511 max_rel_err=8.643e-07
PASS neutral axis stays neutral (C < chroma lo)           checks=  401 max_rel_err=8.392e-07
PASS 16bit TIFF header (writer)                           checks=   24 fails=0 bytes=230
PASS .cube header + grid order (writer)                   checks=   11 fails=0 lines=35949
     engine dtype=double n=107811; axes check: ok
     grid(0,0,0)   engine=[0.039109 0.041777 0.060123] cube-line-12=0.039109 0.041777 0.060123
     grid(16,16,16) engine=[0.771630 0.723654 0.732318] cube-line-17980=0.771630 0.723654 0.732318
     grid(5,17,29) engine=[0.152063 0.558080 0.695870] cube-line-32159=0.152063 0.558080 0.695870
==> .cube 前 20 行（kodak_portra_endura）
     | # SpektraLab print LUT -- kodak_portra_endura
     | # Domain: normalised negative density (0..1), the engine's own per-channel axes.
     | # Spectral profiles and the 8 baked print-preview LUTs:
     | #   (c) Andrea Volpato, licensed CC BY-SA 4.0.
     | #   https://github.com/andreavolpato/spektrafilm
     | #   Modified for HarmonyOS by the LATENT project (2026): exported from the
     | #   engine's baked table, values unmodified. Share this file alike.
     | TITLE "SpektraLab print LUT kodak_portra_endura"
     | LUT_3D_SIZE 33
     | DOMAIN_MIN 0 0 0
     | DOMAIN_MAX 1 1 1
     | 0.039109 0.041777 0.060123
     | 0.030457 -0.164310 0.030581
     | 0.032560 -0.166507 0.030684
     | 0.035898 -0.169505 0.030948
     | 0.040969 -0.173716 0.031433
     | 0.047919 -0.179611 0.032217
     | 0.057223 -0.187797 0.033443
     | 0.069709 -0.199716 0.035373
     | 0.086319 -0.217676 0.038480
PASS .cube vs engine table (real blob)                    checks=    6 fails=0 lines=35949
==> 1975 项断言，0 项失败
```

### TIFF 头 hexdump（测试写出的 4×3 文件，前 64 字节）

```
$ od -A x -t x1z -v engine-ohos/build-verify/host-tests/di16_writer_test.tif | head -4
000000 49 49 2a 00 08 00 00 00 0b 00 00 01 04 00 01 00  >II*.............<
000010 00 00 04 00 00 00 01 01 04 00 01 00 00 00 03 00  >................<
000020 00 00 02 01 03 00 03 00 00 00 92 00 00 00 03 01  >................<
000030 03 00 01 00 00 00 01 00 00 00 06 01 03 00 01 00  >................<
```

读法：`49 49 2a 00` = `II*\0`；`08 00 00 00` = IFD@8；`0b 00` = 11 个 tag；
第一个 field `00 01 04 00 01 00 00 00 04 00 00 00` = tag 256 (0x0100) LONG count=1 value=4；
第二个 `01 01 04 00 01 00 00 00 03 00 00 00` = tag 257 value=3；
第三个 `02 01 03 00 03 00 00 00 92 00 00 00` = tag 258 SHORT count=3 **offset 0x92**（=146，
即 11 个 tag 之后）——**没有 0x8773(34675) ICC、没有 0x8769(34665) EXIF**，文件总共 230 字节（146 字节头 + 4x3x6=72 字节像素 + 对齐），
也说明没有任何多余元数据块。

## Step 7 构建与验收

```
$ bash engine-ohos/scripts/build-hap.sh --app

> hvigor BUILD SUCCESSFUL in 13 s 444 ms
==> 签名 HAP
==> verify-app
11-05 10:41:43.127  INFO - Digest verify result: true, DigestAlgorithm: SHA-256
11-05 10:41:43.134  INFO - verify: Verify success
==> 产物
  dist/LATENT-v0.17.0-arm64-unsigned.hap   25470759  ea5dbb36 25M
  dist/LATENT-v0.17.0-arm64-sign.hap       25552451  bc287a45 25M
  HAP 内 .spv: 43（期望 43）
```

（构建按纪律没有 export MSYS_NO_PATHCONV=1。）

### 验收 1：llvm-strings 证明两套 ABI 的库里有 spk_di_encode

宿主没有 strings，用 DevEco 自带的：

```
$ LLVM="/d/Software/DevEco Studio/sdk/default/openharmony/native/llvm/bin/llvm-strings.exe"
$ "$LLVM" engine-ohos/build-verify/arm64/libentry.so  | grep -c spk_di_encode   -> 1
$ "$LLVM" engine-ohos/build-verify/x86_64/libentry.so | grep -c spk_di_encode   -> 1
$ "$LLVM" qa_tmp/hapx-v0170/libs/arm64-v8a/liblatent.so | grep -E '^(renderDI|exportCube|spk_di_encode)$'
exportCube
renderDI
spk_di_encode
```

后一条同时证明 NAPI 的两个新入口真的编进了打出去的库（不是只在源码里）。

### 验收 2：spv / 文件数三处同步

| 位置 | 值 |
| --- | --- |
| engine-ohos/build-verify/{arm64,x86_64} SPIR-V | 43 / 43（构建脚本断言） |
| app/entry/src/main/resources/rawfile/spk/vulkan/*.spv | 43 |
| HAP 内 .spv | 43 |
| resources/rawfile/spk/** 文件总数 | 131 |
| services/resourceService.ets EXPECTED_FILES | 131 |
| HAP 内 spk/** 文件数 | 131 |

### 验收 3：单测输出见 Step 6

### 验收 4：.cube 前 20 行 + 格点数值

见 Step 6：grid(0,0,0) 的 `0.039109 0.041777 0.060123` 与引擎表
`spk_print_lut_table("kodak_portra_endura")[0..2]` 完全一致（也是 exportCube 返回的
`first` 字段），(16,16,16) 与 (5,17,29) 同理。

### 验收 5：检查脚本

```
$ python engine-ohos/scripts/check-invisibles.py .
       没有不可见字符                                   (EXIT=0)
$ python engine-ohos/scripts/check-fr-table.py
  FR 表实现位置：检查 52 个引用，问题 0 个               (EXIT=0)
$ python engine-ohos/scripts/check-rawrefs.py . engine-ohos/dist/LATENT-v0.17.0-arm64-sign.hap
  RESULT: PASS（所有出现的包内引用都在包里）             (EXIT=0)
$ python engine-ohos/scripts/check-market-data.py .
  RESULT: PASS
```

## Step 8 未验证项（设备掉线，如实列出）

`hdc list targets` 返回 `[Empty]`（用 DevEco 自带 toolchains/hdc.exe 也一样），所以下面
全部**没有**在真机上跑过，不是「跑了没问题」，是「没跑」：

1. **真机 DI 渲染**：renderDI 能否在 43 个 kernel 全注册的情况下跑通（本里程碑的主验收项；
   `Vulkan kernel not ported: spk_di_encode` 的报错消失要靠这一步证明）。
2. **TIFF 的实际数值**：真机导出的 .tif 用桌面软件（Photoshop / darktable / exiftool）打开，
   确认 16 bit/channel、无 ICC、无 EXIF、基片 code 约 95。宿主的 24 项断言只证明了
   **头字段与像素打包**，没证明引擎给的码值分布。
3. **导出面板 UI**：dumpLayout / 截图、下拉里两项文案与按钮是否如预期、toast 文案。
4. **分享链路**：general.tiff / general.plain-text 两个 UTD 在真机分享面板里能否被
   文件管理器/相册接收（.cube 用 plain-text 是推断，没有实机验证）。
5. **耗时**：full 档 DI 的渲染 + 5.97 MB 写盘时间（elapsed_ms 只写进日志）。
6. **x86_64 模拟器**：两套 ABI 的库都编了、spk_di_encode 字符串都在，但没有跑过
   x86_64 上的 Vulkan 执行。

## 附：本轮改动的文件清单

```
新增  engine-ohos/upstream/engine/src/shaders/vulkan/spk_di_encode.comp
新增  app/entry/src/main/cpp/di_writer.h              TIFF / .cube 落盘器（可宿主编译）
新增  engine-ohos/tests/di_encode_kernel/{run.sh,main.cpp}
新增  app/entry/src/main/resources/rawfile/spk/vulkan/spk_di_encode.spv
改    engine-ohos/upstream/engine/src/gpu/vulkan_gpu.cpp       kKernels[] + spk_di_encode
改    engine-ohos/upstream/engine/CMakeLists.txt               SPEKTRALAB_VULKAN_KERNELS
改    engine-ohos/scripts/build-engine.sh                      断言 42 -> 43
改    engine-ohos/scripts/build-hap.sh                         EXPECTED_SPV 43
改    app/AppScope/app.json5                                  1700 / 0.17.0
改    app/entry/src/main/cpp/napi_init.cpp                     renderDI / exportCube（改用 di_writer.h）
改    app/entry/src/main/cpp/types/liblatent/index.d.ts        renderDI / exportCube 声明
改    app/entry/src/main/ets/model/types.ets                   DiReport / CubeReport / DiEngineReport
改    app/entry/src/main/ets/services/engineService.ets        taskpool 包装 x2
改    app/entry/src/main/ets/services/exportService.ets        exportDiTiff / exportCube
改    app/entry/src/main/ets/services/shareService.ets         shareUtdFor + utd 参数
改    app/entry/src/main/ets/services/resourceService.ets      EXPECTED_FILES 131
改    app/entry/src/main/ets/services/storageService.ets       文案 130 -> 131
改    app/entry/src/main/ets/components/ExportPanel.ets        分享按扩展名选 UTD
改    app/entry/src/main/ets/viewmodels/EditorVM.ets           exportDI / exportLUT / resetExportFields
改    app/entry/src/main/ets/pages/S2Editor.ets                exportModes 5 项 / diMode / runDIExport
改    app/entry/src/main/ets/pages/S8Storage.ets               文案 130 -> 131
```
