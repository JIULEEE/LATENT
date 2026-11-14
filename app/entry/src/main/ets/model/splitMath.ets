/**
 * 分屏对比的纯算术（可离线测试）。
 *
 * 为什么要单独抽出来：分割线比例在两处被改（画布中线拖动、缩略图带拖动），
 * 夹值规则一旦写两遍就会漂——比如一处允许 0.02、另一处 0.05，拖到边缘时两侧标签会互相压住。
 */

/**
 * 分割线允许的范围：0 = 整幅成品，1 = 整幅原图。
 * 早期留了 5% 边距，真机反馈"拖不到最左/最右，总剩一点"，所以放开到两端；
 * 标签压在画布角上、不随分割线走，所以贴边也不会互相压字。
 */
export const SPLIT_MIN = 0;
export const SPLIT_MAX = 1;

/** 缩略图带上单侧的最小权重（避免一侧被压成 0 宽、看起来像坏了）。 */
const THUMB_MIN_WEIGHT = 6;

/** 把任意比例夹进 [SPLIT_MIN, SPLIT_MAX]；非有限数退回 0.5（中线）。 */
export function clampSplit(ratio: number): number {
  if (!Number.isFinite(ratio)) return 0.5;
  if (ratio < SPLIT_MIN) return SPLIT_MIN;
  if (ratio > SPLIT_MAX) return SPLIT_MAX;
  return ratio;
}

/**
 * 一次拖动后的新比例。
 * @param base 手势开始时的比例
 * @param dx 相对手势起点的累计位移（vp）
 * @param width 轨道宽度（vp）；<=0 时返回夹过的 base
 */
export function splitFromDrag(base: number, dx: number, width: number): number {
  const start = clampSplit(base);
  if (!Number.isFinite(width) || width <= 0 || !Number.isFinite(dx)) return start;
  return clampSplit(start + dx / width);
}

/** 缩略图带两侧的布局权重：[左(原图), 右(成品)]，各自不小于 THUMB_MIN_WEIGHT。 */
export function thumbWeights(ratio: number): number[] {
  const r = clampSplit(ratio);
  return [Math.max(THUMB_MIN_WEIGHT, r * 100), Math.max(THUMB_MIN_WEIGHT, (1 - r) * 100)];
}

/**
 * 缩略图带左半（原图）的宽度。
 *
 * 用 `round(width * ratio) - 1` 而不是 `width * ratio`：
 * 中间的琥珀分隔线宽 2vp，画布上的竖线也宽 2vp 且画在 `splitX - 1`；
 * 左半宽度减 1 之后，琥珀线正好覆盖 `[splitX-1, splitX+1]`，与画布竖线逐像素重合。
 * 这条算式以前直接写在页面里各自算（裁剪一次、竖线一次、带子一次），
 * 三处取整不同就会在照片上显出两条线（2026-11-04 用户反馈）。
 */
export function barLeftWidth(width: number, ratio: number): number {
  if (!Number.isFinite(width) || width <= 0) return 0;
  return Math.max(0, Math.round(clampSplit(ratio) * width) - 1);
}

/**
 * 从"手指在容器里的局部坐标"直接算比例（绝对映射，不依赖拖动增量）。
 *
 * 为什么不用 `event.offsetX`：它在不同 API 版本/组件上时而按 px、时而按 vp 给，
 * 差一个屏幕密度就会表现成"拖一半只走一半"或者"一拖冲到底"。
 * `fingerList[0].localX` 是相对本组件的局部坐标（vp），直接除以宽度就是比例，
 * 手指到哪线到哪，永远跟手。
 *
 * @param localX 手指相对容器的局部 x（vp）
 * @param originX 容器在轨道坐标系里的左边界（vp）——分割线命中区自己有个偏移
 * @param width 轨道宽度（vp）
 */
export function ratioFromLocal(localX: number, originX: number, width: number): number {
  if (!Number.isFinite(localX) || !Number.isFinite(width) || width <= 0) return NaN;
  return clampSplit((localX + (Number.isFinite(originX) ? originX : 0)) / width);
}

