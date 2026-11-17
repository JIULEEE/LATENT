# v0.34.3 · 渲染锁范围与看门狗兜底（FR-102）

**触发**：用户 2026-11-06 在**模拟器**上实测原话——「你用模拟器测一下，我怎么点击不了任何了只能点击tab其他的都点不了」。
现象：编辑器整页只有底部胶囊（tab）能点，顶栏返回、参数区、chip、照片全无响应。

**一句话根因**：`pages/S2Editor.ets#renderingLock()` 是一层**整页** `HitTestMode.Block`，判据是
`vm.renderState === 'render'`；模拟器没有可用 Vulkan，引擎初始化失败 / `openSession` / 渲染永不返回时
**没有任何路径把这个状态收回**，于是那层透明遮罩永久存在，只有画在它之上的胶囊还能点。

> 结论：这不是「某个点击节点忘了接事件」，而是 **状态机没有出口 + 遮罩范围过大** 两个缺陷叠加。
> v0.34.1 只补了 `pushPrintCommit` 的收尾（B1），没有兜底，所以只要有一条异常路径不经过收尾，
> 页面就还是死。

---

## §1 renderState 赋值 / 收尾全表

### 1.1 改前（全部在 `viewmodels/EditorVM.ets`，S2Editor 只读不写）

| # | 行 | 赋值 | 谁把它还原 | 风险 |
|---|---|---|---|---|
| 1 | `:297` | `markFailed()` → `'failed'` | 自己即终态 | ok |
| 2 | `:831` | `closeSession()` → `'idle'` | 拆会话 | ok |
| 3 | `:918` | `beginOpen()` → `'open'` | `runRebuild` 续写 | ok |
| 4 | `:1387` | `pushPrintCommit()` 成功 → `'full'` | 无（终态） | ok |
| 5 | `:1746` | `pushShootCommit()` 成功 → `'full'` | 无（终态） | ok |
| 6 | `:1947` | `cancelRender()` → `full`/`idle` | 无（终态） | ok |
| 7 | `:1974` | `handlePageHide()` → `full`/`idle` | 无（终态） | ok |
| 8 | `:2464` | `runRebuild` 跳过重建 → `'full'` | 无（终态） | ok |
| 9 | `:2474` | `runRebuild` → `'open'` | 本趟 try/catch 必写状态 | ok |
| 10 | `:2486` | `runRebuild` → **`'render'`** | 仅当 `renderLive` 返回且走到 `pushPrintCommit`（v0.34.1 B1 补的） | ★ **死锁源 A**：`renderLive` 早退（`dropStale`/`beginRender` 语义缺失/引擎不返回）时无人还原 |
| 11 | `:2498` | `runRebuild` 成功 → `'full'` | 无（终态） | ok |
| 12 | `:2668` | `renderLive()` 冷分支 → **`'render'`** | 同 #10；mock 冷分支连 `push*Commit` 都不经过 | ★ **死锁源 B**：`await renderSession()` 永不 resolve（模拟器 native 侧卡在 `vkCreateDevice`/驱动不兼容）时状态永久停在这里 |
| 13 | `:2673` | `renderLive()` → `'reprint'` | native `wasReprint` 分支 / `pushPrintCommit` | 同上，只是走 reprint |
| 14 | `:2691` | mock reprint → `'full'` | 无（终态） | ok |
| 15 | `:2730` | native reprint → `'full'` | 无（终态） | ok |

同时：`pages/S2Editor.ets:1543-1556` 的 `tapAllowed()` 第一句是
`if (this.renderingLocked()) return false;`——**20 处可点入口**全部经过它，所以 #10 / #12 一旦漏收尾，
不是「某一处点不动」，而是**整页点不动**；`:2190-2210` 的遮罩又是 `build()` 的**最后一个子节点**，
所以连顶栏返回都被盖住，只有更晚绘制的胶囊在它上面。

