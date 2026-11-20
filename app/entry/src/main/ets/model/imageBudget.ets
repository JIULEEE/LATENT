/**
 * 做什么：导入前的内存预算预告（G4）与「按原始尺寸导入」的硬边界（G5）。
 *        纯函数，无 @kit import，可在 Node 上直接跑单测（`engine-ohos/tests/arkts/imageBudget.test.mjs`）。
 * 依赖谁：model/cropMath（按面积预算缩图，取偶规则与导入路径一致）。
 * 被谁用：services/imageService（openPixelBudget / 设置持久化）、pages/S1Home（导入前弹窗）、
 *         pages/S6Settings（三档上限）。
 *
 * 系数来源（全部是仓内实测，不是拍脑袋）：
 * - 非边框帧工作集（`设计文档` §R2，真机 `spk_memory_report`）：
 *   12 MP = 1,056,000,036 B（1007 MiB）、24 MP = 2,016,000,192 B（1923 MiB）。
 *   两点连线 → 每 MP 76.33 MiB、固定 91 MiB；12/24 MP 都正好落在 0% 误差。
 * - 45 MP 分带（M7，`设计文档` §S4）：strip 1024 峰值池 2622 MiB。
 *   24→45 MP 用另一条斜率（每 MP 33.3 MiB、固定 1123.8 MiB），因为 45 MP 走分带执行器，
 *   峰值不再随像素线性增长。两段在 24 MP 处连续。
 * - 边框（`services/imageService.ets` 的 BORDER_PIXELS 注释）：12 MP 边框样本
 *   4000×2681（画布 4182×3862）总内存 1421 MB（1355 MiB）；45 MP 边框分带峰值池 2622 MiB。
 *   两点连线 → 每 MP 38.4 MiB、固定 894 MiB。
 * - 16bit / RAW：native 侧额外留一份 0..1 线性 float 缓冲（144–288 MB @ 12–24 MP，
 *   见 `imageService` 的 preparedLive 注释）≈ 12 MiB/MP，所以 16bit 在 8bit 预算上加 12×MP。
 *
 * 这些数字是「预算」不是承诺：宿主与真机、边框/非边框、8/16bit 都各有差异，
 * 弹窗文案写「预计」而不是「一定」。
 */
import { fitPixelBudgetSize } from './cropMath';

/** 引擎单帧上限（native 侧实测，见 G4/G5 差距清单）。 */
export const ENGINE_MAX_WIDTH = 14204;
export const ENGINE_MAX_HEIGHT = 10652;
/** 引擎单帧像素上限：45.4 MP（超过一律拦下，避免 DEVICE_LOST）。 */
export const ENGINE_MAX_PIXELS = 45_400_000;

/** 三档导入上限的像素值：与设置页「省内存 / 标准 / 按原始尺寸」一一对应。 */
export const IMPORT_LIMIT_MEMORY = 12_000_000;
export const IMPORT_LIMIT_STANDARD = 24_000_000;
export const IMPORT_LIMIT_ORIGINAL = ENGINE_MAX_PIXELS;

/**
 * G4 的「按 75% 导入」：按长边 × 0.75 等比缩（面积 = 56.25%），两边取偶。
 * 75% 是用户可感知的「略降一档」而不是半尺寸；解码时通过 Image Kit 的
 * `desiredSize`（sourceSize）直接产出小图，避免先解全尺寸再缩的内存峰值。
 */
export const IMPORT_RETRY_SCALE = 0.75;

export type ImportLimit = 'memory' | 'standard' | 'original';

/** 把任意持久化值收敛成三档之一；未知值按标准档（历史默认是 24 MP）。 */
export function normalizeImportLimit(value: string | undefined): ImportLimit {
  if (value === 'memory') return 'memory';
  if (value === 'original') return 'original';
  return 'standard';
}

/** 三档 → 像素预算。 */
export function importLimitPixels(limit: ImportLimit): number {
  if (limit === 'memory') return IMPORT_LIMIT_MEMORY;
  if (limit === 'original') return IMPORT_LIMIT_ORIGINAL;
  return IMPORT_LIMIT_STANDARD;
}

export function importLimitLabel(limit: ImportLimit): string {
  if (limit === 'memory') return '省内存 12MP';
  if (limit === 'original') return '按原始尺寸';
  return '标准 24MP';
}

/** 设备内存门槛：峰值超过 RAM 的 35% 就先问用户。读不到 RAM 时按 4096 MB 兜底。 */
export const RAM_FALLBACK_MB = 4096;
export const RAM_BUDGET_RATIO = 0.35;

