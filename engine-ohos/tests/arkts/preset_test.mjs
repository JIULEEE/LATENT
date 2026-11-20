// 做什么：配方库内核（model/preset.ets）的契约测试 —— 名称规则、损坏文件、导入补默认、
//         applyPlan 五种组合、reorder 幂等。
// 为什么：这些逻辑错一个，用户看到的是「套用后照片没变」「导入一半失败」「顺序重启后回退」，
//         而它们全是纯函数，Node 两秒就能验完，不该等到真机点十几次。
// 跑法：node engine-ohos/tests/arkts/preset_test.mjs
//       （本文件自己生成 .build/*.ts，不依赖 run.sh 先跑过）
import assert from 'node:assert/strict';
import { copyFileSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '../../..');
const SRC = join(ROOT, 'app/entry/src/main/ets/model');
const BUILD = join(HERE, '.build');
mkdirSync(BUILD, { recursive: true });

// Node ESM 必须带扩展名；ArkTS 里不能带。只改 import 路径与 interface 的 import type。
const FILES = [
  'preset',
  'printParams',
  'shootParams',
  'frameParams',
  'gradeParams',
  'perspectiveMath',
  'geometryParams',
  'localAdjust',
  'materials',
  'paramSpec',
  'officialPresets'
];
for (const name of FILES) {
  const from = join(SRC, `${name}.ets`);
  const to = join(BUILD, `${name}.ts`);
  let text = readFileSync(from, 'utf8');
  text = text.replace(/from '\.\/([A-Za-z0-9_]+)'/g, "from './$1.ts'");
  text = text.replace(/^import \{ SliderSpec \}/m, 'import type { SliderSpec }');
  text = text.replace(/^import \{ FilmStock \}/m, 'import type { FilmStock }');
  writeFileSync(to, text);
}

const P = await import(pathToFileURL(join(BUILD, 'preset.ts')).href);
const PR = await import(pathToFileURL(join(BUILD, 'printParams.ts')).href);
const SH = await import(pathToFileURL(join(BUILD, 'shootParams.ts')).href);
const FR = await import(pathToFileURL(join(BUILD, 'frameParams.ts')).href);
const G = await import(pathToFileURL(join(BUILD, 'gradeParams.ts')).href);
const GEO = await import(pathToFileURL(join(BUILD, 'geometryParams.ts')).href);
const MAT = await import(pathToFileURL(join(BUILD, 'materials.ts')).href);
const L = await import(pathToFileURL(join(BUILD, 'localAdjust.ts')).href);
const O = await import(pathToFileURL(join(BUILD, 'officialPresets.ts')).href);
const OFFICIAL_JSON = join(ROOT, 'app/entry/src/main/resources/rawfile/presets/official.json');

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

/** 一个合法的当前项目 Recipe。 */
function recipe() {
  return {
    filmId: MAT.DEFAULT_FILM_ID,
    paperId: MAT.DEFAULT_PAPER_ID,
    print: { ...PR.NEUTRAL_PRINT },
    shoot: { ...SH.NEUTRAL_SHOOT },
    frame: { ...FR.NEUTRAL_FRAME },
    grade: { ...G.NEUTRAL_GRADE },
    lgg: { ...G.NEUTRAL_LGG },
    curves: G.parseCurves(undefined),
    hsl: G.parseHsl(undefined),
    geometry: { ...GEO.NEUTRAL_GEOMETRY, crop: { ...GEO.NEUTRAL_GEOMETRY.crop } },
    localAdjust: { ...L.NEUTRAL_LOCAL_ADJUST },
    sourceWidth: 4000,
    sourceHeight: 3000,
    sourceBits: 8,
    createdAt: 1000,
    updatedAt: 2000
  };
}

/** 由当前 Recipe 造一个 PresetBody。 */
function bodyOf(cur, over) {
  return { ...cur, schema: P.PRESET_SCHEMA, ...(over ?? {}) };
}

function meta(id, name) {
  return {
    id, name, createdAt: 1, updatedAt: 1,
    filmId: MAT.DEFAULT_FILM_ID, paperId: MAT.DEFAULT_PAPER_ID,
    frameId: '135', thumbPath: ''
  };
}

