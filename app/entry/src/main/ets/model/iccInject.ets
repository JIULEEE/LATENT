/**
 * 做什么：把元数据段拼进 JPEG 字节流 —— APP2 的 ICC 配置文件 + APP1 的 EXIF。
 * 依赖谁：无（纯函数，Node 可直接测：这个文件不许 import @kit）。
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

/** APP2 标记。 */
const MARKER_APP2 = 0xE2;
/** APP1 标记。 */
const MARKER_APP1 = 0xE1;
/** APP0 标记（JFIF）。 */
const MARKER_APP0 = 0xE0;
/** 段内标识：12 字节 `ICC_PROFILE\0` + 1 字节序号 + 1 字节总数。 */
const ICC_HEADER = [0x49, 0x43, 0x43, 0x5F, 0x50, 0x52, 0x4F, 0x46, 0x49, 0x4C, 0x45, 0x00];
/** 段内标识：6 字节 `Exif\0\0`。 */
const EXIF_HEADER = [0x45, 0x78, 0x69, 0x66, 0x00, 0x00];
/** 单段 payload 上限：段长字段 16 位，减去长度自身 2 字节 = 65533；再减 14 字节 ICC 头。 */
const MAX_CHUNK = 65533 - 14;

/** TIFF 字段类型（EXIF 2.32 表 5）。 */
const TYPE_ASCII = 2;
const TYPE_SHORT = 3;
const TYPE_LONG = 4;
const TYPE_RATIONAL = 5;
const TYPE_UNDEFINED = 7;

