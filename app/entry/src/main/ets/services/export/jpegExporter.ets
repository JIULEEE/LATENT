/**
 * 做什么：M3 JPEG 导出主流程——引擎渲染/模拟像素缩放 → 水印合成 → EXIF/ICC 打包 → 图库/staging/picker 落盘。
 * 依赖谁：@kit.AbilityKit、@kit.ImageKit、@kit.CoreFileKit、services/logService、services/watermark、
 *         services/saveDialog、services/export/{exportCommon,galleryAssets,jpegCodec}。
 * 被谁用：viewmodels/editorExportCoordinator、services/batchExport、pages/S1Home、services/exportService。
 */
import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { LogService } from '../logService';
import type { ExifMeta } from '../exifInject';
import { applyWatermark, loadWatermark } from '../watermark';
import { bindSaveDialogContext, saveToUserLocation, writeBytesToUri } from '../saveDialog';
import {
  ExportRequest,
  ExportResult,
  ExportSource,
  messageOf,
  timeStamp,
  uniquePath,
  unlinkQuietly
} from './exportCommon';
import { GalleryHand, abandonGalleryAsset, reserveGalleryAsset } from './galleryAssets';
import {
  buildExifMeta,
  getLastJpegInspect,
  iccForExport,
  packBytes,
  packToFd,
  pixelMapFromRgba,
  scalePixelMapToLongEdge,
  writeJpeg
} from './jpegCodec';

interface SavedFile {
  uri: string;
  path: string;
  name: string;
  bytes: number;
  via: string;
  /** 分享用 uri：优先图库 uri（接收方由系统临时授权），兜底 picker uri。 */
  shareUri: string;
  canceled: boolean;
}

/** writeFilesCopy 的产物。`name` = 最终文件名（重名时带 `_2` 序号，与 `path` 同步）。 */
interface FileCopy {
  path: string;
  name: string;
  bytes: number;
}

/** 文件名：`潜影_YYYYMMDD_HHmmssSSS_<filmId>_<w>x<h>.jpg`（设计文档 08 §3；v0.29.0 起用中文名）。
 *   v0.34.2 起时间戳带毫秒，避免同秒导出互相覆盖（FR-101）。 */
export function exportFileName(filmId: string, width: number, height: number): string {
  return `潜影_${timeStamp()}_${filmId}_${width}x${height}.jpg`;
}

/**
 * 全链导出。成功或失败都会删掉临时 `.rgba`（失败时路径已经写进日志），
 * 但**不会** `closeSession`：会话留到 M5 按裁决 A-2 处理。
 */
