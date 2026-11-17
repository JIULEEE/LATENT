# LATENT / 潜影 · 功能盘点（只读审计）

> 根目录：`D:/12423/Documents/project/SpektraLab-oh`
> 时间：2026-11-08
> 口径：只认代码与文档里的实证。`✅` 表示代码存在且调用链闭合，不等于真机验收通过；真机状态另见 §3 的 🟡。
> 版本线索：`app/AppScope/app.json5` 与 `doc/05-开发文档/109-邀测提交清单.md` 停留在 v0.44.2；`doc/05-开发文档/45-FR实现对照表.md` 已写到 FR-165。

---

## §1 已实现并可用

成熟度：高 = 主路径闭合、有离线/构建证据；中 = 功能可用但依赖特定设备/格式或只在模拟器验证；低 = 代码存在但入口弱、仅兜底或未挂载。

### 1.1 导入

| 功能 | 证据（文件:行） | 成熟度 |
|---|---|---|
| 图库/文件选择器导入，支持多选与批量入队 | `app/entry/src/main/ets/pages/S1Home.ets:515`（pickAndCreate）、`:904`（importExternalBatch）；`app/entry/src/main/ets/services/imageService.ets:831`（pickImportUris）、`:875`（loadImportSource） | 高 |
| RAW 导入：DNG / CR2 / NEF / ARW，单张 | `app/entry/src/main/ets/pages/S1Home.ets:1520`（文案「DNG / CR2 / NEF / ARW · 16bit TIFF · 单张」）、`:654`（pickRawDocument）；`app/entry/src/main/ets/services/imageService.ets:485`（probeRaw）、`:499`（prepareRaw） | 中（真机/格式相关） |
| 16bit TIFF 导入与探测 | `app/entry/src/main/ets/services/imageService.ets:367`（probeTiff）、`:445`（prepareTiff）；`S1Home.ets:731`（isTiffUri） | 中 |
| 导入保留原图 / 关闭后按 12MP 处理 | `app/entry/src/main/ets/pages/S6Settings.ets:437`；`app/entry/src/main/ets/services/imageService.ets:102`（openPixelBudget）、`:196`（prepareImage） | 高 |
| 外部分享/其他应用「打开方式」进入并导入 | `app/entry/src/main/ets/services/intentService.ets`（Want 全部图片 uri）；`S1Home.ets:904`（importExternalBatch）、`:885`（consumePendingImage） | 中 |
| 内置样张直接进编辑器 | `app/entry/src/main/ets/pages/AboutDetailPage.ets:399`；`S1Home.ets:885`；`imageService.ets:655`（prepareSample） | 中 |

### 1.2 编辑

