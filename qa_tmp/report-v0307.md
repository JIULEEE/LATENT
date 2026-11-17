# v0.30.7 应用层验收报告（自动握持 + 市场悬浮位置对齐首页 FAB）

构建：`engine-ohos/scripts/build-hap.sh --app` → `engine-ohos/dist/LATENT-v0.30.7-arm64-sign.hap`
（24,529,869 B，sha256 `df11864d…`，HAP 内 .spv 44/44）
版本：`app/AppScope/app.json5` → versionCode **3007** / versionName **"0.30.7"**（设置页显示 `v0.30.7 (3007)`）
设备：`hdc -t 2NP0224A10015764`（1260×2844，密度 3.375，1vp = 3.375px）

---

## §1 自动握持

### 1.1 实现位置

| 文件 | 改动 |
| --- | --- |
| `app/entry/src/main/module.json5` | 新增 `"requestPermissions": [{ "name": "ohos.permission.DETECT_GESTURE" }]`（system_grant + normal，无运行时弹窗、无 ACL） |
| `app/entry/src/main/ets/services/handSide.ets`（新） | 握持状态机：`HandSide = 'left' \| 'right'`、`HandSideMode = 'auto' \| 'right' \| 'left'`、preferences 双键（用户选择 `fab_side` / 生效侧 `fabLeft`）、`startHoldingWatch/stopHoldingWatch` |
| `app/entry/src/main/ets/entryability/EntryAbility.ets` | `onCreate`→`initHandSide(ctx)`；`onWindowStageCreate` 回调 + `onForeground`→`startHoldingWatch()`；`onBackground`→`stopHoldingWatch()`（只在可见时订阅） |
| `app/entry/src/main/ets/pages/S6Settings.ets` | 「握持方式」三档 `自动（跟随握持手）/ 右手 / 左手`，默认 `auto`，旧值 `right\|left` 直接可读 |
| `app/entry/src/main/ets/pages/S1Home.ets` | 导入 FAB、多选删除圆钮共用 `fabLeft`（`aboutToAppear` 订阅、`aboutToDisappear` 注销） |
| `app/entry/src/main/ets/pages/S7Market.ets` | 三段悬浮圆钮共用同一 `fabLeft` |

事件映射（`handSide.ets`）：`LEFT_HAND_HELD=1 → 'left'`、`RIGHT_HAND_HELD=2 → 'right'`，
`NOT_HELD=0 / BOTH_HANDS_HELD=3 / UNKNOWN_STATUS=16` **一律忽略**（双手握持时来回切会让按钮跳动）。
`startHoldingWatch` 全 try/catch：`motion` 缺失或 801 不支持时静默降级，不阻断启动。

### 1.2 API 注册证据（真机 hilog）

```
I A0D005/com.latentfilm.app/LatentHand: holding_hand: on ok
I A0D005/com.latentfilm.app/LatentHand: holding_hand: event=ignore status=0      ← NOT_HELD 被忽略
I A0D005/com.latentfilm.app/LatentHand: holding_hand: debug build=yes
I A0D005/com.latentfilm.app/LatentHand: holding_hand: forced side=left
I A0D005/com.latentfilm.app/LatentHand: holding_hand: forced side=right
I A0D005/com.latentfilm.app/LatentHand: holding_hand: forced side=none
```

`on ok` 在每次冷启动 / 回前台都出现（`hdc shell hilog -x | grep holding_hand`），
冷启动后立刻有 `event=ignore status=0`，说明**订阅确实在收事件**且 NOT_HELD 不误切。

### 1.3 三处同时翻转（注入调用，非改系统设置）

真机 `hdc shell` 没有模拟握持的接口，用 debug 注入入口 `cycleForcedHandSide()`
（左 → 右 → 取消），有两条 UI 通路，**都已实测可用**：

1. 隐藏手势：长按「握持方式」行 2 秒（`LongPressGesture({ repeat:false, duration:2000 })`）。
2. debug 行（`isDebugBuild()` 门槛）：设置页「调试」卡里的「握持演示（仅调试）」，点一下循环一次。

| 状态 | 首页导入 FAB | 首页多选删除圆钮 | 市场三段圆钮 | 截图 |
| --- | --- | --- | --- | --- |
| 强制左 | 左下 | 左下（红垃圾桶 + 计数） | 左下竖排 | `shots-v0307/left_home.jpeg`、`left_multiselect.jpeg`、`left_market.jpeg` |
| 强制右 | 右下 | 右下 | 右下竖排 | `shots-v0307/right_home.jpeg`、`right_market.jpeg` |
| 取消（auto） | 跟随识别（本机当前右手） | 同 | 同 | `shots-v0307/settings_auto_final.jpeg`（`握持方式 自动 / 自动 · 当前右手`） |