/**
 * 把手势的横向位移换算成 vp。
 *
 * `GestureEvent.offsetX` 在不同 API/组件上可能是 vp 也可能是 px：
 * 直接除密度会让"拖一半只走一半"，直接当 vp 用又会"一拖冲到底"；
 * 这里不猜，用位移与轨道宽度的量级判断——真实拖动不会一次超过轨道宽度的 1.2 倍，
 * 超过就说明给的是 px，按密度换算。
 */
export function dragVp(dx: number, width: number, pxToVp: number): number {
  if (!Number.isFinite(dx)) return 0;
  if (!Number.isFinite(pxToVp) || pxToVp <= 0) pxToVp = 1;
  // 2026-11-04 模拟器实测：拖动 200px，分割线走了 394px（约 2 倍）
  // → `GestureEvent.offsetX` 给的是**物理像素**，不是 vp。
  // 第三个参数是**换算系数**（页面传 `px2vp(1)`，2 倍屏上是 0.5），不是密度本身——
  // 早期写成 `dx / density` 会把"除以 0.5"变成"乘 2"，实测线走了 578px 才发现。
  const vp = dx * pxToVp;
  if (!Number.isFinite(width) || width <= 0) return vp;
  // 防御：单次位移不可能超过轨道宽度的 1.5 倍；超过说明密度判断又错了，按不换算兜底。
  return Math.abs(vp) > width * 1.5 ? dx : vp;
}

/**
 * 成片画布上的「画面区」（v0.55.0 / N1）：开边框时成片 = 画面 + 一圈片基，原图只对应画面那一块。
 * `cx/cy` 是画面中心、`w/h` 是画面宽高，都按画布宽 / 高归一化（0–1）；
 * `angle` 是扫描套准的微小倾斜（度，顺时针为正，引擎上限 0.35°）。
 */
export interface PictureRect {
  cx: number;
  cy: number;
  w: number;
  h: number;
  angle: number;
}

/** 原图在舞台上的摆放（vp）：左上角 + 宽高 + 绕自身中心的旋转角（度）。 */
export interface PlacedRect {
  x: number;
  y: number;
  w: number;
  h: number;
  angle: number;
}

/** 倾斜超过这个角度就不信（引擎的套准倾斜上限是 0.35°）。 */
const PICTURE_MAX_TILT_DEG = 1;

function finite8(q: number[] | undefined): boolean {
  if (q === undefined || q === null || q.length < 8) return false;
  for (let i = 0; i < 8; i++) {
    if (!Number.isFinite(q[i])) return false;
  }
  return true;
}

/**
 * 引擎的片门四角 → 画面区。
 *
 * 引擎怎么把画面贴进片门（`spk_overscan_canvas.comp`）：
 *   横走片：画面像素 fx 沿 s、fy 沿 t ⇒ 画面左上 = (s0,t0)、右上 = (s1,t0)、左下 = (s0,t1)；
 *   竖走片：fx 沿 −t、fy 沿 s        ⇒ 画面左上 = (s0,t1)、右上 = (s0,t0)、左下 = (s1,t1)。
 * 半格双帧：两个片门曝的是**同一张**拼版图的前后两段（fx 不减片距），所以画面区 = 第一个片门的
 * 起点到第二个片门的终点，中间的片间距也算在画面里——与 `prepared` 的 37:24 拼版一一对应。
 *
 * 不是猜比例：四个角直接来自引擎当帧的布局（含相机偏心、走片晃动、扫描套准的平移和倾斜）。
 * 任何一项不对（缺字段、非有限数、倾斜离谱、画面跑出画布）都返回 null ⇒ 调用方退回整幅对齐。
 *
 * @param canvasW / canvasH 成片画布像素（角度要在像素空间里算，归一化坐标不等比）
 * @param vertical 胶片是否沿画面 y 轴走
 * @param gates 1 个或 2 个片门，每个 8 个归一化数
 */
