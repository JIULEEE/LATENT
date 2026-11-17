# 编辑界面说明页（EditorGuidePage）—— 应用层实现报告

产物：`engine-ohos/dist/LATENT-v0.32.0-arm64-sign.hap`（25,209,126 B，sha256 `66ccca21…`，构建时间 11-06 08:32:31）
源码：`app/entry/src/main/ets/pages/EditorGuidePage.ets`、`app/entry/src/main/ets/model/editorGuide.ets`

> 版本号说明：本代理**没有**改 `app/AppScope/app.json5`。开工时是 `0.30.7`，08:24 已由并行代理改为 `0.32.0 / 3200`，我的构建因此落在 `LATENT-v0.32.0-*` 名下 —— 报告按实际产物名记。
> 昨晚（11-06 00:01）的同类代理把页面写到了「结构齐了、没验证」的状态；本次做的是**收尾 + 补漏 + 验证**，见 §3/§4 的改动清单。

---

## §1 液态玻璃顶栏

代码路径（与 `pages/S6Settings.ets` / `pages/AboutDetailPage.ets` / `pages/DiagnosticsPage.ets` 同一套，无自创参数）：

```
HdsNavigation(this.navPathStack) {
  Stack() { swiper(); chipBar() }           // chip 条覆盖在 Swiper 之上
    .width('100%').height('100%')
}
.mode(NavigationMode.Stack)
.hideTitleBar(false)
.titleMode(HdsNavigationTitleMode.MINI)
.titleBar(glassTitleBar('编辑界面说明', `${guideEntryCount()} 条 · 左右滑动换分组`, this.hasImmersive))
.ignoreLayoutSafeArea(GLASS_SAFE_AREA_TYPES, GLASS_SAFE_AREA_EDGES)
.backgroundColor(DARK.bgBase)
```

- `hasImmersive = (AppStorage.get<number>('materialTypes') ?? -1) > 0` —— 与 AboutPage / DiagnosticsPage / S6Settings 完全同源（材质不可用时 `glassTitleBar` 内部走描边回退）。
- 内容让位：`Swiper` 每个分组页 `List` 的**第一个 item** 是空 `Row().height(glassBarInset() + CHIP_BAR_H + SPACE.s)`，不是给整页加 `padding` —— 这样卡片能滚到玻璃条底下被磨砂糊住（真玻璃的必要条件；`DiagnosticsPage` 用的是 `padding` 那套，本页要滚动+吸顶 chip，所以改用 spacer）。
- chip 条本身 `.margin({ top: glassBarInset() })` 且底不透明，**不**铺到玻璃条下方（否则条子底下永远是纯色，磨砂没内容可糊）。

**实测（dump）**：`HdsTitleBar [0,132][1260,317]`
- 高 `317-132 = 185 px`；本机 1260 px / 846 vp → 3.362 px/vp → **185/3.362 = 55.0 vp**（`glassBarInset()` = statusBarInset + 56 + 8，条子本身 55 vp，对得上）。

**实测（像素，`qa_tmp/guide1.jpeg` 行 132–317）**：

| 取样区 | mean | std | 列均值 std |
|---|---|---|---|
| 玻璃条整体（含标题白字） | 31.22 | **58.30** | 29.11 |
| 玻璃条上段 0–19 vp | 36.93 | 69.66 | 42.61 |
| 玻璃条下段 32–55 vp | 21.02 | 30.64 | 15.47 |
| 玻璃条右半（无文字） | 11.20 | **4.90** | — |
| 参照：chip 条下方纯底色（同图行 496–516） | 11.00 | **0.00** | 0.00 |

→ 纯色块的 std 是 0.00，玻璃条 58.30；去掉白字后右半仍有 4.90 的起伏（磨砂把底下的内容糊出了明暗），不是一块死色。

> 数据来源：`guide1.jpeg`（11-06 00:02，同一份 `GlassTopBar.ets`/`glassTitleBar` 调用）。本次改动没有碰顶栏相关代码，玻璃条行为不变；**新构建上的复测未做**（真机离线，见 §6）。

---

## §2 顶部分组 chip + 左右滑动

