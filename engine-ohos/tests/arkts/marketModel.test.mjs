// 做什么：marketModel.ets 的纯函数单元测试（材料行投影/筛选/分组、配方卡片与题材筛选、参数行、对比图几何、拖拽重排）。
import assert from 'node:assert/strict';
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '../../..');
const SRC = join(ROOT, 'app/entry/src/main/ets/model');
const BUILD = join(HERE, '.build');
mkdirSync(BUILD, { recursive: true });

const FILES = [
  'marketData', 'materials', 'presetCategory', 'frameParams', 'paramSpec',
  'printParams', 'shootParams', 'gradeParams', 'perspectiveMath', 'geometryParams',
  'localAdjust', 'preset', 'officialPresets', 'marketModel'
];
for (const name of FILES) {
  let text = readFileSync(join(SRC, `${name}.ets`), 'utf8');
  text = text.replace(/from '\.\/([A-Za-z0-9_]+)'/g, "from './$1.ts'");
  text = text.replace(/^import \{ SliderSpec \}/m, 'import type { SliderSpec }');
  text = text.replace(/^import \{ FilmStock \}/m, 'import type { FilmStock }');
  text = text.replace(/^import \{ Recipe \}/m, 'import type { Recipe }');
  writeFileSync(join(BUILD, `${name}.ts`), text);
}

const M = await import(pathToFileURL(join(BUILD, 'marketModel.ts')).href);
const OFF = await import(pathToFileURL(join(BUILD, 'officialPresets.ts')).href);
const PR = await import(pathToFileURL(join(BUILD, 'preset.ts')).href);

let pass = 0;
const fails = [];
function ok(name, fn) {
  try {
    fn();
    pass++;
    console.log(`  ok   ${name}`);
  } catch (e) {
    fails.push(name);
    console.log(`  FAIL ${name}\n       ${e.message}`);
  }
}

ok('buildMarketRow：胶片/相纸/边框映射一致，边框无品牌且恒 available', () => {
  const film = M.buildMarketRow(0, 'kodak_portra_400', true);
  assert.equal(film.brand, 'Kodak');
  assert.equal(film.on, true);
  const paper = M.buildMarketRow(1, 'kodak_portra_endura', false);
  assert.equal(paper.on, false);
  const frame = M.buildMarketRow(2, '135', true);
  assert.equal(frame.brand, '');
  assert.equal(frame.available, true);
  assert.equal(M.buildMarketRow(0, 'no_such_film', true), null);
});

ok('projectMarketRows / filterMarketRows / groupMarketSections / options', () => {
  const rows = M.projectMarketRows(0, ['kodak_portra_400', 'kodak_tri_x_400', 'fujifilm_c200'], ['kodak_portra_400']);
  assert.equal(rows.length, 3);
  assert.deepEqual(M.extractGroupOptions(rows), ['彩色负片', '黑白负片']);
  assert.deepEqual(M.extractBrandOptions(rows), ['Kodak', 'Fujifilm']);

  const byGroup = M.filterMarketRows(rows, '黑白负片', '');
  assert.deepEqual(byGroup.map((r) => r.id), ['kodak_tri_x_400']);

  const byBrand = M.filterMarketRows(rows, '', 'Kodak');
  assert.deepEqual(byBrand.map((r) => r.id), ['kodak_portra_400', 'kodak_tri_x_400']);

  const sections = M.groupMarketSections(rows);
  assert.equal(sections.length, 2);
  assert.equal(sections[0].title, '彩色负片');
  assert.equal(sections[0].rows.length, 2);
});

