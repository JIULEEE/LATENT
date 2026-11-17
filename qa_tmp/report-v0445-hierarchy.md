# v0.44.5 两级 chip（族/类别上移）— 施工记录

时间：2026-11-07 20:4x
根：D:/12423/Documents/project/SpektraLab-oh

## 目标
- 调色页：族 chip（基础/LGG/曲线/HSL）移到参数区最上面（照片下沿 → 族行 → 标题行 → 滑杆行 → 参数 chip 行 → 胶囊）；底部行只留当前族参数。
- 前期页：上排类别 chip、下排类别参数 chip；类别覆盖全部 SHOOT_SPECS key（不重不漏）。
- 印相页保持单级。

## 现状勘察
- `pages/S2Editor.ets:4083 deckParams()` 目前 tab1/2/3 都是 `paramTitle → body → chipRow`；调色 `gradeChipRow()` 把族与参数合排。
- `DECK_TOTAL_MIN = DECK_PARAMS_H + DECK_CHIP_H = 140`（S2Editor.ets:304）；新增 28vp 类别行 + 8vp 上间距需要 144vp → 需把下限抬到 148。
- `SHOOT_SPECS` 共 11 支滑杆 key；另有 6 个开关 key（grain_active / grain_sublayers_active / halation_active / dir_couplers_active / scene_latitude_active / antihalation_removed），合计 17 = ShootKey 全集。
- 现有前期 chip 是动态的（开关关掉隐藏颗粒量/光晕量/光晕提升），且混入「背印/构图」两个非 SHOOT_SPECS 入口。

## 计划
1. 新增 `model/shootCategories.ets`：类别 → 参数 chip 文案表，覆盖 11 支 spec + 开关 + 背印/构图。
2. 调色：`gradeGroupRow()` 提到 `paramTitle` 之前；`gradeChipRow()` 只留参数 + 重置。
3. 前期：`shootCategoryRow()` 提到 `paramTitle` 之前；`deckLabels()` 返回当前类别；`pickShootCat()` 切类别时切到下排第一个参数。
4. 布局：DECK_TOTAL_MIN 抬到 148，族行 margin-top 8。
5. 构建 → dump/截图 → 文档/版本/FR。

## 施工进展（20:52）
- 新增 `model/shootCategories.ets`：7 类（曝光/颗粒/光晕/高光阴影/光学/背印/构图），11 支 SHOOT_SPECS label 全覆盖。
- `S2Editor.ets`：`shootCategoryRow()` / `gradeGroupRow()` 插到 `paramTitle()` 之前；`gradeChipRow()` 只留参数；`pickShootCat()` 切类别。
- 第一次 dump（deckTotal=148）发现两处装不下：
  - 调色「曲线」参数区 84vp → 总需 180；
  - 前期「宽容度」开关 40 + 一键测量 40 → 总需 176，实测 chip 行被裁掉。
  - 修正：`DECK_TOTAL_MIN = DECK_PARAMS_H + DECK_CHIP_H + 44 = 184`，`DECK_TOTAL_MAX = 200`。
- 普通调色页第一次 dump（148 档）行 bounds：族行 2107–2205、标题 2219–2289、滑杆 2303–2471、参数 chip 2485–2583、胶囊顶 2583；相邻 14px。

## 最终 dump（184vp 档，px）

| 状态 | 族/类别行 | 标题行 | 滑杆行 | 参数 chip 行 | 胶囊顶 | 相邻间距 |
| --- | --- | --- | --- | --- | --- | --- |
| 调色·基础 | [56,2107][1264,2205] | [56,2219][1264,2289] | [56,2303][1264,2471] | [56,2485][1264,2583] | 2583 | 14/14/14/0 |
| 调色·LGG | 同上 | 同上 | 同上 | 同上 | 2583 | 14/14/14/0 |
| 调色·HSL | 同上 | 同上 | 同上 | 同上 | 2583 | 14/14/14/0 |
| 前期·曝光 | [56,2107][1264,2205] | [56,2219][1264,2289] | [56,2303][1264,2471] | [56,2485][1264,2583] | 2583 | 14/14/14/0 |
| 前期·颗粒/光晕/光学/背印 | [56,2135][1264,2233] | [56,2247][1264,2317] | [56,2331][1264,2471] | [56,2485][1264,2583] | 2583 | 14/14/14/0 |
| 前期·高光阴影 | [56,1995][1264,2093] | [56,2107][1264,2177] | [56,2191][1264,2471] | [56,2485][1264,2583] | 2583 | 14/14/14/0 |
| 前期·构图 | [56,1967][1264,2065] | [56,2079][1264,2149] | 裁切 [56,2163][1264,2583] | 无 | 2583 | 14/14/—/— |

14px = 4.1vp，全部 ≤24px。高光阴影因「宽容度开关 40 + 一键测量 40」整体上移，但行内顺序与间距不变。

## 切族 / 切类别证据

`qa_tmp/v0445/chip-sets.txt`：

- 调色：基础 = 温度 色调 对比 亮度 饱和 鲜艳度（6）；LGG = Lift R/G/B + Gamma R/G（5）；HSL = 红/橙 六项（6）——集合完全替换。
- 前期 7 类：2 / 3 / 5 / 4 / 3 / 1 / 1 = **19**；去重后 **19**。
- `SHOOT_SPECS` 11 个数值 key 全部且仅一次（11/11）；开关 key 6/6；导航 chip 背印 + 构图 2；11+6+2=19。
- 曝光补偿 +0.2 EV → 切「颗粒」→ 切回「曝光」仍 +0.2 EV（参数值不改）。

## 功能回归

- 调色基础：滑杆拖动 0 → +80；双击（`uinput -T -c x y -c x y`）归零回 0；`+`×3 → +51；切「色调」标题同步。
- 撤销：点顶栏 undo `(847,241)`，温度 +51 → 0。
- 「!」：调色「色调」弹框标题 = `色调`；前期「颗粒」= `颗粒（开关）`。
- 前期开关：颗粒 Toggle `true → false` 生效。
- 曲线族参数行留空高，纵向槽位不跳（dump `grade-*` 同高）。

截图 `qa_tmp/v0445/`：`grade-base.jpeg`、`grade-lgg.jpeg`、`grade-hsl.jpeg`、`shoot-颗粒.jpeg`、`shoot-光晕.jpeg`、`shoot-光学.jpeg`。

## 门禁

- `engine-ohos/tests/arkts/run.sh`：83 passed, 0 failed。
- `python engine-ohos/scripts/check-invisibles.py .`：0 问题。
- `python engine-ohos/scripts/check-fr-table.py`：153 引用，0 问题。
- `verify-release.sh --submit` / `.app` 结果见下节。

## 包与版本

- `app/AppScope/app.json5`：versionCode **4405** / versionName **0.44.5**。
- `engine-ohos/dist/LATENT-v0.44.5.app`：**14,317,720 B**，sha256 `89dfe2b21c7f2853e2591cddc35ce46a5aa0006c21c6e09059f558f0bcc2e90f`。
- 内层 `latent-default.hap`：24,889,293 B，sha256 `71980eb1e37f3ad8f138875001277d6b9b8d8815542236fde6ea102818a42062`；
  `module.json` app 4405 / 0.44.5 / `debug=False`；libs 含 `arm64-v8a`（`liblatent.so`）。
- `verify-release.sh --submit`：**RESULT: PASS**（SPIR-V 44、profiles 34、字体 5、versionName 0.44.5、签名链、release profile acls=0 全过）。
