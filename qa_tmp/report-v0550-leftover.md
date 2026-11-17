# report-v0550-leftover

> 来源：遗留问题修复代理的交付内容，由主会话复跑门禁、拆包核对后落盘（子代理环境不允许写 .md）。
> 第一个代理只做完第 1 项根因确认就随上一个会话结束而中断；第二个代理从 `qa_tmp/leftover-tmp/progress.txt` 接手完成。
> 包：**debug**，arm64，`--rebuild-engine`。**真机一项都没验**（代理没碰设备）。

用户 2026-11-11 拍板：此前「没修」清单里的六项全部修。

## 结论

| 项 | 结论 |
|---|---|
| 1 扫描虚化 sigma 不随分辨率 | 已修（引擎侧） |
| 2 分屏缩略图条不对齐画面区 | 已修 |
| 3 旧版写进 16bit 项目的片门裁切 | 已修（一次性迁移，宁漏勿错） |
| 4 UI 线程同步查引擎状态 | 已修，UI 线程已无同步调用 |
| 5 死代码 | 已删 |
| 6a「已退出安全模式，重新显影」不消失 | 是 bug，已修 |
| 6b `regrade:live:miss` | 是 bug，已修 |
| 6b `no 16-bit cache, falling back…` | 预期行为，只改日志措辞 |

## 各项：现象 → 根因 → 改法 → 验收

### 1 扫描虚化 sigma 按分辨率换算

- **现象**：在 1600 画布上调好的模糊，导出 3400 时明显变锐。
- **根因**：`engine-ohos/upstream/engine/src/pipeline/pipeline.cpp:1115` `scanner_blur_sigma()` 直接返回 `lens_blur` 像素值；同文件 `unsharp_sigma`（:1118）按 `tier_ratio()` 缩放。三个档位共用一份会话参数，App 侧无法分档给值，只能改引擎。
- **改法**：新增 `pipeline/scanner_blur.hpp#scanner_blur_sigma_px(value, long_edge) = value × long_edge / 1600`（以预览档为基准）；`node_scanner_blur`（:2099）和 `print_scan_finish_demand`（:1299）都调用它。只改 C++，未改 shader。
- **验收**（value = 2.0）：

| 长边 | 改前 px | 改前占长边 | 改后 px | 改后占长边 |
|---|---|---|---|---|
| 800 | 2.000 | 0.250% | 1.000 | 0.125% |
| 1600 | 2.000 | 0.125% | 2.000 | 0.125% |
| 3400 | 2.000 | 0.0588% | 4.250 | 0.125% |

  - 1600 档与改前完全一致。新增宿主测试 `engine-ohos/tests/scanner_blur/`：12 passed / 0 failed（主会话复跑一致）。

### 2 开边框时分屏缩略图条对齐画面区

- **根因**：`S2Editor.ets` 的 `splitBar()` 左右两半各自 Cover，没用 `pictureRect`。
- **改法**：`model/splitMath.ets` 新增 `coverRect`、`splitBarLayout`：成片 Cover 铺满整条，原图用 `placePicture(成片矩形, pr)` 放进画面区，与主画布同一公式。`pictureRect` 为空时返回 null，走原分支（边框关时不变）。条高抽成常量 `SPLIT_BAR_H = 34`，数值未改。
- **验收**：单测 5 条。`S2Editor.ets` 色值字面量 76 → **75**。

### 3 清理旧版写进 16bit 项目的居中片门裁切

- **根因**：HEAD 版 `EditorVM.ets:3174` 在几何中性、来源 16bit 时调 `halfGateCrop` 写入居中裁切并存盘；改为烘焙后它成了残留。
- **改法**：`model/gateCrop.ets` 新增 `legacyGateCrop`（旧算法冻结副本）、`cardCanProduce`、`staleGateCrop`；`EditorVM.ets:1631 migrateStaleGateCrop` 在 boot（:1964）调用。
- **识别条件（全部满足才清）**：
  - 16bit 原生来源。
  - 除旋转 / 翻转外几何中性。
  - 与某画幅旧算法结果精确相等（误差 1e-9）。
  - 裁切比例卡片不可能产出同一个值。
  - 源图与片门形状差在 5% 内的跳过（与旧版一致）。
  - 比对用打开时的源尺寸，不用 recipe 里存的（烘焙后会变）。
