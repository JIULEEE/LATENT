# report · 模拟器冒烟脚本对齐 0.59.x（`emulator_smoke.py`）

> 日期：2026-11-16 · 不涉及发版（测试脚本，不进包）· 目标设备：模拟器 `127.0.0.1:5555`，App **0.59.1**（`qa_tmp/sim/LATENT-v0.59.1-x86_64-sim-sign.hap`）
> 触发：收口 0.59.1 后复跑冒烟，8 项里 6 项 FAIL，排查后确认**不是产品回归**，是断言与导航停留在 0.4x–0.5x UI

## 1. 现象（改前）

```
PASS  S1 首页渲染
FAIL  S2 设置页有实验性卡片
FAIL  S3 实验性开关冷启动后保持（before=False after=False）
FAIL  S4 编辑器三个 tab
FAIL  S4b 无渲染时给出可读失败文案
FAIL  S5 印相 M 滤镜读数按 UI 单位累加
FAIL  S6 前期 chip 行
PASS  S7 全程未崩溃
合计 8 项，通过 2 项
```

## 2. 根因

| # | 项 | 根因 |
|---|---|---|
| 1 | S2/S3 | 开关已改名「胶片边框与日期背印」，脚本仍找「实验性功能」卡片（页面里的「关于」清单是旧注释，实际一直在设置页） |
| 2 | S4 | 顶部 tab 由 胶片/印相/前期 → **材料/印相/前期/调色**；内置样张入口从设置页搬到 **关于 → 高级与诊断** |
| 3 | S5 | 读数拆成两个 Text（`'3'` + `' CC'`）；且原脚本布尔写反，会把状态栏分钟数当读数 |
| 4 | S1（假绿） | `hdc file recv` 传了绝对 Windows 路径 → hdc 拼到 cwd 后、返回码仍 0，`json.load` 一直读 11-04 的旧 dump；所谓「PASS」是旧文件的 |
| 5 | S3（假绿） | dump 里 `checked` 是字符串 `'false'`，`bool('false') == True`，所有开关都被读成「开」 |

## 3. 改法（只改 `engine-ohos/scripts/emulator_smoke.py`，261+/97−）

- S2 → 找「胶片边框与日期背印」行 + 同 y 区间的 Toggle，并读出状态；S3 用 `tap_toggle()` 回读重试（滚动惯性），测完把开关**还原**到测试前状态。
- S4 → tab 断言改四标签；进编辑器路径改为逐屏 `scroll_until` 导航（设置 → 关于 → 高级与诊断）。
- S4b → 失败文案补「当前设备不支持引擎渲染」（模拟器 GPU 精度自检失败的既定提示）。
- S5 → 按行读「数值 + 单位」两个 Text，连点前先点「归零」建立已知起点；修掉写反的布尔。
- S1 → 标题断言 `LATENT` → `潜影`。
- 脚本级硬伤：dump 改相对路径 + 先删旧文件 + 校验 `FileTransfer finish`；新增 `as_bool()`；`APP_TOKENS` 明确排除 `潜影`（桌面图标同名，否则「dump 到桌面」会被判通过）。

## 4. 改后结果（8/8 PASS）

```
PASS  S1 首页渲染  · 文本 5 条
PASS  S2 设置页有实验性开关入口  · 行=有 开关=off
PASS  S3 实验性开关冷启动后保持  · original=False changed=True after_restart=True
PASS  S4 编辑器四个 tab  · 文本 29 条
PASS  S4b 无渲染时给出可读失败文案
PASS  S5 印相 M 滤镜读数按 UI 单位累加  · 读数=3 CC
PASS  S6 前期 chip 行  · 命中：颗粒,光晕,高光阴影,光学,局部
PASS  S7 全程未崩溃
```

报告落盘：`qa_tmp/smoke-report.txt`；退出码 0。

## 5. 遗留

- Toggle 中心偶发点不中（已用回读 + 最多 3 次重试兜住，失败会显式 FAIL 而不是假绿）。
- S5 依赖「归零」按钮存在；S1 只查 5 条文本（空态可 dump 的文本本来少）。
- 未跑任何构建；未动 `app/`。页面（0.59.2）与本次改动无交集。
