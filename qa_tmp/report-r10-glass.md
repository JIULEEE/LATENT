# R10 玻璃一致性报告（顶栏统一 + 滚动边缘淡出）

分支：R10 质量批次 / 真机离线交付（代码 + 编译 + 门禁）
版本号：**未改动**（`app/entry/src/main/module.json5`、`AppScope/app.json5` 一律未碰）
改动范围：`components/GlassTopBar.ets`、新建 `components/EdgeFade.ets`、`theme/tokens.ets`、`pages/*`（顶栏与滚动容器两处）

---

## §1 审计：15 个页面 × 顶栏实现 × 是否真玻璃

审计命令（原样执行）：

```
grep -n "HdsNavigation\|hideTitleBar\|glassTitleBar\|pageTitle\|backgroundColor(.*0x\|#0B0B0C" \
  app/entry/src/main/ets/pages/*.ets app/entry/src/main/ets/components/*.ets | head -60
```

「真玻璃」的定义按本轮口径：`titleBar(glassTitleBar(...))` + `glassTitleBar()` 内的 `backgroundColor 'rgba(0,0,0,0.00)'` + `scrollEffectOpts: { enableScrollEffect: true, scrollEffectType: ScrollEffectType.IMMERSIVE_GRADIENT_BLUR }` + `systemMaterialEffect: { IMMERSIVE, EXQUISITE }` 四项齐全，且 `HdsNavigation` 的直接子节点就是滚动容器（内容才能穿到条下）。

| # | 页面（`app/entry/src/main/ets/pages/`） | 顶栏实现 | 真玻璃 | 本轮动作 |
|---|---|---|---|---|
| 1 | `S0Splash.ets`（86 行） | 无顶栏（字标页，`build` 只有字标 + 渐变） | — 不适用 | 无（不需要顶栏） |
| 2 | `MainPage.ets`（164 行） | `HdsTabs` + 悬浮胶囊（`GlassBottomTail`），不自持标题栏 | — 不适用 | 无（每个 Tab 内的页各自带玻璃条） |
| 3 | `S1Home.ets:1404` | `HdsNavigation` + `:1468 .titleBar(glassTitleBar(...))` | ✅ 是 | 核对 `enableScrollEffect/scrollEffectOpts` 与 `rgba(0,0,0,0.00)` → 均由 `glassTitleBar()` 统一给出，无缺失；加滚动软边 `:1515-1516` |
| 4 | `S7Market.ets:1411` | `HdsNavigation` + `:1423 glassTitleBar('市场', ...)` | ✅ 是 | 同上，无缺失；加软边 `:1437-1438`（层级压在 `kindMenu`/详情面板之下） |
| 5 | `S6Settings.ets:386` | `HdsNavigation` + `:835 glassTitleBar('设置', ...)`，`:839 .hideTitleBar(!this.showHeader)` | ✅ 是 | 加 `@Param showBack`、`.hideBackButton(!this.showBack)`、根下沉进 `Stack`（为软边）；加软边 `:846-847` |
| 6 | `SettingsPage.ets`（44 行，压栈页） | **原自绘**：`nav()` 行 = `DARK.bgSurface` + `backgroundBlurStyle(BlurStyle.COMPONENT_THICK)` + `height(56 + statusBarInset)` | ❌ **否**（厚模糊 ≠ 沉浸材质；无 `rgba(0,0,0,0.00)`、无滚动效果） | **删自绘行**，改为 `S6Settings({ showHeader: true, showBack: true })` → 与 Tab 内设置同一份真玻璃 |
| 7 | `S8Storage.ets:428` | `HdsNavigation` + `:458 glassTitleBar('存储与清理', ...)` | ✅ 是 | 加软边 `:467-468`（根下沉进 `Stack`） |
| 8 | `PrivacyPage.ets:93` | `HdsNavigation` + `:175 glassTitleBar('隐私与数据', '', ...)` | ✅ 是 | 无软边（`HdsNavigation` 直接子节点是 `Column`，本页不滚动） |
| 9 | `OnboardingPage.ets:432` | `HdsNavigation` + `:482 glassTitleBar('使用指南', ...)`，`:481 .hideBackButton(!this.replay)` | ✅ 是 | 无（分步翻页由按钮驱动，不滚动） |
| 10 | `EditorGuidePage.ets:466` | `HdsNavigation` + `:502 glassTitleBar('编辑界面说明', ...)` | ✅ 是 | 无（同上，内容为分组卡片横滑） |
| 11 | `AboutPage.ets:101` | `HdsNavigation` + `:212 glassTitleBar('文档与许可', ...)` | ✅ 是 | 加软边 `:219-220` |
| 12 | `AboutDetailPage.ets:236` | `HdsNavigation` + `:469 glassTitleBar('关于', v...)` | ✅ 是 | 无（本报告未纳入 6 页软边名单，见 §6） |
| 13 | `DiagnosticsPage.ets:759` | `HdsNavigation` + `:870 glassTitleBar('引擎诊断', ...)` | ✅ 是 | 无（见 §6） |
| 14 | `SampleMatrixPage.ets:337` | `HdsNavigation` + `:393 glassTitleBar('样张矩阵', ...)` | ✅ 是（v0.30.0 起；更早是自绘行） | 加软边 `:400-401`（根下沉进 `Stack`） |
| 15 | `S2Editor.ets`（3996 行） | **自绘** `@Builder topBar()`（约 `:1297` 起）= 返回钮 + Blank + 撤销/重做/导出三圆钮，`height(60 + statusBar)`，**原 `backgroundColor` 未设（透明）** | ❌ **否**（无磨砂、无滚动穿透、无副标题） | **只改颜色**：`.backgroundColor(DARK.glassFallback)` + javadoc 记录方案 A 与差异；参数区/卡片行/胶囊/分屏一行未动 |

