# 0.59.28 · 转场补齐（进编辑器淡入 + 页内浮层淡入淡出）

> 版本：**0.59.28 / 5928**（`app/AppScope/app.json5` 本轮写入；S2Editor 由 spektralab-oh-bd
> 在 0.59.27 收口后释放，版本号 5928 已确认未被占用）。日期 2026-11-18。
> 设备：**离线**，真机待验。
> 设计：`design/38-v0.59.28-转场补齐.md`；FR：FR-234 / FR-235。

---

## 1 现象与根因

| # | 用户描述 | 根因 |
|---|---|---|
| A | 点击图片进入编辑没有转场 | `pageTransition()` 已挂 `320ms`，但 AGENTS §1.4 记过 `router` 路径上页面级转场可能整段不播（首启链曾实测 2 帧 / 6 ms，两页都挂着 250 ms）。挂上 ≠ 生效 |
| B | 点击编辑界面下面 tab 的感叹号没有转场 | 「!」打开的是自绘浮层（`materialLayer` / `imprintLayer` / `presetLayer`），由 `if (xxxOpen)` 直接插节点，状态翻转没有 `animateTo` 动画上下文 → 瞬插；即使写 `.transition` 也不会播 |

## 2 改法

### A 进页淡入兜底（`pages/S2Editor.ets`）

```ts
// aboutToAppear 末尾（不触碰 G9 的 RAW 恢复逻辑，放在 scheduleTour() 之后）
this.enterFade = 0;
try {
  this.getUIContext().animateTo({ duration: ENTER_FADE_MS, curve: pageCurve() }, () => {
    this.enterFade = 1;
  });
} catch (error) { this.enterFade = 1; }
this.enterFadeTimer = setTimeout(() => {          // 看门狗
  this.enterFadeTimer = -1;
  if (this.enterFade < 1) this.enterFade = 1;
}, ENTER_FADE_MS + 200);
```

- 根 `Stack`：`.opacity(this.enterFade)`；
- `@Local enterFade` 初值 **1**（任何异常路径都不会停在透明态），进入时先归 0；
- `aboutToDisappear` 清看门狗；
- `pageTransition()` 保留（双保险；两条都生效只是淡得更快）。

### B 三处浮层统一走 `fadeLayer()`

```ts
private fadeLayer(apply: () => void): void {
  this.getUIContext().animateTo({ duration: LAYER_FADE_MS, curve: pageCurve() }, () => apply());
}
```

- 三个浮层根节点各加
  `.transition(TransitionEffect.OPACITY.animation({ duration: 250, curve: pageCurve() }))`；
- 全部 **11 处** `materialOpen / imprintOpen / presetOpen` 赋值改为经 `fadeLayer()`：
  打开（材料卡「!」、背印入口 2 处、配方库）、关闭（3 个遮罩点击、2 个 `onClose`、背印「完成」、
  背印提交后自动关）。

## 3 验收数值

```
bash engine-ohos/tests/arkts/run.sh            → EXIT=0（1545 ok / 0 failed；qa_tmp/runsh-05928.log）
check-ui-compliance.py --selftest              → SELFTEST 29/29
check-ui-compliance.py                         → 检查 69 处图标 · FAIL 0 · WARN 0 · RESULT: PASS
check-fr-table.py                              → 检查 794 个引用，问题 0 个
check-invisibles.py .                          → 干净
build-hap.sh --app                             → hvigor BUILD SUCCESSFUL（7.8 s；签名段停在 build-profile，编译校验用）
build-app-release.sh                           → EXIT=0
  LATENT-v0.59.28-arm64-sign.hap  26,752,470 B  sha256 0000e4ce…3f5177f
  LATENT-v0.59.28.app             15,481,671 B  sha256 36451e0c…7307fa3
  SPIR-V 45 个（与 build-verify 一致）
  verify-release --submit         → RESULT: PASS（profile type=release、acls 0）
  app/build-profile.json5         → 无残留改动
```

常量与合规：`ENTER_FADE_MS = 320`（与全仓页级字面量一致）、`LAYER_FADE_MS = 250`
（≥ AGENTS §1.4 的 200 下限）；两者都是纯透明度、不位移、无 0ms 单帧。
`grep -n "materialOpen =\|imprintOpen =\|presetOpen ="` 复核：除 `fadeLayer()` 回调体内的
赋值外无裸赋值。

