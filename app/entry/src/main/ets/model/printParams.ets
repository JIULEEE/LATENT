/**
 * 做什么：印相层（PRINT 层）参数的取值、量程、刻度和 JSON delta
 *         （曝光/M/Y/预闪 4 支 + 局部对比 4 支 + 眩光/扫描虚化 2 支 = 10 支，含 v0.16.0
 *         新增的 `contrast_mask_scale` 与 v0.34.0 新增的 `glare_amount` / `scanner_lens_blur`）。
 * 依赖谁：types（RenderParams 同一套 key 名）。
 * 被谁用：EditorVM、PrintPanel、PrintSlider。
 *
 * 单位约定：`PrintParams` 里存的永远是**引擎单位**（m/y_filter_shift −1…+1），
 * 界面上 M/Y 用色补偿量 CC 显示（−40…+40 CC，1 CC = 0.025）。滑杆组件只认
 * UI 单位，换算靠 `PrintParamSpec.scale`，不让两边各自猜。
 */
import type { SliderSpec } from './paramSpec';

export type PrintKey = 'print_exposure' | 'm_filter_shift' | 'y_filter_shift' | 'preflash_exposure'
  | 'contrast_mask_highlights' | 'contrast_mask_shadows' | 'contrast_mask_core'
  | 'contrast_mask_scale'
  // v0.34.0：引擎里一直有、界面一直没接的两支印相量（见 设计文档）。
  | 'glare_amount'
  | 'scanner_lens_blur'
  // v0.48.0 / Sprint C1-f：滤镜中性值（CC）。引擎键 c/m/y_filter_neutral。
  | 'c_filter_neutral'
  | 'm_filter_neutral'
  | 'y_filter_neutral';

/** 印相层的三个开关（滑杆之外的那一类，`withPrintFlag` 用）。 */
export type PrintToggleKey = 'contrast_mask_active' | 'scanner_white_correction'
  | 'scanner_black_correction'
  // v0.48.0 / Sprint C1-f：印相层眩光总开关（引擎默认开，与 GlareParams 一致）。
  | 'glare_active';

export interface PrintParams {
  print_exposure: number;
  m_filter_shift: number;
  y_filter_shift: number;
  preflash_exposure: number;
  /** 局部对比（contrast mask）：PRINT 层，改它只需要重印。 */
  contrast_mask_active: boolean;
  contrast_mask_highlights: number;
  contrast_mask_shadows: number;
  contrast_mask_core: number;
  /**
   * 局部对比的作用半径。引擎里是「占画面宽度的比例」（`contrast_mask.cpp:21-24` 把 scale
   * 直接乘到归一化坐标上），所以量纲是 1、没有单位，不需要任何换算。
   */
  contrast_mask_scale: number;
  /**
   * 印相层的眩光（`print_render.glare`）乘子。引擎里 `percent`/`roughness` 是纸张自带的量，
   * `amount` 是它们的乘子：1 = 纸自己（逐字节等价），0 = 关。
   * ★ v0.48.0 起接上 `glare_active`，但默认值保持 true（与引擎 `GlareParams` 一致），
   *   只有用户手动关才发键 —— 旧片像素不变。
   */
  glare_amount: number;
  /**
   * 扫描仪镜头虚化。单位是**输出像素**，不是 µm（`pipeline.cpp:1010` 直接把它当像素半径），
   * 所以 scale = 1、没有换算。0 = 扫描仪理想（默认）。
   */
  scanner_lens_blur: number;
  /**
   * 扫描的白点/黑点校正（`printing.cpp:229-233`）：开着时用画面的 y_white / y_black 归一，
   * 相当于给这张扫描件重定黑白场。默认都关（引擎默认），打开属于用户主动动作。
   */
  scanner_white_correction: boolean;
  scanner_black_correction: boolean;
  /** 滤镜中性值（CC）：引擎 `enlarger.c/m/y_filter_neutral`，默认 0 / 65 / 55。 */
  c_filter_neutral: number;
  m_filter_neutral: number;
  y_filter_neutral: number;
  /** 放大机光源（引擎 `enlarger.illuminant`），默认 TH-KG3。字符串枚举。 */
  enlarger_illuminant: string;
  /** 印相层眩光总开关（引擎 `print_render.glare.active`）。引擎默认 true。 */
  glare_active: boolean;
}

/** 比 `SliderSpec` 多一个引擎 key：面板用它派发 draft，滑杆组件不依赖它。 */
export interface PrintParamSpec extends SliderSpec {
  key: PrintKey;
}

/**
 * 引擎 `filter_shift_scale`：M/Y 滤镜 1.0 个引擎单位 = 多少 CC。必须与 M/Y spec 的 `scale` 相同，
 * 否则界面读数与实际偏色量对不上（v0.54.0 审计 A7）。所有开会话的地方都要带上它。
 */
export const FILTER_SHIFT_SCALE: number = 40;

export const NEUTRAL_PRINT: PrintParams = {
  print_exposure: 1.0,
  m_filter_shift: 0.0,
  y_filter_shift: 0.0,
  preflash_exposure: 0.0,
  contrast_mask_active: false,
  contrast_mask_highlights: 0.0,
  contrast_mask_shadows: 0.0,
  contrast_mask_core: 1.0,
  // 0.03 = 引擎 `kFields[]` 的默认值（params.cpp:114），也是 0.002 的整数倍。
  contrast_mask_scale: 0.03,
  // 下面四个都等于引擎结构体默认值：默认值等于默认值，多发的键不会改一个像素。
  glare_amount: 1.0,
  scanner_lens_blur: 0.0,
  scanner_white_correction: false,
  scanner_black_correction: false,
  // 引擎结构体默认值（params.hpp:350 / :229 / GlareParams）。
  c_filter_neutral: 0.0,
  m_filter_neutral: 65.0,
  y_filter_neutral: 55.0,
  enlarger_illuminant: 'TH-KG3',
  glare_active: true
};

