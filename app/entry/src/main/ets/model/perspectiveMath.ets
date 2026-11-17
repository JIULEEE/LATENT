/**
 * 做什么：A2 透视（梯形校正）的**纯数学层** —— 单应求解 + 合法性闸 + 最大内接轴对齐矩形。
 * 依赖谁：无（零 @kit、零相对 import），`engine-ohos/tests/arkts/run.sh` 直接 cp 成 .ts 用 node 跑。
 * 被谁用：model/geometryParams（中性判据 / 序列化 / 自动内接裁切）、components/CropOverlay
 *         （透视手柄约束）、viewmodels/EditorVM（烘片门时会话四角重映射）。
 *
 * ⚠️ 与引擎 `engine-ohos/upstream/engine/src/core/keystone.hpp` **逐字同构**（155 §A2）：
 *   quad = **入射帧（会话输入帧）的四角**在校正输出帧里的归一化位置（y 向下），
 *   identity = tl(0,0) tr(1,0) br(1,1) bl(0,1)；三道闸：坐标 ∈ [-0.5,1.5]、凸、面积 ≥ 25%。
 *   引擎 shader 把 H 用在「旋转/镜像/裁切解析后的未裁帧坐标」上：`H(p)` 给出采样点，
 *   p ∈ quad ⇒ 采样落在源帧内，p ∉ quad ⇒ 采样越界（黑角/边缘拉伸）。
 *   因此**发给引擎的裁切必须 ⊆ quad**：`maxInscribedForQuad` = max{轴对齐矩形 ⊆
 *   quad ∩ 参考窗} ⇒ 成片无黑边（155 §A2 第 3 条）。
 *
 * `maxInscribedRectInPoly`：凸多边形（顶点数 ≤8：quad ∩ 两轴对齐窗求交）内的最大面积
 *   轴对齐内接矩形。面积 f(a,b) = (b−a)·(min(r(a),r(b)) − max(l(a),l(b)))，
 *   l 凸 / r 凹、只在顶点高度折。解法 = 候选播种（折点两两）→ **交替精确上升**
 *   （固定一端，另一端在每段上解三种宽度取法的分段二次驻点 + 段端点）→
 *   两级收缩网格兜底。所有候选经 `rectAt` 用真实截面重算 ⇒ **返回矩形必落在多边形内**
 *   （合法性由构造保证；枚举只影响最优性）。与 800² 暴力网格对拍误差 <0.5%
 *   （`engine-ohos/tests/arkts/perspective.test.mjs`）。
 *
 * 坐标系：y 向下、归一化。本文件**不知道**旋转/镜像 —— 那些换算在 geometryParams。
 */

/** 归一化平面点（透视允许越界到 [-0.5,1.5]）。 */
export interface PersPoint {
  x: number;
  y: number;
}

/** 四边形（八分量平铺，镜像引擎 `KeystoneQuad` 的字段名）。 */
export interface PersQuad {
  tl_x: number;
  tl_y: number;
  tr_x: number;
  tr_y: number;
  br_x: number;
  br_y: number;
  bl_x: number;
  bl_y: number;
}

/** 轴对齐矩形（归一化，左上角 + 宽高）。 */
export interface PersRect {
  x: number;
  y: number;
  w: number;
  h: number;
}

/** 单位方框（引擎会话帧的 [0,1]²）。 */
export const PERS_UNIT_RECT: PersRect = { x: 0, y: 0, w: 1, h: 1 };

const PERS_EPS = 1e-12;

/** identity 四角（= 引擎默认值）。 */
export function persIdentityQuad(): PersQuad {
  return { tl_x: 0, tl_y: 0, tr_x: 1, tr_y: 0, br_x: 1, br_y: 1, bl_x: 0, bl_y: 1 };
}

export function persIsIdentityQuad(q: PersQuad): boolean {
  return q.tl_x === 0 && q.tl_y === 0 && q.tr_x === 1 && q.tr_y === 0 &&
    q.br_x === 1 && q.br_y === 1 && q.bl_x === 0 && q.bl_y === 1;
}

