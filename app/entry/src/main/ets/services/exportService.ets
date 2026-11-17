/**
 * 做什么：M3 导出链——引擎渲染一档 → 裸 RGBA8 文件 → PixelMap → JPEG → 图库。
 * 依赖谁：@kit.ImageKit、@kit.CoreFileKit、@kit.MediaLibraryKit、services/logService。
 * 被谁用：viewmodels/EditorVM.exportJpeg。
 *
 * 色彩：会话参数里 input/output 都是 sRGB，`<logPath>.rgba` 里是 CCTF 编码后的
 * 8bit sRGB，**直接打包 JPEG**，这里绝不做二次色彩转换。
 * `ImagePacker` 的 `PackingOption` 没有 ICC 字段，所以编码后要往 JPEG 里写 APP2
 * `ICC_PROFILE` 段：原生编码器直接在段链里写；回落系统编码器时由 `model/iccInject`
 * 补。profile 按工作色域选（sRGB / Display P3），没有真 profile 的色域宁可不带
 * ——贴错标签比不带标签更糟。
 *
 * v0.33.0 的两处改动：
 * ①**编码改走原生 4:4:4**（`engineService.encodeJpeg444Native`）——系统 `ImagePacker`
 *   的 `PackingOption` 没有采样因子开关，OHOS 上一律 4:2:0，正好把颗粒与染料云
 *   所在的色度扔掉了四分之三。原生编码器失败时回落 ImagePacker，日志里留
 *   `jpeg: fallback reason=…` 与 `jpeg mode=444/420 size=… icc=…`，不静默降级。
 * ②**编码时一次写入 APP1(Exif) + APP2(ICC)**：原生路径由 `latent_jpeg` 写段；
 *   回落路径仍由 `model/iccInject` 把两段按 `SOI → APP0 → APP1 → APP2 → …` 排好，
 *   重复导出时旧段被替换而不是叠加。
 *
 * 落地（R-01）：主路径是图库。`SaveButton` 的点击给一次性临时授权，所以
 * `reserveGalleryAsset()` 必须**在点击回调里立刻**建资产并打开 fd（几十毫秒），
 * 之后慢的渲染才发生，最后把字节写进这个 fd——不弹文件选择框、不申请
 * `WRITE_IMAGEVIDEO`、不用去设置里开权限。
 * 非图库导出**不再落应用沙箱**：授权失败时调系统保存选择器让用户选位置。设置里的
 * 「导出同时保留文件副本」开关额外留一份（默认关）。
 */
import { preferences } from '@kit.ArkData';
import { common, bundleManager } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { LogService } from './logService';
import { OUTPUT_COLOR_SPACE } from '../model/colorSpace';
import { JpegInspect, injectMetadata, inspectJpeg } from '../model/iccInject';
import { ExifMeta, buildExifTiff, injectExif, readExifFromSource } from './exifInject';
import { buildExportExifMeta, isExifDate } from './exifExport';
import type { SourceExif } from './exifReader';
import { applyWatermark, loadWatermark } from './watermark';
import { findFilm, findPaper } from '../model/materials';
import { loadPendingAssets, savePendingAssets } from './debugService';
import { profileForSpace } from './iccService';
import { encodeJpeg444Native, exportLinearDng, exportPrintCube, renderDigitalIntermediate } from './engineService';
import {
  bindSaveDialogContext,
  copyFileToUri,
  saveToUserLocation,
  writeBytesToUri
} from './saveDialog';

/**
 * F4：导出链的 hilog 口径。`LatentExport` + `0xA100` 与 App 其它域（`cardService.ets:21`）一致，
 * 真机一条命令就能抓全：`hdc shell hilog -T LatentExport`。
 * 日志同时写进会话日志文件（`LogService`）——hilog 会被环形缓冲冲掉，文件不会。
 */
const EXPORT_DOMAIN = 0xA100;
const EXPORT_TAG = 'LatentExport';

function exportLogInfo(logPath: string, detail: string): void {
  LogService.append(logPath, 'export', detail);
  if (hilog.isLoggable(EXPORT_DOMAIN, EXPORT_TAG, hilog.LogLevel.INFO)) {
    hilog.info(EXPORT_DOMAIN, EXPORT_TAG, '%{public}s', detail);
  }
}

function exportLogError(logPath: string, detail: string): void {
  LogService.append(logPath, 'export', detail);
  if (hilog.isLoggable(EXPORT_DOMAIN, EXPORT_TAG, hilog.LogLevel.ERROR)) {
    hilog.error(EXPORT_DOMAIN, EXPORT_TAG, '%{public}s', detail);
  }
}

/** 错误码（errno / BusinessError.code）：拿不到就是 -1，不要瞎编一个 0。 */
function errnoOf(error: Error): number {
  const code = (error as BusinessError).code;
  return code === undefined || code === null ? -1 : code;
}

/** 相册失败 → 人话前缀。201/401/13900012 都是「没拿到临时授权」。 */
function galleryFailReason(code: number): string {
  if (code === 201 || code === 401 || code === 13900012) return '相册未授权';
  if (code === 13900001 || code === 13900011) return '相册服务不可用';
  return '相册不可写';
}

/**
 * DI / `.cube` 失败 → 用户可读原因。原始 stage / errno / 异常文本只进日志：
 * 把 `digital_intermediate: ...` 这种 NAPI 原文弹给用户没有意义（华为审核反馈项）。
 */
function exportFailReason(error: Error): string {
  const message = messageOf(error);
  const code = errnoOf(error);
  if (message.startsWith('args:')) return '导出参数不合法（输出路径必须为纯 ASCII）';
  if (message.startsWith('session:')) return '引擎会话已失效，请重新进入图片再导出';
  if (message.startsWith('digital_intermediate:')) return '引擎渲染 16bit 中间片失败';
  if (message.startsWith('tiff:')) return 'TIFF 文件写入失败';
  if (message.startsWith('cube:')) return '引擎生成 3D LUT 失败';
  if (message.startsWith('exports dir unavailable')) return '临时文件写入失败（应用目录不可写）';
  if (message.indexOf('engine wrote 0 bytes') >= 0) return '引擎没有写出 TIFF 内容';
  if (code >= 0) return '临时文件写入失败';
  return '未知原因（详见 latent.log）';
}

export type ExportTier = 'preview' | 'full' | '24mp';