/** 顺序即面板中的顺序：曝光、M、Y、预闪。 */
export const PRINT_SPECS: PrintParamSpec[] = [
  {
    key: 'print_exposure',
    label: '曝光',
    // print_exposure 是曝光倍率，不是 EV：中性值 1.00 显示成 `+1.00 EV` 会误导。
    unit: '×',
    min: 0.80,
    max: 1.20,
    step: 0.01,
    majorStep: 0.1,
    decimals: 2,
    scale: 1
  },
  {
    key: 'm_filter_shift',
    label: 'M 滤镜',
    unit: ' CC',
    min: -40,
    max: 40,
    step: 1,
    majorStep: 10,
    decimals: 0,
    scale: 40
  },
  {
    key: 'y_filter_shift',
    label: 'Y 滤镜',
    unit: ' CC',
    min: -40,
    max: 40,
    step: 1,
    majorStep: 10,
    decimals: 0,
    scale: 40
  },
  {
    key: 'preflash_exposure',
    label: '预闪',
    unit: '',
    min: 0,
    max: 1.0,
    step: 0.01,
    majorStep: 0.1,
    decimals: 2,
    scale: 1
  },
  {
    key: 'contrast_mask_highlights',
    label: '高光提亮',
    unit: ' 档',
    min: 0,
    max: 3,
    step: 0.05,
    majorStep: 0.5,
    decimals: 2,
    scale: 1
  },
  {
    key: 'contrast_mask_shadows',
    label: '阴影压暗',
    unit: ' 档',
    min: 0,
    max: 3,
    step: 0.05,
    majorStep: 0.5,
    decimals: 2,
    scale: 1
  },
  {
    key: 'contrast_mask_core',
    label: '保护范围',
    unit: ' 档',
    min: 0.2,
    max: 3,
    step: 0.05,
    majorStep: 0.5,
    decimals: 2,
    scale: 1
  },
  {
    // 为什么排在最后：`printSpecFor` 历史上用 CONTRAST_SPECS[0..2] 下标取三条量，
    // 把新键插在中间会让那三处下标整体错位一格。
    key: 'contrast_mask_scale',
    // 标签带「局部对比」前缀：同页签已经有一个叫「局部对比」的开关 chip，
    // 两条都叫「局部对比」在 chip 行里分不清哪个是开关、哪个是半径。
    label: '局部对比范围',
    unit: '',
    // 量程 = 引擎 kFields 的合法区间（params.cpp:114，0.002…0.12）。
    min: 0.002,
    max: 0.12,
    step: 0.002,
    majorStep: 0.02,
    decimals: 3,
    scale: 1
  },
  // ---- 第二组（v0.34.0）：只重印，不动负片 ----
  {
    key: 'glare_amount',
    label: '眩光',
    unit: '×',
    // 引擎 `glare_amount` 是 0…30（params.cpp 的 kFields 行），但 3× 已经糊成一片；UI 取 0…3。
    min: 0,
    max: 3,
    step: 0.05,
    majorStep: 1,
    decimals: 2,
    scale: 1
  },
  {
    key: 'scanner_lens_blur',
    label: '扫描虚化',
    unit: ' px',
    // 引擎 0…20，单位是「1600 长边下的像素」：v0.55.0 起引擎按渲染长边等比缩放
    // （scanner_blur.hpp，sigma = 值 × 长边 / 1600），画布与导出相对模糊一致。实用区间到 8。
    min: 0,
    max: 8,
    step: 0.1,
    majorStep: 1,
    decimals: 1,
    scale: 1
  },
  // ---- 第三组（v0.48.0 / Sprint C1-f）：滤镜中性值，单位 CC，scale=1 ----
  {
    key: 'c_filter_neutral',
    label: 'C 中性',
    unit: ' CC',
    // 引擎 kFields 0…200（params.cpp 的 c_filter_neutral 行），默认 0。
    min: 0,
    max: 200,
    step: 1,
    majorStep: 20,
    decimals: 0,
    scale: 1
  },
  {
    key: 'm_filter_neutral',
    label: 'M 中性',
    unit: ' CC',
    min: 0,
    max: 200,
    step: 1,
    majorStep: 20,
    decimals: 0,
    scale: 1
  },
  {
    key: 'y_filter_neutral',
    label: 'Y 中性',
    unit: ' CC',
    min: 0,
    max: 200,
    step: 1,
    majorStep: 20,
    decimals: 0,
    scale: 1
  }
];

/** 印相面板「第二组」的两支滑杆（眩光 / 扫描虚化），与第一组的四条分开渲染。 */
export const PRINT_EXTRA_SPECS: PrintParamSpec[] = PRINT_SPECS.filter((s: PrintParamSpec) =>
  s.key === 'glare_amount' || s.key === 'scanner_lens_blur');

/** 印相面板里属于「局部对比」的那几条滑杆（与上面四条分开渲染）。 */
export const CONTRAST_SPECS: PrintParamSpec[] = PRINT_SPECS.filter((s: PrintParamSpec) =>
  s.key === 'contrast_mask_highlights' || s.key === 'contrast_mask_shadows' ||
  s.key === 'contrast_mask_core' || s.key === 'contrast_mask_scale');

/** 印相面板默认展开的四条（曝光/M/Y/预闪）。 */
export const EXPOSURE_SPECS: PrintParamSpec[] = PRINT_SPECS.filter((s: PrintParamSpec) =>
  s.key === 'print_exposure' || s.key === 'm_filter_shift' || s.key === 'y_filter_shift' ||
  s.key === 'preflash_exposure');