### 1.2 改后（入口唯一 + 出口唯一）

| 语义 | 唯一入口 | 唯一出口 |
|---|---|---|
| 冷渲染 / 重建 | `EditorVM#beginRender(): boolean`（`:326`）——引擎没就绪就直接落 `unsupported` 并返回 `false` | `EditorVM#endRender(reason)`（`:341`） |
| 失败 | — | `markFailed()`（`:306`）内部第一句就是 `endRender('failed')` |
| 引擎不可用 | `markUnsupported()`（`:353`） | 终态 `unsupported` |
| 取消 / 离场 / 后台 | — | `endRender('cancelled')`（`:2046` `cancelRender` / `:2073` `handlePageHide`） |
| 成功 | — | `endRender('full')`（`:1486` `pushPrintCommit`、`:1845` `pushShootCommit`、`:2563` 跳过重建、`:2599` `runRebuild`、`:2793` mock、`:2832` native reprint） |

改后全仓 `renderState = ` 只剩 5 种写法（`grep -n "renderState = " viewmodels/EditorVM.ets`）：
`:331` `beginRender`（唯一的 `'render'`）、`:344` `endRender`、`:356` `markUnsupported`、
`:927` `closeSession`（`'idle'`）、`:1024` `beginOpen`（`'open'`）、`:2582` `runRebuild`（`'open'`）、
`:2772` `renderLive` 的 `'reprint'`。

`renderState` 联合类型加了第七个值：`unsupported`（`EditorVM.ets:130` 附近），语义是
**「本机没有引擎可跑」的明确态**，不是「显影中」。

**结构性保证**：`model/renderLifecycle.ets#endStateFor(reason, hasFrame)`（`:68`）：
`full → 'full'`、`unsupported → 'unsupported'`、`cancelled → hasFrame ? 'full' : 'idle'`、`其余 → 'failed'`。
它在**任何入参组合下都不返回 `'render'`/`'reprint'`**，单测第 8 组逐组合断言（4 原因 × 2 有无帧）。
所以「失败必解锁」不再依赖每个 `catch` 各自记得写一句。

---

## §2 四处兜底的改前 / 改后

### 兜底 ① 锁的范围：整页 → 只有照片区

改前（`pages/S2Editor.ets`，build 尾部，约 `:2205`）：

```ts
      if (this.materialOpen) { this.materialLayer() }

      // 显影/加载期整页上锁（§1）：必须是**最后一个**子节点……
      if (this.renderingLocked()) { this.renderingLock() }
    }
```

改后（`pages/S2Editor.ets:1744-1751`，在 `photoStage()` 的**照片 Stack** 里、`CanvasStage` 与两个圆钮之后）：

```ts
          // FR-102 显影锁：只在**照片区**上锁（与照片同尺寸同位置），
          // 顶栏/参数区/页签/胶囊全部不受影响。
          if (this.renderingLocked()) { this.renderingLock() }

          // FR-102 明确态：本机没有可用 Vulkan（模拟器）→ 说明 + 逃生口，
          // **不是**一片死锁遮罩冒充加载。
          if (this.vm.renderState === 'unsupported') { this.unsupportedNotice() }
```

`build()` 尾部对应改成注释说明「锁不再在这里」（`S2Editor.ets:2215-2219`），不再有整页 Block。
`renderingLock()` builder（`:4014`）本体不变（仍是 `HitTestMode.Block` 吞点击、仍显示「显影中 N%」），
只是父节点换了——因此它的宽高 `100%` 现在是**照片的**宽高。

`tapAllowed()`（`:1553`）删掉 `if (this.renderingLocked()) return false;`，只保留 300 ms 同键节流：

```ts
  /** 300 ms 同键节流；返回 false 表示这次点击直接丢掉（防连击/防暴击）。
   *  显影期不再全页拒点击（FR-102）——只有照片区由 `renderingLock()` 拦。 */
  private tapAllowed(key: string): boolean {
    const now = Date.now();
    const last = this.lastTapAt.get(key);
    if (last !== undefined && now - last < TAP_GUARD_MS) return false;
    this.lastTapAt.set(key, now);
    return true;
  }
```

