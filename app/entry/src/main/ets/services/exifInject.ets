/**
 * 做什么：往 JPEG 里写最小但完整的 EXIF APP1 段，并提供从源图读原始 EXIF 的入口。
 * 依赖谁：@kit.ImageKit（仅 `readExifFromSource` 用）、model/jpegBinary（纯字节层）。
 * 被谁用：services/exportService（单张 JPEG 导出）、tests/arkts/exifInject.test.mjs。
 *
 * ★ 底层段链与 TIFF/IFD 编解码已收口到 `model/jpegBinary`，与 `model/iccInject` 共用一套纯字节原语；
 *   本文件只负责摄影师刚需字段（曝光/光圈/ISO/焦距/镜头/拍摄时间）装配与源图读取。
 * ★ 段序：SOI → APP0(JFIF) → APP1(Exif) → APP2(ICC) → 其余。APP1 插在 APP0 之后、
 *   已有的 APP2 之前；重复调用会替换旧 APP1，不会叠加。
 * ★ 读不到就不写：`readExifFromSource` 对每个字段单独 try，缺字段返回 undefined，
 *   `injectExif` 只序列化有值的字段——绝不拿默认值冒充拍摄参数。
 */

import { image } from '@kit.ImageKit';
import type { SourceExif } from './exifReader';
import {
  EXIF_HEADER,
  MARKER_APP0,
  MARKER_APP1,
  TYPE_ASCII,
  TYPE_LONG,
  TYPE_RATIONAL,
  TYPE_SHORT,
  TYPE_UNDEFINED,
  asciiZ,
  assembleJpeg,
  buildTiffFromIfds,
  extractExifTiff,
  forEachSegment,
  isJpeg,
  le16,
  le32,
  matchAt,
  parseExifIfds,
  readExifShort,
  readExifString,
  userCommentData,
  wrapExifApp1
} from '../model/jpegBinary';
import type { IfdEntry, ParsedExifEntry } from '../model/jpegBinary';

export type { ParsedExifEntry };

/** 默认软件标识（Sprint C1-b 约定）。 */
const DEFAULT_SOFTWARE = 'LATENT 0.48';
/** 默认厂商（EXIF Make）。 */
const DEFAULT_MAKE = 'HUAWEI';

/** 一个有理数（曝光时间/光圈/焦距）。 */
export interface ExifRational {
  num: number;
  den: number;
}

/**
 * 写进 APP1 的字段集。全部可选字段缺失时不写；`make` 恒为 HUAWEI，
 * `model` 用源机型（读不到时回落 HUAWEI）。
 */
export interface ExifMeta {
  make: string;
  model: string;
  software: string;
  /** `YYYY:MM:DD HH:MM:SS`（EXIF 本地时间格式）。 */
  dateTimeOriginal?: string;
  description?: string;
  exposureTime?: ExifRational;
  fNumber?: ExifRational;
  iso?: number;
  focalLength?: ExifRational;
  width?: number;
  height?: number;
  userComment?: string;
  /** 镜头型号（LensModel 0xA434），源图有才写。 */
  lensModel?: string;
  /** 1 = sRGB（默认）。 */
  colorSpace?: number;
}

/** 是否 JPEG（SOI `FF D8`）。 */
export function isJpegBytes(bytes: Uint8Array): boolean {
  return isJpeg(bytes);
}

/** RATIONAL：两个 LONG，小端。 */
function rational(r: ExifRational): number[] {
  const num = Math.max(0, Math.round(r.num));
  const den = Math.max(1, Math.round(r.den));
  const out = le32(num);
  const tail = le32(den);
  for (let i = 0; i < tail.length; i++) {
    out.push(tail[i]);
  }
  return out;
}

function asciiEntry(tag: number, value: string | undefined): IfdEntry | null {
  if (value === undefined || value.length === 0) {
    return null;
  }
  const data = asciiZ(value);
  return { tag: tag, kind: TYPE_ASCII, count: data.length, data: data };
}

