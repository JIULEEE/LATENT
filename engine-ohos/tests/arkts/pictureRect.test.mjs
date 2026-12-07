// v0.55.0 / N1：带边框时对比视图的对齐——引擎片门四角 → 画面区 → 原图摆放。
//
// 这里用一份与引擎同式的布局模型（`overscan.cpp` 的 canvas→film 仿射 + `spk_overscan_canvas.comp`
// 的取样式）生成片门四角，再反过来验证：原图的任意一点经 `placePicture()` 摆到舞台上之后，
// 与成片里引擎实际取样那一点的位置差。
import assert from 'node:assert/strict';
import { copyFileSync, mkdirSync, readFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '../../..');
const BUILD = join(HERE, '.build');
mkdirSync(BUILD, { recursive: true });
copyFileSync(join(ROOT, 'app/entry/src/main/ets/model/splitMath.ets'), join(BUILD, 'splitMath.ts'));
const M = await import(pathToFileURL(join(BUILD, 'splitMath.ts')).href);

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

/**
 * 引擎布局的最小复刻。frameW×frameH = 进 overscan 的画面像素；px = mm/像素。
 * margin = 沿走片方向两端各多出的像素；rebate = 片门两侧的片基（mm）；
 * rotDeg / ds / dt = 扫描套准的倾斜与平移；pairAdv > 0 = 半格双帧。
 */
function layout(o) {
  const px = o.px;
  const imgW = o.frameW * px;
  const imgH = o.frameH * px;
  const vertical = o.vertical;
  let gateAlong = vertical ? imgH : imgW;
  const pairAdv = o.pairAdv ?? 0;
  gateAlong -= pairAdv;
  const gateAcross = vertical ? imgW : imgH;
  const filmW = gateAcross + o.rebateLo + o.rebateHi;
  const gateT0 = o.rebateLo;
  const tLo = -o.carrier;
  const tHi = filmW + o.carrier;
  const alongPx = (vertical ? o.frameH : o.frameW) + 2 * o.margin;
  const acrossPx = Math.round((tHi - tLo) / px);
  const canvasW = vertical ? acrossPx : alongPx;
  const canvasH = vertical ? alongPx : acrossPx;
  const tOrigin = gateT0 - Math.round((gateT0 - tLo) / px) * px;
  const sOrigin = -o.margin * px;
  const rot = (o.rotDeg ?? 0) * Math.PI / 180;
  const c = Math.cos(rot);
  const sn = Math.sin(rot);
  const A = vertical ? [sn, c, -c, sn] : [c, -sn, sn, c];
  const cu = 0.5 * canvasW * px;
  const cv = 0.5 * canvasH * px;
  const cs = sOrigin + 0.5 * alongPx * px + (o.ds ?? 0);
  const ct = tOrigin + 0.5 * acrossPx * px + (o.dt ?? 0);
  const toCanvas = (s, t) => {
    const det = A[0] * A[3] - A[1] * A[2];
    const dsv = s - cs;
    const dtv = t - ct;
    const u = (A[3] * dsv - A[1] * dtv) / det + cu;
    const v = (-A[2] * dsv + A[0] * dtv) / det + cv;
    return [u / px, v / px];
  };
  const gates = [];
  const n = pairAdv > 0 ? 2 : 1;
  for (let k = 0; k < n; k++) {
    const s0 = k * pairAdv;
    const s1 = s0 + gateAlong;
    const t0 = gateT0;
    const t1 = t0 + gateAcross;
    const q = [];
    for (const [s, t] of [[s0, t0], [s1, t0], [s1, t1], [s0, t1]]) {
      const [x, y] = toCanvas(s, t);
      q.push(x / canvasW, y / canvasH);
    }
    gates.push(q);
  }
  /** 画面像素 (fx, fy)（连续坐标，0…frameW / 0…frameH）在画布上的位置——shader 取样式的反函数。 */
  const pictureToCanvas = (fx, fy) => {
    let s;
    let t;
    if (!vertical) {
      s = fx * px;
      t = gateT0 + fy * px;
    } else {
      t = gateT0 + gateAcross - fx * px;
      s = fy * px;
    }
    return toCanvas(s, t);
  };
  return { canvasW, canvasH, vertical, gates, pictureToCanvas, frameW: o.frameW, frameH: o.frameH };
}

