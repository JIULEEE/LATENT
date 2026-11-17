# report · 0.59.4 照片浮钮亚克力 + 引导按钮圆角统一

> 日期：2026-11-16 · 版本 **0.59.4 / 5904** · 触发：用户口头两条
> ① 「感叹号和信息以及对比按钮的背景我要那种亚克力版的那种材质的」
> ② 「现在的新手引导怎么又写的是正方形按钮有些是圆形按钮，都改成椭圆的那种」
>
> 规格先落：`design/18 §1.3`（浮钮行改写）、`§1.4`（新增 `acrylic` 档）、`§2`（kind 列表）、`§2.1`（第 6 条）。

---

## 1 亚克力（浮钮 / 徽标）

### 1.1 现象与根因

0.58.1 把三颗照片浮钮（画布左上「图片信息」、右上「对比」、材料卡右上「!」）改成
**不透明主题面**：`DARK.bgRaised` 实底 + 1vp `lineStrong` 描边。修的是当时更严重的
「双层染色发灰」（`backgroundEffect` 与 `backgroundColor` 对同一块底染两次，浅色档
0.58+0.58 合成灰块），但代价是这三颗钮变成了**一块实心膏药**——压在照片上完全不透，
与 App 其它玻璃件的语言断裂。用户这次要的正是「亚克力」质感。

### 1.2 改法（单层，参数全在 `theme/glass.ets`）

| 项 | 值 | 出处 |
|---|---|---|
| 机制 | **单层** `backgroundEffect` | `glassEffect('acrylic')` |
| 模糊半径 | `20` | `ACRYLIC_RADIUS` |
| 饱和度 | `1.4` | `ACRYLIC_SATURATION` |
| 亮度 | `1.04` | `ACRYLIC_BRIGHTNESS` |
| 染色 | 本皮肤 `bgRaised` 的 RGB + **alpha 0.80** | `acrylicFill()` / `ACRYLIC_ALPHA` |
| 描边 | 1vp `DARK.glassBorder`（6% 主文字色，只收边） | `acrylicBorderColor()` |
| 高光 | 无（全透明） | `glassSheen('acrylic')` |
| 额外模糊 | `BlurStyle.NONE`（`backgroundEffect` 已自带） | `glassBlur('acrylic')` |
| 页面上**禁止** | `.backgroundColor(...)`、`.backgroundBlurStyle(...)` | `design/18 §1.4` |

**alpha 为什么是 0.80 而不是 0.5–0.6**：钮压在**任意照片**上，底色不可预测。按最坏情况
（4 皮肤 × 5 极端照片底 = 20 组）算：

| 前景 | 用途 | 0.70 | 0.80 | 0.88 |
|---|---|---|---|---|
| `textPrimary` | 文字（「!」） | 5.02 | **7.16** | 9.42 |
| `textSecondary` | 图形 | 2.48 | **3.51** | 4.70 |
| `accentInk` | 选中图形 | 2.75 | **3.79** | 4.42 |

0.80 是「`textPrimary` 当文字 ≥4.5、其余当图形 ≥3.0」的共同解。0.88 才够让
`textSecondary` 当文字用（4.70），但那已经接近不透明、看不出亚克力。
**因此材料「!」的字形必须用 `textPrimary`**（原来 0.58.1 是 `textSecondary`）。

### 1.3 代码前后

```ts
// 改前（0.58.1）
.backgroundColor(DARK.bgRaised)
.borderRadius(BTN_ROUND / 2)
.border({ width: 1, color: DARK.lineStrong })

// 改后（0.59.4）
.borderRadius(BTN_ROUND / 2)
.backgroundEffect(glassEffect('acrylic'))          // 单层：自带染色
.border({ width: 1, color: acrylicBorderColor(), radius: BTN_ROUND / 2 })
```

「!」：`.fontColor(DARK.textSecondary)` → `.fontColor(DARK.textPrimary)`。

三处：`statsButton` / `splitToggle` / `materialHelpBadge`。

### 1.4 离线证据（`qa_tmp/theme-contrast.py`，新增 60 组）

