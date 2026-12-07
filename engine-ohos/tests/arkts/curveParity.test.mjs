// v0.55.0 / N2：曲线两端对拍——ArkTS `evalCurve()`（CurveEditor 画线用的那个）与
// native `curve_at_xy()`（建 LUT 用的那个）必须是同一条线。
//
// 做法：这里用 ArkTS 的 `evalCurve()` 算出一张期望值表，与已提交的
// `engine-ohos/tests/grade_kernel/curve_parity_cases.h` 逐字比对；宿主 C++ 测试
// （tests/grade_kernel/main.cpp）再拿同一张表去对 `curve_at_xy()`。任一端改了公式，
// 两个测试里至少有一个会红。
// 重新生成表：node engine-ohos/tests/arkts/curveParity.test.mjs --write
import assert from 'node:assert/strict';
import { copyFileSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '../../..');
const BUILD = join(HERE, '.build');
mkdirSync(BUILD, { recursive: true });
copyFileSync(join(ROOT, 'app/entry/src/main/ets/model/gradeParams.ets'), join(BUILD, 'gradeParams.ts'));
const G = await import(pathToFileURL(join(BUILD, 'gradeParams.ts')).href);
const HEADER = join(ROOT, 'engine-ohos/tests/grade_kernel/curve_parity_cases.h');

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

/** 横向拖过的曲线（x 不在 0.25 网格上）。第一条就是报告里实测偏差 0.17 的那一例。 */
const MOVED = [
  { name: 'mid_to_0.4_0.7', pts: [0, 0, 0.25, 0.25, 0.4, 0.7, 0.75, 0.75, 1, 1] },
  { name: 'p1_to_0.2_0.4', pts: [0, 0, 0.2, 0.4, 0.5, 0.5, 0.9, 0.9, 1, 1] },
  { name: 'steep_s_moved', pts: [0, 0, 0.35, 0.05, 0.45, 0.5, 0.55, 0.95, 1, 1] },
  { name: 'lifted_ends_all_moved', pts: [0, 0.08, 0.12, 0.2, 0.62, 0.55, 0.88, 0.9, 1, 0.94] },
  { name: 'crowded_min_gap', pts: [0, 0, 0.05, 0.3, 0.1, 0.6, 0.15, 0.9, 1, 1] },
  { name: 'plateau_moved', pts: [0, 0, 0.3, 0.4, 0.6, 0.4, 0.8, 0.85, 1, 1] }
];
/** 只纵向拖过的旧曲线（x 仍在网格上，含老配方的 5 个纯 y）：改前改后必须一致。 */
const LEGACY = [
  { name: 'legacy_s', pts: [0, 0.14, 0.5, 0.86, 1] },
  { name: 'legacy_fade', pts: [0.06, 0.28, 0.5, 0.74, 0.93] },
  { name: 'grid_xy_contrast', pts: [0, 0, 0.25, 0.18, 0.5, 0.5, 0.75, 0.82, 1, 1] }
];

/** 每条曲线的探针：65 个等距点 + 每个控制点的 x 及其两侧 ±1e-4（分段边界最容易出岔子）。 */
function probes(pts) {
  const c = G.clampCurve(pts);
  const v = [];
  for (let i = 0; i <= 64; i++) v.push(i / 64);
  for (let i = 0; i < 5; i++) {
    const x = c[i * 2];
    v.push(x);
    v.push(Math.max(0, x - 1e-4));
    v.push(Math.min(1, x + 1e-4));
  }
  return v;
}

/** v0.39–v0.54 的旧桥：在 5 个等距 x 上重采样，native 再在它们之间连直线。 */
function oldPipeline(pts, v) {
  const ys = [];
  for (let i = 0; i < 5; i++) ys.push(G.evalCurve(pts, G.CURVE_X[i]));
  const fixed = G.clampCurve(ys);
  const y = [fixed[1], fixed[3], fixed[5], fixed[7], fixed[9]];
  if (v <= 0) return y[0];
  if (v >= 1) return y[4];
  const t = v * 4;
  const k = Math.min(3, Math.floor(t));
  return y[k] + (y[k + 1] - y[k]) * (t - k);
}

function maxOldError(pts) {
  let worst = 0;
  for (let i = 0; i <= 4096; i++) {
    const v = i / 4096;
    worst = Math.max(worst, Math.abs(oldPipeline(pts, v) - G.evalCurve(pts, v)));
  }
  return worst;
}

