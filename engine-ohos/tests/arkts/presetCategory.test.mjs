// 做什么：`model/presetCategory.ets` 的题材分类契约。
// 为什么：官方 33 条必须按 id 显式映射（名字里不一定带题材），错一条就是卡片跑到别的分类；
//         「我的配方」靠名称兜底，优先级错会让人像/夜景/街拍互相抢。
// 用法：由 run.sh 拷成 .build/presetCategory.ts 后 `node presetCategory.test.mjs`。
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '../../..');
const P = await import(pathToFileURL(join(HERE, '.build', 'presetCategory.ts')).href);

let pass = 0;
const fails = [];
function ok(name, fn) {
  try { fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { fails.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
}

// 与 `model/presetCategory.ets#OFFICIAL_CATEGORY` 逐条一致（33 条，顺序按题材）。
const EXPECTED = {
  '人像': [
    'official_portra_portrait', 'official_pro400h_airy', 'official_tmax_studio',
    'official_portra160_soft', 'official_portrait_golden_hour', 'official_portrait_studio_clean',
    'official_portrait_neon_night', 'official_portrait_bw_soft', 'official_portrait_cool_white',
    'official_portrait_cream_cool', 'official_portrait_porcelain', 'official_portrait_blue_cool'
  ],
  '风景': [
    'official_ektar_landscape', 'official_velvia_vivid', 'official_xpan_cinema',
    'official_acros_red', 'official_landscape_mist', 'official_landscape_coast_dusk',
    'official_landscape_forest_light'
  ],
  '建筑': ['official_architecture_white_blue', 'official_architecture_warm_brick'],
  '静物': ['official_stilllife_window'],
  '日常': [
    'official_gold_daily', 'official_half_frame_retro', 'official_daily_cafe',
    'official_daily_home_window', 'official_daily_commute', 'official_daily_rainy_walk'
  ],
  '街拍': ['official_trix_street', 'official_vision3_500t'],
  '夜景': ['official_800t_night', 'official_hp5_night'],
  '其他': ['official_kodachrome_memory']
};

console.log('\n1. PRESET_CATEGORIES 八项且顺序固定');
ok('八项逐字一致', () => assert.deepEqual(P.PRESET_CATEGORIES,
  ['人像', '风景', '建筑', '静物', '日常', '街拍', '夜景', '其他']));
ok('无重复', () => assert.equal(new Set(P.PRESET_CATEGORIES).size, 8));

console.log('\n2. 官方 33 条 id → 题材逐条一致');
let officialCount = 0;
for (const category of P.PRESET_CATEGORIES) {
  const ids = EXPECTED[category];
  for (const id of ids) {
    officialCount++;
    // 故意传空名字：证明官方分类只认 id，不靠名称猜。
    ok(`${id} → ${category}`, () => assert.equal(P.presetCategoryOf(id, ''), category));
  }
}
ok('映射总数 = 33', () => assert.equal(officialCount, 33));

console.log('\n3. 与随包 official.json 的 id 集合完全一致');
const raw = JSON.parse(readFileSync(
  join(ROOT, 'app/entry/src/main/resources/rawfile/presets/official.json'), 'utf8'));
const expectedIds = Object.values(EXPECTED).flat();
ok('数据 33 条', () => assert.equal(raw.length, 33));
ok('代码映射覆盖每一条 json', () => {
  for (const preset of raw) {
    assert.ok(expectedIds.includes(preset.id), `json 里的 ${preset.id} 没写进映射`);
  }
});
ok('映射里没有 json 之外的 id', () => {
  const jsonIds = raw.map((p) => p.id);
  for (const id of expectedIds) {
    assert.ok(jsonIds.includes(id), `映射里的 ${id} 不在 official.json`);
  }
});
ok('用 json 真实 id + 真实 name 调用仍与表一致', () => {
  for (const preset of raw) {
    const category = Object.keys(EXPECTED).find((c) => EXPECTED[c].includes(preset.id));
    assert.equal(P.presetCategoryOf(preset.id, preset.name), category,
      `${preset.id} / ${preset.name}`);
  }
});

console.log('\n4. 「我的配方」名称兜底（含英文大小写）');
const cases = [
  ['街头夜拍', '街拍', '街拍优先于夜'],
  ['夜景街头', '街拍', 'street 关键词优先级最高'],
  ['NIGHT STREET', '街拍', '英文大写 street'],
  ['霓虹夜景', '夜景', '夜景'],
  ['夜行列车', '夜景', '夜行'],
  ['夜市', '夜景', '单字「夜」'],
  ['夜景人像', '夜景', '夜景优先于人像'],
  ['Portrait Practice', '人像', '英文 portrait 不区分大小写'],
  ['PORTRAIT', '人像', '全大写'],
  ['亲友肖像', '人像', '肖像'],
  ['肤色调', '人像', '肤'],
  ['山间晨雾', '风景', '山 / 雾'],
  ['Forest Light', '其他', '关键词表没有 forest（只有 landscape），按规则落其他'],
  ['Landscape Study', '风景', 'landscape'],
  ['黄昏的海', '风景', '黄昏 / 海'],
  ['ARCHITECTURE', '建筑', '英文 architecture 大写'],
  ['老楼', '建筑', '楼'],
  ['墙边', '建筑', '墙'],
  ['Still Life', '静物', '英文 still'],
  ['咖啡与书', '静物', '咖啡 / 书'],
  ['桌面', '静物', '桌'],
  ['居家生活', '日常', '居家 / 生活'],
  ['通勤随手拍', '日常', '通勤'],
  ['日常', '日常', '日常'],
  ['', '其他', '空名'],
  ['Untitled', '其他', '无关键词'],
  ['half frame', '其他', '无关键词']
];
for (const [name, want, why] of cases) {
  ok(`${JSON.stringify(name)} → ${want}（${why}）`, () =>
    assert.equal(P.presetCategoryOf('my_preset_id', name), want));
}

console.log('\n5. 空/未知 id 不误判为官方');
ok('空 id + 空名 → 其他', () => assert.equal(P.presetCategoryOf('', ''), '其他'));
ok('official_ 前缀但不在映射 → 仍按名称兜底', () =>
  assert.equal(P.presetCategoryOf('official_unknown', '街头'), '街拍'));
ok('大小写不同的官方 id 不命中映射（id 精确匹配）', () =>
  assert.equal(P.presetCategoryOf('OFFICIAL_PORTRA_PORTRAIT', ''), '其他'));

console.log(`\n结果：${pass} 项通过，${fails.length} 项失败`);
if (fails.length > 0) process.exit(1);
