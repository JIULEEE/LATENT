# 应用市场审核合规修复报告（2026-11-06）

审核四条 → 本报告的对应关系：图标 ≥12vp（§1）、滑动边界反馈（§2）、转场时长分档 + 纯淡入淡出（§3）、
构建与证据（§4）、门禁（§5）、做不到的（§6）。

改动范围：`components/motion.ets`、新建 `model/pageMotionMath.ets`、`pages/*.ets`、
`components/PrintSlider.ets`、`components/sheets/*.ets`、`engine-ohos/tests/arkts/{run.sh,motion.test.mjs}`。
**未改**：引擎/`CMakeLists`/`module.json5`/`app.json5`/`EntryAbility`/`GlassTopBar.ets` 的标题条结构；
版本号仍是 `versionCode 3300 / versionName 0.33.0`（没有升）。

---

## §1 图标审计与修复

扫描面：全仓 `SymbolGlyph(`（20 处）+ 文本字形 `Text('!')`（2 处）+ `Text('✕')`（2 处）= 24 个图形；
另扫 6 处 9–11sp 的小字号文案（见 §1.3）。
`Image(` 全部是照片/封面内容图（`pixmap`、`filmPreviewSrc`、`paperPreviewSrc`、市场封面），
**没有** `$r('app.media…')` 形式的图标，故 `Image` 尺寸不在本条审计范围内。

### §1.1 修复：<12vp 的有语义/可交互图标

| 文件:行 | 用途 | 修复前 | 修复后 | 容器 | 备注 |
|---|---|---|---|---|---|
| `pages/S2Editor.ets:376` | 分屏中线抓握钮左箭头（可拖动） | `fontSize(9)` | `fontSize(12)` | 圆钮 `SPLIT_KNOB` 30→**34**（`pages/S2Editor.ets:119`） | 两枚 12 + space 1 ≈ 25vp，34 圆四周仍留 4.5vp；`position` 用 `SPLIT_KNOB/2` 自动跟随 |
| `pages/S2Editor.ets:379` | 同上右箭头 | `fontSize(9)` | `fontSize(12)` | 同上 | 同上 |
| `pages/S2Editor.ets:2579` | 参数说明入口 `!`（可点，热区 29×29） | `fontSize(10)` | `fontSize(12)` | 圆仍 15（`borderRadius(8)`，`responseRegion` 29×29 不变） | 圆不放大：标签行固定 16/20vp，撑大会把滑杆往下推（见 `PrintSlider.ets:168` 的原注释）；12vp 字形装得下 15 圆 |
| `components/PrintSlider.ets:173` | 参数说明入口 `!`（同上，印相/前期两套滑杆共用） | `fontSize(10)` | `fontSize(12)` | 圆仍 15 | 同上 |
| `pages/EditorGuidePage.ets:279` | 选择类示意方块里的勾（有语义） | `fontSize(10)` | `fontSize(12)` | 方块高 22 | 12 在 22 内仍居中留 5vp |
| `pages/EditorGuidePage.ets:306` | 手势示意胶囊里的「下一步」箭头 | `fontSize(10)` | `fontSize(12)` | 胶囊高 24 | — |
| `pages/S1Home.ets:151` | 首页卡片多选勾（有语义） | `fontSize(13)` | `fontSize(14)` | 圆 22 | 13 已合规，按审核建议值 14 统一 |

### §1.2 已合规、仅记录（未改）

| 文件:行 | 用途 | 当前尺寸 | 容器 |
|---|---|---|---|
| `pages/AboutDetailPage.ets:167` | 行尾「进入」指示 | `TYPE.bodySize` = 15 | 行高 ≥44 |
| `pages/EditorGuidePage.ets:298` | 手势示意图标 | 12 | 行高 24 |
| `pages/EditorGuidePage.ets:351` | 帮助条目行首图标 | 24 | 圆 40 |
| `pages/OnboardingPage.ets:160` | 「导入照片」按钮图标 | 28 | 圆 56 |
| `pages/OnboardingPage.ets:294` | 空状态提示图标 | 16 | — |
| `pages/S1Home.ets:1224` | 首页卡片图标 | 22 | 卡片内 |
| `pages/S1Home.ets:1269` | 「相机原始格式」图标 | 22 | 行内 |
| `pages/S2Editor.ets:1286` | 顶栏返回 | `TYPE.sectionSize + 2` = 19 | 圆 `TOP_BTN` = 38 |
| `pages/S2Editor.ets:1451` | 撤销 / 重做 | 19 | 圆 38 |
| `pages/S2Editor.ets:1892` | 编辑器启动器图标 | 22 | — |
| `pages/S2Editor.ets:2886` | 参数 chip 图标 | 14 | 圆 30 |
| `pages/S6Settings.ets:379` | 设置行尾指示 | 15 | 行高 ≥44 |
| `pages/S7Market.ets:697` | 市场浮钮（FAB） | 22 | 圆 `FAB_SIZE` = 48 |
| `pages/S7Market.ets:1247` | 详情页返回 | 18 | 圆 40 |
| `pages/SettingsPage.ets:35` | 设置页返回 | `TYPE.sectionSize + 4` = 21 | `METRICS.touchMin` = 44 |
| `components/sheets/FilmSheet.ets:169` | 关闭抽屉 `✕` | 18（文本字形） | 44×40 |
| `components/sheets/PaperSheet.ets:161` | 关闭抽屉 `✕` | 18（文本字形） | 44×40 |

