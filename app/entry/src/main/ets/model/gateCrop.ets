/**
 * 做什么：单窗片门裁切的**判定**（谁来裁、裁成什么）——纯函数，不碰像素、不碰引擎。
 * 依赖谁：model/geometryParams（displayDims / gateAspect / isNeutralGeometry / 裁切框算术）、
 *         model/frameParams（片门比例）。
 * 被谁用：services/batchExport（批量导出）。
 *
 * 为什么抽出来：`EditorVM.prepareBorderFrame()` 与批量各写了一份判定，两边漂移过三次——
 *   1) 批量不看几何是否中性，8bit 先在 ArkTS 裁成片门、再把用户裁切发给引擎 = 同一块画面裁两次；
 *   2) 批量只看源图比例，16bit 一律换成居中片门裁切，用户拉好的构图被顶掉；
 *   3) 批量把「长边/短边」比例直接当 宽/高 传给裁切，竖幅照片被裁成横幅片门。
 * 这里的规则逐条照抄编辑器（`EditorVM.ets` prepareBorderFrame 的单窗分支，设计文档 §5.3）。
 * ★ EditorVM 后续应改为调用 `planGateCrop()`，届时两边才是真正的同一份实现
 *   （本轮 EditorVM 由别的代理持有，没有改）。
 *
 * 双帧拼版（135_half pair）不归这里管：拼版在 `services/pairCompose`，拼完不再做片门裁切。
 */
import type { CropRect, GeometryParams } from './geometryParams';
import {
  centeredCrop,
  centeredRatioCrop,
  CROP_RATIO_CARDS,
  displayDims,
  fitCropToAspect,
  gateAspect,
  isNeutralGeometry,
  rebaseKeystone,
  sourceCropFor
} from './geometryParams';
import { FRAME_FORMATS, frameRatioFor } from './frameParams';

/**
 * 引擎形状闸的容差（`overscan.cpp`：`|ratio - 1| > 0.05` 就拒渲染）。
 * 编辑器「本来就合片门」的判据也是这个数，不能各写各的。
 */
export const GATE_SHAPE_TOLERANCE = 0.05;

/**
 * - `none`：不用裁（没开边框，或源图本来就是片门形状）；
 * - `engine`：用户动过几何，裁切全交给引擎的 node_geometry，这里**放手**；
 * - `prepared`：8bit 源在 ArkTS 侧居中裁成片门（`aspect` = 宽/高，已按源图朝向取好）；
 * - `geometry`：用引擎原生几何裁切（`geometry` 是**仅本次渲染**用的几何，不得写回项目）。
 */
export type GateCropKind = 'none' | 'engine' | 'prepared' | 'geometry';

export interface GateCropPlan {
  kind: GateCropKind;
  /** 片门比例（宽/高），已落到这张图的朝向上；`none` 且没开边框时为 0。 */
  aspect: number;
  /** 渲染时下发的几何。除 `geometry` 档外就是传进来的那份。 */
  geometry: GeometryParams;
  /**
   * 用户的裁切不是片门形状（换了画幅但裁切没跟着变），已按原框中心收成片门。
   * 编辑器在这种状态下会被引擎以「not the gate's shape」拒渲染；批量不让整项失败，
   * 但必须在结果清单里说明。
   */
  refit: boolean;
}

function near(value: number, target: number): boolean {
  return target > 0 && Math.abs(value / target - 1) <= GATE_SHAPE_TOLERANCE;
}

/**
 * @param active   `frame.overscan_active`（配方里的原值，与编辑器同口径）
 * @param format   `frame.overscan_format`
 * @param width    送进引擎的那张图的像素宽（未旋转的源帧）
 * @param height   同上，高
 * @param geometry 当前几何（配方里的那份）
 * @param native   16bit / RAW 线性源（有 nativeToken）：不能在 ArkTS 裁，否则悄悄降成 8bit
 */
