// 做什么：A2 透视（梯形校正）全链契约测试 ——
//   ① 中性判据（identity = 不存字段 / 不改配方字节）；
//   ② 配方 JSON 与 delta 的形状（8 键 identity 也发 / 老配方容忍 / 非法 quad 归一）；
//   ③ 自动内接裁切（闭式解 / 退化 / 与用户裁切框求交 / 幂等）；
//   ④ 与片门取景 `planGateFrame()` 的组合（烘片门后 quad 重表达）；
//   ⑤ UI 坐标链（源帧 ↔ 显示帧 ↔ 裁切框内，拖角必合法且与视图严格互逆）；
//   ⑥ 源码接线（EditorVM / batchExport / 页面 / chip 表）。
// 为什么：8 个键跨 ArkTS → JSON → 配方 → taskpool → NAPI → params.cpp → node_geometry，
//   错一个不会有异常，只会「看起来校正了但成片有黑角 / 手柄拖不动」；闭式解与几何约束
//   在 Node 上两秒就能验，而真机一轮要十几分钟。
// 跑法：node engine-ohos/tests/arkts/perspective.test.mjs
//       （.build/perspective/*.ts 由本文件自己生成，不依赖 run.sh 先跑过）
import assert from 'node:assert/strict';
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '../../..');
const MODEL = join(ROOT, 'app/entry/src/main/ets/model');
const ETS = join(ROOT, 'app/entry/src/main/ets');
const BUILD = join(HERE, '.build', 'perspective');
mkdirSync(BUILD, { recursive: true });

/** 拷 model/*.ets 成 .ts：补相对 import 的扩展名，interface 的 value import 改成 `import type`。 */
function load(name) {
  const src = readFileSync(join(MODEL, `${name}.ets`), 'utf8')
    .replace(/from '\.\/([A-Za-z0-9_]+)'/g, "from './$1.ts'")
    .replace(/^import \{ (SliderSpec|FilmStock) \}/m, 'import type { $1 }');
  writeFileSync(join(BUILD, `${name}.ts`), src);
  return pathToFileURL(join(BUILD, `${name}.ts`)).href;
}
function src(rel) { return readFileSync(join(ETS, rel), 'utf8'); }
const GEO_WORKER = src('viewmodels/editorGeoPreviewWorker.ets').replace(/\r\n/g, '\n');

for (const n of ['frameParams', 'paramSpec', 'perspectiveMath', 'geometryParams']) load(n);
const PM = await import(pathToFileURL(join(BUILD, 'perspectiveMath.ts')).href);
const G = await import(pathToFileURL(join(BUILD, 'geometryParams.ts')).href);
const GATE = await import(load('gateCrop'));

