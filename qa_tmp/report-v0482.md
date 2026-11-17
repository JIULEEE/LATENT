# v0.48.2 出包与实测报告

日期：2026-11-08
设备：模拟器 `127.0.0.1:5555`（无 Vulkan，渲染类结论标注 mock）
安装包：`engine-ohos/dist/LATENT-v0.48.2-x86_64-sign.hap`

## 1. 版本

`app/AppScope/app.json5`（本轮唯一写入者）：

- `versionCode`: 4802
- `versionName`: "0.48.2"

## 2. 构建（全部成功）

| 产物 | 字节 | sha256 前 8 |
|---|---:|---|
| LATENT-v0.48.2-arm64-sign.hap | 25,226,571 | `ed2926f3` |
| LATENT-v0.48.2-arm64-unsigned.hap | 28,527,464 | `b40ea71f` |
| LATENT-v0.48.2-x86_64-sign.hap | 28,795,772 | `ba2695e3` |
| LATENT-v0.48.2-x86_64-unsigned.hap | 28,674,342 | `e13e7dcc` |
| LATENT-v0.48.2.app | 14,469,866 | `f1b70885` |

命令：

```bash
bash engine-ohos/scripts/build-hap.sh --app --rebuild-engine
bash engine-ohos/scripts/build-hap.sh --app --abi x86_64 --rebuild-engine
bash engine-ohos/scripts/build-app-release.sh
```

唯一编译修复：`app/entry/src/main/ets/components/PresetSheet.ets:116` 的
`sourceBits: recipe.sourceBits ?? 8`（`Recipe.sourceBits` 可选，`PresetBody.sourceBits` 必填）。

## 3. 门禁逐条

| 门禁 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | PASS：`preset_test` 35/35、`param_spec` 128/128，0 失败 |
| `bash engine-ohos/scripts/verify-release.sh dist/LATENT-v0.48.2-arm64-sign.hap --submit` | **RESULT: PASS**（0.48.2 / 4802 / bundle 正确 / 44 SPV / UI 合规 47 处 FAIL 0 / release profile） |
| `python engine-ohos/scripts/check-ui-compliance.py` | PASS：检查 47 处，FAIL 0，WARN 0 |
| `python engine-ohos/scripts/check-invisibles.py .` | PASS：无不可见字符 |
| `python engine-ohos/scripts/check-fr-table.py` | PASS：180 个引用，问题 0 |
| `python engine-ohos/scripts/check-market-data.py` | PASS：films 28/28、papers 7/7、frames 10/10 |

`.app` 校验：

- `verify-app` → `Verify success`
- `pack.info`：bundleName `com.latentfilm.app`、version.code `4802`、version.name `0.48.2`、module `latent`、compatible 23 / target 24
- profile：`type=release`、`bundle-name=com.latentfilm.app`、无 debug 信息（debug=False）

## 4. 模拟器实测

### B1 结果页「完成」按钮

步骤：首页多选 2 项（`已选 2` [56,180][318,287]）→ 导出 → 预览画质 → 结果弹层。

- 结果弹层：`成功 2 张` [56,2433][1264,2503]、`已保存到：/data/storage/el2/base/haps/latent/files/exports/batch` [56,2531][1264,2576]、底部 `完成` [56,2632][1264,2800]。截图 `qa_tmp/v0482/b1_result.jpeg`。
- 点 `完成`(660,2716) 后：`成功 2 张` / `已保存到` 文本消失，弹层关闭 ✅。截图 `qa_tmp/v0482/b1_after_close.jpeg`。
- **多选态未复位** ❌：关闭后 dump 仍有 `已选 2` [56,180][318,287]、`全选` [620,164][844,304]、`完成` [1040,164][1264,304]、底部 `套用配方`/`导出`/`删除` 三按钮。6 张批量导出后再测同样复现（`已选 6` 保留，截图 `batch_after6.jpeg`）。

结论：B1 只修好了「关闭弹层」，未满足任务要求的「多选态复位 / 底部三按钮消失」。记录为回归，本轮未改。

### B2 配方单击预览 + 套用 + 撤销