| 功能 | 证据（文件:行） | 成熟度 |
|---|---|---|
| 胶片选择（含「无」旁路）与相纸选择 | `app/entry/src/main/ets/viewmodels/EditorVM.ets:1733`（switchFilm）、`:1787`（switchPaper）、`:973`（noFilm）、`:3887`（film_bypass 下发）；`app/entry/src/main/ets/pages/S1Home.ets:1410`（选胶片） | 高 |
| 胶片卡片实时预览（当前照片 × 每胶片，320px 串行） | `app/entry/src/main/ets/services/filmPreviewService.ets`；`EditorVM.ets` 预览 Map 增量补缺 | 中 |
| 印相 10 支滑杆 + 3 个开关 | `app/entry/src/main/ets/model/printParams.ets:85`（PRINT_SPECS：print_exposure、m/y_filter_shift、preflash、contrast_mask 四支、glare、scanner_lens_blur）；`:208`/`:212`/`:217` 分组 | 高 |
| 前期 11 支滑杆 + 4 组开关（颗粒/光晕/耦合/宽容度） | `app/entry/src/main/ets/model/shootParams.ets:94`（SHOOT_SPECS）、`:274`（分组） | 高 |
| 宽容度测量与撤销（measure / undo latitude） | `app/entry/src/main/ets/viewmodels/EditorVM.ets:2424`（measureLatitude）、`:2494`（undoLatitude） | 中 |
| 几何：裁切、旋转、水平/垂直翻转 | `app/entry/src/main/ets/model/geometryParams.ets`（8 个 io.geometry.* 全接）；`EditorVM.ets:2112`（runGeometryCommit）、`:2825`（cropPrepared） | 高 |
| 调色：基础 6 支、LGG 9 支、HSL 8 带 | `app/entry/src/main/ets/model/gradeParams.ets:70`（GRADE_SPECS）、`:371`（LGG_SPECS）、`:1080`（HSL_SPECS）；`EditorVM.ets:2250`（runGradeCommit）、`:2280`（regradeLive） | 高 |
| 边框/片门 10 种 + 日期背印 6 个字段 | `app/entry/src/main/ets/model/frameParams.ets:70`（FRAME_FORMATS 10 种）、`:13`（15 个 FrameKey）；`EditorVM.ets:2644`（runFrameCommit）、`:2776`（prepareBorderFrame） | 中（实验性开关默认关） |
| 分屏原图/成品对比、拖动分割线 | `app/entry/src/main/ets/pages/S2Editor.ets:1801`（splitToggle）、`:1988`（splitBarLeft）、`:1993`（splitBar） | 高 |
| 直方图（RGB 三通道 64 档）+ 图片信息 | `app/entry/src/main/ets/pages/S2Editor.ets:1615`、`:1638` | 高 |
| 全屏查看、双指缩放、双击放大 | `app/entry/src/main/ets/pages/S2Editor.ets:3251`（点按退出）、`:3289`（accessibilityText 全屏查看） | 高 |
| 撤销 / 重做 / 恢复初始 | `app/entry/src/main/ets/viewmodels/EditorVM.ets:2881`（resetToInitial）、`:2890`（undo）、`:2905`（redo） | 高 |
| 编辑配方自动保存、项目级持久化 | `app/entry/src/main/ets/services/projectStore.ets:261`（saveRecipe）、`:292`（savePreview）；`EditorVM.ets:3331`（saveProjectPreview） | 高 |
| 模拟渲染/调试渲染 | `app/entry/src/main/ets/services/debugService.ets`；`EditorVM.ets:1596`（bootMock） | 中 |

### 1.3 导出

| 功能 | 证据（文件:行） | 成熟度 |
|---|---|---|
| 三档 JPEG 导出：分享 3400 长边 / 原尺寸最多 12MP / 高像素 24MP | `app/entry/src/main/ets/pages/S2Editor.ets:4089`（exportModes）、`:4103`（exportTier）；`EditorVM.ets:3038`（exportJpeg） | 高 |
| 保存到相册（含授权窗口内预留资产） | `app/entry/src/main/ets/services/exportService.ets:197`（reserveGalleryAsset）、`:463`（saveImageFileToGallery） | 高 |
| 导出后分享（Share Kit） | `app/entry/src/main/ets/services/shareService.ets:35`（shareImage）；`S1Home.ets:1011`（share） | 高 |
| 参数卡 1080×1350 Canvas 生成、随导出存相册 | `app/entry/src/main/ets/services/cardService.ets:89`（renderCard）、`:264`（saveCardToFd）、`:274`（saveCard）；`S6Settings.ets:704`；`EditorVM.ets:3150`（autoSaveCard） | 高 |
| 16bit TIFF 导出（数字中间片；显示参考/线性两档） | `app/entry/src/main/ets/services/exportService.ets:1113`（exportDiTiff）、`:904`（loadDiTagging）；`EditorVM.ets:3203`（exportDI） | 中 |
| 3D LUT（.cube，33³）导出 | `app/entry/src/main/ets/services/exportService.ets:1231`（exportCube）；`EditorVM.ets:3271`（exportLUT） | 中 |
| sRGB ICC 标签注入（APP2） | `app/entry/src/main/ets/services/exportService.ets`（JpegInspect/ICC 段）；`app/entry/src/main/ets/services/iccService.ets` | 高 |
| 导出格式自检、导出副本保留（调试） | `app/entry/src/main/ets/pages/S6Settings.ets:730`（导出格式自检）、`:749`（保留文件副本） | 中 |

