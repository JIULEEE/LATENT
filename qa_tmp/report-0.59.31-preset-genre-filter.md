# 报告 · v0.59.31 配方题材分类筛选（市场 + 编辑器浮层）

日期：2026-11-18 · 版本 `5931 / 0.59.31` · 真机：**已验（Pura 80 Pro+ 2NP0224A10015764，1260×2844 px ≈ 372×838 vp）**

## 1 需求

用户 2026-11-18：「配方里面弄一下分类，把就是风景建筑人像静物这种类型，不仅仅是官方和自己的这两种类型」。
随后追加：编辑器里从顶栏打开的「配方」浮层同样要能按题材筛选。

## 2 改法

### 2.1 单一分类出口 `model/presetCategory.ets`

- `PRESET_CATEGORIES = ['人像','风景','建筑','静物','日常','街拍','夜景','其他']`
- `presetCategoryOf(id, name)`：官方 33 条按 **id 显式映射**（名字里不一定带题材，改名不改行为）；

| 题材 | 条数 | 官方 id |
|---|---|---|
| 人像 | 12 | Portra 人像 / 400H 清风 / T-Max 棚拍 / Portra 160 / golden_hour / studio_clean / neon_night / bw_soft / cool_white / cream_cool / porcelain / blue_cool |
| 风景 | 7 | Ektar 风景 / Velvia 浓郁 / XPAN / Acros 红镜 / mist / coast_dusk / forest_light |
| 建筑 | 2 | white_blue / warm_brick |
| 静物 | 1 | stilllife_window |
| 日常 | 6 | Gold 日常 / 半格复古 / cafe / home_window / commute / rainy_walk |
| 街拍 | 2 | Tri-X 街拍 / 500T 都市 |
| 夜景 | 2 | 800T 夜景 / HP5 夜行 |
| 其他 | 1 | Kodachrome 怀旧 |

- 「我的配方 / 导入」无官方 id：按名称关键词兜底，优先级 街拍 → 夜景 → 人像 → 风景 → 建筑 → 静物 → 日常 → 其他
  （先街拍后夜景，避免「夜街」被夜景抢走）；英文忽略大小写；空名 / 无关键词落「其他」。

### 2.2 市场 › 配方页（`pages/S7Market.ets`）

- 来源与题材是**两个正交维度**：`filterGroup` 仍表示「官方配方 / 我的配方」，新增 `@Local presetGenre`；
  可同时「官方 + 人像」。
- 分类条一行三段：`全部` → `官方配方`/`我的配方` → 1×14vp 竖线 → 题材胶囊（只列当前卡片里实际出现的分类）。
- `全部` 判据扩为 `filterGroup==='' && filterBrand==='' && presetGenre===''`；`clearFilter()` 与切页签复位都清 `presetGenre`。
- `presetSections()`：先题材过滤，再按来源分组；题材激活时空组不返回；未选题材时保留原有「还没有自己的配方」提示。
- 0 结果时显示「该题材下暂无配方，点「全部」查看其他」。
- 选中态在 `@Builder` 内读 `chipOn()`（按值传布尔不重绘，`design/37 §7`）。
- 顺带修复：`presetSectionKey` / `presetRowKey` 把卡片 key 并入 `ForEach` key，题材切换后分组头与卡片真正重建。

### 2.3 编辑器「配方」浮层（`components/PresetSheet.ets`）

- `@Local genre`；`genreStrip()` 固定 `全部` + 8 个题材，**任何筛选结果下都不隐藏**（0 条时仍能改回）。
- 位置按用户原话落在「官方配方 · 点一下直接套用」**下面**：`build()` 顺序固定为
  官方提示行 → 题材条 → 官方卡片 → 我的配方（`officialStrip()` 拆成 `officialHint()` + `officialCards()`；
  官方命中 0 时只收起卡片，提示行与题材条保留）。
