/**
 * `spk_solve` 的返回 → 一份可直接提交的 `PrintParams`。
 *
 * 为什么要单独一个文件：这是 FR-02「自动曝光与滤镜包求解」唯一会出错的地方——
 * 引擎回的字段名/嵌套层级一改，UI 要么拿到 `undefined`（滑杆渲染成 NaN），
 * 要么把「解不出来」当成「解出 0」直接提交（画面全黑）。抽成纯函数才能在 Node 上跑回归
 * （`engine-ohos/tests/arkts/solveMath.test.mjs`）。
 *
 * 契约：
 * 1. **只覆盖四个可解字段**（曝光 / M / Y / 预闪）；对比遮罩四项是用户手调的，永远保留 base。
 * 2. 引擎缺字段 / 给 `null` / 给 `NaN` / 给 `Infinity` 时，**逐字段**回落到 base（不整包丢弃）。
 * 3. 不回写 `base`（返回新对象），调用方可以安全地拿它做快照比较。
 */
import type { SceneLatitudeReport, SolveReport, SolvedParams } from './types.ts';
import type { PrintParams } from './printParams.ts';

/** 可解的四个印相字段。 */
const SOLVABLE: string[] = ['print_exposure', 'm_filter_shift', 'y_filter_shift', 'preflash_exposure'];

/** 引擎给的数只有当它是有限数时才算「解出来了」。 */
function usable(value: number | undefined | null): boolean {
  return value !== undefined && value !== null && Number.isFinite(value);
}

/** 取一个「解出来的数」，否则用 `fallback`。 */
export function pickSolved(value: number | undefined | null, fallback: number): number {
  return usable(value) ? (value as number) : fallback;
}

/** 引擎是否真的给了 `result.solved_params`（不管里面有没有有效值）。 */
export function hasSolved(report: SolveReport | undefined | null): boolean {
  if (report === undefined || report === null || report.ok !== true) return false;
  const params = report.result?.solved_params;
  return params !== undefined && params !== null;
}

/**
 * 这次求解到底改变了哪些字段（用于日志「求解命中 N 项」与决定要不要清空撤销栈）。
 * 顺序固定，便于对比日志。
 */
export function solvedKeys(report: SolveReport | undefined | null, base: PrintParams): string[] {
  const out: string[] = [];
  const params = report?.result?.solved_params;
  if (params === undefined || params === null) return out;
  if (usable(params.print_exposure) && params.print_exposure !== base.print_exposure) {
    out.push('print_exposure');
  }
  if (usable(params.m_filter_shift) && params.m_filter_shift !== base.m_filter_shift) {
    out.push('m_filter_shift');
  }
  if (usable(params.y_filter_shift) && params.y_filter_shift !== base.y_filter_shift) {
    out.push('y_filter_shift');
  }
  if (usable(params.preflash_exposure) && params.preflash_exposure !== base.preflash_exposure) {
    out.push('preflash_exposure');
  }
  return out;
}

/** 主函数：把求解结果合进 base。 */
export function solvedFrom(report: SolveReport, base: PrintParams): PrintParams {
  const params: SolvedParams | undefined = report.result?.solved_params;
  if (params === undefined || params === null) return base;
  return {
    print_exposure: pickSolved(params.print_exposure, base.print_exposure),
    m_filter_shift: pickSolved(params.m_filter_shift, base.m_filter_shift),
    y_filter_shift: pickSolved(params.y_filter_shift, base.y_filter_shift),
    preflash_exposure: pickSolved(params.preflash_exposure, base.preflash_exposure),
    contrast_mask_active: base.contrast_mask_active,
    contrast_mask_highlights: base.contrast_mask_highlights,
    contrast_mask_shadows: base.contrast_mask_shadows,
    contrast_mask_core: base.contrast_mask_core,
    contrast_mask_scale: base.contrast_mask_scale,
    // v0.34.0 的四支不是求解目标：原样从 base 带走，否则一次自动曝光会把眩光/扫描参数清零。
    glare_amount: base.glare_amount,
    scanner_lens_blur: base.scanner_lens_blur,
    scanner_white_correction: base.scanner_white_correction,
    scanner_black_correction: base.scanner_black_correction,
    // v0.48.0 新增的五支同样不是求解目标：原样从 base 带走。
    c_filter_neutral: base.c_filter_neutral,
    m_filter_neutral: base.m_filter_neutral,
    y_filter_neutral: base.y_filter_neutral,
    enlarger_illuminant: base.enlarger_illuminant,
    glare_active: base.glare_active
  };
}

/** 求解失败的原因（成功返回空串）。给人看的短句，直接进状态行。 */
export function solveFailure(report: SolveReport | undefined | null): string {
  if (report === undefined || report === null) return '求解无响应';
  if (report.ok !== true) return report.error !== undefined && report.error.length > 0 ? report.error : '求解失败';
  if (report.result?.solved_params === undefined || report.result?.solved_params === null) {
    return '求解未返回参数';
  }
  return '';
}

/** `SOLVABLE` 的只读视图（测试与日志共用，避免两处各写一份键名）。 */
export function solvableKeys(): string[] {
  return SOLVABLE.slice(0);
}

/**
 * FR-14「一键测量场景」的失败人话，与 `solveFailure` 同一套口径：
 * `ok` 为假就是引擎/会话的错误原文，`ok` 为真则没有失败。
 * 单独一个函数是因为 `SceneLatitudeReport` 的嵌套与 `SolveReport` 不同，
 * 混用会让调用处写两层 `?.`（ArkTS 还要额外判 undefined）。
 */
export function latitudeFailure(report: SceneLatitudeReport | undefined | null): string {
  if (report === undefined || report === null) return '测量无响应';
  if (report.ok !== true) {
    return report.error !== undefined && report.error.length > 0 ? report.error : '测量失败';
  }
  return '';
}

/**
 * 拟合被拒时给用户看的原因：引擎在 `fit.issues` 里逐条写了 code + 人话。
 * 只取前两条——状态行只有一行，长了一截会被 `maxLines(1)` 吃掉尾巴。
 */
export function latitudeRefusal(report: SceneLatitudeReport | undefined | null): string {
  const fit = report === undefined || report === null || report.result === undefined
    ? undefined : report.result.fit;
  if (fit === undefined) return '引擎没有返回拟合结果';
  const issues = fit.issues;
  if (issues === undefined || issues.length === 0) return '这张照片的宽容度已经够用';
  const parts: string[] = [];
  for (let i = 0; i < issues.length && i < 2; i++) {
    const message = issues[i].message;
    if (message !== undefined && message.length > 0) parts.push(message);
  }
  return parts.length > 0 ? parts.join('；') : '拟合被拒';
}
