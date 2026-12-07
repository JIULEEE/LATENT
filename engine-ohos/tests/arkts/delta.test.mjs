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
const R = await load('renderLifecycle.ts');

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

console.log('\n1. 前期层（SHOOT）');
ok('shootJson 的键全部存在且都是 SHOOT 层', () => {
  const ks = keysOf(S.shootJson(S.NEUTRAL_SHOOT));
  assert.deepEqual(ks.filter((k) => !FIELDS.has(k)), [], '引擎里没有');
  // v0.54.0 审计 A3：extended_dynamic_range 是 PRINT 层布尔，按 shootParams 的既有约定随前期 delta 下发；
  // 全量同步也必须带上它，否则重建 / 批量 / 配方预览一律按「关」渲。它是唯一允许的 PRINT 乘客。
  assert.deepEqual(ks.filter((k) => FIELDS.get(k).layer !== 'SHOOT' && k !== 'extended_dynamic_range'), [], '不是 SHOOT 层');
  assert.ok(ks.includes('extended_dynamic_range'), 'shootJson 必须带 EDR');
  assert.ok(ks.includes('camera_filter'), 'shootJson 必须带 camera_filter（无滤镜发空串）');
  assert.equal(JSON.parse(S.shootJson(S.NEUTRAL_SHOOT)).camera_filter, '', '无滤镜 = 空串');
  assert.ok(ks.includes('camera_filter_density'), 'shootJson 必须带 camera_filter_density');
  assert.equal(JSON.parse(S.shootJson(S.NEUTRAL_SHOOT)).camera_filter_density, 1.0,
    '中性 = 满浓度 1.0');
});

// ---- P9：字符串字段模板拼接可注入引擎键；改成 JSON.stringify 后必须只落值 ----
const EVIL_FILTER = 'w8","film_bypass":true,"date_imprint_text":"x';
ok('P9 注入串经 normalizeShoot 白名单丢弃，shootJson 不多键', () => {
  const fixed = S.normalizeShoot({ ...S.NEUTRAL_SHOOT, camera_filter: EVIL_FILTER });
  assert.equal(fixed.camera_filter, '', '未知 id 必须回空串');
  const parsed = JSON.parse(S.shootJson(fixed));
  assert.equal(parsed.camera_filter, '');
  assert.equal('film_bypass' in parsed, false, `注入出了 film_bypass：${JSON.stringify(parsed)}`);
  assert.equal('date_imprint_text' in parsed, false, `注入出了 date_imprint_text：${JSON.stringify(parsed)}`);
});

ok('P9 直接构造 shootJson：JSON.stringify 转义，值原样、键不增', () => {
  const parsed = JSON.parse(S.shootJson({ ...S.NEUTRAL_SHOOT, camera_filter: EVIL_FILTER }));
  assert.equal(parsed.camera_filter, EVIL_FILTER, '恶意串应原样落在 camera_filter 值里');
  assert.equal('film_bypass' in parsed, false);
  assert.equal('date_imprint_text' in parsed, false);
  const legalKeys = Object.keys(JSON.parse(S.shootJson(S.NEUTRAL_SHOOT))).sort();
  assert.deepEqual(Object.keys(parsed).sort(), legalKeys, '键集合不能变');
});

ok('P9 shootDelta 同样转义；合法 w8 / center_weighted 输出逐字节不变', () => {
  const base = { ...S.NEUTRAL_SHOOT };
  const evil = { ...base, camera_filter: 'w8","film_bypass":true' };
  const evilDelta = JSON.parse(S.shootDelta(evil, base));
  assert.deepEqual(Object.keys(evilDelta), ['camera_filter']);
  assert.equal(evilDelta.camera_filter, 'w8","film_bypass":true');
  const w8 = { ...base, camera_filter: 'w8' };
  assert.ok(S.shootDelta(w8, base).includes('"camera_filter":"w8"'), S.shootDelta(w8, base));
  assert.ok(S.shootJson(w8).includes('"camera_filter":"w8"'));
  assert.ok(S.shootJson(w8).includes('"auto_exposure_method":"center_weighted"'));
  const half = S.withShoot(w8, 'camera_filter_density', 0.5);
  assert.equal(JSON.parse(S.shootDelta(half, w8)).camera_filter_density, 0.5,
    '合法 0.5 仍要进 delta');
});

