/**
 * 做什么：把引擎/运行日志与「上次未完成的异常日志」导出到用户选的位置。
 * 依赖谁：@kit.CoreFileKit（fileIo/picker）、services/engineService（exportLog）、
 *         services/storageService（isCrashLogName）、model/frameStore（getLogPath）。
 * 被谁用：pages/AboutDetailPage（「高级与诊断」小节的「导出日志 / 导出异常日志」两行）。
 *
 * ★ 为什么从 S6Settings 搬到独立 service（v0.30.0）：这两行的入口跟着「关于」一起进了
 *   二级页，设置页不再需要那段 100 行的 fd 复制逻辑；留在页面里就是一份没人调的副本。
 */
import { LogService } from './logService';
import { common } from '@kit.AbilityKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { exportLog } from './engineService';
import { isCrashLogName } from './storageService';
import { FrameStore } from '../model/frameStore';

function fileSize(path: string): number {
  try {
    return fs.statSync(path).size;
  } catch (error) {
    return 0;
  }
}

/**
 * 找最新一份没有 `DONE` 结尾的日志（闪退残留）。
 * 候选口径只有 `storageService.isCrashLogName()` 一份：两份口径不一致时
 * 设置页与存储页的「崩溃日志」数字会对不上。
 */
export function findCrashLog(filesDir: string): string {
  const candidates: string[] = [];
  try {
    for (const name of fs.listFileSync(filesDir)) {
      if (isCrashLogName(name)) candidates.push(`${filesDir}/${name}`);
    }
  } catch (error) {
    return '';
  }
  candidates.sort();
  candidates.reverse();
  for (const path of candidates) {
    try {
      const text = fs.readTextSync(path);
      if (!text.includes('\nDONE\n') && !text.endsWith('DONE\n')) return path;
    } catch (error) {
      // 读不动的候选跳过，不能因为一份坏日志让按钮整体不可用。
    }
  }
  return '';
}

/** 按 fd 把 srcPath 的字节写进 picker 返回的 URI，返回实际写入字节。 */
function copyToUri(srcPath: string, destUri: string): number {
  const size = fileSize(srcPath);
  if (size <= 0) return 0;
  const buffer = new ArrayBuffer(size);
  const src = fs.openSync(srcPath, fs.OpenMode.READ_ONLY);
  try {
    fs.readSync(src.fd, buffer);
  } finally {
    fs.closeSync(src);
  }
  const dest = fs.openSync(destUri, fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
  try {
    let written = 0;
    while (written < size) {
      const chunk = fs.writeSync(dest.fd, buffer, { offset: written, length: size - written });
      if (chunk <= 0) break;
      written += chunk;
    }
    return written;
  } finally {
    fs.closeSync(dest);
  }
}

/** 选择器 + 按 fd 写出，两份日志共用。返回给页面显示的一行状态。 */
async function writeToPicker(context: common.UIAbilityContext, tempPath: string,
  fileName: string): Promise<string> {
  if (fileSize(tempPath) <= 0) return '日志为空（应用可能没走到写日志那一步）';
  try {
    const documentPicker = new picker.DocumentViewPicker(context);
    const options = new picker.DocumentSaveOptions();
    options.newFileNames = [fileName];
    const uris = await documentPicker.save(options);
    if (uris.length === 0) return '已取消';
    // 选择器给的是 URI，`copyFileSync` 不认（会报 No such file or directory /
    // 落一个 0 字节文件），必须按 fd 把字节写进去。
    const written = copyToUri(tempPath, uris[0]);
    if (written <= 0) return '日志为空（应用可能没走到写日志那一步）';
    const kb = Math.max(1, Math.round(written / 1024));
    return `已导出 ${kb} KB · ${uris[0]}`;
  } catch (error) {
    return error instanceof Error ? error.message : '导出失败';
  }
}

/**
 * 导出引擎日志。
 *
 * `exportLog` 在引擎侧日志尚未产生时会返回 0（写了 0 字节的文件），旧代码把它
 * 当成成功，于是导出了 0 KB。现在以文件大小为准，并且两份日志（NAPI 摘的引擎日志
 * 与 ArkTS 自己写的 latent.log）取信息量更大的那一份。
 */
export async function saveEngineLog(context: common.UIAbilityContext): Promise<string> {
  const logPath = FrameStore.getLogPath() || `${context.filesDir}/latent.log`;
  const tempPath = `${context.cacheDir}/latent-export.log`;
  // v0.54.0：LogService 改为内存缓冲批量写，导出前必须先写盘，否则拿到的是缺尾巴的文件。
  LogService.flushAll();
  try {
    let napiSize = -1;
    try {
      napiSize = exportLog(tempPath);
    } catch (error) {
      napiSize = -1;
    }
    let tempSize = fileSize(tempPath);
    const appSize = fileSize(logPath);
    // 两份都非空时简单取大的：合并分段对排查价值有限，不值得多一段解析代码。
    const preferApp = napiSize <= 0 || tempSize === 0 || appSize > tempSize;
    if (preferApp && appSize > 0) {
      try {
        fs.copyFileSync(logPath, tempPath);
        tempSize = fileSize(tempPath);
      } catch (error) {
        // 复制失败就保留 NAPI 的那份（可能为空）。
        tempSize = fileSize(tempPath);
      }
    }
    if (tempSize <= 0) return '日志为空（应用可能没走到写日志那一步）';
    return await writeToPicker(context, tempPath, 'latent.log');
  } finally {
    try {
      fs.unlinkSync(tempPath);
    } catch (error) {
      // 临时文件可能不存在
    }
  }
}

/** 导出异常日志：把找到的那份未完成日志写到用户选的位置。 */
export async function saveCrashLog(context: common.UIAbilityContext, crashPath: string): Promise<string> {
  if (crashPath.length === 0) return '没有异常日志';
  const tempPath = `${context.cacheDir}/latent-crash.log`;
  try {
    fs.copyFileSync(crashPath, tempPath);
    return await writeToPicker(context, tempPath, 'latent-crash.log');
  } catch (error) {
    return error instanceof Error ? error.message : '导出失败';
  } finally {
    try {
      fs.unlinkSync(tempPath);
    } catch (error) {
      // 临时文件可能不存在
    }
  }
}
