/**
 * 做什么：批量导出里**不碰文件、不碰引擎**的纯函数：文件名清洗、进度文案、阶段文案、结果文案。
 * 依赖谁：model/preset 的 applyPlan、model/materials 的相纸兼容；仍是纯函数，不碰文件/引擎，可在 Node 直接跑（见 `engine-ohos/tests/arkts/batch.test.mjs`）。
 * 被谁用：services/batchExport、pages/S1Home。
 *
 * 为什么单独拆出来：文件名里混进 `/`、`:`、换行会直接让 `renameSync` 失败；这些规则
 * 必须能单测，不能等到真机上导出 30 张才发现第 7 张名字非法。
 */
import type { PresetBody } from './preset.ts';
import type { Recipe } from '../services/projectStore';
import { applyPlan } from './preset.ts';
import { ensureCompatiblePaper, findPaper } from './materials.ts';
import type { PrintParams } from './printParams.ts';
import { NEUTRAL_PRINT, engineBaselinePrint, normalizePrint, printDelta } from './printParams.ts';

/** 批量队列的阶段。顺序即单项处理顺序。 */
export type BatchPhase = 'apply' | 'prepare' | 'render' | 'export';

/** 文件名主干的长度上限（按字符算，UTF-16 代理对可能占两位，留足余量）。 */
const STEM_MAX = 48;

/**
 * 清洗项目名 → 可安全落盘的文件名主干。
 * - 去掉路径分隔符、Windows/鸿蒙都不接受的字符、控制字符；
 * - 连续空白压成一个下划线；
 * - 首尾的点和空格去掉（`...` / ` . ` 在部分文件系统上不可见）；
 * - 空串退回「未命名」，超长截断。
 */
