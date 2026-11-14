/**
 * 做什么：前期层（SHOOT 层）十三个参数的取值、量程、刻度、按胶片默认值，以及 JSON delta。
 * 依赖谁：model/paramSpec（滑杆窄契约）、model/materials（胶片的默认颗粒/光晕与 kind）。
 * 被谁用：EditorVM、components/ShootPanel、components/PrintSlider。
 *
 * 与印相层的区别：这里没有任何 live 字段，改任一 key 都要重建负片（冷渲染 2.3 s）。
 * 单位约定：`ShootParams` 里存**引擎单位**；四支滑杆的 scale 都是 1（倍率就是引擎值），
 * 保留 scale 只是为了和 `printParams` 同形状、让 PrintSlider 复用同一套换算。
 *
 * 引擎范围以 `engine/src/core/params.cpp` 的 `kFields[]` 为准：
 * - `grain_amount` 0…2、`halation_amount` 0…4、`dir_couplers_amount` 0…4（UI 只放到 1.5）；
 * - `halation_boost_ev` 引擎是 **0…8**，负值会被 `validate_delta` 拒掉，所以 UI 取 0…+4
 *   （实施计划 §3.1 写的 −4…+4 与引擎不符，以引擎为准）。
 */
import type { SliderSpec } from './paramSpec.ts';
import type { FilmStock } from './materials.ts';
import type { LatitudeDelta } from './types.ts';

export type ShootKey =
  | 'grain_active'
  | 'grain_amount'
  | 'grain_sublayers_active'
  | 'halation_active'
  | 'halation_amount'
  | 'halation_boost_ev'
  | 'dir_couplers_active'
  | 'dir_couplers_amount'
  | 'scene_latitude_active'
  | 'scene_latitude_highlight_room'
  | 'scene_latitude_shadow_room'
  | 'scene_latitude_rolloff'
  // v0.34.0：引擎里一直有、界面一直没接的五支（见 设计文档）。
  | 'exposure_compensation_ev'
  | 'density_curve_gamma'
  | 'lens_blur_um'
  | 'halation_scatter_amount'
  | 'antihalation_removed'
  // v0.48.0 / Sprint C1-f：相机高级项（引擎里一直有、界面没接）。
  | 'film_format_mm'
  | 'auto_exposure_method'
  | 'overscan_f_number'
  // v0.49.x：印相 EDR（引擎键 extended_dynamic_range，PRINT 层布尔）。
  | 'extended_dynamic_range'
  // v0.52.x：镜头彩色滤镜（引擎键 camera_filter，SHOOT 层字符串，见 model/cameraFilters）。
  | 'camera_filter';

export interface ShootParams {
  grain_active: boolean;
  grain_amount: number;
  grain_sublayers_active: boolean;
  halation_active: boolean;
  halation_amount: number;
  halation_boost_ev: number;
  dir_couplers_active: boolean;
  dir_couplers_amount: number;
  /** 宽容度映射（RFC-023）：把超出的高光/阴影压回可印范围，只走 SHOOT 层。 */
  scene_latitude_active: boolean;
  scene_latitude_highlight_room: number;
  scene_latitude_shadow_room: number;
  scene_latitude_rolloff: number;
  /** 曝光补偿（`camera.exposure_compensation_ev`）：直接乘到印相中灰上（`printing.cpp:172`）。 */
  exposure_compensation_ev: number;
  /** 密度曲线伽马（`film_render.density_curve_gamma`）：印相前把 log 曝光除一下（`printing.cpp:136`）。 */
  density_curve_gamma: number;
  /** 镜头虚化，单位 µm 的弥散圆；引擎按像素间距换成像素（`pipeline.cpp:1006`）。 */
  lens_blur_um: number;
  /** 光晕的散射臂强度（`halation.scatter_amount`）：高光在片基里的那层乳白散射。 */
  halation_scatter_amount: number;
  /** 去掉防光晕层（`halation.antihalation_removed`）：改用背反射模型，高光周围出环。 */
  antihalation_removed: boolean;
  /** 画幅长边，单位 mm（`camera.film_format_mm`）：决定颗粒的物理尺度。 */
  film_format_mm: number;
  /** 自动测光方式（`camera.auto_exposure_method`），字符串枚举，七选一。 */
  auto_exposure_method: string;
  /** 扫描光圈（`overscan.f_number`）：0 = 按 f/5.6 处理。 */
  overscan_f_number: number;
  /** 高动态范围（`print_render.edr_enabled`）：走 EDR 管线，需相纸有 edr_tone_map 标定。 */
  extended_dynamic_range: boolean;
  /** 镜头彩色滤镜（`camera.filter`）：'' = 无滤镜，其余为 Wratten 名（w8…w58）。 */
  camera_filter: string;
}

