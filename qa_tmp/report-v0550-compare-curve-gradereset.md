# report-v0550-compare-curve-gradereset

> 来源：编辑器修复代理的交付内容，由主会话落盘并复核（子代理环境不允许写 .md）。
> 包：debug，arm64（`build-hap.sh --app`）。设备：只有 x86_64 模拟器（无 Vulkan），无真机。
> **N1 / N2 的画面结论全部真机待补；N1 的对齐数值来自引擎布局公式的复刻，不是真实出图。**

用户 2026-11-11 拍板：三项「能解决且不影响其他功能就改；分项重置可能是漏接了，加上」。三项都已做，无停手项。

## N3 调色分项重置入口接回

**现象**：`resetChip()` 有定义没人调用。v0.44 它在族 chip 行末尾（`doc/05-开发文档/108-v0.44-…md` 224/234/343 行）；v0.46 族行改成圆钮行 `catCircleRow` 时漏接，HEAD `e6c92f3` 已是无引用状态。

**改法**

- `catCircleRow` 的 `ForEach` 之后加 `if (kind === 0) { this.resetChip() }`，即调色页族圆钮行末尾（原位置）。
- `resetChip()` 改为纯文字「重置」，颜色只用 `DARK.*`，去掉字面量 `'#A0A0A6'`。当前分项有改动用主文字色，没改动用次级文字色（新增 `gradeScopeChanged()`）。
- `resetGradeScope()` 四个分支：基础六项归零后 `commitGrade()`；LGG `resetLgg(lggGroupOfKnob(knobIndex()))`（新增纯函数按 `LGG_SPECS` 查表）；曲线 `resetCurveChannel(curveChannel)`；HSL `resetHsl(knobIndex())`。
- 显影中由 `tapAllowed('grade:reset')` 拦截。
- 删除死代码 `hslChanged()`、`hslDeck()`、`lggDeck()`（101 行）及其 import。
- `model/editorGuide.ets`「两级参数行」条目补一句说明。冻结数值未动。

**验收数值**

| 项 | 数值 |
|---|---|
| 模拟器 5557 `uitest dumpLayout`，四个族下「重置」节点 | 均为 154×98 px = 44.0×28.0 vp（density 3.5），`clickable=true enabled=true` |
| bounds | 基础 / LGG / 曲线 `[840,2384][994,2482]`；HSL `[840,2405][994,2503]` |
| 热区 | `.responseRegion({x:0, y:-8, width:'100%', height:44})` → 44×44 vp（代码值，dumpLayout 不显示热区） |
| 真实调用链（模拟器 mock 核） | 基础·温度点「+」三次读数 `+3` → 点「重置」→ 读数 `0` |
| 对比度（前景, 背景, 比值） | (`DARK.textPrimary #EDEDEF`, `DARK.bgBase #0B0B0C`, 16.83)；(`DARK.textSecondary #9BA3A8`, `#0B0B0C`, 7.68) |
| `grep -cE "#[0-9A-Fa-f]{6}\|rgba\(" pages/S2Editor.ets` | 77 → 76（主会话复核为 76） |
| `resetDefault.test.mjs` | 25 passed |

模拟器上只点通了「基础」这一支；LGG / 曲线 / HSL 三支由单测覆盖，未在 UI 上验证。

## N2 曲线横向拖动精度

**现象**：`curveToArray()` 把曲线重采样到 5 个等距 x 再下发，native 只在这 5 点间连直线。横向拖过的点两侧会偏，原例（中点拖到 0.4, 0.7）最大偏差 0.1715。

**改法**：控制点 (x, y) 原样下发，native 用与 ArkTS `evalCurve()` 逐行相同的公式求值。

- `grade_kernel.h`：`Grade` / `Tap` 增加 `curve_x[4][5]`；新增 `curve_at_xy()`；旧公式改名 `curve_at_grid()`，一字未动；x 在等距网格上的通道继续走旧公式；中性判据改为 y = x；仍只在 `make_lut`（3×4096）建表时求值，每像素成本不变。
- `napi_init.cpp#read_curves`：收 ≥40 个数（每通道 5 点 x,y 交错），仍收旧的 20 个 y。
- `gradeParams.ets#curveToArray` 输出 40 个数，新增 `CURVE_ARRAY_LENGTH`。7 个调用点（EditorVM 5、batchExport 1、presetPreviewService 1）都是直通，无需改。
- 存储格式没变：配方 / 历史 / 预设里本来就是控制点。
- `CurveEditor` 画线走 `sampleCurve()` → `evalCurve()`，与下发的是同一个函数。

**验收数值**

| 用例 | 旧桥最大偏差 | 改后 native 对 ArkTS |
|---|---|---|
| mid_to_0.4_0.7（原例） | 0.1715 | 0 |
| p1_to_0.2_0.4 | 0.0664 | 0 |
| steep_s_moved | 0.2614 | 0 |
| lifted_ends_all_moved | 0.0631 | 0 |
| crowded_min_gap | 0.3526 | 0 |
| plateau_moved | 0.1347 | 0 |
| 旧数据 legacy_s / legacy_fade / grid_xy_contrast | 0 | 0，且新旧公式差 0 |

