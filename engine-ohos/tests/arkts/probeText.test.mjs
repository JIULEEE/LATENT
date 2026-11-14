// 做什么：卡片 #5「诊断页复制全部拿不到探针失败原因」回归门禁。
// 为什么：fullText() 原来没有自检段，FAIL 原因粘不出去。这里盯两件事：
//         ① probeSection 纯函数把 FAIL 行与错误原文原样带出；② DiagnosticsPage.fullText 真的调用它。
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '../../..');
const P = await import(pathToFileURL(join(HERE, '.build', 'probeText.ts')).href);
const PAGE = readFileSync(join(ROOT, 'app/entry/src/main/ets/pages/DiagnosticsPage.ets'), 'utf8');

let pass = 0;
const fails = [];
function ok(name, fn) {
  try { fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { fails.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
}

const rows = Array.from({ length: 14 }, (_, i) => `PASS · step${i + 1} · ok`);
rows[6] = 'FAIL · spk_open · VkResult -4 (VK_ERROR_DEVICE_LOST) at dispatch film_grain';

ok('FAIL 行与错误原文原样出现在复制文本里', () => {
  const text = P.probeSection(rows, '13/14 通过', '', false).join('\n');
  assert.ok(text.includes('--- 自检 ---'));
  assert.ok(text.includes('stage 7  FAIL · spk_open · VkResult -4 (VK_ERROR_DEVICE_LOST) at dispatch film_grain'));
  assert.ok(text.includes('13/14 通过'));
});
ok('14 行全部输出，编号 1..14', () => {
  const lines = P.probeSection(rows, '', '', false).filter((l) => l.startsWith('stage '));
  assert.equal(lines.length, 14);
  assert.ok(lines[0].startsWith('stage 1  '));
  assert.ok(lines[13].startsWith('stage 14  '));
});
ok('链路级异常（probeError）原文带出', () => {
  const text = P.probeSection(['FAIL · engine_init · x'], '', 'TypeError: cannot read token of undefined', false).join('\n');
  assert.ok(text.includes('自检链路异常：TypeError: cannot read token of undefined'));
});
ok('只有链路异常、没有逐项结果时也输出异常', () => {
  const text = P.probeSection([], '', 'boom', false).join('\n');
  assert.ok(text.includes('自检链路异常：boom'));
  assert.ok(!text.includes('未运行'));
});
ok('没跑过 → 明确写「未运行」', () => {
  assert.deepEqual(P.probeSection([], '', '', false), ['--- 自检 ---', '未运行']);
});
ok('运行中复制 → 标注结果不完整', () => {
  const text = P.probeSection(['… 运行中'], '', '', true).join('\n');
  assert.ok(text.includes('运行中（结果不完整）'));
});
ok('DiagnosticsPage.fullText 调用 probeSection 并传入四个探针状态', () => {
  const start = PAGE.indexOf('private fullText(): string {');
  const end = PAGE.indexOf('private async copyAll()', start);
  assert.ok(start > 0 && end > start, '找不到 fullText');
  const body = PAGE.slice(start, end);
  assert.ok(body.includes('probeSection(this.probeRows, this.probeSummary, this.probeError, this.probeRunning)'));
});
ok('copyAll 仍复制 fullText()', () => {
  const start = PAGE.indexOf('private async copyAll()');
  assert.ok(PAGE.slice(start, start + 400).includes('this.fullText()'));
});

const total = pass + fails.length;
console.log(`\nPASS ${pass}/${total}`);
if (fails.length > 0) { console.log(`FAILED: ${fails.join(', ')}`); process.exit(1); }
console.log('ALL OK (probeText / #5)');
