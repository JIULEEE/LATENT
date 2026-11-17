# v0.34.8 · 锁边界收口（排队期锁 / `unsupported` 持久化 / 编译告警）

> 范围：`qa_tmp/report-v0347-lock.md` §7 的三条遗留。改版本 **0.34.8 / 3408**。
> 交付包 `engine-ohos/dist/LATENT-v0.34.8-arm64-sign.hap` 27,260,253 B（sha256 `5e4272d5`），`verify-release.sh` **RESULT: PASS**。
> 设备：模拟器 `127.0.0.1:5555`（x86_64，无 Vulkan）。真机未验（本机 `hdc list targets` 只有模拟器）。

---

## 1 三条遗留的现状（改前）

### 1.1 §7.2 排队期不锁（P0-1）

`report-v0347-lock.md` §7.2 原文：「`set_params` 之后、`runRebuild` 把状态置 `open` 之前约 0.2–0.4 s 不锁」。
空窗的机制在 v0.34.7 的判据里就能读出来——显影判据是 `renderState === 'open' || 'render'`，
而 `renderState` 的 `'open'` 是 `EditorVM#runRebuild()` 里才写的：

| 时刻 | 发生什么 | 判据 | 锁 |
| --- | --- | --- | --- |
| t+0 | 点 chip → `commitShoot()` | `renderState === 'full'` | ❌ |
| t+180 ms | `DEBOUNCE_MS` 到期 → `runShootCommit()` → `pushShootCommit()` → `renderLive()` | `'full'` | ❌ |
| t+180~400 ms | `runRebuild()`：`progressPct = 2`、`renderState = 'open'` | `'open'` | ✅ |

这一段的用户视角是「点了没反应但看起来马上要显影」，再点一下就**真的落到参数上**
（v0.34.7 §1 的实测：点 Gold 卡后 0.6 s 内点 Portra 400 卡 → 第二条 `materials: film=kodak_portra_400` + `render: coalesce epoch=4`）。

### 1.2 §5 末 `unsupported` 被一次失败覆盖（P0-2）

`report-v0347-lock.md` §5 末原文：「首次进编辑器是 `unsupported`，改材料后落 `failed`」。
根因是 `unsupported` 被塞进了**渲染状态机**（`RenderState` 的一个值），而设备能力是另一个维度：
`runRebuild()` 的 `catch` 一律走 `markFailed()` → `endRender('failed')`，UI 的 `renderState === 'unsupported'` 判据立刻失效，
文案从「当前设备不支持引擎渲染（缺少 Vulkan）」变成 `explainError()` 的「设备 GPU 精度不达标」——
**一次渲染失败覆盖了设备能力事实**；顺带 `failStreak++`，改三次材料还会多一条「连续 3 次渲染失败，已进入安全模式」。

### 1.3 §6 末重复 `@Builder`（P1）

`pages/S2Editor.ets:1860:3 Duplicate '@Builder' decorators for method are not allowed`：
`infoRow()` 上方原本夹着一条 F1 `.metarow` 注释留下来的孤立 `@Builder`，方法上于是有两个。

---

## 2 改动（文件 : 行号，行号为 v0.34.8 定稿）

### 2.1 判据收到一处（model + VM）

| 文件 : 行 | 内容 |
| --- | --- |
| `model/renderLifecycle.ets:52` | `export const PENDING_REBUILD_FUSE_MS: number = 4000;`（doc：与 8 s 看门狗互相独立） |
| `model/renderLifecycle.ets:86` | `export function isDeveloping(pendingRebuild: boolean, state: string): boolean { return pendingRebuild \|\| state === 'open' \|\| state === 'render'; }` |
| `viewmodels/EditorVM.ets:321` | `@Trace pendingRebuild: boolean = false;` + `pendingSince` + `pendingTimer` |
| `viewmodels/EditorVM.ets:333` | `@Trace engineUnsupported: boolean = false;` |
| `viewmodels/EditorVM.ets:339` | `get developingNow(): boolean { return isDeveloping(this.pendingRebuild, this.renderState); }` |
| `viewmodels/EditorVM.ets:345` | `get unsupportedNow(): boolean { return this.engineUnsupported && !this.mock; }` |
| `viewmodels/EditorVM.ets:353` | `markPendingRebuild()`：置位 + `progressPct = 0` + 重置 4 s 保险丝（过期写 `pending fuse: clear after N ms state=…`） |
| `viewmodels/EditorVM.ets:370` | `private clearPendingRebuild()` |

### 2.2 置位 / 收回点

