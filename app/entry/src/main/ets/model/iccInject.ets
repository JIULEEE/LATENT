/**
 * 做什么：把元数据段拼进 JPEG 字节流 —— APP2 的 ICC 配置文件 + APP1 的 EXIF。
 * 依赖谁：model/jpegBinary（纯函数，无 @kit import，Node 可直接测）。
 * 被谁用：services/exportService（导出成片写 sRGB ICC 与 EXIF），tests/arkts/iccInject.test.mjs。
 *
 * ★ 为什么需要 ICC：HarmonyOS 的 `ImagePacker` 只能给 `format`/`quality`，
 *   `PackingOption` **没有 ICC 字段**，导出的 JPEG 不带色彩描述，
 *   Photoshop / 大部分看图器只能按 sRGB 猜。写一个 APP2 段是最小代价的修正。
 * ★ 只做"插入"，不做色彩变换：引擎按输入色域解出像素，若输入是 Display P3
 *   而这里盖 sRGB 的 ICC，那就是**谎报**。所以调用方必须传与输入一致的 profile，
 *   当前仓库只随包带了 sRGB，非 sRGB 输入时不写（见 exportService）。
 * ★ 为什么 EXIF 在 ArkTS 写而不是 C++：OHOS 侧 JPEG 由系统 `ImagePacker` 编码
 *   （引擎里没有 libjpeg，`image_writer.cpp` 只有 Windows 的 TIFF 分支），
 *   C++ 里没有能挂 APP1 的编码器；而这里拼段与 APP2 是同一套字节操作，
 *   合在一个文件里只需保证顺序：SOI → APP0(JFIF) → APP1(Exif) → APP2(ICC) → 其余。
 *   `inspectJpeg` 是给「高级与诊断」用的只读回读，导出后立刻自检。
 */

import {
  EXIF_HEADER,
  MARKER_APP0,
  MARKER_APP1,
  MARKER_APP2,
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
  isJpeg as isJpegHeader,
  le16,
  le32,
  matchAt,
  parseExifIfds,
  readExifShort,
  readExifString,
  userCommentData,
  wrapExifApp1
} from './jpegBinary';
import type { IfdEntry, ParsedExifEntry } from './jpegBinary';

/** 段内标识：12 字节 `ICC_PROFILE\0` + 1 字节序号 + 1 字节总数。 */
const ICC_HEADER: number[] = [0x49, 0x43, 0x43, 0x5F, 0x50, 0x52, 0x4F, 0x46, 0x49, 0x4C, 0x45, 0x00];
/** 单段 payload 上限：段长字段 16 位，减去长度自身 2 字节 = 65533；再减 14 字节 ICC 头。 */
const MAX_CHUNK = 65533 - 14;

/** 是否已经是 JPEG（SOI `FF D8`）。 */
export function isJpeg(bytes: Uint8Array): boolean {
  return isJpegHeader(bytes);
}

/** 是否已经带 ICC_PROFILE 段（用于幂等：不要重复插入）。 */
export function hasIcc(bytes: Uint8Array): boolean {
  return startsWithAt(bytes, ICC_HEADER) > 0;
}

/** 在 bytes 里找某个标识第一次出现的位置，找不到返回 -1。 */
function startsWithAt(bytes: Uint8Array, needle: number[]): number {
  const limit = bytes.length - needle.length;
  for (let i = 0; i <= limit; i++) {
    if (bytes[i] !== needle[0]) {
      continue;
    }
    let hit = true;
    for (let k = 1; k < needle.length; k++) {
      if (bytes[i + k] !== needle[k]) {
        hit = false;
        break;
      }
    }
    if (hit) {
      return i;
    }
  }
  return -1;
}

// ————————————————————————— EXIF 拼装 —————————————————————————

/**
 * 写进 APP1 的最小字段集。全部由调用方给，纯数据、无时间/设备读取，
 * 这样测试可以断言字节级结果。
 */
export interface ExifInput {
  make: string;
  model: string;
  software: string;
  description: string;
  /** `YYYY:MM:DD HH:mm:ss`（EXIF 要求的本地时间格式）。 */
  dateTime: string;
  width: number;
  height: number;
  userComment: string;
}

