import type { SliderSpec } from './paramSpec';

/**
 * 做什么：调色层（第六个页签）的参数模型——基础 12 支 + 4 区平衡 12 项、LGG 九支、四通道曲线、
 *         HSL 八带（v0.41.0）——中性值、夹取、增量序列化。
 * 依赖谁：只依赖 `paramSpec` 的 `SliderSpec`（interface，运行期没有实体）。
 * 被谁用：`pages/S2Editor.ets`（滑杆）、`viewmodels/EditorVM.ets`（提交 / 撤销 / 快照）、
 *         `services/projectStore.ets`（配方读写）、`services/engineService.ets`（NAPI 数组）、
 *         `engine-ohos/tests/arkts/gradeParams.test.mjs`（Node 直跑）。
 *
 * ★ 为什么不 import 任何 @kit：这个文件必须能在 Node 上 `--experimental-strip-types` 直跑
 *   （run.sh 的传统）。一旦引入 `@ohos.*`，单测就必须连设备，夹取和序列化就没人查了。
 * ★ 为什么没有 `enabled` 字段：中性 = 全 0（`vignette_mid` 的中性是 50），判据只有一处
 *   （`isNeutralGrade`）。多一个布尔位就会和「全中性」走神，而 A1 的判据是字节，不是标志。
 * ★ 顺序即 ABI：native 的 `read_grade()` 按下标读 temperature, tint, contrast,
 *   brightness, saturation, vibrance，v0.59.13 起可选的 6…9 是
 *   black_point, white_point, vignette, vignette_mid，v0.59.16 起可选的 10…11 是
 *   highlights, shadows，v0.59.17 起可选的 12…23 是 4 区平衡（h,s,l × master/shadows/
 *   midtones/highlights）。`gradeToArray()` 是唯一的桥，别在别处手写下标。
 */

/** 24 支滑杆的键（与 native 下标同序：前 12 基础 + 后 12 四区平衡）。 */
export type GradeKey =
  | 'temperature'
  | 'tint'
  | 'contrast'
  | 'brightness'
  | 'saturation'
  | 'vibrance'
  | 'black_point'
  | 'white_point'
  | 'vignette'
  | 'vignette_mid'
  | 'highlights'
  | 'shadows'
  | 'balance_hue_master'
  | 'balance_sat_master'
  | 'balance_lum_master'
  | 'balance_hue_shadows'
  | 'balance_sat_shadows'
  | 'balance_lum_shadows'
  | 'balance_hue_midtones'
  | 'balance_sat_midtones'
  | 'balance_lum_midtones'
  | 'balance_hue_highlights'
  | 'balance_sat_highlights'
  | 'balance_lum_highlights';

/**
 * 调色参数。前 6 项与高光 / 阴影是 −100…100、0 = 中性；v0.59.13 / G6 的 4 项量纲不同：
 * `black_point` / `white_point` 0…50（0 = 中性）、`vignette` −100…100（0 = 中性）、
 * `vignette_mid` 0…100（**50** = 中性，不是 0）。
 */
export interface GradeParams {
  temperature: number;
  tint: number;
  contrast: number;
  brightness: number;
  saturation: number;
  vibrance: number;
  black_point: number;
  white_point: number;
  vignette: number;
  vignette_mid: number;
  highlights: number;
  shadows: number;
  /** 4 区色彩平衡（v0.59.17 / G6）：色相 0…360、饱和 0…100、明暗 −100…100。 */
  balance_hue_master: number;
  balance_sat_master: number;
  balance_lum_master: number;
  balance_hue_shadows: number;
  balance_sat_shadows: number;
  balance_lum_shadows: number;
  balance_hue_midtones: number;
  balance_sat_midtones: number;
  balance_lum_midtones: number;
  balance_hue_highlights: number;
  balance_sat_highlights: number;
  balance_lum_highlights: number;
}

/** 带量纲的滑杆定义（复用印相/前期的 `SliderSpec` 约定）。 */
export interface GradeParamSpec extends SliderSpec {
  key: GradeKey;
}

/** 中性：前 6 支与 `vignette` 是 0，`vignette_mid` 是 50。千万别写成对象再改它——快照是浅拷贝字段。 */
export const NEUTRAL_GRADE: GradeParams = {
  temperature: 0,
  tint: 0,
  contrast: 0,
  brightness: 0,
  saturation: 0,
  vibrance: 0,
  black_point: 0,
  white_point: 0,
  vignette: 0,
  vignette_mid: 50,
  highlights: 0,
  shadows: 0,
  balance_hue_master: 0,
  balance_sat_master: 0,
  balance_lum_master: 0,
  balance_hue_shadows: 0,
  balance_sat_shadows: 0,
  balance_lum_shadows: 0,
  balance_hue_midtones: 0,
  balance_sat_midtones: 0,
  balance_lum_midtones: 0,
  balance_hue_highlights: 0,
  balance_sat_highlights: 0,
  balance_lum_highlights: 0
};

/**
 * UI 顺序 = native 下标顺序 = Android 的顺序。
 * 前两支是色温/色调（白平衡），中四支是影调与色彩，v0.59.13 补的 4 支是黑白场与暗角
 * （黑白场是端点、暗角是画框，放在基础组末尾与 Android 面板的顺序一致），
 * v0.59.16 的高光 / 阴影接在最后（**ABI 必须是旧 10 支 + 新 2 支**，否则旧调用方错位）。
 */
export const GRADE_BASE_KEYS: GradeKey[] = [
  'temperature',
  'tint',
  'contrast',
  'brightness',
  'saturation',
  'vibrance',
  'black_point',
  'white_point',
  'vignette',
  'vignette_mid',
  'highlights',
  'shadows'
];

/** 4 区顺序（与 native `balance_hue[4]` 下标一致）。 */
export const BALANCE_ZONES: string[] = ['master', 'shadows', 'midtones', 'highlights'];
export const BALANCE_ZONE_LABELS: string[] = ['全局', '阴影', '中间调', '高光'];
/** 每区三属性顺序（与 native `12 + 3z + 0/1/2` 一致）。 */
export const BALANCE_ATTRS: string[] = ['hue', 'sat', 'lum'];
export const BALANCE_ATTR_LABELS: string[] = ['色相', '饱和', '明暗'];
export const BALANCE_ATTR_SHORT: string[] = ['色', '饱', '明'];
/** 段控 / 滑杆用：色相 0…360、饱和 0…100、明暗 −100…100，全部步长 1、中性 0。 */
export const BALANCE_ATTR_SPECS: SliderSpec[] = [
  { label: '色相', unit: '°', min: 0, max: 360, step: 1, majorStep: 30, decimals: 0, scale: 1 },
  { label: '饱和', unit: '', min: 0, max: 100, step: 1, majorStep: 10, decimals: 0, scale: 1 },
  { label: '明暗', unit: '', min: -100, max: 100, step: 1, majorStep: 10, decimals: 0, scale: 1 }
];

/** 12 个平衡键：master(h,s,l) → shadows → midtones → highlights。 */
export const GRADE_BALANCE_KEYS: GradeKey[] = [
  'balance_hue_master',
  'balance_sat_master',
  'balance_lum_master',
  'balance_hue_shadows',
  'balance_sat_shadows',
  'balance_lum_shadows',
  'balance_hue_midtones',
  'balance_sat_midtones',
  'balance_lum_midtones',
  'balance_hue_highlights',
  'balance_sat_highlights',
  'balance_lum_highlights'
];

/**
 * UI 顺序 = native 下标顺序 = Android 的顺序：基础 12 支 + 4 区平衡 12 支 = 24。
 * ★ ABI 必须是「旧 12 支 + 新 12 支」：前 12 个下标一个都不能动，否则旧调用方错位。
 */
export const GRADE_KEYS: GradeKey[] = GRADE_BASE_KEYS.concat(GRADE_BALANCE_KEYS);

/** 由区与属性取键（`zone` ∈ `BALANCE_ZONES`、`attr` ∈ `BALANCE_ATTRS`）。 */
export function balanceKeyOf(zone: string, attr: string): GradeKey {
  const z = BALANCE_ZONES.indexOf(zone);
  const a = BALANCE_ATTRS.indexOf(attr);
  const zi = z >= 0 ? z : 0;
  const ai = a >= 0 ? a : 0;
  return GRADE_BALANCE_KEYS[zi * 3 + ai];
}

/**
 * 12 支滑杆的量纲：前 6 支与高光/阴影 −100…100；黑白场 0…50；暗角强度 −100…100；暗角范围 0…100。
 * `scale` 是 PrintSlider 的「引擎值 = scale × UI 值」约定；这里 UI 值就是引擎值，所以 1。
 */
export const GRADE_SPECS: GradeParamSpec[] = [
  {
    key: 'temperature',
    label: '温度',
    unit: '',
    min: -100,
    max: 100,
    step: 1,
    majorStep: 10,
    decimals: 0,
    scale: 1
  },
  {
    key: 'tint',
    label: '色调',
    unit: '',
    min: -100,
    max: 100,
    step: 1,
    majorStep: 10,
    decimals: 0,
    scale: 1
  },
  {
    key: 'contrast',
    label: '对比',
    unit: '',
    min: -100,
    max: 100,
    step: 1,
    majorStep: 10,
    decimals: 0,
    scale: 1
  },
  {
    key: 'brightness',
    label: '亮度',
    unit: '',
    min: -100,
    max: 100,
    step: 1,
    majorStep: 10,
    decimals: 0,
    scale: 1
  },
  {
    key: 'saturation',
    label: '饱和',
    unit: '',
    min: -100,
    max: 100,
    step: 1,
    majorStep: 10,
    decimals: 0,
    scale: 1
  },
  {
    key: 'vibrance',
    label: '鲜艳度',
    unit: '',
    min: -100,
    max: 100,
    step: 1,
    majorStep: 10,
    decimals: 0,
    scale: 1
  },
  {
    key: 'black_point',
    label: '黑场',
    unit: '',
    min: 0,
    max: 50,
    step: 1,
    majorStep: 10,
    decimals: 0,
    scale: 1
  },
  {
    key: 'white_point',
    label: '白场',
    unit: '',
    min: 0,
    max: 50,
    step: 1,
    majorStep: 10,
    decimals: 0,
    scale: 1
  },
  {
    key: 'vignette',
    label: '暗角',
    unit: '',
    min: -100,
    max: 100,
    step: 1,
    majorStep: 10,
    decimals: 0,
    scale: 1
  },
  {
    key: 'vignette_mid',
    label: '暗角范围',
    unit: '',
    min: 0,
    max: 100,
    step: 1,
    majorStep: 10,
    decimals: 0,
    scale: 1
  },
  {
    key: 'highlights',
    label: '高光',
    unit: '',
    min: -100,
    max: 100,
    step: 1,
    majorStep: 10,
    decimals: 0,
    scale: 1
  },
  {
    key: 'shadows',
    label: '阴影',
    unit: '',
    min: -100,
    max: 100,
    step: 1,
    majorStep: 10,
    decimals: 0,
    scale: 1
  }
];

