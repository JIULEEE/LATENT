# 报告 · v0.51.0 文档回填（docs-051）

> 任务：按 v0.51.0 系列 8 份验收报告回填 `doc/`，不改代码、不构建、不动 `qa_tmp/` 既有证据。
> 本轮环境：`hdc list targets` 为空（设备掉线），所有新写的真机判据均为「待验 / 未测」，未用单测冒充真机。
> 全部数字取自 `qa_tmp/report-local-adjust-engine.md`、`report-local-adjust-ui.md`、`report-market-presets.md`、`report-save-picker.md`、`report-export-share.md`、`report-sample-entry.md`、`report-tour.md`、`report-guide-revamp.md`、`report-v0510-build.md` 原文；不可得项写「未测」。

## 1 `doc/05-开发文档/45-FR实现对照表.md`（496 → 523 行，+27）

### 改了什么

| 位置 | 改动 |
|---|---|
| `FR-119` 行（第 300 行） | 标题「说明 **92** 条」→「说明 **126 条 / 8 组**」；补「63 → 92 → 126（+34，删除 4 条已下线项、改名 20+ 处）」；写死 8 组条数 `24/5/4/2/18/48/15/10`；「7 个分组标题」→「8 个分组标题（v0.51.0 起）」；证据列追加 v0.51.0 改版审计（8 组 / 126 条 / 126 图，命名不一致 0、提到已删功能 0、count 不符 0） |
| `FR-171` 行（局部调整） | 真机列 `⬜ 未上真机（UI 未接）` → `🟡 代码完成·真机待验`；补 UI 接线：前期第 6 类「局部」9 chip、`model/localAdjust.ets#localValueText` / `#normalizeLocalAdjust`、`pages/S2Editor.ets#localShapePanel`、撤销层 `local`；遗留改「Metal 无 kernel、图上拖拽/蒙版可视化未做」 |
| `FR-172` 行（市场配方浏览） | `⬜ 未上真机/模拟器（本轮不构建发布包…）` → `🟡 代码完成·真机待验（v0.51.0 已出包 25,385,723 B `552dabf5`…）`；四页签/缩略图/详情弹层仍列待真机 bounds |
| `FR-173` 行（配方导入导出） | 同上改 `🟡`，保留 picker 与分享面板待验 |
| 「真机待验汇总」末尾（第 372 行起） | 新增小节 `## v0.51.0 追加待验（7 项，2026-11-09，设备掉线未验）`：7 行表（局部调整 / 市场配方浏览 / 配方导入导出 / 导出保存位置 / 导出分享 / 示例入口 / 新手教程），每行给对应 FR + 离线证据 + 「**未测**（设备掉线未验）」 |
| 文末（第 514 行起） | 新增 `## v0.51.0 追加（FR-174 ~ FR-177）` 4 行：FR-174 导出保存位置、FR-175 导出分享、FR-176 示例照片入口、FR-177 新手教程；每行含需求 / 实现位置 / 离线证据 / 真机 `🟡` |

### 验收数值
- `python engine-ohos/scripts/check-fr-table.py` → **检查 198 个引用，问题 0 个**（改前 187；新增 11 个引用全部命中真实文件与函数）。
- `python engine-ohos/scripts/check-invisibles.py .` → 无不可见字符。
- 交叉核对：`services/saveDialog.ets#requestSaveUris` / `#saveToUserLocation` / `#saveManyToUserLocation` / `#copyFileToUri`、`model/saveOutcome.ets#decideSaveOutcome` / `#decideManySaveOutcome`、`viewmodels/EditorVM.ets#prepareShareJpeg`、`model/exportPolicy.ets#shouldPrepareShare` / `#shareActionLabel`、`services/bundledSample.ets#stageBundledSample`、`pages/S1Home.ets#openBundledSample`、`pages/S2Editor.ets#loadBundledSampleFromEditor`、`services/tour.ets#tourSeen` / `#setTourSeen` / `#resetTour`、`model/tourGeometry.ets#capsuleRect` / `#maskRects` / `#bubbleRect`、`components/TourOverlay.ets#tourOverlayBuilder`、`model/localAdjust.ets#localValueText` 均在源码中实际存在。

## 2 `doc/05-开发文档/11-真机测试清单.md`（875 → 946 行，+71）

