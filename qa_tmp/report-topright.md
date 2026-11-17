# 顶栏右上角控件重构（v0.32.1 结构批次）

用户原话（2026-11-06）：
1. 「把首页的加号放到右上角去，你看多选和加号怎么个先后顺序更好点」
2. 「把市场的胶片、边框、相纸也放到右上角的去和配置一个层级的那种改成下拉的那种选中那个就展示哪个」

改动文件（只这两个，其它未碰）：
- `app/entry/src/main/ets/pages/S1Home.ets`
- `app/entry/src/main/ets/pages/S7Market.ets`

未改：`components/GlassTopBar.ets`（它早就有 `menu` 形参，见 `glassTitleBar(mainTitle, subTitle, withMaterial, menu?)` → `content.menu = menu`）、`services/handSide.ets`（仍在被 EntryAbility/S6Settings 使用，见 §6-1）、S2Editor/S6Settings/EditorGuidePage/SampleMatrixPage/module.json5/app.json5/EntryAbility、版本号（dist 里仍是构建脚本自己算的 v0.33.0，我没有改任何版本字段）。

---

## §1 首页 S1Home：`[多选] [＋]` / 多选态 `[删除] [完成]`

### 1.1 结构
`titleMenu()` 整体重写（`S1Home.ets:301` 起），数组顺序 = 屏上左→右：

| 状态 | 菜单项（左→右） | 形态 |
| --- | --- | --- |
| 普通态 | `多选`（`sys.symbol.checkmark_circle`）、`＋`（`sys.symbol.plus`，`SymbolGlyphModifier.fontSize(22)`） | 两颗 40vp 圆形图标钮 |
| 多选态 | `删除`（`sys.symbol.trash` + `fontColor([TRASH_RED])`，`badge.count = 已选数`，未选时 `isEnabled:false` + `count:-1`）、`完成`（`TextStyleMode.NORMAL` 文字胶囊） | 图标钮 + 文字胶囊 |

**顺序理由（为什么是 `[多选] [＋]` 而不是反过来）**
- `＋`（导入）是首页唯一的写入口，也是最高频动作；放最外侧 = 最右 = 右手拇指最近、最不容易点错的那一格，符合「主操作在外」。
- `多选` 是低频的多步操作（进去后还要逐个点卡片），靠内一档、离 `＋` 远一格，避免「想导入结果进了选择态」的误触（这两个动作的后果差别很大：一个弹面板，一个把整页变成可删状态）。
- 反过来（`[＋][多选]`）会把主操作夹在标题与低频操作之间，且 `＋` 右边界不再贴页边，和市场的配置钮对不齐。

### 1.2 「红色删除」怎么落地的
HDS 的菜单项**没有配色入口**：`@hms.hds.hdsBaseComponent.d.ets:1520-1575` 的 `HdsNavigationIconOptions` 只有 `icon / label / isEnabled / action / componentId / type`。所以：
- 「红」落在 `new SymbolGlyphModifier($r('sys.symbol.trash')).fontColor([TRASH_RED])`（`SymbolGlyphModifier extends SymbolGlyphAttribute`，`ets/api/arkui/SymbolGlyphModifier.d.ts:38`）；
- 数量落在 `badge.count`（`HdsNavigationBadgeOptions`，同文件 `:1482-1511`）；
- 删除仍是**两段式**：单击只 `this.confirmBulk = true` → 底部 `bulkConfirmSheet()`（「删除 N 张照片？」取消/删除）→ 确认才 `deleteSelected()`。原有逻辑一行未改。
- 规格按新需求只留两项：多选态原来的「全选/全不选」不再占菜单位（`maxCount` 默认 3，三颗会挤满 373vp 屏的标题右侧，且用户这次要的是「多选 / 加号」这一对）。代价写进 §6-2。

