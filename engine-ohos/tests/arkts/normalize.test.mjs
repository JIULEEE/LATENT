// 做什么：钉住 v0.49.0 审查 B1/M9/M10 的读取侧补齐——
//   normalizeFrame / normalizeShoot / normalizePrint 缺键补默认，
//   且补完之后 frameJson / shootJson / printJson 一定是合法 JSON（不能出现 undefined）。
// 为什么：老工程缺 `overscan_pair` 时，批量 set_params 会拿到 `"overscan_pair": undefined`，
//         引擎直接拒收，用户只看到「导出失败」。
// 用法：bash engine-ohos/tests/arkts/run.sh
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '../../..');
const load = (f) => import(pathToFileURL(join(HERE, '.build', f)).href);
const fp = await load('frameParams.ts');
const sp = await load('shootParams.ts');
const pp = await load('printParams.ts');

let pass = 0;
const failures = [];
function ok(name, fn) {
  try { fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { failures.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
}

// ---- B1：老工程缺 overscan_pair ----
ok('B1 normalizeFrame：缺 overscan_pair 时补 false，frameJson 合法 JSON', () => {
  const old = { overscan_active: true, overscan_format: '135' };
  const fixed = fp.normalizeFrame(old);
  assert.equal(fixed.overscan_pair, false);
  const json = fp.frameJson(fixed);
  assert.ok(!json.includes('undefined'), json);
  const parsed = JSON.parse(json);
  assert.equal(parsed.overscan_pair, false);
  assert.equal(Object.keys(parsed).length, 19);
});

ok('B1/M9 normalizeFrame：135_half 保留 true；非 135_half 强制 false', () => {
  const half = fp.normalizeFrame({ overscan_format: '135_half', overscan_pair: true });
  assert.equal(half.overscan_pair, true);
  const full = fp.normalizeFrame({ overscan_format: '135', overscan_pair: true });
  assert.equal(full.overscan_pair, false);
});

// ---- M10：shoot / print 同样补齐 ----
ok('M10 normalizeShoot：缺键补默认，shootJson 不含 undefined', () => {
  const fixed = sp.normalizeShoot({ grain_active: true });
  assert.equal(fixed.grain_active, true);
  assert.equal(fixed.grain_amount, sp.NEUTRAL_SHOOT.grain_amount);
  // v0.59.x：旧配方/旧项目没有 camera_filter_density → 补标称 1.0，行为不变。
  assert.equal(fixed.camera_filter_density, 1.0);
  const json = sp.shootJson(fixed);
  assert.ok(!json.includes('undefined'), json);
  assert.equal(typeof JSON.parse(json), 'object');
  assert.equal(JSON.parse(json).camera_filter_density, 1.0);
});

// ---- P1：导入侧 density 的类型/范围校验 ----
ok('P1 normalizeShoot：密度只收有限 number，夹到 [0,1]，脏值回中性 1.0', () => {
  const cases = [
    ['0.5', 1.0],                       // 运行时可能是字符串（旧版/手改配方）
    [2, 1.0],                           // 越界上沿
    [-1, 0],                            // 越界下沿
    [Number.NaN, 1.0],
    [Number.POSITIVE_INFINITY, 1.0],
    [Number.NEGATIVE_INFINITY, 1.0],
    [null, 1.0],
    [undefined, 1.0],
    [{ v: 0.5 }, 1.0],
    [0.25, 0.25],                       // 合法值原样保留
    [0, 0],
    [1, 1.0]
  ];
  for (const [input, want] of cases) {
    const got = sp.normalizeShoot({ camera_filter_density: input }).camera_filter_density;
    assert.equal(got, want, `density ${String(input)} → ${got}，应为 ${want}`);
  }
  assert.equal(sp.normalizeShoot({}).camera_filter_density, 1.0, '缺键 → 1.0');
});

// ---- P1：camera_filter 白名单 ----
ok('P1 normalizeShoot：camera_filter 未知 id 回空串，合法 id 原样保留', () => {
  assert.equal(sp.normalizeShoot({ camera_filter: 'w99' }).camera_filter, '');
  assert.equal(sp.normalizeShoot({ camera_filter: 'W8' }).camera_filter, '');
  assert.equal(sp.normalizeShoot({ camera_filter: 'w8' }).camera_filter, 'w8');
  assert.equal(sp.normalizeShoot({}).camera_filter, '', '缺键 → 无滤镜');
});

ok('P1 本地白名单与 model/cameraFilters.ets 的 CAMERA_FILTERS[].id 完全一致', () => {
  const src = readFileSync(join(ROOT, 'app/entry/src/main/ets/model/cameraFilters.ets'), 'utf8');
  const ids = [...src.matchAll(/\{\s*id:\s*'([^']*)'/g)].map((m) => m[1]);
  assert.ok(ids.length >= 2, `没从 cameraFilters.ets 读到 id：${JSON.stringify(ids)}`);
  for (const id of ids) {
    assert.equal(sp.normalizeShoot({ camera_filter: id }).camera_filter, id,
      `shootParams 白名单漏了 cameraFilters.ets 的 "${id}"`);
  }
  // 反向也查：本地表不能多出 CAMERA_FILTERS 没有的 id（源码对拍，避免导出内部常量）。
  const spSrc = readFileSync(join(ROOT, 'app/entry/src/main/ets/model/shootParams.ets'), 'utf8');
  const block = spSrc.match(/KNOWN_CAMERA_FILTER_IDS:\s*string\[\]\s*=\s*\[([\s\S]*?)\]/);
  assert.ok(block, 'shootParams.ets 里找不到 KNOWN_CAMERA_FILTER_IDS');
  const localIds = [...block[1].matchAll(/'([^']*)'/g)].map((m) => m[1]);
  assert.deepEqual(localIds.slice().sort(), ids.slice().sort(),
    'shootParams 本地白名单与 cameraFilters.ets 的 id 集合必须完全一致');
  assert.equal(sp.normalizeShoot({ camera_filter: 'w99' }).camera_filter, '');
});

ok('M10 normalizePrint：空对象补全 18 键，printJson 可解析', () => {
  const fixed = pp.normalizePrint({});
  assert.equal(fixed.print_exposure, pp.NEUTRAL_PRINT.print_exposure);
  assert.equal(fixed.enlarger_illuminant, pp.NEUTRAL_PRINT.enlarger_illuminant);
  const json = pp.printJson(fixed);
  assert.ok(!json.includes('undefined'), json);
  assert.equal(typeof JSON.parse(json), 'object');
});

// ---- v0.59.39 审核 R3：数值字段统一收口，字符串数值不再让 .toFixed 抛错 ----
ok('R3 normalizeShoot：字符串数值回中性，shootJson 不抛且 JSON 合法', () => {
  const fixed = sp.normalizeShoot({ ...sp.NEUTRAL_SHOOT, grain_amount: '1.5' });
  assert.equal(fixed.grain_amount, sp.NEUTRAL_SHOOT.grain_amount);
  const json = sp.shootJson(fixed);
  assert.equal(typeof JSON.parse(json), 'object');
  assert.equal(JSON.parse(json).grain_amount, sp.NEUTRAL_SHOOT.grain_amount);
});

ok('R3 normalizeShoot：有限值夹到引擎量程（99→2、film_format 1→4）', () => {
  assert.equal(sp.normalizeShoot({ ...sp.NEUTRAL_SHOOT, grain_amount: 99 }).grain_amount, 2);
  assert.equal(sp.normalizeShoot({ ...sp.NEUTRAL_SHOOT, film_format_mm: 1 }).film_format_mm, 4);
  // 非有限回中性 base，而不是 clampShoot 的 r.lo（否则 film_format_mm 会变 4）
  assert.equal(sp.normalizeShoot({ ...sp.NEUTRAL_SHOOT, film_format_mm: Number.NaN }).film_format_mm,
    sp.NEUTRAL_SHOOT.film_format_mm);
});

ok('R3 normalizeShoot：auto_exposure_method 白名单，注入串回 center_weighted', () => {
  assert.equal(
    sp.normalizeShoot({ ...sp.NEUTRAL_SHOOT, auto_exposure_method: 'center_weighted","x":1' })
      .auto_exposure_method,
    'center_weighted');
  for (const id of ['center_weighted', 'average', 'median', 'balanced', 'center',
    'protect_highlights', 'protect_shadows']) {
    assert.equal(sp.normalizeShoot({ ...sp.NEUTRAL_SHOOT, auto_exposure_method: id })
      .auto_exposure_method, id, id);
  }
});

ok('R3 normalizePrint：字符串数值回中性，光源注入被白名单丢弃', () => {
  const evil = 'TH-KG3","film_bypass":true,"y":"';
  const fixed = pp.normalizePrint({
    ...pp.NEUTRAL_PRINT,
    print_exposure: '1.0',
    enlarger_illuminant: evil
  });
  assert.equal(fixed.print_exposure, pp.NEUTRAL_PRINT.print_exposure);
  assert.equal(fixed.enlarger_illuminant, 'TH-KG3');
  const delta = pp.printDelta(fixed, pp.NEUTRAL_PRINT);
  assert.equal('film_bypass' in JSON.parse(delta), false, delta);
});

ok('R3 normalizePrint：NEUTRAL_PRINT 幂等（deepEqual）', () => {
  assert.deepEqual(pp.normalizePrint(pp.NEUTRAL_PRINT), pp.NEUTRAL_PRINT);
  assert.deepEqual(pp.normalizePrint(pp.normalizePrint({})), pp.normalizePrint({}));
});

ok('R2 normalizeIlluminant：BB+温度放行，其余未知回 TH-KG3', () => {
  assert.equal(pp.normalizeIlluminant('BB3200'), 'BB3200');
  assert.equal(pp.normalizeIlluminant('BB99999'), 'BB99999');
  assert.equal(pp.normalizeIlluminant('D50'), 'D50');
  assert.equal(pp.normalizeIlluminant('BB12'), 'TH-KG3');
  assert.equal(pp.normalizeIlluminant('nope'), 'TH-KG3');
  assert.equal(pp.normalizeIlluminant(''), 'TH-KG3');
});

if (failures.length > 0) {
  console.error(`\nnormalize: ${pass} passed, ${failures.length} failed`);
  process.exit(1);
}
console.log(`\nnormalize: ${pass} passed`);
