// 做什么：默认态直出（`io.source_direct`）的 App 侧判据 —— 纯函数 + 源码接线。
// 为什么：引擎只收一个显式布尔键，条件判定全在 App。判错一格，用户点「重置」后
//         看到的是印相链的结果（B 通道 −26 DN），或者调色/边框被静默丢掉。
// 跑法：node engine-ohos/tests/arkts/sourceDirect.test.mjs
//       （本文件自己把 model/*.ets 拷成 .build/*.ts，不依赖 run.sh 先跑过）
import assert from 'node:assert/strict';
import { copyFileSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '../../..');
const SRC = join(ROOT, 'app/entry/src/main/ets/model');
const BUILD = join(HERE, '.build');
mkdirSync(BUILD, { recursive: true });

function stage(name) {
  copyFileSync(join(SRC, name + '.ets'), join(BUILD, name + '.ts'));
  let text = readFileSync(join(BUILD, name + '.ts'), 'utf8');
  text = text.replace(/from '\.\/([A-Za-z0-9_]+)'/g, "from './$1.ts'");
  // Node 的 strip-types 只擦除 `import type`；interface 以值导入时运行期找不到。
  text = text.replace(/^import \{ SliderSpec \}/m, 'import type { SliderSpec }')
    .replace(/^import \{ FilmStock \}/m, 'import type { FilmStock }');
  writeFileSync(join(BUILD, name + '.ts'), text);
}

for (const name of ['paramSpec', 'materials', 'types', 'perspectiveMath', 'geometryParams',
  'frameParams', 'shootParams', 'printParams', 'gradeParams', 'localAdjust',
  'preset', 'batchMath', 'sourceDirect']) {
  stage(name);
}

const S = await import(pathToFileURL(join(BUILD, 'sourceDirect.ts')).href);
const F = await import(pathToFileURL(join(BUILD, 'frameParams.ts')).href);
const P = await import(pathToFileURL(join(BUILD, 'printParams.ts')).href);
const G = await import(pathToFileURL(join(BUILD, 'gradeParams.ts')).href);
const L = await import(pathToFileURL(join(BUILD, 'localAdjust.ts')).href);
const SH = await import(pathToFileURL(join(BUILD, 'shootParams.ts')).href);
const M = await import(pathToFileURL(join(BUILD, 'materials.ts')).href);
const GE = await import(pathToFileURL(join(BUILD, 'geometryParams.ts')).href);
const B = await import(pathToFileURL(join(BUILD, 'batchMath.ts')).href);

let passed = 0;
const fails = [];
function ok(name, fn) {
  try {
    fn();
    passed++;
    console.log('  ok   ' + name);
  } catch (error) {
    fails.push(`${name}: ${error.message}`);
    console.log('  FAIL ' + name + ' — ' + error.message);
  }
}

function clone(value) {
  return JSON.parse(JSON.stringify(value));
}

/** 全默认（新建项目 / 重置的落点）。 */
function defaultState() {
  return {
    noFilm: true,
    paperId: M.DEFAULT_PAPER_ID,
    frame: clone(F.NEUTRAL_FRAME),
    print: clone(P.NEUTRAL_PRINT),
    neutralManual: false,
    grade: clone(G.NEUTRAL_GRADE),
    lgg: G.neutralLgg(),
    curves: G.neutralCurves(),
    hsl: G.neutralHsl(),
    local: clone(L.NEUTRAL_LOCAL_ADJUST),
    shoot: clone(SH.NEUTRAL_SHOOT),
    geometry: clone(GE.NEUTRAL_GEOMETRY)
  };
}

ok('全默认 → true', () => assert.equal(S.shouldSourceDirect(defaultState()), true));

ok('几何非中性（裁切 + 90° + 旋转 + 镜像）仍 true', () => {
  const state = defaultState();
  state.geometry = clone(GE.NEUTRAL_GEOMETRY);
  state.geometry.quarterTurns = 1;
  state.geometry.flipH = true;
  state.geometry.rotationDeg = 3.5;
  state.geometry.crop = { x: 0.1, y: 0.1, w: 0.8, h: 0.8 };
  assert.equal(S.shouldSourceDirect(state), true);
});

