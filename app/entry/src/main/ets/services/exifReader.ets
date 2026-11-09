/**
 * 做什么：从 JPEG 的 APP1(Exif) 段里读源图拍摄参数，纯字节解析、不依赖任何 Kit。
 * 依赖谁：无（不 import @kit；宿主 Node 单测直接跑同一份代码）。
 * 被谁用：services/imageService（导入时读文件头）、services/projectStore（类型）、
 *         tests/arkts/exif_reader.test.mjs。
 *
 * 为什么自写解析器：项目已有 `exifInject` 的 TIFF/IFD 字节层，再引一个第三方 EXIF 库
 * 只会多一份许可证与包体。这里只取 EXIF 关键字段，非 JPEG / 损坏 APP1 一律返回空对象，
 * **不抛错、不编造**。
 *
 * 只读 0th IFD + Exif 子 IFD：
 *   Make(271) / Model(272) / DateTimeOriginal(36867) / ExposureTime(33434) /
 *   FNumber(33437) / ISOSpeedRatings(34855) / FocalLength(37386) / LensModel(42036)。
 */

/** 存进项目元数据的源图拍摄参数。缺失字段 = undefined，不写空串。 */
export interface SourceExif {
  make?: string;
  model?: string;
  /** `YYYY:MM:DD HH:MM:SS`（EXIF 本地时间）。 */
  dateTime?: string;
  /** 有理数文本，如 `1/250`。 */
  exposureTime?: string;
  /** 有理数/小数的文本，如 `1.8`。 */
  fNumber?: string;
  iso?: number;
  /** 焦距（mm）文本，如 `35`。 */
  focalLength?: string;
  lens?: string;
}

const TAG_MAKE = 0x010F;
const TAG_MODEL = 0x0110;
const TAG_EXPOSURE_TIME = 0x829A;
const TAG_F_NUMBER = 0x829D;
const TAG_ISO = 0x8827;
const TAG_EXIF_IFD = 0x8769;
const TAG_DATE_TIME_ORIGINAL = 0x9003;
const TAG_FOCAL_LENGTH = 0x920A;
const TAG_LENS_MODEL = 0xA434;

const TYPE_ASCII = 2;
const TYPE_SHORT = 3;
const TYPE_LONG = 4;
const TYPE_RATIONAL = 5;
const TYPE_SBYTE = 6;
const TYPE_UNDEFINED = 7;
const TYPE_SLONG = 9;
const TYPE_SRATIONAL = 10;

const EXIF_HEADER = [0x45, 0x78, 0x69, 0x66, 0x00, 0x00];

function readU16(b: Uint8Array, at: number, le: boolean): number {
  if (at + 2 > b.length) return -1;
  return le ? (b[at] | (b[at + 1] << 8)) : ((b[at] << 8) | b[at + 1]);
}

function readU32(b: Uint8Array, at: number, le: boolean): number {
  if (at + 4 > b.length) return -1;
  if (le) {
    return (b[at] | (b[at + 1] << 8) | (b[at + 2] << 16) | (b[at + 3] << 24)) >>> 0;
  }
  return (((b[at] << 24) | (b[at + 1] << 16) | (b[at + 2] << 8) | b[at + 3]) >>> 0);
}

/** 一个 TIFF 字段的字节数；未知类型返回 0（跳过）。 */
function typeSize(kind: number, count: number): number {
  let unit = 0;
  if (kind === TYPE_ASCII || kind === TYPE_SBYTE || kind === TYPE_UNDEFINED) unit = 1;
  else if (kind === TYPE_SHORT) unit = 2;
  else if (kind === TYPE_LONG || kind === TYPE_SLONG || kind === TYPE_SRATIONAL) unit = 4;
  else if (kind === TYPE_RATIONAL) unit = 8;
  if (kind === TYPE_SRATIONAL) unit = 8;
  return unit * count;
}

function matchAt(bytes: Uint8Array, at: number, needle: number[]): boolean {
  if (at + needle.length > bytes.length) return false;
  for (let i = 0; i < needle.length; i++) {
    if (bytes[at + i] !== needle[i]) return false;
  }
  return true;
}

/** ASCII 值：读到 NUL 为止，去掉尾部空白；内嵌 NUL 之后不再读。 */
function asciiAt(b: Uint8Array, at: number, count: number): string {
  let out = '';
  const end = Math.min(b.length, at + count);
  for (let i = at; i < end; i++) {
    const c = b[i];
    if (c === 0) break;
    out += String.fromCharCode(c);
  }
  return out.replace(/\s+$/, '');
}

function gcd(a: number, b: number): number {
  let x = Math.abs(a);
  let y = Math.abs(b);
  while (y !== 0) {
    const t = x % y;
    x = y;
    y = t;
  }
  return x === 0 ? 1 : x;
}

/** `num/den` 约分；den=1 时只给整数。曝光时间保留 `1/250` 这种摄影习惯写法。 */
function rationalText(b: Uint8Array, at: number, le: boolean): string {
  const num = readU32(b, at, le);
  const den = readU32(b, at + 4, le);
  if (num <= 0 || den <= 0) return '';
  const g = gcd(num, den);
  const n = num / g;
  const d = den / g;
  return d === 1 ? `${n}` : `${n}/${d}`;
}