/** 原图上的归一化点 (a, b) 经 placePicture 摆放（含旋转）后在舞台上的位置。 */
function placedPoint(p, a, b) {
  const cx = p.x + p.w / 2;
  const cy = p.y + p.h / 2;
  const lx = (a - 0.5) * p.w;
  const ly = (b - 0.5) * p.h;
  const r = p.angle * Math.PI / 180;
  return [cx + lx * Math.cos(r) - ly * Math.sin(r), cy + lx * Math.sin(r) + ly * Math.cos(r)];
}

/** 一例的最大错位（vp）：原图 5×5 个点，摆放后 vs 成片里同一点。 */
function worstOffset(L, stageW, stageH) {
  const al = M.alignRect(stageW, stageH, L.canvasW, L.canvasH);
  const pr = M.pictureRectFromGates(L.canvasW, L.canvasH, L.vertical, L.gates);
  assert.ok(pr !== null, '引擎几何应被接受');
  const p = M.placePicture(al, pr);
  let worst = 0;
  for (let i = 0; i <= 4; i++) {
    for (let j = 0; j <= 4; j++) {
      const a = i / 4;
      const b = j / 4;
      const [x, y] = L.pictureToCanvas(a * L.frameW, b * L.frameH);
      const wantX = al.x + (x / L.canvasW) * al.w;
      const wantY = al.y + (y / L.canvasH) * al.h;
      const [gx, gy] = placedPoint(p, a, b);
      worst = Math.max(worst, Math.hypot(gx - wantX, gy - wantY));
    }
  }
  return { worst, p, al, pr };
}

/** 旧摆法（原图铺满整张成片）的最大错位，作「改前」对照。 */
function worstOffsetOld(L, stageW, stageH) {
  const al = M.alignRect(stageW, stageH, L.canvasW, L.canvasH);
  let worst = 0;
  for (let i = 0; i <= 4; i++) {
    for (let j = 0; j <= 4; j++) {
      const a = i / 4;
      const b = j / 4;
      const [x, y] = L.pictureToCanvas(a * L.frameW, b * L.frameH);
      const wantX = al.x + (x / L.canvasW) * al.w;
      const wantY = al.y + (y / L.canvasH) * al.h;
      worst = Math.max(worst, Math.hypot(al.x + a * al.w - wantX, al.y + b * al.h - wantY));
    }
  }
  return worst;
}

const STAGE_W = 360;
const STAGE_H = 420;
const CASES = [
  { name: '135 横幅（36×24，横走片）',
    o: { frameW: 1600, frameH: 1067, px: 36 / 1600, vertical: false, margin: 90, rebateLo: 5.4, rebateHi: 5.6, carrier: 1.2, rotDeg: 0.21, ds: 0.07, dt: -0.05 } },
  { name: '135 竖幅（24×36，竖走片）',
    o: { frameW: 1067, frameH: 1600, px: 36 / 1600, vertical: true, margin: 90, rebateLo: 5.5, rebateHi: 5.5, carrier: 1.2, rotDeg: -0.3, ds: -0.06, dt: 0.04 } },
  { name: '135 半格双帧（37:24 拼版，横走片，两个片门）',
    o: { frameW: 1600, frameH: 1038, px: 37 / 1600, vertical: false, margin: 80, rebateLo: 5.5, rebateHi: 5.5, carrier: 1.0, rotDeg: 0.12, ds: 0.03, dt: 0.02, pairAdv: 19 } },
  { name: '135 半格双帧竖拿（24:37，竖走片，两个片门）',
    o: { frameW: 1038, frameH: 1600, px: 37 / 1600, vertical: true, margin: 80, rebateLo: 5.5, rebateHi: 5.5, carrier: 1.0, rotDeg: -0.18, ds: 0.02, dt: -0.03, pairAdv: 19 } },
  { name: '120 6×6（方幅，横走片，片门偏心 0.45mm）',
    o: { frameW: 1600, frameH: 1600, px: 56 / 1600, vertical: false, margin: 110, rebateLo: 2.26, rebateHi: 3.28, carrier: 2.0, rotDeg: 0.35, ds: 0.1, dt: 0.08 } },
  { name: '旋转 90° 后的 135（画面 1067×1600，竖走片，无套准偏差）',
    o: { frameW: 1067, frameH: 1600, px: 36 / 1600, vertical: true, margin: 90, rebateLo: 5.5, rebateHi: 5.5, carrier: 1.2, rotDeg: 0, ds: 0, dt: 0 } }
];