```
## acrylic（亚克力 0.80 压在照片上；4 皮肤 × 5 照片底 × 3 角色）
  [PASS] acrylic/textPrimary on 纯白   #EDEDEF on #363639 =  7.16:1 (need >=4.5)
  [PASS] acrylic/textSecondary on 纯白 #9BA3A8 on #363639 =  3.51:1 (need >=3.0)
  [PASS] acrylic/accentInk on 纯黑     #8A5A10 on #C9CACC =  3.61:1 (need >=3.0)
  …
## acrylic 最差一组
  textPrimary   （文字/「!」，need >=4.5）  最差  7.16:1 @ safelight / 纯白
  textSecondary （图形，need >=3.0）        最差  3.51:1 @ negative / 纯白
  accentInk     （选中图形，need >=3.0）    最差  3.61:1 @ lightbox / 纯黑

共 116 组，FAIL 0 组
ALL PASS
```

照片底取 5 种极端：纯白 `#FFFFFF` / 纯黑 `#000000` / 亮黄 `#F5D000` / 深紫 `#2A1040` / 中灰 `#808080`。

**描边不承诺 3:1**：hairline 压任意照片在数学上不可能守住（实测 `lineStrong` 压纯黑 1.72、
压纯紫 1.38；`textPrimary@18%` 压纯紫 1.64）。所以描边只负责「收边」，形状辨识靠
0.80 的实底 + 模糊共同成立。这一条**真机验收**，不写进对比度结论。

---

## 2 圆角 bug（引导 / 教程按钮）

### 2.1 现象

用户：「新手引导怎么又写的是正方形按钮有些是圆形按钮」。模拟器截图
`qa_tmp/emu-shots/31-tour-0591.jpeg`（0.59.1 包）是直接证据：

| 控件 | 代码 | 渲染 |
|---|---|---|
| 教程气泡「跳过」 | `Button` + `.borderRadius(RADIUS.pill)` + `.border({w:1,c:lineSubtle})` | **直角块**（bounds 224×154，首行像素 x 恒为 115） |
| 教程气泡「下一步」 | `Button` + `.borderRadius(RADIUS.pill)`，**无 `.border()`** | 真胶囊（899→965 逐行收缩） |
| 材料页「边框 / 相纸」 | `Text` + `.borderRadius(PILL_R)` + `.border({...})` | **仍是圆角** |

### 2.2 根因

**ArkUI `Button` 的 `.border({...})` 不带 `radius` 会把 `.borderRadius()` 重置成 0。**
同一页的 `Text` 药丸带 `.border()` 仍是圆角 —— 所以这个重置是 `Button` 特有的，
不是所有组件的通用行为。这解释了为什么「有些是正方形、有些是圆形」：
同一排按钮里，带描边的方了，不带描边的还是圆的。

### 2.3 改法（8 处，全部 `Button` + `.border()`）

| 文件 | 行 | 控件 | 修法 |
|---|---|---|---|
| `components/TourOverlay.ets` | 392 | 跳过 | `.border({..., radius: RADIUS.pill })` |
| `components/TourOverlay.ets` | 413 | 上一步 | 同上 |
| `pages/OnboardingPage.ets` | 484 | 下一步 / 开始使用 | `RADIUS.control` → `RADIUS.pill`（无 `.border()`，纯造型） |
| `pages/AboutPage.ets` | 194 | 复制署名信息 | `.border({..., radius: RADIUS.control })` |
| `pages/S1Home.ets` | 1832 | 导入照片 | 同上 |
| `pages/S1Home.ets` | 2307 | 取消（批量） | 同上 |
| `pages/S7Market.ets` | 2595 | 加入我的配方 | 同上 |
| `pages/S7Market.ets` | 2611 | 导出文件 | 同上 |
| `pages/S7Market.ets` | 2624 | 分享 | 同上 |
| `pages/S7Market.ets` | 2641 | 删除配方 | 同上 |

（`S7Market` 4 处是同一段配方详情底栏的四个按钮。）

### 2.4 全仓扫描与「不改」的判定

`qa_tmp/radius-scan.py`：扫全仓 193 处 `.border(`。

```
**Button 链上 border 吃掉圆角（真缺陷）**: 0      ← 修完
非 Button 组件同形（实测不重置，仅备查）: 111
已恢复（border 之后又写 borderRadius）: 0
单边描边（圆角无关，跳过）: 18
```

**没有批量替换 111 处非 Button 站点**：模拟器截图已经证明 `Text` / `Column` / `Row` /
`Stack` 带 `.border()` 仍是圆角（材料页「边框 / 相纸」是同一张截图里的对照）。
按组件类型分类后真缺陷只有 `Button` 链，共 8 处，已全部修完。

---

