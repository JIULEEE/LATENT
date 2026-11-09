/**
 * 做什么：**非图库导出**的统一下载出口——调官方 `DocumentViewPicker.save` 让用户自己选目录，
 *         再把字节写进用户选定的 uri。
 * 依赖谁：@kit.CoreFileKit（fileIo/picker）、services/logService、model/saveOutcome。
 * 被谁用：services/exportService（16bit TIFF / .cube / JPEG 图库不可用时）、
 *         services/batchExport（一次 picker 拿 N 个 uri）、services/cardService（参数卡兜底）。
 *
 * ★ 华为审核 2026-11-09：凡是不进图库的导出，都必须由用户选择保存位置。
 *   本模块是唯一出口；**取消就是取消**，绝不再偷偷写回 `filesDir`。
 * ★ picker 抛异常与返回空数组都按「用户取消」处理（不同机型行为不一致，规范如此）。
 */
import { common } from '@kit.AbilityKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { LogService } from './logService';
import { SaveOutcome, decideManySaveOutcome, decideSaveOutcome } from '../model/saveOutcome';

const DOMAIN = 0xA100;
const TAG = 'LatentExport';
/** 拷贝块大小：TIFF/JPEG 可能几十 MB，整块读会顶爆 ArkTS 堆。 */
const COPY_CHUNK = 1 << 20;

let dialogContext: common.UIAbilityContext | null = null;

/** EditorVM.boot / BatchExporter 构造时调用一次，给 picker 提供 UIAbilityContext。 */
export function bindSaveDialogContext(context: common.UIAbilityContext): void {
  dialogContext = context;
}

function messageOf(error: Error): string {
  return error instanceof Error ? error.message : `${error}`;
}

function log(logPath: string, detail: string): void {
  if (logPath.length > 0) LogService.append(logPath, 'export', detail);
  if (hilog.isLoggable(DOMAIN, TAG, hilog.LogLevel.INFO)) {
    hilog.info(DOMAIN, TAG, '%{public}s', detail);
  }
}

/** `fileSuffixChoices` 的格式是 `描述|.后缀,.后缀`；按 MIME + 文件名后缀给一组。 */
function suffixChoices(mime: string, fileName: string): string[] {
  const dot = fileName.lastIndexOf('.');
  const ext = dot >= 0 ? fileName.substring(dot).toLowerCase() : '';
  if (mime === 'image/tiff' || ext === '.tif' || ext === '.tiff') {
    return ['TIFF 图像|.tif,.tiff'];
  }
  if (mime === 'image/jpeg' || ext === '.jpg' || ext === '.jpeg') {
    return ['JPEG 图像|.jpg,.jpeg'];
  }
  if (mime === 'text/plain' || ext === '.cube') {
    return ['3D LUT|.cube'];
  }
  if (ext.length > 0) return [`文件|${ext}`];
  return [];
}

/**
 * 一次 picker 拿 N 个 uri；取消返回 null。
 * 批量导出必须**只弹一次**：逐张弹会让用户点 N 次，且中途取消无法整批回滚。
 */
export async function requestSaveUris(fileNames: string[], mime: string,
  logPath: string = ''): Promise<string[] | null> {
  const context = dialogContext;
  if (context === null) {
    log(logPath, 'export: picker failed reason=context');
    return null;
  }
  if (fileNames.length === 0) return null;
  try {
    const options = new picker.DocumentSaveOptions();
    options.newFileNames = fileNames;
    const choices = suffixChoices(mime, fileNames[0]);
    if (choices.length > 0) options.fileSuffixChoices = choices;
    const documentPicker = new picker.DocumentViewPicker(context);
    const uris = await documentPicker.save(options);
    if (decideSaveOutcome(uris) === 'canceled') {
      log(logPath, 'export: picker canceled');
      return null;
    }
    log(logPath, `export: picker uri=${uris.join(',')}`);
    return uris;
  } catch (error) {
    // 规范：picker 抛异常也按取消处理，不退回沙箱。
    log(logPath, `export: picker canceled error=${messageOf(error)}`);
    return null;
  }
}