let pass = 0;
const fails = [];
function ok(name, fn) {
  try { fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { fails.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
}
const near = (a, b, eps = 1e-9) => Math.abs(a - b) <= eps;
const FULL = { x: 0, y: 0, w: 1, h: 1 };
const geo = (o = {}) => Object.assign({ quarterTurns: 0, rotationDeg: 0, flipH: false, flipV: false,
  crop: FULL, lockGate: true }, o);
const K = (tl, tr, br, bl) => ({
  tl: { x: tl[0], y: tl[1] }, tr: { x: tr[0], y: tr[1] },
  br: { x: br[0], y: br[1] }, bl: { x: bl[0], y: bl[1] }
});
// 温和的梯形：上边内收 5%，下边不动（手柄内收 < 0.1 的典型用户操作）。
const WARP = K([0.05, 0.02], [0.95, 0.0], [1.0, 1.0], [0.0, 0.98]);
/** KeystoneCorners → perspectiveMath 的扁平 PersQuad。 */
const flat = (k) => ({
  tl_x: k.tl.x, tl_y: k.tl.y, tr_x: k.tr.x, tr_y: k.tr.y,
  br_x: k.br.x, br_y: k.br.y, bl_x: k.bl.x, bl_y: k.bl.y
});
/** 射线法：点是否在凸多边形内（含边）。测试专用，不引用被测源码。 */
function pointInPoly(p, poly) {
  let inside = false;
  for (let i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    const a = poly[i];
    const b = poly[j];
    const cross = (p.x - b.x) * (a.y - b.y) - (p.y - b.y) * (a.x - b.x);
    const onEdge = Math.abs(cross) <= 1e-9;
    if (onEdge) return true;
    const intersect = (a.y > p.y) !== (b.y > p.y) &&
      p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x;
    if (intersect) inside = !inside;
  }
  return inside;
}

// ---------------------------------------------------------------------------
console.log('\n1. 中性判据：identity = 不存字段');
ok('identityKeystone() 四角 = 单位方框，isKeystoneIdentity 认', () => {
  const k = G.identityKeystone();
  assert.deepEqual(k, K([0, 0], [1, 0], [1, 1], [0, 1]));
  assert.equal(G.isKeystoneIdentity(k), true);
  assert.equal(G.isKeystoneIdentity(undefined), true);
});
ok('clampGeometry 把 identity quad 归一成 undefined（配方字节兼容）', () => {
  const g = G.clampGeometry(geo({ keystone: G.identityKeystone() }));
  assert.equal(g.keystone, undefined);
  assert.equal(Object.prototype.hasOwnProperty.call(g, 'keystone'), false);
});
ok('clampGeometry 保留非 identity quad（值原样）', () => {
  const g = G.clampGeometry(geo({ keystone: WARP }));
  assert.ok(g.keystone !== undefined);
  assert.ok(near(g.keystone.tl.x, 0.05));
});
ok('isNeutralGeometry：带 quad 不再中性（第二层专用项才启用）', () => {
  assert.equal(G.isNeutralGeometry(geo()), true);
  assert.equal(G.isNeutralGeometry(geo({ keystone: WARP })), false);
  assert.equal(G.isNeutralGeometry(geo({ keystone: G.identityKeystone() })), true);
});
ok('sameGeometry 感知 quad（撤销/重做判定不会漏）', () => {
  assert.equal(G.sameGeometry(geo({ keystone: WARP }), geo({ keystone: WARP })), true);
  assert.equal(G.sameGeometry(geo({ keystone: WARP }), geo()), false);
  assert.equal(G.sameGeometry(geo({ keystone: G.identityKeystone() }), geo()), true);
});
ok('非法 quad（蝴蝶结）归一成 undefined；出范围只夹进 [-0.5,1.5] 不丢', () => {
  assert.equal(G.clampGeometry(geo({ keystone: K([0.9, 0], [0.1, 0], [1, 1], [0, 1]) })).keystone, undefined);
  const clamped = G.clampGeometry(geo({ keystone: K([-2, 0], [1, 0], [1, 1], [0, 1]) })).keystone;
  assert.ok(clamped !== undefined);
  assert.ok(near(clamped.tl.x, -0.5));
});

// ---------------------------------------------------------------------------
console.log('\n2. 序列化：8 键 JSON / delta / 老配方容忍');
ok('GEOMETRY_KEY_NAMES 之外恰有 8 个 keystone 键，且 toEngineKeys 全带', () => {
  assert.equal(G.KEYSTONE_KEY_NAMES.length, 8);
  const keys = G.toEngineKeys(geo());
  assert.equal(keys.geometry_keystone_tl_x, 0);
  assert.equal(keys.geometry_keystone_tr_y, 0);
  assert.equal(keys.geometry_keystone_br_x, 1);
  assert.equal(keys.geometry_keystone_bl_y, 1);
});
ok('geometryJson：identity 也发全 16 键（引擎才会把旧 warp 关掉）', () => {
  const j = JSON.parse(G.geometryJson(geo()));
  assert.equal(Object.keys(j).length, 16);
  assert.equal(j.geometry_keystone_tl_x, 0);
  assert.equal(j.geometry_keystone_br_y, 1);
});
ok('parseGeometry ↔ 配方对象往返：嵌套 quad 逐值保留', () => {
  // 配方里存的是 GeometryParams 对象（含嵌套 keystone），不是引擎扁平 8 键。
  const back = G.parseGeometry(JSON.parse(JSON.stringify(geo({ keystone: WARP }))));
  assert.ok(back.keystone !== undefined);
  for (const c of ['tl', 'tr', 'br', 'bl']) {
    assert.ok(near(back.keystone[c].x, WARP[c].x, 1e-9), `${c}.x`);
    assert.ok(near(back.keystone[c].y, WARP[c].y, 1e-9), `${c}.y`);
  }
});
ok('parseGeometry：老配方 / 老快照没有 keystone 字段 → identity，不抛', () => {
  const old = JSON.parse(JSON.stringify(geo()));
  assert.equal(G.parseGeometry(old).keystone, undefined);
  assert.equal(G.parseGeometry(null).keystone, undefined);
  assert.equal(G.parseGeometry(undefined).keystone, undefined);
  // 脏 quad（缺角 / 蝴蝶结）同样归 identity。
  const dirty = JSON.parse(JSON.stringify(geo()));
  dirty.keystone = { tl: { x: 0.2, y: 0 } };
  assert.equal(G.parseGeometry(dirty).keystone, undefined);
});
ok('geometryDelta：identity → warp 发改变的键，warp → identity 发回 0/1', () => {
  const on = G.geometryDelta(geo({ keystone: WARP }), geo());
  // WARP 只有 tl_x/tl_y/tr_x/bl_y 与 identity 不同，其余 4 键相同的不能发。
  for (const n of ['geometry_keystone_tl_x', 'geometry_keystone_tl_y',
    'geometry_keystone_tr_x', 'geometry_keystone_bl_y']) {
    assert.ok(on.includes(`"${n}"`), n);
  }
  for (const n of ['geometry_keystone_tr_y', 'geometry_keystone_br_x',
    'geometry_keystone_br_y', 'geometry_keystone_bl_x']) {
    assert.ok(!on.includes(`"${n}"`), `不该发 ${n}`);
  }
  const off = G.geometryDelta(geo(), geo({ keystone: WARP }));
  assert.ok(off.includes('"geometry_keystone_tl_x":0.000000'));
  assert.ok(off.includes('"geometry_keystone_bl_y":1.000000'));
  assert.ok(off.includes('"geometry_keystone_tr_x":1.000000'));
});
ok('geometryDelta：quad 不变时不发任何键（空 delta = 原契约的 "{}"）', () => {
  assert.equal(G.geometryDelta(geo({ keystone: WARP }), geo({ keystone: WARP })), '{}');
});

// ---------------------------------------------------------------------------
console.log('\n3. 自动内接裁切（闭式解 / 退化 / 与用户裁切框求交）');
ok('identity quad → 返回原裁切框（A4 锚点，逐字节不变）', () => {
  const r = PM.maxInscribedForQuad(PM.persIdentityQuad(), PM.PERS_UNIT_RECT, PM.PERS_UNIT_RECT);
  assert.ok(near(r.x, 0) && near(r.y, 0) && near(r.w, 1) && near(r.h, 1));
});
ok('对称梯形（上边内收 0.1）→ 内接矩形贴满高度、宽 0.8、居中', () => {
  const poly = [{ x: 0.1, y: 0 }, { x: 0.9, y: 0 }, { x: 1, y: 1 }, { x: 0, y: 1 }];
  const r = PM.maxInscribedRectInPoly(poly);
  assert.ok(near(r.w, 0.8, 1e-6) && near(r.h, 1, 1e-6), `${r.w}x${r.h}`);
  assert.ok(near(r.x, 0.1, 1e-6) && near(r.y, 0, 1e-6), `${r.x},${r.y}`);
});
ok('内接矩形四角都在 quad 内（成片无黑角的不变量，随机 40 组）', () => {
  // 线性同余，避免随机源不可复现。
  let seed = 12345;
  const rnd = () => { seed = (seed * 1103515245 + 12345) % 2147483648; return seed / 2147483648; };
  let n = 0;
  while (n < 40) {
    const q = {
      tl: { x: rnd() * 0.25, y: rnd() * 0.25 },
      tr: { x: 0.75 + rnd() * 0.25, y: rnd() * 0.25 },
      br: { x: 0.75 + rnd() * 0.25, y: 0.75 + rnd() * 0.25 },
      bl: { x: rnd() * 0.25, y: 0.75 + rnd() * 0.25 }
    };
    if (!PM.persQuadValid(flat(q))) continue;
    n++;
    const r = PM.maxInscribedForQuad(flat(q), PM.PERS_UNIT_RECT, PM.PERS_UNIT_RECT);
    assert.ok(r !== null);
    const poly = [{ x: q.tl.x, y: q.tl.y }, { x: q.tr.x, y: q.tr.y },
      { x: q.br.x, y: q.br.y }, { x: q.bl.x, y: q.bl.y }];
    for (const c of [{ x: r.x, y: r.y }, { x: r.x + r.w, y: r.y },
      { x: r.x + r.w, y: r.y + r.h }, { x: r.x, y: r.y + r.h }]) {
      assert.ok(pointInPoly(c, poly), `角 ${c.x.toFixed(3)},${c.y.toFixed(3)} 在 quad 外`);
    }
  }
});
ok('用户裁切框在 quad 内 → 内接 = 裁切框本身（不会无谓再收）', () => {
  const area = { x: 0.2, y: 0.2, w: 0.5, h: 0.5 };
  const r = PM.maxInscribedForQuad(PM.persIdentityQuad(), PM.PERS_UNIT_RECT, area);
  assert.ok(near(r.x, 0.2) && near(r.y, 0.2) && near(r.w, 0.5) && near(r.h, 0.5));
});
ok('退化的 quad（压成一条线）不崩、返回 null 或零面积', () => {
  const flatQuad = K([0.2, 0.5], [0.8, 0.5], [0.8, 0.5], [0.2, 0.5]);
  const r = PM.maxInscribedForQuad(flat(flatQuad), PM.PERS_UNIT_RECT, PM.PERS_UNIT_RECT);
  assert.ok(r === null || r.w * r.h <= 1e-12);
  assert.equal(G.clampGeometry(geo({ keystone: flatQuad })).keystone, undefined);
});
ok('toEngineKeys：warp 时 crop = 内接框，且 8 键原样下发', () => {
  const keys = G.toEngineKeys(geo({ keystone: WARP }));
  assert.ok(keys.geometry_crop_w > 0.8 && keys.geometry_crop_w < 1);
  assert.ok(near(keys.geometry_keystone_tl_x, 0.05));
  assert.ok(near(keys.geometry_keystone_bl_y, 0.98));
});
ok('effectiveCrop 幂等：engineCropOf 的结果再喂回去不再缩小', () => {
  const once = G.effectiveCrop(geo({ keystone: WARP }));
  const twice = G.effectiveCrop(geo({ keystone: WARP, crop: once }));
  assert.ok(near(once.w, twice.w, 2e-3) && near(once.h, twice.h, 2e-3),
    `${once.w}x${once.h} vs ${twice.w}x${twice.h}`);
});
ok('effectiveCrop 与显示朝向一致：90° 转后仍等于 sourceCropFor(内接框)', () => {
  for (const t of [0, 1, 2, 3]) {
    for (const f of [[false, false], [true, false], [false, true], [true, true]]) {
      const g = geo({ quarterTurns: t, flipH: f[0], flipV: f[1], keystone: WARP });
      const disp = G.effectiveCrop(g);
      const src = G.sourceCropFor(t, disp, f[0], f[1]);
      const keys = G.toEngineKeys(g);
      assert.ok(near(src.x, keys.geometry_crop_x, 1e-9), `t=${t} x`);
      assert.ok(near(src.w, keys.geometry_crop_w, 1e-9), `t=${t} w`);
    }
  }
});

// ---------------------------------------------------------------------------
console.log('\n4. 与片门取景 planGateFrame() 的组合');
ok('开边框 + 源图非片门形状 + 有 quad → bake，session.quad 重表达在片门图内', () => {
  const g = geo({ keystone: WARP });
  // 4000×2500（1.6:1）与 135_half 单窗片门（4:3）差 20% ⇒ 必须烘片门。
  const plan = GATE.planGateFrame(true, '135_half', 4000, 2500, g);
  assert.equal(plan.kind, 'bake');
  assert.ok(plan.session.keystone !== undefined);
  assert.deepEqual(plan.session.keystone, G.rebaseKeystone(WARP, plan.rect));
  assert.deepEqual(plan.session.crop, FULL);
  assert.equal(plan.session.quarterTurns, 0);
});
ok('bake 后下发的 8 键在会话图坐标内 ∈ [-0.5,1.5]，且裁切是内接框', () => {
  const plan = GATE.planGateFrame(true, '135_half', 4000, 2500, geo({ keystone: WARP }));
  const keys = G.toEngineKeys(plan.session);
  for (const c of ['tl', 'tr', 'br', 'bl']) {
    const x = keys[`geometry_keystone_${c}_x`];
    const y = keys[`geometry_keystone_${c}_y`];
    assert.ok(x >= -0.5 && x <= 1.5 && y >= -0.5 && y <= 1.5, `${c} ${x},${y}`);
  }
  // quad 重表达后通常覆盖整个烘过的图（单位方框）⇒ 内接框 = 满幅，无需再收；
  // 若 quad 有角收进图内，则内接框随之缩小。两种都必须在 [0,1] 内。
  assert.ok(keys.geometry_crop_w <= 1 + 1e-12 && keys.geometry_crop_w > 0.5);
  assert.ok(keys.geometry_crop_x >= 0 && keys.geometry_crop_x + keys.geometry_crop_w <= 1 + 1e-12);
  assert.ok(keys.geometry_crop_y >= 0 && keys.geometry_crop_y + keys.geometry_crop_h <= 1 + 1e-12);
});
ok('planGateCrop（批量旧路径）：refit 时 quad 原样带过去，不被裁切重算抹掉', () => {
  const g = geo({ keystone: WARP, crop: { x: 0.05, y: 0.05, w: 0.6, h: 0.9 } });
  const plan = GATE.planGateCrop(true, '135_half', 4000, 3000, g, true);
  assert.equal(plan.kind, 'geometry');
  assert.equal(plan.refit, true);
  assert.deepEqual(plan.geometry.keystone, WARP);
  assert.deepEqual(plan.geometry.crop, G.fitCropToAspect(g.crop, 4000, 3000, plan.aspect));
});

// ---------------------------------------------------------------------------
console.log('\n5. UI 坐标链：拖角合法 + 视图/拖动严格互逆');
ok('identity quad：手柄在裁切框四角（identity 时 = 满幅四角）', () => {
  const v = G.keystoneInCrop(G.identityKeystone(), 0, false, false, FULL);
  assert.deepEqual(v, K([0, 0], [1, 0], [1, 1], [0, 1]));
});
ok('keystoneInCrop ∘ dragKeystoneInCrop = 恒等（4 朝向 × 4 角）', () => {
  for (const t of [0, 1, 2, 3]) {
    for (const f of [[false, false], [true, false], [false, true], [true, true]]) {
      const crop = { x: 0.1, y: 0.05, w: 0.8, h: 0.9 };
      for (let j = 0; j < 4; j++) {
        // 拖到当前 quad 自己的角位置 = 幂等（视图 → 拖动 → 视图 必须回到原点）。
        const k = WARP;
        const v = G.keystoneInCrop(k, t, f[0], f[1], crop);
        const p = [v.tl, v.tr, v.br, v.bl][j];
        const back = G.dragKeystoneInCrop(k, j, t, f[0], f[1], crop, p.x, p.y);
        const v2 = G.keystoneInCrop(back, t, f[0], f[1], crop);
        const p2 = [v2.tl, v2.tr, v2.br, v2.bl][j];
        assert.ok(near(p.x, p2.x, 1e-9) && near(p.y, p2.y, 1e-9),
          `t=${t} f=${f} j=${j}: ${p.x},${p.y} vs ${p2.x},${p2.y}`);
      }
    }
  }
});
ok('把角拖到框内任意合法点 → 该角视图就落在该点（不被内接框带偏）', () => {
  const crop = { x: 0.1, y: 0.05, w: 0.8, h: 0.9 };
  for (const t of [0, 1, 2, 3]) {
    for (const f of [[false, false], [true, false], [false, true], [true, true]]) {
      for (let j = 0; j < 4; j++) {
        const v = G.keystoneInCrop(WARP, t, f[0], f[1], crop);
        const p = [v.tl, v.tr, v.br, v.bl][j];
        // 朝四边形质心收 20%：凸性与面积一定还合法，不会被二分回退截断。
        const cu = (v.tl.x + v.tr.x + v.br.x + v.bl.x) / 4;
        const cv = (v.tl.y + v.tr.y + v.br.y + v.bl.y) / 4;
        const tu = p.x + (cu - p.x) * 0.2;
        const tv = p.y + (cv - p.y) * 0.2;
        const k2 = G.dragKeystoneInCrop(WARP, j, t, f[0], f[1], crop, tu, tv);
        const v2 = G.keystoneInCrop(k2, t, f[0], f[1], crop);
        const p2 = [v2.tl, v2.tr, v2.br, v2.bl][j];
        assert.ok(near(p2.x, tu, 1e-9) && near(p2.y, tv, 1e-9),
          `t=${t} f=${f} j=${j}: 期望 ${tu},${tv} 实得 ${p2.x},${p2.y}`);
      }
    }
  }
});
ok('拖到框外很远 → 仍返回合法 quad（范围夹取 + 凸性二分回退）', () => {
  const k = G.dragKeystoneInCrop(G.identityKeystone(), 0, 0, false, false, FULL, -3, -3);
  assert.equal(G.isKeystoneIdentity(k), false);
  assert.equal(PM.persQuadValid({
    tl_x: k.tl.x, tl_y: k.tl.y, tr_x: k.tr.x, tr_y: k.tr.y,
    br_x: k.br.x, br_y: k.br.y, bl_x: k.bl.x, bl_y: k.bl.y
  }), true);
  assert.ok(k.tl.x >= -0.5 && k.tl.y >= -0.5);
});
ok('displayCornerOrder：无翻转 = 0,1,2,3；flipH 反转绕向；90° 转从 bl 起', () => {
  assert.deepEqual(G.displayCornerOrder(0, false, false), [0, 1, 2, 3]);
  assert.deepEqual(G.displayCornerOrder(0, true, false), [1, 0, 3, 2]);
  assert.deepEqual(G.displayCornerOrder(0, false, true), [3, 2, 1, 0]);
  assert.deepEqual(G.displayCornerOrder(0, true, true), [2, 3, 0, 1]);
  assert.deepEqual(G.displayCornerOrder(1, false, false), [3, 0, 1, 2]);
  assert.deepEqual(G.displayCornerOrder(3, false, false), [1, 2, 3, 0]);
});
ok('displayCornerOrder 永远是一个 0..3 的排列（画多边形不会重角/丢角）', () => {
  for (let t = 0; t < 4; t++) {
    for (const f of [[false, false], [true, false], [false, true], [true, true]]) {
      const o = G.displayCornerOrder(t, f[0], f[1]);
      assert.deepEqual(o.slice().sort(), [0, 1, 2, 3], `t=${t} f=${f}`);
    }
  }
});
ok('rebaseKeystone：(p − rect.xy)/rect.wh，identity 窗口 = 原值', () => {
  const rect = { x: 0.1, y: 0.2, w: 0.5, h: 0.4 };
  const r = G.rebaseKeystone(WARP, rect);
  assert.ok(near(r.tl.x, (WARP.tl.x - 0.1) / 0.5, 1e-9));
  assert.ok(near(r.bl.y, (WARP.bl.y - 0.2) / 0.4, 1e-9));
});

// ---------------------------------------------------------------------------
console.log('\n6. 源码接线');
ok('EditorVM：sessionGeometry 重表达 quad；appliedCrop 用 effectiveCrop / mapCropFromUnit', () => {
  const vm = src('viewmodels/EditorVM.ets').replace(/\r\n/g, '\n');
  assert.ok(vm.includes('rebaseKeystone(k, sourceCropFor(g.quarterTurns, this.gateDisplay, g.flipH, g.flipV))'));
  assert.ok(vm.includes('if (!this.gateBaked) return effectiveCrop(this.geometry);'));
  assert.ok(vm.includes('mapCropFromUnit(this.gateDisplay, effectiveCrop(this.sessionGeometry()))'));
  assert.ok(vm.includes('keystone: patch.keystone !== undefined ? patch.keystone : base.keystone'));
  assert.ok(vm.includes('return this.geoPreview.geoSourceKeyOf();'));
  assert.ok(vm.includes('await this.geoPreview.buildGeoSource();'));
  // 几何预览（对比左窗）跟随内接裁切，而不是存盘的 crop。
  assert.ok(GEO_WORKER.includes('const c = effectiveCrop(g);'));
  assert.ok(GEO_WORKER.includes('sourceCropFor(geom.quarterTurns, effectiveCrop(geom), geom.flipH, geom.flipV)'));
});
ok('batchExport：烘片门走 gate.session（含 quad），下发走 buildEngineParamsDelta → geometryJson', () => {
  const b = src('services/batchExport.ets').replace(/\r\n/g, '\n');
  assert.ok(b.includes('geometry = gate.session;'));
  assert.ok(b.includes('geometry = plan.geometry;'));
  assert.ok(b.includes('geometry: geometry'));
  assert.ok(src('model/engineDelta.ets').includes('geometryJson(input.geometry)'));
});
ok('页面：透视类别挂同一覆盖层（CROP_MODE_KEYSTONE）+ 应用走一次 commitCompose', () => {
  const p = src('pages/S2Editor.ets').replace(/\r\n/g, '\n');
  assert.ok(p.includes('CHIP_PERSPECTIVE'));
  assert.ok(p.includes('CROP_MODE_KEYSTONE'));
  assert.ok(p.includes('this.deckChip === CHIP_CROP || this.deckChip === CHIP_PERSPECTIVE'));
  const i = p.indexOf('private applyPerspective(): void {');
  assert.ok(i > 0);
  const body = p.slice(i, p.indexOf('\n  }', i));
  assert.ok(body.includes('const applied: KeystoneCorners = this.pendingKeystone;'));
  assert.ok(body.includes('keystone: applied'));
  assert.ok(body.includes('this.commitCompose();'));
  // 每个页面内几何字面量都必须带 keystone，否则 setGeometryDraft 会静默把 quad 抹掉。
  const at = p.indexOf('this.vm.setGeometryDraft({');
  let j = at;
  let bad = 0;
  while (j > 0) {
    const end = p.indexOf('});', j);
    const lit = p.slice(j, end);
    if (!lit.includes('keystone:')) bad++;
    j = p.indexOf('this.vm.setGeometryDraft({', end);
  }
  assert.equal(bad, 0, `${bad} 处字面量漏了 keystone`);
});
ok('chip 表 / 类别表：透视类别与状态键就位', () => {
  assert.ok(src('model/chipKeys.ets').includes("CHIP_PERSPECTIVE = 'perspective'"));
  assert.ok(src('model/chipKeys.ets').includes("new ChipEntry(CHIP_PERSPECTIVE, '透视')"));
  const cat = src('model/shootCategories.ets');
  assert.ok(cat.includes("'裁切', '透视'"));
  assert.ok(cat.includes("{ label: '透视', chips: [] }"));
});
ok('CropOverlay：透视角热区 32vp（≥44×44），裁剪分支仍用原 cropHitMode', () => {
  const c = src('components/CropOverlay.ets');
  assert.ok(c.includes('export const KEYSTONE_HIT_RADIUS = 32;'));
  assert.ok(c.includes('export const CROP_MODE_KEYSTONE = 1;'));
  assert.ok(c.includes('cropHitMode(this.downX, this.downY, this.start, this.wVp(), this.hVp())'));
  assert.ok(c.includes('this.onKeystoneDraft(this.kSlot, u, v);'));
});

console.log(`\nperspective: ${pass} passed, ${fails.length} failed`);
if (fails.length) process.exit(1);
