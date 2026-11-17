// 做什么：几何层参数模型（`model/geometryParams.ets`）的契约测试 —— 中性（A4）、八键映射、
//         夹取、序列化兼容（老 recipe.json 没有 `geometry` 键）、旋转后裁切坐标换算（A5 前置条件）。
// 为什么：这 8 个键跨五道边界（ArkTS → taskpool → NAPI → params.cpp → node_geometry），
//         键名/量纲错一个，引擎**不会报错**，只会裁错地方或悄悄忽略；老工程缺键没兜住，
//         升级用户一开项目就崩。裁切坐标换算错了还要等到 overscan 才报 `not the ... gate's shape`，
//         一轮真机验证要十几分钟 —— 这些都能在 Node 上两秒查完。
// 跑法：node engine-ohos/tests/arkts/geometryParams.test.mjs
//       （.build/geometryParams.ts 由本文件自己生成，不依赖 run.sh 先跑过）
import assert from 'node:assert/strict';
import { copyFileSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '../../..');
const SRC = join(ROOT, 'app/entry/src/main/ets/model');
const BUILD = join(HERE, '.build');
mkdirSync(BUILD, { recursive: true });
// `geometryParams.ets` 只 import `./perspectiveMath`（纯函数、零依赖）；Node ESM 要补 .ts 扩展名。
copyFileSync(join(SRC, 'perspectiveMath.ets'), join(BUILD, 'perspectiveMath.ts'));
writeFileSync(join(BUILD, 'geometryParams.ts'),
  readFileSync(join(SRC, 'geometryParams.ets'), 'utf8')
    .replace(/from '\.\/([A-Za-z0-9_]+)'/g, "from './$1.ts'"));
const G = await import(pathToFileURL(join(BUILD, 'geometryParams.ts')).href);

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

const N = G.NEUTRAL_GEOMETRY;
const near = (a, b, eps = 1e-9) => Math.abs(a - b) <= eps;

// ---------------------------------------------------------------------------
console.log('\n1. 中性 = 恒等（A4 锚点）');
ok('NEUTRAL_GEOMETRY 是满幅 / 不转 / 不镜像 / 锁片门', () => {
  assert.equal(N.quarterTurns, 0);
  assert.equal(N.rotationDeg, 0);
  assert.equal(N.flipH, false);
  assert.equal(N.flipV, false);
  assert.deepEqual(N.crop, { x: 0, y: 0, w: 1, h: 1 });
  assert.equal(N.lockGate, true);
});
ok('isNeutralGeometry(NEUTRAL) === true', () => {
  assert.equal(G.isNeutralGeometry(N), true);
});
ok('中性 → 八键等于 params.hpp GeometryParams 的默认值', () => {
  const k = G.toEngineKeys(N);
  assert.equal(k.geometry_crop_x, 0);
  assert.equal(k.geometry_crop_y, 0);
  assert.equal(k.geometry_crop_w, 1);
  assert.equal(k.geometry_crop_h, 1);
  assert.equal(k.geometry_rotation_deg, 0);
  assert.equal(k.geometry_quarter_turns, 0);
  assert.equal(k.geometry_flip_h, false);
  assert.equal(k.geometry_flip_v, false);
});
ok('中性 → 中性 delta 是 {}（不进 set_params）', () => {
  assert.equal(G.geometryDelta(N, N), '{}');
});
ok('lockGate 单独变化不算几何变化（不进 set_params）', () => {
  const a = G.clampGeometry({ ...N, lockGate: false });
  assert.equal(G.isNeutralGeometry(a), true);
  assert.equal(G.geometryDelta(a, N), '{}');
});
ok('旋转 90° 后不再中性', () => {
  assert.equal(G.isNeutralGeometry({ ...N, quarterTurns: 1 }), false);
});
ok('细调角度 0.5° 也不算中性（rotation_deg 默认是 0，不是「任意角度都行」）', () => {
  assert.equal(G.isNeutralGeometry({ ...N, rotationDeg: 0.5 }), false);
});
ok('mock 核在中性时原样返回同一 buffer（A4 字节不受影响）', () => {
  const buf = new ArrayBuffer(4 * 4 * 4);
  const out = G.mockGeometryFrame(buf, 4, 4, N);
  assert.equal(out.buffer, buf);
  assert.equal(out.width, 4);
  assert.equal(out.height, 4);
});

// ---------------------------------------------------------------------------
console.log('\n2. 八键映射（逐个对齐 params.cpp:61-68）');
const PARAMS_CPP = readFileSync(
  join(ROOT, 'engine-ohos/upstream/engine/src/core/params.cpp'), 'utf8');
