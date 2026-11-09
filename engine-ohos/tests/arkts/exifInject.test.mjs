/**
 * exifInject 的离线验收（Sprint C1-b）。
 *
 * 验的是字节层契约，不是"调用了函数"：
 * ① 段序 SOI → APP0 → APP1(Exif) → APP2(ICC) → …，且 APP1 长度字段与实际段长一致；
 * ② 0th IFD / Exif 子 IFD 能按 tag 回读：Make=HUAWEI、Software=LATENT 0.48、
 *    DateTimeOriginal 是 `YYYY:MM:DD HH:MM:SS`、曝光/光圈/ISO/焦距/像素尺寸；
 * ③ 幂等：重复 injectExif 不叠加 APP1；
 * ④ 与 iccInject 协作：injectExif 后再 injectMetadata(icc, exif=null) 不会删掉 APP1，
 *    ICC 段仍能解析、内容仍一致；
 * ⑤ 非 JPEG 原样返回。
 */
import assert from 'node:assert/strict';
import { pathToFileURL } from 'node:url';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const exifMod = await import(pathToFileURL(resolve(here, '.build/exifInject.ts')).href);
const iccMod = await import(pathToFileURL(resolve(here, '.build/iccInject.ts')).href);

const {
  injectExif, buildExifTiff, exifTiffOf, parseExifTiff,
  exifStringOf, exifShortOf, parseRational, isJpegBytes
} = exifMod;
const { injectMetadata, parseIccSegments, firstExifTiff, exifString, exifShort } = iccMod;

const EXIF_HEADER = [0x45, 0x78, 0x69, 0x66, 0x00, 0x00];

/** 最小 JPEG：SOI + APP0(JFIF) + 1 字节图像数据 + EOI。 */
function tinyJpeg() {
  const app0 = [0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01, 0x01, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00];
  return new Uint8Array([0xFF, 0xD8, ...app0, 0x12, 0x34, 0xFF, 0xD9]);
}

/** 找第一个 APP1/Exif 的段起点（-1 = 没有）。 */
function app1At(out) {
  for (let i = 2; i + 8 < out.length; i++) {
    if (out[i] !== 0xFF || out[i + 1] !== 0xE1) continue;
    let hit = true;
    for (let k = 0; k < EXIF_HEADER.length; k++) {
      if (out[i + 4 + k] !== EXIF_HEADER[k]) { hit = false; break; }
    }
    if (hit) return i;
  }
  return -1;
}

function app2At(out) {
  for (let i = 2; i + 16 < out.length; i++) {
    if (out[i] !== 0xFF || out[i + 1] !== 0xE2) continue;
    let hit = true;
    for (let k = 0; k < 12; k++) {
      if (out[i + 4 + k] !== 'ICC_PROFILE\0'.charCodeAt(k)) { hit = false; break; }
    }
    if (hit) return i;
  }
  return -1;
}

function segLen(out, at) {
  return (out[at + 2] << 8) | out[at + 3];
}

const META = {
  make: 'IGNORED',
  model: 'HUAWEI Mate 60 Pro',
  software: 'LATENT 0.48',
  dateTimeOriginal: '2026:11:06 09:30:00',
  description: '胶片: Kodak Ektar 100 · 画幅: 135',
  exposureTime: { num: 1, den: 125 },
  fNumber: { num: 18, den: 10 },
  iso: 400,
  focalLength: { num: 70, den: 10 },
  lensModel: 'XF 35mmF1.4 R',
  width: 6000,
  height: 4000,
  userComment: 'render 1234 ms · tier=full'
};

let pass = 0;
function ok(name, fn) {
  fn();
  pass++;
  console.log(`  ✓ ${name}`);
}

console.log('exifInject');

ok('isJpegBytes 认 SOI、拒 PNG', () => {
  assert.equal(isJpegBytes(tinyJpeg()), true);
  assert.equal(isJpegBytes(new Uint8Array([0x89, 0x50, 0x4E, 0x47])), false);
});