// ---------------------------------------------------------------------------
console.log('\n1. 名称规则：去空白 / ≤24 字 / 空名拒绝 / 同名允许');
ok('去首尾空白', () => {
  assert.equal(P.normalizePresetName('  暖调 Portra  '), '暖调 Portra');
});
ok('空名（含纯空白）抛中文 Error', () => {
  assert.throws(() => P.assertPresetName('   '), /配方名称不能为空/);
});
ok('超过 24 字截断', () => {
  const long = '一二三四五六七八九十一二三四五六七八九十一二三四五六七八九十';
  assert.equal([...P.normalizePresetName(long)].length, 24);
});
ok('同名允许：hasSameName 只提示，不阻止第二次保存', () => {
  const list = [meta('a', 'Portra 暖调')];
  assert.equal(P.hasSameName(list, '  Portra 暖调 '), true);
  // 没有「必须唯一」的断言入口；save 的语义就是允许重复。
  assert.equal(P.assertPresetName('Portra 暖调'), 'Portra 暖调');
});
ok('id = 时间戳 + 随机后缀，连续两次不同', () => {
  const a = P.newPresetId(1700000000000);
  const b = P.newPresetId(1700000000000);
  assert.match(a, /^[a-z0-9]+-[a-z0-9]{6}$/);
  assert.notEqual(a, b);
});

// ---------------------------------------------------------------------------
console.log('\n2. 损坏 / 版本不对的 preset.json 静默跳过；导入时抛原因');
ok('JSON 损坏 → parsePresetFile 返回 null', () => {
  assert.equal(P.parsePresetFile('{not json'), null);
});
ok('空内容 → null', () => {
  assert.equal(P.parsePresetFile(''), null);
});
ok('缺 body → null', () => {
  assert.equal(P.parsePresetFile(JSON.stringify({ meta: meta('a', 'x') })), null);
});
ok('schema 不是 1 → null（列表跳过）', () => {
  const bad = { meta: meta('a', 'x'), body: { schema: 2, filmId: 'x', paperId: 'y' } };
  assert.equal(P.parsePresetFile(JSON.stringify(bad)), null);
});
ok('导入损坏文件 → decodePresetFile 抛中文原因', () => {
  assert.throws(() => P.decodePresetFile('{not json'), /不是有效的配方文件：JSON 解析失败/);
});
ok('导入版本不对 → 抛「不支持的配方版本」', () => {
  const bad = { meta: meta('a', 'x'), body: { schema: 9 } };
  assert.throws(() => P.decodePresetFile(JSON.stringify(bad)), /不支持的配方版本：9/);
});
ok('合法文件可解析', () => {
  const cur = recipe();
  const text = JSON.stringify({ meta: meta('a', '暖调'), body: bodyOf(cur) });
  const file = P.parsePresetFile(text);
  assert.notEqual(file, null);
  assert.equal(file.meta.name, '暖调');
  assert.equal(file.body.schema, 1);
});