/**
 * 拼 TIFF 块（不含 `Exif\0\0` 前缀）：0th IFD + Exif 子 IFD。
 *
 * 0th IFD：Make/Model/Software/DateTime/ImageDescription/Orientation/分辨率/Exif 指针。
 * Exif 子 IFD：ExposureTime/FNumber/ISOSpeedRatings/DateTimeOriginal/FocalLength/
 *              ColorSpace/PixelXDimension/PixelYDimension/UserComment。
 * 注：EXIF 规范把 DateTimeOriginal(0x9003) 放在子 IFD，0th 里是 DateTime(0x0132)；
 * 两个都写，读图软件按各自习惯都能拿到时间。
 */
export function buildExifTiff(meta: ExifMeta): Uint8Array {
  const make = meta.make.length > 0 ? meta.make : DEFAULT_MAKE;
  const model = meta.model.length > 0 ? meta.model : DEFAULT_MAKE;
  const software = meta.software.length > 0 ? meta.software : DEFAULT_SOFTWARE;

  const ifd0: IfdEntry[] = [];
  const desc = asciiEntry(0x010E, meta.description);
  if (desc !== null) {
    ifd0.push(desc);
  }
  ifd0.push({ tag: 0x010F, kind: TYPE_ASCII, count: asciiZ(make).length, data: asciiZ(make) });
  ifd0.push({ tag: 0x0110, kind: TYPE_ASCII, count: asciiZ(model).length, data: asciiZ(model) });
  ifd0.push({ tag: 0x0112, kind: TYPE_SHORT, count: 1, data: le16(1) });
  ifd0.push({ tag: 0x011A, kind: TYPE_RATIONAL, count: 1, data: rational({ num: 72, den: 1 }) });
  ifd0.push({ tag: 0x011B, kind: TYPE_RATIONAL, count: 1, data: rational({ num: 72, den: 1 }) });
  ifd0.push({ tag: 0x0128, kind: TYPE_SHORT, count: 1, data: le16(2) });
  ifd0.push({ tag: 0x0131, kind: TYPE_ASCII, count: asciiZ(software).length, data: asciiZ(software) });
  const dt = asciiEntry(0x0132, meta.dateTimeOriginal);
  if (dt !== null) {
    ifd0.push(dt);
  }
  ifd0.push({ tag: 0x8769, kind: TYPE_LONG, count: 1, data: [0, 0, 0, 0] });

  const exifIfd: IfdEntry[] = [];
  if (meta.exposureTime !== undefined) {
    exifIfd.push({ tag: 0x829A, kind: TYPE_RATIONAL, count: 1, data: rational(meta.exposureTime) });
  }
  if (meta.fNumber !== undefined) {
    exifIfd.push({ tag: 0x829D, kind: TYPE_RATIONAL, count: 1, data: rational(meta.fNumber) });
  }
  if (meta.iso !== undefined && meta.iso > 0) {
    exifIfd.push({ tag: 0x8827, kind: TYPE_SHORT, count: 1, data: le16(meta.iso) });
  }
  const dto = asciiEntry(0x9003, meta.dateTimeOriginal);
  if (dto !== null) {
    exifIfd.push(dto);
  }
  if (meta.focalLength !== undefined) {
    exifIfd.push({ tag: 0x920A, kind: TYPE_RATIONAL, count: 1, data: rational(meta.focalLength) });
  }
  const lens = asciiEntry(0xA434, meta.lensModel);
  if (lens !== null) {
    exifIfd.push(lens);
  }
  if (meta.userComment !== undefined && meta.userComment.length > 0) {
    const comment = userCommentData(meta.userComment);
    exifIfd.push({ tag: 0x9286, kind: TYPE_UNDEFINED, count: comment.length, data: comment });
  }
  exifIfd.push({
    tag: 0xA001, kind: TYPE_SHORT, count: 1,
    data: le16(meta.colorSpace !== undefined ? meta.colorSpace : 1)
  });
  if (meta.width !== undefined && meta.width > 0) {
    exifIfd.push({ tag: 0xA002, kind: TYPE_LONG, count: 1, data: le32(meta.width) });
  }
  if (meta.height !== undefined && meta.height > 0) {
    exifIfd.push({ tag: 0xA003, kind: TYPE_LONG, count: 1, data: le32(meta.height) });
  }

  return buildTiffFromIfds(ifd0, exifIfd);
}