/**
 * 拼一个 TIFF 块（不含 `Exif\0\0` 前缀）：IFD0 + Exif 子 IFD。
 *
 * 为什么 IFD0 只放"相机/软件/描述"，把 DateTimeOriginal/UserComment/ColorSpace
 * 放 Exif 子 IFD：PIL 的 `getexif()` 只读 IFD0，`get_ifd(0x8769)` 才读子表 ——
 * 两边都写会因为字段位置不同而出现"exiftool 有、PIL 没有"的错觉。这里严格按
 * EXIF 规范放，回读时两处都遍历（见 `parseExif`）。
 */
export function buildExif(meta: ExifInput): Uint8Array {
  const ifd0: IfdEntry[] = [
    { tag: 0x010E, kind: TYPE_ASCII, count: 0, data: asciiZ(meta.description) },
    { tag: 0x010F, kind: TYPE_ASCII, count: 0, data: asciiZ(meta.make) },
    { tag: 0x0110, kind: TYPE_ASCII, count: 0, data: asciiZ(meta.model) },
    { tag: 0x0112, kind: TYPE_SHORT, count: 1, data: le16(1) },
    { tag: 0x011A, kind: TYPE_RATIONAL, count: 1, data: [72, 0, 0, 0, 1, 0, 0, 0] },
    { tag: 0x011B, kind: TYPE_RATIONAL, count: 1, data: [72, 0, 0, 0, 1, 0, 0, 0] },
    { tag: 0x0128, kind: TYPE_SHORT, count: 1, data: le16(2) },
    { tag: 0x0131, kind: TYPE_ASCII, count: 0, data: asciiZ(meta.software) },
    { tag: 0x0132, kind: TYPE_ASCII, count: 0, data: asciiZ(meta.dateTime) },
    { tag: 0x8769, kind: TYPE_LONG, count: 1, data: [0, 0, 0, 0] }
  ];
  for (let i = 0; i < ifd0.length; i++) {
    if (ifd0[i].kind === TYPE_ASCII) {
      ifd0[i].count = ifd0[i].data.length;
    }
  }
  const comment = userCommentData(meta.userComment);
  const exifIfd: IfdEntry[] = [
    { tag: 0x9000, kind: TYPE_UNDEFINED, count: 4, data: [0x30, 0x32, 0x33, 0x32] },
    { tag: 0x9003, kind: TYPE_ASCII, count: 0, data: asciiZ(meta.dateTime) },
    { tag: 0x9286, kind: TYPE_UNDEFINED, count: comment.length, data: comment },
    { tag: 0xA001, kind: TYPE_SHORT, count: 1, data: le16(1) },
    { tag: 0xA002, kind: TYPE_LONG, count: 1, data: le32(meta.width) },
    { tag: 0xA003, kind: TYPE_LONG, count: 1, data: le32(meta.height) }
  ];
  for (let i = 0; i < exifIfd.length; i++) {
    if (exifIfd[i].kind === TYPE_ASCII) {
      exifIfd[i].count = exifIfd[i].data.length;
    }
  }
  return buildTiffFromIfds(ifd0, exifIfd);
}

/** 把 ICC 切成若干 APP2 段（>64KB 的大 profile 必须分片）。 */
function buildIccSegments(icc: Uint8Array): Uint8Array[] {
  const chunks = Math.max(1, Math.ceil(icc.length / MAX_CHUNK));
  if (chunks > 255) {
    // 单张图最多 255 段；超过说明传进来的不是 ICC（正常 profile < 4 KB）。
    return [];
  }
  const out: Uint8Array[] = [];
  for (let c = 0; c < chunks; c++) {
    const start = c * MAX_CHUNK;
    const len = Math.min(MAX_CHUNK, icc.length - start);
    const seg = new Uint8Array(4 + ICC_HEADER.length + 2 + len);
    seg[0] = 0xFF;
    seg[1] = MARKER_APP2;
    const segLen = ICC_HEADER.length + 2 + len + 2;
    seg[2] = (segLen >> 8) & 0xFF;
    seg[3] = segLen & 0xFF;
    for (let k = 0; k < ICC_HEADER.length; k++) {
      seg[4 + k] = ICC_HEADER[k];
    }
    seg[4 + ICC_HEADER.length] = c + 1;
    seg[5 + ICC_HEADER.length] = chunks;
    seg.set(icc.subarray(start, start + len), 6 + ICC_HEADER.length);
    out.push(seg);
  }
  return out;
}

