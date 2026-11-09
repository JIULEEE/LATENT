// 做什么：钉住 v0.49.0 审查 M7/M8 的读数输入边界——
//   M7：min<0 的参数允许前导 `-`（负数能输进来）；
//   M8：逗号当小数点；科学计数法明确拒绝并提示「请输入数字」。
// 用法：bash engine-ohos/tests/arkts/run.sh
import assert from 'node:assert/strict';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const pp = await import(pathToFileURL(join(HERE, '.build/printParams.ts')).href);
const expo = pp.specOf('print_exposure');
const mshift = pp.specOf('m_filter_shift');
const preflash = pp.specOf('preflash_exposure');

let pass = 0;
const failures = [];
function ok(name, fn) {
  try { fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { failures.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
}

// ---- M7：负数 ----
ok('M7 负数：M 滤镜 -12,5 保留负号（按 step=1 吸附到 -12）', () => {
  const r = pp.parseUiInput(mshift, '-12,5');
  assert.equal(r.ok, true);
  assert.equal(r.value, -12);
  assert.equal(r.clamped, false);
});

ok('M7 负数：min<0 的 spec 接受前导 -，正数 spec 仍按量程夹取', () => {
  const neg = pp.parseUiInput(mshift, '-40');
  assert.equal(neg.value, mshift.min);
  const clamped = pp.parseUiInput(expo, '-1');
  assert.equal(clamped.ok, true);
  assert.equal(clamped.value, expo.min);
  assert.equal(clamped.clamped, true);
});

// ---- M8：逗号小数 / 科学计数法 ----
ok('M8 逗号小数：0,75 解析为 0.75（不是 75 / 0.7）', () => {
  const r = pp.parseUiInput(preflash, '0,75');
  assert.equal(r.ok, true);
  assert.equal(r.value, 0.75);
});

ok('M8 科学计数法：1e3 / 2E-2 拒绝并提示「请输入数字」', () => {
  const a = pp.parseUiInput(expo, '1e3');
  assert.equal(a.ok, false);
  assert.equal(a.message, '请输入数字');
  const b = pp.parseUiInput(expo, '2E-2');
  assert.equal(b.ok, false);
  assert.equal(b.message, '请输入数字');
});

if (failures.length > 0) {
  console.error(`\ninput: ${pass} passed, ${failures.length} failed`);
  process.exit(1);
}
console.log(`\ninput: ${pass} passed`);