### 1.3 导入钮搬走后的连带修改
- 删掉 `trashFab()` / `fabMargin()` / `fabAlign()` / `fab()` 四个 builder，以及 `build()` 里两个悬浮分支（垃圾桶 + 导入 FAB）。
- 删掉只为 FAB 存在的常量与状态：`TAB_BAR_RESERVE`、`FAB_LIFT`、`@Local fabLeft`、`handListener`、`refreshFabSide()`、`aboutToDisappear()`、`@Monitor('reloadToken')` 里的 `refreshFabSide()` 调用，以及 `handSide` / `debugService.loadFabSide` 的 import。**卡片多选 / 批量删除 / 长按卡片菜单一律未动**（`homeSel`、`CardSelectLayer`、`actionSheet` 原样）。
- 列表尾部为 FAB 留的 `Row().height(44)` 与 `- 44` 的 spacer 计算一起删（导入钮不在底部了，再多留 44vp 就是白条）。
- 三张面板重新分配宿主（一个组件只能挂一张 `bindSheet`，这是原来 `fab()` 上的老约束）：
  - 外层容器 `Stack` → 导入来源面板 `importSourceSheet()`
  - `HdsNavigation` → 选胶片面板 `filmSheet()`（import 成功后）
  - 零尺寸 `Row()` 锚点 → 多选删除确认 `bulkConfirmSheet()`；根 `Stack` 仍是长按动作 `actionSheet()`
  - 导入面板 `onDisappear` 恢复「面板真正消失后再拉 picker」的调度：`pendingSource === 'raw' ? pickRawDocument() : pickAndCreate(next)`。

### 1.4 长按 ＋ 进 RAW 的去处
HDS 菜单项只能挂单击（同上，无手势字段），所以原来 `fab()` 上的 `LongPressGesture → pickRawDocument()` 无处可挂。改成导入来源面板的**第三行**「相机原始格式 / DNG·CR2·NEF·ARW · 16bit TIFF · 单张」（新 builder `rawSourceRow()`，`S1Home.ets:1236` 起）。它不进 `sourceRow()`，因为 `ImportSource` 只有 `'gallery' | 'files'`（`services/imageService.ets:528`），RAW 走 `DocumentViewPicker` 且不该覆盖「上次来源」高亮。

### 1.5 顶栏空间不足时怎么处理
- 高度/材质**未改**：仍是 `GdsNavigation` MINI + `glassTitleBar`（标题条 56vp，`GLASS_BAR_TITLE_H`）。
- 两颗图标钮只吃 HDS 自己算出来的位置，页面不加内边距；右侧总占用 = 40 + 8 + 40 + 16 = **104vp**，剩余给标题 ≈ 373 − 104 − 左边距 ≈ 250vp，`潜影` + 副标题 `N 张` 绰绰有余。
- 多选态标题变 `已选 N`（4–5 字）+ `[删除][完成]`（40 + 8 + 64 + 16 = 128vp），标题剩 ~230vp，仍单行；若将来标题更长，HDS 的 title 走系统省略（ellipsis），**不缩字号、不缩按钮**——缩按钮会破坏 40vp 触控目标（`METRICS.touchMin`）。

---

## §2 市场 S7Market：`[类别下拉 ▾] [配置]`

### 2.1 删掉了什么
- 右侧竖排三段悬浮胶囊整块删除：`kindFab()` / `segActive()` / `kindFabs()` / `fabLayer()`，常量 `FAB_SIZE`、`FAB_GAP`、`FAB_LIFT`、`FAB_ACTIVE_BG`、`SEGMENT_RESERVE`，状态 `@Local fabLeft` + `handListener` + `refreshFabSide()` + `fabMargin()` + `fabAlign()` 及对应 import。
- v0.32.0 为「悬浮圆钮不遮勾选框」加的三处 `right: SPACE.pageH + SEGMENT_RESERVE` 全部回到 `right: SPACE.pageH`（`marketRow`、配置行、配置底栏）。圆钮已经不存在，让位轨道就没有意义；**遮挡目标本身不会回退**：右侧现在没有任何常驻浮层。

### 2.2 新结构
`titleMenu()` 返回两项，顺序 = 左→右 `[类别下拉] [配置]`：
- 下拉未展开 = 一颗文字胶囊 `label: `${kindLabel()} ▾``（`TextStyleMode.NORMAL`；`kindLabel()` → 胶片/相纸/边框）。单击切 `kindMenu`。
- `配置` 仍在最右，图标 `slider_horizontal_2` ↔ 配置态 `checkmark` + 琥珀（保持 v0.30.6 的双重提示：换形状 + 换色）。
- 点配置会先收下拉（`this.kindMenu = false`），避免两层同时开。