/** 坐标范围闸（`keystone_coords_in_range`）：全部 ∈ [-0.5, 1.5]。 */
export function persQuadInRange(q: PersQuad): boolean {
  const v: number[] = [q.tl_x, q.tl_y, q.tr_x, q.tr_y, q.br_x, q.br_y, q.bl_x, q.bl_y];
  for (let i = 0; i < 8; i++) {
    if (!(v[i] >= -0.5) || !(v[i] <= 1.5)) return false;
  }
  return true;
}

/** 合法性闸（`keystone_valid`）：凸四边形且面积 ≥ 25%（shoelace |area2| ≥ 0.5）。 */
export function persQuadValid(q: PersQuad): boolean {
  if (!persQuadInRange(q)) return false;
  const x: number[] = [q.tl_x, q.tr_x, q.br_x, q.bl_x];
  const y: number[] = [q.tl_y, q.tr_y, q.br_y, q.bl_y];
  let area2 = 0;
  for (let i = 0; i < 4; i++) {
    const j = (i + 1) % 4;
    area2 += x[i] * y[j] - x[j] * y[i];
  }
  if (Math.abs(area2) < 0.5) return false;
  const sign = area2 > 0 ? 1 : -1;
  for (let i = 0; i < 4; i++) {
    const j = (i + 1) % 4;
    const k = (i + 2) % 4;
    const ex1 = x[j] - x[i];
    const ey1 = y[j] - y[i];
    const ex2 = x[k] - x[j];
    const ey2 = y[k] - y[j];
    if (sign * (ex1 * ey2 - ex2 * ey1) <= 1e-9) return false;
  }
  return true;
}

/** 逐坐标夹进 [-0.5,1.5]（NaN 归位到该角的 identity 值），不做凸性判断。 */
export function persClampQuadCoords(q: PersQuad): PersQuad {
  const id = persIdentityQuad();
  const raw: number[] = [q.tl_x, q.tl_y, q.tr_x, q.tr_y, q.br_x, q.br_y, q.bl_x, q.bl_y];
  const def: number[] = [id.tl_x, id.tl_y, id.tr_x, id.tr_y, id.br_x, id.br_y, id.bl_x, id.bl_y];
  const c: number[] = [];
  for (let i = 0; i < 8; i++) {
    const v = typeof raw[i] === 'number' && isFinite(raw[i]) ? raw[i] : def[i];
    const clamped = v < -0.5 ? -0.5 : (v > 1.5 ? 1.5 : v);
    c.push(clamped);
  }
  return { tl_x: c[0], tl_y: c[1], tr_x: c[2], tr_y: c[3],
    br_x: c[4], br_y: c[5], bl_x: c[6], bl_y: c[7] };
}

/** 非法四边形回 identity（`keystone_sanitize`）。 */
export function persSanitizeQuad(q: PersQuad): PersQuad {
  if (persIsIdentityQuad(q) || persQuadValid(q)) return q;
  return persIdentityQuad();
}

/** 取第 `corner` 个角（0=tl / 1=tr / 2=br / 3=bl）。 */
export function persCorner(q: PersQuad, corner: number): PersPoint {
  if (corner === 1) return { x: q.tr_x, y: q.tr_y };
  if (corner === 2) return { x: q.br_x, y: q.br_y };
  if (corner === 3) return { x: q.bl_x, y: q.bl_y };
  return { x: q.tl_x, y: q.tl_y };
}

/** 换掉第 `corner` 个角（返回新对象，不改入参）。 */
function withCorner(q: PersQuad, corner: number, x: number, y: number): PersQuad {
  if (corner === 1) return { tl_x: q.tl_x, tl_y: q.tl_y, tr_x: x, tr_y: y,
    br_x: q.br_x, br_y: q.br_y, bl_x: q.bl_x, bl_y: q.bl_y };
  if (corner === 2) return { tl_x: q.tl_x, tl_y: q.tl_y, tr_x: q.tr_x, tr_y: q.tr_y,
    br_x: x, br_y: y, bl_x: q.bl_x, bl_y: q.bl_y };
  if (corner === 3) return { tl_x: q.tl_x, tl_y: q.tl_y, tr_x: q.tr_x, tr_y: q.tr_y,
    br_x: q.br_x, br_y: q.br_y, bl_x: x, bl_y: y };
  return { tl_x: x, tl_y: y, tr_x: q.tr_x, tr_y: q.tr_y,
    br_x: q.br_x, br_y: q.br_y, bl_x: q.bl_x, bl_y: q.bl_y };
}