export function planGateCrop(active: boolean, format: string, width: number, height: number,
  geometry: GeometryParams, native: boolean): GateCropPlan {
  if (!active || width <= 0 || height <= 0) {
    return { kind: 'none', aspect: 0, geometry: geometry, refit: false };
  }
  const ratio = frameRatioFor(format);
  if (!isNeutralGeometry(geometry)) {
    // 设计文档 §5.3：几何非恒等时裁切由引擎做，ArkTS 再裁一次就是叠乘。
    const dims = displayDims(width, height, geometry.quarterTurns);
    const aspect = gateAspect(dims.width, dims.height, ratio);
    const current = (geometry.crop.w * dims.width) / (geometry.crop.h * dims.height);
    if (near(current, aspect)) {
      return { kind: 'engine', aspect: aspect, geometry: geometry, refit: false };
    }
    const fitted: GeometryParams = {
      quarterTurns: geometry.quarterTurns,
      rotationDeg: geometry.rotationDeg,
      flipH: geometry.flipH,
      flipV: geometry.flipV,
      crop: fitCropToAspect(geometry.crop, dims.width, dims.height, aspect),
      lockGate: geometry.lockGate,
      keystone: geometry.keystone
    };
    return { kind: 'geometry', aspect: aspect, geometry: fitted, refit: true };
  }
  const aspect = gateAspect(width, height, ratio);
  if (near(width / height, aspect)) {
    // 本来就合片门：不裁（3:2 的照片配 135 片门差 0.5%，裁了只会白掉 2 px 再重采样）。
    return { kind: 'none', aspect: aspect, geometry: geometry, refit: false };
  }
  if (!native) {
    return { kind: 'prepared', aspect: aspect, geometry: geometry, refit: false };
  }
  const gated: GeometryParams = {
    quarterTurns: geometry.quarterTurns,
    rotationDeg: geometry.rotationDeg,
    flipH: geometry.flipH,
    flipV: geometry.flipV,
    crop: centeredCrop(width, height, aspect, 0),
    lockGate: geometry.lockGate,
    keystone: geometry.keystone
  };
  return { kind: 'geometry', aspect: aspect, geometry: gated, refit: false };
}

// ---------------------------------------------------------------------------
// v0.55.0 borderfix（BUG-A / BUG-C）：编辑器的单窗片门取景——把片门形状**烘进送引擎的图**。
//
// 为什么 `planGateCrop()` 的 `geometry` 档（引擎原生几何裁切）救不了形状闸：
//   引擎 `node_overscan`（overscan.cpp:2243-2259）量的是**裁切前**的画幅
//   （`source_frame_w_/h_` = 会话输入图的尺寸，pipeline.cpp:670-671 只按 90° 步进换轴），
//   几何裁切只决定「什么填进片门」，裁完还会被 `resample_stretch` 拉回那张画幅。
//   所以只要会话输入图不是片门形状，怎么设 `geometry_crop_*` 都会被
//   `overscan_layout`（overscan.cpp:535）以 "not the gate's shape" 拒掉。
// 能过闸的唯一办法：会话输入图本身就是片门形状 ⇒ 由 App 先裁（8bit 裁 RGBA，16bit 裁 native
// float 缓冲，位深不变），引擎几何只留旋转 / 翻转，裁切发满幅。
// ---------------------------------------------------------------------------

/** 用户裁切已经够接近片门（3% 内）就原样保留，不再收；留 2% 给像素取整，不贴着引擎的 5% 闸。 */
export const GATE_KEEP_TOLERANCE = 0.03;

/**
 * - `off`：没开边框。送引擎的是未裁源图，几何（含用户裁切）原样发；
 * - `engine`：源图本来就是片门形状（5% 内）。同上——这是修复前就能成功的路径，行为不变；
 * - `bake`：源图不是片门形状。把 `rect` 这一块先裁出来当会话输入图，引擎裁切发满幅。
 */
export type GateFrameKind = 'off' | 'engine' | 'bake';

export interface GateFramePlan {
  kind: GateFrameKind;
  /** 片门比例（宽/高），已落到取景框自己的朝向上；`off` 为 0。 */
  aspect: number;
  /** 要烘进图里的矩形，**源帧**归一化坐标（未旋转 / 未镜像）；非 `bake` 时为满幅。 */
  rect: CropRect;
  /** 同一块矩形在**显示帧**里的样子（= 用户此刻看到的取景，裁切页在它之内继续裁）。 */
  display: CropRect;
  /** 发给引擎的几何：`bake` 时裁切为满幅，旋转 / 翻转 / 角度原样；其余档就是传进来的那份。 */
  session: GeometryParams;
  /** 几何中性、按片门居中裁（修复前 8bit 就走的那条路，像素实现保持原样）。 */
  centered: boolean;
  /** 用户的裁切不是片门形状，已在其内按片门比例居中收（存进项目的裁切不改）。 */
  refit: boolean;
  /** 这次取景的指纹：与上一次相同就不必换图、不必重开会话。 */
  key: string;
}

