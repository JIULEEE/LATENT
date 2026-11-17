# R11 · 渲染中断（离开 / 换片 / 换参数 / 后台 / 存储不足）

根：`D:/12423/Documents/project/SpektraLab-oh` · 真机离线，代码 + 编译交付
改动文件（只动了允许范围内的 4 个 + 1 个新文件）：
- `app/entry/src/main/ets/model/renderLifecycle.ets`（**新增**，纯函数，无 @kit 依赖）
- `app/entry/src/main/ets/viewmodels/EditorVM.ets`
- `app/entry/src/main/ets/pages/S2Editor.ets`（仅渲染生命周期/取消相关行）
- `engine-ohos/tests/arkts/renderLifecycle.test.mjs`（**新增**）
- `engine-ohos/tests/arkts/run.sh`（加两行：拷 `renderLifecycle.ets` + 跑用例）

未动：`model/editorGuide.ets`、`pages/EditorGuidePage.ets`、`pages/S7Market.ets`、`components/GlassTopBar.ets`；版本号未升。
`components/CanvasStage.ets` **不存在**（画布是 `S2Editor.build()` 里的内联 `Stack`），故取消路径全部落在 VM + S2Editor。

---

## §1 渲染生命周期状态图

状态机在 `EditorVM`（单例），`renderState: 'idle' | 'open' | 'render' | 'reprint' | 'full' | 'failed'`。
`get busy()` = `open | render`；`renderState === 'render'` 时 S2Editor 的 `renderingLocked()` 为真 →
铺满屏拦截层 `renderingLock()`（S2Editor.ets:3968）+ `tapAllowed()` 全关（v0.32.0 行为，R11 未改）。

```
                     rebuildShoot()/boot()                     openNegative() 成功
        idle ─────────────────────────────▶ open ──────────────────────────────▶ render
         ▲   ▲                                │  │                                 │
         │   │  slot: cancelRender()          │  │ open 失败                        │ renderSession 成功
         │   │  (pixmap==null → idle)         │  ▼                                 ▼
         │   └──────────────────────────── failed ◀── renderLive 抛错 ─────────  full
         │                                  ▲  │                                 │  │
         │        retryFromDegraded()       │  │        commitPrint()/setParams  │  │ reprint=true
         │        (degraded 时唯一出口)      │  └─────────────────────────────────▶ reprint
         │                                  │                                    │  │
         └──── closeSession()/beginOpen() ──┴──────────── 任意态 ────────────────┘  │
                                                                                    │
   任意态 + 被取消（jobSeq++）→ cancelRender()/handlePageHide()/closeSession() → full(有帧) / idle(无帧)
```

| # | 转移 | 触发点（文件:行） | 可取消？ | 取消后落点 |
|---|------|------------------|----------|-----------|
| T1 | idle/任意 → `open` | `rebuildShoot()` EditorVM.ets:2340 → `runRebuild` 设 `renderState='open'`；`beginOpen()` :902 | 是（`jobSeq++` / `epoch++`） | `full`(有上一张) / `idle` |
| T2 | `open` → `render` | `runRebuild` after `openNegative` 成功：`renderState='render'`，creep 96% | 是 | 同上 |
| T3 | `render` → `full` | `runRebuild` 收到 `renderLive===true`；`markRendered()` + `dirty=false` + `rebuildCount++` | 已是终点 | — |
| T4 | `render` → `failed` | `runRebuild` catch：`markFailed()` + `fail('render',…)` | 是（重试 ≤3 次） | 停 `failed`，UI 给重试 |
| T5 | `full` → `reprint` | `pushPrintCommit()` → `renderLive(true, job)`（松手 180 ms 后） | 是（`jobSeq++`） | `full` |
| T6 | `render/reprint` → `full`(取消) | `cancelRender()`（返回键）/`handlePageHide()`（后台/来电） | — | 有帧 `full`，无帧 `idle` |
| T7 | 任意 → `idle` | `closeSession()`（`leaveEditor`/`aboutToDisappear`） | — | `idle`，会话关闭 |
| T8 | `failed` → `open` | `retryFromDegraded()`（人工，退出安全模式）或 `handlePageShow()` 补渲 | — | 走 T1 |

**R11 新增的两把锁**（都是纯函数，见 §3）：
- `rebuildEpoch`：每次请求自增；`isSuperseded(epoch, latest)` 为真 ⇒ **跳过出片**（不排队）。A→B→A 的 B 不再白烧 2.3 s。
- `rebuildInFlight` + `shouldCoalesce()`：同一时刻只有一条链碰会话；链在跑时新请求只置 `rebuildPending`，链尾用**最新**字段补跑一次。