- 每例 80 个探针，容差 1e-12，目标 ≤0.005 全部满足。
- 整条链 16bit→LUT→8bit 对 ArkTS 折线最大 1 LSB（65 个灰阶）。
- 旧 ABI（只有 y）与新 ABI（等距 x + y）输出逐字节相同。
- x 挪过但仍在对角线上的曲线判中性，中性短路完好。
- 宿主测试 `bash engine-ohos/tests/grade_kernel/run.sh`：91 passed, 0 failed（改前 74，原有 74 条结果不变）。
- 建表耗时：六支+LGG 1.22 ms，加曲线 1.29 ms（改前 1.23 / 1.30）。
- `curveParity.test.mjs` 8 passed；`gradeParams.test.mjs` 84 passed。

**进包证明**：内核由 app 的 CMake 在 hvigor 的 `BuildNativeWithNinja` 里编进 `liblatent.so`，不归 build-engine，普通 `build-hap.sh --app` 就会重建。

| HAP 内 `libs/arm64-v8a/liblatent.so` | 大小 | sha256 |
|---|---|---|
| 改前 | 1321136 | `a32f89cdceb943697f41f94eaa5a893642ffbb711ea146665fef13495cf2f766` |
| 改后（含 N1） | 1324888 | `604fc6d4e68a799a11da1c50392f164138ea56392f87d615a6d2f7a80e95eeda` |

N2 没有单独的中间包哈希，改后这一行同时含 N1 的 native 改动。

## N1 带边框时对比视图对齐

**现象**：开边框后成片 = 画面 + 一圈片基，原图却铺满整张成片，左右取景错位。

**调查结论**：`spk_overscan_geometry` 给的矩形可靠，所以做了。

- 返回当帧布局里片门四角在成片画布上的归一化坐标，已含相机偏心、走片晃动、扫描套准的平移和倾斜（上限 0.35°）。
- 日期背印和漏光画在片门或片基上，不移动片门。
- 半格双帧返回两个片门；shader（`spk_overscan_canvas.comp` 191–206 行）取样时不减片距，画面区是「第一个片门起点到第二个片门终点」，与 37:24 拼版一一对应。
- 查询只读会话布局、不渲染，但要拿会话锁。

**改法**

- native：在 `render` 里（本来就在渲染线程、本来就持 `g_mu`）顺手调一次，结果以 `"overscan":{…}` 字段放进渲染回包。没有新增 NAPI 函数，UI 线程不会为它等锁。没改引擎源码和 shader，不需要 `--rebuild-engine` / `sync-shaders.sh`。
- 纯函数（`model/splitMath.ets`）：`pictureRectFromGates()`（四角 → 画面区；缺字段、非有限数、倾斜 >1°、镜像、跑出画布一律返回 null）；`placePicture()`（画面区 → 舞台摆放；null 时原样返回 `alignRect()`）。
- VM：`@Trace pictureRect`。两条真渲染路径在 `publishFrame()` 之前由 `notePictureRect(report.overscan)` 写入；mock 路径写 null；换项目清空；调色快路径不动画布，沿用上一帧。日志行 `picture rect: cx=… cy=… w=… h=… tilt=…`。
- 页面（CanvasStage）：按住对比和分屏各加一个 `vm.pictureRect !== null` 分支，原图用 `ImageFit.Fill` 铺在画面区并带微小旋转（引擎就是把画面拉伸进片门的）。
- 边框区：分割线左侧的边框区显示成片自己的边框，不涂黑；只有画面区在原图和成片之间切换。

**零回归依据**：旧的两个分支（Cover + `alignW/alignH`）一字未动，单测对源码原文做了包含断言。边框关着时引擎回 `{"valid":false}`，`pictureRect` 为 null，只走旧分支。`placePicture(al, null)` 逐字段等于 `alignRect()`。

**验收数值**（`pictureRect.test.mjs` 12 passed；舞台 360×420 vp，原图 5×5 个点对成片里引擎取样点的最大错位）

| 用例 | 改前 | 改后 |
|---|---|---|
| 135 横幅，倾斜 0.21° | 64.13 vp | 1.1e-13 vp |
| 135 竖幅，倾斜 0.30° | 68.62 vp | 1.2e-13 vp |
| 135 半格双帧（两个片门） | 60.27 vp | 1.3e-13 vp |
| 半格双帧竖拿 | 66.52 vp | 8.0e-14 vp |
| 120 6×6，片门偏心，倾斜 0.35° | 37.89 vp | 1.2e-13 vp |
| 旋转 90° 后的 135 | 67.39 vp | 8.0e-14 vp |

**这些数来自测试里一份与引擎同式的布局复刻（`overscan.cpp` 的仿射 + shader 取样式），不是真实出图。**

**进包证明**：HAP 内 `liblatent.so` 含格式串 `"overscan":%s,"in_memory"`（改前源码里 0 处）。

**未改动**：分屏缩略图带（S2Editor `splitBar()`）。它左右两半各自 Cover，本来就不是像素对齐的示意条。

## 门禁（最终工作区）