export interface ShootParamSpec extends SliderSpec {
  key: ShootKey;
}

/** 中性：三个效果全关，量留在乘性中性 1.0；滑杆双击回到这里。 */
export const NEUTRAL_SHOOT: ShootParams = {
  grain_active: false,
  grain_amount: 1.0,
  grain_sublayers_active: true,
  halation_active: false,
  halation_amount: 1.0,
  halation_boost_ev: 0,
  dir_couplers_active: false,
  dir_couplers_amount: 1.0,
  scene_latitude_active: false,
  // 引擎的 room 默认是 0（= 该侧关闭）。界面上的"中性"是 0，与引擎一致。
  scene_latitude_highlight_room: 0,
  scene_latitude_shadow_room: 0,
  scene_latitude_rolloff: 2.0,
  // 下面五支的"中性"就是引擎结构体默认值（0 / 1 / 0 / 1 / false），
  // 多发了也不会改像素——这就是默认等价的基础。
  exposure_compensation_ev: 0,
  density_curve_gamma: 1.0,
  lens_blur_um: 0,
  halation_scatter_amount: 1.0,
  antihalation_removed: false,
  film_format_mm: 35.0,
  auto_exposure_method: 'center_weighted',
  overscan_f_number: 0,
  // EDR 默认关：没有 edr_tone_map 的相纸打开会直接渲染失败。
  extended_dynamic_range: false,
  // 空串 = 无滤镜；引擎默认也是空串，所以新会话可以不下发这个键。
  camera_filter: ''
};

/** 顺序即展开后的顺序：颗粒量、光晕量、光晕提升、耦合量。 */
export const SHOOT_SPECS: ShootParamSpec[] = [
  {
    key: 'grain_amount',
    label: '颗粒量',
    unit: '×',
    min: 0,
    max: 2,
    step: 0.05,
    majorStep: 0.5,
    decimals: 2,
    scale: 1
  },
  {
    key: 'halation_amount',
    label: '光晕量',
    unit: '×',
    min: 0,
    max: 4,
    // 胶片默认值带两位小数（Portra 400 是 0.35），step 也用 0.05，别把默认值显示成 0.3。
    step: 0.05,
    majorStep: 1,
    decimals: 2,
    scale: 1
  },
  {
    key: 'halation_boost_ev',
    label: '光晕提升',
    unit: ' EV',
    // 引擎 kFields 是 0…8；负值 validate_delta 会拒，UI 取 0…+4。
    min: 0,
    max: 4,
    step: 0.25,
    majorStep: 1,
    decimals: 2,
    scale: 1
  },
  {
    key: 'scene_latitude_highlight_room',
    label: '高光收容',
    unit: ' 档',
    // 引擎 highlight_room 0…24，0 = 该侧关闭；实用区间到 4 档就够。
    min: 0,
    max: 4,
    step: 0.1,
    majorStep: 1,
    decimals: 1,
    scale: 1
  },
  {
    key: 'scene_latitude_shadow_room',
    label: '阴影提升',
    unit: ' 档',
    min: 0,
    max: 4,
    step: 0.1,
    majorStep: 1,
    decimals: 1,
    scale: 1
  },
  {
    key: 'scene_latitude_rolloff',
    label: '滚降',
    unit: '',
    // 引擎 1…4：1 = 硬肩，4 = 很软的过渡。
    min: 1,
    max: 4,
    step: 0.1,
    majorStep: 1,
    decimals: 1,
    scale: 1
  },
  {
    key: 'dir_couplers_amount',
    label: '耦合量',
    unit: '×',
    // 引擎允许 4，上游 UI 只放到 1.5（再高是"过度修正"）。
    min: 0,
    max: 1.5,
    step: 0.05,
    majorStep: 0.5,
    decimals: 2,
    scale: 1
  },
  // ---- v0.34.0：三支相机量 + 两支光晕量 ----
  {
    key: 'exposure_compensation_ev',
    label: '曝光补偿',
    unit: ' EV',
    // 引擎 −8…+8（kFields）；一档一档拧已经够用，UI 收到 ±3。
    min: -3,
    max: 3,
    step: 0.1,
    majorStep: 1,
    decimals: 1,
    scale: 1
  },
  {
    key: 'density_curve_gamma',
    label: '显影伽马',
    unit: '',
    // 引擎 0.2…4（kFields）；1 = 不弯曲线（逐字节），实用区间 0.5…2。
    min: 0.5,
    max: 2,
    step: 0.01,
    majorStep: 0.5,
    decimals: 2,
    scale: 1
  },
  {
    key: 'lens_blur_um',
    label: '镜头虚化',
    unit: ' µm',
    // 引擎 0…200 µm 的弥散圆；这个量级对 35mm 已经虚到底，UI 到 60。
    min: 0,
    max: 60,
    step: 1,
    majorStep: 10,
    decimals: 0,
    scale: 1
  },
  {
    key: 'halation_scatter_amount',
    label: '光晕扩散',
    unit: '×',
    // 引擎 0…1（kFields），1 = 胶片自己的散射，0 = 只剩背反射那一圈。
    min: 0,
    max: 1,
    step: 0.05,
    majorStep: 0.5,
    decimals: 2,
    scale: 1
  },
  // ---- v0.48.0 / Sprint C1-f：相机高级项 ----
  {
    key: 'film_format_mm',
    label: '画幅',
    unit: ' mm',
    // 引擎 4…200 mm（params.cpp 的 film_format_mm 行），默认 35。
    min: 4,
    max: 200,
    step: 1,
    majorStep: 10,
    decimals: 0,
    scale: 1
  },
  {
    key: 'overscan_f_number',
    label: '扫描光圈',
    unit: ' f',
    // 0 = 引擎按 f/5.6；UI 放到 f/22。
    min: 0,
    max: 22,
    step: 0.1,
    majorStep: 1,
    decimals: 1,
    scale: 1
  }
];

