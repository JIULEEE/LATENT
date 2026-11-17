# LATENT 真全屏（沉浸式）调研报告

> 只读调研，未改代码 / 未构建 / 未装机。工程 `D:/12423/Documents/project/SpektraLab-oh`，
> `targetSdkVersion 6.1.1(24)`、`compatibleSdkVersion 6.1.0(23)`（`app/build-profile.json5:22-24`、`:42-44`）。
> 取证：SDK 声明 `D:/Software/DevEco Studio/sdk/default/openharmony/ets/api/@ohos.window.d.ts`、
> HDS 声明 `.../hms/ets/api/@hms.hds.hdsBaseComponent.d.ets`、本机官方文档
> `C:/Users/12423/.agents/skills/skill-harmonyos-docs-main`（API 24 / HarmonyOS 6.1.1）、
> 参考工程 `D:/12423/Documents/project/tvbox_oh/GlintPlayer`（HDS 沉浸式真机跑通）。

---

## §1 结论

**先只加 `setWindowLayoutFullScreen(true)`（真·布局全屏，无权限、无副作用），把三页 HdsNavigation 的
`GLASS_SAFE_AREA_EDGES` 从 `[TOP]` 扩到 `[TOP, BOTTOM]`；状态栏/导航条本身保持可见，只给「S2Editor 全屏查看层」
这类没有 HDS 标题栏的页面按需 `setWindowSystemBarEnable([])` 隐藏栏，并且底部留白一律走
`Math.max(safeBottom, 28)` 保底。**

理由：`setWindowSystemBarEnable` 一旦真隐藏栏，`avoidArea.topRect` 大概率归零，HDS 标题条会贴到屏幕最上沿
—— 本项目 `avoidLayoutSafeArea: false`（`GlassTopBar.ets:111`）的取巧正是靠状态栏那 39vp 撑住标题位置。
GlintPlayer 用的也是同一套策略：HDS 页面永不隐藏栏，只在自绘播放页隐藏。

---

## §2 API 事实表

