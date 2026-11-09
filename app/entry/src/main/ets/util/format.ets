/**
 * 做什么：把毫秒、字节、EV 格式化为界面上的一行读数。
 * 依赖谁：无。
 * 被谁用：S2Editor、S6Settings、单元测试。
 */

export function formatMs(ms: number): string {
  if (!Number.isFinite(ms) || ms < 0) return '-- ms';
  if (ms < 1000) return `${Math.round(ms)} ms`;
  return `${(ms / 1000).toFixed(1)} s`;
}

export function formatBytes(bytes: number): string {
  if (!Number.isFinite(bytes) || bytes < 0) return '-- MB';
  const mb = bytes / (1024 * 1024);
  if (mb >= 1024) return `${(mb / 1024).toFixed(1)} GB`;
  return `${Math.round(mb)} MB`;
}

export function formatEv(ev: number): string {
  if (!Number.isFinite(ev)) return '-- EV';
  const sign = ev >= 0 ? '+' : '';
  return `${sign}${ev.toFixed(2)} EV`;
}

export function formatDimension(width: number, height: number): string {
  return `${width}×${height}`;
}
