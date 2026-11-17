# v0.59.0 默认态直出 · 收口报告

> 版本 **5900 / 0.59.0**（2026-11-16）· 规格 `doc/05-开发文档/162-v0.59.0-默认态直出.md` · 差异 `design/30` · FR-209 / FR-210

## 1 现象

用户：「点击右上的重置，然后图片不是原图，按照逻辑来讲我点击重置应该是什么参数都没有调整直接回到原图吧」。

重置确实清空了全部参数；残余差距来自「无胶片」的引擎语义：`io.film_bypass` 只直通负片链，印相链（相纸光谱 / `print_exposure` / 眩光 / 扫描 / CAM16）仍在 → 「无」是中性直印，还叠加自动测光 +0.745 EV。

## 2 改法

### 2.1 引擎

- 新增 `io.source_direct`（SHOOT、非 live、默认 false，bool_slot 可写）。
- `build()` 直出提前返回；`run_source_direct` = input_cast → decode_input → geometry → CAT02 `matmul3` → cctf；`run_film*` 派发直出；`run_print*` 直通，早退在 pitch 校验之后（未跑负片时报明确错误）。
- `matmul3` 节点挂 `Timer`，进度不再停在中段跳满。
- DI/DNG：`spk_render_digital_intermediate` 内部强制 `params.io.source_direct=false`；直出会话不复用已编码缓存负片，导出管线重跑 `run_film`，`negative_was_cached=0`。

### 2.2 App

- 新增 `model/sourceDirect.ets#shouldSourceDirect()`（纯函数，Node 单测）。
- `EditorVM`：`committedSourceDirect` 基线、`sourceDirectState/Wanted/Delta`、`buildDelta(next, paperId, direct)`、`canSkipRebuild` 含 `source_direct`、调色/快照翻转强制重建、`resetPrintBaseline` 归零。
- 批量导出：`RenderParams.source_direct?`，开图参数与全量 delta 都带，判定复用 `shouldSourceDirect`。

### 2.3 口径

- 直出仅在「全默认态」生效；改动相纸 / 任一印相 / 调色 / 局部 / 前期参数即回原印相链。
- 几何（旋转 / 翻转 / 裁切 / 透视）不参与判定，仍由 `node_geometry` 应用。
- **不改变任何「无胶片」非直出渲染**（与 0.58.2 逐字节一致）。

## 3 验收数值

### 3.1 直出精度（宿主 GPU RTX 3060 Ti，`default_scene.jpg` 1600 长边，full tier）

| 项 | 数值 | 门槛 | 结论 |
|---|---|---|---|
| direct vs input RMSE | **0.325** | ≤6 | PASS |
| 通道均值 Δ | R +0.065 / G −0.077 / B +0.036 DN | ≤2 | PASS |
| std Δ | −0.019 | ≤2 | PASS |
| p99 Δ | 0.0 | ≤3 | PASS |
| direct 二次进入 | RMSE 0.0 | 一致 | PASS |
| 几何 | 1600×1067 → 854×1280 | 生效 | PASS |

### 3.2 老路径逐字节不变

| 路径 | 0.58.2 | 0.59.0 | 结论 |
|---|---|---|---|
| 无胶片 AE on | 78.552 | 78.552 | `array_equal` |
| 无胶片 AE off | 51.022 | 51.022 | max abs 0 |
| 真实胶片 Portra 400 | 91.205 | 91.205 | `array_equal` |

无胶片 AE on/off 差 27.530 DN、EV `+0.7451247217588246`，测光行为保留。

### 3.3 邻接

| 项 | 数值 | 结论 |
|---|---|---|
| direct vs 无胶片 | 均值 Δ −0.007 DN / RMSE **41.826** | advisory，FR-206 曲线差，不设门槛 |
| 印相链响应 | `print_exposure` 1.0→78.552，1.5→65.653（Δ −12.899） | PASS |
| DI/DNG 直出 vs 普通会话 | rgba16 `array_equal`，`cineon`，`negative_was_cached=false` | PASS |

宿主脚本 16 项硬检查全 true，`ALL PASS`；对账产物 `qa_tmp/source_direct/recon/`。

## 4 门禁

| 门禁 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | 30 套件 **635 passed / 0 failed / exit 0** |
| `check-invisibles.py .` | 0 |
| `check-fr-table.py` | 249 引用 / 0 问题 |
| `check-ui-compliance.py` | 69 处图标 FAIL 0 / WARN 0 / PASS |
| `build-hap.sh --app --no-sign --rebuild-engine` | BUILD SUCCESSFUL / ArkTS ERROR 0 / `.spv` 45/45 |
| rawfile ↔ build-verify arm64 `.spv` | 45/45 哈希一致；`spk_math_probe.spv` `4aec9766…3fec388` |
| 编辑器页色值字面量 | 18（未增） |

## 5 发布包

