// 做什么：v0.55.0 诊断页「环境块永远读取中」修复的回归门禁。
// 为什么：根因是 ArkUI V2 下**带参数的 @Builder 不会因实参依赖的 @Local 变化而重建**
//         （异步 refresh 落值晚于首帧，readout 行冻在「读取中…」）。另外任何一步异步不返回
//         也不能让 refresh 永远不复位 refreshing。这里既测纯逻辑（超时 / 失败 / 被超车），
//         也读源码盯真实接线（AGENTS §4：单测只测抽出来的纯函数会漏掉接线）。
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '../../..');
const ETS = join(ROOT, 'app/entry/src/main/ets');
const G = await import(pathToFileURL(join(HERE, '.build/asyncGuard.ts')).href);
const DIAG = readFileSync(join(ETS, 'pages/DiagnosticsPage.ets'), 'utf8');
const RES = readFileSync(join(ETS, 'services/resourceService.ets'), 'utf8');

let pass = 0;
const fails = [];
async function ok(name, fn) {
  try { await fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { fails.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
}
const okSync = (name, fn) => {
  try { fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { fails.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
};

// 模拟页面 refresh() 的收口逻辑：同一条 finally 路径，状态用纯函数判定。
async function simulateRefresh(seq, currentSeq, opts) {
  const state = { refreshing: true, statusNull: true, failed: '', spvTotal: -1, spvError: '' };
  try {
    try {
      if (opts.statusError) throw new Error(opts.statusError);
      state.statusNull = false;
      state.failed = '';
    } catch (e) {
      state.failed = e.message;
    }
    if (opts.spvError) { state.spvError = opts.spvError; state.spvTotal = 0; }
    else { state.spvTotal = 45; }
  } finally {
    if (G.ownRefresh(seq, currentSeq)) state.refreshing = false;
  }
  return {
    refreshing: state.refreshing,
    status: G.statusNote(state.statusNull, state.refreshing, state.failed, opts.ok === true, ''),
    spv: G.spvCountNote(state.spvError, state.spvTotal),
    spvTotal: state.spvTotal
  };
}

// ---- withTimeout：不返回的 Promise 必须落失败，成功后必须清掉定时器 ----
await ok('withTimeout: 永不返回 → 按失败返回，文案带原因', async () => {
  const never = new Promise(() => {});
  await assert.rejects(G.withTimeout(never, 20, 'engineStatus 超时'), /engineStatus 超时/);
});

await ok('withTimeout: 正常值原样透传', async () => {
  const value = await G.withTimeout(Promise.resolve('ok'), 1000, '不该超时');
  assert.equal(value, 'ok');
});

await ok('withTimeout: 底层失败原样透传', async () => {
  await assert.rejects(G.withTimeout(Promise.reject(new Error('boom')), 1000, '不该超时'), /boom/);
});

// ---- 超时/失败必须退出加载态，并显示「读取失败：…」 ----
await ok('engineStatus 超时 → refreshing 复位 + 状态行显示读取失败', async () => {
  const r = await simulateRefresh(1, 1, { statusError: 'engineStatus 超时' });
  assert.equal(r.refreshing, false);
  assert.match(r.status, /^读取失败：engineStatus 超时$/);
  assert.ok(!r.status.includes('读取中'), r.status);
});

await ok('listFile 超时 → spv 行显示读取失败，不再是读取中', async () => {
  const r = await simulateRefresh(1, 1, { spvError: 'listFile 超时' });
  assert.equal(r.refreshing, false);
  assert.match(r.spv, /^读取失败：listFile 超时$/);
  assert.ok(!r.spv.includes('读取中'), r.spv);
});

await ok('spv 未数完才是读取中；数完给个数', () => {
  assert.equal(G.spvCountNote('', -1), '读取中…');
  assert.match(G.spvCountNote('', 45), /^45 个/);
});

await ok('状态行：成功 / 未初始化 / 失败档位', () => {
  assert.equal(G.statusNote(false, false, '', true, ''), '正常');
  assert.equal(G.statusNote(true, false, '', false, ''), '未初始化');
  assert.equal(G.statusNote(false, false, '', false, 'create'), '失败 · create');
  assert.equal(G.statusNote(true, true, '', false, ''), '读取中…');
  assert.match(G.statusNote(true, false, 'engineStatus 超时', false, ''), /^读取失败：/);
});

// ---- 被后一次刷新超车：旧那次的 finally 不得清掉新一次的加载态 ----
await ok('被超车的那次不复位 refreshing，最新一次退出后不残留加载态', async () => {
  assert.equal(G.ownRefresh(1, 2), false);
  assert.equal(G.ownRefresh(2, 2), true);
  const older = await simulateRefresh(1, 2, {});
  assert.equal(older.refreshing, true, '旧那次不能清掉新一次的加载态');
  const newer = await simulateRefresh(2, 2, { ok: true });
  assert.equal(newer.refreshing, false, '最新一次退出后必须复位');
  assert.equal(newer.status, '正常');
});

// ---- 源码接线：根因修复 + 兜底不能只写在单测里 ----
okSync('页面不再用带参数的 @Builder readout/reason 渲染动态值', () => {
  assert.ok(!/@Builder\s*\n\s*readout\(/.test(DIAG), '仍存在 @Builder readout(label, value)');
  assert.ok(!/@Builder\s*\n\s*reason\(/.test(DIAG), '仍存在 @Builder reason(text)');
  assert.match(DIAG, /struct DiagRow/);
  assert.match(DIAG, /struct DiagReason/);
  assert.match(DIAG, /@Param label: string/);
  assert.match(DIAG, /@Param value: string/);
});

okSync('refresh() 的 finally 只在仍属最新一次时复位 refreshing', () => {
  assert.match(DIAG, /finally\s*\{[\s\S]{0,400}?ownRefresh\(seq, this\.refreshSeq\)[\s\S]{0,200}?this\.refreshing = false/);
});

okSync('每一步异步都有一次性超时，失败落 spvError（读取失败）', () => {
  assert.match(DIAG, /withTimeout<InitReport>\(engineStatusAsync\(\)/);
  assert.match(DIAG, /withTimeout<MemoryReport>\(memoryReportAsync\(\)/);
  assert.match(DIAG, /withTimeout\(ensureResourcesAsync\(context\)/);
  assert.match(DIAG, /withTimeout<string\[\]>\(fs\.listFile\(dir\)/);
  assert.match(DIAG, /this\.spvError = error instanceof Error \? error\.message/);
});

okSync('ensureResourcesAsync 单飞带超时，超时释放并记录；旧那趟按代次退出', () => {
  assert.match(RES, /withTimeout\(deployAsync\(context\), DEPLOY_TIMEOUT_MS/);
  assert.match(RES, /asyncDeployGen/);
  assert.match(RES, /const superseded = \(\): boolean => syncDeployCount !== syncGen \|\| asyncDeployGen !== generation;/);
});

okSync('诊断页 / 引擎服务里没有遗留 DIAGPROBE 探针', () => {
  const ENGINE = readFileSync(join(ETS, 'services/engineService.ets'), 'utf8');
  assert.ok(!/DIAGPROBE/.test(DIAG));
  assert.ok(!/DIAGPROBE/.test(ENGINE));
});

console.log(`\ndiagRefresh: ${pass} passed, ${fails.length} failed`);
if (fails.length > 0) {
  console.log('failed: ' + fails.join(' | '));
  process.exit(1);
}
