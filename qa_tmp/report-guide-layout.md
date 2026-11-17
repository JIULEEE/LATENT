# 编辑界面说明页（EditorGuidePage）—— chip 行黑底 / 标题残影修复报告

分支：R10 布局尾单（真机离线：代码 + 编译交付）
改动范围：**只改** `app/entry/src/main/ets/pages/EditorGuidePage.ets`
未改：`model/editorGuide.ets`（另一子代理在改 41 条文案）、其它 `pages/*`、`components/GlassTopBar.ets`、`components/EdgeFade.ets`、版本号。

用户原话（2026-11-06，附截图）：「编辑界面那个顶部的那一块…在滑动内容的时候那个按钮周边都是黑色的，那一排都是黑色的」。
截图现象：玻璃标题条区域有残影字形/模糊色块，标题「编辑界面说明」压在残影上；下方 chips 行（界面与顶栏 8 / 胶片 2 / 印相 9 / 前期 17…）整排底色是纯黑，圆角胶囊悬浮在黑块上。

---

## §1 现状（改前，行号为改前文件）

```
$ grep -n "chips\|HdsNavigation\|glassTitleBar\|Swiper\|Scroll\|List\|backgroundColor\|glassBarInset" \
    app/entry/src/main/ets/pages/EditorGuidePage.ets
77:      List({ space: SPACE.s, scroller: this.chipScroller }) {        // chip 行 = 横向 List（不是 Scroll）
94:            .backgroundColor(this.groupIndex === index ? DARK.accent : DARK.bgRaised)
105:      .alignListItem(ListItemAlign.Center)
118:    .margin({ top: glassBarInset() })
120:    .backgroundColor(DARK.bgBase)          ← chip 行整条的不透明底
398:      Row().width('100%').height(glassBarInset() + CHIP_BAR_H + SPACE.s)   // 列表内让位 spacer
466:    HdsNavigation() {
467:      // Stack 而不是 Column…
470:        Swiper() {                                               ← 滚动容器被 Stack 包着
497:      .backgroundColor(DARK.bgBase)
502:    .titleBar(glassTitleBar('编辑界面说明', `${guideEntryCount()} 条 · 左右滑动换分组`, this.hasImmersive))
506:    .backgroundColor(Color.Transparent)
```

三条事实：

1. **chip 行是一条不透明色带**：`chipBar()` 的根 `Column` 写死 `.backgroundColor(DARK.bgBase)`（改前 `:120`），高度 `CHIP_BAR_H = 44`、`margin({ top: glassBarInset() })`（`:118`），宽度 100%。它压在 Swiper 之上（`Stack` 第二个子节点，`:493`）。
2. **`HdsNavigation` 的直接子节点是 `Stack`**（`:467`），不是滚动容器；`Swiper` 在 Stack 里面（`:470`）。
3. **让位是「列表内部 spacer」**：每个分组页的 `List` 第一项是 `height(glassBarInset() + CHIP_BAR_H + SPACE.s)` 的空 `Row`（`:398`），所以内容原点仍是窗口 y=0，可以穿到玻璃条底下。

改前纯黑字面量检查（本来就不是 `#000000`，这很关键）：

```
$ grep -n "0x000000\|'#000000'\|Color.Black" app/entry/src/main/ets/pages/EditorGuidePage.ets
（无匹配，exit=1）
```

## §2 黑底根因

**根因 A：chip 行的「不透明页面底色」在滚动时被读成一整块纯黑矩形。**

- `DARK.bgBase = '#0B0B0C'`（`app/entry/src/main/ets/theme/tokens.ets:33`）。在 OLED 真机上这基本等于纯黑；而滚过的卡片是 `DARK.bgSurface = '#141416'`（`:34`）——两者并排时，chip 条明显更黑。
- 更要紧的是**形状**：`bgBase` 铺满 100% 宽 × 44vp 高、上下没有过渡，卡片流被这条直边横切，主观上就是「整排黑块 + 胶囊浮在黑块上」。原注释写的设计意图（`chipBar()` 头：「底不透明，滚上来的卡片不会从 chip 缝里透出来」）正是这个现象的来源——它保护了 chip 可读性，代价是把滚动内容硬挡住了。
- 因此这不是「某处多写了一层 `#000000`」，而是**用整页底色当遮罩层**的用色错误；`maskExtraHeight` 也没参与：`GlassTopBar.ets` 里 v0.30.4 已经把它删掉（只剩注释），真机条子的磨砂完全靠 `systemMaterialEffect` + `scrollEffectOpts`。

