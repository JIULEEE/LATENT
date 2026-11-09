/**
 * 做什么：往 JPEG 里写最小但完整的 EXIF APP1 段，并提供从源图读原始 EXIF 的入口。
 * 依赖谁：@kit.ImageKit（仅 `readExifFromSource` 用）；纯拼字节部分不依赖任何 Kit。
 * 被谁用：services/exportService（单张 JPEG 导出）、tests/arkts/exifInject.test.mjs。
 *
 * ★ 为什么不复用 `model/iccInject`：那边的 EXIF 是 v0.33.0 的展示型最小集
 *   （没有曝光/光圈/ISO/焦距）。这里补的是摄影师的刚需字段：相机、镜头参数、
 *   拍摄时间。两边都保持"手写 APP1、不引第三方库"的风格，字节层互不依赖。
 * ★ 段序：SOI → APP0(JFIF) → APP1(Exif) → APP2(ICC) → 其余。APP1 插在 APP0 之后、
 *   已有的 APP2 之前；重复调用会替换旧 APP1，不会叠加。
 * ★ 读不到就不写：`readExifFromSource` 对每个字段单独 try，缺字段返回 undefined，
 *   `injectExif` 只序列化有值的字段——绝不拿默认值冒充拍摄参数。
 */

import { image } from '@kit.ImageKit';
import type { SourceExif } from './exifReader';

/** APP1 标记。 */
const MARKER_APP1 = 0xE1;
/** APP0 标记（JFIF）。 */
const MARKER_APP0 = 0xE0;
/** 段内标识：6 字节 `Exif\0\0`。 */
const EXIF_HEADER = [0x45, 0x78, 0x69, 0x66, 0x00, 0x00];
/** 默认软件标识（Sprint C1-b 约定）。 */
const DEFAULT_SOFTWARE = 'LATENT 0.48';
/** 默认厂商（EXIF Make）。 */
const DEFAULT_MAKE = 'HUAWEI';

/** TIFF 字段类型（EXIF 2.32 表 5）。 */
const TYPE_ASCII = 2;
const TYPE_SHORT = 3;
const TYPE_LONG = 4;
const TYPE_RATIONAL = 5;
const TYPE_UNDEFINED = 7;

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

interface IfdEntry {
  tag: number;
  kind: number;
  count: number;
  data: number[];
}

/** 是否 JPEG（SOI `FF D8`）。 */
export function isJpegBytes(bytes: Uint8Array): boolean {
  return bytes.length > 3 && bytes[0] === 0xFF && bytes[1] === 0xD8;
}

function le16(v: number): number[] {
  return [v & 0xFF, (v >> 8) & 0xFF];
}

function le32(v: number): number[] {
  return [v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >>> 24) & 0xFF];
}

/** UTF-8 编码（ArkTS 无全局 TextEncoder，Node 里又要能跑）。 */
function utf8Bytes(s: string): number[] {
  const out: number[] = [];
  for (let i = 0; i < s.length; i++) {
    let c = s.charCodeAt(i);
    if (c >= 0xD800 && c <= 0xDBFF && i + 1 < s.length) {
      const low = s.charCodeAt(i + 1);
      if (low >= 0xDC00 && low <= 0xDFFF) {
        c = 0x10000 + ((c - 0xD800) << 10) + (low - 0xDC00);
        i++;
      }
    }
    if (c < 0x80) {
      out.push(c);
    } else if (c < 0x800) {
      out.push(0xC0 | (c >> 6), 0x80 | (c & 0x3F));
    } else if (c < 0x10000) {
      out.push(0xE0 | (c >> 12), 0x80 | ((c >> 6) & 0x3F), 0x80 | (c & 0x3F));
    } else {
      out.push(0xF0 | (c >> 18), 0x80 | ((c >> 12) & 0x3F),
        0x80 | ((c >> 6) & 0x3F), 0x80 | (c & 0x3F));
    }
  }
  return out;
}