/**
 * UI 拖角：把 `corner` 拖到 (x,y)，返回**必过引擎 `keystone_valid`** 的新四角
 * （范围 [-0.5,1.5] / 严格凸 / 面积 ≥25%）。
 * 非法目标沿「原角 → 目标」线段二分回退到最近的合法点（24 次 ⇒ 误差 < 1e-7），
 * 因此拖动过程中永远不会把非法 quad 交给 clamp/引擎去 sanitize（否则画面会跳回 identity）。
 * 入参非法时先 sanitize（与引擎同口径），NaN/Infinity 目标直接忽略。
 */
export function persDragCorner(q: PersQuad, corner: number, x: number, y: number): PersQuad {
  const safe = persQuadValid(q) ? q : persSanitizeQuad(q);
  if (typeof x !== 'number' || !isFinite(x) || typeof y !== 'number' || !isFinite(y)) return safe;
  const cx = x < -0.5 ? -0.5 : (x > 1.5 ? 1.5 : x);
  const cy = y < -0.5 ? -0.5 : (y > 1.5 ? 1.5 : y);
  const target = withCorner(safe, corner, cx, cy);
  if (persQuadValid(target)) return target;
  const from = persCorner(safe, corner);
  let lo = 0;
  let hi = 1;
  let best = safe;
  for (let i = 0; i < 24; i++) {
    const t = (lo + hi) / 2;
    const cand = withCorner(safe, corner,
      from.x + (cx - from.x) * t, from.y + (cy - from.y) * t);
    if (persQuadValid(cand)) {
      lo = t;
      best = cand;
    } else {
      hi = t;
    }
  }
  return best;
}

/** 单位正方形 → 四边形（`unit_square_to_quad`），行主序 3×3。 */
export function persUnitSquareToQuad(q: PersQuad): number[] {
  const m: number[] = [1, 0, 0, 0, 1, 0, 0, 0, 1];
  if (persIsIdentityQuad(q)) return m;
  if (!persQuadValid(q)) return m;
  const x0 = q.tl_x, y0 = q.tl_y;
  const x1 = q.tr_x, y1 = q.tr_y;
  const x2 = q.br_x, y2 = q.br_y;
  const x3 = q.bl_x, y3 = q.bl_y;
  const sx = x0 - x1 + x2 - x3;
  const sy = y0 - y1 + y2 - y3;
  if (Math.abs(sx) < PERS_EPS && Math.abs(sy) < PERS_EPS) {
    // 平行四边形：仿射分支，一般公式的 0/0 在这里手动抵消（与引擎同式）。
    m[0] = x1 - x0; m[1] = x3 - x0; m[2] = x0;
    m[3] = y1 - y0; m[4] = y3 - y0; m[5] = y0;
    return m;
  }
  const dx1 = x1 - x2, dy1 = y1 - y2;
  const dx2 = x3 - x2, dy2 = y3 - y2;
  const den = dx1 * dy2 - dx2 * dy1;
  if (Math.abs(den) < PERS_EPS) return m;
  const g = (sx * dy2 - dx2 * sy) / den;
  const k = (dx1 * sy - sx * dy1) / den;
  m[0] = x1 - x0 + g * x1; m[1] = x3 - x0 + k * x3; m[2] = x0;
  m[3] = y1 - y0 + g * y1; m[4] = y3 - y0 + k * y3; m[5] = y0;
  m[6] = g; m[7] = k; m[8] = 1;
  return m;
}

/** 3×3 求逆（`mat3_inverse`），行列式过小时返回单位阵。 */
export function persMat3Inverse(a: number[]): number[] {
  const inv: number[] = [1, 0, 0, 0, 1, 0, 0, 0, 1];
  const det = a[0] * (a[4] * a[8] - a[5] * a[7]) -
    a[1] * (a[3] * a[8] - a[5] * a[6]) +
    a[2] * (a[3] * a[7] - a[4] * a[6]);
  if (Math.abs(det) < PERS_EPS) return inv;
  const s = 1 / det;
  inv[0] = (a[4] * a[8] - a[5] * a[7]) * s;
  inv[1] = (a[2] * a[7] - a[1] * a[8]) * s;
  inv[2] = (a[1] * a[5] - a[2] * a[4]) * s;
  inv[3] = (a[5] * a[6] - a[3] * a[8]) * s;
  inv[4] = (a[0] * a[8] - a[2] * a[6]) * s;
  inv[5] = (a[2] * a[3] - a[0] * a[5]) * s;
  inv[6] = (a[3] * a[7] - a[4] * a[6]) * s;
  inv[7] = (a[1] * a[6] - a[0] * a[7]) * s;
  inv[8] = (a[0] * a[4] - a[1] * a[3]) * s;
  return inv;
}

