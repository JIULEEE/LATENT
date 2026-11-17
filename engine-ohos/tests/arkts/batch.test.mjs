// 做什么：批量导出的纯函数契约（文件名清洗 / 进度与阶段文案 / 结果文案）+ 批量套配方的 applyPlan 路径。
// 为什么：文件名非法会让 renameSync 静默失败；批量顺序套两个配方必须「后者覆盖前者、项目专属字段不动」。
// 跑法：node engine-ohos/tests/arkts/batch.test.mjs（自己生成 .build/*.ts，不依赖 run.sh 先跑过）
import assert from 'node:assert/strict';
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '../../..');
const SRC = join(ROOT, 'app/entry/src/main/ets/model');
const BUILD = join(HERE, '.build');
mkdirSync(BUILD, { recursive: true });

const FILES = [
  'batchMath',
  'preset',
  'printParams',
  'shootParams',
  'frameParams',
  'gradeParams',
  'perspectiveMath',
  'geometryParams',
  'localAdjust',
  'materials',
  'paramSpec'
];
for (const name of FILES) {
  let text = readFileSync(join(SRC, `${name}.ets`), 'utf8');
  text = text.replace(/from '\.\/([A-Za-z0-9_]+)'/g, "from './$1.ts'");
  text = text.replace(/^import \{ SliderSpec \}/m, 'import type { SliderSpec }');
  text = text.replace(/^import \{ FilmStock \}/m, 'import type { FilmStock }');
  writeFileSync(join(BUILD, `${name}.ts`), text);
}

const B = await import(pathToFileURL(join(BUILD, 'batchMath.ts')).href);
const P = await import(pathToFileURL(join(BUILD, 'preset.ts')).href);
const PR = await import(pathToFileURL(join(BUILD, 'printParams.ts')).href);
const SH = await import(pathToFileURL(join(BUILD, 'shootParams.ts')).href);
const FR = await import(pathToFileURL(join(BUILD, 'frameParams.ts')).href);
const G = await import(pathToFileURL(join(BUILD, 'gradeParams.ts')).href);
const GEO = await import(pathToFileURL(join(BUILD, 'geometryParams.ts')).href);
const MAT = await import(pathToFileURL(join(BUILD, 'materials.ts')).href);
const L = await import(pathToFileURL(join(BUILD, 'localAdjust.ts')).href);

let pass = 0;
const fails = [];
function ok(name, fn) {
  try {
    fn();
    pass++;
    console.log(`  ok   ${name}`);
  } catch (e) {
    fails.push(name);
    console.log(`  FAIL ${name}\n       ${e.message}`);
  }
}

function recipe() {
  return {
    filmId: MAT.DEFAULT_FILM_ID,
    paperId: MAT.DEFAULT_PAPER_ID,
    print: { ...PR.NEUTRAL_PRINT },
    shoot: { ...SH.NEUTRAL_SHOOT },
    frame: { ...FR.NEUTRAL_FRAME },
    grade: { ...G.NEUTRAL_GRADE },
    lgg: { ...G.NEUTRAL_LGG },
    curves: G.parseCurves(undefined),
    hsl: G.parseHsl(undefined),
    geometry: { ...GEO.NEUTRAL_GEOMETRY, crop: { ...GEO.NEUTRAL_GEOMETRY.crop } },
    localAdjust: { ...L.NEUTRAL_LOCAL_ADJUST },
    sourceWidth: 4000,
    sourceHeight: 3000,
    sourceBits: 16,
    createdAt: 1000,
    updatedAt: 2000
  };
}

function presetBody(filmId, paperId) {
  return {
    ...recipe(),
    schema: 1,
    filmId,
    paperId
  };
}

// ---- 文件名 / 文案 ---------------------------------------------------------
ok('sanitizeFileStem 去掉路径分隔符与非法字符', () => {
  assert.equal(B.sanitizeFileStem('a/b:c*?"<>|d'), 'a_b_c______d');
});

ok('sanitizeFileStem 压空白、去首尾点空格', () => {
  assert.equal(B.sanitizeFileStem('  ..潜影  第 1 张..  '), '潜影_第_1_张');
});