额外 1 处「自绘标题行」但**不算页面标题栏**：`S7Market.ets:1279-1312` `@Builder detailPanel()` 的「← 材料详情」行（`height(56 + statusBarInset)`）。它是**同页全屏覆盖层**的面板头（不是压栈页面），圆钮已经用 `glassColor()`/`glassBlur()`，与整页玻璃同一套色板；覆盖层里没有 `HdsNavigation` 的落点（HDS 标题栏不能作为 Stack 子节点使用），故保留，作为有意例外记录在案。

---

## §2 统一：二级页全部走 `glassTitleBar()`

### 2.1 删除的唯一自绘标题行：`SettingsPage.ets`

改前（自绘假玻璃，82 行）：

```ts
@Builder nav() {
  Row() {
    Stack() { SymbolGlyph($r('sys.symbol.chevron_left')) }   // 40vp 圆钮
    Text('设置')                                             // 居中标题
  }
  .height(56 + this.statusBarInset)                          // 自己算状态栏
  .backgroundColor(DARK.bgSurface)
  .backgroundBlurStyle(BlurStyle.COMPONENT_THICK)            // 厚模糊，不是液态玻璃
  ...
}
```

改后（44 行）——压栈页复用 `S6Settings`，`showHeader` 让它出条子、`showBack` 让它出返回键：

```ts
Stack() {
  S6Settings({ showHeader: true, showBack: true, storageRev: this.storageRev })
}
.width('100%')
.height('100%')
.backgroundColor(DARK.bgBase)
```

- 为什么还包一层 `Stack`：`@Entry` 的 `build` 根节点必须是容器组件（首编译即报 `10905210 ... the 'build' method can have only one root node, which must be a container component`）。
- `pageTransition()`/`onPageShow()`/`storageRev` 全保留；`pageTransition` 是结构方法，自动生效，不需要挂在节点上。

### 2.2 `S6Settings.ets` 支撑压栈页

- 新增 `@Param showBack: boolean = false;`（`MainPage` 的 Tab 内不传 → 藏返回键，行为与改前 `hideBackButton(true)` 完全一致）。
- `.hideBackButton(!this.showBack)`（`:834`）。
- 根 `HdsNavigation` 下沉进 `Stack()`（**未重排缩进**，避免 850 行文件产生无意义 diff；`SampleMatrixPage` 已有同样写法先例），`Stack` 收尾 `.backgroundColor(DARK.bgBase)`。

