/**
 * 做什么：几何层（旋转 / 镜像 / 裁切）的参数模型，以及它与引擎 8 个 `io.geometry.*` 键的映射。
 * 依赖谁：无（纯函数、零 @kit），只有 `import type` 的零代码依赖 —— 与 `gradeParams.ets` 同构，
 *         这样 `engine-ohos/tests/arkts/run.sh` 能直接把本文件 cp 成 `.ts` 用 node 跑单测。
 * 被谁用：viewmodels/EditorVM（Snapshot / Recipe / 撤销 / set_params）、pages/S2Editor（前期页签的 chip）。
 *
 * ⚠️ 键名与量纲**逐个对齐** `engine-ohos/upstream/engine/src/core/params.cpp:61-68`，别改、别猜：
 *   geometry_crop_x        float  [0, 1]     裁切框左上角 x（**源帧**归一化，未旋转）
 *   geometry_crop_y        float  [0, 1]     裁切框左上角 y
 *   geometry_crop_w        float  [1e-4, 1]  裁切框宽（占源帧宽的比例）
 *   geometry_crop_h        float  [1e-4, 1]  裁切框高（占源帧高的比例）
 *   geometry_rotation_deg  float  [-45, 45]  细调旋转角（度）
 *   geometry_quarter_turns int    [0, 3]     90° 步进次数（1 = 内容顺时针 90°）
 *   geometry_flip_h        bool              **输出帧**水平镜像
 *   geometry_flip_v        bool              **输出帧**垂直镜像
 * 八条全是 `SHOOT` 层 / `live=false`（params.cpp 第 5、6 列），所以改任一键都要重建负片 ——
 * 交互契约因此是「松手提交」（设计文档 §7.2），拖动中一个字节都不发给引擎。
 *
 * 坐标系约定（设计文档 §5.3，引擎语义见 `pipeline/pipeline.cpp:591-660` node_geometry）：
 * - 引擎的 crop 矩形是**源帧**（未旋转）归一化坐标，先裁后转；
 * - 界面上的裁切框是**显示帧**（旋转之后用户看到的那一帧）归一化坐标；
 * - 两者之间用 `sourceCropFor()` / `displayCropFor()` 换算，方向与
 *   `spk_geometry_resample_df.comp` 一致：turns=1 源左上角落到输出右上角（= 内容顺时针 90°）。
 * - ★ v0.47.3：引擎在**旋转之前**先按 flip_h/flip_v 镜像输出坐标（shader:
 *   `if (flips&1) u = ow - u;`），所以「显示框 → 源框」必须**先镜像、再转回**，
 *   逆变换则是**先转回、再镜像**。漏掉镜像时，开着水平翻转拖到左边会裁到源帧右边
 *   （用户报告：「我选中的地方在左边，结果他给我裁切的结果是图片右边的」）。
 */
/** 像素尺寸（不引 `model/types`，本文件保持零依赖）。 */
export interface FrameDims {
  width: number;
  height: number;
}

/** 归一化裁切框（显示帧，x/y 为左上角，w/h 为宽高，都是 0..1）。 */
export interface CropRect {
  x: number;
  y: number;
  w: number;
  h: number;
}

/** 一次几何调整的全部状态。`crop` 只当**显示帧**坐标用，发引擎前一律过 `sourceCropFor()`. */
export interface GeometryParams {
  /** 90° 步进次数 0..3（1 = 顺时针 90°）。 */
  quarterTurns: number;
  /** 细调角度，params.cpp:65 的量纲是度、范围 ±45；G 档 UI 不暴露，恒 0。 */
  rotationDeg: number;
  /** 输出帧水平镜像。 */
  flipH: boolean;
  /** 输出帧垂直镜像。 */
  flipV: boolean;
  /** 显示帧裁切框。 */
  crop: CropRect;
  /**
   * 是否锁片门比例：true 时裁切框的像素宽高比 == 片门比例（±5% 判据见 `overscan.cpp:500`）。
   * 关掉它 = 允许输出非片门比例，引擎会在 overscan 那步报 `not the ... gate's shape`，
   * 所以 UI 必须给出明确提示（设计文档 §7.1）。
   */
  lockGate: boolean;
}

/** 引擎八键的名字 + 量纲（与 params.cpp:61-68 一字不差）。 */
export interface GeometryKeys {
  geometry_crop_x: number;
  geometry_crop_y: number;
  geometry_crop_w: number;
  geometry_crop_h: number;
  geometry_rotation_deg: number;
  geometry_quarter_turns: number;
  geometry_flip_h: boolean;
  geometry_flip_v: boolean;
}

/** mock 渲染（模拟器没有 Vulkan）里裁切+旋转后的帧。 */
export interface MockGeoFrame {
  buffer: ArrayBuffer;
  width: number;
  height: number;
}