/** 是否已经是 JPEG（SOI `FF D8`）。 */
export function isJpeg(bytes: Uint8Array): boolean {
  return bytes.length > 3 && bytes[0] === 0xFF && bytes[1] === 0xD8;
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

/** 某个偏移处的字节是否等于 needle。 */
function matchAt(bytes: Uint8Array, at: number, needle: number[]): boolean {
  if (at + needle.length > bytes.length) {
    return false;
  }
  for (let k = 0; k < needle.length; k++) {
    if (bytes[at + k] !== needle[k]) {
      return false;
    }
  }
  return true;
}

/**
 * 顺着段链走一遍 JPEG 头：对每个段回调 (marker, 段起点, 段长含长度字段)。
 * 返回尾部起点（SOS / EOI / 遇到非 0xFF 时的偏移），到那里之后是熵编码数据或脏字节。
 */
function forEachSegment(jpeg: Uint8Array,
  fn: (marker: number, at: number, segLen: number) => void): number {
  let at = 2;
  while (at + 4 <= jpeg.length) {
    if (jpeg[at] !== 0xFF) {
      break;
    }
    const marker = jpeg[at + 1];
    if (marker === 0xD8 || marker === 0xD9 || marker === 0xDA) {
      // SOI/EOI/SOS：SOS 之后是熵编码数据，不再按段解析
      break;
    }
    if (marker === 0x01 || (marker >= 0xD0 && marker <= 0xD7)) {
      // 无长度的独立标记
      fn(marker, at, 0);
      at += 2;
      continue;
    }
    const segLen = (jpeg[at + 2] << 8) | jpeg[at + 3];
    if (segLen < 2 || at + 2 + segLen > jpeg.length) {
      break;
    }
    fn(marker, at, segLen);
    at += 2 + segLen;
  }
  return at;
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

interface IfdEntry {
  tag: number;
  kind: number;
  count: number;
  data: number[];
}

/** UTF-8 编码（手写：ArkTS 无全局 TextEncoder，Node 里又要能跑）。 */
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

/** UTF-8 解码（回读用；遇到坏字节退化成 0x3F，不抛）。 */
function utf8String(bytes: Uint8Array, count: number): string {
  let s = '';
  let i = 0;
  while (i < count) {
    const b = bytes[i];
    let c = 0;
    let need = 0;
    if (b < 0x80) {
      c = b;
    } else if ((b & 0xE0) === 0xC0) {
      c = b & 0x1F;
      need = 1;
    } else if ((b & 0xF0) === 0xE0) {
      c = b & 0x0F;
      need = 2;
    } else if ((b & 0xF8) === 0xF0) {
      c = b & 0x07;
      need = 3;
    } else {
      s += '\uFFFD';
      i++;
      continue;
    }
    if (i + need >= bytes.length) {
      break;
    }
    for (let k = 1; k <= need; k++) {
      c = (c << 6) | (bytes[i + k] & 0x3F);
    }
    i += need + 1;
    if (c > 0xFFFF) {
      const v = c - 0x10000;
      s += String.fromCharCode(0xD800 + (v >> 10), 0xDC00 + (v & 0x3FF));
    } else {
      s += String.fromCharCode(c);
    }
  }
  return s;
}

/** ASCII 值必须 NUL 结尾（EXIF 规范），count 含结尾。 */
function asciiZ(s: string): number[] {
  const b = utf8Bytes(s);
  b.push(0);
  for (let i = 0; i < b.length; i++) {
    if (b[i] === 0) {
      // 内嵌 NUL 会让读者提前截断，替换成空格
      b[i] = 0x20;
    }
  }
  b[b.length - 1] = 0;
  return b;
}

function le16(v: number): number[] {
  return [v & 0xFF, (v >> 8) & 0xFF];
}

function le32(v: number): number[] {
  return [v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >>> 24) & 0xFF];
}

/** 一条 IFD 的长度：条目表 + next 指针 + 溢出区的值（奇数补 1 字节对齐）。 */
function ifdSize(entries: IfdEntry[]): number {
  let tail = 0;
  for (let i = 0; i < entries.length; i++) {
    const n = entries[i].data.length;
    if (n > 4) {
      tail += n + (n % 2);
    }
  }
  return 2 + entries.length * 12 + 4 + tail;
}

/**
 * 序列化一个 IFD。值 ≤ 4 字节内联，否则写偏移（相对 TIFF 头，即 `at` 是绝对偏移）。
 * 条目按 tag 升序 —— EXIF 规范要求，读者（PIL/exiftool）不排序也能读，但别赌。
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
      if (e.data.length % 2 === 1) {
        tail.push(0);
      }
    }
  }
  const nx = le32(next);
  out.push(nx[0], nx[1], nx[2], nx[3]);
  for (let k = 0; k < tail.length; k++) {
    out.push(tail[k]);
  }
  return out;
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
  // UserComment 是 UNDEFINED + 8 字节字符集头，按规范写 "ASCII\0\0\0" 后接正文。
  const comment: number[] = [0x41, 0x53, 0x43, 0x49, 0x49, 0, 0, 0];
  const body = utf8Bytes(meta.userComment);
  for (let i = 0; i < body.length; i++) {
    comment.push(body[i]);
  }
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
  // TIFF 头：'II'（小端）+ 42 + 第一个 IFD 的偏移
  out[0] = 0x49;
  out[1] = 0x49;
  out[2] = 42;
  out[3] = 0;
  const first = le32(ifd0At);
  out[4] = first[0];
  out[5] = first[1];
  out[6] = first[2];
  out[7] = first[3];
  for (let i = 0; i < head.length; i++) {
    out[8 + i] = head[i];
  }
  for (let i = 0; i < sub.length; i++) {
    out[8 + head.length + i] = sub[i];
  }
  return out;
}

/** 把 TIFF 块包成完整 APP1 段；超过一段上限时返回 null（正常 < 1 KB，不会发生）。 */
function buildExifSegment(meta: ExifInput): Uint8Array | null {
  const tiff = buildExif(meta);
  const total = 2 + EXIF_HEADER.length + tiff.length;
  if (total > 0xFFFF) {
    return null;
  }
  const out = new Uint8Array(2 + total);
  out[0] = 0xFF;
  out[1] = MARKER_APP1;
  out[2] = (total >> 8) & 0xFF;
  out[3] = total & 0xFF;
  for (let k = 0; k < EXIF_HEADER.length; k++) {
    out[4 + k] = EXIF_HEADER[k];
  }
  out.set(tiff, 4 + EXIF_HEADER.length);
  return out;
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
  const exifSeg = exif !== null ? buildExifSegment(exif) : null;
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
  const rest = jpeg.subarray(tail);
  let size = 2 + rest.length;
  for (let i = 0; i < pre.length; i++) {
    size += pre[i].length;
  }
  for (let i = 0; i < post.length; i++) {
    size += post[i].length;
  }
  for (let i = 0; i < iccSegs.length; i++) {
    size += iccSegs[i].length;
  }
  if (exifSeg !== null) {
    size += exifSeg.length;
  }
  const out = new Uint8Array(size);
  out[0] = 0xFF;
  out[1] = 0xD8;
  let at = 2;
  for (let i = 0; i < pre.length; i++) {
    out.set(pre[i], at);
    at += pre[i].length;
  }
  if (exifSeg !== null) {
    out.set(exifSeg, at);
    at += exifSeg.length;
  }
  for (let i = 0; i < iccSegs.length; i++) {
    out.set(iccSegs[i], at);
    at += iccSegs[i].length;
  }
  for (let i = 0; i < post.length; i++) {
    out.set(post[i], at);
    at += post[i].length;
  }
  out.set(rest, at);
  return out;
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

function readU16(b: Uint8Array, o: number, le: boolean): number {
  return le ? (b[o] | (b[o + 1] << 8)) : ((b[o] << 8) | b[o + 1]);
}

function readU32(b: Uint8Array, o: number, le: boolean): number {
  if (le) {
    return (b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24)) >>> 0;
  }
  return (((b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3]) >>> 0);
}

/** 一个已解析的 EXIF 字段。`raw` 是值字节（内联值也已切好）。 */
export interface ExifEntry {
  tag: number;
  kind: number;
  count: number;
  raw: Uint8Array;
}

/** 读第一个 APP1/Exif 的 TIFF 块（不含 `Exif\0\0`）；没有返回 null。 */
export function firstExifTiff(jpeg: Uint8Array): Uint8Array | null {
  let found: Uint8Array | null = null;
  forEachSegment(jpeg, (marker: number, at: number, segLen: number): void => {
    if (found !== null) {
      return;
    }
    if (marker === MARKER_APP1 && matchAt(jpeg, at + 4, EXIF_HEADER)) {
      found = jpeg.subarray(at + 4 + EXIF_HEADER.length, at + 2 + segLen);
    }
  });
  return found;
}

/** 解析 IFD0 + Exif 子 IFD 的全部字段（按出现顺序，不排序）。 */
export function parseExif(tiff: Uint8Array): ExifEntry[] {
  const out: ExifEntry[] = [];
  if (tiff.length < 8) {
    return out;
  }
  const le = tiff[0] === 0x49;
  const ifd0 = readU32(tiff, 4, le);
  const readIfd = (at: number): number => {
    if (at + 2 > tiff.length) {
      return 0;
    }
    const n = readU16(tiff, at, le);
    let exifPointer = 0;
    for (let i = 0; i < n; i++) {
      const e = at + 2 + i * 12;
      if (e + 12 > tiff.length) {
        break;
      }
      const tag = readU16(tiff, e, le);
      const kind = readU16(tiff, e + 2, le);
      const count = readU32(tiff, e + 4, le);
      const unit = kind === TYPE_SHORT ? 2 : (kind === TYPE_LONG ? 4 : 1);
      const size = kind === TYPE_RATIONAL ? 8 * count : unit * count;
      const vAt = size <= 4 ? e + 8 : readU32(tiff, e + 8, le);
      const raw = tiff.subarray(vAt, Math.min(tiff.length, vAt + size));
      out.push({ tag: tag, kind: kind, count: count, raw: raw });
      if (tag === 0x8769) {
        exifPointer = readU32(tiff, e + 8, le);
      }
    }
    return exifPointer;
  };
  const sub = readIfd(ifd0);
  if (sub > 0) {
    readIfd(sub);
  }
  return out;
}

/** 取字符串字段（ASCII/UNDEFINED 都按 UTF-8 解，去掉结尾 NUL）。 */
export function exifString(entries: ExifEntry[], tag: number): string {
  for (let i = 0; i < entries.length; i++) {
    if (entries[i].tag === tag) {
      const raw = entries[i].raw;
      let n = raw.length;
      while (n > 0 && raw[n - 1] === 0) {
        n--;
      }
      return utf8String(raw, n);
    }
  }
  return '';
}

/** 取 SHORT 字段（Orientation/ColorSpace/ResolutionUnit）。 */
export function exifShort(entries: ExifEntry[], tag: number): number {
  for (let i = 0; i < entries.length; i++) {
    if (entries[i].tag === tag && entries[i].raw.length >= 2) {
      return readU16(entries[i].raw, 0, true);
    }
  }
  return -1;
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
