/**
 * 做什么：JPEG 段链遍历、字节读写与 TIFF/IFD/APP1(Exif) 纯字节编解码原语。
 * 依赖谁：无（零 `@kit.*` 依赖，纯函数，Node 可直接运行单测）。
 * 被谁用：model/iccInject（APP2 ICC + 展示型 EXIF + 导出自检）、services/exifInject（拍摄参数 EXIF 写入与回读）。
 */

/** APP0 标记（JFIF）。 */
export const MARKER_APP0 = 0xE0;
/** APP1 标记（Exif）。 */
export const MARKER_APP1 = 0xE1;
/** APP2 标记（ICC_PROFILE）。 */
export const MARKER_APP2 = 0xE2;
/** 段内标识：6 字节 `Exif\0\0`。 */
export const EXIF_HEADER: number[] = [0x45, 0x78, 0x69, 0x66, 0x00, 0x00];

/** TIFF 字段类型（EXIF 2.32 表 5）。 */
export const TYPE_ASCII = 2;
export const TYPE_SHORT = 3;
export const TYPE_LONG = 4;
export const TYPE_RATIONAL = 5;
export const TYPE_UNDEFINED = 7;

/** 一条待序列化的 IFD 字段。 */
export interface IfdEntry {
  tag: number;
  kind: number;
  count: number;
  data: number[];
}

/** 一个已解析的 EXIF 字段。`raw` 是值字节（内联值也已切好）。 */
export interface ParsedExifEntry {
  tag: number;
  kind: number;
  count: number;
  raw: Uint8Array;
}

/** 是否已经是 JPEG（SOI `FF D8`）。 */
export function isJpeg(bytes: Uint8Array): boolean {
  return bytes.length > 3 && bytes[0] === 0xFF && bytes[1] === 0xD8;
}

/** 某个偏移处的字节是否等于 needle。 */
export function matchAt(bytes: Uint8Array, at: number, needle: number[]): boolean {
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
export function forEachSegment(jpeg: Uint8Array,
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

/** 把 SOI + 前置段 + 插入段 + 后置段 + 尾部熵数据拼成完整 JPEG 字节流。 */
export function assembleJpeg(pre: Uint8Array[], inserted: Uint8Array[],
  post: Uint8Array[], rest: Uint8Array): Uint8Array {
  let size = 2 + rest.length;
  for (let i = 0; i < pre.length; i++) {
    size += pre[i].length;
  }
  for (let i = 0; i < inserted.length; i++) {
    size += inserted[i].length;
  }
  for (let i = 0; i < post.length; i++) {
    size += post[i].length;
  }
  const out = new Uint8Array(size);
  out[0] = 0xFF;
  out[1] = 0xD8;
  let at = 2;
  for (let i = 0; i < pre.length; i++) {
    out.set(pre[i], at);
    at += pre[i].length;
  }
  for (let i = 0; i < inserted.length; i++) {
    out.set(inserted[i], at);
    at += inserted[i].length;
  }
  for (let i = 0; i < post.length; i++) {
    out.set(post[i], at);
    at += post[i].length;
  }
  out.set(rest, at);
  return out;
}

export function le16(v: number): number[] {
  return [v & 0xFF, (v >> 8) & 0xFF];
}

export function le32(v: number): number[] {
  return [v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >>> 24) & 0xFF];
}

export function readU16(b: Uint8Array, o: number, le: boolean): number {
  return le ? (b[o] | (b[o + 1] << 8)) : ((b[o] << 8) | b[o + 1]);
}

export function readU32(b: Uint8Array, o: number, le: boolean): number {
  if (le) {
    return (b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24)) >>> 0;
  }
  return (((b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3]) >>> 0);
}

/** UTF-8 编码（手写：ArkTS 无全局 TextEncoder，Node 里又要能跑）。 */
export function utf8Bytes(s: string): number[] {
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

/** UTF-8 解码（回读用；截断/非法字节按单字节回落，不抛错）。 */
export function utf8Decode(raw: Uint8Array, n: number): string {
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

/** ASCII 值必须 NUL 结尾（EXIF 规范）；内嵌 NUL 换成空格，避免读者提前截断。 */
export function asciiZ(s: string): number[] {
  const b = utf8Bytes(s);
  for (let i = 0; i < b.length; i++) {
    if (b[i] === 0) {
      b[i] = 0x20;
    }
  }
  b.push(0);
  return b;
}

/** UserComment 载荷：8 字节字符集头 `ASCII\0\0\0` + UTF-8 正文。 */
export function userCommentData(text: string): number[] {
  const comment: number[] = [0x41, 0x53, 0x43, 0x49, 0x49, 0, 0, 0];
  const body = utf8Bytes(text);
  for (let i = 0; i < body.length; i++) {
    comment.push(body[i]);
  }
  return comment;
}

/** 一条 IFD 的长度：条目表 + next 指针 + 溢出区的值（奇数补 1 字节对齐）。 */
export function ifdSize(entries: IfdEntry[]): number {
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
 * 序列化一个 IFD。值 ≤ 4 字节内联，否则写相对 TIFF 头的偏移（`at` 是本 IFD 绝对偏移）。
 * 条目按 tag 升序（EXIF 规范要求）。
 */
export function serializeIfd(entries: IfdEntry[], at: number, next: number): number[] {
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

/** 把 0th IFD 与 Exif 子 IFD 拼成完整小端 TIFF 块（自动回填 0x8769 偏移）。 */
export function buildTiffFromIfds(ifd0: IfdEntry[], exifIfd: IfdEntry[]): Uint8Array {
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

/** 把 TIFF 块包成完整 APP1 段（`FF E1` + 2 字节长度 + `Exif\0\0` + TIFF）；超长返回 null。 */
export function wrapExifApp1(tiff: Uint8Array): Uint8Array | null {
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

/** 读第一个 APP1/Exif 的 TIFF 块（不含 `Exif\0\0`）；没有返回 null。 */
export function extractExifTiff(jpeg: Uint8Array): Uint8Array | null {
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

/** 解析 0th IFD + Exif 子 IFD 的全部字段（按出现顺序，不排序）。 */
export function parseExifIfds(tiff: Uint8Array): ParsedExifEntry[] {
  const out: ParsedExifEntry[] = [];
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

/** 取 ASCII/UNDEFINED 字段的字符串值（UTF-8 解码，去掉结尾 NUL）。 */
export function readExifString(entries: ParsedExifEntry[], tag: number): string {
  for (let i = 0; i < entries.length; i++) {
    if (entries[i].tag === tag) {
      const raw = entries[i].raw;
      let n = raw.length;
      while (n > 0 && raw[n - 1] === 0) {
        n--;
      }
      return utf8Decode(raw, n);
    }
  }
  return '';
}

/** 取 SHORT 字段（小端，如 Orientation/ColorSpace/ResolutionUnit/ISO）。 */
export function readExifShort(entries: ParsedExifEntry[], tag: number): number {
  for (let i = 0; i < entries.length; i++) {
    if (entries[i].tag === tag && entries[i].raw.length >= 2) {
      return readU16(entries[i].raw, 0, true);
    }
  }
  return -1;
}