| # | API | 签名 / 参数 | API 24 可用性 | 副作用 | 出处 |
|---|---|---|---|---|---|
| 1 | 布局全屏 | `setWindowLayoutFullScreen(isLayoutFullScreen: boolean): Promise<void>` | ✅ since 9/12，无权限 | 内容延伸到状态栏/导航条**之下**；系统栏仍显示、仍拦截触摸 | `@ohos.window.d.ts:4568` |
| 2 | 隐藏系统栏（批量） | `setWindowSystemBarEnable(names: Array<'status'\|'navigation'>): Promise<void>` | ✅ since 9/12，无权限 | **`navigation` 参数无效果**，`['status']` 只能藏状态栏；`[]` 全藏；`['status','navigation']` 全显 | `@ohos.window.d.ts:4674`；文档原文「状态栏和底部导航通过status控制、navigation参数无效果」 |
| 3 | 隐藏系统栏（精确） | `setSpecificSystemBarEnabled(name: SpecificSystemBar, enable: boolean, enableAnimation?: boolean): Promise<void>` | ✅ since 11/12，syscap `SystemCapability.Window.SessionManager`；**子窗口不生效** | `enableAnimation` 默认 **false** | `@ohos.window.d.ts:4707` |
| 4 | `SpecificSystemBar` 语义 | `'status'`=状态栏；`'navigation'`=三键导航栏、**HarmonyOS 各设备不支持此能力**；`'navigationIndicator'`=底部导航（随用户设置表现为导航条或三键） | — | 藏底部**只能用 `'navigationIndicator'`** | `@ohos.window.d.ts:3404`；`Types.md:19-39` |
| 5 | 生效前提（大坑） | — | — | 「**主窗口在非全屏/最大化模式（悬浮窗、分屏等场景）下配置不生效**，进入全屏/最大化模式后配置生效」；「从 HarmonyOS 5.0.0 开始，该接口在支持并处于自由窗口状态的设备上调用**不生效也不报错**」 | `Interface (Window).md:5118-5252`（②③同段） |
| 6 | 避让区类型 | `AvoidAreaType`：`TYPE_SYSTEM=0`（状态栏；悬浮窗下=三点控制栏）、`TYPE_CUTOUT=1`、`TYPE_SYSTEM_GESTURE=2`、`TYPE_KEYBOARD=3`、`TYPE_NAVIGATION_INDICATOR=4` | ✅ | `TYPE_SYSTEM_GESTURE`「**当前所有设备均无此类型避让区域**」→ 侧滑热区查不到 | `@ohos.window.d.ts:178-282`；`Enums.md:83-101` |
| 7 | 避让区结构 | `AvoidArea { visible: boolean; leftRect; topRect; rightRect; bottomRect }`（px） | ✅ | — | `@ohos.window.d.ts:999` |
| 8 | 手势返回开关 | `setGestureBackEnabled(enabled: boolean): Promise<void>` / `isGestureBackEnabled()` | ✅ since 13，**仅主窗**（子窗 1300004） | 禁用后本应用手势热区失效、切走即恢复；「**仅当窗口处于全屏模式且位于前台获焦时生效**」；2in1/电脑模式 801 | `@ohos.window.d.ts:4881`/`:4900`；`Interface (Window).md:25253-25327` |
| 9 | 窗口尺寸限制 | `setWindowLimits(windowLimits: WindowLimits): Promise<WindowLimits>` | ✅ since 11 | **手机无用**：「非自由窗口状态下，主窗口尺寸不受 WindowLimits 约束」 | `@ohos.window.d.ts:7723`；`Interface (Window).md:19654-19667` |
| 10 | 最大化（PC/2in1） | `maximize(presentation?: MaximizePresentation)`；`MaximizePresentation{FOLLOW_APP_IMMERSIVE_SETTING=0, EXIT_IMMERSIVE=1, ENTER_IMMERSIVE=2, ENTER_IMMERSIVE_DISABLE_TITLE_AND_DOCK_HOVER=3}` | ✅ | `deviceTypes:["phone"]` 用不上 | `@ohos.window.d.ts:7609`/`:3335` |
| 11 | 窗口状态 | `getWindowStatus(): WindowStatusType`（`enum` 在 `:308`） | ✅ since 11 | 可用来「分屏时不隐藏栏」分支 | `@ohos.window.d.ts:8554` |
| 12 | 是否沉浸布局 | `isImmersiveLayout(): boolean` / `setImmersiveModeEnabledState(enabled)` / `getImmersiveModeEnabledState()` | ✅ since 20 / 12 / 12 | 只读判断，不改布局 | `@ohos.window.d.ts:8518`/`:8543` |

**两种「全屏」的本质区别（问题 1）**

- `setWindowLayoutFullScreen(true)`：只改**布局原点**。内容区从「安全区内」变成「整块屏幕」，系统栏照画、照吃触摸。
- `setWindowSystemBarEnable([])` / `setSpecificSystemBarEnabled('status', false)`：真把栏的**像素**拿掉。
  此时没有栏可避让，**避让区大概率归零**（§3）。
- 二者是**叠加**不是替代：只做后者 → 内容仍从安全区开始，上面留一条空黑带。
- 权限：两者都**不需要**任何权限，都**只对主窗口**生效。

---

## §3 隐藏后的布局后果 + inset 新算法（问题 2）

### 3.1 今天为什么「不是全屏」

`app/entry/src/main/ets/entryability/EntryAbility.ets:148-205`（`onWindowStageCreate` → `paintWindowBase` → `updateAvoidArea`）
只做了「改栏颜色 + 读避让区」，**没有** `setWindowLayoutFullScreen`。所以：

- 页面根 `100%` = **安全区**（上扣 ~39vp、下扣 ~37.9vp）。`S2Editor.ets:229` 的 `Stack().width('100%').height('100%')`
  因此永远到不了屏幕上下沿 —— 用户看到的底部黑条就是这段没被内容覆盖的区域（导航条区）。
- `GlassTopBar.ets:57` 只给 `TOP`，所以三页 HDS 能吃窗口顶；`S2Editor` / `MainPage` 没有 `ignoreLayoutSafeArea`，
  是**靠「窗口不是布局全屏」**才没被状态栏压住。

⚠️ 反过来：**一旦开 `setWindowLayoutFullScreen(true)`，所有没有 `ignoreLayoutSafeArea`、也没自留 `statusVp` 的页面会整体上移 39vp。**
本工程用 `HdsNavigation(` 但没有 `ignoreLayoutSafeArea` 的有四页：`pages/AboutPage.ets`、`pages/DiagnosticsPage.ets`、
`pages/EditorGuidePage.ets`、`pages/S8Storage.ets`（`S1Home.ets:1166`、`S7Market.ets:1080`、`S6Settings.ets:741`、
`AboutDetailPage.ets:426` 已有）。