### 1.4 管理

| 功能 | 证据（文件:行） | 成熟度 |
|---|---|---|
| 项目库网格、最多 50 个项目（超限报错不自动删） | `app/entry/src/main/ets/services/projectStore.ets:9`（注释）、`:135`（countProjects）、`:150`（listProjects）、`:172`（createProject） | 高 |
| 项目多选、批量删除、分享、保存到相册 | `app/entry/src/main/ets/pages/S1Home.ets:319`（enterSelect）、`:335`（deleteSelected）、`:1011`（share）、`:1035`（saveToGallery）、`:1058`（removeProject） | 高 |
| 存储清理（缓存/临时/崩溃日志，白名单） | `app/entry/src/main/ets/pages/S8Storage.ets`；`app/entry/src/main/ets/services/storageService.ets:304`（scanTargets）、`:415`（clearTarget）、`:447`（rebuildResources） | 高 |
| 市场目录：胶片/相纸/边框，勾选显隐 + 拖拽排序 | `app/entry/src/main/ets/pages/S7Market.ets`；`app/entry/src/main/ets/services/marketConfig.ets:102`（loadOrder）、`:134`（saveOrder）、`:199`（loadHidden） | 高 |
| 市场详情页真实渲染预览（560px） | `app/entry/src/main/ets/services/marketPreviewService.ets`；`S7Market.ets:1378`（材料详情） | 中 |
| 诊断页：选图真跑解码→会话→渲染，四块信息 + 复制 | `app/entry/src/main/ets/pages/DiagnosticsPage.ets`（1298 行）；`S2Editor.ets:6530`（查看诊断） | 中 |
| 样张矩阵：同图 × 每胶片/相纸/滤镜/边框串行出图 | `app/entry/src/main/ets/pages/SampleMatrixPage.ets`；`app/entry/src/main/ets/services/sampleMatrixService.ets` | 中 |
| 引擎/异常日志导出 | `app/entry/src/main/ets/services/logExportService.ets`；`AboutDetailPage.ets:367`、`:381` | 中 |

### 1.5 设置与说明

| 功能 | 证据（文件:行） | 成熟度 |
|---|---|---|
| 设置页：导入/显示、指南、边框背印、沉浸全屏、触感、导出、存储、关于 | `app/entry/src/main/ets/pages/S6Settings.ets:428`（导入与显示）、`:518`（指南与显示偏好）、`:573`（边框背印）、`:610`（沉浸全屏）、`:637`（触感）、`:669`（导出） | 高 |
| 首启 4 步使用指南 | `app/entry/src/main/ets/pages/OnboardingPage.ets:177`、`:212`、`:224` | 高 |
| 编辑界面说明（分组 chip + Swiper + 图文卡） | `app/entry/src/main/ets/pages/EditorGuidePage.ets`；`app/entry/src/main/ets/model/editorGuide.ets` | 高 |
| 隐私政策页 + AGC 官方隐私弹窗（本地降级） | `app/entry/src/main/ets/pages/PrivacyPage.ets`；`app/entry/src/main/ets/services/privacyService.ets` | 高 |
| 关于页 / 关于详情（版本、许可、致谢、诊断入口） | `app/entry/src/main/ets/pages/AboutPage.ets`；`AboutDetailPage.ets:231`、`:262`、`:301` | 高 |
| 输入色彩空间选择、沉浸全屏、触感反馈 | `S6Settings.ets:363`（输入色彩空间）、`:610`、`:637` | 高 |
| 页面转场（20 处 pageTransition） | `grep -c pageTransition app/entry/src/main/ets/pages/*.ets` = 20 | 中（仅静态存在，真机待验） |

