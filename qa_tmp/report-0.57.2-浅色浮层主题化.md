# report-0.57.2-浅色浮层主题化

> 日期：2026-11-16 · 版本 **0.57.2 / 5702** · 触发：用户截图反馈浅色主题下提示条、显影面板仍是黑底，按钮/弹框与皮肤割裂；外观选择器要求一排圆形色块
> 设计口径：`design/18 §1.4`（v0.57.2 修订）、`design/25-v0.57.2-浮层主题化.md`
> FR：**FR-201**

## 1 现象

| # | 位置 | 0.57.1 实际 | 浅色档后果 |
|---|---|---|---|
| 1 | 编辑器「显影中，完成后可继续调整」提示条 | `rgba(11,11,12,0.72)` | 浅色页面上一块黑条 |
| 2 | 编辑器画布中央「显影中」面板 | `#5C000000` + `textPrimary` | 墨字压黑底，≈1:1 |
| 3 | 编辑器三层自绘弹层遮罩 | `#66000000` | 未走统一遮罩 token |
| 4 | 首页批量 / 导入全屏进度 | `rgba(11,11,12,0.86/0.78)` + `text*` | 同上 |
| 5 | 市场菜单玻璃 | 四档固定深色 | 浅色主题仍是黑菜单 |
| 6 | 首页 / 关于 toast | `DARK.overlay` + 固定浅字 | 浅色主题下黑 toast |
| 7 | 教程 / 帮助按钮、打印滑杆读数 | 白 8% 底 / `#A0A0A6` / `#16FFFFFF` | 浅色下边界和刻度消失 |
| 8 | 外观选择器 | 两排文字 chip，四色点全同 | 换行、看不出配色差异 |

根因：0.57.1 把「全屏压暗遮罩」和「页面内浮层」合并成一条「overlay 永远深色」规则。

## 2 改法（两类分开）

1. **固定深色只留两类**：全屏压暗 `DARK.overlay`；压在照片/舞台上的标注（原图/成品、胶片种类、对比序号、勾圈、裁切遮罩）。其上文字 `overlayText/overlayTextDim`，强调保留 `DARK.accent`。
2. **页面内浮层跟皮肤**：提示条、toast、动作菜单、浮动按钮、进度面板、帮助徽标 → `DARK.bgRaised` / `bgSurface` / `glassFill()` + `text*` + `lineSubtle/lineStrong` + `accentInk`。
3. **玻璃 `overlay` 随皮肤**（`theme/glass.ets`）：深色档沿用 `rgba(24,24,26,0.55/0.92)`；浅色档取本皮肤 `bgRaised` 的 RGB，alpha 0.72（有材质）/ 0.92（无材质）。市场菜单文字由 `overlayText` 改回 `textPrimary/Secondary`。
4. **外观选择器**：一排四圆，44vp 圆（底 = 皮肤 `bgBase`，内点 = `accentInk`），圆下皮肤名；选中 2vp `accentInk` 环、未选中 1vp `lineSubtle`；每项 72vp 高、整项可点。

## 3 验收数值

### 3.1 门禁 / 测试（全部通过）

| 项 | 结果 |
|---|---|
| `check-ui-compliance.py` | 69 处图标 · **FAIL 0 · WARN 0 · RESULT: PASS**；`--selftest` **20/20**，耗时 0.6–0.7s（rule 19 收窄、新增 rule 20） |
| `tests/arkts/run.sh` | **EXIT=0**（各套件 44 / 170 / 143 / 49 全 0 失败；changelog 断言已同步 0.57.2） |
| `theme-contrast.py` | **56 组 ALL PASS** |
| `check-invisibles.py` | 0 不可见字符 |
| `check-fr-table.py` | 235 引用 · 0 问题 |

### 3.2 新浮层底色的对比度（四皮肤 × `bgRaised`）

| 皮肤 | bgRaised | textPrimary | textSecondary | accentInk |
|---|---|---|---|---|
| 负片 | `#1B1B1E` | 14.70 | 6.71 | 7.97 |
| 暗袋 | `#221821` | 13.54 | 6.79 | 7.98 |
| 校样 | `#FDFBF6` | 16.84 | 7.32 | 6.88 |
| 灯箱 | `#FBFDFF` | 17.17 | 7.29 | 5.80 |

### 3.3 色值字面量（每个文件只减不增）

| 文件 | 改前 | 改后 |
|---|---|---|
| `pages/S2Editor.ets` | 37 | **22** |
| `pages/S1Home.ets` | 14 | **10** |
| `pages/EditorGuidePage.ets` | 9 | **7** |
| `pages/S7Market.ets` | 6 | **4** |
| `pages/MainPage.ets` | 4 | **1** |
| `components/PrintSlider.ets` | 4 | **1** |
| `components/PresetSheet.ets` | 3 | **0** |
| `components/TourOverlay.ets` | 3 | **1** |
| `components/CompareSelectSheet.ets` | 1 | **1**（照片标注，token-exempt） |
| `components/ThemePicker.ets` | 0 | **0** |
| `pages/AboutPage.ets` | 2 | **0** |

剩余字面量均为：注释、照片/舞台标注（带 `// token-exempt`）、系统语义色（删除红 `#FF453A`、直方图 RGB、投影）、`CropOverlay` 裁切遮罩。

### 3.4 外观选择器布局

- 一排：`4 × 44 + 3 × 8 = 200vp` 固定占宽；360vp 屏每项 68vp、320vp 屏每项 58vp，均 ≥44×44。
- 单项 72vp = 44 圆 + 4 间距 + 11fp 文字；不再 wrap。

## 4 构建与产物

| 项 | 结果 |
|---|---|
| `build-app-release.sh` | **RESULT: PASS**（签名验签 / arm64 / 符号 / 封面 / rawfile / UI 静态自检） |
| `LATENT-v0.57.2-arm64-sign.hap` | 26,125,518 B · `sha256 273e5dc76dc2edc19eb89fea90920ebef74b9bffb7c68fe512306d059763ffa4` |
| `LATENT-v0.57.2.app` | 14,932,731 B · `sha256 05a7342a246f9137323019e6f9a03e3e2c9de0873f26be9576192efad3e83df2` |
| HAP 内版本 | `module.json` = versionName `0.57.2` / versionCode `5702` |

## 5 真机待验

- 四皮肤 × 编辑器：提示条、显影面板、直方图浮钮、分屏开关、三层弹层。
- 四皮肤 × 首页（批量/导入进度、toast）、市场（菜单/重命名）、设置（外观四圆）。
- 浅色档玻璃 `overlay` 在 HDS IMMERSIVE 材质下的实际 tint；模拟器无 Vulkan，按 AGENTS §2.5 不下最终结论。