ok('buildOfficialPresetCard / buildMinePresetCard / filterPresetSections / presetCategoryOptionsFrom', () => {
  const rawOfficial = readFileSync(join(ROOT, 'app/entry/src/main/resources/rawfile/presets/official.json'), 'utf8');
  const officials = OFF.parseOfficialPresets(rawOfficial);
  assert.equal(officials.length, 33);

  const oCard = M.buildOfficialPresetCard(officials[0]);
  assert.equal(oCard.official, true);
  assert.ok(oCard.meta.includes(' × '));

  const body = PR.normalizePresetBody(undefined);
  const mineMeta = {
    id: 'm1',
    name: '街拍测试',
    createdAt: 1,
    updatedAt: 2,
    filmId: 'kodak_tri_x_400',
    paperId: 'ilford_multigrade_iv_rc',
    frameId: '135',
    thumbPath: ''
  };
  assert.equal(M.buildMinePresetCard(mineMeta, null), null);
  const mCard = M.buildMinePresetCard(mineMeta, body);
  assert.equal(mCard.official, false);
  assert.equal(mCard.category, '街拍');

  const cards = [oCard, mCard];
  const opts = M.presetCategoryOptionsFrom(cards);
  assert.ok(opts.includes('街拍'));

  const allSec = M.filterPresetSections(cards, '', '');
  assert.equal(allSec.length, 2);

  const genreSec = M.filterPresetSections(cards, '', '街拍');
  assert.ok(genreSec.length >= 1);
  assert.ok(genreSec.every((s) => s.cards.length > 0 && s.cards.every((c) => c.category === '街拍')));

  const mineOnly = M.filterPresetSections(cards, '我的配方', '街拍');
  assert.equal(mineOnly.length, 1);
  assert.equal(mineOnly[0].official, false);
});

ok('chunkPresetRows / formatPresetParamLines / frameLabelOf', () => {
  const body = PR.normalizePresetBody(undefined);
  const c1 = { key: 'a', name: 'A', meta: 'm', desc: '', official: true, category: '人像', body };
  const c2 = { key: 'b', name: 'B', meta: 'm', desc: '', official: true, category: '风景', body };
  const c3 = { key: 'c', name: 'C', meta: 'm', desc: '', official: false, category: '日常', body };
  const rows = M.chunkPresetRows([c1, c2, c3]);
  assert.equal(rows.length, 2);
  assert.equal(rows[0].length, 2);
  assert.equal(rows[1].length, 1);

  assert.equal(M.frameLabelOf('135_half'), '135 半格');
  assert.equal(M.frameLabelOf('unknown_gate'), 'unknown_gate');
  const lines = M.formatPresetParamLines(c1);
  assert.equal(lines.length, 6);
  assert.ok(lines[5].includes('135 全画幅'));
});

ok('previewAspectOf / calcCompareMaxH：引擎尺寸优先 + 360vp 折叠态高度上限', () => {
  assert.equal(M.previewAspectOf(0, 'kodak_portra_400', 560, 373), 560 / 373);
  assert.equal(M.previewAspectOf(0, 'kodak_portra_400', 0, 0), 1.5);
  const frameAr = M.previewAspectOf(2, '135', 0, 0);
  assert.ok(Math.abs(frameAr - 1 / 1.492) < 1e-9);
  assert.equal(M.calcCompareMaxH(1.5, 16, 8, 360), 107);
});

ok('moveVisibleInOrder：隐藏项原地不动，到边界返回 null', () => {
  const order = ['a', 'h1', 'b', 'c'];
  const vis = ['a', 'b', 'c'];
  const moved = M.moveVisibleInOrder(order, vis, 'a', 1);
  assert.deepEqual(moved.visible, ['b', 'a', 'c']);
  assert.deepEqual(moved.orderFull, ['b', 'h1', 'a', 'c']);
  assert.equal(M.moveVisibleInOrder(order, vis, 'a', -1), null);
  assert.equal(M.moveVisibleInOrder(order, vis, 'c', 1), null);
});

console.log(`\nmarketModel: ${pass} passed, ${fails.length} failed`);
if (fails.length > 0) {
  console.log(`FAILED: ${fails.join(' | ')}`);
  process.exit(1);
}
