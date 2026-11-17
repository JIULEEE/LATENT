# 文档回填 v0.30.3 – v0.32.0（FR 表 / 撞号 / 测试清单 / doc00 / design）

> 时间：2026-11-06 · 执行者：文档回填子代理 · 根 `D:/12423/Documents/project/SpektraLab-oh`
> 边界：**只写文档**。本轮未改任何 `.ets` / `.cpp`，未构建，未连设备。
> 真机状态：`hdc list targets` 为空，`hdc tconn 127.0.0.1:5555` → `[Fail]Connect failed`。因此除 v0.30.3 / v0.30.4 / v0.30.6 / v0.30.7 四版（`qa_tmp/report-v030*.md` 内有真机 `dumpLayout` 与截图）外，其余条目一律 🟡「代码已实现·待真机」，**没有任何新增的「已验证」**。

## §1 FR 表改动清单

文件：`doc/05-开发文档/45-FR实现对照表.md`（214 → 238 行）

### 1.1 修改既有条目

| 条目 | 改动 | 状态 |
|---|---|---|
| FR-74 市场折叠四段选片签 | 需求格追加「**v0.30.7 起被三颗 48vp 悬浮圆钮取代**，现行口径看 FR-79」，保留原条目与真机证据不删 | 保留 ✅（历史） |

### 1.2 追加 15 条（新节 `## v0.30.6 ~ v0.32.0 追加（FR-76 ~ FR-90，2026-11-06）`，编号接原最大值 FR-75）

| 条目 | 内容 | 主要实现位置 | 状态 |
|---|---|---|---|
| FR-76 | 顶栏玻璃在新页（说明页 / 诊断页 / 存储页）复用，不自绘 | `components/GlassTopBar.ets#glassTitleBar`、`pages/EditorGuidePage.ets#chipBar` | 🟡 代码已实现·待真机 |
| FR-77 | 自动握持（听 `DETECT_GESTURE`，左右手镜像 UI） | `services/handSide.ets#startHoldingWatch` / `#cycleForcedHandSide`、`entryability/EntryAbility.ets:101`、`pages/S1Home.ets:227` | ✅ v0.30.7 真机 |
| FR-78 | 首页导入 FAB 与多选垃圾桶统一抬高 `FAB_LIFT = 56` | `pages/S1Home.ets:75` / `:1486`、`pages/S7Market.ets:75` | ✅ v0.30.6 真机（市场侧 v0.30.4） |
| FR-79 | 市场三颗 48vp 悬浮圆钮 + 配置钮进标题栏 | `pages/S7Market.ets:72` `FAB_SIZE = 48`、`#kindFabs`、`#fabLayer`、`#headBlock` | 🟡 代码已实现·待真机 |
| FR-80 | 参数区固定高不滚动（`84` / 总高下限 `140`） | `pages/S2Editor.ets:122` `DECK_PARAMS_H`、`:126` `DECK_TOTAL_MIN`、`:599` `deckTotal`、`#deckParams` | 🟡 代码已实现·待真机 |
| FR-81 | 边框 / 相纸素材卡全部重画（10 + 7 = 17 张 320×400） | `engine-ohos/scripts/gen-material-covers.py` | 🟡 代码已实现·待真机 |
| FR-82 | 边框卡缺档回退素材图 + 胶片卡 100vp | `pages/S2Editor.ets#frameCoverSrc`:2340、`:95` `FILM_CARD_W`、`:102` `FRAME_COVER_AR`、`#frameDeck` | 🟡 代码已实现·待真机 |
| FR-83 | 内置 CC0 样张 `rawfile/sample/default_scene.jpg` | `rawfile/sample/default_scene.jpg`、`services/marketPreviewService.ets:46` | 🟡 代码已实现·待真机 |
| FR-84 | 显影期禁交互 + 可点入口 300ms 防连击 | `pages/S2Editor.ets#renderingLock`、`:1484`、`:1489` `tapAllowed`、`TAP_GUARD_MS = 300` | 🟡 代码已实现·待真机 |
| FR-85 | 日期背印补全四维（格式 3 / 位置 4 / 字号 3 / 亮度 3） | `pages/S2Editor.ets#imprintSettingsRow`、`:3361`/`:3370`/`:3379`、`engine-ohos/upstream/engine/src/core/params.cpp:162-190` | 🟡 代码已实现·待真机 |
| FR-86 | 样张矩阵全量 27 / 7 / 10 + 失败清单 | `pages/SampleMatrixPage.ets#failList`、`services/sampleMatrixService.ets:46` / `:307` | 🟡 代码已实现·待真机 |
| FR-87 | 诊断页四块信息（图像 / 会话 / 渲染 / 环境） | `pages/DiagnosticsPage.ets#imgBlock`:652、`#sessionBlock`:676、`#renderBlock`:697、`#envBlock`:736 | 🟡 代码已实现·待真机 |
| FR-88 | 市场详情左原图 / 右成片，同比例并排 | `pages/S7Market.ets#compareStrip`:1152、`#previewAspect`:653、`services/marketPreviewService.ets` | 🟡 代码已实现·待真机 |
| FR-89 | 编辑界面说明页（玻璃顶栏 + 6 组 chip + 41 条卡） | `pages/EditorGuidePage.ets#chipBar`、`model/editorGuide.ets#findGuideEntry` | 🟡 代码已实现·待真机 |
| FR-90 | 导入来源选择（从图库 / 从文件） | `pages/S1Home.ets#openImportSheet`:409、`#importSourceSheet`:1376、`#sourceRow`:1338、`#chooseImportSource`:421、`services/imageService.ets#pickImportUris`:512 / `#pickFromGallery`:473 / `#pickFromFiles`:484 | 🟡 代码已实现·待真机 |

