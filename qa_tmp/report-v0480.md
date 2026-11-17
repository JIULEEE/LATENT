# v0.48.0 合并出包报告

- 版本：**4800 / 0.48.0**（`app/AppScope/app.json5`，本轮单一写入者）
- 构建：arm64 + x86_64 均 `--rebuild-engine`，另出 `.app`
- 平台：模拟器 `127.0.0.1:5555`（**无 Vulkan**，渲染类结论标「模拟器验收，真机待补」）

## 1. 合并清单

| 批次 | 内容 | 关键文件 | 报告 |
|---|---|---|---|
| 1 配方内核 | `applyPlan()` 一次算差异；27/27 单测 | `model/preset.ets`、`services/presetService.ets`、`tests/arkts/preset_test.mjs` | `qa_tmp/report-preset-core.md` |
| 2 EXIF + 水印 | JPEG/TIFF 写 EXIF、水印合成；C++ 四个 ASCII tag | `services/exifInject.ets`、`services/watermark.ets`、`services/exportService.ets`、`cpp/di_writer.h` | `qa_tmp/report-exif-watermark.md` |
| 3 引擎键接线 | 11 个键全部接线；`experimentalUi` 默认 `true` | `model/printParams.ets`、`model/shootParams.ets`、`pages/S2Editor.ets` | `qa_tmp/report-keys-wiring.md` |

三批此前**未一起编译**，本轮修复 3 处编译错误（不改功能）：

1. `model/shootParams.ets:393` `getShoot()` 返回类型补 `| string`（`auto_exposure_method` 是字符串）。
2. `model/solveMath.ets:64` `solvedFrom()` 字面量补齐 `c/m/y_filter_neutral`、`enlarger_illuminant`、`glare_active`。
3. `viewmodels/EditorVM.ets:2574` `never.length` 由 #1 连带修复。

## 2. 门禁逐条

| 门禁 | 结果 | 证据 |
|---|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | **PASS** | preset 27/27，0 failed |
| `verify-release.sh dist/LATENT-v0.48.0-arm64-sign.hap --submit` | **PASS** | 25108399 B，44 SPIR-V，34 profiles，5 fonts，0.48.0 / 4800，arm64-v8a |
| `check-ui-compliance.py` | **PASS** | 86 .ets，44 icons，FAIL 0 / WARN 0，12 个 @Entry 均有 `pageTransition` |
| `check-invisibles.py .` | **PASS** | 0 处不可见字符 |
| `check-fr-table.py` | **PASS** | 176 引用，0 问题 |
| `check-market-data.py` | **PASS** | 胶片 28/28、相纸 7/7、边框 10/10 |

构建：`ARM64_RC=0 / X86_64_RC=0 / RELEASE_RC=0`，hvigor `BUILD SUCCESSFUL`。

## 3. 模拟器实测（五条）

截图与 dump 全部在 `qa_tmp/v0480/`。

### a. 印相页签（放大机光源 / C·M·Y 中性值）
- 参数区顶部 `sRGB · LIVE` 文本 `[56,1897][1264,1960]`，底部 category chip `[...,2524][...,2573]`，deck 底 `2583` ⇒ **参数区高度 686 px（1897→2583），与基线一致，无挤压/裁切**。
- 光源：`3400K 卤素 + KG3（TH-KG3） (TH-KG3)` `[56,2031][860,2129]`；`TH-KG3-L` `[888,2031][1264,2129]`，均完整可见。
- 滤镜：`M 滤镜 [56,2230][267,2328]`、`Y 滤镜 [295,2230][495,2328]`、`C 中性 [523,2230][726,2328]`、`M 中性 [754,2230][965,2328]`、`Y 中性 [993,2230][1193,2328]`。
- 三条中性滑杆逐条点选，值分别为 **C 0 CC / M 65 CC / Y 55 CC**；− `[99,2045][133,2115]`、+ `[826,2045][862,2115]` 未越界。
- 截图：`a-光源.jpeg`、`a-滤镜.jpeg`、`a-C_中性.jpeg`、`a-M_中性.jpeg`、`a-Y_中性.jpeg`。

