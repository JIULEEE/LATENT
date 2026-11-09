/**
 * 做什么：边框（overscan）与日期背印（date imprint）这 19 个 SHOOT 层 key 的取值、量程、
 *         片门画幅表，以及 JSON delta。引擎侧键名逐字对齐
 *         `engine-ohos/upstream/engine/src/core/params.cpp` 的 `kFields[]`（151-190 行）。
 * 依赖谁：无。
 * 被谁用：EditorVM、components/ShootPanel、pages/S6Settings。
 *
 * 两层都只在 SHOOT 层：改任一 key 都要重建负片（冷渲染 ~2.3 s），没有 live 字段。
 * v0.48.0 / Sprint C1-f 起暴露 `date_imprint_placement` / `date_imprint_inset_x` /
 * `date_imprint_inset_y`；v0.49.0 起暴露 `overscan_pair`（135 半格双帧，A 档）；
 * 仍不暴露：`overscan_gate`/`overscan_carrier`/`date_imprint_text_b`/`date_imprint_data_text`。
 * 单位：inset 两条是 mm（引擎 kFields 0…30，UI 只放到 10）。
 */
import type { SliderSpec } from './paramSpec.ts';

export type FrameKey =
  | 'overscan_active'
  | 'overscan_format'
  | 'overscan_pair'
  | 'overscan_holes'
  | 'overscan_leaks'
  | 'overscan_fog'
  | 'overscan_edge_text'
  | 'overscan_frame_number'
  | 'overscan_camera_seed'
  | 'overscan_frame_seed'
  | 'date_imprint_active'
  | 'date_imprint_text'
  | 'date_imprint_style'
  | 'date_imprint_corner'
  | 'date_imprint_ev'
  | 'date_imprint_size'
  // v0.48.0 / Sprint C1-f：背印位置与边距。
  | 'date_imprint_placement'
  | 'date_imprint_inset_x'
  | 'date_imprint_inset_y';

/** 孔色：白孔是印相时代常见的白边框，黑孔是扫描遮罩。 */
export type FrameHoles = 'white' | 'black';
/** `lcd` 是数码日期背印的点阵，`led` 是发光管的粗笔画。 */
export type FrameStyle = 'lcd' | 'led';
/** 背印落在画面哪一角。 */
export type FrameCorner = 'bl' | 'br' | 'tl' | 'tr';
/** 背印落在画面内（frame）还是片边（rebate，需开边框）。 */
export type FramePlacement = 'frame' | 'rebate';

export interface FrameParams {
  overscan_active: boolean;
  overscan_format: string;
  /** 135 半格双帧：同一张照片印两格（18×24 ×2，中间 1 mm 缝）。只在 `135_half` 下合法。 */
  overscan_pair: boolean;
  overscan_holes: FrameHoles;
  overscan_leaks: number;
  overscan_fog: number;
  overscan_edge_text: string;
  overscan_frame_number: number;
  overscan_camera_seed: number;
  overscan_frame_seed: number;
  date_imprint_active: boolean;
  date_imprint_text: string;
  date_imprint_style: FrameStyle;
  date_imprint_corner: FrameCorner;
  date_imprint_ev: number;
  date_imprint_size: number;
  date_imprint_placement: FramePlacement;
  date_imprint_inset_x: number;
  date_imprint_inset_y: number;
}

/** 一片片门：id 必须与引擎 `overscan_format` 的枚举名逐字一致。 */
export interface FrameFormat {
  id: string;
  label: string;
  acrossMm: number;
  alongMm: number;
  /** across / along，与引擎的 `|ratio-1| <= 0.05` 判据同一口径。 */
  ratio: number;
}

/**
 * 十种片门（设计文档 §0）。`135` 是引擎默认，也是 v1 的默认选中项。
 * 竖构图不需要单独一项：引擎按像素尺寸反推，只要 w:h 或 h:w 命中比例即可。
 */