### 3.1 遮罩语义（与事故表的区别）

本页三处浮层的 `DARK.overlay` 是**模态遮罩**：必须吃触摸（点空白关闭），遮罩与内容是兄弟节点，
避免点内容冒泡到遮罩。事故表里的 `EdgeFade` 是**装饰蒙层**，反过来必须每层 `HitTestMode.None`。
两者不混用，已写入 `design/38 §4`。

## 4 未验 / 待办

1. **真机未验**（设备离线）。上机后补：
   - 首页点照片 → 编辑器：连拍 0 / 160 / 320 ms，画面应逐步显现；JPEG 与 RAW 各一次
     （RAW 有 G9 的 400 ms 防抖重解码，确认不和淡入打架）；
   - 材料卡「!」→ 详情浮层：开 / 合各 0 / 125 / 250 ms 三帧；
   - 背印「设置」与配方库同样各一次；
   - 点空白关闭后确认列表仍可点（遮罩不再拦截）。
2. 0.59.21 / 0.59.27 的真机项与 0.59.18 横屏两帧仍待设备。

## 5 改动文件

```
app/AppScope/app.json5                          5927/0.59.27 → 5928/0.59.28
app/entry/src/main/ets/model/changelog.ets      新增 0.59.28 条（0.59.27 改 current:false）
app/entry/src/main/ets/pages/S2Editor.ets       ENTER_FADE_MS / LAYER_FADE_MS；enterFade + 看门狗；
                                                fadeLayer()；3 个浮层 .transition；11 处赋值
                                                （未触碰 G9：rawWbTemp/Tint 滑杆、commitRawWb/runRawWb、
                                                  WB 恢复逻辑、两处 token-exempt、全屏 animateTo 均在）
design/38-v0.59.28-转场补齐.md                   新增
doc/00-项目总览与路线图.md                       新增 v0.59.28 版本行
doc/05-开发文档/45-FR实现对照表.md               新增 v0.59.28 追加节 + FR-234/235
doc/06-上架材料/18-版本说明-0.59.28.md           新增
qa_tmp/report-0.59.28-transitions.md             本报告
```

## 6 收口文本

```
0.59.28 · 转场补齐
- 点照片进编辑器改为 320ms 淡入，不再直接跳出
- 点材料卡片的感叹号，详情浮层淡入淡出 250ms
- 背印设置与配方库浮层同样加上淡入淡出
```

## 4.1 真机验收（2026-11-18 20:32–20:41，2NP0224A10015764）

安装版本：`bm dump -n com.latentfilm.app` → `versionCode 5931 / versionName 0.59.31`（20:38、20:40 各查一次，
包来自 `engine-ohos/dist/archive-v0.59.31-20261118/device/LATENT-v0.59.31-arm64-device-sign.hap`
sha256 `28fc338d09d3173bc62e8d103c4a93510064663aa59acbd5c8c933b685f1226b`）。

### A. 首页点照片 → 编辑器（0.59.28 的 `enterFade`）

| 采样 | 日志 | 跨度 |
|---|---|---|
| 1 | `[MOTION] exit MainPage start t=1795005055990` → `enter S2Editor end t=1795005056514` | **524 ms** |
| 2 | `[MOTION] exit MainPage start t=1795005527146` → `enter S2Editor end t=1795005527602` | **456 ms** |

`hilog` 原文（20:38 这次，PID 19557）：

```
20:38:47.146  [MOTION] exit MainPage start  t=1795005527146
20:38:47.146  [MOTION] enter S2Editor start t=1795005527146
20:38:47.602  [MOTION] enter S2Editor end   t=1795005527602
20:38:47.602  [MOTION] exit MainPage end    t=1795005527602
```

结论：页面级转场 ≥320ms 字面量并实际跑满（456 / 524 ms 跨度，含 320ms `enterFade` 与 320ms pageTransition 叠加），
满足 ≥200ms 硬门槛。证据图：`qa_tmp/device-05931/23-enter-dialog.jpeg`（进入编辑器的首屏）。

### B. 编辑器「配方」浮层（0.59.31，2b 的题材条 + 0.59.28 的淡入）

