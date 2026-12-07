# v0.59.39 · R2 / R2b / R3 / R6 修复报告

> 来源：qa_tmp/report-0.59.38-filter-density-review.md
> 边界：只改允许清单内文件；未碰 S2Editor.ets、app.json5、cardService.ets、cardStrings.ets、
> engine-ohos/upstream/**、design/**、doc/**；未 commit/git add/revert；未跑 hvigor。
> 全部为宿主 Node 纯函数验证，无 UI/渲染结论。

## 1 现象（修复前，Node 复现）

1. `printDelta` = `{"enlarger_illuminant":"TH-KG3","film_bypass":true,"date_imprint_text":"x"}`
2. `grain_amount` type = string `"1.5"`；`shootJson` THREW: `params.grain_amount.toFixed is not a function`
3. `filmStockDelta` = `{"film_stock":"x","film_bypass":true,"y":""}`

- R2：三处裸模板拼接，手改配方引号可注入额外引擎键（`film_bypass` 改变渲染路径）。
- R2b：`applyRecipe` 未知相纸直接写 `selectedPaperId`，`print_stock` 让引擎整包拒绝。
- R3：`normalizeShoot` / `normalizePrint` 只 `??`，字符串数值让 `.toFixed` 抛错；未知 `auto_exposure_method` 整包拒绝。
- R6：上述静默修正无任何记录。

## 2 改法

### R2 注入收口
- `printParams.ets:585` `enlarger_illuminant` → `JSON.stringify`。
- `engineDelta.ets:141` `forcePrintStock` → `JSON.stringify(input.forcePrintStock)`。
- `renderLifecycle.ets:170` `film_stock` → `JSON.stringify(engineFilmId)`。
- `EditorVM.buildDelta` `print_stock` → `JSON.stringify(paperId)`。
- 新增 `normalizeIlluminant(raw)`：放行 `ILLUMINANT_OPTIONS` 10 个 id 与 `/^BB\d{3,5}$/`，其余回 `TH-KG3`。
- `preset.ets:210` 删除重复实现，`import { normalizePrint as normalizePrintBlock }` + 委托。

### R2b applyRecipe
- `paperKnown = findPaper(recipe.paperId) !== null`；`selectedPaperId = paperKnown ? recipe.paperId : compat.paperId`。
- 合法不兼容：不换纸，仅 toast + 日志（v0.49.0 M4 保留）；未知相纸回落 `compat.paperId`；
  胶片未知分支未知相纸回落 `DEFAULT_PAPER_ID`。日志追加 `known=/use=`。

### R3 数值收口
- `shootParams.numOr(raw, base, key) = Number.isFinite(raw) ? clampShoot(key, raw) : base`，14 个数值字段走它
  （先判有限，避免 `clampShoot` 非有限回 `r.lo`，如 `film_format_mm` 变 4 而非 35）。
- `normalizeExposureMethod`：只放行引擎 `params.cpp:429-434` 的 7 个方法，其余 `center_weighted`。
- `printParams.numOr` 同法收 13 个数值字段；布尔保持 `??`（本轮范围外）；`NEUTRAL_PRINT` 幂等（测试覆盖）。

### R6 静默修正留痕
- `shootCorrections` / `printCorrections`：纯函数、无 `@kit` import，返回
  `filter:"w99"->"";density:2->1;grain_amount:"1.5"->1` 形式，无修正返回 `''`。
- `projectStore.readRecipe` / `loadDraft`：normalize 前非空则 `LogService.append(..., 'import', ...)`。
- `presetService.importFromUri`：非空则 `console.warn('[PRESET] corrections ...')`。不弹 toast。

## 3 验收数值

### 3.1 单测
- 基线 `bash engine-ohos/tests/arkts/run.sh` rc=0，1743 ok / 0 failed；改后 rc=0，**1756 ok / 0 FAIL**（+13）。
  - `normalize.test.mjs` +6：字符串数值回中性、有限值夹（99→2 / 1→4）、NaN 回中性 base、
    `auto_exposure_method` 白名单、print 光源注入、`NEUTRAL_PRINT` 幂等、`normalizeIlluminant` BB/未知。
  - `delta.test.mjs` +7：`filmStockDelta` 注入只 1 键、合法 id 逐字节不变、`shootCorrections`、
    `printCorrections`、三处源码接线、preset 委托、`applyRecipe` 未知回落且不兼容不换纸。
- 轻门禁：check-invisibles 0；check-fr-table 819 引用 / 0 问题；check-ui-compliance 67 图标 / FAIL 0 / WARN 0 / badge 2.030。

### 3.2 修复后动态输出
1. `printDelta` = `{}` | keys = []
2. `grain_amount` = 1 type = number；`shootJson` `grain_amount` = 1
3. `filmStockDelta` = `{"film_stock":"x\",\"a\":1"}` | keys = `['film_stock']`
4. `print_stock` 值内注入串原样转义保留；`film_bypass` / `scan_film` 来自 `buildEngineParamsDelta` 正常字段
5. `print_exposure` = 1 type = number
6. `shootCorrections` = `filter:"w99"->"";density:2->1;grain_amount:"1.5"->1`
7. `printCorrections` = `illuminant:"nope"->"TH-KG3";print_exposure:"1.0"->1`

## 4 改动文件
- `app/entry/src/main/ets/model/printParams.ets`
- `app/entry/src/main/ets/model/shootParams.ets`
- `app/entry/src/main/ets/model/preset.ets`
- `app/entry/src/main/ets/model/engineDelta.ets`
- `app/entry/src/main/ets/model/renderLifecycle.ets`
- `app/entry/src/main/ets/viewmodels/EditorVM.ets`（仅 `applyRecipe` 与 `buildDelta`）
- `app/entry/src/main/ets/services/presetService.ets`
- `app/entry/src/main/ets/services/projectStore.ets`
- `engine-ohos/tests/arkts/normalize.test.mjs`
- `engine-ohos/tests/arkts/delta.test.mjs`

## 5 未做
- 未跑 hvigor（按边界，主会话统一构建）；ArkTS 未用对象展开 / untyped literal / 新 `@kit` import。
- 真机未验（纯函数与序列化）。

## 6 主会话复核（源码逐处确认）
- `printParams.ets:586`、`engineDelta.ets:142`、`renderLifecycle.ets:171`、`EditorVM.ets:2419` 均为 `JSON.stringify` 拼接。
- `printParams.ets:625` `normalizeIlluminant`；`:663` `normalizePrint` 走 `numOr`；`:680` `printCorrections`。
- `shootParams.ets:606` `numOr`；`:615` `normalizeExposureMethod`。
- `preset.ets:213` 委托 `normalizePrintBlock`。
- `EditorVM.ets:1358-1372` R2b 回落逻辑与日志字段（`known=` / `use=`）就位。