ok('APP1 紧跟 APP0，长度字段 = 2 + 6 + TIFF', () => {
  const out = new Uint8Array(injectExif(tinyJpeg().buffer, META));
  assert.equal(out[0], 0xFF);
  assert.equal(out[1], 0xD8);
  assert.equal(out[2], 0xFF);
  assert.equal(out[3], 0xE0, 'APP0 必须仍在最前');
  const at = app1At(out);
  assert.ok(at > 0, '没找到 APP1/Exif');
  const tiff = exifTiffOf(out);
  assert.ok(tiff !== null);
  assert.equal(segLen(out, at), 2 + 6 + tiff.length, 'APP1 长度字段与 TIFF 实际长度不符');
  // APP1 段结束后应正好回到原 JPEG 的尾部（夹具是 2 字节 0x12 0x34 + EOI）
  const next = at + 2 + segLen(out, at);
  assert.equal(next, out.length - 4, 'APP1 长度把后续字节吃掉了');
  assert.equal(out[next], 0x12);
  assert.equal(out[next + 1], 0x34);
  assert.equal(out[out.length - 2], 0xFF);
  assert.equal(out[out.length - 1], 0xD9);
});

ok('0th IFD 回读：Make 用真实值、Model/Software/DateTimeOriginal 正确', () => {
  const out = new Uint8Array(injectExif(tinyJpeg().buffer, META));
  const entries = parseExifTiff(exifTiffOf(out));
  assert.equal(exifStringOf(entries, 0x010F), 'IGNORED');
  assert.equal(exifStringOf(entries, 0x0110), 'HUAWEI Mate 60 Pro');
  assert.equal(exifStringOf(entries, 0x0131), 'LATENT 0.48');
  const dt = exifStringOf(entries, 0x0132);
  assert.match(dt, /^\d{4}:\d{2}:\d{2} \d{2}:\d{2}:\d{2}$/);
  assert.equal(dt, '2026:11:06 09:30:00');
  assert.equal(exifStringOf(entries, 0x010E), META.description);
});

ok('Exif 子 IFD 回读：曝光/光圈/ISO/焦距/DateTimeOriginal/像素尺寸/UserComment', () => {
  const out = new Uint8Array(injectExif(tinyJpeg().buffer, META));
  const entries = parseExifTiff(exifTiffOf(out));
  assert.equal(exifStringOf(entries, 0x9003), '2026:11:06 09:30:00');
  assert.equal(exifShortOf(entries, 0x8827), 400);
  assert.equal(exifShortOf(entries, 0xA001), 1, 'ColorSpace 应为 sRGB(1)');
  const exifPtr = entries.find((e) => e.tag === 0x8769);
  assert.ok(exifPtr !== undefined, '0th IFD 缺 ExifIFD 指针');
  assert.ok(exifPtr.raw.length === 4);
  const readRational = (tag) => {
    const e = entries.find((x) => x.tag === tag);
    assert.ok(e !== undefined, `缺 tag 0x${tag.toString(16)}`);
    assert.equal(e.raw.length, 8);
    const num = e.raw[0] | (e.raw[1] << 8) | (e.raw[2] << 16) | (e.raw[3] << 24);
    const den = e.raw[4] | (e.raw[5] << 8) | (e.raw[6] << 16) | (e.raw[7] << 24);
    return [num >>> 0, den >>> 0];
  };
  assert.deepEqual(readRational(0x829A), [1, 125]);
  assert.deepEqual(readRational(0x829D), [18, 10]);
  assert.deepEqual(readRational(0x920A), [70, 10]);
  assert.equal(exifStringOf(entries, 0xA434), 'XF 35mmF1.4 R', 'LensModel 丢失');
  const readLong = (tag) => {
    const e = entries.find((x) => x.tag === tag);
    assert.ok(e !== undefined, `缺 tag 0x${tag.toString(16)}`);
    assert.equal(e.raw.length, 4);
    return e.raw[0] | (e.raw[1] << 8) | (e.raw[2] << 16) | (e.raw[3] << 24);
  };
  assert.equal(readLong(0xA002), 6000);
  assert.equal(readLong(0xA003), 4000);
  const comment = entries.find((e) => e.tag === 0x9286);
  assert.ok(comment !== undefined);
  assert.equal(String.fromCharCode(...comment.raw.subarray(0, 8)), 'ASCII\0\0\0');
  const commentText = exifStringOf(entries, 0x9286);
  assert.ok(commentText.startsWith('ASCII'), 'UserComment 字符集头丢失');
  assert.ok(commentText.endsWith(META.userComment), commentText);
});

