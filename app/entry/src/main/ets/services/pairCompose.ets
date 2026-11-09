/**
 * 做什么：135 半格双帧的**唯一拼版入口**——编辑器与批量导出共用同一份实现。
 * 依赖谁：model/halfFrame（几何 + 像素搬运）、services/imageService（12 MP 预算 / RGBA 读回）。
 * 被谁用：viewmodels/EditorVM、services/batchExport、services/filmPreviewService。
 *
 * v0.49.0 审查 B2/M3：
 * - B2：批量路径以前直接把原图送进引擎，引擎把同一张照片切成两窗（错位窗）。
 *   现在批量与编辑器都调 `composePairPrepared()`，不许两份拼版实现。
 * - M3：拼版以前在 UI 线程同步跑、且绕过 12 MP 预算。现在先按拼版输出反推的
 *   输入预算缩放（保证输出 ≤ `BORDER_PIXELS`），再分块让出事件循环。
 */
import {
  BORDER_PIXELS,
  cropToRatio,
  fitPixelBudgetForBorder,
  PreparedImage,
  preparedFromPixelMap,
  preparedToPixelMap
} from './imageService';
import {
  halfPairCanvas,
  halfPairCanvasAsync,
  halfPairGeometry,
  halfPairRatioError
} from '../model/halfFrame';
import { LogService } from './logService';

/**
 * 拼版输出的输入像素上限：输出 = 短边² × 37/24，最坏情况（方形源）下
 * 输入上限 = 12 MP × 24/37 ≈ 7.78 MP；按这个更保守的值缩放，任何画幅输出都不会超 12 MP。
 */
const PAIR_SOURCE_BUDGET = Math.floor((BORDER_PIXELS * 24) / 37);

/** 小图预览用的同步拼版（胶片行卡片预览，不做预算缩放）。 */
export function pairCanvasRgba(base: PreparedImage): PreparedImage | null {
  try {
    const geo = halfPairGeometry(base.width, base.height);
    const rgba = halfPairCanvas(base.rgba, base.width, base.height);
    return {
      rgba: rgba,
      width: geo.width,
      height: geo.height,
      sourcePixels: base.sourcePixels,
      budgetPixels: base.budgetPixels,
      downscaled: base.downscaled,
      bits: 8,
      nativeToken: '',
      dynamicRange: 'sdr8'
    };
  } catch (error) {
    return null;
  }
}

/**
 * 编辑器 / 批量共用：8bit 源 → 12 MP 预算内拼成 37:24（竖幅 24:37）。
 * 16bit 源返回 null（调用方按单格处理，不能把 nativeToken 悄悄降成 8bit）。
 */
export async function composePairPrepared(base: PreparedImage,
  logPath: string): Promise<PreparedImage | null> {
  if (base.nativeToken.length > 0) return null;
  try {
    const pixelMap = preparedToPixelMap(base);
    const fit = fitPixelBudgetForBorder(pixelMap, PAIR_SOURCE_BUDGET);
    const scaled = preparedFromPixelMap(fit.pm, base.sourcePixels, BORDER_PIXELS,
      fit.scaled || base.downscaled);
    const geo = halfPairGeometry(scaled.width, scaled.height);
    // v0.49.1 F1：送进引擎的画布必须严格 37:24。取偶后的比例误差正常应 <0.1%，
    // 超过引擎形状闸的 5% 就直接失败，不让一张错比例的图走到 render。
    const err = halfPairRatioError(geo.width, geo.height);
    if (err > 0.005) throw new Error(`pair canvas ${geo.width}x${geo.height} ratio err=${err}`);
    const rgba = await halfPairCanvasAsync(scaled.rgba, scaled.width, scaled.height);
    LogService.append(logPath, 'frame',
      `frame: pair compose ${geo.width}x${geo.height} from ${scaled.width}x${scaled.height} ` +
      `ratio_err=${(err * 100).toFixed(3)}% scaled=${fit.scaled ? 1 : 0} budget=${PAIR_SOURCE_BUDGET}`);
    return {
      rgba: rgba,
      width: geo.width,
      height: geo.height,
      sourcePixels: base.sourcePixels,
      budgetPixels: BORDER_PIXELS,
      downscaled: fit.scaled || base.downscaled,
      bits: 8,
      nativeToken: '',
      dynamicRange: 'sdr8'
    };
  } catch (error) {
    LogService.append(logPath, 'frame',
      `frame: pair compose FAILED ${error instanceof Error ? error.message : `${error}`}`);
    return null;
  }
}

/**
 * v0.49.1 F3/F4：单窗出片前把 8bit 源按片门形状居中裁切（24:18，竖幅 18:24）。
 * 引擎 `overscan.cpp` 的形状闸只认片门比例；裁切放在这里，编辑器和批量走同一份实现。
 * 16bit 源返回 null（不能把 nativeToken 悄悄降成 8bit；调用方改用几何裁切 / 引擎原生裁切）。
 */
export async function cropPreparedToAspect(base: PreparedImage, aspect: number,
  logPath: string): Promise<PreparedImage | null> {
  if (base.nativeToken.length > 0) return null;
  try {
    const pixelMap = preparedToPixelMap(base);
    const fit = fitPixelBudgetForBorder(pixelMap, BORDER_PIXELS);
    const cropped = await cropToRatio(fit.pm, aspect);
    const out = preparedFromPixelMap(cropped, base.sourcePixels, BORDER_PIXELS,
      fit.scaled || base.downscaled);
    LogService.append(logPath, 'frame',
      `frame: gate pre-crop ${aspect.toFixed(3)}:1 ` +
      `${base.width}x${base.height} -> ${out.width}x${out.height}`);
    return out;
  } catch (error) {
    LogService.append(logPath, 'frame',
      `frame: gate pre-crop FAILED ${error instanceof Error ? error.message : `${error}`}`);
    return null;
  }
}