/**
 * 中性 = 引擎 `GeometryParams::is_identity()`（params.hpp:372-382）的八项默认值：
 * 满幅、不转、不镜像。恒等时 `pipeline.cpp:607` 直接 `out = in; return true`，一像素都不碰，
 * 所以 v0.35.3 的输出与本版逐字节相同（A4 锚点）。
 */
export const NEUTRAL_GEOMETRY: GeometryParams = {
  quarterTurns: 0,
  rotationDeg: 0,
  flipH: false,
  flipV: false,
  crop: { x: 0, y: 0, w: 1, h: 1 },
  lockGate: true
};

/** 引擎键名（日志/单测按这个顺序打印，方便和 params.cpp 对照）。 */
export const GEOMETRY_KEY_NAMES: string[] = [
  'geometry_crop_x',
  'geometry_crop_y',
  'geometry_crop_w',
  'geometry_crop_h',
  'geometry_rotation_deg',
  'geometry_quarter_turns',
  'geometry_flip_h',
  'geometry_flip_v'
];

/**
 * G1：配方 / UI / 持久化层的**最小裁切边长**。
 * 引擎 `params.cpp:63-64` 的硬下限是 1e-4，但 1×1 像素级的裁切对用户毫无意义，
 * 且会把项目渲染成 1×1（事故 `acc0482`）。所以所有进出路径统一按 0.05 夹取，
 * 引擎契约的 1e-4 单独保留为 `ENGINE_MIN_CROP`（仅契约测试用）。
 */
export const MIN_CROP = 0.05;
/** 引擎参数表的硬下限（params.cpp:63-64），不要拿它当 UI/配方下限。 */
export const ENGINE_MIN_CROP = 1e-4;
/** 「裁切紧度」1.0 时保留 20% 视场：G 档不做自由拖拽，得给位置微调留余量（H 档才放开）。 */
export const MAX_TIGHTEN = 0.8;
/** 判中性的阈值：与 native `normalise()` 的 1e-6 同口径。 */
const EPS = 1e-6;

function finite(value: number, fallback: number): number {
  return typeof value === 'number' && isFinite(value) ? value : fallback;
}

function clamp(value: number, lo: number, hi: number): number {
  if (!(value > lo)) return lo;
  if (!(value < hi)) return hi;
  return value;
}

/** 0..3 的步进次数（负数也归一到 0..3，跟引擎 `((q % 4) + 4) % 4` 一致）。 */
export function normTurns(turns: number): number {
  const n = Math.round(finite(turns, 0));
  return ((n % 4) + 4) % 4;
}

/**
 * G1 几何不变量（**进**）：x,y ∈ [0,1)、w,h ∈ [MIN_CROP,1]、x+w ≤ 1、y+h ≤ 1。
 * 退化裁切（如历史事故里的 w=0.000319）在这里被抬到 MIN_CROP；
 * `logRepair` 只在读配方那一刻打开，避免拖动过程刷屏（一次性日志见 `parseGeometry`）。
 */
export function normalizeCrop(rect: CropRect, logRepair: boolean = false): CropRect {
  const raw = rect;
  const w = clamp(finite(raw.w, 1), MIN_CROP, 1);
  const h = clamp(finite(raw.h, 1), MIN_CROP, 1);
  const fixed: CropRect = {
    x: clamp(finite(raw.x, 0), 0, 1 - w),
    y: clamp(finite(raw.y, 0), 0, 1 - h),
    w: w,
    h: h
  };
  if (logRepair) noteCropRepair(raw, fixed);
  return fixed;
}

/** 一次性修复日志去重：同一个退化值只打一行，重启后才会再打。 */
const CROP_REPAIR_LOGGED: Set<string> = new Set<string>();

function noteCropRepair(raw: CropRect, fixed: CropRect): void {
  const raws: number[] = [finite(raw.w, fixed.w), finite(raw.h, fixed.h)];
  const fixeds: number[] = [fixed.w, fixed.h];
  for (let i = 0; i < raws.length; i++) {
    const from = raws[i];
    if (!(from >= 0) || from >= fixeds[i]) continue;
    const key = `${i}:${from}`;
    if (CROP_REPAIR_LOGGED.has(key)) continue;
    CROP_REPAIR_LOGGED.add(key);
    console.info(`crop: repaired ${from.toFixed(6)} -> ${fixeds[i].toFixed(2)}`);
  }
}

/**
 * 夹到合法域（**出**）：与 `normalizeCrop` 同一组不变量。
 * 发引擎 / 写配方 / applySnapshot 都必须先过这里。
 */
export function clampCrop(rect: CropRect): CropRect {
  return normalizeCrop(rect, false);
}

/** 退化裁切判定：`w*h < MIN_CROP²`（NaN 也判退化）。 */
export function isDegenerateCrop(rect: CropRect): boolean {
  return !(finite(rect.w, 0) * finite(rect.h, 0) >= MIN_CROP * MIN_CROP);
}