**保留了原始设计意图**：渲染期照片区仍不可交互（对比钮/分屏钮/长按对比/分屏拖拽都被那层 Block 吃掉），
只是不再殃及顶栏与参数区。改参数依旧会 `cancelRender + 重排`（epoch 机制），所以「参数区可点」不会产生
并发渲染。

### 兜底 ② 看门狗：8 s 无进度自动解锁

`model/renderLifecycle.ets:38`：`RENDER_WATCHDOG_MS = 8000`；`:47` `watchdogExpired(armedAt, now, windowMs)`。
`EditorVM#armWatchdog()`（`:367`）在 `beginRender()` 里上表：

```ts
    this.watchdogTimer = setInterval(() => {
      if (this.renderState !== 'render') { this.stopWatchdog(); return; }   // 已被别的路径收尾
      const now = Date.now();
      if (this.progressPct !== this.watchdogPct) {   // 有进度 → 续期（长任务不误杀）
        this.watchdogPct = this.progressPct;
        this.watchdogAt = now;
        return;
      }
      if (!watchdogExpired(this.watchdogAt, now)) return;
      const idleMs = now - this.watchdogAt;
      this.stopWatchdog();
      this.renderError = '显影超时，已解锁';
      this.notice = '显影超时，已解锁';
      this.frameState = 'failed';
      this.frameDetail = this.renderError;
      LogService.append(this.logPath, 'render', `watchdog timeout idle=${idleMs} ms`);
      this.markFailed();
    }, 1000);
```

- 闸门只看 `progressPct` 变化：引擎的「显影中 N%」creep 是 140 ms 一跳，只要 native 还在报进度就永远不超时。
- 超时后落 `failed`，照片区显示 `explainError()` 的标题/建议 + 安全模式「重试」，状态行写「显影超时，已解锁」。
- `stopWatchdog()`（`:392`）在 `endRender`/`markUnsupported`/`beginOpen`/`closeSession` 四处被调用，
  页面销毁或换项目不会留下空转 interval。

### 兜底 ③ 失败必解锁（入口与收尾配对）

- `beginRender()`（`:326`）：

```ts
  beginRender(): boolean {
    if (!canEnterRender(this.engineState === 'done', this.mock)) {
      this.markUnsupported();
      return false;
    }
    this.renderState = 'render';
    this.armWatchdog();
    return true;
  }
```

  调用点两处，都按「返回 false 就早退」处理：`runRebuild` `:2587`（`if (!this.beginRender()) { bail(); return; }`）、
  `renderLive` `:2770`（`if (!this.beginRender()) { this.stopCreep(); return false; }`）。
- `endRender(reason)`（`:341`）：

```ts
  endRender(reason: RenderEndReason): void {
    this.stopWatchdog();
    const next = endStateFor(reason, this.pixmap !== null);
    this.renderState = next as RenderState;
    if (reason !== 'full') this.stopCreep();
    LogService.append(this.logPath, 'render', `end ${reason} -> ${next}`);
  }
```

- `markFailed()`（`:306`）第一句 `this.endRender('failed')`，所以所有 `catch` / `failImage()` /
  资源与引擎失败分支都自动落 `failed`，不会留在 `render`。
- `boot()` 两处失败分支（资源未就绪 `:1093`、`init.ok === false` `:1118`）从 `markFailed()` 改成
  `markUnsupported()`（原因见兜底 ④）。
- `beginOpen()`（`:1019` 附近）补 `this.stopWatchdog()`：换项目时上一轮的看门狗不许再开火。

### 兜底 ④ 模拟器 / 无 Vulkan 的明确态 `unsupported`

- `EditorVM#markUnsupported()`（`:353`）：