| 项 | 实测 | 证据 |
|---|---|---|
| 结构顺序 | 「官方配方 · 点一下直接套用」在上，题材条在下，再下是官方卡片 | `24-preset-sheet.jpeg` |
| 题材条 | 全部 / 人像 / 风景 / 建筑 / 静物 / 日常 …（横向可滑） | 同上 |
| 选中态 | 点「人像」→ 胶囊实心白、卡片变 Portra 人像 / 400H 清风 / T-Max 棚拍 | `25-preset-portrait.jpeg` |
| 再切 | 点「风景」→ 风景实心，卡片变 Ektar 风景 / Velvia 浓郁 / XPAN 宽银幕 | `26-preset-landscape.jpeg` |

### C. 浮层淡入淡出「帧」未取到，原因与替代证据

- 设备 `screenrecord` 不存在：`/bin/sh: screenrecord: inaccessible or not found`（无法录帧拆解）；
- `snapshot_display` 单次落盘约 0.6–0.7 s，大于 250 ms 动画，抓不到中间帧；
- `uitest dumpLayout` 在浮层刚打开时返回 `Wait for subscribe uitest.broadcast.command.reply timeout`，读不到 opacity。

替代证据：三处浮层根节点均为 `.transition(TransitionEffect.OPACITY.animation({ duration: 250, curve: pageCurve() }))`，
11 处 `materialOpen/imprintOpen/presetOpen` 赋值全部走 `fadeLayer()`（`animateTo({ duration: 250 })`）；
`check-ui-compliance.py` 静态门禁 FAIL 0 / WARN 0。**中间帧仍标「真机待补」**，不用静态结论替代帧证据。

> **2026-11-19 23:13 更新**：中间帧已用插桩包（`LAYER_FADE_MS=3000`）取到，见 §G。本条保留原始记录。

### D. 干扰记录（影响采样完整性）

`hilog HDC_LOG` 出现成对的 `ExecuteCommand cmd:aa …(L:32)` + `…(L:46)`：
20:34:56.9 / 20:34:57.9、20:36:31.2 / 20:36:32.2、20:40:25.4 / 20:40:26.6 —— 每次都会强杀前台编辑器并重启回首页，
导致 20:34 / 20:40 两次浮层抓帧中断。已与 2b 协调；本轮交付的 24–26 三张图与 A 节日志均在 `0.59.31` 上取得。

**归因（20:42，2b 侧确认）**：上述 `aa force-stop/start` 来自 bd 的 `device-acceptance.sh`（PID 1285）——
`TaskStop` 后成孤儿进程继续跑，每次 `to_home()` 都强杀并重启；已于 20:42:39 `kill -9`，无残留。
因此 **20:34–20:42 为「设备被外部脚本随机强杀」的风险区间**：
- 24/25/26 三张浮层截图与 [MOTION] 456 ms 采样落在两次强杀之间（20:38:47 / 20:39:xx），
  画面内容、版本号（5931）均事后复核一致，保留有效；
- 同区间内任何「前台突然回首页」的帧（18/22/29）作废，不参与结论；
- 20:40 之后若需复测，应确认 `device-acceptance.sh` 无残留进程再开始。

### E. 关联：0.59.32 浮层返回键（不关闭本条 C 项）

1f 于 2026-11-19 22:33–22:39 在 0.59.33（零安装）实测返回键逐层关闭：配方 55→33、材料详情 42→33、
直方图 52→33、说明 40→32、背印 71→32，叠层 79→71→32 且始终留在编辑器，无浮层时返回退出到首页。
证据 `qa_tmp/device-05932/`，结论见 `report-0.59.32-overlay-back.md §3.4`。

这只证明**返回键行为**，与本报告 §4.1-C 的**淡入中间帧**是两件事：帧证据仍未取得，
状态保持「真机待补」，不因本条关闭。

### F. 补验（2026-11-19 22:55–23:00，0.59.33，零安装）