新节末尾另加 3 行边界注，写明：① 只有 FR-77 / FR-78 有真机证据，其余待验；② 编辑器主路径仍读旧 `sample.jpg`，`default_scene.jpg` 目前只被市场详情预渲使用；③ 市场页签切换会清空勾选，属有意行为、不是回归。

**覆盖核对（任务书 16 项 → 条目号）**：玻璃顶栏统一 FR-76 · 底部沉浸尾巴 FR-68（v0.30.3，原有条目，已确认真机 ✅）· 自动握持 FR-77 · 市场悬浮胶囊 FR-74（改）+ FR-79 · 首页 FAB FR-78 · 参数区固定高 FR-80 · 素材卡 FR-81 · 内置样张 FR-83 · 显影禁交互 FR-84 · 日期背印 FR-85 · 胶片卡宽度 FR-82 · 矩阵全量 FR-86 · 诊断页 FR-87 · 详情对比 FR-88 · 说明页 FR-89 · 导入来源 FR-90。

## §2 撞号修复

- 重命名：`doc/05-开发文档/79-内置样张与版权.md` → **`doc/05-开发文档/86-内置样张与版权.md`**（顺延惯例：84 号文《84-文档编号与合并复核》定的规则；仓库无 `.git`，`git mv` 报 `fatal: not a git repository`，改用普通 `mv`）。
- 文件内三处改动：标题 `# 86 · 内置样张与版权`；编号说明改写为「最初落成 79，与既有《79-转场动画与隐私合规》撞号，按顺延惯例改名 86」；§5 补两条（本文首次落盘时未改 `.ets`；v0.32.0 起 `marketPreviewService.ets:46` 已读本样张、编辑器主路径仍读旧 `sample.jpg`）。
- 引用修复：`grep -rn "79-内置样张" doc/ design/` 现在 **1 命中**，且只剩 86 号文自己的编号说明行（`86-内置样张与版权.md:6`，记录改名历史，属应当保留的历史引用）。
- `qa_tmp/report-sample-photo.md:142/152/169` 与 `qa_tmp/LATENT-v0.32.0-market-check.hap` 内仍含旧串：前者是历史证据（不可改），后者是构建产物；`doc/00` 文档地图已指向 86。

## §3 测试清单新增条数

文件：`doc/05-开发文档/11-真机测试清单.md`（590 → 638 行）