### 3.2 避让区会不会变 0

- **会**（`TYPE_SYSTEM.topRect`）：栏没了就没有可避让矩形。文档只有保守说法——
  「**避让区域存在大小为0的情况**，…需注意针对性处理…避免贴边、内容裁剪等问题」
  （`guides/…/组件布局/开发应用沉浸式效果.md:120`），**没有**明文写「隐藏栏后 topRect=0」，
  所以这是**第 1 号未核实项**（§7）。但下面算法对 0 与非 0 都成立。
- `TYPE_NAVIGATION_INDICATOR.bottomRect` 同理趋于 0 → `safeBottomVp` 归 0。

### 3.3 退化后果（逐条对应现有代码）

| 量 | 现状值 | 隐藏栏后 | 后果 |
|---|---|---|---|
| `KEY_STATUS_BAR`（`EntryAbility.ets:41`，启动兜底 36 在 `:84`） | 39 | → 0 | `glassBarInset()`（`GlassTopBar.ets:69-73`）走 `<=0` 分支返回 `GLASS_BAR_INSET` = 39+56+8 = **103**（`GlassTopBar.ets:51`）→ **内容多让 39vp，标题下方一条空带**（内容让位与标题位置脱钩） |
| HDS 标题条位置 | y≈39..102（实测 136px..332px；标题文字 148px≈42vp） | HDS 的状态栏偏移随避让区归零 → 条子落在 **y≈0..56**，标题 ≈3vp | **标题贴屏幕最上沿**（「顶到边框上」） |
| `KEY_SAFE_BOTTOM`（`EntryAbility.ets:37`） | 37.9 | → 0 | `S2Editor.ets:1029` 胶囊下沿 =(8+0)/2 = **4vp**；`MainPage.ets:82`/`:92` = 14vp → **胶囊压手势条、上滑误触回桌面** |
| `TAB_BAR_RESERVE = 88`（`S1Home.ets:52`、`S6Settings.ets:35`、`S7Market.ets:24`） | 88 固定 | 不变 | 列表底部**多留** 28~38vp（可接受，但不能反过来少留） |
| `FilmSheet.ets:412` `bottom: 88 + safeBottom` | 125.9 | 88 | 抽屉离底过近 |

### 3.4 新算法（公式 + 数值）

```ts
// components/GlassTopBar.ets
/** 状态栏隐藏时，玻璃条上沿到屏幕顶的最小呼吸：8vp 只够不贴边，12vp 才有「浮着」的观感。 */
export const GLASS_BAR_TOP_MIN = 12;
/** 导航条隐藏后胶囊仍要躲开的手势条高度（vp）。28 = GlintPlayer Theme.barKeepOut 注释
 *  「条高58+下沿14+手势条约28+呼吸8」里那个 28；也是本项目 safeBottom 37.9 减去 10 的同一量级。 */
export const GLASS_BAR_BOTTOM_MIN = 28;

export function glassBarInset(): number {
  const statusVp = AppStorage.get<number>(STATUS_BAR_KEY) ?? 0;
  // 栏可见：39 + 56 + 8 = 103（同现状，但不再依赖 FALLBACK_STATUS_VP 这个 39）
  // 栏隐藏：12 + 56 + 8 = 76（条子 12..68，内容从 76 开始）
  if (statusVp <= 0) return GLASS_BAR_TOP_MIN + GLASS_BAR_TITLE_H + GLASS_BAR_BREATH;
  return Math.round(statusVp + GLASS_BAR_TITLE_H + GLASS_BAR_BREATH);
}

/** 新增：所有底部留白的唯一出口（胶囊、抽屉、列表 padding 都改读它）。 */
export function safeBottomInset(): number {
  const raw = AppStorage.get<number>('safeBottomVp') ?? 0;
  return Math.max(raw, GLASS_BAR_BOTTOM_MIN); // 37.9→37.9；隐藏后 0→28；分屏回切 >28→原值
}
```