export async function exportJpeg(
  context: common.UIAbilityContext,
  request: ExportRequest,
  source: ExportSource,
  logPath: string,
  isCanceled?: () => boolean
): Promise<ExportResult> {
  const started = Date.now();
  bindSaveDialogContext(context);
  let rgbaPath = '';
  const temps: image.PixelMap[] = [];
  // fd 的生命周期在 saveJpeg 里；这个把子只用来告诉 catch「资产还没写就失败了」。
  const gallery: GalleryHand = { target: request.gallery, written: false };
  try {
    let width = source.width;
    let height = source.height;
    let pixelMap = source.pixelMap;
    // 只用于 EXIF 的 UserComment（渲染耗时）；模拟导出不走引擎，保持 0。
    let renderMs = 0;
    if (pixelMap === null) {
      if (source.render === null) throw new Error('没有可导出的像素');
      const pixels = await source.render();
      rgbaPath = pixels.rgbaPath;
      width = pixels.width;
      height = pixels.height;
      renderMs = pixels.elapsedMs;
      LogService.append(logPath, 'export',
        `render tier=${request.tier} ${width}x${height} engine_ms=${pixels.elapsedMs.toFixed(1)} ` +
        `wall_ms=${pixels.wallMs} reprint=${pixels.reprint} rgba=${rgbaPath}`);
      pixelMap = await pixelMapFromRgba(rgbaPath, width, height);
      temps.push(pixelMap);
      // 某些平台的 createPixelMap 会按缓冲区实际字节数决定尺寸；以像素图本身为准，
      // 否则 3400 档会按传入的 1600 误判成「无需缩小」而导出 5600 长边。
      const decoded = await pixelMap.getImageInfo();
      width = decoded.size.width;
      height = decoded.size.height;
    }
    if (pixelMap === null) throw new Error('没有可导出的像素');
    if (request.upscaleToLongEdge > Math.max(width, height)) {
      const upscaled = await scalePixelMapToLongEdge(pixelMap, request.upscaleToLongEdge);
      temps.push(upscaled);
      pixelMap = upscaled;
      const info = await upscaled.getImageInfo();
      width = info.size.width;
      height = info.size.height;
      LogService.append(logPath, 'export',
        `mock upscale ${source.width}x${source.height} → ${width}x${height}`);
    }
    const fitLong = request.fitLongEdge ?? 0;
    if (fitLong > 0 && Math.max(width, height) > fitLong) {
      const fitted = await scalePixelMapToLongEdge(pixelMap, fitLong);
      temps.push(fitted);
      pixelMap = fitted;
      const info = await fitted.getImageInfo();
      width = info.size.width;
      height = info.size.height;
      LogService.append(logPath, 'export', `fit long edge ${fitLong} → ${width}x${height}`);
    }

    const name = request.fileName !== undefined && request.fileName.length > 0
      ? request.fileName : exportFileName(source.filmId, width, height);
    // 水印是像素层操作：必须在编码前做，且改的是副本（原图/预览不受影响）。
    const watermark = loadWatermark(context);
    if (watermark.enabled) {
      const stamped = await applyWatermark(pixelMap, watermark);
      if (stamped !== pixelMap) {
        temps.push(stamped);
        pixelMap = stamped;
      }
      LogService.append(logPath, 'export',
        `watermark text=${watermark.text} pos=${watermark.position} size=${watermark.size}` +
        ` opacity=${watermark.opacity}`);
    }
    const exif = await buildExifMeta(source, request, width, height, renderMs, logPath);
    // v0.56.6 导出取消：渲染已经完成、还没进相册/picker——用户按了「取消」就作废这次导出。
    // abandonGalleryAsset 会关 fd 并尝试立即删除；删不掉才写入 pending 清单，
    // 等下一次 SaveButton 临时授权窗口补删（cleanupPendingAssets 只处理这份清单）。
    if (isCanceled !== undefined && isCanceled()) {
      if (gallery.target !== null) {
        await abandonGalleryAsset(context, gallery.target, logPath);
        gallery.target = null;
      }
      LogService.append(logPath, 'export', 'jpeg canceled before save');
      return {
        ok: true, uri: '', path: '', name: '', via: 'canceled', shareUri: '',
        bytes: 0, width: width, height: height, ms: Date.now() - started, canceled: true
      };
    }
    const saved = await saveJpeg(context, pixelMap, name, request, gallery, logPath, exif);
    const inspected = getLastJpegInspect();
    LogService.append(logPath, 'export',
      `save via=${saved.via} name=${saved.name} bytes=${saved.bytes}` +
      ` sub=${inspected !== null ? inspected.sampling : '?'}` +
      `${saved.uri.length > 0 ? ` uri=${saved.uri}` : ''}` +
      `${saved.path.length > 0 ? ` path=${saved.path}` : ''}`);
    return {
      ok: true,
      uri: saved.uri,
      path: saved.path,
      name: saved.name,
      via: saved.via,
      shareUri: saved.shareUri,
      bytes: saved.bytes,
      width: width,
      height: height,
      ms: Date.now() - started,
      canceled: saved.canceled
    };
  } catch (error) {
    const message = messageOf(error);
    // 授权拿到了但渲染/编码失败：图库里已经有一个空条目，能删就删。
    if (gallery.target !== null && !gallery.written) {
      await abandonGalleryAsset(context, gallery.target, logPath);
      gallery.target = null;
    }
    LogService.append(logPath, 'export',
      `FAILED tier=${request.tier} ms=${Date.now() - started}` +
      `${rgbaPath.length > 0 ? ` rgba_kept=${rgbaPath}` : ''} error=${message}`);
    return {
      ok: false,
      uri: '',
      path: '',
      name: '',
      via: '',
      shareUri: '',
      bytes: 0,
      width: 0,
      height: 0,
      ms: Date.now() - started,
      error: message
    };
  } finally {
    // 临时像素文件不再需要：成功失败都删；真正的产物已经落成 JPG。
    unlinkQuietly(rgbaPath);
    for (const temp of temps) {
      try {
        temp.release();
      } catch (error) {
        // ignore
      }
    }
  }
}