export function clampGeometry(geom: GeometryParams): GeometryParams {
  return {
    quarterTurns: normTurns(geom.quarterTurns),
    rotationDeg: clamp(finite(geom.rotationDeg, 0), -45, 45),
    flipH: geom.flipH === true,
    flipV: geom.flipV === true,
    crop: clampCrop(geom.crop),
    lockGate: geom.lockGate !== false
  };
}

/** 显示帧像素尺寸：turns 为奇数时宽高互换（输出帧 = 旋转后的帧）。 */
export function displayDims(width: number, height: number, turns: number): FrameDims {
  const t = normTurns(turns);
  if (t % 2 === 1) return { width: height, height: width };
  return { width: width, height: height };
}

/**
 * 片门比例换成「当前显示帧」的比例：与 `EditorVM.gateAspect()` 同口径
 * （宽>高取 wide，否则取倒数），旋转 90° 后同样成立 —— 因为传进来的就是显示帧尺寸。
 */
export function gateAspect(width: number, height: number, ratio: number): number {
  const wide = ratio >= 1 ? ratio : 1 / ratio;
  const tall = 1 / wide;
  return width >= height ? wide : tall;
}

/**
 * 满幅内最大的**居中**片门矩形（归一化），宽高比按**像素**算：(w*W)/(h*H) == aspect。
 * 归一化的 w/h 不是像素比 —— 8000×2000 的帧上 w=h=1 会是 4:1，所以必须带帧尺寸进来。
 */
function fitGateCrop(width: number, height: number, aspect: number): CropRect {
  const a = finite(aspect, 1) > 0 ? finite(aspect, 1) : 1;
  const w = finite(width, 1);
  const h = finite(height, 1);
  const frame = w > 0 && h > 0 ? w / h : a;
  let cw = 1;
  let ch = 1;
  if (frame >= a) {
    // 帧比片门更宽（4:3 帧放进方片门）：上下满、左右收。
    cw = (a * h) / w;
  } else {
    // 帧比片门更高：左右满、上下收。
    ch = w / (a * h);
  }
  return clampCrop({ x: 0, y: 0, w: cw, h: ch });
}

/**
 * 居中、锁片门比例的裁切框。`tightness` 0 = 满幅内最大片门矩形，1 = 缩到 MAX_TIGHTEN。
 * `width`/`height` 是**显示帧**像素尺寸（`displayDims()` 给的那个）：旋转 90° 后宽高互换，
 * 片门比例也要跟着换，否则 A5 会以「输出不是片门形状」被 overscan 拒掉。
 * 这是「裁切」chip 的唯一入口：UI 只有「紧度 + 位置」两个自由度，比例由片门锁死。
 */
export function centeredCrop(width: number, height: number, aspect: number,
  tightness: number): CropRect {
  const base = fitGateCrop(width, height, aspect);
  const k = 1 - clamp(finite(tightness, 0), 0, MAX_TIGHTEN);
  const w = clamp(base.w * k, MIN_CROP, 1);
  const h = clamp(base.h * k, MIN_CROP, 1);
  return clampCrop({ x: (1 - w) / 2, y: (1 - h) / 2, w: w, h: h });
}

/** 反算紧度（供滑杆读数与撤销回填）：0..MAX_TIGHTEN。 */
export function tightnessOf(width: number, height: number, crop: CropRect,
  aspect: number): number {
  const base = fitGateCrop(width, height, aspect);
  const c = clampCrop(crop);
  const k = clamp(Math.min(c.w / base.w, c.h / base.h), 0, 1);
  return clamp(1 - k, 0, MAX_TIGHTEN);
}

/**
 * 位置微调：`panX` / `panY` ∈ [-1, 1] 是「能移动的余量的百分比」，0 = 居中。
 * 用相对量（而不是绝对 x/y）是因为紧度一变，绝对坐标就没意义了。
 */
export function panCrop(crop: CropRect, panX: number, panY: number): CropRect {
  const c = clampCrop(crop);
  const slackX = 1 - c.w;
  const slackY = 1 - c.h;
  const nx = (slackX / 2) * (1 + clamp(finite(panX, 0), -1, 1));
  const ny = (slackY / 2) * (1 + clamp(finite(panY, 0), -1, 1));
  return clampCrop({ x: nx, y: ny, w: c.w, h: c.h });
}

export function panXOf(crop: CropRect): number {
  const c = clampCrop(crop);
  const slack = 1 - c.w;
  if (slack <= EPS) return 0;
  return clamp((2 * c.x) / slack - 1, -1, 1);
}

export function panYOf(crop: CropRect): number {
  const c = clampCrop(crop);
  const slack = 1 - c.h;
  if (slack <= EPS) return 0;
  return clamp((2 * c.y) / slack - 1, -1, 1);
}