export const FRAME_FORMATS: FrameFormat[] = [
  { id: '135', label: '135 全画幅', acrossMm: 24.3, alongMm: 36.25, ratio: 1.492 },
  { id: '135_half', label: '135 半格', acrossMm: 24, alongMm: 18, ratio: 0.75 },
  { id: '120_645', label: '645', acrossMm: 56, alongMm: 41.5, ratio: 1.349 },
  { id: '120_6x6', label: '6×6', acrossMm: 56, alongMm: 56, ratio: 1.0 },
  { id: '120_6x7', label: '6×7', acrossMm: 56, alongMm: 69.5, ratio: 1.241 },
  { id: '120_6x8', label: '6×8', acrossMm: 56, alongMm: 76, ratio: 1.357 },
  { id: '120_6x9', label: '6×9', acrossMm: 56, alongMm: 84, ratio: 1.5 },
  { id: '135_xpan', label: 'XPAN', acrossMm: 24, alongMm: 65, ratio: 2.708 },
  { id: '120_6x12', label: '6×12', acrossMm: 56, alongMm: 112, ratio: 2.0 },
  { id: '120_6x17', label: '6×17', acrossMm: 56, alongMm: 168, ratio: 3.0 }
];

/** 中性：两层都关，量留在中性值；滑杆双击回到这里。 */
export const NEUTRAL_FRAME: FrameParams = {
  overscan_active: false,
  overscan_format: '135',
  overscan_pair: false,
  overscan_holes: 'white',
  overscan_leaks: 0,
  overscan_fog: 1.0,
  overscan_edge_text: '',
  overscan_frame_number: 0,
  overscan_camera_seed: 1,
  overscan_frame_seed: 1,
  date_imprint_active: false,
  date_imprint_text: '',
  date_imprint_style: 'lcd',
  date_imprint_corner: 'br',
  date_imprint_ev: 3.5,
  date_imprint_size: 1.0,
  date_imprint_placement: 'frame',
  date_imprint_inset_x: 3.0,
  date_imprint_inset_y: 2.4
};

export function frameFormatOf(format: string): FrameFormat {
  for (let i = 0; i < FRAME_FORMATS.length; i++) {
    if (FRAME_FORMATS[i].id === format) return FRAME_FORMATS[i];
  }
  return FRAME_FORMATS[0];
}

/** 片门比例（宽/高）。未知 id 退回 `135`，绝不返回 0（会被当成"不裁"）。 */
export function frameRatioFor(format: string): number {
  return frameFormatOf(format).ratio;
}

export function frameLabelFor(format: string): string {
  return frameFormatOf(format).label;
}

// ---------------------------------------------------------------------------
// 135 半格双帧（pair）：几何真值。引擎侧 `overscan.cpp` 用 37 = 18 + 1 + 18 mm。
// ---------------------------------------------------------------------------

/** 片门横向（across）24 mm。 */
export const PAIR_ACROSS_MM = 24;
/** 整幅沿片方向 37 mm = 18（第一格）+ 1（缝）+ 18（第二格）。 */
export const PAIR_ALONG_MM = 37;
/** 单格沿片方向 18 mm。 */
export const PAIR_GATE_ALONG_MM = 18;
/** 两格之间的缝 1 mm。 */
export const PAIR_GAP_MM = 1;
/** 整幅比例（宽/高，竖送）：24 / 37 ≈ 0.6486。 */
export const PAIR_RATIO = PAIR_ACROSS_MM / PAIR_ALONG_MM;

/**
 * 片门比例（宽/高，引擎 `across/along` 口径）。
 * pair 只在 `135_half` 下成立，其余格式原样返回 —— **不要**改 `frameRatioFor`，
 * 那 4 处单窗调用会跟着一起变。
 */
export function frameGateRatio(format: string, pair: boolean): number {
  if (pair && format === '135_half') return PAIR_RATIO;
  return frameRatioFor(format);
}

