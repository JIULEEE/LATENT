// 做什么：v0.55.0 批量 / 配方 / 预览缓存修复（审计 3 / 4 / 5 / 8 / 10b / 12a / 13 / 14b / 15）的回归单测。
// 为什么：这些问题都是「两条路径各写一份、慢慢漂移」造成的；规则收进纯函数后在这里钉死，
//         接线部分读源码字符串盯 App 真实代码（项目约定 §4）。
// 跑法：node --experimental-strip-types --no-warnings engine-ohos/tests/arkts/batchPresetFixes.test.mjs
//       （自己生成 .build/*.ts，不依赖 run.sh 先跑过）
import assert from 'node:assert/strict';
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '../../..');
const ETS = join(ROOT, 'app/entry/src/main/ets');
const SRC = join(ETS, 'model');
const BUILD = join(HERE, '.build');
mkdirSync(BUILD, { recursive: true });

const FILES = [
  'batchMath', 'preset', 'printParams', 'shootParams', 'frameParams', 'gradeParams',
  'perspectiveMath', 'geometryParams', 'localAdjust', 'materials', 'paramSpec',
  'gateCrop', 'recipeSource', 'previewCache'
];
for (const name of FILES) {
  let text = readFileSync(join(SRC, `${name}.ets`), 'utf8');
  text = text.replace(/from '\.\/([A-Za-z0-9_]+)'/g, "from './$1.ts'");
  text = text.replace(/^import \{ SliderSpec \}/m, 'import type { SliderSpec }');
  text = text.replace(/^import \{ FilmStock \}/m, 'import type { FilmStock }');
  writeFileSync(join(BUILD, `${name}.ts`), text);
}
const load = (name) => import(pathToFileURL(join(BUILD, `${name}.ts`)).href);
const B = await load('batchMath');
const P = await load('preset');
const PR = await load('printParams');
const SH = await load('shootParams');
const FR = await load('frameParams');
const G = await load('gradeParams');
const GEO = await load('geometryParams');
const MAT = await load('materials');
const L = await load('localAdjust');
const GATE = await load('gateCrop');
const RS = await load('recipeSource');
const PC = await load('previewCache');

const read = (rel) => readFileSync(join(ETS, rel), 'utf8').replace(/\r\n/g, '\n');
const BATCH = read('services/batchExport.ets');
const STORE = read('services/projectStore.ets');
const PREV = read('services/presetPreviewService.ets');
const MKTPREV = read('services/marketPreviewService.ets');
const PREVBASE = read('services/previewBase.ets');
const ENGINE = read('services/engineService.ets');
const DIAG = read('pages/DiagnosticsPage.ets');
const DIAG_RUNNER = read('services/diagnosticsRunner.ets');
const PRESET_VIEW = read('components/MarketPresetView.ets');
const SHEET = read('components/PresetSheet.ets');
const MATRIX = read('services/sampleMatrixService.ets');
const STORAGE = read('services/storageService.ets');

/** 去掉注释再查（AGENTS §6.4：判断「已接线」时不能匹配到注释里的同名词）。 */
function code(text) {
  return text.replace(/\/\*[\s\S]*?\*\//g, '').replace(/(^|[^:])\/\/.*$/gm, '$1');
}
function between(text, from, to) {
  const a = text.indexOf(from);
  assert.ok(a >= 0, `找不到起点：${from}`);
  const b = text.indexOf(to, a + from.length);
  assert.ok(b > a, `找不到终点：${to}`);
  return text.slice(a, b);
}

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

const EXIF = { make: 'SONY', model: 'ILCE-7M4', dateTime: '2026:10:01 08:30:15', iso: 200 };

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
    neutralManual: true,
    latitudeCurve: '{"scene_latitude_norm":"power","scene_latitude_highlight_knee":1.5000}',
    sourceWidth: 4000,
    sourceHeight: 3000,
    sourceBits: 16,
    sourceExif: { ...EXIF },
    sourceUri: 'file://media/Photo/1/IMG_0001.jpg',
    sourceBytes: 123456,
    sourceHash: 'abc123',
    createdAt: 1000,
    updatedAt: 2000
  };
}