```ts
  markUnsupported(): void {
    this.stopCreep();
    this.stopWatchdog();
    this.renderState = endStateFor('unsupported', this.pixmap !== null) as RenderState;
    this.progressPct = 0;
    this.frameState = 'blocked';
    this.frameDetail = '引擎不可用';
  }
```

- `boot()` 引擎初始化失败分支（`:1118`）现在落这个态（`engineState='failed'` + `renderError=init.error` 保留，
  所以 `engineDetail` 里的 `VK_ERROR_INCOMPATIBLE_DRIVER` / `math probe` 文案照旧可读）。
- `S2Editor#unsupportedNotice()`（`:4053`）在照片区给：
  「当前设备不支持引擎渲染」/「缺少 Vulkan · <engineDetail>」/「设置 › 调试 › 模拟渲染（仅调试）」+
  「重试」（`retryBoot()` → `openProject(true)`，`:4108`）+「查看诊断」（`router.pushUrl('pages/DiagnosticsPage')`）。
  这块是**可点的说明卡片**，不是一片死锁遮罩。
- `statusNote()`（`:4136` 附近）新增 `unsupported` 分支：
  `'当前设备不支持引擎渲染（缺少 Vulkan）· 设置 › 调试 › 模拟渲染'`。
- `pages/S6Settings.ets` 的「模拟渲染（仅调试）」副标题加一句（`maxLines(2)`）：
  「仅调试，发布前移除或隐藏 · 模拟器无 Vulkan 时打开它代替引擎渲染」——照片区那句提示指的就是这一行。
  开关本身早就在一级页的「调试」卡片里（`S6Settings` 是 `MainPage` 的 tab，不是路由）。

---

## §3 单测

`engine-ohos/tests/arkts/renderLifecycle.test.mjs`：6 组 30 断言 → **9 组 51 断言**。

- 第 7 组「渲染看门狗」9 例：窗口就是 8000；刚上表/差 1 ms 不开火；正好到窗口开火；`armedAt=0` 永不；
  时钟回拨不误杀；`windowMs=0` 不开火；**有进度就续期（每 7 s 一跳永远不超时）**；**进度不动 16 s 一定超时**。
- 第 8 组「失败必解锁」9 例：`failed → failed`（有/无帧）；`full → full`；`cancelled + 有帧 → full`、
  `cancelled + 无帧 → idle`；**4 原因 × 2 有帧组合逐一遍历，断言结果永远不是 `render` / `reprint`**；
  `canEnterRender(true,false)=true`、`(false,false)=false`、`(false,true)=true`。
- 第 9 组「unsupported 不进 render」3 例：`unsupported` 有帧/无帧都是 `unsupported`；它不是 `render` 也不是
  `failed`；模拟器路径（`engineReady=false`、`mock=false`）进不了 render，且落到的终态不是 `render`。

```
$ bash engine-ohos/tests/arkts/run.sh
...
7. 渲染看门狗（FR-102：8 s 无进度自动解锁）
  ok   窗口就是 8 s
  ok   有进度就续期：每 7 s 一跳 → 永远不超时
  ok   进度不动 16 s → 一定超时
...
PASS 51/51
```

（`run.sh` 里 `renderLifecycle.ets` 早就在拷贝清单中，无需改脚本。）

---

## §4 门禁