console.log('\n1. 边框开：原图摆在画面区上');
for (const c of CASES) {
  ok(`${c.name}：原图与成片画面区逐点重合（< 0.01 vp）`, () => {
    const L = layout(c.o);
    const r = worstOffset(L, STAGE_W, STAGE_H);
    const old = worstOffsetOld(L, STAGE_W, STAGE_H);
    console.log(`       画布 ${L.canvasW}x${L.canvasH} 片门 ${L.gates.length} 个 → ` +
      `画面区 cx=${r.pr.cx.toFixed(4)} cy=${r.pr.cy.toFixed(4)} w=${r.pr.w.toFixed(4)} h=${r.pr.h.toFixed(4)} ` +
      `tilt=${r.pr.angle.toFixed(3)}°；最大错位 改前 ${old.toFixed(2)} vp → 改后 ${r.worst.toExponential(2)} vp`);
    assert.ok(r.worst < 0.01, `worst ${r.worst}`);
    assert.ok(old > 3, `旧摆法应明显错位，实际 ${old}`);
    // 画面区的像素宽高比 = 进 overscan 的画面宽高比（引擎是 1:1 拷贝，不缩放）。
    const ratio = (r.pr.w * L.canvasW) / (r.pr.h * L.canvasH);
    assert.ok(Math.abs(ratio - c.o.frameW / c.o.frameH) < 1e-6, `ratio ${ratio}`);
  });
}
ok('半格双帧：画面区 = 第一个片门起点到第二个片门终点（含片间距），不是单个片门', () => {
  const L = layout(CASES[2].o);
  const pr = M.pictureRectFromGates(L.canvasW, L.canvasH, false, L.gates);
  const one = M.pictureRectFromGates(L.canvasW, L.canvasH, false, [L.gates[0]]);
  assert.ok(Math.abs(pr.w * L.canvasW - 1600) < 1e-6, `pair w ${pr.w * L.canvasW}`);
  assert.ok(Math.abs(one.w * L.canvasW - 1600 * 18 / 37) < 1e-6, `single w ${one.w * L.canvasW}`);
});

console.log('\n2. 边框关 / 几何不可信：与原来完全一样');
ok('placePicture(al, null) 逐字段等于 alignRect()（零回归）', () => {
  for (const [sw, sh, iw, ih] of [[360, 420, 1600, 1067], [360, 420, 1067, 1600], [411, 300, 1672, 1254], [0, 0, 5, 5]]) {
    const al = M.alignRect(sw, sh, iw, ih);
    const p = M.placePicture(al, null);
    assert.deepEqual(p, { x: al.x, y: al.y, w: al.w, h: al.h, angle: 0 });
    // 旧页面写法：宽高 = al.w / al.h，位置 = (stage − w) / 2。
    assert.ok(Math.abs(p.x - (sw - al.w) / 2) < 1e-12 && Math.abs(p.y - (sh - al.h) / 2) < 1e-12);
  }
});
ok('不可信的几何一律 null：缺片门 / 3 个片门 / NaN / 画布为 0 / 倾斜 > 1° / 镜像 / 跑出画布', () => {
  const L = layout(CASES[0].o);
  const g = L.gates;
  const f = M.pictureRectFromGates;
  assert.equal(f(L.canvasW, L.canvasH, false, undefined), null);
  assert.equal(f(L.canvasW, L.canvasH, false, []), null);
  assert.equal(f(L.canvasW, L.canvasH, false, [g[0], g[0], g[0]]), null);
  assert.equal(f(L.canvasW, L.canvasH, false, [g[0].slice(0, 6)]), null);
  assert.equal(f(L.canvasW, L.canvasH, false, [g[0].map((v, i) => (i === 3 ? NaN : v))]), null);
  assert.equal(f(0, L.canvasH, false, g), null);
  assert.equal(f(L.canvasW, L.canvasH, true, g), null, '横走片的四角按竖走片读 → 角序不对');
  const tilted = layout(Object.assign({}, CASES[0].o, { rotDeg: 3 }));
  assert.equal(f(tilted.canvasW, tilted.canvasH, false, tilted.gates), null);
  assert.equal(f(L.canvasW, L.canvasH, false, [g[0].map((v, i) => (i % 2 === 0 ? v + 0.4 : v))]), null);
  const mirrored = [[g[0][2], g[0][3], g[0][0], g[0][1], g[0][6], g[0][7], g[0][4], g[0][5]]];
  assert.equal(f(L.canvasW, L.canvasH, false, mirrored), null);
});