---

## §2 缺口与修法（before / after）

### ②-1 `aboutToDisappear()` / `onPageHide()`：取消在飞渲染、清 pending，但**不关会话**

**before**（S2Editor.ets:763-775，`onPageHide` 只做这几件事）
```ts
  onPageHide(): void {
    this.vm.persistRecipeNow();
    this.disarmFilmPreview();
    if (this.hintTimer >= 0) { clearTimeout(this.hintTimer); this.hintTimer = -1; }
    if (this.gestureTimer >= 0) { clearTimeout(this.gestureTimer); this.gestureTimer = -1; }
  }
```
问题：切后台/来电时 2.3 s 重建继续烧算力；回来时渲染的是**走之前**的参数，看着像「显影中卡死」。
另外 `jobSeq` 没动，旧任务收尾还会把帧 publish 回来。

**after**（S2Editor.ets:775-782 + EditorVM.ets `handlePageHide()`）
```ts
  onPageHide(): void {
    // R11：先取消在飞渲染 / 清 pending 队列（但不关会话，回来要复用）。
    this.vm.handlePageHide();
    this.vm.persistRecipeNow();
    ...
```
```ts
  handlePageHide(): void {
    const wasRendering = this.renderState === 'open' || this.renderState === 'render' ||
      this.renderState === 'reprint';
    const hadPending = this.dirty || this.rebuildPending;
    if (!wasRendering && !hadPending) return;
    this.jobSeq++;
    this.rebuildEpoch = nextEpoch(this.rebuildEpoch);
    this.rebuildPending = false;
    this.stopCreep();
    if (this.frameTimer >= 0) { clearTimeout(this.frameTimer); this.frameTimer = -1; }
    if (this.shootTimer >= 0) { clearTimeout(this.shootTimer); this.shootTimer = -1; }
    if (this.commitTimer >= 0) { clearTimeout(this.commitTimer); this.commitTimer = -1; }
    this.renderState = this.pixmap !== null ? 'full' : 'idle';
    this.progressPct = 0;
    this.resumeAfterHide = true;
    LogService.append(this.logPath, 'render',
      `page hide: cancelled (rendering=${wasRendering} pending=${hadPending} session=${this.sessionOpen})`);
  }
```
`closeCurrent()`/`sessionOpen` **没碰** — 会话留着，回来直接复用（不重开、不重传 16bit native 缓冲）。

### ②-2 后台回来按当前参数**重渲一次**

**before**：`onPageShow()` 里只有 `syncInputSpace()`；被取消的那次渲染没人补。

**after**（S2Editor.ets:710-713 + `handlePageShow()`）
```ts
    this.vm.syncInputSpace();
    // R11：如果上一次是被切后台/来电打断的，这里按当前参数补渲一次。
    this.vm.handlePageShow();
```
```ts
  handlePageShow(): void {
    if (!this.resumeAfterHide) return;
    this.resumeAfterHide = false;
    if (!this.sessionOpen) {
      if (this.projectId.length > 0 && !this.degraded) this.rebuildShoot();
      return;
    }
    if (this.dirty || this.renderState === 'failed') this.rebuildShoot();
  }
```
只补一次：`resumeAfterHide` 立刻清零；节流/去重交给单飞闸门（②-3）。

### ②-3 快速连点换片 A→B→A：只让最后一次生效，中间的**跳过**

**before**（EditorVM.ets:2304-2346 原 `rebuildShoot`）
```ts
  private async rebuildShoot(ownerJob: number = 0): Promise<void> {
    const job = ownerJob > 0 ? ownerJob : ++this.jobSeq;
    if (this.dropStale(job)) return;
    this.renderState = 'open';
    ...
    const ok = await this.renderLive(false, job);
```
只有一个 `jobSeq`：A 的链跑到 `renderSession` 时，B 只是让 A 的 **job 变旧**，
但三次点击会各自起一条链 ⇒ 三条 `close/open` 串行执行，中间那次 B 白烧 2.3 s（看上去「点了没反应」）。