| 命令 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | `PASS 51/51` |
| `bash engine-ohos/scripts/build-hap.sh --app` | `BUILD SUCCESSFUL in 14 s 973 ms`，`dist/LATENT-v0.34.3-arm64-sign.hap` 27,241,730 B / sha256 `32e7908c…`，`verify-app success` |
| `modules.abc` 符号回读（`app/entry/build/default/intermediates/loader_out/default/ets/modules.abc`，1,755,336 B） | `beginRender` 2 · `endRender` 2 · `unsupported` 7 · `markUnsupported` 2 · `armWatchdog` 2 · `stopWatchdog` 2 · `watchdogExpired` 2 · `canEnterRender` 2 · `endStateFor` 2 · `RENDER_WATCHDOG_MS` 1 · `unsupportedNotice` 2 · `retryBoot` 2 |
| `bash engine-ohos/scripts/verify-release.sh dist/LATENT-v0.34.3-arm64-sign.hap` | **RESULT: PASS**（SPIR-V 44、profiles 34、versionName 0.34.3 / versionCode 3403、权限 2 项自检 5/5、符号 4 个、封面 27/7/10、源码与文档无不可见字符、FR 表可解析、签名验签通过） |
| `python engine-ohos/scripts/check-invisibles.py .` | 无不可见字符（等价于 verify-release 里的那条 ok） |
| `python engine-ohos/scripts/check-fr-table.py` | 「FR 表实现位置：检查 103 个引用，问题 0 个」（新增 FR-102 行的实现位置全部可解析） |

版本号：`app/AppScope/app.json5` → `versionCode 3403` / `versionName "0.34.3"`；
`doc/00-项目总览与路线图.md:3` 版本行 → **v0.34.3**，并在 v0.34.x 段落加了 v0.34.3 一条；
`doc/05-开发文档/45-FR实现对照表.md` 新增 **FR-102** 行 + 说明第 8 条。

---

## §5 自测步骤（模拟器 / 真机通用）

前置：`hdc` 在 `DevEco Studio/sdk/default/openharmony/toolchains/hdc.exe`（本机 PATH 里没有）。

```bash
HDC="/d/Software/DevEco Studio/sdk/default/openharmony/toolchains/hdc.exe"
"$HDC" list targets                     # 本机当前输出 [Empty]（见 §6）
"$HDC" tconn 127.0.0.1:5555             # 模拟器已由 DevEco 启动时连接（端口看 Device Manager）
"$HDC" install -r engine-ohos/dist/LATENT-v0.34.3-arm64-sign.hap
"$HDC" shell aa start -a EntryAbility -b com.latentfilm.app
```

1. **锁的范围**（核心回归）：首页进任意项目 → 进编辑器 → 用 `dumpLayout` 抓一次带 `renderState='render'` 的帧
   （或直接看模拟器上引擎失败的那一屏）：
   ```bash
   "$HDC" shell uitest dumpLayout -p /data/local/tmp/lock.json
   "$HDC" file recv /data/local/tmp/lock.json qa_tmp/lock.json
   ```
   断言：`HitTestMode.Block` 那层的 bounds **只覆盖照片矩形**（≈ 屏宽 −2×16vp 的宽度、照片高度），
   而不是 `[0,0][1260,2720]` 全屏。同时**点顶栏返回**、**点五个页签**、**拖一个参数滑杆**都应该有反应。
2. **看门狗**：模拟器上让引擎进入「渲染卡住」场景（或临时把 `RENDER_WATCHDOG_MS` 调成 3000 出调试包），
   观察 `latent.log` 出现 `render watchdog timeout idle=…ms`，UI 从「显影中 N%」变「显影超时，已解锁」+ 安全模式「重试」，
   并且照片区恢复可点。**反例**：正常重建（2.3 s，creep 每 140 ms 跳）不应触发。
3. **失败必解锁**：改任一印相参数 → 渲染中按返回（第一次应提示「正在停止显影…」并恢复上一张），
   再进编辑器：状态行不应残留「显影中」。
4. **unsupported 态**：模拟器不装任何 Vulkan 驱动（默认就是）→ 进编辑器应看到
   「当前设备不支持引擎渲染 / 缺少 Vulkan · …」+「重试」+「查看诊断」，且参数区可点、页签可切。
   点「查看诊断」应进 `DiagnosticsPage` 并能看到 Vulkan 设备为空。