/** resampler 的方向：校正输出位置 → 入射帧采样位置（`keystone_homography`）。 */
export function persHomography(q: PersQuad): number[] {
  if (persIsIdentityQuad(q)) return [1, 0, 0, 0, 1, 0, 0, 0, 1];
  if (!persQuadValid(q)) return [1, 0, 0, 0, 1, 0, 0, 0, 1];
  return persMat3Inverse(persUnitSquareToQuad(q));
}

/** 单应作用于点（`keystone_apply`）。 */
export function persApply(h: number[], x: number, y: number): PersPoint {
  const den = h[6] * x + h[7] * y + h[8];
  const inv = Math.abs(den) > PERS_EPS ? 1 / den : 1;
  return { x: (h[0] * x + h[1] * y + h[2]) * inv, y: (h[3] * x + h[4] * y + h[5]) * inv };
}

/** 四边形面积（shoelace 绝对值；identity = 1）。 */
export function persQuadArea(q: PersQuad): number {
  const x: number[] = [q.tl_x, q.tr_x, q.br_x, q.bl_x];
  const y: number[] = [q.tl_y, q.tr_y, q.br_y, q.bl_y];
  let area2 = 0;
  for (let i = 0; i < 4; i++) {
    const j = (i + 1) % 4;
    area2 += x[i] * y[j] - x[j] * y[i];
  }
  return Math.abs(area2) / 2;
}

/** 四边形 → 顺时针顶点表（tl,tr,br,bl）。 */
export function persQuadToPoly(q: PersQuad): PersPoint[] {
  return [
    { x: q.tl_x, y: q.tl_y },
    { x: q.tr_x, y: q.tr_y },
    { x: q.br_x, y: q.br_y },
    { x: q.bl_x, y: q.bl_y }
  ];
}

/**
 * 半平面裁剪（Sutherland–Hodgman 的一刀）：只留
 * `useX ? (keepLess ? x ≤ c : x ≥ c) : (keepLess ? y ≤ c : y ≥ c)` 的部分。输入必须凸。
 */
function clipHalfPlane(poly: PersPoint[], useX: boolean, keepLess: boolean,
  c: number): PersPoint[] {
  const result: PersPoint[] = [];
  const n = poly.length;
  if (n === 0) return result;
  for (let i = 0; i < n; i++) {
    const a = poly[i];
    const b = poly[(i + 1) % n];
    const av = useX ? a.x : a.y;
    const bv = useX ? b.x : b.y;
    const aIn = keepLess ? av <= c : av >= c;
    const bIn = keepLess ? bv <= c : bv >= c;
    if (aIn) result.push({ x: a.x, y: a.y });
    if (aIn !== bIn) {
      const t = (c - av) / (bv - av);
      result.push({ x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t });
    }
  }
  return result;
}

/** 凸多边形 ∩ 轴对齐矩形（四刀；空表 = 无交集）。 */
export function persClipPolyRect(poly: PersPoint[], rect: PersRect): PersPoint[] {
  let out: PersPoint[] = poly;
  out = clipHalfPlane(out, false, false, rect.y);            // y ≥ top
  if (out.length === 0) return out;
  out = clipHalfPlane(out, false, true, rect.y + rect.h);    // y ≤ bottom
  if (out.length === 0) return out;
  out = clipHalfPlane(out, true, false, rect.x);             // x ≥ left
  if (out.length === 0) return out;
  out = clipHalfPlane(out, true, true, rect.x + rect.w);     // x ≤ right
  return out;
}

