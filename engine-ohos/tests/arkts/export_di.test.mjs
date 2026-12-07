// 做什么：v0.49.1 F5/R2 —— JPEG 导出后会话被销毁，紧接着导 DI 必须先重建会话。
// 为什么：EditorVM 带 @kit/装饰器不能在 Node 里跑；把判定抽成纯函数，
//         再用源码顺序断言确认 exportDI 真的是「先 rebuildShoot 再报错」。
// 用法：bash engine-ohos/tests/arkts/run.sh
import assert from 'node:assert/strict';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';
import { readFileSync } from 'node:fs';

const HERE = dirname(fileURLToPath(import.meta.url));
const { needsSessionRebuild } = await import(
  pathToFileURL(join(HERE, '.build/exportPolicy.ts')).href);

let pass = 0;
const failures = [];
function ok(name, fn) {
  try { fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { failures.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
}

console.log('\n1. 无会话判定');
ok('sessionOpen=false / token 空 → 必须重建', () => {
  assert.equal(needsSessionRebuild(false, ''), true);
  assert.equal(needsSessionRebuild(true, ''), true);
  assert.equal(needsSessionRebuild(false, 'tok'), true);
});
ok('会话与 token 都在 → 不重建', () => {
  assert.equal(needsSessionRebuild(true, 'spk-session-1'), false);
});

console.log('\n2. exportDI 源码顺序：先 rebuildShoot，失败才报「会话未建立」');
ok('exportDI 在报错前调用 rebuildShoot（且 running 先于首个 await）', () => {
  const root = join(HERE, '..', '..', '..', 'app', 'entry', 'src', 'main', 'ets');
  const vm = readFileSync(join(root, 'viewmodels', 'EditorVM.ets'), 'utf8');
  assert.ok(vm.includes('this.exporter.exportDI()'), 'EditorVM 未委托给 exporter.exportDI()');
  const src = readFileSync(join(root, 'viewmodels', 'editorExportCoordinator.ets'), 'utf8');
  const start = src.indexOf('async exportDI(');
  assert.ok(start > 0, '找不到 exportDI');
  const end = src.indexOf('async exportLUT(', start);
  assert.ok(end > start, '找不到 exportDI 的结束点');
  const head = src.slice(start, end);
  const running = head.indexOf("this.host.setExportState('running')");
  const rebuild = head.indexOf('await this.host.rebuildShoot()');
  const fail = head.indexOf('formatSessionRebuildError(');
  assert.ok(head.includes('needsSessionRebuild('), '缺 needsSessionRebuild 判定');
  assert.ok(rebuild > 0, '缺 await this.host.rebuildShoot()');
  assert.ok(running > 0 && running < rebuild,
    `running 必须早于重建（running=${running}, rebuild=${rebuild}）`);
  assert.ok(fail > rebuild, `报错必须晚于重建（rebuild=${rebuild}, fail=${fail}）`);
  assert.ok(src.includes('引擎会话未建立，请等首帧渲染完再${action}'), '缺会话未建立文案');
});

console.log(`\n${pass} passed, ${failures.length} failed`);
if (failures.length) { console.log('FAILED:', failures.join(' | ')); process.exit(1); }
console.log('ALL OK');
