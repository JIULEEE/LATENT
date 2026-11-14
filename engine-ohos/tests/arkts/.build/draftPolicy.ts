/**
 * 做什么：未保存编辑自动恢复（v0.54.0 / 卡片 #51）的纯判定。
 * 依赖谁：无（只有数字/字符串比较，不 import 任何 @kit，也没有装饰器）。
 * 被谁用：viewmodels/EditorVM（何时写草稿）、pages/S2Editor（进编辑器时要不要提示恢复）。
 *
 * 背景：已提交的参数由 `recipe.json` 防抖落盘，不会丢；会丢的是 ① 拖动中还没松手的那一版、
 * ② 崩溃前最后一个防抖窗口。草稿 `draft.json` 只为这两种情况存在：
 *   - 拖动期间每 DRAFT_DEBOUNCE_MS 写一次（比 recipe 的 500 ms 慢，拖动时不频繁写盘）；
 *   - 任何一次 `recipe.json` 写成功就删草稿（已提交 = 草稿没有意义）；
 *   - 草稿记下写它时 `recipe.json` 的 `updatedAt`：配方后来又被改过（批量套配方 / 另一次编辑），
 *     旧草稿就作废，不能拿过时的参数覆盖新配方。
 */

/** 草稿写盘防抖（ms）：卡片 #51 建议 4 s。 */
export const DRAFT_DEBOUNCE_MS: number = 4000;
/** 草稿保鲜期：超过 7 天的草稿不再提示（用户早就忘了那次编辑）。 */
export const DRAFT_MAX_AGE_MS: number = 7 * 24 * 3600 * 1000;
/** 草稿格式版本：字段语义变了就升号，老草稿直接作废，不做迁移。 */
export const DRAFT_VERSION: number = 1;

/** 草稿元数据（与配方本体分开，便于 Node 单测）。 */
export interface DraftMeta {
  version: number;
  projectId: string;
  /** 写草稿那一刻盘上 `recipe.json` 的 updatedAt；0 = 当时还没有 recipe。 */
  baseUpdatedAt: number;
  /** 草稿写入时间（ms）。 */
  savedAt: number;
}

/** 草稿的处理结论。 */
export type DraftVerdict = 'offer' | 'discard' | 'none';

/**
 * 进编辑器时：这份草稿要不要提示恢复。
 * - `none`：没有草稿；
 * - `discard`：草稿无效（版本不对 / 不是这个工程 / 配方之后又被改过 / 过期 / 时间戳异常），应删掉；
 * - `offer`：弹「继续上次编辑」。
 */
export function draftVerdict(meta: DraftMeta | null, projectId: string, recipeUpdatedAt: number,
  now: number): DraftVerdict {
  if (meta === null) return 'none';
  if (meta.version !== DRAFT_VERSION) return 'discard';
  if (meta.projectId !== projectId) return 'discard';
  if (!Number.isFinite(meta.savedAt) || meta.savedAt <= 0) return 'discard';
  // 配方在草稿之后又被写过：草稿基于旧配方，恢复会覆盖较新的改动。
  if (meta.baseUpdatedAt !== recipeUpdatedAt) return 'discard';
  if (now - meta.savedAt > DRAFT_MAX_AGE_MS) return 'discard';
  // 时钟回拨导致的「未来草稿」：不信任。
  if (meta.savedAt - now > 60_000) return 'discard';
  return 'offer';
}

/** 两次草稿写入之间要不要真的落盘：内容与上一次完全相同就不写（拖到原值不必再写一次）。 */
export function draftChanged(lastJson: string, nextJson: string): boolean {
  return lastJson !== nextJson;
}
