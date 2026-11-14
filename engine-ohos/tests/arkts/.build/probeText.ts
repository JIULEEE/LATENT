/**
 * 做什么：诊断页「复制全部」里的「自检」段落文本（v0.54.0 / 卡片 #5）。
 * 依赖谁：无（纯字符串，不 import 任何 @kit，也没有装饰器）。
 * 被谁用：pages/DiagnosticsPage.ets#fullText()。
 * 为什么单独一个文件：原先 fullText() 只拼了 图片/会话/渲染/环境/capabilities/audit 六段，
 *         没有自检段，用户点「复制全部」发回来的文本里看不到探针失败原因，只能再去导日志。
 *         抽成纯函数后 Node 单测（engine-ohos/tests/arkts/probeText.test.mjs）能直接盯住。
 */

/**
 * 自检段落：`--- 自检 ---` 标题、汇总行、链路级异常、14 行逐项结果。
 *
 * - `rows` 每项已是 `PASS · name · detail` / `FAIL · name · detail` / `… 运行中`；
 *   这里只加 `stage N` 前缀，与页面上的显示一致，不改写原文（错误原文必须原样带出去）。
 * - 没跑过（rows 为空且无异常）也要写一行「未运行」，否则读的人分不清「没跑」和「漏拼」。
 */
export function probeSection(rows: string[], summary: string, chainError: string,
  running: boolean): string[] {
  const out: string[] = ['--- 自检 ---'];
  if (rows.length === 0 && chainError.length === 0) {
    out.push('未运行');
    return out;
  }
  if (running) out.push('状态：运行中（结果不完整）');
  if (summary.length > 0) out.push(summary);
  if (chainError.length > 0) out.push(`自检链路异常：${chainError}`);
  for (let i = 0; i < rows.length; i++) {
    const row = rows[i] ?? '';
    out.push(`stage ${i + 1}  ${row.length > 0 ? row : '（空）'}`);
  }
  return out;
}