/** 光圈/焦距给人看的十进制：1.8、35、10.5（最多两位小数，去掉尾零）。 */
function decimalText(b: Uint8Array, at: number, le: boolean): string {
  const num = readU32(b, at, le);
  const den = readU32(b, at + 4, le);
  if (num <= 0 || den <= 0) return '';
  const v = num / den;
  const rounded = Math.round(v * 100) / 100;
  return `${rounded}`;
}

/** 读一条 IFD；返回 Exif 子 IFD 偏移（没有则 0）。 */
function readIfd(tiff: Uint8Array, at: number, le: boolean, out: SourceExif): number {
  if (at + 2 > tiff.length) return 0;
  const count = readU16(tiff, at, le);
  if (count <= 0) return 0;
  let exifPointer = 0;
  for (let i = 0; i < count; i++) {
    const entry = at + 2 + i * 12;
    if (entry + 12 > tiff.length) break;
    const tag = readU16(tiff, entry, le);
    const kind = readU16(tiff, entry + 2, le);
    const n = readU32(tiff, entry + 4, le);
    if (n <= 0 || n > 0x10000) continue;
    const size = typeSize(kind, n);
    if (size <= 0) continue;
    const valueAt = size <= 4 ? entry + 8 : readU32(tiff, entry + 8, le);
    if (valueAt < 0 || valueAt + size > tiff.length) continue;

    if (tag === TAG_EXIF_IFD) {
      exifPointer = readU32(tiff, entry + 8, le);
      continue;
    }
    if (kind === TYPE_ASCII) {
      const text = asciiAt(tiff, valueAt, n);
      if (text.length === 0) continue;
      if (tag === TAG_MAKE) out.make = text;
      else if (tag === TAG_MODEL) out.model = text;
      else if (tag === TAG_DATE_TIME_ORIGINAL) out.dateTime = text;
      else if (tag === TAG_LENS_MODEL) out.lens = text;
      continue;
    }
    if (kind === TYPE_RATIONAL || kind === TYPE_SRATIONAL) {
      if (tag === TAG_EXPOSURE_TIME) out.exposureTime = rationalText(tiff, valueAt, le);
      else if (tag === TAG_F_NUMBER) out.fNumber = decimalText(tiff, valueAt, le);
      else if (tag === TAG_FOCAL_LENGTH) out.focalLength = decimalText(tiff, valueAt, le);
      continue;
    }
    if (tag === TAG_ISO) {
      const iso = kind === TYPE_SHORT ? readU16(tiff, valueAt, le) : readU32(tiff, valueAt, le);
      if (iso > 0) out.iso = iso;
    }
  }
  return exifPointer;
}

/** 解析 TIFF 块（`Exif\0\0` 之后的部分）。损坏/截断返回已读到的字段。 */
export function parseExifTiffBytes(tiff: Uint8Array): SourceExif {
  const out: SourceExif = {};
  if (tiff.length < 8) return out;
  const le = tiff[0] === 0x49 && tiff[1] === 0x49;
  const be = tiff[0] === 0x4D && tiff[1] === 0x4D;
  if (!le && !be) return out;
  if (readU16(tiff, 2, le) !== 42) return out;
  const ifd0 = readU32(tiff, 4, le);
  if (ifd0 < 8 || ifd0 >= tiff.length) return out;
  const exifIfd = readIfd(tiff, ifd0, le, out);
  if (exifIfd > 0 && exifIfd < tiff.length) readIfd(tiff, exifIfd, le, out);
  return out;
}

/** 找第一个 APP1/Exif 段并解析；非 JPEG / 无 APP1 / 损坏都返回空对象。 */
export function readSourceExifBytes(bytes: Uint8Array): SourceExif {
  if (bytes.length < 4 || bytes[0] !== 0xFF || bytes[1] !== 0xD8) return {};
  let at = 2;
  while (at + 4 <= bytes.length) {
    if (bytes[at] !== 0xFF) break;
    const marker = bytes[at + 1];
    if (marker === 0xD8 || marker === 0xD9 || marker === 0xDA) break;
    if (marker === 0x01 || (marker >= 0xD0 && marker <= 0xD7)) {
      at += 2;
      continue;
    }
    const len = (bytes[at + 2] << 8) | bytes[at + 3];
    if (len < 2 || at + 2 + len > bytes.length) break;
    if (marker === 0xE1 && len >= 8 && matchAt(bytes, at + 4, EXIF_HEADER)) {
      const tiffAt = at + 4 + EXIF_HEADER.length;
      const tiffEnd = at + 2 + len;
      return parseExifTiffBytes(bytes.subarray(tiffAt, tiffEnd));
    }
    at += 2 + len;
  }
  return {};
}

/** 有没有至少一个字段（空对象不写进 recipe.json）。 */
export function sourceExifHasData(exif: SourceExif): boolean {
  return exif.make !== undefined || exif.model !== undefined ||
    exif.dateTime !== undefined || exif.exposureTime !== undefined ||
    exif.fNumber !== undefined || exif.iso !== undefined ||
    exif.focalLength !== undefined || exif.lens !== undefined;
}