## 3 门禁变化

### 3.1 `check-ui-compliance.py` 新增 rule 10（玻璃出口）

`design/18 §4` 早就写明 rule 10「`BlurStyle.` / `backgroundBlurStyle(` / `backgroundEffect(`
只许出现在 `theme/glass.ets` / `GlassTopBar` / `MainPage`」，但脚本从未实现（此前 grep 不到
任何 `backgroundEffect` 判定）。本轮补上，因为亚克力是第一个用 `backgroundEffect` 的页面级视觉，
不设闸门它会变成第四个各写各的模糊。

分两档（避免把历史债一次性算成本轮 FAIL）：

| 写法 | 级别 |
|---|---|
| `.backgroundEffect(<字面量>)` | **FAIL** |
| `.backgroundBlurStyle(<字面量>)` / 裸 `BlurStyle.X` | **WARN** |
| `.backgroundEffect(glassEffect('acrylic'))` | 允许 |
| `.backgroundBlurStyle(glassBlur('capsule'))` / `(this.capsuleBlur())` | 允许 |

结果：**FAIL 0 / WARN 1**。唯一 WARN 是 `EditorGuidePage.ets:189` 的历史自绘徽标
（`BlurStyle.COMPONENT_THICK` + 硬编码 `rgba(28,28,30,0.34)` + `.shadow()`），
属 0.5x 时代遗留，本轮不动那个页面，留作下一轮清理项。

### 3.2 门禁与打包数值

| 项 | 结果 |
|---|---|
| `check-ui-compliance.py` | 129 个 .ets · 69 处图标 · **FAIL 0 / WARN 1 / PASS** |
| `tests/arkts/run.sh` | exit 0，全 0 失败（changelog 44/44，版本断言改 0.59.4） |
| `check-invisibles.py .` | 0 |
| `check-fr-table.py` | 254 引用 · 0 问题（新增 FR-214 / FR-215） |
| `theme-contrast.py` | **116 组 · FAIL 0 · ALL PASS**（含新增亚克力 60 组） |
| 页面色值字面量 `S2Editor.ets` | **18 → 18**，未增 |
| `build-hap.sh --app` | BUILD SUCCESSFUL · ArkTS ERROR 0（仅历史 `getContext` 弃用 WARN） |
| `build-app-release.sh` | **RESULT: PASS** |
| `LATENT-v0.59.4-arm64-sign.hap` | 26,142,235 B · `sha256 22bf603e3d003a453adb9eed4b888cf5232de4b2ef5efa213b460354c1fb1665` |
| `LATENT-v0.59.4.app` | 14,943,468 B · `sha256 d2a49fe3359bbc6e5556da67a682b0ec6535b7837b34f97f94eed8413e3559a9` |
| HAP 内 SPIR-V | 45/45 · `spk_math_probe.spv` = `4aec9766f46ae7459f6939c30cf0ec3acca8767656ff99b85bf8874393fec388` |
| `verify-release.sh --submit` | **RESULT: PASS**（签名验签 / profile type=release / 证书链） |

引擎与 shader **未改**。

---

## 4 真机待验（必须补）

模拟器 GPU 精度自检不通过、照片区不渲染，以下结论**都不能**用模拟器下最终判定：

1. **亚克力观感**：四皮肤 × 真实照片下「透出一点画面」的程度是否合适；0.80 是否显得太实。
2. **暗部 / 深紫照片上的描边**：数学上 hairline 守不住 3:1（1.4–1.9），真机上是否「看不出边」。
3. **亚克力模糊在低端机是否掉帧**：`radius 20` 的 `backgroundEffect` 每帧重算，编辑器里三颗钮同时存在。
4. **圆角修复的实机复测**：教程「跳过 / 上一步」bounds 与圆角、引导页主按钮观感。
5. `EditorGuidePage` 历史徽标（WARN 1）的清理：需先决定它是否并入 `materialHelpBadge` 的亚克力语言。

---

## 5 与其它会话的边界

- 本轮独占 `pages/S2Editor.ets`、`components/TourOverlay.ets`、`pages/OnboardingPage.ets`、
  `theme/glass.ets`、`design/18`。收口后页面释放。
- **未动** `filmKindText` 与画布左下那枚 Text（fc 的 0.59.5 要删），也**未动**材料卡左下角的
  类型徽标 `filmKindBadge`（0.58.2 保留，与 fc 要删的是两处不同的东西）。