/**
 * 首页「保存到图库」：把项目目录里的 `preview.jpg` 写进相册。
 * 复用 `reserveGalleryAsset`（点击回调里建资产拿 fd）+ `packToFd`（按 fd 写字节），
 * 所以同样不需要 `WRITE_IMAGEVIDEO` 权限。
 * 返回空串 = 成功，否则是给 UI 的错误文案。
 */
export async function saveImageFileToGallery(
  context: common.UIAbilityContext,
  srcPath: string,
  title: string,
  logPath: string
): Promise<string> {
  const target = await reserveGalleryAsset(context, title, logPath);
  if (target === null) return '无法访问相册';
  let source: image.ImageSource | null = null;
  let pixelMap: image.PixelMap | null = null;
  const packer = image.createImagePacker();
  let handed = false;
  try {
    source = image.createImageSource(srcPath);
    pixelMap = await source.createPixelMap();
    // 相册归档这条路不带 EXIF（相机胶卷里那一份由 saveJpeg 写），但 4:4:4 仍然要吃。
    const bytes = await packToFd(packer, pixelMap, target.fd, { format: 'image/jpeg', quality: 95 },
      iccForExport(context), null, logPath);
    handed = true;
    LogService.append(logPath, 'export', `gallery copy src=${srcPath} bytes=${bytes}`);
    return '';
  } catch (error) {
    LogService.append(logPath, 'export', `gallery copy FAILED src=${srcPath} error=${messageOf(error)}`);
    // abandon 自己会关 fd 并尽力删掉空资产，这里不能再关一次。
    await abandonGalleryAsset(context, target, logPath);
    return messageOf(error);
  } finally {
    if (handed) {
      try {
        fs.closeSync(target.fd);
      } catch (error) {
        // 已经关了
      }
    }
    if (pixelMap !== null) {
      try {
        pixelMap.release();
      } catch (error) {
        // 已经释放
      }
    }
    if (source !== null) {
      try {
        await source.release();
      } catch (error) {
        // 已经释放
      }
    }
    await packer.release();
  }
}

/**
 * 主路径写图库（`gallery.target` 已带 fd）；授权不可用时交给系统保存选择器。
 * `keepFileCopy` 打开时，图库成功后再落一份副本，QA 用 `hdc file recv` 取回。
 */