/**
 * 显示帧裁切框 → 源帧裁切框（发引擎的那份）。
 * 推导见 `spk_geometry_resample_df.comp`：输出像素 (ox,oy) 先做 flip，再按 turns 反解到裁切后的
 * 源帧坐标 (u,v) —— turns=1 时 `t=u; u=v; v=ow-t`，源 (0,0) 落到输出右上角，即内容顺时针 90°。
 * 于是源帧矩形 = 显示帧矩形**先镜像（flipH/flipV）、再逆着转回 -90°**：
 *   turns=1 时 `src = (dy, 1-dx-dw, dh, dw)`（镜像先作用在 dx/dy 上）。
 * ★ 顺序不能反：引擎是 flip → turns，所以显示→源必须 flip → turns 的逆序同理。
 */
export function sourceCropFor(turns: number, crop: CropRect, flipH: boolean = false,
  flipV: boolean = false): CropRect {
  const t = normTurns(turns);
  let c = clampCrop(crop);
  // shader 在 turns 之前对输出坐标做镜像；归一化后即 x → 1 - x - w、y → 1 - y - h。
  if (flipH) c = clampCrop({ x: 1 - c.x - c.w, y: c.y, w: c.w, h: c.h });
  if (flipV) c = clampCrop({ x: c.x, y: 1 - c.y - c.h, w: c.w, h: c.h });
  if (t === 0) return c;
  if (t === 1) return clampCrop({ x: c.y, y: 1 - c.x - c.w, w: c.h, h: c.w });
  if (t === 2) return clampCrop({ x: 1 - c.x - c.w, y: 1 - c.y - c.h, w: c.w, h: c.h });
  return clampCrop({ x: 1 - c.y - c.h, y: c.x, w: c.h, h: c.w });
}

/** 源帧裁切框 → 显示帧裁切框（`sourceCropFor` 的逆：先转回、再镜像）。 */
export function displayCropFor(turns: number, crop: CropRect, flipH: boolean = false,
  flipV: boolean = false): CropRect {
  const t = normTurns(turns);
  let c = clampCrop(crop);
  if (t === 1) c = clampCrop({ x: 1 - c.y - c.h, y: c.x, w: c.h, h: c.w });
  else if (t === 2) c = clampCrop({ x: 1 - c.x - c.w, y: 1 - c.y - c.h, w: c.w, h: c.h });
  else if (t === 3) c = clampCrop({ x: c.y, y: 1 - c.x - c.w, w: c.h, h: c.w });
  // sourceCropFor 先镜像后转，逆变换必须后镜像。
  if (flipH) c = clampCrop({ x: 1 - c.x - c.w, y: c.y, w: c.w, h: c.h });
  if (flipV) c = clampCrop({ x: c.x, y: 1 - c.y - c.h, w: c.w, h: c.h });
  return c;
}

/**
 * 换旋转角时保持「用户看到的是同一块画面」：先把旧显示框还原到源帧，再按新角度投影回来。
 * 不这么做的话，转一下 90° 裁切框会跟着画面一起转，用户以为裁切被重置了。
 * 镜像不随旋转改变，所以两端都带同一组 flipH/flipV（它们不会互相抵消，F 与 R 不对易）。
 */
export function recropForTurns(prev: GeometryParams, turns: number): CropRect {
  const src = sourceCropFor(prev.quarterTurns, prev.crop, prev.flipH, prev.flipV);
  return displayCropFor(turns, src, prev.flipH, prev.flipV);
}

/**
 * `recropForTurns` 的一般形式：旋转步进与镜像**任意一项**变了，都保持「裁的是源图上同一块」。
 * 为什么翻转也要换算：`crop` 存的是**显示帧**坐标，引擎是「输出像素先镜像、再按 turns 反解到源帧」
 * （`spk_geometry_resample_df.comp:100-101`，`sourceCropFor` 同序）。偏心裁切框原样保留时，
 * 水平翻转后同一个显示框反解到的是源图的**另一侧**——用户看到的不是「刚才那块画面的镜像」，
 * 而是换了一块画面。先还原到源帧、再按新的 turns / flip 投影回显示帧，画面内容才不变。
 * 居中裁切（含满幅）换算前后相同，所以对没裁过的照片是恒等。
 */
export function recropFor(prev: GeometryParams, turns: number, flipH: boolean, flipV: boolean): CropRect {
  const src = sourceCropFor(prev.quarterTurns, prev.crop, prev.flipH, prev.flipV);
  return displayCropFor(turns, src, flipH, flipV);
}

/** 参数 → 引擎八键（crop 已换算到源帧；rotation_deg / quarter_turns 原样传）。 */
export function toEngineKeys(geom: GeometryParams): GeometryKeys {
  const g = clampGeometry(geom);
  const src = sourceCropFor(g.quarterTurns, g.crop, g.flipH, g.flipV);
  return {
    geometry_crop_x: src.x,
    geometry_crop_y: src.y,
    geometry_crop_w: src.w,
    geometry_crop_h: src.h,
    geometry_rotation_deg: g.rotationDeg,
    geometry_quarter_turns: g.quarterTurns,
    geometry_flip_h: g.flipH,
    geometry_flip_v: g.flipV
  };
}