/** 4 区平衡的 12 条滑杆定义（顺序 = `GRADE_BALANCE_KEYS` = native 下标 12…23）。 */
export const BALANCE_SPECS: GradeParamSpec[] = [
  { key: 'balance_hue_master', label: '全局 · 色相', unit: '°', min: 0, max: 360, step: 1, majorStep: 30, decimals: 0, scale: 1 },
  { key: 'balance_sat_master', label: '全局 · 饱和', unit: '', min: 0, max: 100, step: 1, majorStep: 10, decimals: 0, scale: 1 },
  { key: 'balance_lum_master', label: '全局 · 明暗', unit: '', min: -100, max: 100, step: 1, majorStep: 10, decimals: 0, scale: 1 },
  { key: 'balance_hue_shadows', label: '阴影 · 色相', unit: '°', min: 0, max: 360, step: 1, majorStep: 30, decimals: 0, scale: 1 },
  { key: 'balance_sat_shadows', label: '阴影 · 饱和', unit: '', min: 0, max: 100, step: 1, majorStep: 10, decimals: 0, scale: 1 },
  { key: 'balance_lum_shadows', label: '阴影 · 明暗', unit: '', min: -100, max: 100, step: 1, majorStep: 10, decimals: 0, scale: 1 },
  { key: 'balance_hue_midtones', label: '中间调 · 色相', unit: '°', min: 0, max: 360, step: 1, majorStep: 30, decimals: 0, scale: 1 },
  { key: 'balance_sat_midtones', label: '中间调 · 饱和', unit: '', min: 0, max: 100, step: 1, majorStep: 10, decimals: 0, scale: 1 },
  { key: 'balance_lum_midtones', label: '中间调 · 明暗', unit: '', min: -100, max: 100, step: 1, majorStep: 10, decimals: 0, scale: 1 },
  { key: 'balance_hue_highlights', label: '高光 · 色相', unit: '°', min: 0, max: 360, step: 1, majorStep: 30, decimals: 0, scale: 1 },
  { key: 'balance_sat_highlights', label: '高光 · 饱和', unit: '', min: 0, max: 100, step: 1, majorStep: 10, decimals: 0, scale: 1 },
  { key: 'balance_lum_highlights', label: '高光 · 明暗', unit: '', min: -100, max: 100, step: 1, majorStep: 10, decimals: 0, scale: 1 }
];

/** 键 → 定义；查不到退第一支（页面不用判空）。基础 12 支与平衡 12 支都要能查到。 */
export function gradeSpecOf(key: GradeKey): GradeParamSpec {
  for (let i = 0; i < GRADE_SPECS.length; i++) {
    if (GRADE_SPECS[i].key === key) return GRADE_SPECS[i];
  }
  for (let i = 0; i < BALANCE_SPECS.length; i++) {
    if (BALANCE_SPECS[i].key === key) return BALANCE_SPECS[i];
  }
  return GRADE_SPECS[0];
}

/** 取一支的值（缺字段按中性读，老快照不做迁移也能跑）。 */
export function getGrade(params: GradeParams, key: GradeKey): number {
  if (key === 'temperature') return params.temperature;
  if (key === 'tint') return params.tint;
  if (key === 'contrast') return params.contrast;
  if (key === 'brightness') return params.brightness;
  if (key === 'saturation') return params.saturation;
  if (key === 'vibrance') return params.vibrance;
  if (key === 'black_point') return params.black_point;
  if (key === 'white_point') return params.white_point;
  if (key === 'vignette') return params.vignette;
  if (key === 'vignette_mid') return params.vignette_mid;
  if (key === 'highlights') return params.highlights;
  if (key === 'shadows') return params.shadows;
  // v0.59.17：4 区平衡 12 项逐个显式分支。★ 不许再写「未知 → 某一支」的末位兜底：
  // 漏一个键会让拖平衡滑杆改到别的参数，而且编译期、运行期都不报错。
  if (key === 'balance_hue_master') return params.balance_hue_master;
  if (key === 'balance_sat_master') return params.balance_sat_master;
  if (key === 'balance_lum_master') return params.balance_lum_master;
  if (key === 'balance_hue_shadows') return params.balance_hue_shadows;
  if (key === 'balance_sat_shadows') return params.balance_sat_shadows;
  if (key === 'balance_lum_shadows') return params.balance_lum_shadows;
  if (key === 'balance_hue_midtones') return params.balance_hue_midtones;
  if (key === 'balance_sat_midtones') return params.balance_sat_midtones;
  if (key === 'balance_lum_midtones') return params.balance_lum_midtones;
  if (key === 'balance_hue_highlights') return params.balance_hue_highlights;
  if (key === 'balance_sat_highlights') return params.balance_sat_highlights;
  if (key === 'balance_lum_highlights') return params.balance_lum_highlights;
  // 联合类型之外的值（手改 JSON）：给中性 0，绝不回落到某个真实参数。
  return 0;
}

/**
 * 各键的中性值：前 6 支与暗角是 0，**暗角范围是 50**。
 * 老快照缺这个键时 `getGrade` 会读到 `undefined`，`clampGrade` 再按中性补——
 * 但「中性」对 `vignette_mid` 不是 0，所以这里给一处显式的真值。
 */
export function neutralOf(key: GradeKey): number {
  return key === 'vignette_mid' ? 50 : 0;
}

/** 夹取 + 吸到 step。范围外的值不报错：滑杆本来就拖不出去，这里只防 Recipe / 旧工程。
 * ★ 非数字落回该键的**中性值**（`neutralOf`），不是 0——否则老配方缺 `vignette_mid`
 *   时会被读成 0（= 暗角从最中心开始），一打开旧工程暗角范围就跳到端点。
 */
export function clampGrade(key: GradeKey, value: number): number {
  const spec = gradeSpecOf(key);
  const v = Number.isFinite(value) ? value : neutralOf(key);
  if (v <= spec.min) return spec.min;
  if (v >= spec.max) return spec.max;
  const snapped = Math.round(v / spec.step) * spec.step;
  return snapped;
}

/** 只改一支，返回**新的完整对象**（快照 / 撤销都靠不可变，别原地改）。 */
export function withGrade(params: GradeParams, key: GradeKey, value: number): GradeParams {
  const v = clampGrade(key, value);
  const next: GradeParams = {
    temperature: params.temperature,
    tint: params.tint,
    contrast: params.contrast,
    brightness: params.brightness,
    saturation: params.saturation,
    vibrance: params.vibrance,
    black_point: params.black_point,
    white_point: params.white_point,
    vignette: params.vignette,
    vignette_mid: params.vignette_mid,
    highlights: params.highlights,
    shadows: params.shadows,
    balance_hue_master: params.balance_hue_master,
    balance_sat_master: params.balance_sat_master,
    balance_lum_master: params.balance_lum_master,
    balance_hue_shadows: params.balance_hue_shadows,
    balance_sat_shadows: params.balance_sat_shadows,
    balance_lum_shadows: params.balance_lum_shadows,
    balance_hue_midtones: params.balance_hue_midtones,
    balance_sat_midtones: params.balance_sat_midtones,
    balance_lum_midtones: params.balance_lum_midtones,
    balance_hue_highlights: params.balance_hue_highlights,
    balance_sat_highlights: params.balance_sat_highlights,
    balance_lum_highlights: params.balance_lum_highlights
  };
  // 24 个键逐个显式分支（不写末位兜底，理由同 `getGrade`）。
  if (key === 'temperature') next.temperature = v;
  else if (key === 'tint') next.tint = v;
  else if (key === 'contrast') next.contrast = v;
  else if (key === 'brightness') next.brightness = v;
  else if (key === 'saturation') next.saturation = v;
  else if (key === 'vibrance') next.vibrance = v;
  else if (key === 'black_point') next.black_point = v;
  else if (key === 'white_point') next.white_point = v;
  else if (key === 'vignette') next.vignette = v;
  else if (key === 'vignette_mid') next.vignette_mid = v;
  else if (key === 'highlights') next.highlights = v;
  else if (key === 'shadows') next.shadows = v;
  else if (key === 'balance_hue_master') next.balance_hue_master = v;
  else if (key === 'balance_sat_master') next.balance_sat_master = v;
  else if (key === 'balance_lum_master') next.balance_lum_master = v;
  else if (key === 'balance_hue_shadows') next.balance_hue_shadows = v;
  else if (key === 'balance_sat_shadows') next.balance_sat_shadows = v;
  else if (key === 'balance_lum_shadows') next.balance_lum_shadows = v;
  else if (key === 'balance_hue_midtones') next.balance_hue_midtones = v;
  else if (key === 'balance_sat_midtones') next.balance_sat_midtones = v;
  else if (key === 'balance_lum_midtones') next.balance_lum_midtones = v;
  else if (key === 'balance_hue_highlights') next.balance_hue_highlights = v;
  else if (key === 'balance_sat_highlights') next.balance_sat_highlights = v;
  else if (key === 'balance_lum_highlights') next.balance_lum_highlights = v;
  return next;
}