**after**（EditorVM.ets:2340-2430）
```ts
  private async rebuildShoot(ownerJob: number = 0): Promise<void> {
    const epoch = nextEpoch(this.rebuildEpoch);
    this.rebuildEpoch = epoch;
    if (shouldCoalesce(this.rebuildInFlight, ownerJob)) {
      this.rebuildPending = true;
      LogService.append(this.logPath, 'render', `coalesce epoch=${epoch} film=${this.selectedFilmId} (rebuild in flight)`);
      return;
    }
    this.rebuildInFlight = true;
    try {
      let current = epoch;
      let job = ownerJob;
      for (;;) {
        this.rebuildPending = false;
        await this.runRebuild(job, current);
        job = 0;
        if (!this.rebuildPending) break;
        current = this.rebuildEpoch;
        LogService.append(this.logPath, 'render', `rerun epoch=${current} (coalesced)`);
      }
    } finally {
      this.rebuildInFlight = false;
    }
  }
```
`runRebuild` 的检查点（A→B→A 的 B 在这里被丢掉，**不进 renderSession**）：
```ts
      await this.closeCurrent();
      if (this.dropStale(job)) { bail(); return; }
      if (this.supersededByNewer(epoch, 'after close')) { bail(); return; }
      await this.openNegative(job);
      if (this.supersededByNewer(epoch, 'after open')) { bail(); return; }
      ...
      if (this.supersededByNewer(epoch, 'before render')) { bail(); return; }
      const ok = await this.renderLive(false, job, epoch);
```
以及「回到同一套就整个跳过」：
```ts
    if (ownerJob <= 0 && this.canSkipRebuild()) {   // A→B→A 的第三下
      this.renderState = 'full';
      this.dirty = false;
      LogService.append(this.logPath, 'render', `skipped: session already ${this.sessionSignature}`);
      return;
    }
```
`sessionSignature = `${selectedFilmId}|${selectedPaperId}|${inputSpace}|${cropFormat}``，在 `openNegative` 成功时写入、`closeCurrent` 清空。
出片侧也拦截（避免「旧参数成片闪一下又变」）：
```ts
      const report = await renderSession(this.token, 'live', useReprint, this.logPath);
      if (this.dropStale(job)) return false;
      if (this.supersededByNewer(epoch, 'after renderSession')) return false;
```

### ②-4 返回键：正在渲染 = 放弃本次显影并恢复上一张，而不是把人卡住

**before**（S2Editor.ets:724-730）
```ts
    if (this.vm.busy) {
      promptAction.showToast({ message: '正在处理，请稍候', duration: 1500 });
      return true;
    }
```
问题：`busy` 覆盖 `open|render`，2.3 s 里连按返回只有同一句 toast，用户无法离开（也没有「取消」这个词）；
更糟的是这时按两次也走不掉，真机观感就是「卡在显影中」。

**after**（S2Editor.ets:730-745）
```ts
    if (this.vm.busy) {
      // 导出中不这么干（在途 taskpool 持有 token）
      if (this.exporting) { promptAction.showToast({ message: '正在导出，请稍候' }); return true; }
      const hadFrame = this.vm.frameReady;
      this.vm.cancelRender();
      promptAction.showToast({
        message: hadFrame ? '已放弃本次显影，再按一次返回' : '已放弃本次显影',
        duration: 1500
      });
      return true;
    }
```
`cancelRender()` 也补齐了 `epoch`/`pending`/`dirty`（原先只 bump `jobSeq`，`rebuildPending` 会残留）：
```ts
  cancelRender(): void {
    this.jobSeq++;
    this.rebuildEpoch = nextEpoch(this.rebuildEpoch);
    this.rebuildPending = false;
    this.stopCreep();
    this.progressPct = 0;
    if (this.pixmap !== null) this.markRendered();
    this.renderState = this.pixmap !== null ? 'full' : 'idle';
    this.renderError = '';
    this.dirty = false;
    LogService.append(this.logPath, 'render', 'cancelled by user');
  }
```
两次返回的语义：第一次「取消 + 恢复上一张」，第二次真正 `leaveEditor()`（`closeSession`）。

### ②-5 参数滑杆拖动期间不渲染（阈值 80 ms → 180 ms）

**before**（EditorVM.ets:173）
```ts
const DEBOUNCE_MS = 80;
```
`PrintSlider` 本身是对的（拖动只 `onDraft` → 只改字段；`onActionEnd/onActionCancel/TapGesture/±` 才 `onCommit`），
但 80 ms 太短：「松手 + 马上再拖一把」会各提交一次，2.3 s 的重建还没出片就被下一次顶掉。