export function specOf(key: PrintKey): PrintParamSpec {
  for (const spec of PRINT_SPECS) {
    if (spec.key === key) return spec;
  }
  return PRINT_SPECS[0];
}

export function engineOf(spec: PrintParamSpec, ui: number): number {
  return ui / spec.scale;
}

export function uiOf(spec: PrintParamSpec, engine: number): number {
  return engine * spec.scale;
}

/** 双击归零的目标（UI 单位）。 */
export function neutralUiOf(spec: PrintParamSpec): number {
  return getPrint(NEUTRAL_PRINT, spec.key) * spec.scale;
}

/**
 * 滑杆要的是 **UI 单位**：引擎值 × spec.scale（M/Y 是 40，其余 1）。
 * 直接把手里的引擎值交给滑杆会让量程错位——M/Y 的 −1…1 落在 −40…40 的中间，
 * 拇指钉死不动的样子就是"点了没反应"。
 */
export function getPrintUi(params: PrintParams, key: PrintKey): number {
  return getPrint(params, key) * specOf(key).scale;
}

export function getPrint(params: PrintParams, key: PrintKey): number {
  if (key === 'print_exposure') return params.print_exposure;
  if (key === 'm_filter_shift') return params.m_filter_shift;
  if (key === 'y_filter_shift') return params.y_filter_shift;
  if (key === 'preflash_exposure') return params.preflash_exposure;
  if (key === 'contrast_mask_highlights') return params.contrast_mask_highlights;
  if (key === 'contrast_mask_shadows') return params.contrast_mask_shadows;
  if (key === 'contrast_mask_scale') return params.contrast_mask_scale;
  if (key === 'glare_amount') return params.glare_amount;
  if (key === 'scanner_lens_blur') return params.scanner_lens_blur;
  if (key === 'c_filter_neutral') return params.c_filter_neutral;
  if (key === 'm_filter_neutral') return params.m_filter_neutral;
  if (key === 'y_filter_neutral') return params.y_filter_neutral;
  // ★ 兜底：新键必须在上面各补一行，否则会静默读成 contrast_mask_core。
  return params.contrast_mask_core;
}

/**
 * 引擎侧安全区间（`params.cpp:69-71,75,108-110`）。滑杆在快速拖动时会给出越界值，
 * 而 `validate_delta` 对越界是整包拒绝 —— 夹一次比让用户看到"重建失败"便宜得多。
 */
class PrintRange {
  lo: number;
  hi: number;
  constructor(lo: number, hi: number) {
    this.lo = lo;
    this.hi = hi;
  }
}

// ArkTS 不允许「对象字面量 + 元组」，所以用 Map 逐条 set（`arkts-no-untyped-obj-literals`）。
const PRINT_RANGE: Map<string, PrintRange> = new Map<string, PrintRange>();
PRINT_RANGE.set('print_exposure', new PrintRange(0.05, 20.0));
PRINT_RANGE.set('m_filter_shift', new PrintRange(-1.0, 1.0));
PRINT_RANGE.set('y_filter_shift', new PrintRange(-1.0, 1.0));
PRINT_RANGE.set('preflash_exposure', new PrintRange(0.0, 1.0));
PRINT_RANGE.set('contrast_mask_highlights', new PrintRange(0.0, 3.0));
PRINT_RANGE.set('contrast_mask_shadows', new PrintRange(0.0, 3.0));
PRINT_RANGE.set('contrast_mask_core', new PrintRange(0.0, 3.0));
// 引擎侧是 [0.002, 0.12]（params.cpp:114 的 kFields 行），越界会被 validate_delta 整包拒绝。
PRINT_RANGE.set('contrast_mask_scale', new PrintRange(0.002, 0.12));
// 引擎侧区间（UI 量程比它窄，宽的是给「双击回中性」以外的路径留的余量）。
PRINT_RANGE.set('glare_amount', new PrintRange(0.0, 30.0));
PRINT_RANGE.set('scanner_lens_blur', new PrintRange(0.0, 20.0));
// 滤镜中性值：引擎 0…200 CC（params.cpp 的 c/m/y_filter_neutral 行）。
PRINT_RANGE.set('c_filter_neutral', new PrintRange(0.0, 200.0));
PRINT_RANGE.set('m_filter_neutral', new PrintRange(0.0, 200.0));
PRINT_RANGE.set('y_filter_neutral', new PrintRange(0.0, 200.0));


function clampPrint(key: string, value: number): number {
  const r = PRINT_RANGE.get(key);
  if (r === undefined) return value;
  if (!Number.isFinite(value)) return r.lo;
  if (value < r.lo) return r.lo;
  if (value > r.hi) return r.hi;
  return value;
}

export function withPrint(params: PrintParams, key: PrintKey, engineValue: number): PrintParams {
  engineValue = clampPrint(key, engineValue);
  return {
    print_exposure: key === 'print_exposure' ? engineValue : params.print_exposure,
    m_filter_shift: key === 'm_filter_shift' ? engineValue : params.m_filter_shift,
    y_filter_shift: key === 'y_filter_shift' ? engineValue : params.y_filter_shift,
    preflash_exposure: key === 'preflash_exposure' ? engineValue : params.preflash_exposure,
    contrast_mask_active: params.contrast_mask_active,
    contrast_mask_highlights:
      key === 'contrast_mask_highlights' ? engineValue : params.contrast_mask_highlights,
    contrast_mask_shadows: key === 'contrast_mask_shadows' ? engineValue : params.contrast_mask_shadows,
    contrast_mask_core: key === 'contrast_mask_core' ? engineValue : params.contrast_mask_core,
    contrast_mask_scale: key === 'contrast_mask_scale' ? engineValue : params.contrast_mask_scale,
    glare_amount: key === 'glare_amount' ? engineValue : params.glare_amount,
    scanner_lens_blur: key === 'scanner_lens_blur' ? engineValue : params.scanner_lens_blur,
    scanner_white_correction: params.scanner_white_correction,
    scanner_black_correction: params.scanner_black_correction,
    c_filter_neutral: key === 'c_filter_neutral' ? engineValue : params.c_filter_neutral,
    m_filter_neutral: key === 'm_filter_neutral' ? engineValue : params.m_filter_neutral,
    y_filter_neutral: key === 'y_filter_neutral' ? engineValue : params.y_filter_neutral,
    enlarger_illuminant: params.enlarger_illuminant,
    glare_active: params.glare_active
  };
}

