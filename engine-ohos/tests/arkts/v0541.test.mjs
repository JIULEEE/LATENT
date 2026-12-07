// 做什么：v0.54.1 的结构性改动的门禁（billion 一路做下来没人回归就白做）。
// 为什么：这一版改的都是「看不见的链路」（帧不落盘、调色核多线程、解码下线程、死代码删除），
//         没有一条能被 UI 截图证明，只能在源码层面钉住，防止下一轮重构把它们悄悄改回去。
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '../../..');
const read = (p) => readFileSync(join(ROOT, p), 'utf8');

const CPP = read('app/entry/src/main/cpp/napi_session.cpp');
const DTS = read('app/entry/src/main/cpp/types/liblatent/Index.d.ts');
const GK = read('app/entry/src/main/cpp/grade_kernel.h');
const ES = read('app/entry/src/main/ets/services/engineService.ets');
const VM = read('app/entry/src/main/ets/viewmodels/EditorVM.ets');
const HIST = read('app/entry/src/main/ets/viewmodels/editorHistoryStore.ets');
const ED = read('app/entry/src/main/ets/pages/S2Editor.ets');
const HOME = read('app/entry/src/main/ets/pages/S1Home.ets');
const IMG = read('app/entry/src/main/ets/services/imageService.ets');
const SHEET = read('app/entry/src/main/ets/components/PresetSheet.ets');
const PRESET_VIEW = read('app/entry/src/main/ets/components/MarketPresetView.ets');

