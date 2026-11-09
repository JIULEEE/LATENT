/**
 * 做什么：新手教程（TourOverlay）的**纯算术**——高亮洞的四块遮罩、气泡落点、编辑器里两处
 *         「按常量推导」的高亮矩形（底部胶囊 / 右上导出圆钮）。
 * 依赖谁：无（不 import 任何 @kit），所以可以被 `node --experimental-strip-types` 直接跑单测
 *         （engine-ohos/tests/arkts/tour.test.mjs）。
 * 被谁用：components/TourOverlay.ets、services/tour.ets。
 *
 * ★ 为什么单独一个 model 文件而不是写在组件里：气泡落点是「离屏边缘留 16vp / 上下去向」这种
 *   一眼看不出对错的算术，写成纯函数才能在 Node 里用 4 条断言钉死；写进 .ets 组件就只能上真机看。
 * ★ 为什么高亮矩形大多是「没有」：教程挂在 MainPage 的浮层上（窗口级），编辑器内部的
 *   `activeTab / materialSub / 参数区高度` 都是 S2Editor 的私有状态，跨页拿不到实测 bounds；
 *   只有底部胶囊与右上导出圆钮的位置由 S2Editor 的**常量**唯一决定（BAR_HEIGHT / BAR_BOTTOM_MARGIN /
 *   SPACE.pageH / BTN_ROUND / 顶栏 60），所以这两步用推导矩形，其余退化成「贴气泡、不高亮」。
 */

/** 一个矩形（vp，屏幕坐标，原点是窗口左上角）。 */
export class TourRect {
  x: number = 0;
  y: number = 0;
  width: number = 0;
  height: number = 0;

  constructor(x: number, y: number, width: number, height: number) {
    this.x = x;
    this.y = y;
    this.width = width;
    this.height = height;
  }
}

/** 屏幕几何（vp）。inset 由调用方从 components/GlassTopBar 的 topInset()/safeBottomInset() 读。 */
export class TourScreen {
  width: number = 360;
  height: number = 780;
  /** 顶部避让：状态栏与挖孔的较大者（vp）。 */
  topInset: number = 0;
  /** 底部避让：手势条（vp）。 */
  bottomInset: number = 0;

  constructor(width: number, height: number, topInset: number, bottomInset: number) {
    this.width = width;
    this.height = height;
    this.topInset = topInset;
    this.bottomInset = bottomInset;
  }
}

/** 气泡与屏幕左右边缘的留白（= SPACE.pageH 16）。 */
export const TOUR_EDGE_PAD = 16;
/** 高亮洞与气泡之间的间距。 */
export const TOUR_GAP = 12;
/** 气泡还没量到真实高度时的兜底（标题行 24 + 正文 2×20 + 按钮行 44 + 内边距 32 + 间距 20）。 */
export const TOUR_BUBBLE_FALLBACK_H = 190;

// ---- S2Editor 的常量（只读镜像，不 import 页面，避免循环依赖） ----
/** S2Editor.ets: `const BAR_HEIGHT = 50`。 */
export const EDITOR_CAPSULE_H = 50;
/** S2Editor.ets: `const BAR_BOTTOM_MARGIN = 16`。 */
export const EDITOR_CAPSULE_BOTTOM = 16;
/** S2Editor.ets: `const BTN_ROUND = 38`（顶栏圆钮直径）。 */
export const EDITOR_TOP_BTN = 38;
/** S2Editor.ets: 顶栏行高 60（不含状态栏，见 `topBar()` 的 `.height(60 + this.statusBar)`）。 */
export const EDITOR_TOP_BAR_H = 60;

/** 数值夹取（ArkTS 没有 Math.clamp）。lo > hi 时返回 lo。 */
export function clampNum(value: number, lo: number, hi: number): number {
  if (value < lo) return lo;
  if (value > hi) return hi;
  return value;
}

/**
 * 底部胶囊（材料 / 印相 / 前期 / 调色）的矩形。
 * `capsuleBar()`：外层 `.padding({left/right: SPACE.pageH})`、内层 `.height(BAR_HEIGHT)`、
 * 外层 `.margin({bottom: capsuleBottom()})`，capsuleBottom = BAR_BOTTOM_MARGIN + safeBottomInset()。
 */
export function capsuleRect(screen: TourScreen): TourRect {
  const width = screen.width - TOUR_EDGE_PAD * 2;
  const bottom = editorCapsuleBottom(screen.bottomInset);
  const y = screen.height - bottom - EDITOR_CAPSULE_H;
  return new TourRect(TOUR_EDGE_PAD, y, width, EDITOR_CAPSULE_H);
}

