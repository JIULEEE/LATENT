// 做什么：卡片 #51「未保存编辑自动恢复」的判定与接线门禁。
// 为什么：草稿错一处就是两种事故——过期草稿覆盖较新的配方，或草稿永远删不掉每次都弹窗。
//         ① draftPolicy 纯函数；② EditorVM / projectStore / S2Editor 三处接线（读源码，盯真实代码）。
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '../../..');
const ETS = join(ROOT, 'app/entry/src/main/ets');
const D = await import(pathToFileURL(join(HERE, '.build', 'draftPolicy.ts')).href);
// Windows 工作树是 CRLF（core.autocrlf=true），跨行正则（如 cancelDraftTimer();\n）
// 在 \r\n 下会失配、误报 0 处接线。统一把读入的源码归一成 LF 再断言。
const lf = (p) => readFileSync(p, 'utf8').replace(/\r\n/g, '\n');
const VM = lf(join(ETS, 'viewmodels/EditorVM.ets'));
const STORE = lf(join(ETS, 'services/projectStore.ets'));
const ED = lf(join(ETS, 'pages/S2Editor.ets'));

let pass = 0;
const fails = [];
function ok(name, fn) {
  try { fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { fails.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
}
const NOW = 1_800_000_000_000;
const meta = (o = {}) => ({ version: D.DRAFT_VERSION, projectId: 'p1', baseUpdatedAt: 111, savedAt: NOW - 60_000, ...o });
const between = (src, a, b) => {
  const i = src.indexOf(a);
  assert.ok(i >= 0, `找不到 ${a}`);
  const j = src.indexOf(b, i + a.length);
  assert.ok(j > i, `找不到 ${b}`);
  return src.slice(i, j);
};

console.log('\n1. draftVerdict');
ok('没有草稿 → none', () => assert.equal(D.draftVerdict(null, 'p1', 111, NOW), 'none'));
ok('同工程、配方未再改、未过期 → offer', () => assert.equal(D.draftVerdict(meta(), 'p1', 111, NOW), 'offer'));
ok('配方在草稿之后又被写过 → discard（不能用旧草稿覆盖新配方）', () =>
  assert.equal(D.draftVerdict(meta(), 'p1', 222, NOW), 'discard'));
ok('别的工程的草稿 → discard', () => assert.equal(D.draftVerdict(meta({ projectId: 'p2' }), 'p1', 111, NOW), 'discard'));
ok('版本不对 → discard', () => assert.equal(D.draftVerdict(meta({ version: 0 }), 'p1', 111, NOW), 'discard'));
ok('超过 7 天 → discard', () =>
  assert.equal(D.draftVerdict(meta({ savedAt: NOW - D.DRAFT_MAX_AGE_MS - 1 }), 'p1', 111, NOW), 'discard'));
ok('刚好 7 天 → 仍 offer', () =>
  assert.equal(D.draftVerdict(meta({ savedAt: NOW - D.DRAFT_MAX_AGE_MS }), 'p1', 111, NOW), 'offer'));
ok('savedAt 非法（0 / NaN）→ discard', () => {
  assert.equal(D.draftVerdict(meta({ savedAt: 0 }), 'p1', 111, NOW), 'discard');
  assert.equal(D.draftVerdict(meta({ savedAt: Number.NaN }), 'p1', 111, NOW), 'discard');
});
ok('未来草稿（时钟回拨 > 60 s）→ discard', () =>
  assert.equal(D.draftVerdict(meta({ savedAt: NOW + 120_000 }), 'p1', 111, NOW), 'discard'));
ok('防抖 4 s（卡片 #51 约定）', () => assert.equal(D.DRAFT_DEBOUNCE_MS, 4000));
ok('draftChanged：内容相同不重写', () => {
  assert.equal(D.draftChanged('{"a":1}', '{"a":1}'), false);
  assert.equal(D.draftChanged('{"a":1}', '{"a":2}'), true);
});

console.log('\n2. EditorVM 接线');
ok('所有置脏入口都走 markDirty（只剩 markDirty 自己写 dirty=true）', () => {
  const raw = (VM.match(/this\.dirty = true;/g) || []).length;
  assert.equal(raw, 1, `this.dirty = true 应只剩 markDirty 里 1 处，实际 ${raw}`);
  const body = between(VM, 'private markDirty(): void {', 'private scheduleDraftSave(): void {');
  assert.ok(body.includes('this.dirty = true;') && body.includes('this.scheduleDraftSave();'));
  assert.ok((VM.match(/this\.markDirty\(\);/g) || []).length >= 23, 'markDirty 调用点少于原来的 23 处');
});
ok('草稿防抖用 DRAFT_DEBOUNCE_MS，且排期中不重置（拖动时 4 s 内必落一次）', () => {
  const body = between(VM, 'private scheduleDraftSave(): void {', 'persistDraftNow(): void {');
  assert.ok(body.includes('if (this.draftTimer >= 0) return;'));
  assert.ok(body.includes('DRAFT_DEBOUNCE_MS'));
});
ok('配方落盘时取消草稿定时器（store.saveRecipe 会删 draft.json）', () => {
  const body = between(VM, '  persistRecipeNow(): void {', 'private markDirty(): void {');
  assert.ok(body.includes('this.cancelDraftTimer();'));
});
ok('切工程（bindProject / beginOpen）清草稿定时器，A 的草稿不会写进 B', () => {
  const bind = VM.slice(VM.indexOf('  bindProject(id: string, store: ProjectStore): void {'));
  assert.ok(bind.slice(0, 400).includes('this.cancelDraftTimer();'));
  const n = (VM.match(/this\.cancelDraftTimer\(\);\n\s*this\.lastDraftJson = '';/g) || []).length;
  assert.ok(n >= 3, `清草稿缓存的位置应 ≥3，实际 ${n}`);
});

console.log('\n3. projectStore 接线');
ok('saveRecipe 写成功后删 draft.json', () => {
  const body = between(STORE, 'async saveRecipe(', 'async savePreview(');
  const w = body.indexOf('this.writeRecipe(id, next);');
  const c = body.indexOf('this.clearDraft(id);');
  assert.ok(w > 0 && c > w, 'clearDraft 必须在 writeRecipe 之后');
});
ok('草稿单独成文件 draft.json，读取侧复用 normalize/parse 补齐', () => {
  assert.ok(STORE.includes('/draft.json`'));
  const body = between(STORE, 'loadDraft(id: string)', 'clearDraft(id: string)');
  for (const fn of ['normalizePrint', 'normalizeShoot', 'normalizeFrame', 'parseGrade', 'parseGeometry', 'normalizeLocalAdjust']) {
    assert.ok(body.includes(fn), `loadDraft 缺 ${fn}`);
  }
});
ok('saveDraft 记录写草稿时的 recipe.updatedAt 作为 baseUpdatedAt', () => {
  const body = between(STORE, 'saveDraft(id: string', 'loadDraft(id: string)');
  assert.ok(body.includes('baseUpdatedAt: existing !== null ? existing.updatedAt : 0'));
});

console.log('\n4. S2Editor 接线');
ok('openProject 在 boot 之前 resolveDraft，并用它的返回值起会话', () => {
  const o = ED.indexOf('const recipe = await this.resolveDraft(store, id, project.recipe, logPath);');
  const b = ED.indexOf('const session: BootSession = { prepared: prepared, recipe: recipe };');
  assert.ok(o > 0 && b > o);
});
ok('resolveDraft：无效草稿删掉；放弃删掉；继续则写回 recipe.json', () => {
  const body = between(ED, 'private async resolveDraft(', 'private syncTourTab(');
  assert.ok(body.includes("verdict === 'discard'"));
  assert.ok((body.match(/store\.clearDraft\(id\);/g) || []).length >= 2, '放弃分支也要删');
  assert.ok(body.includes('await store.saveRecipe(id, merged);'));
  assert.ok(body.includes('merged.sourceBits = disk.sourceBits;'), '源图位深以盘上为准');
});
ok('切后台时直接落正式配方（onPageHide 调 persistRecipeNow；currentRecipe 读的是界面值，含未松手的拖动）', () => {
  // 草稿只兜「没走到 onPageHide 的崩溃」；正常切后台已经把拖动中的值写进 recipe.json，并删掉草稿。
  const body = between(ED, 'onPageHide(): void {', 'aboutToDisappear(): void {');
  assert.ok(body.includes('this.vm.persistRecipeNow();'));
  const cur = between(VM, '  currentRecipe(): Recipe {', '  async closeSession(): Promise<void> {');
  assert.ok(cur.includes('print: this.printParams(),') && cur.includes('shoot: this.shoot,'),
    'currentRecipe 必须读界面值（含拖动中的草稿值）');
});

const total = pass + fails.length;
console.log(`\nPASS ${pass}/${total}`);
if (fails.length > 0) { console.log(`FAILED: ${fails.join(', ')}`); process.exit(1); }
console.log('ALL OK (draft / #51)');