export function ramThresholdMiB(ramMb: number = RAM_FALLBACK_MB): number {
  const safe = ramMb > 0 ? ramMb : RAM_FALLBACK_MB;
  return safe * RAM_BUDGET_RATIO;
}

/**
 * 非边框帧的峰值内存（MiB）。
 * 24 MP 以下与 24 MP 以上用两条斜率：45 MP 走分带，峰值不随像素线性涨。
 */
function nonBorderPeakMiB(pixels: number): number {
  const mp = pixels / 1_000_000;
  if (pixels <= IMPORT_LIMIT_STANDARD) {
    return 91 + 76.33 * mp;
  }
  return 1123.8 + 33.3 * mp;
}

/** 边框（overscan）会话的峰值内存（MiB）：12 MP 1421 MB 与 45 MP 2622 MiB 两点连线。 */
function borderPeakMiB(pixels: number): number {
  const mp = pixels / 1_000_000;
  // 两个实测点之间连线可能在 24 MP 附近低于非边框（那一段没有边框实测），
  // 但边框只会多一块画布，峰值不可能比非边框低 —— 取 max 兜底，保持单调。
  return Math.max(nonBorderPeakMiB(pixels), 894 + 38.4 * mp);
}

/** 16bit / RAW 的 native 线性缓冲增量：≈12 MiB/MP（144–288 MB @ 12–24 MP）。 */
export const LINEAR_BUFFER_MIB_PER_MP = 12;

/**
 * 峰值内存估算（MiB）。`bits >= 16` 表示走 RAW / 16bit 线性路径，额外加 native 缓冲。
 */
export function estimatePeakMiB(width: number, height: number, border: boolean = false,
  bits: number = 8): number {
  const pixels = Math.max(0, width) * Math.max(0, height);
  if (pixels <= 0) return 0;
  let peak = border ? borderPeakMiB(pixels) : nonBorderPeakMiB(pixels);
  if (bits >= 16) peak += LINEAR_BUFFER_MIB_PER_MP * (pixels / 1_000_000);
  return Math.round(peak);
}

/** 冷渲染耗时估算（秒）：非边框 1.05 s/MP（真机 12 MP full 档 12.63 s），边框再加 50%。 */
export function estimateSeconds(width: number, height: number, border: boolean = false): number {
  const mp = Math.max(0, width * height) / 1_000_000;
  const perMp = border ? 1.58 : 1.05;
  return Math.round(mp * perMp * 10) / 10;
}

export interface BudgetOptions {
  border?: boolean;
  /** 8 或 16（RAW / 16bit 线性）。 */
  bits?: number;
  /** 当前设置档位换算出的像素上限。 */
  limitPixels?: number;
}

export interface BudgetSize {
  width: number;
  height: number;
}

export interface BudgetPlan {
  /** 源图尺寸。 */
  width: number;
  height: number;
  /** 实际开会话的尺寸（被预算缩过时是缩放后尺寸）。 */
  sessionWidth: number;
  sessionHeight: number;
  sessionPixels: number;
  estPeakMiB: number;
  estSeconds: number;
  /** 非空 = 这张会被等比缩小到该尺寸（两边已取偶）。 */
  scaledTo?: BudgetSize;
  /** 超过引擎硬上限（14204 / 10652 / 45.4 MP），必须拦下。 */
  exceededEngine: boolean;
  /** 超硬上限时建议的半尺寸（取偶）；否则 null。 */
  suggestedHalf: BudgetSize | null;
  /** 一句人话，直接可进弹窗/toast。 */
  reason: string;
}

function evenUp(n: number): number {
  const v = Math.ceil(n);
  return v <= 2 ? 2 : (v % 2 === 0 ? v : v + 1);
}

/** ArkTS 禁止内联对象字面量当类型，也要求字面量有显式接口，统一从这里构造。 */
function sizeOf(width: number, height: number): BudgetSize {
  return { width: width, height: height };
}

/**
 * 「按 75% 导入」的目标尺寸（长边 × 0.75，两边取偶、最小 2）。
 * 与 `fitPixelBudgetSize` 一样只缩不放：调用方只在预算超限时使用。
 */
export function retry75Size(width: number, height: number): BudgetSize {
  return sizeOf(evenUp(Math.max(0, width) * IMPORT_RETRY_SCALE),
    evenUp(Math.max(0, height) * IMPORT_RETRY_SCALE));
}

