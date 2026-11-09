/**
 * 做什么：编辑器「渲染中断」这一层的纯算法——epoch 超车判断、单飞合并、参数防抖阈值、
 *         失败重试上限、失败文案去重、引擎池增长预算。
 * 依赖谁：无（只有数字/字符串比较，不 import 任何 @kit，也没有装饰器）。
 * 被谁用：viewmodels/EditorVM（渲染生命周期与取消）、pages/S2Editor（返回键/前后台）。
 * 为什么单独放一个文件：这些判断错一个就是真机上「显影中卡死 / 半截状态」，
 *         编译不报、只能靠离线单测（engine-ohos/tests/arkts/renderLifecycle.test.mjs）盯住。
 */

/**
 * 参数防抖阈值（ms）：滑杆拖动期间只改字段，松手后至少等这么久才提交一次。
 *
 * ★ R11 要求 ≥180 ms。原来的 80 ms 有两个真机问题：
 *   1) 「松手 + 马上再拖一把」会各提交一次，2.3 s 的重建还没出片就被下一次顶掉，
 *      用户看到的是「显影中」停在原地；
 *   2) 松手后 80 ms 就提交，和下一次 `onActionStart` 只差几帧，等于拖动期间也在渲。
 */
export const DEBOUNCE_MS: number = 180;

/** 连续失败的重试上限（与 设计文档 ST8 的安全模式阈值一致）。 */
export const RETRY_CAP: number = 3;

/** 同一句失败文案的去重窗口（ms）。 */
export const FAIL_NOTICE_WINDOW_MS: number = 8000;

/** 换片 20 次后允许的引擎池峰值增长预算：64 MiB（R11 §4）。 */
export const MEM_GROWTH_BUDGET_BYTES: number = 64 * 1024 * 1024;

/**
 * 渲染看门狗窗口（ms）：`renderState === 'render'` 期间连续这么久**没有 progressPct 变化**
 * 就判超时。
 *
 * ★ v0.34.3 FR-102：模拟器/无 Vulkan 设备上引擎初始化失败或渲染永不返回时，
 *   `renderState` 会停在 `'render'`，照片区的锁与「显影中 N%」就永久留在屏上。
 *   正常冷渲染 2.3 s、最慢的 45MP 档实测 < 6 s，所以 8 s 是「肯定卡住」的下限；
 *   有进度（140 ms 一跳的 creep 也算）就续期，长任务不会被误杀。
 */
export const RENDER_WATCHDOG_MS: number = 8000;

/**
 * 「已排期待重建」（`EditorVM#pendingRebuild`）的保险丝（ms，v0.34.8 P0-1）。
 *
 * 参数入口置位后，正常的链在 180 ms 防抖 + 一次 `set_params` 内就会进 `runRebuild()`，
 * 由 `renderState = 'open'` 接手锁，所以这个标志本身只是一个很短的过渡态。
 * 万一因为「提交被去重 / 早退漏清」一直没进 `open`，锁必须自己收回——否则就是 v0.34.3
 * 那种「点不动任何东西」的永久锁。
 *
 * ★ 4 s：远大于防抖（180 ms）+ 一次 `set_params`（真机实测 < 1 s），又远小于用户能忍的
 *   「界面不动」上限。★ 与 `RENDER_WATCHDOG_MS`（8 s）**互相独立**：看门狗只认
 *   `renderState === 'render'`，排队期不得让它点火。
 */
export const PENDING_REBUILD_FUSE_MS: number = 4000;

/** 渲染结束的四种原因（`EditorVM#endRender` 的唯一参数域）。 */
export type RenderEndReason = 'full' | 'failed' | 'cancelled' | 'unsupported';

/**
 * 看门狗是否该开火：只有「已经起表」且连续 `windowMs` 没有新进度才算超时。
 * `armedAt <= 0`（还没进 render）永远不开火；时钟回拨（now < armedAt）也不开火。
 */