// ---------------------------------------------------------------------------
console.log('\n3. 导入缺字段：逐项补默认，不整体失败');
ok('缺 filmId / paperId / frame / print / shoot / 调色块 → 全补默认', () => {
  const raw = { schema: 1 };
  const body = P.normalizePresetBody(raw);
  assert.equal(body.schema, 1);
  assert.equal(body.filmId, MAT.DEFAULT_FILM_ID);
  assert.equal(body.paperId, MAT.DEFAULT_PAPER_ID);
  assert.equal(body.frame.overscan_format, '135');
  assert.deepEqual(body.print, PR.NEUTRAL_PRINT);
  assert.deepEqual(body.shoot, SH.NEUTRAL_SHOOT);
  assert.deepEqual(body.grade, G.NEUTRAL_GRADE);
  assert.deepEqual(body.lgg, G.NEUTRAL_LGG);
});
ok('未知 filmId → 默认胶片；未知 paperId → 该胶片默认相纸', () => {
  const body = P.normalizePresetBody({ schema: 1, filmId: 'no_such_film', paperId: 'no_such_paper' });
  assert.equal(body.filmId, MAT.DEFAULT_FILM_ID);
  const film = MAT.findFilm(body.filmId);
  assert.equal(body.paperId, MAT.defaultPaperFor(film).id);
});
ok('未知片门 → 135', () => {
  const body = P.normalizePresetBody({
    schema: 1,
    frame: { ...FR.NEUTRAL_FRAME, overscan_format: 'not_a_gate' }
  });
  assert.equal(body.frame.overscan_format, '135');
});
ok('只给 print 的一部分 → 其余字段补中性', () => {
  const body = P.normalizePresetBody({ schema: 1, print: { print_exposure: 0.5 } });
  assert.equal(body.print.print_exposure, 0.5);
  assert.equal(body.print.m_filter_shift, PR.NEUTRAL_PRINT.m_filter_shift);
});
ok('meta 缺 frameId 时从 body.frame 反推', () => {
  const cur = recipe();
  cur.frame = { ...FR.NEUTRAL_FRAME, overscan_format: '120_6x6' };
  const file = P.decodePresetFile(JSON.stringify({
    meta: { ...meta('a', 'x'), frameId: undefined },
    body: bodyOf(cur)
  }));
  assert.equal(file.meta.frameId, '120_6x6');
});

// ---------------------------------------------------------------------------
console.log('\n4. applyPlan：五种组合 + 项目专属字段不被覆盖');
ok('全同：三个 changed 都是 false，merged 等于 current', () => {
  const cur = recipe();
  const plan = P.applyPlan(cur, bodyOf(cur));
  assert.equal(plan.shootChanged, false);
  assert.equal(plan.printChanged, false);
  assert.equal(plan.gradeChanged, false);
  assert.deepEqual(plan.merged, cur);
});
ok('仅印相变：printChanged=true，其余 false', () => {
  const cur = recipe();
  const preset = bodyOf(cur, { print: { ...cur.print, print_exposure: 1.25 } });
  const plan = P.applyPlan(cur, preset);
  assert.equal(plan.printChanged, true);
  assert.equal(plan.shootChanged, false);
  assert.equal(plan.gradeChanged, false);
  assert.equal(plan.merged.print.print_exposure, 1.25);
});
ok('仅调色变（grade 整块覆盖）：gradeChanged=true，其余 false', () => {
  const cur = recipe();
  const preset = bodyOf(cur, { grade: { ...cur.grade, temperature: 30 } });
  const plan = P.applyPlan(cur, preset);
  assert.equal(plan.gradeChanged, true);
  assert.equal(plan.printChanged, false);
  assert.equal(plan.shootChanged, false);
  assert.equal(plan.merged.grade.temperature, 30);
  // 整块覆盖：未改的键取 preset 的值，而不是与 current 合并。
  assert.equal(plan.merged.grade.tint, cur.grade.tint);
});
ok('undefined 保留：preset 没给的块用 current', () => {
  const cur = recipe();
  cur.grade = { ...cur.grade, temperature: 42 };
  cur.shoot = { ...cur.shoot, grain_amount: 0.7 };
  const preset = bodyOf(cur, { grade: undefined, lgg: undefined, curves: undefined, hsl: undefined, shoot: undefined });
  const plan = P.applyPlan(cur, preset);
  assert.equal(plan.merged.grade.temperature, 42);
  assert.equal(plan.merged.shoot.grain_amount, 0.7);
  assert.equal(plan.gradeChanged, false);
  assert.equal(plan.shootChanged, false);
});
// v0.48.2 M1：缺块配方经 decodePresetFile 后仍为 undefined，applyPlan 保留当前值。
function partialBody(cur, extra) {
  return { schema: 1, filmId: cur.filmId, paperId: cur.paperId, ...(extra ?? {}) };
}
function partialFile(cur, extra, metaOver) {
  return P.decodePresetFile(JSON.stringify({
    meta: { ...meta('p', '缺字段'), ...(metaOver ?? {}) },
    body: partialBody(cur, extra)
  }));
}
ok('M1 缺 grade → 保留 current.grade', () => {
  const cur = recipe();
  cur.grade = { ...cur.grade, temperature: 42 };
  const plan = P.applyPlan(cur, partialFile(cur).body);
  assert.equal(plan.merged.grade, cur.grade);
  assert.equal(plan.merged.grade.temperature, 42);
  assert.equal(plan.gradeChanged, false);
});
ok('M1 缺 lgg → 保留 current.lgg', () => {
  const cur = recipe();
  cur.lgg = { ...cur.lgg, lift_r: 0.12 };
  const plan = P.applyPlan(cur, partialFile(cur).body);
  assert.equal(plan.merged.lgg, cur.lgg);
  assert.equal(plan.gradeChanged, false);
});
ok('M1 缺 curves → 保留 current.curves', () => {
  const cur = recipe();
  const plan = P.applyPlan(cur, partialFile(cur).body);
  assert.equal(plan.merged.curves, cur.curves);
  assert.equal(plan.gradeChanged, false);
});
ok('M1 缺 hsl → 保留 current.hsl', () => {
  const cur = recipe();
  const plan = P.applyPlan(cur, partialFile(cur).body);
  assert.equal(plan.merged.hsl, cur.hsl);
  assert.equal(plan.gradeChanged, false);
});
ok('M1 缺 geometry → 保留 current.geometry', () => {
  const cur = recipe();
  const plan = P.applyPlan(cur, partialFile(cur).body);
  assert.equal(plan.merged.geometry, cur.geometry);
});
ok('M1 缺 frame → 保留 current.frame（meta 也没有 frameId）', () => {
  const cur = recipe();
  cur.frame = { ...cur.frame, overscan_format: '120_6x6' };
  const file = partialFile(cur, undefined, { frameId: undefined });
  assert.equal(file.body.frame, undefined);
  const plan = P.applyPlan(cur, file.body);
  assert.equal(plan.merged.frame, cur.frame);
  assert.equal(plan.merged.frame.overscan_format, '120_6x6');
});
ok('B2 撤销：applyPlan 不修改 current（快照可复用）', () => {
  const cur = recipe();
  const before = JSON.parse(JSON.stringify(cur));
  P.applyPlan(cur, bodyOf(cur, { print: { ...cur.print, print_exposure: 1.5 } }));
  assert.deepEqual(cur, before);
});
ok('B2 撤销：套用后再套回原配方可还原', () => {
  const cur = recipe();
  const preset = bodyOf(cur, { grade: { ...cur.grade, temperature: 30 } });
  const applied = P.applyPlan(cur, preset).merged;
  const restored = P.applyPlan(applied, bodyOf(cur)).merged;
  assert.deepEqual(restored, cur);
});

