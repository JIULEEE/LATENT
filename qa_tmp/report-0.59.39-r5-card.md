# v0.59.39 R5 · 参数卡「画幅 / 光源」常显 + 滤镜追加行

> 日期：2026-12-07 · 来源：qa_tmp/report-0.59.38-filter-density-review.md §R5
> 边界：仅改 services/cardService.ets、model/cardStrings.ets；未碰 S2Editor.ets / app.json5；未 commit；未跑 hvigor。
> 真机未连接，渲染未截图验证，宽度为理论估算（真机待补）。

## 1 现象
参数卡 1/3 右列第 2 格，装镜头滤镜后整格被替换为「滤镜 / 密度」（`No.8 黄 · 50%`），原「画幅 / 光源」被挤掉，画幅与放大机光源信息在导出卡上丢失。

## 2 改法
`cardService.ets` `drawGrid`：
- 右列第 2 格永远 `drawCell(right, rows[1], s.cameraFilter, `${snapshot.filmFormat} · ${snapshot.enlarger}`, false, s)`。
- 若 `snapshot.cameraFilter.length > 0`，同格下方追加：
  `${s.filterPrefix} ${cameraFilterName(id)} · ${filterDensityText(density)}`，
  `drawText(right, rows[1] + 68, 18, TEXT_SECONDARY, 600)`。
- 复用现有 `drawText` / `TEXT_SECONDARY` / 18px，无新增颜色或字号常量。

`cardStrings.ets`：`CardStrings` 新增 `filterPrefix`；ZH `'滤镜'`、EN `'Filter'`。

## 3 验收数值 / 理论宽度
| 项 | 数值 |
|---|---|
| 值行 24px | y+38 → y+62（rows[1]=574 → 612–636） |
| 追加行 18px | y+68 = 642 → 660 |
| 下一行标签 | y+122 = 696，与追加行底 660 间距 36px |
| 右列可用宽 | x=548 → 约 1044，约 496px |
| 最长文案 | `滤镜 No.8 黄 · 50%` 18px ≈ 150–170px，余量充足 |

结论：理论宽度可容·真机待补。

## 4 自检
- `cardService.ets` 字面量 `grep -cE "#[0-9A-Fa-f]{6}|rgba\("` 7 → 7（不变）；`cardStrings.ets` 0 → 0。
- `check-ui-compliance.py`：检查 67 处图标 · FAIL 0 · WARN 0 · RESULT: PASS。
- 未跑 hvigor，编译由主会话统一执行。

## 5 遗留
- `cameraFilterDensity` 在 cardService 内已无调用方（字段仍由 EditorVM 的 RecipeSnapshot 提供），保留未删。
- 真机导出卡截图待补。
