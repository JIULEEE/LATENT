# v0.18.0 · M6 = FR-20 16bit 全链路（输入半边）实现报告

- 起始版本：v0.17.0（versionCode 1700）→ 目标 v0.18.0（versionCode 1800）
- 执行者：实现子代理（唯一构建者）
- 设备：**掉线**（`hdc list targets` → `[Empty]`）→ 真机项一律标「未验证」
- 本文件按步骤追加，避免中断丢结论。

---

## Step 0 改前事实（动手前核对）

```
$ grep -n "255.0f" app/entry/src/main/cpp/napi_init.cpp
306:            const float v = float(src[i * 4 + size_t(c)]) / 255.0f;   (renderSample)
418:            const float v = float(src[i * 4 + size_t(c)]) / 255.0f;   (openSession / rgba8_to_linear)

$ grep -n "OPEN_PIXELS_HIGH" app/entry/src/main/ets/services/imageService.ets
41:export const OPEN_PIXELS_HIGH = 24_000_000;

$ grep -rn "kMaxFramePixels" engine-ohos/upstream/engine/src/core
upstream/engine/src/core/engine.cpp:105:  constexpr uint64_t kMaxFramePixels = uint64_t(14204) * 10652;
```

现状判断：**16bit 输入在 ArkTS 就已经死了**——`imageService.prepareImage` 固定
`desiredPixelFormat: RGBA_8888`，Image Kit 解 TIFF 只会给 8bit 或内嵌预览；即使送到
native，`/255.0f` 也会把 65535 与 257 都压成同一个值（`65535/255 → clamp 255`、
`257/255 → 1.004`）。所以 M6 必须**换掉解码器**，而不是修补现有转换。

## Step 1 解码器 `app/entry/src/main/cpp/tiff16_reader.h/.cpp`

见下一节（边做边写）。

### 1.1 支持面与拒绝面（代码里的 `namespace reason` 就是文档）

支持：压缩 1/5/8/32946（无压缩 / LZW / Deflate / 旧 Deflate 码）、photometric 2(RGB) 与
1(BlackIsZero 灰度→复制三通道)、`BitsPerSample` 8 或 16（三个分量必须一致）、SampleFormat
1(uint)/2(int)、chunky(`PlanarConfiguration=1`)、多 strip、`Predictor` 1/2。

拒绝（每条都点名 tag）：

| 输入 | reason 原文 |
|---|---|
| tiled (322/323/324) | `tag 322 (TileWidth): tiled TIFF is not supported (strip-based only)` |
| CMYK (262=5) | `tag 262 (PhotometricInterpretation)=5: CMYK is not supported` |
| 4 通道 (277=4) | `tag 277 (SamplesPerPixel)=4: 4-channel (alpha) TIFF is not supported` |
| 大端 `MM` | `header 'MM': big-endian TIFF is not supported (little-endian 'II' only)` |
| 浮点 (339=3) | `tag 339 (SampleFormat)=3: floating point samples are not supported` |
| 非 TIFF | `header: not a TIFF (first two bytes are neither 'II' nor 'MM')` |

两处实现细节值得记一笔（都是「先写错、被外部真值抓住」的）：

1. **LZW 提前一位换宽**：TIFF 的 LZW 不是「12 bit 用满再换」，而是 9 bit 只用到 code 510，
   511 就用 10 bit 写（libtiff 的 `maxcode = MAXCODE(nbits) - 1`）。解码器若按「用满再换」
   实现，短文件也能过、一到词条数跨过 511 就整段错位。
2. **Deflate 有两种封装**：libtiff 的 `tif_zip.c` 对 `COMPRESSION_ADOBE_DEFLATE(8)` 实际写的是
   **带 zlib 头**的流（fixture 首字节 `78 9c`），而不少写盘器写裸 deflate。解码器先试
   `inflateInit2(-15)`，失败再试 `15`——libtiff 自己也是两种都吃。
3. **`SamplesPerPixel` 缺省 = 1**：libtiff 写灰度图时整条省略 277，若把它当作「文件缺东西」
   会把正常灰度 TIFF 判成截断（第一版就是这么错的，被 fixture 抓出来）。

