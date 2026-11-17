// 做什么：钉住 v0.48.3 的两条纯函数规则——
//   ② FR-141 读数输入解析（parseUiInput：容忍单位/符号、越界夹到 min/max 并给提示）
//   ④ FR-140 材料兼容闸（ensureCompatiblePaper：不兼容 → 该胶片的默认相纸 + 中文原因）
// 为什么：这两条都决定「用户输入/配方里的非法组合会不会被送进引擎」，而 UI 层只能看现象。
// 依赖：run.sh 已把 model/printParams.ets、model/materials.ets 拷成 .build/*.ts。
import assert from 'node:assert/strict';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const load = (f) => import(pathToFileURL(join(HERE, '.build', f)).href);
const P = await load('printParams.ts');
const M = await load('materials.ts');

let pass = 0;
const fails = [];
function ok(name, fn) {
  try { fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { fails.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
}

// ---- ② FR-141：读数输入解析（3 条） ----
const expo = P.specOf('print_exposure');
const mshift = P.specOf('m_filter_shift');

ok('FR-141 读数解析：带单位/乘号的文本也能取到数字（1.05× → 1.05，65 CC → 40 夹取）', () => {
  const a = P.parseUiInput(expo, '1.05×');
  assert.equal(a.ok, true);
  assert.equal(a.value, 1.05);
  assert.equal(a.clamped, false);
  // M 滤镜量程 −40…40，输入 65 必须夹到 40（而不是拒收）
  const b = P.parseUiInput(mshift, '65 CC');
  assert.equal(b.ok, true);
  assert.equal(b.value, 40);
  assert.equal(b.clamped, true);
});

ok('FR-141 读数解析：越界值夹到 min/max 且 message 带夹取后的读数', () => {
  const low = P.parseUiInput(expo, '0.10');
  assert.equal(low.ok, true);
  assert.equal(low.value, expo.min);
  assert.equal(low.clamped, true);
  assert.ok(low.message.includes(P.formatUi(expo, expo.min)), `message=${low.message}`);
  const high = P.parseUiInput(expo, '9.9');
  assert.equal(high.value, expo.max);
  assert.equal(high.clamped, true);
  assert.ok(high.message.includes(P.formatUi(expo, expo.max)), `message=${high.message}`);
});

ok('FR-141 读数解析：空串/非数字不可提交（ok=false 且带范围提示）', () => {
  for (const text of ['', '   ', 'abc', '×']) {
    const r = P.parseUiInput(expo, text);
    assert.equal(r.ok, false, `text=${JSON.stringify(text)} 不应通过`);
    assert.ok(r.message.length > 0, '必须给提示');
  }
  // 边界内输入不产生 clamped 提示
  const mid = P.parseUiInput(expo, '1.00');
  assert.equal(mid.clamped, false);
  assert.equal(mid.message, '');
});

// ---- ④ FR-140：材料兼容闸（3 条） ----
ok('FR-140 兼容闸：Tri-X 400 × 彩纸 → 自动切 Multigrade IV RC 并说明原因', () => {
  const r = M.ensureCompatiblePaper('kodak_tri_x_400', 'kodak_portra_endura');
  assert.equal(r.changed, true);
  assert.equal(r.paperId, 'ilford_multigrade_iv_rc');
  assert.equal(r.message, '「Tri-X 400」不支持彩纸，已切到 Multigrade IV RC');
});

ok('FR-140 兼容闸：合法组合原样返回（不改写、不出提示）', () => {
  const bw = M.ensureCompatiblePaper('kodak_tri_x_400', 'ilford_multigrade_iv_rc');
  assert.deepEqual(bw, { paperId: 'ilford_multigrade_iv_rc', changed: false, message: '' });
  const color = M.ensureCompatiblePaper('kodak_portra_400', 'kodak_portra_endura');
  assert.deepEqual(color, { paperId: 'kodak_portra_endura', changed: false, message: '' });
  // 无胶片（none）任何相纸都只是「纸 + 印相」，全兼容
  const none = M.ensureCompatiblePaper('none', 'kodak_portra_endura');
  assert.equal(none.changed, false);
});

ok('FR-140 兼容闸：彩色胶片 × 黑白纸 → 切回该胶片的默认彩纸；不存在的相纸也兜底', () => {
  const r = M.ensureCompatiblePaper('kodak_portra_400', 'ilford_multigrade_iv_rc');
  assert.equal(r.changed, true);
  assert.equal(r.paperId, M.defaultPaperFor(M.findFilm('kodak_portra_400')).id);
  assert.equal(r.message, '「Portra 400」不支持黑白纸，已切到 Portra Endura');
  const missing = M.ensureCompatiblePaper('kodak_tri_x_400', 'not_a_paper');
  assert.equal(missing.changed, true);
  assert.equal(missing.paperId, 'ilford_multigrade_iv_rc');
});

// ---- 反转片 scan_film（v0.59.12）：profile type=positive 必须让引擎跳过负片→相纸印相 ----
ok('反转片判定：Velvia / Kodachrome / Ektachrome / Provia 为 true', () => {
  for (const id of ['fujifilm_velvia_100', 'kodak_kodachrome_64',
    'kodak_ektachrome_100', 'fujifilm_provia_100f']) {
    assert.equal(M.isPositiveFilmId(id), true, `${id} 应为反转片`);
  }
});

ok('反转片判定：负片 / 电影负片 / 无胶片 / 印片正片为 false', () => {
  for (const id of ['kodak_portra_400', 'cinestill_800t', 'none',
    'kodak_2383', 'kodak_2393', 'not_a_film']) {
    assert.equal(M.isPositiveFilmId(id), false, `${id} 不应算反转片`);
  }
});

console.log(`\ncompat.test: ${pass} passed, ${fails.length} failed`);
if (fails.length > 0) {
  console.error(`FAILED: ${fails.join(', ')}`);
  process.exit(1);
}
