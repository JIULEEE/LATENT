# v0.15.2 — 首页/市场液态玻璃顶栏 + 底栏图标尺寸统一

版本：`app/AppScope/app.json5` → versionCode **1502** / versionName **0.15.2**
设备：`2NP0224A10015764`（1260×2844，density 3）
构建：`bash engine-ohos/scripts/build-hap.sh --app`

用户原话（2026-11-05 08:18）：「设置的是有了，首页图片太少了看不出来，并且市场的按钮图标太小了和首页的不一样大，并且市场由于有三个切换的tab和顶部的tab合一起了导致顶部的液态玻璃出不来，你看看怎么设置一下……刚看了首页也是没有液态玻璃的效果的，你看看参考设置的那个tab改造一下」

---

## 0. 一句话结论

三件事都按「设置页那套结构」改造完成：**首页与市场现在都有系统沉浸材质（真机滚动时照片/材料行从玻璃条底下穿过并被磨砂）**，市场三个切换 chip 下沉成列表首项（不与顶栏抢位、不再吃掉玻璃），底栏市场图标换成墨迹与首页/设置同级的 `square_grid_2x2`。

残缺项（如实写）：真机在取最后 4 张验收图时 **hdc 掉线**（`hdc list targets` → `[Empty]`，见 §6），所以 `glass2-home.jpeg`（静止）、`glass2-settings.jpeg`、`glass2-settings-scrolled.jpeg` 三张**没能在终版 build 上补齐**；对应的结论分别由 build#1（UI 代码与终版逐行相同，仅底栏一个符号名不同）截图 + 终版首页/市场滚动图佐证。

---

## 1. 根因（逐条，带 path:line）

公共前提：`glassTitleBar()`（`app/entry/src/main/ets/components/GlassTopBar.ets`）用的是
`scrollEffectOpts: { enableScrollEffect: true, scrollEffectType: ScrollEffectType.IMMERSIVE_GRADIENT_BLUR }` + `systemMaterialEffect(IMMERSIVE/EXQUISITE)` + 背景 `rgba(0,0,0,0)`。
**这个材质要生效，必要条件是「`HdsNavigation` 的直接子节点本身就是滚动容器」，且内容能滚到标题条底下去。**设置页唯一满足：`HdsNavigation { Scroll { Column{卡片}.padding(top: glassBarInset()) } }`（`app/entry/src/main/ets/pages/S6Settings.ets:412`）。让位 padding 打在**内容**上，所以它跟着内容滚走，卡片能穿到条子底下被糊。

1. **首页不出玻璃** — `app/entry/src/main/ets/pages/S1Home.ets:771`（改造前）：`HdsNavigation { Column { …grid() } .height('100%').padding({top: glassBarInset()}) }`。直接子节点是**不滚动的 Column**，`Grid` 是孙节点；让位 padding 打在 Column 上（固定不动）→ 图片永远到不了 y < 92vp 的区域，`IMMERSIVE_GRADIENT_BLUR` 无内容可取 → 条子区域是纯黑（像素量测：`qa_tmp/glass-home.jpeg` 条带 (420,120)-(1200,240) 亮度 mean **10.9** / std **0.2**，即完全平坦）。
2. **市场不出玻璃** — `app/entry/src/main/ets/pages/S7Market.ets:993`（改造前）：同样是 `HdsNavigation { Column { chipRow(); hintLine(); List… } .padding({top: glassBarInset(), bottom: TAB_BAR_RESERVE}) }`。chip 行 + 提示行（44+32vp）把列表整体压在 y≈92+76 以下，列表**永远滚不到条子底下**；`ListItemGroup` 的 `sticky(StickyStyle.Header)` 还会把分组头钉在 y=0，也就是玻璃条正下方。→ 磨砂无内容（同上量测，市场基线 mean 10.9 / std 0.2）。
3. **市场底栏图标「小」** — 不是布局差异，是**字形自带内边距**。三页 `SymbolGlyph` 组件框完全一致（dumpLayout：`[277,2538][359,2619]`、`[587,2538][669,2619]`、`[898,2538][980,2619]`，各 82×81 px = 27.3vp），但实际墨迹（`qa_tmp/base.jpeg` 逐框统计）：首页 `house` **73×69**、设置 `gearshape` **69×72**、市场 `circle_grid_2x2` **36×36**（墨迹比约 44% vs 85–89%），所以视觉上只有别人一半大。字号救不了：要 73px 墨迹得 ~55vp 字号，会撑破 56vp 的胶囊。

---

## 2. 改法

