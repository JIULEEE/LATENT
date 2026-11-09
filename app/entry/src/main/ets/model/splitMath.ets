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