export function getFrame(params: FrameParams, key: FrameKey): number | boolean | string {
  switch (key) {
    case 'overscan_active': return params.overscan_active;
    case 'overscan_format': return params.overscan_format;
    case 'overscan_pair': return params.overscan_pair;
    case 'overscan_holes': return params.overscan_holes;
    case 'overscan_leaks': return params.overscan_leaks;
    case 'overscan_fog': return params.overscan_fog;
    case 'overscan_edge_text': return params.overscan_edge_text;
    case 'overscan_frame_number': return params.overscan_frame_number;
    case 'overscan_camera_seed': return params.overscan_camera_seed;
    case 'overscan_frame_seed': return params.overscan_frame_seed;
    case 'date_imprint_active': return params.date_imprint_active;
    case 'date_imprint_text': return params.date_imprint_text;
    case 'date_imprint_style': return params.date_imprint_style;
    case 'date_imprint_corner': return params.date_imprint_corner;
    case 'date_imprint_ev': return params.date_imprint_ev;
    case 'date_imprint_placement': return params.date_imprint_placement;
    case 'date_imprint_inset_x': return params.date_imprint_inset_x;
    case 'date_imprint_inset_y': return params.date_imprint_inset_y;
    default: return params.date_imprint_size;
  }
}

function asHoles(value: string): FrameHoles {
  return value === 'black' ? 'black' : 'white';
}

function asStyle(value: string): FrameStyle {
  return value === 'led' ? 'led' : 'lcd';
}

function asPlacement(value: string): FramePlacement {
  return value === 'rebate' ? 'rebate' : 'frame';
}

function asCorner(value: string): FrameCorner {
  if (value === 'bl') return 'bl';
  if (value === 'tl') return 'tl';
  if (value === 'tr') return 'tr';
  return 'br';
}

function clampNumber(value: number, min: number, max: number): number {
  if (!Number.isFinite(value)) return min;
  if (value < min) return min;
  if (value > max) return max;
  return value;
}

/** 片边字只留英文数字与空格/连字符：引擎那边的字体表只有这几类字形。 */
export function sanitizeEdgeText(text: string): string {
  let out = '';
  for (let i = 0; i < text.length && out.length < 16; i++) {
    const ch = text.charAt(i);
    const code = text.charCodeAt(i);
    const upper = code >= 65 && code <= 90;
    const lower = code >= 97 && code <= 122;
    const digit = code >= 48 && code <= 57;
    if (upper || lower || digit || ch === ' ' || ch === '-') out += ch;
  }
  return out;
}

/** 日期字符串同样只留英文数字与常见分隔符（`-` `/` `.` `:` 空格）。 */
export function sanitizeDateText(text: string): string {
  let out = '';
  for (let i = 0; i < text.length && out.length < 24; i++) {
    const ch = text.charAt(i);
    const code = text.charCodeAt(i);
    const upper = code >= 65 && code <= 90;
    const lower = code >= 97 && code <= 122;
    const digit = code >= 48 && code <= 57;
    const mark = ch === '-' || ch === '/' || ch === '.' || ch === ':' || ch === ' ';
    if (upper || lower || digit || mark) out += ch;
  }
  return out;
}

/**
 * 把一批改动写回一份新对象（UI 只走这里，不直接改 `vm.frame`）。
 * `value` 的静态类型放宽到三合一，取值时按 key 各自的类型收窄。
 */