数值来源：`GLASS_BAR_TITLE_H = 56` 是 HDS MINI 档固定高（`GlassTopBar.ets:32` 注释：实测 332px − 136px = 196px）；
`GLASS_BAR_BREATH = 8`（`:34`，用户要求过的呼吸量）；`FALLBACK_STATUS_VP = 39`（`:36`，与 `EntryAbility.ets:84` 的 36 同量级）；
`28` = 手势条高度量级（GlintPlayer `common/Theme.ets` 的 `barKeepOut` 拆解）。

⚠️ 顶部有个 HDS 改不了的点：`TitleBarOptions.padding` 只有 `start`/`end`（`HdsNavigation.md:2363-2384`），**没有 top**。
所以栏隐藏时那 12vp 只能由页面给：`.padding({ top: GLASS_BAR_TOP_MIN })` 加在 `HdsNavigation` 上（它会不再是 100% 全屏大小
—— 本工程**没有**用 `systemBarStyle`、也没有 `enableHoverMode`，全工程 grep 为空，所以不触发已知约束）。
这也是 §1「HDS 页不隐藏栏」的第二个理由。

---

## §4 GlintPlayer 实证（问题 8，一手证据）

### 4.1 窗口级：只在 EntryAbility 做「布局全屏」，从不隐藏栏

`D:/12423/Documents/project/tvbox_oh/GlintPlayer/src/main/ets/entryability/EntryAbility.ets:256-267`

```ts
this.mainWindow = windowStage.getMainWindowSync();
this.mainWindow.setWindowLayoutFullScreen(true).catch((error: Error) => {
  hilog.warn(0x0000, 'TvBoxOH', 'Immersive layout unavailable: %{public}s', Logger.sanitize(error.message));
});
this.applySystemBarColors();
this.updateAvoidArea(windowStage);
this.mainWindow.on('avoidAreaChange', () => { this.updateAvoidArea(windowStage); });
// 之后才 windowStage.loadContent('pages/Index', ...)
```

`:326-334` 只改**文字色**（背景交给窗口底色 `setCanvasColor()`）：

```ts
this.mainWindow.setWindowSystemBarProperties({ statusBarContentColor: ink, navigationBarContentColor: ink });
```

`:545-585` 一次取四边（`TYPE_SYSTEM`），注释原文：「`TYPE_SYSTEM` 的避让区**跟着方向走**——竖屏时刘海在上（`topRect`），
横屏时刘海在左或右（`leftRect`/`rightRect`），此时 `topRect` 是 0。只写 top/bottom 的话，横屏全屏里页头那枚返回键…
都会被挖孔压住。」

### 4.2 页面级：只有自绘播放页才真隐藏栏

`src/main/ets/pages/PlayPage.ets:7216-7256`

```ts
private applyFullscreenChrome(fullscreen: boolean): void {
  const bars: Array<'status' | 'navigation'> = fullscreen ? [] : ['status', 'navigation'];
  window.getLastWindow(host).then(win => {
    win.setPreferredOrientation(fullscreen ? LANDSCAPE : UNSPECIFIED);
    win.setWindowSystemBarEnable(bars);
  });
}
```

注释要点：「`setWindowSystemBarEnable([])` **只在全屏/最大化模式下生效**；本工程启动即 `setWindowLayoutFullScreen(true)`，
所以进全屏就能隐藏状态栏与导航栏，做到真沉浸」；「**系统栏的显隐没有对应的读接口**，退全屏一律恢复成 `['status','navigation']`」。

### 4.3 HDS 页面：`avoidLayoutSafeArea` + `ignoreLayoutSafeArea(TOP)`，不隐藏栏

`src/main/ets/components/HdsChrome.ets`（182 行）：`buildHdsTitleBar` 里 `avoidLayoutSafeArea: true`（注释：不留标题会顶进状态栏）、
**不设** `enableComponentSafeArea`（设了内容就穿不到条子底下）；页壳 `HdsTopBarPage.build()`：
`.mode(NavigationMode.Stack).titleBar(...).bindToScrollable(...).hideBackButton(!showBack).titleMode(MINI)`
`.ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])`
`.backgroundColor(Color.Transparent).width('100%').height('100%')`。