/** 开关类字段：局部对比总开关 + 扫描的白点/黑点校正（三支同层，都只需重印）。 */
export function withPrintFlag(params: PrintParams, key: PrintToggleKey, active: boolean): PrintParams {
  return {
    print_exposure: params.print_exposure,
    m_filter_shift: params.m_filter_shift,
    y_filter_shift: params.y_filter_shift,
    preflash_exposure: params.preflash_exposure,
    contrast_mask_active: key === 'contrast_mask_active' ? active : params.contrast_mask_active,
    contrast_mask_highlights: params.contrast_mask_highlights,
    contrast_mask_shadows: params.contrast_mask_shadows,
    contrast_mask_core: params.contrast_mask_core,
    contrast_mask_scale: params.contrast_mask_scale,
    glare_amount: params.glare_amount,
    scanner_lens_blur: params.scanner_lens_blur,
    scanner_white_correction:
      key === 'scanner_white_correction' ? active : params.scanner_white_correction,
    scanner_black_correction:
      key === 'scanner_black_correction' ? active : params.scanner_black_correction,
    c_filter_neutral: params.c_filter_neutral,
    m_filter_neutral: params.m_filter_neutral,
    y_filter_neutral: params.y_filter_neutral,
    enlarger_illuminant: params.enlarger_illuminant,
    glare_active: key === 'glare_active' ? active : params.glare_active
  };
}

/** 放大机光源：只改字符串枚举，其余字段原样带走。 */
export function withPrintIlluminant(params: PrintParams, illuminant: string): PrintParams {
  return {
    print_exposure: params.print_exposure,
    m_filter_shift: params.m_filter_shift,
    y_filter_shift: params.y_filter_shift,
    preflash_exposure: params.preflash_exposure,
    contrast_mask_active: params.contrast_mask_active,
    contrast_mask_highlights: params.contrast_mask_highlights,
    contrast_mask_shadows: params.contrast_mask_shadows,
    contrast_mask_core: params.contrast_mask_core,
    contrast_mask_scale: params.contrast_mask_scale,
    glare_amount: params.glare_amount,
    scanner_lens_blur: params.scanner_lens_blur,
    scanner_white_correction: params.scanner_white_correction,
    scanner_black_correction: params.scanner_black_correction,
    c_filter_neutral: params.c_filter_neutral,
    m_filter_neutral: params.m_filter_neutral,
    y_filter_neutral: params.y_filter_neutral,
    enlarger_illuminant: illuminant,
    glare_active: params.glare_active
  };
}

export function getPrintIlluminant(params: PrintParams): string {
  return params.enlarger_illuminant;
}

/** 吸附到 step，再夹到量程内（设计文档 §4.1：松手即落到整刻度）。 */
export function snapUi(spec: SliderSpec, ui: number): number {
  const clamped = Math.min(spec.max, Math.max(spec.min, ui));
  const steps = Math.round((clamped - spec.min) / spec.step);
  const snapped = spec.min + steps * spec.step;
  return Math.min(spec.max, Math.max(spec.min, snapped));
}

export function formatUi(spec: SliderSpec, ui: number): string {
  // 曝光是倍率（1.00×），不是 EV，所以不带正号；M/Y 仍按 CC 的有符号读数。
  return ui.toFixed(spec.decimals);
}

/**
 * v0.48.3 / FR-141：读数输入面板的解析结果。
 * `value` 一定是**已吸附且已夹到量程**的 UI 值（越界也合法）；`ok=false` 时才不可提交。
 */
export interface UiInputResult {
  ok: boolean;
  value: number;
  /** 输入超出 min/max，已被夹到边界（调用方需要提示一句）。 */
  clamped: boolean;
  /** 给用户看的提示；无提示时为空串。 */
  message: string;
}

/**
 * 解析用户在读数面板里敲的文本（纯函数，可离线单测）。
 *
 * 容忍用户带着读数上的符号一起输入：`1.00×` / `+0.12` / `65 CC` 都只取数字部分。
 * 越界不再「拒绝提交」（v0.46.1 的行为是 toast + 关面板，用户白输一次），
 * 而是夹到 min/max 并返回 `clamped=true`，由调用方 toast 后照常提交。
 */