/** 四组：每组一个开关 + 展开后的滑杆/子开关。 */
export interface ShootGroup {
  title: string;
  /** 该组的开关 key。 */
  activeKey: ShootKey;
  /** 展开后依次显示的滑杆。 */
  sliderKeys: ShootKey[];
  /** 展开后显示的二级开关。 */
  switchKeys: ShootKey[];
  /** 收起时标题下方的一行说明（成本提示）。 */
  note: string;
}

export const SHOOT_GROUPS: ShootGroup[] = [
  {
    title: '颗粒',
    activeKey: 'grain_active',
    sliderKeys: ['grain_amount'],
    switchKeys: ['grain_sublayers_active'],
    note: '银盐颗粒 · 重建 +0.6 s'
  },
  {
    title: '光晕',
    activeKey: 'halation_active',
    sliderKeys: ['halation_amount', 'halation_boost_ev', 'halation_scatter_amount'],
    switchKeys: ['antihalation_removed'],
    note: '高光回渗 · 重建 +2.2 s'
  },
  {
    title: '耦合',
    activeKey: 'dir_couplers_active',
    sliderKeys: ['dir_couplers_amount'],
    switchKeys: [],
    note: 'DIR 成色剂 · 重建 +2.2 s'
  },
  {
    title: '宽容度',
    activeKey: 'scene_latitude_active',
    sliderKeys: ['scene_latitude_highlight_room', 'scene_latitude_shadow_room',
      'scene_latitude_rolloff'],
    switchKeys: [],
    note: '场景动态范围收容 · 重建 +0.4 s'
  }
];

/** 自动测光方式：id 必须与引擎 `is_known_exposure_method()` 的七个名字逐字一致。 */
export interface ExposureMethodOption {
  id: string;
  label: string;
}

export const EXPOSURE_METHOD_OPTIONS: ExposureMethodOption[] = [
  { id: 'center_weighted', label: '中央重点（center_weighted）' },
  { id: 'average', label: '平均（average）' },
  { id: 'median', label: '中值（median）' },
  { id: 'balanced', label: '均衡（balanced）' },
  { id: 'center', label: '中心点（center）' },
  { id: 'protect_highlights', label: '保高光（protect_highlights）' },
  { id: 'protect_shadows', label: '保阴影（protect_shadows）' }
];

export function exposureMethodLabel(id: string): string {
  for (let i = 0; i < EXPOSURE_METHOD_OPTIONS.length; i++) {
    if (EXPOSURE_METHOD_OPTIONS[i].id === id) return EXPOSURE_METHOD_OPTIONS[i].label;
  }
  return id;
}

/** 画幅预设：值是长边 mm，标签带 mm 读数。 */
export interface FilmFormatOption {
  mm: number;
  label: string;
}