/** 与引擎 `GeometryParams::is_identity()` 同判据：八项全等于默认值。 */
export function isNeutralKeys(keys: GeometryKeys): boolean {
  return Math.abs(keys.geometry_crop_x) < EPS &&
    Math.abs(keys.geometry_crop_y) < EPS &&
    Math.abs(keys.geometry_crop_w - 1) < EPS &&
    Math.abs(keys.geometry_crop_h - 1) < EPS &&
    Math.abs(keys.geometry_rotation_deg) < EPS &&
    keys.geometry_quarter_turns === 0 &&
    !keys.geometry_flip_h &&
    !keys.geometry_flip_v;
}

/**
 * ★ A4 恒等锚点：为 true 时**一个几何键都不发**给 `set_params`（也只在这时才是这个含义），
 * 引擎走 `pipeline.cpp:607` 的短路，输出与 v0.35.3 逐字节相同。
 */
export function isNeutralGeometry(geom: GeometryParams): boolean {
  return isNeutralKeys(toEngineKeys(geom));
}

export function sameCrop(a: CropRect, b: CropRect): boolean {
  return Math.abs(a.x - b.x) < EPS && Math.abs(a.y - b.y) < EPS &&
    Math.abs(a.w - b.w) < EPS && Math.abs(a.h - b.h) < EPS;
}

export function sameGeometry(a: GeometryParams, b: GeometryParams): boolean {
  return a.quarterTurns === b.quarterTurns &&
    Math.abs(a.rotationDeg - b.rotationDeg) < EPS &&
    a.flipH === b.flipH &&
    a.flipV === b.flipV &&
    a.lockGate === b.lockGate &&
    sameCrop(a.crop, b.crop);
}

/**
 * SHOOT delta：只输出**变化**的引擎键（与 `shootDelta` / `frameDelta` 同约定）。
 * 中性 → 中性返回 `'{}'`，`pushShootCommit()` 见 `'{}'` 直接早退，不进 `set_params`（A4 日志证据）。
 */
export function geometryDelta(next: GeometryParams, prev: GeometryParams): string {
  const a = toEngineKeys(next);
  const b = toEngineKeys(prev);
  const parts: string[] = [];
  if (Math.abs(a.geometry_crop_x - b.geometry_crop_x) > 1e-9) {
    parts.push(`"geometry_crop_x":${a.geometry_crop_x.toFixed(6)}`);
  }
  if (Math.abs(a.geometry_crop_y - b.geometry_crop_y) > 1e-9) {
    parts.push(`"geometry_crop_y":${a.geometry_crop_y.toFixed(6)}`);
  }
  if (Math.abs(a.geometry_crop_w - b.geometry_crop_w) > 1e-9) {
    parts.push(`"geometry_crop_w":${a.geometry_crop_w.toFixed(6)}`);
  }
  if (Math.abs(a.geometry_crop_h - b.geometry_crop_h) > 1e-9) {
    parts.push(`"geometry_crop_h":${a.geometry_crop_h.toFixed(6)}`);
  }
  if (Math.abs(a.geometry_rotation_deg - b.geometry_rotation_deg) > 1e-9) {
    parts.push(`"geometry_rotation_deg":${a.geometry_rotation_deg.toFixed(3)}`);
  }
  if (a.geometry_quarter_turns !== b.geometry_quarter_turns) {
    parts.push(`"geometry_quarter_turns":${a.geometry_quarter_turns}`);
  }
  if (a.geometry_flip_h !== b.geometry_flip_h) {
    parts.push(`"geometry_flip_h":${a.geometry_flip_h}`);
  }
  if (a.geometry_flip_v !== b.geometry_flip_v) {
    parts.push(`"geometry_flip_v":${a.geometry_flip_v}`);
  }
  if (parts.length === 0) return '{}';
  return `{${parts.join(',')}}`;
}

/** 全量八键（重建会话时 `syncParams()` 用；中性时也发，因为那是**新建**负片而非改参数）。 */
export function geometryJson(geom: GeometryParams): string {
  const k = toEngineKeys(geom);
  return `{"geometry_crop_x":${k.geometry_crop_x.toFixed(6)},` +
    `"geometry_crop_y":${k.geometry_crop_y.toFixed(6)},` +
    `"geometry_crop_w":${k.geometry_crop_w.toFixed(6)},` +
    `"geometry_crop_h":${k.geometry_crop_h.toFixed(6)},` +
    `"geometry_rotation_deg":${k.geometry_rotation_deg.toFixed(3)},` +
    `"geometry_quarter_turns":${k.geometry_quarter_turns},` +
    `"geometry_flip_h":${k.geometry_flip_h},"geometry_flip_v":${k.geometry_flip_v}}`;
}