| 项 | 数值 |
|---|---|
| HAP `LATENT-v0.59.0-arm64-sign.hap` | **26,135,594 B** · sha256 `47b27e8d51f2761be41bc839c93ccaa67016f0963dc0e446daa4bd92a4f8d3f4` |
| `.app` `LATENT-v0.59.0.app` | **14,941,106 B** · sha256 `fc5b748b12bb417a4ac4f7a3bc8312d1e2d4bc9936d7099618be04a7c20d9f90` |
| 未签 HAP | 29,499,621 B · sha256 `e76f752676163089473d561a81160c93c0a0afb2246c0b9071ecba2ed6157bd6` |
| HAP 内 SPIR-V | 45 个，与 build-verify 一致；`spk_math_probe.spv` `4aec9766…3fec388` |
| 版本回读 | `versionCode 5900` / `versionName 0.59.0` |
| `verify-release --submit` | **RESULT: PASS**（签名验签、证书链、profile=release、ACL 0、材料封面齐全、FR 表可解析、UI 合规 PASS） |

> 首版包（`beede379…` / `f2e42b23…`）含二审阻断，已作废并由上表覆盖。

## 6 已知限制

> 二审（fc，只读）发现阻断：`medium_probe_params` 未清 `io.source_direct`，默认态「测量宽容度」的 ±12 EV 斜坡被直出透传，会拟合出约 23–24 档假介质。修复与补测见 §8。

1. 离开默认态后存在印相尾部 vs 直出的**色调曲线差**（RMSE 41.826、分箱 +32…−101 DN、均值差 0.007 DN）→ FR-206，标定另开一轮；验收必须用亮度分箱 + 逐通道 + RMSE。
2. 直出态下「测光方式」控件仍可点但无效，下一轮置灰/隐藏。
3. 真机项待补：重置后画面=原图、改相纸/印相回原链、旋转/裁切/透视仍生效、DNG 导出、批量 2 张与单张一致。

## 7 文件清单

- 引擎：`core/params.hpp`、`core/params.cpp`、`pipeline/pipeline.cpp`、`pipeline/pipeline.hpp`、`pipeline/engine.cpp`
- App：`model/sourceDirect.ets`（新）、`viewmodels/EditorVM.ets`、`services/batchExport.ets`、`model/types.ets`、`model/changelog.ets`、`AppScope/app.json5`
- 测试：`tests/arkts/sourceDirect.test.mjs`（新）、`tests/arkts/changelog.test.mjs`、`tests/film_bypass/run_source_direct.py`（新）
- 文档：`doc/05-开发文档/162-v0.59.0-默认态直出.md`、`doc/05-开发文档/45-FR实现对照表.md`（FR-206 更正、FR-209/210）、`doc/00-项目总览与路线图.md`、`design/30-v0.59.0-默认态直出.md`

## 8 二审阻断修复（`medium_probe` 未清 `source_direct`）

### 8.1 现象

`medium_probe_params`（`engine.cpp:1961`）关了 AE / grain / halation / overscan / date / glare / contrast mask / EDR / geometry / cctf，唯独没清 `io.source_direct`。默认态会话是直出，`probe_medium` 的 ±12 EV 斜坡被 `run_film` / `run_print` 原样透传；`read_boundaries` 把斜坡两端当介质边界，`fit.valid=true`，App 在 `measureLatitude()` 翻转 `scene_latitude_active` 之前就把假曲线写回 SHOOT。0.58.2 下该按钮可用，属回归。

### 8.2 改法

| 位置 | 改动 |
|---|---|
| `engine.cpp#medium_probe_params` | `p.io.source_direct = false;`（探针测介质，不是直出旁路；与 DI 导出同口径）。`medium_key` 由 `read_params(medium_probe_params())` 生成，直出/非直出同参由此归一 |
| `engine.cpp#prepare_lut` | 直出会话强制 `source_direct=false` 并重跑负片（与 DI 导出同法），旧入口 `spk_preview_stock_lut` / `spk_export_di` 不新增失败路径 |
| `engine.cpp:1642/1707` | 两个旧入口的 `negative_was_cached` 按会话是否直出返回 0/1，不谎报缓存命中 |
| `run_source_direct.py` | 新增宽容度相等硬检查、host/源码哈希与基线不同、AE-off/DI 基线、legacy `export_di` 等；基线 meta 记 `host_sha256` + `engine_src_sha256` |
| `sourceDirect.test.mjs` | Timer 断言改用函数边界切分；新增 `prepare_lut` 重跑负片、旧入口缓存标记的接线断言 |

### 8.3 修复前后（同输入同参数，仅 `source_direct` 不同）

| 项 | 修复前·直出 | 修复前·非直出 | 修复后·直出 | 修复后·非直出 |
|---|---|---|---|---|
| latitude_stops | **23.715114724** | 4.304245732 | **4.304245731900716** | 4.304245731900716 |
| shadow_ev | −11.867165484 | −3.256442169 | −3.2564421688078498 | 同左 |
| highlight_ev | 11.847949240 | 1.047803563 | 1.0478035630928657 | 同左 |
| fit.valid | **true（会写 SHOOT）** | false | **false** | false |