### 改了什么
- 新增 **`## §15.48 v0.51.0 待验清单（27 条，2026-11-09）`**（第 877 行起），含包信息行、`qa_tmp/acc051/` 证据落盘约定、7 个分批表（列：`# / 待验项 / 步骤 / 判据 / 证据要求`）：
  - **A. 局部调整 6 条**：A1 入口与 9 chip、A2 热区 ≥44×44vp、A3 中性 sha256 相同（`375f9f3a…`）、A4 线性 +1EV maxdiff 0、A5 径向范围/羽化、A6 性能与持久化（+2.7ms 量级）。
  - **B. 市场配方 6 条**：B1 四页签、B2 官方 7 条、B3 缩略图真实渲染、B4 详情 8 项摘要 + 返回钮 44vp、B5 套用/加入我的、B6 隐藏「配置」+ 长按菜单。
  - **C. 保存位置 4 条**：C1 单张 picker、C2 取消不写、C3 批量一次 picker、C4 批量部分失败整批报错。
  - **D. 分享 4 条**：D1 未导出直接分享、D2 `cacheDir/share/latent_share_<ms>.jpg`、D3 导出后再分享、D4 取消/失败日志。
  - **E. 示例入口 2 条**、**F. 新手教程 3 条**（6 步 / 只弹一次 / 跳过与重播）、**G. 使用指南 2 条**（126 条 8 组 / chip 两行 88vp）。
  - 表末「小计：A6 + B6 + C4 + D4 + E2 + F3 + G2 = **27 条**，当前 0 条实测」。
- **编号纠偏（需上级知悉）**：任务书要求「§15.43」，但本文件 §15.43 早已是 v0.47.5「诊断页补全与 RAW 尺寸（6 条）」；按本文件既有惯例（§15.47 同样因撞号顺延）改为 **§15.48**，并在节首用引用块写明原因。若必须叫 §15.43，需要先给旧节重编号。

### 验收
- 条数逐表可数：6+6+4+4+2+3+2 = 27；每行都有「步骤 / 判据 / 证据要求」三列，无空列。
- 全部判据均带可测数值（bounds / sha256 / maxdiff / ms / 调用次数），未写「应无问题」类措辞。

## 3 `doc/00-项目总览与路线图.md`（293 → 309 行，+16）

### 改了什么
- **版本行未改**：文件第 3 行已经是准确的 `v0.51.0（2026-11-09）`（含 552dabf5 / 45 个 SPIR-V / 门禁数字），本轮核对与 `report-v0510-build.md` 一致；`engine-ohos/dist` 无 v0.52 产物，故不写 0.52.0。
- 新增 **`### 4.3 已交付功能族（v0.51.0 口径）`**（第 183 行，位于 §4.2 路线图表之后、`## 5` 之前）：7 行表，其中 **「局部调整 MVP」标记 ✅ 已交付（真机待验）**、**「配方库」标记 ✅ 已交付（真机待验，v0.48.0 → v0.51.0）**，另列导出保存位置 / 导出分享 / 示例入口 / 新手教程 / 使用指南改版；末尾指向 `151-v0.51-功能族总览.md` 与 `11-真机测试清单.md` §15.48。

### 验收
- 标题层级正确（§4.3 在 §4 内，§5 紧随其后，无跳级）；表格 7 行 × 4 列完整。

## 4 `doc/05-开发文档/145-上架审核问题台账.md`（37 → 42 行，+5）

### 改了什么
- §1 汇总：`已修待验 2 → 6`、`处理中 3 → 0`、`合计 8 → 9`，并加一句收口口径（9 条全部有对应改动，无「处理中」）。
- **AP-005 挖孔**：处理批次 `未排期` → `v0.50.0 挖孔避让`（`cutoutInset()` 只读 `TYPE_CUTOUT`、11 个 HDS 页 `.padding({top:cutoutShift()})`、S2Editor `topInset()`），状态 `处理中` → **已修待验**。
- **AP-006 导出失败**：批次追加 v0.50.0 导出可诊断化（17 个失败分支 toast + `reason/code/target` 日志 + 相册→应用目录兜底）。
- **AP-007 隐私托管**：`未排期` → `v0.50.0 删除自建首启隐私弹窗、隐私只由 AGC 托管`，`处理中` → **已修待验**。
- **AP-008 非图库导出保存位置**：`未排期` → `v0.51.0`（`saveDialog` 统一出口 / `saveOutcome` 三态 / 批量一次 picker / 取消不回退），`处理中` → **已修待验**，证据补 `files/exports` **0 命中**、`saveOutcome.test.mjs 7/7`、`report-save-picker.md`。
- **AP-009 新增（分享缺失）**：`prepareShareJpeg()` 按需生成 `cacheDir/share/latent_share_<ms>.jpg`、`shouldPrepareShare` / `shareActionLabel`、按钮始终可用；证据 `share.test.mjs 7 passed`、ui-compliance 55 处 FAIL 0；状态 **已修待验**。
- §3 提审前检查项补 AP-009 一条 + 「台账收口」一条（要求逐条补真机数值后再升级为「已修已验证」）。

