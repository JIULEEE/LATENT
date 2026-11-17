# LATENT v0.30.4 应用层修复报告（versionCode 3004 / versionName "0.30.4"）

真机：`hdc -t 2NP0224A10015764`，1260×2844，密度 3.375 px/vp。
产物：`engine-ohos/dist/LATENT-v0.30.4-arm64-sign.hap`（25,816,506 B，md5 `4603b6fb…`，与 hvigor 自动签名产物
`app/entry/build/default/outputs/default/latent-default-signed.hap` 完全一致；已用它 `hdc install -r` 重装并冒烟：
`qa_tmp/v304-FIN.jpeg` / `v304-FIN.json`，条 `[0,132][1260,317]`、首图顶 y=344、首页显示「潜影 / 7 张」）。
截图/取证脚本：`qa_tmp/v304.sh`（shot/tap/swipe/dump）、`qa_tmp/v304_texts.py`、`qa_tmp/v304_tree.py`、
`qa_tmp/v304_band.py`（条带像素）、`qa_tmp/v304_glass.py`（标题条/首行坐标）。

---

## §1 顶栏 = 真·液态玻璃（三条同时成立）

### 1.1 条高正确
`dumpLayout`：`HdsTitleBar [0,132][1260,317]` → **185px = 54.8vp**（需求 54–56vp）。
六页一致（同一 `glassTitleBar()`）：首页 `v304-E2-home.json`、市场 `v304-E2-mk0.json`、
设置 `v304-E2-st1.json`、使用指南 `v304-p-guide.json`、关于 `v304-p-about.json`、存储与清理 `v304-p-sto.json`。
标题文字 y=140–230（条 132–317 内），无裁切；首页 `content.menu` 的「多选」按钮
[1071,155][1206,290]（图标 [1098,182][1180,263]）、多选态「全选 `[747,155][963,290]` / 取消 `[990,155][1206,290]`」
完整落在条内，右边缘 1206 = 1260−54px(16vp)。

### 1.2 内容真的从条下穿过（像素证据）
`qa_tmp/v304_band.py`：条带 y132–317 灰度统计（纯色 → std≈0；实测有结构）：

| 页 | 截图 | mean | std | min/max |
|---|---|---|---|---|
| 市场（滚动后） | `v304-E2-mk1.jpeg` | 34.10 | 47.58 | 0 / 255 |
| 设置（滚动后） | `v304-E2-st1.jpeg` | 33.89 | 44.46 | 0 / 255 |

行均值也不平（市场 `49.2 47.5 50.8 47.7 60.3 58.7 49.1 29.9 …`），说明条带里是**被糊的内容**而不是色块。
肉眼证据：`v304-E2-mk1.jpeg` 条下能看到上一张卡片缩略图与「…Portra 160」文字被磨砂糊掉；
`v304-E2-st1.jpeg` 版本行 `v0.30.4 (3004)` 与上方一行文字压在条带内且模糊（该页内容文本实测 y=144–188，
落在 132–317 内 → 真穿透）。

### 1.3 是真材质（官方接口，不是假模糊）
`app/entry/src/main/ets/components/GlassTopBar.ets`：
- `:179-183` `style.systemMaterialEffect = { materialType: hdsMaterial.MaterialType.IMMERSIVE, materialLevel: hdsMaterial.MaterialLevel.EXQUISITE }`
- `:174-176` `scrollEffectOpts: withMaterial ? { enableScrollEffect: true, scrollEffectType: ScrollEffectType.IMMERSIVE_GRADIENT_BLUR } : { enableScrollEffect: false }`
- `:145` `const barBg = withMaterial ? 'rgba(0,0,0,0.00)' : GLASS_FALLBACK_BG;`（材质态底色全透明）
- `:207` `avoidLayoutSafeArea: true`；**不再传 `enableComponentSafeArea`**（默认 false）
- `:152-160` 去掉 `maskExtraHeight: 0`（它把磨砂罩高度收到 0 → 条变成完全透明，正是用户报的「没有液态玻璃」）
- `:108-110` `glassBarInset() = statusBarInset() + GLASS_BAR_TITLE_H + GLASS_BAR_BREATH` = 39.9 + 56 + 8 ≈ 103vp

参考实现 `D:/12423/Documents/project/tvbox_oh/GlintPlayer/src/main/ets/components/HdsChrome.ets:88-115`
就是这个组合（`avoidLayoutSafeArea:true` + 无 `enableComponentSafeArea` + `backgroundStyle` 只有 backgroundColor
+ `.bindToScrollable([scroller])`）；市场页照它加了 `bindToScrollable(this.configMode ? [configScroller] : [marketScroller])`，
设置页未绑也正常出磨砂（说明绑定非必需，保留无害）。