### §1.3 审计意见不适用（纯文案，保留）

| 文件:行 | 内容 | 尺寸 | 保留理由 |
|---|---|---|---|
| `pages/S2Editor.ets:2842` | 胶片卡片下的胶片名 | 9 | 文案非图标；卡片宽 58vp，提到 12 必然截断（`Text` 已 `maxLines(1)`） |
| `pages/S2Editor.ets:2898` | 参数 chip 名 | 9 | 同上（chip 宽由 5 列等分） |
| `pages/S2Editor.ets:3007` | 边框卡片名 | 9 | 同上 |
| `pages/S2Editor.ets:3059` | 边框 chip 名 | 9 | 同上 |
| `pages/S2Editor.ets:3115` | 相纸卡片名 | 9 | 同上 |
| `pages/S2Editor.ets:1897` | 启动器图标下的标签 | 11 | 文案非图标 |

> 这些 9sp 文案在真机小字号下确实偏小，但审核意见的对象是**图标**；把它纳入本轮会把卡片行高
> （`CARD_TEXT_H` 26、`deckTotal` 的整套算式）全部推翻，属于独立改动。见 §6。

---

## §2 滑动边界反馈

手段：`List` / `Scroll` / `Grid` 一律 `.edgeEffect(EdgeEffect.Spring)`（横向列表同样）；
`Swiper` 用自身 `effectMode(EdgeEffect.Spring)`（`edgeEffect` 不是 Swiper 的属性）。
全仓 `List|Scroll|Grid|Swiper` 声明共 **25 个**，逐一核过（脚本 `qa_tmp/_edge_scan.py` 扫描后人工复核）：

| # | 容器（`文件:行`） | 类型 | 修复前 | 修复后 | 状态 |
|---|---|---|---|---|---|
| 1 | `components/sheets/FilmSheet.ets:351` | Grid | 无 | `.edgeEffect(Spring)` @363 | 改 |
| 2 | `components/sheets/FilmSheet.ets:372` | Scroll（横向胶片条） | 无 | `.edgeEffect(Spring)` @382 | 改 |
| 3 | `components/sheets/PaperSheet.ets:186` | List | 无 | `.edgeEffect(Spring)` @195 | 改 |
| 4 | `pages/AboutPage.ets:101` | Scroll | 无 | `.edgeEffect(Spring)` @202 | 改 |
| 5 | `pages/AboutDetailPage.ets:208` | Scroll | Spring @403 | 不变 | 已合规 |
| 6 | `pages/DiagnosticsPage.ets:761` | Scroll | 无 | `.edgeEffect(Spring)` @843 | 改 |
| 7 | `pages/EditorGuidePage.ets:77` | List（顶部分组 chip 行） | **`EdgeEffect.None`** | `.edgeEffect(Spring)` @110 | 改（原值直接违规：硬边界无反馈） |
| 8 | `pages/EditorGuidePage.ets:428` | List（组内条目） | Spring @455 | 不变 | 已合规 |
| 9 | `pages/EditorGuidePage.ets:470` | Swiper（组内翻页） | 无 | `.effectMode(Spring)` @481 | 改 |
| 10 | `pages/OnboardingPage.ets:354` | Scroll（每步内容） | 无 | `.edgeEffect(Spring)` @403 | 改 |
| 11 | `pages/OnboardingPage.ets:434` | Swiper（引导 4 步） | 无 | `.effectMode(Spring)` @445 | 改 |
| 12 | `pages/S1Home.ets:1172` | Scroll（首页主区） | Spring @1209 | 不变 | 已合规 |
| 13 | `pages/S1Home.ets:1352` | Scroll（选胶片抽屉） | 无 | `.edgeEffect(Spring)` @1386 | 改 |
| 14 | `pages/S2Editor.ets:1213` | Scroll（直方图抽屉） | 无 | `.edgeEffect(Spring)` @1265 | 改 |
| 15 | `pages/S2Editor.ets:1929` | Scroll（导出面板） | 无 | `.edgeEffect(Spring)` @1938 | 改 |
| 16 | `pages/S2Editor.ets:2814` | List（胶片卡片行，横向） | 无 | `.edgeEffect(Spring)` @2866 | 改 |
| 17 | `pages/S2Editor.ets:2881` | Scroll（参数 chip 行，横向） | 无 | `.edgeEffect(Spring)` @2914 | 改 |
| 18 | `pages/S2Editor.ets:2987` | List（边框卡片行，横向） | 无 | `.edgeEffect(Spring)` @3084 | 改 |
| 19 | `pages/S2Editor.ets:3092` | List（相纸卡片行，横向） | 无 | `.edgeEffect(Spring)` @3139 | 改 |
| 20 | `pages/S6Settings.ets:543` | Scroll（设置页） | 无 | `.edgeEffect(Spring)` @1036 | 改 |
| 21 | `pages/S7Market.ets:968` | List（市场目录） | Spring @992 | 不变 | 已合规 |
| 22 | `pages/S7Market.ets:1093` | List（显示/排序配置） | Spring @1114 | 不变 | 已合规 |
| 23 | `pages/S7Market.ets:1296` | Scroll（详情） | Spring @1364 | 不变 | 已合规 |
| 24 | `pages/S8Storage.ets:425` | Scroll（存储页） | Spring @449 | 不变 | 已合规 |
| 25 | `pages/SampleMatrixPage.ets:366` | Grid（样张矩阵） | 无 | `.edgeEffect(Spring)` @380 | 改 |