- **只判一次**：Recipe 新增 `gateCropMigrated` 标记，经 `saveRecipe`、`keepSourceFields`、`applyPlan` 保留。清除时日志 `migrate: stale gate crop cleared id=… format=… crop=…`。
- **验收**：单测 12 条。
  - 3474×2314 配 135_half 会清（含真机那个 crop 值）。
  - 6000×4000、8256×5504 这类与比例卡片撞值的一律保留。
  - 相近但不相等的保留；8bit 保留。

### 4 UI 线程同步查引擎状态

- **改法**：
  - `DiagnosticsPage.refresh()`（:165）改 async，带代次保护；spv 计数改走 `countSpvAsync`（:211，用 `ensureResourcesAsync` + `fs.listFile`）；读取期间显示「读取中…」。
  - `sampleMatrixService.engineReady()`（:351）改 await `engineStatusAsync`。
- **全工程 grep**：只剩 `engineService.ets` 里同步 `engineStatus()`（:79）、`memoryReport()`（:100）的定义，已无调用方，未删。

### 5 删死代码

- 删除文件 `components/HslEditor.ets`；FR 对照表 FR-108 / 114 / 145 三行实现位置改删除线并注明 v0.55.0 已删。
- `S1Home.ets` 删 `applyPresetToSelection`（原 :758–843），连带删只写不读的 `bulkCancelRequested` 字段和 3 个 import。
- `batchExport.ets` 删无引用的 `NEUTRAL_GEOMETRY` import。
- 列出未删：`projectStore.refreshThumb`（:405）无调用方；`engineService` 的同步 `engineStatus()` / `memoryReport()`。

### 6a「已退出安全模式，重新显影」不消失

- **根因**：`EditorVM.ets:728` `retryFromDegraded` 写的是普通 notice，没有任何路径清它。
- **改法**：同时登记为 `failNotice` 并清失败去重窗口，由 `clearFailNotice` 在出片成功、换项目、离开编辑器时收走。
- **验收**：单测 2 条。

### 6b regrade 日志

- **`regrade:live:miss` 是 bug**：`engineService.ets:476` 用 `report.cache === 'cache'` 判命中，但 native `Regrade` 回包从来没有 `cache` 字段，每次成功命中都被记成 miss；诊断页探针也因此一直显示 `cache=rendered`。新增 `renderLifecycle.ets:180 regradeCacheTag`（成功 `hit`、`stage=cache` 为 `miss`、其它失败 `error`），engineService 和诊断页都改用它。**只是日志和诊断显示错，渲染路径本身没走慢路径。**
- **`no 16-bit cache` 是预期**：native 只给 live 档留 16bit 缓存，preview / full 档渲染（导出、分享）会清掉它，之后做一次 live 重印补回。日志改为 `live 16-bit cache empty (expected after an export/share render or an over-cap frame), doing one live reprint to refill it`。
- **验收**：单测 3 条。

## 门禁（最终工作区）

| 门禁 | 代理 | 主会话复跑 |
|---|---|---|
| `tests/arkts/run.sh` | exit 0 | exit 0（`leftover` 28 passed、`gateFrame` 35 passed） |
| `tests/grade_kernel/run.sh` | ALL OK | ALL OK |
| `tests/tiff16_reader/run.sh` | 166 / 0 | 166 passed, 0 failed |
| `tests/linear_lut/run.sh` | bit-exact | 256 values bit-exact，4640×3472 sha256 相等 |
| `tests/scanner_blur/run.sh`（新） | 12 / 0 | 12 passed, 0 failed |
| `check-ui-compliance.py` | 66 处图标，FAIL 0 | 同 |
| `check-fr-table.py` | 215 个引用，问题 0 | 同 |
| `check-invisibles.py .` | exit 0 | exit 0 |
| arm64 hvigor（`--app --rebuild-engine`） | ArkTS ERROR 0 | 未重编；确认包之后无更新的源码 |
| HAP 内 `.spv` 对 `build-verify/arm64` | 45/45 | 主会话拆包核对 45/45 |
| `verify-release.sh --submit` | 未跑 | 未跑 |