ok('胶片非「无」→ false', () => {
  const state = defaultState();
  state.noFilm = false;
  assert.equal(S.shouldSourceDirect(state), false);
});

ok('相纸非无胶片默认相纸 → false', () => {
  const state = defaultState();
  state.paperId = 'fujifilm_crystal_archive_typeii';
  assert.notEqual(state.paperId, M.DEFAULT_PAPER_ID);
  assert.equal(S.shouldSourceDirect(state), false);
});

// 0.59.3：边框 / 日期背印不再把用户踢回印相链，直出路径自己渲染它们。
ok('边框开仍可直出（0.59.3 直出内渲染）', () => {
  const state = defaultState();
  state.frame.overscan_active = true;
  state.frame.overscan_format = '135';
  state.frame.overscan_holes = 'white';
  assert.equal(S.shouldSourceDirect(state), true);
});

ok('日期背印开仍可直出（0.59.3 直出内渲染）', () => {
  const state = defaultState();
  state.frame.date_imprint_active = true;
  state.frame.date_imprint_text = "'26 9 28";
  assert.equal(S.shouldSourceDirect(state), true);
});

ok('边框 + 日期背印都开，其它默认 → 仍可直出', () => {
  const state = defaultState();
  state.frame.overscan_active = true;
  state.frame.date_imprint_active = true;
  assert.equal(S.shouldSourceDirect(state), true);
});

ok('印相非中性仍退出直出（边框开也不豁免）', () => {
  const state = defaultState();
  state.frame.overscan_active = true;
  state.print.print_exposure = 0.5;
  assert.equal(S.shouldSourceDirect(state), false);
});