/**
 * 基础组（`GRADE_BASE_KEYS`，索引 0…11）是否全中性。基础的「重置」只清这一组；
 * 4 区平衡另起一组（索引 12…23），`isNeutralGrade` 判全部、这里只判基础，两者不能混用。
 * ★ 用 `clampGrade` 读：老快照缺键时按该键中性值补（`vignette_mid` → 50），不会误判成「改过」。
 */
export function isNeutralGradeBase(params: GradeParams): boolean {
  for (let i = 0; i < GRADE_BASE_KEYS.length; i++) {
    const key = GRADE_BASE_KEYS[i];
    if (Math.abs(clampGrade(key, getGrade(params, key)) - neutralOf(key)) >= 1e-6) return false;
  }
  return true;
}

/**
 * 全项全中性才算中性：基础 12 支 + 4 区平衡 12 项。`isNeutralGradeBase` 保持只判基础，
 * 基础的「重置」才不会清掉平衡。
 * ★ `vignette_mid` 偏离 50 也算「改过」，即使暗角强度是 0（此时它不改变任何像素）。
 *   这与 `sourceDirect.ets` 里「开关关着也照样比 `contrast_mask_*`」的既有口径一致：
 *   App 记的是「用户动过哪些参数」，native 的 `normalise()` 记的是「画面变没变」。
 * ★ 同理，「只拖平衡色相、sat 仍为 0」在 App 侧算改过（`isNeutralGrade=false`），
 *   native 侧 `normalise()` 仍判中性（色相不改变像素）——这是本轮有意保留的口径差异。
 */
export function isNeutralGrade(params: GradeParams): boolean {
  if (!isNeutralGradeBase(params)) return false;
  for (let i = 0; i < GRADE_BALANCE_KEYS.length; i++) {
    const key = GRADE_BALANCE_KEYS[i];
    if (Math.abs(clampGrade(key, getGrade(params, key)) - neutralOf(key)) >= 1e-6) return false;
  }
  return true;
}

/** 某一区（`master` / `shadows` / `midtones` / `highlights`）的 3 个键是否全中性。 */
export function isNeutralBalanceZone(params: GradeParams, zone: string): boolean {
  for (let a = 0; a < BALANCE_ATTRS.length; a++) {
    const key = balanceKeyOf(zone, BALANCE_ATTRS[a]);
    if (Math.abs(clampGrade(key, getGrade(params, key)) - neutralOf(key)) >= 1e-6) return false;
  }
  return true;
}

/** 只把某一区的 3 个键归中性，其余键原样（返回新对象）。 */
export function resetBalanceZone(params: GradeParams, zone: string): GradeParams {
  let next: GradeParams = params;
  for (let a = 0; a < BALANCE_ATTRS.length; a++) {
    next = withGrade(next, balanceKeyOf(zone, BALANCE_ATTRS[a]), neutralOf(balanceKeyOf(zone, BALANCE_ATTRS[a])));
  }
  return next;
}

/** 逐字段相等（1e-6）。提交去重与快照比较都用它。 */
export function sameGrade(a: GradeParams, b: GradeParams): boolean {
  return (
    Math.abs(a.temperature - b.temperature) < 1e-6 &&
    Math.abs(a.tint - b.tint) < 1e-6 &&
    Math.abs(a.contrast - b.contrast) < 1e-6 &&
    Math.abs(a.brightness - b.brightness) < 1e-6 &&
    Math.abs(a.saturation - b.saturation) < 1e-6 &&
    Math.abs(a.vibrance - b.vibrance) < 1e-6 &&
    Math.abs(a.black_point - b.black_point) < 1e-6 &&
    Math.abs(a.white_point - b.white_point) < 1e-6 &&
    Math.abs(a.vignette - b.vignette) < 1e-6 &&
    Math.abs(a.vignette_mid - b.vignette_mid) < 1e-6 &&
    Math.abs(a.highlights - b.highlights) < 1e-6 &&
    Math.abs(a.shadows - b.shadows) < 1e-6 &&
    Math.abs(a.balance_hue_master - b.balance_hue_master) < 1e-6 &&
    Math.abs(a.balance_sat_master - b.balance_sat_master) < 1e-6 &&
    Math.abs(a.balance_lum_master - b.balance_lum_master) < 1e-6 &&
    Math.abs(a.balance_hue_shadows - b.balance_hue_shadows) < 1e-6 &&
    Math.abs(a.balance_sat_shadows - b.balance_sat_shadows) < 1e-6 &&
    Math.abs(a.balance_lum_shadows - b.balance_lum_shadows) < 1e-6 &&
    Math.abs(a.balance_hue_midtones - b.balance_hue_midtones) < 1e-6 &&
    Math.abs(a.balance_sat_midtones - b.balance_sat_midtones) < 1e-6 &&
    Math.abs(a.balance_lum_midtones - b.balance_lum_midtones) < 1e-6 &&
    Math.abs(a.balance_hue_highlights - b.balance_hue_highlights) < 1e-6 &&
    Math.abs(a.balance_sat_highlights - b.balance_sat_highlights) < 1e-6 &&
    Math.abs(a.balance_lum_highlights - b.balance_lum_highlights) < 1e-6
  );
}

/**
 * NAPI 入参：定长 24 元数组，下标 = `GRADE_KEYS` 顺序（前 12 旧键 + 后 12 平衡）。
 * ★ native 的 `read_grade()` 仍收 6…23 个数（缺的键当中性），所以这个数组变长**不会**
 *   影响旧调用方；反过来，App 现在永远发 24 个，新键一次到位。
 * ★ 中性也照发不省：native 靠 `enabled` 短路，应用层不要在这里「省的传」——
 *   少传就不带调色，多传一次全中性是零成本的（那一位是 A1 的开关）。
 * ★ 循环 `GRADE_KEYS` 而不是手写 24 行：键表是唯一来源，加键时不会再漏下标。
 */
export function gradeToArray(params: GradeParams): number[] {
  const out: number[] = [];
  for (let i = 0; i < GRADE_KEYS.length; i++) {
    const key = GRADE_KEYS[i];
    out.push(clampGrade(key, getGrade(params, key)));
  }
  return out;
}

/** 全中性时返回长度 24 的数组（撤销回中性走这条，画面才会逐字节归位）。索引 9 = 50。 */
export function neutralGradeArray(): number[] {
  const out: number[] = [];
  for (let i = 0; i < GRADE_KEYS.length; i++) out.push(neutralOf(GRADE_KEYS[i]));
  return out;
}

/**
 * 增量序列化：只放非中性项，中性返回 `{}`。
 * ★ 为什么不是整份 6 个键：配方文件是给人看的（也方便 diff），且老版本读到未知键会忽略。
 */
export function gradeDelta(next: GradeParams, prev: GradeParams): string {
  const parts: string[] = [];
  for (let i = 0; i < GRADE_KEYS.length; i++) {
    const key = GRADE_KEYS[i];
    const a = clampGrade(key, getGrade(next, key));
    const b = clampGrade(key, getGrade(prev, key));
    if (Math.abs(a - b) < 1e-6) continue;
    parts.push(`"${key}":${a.toFixed(1)}`);
  }
  return '{' + parts.join(',') + '}';
}

/** 落盘用的那份：相对中性。全中性时是 `{}`（配方里省掉整块）。 */
export function gradeJson(params: GradeParams): string {
  return gradeDelta(params, NEUTRAL_GRADE);
}

/**
 * 读回：`recipe.json` 里可能没有 `grade` 键（v0.35.0 之前写的工程），也可能是脏值。
 * ★ 缺键 / null / 字段缺失 / NaN 一律按中性补，绝不抛——升级用户不该因为一个键崩。
 */
export function parseGrade(raw: GradeParams | null | undefined): GradeParams {
  if (raw === null || raw === undefined) return NEUTRAL_GRADE;
  // 字段不是 number（手改的 JSON、别的版本写的）时 `clampGrade` 会当成该键的中性值。
  return {
    temperature: clampGrade('temperature', getGrade(raw, 'temperature')),
    tint: clampGrade('tint', getGrade(raw, 'tint')),
    contrast: clampGrade('contrast', getGrade(raw, 'contrast')),
    brightness: clampGrade('brightness', getGrade(raw, 'brightness')),
    saturation: clampGrade('saturation', getGrade(raw, 'saturation')),
    vibrance: clampGrade('vibrance', getGrade(raw, 'vibrance')),
    black_point: clampGrade('black_point', getGrade(raw, 'black_point')),
    white_point: clampGrade('white_point', getGrade(raw, 'white_point')),
    vignette: clampGrade('vignette', getGrade(raw, 'vignette')),
    vignette_mid: clampGrade('vignette_mid', getGrade(raw, 'vignette_mid')),
    highlights: clampGrade('highlights', getGrade(raw, 'highlights')),
    shadows: clampGrade('shadows', getGrade(raw, 'shadows')),
    // v0.59.17：老配方没有这 12 个键，`getGrade` 读到 undefined，`clampGrade` 按中性补 0。
    balance_hue_master: clampGrade('balance_hue_master', getGrade(raw, 'balance_hue_master')),
    balance_sat_master: clampGrade('balance_sat_master', getGrade(raw, 'balance_sat_master')),
    balance_lum_master: clampGrade('balance_lum_master', getGrade(raw, 'balance_lum_master')),
    balance_hue_shadows: clampGrade('balance_hue_shadows', getGrade(raw, 'balance_hue_shadows')),
    balance_sat_shadows: clampGrade('balance_sat_shadows', getGrade(raw, 'balance_sat_shadows')),
    balance_lum_shadows: clampGrade('balance_lum_shadows', getGrade(raw, 'balance_lum_shadows')),
    balance_hue_midtones: clampGrade('balance_hue_midtones', getGrade(raw, 'balance_hue_midtones')),
    balance_sat_midtones: clampGrade('balance_sat_midtones', getGrade(raw, 'balance_sat_midtones')),
    balance_lum_midtones: clampGrade('balance_lum_midtones', getGrade(raw, 'balance_lum_midtones')),
    balance_hue_highlights: clampGrade('balance_hue_highlights', getGrade(raw, 'balance_hue_highlights')),
    balance_sat_highlights: clampGrade('balance_sat_highlights', getGrade(raw, 'balance_sat_highlights')),
    balance_lum_highlights: clampGrade('balance_lum_highlights', getGrade(raw, 'balance_lum_highlights'))
  };
}

