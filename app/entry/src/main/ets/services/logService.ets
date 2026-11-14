/**
 * 做什么：ArkTS 侧的增量日志，与引擎日志共用 `[ms] tag: detail` 格式。
 * 依赖谁：@kit.CoreFileKit。
 * 被谁用：EditorVM、S6Settings、engineService。
 *
 * ★ v0.54.0 性能审计 1.4：原实现每一行都 open + write + **fsync** + close，全在 UI 线程。
 *   EditorVM 里有 110 处调用，一次提交写 3–6 行，等于每次松手都要等 3–6 次闪存落盘。
 *   现在改成：行先进内存缓冲，满 FLUSH_LINES 行或 FLUSH_MS 毫秒批量写一次，**不 fsync**。
 *   - 进程被杀时最多丢最后不到 FLUSH_MS 的日志——日志是排查用的，不是数据，可以接受；
 *   - 读日志 / 清日志 / 进后台之前必须 `LogService.flushAll()`，否则读到的是缺尾巴的文件；
 *   - hilog 那一份仍然**同步**打，自动化抓 `[EXPORT]` / `[share]` 证据不受影响。
 */
import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const START = Date.now();
/** 攒多少行就写一次。 */
const FLUSH_LINES = 32;
/** 最久攒多少毫秒就写一次。 */
const FLUSH_MS = 500;

/** 每个日志文件一份缓冲（实际只有 latent.log 一个，但不假设）。 */
const pending: Map<string, string[]> = new Map<string, string[]>();
let flushTimer: number = -1;

function writeOut(path: string, lines: string[]): void {
  if (lines.length === 0) return;
  try {
    const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.APPEND);
    try {
      fs.writeSync(file.fd, lines.join(''));
    } finally {
      fs.closeSync(file);
    }
  } catch (error) {
    // 日志永远不能成为主流程的失败点。
  }
}

export class LogService {
  static append(path: string, tag: string, detail: string): void {
    const ms = Date.now() - START;
    const line = `[${ms}] ${tag}: ${detail}\n`;
    // v0.52.2：同一行再打一份到系统日志，自动化（hdc hilog）才能抓到 [EXPORT]/[share] 证据。
    hilog.info(0xA100, 'LatentLog', '%{public}s', line.trim());
    if (path.length === 0) return;
    let buf = pending.get(path);
    if (buf === undefined) {
      buf = [];
      pending.set(path, buf);
    }
    buf.push(line);
    if (buf.length >= FLUSH_LINES) {
      LogService.flush(path);
      return;
    }
    if (flushTimer < 0) {
      flushTimer = setTimeout(() => {
        flushTimer = -1;
        LogService.flushAll();
      }, FLUSH_MS);
    }
  }

  /** 把某个文件的缓冲立刻写盘（不 fsync）。 */
  static flush(path: string): void {
    const buf = pending.get(path);
    if (buf === undefined || buf.length === 0) return;
    pending.set(path, []);
    writeOut(path, buf);
  }

  /** 全部缓冲写盘：读日志、导出日志、清日志、进后台之前调用。 */
  static flushAll(): void {
    if (flushTimer >= 0) {
      clearTimeout(flushTimer);
      flushTimer = -1;
    }
    pending.forEach((buf: string[], path: string) => {
      if (buf.length > 0) {
        pending.set(path, []);
        writeOut(path, buf);
      }
    });
  }

  static truncate(path: string): void {
    // 先丢掉还没写的旧行：截断的意思就是「从这里重新开始」。
    pending.set(path, []);
    try {
      const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      fs.closeSync(file);
    } catch (error) {
      // ignore
    }
  }
}
