// 做什么：v0.59.32「系统返回键先关编辑器页内浮层」的源码接线门禁。
// 为什么：浮层一旦回归成「返回键直接退出编辑器」，用户会丢掉未保存的编辑视图；
//         而分支顺序写反（先关底部背印、后关压在它上面的说明弹框）同样违反 z 序直觉。
// 方法：读 S2Editor.ets 源码，用花括号配对截出 onBackPress() 函数体（跳过字符串 / 注释里的括号），
//       再逐分支断言「标志出现 → 置 false → return true → 位于末尾 leaveEditor() 之前」。
// 用法：run.sh 里 `node --experimental-strip-types --no-warnings editorBackKeys.test.mjs`。
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '../../..');
const PAGE = join(ROOT, 'app/entry/src/main/ets/pages/S2Editor.ets');

let pass = 0;
const fails = [];
function ok(name, fn) {
  try { fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { fails.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
}

/**
 * 从 `signature` 的起始位置起，找到函数体的第一个 `{`，再按花括号配对截出整段函数体（含外层大括号）。
 * 跳过行注释、块注释、单/双引号字符串与模板字符串，避免注释里的 `}` 提前结束。
 * 找不到 / 不配对时抛错，调用方的 ok() 会把它记为 FAIL。
 */
function functionBody(src, signature) {
  const start = src.indexOf(signature);
  assert.ok(start >= 0, `找不到函数签名：${signature}`);
  // 从签名起点找：签名本身可能以 `{` 结尾（本文件就是），从末尾再找会跳过函数体开括号。
  let i = src.indexOf('{', start);
  assert.ok(i >= 0, `${signature} 后面没有函数体`);
  const bodyStart = i;
  let depth = 0;
  let mode = 'code';
  for (; i < src.length; i++) {
    const c = src[i];
    const next = src[i + 1];
    if (mode === 'code') {
      if (c === '/' && next === '/') { mode = 'line'; i++; continue; }
      if (c === '/' && next === '*') { mode = 'block'; i++; continue; }
      if (c === "'") { mode = 'single'; continue; }
      if (c === '"') { mode = 'double'; continue; }
      if (c === '`') { mode = 'template'; continue; }
      if (c === '{') depth++;
      else if (c === '}') {
        depth--;
        if (depth === 0) return src.slice(bodyStart, i + 1);
      }
      continue;
    }
    if (mode === 'line') {
      if (c === '\n') mode = 'code';
      continue;
    }
    if (mode === 'block') {
      if (c === '*' && next === '/') { mode = 'code'; i++; }
      continue;
    }
    // 字符串 / 模板：处理转义；单双引号到对应引号结束，模板到反引号结束。
    if (c === '\\') { i++; continue; }
    if (mode === 'single' && c === "'") mode = 'code';
    else if (mode === 'double' && c === '"') mode = 'code';
    else if (mode === 'template' && c === '`') mode = 'code';
  }
  throw new Error(`${signature} 的花括号不配对`);
}

/** 截出 `if (this.flag) { ... }` 这一分支（从 if 起、到配对的大括号结束）。 */
function branchBody(fnBody, flag) {
  const marker = `if (this.${flag}) {`;
  const start = fnBody.indexOf(marker);
  assert.ok(start >= 0, `onBackPress() 里没有 ${marker}`);
  let depth = 0;
  for (let i = fnBody.indexOf('{', start); i < fnBody.length; i++) {
    if (fnBody[i] === '{') depth++;
    else if (fnBody[i] === '}') {
      depth--;
      if (depth === 0) return fnBody.slice(start, i + 1);
    }
  }
  throw new Error(`${marker} 的花括号不配对`);
}

const SRC = readFileSync(PAGE, 'utf8').replace(/\r\n/g, '\n');
const BODY = functionBody(SRC, 'onBackPress(): boolean {');

// build() 里的挂载顺序 = z 序：配方库最后挂（最上），材料详情次之，背印最先挂（最下）；
// 说明 / 直方图是 bindSheet，压在页内三个自绘浮层之上（说明弹框还要能压在背印之上）。
const ORDER = ['helpOpen', 'histoOpen', 'presetOpen', 'materialOpen', 'imprintOpen'];
const FADED = new Set(['presetOpen', 'materialOpen', 'imprintOpen']);

console.log('\n1. onBackPress() 能截出且不改导出/全屏既有逻辑');
ok('花括号配对截出非空函数体', () => {
  assert.ok(BODY.startsWith('{') && BODY.endsWith('}'), '函数体首尾不是大括号');
  assert.ok(BODY.length > 600, `函数体只有 ${BODY.length} 字符，疑似截断`);
});
ok('exportMenu 分支仍在浮层分支之前', () => {
  const menu = BODY.indexOf('if (this.exportMenu) {');
  const first = BODY.indexOf(`if (this.${ORDER[0]}) {`);
  assert.ok(menu >= 0, '找不到 exportMenu 分支');
  assert.ok(first > menu, '浮层分支跑到了 exportMenu 之前');
});

console.log('\n2. 五个页内浮层各有一个「置 false + return true」分支');
for (const flag of ORDER) {
  ok(`${flag}：分支置 false 并拦截返回键`, () => {
    const block = branchBody(BODY, flag);
    const assign = new RegExp(`this\\.${flag}\\s*=\\s*false\\s*;`);
    assert.match(block, assign, `${flag} 分支没有置 false`);
    assert.match(block, /return\s+true\s*;/, `${flag} 分支没有 return true`);
  });
}

console.log('\n3. 关闭写法镜像各自遮罩 / onClose 的现有路径');
for (const flag of FADED) {
  ok(`${flag}：经 fadeLayer() 关闭（与遮罩 onClick / onClose 一致）`, () => {
    const block = branchBody(BODY, flag);
    assert.ok(block.includes('this.fadeLayer(() => {'), `${flag} 没走 fadeLayer，关闭侧会瞬变`);
  });
}
for (const flag of ['helpOpen', 'histoOpen']) {
  ok(`${flag}：bindSheet 用裸赋值（与 onDisappear 一致）`, () => {
    const block = branchBody(BODY, flag);
    assert.ok(!block.includes('fadeLayer'), `${flag} 是 bindSheet，不应再包 fadeLayer`);
  });
}

console.log('\n4. 顺序与落点：z 序从上到下，且都在末尾 leaveEditor() 之前');
ok('分支顺序 = help → histo → preset → material → imprint', () => {
  const idx = ORDER.map((flag) => BODY.indexOf(`if (this.${flag}) {`));
  for (let i = 1; i < idx.length; i++) {
    assert.ok(idx[i] > idx[i - 1],
      `${ORDER[i]} 分支不在 ${ORDER[i - 1]} 之后（idx ${idx[i]} vs ${idx[i - 1]}）`);
  }
});
ok('五个浮层分支都在无条件 leaveEditor() 之前', () => {
  const leave = BODY.lastIndexOf('this.leaveEditor();');
  assert.ok(leave > 0, '找不到末尾的 leaveEditor()');
  for (const flag of ORDER) {
    const at = BODY.indexOf(`if (this.${flag}) {`);
    assert.ok(at >= 0 && at < leave, `${flag} 分支在 leaveEditor() 之后，返回键会先退出编辑器`);
  }
});

console.log(`\n结果：${pass} 项通过，${fails.length} 项失败`);
if (fails.length > 0) process.exit(1);