export function parseUiInput(spec: SliderSpec, text: string): UiInputResult {
  const raw = text.trim();
  // v0.49.0 审查 M8：科学计数法（1e3）以前会被当成 13，这里明确拒绝；
  // `,` 与 `.` 都当小数点（中文键盘常见逗号），但只允许出现一次。
  let invalid = raw.length === 0 || /[0-9][eE]/.test(raw);
  let cleaned = '';
  let separatorSeen = false;
  let signSeen = false;
  for (let i = 0; i < raw.length && !invalid; i++) {
    const ch = raw.charAt(i);
    const isDigit = ch >= '0' && ch <= '9';
    if (isDigit) {
      cleaned += ch;
    } else if (ch === '.' || ch === ',') {
      if (separatorSeen) invalid = true;
      else {
        separatorSeen = true;
        cleaned += '.';
      }
    } else if (ch === '-' || ch === '+') {
      if (signSeen || cleaned.length > 0) invalid = true;
      else {
        signSeen = true;
        if (ch === '-') cleaned += '-';
      }
    }
    // 单位/空格（`×`、` CC`）直接忽略。
  }
  const parsed = invalid || cleaned.length === 0 || cleaned === '-' ? Number.NaN : Number(cleaned);
  if (!Number.isFinite(parsed)) {
    return {
      ok: false, value: snapUi(spec, spec.min), clamped: false,
      message: '请输入数字'
    };
  }
  const clamped = parsed < spec.min || parsed > spec.max;
  const value = snapUi(spec, parsed);
  return {
    ok: true, value, clamped,
    message: clamped ? `超出范围，已夹到 ${formatUi(spec, value)}` : ''
  };
}

export function samePrint(a: PrintParams, b: PrintParams): boolean {
  return Math.abs(a.print_exposure - b.print_exposure) < 1e-6 &&
    Math.abs(a.m_filter_shift - b.m_filter_shift) < 1e-6 &&
    Math.abs(a.y_filter_shift - b.y_filter_shift) < 1e-6 &&
    Math.abs(a.preflash_exposure - b.preflash_exposure) < 1e-6 &&
    a.contrast_mask_active === b.contrast_mask_active &&
    Math.abs(a.contrast_mask_highlights - b.contrast_mask_highlights) < 1e-6 &&
    Math.abs(a.contrast_mask_shadows - b.contrast_mask_shadows) < 1e-6 &&
    Math.abs(a.contrast_mask_core - b.contrast_mask_core) < 1e-6 &&
    Math.abs(a.contrast_mask_scale - b.contrast_mask_scale) < 1e-6 &&
    Math.abs(a.glare_amount - b.glare_amount) < 1e-6 &&
    Math.abs(a.scanner_lens_blur - b.scanner_lens_blur) < 1e-6 &&
    a.scanner_white_correction === b.scanner_white_correction &&
    a.scanner_black_correction === b.scanner_black_correction &&
    Math.abs(a.c_filter_neutral - b.c_filter_neutral) < 1e-6 &&
    Math.abs(a.m_filter_neutral - b.m_filter_neutral) < 1e-6 &&
    Math.abs(a.y_filter_neutral - b.y_filter_neutral) < 1e-6 &&
    a.enlarger_illuminant === b.enlarger_illuminant &&
    a.glare_active === b.glare_active;
}

/** 只发变化过的 key；引擎对未变的键做的是同一次写入，没必要重算。 */
export function printDelta(next: PrintParams, prev: PrintParams): string {
  const parts: string[] = [];
  if (next.print_exposure !== prev.print_exposure) {
    parts.push(`"print_exposure":${next.print_exposure.toFixed(4)}`);
  }
  if (next.m_filter_shift !== prev.m_filter_shift) {
    parts.push(`"m_filter_shift":${next.m_filter_shift.toFixed(4)}`);
  }
  if (next.y_filter_shift !== prev.y_filter_shift) {
    parts.push(`"y_filter_shift":${next.y_filter_shift.toFixed(4)}`);
  }
  if (next.preflash_exposure !== prev.preflash_exposure) {
    parts.push(`"preflash_exposure":${next.preflash_exposure.toFixed(4)}`);
  }
  // 第二组（v0.34.0）：眩光乘子 / 扫描虚化 / 白点校正 / 黑点校正，各自独立。
  if (Math.abs(next.glare_amount - prev.glare_amount) > 1e-6) {
    parts.push(`"glare_amount":${next.glare_amount.toFixed(4)}`);
  }
  if (Math.abs(next.scanner_lens_blur - prev.scanner_lens_blur) > 1e-6) {
    parts.push(`"scanner_lens_blur":${next.scanner_lens_blur.toFixed(4)}`);
  }
  if (next.scanner_white_correction !== prev.scanner_white_correction) {
    parts.push(`"scanner_white_correction":${next.scanner_white_correction}`);
  }
  if (next.scanner_black_correction !== prev.scanner_black_correction) {
    parts.push(`"scanner_black_correction":${next.scanner_black_correction}`);
  }
  // v0.48.0 / Sprint C1-f：滤镜中性值 / 放大机光源 / 眩光开关。
  if (Math.abs(next.c_filter_neutral - prev.c_filter_neutral) > 1e-6) {
    parts.push(`"c_filter_neutral":${next.c_filter_neutral.toFixed(4)}`);
  }
  if (Math.abs(next.m_filter_neutral - prev.m_filter_neutral) > 1e-6) {
    parts.push(`"m_filter_neutral":${next.m_filter_neutral.toFixed(4)}`);
  }
  if (Math.abs(next.y_filter_neutral - prev.y_filter_neutral) > 1e-6) {
    parts.push(`"y_filter_neutral":${next.y_filter_neutral.toFixed(4)}`);
  }
  if (next.enlarger_illuminant !== prev.enlarger_illuminant) {
    // 审核 R2：手改配方里的引号不能变成额外的引擎键。
    parts.push(`"enlarger_illuminant":${JSON.stringify(next.enlarger_illuminant)}`);
  }
  if (next.glare_active !== prev.glare_active) {
    parts.push(`"glare_active":${next.glare_active}`);
  }
  // 局部对比：开关必须与四条量一起发，否则引擎会先按旧量跑一遍再改量。
  if (next.contrast_mask_active !== prev.contrast_mask_active ||
    Math.abs(next.contrast_mask_highlights - prev.contrast_mask_highlights) > 1e-6 ||
    Math.abs(next.contrast_mask_shadows - prev.contrast_mask_shadows) > 1e-6 ||
    Math.abs(next.contrast_mask_core - prev.contrast_mask_core) > 1e-6 ||
    Math.abs(next.contrast_mask_scale - prev.contrast_mask_scale) > 1e-6) {
    parts.push(`"contrast_mask_active":${next.contrast_mask_active}`);
    parts.push(`"contrast_mask_highlights":${next.contrast_mask_highlights.toFixed(4)}`);
    parts.push(`"contrast_mask_shadows":${next.contrast_mask_shadows.toFixed(4)}`);
    parts.push(`"contrast_mask_core":${next.contrast_mask_core.toFixed(4)}`);
    parts.push(`"contrast_mask_scale":${next.contrast_mask_scale.toFixed(4)}`);
  }
  return `{${parts.join(',')}}`;
}