// 从 C++ 表里抠出 geometry 那段：{"geometry_x","io.geometry.y",F,SHOOT,true,min,max,false}
// 列序见 params.hpp:516-524 -> name, path, type, layer, has_range, lo, hi, live
// A2 keystone 另有 8 个 geometry_keystone_* 键，由引擎侧独立处理，不属于本模块的八键映射。
const CPP_ROWS = [...PARAMS_CPP.matchAll(
  /\{"(geometry_[a-z_]+)",\s*"io\.geometry\.[a-z_]+",\s*([FIB]),\s*(SHOOT|PRINT),\s*(true|false),\s*(-?[\d.e-]+),\s*(-?[\d.e-]+),\s*(true|false)\}/g,
)].filter((m) => !m[1].startsWith('geometry_keystone_')).map((m) => ({
  key: m[1], type: m[2], layer: m[3],
  hasRange: m[4] === 'true', min: Number(m[5]), max: Number(m[6]), live: m[7] === 'true'
}));
ok('params.cpp 里正好 8 个 geometry 键', () => {
  assert.equal(CPP_ROWS.length, 8, `got ${CPP_ROWS.length}: ${CPP_ROWS.map((r) => r.key)}`);
});
ok('GEOMETRY_KEY_NAMES 与 params.cpp 顺序/拼写完全一致', () => {
  assert.deepEqual(G.GEOMETRY_KEY_NAMES, CPP_ROWS.map((r) => r.key));
});
ok('八条都是 SHOOT 层且 live=false（改任一键都要重建负片 → 松手提交契约）', () => {
  for (const row of CPP_ROWS) {
    assert.equal(row.layer, 'SHOOT', row.key);
    assert.equal(row.live, false, row.key);
  }
});
ok('只有数值键带 range（bool 键的 has_range 是 false）', () => {
  for (const row of CPP_ROWS) {
    assert.equal(row.hasRange, row.type !== 'B', row.key);
  }
});
ok('量纲：crop_w/h 引擎下限 1e-4、quarter_turns 是 int 0..3、rotation_deg float ±45', () => {
  const by = Object.fromEntries(CPP_ROWS.map((r) => [r.key, r]));
  assert.equal(by.geometry_crop_w.type, 'F');
  assert.equal(by.geometry_crop_w.min, G.ENGINE_MIN_CROP);
  assert.equal(by.geometry_crop_h.min, G.ENGINE_MIN_CROP);
  assert.equal(by.geometry_quarter_turns.type, 'I');
  assert.equal(by.geometry_quarter_turns.min, 0);
  assert.equal(by.geometry_quarter_turns.max, 3);
  assert.equal(by.geometry_rotation_deg.type, 'F');
  assert.equal(by.geometry_rotation_deg.min, -45);
  assert.equal(by.geometry_rotation_deg.max, 45);
  assert.equal(by.geometry_flip_h.type, 'B');
  assert.equal(by.geometry_flip_v.type, 'B');
});
ok('toEngineKeys 产出的键名集合 == 八键 + 透视八键（identity 也发，delta 才能表达回到 identity）', () => {
  assert.deepEqual(Object.keys(G.toEngineKeys(N)).sort(),
    [...G.GEOMETRY_KEY_NAMES, ...G.KEYSTONE_KEY_NAMES].sort());
  assert.equal(G.KEYSTONE_KEY_NAMES.length, 8);
});
ok('rotationDeg 原样进 geometry_rotation_deg、turns 进 geometry_quarter_turns', () => {
  const k = G.toEngineKeys({ ...N, rotationDeg: -12.5, quarterTurns: 3 });
  assert.equal(k.geometry_rotation_deg, -12.5);
  assert.equal(k.geometry_quarter_turns, 3);
});
ok('flipH/flipV 是布尔而不是 0/1 数字', () => {
  const k = G.toEngineKeys({ ...N, flipH: true });
  assert.equal(typeof k.geometry_flip_h, 'boolean');
  assert.equal(k.geometry_flip_h, true);
  assert.equal(k.geometry_flip_v, false);
});
ok('delta 只带变化键（转 90° 只出现 quarter_turns + crop 换算项）', () => {
  const d = G.geometryDelta({ ...N, quarterTurns: 1 }, N);
  assert.match(d, /"geometry_quarter_turns":1/);
  assert.equal(/"geometry_rotation_deg"/.test(d), false);
  assert.equal(/"geometry_flip_h"/.test(d), false);
});
ok('geometryJson 恒输出 16 个键（重建会话时用，含 identity 透视四角）', () => {
  const parsed = JSON.parse(G.geometryJson({ ...N, flipV: true, quarterTurns: 2 }));
  assert.equal(Object.keys(parsed).length, 16);
  assert.equal(parsed.geometry_flip_v, true);
  assert.equal(parsed.geometry_quarter_turns, 2);
  assert.equal(parsed.geometry_keystone_tl_x, 0);
  assert.equal(parsed.geometry_keystone_br_y, 1);
});