> 差异：GlintPlayer 用 `avoidLayoutSafeArea: true`，SpektraLab 用 `false`（`GlassTopBar.ets:111`）。前者让 HDS 自己避让状态栏，
> 代价是标题被顶到 81vp；后者把避让交给页面 padding（103vp，用户抱怨「标题太高」之后的取舍）。
> **结论：LATENT 的取法更依赖「状态栏那 39vp 存在」，所以更不该隐藏状态栏。**

### 4.4 底部常数

`src/main/ets/common/Theme.ets:495-536`：`Space.barHeight = 58`、`barBottomMargin = 14`、**`barKeepOut = 108`**
（注释：条高 58 + 基础下沿 14 + **手势条约 28** + 呼吸 8）、`hdsBarHeight = 72`、`hdsBarContentHeight = 45`
（真机实测：状态栏底沿 51.9、条子内容底沿 96.8）。

### 4.5 起始窗口

`src/main/module.json5:32-51` 用 `"startWindow": "$profile:start_window"`（配置后 `startWindowIcon`/`startWindowBackground` 失效），
冷启动第一帧不会出现「带状态栏的系统默认启动页」跳变。

---

## §5 落地清单（文件:行 → 改什么 → 为什么）

| # | 文件:行 | 改什么 | 为什么 |
|---|---|---|---|
| 1 | `entryability/EntryAbility.ets:150`（`updateAvoidArea(windowStage)` **之前**插入） | `const mainWindow = windowStage.getMainWindowSync();` + `mainWindow.setWindowLayoutFullScreen(true).catch((e: Error) => hilog.warn(DOMAIN, TAG, 'layout fullscreen unavailable: %{public}s', e.message));` | 「真全屏」的地基：内容原点变屏幕 (0,0)。早于 `loadContent`（`:158`），第一帧就是全屏布局，淡入不跳 |
| 2 | 同文件 `:187` 后新增 `private applySystemBars(hide: boolean): void` | `hide ? win.setWindowSystemBarEnable([]) : win.setWindowSystemBarEnable(['status','navigation'])`；`hide` 时补 `win.setSpecificSystemBarEnabled('navigationIndicator', false)`；全部 catch + `hilog.warn` | `setWindowSystemBarEnable` 的 `navigation` 无效（§2 #2/#4），单靠它藏不掉底部；分屏下会静默失败，不能崩 |
| 3 | `components/GlassTopBar.ets:36-51` | 新增 `GLASS_BAR_TOP_MIN = 12`、`GLASS_BAR_BOTTOM_MIN = 28`；`GLASS_BAR_INSET` 留作兜底 103 | 把「栏可见/栏隐藏」两个世界分开，别让 `statusVp<=0` 误走 39 兜底 |
| 4 | 同文件 `:69-73` | `glassBarInset()` 改双分支（§3.4）；新增 `safeBottomInset()` | 栏隐藏 12+56+8=76；底部统一 `max(raw,28)`，把「避让区归零」这个未知变成确定值 |
| 5 | 同文件 `:57` | `GLASS_SAFE_AREA_EDGES = [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM]` | 布局全屏后 HdsNavigation 才真全屏，照片/列表能穿到底部导航条下（`TAB_BAR_RESERVE` 仍管不压胶囊） |
| 6 | `pages/S2Editor.ets:1029` | `return Math.round((BAR_BOTTOM_MARGIN + safeBottomInset()) / 2);` | 栏隐藏后 safeBottom=0 会让胶囊落到 4vp（手势热区里） |
| 7 | `pages/S2Editor.ets:1848` | `padding({ bottom: SCROLL_BOTTOM_PAD + safeBottomInset() })` | 列表最后一行不被胶囊/手势条压住 |
| 8 | `pages/MainPage.ets:82`、`:92` | `barBottomMargin: Math.round(BAR_BOTTOM_MARGIN + safeBottomInset())` | 两处必须同改（文件注释：「改一处就得改两处」） |
| 9 | `components/sheets/FilmSheet.ets:412` | `bottom: 88 + safeBottomInset()` | 抽屉底边同理 |
| 10 | `pages/AboutPage.ets`、`pages/DiagnosticsPage.ets`、`pages/EditorGuidePage.ets`、`pages/S8Storage.ets` 各自 `HdsNavigation(` 根节点 | 加 `.ignoreLayoutSafeArea(GLASS_SAFE_AREA_TYPES, GLASS_SAFE_AREA_EDGES)`（同 `S1Home.ets:1166`） | 这四页现在靠「窗口非全屏」才没被状态栏压住，#1 之后会整体上移 39vp |
| 11 | `services/debugService.ets`（键名区 `:14-21` 后） | 新增 `const KEY_IMMERSIVE = 'immersive_fullscreen';` + `loadImmersiveFullscreen()` / `saveImmersiveFullscreen()`，默认 **false** | 复用既有范式：`preferences.getPreferencesSync(context, { name: 'latent_debug' })` + snake_case 键 + 「必须落 preferences 并冷启动回填」 |
| 12 | `entryability/EntryAbility.ets:89` 附近（`experimentalUi` 回填旁） | `AppStorage.setOrCreate('immersiveFullscreen', loadImmersiveFullscreen(this.context));`，随后按该值调 `applySystemBars()` | 冷启动读回；否则重启即失效 |
| 13 | `pages/S6Settings.ets`（开关分组） | ToggleRow「沉浸全屏」：`saveImmersiveFullscreen(...)` → `AppStorage.setOrCreate(...)` → `window.getLastWindow(getContext(this)).then(w => w.setWindowSystemBarEnable(v ? [] : ['status','navigation']))` | 冷启动由 EntryAbility 管、热切换由设置页管（`PlayPage.ets:7216` 的 `getLastWindow(host)` 写法） |
| 14 | `pages/S2Editor.ets` 全屏查看层（根 `Stack` 见 `:1930-1936` 的 `.onAreaChange`） | 进入 `setWindowSystemBarEnable([])`；`onFullscreenTap()` 退出时恢复 `['status','navigation']` | 全工程唯一「没有 HDS 标题栏、内容就是照片」的界面 —— 唯一值得真隐藏栏的地方 |
| 15 | `app/entry/src/main/module.json5:18-19` | 可选：改 `"startWindow": "$profile:start_window"` | 冷启动第一帧与全屏布局对齐（GlintPlayer 已验证，§4.5） |

