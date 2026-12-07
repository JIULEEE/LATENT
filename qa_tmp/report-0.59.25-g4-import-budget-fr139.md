# report · 0.59.25 —— G4 导入预算预告 + 75% 降采样、FR-139 图标盘点（收口）

- 日期：2026-11-18
- 版本：`0.59.25 / 5925`（`app/AppScope/app.json5:5-6`）
- 产物（`engine-ohos/dist/`，主会话复核 sha256）
  | 文件 | 大小 (B) | sha256 |
  |---|---:|---|
  | `LATENT-v0.59.25-arm64-sign.hap`（release） | 26,727,220 | `dee220d81c070e42438f37a94126407e9e7e75ea321384d7f26c7c48d53c4521` |
  | `LATENT-v0.59.25.app` | 15,470,048 | `6072c8df4a3dc6c83f50fee9136300d7eb2a05116bcbf529d4a6c09eb80cc874` |
- `app/build-profile.json5` 已还原，sha256 `db0653b2b9202be9cbcb0410decdf4689787cd42081d4f1bbfd35c72729ab778`（主会话复核）。
- device-sign HAP 未出（设备物理断开）；上机时用 `build-hap.sh --app` 出调试签名包。

## 1 现象与根因（G4）

`doc/05-开发文档/152-未完成与差距清单.md` 记录「三档上限已落地，预算预告弹窗与 75% 重试未做」。本轮按源码复核，**文档口径过期了一半**：

- 三档上限**不是**硬编码：`imageService.ets` 读 `AppStorage('importLimit')` → `model/imageBudget.ets#importLimitPixels`（12 / 24 / 45.4 MP），设置页 `S6Settings.ets:582-584` 写入，`S1Home` 三条导入入口都取用。
- 预告弹窗也**已经存在**（`S1Home#budgetGate`），但：
  1. `IMPORT_RETRY_SCALE = 0.75` 与 `retry75Size()` **全仓无调用方**——「缩小导入」实际按 `min(limit, 12MP)` 砍，不是 75%；
  2. 首页 `oversized` 判断仍写死 `OPEN_PIXELS_HIGH`（24 MP），文案也写死「24 MP」，在「按原始尺寸」档下会误报；
  3. `imageService` 的 `OPEN_PIXELS_DEFAULT/HIGH` 仍是独立魔法数，与设置档位同值但不同源。

## 2 改法（主会话复核 git diff）

| 文件 | 改动 |
|---|---|
| `model/imageBudget.ets` | 新增 `IMPORT_RETRY_SCALE = 0.75`、`retry75Size(w,h)`（长边 ×0.75、两边向上取偶、最小 2） |
| `services/imageService.ets` | `OPEN_PIXELS_DEFAULT/HIGH` 改为引用 `IMPORT_LIMIT_MEMORY/STANDARD`；新增 `prepareImageAtSizeAsync(buffer,targetW,targetH,maxPixels)`：`createPixelMap({ desiredSize })` 让解码器直接出小图，实际尺寸大于目标时补缩，末段仍走 `fitPixelBudget` 兜底，日志 `decode at-size source=… target=… actual=…` |
| `pages/S1Home.ets` | `budgetGate` 返回 `BudgetGateResult`（`maxPixels` / `targetWidth` / `targetHeight`）。弹窗按风险分档：**超引擎单帧上限**只给「按 75% 导入 / 取消」；**仅超本机内存门槛**给「继续导入 / 按 75% / 取消」（保留旧的全尺寸能力）；「继续」返回原档位、日志 `budget continue-full`。75% 后仍高于档位时取 `planImport().scaledTo` 的最终会话尺寸；75% 后仍超引擎上限则拦下不解码。`decodeOne` / `importExternalBatch` 在 `targetWidth>0` 时走 at-size 解码，并打印 `retry75=yes/no`。超限判断与文案改用本次生效档位 |
| `pages/EditorGuidePage.ets` | FR-139：示意图标 `chevron_left` 16 → **18fp**（同页其它图标未动）。注：该文件另有一处 `pageTransition` 250 → 320，与全仓 30 处字面量统一，属 0.59.21 转场修复的延续，非本轮功能改动 |
| 测试 | `imageBudget.test.mjs` 新增 75% 尺寸/面积/峰值断言；`homeImportFixes.test.mjs` 改两档按钮、`budget continue-full`、取消 index 的接线断言 |

预算模型未变（沿用 `imageBudget` 的实测式）：非边框 ≤24 MP `91 + 76.33×MP` MiB；>24 MP 分带 `1123.8 + 33.3×MP`；阈值 = 本机 MemTotal × 35%。

## 3 FR-139 图标盘点

见 `doc/05-开发文档/167-v0.59.25-FR139图标盘点.md`：25 组 `SymbolGlyph`，**FAIL 0**，临界 1 项（16fp chevron ≈8.0vp）已提到 18fp。`Image` 全为照片/材料/画幅预览，`Shape` 仅裁切网格线，均不算图标。

## 4 门禁（主会话独立复跑）

| 门禁 | 结果 |
|---|---|
| `tests/arkts/run.sh` | **45 passed, 0 failed**，RC=0 |
| `check-invisibles.py .` | 0 |
| `check-fr-table.py` | **779 引用 / 0 问题** |
| `check-ui-compliance.py` | 129 个 .ets · 69 处图标 FAIL 0 / WARN 0 · 12 组徽标环 ≥2.0 · RESULT PASS |
| `verify-release.sh <hap> --submit` | **PASS**：SPIR-V 45/45、profiles 34、字体 5、versionName 0.59.25、权限 2 项、签名验签通过 |
| hvigor 编译 | `CompileArkTS` + `BUILD SUCCESSFUL`（代理跑，无 ArkTS:ERROR） |

## 5 真机验收（待补）

设备 `2NP0224A10015764` 物理断开（Windows PnP `CM_PROB_PHANTOM`），本版未上机。回连后补：
1. `build-hap.sh --app` 出调试签名包 → `install -r`；
2. 导入一张 >24 MP 的图：核对弹窗尺寸/峰值/75% 数值与三键（仅超内存）或两键（超引擎上限）；
3. 选 75% 后读日志 `budget retry75 → WxH`、`decoded … retry75=yes`、实际解码尺寸 = 目标 ±2px；
4. 说明页设置/关于入口 `uitest dumpLayout` 量 `EditorGuidePage` 示意图标 bounds（≥8×8vp）。
