# 折叠屏图片高度合规报告（市场 › 材料详情）

> 根：`D:/12423/Documents/project/SpektraLab-oh` · 2026-11-08
> 设计说明：`doc/05-开发文档/127-折叠屏图片高度合规.md`
> 未构建、未写 `app/AppScope/app.json5`、未改引擎 / `S2Editor.ets`。

## 1 现象

华为驳回：市场 › 材料详情「原图 / 成片」两张并排图，折叠态 319px、展开态 701px，倍数 2.197
（要求 ≤ 1.2）。控件坐标 `[[50,287][1100,988]]` / `[[1125,287][2175,988]]`，展开态单图
1050px 宽 × 701px 高（比例 1.49786 ≈ 3:2）。

## 2 根因

`pages/S7Market.ets` 的 `comparePane()` 只有 `.layoutWeight(1) + .aspectRatio(previewAspect())`：
高度 = 半屏宽 ÷ 比例，**没有上限**，屏越宽图越高，2.2 倍是纯几何结果。

`components/MaterialDetailSheet.ets` 是编辑器里的「!」弹层，大图固定 `HERO_H = 168vp`，
不是本次驳回页，无同类问题。

## 3 改法

- 新增常量 `REF_PHONE_W = 360`（最窄手机宽度）与 `compareMaxH()`：
  `paneW = (360 − 16×2 − 8) / 2 = 160vp`，`CAP = ⌈160 / previewAspect()⌉`。
- `comparePane` 增加 `.constraintSize({ maxHeight: this.compareMaxH() })`。
- 3:2 胶片/相纸 CAP = 107vp；竖幅边框（1/1.492）CAP = 239vp —— 按比例取值，避免固定 120vp
  把边框压成一条。宽度仍由 `layoutWeight(1)` 撑满，窄屏不触顶、宽屏触顶。
- 两图仍等宽等高、间距 `COMPARE_GAP`、圆角 `RADIUS.card`、「原图/成片」标签位置均未改。

## 4 数学验证（density 3.0，比例 1.49786）

| 口径 | 折叠态 H1 | 展开态 H2（改后） | 倍数 |
|---|---|---|---|
| 审核控件实测反推（W1=159.27vp，W2=350vp） | 319px = 106.33vp | 321px = 107vp（CAP） | **1.006** |
| 题目屏宽口径（1100px / 2175px） | 108.89vp → 卡到 107vp | 228.33vp → 卡到 107vp | **1.000** |

改前对应倍数分别为 2.197 / 2.097，改后均 ≤ 1.006 ≤ 1.2。

## 5 全仓风险清单（3 条）

| # | 位置 | 风险 | 状态 |
|---|---|---|---|
| 1 | `pages/S7Market.ets:1344` `comparePane` | 2.197×（本次驳回） | 已修 |
| 2 | `pages/S1Home.ets:1122` / `:1154` 首页卡片 `aspectRatio(1)` | 360vp 单卡 76vp → 展开 167vp ≈ 2.2× | 待办 |
| 3 | `pages/SampleMatrixPage.ets:228` / `:239` 矩阵单元 `aspectRatio(1.5)` | 列宽随屏宽，同量级 | 待办 |

安全项：`MaterialDetailSheet`（168 固定）、`FilmSheet`（148/112 固定）、`PaperSheet`（80 固定）、
`OnboardingPage`（232 / 72×90 固定）、`S7Market` 缩略图（56 / 34 固定）、
About / Privacy / EditorGuide（无 Image）、`S2Editor`（按要求不动，本就不用 aspectRatio）。

## 6 门禁

- `bash engine-ohos/tests/arkts/run.sh` → 83 passed / 0 failed / ALL OK
- `python engine-ohos/scripts/check-ui-compliance.py` → 44 处图标 · FAIL 0 · PASS
- 真机 `uitest dumpLayout` 待打包后补（本轮不构建）。

## 7 结论数值

H1 = 319px（106.33vp，折叠态）
H2 = 321px（107vp，展开态，被 CAP 卡住）
倍数 = 321 / 319 = 1.006（≤ 1.2 ✅）
CAP 推导：单图宽 160vp ÷ 1.49786 = 106.82 → ⌈⌉ = 107vp
风险清单：共 3 条，已修 1 条，待办 2 条（首页卡片、样本矩阵）
改动文件：`pages/S7Market.ets`（+ 常量 + helper + 1 行约束）
文档：`doc/05-开发文档/127-折叠屏图片高度合规.md`
未构建 / 未改版本号 / 未动引擎与 `S2Editor.ets`