export function pictureRectFromGates(
  canvasW: number,
  canvasH: number,
  vertical: boolean,
  gates: number[][] | undefined
): PictureRect | null {
  if (!(canvasW > 0) || !(canvasH > 0)) return null;
  if (gates === undefined || gates === null) return null;
  if (gates.length !== 1 && gates.length !== 2) return null;
  const first = gates[0];
  const last = gates[gates.length - 1];
  if (!finite8(first) || !finite8(last)) return null;
  // 四角下标：0 = (s0,t0)，1 = (s1,t0)，2 = (s1,t1)，3 = (s0,t1)。
  let tlx = 0;
  let tly = 0;
  let trx = 0;
  let try_ = 0;
  let blx = 0;
  let bly = 0;
  if (!vertical) {
    tlx = first[0];
    tly = first[1];
    trx = last[2];
    try_ = last[3];
    blx = first[6];
    bly = first[7];
  } else {
    tlx = first[6];
    tly = first[7];
    trx = first[0];
    try_ = first[1];
    blx = last[4];
    bly = last[5];
  }
  const ax = (trx - tlx) * canvasW;
  const ay = (try_ - tly) * canvasH;
  const bx = (blx - tlx) * canvasW;
  const by = (bly - tly) * canvasH;
  const wPx = Math.sqrt(ax * ax + ay * ay);
  const hPx = Math.sqrt(bx * bx + by * by);
  if (!(wPx > 1) || !(hPx > 1)) return null;
  const angle = Math.atan2(ay, ax) * 180 / Math.PI;
  if (!Number.isFinite(angle) || Math.abs(angle) > PICTURE_MAX_TILT_DEG) return null;
  // 两条边必须垂直且左下在左上的「下方」（否则是镜像 / 角序不对，不能拿来摆图）。
  const cross = ax * by - ay * bx;
  const dot = ax * bx + ay * by;
  if (!(cross > 0) || Math.abs(dot) > 1e-3 * wPx * hPx) return null;
  const cx = (trx + blx) / 2;
  const cy = (try_ + bly) / 2;
  const w = wPx / canvasW;
  const h = hPx / canvasH;
  // 画面必须落在画布里（留 2% 给倾斜和取整）。
  if (cx - w / 2 < -0.02 || cx + w / 2 > 1.02 || cy - h / 2 < -0.02 || cy + h / 2 > 1.02) return null;
  return { cx: cx, cy: cy, w: w, h: h, angle: angle };
}

/**
 * 画面区 → 原图在舞台上的摆放。`al` 是成片的显示矩形（`alignRect()` 的结果）。
 * 画面区为 null（边框关 / 引擎没给）时返回 `al` 本身、角度 0——与没有这个函数时完全一样。
 */
export function placePicture(al: AlignRect, pr: PictureRect | null): PlacedRect {
  if (pr === null) return { x: al.x, y: al.y, w: al.w, h: al.h, angle: 0 };
  const w = pr.w * al.w;
  const h = pr.h * al.h;
  return {
    x: al.x + pr.cx * al.w - w / 2,
    y: al.y + pr.cy * al.h - h / 2,
    w: w,
    h: h,
    angle: pr.angle
  };
}

/** 画面矩形（vp），相对画布左上角。 */
export interface AlignRect {
  x: number;
  y: number;
  w: number;
  h: number;
}

/**
 * 把一张 `imgW × imgH` 的图按 Contain 放进 `stageW × stageH` 后的矩形。
 *
 * 分屏时原图与成片必须用**同一个矩形**：各自 Contain 一次，两张图的取景框会不同，
 * 拖动分割线看起来就是"图在滑"（用户 2026-11-04 反馈）。
 */
export function alignRect(stageW: number, stageH: number, imgW: number, imgH: number): AlignRect {
  if (!(stageW > 0) || !(stageH > 0)) return { x: 0, y: 0, w: 0, h: 0 };
  if (!(imgW > 0) || !(imgH > 0)) return { x: 0, y: 0, w: stageW, h: stageH };
  const k = Math.min(stageW / imgW, stageH / imgH);
  const w = imgW * k;
  const h = imgH * k;
  return { x: (stageW - w) / 2, y: (stageH - h) / 2, w, h };
}

