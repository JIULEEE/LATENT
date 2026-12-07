// 做什么：导出面板「分享」的按需生成判定（v0.49.x）。
// 为什么：面板按钮原来在 shareUri 为空时是灰的，用户以为「分享没做」；
//         把「什么时候要先渲染一份分享 JPEG」抽成纯函数，至少策略本身可回归。
// 用法：bash engine-ohos/tests/arkts/run.sh
import assert from 'node:assert/strict';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';
import { readFileSync } from 'node:fs';

const HERE = dirname(fileURLToPath(import.meta.url));
const { shouldPrepareShare, shareActionLabel, sharePrepBlockReason, shouldInvalidateShare } = await import(
  pathToFileURL(join(HERE, '.build/exportPolicy.ts')).href);

let pass = 0;
const failures = [];
function ok(name, fn) {
  try { fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { failures.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
}

console.log('\n1. 何时需要按需生成分享 JPEG');
ok('没导出过（uri 空 + idle）→ 需要', () => {
  assert.equal(shouldPrepareShare('', 'idle'), true);
});
ok('导出完成但没回填 uri（done + 空）→ 需要', () => {
  assert.equal(shouldPrepareShare('', 'done'), true);
});
ok('已有图库/picker uri → 直接分享，不重复渲染', () => {
  assert.equal(shouldPrepareShare('file://media/Photo/1', 'done'), false);
});
ok('导出进行中（running）→ 不生成，按钮置灰', () => {
  assert.equal(shouldPrepareShare('', 'running'), false);
});

console.log('\n2. 按钮文案');
ok('生成中显示「准备中…」', () => {
  assert.equal(shareActionLabel(true), '准备中…');
});
ok('空闲显示「分享」', () => {
  assert.equal(shareActionLabel(false), '分享');
});

console.log('\n3. 面板源码：分享入口不再被 shareUri 置灰');
ok('ExportPanel 不再有 enabled(this.vm.shareUri.length > 0)', () => {
  const root = join(HERE, '..', '..', '..', 'app', 'entry', 'src', 'main', 'ets');
  const src = readFileSync(join(root, 'components', 'ExportPanel.ets'), 'utf8');
  assert.equal(src.includes('enabled(this.vm.shareUri.length > 0)'), false);
  assert.ok(src.includes('shouldPrepareShare('), '缺 shouldPrepareShare 调用');
});

console.log('\n4. MA-1：参数提交后 shareUri 必须失效');
ok('空 uri/name → 不需要失效（不刷日志）', () => {
  assert.equal(shouldInvalidateShare('', ''), false);
});
ok('握着 uri → 必须失效', () => {
  assert.equal(shouldInvalidateShare('file://media/Photo/1', ''), true);
});
ok('只握着 name → 也要失效', () => {
  assert.equal(shouldInvalidateShare('', 'latent_share_1.jpg'), true);
});
ok('提交路径统一调用 invalidateShare（print/shoot/grade/snapshot/frame-rebuild）', () => {
  const root = join(HERE, '..', '..', '..', 'app', 'entry', 'src', 'main', 'ets');
  const src = readFileSync(join(root, 'viewmodels', 'EditorVM.ets'), 'utf8');
  assert.ok(src.includes('private invalidateShare(reason: string)'), '缺 invalidateShare 定义');
  for (const reason of ['print', 'shoot', 'grade', 'snapshot', 'frame-rebuild']) {
    assert.ok(src.includes(`this.invalidateShare('${reason}')`), `缺 ${reason} 提交后的失效`);
  }
  assert.ok(src.includes('shouldInvalidateShare(this.shareUri, this.shareName)'),
    'invalidateShare 必须走纯函数判定');
});

console.log('\n5. MA-2：三导出入口与分享准备共用一把门');
ok('分享准备中 → 返回拒绝原因；空闲 → 放行', () => {
  assert.equal(typeof sharePrepBlockReason(true), 'string');
  assert.equal(sharePrepBlockReason(false), null);
});
ok('JPG / DI / CUBE 都查 sharePrepBlockReason（EditorVM 委托 + editorExportCoordinator 实现）', () => {
  const root = join(HERE, '..', '..', '..', 'app', 'entry', 'src', 'main', 'ets');
  const vm = readFileSync(join(root, 'viewmodels', 'EditorVM.ets'), 'utf8');
  for (const method of ['exportJpeg', 'exportDI', 'exportLUT']) {
    assert.ok(vm.includes(`this.exporter.${method}(`), `EditorVM 缺 ${method} 委托`);
  }
  const src = readFileSync(join(root, 'viewmodels', 'editorExportCoordinator.ets'), 'utf8');
  assert.ok(src.includes("DI rejected reason=share-prep-busy"), 'DI 缺忙门');
  assert.ok(src.includes("CUBE rejected reason=share-prep-busy"), 'CUBE 缺忙门');
  const jpeg = src.slice(src.indexOf('async exportJpeg('), src.indexOf('async exportDI('));
  assert.ok(jpeg.includes('sharePrepBlockReason(this.prepShareBusy)'), 'JPG 缺忙门');
});
ok('DI 的 running 在 await rebuildShoot() 之前置位', () => {
  const root = join(HERE, '..', '..', '..', 'app', 'entry', 'src', 'main', 'ets');
  const src = readFileSync(join(root, 'viewmodels', 'editorExportCoordinator.ets'), 'utf8');
  const di = src.slice(src.indexOf('async exportDI('), src.indexOf('async exportLUT('));
  const running = di.indexOf("this.host.setExportState('running')");
  const firstAwait = di.indexOf('await this.host.rebuildShoot()');
  assert.ok(running >= 0, 'DI 未置 running');
  assert.ok(firstAwait >= 0, 'DI 未调 rebuildShoot');
  assert.ok(running < firstAwait, `running@${running} 必须早于 rebuildShoot@${firstAwait}`);
});

console.log(`\n${pass} passed, ${failures.length} failed`);
if (failures.length) { console.log('FAILED:', failures.join(' | ')); process.exit(1); }
console.log('ALL OK');
