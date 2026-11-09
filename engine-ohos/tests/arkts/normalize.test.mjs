// 做什么：钉住 v0.49.0 审查 B1/M9/M10 的读取侧补齐——
//   normalizeFrame / normalizeShoot / normalizePrint 缺键补默认，
//   且补完之后 frameJson / shootJson / printJson 一定是合法 JSON（不能出现 undefined）。
// 为什么：老工程缺 `overscan_pair` 时，批量 set_params 会拿到 `"overscan_pair": undefined`，
//         引擎直接拒收，用户只看到「导出失败」。
// 用法：bash engine-ohos/tests/arkts/run.sh
import assert from 'node:assert/strict';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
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
  const json = sp.shootJson(fixed);
  assert.ok(!json.includes('undefined'), json);
  assert.equal(typeof JSON.parse(json), 'object');
});

ok('M10 normalizePrint：空对象补全 18 键，printJson 可解析', () => {
  const fixed = pp.normalizePrint({});
  assert.equal(fixed.print_exposure, pp.NEUTRAL_PRINT.print_exposure);
  assert.equal(fixed.enlarger_illuminant, pp.NEUTRAL_PRINT.enlarger_illuminant);
  const json = pp.printJson(fixed);
  assert.ok(!json.includes('undefined'), json);
  assert.equal(typeof JSON.parse(json), 'object');
});

if (failures.length > 0) {
  console.error(`\nnormalize: ${pass} passed, ${failures.length} failed`);
  process.exit(1);
}
console.log(`\nnormalize: ${pass} passed`);