| 文件 : 行 | 入口 / 出口 |
| --- | --- |
| `EditorVM.ets:1804` | `commitShoot()` 首行置位（参数滑杆/Toggle） |
| `EditorVM.ets:1846` | `commitFrame()` 首行置位（边框） |
| `EditorVM.ets:1554` | `applySnapshot()` 的 `needsShoot` 分支（rebuild 前，胶片/相纸/撤销/重做） |
| `EditorVM.ets:2618` | `pushPrintCommit()` 的 `!sessionOpen` 分支（要开新会话才置位；纯 PRINT 重印 348 ms 不上锁） |
| `EditorVM.ets:414` / `:427` | `beginRender()` / `endRender()` 收回 |
| `EditorVM.ets:441` | `markUnsupported()` 收回 + **首次翻转**写 `engine unsupported: <engineDetail>` |
| `EditorVM.ets:1021` | `closeSession()` 收回（VM 是单例，离场必收） |
| `EditorVM.ets:1875` / `:1894` / `:1923` | 空提交早退收回：`runShootCommit`/`runFrameCommit` 的 `sameSnapshot`、`pushShootCommit` 的 `delta === '{}'`（`pushPrintCommit` 的 `samePrint` 同处） |
| `EditorVM.ets:383` | `markFailed()` 首句短路：`if (this.engineUnsupported) { this.clearPendingRebuild(); this.endRender('unsupported'); …return; }`（不推 `failStreak`/`degraded`） |
| `EditorVM.ets:1224` | `boot()` 里 `initEngine` 成功 → 清 `engineUnsupported` + `engine OK on explicit retry -> unsupported cleared` |

### 2.3 页面侧

| 文件 : 行 | 内容 |
| --- | --- |
| `pages/S2Editor.ets:357` / `:385` / `:481` | 画布三处（原图遮挡 / 分屏层 / 显影指示）改 `!this.vm.developingNow` / `this.vm.developingNow` |
| `pages/S2Editor.ets:1626` | `private renderingLocked(): boolean { return this.vm.developingNow; }` |
| `pages/S2Editor.ets:1635` | `private interactive()` = `!renderingLocked()`（`roundEnabled()` `:1600` 首句仍走它） |
| `pages/S2Editor.ets:1815` | `photoStage()`：`if (this.vm.unsupportedNow) { this.unsupportedNotice() }` |
| `pages/S2Editor.ets:4242` | `statusNote()` 首支：`if (this.vm.unsupportedNow) return '当前设备不支持引擎渲染（缺少 Vulkan）…'` |
| `pages/S2Editor.ets:1888` | **P1**：删掉 `infoRow()` 上多余的第二个 `@Builder`（原 `:1860:3`；F1 `.metarow` 注释折进该方法的 doc） |
| 删除 | 模块函数 `function isDevelopingState(state)`（判据不再散落在页面；doc 说明保留为注释块） |

### 2.4 其他

- `engine-ohos/tests/arkts/renderLifecycle.test.mjs`：新增「10. 排队期也算显影中」4 条断言 → `run.sh` **PASS 55/55**。
- `app/AppScope/app.json5`：`versionCode 3408` / `versionName "0.34.8"`。
- 文档：`05-开发文档/96-…md` 新增 §2.2「排队期锁」与 §2.3「`unsupported` 持久化」+ §4.2 改动表 + §5 证据 8–11；
  `05-开发文档/45-FR实现对照表.md` FR-102 行补 ⑥⑦ 与 v0.34.8 证据、`:269` 说明补一段；`00-项目总览与路线图.md` 版本行 + v0.34.8 条目。

---

## 3 模拟器证据

### 3.1 P0-1 · 参数 chip，0.05 s

```
$ hdc shell "uitest uiInput click 1151 2229; sleep 0.05; uitest uiInput click 1100 2477"   # 颗粒 Toggle → 光晕量 chip
153726  set_params: {"halation_active":false} keys=shoot mock=1
155975  render: end full -> full
155978  history: push shoot/前期 depth=2
```

- 第二击（光晕量 chip）**零业务行**；`dumpLayout` 里参数行仍是 `光晕`（[56,2177][148,2230]）——chip 切换被吞。
- **关键时序**：`set_params` 时间戳比第一击晚 **180 ms**（防抖），0.05 s 那一击发生时 `renderState` 还是 `'full'`，
  状态判据不可能拦住它 ⇒ 拦住它的只能是 `pendingRebuild`。

### 3.2 P0-1 · 0.25 s（v0.34.7 遗留的整个空窗）