- 新增节：`## 15.33 v0.30.3 – v0.32.0 合并验收（29 条）`，第 603 行起。
- **节号说明**：任务书写「§15.26」，但本文件 §15.26 已被《v0.25.0 转场动画（4 条）》占用，按顺延惯例落成 **§15.33**（节内第 4 行已注明这件事，避免以后有人报「任务书要求 §15.26」时对不上）。
- 条数：**29 条**，每条「一句可执行动作 + 期望结果」，并统一以 `**设备离线未执行**` 结尾；全文该串命中 30 次（29 条 + 引言 1 次）。
- 覆盖：默认界面 3（玻璃顶栏四页 / 玻璃穿透 std≥40 / 三页尾巴 y≈2707–2751）、握持 4（自动 / 三处镜像 / 强制档 / 手选回填）、市场 3（三圆钮 / 不遮勾选列 / 配置钮）、参数区 5（不可滚 140·84 / 「曝光」净空 57px / 切页签照片不跳 47px / 素材卡齿孔 / 胶片卡 100vp）、样张与显影 4（内置样张 1600px 无 EXIF·ICC / 显影禁交互 / 双击只触发一次 / 边框卡回退）、背印 2、矩阵 2、诊断 1、详情 2（同比例 / `epoch` 防串图）、说明页 2、导入 2（来源记忆 / 8 类失败文案）。

## §4 doc/00 与 design 改动

### 4.1 `doc/00-项目总览与路线图.md`

1. 版本行：`v0.30.4（2026-11-05）` → **`v0.32.0（2026-11-06）`**；该行尾补「v0.30.6 / v0.30.7 已真机验过，v0.32.0 八项只有构建与宿主/模拟器证据（§15.33，29 条）」。
2. 版本线新增三条：**v0.30.6**（市场悬浮胶囊 + 配置钮进标题栏 + `FAB_LIFT = 56` + 手选握持）、**v0.30.7**（自动握持 + 市场三圆钮 + 三条实现踩坑）、**v0.32.0**（八项收口：参数区固定高 / 素材卡 / 样张 / 显影禁交互 / 背印四维 / 矩阵全量 / 详情对比 / 说明页 + 导入来源）。
3. 「当前交付包」行改为 v0.32.0：本版出包三次（编辑器 25,201,347 B / 市场 25,242,010 B / 导入 25,209,126 B），`44` 个 `.spv` 与 `build-verify/arm64` 逐字节相同；「市场竖排四段」改为「三颗 48vp 圆钮 + 右侧轨道（v0.30.7 起取代 v0.30.4 的竖排四段）」；补「市场详情左原图 / 右成片」。
4. 文档地图：design 行补 `14-v0.32-编辑器与市场增补.md`；在 `85` 行后新增 **`86-内置样张与版权.md`** 一行（含 CC0 选择理由、`extmetadata` 原文、降采样与四条落选候选、§5 边界，以及撞号与改名记录）。现有 `79-转场动画与隐私合规.md`、`80`–`85` 各篇保持原位不动。

### 4.2 design 取舍：新建 `14-v0.32-编辑器与市场增补.md`（未改 `09`）

理由（也已写进该文件引言）：`design/12` 已是《v0.30 设置与关于改版》、`13` 是《v0.30 界面收口》，而 `09` 的定位是「只记 v0.14.5 与 `08` 稿的差异」——把 v0.32 的内容塞进 09 会破坏它单版本、单批次的边界，且 09 里 `deckTotal = min(150, max(112, screenVp × 0.125))` 与 126vp 参数区仍作为历史记录有效。故按最大号顺延新建 14。

内容：8 行差异表（稿 → 实物 → 原因），覆盖任务书要求的七项并多记一条：① 参数区 `deckTotal = min(168, max(140, round(screenVp × 0.15)))`、`DECK_PARAMS_H = 84`（09 的 126vp 与 0.125 系数作废，含被否的三条路）；② 五页签不再等高（140 / 84，照片只上移 47px）；③ 状态行落参数区顶部（在 `deckChips()` 之上）；④ 卡片行留在参数区内（`CARD_TEXT_H = 26`、`FILM_CARD_W = 100`、`FRAME_COVER_AR = 0.8`）；⑤ 玻璃条 54.8vp（口语 55vp）在新页复用、说明页 chip 行 348px；⑥ 市场「横排 chip → 悬浮胶囊 → 三圆钮 → 留轨道」演进链；⑦ 详情左右对比；⑧ 说明页 6 组 chip + 41 条（含 `Scroll` + `scrollToIndex()` 无效必须换 `List` 的实现 bug）。另有「验收按哪一版看」6 条与未覆盖项（真机观感四类、浅色 / 横屏 / 分屏）。

## §5 门禁输出

