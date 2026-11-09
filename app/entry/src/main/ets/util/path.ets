/**
 * 做什么：校验沙箱/资源路径只含可打印 ASCII，避免引擎 ifstream 打不开。
 * 依赖谁：无。
 * 被谁用：resourceService、engineService、S6Settings、单元测试。
 */

export function isAsciiPath(path: string): boolean {
  if (path.length === 0) return false;
  for (let i = 0; i < path.length; i++) {
    const code = path.charCodeAt(i);
    if (code < 0x20 || code > 0x7e) return false;
  }
  return true;
}

export function isAsciiRelativePath(path: string): boolean {
  if (!isAsciiPath(path)) return false;
  return !path.startsWith('/') && !path.includes('..') && !path.includes('\\');
}