/** 真实配方正文：没有 source* / neutralManual / latitudeCurve 这些键。 */
function presetBody(filmId, paperId) {
  const r = recipe();
  return {
    schema: 1, filmId, paperId,
    print: r.print, shoot: r.shoot, frame: r.frame, grade: r.grade, lgg: r.lgg,
    curves: r.curves, hsl: r.hsl, geometry: r.geometry, localAdjust: r.localAdjust,
    sourceWidth: 1, sourceHeight: 1, sourceBits: 8, createdAt: 5, updatedAt: 6
  };
}

// ---------------------------------------------------------------------------
console.log('\n3. 批量套配方不得抹掉源图信息');
ok('applyPlan 保留 sourceExif / sourceUri / sourceBytes / sourceHash', () => {
  const cur = recipe();
  const merged = P.applyPlan(cur, presetBody('kodak_gold_200', MAT.DEFAULT_PAPER_ID)).merged;
  assert.deepEqual(merged.sourceExif, EXIF);
  assert.equal(merged.sourceUri, 'file://media/Photo/1/IMG_0001.jpg');
  assert.equal(merged.sourceBytes, 123456);
  assert.equal(merged.sourceHash, 'abc123');
  assert.equal(merged.sourceBits, 16);
});
ok('mergeBatchRecipe（批量真实入口）同样保留，且 JSON 往返后 EXIF 还在', () => {
  const merged = B.mergeBatchRecipe(recipe(), presetBody('kodak_portra_400', 'kodak_portra_endura')).recipe;
  const back = JSON.parse(JSON.stringify(merged));
  assert.equal(back.sourceExif.dateTime, '2026:10:01 08:30:15');
  assert.equal(back.sourceExif.model, 'ILCE-7M4');
  assert.equal(back.sourceUri, 'file://media/Photo/1/IMG_0001.jpg');
});
ok('配方带印相块 / 前期块 → neutralManual=false、latitudeCurve 清空（与编辑器套用一致）', () => {
  const merged = P.applyPlan(recipe(), presetBody('kodak_gold_200', MAT.DEFAULT_PAPER_ID)).merged;
  assert.equal(merged.neutralManual, false);
  assert.equal(merged.latitudeCurve, undefined);
});
ok('配方不带印相块 / 前期块 → 保留当前参数，也保留它们的标记', () => {
  const body = presetBody('kodak_gold_200', MAT.DEFAULT_PAPER_ID);
  body.print = undefined;
  body.shoot = undefined;
  const cur = recipe();
  const merged = P.applyPlan(cur, body).merged;
  assert.equal(merged.print, cur.print);
  assert.equal(merged.neutralManual, true);
  assert.equal(merged.latitudeCurve, cur.latitudeCurve);
});
ok('keepSourceFields：调用方没带 → 从盘上回填五项', () => {
  const disk = recipe();
  const next = recipe();
  delete next.sourceExif; delete next.sourceUri; delete next.sourceBits;
  delete next.sourceBytes; delete next.sourceHash;
  const kept = RS.keepSourceFields(next, disk);
  assert.deepEqual(kept.sourceExif, EXIF);
  assert.equal(kept.sourceUri, disk.sourceUri);
  assert.equal(kept.sourceBits, 16);
  assert.equal(kept.sourceBytes, 123456);
  assert.equal(kept.sourceHash, 'abc123');
});
ok('keepSourceFields：调用方带了 → 用调用方的；盘上没有 → undefined，不编造', () => {
  const next = recipe();
  next.sourceExif = { make: 'FUJIFILM' };
  next.sourceUri = 'file://new';
  const kept = RS.keepSourceFields(next, recipe());
  assert.equal(kept.sourceExif.make, 'FUJIFILM');
  assert.equal(kept.sourceUri, 'file://new');
  const bare = recipe();
  delete bare.sourceExif; delete bare.sourceUri;
  const none = RS.keepSourceFields(bare, null);
  assert.equal(none.sourceExif, undefined);
  assert.equal(none.sourceUri, undefined);
});
ok('接线：saveRecipe 用 keepSourceFields，不再把 recipe.sourceExif 原样写回', () => {
  const body = code(between(STORE, 'async saveRecipe(', 'async savePreview('));
  assert.ok(body.includes('const kept = keepSourceFields(recipe, existing);'));
  assert.ok(body.includes('sourceExif: kept.sourceExif,') && body.includes('sourceUri: kept.sourceUri,'));
  assert.ok(!body.includes('sourceExif: recipe.sourceExif'), '仍在按调用方原样写 sourceExif');
  assert.ok(!body.includes('sourceUri: recipe.sourceUri'), '仍在按调用方原样写 sourceUri');
});
ok('接线：saveRecipe 不从盘上回填 neutralManual / latitudeCurve（它们是配方参数）', () => {
  const body = code(between(STORE, 'async saveRecipe(', 'async savePreview('));
  assert.ok(body.includes('neutralManual: recipe.neutralManual === true,'));
  assert.ok(body.includes('latitudeCurve: recipe.latitudeCurve,'));
});
ok('接线：批量导出带 recipe.sourceExif，sourceUri 优先原图 uri', () => {
  const one = code(between(BATCH, 'private async runOne(', 'private emit('));
  assert.ok(one.includes('sourceExif: recipe.sourceExif,'));
  assert.ok(one.includes('recipe.sourceUri !== undefined && recipe.sourceUri.length > 0'));
});

