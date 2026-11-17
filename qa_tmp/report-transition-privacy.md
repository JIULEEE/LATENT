# 转场动画 + 华为官方隐私协议 —— 可执行方案

> 只读调研报告 · 2026-11-05 · 根 `D:/12423/Documents/project/SpektraLab-oh`
> 依据：源码 grep、本地 SDK `D:/Software/DevEco Studio/sdk/default`（`apiVersion 24` / 6.1.1.125）的 .d.ts 文档注释、`doc/05-开发文档/51-隐私确认与首启门.md`、`doc/06-上架材料/04-上架检查清单.md`、`design/01-信息架构与导航.md`、`design/03-交互规格.md`。
> 未联网、无 mcp 工具：凡写「待核实」的都是本地 SDK 查不到、必须真机或官方在线文档确认的项。

---

# §A 转场动画

## A.1 现状：项目实际用的三种导航方式

结论先行：**全项目零 `NavPathStack`、零 `NavDestination`、零 `pageTransition()`、零 `customTransition`**。子页跳转 100% 走 `router.pushUrl` / `router.back` / `router.replaceUrl`；底栏是 `HdsTabs`。所以「页面切换没动画」不是配置漏了，而是三种方式里两种（Tabs 内容切换、router 跳页）本来就没写动画。

| 位置 | 导航方式 | 涉及页面 | 现在有动画吗 |
|---|---|---|---|
| 底栏切内容 | `HdsTabs` + 3×`TabContent` | `pages/MainPage.ets:117` 容器；`S1Home`(:118-121) / `S7Market`(:128-131) / `S6Settings`(:133-136) | **没有**。属性链 `MainPage.ets:138-158` 里没有 `.animationDuration(...)`。系统 `Tabs` 未设时默认 **0ms = 瞬切**（`openharmony/ets/component/tabs.d.ts:1368-1396`）；HdsTabs 未设时的默认值 SDK 未注明（待核实，大概率沿用 0）。另有 `.scrollable(false)`（MainPage.ets:150）禁横滑 → 用户唯一交互是点胶囊，点了就瞬切。 |
| push 子页 | `router.pushUrl` → 独立 `@Entry` 页 | `S2Editor`（`S1Home.ets:421`）、`S8Storage`（`S6Settings.ets:617`）、`AboutPage`（`:648`）、`DiagnosticsPage`（`:707`）、`SampleMatrixPage`（`:721`） | **只有系统默认转场，无自定义**。`RouterOptions` 仅 `{url, params, recoverable}`（`openharmony/ets/api/@ohos.router.d.ts:139-179` 起）→ **router 没有转场参数**，能力全在页面侧 `pageTransition()`，本项目一个都没写。 |
| 标题栏容器 | `HdsNavigation`（**没传 pathStack**，只当壳） | `S1Home.ets:847`、`S7Market.ets:1066`、`S6Settings.ets:404`、`S8Storage.ets:417` | 无转场语义：`HdsNavigation` 只是内容宿主，导航靠外面的 router/Tabs。 |
| 首启链 | `router.replaceUrl` | `S0Splash.ets:46` → `PrivacyPage.ets:26/:40` → `GuidePage.ets:54` → `S6Settings.ets:283` → MainPage | replace 无 push/pop 语义，**大概率完全不产生转场**（待核实）。 |
| 页内覆盖层（唯一既有动效） | `TransitionEffect` / `animateTo` | `S1Home.ets:917`（toast）、`S2Editor.ets:295`/`:1848`、`S7Market.ets:1061`（detailPanel 160ms）/`:1108` | 有，且已符合设计规范，不用动。 |

其余裸 `@Entry` 页：`SettingsPage.ets:64`（内嵌 `S6Settings({showHeader:false, storageRev})` :68）、`GuidePage.ets:139`、`PrivacyPage.ets:74`、`S0Splash.ets:52`、`AboutPage.ets:26-28`、`S2Editor.ets:439-441`、`DiagnosticsPage.ets:19-20`、`S8Storage.ets:23-24`。