### 1.4 走过的弯路（写下来免得下次再踩）
v0.30.2 的 `enableComponentSafeArea: true` 虽然把条高稳住了，但它让 HDS 把条高从内容区扣掉 → 内容被裁在条底
→ 条子下面永远没东西 → 玻璃只剩色板。本版回到 `true/false`（条高 + 穿透），并用 `glassBarInset()` 的
padding 保证第一行不压在条上。**关键实测**：内容原点是**屏幕顶 (0)**，不是状态栏下沿(132)；
`dumpLayout` 的 `Scroll [0,132][1260,2844]` 只是窗口裁剪后的 bounds。早期把 `glassBarInset()` 写成常量 64
时首页首图落在 y=216（被条子糊掉一半），改成 `statusBarInset()+64` 后首图顶回到 **y=344** ✓。

---

## §2 市场分段 tab → 标题右侧竖排

`app/entry/src/main/ets/pages/S7Market.ets`：新增 `SEG_W=62 / SEG_H=28 / SEG_GAP=6 / SEG_COL_H=130 /
SEG_ACTIVE_BG='rgba(232,163,61,0.14)'`、`@Builder seg()`、`@Builder segColumn()`，删掉旧 `chip()/chipRow()`；
`headBlock()` = `Row{ height(glassBarInset()) spacer ; Row{ hint 文本(layoutWeight 1) + segColumn } }`。

真机（`qa_tmp/v304-F-market.jpeg` + `v304-F-market.json`）：
```
y=344-1206 x=997-439 Text 胶片      ← 选中态：琥珀底 + 琥珀字
y=459-1206 x=997-554 Text 相纸
y=574-1206 x=997-669 Text 边框
y=688-1206 x=997-783 Text 配置
y=541-997  x=0-585   Text 按分组列出全部胶片 · 勾选框 = 是否出现在编辑器   ← 与竖列上下居中
y=854-1116 x=54-898  Text 彩色负片    ← 列表首项（分组头）在竖列底 783 之下 71px
```
- 竖列盒 `[997,344][1206,783]` = 209×439px = **62vp 宽 / 130vp 高**；四段步进 115px（28vp 段高 + 6vp 间距）✓
- 首项 y=**854**，不被竖列遮挡 ✓；滚动后竖列随 headBlock 一起滚走（设计选择：竖列在条**下方**的内容流里，
  因为 HDS 标题条是画在内容之上的浮层，放进条带会被磨砂糊掉）
- 配置态：点「配置」→ 提示换成「拖动手柄调整顺序 · 勾选框决定是否出现在编辑器」、行首出现序号（`v304-market-cfg2.jpeg`）
- 未退化成 2×2 紧凑两列：竖排宽度 62vp 后仍留 997−54 = 943px ≈ 279vp 给标题/说明，不挤

---

## §3 多选删除 → 圆形垃圾桶 FAB

`app/entry/src/main/ets/pages/S1Home.ets`：删掉整条红色「删除 N 项」Button；新增 `TRASH_RED='#FF453A'`、
`@Builder trashFab()`（56vp 圆 / `borderRadius(28)` / `margin({right: SPACE.pageH, bottom: 28})`），
承载容器 `Row().justifyContent(FlexAlign.End).margin({bottom: TAB_BAR_RESERVE})` 仍挂原来的 `bindSheet`。

| 状态 | 证据 | 结果 |
|---|---|---|
| 选中 2 项 | `v304-sel3.jpeg` / `v304-sel3.json` | 红圆 `[1017.5,2264][1206.5,2453]`（189px=56vp）、白垃圾桶图标、白底红字角标「2」`[1159,2244][1227,2312]`；导入 `+` FAB 已隐藏 |
| 已选 0 | `v304-F-sel0.jpeg` | 灰圆 + 灰图标（`#7C8288`）、`enabled(false)`；点击后 `v304-F-sel0-after.jpeg` 像素完全一致（FAB 区 RGB 均值同为 27/27/29）→ 不可点、不弹窗 |
| 点圆 | `v304-g1.jpeg` | 弹 `ConfirmDialog` 风格 sheet：「删除 1 张照片？/ 原图、缩略图、配方和成片会一起删掉，不能恢复。/ 取消 · 删除」 |
| 确认删除 | `v304-delOk.json` | 照片 Image 数 8 → **7**，多选自动退出（顶栏回到「潜影」），`dist` 走 `deleteSelected()`→`deleteProject` 原逻辑 |

与胶囊的间距（dumpLayout）：圆底 **2453**；`TabBar` 外框顶 2506（间隙 **53px = 15.7vp**）、
胶囊 pill 顶（三个 Column）2519（间隙 **66px = 19.6vp**）→ 满足 ≥12vp。
为什么多让 28vp：`TAB_BAR_RESERVE`(88vp) 比底栏实际占位(100vp) 小 12vp，同坑位摆下去圆底会被胶囊压掉约 3vp
（旧红条被压掉一半就是这个原因）。

---

## §4 门禁

