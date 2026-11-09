/**
 * 做什么：解码侧「尺寸算术」的纯函数集合——取偶、按长边缩、按面积预算缩、按片门比例居中裁。
 * 依赖谁：无（刻意不 import 任何 @kit，这样 Node 能直接跑 `engine-ohos/tests/arkts/run.sh`）。
 * 被谁用：`services/imageService.ets`（真正做 scale/crop）；`viewmodels/EditorVM.ets` 间接。
 *
 * 为什么单独拆出来：这几条算式错了不会崩，只会**静默错位**——
 * 上边缘少裁 1px（引擎报 `not the gate's shape`）、奇数边（引擎走慢路径）、
 * 把 1318 宽的图"缩"成 1600（导出永远大不了）。抽成纯函数才能在 CI 里钉住。
 */

export interface Size {
  width: number;
  height: number;
}

export interface Rect {
  x: number;
  y: number;
  size: Size;
}

/** 向上取偶：奇数边会让引擎的分块/对齐走慢路径。 */
export function evenUp(value: number): number {
  const rounded = Math.max(2, Math.round(value));
  return rounded % 2 === 0 ? rounded : rounded + 1;
}

/**
 * 向下取偶的**偏移量**：允许 0（裁切原点就是 0），且夹在非负。
 * 不能复用 `evenDown`——它的下限是 2，会把"不需要横向裁"的 x 变成 2，
 * 结果裁切区域整体右下移 2px 并越界（真机上表现为画面被挪了一点 + 引擎仍说比例不对）。
 */
export function evenOffset(value: number): number {
  const rounded = Math.max(0, Math.floor(value));
  return rounded % 2 === 0 ? rounded : rounded - 1;
}

/** 向下取偶：裁切尺寸宁小勿大，超出去引擎会拒（`overscan: ... is not the gate's shape`）。 */
export function evenDown(value: number): number {
  const rounded = Math.max(2, Math.floor(value));
  return rounded % 2 === 0 ? rounded : rounded - 1;
}

/**
 * 按长边上限缩放的目标尺寸。`maxLongEdge <= 0` 表示不限；**只缩不放**。
 * 返回 `null` = 不需要动。
 */
export function fitLongEdgeSize(w: number, h: number, maxLongEdge: number): Size | null {
  if (w <= 0 || h <= 0) return null;
  if (maxLongEdge <= 0 || Math.max(w, h) <= maxLongEdge) return null;
  const landscape = w >= h;
  const targetW = landscape ? evenUp(maxLongEdge) : evenUp((maxLongEdge * w) / h);
  const targetH = landscape ? evenUp((maxLongEdge * h) / w) : evenUp(maxLongEdge);
  if (targetW === w && targetH === h) return null;
  return { width: targetW, height: targetH };
}

/**
 * 按像素预算（面积）缩放的目标尺寸：`w*h > maxPixels` 时按面积比等比缩，两边取偶，只缩不放。
 * 返回 `null` = 不需要动。
 *
 * 注意：取偶会让结果比预算**略大**（最多一个像素行/列），这是有意的——宁可多几个像素，
 * 也不要出现奇数边。（实测 24 MP 预算下 4000×3000 不动；33 MP 源缩到 5656×4244 = 24.0 MP。）
 */
export function fitPixelBudgetSize(w: number, h: number, maxPixels: number): Size | null {
  if (w <= 0 || h <= 0 || maxPixels <= 0) return null;
  if (w * h <= maxPixels) return null;
  const factor = Math.sqrt(maxPixels / (w * h));
  const targetW = evenUp(w * factor);
  const targetH = evenUp(h * factor);
  if (targetW === w && targetH === h) return null;
  return { width: targetW, height: targetH };
}

/**
 * 按 `ratio = 宽/高` 居中裁切的目标矩形。ratio 非法或已经匹配时返回 `null`（不做无意义裁切）。
 *
 * 取偶规则是「向下」：裁多了引擎会说画面不是片门形状。
 */
export function cropRectFor(w: number, h: number, ratio: number): Rect | null {
  if (w <= 0 || h <= 0) return null;
  if (!(ratio > 0) || !Number.isFinite(ratio)) return null;
  // 已经在容差内就别再动：取偶会让裁完的比例偏离片门一点点（1318×882 = 1.4943 vs 1.492），
  // 不留容差的话第二次调用还会再裁掉 2px，撤销/重放几次画面就一点点缩小。
  // 引擎自己的判据是 5%，这里取 0.5% 足够宽松、又不会把"真的不匹配"放过去。
  if (Math.abs(w / h - ratio) / ratio <= 0.005) return null;
  let newW = w;
  let newH = h;
  if (w / h > ratio) {
    newW = evenDown(Math.round(h * ratio));
  } else {
    newH = evenDown(Math.round(w / ratio));
  }
  if (newW >= w && newH >= h) return null;
  const x = evenOffset((w - newW) / 2);
  const y = evenOffset((h - newH) / 2);
  return { x, y, size: { width: newW, height: newH } };
}
