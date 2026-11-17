# 编辑器参数区：高度 / 滚动 / 徽标遮挡修复（应用层）

- 设备：`2NP0224A10015764`（HBN-AL00，1260×2844 px，密度 3.375 → 逻辑高 ≈ 842.7vp）
- 构建产物：`engine-ohos/dist/LATENT-v0.30.7-arm64-sign.hap`（25 856 855 B，sha256 前 8 位 `4cfa7c61`，HAP 内 44 个 .spv）
- 版本号：未动（他人已把 `app/AppScope/app.json5` 抬到 `versionName 0.30.7 / versionCode 3007`，本次不参与改动）
- 唯一改动文件：`app/entry/src/main/ets/pages/S2Editor.ets`（并行代理的 `S1Home/S7Market/S6Settings/module.json5/EntryAbility/app.json5` 一律未碰）

## §1 真机数字对照（dumpLayout，px）

### 1.1 印相页签（用户抱怨的那一屏，单滑杆）

| 项目 | 改前 `d1-print.json` | 改后 `dq-tab1.json` | 判定 |
|---|---|---|---|
| 照片区 Column | 331 .. 2063（513vp） | 331 .. 1968（486vp） | 少 28vp |
| 底部操作区 Column | 2062 .. 2581（154vp） | 1968 .. 2582（182vp） | +28vp |
| infoRow（状态行） | Row 2109 .. 2190 | Row 2015 .. 2096 | 结构未变 |
| 徽标 `sRGB` / `LIVE 1600` | 2116 .. 2184 | 2022 .. 2090 | 高度不变（68px=20vp） |
| 参数区容器 | **Scroll** 2203 .. 2392，`scrollable=true`，内容名义 2185..2387（60vp > 视口 56vp，溢出 4vp） | **Column** 2109 .. 2393（84vp），无 Scroll 节点 | 不再滚动 |
| 参数内容实测高 | 60vp（溢出被滚掉 4vp） | 60vp（Column 2147..2350） | — |
| 标签行「曝光 相对中性 0.80×」 | 名义 2185..2238，**可见仅 2203..2238（顶部被裁 18px，「曝光」只剩 35px）** | 2147..2201 / 「曝光」2150..2201（51px 全可见） | 裁切消除 |
| 徽标行 → 标签行净空 | −3px（2184→2185，实际是负的：标签被顶到徽标底下） | **57px ≈ 16.9vp** | ≥6vp ✓ |
| 滑杆行（− / + 触控圆） | 2279 .. 2346 | 2242 .. 2309 | 44vp，完整 |
| chip 行 | Scroll 2392 .. 2581（56vp） | Scroll 2393 .. 2582（56vp，`scrollable=false`） | 未变 |
| 胶囊（五页签） | 2581 .. | 2582 .. | 未变 |
| 照片 Image 实际尺寸 | 1151 × 864 px（y 765..1629） | **1151 × 864 px**（y 718..1582） | 尺寸不变，仅整体上移 47px |

### 1.2 五个页签（改后，同一 build，`dq-tab0..4.json`）

| 页签 | 参数区容器 | 内容实测 | 徽标 y | 徽标→内容净空 | chip 行 / 卡片行 | 照片框 |
|---|---|---|---|---|---|---|
| 胶片 tab0 | Column 2109..2582（140vp，内含 List） | 卡片图 118vp + 名字 2533..2569 | 2022..2090 | 卡片行顶 2121 → 31px ≈ 9.2vp | chip 行高 0（本页签无） | 1151×864 |
| 印相 tab1 | Column 2109..2393（84vp） | Column 2147..2350 = 60vp | 2022..2090 | 57px ≈ 16.9vp | Scroll 2393..2582 | 1151×864 |
| 前期 tab2 | Column 2109..2393（84vp） | Column 2180..2315 = 40vp（switchRow） | 2022..2090 | 71px ≈ 21vp | Scroll 2393..2582 | 1151×864 |
| 边框 tab3 | Column 2109..2582（140vp，List） | 色卡 + 名字 2533..2569 | 2022..2090 | 31px ≈ 9.2vp | chip 行高 0 | 1151×864 |
| 相纸 tab4 | Column 2109..2582（140vp，List） | 相纸卡 + 名字 2533..2569 | 2022..2090 | 31px ≈ 9.2vp | chip 行高 0 | 1151×864 |

照片框：`Image` bounds = 1151 × 864 px（341 × 256 vp），宽高比 **1.332**（4:3，与该样片一致），改前改后**像素尺寸完全相同**，只是随参数区加高整体上移 47px（14vp）。

## §2 改法与公式 / 被否方案

### 2.1 根因
`aboutToAppear()` 里 `deckTotal = clamp(round(screenVp × 0.125), 112, 150)` → 842.7×0.125 ≈ 105 被夹到 112；减去 `DECK_CHIP_H = 56` 后参数区只有 **56vp**，而单个 compact `PrintSlider`（`components/PrintSlider.ets`：标签行 `.height(16)` + 滑杆行 `.height(44)`）需要 **60vp**。参数区又是 `Scroll` + `.align(Alignment.Bottom)` + `scrollEdge(Edge.Bottom)`，于是 4vp 溢出被滚出顶部 —— 正好把「曝光 相对中性 0.80×」这行送到徽标行底下。