- chip 源 = `EDITOR_GUIDE`（6 组，`group.entries.length` 直接印在 chip 里）：界面与顶栏 8 / 胶片 2 / 印相 9 / 前期 17 / 边框 3 / 相纸 2。
- 选中态：底 `DARK.accent`（琥珀）+ 字色 `DARK.bgBase`（反白）+ 数字同色 0.72 透明；未选中 `DARK.bgRaised` + `DARK.lineSubtle` 描边。整条 `RADIUS.pill`，高 32，行高 `CHIP_BAR_H = 44`。
- 双向同步只有一个状态源 `@Local groupIndex`：
  - 滑 Swiper → `onChange(i)` → `groupIndex = i` → chip 变色；`onAnimationEnd(i)` 再 `syncChipScroll(i)` 纠一次。
  - 点 chip → `pickGroup(index)` → `groupIndex = index` → Swiper 的 `.index(this.groupIndex)` 变化带动翻页动画 + `syncChipScroll(index)` 把该 chip 滚到中间。

**本次修的一处真 bug**：昨晚用 `Scroll(this.chipScroller)` 装 chip，然后 `scroller.scrollToIndex(...)` —— ArkUI 的 `Scroller.scrollToIndex` 只对 **List/Grid/WaterFlow** 生效，`Scroll` 只有像素级 `scrollTo`。也就是说滑到第 5、6 组时 chip 行**不会**自动跟随，选中态跑到屏幕外（用户原话要求的「滑动时 chip 跟着走」只在 4 组内成立）。
→ 改成 `List({ space: SPACE.s, scroller: this.chipScroller })` + `.listDirection(Axis.Horizontal)` + `.alignListItem(ListItemAlign.Center)`，`ListItem` 包 chip，`scrollToIndex(index, true, ScrollAlign.CENTER)` 这才真的有效。

**实测（dump）**：chip 行 `[0,344][1260,493]` = 44 vp 高，左边界从 0 起、位置 = `glassBarInset()`（348 px / 3.362 = 103.5 vp ≈ statusBar 39.5 + 56 + 8）。
**实测（截图）**：`guide1.jpeg` 里 6 个 chip 中第 1 个「界面与顶栏 8」为琥珀选中，后面「胶片 2 / 印相 9 / 前期 13(旧值 13) / 边…」依次排列，第 6 个被裁在屏幕外 —— 这正是需要 `scrollToIndex` 跟随的原因。
**滑动到下一组 + chip 随动的真机复测未做**（真机离线，见 §6）。

---

## §3 卡片设计（图文并茂）

每条参数一张卡，固定五段，**没有纯文字墙**：

1. 标题行：`SymbolGlyph(guideVisual(name).icon)` **24 vp**（本次 18 → 24 vp，容器 34 → 40 vp 圆 + 琥珀 ghost 底 + 1 vp 琥珀描边）＋参数名 15 vp 主色。
2. 迷你示意（纯 ArkUI，无图资源，四选一）：
   - **滑杆类** `sliderFigure`：24 格刻度带（每 4 格加高到 10 vp，其余 5 vp），落在建议区间 `[lo,hi]` 的格子填琥珀 —— 一眼看出「常见值在尺子的哪一段」。本次按任务书补上**建议区间圆点**：带子上方 6 vp 圆点用两个 `Blank().layoutWeight()` 按 `(lo+hi)*50` 的比例压在区间中点（刻度带宽度随屏幕变，只有比例定位才永远压在正中）。
   - **开关类** `switchFigure`：「关」灰胶囊 ／「开」琥珀胶囊并排，当前默认态那侧描边更实。
   - **选择类** `choiceFigure`：一排选项格，`pick` 那格填琥珀 ghost + 打勾。格数**跟着数据走**（本次新增 `GuideVisual.slots`，缺省 5）：背印格式/字号/亮度画 3 格、背印位置画 4 格、胶片/片门/相纸画 5 格。
   - **按钮类** `actionFigure`：`图标 + 点按 ›` 的窄条。
3. 图注行：左「量程 0.80 – 1.20 ×」、右「建议 1.02 – 1.08」（滑杆类右侧用琥珀）。
4. 三段文案 `factLine(label, text, accent)`：`是什么`(灰) / `调大调小`(灰) / `建议`(琥珀，最后一个参数)。左列固定 52 vp 保证三段起笔对齐。
5. 卡底：`DARK.bgSurface` + `RADIUS.card` + 1 vp `DARK.lineSubtle`。

**与「!」弹框同源**：文案全部来自 `model/editorGuide.ets` 的 `GuideEntry(name, what, effect, advice)` —— `components/ParamHelpSheet.ets` 用 `findGuideEntry(name)`（含 `GUIDE_ALIASES` 别名表）取同一份，本页用 `EDITOR_GUIDE` 同一份。没有第二份文案。

**示意图标**：22 个 `sys.symbol.*` 全部对照过 SDK 清单 `toolchains/id_defined.json`（4027 个 symbol），查不到的 0 个（脚本见 §4）。新增 4 个背印图标：`textformat`（格式）、`arrow_up_left_and_arrow_down_right`（位置）、`textformat_size_square`（字号）、`sun_max`（亮度）。