// ---------------------------------------------------------------------------
console.log('\n4. 片门裁切判定（与编辑器同一套规则）');
const NEUTRAL = () => ({ ...GEO.NEUTRAL_GEOMETRY, crop: { ...GEO.NEUTRAL_GEOMETRY.crop } });
const aspectOf = (g, w, h) => {
  const d = GEO.displayDims(w, h, g.quarterTurns);
  return (g.crop.w * d.width) / (g.crop.h * d.height);
};
ok('没开边框 → none', () => {
  assert.equal(GATE.planGateCrop(false, '135', 4000, 3000, NEUTRAL(), false).kind, 'none');
});
ok('几何中性 + 3:2 源配 135 片门（差 0.5%）→ none，不白裁', () => {
  const p = GATE.planGateCrop(true, '135', 6000, 4000, NEUTRAL(), false);
  assert.equal(p.kind, 'none');
});
ok('几何中性 + 4:3 的 8bit 源配 135 → prepared，aspect=1.492（横幅）', () => {
  const p = GATE.planGateCrop(true, '135', 4000, 3000, NEUTRAL(), false);
  assert.equal(p.kind, 'prepared');
  assert.ok(Math.abs(p.aspect - 1.492) < 1e-9);
  assert.equal(p.geometry.crop.w, 1, '8bit 预裁不得动几何');
});
ok('竖幅 8bit 源 → aspect 取倒数（原实现传 长/短，竖幅被裁成横幅）', () => {
  const p = GATE.planGateCrop(true, '135', 3000, 4000, NEUTRAL(), false);
  assert.equal(p.kind, 'prepared');
  assert.ok(Math.abs(p.aspect - 1 / 1.492) < 1e-9, `aspect=${p.aspect}`);
});
ok('★ 用户动过几何的 8bit 源 → engine：ArkTS 不预裁（原实现裁两次）', () => {
  const g = NEUTRAL();
  // 4000×3000 上的 135 片门形状裁切，偏左上。
  g.crop = { x: 0.05, y: 0.05, w: 0.8, h: (0.8 * 4000) / (1.492 * 3000) };
  const p = GATE.planGateCrop(true, '135', 4000, 3000, g, false);
  assert.equal(p.kind, 'engine');
  assert.equal(p.geometry, g, '几何原样下发');
  assert.equal(p.refit, false);
});
ok('★ 16bit 源、当前裁切已合片门 → engine：保留用户构图（原实现一律换居中裁切）', () => {
  const g = NEUTRAL();
  g.crop = { x: 0.1, y: 0.02, w: 0.7, h: (0.7 * 4000) / (1.492 * 3000) };
  const p = GATE.planGateCrop(true, '135', 4000, 3000, g, true);
  assert.equal(p.kind, 'engine');
  assert.equal(p.geometry.crop.x, 0.1);
});
ok('16bit 源、几何中性、比例不合 → geometry：居中片门裁切，原几何对象不被改', () => {
  const g = NEUTRAL();
  const p = GATE.planGateCrop(true, '135', 4000, 3000, g, true);
  assert.equal(p.kind, 'geometry');
  assert.equal(p.refit, false);
  assert.ok(Math.abs(aspectOf(p.geometry, 4000, 3000) - 1.492) < 1e-6);
  assert.ok(Math.abs(p.geometry.crop.y - (1 - p.geometry.crop.h) / 2) < 1e-9, '居中');
  assert.equal(g.crop.h, 1, '传入的几何被原地改了');
  assert.notEqual(p.geometry, g);
});
ok('几何非中性但裁切不是片门形状 → geometry + refit：以原框中心收成片门', () => {
  const g = NEUTRAL();
  g.crop = { x: 0.2, y: 0.2, w: 0.5, h: 0.5 };   // 4:3 的裁切，配 135 差 11%
  const p = GATE.planGateCrop(true, '135', 4000, 3000, g, false);
  assert.equal(p.kind, 'geometry');
  assert.equal(p.refit, true);
  assert.ok(Math.abs(aspectOf(p.geometry, 4000, 3000) - 1.492) < 1e-6);
  const cx = p.geometry.crop.x + p.geometry.crop.w / 2;
  const cy = p.geometry.crop.y + p.geometry.crop.h / 2;
  assert.ok(Math.abs(cx - 0.45) < 1e-9 && Math.abs(cy - 0.45) < 1e-9, '中心没保住');
  assert.equal(g.crop.h, 0.5, '传入的几何被原地改了');
});
ok('旋转 90°：片门比例跟着显示帧换向', () => {
  const g = NEUTRAL();
  g.quarterTurns = 1;                              // 6000×4000 转成 4000×6000
  const p = GATE.planGateCrop(true, '135', 6000, 4000, g, false);
  assert.equal(p.kind, 'engine');
  assert.ok(Math.abs(p.aspect - 1 / 1.492) < 1e-9);
});
ok('容差与引擎形状闸同一个数（overscan.cpp：0.05）', () => {
  assert.equal(GATE.GATE_SHAPE_TOLERANCE, 0.05);
  const cpp = readFileSync(join(ROOT, 'engine-ohos/upstream/engine/src/pipeline/overscan.cpp'), 'utf8');
  assert.ok(cpp.includes('std::fabs(ratio - 1.0) > 0.05'));
});
ok('接线：批量用 planGateCrop，临时几何 / 清双帧不赋回 recipe', () => {
  const one = code(between(BATCH, 'private async runOne(', 'private emit('));
  assert.ok(one.includes('planGateCrop(frame.overscan_active, frame.overscan_format,'));
  assert.ok(!/recipe\.geometry\s*=[^=]/.test(one), 'runOne 仍在改 recipe.geometry');
  assert.ok(!/recipe\.frame\s*=[^=]/.test(one), 'runOne 仍在改 recipe.frame');
  assert.ok(one.includes('this.fullDelta(recipe, frame, geometry, opened.neutral, direct)'));
  const delta = code(between(BATCH, 'private fullDelta(', 'private writeMock('));
  assert.ok(!delta.includes('parseGeometry(recipe.geometry)'), 'fullDelta 仍从 recipe 取几何');
});
ok('批量合并后写回的 geometry 仍是项目原对象（保护用户构图）', () => {
  const cur = recipe();
  cur.geometry.crop = { x: 0.1, y: 0.2, w: 0.5, h: 0.4 };
  const merged = B.mergeBatchRecipe(cur, presetBody('kodak_gold_200', MAT.DEFAULT_PAPER_ID)).recipe;
  const plan = GATE.planGateCrop(true, '135', 4000, 3000, merged.geometry, true);
  assert.equal(plan.kind, 'geometry');
  assert.deepEqual(merged.geometry.crop, { x: 0.1, y: 0.2, w: 0.5, h: 0.4 }, '判定把项目几何改了');
});