/**
 * 滑杆右侧的文字。
 * - 前 6 支、暗角强度、高光、阴影：带符号 `+12` / `−5` / `0`；
 * - 黑场 / 白场 / 暗角范围、平衡的色相 / 饱和：**无符号**整数（`0` / `12` / `50`）——
 *   它们没有负半轴，写个 `+` 只会让人以为是增量；
 * - 平衡的明暗：有符号（与高光 / 阴影同口径）。
 */
export function formatGrade(key: GradeKey, value: number): string {
  const v = clampGrade(key, value);
  const unsigned = key === 'black_point' || key === 'white_point' || key === 'vignette_mid' ||
    key.indexOf('balance_hue_') === 0 || key.indexOf('balance_sat_') === 0;
  if (unsigned) {
    return Math.abs(v) < 0.5 ? '0' : v.toFixed(0);
  }
  if (Math.abs(v) < 0.5) return '0';
  const sign = v > 0 ? '+' : '−';
  return sign + Math.abs(v).toFixed(0);
}

// ===========================================================================
// LGG —— Lift / Gamma / Gain 三色轮（Sprint B2-1 / v0.38.0）
// ===========================================================================
//
// ★ 与上面 6 支的区别：那 6 支是**全局**参数（−100…100，0 = 中性），LGG 是**逐通道**的
//   9 个数，中性不是 0 而是「lift 0 / gamma 1 / gain 1」。所以单独一套类型与函数，
//   不塞进 `GradeParams`——塞进去 `isNeutralGrade`/`gradeToArray` 的 ABI 全乱。
// ★ 存的是**引擎量纲**（native）：lift ±0.25、gamma/gain 0.5…2.0。UI 的 −100…100 只是
//   一个软化映射（`lggValueToUi` / `lggUiToValue`），映射写在这里一处，滑杆只认 UI 值。
// ★ 顺序即 ABI：liftR, liftG, liftB, gammaR, gammaG, gammaB, gainR, gainG, gainB
//   = native `read_lgg()` 的下标顺序 = `lggToArray()`。

/** 三组（也是 chip 上的三个标签）。 */
export type LggGroup = 'lift' | 'gamma' | 'gain';

/** 9 个参数键：组 × 通道。 */
export type LggKey =
  | 'liftR' | 'liftG' | 'liftB'
  | 'gammaR' | 'gammaG' | 'gammaB'
  | 'gainR' | 'gainG' | 'gainB';

/** LGG 参数（引擎量纲，见文件头）。 */
export interface LggParams {
  liftR: number;
  liftG: number;
  liftB: number;
  gammaR: number;
  gammaG: number;
  gammaB: number;
  gainR: number;
  gainG: number;
  gainB: number;
}

/** 滑杆定义：UI 量纲 −100…100，附带组与通道（deck 要按组取三支）。 */
export interface LggParamSpec extends SliderSpec {
  key: LggKey;
  group: LggGroup;
  channel: string;
}

/** 中性：lift 0 / gamma 1 / gain 1。**别原地改它**——快照按字段浅拷贝。 */
export const NEUTRAL_LGG: LggParams = {
  liftR: 0,
  liftG: 0,
  liftB: 0,
  gammaR: 1,
  gammaG: 1,
  gammaB: 1,
  gainR: 1,
  gainG: 1,
  gainB: 1
};

/** UI 顺序 = native 下标顺序（`lggToArray` 按这个表走）。 */
export const LGG_KEYS: LggKey[] = [
  'liftR', 'liftG', 'liftB',
  'gammaR', 'gammaG', 'gammaB',
  'gainR', 'gainG', 'gainB'
];

/** chip 顺序：Lift → Gamma → Gain。 */
export const LGG_GROUP_KEYS: LggGroup[] = ['lift', 'gamma', 'gain'];

/** chip 标签（短，44 vp 的窄 chip 也放得下）。 */
export const LGG_GROUP_LABELS: string[] = ['Lift', 'Gamma', 'Gain'];

/** 中文名（说明文案 / 重置按钮的组名）。 */
export const LGG_GROUP_ZH: string[] = ['提升', '伽马', '增益'];

/** 引擎量纲范围（native 侧 `read_lgg` 会再夹一次，双保险）。 */
export const LGG_LIFT_LIMIT = 0.25;
export const LGG_GAMMA_MIN = 0.5;
export const LGG_GAMMA_MAX = 2.0;
export const LGG_GAIN_MIN = 0.5;
export const LGG_GAIN_MAX = 2.0;

/** UI 量纲：−100…100，step 1。lift 1 单位 = 0.0025；gamma/gain 1 单位 = 2^(1/100)。 */
export const LGG_UI_MIN = -100;
export const LGG_UI_MAX = 100;
export const LGG_UI_STEP = 1;

/** lift 的 UI→native 系数（−100…100 ⇄ ±0.25）。 */
const LGG_LIFT_STEP = 0.0025;

/** 9 支滑杆的量纲（PrintSlider 只认这个）。 */
export const LGG_SPECS: LggParamSpec[] = [
  { key: 'liftR', label: 'Lift R', channel: 'R', group: 'lift', unit: '',
    min: LGG_UI_MIN, max: LGG_UI_MAX, step: 1, majorStep: 25, decimals: 0, scale: 1 },
  { key: 'liftG', label: 'Lift G', channel: 'G', group: 'lift', unit: '',
    min: LGG_UI_MIN, max: LGG_UI_MAX, step: 1, majorStep: 25, decimals: 0, scale: 1 },
  { key: 'liftB', label: 'Lift B', channel: 'B', group: 'lift', unit: '',
    min: LGG_UI_MIN, max: LGG_UI_MAX, step: 1, majorStep: 25, decimals: 0, scale: 1 },
  { key: 'gammaR', label: 'Gamma R', channel: 'R', group: 'gamma', unit: '',
    min: LGG_UI_MIN, max: LGG_UI_MAX, step: 1, majorStep: 25, decimals: 0, scale: 1 },
  { key: 'gammaG', label: 'Gamma G', channel: 'G', group: 'gamma', unit: '',
    min: LGG_UI_MIN, max: LGG_UI_MAX, step: 1, majorStep: 25, decimals: 0, scale: 1 },
  { key: 'gammaB', label: 'Gamma B', channel: 'B', group: 'gamma', unit: '',
    min: LGG_UI_MIN, max: LGG_UI_MAX, step: 1, majorStep: 25, decimals: 0, scale: 1 },
  { key: 'gainR', label: 'Gain R', channel: 'R', group: 'gain', unit: '',
    min: LGG_UI_MIN, max: LGG_UI_MAX, step: 1, majorStep: 25, decimals: 0, scale: 1 },
  { key: 'gainG', label: 'Gain G', channel: 'G', group: 'gain', unit: '',
    min: LGG_UI_MIN, max: LGG_UI_MAX, step: 1, majorStep: 25, decimals: 0, scale: 1 },
  { key: 'gainB', label: 'Gain B', channel: 'B', group: 'gain', unit: '',
    min: LGG_UI_MIN, max: LGG_UI_MAX, step: 1, majorStep: 25, decimals: 0, scale: 1 }
];

/** 每组三支（deck 里那一行 R/G/B）。 */
export function lggSpecsOfGroup(group: LggGroup): LggParamSpec[] {
  const out: LggParamSpec[] = [];
  for (let i = 0; i < LGG_SPECS.length; i++) {
    if (LGG_SPECS[i].group === group) out.push(LGG_SPECS[i]);
  }
  return out;
}

/** chip 标签 → 组（`Lift`/`Gamma`/`Gain`；不是这三者返回 ''）。 */
export function lggGroupOfLabel(label: string): LggGroup | '' {
  for (let i = 0; i < LGG_GROUP_LABELS.length; i++) {
    if (LGG_GROUP_LABELS[i] === label) return LGG_GROUP_KEYS[i];
  }
  return '';
}

/**
 * 调色页二级 chip 下标 → LGG 组（「分项重置」重置的是当前 chip 所在的那一组 R/G/B）。
 * 二级 chip 就是 `LGG_SPECS` 的顺序（Lift R/G/B、Gamma R/G/B、Gain R/G/B），直接读表，
 * 不靠「每组 3 个」的算术；越界 / 非有限数夹到首尾。
 */
export function lggGroupOfKnob(index: number): LggGroup {
  const n = LGG_SPECS.length;
  let i = Number.isFinite(index) ? Math.floor(index) : 0;
  if (i < 0) i = 0;
  if (i > n - 1) i = n - 1;
  return LGG_SPECS[i].group;
}

/** 键 → 组。 */
export function lggGroupOf(key: LggKey): LggGroup {
  if (key === 'liftR' || key === 'liftG' || key === 'liftB') return 'lift';
  if (key === 'gammaR' || key === 'gammaG' || key === 'gammaB') return 'gamma';
  return 'gain';
}

/** 组的中文名（`提升`/`伽马`/`增益`）。 */
export function lggGroupName(group: LggGroup): string {
  for (let i = 0; i < LGG_GROUP_KEYS.length; i++) {
    if (LGG_GROUP_KEYS[i] === group) return LGG_GROUP_ZH[i];
  }
  return group;
}

/** 组的中性值：lift 0，其余 1。 */
export function lggNeutralValue(group: LggGroup): number {
  return group === 'lift' ? 0 : 1;
}

/** 9 支滑杆定义查表。 */
export function lggSpecOf(key: LggKey): LggParamSpec {
  for (let i = 0; i < LGG_SPECS.length; i++) {
    if (LGG_SPECS[i].key === key) return LGG_SPECS[i];
  }
  return LGG_SPECS[0];
}

/** 深拷贝 9 个字段（快照必须不可变）。 */
export function copyLgg(params: LggParams): LggParams {
  return {
    liftR: params.liftR,
    liftG: params.liftG,
    liftB: params.liftB,
    gammaR: params.gammaR,
    gammaG: params.gammaG,
    gammaB: params.gammaB,
    gainR: params.gainR,
    gainG: params.gainG,
    gainB: params.gainB
  };
}

