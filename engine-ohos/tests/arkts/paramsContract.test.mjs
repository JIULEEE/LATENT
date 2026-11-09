/**
 * 契约测试：App 能发给引擎的每一个参数键，必须在引擎 `kFields[]` 里存在，
 * 层别一致，且 App 侧的夹值区间**不超出**引擎的合法区间。
 *
 * 为什么值得单列一组：
 *  - `validate_delta` 对越界是**整包拒绝**（一个键越界，整次参数提交作废），
 *    表现只是"点了没反应"，日志里只有一行 `out of range`。
 *  - App 里的 `SHOOT_RANGE` / `PRINT_RANGE` 是手写常量，引擎 `kFields[]` 是另一份手写常量，
 *    两边漂移不会有任何编译期报错。
 * 真值来源：`engine-ohos/upstream/engine/src/core/params.cpp` 的 `kFields[]`（正则解析）。
 */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, resolve } from 'node:path';

const here = dirname(fileURLToPath(import.meta.url));
const root = resolve(here, '../../..');
const load = (name) => import(pathToFileURL(resolve(here, `.build/${name}.ts`)).href);

const shootMod = await load('shootParams');
const printMod = await load('printParams');
const { SHOOT_SPECS, NEUTRAL_SHOOT } = shootMod;
const { PRINT_SPECS, NEUTRAL_PRINT } = printMod;

const cpp = readFileSync(resolve(root, 'engine-ohos/upstream/engine/src/core/params.cpp'), 'utf8');