export interface ExportRequest {
  tier: ExportTier;
  quality: number;
  /**
   * 模拟渲染专用：画布只有 900×600，直接导出既不像 3400 档也不到 100 KB。
   * >0 时把像素上采样到该长边再编码；真机分支永远传 0。
   */
  upscaleToLongEdge: number;
  /** 图库目标（已建好资产并打开的 fd）；null = 图库不可用，只写 filesDir。 */
  gallery: GalleryTarget | null;
  /** 图库成功后额外落一份调试副本（设置里默认关）。 */
  keepFileCopy: boolean;
  /**
   * 批量导出内部用：只写应用内 staging，由批量队列统一一次 picker 落到用户位置。
   * 普通导出不得打开，否则又会出现「文件悄悄留在沙箱」的问题。
   */
  stagingOnly?: boolean;
  /**
   * staging 目录（默认 `filesDir/staging`）。导出面板「按需分享」用 `cacheDir/share`，
   * 这类副本只给系统分享面板临时读，不参与用户可见的落盘。
   */
  stagingDir?: string;
  /** 批量导出：把长边压到该值（仅缩小，不放大）。3400 档的硬约束。 */
  fitLongEdge?: number;
  /** 覆盖默认文件名（默认 `潜影_时间戳_film_WxH.jpg`）；按需分享用 `latent_share_<时间>.jpg`。 */
  fileName?: string;
  /**
   * 会话打开时用的输入色域。**不能用导出时的设置值**：用户可能在会话打开后去设置里改了色域，
   * 那时像素是按旧色域解码的，再贴新色域的 ICC 就是谎报（2026-11-04 审查）。
   * 不传时退回读 AppStorage（兼容老调用）。
   */
  inputSpace?: string;
}

/**
 * 图库写入目标。`fd` 是在 `SaveButton` 临时授权窗口内打开的，写字节时不再校验权限；
 * 写完（或失败）必须 `closeSync(fd)`。
 */
export interface GalleryTarget {
  uri: string;
  fd: number;
}

export interface ExportResult {
  ok: boolean;
  /** 图库 uri；走 filesDir 兜底时为空。 */
  uri: string;
  /** filesDir 路径；只写图库时为空。 */
  path: string;
  /** 实际文件名（面板显示用，不含路径）。 */
  name: string;
  /** `gallery` / `gallery+file` / `picker` / `canceled` / `staging`。 */
  via: string;
  /** 可直接交给 Share Kit 的 uri：图库 uri，或 filesDir 副本转成的 file uri。 */
  shareUri: string;
  bytes: number;
  width: number;
  height: number;
  ms: number;
  error?: string;
  /** 用户在系统保存选择器里取消：页面显示「已取消保存」，不当失败。 */
  canceled?: boolean;
}

/** 一档引擎渲染的产物。`rgbaPath` 是裸 RGBA8，没有文件头。 */
export interface RenderPixels {
  width: number;
  height: number;
  rgbaPath: string;
  elapsedMs: number;
  reprint: number;
  wallMs: number;
}

export type RenderExportPixels = () => Promise<RenderPixels>;

/** saveJpeg 内部用的 fd 把子：`written` 告诉 catch 该不该删掉已建的空资产。 */
interface GalleryHand {
  target: GalleryTarget | null;
  written: boolean;
}

/**
 * 像素来源二选一：
 * - `pixelMap` 非空：模拟渲染，画布像素直接导出，完全不走引擎；
 * - `render` 非空：真机，调用方去跑 `render(token, tier, ...)` 并把 `.rgba` 交回来。
 */
export interface ExportSource {
  pixelMap: image.PixelMap | null;
  width: number;
  height: number;
  filmId: string;
  /** 相纸 id（EXIF 的 `相纸: …` 段）。老调用不传时 EXIF 里省略这一段，不猜。 */
  paperId?: string;
  /** 画幅格式（EXIF 的 `画幅: …` 段，如 `135` / `6x7`）；同上可选。 */
  frameFormat?: string;
  /**
   * 源图 uri/路径：用来读原始 EXIF（机型、镜头、拍摄时间）。
   * 老调用不传或指向已被重新编码的 `source.jpg` 时，读不到的字段一律不写。
   */
  sourceUri?: string;
  /** 导入时存进项目元数据的源图 EXIF；存在时优先于 `sourceUri` 的实时读取。 */
  sourceExif?: SourceExif;
  render: RenderExportPixels | null;
}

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

/**
 * 时间戳：`YYYYMMDD_HHmmssSSS`。
 *
 * M4：v0.34.1 之前只到秒——连拍/反复导出同一张，同一秒内的第二次导出会命中同名文件，
 * 而 `writeJpeg` 用的是 `TRUNC`，于是后一张直接把前一张覆盖掉（相册那边因为每次都建新资产
 * 反而看不出来，`exports/` 里的副本却默默少了一张）。加毫秒后同秒重名的概率可以忽略；
 * 万一还是重名，`uniquePath` 再用序号兜一层。
 */
function timeStamp(): string {
  const now = new Date();
  return `${now.getFullYear()}${pad2(now.getMonth() + 1)}${pad2(now.getDate())}` +
    `_${pad2(now.getHours())}${pad2(now.getMinutes())}${pad2(now.getSeconds())}${pad3(now.getMilliseconds())}`;
}

/** 文件名：`潜影_YYYYMMDD_HHmmssSSS_<filmId>_<w>x<h>.jpg`（设计文档 08 §3；v0.29.0 起用中文名）。
 *   v0.34.2 起时间戳带毫秒，避免同秒导出互相覆盖（FR-101）。 */
export function exportFileName(filmId: string, width: number, height: number): string {
  return `潜影_${timeStamp()}_${filmId}_${width}x${height}.jpg`;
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
      const upscaled = await upscalePixelMap(pixelMap, request.upscaleToLongEdge);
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
      const fitted = await resizePixelMapLongEdge(pixelMap, fitLong);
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
    LogService.append(logPath, 'export',
      `save via=${saved.via} name=${saved.name} bytes=${saved.bytes}` +
      ` sub=${lastInspect !== null ? lastInspect.sampling : '?'}` +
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
    if (rgbaPath.length > 0) {
      try {
        fs.unlinkSync(rgbaPath);
      } catch (error) {
        // 已经不在了也无所谓
      }
    }
    if (temps.length > 0) {
      for (const temp of temps) {
        try {
          temp.release();
        } catch (error) {
          // ignore
        }
      }
    }
  }
}

/**
 * `<logPath>.rgba` → PixelMap。
 * 3400 档约 3400×2267×4 ≈ 30.8 MB：一次 `readSync` 读进内存可接受——分块读只是把
 * 同一份字节抄进另一个缓冲区，峰值反而多一份，且 PixelMap 创建时还要再拷一次。
 */
async function pixelMapFromRgba(
  rgbaPath: string,
  width: number,
  height: number
): Promise<image.PixelMap> {
  const file = fs.openSync(rgbaPath, fs.OpenMode.READ_ONLY);
  let buffer: ArrayBuffer;
  try {
    const size = fs.statSync(rgbaPath).size;
    buffer = new ArrayBuffer(size);
    fs.readSync(file.fd, buffer);
  } finally {
    fs.closeSync(file);
  }
  return await image.createPixelMap(buffer, {
    size: { width: width, height: height },
    srcPixelFormat: image.PixelMapFormat.RGBA_8888,
    pixelFormat: image.PixelMapFormat.RGBA_8888,
    alphaType: image.AlphaType.OPAQUE,
    editable: false
  });
}

/**
 * 模拟渲染的放大镜：把画布像素等比拉到目标长边。
 * 先 `readPixelsToBuffer` 拷一份可编辑副本再 `scale()`，否则会把画布自己在用的
 * PixelMap 改大，画布跟随缩放后就回不去了。
 */
