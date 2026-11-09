/**
 * 做什么：批量套配方 / 批量导出的**纯逻辑**——配方合并、失败汇总、取消语义。
 * 依赖谁：`model/preset`（applyPlan）、`model/materials`（相纸兼容闸）、`Recipe` 仅类型。
 *         **不 import 任何 @kit**——本文件要能在 Node 上直跑（见 batch_service.test.mjs）。
 * 被谁用：pages/S1Home（批量套配方入口）、services/batchExport（单项合并/结果判定）。
 *
 * 合并策略（与 presetService 既有规则同源）：
 * - 调色 / 局部调整等**整块覆盖**，配方缺块时保留项目当前值；
 * - `sourceWidth` / `sourceHeight` / `sourceBits` / `createdAt` / `updatedAt` 等隐藏字段
 *   永远取项目当前值，配方里的这些字段不参与合并；
 * - 胶片切换后若相纸工艺不兼容，落回该胶片的默认相纸并在结果里注明。
 */

import { applyPlan } from '../model/preset';
import type { PresetBody } from '../model/preset';
import { ensureCompatiblePaper, findPaper } from '../model/materials';
import type { Recipe } from './projectStore';

/** 合并结果：可直接交给渲染/写盘的 recipe，外加一条给结果页的说明（无改动时为空串）。 */
export interface BatchMergeResult {
  recipe: Recipe;
  paperNote: string;
}

/** 把一张项目 recipe 与配方 body 合并（不写盘；写盘由调用方在渲染成功后做）。 */
export function mergeBatchRecipe(current: Recipe, preset: PresetBody): BatchMergeResult {
  const merged: Recipe = applyPlan(current, preset).merged;
  const compat = ensureCompatiblePaper(merged.filmId, merged.paperId);
  if (!compat.changed) return { recipe: merged, paperNote: '' };
  merged.paperId = compat.paperId;
  const paper = findPaper(compat.paperId);
  return {
    recipe: merged,
    paperNote: `相纸已改为 ${paper !== null ? paper.name : compat.paperId}`
  };
}

/** 单项失败：项目名 + 可读原因（结果页直接展示）。 */
export interface BatchFailure {
  id: string;
  name: string;
  reason: string;
}

/** 批量结果汇总（纯数据，UI 只负责排版）。 */
export interface BatchOutcomeSummary {
  ok: number;
  failed: number;
  cancelled: boolean;
  title: string;
}

/**
 * 结果汇总：`cancelled` 只在「用户点过取消且还有项目没开始」时为真。
 * 最后一项渲染期间点取消、但全部项都已处理完，不算取消（与 batchExport 的判定一致）。
 */
export function summarizeBatch(okCount: number, failures: BatchFailure[],
  cancelRequested: boolean, processed: number, total: number): BatchOutcomeSummary {
  const ok = Math.max(0, okCount);
  const failed = failures.length;
  const cancelled = cancelRequested && processed < total;
  const title = failed === 0 ? `成功 ${ok} 张` : `成功 ${ok} 张 · 失败 ${failed} 张`;
  return { ok: ok, failed: failed, cancelled: cancelled, title: title };
}

/** 队列在开始下一项之前是否应当停下：取消只影响**尚未开始**的项目。 */
export function shouldStopBeforeNext(cancelRequested: boolean): boolean {
  return cancelRequested;
}

/** 当前项是否已经完成（用于取消时区分「正在渲染」与「还没开始」）。 */
export function isCurrentItemDone(index: number, processed: number): boolean {
  return index < processed;
}