export const FILM_FORMAT_OPTIONS: FilmFormatOption[] = [
  { mm: 35, label: '135 · 35mm' },
  { mm: 60, label: '120 · 60mm' },
  { mm: 127, label: '4×5 · 127mm' }
];

export function filmFormatLabel(mm: number): string {
  for (let i = 0; i < FILM_FORMAT_OPTIONS.length; i++) {
    if (Math.abs(FILM_FORMAT_OPTIONS[i].mm - mm) < 1e-6) return FILM_FORMAT_OPTIONS[i].label;
  }
  return `${mm.toFixed(0)} mm`;
}

export function specOfShoot(key: ShootKey): ShootParamSpec {
  for (const spec of SHOOT_SPECS) {
    if (spec.key === key) return spec;
  }
  return SHOOT_SPECS[0];
}

export function shootUiOf(spec: ShootParamSpec, engine: number): number {
  return engine * spec.scale;
}

export function shootEngineOf(spec: ShootParamSpec, ui: number): number {
  return ui / spec.scale;
}

/** 双击归零的目标（UI 单位）。 */
export function shootNeutralUiOf(spec: ShootParamSpec): number {
  const value = getShoot(NEUTRAL_SHOOT, spec.key);
  return (typeof value === 'number' ? value : 0) * spec.scale;
}

export function getShoot(params: ShootParams, key: ShootKey): number | boolean | string {
  if (key === 'grain_active') return params.grain_active;
  if (key === 'grain_amount') return params.grain_amount;
  if (key === 'grain_sublayers_active') return params.grain_sublayers_active;
  if (key === 'halation_active') return params.halation_active;
  if (key === 'halation_amount') return params.halation_amount;
  if (key === 'halation_boost_ev') return params.halation_boost_ev;
  if (key === 'dir_couplers_active') return params.dir_couplers_active;
  if (key === 'dir_couplers_amount') return params.dir_couplers_amount;
  if (key === 'scene_latitude_active') return params.scene_latitude_active;
  if (key === 'scene_latitude_highlight_room') return params.scene_latitude_highlight_room;
  if (key === 'scene_latitude_shadow_room') return params.scene_latitude_shadow_room;
  if (key === 'scene_latitude_rolloff') return params.scene_latitude_rolloff;
  if (key === 'exposure_compensation_ev') return params.exposure_compensation_ev;
  if (key === 'density_curve_gamma') return params.density_curve_gamma;
  if (key === 'lens_blur_um') return params.lens_blur_um;
  if (key === 'halation_scatter_amount') return params.halation_scatter_amount;
  if (key === 'antihalation_removed') return params.antihalation_removed;
  if (key === 'film_format_mm') return params.film_format_mm;
  if (key === 'auto_exposure_method') return params.auto_exposure_method;
  if (key === 'overscan_f_number') return params.overscan_f_number;
  if (key === 'extended_dynamic_range') return params.extended_dynamic_range;
  if (key === 'camera_filter') return params.camera_filter;
  return params.scene_latitude_rolloff;
}

/** 返回新对象：`shoot` 是 @Trace 字段，整份替换才会通知 UI。 */
/**
 * 引擎侧安全区间（与 `Sliders` 的 UI 量程一致，`scale` 全是 1）。
 * 为什么要夹：滑杆在快速拖动/手势取消时会给出越界甚至 NaN 的值，而 `validate_delta`
 * 对越界是**整包拒绝** —— 一次拖飞就是一次白跑的重建 + 一条看不懂的报错。
 */
class ShootRange {
  lo: number;
  hi: number;
  constructor(lo: number, hi: number) {
    this.lo = lo;
    this.hi = hi;
  }
}

// ArkTS 不允许「对象字面量 + 元组」，所以用 Map 逐条 set（`arkts-no-untyped-obj-literals`）。
const SHOOT_RANGE: Map<string, ShootRange> = new Map<string, ShootRange>();
SHOOT_RANGE.set('grain_amount', new ShootRange(0, 2));
SHOOT_RANGE.set('halation_amount', new ShootRange(0, 4));
SHOOT_RANGE.set('halation_boost_ev', new ShootRange(0, 4));
SHOOT_RANGE.set('dir_couplers_amount', new ShootRange(0, 1.5));
SHOOT_RANGE.set('scene_latitude_highlight_room', new ShootRange(0, 4));
SHOOT_RANGE.set('scene_latitude_shadow_room', new ShootRange(0, 4));
SHOOT_RANGE.set('scene_latitude_rolloff', new ShootRange(1, 4));
SHOOT_RANGE.set('exposure_compensation_ev', new ShootRange(-8, 8));
SHOOT_RANGE.set('density_curve_gamma', new ShootRange(0.2, 4));
SHOOT_RANGE.set('lens_blur_um', new ShootRange(0, 200));
SHOOT_RANGE.set('halation_scatter_amount', new ShootRange(0, 1));
SHOOT_RANGE.set('film_format_mm', new ShootRange(4, 200));
SHOOT_RANGE.set('overscan_f_number', new ShootRange(0, 64));


