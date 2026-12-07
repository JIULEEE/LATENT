// v0.55.0 leftover：六项遗留问题的纯函数与源码接线断言。
//   项 2 分屏缩略图带对齐画面区（splitMath.splitBarLayout）
//   项 3 16bit 旧片门裁切一次性迁移（gateCrop.staleGateCrop）
//   项 4 诊断页 / 样张矩阵不在 UI 线程同步查引擎（源码接线）
//   项 5 死代码已删（源码 / 文件存在性）
//   项 6 安全模式提示的生命周期、regrade 日志措辞（源码接线 + renderLifecycle）
import assert from 'node:assert/strict';
import { copyFileSync, existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '../../..');
const BUILD = join(HERE, '.build', 'leftover');
mkdirSync(BUILD, { recursive: true });
const MODEL = join(ROOT, 'app/entry/src/main/ets/model');
const ETS = join(ROOT, 'app/entry/src/main/ets');
function load(name) {
  const src = readFileSync(join(MODEL, `${name}.ets`), 'utf8')
    .replace(/from '\.\/([A-Za-z0-9_]+)'/g, "from './$1.ts'")
    .replace(/^import \{ SliderSpec \}/m, 'import type { SliderSpec }');
  writeFileSync(join(BUILD, `${name}.ts`), src);
  return pathToFileURL(join(BUILD, `${name}.ts`)).href;
}
function src(rel) { return readFileSync(join(ETS, rel), 'utf8'); }

