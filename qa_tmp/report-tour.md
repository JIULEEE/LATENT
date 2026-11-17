# 报告 · 交互式新手教程（TourOverlay）

日期：2026-11-09 · 代理：新手教程子代理 · 不改版本号、不改 `pages/S2Editor.ets`

## 1 现象 → 改法

**现象**：只有 `pages/OnboardingPage.ets`（4 步纯文字概念说明），第一次进编辑器没有任何引导；
用户原话：「最好弄个新手教程，可以指导用户操作」。

**改法**：新增遮罩式交互教程（挖孔高亮 + 气泡 + 下一步/跳过），第一次进编辑器自动出现一次，
设置里可重置；与原有概念页并存、互不引用。

| 文件 | 作用 | 关键行 |
|---|---|---|
| `app/entry/src/main/ets/model/tourGeometry.ets` | 纯算术：挖孔四块 / 气泡落点 / 胶囊与导出圆钮矩形 | `capsuleRect` L77、`editorCapsuleBottom` L89、`exportRect` L99、`maskRects` L110、`bubbleRect` L139 |
| `app/entry/src/main/ets/services/tour.ets` | 六步脚本 + `seen` 持久化 + 步骤机 | `TOUR_SEEN_KEY` L21、`TOUR_STEPS` L55、`PrefsTourSeenStore` L118、`tourSeen/setTourSeen/resetTour` L151/156/161、`TourSession` L169 |
| `app/entry/src/main/ets/components/TourOverlay.ets` | 浮层本体 + `TourHost`（OverlayManager 收口） | `TOUR_FADE_MS=220` L39、`tourOverlayBuilder` L57、`export struct TourOverlay` L67、`maskBlock` L153、`holeRing` L163、`TourHost` L290 |
| `app/entry/src/main/ets/pages/MainPage.ets` | 挂载点：进编辑器时排一次教程 | `tourHost` L77、`onPageShow` 收尾 L95、`onPageHide` L114、`scheduleEditorTour` L122、`showTour` L147、`abandonTourIfShowing` L163、`restartTour` L171、`S6Settings(... onRestartTour ...)` L288 |
| `app/entry/src/main/ets/pages/S6Settings.ets` | 「新手教程」重置行 | `@Event onRestartTour` L109、行 L545-560 |
| `app/entry/src/main/ets/pages/S1Home.ets` | 进编辑器时打标记（唯一 push 点） | L1310 `AppStorage.setOrCreate('tourEditorOpening', true)` |
| `engine-ohos/tests/arkts/tour.test.mjs` | 单测（9 组断言） | — |
| `engine-ohos/tests/arkts/run.sh` | 门禁注册（末尾 5 行） | — |
| `doc/05-开发文档/150-新手教程.md` | 步骤脚本 + 与使用指南的分工 | — |

### 挂载点为什么不是「MainPage 顶层 Stack」

任务书写的是「放在 MainPage 顶层 Stack 之上」，但**当前架构下 MainPage 被编辑器整页盖住**：
`S1Home.ets:1307` 用 `router.pushUrl({url:'pages/S2Editor'})` 压栈，`MainPage` 只是它下面的页。
挂在 MainPage 的 Stack 里的浮层在编辑器上**永远不可见**。
因此改为 `UIContext.getOverlayManager().addComponentContent()` 的窗口级 `ComponentContent`
（`components/TourOverlay.ets:290` 的 `TourHost`），既满足「不碰 S2Editor」，也能盖在编辑器上。
⚠ 这条能力只能在真机上最终确认，见 §5。

## 2 步骤表

| # | 标题 | 高亮目标 | 真高亮 | 矩形来源 |
|---|---|---|---|---|
| 1 | 导入照片 | 首页右上「＋」 | ✗ | 只贴气泡（编辑器里看不到首页） |
| 2 | 用示例照片试试 | 首页空态卡片 | ✗ | 只贴气泡 |
| 3 | 底部四颗药丸 | 底部胶囊 | ✓ | 常量推导（`capsuleRect`） |
| 4 | 材料：胶片/边框/相纸 | 子切换行 | ✗ | 只贴气泡（需先切「材料」页签，跨页驱动不了） |
| 5 | 参数怎么调 | 参数区 | ✗ | 只贴气泡（不同页签高度不同） |
| 6 | 导出与分享 | 右上导出圆钮 | ✓ | 常量推导（`exportRect`） |

**2 步真高亮 / 4 步退化为气泡。** 退化原因：`S2Editor` 的 `activeTab / materialSub / 参数区高度`
是页面私有状态，跨页既拿不到实测 `bounds`，也无法先切页签再量；按 AGENTS §0 又不许改 `S2Editor.ets`。

两处真高亮的精度：矩形完全由 `S2Editor` 的常量算出
（胶囊：`SPACE.pageH` 16 + `BAR_HEIGHT` 50 + `capsuleBottom()=max(round((16+safeBottom)/2), round(safeBottom))`；
导出：顶栏 `60+topInset()`、右内边距 16、圆钮 38、垂直居中），与真实控件**同源同值**，
不依赖任何测量（`model/tourGeometry.ets` 里逐条注释了对应的 `S2Editor` 常量）。

## 3 四条路径走查（代码分支）

1. **首次进编辑器**：`S1Home.openEditor` 写 `tourEditorOpening=true`（`S1Home.ets:1310`）
   → `router.pushUrl` → `MainPage.onPageHide`（`MainPage.ets:114`）读到标记并清零
   → `scheduleEditorTour()` L122：`tourSeen()==false` → 400ms 后（转场 250ms 之后）
   → `showTour()` L147 → `TourHost.show(screen, 0, ...)` → 浮层淡入 → 6 步。
   **完成/跳过** → `onFinish` → `setTourSeen(store,true)` + `TourHost.hide()`。