长按注入命令（真机复现，3 秒按住同一坐标）：

```bash
hdc -t <dev> shell "uinput -T -d 600 1520 -i 3000 -u 600 1520"
hdc -t <dev> shell "hilog -x | grep forced | tail -1"
```

### 1.4 三个真机踩坑（都已修，改动保留在代码里）

1. **`isDebugBuild()` 恒为假** —— 原实现用 `GET_BUNDLE_INFO_DEFAULT`，`info.appInfo` 里没有 `debug` 字段，
   导致「隐藏手势 + debug 行」全部静默失效。改用 `GET_BUNDLE_INFO_WITH_APPLICATION` 后恢复（`holding_hand: debug build=yes`）。
2. **List 里的普通 `.gesture()` 收不到长按** —— 2 秒静止按住无任何回调（`uinput -T -d … -i 3000 -u …` 实测确实按住 3.4s）。
   改用 `.priorityGesture()` 后长按稳定触发（上面的 `forced side=…` 就是长按打出来的）。
3. **文案漏一次刷新** —— `forcedHandSide()` 是模块级变量，`left→right` 时 `fabLeft` 变、`right→取消` 时不变，
   只靠 `fabLeft` 触发重渲染会留下「调试强制：右手」。新增 `@Local forcedSide: string` 驱动副标题。

### 1.5 降级路径

- 代码路径：`startHoldingWatch` 外层 try/catch（`BusinessError` 记 `holding_hand: on failed code=… msg=…`），
  `motion` 为 undefined / 抛 801 时不注册、不抛错，`fabLeft` 保持上次值（默认 `right`）。
- **未实测**：本机 API 20+、`motion` 存在，没有 API<20 或缺失 motion 的设备可测（见 §4）。

---

## §2 市场三段悬浮圆钮：与首页 FAB 同一坑位

形态：3 颗 **48vp 圆钮**竖排、间距 10vp、毛玻璃底、选中态琥珀（未选中灰）＋ 22vp SymbolGlyph
（`sys.symbol.movie` / `camera_filters` / `square_dashed`），`accessibilityText` = 胶片 / 相纸 / 边框。
位置：`fabLayer()` = 满高 `Row` + `padding({ bottom: TAB_BAR_RESERVE + FAB_LIFT })`
（`TAB_BAR_RESERVE=88`、`FAB_LIFT=56`，与首页 FAB 同一组常量），`margin` = `fabMargin()`；
左撇子整体镜像到左下。「配置」仍是标题栏圆形按钮（v0.30.6 行为未回退）；列表首项不再留顶部 spacer，
底部沿用 `GlassBottomTail`。

真机 `uitest dumpLayout` 实测（px）：

| 控件 | 状态 | bounds | 侧边界 | 底边 | 单颗/直径 |
| --- | --- | --- | --- | --- | --- |
| 首页导入 FAB（Stack） | 右 | (1017,2169)–(1206,2358) | 右 **1206** | **2358** | 189px = 56vp |
| 市场圆钮组（Column） | 右 | (1044,1805)–(1206,2359) | 右 **1206** | **2359** | 162px = 48vp |
| 首页导入 FAB（Stack） | 左 | (54,2169)–(243,2358) | 左 **54** | **2358** | 189px = 56vp |
| 市场圆钮组（Column） | 左 | (54,1805)–(216,2359) | 左 **54** | **2359** | 162px = 48vp |

对照结论：
- 右边界 **1206 = 1206（差 0）**、左边界 **54 = 54（差 0）**、底边 **2358 vs 2359 = 1px ≈ 0.3vp** → 满足 ±2vp。
- 侧边距 54px = 16vp = `SPACE.pageH`，与首页 FAB 同一个 margin 值。
- 市场圆钮组自身高度 = 48×3 + 10×2 = 164vp = 553px（1805→2359），顶边比 FAB 高，是「3 颗竖排」的必然结果。
- 原始 dump：`shots-v0307/layout_right_home.json`、`layout_right_market.json`、`layout_left_home.json`、`layout_left_market.json`。

截图：右手 `right_home.jpeg` / `right_market.jpeg`，左手 `left_home.jpeg` / `left_market.jpeg`。