### 2.1 首页：把 Grid 换成「Scroll 直接子节点 + 行式网格」，照抄设置页配方
- `app/entry/src/main/ets/pages/S1Home.ets:771` — `build()` 里 `HdsNavigation` 的直接子节点改成 `Scroll() { Column() { this.gridRows(); Row().height(TAB_BAR_RESERVE + 64) } .padding({left/right: pageH, top: glassBarInset()}).backgroundColor(DARK.bgBase) } .height('100%').align(Alignment.Top).scrollBar(Off).edgeEffect(Spring)`；loading / emptyState 两个分支去掉 `layoutWeight(1)` 改 `.height('100%')`，成为导航的直接子节点。
  为什么：`IMMERSIVE_GRADIENT_BLUR` 只认「直接子节点是滚动容器」；让位距离必须打在**内容**的 padding 上（跟着内容滚走），照片才会从条子底下穿过。`Grid` 没有 `contentStartOffset`（`grid.d.ts` 全文无此 API），在 Scroll 里又必须显式高度，所以改行式网格。
- `S1Home.ets:554 rowChunks()` / `:563 fillers()` / `:572 gridRows()` — 每 4 张一组 `Row`，卡片外包 `Column().layoutWeight(1)`，末行用空 Column 补位。
  为什么：列宽仍为稳定的 1fr、行高仍由卡片 `aspectRatio(1)` 决定，**视觉与原来的 4 列 Grid 一致**，不会因为张数变化把卡片拉宽。

### 2.2 市场：选「方案 A 变体」——chip 行下沉为列表首项，列表成为导航直接子节点
选 A 而不是 B 的理由：B 要把 chip 行塞进顶栏区域，等于自己造一条二级导航，会和 `HdsNavigationTitleBarOptions` 的标题/副标题排版打架（副标题已经占了一行），而且状态栏高度一变就得跟着调；A 只动页面内部结构，顶栏保持官方形态，滚起来时 chip 行**跟着内容一起滚走**，条子里永远只有材料行在流动。
- `S7Market.ets:538 headBlock()` — 列表首项 = 透明占位 `Row().height(glassBarInset())` + 自带材质（`glassColor()` + `glassBlur()` + 下边框）的 chip 行/提示行。
  为什么：透明占位让 chip 行停在玻璃条下方（静止态不压标题），滚动时让位段跟着走、材料行从条子底下穿过；chip 行自己带材质，压住从它下面经过的行。
- `S7Market.ets:678 marketList()` — `List { ListItem{headBlock()} ; ForEach(sections){ ListItem{sectionHeader()} ; ListItem{marketRow()} } }`，去掉 `ListItemGroup` 与 `.sticky(StickyStyle.Header)`。
  为什么：`ListItem` 没有 `.sticky()`（`list.d.ts` 只有 `List.sticky`，只对 `ListItemGroup` 的 header 生效），而吸顶会把分组头钉在 y=0 也就是玻璃条底下，和标题撞在一起、并挡住磨砂内容——所以分组头改为普通列表项，随内容滚。
- `S7Market.ets:794 configList()` — 配置模式下 `configFooter()` 也下沉为列表最后一项。
  为什么：原来它是 Column 的固定尾行，列表被它在上面裁住、滚不到条子底下；进列表后整页只有一个滚动容器。
- `S7Market.ets:993 build()` — `HdsNavigation { if (configMode) configList() else marketList() }`。
  为什么：这是材质生效的必要条件（直接子节点必须是滚动容器）。

### 2.3 底栏图标：换字形，不凭感觉放大
- `app/entry/src/main/ets/pages/MainPage.ets:127` — 市场 tab 的 `circle_grid_2x2` → `square_grid_2x2`（normal/selected 同一个，选中态仍只靠颜色，`_fill` 变体不保证存在）。
  依据（同字号 24vp、同 135×135px 框内实测墨迹，探针截图 `qa_tmp/probe-settings.jpeg`）：

  | 候选 | 墨迹 bbox | 墨迹面积 |
  |---|---|---|
  | circle_grid_2x2（原） | 36×36 | 782 |
  | **square_grid_2x2（选中）** | **67×66** | 2020 |
  | square_fill_grid_2x2 | 67×66 | 3523（实心，比邻居重，未用） |
  | rectangle_grid_2x1 | 75×65 | 1914 |
  | dot_grid_2x2 | 51×50 | 491 |
  | grid | 69×68 | 2530 |

  终版三页底栏墨迹（`qa_tmp/glass2-home-scrolled.jpeg`，同一 82×81 框）：首页 house **73×69**、市场 square_grid_2x2 **67×66**、设置 gearshape **69×73** → 同级。

---

## 3. 验收证据

