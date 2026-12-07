// 做什么：v0.54.0 / A2「换胶片不生效」回归门禁。
// 为什么：快路径 syncParams 曾经从不发 film_stock，引擎 engine.cpp:1783 只有 delta 里有
//         film_stock 才重读胶片 profile → 复用会话换胶片，画面色彩不变。v0.47.6 的验收用主机脚本
//         直接发 JSON，绕过了 App 的 delta 拼装，所以没测出来（项目约定 §4）。
//         本测试分两层：① 纯函数 filmStockDelta 的判定；② 读 EditorVM 源码，确认快路径真的调用它、
//         且所有「会话里胶片变了」的入口都同步了 committedFilmId——直接盯 App 的真实代码，不另写一份。
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '../../..');
const load = (f) => import(pathToFileURL(join(HERE, '.build', f)).href);
const R = await load('renderLifecycle.ts');
const VM = readFileSync(join(ROOT, 'app/entry/src/main/ets/viewmodels/EditorVM.ets'), 'utf8');
const CPP = readFileSync(join(ROOT, 'engine-ohos/upstream/engine/src/pipeline/engine.cpp'), 'utf8');

let pass = 0;
const fails = [];
function ok(name, fn) {
  try { fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { fails.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
}

/** 截出某个方法体：从签名到下一个同缩进的 `  private ` / `  async ` / `  get ` 声明。 */
function body(sig) {
  const start = VM.indexOf(sig);
  assert.ok(start >= 0, `找不到 ${sig}`);
  const re = /\n  (private |async |get |public |static )/g;
  re.lastIndex = start + sig.length;
  const m = re.exec(VM);
  return VM.slice(start, m ? m.index : VM.length);
}

console.log('\n1. filmStockDelta 判定');
ok('换胶片 → 带 film_stock', () => {
  assert.equal(R.filmStockDelta('kodak_gold_200', 'kodak_portra_400'), '{"film_stock":"kodak_gold_200"}');
});
ok('胶片没变（只调曝光/滑杆）→ 不带，避免 2.3 s 冷重建', () => {
  assert.equal(R.filmStockDelta('kodak_portra_400', 'kodak_portra_400'), '');
});
ok('无会话基线（committed 为空）→ 带上，宁可多发一次', () => {
  assert.equal(R.filmStockDelta('kodak_portra_400', ''), '{"film_stock":"kodak_portra_400"}');
});
ok('引擎侧 id 为空 → 不发（不能发空 stock 让引擎 init_params 失败）', () => {
  assert.equal(R.filmStockDelta('', 'kodak_portra_400'), '');
});
ok('输出是合法 JSON，能被 mergeDelta 当成 {...} 片段拼接', () => {
  const d = R.filmStockDelta('fuji_c200', 'kodak_portra_400');
  assert.deepEqual(JSON.parse(d), { film_stock: 'fuji_c200' });
});

console.log('\n2. 引擎前提（若上游改了语义，本修法要重审）');
ok('engine.cpp 仍以 delta.has("film_stock") 判 stock_change', () => {
  assert.ok(/stock_change\s*=\s*delta\.has\("film_stock"\)/.test(CPP), 'engine.cpp 的 stock_change 判据变了');
});
ok('engine.cpp 换 film_stock 会丢掉负片缓存（快路径随后冷渲染才是对的）', () => {
  assert.ok(CPP.includes('stock_change && delta.has("film_stock")'), '找不到 film_stock 丢负片分支');
});

console.log('\n3. EditorVM 源码接线（快路径 = runFastRebuild → syncParams）');
const sync = body('private async syncParams(job: number)');
ok('syncParams 调用 filmStockDelta(engineFilmId, committedFilmId)', () => {
  assert.ok(sync.includes('filmStockDelta(engineFilm, this.committedFilmId)'), 'syncParams 没有合并 film_stock');
  assert.ok(sync.includes('const engineFilm = this.engineFilmId();'), '要用引擎侧 id（无胶片模式 → DEFAULT_FILM_ID）');
});
ok('syncParams 通过 buildEngineParamsDelta 统一下发 film_bypass（无胶片开关不受影响）', () => {
  assert.ok(sync.includes('buildEngineParamsDelta('), 'syncParams 未收口到 buildEngineParamsDelta');
  assert.ok(sync.includes('filmId: this.selectedFilmId'), 'syncParams 须传入 selectedFilmId');
});
ok('syncParams 成功与 delta 为空两条出口都更新 committedFilmId', () => {
  const n = (sync.match(/this\.committedFilmId = engineFilm;/g) || []).length;
  assert.equal(n, 2, `应 2 处，实际 ${n}`);
});
ok('syncParams 成功后刷新 sessionSignature（防 A→B→A 被 canSkipRebuild 误跳）', () => {
  assert.ok(sync.includes('this.sessionSignature = this.currentSignature();'));
});
ok('openNegative 开会话后记下 committedFilmId（真机与 mock 两条）', () => {
  const open = body('private async openNegative(job: number)');
  const n = (open.match(/this\.committedFilmId = this\.engineFilmId\(\);/g) || []).length;
  assert.equal(n, 2, `应 2 处，实际 ${n}`);
});
ok('closeCurrent 清空 committedFilmId', () => {
  assert.ok(body('private async closeCurrent()').includes("this.committedFilmId = '';"));
});
ok('canSkipRebuild 要求引擎胶片与当前一致', () => {
  assert.ok(body('private canSkipRebuild()').includes('this.engineFilmId() === this.committedFilmId'));
});
ok('印相增量提交 buildDelta 不带 film_stock（只调滑杆不触发重建）', () => {
  assert.ok(!body('private buildDelta(').includes('film_stock'));
});
ok('全文件 film_stock 出口：params()（开会话）+ filmStockDelta（快路径），没有第三处手拼', () => {
  const code = VM.split('\n').filter((l) => !/^\s*(\/\/|\*|\/\*)/.test(l)).join('\n');
  // 只数「产出」film_stock 的写法：对象字面量键 `film_stock:` 与 JSON 片段 `"film_stock":`。
  // `delta.includes('"film_stock"')` 这类只读判断不算出口（v0.54.0 A6 换纸后对账用）。
  const objKeys = (code.match(/\bfilm_stock\s*:/g) || []).length;
  const jsonKeys = (code.match(/"film_stock"\s*:/g) || []).length;
  assert.equal(objKeys, 1, `对象键 film_stock: 应只剩 params() 一处，实际 ${objKeys}`);
  assert.equal(jsonKeys, 0, `EditorVM 不得手拼 "film_stock": JSON，实际 ${jsonKeys}`);
});

const total = pass + fails.length;
console.log(`\nPASS ${pass}/${total}`);
if (fails.length > 0) { console.log(`FAILED: ${fails.join(', ')}`); process.exit(1); }
console.log('ALL OK (filmSwitch / A2)');