function clampShoot(key: string, value: number): number {
  const r = SHOOT_RANGE.get(key);
  if (r === undefined) return value;
  if (!Number.isFinite(value)) return r.lo;
  if (value < r.lo) return r.lo;
  if (value > r.hi) return r.hi;
  return value;
}

export function withShoot(params: ShootParams, key: ShootKey, value: number | boolean | string): ShootParams {
  const flag = typeof value === 'boolean' ? value
    : (typeof value === 'number' ? value > 0 : value.length > 0);
  const amount = typeof value === 'number' ? clampShoot(key, value) : (flag ? 1 : 0);
  const text = typeof value === 'string' ? value : '';
  return {
    grain_active: key === 'grain_active' ? flag : params.grain_active,
    grain_amount: key === 'grain_amount' ? amount : params.grain_amount,
    grain_sublayers_active: key === 'grain_sublayers_active' ? flag : params.grain_sublayers_active,
    halation_active: key === 'halation_active' ? flag : params.halation_active,
    halation_amount: key === 'halation_amount' ? amount : params.halation_amount,
    halation_boost_ev: key === 'halation_boost_ev' ? amount : params.halation_boost_ev,
    dir_couplers_active: key === 'dir_couplers_active' ? flag : params.dir_couplers_active,
    dir_couplers_amount: key === 'dir_couplers_amount' ? amount : params.dir_couplers_amount,
    scene_latitude_active: key === 'scene_latitude_active' ? flag : params.scene_latitude_active,
    scene_latitude_highlight_room:
      key === 'scene_latitude_highlight_room' ? amount : params.scene_latitude_highlight_room,
    scene_latitude_shadow_room:
      key === 'scene_latitude_shadow_room' ? amount : params.scene_latitude_shadow_room,
    scene_latitude_rolloff:
      key === 'scene_latitude_rolloff' ? amount : params.scene_latitude_rolloff,
    exposure_compensation_ev:
      key === 'exposure_compensation_ev' ? amount : params.exposure_compensation_ev,
    density_curve_gamma: key === 'density_curve_gamma' ? amount : params.density_curve_gamma,
    lens_blur_um: key === 'lens_blur_um' ? amount : params.lens_blur_um,
    halation_scatter_amount:
      key === 'halation_scatter_amount' ? amount : params.halation_scatter_amount,
    antihalation_removed: key === 'antihalation_removed' ? flag : params.antihalation_removed,
    film_format_mm: key === 'film_format_mm' ? amount : params.film_format_mm,
    auto_exposure_method: key === 'auto_exposure_method' ? text : params.auto_exposure_method,
    overscan_f_number: key === 'overscan_f_number' ? amount : params.overscan_f_number,
    extended_dynamic_range:
      key === 'extended_dynamic_range' ? flag : params.extended_dynamic_range,
    camera_filter: key === 'camera_filter' ? text : params.camera_filter
  };
}

/**
 * 换胶片时的 SHOOT 默认值：颗粒/光晕取 profile 的默认强度（0 表示该胶片没有这一效果，
 * 开关默认关），分层颗粒与 DIR 耦合默认开，光晕提升默认 0。
 */
export function shootDefaultsFor(film: FilmStock): ShootParams {
  return {
    grain_active: film.defaultGrain > 0,
    grain_amount: film.defaultGrain,
    grain_sublayers_active: true,
    halation_active: film.defaultHalation > 0,
    halation_amount: film.defaultHalation,
    halation_boost_ev: 0,
    dir_couplers_active: true,
    dir_couplers_amount: 1.0,
    // 宽容度不跟胶片走：它描述的是"场景到负片"的映射，默认关。
    scene_latitude_active: false,
    scene_latitude_highlight_room: 0,
    scene_latitude_shadow_room: 0,
    scene_latitude_rolloff: 2.0,
    // 五支新量不跟胶片走：默认值就是引擎默认值，换胶片不改它们。
    exposure_compensation_ev: 0,
    density_curve_gamma: 1.0,
    lens_blur_um: 0,
    halation_scatter_amount: 1.0,
    antihalation_removed: false,
    film_format_mm: 35.0,
    auto_exposure_method: 'center_weighted',
    overscan_f_number: 0,
    extended_dynamic_range: false,
    // 滤镜不跟胶片走：换胶片时保持无滤镜（与引擎默认一致）。
    camera_filter: ''
  };
}

