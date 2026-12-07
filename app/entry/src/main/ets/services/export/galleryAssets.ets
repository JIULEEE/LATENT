/**
 * 做什么：图库资产预留、fd 关闭、取消/失败清理及 DI TIFF 相册拷贝。
 * 依赖谁：@kit.AbilityKit、@kit.CoreFileKit、@kit.MediaLibraryKit、services/logService、
 *         services/debugService、services/export/exportCommon。
 * 被谁用：services/export/{jpegExporter,tiffDngExporter}、services/exportService。
 *
 * 落地（R-01）：主路径是图库。`SaveButton` 的点击给一次性临时授权，所以
 * `reserveGalleryAsset()` 必须**在点击回调里立刻**建资产并打开 fd（几十毫秒），
 * 之后慢的渲染才发生，最后把字节写进这个 fd——不弹文件选择框、不申请
 * `WRITE_IMAGEVIDEO`、不用去设置里开权限。
 */
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { LogService } from '../logService';
import { loadPendingAssets, savePendingAssets } from '../debugService';
import {
  GalleryTarget,
  errnoOf,
  exportLogError,
  exportLogInfo,
  galleryFailReason,
  messageOf,
  srcBytesOf,
  timeStamp
} from './exportCommon';

export type { GalleryTarget };

/** saveJpeg 内部用的 fd 把子：`written` 告诉 catch 该不该删掉已建的空资产。 */
export interface GalleryHand {
  target: GalleryTarget | null;
  written: boolean;
}

/** 相册保存的结果。`detail` 失败时是 `code=<errno> <原文>`，进 toast 也进日志。 */
export interface GallerySave {
  ok: boolean;
  uri: string;
  detail: string;
}

/**
 * 图库资产标题：渲染前就要定名（`createAsset` 需要 title），那时还不知道最终尺寸，
 * 所以不带 `WxH`。相册里显示的是它。
 */
export function galleryAssetTitle(filmId: string): string {
  return `潜影_${timeStamp()}_${filmId}`;
}

/**
 * 建图库资产并立刻打开 fd。**只能在 `SaveButton` 的 onClick 里调用**：临时授权
 * 只覆盖那一小段时间，慢的渲染必须放到拿到 fd 之后。
 * 失败返回 null（调用方退回 filesDir 兜底），错误码写进日志。
 */
export async function reserveGalleryAsset(
  context: common.UIAbilityContext,
  title: string,
  logPath: string
): Promise<GalleryTarget | null> {
  try {
    const helper = photoAccessHelper.getPhotoAccessHelper(context);
    const options: photoAccessHelper.CreateOptions = { title: title };
    const uri = await helper.createAsset(photoAccessHelper.PhotoType.IMAGE, 'jpg', options);
    const file = await fs.open(uri, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE);
    LogService.append(logPath, 'export', `gallery reserve uri=${uri} title=${title}`);
    return { uri: uri, fd: file.fd };
  } catch (error) {
    LogService.append(logPath, 'export', `gallery reserve FAILED title=${title} error=${messageOf(error)}`);
    return null;
  }
}

/**
 * 补删上次没删掉的空条目。**必须在拿到图库临时授权的瞬间调用**（SaveButton 的点击回调里），
 * 否则和当初失败时一样删不掉。删不掉的继续留在清单里。
 */
export async function cleanupPendingAssets(
  context: common.UIAbilityContext,
  logPath: string
): Promise<void> {
  const pending = loadPendingAssets(context);
  if (pending.length === 0) return;
  const left: string[] = [];
  for (const uri of pending) {
    try {
      await photoAccessHelper.MediaAssetChangeRequest.deleteAssets(context, [uri]);
      LogService.append(logPath, 'export', `gallery cleanup uri=${uri} deleted=1`);
    } catch (error) {
      left.push(uri);
      LogService.append(logPath, 'export',
        `gallery cleanup uri=${uri} deleted=0 error=${messageOf(error)}`);
    }
  }
  savePendingAssets(context, left);
  LogService.append(logPath, 'export',
    `gallery cleanup done tried=${pending.length} left=${left.length}`);
}

/**
 * 只关 fd、不碰图库条目 —— 给「还没走到 saveJpeg 就早早返回」的路径用（2026-11-04 审查发现）。
 * `saveJpeg` 内部的失败路径仍走 `abandonGalleryAsset`（那次还会尝试删条目）。
 */
export function closeGalleryTarget(target: GalleryTarget | null): void {
  if (target === null || target.fd < 0) return;
  try {
    fs.closeSync(target.fd);
    target.fd = -1;
  } catch (error) {
    // 已经关过了
  }
}