### 验收
- 台账表 9 行，编号 AP-001…AP-009 连续无重复；汇总 3 + 6 + 0 = 9 与表一致；表末已有「已全部有对应改动，待真机复验」语义（§1 收口句 + §3 收口项）。

## 5 `doc/05-开发文档/151-v0.51-功能族总览.md`（新建，114 行）

### 内容结构
- §0 一页速查表：7 个功能族 ×（入口 / 解决什么问题 / 状态）。
- §1–§7 每族一节，统一「入口 → 解决什么问题 → 已知限制」，供上架与客服直接引用：
  1. 局部调整（9 chip、EV ±3/步进 0.05、线性+径向、单区域、无拖拽/蒙版、仅 Vulkan、颗粒需关）；
  2. 市场配方浏览（第 4 页签、7 官方只读、320px 引擎缩略图、市场侧套用为半自动）；
  3. 配方导入导出（`.latentpreset`、重名 `(1)`、坏文件中文原因、无自写文件协议）；
  4. 导出保存位置（`DocumentViewPicker.save`、批量一次 picker、取消不回退、旧 `filesDir/exports` 不迁移）；
  5. 导出分享（始终可用、按需 preview 档、`cacheDir/share` 不主动淘汰、首页仍须先导出）；
  6. 示例照片入口（3 入口、文件名区分、CC0 Sam Ferrara）；
  7. 新手教程（6 步 / 2 真高亮 4 气泡、`latent_tour`、返回键不拦）。
- 附录：使用指南改版 114 条/7 组 → 126 条/8 组（不算新功能族）。

### 验收
- 每节都明确写「真机未验」，无把离线证据说成真机结论的句子；限制项均来自报告原文（Metal 无 kernel、径向半对角线归一化、官方只读、缩略图首屏数秒、分享 preview 档等）。

## 6 仍标「未测」的项

- **本批 7 个功能族全部真机未测**（设备掉线，`hdc list targets` 为空）：局部调整 6 项、市场配方 6 项、保存位置 4 项、分享 4 项、示例入口 2 项、教程 3 项、指南 2 项，合计 27 条。
- 145 台账中 AP-001…AP-009 的**真机证据全部未测**（`dumpLayout` bounds、picker 实际路径、分享面板、首启隐私单弹、两台折叠/挖孔机型）。
- FR 表 FR-171…FR-177 的「真机」列均为 `🟡`，未升级为已验证。
- 无法从报告取得、按约束写「未测」的：真机分享接收方落盘大小、`cacheDir/share` 实际增长量、Finder/文件管理器对 `.latentpreset` 的 MIME 识别。

## 7 证据引用

- 局部调整：`qa_tmp/report-local-adjust-engine.md`、`qa_tmp/report-local-adjust-ui.md`、`qa_tmp/report-v0510-build.md`
- 市场与配方：`qa_tmp/report-market-presets.md`
- 保存位置：`qa_tmp/report-save-picker.md`；分享：`qa_tmp/report-export-share.md`
- 示例入口：`qa_tmp/report-sample-entry.md`；教程：`qa_tmp/report-tour.md`
- 说明页改版：`qa_tmp/report-guide-revamp.md`
- 门禁回读：`check-fr-table.py`（198 引用 / 0 问题）、`check-invisibles.py`（0）

---

- 五个文件是否都更新：**是**（45-FR 523 行 / 11-真机 946 行 / 00 总览 309 行 / 145 台账 42 行 / 151 新建 114 行）。
- §15.43/§15.48 条数：**27 条**（因 §15.43 已被 v0.47.5 占用，编号顺延为 **§15.48**）。
- 145 台账新增：**1 条**（AP-009 分享缺失），另有 AP-005/006/007/008 四条改批次与状态，合计 8 → 9 条。
- FR 改了哪几个：**FR-119（92→126 条/8 组）、FR-171、FR-172、FR-173（状态回填）+ 新增 FR-174/175/176/177**。
- 遗留：27 条真机待验全部「未测」（设备掉线）；旧 §15.43 编号未动；`filesDir/exports` 历史文件未做迁移；`cacheDir/share` 无淘汰策略。