let pass = 0;
const fails = [];
function ok(name, fn) {
  try { fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { fails.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
}

console.log('\n1. B3：live 帧不落盘（内存 → external ArrayBuffer）');
ok('native 有 keep_in_memory 判据，且只对 live 档生效', () => {
  assert.match(CPP, /const bool keep_in_memory = in_memory && tier == "live";/);
});
ok('takeFrame 用 external ArrayBuffer + free_owned_frame，且 move 走不留副本', () => {
  assert.match(CPP, /napi_create_external_arraybuffer\(/);
  assert.match(CPP, /free_owned_frame/);
  assert.match(CPP, /std::move\(slot\.frame8\)/);
});
ok('render / regrade 的 inMemory 是**尾参**（老调用方不用改）', () => {
  assert.match(DTS, /hsl\?: number\[\],\s*\n?\s*inMemory\?: boolean\) => string;/);
  assert.match(DTS, /takeFrame: \(token: string\) => ArrayBuffer \| null/);
});
ok('EditorVM 走 takeLiveFrame，读不到才退回读盘，并在日志里注明来源', () => {
  assert.match(VM, /const memoryFrame = takeLiveFrame\(this\.token\);/);
  assert.match(VM, /memoryFrame !== null \? memoryFrame : this\.readRgba\(rgbaPath\)/);
  assert.match(VM, /via=\$\{memoryFrame !== null \? 'memory' : 'file'\}/);
});
ok('EngineVM 只在 live 档要内存帧（导出档仍走文件，外部服务依赖 rgba_path）', () => {
  assert.match(VM, /renderSession\(this\.token, 'live', useReprint, this\.logPath,/);
  assert.match(VM, /hslToArray\(this\.hsl\), true\);/);
});

console.log('\n2. B6：调色核按行并行');
ok('rgba16_to_rgba8 起线程且上限 4、h/64 以下不并行', () => {
  assert.match(GK, /#include <thread>/);
  assert.match(GK, /std::min<uint32_t>\(4u, std::max<uint32_t>\(1u, h \/ 64u\)\)/);
  assert.match(GK, /\.join\(\)/);
});
ok('中性快路径（A1 字节判据那段整数循环）没有被塞进线程', () => {
  const neutral = GK.indexOf('if (!g.enabled)');
  assert.ok(neutral > 0, '找不到中性快路径');
  const before = GK.slice(0, neutral);
  assert.equal(before.includes('std::thread'), false, '中性路径前面就起线程了');
});

console.log('\n3. B4：预热 + 解码下 UI 线程');
ok('engineService 有去重的 prewarmEngine，失败会清缓存以便重试', () => {
  assert.match(ES, /let prewarmPromise: Promise<void> \| null = null;/);
  assert.match(ES, /if \(prewarmPromise !== null\) return prewarmPromise;/);
  assert.match(ES, /if \(!report\.ok\) prewarmPromise = null;/);
});
ok('首页进页 1.2 s 后预热引擎（不挡首屏）', () => {
  assert.match(HOME, /this\.schedulePrewarm\(context\);/);
  assert.match(HOME, /\}, 1200\);/);
  // v0.55.0: prewarm must wait for ensureResourcesAsync (stale SPIR-V after upgrade otherwise);
  // the old direct `prewarmEngine(filesDir/spk)` call was the bug, see homeImportFixes.test.mjs.
  assert.match(HOME, /await ensureResourcesAsync\(context\)/);
  assert.match(HOME, /await prewarmEngine\(report\.dir\)/);
});
ok('prepareImageAsync 只把解码换成 Promise 版 createPixelMap', () => {
  assert.match(IMG, /await source\.createPixelMap\(\{ desiredPixelFormat: image\.PixelMapFormat\.RGBA_8888 \}\)/);
  assert.match(IMG, /export async function prepareImageAsync\(/);
  // 产物必须与同步版同一套后处理，否则两条路会悄悄分叉
  const sync = IMG.slice(IMG.indexOf('export function prepareImage('), IMG.indexOf('export async function prepareImageAsync('));
  assert.match(sync, /fitLongEdge\(pixelMap, maxLongEdge\);/);
  assert.match(sync, /return readOut\(pixelMap, sourcePixels, maxPixels, downscaled\);/);
});

console.log('\n4. 死代码删除（B10/B11）与两条「等时间」的闸门');
ok('S2Editor 里那几个死 builder / 只写不读的字段都删干净了', () => {
  for (const gone of ['histoStrip()', 'compareButton()', 'this.dragBase', 'this.histoCtx', 'HISTO_STRIP_H']) {
    assert.equal(ED.includes(gone), false, `${gone} 又回来了`);
  }
});
ok('直方图只在 sheet 打开时重画（没有第二块看不见的画布）', () => {
  const m = ED.slice(ED.indexOf('onHistoChanged(): void {'));
  assert.match(m, /if \(this\.histoOpen\) \{/);
});
ok('胶片卡预览闸门改成首帧触发 + 1.5 s 兜底', () => {
  assert.match(ED, /private kickFilmPreview\(\): void \{/);
  assert.match(ED, /this\.kickFilmPreview\(\);/);
  assert.match(ED, /\}, 1500\);/);
});
ok('history.json 改成防抖写 + 离场 flush', () => {
  assert.match(HIST, /export const HISTORY_PERSIST_MS = 600;/);
  assert.match(HIST, /flush\(\): void \{/);
  assert.match(VM, /private flushHistory\(\): void \{\s*this\.history\.flush\(\);/);
  assert.match(VM, /this\.persistRecipeNow\(\);/);
  const close = VM.slice(VM.indexOf('async closeSession(): Promise<void> {'));
  assert.match(close, /this\.flushHistory\(\);/);
});
ok('配方列表改走 listAsync（两个入口都换了）', () => {
  assert.match(SHEET, /await presetService\(\)\.listAsync\(this\.ctx\(\)\)/);
  assert.match(PRESET_VIEW, /await presetService\(\)\.listAsync\(context\)/);
});
ok('B5 冷渲染先出 800 快帧，再恢复 1600 正式档', () => {
  assert.match(VM, /const QUICK_EDGE = 800;/);
  assert.match(VM, /private quickFramePending: boolean = true;/);
  // 新会话必须重新允许快帧，否则第二次开图就没有首帧了。
  const open = VM.slice(VM.indexOf('private async openNegative(job: number)'));
  assert.match(open.slice(0, open.indexOf('\n  private async ', 10)),
    /this\.quickFramePending = true;/);
  // 只在本会话第一次冷渲染时插一次，重印/调色快路径不受影响。
  assert.match(VM, /if \(!useReprint && this\.quickFramePending\) \{/);
  // 快帧本身要吞错误（纯优化），但 finally 必须把长边调回 1600。
  const quick = VM.slice(VM.indexOf('private async tryQuickFrame(job: number)'));
  const body = quick.slice(0, quick.indexOf('private async renderLive'));
  assert.match(body, /\} catch \(error\) \{/);
  assert.match(body, /\} finally \{/);
  assert.match(body, /preview_long_edge.:\$\{LIVE_EDGE\}/);
  assert.match(body, /preview_long_edge.:\$\{QUICK_EDGE\}/);
});
ok('B5 快帧不污染内存泄漏基线', () => {
  assert.match(VM, /private memBaseEdge: number = 0;/);
  // 基线跟着长边上移：1600 正式帧重取基线，晚到的 800 报告被丢弃。
  const rec = VM.slice(VM.indexOf('private recordMemory(bytes: number, edge: number)'));
  const recBody = rec.slice(0, rec.indexOf('\n  /**', 10));
  assert.match(recBody, /if \(edge > 0 && edge < this\.memBaseEdge\) return;/);
  assert.match(recBody, /if \(this\.memBaselineBytes === 0 \|\| edge > this\.memBaseEdge\) \{/);
  assert.match(recBody, /this\.memBaseEdge = edge;/);
  // 出片时把帧长边带进统计，否则分不清快帧和正式帧。
  assert.match(VM, /this\.trackMemory\(width > height \? width : height\);/);
  // 新会话重置时也要清零，否则第二次开图沿用上一张的基线。
  assert.match(VM, /this\.memBaseEdge = 0;/);
});

console.log(`\n${fails.length === 0 ? 'PASS' : 'FAIL'} ${pass}/${pass + fails.length}`);
if (fails.length > 0) {
  console.log('未通过：\n  - ' + fails.join('\n  - '));
  process.exit(1);
}
console.log('ALL OK (v0.54.1 structure)');