export function withFrame(params: FrameParams, key: FrameKey, value: number | boolean | string): FrameParams {
  const flag = typeof value === 'boolean' ? value : (typeof value === 'number' ? value > 0 : value.length > 0);
  const num = typeof value === 'number' ? value : (flag ? 1 : 0);
  const text = typeof value === 'string' ? value : '';
  return {
    overscan_active: key === 'overscan_active' ? flag : params.overscan_active,
    overscan_format: key === 'overscan_format' ? text : params.overscan_format,
    // pair 只在 135_half 下合法（引擎 `overscan.cpp` 会整段拒非半格格式）；
    // 换成别的片门时顺手关掉，避免留下一个永远生效不了的 true。
    overscan_pair: key === 'overscan_pair' ? flag
      : (key === 'overscan_format' && text !== '135_half' ? false : params.overscan_pair),
    overscan_holes: key === 'overscan_holes' ? asHoles(text) : params.overscan_holes,
    overscan_leaks: key === 'overscan_leaks' ? clampNumber(num, 0, 4) : params.overscan_leaks,
    overscan_fog: key === 'overscan_fog' ? clampNumber(num, 0, 4) : params.overscan_fog,
    overscan_edge_text: key === 'overscan_edge_text' ? text.slice(0, 16) : params.overscan_edge_text,
    overscan_frame_number: key === 'overscan_frame_number'
      ? Math.round(clampNumber(num, 0, 99)) : params.overscan_frame_number,
    overscan_camera_seed: key === 'overscan_camera_seed'
      ? Math.round(clampNumber(num, 0, 2147483647)) : params.overscan_camera_seed,
    overscan_frame_seed: key === 'overscan_frame_seed'
      ? Math.round(clampNumber(num, 0, 2147483647)) : params.overscan_frame_seed,
    date_imprint_active: key === 'date_imprint_active' ? flag : params.date_imprint_active,
    date_imprint_text: key === 'date_imprint_text' ? text.slice(0, 24) : params.date_imprint_text,
    date_imprint_style: key === 'date_imprint_style' ? asStyle(text) : params.date_imprint_style,
    date_imprint_corner: key === 'date_imprint_corner' ? asCorner(text) : params.date_imprint_corner,
    date_imprint_ev: key === 'date_imprint_ev' ? clampNumber(num, -2, 8) : params.date_imprint_ev,
    date_imprint_size: key === 'date_imprint_size' ? clampNumber(num, 0.4, 3.0) : params.date_imprint_size,
    date_imprint_placement:
      key === 'date_imprint_placement' ? asPlacement(text) : params.date_imprint_placement,
    date_imprint_inset_x: key === 'date_imprint_inset_x'
      ? clampNumber(num, 0, 30) : params.date_imprint_inset_x,
    date_imprint_inset_y: key === 'date_imprint_inset_y'
      ? clampNumber(num, 0, 30) : params.date_imprint_inset_y
  };
}

/** 旧配方没有这 19 个键（v0.7.0 之前落盘的 recipe.json）：逐字段用中性值补齐。 */
export function normalizeFrame(raw: FrameParams): FrameParams {
  const base = NEUTRAL_FRAME;
  return {
    overscan_active: raw.overscan_active ?? base.overscan_active,
    overscan_format: raw.overscan_format ?? base.overscan_format,
    overscan_pair: (raw.overscan_format ?? base.overscan_format) === '135_half'
      ? (raw.overscan_pair ?? base.overscan_pair) : false,
    overscan_holes: asHoles(raw.overscan_holes ?? base.overscan_holes),
    overscan_leaks: clampNumber(raw.overscan_leaks ?? base.overscan_leaks, 0, 4),
    overscan_fog: clampNumber(raw.overscan_fog ?? base.overscan_fog, 0, 4),
    overscan_edge_text: raw.overscan_edge_text ?? base.overscan_edge_text,
    overscan_frame_number: clampNumber(raw.overscan_frame_number ?? base.overscan_frame_number, 0, 99),
    overscan_camera_seed: clampNumber(raw.overscan_camera_seed ?? base.overscan_camera_seed, 0, 2147483647),
    overscan_frame_seed: clampNumber(raw.overscan_frame_seed ?? base.overscan_frame_seed, 0, 2147483647),
    date_imprint_active: raw.date_imprint_active ?? base.date_imprint_active,
    date_imprint_text: raw.date_imprint_text ?? base.date_imprint_text,
    date_imprint_style: asStyle(raw.date_imprint_style ?? base.date_imprint_style),
    date_imprint_corner: asCorner(raw.date_imprint_corner ?? base.date_imprint_corner),
    date_imprint_ev: clampNumber(raw.date_imprint_ev ?? base.date_imprint_ev, -2, 8),
    date_imprint_size: clampNumber(raw.date_imprint_size ?? base.date_imprint_size, 0.4, 3.0),
    date_imprint_placement:
      asPlacement(raw.date_imprint_placement ?? base.date_imprint_placement),
    date_imprint_inset_x: clampNumber(raw.date_imprint_inset_x ?? base.date_imprint_inset_x, 0, 30),
    date_imprint_inset_y: clampNumber(raw.date_imprint_inset_y ?? base.date_imprint_inset_y, 0, 30)
  };
}