**设计侧规格早已定好**（只是没落码）：
- `design/03-交互规格.md:230` `dur.quick 160ms = 抽屉/面板位移、页面转场`；`:27` 转场属 A 类：≤100ms 或 120–160ms 位移/淡入，**禁止 >8px 位移、禁止缩放、禁止弹跳**。
- `design/01-信息架构与导航.md:95-108`：S1→S2 200ms ease-out、S2→S1 160ms ease-in、S6→S7 push 160ms、sheet 8px+fade 160ms。
- 令牌已有 `app/entry/src/main/ets/theme/tokens.ets:124-129` `MOTION = { instant:120, quick:160, sweep:150, settle:200 }`（**只有时长，没有曲线令牌**，曲线直接用系统 `Curve.EaseOut/EaseIn`）。

## A.2 官方能力对照（API 12+ / 本项目 target 24、compatible 23）

| 能力 | 签名 / 出处 | 关键事实 |
|---|---|---|
| Tabs 内容切换 | `Tabs.animationDuration(value: number)`，`openharmony/ets/component/tabs.d.ts:1368-1396` | 未设置/null → **0（瞬切）**；<0 或 undefined → 300。`animationMode` 默认 `CONTENT_FIRST`（tabs.d.ts:1398-1409）。点击 tab 或调 `changeIndex` 都吃这个时长。 |
| HDS 版 Tabs | `HdsTabsAttribute.animationDuration(value: number): HdsTabsAttribute`，`hms/ets/api/@hms.hds.hdsBaseComponent.d.ets:5458`，`@since 6.0.0(20)` | 本项目 compatibleSdk 23 ≥ 20，**可用**。默认值文档没写（待核实）。另有 `onAnimationStart(handler: OnTabsAnimationStartCallback)`（d.ets:5471-5476）可做联动。 |
| router 页面转场 | `pageTransition?(): void` 定义在 `BaseCustomComponent`（`openharmony/ets/component/common.d.ts:30270` 起，声明在 `:30768`）；`CustomComponentV2 extends BaseCustomComponent`（:30248） | **@ComponentV2 能写**。`PageTransitionOptions { type?: RouteType; duration?: number; curve?: Curve\|string\|ICurve; delay?: number }`，**duration 默认 1000ms**（`page_transition.d.ts:446-486`）→ 必须显式给时长。`type` 默认 `RouteType.None`。`CommonTransition` 提供 `.slide(SlideEffect)` :314、`.translate(TranslateOptions)` :353、`.scale(...)` :392、`.opacity(number)` :420；`PageTransitionEnter` :773 / `PageTransitionExit` :680。 |
| NavDestination 自定义转场 | `NavDestination.customTransition(delegate: NavDestinationTransitionDelegate)`（`nav_destination.d.ts:1281`）；`NavDestinationTransitionDelegate = (operation, isEnter) => Array<NavDestinationTransition> \| undefined`（:1428） | `NavDestinationTransition { duration? 默认1000, curve? 默认EaseInOut, delay? 默认0, onTransitionEnd?, event: Callback<void> }`（:635-691）。`event` 里只改状态，系统按 duration/curve 插值。 |
| 系统预设转场 | `NavDestination.systemTransition(type: NavigationSystemTransitionType)`；枚举 `DEFAULT=0,NONE=1,TITLE=2,CONTENT=3,FADE=4`，`@since 14`（nav_destination.d.ts:200-253） | `FADE` = **一行搞定的纯淡入淡出**，最贴合本项目「不做大位移」的规范。 |
| HDS 是否透传 | `HdsNavDestinationAttribute.customTransition(delegate: NavDestinationTransitionDelegate)`（d.ets:2745，`@since 6.0.0(20)`）、`.systemTransition(type)`（d.ets:2729）；`HdsNavigationAttribute.customNavContentTransition(delegate: CustomTransitionDelegate)`（d.ets:2433，`@since 6.0.0(20)`） | **透传，签名与系统侧一致**（同一个 delegate 类型）。但 HDS 对 titleBar 材质的额外处理是否覆盖 `event` 里的状态插值，只能真机验证（待核实）。 |
| HDS Navigation 可接栈 | `HdsNavigationInterface = (pathInfos?: NavPathStack) => HdsNavigationAttribute`（d.ets:696）；`.navDestination(builder)`（:2290，支持返回 `HdsNavDestination`，见 :2281-2284） | 迁移路径存在。 |