// ---------------------------------------------------------------------------
console.log('\n3. 夹取与坐标不变式');
ok('w/h 夹到 [MIN_CROP, 1]，x/y 连带 x+w<=1', () => {
  const c = G.clampCrop({ x: 0.9, y: -3, w: 5, h: 0 });
  assert.equal(c.w, 1);
  assert.equal(c.h, G.MIN_CROP);
  assert.equal(c.x, 0);
  assert.equal(c.y, 0);
  assert.ok(c.x + c.w <= 1 + 1e-12);
});
ok('NaN / Infinity / undefined 都按中性兜底，不写 NaN 进引擎', () => {
  const g = G.parseGeometry({ quarterTurns: NaN, rotationDeg: Infinity, crop: { x: NaN, y: 2, w: NaN, h: -1 }, flipH: 'yes' });
  assert.equal(g.quarterTurns, 0);
  assert.equal(g.rotationDeg, 0);
  assert.equal(g.crop.x, 0);
  assert.equal(g.crop.y, 1 - g.crop.h);
  assert.equal(g.crop.w, 1);
  assert.equal(g.crop.h, G.MIN_CROP);
  assert.equal(g.flipH, false);
});
ok('turns 归一：-1 → 3、4 → 0、7 → 3', () => {
  assert.equal(G.normTurns(-1), 3);
  assert.equal(G.normTurns(4), 0);
  assert.equal(G.normTurns(7), 3);
});
ok('紧度夹到 [0, MAX_TIGHTEN]，裁切框恒居中且**像素**宽高比 = 片门比例', () => {
  const frames = [{ W: 4000, H: 3000 }, { W: 3000, H: 4000 }, { W: 900, H: 600 }];
  for (const f of frames) {
    for (const aspect of [1, 3 / 2, 2 / 3, 5 / 4]) {
      for (const t of [-1, 0, 0.25, 0.8, 5]) {
        const c = G.centeredCrop(f.W, f.H, aspect, t);
        const expect = Math.min(Math.max(t, 0), G.MAX_TIGHTEN);
        assert.ok(near(G.tightnessOf(f.W, f.H, c, aspect), expect, 1e-9),
          `${f.W}x${f.H} aspect=${aspect} t=${t}`);
        assert.ok(near(c.x + c.w / 2, 0.5, 1e-12), 'centered x');
        assert.ok(near(c.y + c.h / 2, 0.5, 1e-12), 'centered y');
        const px = (c.w * f.W) / (c.h * f.H);
        assert.ok(near(px, aspect, 1e-9), `pixel ratio ${px} != ${aspect}`);
      }
    }
  }
});
ok('t=0 时恰好贴满一侧（方片门进 4:3 → 满高、宽 3/4；竖片门进竖帧 → 满幅）', () => {
  const square = G.centeredCrop(4000, 3000, 1, 0);
  assert.ok(near(square.w, 0.75, 1e-12));
  assert.equal(square.h, 1);
  // 3:4 竖帧 + 2:3 竖片门：片门更窄 → 左右收（8000/9000 归一化 = 8/9 宽）。
  const narrow = G.centeredCrop(3000, 4000, 2 / 3, 0);
  assert.ok(near(narrow.w, 8 / 9, 1e-12));
  assert.equal(narrow.h, 1);
  // 帧本身就是片门形状 → 满幅。
  const exact = G.centeredCrop(3000, 4500, 2 / 3, 0);
  assert.equal(exact.w, 1);
  assert.equal(exact.h, 1);
});
ok('位置微调：pan=±1 贴边、0 居中，紧度变小时不越界', () => {
  const base = G.centeredCrop(4000, 3000, 3 / 2, 0.5);
  const left = G.panCrop(base, -1, 0);
  const right = G.panCrop(base, 1, 0);
  const mid = G.panCrop(base, 0, 0);
  assert.equal(left.x, 0);
  assert.ok(near(right.x + right.w, 1, 1e-12));
  assert.ok(near(mid.x, (1 - base.w) / 2, 1e-12));
  assert.ok(near(G.panXOf(left), -1, 1e-12));
  assert.ok(near(G.panXOf(right), 1, 1e-12));
  assert.ok(near(G.panXOf(mid), 0, 1e-12));
});

