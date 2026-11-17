# report-156 · 未完成清单核对报告

- 日期：2026-11-10

> 附注（2026-11-11）：新增滑杆回归 **B13**（`PrintSlider.ets:335` `Alignment.Center` + `:366` offset 以左边缘为原点 → 抓握点右移 ≈82vp、画在命中区外，症状「曝光到 1.20 拖不回去」），详见 `qa_tmp/report-v0540-slider-axis-regression.md`。
- 角色：文档核对子代理（**只读源码 + 只写文档**，未改任何 `.ets/.cpp/.h/.json5`、未构建、未动版本号）
- 产出：`doc/05-开发文档/156-未完成与排查交接-v0.53.0.md`
- 口径：以工作区源码为准；报告只当证据。每条结论都写了「我读到的 file:line」。

## 1 我核了哪些文件（实际打开过的）

| 文件 | 用途 |
|---|---|
| `app/AppScope/app.json5`（grep 版本行） | 确认 `versionCode 5300 / versionName 0.53.0`，#68 未开始 |
| `app/entry/src/main/cpp/napi_init.cpp`（`:111-131`、`:360-410`、`:735-751`、grep `convert`） | #4 持久缓冲 / alloc_ms / fill_ms / reuse 日志 |
| `app/entry/src/main/ets/pages/DiagnosticsPage.ets`（`:270-345`、`:735-762`、`:900-935`、grep `probeRows`） | #5 探针展示与 `fullText()`/`copyAll()` |
| `app/entry/src/main/ets/model/frameParams.ets`（`:244-262`、grep `withFrame`） | #65 根因兜底（rebate ⇒ overscan） |
| `app/entry/src/main/ets/pages/S2Editor.ets`（`:389-391`、`:690-800`、`:2255-2290`、`:3230-3252`、`:4680-4735`、`:6505-6650`、grep `SPLIT_KNOB/PARAM_SLOT_2H/imprint/一键测量`） | #64 #65 #66 #67 |
| `app/entry/src/main/ets/services/tour.ets`（`:55-150`） | #67 八步表、`target='none'`、`editor_capsule`/`editor_export` |
| `app/entry/src/main/ets/components/TourOverlay.ets`（`:195-300`） | #67 挖孔来源（measured / 推导 / minSizeRect 44 / pad 4） |
| `app/entry/src/main/ets/model/tourGeometry.ets`（grep `export const/function`） | #67 锚点几何常量 |
| `app/entry/src/main/ets/model/localAdjust.ets`（grep `local_`/`export`） | #30 键与序列化入口 |
| `app/entry/src/main/ets/viewmodels/EditorVM.ets`（`:1381-1450`、grep `scheduleRecipeSave/frameDelta/frameJson/buildDelta/lastProject`） | #51 自动恢复现状、#65 delta 链 |
| `app/entry/src/main/ets/services/projectStore.ets`（grep `draft`/方法表） | #51 无 draft 落盘 |
| `app/entry/src/main/ets/model/cardStrings.ets`（头部 30 行） | #11 唯一「已英文化」的部分 |
| `app/entry/src/main/resources/base/element/string.json`（json 读条数） | #11 仅 5 条 |
| `engine-ohos/tests/arkts/run.sh`（头部）、`engine-ohos/scripts/`（ls） | 门禁与脚本清单（确认**无** `check-i18n.py`） |
| `engine-ohos/dist/`（ls -la）、`app/entry/build/default/outputs/default/`（ls -la） | #68 无 v0.54.0 产物 |
| 11 张截图 `qa_tmp/evidence-20261110/*.png`（逐张打开） | 第 4 节对照表 + 每图一句说明 |
| 报告：`report-option-thumbs.md`、`report-tour-v2.md`、`report-geometry-undo.md`、`report-market-share.md`、`report-v0540-perf-audit.md`、`report-preset-covers.md`、`report-v0540-editor.md`、`report-v0540-pages.md`、`report-device-regress-3.md`、`report-local-adjust-engine.md`、`report-local-adjust-ui.md`、`report-radial-local.md`、`report-i18n-plan.md`、`report-v0492-perf.md` | 数值证据来源 |

## 2 每条结论的依据（怎么得出的）