export function sanitizeFileStem(raw: string): string {
  let text = raw.length > 0 ? raw.trim() : '';
  text = text.replace(/[\\/:*?"<>|\u0000-\u001f]/g, '_');
  text = text.replace(/\s+/g, '_');
  text = text.replace(/^\.+|\.+$/g, '');
  if (text.length > STEM_MAX) text = text.slice(0, STEM_MAX);
  return text.length > 0 ? text : '未命名';
}

/** `YYYYMMDD_HHmmssSSS`（本地时间）：批量文件名里的时间戳，毫秒保证同一批不重名。 */
export function batchTimestamp(timestamp: number): string {
  const d = new Date(timestamp);
  const pad2 = (n: number): string => (n < 10 ? `0${n}` : `${n}`);
  const ms = d.getMilliseconds();
  const pad3 = ms < 10 ? `00${ms}` : (ms < 100 ? `0${ms}` : `${ms}`);
  return `${d.getFullYear()}${pad2(d.getMonth() + 1)}${pad2(d.getDate())}_` +
    `${pad2(d.getHours())}${pad2(d.getMinutes())}${pad2(d.getSeconds())}${pad3}`;
}

/** 批量导出的最终文件名：`<项目名>_<时间戳>.jpg`。 */
export function batchExportName(label: string, timestamp: number): string {
  return `${sanitizeFileStem(label)}_${batchTimestamp(timestamp)}.jpg`;
}

/** 进度文案：`3/12`（index 从 0 开始）。 */
export function batchProgressText(index: number, total: number): string {
  if (total <= 0) return '0/0';
  const done = Math.max(0, Math.min(total, index + 1));
  return `${done}/${total}`;
}

/** 阶段文案：给进度浮层用，和 `BatchPhase` 一一对应。 */
export function batchPhaseLabel(phase: BatchPhase): string {
  if (phase === 'apply') return '正在套用配方';
  if (phase === 'prepare') return '正在解码原图';
  if (phase === 'render') return '正在显影';
  return '正在导出';
}

/** 结果标题：「成功 N 张 · 失败 M 张」；全成功时不显示失败段。 */
export function batchSummary(okCount: number, failedCount: number): string {
  const ok = Math.max(0, okCount);
  const failed = Math.max(0, failedCount);
  return failed === 0 ? `成功 ${ok} 张` : `成功 ${ok} 张 · 失败 ${failed} 张`;
}

/**
 * 下一项开始前是否要停：取消只置标记，当前项必须完整跑完。
 * 抽成纯函数是为了让「取消不是立即中断」这条语义能单测。
 */
export function batchShouldStop(cancelRequested: boolean): boolean {
  return cancelRequested;
}

/** 批次是否算「被取消」：取消且还有剩余项没处理；最后一项期间取消不算。 */
export function batchCancelled(cancelRequested: boolean, processed: number, total: number): boolean {
  return cancelRequested && processed < total;
}


/**
 * 批量套配方的合并规则（单测见 `batch.test.mjs`）：
 * - 配方替换显影参数（胶片/相纸/印相/前期/边框/调色）；
 * - **项目专属字段不覆盖**：`geometry` / `localAdjust` / `source*` / `createdAt` 保持项目原值，
 *   用户已经拉好的裁切、局部调整不会被一份配方抹掉；`source*` 含 `sourceExif` / `sourceUri`
 *   （由 `applyPlan` 保证：丢了它们导出的 JPEG 就没有相机 EXIF，首页连拍分组也会散）；
 * - 胶片与相纸工艺不兼容时静默换默认相纸，返回 note 让结果清单逐项说明。
 */
export interface BatchMerge {
  recipe: Recipe;
  paperNote: string;
}

export function mergeBatchRecipe(current: Recipe, preset: PresetBody): BatchMerge {
  const merged = applyPlan(current, preset).merged;
  // applyPlan 本身是编辑器「整体套用」语义；批量入口额外保护用户几何/局部调整。
  merged.geometry = current.geometry;
  merged.localAdjust = current.localAdjust;
  const compat = ensureCompatiblePaper(merged.filmId, merged.paperId);
  if (!compat.changed) return { recipe: merged, paperNote: '' };
  merged.paperId = compat.paperId;
  const paper = findPaper(compat.paperId);
  return {
    recipe: merged,
    paperNote: `相纸已改为 ${paper !== null ? paper.name : compat.paperId}`
  };
}

/**
 * 批量导出的尺寸规则（`exportService` 的 `upscaleToLongEdge` / `fitLongEdge`）。
 * - `preview`：界面写的是「预览画质 · 长边约 1600」，所以**不放大**，超过 1600 的压回 1600；
 * - `full`：批量档位固定 3400 长边（设计文档 §7.4、测试报告 §4：
 *   小图补到 3400，超大图压回 3400）。
 */
export const BATCH_PREVIEW_LONG_EDGE = 1600;
export const BATCH_FULL_LONG_EDGE = 3400;

export interface BatchExportEdges {
  upscaleToLongEdge: number;
  fitLongEdge: number;
}

export function batchExportEdges(quality: string): BatchExportEdges {
  if (quality === 'preview') return { upscaleToLongEdge: 0, fitLongEdge: BATCH_PREVIEW_LONG_EDGE };
  return { upscaleToLongEdge: BATCH_FULL_LONG_EDGE, fitLongEdge: BATCH_FULL_LONG_EDGE };
}

/**
 * 新会话要下发的印相层 JSON（批量 / 配方预览共用）。
 *
 * 新会话里 C/M/Y 中性滤镜是引擎 `digest()` 按「相纸 × 光源 × 胶片」查表的值，不是 0/65/55。
 * 编辑器的规则（`EditorVM.resetPrintBaseline` / `reconcileNeutral`）：
 * - 用户没手调过（`neutralManual !== true`）→ **跟引擎走**，存盘的那三个数只是上次的读数，不下发；
 * - 手调过 → 与引擎真值不同才下发。
 * 原来这里是 `printJson(print)`（对比 0/65/55）：配方换了胶片/相纸、或兼容闸把相纸换掉之后，
 * 存盘的旧读数会被当成用户值发给引擎，批量出片与编辑器差几个 CC。
 *
 * @param engineC/M/Y 开会话回包里的引擎真值；回包没带就传 NaN（退回对比 0/65/55）。
 */
export function sessionPrintJson(raw: PrintParams | undefined, neutralManual: boolean,
  engineC: number, engineM: number, engineY: number): string {
  const print = normalizePrint(raw);
  if (!neutralManual) {
    // 基线的中性值取自己 → 三个中性键的差恒为 0，一个都不发。
    return printDelta(print, engineBaselinePrint(print.c_filter_neutral, print.m_filter_neutral,
      print.y_filter_neutral));
  }
  const known = Number.isFinite(engineC) && Number.isFinite(engineM) && Number.isFinite(engineY);
  return printDelta(print, known ? engineBaselinePrint(engineC, engineM, engineY) : NEUTRAL_PRINT);
}