展开态是**页面级覆盖层** `kindMenuLayer()`（不是 `bindMenu`）：
- 原因：入口在 HDS 内部画的 `content.menu` 上，页面拿不到可当锚点的节点（`HdsNavigationIconOptions.componentId` 只是标识），且 HDS 菜单项做不出「展开后三选一」。
- 形态：全屏透明遮罩（点空白收起）+ 右上角 168vp 宽面板，`right = SPACE.pageH`、`top = glassBarInset() - 4`；每行 48vp，图标 20vp + 名称 + 选中勾，选中行 `DARK.accent` 字色 + `DARK.accentGhost` 底。
- 层级：`HdsNavigation` 的兄弟节点，压在列表之上、`detailPanel()` 之下；返回键优先收它（`closeOverlays()` 新增 `kindMenu` 分支，`marketPanelOpen` 监控也带上 `kindMenu`）。
- 代价（写进 §6-4）：菜单展开时遮罩全屏吃触摸，列表不可滚，点标题栏下调胶囊也是「关闭」而不是「切换」。

### 2.3 选中即展示 + 记忆
`selectKind(index)`：收菜单 → 退出配置态 → `switchKind(index)`（内部 `remember()` 各分类的显隐 cache + `loadKind()`）→ `saveTab()` → `marketScroller.scrollEdge(Edge.Top)`。
- 持久化：`preferences` 文件 `'latent_market'`（与 `marketConfig` 同一个文件，键名独立），键 `'market_tab'`，值 0/1/2。`aboutToAppear` 先 `loadTab()` 再 `loadKind()`，保证首帧就是上次那类（不会闪「胶片」再跳）。
- 回顶是必须的：换的是整份列表，停在上一份的滚动位置等于看半截内容。

### 2.4 配置模式与下拉并存
- 点配置 → `kindMenu = false`；配置态下再点下拉 → 允许（`titleMenu` 两项互不屏蔽），选中类后会退出配置态（`selectKind` 里 `configMode=false`），因为新类别需要完整列表。
- 配置态勾选列：`padding({ left: SPACE.pageH, right: SPACE.pageH })`，右侧没有任何浮层，v0.32.0 修的「勾选框被圆钮压住」不会复现。

---

## §3 bounds 表（推导值，非本次 dump）

基准来自**真机实测的 HDS 菜单项几何**（同一台机器、同一 SDK、同一 `content.menu` 槽）：
- 设备 `2NP0224A10015764`：1260×2844 px，1vp = 3.375px（`qa_tmp/report-v0306.md:3`）。
- HDS 菜单项 `Button` 高 = 135px = **40vp**，垂直 `y ∈ [155,290]`px（`report-v0306.md:33`）。
- 最右项右边界 = 1206px = 屏宽 − 54px = **屏宽 − 16vp**（= `SPACE.pageH`）。
- 相邻两项间距 = 990 − 963 = 27px = **8vp**；文字胶囊「全选」（2 字）宽 = 216px = **64vp**（`report-v0304.md:19`）。

由此推算（屏宽 373.3vp）：

| 页面 / 状态 | 控件 | px 边界 (x1,y1,x2,y2) | vp 边界 | 尺寸 |
| --- | --- | --- | --- | --- |
| 首页 · 普通 | 多选（图标钮） | 909,155,1044,290 | 269.3,45.9,309.3,85.9 | 40×40 vp |
| 首页 · 普通 | ＋（图标钮） | 1071,155,1206,290 | 317.3,45.9,357.3,85.9 | 40×40 vp |
| 首页 · 多选 | 删除（图标+角标） | 828,155,963,290 | 245.3,45.9,285.3,85.9 | 40×40 vp |
| 首页 · 多选 | 完成（文字胶囊） | 990,155,1206,290 | 293.3,45.9,357.3,85.9 | 64×40 vp |
| 市场 · 任意 | 类别下拉（2 字 + ▾） | 828,155,1044,290 | 245.3,45.9,309.3,85.9 | ≥64×40 vp（3 字 + 箭头会变宽，左边界左移） |
| 市场 · 任意 | 配置（图标钮） | 1071,155,1206,290 | 317.3,45.9,357.3,85.9 | 40×40 vp |
| 市场 · 下拉展开 | 面板 | 726,324,1206,851 | 215.1,96,357.3,252.1 | 168×156 vp（3×48 + 2×2 + 2×4） |