/** 光晕提升只对没有 rem-jet 的电影负片有意义（CineStill 800T / Vision3）。 */
export function boostAvailable(film: FilmStock): boolean {
  return film.kind === 'cine';
}

/**
 * 旧配方没有宽容度这四个键（v0.4.0 之前落盘的 recipe.json）。
 * 读回来时用中性值补齐，否则滑杆会读到 undefined 显示成 NaN。
 */
export function normalizeShoot(raw: ShootParams): ShootParams {
  const base = NEUTRAL_SHOOT;
  return {
    grain_active: raw.grain_active ?? base.grain_active,
    grain_amount: raw.grain_amount ?? base.grain_amount,
    grain_sublayers_active: raw.grain_sublayers_active ?? base.grain_sublayers_active,
    halation_active: raw.halation_active ?? base.halation_active,
    halation_amount: raw.halation_amount ?? base.halation_amount,
    halation_boost_ev: raw.halation_boost_ev ?? base.halation_boost_ev,
    dir_couplers_active: raw.dir_couplers_active ?? base.dir_couplers_active,
    dir_couplers_amount: raw.dir_couplers_amount ?? base.dir_couplers_amount,
    scene_latitude_active: raw.scene_latitude_active ?? base.scene_latitude_active,
    scene_latitude_highlight_room:
      raw.scene_latitude_highlight_room ?? base.scene_latitude_highlight_room,
    scene_latitude_shadow_room: raw.scene_latitude_shadow_room ?? base.scene_latitude_shadow_room,
    scene_latitude_rolloff: raw.scene_latitude_rolloff ?? base.scene_latitude_rolloff,
    exposure_compensation_ev: raw.exposure_compensation_ev ?? base.exposure_compensation_ev,
    density_curve_gamma: raw.density_curve_gamma ?? base.density_curve_gamma,
    lens_blur_um: raw.lens_blur_um ?? base.lens_blur_um,
    halation_scatter_amount: raw.halation_scatter_amount ?? base.halation_scatter_amount,
    antihalation_removed: raw.antihalation_removed ?? base.antihalation_removed,
    film_format_mm: raw.film_format_mm ?? base.film_format_mm,
    auto_exposure_method: raw.auto_exposure_method ?? base.auto_exposure_method,
    overscan_f_number: raw.overscan_f_number ?? base.overscan_f_number,
    extended_dynamic_range:
      raw.extended_dynamic_range ?? base.extended_dynamic_range,
    camera_filter: raw.camera_filter ?? base.camera_filter
  };
}

export function sameShoot(a: ShootParams, b: ShootParams): boolean {
  return a.grain_active === b.grain_active &&
    Math.abs(a.grain_amount - b.grain_amount) < 1e-6 &&
    a.grain_sublayers_active === b.grain_sublayers_active &&
    a.halation_active === b.halation_active &&
    Math.abs(a.halation_amount - b.halation_amount) < 1e-6 &&
    Math.abs(a.halation_boost_ev - b.halation_boost_ev) < 1e-6 &&
    a.dir_couplers_active === b.dir_couplers_active &&
    Math.abs(a.dir_couplers_amount - b.dir_couplers_amount) < 1e-6 &&
    a.scene_latitude_active === b.scene_latitude_active &&
    Math.abs(a.scene_latitude_highlight_room - b.scene_latitude_highlight_room) < 1e-6 &&
    Math.abs(a.scene_latitude_shadow_room - b.scene_latitude_shadow_room) < 1e-6 &&
    Math.abs(a.scene_latitude_rolloff - b.scene_latitude_rolloff) < 1e-6 &&
    Math.abs(a.exposure_compensation_ev - b.exposure_compensation_ev) < 1e-6 &&
    Math.abs(a.density_curve_gamma - b.density_curve_gamma) < 1e-6 &&
    Math.abs(a.lens_blur_um - b.lens_blur_um) < 1e-6 &&
    Math.abs(a.halation_scatter_amount - b.halation_scatter_amount) < 1e-6 &&
    a.antihalation_removed === b.antihalation_removed &&
    Math.abs(a.film_format_mm - b.film_format_mm) < 1e-6 &&
    a.auto_exposure_method === b.auto_exposure_method &&
    Math.abs(a.overscan_f_number - b.overscan_f_number) < 1e-6 &&
    a.extended_dynamic_range === b.extended_dynamic_range &&
    a.camera_filter === b.camera_filter;
}

