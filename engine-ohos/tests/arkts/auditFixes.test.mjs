// 做什么：v0.54.0 审计 8 条参数/交互缺陷的回归门禁（A2–A7、B1、B12）。
// 为什么：这几条的共同根因是「全量同步省略了关闭态/默认值的键，而复用会话靠『没发 = 不变』」，
//         编译不报、单看函数也像对的。这里既测纯函数，也读源码盯真实接线（项目约定 §4：
//         主机脚本绕过 App 的 delta 拼装，是 A2 当初漏掉的原因）。
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '../../..');
const ETS = join(ROOT, 'app/entry/src/main/ets');
const load = (f) => import(pathToFileURL(join(HERE, '.build', f)).href);
const S = await load('shootParams.ts');
const P = await load('printParams.ts');
const L = await load('localAdjust.ts');
const VM = readFileSync(join(ETS, 'viewmodels/EditorVM.ets'), 'utf8');
const ED = readFileSync(join(ETS, 'pages/S2Editor.ets'), 'utf8');
const CS = readFileSync(join(ETS, 'components/CanvasStage.ets'), 'utf8');
const SL = readFileSync(join(ETS, 'components/PrintSlider.ets'), 'utf8');
const NAPI = ['napi_state.cpp', 'napi_session.cpp']
  .map((f) => readFileSync(join(ROOT, 'app/entry/src/main/cpp', f), 'utf8')).join('\n');
const BATCH = readFileSync(join(ETS, 'services/batchExport.ets'), 'utf8');
const PREV = readFileSync(join(ETS, 'services/presetPreviewService.ets'), 'utf8');
const STORE = readFileSync(join(ETS, 'services/projectStore.ets'), 'utf8');
const PRINTING = readFileSync(join(ROOT, 'engine-ohos/upstream/engine/src/core/printing.cpp'), 'utf8');
const PARAMS_CPP = readFileSync(join(ROOT, 'engine-ohos/upstream/engine/src/core/params.cpp'), 'utf8');