### 2.2 实际改法（`S2Editor.ets`）
1. 常量（≈105-116 行）
   - `PARAM_SLOT_2H = 80`（最高一档 = `switchRow` 40 + `latitudeMeasureRow` 40）
   - `DECK_PARAMS_H = PARAM_SLOT_2H + 4` → **84**（60vp 单滑杆档上下各留 12vp）
   - `DECK_TOTAL_MIN = DECK_PARAMS_H + DECK_CHIP_H` → **140**；`DECK_TOTAL_MAX = 168`；`DECK_TOTAL_DEFAULT = DECK_TOTAL_MIN`
   - 删除 `PARAM_SLOT_H`
2. `aboutToAppear()`（≈581 行）：`deckTotal = min(168, max(140, round(screenVp × 0.15)))` —— **下限永远是装得下的 140**，比例只在 140..168 之间微调。本站 = 140。
3. 删除 `private deckScroller: Scroller`；`deckParams()` 由 `Scroll(scroller)` 改为**固定高度 Column**：`.height(this.deckParamHeight())` + `.justifyContent(FlexAlign.Center)` + `.clip(true)`，底 padding 仅参数页签留 2vp（卡片行页签本来就占满 deckTotal，再加会让内容溢出）。

### 2.3 高度公式（三种屏高怎么来的）
```
DECK_CHIP_H   = 56
DECK_PARAMS_H = 80 + 4 = 84                    // 双控件档 80，上下各 2
DECK_TOTAL_MIN= 84 + 56 = 140                   // 本期采用
DECK_TOTAL_MAX= 168
deckTotal     = clamp(round(screenVp * 0.15), 140, 168)     // 本站 842.7vp → 126 → 140
deckParamHeight() = (tab1|tab2) ? deckTotal - 56 : deckTotal  // 84 或 140
照片区高 colH  = 屏高 - 状态栏 - 顶栏 - deckTotal - 胶囊 ...   // deckTotal 每 +1vp，照片区 -1vp
availPhotoH()  = max(120, colH - 8 - (分屏 ? SPLIT_BAR_RESERVE : 0))   // S2Editor.ets:1761
photoW/H       = min(boxW, availPhotoH * ratio)（等比内缩，不会把照片压成条）
```
因为参数区由「按比例」改成「按内容下限」，在 700vp 左右的小屏上也会取 140（照片区相应变矮但等比缩放），在 900vp+ 的大屏上取到 168 上限。

### 2.4 被否方案
- **只把比例 0.125 调到 0.15**：842×0.15 = 126，仍被 `Math.max(112, …)` 放宽到 126 后减 56 = 70vp > 60vp 勉强够，但小屏（例如 700vp×0.15=105）会掉回 112 → 参数区 56vp，「曝光」行继续被裁。**根因是「比例」而不是「值」**，所以把下限改成内容推导出来的 140。
- **保留 Scroll，只把内容 `Align.Top`**：不裁顶部了，但底部 4vp 会被裁（滑杆行 44 → 40），且用户明确说「要不就让他不能动」，滚动条/滚动位移本身就是他抱怨的对象。
- **参数区按内容自适应高度（wrapContent）+ deckTotal 也自适应**：五页签高度会跳变（印相 60 / 前期 40），切换页签时照片区上下抖 —— 用户另一个诉求是「照片别动」，否掉。
- **给参数区加 `Scroll` 但 `scrollBar(BarState.Off)` + 默认滚到顶**：默认态看不出滚动条，但双控件档（80 > 84 差 4vp 也就罢了）以后加控件仍会静默裁字，不可验证。

## §3 证据（截图 + dumpLayout）

| 文件 | 内容 |
|---|---|
| `qa_tmp/dq-tab0.jpeg` + `dq-tab0.json` | 胶片：卡片行 + 状态行 + 徽标，无裁切 |
| `qa_tmp/dq-tab1.jpeg` + `dq-tab1.json` | **印相：主 bug 修复对照屏**，「曝光 ! 相对中性 0.80×」整行可见 |
| `qa_tmp/dq-tab2.jpeg` + `dq-tab2.json` | 前期：switchRow（颗粒）档 |
| `qa_tmp/dq-tab3.jpeg` + `dq-tab3.json` | 边框：色卡行 + 名字 |
| `qa_tmp/dq-tab4.jpeg` + `dq-tab4.json` | 相纸：相纸卡行 + 名字 |
| `qa_tmp/dq-tab2dense.jpeg` + `dq-tab2dense.json` | **最密一档**：前期 › 宽容度（switchRow 40 + 「一键测量场景/测量」40 = 80vp），徽标 2022..2090 → 内容 2113..2383（净空 23px ≈ 6.8vp），四段文字全可见 |
| `qa_tmp/d1-print.json`、`d1.json`、`d0.json` | **改前**同机 dump（旧 build，0.30.6 时期），§1 左列数据来源 |
| `qa_tmp/d307-{film,print,shoot,frame,paper}.json/.jpeg` | 与 dq-* 同一批文件的别名（验收命名要求）；注意并行代理也往 `qa_tmp/d307-*` 写，**canonical 副本是 `dq-tab*`** |