### 2.3 首页/市场核对结果

`S1Home.ets`、`S7Market.ets` 的条子都由 `glassTitleBar()` 生成，`glassTitleBar()` 内部四件套齐全（`components/GlassTopBar.ets`）：

| 项 | 位置 | 首页 | 市场 |
|---|---|---|---|
| `backgroundColor 'rgba(0,0,0,0.00)'`（透明条底，内容能透上来） | `glassTitleBar()` 内 originalStyle / scrollEffectStyle 双写 | ✅ | ✅ |
| `scrollEffectOpts.enableScrollEffect: true` | 同上，`withMaterial` 为真时 | ✅ | ✅ |
| `scrollEffectType: IMMERSIVE_GRADIENT_BLUR` | 同上 | ✅ | ✅ |
| `systemMaterialEffect { IMMERSIVE, EXQUISITE }` | 同上 | ✅ | ✅ |

即：**无需补**（本轮没有发现缺失项）；两页真正的缺口是「内容硬切」，由 §4 的软边补。

### 2.4 玻璃条参数一行未动（防回退自检）

- `glassBarInset()` = `statusBarInset() + 56 + 8` → 状态栏可见时 **103**、隐藏系统栏时 **64**（双分支保持）。
- `GLASS_BAR_TITLE_H = 56`、`GLASS_BAR_BREATH = 8`（本轮只把 `GLASS_BAR_BREATH` 从 `const` 提升为 `export const`，值不变，供 `EdgeFade.ets` 做减法）。
- `GLASS_FALLBACK_BG` 由字面量 `'#0B0B0C'` 改为 `DARK.glassFallback`（同值，语义化），`tokens.ets` 新增 `ColorTokens.glassFallback = '#0B0B0C'`（注释标明「值恰与 `bgBase` 相同，但语义是玻璃条色板」）。
- `avoidLayoutSafeArea: true`、`GLASS_SAFE_AREA_TYPES/EDGES`、`safeBottomInset()` 保持原样 → 「沉浸全屏」开关行为不变。

---

## §3 编辑器（`S2Editor.ets`）：一致性判断与两个方案

### 3.1 现状差异（改前）

| 维度 | 其它页（真玻璃条） | `S2Editor` 自绘行 |
|---|---|---|
| 底色 | `rgba(0,0,0,0.00)` + 沉浸磨砂 | **未设**（透明）→ 全屏/导出层叠上来时透出下层内容 |
| 高度 | 56 + 8 呼吸 = 64（+状态栏） | 60 + 状态栏 |
| 文本 | 主标题 + 副标题 | 无文字，只有 4 个 44vp 圆钮 |
| 滚动穿透 | 内容穿到条下并磨砂 | 无（照片区紧贴，不滚） |

结论：**不是"颜色错了"，而是"没有底色"**——顶栏在正常态看不出差别（下面就是 `bgBase` 的页背景），一旦 `exportOpen` / 大图浮层叠上来，顶栏那 60vp 会透出下层内容，与其它页的黑色条带不一致。

### 3.2 方案

- **方案 A（本轮采用）** 保持自绘，只对齐色板：`.backgroundColor(DARK.glassFallback)`（玻璃条兜底底色，当前 `#0B0B0C`）；圆钮继续 `DARK.bgSurface` + `DARK.lineStrong`（与其它页「卡片 = `bgSurface`」同一套 token）。
  理由：本页顶栏下面紧接参数区（84vp）/卡片行/胶囊分屏逻辑，换 HDS 会重新分配整页高度；且 R10 期间同类正改本页中断处理，本页布局不许动。风险最小的对齐就是"把缺的底色补上"。
- **方案 B（未采用）** 换 `HdsNavigation` + `glassTitleBar('编辑', 片名, hasImmersive)`：视觉最一致（真磨砂 + 副标题），但要重算 84vp 参数区与 57vp 胶囊底的整体高度、`avoidLayoutSafeArea` 会重新分配安全区、顶部圆钮需改成 `menus` 里 3 个 `SymbolGlyph`（HDS 菜单项 40vp，比现在的 44vp 小），且返回键的点击链路（`leaveEditor()` 的配方落盘）要改到 `onBackPress`/`navDestination` 上——属于布局级改动，不在本轮允许范围。