/** 向下取偶：只缩不放，最小 2；奇数边会让引擎分块/对齐走慢路径。 */
function evenFloor(n: number): number {
  const v = Math.floor(n);
  return v <= 2 ? 2 : (v % 2 === 0 ? v : v - 1);
}

/**
 * 把尺寸夹到引擎单帧硬上限内（宽 / 高 / 像素三条同时满足），保持原宽高比，只缩不放。
 *
 * 为什么需要它：`fitPixelBudgetSize` 的两边都向上 `evenUp`，按 45.4 MP 预算缩
 * 12000×9000 → 9000×6750 时会得到 7780×5836 = 45,404,080，比
 * `ENGINE_MAX_PIXELS`（45,400,000）多 4,080 像素，尺寸看着合规、实际仍被引擎拦下。
 * 这里把长边按 2 px 步长往下退、短边按原比例同步取偶，直到三条上限全过为止。
 * 已在上限内时原样返回（no-op，不取偶、不放大）。
 */
export function clampToEngineSize(width: number, height: number): BudgetSize {
  const w0 = Math.floor(width);
  const h0 = Math.floor(height);
  if (!Number.isFinite(w0) || !Number.isFinite(h0) || w0 <= 0 || h0 <= 0) {
    // 尺寸无效不是真实图片：给最小合法偶数，调用方仍会按像素上限拦（与 evenUp 的下限一致）。
    return sizeOf(2, 2);
  }
  let w = w0;
  let h = h0;
  while (w > ENGINE_MAX_WIDTH || h > ENGINE_MAX_HEIGHT || w * h > ENGINE_MAX_PIXELS) {
    if (w >= h) {
      // 长边是宽：宽减 2，高按原始比例同步取偶。
      if (w <= 2) return sizeOf(2, 2);
      w -= 2;
      h = evenFloor((w * h0) / w0);
    } else {
      // 长边是高：高减 2，宽按原始比例同步取偶。
      if (h <= 2) return sizeOf(2, 2);
      h -= 2;
      w = evenFloor((h * w0) / h0);
    }
  }
  return sizeOf(w, h);
}

/**
 * 导入预算计划：源尺寸 + 开关 → 会话尺寸、峰值内存、耗时、是否超引擎上限。
 *
 * 超引擎上限时不做任何猜测性缩放，只给半尺寸建议（`suggestedHalf`）；
 * 是否按建议缩由用户在导入前决定（任务 G4 的「缩小导入」）。
 */
export function planImport(width: number, height: number, options: BudgetOptions = {}): BudgetPlan {
  const border = options.border === true;
  const bits = options.bits ?? 8;
  const limitPixels = options.limitPixels ?? IMPORT_LIMIT_STANDARD;
  const pixels = Math.max(0, width) * Math.max(0, height);
  const exceeded = width > ENGINE_MAX_WIDTH || height > ENGINE_MAX_HEIGHT ||
    pixels > ENGINE_MAX_PIXELS;
  const suggestedHalf: BudgetSize | null = exceeded
    ? sizeOf(evenUp(width / 2), evenUp(height / 2))
    : null;
  if (pixels <= 0) {
    return {
      width: width, height: height,
      sessionWidth: 0, sessionHeight: 0, sessionPixels: 0,
      estPeakMiB: 0, estSeconds: 0,
      exceededEngine: true, suggestedHalf: suggestedHalf,
      reason: '尺寸无效，无法导入'
    };
  }
  const scaled = fitPixelBudgetSize(width, height, limitPixels);
  const sessionWidth = scaled === null ? width : scaled.width;
  const sessionHeight = scaled === null ? height : scaled.height;
  const sessionPixels = sessionWidth * sessionHeight;
  const estPeakMiB = estimatePeakMiB(sessionWidth, sessionHeight, border, bits);
  const estSeconds = estimateSeconds(sessionWidth, sessionHeight, border);
  let reason = '';
  if (exceeded) {
    const half = suggestedHalf === null ? '' :
      `，建议先缩到 ${suggestedHalf.width}×${suggestedHalf.height}`;
    reason = `${width}×${height} 超过引擎单帧上限（${ENGINE_MAX_WIDTH}×${ENGINE_MAX_HEIGHT} / ` +
      `45.4 MP）${half}`;
  } else if (scaled !== null) {
    reason = `${width}×${height} 超出当前导入上限，将缩到 ${sessionWidth}×${sessionHeight}`;
  } else {
    reason = `${sessionWidth}×${sessionHeight}，在导入上限内`;
  }
  return {
    width: width,
    height: height,
    sessionWidth: sessionWidth,
    sessionHeight: sessionHeight,
    sessionPixels: sessionPixels,
    estPeakMiB: estPeakMiB,
    estSeconds: estSeconds,
    scaledTo: scaled === null ? undefined : sizeOf(scaled.width, scaled.height),
    exceededEngine: exceeded,
    suggestedHalf: suggestedHalf,
    reason: reason
  };
}