/** 只发变化过的 key：连续动多个开关时 80 ms 防抖把它们合并成一次 delta。 */
export function shootDelta(next: ShootParams, prev: ShootParams): string {
  const parts: string[] = [];
  if (next.grain_active !== prev.grain_active) {
    parts.push(`"grain_active":${next.grain_active}`);
  }
  if (Math.abs(next.grain_amount - prev.grain_amount) > 1e-6) {
    parts.push(`"grain_amount":${next.grain_amount.toFixed(4)}`);
  }
  if (next.grain_sublayers_active !== prev.grain_sublayers_active) {
    parts.push(`"grain_sublayers_active":${next.grain_sublayers_active}`);
  }
  if (next.halation_active !== prev.halation_active) {
    parts.push(`"halation_active":${next.halation_active}`);
  }
  if (Math.abs(next.halation_amount - prev.halation_amount) > 1e-6) {
    parts.push(`"halation_amount":${next.halation_amount.toFixed(4)}`);
  }
  if (Math.abs(next.halation_boost_ev - prev.halation_boost_ev) > 1e-6) {
    parts.push(`"halation_boost_ev":${next.halation_boost_ev.toFixed(4)}`);
  }
  if (next.dir_couplers_active !== prev.dir_couplers_active) {
    parts.push(`"dir_couplers_active":${next.dir_couplers_active}`);
  }
  if (Math.abs(next.dir_couplers_amount - prev.dir_couplers_amount) > 1e-6) {
    parts.push(`"dir_couplers_amount":${next.dir_couplers_amount.toFixed(4)}`);
  }
  // 宽容度：四条一起发（knee 是"已解算"的值，只发 room 会让引擎用旧 knee 跑）。
  if (next.scene_latitude_active !== prev.scene_latitude_active ||
    Math.abs(next.scene_latitude_highlight_room - prev.scene_latitude_highlight_room) > 1e-6 ||
    Math.abs(next.scene_latitude_shadow_room - prev.scene_latitude_shadow_room) > 1e-6 ||
    Math.abs(next.scene_latitude_rolloff - prev.scene_latitude_rolloff) > 1e-6) {
    parts.push(`"scene_latitude_active":${next.scene_latitude_active}`);
    parts.push(`"scene_latitude_highlight_room":${next.scene_latitude_highlight_room.toFixed(4)}`);
    parts.push(`"scene_latitude_shadow_room":${next.scene_latitude_shadow_room.toFixed(4)}`);
    parts.push(`"scene_latitude_rolloff":${next.scene_latitude_rolloff.toFixed(4)}`);
  }
  // v0.34.0 的五支：各自独立，都是 SHOOT 层（要重建负片）。
  if (Math.abs(next.exposure_compensation_ev - prev.exposure_compensation_ev) > 1e-6) {
    parts.push(`"exposure_compensation_ev":${next.exposure_compensation_ev.toFixed(4)}`);
  }
  if (Math.abs(next.density_curve_gamma - prev.density_curve_gamma) > 1e-6) {
    parts.push(`"density_curve_gamma":${next.density_curve_gamma.toFixed(4)}`);
  }
  if (Math.abs(next.lens_blur_um - prev.lens_blur_um) > 1e-6) {
    parts.push(`"lens_blur_um":${next.lens_blur_um.toFixed(4)}`);
  }
  if (Math.abs(next.halation_scatter_amount - prev.halation_scatter_amount) > 1e-6) {
    parts.push(`"halation_scatter_amount":${next.halation_scatter_amount.toFixed(4)}`);
  }
  if (next.antihalation_removed !== prev.antihalation_removed) {
    parts.push(`"antihalation_removed":${next.antihalation_removed}`);
  }
  // v0.48.0 / Sprint C1-f：相机高级项。
  if (Math.abs(next.film_format_mm - prev.film_format_mm) > 1e-6) {
    parts.push(`"film_format_mm":${next.film_format_mm.toFixed(4)}`);
  }
  if (next.auto_exposure_method !== prev.auto_exposure_method) {
    parts.push(`"auto_exposure_method":"${next.auto_exposure_method}"`);
  }
  if (Math.abs(next.overscan_f_number - prev.overscan_f_number) > 1e-6) {
    parts.push(`"overscan_f_number":${next.overscan_f_number.toFixed(4)}`);
  }
  // v0.49.x：印相 EDR（PRINT 层布尔），与前期键同一份 delta 下发。
  if (next.extended_dynamic_range !== prev.extended_dynamic_range) {
    parts.push(`"extended_dynamic_range":${next.extended_dynamic_range}`);
  }
  // 滤镜：选回「无滤镜」也要下发空串，否则引擎会保留上一档。
  if (next.camera_filter !== prev.camera_filter) {
    parts.push(`"camera_filter":"${next.camera_filter}"`);
  }
  return `{${parts.join(',')}}`;
}