/** 把 TIFF 块包成完整 APP1 段（`FF E1` + 2 字节长度 + `Exif\0\0` + TIFF）。 */
export function buildExifSegment(meta: ExifMeta): Uint8Array | null {
  return wrapExifApp1(buildExifTiff(meta));
}

/**
 * 插入/替换 APP1(Exif)：SOI → 原有 APP0 → 新 APP1 → 其余段 → 熵数据。
 * 旧的 APP1/Exif 被丢掉（幂等）；APP2(ICC) 原样保留，自然排在新 APP1 之后。
 * 返回新 ArrayBuffer；非 JPEG 或段超长时原样返回入参。
 */
export function injectExif(jpeg: ArrayBuffer, meta: ExifMeta): ArrayBuffer {
  const bytes = new Uint8Array(jpeg);
  if (!isJpegBytes(bytes)) {
    return jpeg;
  }
  const seg = buildExifSegment(meta);
  if (seg === null) {
    return jpeg;
  }

  const pre: Uint8Array[] = [];
  const post: Uint8Array[] = [];
  let leadingApp0 = true;
  const tail = forEachSegment(bytes, (marker: number, at: number, segLen: number): void => {
    const oldExif = marker === MARKER_APP1 && matchAt(bytes, at + 4, EXIF_HEADER);
    if (oldExif) {
      return;
    }
    const part = bytes.subarray(at, at + 2 + segLen);
    if (leadingApp0 && marker === MARKER_APP0) {
      pre.push(part);
    } else {
      leadingApp0 = false;
      post.push(part);
    }
  });
  const out = assembleJpeg(pre, [seg], post, bytes.subarray(tail));
  return out.buffer as ArrayBuffer;
}

// ————————————————————————— 回读（测试/自检） —————————————————————————

/** 取第一个 APP1/Exif 的 TIFF 块；没有返回 null。 */
export function exifTiffOf(jpeg: Uint8Array): Uint8Array | null {
  return extractExifTiff(jpeg);
}

/** 解析 0th IFD + Exif 子 IFD 的全部字段（按出现顺序）。 */
export function parseExifTiff(tiff: Uint8Array): ParsedExifEntry[] {
  return parseExifIfds(tiff);
}

/** 取 ASCII/UNDEFINED 字段的字符串值（UTF-8 解码，去掉结尾 NUL）。 */
export function exifStringOf(entries: ParsedExifEntry[], tag: number): string {
  return readExifString(entries, tag);
}

/** 取 SHORT 字段值。 */
export function exifShortOf(entries: ParsedExifEntry[], tag: number): number {
  return readExifShort(entries, tag);
}

// ————————————————————————— 从源图读 EXIF —————————————————————————

function emptyMeta(): ExifMeta {
  return { make: '', model: '', software: '' };
}

/**
 * 源图 EXIF（`SourceExif`）→ APP1 写入字段（`ExifMeta`）。
 * 有真实值用真实值，缺失字段保留 `base` 的回落值（Make=HUAWEI 等）。
 */
export function exifMetaFromSource(source: SourceExif, base: ExifMeta): ExifMeta {
  const meta: ExifMeta = {
    make: source.make !== undefined && source.make.length > 0 ? source.make : base.make,
    model: source.model !== undefined && source.model.length > 0 ? source.model : base.model,
    software: base.software,
    dateTimeOriginal: source.dateTime !== undefined && source.dateTime.length > 0
      ? source.dateTime : base.dateTimeOriginal,
    description: base.description,
    exposureTime: parseRational(source.exposureTime !== undefined ? source.exposureTime : ''),
    fNumber: parseRational(source.fNumber !== undefined ? source.fNumber : ''),
    iso: source.iso !== undefined && source.iso > 0 ? source.iso : base.iso,
    focalLength: parseRational(source.focalLength !== undefined ? source.focalLength : ''),
    width: base.width,
    height: base.height,
    userComment: base.userComment,
    lensModel: source.lens !== undefined && source.lens.length > 0 ? source.lens : base.lensModel,
    colorSpace: base.colorSpace
  };
  if (meta.exposureTime === undefined) {
    meta.exposureTime = base.exposureTime;
  }
  if (meta.fNumber === undefined) {
    meta.fNumber = base.fNumber;
  }
  if (meta.focalLength === undefined) {
    meta.focalLength = base.focalLength;
  }
  return meta;
}