/** ASCII 值必须 NUL 结尾；内嵌 NUL 换成空格，避免读者提前截断。 */
function asciiZ(s: string): number[] {
  const b = utf8Bytes(s);
  for (let i = 0; i < b.length; i++) {
    if (b[i] === 0) b[i] = 0x20;
  }
  b.push(0);
  return b;
}

/** RATIONAL：两个 LONG，小端。 */
function rational(r: ExifRational): number[] {
  const num = Math.max(0, Math.round(r.num));
  const den = Math.max(1, Math.round(r.den));
  const out = le32(num);
  const tail = le32(den);
  for (let i = 0; i < tail.length; i++) out.push(tail[i]);
  return out;
}

/** 一条 IFD 的字节长度：条目表 + next 指针 + 溢出值区（奇数补 1 字节）。 */
function ifdSize(entries: IfdEntry[]): number {
  let tail = 0;
  for (let i = 0; i < entries.length; i++) {
    const n = entries[i].data.length;
    if (n > 4) tail += n + (n % 2);
  }
  return 2 + entries.length * 12 + 4 + tail;
}

/**
 * 序列化一个 IFD。值 ≤ 4 字节内联，否则写相对 TIFF 头的偏移。
 * 条目按 tag 升序（EXIF 规范要求）。
 */
function serializeIfd(entries: IfdEntry[], at: number, next: number): number[] {
  const sorted = entries.slice();
  sorted.sort((a: IfdEntry, b: IfdEntry): number => a.tag - b.tag);
  const out: number[] = [];
  const tail: number[] = [];
  const base = at + 2 + sorted.length * 12 + 4;
  const count16 = le16(sorted.length);
  out.push(count16[0], count16[1]);
  for (let i = 0; i < sorted.length; i++) {
    const e = sorted[i];
    const tag = le16(e.tag);
    const kind = le16(e.kind);
    const cnt = le32(e.count);
    out.push(tag[0], tag[1], kind[0], kind[1], cnt[0], cnt[1], cnt[2], cnt[3]);
    if (e.data.length <= 4) {
      for (let k = 0; k < 4; k++) {
        out.push(k < e.data.length ? e.data[k] : 0);
      }
    } else {
      const off = le32(base + tail.length);
      out.push(off[0], off[1], off[2], off[3]);
      for (let k = 0; k < e.data.length; k++) {
        tail.push(e.data[k]);
      }
      if (e.data.length % 2 === 1) tail.push(0);
    }
  }
  const nx = le32(next);
  out.push(nx[0], nx[1], nx[2], nx[3]);
  for (let k = 0; k < tail.length; k++) {
    out.push(tail[k]);
  }
  return out;
}

