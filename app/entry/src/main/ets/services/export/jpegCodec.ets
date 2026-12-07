/**
 * 做什么：JPEG 底层编解码与元数据段写入——RGBA→PixelMap、等比缩放、原生 4:4:4 编码与系统 4:2:0 回落、
 *         APP1(EXIF) + APP2(ICC) 注入、自检与落盘字节核验。
 * 依赖谁：@kit.AbilityKit、@kit.ImageKit、@kit.CoreFileKit、services/logService、model/colorSpace、
 *         model/iccInject、services/exifInject、services/exifExport、services/iccService、
 *         services/engineService、services/export/exportCommon。
 * 被谁用：services/export/jpegExporter、services/exportService。
 *
 * 色彩：会话参数里 input/output 都是 sRGB，`<logPath>.rgba` 里是 CCTF 编码后的
 * 8bit sRGB，**直接打包 JPEG**，这里绝不做二次色彩转换。
 * `ImagePacker` 的 `PackingOption` 没有 ICC 字段，所以编码后要往 JPEG 里写 APP2
 * `ICC_PROFILE` 段：原生编码器直接在段链里写；回落系统编码器时由 `model/iccInject`
 * 补。profile 按工作色域选（sRGB / Display P3），没有真 profile 的色域宁可不带
 * ——贴错标签比不带标签更糟。
 */
import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { LogService } from '../logService';
import { OUTPUT_COLOR_SPACE } from '../../model/colorSpace';
import { APP_KEY } from '../../model/appKeys';
import { JpegInspect, injectMetadata, inspectJpeg } from '../../model/iccInject';
import { ExifMeta, buildExifTiff, injectExif, readExifFromSource } from '../exifInject';
import { buildExportExifMeta } from '../exifExport';
import { profileForSpace } from '../iccService';
import { encodeJpeg444Native } from '../engineService';
import { ExportRequest, ExportSource, exifNow, exportLogInfo, messageOf } from './exportCommon';

/** 最近一次导出的自检结果；null = 本次进程还没导出过（供导出日志使用）。 */
let lastInspect: JpegInspect | null = null;

export function getLastJpegInspect(): JpegInspect | null {
  return lastInspect;
}

/**
 * `<logPath>.rgba` → PixelMap。
 * 3400 档约 3400×2267×4 ≈ 30.8 MB：一次 `readSync` 读进内存可接受——分块读只是把
 * 同一份字节抄进另一个缓冲区，峰值反而多一份，且 PixelMap 创建时还要再拷一次。
 */
export async function pixelMapFromRgba(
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
 * 把 PixelMap 等比缩放到目标长边（放大或缩小）。
 * 先 `readPixelsToBuffer` 拷一份可编辑副本再 `scale()`，否则会把画布自己在用的
 * PixelMap 改大/改小，画布跟随缩放后就回不去了。
 */
export async function scalePixelMapToLongEdge(
  src: image.PixelMap,
  longEdge: number
): Promise<image.PixelMap> {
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
 * 导出 JPEG 的 ICC 标签：必须描述**像素实际所在的色域**，也就是引擎的输出色域。
 *
 * ★ v0.54.0 审计 E2：原来按**输入**色域贴标签。引擎输出恒为 `OUTPUT_COLOR_SPACE`（sRGB，
 *   见 model/colorSpace.ets），于是设置成 Display P3 时 sRGB 像素被贴上 P3 profile，
 *   色彩管理的看图软件会把它解释得过饱和；Adobe RGB / ProPhoto 则干脆不带标签。
 *   `inputSpace` 参数保留只为不改调用方签名，已不参与判断。
 */
export function iccForExport(context: common.UIAbilityContext, inputSpace?: string): Uint8Array | null {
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
export async function packBytes(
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
  const v = AppStorage.get<boolean>(APP_KEY.NATIVE_JPEG);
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
  void packer;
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
export async function buildExifMeta(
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

/**
 * 写 fd 并核字节数。
 *
 * M4：`fs.writeSync` 的返回值是「实际写了多少」，v0.34.1 之前完全没看——
 * 磁盘满 / 配额被掐 / fd 中途失效时，短写不会报错，于是我们会把一张
 * 半截 JPEG 当成成功导出（图库里就是一张打不开的图，或者 `exports/` 里是个坏文件）。
 * 短写一律当失败，交给调用方走回滚（删文件 / 删资产）。
 */
export function writeSyncChecked(fd: number, buf: ArrayBuffer): number {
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
export async function packToFd(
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

/** 编码进文件并返回字节数；失败时删掉半截文件（PRD §7.6：不留半张图）。 */
export async function writeJpeg(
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
