/**
 * exifReader 的离线验收（v0.49.0 / 源图 EXIF 保留）。
 *
 * 样本全部是手工拼的 JPEG 头字节，不依赖真实照片：
 * ① 完整 EXIF（Make/Model/DateTimeOriginal/曝光/光圈/ISO/焦距/镜头）；
 * ② 只有 Make（其余字段缺失 → 只返回 make）；
 * ③ 没有 APP1（普通 JPEG 头 → 空对象）；
 * ④ 损坏 APP1（Exif 标识正确、TIFF magic 错误 → 空对象）；
 * ⑤ 大端 TIFF（同一套字段，证明字节序判断没写死小端）。
 *
 * 断言的是「解析出的字段值」，不是「函数被调用」。
 */
import assert from 'node:assert/strict';
import { pathToFileURL } from 'node:url';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const mod = await import(pathToFileURL(resolve(here, '.build/exifReader.ts')).href);
const { readSourceExifBytes, parseExifTiffBytes, sourceExifHasData } = mod;

const EXIF_HEADER = [0x45, 0x78, 0x69, 0x66, 0x00, 0x00];

function u16(v, le) {
  return le ? [v & 0xFF, (v >> 8) & 0xFF] : [(v >> 8) & 0xFF, v & 0xFF];
}

function u32(v, le) {
  const b = [v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >>> 24) & 0xFF];
  return le ? b : [b[3], b[2], b[1], b[0]];
}

function asciiEntry(tag, text) {
  const data = [];
  for (let i = 0; i < text.length; i++) data.push(text.charCodeAt(i) & 0xFF);
  data.push(0);
  return { tag, type: 2, count: data.length, data };
}

function shortEntry(tag, value, le) {
  return { tag, type: 3, count: 1, data: u16(value, le) };
}

function longEntry(tag, value, le) {
  return { tag, type: 4, count: 1, data: u32(value, le) };
}

function rationalEntry(tag, num, den, le) {
  return { tag, type: 5, count: 1, data: [...u32(num, le), ...u32(den, le)] };
}

function ifdSize(entries) {
  let tail = 0;
  for (const e of entries) {
    if (e.data.length > 4) tail += e.data.length + (e.data.length % 2);
  }
  return 2 + entries.length * 12 + 4 + tail;
}

function serializeIfd(entries, at, le, next = 0) {
  const sorted = entries.slice().sort((a, b) => a.tag - b.tag);
  const base = at + 2 + sorted.length * 12 + 4;
  const head = [];
  const tail = [];
  for (const e of sorted) {
    head.push(...u16(e.tag, le), ...u16(e.type, le), ...u32(e.count, le));
    if (e.data.length <= 4) {
      for (let i = 0; i < 4; i++) head.push(i < e.data.length ? e.data[i] : 0);
    } else {
      head.push(...u32(base + tail.length, le));
      tail.push(...e.data);
      if (e.data.length % 2 === 1) tail.push(0);
    }
  }
  return [...u16(sorted.length, le), ...head, ...u32(next, le), ...tail];
}

/** 拼 TIFF：header + IFD0 + Exif 子 IFD（指针 tag 自动回填）。 */
function buildTiff(ifd0Entries, exifEntries, le) {
  const ptr = { tag: 0x8769, type: 4, count: 1, data: [0, 0, 0, 0] };
  const entries = [...ifd0Entries, ptr];
  const exifAt = 8 + ifdSize(entries);
  ptr.data = u32(exifAt, le);
  const head = serializeIfd(entries, 8, le, 0);
  const sub = serializeIfd(exifEntries, exifAt, le, 0);
  return new Uint8Array([
    le ? 0x49 : 0x4D, le ? 0x49 : 0x4D,
    ...u16(42, le), ...u32(8, le), ...head, ...sub
  ]);
}

function jpegWithApp1(tiff) {
  const len = 2 + EXIF_HEADER.length + tiff.length;
  return new Uint8Array([
    0xFF, 0xD8, 0xFF, 0xE1, (len >> 8) & 0xFF, len & 0xFF,
    ...EXIF_HEADER, ...tiff, 0xFF, 0xD9
  ]);
}

const fullIfd0 = [
  asciiEntry(0x010F, 'FUJIFILM'),
  asciiEntry(0x0110, 'X-T5'),
  asciiEntry(0x0132, '2026:11:08 19:20:30')
];
const fullExif = [
  rationalEntry(0x829A, 1, 250, true),
  rationalEntry(0x829D, 18, 10, true),
  shortEntry(0x8827, 400, true),
  asciiEntry(0x9003, '2026:11:08 19:20:30'),
  rationalEntry(0x920A, 35, 1, true),
  asciiEntry(0xA434, 'XF 35mmF1.4 R')
];

const full = readSourceExifBytes(jpegWithApp1(buildTiff(fullIfd0, fullExif, true)));
assert.deepEqual(full, {
  make: 'FUJIFILM',
  model: 'X-T5',
  dateTime: '2026:11:08 19:20:30',
  exposureTime: '1/250',
  fNumber: '1.8',
  iso: 400,
  focalLength: '35',
  lens: 'XF 35mmF1.4 R'
}, '完整 EXIF 应逐字段读出');

const onlyMake = readSourceExifBytes(jpegWithApp1(
  buildTiff([asciiEntry(0x010F, 'Canon')], [], true)));
assert.deepEqual(onlyMake, { make: 'Canon' }, '只有 Make 时不能凭空补字段');

const noApp1 = readSourceExifBytes(new Uint8Array([
  0xFF, 0xD8, 0xFF, 0xDB, 0x00, 0x04, 0x00, 0x00, 0xFF, 0xD9
]));
assert.deepEqual(noApp1, {}, '无 APP1 应返回空对象');

const corrupt = readSourceExifBytes(new Uint8Array([
  0xFF, 0xD8, 0xFF, 0xE1, 0x00, 0x10, ...EXIF_HEADER,
  0x49, 0x49, 0x00, 0x00, 0x08, 0x00, 0x00, 0x00, 0xFF, 0xD9
]));
assert.deepEqual(corrupt, {}, 'TIFF magic 错误应返回空对象，不能抛');

const bigEndian = readSourceExifBytes(jpegWithApp1(buildTiff(
  [asciiEntry(0x010F, 'NIKON'), asciiEntry(0x0110, 'Z8')],
  [shortEntry(0x8827, 200, false), rationalEntry(0x920A, 50, 1, false)],
  false
)));
assert.deepEqual(bigEndian, { make: 'NIKON', model: 'Z8', iso: 200, focalLength: '50' },
  '大端 TIFF 也要能读');

assert.equal(parseExifTiffBytes(new Uint8Array([1, 2, 3])).make, undefined);
assert.equal(sourceExifHasData({}), false);
assert.equal(sourceExifHasData({ make: 'Canon' }), true);

console.log('exifReader: 8 项通过');