/** 打开用户选定的 uri 校验可写（CREATE 允许新建），随后关闭，交给 writer 真正写字节。 */
async function writePicked(uri: string, writer: (uri: string) => Promise<void>,
  logPath: string): Promise<SaveOutcome> {
  try {
    const target = fs.openSync(uri, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    fs.closeSync(target);
  } catch (error) {
    log(logPath, `export: picker open failed uri=${uri} error=${messageOf(error)}`);
    return 'failed';
  }
  try {
    await writer(uri);
    log(logPath, `export: picker saved uri=${uri}`);
    return 'saved';
  } catch (error) {
    log(logPath, `export: picker write failed uri=${uri} error=${messageOf(error)}`);
    return 'failed';
  }
}

/**
 * 单文件保存：picker → writer(uri) → 关闭。
 * 返回 `canceled` 时调用方**不得**回退到应用沙箱。
 */
export async function saveToUserLocation(fileName: string, mime: string,
  writer: (uri: string) => Promise<void>, logPath: string = ''): Promise<SaveOutcome> {
  const uris = await requestSaveUris([fileName], mime, logPath);
  if (uris === null) return 'canceled';
  return await writePicked(uris[0], writer, logPath);
}

/** 多文件保存的返回：`outcome` 三态 + 用户选定的 uri 列表（取消为空）。 */
export interface ManySaveResult {
  outcome: SaveOutcome;
  uris: string[];
}

/** 多文件一次 picker；逐张写。任意一张写失败即 `failed`（已写的文件保留）。 */
export async function saveManyToUserLocation(fileNames: string[], mime: string,
  writers: Array<(uri: string) => Promise<void>>, logPath: string = ''): Promise<ManySaveResult> {
  const uris = await requestSaveUris(fileNames, mime, logPath);
  if (uris === null) return { outcome: 'canceled', uris: [] };
  const verdict = decideManySaveOutcome(uris, fileNames.length);
  if (verdict !== 'saved') {
    log(logPath, `export: picker returned ${uris.length}/${fileNames.length} uris`);
    return { outcome: 'failed', uris: uris };
  }
  for (let i = 0; i < uris.length; i++) {
    const result = await writePicked(uris[i], writers[i], logPath);
    if (result !== 'saved') {
      return { outcome: result, uris: uris };
    }
  }
  return { outcome: 'saved', uris: uris };
}

/** 把内存字节写进 picker uri。`bytes` 必须是独立 ArrayBuffer（不要带 offset 的视图）。 */
export function writeBytesToUri(uri: string, bytes: ArrayBuffer): void {
  const target = fs.openSync(uri, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
  try {
    let written = 0;
    while (written < bytes.byteLength) {
      const chunk = fs.writeSync(target.fd, bytes, { offset: written, length: bytes.byteLength - written });
      if (chunk <= 0) break;
      written += chunk;
    }
    if (written !== bytes.byteLength) {
      throw new Error(`short write ${written}/${bytes.byteLength}`);
    }
  } finally {
    fs.closeSync(target);
  }
}

/**
 * 分块把应用内 staging 文件复制到 picker uri，返回字节数。
 * `copyFileSync` 不认图库/文档 uri（会报 No such file or directory），只能按 fd 搬。
 */
export function copyFileToUri(srcPath: string, destUri: string): number {
  const source = fs.openSync(srcPath, fs.OpenMode.READ_ONLY);
  let target: fs.File | null = null;
  try {
    target = fs.openSync(destUri, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    const buf = new ArrayBuffer(COPY_CHUNK);
    let total = 0;
    while (true) {
      const read = fs.readSync(source.fd, buf);
      if (read <= 0) break;
      const wrote = fs.writeSync(target.fd, buf, { length: read });
      if (wrote !== read) {
        throw new Error(`short copy ${wrote}/${read} at ${total}`);
      }
      total += wrote;
    }
    return total;
  } finally {
    if (target !== null) fs.closeSync(target);
    fs.closeSync(source);
  }
}