---

## §4 覆盖计数（一致性证据）

`PYTHONIOENCODING=utf-8 python qa_tmp/guide_count.py`（脚本只读源码，解析 `EDITOR_GUIDE` 与 `GUIDE_VISUALS` 两份定义，再对照页面里的循环）：

```
分组数 (chip 数): 6
  界面与顶栏     8 条  … 胶片 2 条 … 印相 9 条 … 前期 17 条 … 边框 3 条 … 相纸 2 条
条目总数 END: 41
图形总数 VIS: 41 （去重 41）
图形重复键: 无
缺图的条目: 无
页面 ForEach(group.entries) 次数: 3 ｜ entryCard 调用点: 1 ｜ Swiper 组页循环: True ｜ chip 循环: 2
sys.symbol 使用 22 个：arrow_up_left_and_arrow_down_right arrowshape_up_to_line calendar camera
  camera_filters checkmark chevron_left chevron_right circle_dashed circle_grid_2x2 link moon movie rays
  slider_horizontal_2_square square_dashed square_grid_2x2 sun_max sun_min textformat
  textformat_size_square undo
SDK 清单里查不到: 无
RESULT: PASS
```

= **卡片数 41 == 条目数 41**，每组 chip 上的数字就是该组 `entries.length`，页面没有任何一处手写条数。
（任务书写的「应为 26」不是条目数：26 出自 `qa_tmp/report-v0260.md` §5.2 的「面向用户的键 26/26」。本页条目数在昨晚是 37，08:24 并行代理给「前期」补了 4 条背印细分项 → 41。）

**本次补的一致性问题**：08:24 `model/editorGuide.ets` 被并行代理加了 `背印格式 / 背印位置 / 背印字号 / 背印亮度` 4 条文案，但没加图 —— 这 4 张卡会退到 `FALLBACK_VISUAL`（通用按钮图），即 41 条只有 37 条有专属图。我已补齐 4 个 `GuideVisual`（位置/格数/pick 都对着 `S2Editor.ets` §2 的 `dateCornerIds()` 四角、`dateSizePresets()` 三档 0.7/1.0/1.6、`dateEvPresets()` 三档 1.5/3.5/5.5），41/41 对齐。

---

## §5 门禁

| 门禁 | 命令 | 结果 |
|---|---|---|
| ArkTS 单测 | `bash engine-ohos/tests/arkts/run.sh` | 全过：`delta 9 passed` / `13 passed (delta + clamp)` / `colorSpace 12 passed` / `printui 21 passed, 0 failed` / `paramsContract 8 passed`，`ALL OK` |
| 不可见字符 | `python engine-ohos/scripts/check-invisibles.py .` | `没有不可见字符`（exit 0） |
| FR 表 | `python engine-ohos/scripts/check-fr-table.py` | `检查 86 个引用，问题 0 个` |
| 构建 | `bash engine-ohos/scripts/build-hap.sh --app` | `BUILD SUCCESSFUL`（CompileArkTS 3.3 s 增量）；`verify-app: Digest verify result: true / Verify success`；产物 `dist/LATENT-v0.32.0-arm64-sign.hap` 25,209,126 B sha256 `66ccca21…`，HAP 内 `.spv` 44/44 |
| 安装 | `hdc -t 2NP0224A10015764 install -r …` | **未执行**（真机 08:20 起离线，见 §6） |

**踩坑记录（会影响别人）**：在 Git Bash 里 `export MSYS2_ARG_CONV_EXCL="*" MSYS_NO_PATHCONV=1` 之后再跑 `build-hap.sh`，`verify-app` 必失败：

```
ERROR - signedFile is invalid.
ERROR - Check input signature hap false!
ERROR - Write certificate chain error
```

原因不是包坏了 —— 关掉路径转换后，`hap-sign-tool.jar` 收到的是 `/d/12423/...` 这种 MSYS 路径，Windows 上解析不到文件。**同一产物** `cd` 到工程根、`unset` 这两个变量再跑，就 `Verify success`（本次实测两次对照）。所以：**build 用不带转换的环境，hdc 用带转换的环境。**

---

## §6 未验证 / 缺口