## A.3 三个动作（按性价比排序）

### 动作 1（P0，2 行，10 分钟）：给底栏内容切换加 160ms 动画

用户抱怨的就是这个（「切换页面」= 点底栏）。改动只有 `pages/MainPage.ets`。

`pages/MainPage.ets:20` 现在 `import { DARK } from '../theme/tokens';` → 改成 `import { DARK, MOTION } from '../theme/tokens';`
`pages/MainPage.ets:150`（`.scrollable(false)`）与 `:151`（`.onChange(...)` 回调）之间插入：

```ts
      .scrollable(false)
      // 底栏切内容：160ms 内容滑动（不写 = 0ms 瞬切）；时长取 MOTION.quick，符合 design/03 §27
      .animationDuration(MOTION.quick)
      .onChange((i: number) => { /* 原 MainPage.ets:145 的回调不动 */ })
```

- 效果：点胶囊，内容横向滑入；胶囊指示器自身有 HDS 动画。
- 若真机掉帧（材质重采样，见 A.4 风险 1）：`MOTION.quick` → `MOTION.instant`(120)，或退回「纯淡入」变体 —— 三个 `TabContent` 子组件外包一层 `Column().opacity(this.opacityOf(i))`，`onChange` 里 `animateTo({ duration: MOTION.quick, curve: Curve.EaseOut }, () => this.fadeTick++)` 把目标页从 0 推到 1（只淡入不滑动，成本≈0）。
- 待确认：HdsTabs 是否真的转发该属性。验证法：临时写 1000ms，若观感完全不变 → 没转发，直接用「纯淡入」变体。

### 动作 2（P1，6 个文件 × ~8 行，半天）：给所有 `@Entry` 页加 `pageTransition()`

覆盖 push/pop 与首启 replace。**统一规格：淡入 + 8px 上移；进 160ms EaseOut / 出 120ms EaseIn**（`MOTION.quick` / `MOTION.instant`），不缩放、不弹簧 —— 对齐 `design/03-交互规格.md:27`。

插入位置 = 每个 `@Entry` struct 体内、`build()` 之前（放在 `@Local` 声明块之后最省事）：

| 文件 | 插入锚点 |
|---|---|
| `pages/S2Editor.ets` | `:441` `struct S2Editor {` 之后 |
| `pages/S8Storage.ets` | `:24` `@ComponentV2 struct S8Storage {` 之后 |
| `pages/AboutPage.ets` | `:28` `struct AboutPage {` 之后 |
| `pages/DiagnosticsPage.ets` | `:20` `@ComponentV2` 之后 |
| `pages/SampleMatrixPage.ets` | `:269` `@Entry` / `:270` 之后 |
| `pages/SettingsPage.ets` | `:64` `@Entry` / `:65` 之后 |

骨架（**零 import**，`PageTransitionEnter/Exit` 是全局函数）：

```ts
  // 页面级转场：淡入 + 8px 上移。design/03 §27 禁止 >8px 位移与缩放，故不用 slide()。
  pageTransition() {
    PageTransitionEnter({ duration: MOTION.quick, curve: Curve.EaseOut })
      .translate({ y: 8 })
      .opacity(0)
    PageTransitionExit({ duration: MOTION.instant, curve: Curve.EaseIn })
      .translate({ y: 8 })
      .opacity(0)
  }
```

