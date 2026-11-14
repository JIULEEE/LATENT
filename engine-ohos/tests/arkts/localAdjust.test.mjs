// 做什么：局部调整（LOCAL 层）的纯契约测试 —— 8 个引擎键、零开销 delta、
//         形状切换的角度可编辑性、撤销快照回退、老配方缺字段默认值。
// 为什么：键名/开关错一个，引擎 validate_delta 不会提示，UI 只表现为"拖了没反应"；
//         关闭时若仍发 LOCAL 键，就走不到零开销路径。
// 跑法：node engine-ohos/tests/arkts/localAdjust.test.mjs
import assert from 'node:assert/strict';
import { copyFileSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '../../..');
const SRC = join(ROOT, 'app/entry/src/main/ets/model');
const BUILD = join(HERE, '.build');
mkdirSync(BUILD, { recursive: true });
copyFileSync(join(SRC, 'paramSpec.ets'), join(BUILD, 'paramSpec.ts'));
copyFileSync(join(SRC, 'localAdjust.ets'), join(BUILD, 'localAdjust.ts'));
let text = readFileSync(join(BUILD, 'localAdjust.ts'), 'utf8');
text = text.replace("from './paramSpec'", "from './paramSpec.ts'")
  .replace('import { SliderSpec }', 'import type { SliderSpec }');
writeFileSync(join(BUILD, 'localAdjust.ts'), text);

const L = await import(pathToFileURL(join(BUILD, 'localAdjust.ts')).href);

let passed = 0;
const fails = [];
function ok(name, fn) {
  try {
    fn();
    passed++;
    console.log('  ok   ' + name);
  } catch (error) {
    fails.push(`${name}: ${error.message}`);
    console.log('  FAIL ' + name + ' — ' + error.message);
  }
}
function eq(a, b, label) {
  assert.deepStrictEqual(a, b, label);
}

const LOCAL_KEYS = [
  'local_adjust_active', 'local_mask_shape', 'local_mask_center_x',
  'local_mask_center_y', 'local_mask_angle', 'local_mask_length',
  'local_mask_feather', 'local_adjust_ev', 'local_adjust_temp', 'local_adjust_sat'
];

// v0.54.0 审计 A5：原断言「中性 → '{}'」正是 bug 本身——复用会话撤销「打开局部」后，
// 全量同步发 '{}' 让引擎停在 active=true。改为：关闭态只发一个 active:false，其余七键不发。
ok('中性：完整 JSON 只有 local_adjust_active:false（复用会话必须能关掉）', () => {
  eq(L.localJson(L.NEUTRAL_LOCAL_ADJUST), '{"local_adjust_active":false}');
  for (const key of LOCAL_KEYS.filter((k) => k !== 'local_adjust_active')) {
    assert.equal(L.localJson(L.NEUTRAL_LOCAL_ADJUST).includes(key), false);
  }
});

ok('从未开启 → 关闭：delta 为空（零开销）', () => {
  eq(L.localDelta(L.NEUTRAL_LOCAL_ADJUST, L.NEUTRAL_LOCAL_ADJUST), '{}');
});

ok('开启：10 个键一次写全，键名与引擎逐字一致', () => {
  const on = L.withLocalAdjust(L.NEUTRAL_LOCAL_ADJUST, 'active', true);
  const obj = JSON.parse(L.localJson(on));
  eq(Object.keys(obj).sort(), LOCAL_KEYS.slice().sort());
  eq(obj.local_adjust_active, true);
  eq(obj.local_mask_shape, 0);
  eq(obj.local_mask_center_x, 0.5);
  eq(obj.local_adjust_ev, 0);
});

ok('开启 → 关闭：只发 local_adjust_active=false，其余 7 键不发', () => {
  const on = L.withLocalAdjust(L.NEUTRAL_LOCAL_ADJUST, 'active', true);
  const obj = JSON.parse(L.localDelta(L.NEUTRAL_LOCAL_ADJUST, on));
  eq(Object.keys(obj), ['local_adjust_active']);
  eq(obj.local_adjust_active, false);
});

ok('开着改一个参数：delta 只包含该键', () => {
  const on = L.withLocalAdjust(L.NEUTRAL_LOCAL_ADJUST, 'active', true);
  const next = L.withLocalAdjust(on, 'ev', 1.25);
  const obj = JSON.parse(L.localDelta(next, on));
  eq(Object.keys(obj), ['local_adjust_ev']);
  eq(obj.local_adjust_ev, 1.25);
});