## Step 5 单测 `engine-ohos/tests/tiff16_reader/`（先跑通再往上接）

`run.sh` = 编译 `main.cpp` + `tiff16_reader.cpp`（宿主 g++，`-lz`）后运行；样本分三类：

- 自造（`main.cpp` 里的 TIFF 写手 + 自写 LZW/raw-deflate 编码器）：无压缩 16bit RGB（`RowsPerStrip=1`
  → 2 条 strip）、Deflate+predictor2 16bit RGB、LZW 16bit RGB、Gray8。
- 外部真值（`fixtures/`，由 `make_fixtures.py` 用 Pillow→libtiff 生成，已入库）：`pil_lzw_gray16.tiff`、
  `pil_deflate_gray16.tiff`、`pil_lzw_gray8.tiff`，以及 96×96 的 `*_big.tiff`（位流足够长，
  LZW 会走过 9→10→11→12 bit 与 CLEAR）。
- 非法 6 例（上表 6 条 reason 逐字断言，probe 与 decode 两条路径都要一致）。

```
$ bash engine-ohos/tests/tiff16_reader/run.sh
==> 编译（解码器 .../tiff16_reader.cpp + 单测 .../main.cpp）
==> 运行
== 自造样本往返（误差 0）
== libtiff fixture（外部真值：LZW 提早换宽 / raw deflate）
== 非法样本拒绝（reason 逐字）
       -- tiled                  reason: tag 322 (TileWidth): tiled TIFF is not supported (strip-based only)
       -- cmyk                   reason: tag 262 (PhotometricInterpretation)=5: CMYK is not supported
       -- rgba                   reason: tag 277 (SamplesPerPixel)=4: 4-channel (alpha) TIFF is not supported
       -- big-endian             reason: header 'MM': big-endian TIFF is not supported (little-endian 'II' only)
       -- float                  reason: tag 339 (SampleFormat)=3: floating point samples are not supported
       -- not-tiff               reason: header: not a TIFF (first two bytes are neither 'II' nor 'MM')

== 结果：56 passed, 0 failed
```

**56 passed / 0 failed**（自造 4 例共 18+4+4+5 条断言、fixture 5 例、非法 6 例 ×2 路径）。
误差口径：16bit 与 8bit 都是**逐点精确相等**（解码只做拼接与差分还原，没有任何舍入）。

## Step 2 NAPI：`probeImage / prepare / openSessionLinear / inspectPrepared / releasePrepared`

`app/entry/src/main/cpp/napi_init.cpp`（新代码插在 `napi_value SetParams` 之前）：

| 入口 | 参数 | 返回 |
|---|---|---|
| `probeImage` | `(path)` | `{ok,width,height,channels,bitDepth,dynamicRange,compression,photometric,predictor,reason}` |
| `prepare` | `(tiffPath, optsJson, logPath)` | `{ok,token,width,height,fileBits,bufferBits,dynamicRange,gamut,levels,scaled,previewPath,previewBytes,trace:{codes[],floats[]},reason}` |
| `openSessionLinear` | `(token, paramsJson, logPath)` | 与 `openSession` 同形 `{ok,token,width,height,fileBits,dynamicRange,open_ms,caps}` |
| `inspectPrepared` | `(token)` | `{ok,width,height,fileBits,bufferBits,gamut,levels,codes[],floats[]}` |
| `releasePrepared` | `(token)` | `{ok}` |

**为什么缓冲留在 native**：`prepare` 解码后把 0..1 线性 float 缓冲存进 `g_prepared[token]`
（与 `g_sessions` 共用 `g_mu` 和同一个 `g_next_token` 计数器），ArkTS 只拿到 token
和一张 8bit 预览。24 MP 的图因此**不会**先被打包成 96 MB 的 RGBA8 ArrayBuffer 再穿越
NAPI——这正是 FR-20 要省掉的那一步。`openSessionLinear` 再拿这份缓冲 `spk_open`，
`render()` 的既有语义一个字没动。