**after**（`model/renderLifecycle.ets` + 3 处 `setTimeout(..., DEBOUNCE_MS)`）
```ts
export const DEBOUNCE_MS: number = 180;
...
export function commitDelayMs(dragging: boolean): number {
  return dragging ? -1 : DEBOUNCE_MS;
}
```
`commitPrint()`（EditorVM.ets:1305-1310）注释与行为一致：**只有**松手/± /双击归零才排一次提交，
拖动过程中一次 `setSessionParams` 都不会发（`onDraft` 只写 `@Trace` 字段）。

### ②-6 失败重试上限 3 次 + 「重建失败」文案不重复弹

**before**（`markFailed` EditorVM.ets:296-303；`fail` :2810-2813）
```ts
    if (this.failStreak >= 3 && !this.degraded) {
      this.degraded = true;
      this.notice = '连续 3 次渲染失败，已进入安全模式';
    }
...
  private fail(stage: string, message: string, logPath: string): void {
    this.error = message;
    LogService.append(logPath, stage, `FAILED ${message}`);
  }
```
问题：3 是魔法数（和 `RETRY_CAP` 没有单一来源）；同一句失败在连点重试时反复写状态行。

**after**
```ts
    if (!retryAllowed(this.failStreak) && !this.degraded) {   // retryAllowed = failStreak < RETRY_CAP(3)
      this.degraded = true;
      this.notice = `连续 ${RETRY_CAP} 次渲染失败，已进入安全模式（不再自动重试）`;
    }
...
  private fail(stage: string, message: string, logPath: string): void {
    this.error = message;
    const key = `${stage}|${message}`;
    const now = Date.now();
    if (shouldAnnounceFailure(this.lastFailKey, key, this.lastFailAt, now)) {  // 8 s 窗口
      this.lastFailKey = key;
      this.lastFailAt = now;
      this.notice = message;
    }
    LogService.append(logPath, stage, `FAILED ${message}`);
  }
```

### ②-7 离场/换项目时不让旧帧写回来（半截状态）

**before**：`closeSession()` 只 `await closeCurrent()`，**不 bump** `jobSeq`（旧的 open/render 收尾会在
close 之后把帧 `publishFrame` 回来，VM 是单例 ⇒ 切到别的项目闪一张旧片，或把 `idle` 拉回 `full`）。
**after**（EditorVM.ets:815-823）
```ts
    this.jobSeq++;
    this.rebuildEpoch = nextEpoch(this.rebuildEpoch);
    this.rebuildPending = false;
    this.resumeAfterHide = false;
    this.renderState = 'idle';
```
`beginOpen()` 同时把新项目的 `sessionSignature`/内存基线/失败去重窗口清零（否则 A 的指纹会带进 B）。

---

## §3 单测（纯函数）

新文件 `engine-ohos/tests/arkts/renderLifecycle.test.mjs`（30 个断言，6 组），`run.sh` 已接入。

```
$ bash engine-ohos/tests/arkts/run.sh     # 只截 R11 这一段
==> node .../.build/renderLifecycle.ts
1. epoch 超车（A→B→A 只让最后一次出片）
  ok   nextEpoch 单调自增
  ok   最新 epoch 不算被超车
  ok   被更新的 epoch 顶掉 → 跳过
  ok   A→B→A：三次请求只留最后一个 epoch
  ok   旧 epoch 不会因为反向比较而误判
2. 单飞合并（不并发、不排队）
  ok   没有链在跑 → 直接开链
  ok   链在跑 + 普通请求 → 只记 pending
  ok   链在跑 + 页面级打开（ownerJob>0）→ 原地执行
  ok   链没在跑 + 页面级打开 → 原地执行
3. 参数防抖阈值（拖动期间不渲染，松手才渲）
  ok   阈值 ≥ 180 ms（R11 硬要求）
  ok   阈值不超过 400 ms
  ok   拖动中提交延时 = -1（这一下不提交）
  ok   松手后延时 = 阈值
4. 失败重试上限
  ok   0 次失败 → 允许重试
  ok   重试上限是 3
  ok   第 2 次 → 仍允许
  ok   到第 3 次 → 不再自动重试
  ok   超过 3 次 → 仍然不允许
5. 失败文案去重（同一句不反复弹）
  ok   新的失败 key → 播
  ok   同一 key 窗口内 → 不播
  ok   同一 key 过了窗口 → 再播一次
  ok   不同 key → 立刻播
  ok   空 key 永远不播
6. 内存回归预算（连续换片 64 MiB）
  ok   预算就是 64 MiB
  ok   峰值不涨 → 不超预算
  ok   涨 64 MiB 整 → 没超（要 > 预算才算超）
  ok   涨 65 MiB → 超预算（FAIL）
  ok   基线为 0（还没量到）→ 不误报
  ok   自定义预算生效

PASS 29/29
```