**对齐证据**
- 两页最右控件右边界都是 `x2 = 1206px = 屏宽 − 16vp`，完全一致（都由 HDS 的右内边距决定，页面没有额外 padding）。
- 两页所有菜单项垂直范围完全一致：`y ∈ [155,290]px`（45.9–85.9vp），高度 40vp，都落在 56vp 标题条内（条内可点区域未被切）。
- 图标字号：首页 `＋` 显式 `fontSize(22)`，市场下拉行图标 20vp、选中勾 16vp、配置钮沿用 HDS 默认（≈22–24vp），全部 ≥ 12vp 的验收线。
- 右内边距 = `SPACE.pageH`(16vp)：由 HDS 给，两页相同；下拉展开面板自己也是 `right: SPACE.pageH`，所以面板右沿与最右钮右沿同一条竖线。

置信度：控件**右边界 / 高度 / 垂直位置**是高置信（HDS 实测 + 未改 HDS 尺寸类常量）；**左边界**取决于文字胶囊实测宽度（3 字 + `▾` 与 2 字不同），为推算值；角标（`badge`）是否撑宽节点未实测，见 §6-3。

---

## §4 门禁

| 门禁 | 结果 |
| --- | --- |
| `bash engine-ohos/scripts/build-hap.sh --app` | **BUILD SUCCESSFUL**（`assembleHap` 11.6s，`verify-app success`）；产物 `dist/LATENT-v0.33.0-arm64-sign.hap` 27044720 B `sha256 0a6f8628`，HAP 内 `.spv` 44 = 期望 44。重跑一次增量构建，`S1Home.ets` / `S7Market.ets` **零 ERROR、零 WARN**（剩余 warn 全在 S8Storage 的 `getContext` 弃用，与本次无关）。 |
| `bash tests/arkts/run.sh`（cwd `engine-ohos`） | 全绿：`printui: 21 passed, 0 failed`、`paramsContract: 8 passed`、`pageMotionMath: all passed` |
| `python engine-ohos/scripts/check-invisibles.py .` | 没有不可见字符 |
| `python engine-ohos/scripts/check-fr-table.py` | 检查 88 个引用，问题 0 个 |
| `python engine-ohos/scripts/check-market-data.py` | films 27/27、papers 7/7、frames 10/10，`RESULT: PASS` |

---

## §5 与「图标尺寸 / edgeEffect / 转场时长」代理的重叠点

界线按约定：结构归我、尺寸归它。我改到的行里可能与它冲突的**尺寸类**字面量（若它统一收到 tokens，需要以它的值为准改我的这几行）：

1. `S1Home.ets` `titleMenu()`：`new SymbolGlyphModifier($r('sys.symbol.plus')).fontSize(22)` —— 22 是照原 FAB 图标（26）与 HDS 图标钮的折中手写的，不是 token。
2. `S1Home.ets` `rawSourceRow()`：`SymbolGlyph(...).fontSize(22)`、行高 64、`RADIUS.control`。
3. `S7Market.ets` `kindMenuItem()`：图标 20、选中勾 16、行高 `KIND_ROW_H = 48`、`RADIUS.control`；`kindMenuLayer()` 面板宽 `KIND_MENU_W = 168`、圆角 `RADIUS.card`、`shadow radius 18`、`TransitionEffect.OPACITY.animation({duration:120})`。
4. `S7Market.ets` 删掉了 `SEGMENT_RESERVE` 三处 `right` padding —— 若对方同时在动 `marketRow` 的 padding，可能同文件不同行冲突（我改的是 `padding({left, right})` 一行，别动其它属性）。
5. 未触碰：`components/motion.ets`、`theme/tokens.ets`、`pageMotionDuration/pageCurve` 的调用点、`edgeEffect`、任何转场时长。市场详情覆盖层仍是原 `pageMotionDuration()`。
6. 若对方也在改 `S1Home.ets`/`S7Market.ets` 的图标字号，**以对方为准**，但请保留：菜单项顺序、`bindSheet` 宿主分配（三处）、`kindMenuLayer` 的层级位置（在 `detailPanel` 之前 `HdsNavigation` 之后）。

---

## §6 未验证 / 已知代价