/**
 * 一次写好 EXIF + ICC：SOI → 原有 APP0 → 新 APP1 → 新 APP2 → 其余段 → 熵数据。
 * 旧的 APP2/ICC 会被丢掉（幂等）；旧 APP1/Exif 在 `exif === null` 时**保留**，
 * 这样 `injectExif` 先写好 APP1、再调本函数补 ICC 的链路不会把 EXIF 删掉。
 * 返回**新数组**；非 JPEG 原样返回。两个元数据都给 null/空则原样返回。
 */
export function injectMetadata(jpeg: Uint8Array, icc: Uint8Array | null,
  exif: ExifInput | null): Uint8Array {
  if (!isJpeg(jpeg)) {
    return jpeg;
  }
  const iccSegs = icc !== null && icc.length > 0 ? buildIccSegments(icc) : [];
  const exifSeg = exif !== null ? wrapExifApp1(buildExif(exif)) : null;
  // exif 传 null 表示「只补 ICC」：保留已有 APP1，避免覆盖 injectExif 刚写的段。
  const keepOldExif = exifSeg === null;
  if (iccSegs.length === 0 && exifSeg === null) {
    return jpeg;
  }
  const pre: Uint8Array[] = [];
  const post: Uint8Array[] = [];
  let leadingApp0 = true;
  const tail = forEachSegment(jpeg, (marker: number, at: number, segLen: number): void => {
    const oldExif = marker === MARKER_APP1 && matchAt(jpeg, at + 4, EXIF_HEADER);
    const oldIcc = marker === MARKER_APP2 && matchAt(jpeg, at + 4, ICC_HEADER);
    if (oldExif) {
      if (keepOldExif) {
        // 放在 APP0 之后、APP2 之前，维持 APP0→APP1→APP2 的顺序。
        pre.push(jpeg.subarray(at, at + 2 + segLen));
      }
      return;
    }
    if (oldIcc) {
      return;
    }
    const seg = jpeg.subarray(at, at + 2 + segLen);
    if (leadingApp0 && marker === MARKER_APP0) {
      pre.push(seg);
    } else {
      leadingApp0 = false;
      post.push(seg);
    }
  });
  const inserted: Uint8Array[] = [];
  if (exifSeg !== null) {
    inserted.push(exifSeg);
  }
  for (let i = 0; i < iccSegs.length; i++) {
    inserted.push(iccSegs[i]);
  }
  return assembleJpeg(pre, inserted, post, jpeg.subarray(tail));
}

/**
 * 写 ICC（兼容旧调用点）。顺序已改为「APP0 之后」，见 `injectMetadata`。
 * 返回**新数组**（不修改入参）。非 JPEG 或 ICC 为空时原样返回入参。
 */
export function injectIcc(jpeg: Uint8Array, icc: Uint8Array): Uint8Array {
  if (icc.length === 0 || !isJpeg(jpeg) || hasIcc(jpeg)) {
    return jpeg;
  }
  return injectMetadata(jpeg, icc, null);
}

// ————————————————————————— EXIF 回读 —————————————————————————

/** 一个已解析的 EXIF 字段。`raw` 是值字节（内联值也已切好）。 */
export type ExifEntry = ParsedExifEntry;

/** 读第一个 APP1/Exif 的 TIFF 块（不含 `Exif\0\0`）；没有返回 null。 */
export function firstExifTiff(jpeg: Uint8Array): Uint8Array | null {
  return extractExifTiff(jpeg);
}

/** 解析 IFD0 + Exif 子 IFD 的全部字段（按出现顺序，不排序）。 */
export function parseExif(tiff: Uint8Array): ExifEntry[] {
  return parseExifIfds(tiff);
}

/** 取字符串字段（ASCII/UNDEFINED 都按 UTF-8 解，去掉结尾 NUL）。 */
export function exifString(entries: ExifEntry[], tag: number): string {
  return readExifString(entries, tag);
}

/** 取 SHORT 字段（Orientation/ColorSpace/ResolutionUnit）。 */
export function exifShort(entries: ExifEntry[], tag: number): number {
  return readExifShort(entries, tag);
}

// ————————————————————————— 导出自检 —————————————————————————

/** 一个 SOF 分量（id + 采样因子）。 */
export interface JpegComponent {
  id: number;
  h: number;
  v: number;
}

/** 导出自检结果：给「高级与诊断」只读显示，也是宿主测试的断言入口。 */
export interface JpegInspect {
  isJpeg: boolean;
  hasExif: boolean;
  exifTags: number[];
  icc: boolean;
  /** '4:4:4' / '4:2:0' / '4:2:2' / '?' */
  sampling: string;
  components: JpegComponent[];
  width: number;
  height: number;
  problems: string[];
  /** 通过时是 `EXIF/PIL 可读 · 子采样 4:4:4 · ICC sRGB`，失败时是中文原因。 */
  text: string;
}