/**
 * 胶囊下沿离屏底的距离：S2Editor.capsuleBottom() 的镜像 ——
 * `max(round((BAR_BOTTOM_MARGIN + safeBottomInset) / 2), round(safeBottomInset))`。
 * 这两个数必须同步改：改一处不改另一处，教程的高亮框就会比胶囊低/高一截。
 */
export function editorCapsuleBottom(safeBottom: number): number {
  const halved = Math.round((EDITOR_CAPSULE_BOTTOM + safeBottom) / 2);
  const raw = Math.round(safeBottom);
  return halved > raw ? halved : raw;
}

/**
 * 右上「导出」圆钮的矩形：`topBar()` 是 Row，右端 `padding.right = SPACE.pageH`，
 * 右排最后一个就是导出（preset / reset / undo / redo / export），竖直方向在 60vp 行里居中。
 */
export function exportRect(screen: TourScreen): TourRect {
  // m16：高亮框按**热区** 44 画（视觉仍是 38 圆钮），居中扩出去，避免审核说框比可点区小。
  const visual = EDITOR_TOP_BTN;
  const hit = Math.max(visual, 44);
  const pad = (hit - visual) / 2;
  const x = screen.width - TOUR_EDGE_PAD - visual - pad;
  const y = screen.topInset + (EDITOR_TOP_BAR_H - visual) / 2 - pad;
  return new TourRect(x, y, hit, hit);
}

/**
 * 四块遮罩拼出「挖孔」效果（不用 clipPath / blendMode，钉死兼容性）：
 * 上整条 / 下整条 / 左中 / 右中。hole 为空时返回一块整屏遮罩。
 * 每块都夹到非负尺寸——矩形越界时不会出现反向负宽高的节点。
 */
export function maskRects(screen: TourScreen, hole: TourRect | null): TourRect[] {
  const list: TourRect[] = [];
  if (hole === null) {
    list.push(new TourRect(0, 0, screen.width, screen.height));
    return list;
  }
  const hx = clampNum(hole.x, 0, screen.width);
  const hy = clampNum(hole.y, 0, screen.height);
  const hw = clampNum(hole.width, 0, screen.width - hx);
  const hh = clampNum(hole.height, 0, screen.height - hy);

  // 上
  list.push(new TourRect(0, 0, screen.width, hy));
  // 下
  list.push(new TourRect(0, hy + hh, screen.width, Math.max(0, screen.height - (hy + hh))));
  // 左（只覆盖洞的高）
  list.push(new TourRect(0, hy, hx, hh));
  // 右
  list.push(new TourRect(hx + hw, hy, Math.max(0, screen.width - (hx + hw)), hh));
  return list;
}

/**
 * 气泡落点：x / 宽恒定（左右各 16），y 按高亮洞在屏幕哪一半自动选上 / 下。
 * - 洞在下半屏 → 气泡放洞上方；
 * - 洞在上半屏 → 气泡放下方；
 * - 都不够 → 夹到离屏边缘 16vp 以内（宁可盖住洞，也不让气泡出屏）。
 * hole 为空 → 贴底（`height - bubbleH - 32`）。
 */
export function bubbleRect(screen: TourScreen, hole: TourRect | null, bubbleH: number): TourRect {
  const width = screen.width - TOUR_EDGE_PAD * 2;
  const h = bubbleH > 0 ? bubbleH : TOUR_BUBBLE_FALLBACK_H;
  const minY = screen.topInset + TOUR_EDGE_PAD;
  const maxY = screen.height - screen.bottomInset - TOUR_EDGE_PAD - h;
  if (hole === null) {
    return new TourRect(TOUR_EDGE_PAD, clampNum(screen.height - h - 32, minY, maxY), width, h);
  }
  const belowY = hole.y + hole.height + TOUR_GAP;
  const aboveY = hole.y - TOUR_GAP - h;
  const holeCenter = hole.y + hole.height / 2;
  const preferBelow = holeCenter <= screen.height / 2;
  let y = preferBelow ? belowY : aboveY;
  if (preferBelow && belowY + h > screen.height - screen.bottomInset - TOUR_EDGE_PAD) {
    y = aboveY;
  } else if (!preferBelow && aboveY < screen.topInset + TOUR_EDGE_PAD) {
    y = belowY;
  }
  return new TourRect(TOUR_EDGE_PAD, clampNum(y, minY, maxY), width, h);
}