三点注意：
1. 这 6 个文件的 `from '../theme/tokens'` 里**都没有 `MOTION`**（如 `S8Storage.ets:19`、`AboutPage.ets:15` 只有 DARK/FONT_*/METRICS/RADIUS/SPACE/TYPE），要一并补。
2. `duration` 不写默认 **1000ms**（page_transition.d.ts:467-486），必须显式给。
3. 首启链走 `replaceUrl`，`type` 默认 `RouteType.None`，**replace 是否触发待真机核实**。若首启没动画：给 `pages/MainPage.ets`、`pages/PrivacyPage.ets` 的 `pageTransition()` 显式写 `type: RouteType.Push`；或改页面内方案（`aboutToAppear` 里根 `Column` opacity 0→1 的 `animateTo`，最稳）。

### 动作 3（P2，1–2 天，架构级）：设置系子页迁到 `HdsNavigation(pathStack)` + `HdsNavDestination`

只有这条路能拿到**真正的自定义转场 + 共享元素 + 统一玻璃标题栏**（现在 6 个子页各自手写返回行）。关键约束：**router 页与 Navigation 不能互通** —— router 页面里没有 Navigation 容器，所以「从 router 页跳进 NavDestination」不可能；必须整组迁移，否则返回栈分裂（`router.back()` 退不出 NavDestination）。

最小闭环（建议先只迁设置这一支，`S2Editor` 留 router —— 它是全屏画布，不需要标题栏）：
在 `MainPage` 挂 `HdsNavigation(stack)` 包住 `HdsTabs`，把 `S8Storage` / `SettingsPage` / `AboutPage` / `DiagnosticsPage` / `SampleMatrixPage` 改成 `@Component`（去 `@Entry`、去自绘返回行），并从 `main_pages.json` 摘掉这 5 条。

```ts
// pages/MainPage.ets
private stack: NavPathStack = new NavPathStack();

build() {
  HdsNavigation(this.stack) {
    HdsTabs({ controller: this.tabsCtl, index: this.currentTab }) { /* 原样 MainPage.ets:118-157 */ }
      /* 原有属性链 MainPage.ets:138-158 不动 */
  }
  .mode(NavigationMode.Stack)
  .hideBackButton(true)
  .titleMode(HdsNavigationTitleMode.MINI)
  .navDestination(this.settingsRoute)
}

@Builder
settingsRoute(name: string, param: object) {
  if (name === 'storage') {
    HdsNavDestination() {
      StorageView()
    }
    .titleBar(glassTitleBar('存储与清理', '', this.hasImmersive))
    // 方案 A：一行系统淡入（API 14+，最省事最稳）
    .systemTransition(NavigationSystemTransitionType.FADE)
    // 方案 B：自定义 8px 位移（与动作 2 同规格；HDS 该属性 @since 6.0.0(20) 已透传）
    // .customTransition((op: NavigationOperation, isEnter: boolean) => [{
    //   duration: isEnter ? MOTION.quick : MOTION.instant,
    //   curve: isEnter ? Curve.EaseOut : Curve.EaseIn,
    //   event: () => { this.navY = isEnter ? 0 : -8 }   // 只改状态，系统插值
    // }])
  }
}
```

跳转改 `this.stack.pushPathByName('storage', null)`，返回改 `this.stack.pop()`。
注意：`systemTransition` 与 `customTransition` **别同时写**；`event` 里改的状态必须是该 `HdsNavDestination` 子树自己的 `@Local`（改父状态会整棵重建）。

## A.4 风险清单

