/**
 * 做什么：局部调整（LOCAL 层）的取值 / 规格 / 归一化 / set_params delta。
 * 依赖谁：model/paramSpec（滑杆窄契约）。
 * 被谁用：EditorVM、pages/S2Editor、services/projectStore、model/preset。
 *
 * 引擎键（`engine/src/core/params.cpp` 的 `kFields[]`，逐字）：
 * `local_adjust_active` / `local_mask_shape` / `local_mask_center_x` /
 * `local_mask_center_y` / `local_mask_angle` / `local_mask_length` /
 * `local_mask_feather` / `local_adjust_ev` / `local_adjust_temp` / `local_adjust_sat`。
 *
 * 零开销约定：关闭时 `localDelta()` 只有「刚关掉」那一次发
 * `{"local_adjust_active":false}`；从未开启时返回 `'{}'`，完整会话 JSON 也返回 `'{}'`，
 * 所以中性状态一个 LOCAL 键都不会进 `set_params`（与几何层同一约定）。
 */
import type { SliderSpec } from './paramSpec.ts';

/**
 * 形状：0 = 线性渐变（沿角度方向），2 = 圆形渐变（中心 + 半径 + 羽化）。
 * ★ 引擎 `local_mask_shape` 的契约见 `spk_local_mask_apply.comp:49-74`：0/1 走线性、2 走径向；
 *   旧版本曾把 1 当径向，`normalizeLocalAdjust` 会把旧配方里的 1 迁到 2（引擎里 1 已是线性）。
 */
export const LOCAL_SHAPE_LINEAR = 0;
export const LOCAL_SHAPE_RADIAL = 2;
export const LOCAL_SHAPE_LABELS: string[] = ['线性渐变', '圆形渐变'];

export type LocalAdjustKey =
  | 'active'
  | 'shape'
  | 'centerX'
  | 'centerY'
  | 'angle'
  | 'length'
  | 'feather'
  | 'ev'
  | 'temp'
  | 'sat';

/** 有滑杆的六个参数（形状与启用是开关/互斥 chip）。 */
export type LocalAdjustSliderKey =
  | 'centerX'
  | 'centerY'
  | 'angle'
  | 'length'
  | 'feather'
  | 'ev'
  | 'temp'
  | 'sat';

export interface LocalAdjustParams {
  active: boolean;
  shape: number;
  centerX: number;
  centerY: number;
  /** 度，−180…180；圆形渐变不用。 */
  angle: number;
  /** 线性渐变 = 半长；圆形渐变 = 半径（0…1，相对长边归一化）。 */
  length: number;
  feather: number;
  ev: number;
  /** 局部色温：−1 冷 … +1 暖（满权重时红/蓝各 ±0.2 档），0 = 不动。 */
  temp: number;
  /** 局部饱和：−1 去色 … +1 加倍，0 = 不动。 */
  sat: number;
}

export interface LocalAdjustSpec extends SliderSpec {
  key: LocalAdjustSliderKey;
}

export const NEUTRAL_LOCAL_ADJUST: LocalAdjustParams = {
  active: false,
  shape: LOCAL_SHAPE_LINEAR,
  centerX: 0.5,
  centerY: 0.5,
  angle: 0,
  length: 0.5,
  feather: 0.3,
  ev: 0,
  temp: 0,
  sat: 0
};

/** UI 单位 = 引擎单位（0…1 直接用，读数靠 `localValueText` 转百分比）。 */
export const LOCAL_SLIDER_SPECS: LocalAdjustSpec[] = [
  {
    key: 'ev', label: '局部曝光', unit: 'EV', min: -3, max: 3, step: 0.05,
    majorStep: 0.5, decimals: 2, scale: 1
  },
  {
    key: 'temp', label: '局部色温', unit: '', min: -1, max: 1, step: 0.01,
    majorStep: 0.25, decimals: 2, scale: 1
  },
  {
    key: 'sat', label: '局部饱和', unit: '', min: -1, max: 1, step: 0.01,
    majorStep: 0.25, decimals: 2, scale: 1
  },
  {
    key: 'centerX', label: '中心 X', unit: '', min: 0, max: 1, step: 0.01,
    majorStep: 0.1, decimals: 2, scale: 1
  },
  {
    key: 'centerY', label: '中心 Y', unit: '', min: 0, max: 1, step: 0.01,
    majorStep: 0.1, decimals: 2, scale: 1
  },
  {
    key: 'angle', label: '角度', unit: '°', min: -180, max: 180, step: 1,
    majorStep: 30, decimals: 0, scale: 1
  },
  {
    key: 'length', label: '范围', unit: '', min: 0.02, max: 1, step: 0.01,
    majorStep: 0.1, decimals: 2, scale: 1
  },
  {
    key: 'feather', label: '羽化', unit: '', min: 0, max: 1, step: 0.01,
    majorStep: 0.1, decimals: 2, scale: 1
  }
];