export function watchdogExpired(armedAt: number, now: number, windowMs: number = RENDER_WATCHDOG_MS): boolean {
  if (armedAt <= 0 || windowMs <= 0) return false;
  if (now < armedAt) return false;
  return now - armedAt >= windowMs;
}

/**
 * 设备能不能进入 render 态。`engineReady` = 引擎初始化成功（engineState==='done'）；
 * `mock` = 用户显式打开的模拟渲染（不过引擎）。两者都假时必须落 unsupported，
 * **不许**上锁——那就是 v0.34.3 修掉的模拟器死锁。
 */
export function canEnterRender(engineReady: boolean, mock: boolean): boolean {
  return engineReady || mock;
}

/**
 * 一次渲染结束后应该落到哪个终态。`hasFrame` 只影响「取消」：有上一帧就回到 full，
 * 没有就回 idle（画布显示加载/失败态，而不是继续显影中）。
 *
 * ★ 任何一条路径都不返回 `'render'`/`'reprint'`：这就是「失败必解锁」的结构性保证。
 */
/**
 * 排队期是否该算「显影中」：已排期待重建，或状态机已经在 `open`/`render` 两段里。
 * 页面锁与画布视觉共用这一个判断（v0.34.8 把起点从 `open` 提前到点击那一刻）。
 */
export function isDeveloping(pendingRebuild: boolean, state: string): boolean {
  return pendingRebuild || state === 'open' || state === 'render';
}

export function endStateFor(reason: RenderEndReason, hasFrame: boolean): string {
  if (reason === 'full') return 'full';
  if (reason === 'unsupported') return 'unsupported';
  if (reason === 'cancelled') return hasFrame ? 'full' : 'idle';
  return 'failed';
}

/** 一次新的渲染请求进来：epoch 自增；数值最大的那次才是「最新意图」。 */
export function nextEpoch(current: number): number {
  return current + 1;
}

/**
 * 在飞的任务是否已被更新的请求超车。
 * 超车了就必须**跳过** renderSession（连结果帧也不能发布），不能排队等它跑完。
 */
export function isSuperseded(epoch: number, latest: number): boolean {
  return epoch !== latest;
}

/**
 * 单飞闸门：已经有一条重建链在跑时，新请求只允许记一个 pending 位，不另起一条链。
 *
 * ★ v0.34.1 M1：`ownerJob > 0` 也不再旁路。旧写法 `inFlight && ownerJob <= 0` 让
 *   「显影期（`!sessionOpen`）改印相参数」这类页面级 job 直接开第二条链：引擎同时拿两份
 *   16bit 缓冲，而先跑完的那条的 `finally` 会替仍在跑的那条把闸门清掉，闸门就此失真。
 *   页面级打开的「必须执行」语义改由调用方承接——链尾用它记下的 pending job 补跑
 *   （`viewmodels/EditorVM.ets` 的 `rebuildShoot` / `rebuildPendingJob`）。
 *   `ownerJob` 保留在签名里：调用方仍需按它决定补跑的 job 号，别再拿它绕过闸门。
 */
export function shouldCoalesce(inFlight: boolean, ownerJob: number = 0): boolean {
  return inFlight;
}

/** 还允许重试吗？`attempts` = 当前这一串失败里已经重试过的次数。 */
export function retryAllowed(attempts: number): boolean {
  return attempts < RETRY_CAP;
}

/** 失败文案去重：同一 key 在窗口内只播一次（空 key 永远不播）。 */
export function shouldAnnounceFailure(lastKey: string, key: string, lastAt: number, now: number): boolean {
  if (key.length === 0) return false;
  if (key !== lastKey) return true;
  return now - lastAt >= FAIL_NOTICE_WINDOW_MS;
}

/** 引擎池峰值相对基线增长超预算了吗（连续换片的内存回归判据）。 */
export function memoryGrowthExceeded(
  peakBytes: number,
  baselineBytes: number,
  budgetBytes: number = MEM_GROWTH_BUDGET_BYTES
): boolean {
  if (peakBytes <= 0 || baselineBytes <= 0) return false;
  return peakBytes - baselineBytes > budgetBytes;
}
