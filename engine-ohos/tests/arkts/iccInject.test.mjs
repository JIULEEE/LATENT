/**
 * iccInject 的离线验收：用仓库里真实的 sRGB.icc 与手工构造的 JPEG 字节。
 * 关键不在"插进去了"，而在：①段长/序号/总数自洽 ②幂等（不重复插）
 * ③顺序正确：APP0(JFIF) → APP1(Exif) → APP2(ICC)，大 profile 会切多段
 * ④EXIF 字段能按 EXIF 2.32 的位置回读（IFD0 vs Exif 子 IFD）⑤inspectJpeg 认得出 4:4:4。
 */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, resolve } from 'node:path';

const here = dirname(fileURLToPath(import.meta.url));
const root = resolve(here, '../../..');
const mod = await import(pathToFileURL(resolve(here, '.build/iccInject.ts')).href);
const {
  injectIcc, hasIcc, isJpeg, parseIccSegments,
  injectMetadata, firstExifTiff, parseExif, exifString, exifShort, inspectJpeg
} = mod;

const icc = new Uint8Array(readFileSync(resolve(root, 'app/entry/src/main/resources/rawfile/spk/io/sRGB.icc')));

/** 造一个最小 JPEG：SOI + APP0(JFIF) + 1 字节"图像数据" + EOI。 */
function tinyJpeg() {
  const app0 = [0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01, 0x01, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00];
  return new Uint8Array([0xFF, 0xD8, ...app0, 0x12, 0x34, 0xFF, 0xD9]);
}

/** 找第一个 APP2/ICC 段的起点（-1 = 没有）。 */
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

/** 造一张带 SOF0 的合成 JPEG（三段采样因子 hv），给 inspectJpeg 用。 */
function sofJpeg(hv) {
  const app0 = [0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01, 0x01, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00];
  // SOF0: len=17, 8bit, h=16,w=16, 3 分量, [id, h<<4|v, tq]
  const sof = [0xFF, 0xC0, 0x00, 0x11, 0x08, 0x00, 0x10, 0x00, 0x10, 0x03,
    0x01, hv, 0x00, 0x02, hv, 0x01, 0x03, hv, 0x01];
  const sos = [0xFF, 0xDA, 0x00, 0x0C, 0x03, 0x01, 0x00, 0x02, 0x11, 0x03, 0x11, 0x00, 0x3F, 0x00];
  return new Uint8Array([0xFF, 0xD8, ...app0, ...sof, ...sos, 0x12, 0x34, 0xFF, 0xD9]);
}

const META = {
  make: 'LATENT',
  model: 'Pixel 7',
  software: '潜影 v0.33.0',
  description: '胶片: Kodak Ektar 100 × 相纸: Kodak Endura Premier · 画幅: 135',
  dateTime: '2026:11:06 09:30:00',
  width: 6000,
  height: 4000,
  userComment: 'render 1234 ms · tier=full · quality=95',
};

let pass = 0;
function ok(name, fn) {
  fn();
  pass++;
  console.log(`  ✓ ${name}`);
}

console.log('iccInject');

ok('sRGB.icc 是真的 ICC（首 4 字节是尺寸，标识 acsp 在 36 处）', () => {
  assert.ok(icc.length > 500, `profile 太小: ${icc.length}`);
  const tag = String.fromCharCode(icc[36], icc[37], icc[38], icc[39]);
  assert.equal(tag, 'acsp');
  // 头 4 字节是 profile 总长（大端），必须与实际文件长度一致
  const declared = (icc[0] << 24) | (icc[1] << 16) | (icc[2] << 8) | icc[3];
  assert.equal(declared, icc.length);
});