截图要点（肉眼复核）：印相/前期/边框三屏都能看到「状态行 → 徽标行 →（≳17vp 空白）→ 标签行 → 滑杆 / 开关 → chip 行 → 胶囊」，徽标不再贴着参数文字，文字没有被压住或削顶。

## §4 门禁

| 命令 | 结果 |
|---|---|
| `cd engine-ohos && bash tests/arkts/run.sh` | 全绿：`30 passed` / `21 passed` / `rawGuard: all passed` / `splitMath: all passed` / `9 passed` / `13 passed` / `12 passed` / **`printui: 21 passed, 0 failed`** / `8 passed` |
| `bash tests/printui/run.sh` | **不存在该目录**（printui 用例已在 `tests/arkts/run.sh` 里跑，输出 `printui: 21 passed, 0 failed`） |
| `python engine-ohos/scripts/check-invisibles.py .`（必须传 repo-root，否则只打印 usage） | `没有不可见字符` |
| `python engine-ohos/scripts/check-fr-table.py` | `FR 表实现位置：检查 86 个引用，问题 0 个` |
| `cd engine-ohos && ./scripts/build-hap.sh --app` | 成功，`LATENT-v0.30.7-arm64-sign.hap` 25 856 855 B，44/44 .spv |
| `hdc -t 2NP0224A10015764 install -r engine-ohos/dist/LATENT-v0.30.7-arm64-sign.hap` | `install bundle successfully`（**必须相对路径**，绝对路径会被 MSYS 拼成重复路径） |

## §5 未验证 / 风险

1. 只在一台机器（1260×2844，≈842.7vp 高）验证；公式对 700vp / 1000vp 屏高只是推算，未实机跑。
2. 「不许滚动」的验证方式是**结构性的**：参数区 dump 里已无 Scroll 节点，且内容 60vp < 84vp 视口；没有做「拖拽后位置不变」的像素级回归（当前内容本就装得下，即使有 Scroll 也不会动）。
3. 卡片行页签（胶片/边框/相纸）仍是 `List`，未来若某页签卡片增多，会出现内部纵向滚动 —— 那是卡片列表的分页语义，不是参数区滚动。
4. 并行代理会重装 HAP：本次截图批次已用「徽标 y == 2022」做 build 指纹校验（5/5 通过），但报告生成后被覆盖时 `d307-*.jpeg` 可能被他人脚本改写，请看 `dq-*`。
5. 本次五张验收截图都是**分屏关**（dump 里没有「原图/成品」标记）；分屏开启 + 缩略图带时 `availPhotoH()` 还要再减 `SPLIT_BAR_RESERVE`，那样照片会更小，未在最终 build 上逐页签覆盖该组合。

---

## 摘要（15 行）

1. 根因：`deckTotal` 由屏高比例算出后被夹到 112，参数区只剩 56vp，而一个 compact 滑杆要 60vp。
2. 参数区又是 `Scroll` + 底部对齐 + `scrollEdge(Bottom)`，4vp 溢出被滚出顶部。
3. 滚掉的正好是标签行 → 「曝光 相对中性 0.80×」被推在 `sRGB / LIVE 1600` 徽标底下。
4. 改法一：`DECK_PARAMS_H = 80+4 = 84`，`DECK_TOTAL_MIN = 84+56 = 140`（内容推导，不再是魔数 112）。
5. 改法二：`deckTotal = clamp(round(screenVp*0.15), 140, 168)`，本站取 140。
6. 改法三：删掉 `deckScroller`，`deckParams()` 改成固定高度 Column + 垂直居中 + `clip(true)`，**彻底不滚动**。
7. 照片区随之少 28vp（513 → 486vp），照片 Image 尺寸**完全不变** 1151×864（1.332），只上移 47px。
8. 改后徽标底 2090 → 标签行顶 2147 = 净空 57px ≈ 16.9vp（要求 ≥6vp）。
9. 最密档「前期›宽容度」（80vp 内容）净空 23px ≈ 6.8vp，仍 ≥6vp 且四段文字全可见。
10. 五页签 dump 全部通过：参数区 84vp（印相/前期）或 140vp（胶片/边框/相纸）。
11. chip 行 56vp、五页签胶囊、状态行位置、`!` 图标、分屏/直方图浮钮均未动。
12. 门禁全绿：arkts run.sh（含 printui 21 passed）、check-invisibles、check-fr-table。
13. 产物 `LATENT-v0.30.7-arm64-sign.hap`（25 856 855 B）已装真机并逐页签截图。
14. 版本号未动；未碰任何并行代理文件。
15. 未验证：其他屏高只给公式；设备被并行代理重装时看 `qa_tmp/dq-*` 而不是 `d307-*`。