---

## §2 半成品

| 位置 | 现状 | 缺什么 |
|---|---|---|
| `app/entry/src/main/ets/model/frameParams.ets:9-10` | 头注释明确列出 v1 不暴露的 8 个引擎键：`overscan_gate`、`overscan_carrier`、`overscan_pair`、`date_imprint_placement`、`date_imprint_inset_x`、`date_imprint_inset_y`、`date_imprint_text_b`、`date_imprint_data_text` | 引擎已支持，UI 无入口。`S2Editor.ets:6212` 文案也写明「点阵/数据背与 120 片边需开透扫，本版未开放」 |
| `app/entry/src/main/ets/pages/S2Editor.ets:24-25` | 只 `import FilmSheet / PaperSheet`，全文没有 `<FilmSheet(` / `<PaperSheet(` 实例化（`:925` 仅注释提到 PaperSheet） | 两个抽屉组件是遗留代码，实际材料选择走新的 deck/chip 体系；当前无挂载点 |
| `app/entry/src/main/ets/services/handSide.ets` | 握持左右手检测服务存在，v0.32.2 后无 UI 消费方（文件头注释） | 没有页面读取该状态，属于「有逻辑没 UI」 |
| `app/entry/src/main/ets/services/imageService.ets:78` | `TODO(v0.22)`：`BORDER_PIXELS = 12_000_000`（:60-73）是 45MP 边框下唯一还能抬的常量 | 需真机内存数据才能抬高；当前边框/大图导入受 12MP 预算限制 |
| `app/entry/src/main/ets/pages/S6Settings.ets:573` | 「胶片边框与日期背印」总开关 `experimentalUi` 默认关；`:598` 还会显示「当前引擎未启用边框/背印」 | 功能本身在编辑器内已接引擎，但默认不可见，属于实验性开关而非完整交付 |
| `app/entry/src/main/ets/pages/S7Market.ets:1004`、`:351`、`:647` | 「未开放」分支与 `v1.1` 标签仍在；但 `materials.ets` 里实际 `available: false` 为 0（全部 28 支胶片 + 7 张相纸开放，:240/:265 注释也说明全部开放） | 未开放 UI 是给未来材料预留的死分支；当前没有材料真正走它 |
| `engine-ohos/upstream/engine/src/core/params.cpp:100` | `strip_budget_bytes` 注释「accepted, recorded, varies nothing yet」 | 引擎接受但没有任何逻辑使用；App 也未接 |
| `doc/05-开发文档/45-FR实现对照表.md` | 实跑 `qa_tmp/classify_fr.py`：111 行 🟡（文档正文仍写 79 行，已过期） | 111 条全部是「代码完成、真机待验」，不是功能缺失；但交付状态未闭环 |
| `doc/05-开发文档/109-邀测提交清单.md` | 10 个步骤全部未勾选；`dist` 最新是 0.44.1.app（14,315,606 B），清单要求 0.44.2 | 发布动作整体未执行，不是代码半成品 |
| `app/entry/src/main/ets/pages/SettingsPage.ets`（44 行） | 只是 `S6Settings` 的薄壳 | 无独立功能，属路由适配层 |

---

## §3 文档里明确「没做」

### 3.1 `45-FR实现对照表.md` 状态统计

两种口径都列，避免误读：

| 口径 | ✅ | 🟡 | ⬜ | 说明 |
|---|---:|---:|---:|---|
| 文档正文自述（已过期） | 37 | 79 | 0 | 127 行中另有 11 行旧 6 列格式未标状态 |
| 当前树实跑 `qa_tmp/classify_fr.py` | — | **111** | **0** | 脚本输出 `TOTAL 111 NOEMOJI`，主题计数合计 111 |