/** 凸多边形在高度 y 的水平截线 [l, r]；无交集时 r < l。 */
export function persSection(poly: PersPoint[], y: number): PersPoint {
  let lo = Number.POSITIVE_INFINITY;
  let hi = Number.NEGATIVE_INFINITY;
  const n = poly.length;
  for (let i = 0; i < n; i++) {
    const a = poly[i];
    const b = poly[(i + 1) % n];
    const y0 = a.y;
    const y1 = b.y;
    if (!((y0 <= y && y <= y1) || (y1 <= y && y <= y0))) continue;
    if (y1 === y0) {
      if (a.x < lo) lo = a.x;
      if (a.x > hi) hi = a.x;
      continue;
    }
    const t = (y - y0) / (y1 - y0);
    const x = a.x + (b.x - a.x) * t;
    if (x < lo) lo = x;
    if (x > hi) hi = x;
  }
  return { x: lo, y: hi };
}

/** 高度 y 处截线左右端点；无交集返回 null。 */
function sectionLR(poly: PersPoint[], y: number): PersPoint | null {
  const s = persSection(poly, y);
  if (!(s.x <= s.y)) return null;
  return { x: s.x, y: s.y };
}

/** 区间 [a,b]（端点可任意先后）上**真实**的内接矩形：两端截面重算 ⇒ 返回必落在多边形内。 */
function rectAt(poly: PersPoint[], a: number, b: number): PersRect | null {
  const lo = Math.min(a, b);
  const hi = Math.max(a, b);
  if (!(hi - lo > 1e-15)) return null;
  const sa = sectionLR(poly, lo);
  const sb = sectionLR(poly, hi);
  if (sa === null || sb === null) return null;
  const left = Math.max(sa.x, sb.x);
  const right = Math.min(sa.y, sb.y);
  if (!(right > left)) return null;
  return { x: left, y: lo, w: right - left, h: hi - lo };
}

/** 段 [s0,s1] 内截线 x(y)=off+slope·y 的系数（凸多边形在段中点各恰一条极值边）。 */
interface PersSegLine {
  off: number;
  slope: number;
}

/** 取区间 (s0,s1) 中点处穿过它的左右截线（找不到返回 null）。 */
function segLines(poly: PersPoint[], s0: number, s1: number): PersSegLine[] | null {
  const mid = (s0 + s1) / 2;
  const sm = sectionLR(poly, mid);
  if (sm === null) return null;
  let lSlope = 0;
  let lOff = sm.x;
  let rSlope = 0;
  let rOff = sm.y;
  let leftSet = false;
  let rightSet = false;
  for (let e = 0; e < poly.length; e++) {
    const a = poly[e];
    const b = poly[(e + 1) % poly.length];
    if (b.y === a.y) continue;
    if (!((a.y <= mid && mid <= b.y) || (b.y <= mid && mid <= a.y))) continue;
    const t = (mid - a.y) / (b.y - a.y);
    const x = a.x + (b.x - a.x) * t;
    const slope = (b.x - a.x) / (b.y - a.y);
    if (!leftSet || x < lOff + lSlope * mid) {
      lSlope = slope;
      lOff = x - slope * mid;
      leftSet = true;
    }
    if (!rightSet || x > rOff + rSlope * mid) {
      rSlope = slope;
      rOff = x - slope * mid;
      rightSet = true;
    }
  }
  if (!leftSet || !rightSet) return null;
  return [{ off: lOff, slope: lSlope }, { off: rOff, slope: rSlope }];
}

/** 顶点 y 折点集合：顶点高度 ∪ 两端点，升序**精确**去重（不能有容差 —— 裁剪后的
 * 顶点可能比框边差 1e-17，带容差去重会把真正的顶点高度 0 吞掉，丢掉最优种子）。 */
function persLevels(poly: PersPoint[], yMin: number, yMax: number): number[] {
  const raw: number[] = [yMin, yMax];
  for (let i = 0; i < poly.length; i++) {
    const v = poly[i].y;
    if (v > yMin && v < yMax) raw.push(v);
  }
  raw.sort((a: number, b: number): number => a - b);
  const out: number[] = [];
  for (let i = 0; i < raw.length; i++) {
    if (out.length === 0 || out[out.length - 1] !== raw[i]) out.push(raw[i]);
  }
  return out;
}

/** 折点表 + 每段左右截线（段 i = (levels[i], levels[i+1])）。 */
interface PersSegTable {
  levels: number[];
  segL: PersSegLine[];
  segR: PersSegLine[];
}