/** 解析 `kFields[]`：{"key", "path", TYPE, LAYER, bool, min, max, bool}, */
function parseFields(text) {
  const out = new Map();
  const re = /^\s*\{("(?:[^"\\]|\\.)*")\s*,\s*"(?:[^"\\]|\\.)*"\s*,\s*([A-Z])\s*,\s*(SHOOT|PRINT)\s*,\s*(true|false)\s*,\s*(-?[\d.]+(?:[eE][-+]?\d+)?)\s*,\s*(-?[\d.]+(?:[eE][-+]?\d+)?)\s*,\s*(true|false)\s*\}/gm;
  let m;
  while ((m = re.exec(text)) !== null) {
    const key = JSON.parse(m[1]);
    out.set(key, {
      type: m[2],
      layer: m[3],
      min: Number(m[5]),
      max: Number(m[6]),
    });
  }
  return out;
}

const fields = parseFields(cpp);

let pass = 0;
function ok(name, fn) {
  fn();
  pass++;
  console.log(`  ✓ ${name}`);
}

console.log('paramsContract');

ok('kFields[] 解析成功（至少 40 个键，含 SHOOT 与 PRINT）', () => {
  assert.ok(fields.size >= 40, `只解析到 ${fields.size} 个键`);
  const layers = new Set([...fields.values()].map((f) => f.layer));
  assert.ok(layers.has('SHOOT'));
  assert.ok(layers.has('PRINT'));
});

ok('每个 SHOOT_SPECS 键都在 kFields[] 里，且层别是 SHOOT', () => {
  for (const spec of SHOOT_SPECS) {
    const f = fields.get(spec.key);
    assert.ok(f, `引擎没有这个键: ${spec.key}`);
    assert.equal(f.layer, 'SHOOT', `${spec.key} 层别应为 SHOOT，实际 ${f.layer}`);
  }
});

ok('每个 PRINT_SPECS 键都在 kFields[] 里，且层别是 PRINT', () => {
  for (const spec of PRINT_SPECS) {
    const f = fields.get(spec.key);
    assert.ok(f, `引擎没有这个键: ${spec.key}`);
    assert.equal(f.layer, 'PRINT', `${spec.key} 层别应为 PRINT，实际 ${f.layer}`);
  }
});

ok('每个开关/枚举键（film_stock / 各 *_active）都在 kFields[] 里', () => {
  const keys = [
    'film_stock', 'print_stock',
    'grain_active', 'grain_sublayers_active',
    'halation_active', 'dir_couplers_active',
    'contrast_mask_active', 'scene_latitude_active',
  ];
  for (const k of keys) {
    assert.ok(fields.has(k), `引擎没有这个键: ${k}`);
  }
});

// ★ PRINT_SPECS 的 min/max 是 **UI 单位**（M/Y 滤镜 -40..40 CC），
//   引擎收的是 -1..1，换算靠 spec.scale（engine = ui / scale）。
//   直接拿 UI 量程去比引擎量程会误报（我第一版就是这么错的）。
const toEngine = (spec, ui) => (spec.scale && spec.scale !== 0 ? ui / spec.scale : ui);

ok('中性值本身落在引擎合法区间内', () => {
  for (const spec of SHOOT_SPECS) {
    const f = fields.get(spec.key);
    const v = toEngine(spec, NEUTRAL_SHOOT[spec.key]);
    if (typeof v !== 'number') continue;
    assert.ok(v >= f.min && v <= f.max, `${spec.key} 中性值 ${v} 超出 [${f.min}, ${f.max}]`);
  }
  for (const spec of PRINT_SPECS) {
    const f = fields.get(spec.key);
    const v = toEngine(spec, NEUTRAL_PRINT[spec.key]);
    if (typeof v !== 'number') continue;
    assert.ok(v >= f.min && v <= f.max, `${spec.key} 中性值 ${v} 超出 [${f.min}, ${f.max}]`);
  }
});

ok('App 的滑杆量程（spec.min .. spec.max）落在引擎区间内', () => {
  const check = (spec, layerName) => {
    const f = fields.get(spec.key);
    const lo = toEngine(spec, spec.min);
    const hi = toEngine(spec, spec.max);
    assert.ok(f.min <= lo + 1e-9, `${layerName}.${spec.key} 下端 ${lo} < 引擎 ${f.min}`);
    assert.ok(hi <= f.max + 1e-9, `${layerName}.${spec.key} 上端 ${hi} > 引擎 ${f.max}`);
  };
  for (const spec of SHOOT_SPECS) check(spec, 'shoot');
  for (const spec of PRINT_SPECS) check(spec, 'print');
});

ok('夹值后仍越界的键为 0（抽样：把每个键推到 ±1e9 再夹回来）', () => {
  const { withShoot } = shootMod;
  const { withPrint } = printMod;
  for (const spec of SHOOT_SPECS) {
    const f = fields.get(spec.key);
    const hi = withShoot(NEUTRAL_SHOOT, spec.key, 1e9)[spec.key];
    const lo = withShoot(NEUTRAL_SHOOT, spec.key, -1e9)[spec.key];
    assert.ok(hi <= f.max + 1e-9, `withShoot(${spec.key}, 1e9) = ${hi} > 引擎 ${f.max}`);
    assert.ok(lo >= f.min - 1e-9, `withShoot(${spec.key}, -1e9) = ${lo} < 引擎 ${f.min}`);
  }
  for (const spec of PRINT_SPECS) {
    const f = fields.get(spec.key);
    const hi = withPrint(NEUTRAL_PRINT, spec.key, 1e9)[spec.key];
    const lo = withPrint(NEUTRAL_PRINT, spec.key, -1e9)[spec.key];
    assert.ok(hi <= f.max + 1e-9, `withPrint(${spec.key}, 1e9) = ${hi} > 引擎 ${f.max}`);
    assert.ok(lo >= f.min - 1e-9, `withPrint(${spec.key}, -1e9) = ${lo} < 引擎 ${f.min}`);
  }
});

ok('NaN / Infinity 被夹成有限值（不会让整包被拒）', () => {
  const { withShoot } = shootMod;
  for (const spec of SHOOT_SPECS) {
    const v = withShoot(NEUTRAL_SHOOT, spec.key, Number.NaN)[spec.key];
    assert.ok(Number.isFinite(v), `${spec.key} 夹值后仍是 ${v}`);
    const inf = withShoot(NEUTRAL_SHOOT, spec.key, Number.POSITIVE_INFINITY)[spec.key];
    assert.ok(Number.isFinite(inf), `${spec.key} 夹值后仍是 ${inf}`);
  }
});

console.log(`  ${pass} passed`);
