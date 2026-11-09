/**
 * 做什么：首页多选态的「全选 / 全不选」选择算法。
 *
 * 为什么抽成纯函数：这段逻辑有三个入口会问同一个问题（顶栏按钮文案、按钮动作、以后的批量入口），
 * 而三态（空选 / 部分选 / 全选）在页面里靠 `if` 拼容易漏掉「部分选也要补满」这一档。
 * 抽出来后可以脱离设备用 Node 直接跑（`engine-ohos/tests/arkts/selection.test.mjs`）。
 *
 * 依赖谁：无（不 import 任何 @kit、不碰 ArkTS 装饰器）。
 * 被谁用：pages/S1Home.ets（`HomeSelectState.toggleAll` + 顶栏「全选 / 全不选」文案）。
 */

/** 当前列表是否已被全部选中（空列表不算全选：没有东西可选时按钮该置灰而不是变「全不选」）。 */
export function allSelected(allIds: string[], selectedIds: string[]): boolean {
  if (allIds.length === 0) return false;
  if (selectedIds.length < allIds.length) return false;
  for (let i = 0; i < allIds.length; i++) {
    if (selectedIds.indexOf(allIds[i]) < 0) return false;
  }
  return true;
}

/**
 * 点一下「全选 / 全不选」之后的新选中集：
 * - 已全选（含选中数超出列表的脏状态）→ 清空；
 * - 空选 / 部分选 → 补满成当前列表的全部 id。
 *
 * 返回值总是新数组（不改入参）：`homeSel.ids` 是 @Trace 的，原地 push 不会触发刷新。
 */
export function toggleAllIds(allIds: string[], selectedIds: string[]): string[] {
  if (allSelected(allIds, selectedIds)) return [];
  return allIds.slice();
}