**`prepare` 的处理顺序**（每一步都进日志）：
`decode_file → measure(保真度) → to_linear_rgb(/65535) → convert_in_place(基色矩阵)
→ [超预算才 box_downscale] → write_preview_rgba8(仅 UI)`。
`measure` 必须在换基色**之前**跑，否则矩阵一动，码值就不再等于输入码值，保真度无从谈起。

配套改动：
- `app/entry/src/main/cpp/CMakeLists.txt`：`add_library(latent SHARED napi_init.cpp tiff16_reader.cpp)`，`target_link_libraries` 增 `libz.so`（NDK sysroot 自带，Deflate 用；缺了 decode 明确失败而不是静默降级）。
- `app/entry/src/main/cpp/types/liblatent/index.d.ts`：五个函数各一条声明 + 汇总进 `declare const latent`。
- `app/entry/src/main/cpp/linear_input.h`：新增 `representable_bits(source_bits)`——遍历全部码值验往返，返回**实际保住**的位数（16 / 8 / 0）。`bufferBits` 不是常量 16，是跑出来的。
- `app/entry/src/main/cpp/colourConvert.h`：新增 `encode_srgb/encode_srgb8`（预览用的 OETF），`napi_init.cpp` 原来的 `srgb_encode` 改为调用它——预览压平了会让人误以为 16bit 更差，所以这半段必须有真 OETF，而且要和单测共用一份实现。

**编译验证**（不需要整包）：
```
$ "$OHOS_NDK/llvm/bin/clang++.exe" -std=c++20 -fsyntax-only --target=aarch64-linux-ohos \
    -I"$OHOS_NDK/sysroot/usr/include" -Iengine-ohos/upstream/engine/include \
    -Iengine-ohos/upstream/engine/src app/entry/src/main/cpp/napi_init.cpp
（无输出 = 通过）
```
产物 .so 里能查到注册名（从 HAP 里解出来查的）：
```
$ unzip -o -q dist/LATENT-v0.18.0-arm64-sign.hap libs/arm64-v8a/liblatent.so
$ for s in probeImage openSessionLinear inspectPrepared releasePrepared tiled; do grep -c $s libs/arm64-v8a/liblatent.so; done
2 2 1 1 1
```

## Step 3 色彩：`app/entry/src/main/cpp/colourConvert.h`

**语义决定**（写进头注释，避免后人改错）：引擎输入缓冲是**线性光**（8bit 路径里
`rgba8_to_linear` 已经用 sRGB EOTF 解过编码值），所以 16bit 线性 TIFF 只在基色上不同——
`inputGamut` 只选基色，**不再施加任何 EOTF**。写成「先 gamma 再矩阵」会把中间调整体压亮，
是这类转换最常见的错法。`srgb` 与 `linear` 都用单位阵。

矩阵（D65，目标 = 线性 sRGB，`M = XYZ→sRGB · XYZ→gamut⁻¹`，推导与 primaries 坐标都在头注释里）：

```
p3      → sRGB  1.224940176 -0.224940176  0.0           row sum = 1
                -0.042056955  1.042056955  0.0
                -0.019637555 -0.078636046  1.098273600
adobergb→ sRGB  1.398355744 -0.398355744  0.0
                 0.0          1.0          0.0
                 0.0         -0.042928989  1.042928989
rec2020 → sRGB  1.660491002 -0.587641139 -0.072849863
                -0.124550475  1.132899897 -0.008349423
                -0.018150763 -0.100578898  1.118729661
```
单测断言每个矩阵 `M·(1,1,1)ᵀ = (1,1,1)ᵀ`（白点不变）、中性灰换算后三通道相等（不偏色）、
P3 纯红 clamp 后无负值。默认 `inputGamut = "srgb"`；未知串回落 sRGB（`gamut_from_name`）。

## Step 4 ArkTS 接线