1. **「握持方式」设置失去可见效果**（必须让产品/负责人拍板）：首页 FAB 与市场三颗悬浮钮都没了，`handSide` 写入的 `fabLeft` 现在没有任何消费方 —— `services/handSide.ets` 仍被 `EntryAbility`（`initHandSide/startHoldingWatch/stopHoldingWatch`）和 `S6Settings` 使用，所以**没有删**，但「设置 → 握持方式」这一行从此不会改变任何界面。修法二选一：删掉设置项（要改 `S6Settings`，本次禁改）或让它只影响未来的悬浮控件。
2. **首页多选态少了「全选/全不选」入口**：按本次规格多选态只放 `[删除][完成]`，`HomeSelectState.toggleAll()` 变成无人调用（方法保留，未删）。若需要，可把「全选」做进底部确认条，或放长按 `完成`。
3. **未在真机验证**（设备离线）：`[多选][＋]` / `[删除][完成]` / 下拉闭合+展开+选中后切列表，这 6 张截图都没抓。§3 是「真机 HDS 实测几何 + 代码推导」，不是本次 dump。恢复设备后建议：
   - `bash engine-ohos/scripts/shot-app.sh --interactive`（人工点界面，回车截一张，产物落 `doc/06-上架材料/screenshots/`）；
   - 或步骤文件里用 `tap 多选` / `tap 导入照片` / `tap 胶片 ▾`（`kindMenuItem` 与 `rawSourceRow` 都写了 `accessibilityText`，`shot-app.sh` 的 `tap` 就是按无障碍文本找控件）；
   - 再用 `uitest dumpLayout` 核对 §3 表里 `x2 = 1206px`、`y ∈ [155,290]px` 是否与实测一致。
4. **下拉展开态的三处交互代价**（已写在 §2.2）：全屏遮罩期间列表不可滚；点标题栏胶囊是「关闭」而非切换；配置钮被遮罩挡住（要先点空白收起）。
5. **`badge.count` 的渲染未验证**：HDS 角标是否会把菜单项节点撑宽从而改变 §3 的左边界，未知；角标文字在 40vp 圆钮上是否可读也未验证。
6. **下拉面板 top 依赖状态栏高度**：`glassBarInset() - 4 = statusBarInset + 56 + 8 - 4`。§3 里的 324px 按 36vp 状态栏算；换机型（44vp 状态栏）面板会随之下移，不会盖住标题行，但也没有再做二次 clamp。
7. **未做**：下拉面板的键盘/无障碍焦点序（只在行上加 `accessibilityText`）；横屏/平板/折叠屏未测；`market_tab` 只在选中时写入，程序内 `kind` 的其它改动路径（目前只有 `selectKind`）不会落盘。
8. RAW 入口从「长按 ＋」变成「点 ＋ 再点第三行」，多一步；`pickRawDocument()` 本体一行未改。

---

## 12 行摘要
1. 首页右上角改成 `[多选] [＋]`，`＋` 最外（主操作在外 + 拇指最近），多选靠内防误触。
2. 多选态右上角 `[删除（垃圾桶图标 + TRASH_RED + 数量角标）] [完成]`，删除仍走底部二次确认。
3. HDS 菜单项无配色/无手势入口 → 「红」只能靠 `SymbolGlyphModifier.fontColor`，长按 RAW 改为导入面板第三行。
4. 首页删掉导入 FAB / 删除 FAB / 握持翻转 / 底部 44vp 让位；卡片多选与长按菜单逻辑未动。
5. 三张面板按「一个组件一张 sheet」重新分宿主：容器 Stack（来源）、HdsNavigation（选胶片）、0×0 锚点（删除确认）。
6. 市场删掉右侧竖排三段胶囊与 `FAB_*`/`SEGMENT_RESERVE` 常量，列表右侧 padding 回到 `SPACE.pageH`。
7. 市场右上角 `[类别下拉 ▾] [配置]`：下拉未展开显示当前类别，展开为页面级三选一面板（遮罩点外收起）。
8. 选中类别 → 切列表 + 退出配置态 + 滚动回顶 + 写 `preferences('latent_market').market_tab`，下次进入沿用。
9. 两页最右控件右边界同为 `屏宽 − 16vp`、垂直同为 `45.9–85.9vp`、高 40vp（真机 HDS 实测几何 + 推导，见 §3）。
10. 门禁全绿：BUILD SUCCESSFUL、tests/arkts 全通过、invisibles/fr-table/market-data 无问题。
11. 与尺寸代理的重叠点已列（图标 22/20/16、面板 168×48、120ms 淡入、`marketRow` padding 行）。
12. 未验证：6 张截图、`badge` 撑宽、遮罩期不可滚、握持设置行失效（需产品决策）、多选「全选」入口消失。