/** 字符串 → 有理数：支持 `1/125`、`0.008`、`4.5`、`35/10`。失败返回 undefined。 */
export function parseRational(text: string): ExifRational | undefined {
  const s = text.trim();
  if (s.length === 0) {
    return undefined;
  }
  const slash = s.indexOf('/');
  if (slash > 0) {
    const num = Number(s.substring(0, slash));
    const den = Number(s.substring(slash + 1));
    if (!Number.isFinite(num) || !Number.isFinite(den) || den === 0) {
      return undefined;
    }
    return { num: Math.round(num), den: Math.round(den) };
  }
  const v = Number(s);
  if (!Number.isFinite(v) || v <= 0) {
    return undefined;
  }
  // 小数转成整数比：分母 10000，再约分。
  let num = Math.round(v * 10000);
  let den = 10000;
  while (num > 0 && num % 10 === 0 && den % 10 === 0) {
    num /= 10;
    den /= 10;
  }
  return { num: num, den: den };
}

function propOf(props: Record<image.PropertyKey, string | null>, key: image.PropertyKey): string {
  const v = props[key];
  return v === null || v === undefined ? '' : v;
}

/**
 * 从源图（图库 uri / 文件 uri / 沙箱路径）读原始 EXIF。
 * 每个字段独立读取，失败或缺失都留空；绝不编造。
 */
export async function readExifFromSource(uri: string): Promise<ExifMeta> {
  const meta = emptyMeta();
  if (uri.length === 0) {
    return meta;
  }
  let source: image.ImageSource | null = null;
  try {
    source = image.createImageSource(uri);
    const keys: image.PropertyKey[] = [
      image.PropertyKey.MAKE,
      image.PropertyKey.MODEL,
      image.PropertyKey.SOFTWARE,
      image.PropertyKey.DATE_TIME_ORIGINAL,
      image.PropertyKey.EXPOSURE_TIME,
      image.PropertyKey.F_NUMBER,
      image.PropertyKey.ISO_SPEED_RATINGS,
      image.PropertyKey.FOCAL_LENGTH,
      image.PropertyKey.PIXEL_X_DIMENSION,
      image.PropertyKey.PIXEL_Y_DIMENSION,
      image.PropertyKey.IMAGE_DESCRIPTION
    ];
    const props = await source.getImageProperties(keys);
    meta.make = propOf(props, image.PropertyKey.MAKE);
    meta.model = propOf(props, image.PropertyKey.MODEL);
    meta.software = propOf(props, image.PropertyKey.SOFTWARE);
    meta.dateTimeOriginal = propOf(props, image.PropertyKey.DATE_TIME_ORIGINAL);
    meta.description = propOf(props, image.PropertyKey.IMAGE_DESCRIPTION);
    meta.exposureTime = parseRational(propOf(props, image.PropertyKey.EXPOSURE_TIME));
    meta.fNumber = parseRational(propOf(props, image.PropertyKey.F_NUMBER));
    meta.focalLength = parseRational(propOf(props, image.PropertyKey.FOCAL_LENGTH));
    const iso = Number(propOf(props, image.PropertyKey.ISO_SPEED_RATINGS));
    if (Number.isFinite(iso) && iso > 0) {
      meta.iso = Math.round(iso);
    }
    const w = Number(propOf(props, image.PropertyKey.PIXEL_X_DIMENSION));
    const h = Number(propOf(props, image.PropertyKey.PIXEL_Y_DIMENSION));
    if (Number.isFinite(w) && w > 0) {
      meta.width = Math.round(w);
    }
    if (Number.isFinite(h) && h > 0) {
      meta.height = Math.round(h);
    }
    return meta;
  } catch (error) {
    return emptyMeta();
  } finally {
    if (source !== null) {
      try {
        await source.release();
      } catch (error) {
        // 已经释放
      }
    }
  }
}