// ---------------------------------------------------------------------------
console.log('\n5. 批量导出尺寸');
ok('preview：不放大，长边压到 1600（与界面文案一致）', () => {
  assert.deepEqual(B.batchExportEdges('preview'), { upscaleToLongEdge: 0, fitLongEdge: 1600 });
});
ok('full：固定 3400（小图补、大图压）', () => {
  assert.deepEqual(B.batchExportEdges('full'), { upscaleToLongEdge: 3400, fitLongEdge: 3400 });
});
ok('接线：批量不再写死 3400', () => {
  const one = code(between(BATCH, 'private async runOne(', 'private emit('));
  assert.ok(one.includes('const edges = batchExportEdges(opts.quality);'));
  assert.ok(one.includes('upscaleToLongEdge: edges.upscaleToLongEdge,'));
  assert.ok(one.includes('fitLongEdge: edges.fitLongEdge,'));
  assert.ok(!one.includes('3400'));
});

// ---------------------------------------------------------------------------
console.log('\n15. 中性滤镜：没手调过就跟引擎走');
const keysOf = (json) => Object.keys(JSON.parse(json));
ok('neutralManual=false：存盘的中性读数不下发（即使与 0/65/55 不同）', () => {
  const print = { ...PR.NEUTRAL_PRINT, c_filter_neutral: 5, m_filter_neutral: 58, y_filter_neutral: 71,
    print_exposure: 0.3 };
  const keys = keysOf(B.sessionPrintJson(print, false, 0, 62, 49));
  assert.deepEqual(keys, ['print_exposure']);
});
ok('旧写法 printJson 会把它们发出去（复现）', () => {
  const print = { ...PR.NEUTRAL_PRINT, c_filter_neutral: 5, m_filter_neutral: 58, y_filter_neutral: 71 };
  assert.deepEqual(keysOf(PR.printJson(print)).sort(),
    ['c_filter_neutral', 'm_filter_neutral', 'y_filter_neutral']);
});
ok('neutralManual=true：只发与引擎真值不同的那几个', () => {
  const print = { ...PR.NEUTRAL_PRINT, c_filter_neutral: 0, m_filter_neutral: 58, y_filter_neutral: 49 };
  const d = JSON.parse(B.sessionPrintJson(print, true, 0, 62, 49));
  assert.deepEqual(Object.keys(d), ['m_filter_neutral']);
  assert.equal(d.m_filter_neutral, 58);
});
ok('neutralManual=true 但回包没带真值 → 退回对比 0/65/55', () => {
  const print = { ...PR.NEUTRAL_PRINT, m_filter_neutral: 58 };
  assert.deepEqual(keysOf(B.sessionPrintJson(print, true, NaN, NaN, NaN)), ['m_filter_neutral']);
});
ok('缺键的老配方不抛、不拼出 undefined', () => {
  const json = B.sessionPrintJson({ print_exposure: 0.2 }, false, NaN, NaN, NaN);
  assert.ok(!json.includes('undefined') && !json.includes('NaN'));
  assert.deepEqual(keysOf(json), ['print_exposure']);
  assert.equal(B.sessionPrintJson(undefined, false, NaN, NaN, NaN), '{}');
});
ok('接线：批量 / 配方预览都走 sessionPrintJson，不再 printJson(normalizePrint(…))', () => {
  for (const [name, src] of [['batchExport', BATCH], ['presetPreview', PREV]]) {
    assert.ok(code(src).includes('sessionPrintJson('), `${name} 缺 sessionPrintJson`);
    assert.ok(!code(src).includes('printJson(normalizePrint('), `${name} 仍在原样下发中性值`);
  }
  assert.ok(code(BATCH).includes("recipe.neutralManual === true,"));
});

