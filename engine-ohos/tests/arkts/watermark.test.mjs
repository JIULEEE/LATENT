/**
 * watermark 的离线验收（Sprint C1-b）。
 *
 * Canvas 绘制本身在 ArkTS 运行时里跑，Node 上只验**纯函数**：
 * ① 参数清洗（非法 position/size/opacity 回落，不把坏值带进绘制）；
 * ② 四角锚点 / 3% 短边距 / 字号按短边取比例（横竖图观感一致）；
 * ③ 默认关闭。
 * 像素层对比（右下角区域均值显著下降）由 `watermark_pixels.py` 用同一套绘制
 * 规则在 Pillow 里复现并贴数字，见 测试报告。
 */
import assert from 'node:assert/strict';
import { pathToFileURL } from 'node:url';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const mod = await import(pathToFileURL(resolve(here, '.build/watermark.ts')).href);
const { DEFAULT_WATERMARK, sanitizeWatermark, watermarkLayout } = mod;

let pass = 0;
function ok(name, fn) {
  fn();
  pass++;
  console.log(`  ✓ ${name}`);
}

console.log('watermark');

ok('默认关闭、右下角、中号、潜影', () => {
  assert.equal(DEFAULT_WATERMARK.enabled, false);
  assert.equal(DEFAULT_WATERMARK.position, 'br');
  assert.equal(DEFAULT_WATERMARK.size, 'md');
  assert.equal(DEFAULT_WATERMARK.text, '潜影');
  assert.ok(DEFAULT_WATERMARK.opacity > 0 && DEFAULT_WATERMARK.opacity <= 1);
});

ok('sanitize：null / 非法 position / 非法 size / 空文本 / 越界 opacity', () => {
  assert.deepEqual(sanitizeWatermark(null), DEFAULT_WATERMARK);
  const s = sanitizeWatermark({
    enabled: 'yes', text: '   ', position: 'middle', size: 'xl', opacity: 3
  });
  assert.equal(s.enabled, false, 'enabled 只认 true');
  assert.equal(s.text, DEFAULT_WATERMARK.text);
  assert.equal(s.position, 'br');
  assert.equal(s.size, 'md');
  assert.equal(s.opacity, 1);
  assert.equal(sanitizeWatermark({ ...DEFAULT_WATERMARK, opacity: -1 }).opacity, 0);
  assert.equal(sanitizeWatermark({ ...DEFAULT_WATERMARK, opacity: NaN }).opacity,
    DEFAULT_WATERMARK.opacity);
});

ok('200×200 md：短边 3% = 6px 边距，字号不低于 12', () => {
  const l = watermarkLayout(200, 200, { ...DEFAULT_WATERMARK, position: 'br', size: 'md' });
  assert.equal(l.margin, 6);
  assert.equal(l.fontSize, 12, '200×200 上 md 比例字号 7px 太小，应抬到下限 12');
  assert.equal(l.x, 194);
  assert.equal(l.y, 194);
  assert.equal(l.align, 'right');
  assert.equal(l.baseline, 'bottom');
});

ok('四角锚点：br/bl/tr/tl 分别贴对应边', () => {
  const base = { ...DEFAULT_WATERMARK, size: 'lg' };
  const br = watermarkLayout(200, 200, { ...base, position: 'br' });
  const bl = watermarkLayout(200, 200, { ...base, position: 'bl' });
  const tr = watermarkLayout(200, 200, { ...base, position: 'tr' });
  const tl = watermarkLayout(200, 200, { ...base, position: 'tl' });
  assert.deepEqual([br.align, br.baseline], ['right', 'bottom']);
  assert.deepEqual([bl.align, bl.baseline], ['left', 'bottom']);
  assert.deepEqual([tr.align, tr.baseline], ['right', 'top']);
  assert.deepEqual([tl.align, tl.baseline], ['left', 'top']);
  assert.equal(bl.x, 6);
  assert.equal(tr.y, 6);
  assert.equal(tl.x, 6);
  assert.equal(tl.y, 6);
});

ok('6000×4000 md：字号 140、边距 120、右下角 (5880, 3880)', () => {
  const l = watermarkLayout(6000, 4000, { ...DEFAULT_WATERMARK, position: 'br', size: 'md' });
  assert.equal(l.fontSize, 140);
  assert.equal(l.margin, 120);
  assert.equal(l.x, 5880);
  assert.equal(l.y, 3880);
});

ok('竖图 4000×6000 tr：短边取宽，x=3880 / y=120', () => {
  const l = watermarkLayout(4000, 6000, { ...DEFAULT_WATERMARK, position: 'tr', size: 'md' });
  assert.equal(l.fontSize, 140);
  assert.equal(l.margin, 120);
  assert.equal(l.x, 3880);
  assert.equal(l.y, 120);
});

ok('字号 sm < md < lg，同一张图单调递增', () => {
  const sm = watermarkLayout(3000, 2000, { ...DEFAULT_WATERMARK, size: 'sm' }).fontSize;
  const md = watermarkLayout(3000, 2000, { ...DEFAULT_WATERMARK, size: 'md' }).fontSize;
  const lg = watermarkLayout(3000, 2000, { ...DEFAULT_WATERMARK, size: 'lg' }).fontSize;
  assert.ok(sm < md && md < lg, `${sm}/${md}/${lg}`);
});

ok('1×1 退化输入不产生 0/负坐标', () => {
  const l = watermarkLayout(1, 1, { ...DEFAULT_WATERMARK, size: 'sm' });
  assert.ok(l.fontSize >= 12);
  assert.ok(l.margin >= 1);
  assert.ok(l.x >= 0 && l.y >= 0, `${l.x},${l.y}`);
  assert.ok(l.x <= 1 && l.y <= 1);
});

console.log(`watermark: ${pass} passed`);