/** 圆形渐变只用中心 + 半径 + 羽化，角度滑杆置灰；线性渐变才可调。 */
export function localAngleEnabled(shape: number): boolean {
  return shape !== LOCAL_SHAPE_RADIAL;
}

export function localSpecOf(key: LocalAdjustSliderKey): LocalAdjustSpec {
  for (let i = 0; i < LOCAL_SLIDER_SPECS.length; i++) {
    if (LOCAL_SLIDER_SPECS[i].key === key) return LOCAL_SLIDER_SPECS[i];
  }
  return LOCAL_SLIDER_SPECS[0];
}

function isNum(value: number): boolean {
  return typeof value === 'number' && Number.isFinite(value);
}

function clamp(value: number, min: number, max: number): number {
  if (!isNum(value)) return min;
  return Math.min(max, Math.max(min, value));
}

/** FR-30 的有符号轴：缺字段不能回 min（那是最强的冷/去色），必须回 0 = 不动。 */
function signed1(value: number): number {
  if (!isNum(value)) return 0;
  return Math.min(1, Math.max(-1, value));
}

/** 读数：百分比 / 角度 / `+1.00 EV`（行模式 PrintSlider 的 valueText）。 */
export function localValueText(key: LocalAdjustSliderKey, value: number): string {
  if (key === 'ev') {
    return `${value >= 0 ? '+' : ''}${value.toFixed(2)} EV`;
  }
  // 色温 / 饱和是有符号量：读数要能看出方向，0 也写出来（「+0%」比空着清楚）。
  if (key === 'temp' || key === 'sat') {
    return `${value >= 0 ? '+' : ''}${(value * 100).toFixed(0)}%`;
  }
  if (key === 'angle') return `${value.toFixed(0)}°`;
  return `${(value * 100).toFixed(0)}%`;
}

/** 缺字段 / 脏数据一律回默认，且不抛（老工程/老配方读取侧调用）。 */
export function normalizeLocalAdjust(raw: LocalAdjustParams | null | undefined): LocalAdjustParams {
  if (raw === null || raw === undefined) return {
    active: false,
    shape: LOCAL_SHAPE_LINEAR,
    centerX: 0.5,
    centerY: 0.5,
    angle: 0,
    length: 0.5,
    feather: 0.3,
    ev: 0,
    temp: 0,
    sat: 0
  };
  // 旧配方把 1 写成径向；引擎新契约里 1 是线性，所以读回时统一迁成 2。
  const shape = (raw.shape === LOCAL_SHAPE_RADIAL || raw.shape === 1)
    ? LOCAL_SHAPE_RADIAL : LOCAL_SHAPE_LINEAR;
  return {
    active: raw.active === true,
    shape: shape,
    centerX: clamp(raw.centerX, 0, 1),
    centerY: clamp(raw.centerY, 0, 1),
    angle: clamp(raw.angle, -180, 180),
    // v0.54.0 审计 F5：夹到 UI 滑杆范围（0.02–1）。引擎允许 0–2，但超出滑杆的值
    // 在界面上无法看到也无法拖回，读回后滑杆越界。
    length: clamp(raw.length, 0.02, 1),
    feather: clamp(raw.feather, 0, 1),
    // v0.54.0 审计 F5：同上，夹到滑杆的 -3…3 EV。
    ev: clamp(raw.ev, -3, 3),
    // FR-30：色温/饱和满量程就是引擎夹取的 ±1，缺字段（老配方）回 0 = 不动。
    temp: signed1(raw.temp),
    sat: signed1(raw.sat)
  };
}

/** 只改一个键（ArkTS 不用对象展开，逐字段构造）。 */
export function withLocalAdjust(base: LocalAdjustParams, key: LocalAdjustKey,
  value: number | boolean): LocalAdjustParams {
  const next: LocalAdjustParams = {
    active: base.active,
    shape: base.shape,
    centerX: base.centerX,
    centerY: base.centerY,
    angle: base.angle,
    length: base.length,
    feather: base.feather,
    ev: base.ev,
    temp: base.temp,
    sat: base.sat
  };
  if (key === 'active') {
    next.active = value === true || value === 1;
  } else if (key === 'shape') {
    next.shape = value === LOCAL_SHAPE_RADIAL ? LOCAL_SHAPE_RADIAL : LOCAL_SHAPE_LINEAR;
  } else if (key === 'centerX') {
    next.centerX = clamp(Number(value), 0, 1);
  } else if (key === 'centerY') {
    next.centerY = clamp(Number(value), 0, 1);
  } else if (key === 'angle') {
    next.angle = clamp(Number(value), -180, 180);
  } else if (key === 'length') {
    next.length = clamp(Number(value), 0.02, 2);
  } else if (key === 'feather') {
    next.feather = clamp(Number(value), 0, 1);
  } else if (key === 'ev') {
    next.ev = clamp(Number(value), -8, 8);
  } else if (key === 'temp') {
    next.temp = clamp(Number(value), -1, 1);
  } else if (key === 'sat') {
    next.sat = clamp(Number(value), -1, 1);
  }
  return next;
}