/**
 * 测量结果里**界面没有滑杆**的四个键（norm / 两个 knee / max_lift）拼成一份 delta。
 *
 * 为什么单独发：四个界面键走 `ShootParams`（开关/滑杆要跟手，由 `shootDelta` 算），
 * 而 knee / max_lift / norm 是 `spk_scene_latitude` **解算**出来的值——界面只接受不编辑，
 * 所以进不了 `ShootParams`；两者合起来才是一次完整的 SHOOT 提交，也不会出现重复 key
 * （重复 key 在引擎的 JSON 里是后者覆盖前者，静默错值）。
 */
export function latitudeCurveDelta(delta: LatitudeDelta): string {
  const parts: string[] = [];
  const norm = delta.scene_latitude_norm;
  if (norm !== undefined && norm.length > 0) parts.push(`"scene_latitude_norm":"${norm}"`);
  const hk = delta.scene_latitude_highlight_knee;
  if (hk !== undefined) parts.push(`"scene_latitude_highlight_knee":${hk.toFixed(4)}`);
  const sk = delta.scene_latitude_shadow_knee;
  if (sk !== undefined) parts.push(`"scene_latitude_shadow_knee":${sk.toFixed(4)}`);
  const ml = delta.scene_latitude_max_lift;
  if (ml !== undefined) parts.push(`"scene_latitude_max_lift":${ml.toFixed(4)}`);
  return `{${parts.join(',')}}`;
}

/** 全量十三个键：新会话的负片参数是引擎默认值，打开后必须整份写一遍。 */
export function shootJson(params: ShootParams): string {
  return `{"grain_active":${params.grain_active},` +
    `"grain_amount":${params.grain_amount.toFixed(4)},` +
    `"grain_sublayers_active":${params.grain_sublayers_active},` +
    `"halation_active":${params.halation_active},` +
    `"halation_amount":${params.halation_amount.toFixed(4)},` +
    `"halation_boost_ev":${params.halation_boost_ev.toFixed(4)},` +
    `"dir_couplers_active":${params.dir_couplers_active},` +
    `"dir_couplers_amount":${params.dir_couplers_amount.toFixed(4)},` +
    `"scene_latitude_active":${params.scene_latitude_active},` +
    `"scene_latitude_highlight_room":${params.scene_latitude_highlight_room.toFixed(4)},` +
    `"scene_latitude_shadow_room":${params.scene_latitude_shadow_room.toFixed(4)},` +
    `"scene_latitude_rolloff":${params.scene_latitude_rolloff.toFixed(4)},` +
    `"exposure_compensation_ev":${params.exposure_compensation_ev.toFixed(4)},` +
    `"density_curve_gamma":${params.density_curve_gamma.toFixed(4)},` +
    `"lens_blur_um":${params.lens_blur_um.toFixed(4)},` +
    `"halation_scatter_amount":${params.halation_scatter_amount.toFixed(4)},` +
    `"antihalation_removed":${params.antihalation_removed},` +
    `"film_format_mm":${params.film_format_mm.toFixed(4)},` +
    `"auto_exposure_method":"${params.auto_exposure_method}",` +
    `"overscan_f_number":${params.overscan_f_number.toFixed(4)},` +
    // v0.54.0 审计 A3：EDR 原来只在增量 shootDelta 里有，重建/批量/配方预览都按「关」渲。
    `"extended_dynamic_range":${params.extended_dynamic_range},` +
    // v0.54.0 审计 A4：无滤镜也要发空串（引擎 is_known_camera_filter('') 为真）。
    // 原来省略这个键，复用会话时撤销/套配方去掉滤镜，引擎仍停在上一档。
    `"camera_filter":"${params.camera_filter}"` +
    '}';
}