1. **IMMERSIVE 材质在转场中可能闪/掉帧**。`components/GlassTopBar.ets:76-81` 与 `MainPage.ets:73-95` 都用 `systemMaterialEffect: { materialType: IMMERSIVE, materialLevel: EXQUISITE }`（另 `lightColor: 'rgba(232,163,61,0.10)'`；兜底 `barEffect()` MainPage.ets:97-103 `{radius:36, saturation:1.45, brightness:1.05, color:'rgba(20,20,22,0.30)'}`）。材质层每帧重新采样背景，页面整体位移/透明度变化时采样区域在动 → 中低端机可能掉帧或短暂显纯色。规避：时长 ≤160ms、位移 ≤8px、优先 `opacity`，**绝不对含材质条的页面做 scale/rotate**。
2. **`avoidLayoutSafeArea: true`（GlassTopBar.ets:89）与位移的相互作用**。标题栏被布局到窗口坐标系（压状态栏做沉浸），页面整体 `translate({y:8})` 时标题栏一起动，顶部露出 8px 页面背景；因 `DARK.bgBase` 与窗口底色同色系（`#0A0A0C`）肉眼基本看不出。但**一旦页面换非纯色/非全铺背景就会露边** —— 那时把位移只加在内容 `Column` 上，不动 titleBar。
3. **router 与 Navigation 不能混栈**（动作 3 的前置约束，见上）。只做动作 1+2 则无此风险。
4. **@ComponentV2 的 `pageTransition()` 里不要读 `@Local`**：只写常量时长/曲线/位移。
5. **`@ohos.router` 已 deprecated**：pushUrl/replaceUrl 自 API 18 标 `@deprecated`，`@useinstead ohos.arkui.UIContext.Router#pushUrl`（`@ohos.router.d.ts:431-432` 等）。现在不报错不影响功能；动作 3 迁移时顺手换成 `this.getUIContext().getRouter()`，短期不必为它单独重构（10 处调用，改动面大收益 0）。
6. **验收（真机 HarmonyOS 6.1）**：①底栏三点来回点 10 次是否顺滑；②首页→编辑器→返回；③设置→存储→返回；④首启四跳（S0→隐私→引导→首页）有没有动画；⑤开「开发者选项→GPU 渲染模式」看掉帧；⑥临时把时长改 1000ms 确认属性真生效（排除「以为加了其实没生效」）。

---

# §B 华为官方隐私协议

## B.1 现状文件清单

| 文件 | 行 | 作用 |
|---|---|---|
| `app/entry/src/main/ets/pages/PrivacyPage.ets` | 全 165 行 | 自写确认页。`:17-19` `@Entry @ComponentV2 struct PrivacyPage`、`:20` `@Local showFull`；`:22-30` `aboutToAppear` 已同意即 `replaceUrl`；`:33-35` `nextPage()` 依 `loadGuideDone` 返回 MainPage/GuidePage；`:37-43` `agree()`；`:46-49` `onBackPress()` 视为不同意；`:51-55` `refuse()` → `terminateSelf()`。UI：字标 `:78-83`、副标「隐私与数据」`:84`、三条卖点 `:91-93`、`showFull` 展开 6 条正文 `:107-112`（照片不出手机 / 不申请权限 / 不收集信息 / 第三方 GPL-AGPL 组件 / GPL-3.0-or-later 发布）、按钮 `:136-146`（同意并继续，48 高琥珀实心）、`:148-158`（不同意，退出应用，44 高灰字） |
| `app/entry/src/main/ets/services/debugService.ets` | `:138` `export const KEY_PRIVACY = 'privacy_agreed'`；`:139` `KEY_GUIDE = 'guide_done'`；`:145-152` `loadPrivacyAgreed(ctx): boolean`（默认 false）；`:154-162` `savePrivacyAgreed(ctx, agreed)` | 落盘键是 **`privacy_agreed`**，不是用户建议的 `privacy_agreed_v1` |
| `app/entry/src/main/ets/pages/S0Splash.ets` | `:37-44` 门控（未同意→PrivacyPage；已同意未看引导→GuidePage；否则 MainPage）、`:46` `replaceUrl` | 唯一裁决点 |
| `app/entry/src/main/resources/base/profile/main_pages.json` | `:4` `"pages/PrivacyPage"` | 页面注册（摘除时同步删） |
| `doc/06-上架材料/01-隐私政策.md` | 全文 | **完整政策正文**（含「无 requestPermissions / 无 INTERNET」声明）——真正该被托管到公网的内容 |
| `doc/06-上架材料/02-权限说明.md` | `:46` | 权限逐项说明 |
| `doc/06-上架材料/04-上架检查清单.md` | `:16` 隐私声明逐项、`:23` **隐私政策网页链接 ⬜ 待补**、`:53` 首启隐私确认 | 上架门槛清单 |
| `doc/05-开发文档/51-隐私确认与首启门.md` | 全文（`:49` 记「关于页没有指向线上政策的入口」） | 既有实现说明 + 三条硬规则（只认按钮 / 返回键=不同意 / 文案必须与产物一致） |