ok('全变：三个 changed 全 true', () => {
  const cur = recipe();
  const preset = bodyOf(cur, {
    print: { ...cur.print, print_exposure: -0.5 },
    shoot: { ...cur.shoot, grain_amount: 0.9 },
    grade: { ...cur.grade, saturation: 20 },
    lgg: { ...cur.lgg, lift_r: 0.1 }
  });
  const plan = P.applyPlan(cur, preset);
  assert.equal(plan.printChanged, true);
  assert.equal(plan.shootChanged, true);
  assert.equal(plan.gradeChanged, true);
});
ok('项目专属字段永远用 current（配方不覆盖尺寸/时间戳）', () => {
  const cur = recipe();
  const preset = bodyOf(cur, { sourceWidth: 1, sourceHeight: 2, createdAt: 9, updatedAt: 9 });
  const plan = P.applyPlan(cur, preset);
  assert.equal(plan.merged.sourceWidth, 4000);
  assert.equal(plan.merged.sourceHeight, 3000);
  assert.equal(plan.merged.createdAt, 1000);
  assert.equal(plan.merged.updatedAt, 2000);
});

// ---------------------------------------------------------------------------
console.log('\n5. reorder：幂等 + 丢未知 + 保留缺失');
ok('正常重排', () => {
  assert.deepEqual(P.mergeOrder(['a', 'b', 'c'], ['c', 'a', 'b']), ['c', 'a', 'b']);
});
ok('未知 id 丢掉、缺失 id 追加末尾', () => {
  assert.deepEqual(P.mergeOrder(['a', 'b', 'c'], ['x', 'c']), ['c', 'a', 'b']);
});
ok('重复 id 只留第一次', () => {
  assert.deepEqual(P.mergeOrder(['a', 'b'], ['b', 'b', 'a']), ['b', 'a']);
});
ok('幂等：再排一次结果不变', () => {
  const first = P.mergeOrder(['a', 'b', 'c'], ['c', 'x']);
  const second = P.mergeOrder(first, ['c', 'x']);
  assert.deepEqual(second, first);
});