> 结论：**⬜ 为 0**。所谓「没做」在 FR 表里全部是 🟡「代码完成、真机待验」，不是功能空白。以下按脚本主题聚合（条数为当前树实跑值）。

| 功能域 | 🟡 条数 | 代表条目 |
|---|---:|---|
| 参数 | 16 | FR-02 自动曝光/滤镜包求解、FR-05 印相三条局部对比、FR-06 前期四项、FR-09 对比+直方图、FR-124 三层参数区、FR-146/163 新增参数 |
| 市场 | 15 | FR-53 胶片市场、FR-79 相纸、FR-81/82/83 卡片/详情/勾选、FR-137/156/158/160/165 排序与材料图 |
| 其他（稳定性/交互/背印/转场/缓存） | 15 | FR-13 崩溃降级、FR-32 直方图、FR-45 分屏、FR-84 背印、FR-98 转场、FR-102 缓存、FR-153 历史栈 |
| 几何 | 13 | FR-106/107 裁切手柄、FR-110/112 旋转与背印解耦、FR-126/128/129 裁切坐标、FR-131/136/151/157/159/161 |
| 导出 | 12 | FR-10 三档、FR-11 参数卡、FR-11.1 卡片随导出、FR-21 相册、FR-33 ICC、FR-42 补删、FR-96/101/103/109/162 |
| 调色 | 12 | FR-104/105 基础与 LGG、FR-108 曲线、FR-113/114/115/116 HSL、FR-124/125/138/148/150 |
| 玻璃顶栏 | 8 | FR-36 顶栏圆钮、FR-56/70/76/91/95、FR-145/152 尺寸与贴边 |
| 设置 | 5 | FR-26 诊断入口、FR-62 导出开关、FR-77 存储清理、FR-87 触感、FR-99 色彩空间 |
| 导入 | 4 | FR-01 导入、FR-24 入口唯一化、FR-43 RAW、FR-90 批量 |
| 选择 | 4 | FR-03 胶片选择、FR-04 相纸选择、FR-54/55 选择器交互 |
| 说明页 | 4 | FR-89/97/119/164 编辑说明补全 |
| 分享 | 3 | FR-27 导出后分享、FR-28 图库分享进入、FR-29 分享面板 |

### 3.2 `03-PRD-需求文档.md` 明确不做/暂缓

| 条目 | 文档位置 | 原文口径 |
|---|---|---|
| post-print 编辑 | `doc/03-PRD-需求文档.md:70` | 不做；§10 X3 再次标「永不」 |
| 60fps 光谱预览 | `doc/03-PRD-需求文档.md:583-597` | X1，永不 |
| 单帧 45MP | 同上 | X2，硬件不可能 |
| 预设/滤镜商店/社区 | 同上 | X4 |
| 批量处理 / apply-to-all | 同上 | X5 |
| CLI / MCP | 同上 | X6 |
| HDR / EDR 输出 | 同上 | X7 |
| 视频 / Live Photo | 同上 | X8，永不 |
| 云同步 / 账号 | 同上 | X9 |
| v1 16bit TIFF / ProPhoto 输出 | 同上 | X10 |
| 扫描仪校准控件 | 同上 | X11，永不 |
| 宽容度 / 数字中间片 / 局部对比 | `doc/03-PRD-需求文档.md:356-366` | FR-14/15/16 原定 v1.1（代码已有部分实现，见 §1） |
| 边框/背印完整能力 | 同上 | FR-17/18 原 v1.2，后改 v1 实验性；v1 只做 placement=frame，rebate/data/120 延 v1.2 |
| 45MP 分带 / 完整 RAW+16bit TIFF 导入 | 同上 | FR-19/20 定 v2（导入代码已支持 TIFF，但产品口径仍写 v2） |
| LUT 双轨预览 | `doc/03-PRD-需求文档.md:630` | Q-03，v1 不做，留 v1.1 |
| 上采样导出 | `:631` | Q-04，不做 |
| 黑白 HP5 | `:632` | Q-05，v1 选 Tri-X 400，HP5 留 v1.1 |

