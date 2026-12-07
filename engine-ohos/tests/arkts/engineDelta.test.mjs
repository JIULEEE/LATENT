// 做什么：验证 `model/engineDelta.ets` 作为引擎参数 JSON 拼接与开会话序列化的单一真相源。
//         覆盖：负片、正片（scan_film）、无胶片（film_bypass）、宽容度曲线（latitudeCurve）、
//         默认态直出（source_direct）、换胶片（film_stock）、强制重查中性（forcePrintStock）
//         以及 EditorVM / batchExport / presetPreviewService / engineService 四处源码接线。
// 用法：bash engine-ohos/tests/arkts/run.sh
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '../../..');
const load = (f) => import(pathToFileURL(join(HERE, '.build', f)).href);

const ED = await load('engineDelta.ts');
const MAT = await load('materials.ts');
const SH = await load('shootParams.ts');
const FR = await load('frameParams.ts');
const GE = await load('geometryParams.ts');
const LO = await load('localAdjust.ts');

let pass = 0;
const fails = [];
function ok(name, fn) {
  try { fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { fails.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
}

console.log('\n1. resolveFilmFlags：统一胶片标志解析');
ok('负片：filmBypass=false, scanFilm=false, engineFilmId=原值', () => {
  assert.deepEqual(ED.resolveFilmFlags('kodak_portra_400'), {
    engineFilmId: 'kodak_portra_400',
    filmBypass: false,
    scanFilm: false
  });
});

ok('彩色反转片（正片）：filmBypass=false, scanFilm=true', () => {
  for (const id of ['fujifilm_velvia_100', 'kodak_ektachrome_100', 'fujifilm_provia_100f']) {
    assert.deepEqual(ED.resolveFilmFlags(id), {
      engineFilmId: id,
      filmBypass: false,
      scanFilm: true
    });
  }
});

ok('无胶片（none）：filmBypass=true, scanFilm=false, engineFilmId=DEFAULT_FILM_ID', () => {
  assert.deepEqual(ED.resolveFilmFlags('none'), {
    engineFilmId: MAT.DEFAULT_FILM_ID,
    filmBypass: true,
    scanFilm: false
  });
});

console.log('\n2. buildEngineParamsDelta：核心场景');
ok('负片全量 delta：film_bypass=false, scan_film=false, 含 shoot/frame/geometry', () => {
  const raw = ED.buildEngineParamsDelta({
    filmId: 'kodak_portra_400',
    printDeltaJson: '{"print_exposure":0.25}',
    shoot: SH.NEUTRAL_SHOOT,
    frame: FR.NEUTRAL_FRAME,
    geometry: GE.NEUTRAL_GEOMETRY,
    localAdjust: LO.NEUTRAL_LOCAL_ADJUST
  });
  const d = JSON.parse(raw);
  assert.equal(d.print_exposure, 0.25);
  assert.equal(d.film_bypass, false);
  assert.equal(d.scan_film, false);
  assert.equal(d.overscan_active, false);
  assert.equal(d.geometry_quarter_turns, 0);
  assert.equal('source_direct' in d, false, '未传 sourceDirect 时不重复下发');
});

ok('正片（反转片）：scan_film=true, film_bypass=false', () => {
  const d = JSON.parse(ED.buildEngineParamsDelta({
    filmId: 'fujifilm_velvia_100',
    shoot: SH.NEUTRAL_SHOOT
  }));
  assert.equal(d.scan_film, true);
  assert.equal(d.film_bypass, false);
});

ok('无胶片（none）：film_bypass=true, scan_film=false, 且换胶片时下发 DEFAULT_FILM_ID', () => {
  const d = JSON.parse(ED.buildEngineParamsDelta({
    filmId: 'none',
    committedFilmId: 'kodak_gold_200'
  }));
  assert.equal(d.film_bypass, true);
  assert.equal(d.scan_film, false);
  assert.equal(d.film_stock, MAT.DEFAULT_FILM_ID);
});

ok('宽容度曲线（latitudeCurve）：合法 JSON 合入，空串或非法字符串忽略', () => {
  const curve = '{"scene_latitude_norm":"power","scene_latitude_highlight_knee":1.5}';
  const d1 = JSON.parse(ED.buildEngineParamsDelta({
    filmId: 'kodak_portra_400',
    latitudeCurve: curve
  }));
  assert.equal(d1.scene_latitude_norm, 'power');
  assert.equal(d1.scene_latitude_highlight_knee, 1.5);

  const d2 = JSON.parse(ED.buildEngineParamsDelta({
    filmId: 'kodak_portra_400',
    latitudeCurve: ''
  }));
  assert.equal('scene_latitude_norm' in d2, false);

  const d3 = JSON.parse(ED.buildEngineParamsDelta({
    filmId: 'kodak_portra_400',
    latitudeCurve: 'not-json'
  }));
  assert.equal('scene_latitude_norm' in d3, false);
});

ok('默认态直出（source_direct）：true / false 精确下发', () => {
  const dTrue = JSON.parse(ED.buildEngineParamsDelta({
    filmId: 'none',
    sourceDirect: true
  }));
  assert.equal(dTrue.source_direct, true);
  assert.equal(dTrue.film_bypass, true);
  assert.equal(dTrue.scan_film, false);

  const dFalse = JSON.parse(ED.buildEngineParamsDelta({
    filmId: 'kodak_portra_400',
    sourceDirect: false
  }));
  assert.equal(dFalse.source_direct, false);
});

ok('skipNeutralGeometry：中性跳过、非中性保留', () => {
  const dSkip = JSON.parse(ED.buildEngineParamsDelta({
    filmId: 'kodak_portra_400',
    geometry: GE.NEUTRAL_GEOMETRY,
    skipNeutralGeometry: true
  }));
  assert.equal('geometry_quarter_turns' in dSkip, false);

  const rotated = { ...GE.NEUTRAL_GEOMETRY, quarterTurns: 1 };
  const dKeep = JSON.parse(ED.buildEngineParamsDelta({
    filmId: 'kodak_portra_400',
    geometry: rotated,
    skipNeutralGeometry: true
  }));
  assert.equal(dKeep.geometry_quarter_turns, 1);
});

ok('forcePrintStock：缺失时补发 print_stock，已存在时不重复', () => {
  const raw1 = ED.buildEngineParamsDelta({
    filmId: 'kodak_portra_400',
    forcePrintStock: 'kodak_portra_endura'
  });
  assert.equal(JSON.parse(raw1).print_stock, 'kodak_portra_endura');

  const raw2 = ED.buildEngineParamsDelta({
    filmId: 'kodak_portra_400',
    printDeltaJson: '{"print_stock":"fujifilm_crystal_archive"}',
    forcePrintStock: 'kodak_portra_endura'
  });
  assert.equal((raw2.match(/"print_stock"/g) || []).length, 1);
  assert.equal(JSON.parse(raw2).print_stock, 'fujifilm_crystal_archive');
});

console.log('\n3. serializeRenderParams：开会话参数序列化');
ok('负片补 scan_film=false，反转片补 scan_film=true，film_bypass=true 强制 scan_film=false', () => {
  const base = {
    input_color_space: 'sRGB',
    output_color_space: 'sRGB',
    film_stock: 'kodak_portra_400',
    print_stock: 'kodak_portra_endura',
    preview_long_edge: 1600
  };
  assert.equal(JSON.parse(ED.serializeRenderParams(base)).scan_film, false);
  assert.equal(
    JSON.parse(ED.serializeRenderParams({ ...base, film_stock: 'fujifilm_velvia_100' })).scan_film,
    true
  );
  assert.equal(
    JSON.parse(ED.serializeRenderParams({
      ...base,
      film_stock: 'fujifilm_velvia_100',
      film_bypass: true
    })).scan_film,
    false
  );
  assert.equal(
    JSON.parse(ED.serializeRenderParams({ ...base, scan_film: true })).scan_film,
    true,
    '显式传入 scan_film 不覆盖'
  );
});

console.log('\n4. 源码接线：四处入口均收口到 model/engineDelta');
const readEts = (rel) => readFileSync(join(ROOT, 'app/entry/src/main/ets', rel), 'utf8');
ok('EditorVM / batchExport / presetPreviewService / engineService 均引用 model/engineDelta', () => {
  assert.ok(readEts('viewmodels/EditorVM.ets').includes("from '../model/engineDelta'"));
  assert.ok(readEts('services/batchExport.ets').includes("from '../model/engineDelta'"));
  const prev = readEts('services/presetPreviewService.ets');
  assert.ok(prev.includes("from '../model/engineDelta'"));
  assert.ok(prev.includes('shouldSourceDirect('), 'presetPreviewService 应接入 source_direct 判定');
  assert.ok(prev.includes('latitudeCurve: body.latitudeCurve'), 'presetPreviewService 应透传 latitudeCurve');
  assert.ok(!prev.includes("filmId === 'none'"), 'presetPreviewService 不再手写 filmId === none');
  assert.ok(readEts('services/engineService.ets').includes('serializeRenderParams(params)'));
});

const total = pass + fails.length;
console.log(`\nPASS ${pass}/${total}`);
if (fails.length > 0) {
  console.error(`FAILED: ${fails.join(', ')}`);
  process.exit(1);
}
console.log('ALL OK (engineDelta)');
