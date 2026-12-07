# v0.59.36 认知成本治理第四批验收报告（抽离 `CanvasStage` 与 `EditorVM` 导出管线）

- **日期**：2026-11-26
- **目标**：继续按“绞杀者模式”拆解全仓最大的两个巨石文件 `pages/S2Editor.ets`（8,203 行）与 `viewmodels/EditorVM.ets`（6,321 行），将各自职责独立的高聚孤岛抽离成单独模块，保持对外 API 兼容与 `check-ui-compliance.py` 全覆盖（全程未碰 `app/AppScope/app.json5`）。

---

## 一、现象与根因

1. **`pages/S2Editor.ets` 内嵌独立组件 `CanvasStage`（~446 行）**：
   - 画布缩放/含边框矩形对齐、分屏线位置单一真源、拖拽与长按对比手势状态机以及 8 处照片叠加层的色值字面量全部混在主页面文件顶部，导致 `S2Editor.ets` 体积膨胀且色值字面量计数偏高。
2. **`viewmodels/EditorVM.ets` 内嵌 5 条导出与按需分享管线（~750+ 行）**：
   - JPEG 导出（含 4:4:4 / EXIF / ICC / 水印 / 参数卡）、线性 DNG 导出、16-bit DI TIFF 导出、3D LUT `.cube` 导出以及分享预热与取消状态机全部写在 `EditorVM` 类内部，与调色参数编辑职责高度混杂。

---

## 二、改法

1. **抽离画布组件 `app/entry/src/main/ets/components/CanvasStage.ets`（485 行）**：
   - 使用 `@ComponentV2 export struct CanvasStage`，完整保留所有 `@Param` / `@Event` / `@Local` / `@Monitor`、`developingOverlay()`、`splitX()`、边框 `pictureRect` 对齐与手势状态机，以及仅画布使用的 `SPLIT_*` / `COMPARE_HOLD_MS` 常量。
   - `components/` 目录已在 `check-ui-compliance.py` 扫描白名单中，合规检查无缝覆盖。
   - `pages/S2Editor.ets`：**8,203 → 7,729 行（-474 行）**；色值字面量行数（`#[0-9A-Fa-f]{6}|rgba\(`）：**21 → 13（严格下降 8 处）**。
2. **抽离导出协调器 `app/entry/src/main/ets/viewmodels/editorExportCoordinator.ets`（904 行）**：
   - 定义严格类型接口 `ExportHost` 与 `EditorExportCoordinator` 类，整体承接 5 条导出/分享管线及内部锁状态（`exportTimer`/`exportSeq`/`inflightJob`/`jobInFlight`/`prepShareBusy`）。
   - `viewmodels/EditorVM.ets`：**6,321 → 5,591 行（-730 行）**，100% 保留全部公开 `@Trace` 字段、类型与方法名作为薄委托，`ExportPanel.ets` / `S2Editor.ets` 无需改动。
3. **同步源码断言测试与 FR 对照表**：
   - 更新 `auditFixes.test.mjs`、`pictureRect.test.mjs`、`share.test.mjs`、`export_di.test.mjs`、`round2Fixes.test.mjs` 中指向新模块的接线断言（语义零削弱）。
   - 更新 `doc/05-开发文档/45-FR实现对照表.md` 中 `FR-44`、`FR-45`、`FR-46`、`FR-151` 为 `components/CanvasStage.ets` 准确路径/行号。

---

## 三、验收数值

| 验收项 | 命令 | 结果 |
|---|---|---|
| ArkTS Node 单测全集 | `bash engine-ohos/tests/arkts/run.sh` | **全量 PASS（exit 0）**：`auditFixes` 21/21、`pictureRect` 12/12、`share` 14/14、`export_di` 3/3、`round2Fixes` 33/33、`v0541` 17/17、`v0550` 18/18、`leftover` 28/28、`curveParity` 8/8、`engineDelta` 12/12 |
| 不可见字符门禁 | `python engine-ohos/scripts/check-invisibles.py .` | **PASS**（没有不可见字符） |
| FR 对照表门禁 | `python engine-ohos/scripts/check-fr-table.py` | **PASS**（0 个问题） |
| UI 合规门禁 | `python engine-ohos/scripts/check-ui-compliance.py` | **PASS**（扫描 132 个 `.ets`，检查 67 处图标 · FAIL 0 · WARN 0 · 12 组徽标环 PASS） |
| `S2Editor.ets` 色值字面量 | `grep -cE "#[0-9A-Fa-f]{6}\|rgba\(" pages/S2Editor.ets` | **21 → 13**（只减不增） |
| hvigor 真编译 | `bash engine-ohos/scripts/build-hap.sh --app --no-sign` | **exit 0**；`hvigor BUILD SUCCESSFUL in 8 s 586 ms`；HAP 内 `.spv` **45/45**；产出 `dist/LATENT-v0.59.36-arm64-unsigned.hap`（sha256 `42bb4d7c`） |
| `app.json5` | `git diff app/AppScope/app.json5` | **0 行改动** |