// ---------------------------------------------------------------------------
// v0.55.0 首页导入修复：设备内存换算 / 多选降档 / 「一张都没导入」的文案分支 / 档位回填。
// 全部是纯函数（本文件不许有 @kit import），单测见 imageBudget.test.mjs §6–§9。
// ---------------------------------------------------------------------------

/** preferences 库名与键名：`imageService` 与 `EntryAbility` 冷启动回填共用这一份，不许各写各的。 */
export const IMPORT_PREFS_STORE = 'latent_import';
export const IMPORT_LIMIT_PREF_KEY = 'import_limit';

/** 低于这个数的「设备内存」一律当读数异常（没有 512 MB 以下还能装本应用的设备）。 */
export const RAM_MIN_PLAUSIBLE_MB = 512;

/**
 * `/proc/meminfo` 的 MemTotal（KB）→ MB。读数异常（非有限数 / 小于 512 MB）回落保守值 4096。
 * 注意 MemTotal 比标称值小（12 GB 机型约 11.2 GB）：门槛按真实可用值算，不往上凑整。
 */
export function ramMbFromKb(totalKb: number): number {
  if (!Number.isFinite(totalKb) || totalKb <= 0) return RAM_FALLBACK_MB;
  const mb = Math.round(totalKb / 1024);
  return mb < RAM_MIN_PLAUSIBLE_MB ? RAM_FALLBACK_MB : mb;
}

/** 预计峰值是否越过本机门槛（RAM × 35%）。 */
export function overRamBudget(estPeakMiB: number, ramMb: number): boolean {
  return estPeakMiB > ramThresholdMiB(ramMb);
}

/** 多选 / 多张分享的预算结论：`capped` = 这张真的会因为内存被压小（必须告知用户）。 */
export interface MultiBudget {
  pixels: number;
  capped: boolean;
}

function multiBudgetOf(pixels: number, capped: boolean): MultiBudget {
  return { pixels: pixels, capped: capped };
}

/**
 * 多选时不逐张弹窗：只有**真实设备内存**下预计峰值越线才压到 12 MP。
 * 源图本来就不超过 12 MP、或当前档位已经是 12 MP 时，压不压都一样 → `capped=false`，不提示。
 */
export function multiImportBudget(width: number, height: number, limitPixels: number,
  ramMb: number): MultiBudget {
  const plan = planImport(width, height, { border: false, bits: 8, limitPixels: limitPixels });
  if (plan.exceededEngine || !overRamBudget(plan.estPeakMiB, ramMb)) {
    return multiBudgetOf(limitPixels, false);
  }
  const pixels = Math.min(limitPixels, IMPORT_LIMIT_MEMORY);
  const capped = pixels < limitPixels && width * height > pixels;
  return multiBudgetOf(pixels, capped);
}

/** 被内存降档的提示尾注；0 张时为空串。 */
export function ramCapNote(count: number): string {
  if (count <= 0) return '';
  return `${count} 张因本机内存不足已缩到 12 MP`;
}

/** 「一张都没导入」时该说哪句话。用户自己点的取消排第一：那不是失败。 */
export type ImportEmptyKind = 'cancelled' | 'readFailed' | 'notImage' | 'failNote' | 'budget' | 'unreadable';

export function importEmptyKind(cancelled: boolean, readFailed: number, notImage: number,
  failNoteLength: number, budgetRejected: number): ImportEmptyKind {
  if (cancelled) return 'cancelled';
  if (readFailed > 0) return 'readFailed';
  if (notImage > 0) return 'notImage';
  if (failNoteLength > 0) return 'failNote';
  if (budgetRejected > 0) return 'budget';
  return 'unreadable';
}

/**
 * 持久化值 → 档位。新键有值就用新键；没有时按老布尔键迁移
 * （老用户关过「保留原图」→ memory，否则 standard）。
 */
export function resolveImportLimit(stored: string, legacyOriginal: boolean): ImportLimit {
  if (stored !== '') return normalizeImportLimit(stored);
  return legacyOriginal === false ? 'memory' : 'standard';
}