/** 一份新的中性 LGG（每次新建，避免共享可变对象）。 */
export function neutralLgg(): LggParams {
  return copyLgg(NEUTRAL_LGG);
}

/** 按键取值。 */
export function getLgg(params: LggParams, key: LggKey): number {
  if (key === 'liftR') return params.liftR;
  if (key === 'liftG') return params.liftG;
  if (key === 'liftB') return params.liftB;
  if (key === 'gammaR') return params.gammaR;
  if (key === 'gammaG') return params.gammaG;
  if (key === 'gammaB') return params.gammaB;
  if (key === 'gainR') return params.gainR;
  if (key === 'gainG') return params.gainG;
  return params.gainB;
}

/** 4 位小数（= 0.0001 的格），保证 native 值与序列化往返稳定。 */
function quantiseLgg(v: number): number {
  return Math.round(v * 10000) / 10000;
}

/** 有限数判定：字符串 / NaN / ±Infinity 一律 false（脏 JSON 走中性）。 */
function lggIsNumber(v: number): boolean {
  return Number.isFinite(v);
}

/**
 * native → UI：lift 线性放大 400 倍，gamma/gain 走 `100·log2(v)`。
 * 结果吸到整数并夹到 ±100 —— 滑杆读数永远是整数，撤销/重开不会出现 −0.0001 的抖动。
 */
export function lggValueToUi(key: LggKey, native: number): number {
  const group = lggGroupOf(key);
  if (!lggIsNumber(native)) return 0;
  let ui = 0;
  if (group === 'lift') {
    ui = native / LGG_LIFT_STEP;
  } else {
    const v = native < 1e-4 ? 1e-4 : native;
    ui = 100 * Math.log2(v);
  }
  const r = Math.round(ui);
  if (r < LGG_UI_MIN) return LGG_UI_MIN;
  if (r > LGG_UI_MAX) return LGG_UI_MAX;
  return r;
}

/** UI → native（含夹取 + 吸到整数 UI 步 + 4 位小数量化）。 */
export function lggUiToValue(key: LggKey, ui: number): number {
  const group = lggGroupOf(key);
  let u = lggIsNumber(ui) ? Math.round(ui) : 0;
  if (u < LGG_UI_MIN) u = LGG_UI_MIN;
  if (u > LGG_UI_MAX) u = LGG_UI_MAX;
  if (group === 'lift') return quantiseLgg(u * LGG_LIFT_STEP);
  return quantiseLgg(Math.pow(2, u / 100));
}

/** 夹到引擎范围并吸回 UI 网格（`parseLgg` 与 `withLgg` 共用）。 */
export function clampLgg(key: LggKey, native: number): number {
  const group = lggGroupOf(key);
  if (!lggIsNumber(native)) return lggNeutralValue(group);
  let lo = -LGG_LIFT_LIMIT;
  let hi = LGG_LIFT_LIMIT;
  if (group === 'gamma') {
    lo = LGG_GAMMA_MIN;
    hi = LGG_GAMMA_MAX;
  } else if (group === 'gain') {
    lo = LGG_GAIN_MIN;
    hi = LGG_GAIN_MAX;
  }
  const c = native < lo ? lo : (native > hi ? hi : native);
  return lggUiToValue(key, lggValueToUi(key, c));
}

/** 改一支（native 量纲），返回新对象。 */
export function withLgg(params: LggParams, key: LggKey, native: number): LggParams {
  const next = copyLgg(params);
  const v = clampLgg(key, native);
  if (key === 'liftR') {
    next.liftR = v;
  } else if (key === 'liftG') {
    next.liftG = v;
  } else if (key === 'liftB') {
    next.liftB = v;
  } else if (key === 'gammaR') {
    next.gammaR = v;
  } else if (key === 'gammaG') {
    next.gammaG = v;
  } else if (key === 'gammaB') {
    next.gammaB = v;
  } else if (key === 'gainR') {
    next.gainR = v;
  } else if (key === 'gainG') {
    next.gainG = v;
  } else {
    next.gainB = v;
  }
  return next;
}

/** 改一支（UI 量纲 −100…100）——滑杆走这条。 */
export function withLggUi(params: LggParams, key: LggKey, ui: number): LggParams {
  return withLgg(params, key, lggUiToValue(key, ui));
}

/** 「重置本组」：只把这一组的 R/G/B 打回中性，返回新对象。 */
export function resetLggGroup(params: LggParams, group: LggGroup): LggParams {
  const next = copyLgg(params);
  const n = lggNeutralValue(group);
  if (group === 'lift') {
    next.liftR = n;
    next.liftG = n;
    next.liftB = n;
  } else if (group === 'gamma') {
    next.gammaR = n;
    next.gammaG = n;
    next.gammaB = n;
  } else {
    next.gainR = n;
    next.gainG = n;
    next.gainB = n;
  }
  return next;
}

/** 该组是否已经是中性（「重置本组」可以置灰）。 */
export function isNeutralLggGroup(params: LggParams, group: LggGroup): boolean {
  const specs = lggSpecsOfGroup(group);
  for (let i = 0; i < specs.length; i++) {
    const key = specs[i].key;
    const n = lggNeutralValue(group);
    if (Math.abs(getLgg(params, key) - n) >= 1e-4) return false;
  }
  return true;
}

/** 全中性 = 恒等（A1 的前提：中性时 native 走旧字节路径）。 */
export function isNeutralLgg(params: LggParams): boolean {
  for (let i = 0; i < LGG_KEYS.length; i++) {
    const key = LGG_KEYS[i];
    const n = lggNeutralValue(lggGroupOf(key));
    if (Math.abs(getLgg(params, key) - n) >= 1e-4) return false;
  }
  return true;
}

/** 两份 LGG 是否等价（1e-4 = 最小 UI 一步的十分之一以下）。 */
export function sameLgg(a: LggParams, b: LggParams): boolean {
  for (let i = 0; i < LGG_KEYS.length; i++) {
    const key = LGG_KEYS[i];
    if (Math.abs(clampLgg(key, getLgg(a, key)) - clampLgg(key, getLgg(b, key))) >= 1e-4) {
      return false;
    }
  }
  return true;
}

/** 唯一的 native 桥：长度 9，顺序 = `LGG_KEYS` = `read_lgg()` 下标。 */
export function lggToArray(params: LggParams): number[] {
  const out: number[] = [];
  for (let i = 0; i < LGG_KEYS.length; i++) {
    out.push(clampLgg(LGG_KEYS[i], getLgg(params, LGG_KEYS[i])));
  }
  return out;
}

/** 全中性数组 `[0,0,0, 1,1,1, 1,1,1]`（旧调用方只传 6 个数时的等价物）。 */
export function neutralLggArray(): number[] {
  return [0, 0, 0, 1, 1, 1, 1, 1, 1];
}

/** 增量序列化：只放非中性项，全中性返回 `{}`（与 `gradeJson` 同一个约定）。 */
export function lggJson(params: LggParams): string {
  const parts: string[] = [];
  for (let i = 0; i < LGG_KEYS.length; i++) {
    const key = LGG_KEYS[i];
    const n = lggNeutralValue(lggGroupOf(key));
    const v = clampLgg(key, getLgg(params, key));
    if (Math.abs(v - n) < 1e-6) continue;
    parts.push(`"${key}":${v.toFixed(4)}`);
  }
  return '{' + parts.join(',') + '}';
}

/**
 * 读回：老配方没有 `lgg` 键，或只写了一部分键 / 脏值 → 缺的按中性补，绝不抛。
 * ★ 与 `parseGrade` 同一条约定：升级用户不该因为一个键崩。
 */
export function parseLgg(raw: LggParams | null | undefined): LggParams {
  if (raw === null || raw === undefined) return neutralLgg();
  return {
    liftR: clampLgg('liftR', getLgg(raw, 'liftR')),
    liftG: clampLgg('liftG', getLgg(raw, 'liftG')),
    liftB: clampLgg('liftB', getLgg(raw, 'liftB')),
    gammaR: clampLgg('gammaR', getLgg(raw, 'gammaR')),
    gammaG: clampLgg('gammaG', getLgg(raw, 'gammaG')),
    gammaB: clampLgg('gammaB', getLgg(raw, 'gammaB')),
    gainR: clampLgg('gainR', getLgg(raw, 'gainR')),
    gainG: clampLgg('gainG', getLgg(raw, 'gainG')),
    gainB: clampLgg('gainB', getLgg(raw, 'gainB'))
  };
}

/** 滑杆右侧的文字（UI 量纲）：`+12` / `−5` / `0`。 */
export function formatLggUi(key: LggKey, native: number): string {
  const ui = lggValueToUi(key, native);
  if (ui === 0) return '0';
  const sign = ui > 0 ? '+' : '−';
  return sign + Math.abs(ui).toFixed(0);
}

// ===========================================================================
// 曲线 —— 主曲线 RGB + 三条单通道（Sprint B2-2 / v0.39.0，v0.42.0 支持 X 拖动）
// ===========================================================================
//
// ★ 数据结构：每通道 5 个控制点，**x 与 y 都能改**，按 `[x0,y0, x1,y1, …, x4,y4]`
//   交错存放（长度 10）。为什么不写成 5 个 `{x,y}` 对象：数组是 ArkTS/JSON/native
//   三处都能直接穿的形状，`curveToArray()` 也不用拆字段；对象还要担心深拷贝丢引用。
// ★ 为什么仍然只有 5 个控制点：求值还是一次分段线性插值，可以**直接编译进 native
//   那张 3×4096 LUT**（`grade_kernel.h#make_lut`），每像素仍然只有一次采样。
// ★ x 的约束：首点恒 0、末点恒 1（只能上下拖）；中间点严格单调，相邻至少
//   `CURVE_MIN_GAP`（0.05）。这样 `evalCurve()` 永远能按 x 找到唯一一段。
// ★ y 的约束：0…1 且随 x 非递减（不许回折）。首末点也可以上下拖（黑点/白点抬升），
//   native `read_curves()` 不再强制 y0=0 / y4=1，但同样做单调修正。
// ★ 向后兼容：老 `recipe.json` 的通道是 5 个纯 y（`[0, .25, .5, .75, 1]`）——
//   `clampCurve()` 见到长度 5 就按 `CURVE_X` 补齐 x，读回仍是同一条曲线。
// ★ native ABI（v0.55.0）：`curveToArray()` 输出 40 个数——每通道 5 个控制点的 (x, y) 交错，
//   x 原样下发，native 用与 `evalCurve()` 相同的公式求值。v0.39–v0.54 是 20 个数
//   （固定 x 上重采样的 y），横向拖过的点两侧会偏，见函数注释；native 仍收旧的 20 个数。
// ★ 顺序即 ABI：`curveToArray()` 是 rgb → r → g → b，与 native `read_curves()` 同序。

