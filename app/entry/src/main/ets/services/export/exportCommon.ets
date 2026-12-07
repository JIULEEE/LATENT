/**
 * 做什么：导出链公共契约与基础工具（类型定义、LatentExport 日志、错误翻译、staging 路径与 TIFF 元数据装配）。
 * 依赖谁：@kit.AbilityKit、@kit.BasicServicesKit、@kit.CoreFileKit、@kit.ImageKit、@kit.PerformanceAnalysisKit、
 *         services/logService、services/exifExport、services/exifReader、model/materials。
 * 被谁用：services/export/{galleryAssets,jpegCodec,jpegExporter,tiffDngExporter,lutExporter}、services/exportService。
 */
import { bundleManager, common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { LogService } from '../logService';
import { isExifDate } from '../exifExport';
import type { SourceExif } from '../exifReader';
import { findFilm, findPaper } from '../../model/materials';

/**
 * F4：导出链的 hilog 口径。`LatentExport` + `0xA100` 与 App 其它域（`cardService.ets:21`）一致，
 * 真机一条命令就能抓全：`hdc shell hilog -T LatentExport`。
 * 日志同时写进会话日志文件（`LogService`）——hilog 会被环形缓冲冲掉，文件不会。
 */
const EXPORT_DOMAIN = 0xA100;
const EXPORT_TAG = 'LatentExport';

export function exportLogInfo(logPath: string, detail: string): void {
  LogService.append(logPath, 'export', detail);
  if (hilog.isLoggable(EXPORT_DOMAIN, EXPORT_TAG, hilog.LogLevel.INFO)) {
    hilog.info(EXPORT_DOMAIN, EXPORT_TAG, '%{public}s', detail);
  }
}

export function exportLogError(logPath: string, detail: string): void {
  LogService.append(logPath, 'export', detail);
  if (hilog.isLoggable(EXPORT_DOMAIN, EXPORT_TAG, hilog.LogLevel.ERROR)) {
    hilog.error(EXPORT_DOMAIN, EXPORT_TAG, '%{public}s', detail);
  }
}

export function messageOf(error: Error): string {
  return error instanceof Error ? error.message : `${error}`;
}

/** 错误码（errno / BusinessError.code）：拿不到就是 -1，不要瞎编一个 0。 */
export function errnoOf(error: Error): number {
  const code = (error as BusinessError).code;
  return code === undefined || code === null ? -1 : code;
}

/** 相册失败 → 人话前缀。201/401/13900012 都是「没拿到临时授权」。 */
export function galleryFailReason(code: number): string {
  if (code === 201 || code === 401 || code === 13900012) return '相册未授权';
  if (code === 13900001 || code === 13900011) return '相册服务不可用';
  return '相册不可写';
}

/**
 * DI / `.cube` 失败 → 用户可读原因。原始 stage / errno / 异常文本只进日志：
 * 把 `digital_intermediate: ...` 这种 NAPI 原文弹给用户没有意义（华为审核反馈项）。
 */
export function exportFailReason(error: Error): string {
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

function pad2(value: number): string {
  return value < 10 ? `0${value}` : `${value}`;
}

function pad3(value: number): string {
  if (value < 10) return `00${value}`;
  return value < 100 ? `0${value}` : `${value}`;
}

/**
 * 时间戳：`YYYYMMDD_HHmmssSSS`。
 *
 * M4：v0.34.1 之前只到秒——连拍/反复导出同一张，同一秒内的第二次导出会命中同名文件，
 * 而 `writeJpeg` 用的是 `TRUNC`，于是后一张直接把前一张覆盖掉（相册那边因为每次都建新资产
 * 反而看不出来，`exports/` 里的副本却默默少了一张）。加毫秒后同秒重名的概率可以忽略；
 * 万一还是重名，`uniquePath` 再用序号兜一层。
 */
export function timeStamp(): string {
  const now = new Date();
  return `${now.getFullYear()}${pad2(now.getMonth() + 1)}${pad2(now.getDate())}` +
    `_${pad2(now.getHours())}${pad2(now.getMinutes())}${pad2(now.getSeconds())}${pad3(now.getMilliseconds())}`;
}

/**
 * 应用内 staging 目录：引擎只能写沙箱路径（NAPI 要求 ASCII），所以先落这里，
 * 再由保存选择器复制到用户选定位置。**它不再是用户可见的导出落点**。
 *
 * API 26 上沙箱目录仍可写，但 mkdir 失败（配额满 / 目录被占成普通文件）以前会被
 * 静默吞掉，后面变成「引擎写不进去」的模糊失败。这里显式验证，让调用方拿到
 * `exports dir unavailable`，toast 才能报「临时文件写入失败（应用目录不可写）」。
 */
export function stagingDir(context: common.UIAbilityContext): string {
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
 * 同名文件已存在时加 `_2` / `_3`… 序号（M4 的第二道保险）。
 *
 * 第一道是文件名带毫秒，但仍然可能撞：同一毫秒内连点两次导出、或者 `exports/` 里
 * 早就有上一次（甚至上一个版本）留下的同名文件。`writeJpeg` 用的是 `TRUNC`，
 * 直接写就会把旧的覆盖成新的——所以写之前先找一个没用过的名字。
 */
export function uniquePath(path: string): string {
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

/**
 * 只留下能安全穿过 NAPI 的字符。
 *
 * 根因在这里（F4）：`napi_init.cpp:86 is_ascii_path()` 逐字节要求 `0x20..0x7e`，
 * 旧文件名用中文 `潜影_` 前缀，UTF-8 字节全部 >0x7e，于是引擎在 `stage:"args"` 就返回，
 * 一个字节都没写。文件名只能 ASCII，中文只留在**界面显示名**里。
 */
export function asciiFileStem(input: string): string {
  let out = '';
  for (let i = 0; i < input.length; i++) {
    const code = input.charCodeAt(i);
    out += code >= 0x21 && code <= 0x7e ? input.charAt(i) : '_';
  }
  return out.length > 0 ? out : 'film';
}

/** 日志用：拿不到就返回 -1，别把「读不到大小」当成 0 字节。 */
export function srcBytesOf(path: string): number {
  try {
    return fs.statSync(path).size;
  } catch (error) {
    return -1;
  }
}

/** 安全删临时文件：已删或未创建时不抛。 */
export function unlinkQuietly(path: string): void {
  if (path.length === 0) return;
  try {
    fs.unlinkSync(path);
  } catch (error) {
    // 已删除或未创建
  }
}

/** `潜影 v<versionName>`。取不到包信息时只写品牌——编一个版本号比留空更糟。 */
export function exportSoftware(): string {
  try {
    const info = bundleManager.getBundleInfoForSelfSync(
      bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
    return `潜影 v${info.versionName}`;
  } catch (error) {
    return '潜影';
  }
}

/** EXIF 的日期是本地时间 `YYYY:MM:DD HH:mm:ss`（规范里没有时区字段）。 */
export function exifNow(): string {
  const now = new Date();
  return `${now.getFullYear()}:${pad2(now.getMonth() + 1)}:${pad2(now.getDate())} ` +
    `${pad2(now.getHours())}:${pad2(now.getMinutes())}:${pad2(now.getSeconds())}`;
}

/**
 * TIFF 那套元数据（v0.33.0 前 5 段；v0.49.0 追加源图参数 5 段）：
 * `make|model|software|description|date_time|exposure|fnum|iso|focal|lens`。
 * 与 JPEG 的 EXIF 同一套字段、同一个拼串规则；竖线分隔是 NAPI 边界的约定。
 */
export function tiffMeta(filmId: string, paperId: string, frameFormat: string,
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