1. **真机全部未验（主缺口）**：08:20 起 `hdc list targets` 恒为 `[Empty]`，`Get-PnpDevice` 里也没有 HUAWEI/Harmony 设备（物理断开或关机/关调试），持续轮询到 **08:41** 仍未恢复。因此以下四类验收证据**没有新拍**：
   - 新构建的玻璃条 dump/pixels（现有数据是 00:02 同代码的旧图）；
   - chip 点选 + 滑到下一组时 chip 选中态随动；
   - 滑杆/开关/选择三类卡片的各一张截图（旧图只拍到「选择类 + 按钮类」两张卡）；
   - 滚到最后一组（相纸）的截图 + `install -r` 成功回显 + 装的是这一版（md5 比对）。
   一键补拍脚本已备好：`python qa_tmp/guide_evidence.py --install`（装包 → 比对 `base.hap` md5 → 进「设置 → 编辑界面说明」→ dump + 截图；设备回来后跑它即可）。本地产物 md5 = `df3a074853b1eaddc1a4a4935e9d47e9`（sha256 前缀 `66ccca21`），装完拿这个对 `md5sum /data/app/el1/bundle/public/com.latentfilm.app/base.hap` 就能证明「跑的就是这一版」，挡住并行代理重装造成的错图。
2. **Swiper 横滑 vs 内层 List 竖向滚动的手势竞争**未验证。理论上 `Swiper` 只认水平位移、`List` 只认垂直，但不排除 ArkUI 把水平 pan 全给 `List`（真机上手滑一次即可判定）。若不生效，退路是给 `List` 开 `.gesture(PanGesture)` 转发或改 `Tabs`。
3. **`List` 版 chip 行的实际 bounds / `scrollToIndex` 是否真的居中**未验证（08:32 才换成 List，设备已离线）。代码层面 `Scroller.scrollToIndex` 对 `List` 是受支持的 API，构建通过。
4. **`GuideVisual.slots` 的 3/4 格渲染**只过编译，没上屏看；`Blank().layoutWeight()` 的圆点定位在 `lo=hi=0` 的非滑杆条目上不参与渲染（只有 `VISUAL_SLIDER` 走 `sliderFigure`），无除零风险。
5. 并行代理在 08:21–08:23 改了 `S2Editor/S7Market/DiagnosticsPage/SampleMatrixPage`，我的构建把它们一起编进去了（编译通过）；本页行为不受影响，但产物里含别人的半成品 —— 谁最后出包记得重编。

---

## 摘要（最后 15 行）

1. 页面主体昨晚已完成（HdsNavigation + 玻璃条 + Swiper 分组 + 图文卡），本次是收尾验证，不是重写。
2. 顶栏与 S6Settings/AboutDetail/Diagnostics 同一套：`glassTitleBar(title, sub, hasImmersive)` + `ignoreLayoutSafeArea`。
3. 玻璃条实测 `HdsTitleBar [0,132][1260,317]` = 185 px = **55.0 vp**（3.362 px/vp）。
4. 玻璃条像素 mean 31.22 / std **58.30**（含白字）；右半无字区 std 4.90；参照纯底色 std **0.00** → 不是纯色块。
5. 修 bug：chip 行 `Scroll` → `List`，否则 `scrollToIndex` 对 `Scroll` 无效，滑到第 5/6 组时 chip 不跟随。
6. 新增 `GuideVisual.slots`（缺省 5）：背印格式/字号/亮度画 3 格、位置画 4 格，选择类不再一律 5 格。
7. 滑杆示意补上任务书要的「建议区间圆点」（比例定位，压在 `(lo+hi)/2`）。
8. 卡片图标 18 → **24 vp**（任务书 24–32 vp），容器 34 → 40 vp 圆。
9. 补齐 4 条背印细分项的专属图标（并行代理只加了文案没加图，否则退通用图）。
10. 覆盖计数 `qa_tmp/guide_count.py`：6 组、**条目 41 == 图形 41**、无重复键、无缺图、22 个 `sys.symbol` 全在 SDK 清单里 → PASS。
11. 门禁：`run.sh` 全过、`check-invisibles` 0、`check-fr-table` 0 问题、`build-hap.sh --app` 成功且 `Verify success`。
12. 产物 `dist/LATENT-v0.32.0-arm64-sign.hap` 25,209,126 B sha256 `66ccca21…`（版本号是并行代理升的，我没动 app.json5）。
13. 踩坑：Git Bash 带 `MSYS2_ARG_CONV_EXCL`/`MSYS_NO_PATHCONV` 跑 build 会让 `verify-app` 误报 `signedFile is invalid`；build 前必须 unset。
14. 未验证：真机 08:20 起离线（PnP 无设备），安装/截图/dump 全缺；横滑手势竞争、List chip 行 bounds 也未上屏确认。
15. 补拍脚本已就绪：`python qa_tmp/guide_evidence.py --install`；设备一回来即可补齐 §1/§2/§3 的真机证据。
