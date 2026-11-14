/**
 * 做什么：新手教程（TourOverlay）的**纯算术**——高亮洞的四块遮罩、气泡落点、
 *         首页右上「＋」的推导矩形。
 * 依赖谁：无（不 import 任何 @kit），所以可以被 `node --experimental-strip-types` 直接跑单测
 *         （engine-ohos/tests/arkts/tour.test.mjs）。
 * 被谁用：components/TourOverlay.ets、services/tour.ets、pages/S1Home.ets。
 *
 * ★ 为什么单独一个 model 文件而不是写在组件里：气泡落点是「离屏边缘留 16vp / 上下去向」这种
 *   一眼看不出对错的算术，写成纯函数才能在 Node 里用断言钉死；写进 .ets 组件就只能上真机看。
 * ★ 2026-11 教程只跑首页：编辑器里的胶囊 / 导出锚点不再使用，教程步骤统一用首页锚点；
 *   底部安全线固定为「屏高 − 96vp」，任何气泡都不得压到底栏。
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
/** 高亮洞与气泡之间的间距：锚点上方 8vp / 下方 8vp。 */
export const TOUR_GAP = 8;
/** 气泡还没量到真实高度时的兜底（标题行 24 + 正文 2×20 + 按钮行 44 + 内边距 32 + 间距 20）。 */
export const TOUR_BUBBLE_FALLBACK_H = 190;
/** 底部安全线：气泡下沿不得越过「屏高 − 96vp」（底栏 / 胶囊区高度）。 */
export const TOUR_BOTTOM_SAFE = 96;
/** 无锚点时气泡中心落在屏高的这个比例（垂直居中偏上）。 */
export const TOUR_CENTER_RATIO = 0.42;

// ---- 首页标题栏的常量（只读镜像，见 components/GlassTopBar.ets） ----
/** 首页标题栏行高（不含状态栏 / 挖孔）。 */
export const HOME_TITLE_BAR_H = 56;
/** 首页右上菜单圆钮的视觉直径（HdsNavigationMenuItemOptions 的 40vp 按钮）。 */
export const HOME_MENU_BTN = 40;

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

/** 高亮洞相对真实锚点四边各留的内边距（vp）。 */
export const TOUR_ANCHOR_PAD = 4;

/** 四边各外扩 pad，用于把实测锚点包成高亮洞。 */
export function padRect(rect: TourRect, pad: number): TourRect {
  return new TourRect(rect.x - pad, rect.y - pad, rect.width + pad * 2, rect.height + pad * 2);
}

/** 把矩形居中放大到至少 minSize×minSize（用于把 38vp 视觉按钮包到 44vp 热区）。 */
export function minSizeRect(rect: TourRect, minSize: number): TourRect {
  const w = Math.max(rect.width, minSize);
  const h = Math.max(rect.height, minSize);
  return new TourRect(rect.x - (w - rect.width) / 2, rect.y - (h - rect.height) / 2, w, h);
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
 * 首页右上「＋」的矩形（教程第 1 步的锚点）。
 * HdsNavigation 标题栏高 56、右侧 padding 16，菜单按钮视觉 40×40 在行内垂直居中；
 * 教程洞按 44 热区画（可点区不比视觉小），所以四周各外扩 2vp。
 * 真机 1260×2844 / 3.375：实测视觉 [1071,155][1206,290] → 317.3..357.3vp，本函数给 315.3..359.3vp，
 * 覆盖实测按钮且不超过右边缘 16vp 留白。
 */
export function homeImportRect(screen: TourScreen): TourRect {
  const hit = Math.max(HOME_MENU_BTN, 44);
  const pad = (hit - HOME_MENU_BTN) / 2;
  const x = screen.width - TOUR_EDGE_PAD - HOME_MENU_BTN - pad;
  const y = screen.topInset + (HOME_TITLE_BAR_H - HOME_MENU_BTN) / 2 - pad;
  return new TourRect(x, y, hit, hit);
}

/**
 * 编辑器照片区中心的高亮框（「长按照片看原图」那一步）。
 * 照片可能比屏幕窄，取照片区 60% 宽 × 50% 高、居中，且不小于 120vp；
 * 上下左右都夹在照片区内，避免挖孔跑到参数区或顶栏上。
 */
export function photoAnchorRect(photo: TourRect): TourRect {
  const w = clampNum(photo.width * 0.6, 120, photo.width);
  const h = clampNum(photo.height * 0.5, 120, photo.height);
  return new TourRect(photo.x + (photo.width - w) / 2, photo.y + (photo.height - h) / 2, w, h);
}

/**
 * 市场右上「配置」按钮的矩形（教程最后一步的锚点）。
 * 与首页「＋」同一套标题栏几何：HdsNavigation 标题栏 56 高、右侧 padding 16、菜单按钮 40×40。
 * 配置按钮在「选择」右侧，仍是菜单组最右一个；按 44 热区画。
 */
export function marketConfigRect(screen: TourScreen): TourRect {
  const hit = Math.max(HOME_MENU_BTN, 44);
  const pad = (hit - HOME_MENU_BTN) / 2;
  const x = screen.width - TOUR_EDGE_PAD - HOME_MENU_BTN - pad;
  const y = screen.topInset + (HOME_TITLE_BAR_H - HOME_MENU_BTN) / 2 - pad;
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
 * 气泡落点：x / 宽恒定（左右各 16），y 优先贴锚点：
 * - 锚点上方放得下 → 上方 8vp；
 * - 上方放不下 → 下方 8vp；
 * - 都不够 → 夹到 [topInset+16, 屏高−96−气泡高]（宁可盖住洞，也不出屏 / 不压底栏）。
 * hole 为空（深链失败 / 跨页 / 暂无锚点）→ 垂直居中偏上（centerY = 屏高 × 0.42），绝不贴底。
 * 底部安全线固定「屏高 − 96vp」：首页 tab bar 顶大约在 屏高−92vp，气泡留 4vp 余量。
 */
export function bubbleRect(screen: TourScreen, hole: TourRect | null, bubbleH: number): TourRect {
  const width = screen.width - TOUR_EDGE_PAD * 2;
  const h = bubbleH > 0 ? bubbleH : TOUR_BUBBLE_FALLBACK_H;
  const minY = screen.topInset + TOUR_EDGE_PAD;
  const maxY = Math.max(minY, screen.height - TOUR_BOTTOM_SAFE - h);
  if (hole === null) {
    const centerY = screen.height * TOUR_CENTER_RATIO;
    return new TourRect(TOUR_EDGE_PAD, clampNum(centerY - h / 2, minY, maxY), width, h);
  }
  const aboveY = hole.y - TOUR_GAP - h;
  const belowY = hole.y + hole.height + TOUR_GAP;
  const y = aboveY >= minY ? aboveY : belowY;
  return new TourRect(TOUR_EDGE_PAD, clampNum(y, minY, maxY), width, h);
}
