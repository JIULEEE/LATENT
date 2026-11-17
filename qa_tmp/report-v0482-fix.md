# v0.48.2 审查问题修复报告

- 版本：v0.48.2（未改 `app/AppScope/app.json5`，未构建，留给下一轮合并出包）
- 范围：`qa_tmp/review-preset-batch.md` 的 2 阻断 + 13 重要
- 门禁：`run.sh` 全绿；`check-ui-compliance.py` FAIL 0；`check-invisibles.py` 无不可见字符；`check-fr-table.py` 0 问题

## 阻断

### B1 结果弹层「完成」按钮无效
- 改法：结果页的锚点是 `batchResultVisible`，旧代码点击时却调 `closeBatchSheet()`（只关 `batchSheetVisible`），所以弹层不消失。改为关闭 `batchResultVisible`，并复位 `batchOk / batchFailures / batchDir / batchFirstPath / batchCancelled / batchDirFailed / batchDirError`。
- 位置：`app/entry/src/main/ets/pages/S1Home.ets:1646-1660`
- 验证：静态确认 `onClick` 只改结果页状态；`bindSheet` 的 `onDisappear` 也同步置 false。真机点击待下一轮出包后补。

### B2 单击即套用且清空撤销栈
- 改法：
  1. 单击卡片只切换 `selectedId`（高亮 2vp accent 边框），底部出现 44vp「套用「配方名」」按钮；双击卡片或点该按钮才套用。
  2. `EditorVM.applyPreset()` 先把套用前的完整 `Snapshot` 压入 `undoStack`，`layer='preset'`、`label='套用配方'`，保留既有撤销栈；随后 `applyRecipe(recipe, true)` 不再清空历史。撤销走既有 `undo() → applySnapshot()`，`applySnapshot` 对 `preset` 层触发重建。
  3. 套用后不立即写盘，仍由 `rebuildShoot → scheduleRecipeSave` 的 500ms 防抖/退出 `persistRecipeNow` 落盘。
- 位置：`app/entry/src/main/ets/components/PresetSheet.ets:474-495, 741-753`；`app/entry/src/main/ets/viewmodels/EditorVM.ets:227, 1105-1106, 1208, 1283-1296, 3606-3628`
- 验证：新增 2 条 B2 语义测试（`applyPlan` 不修改 current、套用后可还原）；撤销栈/撤销标签静态检查通过。

## 重要

| 编号 | 改法 | file:line | 验证 |
|---|---|---|---|
| M1 | `PresetBody` 参数块改为可选；`decodePresetFile` 只在块存在时补块内默认，缺块保持 `undefined`；`applyPlan` 逐字段 `?? current` | `model/preset.ets:59-78, 287-306, 354-378` | 新增 6 条单测（缺 grade/lgg/curves/hsl/geometry/frame） |
| M2 | 保留 `applyPlan` 的 `shootChanged/printChanged/gradeChanged`，按 merged 与 current 的实际块深度比较，未留死代码 | `model/preset.ets:354-381` | 单测覆盖三 flag；grep 无未使用调用 |
| M3 | `PresetPickerSheet` 统一 `thumbUri()` 拼 `file://`，并加 `onError` 兜底 | `components/PresetPickerSheet.ets:22-25, 111-119` | 静态检查路径前缀 |
| M4 | `onApply` 改为 `Promise<void>`，`await` 成功后才 toast/关闭；失败保留弹层 + 中文原因 | `components/PresetSheet.ets:37, 183-193`；`pages/S2Editor.ets:6531-6536` | 失败路径静态确认不关闭 |
| M5 | 缩略图先写 `thumb.jpg.tmp` 再 `renameSync`；失败删 tmp、保留旧封面；`packToPath` 用 `finally` 关文件并 `packer.release()` | `services/presetService.ets:393-467` | 静态检查异常路径 |
| M6 | 批量套配方改为先在内存 `applyPlan` 供渲染，**渲染成功后**才 `saveRecipe`；渲染失败 recipe 不变 | `services/batchExport.ets:210-212, 262-265` | 代码路径确认 |
| M7 | 记录 `processed`；仅当 `cancelled && processed < total` 才报已取消 | `services/batchExport.ets:169-188`；`pages/S1Home.ets:1580-1585` | 最后一项取消 → 完成数=总数 |
| M8 | 8bit JPEG 读取改 `await fs.read(fd, buffer)`，主线程只做状态更新 | `services/batchExport.ets:437-448` | 无 `readSync` 大图路径 |
| M9 | 新增 `services/engineLock.ets` 模块级互斥；编辑器 `beginOpen` 持有、`closeSession` 释放；批量 `runBatch` 获取失败抛「请先退出编辑器」 | `services/engineLock.ets`；`viewmodels/EditorVM.ets:1411, 1427-1433`；`services/batchExport.ets:153-156` | 静态确认 acquire/release 成对 |
| M10 | `printSpecFor` 改按稳定英文 key 分派，未知 key 返回 `undefined`，滑杆分支跳过 | `pages/S2Editor.ets:4051-4072, 5224-5239` | 自查 grep 中文 label 分派 = 0 |
| M11 | 批量套配方复用进度浮层：`bulkBusy + batchRunning`、逐项进度、取消标记、`try/finally`，完成后 `reload()` 刷新缩略图 | `pages/S1Home.ets:444-511` | 代码路径确认 |
| M12 | 配方列表改 `listAsync()` 每 8 条让出事件循环；抽屉先出壳 + 3 行骨架；锁定/失败均 toast | `services/presetService.ets:128-151`；`pages/S1Home.ets:403-425`；`components/PresetPickerSheet.ets:16-20, 60-88` | 静态检查 |
| M13 | `moveToBatchDir` 返回 `{path,moved,error}`；失败时结果页显示真实导出路径 + 原因，成功/失败清单并存时也显示 | `services/batchExport.ets:80-89, 289-295, 413-428`；`pages/S1Home.ets:1588-1600` | 代码路径确认 |

## 顺手建议（低成本，已做 3 条）

1. `S1Home` 配方列表失败、批量套配方单项失败、批量启动失败补 `console.error`，便于真机定位。
2. `batchExport.moveToBatchDir` 失败补日志（原因随结果页展示）。
3. 结果页目录信息从「仅无失败时显示」改为「始终显示」，避免有失败时丢失 M13 的真实路径。

未做：重复 toast 文案统一、命名一致性梳理（涉及面广，留待后续 UI 整理轮）。

## 验证结果

- `bash engine-ohos/tests/arkts/run.sh`：`preset_test` 35 项通过 / 0 失败；`param_spec` 128 项通过 / 0 失败；其余套件全绿。
- 新增单测 8 条：M1 六条 + B2 两条。
- `python engine-ohos/scripts/check-ui-compliance.py`：47 处图标，FAIL 0 / WARN 0 / PASS。
- `python engine-ohos/scripts/check-invisibles.py .`：无不可见字符。
- `python engine-ohos/scripts/check-fr-table.py`：180 个引用，问题 0。
- `grep -rn "=== '胶片'\|=== '边框'\|=== '相纸'\|=== '曝光'" app/entry/src/main/ets`：0 命中（exit 1）。

## 末尾状态

- B1：已修（关闭 `batchResultVisible` 并复位结果状态）。
- B2：已修（单击预览选中、双击/按钮套用、`'preset'` 撤销层、防抖落盘）。
- M1–M13：13/13 完成。
- 单测：新增 8 条（M1×6 + B2×2），`preset_test` 35/35。
- 自查 grep：中文 label 分派 0 命中。