/** 每通道的控制点数。 */
export const CURVE_POINTS = 5;
/** 中性控制点的 x；老配方只有 y 时也按这个 x 读回。 */
export const CURVE_X: number[] = [0, 0.25, 0.5, 0.75, 1];
/** 相邻控制点的最小 x 间距（保证 x 严格单调、不会越过邻居）。 */
export const CURVE_MIN_GAP = 0.05;
/** 每通道数组长度：5 点 × (x, y) 交错 = 10。 */
export const CURVE_VALUES = CURVE_POINTS * 2;
/** 四个通道：主曲线（三通道同时）+ 三条单通道。 */
export type CurveChannel = 'rgb' | 'r' | 'g' | 'b';
/** 通道顺序 = `curveToArray()` = native `read_curves()` 的下标顺序。 */
export const CURVE_CHANNELS: CurveChannel[] = ['rgb', 'r', 'g', 'b'];
/** chip / 控件上的短标签。 */
export const CURVE_CHANNEL_LABELS: string[] = ['RGB', 'R', 'G', 'B'];
/** x / y 的量化格（0.001）：拖动与序列化都吸到这一格，往返不掉位。 */
const CURVE_QUANT = 1000;

/**
 * 四通道曲线。每个数组恰好 10 个数：`[x0,y0, x1,y1, …, x4,y4]`。
 * ★ 为什么不写成 20 个具名字段：通道数以后可能加（比如亮/暗分离），
 *   数组 + 通道表只改两处；具名字段要改 20 处，还要在三个地方同步下标。
 */
export interface CurvesParams {
  rgb: number[];
  r: number[];
  g: number[];
  b: number[];
}

/** 一条中性曲线（y = x）。每次新建，避免共享可变数组。 */
export function neutralCurve(): number[] {
  const out: number[] = [];
  for (let i = 0; i < CURVE_POINTS; i++) {
    out.push(CURVE_X[i]);
    out.push(CURVE_X[i]);
  }
  return out;
}

/** 四通道全中性。**别原地改它**——快照按字段浅拷贝。 */
export function neutralCurves(): CurvesParams {
  return {
    rgb: neutralCurve(),
    r: neutralCurve(),
    g: neutralCurve(),
    b: neutralCurve()
  };
}

/** 取一个通道的曲线（未知通道退主曲线，页面不用判空）。 */
export function curveOf(params: CurvesParams, ch: CurveChannel): number[] {
  if (ch === 'r') return params.r;
  if (ch === 'g') return params.g;
  if (ch === 'b') return params.b;
  return params.rgb;
}

/**
 * 夹取 + 单调修正 —— **唯一的曲线写入口**。
 * 规则：长度 5 的旧数组按 `CURVE_X` 补 x；否则按 `[x,y,…]` 读。
 * NaN/Inf → 该点的中性值；(x,y) 都夹到 0…1 并吸到 1/1000；x0=0、x4=1；
 * 中间点 x 夹进邻居之间（相邻至少 GAP）；y 从左到右抬到 ≥ 前一点。
 * ★ x 先右→左压回、再左→右补齐：这样「把点拖过右邻居」时被右邻居夹住，
 *   而不是把右邻居一起推走；两次扫描后仍然严格单调且都在 [0,1]。
 */
export function clampCurve(points: number[]): number[] {
  const legacy = Array.isArray(points) && points.length === CURVE_POINTS;
  const shaped = Array.isArray(points) && (legacy || points.length >= CURVE_VALUES);
  const xs: number[] = [];
  const ys: number[] = [];
  for (let i = 0; i < CURVE_POINTS; i++) {
    const rawX = legacy ? CURVE_X[i] : (shaped ? points[i * 2] : CURVE_X[i]);
    const rawY = legacy ? points[i] : (shaped ? points[i * 2 + 1] : CURVE_X[i]);
    const x = Number.isFinite(rawX) ? rawX : CURVE_X[i];
    const y = Number.isFinite(rawY) ? rawY : CURVE_X[i];
    let qx = Math.round(x * CURVE_QUANT) / CURVE_QUANT;
    let qy = Math.round(y * CURVE_QUANT) / CURVE_QUANT;
    if (qx < 0) qx = 0;
    if (qx > 1) qx = 1;
    if (qy < 0) qy = 0;
    if (qy > 1) qy = 1;
    xs.push(qx);
    ys.push(qy);
  }
  // x：首末锁定。先从右往左压回（拖动点被右邻居夹住），再从左往右补齐最小间距
  // （拖动点被左邻居夹住）；两次扫描后 x 严格递增且相邻 ≥ GAP。
  xs[0] = 0;
  xs[CURVE_POINTS - 1] = 1;
  for (let i = CURVE_POINTS - 2; i >= 1; i--) {
    const hi = xs[i + 1] - CURVE_MIN_GAP;
    if (xs[i] > hi) xs[i] = hi;
    if (xs[i] < 0) xs[i] = 0;
  }
  for (let i = 1; i < CURVE_POINTS - 1; i++) {
    const lo = xs[i - 1] + CURVE_MIN_GAP;
    if (xs[i] < lo) xs[i] = lo;
  }
  // y：前向单调（等于允许，形成平台）；两个端点也不再钉 0 / 1。
  for (let i = 1; i < CURVE_POINTS; i++) {
    if (ys[i] < ys[i - 1]) ys[i] = ys[i - 1];
  }
  const out: number[] = [];
  for (let i = 0; i < CURVE_POINTS; i++) {
    out.push(xs[i]);
    out.push(ys[i]);
  }
  return out;
}

/** 四通道一起夹（`parseCurves` / 快照回填走这条）。 */
export function clampCurves(params: CurvesParams): CurvesParams {
  return {
    rgb: clampCurve(params.rgb),
    r: clampCurve(params.r),
    g: clampCurve(params.g),
    b: clampCurve(params.b)
  };
}

/** 深拷贝（快照必须不可变）。 */
export function copyCurves(params: CurvesParams): CurvesParams {
  return { rgb: params.rgb.slice(), r: params.r.slice(), g: params.g.slice(), b: params.b.slice() };
}

/** 第 i 个控制点的 x（越界回落中性 x）。 */
function pointX(c: number[], i: number): number {
  return Number.isFinite(c[i * 2]) ? c[i * 2] : CURVE_X[i];
}

/** 第 i 个控制点的 y（越界回落中性 y）。 */
function pointY(c: number[], i: number): number {
  return Number.isFinite(c[i * 2 + 1]) ? c[i * 2 + 1] : CURVE_X[i];
}

/** 一条曲线是否中性（x = CURVE_X 且 y = x，容差 1e-6）。 */
export function isNeutralCurve(points: number[]): boolean {
  const c = clampCurve(points);
  for (let i = 0; i < CURVE_POINTS; i++) {
    if (Math.abs(pointX(c, i) - CURVE_X[i]) >= 1e-6) return false;
    if (Math.abs(pointY(c, i) - CURVE_X[i]) >= 1e-6) return false;
  }
  return true;
}

/** 四通道全中性 = 恒等（A1 的前提：中性时 native 走旧字节路径）。 */
export function isNeutralCurves(params: CurvesParams): boolean {
  return (
    isNeutralCurve(params.rgb) &&
    isNeutralCurve(params.r) &&
    isNeutralCurve(params.g) &&
    isNeutralCurve(params.b)
  );
}

/** 两条曲线是否等价（1e-6，= 量化格以下；x 与 y 都比）。 */
export function sameCurve(a: number[], b: number[]): boolean {
  const x = clampCurve(a);
  const y = clampCurve(b);
  for (let i = 0; i < CURVE_VALUES; i++) {
    if (Math.abs(x[i] - y[i]) >= 1e-6) return false;
  }
  return true;
}

/** 四通道逐条比较（`sameGrade`/`sameLgg` 的同一条约定）。 */
export function sameCurves(a: CurvesParams, b: CurvesParams): boolean {
  return (
    sameCurve(a.rgb, b.rgb) && sameCurve(a.r, b.r) && sameCurve(a.g, b.g) && sameCurve(a.b, b.b)
  );
}

/** 该通道是否被改过（chip「已改」着色 / 「重置本通道」置灰）。 */
export function isCurveTouched(params: CurvesParams, ch: CurveChannel): boolean {
  return !isNeutralCurve(curveOf(params, ch));
}

/**
 * 拖动一个控制点，返回**新的完整对象**。
 * v0.44.2：`x` 与 `y` 都是显式参数（原先 x 走模块级侧信道，已删除）。
 * 端点 x 恒 0 / 1（只动 y）；中间点 x 夹在左右邻居 ± `CURVE_MIN_GAP` 之内。
 * y 夹进左右邻居的 y 之间 ⇒ 输出永远单调，不会出现回折。
 */