**应用内没有任何外链入口**：`pages/AboutPage.ets:139-176` 只列版本/包名/渲染/许可，无政策 URL。项目内**零处** `privacyManager` / `@kit.AppGalleryKit` 引用。`app/entry/src/main/module.json5` 无 `requestPermissions`、无 metadata；`app/AppScope/app.json5` bundleName `com.latentfilm.app`、versionName `0.24.0`；`app/build-profile.json5` 两套 product 都是 `targetSdkVersion 6.1.1(24)` / `compatibleSdkVersion 6.1.0(23)`。

## B.2 「华为官方」到底是什么：核实结果

| 候选 | 核实结果 |
|---|---|
| `@ohos.privacyStatement` 模块 / `PrivacyStatement` 组件 | **本 SDK（6.1.1.125 / API 24）不存在**。对 `openharmony/ets` + `hms/ets` 全量 grep 无命中；只有系统级 `@ohos.privacyManager.d.ts`（隐私权限管理，不是弹窗组件）。→ 用户说的「华为官方那个」**不是一个可 import 的 UI 组件**。 |
| AppGallery Kit 隐私同意服务（**这才是官方做法**） | `hms/ets/api/@hms.core.appgalleryservice.privacyManager.d.ts`，经 `@kit.AppGalleryKit` 导出（`hms/ets/kits/@kit.AppGalleryKit.d.ts:15,18`）。函数：`getAppPrivacyMgmtInfo(): AppPrivacyMgmtInfo` (:492)、`getAppPrivacyResult(): AppPrivacyResult[]` (:504)、`disableService(): void` (:526)、**`requestAppPrivacyConsent(context: common.UIAbilityContext): Promise<ConsentResult>` (:550，@since 5.0.2(14))**。枚举：`AppPrivacyMgmtType { UNSUPPORTED=0, FULL_MODE=1 }` (:36)、`AppPrivacyResultType { DISAGREED=0, FULL_MODE_AGREED=1, REQUIRE_RESIGNING_VERSION_UPDATE=2 }` (:79)、`AppPrivacyLinkType { PRIVACY_STATEMENT_LINK=1, USER_AGREEMENT_LINK=2 }` (:125)、`AppPrivacyType { PRIVACY_AGREEMENT=1, USER_AGREEMENT=2 }` (:168)。结构：`AppPrivacyMgmtInfo{type, privacyInfo}` (:205)、`AppPrivacyLink{type, versionCode, url, id, name?}` (:264)、`AppPrivacyResult{type, versionCode, result, id, signingTimestamp?}` (:375)、`ConsentResult{results: AppPrivacyResult[]}` (:447)。错误码原文：`1006700001 System internal error`、`1006700002 The specified service extension connect failed`、`1006700003 The application does not use privacy manager service`、`401 Parameter error`。**含义：弹窗与政策文本由华为应用市场托管/绘制，App 只负责「请求同意 + 取回结果」；前提是在 AGC 为该应用配置了隐私声明，否则恒抛 1006700003。** |
| AGC 上架表单的隐私政策 URL | 项目侧证据：`doc/06-上架材料/04-上架检查清单.md:23` 已列为必填外链、`:16` 隐私声明逐项。**AGC 后台字段名/必填规则 = 待核实**（无网查不到后台）。 |
| 「首启弹窗 + 设置内常驻入口」标准结构 | 市场口径见 `doc/05-开发文档/51-隐私确认与首启门.md`（首启必须拦截、只认按钮、返回键=不同意）。现在自写页**已合规**；缺的只是「地址指向官方托管文本」+「设置内可再次查看」。 |
| 政策正文放哪 | 官方做法是**正文上公网**（AGC 表单要 URL），App 内只放链接/弹窗；`doc/06-上架材料/01-隐私政策.md` 就是待发布的正文源。 |
| 打开外链 | `UIAbilityContext.openLink(link: string, options?: OpenLinkOptions, callback?: AsyncCallback<AbilityResult>): Promise<void>`（`openharmony/ets/api/application/UIAbilityContext.d.ts:837`）；备选内嵌 `WebviewController.loadUrl(url: string \| Resource, headers?)`（`openharmony/ets/api/@ohos.web.webview.d.ts:4201`）。 |