function buildSegTable(poly: PersPoint[], levels: number[]): PersSegTable {
  const segL: PersSegLine[] = [];
  const segR: PersSegLine[] = [];
  for (let i = 0; i + 1 < levels.length; i++) {
    const ln = segLines(poly, levels[i], levels[i + 1]);
    if (ln === null) {
      segL.push({ off: 0, slope: 0 });
      segR.push({ off: 0, slope: 0 });
    } else {
      segL.push(ln[0]);
      segR.push(ln[1]);
    }
  }
  return { levels: levels, segL: segL, segR: segR };
}

/** 二次 (y−c)(αy+β)（c 低锚、自由端在上方）驻点；退化返回 NaN。 */
function optUp(alpha: number, beta: number, c: number): number {
  if (Math.abs(alpha) < PERS_EPS) return Number.NaN;
  return (alpha * c - beta) / (2 * alpha);
}

/** 二次 (c−y)(αy+β)（c 高锚、自由端在下方）驻点；退化返回 NaN。 */
function optDown(alpha: number, beta: number, c: number): number {
  if (Math.abs(alpha) < PERS_EPS) return Number.NaN;
  return (beta + alpha * c) / (2 * alpha);
}

/** 内接矩形求解的网格播种记录（仅模块内部使用）。 */
interface PersSeed {
  seedLo: number;
  seedHi: number;
  seedArea: number;
}

/**
 * 凸多边形（顶点数 ≥3）内的最大面积轴对齐内接矩形；null = 无正面积解。
 * 候选播种（折点两两）→ 交替精确上升（内层逐段解三种宽度取法的分段二次驻点 +
 * 段端点，6 轮至不动点）→ 两级收缩网格兜底。全程以 (lo,hi) 数值跟踪最优，
 * 终点用 `rectAt` 重算 ⇒ **返回矩形必落在多边形内**（成片无黑边的保证）。
 */