export function printJson(params: PrintParams): string {
  return printDelta(params, NEUTRAL_PRINT);
}

/**
 * 数值字段统一收口（审核 R3）：只接受有限 number，有限值走 `clampPrint` 夹到引擎量程；
 * 字符串 "1.0"、null、对象、NaN、±Infinity 一律回中性 base。
 * 必须先判 `Number.isFinite`：`clampPrint` 对非有限值回 `r.lo`（例如 print_exposure 会变 0.05），
 * 那是「越界安全值」而不是「中性值」，导入脏数据不应把画面推到极端。
 */
function numOr(raw: number, base: number, key: string): number {
  return Number.isFinite(raw) ? clampPrint(key, raw) : base;
}

/**
 * 放大机光源白名单（审核 R2）：只放行 `ILLUMINANT_OPTIONS` 的 10 个 id，以及引擎
 * `spectral.cpp:37-39` 认的 "BB"+温度（`strtod` 取数字，如 BB3200）。其余回中性 TH-KG3，
 * 否则手改配方塞引号就能把额外引擎键带进 `printDelta`。
 */
export function normalizeIlluminant(raw: string): string {
  for (let i = 0; i < ILLUMINANT_OPTIONS.length; i++) {
    if (ILLUMINANT_OPTIONS[i].id === raw) return raw;
  }
  if (/^BB\d{3,5}$/.test(raw)) return raw;
  return NEUTRAL_PRINT.enlarger_illuminant;
}

/**
 * v0.49.0 审查 B1/M10：老 recipe.json / history.json 的印相键可能缺失。
 * `printJson` 对缺失字段直接 `.toFixed` 会抛 TypeError（批量整项失败），
 * 这里逐字段补中性值，作为读取侧唯一的补齐入口。
 *
 * v0.59.39 审核 R3：13 个数值字段改走 `numOr`，字符串数值不再让 `.toFixed` 抛错；
 * 光源走 `normalizeIlluminant` 白名单。布尔字段保持 `??`（本轮范围外）。
 */
export function normalizePrint(raw: PrintParams | undefined): PrintParams {
  const b = NEUTRAL_PRINT;
  const src = raw ?? b;
  return {
    print_exposure: numOr(src.print_exposure, b.print_exposure, 'print_exposure'),
    m_filter_shift: numOr(src.m_filter_shift, b.m_filter_shift, 'm_filter_shift'),
    y_filter_shift: numOr(src.y_filter_shift, b.y_filter_shift, 'y_filter_shift'),
    preflash_exposure: numOr(src.preflash_exposure, b.preflash_exposure, 'preflash_exposure'),
    contrast_mask_active: src.contrast_mask_active ?? b.contrast_mask_active,
    contrast_mask_highlights:
      numOr(src.contrast_mask_highlights, b.contrast_mask_highlights, 'contrast_mask_highlights'),
    contrast_mask_shadows:
      numOr(src.contrast_mask_shadows, b.contrast_mask_shadows, 'contrast_mask_shadows'),
    contrast_mask_core: numOr(src.contrast_mask_core, b.contrast_mask_core, 'contrast_mask_core'),
    contrast_mask_scale: numOr(src.contrast_mask_scale, b.contrast_mask_scale, 'contrast_mask_scale'),
    glare_amount: numOr(src.glare_amount, b.glare_amount, 'glare_amount'),
    scanner_lens_blur: numOr(src.scanner_lens_blur, b.scanner_lens_blur, 'scanner_lens_blur'),
    scanner_white_correction: src.scanner_white_correction ?? b.scanner_white_correction,
    scanner_black_correction: src.scanner_black_correction ?? b.scanner_black_correction,
    c_filter_neutral: numOr(src.c_filter_neutral, b.c_filter_neutral, 'c_filter_neutral'),
    m_filter_neutral: numOr(src.m_filter_neutral, b.m_filter_neutral, 'm_filter_neutral'),
    y_filter_neutral: numOr(src.y_filter_neutral, b.y_filter_neutral, 'y_filter_neutral'),
    enlarger_illuminant: normalizeIlluminant(src.enlarger_illuminant),
    glare_active: src.glare_active ?? b.glare_active
  };
}

/** 修正记录里的值：字符串加引号、数字原样，便于日志一眼看出类型（R6）。 */
function correctionText(value: number | string): string {
  return typeof value === 'string' ? JSON.stringify(value) : String(value);
}

/** 只有「原值存在且与收口后不同」才算一次修正；缺键补默认不算（否则旧配方会刷一屏）。 */
function differs(raw: number | string | undefined, fixed: number | string): boolean {
  return raw !== undefined && raw !== fixed;
}