export function withCurvePoint(
  params: CurvesParams,
  ch: CurveChannel,
  index: number,
  y: number,
  x?: number
): CurvesParams {
  const next = copyCurves(params);
  const pts = clampCurve(curveOf(next, ch));
  if (index < 0 || index >= CURVE_POINTS) return next;
  const end = index === 0 || index === CURVE_POINTS - 1;
  let xi = end ? CURVE_X[index] : pointX(pts, index);
  if (!end && x !== undefined && Number.isFinite(x)) xi = x;
  let yi = Number.isFinite(y) ? y : pointY(pts, index);
  const lo = index > 0 ? pointY(pts, index - 1) : 0;
  const hi = index < CURVE_POINTS - 1 ? pointY(pts, index + 1) : 1;
  if (yi < lo) yi = lo;
  if (yi > hi) yi = hi;
  const moved = pts.slice();
  moved[index * 2] = xi;
  moved[index * 2 + 1] = yi;
  // 再走一遍夹取：邻居本身可能是脏值（旧工程），这里一并兜住。
  const fixed = clampCurve(moved);
  if (ch === 'r') next.r = fixed;
  else if (ch === 'g') next.g = fixed;
  else if (ch === 'b') next.b = fixed;
  else next.rgb = fixed;
  return next;
}

/** 「重置本通道」：只把这一条打回中性，返回新对象。 */
export function resetCurve(params: CurvesParams, ch: CurveChannel): CurvesParams {
  const next = copyCurves(params);
  if (ch === 'r') next.r = neutralCurve();
  else if (ch === 'g') next.g = neutralCurve();
  else if (ch === 'b') next.b = neutralCurve();
  else next.rgb = neutralCurve();
  return next;
}

/**
 * 逐点线性求值：按控制点真实的 x 找段（x 可不等距），段内线性插值。
 * x 夹到 [0,1]；越界返回首/末 y。
 */
export function evalCurve(points: number[], x: number): number {
  const c = clampCurve(points);
  let t = Number.isFinite(x) ? x : 0;
  if (t <= 0) return pointY(c, 0);
  if (t >= 1) return pointY(c, CURVE_POINTS - 1);
  for (let k = 0; k < CURVE_POINTS - 1; k++) {
    const x0 = pointX(c, k);
    const x1 = pointX(c, k + 1);
    if (t <= x1) {
      const span = x1 - x0;
      const f = span > 1e-9 ? (t - x0) / span : 0;
      return pointY(c, k) + (pointY(c, k + 1) - pointY(c, k)) * f;
    }
  }
  return pointY(c, CURVE_POINTS - 1);
}

/** 采样 `n` 个点（UI 折线用；n ≥ 2）。返回只含 y 的数组，x = i/(n−1)。 */
export function sampleCurve(points: number[], n: number): number[] {
  const out: number[] = [];
  const count = n < 2 ? 2 : n;
  for (let i = 0; i < count; i++) out.push(evalCurve(points, i / (count - 1)));
  return out;
}

/** 曲线是否单调非递减（单测用；UI 与 native 都靠 `clampCurve` 保证）。 */
export function isMonotoneCurve(points: number[]): boolean {
  const c = clampCurve(points);
  for (let i = 1; i < CURVE_POINTS; i++) {
    if (pointY(c, i) < pointY(c, i - 1)) return false;
  }
  return true;
}

/** `curveToArray()` 的长度：4 通道 × 5 点 × (x, y)。native `read_curves()` 见到 ≥ 40 才按带 x 读。 */
export const CURVE_ARRAY_LENGTH = CURVE_CHANNELS.length * CURVE_VALUES;

/**
 * 唯一的 native 桥：长度 40 = rgb / r / g / b 各 5 个控制点的 `[x0,y0,…,x4,y4]`。
 * ★ v0.55.0：控制点**原样**下发（只过 `clampCurve()` 的夹取 / 量化），native 的 `curve_at_xy()`
 *   与 `evalCurve()` 是同一条分段线性公式——界面上 `CurveEditor` 画的折线（`sampleCurve()` →
 *   `evalCurve()`）就是 LUT 里的那条。
 *   原先是「在 x = 0/.25/.5/.75/1 上重采样成 20 个 y」：native 只在这 5 点之间连直线，
 *   横向拖过的点两侧会偏，实测最大 0.17（满幅 1.0），不是先前注释说的「不可分辨」。
 * ★ 没横向拖过的曲线（含老配方的 5 个纯 y）：x 就是等距网格，native 走原来的等距公式，
 *   输出与改前逐字节相同。
 * ★ 中性也照发不信（与 `gradeToArray` 同一条约定）：native 逐项判中性后短路。
 */
export function curveToArray(params: CurvesParams): number[] {
  const out: number[] = [];
  for (let c = 0; c < CURVE_CHANNELS.length; c++) {
    const pts = clampCurve(curveOf(params, CURVE_CHANNELS[c]));
    for (let i = 0; i < CURVE_POINTS; i++) {
      out.push(pointX(pts, i));
      out.push(pointY(pts, i));
    }
  }
  return out;
}

/** 长度 40 的全中性数组（旧调用方不传 curves 时的等价物）。 */
export function neutralCurvesArray(): number[] {
  return curveToArray(neutralCurves());
}

/**
 * 读回：老配方没有 `curves` 键、只写了一部分通道、或值是脏的 →
 * 缺的按中性补，**绝不抛**（与 `parseGrade` / `parseLgg` 同一条约定）。
 * 老格式（5 个纯 y）由 `clampCurve()` 自动补成 `[x,y,…]`，读回即新格式。
 */
export function parseCurves(raw: CurvesParams | null | undefined): CurvesParams {
  if (raw === null || raw === undefined) return neutralCurves();
  return {
    rgb: clampCurve(raw.rgb),
    r: clampCurve(raw.r),
    g: clampCurve(raw.g),
    b: clampCurve(raw.b)
  };
}

/** 曲线点的读数：`0.50` → `+2`（相对中性的百分比，UI 上比 0.42 好读）。 */
export function formatCurvePoint(y: number): string {
  const c = clampCurve([0, y, y, y, 1]);
  const delta = Math.round((pointY(c, 1) - 0.25) * 100);
  if (delta === 0) return '0';
  const sign = delta > 0 ? '+' : '−';
  return sign + Math.abs(delta).toFixed(0);
}

// ===========================================================================
// HSL 八带 —— 红/橙/黄/绿/青/蓝/紫/品红 × 色相/饱和/明度（Sprint B2-3 / v0.41.0）
// ===========================================================================
//
// ★ 为什么是「8 个固定色带」：与 Lightroom / ACR 的 HSL 面板同一套带名，用户有肌肉记忆；
//   带名只影响 UI 文案与色块，不参与运算——运算只看色相角。
// ★ 为什么 HSL **折不进那张 3×4096 LUT**：LUT 是逐通道的一维映射（r 只看 r），
//   而「这个像素属于哪个色带」只有把 r/g/b 放在一起才知道。所以它在 native 里是
//   LUT 之后、quantise 之前的一小段跨通道循环（`grade_kernel.h#apply_hsl`），
//   不属于 LUT 路径。24 个数全中性时 `do_hsl=false`，这段整段跳过（A1 逐字节的前提）。
// ★ 顺序即 ABI：`hslToArray()` = band0(hue, sat, lum), band1(...) … band7(...)，共 24，
//   与 native `read_hsl()` 的下标顺序一致。别在别处手写下标。
// ★ 带边界是**线性混合**而不是硬切：色相 h 落在哪一段，就按段内位置 t 给相邻两带
//   权重 (1−t) / t。硬切会让相邻两带交界处出现一条直边（天空渐变最明显）；
//   线性混合在中心处权重恰好 1，且随 h 单调 —— 单测钉的就是这条。

/** 色带数（红/橙/黄/绿/青/蓝/紫/品红）。 */
export const HSL_BAND_COUNT = 8;
/** 带顺序 = 色相角度从小到大 = `hslToArray()` = native 下标。 */
export const HSL_BAND_KEYS: string[] = [
  'red',
  'orange',
  'yellow',
  'green',
  'cyan',
  'blue',
  'purple',
  'magenta'
];
/** UI 文案（8 个色块下面不写字，这里给 tooltip/无障碍用）。 */
export const HSL_BAND_LABELS: string[] = ['红', '橙', '黄', '绿', '青', '蓝', '紫', '品红'];
/**
 * 每带的中心色相角（度，HSL/HSV 同一套 0=红、120=绿、240=蓝）。
 * ★ 不是均分 45°：真实色相轮上黄在 60、绿在 120，均分会把"黄"放到 90（黄绿），
 *   用户选"黄带"却看到草变黄就会骂人。带中心必须贴着人眼认的颜色。
 * ★ 相邻中心的间隔不同（30/30/60/60/60/40/40/40），所以混合宽度也随段变化 ——
 *   这正是"按段内位置插值"而不是"固定 ±22.5°"的原因。
 */
export const HSL_BAND_CENTERS: number[] = [0, 30, 60, 120, 180, 240, 280, 320];
/** 8 个色块的填充色（只给 UI，不参与运算；取各带中心的 s=0.55 / l=0.5）。 */
export const HSL_BAND_SWATCH: string[] = [
  '#E2554B',
  '#E0913C',
  '#D8C64A',
  '#5FBF5C',
  '#4ABFBF',
  '#4A78E0',
  '#8A5BD8',
  '#D8529B'
];
/** 色相偏移的量程（度）：±30 足够把橙推成红或黄，再大就开始串带。 */
export const HSL_HUE_LIMIT = 30;
/** 饱和 / 明度的量程（与 6 支同一套 UI 量纲）。 */
export const HSL_UI_MIN = -100;
export const HSL_UI_MAX = 100;
/** 三个属性（顺序即带内三元组顺序 = native `hsl[i][0..2]`）。 */
export type HslAttr = 'hue' | 'sat' | 'lum';
export const HSL_ATTRS: HslAttr[] = ['hue', 'sat', 'lum'];
export const HSL_ATTR_LABELS: string[] = ['色相', '饱和', '明度'];

/** 一条带：三个数，全部 0 = 中性（该带不动）。 */
export interface HslBandParams {
  /** 色相偏移，度，−30…30。 */
  hue: number;
  /** 饱和，−100…100（−100 = 该带完全去色，+100 = 浓一倍）。 */
  sat: number;
  /** 明度，−100…100（加减量，见 native `apply_hsl` 的 0.35 系数）。 */
  lum: number;
}

/**
 * 八带参数。`bands` 恒为 8 项（`clampHsl` / `parseHsl` 保证），顺序见 `HSL_BAND_KEYS`。
 * ★ 为什么不摊成 24 个具名字段：那要改 24 处，还要在 UI / 快照 / 序列化三处同步下标；
 *   数组 + 带表只改两处，而且 `hslToArray()` 天然就是 ABI。
 */