### 3.3 仍然存在的差异（如实记录）

无 `IMMERSIVE_GRADIENT_BLUR` 磨砂、无滚动穿透（本页内容不滚到条下，所以软边也不适用）、高 60（非 56+8）、无副标题。这四项是"自绘"的固有代价，方案 A 不消除它们，只消除"底色不一致"。

---

## §4 滚动边缘淡出：`components/EdgeFade.ets`

### 4.1 为什么是渐变蒙层，不是 mask

- ArkUI 的 `mask()` 只接受形状/图片，**不支持渐变**；`backgroundBlurStyle` 的 mask 同理，做不出"线性淡出"。
- 早前尝试过"给内容塞 padding 让出软边高度"（v0.30.2 的 `maskExtraHeight` 路子），结果是底部多出一条悬空压暗带——因为底部安全区之上还有胶囊，让位高度和胶囊底（57vp）打架。本轮改为**满屏压一层、只画边缘一条**，不碰任何布局尺寸。

### 4.2 实现（`app/entry/src/main/ets/components/EdgeFade.ets`，92 行）

```ts
export const EDGE_FADE_H = 14;                       // 12–16vp 区间取中

const FADE_SOLID = withAlpha(DARK.bgBase, 1);         // 'rgba(11,11,12,1)'
const FADE_CLEAR = withAlpha(DARK.bgBase, 0);         // 'rgba(11,11,12,0)'

export function edgeFadeTopInset(): number {          // 起点 = 玻璃条下沿（减掉 8vp 呼吸）
  return Math.max(0, glassBarInset() - GLASS_BAR_BREATH);
}
export function edgeFadeBottomInset(): number { return 0; }   // 贴窗口底边，不做安全区让位

@Builder export function EdgeFadeTop() {              // :54-72
  Column() {
    Column().width('100%').height(EDGE_FADE_H)
      .linearGradient({ angle: 180, colors: [[FADE_SOLID, 0], [FADE_CLEAR, 1]] })   // 实 → 透
    Blank()
  }
  .width('100%').height('100%').padding({ top: edgeFadeTopInset() })
  .hitTestBehavior(HitTestMode.None)                  // 只画不接触摸
  .accessibilityLevel('no')
}

@Builder export function EdgeFadeBottom() {           // :75-92，方向相反（透 → 实）
  ... .linearGradient({ angle: 180, colors: [[FADE_CLEAR, 0], [FADE_SOLID, 1]] })
  .padding({ bottom: edgeFadeBottomInset() })
  .hitTestBehavior(HitTestMode.None).accessibilityLevel('no')
}
```

细节说明：

- `withAlpha()`：`linearGradient` 的 colors 不吃 ArkUI 的 8 位 hex 写法，这里用 `Number.parseInt` 拆 rgb 再拼 `rgba()`，颜色来源仍是 `DARK.bgBase` 单一 token（改主题只改一处）。
- 两端同色不同透明度 → 视觉上是"淡出到页面底色"，不是"加一条灰带"。
- **必须是滚动容器的兄弟**：蒙层塞进 `HdsNavigation` 里会破坏"直接子节点是滚动容器"这个沉浸材质前提（条子会退化成普通色块）。因此 6 个页面都是「`Stack { HdsNavigation{...}; EdgeFadeTop(); EdgeFadeBottom() }`」。
- 层级：一律排在 `HdsNavigation` **之后**（后画的盖在上面），但仍在 toast / 遮罩 / 详情面板**之前**——提示与面板必须能盖住软边。
- `hitTestBehavior(HitTestMode.None)` + `accessibilityLevel('no')`：满屏压层不截手势、不进读屏焦点。

### 4.3 6 个接入点