export function sameLocalAdjust(a: LocalAdjustParams, b: LocalAdjustParams): boolean {
  return a.active === b.active && a.shape === b.shape &&
    Math.abs(a.centerX - b.centerX) < 1e-6 &&
    Math.abs(a.centerY - b.centerY) < 1e-6 &&
    Math.abs(a.angle - b.angle) < 1e-6 &&
    Math.abs(a.length - b.length) < 1e-6 &&
    Math.abs(a.feather - b.feather) < 1e-6 &&
    Math.abs(a.ev - b.ev) < 1e-6 &&
    Math.abs(a.temp - b.temp) < 1e-6 &&
    Math.abs(a.sat - b.sat) < 1e-6;
}

function f4(value: number): string {
  return value.toFixed(4);
}

/**
 * 八个键的完整 JSON（全量同步用：重建 / 批量 / 配方预览）。
 * v0.54.0 审计 A5：关闭时原来返回 `'{}'`，复用会话撤销「打开局部」后引擎仍是 active=true。
 * 关闭态必须显式发 `local_adjust_active:false`（其余七键不必发，引擎整段旁路）。
 */
export function localJson(p: LocalAdjustParams): string {
  if (!p.active) return '{"local_adjust_active":false}';
  return `{"local_adjust_active":true,"local_mask_shape":${Math.round(p.shape)},` +
    `"local_mask_center_x":${f4(p.centerX)},"local_mask_center_y":${f4(p.centerY)},` +
    `"local_mask_angle":${f4(p.angle)},"local_mask_length":${f4(p.length)},` +
    `"local_mask_feather":${f4(p.feather)},"local_adjust_ev":${f4(p.ev)},` +
    `"local_adjust_temp":${f4(p.temp)},"local_adjust_sat":${f4(p.sat)}}`;
}

/**
 * 增量：只发变化的键。
 * - 从未开启 → 关闭：`'{}'`（零开销）；
 * - 开启 → 关闭：只发 `local_adjust_active:false`（其余键不发，引擎整段旁路）；
 * - 关闭 → 开启：八个键整份发（引擎里其他七键还是默认值，必须一次写对）；
 * - 开着改参数：只发变化的键。
 */
export function localDelta(next: LocalAdjustParams, before: LocalAdjustParams): string {
  if (!next.active) {
    if (before.active) return '{"local_adjust_active":false}';
    return '{}';
  }
  const parts: string[] = [];
  const all = !before.active;
  if (all) parts.push('"local_adjust_active":true');
  if (all || next.shape !== before.shape) {
    parts.push(`"local_mask_shape":${Math.round(next.shape)}`);
  }
  if (all || Math.abs(next.centerX - before.centerX) >= 1e-6) {
    parts.push(`"local_mask_center_x":${f4(next.centerX)}`);
  }
  if (all || Math.abs(next.centerY - before.centerY) >= 1e-6) {
    parts.push(`"local_mask_center_y":${f4(next.centerY)}`);
  }
  if (all || Math.abs(next.angle - before.angle) >= 1e-6) {
    parts.push(`"local_mask_angle":${f4(next.angle)}`);
  }
  if (all || Math.abs(next.length - before.length) >= 1e-6) {
    parts.push(`"local_mask_length":${f4(next.length)}`);
  }
  if (all || Math.abs(next.feather - before.feather) >= 1e-6) {
    parts.push(`"local_mask_feather":${f4(next.feather)}`);
  }
  if (all || Math.abs(next.ev - before.ev) >= 1e-6) {
    parts.push(`"local_adjust_ev":${f4(next.ev)}`);
  }
  if (all || Math.abs(next.temp - before.temp) >= 1e-6) {
    parts.push(`"local_adjust_temp":${f4(next.temp)}`);
  }
  if (all || Math.abs(next.sat - before.sat) >= 1e-6) {
    parts.push(`"local_adjust_sat":${f4(next.sat)}`);
  }
  return `{${parts.join(',')}}`;
}