ok('P9 latitudeCurveDelta 的 scene_latitude_norm 也转义', () => {
  const parsed = JSON.parse(S.latitudeCurveDelta({ scene_latitude_norm: 'x","film_bypass":true' }));
  assert.equal(parsed.scene_latitude_norm, 'x","film_bypass":true');
  assert.deepEqual(Object.keys(parsed), ['scene_latitude_norm']);
});
ok('shootDelta(中性,中性) === "{}"', () => assert.equal(S.shootDelta(S.NEUTRAL_SHOOT, S.NEUTRAL_SHOOT), '{}'));
ok('密度变化才进 delta（只改密度不带 camera_filter，0 也要发）', () => {
  const base = { ...S.NEUTRAL_SHOOT, camera_filter: 'w8' };
  assert.equal(S.shootDelta(base, base), '{}', '未改动不发');
  const half = S.withShoot(base, 'camera_filter_density', 0.5);
  const dHalf = JSON.parse(S.shootDelta(half, base));
  assert.equal(dHalf.camera_filter_density, 0.5, JSON.stringify(dHalf));
  assert.equal('camera_filter' in dHalf, false, '只调浓度不该重发滤镜名');
  const zero = S.withShoot(base, 'camera_filter_density', 0);
  assert.equal(JSON.parse(S.shootDelta(zero, base)).camera_filter_density, 0,
    '0 = 不装，必须显式下发');
});
ok('每个滑杆键单独改一次，delta 只含该键且合法 JSON', () => {
  for (const spec of S.SHOOT_SPECS) {
    // 用 max：中性值可能正好等于某个 spec 的 min（例如 halation_boost_ev 的中性就是 0），
    // 那样 delta 为空是**正确**的，不能当失败。
    // v0.34.0：halation_scatter_amount 的中性 1.0 正好是引擎上界（0…1），此时改用 min 探。
    // camera_filter_density 的 spec 是 UI 单位（0…100%，scale=100），withShoot 收引擎单位，
    // 所以探针要先按 spec.scale 换算回引擎值再提交。
    const neutralUi = S.getShoot(S.NEUTRAL_SHOOT, spec.key) * spec.scale;
    const probeUi = Math.abs(spec.max - neutralUi) < 1e-9 ? spec.min : spec.max;
    const probe = spec.scale !== 0 ? probeUi / spec.scale : probeUi;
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

console.log('\n4. v0.59.39 R2 注入收口 + R6 修正记录 + 源码接线');
ok('R2 filmStockDelta 注入串：JSON.parse 只有 film_stock 一个键', () => {
  const d = R.filmStockDelta('x","a":1', '');
  const parsed = JSON.parse(d);
  assert.deepEqual(Object.keys(parsed), ['film_stock']);
  assert.equal(parsed.film_stock, 'x","a":1');
  assert.equal('a' in parsed, false);
});
ok('R2 filmStockDelta 合法 id 输出逐字节不变', () => {
  assert.equal(R.filmStockDelta('kodak_gold_200', ''), '{"film_stock":"kodak_gold_200"}');
});
ok('R6 shootCorrections：滤镜/密度/字符串颗粒都被记录', () => {
  const raw = { ...S.NEUTRAL_SHOOT, camera_filter: 'w99', camera_filter_density: 2, grain_amount: '1.5' };
  const text = S.shootCorrections(raw);
  assert.ok(text.includes('filter:"w99"->""'), text);
  assert.ok(text.includes('density:2->1'), text);
  assert.ok(text.includes('grain_amount:"1.5"->1'), text);
  assert.equal(S.shootCorrections(S.NEUTRAL_SHOOT), '', '中性无修正必须返回空串');
});
ok('R6 printCorrections：光源与字符串曝光都被记录', () => {
  const raw = { ...P.NEUTRAL_PRINT, enlarger_illuminant: 'nope', print_exposure: '1.0' };
  const text = P.printCorrections(raw);
  assert.ok(text.includes('illuminant:"nope"->"TH-KG3"'), text);
  assert.ok(text.includes('print_exposure:"1.0"->1'), text);
  assert.equal(P.printCorrections(P.NEUTRAL_PRINT), '', '中性无修正必须返回空串');
});
ok('R2 源码接线：buildDelta / engineDelta / renderLifecycle 均 JSON.stringify', () => {
  const vm = readFileSync(join(ROOT, 'app/entry/src/main/ets/viewmodels/EditorVM.ets'), 'utf8');
  assert.ok(vm.includes('JSON.stringify(paperId)'), 'EditorVM.buildDelta 未转义 print_stock');
  const ed = readFileSync(join(ROOT, 'app/entry/src/main/ets/model/engineDelta.ets'), 'utf8');
  assert.ok(ed.includes('JSON.stringify(input.forcePrintStock)'), 'engineDelta 未转义 forcePrintStock');
  const rl = readFileSync(join(ROOT, 'app/entry/src/main/ets/model/renderLifecycle.ets'), 'utf8');
  assert.ok(rl.includes('JSON.stringify(engineFilmId)'), 'renderLifecycle 未转义 film_stock');
});
ok('R2 preset.ets 的本地 normalizePrint 委托给 printParams（不再重复实现）', () => {
  const src = readFileSync(join(ROOT, 'app/entry/src/main/ets/model/preset.ets'), 'utf8');
  assert.ok(src.includes("normalizePrint as normalizePrintBlock"), 'preset 未别名导入 printParams 收口');
  assert.ok(src.includes('return normalizePrintBlock(raw ?? undefined)'), 'preset 未委托');
  // 旧的重复实现标志：`print_exposure: raw.print_exposure ?? b.print_exposure` 不能再出现
  assert.ok(!src.includes('raw.print_exposure ?? b.print_exposure'), 'preset 仍保留重复实现');
});
ok('R2b applyRecipe：未知相纸回落 compat.paperId，合法不兼容仍只提示', () => {
  const vm = readFileSync(join(ROOT, 'app/entry/src/main/ets/viewmodels/EditorVM.ets'), 'utf8');
  assert.ok(vm.includes('const paperKnown = findPaper(recipe.paperId) !== null'),
    'applyRecipe 未判相纸存在性');
  assert.ok(vm.includes('this.selectedPaperId = paperKnown ? recipe.paperId : compat.paperId'),
    'applyRecipe 未知相纸未回落 compat.paperId');
  // 合法但不兼容仍只提示：compat.changed 分支不得写 selectedPaperId
  const block = vm.slice(vm.indexOf('const compat = ensureCompatiblePaper'), vm.indexOf('} else {', vm.indexOf('const compat = ensureCompatiblePaper')));
  assert.ok(!block.includes('this.selectedPaperId = compat.paperId'), '不兼容时不应静默换纸');
});
console.log(`\n${pass} passed, ${fails.length} failed`);
if (fails.length) process.exit(1);
console.log('ALL OK (delta + clamp + R2/R6)');