统计：**18 改**（其中 1 处由 `None` 改为 Spring）、**7 处本来就用 Spring**（逐个留证：上述 #5/#8/#12/#21/#22/#23/#24）。
全仓 `Refresh(`、`WaterFlow` 计数为 0（本 App 没有下拉刷新容器，无需处理）。

---

## §3 页面转场：时长与曲线

### §3.1 规格（唯一来源 `components/motion.ets`）

| 项 | 修复前 | 修复后 |
|---|---|---|
| 时长 | 进场 160ms / 出场 120ms（固定） | `pageMotionDuration()`：<600vp → **220**、600–840vp → **250**、>840vp → **300**（`model/pageMotionMath.ets`，纯函数，有单测） |
| 位移 | `translate({ y: PAGE_SHIFT_Y })` = 8px 上移 | **删除**（连常量 `PAGE_SHIFT_Y` 一起删，防止被接回去） |
| 透明度 | `.opacity(0)` | `.opacity(0)`（保留，这就是唯一的变化维度） |
| 曲线 | `AnimateParam` 默认（线性/ease） | `pageCurve()` = `curves.springCurve(0, 1, 228, 30)`（临界阻尼弹簧，不过冲） |

选型说明：
- `PageTransitionOptions.curve` 的类型是 `Curve | string | ICurve`（SDK `component/page_transition.d.ts`），
  `springCurve()` 返回 `ICurve` → **类型合法**，无需退到 `Curve.Friction`。
- 没选 `interpolatingSpring` / `springMotion` / `responsiveSpringMotion`：它们自带时长，
  会盖掉显式 `duration`，审核要的 220/250/300ms 就保证不了；`springCurve` 只描述形状，时长仍由我们给。
- 设备尺寸拿不到（审核按英寸分档），用**窗口宽度**近似：手机竖屏 360–430vp、折叠展开/小平板 600–840vp、
  大平板 >840vp。`display` 取宽度失败时落最小档 220ms —— 宁可短一档，也绝不出现 0ms 的单帧切换。
- 出场与进场同档同曲线（原出场 120ms 低于 200ms 下限）。

### §3.2 逐页落地（9 个 @Entry 压栈页 + 2 处全屏覆盖层）