| 页面 | 位置 | 说明 |
|---|---|---|
| `pages/S1Home.ets` | `:1515-1516` | 内层 `Stack` 内、toast 与导入遮罩之下 |
| `pages/S7Market.ets` | `:1437-1438` | `kindMenu` / 详情面板之下 |
| `pages/S6Settings.ets` | `:846-847` | 根下沉进 `Stack` 之后追加 |
| `pages/S8Storage.ets` | `:467-468` | 同上（根下沉进 `Stack`） |
| `pages/AboutPage.ets` | `:219-220` | toast 之前 |
| `pages/SampleMatrixPage.ets` | `:400-401` | 同上（根下沉进 `Stack`） |

---

## §5 门禁

```
$ bash engine-ohos/scripts/build-hap.sh --app
> hvigor BUILD SUCCESSFUL in 12 s 328 ms
==> 签名 HAP
==> 使用 hvigor 产物（DevEco 自动签名的 profile）: latent-default-signed.hap
==> verify-app
    Digest verify result: true, DigestAlgorithm: SHA-256
    verify: Verify success
    verify-app success
  HAP 内 .spv: 44（期望 44）
```

全量编译 WARN 282 条，逐条核对均为既有项（`pushUrl`/`getContext` 弃用、`S2Editor.ets:1764 Duplicate '@Builder' decorators` 等），本轮新增/修改的 `EdgeFade.ets`、`SettingsPage.ets`、`S6Settings.ets` 在编译日志中**零告警**。

首编译的一次失败（已修）：`10905210 ArkTS Compiler Error — In an '@Entry' decorated component, the 'build' method can have only one root node, which must be a container component. At File: .../pages/SettingsPage.ets:33:12`。原因是 `@Entry` 的 `build` 直接返回了自定义组件 `S6Settings`；用 `Stack` 包一层即通过。

`modules.abc` 回读（`app/entry/build/default/intermediates/loader_out/default/ets/modules.abc`）：

```
$ grep -c EdgeFade modules.abc                 → 7
$ grep -a -o "EdgeFade[A-Za-z]*" modules.abc   → EdgeFade ×3 / EdgeFadeBottom ×2 / EdgeFadeTop ×2
```

```
$ bash engine-ohos/tests/arkts/run.sh
  ... 全部 PASS（selection PASS 12/12，pageMotionMath all passed）

$ python engine-ohos/scripts/check-invisibles.py .
  没有不可见字符            exit=0

$ python engine-ohos/scripts/check-fr-table.py
  FR 表实现位置：检查 88 个引用，问题 0 个   exit=0
```

### 5.1 验收②：自绘标题行归零的证据

```
$ grep -rn "BlurStyle.COMPONENT_THICK\|56 + this\.\|height(60 + this\." app/entry/src/main/ets/pages/*.ets
pages/S2Editor.ets:1105   return this.hasImmersive ? BlurStyle.COMPONENT_THICK : BlurStyle.NONE;   // 胶囊/浮层的 blur，不是标题行
pages/S2Editor.ets:1330   .height(60 + this.statusBar)                                            // ★ 编辑器顶栏（方案 A 保留）
pages/S7Market.ets:703    return this.hasImmersive ? ... COMPONENT_THICK : COMPONENT_ULTRA_THICK;  // glassBlur() 兜底
pages/S7Market.ets:1312   .height(56 + this.statusBarInset)                                       // 详情「覆盖层」面板头（§1 例外）
pages/SettingsPage.ets:7  * ★ R10（v0.30.9）：删掉本页原来的自绘「← 设置」行…                     // 只是新注释文本
```

即：**页面级自绘标题行只剩 `S2Editor.ets:1330` 一处**（方案 A，理由见 §3），另一处 `S7Market:1312` 是同页覆盖层的面板头而非页标题栏。`titleBar(glassTitleBar` 现命中 11 处。

### 5.2 防回退四项

| 约束 | 结果 |
|---|---|
| 卡片行与胶囊之间无空带 | `S2Editor` 只改顶栏底色，卡片行/胶囊相关行**一行未动** |
| `glassBarInset()` 103/64 双分支 | `statusBarInset() + 56 + 8` 原样保留 |
| 参数区 84vp | 未触碰 |
| 胶囊底 57vp | 未触碰 |

---

## §6 未验证 / 已知缺口