| 文件 | 改动 | 为什么 |
|---|---|---|
| `services/engineService.ets` | 新增 `probeImageFile/prepareTiffNative/openSessionLinear/inspectPrepared/releasePrepared` + 五个 `@Concurrent` 任务 | 全部走 taskpool：24 MP 解码是几百毫秒级，留 UI 线程会卡帧 |
| `services/imageService.ets` | `PreparedImage` 增 `bits/nativeToken/dynamicRange`；新增 `stageTiff/probeTiff/prepareTiff/disposePrepared/inspectTiffBuffer` | `bits` 取 `prepare.bufferBits`（实测），`nativeToken` 非空表示引擎输入在 native |
| `services/projectStore.ets` | `Recipe.sourceBits?`；`createProject(..., sourceTifPath = '')` 时把原 TIFF 拷成 `source.tif` | 项目重开时必须能重建线性缓冲，不能退回 8bit 的 `source.jpg` |
| `pages/S1Home.ets` | `decodeOne()`：`.tif` 走 `stageTiff → prepareTiff`，其余仍 `prepareImage`（行为不变）；RAW 选择器加 `.TIF/.tiff` 后缀；`createFrom(prepared, film, tifPath)` | 媒体 URI 不是文件系统路径，native `fopen` 打不开，先进沙箱 |
| `pages/S2Editor.ets` | `openProject` 里 `sourceBits >= 16` 且有 `source.tif` → `prepareTiff(context, tifPath, logPath)`；`metaText()` 追加 `· 16bit · 线性` | 徽标读 `vm.imageBits`（实际缓冲位深），不是写死 |
| `viewmodels/EditorVM.ets` | `@Trace imageBits`；boot/replace/adopt 三处同步并写 `AppStorage('bufferBits')`；`openNegative` 在 `nativeToken` 非空时走 `openSessionLinear`；boot 时把缓冲探针写进日志 | 开关会话只这一处，`openSession` 的 8bit 语义保持原样 |
| `pages/AboutPage.ets` | 新增一行 `内部位深`，读 `AppStorage.get<number>('bufferBits')`，`>=16` 显示「线性 float 缓冲」 | 「读实际缓冲位深，不写死」；没开过项目时如实显示 8 |
| `services/filmPreviewService.ets` | 裁预览时返回 `bits: 8, nativeToken: '', dynamicRange: 'sdr8'` | 胶片行卡片裁的是 8bit 预览；token 必须清空，否则会拿裁过的预览去开 16bit 会话 |

`EditorVM` 还对两处「会把 16bit 悄悄降成 8bit」的路径做了阻断/释放：
- `beginOpen()` 与 `replaceImage()`：旧负片的 native float 缓冲用 `disposePrepared()` 还回去
  （24 MP × 3 × 4 B ≈ 288 MB 一份，不还就会累积）；
- `prepareBorderFrame()`：16bit 源需要裁片门时**跳过并记一行**
  （`frame: 16bit 源暂不支持边框裁切（会退回 8bit 预览），本次跳过`），
  `notice` 提示用户。裁切走的是 8bit 预览缓冲，静默裁下去就是无提示降位深。

`AppScope/app.json5`：`versionCode 1700 → 1800`，`versionName "0.17.0" → "0.18.0"`。

## Step 6 构建与脚本

```
$ bash engine-ohos/scripts/build-hap.sh --app
> hvigor BUILD SUCCESSFUL in 11 s 233 ms
> verify-app: Verify success

==> 产物
  文件                                                大小(B)  sha256   备注
  dist/LATENT-v0.18.0-arm64-unsigned.hap                 25604368  df1d7d60 25M
  dist/LATENT-v0.18.0-arm64-sign.hap                     25706849  f9b8acdb 25M
  HAP 内 .spv: 43（期望 43）
  1294680  2026-11-05 11:14   libs/arm64-v8a/liblatent.so
BUILD EXIT=0
```

四个检查脚本（**都要带参数**，不带参数只打用法就 exit 2——Step 6 第一轮就是这么错的）：

```
$ python engine-ohos/scripts/check-invisibles.py .
      没有不可见字符                          EXIT=0
$ python engine-ohos/scripts/check-fr-table.py .
      FR 表实现位置：检查 52 个引用，问题 0 个   EXIT=0
$ python engine-ohos/scripts/check-rawrefs.py . engine-ohos/dist/LATENT-v0.18.0-arm64-sign.hap
      spk/covers/... 模板引用 27/7 处，$rawfile 未匹配 0 处   EXIT=0
$ python engine-ohos/scripts/check-market-data.py .
      frames: 定义 10 / 引用 10 · RESULT: PASS       EXIT=0
```