const num = (x) => {
  const s = x.toPrecision(17);
  return s.includes('.') || s.includes('e') ? s : `${s}.0`;
};

function buildHeader() {
  const all = MOVED.concat(LEGACY);
  const lines = [];
  lines.push('// 由 engine-ohos/tests/arkts/curveParity.test.mjs --write 生成，勿手改。');
  lines.push('// 期望值来自 ArkTS `model/gradeParams.ets#evalCurve()`（CurveEditor 画线用的同一个函数）。');
  lines.push('#pragma once');
  lines.push('namespace curve_parity {');
  lines.push('constexpr int kProbes = 80;');
  lines.push('struct Case {');
  lines.push('    const char* name;');
  lines.push('    bool on_grid;');
  lines.push('    double xs[5];');
  lines.push('    double ys[5];');
  lines.push('    double v[kProbes];');
  lines.push('    double want[kProbes];');
  lines.push('};');
  lines.push(`constexpr int kCases = ${all.length};`);
  lines.push('inline const Case kTable[kCases] = {');
  for (const c of all) {
    const p = G.clampCurve(c.pts);
    const xs = [0, 1, 2, 3, 4].map((i) => p[i * 2]);
    const ys = [0, 1, 2, 3, 4].map((i) => p[i * 2 + 1]);
    const v = probes(c.pts);
    assert.equal(v.length, 80);
    const want = v.map((x) => G.evalCurve(c.pts, x));
    const grid = xs.every((x, i) => x === i * 0.25);
    lines.push(`    {"${c.name}", ${grid ? 'true' : 'false'},`);
    lines.push(`     {${xs.map(num).join(', ')}},`);
    lines.push(`     {${ys.map(num).join(', ')}},`);
    lines.push(`     {${v.map(num).join(', ')}},`);
    lines.push(`     {${want.map(num).join(', ')}}},`);
  }
  lines.push('};');
  lines.push('}  // namespace curve_parity');
  return lines.join('\n') + '\n';
}

if (process.argv.includes('--write')) {
  writeFileSync(HEADER, buildHeader());
  console.log(`wrote ${HEADER}`);
}

console.log('\n1. 下发格式');
ok('curveToArray() = 40 个数：4 通道 × 5 控制点的 (x, y)，原样不重采样', () => {
  const c = { rgb: MOVED[0].pts, r: MOVED[1].pts, g: LEGACY[0].pts, b: [] };
  const a = G.curveToArray(c);
  assert.equal(a.length, 40);
  assert.equal(G.CURVE_ARRAY_LENGTH, 40);
  assert.deepEqual(a.slice(0, 10), G.clampCurve(MOVED[0].pts));
  assert.deepEqual(a.slice(10, 20), G.clampCurve(MOVED[1].pts));
  assert.deepEqual(a.slice(20, 30), [0, 0, 0.25, 0.14, 0.5, 0.5, 0.75, 0.86, 1, 1], '老格式 5 个 y 补等距 x');
  assert.deepEqual(a.slice(30, 40), [0, 0, 0.25, 0.25, 0.5, 0.5, 0.75, 0.75, 1, 1], '缺字段按中性');
});
ok('中性：四通道全在对角线上（native 的中性短路判的就是 y = x）', () => {
  const a = G.neutralCurvesArray();
  assert.equal(a.length, 40);
  for (let i = 0; i < 40; i += 2) {
    assert.equal(a[i], ((i % 10) / 2) * 0.25);
    assert.equal(a[i + 1], a[i]);
  }
});

console.log('\n2. 界面画线与下发是同一个函数');
ok('CurveEditor 画线走 sampleCurve() → evalCurve()；下发的控制点能还原出同一条线', () => {
  const editor = readFileSync(join(ROOT, 'app/entry/src/main/ets/components/CurveEditor.ets'), 'utf8');
  assert.match(editor, /const ys = sampleCurve\(this\.points, SAMPLES\);/);
  for (const c of MOVED) {
    const a = G.curveToArray({ rgb: c.pts, r: [], g: [], b: [] }).slice(0, 10);
    const n = 257;
    const drawn = G.sampleCurve(c.pts, n);
    for (let i = 0; i < n; i++) {
      assert.equal(G.evalCurve(a, i / (n - 1)), drawn[i], `${c.name} @${i}`);
    }
  }
});