// ---------------------------------------------------------------------------
console.log('\n4. 旋转后裁切坐标换算（A5 前置条件）');
ok('满幅裁切在四个角度下都换回满幅（恒等不被坐标换算破坏）', () => {
  for (const t of [0, 1, 2, 3]) {
    const s = G.sourceCropFor(t, { x: 0, y: 0, w: 1, h: 1 });
    assert.ok(near(s.x, 0) && near(s.y, 0) && near(s.w, 1) && near(s.h, 1), `turns=${t}`);
  }
});
ok('sourceCropFor / displayCropFor 互为逆（四个角度 × 随机框）', () => {
  const rects = [
    { x: 0, y: 0, w: 1, h: 1 },
    { x: 0.1, y: 0.2, w: 0.5, h: 0.6 },
    { x: 0.25, y: 0, w: 0.5, h: 0.4 },
    { x: 0, y: 0.75, w: 0.3, h: 0.25 }
  ];
  for (const t of [0, 1, 2, 3]) {
    for (const r of rects) {
      const back = G.displayCropFor(t, G.sourceCropFor(t, r));
      assert.ok(near(back.x, r.x, 1e-9) && near(back.y, r.y, 1e-9) &&
        near(back.w, r.w, 1e-9) && near(back.h, r.h, 1e-9), `turns=${t} ${JSON.stringify(r)}`);
    }
  }
});
ok('旋转时裁切框跟着画面转：displayCropFor(1, 满幅) 仍是满幅、recropForTurns 保持不动', () => {
  const g = { ...N, crop: { x: 0.1, y: 0.2, w: 0.5, h: 0.6 } };
  const c1 = G.recropForTurns(g, 1);
  const c0 = G.recropForTurns({ ...g, quarterTurns: 1, crop: c1 }, 0);
  assert.ok(near(c0.x, g.crop.x, 1e-9) && near(c0.h, g.crop.h, 1e-9), '一来一回应回到原框');
});