整个脚本的其它套件（同一命令）：

| 套件 | 结果 |
|------|------|
| frameParams / cropMath | 30 / 21 passed, 0 failed |
| rawGuard / splitMath | all passed |
| delta | 9 + 13 passed, 0 failed |
| printui | 25 passed, 0 failed |
| paramsContract | 8 passed |
| pageMotionMath | all passed |
| selection | `PASS 12/12` |
| **renderLifecycle（新）** | **`PASS 29/29`** |

三个被点名的纯函数：`isSuperseded`（epoch 跳过）、`DEBOUNCE_MS/commitDelayMs`（阈值）、`retryAllowed`（重试上限）。
`shouldCoalesce` / `shouldAnnounceFailure` / `memoryGrowthExceeded` 一并覆盖。

---

## §4 内存：`pool.total_bytes` 增长（**UNVERIFIED — 真机离线**）

已加的观测（`EditorVM.trackMemory()`，每次 `publishFrame` 调一次）：
```ts
  private trackMemory(): void {
    if (this.mock) return;
    let bytes = 0;
    try { bytes = memoryReport().total_bytes ?? 0; } catch (e) { return; }
    if (bytes <= 0) return;
    if (this.memBaselineBytes === 0) this.memBaselineBytes = bytes;
    if (bytes > this.memPeakBytes) this.memPeakBytes = bytes;
    this.memGrowthBytes = this.memPeakBytes - this.memBaselineBytes;
    LogService.append(this.logPath, 'mem',
      `rebuild=${this.rebuildCount} total=${formatBytes(bytes)} base=${formatBytes(this.memBaselineBytes)} ` +
      `peak=${formatBytes(this.memPeakBytes)} growth=${formatBytes(this.memGrowthBytes)}`);
    if (memoryGrowthExceeded(this.memPeakBytes, this.memBaselineBytes, MEM_GROWTH_BUDGET_BYTES)) {
      LogService.append(this.logPath, 'mem',
        `PEAK GROWTH ${formatBytes(this.memGrowthBytes)} > budget ${formatBytes(MEM_GROWTH_BUDGET_BYTES)} ` +
        `after ${this.rebuildCount} rebuilds`);
    }
  }
```
判据：`memoryGrowthExceeded(peak, baseline, 64 MiB)` = `peak - baseline > 64 MiB`（严格大于，等于不算）。
基线 = 本次打开的第一帧；`beginOpen()` 清零。`pool` 的 idle trim 在引擎侧
`engine-ohos/upstream/engine/src/pipeline/engine.cpp:2410`（`spk_session_release` → `gpu->trim_pool(0)`）。

**结论：无法给出 PASS/FAIL**（离线，`memoryReport()` 只有真机能出数）。
最小复现（真机，约 3 分钟；8 MP 竖幅项目）：
1. `hdc install -r engine-ohos/dist/LATENT-v0.33.0-arm64-sign.hap`，进编辑器打开同一张 8 MP 底片，等首帧 `full`。
2. 胶片行里 A→B→A→B… **交替点 20 次**（每次等进度条到 100%，不拍照、不导出）。
3. 拉 `hdc shell ls /data/app/el2/100/base/com.latent.lab/haps/entry/files/logs/` 里最新 `*-editor.log`，
   看 `mem` 行：`rebuild=1 … baseline` 与 `rebuild=20 … peak` 的 `growth`。
4. 判据：`growth > 64 MB`（日志里会出现 `PEAK GROWTH … > budget 64 MB`）⇒ **FAIL**，附日志两行 + 机型。
   若 `growth ≤ 64 MB` ⇒ PASS。
预期（代码侧依据）：每次 `runRebuild` 都先 `closeCurrent()`（`spk_session_release` → `trim_pool(0)`），
且 A→B→A 的第三次已被 `canSkipRebuild()` 拦掉；理论上 20 次应稳定在 ±几 MB。

---

## §5 门禁