```
$ hdc shell "uitest uiInput click 600 2258; sleep 0.25; uitest uiInput click 147 2477"    # slider → 颗粒 chip
186366  set_params: {"halation_scatter_amount":0.4500} keys=shoot mock=1
188576  render: end full -> full
188579  history: push shoot/前期 depth=3
```

参数行仍是 `光晕扩散 0.45`（`qa_tmp/afterB348.json`），无 chip 切换。

### 3.3 P0-2 · mock 关冷启动（`rm preferences/latent_debug` 去掉 `mock_render`）

```
99537   render: engine unsupported: Vulkan math probe: fma is not fused on a GPU device (fast or contracted math?)
99541   spk_engine_create: FAILED stage=create error=Vulkan math probe: …
```

`qa_tmp/s348-unsup1.jpeg` / `unsup1_348.json`：`LoadingProgress = 0`；
`当前设备不支持引擎渲染` [349,962][927,1024] + `缺少 Vulkan · Vulkan math probe: …` + `重试` / `查看诊断`。

### 3.4 P0-2 · 改材料后仍是 `unsupported`

点胶片卡 Gold 200 `(1043,2400)`：

```
127390  render: end unsupported -> unsupported
127392  render: failed while engine unsupported -> keep unsupported
127395  render: FAILED 引擎不可用 Vulkan math probe: …
        at openNegative latent (entry/src/main/ets/viewmodels/EditorVM.ets:2801:15)
        at runRebuild latent (entry/src/main/ets/viewmodels/EditorVM.ets:2696:18)
```

`qa_tmp/s348-unsup2.jpeg` / `unsup2_348.json`：
- 说明卡仍是 `当前设备不支持引擎渲染` + `缺少 Vulkan · …`；
- 状态行 `当前设备不支持引擎渲染（缺少 Vulkan）· 设置 › 调试 › 模拟渲染`；
- `LoadingProgress = 0`；含「显影中」的节点 **0** 个；全树唯一含 “GPU” 的文本是引擎 `engineDetail` 原文，
  **没有** `设备 GPU 精度不达标`（`explainError()` 的 `failed` 文案未出现）；
- `engineUnsupported` 短路生效：`failStreak` 未累加、无「安全模式」提示。

### 3.5 排队期视觉

`qa_tmp/s348-pending.jpeg`：一颗 `LoadingProgress` + `显影中 2%` + 120×2 进度条 + 顶部一行
`显影中，完成后可继续调整`；遮罩内卡片不显示选中态变化。

---

## 4 回归（v0.34.7 核心四条 + 看门狗）

| # | 断言 | 结果 |
| --- | --- | --- |
| R1 | 显影期四连点零业务行 | Portra 400 卡 → 0.3 s Portra 160 卡 → 0.3 s 撤销 → 0.3 s 照片中心：只多 `241570 materials: film=kodak_portra_400` / `history: push shoot/胶片 depth=5` / `244522 render: end full -> full`，三击零新增 |
| R2 | 显影后正常 | 同帧点 Portra 160 → `254872 materials: film=kodak_portra_160` + `depth=6`；点 chip → 参数行切换（`qa_tmp/unlock348.json`：`光晕扩散` + `1.00`） |
| R3 | 看门狗未被排队期误触发 | 全日志 `grep -nE 'fuse|超时|watchdog|degraded|安全模式'` **零命中**（4 s 保险丝一次都没烧到；`armWatchdog()` tick 首句 `if (renderState !== 'render') return` 从机制上排除） |
| R4 | 加载层仍唯一 | `grep -c "LoadingProgress" pages/S2Editor.ets` = **1**；显影期（52%）dump 里 `LoadingProgress` 节点 = **1**、文案只有 `显影中 52%` + 遮罩一行 `显影中，完成后可继续调整`（`qa_tmp/during348.json`） |
| R5 | 单元测试 | `bash engine-ohos/tests/arkts/run.sh` → **PASS 55/55**（v0.34.3 的 51 条 + 新 4 条） |
| R6 | 点已选中的胶片卡不加锁 | `switchFilm` 首句 `if (id === this.selectedFilmId && !force) return;`（`EditorVM.ets:1408`）→ 不上锁、不置位，下一击合法生效（实测：重复点 Gold 200 后 0.3 s 点 Portra 160 正常生效） |

---

## 5 门禁

