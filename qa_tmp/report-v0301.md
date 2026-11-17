# v0.30.1 真全屏（沉浸式）实现报告

范围：只改 `app/`。版本 `versionCode 3001` / `versionName "0.30.1"`（`app/AppScope/app.json5`）。
设备：模拟器 `127.0.0.1:5555`（1320×2856，密 3.5px/vp，x86_64，无 Vulkan）。
构建产物：`engine-ohos/dist/LATENT-v0.30.1-arm64-sign.hap`（25M，44 个 .spv）、`dist/LATENT-v0.30.1-x86_64-sign.hap`（模拟器用）。

---

## §0 本次最重要的一条结论（决定后面所有数字怎么读）

**`setWindowLayoutFullScreen(true)` 在「栏可见」时不会把页面原点搬到屏幕 (0,0)。**

实测证据（同一台模拟器、同一次启动）：

| 观测 | v0.30.0（未开布局全屏） | v0.30.1（已开布局全屏） |
| --- | --- | --- |
| 窗口矩形（`hidumper -s WindowManagerService -a '-a'`） | `[0 0 1320 2856]` | `[0 0 1320 2856]`（本来就满屏） |
| `getWindowAvoidArea(TYPE_SYSTEM)` | top 136px / bottom 39px | top **136px** / bottom **0** |
| 首页 root（`uitest dumpLayout`） | `[0,137][1320,2856]` | **`[0,137][1320,2856]`（没变）** |
| `TabContent` | `[0,137][1320,2758]` | `[0,137][1320,2856]`（**底部 98px 让出来了**） |

也就是说：布局全屏真正生效的是**底部避让区（导航条那一截）归零**——内容能铺到屏幕下沿、不再被窗口在下边截一刀；而**顶部那 137px 是 ArkUI 页面根按 `AvoidArea.topRect` 自己下移的**，只要状态栏还在，root 就永远是 `[0,137]`，`expandSafeArea` / `.ignoreLayoutSafeArea` / 外层再包一层 Stack 都移不动（三种都试过，见下表「无效实验」）。

所以本版本的能力边界是：

- **默认（开关关、栏可见）**：页面相对几何**与 v0.30.0 逐像素一致**（首页主标题仍 `(56,148,239,255)`），变化只在「底部多了 98px 可铺区」——这正是用户要的「照片到屏幕底」。
- **开关开 / 全屏查看层**：状态栏真隐藏 → `topRect` 归 0 → **root 变 `[0,0][1320,2856]`**，这才是「真全屏」。

## §1 改动表（对齐 report-fullscreen.md §5 的 15 条）

