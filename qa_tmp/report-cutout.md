# 挖孔区文字重叠 · 修复报告（v0.49.2 批次）

## 1 驳回原文

> 「挖孔区有文字重叠」控件坐标 `[[218,21,647,101]]`、`[[193,15,577,94]]`
> 机型：Pura 80 Pro+（直板、顶部居中挖孔）、Mate X5（折叠、展开态）；HarmonyOS 6.1 / API 24
> 截图：编辑界面说明页，大标题「编辑界面说明」起始 y≈15px（状态栏之上），x≈193px

## 2 涉及页面（全量排查）

`grep -rn "HdsNavigation(\|statusBarInset\|glassBarInset\|avoidLayoutSafeArea" app/entry/src/main/ets`：

| 页面 | 顶栏方式 | 本次处理 |
|---|---|---|
| EditorGuidePage.ets（驳回页） | HDS + glassTitleBar | 根容器 `padding({top: cutoutShift()})` |
| AboutDetailPage / AboutPage / DiagnosticsPage / OnboardingPage / PrivacyPage | 同上 | 同上 |
| S1Home / S6Settings / S7Market / S8Storage / SampleMatrixPage | 同上 | 同上 |
| S2Editor.ets | 自绘顶栏，读 `statusBarInset()` | 改读 `topInset()`（=max(状态栏,挖孔)） |
| S0Splash.ets | 无顶栏（内容垂直居中 + Blank） | 无需改（不贴顶部） |
| SettingsPage.ets | 仅承载 S6Settings | 无需改 |

结论：11 个 HDS 页 + 1 个自绘顶栏页全部覆盖；无第三处自绘顶部标题。

## 3 根因

1. `services/systemBars.ets` 的 `statusBarInset()`（IMERSIVE）只读 `TYPE_SYSTEM`；挖孔属 `TYPE_CUTOUT`。
   **状态栏隐藏后 `TYPE_SYSTEM.topRect=0`，而挖孔仍在**。Pura 80 Pro+ / Mate X5 展开态正是这条路径。
2. HDS `HdsNavigation` 的 `avoidLayoutSafeArea: true` 只避让「系统安全区」。沉浸全屏下安全区顶=0，
   HDS 把标题条画在窗口 y=0 → 标题文字落在 y≈3.3vp（≈11px），与驳回坐标 y=15/21px 吻合。
3. HDS `HdsNavigationTitleBarOptions.padding`（`@hms.hds.hdsBaseComponent.d.ets:1920-1944`）
   只有 `start`/`end`，**没有 top**，无法给标题条单独加顶内边距 → 只能把页面根容器整体下移。
4. 自绘顶栏的 S2Editor 也只读 `statusBarInset()`，同样漏挖孔。

## 4 改动（file:line）

| 文件 | 改动 |
|---|---|
| `app/entry/src/main/ets/services/systemBars.ets` | 新增 `CutoutInset`、`CUTOUT_TOP_KEY`/`CUTOUT_LEFT_KEY`、`readCutoutInset(win)`（读 `getWindowAvoidArea(TYPE_CUTOUT)`，px2vp 后写 AppStorage，hilog `cutout area topPx=… leftPx=…`）、`cutoutInset()`、`cutoutTopInset()` |
| `app/entry/src/main/ets/entryability/EntryAbility.ets` | `updateAvoidArea` 里在发布 statusBarVp 后调用 `readCutoutInset(mainWindow)`；异常分支把两个 key 归零 |
| `app/entry/src/main/ets/components/GlassTopBar.ets` | `topInset()=max(statusBarInset(), cutoutInset().top)`；`cutoutShift()=raw>0 ? raw+8 : 0`（raw=max(0, cutout−statusBar)）；`glassBarInset()=topInset()-raw+56+8` |
| `app/entry/src/main/ets/pages/S2Editor.ets:988` | `this.statusBar = topInset();`（import 改 `topInset`） |
| 11 个 HDS 页根容器 | `.padding({ top: cutoutShift() })`：AboutDetailPage:454、AboutPage:224、DiagnosticsPage:1295、EditorGuidePage:760、OnboardingPage:508、PrivacyPage:129、S1Home:2344、S6Settings:883、S7Market:1551、S8Storage:494、SampleMatrixPage:444 |

几何推导（S=状态栏 vp，C=挖孔底 vp，均为 0 时退化为原布局）：

- 根下移 `shift = C>S ? C−S+8 : 0`
- 标题条顶（绝对）= `S + shift` = `C+8`（沉浸 C>S 时）
- 标题文字顶（绝对）= 条顶 + 3.3（HDS 默认）= `C+11.3` → **≥ 挖孔底 + 8vp** ✅
- 内容顶（绝对）= `S + shift + glassBarInset` = `S + shift + (max(S,C) − (C−S) + 64)` = `C+72`
  = 条底 `C+64` + 8vp 呼吸 ✅

## 5 验收数值

**本机真机未实测**：`hdc list targets` → `[Empty]`（目标机 `2NP0224A10015764` 未连接，非占用问题），
`uitest dumpLayout` 无法执行。以下为驳回坐标（前）与按上面公式推算的修正值（后），真机待补。

| 项 | 前（驳回截图，px） | 后（代码推算，px @3.375px/vp） |
|---|---|---|
| 标题 Text top | 15 / 21 | `C+11.3vp`：若挖孔底 33vp → 44.3vp = **149.5px** |
| 标题 Text left | 193 / 218 | 不变（保持左对齐，未用居中取巧） |
| 与挖孔重叠 | 有（标题顶 15px < 挖孔底 ≈111px） | 无：标题顶 ≥ 挖孔底 + 8vp |
| 标题条高度 | 56vp | 56vp 不变；整体下移 `C−S+8`（沉浸态 = 挖孔高 + 8） |
| 内容首行 top | 132px（39vp） | `C+72vp`（沉浸 33vp 挖孔 → 105vp = 354px，仍在条下 8vp） |
| 状态栏可见、C<S | 原样 | `shift=0`，逐像素不变（旧机型零影响） |

若状态栏可见（S=39vp）但挖孔高于状态栏（展开态），`cutoutShift=C−39+8`，标题顶 = `C+11.3`，同样满足。

## 6 静态门禁

- `CompileArkTS`：`BUILD SUCCESSFUL in 9 s 320 ms`
- `check-ui-compliance.py`：98 个 .ets，图标 FAIL 0 / WARN 0，12 个 @Entry 全有 pageTransition
- `check-invisibles.py .`：无不可见字符
- 未构建正式包、未改版本号（按约束）

## 7 待补

- 真机 `uitest dumpLayout` 读 EditorGuidePage 标题 Text bounds，贴 `[left,top][right,bottom]` 数值确认 `top ≥ 挖孔底 + 8vp`。
- 真机 `hilog | grep "cutout area"` 记录 `topPx/leftPx/topVp`，确认 `TYPE_CUTOUT` 在 Pura 80 Pro+ 与 Mate X5 展开态的实际返回值。