| 检查 | 命令 | 结果 |
| --- | --- | --- |
| x86_64 出包 + 装模拟器 | `build-hap.sh --app --abi x86_64 --rebuild-engine` | `qa_tmp/build0348-x86b.log`（改动期间）+ `build0348-x86c.log`（定稿源码）均 EXIT=0；sign hap 27,405,269 B sha `e8f9bbe5`；HAP 内 `.spv` 44/44；已安装并重跑 3.1 的 0.05 s 两击（`materials: film=kodak_gold_200` 单独一条） |
| P1 告警 | `grep -c "Duplicate '@Builder'"` | x86 日志 **0**、arm64 日志 **0**（v0.34.7 三个日志各 1） |
| arm64 出包 | `build-hap.sh --app --abi arm64` | `qa_tmp/build0348-arm2.log`；`LATENT-v0.34.8-arm64-sign.hap` 27,260,253 B sha `5e4272d5` |
| 发布校验 | `verify-release.sh engine-ohos/dist/LATENT-v0.34.8-arm64-sign.hap` | **RESULT: PASS**（exit 0，`qa_tmp/verify0348.log`） |
| 不可见字符 | `python engine-ohos/scripts/check-invisibles.py .` | exit **0**（`qa_tmp/invis0348.log`：没有不可见字符） |
| FR 表 | `python engine-ohos/scripts/check-fr-table.py` | 检查 103 个引用，问题 **0** 个（`qa_tmp/frtable0348.log`） |

---

## 6 未验证

1. **真机**：`hdc list targets` 只有模拟器（`127.0.0.1:5555`）。排队期锁在真机上的时间窗（`set_params` 本身比 mock 慢）与手势边界只能上设备看。
2. **`engineUnsupported` 的「清除」路径**：需要一次 `initEngine` **成功**才能覆盖。模拟器没有 Vulkan，永远成功不了；
   打开「模拟渲染」后点 `重试` 走的是 `bootMock()`（不碰该标志），此时界面靠 `unsupportedNow` 的 `!mock` 项转假——
   这条分支已实测（`LIVE 900` 出现、可渲染），但「真引擎重试成功 → 清理标志」这行日志在模拟器上无法点亮。
3. **4 s 保险丝的到期分支**：正常链路里 `beginRender()` 总在 180–400 ms 内收回，保险丝不会烧到；
   「漏清 → 保险丝收回」这条只在人为注入早退时才会走，本轮没有构造（会写 `pending fuse: clear after …`）。
4. **PRINT 重印期间不锁**是刻意保留的设计（348 ms、允许边调边看）。若产品要改成「重印也锁」，只需在
   `pushPrintCommit()` 非 `sessionOpen` 分支之外也置位——但会牺牲滑杆的连续性，需产品确认。
5. 首启流程：本轮删 `preferences/latent_debug` 同时重置了隐私同意页与「使用指南」，两页都是既有实现，未做新验。

---

## 摘要

1. 三条遗留全部收口：排队期锁（P0-1）、`unsupported` 持久化（P0-2）、重复 `@Builder`（P1）。
2. 锁的判据收到一处：`model/renderLifecycle.ets#isDeveloping(pending, state)` → `EditorVM#developingNow` → 页面 `renderingLocked()` 与画布三处视觉。
3. 新增 `@Trace pendingRebuild`：4 个入口同步置位（`commitShoot`/`commitFrame`/`applySnapshot(needsShoot)`/`pushPrintCommit(!sessionOpen)`）。
4. 收回点 6 类：`beginRender`、`endRender`、`markUnsupported`、`closeSession`、三处空提交早退、4 s 保险丝 `PENDING_REBUILD_FUSE_MS`。
5. 看门狗不受影响：tick 首句只认 `renderState === 'render'`；全日志 `fuse|超时|watchdog` 零命中。
6. 模拟器 0.05 s / 0.25 s 两击均零业务行；`set_params` 晚 180 ms 出现，证明拦它的是排队期锁而非状态判据。
7. 新增 `@Trace engineUnsupported`：只有 `boot()` 里 `initEngine` 成功才清；`markFailed()` 短路保持 `unsupported` 且不推安全模式。
8. 模拟器 mock 关：进编辑器 `LoadingProgress=0` + unsupported 文案；改材料后**仍是**同一条文案，零处「显影中」、无「GPU 精度不达标」。
9. v0.34.7 四连点与解锁回归全过；`LoadingProgress` 仍 = 1；单测 `PASS 55/55`。
10. 门禁：arm64 27,260,253 B sha `5e4272d5`，`verify-release.sh` PASS、`check-invisibles.py` 0、`check-fr-table.py` 0 问题、`Duplicate '@Builder'` 0。
11. 文档：`96-…md` §2.2/§2.3（+§4.2 改动表、§5 证据 8–11）、FR-102 行与说明、`00-…md` → v0.34.8。
12. 未验：真机时间窗、`initEngine` 成功清标志的真机路径、4 s 保险丝到期分支、PRINT 重印是否也该锁（产品决定）。