### 3.3 `109-邀测提交清单.md` 待办

10 个步骤全部未勾选：版本改 0.44.2/4402、产出 `.app`、sha256、AGC 应用卡片、上传与 deviceTypes=phone、隐私表单四项、内容分级、隐私政策 URL（agreementId=2076989633148810688）、GPL 源码地址、软著、邀测 10–20 账号、顺序依赖。真机清单 `doc/05-开发文档/11-真机测试清单.md` §15.35 的 10 条仍锁屏未执行。

---

## §4 引擎有、App 没接的键

`engine-ohos/upstream/engine/src/core/params.cpp` 的 `kFields[]` 共 **100 个键**。App 实际下发集合见 `EditorVM.syncParams:3877` / `params():3920`，加上 `printParams.ets`、`shootParams.ets`、`frameParams.ets`、`geometryParams.ets` 的 SPECS。

下表只列「App 没有通过参数键下发」的键；`striped`、`strip_rows`、`output_color_space`、`preview_long_edge` 虽只在诊断/progress 出现，但 `params()` 已发或只读，故不计入。默认值取自 `params.hpp` 结构体（不是 `kFields[]` 的占位 0）。

### 4.1 用户可感知、接入成本小

| 键 | 默认值 | 用途 | 成本 |
|---|---|---|---|
| `film_format_mm` | 35 | 画幅（mm），影响景深/镜头模糊与光学；App 固定不传 | 小（加画幅选择器 + SHOOT 重建） |
| `auto_exposure_method` | `"center_weighted"` | 自动曝光测光方式；App 只用引擎默认 | 小（下拉 2–3 项） |
| `c_filter_neutral` | 0 | 青滤镜中性值（CC） | 小（印相高级滑杆） |
| `m_filter_neutral` | 65 | 品红滤镜中性值 | 小 |
| `y_filter_neutral` | 55 | 黄滤镜中性值 | 小 |
| `enlarger_illuminant` | `"TH-KG3"` | 放大机光源光谱 | 小（枚举下拉） |
| `glare_active` | true | 眩光总开关；App 只接 `glare_amount`（`printParams.ets:43` 注释） | 小（一个开关） |
| `output_cctf_encoding` | true | 输出是否做 CCTF 编码 | 小（导出高级开关） |
| `extended_dynamic_range` | false | EDR 输出（PRD X7 明确不做） | 小（但产品裁决不做） |
| `overscan_mode` | `"strip"` | 边框模式：整条片边 / 片边细条 | 小（边框页下拉） |
| `overscan_f_number` | 0（0=按 f/5.6） | 片门半影；EXIF 光圈 | 小（数字输入） |
| `date_imprint_placement` | `"frame"` | 日期在画面内 / 片边 | 小（分段控件） |
| `date_imprint_inset_x` | 3.0 mm | 日期距片门左右边距 | 小（滑杆） |
| `date_imprint_inset_y` | 2.4 mm | 日期距片门上下边距 | 小（滑杆） |
| `scene_latitude_split` | 0 | 半格双帧的分割位置 | 小（仅 pair 场景） |
| `scene_latitude_b_active` | false | 第二帧宽容度曲线开关 | 小（仅 pair 场景） |
| `scene_latitude_b_highlight_knee` | -24 | 第二帧高光拐点 | 小 |
| `scene_latitude_b_highlight_room` | 0 | 第二帧高光余量 | 小 |
| `scene_latitude_b_shadow_knee` | -24 | 第二帧阴影拐点 | 小 |
| `scene_latitude_b_shadow_room` | 0 | 第二帧阴影余量 | 小 |
| `halation_headroom_ev` | 0 | 无抗光晕层胶片的背反射光晕 | 小（光晕高级项） |
| `filter_shift_scale` | 1（live） | 每单位 y/m shift 对应的 CC 量 | 小（印相高级项） |