/**
 * v0.55.0 borderfix / 项 6：裁切层该落在照片框里的哪一块（vp，相对照片框左上角）。
 *
 * 开边框时照片框里显示的是「片基 + 画面」的整张成片，但裁切裁的只是画面；裁切层盖整张成片的话，
 * 框和实际被裁的内容对不上（框拉到片基上，裁出来却是画面里的另一块）。所以裁切层只铺在画面区上，
 * 归一化的 crop 坐标仍然是「相对画面」——与 `EditorVM.appliedCrop()` / `composeCrop()` 同一套语义。
 *
 * 画面区为 null（边框关 / 引擎没给几何）时原样返回整框 `(0,0,boxW,boxH)`：边框关着的行为不变。
 * 倾斜（≤ `PICTURE_MAX_TILT_DEG`）不跟：取同中心的正放矩形，1° 在 300vp 宽的画面上角点偏差 < 3vp，
 * 远小于手柄 30vp 的命中半径。画面区离谱（出框后不足 `CROP_LAYER_MIN_VP`）时也退回整框。
 */
export const CROP_LAYER_MIN_VP = 40;

export function cropLayerBox(boxW: number, boxH: number, pr: PictureRect | null): AlignRect {
  const full: AlignRect = { x: 0, y: 0, w: boxW, h: boxH };
  if (pr === null) return full;
  if (!(boxW > 0) || !(boxH > 0)) return full;
  const p = placePicture(full, pr);
  const l = Math.max(0, p.x);
  const t = Math.max(0, p.y);
  const r = Math.min(boxW, p.x + p.w);
  const b = Math.min(boxH, p.y + p.h);
  if (!Number.isFinite(l + t + r + b)) return full;
  if (r - l < CROP_LAYER_MIN_VP || b - t < CROP_LAYER_MIN_VP) return full;
  return { x: l, y: t, w: r - l, h: b - t };
}

/**
 * 把 `imgW × imgH` 的图按 Cover 铺满 `boxW × boxH`（vp，相对框左上角，可能为负 / 超框）。
 * 与 `ImageFit.Cover` 同式：等比放大到两边都不小于框，居中。
 */
export function coverRect(boxW: number, boxH: number, imgW: number, imgH: number): AlignRect {
  if (!(boxW > 0) || !(boxH > 0)) return { x: 0, y: 0, w: 0, h: 0 };
  if (!(imgW > 0) || !(imgH > 0)) return { x: 0, y: 0, w: boxW, h: boxH };
  const k = Math.max(boxW / imgW, boxH / imgH);
  const w = imgW * k;
  const h = imgH * k;
  return { x: (boxW - w) / 2, y: (boxH - h) / 2, w, h };
}

/** 分屏缩略图带开边框时的两层摆放：成片整条 Cover 一次，原图只铺在成片的画面区上。 */
export interface SplitBarLayout {
  finished: AlignRect;
  original: PlacedRect;
}

/**
 * v0.55.0 leftover / 项 2：开边框时分屏缩略图带与主画布对比视图用同一套画面区。
 *
 * 带子当成一个小舞台：成片（`imgW × imgH`，含片基）按 Cover 铺满整条带一次，原图经
 * `placePicture(该矩形, pr)` 摆到画面区上——与画布上 `pic()` 同式，只是外框从 Contain 换成 Cover。
 * 页面把成片铺满整条、原图层按 `barLeftWidth` 裁左半，所以分割线两侧的片基都是成片自己的，
 * 画面区左右对齐。
 *
 * 画面区为 null（边框关 / 引擎没给几何）时返回 null：调用方走原来「左右两半各自 Cover」的旧分支，
 * 一个字都不变。
 */
export function splitBarLayout(barW: number, barH: number, imgW: number, imgH: number,
  pr: PictureRect | null): SplitBarLayout | null {
  if (pr === null) return null;
  if (!(barW > 0) || !(barH > 0) || !(imgW > 0) || !(imgH > 0)) return null;
  const finished = coverRect(barW, barH, imgW, imgH);
  return { finished: finished, original: placePicture(finished, pr) };
}