async function upscalePixelMap(src: image.PixelMap, longEdge: number): Promise<image.PixelMap> {
  const info = await src.getImageInfo();
  const srcWidth = info.size.width;
  const srcHeight = info.size.height;
  const factor = longEdge / Math.max(srcWidth, srcHeight);
  const buffer = new ArrayBuffer(src.getPixelBytesNumber());
  await src.readPixelsToBuffer(buffer);
  const copy = await image.createPixelMap(buffer, {
    size: { width: srcWidth, height: srcHeight },
    srcPixelFormat: image.PixelMapFormat.RGBA_8888,
    pixelFormat: image.PixelMapFormat.RGBA_8888,
    alphaType: image.AlphaType.OPAQUE,
    editable: true
  });
  await copy.scale(factor, factor);
  return copy;
}

/**
 * 等比缩小到目标长边。与 `upscalePixelMap` 一样先拷可编辑副本，避免改到画布在用的像素。
 * 只在 `max(width,height) > longEdge` 时调用；本函数不放大。
 */
async function resizePixelMapLongEdge(src: image.PixelMap, longEdge: number): Promise<image.PixelMap> {
  const info = await src.getImageInfo();
  const srcWidth = info.size.width;
  const srcHeight = info.size.height;
  const factor = longEdge / Math.max(srcWidth, srcHeight);
  const buffer = new ArrayBuffer(src.getPixelBytesNumber());
  await src.readPixelsToBuffer(buffer);
  const copy = await image.createPixelMap(buffer, {
    size: { width: srcWidth, height: srcHeight },
    srcPixelFormat: image.PixelMapFormat.RGBA_8888,
    pixelFormat: image.PixelMapFormat.RGBA_8888,
    alphaType: image.AlphaType.OPAQUE,
    editable: true
  });
  await copy.scale(factor, factor);
  return copy;
}

/**
 * 把内存里的 PixelMap 编码成 JPEG 字节，不落盘。
 * 项目库的 `preview.jpg` 用它：导出成功后把画布那一帧交回首页（FR-23）。
 */