| # | 位置 | 改什么 | 为什么 | 状态 |
| --- | --- | --- | --- | --- |
| 1 | `app/entry/src/main/ets/entryability/EntryAbility.ets:168` | `windowStage.getMainWindowSync().setWindowLayoutFullScreen(true)`，**放在 `loadContent('pages/S0Splash', cb)` 的成功回调里**（`hilog 'S0Splash loaded'` 之后），catch 只打日志 | 早于 `loadContent` 调，窗口还没创建，API 返回 `1300002`（`avoid area not ready`）；放到回调里才稳定生效 | ✅ |
| 2 | `app/entry/src/main/ets/services/systemBars.ets:31`（`applySystemBars`） | `setWindowSystemBarEnable(hide ? [] : ['status','navigation'])` + `setSpecificSystemBarEnabled('navigationIndicator', !hide)`，两条各自 catch、各自打日志 | 藏底部只能靠 `navigationIndicator`（`navigation` 参数无设备支持），两条必须成对 | ✅ |
| 3 | `app/entry/src/main/ets/components/GlassTopBar.ets:33` | `GLASS_BAR_TITLE_H = 56`（沿用）；新增导出 `GLASS_BAR_BOTTOM_MIN = 28`（:50）、`GLASS_BAR_TITLE_TOP_GAP = 3.4`（取证基线，:44） | 56 是 HDS MINI 条高；28 是手势条高度量级；3.4 是隐藏栏后标题上沿的实测呼吸 | ✅ |
| 4 | 同文件 `:86` `glassBarInset()` | 双分支：栏可见 `status + 56 + 8`（=103）／栏隐藏 `56 + 8`（=64）；新增 `statusBarInset()`（:96）与 `safeBottomInset()`（:106） | 隐藏栏后 `statusVp = 0`，再算 39 会把内容推下去一条空带；编辑器没有 HDS 条，得自己让状态栏 | ✅ |
| 5 | 同文件 `:75` `GLASS_SAFE_AREA_EDGES` | 试过扩到 `[TOP, BOTTOM]`，**实测无收益且与标题条塌陷无关，已回退** `[LayoutSafeAreaEdge.TOP]`，注释写明两次实验 | 底部铺到底由布局全屏本身完成（`TabContent` 2758→2856），不需要 BOTTOM | ✅（回退，附实测） |
| 6 | `app/entry/src/main/ets/pages/S2Editor.ets:1046` | `capsuleBottom()` = `max(round((16 + safeBottomInset())/2), round(safeBottomInset()))` | 折半是用户 2026-11-04 要的「贴合」，但布局全屏后 `bottomRect` 两种世界都是 0，折半值 22vp 会落进 28vp 手势条区（实测胶囊下沿 2779px，手势条 2758..2856）；取两者较大后 28vp | ✅ |
| 7 | `S2Editor.ets:1870` | `padding({ bottom: SCROLL_BOTTOM_PAD + safeBottomInset() })` | 导出页滚到底时最后一行不被手势条压 | ✅ |
| 8 | `app/entry/src/main/ets/pages/MainPage.ets:82`、`:92` | 两处 `barBottomMargin: Math.round(BAR_BOTTOM_MARGIN + safeBottomInset())`，删掉本页自己的 `SAFE_BOTTOM_KEY`/`@Local safeBottom` | 五处底部留白必须同一个来源，否则设置页藏了栏、首页还按旧值留白 | ✅ |
| 9 | `app/entry/src/main/ets/components/sheets/FilmSheet.ets:415` | `bottom: 88 + safeBottomInset()` | 抽屉底边不压手势条（注：FilmSheet 目前**没有任何文件实例化**，属预留件，改它是为口径统一） | ✅ |
| 10 | AboutPage / AboutDetailPage / DiagnosticsPage / EditorGuidePage / OnboardingPage / PrivacyPage / S1Home / S6Settings / S7Market / S8Storage / SampleMatrixPage | **无需改动**：11 个 `HdsNavigation(` 页面本来就都带 `.ignoreLayoutSafeArea(GLASS_SAFE_AREA_TYPES, GLASS_SAFE_AREA_EDGES)`（`grep -rn ignoreLayoutSafeArea` 逐条核对） | 调研报告「四页缺」的依据已过时 | ✅（实测本已满足） |
| 11 | `app/entry/src/main/ets/services/debugService.ets:21`、`:246`、`:255` | `KEY_IMMERSIVE = 'immersive_fullscreen'`；`loadImmersiveFullscreen()` / `saveImmersiveFullscreen()`（store `latent_debug`，默认 false） | 默认关：全屏是偏好，不是默认行为 | ✅ |
| 12 | `EntryAbility.ets:94`、`:179`、`:182` | `AppStorage.setOrCreate(IMMERSIVE_KEY, loadImmersiveFullscreen(context))`；`loadContent` 之后按该值 `applySystemBars(win, immersive)`，日志 `cold start immersive=%d → applySystemBars` | 冷启动回填：强杀重启后仍保持用户选择 | ✅（§3 有实测） |
| 13 | `app/entry/src/main/ets/pages/S6Settings.ets:151`、`:223`、`:564` | 「沉浸全屏」开关（副标题「隐藏状态栏与底部导航条；截屏不含状态栏」）：`setImmersive()` = 更新 `@Local` → 存 preferences → 写 `AppStorage` → `applySystemBarsOf(ctx, enabled)` | 热切换即时生效，且与冷启动走同一条出口 | ✅ |
| 14 | `S2Editor.ets:751`、`:760`、`:787` | 进入 `logBars('enter → hide bars')` + `applySystemBarsOf(ctx, true)`；退出 `logBars('exit → restore bars')` + `restoreSystemBarsOf(ctx)`；`frameReady()` 挡住时 `logBars('enter skipped (frame not ready)')`；顶栏 `.height(60 + this.statusBar)` + `.padding({ top: this.statusBar })` | 编辑器是唯一没有 HDS 标题栏的界面；退出要恢复成**用户设置的那一态**而不是无条件显栏；留痕便于真机排查 | ✅（§4 有调用序列） |
| 15 | `module.json5` 的 `startWindow` | **未做** | `app/entry/src/main/resources/base/profile/` 里根本没有 `start_window` profile，新增资源风险 > 收益，且第一帧在模拟器上无法取证 | ⛔ 未做（可选） |