// ---------------------------------------------------------------------------
console.log('\n4b. 镜像 × 裁切（v0.47.3：框在显示帧左侧 ⇒ 源帧右侧）');
ok('flipH：显示帧左半 → 源帧右半（x → 1-x-w）', () => {
  const s = G.sourceCropFor(0, { x: 0, y: 0, w: 0.5, h: 1 }, true, false);
  assert.ok(near(s.x, 0.5) && near(s.w, 0.5), JSON.stringify(s));
  const s2 = G.sourceCropFor(0, { x: 0.1, y: 0, w: 0.25, h: 1 }, true, false);
  assert.ok(near(s2.x, 0.65) && near(s2.w, 0.25), JSON.stringify(s2));
});
ok('flipV：显示帧上半 → 源帧下半（y → 1-y-h）', () => {
  const s = G.sourceCropFor(0, { x: 0, y: 0, w: 1, h: 0.5 }, false, true);
  assert.ok(near(s.y, 0.5) && near(s.h, 0.5), JSON.stringify(s));
});
ok('镜像 + 旋转：sourceCropFor 与 displayCropFor 互为逆（4 角 × 4 镜像组合 × 随机框）', () => {
  const rects = [
    { x: 0, y: 0, w: 1, h: 1 },
    { x: 0.1, y: 0.2, w: 0.5, h: 0.6 },
    { x: 0.25, y: 0, w: 0.5, h: 0.4 },
    { x: 0, y: 0.75, w: 0.3, h: 0.25 }
  ];
  for (const t of [0, 1, 2, 3]) {
    for (const flipH of [false, true]) {
      for (const flipV of [false, true]) {
        for (const r of rects) {
          const back = G.displayCropFor(t, G.sourceCropFor(t, r, flipH, flipV), flipH, flipV);
          assert.ok(near(back.x, r.x) && near(back.y, r.y) && near(back.w, r.w) && near(back.h, r.h),
            `t=${t} flipH=${flipH} flipV=${flipV} ${JSON.stringify(r)} -> ${JSON.stringify(back)}`);
        }
      }
    }
  }
});
ok('★ 回归：开水平镜像时，显示帧左半的裁切只含显示帧左半的像素（不是右半）', () => {
  // 源 4×1：像素 10 20 30 40。显示帧 = 镜像后 40 30 20 10。
  // 显示帧左半 = [40,30] ⇒ 成片必须是 [40,30]（修复前是 [20,10]，即用户看到的“左边选、右边出”）。
  const buf = new ArrayBuffer(4 * 4);
  const px = new Uint8Array(buf);
  for (let i = 0; i < 4; i++) px[i * 4] = 10 * (i + 1);
  const g = { ...N, flipH: true, crop: { x: 0, y: 0, w: 0.5, h: 1 } };
  const out = G.mockGeometryFrame(buf, 4, 1, g);
  const o = new Uint8Array(out.buffer);
  assert.equal(out.width, 2);
  assert.equal(o[0], 40, '左列应来自源最右像素');
  assert.equal(o[4], 30, '右列应来自源次右像素');
});
ok('★ 回归：开水平镜像时 toEngineKeys 发出的 crop_x 是镜像后的源坐标', () => {
  const k = G.toEngineKeys({ ...N, flipH: true, crop: { x: 0, y: 0, w: 0.5, h: 1 } });
  assert.equal(k.geometry_flip_h, true);
  assert.ok(near(k.geometry_crop_x, 0.5), `crop_x=${k.geometry_crop_x}`);
  assert.ok(near(k.geometry_crop_w, 0.5), `crop_w=${k.geometry_crop_w}`);
});
ok('镜像下换旋转角：同一块源画面（recropForTurns 往返）', () => {
  const g = { ...N, flipH: true, crop: { x: 0.1, y: 0.2, w: 0.5, h: 0.6 } };
  const src0 = G.sourceCropFor(g.quarterTurns, g.crop, g.flipH, g.flipV);
  const c1 = G.recropForTurns(g, 1);
  const src1 = G.sourceCropFor(1, c1, g.flipH, g.flipV);
  assert.ok(near(src1.x, src0.x) && near(src1.y, src0.y) && near(src1.w, src0.w) && near(src1.h, src0.h),
    `src0=${JSON.stringify(src0)} src1=${JSON.stringify(src1)}`);
  const c0 = G.recropForTurns({ ...g, quarterTurns: 1, crop: c1 }, 0);
  assert.ok(near(c0.x, g.crop.x) && near(c0.y, g.crop.y) && near(c0.w, g.crop.w) && near(c0.h, g.crop.h));
});
ok('★ 锁比例裁切 + 任意 90° 步进，引擎输出宽高比 == 片门比例（不触发 not the ... gate\'s shape）', () => {
  // 引擎输出宽高比 = 显示帧裁切像素宽高比 = (dw*DW)/(dh*DH)
  const cases = [
    { W: 4000, H: 3000, gate: 3 / 2 },   // 横构图、横片门
    { W: 3000, H: 4000, gate: 2 / 3 },   // 竖构图、竖片门
    { W: 4000, H: 3000, gate: 1 }        // 横构图、方片门 6x6
  ];
  for (const c of cases) {
    for (const turns of [0, 1, 2, 3]) {
      const dims = G.displayDims(c.W, c.H, turns);
      const aspect = G.gateAspect(dims.width, dims.height, c.gate);
      const crop = G.centeredCrop(dims.width, dims.height, aspect, 0.3); // 锁片门比例的居中缩放
      const keys = G.toEngineKeys({ ...N, quarterTurns: turns, crop: crop });
      // 引擎侧：先裁后转（pipeline.cpp:598-604）
      const cw = Math.round(keys.geometry_crop_w * c.W);
      const ch = Math.round(keys.geometry_crop_h * c.H);
      const outW = turns % 2 === 0 ? cw : ch;
      const outH = turns % 2 === 0 ? ch : cw;
      // overscan.cpp:529-537 的判据是「长/短」朝向无关的：横片门套在竖帧上也合格。
      const gateLong = Math.max(c.gate, 1 / c.gate);
      const want = outW >= outH ? gateLong : 1 / gateLong;
      const got = outW / outH;
      assert.ok(Math.abs(got / want - 1) <= 0.01,
        `${c.W}x${c.H} gate=${c.gate} turns=${turns} got=${got} want=${want}`);
      // 顺带按引擎那行 `fabs((long/short)/(gateLong/gateShort)-1) > 0.05` 复核一遍
      const ratio = (Math.max(outW, outH) / Math.min(outW, outH)) / gateLong;
      assert.ok(Math.abs(ratio - 1) <= 0.05, `overscan ratio=${ratio}`);
    }
  }
});
ok('mock 核转 90°：宽高互换且左上角来自源左下角（内容顺时针）', () => {
  const W = 3;
  const H = 2;
  const buf = new ArrayBuffer(W * H * 4);
  const px = new Uint8Array(buf);
  for (let y = 0; y < H; y++) {
    for (let x = 0; x < W; x++) {
      const i = (y * W + x) * 4;
      px[i] = x * 10 + y;   // 0,1,2 / 10,11,12
      px[i + 3] = 255;
    }
  }
  const out = G.mockGeometryFrame(buf, W, H, { ...N, quarterTurns: 1 });
  assert.equal(out.width, 2);
  assert.equal(out.height, 3);
  const o = new Uint8Array(out.buffer);
  // 源图（px = x*10 + y）：0 10 20 / 1 11 21。顺时针 90° → 1 0 / 11 10 / 21 20。
  assert.equal(o[0], 1, '左上角应来自源左下角（顺时针 90°）');
  assert.equal(o[((out.height - 1) * out.width) * 4], 21, '左下角应来自源右下角');
  assert.equal(o[((out.height - 1) * out.width + 1) * 4], 20, '右下角应来自源右上角');
});
ok('mock 核做水平镜像：像素顺序反过来', () => {
  const W = 2;
  const H = 1;
  const buf = new ArrayBuffer(W * H * 4);
  const px = new Uint8Array(buf);
  px[0] = 7;
  px[4] = 9;
  const out = G.mockGeometryFrame(buf, W, H, { ...N, flipH: true });
  const o = new Uint8Array(out.buffer);
  assert.equal(o[0], 9);
  assert.equal(o[4], 7);
});