async function saveJpeg(
  context: common.UIAbilityContext,
  pixelMap: image.PixelMap,
  name: string,
  request: ExportRequest,
  gallery: GalleryHand,
  logPath: string,
  exif: ExifMeta | null
): Promise<SavedFile> {
  const packer = image.createImagePacker();
  const options: image.PackingOption = { format: 'image/jpeg', quality: request.quality };
  try {
    if (gallery.target !== null) {
      const target = gallery.target;
      let bytes = 0;
      try {
        bytes = await packToFd(packer, pixelMap, target.fd, options,
          iccForExport(context, request.inputSpace), exif, logPath);
        gallery.written = true;
      } catch (error) {
        // fd 即将在 finally 里关掉：把 -1 留给 abandon，避免重复 close 一个已被复用的 fd。
        gallery.target = { uri: target.uri, fd: -1 };
        // arkts-limited-throw：只能抛 Error，包装一层保留原文与 code。
        throw new Error(messageOf(error));
      } finally {
        // fd 用完就关；失败时 catch 里会走 abandon（只剩删条目）。
        try {
          fs.closeSync(target.fd);
        } catch (error) {
          // 已经关了
        }
      }
      gallery.target = null;
      // 分享永远用图库 uri：相册条目还在时系统按需给接收方临时读权限。
      LogService.append(logPath, 'export', `share-ready uri=${target.uri}`);
      if (request.keepFileCopy) {
        const copy = await writeFilesCopy(context, packer, pixelMap, name, options,
          request.inputSpace, exif, logPath);
        return {
          uri: target.uri,
          path: copy.path,
          name: copy.name,
          bytes: bytes,
          via: 'gallery+file',
          shareUri: target.uri,
          canceled: false
        };
      }
      return {
        uri: target.uri,
        path: '',
        name: name,
        bytes: bytes,
        via: 'gallery',
        shareUri: target.uri,
        canceled: false
      };
    }

    // 批量队列：只写应用内 staging，由队列统一一次 picker 落到用户位置。
    if (request.stagingOnly === true) {
      const copy = await writeFilesCopy(context, packer, pixelMap, name, options,
        request.inputSpace, exif, logPath, request.stagingDir);
      return {
        uri: '',
        path: copy.path,
        name: copy.name,
        bytes: copy.bytes,
        via: 'staging',
        shareUri: fileUri.getUriFromPath(copy.path),
        canceled: false
      };
    }

    // 图库不可用（授权失败/模拟器）：必须让用户自己选保存位置，不能偷偷写沙箱。
    LogService.append(logPath, 'export', 'gallery unavailable → picker');
    const bytes = await packBytes(packer, pixelMap, options,
      iccForExport(context, request.inputSpace), exif, logPath);
    let picked = '';
    const outcome = await saveToUserLocation(name, 'image/jpeg', async (uri: string): Promise<void> => {
      picked = uri;
      // m15：只交本视图的字节，`bytes.buffer` 可能含别处的 offset/length。
      writeBytesToUri(uri,
        bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer);
    }, logPath);
    if (outcome === 'canceled') {
      return {
        uri: '',
        path: '',
        name: name,
        bytes: 0,
        via: 'canceled',
        shareUri: '',
        canceled: true
      };
    }
    if (outcome === 'failed') throw new Error('保存到所选位置失败');
    LogService.append(logPath, 'export', `share-ready uri=${picked}`);
    return {
      uri: picked,
      path: '',
      name: name,
      bytes: bytes.length,
      via: 'picker',
      shareUri: picked,
      canceled: false
    };
  } finally {
    await packer.release();
  }
}

/** 编码进应用内 staging，返回路径与字节数。批量队列随后会把它复制到用户选定 uri。 */
async function writeFilesCopy(
  context: common.UIAbilityContext,
  packer: image.ImagePacker,
  pixelMap: image.PixelMap,
  name: string,
  options: image.PackingOption,
  inputSpace: string | undefined,
  exif: ExifMeta | null,
  logPath: string,
  stagingDir?: string
): Promise<FileCopy> {
  const dir = stagingDir !== undefined && stagingDir.length > 0
    ? stagingDir : `${context.filesDir}/staging`;
  try {
    fs.mkdirSync(dir, true);
  } catch (error) {
    // 目录已存在
  }
  const path = uniquePath(`${dir}/${name}`);
  const bytes = await writeJpeg(packer, pixelMap, path, options,
    iccForExport(context, inputSpace), exif, logPath);
  return { path: path, name: path.substring(dir.length + 1), bytes: bytes };
}