ok('判据里不再引用 frameBordersOff / 边框开关', () => {
  const pure = readFileSync(join(ROOT, 'app/entry/src/main/ets/model/sourceDirect.ets'), 'utf8');
  assert.ok(!pure.includes('frameBordersOff'));
  assert.ok(!/if \(!.*overscan_active/.test(pure));
  assert.ok(!/if \(!.*date_imprint_active/.test(pure));
});

ok('印相层任一键离开中性 → false（逐键）', () => {
  const changes = [
    ['print_exposure', 1.2],
    ['m_filter_shift', 0.1],
    ['y_filter_shift', -0.1],
    ['preflash_exposure', 0.1],
    ['contrast_mask_active', true],
    ['contrast_mask_highlights', 0.5],
    ['contrast_mask_shadows', 0.5],
    ['contrast_mask_core', 0.5],
    ['contrast_mask_scale', 0.1],
    ['glare_amount', 0.5],
    ['glare_active', false],
    ['scanner_lens_blur', 1],
    ['scanner_white_correction', true],
    ['scanner_black_correction', true],
    ['enlarger_illuminant', 'TH-KG2']
  ];
  for (const [key, value] of changes) {
    const state = defaultState();
    state.print[key] = value;
    assert.equal(S.shouldSourceDirect(state), false, key);
  }
});

ok('手调中性滤镜（neutralManual）→ false', () => {
  const state = defaultState();
  state.neutralManual = true;
  assert.equal(S.shouldSourceDirect(state), false);
});

// 0.55 之前的 recipe 没有 neutralManual，但可能存着自定义 C/M/Y 中性滤镜值。
// 读回后 `neutralManual` 缺省为 false，中性滤镜按引擎表值走（sessionPrintJson
// 用自身值做基线 → 三个键的差为 0），所以判定为直出与「按基线归一」等价，
// 不能因为旧文件里有自定义值就拒绝直出。
ok('0.55 前老配方（自定义 C/M/Y、无 neutralManual）→ 直出且按基线归一', () => {
  const state = defaultState();
  state.print = clone(P.NEUTRAL_PRINT);
  state.print.c_filter_neutral = 12;
  state.print.m_filter_neutral = 80;
  state.print.y_filter_neutral = 70;
  state.neutralManual = false;
  assert.equal(S.shouldSourceDirect(state), true);
  const delta = JSON.parse(B.sessionPrintJson(state.print, false, 65, 55, 45));
  for (const key of ['c_filter_neutral', 'm_filter_neutral', 'y_filter_neutral']) {
    assert.equal(key in delta, false, key + ' 不该被送进引擎');
  }
});

ok('调色六杆任一非中性 → false', () => {
  for (const key of G.GRADE_KEYS) {
    const state = defaultState();
    state.grade[key] = 1;
    assert.equal(S.shouldSourceDirect(state), false, key);
  }
});

ok('LGG lift/gamma/gain 任一非中性 → false', () => {
  for (const key of G.LGG_KEYS) {
    const state = defaultState();
    state.lgg[key] = key.startsWith('lift') ? 0.01 : 1.01;
    assert.equal(S.shouldSourceDirect(state), false, key);
  }
});

ok('四通道曲线任一控制点离开 y=x → false', () => {
  for (const ch of ['rgb', 'r', 'g', 'b']) {
    const state = defaultState();
    state.curves[ch][3] = 0.4;   // 第 2 个点的 y
    assert.equal(S.shouldSourceDirect(state), false, ch);
  }
});

ok('HSL 任一非中性 → false', () => {
  const state = defaultState();
  state.hsl.bands[0].sat = 10;
  assert.equal(S.shouldSourceDirect(state), false);
});

ok('局部调整 ev/temp/sat 任一非 0 → false', () => {
  for (const key of ['ev', 'temp', 'sat']) {
    const state = defaultState();
    state.local.active = true;
    state.local[key] = 0.1;
    assert.equal(S.shouldSourceDirect(state), false, key);
  }
});

ok('局部调整开着但三量全 0（视觉恒等）→ true', () => {
  const state = defaultState();
  state.local.active = true;
  assert.equal(S.shouldSourceDirect(state), true);
});

ok('前期会被直出跳过的效果任一开启 → false', () => {
  const changes = [
    ['scene_latitude_active', true],
    ['exposure_compensation_ev', 0.5],
    ['lens_blur_um', 5],
    ['density_curve_gamma', 1.2],
    ['extended_dynamic_range', true],
    ['camera_filter', 'w8']
  ];
  for (const [key, value] of changes) {
    const state = defaultState();
    state.shoot[key] = value;
    assert.equal(S.shouldSourceDirect(state), false, key);
  }
});

ok('滤镜 + 密度 0（选了滤镜但光学恒等）→ true', () => {
  const state = defaultState();
  state.shoot.camera_filter = 'w8';
  state.shoot.camera_filter_density = 0;
  assert.equal(S.shouldSourceDirect(state), true);
});

ok('滤镜 + 密度 0.5（部分浓度仍改变成像）→ false', () => {
  const state = defaultState();
  state.shoot.camera_filter = 'w8';
  state.shoot.camera_filter_density = 0.5;
  assert.equal(S.shouldSourceDirect(state), false);
});

// --- 源码接线：键名与调用点必须在 -------------------------------------------
const engineParams = readFileSync(join(ROOT, 'engine-ohos/upstream/engine/src/core/params.cpp'), 'utf8');
ok('引擎 schema 注册了 io.source_direct（默认 false）', () => {
  assert.match(engineParams, /"source_direct",\s+"io\.source_direct",\s+B, SHOOT, false/);
});
ok('引擎 bool_slot 能写到 io.source_direct', () => {
  assert.match(engineParams, /path == "io\.source_direct"\) return &p\.io\.source_direct/);
});
const pipeline = readFileSync(join(ROOT, 'engine-ohos/upstream/engine/src/pipeline/pipeline.cpp'), 'utf8');
ok('pipeline 的 film/print 都检查 io.source_direct', () => {
  assert.match(pipeline, /if \(params_\.io\.source_direct\) return run_source_direct/);
  assert.ok((pipeline.match(/if \(params_\.io\.source_direct\) \{/g) || []).length >= 2);
});
ok('直出判据不看 auto_exposure_method（无胶片下它是无效的死控件）', () => {
  const pure = readFileSync(join(ROOT, 'app/entry/src/main/ets/model/sourceDirect.ets'), 'utf8');
  assert.ok(!pure.includes('auto_exposure_method'));
});
ok('直出矩阵节点有 Timer（进度不再停在 50–67% 后跳满）', () => {
  // Slice at function boundaries like the run_print check below instead of
  // matching anywhere in the file: the Timer must sit *inside*
  // run_source_direct, immediately before the direct matmul3 node. That keeps
  // the proof at the call site even if another function ever grows a
  // same-named timer.
  const sig = 'bool Pipeline::run_source_direct(';
  const from = pipeline.indexOf(sig);
  assert.ok(from > 0, sig);
  const nextFn = pipeline.indexOf('\nbool Pipeline::', from + sig.length);
  const tail = pipeline.indexOf('\n#undef SPK_NODE', from + sig.length);
  const end = nextFn > 0 ? nextFn : (tail > 0 ? tail : pipeline.length);
  assert.ok(end > from, sig + '：找不到函数结尾');
  const body = pipeline.slice(from, end);
  const timer = body.indexOf('Timer t(this, "source_direct.rgb");');
  const matmul = body.indexOf('SPK_NODE(matmul3(');
  assert.ok(timer > 0, 'run_source_direct 缺少 source_direct.rgb Timer');
  assert.ok(matmul > timer, 'Timer 不在 matmul3 直出矩阵节点之前/相邻位置');
  // v0.59.10：编码判据必须只看 `output_cctf_encoding`，不能再挂在矩阵/解码开关上。
  // 曾经的写法 `if (source_direct_transform_) { matmul3; if (output_cctf_encoding) cctf }`
  // 让 App 的 sRGB→sRGB 配置整段跳过编码，线性值被当成编码值量化（整幅暗一档）。
  const cctf = body.indexOf('if (params_.io.output_cctf_encoding) {');
  assert.ok(cctf > 0, 'run_source_direct 缺少 output_cctf_encoding 编码节点');
  assert.ok(cctf > matmul, '编码节点应在直出矩阵之后');
  // 旧形状是 `if (source_direct_transform_) { matmul3; if (output_cctf_encoding) cctf }`，
  // 所以「函数体里不能再出现 source_direct_transform_」比只看两节点之间的片段更准：
  // 那个 guard 在 matmul3 之前，按片段切是抓不到的。
  assert.ok(!/source_direct_transform_/.test(body),
    '编码节点不能嵌在 source_direct_transform_ 分支里（同空间时会被跳过）');
  assert.match(body, /if \(source_direct_matrix_\) \{/,
    '矩阵节点应只看 source_direct_matrix_（空间不同才跑）');
  assert.ok(!/input_cctf_decoding/.test(body.slice(matmul, cctf)),
    '编码判据不能看 input_cctf_decoding（解码后同样需要编码输出）');
  assert.match(pipeline, /source_direct_matrix_\s*=\s*\n?\s*params_\.io\.input_color_space != params_\.io\.output_color_space/,
    '直出矩阵判据应只看输入/输出空间是否相同');
  // run_film early-returns into run_source_direct before any print stage runs,
  // so this Timer fires ahead of run_print.
  assert.ok(pipeline.indexOf('bool Pipeline::run_print(') > from,
    'run_source_direct 应先于 run_print 定义');
  assert.match(pipeline, /if \(params_\.io\.source_direct\) return run_source_direct\(in, out, progress, error\);/);
});
ok('run_source_direct 用 overscan 口径的 pitch，且在 node_overscan 之前赋值', () => {
  const sig = 'bool Pipeline::run_source_direct(';
  const from = pipeline.indexOf(sig);
  assert.ok(from > 0, sig);
  const nextFn = pipeline.indexOf('\nbool Pipeline::', from + sig.length);
  const tail = pipeline.indexOf('\n#undef SPK_NODE', from + sig.length);
  const end = nextFn > 0 ? nextFn : (tail > 0 ? tail : pipeline.length);
  const body = pipeline.slice(from, end);
  const pitch = body.indexOf('pixel_size_um_ = long_mm * 1000.0 / double(source_long_edge_);');
  const gate = body.indexOf('overscan_gate_long_mm()');
  const over = body.indexOf('SPK_NODE(node_overscan(cur, next, error));');
  const light = body.indexOf('SPK_NODE(node_overscan_light(cur, next, error));');
  const matmul = body.indexOf('SPK_NODE(matmul3(');
  assert.ok(pitch > 0, 'run_source_direct 缺少 pixel_size_um_ 赋值');
  assert.ok(gate > 0 && gate < pitch, 'pitch 没走 overscan_gate_long_mm()（边框画布尺寸会错）');
  assert.ok(over > pitch, 'node_overscan 不在 pitch 赋值之后');
  assert.ok(light > over, '缺 node_overscan_light（齿孔不会被冲白）');
  assert.ok(matmul > light, 'overscan 节点必须在直出矩阵之前（线性场景曝光域）');
  assert.match(body, /overscan_wanted\(\) \|\| params_\.film_render\.date_imprint\.active/);
});

ok('build 的直出分支把 overscan / 日期背印计入 node_count', () => {
  const start = pipeline.indexOf('node_count_ = 0;');
  const stop = pipeline.indexOf('built_ = true;', start);
  assert.ok(start > 0 && stop > start, '找不到 build() 的 node_count 段');
  const block = pipeline.slice(start, stop);
  assert.match(block,
    /overscan\.active[\s\S]{0,120}date_imprint\.active[\s\S]{0,40}\? 1 : 0/);
  assert.match(block, /node_count_ \+= params_\.film_render\.overscan\.active \? 1 : 0;\s*\/\/ overscan_light/);
});

// v0.59.10 回归守卫：矩阵与编码必须是**两条独立计数行**。0.59.0 把两者合成
// `input_cctf_decoding || 空间不同` 一个判据，正是「直出高光崩坏」的根因；
// 若将来有人把它们并回一个条件，这里会立刻红，而不是等真机验收。
ok('build 的直出分支把矩阵与编码分开计数（v0.59.10 缺陷根因守卫）', () => {
  const start = pipeline.indexOf('node_count_ = 0;');
  const stop = pipeline.indexOf('built_ = true;', start);
  assert.ok(start > 0 && stop > start, '找不到 build() 的 node_count 段');
  const block = pipeline.slice(start, stop);
  assert.match(block, /node_count_ \+= source_direct_matrix_ \? 1 : 0;/,
    '矩阵节点必须单独按 source_direct_matrix_ 计数');
  assert.match(block, /node_count_ \+= params_\.io\.output_cctf_encoding \? 1 : 0;/,
    '编码节点必须单独按 output_cctf_encoding 计数（不能并进矩阵判据）');
});

ok('run_print/run_print_striped 的直出早退在 pitch 校验之后', () => {
  for (const sig of ['bool Pipeline::run_print(const Image& cmy',
    'bool Pipeline::run_print_striped(const Image& cmy']) {
    const from = pipeline.indexOf(sig);
    assert.ok(from > 0, sig);
    // Cut at the next top-level function (or the file's tail), not at a fixed
    // width: a longer comment above the function used to push the pitch check
    // out of the 1400-character window and turn this into a false red.
    const nextFn = pipeline.indexOf('\nbool Pipeline::', from + sig.length);
    const tail = pipeline.indexOf('\n#undef SPK_NODE', from + sig.length);
    const end = nextFn > 0 ? nextFn : (tail > 0 ? tail : pipeline.length);
    assert.ok(end > from, sig + '：找不到函数结尾');
    const body = pipeline.slice(from, end);
    const pitch = body.indexOf('pixel_size_um_ <= 0.0');
    const direct = body.indexOf('if (params_.io.source_direct)');
    assert.ok(pitch > 0 && direct > pitch, sig + '：直出分支仍在校验之前');
  }
});

const vm = readFileSync(join(ROOT, 'app/entry/src/main/ets/viewmodels/EditorVM.ets'), 'utf8');
ok('EditorVM 引用了 shouldSourceDirect 与 source_direct 键', () => {
  assert.match(vm, /shouldSourceDirect/);
  assert.match(vm, /"source_direct"/);
});
ok('EditorVM 把 source_direct 纳入「能不能跳过重建」的判据', () => {
  assert.match(vm, /committedSourceDirect/);
});
ok('新会话基线把 source_direct 归零（否则新会话会漏发 true）', () => {
  const from = vm.indexOf('private resetPrintBaseline(');
  assert.ok(from > 0);
  const body = vm.slice(from, from + 900);
  assert.match(body, /this\.committedSourceDirect = false;/);
});

// --- 直出态下「测光方式」是死控件：UI 必须降透明度并只解释原因 ----------------
ok('EditorVM 暴露 sourceDirectActive()，直接返回 sourceDirectWanted()', () => {
  const from = vm.indexOf('sourceDirectActive(): boolean {');
  assert.ok(from > 0, '缺少 sourceDirectActive()');
  const end = vm.indexOf('\n  }', from);
  assert.ok(end > from, '找不到 sourceDirectActive() 结尾');
  const body = vm.slice(from, end);
  assert.match(body, /return this\.sourceDirectWanted\(\);/);
  assert.ok(!body.includes('committedSourceDirect'), '应取草稿判定，不取已提交值');
});

const page = readFileSync(
  join(ROOT, 'app/entry/src/main/ets/pages/S2Editor.ets'), 'utf8');
const meterFrom = page.indexOf('exposureMethodRow() {');
const meterTo = page.indexOf('cameraFilterRow() {', meterFrom);
const meterBody = meterFrom >= 0 && meterTo > meterFrom ? page.slice(meterFrom, meterTo) : '';
ok('直出态测光药丸降透明度（0.35）并走 toast 分支', () => {
  assert.ok(meterBody, '找不到 exposureMethodRow 函数体');
  assert.match(meterBody, /\.opacity\(this\.vm\.sourceDirectActive\(\) \? 0\.35 : 1\)/);
  const branchAt = meterBody.indexOf('if (this.vm.sourceDirectActive()) {');
  assert.ok(branchAt > 0, '缺少 sourceDirectActive 分支');
  const toastAt = meterBody.indexOf(
    "promptAction.showToast({ message: '默认状态直出，改动任一参数后可选测光方式' });");
  assert.ok(toastAt > branchAt, '直出分支没有 toast');
  const branch = meterBody.slice(branchAt, meterBody.indexOf('return;', branchAt));
  assert.ok(!branch.includes("setShootDraft('auto_exposure_method'"), '直出分支仍在提交测光方式');
  assert.ok(!branch.includes('commitShoot()'), '直出分支仍在提交');
});
ok('非直出态仍按原路径提交 auto_exposure_method + commitShoot()', () => {
  const draftAt = meterBody.indexOf("this.vm.setShootDraft('auto_exposure_method', opt.id);");
  assert.ok(draftAt > 0, '非直出态不再设置测光方式');
  const tail = meterBody.slice(draftAt, draftAt + 160);
  assert.match(tail, /this\.vm\.commitShoot\(\);/);
  const tapAt = meterBody.indexOf('if (!this.tapAllowed(`meter:${opt.id}`)) return;');
  assert.ok(tapAt > 0 && tapAt < draftAt, 'tapAllowed 仍须在提交之前');
});

// --- DNG / DI 导出：直出会话必须回到旧的负片路径 -------------------------------
const engineCpp = readFileSync(
  join(ROOT, 'engine-ohos/upstream/engine/src/pipeline/engine.cpp'), 'utf8');
const diFrom = engineCpp.indexOf('spk_status spk_render_digital_intermediate(');
const diBody = diFrom >= 0 ? engineCpp.slice(diFrom, diFrom + 7000) : '';
ok('DI/DNG 导出函数存在', () => assert.ok(diFrom >= 0));
ok('DI 导出强制导出管线 source_direct=false', () => {
  assert.match(diBody, /const bool direct_canvas = session->params\.io\.source_direct;/);
  assert.match(diBody, /params\.io\.source_direct = false;/);
});
ok('直出会话不复用已编码的缓存负片，改用导出管线重跑 run_film', () => {
  assert.match(diBody, /if \(ok && direct_canvas\) \{/);
  assert.match(diBody, /pipeline\.run_film\(tier_source, negative/);
});
ok('直出会话的 DI 回包标记负片未命中缓存', () => {
  assert.match(diBody, /out->negative_was_cached = direct_canvas \? 0 : 1;/);
});

// `prepare_lut` serves the legacy `spk_preview_stock_lut` / `spk_export_di`
// pair (the app calls neither). On a direct session its cached negative is the
// encoded source, so it must render a real one -- the same way the DI export
// does -- rather than index a LUT with a display-encoded frame.
const prepareFrom = engineCpp.indexOf('const PrintLut* prepare_lut(');
const prepareEnd = prepareFrom >= 0 ? engineCpp.indexOf('\n}', prepareFrom) : -1;
const prepareBody = prepareFrom >= 0 ? engineCpp.slice(prepareFrom, prepareEnd) : '';
ok('prepare_lut 在直出会话上重跑真实负片（与 DI 导出同法）', () => {
  assert.ok(prepareFrom >= 0);
  assert.match(prepareBody, /if \(session->params\.io\.source_direct\) \{/);
  assert.match(prepareBody, /params\.io\.source_direct = false;/);
  assert.match(prepareBody, /pipeline\.run_film\(tier_source, negative/);
});
ok('prepare_lut 的两个旧入口都不再谎报负片命中缓存', () => {
  const hits = engineCpp.match(
    /out->negative_was_cached = session->params\.io\.source_direct \? 0 : 1;/g) || [];
  assert.equal(hits.length, 2);
});

const napi = readFileSync(join(ROOT, 'app/entry/src/main/cpp/napi_export.cpp'), 'utf8');
ok('DNG 写盘器仍按 Cineon 解码，且取的是 DI 渲染结果', () => {
  assert.match(napi, /opt\.decode_cineon = true;/);
  const calls = (napi.match(/spk_render_digital_intermediate\(/g) || []).length;
  assert.ok(calls >= 2, 'DI TIFF + DNG 两条导出都应走 DI 渲染');
});
ok('.cube 导出只读引擎烘焙的 LUT 表，不渲染图像、不受 source_direct 影响', () => {
  const from = napi.indexOf('napi_value ExportCube(');
  assert.ok(from > 0);
  const body = napi.slice(from, from + 4000);
  assert.match(body, /spk_print_lut_table\(g_engine, stock/);
  assert.ok(!body.includes('spk_render'));
  assert.ok(!body.includes('negative'));
});

// --- 批量导出：全默认配方与画布同一口径 ---------------------------------------
const batch = readFileSync(
  join(ROOT, 'app/entry/src/main/ets/services/batchExport.ets'), 'utf8');
ok('批量会话带 source_direct（开图参数 + 全量 delta）', () => {
  assert.match(batch, /import \{ shouldSourceDirect \} from '\.\.\/model\/sourceDirect';/);
  assert.match(batch, /source_direct: direct,/);
  assert.match(batch, /sourceDirect: direct/);
});
ok('批量判定复用 shouldSourceDirect，且覆盖配方的印相/调色/边框/局部/前期', () => {
  const from = batch.indexOf('private sourceDirect(');
  assert.ok(from > 0);
  const body = batch.slice(from, from + 1400);
  assert.match(body, /shouldSourceDirect\(\{/);
  for (const key of ['noFilm:', 'paperId:', 'frame:', 'print:', 'neutralManual:',
    'grade:', 'lgg:', 'curves:', 'hsl:', 'local:', 'shoot:']) {
    assert.ok(body.includes(key), key);
  }
});
ok('RenderParams 接受 source_direct', () => {
  const types = readFileSync(
    join(ROOT, 'app/entry/src/main/ets/model/types.ets'), 'utf8');
  assert.match(types, /source_direct\?: boolean;/);
});

console.log(`\n${passed} passed, ${fails.length} failed`);
if (fails.length) {
  for (const f of fails) console.log(' - ' + f);
  process.exit(1);
}
