// 做什么：钉住「滑杆读回来的值」这一环——`getPrintUi` 必须是 UI 单位。
// 为什么：v0.9.8 之前 `EditorVM.printValue` 把引擎值（M/Y 是 −1…1、局部对比直接返回
//         preflash）当成 UI 值交给滑杆，量程是 −40…40 / 0…3，于是拇指钉死、加减号看不出变化。
//         真机上表现为「印相里的滑杆全都没反应」，而单测抓不到——现在抓得到。
import assert from 'node:assert/strict';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const load = (f) => import(pathToFileURL(join(HERE, '.build', f)).href);
const P = await load('printParams.ts');

let pass = 0;
const fails = [];
function ok(name, fn) {
  try { fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { fails.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
}

const EPS = 1e-9;
const KEYS = P.PRINT_SPECS.map((s) => s.key);

ok('PRINT_SPECS 覆盖 13 个键（4 支 + 局部对比 4 支 + 眩光/扫描虚化 + v0.48.0 三色中性）', () => {
  assert.equal(KEYS.length, 13);
  for (const k of ['print_exposure', 'm_filter_shift', 'y_filter_shift', 'preflash_exposure',
    'contrast_mask_highlights', 'contrast_mask_shadows', 'contrast_mask_core',
    'contrast_mask_scale', 'glare_amount', 'scanner_lens_blur']) {
    assert.ok(KEYS.includes(k), `缺 ${k}`);
  }
});

for (const spec of P.PRINT_SPECS) {
  ok(`${spec.key}：中性值读回来等于 neutralUiOf`, () => {
    const ui = P.getPrintUi(P.NEUTRAL_PRINT, spec.key);
    assert.ok(Math.abs(ui - P.neutralUiOf(spec)) < EPS, `got ${ui}`);
  });

  ok(`${spec.key}：写 UI 值 → 引擎 → 读回同一 UI 值`, () => {
    let n = 0;
    for (let ui = spec.min; ui <= spec.max + EPS; ui += spec.step) {
      const snapped = P.snapUi(spec, ui);
      const p = P.withPrint(P.NEUTRAL_PRINT, spec.key, P.engineOf(spec, snapped));
      const back = P.getPrintUi(p, spec.key);
      assert.ok(Math.abs(back - snapped) <= spec.step / 2 + 1e-6,
        `ui=${snapped} → back=${back}（差 > 半步）`);
      n++;
    }
    assert.ok(n > 2, '量程太窄，检查 spec');
  });
}

ok('M/Y：+12 CC 读回 12（不是 0.3）', () => {
  const spec = P.specOf('m_filter_shift');
  const p = P.withPrint(P.NEUTRAL_PRINT, 'm_filter_shift', P.engineOf(spec, 12));
  assert.equal(P.getPrintUi(p, 'm_filter_shift'), 12);
});

ok('局部对比三条：各自读回自己的值（不再全部返回 preflash）', () => {
  let p = P.NEUTRAL_PRINT;
  p = P.withPrint(p, 'contrast_mask_highlights', 2.0);
  p = P.withPrint(p, 'contrast_mask_shadows', 1.5);
  p = P.withPrint(p, 'contrast_mask_core', 0.8);
  assert.equal(P.getPrintUi(p, 'contrast_mask_highlights'), 2.0);
  assert.equal(P.getPrintUi(p, 'contrast_mask_shadows'), 1.5);
  assert.equal(P.getPrintUi(p, 'contrast_mask_core'), 0.8);
});

ok('± 一步（加减号）必须能看出变化', () => {
  for (const spec of P.PRINT_SPECS) {
    const base = P.neutralUiOf(spec);
    const next = P.snapUi(spec, base + spec.step);
    if (next === base) continue;                                   // 已到上限
    const p = P.withPrint(P.NEUTRAL_PRINT, spec.key, P.engineOf(spec, next));
    const back = P.getPrintUi(p, spec.key);
    assert.ok(Math.abs(back - base) > 0, `${spec.key} 加一步读回没变（${base} → ${back}）`);
  }
});

ok('getPrintUi 不透传 NaN', () => {
  const p = P.withPrint(P.NEUTRAL_PRINT, 'print_exposure', Number.NaN);
  assert.ok(Number.isFinite(P.getPrintUi(p, 'print_exposure')));
});

console.log(`\nprintui: ${pass} passed, ${fails.length} failed`);
if (fails.length) { console.log(fails.map((f) => `  - ${f}`).join('\n')); process.exit(1); }
