# report-v0550-batch-preset-fixes

> 来源：批量/配方/导出修复代理的交付内容，由主会话落盘（子代理环境不允许写 .md）。
> 包：debug，arm64（`build-hap.sh --app`）。设备：只有两台模拟器，arm64 包未上机。
> **全部为主机验收，真机待补。**

## 逐项：现象 → 改法 → 状态

| 项 | 现象 | 改法 | 状态 |
|---|---|---|---|
| 3 [高] | 批量套配方后 `sourceExif/sourceUri` 等被永久抹掉，导出丢 EXIF，首页连拍分组消失 | `applyPlan()` 保留 `sourceExif/sourceUri/sourceBytes/sourceHash`；配方不含 print 时保留 `neutralManual`，不含 shoot 时保留 `latitudeCurve`。`saveRecipe()` 用新增 `model/recipeSource.ets#keepSourceFields()` 从盘上回填，口径与 `EditorVM.applyRecipe` 一致 | 已修 |
| 4 [中] | 批量片门裁切与编辑器不一致（8bit 裁两次，16bit 一律居中） | 新增 `model/gateCrop.ets#planGateCrop()`，规则照 `prepareBorderFrame` 单窗分支；`runOne()` 的临时 frame/geometry 只放局部变量，不写回项目 | 已修 |
| 5 [中] | 「预览画质」被放大到 3400 | 新增 `batchExportEdges()`：预览档不放大、长边压到 1600；完整档保持 3400（`doc/05-开发文档/135 §7.4` 确认有意）。`exportService.ets` 未改 | 已修 |
| 8 [中] | 预览缓存二级回退把旧图当正式缓存 | 旧图只当占位（`result.stale = true`），照常入队重渲，新图回调后删旧文件；重渲失败保留占位；内存命中也核对正文指纹 | 已修 |
| 10b [中] | UI 线程同步 `engineStatus()` 拿 `g_mu` | 新增 `engineStatusAsync()`（taskpool），批量、配方预览、市场预览三处改用 | 已修 |
| 12a [低] | `DiagnosticsPage` 读文件抛错泄漏 fd | `try { await fs.read } finally { closeSync }` | 已修 |
| 13 [低] | 「我的配方」卡片先加载不存在的随包封面再回退，闪一下 | 新增 `hasBundledCover()`，只有官方配方走 `cover` | 已修 |
| 14b [低] | `PresetSheet.ets` 新增色值字面量 | 圆钮改 `glassBlur/GLASS_FILL/glassBorder*('roundBtn')`，角标底色改 `DARK.overlay` | 已修 |
| 15 [存疑] | 批量把存盘的 C/M/Y 中性值原样下发 | **属实**。新增 `sessionPrintJson()`：没手调不发中性键，手调只发与引擎值不同的键，回包后按 `reconcileNeutral` 语义补发；配方预览同样改用 | 已修 |
| 追加 | 调用点改 `await ensureResourcesAsync` | `batchExport`、`presetPreviewService`、`marketPreviewService`、`DiagnosticsPage` 两处 async 调用、`sampleMatrixService`、`storageService` 已换 | 已修，一处保留 |

核实时额外发现并一起修掉：

- 项 4：旧批量把「长边/短边」比例当宽/高传给裁切，竖幅会被裁成横幅片门；容差是 0.5%，编辑器与引擎是 5%；不看几何是否中性。
- 项 8：市场预览只做前缀匹配，`kodak_portra_800` 会捡到 `kodak_portra_800_push1` 的图，已改用 `pickMarketPreview()`。

**项 4 有一处有意与编辑器不同**：用户裁切不是片门形状时，编辑器会被引擎拒渲染；批量改为按原框中心收成片门，并在结果清单注明「项目里的裁切未改」。

追加项保留同步的一处：`DiagnosticsPage.spvCount()`，同步函数，被同步的 `fillEnv()` / `refresh()` 调用，改 async 要连带改整条刷新链。

## 验收数值

| 门禁 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | exit=0，`ok` 行 867（改动前基线 775） |
| `batchPresetFixes.test.mjs` 单跑 | `45 passed, 0 failed` |
| `check-ui-compliance.py` | `检查 62 处图标 · FAIL 0 · WARN 0 · RESULT: PASS` |
| `check-invisibles.py .` | exit=0 |
| `check-fr-table.py` | `检查 217 个引用，问题 0 个` |
| hvigor（`build-hap.sh --app --name LATENT-v0.55.0-ycheck-arm64`，debug） | exit=0，`ArkTS:ERROR` 0 条，`verify-app success`，HAP 内 .spv 45/45 |
| `verify-release.sh --submit` | **未跑**（留给收口） |

