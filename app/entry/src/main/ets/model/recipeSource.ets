/**
 * 做什么：`recipe.json` 里「这张照片是谁」的那几个字段（源图 EXIF / 原始 uri / 位深 / 内容指纹）
 *         在重写配方时怎么保留——纯函数。
 * 依赖谁：只用 services/projectStore 的 `Recipe` 类型（type-only，Node 单测里被擦掉）。
 * 被谁用：services/projectStore.saveRecipe。
 *
 * 为什么：这些字段只在导入时写一次，之后任何调用方（编辑器 currentRecipe、批量套配方、
 * 首页多选套配方）都可能拿一份**不带它们**的 Recipe 来保存。原来 `sourceExif` / `sourceUri`
 * 是「调用方给什么写什么」，批量套一次配方就把相机 EXIF 与拍摄时间永久抹掉
 * （`shotAt` 变 0，首页连拍分组消失，之后的导出也不再带相机信息）。
 *
 * 规则只有一条：调用方给了（`!== undefined`）就用调用方的，没给就沿用盘上的。
 * 与 `EditorVM.applyRecipe` 对 `recipe.sourceExif === undefined` 的「不冲掉」同一语义。
 * 注意 `neutralManual` / `latitudeCurve` **不在**这里：它们是配方参数，`undefined` 的含义是
 * 「没手调 / 没测过」，不能从盘上回填（否则撤销测量之后旧曲线会复活）。
 */
import type { Recipe } from '../services/projectStore';
import type { SourceExif } from '../services/exifReader';
import type { RawWb } from './rawGuard';

export interface SourceFields {
  sourceBits?: number;
  sourceExif?: SourceExif;
  sourceUri?: string;
  sourceBytes?: number;
  sourceHash?: string;
  /** G9：RAW 标记与解码白平衡。同规则：调用方给了用给的，没给沿用盘上的。 */
  sourceRaw?: boolean;
  rawWb?: RawWb;
  /** v0.55.0 leftover / 项 3：旧片门裁切迁移标记。同规则：给了用给的，没给沿用盘上的（迁移只做一次）。 */
  gateCropMigrated?: number;
}

/** `next` 是调用方要保存的配方，`existing` 是盘上现有的（没有就是 null）。 */
export function keepSourceFields(next: Recipe, existing: Recipe | null): SourceFields {
  return {
    sourceBits: next.sourceBits !== undefined ? next.sourceBits
      : (existing !== null ? existing.sourceBits : undefined),
    sourceExif: next.sourceExif !== undefined ? next.sourceExif
      : (existing !== null ? existing.sourceExif : undefined),
    sourceUri: next.sourceUri !== undefined ? next.sourceUri
      : (existing !== null ? existing.sourceUri : undefined),
    sourceBytes: next.sourceBytes !== undefined ? next.sourceBytes
      : (existing !== null ? existing.sourceBytes : undefined),
    sourceHash: next.sourceHash !== undefined ? next.sourceHash
      : (existing !== null ? existing.sourceHash : undefined),
    sourceRaw: next.sourceRaw !== undefined ? next.sourceRaw
      : (existing !== null ? existing.sourceRaw : undefined),
    rawWb: next.rawWb !== undefined ? next.rawWb
      : (existing !== null ? existing.rawWb : undefined),
    gateCropMigrated: next.gateCropMigrated !== undefined ? next.gateCropMigrated
      : (existing !== null ? existing.gateCropMigrated : undefined)
  };
}