**无效实验（做了、撤了，留档避免重复踩）**

| 尝试 | 结果 |
| --- | --- |
| `HdsTabs` / `HdsNavigation` / 外层 `Stack` 上 `.ignoreLayoutSafeArea([TOP,BOTTOM])` | root 仍 `[0,137]`，137px 一动不动 |
| `expandSafeArea`（只延绘制、不改布局） | 同上 |
| 隐藏系统栏后再 `setTimeout(1200)` 重排一次 | 无差别，已删 |
| `avoidLayoutSafeArea: false`（v0.29.0 的选择） | 布局全屏下 HDS 从 56vp 条高里扣掉 39vp → 条只剩 59px、标题文字被裁掉；改回 `true` 恢复 `[0,137][1320,332]` |
| `MainPage` 外面包一层 Stack 再挂 safe area | 无效，**已回退**成原来的直接 `HdsTabs`（diff 干净） |

---

## §2 四数表（9 页 + 编辑器 + 沉浸世界对照）

单位 px（vp）。“首内容 y”= 标题条下沿以下第一个**内容**元素（文字/图片/分段条）的上沿像素。
密度 3.5：137px = 39.1vp，195px = 55.7vp，196px = 55.9vp，98px = 28vp。

### 2.1 默认世界（开关关、栏可见；这是 v0.30.0 的同一世界，逐像素一致）

| 页面 | 状态栏高 | 标题条高 | inset (`glassBarInset()`) | 首内容 y | 压叠/空带检查 |
| --- | --- | --- | --- | --- | --- |
| 首页 S1Home | 137 (39.1vp) | 195 (55.7vp) | 103vp | 360（照片首行上沿） | 标题 `148..255` 在条内；条下 28px=8vp 即内容，无空带 |
| 市场 S7Market | 137 | 195 | 103vp | 386（胶片/相纸/边框 分段条） | 标题 `148..255`；无压叠 |
| 设置 S6Settings | 137 | 195 | 103vp | 458（「导入与显示」组头） | 标题 `148..255`；组头前 126px=36vp 是**分组设计留白**（与「导出」「调试」组头同值），非布局问题 |
| 关于 AboutDetailPage | 137 | 195 | 103vp | 388（「潜影」字标） | 标题居中 `161..243`；无压叠 |
| 引擎诊断 DiagnosticsPage | 137 | 195 | 103vp | 402（「引擎」组头） | 同上 |
| 编辑界面说明 EditorGuidePage | 137 | 195 | 103vp | 416（导语段） | 同上 |
| 使用指南 OnboardingPage | 137 | 195 | 103vp | 867（居中插图） | 居中版式，无顶部空带 |
| 存储与清理 S8Storage | 137 | 195 | 103vp | 416（「已用」） | 同上 |
| 样张矩阵 SampleMatrixPage | 137 | 195 | 103vp | 360（引擎错误横幅） | 同上（横幅是模拟器无 Vulkan 的真因提示） |
| 编辑器 S2Editor | 137 | 209（自绘条 60vp + 状态栏 39.1vp） | 用 `statusBarInset()`=39.1vp | 346（胶片参数区上沿） | 顶栏 Row `[0,137][1320,346]`，标题圆钮 `175..308` |

