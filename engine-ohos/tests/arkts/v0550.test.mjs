// 做什么：FR-30「局部调色」的门禁（引擎 shader / 参数表 / 模型 / UI 四处必须一起动）。
// 为什么：局部色温、饱和与局部曝光共用一张蒙版和同一个权重，任何一处漏接都是
//         「界面上有滑杆、画面不动」；而中性态又必须是**逐字节**的旧画面
//         （拿掉一条 `temp != 0.0` 分支就会让所有老配方的片子变一点点颜色）。
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '../../..');
const read = (p) => readFileSync(join(ROOT, p), 'utf8');

const L = await import(pathToFileURL(join(HERE, '.build', 'localAdjust.ts')).href);
const CPP = read('app/entry/src/main/cpp/napi_session.cpp');
const ENGINE_CPP = read('engine-ohos/upstream/engine/src/core/params.cpp');
const ENGINE_HPP = read('engine-ohos/upstream/engine/src/core/params.hpp');
const PIPELINE = read('engine-ohos/upstream/engine/src/pipeline/pipeline.cpp');
const COMP = read('engine-ohos/upstream/engine/src/shaders/vulkan/spk_local_mask_apply.comp');
const CHIPS = read('app/entry/src/main/ets/model/chipKeys.ets');
const ED = read('app/entry/src/main/ets/pages/S2Editor.ets');
const VM = read('app/entry/src/main/ets/viewmodels/EditorVM.ets');
const RAWFILE_SPV = read('app/entry/src/main/resources/rawfile/spk/vulkan/spk_local_mask_apply.spv', 'latin1');
const BUILD_SPV = read('engine-ohos/build-verify/arm64/engine/resources/vulkan/spk_local_mask_apply.spv',
  'latin1');