### b. 前期页签（画幅 / 测光 / 片门光圈 / 眩光）
- 光学族：`耦合 [56,2230][224,2328]`、`耦合量 [252,..]`、`镜头虚化 [486,2230][731,2328]`、`画幅 [759,2230][927,2328]`、`测光 [955,2230][1123,2328]`、`扫描光圈 [1151,2230][1264,2328]`。
- 画幅选中：`135 · 35mm`、`120 · 60mm`、`4×5 · 127mm`；测光选中：`中央重点（center_weighted）` 等；扫描光圈选中：数值 `0.0 f`。
- 眩光位于印相：`眩光 [56,2230][224,2328]` + `眩光开关 [252,2230][497,2328]`，选中后提示 `镜头眩光扩散 · 引擎默认开` `[56,2053][1084,2106]`。
- 截图：`b-前期.jpeg`、`b-光学.jpeg`、`b-画幅.jpeg`、`b-测光.jpeg`、`b-扫描光圈.jpeg`、`b-眩光.jpeg`、`b-眩光开关.jpeg`。

### c. 日期背印（位置 + 两条边距滑杆）
- 入口在 **前期 → 背印**（材料 → 边框只放边框卡）：子 chip `开关/格式/位置/字号/亮度/边距` 位于 y2244–2342。
- 位置：`右下 [184,2031][352,2143]`、`左下 [380,2031][548,2143]`、`右上 [576,2031][744,2143]`、`左上 [772,2031][940,2143]`、`片边 [968,2031][1136,2143]`。
- 边距：摘要 `水平 3.0 mm · 垂直 2.4 mm` `[56,2034][615,2087]`，`设置 [1096,2037][1264,2135]`；点开后浮层两条滑杆：`− [102,1966][136,2036] / + [806,1966][840,2036] / 3.0 mm`、`− [102,2134][136,2204] / + [806,2134][840,2204] / 2.4 mm`。
- 截图：`c-边框.jpeg`、`c-背印.jpeg`、`c-背印-位置.jpeg`、`c-背印-边距.jpeg`、`c-背印-边距浮层.jpeg`。

### d. 设置页开关默认开
- `胶片边框与日期背印` 文本 `[112,1796][585,1858]`，对应 `Toggle [1076,1818][1202,1888]`，dump 属性 **`checked= true`**。
- 截图：`d-设置.jpeg`。

### e. 导出 JPEG 的 EXIF
- 模拟器无 Vulkan，真实渲染导出报 `session: unknown session token`；按既有调试入口 `aa start ... --ps mockRender true` 走模拟渲染导出（日志 `mock=1 upscale=3400 canvas=900x600`）。
- 产物：`qa_tmp/v0480/export.jpg`，**407700 B**，3400×2267（日志 `export: OK tier=preview via=gallery ms=611 bytes=407700`）。
- `xxd`：`ffd8 ffe0 0010 4a46 4946` → JFIF；APP1 `ffe1` 在偏移 **20**；`Exif\0\0` 在偏移 **24**；TIFF 头 `4949 2a00`（小端）。
- 截图/日志：`e-mock-editor.jpeg`、`e-export-menu.jpeg`、`e-mock-export-final.jpeg`、`qa_tmp/v0480/latent.log`。

> 渲染/观感类结论：**模拟器验收，真机待补**（本机 Vulkan probe 失败）。

## 4. 产物

| 文件 | 大小 (B) | sha256 前 8 |
|---|---:|---|
| `LATENT-v0.48.0-arm64-sign.hap` | 25108399 | `6d87f623` |
| `LATENT-v0.48.0-x86_64-sign.hap` | 28473879 | `03f2fa4c` |
| `LATENT-v0.48.0.app` | 14422219 | `aaa7ff17` |

`.app` 内 `module.json` 核对：`com.latentfilm.app / versionCode 4800 / versionName 0.48.0 / debug=False`，`verify-app` success。

## 5. 遗留项
- 配方库 UI（内核已就绪，入口未做）。
- 批量导出（`S1Home.ets` 本轮未动）。
- 半格双帧。
- 源图 EXIF uri 缺失（导出日志 `exif source=... model=none iso=0`）。
