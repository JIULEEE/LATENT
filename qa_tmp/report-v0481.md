# 报告 · v0.48.1 合并出包（配方 UI + 批量套配方/批量导出）

日期：2026-11-08 · 版本 **4801 / 0.48.1** · 包名 `com.latentfilm.app`
根：`D:/12423/Documents/project/SpektraLab-oh`

## 1. 合并清单

### 1.1 配方库 UI（来源 `qa_tmp/report-preset-ui.md`）

| 文件 | 内容 |
|---|---|
| `app/entry/src/main/ets/components/PresetSheet.ets` | 新增：底部弹层（存/套用/改名/导出/删除/设封面/导入/空态/错误态） |
| `app/entry/src/main/ets/model/chipKeys.ets` | 新增：41 条 chip `key ↔ 中文` |
| `app/entry/src/main/ets/pages/S2Editor.ets` | `presetButton()`（:1893，`sys.symbol.bookmark`，40vp/44 热区）、`presetLayer`、`deckChip` 全量英文化 |
| `app/entry/src/main/ets/viewmodels/EditorVM.ets` | `currentRecipe()` / `applyPreset()`（一次 `rebuildShoot`） |
| `app/entry/src/main/ets/services/presetService.ets` | `setThumb()` |
| 状态键解耦 4 处 | `S2Editor.ets:804`、`S2Editor.ets:2278`、`model/editorGuide.ets:1016`、`pages/S7Market.ets:672` |

### 1.2 批量套配方 + 批量导出（来源 `qa_tmp/report-batch.md`）

| 文件 | 内容 |
|---|---|
| `app/entry/src/main/ets/services/batchExport.ets` | 新增：串行队列、一项一会话、失败不中断、取消标记 |
| `app/entry/src/main/ets/model/batchMath.ets` | 新增：阶段/文件名/进度/汇总纯函数 |
| `app/entry/src/main/ets/components/PresetPickerSheet.ets` | 新增：批量选配方 |
| `app/entry/src/main/ets/pages/S1Home.ets` | 多选底栏 `[套用配方][导出][删除]`、画质 sheet、进度浮层、结果 sheet |
| `engine-ohos/tests/arkts/batch.test.mjs` | 新增 8 项 |
| `app/entry/src/main/ets/services/projectStore.ets` | `saveRecipe` 保留 `sourceBits` |

### 1.3 本轮合并修复（只修编译/门禁/运行错误，未改设计）

1. `model/preset.ets`：`normalizePrint()` 返回字面量补 5 字段（`c/m/y_filter_neutral`、`enlarger_illuminant`、`glare_active`）。
2. `pages/S1Home.ets:48`：`BatchPhase` 改从 `model/batchMath` 导入。
3. `pages/S1Home.ets:450`：`preset.name` → `presetService().metaOf(...).name`。
4. `services/batchExport.ets`：新增 `ensureEngine()`（`engineStatus` → `ensureResources + initEngine`），否则首项报 `engine not initialised`。
5. `services/batchExport.ets`：`mkdirSync` 包 try/catch 忽略 EEXIST（重复导出曾 toast `File exists`）。
6. `services/batchExport.ets`：批量支持 `mockRender` 假渲染（与编辑器同语义，仅调试开关；模拟器无 Vulkan 时用于验收进度/结果）。
7. `app/AppScope/app.json5`：**versionCode 4801 / versionName 0.48.1**（本轮唯一写入者）。

## 2. 构建

| 步骤 | 结果 |
|---|---|
| `build-hap.sh --app --rebuild-engine`（arm64） | 首次 ArkTS 3 错（见 §1.3 1–3）→ 修复后 `BUILD SUCCESSFUL` |
| `build-hap.sh --app --abi x86_64 --rebuild-engine` | `BUILD SUCCESSFUL`（含 3 次增量：EEXIST、mock、mock 字面量类型） |
| `build-hap.sh --app`（arm64 最终代码） | `BUILD SUCCESSFUL in 6 s 595 ms` |
| `build-app-release.sh` | `RESULT: PASS`；`versionCode 4800 -> 4801`、`versionName 0.48.1`、release profile |

## 3. 门禁逐条

| 门禁 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | **128 项通过，0 项失败** |
| `bash engine-ohos/scripts/verify-release.sh dist/LATENT-v0.48.1-arm64-sign.hap --submit` | **RESULT: PASS**（SPIR-V 44、签名验签通过、profile 类型 release） |
| `python engine-ohos/scripts/check-ui-compliance.py` | 检查 **47 处图标 · FAIL 0 · WARN 0 · PASS** |
| `python engine-ohos/scripts/check-invisibles.py .` | EXIT 0（无不可见字符） |
| `python engine-ohos/scripts/check-fr-table.py` | 检查 **180 个引用，问题 0** |
| `python engine-ohos/scripts/check-market-data.py` | `papers 7/7 frames 10/10 RESULT: PASS` |

日志：`qa_tmp/v0481/_test-arkts2.log`、`_verify2.log`、`_ui2.log`、`_inv2.log`、`_fr2.log`、`_mkt2.log`、`_build-release2.log`。