> 取证文件：`qa_tmp/r1.json`（首页）、`p_market.json`、`s2.json`、`p_about.json`、`p_diag.json`、`p_editguide.json`、`p_guide.json`、`p_storage.json`、`p_matrix2.json`、`e1.json`（编辑器）。截图：`v0301-home-after-revert.jpeg`、`v0301-market.jpeg`、`v0301-editor-safe.jpeg`。

### 2.2 沉浸世界（开关开 / 全屏查看层：栏隐藏）

| 页面 | 状态栏高 | 标题条高 | inset | 首内容 y | 检查 |
| --- | --- | --- | --- | --- | --- |
| 设置 S6Settings（代表值） | **0** | 196 @ y=0 | **64vp** | 212 | 标题字 `12..119` → 标题上方仅 **12px = 3.4vp**（< 8vp，不触发「标题上方一大块空」）；条下 16px 即内容 |
| 其它 HDS 页 | 0 | 196 @ y=0 | 64vp | 同构 | 同一套 HdsNavigation，几何一致 |
| 编辑器 S2Editor（无 HDS 条） | **0** | 210（自绘条 60vp，`statusBarInset()` 归 0 所以不再加 39.1） | 0 | 210（胶片参数区上沿） | 顶栏 `Row [0,0][1320,210]`，标题圆钮贴顶、**无顶部空带**；胶囊下沿 2758 → 28vp（`qa_tmp/i5.json`、`qa_tmp/v0301-editor-immersive.png`） |

对照证据：`qa_tmp/t1.json`（沉浸世界设置页）、`qa_tmp/v0301-switch-on.png`、`qa_tmp/t2.json`（冷启动仍沉浸）。

### 2.3 底部三处（验收 #3）

| 位置 | dump bounds | 距屏幕底 | 结论 |
| --- | --- | --- | --- |
| 首页胶囊（HdsTabs 浮动条）`Stack [135,2506][1185,2702]` | 下沿 2702 | 2856−2702 = **154px = 44vp** | ≥28vp ✅ |
| 编辑器胶囊 `Column [0,2583][1320,2758]` | 下沿 2758 | 2856−2758 = **98px = 28vp** | ≥28vp ✅（修复前 77px=22vp，落进手势条） |
| FilmSheet 抽屉 | `bottom: 88 + safeBottomInset()` = 116vp | — | 未被实例化，按代码路径给证（`FilmSheet.ets:415`） |

截图：`qa_tmp/v0301-editor-safe.jpeg`（胶囊在圆点手势条上方，未压）、`qa_tmp/v0301-home-after-revert.jpeg`（首页胶囊）。

---

## §3 「沉浸全屏」开关可逆 + 强杀重启（验收 #4）

> 前提说明：**本模拟器支持 `setWindowSystemBarEnable([])`**，实测状态栏真的消失（不是「模拟器不支持」那种情况）。证据如下。

