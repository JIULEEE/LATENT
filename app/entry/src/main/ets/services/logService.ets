/**
 * 做什么：ArkTS 侧的增量日志，与引擎日志共用 `[ms] tag: detail` 格式。
 * 依赖谁：@kit.CoreFileKit。
 * 被谁用：EditorVM、S6Settings、engineService。
 */
import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const START = Date.now();

export class LogService {
  static append(path: string, tag: string, detail: string): void {
    const ms = Date.now() - START;
    const line = `[${ms}] ${tag}: ${detail}\n`;
    try {
      const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.APPEND);
      fs.writeSync(file.fd, line);
      fs.fsyncSync(file.fd);
      fs.closeSync(file);
    } catch (error) {
      // 日志永远不能成为主流程的失败点。
    }
    // v0.52.2：同一行再打一份到系统日志，自动化（hdc hilog）才能抓到 [EXPORT]/[share] 证据。
    hilog.info(0xA100, 'LatentLog', '%{public}s', line.trim());
  }

  static truncate(path: string): void {
    try {
      const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      fs.closeSync(file);
    } catch (error) {
      // ignore
    }
  }
}