| 门禁 | 结果 |
|---|---|
| `engine-ohos/tests/arkts/run.sh` | 全绿：`30 passed, 0 failed` / `21 passed` / `rawGuard: all passed` / `splitMath: all passed` / `9 passed` / `13 passed` / `12 passed` / `printui: 21 passed` / `8 passed` |
| `engine-ohos/scripts/check-invisibles.py .` | 「没有不可见字符」 |
| `engine-ohos/scripts/check-fr-table.py .` | 「FR 表实现位置：检查 80 个引用，问题 0 个」 |
| `engine-ohos/scripts/check-market-data.py .` | `films 27/27 / papers 7/7 / frames 10/10`，`RESULT: PASS` |
| `hvigor`（`build-hap.sh --app`） | `BUILD SUCCESSFUL`；脚本末尾 `verify-app` 仍报 `ERROR - signedFile is invalid. / Check input signature hap false!`（旧账，见 §5），但 `dist/LATENT-v0.30.4-arm64-sign.hap` 已生成且与 hvigor 自动签名产物 md5 相同、真机安装成功 |

注：任务书里写的 `tests/arkts/run.sh` 在本仓库实际路径是 `engine-ohos/tests/arkts/run.sh`。

---

## §5 未验证 / 已知遗留

1. **二级页只逐页验了 3/8**：使用指南（`v304-p-guide.jpeg`，条 185px、「跳过」按钮 `[990,155][1206,290]` 完整）、
   关于（`v304-p-about.jpeg`，条 185px、标题 y=152–352 不裁）、存储与清理（`v304-p-sto.json`，条 185px、
   首内容 y=398）。其余 5 页（Onboarding / Privacy / Diagnostics / AboutDetail / SampleMatrix）**未逐页截图**，
   但代码级一致：每页各 1 次 `glassTitleBar(...)` 调用 + 各 1 处 `glassBarInset()` spacer，无页面级条高覆盖。
2. **首页无法用「滚到中间」证明穿透**：设备上只有 7 张照片，一屏装满、`Scroll` 内容高≈视口高，滚不动；
   穿透改用市场/设置两页证明（同组件同参数）。
3. **竖排 tab 不吸顶**：它在列表 headBlock 内，随列表滚走（设计选择，见 §2）。用户若要求常驻，需要改成
   页面级浮层 + 状态栏偏移，会长期盖住列表右侧 62vp，需要重新确认。
4. **`verify-app` 恒失败**：`hap-sign-tool.jar verify-app` 对 DevEco 自动签名产物报
   `signedFile is invalid / Check input signature hap false!`，但 `hdc install -r` 正常、设备白名单命中。
   属既有问题（`build-hap.sh:229-250`），本版未改脚本。
5. 只测了暗色主题（App 无亮色主题）；未测折叠屏/平板/横屏。
6. 删除链路实测删掉了设备上 1 张测试照片（8 → 7），现场数据因此变成 7 张。

---

## 15 行摘要

1. v0.30.4（3004）三件事全部真机落地：玻璃顶栏、市场竖排段选、垃圾桶 FAB。
2. 玻璃根因：v0.30.2 的 `enableComponentSafeArea:true` 把条高从内容区扣掉 → 内容穿不到条下 → 玻璃退化成色板。
3. 本版 `avoidLayoutSafeArea:true` + 不传 `enableComponentSafeArea` + 去掉 `maskExtraHeight:0`。
4. 材质走官方 `systemMaterialEffect` IMMERSIVE/EXQUISITE + `backgroundColor:'rgba(0,0,0,0.00)'` + `IMMERSIVE_GRADIENT_BLUR`。
5. 另一处坑：内容原点是屏幕顶(0)，`glassBarInset()` 必须含 `statusBarInset()`，共 103vp。
6. 条高 `HdsTitleBar [0,132][1260,317]` = 185px = 54.8vp，六个页面一致。
7. 穿透证据：条带灰度 市场 mean 34.10/std 47.58、设置 33.89/44.46（非纯色），截图可见条下内容被糊。
8. 首页首图顶 y=344，标题/菜单按钮（多选、全选/取消、跳过）均未被切。
9. 市场段选改竖排：列盒 `[997,344][1206,783]`（62×130vp），四段步进 115px，选中琥珀底+琥珀字。
10. 竖列与说明文本（y=541）上下居中；列表首项 y=854 不被遮挡；「配置」段切到配置态正常。
11. 多选删除：红条整条删除，改成 56vp 红圆垃圾桶 + 白图标 + 数量角标；导入 FAB 在多选态隐藏。
12. 未选中时圆置灰不可点（`enabled(false)`，点后像素无变化）；点击弹原 `ConfirmDialog`，确认后 8→7 张并退出多选。
13. 圆底 2453 vs 胶囊顶 2506/2519 → 间隙 15.7–19.6vp（需求 ≥12vp）。
14. 门禁：arkts 测试全绿、invisibles/FR 表/市场数据三脚本 PASS；`verify-app` 仍报旧的签名校验失败但装机能装。
15. 遗留：5 个二级页仅代码级一致未截图、首页一屏装满无法用滚动证明穿透、竖排 tab 不吸顶、只测暗色。