export function maxInscribedRectInPoly(poly: PersPoint[]): PersRect | null {
  if (poly.length < 3) return null;
  let yMin = Number.POSITIVE_INFINITY;
  let yMax = Number.NEGATIVE_INFINITY;
  for (let i = 0; i < poly.length; i++) {
    if (poly[i].y < yMin) yMin = poly[i].y;
    if (poly[i].y > yMax) yMax = poly[i].y;
  }
  if (!(yMax > yMin)) return null;
  const levels = persLevels(poly, yMin, yMax);
  const tab = buildSegTable(poly, levels);
  let bestArea = 0;
  let bestLo = 0;
  let bestHi = 0;
  const take = (a: number, b: number): void => {
    const r = rectAt(poly, a, b);
    if (r === null) return;
    const area = r.w * r.h;
    if (area > bestArea) {
      bestArea = area;
      bestLo = r.y;
      bestHi = r.y + r.h;
    }
  };
  // ① 折点两两播种。
  for (let i = 0; i < levels.length; i++) {
    for (let j = i + 1; j < levels.length; j++) {
      take(levels[i], levels[j]);
    }
  }
  if (bestArea <= 0) return null;
  // ② 交替精确上升 × 全部折点播种：每个有效种子区间各跑一条「固定一端 → 另一端
  //   内层精确最大 → 换边」的坐标上升轨迹，取全部轨迹的最优。内层（固定 hi=b、
  //   对 lo=y 最大化 (b−y)·W，W = min(r(y),r(b)) − max(l(y),l(b))）在每段上是
  //   分段二次：分界 = 段端 ∪「r(y)=r(b)」∪「l(y)=l(b)」两条截线×锚值交点，
  //   每个无分界子区间上的极值 = 对应宽度取法的二次驻点 —— 三种取法全枚举，
  //   猜错分支只会得到偏小的候选；一切候选经 `rectAt` 真实截面复核 ⇒ 恒合法。
  //   固定 lo 的对称轨迹同理。全局最大值在两个坐标方向上都必须是内层极值，
  //   因此每条轨迹的不动点都是候选；多播种保证不被单个非全局不动点困住。
  const ascend = (a: number, b: number): void => {
    let lo = a;
    let hi = b;
    let area = 0;
    {
      const r = rectAt(poly, lo, hi);
      if (r === null) return;
      area = r.w * r.h;
    }
    for (let round = 0; round < 6; round++) {
      const lo0 = lo;
      const hi0 = hi;
      // 低端（固定 hi）：lo 在 (yMin, hi) 上取内层最大。
      let nLo = lo;
      let nArea = area;
      const secB = sectionLR(poly, hi);
      if (secB !== null) {
        const lc = secB.x;
        const rc = secB.y;
        for (let i = 0; i + 1 < levels.length; i++) {
          const s0 = levels[i];
          const s1 = Math.min(levels[i + 1], hi);
          if (s1 <= s0 + 1e-15) continue;
          const ll = tab.segL[i];
          const rr = tab.segR[i];
          const cand: number[] = [s0, s1];
          if (Math.abs(rr.slope) > PERS_EPS) cand.push((rc - rr.off) / rr.slope);
          if (Math.abs(ll.slope) > PERS_EPS) cand.push((lc - ll.off) / ll.slope);
          cand.push(optDown(rr.slope - ll.slope, rr.off - ll.off, hi));
          cand.push(optDown(0 - ll.slope, rc - ll.off, hi));
          cand.push(optDown(rr.slope, rr.off - lc, hi));
          for (let k = 0; k < cand.length; k++) {
            const y = cand[k];
            if (!(y > s0 - 1e-12 && y < s1 + 1e-12)) continue;
            if (!(y < hi - 1e-15)) continue;
            const r = rectAt(poly, y, hi);
            if (r === null) continue;
            const a2 = r.w * r.h;
            if (a2 > nArea) {
              nArea = a2;
              nLo = r.y;
            }
          }
        }
      }
      lo = nLo;
      area = nArea;
      // 高端（固定 lo）：hi 在 (lo, yMax) 上取内层最大（对称式）。
      let nHi = hi;
      let nArea2 = area;
      const secA = sectionLR(poly, lo);
      if (secA !== null) {
        const lc2 = secA.x;
        const rc2 = secA.y;
        for (let i = 0; i + 1 < levels.length; i++) {
          const s0 = Math.max(levels[i], lo);
          const s1 = levels[i + 1];
          if (s1 <= s0 + 1e-15) continue;
          const ll = tab.segL[i];
          const rr = tab.segR[i];
          const cand: number[] = [s0, s1];
          if (Math.abs(rr.slope) > PERS_EPS) cand.push((rc2 - rr.off) / rr.slope);
          if (Math.abs(ll.slope) > PERS_EPS) cand.push((lc2 - ll.off) / ll.slope);
          cand.push(optUp(rr.slope - ll.slope, rr.off - ll.off, lo));
          cand.push(optUp(0 - ll.slope, rc2 - ll.off, lo));
          cand.push(optUp(rr.slope, rr.off - lc2, lo));
          for (let k = 0; k < cand.length; k++) {
            const y = cand[k];
            if (!(y > s0 - 1e-12 && y < s1 + 1e-12)) continue;
            if (!(y > lo + 1e-15)) continue;
            const r = rectAt(poly, lo, y);
            if (r === null) continue;
            const a2 = r.w * r.h;
            if (a2 > nArea2) {
              nArea2 = a2;
              nHi = r.y + r.h;
            }
          }
        }
      }
      hi = nHi;
      area = nArea2;
      if (Math.abs(lo - lo0) + Math.abs(hi - hi0) < 1e-9) break;
    }
    const fin = rectAt(poly, lo, hi);
    if (fin === null) return;
    const fa = fin.w * fin.h;
    if (fa > bestArea) {
      bestArea = fa;
      bestLo = fin.y;
      bestHi = fin.y + fin.h;
    }
  };
  for (let i = 0; i < levels.length; i++) {
    for (let j = i + 1; j < levels.length; j++) {
      ascend(levels[i], levels[j]);
    }
  }
  // ②b 网格播种：最优解可能「上下两条边同时贴右边界」（r(a)=r(b) 截线，a/b 都不在
  //    顶点折点上 —— 例：倾斜梯形的最优矩形，左下角悬空、其余三贴边）。折点两两
  //    播种 + 坐标上升会停在 r(a)=r(b) 的「平台」端点而非平台上的面积极大点，
  //    因此再用均匀网格播种，取面积最大的若干格点各跑一条上升轨迹。
  //    网格只负责**找盆地**，精度由 ② 的精确上升保证；一切候选仍经真实截面复核。
  const GRID_N = 96;
  const span = yMax - yMin;
  const seeds: PersSeed[] = [];
  for (let i = 0; i <= GRID_N; i++) {
    const ga = yMin + span * i / GRID_N;
    for (let j = i + 1; j <= GRID_N; j++) {
      const gb = yMin + span * j / GRID_N;
      const r = rectAt(poly, ga, gb);
      if (r === null) continue;
      seeds.push({ seedLo: r.y, seedHi: r.y + r.h, seedArea: r.w * r.h });
    }
  }
  seeds.sort((p: PersSeed, q: PersSeed): number => q.seedArea - p.seedArea);
  const seedCount = seeds.length < 12 ? seeds.length : 12;
  for (let k = 0; k < seedCount; k++) {
    ascend(seeds[k].seedLo, seeds[k].seedHi);
  }
  // ③ 两级收缩网格兜底（刀锋 / 退化情形）。
  for (let round = 0; round < 2; round++) {
    const a0 = bestLo;
    const b0 = bestHi;
    const step = (b0 - a0) / 2 + 1e-9;
    for (let i = -2; i <= 2; i++) {
      for (let j = -2; j <= 2; j++) {
        take(a0 + i * step, b0 + j * step);
      }
    }
  }
  if (bestArea <= 0) return null;
  return rectAt(poly, bestLo, bestHi);
}

