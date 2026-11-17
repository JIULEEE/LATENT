// 做什么：关于页「版本更新记录」的数据契约与源码接线门禁。
// 为什么：更新记录是给用户看的文案，最容易混进内部函数名 / 文件名，或者版本顺序写反；
//         另外 main_pages.json 漏注册时页面能编译但跳转会失败。
// 用法：由 run.sh 拷成 .build/changelog.ts 后 `node changelog.test.mjs`。
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '../../..');
const ETS = join(ROOT, 'app/entry/src/main/ets');
const { RELEASE_NOTES } = await import(pathToFileURL(join(HERE, '.build/changelog.ts')).href);
const PAGES_JSON = readFileSync(join(ROOT, 'app/entry/src/main/resources/base/profile/main_pages.json'), 'utf8');
const ABOUT = readFileSync(join(ETS, 'pages/AboutPage.ets'), 'utf8');
const PAGE = readFileSync(join(ETS, 'pages/VersionLogPage.ets'), 'utf8');
const MODEL = readFileSync(join(ETS, 'model/changelog.ets'), 'utf8');
const APP_JSON = JSON.parse(readFileSync(join(ROOT, 'app/AppScope/app.json5'), 'utf8'));
const CURRENT_VERSION = APP_JSON.app.versionName;

let passed = 0;
const fails = [];
function ok(name, fn) {
  try { fn(); passed++; console.log(`  ok   ${name}`); }
  catch (e) { fails.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
}

function parse(v) {
  return v.split('.').map((n) => Number.parseInt(n, 10));
}
function isNewer(a, b) {
  const x = parse(a);
  const y = parse(b);
  for (let i = 0; i < Math.max(x.length, y.length); i++) {
    const l = x[i] ?? 0;
    const r = y[i] ?? 0;
    if (l !== r) return l > r;
  }
  return false;
}
const charLen = (s) => Array.from(s).length;

console.log('1. 条数与版本顺序');
ok('RELEASE_NOTES 至少 5 条', () => assert.ok(RELEASE_NOTES.length >= 5));
ok('版本号严格从新到旧', () => {
  for (let i = 1; i < RELEASE_NOTES.length; i++) {
    assert.ok(isNewer(RELEASE_NOTES[i - 1].version, RELEASE_NOTES[i].version),
      `${RELEASE_NOTES[i - 1].version} 应新于 ${RELEASE_NOTES[i].version}`);
  }
});
ok('覆盖 0.56 / 0.55 / 0.54 / 0.53 / 0.52 五档', () => {
  const all = RELEASE_NOTES.map((n) => n.version).join(' ');
  for (const tier of ['0.56.', '0.55.', '0.54.', '0.53.', '0.52.']) {
    assert.ok(all.includes(tier), `缺 ${tier}x`);
  }
});

console.log('2. 当前版本标记');
ok('恰好一条 current: true', () => {
  assert.equal(RELEASE_NOTES.filter((n) => n.current === true).length, 1);
});
ok('current 是最新那条', () => {
  assert.equal(RELEASE_NOTES[0].current, true);
});
ok(`current 版本号为 ${CURRENT_VERSION}`, () => {
  assert.equal(RELEASE_NOTES[0].version, CURRENT_VERSION);
});
ok('日期格式为 YYYY-MM-DD', () => {
  for (const n of RELEASE_NOTES) assert.match(n.date, /^\d{4}-\d{2}-\d{2}$/, n.version);
});

console.log('3. 条目文案');
for (const note of RELEASE_NOTES) {
  ok(`${note.version} items 3–6 条`, () => {
    assert.ok(note.items.length >= 3 && note.items.length <= 6, `实际 ${note.items.length}`);
  });
  for (const item of note.items) {
    ok(`${note.version} 非空且 ≤40 字：${item}`, () => {
      assert.ok(item.trim().length > 0);
      assert.ok(charLen(item) <= 40, `实际 ${charLen(item)} 字`);
    });
    ok(`${note.version} 无内部符号：${item}`, () => {
      assert.ok(!item.includes('ets'), '含 ets');
      assert.ok(!item.includes('.ets'), '含 .ets');
      assert.ok(!item.includes('('), '含半角括号');
      assert.ok(!item.includes('gate bake'), '含 gate bake');
      assert.ok(!item.includes('regrade'), '含 regrade');
    });
  }
}

console.log('4. 源码接线');
ok('main_pages.json 已注册 pages/VersionLogPage', () => {
  assert.ok(PAGES_JSON.includes('"pages/VersionLogPage"'));
});
ok('AboutPage 有入口跳转', () => {
  assert.ok(ABOUT.includes("router.pushUrl({ url: 'pages/VersionLogPage' })"));
});
ok('AboutPage 入口行高 ≥44vp', () => {
  assert.ok(ABOUT.includes('.height(METRICS.touchMin)'));
});
ok('VersionLogPage 是 @Entry @ComponentV2', () => {
  assert.ok(PAGE.includes('@Entry'));
  assert.ok(PAGE.includes('@ComponentV2'));
});
ok('VersionLogPage 挂了 pageTransition', () => {
  assert.ok(PAGE.includes('pageTransition()'));
});
ok('VersionLogPage 走 glassTitleBar + cutoutShift', () => {
  assert.ok(PAGE.includes('glassTitleBar('));
  assert.ok(PAGE.includes('cutoutShift()'));
});
ok('默认全部收起：expandedVersion 初值为空串', () => {
  assert.ok(PAGE.includes("@Local expandedVersion: string = ''"));
});
ok('展开/收起用 animateTo 250ms + pageCurve', () => {
  assert.ok(PAGE.includes('animateTo({ duration: 250, curve: pageCurve() }'));
});
ok('手风琴：再点同一版收起，点其它版切换', () => {
  assert.ok(PAGE.includes("this.expandedVersion === version ? '' : version"));
});
ok('展开内容由 if (this.expandedVersion === ...) 直接渲染', () => {
  assert.ok(PAGE.includes('if (this.expandedVersion === note.version)'));
});
ok('展开指示有 chevron_down / chevron_right', () => {
  assert.ok(PAGE.includes('sys.symbol.chevron_down'));
  assert.ok(PAGE.includes('sys.symbol.chevron_right'));
});
ok('不用带参 @Builder 渲染展开内容', () => {
  assert.doesNotMatch(PAGE, /^\s*@Builder\b/m);
});
ok('展开动画只做透明度，无 translate / offset', () => {
  assert.ok(PAGE.includes('TransitionEffect.OPACITY.animation({ duration: 250, curve: pageCurve() })'));
  assert.ok(!PAGE.includes('translate'));
  assert.ok(!PAGE.includes('.offset('));
});
ok('VersionLogPage 无裸色值 / 字号 / 模糊 / 阴影', () => {
  assert.doesNotMatch(PAGE, /#[0-9A-Fa-f]{6}|rgba\(/);
  assert.doesNotMatch(PAGE, /\.fontSize\(\s*\d/);
  assert.doesNotMatch(PAGE, /\.borderRadius\(\s*\d/);
  assert.doesNotMatch(PAGE, /BlurStyle\./);
  assert.doesNotMatch(PAGE, /\.shadow\(/);
});
ok('model/changelog.ets 不 import 任何 UI / 系统能力', () => {
  assert.doesNotMatch(MODEL, /^\s*import\b/m);
});

console.log(`\n结果：${passed} 项通过，${fails.length} 项失败`);
if (fails.length > 0) process.exit(1);