/**
 * v0.59.39 审核 R6：导入时被 `normalizePrint` 静默修正的字段，返回 `''` 或
 * `illuminant:"x"->"TH-KG3";print_exposure:"1.0"->1` 这类简短描述。纯函数，供日志使用。
 */
export function printCorrections(raw: PrintParams | undefined): string {
  if (raw === undefined || raw === null) return '';
  const fixed = normalizePrint(raw);
  const out: string[] = [];
  if (differs(raw.enlarger_illuminant, fixed.enlarger_illuminant)) {
    out.push(`illuminant:${correctionText(raw.enlarger_illuminant)}->` +
      `${correctionText(fixed.enlarger_illuminant)}`);
  }
  if (differs(raw.print_exposure, fixed.print_exposure)) {
    out.push(`print_exposure:${correctionText(raw.print_exposure)}->${correctionText(fixed.print_exposure)}`);
  }
  if (differs(raw.m_filter_shift, fixed.m_filter_shift)) {
    out.push(`m_filter_shift:${correctionText(raw.m_filter_shift)}->${correctionText(fixed.m_filter_shift)}`);
  }
  if (differs(raw.y_filter_shift, fixed.y_filter_shift)) {
    out.push(`y_filter_shift:${correctionText(raw.y_filter_shift)}->${correctionText(fixed.y_filter_shift)}`);
  }
  if (differs(raw.preflash_exposure, fixed.preflash_exposure)) {
    out.push(`preflash_exposure:${correctionText(raw.preflash_exposure)}->` +
      `${correctionText(fixed.preflash_exposure)}`);
  }
  if (differs(raw.contrast_mask_highlights, fixed.contrast_mask_highlights)) {
    out.push(`contrast_mask_highlights:${correctionText(raw.contrast_mask_highlights)}->` +
      `${correctionText(fixed.contrast_mask_highlights)}`);
  }
  if (differs(raw.contrast_mask_shadows, fixed.contrast_mask_shadows)) {
    out.push(`contrast_mask_shadows:${correctionText(raw.contrast_mask_shadows)}->` +
      `${correctionText(fixed.contrast_mask_shadows)}`);
  }
  if (differs(raw.contrast_mask_core, fixed.contrast_mask_core)) {
    out.push(`contrast_mask_core:${correctionText(raw.contrast_mask_core)}->` +
      `${correctionText(fixed.contrast_mask_core)}`);
  }
  if (differs(raw.contrast_mask_scale, fixed.contrast_mask_scale)) {
    out.push(`contrast_mask_scale:${correctionText(raw.contrast_mask_scale)}->` +
      `${correctionText(fixed.contrast_mask_scale)}`);
  }
  if (differs(raw.glare_amount, fixed.glare_amount)) {
    out.push(`glare_amount:${correctionText(raw.glare_amount)}->${correctionText(fixed.glare_amount)}`);
  }
  if (differs(raw.scanner_lens_blur, fixed.scanner_lens_blur)) {
    out.push(`scanner_lens_blur:${correctionText(raw.scanner_lens_blur)}->` +
      `${correctionText(fixed.scanner_lens_blur)}`);
  }
  if (differs(raw.c_filter_neutral, fixed.c_filter_neutral)) {
    out.push(`c_filter_neutral:${correctionText(raw.c_filter_neutral)}->` +
      `${correctionText(fixed.c_filter_neutral)}`);
  }
  if (differs(raw.m_filter_neutral, fixed.m_filter_neutral)) {
    out.push(`m_filter_neutral:${correctionText(raw.m_filter_neutral)}->` +
      `${correctionText(fixed.m_filter_neutral)}`);
  }
  if (differs(raw.y_filter_neutral, fixed.y_filter_neutral)) {
    out.push(`y_filter_neutral:${correctionText(raw.y_filter_neutral)}->` +
      `${correctionText(fixed.y_filter_neutral)}`);
  }
  return out.join(';');
}

// ===========================================================================
// v0.45.0 / FR-130：印相页两级 chip（类别 → 参数）
// ---------------------------------------------------------------------------
// 归并规则：PRINT_SPECS 的 10 支滑杆 + 3 个开关 key 全部落入下列 6 个类别，
// 不多不少：1（曝光）+ 2（滤镜）+ 1（预闪）+ 5（局部对比）+ 1（眩光）+ 3（扫描）= 13。
// 类别顺序即上排 chip 顺序；下排 chips 的顺序即参数 chip 顺序。
// ===========================================================================

export interface PrintCategory {
  label: string;
  chips: string[];
}

export const PRINT_CATEGORY_LABELS: string[] = [
  '曝光', '滤镜', '光源', '预闪', '局部对比', '眩光', '扫描'
];

export const PRINT_CATEGORIES: PrintCategory[] = [
  // print_exposure（1 支）
  { label: '曝光', chips: ['曝光'] },
  // m_filter_shift / y_filter_shift + v0.48.0 的三支中性值（均以 CC 显示）
  { label: '滤镜', chips: ['M 滤镜', 'Y 滤镜', 'C 中性', 'M 中性', 'Y 中性'] },
  // enlarger_illuminant（字符串枚举，控件槽里画光源药丸）
  { label: '光源', chips: ['光源'] },
  // preflash_exposure（1 支）
  { label: '预闪', chips: ['预闪'] },
  // contrast_mask_active 开关 + 4 支滑杆（高光/阴影/保护范围/范围）
  { label: '局部对比', chips: ['局部对比', '高光提亮', '阴影压暗', '保护范围', '范围'] },
  // glare_amount（1 支）+ glare_active 开关
  { label: '眩光', chips: ['眩光', '眩光开关'] },
  // scanner_lens_blur + white/black correction 两个开关（3 个）
  { label: '扫描', chips: ['扫描虚化', '白点校正', '黑点校正'] }
];