ok('缺字段不写：只有 make/model/software 时 0th IFD 无 DateTime、子 IFD 无曝光', () => {
  const out = new Uint8Array(injectExif(tinyJpeg().buffer, { make: '', model: '', software: '' }));
  const entries = parseExifTiff(exifTiffOf(out));
  assert.equal(exifStringOf(entries, 0x010F), 'HUAWEI', 'Make 缺失应回落 HUAWEI');
  assert.equal(exifStringOf(entries, 0x0110), 'HUAWEI', 'Model 缺失应回落 HUAWEI');
  assert.equal(exifStringOf(entries, 0x0131), 'LATENT 0.48', 'Software 缺失应回落 LATENT 0.48');
  assert.equal(exifStringOf(entries, 0x0132), '');
  assert.equal(entries.some((e) => e.tag === 0x829A), false);
  assert.equal(entries.some((e) => e.tag === 0x8827), false);
});

ok('幂等：重复 injectExif 只有一个 APP1，字节长度不变', () => {
  const once = new Uint8Array(injectExif(tinyJpeg().buffer, META));
  const twice = new Uint8Array(injectExif(once.buffer, META));
  assert.equal(twice.length, once.length);
  let count = 0;
  for (let i = 2; i + 8 < twice.length; i++) {
    if (twice[i] === 0xFF && twice[i + 1] === 0xE1) count++;
  }
  assert.equal(count, 1);
});

ok('与 ICC 协作：injectExif → injectMetadata(icc, null) 保留 APP1，APP2 内容一致', () => {
  // 用一个最小合法 ICC（128 字节头 + acsp），够验证段切片与回读。
  const icc = new Uint8Array(128 + 40);
  icc.set([0, 0, 0, 168], 0);
  icc.set([0x61, 0x63, 0x73, 0x70], 36);
  for (let i = 40; i < icc.length; i++) icc[i] = i & 0xFF;
  const withExif = new Uint8Array(injectExif(tinyJpeg().buffer, META));
  const both = injectMetadata(withExif, icc, null);
  const a1 = app1At(both);
  const a2 = app2At(both);
  assert.ok(a1 > 0, 'APP1 被 injectMetadata 删掉了');
  assert.ok(a2 > 0, 'APP2 没写进去');
  assert.ok(a1 < a2, '顺序必须是 APP1 在 APP2 之前');
  const segs = parseIccSegments(both);
  assert.equal(segs.length, 1);
  assert.equal(segs[0].seq, 1);
  assert.equal(segs[0].count, 1);
  assert.equal(segs[0].length, icc.length, 'APP2 载荷长度与原 ICC 不一致');
  // 逐字节对比 APP2 载荷
  const bodyAt = a2 + 4 + 12 + 2;
  assert.deepEqual(Array.from(both.subarray(bodyAt, bodyAt + icc.length)), Array.from(icc));
  // 两套解析器（services/exifInject 与 model/iccInject）读到同一份 TIFF
  assert.deepEqual(Array.from(firstExifTiff(both)), Array.from(exifTiffOf(both)));
  const iccEntries = [];
  const tiff = firstExifTiff(both);
  // iccInject 的 parseExif 是另一套实现，交叉验证 Make/Software。
  const parsed = iccMod.parseExif(tiff);
  iccEntries.push(...parsed);
  assert.equal(exifString(iccEntries, 0x010F), 'IGNORED');
  assert.equal(exifString(iccEntries, 0x0131), 'LATENT 0.48');
  assert.equal(exifShort(iccEntries, 0x8827), 400);
});

ok('非 JPEG 原样返回（引用相同）', () => {
  const png = new Uint8Array([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  const out = injectExif(png.buffer, META);
  assert.equal(out, png.buffer);
});

ok('parseRational 支持 1/125、0.008、4.5', () => {
  assert.deepEqual(parseRational('1/125'), { num: 1, den: 125 });
  assert.deepEqual(parseRational('4.5'), { num: 45, den: 10 });
  assert.deepEqual(parseRational('0.008'), { num: 8, den: 1000 });
  assert.equal(parseRational(''), undefined);
  assert.equal(parseRational('abc'), undefined);
});

ok('buildExifTiff 是合法 TIFF 头（II + 42 + IFD0 偏移）', () => {
  const tiff = buildExifTiff(META);
  assert.equal(tiff[0], 0x49);
  assert.equal(tiff[1], 0x49);
  assert.equal(tiff[2], 42);
  assert.equal(tiff[3], 0);
  assert.equal(tiff[4] | (tiff[5] << 8) | (tiff[6] << 16) | (tiff[7] << 24), 8);
});

console.log(`exifInject: ${pass} passed`);
