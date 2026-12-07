/**
 * 做什么：判定「默认态直出」——用户要求重置后画面就是原图时，App 侧唯一的口径。
 * 依赖谁：frameParams / printParams / gradeParams / localAdjust / shootParams / materials
 *         （全是纯数据或纯函数，不 import @kit，Node 单测可直接跑）。
 * 被谁用：`viewmodels/EditorVM.ets`（开会话 / 每次 set_params 前算一次）。
 *
 * 为什么判定必须在 App 侧：引擎不知道 UI 的「默认」是什么——相纸默认值、中性滤镜
 * 是否由引擎查表得到、边框的实验开关是否打开，都只有 App 知道。引擎只收一个显式
 * 布尔键 `io.source_direct`（`params.cpp`，SHOOT 层、非 live、默认 false），条件
 * 不成立时一个字节都不发，老路径逐字节不变。
 *
 * 「默认态」的定义（用户 2026-11-16 裁决，0.59.3 起边框/日期背印改为直出内渲染）：
 * - 胶片 = 无（`film_bypass` 仍由 `noFilm` 表达）；
 * - 相纸 = 无胶片的默认相纸（`DEFAULT_PAPER_ID`）；
 * - 印相层全中性，且 C/M/Y 中性滤镜没有被手调过（`neutralManual === false`，
 *   引擎查表得到的值不算用户改动）；
 * - 边框 / 日期背印**不参与判定**：它们是「原图 + 用户选定的成品件」，引擎的
 *   直出路径自己用 `node_overscan` 画在画布上（0.59.3，`run_source_direct`），
 *   不再把用户踢回印相链导致主体换色调；
 * - 调色六杆 / LGG / 四通道曲线 / HSL 八带全中性；
 * - 局部调整无视觉作用（未开启，或 EV/色温/饱和全 0）；
 * - 前期层没有会被直出跳过的效果（宽容度 / 曝光补偿 / 镜头虚化 / 密度伽马 / EDR /
 *   彩色滤镜）。
 *
 * 几何**不在条件里**：旋转、翻转、裁切、透视在直出路径上仍然生效——它们决定
 * 「原图」的取景，不是成像风格。
 */

import type { FrameParams } from './frameParams';
import type { PrintParams } from './printParams';
import { NEUTRAL_PRINT } from './printParams';
import type { CurvesParams, GradeParams, HslParams, LggParams } from './gradeParams';
import { isNeutralCurves, isNeutralGrade, isNeutralHsl, isNeutralLgg } from './gradeParams';
import type { LocalAdjustParams } from './localAdjust';
import type { ShootParams } from './shootParams';
import type { GeometryParams } from './geometryParams';
import { DEFAULT_PAPER_ID } from './materials';

/** 判定所需的全部输入。几何字段不参与判定，只为把「几何仍生效」写进契约。 */
export interface SourceDirectState {
  /** 当前胶片是不是「无」。 */
  noFilm: boolean;
  /** 当前相纸 id。 */
  paperId: string;
  /**
   * 已按实验开关归一后的边框参数（`frameForEngine(frame, frameSettingOn())`）。
   * 不参与判定：直出路径会原样渲染用户选定的边框 / 日期背印；字段保留是因为
   * 编辑器和批量导出本来就要构造它，换结构没有收益。
   */
  frame: FrameParams;
  /** 印相层当前值。 */
  print: PrintParams;
  /** 用户是否手调过 C/M/Y 中性滤镜（true = 改过，直出必须关）。 */
  neutralManual: boolean;
  grade: GradeParams;
  lgg: LggParams;
  curves: CurvesParams;
  hsl: HslParams;
  local: LocalAdjustParams;
  /** 前期层：只取会被直出跳过的那几项。 */
  shoot: ShootParams;
  /** 不参与判定；测试用它钉住「几何非中性仍可直出」。 */
  geometry: GeometryParams;
}

/** 与 native `normalise()` / `samePrint` 同口径的中性容差。 */
const EPS = 1e-6;

function numEq(a: number, b: number): boolean {
  return Math.abs(a - b) < EPS;
}