console.log('\n3. 接线（源码）');
ok('native：片门几何随 render 回包带回，不新增要拿 g_mu 的同步 NAPI', () => {
  const cpp = readFileSync(join(ROOT, 'app/entry/src/main/cpp/napi_session.cpp'), 'utf8');
  assert.match(cpp, /spk_overscan_geometry\(slot\.session, &overscan_json\)/);
  assert.match(cpp, /\\"progress\\":%s,\\"overscan\\":%s,\\"in_memory\\":%s,/);
  assert.equal((cpp.match(/spk_overscan_geometry\(/g) ?? []).length, 1, '只在渲染那一处调用');
  const dts = readFileSync(join(ROOT, 'app/entry/src/main/cpp/types/liblatent/Index.d.ts'), 'utf8');
  assert.ok(!/overscanGeometry/.test(dts), '没有单独的查询函数');
});
ok('VM：两条真渲染路径在 publishFrame 之前记画面区；换项目清空；mock 记 null', () => {
  const vm = readFileSync(join(ROOT, 'app/entry/src/main/ets/viewmodels/EditorVM.ets'), 'utf8');
  assert.match(vm, /@Trace pictureRect: PictureRect \| null = null;/);
  assert.equal((vm.match(/this\.notePictureRect\(report\.overscan\);\r?\n\s+this\.publishFrame\(/g) ?? []).length, 2);
  assert.equal((vm.match(/this\.notePictureRect\(undefined\);\r?\n\s+this\.publishFrame\(/g) ?? []).length, 1);
  assert.match(vm, /this\.height = 0;\r?\n\s+this\.pictureRect = null;/);
  assert.match(vm, /pictureRectFromGates\(o\.canvas_w \?\? 0, o\.canvas_h \?\? 0, o\.vertical === true, o\.gates\)/);
});
ok('页面：新分支只在 pictureRect !== null 时进；旧分支（Cover + alignW/alignH）一字未动', () => {
  const s = readFileSync(join(ROOT, 'app/entry/src/main/ets/components/CanvasStage.ets'), 'utf8').replace(/\r\n/g, '\n');
  assert.match(s, /if \(this\.comparing && this\.vm\.pictureRect !== null\) \{/);
  assert.match(s, /\} else if \(this\.splitMode && this\.stageW > 0 && this\.vm\.pictureRect !== null\) \{/);
  const oldCompare = `        } else if (this.comparing) {
          Image(this.originalPixmap as image.PixelMap)
            .width(this.alignW())
            .height(this.alignH())
            .objectFit(ImageFit.Cover)
            .position({ x: (this.stageW - this.alignW()) / 2, y: (this.stageH - this.alignH()) / 2 })
            .transition(TransitionEffect.OPACITY.animation({ duration: 250 }))
`;
  const oldSplit = `        } else if (this.splitMode && this.stageW > 0) {
          Stack({ alignContent: Alignment.TopStart }) {
            // 原图与成片同矩形、同缩放：拖动分割线时画面是"被揭开/盖住"，不是"在滑"。
            Image(this.originalPixmap as image.PixelMap)
              .width(this.alignW())
              .height(this.alignH())
              .objectFit(ImageFit.Cover)
              .interpolation(ImageInterpolation.High)
              .position({ x: (this.stageW - this.alignW()) / 2, y: (this.stageH - this.alignH()) / 2 })
          }
          .width(this.splitX())
          .height(this.stageH)
          .position({ x: 0, y: 0 })
          .clip(true)
        }
`;
  assert.ok(s.includes(oldCompare), '按住对比的旧分支');
  assert.ok(s.includes(oldSplit), '分屏的旧分支');
  assert.equal((s.match(/\.objectFit\(ImageFit\.Fill\)\n\s+(?:\.interpolation\(ImageInterpolation\.High\)\n\s+)?\.position\(\{ x: this\.pic\(\)\.x, y: this\.pic\(\)\.y \}\)\n\s+\.rotate\(\{ angle: this\.pic\(\)\.angle \}\)/g) ?? []).length, 2);
});

console.log(`\npictureRect: ${pass} passed, ${fails.length} failed`);
if (fails.length) {
  console.log(`FAILED: ${fails.join(' / ')}`);
  process.exit(1);
}