const FULL_CROP: CropRect = { x: 0, y: 0, w: 1, h: 1 };

function rectKey(aspect: number, rect: CropRect): string {
  return `${aspect.toFixed(4)}|${rect.x.toFixed(5)},${rect.y.toFixed(5)},` +
    `${rect.w.toFixed(5)},${rect.h.toFixed(5)}`;
}

/**
 * @param active   `frame.overscan_active`
 * @param format   `frame.overscan_format`
 * @param width    **未裁**源图的像素宽（未旋转；不是已经烘过片门的那张）
 * @param height   同上，高
 * @param geometry 用户几何（`crop` 是显示帧坐标，相对未裁源图）
 */
export function planGateFrame(active: boolean, format: string, width: number, height: number,
  geometry: GeometryParams): GateFramePlan {
  if (!active || width <= 0 || height <= 0) {
    return { kind: 'off', aspect: 0, rect: FULL_CROP, display: FULL_CROP, session: geometry,
      centered: false, refit: false, key: '' };
  }
  const ratio = frameRatioFor(format);
  const sourceAspect = gateAspect(width, height, ratio);
  if (near(width / height, sourceAspect)) {
    // 源图就是片门形状：引擎的形状闸本来就过，裁切照旧交给 node_geometry。
    return { kind: 'engine', aspect: sourceAspect, rect: FULL_CROP, display: FULL_CROP,
      session: geometry, centered: false, refit: false, key: '' };
  }
  if (isNeutralGeometry(geometry)) {
    const rect = centeredCrop(width, height, sourceAspect, 0);
    return { kind: 'bake', aspect: sourceAspect, rect: rect, display: rect, session: geometry,
      centered: true, refit: false, key: rectKey(sourceAspect, rect) };
  }
  // 用户动过几何：取景 = 用户的裁切框；片门朝向跟着这个框走（横框配横片门，竖框配竖片门），
  // 在框内按片门比例居中收。旋转 / 翻转不丢——它们留在 `session` 里交给引擎。
  const dims = displayDims(width, height, geometry.quarterTurns);
  const shape = (geometry.crop.w * dims.width) / (geometry.crop.h * dims.height);
  const aspect = gateAspect(shape >= 1 ? 2 : 1, shape >= 1 ? 1 : 2, ratio);
  const keep = Math.abs(shape / aspect - 1) <= GATE_KEEP_TOLERANCE;
  const display = keep ? geometry.crop
    : fitCropToAspect(geometry.crop, dims.width, dims.height, aspect);
  const rect = sourceCropFor(geometry.quarterTurns, display, geometry.flipH, geometry.flipV);
  // A2 透视：烘过片门后会话输入图是 `rect` 这一块，quad 必须重表达在**这张图**之内
  // （与 EditorVM.sessionGeometry() 同一算法，避免两条路径各写一份而漂移）。
  const session: GeometryParams = {
    quarterTurns: geometry.quarterTurns,
    rotationDeg: geometry.rotationDeg,
    flipH: geometry.flipH,
    flipV: geometry.flipV,
    crop: FULL_CROP,
    lockGate: geometry.lockGate,
    keystone: geometry.keystone !== undefined
      ? rebaseKeystone(geometry.keystone, rect) : undefined
  };
  return { kind: 'bake', aspect: aspect, rect: rect, display: display, session: session,
    centered: false, refit: !keep, key: rectKey(aspect, rect) };
}

/** 像素矩形（整数，落在图内）。 */
export interface PixelRect {
  x: number;
  y: number;
  w: number;
  h: number;
}

/** 归一化源帧矩形 → 像素矩形：四舍五入后夹回图内，宽高至少 1。 */
export function gatePixelRect(rect: CropRect, width: number, height: number): PixelRect {
  const x = Math.max(0, Math.min(width - 1, Math.round(rect.x * width)));
  const y = Math.max(0, Math.min(height - 1, Math.round(rect.y * height)));
  const w = Math.max(1, Math.min(width - x, Math.round(rect.w * width)));
  const h = Math.max(1, Math.min(height - y, Math.round(rect.h * height)));
  return { x: x, y: y, w: w, h: h };
}