function asciiEntry(tag: number, value: string | undefined): IfdEntry | null {
  if (value === undefined || value.length === 0) return null;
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
  if (desc !== null) ifd0.push(desc);
  ifd0.push({ tag: 0x010F, kind: TYPE_ASCII, count: asciiZ(make).length, data: asciiZ(make) });
  ifd0.push({ tag: 0x0110, kind: TYPE_ASCII, count: asciiZ(model).length, data: asciiZ(model) });
  ifd0.push({ tag: 0x0112, kind: TYPE_SHORT, count: 1, data: le16(1) });
  ifd0.push({ tag: 0x011A, kind: TYPE_RATIONAL, count: 1, data: rational({ num: 72, den: 1 }) });
  ifd0.push({ tag: 0x011B, kind: TYPE_RATIONAL, count: 1, data: rational({ num: 72, den: 1 }) });
  ifd0.push({ tag: 0x0128, kind: TYPE_SHORT, count: 1, data: le16(2) });
  ifd0.push({ tag: 0x0131, kind: TYPE_ASCII, count: asciiZ(software).length, data: asciiZ(software) });
  const dt = asciiEntry(0x0132, meta.dateTimeOriginal);
  if (dt !== null) ifd0.push(dt);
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
  if (dto !== null) exifIfd.push(dto);
  if (meta.focalLength !== undefined) {
    exifIfd.push({ tag: 0x920A, kind: TYPE_RATIONAL, count: 1, data: rational(meta.focalLength) });
  }
  const lens = asciiEntry(0xA434, meta.lensModel);
  if (lens !== null) exifIfd.push(lens);
  if (meta.userComment !== undefined && meta.userComment.length > 0) {
    // UserComment 是 UNDEFINED + 8 字节字符集头 "ASCII\0\0\0"。
    const comment: number[] = [0x41, 0x53, 0x43, 0x49, 0x49, 0, 0, 0];
    const body = utf8Bytes(meta.userComment);
    for (let i = 0; i < body.length; i++) comment.push(body[i]);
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

  const ifd0At = 8;
  const exifAt = ifd0At + ifdSize(ifd0);
  for (let i = 0; i < ifd0.length; i++) {
    if (ifd0[i].tag === 0x8769) {
      ifd0[i].data = le32(exifAt);
    }
  }
  const head = serializeIfd(ifd0, ifd0At, 0);
  const sub = serializeIfd(exifIfd, exifAt, 0);
  const out = new Uint8Array(8 + head.length + sub.length);
  out[0] = 0x49;  // 'I'
  out[1] = 0x49;  // 'I'（小端）
  out[2] = 42;
  out[3] = 0;
  const first = le32(ifd0At);
  out[4] = first[0];
  out[5] = first[1];
  out[6] = first[2];
  out[7] = first[3];
  for (let i = 0; i < head.length; i++) out[8 + i] = head[i];
  for (let i = 0; i < sub.length; i++) out[8 + head.length + i] = sub[i];
  return out;
}

/** 把 TIFF 块包成完整 APP1 段（`FF E1` + 2 字节长度 + `Exif\0\0` + TIFF）。 */
export function buildExifSegment(meta: ExifMeta): Uint8Array | null {
  const tiff = buildExifTiff(meta);
  const total = 2 + EXIF_HEADER.length + tiff.length;
  if (total > 0xFFFF) return null;
  const out = new Uint8Array(2 + total);
  out[0] = 0xFF;
  out[1] = MARKER_APP1;
  out[2] = (total >> 8) & 0xFF;
  out[3] = total & 0xFF;
  for (let k = 0; k < EXIF_HEADER.length; k++) out[4 + k] = EXIF_HEADER[k];
  out.set(tiff, 4 + EXIF_HEADER.length);
  return out;
}

/** 段链遍历：对每个段回调 (marker, 段起点, 段长含长度字段)，返回尾部起点。 */
function forEachSegment(jpeg: Uint8Array,
  fn: (marker: number, at: number, segLen: number) => void): number {
  let at = 2;
  while (at + 4 <= jpeg.length) {
    if (jpeg[at] !== 0xFF) break;
    const marker = jpeg[at + 1];
    if (marker === 0xD8 || marker === 0xD9 || marker === 0xDA) break;
    if (marker === 0x01 || (marker >= 0xD0 && marker <= 0xD7)) {
      fn(marker, at, 0);
      at += 2;
      continue;
    }
    const segLen = (jpeg[at + 2] << 8) | jpeg[at + 3];
    if (segLen < 2 || at + 2 + segLen > jpeg.length) break;
    fn(marker, at, segLen);
    at += 2 + segLen;
  }
  return at;
}

function matchAt(bytes: Uint8Array, at: number, needle: number[]): boolean {
  if (at + needle.length > bytes.length) return false;
  for (let k = 0; k < needle.length; k++) {
    if (bytes[at + k] !== needle[k]) return false;
  }
  return true;
}

/**
 * 插入/替换 APP1(Exif)：SOI → 原有 APP0 → 新 APP1 → 其余段 → 熵数据。
 * 旧的 APP1/Exif 被丢掉（幂等）；APP2(ICC) 原样保留，自然排在新 APP1 之后。
 * 返回新 ArrayBuffer；非 JPEG 或段超长时原样返回入参。
 */
export function injectExif(jpeg: ArrayBuffer, meta: ExifMeta): ArrayBuffer {
  const bytes = new Uint8Array(jpeg);
  if (!isJpegBytes(bytes)) return jpeg;
  const seg = buildExifSegment(meta);
  if (seg === null) return jpeg;

  const pre: Uint8Array[] = [];
  const post: Uint8Array[] = [];
  let leadingApp0 = true;
  const tail = forEachSegment(bytes, (marker: number, at: number, segLen: number): void => {
    const oldExif = marker === MARKER_APP1 && matchAt(bytes, at + 4, EXIF_HEADER);
    if (oldExif) return;
    const part = bytes.subarray(at, at + 2 + segLen);
    if (leadingApp0 && marker === MARKER_APP0) {
      pre.push(part);
    } else {
      leadingApp0 = false;
      post.push(part);
    }
  });
  const rest = bytes.subarray(tail);
  let size = 2 + seg.length + rest.length;
  for (let i = 0; i < pre.length; i++) size += pre[i].length;
  for (let i = 0; i < post.length; i++) size += post[i].length;
  const out = new Uint8Array(size);
  out[0] = 0xFF;
  out[1] = 0xD8;
  let at = 2;
  for (let i = 0; i < pre.length; i++) {
    out.set(pre[i], at);
    at += pre[i].length;
  }
  out.set(seg, at);
  at += seg.length;
  for (let i = 0; i < post.length; i++) {
    out.set(post[i], at);
    at += post[i].length;
  }
  out.set(rest, at);
  return out.buffer as ArrayBuffer;
}

// ————————————————————————— 回读（测试/自检） —————————————————————————

export interface ParsedExifEntry {
  tag: number;
  kind: number;
  count: number;
  raw: Uint8Array;
}

function readU16(b: Uint8Array, o: number, le: boolean): number {
  return le ? (b[o] | (b[o + 1] << 8)) : ((b[o] << 8) | b[o + 1]);
}

function readU32(b: Uint8Array, o: number, le: boolean): number {
  if (le) {
    return (b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24)) >>> 0;
  }
  return (((b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3]) >>> 0);
}