// ---------------------------------------------------------------------------
console.log('\n5. 序列化兼容（老 recipe.json / 老撤销快照）');
ok('parseGeometry(undefined|null) → 中性', () => {
  assert.deepEqual(G.parseGeometry(undefined), G.NEUTRAL_GEOMETRY);
  assert.deepEqual(G.parseGeometry(null), G.NEUTRAL_GEOMETRY);
});
ok('老配方没有 geometry 键 → 中性，不抛', () => {
  const legacy = JSON.parse('{"filmId":"kodak_portra_400","paperId":"kodak_endura"}');
  assert.deepEqual(G.parseGeometry(legacy.geometry), G.NEUTRAL_GEOMETRY);
});
ok('缺 lockGate 的老快照按 true 读（锁片门是默认姿态）', () => {
  const g = G.parseGeometry({ quarterTurns: 1, rotationDeg: 0, flipH: false, flipV: false, crop: { x: 0, y: 0, w: 1, h: 1 } });
  assert.equal(g.lockGate, true);
  assert.equal(g.quarterTurns, 1);
});
ok('JSON 往返：结构不变', () => {
  const g = { quarterTurns: 3, rotationDeg: 4.5, flipH: true, flipV: false, crop: { x: 0.125, y: 0.25, w: 0.5, h: 0.25 }, lockGate: false };
  assert.deepEqual(G.parseGeometry(JSON.parse(JSON.stringify(g))), g);
});
ok('sameGeometry：内容相同为 true，差 1e-3 为 false', () => {
  const a = { ...N, quarterTurns: 1 };
  assert.equal(G.sameGeometry(a, { ...N, quarterTurns: 1 }), true);
  assert.equal(G.sameGeometry(a, { ...N, quarterTurns: 2 }), false);
  assert.equal(G.sameGeometry(a, { ...N, quarterTurns: 1, crop: { x: 1e-3, y: 0, w: 1 - 1e-3, h: 1 } }), false);
});