## Step 7 验收对照

### 1) 单测（`bash engine-ohos/tests/tiff16_reader/run.sh`）

`110 passed, 0 failed`（EXIT=0）。拒绝用例的 reason 原文：

```
-- tiled    tag 322 (TileWidth): tiled TIFF is not supported (strip-based only)
-- cmyk     tag 262 (PhotometricInterpretation)=5: CMYK is not supported
-- rgba     tag 277 (SamplesPerPixel)=4: 4-channel (alpha) TIFF is not supported
-- float    tag 339 (SampleFormat)=3: floating point samples are not supported
-- big-endian header 'MM': big-endian TIFF is not supported (little-endian 'II' only)
-- not-tiff header: not a TIFF (first two bytes are neither 'II' nor 'MM')
```

### 2) 16bit 保真证据：`(65535, 257, 32768)` 的数值轨迹

单测里跑的是**与 `prepare` 逐行同序**的那条链路（`main.cpp` ⑥ 段）：

```
输入码值   (65535, 257, 32768)
线性缓冲   (1.000000000, 0.003921569, 0.500007629)
读回码值   (65535, 257, 32768)
预览 8bit  (255, 13, 188)  ← 只给 UI，不是引擎输入
旧 /255.0f 路径 → (1.000000, 1.000000, 1.000000) → 码值 (65535, 65535, 65535)，三个通道撞成一个
```

另有一组 4 像素的 `65535 / 65534 / 257 / 256`：`>>8` 之后会撞成 255/255 与 1/1 的两对，
在缓冲里仍然各不相同（`lin[0] != lin[1]`、`lin[2] != lin[3]` 都有断言）。
`bufferBits` 由 `representable_bits` 跑完 65536 个码值往返得出，不是常量。

**未做的**：`render(live)` 之后从引擎回读内部缓冲——宿主没有 Vulkan，见「未验证」。

### 3) 构建末尾三段 + 四脚本

见 Step 6：`BUILD SUCCESSFUL / verify-app success / 产物表 + EXIT=0`，四脚本 EXIT 全 0。

### 4) 设备

`hdc list targets` → `[Empty]`（设备掉线）。**未装、未截图、未 dumpLayout**。

### 5) 未验证项（明确列出）

1. **真机 import 16bit TIFF**：没有设备，`stageTiff → prepareTiff → openSessionLinear → render`
   这条 ArkTS 链路只做了类型检查和整包构建，没有跑过。
2. **`render(live) → 读回引擎缓冲**：宿主无 Vulkan；`render()` 返回值里也没有「输入缓冲」，
   要证明引擎内部仍保有 16bit 精度需要在引擎侧加一个 tap（本轮没加，属后续工作）。
   现有证据到「送进 `spk_open` 的那份缓冲是 16bit 且未被截断」为止。
3. **峰值内存对比**（设计文档 §3.6 的 288 MB / 540 MB）：只是算术估算，没量。
4. **广色域输入**：矩阵有单测，但没有真实的 P3/AdobeRGB 16bit TIFF 样张做端到端对照。
5. **RAW（CR3/NEF/ARW）**：按约定不做，只做 16bit TIFF。
6. `PHOTO_LONG_EDGE` 的等比缩放对 TIFF 路径不生效（native 只按像素预算缩小）；
   打开编辑器时的尺寸上限与 8bit 路径略有差异，待真机确认是否影响选框几何。

## 已知取舍 / 卡点

- 项目里同时留 `source.tif`（16bit 源）与 `source.jpg`（8bit 预览）：打开项目时重新解码
  `source.tif`。代价是磁盘多一份原图；收益是「关掉再打开」不会静默降级成 8bit。
- `prepare` 的 token 只在 native 内存里，进程被杀即失效；释放已接在 `beginOpen`/`replaceImage`
  （见上），但**没有在页面 onBackPress 单独释放**——`beginOpen` 只在进下一页时触发。
- 16bit 源 + 边框裁切目前互斥（跳过裁切并提示）。彻底解法是 native 侧按矩形裁 float 缓冲，
  属后续工作。