```
$ python engine-ohos/scripts/check-fr-table.py
  FR 表实现位置：检查 88 个引用，问题 0 个
EXIT=0

$ python engine-ohos/scripts/check-invisibles.py .
       没有不可见字符
EXIT=0

$ python engine-ohos/scripts/check-market-data.py
films: 数据 27 / 代码 27
papers: 数据 7 / 代码 7
frames: 数据 10 / 代码 10
RESULT: PASS（市场文案与材料表逐条对齐）
EXIT=0
```

三个门禁 **0 问题 / PASS**。两点注意：① `check-invisibles.py` 必须带仓库根参数，不带时只打印 `用法: check-invisibles.py <repo-root>` 并 `EXIT=2`（不是失败，是用法错误）；② Windows 控制台默认 GBK 会把中文打成乱码，跑门禁前设 `PYTHONIOENCODING=utf-8` 才读得懂输出（不影响 exit code）。

## §6 未做 / 待定

1. **未做真机验证**：本轮 `hdc` 全程离线，所有 🟡 条目只能等设备回来按 `11-…md` §15.33 逐条过；FR-77 / FR-78 的 ✅ 是沿用 v0.30.6 / v0.30.7 的旧记录，不是本轮重测。
2. **节号与任务书不一致**：任务书要求 `§15.26`，实际落成 `§15.33`（15.26 已被 v0.25.0 转场动画占用）。已在节内注明；若后续文档统一重排节号，这里要同步。
3. **旧串残留（有意不修）**：`qa_tmp/report-sample-photo.md` 三处与 `qa_tmp/LATENT-v0.32.0-market-check.hap` 内仍写 `79-内置样张`，属历史证据与构建产物，改它等于篡改证据。
4. **编辑器主路径仍读旧 `sample.jpg`**：`default_scene.jpg` 目前只有市场详情预渲在用；是否统一切换未决（涉及 `imageService` 首帧路径与 `03-素材` 说明），本轮按「只写文档」不动代码。
5. **`doc/00` 文档地图未做全量盘点**：只补了本次新增的 86 与 design/14；`80`–`85` 各篇的描述早已在位，未逐条校对。
6. **设计稿侧遗留**：`design/09` 里 `deckTotal = min(150, max(112, …))`、126vp 参数区、编号重复（两个 `#6`）都还是 v0.14.5 原样；`14` 已声明它们作废，但未回改 09（保留历史）。是否清理由 84 号文的合并流程决定。
7. **两处 qa_tmp 中间件**：落盘用的 `qa_tmp/_fr_tail.md`、`qa_tmp/_t1533.md` 已删除；`qa_tmp/_s7_doc_part1.md` / `_s7_doc_part2.md` 是更早会话遗留，与本轮无关，未动。

## 摘要

1. FR 表：改 FR-74（标注被三圆钮取代），新增 FR-76 ~ FR-90 共 15 条，编号接原最大值。
2. 状态纪律：只 FR-77 / FR-78 沿用真机 ✅，其余全部 🟡「代码已实现·待真机」，未新增任何「已验证」。
3. 撞号：`79-内置样张与版权.md` → `86-内置样张与版权.md`，文件内标题 / 编号说明 / §5 边界三处同步改。
4. 引用：`doc/` + `design/` 内旧名只剩 86 号文自己的改名说明 1 处，属应保留的历史引用。
5. 测试清单：新增 `§15.33 v0.30.3 – v0.32.0 合并验收`，**29 条**，每条带「设备离线未执行」。
6. 节号偏差：任务书的 §15.26 已被 v0.25.0 占用，按顺延惯例落 §15.33 并在节内注明。
7. `doc/00`：版本行 → v0.32.0；版本线补 v0.30.6 / v0.30.7 / v0.32.0 三条；交付包行改为三包体积 + 三圆钮口径。
8. `doc/00` 文档地图：补 `86-内置样张与版权.md` 与 `design/14`，79 / 80–85 保持原位。
9. design：新建 `design/14-v0.32-编辑器与市场增补.md`（8 行差异表 + 验收口径 + 未覆盖），未改 09 以保其 v0.14.5 边界。
10. 门禁：`check-fr-table` 88 引用 0 问题、`check-invisibles` 无不可见字符、`check-market-data` PASS，全部 EXIT=0。
11. 未验边界：设备离线、编辑器仍读旧 `sample.jpg`、`qa_tmp` 历史报告仍含 79 旧串（有意保留）。
12. 本轮零代码改动：未动 `.ets` / `.cpp`，未构建，未装设备。