- 书签(494,241)打开抽屉；`存为当前配方` → 名称 `无 2` → `保存`，卡片出现 [681,1335][1261,1447]。截图 `b2_preset_sheet.jpeg`、`b2_saved.jpeg`。
- 关闭抽屉，点 `Portra 400`(609,2310)，`recipe.json`：`filmId=kodak_portra_400`（updatedAt 1794137280085）。
- 重开抽屉，单击 `无 2` 卡(971,1390)：卡片 bounds 由 `[681,1335][1261,1447]` → `[688,1342][1254,1454]`（选中态），底部出现 `套用「无 2」` [59,2402][1261,2556] ✅。截图 `b2_card_selected.jpeg`。
- 点 `套用「无 2」`：抽屉关闭；日志 `[357894] recipe: restored film=none ...`（参数由 Portra 400 回到无）✅。
- 点撤销(847,241)：日志 `[384939] undo: request stack=2`、`[384945] undo: preset 套用配方`；`recipe.json` 回到 `filmId=kodak_portra_400`（updatedAt 1794137341758）✅。

结论：单击选中、底部套用按钮、`'preset'` 撤销层均生效。

### M1 preset 缺字段保留当前值

- 通过 hdc 改写两个 `preset.json`：A=`mw7pcze7-mvl4vm`（v0481test）`lgg.gainR=1.3`；B=`mw7qzozm-e4llbj`（无 2）删除 `body.lgg`（设备 grep 计数 0）。
- 重启 app，打开项目 `mw7qwhp0vxrt`，套用 A，再点 `Portra 400` 触发落盘 → `recipe.json`：`lgg.gainR=1.3013`。
- 套用 B（缺 `lgg`），再点 `Portra 400` 触发落盘 → `recipe.json`：`lgg.gainR=1.3013` **保持不变**，未回落到 1.0 ✅。

结论：M1 PASS。截图 `m1_appliedA.jpeg`、`m1_appliedB.jpeg`。

注：套用配方本身不会立刻写 `recipe.json`，需一次参数变更触发防抖落盘；这是现有行为，不是本轮回归。

### M9 编辑器/批量会话互斥

- 静态确认：`services/batchExport.ets:154-156` `engineLock.acquire(ENGINE_OWNER_BATCH)` 失败即 `throw new Error('请先退出编辑器')`；`viewmodels/EditorVM.ets:1429` `beginOpen` 取 `ENGINE_OWNER_EDITOR`，`EditorVM.ets:1412` 仅在 `closeSession()` 末尾释放；`pages/S2Editor.ets:1139-1143` `leaveEditor` 先 `await this.vm.closeSession()` 再 `router.back()`。
- 实测负向：从编辑器返回首页后立即批量导出（6 张完整画质）→ 正常进入进度浮层 `3/6` / `正在导出` / `取消`，未误报「请先退出编辑器」✅（截图 `batch_progress_live.jpeg`）。
- **正向用例不可达**：当前版本离开编辑器必须等 `closeSession` 完成才 `router.back()`，首页出现时 `engineLock` 已释放；UI 上不存在「编辑器会话仍持有、首页可见」的状态，因此无法按脚本制造出「请先退出编辑器」提示。未观察到该提示，也未观察到误报。若要做正向验收，需要注入/调试手段在首页可见时强制持有 editor 锁；本轮未改代码。

### 批量导出（mock）

- 6 张全选 + 完整画质：进度浮层 `3/6` [614,1252][706,1322]、`正在导出`、`取消`；结束弹层 `成功 6 张`、`已保存到：/data/storage/el2/base/haps/latent/files/exports/batch`、底部 `完成`。
- 点 `完成` 弹层关闭 ✅；多选态同样未复位（见 B1）。
- 截图：`batch_progress_live.jpeg`、`batch_all_end.jpeg`、`batch_after6.jpeg`。

## 5. 回归/遗留

1. **B1 多选态未复位（重要）**：结果弹层 `完成` 只关弹层，未清 `homeSel`，底部三按钮仍在。与任务验收口径不符，建议下一轮修。
2. **M9 正向提示无法通过 UI 复现**：见上；互斥代码在位，负向无误报。建议下一轮补一条可在首页持有 editor 锁的调试入口或单测。
3. 套用配方后 `recipe.json` 不立即落盘（依赖后续防抖/退出），读取验收时需先触发一次参数变更；不影响功能。
4. 模拟器无 Vulkan，所有渲染均为 mock；真实渲染/耗时/内存真机待补。

## 6. 截图索引

`qa_tmp/v0482/`：`b1_result.jpeg`、`b1_after_close.jpeg`、`b2_preset_sheet.jpeg`、`b2_saved.jpeg`、`b2_card_selected.jpeg`、`b2_applied.jpeg`、`b2_undo.jpeg`、`m1_appliedA.jpeg`、`m1_appliedB.jpeg`、`batch_progress_live.jpeg`、`batch_all_end.jpeg`、`batch_after6.jpeg`。
