# C1-d 报告：首页批量套配方 + 批量导出

日期：2026-11-08
范围：`pages/S1Home.ets` 多选底栏、`services/batchExport.ets`、`components/PresetPickerSheet.ets`、`model/batchMath.ets`、纯函数测试、文档。

## 1. 改动文件与行

| 文件 | 改动 | 行 |
|---|---|---|
| `app/entry/src/main/ets/model/batchMath.ets` | **新增** 67 行：`BatchPhase`、`sanitizeFileStem`、`batchTimestamp`、`batchExportName`、`batchProgressText`、`batchPhaseLabel`、`batchSummary` | 1–67 |
| `app/entry/src/main/ets/services/batchExport.ets` | **新增** 333 行：`BatchOptions/BatchProgress/BatchFailure/BatchResult`、`BatchExporter`（`runBatch` :105、`runOne` :138、`fullDelta` :272、`moveToBatchDir` :303） | 1–333 |
| `app/entry/src/main/ets/components/PresetPickerSheet.ets` | **新增** 128 行：`export struct PresetPickerSheet`（:14），`@Param presets` / `@Event onPick/onClose` | 1–128 |
| `app/entry/src/main/ets/pages/S1Home.ets` | 导入 5 组；`@Local` 批量状态（:251 起）；`batchExporter` 字段；方法 `batchLocked/openPresetPicker/openQualityPicker/closeBatchSheet/applyPresetToSelection/startBatch/cancelBatch`（:385–511）；`@Builder bulkActionBar`（:1384）、`batchSheet`（:1433）、`qualitySheet`、`qualityRow`、`batchResultSheet`、`batchProgressOverlay`（:1578）；`build()` 挂配方/画质 sheet（:2118）、结果 sheet（:2132）、底栏（:2142）、进度浮层（:2182）；`titleMenu`/卡片点击/长按加 `batchLocked()` 拦截 | 多处 |
| `app/entry/src/main/ets/services/projectStore.ets` | `saveRecipe` 写回补 `sourceBits: recipe.sourceBits`（防止 16bit 项目被套配方降为 8bit） | :282 |
| `engine-ohos/tests/arkts/batch.test.mjs` | **新增** 145 行，8 条纯函数测试 | 1–145 |
| `engine-ohos/tests/arkts/run.sh` | 在 `preset_test.mjs` 前插入 `node batch.test.mjs` | 1 行 |
| `doc/05-开发文档/135-批量套配方与批量导出.md` | **新增** 165 行 | 1–165 |

未改：`services/exportService.ets` 对外签名（复用 `gallery=null` + 可选字段）、`pages/S2Editor.ets`、`components/PresetSheet.ets`、`app/AppScope/app.json5`、引擎 C++。

## 2. 队列状态机（文字）

```
IDLE
  └─ runBatch(ids, opts)
       ├─ running=true, cancelled=false
       ├─ mkdir filesDir/exports/batch
       ├─ presetId ? presetService().load() : null   （失败→整批抛出）
       └─ for i in 0..total-1:
            ├─ cancelled? → result.cancelled=true; break
            └─ runOne(i)
                 apply   : loadProject → [applyPlan → saveRecipe]
                 prepare : prepareImage / prepareTiff / prepareRaw
                 render  : openSession → setSessionParams(fullDelta)
                           → renderSession(full|preview)
                 export  : exportJpeg(gallery=null) → rename → batch/
                 finally : closeSession(token) → disposePrepared()
                 catch   : failed.push({id,name,reason})，继续下一项
       ├─ running=false
       └─ return { ok[], failed[], cancelled, dir }
```

取消：`cancel()` 只置标记；当前项完整跑完，下一项开始前退出（不中断 render）。
单项阶段：`apply → prepare → render → export`，UI 文案「正在套用配方 / 正在解码原图 / 正在显影 / 正在导出」。

## 3. 单测

命令：`bash engine-ohos/tests/arkts/run.sh`
结果：**exit 0，128 项通过，0 项失败**（新增 `batch.test.mjs` 8 项：文件名清洗 3、命名/进度/文案 3、`applyPlan` 项目字段保留 1、顺序套两个配方 1）。

关键断言：
- `sanitizeFileStem('a/b:c*?"<>|d') === 'a_b_c______d'`；
- `batchExportName` 同毫秒不同名；
- `applyPlan` 保留 `sourceWidth/sourceHeight/sourceBits/createdAt/updatedAt`，第二个配方覆盖 `filmId/paperId`。

## 4. 合规检查

命令：`python engine-ohos/scripts/check-ui-compliance.py`
结果：扫描 90 个 `.ets`，检查 47 处图标，**FAIL 0 · WARN 0 · RESULT PASS**。
- 新增无 `SymbolGlyph`/`Image` 图标；按钮均为文字，高 44vp；
- 无新增 `@Entry` 页，不涉及转场；
- 进度浮层/抽屉沿用现有深色 token，无新增低对比度硬编码色值。

## 5. 未做项

1. **未构建 HAP**、未写 `app/AppScope/app.json5`、未跑 `verify-release.sh`（按要求合并后统一出包）。
2. 未改 `doc/05-开发文档/45-FR实现对照表.md` 与 `doc/00-项目总览与路线图.md`（版本行属收口代理；FR 条目建议收口时补「批量套配方/批量导出」两行）。
3. 未做跨页全局渲染互斥（仅首页内锁）；未做批量失败自动重试；未批量写相册（只落 `filesDir/exports/batch`）。
4. 未在真机验证观感/内存峰值（本轮无构建，模拟器也不适用 Vulkan 结论）。

## 6. 交付摘要（末 6 行）

1. 新增文件：`model/batchMath.ets`、`services/batchExport.ets`、`components/PresetPickerSheet.ets`、`tests/arkts/batch.test.mjs`、`doc/05-开发文档/135-批量套配方与批量导出.md`。
2. 入口按钮位置：首页多选态底部操作条，距底 96vp，`[套用配方] [导出] [删除]`。
3. 单测数：8 条（`batch.test.mjs`），全仓 ArkTS 128 项通过。
4. 与配方 UI 的耦合点：`presetService().list/load` + `model/preset.applyPlan`；`PresetPickerSheet` 仅消费 `PresetMeta`，未改 `PresetSheet.ets`。
5. 队列：串行、每项独立会话、`finally` 关会话 + 释放 prepared；取消在当前项完成后生效。
6. 验证：`check-ui-compliance.py` FAIL 0；未构建、未改版本号。
