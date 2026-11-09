// 做什么：钉住 v0.49.0 审查 M6 的 X-Trans 机型白名单——
//   只按 Model 精确匹配，Bayer 富士（X-A / X-T100）与未知机型都不拦。
// 用法：bash engine-ohos/tests/arkts/run.sh
import assert from 'node:assert/strict';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const X = await import(pathToFileURL(join(HERE, '.build/xtrans.ts')).href);

let pass = 0;
const failures = [];
function ok(name, fn) {
  try { fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { failures.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
}

ok('M6 白名单：X-T5 / X-Pro3 / X100V / GFX 50S 命中', () => {
  assert.equal(X.isXTransModel('FUJIFILM', 'X-T5'), true);
  assert.equal(X.isXTransModel('FUJIFILM', 'X-Pro3'), true);
  assert.equal(X.isXTransModel('FUJIFILM', 'X100V'), true);
  assert.equal(X.isXTransModel('FUJIFILM', 'GFX 50S'), true);
});

ok('M6 不误伤：Bayer 富士 / 未知机型 / 非富士都不拦', () => {
  assert.equal(X.isXTransModel('FUJIFILM', 'X-A7'), false);
  assert.equal(X.isXTransModel('FUJIFILM', 'X-T100'), false);
  assert.equal(X.isXTransModel('FUJIFILM', 'X-S10'), false);
  assert.equal(X.isXTransModel('FUJIFILM', ''), false);
  assert.equal(X.isXTransModel('Canon', 'X-T5'), false);
});

if (failures.length > 0) {
  console.error(`\nxtrans: ${pass} passed, ${failures.length} failed`);
  process.exit(1);
}
console.log(`\nxtrans: ${pass} passed`);