// ---------------------------------------------------------------------------
console.log('\n6. v0.42.0 裁切框（CropOverlay）：比例卡 / 命中判定 / 拖动 / 嵌套合成');
ok('CROP_MIN=0.05（与 MIN_CROP 同值），比例卡 5 张且顺序为 原始/1:1/3:2/2:3/4:3', () => {
  assert.equal(G.CROP_MIN, 0.05);
  assert.equal(G.MIN_CROP, 0.05);
  assert.equal(G.CROP_MIN, G.MIN_CROP);
  assert.equal(G.CROP_RATIO_CARDS.length, 5);
  assert.deepEqual(G.CROP_RATIO_CARDS.map((c) => c.label), ['原始', '1:1', '3:2', '2:3', '4:3']);
  assert.equal(G.CROP_RATIO_CARDS[0].aspect, 0);
  assert.equal(G.CROP_RATIO_CARDS[1].gate, '120_6x6');
  assert.equal(G.CROP_RATIO_CARDS[2].gate, '135');
  assert.equal(G.CROP_RATIO_CARDS[3].gate, '135');
  assert.equal(G.CROP_RATIO_CARDS[4].gate, '120_645');
});
ok('rectX/rectY：归一化 → 共享 imageRect 的屏幕坐标', () => {
  const r = { left: 12, top: 30, right: 312, bottom: 230 };
  assert.equal(G.rectW(r), 300);
  assert.equal(G.rectH(r), 200);
  assert.equal(G.rectX(r, 0), 12);
  assert.equal(G.rectX(r, 0.5), 162);
  assert.equal(G.rectY(r, 1), 230);
});
ok('centeredRatioCrop：3:2 图上锁 1:1 → 居中最大正方形', () => {
  // 3000×2000 像素上取正方形 = 2000×2000px → 归一化 2/3 × 1，左右各留 1/6。
  const c = G.centeredRatioCrop(3000, 2000, 1);
  assert.ok(near(c.w, 2 / 3) && near(c.h, 1));
  assert.ok(near(c.x, 1 / 6) && near(c.y, 0));
});
ok('centeredRatioCrop：aspect<=0（原始）→ 满幅', () => {
  assert.deepEqual(G.centeredRatioCrop(3000, 2000, 0), { x: 0, y: 0, w: 1, h: 1 });
});
ok('centeredRatioCrop：竖构图 2:3 → w=2/3,h=1', () => {
  // 2:3 竖构图：像素 1333×2000 → 归一化 4/9 × 1，左右各留 (1-4/9)/2。
  const c = G.centeredRatioCrop(3000, 2000, 2 / 3);
  assert.ok(near(c.w, 4 / 9) && near(c.h, 1));
  assert.ok(near(c.x, (1 - 4 / 9) / 2) && near(c.y, 0));
});
ok('cropHitMode：30vp 圆形热区判 TL/TR/BL/BR，框内 MOVE，框外 NONE', () => {
  const rect = { x: 0.2, y: 0.2, w: 0.6, h: 0.6 };
  const w = 300, h = 300;
  assert.equal(G.cropHitMode(62, 62, rect, w, h), G.CROP_DRAG_TL);
  assert.equal(G.cropHitMode(238, 62, rect, w, h), G.CROP_DRAG_TR);
  assert.equal(G.cropHitMode(62, 238, rect, w, h), G.CROP_DRAG_BL);
  assert.equal(G.cropHitMode(238, 238, rect, w, h), G.CROP_DRAG_BR);
  assert.equal(G.cropHitMode(150, 150, rect, w, h), G.CROP_DRAG_MOVE);
  assert.equal(G.cropHitMode(10, 10, rect, w, h), G.CROP_DRAG_NONE);
  assert.equal(G.cropHitMode(56, 56, rect, w, h, 2), G.CROP_DRAG_NONE);
});
ok('applyCropDrag MOVE：整框平移并被夹到 [0,1-w]', () => {
  const start = { x: 0.2, y: 0.2, w: 0.4, h: 0.4 };
  const a = G.applyCropDrag(start, G.CROP_DRAG_MOVE, 0.1, -0.1, 300, 300, 0);
  assert.ok(near(a.x, 0.3) && near(a.y, 0.1) && near(a.w, 0.4) && near(a.h, 0.4));
  const b = G.applyCropDrag(start, G.CROP_DRAG_MOVE, 5, 5, 300, 300, 0);
  assert.ok(near(b.x, 0.6) && near(b.y, 0.6));
});
ok('applyCropDrag BR + 锁 1:1：比例保持、不超幅', () => {
  const start = { x: 0.2, y: 0.2, w: 0.4, h: 0.4 };
  const a = G.applyCropDrag(start, G.CROP_DRAG_BR, 0.2, 0.05, 300, 300, 1);
  assert.ok(near(a.w, a.h), `w=${a.w} h=${a.h}`);
  assert.ok(a.x + a.w <= 1 + 1e-9 && a.y + a.h <= 1 + 1e-9);
});
ok('applyCropDrag 缩到极小 → 被 CROP_MIN 夹住', () => {
  const start = { x: 0.2, y: 0.2, w: 0.4, h: 0.4 };
  const a = G.applyCropDrag(start, G.CROP_DRAG_BR, -0.39, -0.39, 300, 300, 0);
  assert.ok(a.w >= G.CROP_MIN - 1e-9 && a.h >= G.CROP_MIN - 1e-9);
});
ok('composeCrop：提案 × 已生效几何 = 嵌套窗口（Android M:4427-4434）', () => {
  const base = { x: 0.1, y: 0.2, w: 0.5, h: 0.4 };
  const pending = { x: 0.5, y: 0.5, w: 0.5, h: 0.5 };
  const c = G.composeCrop(base, pending);
  assert.ok(near(c.x, 0.35) && near(c.y, 0.4) && near(c.w, 0.25) && near(c.h, 0.2));
});
ok('composeCrop：结果始终落在 [0,1] 内', () => {
  const c = G.composeCrop({ x: 0.9, y: 0.9, w: 0.2, h: 0.2 }, { x: 0.9, y: 0.9, w: 0.9, h: 0.9 });
  assert.ok(c.x >= 0 && c.y >= 0 && c.x + c.w <= 1 + 1e-9 && c.y + c.h <= 1 + 1e-9);
});