| 门禁 | 命令 | 结果 |
|------|------|------|
| HAP 构建 | `bash engine-ohos/scripts/build-hap.sh --app` | **BUILD SUCCESSFUL in 14 s 90 ms**；`verify-app success`；`dist/LATENT-v0.33.0-arm64-sign.hap` 27 158 812 B sha256 `0406e85a`；HAP 内 `.spv` 44/44 |
| ArkTS 单测 | `bash engine-ohos/tests/arkts/run.sh` | 全绿（`PASS 29/29` 新增 + 其余套件 0 failed） |
| 不可见字符 | `python engine-ohos/scripts/check-invisibles.py .` | `没有不可见字符`，exit 0 |
| FR 表 | `python engine-ohos/scripts/check-fr-table.py` | `检查 88 个引用，问题 0 个`，exit 0 |

编译告警（**均为既有**，非本次引入）：`S8Storage.ets:116/138/148 'getContext' has been deprecated`；
`S2Editor.ets:1782 Duplicate '@Builder' decorators for method are not allowed`。

## §6 兼容性核对 + 未验证

兼容（逐条核过，代码未动）：
- 渲染期禁交互：`renderingLocked()` = `renderState === 'render'`（S2Editor.ets:1513），拦截层 `renderingLock()`（:3968）仍是 build 的最后一个子节点；R11 只在 `open`/`render` 之外做取消，**没有**放宽 `render` 态。
- `tapAllowed()` 300 ms 节流：`grep -c "tapAllowed("` = 20 处（1 定义 + 19 调用）未变。
- 卡片「!」：`ParamHelpSheet` 共用挂载（S2Editor.ets:2197）与 `helpBadge` 未触碰。
- `commitPrint`/`pushPrintCommit`/`switchFilm`/`switchPaper` 的调用签名未变；`rebuildShoot(ownerJob)` 语义保留（`ownerJob>0` 仍原地执行、不合并）。

未验证（真机离线）：
1. §4 内存增长（需要 `memoryReport()` 真机数据）。
2. 后台/来电恢复：`onPageHide()` 在 HarmonyOS 上对「来电」与「上滑回桌面」是否都触发（按官方文档两处都会走 `onPageHide`，但没有真机确认）。
3. 返回键「第一次取消/第二次离开」的 toast 节奏（`promptAction.showToast` 连发两次是否叠加）——`cancelRender` 到 `leaveEditor` 至少隔一次点击，理论无叠加。
4. 16bit native（`openSessionLinear`）路径下的 `trim_pool` 释放量未测。
5. `S2Editor.ets:1782` 的 `Duplicate '@Builder'` 告警是否影响渲染期拦截层（既有告警，构建通过）。
6. 存储不足（`image.createPixelMapSync` 抛错 / 磁盘满）：`runRebuild` 的 catch 会把 `failed` 落干净（`markFailed` + `frameState='failed'`），但 OOM/ENOSPC 的实际错误串没在真机取到，`errorText` 映射未核对。

---

## 摘要（12 行）

1. 渲染生命周期补成 idle→open→render→full/failed，并给每条转移标了触发点与可否取消。
2. 新增 `model/renderLifecycle.ets`（纯函数，无 @kit）：epoch、单飞、防抖、重试、去重、内存预算。
3. `rebuildShoot` 改单飞闸门：链在跑只记 pending，链尾按最新字段补跑一次（不排队、不并发）。
4. epoch 超车检查点 4 处（close 后 / open 后 / render 前 / renderSession 后），B 不再白烧 2.3 s。
5. A→B→A 用 `sessionSignature` 直接 `canSkipRebuild()` 跳过整次重建。
6. `onPageHide` 取消渲染、清 pending/定时器，**不关会话**；`onPageShow` 按 `resumeAfterHide` 只补渲一次。
7. 返回键渲染中改为「放弃本次显影 + 恢复上一张，再按一次离开」，不再只有「正在处理」。
8. 防抖 80 ms → 180 ms（≥180 要求），拖动只改字段、松手才提交（`PrintSlider` 原语义保留）。
9. 重试上限收敛到 `RETRY_CAP=3`；同一句失败 8 s 内只写一次状态行。
10. 每次出片记 `mem` 行（base/peak/growth），>64 MiB 打 `PEAK GROWTH`；真机 20 次换片复现步骤已给，结论 UNVERIFIED。
11. 单测 `renderLifecycle.test.mjs` 30 断言 → `PASS 29/29`，`run.sh` 其它套件 0 failed。
12. `build-hap.sh --app` BUILD SUCCESSFUL（sha256 `0406e85a`），`check-invisibles` / `check-fr-table` 双双 exit 0。
