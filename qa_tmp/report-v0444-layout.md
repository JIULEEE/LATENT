# v0.44.4 参数区回退与重排 — 施工报告

日期：2026-11-07 · 根：`D:/12423/Documents/project/SpektraLab-oh` · 模拟器 `127.0.0.1:5555`（x86_64，density 3.4）

## 用户指令（原话）

「编辑的印相前期和调色，改回吧，我要的是tab上面一排是选择的，然后在上面是控制进度的，在上面就是当前选择的标题然后加一个感叹号，就是之前的印相和前期」

## 改了什么

### `components/PrintSlider.ets`
- 删除 46vp `knob()`、`KNOB_D`、`@Param knobLabel/knobTitle/showHelp`。
- `ROW_H` 46 → 48；`rowMode` 只渲染 `− | 刻度尺 | + | 读数 | 归零`。
- 刻度 / 16 档触感 / 双击归零 / `onDraft`–`onCommit` 全保留。

### `pages/S2Editor.ets`
- 新增 `PARAM_GAP = 4`；`deckParams()` 成三层 `Column{paramTitle, 滑杆或曲线控件, chip 行}`，
  `justifyContent` 从 `Center` 改 `FlexAlign.End`（居中时 chip 底到胶囊 63px，超 24px 验收线）。
- 新增 `paramTitle()`（13fp 名字 + 16vp「!」+ 右侧 12fp `slotStatusText()`，20vp 高）、
  `paramTitleLabel()`、`paramHelpLabel()`（曲线 / LGG / HSL 映射到 editorGuide 的组条目）、
  `titleHelpBadge()`、`gradeChipRow()`（族 chip + 1×16 分隔线 + 参数 chip，横滑）。
- 删除 `paramKnobLabel()`、`paramKnob()`、`gradeKnobLabel()`、`gradeKnobDirty()`、`gradeGroupRow()`；
  `grep -c paramKnob` = 0。
- `slotHeader()` 只在材料页（tab0）输出；`switchRow()` 不再渲染参数名，只留说明 + 开关。
- **坑**：`titleHelpBadge(label)` 吃参数时，ArkUI 在「有文案→有文案」切换不重建 builder 实参，
  曲线页弹框会显示上一组的「温度」。改为 builder 内现取 `paramHelpLabel()`。

## dump 证据（px）

| 页 | 标题行 | 滑杆行 | chip 行 | 胶囊顶 | 标题→滑杆 | 滑杆→chip | chip→胶囊 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 印相 `final-print.json` | [56,2219][1264,2289] | [56,2303][1264,2471] | [56,2485][1264,2583] | 2583 | 14 | 14 | 0 |
| 前期 `final-shoot.json` | [56,2247][1264,2317] | [56,2331][1264,2471] | [56,2485][1264,2583] | 2583 | 14 | 14 | 0 |
| 调色 `final-grade.json` | [56,2219][1264,2289] | [56,2303][1264,2471] | [56,2485][1264,2583] | 2583 | 14 | 14 | 0 |
| 调色 HSL `final-hsl.json` | [56,2219][1264,2289] | [56,2303][1264,2471] | [56,2485][1264,2583] | 2583 | 14 | 14 | 0 |

行高 70 / 168 / 98 px = 20.6 / 49.4 / 28.8 vp；14px = 4.1vp（`PARAM_GAP`），全部 ≤24px。
调色合并 chip 行顺序：基础 LGG 曲线 HSL │ 温度 色调 对比…；HSL 组：基础 LGG 曲线 HSL │ 红色相 红饱和。

## 功能回归

- 印相·曝光：拖动 1.00 → 1.10（读数跟手），双击归零回 1.00，`+` 点按生效，chip →「M 滤镜」标题与「!」同步。
- 调色：族切换（基础 / HSL / 曲线）后参数 chip 组正确；曲线标题「曲线」+「!」，「编辑曲线」浮层正常。
- 「!」：曝光弹框标题 `曝光`；曲线弹框标题 `曲线（RGB + 单通道 5 控制点）`（修复前显示「温度」）。
- 曲线：开「编辑曲线」拖 RGB 中点 `(660,1950) → (478,1950)` 后状态行转 `参数已改 · 松手后重印（不重跑负片）`；
  点顶栏撤销 `(847,241)` 后 pending 文案仍在——模拟器缺 Vulkan 重建不落地，撤销后的数值只能靠真机确认（记为待真机项）。
- `grep -c paramKnob pages/S2Editor.ets` = 0。

## 截图

`qa_tmp/v0444/`：`print.jpeg`、`shoot.jpeg`、`grade-base.jpeg`、`grade-hsl.jpeg`、`help.jpeg`（+ `help-curve.jpeg`、`curve-editor.jpeg`）。

## 门禁

- `engine-ohos/tests/arkts/run.sh`：83 passed, 0 failed。
- `engine-ohos/tests/grade_kernel/run.sh`：74 passed, 0 failed。
- `engine-ohos/scripts/verify-release.sh <arm64-sign.hap> --submit`：RESULT: PASS。
- `python3 engine-ohos/scripts/check-invisibles.py .`：0 问题。
- `python3 engine-ohos/scripts/check-fr-table.py`：152 引用，0 问题。

## 包

`engine-ohos/dist/LATENT-v0.44.4.app`，14,315,858 B，sha256 `d52e9f1781faee4886aa3f4fcb7341634d6151299899604d43e2530365cf34f5`；
`pack.info`：`com.latentfilm.app` / 4404 / 0.44.4；内层 `latent-default.hap` 的 `module.json` `debug=False`，ABI `arm64-v8a`。