| 步骤 | 命令 / 动作 | 证据 |
| --- | --- | --- |
| 0 关（基线） | 设置页「沉浸全屏」= 关 | `qa_tmp/v0301-switch-off.png`：状态栏在，root `[0,137]`，`TitleBar [0,137][1320,332]` |
| 1 开 | 点 Toggle（`S6Settings.ets:564` → `setImmersive()`） | 日志 19:29:46 `LatentBars: setWindowSystemBarEnable([]) ok` / `navigationIndicator enable=0 ok`；`avoid area top=0.0 bottom=0.0`；**root `[0,0][1320,2856]`**、`TitleBar [0,0][1320,196]`（`qa_tmp/t1.json`）；截图 `qa_tmp/v0301-switch-on.png`：状态栏区域变内容（「设置」贴顶、时钟/电量消失），底部手势条也消失 |
| 2 强杀重启 | `aa force-stop com.latentfilm.app` → `aa start -a EntryAbility -b com.latentfilm.app` | 日志 19:30:07 `cold start immersive=1 → applySystemBars` → `setWindowSystemBarEnable([]) ok`；**root 仍 `[0,0][1320,2856]`**（`qa_tmp/t2.json`）；截图 `qa_tmp/v0301-coldstart-immersive.png` |
| 3 关回去 | 再点 Toggle | 日志 19:30:41 `navigationIndicator enable=1 ok`；`avoid area top=38.9 bottom=0.0`；**root 回 `[0,137]`**、`TitleBar [0,137][1320,332]`（`qa_tmp/t4.json`）；截图 `qa_tmp/v0301-switch-off-again.png` |

结论：开关**可逆**，冷启动回填（preferences + `AppStorage`）**有效**，偏好键 `immersive_fullscreen`。

---

## §4 全屏查看层调用序列（验收 #5）

设备无 Vulkan，用应用自带的「模拟渲染」（`aa start ... --ps mockRender true`）让 `frameReady()` 成立后操作；进出各一次：

```
19:19:29.275  LatentBars: viewer fullscreen: enter → hide bars
19:19:29.278  LatentBars: setWindowSystemBarEnable([]) ok
19:19:29.278  LatentBars: navigationIndicator enable=0 ok
19:19:29.317  LatentM1:  avoid area top=0.0 bottom=0.0 vp rect={"left":0,"top":0,"width":0,"height":0}
19:19:54.816  LatentBars: viewer fullscreen: exit → restore bars
19:19:54.820  LatentBars: setWindowSystemBarEnable([status,navigation]) ok
19:19:54.821  LatentBars: navigationIndicator enable=1 ok
19:19:54.859  LatentM1:  avoid area top=38.9 bottom=0.0 vp rect={"left":0,"top":0,"width":1320,"height":136}
```

- 进入截图 `qa_tmp/n4.jpeg`：状态栏/手势条都不见了，照片铺满（右上 `2.5×` 角标是缩放指示），dump `qa_tmp/n4.json` root `[0,0]`。
- 退出截图 `qa_tmp/n5.jpeg`：状态栏（07:19）与手势圆点回来，dump `qa_tmp/n5.json` root `[0,137]`。
- 复现口径：全屏层入口是「点画布」（`S2Editor.ets:1971` → `onFullscreenTap`）；**分屏预览状态下画布点击被比较层 `Row` 吃掉**，先点中线手柄 `(661,1205)` 切回单张再点画布。
- `enter skipped (frame not ready)` 这条日志也存在：引擎不可用（模拟器无 Vulkan）时点了画布只会留痕、不会进黑屏。

---

## §5 门禁输出（验收 #6，全绿）

```
$ bash engine-ohos/scripts/build-hap.sh --app
BUILD SUCCESSFUL
verify: Verify success
dist/LATENT-v0.30.1-arm64-unsigned.hap   25679543  db01a64d
dist/LATENT-v0.30.1-arm64-sign.hap       25764048  954fa613
HAP 内 .spv: 44（期望 44）

$ bash engine-ohos/tests/arkts/run.sh
… printui: 21 passed, 0 failed
… paramsContract: 8 passed（含「NaN/Infinity 被夹成有限值」）

$ python engine-ohos/scripts/check-invisibles.py .
没有不可见字符                                  (exit 0)

$ python engine-ohos/scripts/check-fr-table.py
FR 表实现位置：检查 80 个引用，问题 0 个          (exit 0)

$ python engine-ohos/scripts/check-market-data.py
films 27/27 · papers 7/7 · frames 10/10
RESULT: PASS                                    (exit 0)
```