export function sameFrame(a: FrameParams, b: FrameParams): boolean {
  return a.overscan_active === b.overscan_active &&
    a.overscan_format === b.overscan_format &&
    a.overscan_pair === b.overscan_pair &&
    a.overscan_holes === b.overscan_holes &&
    Math.abs(a.overscan_leaks - b.overscan_leaks) < 1e-6 &&
    Math.abs(a.overscan_fog - b.overscan_fog) < 1e-6 &&
    a.overscan_edge_text === b.overscan_edge_text &&
    a.overscan_frame_number === b.overscan_frame_number &&
    a.overscan_camera_seed === b.overscan_camera_seed &&
    a.overscan_frame_seed === b.overscan_frame_seed &&
    a.date_imprint_active === b.date_imprint_active &&
    a.date_imprint_text === b.date_imprint_text &&
    a.date_imprint_style === b.date_imprint_style &&
    a.date_imprint_corner === b.date_imprint_corner &&
    Math.abs(a.date_imprint_ev - b.date_imprint_ev) < 1e-6 &&
    Math.abs(a.date_imprint_size - b.date_imprint_size) < 1e-6 &&
    a.date_imprint_placement === b.date_imprint_placement &&
    Math.abs(a.date_imprint_inset_x - b.date_imprint_inset_x) < 1e-6 &&
    Math.abs(a.date_imprint_inset_y - b.date_imprint_inset_y) < 1e-6;
}

function quote(text: string): string {
  let out = '';
  for (let i = 0; i < text.length; i++) {
    const ch = text.charAt(i);
    if (ch === '"' || ch === '\\') {
      out += '\\';
      out += ch;
    } else if (text.charCodeAt(i) < 0x20) {
      out += ' ';
    } else {
      out += ch;
    }
  }
  return `"${out}"`;
}

/** 只发变化过的 key：80 ms 防抖把连续动多个控件合并成一次 delta。 */
export function frameDelta(next: FrameParams, prev: FrameParams): string {
  const parts: string[] = [];
  if (next.overscan_active !== prev.overscan_active) {
    parts.push(`"overscan_active":${next.overscan_active}`);
  }
  if (next.overscan_format !== prev.overscan_format) {
    parts.push(`"overscan_format":${quote(next.overscan_format)}`);
  }
  if (next.overscan_pair !== prev.overscan_pair) {
    parts.push(`"overscan_pair":${next.overscan_pair}`);
  }
  if (next.overscan_holes !== prev.overscan_holes) {
    parts.push(`"overscan_holes":${quote(next.overscan_holes)}`);
  }
  if (Math.abs(next.overscan_leaks - prev.overscan_leaks) > 1e-6) {
    parts.push(`"overscan_leaks":${next.overscan_leaks.toFixed(4)}`);
  }
  if (Math.abs(next.overscan_fog - prev.overscan_fog) > 1e-6) {
    parts.push(`"overscan_fog":${next.overscan_fog.toFixed(4)}`);
  }
  if (next.overscan_edge_text !== prev.overscan_edge_text) {
    parts.push(`"overscan_edge_text":${quote(next.overscan_edge_text)}`);
  }
  if (next.overscan_frame_number !== prev.overscan_frame_number) {
    parts.push(`"overscan_frame_number":${next.overscan_frame_number}`);
  }
  if (next.overscan_camera_seed !== prev.overscan_camera_seed) {
    parts.push(`"overscan_camera_seed":${next.overscan_camera_seed}`);
  }
  if (next.overscan_frame_seed !== prev.overscan_frame_seed) {
    parts.push(`"overscan_frame_seed":${next.overscan_frame_seed}`);
  }
  if (next.date_imprint_active !== prev.date_imprint_active) {
    parts.push(`"date_imprint_active":${next.date_imprint_active}`);
  }
  if (next.date_imprint_text !== prev.date_imprint_text) {
    parts.push(`"date_imprint_text":${quote(next.date_imprint_text)}`);
  }
  if (next.date_imprint_style !== prev.date_imprint_style) {
    parts.push(`"date_imprint_style":${quote(next.date_imprint_style)}`);
  }
  if (next.date_imprint_corner !== prev.date_imprint_corner) {
    parts.push(`"date_imprint_corner":${quote(next.date_imprint_corner)}`);
  }
  if (Math.abs(next.date_imprint_ev - prev.date_imprint_ev) > 1e-6) {
    parts.push(`"date_imprint_ev":${next.date_imprint_ev.toFixed(4)}`);
  }
  if (Math.abs(next.date_imprint_size - prev.date_imprint_size) > 1e-6) {
    parts.push(`"date_imprint_size":${next.date_imprint_size.toFixed(4)}`);
  }
  if (next.date_imprint_placement !== prev.date_imprint_placement) {
    parts.push(`"date_imprint_placement":${quote(next.date_imprint_placement)}`);
  }
  if (Math.abs(next.date_imprint_inset_x - prev.date_imprint_inset_x) > 1e-6) {
    parts.push(`"date_imprint_inset_x":${next.date_imprint_inset_x.toFixed(4)}`);
  }
  if (Math.abs(next.date_imprint_inset_y - prev.date_imprint_inset_y) > 1e-6) {
    parts.push(`"date_imprint_inset_y":${next.date_imprint_inset_y.toFixed(4)}`);
  }
  return `{${parts.join(',')}}`;
}