| 位置 | 修复前 | 修复后 |
|---|---|---|
| `pages/S2Editor.ets:2054` | `translate` 位移 + 160ms | `PageTransitionEnter(pageEnter()).opacity(0)` + 分档/弹簧 |
| `pages/S8Storage.ets:418` | 同上 | 同上 |
| `pages/AboutPage.ets:93` | 同上 | 同上 |
| `pages/AboutDetailPage.ets:201` | 同上 | 同上 |
| `pages/DiagnosticsPage.ets:753` | 同上 | 同上 |
| `pages/EditorGuidePage.ets:460` | 同上 | 同上 |
| `pages/OnboardingPage.ets:426` | 同上 | 同上 |
| `pages/SampleMatrixPage.ets:313` | 同上 | 同上 |
| `pages/SettingsPage.ets:66` | 同上 | 同上 |
| `pages/S7Market.ets:1386`（详情全屏覆盖层） | `TransitionEffect.OPACITY.animation({ duration: 160 })` | `duration: pageMotionDuration(), curve: pageCurve()` |
| `pages/S2Editor.ets:2006`（全屏查看层） | **无 transition**（单帧出现/消失） | `TransitionEffect.OPACITY.animation({ duration: pageMotionDuration(), curve: pageCurve() })` |

全仓已无 `TransitionEffect.move/translate/scale/asymmetric`；唯一的 `.translate(` 在
`pages/S2Editor.ets:1966`，是**图片缩放的平移**（双指/拖动），不是页面转场。

### §3.3 `duration(` 全仓清点（`grep -rn "duration(" … | grep -v MOTION.` 后逐条看）

| 位置 | 时长 | 判定 |
|---|---|---|
| `pages/OnboardingPage.ets:442` | Swiper 翻步 220ms | 页面级，220 ≥ 200 → 保留 |
| `pages/EditorGuidePage.ets:478` | Swiper 翻组 `MOTION.tab` = 220ms | 页面级，合规 → 保留 |
| `pages/MainPage.ets:147` | `HdsTabs.animationDuration(MOTION.tab)` = 220ms | 页面级 Tab 切换，220 ≥ 200 → **保持**（注释已写明不用 160 的原因） |
| `pages/S2Editor.ets:268` | 160ms | 控件级：对比时原图淡入 → 保留 |
| `pages/S2Editor.ets:326` | 160ms | 控件级：分屏原图层淡入 → 保留 |
| `pages/S2Editor.ets:801` | `MOTION.settle` = 200ms | 控件级 `animateTo`（分屏线回中）→ 保留 |
| `pages/S7Market.ets:761` | 120ms | 控件级：分类下拉胶囊淡入 → 保留 |
| `pages/S7Market.ets:1445` | 120ms | 控件级：浮钮出现 → 保留 |
| `pages/OnboardingPage.ets:416` | 160ms | 控件级：页码点的宽度动画 → 保留 |

结论：**页面级**转场已无 <200ms 的；保留的 120/160ms 全是控件级微交互（审核意见针对页面切换）。

### §3.4 新增单测

`engine-ohos/tests/arkts/motion.test.mjs`（+ `run.sh` 增加拷贝 `pageMotionMath.ets` 与执行一行）：
覆盖三档常量、边界（359/599/600/840/841）、非法输入（0 / 负数 / NaN / Infinity → 220），
并对 12 个宽度断言「≥200 / ≥250 / ≥300」三条审核硬线。

---

## §4 构建与回读

```
unset MSYS2_ARG_CONV_EXCL MSYS_NO_PATHCONV
bash engine-ohos/scripts/build-hap.sh --app
```
结果：`hvigor BUILD SUCCESSFUL`，`verify-app success`，产物

- `engine-ohos/dist/LATENT-v0.33.0-arm64-sign.hap` 27 044 720 B，sha256 前缀 `0a6f8628`
- HAP 内 `.spv` 44/44，`libs/arm64-v8a/liblatent.so` 1 392 728 B

回读（`unzip -p …hap ets/modules.abc | grep -a -o …`）：

| 字符串 | 次数 | 含义 |
|---|---|---|
| `pageMotionDuration` | 4 | 新 API 已进包（motion.ets 定义 + 3 处页面/覆盖层调用） |
| `pageMotionDurationForWidth` | 2 | 分档纯函数进包 |
| `pageMotionMath` | 3 | 新模块路径进包（证明 import 链解析成功） |
| `PAGE_MS_SMALL` / `PAGE_MS_LARGE` | 各 1 | 分档常量进包（220 / 300 的字面量本身不进字符串池，用常量名 + 单测双重证明） |
| `springCurve` | 1 | 弹簧曲线调用进包 |
| `effectMode` / `edgeEffect` | 各 1 | 边界反馈属性进包 |

---

## §5 门禁

| 门禁 | 命令 | 结果 |
|---|---|---|
| ArkTS 单测 | `bash engine-ohos/tests/arkts/run.sh` | 全部通过；新增 `pageMotionMath: all passed`（末尾追加，未影响既有 8 组） |
| 不可见字符 | `python engine-ohos/scripts/check-invisibles.py .` | 「没有不可见字符」 |
| FR 表 | `python engine-ohos/scripts/check-fr-table.py` | 检查 88 个引用，问题 0 |
| 市场数据（顺手） | `python engine-ohos/scripts/check-market-data.py` | PASS（films 7/7、papers 7/7、frames 10/10） |

