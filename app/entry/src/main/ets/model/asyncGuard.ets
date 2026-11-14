/**
 * 做什么：异步兜底与诊断页刷新判定的纯逻辑（v0.55.0「环境块永远读取中」修复）。
 * 为什么：`taskpool` / 资源解包 / `fs.listFile` 任一环的 Promise 不 settle，页面就会永远停在
 *        「读取中…」。这里给每个 await 配一次性超时（settle 即 clearTimeout，不是按时间爬的假进度），
 *        并把「谁能复位 refreshing」「失败文案长什么样」抽成纯函数，Node 单测直接跑同一份代码。
 * 依赖谁：无（只用标准 setTimeout / Promise）。
 * 被谁用：pages/DiagnosticsPage、services/resourceService。
 */

/** 包一层超时：到点还没 settle 就按失败返回，页面把原因显示成「读取失败：…」。 */
export function withTimeout<T>(task: Promise<T>, ms: number, message: string): Promise<T> {
  return new Promise<T>((resolve: (value: T) => void, reject: (reason: Error) => void) => {
    let settled = false;
    const timer = setTimeout(() => {
      if (settled) return;
      settled = true;
      reject(new Error(message));
    }, ms);
    task.then((value: T) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      resolve(value);
    }, (error: Error) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      reject(error);
    });
  });
}

/**
 * 这次刷新是否仍是最新一次。只有最新一次刷新能写字段、能复位 `refreshing`；
 * 被后一次超车的那次无论从哪条路径退出，都不能清掉新一次的加载态。
 */
export function ownRefresh(seq: number, current: number): boolean {
  return seq === current;
}

/** 环境块「spv 数量」文案：失败落成「读取失败：…」，未数完才是「读取中…」，不会永远停住。 */
export function spvCountNote(spvError: string, spvTotal: number): string {
  if (spvError.length > 0) return `读取失败：${spvError}`;
  if (spvTotal < 0) return '读取中…';
  return `${spvTotal} 个（沙箱 spk/vulkan 下的 *.spv）`;
}

/** 「状态」行文案：超时/失败显示「读取失败：…」，不再落在「读取中…」。 */
export function statusNote(statusNull: boolean, refreshing: boolean, failed: string,
  ok: boolean, stage: string): string {
  if (failed.length > 0) return `读取失败：${failed}`;
  if (statusNull) return refreshing ? '读取中…' : '未初始化';
  if (ok) return '正常';
  return `失败 · ${stage.length > 0 ? stage : '?'}`;
}