/**
 * 从 RGBA8888 缓冲里按行拷出一块（16bit 源的 **8bit 预览**用：引擎吃的是 native float 缓冲，
 * 这份只给对比视图 / 缩略图看，两边必须是同一个像素矩形）。纯内存拷贝，不做 I/O。
 */
export function cropRgba(rgba: ArrayBuffer, width: number, height: number,
  rect: PixelRect): ArrayBuffer {
  const out = new ArrayBuffer(rect.w * rect.h * 4);
  if (rect.x + rect.w > width || rect.y + rect.h > height) return out;
  const src = new Uint8Array(rgba);
  const dst = new Uint8Array(out);
  const rowBytes = rect.w * 4;
  for (let row = 0; row < rect.h; row++) {
    const from = ((rect.y + row) * width + rect.x) * 4;
    dst.set(src.subarray(from, from + rowBytes), row * rowBytes);
  }
  return out;
}

// ---------------------------------------------------------------------------
// v0.55.0 leftover / 项 3：老版本写进 16bit 项目几何的「居中片门裁切」的识别（一次性迁移用）。
//
// 旧版（v0.49.1 F3 起，到 borderfix 之前）16bit + 开边框 + 几何中性时，把
// `halfGateCrop(源宽, 源高, frameRatioFor(画幅))` 直接写进了用户几何并存盘（git HEAD
// `EditorVM.prepareBorderFrame` 的 16bit 分支）。之后关边框，成片仍是片门形状（真机 DNG
// 3474×2314 关边框后 1421×1065 = 4:3）。
//
// 原则：**宁可漏清不可错清**。只有同时满足下面全部条件才判「该清」：
//   1) 16bit 源（项目 sourceBits=16，且这次打开的确是 native 线性缓冲）；
//   2) 用**这次打开的未裁源图尺寸**复算（旧代码用的就是它：`geometryDisplayDims()` = 未裁 `prepared`
//      的宽高）。`Recipe.sourceWidth` 不可靠——borderfix 之后烘片门会把烘过的尺寸存进去；
//      若解码预算变过、尺寸与当年不同，复算值对不上 ⇒ 自然不清；
//   3) 几何除裁切外全中性：quarterTurns=0、rotationDeg=0、无翻转（旧算法只在几何中性时写）；
//   4) 裁切与「旧算法对某个画幅算出的居中片门裁切」四个分量都在 STALE_GATE_CROP_EPS 内相等，
//      且该画幅与源图形状差 > 5%（旧代码在 5% 内直接 return，不写裁切）；
//   5) 用户用比例卡（`CROP_RATIO_CARDS`，在整数 vp 框上 `centeredRatioCrop`）不可能裁出同一个值。
// 比对的是**全部单格画幅**，不是项目当前的 `overscan_format`：旧值可能是任何一个画幅写的
// （真机项目 mwc2lyrq8sni 当前画幅 120_6x6，残留的却是 135_half 的 4:3），当前画幅不是证据。
// 双帧 37:24 故意不认：用户在双帧下选「37:24」卡得到的就是同一个值，区分不了。
// ---------------------------------------------------------------------------

/** 「与旧算法相等」的容差：旧值是同一公式的双精度结果并原样存进 JSON，差在 1e-15 量级。 */
export const STALE_GATE_CROP_EPS = 1e-9;
/**
 * 比例卡碰撞扫描的照片框宽度上限（vp）。照片框宽 ≤ 屏宽 − 32vp；现役最宽的设备（13.2″ 平板横屏）
 * 屏宽约 1280–1440vp，取 1600 留余量。框宽必须是源图约分后宽的整数倍才可能逐位相等，
 * 3474×2314（约分 1737:1157）这类源在 1600 以内碰不上；6000×4000（3:2）几乎每个宽度都碰得上 ⇒ 不清。
 */
export const STALE_GATE_SCAN_MAX_VP = 1600;
/** 迁移版本号：写进 `Recipe.gateCropMigrated`，有值就不再识别（只做一次）。 */
export const GATE_CROP_MIGRATION = 1;