ok('sanitizeFileStem 空串退回未命名，超长截断 48', () => {
  assert.equal(B.sanitizeFileStem('   '), '未命名');
  assert.equal(B.sanitizeFileStem('x'.repeat(60)).length, 48);
});

ok('batchExportName 形如 <名>_<时间戳>.jpg，同毫秒不同名', () => {
  const a = B.batchExportName('潜影/01', 1700000000123);
  const b = B.batchExportName('潜影/01', 1700000000124);
  assert.match(a, /^潜影_01_\d{8}_\d{9}\.jpg$/);
  assert.notEqual(a, b);
});

ok('batchProgressText 从 0 开始并夹取到 total', () => {
  assert.equal(B.batchProgressText(0, 3), '1/3');
  assert.equal(B.batchProgressText(2, 3), '3/3');
  assert.equal(B.batchProgressText(9, 3), '3/3');
  assert.equal(B.batchProgressText(0, 0), '0/0');
});

ok('阶段文案与结果文案覆盖四种阶段', () => {
  assert.equal(B.batchPhaseLabel('apply'), '正在套用配方');
  assert.equal(B.batchPhaseLabel('prepare'), '正在解码原图');
  assert.equal(B.batchPhaseLabel('render'), '正在显影');
  assert.equal(B.batchPhaseLabel('export'), '正在导出');
  assert.equal(B.batchSummary(3, 0), '成功 3 张');
  assert.equal(B.batchSummary(3, 2), '成功 3 张 · 失败 2 张');
});

ok('取消语义：当前项跑完，剩余项跳过；最后一项期间取消不算取消', () => {
  assert.equal(B.batchShouldStop(false), false);
  assert.equal(B.batchShouldStop(true), true);
  assert.equal(B.batchCancelled(true, 2, 5), true);
  assert.equal(B.batchCancelled(true, 5, 5), false);
  assert.equal(B.batchCancelled(false, 2, 5), false);
});

// ---- 批量套配方（mergeBatchRecipe / applyPlan 顺序路径） ------------------
ok('批量合并保留项目几何/裁切与局部调整，不被配方覆盖', () => {
  const cur = recipe();
  cur.geometry.crop = { x: 0.123, y: 0.2, width: 0.5, height: 0.4 };
  cur.localAdjust = { ...cur.localAdjust, radial: { amount: 0.7 } };
  const preset = presetBody('kodak_portra_400', 'kodak_portra_endura');
  preset.geometry = { ...cur.geometry, crop: { x: 0.9, y: 0.9, width: 0.1, height: 0.1 } };
  preset.localAdjust = { ...cur.localAdjust, radial: { amount: -0.7 } };
  const merged = B.mergeBatchRecipe(cur, preset).recipe;
  assert.equal(merged.filmId, 'kodak_portra_400');
  assert.equal(merged.geometry, cur.geometry);
  assert.equal(merged.localAdjust, cur.localAdjust);
  assert.equal(merged.geometry.crop.x, 0.123);
});

ok('批量套配方保留项目专属字段（尺寸 / 位深 / 时间）', () => {
  const cur = recipe();
  const plan = P.applyPlan(cur, presetBody('kodak_gold_200', MAT.DEFAULT_PAPER_ID));
  assert.equal(plan.merged.filmId, 'kodak_gold_200');
  assert.equal(plan.merged.sourceWidth, 4000);
  assert.equal(plan.merged.sourceHeight, 3000);
  assert.equal(plan.merged.sourceBits, 16);
  assert.equal(plan.merged.createdAt, 1000);
  assert.equal(plan.merged.updatedAt, 2000);
});

ok('顺序套两个配方：后者覆盖前者，项目字段仍不动', () => {
  const cur = recipe();
  const first = P.applyPlan(cur, presetBody('kodak_gold_200', MAT.DEFAULT_PAPER_ID));
  const second = P.applyPlan(first.merged, presetBody('kodak_portra_400', 'kodak_portra_endura'));
  assert.equal(second.merged.filmId, 'kodak_portra_400');
  assert.equal(second.merged.paperId, 'kodak_portra_endura');
  assert.equal(second.merged.sourceBits, 16);
  assert.equal(second.merged.sourceWidth, 4000);
});

console.log(`\n${pass} passed, ${fails.length} failed`);
if (fails.length > 0) process.exit(1);