// ---------------------------------------------------------------------------
// 市场 › 配方：官方数据 / 导入重名 / 导出文件名 / 套用（FR-172、FR-173）
// ---------------------------------------------------------------------------
const officialText = readFileSync(OFFICIAL_JSON, 'utf8');

ok('官方 official.json 能解析出 33 条且字段合法', () => {
  const list = O.parseOfficialPresets(officialText);
  assert.equal(list.length, 33);
  for (const preset of list) {
    assert.ok(preset.id.length > 0, preset.name);
    assert.ok(preset.name.length > 0, preset.id);
    assert.equal(preset.body.schema, P.PRESET_SCHEMA, preset.id);
    assert.ok(preset.body.filmId.length > 0, preset.id);
    assert.ok(preset.body.paperId.length > 0, preset.id);
    assert.ok(preset.body.print.print_exposure > 0, preset.id);
    assert.ok(Number.isFinite(preset.body.grade.contrast), preset.id);
    const film = MAT.findFilm(preset.body.filmId);
    const paper = MAT.findPaper(preset.body.paperId);
    assert.ok(film !== null && paper !== null, preset.id);
    assert.ok(MAT.isCompatible(film, paper), `${preset.id} 黑白/彩色材料不兼容`);
  }
  const ids = new Set(list.map((p) => p.id));
  assert.equal(ids.size, list.length, 'id 必须唯一');
});

ok('官方配方只读：解析模型不暴露任何写入口', () => {
  const writers = Object.keys(O).filter((k) => /save|write|delete|remove|rename/i.test(k));
  assert.deepEqual(writers, []);
  const a = O.parseOfficialPresets(officialText);
  const b = O.parseOfficialPresets(officialText);
  a[0].body.filmId = 'tampered';
  assert.notEqual(a[0].body.filmId, b[0].body.filmId);
  assert.ok(O.findOfficialPreset(b, b[0].id) !== null);
});

ok('导入重名：追加 (1)/(2)，不覆盖已有配方', () => {
  assert.equal(P.uniquePresetName('Portra 人像', []), 'Portra 人像');
  assert.equal(P.uniquePresetName('Portra 人像', ['Portra 人像']), 'Portra 人像(1)');
  assert.equal(P.uniquePresetName('Portra 人像', ['Portra 人像', 'Portra 人像(1)']), 'Portra 人像(2)');
  assert.equal(P.uniquePresetName('gold', ['Gold']), 'gold');
});

ok('非法 json：给中文原因，不抛英文异常', () => {
  // parsePresetFile 是宽松版（返回 null）；界面走 decodePresetFile，要中文原因。
  assert.equal(P.parsePresetFile('{ not json'), null);
  assert.throws(() => P.decodePresetFile('{ not json'), /不是有效的配方文件：JSON 解析失败/);
  assert.throws(() => P.decodePresetFile(''), /不是有效的配方文件：JSON 解析失败/);
  assert.throws(() => P.decodePresetFile('{"meta":{}}'), /缺少 body/);
  assert.throws(() => P.decodePresetFile('{"body":{}}'), /不支持的配方版本/);
  assert.throws(() => P.decodePresetFile('{"body":{},"schema":1}'), /缺少配方 id/);
  assert.deepEqual(O.parseOfficialPresets('{ not json'), []);
  assert.deepEqual(O.parseOfficialPresets('{"id":"x"}'), []);
});

ok('导出文件名：非法字符替换、补 .latentpreset', () => {
  assert.equal(P.shareFileName('Portra 人像'), 'Portra 人像.latentpreset');
  assert.equal(P.shareFileName('a/b:c*?"<>|'), 'a_b_c______.latentpreset');
  assert.equal(P.shareFileName(''), '配方.latentpreset');
});