**根因 B：标题条残影 = 条子「全透明」但磨砂从未被触发。**

- `glassTitleBar()` 在 `withMaterial` 时把条底写成 `'rgba(0,0,0,0.00)'`（`components/GlassTopBar.ets:139`），雾面完全由 HDS 的 `IMMERSIVE_GRADIENT_BLUR` 给。
- 而 HDS 要靠「内容在条下滚动」这个信号才会画那层磨砂；本页 `HdsNavigation` 的直接子节点是 `Stack`（改前 `:467`），滚动发生在更里层的 `List`，HDS 拿不到这个信号，条子就停在 `originalStyle` 那档**全透明**上 → 卡片/字形原样透上来，就是截图里的「残影字形 / 模糊色块」。
- 这与 S6Settings / AboutPage 的写法正好相反：那两页是 `HdsNavigation() { Scroll() { … } }`，直接子节点就是滚动容器（`pages/S6Settings.ets:386-388`、`pages/AboutPage.ets:101-103`），软边一律放在 `HdsNavigation` **外面**当兄弟层。

**排除项：`padding` 没有缺失。** chip 行 `margin top = glassBarInset()`（`:118`）、内容 spacer = `glassBarInset() + CHIP_BAR_H + SPACE.s`（`:398`）都在，103/64 双分支由 `glassBarInset()` 统一给（`statusBarInset() + 56 + 8`）。标题「压住 chips」是 B 的观感结果（全透明条 + 条下就是 chips/卡片的字），不是让位算错。

## §3 改动（单文件）

`app/entry/src/main/ets/pages/EditorGuidePage.ets`

1. **chip 行底色归零**（`:161`）：
   ```ts
   .margin({ top: glassBarInset() })
   .alignItems(HorizontalAlign.Start)
   // v0.31.0：不再画不透明底（见本函数头注释）。
   .backgroundColor(Color.Transparent)
   ```
   横滑能力一行未动：仍是 `List({ space: SPACE.s, scroller: this.chipScroller })` + `.listDirection(Axis.Horizontal)` + `.edgeEffect(EdgeEffect.Spring)` + `.height(CHIP_BAR_H)`。`scrollToIndex` 的 chip 跟随逻辑（`syncChipScroll`）原样保留。

2. **新增 `chipScrim()` 软底**（`:173-186`，`@Builder`）：
   ```ts
   Column()
     .width('100%')
     .height(CHIP_SCRIM_H)
     .linearGradient({
       angle: 180,
       colors: [[CHIP_SCRIM_SOLID, 0], [CHIP_SCRIM_SOFT, 0.55], [CHIP_SCRIM_CLEAR, 1]]
     })
     .margin({ top: glassBarInset() - GLASS_BAR_BREATH })
     .hitTestBehavior(HitTestMode.None)
     .accessibilityLevel('no')
   ```
   常量（`:63-71`）：
   ```ts
   const CHIP_SCRIM_H = GLASS_BAR_BREATH + CHIP_BAR_H + SPACE.s;   // 8 + 44 + 8 = 60
   const CHIP_SCRIM_SOLID = withAlpha(DARK.bgBase, 0.94);
   const CHIP_SCRIM_SOFT  = withAlpha(DARK.bgBase, 0.58);
   const CHIP_SCRIM_CLEAR = withAlpha(DARK.bgBase, 0);
   ```
   起点 = 玻璃条下沿（与 `EdgeFade.ets` 的 `edgeFadeTopInset()` 同一算式），终点 = chip 行下沿再 8vp：卡片是「淡出」，chip 行下沿没有硬边。**没有复用 `EdgeFadeTop()`**，因为它只盖条下 14vp，盖不到 chip 行，会留下 chip 行自己的硬边（理由写进该 Builder 的注释）。没有改 `components/EdgeFade.ets`，`withAlpha()` 在页内复制了 5 行并在注释里写明出处，避免动共享组件。