/** 读配方 / 读撤销快照：缺字段、脏值一律按中性补齐，**从不抛**（与 `parseGrade` 同约定）。 */
export function parseGeometry(raw: GeometryParams | null | undefined): GeometryParams {
  if (!raw) return NEUTRAL_GEOMETRY;
  const crop: CropRect = raw.crop;
  if (!crop) return NEUTRAL_GEOMETRY;
  return clampGeometry({
    quarterTurns: finite(raw.quarterTurns, 0),
    rotationDeg: finite(raw.rotationDeg, 0),
    flipH: raw.flipH === true,
    flipV: raw.flipV === true,
    // G1：旧配方里的退化裁切（w=0.000319）在读取这一刻修成 MIN_CROP + 一次性日志。
    crop: normalizeCrop({
      x: finite(crop.x, 0),
      y: finite(crop.y, 0),
      w: finite(crop.w, 1),
      h: finite(crop.h, 1)
    }, true),
    lockGate: raw.lockGate !== false
  });
}

/**
 * 模拟器专用（无 Vulkan ⇒ mock 帧）的几何核：最近邻「先裁后转再镜像」，
 * 逐像素复刻 `pipeline.cpp` node_geometry + `spk_geometry_resample_df.comp`（rotation_deg=0 时是整数对整数，
 * 与引擎逐像素一致）。中性时**原样返回入参 buffer**，所以 A4 的字节对比不受影响。
 * 真机路径不经过它 —— 引擎自己算（报告 §7 有说明）。
 */
export function mockGeometryFrame(buffer: ArrayBuffer, width: number, height: number,
  geom: GeometryParams): MockGeoFrame {
  const g = clampGeometry(geom);
  if (isNeutralGeometry(g) || width <= 0 || height <= 0) {
    return { buffer: buffer, width: width, height: height };
  }
  const keys = toEngineKeys(g);
  const turns = keys.geometry_quarter_turns;
  const cropW = Math.max(1, Math.round(keys.geometry_crop_w * width));
  const cropH = Math.max(1, Math.round(keys.geometry_crop_h * height));
  const outW = turns % 2 === 0 ? cropW : cropH;
  const outH = turns % 2 === 0 ? cropH : cropW;
  const src = new Uint8Array(buffer);
  const out = new Uint8Array(outW * outH * 4);
  // 裁切框中心（源帧像素坐标）与裁切后帧的尺寸，跟引擎的 cx/cy/cw/ch 一致。
  const cx = (keys.geometry_crop_x + keys.geometry_crop_w / 2) * width - 0.5;
  const cy = (keys.geometry_crop_y + keys.geometry_crop_h / 2) * height - 0.5;
  const cw = turns % 2 === 0 ? outW : outH;
  const ch = turns % 2 === 0 ? outH : outW;
  for (let oy = 0; oy < outH; oy++) {
    for (let ox = 0; ox < outW; ox++) {
      let u = ox + 0.5;
      let v = oy + 0.5;
      if (keys.geometry_flip_h) u = outW - u;
      if (keys.geometry_flip_v) v = outH - v;
      if (turns === 1) {
        const t = u;
        u = v;
        v = outW - t;
      } else if (turns === 2) {
        u = outW - u;
        v = outH - v;
      } else if (turns === 3) {
        const t = u;
        u = outH - v;
        v = t;
      }
      const fx = cx + (u - cw / 2);
      const fy = cy + (v - ch / 2);
      let sx = Math.floor(fx);
      let sy = Math.floor(fy);
      if (sx < 0) sx = 0;
      if (sx > width - 1) sx = width - 1;
      if (sy < 0) sy = 0;
      if (sy > height - 1) sy = height - 1;
      const si = (sy * width + sx) * 4;
      const di = (oy * outW + ox) * 4;
      out[di] = src[si];
      out[di + 1] = src[si + 1];
      out[di + 2] = src[si + 2];
      out[di + 3] = src[si + 3];
    }
  }
  return { buffer: out.buffer as ArrayBuffer, width: outW, height: outH };
}

// ---------------------------------------------------------------------------
// v0.42.0 / UX 重构（B）：裁切框 = 图片上可拖动的边框手柄
//
// 与 Android 版 `CropOverlay`（MainActivity.java:4593-4762）同一套数学：
// 4 角 L 形手柄 + 框内拖动 + 30vp 圆形热区；比例卡锁比例（`aspN = aspect * (imageH/imageW)`）。
// 全是纯函数，`engine-ohos/tests/arkts/geometryParams.test.mjs` 直接测（零 @kit 依赖）。
// ---------------------------------------------------------------------------

/** 图片在屏幕上的矩形（vp）。CropOverlay 与照片层共用同一份，避免两套坐标。 */
export interface ImageRect {
  left: number;
  top: number;
  right: number;
  bottom: number;
}