ok('形状切换：线性可调角度，径向角度置灰', () => {
  eq(L.localAngleEnabled(L.LOCAL_SHAPE_LINEAR), true);
  eq(L.localAngleEnabled(L.LOCAL_SHAPE_RADIAL), false);
  const linear = L.withLocalAdjust(L.NEUTRAL_LOCAL_ADJUST, 'shape', L.LOCAL_SHAPE_LINEAR);
  const radial = L.withLocalAdjust(linear, 'shape', L.LOCAL_SHAPE_RADIAL);
  eq(linear.shape, L.LOCAL_SHAPE_LINEAR);
  eq(radial.shape, L.LOCAL_SHAPE_RADIAL);
  eq(L.LOCAL_SHAPE_RADIAL, 2);
  assert.equal(L.localAngleEnabled(radial.shape), false);
  const activeRadial = L.withLocalAdjust(radial, 'active', true);
  const obj = JSON.parse(L.localJson(activeRadial));
  eq(obj.local_mask_shape, 2, '圆形必须下发引擎新契约 shape=2');
});

ok('旧配方 shape=1（旧径向）迁到 2，不静默变线性', () => {
  const migrated = L.normalizeLocalAdjust({
    active: true, shape: 1, centerX: 0.5, centerY: 0.5, angle: 0,
    length: 0.5, feather: 0.3, ev: 0
  });
  eq(migrated.shape, L.LOCAL_SHAPE_RADIAL);
});

ok('读数：EV 带符号两位小数，长度/羽化/中心显示百分比', () => {
  eq(L.localValueText('ev', 1), '+1.00 EV');
  eq(L.localValueText('ev', -0.5), '-0.50 EV');
  eq(L.localValueText('length', 0.5), '50%');
  eq(L.localValueText('feather', 0.3), '30%');
  eq(L.localValueText('centerX', 0.5), '50%');
  eq(L.localValueText('angle', -12), '-12°');
});

ok('老配方/老快照缺 localAdjust：补中性，不抛错', () => {
  const oldRecipe = JSON.parse('{"filmId":"x","paperId":"y"}');
  const restored = L.normalizeLocalAdjust(oldRecipe.localAdjust);
  eq(restored, L.NEUTRAL_LOCAL_ADJUST);
  eq(restored.active, false);
  eq(restored.shape, L.LOCAL_SHAPE_LINEAR);
  eq(restored.centerX, 0.5);
  eq(restored.length, 0.5);
  eq(restored.feather, 0.3);
  eq(restored.ev, 0);
});

ok('脏数据夹取到规格范围', () => {
  const dirty = L.normalizeLocalAdjust({
    active: true, shape: 9, centerX: -2, centerY: 3, angle: 999,
    length: 0, feather: 2, ev: -9
  });
  eq(dirty.shape, L.LOCAL_SHAPE_LINEAR);
  eq(dirty.centerX, 0);
  eq(dirty.centerY, 1);
  eq(dirty.angle, 180);
  eq(dirty.length, 0.02);
  eq(dirty.feather, 1);
  // v0.54.0 审计 F5：夹取范围与 UI 滑杆一致（-3…3 EV），原来是引擎的 -8…8。
  eq(dirty.ev, -3);
});

ok('撤销回退：快照深拷贝后能恢复开启状态与六个参数', () => {
  const on = L.normalizeLocalAdjust({
    active: true, shape: L.LOCAL_SHAPE_RADIAL, centerX: 0.25, centerY: 0.75,
    angle: 15, length: 0.4, feather: 0.6, ev: -0.8
  });
  const snapshot = JSON.parse(JSON.stringify({ localAdjust: on }));
  const restored = L.normalizeLocalAdjust(snapshot.localAdjust);
  assert.equal(L.sameLocalAdjust(restored, on), true);
  eq(restored.shape, L.LOCAL_SHAPE_RADIAL);
  eq(restored.centerX, 0.25);
  eq(restored.centerY, 0.75);
  eq(restored.length, 0.4);
  eq(restored.feather, 0.6);
  eq(restored.ev, -0.8);
});

ok('sameLocalAdjust：中性自等，改动任一键不等', () => {
  const a = L.NEUTRAL_LOCAL_ADJUST;
  eq(L.sameLocalAdjust(a, a), true);
  eq(L.sameLocalAdjust(a, L.withLocalAdjust(a, 'feather', 0.31)), false);
});

console.log(`\nlocalAdjust: ${passed} passed, ${fails.length} failed`);
if (fails.length > 0) {
  console.error(fails.join('\n'));
  process.exit(1);
}