export async function encodeJpeg(pixelMap: image.PixelMap, quality: number): Promise<ArrayBuffer> {
  const packer = image.createImagePacker();
  try {
    return await packer.packing(pixelMap, { format: 'image/jpeg', quality: quality });
  } finally {
    await packer.release();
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

/**
 * 导出 JPEG 的 ICC 标签：必须描述**像素实际所在的色域**，也就是引擎的输出色域。
 *
 * ★ v0.54.0 审计 E2：原来按**输入**色域贴标签。引擎输出恒为 `OUTPUT_COLOR_SPACE`（sRGB，
 *   见 model/colorSpace.ets），于是设置成 Display P3 时 sRGB 像素被贴上 P3 profile，
 *   色彩管理的看图软件会把它解释得过饱和；Adobe RGB / ProPhoto 则干脆不带标签。
 *   `inputSpace` 参数保留只为不改调用方签名，已不参与判断。
 */
function iccForExport(context: common.UIAbilityContext, inputSpace?: string): Uint8Array | null {
  void inputSpace;
  return profileForSpace(context, OUTPUT_COLOR_SPACE);
}

/**
 * 编码成 JPEG 字节。
 *
 * 原生路径：ICC 与 TIFF 块直接交给 `latent_jpeg` 写进 APP2/APP1（一次成段）。
 * 回落路径：系统 `ImagePacker` 编码后，由 `services/exifInject` + `model/iccInject`
 * 补段（与 v0.33.0 之前一致）。顺手把结果记进 `lastInspect`，供导出日志使用。
 */
async function packBytes(
  packer: image.ImagePacker,
  pixelMap: image.PixelMap,
  options: image.PackingOption,
  icc: Uint8Array | null,
  exif: ExifMeta | null,
  logPath: string
): Promise<Uint8Array> {
  const iccLen = icc !== null ? icc.length : 0;
  const native = await encodeJpeg444(packer, pixelMap, options, icc, exif, logPath);
  let out: Uint8Array;
  if (native !== null) {
    out = native;
    exportLogInfo(logPath, `jpeg mode=444 size=${out.length} icc=${iccLen}`);
  } else {
    const jpeg = new Uint8Array(await packer.packing(pixelMap, options));
    // 两个注入器都返回新数组；EXIF 在前（像素/字节层各管一段，互不覆盖）。
    const withExif = exif !== null
      ? new Uint8Array(injectExif(jpeg.buffer as ArrayBuffer, exif)) : jpeg;
    out = injectMetadata(withExif, icc, null);
    exportLogInfo(logPath, `jpeg mode=420 size=${out.length} icc=${iccLen} fallback=1`);
  }
  lastInspect = inspectJpeg(out);
  return out;
}

/** `nativeJpeg` 开关：默认开；UI/诊断可写 AppStorage 关掉做对照。 */
function nativeJpegEnabled(): boolean {
  const v = AppStorage.get<boolean>('nativeJpeg');
  return v === undefined || v === null ? true : v;
}

/**
 * 编码 JPEG：优先原生 4:4:4，失败回落系统 `ImagePacker`（4:2:0）。
 *
 * 回落是刻意的——编码器再坏也不能让用户拿不到图——但必须留日志，否则"颜色变糊了"
 * 会变成查不出来的悬案。原生编码器只吃裸 RGBA8888：像素格式不是它就硬转会红蓝互换，
 * 所以这里先验格式再递指针。成功返回编码字节，回落时返回 null（由调用方走系统编码）。
 */
async function encodeJpeg444(
  packer: image.ImagePacker,
  pixelMap: image.PixelMap,
  options: image.PackingOption,
  icc: Uint8Array | null,
  exif: ExifMeta | null,
  logPath: string
): Promise<Uint8Array | null> {
  if (!nativeJpegEnabled()) {
    exportLogInfo(logPath, 'jpeg: fallback reason=nativeJpeg=off');
    return null;
  }
  const quality = options.quality !== undefined ? options.quality : 95;
  try {
    const info = await pixelMap.getImageInfo();
    if (info.pixelFormat !== image.PixelMapFormat.RGBA_8888) {
      throw new Error(`pixelFormat=${info.pixelFormat} 不是 RGBA_8888`);
    }
    const width = info.size.width;
    const height = info.size.height;
    const buffer = new ArrayBuffer(width * height * 4);
    await pixelMap.readPixelsToBuffer(buffer);
    const iccBuffer = icc !== null
      ? icc.buffer.slice(icc.byteOffset, icc.byteOffset + icc.byteLength) as ArrayBuffer
      : null;
    const exifTiff = exif !== null ? buildExifTiff(exif) : null;
    const exifBuffer = exifTiff !== null
      ? exifTiff.buffer.slice(exifTiff.byteOffset, exifTiff.byteOffset + exifTiff.byteLength) as ArrayBuffer
      : null;
    const out = await encodeJpeg444Native(buffer, width, height, quality, iccBuffer, exifBuffer);
    return new Uint8Array(out);
  } catch (error) {
    exportLogInfo(logPath, `jpeg: fallback reason=${messageOf(error)}`);
    return null;
  }
}

/**
 * 导出要写进 EXIF 的字段：
 * - 机身/镜头参数来自**源图**（`sourceUri`），读不到就不写，绝不编造；
 * - Make 固定 `HUAWEI`（华为设备），Model 用源机型，读不到回落 `HUAWEI`；
 * - Software 固定 `LATENT 0.48`；DateTimeOriginal 用源拍摄时间，缺失时用导出时刻；
 * - ImageDescription 记胶片/相纸/画幅，UserComment 记渲染耗时与档位。
 */
async function buildExifMeta(
  source: ExportSource,
  request: ExportRequest,
  width: number,
  height: number,
  renderMs: number,
  logPath: string
): Promise<ExifMeta> {
  const uri = source.sourceUri !== undefined ? source.sourceUri : '';
  const stored = source.sourceExif;
  const sourceKind = stored !== undefined ? 'recipe' : (uri.length > 0 ? 'uri' : 'none');
  // 单张与批量共用 services/exifExport 的纯装配函数：同一份 SourceExif → 同一段 APP1。
  const meta = await buildExportExifMeta({
    filmId: source.filmId,
    paperId: source.paperId,
    frameFormat: source.frameFormat,
    width: width,
    height: height,
    renderMs: renderMs,
    tier: request.tier,
    quality: request.quality,
    sourceExif: stored
  }, (): Promise<ExifMeta> => readExifFromSource(uri), exifNow());
  LogService.append(logPath, 'export',
    `exif source=${sourceKind} make=${meta.make} model=${meta.model}` +
    ` iso=${meta.iso !== undefined ? meta.iso : 0}`);
  return meta;
}

/** `潜影 v<versionName>`。取不到包信息时只写品牌——编一个版本号比留空更糟。 */
function exportSoftware(): string {
  try {
    const info = bundleManager.getBundleInfoForSelfSync(
      bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
    return `潜影 v${info.versionName}`;
  } catch (error) {
    return '潜影';
  }
}

/** EXIF 的日期是本地时间 `YYYY:MM:DD HH:mm:ss`（规范里没有时区字段）。 */
function exifNow(): string {
  const now = new Date();
  return `${now.getFullYear()}:${pad2(now.getMonth() + 1)}:${pad2(now.getDate())} ` +
    `${pad2(now.getHours())}:${pad2(now.getMinutes())}:${pad2(now.getSeconds())}`;
}

/** 最近一次导出的自检结果；null = 本次进程还没导出过（设置页据此显示"尚未导出"）。 */
let lastInspect: JpegInspect | null = null;

/** 设置页「导出」卡片里那条只读自检行读它（页面侧另经 AppStorage 拿同一结果）。 */
export function lastExportInspect(): JpegInspect | null {
  return lastInspect;
}

/**
 * 写 fd 并核字节数。
 *
 * M4：`fs.writeSync` 的返回值是「实际写了多少」，v0.34.1 之前完全没看——
 * 磁盘满 / 配额被掐 / fd 中途失效时，短写不会报错，于是我们会把一张
 * 半截 JPEG 当成成功导出（图库里就是一张打不开的图，或者 `exports/` 里是个坏文件）。
 * 短写一律当失败，交给调用方走回滚（删文件 / 删资产）。
 */
function writeSyncChecked(fd: number, buf: ArrayBuffer): number {
  const wrote = fs.writeSync(fd, buf);
  if (wrote !== buf.byteLength) {
    throw new Error(`写入不完整 ${wrote}/${buf.byteLength}`);
  }
  return wrote;
}

/**
 * 编码进已打开的 fd 并返回落盘字节数。fd 的关闭交给调用方。
 *
 * 为什么不再直接用 `packToFile`：`PackingOption` 没有 ICC 字段，要写 APP2 段就必须
 * 先拿到字节。代价是编码产物要在内存里过一遍（24MP JPEG 约 8–15 MB），换来的是
 * 导出的图在任何尊重 ICC 的软件里色彩正确。
 */
async function packToFd(
  packer: image.ImagePacker,
  pixelMap: image.PixelMap,
  fd: number,
  options: image.PackingOption,
  icc: Uint8Array | null,
  exif: ExifMeta | null,
  logPath: string
): Promise<number> {
  const bytes = await packBytes(packer, pixelMap, options, icc, exif, logPath);
  const written = bytes.length;
  // 直接把打包结果的 buffer 写下去，不再拷一份：24MP 时这一份拷贝就是 8–15 MB，
  // 而导出峰值本来已经接近 240 MB（2026-11-04 审查）。`byteOffset` 非 0 时才需要搬一次。
  if (bytes.byteOffset === 0 && bytes.byteLength === bytes.buffer.byteLength) {
    writeSyncChecked(fd, bytes.buffer as ArrayBuffer);
  } else {
    const buf = new ArrayBuffer(written);
    new Uint8Array(buf).set(bytes);
    writeSyncChecked(fd, buf);
  }
  return written;
}

/** writeFilesCopy 的产物。`name` = 最终文件名（重名时带 `_2` 序号，与 `path` 同步）。 */
interface FileCopy {
  path: string;
  name: string;
  bytes: number;
}

/**
 * 同名文件已存在时加 `_2` / `_3`… 序号（M4 的第二道保险）。
 *
 * 第一道是文件名带毫秒，但仍然可能撞：同一毫秒内连点两次导出、或者 `exports/` 里
 * 早就有上一次（甚至上一个版本）留下的同名文件。`writeJpeg` 用的是 `TRUNC`，
 * 直接写就会把旧的覆盖成新的——所以写之前先找一个没用过的名字。
 */
function uniquePath(path: string): string {
  if (!fs.accessSync(path)) return path;
  const dot = path.lastIndexOf('.');
  const stem = dot > 0 ? path.substring(0, dot) : path;
  const ext = dot > 0 ? path.substring(dot) : '';
  for (let i = 2; i <= 99; i++) {
    const candidate = `${stem}_${i}${ext}`;
    if (!fs.accessSync(candidate)) return candidate;
  }
  return path;
}

/** 编码进文件并返回字节数；失败时删掉半截文件（PRD §7.6：不留半张图）。 */
async function writeJpeg(
  packer: image.ImagePacker,
  pixelMap: image.PixelMap,
  path: string,
  options: image.PackingOption,
  icc: Uint8Array | null,
  exif: ExifMeta | null,
  logPath: string
): Promise<number> {
  let file: fs.File | null = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
  try {
    const bytes = await packBytes(packer, pixelMap, options, icc, exif, logPath);
    const buf = new ArrayBuffer(bytes.length);
    new Uint8Array(buf).set(bytes);
    writeSyncChecked(file.fd, buf);
    // 关闭前读一次大小：写入已经 await 完成，statSync 看到的就是落盘字节。
    // 与编码字节数对齐校验：短写已经在上面抛了，这里防的是「写成功但文件被截断」的怪情况。
    const size = fs.statSync(path).size;
    if (size !== bytes.length) {
      throw new Error(`落盘字节不符 ${size}/${bytes.length}`);
    }
    return size;
  } catch (error) {
    if (file !== null) {
      fs.closeSync(file);
      file = null;
    }
    try {
      fs.unlinkSync(path);
    } catch (inner) {
      // 文件可能还没建出来
    }
    throw new Error(messageOf(error));
  } finally {
    if (file !== null) fs.closeSync(file);
  }
}

function pad2(value: number): string {
  return value < 10 ? `0${value}` : `${value}`;
}

function pad3(value: number): string {
  if (value < 10) return `00${value}`;
  return value < 100 ? `0${value}` : `${value}`;
}

// ---------------------------------------------------------------------------
// FR-15 / M5：数字中间片（16bit TIFF）与 3D LUT（.cube）
// ---------------------------------------------------------------------------

/**
 * DI 导出的颜色语义（v0.34.4 / FR-103）：
 *   `linear`  —— 线性中间片（默认）：TIFF 写 PhotometricInterpretation=RGB、
 *                TransferFunction(301)=1(identity)、Exif ColorSpace(40961)=0xFFFF(uncalibrated)。
 *                给 DaVinci / Resolve / Nuke 这类按「线性光」解释输入的工具用。
 *   `srgb`    —— 显示参考：字节与 v0.33.0 完全一致（ColorSpace=1、无 301），
 *                给 Photoshop / 看图软件这类会把码值当显示值的地方用。
 * 两种写法的**像素码值完全一样**（都是 Cineon DI），差的是那个语义标签。
 */
export type DiTagging = 'linear' | 'srgb';

/**
 * v0.34.5 / FR-103：导出面板上的「TIFF 色彩标签」选项。
 *   `linear`  —— 线性（默认，= v0.34.4 的行为），给调色软件；
 *   `display` —— 显示参考，给看图软件。
 * 存 preferences 的 `di_tagging`：关掉面板 / 重启 App 都保留，下次导出直接生效。
 */
export type DiTagMode = 'linear' | 'display';

/** 导出偏好的 preferences 文件名与键名（`di_tagging` 同时是排查日志里的字段名）。 */
const DI_TAGGING_STORE = 'latent_export';
export const DI_TAGGING_KEY = 'di_tagging';

function diTaggingStore(context: common.UIAbilityContext): preferences.Preferences {
  return preferences.getPreferencesSync(context, { name: DI_TAGGING_STORE });
}

/**
 * 读「TIFF 色彩标签」偏好：没存过 / 值不合法 / 读失败都当 `linear`，
 * 这样从 0.34.4 升级上来的用户行为完全不变。
 */
export function loadDiTagging(context: common.UIAbilityContext): DiTagMode {
  try {
    const stored = diTaggingStore(context).getSync(DI_TAGGING_KEY, 'linear');
    return stored === 'display' ? 'display' : 'linear';
  } catch (error) {
    return 'linear';
  }
}

/** 写回偏好（面板点选时调用）；写不进去也不影响本次导出，只是下次回到默认。 */
export function saveDiTagging(context: common.UIAbilityContext, mode: DiTagMode): void {
  try {
    const prefs = diTaggingStore(context);
    prefs.putSync(DI_TAGGING_KEY, mode);
    prefs.flush();
  } catch (error) {
    // 存不下就用本次选择
  }
}

/**
 * UI 语义 → 引擎标签：`display` 走 `kSrgbLegacy`（显示参考字节），`linear` 走线性 DI
 * 新语义（tag 301=identity + ColorSpace=0xFFFF）。映射只在这里做一次，NAPI 边界只认
 * `linear` / `srgb` 两个词。
 */
export function engineTaggingOf(mode: DiTagMode): DiTagging {
  return mode === 'display' ? 'srgb' : 'linear';
}

/**
 * DI 导出的结果。
 *
 * v0.40.0 / F4：落点从「只有 filesDir」改成「先存相册，失败才回退 filesDir」，
 * 所以多两个字段：`via` 告诉 UI 到底存在哪、`uri` 是相册条目的句柄。
 * 不给 `uri` 的话分享面板拿不到东西——老版本 `exportDI()` 直接拿 `path` 拼 file uri，
 * 一旦文件进阶相册（随后被删）就变成分享一张不存在的图。
 */
export interface DiExportResult {
  ok: boolean;
  /** 实际文件路径；`via==='gallery'` 且没开调试副本时为空（文件已在相册，本地没有副本）。 */
  path: string;
  name: string;
  bytes: number;
  width: number;
  height: number;
  elapsedMs: number;
  /** 三通道平均 Cineon 码（0..1）——基片应落在 95/1023 ≈ 0.0929 附近。 */
  meanCode: number[];
  encoding: string;
  primaries: string;
  paper: string;
  /** 写进文件的语义标签：`linear` 或 `srgb`（FR-103）。 */
  tagging: DiTagging;
  /** `gallery`（已存进相册）、`picker`（相册失败，用户选定的位置）或 `canceled`。 */
  via: string;
  /** 相册 uri；`via==='filesDir'` 时为空串。 */
  uri: string;
  /** 相册保存失败的原文（`code=… message`）——toast 与日志都要能看到「为什么回退」；成功为空串。 */
  galleryError: string;
  /** 用户在保存选择器里取消：不是失败，页面按「已取消保存」处理。 */
  canceled?: boolean;
  error?: string;
}

/** `.cube` 导出的结果。 */
export interface CubeExportResult {
  ok: boolean;
  path: string;
  name: string;
  /** 用户选定的文件 uri（picker）；取消或失败时为空串。 */
  uri?: string;
  bytes: number;
  size: number;
  first: number[];
  canceled?: boolean;
  error?: string;
}

/**
 * 应用内 staging 目录：引擎只能写沙箱路径（NAPI 要求 ASCII），所以先落这里，
 * 再由保存选择器复制到用户选定位置。**它不再是用户可见的导出落点**。
 *
 * API 26 上沙箱目录仍可写，但 mkdir 失败（配额满 / 目录被占成普通文件）以前会被
 * 静默吞掉，后面变成「引擎写不进去」的模糊失败。这里显式验证，让调用方拿到
 * `exports dir unavailable`，toast 才能报「临时文件写入失败（应用目录不可写）」。
 */
function stagingDir(context: common.UIAbilityContext): string {
  const dir = `${context.filesDir}/staging`;
  try {
    fs.mkdirSync(dir, true);
  } catch (error) {
    // 目录已存在
  }
  if (!fs.accessSync(dir)) {
    throw new Error(`exports dir unavailable: ${dir}`);
  }
  return dir;
}

/**
 * 相册保存的结果。`detail` 失败时是 `code=<errno> <原文>`，进 toast 也进日志。
 */
interface GallerySave {
  ok: boolean;
  uri: string;
  detail: string;
}

/**
 * 只留下能安全穿过 NAPI 的字符。
 *
 * 根因在这里（F4）：`napi_init.cpp:86 is_ascii_path()` 逐字节要求 `0x20..0x7e`，
 * 旧文件名用中文 `潜影_` 前缀，UTF-8 字节全部 >0x7e，于是引擎在 `stage:"args"` 就返回，
 * 一个字节都没写。文件名只能 ASCII，中文只留在**界面显示名**里。
 */
function asciiFileStem(input: string): string {
  let out = '';
  for (let i = 0; i < input.length; i++) {
    const code = input.charCodeAt(i);
    out += code >= 0x21 && code <= 0x7e ? input.charAt(i) : '_';
  }
  return out.length > 0 ? out : 'film';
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
async function saveDiTiffToGallery(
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

/** 日志用：拿不到就返回 -1，别把「读不到大小」当成 0 字节。 */
function srcBytesOf(path: string): number {
  try {
    return fs.statSync(path).size;
  } catch (error) {
    return -1;
  }
}

/**
 * FR-15：导出一张 16bit TIFF（小端、RGB、无 ICC、无 EXIF）。
 *
 * 真正的算术与写盘都在原生层（`spk_render_digital_intermediate` +
 * `napi_init.cpp` 的 `write_tiff16`）：ArkTS 只递一个 ASCII 输出路径。
 * 会话不被破坏——引擎那条 DI pipeline 是临时对象，导完切回相纸只是 `reprint`。
 *
 * `tagging` 是导出面板的「TIFF 色彩标签」偏好（v0.34.5 / FR-103）：
 * `linear`（默认，线性中间片语义）或 `display`（显示参考，给看图软件）。
 * `display` 在 NAPI 边界译成 `srgb`（= 写 `Tagging::kSrgbLegacy`），日志打 `di_tagging=`。
 *
 * v0.40.0 / F4 两处结构变化：
 * 1. 文件名全 ASCII（`latent_<stamp>_<film>_di16.tif`）——中文名会被 `is_ascii_path` 拒掉；
 * 2. 落点变成「引擎先写 filesDir 作 staging → 尝试存相册 → 成功则删 staging（默认不留副本，
 *    调试开关 `keepExportCopy` 打开才留）→ 失败则 staging 原地变成回退文件」。
 *    staging 兼任回退路径的好处：相册失败时不用再写一遍几十 MB。
 */
export async function exportDiTiff(
  context: common.UIAbilityContext,
  token: string,
  filmId: string,
  logPath: string,
  paperId: string = '',
  frameFormat: string = '',
  tagging: DiTagMode = 'linear',
  sourceExif?: SourceExif,
  isCanceled?: () => boolean
): Promise<DiExportResult> {
  const started = Date.now();
  bindSaveDialogContext(context);
  // v0.34.5 / FR-103：面板选的是 UI 语义（linear|display），NAPI 只认 linear|srgb。
  const engineTag = engineTaggingOf(tagging);
  const stem = `latent_${timeStamp()}_${asciiFileStem(filmId)}_di16`;
  const name = `${stem}.tif`;
  let path = '';
  try {
    path = uniquePath(`${stagingDir(context)}/${name}`);
    exportLogInfo(logPath,
      `DI start film=${filmId} tagging=${tagging} engine_tag=${engineTag} target=${path}`);
    const report = await renderDigitalIntermediate(token, path, logPath,
      tiffMeta(filmId, paperId, frameFormat, sourceExif), engineTag);
    if (!report.ok) {
      // 真机验收要的就是这一行：native 的 stage / status / error 原文 + 我们传的路径。
      exportLogError(logPath,
        `DI engine FAILED stage=${report.stage ?? 'di'} status=${report.status ?? -1} ` +
        `error=${report.error ?? 'failed'} target=${path} tagging=${tagging}`);
      throw new Error(`${report.stage ?? 'di'}: ${report.error ?? 'failed'}`);
    }
    const bytes = fs.statSync(path).size;
    if (bytes <= 0) {
      exportLogError(logPath, `DI engine reported ok but wrote 0 bytes target=${path}`);
      throw new Error('engine wrote 0 bytes');
    }
    const engine = report.engine;
    // v0.56.6 导出取消：staging 已写完、还没进相册/picker——用户按了「取消」就删掉 staging，
    // 绝不留下用户看不见的「导出结果」，也不弹保存选择器（与 picker 取消路径同一口径）。
    if (isCanceled !== undefined && isCanceled()) {
      exportLogInfo(logPath, `DI canceled before save film=${filmId}`);
      try {
        fs.unlinkSync(path);
      } catch (inner) {
        // 已删除或未创建
      }
      return {
        ok: true, path: '', name: '', bytes: 0, width: report.width ?? 0,
        height: report.height ?? 0, elapsedMs: Date.now() - started,
        meanCode: report.mean_code ?? [], encoding: engine?.encoding ?? '',
        primaries: engine?.primaries ?? '', paper: engine?.printing_density_paper ?? '',
        tagging: engineTag, via: 'canceled', uri: '', galleryError: '', canceled: true
      };
    }
    const gallery = await saveDiTiffToGallery(context, path, `${stem}`, logPath);
    // 默认不留副本（用户要求删掉「导出同时保留文件副本」）；开关是调试用的。
    const keepCopy = AppStorage.get<boolean>('keepExportCopy') ?? false;
    let keepPath = '';
    let via = gallery.ok ? 'gallery' : 'picker';
    let uri = gallery.uri;
    let canceled = false;
    let failure = '';
    if (!gallery.ok) {
      // 图库不可用 → 必须让用户选保存位置；取消就删掉 staging，绝不偷偷留在沙箱。
      let picked = '';
      const outcome = await saveToUserLocation(name, 'image/tiff', async (target: string): Promise<void> => {
        picked = target;
        copyFileToUri(path, target);
      }, logPath);
      if (outcome === 'saved') {
        uri = picked;
        keepPath = keepCopy ? path : '';
      } else if (outcome === 'canceled') {
        canceled = true;
        via = 'canceled';
      } else {
        failure = '保存到所选位置失败';
      }
    } else if (keepCopy) {
      keepPath = path;
    }
    if (!gallery.ok && !canceled && failure.length === 0 && !keepCopy) {
      try {
        fs.unlinkSync(path);
      } catch (error) {
        exportLogError(logPath, `DI staging unlink FAILED code=${errnoOf(error)} ${messageOf(error)}`);
      }
    }
    if (canceled || failure.length > 0) {
      try {
        fs.unlinkSync(path);
      } catch (error) {
        // 已删除或未创建
      }
      if (failure.length > 0) {
        return {
          ok: false, path: '', name: '', bytes: 0, width: 0, height: 0,
          elapsedMs: Date.now() - started, meanCode: [], encoding: '', primaries: '', paper: '',
          tagging: engineTag, via: '', uri: '', galleryError: gallery.detail, error: failure
        };
      }
    }
    if (gallery.ok && !keepCopy) {
      try {
        fs.unlinkSync(path);
      } catch (error) {
        exportLogError(logPath, `DI staging unlink FAILED code=${errnoOf(error)} ${messageOf(error)}`);
      }
    }
    const result: DiExportResult = {
      ok: true,
      path: keepPath,
      name: canceled ? '' : name,
      bytes: canceled ? 0 : bytes,
      width: report.width ?? 0,
      height: report.height ?? 0,
      elapsedMs: Date.now() - started,
      meanCode: report.mean_code ?? [],
      encoding: engine?.encoding ?? '',
      primaries: engine?.primaries ?? '',
      paper: engine?.printing_density_paper ?? '',
      tagging: engineTag,
      via: via,
      uri: uri,
      galleryError: gallery.ok ? '' : gallery.detail,
      canceled: canceled
    };
    exportLogInfo(logPath,
      `DI OK ${result.width}x${result.height} bytes=${bytes} encoding=${result.encoding} ` +
      `primaries=${result.primaries} paper=${result.paper} di_tagging=${tagging} ` +
      `tagging=${result.tagging} via=${result.via} uri=${result.uri.length > 0 ? result.uri : '-'} ` +
      `path=${result.path.length > 0 ? result.path : '-'} copy=${keepCopy ? 1 : 0} ` +
      `ms=${result.elapsedMs}` +
      (result.galleryError.length > 0 ? ` gallery_error=${result.galleryError}` : ''));
    return result;
  } catch (error) {
    // 半截 TIFF 不能留（PRD §7.6：不留半张图）。
    if (path.length > 0) {
      try {
        fs.unlinkSync(path);
      } catch (inner) {
        // 文件可能根本没建出来
      }
    }
    const message = messageOf(error);
    const reason = exportFailReason(error);
    exportLogError(logPath,
      `DI failed reason=${reason} code=${errnoOf(error)} error=${message} ` +
      `target=${path.length > 0 ? path : '<none>'} tagging=${tagging}`);
    return {
      ok: false, path: '', name: '', bytes: 0, width: 0, height: 0,
      elapsedMs: Date.now() - started, meanCode: [], encoding: '', primaries: '', paper: '',
      tagging: engineTag, via: '', uri: '', galleryError: '', error: reason
    };
  }
}

/**
 * G7：导出线性 DNG（给 Lightroom / Photoshop / 其他 RAW 工具继续处理）。
 *
 * 与 `exportDiTiff` 的区别只有三处：
 *   1. 落盘器换成 `dng_writer.h`：Cineon 码用精确反函数解回**线性光**（不做 sRGB 编码），
 *      16bit、未压缩、3 通道、PhotometricInterpretation=LinearRaw、RowsPerStrip=64 流式写；
 *   2. 不进图库（相册会把 DNG 当坏图缩略），一律走保存选择器；
 *   3. 文件名后缀 `.dng`，颜色标签「线性」是文件语义本身，不随 `di_tagging` 偏好走。
 * 会话与参数提交由调用方（EditorVM）负责；这里只做「渲一帧 → 落 DNG → 让用户选位置」。
 */
export async function exportDngLinear(
  context: common.UIAbilityContext,
  token: string,
  filmId: string,
  logPath: string,
  paperId: string = '',
  frameFormat: string = '',
  sourceExif?: SourceExif,
  isCanceled?: () => boolean
): Promise<DiExportResult> {
  const started = Date.now();
  bindSaveDialogContext(context);
  const stem = `latent_${timeStamp()}_${asciiFileStem(filmId)}_linear`;
  const name = `${stem}.dng`;
  let path = '';
  try {
    path = uniquePath(`${stagingDir(context)}/${name}`);
    exportLogInfo(logPath, `DNG start film=${filmId} mode=linear target=${path}`);
    const report = await exportLinearDng(token, path, logPath,
      tiffMeta(filmId, paperId, frameFormat, sourceExif), 'linear');
    if (!report.ok) {
      exportLogError(logPath,
        `DNG engine FAILED stage=${report.stage ?? 'dng'} status=${report.status ?? -1} ` +
        `error=${report.error ?? 'failed'} target=${path} mode=linear`);
      throw new Error(`${report.stage ?? 'dng'}: ${report.error ?? 'failed'}`);
    }
    const bytes = fs.statSync(path).size;
    if (bytes <= 0) {
      exportLogError(logPath, `DNG engine reported ok but wrote 0 bytes target=${path}`);
      throw new Error('engine wrote 0 bytes');
    }
    // 写盘器自报的条带/峰值内存行（`dng: rows=64 peak_mb=…`）——真机排内存时就看这一行。
    if (report.log !== undefined && report.log.length > 0) {
      exportLogInfo(logPath, report.log);
    }
    // v0.56.6 导出取消：staging 已写完、还没弹保存选择器——按 picker 取消同一口径：
    // 删 staging、返回 canceled 形态，绝不弹选择器。
    if (isCanceled !== undefined && isCanceled()) {
      try {
        fs.unlinkSync(path);
      } catch (inner) {
        // 未创建
      }
      exportLogInfo(logPath, `DNG canceled before save film=${filmId}`);
      return {
        ok: true, path: '', name: '', bytes: 0, width: report.width ?? 0,
        height: report.height ?? 0, elapsedMs: Date.now() - started,
        meanCode: report.mean_code ?? [], encoding: report.engine?.encoding ?? '',
        primaries: report.engine?.primaries ?? '', paper: report.engine?.printing_density_paper ?? '',
        tagging: 'linear', via: 'canceled', uri: '', galleryError: '', canceled: true
      };
    }
    let picked = '';
    const outcome = await saveToUserLocation(name, 'image/x-adobe-dng',
      async (target: string): Promise<void> => {
        picked = target;
        copyFileToUri(path, target);
      }, logPath);

    if (outcome === 'canceled') {
      try {
        fs.unlinkSync(path);
      } catch (error) {
        // 未创建
      }
      exportLogInfo(logPath, `DNG canceled film=${filmId}`);
      return {
        ok: true, path: '', name: '', bytes: 0, width: report.width ?? 0,
        height: report.height ?? 0, elapsedMs: Date.now() - started,
        meanCode: report.mean_code ?? [], encoding: report.engine?.encoding ?? '',
        primaries: report.engine?.primaries ?? '', paper: report.engine?.printing_density_paper ?? '',
        tagging: 'linear', via: 'canceled', uri: '', galleryError: '', canceled: true
      };
    }
    if (outcome === 'failed') throw new Error('保存到所选位置失败');

    // staging 不保留：它不能成为用户看不见的「导出结果」。
    try {
      fs.unlinkSync(path);
    } catch (error) {
      exportLogError(logPath, `DNG staging unlink FAILED code=${errnoOf(error)} ${messageOf(error)}`);
    }
    const result: DiExportResult = {
      ok: true,
      path: '',
      name: name,
      bytes: bytes,
      width: report.width ?? 0,
      height: report.height ?? 0,
      elapsedMs: Date.now() - started,
      meanCode: report.mean_code ?? [],
      encoding: report.engine?.encoding ?? '',
      primaries: report.engine?.primaries ?? '',
      paper: report.engine?.printing_density_paper ?? '',
      tagging: 'linear',
      via: 'picker',
      uri: picked,
      galleryError: ''
    };
    exportLogInfo(logPath,
      `DNG OK ${result.width}x${result.height} bytes=${bytes} linear=${report.linear === true ? 1 : 0} ` +
      `mode=${report.mode ?? 'linear'} encoding=${result.encoding} uri=${result.uri} ` +
      `ms=${result.elapsedMs}`);
    return result;
  } catch (error) {
    if (path.length > 0) {
      try {
        fs.unlinkSync(path);
      } catch (inner) {
        // 文件可能根本没建出来
      }
    }
    const message = messageOf(error);
    const reason = exportFailReason(error);
    exportLogError(logPath,
      `DNG failed reason=${reason} code=${errnoOf(error)} error=${message} ` +
      `target=${path.length > 0 ? path : '<none>'}`);
    return {
      ok: false, path: '', name: '', bytes: 0, width: 0, height: 0,
      elapsedMs: Date.now() - started, meanCode: [], encoding: '', primaries: '', paper: '',
      tagging: 'linear', via: '', uri: '', galleryError: '', error: reason
    };
  }
}

/**
 * TIFF 那套元数据（v0.33.0 前 5 段；v0.49.0 追加源图参数 5 段）：
 * `make|model|software|description|date_time|exposure|fnum|iso|focal|lens`。
 * 与 JPEG 的 EXIF 同一套字段、同一个拼串规则；竖线分隔是 NAPI 边界的约定。
 */
function tiffMeta(filmId: string, paperId: string, frameFormat: string,
  sourceExif?: SourceExif): string {
  const film = filmId.length > 0 ? findFilm(filmId) : null;
  const filmName = film !== null ? `${film.brand} ${film.name}` : filmId;
  let description = `胶片: ${filmName}`;
  const paper = paperId.length > 0 ? findPaper(paperId) : null;
  if (paper !== null) {
    description += ` × 相纸: ${paper.brand} ${paper.name}`;
  }
  if (frameFormat.length > 0) {
    description += ` · 画幅: ${frameFormat}`;
  }
  const make = sourceExif !== undefined && sourceExif.make !== undefined &&
    sourceExif.make.length > 0 ? sourceExif.make : 'HUAWEI';
  const model = sourceExif !== undefined && sourceExif.model !== undefined &&
    sourceExif.model.length > 0 ? sourceExif.model : 'HUAWEI';
  const dateTime = sourceExif !== undefined && isExifDate(sourceExif.dateTime)
    ? sourceExif.dateTime : exifNow();
  const exposure = sourceExif !== undefined && sourceExif.exposureTime !== undefined
    ? sourceExif.exposureTime : '';
  const fNumber = sourceExif !== undefined && sourceExif.fNumber !== undefined
    ? sourceExif.fNumber : '';
  const iso = sourceExif !== undefined && sourceExif.iso !== undefined
    ? `${sourceExif.iso}` : '';
  const focal = sourceExif !== undefined && sourceExif.focalLength !== undefined
    ? sourceExif.focalLength : '';
  const lens = sourceExif !== undefined && sourceExif.lens !== undefined
    ? sourceExif.lens : '';
  return `${make}|${model}|${exportSoftware()}|${description}|${dateTime}|` +
    `${exposure}|${fNumber}|${iso}|${focal}|${lens}`;
}

/**
 * FR-15：导出 33³ 的 `.cube`（给调色软件用）。
 *
 * 选的是「复用引擎现成表」而不是「ArkTS 按 profile 复算」：`spk_print_lut_table`
 * 回的就是引擎烘焙并校验过的那张 33³ 打印 LUT，数值不可能和预览版偏差，
 * 也不需要把 35937 个格点当成一张假图塞进带颗粒/光晕的空间 pipeline。
 */
export async function exportCube(
  context: common.UIAbilityContext,
  printStock: string,
  logPath: string,
  isCanceled?: () => boolean
): Promise<CubeExportResult> {
  const stamp = timeStamp();
  bindSaveDialogContext(context);
  // 文件名必须 ASCII：NAPI `ExportCube` 走 `is_ascii_path()`，中文名会在 `stage:"args"`
  // 直接返回（与 0.40.0 修的 DI 同一根因）。界面显示名保留中文。
  const stem = `latent_${stamp}_${asciiFileStem(printStock)}_lut33`;
  const name = `潜影_${stamp}_${printStock}_lut33.cube`;
  let path = '';
  try {
    path = uniquePath(`${stagingDir(context)}/${stem}.cube`);
    exportLogInfo(logPath, `CUBE start stock=${printStock} target=${path}`);
    const report = await exportPrintCube(printStock, path);
    if (!report.ok) throw new Error(`${report.stage ?? 'cube'}: ${report.error ?? 'failed'}`);
    const bytes = report.bytes ?? 0;
    // v0.56.6 导出取消：staging 已写完、还没弹保存选择器——删 staging 返回 canceled，
    // 不弹选择器（与 picker 取消同一口径）。
    if (isCanceled !== undefined && isCanceled()) {
      try {
        fs.unlinkSync(path);
      } catch (inner) {
        // 已删除或未创建
      }
      LogService.append(logPath, 'export', `CUBE canceled before save stock=${printStock}`);
      return { ok: true, path: '', name: '', uri: '', bytes: 0, size: report.size ?? 0,
        first: report.first ?? [], canceled: true };
    }
    // 引擎只能写 ASCII 沙箱路径；成品必须由用户选位置落盘。
    let picked = '';
    const outcome = await saveToUserLocation(name, 'text/plain', async (uri: string): Promise<void> => {
      picked = uri;
      copyFileToUri(path, uri);
    }, logPath);
    // 无论成功/取消，staging 都不再保留：它不能成为用户看不见的"导出结果"。
    try {
      fs.unlinkSync(path);
    } catch (error) {
      // 已删除或未创建
    }
    if (outcome === 'canceled') {
      LogService.append(logPath, 'export', `CUBE canceled stock=${printStock}`);
      return { ok: true, path: '', name: '', uri: '', bytes: 0, size: report.size ?? 0,
        first: report.first ?? [], canceled: true };
    }
    if (outcome === 'failed') throw new Error('保存到所选位置失败');
    const result: CubeExportResult = {
      ok: true,
      path: '',
      name: name,
      uri: picked,
      bytes: bytes,
      size: report.size ?? 0,
      first: report.first ?? []
    };
    LogService.append(logPath, 'export',
      `CUBE saved uri=${picked} stock=${printStock} size=${result.size} bytes=${bytes}`);
    return result;
  } catch (error) {
    if (path.length > 0) {
      try {
        fs.unlinkSync(path);
      } catch (inner) {
        // 文件可能根本没建出来
      }
    }
    const message = messageOf(error);
    const reason = exportFailReason(error);
    exportLogError(logPath,
      `CUBE failed reason=${reason} code=${errnoOf(error)} error=${message} ` +
      `stock=${printStock} target=${path.length > 0 ? path : '<none>'}`);
    return { ok: false, path: '', name: '', bytes: 0, size: 0, first: [], error: reason };
  }
}

function messageOf(error: Error): string {
  return error instanceof Error ? error.message : `${error}`;
}