5. **模拟渲染直通**：设置 › 调试 › 打开「模拟渲染（仅调试）」→ 回编辑器（`onPageShow` 会重跑 boot）
   → 照片区应出 mock 帧，不再是 unsupported。
6. **回归不许退化**：胶囊 57vp、参数区 84vp、`glassBarInset()` 103/64、分屏钮 34vp、卡片行无空带
   —— 这些本次**没有改动**，用 `dumpLayout` 复核一遍尺寸即可。

---

## §6 未验证（如实记录）

1. **没有连到设备/模拟器**：`"$HDC" list targets` 输出 `[Empty]`，`emulator_smoke.py` 需要 DevEco 先起模拟器。
   所以 §5 的 1–6 全部**未执行**，本版只有「构建 + 单测 + 门禁 + abc 符号」证据，所以 FR-102 记 🟡。
2. 锁的**实际 bounds** 未用 `dumpLayout` 量过：实现上它是照片 Stack 的 `100%×100%` 子节点，
   但 ArkUI 对「Stack 内子节点百分比 + clip」的真实矩形，只能在设备上看一眼。
3. 看门狗 8 s 这个数来自「正常冷渲染 2.3 s、45MP 实测 < 6 s」的历史数据，**没有在模拟器上跑过真实卡死**；
   真遇到比 8 s 更慢的设备（低端机 45MP）需要看 `latent.log` 是否误杀。
4. 模拟器上 `initEngine` 失败时 `engineDetail` 的原文（`VK_ERROR_INCOMPATIBLE_DRIVER` 还是 taskpool 超时）
   未抓取；面板会把 `engineDetail` 原样拼在「缺少 Vulkan · 」后面，措辞在真机上可能过长（已 `maxLines(3)`）。
5. `unsupported` 态下**改参数**的行为只做了代码推演（`rebuildShoot → runRebuild → beginRender(false) → markUnsupported`），
   未实测是否会因为连续的失败 `notice` 刷屏（`markUnsupported` 不写 `notice`，理论上不会）。
6. 未做 20 次换片的内存回归（与本版无关，v0.34.1/0.34.2 的 FR-98/FR-101 遗留项）。

---

## 最后 12 行摘要

1. 现象：模拟器上编辑器整页只有底部胶囊能点，其它全被吃掉。
2. 根因 A：`renderingLock()` 是整页 `HitTestMode.Block`，判据 `renderState === 'render'`。
3. 根因 B：模拟器无 Vulkan 时引擎失败/渲染不返回，**没有任何路径把 `renderState` 收回来**。
4. 修 ①：锁移进 `photoStage()` 的照片 Stack（与照片同尺寸），`build()` 尾部不再挂整页锁。
5. 修 ①：`tapAllowed()` 删掉 `renderingLocked()` 短路，20 处入口重新可点。
6. 修 ②：`RENDER_WATCHDOG_MS = 8000` + `armWatchdog()`，8 s 无 `progressPct` 变化 → `failed` +「显影超时，已解锁」。
7. 修 ③：`beginRender()`（唯一入口，引擎不可用直接落 unsupported）/ `endRender(reason)`（唯一出口）。
8. 修 ③：`markFailed()` 内部即 `endRender('failed')`；`endStateFor()` 结构上不可能返回 `render`。
9. 修 ④：新增 `unsupported` 态 + 照片区「当前设备不支持引擎渲染（缺少 Vulkan）」卡片 + 重试/查看诊断。
10. 修 ④：`S6Settings` 的「模拟渲染（仅调试）」副标题写明模拟器无 Vulkan 时用它。
11. 证据：`run.sh` **PASS 51/51**（30→51 断言）；`build-hap.sh --app` 通过；`verify-release.sh` **RESULT: PASS**；abc 回读 `beginRender/endRender/unsupported/watchdogExpired/canEnterRender` 全非 0。
12. 未验证：`hdc list targets` = `[Empty]`，§5 的 6 条自测一条都没在设备上跑过——FR-102 记 🟡。