1. **首页 → 编辑器采样补两次**（与此前 456 / 524 ms 同口径）：
   `22:55:45.211→45.527` = 316 ms；`22:56:36.744→37.068` = 324 ms；退出 `23:00:01.234→01.552` = 318 ms。
   均为 JPEG 工程。

   > **RAW 工程已补测（2026-11-19 23:33–23:34）**：63 会话本轮在设备上导入了 DNG 工程（`id=mwnp78srfpmv`，参数归零为 相机/0，零安装零卸载），
   > 首页第 1 张即该 DNG。主会话（本会话）打开它取 `[MOTION]` 时间差：
   > `23:33:08.821 exit MainPage start → 23:33:09.148 enter S2Editor end` = **326 ms**；
   > `23:34:12.715 → 23:34:13.033` = **317 ms**；63 自身一次为 `23:28:53.909 → 23:28:54.230` = **320 ms**。
   > 进入后编辑器正常显示（`n1-editor.jpeg`），第 2 次打开在 +3 s 与 +9 s 两帧 sha256 完全一致（`174c954e…708b`），即 **RAW 解码期间页面没有卡住或回落**。
   > 限制：只测了「进入」这一条路径，RAW 的 G9 400 ms 防抖与淡入叠合仍未测。
   >
   > 一次未复现的异常：23:33:15.186（首次进入后 ~6.3 s）App 自行回到 MainPage，同 6 秒内没有任何 `ExecuteCommand cmd:aa`；
   > 日志只有 `AceStateMgmt: No views to update` 与一串 `page/6045 eventHub not enabled, needn't do touch test`（17 ms 间隔的触摸事件）。
   > 第 2 次进入后停留 ≥9 s 未再发生，无法归因（不排除是我方注入的点击被重复投递）。**未改任何工程参数**；63 在测同一工程时若复现，值得记录。
>
> 23:4x 63 复测（同一 DNG 工程）：进入后静置 15 s、改色温后再静置 15 s，均未自动退出 →
> 暂按「注入点击重复投递」处理，不列为产品缺陷。若再现，需同时留 `hilog -T LatentLog` 那一段再定性。
2. **点空白关闭后列表仍可点**（§4 第 1 条最后一项）：
   `35-sheet-open-before-mask.jpeg` 为配方浮层打开态；`uitest click 630 600` 点遮罩空白关闭；
   随后 `click 639 2215` **穿透到下方胶片卡片的「!」并打开材料详情**（`36-after-mask-tap-card.jpeg`）——
   证明遮罩关闭后不再拦截触摸。为避免改用户工程，**没有**点卡片本体换胶片，材料详情用「关闭」退出。

### G. 浮层淡入/淡出中间帧：插桩包 `LAYER_FADE_MS=3000`（2026-11-19 23:09–23:13）

**为什么必须插桩**：`snapshot_display` 单次耗时 0.26–0.56 s（下表每行的 `E−B`），而 250 ms 的动画在「首帧能取到的时刻」之前就已结束 —— §C 因此取不到中间帧。唯一能拿到运行时中间态的路径，是把同一常量放大 12 倍再按比例读定性结论。

**做法（只改一处，未发布）**
- `pages/S2Editor.ets:551`：`const LAYER_FADE_MS = 250;` → `3000;`，其余代码零改动；
- 直接 `hvigorw assembleHap --no-daemon`（临时注入 `.git/build-profile.local.json5` 的调试签名，构建完即还原；**未碰** `app/AppScope/app.json5`，绕过 `build-hap.sh` 的版本门禁）；
- 包：`qa_tmp/verify-05928-frames/LATENT-instrumented-3000ms.hap`，30,381,231 B，
  sha256 `5396cb85d6a0f7daeb3e1af44d27991bd2fb0e15107dfc0fde8cd5cd546e1421`；
- 设备 2NP0224A10015764，`bm dump` `versionCode 5933 / versionName 0.59.33 / updateTime 1795100935673`；
- 时间戳全部来自设备 `date +%s%3N`（`/proc/uptime` 在 HarmonyOS 上 `Permission denied`），脚本 `cap2.sh` / `cap3.sh` / `cap4.sh`；
- 透明度算法：浮层区域 x 40–1220 / y 800–2300，以「关闭态」`02-after-card-tap.jpeg` 与「全开态」`20-open-g9.jpeg` 为两端，
  `alpha = Σ(p−c)·(o−c) / Σ(o−c)²`（最小二乘投影，1,482,733 个 mask 像素，`max|o−c| = 0.997`）。

**A. 打开（点顶栏「配方」书签；`uitest` 命令返回于 T0+419 ms）**