| 门禁 | 代理 | 主会话复跑 |
|---|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | exit 0 | exit 0（`resetDefault` 25、`curveParity` 8、`pictureRect` 12 passed） |
| `bash engine-ohos/tests/grade_kernel/run.sh` | 91 passed, 0 failed | 91 passed, 0 failed |
| `check-ui-compliance.py` | 64 处图标，FAIL 0 / WARN 0 | 同 |
| `check-invisibles.py .` | exit 0 | exit 0 |
| `check-fr-table.py` | 217 个引用，问题 0 | 同 |
| arm64 hvigor 编译（`build-hap.sh --app`） | exit 0，无 ERROR | 未独立重编 |
| rawfile `.spv` 对 `build-verify/arm64` | 45/45 一致 | 45/45 一致 |
| HAP 内 `.spv` 对 `build-verify/arm64` | 45/45 一致 | 未核 |
| `verify-release.sh <hap> --submit` | **未跑** | 未跑 |

- `spk_local_mask_apply.spv` 7840 B `81e29aba…57f65`；`spk_geometry_resample_df.spv` 21732 B `675a0f99…eb0d`。
- 代理为上模拟器打过 x86_64 包，最后回到 arm64 构建；源码在最后一次全量 `run.sh` 之后没再改。
- `app/AppScope/app.json5` 未碰（0.55.0 / 5500），无 git 操作。`doc/` FR 对照表与版本行、`design/` 未写，留给收口。

## 真机待补

1. **N1 开边框对比**：135 横 / 竖、135 半格双帧、16bit + 边框、旋转 / 翻转 / 裁切 + 边框，各看按住对比和分屏拖线。贴 hilog 的 `picture rect:` 行和截图。
2. **N1 边框关**：对比与改前一致。
3. **N1 重印路径**：只改相纸参数、不重跑胶片阶段时，引擎是否仍回有效几何（读代码判断布局保留在会话里，未实测）。
4. **N2**：横向拖过控制点的曲线，预览和导出与编辑器里画的线一致；老配方画面不变。
5. **N3**：四个分项各点一次，画面真的变、撤销能回来；显影中点击被拦。

## 备注

- `components/HslEditor.ets` 现在没有任何页面引用，未删。
- `planGateCrop()` 与 `EditorVM.prepareBorderFrame()` 仍未统一。
- 临时目录 `qa_tmp/reset-default-tmp/` 有补丁脚本、改前备份、构建和测试日志，可整目录删除。

## 改动文件与函数

- `cpp/grade_kernel.h`：`Grade::curve_x`、`Tap::curve_x/curve_grid`、`curve_at_grid`、`curve_at_xy`、`curve_at`、`normalise`、`make_tap`、`make_lut`
- `cpp/napi_init.cpp`：`read_curves`、`curves_on`、`render` 回包的 `overscan` 字段
- `cpp/types/liblatent/Index.d.ts`：注释
- `ets/model/gradeParams.ets`：`curveToArray`、`CURVE_ARRAY_LENGTH`、`lggGroupOfKnob`；更正「重采样误差不可分辨」旧注释
- `ets/model/splitMath.ets`：`PictureRect`、`PlacedRect`、`pictureRectFromGates`、`placePicture`
- `ets/model/types.ets`：`OverscanGeometry`、`RenderReport.overscan`
- `ets/model/editorGuide.ets`：文案
- `ets/services/engineService.ets`：注释
- `ets/viewmodels/EditorVM.ets`：`pictureRect`、`notePictureRect` 及 3 处调用、1 处清空
- `ets/pages/S2Editor.ets`：`catCircleRow`、`resetChip`、`gradeScopeChanged`、`resetGradeScope`、`pic()`、CanvasStage 原图层；删 `hslChanged/hslDeck/lggDeck`
- 测试：`engine-ohos/tests/arkts/pictureRect.test.mjs`（新）、`curveParity.test.mjs`（新）、`resetDefault.test.mjs`、`gradeParams.test.mjs`、`run.sh`；`engine-ohos/tests/grade_kernel/main.cpp`、`curve_parity_cases.h`（新）

## design/ 差异说明草稿（收口时落到 design/）

**design/16 §4（调色页）**

- 调色页一级行（族圆钮行）末尾增加动作「重置」：纯文字，不描边、不成圆，与圆钮不同形（动作不是参数）。
- 视觉 44×28 vp，字号 `PILL_FONT`，热区 44×44 vp。
- 颜色：当前分项有改动用 `DARK.textPrimary`（对 `DARK.bgBase` 16.83:1），无改动用 `DARK.textSecondary`（7.68:1）。
- 语义：只重置当前分项——基础六项 / LGG 当前组 R/G/B / 曲线当前通道 / HSL 当前色带；可撤销；显影中不可点。
- 位置沿用 v0.44 的族行末尾。`design/18 §1` 冻结表无变化。

**对比视图（分屏 / 按住对比）**

- 开边框时，原图只铺在成片的「画面区」（引擎片门四角）上，随扫描套准带 ≤0.35° 的倾斜。
- 边框区在分割线两侧都显示成片自己的边框。
- 边框关闭时与 v0.54 相同。缩略图带不变。
