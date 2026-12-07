# v0.59.36 · Cognitive Load Batch 7 集成与离线验收报告

> 版本：`0.59.36`（`versionCode: 5936`，`app/AppScope/app.json5` 与 `app/build-profile.json5` 本轮未修改，`git diff` 为空）  
> 范围：Batch 7 模块拆分集成、`.test.mjs` 接线更新、`45-FR实现对照表.md` 同步、离线门禁与 Release 构建验证（真机回归另附于后）。

---

## 1. 改动摘要与行数对照

### 1.1 本轮集成修改文件

1. **单测同步（委托 `viewmodels/editorGeoPreviewWorker.ets`）**：
   - [resetDefault.test.mjs](file:///D:/12423/Documents/project/SpektraLab-oh/engine-ohos/tests/arkts/resetDefault.test.mjs)：新增 `GEO_WORKER = code(read('viewmodels/editorGeoPreviewWorker.ets'))`，校验 `EditorVM.ets` 将 `geoSourceKeyOf` / `buildGeoSource` / `adoptPrepared` 分别委托给 `this.geoPreview`（`clearKey()`），并在 `GEO_WORKER` 内断言 `const src = this.host.getPrepared()`、`p${this.host.getPreparedGen()}|`、`this.geoSourceKey = builtKey` 与 `this.geoSourceKey = ''`。
   - [perspective.test.mjs](file:///D:/12423/Documents/project/SpektraLab-oh/engine-ohos/tests/arkts/perspective.test.mjs)：新增 `GEO_WORKER`，校验 `EditorVM.ets` 委托至 `this.geoPreview`，并在 `GEO_WORKER` 内断言 `const c = effectiveCrop(g);` 与 `sourceCropFor(geom.quarterTurns, effectiveCrop(geom), geom.flipH, geom.flipV)`。
2. **FR 实现对照表同步（[45-FR实现对照表.md](file:///D:/12423/Documents/project/SpektraLab-oh/doc/05-%E5%BC%80%E5%8F%91%E6%96%87%E6%A1%A3/45-FR%E5%AE%9E%E7%8E%B0%E5%AF%B9%E7%85%A7%E8%A1%A8.md)）**：
   - `FR-15`：`pages/S2Editor.ets#runDIExport` → `components/ExportOverlayPanel.ets#runDIExport`
   - `FR-42`：`pages/S2Editor.ets#runExportMode` → `components/ExportOverlayPanel.ets#runExportMode`
   - `FR-88`：`pages/S7Market.ets#compareStrip` / `#previewAspect` → `components/MarketDetailOverlay.ets#compareStrip` / `#previewAspect`、`model/marketModel.ets#previewAspectOf`
   - `FR-93`：`pages/S7Market.ets#compareStrip` / `#comparePane` / `#previewAspect` → `components/MarketDetailOverlay.ets#compareStrip` / `#comparePane` / `#previewAspect`
   - `FR-144`：`pages/S7Market.ets:802,1514` → `pages/S7Market.ets:76-83,619,1003`、`components/MarketDetailOverlay.ets:348`、`components/MarketPresetView.ets:792,1042,1110`
   - `FR-165`：`pages/S7Market.ets#compareMaxH` → `components/MarketDetailOverlay.ets#compareMaxH`、`model/marketModel.ets#calcCompareMaxH`
   - `FR-198`：`pages/S2Editor.ets#exportOverlay/#cancelExportNow/#runExportMode/#onBackPress` → `pages/S2Editor.ets#exportOverlay/#onBackPress`、`components/ExportOverlayPanel.ets#cancelExportNow/#runExportMode`
   - `FR-236`：`pages/S7Market.ets#presetSections` → `components/MarketPresetView.ets#presetSections`、`model/marketModel.ets#filterPresetSections`

### 1.2 主要拆分文件行数前后对比（`HEAD` → 当前工作区）

| 文件 | 拆前行数 (`HEAD`) | 拆后行数 | 变化 |
|---|---:|---:|---:|
| `app/entry/src/main/ets/pages/S2Editor.ets` | 8203 | 6440 | -1763 |
| `app/entry/src/main/ets/pages/S7Market.ets` | 3140 | 1031 | -2109 |
| `app/entry/src/main/ets/viewmodels/EditorVM.ets` | 6321 | 5144 | -1177 |
| `app/entry/src/main/ets/services/exportService.ets` | 1734 | 56 | -1678 |
| `app/entry/src/main/ets/pages/DiagnosticsPage.ets` | 1464 | 1066 | -398 |
| `app/entry/src/main/ets/services/imageService.ets` | 1192 | 1177 | -15 |
| `app/entry/src/main/ets/pages/S6Settings.ets` | 1105 | 1106 | +1 |

新增模块行数：
- 组件：`ExportOverlayPanel.ets` (529)、`FullscreenViewer.ets` (393)、`ImprintSheet.ets` (632)、`MarketConfigList.ets` (368)、`MarketDetailOverlay.ets` (361)、`MarketPresetView.ets` (1132)
- 模型：`appKeys.ets` (122)、`marketModel.ets` (394)
- 服务：`marketPresetOps.ets` (99)、`previewBase.ets` (399)、`settingsService.ets` (223)、`diagnosticsRunner.ets` (649)、`services/export/` 6 文件（`exportCommon.ets` 395、`galleryAssets.ets` 215、`jpegCodec.ets` 319、`jpegExporter.ets` 404、`lutExporter.ets` 94、`tiffDngExporter.ets` 346）
- ViewModel 协作者：`editorExportCoordinator.ets` (905)、`editorGeoPreviewWorker.ets` (203)、`editorHistogramWorker.ets` (215)、`editorHistoryStore.ets` (330)

### 1.3 `S2Editor.ets` 色值字面量计数（AGENTS §5.6）

- 命令：`grep -cE "#[0-9A-Fa-f]{6}|rgba\(" app/entry/src/main/ets/pages/S2Editor.ets`
- 结果：**18 → 10**（净减少 8 处，无新增字面量）。

---

## 2. 离线门禁与 Release 构建实测输出

> 构建前已执行 `bash engine-ohos/scripts/wait-no-build.sh`（退出码 0）。  
> 配置文件防篡改检查：`git diff app/AppScope/app.json5 app/build-profile.json5` 输出为空（0 字节）。

| 检查项 | 命令 | 实测结果 |
|---|---|---|
| ArkTS Node 单测全套 | `bash engine-ohos/tests/arkts/run.sh` | **60 项脚本全部退出 0**（含 `resetDefault.test.mjs` 25 passed、`perspective.test.mjs` 35 passed / 0 failed、`marketModel.test.mjs` 6 passed / 0 failed、`appKeys.test.mjs` 5 passed） |
| 不可见字符检查 | `python engine-ohos/scripts/check-invisibles.py .` | `没有不可见字符`（EXIT 0） |
| FR 对照表检查 | `python engine-ohos/scripts/check-fr-table.py` | `检查 810 个引用，问题 0 个`（EXIT 0） |
| UI 合规静态自检 | `python engine-ohos/scripts/check-ui-compliance.py` | `扫描 151 个 .ets · 检查 67 处图标 · FAIL 0 · WARN 0 · RESULT: PASS`（EXIT 0） |
| Release 全量构建 + 提审校验 | `bash engine-ohos/scripts/build-app-release.sh` | `SPIR-V: rawfile 45 / 构建产物 45，不一致 0`；`assembleHap` `BUILD SUCCESSFUL in 11 s 745 ms`；`assembleApp` `BUILD SUCCESSFUL in 2 s 901 ms`；`verify-release.sh --submit` **`RESULT: PASS`** |

### 构建产物与哈希

- HAP：`engine-ohos/dist/LATENT-v0.59.36-arm64-sign.hap`
  - 大小：`26,748,385 B`（`26M`）
  - SHA-256：`073724081868c6343e55099253cfb51a50a692cf69ce14c4db14926d243dc429`
- APP：`engine-ohos/dist/LATENT-v0.59.36.app`
  - 大小：`15M`
  - SHA-256：`faeb31b9ea8f03c3309c098c8c9cea2076a8851a92ca46d2b9406c0718f4115c`

---

## 3. 真机回归（HBN-AL00 · 2NP0224A10015764）

- **调试签名装包**：`engine-ohos/dist/LATENT-v0.59.36-b7-sign.hap`（`30,338,344 B`，sha256 `b812c3aa`，`verify-app success`，`profile 白名单包含当前设备 491DA6214BB9CB85…`），`.spv 45/45`、`liblatent.so` `1,330,904 B`。
- **冷启动与 `appKeys` 跨页水合**：冷启 `S1Home` 正常进入主壳（「潜影」「首页」「市场」「设置」完整可见）。
- **`S7Market` 拆分组件实测**：
  - `MarketDetailOverlay`：点开 `Kodak Portra 400` 出现「原图」「成片」左右对比窗，返回键正常关闭；
  - `MarketConfigList`：进入配置模式显示「完成」「拖动手柄调整顺序 · 勾选框决定是否出现在编辑器」，点「完成」正常退出；
  - `MarketPresetView`：切换「配方 ▾」加载「官方配方 / 我的配方 / 人像」及 `Portra 人像（Portra 400 × Endura Premier）` 卡片，点开详情显示「曝光 1.02×」「加入我的配方」「分享」，返回正常。
- **`S2Editor` 拆分组件与 `EditorGeoPreviewWorker` 实测**：
  - 打开项目后 `LatentEngine` 实测 `render:live 313ms–403ms`（首帧）/ `47ms–96ms`（增量重印）；
  - 分屏切换（`EditorGeoPreviewWorker`）：初始「原图 / 成品」均在场（`True/True`），点分屏钮切至单幅（`False/False`）；
  - `FullscreenViewer`：点画布 `(350, 1041)` 触发 `[MOTION] fullscreen enter start`、`LatentBars: setWindowSystemBarEnable([]) ok`、`navigationIndicator enable=0 ok`，返回键触发 `[MOTION] fullscreen exit start` 与状态栏恢复（`navigationIndicator enable=1 ok`）；
  - `ImprintSheet`（`ImprintDeckPanel` + `ImprintModalSheet`）：前期 › 背印展示「135 · 1:1.5」「6×6 · 1:1.0」「Xpan · 1:2.71」「开关 / 格式 / 位置 / 字号 / 亮度 / 边距」，点「边距 › 设置」弹出全屏背印设置页（「日期背印」「完成」「格式 / 位置 / 边距 / 字号 / 亮度」）；
  - `ExportOverlayPanel`：点顶栏导出钮展开「分享 · 3400 长边」「16bit TIFF（线性，无 ICC）」「DNG（线性，16bit）」「3D LUT（.cube, 33³）」「保存」「分享当前成片」，点击「分享 · 3400 长边」无异常。
- **`hilog` 与临时文件检查**：全过程 `CRASH / CPPCRASH / JSERROR` 计数 **0**（`NO_CRASH_IN_HILOG`）；`qa_tmp/b7_*.json` 已清理；`git diff --stat app/AppScope/app.json5 app/build-profile.json5` 为空。