**不需要改**：`orientation` / `supportWindowMode` / `preferMultiWindowOrientation` / `maxWindowRatio` / `minWindowRatio`。
`supportWindowMode` 缺省就是 `["fullscreen","split","floating"]`（`应用声明支持智慧多窗.md:17-21`），写显式值只会**限制**；
`orientation` 缺省由系统判定，本工程没做横屏适配（§6 #7），此时别急着写 `"portrait"` 锁死，先补四方向 inset；
`setWindowLimits` 对手机主窗**无效**（`Interface (Window).md:19667`）；`maximize()` 属 PC/2in1，`deviceTypes:["phone"]` 用不上；
`exported: true`（`module.json5:20`）与全屏无关。

---

## §6 风险与坑（症状 → 原因 → 规避）

1. **标题贴屏幕最上沿**：隐藏栏后「潜影 / N 张」顶着屏幕上缘，玻璃条只剩一半。
   原因 = `avoidLayoutSafeArea:false`（`GlassTopBar.ets:111`）依赖 HDS 内部那 39vp 状态栏偏移，栏隐藏后归零。
   规避 = HDS 页面**不隐藏栏**（§1）；或该态给 `HdsNavigation` 加 `.padding({ top: 12 })` 并把 `glassBarInset()` 降到 76。
2. **胶囊压手势条 / 上滑误触回桌面**：底部胶囊离屏幕 4~14vp，点按钮变 Home。
   原因 = `safeBottomVp` 归 0（`S2Editor.ets:1029` 直接吃它）。规避 = `safeBottomInset()` 的 `Math.max(raw, 28)`，五处底部留白全改读它。
3. **分屏/悬浮窗下全屏失效、白边回来**：用户分屏后状态栏突然出现、内容缩回、胶囊错位。
   原因 = 文档明写「非全屏/最大化模式下配置不生效」（`Interface (Window).md:5118`），且失败**不报错**。
   规避 = 一律 `max()` 取值、不缓存「已隐藏」布尔；`avoidAreaChange` 已注册（`EntryAbility.ets:152`）会自动带回新值；
   必要时用 `getWindowStatus()`（`:8554`）判 `SPLIT_SCREEN/FLOATING` 时不隐藏栏。
