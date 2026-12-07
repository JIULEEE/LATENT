# v0.59.36 认知成本治理第三批验收报告（绞杀者模式抽离纯业务孤岛）

- **日期**：2026-11-26
- **目标**：按“绞杀者模式（零路径破坏、不触碰响应式核心）”将 `pages/DiagnosticsPage.ets` 的引擎 14 步探针执行器与 `pages/S1Home.ets` 的图片导入管线分别抽离至独立服务层（全程未触碰 `app/AppScope/app.json5`、`pages/S2Editor.ets`、`viewmodels/EditorVM.ets`）。

---

## 一、现象与根因

1. **`pages/DiagnosticsPage.ets`（1,464 行）页面层塞入完整探针测试套件**：
   - 原本在 UI `struct` 内直接调 `fs.openSync`、`image.createImageSource`、`rawFileContentSync`、`initEngine`、`openSession`、`renderSession`、`solveSession`、`regradeSession`、`measureSceneLatitude`、`renderDigitalIntermediate`、`encodeJpeg444Native`、`memoryReportAsync` 等 14 步引擎自检逻辑，UI 与引擎调用链高度混杂。
2. **`pages/S1Home.ets`（3,102 行）页面层塞入完整图片导入管线**：
   - 原本在首页 UI `struct` 内直接混写文件暂存 `stageIncoming`、像素预算/75% 降采样门禁、RAW/TIFF/常规图解码落盘与建项目、外部「分享/打开方式」接管等 ~540+ 行纯导入业务逻辑。

---

## 二、改法

1. **抽离诊断探针执行器 `app/entry/src/main/ets/services/diagnosticsRunner.ets`（649 行）**：
   - 将 URI/样张解码、四块诊断流水线（图像/会话/渲染/内存快照）、14 步探针自检（stage 1–14 + `latent.log` 落盘）整体迁入 `services/diagnosticsRunner.ets`，采用严格 ArkTS 接口，无 `any`。
   - `pages/DiagnosticsPage.ets` 从 **1,464 行降至 1,065 行（-399 行）**，100% 保留 `@Entry`、`pageTransition()`、全部 UI 布局与既有入口委托方法名。
2. **抽离首页导入管线 `app/entry/src/main/ets/services/importPipeline.ets`（803 行）**：
   - 将临时文件暂存、像素预算门禁与降采样、RAW/TIFF/常规图解码落盘、建项目及外部打开方式接管抽离为纯业务服务（不依赖 ArkUI 组件树与主题 token）。
   - `pages/S1Home.ets` 从 **3,102 行降至 2,562 行（-540 行）**，保留全部 FR 表引用的入口薄委托方法与 UI 交互行为，无新增色值字面量。
3. **同步源码断言测试与 FR 对照表**：
   - 更新 `homeImportFixes.test.mjs`、`resetDefault.test.mjs`、`leftover.test.mjs`、`batchPresetFixes.test.mjs` 中针对旧内联位置的源码字符串断言，改为严格校验页面 → 新服务层接线。
   - 更新 `doc/05-开发文档/45-FR实现对照表.md` 中 `FR-61`（`DiagnosticsPage.ets:926`）与 `FR-221`（`diagnosticsRunner.ets:577`）。

---

## 三、验收数值

| 验收项 | 命令 | 结果 |
|---|---|---|
| ArkTS Node 单测全集 | `bash engine-ohos/tests/arkts/run.sh` | **全量 PASS（exit 0）**：`diagRefresh` 13/13、`probeText` 8/8、`homeImportFixes` 26/26、`leftover` 28/28、`batchPresetFixes` 45/45、`resetDefault` 25/25、`errorText` 84/84、`round2Fixes` 33/33、`v0541` 17/17、`engineDelta` 12/12 |
| 不可见字符门禁 | `python engine-ohos/scripts/check-invisibles.py .` | **PASS**（没有不可见字符） |
| FR 对照表门禁 | `python engine-ohos/scripts/check-fr-table.py` | **PASS**（796 个引用，0 个问题） |
| UI 合规门禁 | `python engine-ohos/scripts/check-ui-compliance.py` | **PASS**（扫描 130 个 `.ets`，检查 67 处图标 · FAIL 0 · WARN 0 · 12 组徽标环 PASS） |
| hvigor 真编译 | `bash engine-ohos/scripts/build-hap.sh --app --no-sign` | **exit 0**；`hvigor BUILD SUCCESSFUL in 6 s 845 ms`；HAP 内 `.spv` **45/45**；产出 `dist/LATENT-v0.59.36-arm64-unsigned.hap`（sha256 `a017e0a4`） |
| `S2Editor.ets` / `EditorVM.ets` / `app.json5` | `git diff --stat` | 本批均 **0 行改动** |