- 胶囊与市场同一出口：`PILL.height/radius/fontSize/padH/gap`，选中 `pillFill+pillText`，未选中 `wash+lineStrong+textSecondary`，热区 `responseRegion y:-8 height:44`；选中态在 builder 内读 `genreOn()`。
- `filteredOfficials()` / `filteredItems()` 分别过滤；官方命中 0 只收起横向卡片（提示行+卡片），题材条保留；我的命中 0 且原本有配方时给同样提示；原本没有配方仍走 `emptyState()`。
- 切换题材清 `selectedId`，避免底部「套用「X」」指向被筛掉的卡片；题材不持久化。
- 小屏静态核算（640vp 屏、浮层 72% = 460.8vp）：常驻块约 293vp，Grid 剩约 168vp（出现「套用」按钮时约 116vp）> 0，**未改 72% 高度**。568vp 屏 + 命名行展开 + 已选中时只剩约 8vp，属原布局固有挤压，已记录待真机复核。

### 2.4 测试与文档

- 新增 `engine-ohos/tests/arkts/presetCategory.test.mjs`：**70 项 / 0 失败**；
  含 33 条官方 id 逐条断言、与 `official.json` id 集合双向核对、27 条名称兜底、英文大小写、空名等边界。
- `run.sh` 末尾增加该模块的拷贝与执行（只加 5 行）。
- `design/37` 追加 §8（市场 + 编辑器浮层同一口径）。
- `doc/05/148-官方配方.md` 追加 §3.3 题材映射表。
- `doc/05/45-FR实现对照表.md` 末尾追加 `## v0.59.31 追加` + **FR-236**。
- `doc/06/20-版本说明-0.59.31.md`、`doc/00` 版本行、`changelog.ets`（4 条）、`app.json5`（5931）已写。

## 3 验收数值

### 3.1 单测（`qa_tmp/run-05931-final.log`）

`bash engine-ohos/tests/arkts/run.sh` → **EXIT 0**；所有 suite 汇总行 `0 failed`
（`grep -cE '[1-9][0-9]* failed'` = **0**）；`presetCategory` **70/0**。

### 3.2 静态门禁（全部 EXIT 0）

| 脚本 | 结果 |
|---|---|
| `check-invisibles.py .` | 干净 |
| `check-fr-table.py` | **800 个引用，问题 0**（FR-236 新增 1 处引用） |
| `check-ui-compliance.py` | 69 处图标 · FAIL 0 · WARN 0 · PASS |
| `check-market-data.py .` | films/papers/frames 全 PASS |

新增文件字面量：`presetCategory.ets`、`PresetSheet.ets` 新增行 `#hex`/`rgba(` 0、`fontSize(数字)` 0；
`S7Market.ets` 前后 `#hex`/`rgba(` 4→4、`fontSize(数字)` 5→5，未新增视觉字面量。

### 3.3 产物

`bash engine-ohos/scripts/build-app-release.sh` → EXIT 0，`verify-release --submit` **PASS**。

| 产物 | 大小 | sha256 |
|---|---|---|
| `engine-ohos/dist/LATENT-v0.59.31-arm64-sign.hap` | 26,763,394 B | `fc1b070863d82bc4f5837f937df99dd859c9cd62d5dd311386649a8f90f10640` |
| `engine-ohos/dist/LATENT-v0.59.31.app` | 15,486,553 B | `e10bac6efb8bf64a1d0be01d713c5c426788d10d1511f7368d5d040944489de7` |

versionCode 5931 / versionName 0.59.31；profile type=release；acls=0；**SPIR-V 45/45**；
`app/build-profile.json5` 无残留改动。同版本共出过三版（初版、加入 `PresetSheet` 版、
题材条位置修正版），前两版产物都归档在 `dist/archive-v0.59.31-20261118/`
（第二版在其 `build2/` 子目录），当前 `dist/` 只有最终版一套；
3.4 用的设备签名包也收进了该归档的 `device/` 子目录（避免被误当上架包）。

### 3.4 真机（`install -r`，未卸载 / 未清数据）

设备 Pura 80 Pro+ `2NP0224A10015764`，1260×2844 px ≈ **372×838 vp**（3.393 px/vp）。
`bm dump` 顶层：versionCode **5931** / versionName **0.59.31** / updateTime 1795004734769，
installTime 1794921422312 未变（证明是覆盖安装，用户数据未动）。
安装源是**同一源码树的设备签名包** `dist/LATENT-v0.59.31-arm64-device-sign.hap`
（30,378,751 B，sha256 `28fc338d09d3173bc62e8d103c4a93510064663aa59acbd5c8c933b685f1226b`；
`bm dump` → `appProvisionType: debug`），**不是** §3.3 的 release HAP `fc1b0708…0640`。
两者源码一致、只差打包档位；本轮无性能结论，UI 结论不受影响；已上线包仍以 §3.3 release 产物为准。