`scanner_blur` 测试尚未接进任何门禁脚本（收口时接）。

| 产物 | 大小 | sha256 |
|---|---|---|
| `engine-ohos/dist/LATENT-v0.55.0-leftover-arm64-sign.hap` | 29223743 B | `67ab89487c2e0a51e7a958d457fb407f20355fa904d72bff04b14dcd57dd957a`（主会话复算一致） |
| HAP 内 `libs/arm64-v8a/liblatent.so` | 1326000 B | `b075369d25029f0ad58804f4d0c08aef1ebb4f7a70ee361b3354c7cc101abd57`（主会话拆包复算一致） |

此包包含 borderfix 六项和本轮六项。

## 行为变化与风险

- **[1]** 3400 / 4640 / 6000 长边导出比以前更模糊（有意，与预览一致）；800 档的配方和市场缩略图比以前更锐。旧项目的导出观感会因此改变。
- **[3]** 被清掉裁切的项目再打开时画面变成完整画幅，并自动存盘一次。与比例卡片撞值的保留旧裁切。
- **[5]** 首页不再有「只套配方、不导出」的路径（它原本就没有入口）。

## 真机复验清单（全部待补）

1. 扫描虚化 2.0：1600 画布与 3400 导出，同一处细节的模糊程度一致。
2. 开边框后看分屏缩略图条，原图落在画面区；关边框时与旧版一致。
3. 旧 3474×2314 135_half 项目：打开出现 `migrate: stale gate crop cleared`，再开不再判（真机上原 DNG 项目已被用户删除，需要能复现旧状态的项目才能验，否则只能单测为证）。
4. 诊断页首屏先显示「读取中…」，不卡。
5. 安全模式重试成功后，状态行提示消失。
6. 拖调色滑杆日志为 `regrade:live:hit`；导出后第一次调色出现一次 `live 16-bit cache empty…`，之后恢复 hit。

## 改动文件

- 引擎：`upstream/engine/src/pipeline/pipeline.cpp`（`scanner_blur_sigma`）、新增 `upstream/engine/src/pipeline/scanner_blur.hpp`、`upstream/engine/src/core/params.hpp`（仅注释）。
- App `model/`：`splitMath`（`coverRect`、`splitBarLayout`）、`gateCrop`（`legacyGateCrop`、`cardCanProduce`、`staleGateCrop`）、`renderLifecycle`（`regradeCacheTag`）、`recipeSource`、`preset`（`applyPlan`）、`printParams`（仅注释）。
- App `services/`：`projectStore`（Recipe、`saveRecipe`）、`engineService`（`regradeSession`）、`sampleMatrixService`、`batchExport`（import）。
- App `pages/`：`S2Editor`（`splitBar`、`splitBarLay`、`splitBarTag`）、`DiagnosticsPage`、`S1Home`。
- `viewmodels/EditorVM.ets`：`retryFromDegraded`、`migrateStaleGateCrop`、`regradeLive`、`applyRecipe`、`currentRecipe`、boot。
- 文档：`doc/05-开发文档/45-FR实现对照表.md`（FR-108 / 114 / 145）、`88-参数接线补全.md`（两行单位说明）。
- 测试：新增 `tests/scanner_blur/`、`tests/arkts/leftover.test.mjs`（已接入 `run.sh`）。
- 删除：`app/entry/src/main/ets/components/HslEditor.ets`。
- 改过的既有断言：`batchPresetFixes.test.mjs` 约 :427（诊断页 `ensureResourcesAsync` 计数 2 → 3，同步 `ensureResources` 1 → 0）；`round2Fixes.test.mjs` H5（原锚定已删函数，改为断言已删并检查 `closeBatchResult` 仍退出多选）。
- 范围外：6b 顺带修好诊断页探针一直显示 `cache=rendered`。
- 未碰 `app/AppScope/app.json5`（0.55.0 / 5500），无 git 操作，未碰设备。