let pass = 0;
const fails = [];
function ok(name, fn) {
  try { fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { fails.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
}
function eq(a, b, label) { assert.deepStrictEqual(a, b, label); }

console.log('\n1. 引擎：参数表 + 恒等判据');

ok('参数表有 local_adjust_temp / local_adjust_sat，范围 ±1', () => {
  assert.match(ENGINE_CPP, /\{"local_adjust_temp",\s+"io\.local_adjust_temp",\s+F, SHOOT, true, -1\.0, 1\.0, false\}/);
  assert.match(ENGINE_CPP, /\{"local_adjust_sat",\s+"io\.local_adjust_sat",\s+F, SHOOT, true, -1\.0, 1\.0, false\}/);
});
ok('字段能被 find_field 找到（否则 set_params 静默丢弃）', () => {
  assert.match(ENGINE_CPP, /if \(path == "io\.local_adjust_temp"\) return &p\.io\.local_adjust_temp;/);
  assert.match(ENGINE_CPP, /if \(path == "io\.local_adjust_sat"\) return &p\.io\.local_adjust_sat;/);
  assert.match(ENGINE_HPP, /double local_adjust_temp = 0\.0;/);
  assert.match(ENGINE_HPP, /double local_adjust_sat = 0\.0;/);
});
ok('中性判据同时看曝光与两个颜色轴（否则只有色温时整段旁路）', () => {
  assert.match(PIPELINE, /const bool colour_neutral = io\.local_adjust_temp == 0\.0 && io\.local_adjust_sat == 0\.0;/);
  assert.match(PIPELINE, /\(io\.local_adjust_ev == 0\.0 && colour_neutral\)/);
});
ok('参数数组扩到 11 个 float，颜色两轴在末尾', () => {
  assert.match(PIPELINE, /const float p\[11\] = /);
  assert.match(PIPELINE, /float\(io\.local_adjust_temp\), float\(io\.local_adjust_sat\)\};/);
});

console.log('\n2. kernel：颜色只在非零时进入');

ok('kernel 读 p[9] / p[10]', () => {
  assert.match(COMP, /float temp = parameters\.value\[9\];/);
  assert.match(COMP, /float sat = parameters\.value\[10\];/);
});
ok('两个颜色分支都以「参数严格等于 0 就跳过」开头', () => {
  assert.match(COMP, /if \(temp != 0\.0\) \{/);
  assert.match(COMP, /if \(sat != 0\.0\) \{/);
});
ok('权重与增益共用同一个蒙版 w（不是单独再算一次）', () => {
  assert.match(COMP, /float t = temp \* w \* 0\.2;/);
  assert.match(COMP, /float k = 1\.0 \+ sat \* w;/);
});
ok('饱和度绕 luma 走，系数是 Rec.709', () => {
  assert.match(COMP, /vec3\(0\.2126, 0\.7152, 0\.0722\)/);
});
ok('rawfile 里的 SPIR-V 与刚编译的一致（防旧 kernel 打新包）', () => {
  assert.equal(RAWFILE_SPV.length, BUILD_SPV.length);
  assert.equal(RAWFILE_SPV === BUILD_SPV, true);
});

console.log('\n3. 模型：取值 / 夹取 / 全量与增量 JSON');

ok('默认中性且带两个新字段', () => {
  eq(L.NEUTRAL_LOCAL_ADJUST.temp, 0);
  eq(L.NEUTRAL_LOCAL_ADJUST.sat, 0);
});
ok('两个新滑杆在规格表里，范围 ±1', () => {
  const temp = L.localSpecOf('temp');
  const sat = L.localSpecOf('sat');
  eq(temp.label, '局部色温');
  eq(sat.label, '局部饱和');
  eq([temp.min, temp.max], [-1, 1]);
  eq([sat.min, sat.max], [-1, 1]);
});
ok('读数带符号百分比', () => {
  eq(L.localValueText('temp', -0.35), '-35%');
  eq(L.localValueText('sat', 0.5), '+50%');
});
ok('读回夹到 ±1，脏数据回 0', () => {
  const n = L.normalizeLocalAdjust({ active: true, shape: 0, centerX: 0.5, centerY: 0.5, angle: 0,
    length: 0.5, feather: 0.3, ev: 0, temp: 9, sat: -9 });
  eq([n.temp, n.sat], [1, -1]);
  const old = L.normalizeLocalAdjust({ active: true, shape: 0, centerX: 0.5, centerY: 0.5, angle: 0,
    length: 0.5, feather: 0.3, ev: 0 });
  eq([old.temp, old.sat], [0, 0]);
});
ok('开局部时全量 JSON 带两个键；只改色温时增量只发那个键', () => {
  const on = L.withLocalAdjust(L.NEUTRAL_LOCAL_ADJUST, 'active', true);
  const full = JSON.parse(L.localJson(on));
  eq([full.local_adjust_temp, full.local_adjust_sat], [0, 0]);
  const next = L.withLocalAdjust(on, 'temp', 0.4);
  const delta = JSON.parse(L.localDelta(next, on));
  eq(Object.keys(delta), ['local_adjust_temp']);
  eq(delta.local_adjust_temp, 0.4);
});
ok('只开色温（曝光 0）也算「改过」：delta 不为空', () => {
  const on = L.withLocalAdjust(L.NEUTRAL_LOCAL_ADJUST, 'active', true);
  const next = L.withLocalAdjust(on, 'sat', -0.5);
  assert.notEqual(L.localDelta(next, on), '{}');
});

console.log('\n4. UI：chip 与滑杆接线');

ok('chipKeys 有 local_temp / local_sat 两条', () => {
  assert.match(CHIPS, /export const CHIP_LOCAL_TEMP = 'local_temp';/);
  assert.match(CHIPS, /export const CHIP_LOCAL_SAT = 'local_sat';/);
  assert.match(CHIPS, /new ChipEntry\(CHIP_LOCAL_TEMP, '局部色温'\)/);
  assert.match(CHIPS, /new ChipEntry\(CHIP_LOCAL_SAT, '局部饱和'\)/);
});
ok('S2Editor 两个 chip 都接到 localSlider 上', () => {
  assert.match(ED, /this\.localSlider\('temp'\)/);
  assert.match(ED, /this\.localSlider\('sat'\)/);
  assert.match(ED, /CHIP_LOCAL_TEMP,/);
  assert.match(ED, /CHIP_LOCAL_SAT,/);
});
ok('EditorVM 的取值与归零目标都认得两个新键', () => {
  assert.match(VM, /if \(key === 'temp'\) return this\.localAdjust\.temp;/);
  assert.match(VM, /if \(key === 'sat'\) return this\.localAdjust\.sat;/);
  assert.match(VM, /if \(key === 'temp'\) return NEUTRAL_LOCAL_ADJUST\.temp;/);
  assert.match(VM, /if \(key === 'sat'\) return NEUTRAL_LOCAL_ADJUST\.sat;/);
});

console.log(`\n${fails.length === 0 ? 'PASS' : 'FAIL'} ${pass}/${pass + fails.length}`);
if (fails.length > 0) {
  console.log('未通过：\n  - ' + fails.join('\n  - '));
  process.exit(1);
}
console.log('ALL OK (FR-30 local colour)');