let pass = 0;
const fails = [];
function ok(name, fn) {
  try { fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { fails.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
}
const near = (a, b, eps = 1e-9) => Math.abs(a - b) < eps;

// ---------------- 项 2 ----------------
const SPLIT = await import(load('splitMath'));
ok('项2 边框关（pictureRect null）→ null，走旧分支', () => {
  assert.equal(SPLIT.splitBarLayout(300, 34, 1600, 1067, null), null);
});
ok('项2 coverRect 与 ImageFit.Cover 同式：300×34 框、3:2 图 → 宽 300、高 200、居中', () => {
  const r = SPLIT.coverRect(300, 34, 1500, 1000);
  assert.ok(near(r.w, 300) && near(r.h, 200) && near(r.x, 0) && near(r.y, -83));
});
ok('项2 开边框：原图 = placePicture(成片 Cover 矩形, 画面区)，与画布 pic() 同一式', () => {
  const pr = { cx: 0.5, cy: 0.52, w: 0.8, h: 0.7, angle: 0.2 };
  const L = SPLIT.splitBarLayout(300, 34, 1800, 1200, pr);
  const f = SPLIT.coverRect(300, 34, 1800, 1200);
  assert.deepEqual(L.finished, f);
  const p = SPLIT.placePicture(f, pr);
  assert.deepEqual(L.original, p);
  // 画面区中心落在成片同一相对位置
  assert.ok(near(L.original.x + L.original.w / 2, f.x + 0.5 * f.w));
  assert.ok(near(L.original.y + L.original.h / 2, f.y + 0.52 * f.h));
  assert.ok(near(L.original.w, 0.8 * 300) && near(L.original.angle, 0.2));
});
ok('项2 尺寸未知 → null（不画半截）', () => {
  const pr = { cx: 0.5, cy: 0.5, w: 0.8, h: 0.8, angle: 0 };
  assert.equal(SPLIT.splitBarLayout(0, 34, 1600, 1067, pr), null);
  assert.equal(SPLIT.splitBarLayout(300, 34, 0, 1067, pr), null);
});
ok('项2 接线：S2Editor.splitBar 边框分支用 splitBarLayout + pictureRect，旧分支仍是两半各自 Cover', () => {
  const s = src('pages/S2Editor.ets');
  assert.ok(s.includes('return splitBarLayout(w, SPLIT_BAR_H, this.vm.width, this.vm.height, this.vm.pictureRect);'));
  const i = s.indexOf('  splitBar() {');
  const body = s.slice(i, i + 6000);
  assert.ok(body.includes('if (this.splitBarLay() !== null) {'));
  assert.ok(body.includes('} else {'));
  assert.ok((body.match(/\.objectFit\(ImageFit\.Cover\)/g) || []).length === 2, 'old branch keeps two Cover images');
  assert.ok(body.includes('.layoutWeight(1)'));
});

// ---------------------------------------------------------------------------- 项 3
for (const n of ['perspectiveMath', 'geometryParams', 'frameParams', 'paramSpec']) load(n);
const GATE = await import(load('gateCrop'));
const geo = (c, o = {}) => Object.assign({ quarterTurns: 0, rotationDeg: 0, flipH: false, flipV: false,
  crop: c, lockGate: true }, o);
// 真机项目 mwc2lyrq8sni（测试报告）：DNG 3474×2314、16bit、当前画幅 120_6x6、边框关，
// 几何里残留的是 135_half 的居中片门（4:3）。
const DEV = { x: 0.055939359048167325, y: 0, w: 0.8881212819036653, h: 1 };
ok('项3 旧算法冻结：legacyGateCrop(3474,2314,0.75) 逐位等于真机 recipe 里的值', () => {
  assert.deepEqual(GATE.legacyGateCrop(3474, 2314, 0.75), DEV);
});
ok('项3 该清：16bit + 真机残留值 → clear，format=135_half（当前画幅 6×6 不是证据）', () => {
  const v = GATE.staleGateCrop(16, true, 3474, 2314, geo(DEV));
  assert.equal(v.clear, true);
  assert.equal(v.format, '135_half');
});
ok('项3 该清：XPAN / 6×7 等用户卡片出不来的片门（3474×2314）', () => {
  for (const r of [2.708, 1.241, 1.349, 3.0]) {
    const v = GATE.staleGateCrop(16, true, 3474, 2314, geo(GATE.legacyGateCrop(3474, 2314, r)));
    assert.equal(v.clear, true, `ratio ${r}`);
  }
});
ok('项3 不清：用户自己裁的相近但不相等（差 1e-4 / 1e-6）', () => {
  assert.equal(GATE.staleGateCrop(16, true, 3474, 2314, geo({ x: 0.0559, y: 0, w: 0.8881, h: 1 })).clear, false);
  const near = { x: DEV.x + 1e-6, y: 0, w: DEV.w - 2e-6, h: 1 };
  const v = GATE.staleGateCrop(16, true, 3474, 2314, geo(near));
  assert.equal(v.clear, false);
  assert.equal(v.reason, 'no-legacy-match');
});
ok('项3 不清：8bit（sourceBits=8 或非 native 缓冲）', () => {
  assert.equal(GATE.staleGateCrop(8, false, 3474, 2314, geo(DEV)).reason, 'not-16bit');
  assert.equal(GATE.staleGateCrop(16, false, 3474, 2314, geo(DEV)).reason, 'not-16bit');
  assert.equal(GATE.staleGateCrop(8, true, 3474, 2314, geo(DEV)).reason, 'not-16bit');
});
ok('项3 不清：有自由旋转角 / 90° 转 / 翻转', () => {
  assert.equal(GATE.staleGateCrop(16, true, 3474, 2314, geo(DEV, { rotationDeg: 0.5 })).clear, false);
  assert.equal(GATE.staleGateCrop(16, true, 3474, 2314, geo(DEV, { quarterTurns: 1 })).clear, false);
  assert.equal(GATE.staleGateCrop(16, true, 3474, 2314, geo(DEV, { flipH: true })).clear, false);
});
ok('项3 不清：打开尺寸与当年不同（复算值对不上）', () => {
  assert.equal(GATE.staleGateCrop(16, true, 3470, 2314, geo(DEV)).clear, false);
});
ok('项3 不清：比例卡能裁出同一个值（4000×3000 源 6×6 片门 == 1:1 卡）', () => {
  const g = GATE.legacyGateCrop(4000, 3000, 1.0);
  assert.equal(GATE.cardCanProduce(g, 4000, 3000), true);
  const v = GATE.staleGateCrop(16, true, 4000, 3000, geo(g));
  assert.equal(v.clear, false);
  assert.ok(v.reason.startsWith('ambiguous-with-ratio-card'));
});
ok('项3 不清：源图本来就合片门（5% 内）的画幅不认（旧代码那种情况不写裁切）', () => {
  const g = GATE.legacyGateCrop(3474, 2314, 1.492);
  assert.equal(GATE.staleGateCrop(16, true, 3474, 2314, geo(g)).clear, false);
});
ok('项3 不清：满幅', () => {
  assert.equal(GATE.staleGateCrop(16, true, 3474, 2314, geo({ x: 0, y: 0, w: 1, h: 1 })).reason, 'full-frame');
});
ok('项3 识别耗时 < 50 ms（最坏路径：扫完全部比例卡）', () => {
  const t = Date.now();
  GATE.staleGateCrop(16, true, 3474, 2314, geo(DEV));
  assert.ok(Date.now() - t < 50, `${Date.now() - t} ms`);
});
ok('项3 接线：boot 在 prepareBorderFrame 之前迁移一次；标记随配方落盘、只做一次', () => {
  const vm = src('viewmodels/EditorVM.ets').replace(/\r\n/g, '\n');
  const i = vm.indexOf('if (session !== null) this.migrateStaleGateCrop(prepared);');
  const j = vm.indexOf('await this.prepareBorderFrame();', i);
  assert.ok(i > 0 && j > i);
  const body = vm.slice(vm.indexOf('private migrateStaleGateCrop('), vm.indexOf('private migrateStaleGateCrop(') + 2200);
  assert.ok(body.includes('if (this.gateCropMigrated !== undefined) return;'));
  assert.ok(body.includes('this.gateCropMigrated = GATE_CROP_MIGRATION;'));
  // diagfix：LogService 已自带 tag 前缀，详情里不再重复 `migrate: `。
  assert.ok(body.includes('stale gate crop cleared id='));
  assert.ok(body.includes('this.scheduleRecipeSave();'));
  assert.ok(vm.includes('gateCropMigrated: this.gateCropMigrated,'));
  assert.ok(vm.includes('this.gateCropMigrated = recipe.gateCropMigrated;'));
  const store = src('services/projectStore.ets');
  assert.ok(store.includes('gateCropMigrated: kept.gateCropMigrated,'));
  assert.ok(src('model/recipeSource.ets').includes('gateCropMigrated: next.gateCropMigrated !== undefined'));
  assert.ok(src('model/preset.ets').includes('merged.gateCropMigrated = current.gateCropMigrated'));
});

// ---------------------------------------------------------------------------- 项 4
const strip = (t) => t.replace(/\r\n/g, '\n').replace(/\/\*[\s\S]*?\*\//g, '').replace(/\/\/.*$/gm, '');
ok('项4 全工程 ets 不再有同步 engineStatus( / memoryReport( 调用（engineService 定义除外）', () => {
  const files = ['pages/DiagnosticsPage.ets', 'services/diagnosticsRunner.ets', 'services/sampleMatrixService.ets', 'viewmodels/EditorVM.ets',
    'pages/S2Editor.ets', 'pages/S1Home.ets', 'pages/S6Settings.ets', 'services/batchExport.ets',
    'services/presetPreviewService.ets', 'services/marketPreviewService.ets', 'services/filmPreviewService.ets',
    'services/previewBase.ets'];
  for (const f of files) {
    const c = strip(src(f));
    assert.ok(!/[^A-Za-z.]engineStatus\(/.test(c), `${f} engineStatus(`);
    assert.ok(!/[^A-Za-z.]memoryReport\(/.test(c), `${f} memoryReport(`);
  }
});
ok('项4 诊断页：refresh 异步、带代次与占位；spv 计数异步；不再同步 ensureResources / listFileSync', () => {
  const d = strip(src('pages/DiagnosticsPage.ets'));
  const dr = strip(src('services/diagnosticsRunner.ets'));
  assert.ok(d.includes('private async refresh(): Promise<void> {'));
  assert.ok(d.includes('engineStatusAsync()') && d.includes('memoryReportAsync()'));
  assert.ok(d.includes('const seq = ++this.refreshSeq;'));
  // diagfix：代次判定收口到 ownRefresh（finally 也只由最新一次复位）。
  assert.ok((d.match(/ownRefresh\(seq, this\.refreshSeq\)/g) || []).length >= 4);
  assert.ok(d.includes('private async countSpvAsync(seq: number): Promise<void> {'));
  assert.ok(d.includes('withTimeout<string[]>(fs.listFile(dir)'));
  assert.ok(!d.includes('listFileSync'));
  assert.ok(!/[^A-Za-z]ensureResources\(/.test(d));
  assert.ok(!/[^A-Za-z]ensureResources\(/.test(dr));
  assert.ok(!d.includes('spvCount('));
  // diagfix：spv 文案抽到 model/asyncGuard，失败落「读取失败：…」。
  assert.ok(d.includes('spvCountNote(this.spvError, this.spvTotal)'));
  assert.ok(d.includes('statusNote(this.status === null, this.refreshing, this.failed,'));
  assert.ok(d.includes('await executeProbeStages('), 'DiagnosticsPage delegates probe stages to diagnosticsRunner');
  assert.ok(dr.includes('const mem = await memoryReportAsync();'), 'probe step 12 in diagnosticsRunner');
});
ok('项4 样张矩阵 engineReady 走 engineStatusAsync', () => {
  const m = strip(src('services/sampleMatrixService.ets'));
  assert.ok(m.includes('private async engineReady(): Promise<boolean> {'));
  assert.ok(m.includes('return (await engineStatusAsync()).ok;'));
  assert.ok(m.includes('if (!(await this.engineReady())) {'));
});

// ---------------------------------------------------------------------------- 项 5
ok('项5 死代码已删：HslEditor.ets 不存在，且无任何 ets 引用', () => {
  assert.ok(!existsSync(join(ETS, 'components/HslEditor.ets')));
  for (const f of ['pages/S2Editor.ets', 'pages/S1Home.ets', 'viewmodels/EditorVM.ets']) {
    assert.ok(!strip(src(f)).includes('HslEditor'), f);
  }
});
ok('项5 S1Home 不再有 applyPresetToSelection / bulkCancelRequested / 随之无用的 import', () => {
  const h = strip(src('pages/S1Home.ets'));
  for (const w of ['applyPresetToSelection', 'bulkCancelRequested', 'applyPlan', 'ensureCompatiblePaper', 'findPaper']) {
    assert.ok(!h.includes(w), w);
  }
  // 仍在用的批量入口没被误删
  assert.ok(h.includes('private async startPresetBatch(') && h.includes('private cancelBatch(): void {'));
});
ok('项5 batchExport 不再 import NEUTRAL_GEOMETRY', () => {
  assert.ok(!strip(src('services/batchExport.ets')).includes('NEUTRAL_GEOMETRY'));
});

// ---------------------------------------------------------------------------- 项 6
const RL = await import(load('renderLifecycle'));
ok('项6a 「已退出安全模式」登记为一次性提示：成功出片后 noticeAfterSuccess 清掉', () => {
  const n = '已退出安全模式，重新显影';
  assert.equal(RL.noticeAfterSuccess(n, n), '');
  // 期间被别的来源改写（例如测量结果）→ 不误清
  assert.equal(RL.noticeAfterSuccess('已测 9.3 档', n), '已测 9.3 档');
});
ok('项6a retryFromDegraded 接线：写 failNotice + 清去重窗口，再重建', () => {
  const vm = src('viewmodels/EditorVM.ets').replace(/\r\n/g, '\n');
  const at = vm.indexOf('  retryFromDegraded(): void {');
  assert.ok(at > 0);
  const body = vm.slice(at, vm.indexOf('\n  }\n', at));
  const iNotice = body.indexOf("this.notice = '已退出安全模式，重新显影';");
  const iFail = body.indexOf('this.failNotice = this.notice;');
  const iKey = body.indexOf("this.lastFailKey = '';");
  const iRebuild = body.indexOf('this.rebuildShoot();');
  assert.ok(iNotice > 0 && iFail > iNotice && iKey > iFail && iRebuild > iKey, `${iNotice} ${iFail} ${iKey} ${iRebuild}`);
  // endRender('full') 仍走 clearFailNotice（收走这句的那条路）
  assert.ok(vm.includes("if (reason === 'full') this.clearFailNotice();"));
});
ok('项6b regradeCacheTag：ok → hit；stage=cache → miss；其它失败 → error', () => {
  assert.equal(RL.regradeCacheTag(true, undefined), 'hit');
  assert.equal(RL.regradeCacheTag(false, 'cache'), 'miss');
  assert.equal(RL.regradeCacheTag(false, 'session'), 'error');
  assert.equal(RL.regradeCacheTag(false, 'pixels'), 'error');
  assert.equal(RL.regradeCacheTag(undefined, undefined), 'error');
});
ok('项6b 回包形状：native Regrade 成功 JSON 不含 cache 字段（旧判据必然 miss）；engineService 改用 regradeCacheTag', () => {
  const cpp = readFileSync(join(ROOT, 'app/entry/src/main/cpp/napi_session.cpp'), 'utf8');
  const at = cpp.indexOf('napi_value Regrade(');
  const end = cpp.indexOf('napi_value GradeRgba8(', at);
  const body = cpp.slice(at, end);
  assert.ok(body.includes('\\"ok\\":true') && !body.includes('\\"cache\\":'));
  assert.ok(body.includes('\\"stage\\":\\"cache\\"'));
  const es = strip(src('services/engineService.ets'));
  assert.ok(es.includes('regrade:${tier}:${regradeCacheTag(report.ok, report.stage)}'));
  assert.ok(!es.includes("report.cache === 'cache'"));
  assert.ok(strip(src('pages/DiagnosticsPage.ets')).includes('await executeProbeStages('));
  assert.ok(strip(src('services/diagnosticsRunner.ets')).includes('cache=${regradeCacheTag(report.ok, report.stage)}'));
});
ok('项6b 降级重印日志措辞：不再写 "no 16-bit cache, falling back"，写明是预期的补缓存', () => {
  const vm = src('viewmodels/EditorVM.ets');
  assert.ok(!vm.includes('no 16-bit cache, falling back to one reprint'));
  assert.ok(vm.includes('live 16-bit cache empty (expected after an export/share render or '));
  // native：非 live 档渲染确实会清缓存（预期行为的依据）
  const cpp = readFileSync(join(ROOT, 'app/entry/src/main/cpp/napi_session.cpp'), 'utf8');
  assert.ok(cpp.includes('result.reprint == 1 && tier == "live" && !slot.grade16.empty()'));
  assert.ok(cpp.includes('if (wrote && tier == "live" && result.rgba16 != nullptr &&'));
});

// @@MORE@@

console.log(`leftover: ${pass} passed, ${fails.length} failed`);
if (fails.length) process.exit(1);