## 4. 模拟器实测（`127.0.0.1:5555`，x86_64 HAP）

> 截图 `qa_tmp/v0481/shots/`，dump `qa_tmp/v0481/dumps/`。设备无 Vulkan；批量验收使用 `--ps mockRender true`。

### a. 顶栏配方按钮 — PASS

- 配方按钮 bounds `[424,171][564,311]` = 140×140 px ÷3 = **46.7×46.7vp**（≥40vp）。
- 导出按钮 `[1131,175][1264,308]` = 133×133 px = 44.3vp，未被挤压。
- 截图 `shots/ed0.jpeg`。

### b. PresetSheet 空态 → 存配方 — PASS

- 空态文案「还没有配方」「调好一张后点右上角保存，之后可以一键套用到别的照片」可见（`shots/ps0.jpeg`）。
- 点「存为当前配方」→ TextInput（默认「无 1」）→ 清空 → 输入 `v0481test` → 保存。
- 列表出现 1 项：`v0481test` `[59,1335][639,1447]`，副标题 `无 · Portra Endura` `[59,1447][639,1492]`（`shots/ps1.jpeg`、`shots/ps2.jpeg`）。

### c. 改参数 → 套用配方还原 — PASS

- 印相页曝光读数 `1.00` → 连点 + 6 次 → `1.06`（`dumps/exp1.json`）。
- 套用 `v0481test` → 读数回到 `1.00`（`dumps/apply1.json`，截图 `shots/apply1.jpeg`）。

### d. 状态键解耦回归 — PASS

- 材料子页签 胶片/边框/相纸：内容分别变为 `无 / Portra 400…`、`无边框 / 135 全画幅…`、`Portra Endura / Crystal Archive II…`（`dumps/mat_film2.json`、`mat_frame2.json`、`mat_paper2.json`；截图 `shots/mat_film2.jpeg`、`mat_frame2.jpeg`、`mat_paper2.jpeg`）。
- 印相 chip：曝光 / M 滤镜 / 光源 / 预闪 / 局部对比 / 眩光 标题逐一切换（`dumps/p_*.json`，截图 `shots/p_*.jpeg`）。
- 前期 chip：颗粒 / 光晕（`dumps/pre_grain.json`、`pre_hal.json`）；调色 LGG / HSL（`dumps/grade_lgg.json`、`grade_hsl.json`）。

### e. 首页多选 → 批量导出 — PASS（mock 渲染）

- 多选 2 项底栏：套用配方 `[31,2335][432,2489]`、导出 `[460,2335][861,2489]`、删除 `[888,2335][1289,2489]`，401×154 px ≈ **133.7×51.3vp**（`dumps/multi1.json`、`shots/multi1.jpeg`）。
- 导出 → 画质 sheet：「导出 2 张」「完整画质」「预览画质」「取消」（`dumps/q2.json`、`shots/q2.jpeg`）。
- 选预览 → 进度浮层（4 项全选批次）：`4/4` `[614,1252][706,1322]`、`无_1108` `[563,1364][757,1426]`、`正在导出` `[569,1468][752,1521]`、`取消` `[523,1605][797,1759]`（`dumps/e_p3.json`、`shots/e_p3.jpeg`）。
- 结果 sheet：「成功 4 张」+「已保存到：/data/storage/el2/base/haps/latent/files/exports/batch」（`dumps/e_p4.json`、`shots/e_p4.jpeg`）。
- 落盘 4 个 JPEG，各 **697,302 B**（`ls` 于设备 `exports/batch`）。

## 5. 产物

| 产物 | 大小 (B) | sha256 前 8 |
|---|---|---|
| `engine-ohos/dist/LATENT-v0.48.1-arm64-sign.hap` | 25,214,497 | `44a2629c` |
| `engine-ohos/dist/LATENT-v0.48.1-arm64-unsigned.hap` | 28,492,709 | `38f0755d` |
| `engine-ohos/dist/LATENT-v0.48.1-x86_64-sign.hap` | 28,759,354 | `50800643` |
| `engine-ohos/dist/LATENT-v0.48.1.app` | 14,463,667 | `f861500c` |

### `.app` 核对（`hap-sign-tool verify-app`）

```
Digest verify result: true, DigestAlgorithm: SHA-256
verify: Verify success
verify-app success
```

- profile：`"type":"release"`、`"app-distribution-type":"app_gallery"`（`qa_tmp/v0481/app.p7b`）。
- `pack.info` / `module.json`：`com.latentfilm.app` / `versionCode 4801` / `versionName 0.48.1` / `"debug":false` / `"buildMode":"release"`。

## 6. 文档

- 新增 `doc/05-开发文档/137-v0.48.1-配方UI与批量.md`。
- 更新 `doc/00-项目总览与路线图.md` 版本行、`doc/05-开发文档/45-FR实现对照表.md` 新增 FR-166。

## 7. 遗留

1. 模拟器无 Vulkan，批量**真实渲染**路径（`ensureEngine` 成功、耗时、内存峰值）真机待补；本版模拟器验收走 mock。
2. 未做跨页全局渲染互斥、失败自动重试、批量写相册。
3. 本版未改引擎 C++，未重编 shader。