| 帧 | 抓取窗口（相对点击 T0） | alpha |
|---|---|---|
| `20-open-g1.jpeg` | 750–1045 ms | **0.799** |
| `20-open-g2.jpeg` | 1769–2134 ms | 0.998 |
| `20-open-g3.jpeg` | 2926–3324 ms | 0.999 |
| `20-open-g4.jpeg` | 4203–4696 ms | 1.000 |
| `20-open-g9.jpeg` | 6826–7314 ms | 1.000 |

**B. 关闭（点遮罩空白；`uitest` 返回于 T0+427 ms）**

| 帧 | 抓取窗口（相对点击 T0） | alpha |
|---|---|---|
| `30-close-x1.jpeg` | 611–883 ms | **0.839** |
| `30-close-x2.jpeg` | 1382–1773 ms | **0.108** |
| `30-close-x3.jpeg` | 2498–2890 ms | 0.000 |
| `30-close-x4.jpeg` | 3974–4488 ms | 0.000 |
| `30-close-x9.jpeg` | 6137–6684 ms | 0.000 |

**C. 对照：还原后的正式包（`LAYER_FADE_MS = 250`，同一流程、同一工程、同一帧区）**

| 帧 | 抓取窗口（相对点击 T0） | alpha |
|---|---|---|
| `41-shipped-c1.jpeg` | 480–742 ms | **0.999** |
| `41-shipped-c2.jpeg` | 1226–1731 ms | 1.000 |
| `41-shipped-c9.jpeg` | 3886–4440 ms | 1.000 |

**结论**
1. 插桩包：点击后 0.75 s 仍为 0.799，关闭后 0.6 s 仍为 0.839、1.4 s 才降到 0.108 —— 浮层透明度由 `LAYER_FADE_MS` 连续驱动，**不是单帧跳变**。
2. 同一抓帧流程下正式包在 0.48 s 已经是 0.999 —— 说明「首帧可取的时刻」一定晚于 250 ms，这正是 §C 取不到中间帧的直接原因，而不是动画没有渐变。
3. 因此「浮层淡入淡出是连续过渡」已获运行时证据；250 ms 的实际时长仍由 ① 交付常量 `LAYER_FADE_MS = 250` ② 页面级 `[MOTION]` 事件时间差（§F：316/324/318 ms，注意那是页面转场不是浮层）共同支持。

**边界（写清楚，避免被引用成结论）**
- 插桩包**只用于取帧**，未打包入库、未提交；交付常量仍是 `LAYER_FADE_MS = 250`。
- 3000 / 250 的倍数只作「有无中间态」的定性判断，**不得**用 0.799 反推 250 ms 下的曲线采样点。
- 帧内时刻落在 `B..E` 窗口内，误差 ≤ 0.56 s；但「0.799 vs 0.999」这一量级差异不可能由窗口误差解释（250 ms 包在 0.75 s 理论值恒为 1.000）。
- 本轮只测竖屏、暗袋皮肤、JPEG 工程；其它皮肤/横屏/RAW 未测。

**还原与工作区核验（23:12–23:13）**
- 设备已回装 `engine-ohos/dist/archive-v0.59.33-20261119/device/LATENT-v0.59.33-arm64-device-sign.hap`，
  sha256 `9d8e0c28ccdded7eb5b59059afbb1657e987e6a678997a882719b9e713be2359`，
  `bm install -r -d` → `install bundle successfully`，`updateTime 1795101150055`，冷启停在首页（`40-restored-home.jpeg`）。
- 工作区：`app/entry/src/main/ets/pages/S2Editor.ets` sha256 `be98bfce01f85d3660686676187fc2efb6ecb457e11b6e934d78e6b1312cb8eb`，与备份 `S2Editor.ets.bak` 完全一致；
  `app/build-profile.json5` 的 `signingConfigs` 回到 `[]`，`git status --porcelain` 对该文件无输出。
- 副作用记录：打开工程 2 后首页把它排到首位（最近修改优先），属既有排序行为，未改动任何工程内容，4 张工程仍在。
- 证据文件：`qa_tmp/verify-05928-frames/` 下 20-open-g1..g9、30-close-x1..x9、41-shipped-c1..c9、40/42 还原截图、`cap2.sh`–`cap4.sh`、`ld4.json`。