4. **系统弹窗/相册选择器回来后状态栏闪一下**：从 PhotoPicker、分享面板、权限对话框返回时栏的显隐错帧。
   原因 = 那些是**子窗口/系统窗口**（`setSpecificSystemBarEnabled` 对子窗口不生效），恢复帧与 ArkUI 重排不同步。
   规避 = 在 `onForeground()` / `onWindowStageFocus` 里幂等重放 `applySystemBars()` + 栏颜色（`EntryAbility.ets:171-187`）；
   不要传 `enableAnimation: true`（默认 false）。
5. **侧滑返回吃掉编辑器/列表手势**：S2Editor 分屏拖动条贴左边起手会把页面 pop；市场拖拽排序在屏幕边缘起手无响应。
   原因 = `TYPE_SYSTEM_GESTURE`「当前所有设备均无此类型避让区域」（`Enums.md:99`），边缘 ~20vp 系统热区查不到、也不受栏显隐影响。
   规避 = 拖动/排序开始时 `setGestureBackEnabled(false)`、结束 `true`（`:4881`，仅全屏窗口生效、切后台自动恢复）；
   或把手势起手点限制在 `x >= 24`。
6. **截屏/多任务缩略图/录屏与别家不一致**：截出来的图没有状态栏，用户以为「App 截坏了」。
   原因 = 栏被真隐藏了。规避 = 默认不隐藏、开关默认关；开着时 S6 副标题写明「截屏不含状态栏」。
7. **折叠屏展开/横屏后页头被挖孔压住**：返回键、右上角菜单被挖孔/圆角裁掉。
   原因 = 只取 `topRect`/`bottomRect`（`EntryAbility.ets:191-196`），横屏刘海在 `leftRect`/`rightRect`。
   规避 = 照 GlintPlayer `EntryAbility.ets:545-585` 四方向全取，写 `safeStartVp/safeEndVp` 并让页头页脚使用。
8. **冷启动跳变**：点图标 → 一帧带状态栏的系统启动页 → 才进 `S0Splash`；开了全屏后这帧更刺眼。
   原因 = 只配了 `startWindowIcon/startWindowBackground`（`module.json5:18-19`）。规避 = 改 `"startWindow": "$profile:start_window"`。
9. **HDS 磨砂动效跳变**：列表滚到一半切开关，玻璃条从「有模糊」瞬间变「色板/无模糊」。
   原因 = 栏显隐触发窗口重排 + `IMMERSIVE_GRADIENT_BLUR` 重新采样。规避 = 只在稳定态切换（设置页里切）；
   切换后别立刻复位 `Scroller`；`systemMaterialEffect` 保持 IMMERSIVE+EXQUISITE（`GlassTopBar.ets:104-109`）。
10. **与 `setWindowSystemBarProperties` 混用**：恢复显示后栏颜色/图标色仍是旧值。
    原因 = HDS 文档「不建议混合使用 systemBarStyle 属性和 window 设置状态栏样式的相关接口」（`HdsNavigation.md:624`），
    本工程用的正是后者（`EntryAbility.ets:176-181`）。规避 = 单一来源（window 接口）+ 恢复栏后立刻重放颜色；不要给 `titleBar` 再加 `systemBarStyle`。

---

## §7 未核实项（要真机/日志才能定）

1. **隐藏栏后 `getWindowAvoidArea(TYPE_SYSTEM).topRect.height` 是否真为 0**。无文档明文；验证点就在
   `EntryAbility.ets:189-205`，补一行 `hilog.info(DOMAIN, TAG, 'avoid top=%{public}f bottom=%{public}f', topVp, bottomVp)`
   （GlintPlayer `:576-584` 就是这么打的），隐藏前后各看一次。
2. **`setWindowLayoutFullScreen(true)` 会不会改变 HDS 内部那 39vp 偏移**（预期不变：HDS 读避让区而非布局原点）。验证 = 量标题文字 y 是否仍是 148px≈42vp。
3. **给 `HdsNavigation` 加 `.padding({ top: 12 })` 在 `ignoreLayoutSafeArea(TOP)` 同时存在时是否被吃掉**
   （`安全区域.md:215`：`ignoreLayoutSafeArea` 先生效、`expandSafeArea` 在其基础上生效）。若被吃 → 改「外层 `Column` + 顶部 12vp 占位 + HdsNavigation」。
