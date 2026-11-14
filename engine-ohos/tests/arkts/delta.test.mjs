// 做什么：`shootParams.shootDelta` 与 `printParams.printDelta` 的键名/分层/量程对账。
// 为什么：这两个函数决定「滑杆动一下会往引擎发哪些 key」。发错一个键 → `validate_delta`
//         拒绝 → 整次重建白跑；把 SHOOT 键混进 PRINT delta → 引擎按 live 字段处理会静默丢弃。
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '../../..');
const load = (f) => import(pathToFileURL(join(HERE, '.build', f)).href);

const S = await load('shootParams.ts');
const P = await load('printParams.ts');

let pass = 0;
const fails = [];
function ok(name, fn) {
  try { fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { fails.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
}

// params.cpp 的 kFields[] → name -> {layer, min, max}
const CPP = readFileSync(join(ROOT, 'engine-ohos/upstream/engine/src/core/params.cpp'), 'utf8');
const FIELDS = new Map();
{
  const re = /\{"([a-z0-9_]+)",\s*"[a-z0-9_.]+",\s*[A-Z],\s*(SHOOT|PRINT),\s*(true|false),\s*(-?[0-9.]+),\s*(-?[0-9.]+)/g;
  let m;
  while ((m = re.exec(CPP)) !== null) FIELDS.set(m[1], { layer: m[2], min: Number(m[4]), max: Number(m[5]) });
}

const keysOf = (json) => Object.keys(JSON.parse(json));

console.log('\n1. 前期层（SHOOT，17 键）');
ok('shootJson 的键全部存在且都是 SHOOT 层', () => {
  const ks = keysOf(S.shootJson(S.NEUTRAL_SHOOT));
  assert.deepEqual(ks.filter((k) => !FIELDS.has(k)), [], '引擎里没有');
  // v0.54.0 审计 A3：extended_dynamic_range 是 PRINT 层布尔，按 shootParams 的既有约定随前期 delta 下发；
  // 全量同步也必须带上它，否则重建 / 批量 / 配方预览一律按「关」渲。它是唯一允许的 PRINT 乘客。
  assert.deepEqual(ks.filter((k) => FIELDS.get(k).layer !== 'SHOOT' && k !== 'extended_dynamic_range'), [], '不是 SHOOT 层');
  assert.ok(ks.includes('extended_dynamic_range'), 'shootJson 必须带 EDR');
  assert.ok(ks.includes('camera_filter'), 'shootJson 必须带 camera_filter（无滤镜发空串）');
  assert.equal(JSON.parse(S.shootJson(S.NEUTRAL_SHOOT)).camera_filter, '', '无滤镜 = 空串');
});
ok('shootDelta(中性,中性) === "{}"', () => assert.equal(S.shootDelta(S.NEUTRAL_SHOOT, S.NEUTRAL_SHOOT), '{}'));
ok('每个滑杆键单独改一次，delta 只含该键且合法 JSON', () => {
  for (const spec of S.SHOOT_SPECS) {
    // 用 max：中性值可能正好等于某个 spec 的 min（例如 halation_boost_ev 的中性就是 0），
    // 那样 delta 为空是**正确**的，不能当失败。
    // v0.34.0：halation_scatter_amount 的中性 1.0 正好是引擎上界（0…1），此时改用 min 探。
    const probe = Math.abs(spec.max - S.getShoot(S.NEUTRAL_SHOOT, spec.key)) < 1e-9 ? spec.min : spec.max;
    const next = S.withShoot(S.NEUTRAL_SHOOT, spec.key, probe);
    const d = S.shootDelta(next, S.NEUTRAL_SHOOT);
    const ks = keysOf(d);
    if (spec.key.startsWith('scene_latitude_')) {
      assert.deepEqual(ks.sort(), ['scene_latitude_active', 'scene_latitude_highlight_room',
        'scene_latitude_rolloff', 'scene_latitude_shadow_room']);
    } else {
      assert.deepEqual(ks, [spec.key], `${spec.key} → ${d}`);
    }
    assert.ok(ks.includes(spec.key), `${spec.key} 没出现在 ${d}`);
    assert.ok(FIELDS.has(spec.key), `${spec.key} 不在引擎里`);
    for (const k of ks) assert.ok(FIELDS.has(k), `${k} 不在引擎里`);
  }
});
ok('每个开关键单独改一次，delta 含该键（宽容度会一次带 4 键，见 shootDelta 注释）', () => {
  for (const g of S.SHOOT_GROUPS) {
    const next = S.withShoot(S.NEUTRAL_SHOOT, g.activeKey, !S.getShoot(S.NEUTRAL_SHOOT, g.activeKey));
    const d = S.shootDelta(next, S.NEUTRAL_SHOOT);
    const ks = keysOf(d);
    assert.ok(ks.includes(g.activeKey), `${g.activeKey} 没出现在 ${d}`);
    if (g.activeKey === 'scene_latitude_active') {
      // knee 是"已解算"的值，只发 active 会让引擎拿旧 knee 跑，所以四条一起发。
      assert.deepEqual(ks.sort(), ['scene_latitude_active', 'scene_latitude_highlight_room',
        'scene_latitude_rolloff', 'scene_latitude_shadow_room']);
    } else {
      assert.deepEqual(ks, [g.activeKey], `${g.activeKey} → ${d}`);
    }
  }
});
ok('滑杆量程不越过引擎上下界', () => {
  for (const spec of S.SHOOT_SPECS) {
    const e = FIELDS.get(spec.key);
    if (!e) continue;
    const lo = S.withShoot(S.NEUTRAL_SHOOT, spec.key, -1e9);
    const hi = S.withShoot(S.NEUTRAL_SHOOT, spec.key, 1e9);
    assert.ok(S.getShoot(lo, spec.key) >= e.min, `${spec.key} 下界 ${S.getShoot(lo, spec.key)} < ${e.min}`);
    assert.ok(S.getShoot(hi, spec.key) <= e.max, `${spec.key} 上界 ${S.getShoot(hi, spec.key)} > ${e.max}`);
  }
});
ok('normalizeShoot 补齐老配方（空对象 → 中性）', () => {
  assert.equal(S.sameShoot(S.normalizeShoot({}), S.NEUTRAL_SHOOT), true);
});

console.log('\n2. 印相层（PRINT，6 滑杆 + 4 局部对比 + 2 扫描开关）');
ok('printDelta 的键全部存在且都是 PRINT 层', () => {
  const next = P.withPrint(P.NEUTRAL_PRINT, 'print_exposure', 1.1, P.PRINT_SPECS[0].scale ?? 1);
  const d = P.printDelta(next, P.NEUTRAL_PRINT);
  assert.ok(keysOf(d).length > 0);
  for (const k of keysOf(d)) {
    assert.ok(FIELDS.has(k), `${k} 不在引擎里`);
    assert.equal(FIELDS.get(k).layer, 'PRINT', `${k} 不是 PRINT 层`);
  }
});
ok('printDelta(中性,中性) === "{}"', () => assert.equal(P.printDelta(P.NEUTRAL_PRINT, P.NEUTRAL_PRINT), '{}'));
ok('中性印相曝光 = 1.0（不是 0），UI 显示 0.00×', () => {
  assert.equal(P.NEUTRAL_PRINT.print_exposure, 1.0);
});

console.log(`\n${pass} passed, ${fails.length} failed`);
if (fails.length) { console.log('FAILED:', fails.join(' | ')); process.exit(1); }
console.log('ALL OK');

console.log('\n3. 越界与 NaN 被夹回（防止 validate_delta 整包拒绝）');
ok('print_exposure 越界夹到 [0.05, 20]', () => {
  assert.equal(P.withPrint(P.NEUTRAL_PRINT, 'print_exposure', 1e9).print_exposure, 20);
  assert.equal(P.withPrint(P.NEUTRAL_PRINT, 'print_exposure', -5).print_exposure, 0.05);
  assert.equal(P.withPrint(P.NEUTRAL_PRINT, 'print_exposure', Number.NaN).print_exposure, 0.05);
});
ok('m_filter_shift / y_filter_shift 夹到 [-1, 1]', () => {
  assert.equal(P.withPrint(P.NEUTRAL_PRINT, 'm_filter_shift', 3).m_filter_shift, 1);
  assert.equal(P.withPrint(P.NEUTRAL_PRINT, 'y_filter_shift', -3).y_filter_shift, -1);
});
ok('contrast_mask_* 夹到 [0, 3]', () => {
  assert.equal(P.withPrint(P.NEUTRAL_PRINT, 'contrast_mask_highlights', 9).contrast_mask_highlights, 3);
});
ok('shoot 越界值不会进入 delta（NaN 也不行）', () => {
  for (const spec of S.SHOOT_SPECS) {
    for (const bad of [1e9, -1e9, Number.NaN, Number.POSITIVE_INFINITY]) {
      const next = S.withShoot(S.NEUTRAL_SHOOT, spec.key, bad);
      const v = S.getShoot(next, spec.key);
      assert.ok(Number.isFinite(v), `${spec.key} + ${bad} → ${v}`);
      const e = FIELDS.get(spec.key);
      if (e) assert.ok(v >= e.min && v <= e.max, `${spec.key} + ${bad} → ${v} 越界 [${e.min},${e.max}]`);
    }
  }
});
console.log(`\n${pass} passed, ${fails.length} failed`);
if (fails.length) process.exit(1);
console.log('ALL OK (delta + clamp)');