export interface StaleGateVerdict {
  clear: boolean;
  /** 命中的画幅 id（`clear` 时有值）。 */
  format: string;
  /** 不清的原因 / 清的依据，进日志。 */
  reason: string;
}

/**
 * 旧算法原样保留（= git HEAD `model/halfFrame.ets` 的 `halfGateCrop` + `halfCenteredCrop`）。
 * ★ 冻结：它是「识别老数据」的标尺，不是现役算法，任何时候都不要改它的算式。
 */
export function legacyGateCrop(width: number, height: number, ratio: number): CropRect {
  const wide = ratio >= 1 ? ratio : 1 / ratio;
  const tall = ratio >= 1 ? 1 / ratio : ratio;
  const aspect = width >= height ? wide : tall;
  if (width <= 0 || height <= 0 || aspect <= 0) return { x: 0, y: 0, w: 1, h: 1 };
  const current = width / height;
  if (current > aspect) {
    const w = aspect / current;
    return { x: (1 - w) / 2, y: 0, w: w, h: 1 };
  }
  const h = current / aspect;
  return { x: 0, y: (1 - h) / 2, w: 1, h: h };
}

function sameWithin(a: CropRect, b: CropRect, eps: number): boolean {
  return Math.abs(a.x - b.x) <= eps && Math.abs(a.y - b.y) <= eps &&
    Math.abs(a.w - b.w) <= eps && Math.abs(a.h - b.h) <= eps;
}

/** 用户点比例卡能不能在某个整数 vp 照片框上裁出 `crop`（框高按源图比例取 floor 及 ±1）。 */
export function cardCanProduce(crop: CropRect, width: number, height: number): boolean {
  if (!(width > 0) || !(height > 0)) return true;
  for (let i = 0; i < CROP_RATIO_CARDS.length; i++) {
    const aspect = CROP_RATIO_CARDS[i].aspect;
    if (!(aspect > 0)) continue;
    for (let w = 40; w <= STALE_GATE_SCAN_MAX_VP; w++) {
      const h0 = Math.floor(w * height / width);
      for (let dh = -1; dh <= 1; dh++) {
        const h = h0 + dh;
        if (h < 40) continue;
        if (sameWithin(centeredRatioCrop(w, h, aspect), crop, STALE_GATE_CROP_EPS)) return true;
      }
    }
  }
  return false;
}

/**
 * @param sourceBits    项目记的位深（`Recipe.sourceBits`，缺省 8）
 * @param native        这次打开的源是 native 线性缓冲（`prepared.nativeToken` 非空）
 * @param openW/H       这次打开的**未裁**源图尺寸（`prepared.width/height`，烘片门之前）
 * @param geometry      项目里的用户几何
 */
export function staleGateCrop(sourceBits: number, native: boolean, openW: number, openH: number,
  geometry: GeometryParams): StaleGateVerdict {
  const no = (reason: string): StaleGateVerdict => ({ clear: false, format: '', reason: reason });
  if (sourceBits !== 16 || !native) return no('not-16bit');
  if (!(openW > 0) || !(openH > 0)) return no('no-dims');
  if (geometry.quarterTurns !== 0 || Math.abs(geometry.rotationDeg) > 1e-9 ||
    geometry.flipH || geometry.flipV) {
    return no('geometry-not-neutral');
  }
  const c = geometry.crop;
  if (c.w >= 1 - STALE_GATE_CROP_EPS && c.h >= 1 - STALE_GATE_CROP_EPS) return no('full-frame');
  let hit = '';
  for (let i = 0; i < FRAME_FORMATS.length; i++) {
    // 旧代码在源图本来就合片门（5% 内）时直接 return、不写裁切：这种画幅不可能是旧值的来源。
    const aspect = gateAspect(openW, openH, FRAME_FORMATS[i].ratio);
    if (near(openW / openH, aspect)) continue;
    const g = legacyGateCrop(openW, openH, FRAME_FORMATS[i].ratio);
    if (sameWithin(g, c, STALE_GATE_CROP_EPS)) {
      hit = FRAME_FORMATS[i].id;
      break;
    }
  }
  if (hit.length === 0) return no('no-legacy-match');
  if (cardCanProduce(c, openW, openH)) return no(`ambiguous-with-ratio-card format=${hit}`);
  return { clear: true, format: hit, reason: 'legacy-centered-gate-crop' };
}