**市场 › 配方页**（`qa_tmp/device-05931/01–05`）

| 操作 | 观测 | 证据 |
|---|---|---|
| 进配方页 | 分类条一行 `全部 / 官方配方 / 我的配方 │ 人像 / 风景 / 建筑 …`；标题「官方配方 **33** 条」 | `01-market.json` |
| 官方配方 + 人像 | 标题变「官方配方 **12** 条」，仅人像卡；两枚胶囊同时实心 | `02-official-portrait.jpeg/json` |
| 我的配方 + 人像（叠加保留） | 显示「该题材下暂无配方，点「全部」查看其他」，bounds `[0,654][1260,813]` | `03-mine-portrait-empty.json` |
| 横滑分类条 | 人像 / 风景 / 建筑 / 静物 / 日常 / 街拍 / 夜景 / 其他 **8 个全部可达** | `04-chips-scrolled.json` |

**编辑器 › 配方浮层**（`qa_tmp/device-05931/06–14`）

| 操作 | 观测（数值） | 证据 |
|---|---|---|
| 顶栏圆钮（x=463,y=229）打开浮层 | 标题「配方」+「官方配方 · 点一下直接套用」bounds `[57,989][1203,1046]`；题材条在**其下**，胶囊 bounds `[57,1066][1203,1161]`，行间 20 px ≈ **5.9 vp** | `08-sheet.json/jpeg` |
| 胶囊实际尺寸 | 单枚 **161×95 px = 47.5×28.0 vp**（= `PILL.height` 28）；热区 `responseRegion y:-8 height:44`（`PresetSheet.ets:589`），44 vp = 149 px | `12-sheet-all.json` |
| 点「人像」 | 胶囊变实心白、`全部` 变描边；卡片收敛为 Portra 人像 / 400H 清风 / T-Max 棚拍… | `09-sheet-portrait.jpeg/json` |
| 横滑后点「夜景」 | 只剩 **2 张**：800T 夜景 / HP5 夜行（与映射表 2 条一致），第三格空置 | `11-sheet-night.jpeg/json` |
| 回滑后点「全部」 | 恢复未筛选：Portra 人像 / Gold 日常 / Ektar 风景… | `12-sheet-all.jpeg/json` |
| 退出再进（同一张工程） | 浮层重新打开时 `全部` 为实心、列表复位（题材不持久化） | `14-reenter.jpeg/json` |

**附带观察（非本轮引入）**：浮层打开时按一次系统返回键会直接退出编辑器回首页 ——
`onBackPress()`（`S2Editor.ets:1473`）没有 `presetOpen` 分支，本轮未改该函数。浮层关闭请点遮罩。

**未覆盖**：本机 372×838 vp，属大屏；`PresetSheet` 640 vp / 568 vp 小屏网格行数仍只有 §2.3 的静态核算，未实测。
浮层内「我的配方」0 结果提示未触发（本机没有自定义配方，编辑器内「还没有配方」为空态原样）。

**交叉复核**：31 在同一包上独立抓了 `qa_tmp/device-05931/24-preset-sheet.jpeg`、`25-preset-portrait.jpeg`、
`26-preset-landscape.jpeg`，并测到进编辑器转场 `[MOTION]` **456 ms**（20:38:47.146→47.602）；
见 `qa_tmp/report-0.59.28-transitions.md §4.1`。浮层淡入中间帧未抓到（snapshot 落盘 0.6–0.7 s > 250 ms），
该项 31 标「真机待补」，未用静态检查冒充。

## 4 未做 / 待补

1. 640 vp / 568 vp 小屏浮层网格行数未实测（无 568 vp 设备/模拟器 Vulkan 不可用，结论不成立）。
2. 未提交 git。

## 5 协作

- 版本 **0.59.31**（0.59.27–30 已被并行会话占用，31 确认 5931 全仓零命中）；
  `app.json5` / `changelog.ets` 由 0.59.30 收口代理 bd 交接后写入。
- `S7Market.ets` / `PresetSheet.ets` 本轮未被其它会话占用；未触碰 `S2Editor.ets`、`EditorVM.ets`、引擎。
- 31 计划在本轮出包后开 0.59.32（不再改这两处 UI）。