// ---------------------------------------------------------------------------
console.log('\n8. 预览缓存：旧图只当占位');
const HASH_NEW = '0a1b2c3d';
const HASH_OLD = 'ffee0011';
ok('精确键命中 → exact', () => {
  const pick = PC.pickPresetPreview([`p1_${HASH_NEW}_320x213.jpg`], 'p1', HASH_NEW);
  assert.deepEqual(pick.exact, { name: `p1_${HASH_NEW}_320x213.jpg`, width: 320, height: 213 });
  assert.equal(pick.stale.length, 0);
});
ok('★ 正文改过：旧图进 stale，exact 为空（必须重渲）', () => {
  const pick = PC.pickPresetPreview([`p1_${HASH_OLD}_320x213.jpg`], 'p1', HASH_NEW);
  assert.equal(pick.exact, null);
  assert.equal(pick.stale.length, 1);
  assert.equal(pick.stale[0].name, `p1_${HASH_OLD}_320x213.jpg`);
});
ok('新旧并存：exact 取新图，旧图列进 stale 等待清理', () => {
  const pick = PC.pickPresetPreview(
    [`p1_${HASH_OLD}_320x213.jpg`, `p1_${HASH_NEW}_320x213.jpg`], 'p1', HASH_NEW);
  assert.equal(pick.exact.name, `p1_${HASH_NEW}_320x213.jpg`);
  assert.deepEqual(pick.stale.map((f) => f.name), [`p1_${HASH_OLD}_320x213.jpg`]);
});
ok('id 是别人前缀时不串图（abc 不捡 abc_def 的图）；.tmp / _fallback 不算', () => {
  const names = [`abc_def_${HASH_OLD}_320x213.jpg`, `abc_${HASH_NEW}_320x213.jpg.tmp`, '_fallback.jpg',
    `abc_${HASH_OLD}_wxh.jpg`, `abc_nothash_320x213.jpg`];
  const pick = PC.pickPresetPreview(names, 'abc', HASH_NEW);
  assert.equal(pick.exact, null);
  assert.equal(pick.stale.length, 0);
});
ok('市场：只认精确键，portra_800 不捡 portra_800_push1 的成片', () => {
  const names = ['film_kodak_portra_800_push1_560x373_aabbccdd.jpg'];
  assert.equal(PC.pickMarketPreview(names, 'film', 'kodak_portra_800', 'aabbccdd'), null);
  names.push('film_kodak_portra_800_560x373_aabbccdd.jpg');
  assert.deepEqual(PC.pickMarketPreview(names, 'film', 'kodak_portra_800', 'aabbccdd'),
    { name: 'film_kodak_portra_800_560x373_aabbccdd.jpg', width: 560, height: 373 });
  assert.equal(PC.pickMarketPreview(names, 'film', 'kodak_portra_800', '11223344'), null, 'rev 不同不算');
  assert.equal(PC.pickMarketPreview(names, 'film', 'kodak_portra_800', ''), null);
});
ok('市场确有这种互为前缀的 id（不是假想场景）', () => {
  const ids = MAT.ALL_FILMS.map((f) => f.id);
  assert.ok(ids.includes('kodak_portra_800') && ids.includes('kodak_portra_800_push1'));
});
ok('接线：旧图不写内存表、照常入队；渲完清旧文件；失败保留占位', () => {
  const pre = code(between(PREV, '  preview(context: common.UIAbilityContext', '  /** 页面销毁 / 退出配方页签'));
  const staleAt = pre.indexOf('placeholder.stale = true;');
  const queueAt = pre.indexOf('this.queue.push(');
  assert.ok(staleAt > 0 && queueAt > staleAt, '旧图回调之后必须继续入队');
  assert.ok(!pre.slice(pre.indexOf('if (disk.stale !== null)'), queueAt).includes('this.paths.set('),
    '旧图被写进了内存缓存');
  assert.ok(!pre.slice(pre.indexOf('if (disk.stale !== null)'), queueAt).includes('return;\n    }\n\n'),
    '旧图分支提前返回了');
  const run = code(between(PREV, 'private async run(task: PreviewTask)', 'private async applyDelta('));
  assert.ok(run.includes('this.pruneStale(task.key, task.body);'));
  assert.ok(run.includes('if (task.hasStale) {'));
  assert.ok(!code(PREV).includes('scanPrefixed('), '旧的前缀扫描还在');
  assert.ok(code(MKTPREV).includes('pickMarketPreview('));
});
ok('接线：内存命中也核对正文指纹', () => {
  const pre = code(between(PREV, '  preview(context: common.UIAbilityContext', '  /** 页面销毁 / 退出配方页签'));
  assert.ok(pre.includes('hit.path.startsWith(`${this.dir}/${this.keyStem(key, body)}_`)'));
});