| 编号 | 结论 | 依据（一句） |
|---|---|---|
| #4 | 部分完成 | 代码里 `LinearLease` + `alloc_ms/fill_ms/reuse` 日志都在（`napi_init.cpp:111-131,381-400`），宿主逐位等价 sha256 也在（`report-v0492-perf.md`）；但**没有任何一份真机日志贴过 `reuse=1` 那次的 `alloc_ms`**，795 ms 是否改善无法判定。 |
| #5 | 部分完成 | 失败原因展示 ✅（`probeStep` 把 `error.message` 写进行 + 写 `latent.log`）；可复制 ❌ —— `fullText()`（`:290-324`）根本没有 probe 段，`copyAll()`（`:327`）只复制它。这条是**读代码确认的缺口**，不是猜。 |
| #11 | 未开始 | `string.json` 5 条、`en_US/` 不存在、`$r('app.string` 0 处、无 `check-i18n.py`；只有 `cardStrings.ets` 一处双语。 |
| #30 | 部分完成 | 引擎 8 键 + kernel + 宿主 Vulkan 数值（`report-local-adjust-engine.md` / `report-radial-local.md`）、UI 9 chip + 11 项单测（`report-local-adjust-ui.md`）都在；但两份报告都写明「真机未验」，且**只有局部 EV，没有局部色彩**（`localAdjust.ets` 键表里没有温度/色调）。 |
| #51 | 未开始 | `projectStore.ets` 无 draft；`EditorVM` 只有已提交参数的防抖落盘；`lastProject/lastOpened` 全仓 0 命中。 |
| #64 | 部分完成 | 代码是对称的（两枚同 `fontSize(12)`、各包 `12×12` Stack、`Row space 2`、位置公式让圆心 = 分割线中心）；但**没有真机 bounds**，`report-*` 里无一条提到 `SPLIT_KNOB`。 |
| #65 | 部分完成 | 根因有代码注释与兜底（`frameParams.ets:244-262` 的 2026-11-09 注释直接点名 `date_imprint_dependency_error`），安全模式标签已移到状态行；但像素验收（切换有差异 / 切回原值 sha 相同）**没有任何记录**，单测也没覆盖 rebate↔overscan 耦合。 |
| #66 | 已完成 | `report-option-thumbs.md` 有真机 dump：四页签内层参数区全等 `[0,1920][1260,2582]` = 196.0vp、图片行 74vp、chip 行 28.1vp、三类尺寸与点选后的 render 耗时，`gen-option-thumbs.py --check` 32 张 0 bad。 |
| #67 | 部分完成 | 1/2/3/8 步有真机 bounds（`report-tour-v2.md`）；`editor_capsule`/`editor_export` 两个锚点是**报告之后才加的**（`tour.ets:101,131`），无真机复测；5/8、6/8 仍 `target='none'`；参数区重叠只有代码改（`PARAM_SLOT_2H=80`、`deckGap=4`），无 dump。 |
| #68 | 未开始 | 版本 5300；`dist/` 最新 `LATENT-v0.53.0-arm64-sign.hap` 29,794,295 B，无 0.54.0。 |

## 3 哪些是「未核实」以及为什么核不动

1. **#4 真机 `alloc_ms`** —— 需要真机跑一次「同尺寸第二次导入」，抓 `latent.log` 的 `convert ... alloc_ms=... reuse=1`。本轮无设备（其它代理占用），且不允许构建。
2. **#64 两枚 chevron 的实际 bounds** —— 必须 `uitest dumpLayout` 在分屏态读控件矩形。无设备 → 无法量；不量就不能宣称「对称且 stroke 一致」。
3. **#65 背印四项的像素差异 / sha 相同** —— 需要真机改参数 + 截图像素比对 + `recipe.json` 回读。无设备。
4. **#67 新增 capsule/export 高亮的真机 bounds、参数区不重叠的 dump** —— 同上。
5. **#30 真机 Vulkan 渲染** —— 模拟器无 Vulkan；只有宿主 Windows Vulkan 数据。
6. **#68 六道门禁当前是否全绿** —— 需要构建 + 跑门禁。本轮硬约束禁止构建；只能引用各报告的历史结论（`verify-release` 唯一 FAIL 是 `profile type=debug`）。
7. **崩溃会话归档内容** —— 只核实了归档包存在与大小（188,390,026 B，mtime 2026-11-10 09:42），**没有解压检索**：10 项 todo 原文已由任务书给出，检索归档只会在 3.85 MB 单行上冒「刷屏 + 再次 OOM」的风险，收益为零。检索方法已写进文档 §8 供接手人按需用。

## 4 额外发现（不在 10 项 todo 里，但会挡住 #68）

1. **换胶片快路径漏发 `film_stock`**（`report-v0540-perf-audit.md` §1.2）：`EditorVM.ets` 的 `buildDelta()` 只在相纸变化时补 `print_stock`，引擎 `engine.cpp:1783` 因此不重读 profile。修法 1 行。这条比 10 项里任何一项都更影响「换胶片不生效」的观感，建议并入 #68 前的必修。
2. **debug 包 `napi_init.cpp` 是 `-O0 -g`**（`build-hap.sh:189` 不带 `-p buildMode=release`）：所有性能结论都必须用 release/`-O3` 包。
3. **进度条是假进度**（`EditorVM.ets:4056-4061`、`:5076`、`:4331-4353`；引擎 `spk_progress` 只在 `spk_render` 返回后读一次 `napi_init.cpp:1473`）。
4. **首启两层指南**：Onboarding 4 步 + 编辑器 Tour 8 步（`report-device-regress-3.md`），产品决策未定。
5. **`rawfile/opts` 未进 `check-rawrefs.py` 清单**（仍 135），#66 的小尾巴。
6. **`report-v0540-pages.md` 提到 `PrivacyPage` 无 UI 入口**：不是缺陷，但说明隐私政策只有外链。

## 5 自检

- 未修改任何源码/资源/构建产物：本轮只 `write` 了本报告与 `doc/05-开发文档/156-未完成与排查交接-v0.53.0.md` 两个 `.md`。
- 未执行构建、未升版本号、未碰 `app/AppScope/app.json5`。
- 文档中所有数值均可回溯到上表列出的报告或 `file:line`；无估算、无占位。