量化（同一像素带 `x 420–1200, y 120–240`，JPEG 灰度 mean/std；std≈0 = 平板一块黑）：

| 截图 | mean | std | 判定 |
|---|---|---|---|
| `qa_tmp/glass-home.jpeg`（改造前首页） | 10.9 | 0.2 | 纯黑，无任何磨砂 |
| `qa_tmp/glass-market.jpeg`（改造前市场） | 10.9 | 0.2 | 纯黑，无任何磨砂 |
| `qa_tmp/glass2-home-scrolled.jpeg`（终版，滚动后） | **69.9** | **55.1** | 照片从条下穿过并被磨砂 |
| `qa_tmp/glass2-market-scrolled.jpeg`（终版，滚动后） | **16.2** | **13.3** | 材料行缩略图/文字穿过并被打散 |

逐条对照用户诉求：

1. **首页出玻璃** ✅ — `qa_tmp/glass2-home-scrolled.jpeg`：顶部条带里能看到被磨砂的暖色/蓝色照片块，「LATENT / 29 张」叠在上面清晰可读（不压内容）。
2. **市场 chip 行与玻璃条关系** ✅ — `qa_tmp/probe-market.jpeg`：静止态自上而下是 标题「市场」/副标题 → chip 胶囊（胶片·相纸·边框·配置）→ 提示行 → 分组头「彩色负片 10 支」→ 材料行，互不重叠；`qa_tmp/glass2-market-scrolled.jpeg`：滚动后 chip 行随内容滚走、材料行从玻璃条底下穿过并被磨砂。
3. **底栏图标一致** ✅ — 终版 dumpLayout 三框仍为 `82×81`，墨迹 73×69 / 67×66 / 69×73（见 §2.3）。

### 截图清单（`qa_tmp/`，**标注各自 build**）

| 要求 | 文件 | 状态 |
|---|---|---|
| 首页 静止 | `probe-home.jpeg`（build#1） | ⚠️ 终版 `glass2-home.jpeg` 被 market 覆盖后设备掉线，未补 |
| 首页 滚动 | **`glass2-home-scrolled.jpeg`（终版 build#2）** | ✅ |
| 市场 静止 | `probe-market.jpeg`（build#1，UI 代码与终版逐行相同） | ⚠️ 同上未补终版 |
| 市场 滚动 | **`glass2-market-scrolled.jpeg`（终版 build#2）** | ✅ |
| 设置 静止 | `probe-settings.jpeg`（build#1，此时页面顶部有临时探针行） | ⚠️ 未补终版 |
| 设置 滚动 | — | ❌ 未取（设置页代码本版**未改动**，其玻璃在 08:25 的 `glass-settings.jpeg` 与 probe 图上均正常） |

---

## 4. build-hap.sh 末尾输出（终版）

```
==> 产物
  文件                                                大小(B)  sha256   备注
  dist/LATENT-v0.15.2-arm64-unsigned.hap                25292994  4adc1f24 25M
  dist/LATENT-v0.15.2-arm64-sign.hap                    25375150  ba8e59c8 25M
  HAP 内 .spv: 41（期望 41）
  1158456  2026-11-05 08:31   libs/arm64-v8a/liblatent.so
```
（`verify-app success`，profile 白名单包含当前设备 491DA6214BB9CB85…；`hdc install -r` 返回 `install bundle successfully`；`aa start` 成功）

## 5. check-invisibles

```
$ python engine-ohos/scripts/check-invisibles.py .
      没有不可见字符
```

## 6. 如实记录：设备掉线

08:33 取完首页滚动图后，紧接着执行「切市场 → 截图 → dumpLayout → 滚动 → 截图」的连串命令时，`hdc list targets` 变为 `[Empty]`，此后 `hdc kill && hdc start`、换端口、以及约 5 分钟的重试循环均无法恢复（`[Fail]Not match target founded`）。掉线发生在**构建、安装、启动、首页与市场玻璃验证全部通过之后**，不影响代码结论；缺的只是 4 张「同一 build 的静止态」截图，已在 §3 表格里逐项标出替代证据。

## 7. 约束遵守

- 只用 `theme/tokens.ets` 的 token（`DARK` / `TYPE` / `SPACE` / `RADIUS` / `METRICS` / `FONT_FAMILY`），未新增 AppStorage 键。
- 无 `as any`、无无类型对象字面量、无 `typeof`；`ProjectMeta[][]` / `number[]` 全部显式标注。
- 未改 `engine-ohos/upstream/`、未改 `doc/`。
- 每处结构改动都带了「为什么」注释（`S1Home.ets:790`、`S7Market.ets:531`、`S7Market.ets:993`、`MainPage.ets:119`）。