模拟器侧另装 `--abi x86_64` 包做全部 UI 取证（`dist/LATENT-v0.30.1-x86_64-sign.hap`）。

---

## §6 未验证项（真机项清单）

1. **真机 `setWindowSystemBarEnable([])`**：模拟器上生效（§3），真机的 Dock/手势条组合未验证；分屏/悬浮窗下文档明写「不生效但不报错」，本版本靠 `catch` 只打日志。
2. **分屏 / 悬浮窗 / 折叠屏展开态**：布局全屏与藏栏在这些窗口形态下的行为、以及 `-V2` 里的「返回时栏显隐错帧」都未验证（模拟器只跑默认全屏窗口）。
3. **Vulkan 引擎画面**：模拟器 `fma is not fused` 直接失败，所以「真全屏下照片是否铺满、重印后是否需要重算 stageW/H」只能靠 mock 渲染（渐变图）验证布局，不能验证成片。
4. **`PrivacyPage`**（首启门控页）没截到：本机许可已确认过，重新触发要清应用数据，会连带清掉本轮的 `immersive_fullscreen` 偏好；代码路径与其它页同一套 `HdsNavigation + ignoreLayoutSafeArea`，未单独取证。
5. **第 15 条 `startWindow` profile**：未做（见 §1），第一帧冷启动闪屏的真机观感未验证。
6. **导出页 / 印相面板在沉浸世界里的底部留白**：只验证了默认世界（导出页 `padding` 代码路径已改，未逐页截图）。
7. **`navigationIndicator` 隐藏后的上滑手势**：模拟器手势区仍按 28vp 计（我们按 28 留白），真机若手势条更高（如 34vp）需重测一次。

---

## 摘要（15 行）

1. v0.30.1 只改 `app/`，版本 3001 / 0.30.1，arm64 与 x86_64 双包均构建通过。
2. 新增 `services/systemBars.ets` 作为「藏/显两条栏」的唯一出口（两条 API + 日志 + 全 catch）。
3. `EntryAbility` 在 `loadContent` 回调里 `setWindowLayoutFullScreen(true)`，冷启动按偏好回填栏状态。
4. 关键结论：布局全屏生效的是「底部避让区归零」，**栏可见时 root 仍是 `[0,137]`**（实测，非实现缺陷）。
5. 因此默认世界的页面几何与 v0.30.0 **逐像素一致**（首页标题 `(56,148,239,255)` 不变）。
6. 栏隐藏时 root 才变 `[0,0]`，标题条 `[0,0][1320,196]`，标题字 `12..119`（上沿 3.4vp）。
7. HDS 标题条必须 `avoidLayoutSafeArea: true`；`false` 会让条塌成 17vp、标题被裁（已实测复现）。
8. `glassBarInset()` 双分支：栏可见 103vp / 栏隐藏 64vp；新增 `statusBarInset()`、`safeBottomInset()`。
9. 编辑器胶囊改 `max(折半, safeBottomInset())`：修复前 22vp 落进 28vp 手势条，现在正好 28vp。
10. 底部三处实测：首页 44vp、编辑器 28vp、FilmSheet 116vp（代码路径），均 ≥28vp。
11. 「沉浸全屏」开关默认关、键 `immersive_fullscreen`，开→藏栏→强杀重启仍藏→关回恢复，全链有日志与 dump。
12. 全屏查看层进出调用序列完整（`enter → hide` / `exit → restore`），截图证明栏真消失了。
13. 无效实验留档：给 safe area 加 BOTTOM、`expandSafeArea`、外层包 Stack 都移不动那 137px（已回退）。
14. 门禁全绿：build-hap、arkts 测试（21+8…）、check-invisibles、check-fr-table（80 引用 0 问题）、check-market-data。
15. 未验证：真机栏显隐/分屏、Vulkan 成片、PrivacyPage、`startWindow`、真机手势条高度——清单见 §6。