/** 无胶片时的默认相纸。无胶片与所有相纸兼容，默认落在 `DEFAULT_PAPER_ID`。 */
export function isNoFilmDefaultPaper(paperId: string): boolean {
  return paperId === DEFAULT_PAPER_ID;
}

/** 印相层是否处于默认态（C/M/Y 中性滤镜按 `neutralManual` 单独处理）。 */
export function isNeutralPrintForSourceDirect(print: PrintParams, neutralManual: boolean): boolean {
  // 手调过中性滤镜 = 用户动过印相参数，不做直出。
  if (neutralManual) return false;
  return numEq(print.print_exposure, NEUTRAL_PRINT.print_exposure) &&
    numEq(print.m_filter_shift, NEUTRAL_PRINT.m_filter_shift) &&
    numEq(print.y_filter_shift, NEUTRAL_PRINT.y_filter_shift) &&
    numEq(print.preflash_exposure, NEUTRAL_PRINT.preflash_exposure) &&
    print.contrast_mask_active === NEUTRAL_PRINT.contrast_mask_active &&
    numEq(print.contrast_mask_highlights, NEUTRAL_PRINT.contrast_mask_highlights) &&
    numEq(print.contrast_mask_shadows, NEUTRAL_PRINT.contrast_mask_shadows) &&
    numEq(print.contrast_mask_core, NEUTRAL_PRINT.contrast_mask_core) &&
    numEq(print.contrast_mask_scale, NEUTRAL_PRINT.contrast_mask_scale) &&
    numEq(print.glare_amount, NEUTRAL_PRINT.glare_amount) &&
    print.glare_active === NEUTRAL_PRINT.glare_active &&
    numEq(print.scanner_lens_blur, NEUTRAL_PRINT.scanner_lens_blur) &&
    print.scanner_white_correction === NEUTRAL_PRINT.scanner_white_correction &&
    print.scanner_black_correction === NEUTRAL_PRINT.scanner_black_correction &&
    print.enlarger_illuminant === NEUTRAL_PRINT.enlarger_illuminant;
}

/**
 * 局部调整没有视觉作用：关闭，或 EV / 色温 / 饱和都回到 0（引擎同样短路）。
 * 用 `sameLocalAdjust` 比较会因 `active === true` 而判 false，但 active 而三量为
 * 0 时引擎是恒等（`node_local_adjust`），这里按视觉等价处理。
 */
export function localAdjustNeutral(local: LocalAdjustParams): boolean {
  if (!local.active) return true;
  return numEq(local.ev, 0) && numEq(local.temp, 0) && numEq(local.sat, 0);
}

/** 前期层没有直出会丢掉的效果。grain / halation / 耦合在 `film_bypass` 下本来就不跑。 */
function shootHasNoDirectibleEffect(shoot: ShootParams): boolean {
  return !shoot.scene_latitude_active &&
    numEq(shoot.exposure_compensation_ev, 0) &&
    numEq(shoot.lens_blur_um, 0) &&
    numEq(shoot.density_curve_gamma, 1) &&
    !shoot.extended_dynamic_range &&
    // 选了滤镜但密度 0%：光学上是恒等，允许直出；中间/满浓度都要走负片链。
    (shoot.camera_filter.length === 0 || numEq(shoot.camera_filter_density, 0));
}

/** 唯一判定入口。 */
export function shouldSourceDirect(state: SourceDirectState): boolean {
  if (!state.noFilm) return false;
  if (!isNoFilmDefaultPaper(state.paperId)) return false;
  // 边框 / 日期背印刻意不判：直出路径自己渲染它们（0.59.3）。
  if (!isNeutralPrintForSourceDirect(state.print, state.neutralManual)) return false;
  if (!isNeutralGrade(state.grade) || !isNeutralLgg(state.lgg) ||
    !isNeutralCurves(state.curves) || !isNeutralHsl(state.hsl)) return false;
  if (!localAdjustNeutral(state.local)) return false;
  if (!shootHasNoDirectibleEffect(state.shoot)) return false;
  // 几何刻意不判：旋转 / 翻转 / 裁切在直出路径上仍由 node_geometry 应用。
  return true;
}