4. **三键导航用户**：`'navigationIndicator'` 隐藏后三键是否一起消失（文档说它「依用户设置表现为导航条或三键」），
   消失后只剩上滑/侧滑 —— 必须在「系统设置成三键导航」的真机上验一遍再定默认值。
5. **`setWindowSystemBarEnable` 在 HarmonyOS 6.1.1 手机上是否立即生效**：文档说「支持但不处于自由窗口状态的设备可正常调用」
   （`Interface (Window).md:5118`），手机属该类别；但 GlintPlayer 注释把前提写成「启动即 setWindowLayoutFullScreen(true)」。
   两种说法要分别试「只藏栏、不做布局全屏」是否生效。
6. **模拟器 vs 真机**：HDS 材质在模拟器无效（`EntryAbility.ets:55-58` 注释），模拟器上看的是兜底模糊，
   任何「是否铺满」的视觉判断都必须在真机做。
7. **S2Editor 全屏查看层的 `onAreaChange`（`:1930-1936`）在栏显隐瞬间会重算 `stageW/stageH`**；若用户在放大态（`isZoomed()`）切栏，
   `position()` 会跳一帧 —— 需确认是否要在切换时先退出缩放态。
8. `pages/SampleMatrixPage.ets`、`pages/OnboardingPage.ets`、`pages/PrivacyPage.ets`、`pages/SettingsPage.ets` 未逐个审「是否依赖窗口非全屏布局」
   （都不在 `HdsNavigation(` 名单里），#1 落地后要人工过一遍顶部/底部贴边。

---

## 摘要（15 行）

1. 现状根因：`EntryAbility.ets:148-205` 只改栏颜色，没调 `setWindowLayoutFullScreen(true)`，页面 `100%` = 安全区，上下各缺 39vp/37.9vp。
2. 第一步只加布局全屏：`EntryAbility.ets:150` 前插 `setWindowLayoutFullScreen(true)`，无权限、无副作用、必须早于 `loadContent`。
3. 第二步把 `GlassTopBar.ets:57` 的 `GLASS_SAFE_AREA_EDGES` 从 `[TOP]` 扩到 `[TOP, BOTTOM]`，内容才真铺到底边。
4. 真要藏栏得两把 API：`setWindowSystemBarEnable([])` + `setSpecificSystemBarEnabled('navigationIndicator', false)`（`'navigation'` 在 HarmonyOS 无设备支持）。
5. 藏栏 = 避让区大概率归零 → HDS 标题条从 39..102 掉到 0..56、标题贴顶：本项目 `avoidLayoutSafeArea:false` 的结构性依赖。
6. 所以推荐：HDS 三页永不藏栏，只在 S2Editor 全屏查看层藏（GlintPlayer 同策略：只有自绘播放页藏）。
7. 新公式：`glassBarInset()` = 栏可见 `status+56+8`(=103) / 栏隐藏 `12+56+8`(=76)；新增 `safeBottomInset() = max(raw, 28)`。
8. 底部五处统一改读：`S2Editor.ets:1029`/`:1848`、`MainPage.ets:82`/`:92`、`FilmSheet.ets:412`。
9. 布局全屏会整体上移 39vp：`AboutPage`/`DiagnosticsPage`/`EditorGuidePage`/`S8Storage` 需补 `ignoreLayoutSafeArea` 或页面 padding。
10. `module.json5` 不用动 orientation/supportWindowMode/maxWindowRatio；`setWindowLimits` 对手机主窗无效（文档明文）。
11. 侧滑返回热区无避让区可查、不受栏显隐影响；拖动冲突用 `setGestureBackEnabled(false/true)` 局部解决。
12. 横屏/折叠屏必须四方向取避让区（现只取 top/bottom），照 GlintPlayer `EntryAbility.ets:545-585`。
13. 回退开关：`debugService.ets` 加 `immersive_fullscreen`（默认 false）+ 冷启动回填 + S6 开关行即时生效。
14. GlintPlayer 一手证据：`EntryAbility.ets:256-267` 只做布局全屏 + `avoidAreaChange`；`PlayPage.ets:7216-7256` 才切 `[]`/`['status','navigation']`。
15. 先测三件：隐藏栏后 `topRect` 是否真 0、布局全屏是否改变 HDS 偏移、`padding({top:12})` 是否被 `ignoreLayoutSafeArea` 吃掉。