3. **结构：`HdsNavigation` 直接子节点改成滚动容器**（`:529-575`）：
   ```ts
   Stack({ alignContent: Alignment.Top }) {
     HdsNavigation() {
       Swiper() { ForEach(EDITOR_GUIDE, …) }   // ← 直接子节点 = 滚动容器
       …
     }
     …
     this.chipScrim()     // 软底：内容之上、chip 行之下
     this.chipBar()       // chip 行：最上层
   }
   .width('100%').height('100%').backgroundColor(DARK.bgBase)
   ```
   Swiper 的 `.index()/.onChange()/.onAnimationEnd()`、`pickGroup()`、`syncChipScroll()` 一字未改（双向同步逻辑不变）。`glassTitleBar('编辑界面说明', …)` 与 `ignoreLayoutSafeArea` 原样。

4. **间距**：chips 行与内容之间仍是 `SPACE.s = 8vp`（列表内 spacer `glassBarInset() + CHIP_BAR_H + SPACE.s`，`:462`，未改）；软底在 chip 行下沿之后再淡 8vp，与这个间距对齐。

5. 文件头新增两条 v0.31.0 说明（为什么不再用不透明底、为什么直接子节点必须是滚动容器）。

## §4 验收

① 纯黑归零：

```
$ grep -n "0x000000\|'#000000'\|Color.Black" app/entry/src/main/ets/pages/EditorGuidePage.ets
（无匹配，exit=1）
```

② 结构证据（`grep -n "HdsNavigation() {" -A 3`，`EditorGuidePage.ets:533-538`）：

```ts
533:      HdsNavigation() {
534:        Swiper() {
535:          ForEach(EDITOR_GUIDE, (group: GuideGroup, index: number) => {
536:            this.groupPage(group, index)
537:          }, (group: GuideGroup) => group.title)
538:        }
```

chips 行底色值：`EditorGuidePage.ets:161 .backgroundColor(Color.Transparent)`；chip 胶囊自身 `#E8A33D`（选中）/ `#1B1B1E`（未选中）不变。

③ 编译 + 门禁：

```
$ bash engine-ohos/scripts/build-hap.sh --app          → exit=0
  hvigor BUILD SUCCESSFUL in 10 s 355 ms
  Digest verify result: true / verify: Verify success
  HAP 内 .spv: 44（期望 44）
  dist/LATENT-v0.33.0-arm64-sign.hap  sha256 641e4758  26M
  WARN 281 条，EditorGuidePage 相关 0 条（改前全量 282 条）

$ bash engine-ohos/tests/arkts/run.sh                  → exit=0，PASS 12/12
$ python engine-ohos/scripts/check-invisibles.py .      → exit=0，没有不可见字符
```

`modules.abc` 回读：`grep -a -c "chipScrim" …/loader_out/default/ets/modules.abc` → `2`（定义 + 调用），即编译进包的是这一版。

④ 防回退：

| 约束 | 结果 |
|---|---|
| `glassBarInset()` 103 / 64 双分支 | 未改 `components/GlassTopBar.ets`；页面继续 `glassBarInset()` 取让位 |
| `EdgeFade` 在别的页面的接入 | 未改 `components/EdgeFade.ets`，其它页 import 不受影响 |
| chip 行横滑 + `scrollToIndex` | `List` + `Scroller` + `Horizontal` + `Spring` 原样 |
| Swiper ↔ chips 双向同步 | `groupIndex` 单一状态、`onChange` / `pickGroup` / `syncChipScroll` 原样 |
| 版本号 | 未动（HAP 仍是 v0.33.0） |

## §5 未验证 / 已知缺口