**结论**：不存在「把现有隐私页一键换成华为官方页面」。官方是两条正交的路 ——(a) 用 AppGallery Kit 的 `requestAppPrivacyConsent` 让**应用市场弹它的弹窗**（App 内不必再自写长文）；(b) 把政策正文发布成公网 URL 并在 AGC 表单填上，App 内只留入口。两条都做才叫「华为官方那套」。

## B.3 替换方案（推荐「混合模式 C」）

| 方案 | 做法 | 代价 / 风险 | 适用 |
|---|---|---|---|
| A 全托管 | `S0Splash` 首启直接 `requestAppPrivacyConsent`，删掉自写 `PrivacyPage` | 依赖 AGC 配置 + 设备有 AppGallery；侧载包/模拟器恒抛 1006700003 → **没兜底可能进不去 App** | 纯净，但必须兜底 |
| B 只换文案/挂 URL | 保留现有自写页（合规门槛已过），6 条正文换成「查看完整政策」→ `openLink(PRIVACY_URL)` | 改动最小、零新依赖；但用户看到的仍是自家页面，不是「华为官方弹窗」 | 想最快上线 |
| **C 混合（推荐）** | 首启先试 A：成功 → 记 `mode=agc`；抛 1006700003 / 超时 1.5s → 落回本地瘦身页（B 的页面）；设置页常驻入口开 URL | 多 ~60 行 + 一个开关；两端都合规，开发机也能用 | 本项目 |

### 具体改法（方案 C）

1. **新增常量文件**（用户填 URL 的唯一落点）`app/entry/src/main/ets/services/legalLinks.ets`：
   ```ts
   /** 待用户提供：发布到公网的政策页（与 AGC 表单同一 URL）。为空时入口置灰，不假装能点。 */
   export const PRIVACY_URL = '';
   export const TERMS_URL = '';          // 用户协议，没有就留空
   export const PRIVACY_VERSION = 'v1';  // 政策改版 +1，用来失效本地旧同意态
   ```
2. **`pages/PrivacyPage.ets` 瘦身（留空壳，别整页删）**
   - 保留：`:17-20` struct/`showFull`、`:22-35` 门控与 `nextPage()`、`:37-43` `agree()`、`:46-49` `onBackPress()`、`:51-55` `refuse()` —— 这套「未同意必须拦、返回=不同意」正是市场审核要的，是真金。
   - 删：`:107-112` 的 6 条长正文（改由公网 URL 承载，避免双份文案不同步）；`:91-93` 三条卖点保留但压缩成短句。
   - 改：`:136-146` 按钮区下方加一行「查看完整隐私政策」→ `(this.getUIContext().getHostContext() as common.UIAbilityContext).openLink(PRIVACY_URL)`；`PRIVACY_URL` 为空时 `enabled(false)` + 灰字「政策链接未配置」。
   - 若 AGC 弹窗走通，本页只作兜底，不再是主路径。
3. **`pages/S0Splash.ets:37-44` 换裁决逻辑**（`:46` 的 `replaceUrl` 不动），三步：
   ```ts
   // 1) getAppPrivacyResult() 里有 result === AppPrivacyResultType.FULL_MODE_AGREED → 已同意
   // 2) 无服务(1006700003)/超时 → 退回 loadPrivacyAgreed(ctx) 本地缓存
   // 3) 都未同意 → replaceUrl('pages/PrivacyPage')，该页内再试一次 requestAppPrivacyConsent
   ```
   注意：`requestAppPrivacyConsent` 是 `Promise`，而 S0 现在是同步 `leave()` → 必须 `await`/`.then()` 后再 `replaceUrl`；不要裸 await 卡 UI，和现有「等引擎预热」的时序合流。