/** 轴对齐矩形 ∩ 轴对齐矩形；空返回 null。 */
export function persIntersectRect(a: PersRect, b: PersRect): PersRect | null {
  const x0 = Math.max(a.x, b.x);
  const y0 = Math.max(a.y, b.y);
  const x1 = Math.min(a.x + a.w, b.x + b.w);
  const y1 = Math.min(a.y + a.h, b.y + b.h);
  if (!(x1 > x0 && y1 > y0)) return null;
  return { x: x0, y: y0, w: x1 - x0, h: y1 - y0 };
}

/** 四角随子矩形仿射：单位方框 → 窗口（点 (x,y) ↦ (win.x + x·win.w, win.y + y·win.h)）。 */
export function persMapQuadFromUnit(q: PersQuad, win: PersRect): PersQuad {
  return {
    tl_x: win.x + q.tl_x * win.w, tl_y: win.y + q.tl_y * win.h,
    tr_x: win.x + q.tr_x * win.w, tr_y: win.y + q.tr_y * win.h,
    br_x: win.x + q.br_x * win.w, br_y: win.y + q.br_y * win.h,
    bl_x: win.x + q.bl_x * win.w, bl_y: win.y + q.bl_y * win.h
  };
}

/** `persMapQuadFromUnit` 的逆：窗口 → 单位方框（归一化进窗口）。 */
export function persMapQuadToUnit(q: PersQuad, win: PersRect): PersQuad {
  if (!(win.w > 0) || !(win.h > 0)) return q;
  return {
    tl_x: (q.tl_x - win.x) / win.w, tl_y: (q.tl_y - win.y) / win.h,
    tr_x: (q.tr_x - win.x) / win.w, tr_y: (q.tr_y - win.y) / win.h,
    br_x: (q.br_x - win.x) / win.w, br_y: (q.br_y - win.y) / win.h,
    bl_x: (q.bl_x - win.x) / win.w, bl_y: (q.bl_y - win.y) / win.h
  };
}

/**
 * 透视四角在 `bounds`（通常 = 单位方框）∩ `area`（用户裁切源帧矩形；满幅 = 整个会话帧）
 * 内的最大内接轴对齐矩形。identity quad ⇒ 两窗求交（无黑角、不必收缩）；
 * 非法 quad ⇒ null（调用方应已 sanitize，这里只是防御）。
 */
export function maxInscribedForQuad(quad: PersQuad, bounds: PersRect,
  area: PersRect): PersRect | null {
  if (persIsIdentityQuad(quad)) return persIntersectRect(bounds, area);
  if (!persQuadValid(quad)) return null;
  let poly = persClipPolyRect(persQuadToPoly(quad), bounds);
  if (poly.length < 3) return null;
  poly = persClipPolyRect(poly, area);
  if (poly.length < 3) return null;
  return maxInscribedRectInPoly(poly);
}