// ---------------------------------------------------------------------------
console.log('\n10b / 资源解包：UI 线程不同步持锁、不同步写盘');
ok('engineStatusAsync 走 taskpool', () => {
  const body = between(ENGINE, 'export async function engineStatusAsync()', '\n}\n');
  assert.ok(body.includes('await taskpool.execute(engineStatusTask)'));
  assert.ok(/@Concurrent\nfunction engineStatusTask\(\): string \{\n  return latent\.engineStatus\(\);/.test(ENGINE));
});
ok('批量 / 配方预览 / 市场预览不再同步调 engineStatus()', () => {
  const baseBody = code(between(PREVBASE, 'export async function ensureEngineReady(', '\n}\n'));
  assert.ok(!/\bengineStatus\(\)/.test(code(PREVBASE)), 'previewBase 仍同步调 engineStatus()');
  assert.ok(baseBody.includes('(await engineStatusAsync()).ok'), 'previewBase.ensureEngineReady 没用异步版');
  assert.ok(!/\bengineStatus\(\)/.test(code(BATCH)) && code(BATCH).includes('(await engineStatusAsync()).ok'),
    'batchExport 仍同步调或未用异步版');
  for (const [name, src] of [['presetPreview', PREV], ['marketPreview', MKTPREV]]) {
    const c = code(src);
    assert.ok(!/\bengineStatus\(\)/.test(c), `${name} 仍同步调 engineStatus()`);
    assert.ok(c.includes('ensureEngineReady('), `${name} 未委托 previewBase.ensureEngineReady`);
  }
});
ok('六处资源解包改用 ensureResourcesAsync', () => {
  const baseBody = code(between(PREVBASE, 'export async function ensureEngineReady(', '\n}\n'));
  assert.ok(!/\bensureResources\(/.test(code(PREVBASE)), 'previewBase 仍调同步 ensureResources');
  assert.ok(/await ensureResourcesAsync\(/.test(baseBody), 'previewBase.ensureEngineReady 没 await ensureResourcesAsync');
  for (const [name, src] of [['batchExport', BATCH], ['sampleMatrix', MATRIX], ['storage', STORAGE]]) {
    const c = code(src);
    assert.ok(!/\bensureResources\(/.test(c), `${name} 仍调同步 ensureResources`);
    assert.ok(/await ensureResourcesAsync\(/.test(c), `${name} 没 await ensureResourcesAsync`);
  }
  for (const [name, src] of [['presetPreview', PREV], ['marketPreview', MKTPREV]]) {
    const c = code(src);
    assert.ok(!/\bensureResources\(/.test(c), `${name} 仍调同步 ensureResources`);
    assert.ok(c.includes('ensureEngineReady('), `${name} 未委托 previewBase.ensureEngineReady`);
  }
  const d = code(DIAG);
  const dr = code(DIAG_RUNNER);
  const diagAll = `${d}\n${dr}`;
  // v0.55.0 leftover / 项 4：spv 计数也改成异步（countSpvAsync），诊断页与 diagnosticsRunner 均不再有同步解包。
  // diagfix：解包围了 `withTimeout(...)`（不返回也要按失败收口），但仍是 await 的异步调用。
  assert.equal((d.match(/ensureResourcesAsync\(context\)/g) || []).length, 1);
  assert.equal((dr.match(/ensureResourcesAsync\(context\)/g) || []).length, 2);
  assert.equal((diagAll.match(/ensureResourcesAsync\(context\)/g) || []).length, 3);
  assert.equal((diagAll.match(/await (?:withTimeout\()?ensureResourcesAsync\(context\)/g) || []).length, 3);
  assert.equal((diagAll.match(/[^A-Za-z]ensureResources\(context\)/g) || []).length, 0);
});

// ---------------------------------------------------------------------------
console.log('\n12a / 13 / 14b');
ok('12a 诊断页读文件：读在 try 里、close 在 finally 里，且不再同步读', () => {
  assert.ok(code(DIAG).includes('decodeUriForDiagnostics('));
  const at = DIAG_RUNNER.indexOf('const file = fs.openSync(uri, fs.OpenMode.READ_ONLY);');
  assert.ok(at > 0);
  const body = code(DIAG_RUNNER.slice(at, at + 500));
  assert.ok(/try \{\s*await fs\.read\(file\.fd, buffer\);\s*\} finally \{\s*fs\.closeSync\(file\);\s*\}/.test(body));
  assert.ok(!body.includes('fs.readSync(file.fd, buffer)'));
});
ok('13 只有官方配方走 cover；我的配方从样张起步', () => {
  const c = code(PRESET_VIEW);
  assert.ok(c.includes("this.presetStages.get(key) ?? (this.hasBundledCover(key) ? 'cover' : 'sample')"));
  assert.ok(c.includes("this.markPresetStage(key, this.hasBundledCover(key) ? 'cover' : 'sample');"));
  assert.ok(!c.includes("this.markPresetStage(key, 'cover');"));
});
ok('13 随包封面与官方配方一一对应（33 张）', () => {
  const official = JSON.parse(readFileSync(
    join(ROOT, 'app/entry/src/main/resources/rawfile/presets/official.json'), 'utf8'));
  const list = Array.isArray(official) ? official : official.presets;
  assert.equal(list.length, 33);
  for (const p of list) {
    const size = readFileSync(
      join(ROOT, `app/entry/src/main/resources/rawfile/presets/covers/${p.id}.jpg`)).length;
    assert.ok(size > 1024, `${p.id} 封面缺失`);
  }
});
ok('14b PresetSheet 不再有 rgba( / BlurStyle. 字面量', () => {
  const c = code(SHEET);
  assert.ok(!c.includes('rgba('), '还有 rgba(');
  assert.ok(!c.includes('BlurStyle.'), '还有 BlurStyle.');
  assert.ok(c.includes(".backgroundBlurStyle(glassBlur('roundBtn'))"));
  assert.ok(c.includes(".backgroundColor(glassFill())"));
});

console.log(`\nbatchPresetFixes: ${pass} passed, ${fails.length} failed`);
if (fails.length > 0) {
  console.log(`FAILED: ${fails.join(' | ')}`);
  process.exit(1);
}