2. **第二次进编辑器**：`onPageHide` 仍会进 `scheduleEditorTour()`，但 `tourSeen()` 为 `true` 直接返回，
   不建定时器、不建浮层。
3. **点跳过**：`TourOverlay` 的「跳过」按钮 → `onFinish(false)` → `setTourSeen(store,true)` + `hide()`
   → 日志 `[TOUR] finish completed=false`。中途离开（返回键）走 `MainPage.onPageShow` L95
   → `abandonTourIfShowing()` L163：同样写 `true` 并收浮层（不会出现「关不掉的教程」）。
4. **设置里重看**：设置 →「指南与显示偏好」→「新手教程」（`S6Settings.ets:545`）
   → `resetTour()` 写 `false` → `onRestartTour()` → `MainPage.restartTour()` L171
   → 切回首页 tab + `homeToken+1` + toast「已重置：再进一次编辑器即可看到新手教程」
   → 下一次进编辑器按路径 1 重新出现。（压在 `SettingsPage` 里时没有宿主监听，
   标记同样被清掉，只是不会自动跳回首页。）

## 4 验收数值

- **编译**：`hvigorw assembleHap --no-daemon` → `BUILD SUCCESSFUL`（11s 772ms），
  产物 `app/entry/build/default/outputs/default/latent-default-signed.hap`（29,211,226 B，12:15）。
- **单测**：`bash engine-ohos/tests/arkts/run.sh` 全绿；本模块 `tour.test.mjs`
  **9 组断言 / 全部通过**：
  1. `seen` 键 = `tour_seen_v1`，默认 false，只读不写；
  2. `setTourSeen(true)` → `tourSeen()==true`，写入 1 次；
  3. `resetTour()` → false；
  4. 步骤推进/回退两端夹取（`1/6` → `2/6` → `1/6`，第一步 `prev()` 返回 false）；
  5. 越界开步夹到末步，`isLast=true`，`next()` 返回 false 且下标不动；
  6. 中途（第 3 步）不写 `seen`；`finish()`（跳过）后写入 1 次且为 true；
  7. `capsuleRect`：x=16、宽=屏宽−32、高=50、下沿=屏高−`capsuleBottom(28)`=28；
     `exportRect`：右沿=屏宽−16、38×38、y=`topInset`+11；
  8. 气泡落点：洞在上半 → 放下（`exp.y+38+12`）；洞在下半 → 放上（`cap.y−12−h`）；
     无洞 → 贴底但被「底部避让+16」夹住（780−28−16=736）；超高气泡夹到 `topInset+16`；
  9. 四块遮罩面积守恒：面积和 = 屏面积 − 洞面积（不重叠、不缺角），越界洞不产生负尺寸。
- **静态检查**：`check-ui-compliance.py` → `检查 55 处图标 · FAIL 0 · WARN 0 · RESULT: PASS`
  （含「所有 `@Entry` 已挂 `pageTransition`」12/12）。
- **`check-invisibles.py`**：无不可见字符。**`check-fr-table.py`**：187 个引用，问题 0。

### 合规自查

| 项 | 值 |
|---|---|
| 气泡正文对比度 | `#9BA3A8` on `#1B1B1E` ≈ 6.4:1 ≥ 4.5 ✓ |
| 标题对比度 | `#EDEDEF` on `#1B1B1E` ≈ 15:1 ✓ |
| 按钮热区 | 跳过/上一步/下一步/完成 一律 `height(44)` + `minWidth ≥64` ✓ |
| 淡入动效 | `animateTo({duration: 220, curve: pageCurve()})`，纯透明度，无 `translate/offset` ✓ |
| 图标 | 本模块无 `SymbolGlyph`（不触发 §1.1 窄字形规则） |

## 5 遗留 / 真机待补

1. **浮层层级**：`OverlayManager.addComponentContent` 的节点默认挂在「当前页」的浮层树最高层。
   若某机型上它随 `MainPage` 一起隐藏（编辑器里看不到教程），需要改用
   `addComponentContentWithOrder(content, promptAction.LevelOrder.clamp(...))` 抬高层级。
   `TourHost.show` 已包 `try/catch`：挂不上就当没有教程，**绝不会挡住编辑器**。
   ⇒ 标「编译/静态验收通过，真机待补」。
2. **高亮精度**：第 3、6 步是常量推导，未做 `dumpLayout` 实测比对（浮层与控件不在同一页，
   `uitest dumpLayout` 无法同时读到两者）。真机上建议在 360/430vp 两档各截一张图核对偏差。
3. **未做**：教程不拦系统返回键；挖孔内控件可点，点完页面状态可能变（第 3 步胶囊高亮仍有效）。
4. **顺带修复**：`model/editorGuide.ets:1188` 引用了不存在的系统资源 `sys.symbol.cube`
   （本代理到达时仓库处于编译失败状态，非本轮改动引入），改成既有资源
   `sys.symbol.cube_and_arrow_down`，否则整包无法编译、本功能也无法验证。
   ⚠ 该文件属于 v0.51.0 的另一路改动，收口代理合并时请留意。

## 6 末行摘要

1. 步骤数：**6 步**
2. 真高亮 **2 步**（底部胶囊 / 右上导出，常量推导）/ 退化为气泡 **4 步**
3. 持久化键：`latent_tour` 库 → `tour_seen_v1`（默认 false）
4. 重看入口：设置 →「指南与显示偏好」→「新手教程」（`pages/S6Settings.ets:545`）
5. 单测：**9 组断言全部通过**（`tour.test.mjs`），`run.sh` 全绿
6. 编译：`assembleHap` **BUILD SUCCESSFUL**（未构建发布包、未改版本号）
