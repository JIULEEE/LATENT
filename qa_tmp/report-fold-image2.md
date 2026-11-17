# 报告 · 折叠屏图片高度合规（第二批）

- 日期：2026-11-08
- 范围：`pages/S1Home.ets`、`pages/SampleMatrixPage.ets`、`model/rowDataSource.ets`（仅注释）
- 约束遵守：未构建、未写 `app/AppScope/app.json5`、未碰 `S2Editor.ets` / 引擎 / 市场详情

## 1 现象

| # | 位置 | 改前 | 倍数 |
|---|---|---|---|
| 1 | `pages/S1Home.ets` 项目卡 `aspectRatio(1)`，4 列 | 360vp 单卡 76vp → 720vp 单卡 166vp | 2.184 |
| 2 | `pages/SampleMatrixPage.ets` 单元 `aspectRatio(1.5)`，2 列 | 360vp 单元 160vp → 720vp 单元 340vp | 2.125 |

两处都是「宽度驱动高度且无上限」。加 `maxHeight` 会把缩略图压扁、改变裁切，
所以改用**列数自适应**：屏变宽时加列，单卡/单元宽度基本不变。

## 2 改法

### 2.1 首页（`S1Home.ets`）

- 新增 `const HOME_CARD_MIN_W = 76`（360vp / 4 列时的单卡宽）。
- 新增 `@Local columns = 4`、`calcColumns(width)`：
  `columns = max(4, floor((content + SPACE.s) / (HOME_CARD_MIN_W + SPACE.s)))`，`content = width - 2*SPACE.pageH`。
- `rowChunks()` / `fillers()` 由写死 4 改为 `this.columns`。
- 列数在 `Scroll.onAreaChange` 里按 `now.width` 重算（折叠/展开/分屏都会触发）；
  `@Monitor('columns')` → `rowSource.setRows(rowChunks())` 重建 LazyForEach 行。

### 2.2 样张矩阵（`SampleMatrixPage.ets`）

- 新增 `const MATRIX_CELL_MIN_W = 160`、`@Local columns = 2`、`calcColumns(width)`、
  `columnsTemplate()`（生成 `'1fr 1fr …'`）。
- `Grid` 由写死 `'1fr 1fr'` 改为 `this.columnsTemplate()`；
  `Grid.onAreaChange` 按 `now.width` 重算列数。
- 图片仍用 `aspectRatio(1.5)` + `ImageFit.Cover`，比例不变形。

## 3 数学验收

首页 `cardW = (content - (columns-1)*8) / columns`，`cardH = cardW`：

- 360vp：`floor(336/84)=4` 列 → `(328-24)/4 = 76.000vp`（与改前相同）
- 720vp：`floor(696/84)=8` 列 → `(688-56)/8 = 79.000vp`（改前 166vp）
- 改后倍数 **79.000 / 76.000 = 1.039**（改前 2.184）；430→860 = **0.908**

矩阵 `cellH = cellW / 1.5`：

- 360vp：`floor(336/168)=2` 列 → `(328-8)/2 = 160.000` 宽 → 高 **106.667vp**
- 720vp：`floor(696/168)=4` 列 → `(688-24)/4 = 166.000` 宽 → 高 **110.667vp**
- 改后倍数 **110.667 / 106.667 = 1.038**（改前 2.125）；430→860 = **1.031**

手机竖屏未变依据：360–430vp 内两页列数分别恒为 4 / 2（`(328+8)/84=4.00`、`(398+8)/84=4.83`；
`(328+8)/168=2.00`、`(398+8)/168=2.42`），单卡 76vp、单元 160vp 与改前逐位相同；
间距、圆角、勾选圈、`ImageFit.Cover` 均未改。

## 4 门禁

- `bash engine-ohos/tests/arkts/run.sh` → 83 passed, 0 failed, ALL OK
- `python engine-ohos/scripts/check-ui-compliance.py` → 44 处图标 · FAIL 0 · RESULT: PASS
- `python engine-ohos/scripts/check-invisibles.py .` → 无不可见字符
- 真机 `uitest dumpLayout` 待统一打包后补（本轮按要求不构建）

---
- 首页列数规则：columns = max(4, floor((W-32+8)/84))，360vp→4 列/76.000vp，720vp→8 列/79.000vp
- 首页倍数：79.000 / 76.000 = 1.039（改前 2.184）
- 矩阵列数规则：columns = max(2, floor((W-32+8)/168))，360vp→2 列/160.000vp，720vp→4 列/166.000vp
- 矩阵倍数：110.667 / 106.667 = 1.038（改前 2.125）
- 门禁结果：arkts 83 passed / 0 failed；check-ui-compliance FAIL 0 RESULT PASS
- 约束：未构建、未写 app.json5、未碰 S2Editor / 引擎 / 市场详情