/** 共享矩形的宽（vp）。 */
export function rectW(rect: ImageRect): number {
  return rect.right - rect.left;
}

/** 共享矩形的高（vp）。 */
export function rectH(rect: ImageRect): number {
  return rect.bottom - rect.top;
}

/** 归一化 n → 屏幕 x（Android `px(n)`，MainActivity.java:4607-4612）。 */
export function rectX(rect: ImageRect, n: number): number {
  return rect.left + n * rectW(rect);
}

/** 归一化 n → 屏幕 y。 */
export function rectY(rect: ImageRect, n: number): number {
  return rect.top + n * rectH(rect);
}

/** 裁切框最小边长（归一化）。G1 起与 `MIN_CROP` 统一为 0.05（Android 原为 0.04）。 */
export const CROP_MIN = MIN_CROP;

/** 角手柄的圆形热区半径（vp）。Android 用 `dp(30)`。 */
export const CROP_HIT_VP = 30;

/** 角手柄臂长（vp）：`min(22, 短边 * 0.28)`（Android 同式）。 */
export const CROP_ARM_VP = 22;

/** 拖拽模式：0 无 / 1 框内移动 / 2 TL / 3 TR / 4 BL / 5 BR（与 Android 同序）。 */
export const CROP_DRAG_NONE = 0;
export const CROP_DRAG_MOVE = 1;
export const CROP_DRAG_TL = 2;
export const CROP_DRAG_TR = 3;
export const CROP_DRAG_BL = 4;
export const CROP_DRAG_BR = 5;

/** 比例卡：`aspect` 是**像素**宽高比（0 = 自由 / 原始），`gate` 是同步给引擎的片门 id。 */
export interface CropRatioCard {
  label: string;
  aspect: number;
  gate: string;
}

/**
 * 底部比例卡（用户原话：原始 / 1:1 / 3:2 / 2:3 / 4:3）。
 * `gate` 只用于「应用裁剪」时同步 `overscan_format`（gate + mm）；原始不动当前片门。
 * 片门 id 全部取自 `model/frameParams.ets` 的 `FRAME_FORMATS`（禁止新增）。
 */
export const CROP_RATIO_CARDS: CropRatioCard[] = [
  { label: '原始', aspect: 0, gate: '' },
  { label: '1:1', aspect: 1, gate: '120_6x6' },
  { label: '3:2', aspect: 1.5, gate: '135' },
  { label: '2:3', aspect: 2 / 3, gate: '135' },
  { label: '4:3', aspect: 4 / 3, gate: '120_645' }
];

/** 半格双帧的 37:24（竖幅时自动取 24:37，见 `pairCropAspect`）。 */
export const PAIR_RATIO = 37 / 24;

/**
 * v0.49.0 审查 M2：双帧开启时只允许「整幅 / 37:24」。
 * 引擎会把拼版画布整幅拉伸到片门，自由裁切或别的比例会让两格一起变形。
 */
export const PAIR_CROP_RATIO_CARDS: CropRatioCard[] = [
  { label: '整幅', aspect: 0, gate: '135_half' },
  { label: '37:24', aspect: PAIR_RATIO, gate: '135_half' }
];

export function cropRatioCards(pairActive: boolean): CropRatioCard[] {
  return pairActive ? PAIR_CROP_RATIO_CARDS : CROP_RATIO_CARDS;
}

/** 拼版画布朝向跟随源图：横幅 37:24，竖幅 24:37。 */
export function pairCropAspect(width: number, height: number): number {
  return width >= height ? PAIR_RATIO : 1 / PAIR_RATIO;
}

/**
 * 把裁切框夹到指定像素比例（以原框中心为锚点），再夹回 0…1。
 * 双帧切换时用它把越界/自由裁切收回来，不直接抹成满幅。
 */
export function fitCropToAspect(crop: CropRect, imageW: number, imageH: number,
  aspect: number): CropRect {
  if (aspect <= 0 || imageW <= 0 || imageH <= 0) return clampCrop(crop);
  let w = Math.max(CROP_MIN, crop.w);
  let h = Math.max(CROP_MIN, crop.h);
  const current = (w * imageW) / (h * imageH);
  if (current > aspect) {
    w = (h * aspect * imageH) / imageW;
  } else {
    h = (w * imageW) / (aspect * imageH);
  }
  w = Math.max(CROP_MIN, Math.min(1, w));
  h = Math.max(CROP_MIN, Math.min(1, h));
  const x = Math.max(0, Math.min(1 - w, crop.x + (crop.w - w) / 2));
  const y = Math.max(0, Math.min(1 - h, crop.y + (crop.h - h) / 2));
  return clampCrop({ x: x, y: y, w: w, h: h });
}

/**
 * 命中判定：4 角 30vp 圆形热区 → 框内 → 框外（Android `cornerAt` M:4662）。
 * `wVp` / `hVp` 是图片在屏幕上的实际尺寸（= 共享 imageRect 的宽高）。
 */