ok('官方配方套用到 Recipe：只覆盖配方字段，项目字段保留', () => {
  const presets = O.parseOfficialPresets(officialText);
  const official = O.findOfficialPreset(presets, 'official_portra_portrait');
  assert.ok(official !== null);
  const cur = recipe();
  const plan = P.applyPlan(cur, official.body);
  assert.equal(plan.printChanged, true);
  assert.equal(plan.merged.filmId, 'kodak_portra_400');
  assert.equal(plan.merged.paperId, 'kodak_endura_premier');
  assert.equal(plan.merged.print.print_exposure, official.body.print.print_exposure);
  assert.equal(plan.merged.grade.contrast, official.body.grade.contrast);
  assert.equal(plan.merged.sourceWidth, cur.sourceWidth);
  assert.equal(plan.merged.sourceHeight, cur.sourceHeight);
  // 原 Recipe 不被就地修改（recipe() 的默认胶片本来就是 portra，用整份快照比较）
  assert.equal(JSON.stringify(cur), JSON.stringify(recipe()));
});

// ---------------------------------------------------------------------------
console.log('');
console.log('8. v0.52.1 新增：geometry/local 合并标志 + 预览 delta');

ok('applyPlan：geometry/localAdjust 合并并置变化标志', () => {
  const cur = recipe();
  const geom = {
    ...GEO.NEUTRAL_GEOMETRY,
    crop: { x: 0.1, y: 0.12, w: 0.8, h: 0.76 },
    quarterTurns: 1,
    rotationDeg: 5,
    flipH: true,
    flipV: false,
    lockGate: false
  };
  const local = {
    ...L.NEUTRAL_LOCAL_ADJUST,
    active: true,
    shape: 1,
    centerX: 0.2,
    centerY: 0.7,
    angle: 12,
    length: 1.5,
    feather: 0.4,
    ev: 4
  };
  const plan = P.applyPlan(cur, { geometry: geom, localAdjust: local });
  assert.deepEqual(plan.merged.geometry, geom);
  assert.deepEqual(plan.merged.localAdjust, local);
  assert.equal(plan.geometryChanged, true);
  assert.equal(plan.localChanged, true);
});

ok('applyPlan：geometry/local 未变时两个标志为 false', () => {
  const cur = recipe();
  const plan = P.applyPlan(cur, {});
  assert.equal(plan.geometryChanged, false);
  assert.equal(plan.localChanged, false);
});

ok('预览 delta：局部调整启用时含 local_adjust_active 八键；关闭时零键', () => {
  const on = L.localJson(L.normalizeLocalAdjust({
    ...L.NEUTRAL_LOCAL_ADJUST,
    active: true,
    shape: 1,
    centerX: 0.2,
    centerY: 0.7,
    angle: 12,
    length: 1.5,
    feather: 0.4,
    ev: 4
  }));
  const keys = [
    'local_adjust_active', 'local_mask_shape', 'local_mask_center_x', 'local_mask_center_y',
    'local_mask_angle', 'local_mask_length', 'local_mask_feather', 'local_adjust_ev',
    'local_adjust_temp', 'local_adjust_sat'
  ];
  for (const key of keys) assert.ok(on.includes(`"${key}"`), `缺少 ${key}: ${on}`);
  // v0.54.0 审计 A5：关闭态显式发 active:false（复用会话撤销局部才生效），其余七键仍不发。
  assert.equal(L.localJson(L.normalizeLocalAdjust(undefined)), '{"local_adjust_active":false}');
  // 预览 applyDelta 用的几何门：中性跳过，非中性才发八键。
  assert.equal(GEO.isNeutralGeometry(GEO.parseGeometry(undefined)), true);
  assert.equal(GEO.isNeutralGeometry(GEO.parseGeometry({
    ...GEO.NEUTRAL_GEOMETRY,
    quarterTurns: 1
  })), false);
});

console.log(`\n结果：${pass} 项通过，${fails.length} 项失败`);
if (fails.length > 0) {
  console.log('失败项：' + fails.join(' / '));
  process.exit(1);
}