---

## §6 未验证 / 遗留

1. **真机手感未测**（无设备）：弹簧曲线的实际观感、`edgeEffect(Spring)` 的回弹幅度、
   分屏圆钮 30→34 后与 1.5vp 中线的视觉对齐，都只有编译期与代码级证据。
2. **平板档（250/300ms）没有对应设备**：分档逻辑由单测覆盖，但没在 600–840vp / >840vp 真机上跑过。
   若某台设备 `display.getDefaultDisplaySync().width` 返回的是 px 而非 vp（`px2vp` 会换算，已按此写），
   换算错误会直接落到档位上——这点只能真机确认。
3. **`springCurve` 在 `pageTransition` 的运行时表现**：类型合法（`ICurve`）且编译通过，
   但「弹簧不过冲是否会让淡入看起来'回退'」需肉眼确认；若不合适，改 `pageCurve()` 一行即可换 `Curve.Friction`。
4. **9sp 卡片文案**（`pages/S2Editor.ets:2842/2898/3007/3059/3115`）未改：属文案非图标，
   放大要重算 `CARD_TEXT_H`/`deckTotal` 整套卡片高度，超出本次审核范围，建议单独立项。
5. **`SPLIT_KNOB` 热区**：圆钮 34vp（<44），命中区靠外层整幅画布的 `Row`（`pages/S2Editor.ets:395` 起）
   铺满整幅画布承接拖动，未再单独核 44vp 触控尺寸（那是另一条审核维度，本轮未涉及）。
6. `qa_tmp/_edge_scan.py` 是本轮临时扫描脚本（`Scroll` 缩进异常的 `DiagnosticsPage.ets:761` 会误报缺失，
   已人工确认 `.edgeEffect` 在 `:843`），未纳入门禁。

---

## 摘要（最后 15 行）

1. 图标：7 处 <12vp 的有语义图标全部提到 ≥12（9→12 两枚、10→12 四处、13→14 一处），分屏圆钮 30→34 防挤。
2. 图标：另有 17 处本就 ≥12vp，逐行记录在案；7 处 9–11sp 卡片文案判定为「非图标」，保留并写明理由。
3. 边界反馈：全仓 25 个 List/Scroll/Grid/Swiper 全覆盖；18 处新加 Spring（含 1 处 `EdgeEffect.None` 直接违规），7 处原有 Spring 逐个留证。
4. Swiper 用 `effectMode(EdgeEffect.Spring)`（`edgeEffect` 不是它的属性）；全仓无 Refresh/WaterFlow。
5. 转场时长：`pageMotionDuration()` 按窗口宽度分档 220 / 250 / 300ms，非法输入兜底 220ms，不留 0ms 单帧。
6. 转场曲线：`curves.springCurve(0,1,228,30)`（临界阻尼、不过冲），`ICurve` 与 `PageTransitionOptions.curve` 类型相容。
7. 转场形态：删掉 `translate` 与 `PAGE_SHIFT_Y`，9 个压栈页只剩 `.opacity(0)` → 纯淡入淡出。
8. 出场 120ms → 与进场同档（原值低于 200ms 下限）；`S7Market` 详情层 160ms、`S2Editor` 全屏层「单帧」各补上合规转场。
9. `MainPage` 的 `HdsTabs.animationDuration(MOTION.tab)` = 220ms 保持不动，注释已说明为何不用 160。
10. 页面级已无 <200ms；保留的 120/160ms 都是控件级微交互（下拉胶囊、浮钮、页码点、图片淡入）。
11. 构建通过：`build-hap.sh --app` → `LATENT-v0.33.0-arm64-sign.hap`，sha256 `0a6f8628…`，verify-app success。
12. 回读 `modules.abc` 命中 `pageMotionDuration`(4)、`pageMotionDurationForWidth`(2)、`pageMotionMath`(3)、`springCurve`(1)、`effectMode`(1)。
13. 门禁：ArkTS 单测全绿（含新增 `pageMotionMath: all passed`）、`check-invisibles` 干净、`check-fr-table` 0 问题。
14. 未验证：真机触感、平板两档、弹簧观感、9sp 文案可读性（§6 已列明，均无设备/超范围）。
15. 未触红线：引擎、`CMakeLists`、`module.json5`、`app.json5`、`EntryAbility`、`GlassTopBar` 结构一律未改，版本号未升。
