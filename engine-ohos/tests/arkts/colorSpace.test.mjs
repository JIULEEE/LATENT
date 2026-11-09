// colorSpace.ets 的离线回归：名字必须与引擎逐字一致，否则整次渲染失败。
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { pathToFileURL, fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '..', '..', '..');
const {
  INPUT_SPACES, DEFAULT_INPUT_SPACE, OUTPUT_COLOR_SPACE,
  isSupportedSpace, normalizeSpace, spaceLabel, spaceNote, nextSpace, isWideSpace
} = await import(pathToFileURL(join(HERE, '.build', 'colorSpace.ts')).href);

let n = 0;
let fail = 0;
function ok(cond, label) {
  n += 1;
  if (!cond) { fail += 1; console.log('  FAIL', label); }
}
function eq(actual, expected, label) {
  n += 1;
  if (actual !== expected) {
    fail += 1;
    console.log(`  FAIL ${label}: got ${JSON.stringify(actual)} want ${JSON.stringify(expected)}`);
  }
}

// ---- 1. 名字必须出现在引擎源码里（引擎按名查 blob，查不到就报错）----
const colourCpp = readFileSync(
  join(ROOT, 'engine-ohos', 'upstream', 'engine', 'src', 'core', 'colour.cpp'), 'utf8');
for (const option of INPUT_SPACES) {
  ok(colourCpp.includes(`"${option.id}"`), `引擎认识 "${option.id}"`);
}

// 反面：先确认这个断言真的有牙（编一个不存在的名字必须被判假）
ok(!colourCpp.includes('"Not A Colour Space"'), '不存在的名字不会被误判');

// ---- 2. 默认与输出 ----
eq(DEFAULT_INPUT_SPACE, 'sRGB', '默认 sRGB');
eq(OUTPUT_COLOR_SPACE, 'sRGB', '输出固定 sRGB');
ok(isSupportedSpace(DEFAULT_INPUT_SPACE), '默认值合法');

// ---- 3. 收敛：任何脏值都不能透传给引擎 ----
eq(normalizeSpace(undefined), 'sRGB', 'undefined');
eq(normalizeSpace(null), 'sRGB', 'null');
eq(normalizeSpace(''), 'sRGB', '空串');
eq(normalizeSpace('   '), 'sRGB', '纯空格');
eq(normalizeSpace('srgb'), 'sRGB', '小写不认（引擎区分大小写）');
eq(normalizeSpace('Display-P3'), 'sRGB', '连字符不认');
eq(normalizeSpace('  Display P3  '), 'Display P3', '两端空格被 trim');
eq(normalizeSpace('Display P3'), 'Display P3', 'P3 合法');
eq(normalizeSpace('Adobe RGB (1998)'), 'Adobe RGB (1998)', 'Adobe 含括号与年份');
eq(normalizeSpace('ProPhoto RGB'), 'ProPhoto RGB', 'ProPhoto 合法');

// ---- 4. 展示名与说明 ----
eq(spaceLabel('Display P3'), 'Display P3', 'P3 标签');
eq(spaceLabel('Adobe RGB (1998)'), 'Adobe RGB', 'Adobe 标签更短');
eq(spaceLabel('nonsense'), 'sRGB', '未知值标签回落');
ok(spaceNote('Display P3').indexOf('iPhone') >= 0, 'P3 说明提到 iPhone');
ok(spaceNote('nonsense').length > 0, '未知值说明非空');

// ---- 5. 循环切换：4 个选项能转一圈回到原点，且不跳过任何一项 ----
let cur = DEFAULT_INPUT_SPACE;
const seen = [cur];
for (let i = 0; i < INPUT_SPACES.length - 1; i++) {
  cur = nextSpace(cur);
  seen.push(cur);
}
eq(seen.length, INPUT_SPACES.length, '一圈项数');
eq(new Set(seen).size, INPUT_SPACES.length, '一圈无重复');
eq(nextSpace(cur), DEFAULT_INPUT_SPACE, '一圈回到起点');
// 语义：先收敛到 sRGB（设置页显示的就是 sRGB），再往后切一格 = Display P3。
eq(nextSpace('nonsense'), 'Display P3', '未知值先收敛再前进');

// ---- 6. 宽色域标记（文案用）----
ok(!isWideSpace('sRGB'), 'sRGB 非宽色域');
ok(isWideSpace('Display P3'), 'P3 是宽色域');
ok(isWideSpace('Adobe RGB (1998)'), 'Adobe 是宽色域');
ok(isWideSpace('ProPhoto RGB'), 'ProPhoto 是宽色域');

// ---- 7. id 唯一 ----
eq(new Set(INPUT_SPACES.map((o) => o.id)).size, INPUT_SPACES.length, 'id 不重复');

if (fail > 0) {
  console.log(`colorSpace: ${n - fail}/${n} 通过，${fail} 失败`);
  process.exit(1);
}
console.log(`colorSpace: ${n}/${n} 通过`);