### 4.2 用户可感知、接入成本中/大

| 键 | 默认值 | 用途 | 成本 |
|---|---|---|---|
| `overscan_gate` | 引擎默认 | 片门型号/尺寸覆盖 | 中（需片门资料与 UI） |
| `overscan_carrier` | `"none"` | 扫描条边缘：无 / 白 / 黑载体 | 中（片边材质预览） |
| `overscan_pair` | false | 135 半格双帧同条 | 大（成对构图 + 第二帧全部参数） |
| `date_imprint_text_b` | 空 | 双帧第二帧日期 | 大（依赖 pair） |
| `date_imprint_data_text` | 空 | 拍摄数据背印（1.3.1） | 中（数据来源/排版） |
| `striped` | false | RFC-020 分带执行总开关 | 中（大图内存/性能路径） |
| `strip_rows` | 0（引擎自选） | 分带高度 | 中 |
| `strip_budget_bytes` | 0 | 分带内存预算（引擎尚未使用） | 大（引擎侧先要落地） |
| `scan_film` | false | 按「扫描胶片」而非「印相」路径 | 中（会改变整条色彩链路） |
| `digital_intermediate_blue_compensation` | false | DI 蓝通道补偿 | 中（DI 导出高级项） |
| `contrast_mask_scheme` | `"gaussian"` | 局部对比算法（native-only） | 大（需要方案选择与画质验证） |
| `camera_filter` | 空 | 镜头彩色滤镜（黑白研究） | 中（需滤镜资料） |

### 4.3 引擎内部/无 UI 价值

| 键 | 默认值 | 说明 | 成本 |
|---|---|---|---|
| `auto_exposure` | true | 引擎自动曝光总开关；App 依赖默认自动 | —（不建议暴露） |
| `input_cctf_decoding` | false | 输入是否做 CCTF 解码；导入链路固定 | — |
| `digital_intermediate` | false | DI 总开关；App 走专用 `spk_render_digital_intermediate` 导出，不经过该键 | —（已等价实现） |

> 注：`digital_intermediate` 虽不在参数里下发，但 `exportDI`（`EditorVM.ets:3203` → `exportService.ets:1113`）走的是引擎专用 DI 导出接口，不能算功能缺失。

---

## §5 一句话结论：按「用户能感知」排序的 Top 15 缺口

1. **单帧 45MP 导出不存在**（PRD X2 判定硬件不可能），当前最高 24MP，且边框/大图导入受 `BORDER_PIXELS=12MP` 限制（`imageService.ets:78`）。
2. **边框/背印默认关闭且能力不全**：`experimentalUi` 默认关（`S6Settings.ets:573`），120 片边、数据背、日期位置/边距等 8 个引擎键无 UI（`frameParams.ets:9-10`）。
3. **135 半格双帧（overscan_pair）与第二帧日期/宽容度完全不可用**，引擎键全在、App 全未接。
4. **批量处理 / apply-to-all 没有**（PRD X5 明确不做），多选只能删除/分享，不能套用同一配方。
5. **预设、滤镜商店、社区没有**（PRD X4），市场只有内置胶片/相纸/边框目录。
6. **云同步 / 账号没有**（PRD X9），项目只在本机。
7. **HDR / EDR 输出没有**（PRD X7），`extended_dynamic_range` 键未接。
8. **视频 / Live Photo 没有**（PRD X8，永不）。
9. **post-print 编辑没有**（PRD L1 / X3，永不）：导出后不能再改。
10. **LUT 只能导出 .cube，不能实时双轨预览**（PRD Q-03，留 v1.1）。
11. **扫描仪校准控件没有**（PRD X11，永不）。
12. **相机/镜头高级项不可选**：`film_format_mm`、`auto_exposure_method`、`camera_filter`、`halation_headroom_ev` 均无入口。
13. **印相高级项不可调**：c/m/y 三个 `*_filter_neutral`、`enlarger_illuminant`、`glare_active`、`output_cctf_encoding` 无 UI。
14. **分带执行（striped / strip_rows / strip_budget_bytes）未暴露**，大图只能走现有单次渲染路径；其中 `strip_budget_bytes` 引擎侧也尚未使用。
15. **发布状态未闭环**：109 清单 10 步全未勾、dist 仍是 0.44.1.app；FR 表 111 条 🟡 全是「模拟器已验、真机待补」，不是代码空白但用户拿到手的版本仍未完成真机验收。