/**
 * 渲染/编码失败时收拾已经建出来的空资产：先关 fd，再尽力删掉图库条目。
 * 删除同样受权限约束，删不掉就只留日志——宁可留一个 0 字节条目，也不要谎报成功。
 */
export async function abandonGalleryAsset(
  context: common.UIAbilityContext,
  target: GalleryTarget,
  logPath: string
): Promise<void> {
  try {
    if (target.fd >= 0) fs.closeSync(target.fd);
  } catch (error) {
    // fd 可能已经关过了
  }
  try {
    // PhotoAccessHelper#deleteAssets 已废弃，改用 MediaAssetChangeRequest 静态方法。
    await photoAccessHelper.MediaAssetChangeRequest.deleteAssets(context, [target.uri]);
    LogService.append(logPath, 'export', `gallery abort uri=${target.uri} deleted=1`);
  } catch (error) {
    // 授权窗口已过 → 删不掉。记进清单，等下一次 SaveButton 点击（有新的临时授权）再补删。
    const pending = loadPendingAssets(context);
    pending.push(target.uri);
    savePendingAssets(context, pending);
    LogService.append(logPath, 'export',
      `gallery abort uri=${target.uri} deleted=0 queued=1 error=${messageOf(error)}`);
  }
}

/** 拷贝块大小：16bit 全幅 TIFF 有几十 MB，整块读会把 ArkTS 堆顶爆。 */
const COPY_CHUNK = 1 << 20;

/** 分块拷贝 fd→fd，返回实际字节数。`fs.copyFile` 不接受图库 uri，只能自己搬。
 *
 * 不带 `offset`：`readSync`/`writeSync` 自己推进文件位置，带上「基于起始位置的偏移」
 * 反而会把第二块写到错误的文件位置（`ReadOptions.offset` 是**文件**偏移，不是 buffer 偏移）。
 */
function copyChunks(srcFd: number, dstFd: number): number {
  const buf = new ArrayBuffer(COPY_CHUNK);
  let total = 0;
  while (true) {
    const read = fs.readSync(srcFd, buf);
    if (read <= 0) break;
    const wrote = fs.writeSync(dstFd, buf, { length: read });
    if (wrote !== read) {
      throw new Error(`short write ${wrote}/${read} at ${total}`);
    }
    total += read;
  }
  return total;
}

/**
 * 把 staged TIFF 存进相册（`PhotoType.IMAGE` + 扩展名 `tif`）。
 *
 * 失败**不抛**：返回 `ok=false` + 原文，由调用方回退到 filesDir。TIFF 在部分机型上
 * 会被相册拒识（MIME 不在白名单 / 临时授权范围外），那属于预期分支而不是异常。
 * 失败时自己调用 `abandonGalleryAsset` 收拾刚建出来的空条目。
 */
export async function saveDiTiffToGallery(
  context: common.UIAbilityContext,
  srcPath: string,
  title: string,
  logPath: string
): Promise<GallerySave> {
  let uri = '';
  try {
    const helper = photoAccessHelper.getPhotoAccessHelper(context);
    const options: photoAccessHelper.CreateOptions = { title: title };
    uri = await helper.createAsset(photoAccessHelper.PhotoType.IMAGE, 'tif', options);
    exportLogInfo(logPath, `DI gallery createAsset uri=${uri} title=${title}`);
    const source = fs.openSync(srcPath, fs.OpenMode.READ_ONLY);
    let copied = 0;
    try {
      const target = fs.openSync(uri, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      try {
        copied = copyChunks(source.fd, target.fd);
      } finally {
        fs.closeSync(target);
      }
    } finally {
      fs.closeSync(source);
    }
    const expected = fs.statSync(srcPath).size;
    if (copied !== expected) {
      throw new Error(`short copy ${copied}/${expected}`);
    }
    exportLogInfo(logPath, `DI gallery OK uri=${uri} bytes=${copied}`);
    return { ok: true, uri: uri, detail: '' };
  } catch (error) {
    const code = errnoOf(error);
    const detail = `${galleryFailReason(code)} code=${code} ${messageOf(error)}`;
    exportLogError(logPath,
      `DI gallery FAILED uri=${uri.length > 0 ? uri : '<none>'} ${detail} src=${srcPath} ` +
      `srcBytes=${srcBytesOf(srcPath)}`);
    // 建出来了却写不进去的条目要删掉：相册里留一张 0 字节 TIFF 比没有更糟。
    if (uri.length > 0) {
      const hand: GalleryTarget = { uri: uri, fd: -1 };
      await abandonGalleryAsset(context, hand, logPath);
    }
    return { ok: false, uri: '', detail: detail };
  }
}