export interface HslParams {
  bands: HslBandParams[];
}

/** 滑杆定义（复用 `SliderSpec` 的约定；`key` 是属性名）。 */
export interface HslParamSpec extends SliderSpec {
  key: HslAttr;
}

/**
 * 三支滑杆的量纲。色相 ±30° 每 5° 一格主刻度；饱和/明度 ±100 每 25 一格。
 * `scale` = 1：UI 值就是引擎值（native 的 read_hsl 只夹取，不做量纲换算）。
 */
export const HSL_SPECS: HslParamSpec[] = [
  { key: 'hue', label: '色相', unit: '°', min: -HSL_HUE_LIMIT, max: HSL_HUE_LIMIT,
    step: 1, majorStep: 5, decimals: 0, scale: 1 },
  { key: 'sat', label: '饱和', unit: '', min: HSL_UI_MIN, max: HSL_UI_MAX,
    step: 1, majorStep: 25, decimals: 0, scale: 1 },
  { key: 'lum', label: '明度', unit: '', min: HSL_UI_MIN, max: HSL_UI_MAX,
    step: 1, majorStep: 25, decimals: 0, scale: 1 }
];

/** 属性 → 滑杆定义（查不到退第一支，页面不用判空）。 */
export function hslSpecOf(attr: HslAttr): HslParamSpec {
  for (let i = 0; i < HSL_SPECS.length; i++) {
    if (HSL_SPECS[i].key === attr) return HSL_SPECS[i];
  }
  return HSL_SPECS[0];
}

/** 属性 → UI 量纲的上限（夹取与滑杆量程共用一处）。 */
function hslLimitOf(attr: HslAttr): number {
  return attr === 'hue' ? HSL_HUE_LIMIT : HSL_UI_MAX;
}

/** 一条带的中性值：三个 0。 */
export function neutralHslBand(): HslBandParams {
  return { hue: 0, sat: 0, lum: 0 };
}

/** 八带全中性。每次新建，避免共享可变对象（快照是浅拷贝）。 */
export function neutralHsl(): HslParams {
  const bands: HslBandParams[] = [];
  for (let i = 0; i < HSL_BAND_COUNT; i++) bands.push(neutralHslBand());
  return { bands: bands };
}

/** 深拷贝（快照必须不可变：改副本不能碰到真值）。 */
export function copyHsl(params: HslParams): HslParams {
  const bands: HslBandParams[] = [];
  for (let i = 0; i < HSL_BAND_COUNT; i++) {
    const b = params.bands[i];
    bands.push({ hue: b.hue, sat: b.sat, lum: b.lum });
  }
  return { bands: bands };
}

/** 单值夹取：NaN/Inf → 中性 0；四舍五入到 1°（色相）或 1（饱和/明度）。 */
export function clampHslValue(attr: HslAttr, v: number): number {
  if (!Number.isFinite(v)) return 0;
  const lim = hslLimitOf(attr);
  let r = Math.round(v);
  if (r < -lim) r = -lim;
  if (r > lim) r = lim;
  return r;
}

/** 夹一条带（返回新对象）。 */
export function clampHslBand(band: HslBandParams): HslBandParams {
  return {
    hue: clampHslValue('hue', band.hue),
    sat: clampHslValue('sat', band.sat),
    lum: clampHslValue('lum', band.lum)
  };
}

/**
 * 夹全部 24 个数（`parseHsl` / 快照回填 / native 桥都走这一处）。
 * ★ 形状不对（`bands` 不是数组、少于 8 项）⇒ 缺的按中性补，多的丢掉，绝不抛。
 */
export function clampHsl(params: HslParams): HslParams {
  const src = params !== null && params !== undefined && Array.isArray(params.bands)
    ? params.bands
    : [];
  const bands: HslBandParams[] = [];
  for (let i = 0; i < HSL_BAND_COUNT; i++) {
    const b = i < src.length ? src[i] : null;
    bands.push(b === null || b === undefined ? neutralHslBand() : clampHslBand(b));
  }
  return { bands: bands };
}

/** 取一个属性值（带号越界 / 属性未知都回 0，调用方不用判空）。 */
export function getHsl(params: HslParams, band: number, attr: HslAttr): number {
  if (band < 0 || band >= HSL_BAND_COUNT) return 0;
  const b = params.bands[band];
  if (b === null || b === undefined) return 0;
  if (attr === 'hue') return b.hue;
  if (attr === 'sat') return b.sat;
  return b.lum;
}

/** 改一个数（UI 量纲 = 引擎量纲），返回新对象。滑杆与 ± 都走这条。 */
export function withHslBand(
  params: HslParams,
  band: number,
  attr: HslAttr,
  ui: number
): HslParams {
  const next = copyHsl(clampHsl(params));
  if (band < 0 || band >= HSL_BAND_COUNT) return next;
  const v = clampHslValue(attr, ui);
  const b = next.bands[band];
  if (attr === 'hue') b.hue = v;
  else if (attr === 'sat') b.sat = v;
  else b.lum = v;
  return next;
}

/** 「重置本带」：只把这一带打回中性，返回新对象。 */
export function resetHslBand(params: HslParams, band: number): HslParams {
  const next = copyHsl(clampHsl(params));
  if (band >= 0 && band < HSL_BAND_COUNT) next.bands[band] = neutralHslBand();
  return next;
}

/** 该带是否中性（色块置灰 / 「重置本带」可以置灰）。 */
export function isNeutralHslBand(params: HslParams, band: number): boolean {
  for (let i = 0; i < HSL_ATTRS.length; i++) {
    if (getHsl(params, band, HSL_ATTRS[i]) !== 0) return false;
  }
  return true;
}

/** 八带是否中性（A1 的前提：中性时 native 整段跳过 HSL）。 */
export function isNeutralHsl(params: HslParams): boolean {
  for (let b = 0; b < HSL_BAND_COUNT; b++) {
    if (!isNeutralHslBand(params, b)) return false;
  }
  return true;
}

/** 24 个数逐项等价（四舍五入后比，避免 −0 / 0.0000001 的抖动）。 */
export function sameHsl(a: HslParams, b: HslParams): boolean {
  const x = clampHsl(a);
  const y = clampHsl(b);
  for (let i = 0; i < HSL_BAND_COUNT; i++) {
    for (let j = 0; j < HSL_ATTRS.length; j++) {
      const attr = HSL_ATTRS[j];
      const xb = x.bands[i];
      const yb = y.bands[i];
      const xv = attr === 'hue' ? xb.hue : (attr === 'sat' ? xb.sat : xb.lum);
      const yv = attr === 'hue' ? yb.hue : (attr === 'sat' ? yb.sat : yb.lum);
      if (xv !== yv) return false;
    }
  }
  return true;
}

/**
 * 唯一的 native 桥：长度 24，band 大序、属性小序（hue, sat, lum），已夹取。
 * ★ 中性也照发不信（与 `gradeToArray` 同一条约定）：native 逐项判中性后短路。
 */
export function hslToArray(params: HslParams): number[] {
  const c = clampHsl(params);
  const out: number[] = [];
  for (let i = 0; i < HSL_BAND_COUNT; i++) {
    out.push(c.bands[i].hue);
    out.push(c.bands[i].sat);
    out.push(c.bands[i].lum);
  }
  return out;
}

/** 长度 24 的全中性数组（旧调用方不传 hsl 时的等价物）。 */
export function neutralHslArray(): number[] {
  const out: number[] = [];
  for (let i = 0; i < HSL_BAND_COUNT * HSL_ATTRS.length; i++) out.push(0);
  return out;
}

/**
 * 读回：老配方没有 `hsl` 键、只写了几条带、或值是脏的 → 缺的按中性补，**绝不抛**
 * （与 `parseGrade` / `parseLgg` / `parseCurves` 同一条约定）。
 */
export function parseHsl(raw: HslParams | null | undefined): HslParams {
  if (raw === null || raw === undefined) return neutralHsl();
  return clampHsl(raw);
}

/**
 * 带权重：色相角 → 相邻两带 + 段内位置 t。**与 native `detail::band_weights()` 同构**。
 *
 * 规则：找到 `h` 落在 [centers[k], centers[k+1]) 的那一段（最后一段是 320…360），
 * 段内位置 t = (h − lo) / (hi − lo)；带 k 权重 1−t，带 (k+1)%8 权重 t。
 * 每个角度只被两带影响、权重和恒为 1；中心处某带权重恰 1；跨边界连续（无硬边）。
 * 单测要钉这条：把 t 写反（给到 k 而不是 k+1）在照片上看不出来，只有渐变会起一条脊。
 */
export interface HslBandWeights {
  /** 主带（权重 1−t）。 */
  i0: number;
  /** 次带（权重 t）。 */
  i1: number;
  /** 段内位置 0…1。 */
  t: number;
}

/** 见 `HslBandWeights`：纯函数，负角度/超 360 也绕回来。 */
export function hslBandWeights(hue: number): HslBandWeights {
  let h = Number.isFinite(hue) ? hue : 0;
  h = h - Math.floor(h / 360) * 360;
  let k = HSL_BAND_COUNT - 1;
  for (let i = 0; i < HSL_BAND_COUNT - 1; i++) {
    if (h < HSL_BAND_CENTERS[i + 1]) {
      k = i;
      break;
    }
  }
  const lo = HSL_BAND_CENTERS[k];
  const hi = k === HSL_BAND_COUNT - 1 ? 360 : HSL_BAND_CENTERS[k + 1];
  const t = (h - lo) / (hi - lo);
  return { i0: k, i1: (k + 1) % HSL_BAND_COUNT, t: t };
}

/** 某一带在色相角 `hue` 上的权重（0…1）。单测与报告的「边界混合单调」用它。 */
export function hslBandWeightOf(hue: number, band: number): number {
  const w = hslBandWeights(hue);
  let v = 0;
  if (band === w.i0) v += 1 - w.t;
  if (band === w.i1) v += w.t;
  return v;
}