export function cropHitMode(x: number, y: number, rect: CropRect, wVp: number, hVp: number,
  tolerance: number = CROP_HIT_VP): number {
  if (wVp <= 0 || hVp <= 0) return CROP_DRAG_NONE;
  const l = rect.x * wVp;
  const t = rect.y * hVp;
  const r = (rect.x + rect.w) * wVp;
  const b = (rect.y + rect.h) * hVp;
  if (Math.sqrt((x - l) * (x - l) + (y - t) * (y - t)) < tolerance) return CROP_DRAG_TL;
  if (Math.sqrt((x - r) * (x - r) + (y - t) * (y - t)) < tolerance) return CROP_DRAG_TR;
  if (Math.sqrt((x - l) * (x - l) + (y - b) * (y - b)) < tolerance) return CROP_DRAG_BL;
  if (Math.sqrt((x - r) * (x - r) + (y - b) * (y - b)) < tolerance) return CROP_DRAG_BR;
  if (x > l && x < r && y > t && y < b) return CROP_DRAG_MOVE;
  return CROP_DRAG_NONE;
}

/**
 * 拖动一帧的结果（逐行对齐 Android `applyDrag` M:4715-4748）。
 * `dxN` / `dyN` 是相对按下点的归一化位移；`aspect` 是像素宽高比（0 = 自由）。
 */
export function applyCropDrag(start: CropRect, mode: number, dxN: number, dyN: number,
  imageW: number, imageH: number, aspect: number): CropRect {
  const min = CROP_MIN;
  const sx = start.x;
  const sy = start.y;
  const sw = start.w;
  const sh = start.h;
  if (mode === CROP_DRAG_MOVE) {
    const nx = Math.max(0, Math.min(1 - sw, sx + dxN));
    const ny = Math.max(0, Math.min(1 - sh, sy + dyN));
    return { x: nx, y: ny, w: sw, h: sh };
  }
  const corner = mode === CROP_DRAG_TL || mode === CROP_DRAG_TR
    || mode === CROP_DRAG_BL || mode === CROP_DRAG_BR;
  if (!corner) return { x: sx, y: sy, w: sw, h: sh };
  const leftSide = mode === CROP_DRAG_TL || mode === CROP_DRAG_BL;
  const topSide = mode === CROP_DRAG_TL || mode === CROP_DRAG_TR;
  // 对角锚点：拖动侧的对角固定不动。
  const ax = leftSide ? sx + sw : sx;
  const ay = topSide ? sy + sh : sy;
  let mx = leftSide ? sx + dxN : sx + sw + dxN;
  let my = topSide ? sy + dyN : sy + sh + dyN;
  mx = Math.max(0, Math.min(1, mx));
  my = Math.max(0, Math.min(1, my));
  let w = Math.abs(mx - ax);
  let h = Math.abs(my - ay);
  if (aspect > 0 && imageW > 0 && imageH > 0) {
    // 锁比例：归一化 w/h 的目标 = aspect * (imageH / imageW)。
    const aspN = aspect * (imageH / imageW);
    if (w / Math.max(1e-5, h) > aspN) {
      h = w / aspN;
    } else {
      w = h * aspN;
    }
  }
  w = Math.max(min, Math.min(1, w));
  h = Math.max(min, Math.min(1, h));
  const nx = Math.max(0, Math.min(1 - w, mx < ax ? ax - w : ax));
  const ny = Math.max(0, Math.min(1 - h, my < ay ? ay - h : ay));
  return { x: nx, y: ny, w: w, h: h };
}

/**
 * 比例卡的居中最大内接窗口（Android `applyCropRatio` M:4364-4394）。
 * `aspect` = 像素宽高比；返回显示帧归一化裁切框。`aspect <= 0` 返回满幅。
 */
export function centeredRatioCrop(imageW: number, imageH: number, aspect: number): CropRect {
  if (aspect <= 0 || imageW <= 0 || imageH <= 0) {
    return { x: 0, y: 0, w: 1, h: 1 };
  }
  const have = imageW / imageH;
  let w = 1;
  let h = 1;
  if (aspect >= have) {
    w = 1;
    h = have / aspect;
  } else {
    w = aspect / have;
    h = 1;
  }
  w = Math.max(CROP_MIN, Math.min(1, w));
  h = Math.max(CROP_MIN, Math.min(1, h));
  return { x: (1 - w) * 0.5, y: (1 - h) * 0.5, w: w, h: h };
}

/**
 * 两段式提交的嵌套合成（Android M:4427-4434）：
 * 已生效几何 `base` × 待应用提案 `pending` → 新的显示帧裁切框。
 */
export function composeCrop(base: CropRect, pending: CropRect): CropRect {
  return clampCrop({
    x: base.x + pending.x * base.w,
    y: base.y + pending.y * base.h,
    w: base.w * pending.w,
    h: base.h * pending.h
  });
}