1. **真机 0 台**（本轮要求离线）：所有视觉结论来自代码与令牌比对，`IMMERSIVE_GRADIENT_BLUR` 的实际磨砂强度、软边 14vp 的观感、`EdgeFadeTop` 起点对齐玻璃条下沿 1vp 内的精度，均**未在真机确认**。
2. **软边与胶囊的叠压**：软边现在压满整屏（`hitTestBehavior None` 不截手势），底部渐变条在 `MainPage` 的悬浮胶囊区域会与胶囊**同屏共存**——胶囊是独立层且在其之上，预期无碍，但「软边黑带 + 胶囊投影」的叠加观感需真机过一眼。
3. **软边只覆盖 6 页**：`AboutDetailPage` / `DiagnosticsPage` / `OnboardingPage` / `EditorGuidePage` / `PrivacyPage` 未接（本轮范围定为「6 个主要页面」）。前三者的滚动内容在底部仍可能被窗口硬切。
4. **`S2Editor` 方案 A 的残留差异**（§3.3）：无磨砂、无副标题、高 60；一旦后续允许动布局，建议单独立项走方案 B。
5. **`S6Settings` 缩进**：`HdsNavigation` 下沉进 `Stack` 时没有重排 850 行的缩进（避免无意义 diff），文件内该段比周围多/少两格，纯排版问题、不影响编译与运行。
6. **`S7Market.ets:1312` 覆盖层面板头**：未换成玻璃条（覆盖层内无 HDS 落点），仍为自绘 + `glassBlur()` 兜底。
7. **返回手势**：`SettingsPage` 换成 HDS 条后，返回键走 `hideBackButton` 自带行为；系统侧滑返回是否与旧 `nav()` 圆钮的回调路径一致（`router.back()`），**未真机验证**。

---

## 摘要（12 行）

1. 审计 15 个页面：13 页已是 `glassTitleBar()` 真玻璃，1 页（`SettingsPage`）自绘假玻璃，1 页（`S2Editor`）自绘且无底色。
2. `SettingsPage.ets` 全量改写成 `Stack { S6Settings({showHeader:true, showBack:true}) }`，自绘「← 设置」行删除（82 行 → 44 行）。
3. `S6Settings.ets` 新增 `@Param showBack`（默认 false，Tab 内行为不变）、`.hideBackButton(!this.showBack)`、根下沉进 `Stack`。
4. 首页/市场核对：`rgba(0,0,0,0.00)` + `enableScrollEffect` + `IMMERSIVE_GRADIENT_BLUR` + 沉浸材质四件套齐全，无缺失，无需补。
5. 新建 `components/EdgeFade.ets`（92 行）：`EDGE_FADE_H=14`、上下两个全局 `@Builder`、满屏压层 + 单边渐变、`hitTestBehavior(None)`。
6. 软边在 6 页接入：`S1Home:1515`、`S7Market:1437`、`S6Settings:846`、`S8Storage:467`、`AboutPage:219`、`SampleMatrixPage:400`。
7. 软边必须是滚动容器**兄弟**（塞进 HdsNavigation 会破坏沉浸材质前提），且排在 toast/面板之下、HdsNavigation 之上。
8. `S2Editor` 选方案 A：顶栏加 `.backgroundColor(DARK.glassFallback)`（原为透明），色板对齐玻璃条兜底色；布局零改动。
9. `tokens.ets` 新增 `DARK.glassFallback='#0B0B0C'`；`GLASS_BAR_BREATH` 提升为 `export const`，值不变。
10. 编译：首报 `@Entry build 只能是单根容器`（`SettingsPage.ets:33`）→ Stack 包裹修复；复跑 `BUILD SUCCESSFUL 12 s 328 ms` + 签名 + `verify-app success` + `.spv 44/44`。
11. `modules.abc` 命中 `EdgeFade` 7 次（Top×2 / Bottom×2）；三条门禁全绿（`tests/arkts/run.sh` PASS、`check-invisibles` exit 0、`check-fr-table` 88 引用 0 问题）。
12. 未验证：真机磨砂/软边观感、软边与胶囊叠压、`S2Editor` 无磨砂差异、4 个次要页未接软边、`SettingsPage` 系统侧滑返回路径；版本号未升，103/64、84vp、57vp 三项约束均未回退。