---

## 附录：本次核对的命令与文件清单

### 命令

```bash
wc -l doc/05-开发文档/45-FR实现对照表.md doc/03-PRD-需求文档.md \
      doc/05-开发文档/109-邀测提交清单.md \
      engine-ohos/upstream/engine/src/core/params.cpp
grep -o "✅" doc/05-开发文档/45-FR实现对照表.md | wc -l
grep -o "🟡" doc/05-开发文档/45-FR实现对照表.md | wc -l
grep -o "⬜" doc/05-开发文档/45-FR实现对照表.md | wc -l
python qa_tmp/classify_fr.py
wc -l app/entry/src/main/ets/pages/*.ets \
      app/entry/src/main/ets/services/*.ets \
      app/entry/src/main/ets/model/*.ets \
      app/entry/src/main/ets/viewmodels/*.ets
grep -rn "TODO\|FIXME\|未实现\|占位\|临时" app/entry/src/main/ets
grep -n "const SchemaField kFields" engine-ohos/upstream/engine/src/core/params.cpp
# 100 个 kFields 与 App 字符串/裸标识符的逐键比对（Python 一次性脚本，未落盘）
grep -rn "\b<key>\b" app/entry/src/main/ets app/entry/src/main/cpp \
     --include=*.ets --include=*.cpp --include=*.h | grep -v third_party
```

### 文件

- `app/entry/src/main/ets/pages/`：S0Splash、PrivacyPage、OnboardingPage、MainPage、S1Home、S2Editor、S6Settings、SettingsPage、S7Market、S8Storage、AboutPage、AboutDetailPage、EditorGuidePage、DiagnosticsPage、SampleMatrixPage
- `app/entry/src/main/ets/services/`：cardService、debugService、engineLog、engineService、exportService、filmPreviewService、handSide、haptics、iccService、imageService、intentService、logExportService、logService、marketConfig、marketPreviewService、openUrl、privacyService、projectStore、resourceService、sampleMatrixService、shareService、storageService、systemBars
- `app/entry/src/main/ets/model/`：printParams、shootParams、frameParams、geometryParams、gradeParams、materials、editorGuide、types 等
- `app/entry/src/main/ets/viewmodels/EditorVM.ets`
- `engine-ohos/upstream/engine/src/core/params.cpp`
- `engine-ohos/upstream/engine/src/core/params.hpp`
- `doc/05-开发文档/45-FR实现对照表.md`
- `doc/03-PRD-需求文档.md`
- `doc/05-开发文档/109-邀测提交清单.md`
- `doc/05-开发文档/11-真机测试清单.md`
- `app/entry/src/main/resources/base/profile/main_pages.json`
- `qa_tmp/classify_fr.py`

### 复核提示

- FR 表的 79 是文档正文自述，当前树实跑是 111；引用时请注明口径。
- 「引擎键未接」的判定基于 ArkTS/CPP 源码 grep，不含 `engine-ohos/upstream/engine/third_party`。
- 材料 `available:false` 在当前树为 0，S7Market 的「未开放」是预留分支，不代表有材料被锁。
- 所有真机相关结论均未在本轮验证，仍以 `11-真机测试清单.md` 与 FR 表 🟡 为准。