1. **真机 0 台**：软底三档（0.94 / 0.58 / 0）的实际观感、chip 行下沿 8vp 的淡出是否够「软」、以及 OLED 上卡片从软底里透出来的强度，全部**未在真机确认**；数值是按「条下沿必须压得住标题区、chip 行下沿必须归零」推的，真机若仍偏黑，把 `CHIP_SCRIM_SOFT` 从 0.58 加到 0.7 即可（单常量）。
2. **磨砂是否真的回来了**：本轮只把直接子节点从 `Stack` 换成 `Swiper`。如果 HDS 的滚动信号要求**竖向**滚动容器（Swiper 是横向），条子可能仍是全透明；那种情况下唯一的彻底解法是把 chip 行改成每个分组 `List` 的 `sticky` 表头（`List().sticky(StickyStyle.Header)` + `ListItemGroup`），属于结构调整，本轮按「只动视觉」的要求没做。
3. **软底与卡片的重叠**：chip 行中部 alpha≈0.58，卡片滚过时可能在胶囊缝隙里露出半透明的字形；胶囊本身不透明，可读性不受影响，但「缝隙里透字」需要真机看一眼是否接受。
4. **底部仍为硬切**：本页没接 `EdgeFadeBottom()`（R10 报告 §6 已列为缺口），末尾提示行滚到底仍被窗口硬切。
5. **未做元素级几何取证**：离线无 `dumpLayout`，`glassBarInset() - GLASS_BAR_BREATH`（条下沿 95vp / 56vp）与 chip 行 `margin top`（103vp / 64vp）之间那 8vp 是否与真机条子下沿逐像素对齐，仍靠 `GlassTopBar.ets` 里的实测注释背书。

---

## 摘要（10 行）

1. 现象两件事：chips 行整排「纯黑」、玻璃标题条里有残影字形压在标题「编辑界面说明」上。
2. 黑底不是字面量 `#000000`（grep 改前改后都是 0 命中），是 `chipBar()` 根 `Column` 写了 `.backgroundColor(DARK.bgBase)`（`#0B0B0C`）——一条 100% 宽、44vp 高、上下无过渡的不透明色带。
3. 卡片是 `bgSurface #141416`，滚过时被这条直边横切，所以主观上是「整排纯黑 + 胶囊浮在黑块上」。
4. 残影根因：`glassTitleBar()` 在有材质时条底是 `rgba(0,0,0,0)`，雾面全靠 HDS 的 `IMMERSIVE_GRADIENT_BLUR`；而本页 `HdsNavigation` 的直接子节点是 `Stack`，HDS 收不到「内容在条下滚动」的信号，条子一直是全透明。
5. 修法一：chip 行底色改 `Color.Transparent`（`EditorGuidePage.ets:161`），横滑 List / Scroller / Spring 一行未动。
6. 修法二：新增 `chipScrim()`（`:173`）—— 从玻璃条下沿的 `bgBase 0.94` 渐变到 chip 行下沿之后 8vp 的 `0`，高度 `CHIP_BAR_H + 8 + 8 = 60`，`HitTestMode.None`，卡片淡出而不是被硬切。
7. 修法三：`HdsNavigation` 直接子节点改成 `Swiper`（`:533-534`），chip 行与软底挪到外面当兄弟层 —— 与 S6Settings / AboutPage 的 EdgeFade 摆法一致；Swiper↔chips 同步逻辑零改动。
8. 间距：chips 行与内容仍是 8vp（`SPACE.s`，列表内 spacer `glassBarInset() + CHIP_BAR_H + SPACE.s`），软底在 chip 行下多淡 8vp 与之对齐。
9. 验收：纯黑 grep 0；结构 `HdsNavigation { Swiper }`；`build-hap.sh --app` exit=0（HAP sha256 641e4758、`.spv` 44/44、页面零告警）；`tests/arkts/run.sh` PASS 12/12；`check-invisibles.py` exit=0；`modules.abc` 含 `chipScrim` ×2。
10. 未验证：真机观感、软底三档数值、HDS 磨砂是否因 Swiper 是横向容器仍不触发（那是下一步 sticky 表头方案的触发条件）、本页仍无 `EdgeFadeBottom`。