- 色值字面量：`PresetSheet.ets` 4 → 3（剩下 3 处 `'#E06C6C'` 是 HEAD 既有）；`S2Editor.ets` 仍为 77（未动）。
- 编译产物 `engine-ohos/dist/LATENT-v0.55.0-ycheck-arm64-sign.hap`（debug，29183467 B，sha256 `b971270c…251a4dc1`）仅用于编译验证。
- 编译时重置/编辑器修复代理仍在改文件，收口前需对最终工作区重编一次。

## 需跟进与待决

1. **x86_64 打包会把旧 SPIR-V 同步进 rawfile**：`run.sh` 中途在 `v0550.test.mjs` 失败过一次（`6260 !== 7838`），原因是并行代理跑了 `--abi x86_64` 打包，`rawfile/spk/vulkan` 里 `spk_local_mask_apply.spv`、`spk_geometry_resample_df.spv` 被换成 x86_64 版；之后 arm64 编译同步回来，复跑 exit=0。**收口前必须确认最后一次同步是 arm64，并回读 HAP 内 `.spv` 哈希。**
2. `EditorVM.prepareBorderFrame` 后续应改为调用 `planGateCrop()`，目前是两份等价实现。
3. 同步持锁/同步写盘的残留：`DiagnosticsPage.refresh()` 的 `engineStatus()` / `memoryReport()`；`sampleMatrixService.engineReady()` 的 `engineStatus()`；`EditorVM.ets` boot 的 `ensureResources`（已交重置/编辑器代理）。
4. **越界改动一处**：`services/engineService.ets` 只追加了 `engineStatusTask` / `engineStatusAsync` 两个函数，未动既有代码。
5. `PresetPreviewResult.stale` 是新增可选字段，现有 UI 不识别也能正常显示（会收到两次回调，第二次是新图）。
6. `batchExport.ets` 里 `NEUTRAL_GEOMETRY` 的 import 已无引用，未清。
7. 改了一条既有断言：`round2Fixes.test.mjs` 的 A10 随 `keepSourceFields` 更新。
8. FR 对照表、路线图版本行、`design/` 差异说明未做，留给收口。

## 真机待补

1. 项 3：带 EXIF 的照片批量套配方后，`recipe.json` 仍有 `sourceExif/sourceUri`，导出 JPEG 的相机信息在。
2. 项 4：竖幅 8bit、16bit、带用户裁切各导一张，核对 `gate id=… kind=…` 日志和成片比例，确认项目里的裁切没变。
3. 项 5：预览档成片长边 ≤1600，完整档 3400。
4. 项 8：改配方正文后卡片先显旧图再换新图，旧缓存文件被删。
5. 项 15：同一项目编辑器导出与批量导出的像素差（色彩一致性目前没有实测）。
6. 项 10b：release 包下首页预热期间打开批量和市场不卡。
7. 项 14b：圆钮和角标的观感（底色换成了 glass 档，未截图比对）。

## 改动文件

- 新增：`model/gateCrop.ets`、`model/recipeSource.ets`、`model/previewCache.ets`、`engine-ohos/tests/arkts/batchPresetFixes.test.mjs`
- 修改：`model/preset.ets`（`applyPlan`）、`model/batchMath.ets`（`batchExportEdges`、`sessionPrintJson`）、`services/projectStore.ets`（`saveRecipe`）、`services/batchExport.ets`（`ensureEngine`、`runOne`、`fullDelta`）、`services/presetPreviewService.ets`、`services/marketPreviewService.ets`、`services/sampleMatrixService.ets`、`services/storageService.ets`、`services/engineService.ets`（追加两函数）、`pages/DiagnosticsPage.ets`、`pages/S7Market.ets`、`components/PresetSheet.ets`、`engine-ohos/tests/arkts/run.sh`、`engine-ohos/tests/arkts/round2Fixes.test.mjs`
- 未改：`services/exportService.ets`、`components/BatchSheet.ets`、`pages/S2Editor.ets`