修复后完整 `scene_latitude` 回复 `max_numeric_diff = 0.0`，`structural_mismatches = []`（容差 1e-9）。

### 8.4 基线出处与 DI 对照

- `baseline_pre_ae/meta.json` 记录：捕获时 host sha256 `747b09d5…`、engine src sha256 `3cfbc248…`（118 文件）；脚本断言当前 host `3f78114d…` / 源码 `ce0763f5…` 与基线**不同**，防自比自。
- 非直出 DI pre-change 基线：`git archive HEAD`（`056dd0ff`）在仓库外临时目录构建的 HEAD host（sha `4074daf1…`），rgba16 sha256 `52b4b9abd53816ed…`；0.59.0 同参非直出 DI 完全一致，maxabs **0**。数组存 `baseline_pre_ae/di_nondirect_rgba16.npz`。
- 三条老路径对基线 maxabs 0：无胶片 AE-on 78.552、AE-off 51.022、真实胶片 91.205。
- DI（`spk_render_digital_intermediate`）直出 vs 非直出 `frames_identical=true`；legacy `spk_export_di` 直出/非直出 TIFF sha256 均为 `6fb00b8f…`。

### 8.5 门禁

- `run.sh`：**54 套件 / 1273 ok / 0 failed / exit 0**（`sourceDirect.test.mjs` 35 条）。
- 宿主 `run_source_direct.py`：**25 条硬检查全 true / ALL PASS / exit 0**。
- `check-invisibles.py .`：0。

## 9 三审结论（fc，只读）

**无阻断，可收。** 复核点：

1. `medium_probe_params` 的 `p.io.source_direct = false` 在 `pipeline.build(probe)` 之前生效，注释写明「先测后翻 `scene_latitude_active`」的 App 路径。
2. 直出/非直出宽容度两边 `4.304245731900716` / shadow `−3.2564421688` / highlight `1.0478035631`，`max_numeric_diff 0.0`、`structural []`、`fit.valid=false` 一致；修复前 23.715 / `valid=true` 留在报告里，回归证据完整。
3. `prepare_lut` 用 `Params` 副本 + 独立 `Pipeline`，不写 `session->params`，画布不被污染；`ensure_meter` / `set_auto_exposure_ev` / `overscan_frame` 与 DI 导出同法；`set_source_long_edge` 仍只在分支前调用一次。
4. 两个 legacy 入口 `negative_was_cached` 如实 0/1；legacy DI TIFF 两份均 10,243,520 B、sha256 `6fb00b8fe175a9ca12f0f70e5789f5d926bee4225cdbfdf7c48f646e408e3bc5`。
5. **基线交叉印证**：15:44 的 `nofilm_no_key.png` 与 `recon/old_aeon.png`（另一个 pre-change 二进制 `03c0e5cb…` 产出）逐像素相等 → 基线不只是「自称旧」。
6. 复算：`nofilm` / `film` / `nofilm_auto_exposure_off` 三张对基线 maxabs **0**；`old_aeoff` vs `new_aeoff` 0；`old_aeon` 与 `new_aeoff` 不同（符合预期）；DI 直出 vs 非直出 PNG maxabs 0。
7. 发布物独立核对：HAP 26,135,594 B / `47b27e8d…d3f4`；`.app` 14,941,106 B / `fc5b748b…9f90`；`module.json` 5900 / 0.59.0；`.spv` 45/45；libs 仅 arm64-v8a。

### 9.1 剩余建议项（不挡收，本轮顺手关）

1. `di_baseline_sha_recorded` 只查 sha 字段存在 → 补 `base_di_sha == nokey_di_sha` 相等断言。
2. `legacy_export_di_same_with_and_without_direct` 比 TIFF 整文件字节 → 注释写明「前提是元数据无不稳定时间戳；否则改为只比像素 payload」。
3. `sourceDirect.test.mjs` matmul Timer 断言风格统一（不得削弱语义）。
4. `run_source_direct.py` 顶部 docstring 版本号改 0.59.0。

> 上述四项只动测试脚本，不在发布包内；完成后重跑宿主与单测。

**收尾结果**：四条全部落实。`run_source_direct.py` 新增 `di_baseline_sha_matches_current`（`base_di_sha == nokey_di_sha`，实际同为 `52b4b9ab…b3c2`），硬检查 25 → **26 条全 true / ALL PASS**；TIFF 比较前提已写注释；`sourceDirect.test.mjs` 的 matmul3 Timer 断言改为按函数边界切片并额外断言「`run_source_direct` 定义早于 `run_print`、存在早退调用」；脚本 docstring 已是 v0.59.0。`run.sh` exit 0 / 35 passed / 0 failed。改动只涉及 `run_source_direct.py` 与 `sourceDirect.test.mjs`。