console.log('\n3. 改前的偏差（旧桥：5 点重采样）');
const oldErrors = {};
ok('横向拖过的曲线：旧桥最大偏差都远超 0.005（这就是要修的东西）', () => {
  for (const c of MOVED) {
    const e = maxOldError(c.pts);
    oldErrors[c.name] = e;
    console.log(`       ${c.name.padEnd(24)} 旧桥最大偏差 ${e.toFixed(4)}`);
    assert.ok(e > 0.005, `${c.name} ${e}`);
  }
  assert.ok(Math.abs(oldErrors['mid_to_0.4_0.7'] - 0.1716) < 1e-3, '报告里那一例');
});
ok('只纵向拖过的旧曲线：旧桥偏差为 0，且新旧下发的 y 完全相同、x 就是等距网格', () => {
  for (const c of LEGACY) {
    const e = maxOldError(c.pts);
    console.log(`       ${c.name.padEnd(24)} 旧桥最大偏差 ${e.toExponential(2)}`);
    assert.ok(e < 1e-12, `${c.name} ${e}`);
    const a = G.curveToArray({ rgb: c.pts, r: [], g: [], b: [] }).slice(0, 10);
    for (let i = 0; i < 5; i++) {
      assert.equal(a[i * 2], i * 0.25, 'x 精确落在网格上 → native 走原等距公式');
      assert.equal(a[i * 2 + 1], oldPipeline(c.pts, i * 0.25), '下发的 y 与旧桥相同');
    }
  }
});

console.log('\n4. 对拍表');
ok('curve_parity_cases.h 与 evalCurve() 当前输出一致（不一致：跑 --write 并重跑宿主测试）', () => {
  const disk = readFileSync(HEADER, 'utf8').replace(/\r\n/g, '\n');
  assert.equal(disk, buildHeader());
});
ok('native 侧的公式与接线（源码）', () => {
  const h = readFileSync(join(ROOT, 'app/entry/src/main/cpp/grade_kernel.h'), 'utf8');
  assert.match(h, /double curve_x\[4\]\[5\]/);
  assert.match(h, /inline double curve_at_xy\(const double xs\[5\], const double ys\[5\], double v\)/);
  assert.match(h, /const double f = span > 1e-9 \? \(v - xs\[k\]\) \/ span : 0\.0;/, '与 evalCurve 同一条退化保护');
  assert.match(h, /return t\.curve_grid\[ch\] \? curve_at_grid\(t\.curve\[ch\], v\) : curve_at_xy\(/);
  assert.match(h, /on = std::fabs\(g->curve\[ch\]\[i\] - g->curve_x\[ch\]\[i\]\) > 1e-6;/, '中性 = y 等于 x');
  const cpp = readFileSync(join(ROOT, 'app/entry/src/main/cpp/napi_session.cpp'), 'utf8');
  assert.match(cpp, /const bool with_x = n >= 40;/);
  assert.match(cpp, /x\[i\] = std::clamp\(v\[ch \* 10 \+ i \* 2\], 0\.0, 1\.0\);/);
  assert.match(cpp, /y\[i\] = std::clamp\(v\[ch \* 10 \+ i \* 2 \+ 1\], 0\.0, 1\.0\);/);
  const ets = readFileSync(join(ROOT, 'app/entry/src/main/ets/model/gradeParams.ets'), 'utf8');
  assert.match(ets, /const f = span > 1e-9 \? \(t - x0\) \/ span : 0;/);
});
ok('所有下发曲线的调用点都走 curveToArray()（没有手拼数组的旁路）', () => {
  const files = ['viewmodels/EditorVM.ets', 'services/batchExport.ets', 'services/presetPreviewService.ets'];
  let hits = 0;
  for (const f of files) {
    const src = readFileSync(join(ROOT, 'app/entry/src/main/ets', f), 'utf8');
    hits += (src.match(/curveToArray\(/g) ?? []).length;
  }
  assert.equal(hits, 7, 'EditorVM 5 处 + batchExport 1 处 + presetPreviewService 1 处');
});

console.log(`\ncurveParity: ${pass} passed, ${fails.length} failed`);
if (fails.length) {
  console.log(`FAILED: ${fails.join(' / ')}`);
  process.exit(1);
}