/** 取第一个 APP1/Exif 的 TIFF 块；没有返回 null。 */
export function exifTiffOf(jpeg: Uint8Array): Uint8Array | null {
  let found: Uint8Array | null = null;
  forEachSegment(jpeg, (marker: number, at: number, segLen: number): void => {
    if (found !== null) return;
    if (marker === MARKER_APP1 && matchAt(jpeg, at + 4, EXIF_HEADER)) {
      found = jpeg.subarray(at + 4 + EXIF_HEADER.length, at + 2 + segLen);
    }
  });
  return found;
}

/** 解析 0th IFD + Exif 子 IFD 的全部字段（按出现顺序）。 */
export function parseExifTiff(tiff: Uint8Array): ParsedExifEntry[] {
  const out: ParsedExifEntry[] = [];
  if (tiff.length < 8) return out;
  const le = tiff[0] === 0x49;
  const ifd0 = readU32(tiff, 4, le);
  const readIfd = (at: number): number => {
    if (at + 2 > tiff.length) return 0;
    const n = readU16(tiff, at, le);
    let exifPointer = 0;
    for (let i = 0; i < n; i++) {
      const e = at + 2 + i * 12;
      if (e + 12 > tiff.length) break;
      const tag = readU16(tiff, e, le);
      const kind = readU16(tiff, e + 2, le);
      const count = readU32(tiff, e + 4, le);
      const unit = kind === TYPE_SHORT ? 2 : (kind === TYPE_LONG ? 4 : 1);
      const size = kind === TYPE_RATIONAL ? 8 * count : unit * count;
      const vAt = size <= 4 ? e + 8 : readU32(tiff, e + 8, le);
      const raw = tiff.subarray(vAt, Math.min(tiff.length, vAt + size));
      out.push({ tag: tag, kind: kind, count: count, raw: raw });
      if (tag === 0x8769) exifPointer = readU32(tiff, e + 8, le);
    }
    return exifPointer;
  };
  const sub = readIfd(ifd0);
  if (sub > 0) readIfd(sub);
  return out;
}

