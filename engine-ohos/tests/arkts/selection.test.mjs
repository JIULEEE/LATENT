// 做什么：首页多选「全选 / 全不选」的三态算法（model/selection.ets）。
// 为什么：三个入口共用同一份判断，错一档就会出现「部分选中点了全选反而清空」
//         或者「全选后再点没反应」；这种错编译不报，只表现为点了没反应。
import assert from 'node:assert/strict';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const load = (f) => import(pathToFileURL(join(HERE, '.build', f)).href);

const S = await load('selection.ts');

let pass = 0;
const fails = [];
function ok(name, fn) {
  try { fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { fails.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
}

const ALL = ['a', 'b', 'c'];

console.log('\n1. allSelected 三态');
ok('空选 → 非全选', () => assert.equal(S.allSelected(ALL, []), false));
ok('部分选 → 非全选', () => assert.equal(S.allSelected(ALL, ['a', 'c']), false));
ok('全选 → 全选', () => assert.equal(S.allSelected(ALL, ['a', 'b', 'c']), true));
ok('顺序无关', () => assert.equal(S.allSelected(ALL, ['c', 'a', 'b']), true));
ok('空列表永远不算全选', () => assert.equal(S.allSelected([], []), false));
ok('含列表外 id 但缺一项 → 非全选', () => assert.equal(S.allSelected(ALL, ['a', 'b', 'zzz']), false));

console.log('\n2. toggleAllIds 三态');
ok('无选中 → 全选当前列表', () => assert.deepEqual(S.toggleAllIds(ALL, []), ALL));
ok('部分选中 → 补满（不是清空）', () => assert.deepEqual(S.toggleAllIds(ALL, ['b']), ALL));
ok('已全选 → 清空', () => assert.deepEqual(S.toggleAllIds(ALL, ['a', 'b', 'c']), []));
ok('选中数超出列表但覆盖全部 → 清空', () => assert.deepEqual(S.toggleAllIds(ALL, ['a', 'b', 'c', 'd']), []));
ok('每次都返回新数组', () => {
  const out = S.toggleAllIds(ALL, []);
  assert.notEqual(out, ALL, '不能把入参数组直接返回（@Trace 不认原地改动）');
});
ok('不改入参', () => {
  const sel = ['a'];
  S.toggleAllIds(ALL, sel);
  assert.deepEqual(sel, ['a']);
});

console.log(`\n${fails.length === 0 ? 'PASS' : 'FAIL'} ${pass}/${pass + fails.length}`);
if (fails.length > 0) {
  console.log('failed: ' + fails.join(', '));
  process.exit(1);
}
