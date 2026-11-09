// 做什么：钉住系统保存选择器的三态判定——取消就是取消，不得回退应用沙箱。
// 为什么：picker 在不同机型上「取消」表现为空数组或抛异常；业务层只允许三种结果。
// 用法：bash engine-ohos/tests/arkts/run.sh
import assert from 'node:assert/strict';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const { decideSaveOutcome, decideManySaveOutcome } = await import(
  pathToFileURL(join(HERE, '.build/saveOutcome.ts')).href);

let pass = 0;
const failures = [];
function ok(name, fn) {
  try { fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { failures.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
}

console.log('\n1. 单文件保存');
ok('拿到 uri → saved', () => {
  assert.equal(decideSaveOutcome(['file://docs/a.jpg']), 'saved');
});
ok('空数组 → canceled', () => {
  assert.equal(decideSaveOutcome([]), 'canceled');
});
ok('null / undefined → canceled（取消不得回退沙箱）', () => {
  assert.equal(decideSaveOutcome(null), 'canceled');
  assert.equal(decideSaveOutcome(undefined), 'canceled');
});

console.log('\n2. 批量保存（一次 picker 拿 N 个 uri）');
ok('数量一致 → saved', () => {
  assert.equal(decideManySaveOutcome(['file://a', 'file://b'], 2), 'saved');
});
ok('空 → canceled（整批取消）', () => {
  assert.equal(decideManySaveOutcome([], 2), 'canceled');
});
ok('数量不足 → failed', () => {
  assert.equal(decideManySaveOutcome(['file://a'], 2), 'failed');
});
ok('多返回 → failed', () => {
  assert.equal(decideManySaveOutcome(['file://a', 'file://b', 'file://c'], 2), 'failed');
});

if (failures.length > 0) {
  console.error(`\n${failures.length} failed:`);
  for (const f of failures) console.error(`  - ${f}`);
  process.exit(1);
}
console.log(`\nall ${pass} checks passed`);