/** 全量十九键：新会话的负片参数是引擎默认值，打开后必须整份写一遍。 */
export function frameJson(params: FrameParams): string {
  return `{"overscan_active":${params.overscan_active},` +
    `"overscan_format":${quote(params.overscan_format)},` +
    `"overscan_pair":${params.overscan_pair},` +
    `"overscan_holes":${quote(params.overscan_holes)},` +
    `"overscan_leaks":${params.overscan_leaks.toFixed(4)},` +
    `"overscan_fog":${params.overscan_fog.toFixed(4)},` +
    `"overscan_edge_text":${quote(params.overscan_edge_text)},` +
    `"overscan_frame_number":${params.overscan_frame_number},` +
    `"overscan_camera_seed":${params.overscan_camera_seed},` +
    `"overscan_frame_seed":${params.overscan_frame_seed},` +
    `"date_imprint_active":${params.date_imprint_active},` +
    `"date_imprint_text":${quote(params.date_imprint_text)},` +
    `"date_imprint_style":${quote(params.date_imprint_style)},` +
    `"date_imprint_corner":${quote(params.date_imprint_corner)},` +
    `"date_imprint_ev":${params.date_imprint_ev.toFixed(4)},` +
    `"date_imprint_size":${params.date_imprint_size.toFixed(4)},` +
    `"date_imprint_placement":${quote(params.date_imprint_placement)},` +
    `"date_imprint_inset_x":${params.date_imprint_inset_x.toFixed(4)},` +
    `"date_imprint_inset_y":${params.date_imprint_inset_y.toFixed(4)}}`;
}

/** 背印边距两条滑杆（v0.48.0）：引擎 0…30 mm，UI 只放到 10 mm。 */
export interface FrameParamSpec extends SliderSpec {
  key: FrameKey;
}

export const FRAME_SPECS: FrameParamSpec[] = [
  {
    key: 'date_imprint_inset_x',
    label: '水平边距',
    unit: ' mm',
    min: 0,
    max: 10,
    step: 0.1,
    majorStep: 1,
    decimals: 1,
    scale: 1
  },
  {
    key: 'date_imprint_inset_y',
    label: '垂直边距',
    unit: ' mm',
    min: 0,
    max: 10,
    step: 0.1,
    majorStep: 1,
    decimals: 1,
    scale: 1
  }
];

export function frameSpecOf(key: FrameKey): FrameParamSpec {
  for (let i = 0; i < FRAME_SPECS.length; i++) {
    if (FRAME_SPECS[i].key === key) return FRAME_SPECS[i];
  }
  return FRAME_SPECS[0];
}

export function frameNeutralUiOf(spec: FrameParamSpec): number {
  const value = getFrame(NEUTRAL_FRAME, spec.key);
  return (typeof value === 'number' ? value : 0) * spec.scale;
}