---

## §3 门禁

| 脚本 | 结果 |
| --- | --- |
| `cd engine-ohos && bash tests/arkts/run.sh` | 全绿：colorSpace / cropMath / delta / errorText / frameParams / iccInject / rawGuard 各通过，`printui: 21 passed, 0 failed`，`paramsContract: 8 passed` |
| `python engine-ohos/scripts/check-invisibles.py .` | 没有不可见字符 |
| `python engine-ohos/scripts/check-fr-table.py` | 检查 86 个引用，问题 0 个 |
| `python engine-ohos/scripts/check-market-data.py` | films 27/27、papers 7/7、frames 10/10，`RESULT: PASS` |
| `python engine-ohos/scripts/check-rawrefs.py . engine-ohos/dist/LATENT-v0.30.7-arm64-sign.hap` | `$rawfile` 4（含模板）→ 匹配 0 个缺失 |

（门禁在最后一次代码改动后重跑过；`build-hap.sh --app` 自身含 verify-app/sign 校验，通过。）

---

## §4 未验证

1. **真实握持事件**：真机无法手臂持握，`holdingHandChanged` 的 `LEFT_HAND_HELD/RIGHT_HAND_HELD` 分支只验证了映射代码与日志，
   没有被真实 IMU 触发过；`event=ignore status=0` 是真机确证「订阅在收事件」。
2. **降级路径**：`motion` 缺失 / API<20 的静默降级未在无此能力的设备上跑过（代码走 try/catch，无运行时副作用）。
3. **auto 档跟随真实手切换**：同上，只能靠注入验证翻转链路。
4. **市场圆钮遮挡**：3 颗 48vp 竖排（164vp 高）会盖住列表右侧勾选列约 3 行；用户需求未要求改，保持与 v0.30.6 同类表现，
   如需完全避让可后续给列表右侧加 56vp 内边距。
5. **长按手势在不同版本注入工具的兼容性**：`uitest uiInput longClick`（约 1s）不足以触发 2000ms；已验证的是
   `uinput -T -d … -i <ms> -u …`。真手指长按未测。
6. **`git status` 前置检查**：仓库根不是 git 仓库（`fatal: not a git repository`），无法按约定看工作区；
   版本号 `app/AppScope/app.json5` 读到的就是本任务写的 `3007 / "0.30.7"`，没有更高的并发改动痕迹。

---

## 摘要（15 行）

1. v0.30.7 = 3007 / "0.30.7"，HAP `LATENT-v0.30.7-arm64-sign.hap`（sha256 `df11864d…`）已装真机。
2. 自动握持新建 `services/handSide.ets`，`motion.on('holdingHandChanged')` 只认单手握持，其余状态忽略。
3. `module.json5` 声明 `ohos.permission.DETECT_GESTURE`（system_grant，无弹窗）。
4. 订阅只在可见期：`onForeground`/`onBackground` 开关，日志有 `on ok`。
5. 设置「握持方式」三档 auto/right/left，默认自动，旧值可读，auto 显示「自动 · 当前右手」。
6. 三处（首页导入 FAB、首页多选删除圆钮、市场三段圆钮）共用 `fabLeft`，注入后同时翻转（左/右各有截图）。
7. 修 3 个真机坑：`GET_BUNDLE_INFO_WITH_APPLICATION` 才有 `appInfo.debug`、List 内长按须 `priorityGesture`、文案刷新要 `@Local forcedSide`。
8. 市场三段圆钮搬到右下，与首页 FAB 同 margin / 同 `FAB_LIFT=56` / 同 `safeBottom` 逻辑，左手镜像左下。
9. 尺寸：圆钮 48vp、间距 10vp、毛玻璃 + 琥珀选中态；「配置」仍在标题栏。
10. 位置对照：右边界 1206 vs 1206、左边界 54 vs 54、底边 2358 vs 2359（0.3vp），满足 ±2vp。
11. 列表首项去掉顶部 spacer，底部沿用 `GlassBottomTail`。
12. 门禁：arkts 测试全绿、invisibles / fr-table / market-data / rawrefs 全部 PASS。
13. 未验证：真实手掌事件、API 降级路径、真手指长按（工具只能注入 3s 按住）。
14. 已知遗留：3 颗竖排会盖住列表右侧勾选列约 3 行，需求未要求改。
15. 复现脚本留在 `qa_tmp/v0307_*.py`，日志/截图在 `qa_tmp/shots-v0307/`。