/**
 * 回读成片：段链里找 APP1(Exif)/APP2(ICC)，SOF0 里取采样因子。
 * 这是"导出后立刻自检"的唯一实现，页面只读 `text`。
 */
export function inspectJpeg(jpeg: Uint8Array): JpegInspect {
  const components: JpegComponent[] = [];
  let width = 0;
  let height = 0;
  let icc = false;
  forEachSegment(jpeg, (marker: number, at: number, segLen: number): void => {
    if (marker === MARKER_APP2 && matchAt(jpeg, at + 4, ICC_HEADER)) {
      icc = true;
    }
    // SOF0..SOF3/5..7/9..11/13..15 都带分量表；ImagePacker 与 stb 都是 SOF0。
    const isSof = marker >= 0xC0 && marker <= 0xCF && marker !== 0xC4 &&
      marker !== 0xC8 && marker !== 0xCC;
    if (!isSof || segLen < 8 || components.length > 0) {
      return;
    }
    height = (jpeg[at + 5] << 8) | jpeg[at + 6];
    width = (jpeg[at + 7] << 8) | jpeg[at + 8];
    const n = jpeg[at + 9];
    for (let i = 0; i < n; i++) {
      const p = at + 10 + i * 3;
      if (p + 2 >= at + 2 + segLen) {
        break;
      }
      components.push({ id: jpeg[p], h: jpeg[p + 1] >> 4, v: jpeg[p + 1] & 0x0F });
    }
  });
  const tiff = firstExifTiff(jpeg);
  const entries = tiff === null ? [] : parseExif(tiff);
  const tags: number[] = [];
  for (let i = 0; i < entries.length; i++) {
    tags.push(entries[i].tag);
  }
  let sampling = '?';
  if (components.length >= 3) {
    let maxH = 1;
    let maxV = 1;
    for (let i = 0; i < components.length; i++) {
      maxH = Math.max(maxH, components[i].h);
      maxV = Math.max(maxV, components[i].v);
    }
    if (maxH === 1 && maxV === 1) {
      sampling = '4:4:4';
    } else if (maxH === 2 && maxV === 2) {
      sampling = '4:2:0';
    } else if (maxH === 2 && maxV === 1) {
      sampling = '4:2:2';
    } else if (maxH === 1 && maxV === 2) {
      sampling = '4:4:0';
    } else {
      sampling = `${maxH}x${maxV}`;
    }
  }
  const problems: string[] = [];
  if (!isJpeg(jpeg)) {
    problems.push('不是 JPEG（SOI 缺失）');
  }
  if (entries.length === 0) {
    problems.push('EXIF 缺 APP1（PIL 读不到字段）');
  }
  if (!icc) {
    problems.push('ICC 缺 APP2（颜色按 sRGB 猜）');
  }
  if (sampling !== '4:4:4') {
    problems.push(`子采样 ${sampling}（应为 4:4:4）`);
  }
  const text = problems.length === 0
    ? 'EXIF/PIL 可读 · 子采样 4:4:4 · ICC sRGB'
    : problems.join('；');
  return {
    isJpeg: isJpeg(jpeg),
    hasExif: entries.length > 0,
    exifTags: tags,
    icc: icc,
    sampling: sampling,
    components: components,
    width: width,
    height: height,
    problems: problems,
    text: text
  };
}

/** 读回插入结果，供测试与排错：返回每段的 (序号, 总数, 数据长度)。 */
export interface IccSegment {
  seq: number;
  count: number;
  length: number;
}

export function parseIccSegments(jpeg: Uint8Array): IccSegment[] {
  const out: IccSegment[] = [];
  forEachSegment(jpeg, (marker: number, at: number, segLen: number): void => {
    if (marker !== MARKER_APP2 || segLen < ICC_HEADER.length + 4) {
      return;
    }
    if (!matchAt(jpeg, at + 4, ICC_HEADER)) {
      return;
    }
    const body = at + 4;
    out.push({
      seq: jpeg[body + ICC_HEADER.length],
      count: jpeg[body + ICC_HEADER.length + 1],
      length: segLen - 2 - ICC_HEADER.length - 2
    });
  });
  return out;
}