ok('非 JPEG 原样返回', () => {
  const png = new Uint8Array([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  assert.equal(isJpeg(png), false);
  assert.equal(injectIcc(png, icc), png);
});

ok('空 profile 原样返回', () => {
  const j = tinyJpeg();
  assert.equal(injectIcc(j, new Uint8Array(0)), j);
});

ok('SOI 仍是前两字节，APP0(JFIF) 留在最前，APP2 跟在 APP0 之后', () => {
  const out = injectIcc(tinyJpeg(), icc);
  assert.equal(out[0], 0xFF);
  assert.equal(out[1], 0xD8);
  // APP0 是 JFIF，必须仍是第一个段（否则部分看图器忽略 JFIF）
  assert.equal(out[2], 0xFF);
  assert.equal(out[3], 0xE0);
  const at = app2At(out);
  assert.ok(at > 2, `APP2 应在 APP0 之后，实际 ${at}`);
  // APP0 段长 16 → 段体在 2..20
  assert.equal(at, 20);
});

ok('段长 = 2 + 12 + 2 + profile 长度', () => {
  const out = injectIcc(tinyJpeg(), icc);
  const at = app2At(out);
  const segLen = (out[at + 2] << 8) | out[at + 3];
  assert.equal(segLen, 2 + 12 + 2 + icc.length);
});

ok('序号 1 / 总数 1', () => {
  const segs = parseIccSegments(injectIcc(tinyJpeg(), icc));
  assert.equal(segs.length, 1);
  assert.equal(segs[0].seq, 1);
  assert.equal(segs[0].count, 1);
  assert.equal(segs[0].length, icc.length);
});

ok('profile 字节逐字节还原', () => {
  const out = injectIcc(tinyJpeg(), icc);
  const from = app2At(out) + 4 + 12 + 2;
  for (let i = 0; i < icc.length; i++) {
    assert.equal(out[from + i], icc[i], `第 ${i} 字节不一致`);
  }
});

ok('原 JPEG 的段与尾部字节原样保留（APP0 不动、末尾 4 字节不变）', () => {
  const src = tinyJpeg();
  const out = injectIcc(src, icc);
  // APP0 仍是 2..20 的原字节
  assert.deepStrictEqual(Array.from(out.subarray(2, 20)), Array.from(src.subarray(2, 20)));
  // 插进去的只有元数据段：长度差 = APP2 段全长
  assert.equal(out.length - src.length, 4 + 12 + 2 + icc.length);
  // 末尾的"图像数据 + EOI"逐字节不变
  assert.deepStrictEqual(Array.from(out.subarray(out.length - 4)), Array.from(src.subarray(src.length - 4)));
});

ok('幂等：已有 ICC 不再插入', () => {
  const once = injectIcc(tinyJpeg(), icc);
  const twice = injectIcc(once, icc);
  assert.equal(twice.length, once.length);
  assert.equal(hasIcc(twice), true);
  assert.equal(parseIccSegments(twice).length, 1);
});

ok('大 profile 切成多段，总长自洽', () => {
  // 造一个 200 KB 的假 profile，必然分 4 段
  const big = new Uint8Array(200 * 1024);
  big.fill(7);
  const out = injectIcc(tinyJpeg(), big);
  const segs = parseIccSegments(out);
  assert.equal(segs.length, 4);
  let sum = 0;
  for (let i = 0; i < segs.length; i++) {
    assert.equal(segs[i].seq, i + 1);
    assert.equal(segs[i].count, 4);
    assert.ok(segs[i].length <= 65519, `段 ${i} 超长: ${segs[i].length}`);
    sum += segs[i].length;
  }
  assert.equal(sum, big.length);
});

ok('APP0 之后的段仍能扫描到（解析器不假设只有 APP2）', () => {
  const j = tinyJpeg();
  const segs = parseIccSegments(injectIcc(j, icc));
  assert.equal(segs.length, 1);
  // 顺序是 APP0 → APP2，所以 APP0 不动、APP2 后移
  const out = injectIcc(j, icc);
  assert.equal(out[2], 0xFF);
  assert.equal(out[3], 0xE0);
});

ok('APP1(Exif) 在 APP0 之后、APP2 之前，且三段都能被扫描', () => {
  const out = injectMetadata(tinyJpeg(), icc, META);
  assert.equal(out[2], 0xFF);
  assert.equal(out[3], 0xE0);            // APP0
  assert.equal(out[20], 0xFF);
  assert.equal(out[21], 0xE1);           // APP1 紧接 APP0
  assert.equal(String.fromCharCode(out[24], out[25], out[26], out[27]), 'Exif');
  assert.ok(app2At(out) > 20);           // APP2 在 APP1 之后
  assert.equal(parseIccSegments(out).length, 1);
});

ok('字段回读：IFD0 里的 Make/Model/Software/ImageDescription(UTF-8)/Orientation/分辨率', () => {
  const tiff = firstExifTiff(injectMetadata(tinyJpeg(), icc, META));
  assert.ok(tiff.length > 100);
  const e = parseExif(tiff);
  assert.equal(exifString(e, 0x010F), 'LATENT');
  assert.equal(exifString(e, 0x0110), 'Pixel 7');
  assert.equal(exifString(e, 0x0131), '潜影 v0.33.0');
  assert.equal(exifString(e, 0x010E), META.description);
  assert.equal(exifShort(e, 0x0112), 1);       // Orientation
  assert.equal(exifShort(e, 0x0128), 2);       // ResolutionUnit = inch
  // 72/1 的 RATIONAL：小端 4 字节分子 + 4 字节分母
  const xres = e.find((x) => x.tag === 0x011A).raw;
  assert.equal(xres[0], 72);
  assert.equal(xres[4], 1);
});

ok('Exif 子 IFD：DateTimeOriginal / ColorSpace / 像素尺寸 / UserComment', () => {
  const e = parseExif(firstExifTiff(injectMetadata(tinyJpeg(), icc, META)));
  assert.equal(exifString(e, 0x9003), '2026:11:06 09:30:00');
  assert.equal(exifShort(e, 0xA001), 1);
  assert.equal(exifString(e, 0x9286).slice(8), META.userComment); // 前 8 字节是 'ASCII\\0\\0\\0'
  const px = e.find((x) => x.tag === 0xA002).raw;
  assert.equal(px[0] | (px[1] << 8), 6000);
});

ok('幂等：注入两次不比一次长（旧 EXIF/ICC 被替换而不是叠加）', () => {
  const once = injectMetadata(tinyJpeg(), icc, META);
  const twice = injectMetadata(once, icc, META);
  assert.equal(twice.length, once.length);
  assert.equal(parseIccSegments(twice).length, 1);
  assert.equal(parseExif(firstExifTiff(twice)).length, parseExif(firstExifTiff(once)).length);
});

ok('inspectJpeg：三通道 1x1 判 4:4:4，2x2 判 4:2:0', () => {
  const good = inspectJpeg(injectMetadata(sofJpeg(0x11), icc, META));
  assert.equal(good.sampling, '4:4:4');
  assert.equal(good.icc, true);
  assert.equal(good.hasExif, true);
  assert.deepEqual(good.problems, []);
  assert.equal(good.text, 'EXIF/PIL 可读 · 子采样 4:4:4 · ICC sRGB');
  assert.equal(good.width, 16);
  const bad = inspectJpeg(sofJpeg(0x22));
  assert.equal(bad.sampling, '4:2:0');
  assert.ok(bad.problems.some((p) => p.includes('4:4:4')));
});

ok('inspectJpeg：缺 EXIF/ICC 时给出中文原因（红字用）', () => {
  const bare = inspectJpeg(sofJpeg(0x11));
  assert.equal(bare.hasExif, false);
  assert.equal(bare.icc, false);
  assert.ok(bare.text.includes('EXIF 缺 APP1'));
  assert.ok(bare.text.includes('ICC 缺 APP2'));
});

ok('空载荷 JPEG（只有 SOI+EOI）也能插', () => {
  const j = new Uint8Array([0xFF, 0xD8, 0xFF, 0xD9]);
  const out = injectIcc(j, icc);
  assert.equal(parseIccSegments(out).length, 1);
  assert.equal(out[out.length - 2], 0xFF);
  assert.equal(out[out.length - 1], 0xD9);
});

console.log(`  ${pass} passed`);
