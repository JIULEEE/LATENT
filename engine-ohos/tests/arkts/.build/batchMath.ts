/**
 * 做什么：批量导出里**不碰文件、不碰引擎**的纯函数：文件名清洗、进度文案、阶段文案、结果文案。
 * 依赖谁：无（可在 Node 直接跑，见 `engine-ohos/tests/arkts/batch.test.mjs`）。
 * 被谁用：services/batchExport、pages/S1Home。
 *
 * 为什么单独拆出来：文件名里混进 `/`、`:`、换行会直接让 `renameSync` 失败；这些规则
 * 必须能单测，不能等到真机上导出 30 张才发现第 7 张名字非法。
 */

/** 批量队列的阶段。顺序即单项处理顺序。 */
export type BatchPhase = 'apply' | 'prepare' | 'render' | 'export';

/** 文件名主干的长度上限（按字符算，UTF-16 代理对可能占两位，留足余量）。 */
const STEM_MAX = 48;

/**
 * 清洗项目名 → 可安全落盘的文件名主干。
 * - 去掉路径分隔符、Windows/鸿蒙都不接受的字符、控制字符；
 * - 连续空白压成一个下划线；
 * - 首尾的点和空格去掉（`...` / ` . ` 在部分文件系统上不可见）；
 * - 空串退回「未命名」，超长截断。
 */
export function sanitizeFileStem(raw: string): string {
  let text = raw.length > 0 ? raw.trim() : '';
  text = text.replace(/[\\/:*?"<>|\u0000-\u001f]/g, '_');
  text = text.replace(/\s+/g, '_');
  text = text.replace(/^\.+|\.+$/g, '');
  if (text.length > STEM_MAX) text = text.slice(0, STEM_MAX);
  return text.length > 0 ? text : '未命名';
}

/** `YYYYMMDD_HHmmssSSS`（本地时间）：批量文件名里的时间戳，毫秒保证同一批不重名。 */
export function batchTimestamp(timestamp: number): string {
  const d = new Date(timestamp);
  const pad2 = (n: number): string => (n < 10 ? `0${n}` : `${n}`);
  const ms = d.getMilliseconds();
  const pad3 = ms < 10 ? `00${ms}` : (ms < 100 ? `0${ms}` : `${ms}`);
  return `${d.getFullYear()}${pad2(d.getMonth() + 1)}${pad2(d.getDate())}_` +
    `${pad2(d.getHours())}${pad2(d.getMinutes())}${pad2(d.getSeconds())}${pad3}`;
}

/** 批量导出的最终文件名：`<项目名>_<时间戳>.jpg`。 */
export function batchExportName(label: string, timestamp: number): string {
  return `${sanitizeFileStem(label)}_${batchTimestamp(timestamp)}.jpg`;
}

/** 进度文案：`3/12`（index 从 0 开始）。 */
export function batchProgressText(index: number, total: number): string {
  if (total <= 0) return '0/0';
  const done = Math.max(0, Math.min(total, index + 1));
  return `${done}/${total}`;
}

/** 阶段文案：给进度浮层用，和 `BatchPhase` 一一对应。 */
export function batchPhaseLabel(phase: BatchPhase): string {
  if (phase === 'apply') return '正在套用配方';
  if (phase === 'prepare') return '正在解码原图';
  if (phase === 'render') return '正在显影';
  return '正在导出';
}

/** 结果标题：「成功 N 张 · 失败 M 张」；全成功时不显示失败段。 */
export function batchSummary(okCount: number, failedCount: number): string {
  const ok = Math.max(0, okCount);
  const failed = Math.max(0, failedCount);
  return failed === 0 ? `成功 ${ok} 张` : `成功 ${ok} 张 · 失败 ${failed} 张`;
}

/**
 * 下一项开始前是否要停：取消只置标记，当前项必须完整跑完。
 * 抽成纯函数是为了让「取消不是立即中断」这条语义能单测。
 */
export function batchShouldStop(cancelRequested: boolean): boolean {
  return cancelRequested;
}

/** 批次是否算「被取消」：取消且还有剩余项没处理；最后一项期间取消不算。 */
export function batchCancelled(cancelRequested: boolean, processed: number, total: number): boolean {
  return cancelRequested && processed < total;
}