// ---------------------------------------------------------------------------
console.log('\n7. G1 裁切退化修复：normalizeCrop / 退化保护 / 重置后再应用 / 旧配方修复');
ok('normalizeCrop：w=0.000319 抬到 MIN_CROP，x/y/w/h 全部满足不变量', () => {
  const c = G.normalizeCrop({ x: -0.2, y: 0.99, w: 0.000319, h: 0.000319 });
  assert.equal(c.w, G.MIN_CROP);
  assert.equal(c.h, G.MIN_CROP);
  assert.ok(c.x >= 0 && c.y >= 0);
  assert.ok(c.x + c.w <= 1 + 1e-12 && c.y + c.h <= 1 + 1e-12);
});
ok('normalizeCrop：越界 w/h 夹到 1，x/y 连带收回（x+w<=1）', () => {
  const c = G.normalizeCrop({ x: 0.9, y: 0.8, w: 5, h: 5 });
  assert.equal(c.w, 1);
  assert.equal(c.h, 1);
  assert.equal(c.x, 0);
  assert.equal(c.y, 0);
});
ok('clampCrop 与 normalizeCrop 同一组不变量，且往返幂等', () => {
  const raw = { x: 0.3, y: 0.2, w: 0.4, h: 0.5 };
  const once = G.clampCrop(raw);
  const twice = G.clampCrop(once);
  assert.deepEqual(once, raw);
  assert.deepEqual(twice, once);
  assert.deepEqual(G.normalizeCrop(G.normalizeCrop({ x: 1, y: 1, w: 0, h: 0 })),
    G.normalizeCrop({ x: 1, y: 1, w: 0, h: 0 }));
});
ok('isDegenerateCrop：w*h < MIN_CROP² 为 true，正常框为 false', () => {
  assert.equal(G.isDegenerateCrop({ x: 0, y: 0, w: 0.000319, h: 0.000319 }), true);
  assert.equal(G.isDegenerateCrop({ x: 0, y: 0, w: 0.05, h: 0.04 }), true);
  assert.equal(G.isDegenerateCrop({ x: 0, y: 0, w: 0.05, h: 0.05 }), false);
  assert.equal(G.isDegenerateCrop({ x: 0, y: 0, w: 0.4, h: 0.5 }), false);
});
ok('重置后再应用：清掉生效裁切后 composeCrop(满幅, 满幅) == 满幅（旧逻辑会写回旧裁切）', () => {
  const oldCrop = { x: 0.2, y: 0.3, w: 0.4, h: 0.3 };
  // 旧实现：只清提案，应用 = composeCrop(旧crop, 满幅) → 旧 crop 原样写回（事故根因）。
  assert.deepEqual(G.composeCrop(oldCrop, { x: 0, y: 0, w: 1, h: 1 }), oldCrop);
  // G1：重置同时清生效 crop，应用得到满幅。
  assert.deepEqual(G.composeCrop({ x: 0, y: 0, w: 1, h: 1 }, { x: 0, y: 0, w: 1, h: 1 }),
    { x: 0, y: 0, w: 1, h: 1 });
});
ok('旧退化配方修复：parseGeometry 把 w=0.000319 读成 MIN_CROP 并打一次性日志', () => {
  const logs = [];
  const orig = console.info;
  console.info = (msg) => { logs.push(String(msg)); };
  try {
    const g = G.parseGeometry({
      quarterTurns: 0, rotationDeg: 0, flipH: false, flipV: false,
      crop: { x: 0.1, y: 0.1, w: 0.000319, h: 0.000319 }, lockGate: true
    });
    assert.equal(g.crop.w, G.MIN_CROP);
    assert.equal(g.crop.h, G.MIN_CROP);
    assert.ok(g.crop.x + g.crop.w <= 1 + 1e-12);
    assert.ok(logs.some((l) => l === 'crop: repaired 0.000319 -> 0.05'), logs.join('|'));
    // 同一个值第二次读：去重后不再打日志。
    const before = logs.length;
    G.parseGeometry({
      quarterTurns: 0, rotationDeg: 0, flipH: false, flipV: false,
      crop: { x: 0.1, y: 0.1, w: 0.000319, h: 0.000319 }, lockGate: true
    });
    assert.equal(logs.length, before);
  } finally {
    console.info = orig;
  }
});


console.log(`\n${pass} passed, ${fails.length} failed`);
if (fails.length) process.exit(1);
console.log('ALL OK (geometryParams)');
