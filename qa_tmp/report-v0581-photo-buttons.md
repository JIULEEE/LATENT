# report-v0581 照片浮钮 / 材料徽标 / 子切换（0.58.1）

> 日期：2026-11-16 · 版本 **0.58.1 / 5801** · FR-207
> 触发：用户真机截图（校样皮肤）——画布左上「图片信息」、右上「对比」浮钮背景发灰、图标看不清；材料卡「!」徽标不精致；随后追加「胶片/边框/相纸选中不明显」「配方库弹层底部一条灰」
> 设计口径：`design/18 §1.3`、`design/28-v0.58.1-照片浮钮.md`

## 1 现象与根因

| # | 位置 | 0.58.0 实际 | 问题 |
|---|---|---|---|
| 1 | `statsButton()` / `splitToggle()` | `backgroundEffect(glassEffect('roundBtn'))` + `backgroundColor(glassFill())` | 同一块半透明底染两次（浅色 0.58+0.58）再叠模糊，浅色照片上合成灰团 |
| 2 | 同上图标 | `DARK.overlayText`（给固定深色遮罩的固定浅色） | 浅色玻璃 + 固定浅图标，几乎看不见 |
| 3 | `materialHelpBadge()` | 双层玻璃 + `Color.White` + `textShadow` + 白描边 | 压浅色纸卡发糊，不够精致 |
| 4 | `materialTextSwitch()` | 选中 = `textPrimary` 字 + `textPrimary` 指示条 | 与正文同色，浅色档看不出选中 |
| 5 | `presetLayer()` 包装层 | 只有 `padding(bottom: safeBottomInset())`、无底色 | 安全区透出 `DARK.overlay` 遮罩，浅色档一条灰 |
| 6 | 编辑器顶栏返回/配方/撤销/重做/重置/导出圆钮 | `bgSurface` + **1.5vp `lineStrong`** | 浅色档 `lineStrong` 偏棕深灰，1.5vp 硬边突兀 |

## 2 改法

1. 照片浮钮/徽标统一**不透明主题面**：底 `DARK.bgRaised`、1vp `DARK.lineStrong` 外轮廓（选中 `accentInk`）、图标 `textPrimary` / 次要素 `textSecondary`；删除 `backgroundEffect`、`glassFill`、固定白字、白描边、`textShadow`。
2. 对比钮 ON/OFF 整套切换：左半/中线/右半三件套 + 圆边框，未选中 `textSecondary` + `lineStrong`，选中全 `accentInk`。
3. 材料「!」：`bgRaised` + `lineStrong` + `textSecondary` + `FontWeight.Medium`。
4. 材料子切换：选中字与 2vp 指示条改 `accentInk`，未选中 `textTertiary`；字重/行高/18 宽/44 热区/`tour_material` 锚点不变。
5. 配方库包装层补 `DARK.bgRaised` + `RADIUS.sheetTop` 顶圆角；`PresetSheet.ets` 内部不改。包装层 bounds 仅包住 sheet+safe 区，遮罩仍是全屏兄弟节点，点遮罩关闭逻辑不变。
6. 删除页面内已无引用的 `glassEffect` import。
7. 编辑器顶栏圆钮：底 `bgSurface` → `bgRaised`，描边 `1.5vp lineStrong` → `1vp lineSubtle`；禁用态透明底 + `lineSubtle`，宽度同步 1vp。尺寸/图标/热区/`tour_*` 锚点不动。

## 3 验收数值

### 3.1 对比度（四皮肤）

| 皮肤 | bgRaised | textPrimary | textSecondary | accentInk |
|---|---|---|---|---|
| 负片 | `#1B1B1E` | 14.70 | 6.71 | 7.97 |
| 暗袋 | `#221821` | 13.54 | 6.79 | 7.98 |
| 校样 | `#FDFBF6` | 16.84 | 7.32 | 6.88 |
| 灯箱 | `#FBFDFF` | 17.17 | 7.29 | 5.80 |

子切换（页面底 `bgBase`）：

| 皮肤 | 选中 `accentInk` | 未选中 `textTertiary` |
|---|---|---|
| 负片 | 9.12 | 7.63 |
| 暗袋 | 9.29 | 6.05 |
| 校样 | 5.87 | 4.72 |
| 灯箱 | 4.98 | 4.90 |

全部 ≥4.5。

### 3.2 门禁 / 测试

| 项 | 结果 |
|---|---|
| `check-ui-compliance.py` | 69 处图标 · **FAIL 0 · WARN 0 · PASS**（self-test 20/20） |
| `tests/arkts/run.sh` | **EXIT 0**（44 / 170 / 168 / 49 全 0 失败） |
| `theme-contrast.py` | 56 组 **ALL PASS** |
| `check-invisibles.py` | 0 |
| `check-fr-table.py` | 248 引用 · 0 问题（加入 FR-207 后复跑） |
| 色值字面量（编辑器页） | 22 → **18**，未新增 |

### 3.3 构建

| 项 | 结果 |
|---|---|
| `build-app-release.sh` | **RESULT: PASS**（签名验签 / arm64 / 符号 / 封面 / rawfile / UI 静态自检） |
| `LATENT-v0.58.1-arm64-sign.hap` | 26,132,638 B · `sha256 b1e6e9567f338dbf9c5a09c5520830f6fbcb31788c0fe9a1788710f0e00c9bd5` |
| `LATENT-v0.58.1.app` | 14,933,082 B · `sha256 57cc5a5dcee4d25c62ae094ae15a47a3aeafafdf3fd0dccf2c0613f929f223e0` |
| HAP 内版本 / shader | `module.json` = 0.58.1 / 5801；`.spv` **45/45** |

## 4 真机待验

- 四皮肤 × 亮/暗照片：信息钮、对比钮（开/关）、材料「!」。
- 浅色档材料子切换选中态；配方库底部安全区与遮罩点击关闭。
- 四皮肤顶栏圆钮：浅色档边框是否足够柔和、圆钮是否仍能从顶栏底色里分辨；禁用态（撤销/重做）是否区分得开。
- 深色两档 `lineStrong` 压近黑照片时轮廓偏融合（1.72–1.85），靠圆内 `textPrimary` 图标与 `bgRaised` 面保可辨。