let pass = 0;
const fails = [];
function ok(name, fn) {
  try { fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { fails.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
}
const between = (src, a, b) => {
  const i = src.indexOf(a);
  assert.ok(i >= 0, `找不到 ${a}`);
  const j = src.indexOf(b, i + a.length);
  assert.ok(j > i, `找不到 ${b}`);
  return src.slice(i, j);
};

console.log('\nA3 / A4 shootJson 全量同步');
ok('A3 EDR 开着时全量 JSON 带 extended_dynamic_range:true', () => {
  const on = { ...S.NEUTRAL_SHOOT, extended_dynamic_range: true };
  assert.equal(JSON.parse(S.shootJson(on)).extended_dynamic_range, true);
  assert.equal(JSON.parse(S.shootJson(S.NEUTRAL_SHOOT)).extended_dynamic_range, false);
});
ok('A4 无滤镜也发 camera_filter:""（复用会话撤销滤镜才生效）', () => {
  assert.equal(JSON.parse(S.shootJson(S.NEUTRAL_SHOOT)).camera_filter, '');
  const w8 = { ...S.NEUTRAL_SHOOT, camera_filter: 'w8' };
  assert.equal(JSON.parse(S.shootJson(w8)).camera_filter, 'w8');
});
ok('A4b shootJson 总是带 camera_filter_density（复用会话不残留上一档浓度）', () => {
  assert.equal(JSON.parse(S.shootJson(S.NEUTRAL_SHOOT)).camera_filter_density, 1.0);
  const dim = { ...S.NEUTRAL_SHOOT, camera_filter: 'w8', camera_filter_density: 0.25 };
  assert.equal(JSON.parse(S.shootJson(dim)).camera_filter_density, 0.25);
  const off = { ...S.NEUTRAL_SHOOT, camera_filter: 'w8', camera_filter_density: 0 };
  assert.equal(JSON.parse(S.shootJson(off)).camera_filter_density, 0);
});
// v0.59.37 审核 P1/P6：密度是非有限值时的回落是中性 100%，不是量程下限 0%。
ok('A4c 密度非有限值回中性 1.0；有限越界仍夹到 [0,1]', () => {
  assert.equal(S.withShoot(S.NEUTRAL_SHOOT, 'camera_filter_density', Number.NaN)
    .camera_filter_density, 1.0, 'NaN 不能静默关掉滤镜');
  assert.equal(S.withShoot(S.NEUTRAL_SHOOT, 'camera_filter_density', Number.POSITIVE_INFINITY)
    .camera_filter_density, 1.0);
  assert.equal(S.withShoot(S.NEUTRAL_SHOOT, 'camera_filter_density', 2).camera_filter_density, 1.0);
  assert.equal(S.withShoot(S.NEUTRAL_SHOOT, 'camera_filter_density', -1).camera_filter_density, 0);
});
ok('A4 引擎确实接受空串滤镜（否则整份 delta 被拒）', () => {
  assert.ok(/bool is_known_camera_filter\(const std::string& name\) \{\s*if \(name\.empty\(\)\) return true;/.test(PARAMS_CPP));
});

console.log('\nA5 localJson 关闭态');
ok('A5 关闭时全量 JSON 显式 local_adjust_active:false', () => {
  assert.deepEqual(JSON.parse(L.localJson(L.NEUTRAL_LOCAL_ADJUST)), { local_adjust_active: false });
});
ok('A5 增量 localDelta 不变：从未开启 → 关闭仍为 {}（滑杆零开销）', () => {
  assert.equal(L.localDelta(L.NEUTRAL_LOCAL_ADJUST, L.NEUTRAL_LOCAL_ADJUST), '{}');
});

console.log('\nA2 / A8 印相基线');
ok('A2 engineBaselinePrint 除中性滤镜外等于 NEUTRAL_PRINT', () => {
  const b = P.engineBaselinePrint(1, 2, 3);
  for (const k of Object.keys(P.NEUTRAL_PRINT)) {
    if (k.endsWith('_filter_neutral')) continue;
    assert.equal(b[k], P.NEUTRAL_PRINT[k], k);
  }
  assert.deepEqual([b.c_filter_neutral, b.m_filter_neutral, b.y_filter_neutral], [1, 2, 3]);
});
ok('A2 用户曝光 +0.5 档、之后没动：对引擎基线做 delta 必然带 print_exposure', () => {
  const user = { ...P.NEUTRAL_PRINT, print_exposure: 1.41 };
  const d = JSON.parse(P.printDelta(user, P.engineBaselinePrint(0, 49.88, 49.49)));
  assert.equal(d.print_exposure, 1.41);
});
ok('A2 openNegative 开会话后重置印相基线（真机与 mock 两条）', () => {
  const open = between(VM, 'private async openNegative(job: number)', 'private geometryJsonForSession()');
  assert.equal((open.match(/this\.resetPrintBaseline\(/g) || []).length, 2);
  assert.ok(open.includes('this.resetPrintBaseline(report.neutral);'));
});
ok('A8 未手调时界面中性值跟随会话真值', () => {
  const body = between(VM, 'private resetPrintBaseline(', 'private async reconcileNeutral(');
  assert.ok(body.includes('if (!this.neutralManual && neutral !== undefined)'));
  assert.ok(body.includes('this.mNeutral = m;'));
});
ok('A8 napi openSession / openSessionLinear / setParams 都回传 neutral', () => {
  assert.ok(NAPI.includes('std::string neutral_fragment(spk_session* session)'));
  assert.equal((NAPI.match(/const std::string neutral = neutral_fragment\(/g) || []).length, 3);
  assert.ok(NAPI.includes('spk_get_params(session, &params_json)'));
});

console.log('\nA6 换相纸保留手调中性滤镜');
ok('A6 neutralResyncDelta：没手调 → 不发', () => {
  assert.equal(P.neutralResyncDelta(false, 10, 20, 30, 0, 49.9, 49.5), '');
});
ok('A6 neutralResyncDelta：手调过且被表值覆盖 → 只补发不同的键', () => {
  const d = JSON.parse(P.neutralResyncDelta(true, 0, 60, 49.5, 0, 49.9, 49.5));
  assert.deepEqual(Object.keys(d), ['m_filter_neutral']);
  assert.equal(d.m_filter_neutral, 60);
});
ok('A6 手调中性滤镜会置 neutralManual，并随配方落盘 / 读回', () => {
  const draft = between(VM, '  setPrintDraft(key: PrintKey, uiValue: number): void {', '  setPrintSwitch(');
  assert.ok(draft.includes("key === 'm_filter_neutral'") && draft.includes('this.neutralManual = true;'));
  assert.ok(between(VM, '  currentRecipe(): Recipe {', '  async closeSession()').includes('neutralManual: this.neutralManual,'));
  assert.ok(VM.includes('this.neutralManual = recipe.neutralManual === true;'));
  assert.ok(STORE.includes('neutralManual: recipe.neutralManual === true,'));
});
ok('A6 syncParams 与 pushPrintCommit 换纸后都调 reconcileNeutral', () => {
  const sync = between(VM, 'private async syncParams(job: number)', 'private geometryJsonForSession()');
  assert.ok(sync.includes('await this.reconcileNeutral(job, reply.neutral);'));
  const push = between(VM, 'const delta = this.buildDelta(next, paperId, direct);', 'private buildDelta(');
  assert.ok(push.includes('await this.reconcileNeutral(job, reply.neutral);'));
});

console.log('\nA7 M/Y 滤镜量程');
ok('A7 FILTER_SHIFT_SCALE 与 M/Y spec.scale 相同（40）', () => {
  assert.equal(P.FILTER_SHIFT_SCALE, 40);
  assert.equal(P.specOf('m_filter_shift').scale, P.FILTER_SHIFT_SCALE);
  assert.equal(P.specOf('y_filter_shift').scale, P.FILTER_SHIFT_SCALE);
});
ok('A7 引擎按 neutral + shift × filter_shift_scale 计算（前提没变）', () => {
  assert.ok(PRINTING.includes('params.enlarger.m_filter_shift * params.enlarger.filter_shift_scale'));
});
ok('A7 编辑器 / 批量 / 配方预览开会话都带 filter_shift_scale', () => {
  for (const [name, src] of [['EditorVM', VM], ['batchExport', BATCH], ['presetPreview', PREV]]) {
    assert.ok(src.includes('filter_shift_scale: FILTER_SHIFT_SCALE'), `${name} 缺 filter_shift_scale`);
  }
});

console.log('\nB1 分屏长按 / 全屏');
ok('B1 分屏命中层自己挂长按看原图（Block 会挡住父 Stack 的手势）', () => {
  const layer = between(CS, '.hitTestBehavior(HitTestMode.Block)', 'PanGesture({ direction: PanDirection.Horizontal');
  assert.ok(layer.includes('LongPressGesture({ repeat: false, duration: COMPARE_HOLD_MS })'));
  assert.ok(layer.includes('this.onCompareStart();') && layer.includes('this.onCompareEnd();'));
});
ok('B1 分屏命中层离中线 >40vp 的单击进全屏', () => {
  const layer = between(CS, '.hitTestBehavior(HitTestMode.Block)', 'PanGesture({ direction: PanDirection.Horizontal');
  assert.ok(layer.includes('this.onFullscreen();'));
});

console.log('\nB12 滑杆刻度随 spec 重建');
ok('B12 PrintSlider 用 @Monitor(spec, neutralUi) 重建刻度', () => {
  assert.ok(SL.includes("@Monitor('spec', 'neutralUi')"));
  const mon = between(SL, "@Monitor('spec', 'neutralUi')", 'private rebuildTicks(): void {');
  assert.ok(mon.includes('this.rebuildTicks();') && mon.includes('this.lastHapticBucket = -1;'));
});
ok('B12 刻度 ForEach 的 key 含 major/zero 标记（否则复用旧节点）', () => {
  assert.ok(SL.includes("(tick: TickMark) => `${tick.index}-${tick.major ? 1 : 0}${tick.zero ? 1 : 0}`"));
});

const total = pass + fails.length;
console.log(`\nPASS ${pass}/${total}`);
if (fails.length > 0) { console.log(`FAILED: ${fails.join(', ')}`); process.exit(1); }
console.log('ALL OK (audit fixes A2–A7 / B1 / B12)');
