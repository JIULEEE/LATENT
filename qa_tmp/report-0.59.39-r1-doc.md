# v0.59.39 R1 · design/39 槽位 60vp → 52vp

> 日期：2026-12-07 · 来源：qa_tmp/report-0.59.38-filter-density-review.md §3 R1
> 边界：仅改 `design/39-v0.59.37-滤镜密度.md`；未改代码 / 其它文档 / app.json5；未 commit。

## 1 现象
`design/39` 写「固定槽位 60vp（单控件；双控件 80）」「都在 60vp 固定槽内居中」，与 `design/18` 冻结表「控件槽 52」冲突。实际值：
- `app/entry/src/main/ets/theme/layout.ets:117` `slotH: 52`
- `pages/S2Editor.ets:250` `DECK_SLOT_H = EDITOR.slotH`
- `PrintSlider.ets:33` `ROW_H = 48`（rowMode）
- `S2Editor.ets:394` 的「16+44=60」属于**非 rowMode** 分支；`shootSlider` 传 `rowMode: true`（`S2Editor.ets:6110-6111`），不适用。

## 2 改法
| 行 | 改前 | 改后 |
|---|---|---|
| :22 | 固定槽位 60vp（单控件；双控件 80） | 固定槽位 52vp（单控件；双控件 80） |
| :36 | 都在 60vp 固定槽内居中 | 都在 52vp 固定槽内居中 |
| :61 | — | 新增修订行 `v0.59.39 · R1 修正`，注明依据与 60 的来源 |

## 3 验收数值
- `grep -n "52vp\|60vp" design/39-v0.59.37-滤镜密度.md` → :22 / :36 为 52vp；:61 仅作为修订记录引用 `60vp → 52vp`；无其它残留。
- `check-invisibles.py` rc=0（无不可见字符）。
- `check-fr-table.py` rc=0（819 引用 / 0 问题）。