4. **落盘键名**：采纳 `privacy_agreed_v1`，但**必须迁移旧键**（否则老用户升级后被多问一次/漏问一次）：
   - `app/entry/src/main/ets/services/debugService.ets:138` 改 `export const KEY_PRIVACY = 'privacy_agreed_v1'`，另留 `const KEY_PRIVACY_LEGACY = 'privacy_agreed'`；`loadPrivacyAgreed()`（`:145-152`）先读新键、miss 再读旧键（命中旧键即视为已同意并顺手写新键）。
   - 权威态：AGC 模式下**以 `getAppPrivacyResult()` 为准**，本地键只当缓存/兜底。
   - 可选加 `privacy_mode_v1`（`'agc' | 'local'`），便于排查「用户看到的是哪个弹窗」。
5. **设置内常驻入口**：`pages/S6Settings.ets` 的入口卡片区（`:628-656` 那组行）之后插一行「隐私政策」→ `openLink(PRIVACY_URL)`；或放 `pages/AboutPage.ets:139-176` 的许可区。**二选一**，市场只要求「设置内可达」。
6. **埋点**：本项目无统计 SDK、无 INTERNET 权限（`module.json5` 无 `requestPermissions`），所以只能本地 `hilog` 一条（同意/拒绝/模式）。**不要为隐私同意引入任何上报** —— 会直接推翻政策里「不收集任何信息」的陈述，构成虚假陈述（`doc/05-开发文档/51-隐私确认与首启门.md` 硬规则 3）。
7. **同步更新的文档**：`doc/05-开发文档/51-隐私确认与首启门.md`（加 AGC 模式章节）、`doc/06-上架材料/04-上架检查清单.md:23`（URL 打勾）、`doc/06-上架材料/01-隐私政策.md`（发布成网页的正文源，改版与 `PRIVACY_VERSION` 同步）。
8. **现在不要做**：不要跑 build；不要先删 `PrivacyPage`（URL 未定、AGC 未配，删了首启就断链）。

## B.4 待用户提供 / 待核实

**必须用户给（缺一项方案就卡住）**
1. **隐私政策公网 URL**（AGC 表单与 `PRIVACY_URL` 用同一个；要稳定域名，不能是网盘/仓库 raw 链接）。
2. 是否在 **AGC 后台为 `com.latentfilm.app` 配置「隐私声明」** —— 决定方案 A 能否启用；不配则 `requestAppPrivacyConsent` 恒抛 `1006700003`。
3. **用户协议 URL**（有则加 `TERMS_URL` 与 `AppPrivacyLinkType.USER_AGREEMENT_LINK`；没有就明确不做）。
4. 外链打开方式：**跳浏览器**（`openLink`，一行）还是**必须内嵌 Web 页**（多一个 Web 组件页 + 返回键处理，~120 行）。
5. 政策正文的**运营主体名称、联系邮箱、生效日期、版本号**（`doc/06-上架材料/01-隐私政策.md` 里的占位要不要补）。
6. 是否需要英文版（只发国内可缓；发海外则弹窗与政策都要英文化）。

**待核实（本地 SDK 查不到，需真机/官方在线文档）**
- AGC 控制台「隐私声明」字段名与必填规则；审核侧对「AppGallery 托管弹窗」的接受口径。
- `requestAppPrivacyConsent` 在**侧载/调试签名包**上的行为（是否恒失败）、弹窗 UI 由谁绘制、能否自定义文案。
- `HdsTabs` 未设 `animationDuration` 时的默认时长，以及 HDS 是否真转发该属性。
- `PageTransitionOptions.type` 缺省（`RouteType.None`）是否对 push/pop/replace 全生效；`router.replaceUrl` 是否完全不产生转场。
- `HdsNavDestination.customTransition` 与 HDS 标题栏材质在转场中的相互影响（是否覆盖 `event` 的状态插值）。