/** 放大机光源选项：id 必须与引擎 `standard_illuminant()` 认的字符串逐字一致。 */
export interface IlluminantOption {
  id: string;
  label: string;
}

export const ILLUMINANT_OPTIONS: IlluminantOption[] = [
  { id: 'TH-KG3', label: '3400K 卤素 + KG3（TH-KG3）' },
  { id: 'TH-KG3-L', label: '3400K 卤素 + KG3 + 镜头（TH-KG3-L）' },
  { id: 'K75P', label: 'Kinoton 75P（K75P）' },
  { id: 'T', label: '白炽灯（T）' },
  { id: 'BB3200', label: '3200K 黑体（BB3200）' },
  { id: 'BB3400', label: '3400K 黑体（BB3400）' },
  { id: 'BB3800', label: '3800K 黑体（BB3800）' },
  { id: 'BB5000', label: '5000K 黑体（BB5000）' },
  { id: 'D50', label: 'D50 日光（D50）' },
  { id: 'D65', label: 'D65 日光（D65）' }
];

export function illuminantLabel(id: string): string {
  for (let i = 0; i < ILLUMINANT_OPTIONS.length; i++) {
    if (ILLUMINANT_OPTIONS[i].id === id) return ILLUMINANT_OPTIONS[i].label;
  }
  return id;
}

export function printChipsOf(index: number): string[] {
  const i = index >= 0 && index < PRINT_CATEGORIES.length ? index : 0;
  return PRINT_CATEGORIES[i].chips;
}

/** 切到某类别时默认选中的参数（= 该类别第一颗 chip）。 */
export function printFirstChipOf(index: number): string {
  const chips = printChipsOf(index);
  return chips.length > 0 ? chips[0] : '';
}

/** chip → 所属类别下标；找不到时回 0（曝光）。 */
export function printCategoryOfChip(chip: string): number {
  for (let i = 0; i < PRINT_CATEGORIES.length; i++) {
    if (PRINT_CATEGORIES[i].label === chip) return i;
    const chips = PRINT_CATEGORIES[i].chips;
    for (let k = 0; k < chips.length; k++) {
      if (chips[k] === chip) return i;
    }
  }
  return 0;
}

// ===========================================================================
// v0.54.0 审计 A2 / A6 / A8：印相层与「会话真值」对账
// ---------------------------------------------------------------------------
// 1) 新会话的印相层是引擎默认值，不是界面值：`committedPrint` 必须从「引擎基线」开始比，
//    否则用户调过、之后没再动的键在重开会话后不会重发（导出 12/24MP 后、换图、换画幅）。
// 2) C/M/Y 中性值不是常量：引擎 digest() 按相纸 × 光源 × 胶片查表（Portra 400 + Endura ≈ 0/49.9/49.5），
//    界面原先写死 0/65/55，滑杆读数与画面不符，第一次轻推就跳 ~16 CC。
// 3) 换相纸会触发 digest()，覆盖用户手调的中性值。用户手调过的要在换纸后补发。
// ===========================================================================

/** 引擎默认印相层：NEUTRAL_PRINT 的中性滤镜换成会话真值。 */
export function engineBaselinePrint(neutralC: number, neutralM: number, neutralY: number): PrintParams {
  return {
    print_exposure: NEUTRAL_PRINT.print_exposure,
    m_filter_shift: NEUTRAL_PRINT.m_filter_shift,
    y_filter_shift: NEUTRAL_PRINT.y_filter_shift,
    preflash_exposure: NEUTRAL_PRINT.preflash_exposure,
    contrast_mask_active: NEUTRAL_PRINT.contrast_mask_active,
    contrast_mask_highlights: NEUTRAL_PRINT.contrast_mask_highlights,
    contrast_mask_shadows: NEUTRAL_PRINT.contrast_mask_shadows,
    contrast_mask_core: NEUTRAL_PRINT.contrast_mask_core,
    contrast_mask_scale: NEUTRAL_PRINT.contrast_mask_scale,
    glare_amount: NEUTRAL_PRINT.glare_amount,
    scanner_lens_blur: NEUTRAL_PRINT.scanner_lens_blur,
    scanner_white_correction: NEUTRAL_PRINT.scanner_white_correction,
    scanner_black_correction: NEUTRAL_PRINT.scanner_black_correction,
    c_filter_neutral: neutralC,
    m_filter_neutral: neutralM,
    y_filter_neutral: neutralY,
    enlarger_illuminant: NEUTRAL_PRINT.enlarger_illuminant,
    glare_active: NEUTRAL_PRINT.glare_active
  };
}

/**
 * 换相纸 / 光源后要补发的中性滤镜键。
 * - `touched`：用户手调过中性滤镜（否则跟着引擎表走，什么都不发）；
 * - `want`：界面值；`engine`：换纸后引擎重算出的值。两者不同才发。
 * 返回 `''` 或 `{"c_filter_neutral":..,...}`（只含不同的那几个键）。
 */
export function neutralResyncDelta(touched: boolean, wantC: number, wantM: number, wantY: number,
  engC: number, engM: number, engY: number): string {
  if (!touched) return '';
  const parts: string[] = [];
  if (Math.abs(wantC - engC) > 1e-6) parts.push(`"c_filter_neutral":${wantC.toFixed(4)}`);
  if (Math.abs(wantM - engM) > 1e-6) parts.push(`"m_filter_neutral":${wantM.toFixed(4)}`);
  if (Math.abs(wantY - engY) > 1e-6) parts.push(`"y_filter_neutral":${wantY.toFixed(4)}`);
  return parts.length > 0 ? `{${parts.join(',')}}` : '';
}