/** UTF-8 解码（只用于回读，截断/非法字节按单字节回落，不抛错）。 */
function utf8Decode(raw: Uint8Array, n: number): string {
  let out = '';
  let i = 0;
  while (i < n) {
    const b = raw[i];
    let cp = b;
    let len = 1;
    if (b >= 0xF0 && b <= 0xF7) {
      len = 4;
      cp = b & 0x07;
    } else if (b >= 0xE0 && b <= 0xEF) {
      len = 3;
      cp = b & 0x0F;
    } else if (b >= 0xC0 && b <= 0xDF) {
      len = 2;
      cp = b & 0x1F;
    }
    if (i + len > n) {
      len = 1;
      cp = b;
    } else {
      for (let k = 1; k < len; k++) {
        cp = (cp << 6) | (raw[i + k] & 0x3F);
      }
    }
    if (cp <= 0xFFFF) {
      out += String.fromCharCode(cp);
    } else {
      const v = cp - 0x10000;
      out += String.fromCharCode(0xD800 + (v >> 10), 0xDC00 + (v & 0x3FF));
    }
    i += len;
  }
  return out;
}

/** 取 ASCII/UNDEFINED 字段的字符串值（UTF-8 解码，去掉结尾 NUL）。 */
export function exifStringOf(entries: ParsedExifEntry[], tag: number): string {
  for (let i = 0; i < entries.length; i++) {
    if (entries[i].tag !== tag) continue;
    const raw = entries[i].raw;
    let n = raw.length;
    while (n > 0 && raw[n - 1] === 0) n--;
    return utf8Decode(raw, n);
  }
  return '';
}

/** 取 SHORT 字段值。 */
export function exifShortOf(entries: ParsedExifEntry[], tag: number): number {
  for (let i = 0; i < entries.length; i++) {
    if (entries[i].tag === tag && entries[i].raw.length >= 2) {
      return entries[i].raw[0] | (entries[i].raw[1] << 8);
    }
  }
  return -1;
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
  if (meta.exposureTime === undefined) meta.exposureTime = base.exposureTime;
  if (meta.fNumber === undefined) meta.fNumber = base.fNumber;
  if (meta.focalLength === undefined) meta.focalLength = base.focalLength;
  return meta;
}

/** 字符串 → 有理数：支持 `1/125`、`0.008`、`4.5`、`35/10`。失败返回 undefined。 */
export function parseRational(text: string): ExifRational | undefined {
  const s = text.trim();
  if (s.length === 0) return undefined;
  const slash = s.indexOf('/');
  if (slash > 0) {
    const num = Number(s.substring(0, slash));
    const den = Number(s.substring(slash + 1));
    if (!Number.isFinite(num) || !Number.isFinite(den) || den === 0) return undefined;
    return { num: Math.round(num), den: Math.round(den) };
  }
  const v = Number(s);
  if (!Number.isFinite(v) || v <= 0) return undefined;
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
  if (uri.length === 0) return meta;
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
    if (Number.isFinite(iso) && iso > 0) meta.iso = Math.round(iso);
    const w = Number(propOf(props, image.PropertyKey.PIXEL_X_DIMENSION));
    const h = Number(propOf(props, image.PropertyKey.PIXEL_Y_DIMENSION));
    if (Number.isFinite(w) && w > 0) meta.width = Math.round(w);
    if (Number.isFinite(h) && h > 0) meta.height = Math.round(h);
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
