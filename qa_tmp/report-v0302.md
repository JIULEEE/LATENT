# v0.30.2 修复报告：HDS 玻璃标题条塌高 + 列表不避让 + 无模糊

真机：`2NP0224A10015764`（HBN-AL00，OpenHarmony-7.0.0.111，API 26，1260×2844，密度 3.375 px/vp）
包：`versionCode 3002` / `versionName "0.30.2"`（`app/AppScope/app.json5`）
验收状态：加载项「沉浸全屏」= 关（除 §3 最后一行专门测的开态）

---

## §1 根因（为什么 57px）

先把四个数测出来（v0.30.1 那次真机态 vs 现在）：

| 量 | QA 报的坏态 | 现在（栏可见） | 现在（栏隐藏=沉浸全屏开） |
|---|---|---|---|
| 状态栏底（`WindowScene` 底 / 页面根 y） | 132 | 131 / **132** | 0 / **0** |
| TitleBar top | 132 | **132** | **0** |
| TitleBar 高 | **57px（17vp）** | **185px（54.8vp ≈ 56vp）** | **189px（56.0vp）** |
| 首内容 y | 132（= 条顶，完全没避让） | 344（首页）/ 317（内容容器顶） | 189 |

三条独立的病，根因都在「HDS 标题条的安全区契约」上：

1. **塌高 57px = HDS 把状态栏那 39vp 从 56vp 条高里扣掉。** 这条路径就是
   `HdsNavigationTitleBarOptions.avoidLayoutSafeArea: false`：`true` 时条子自己吃掉状态栏、
   保持 56vp；`false` 时条子“让开安全区”却又只从 56 里减，剩 17vp，子元素按 56vp 排布 ⇒ 全被裁。
   v0.30.1 代码里写的是 `true`，真机却仍是 17vp，说明**「窗口是不是 edge-to-edge」这个前提在运行期会变**：
   同一个包里我实测到过页面根 `[0,132]`（安全区已下移）和 `[0,0]`（edge-to-edge）两个世界，
   两者和 `avoidLayoutSafeArea` 的四组组合里只有 `true` 能给 56vp（13 组 dump 见 `qa_tmp/p-imm*.json`、
   `qa_tmp/m2*.json`）。所以这个值必须是常量 `true`，不能跟着某个开关漂。
2. **列表不避让 = 标题条是“浮”在内容上画的。** v0.30.1 让每个页面自己加
   `padding({ top: glassBarInset() })`（103vp = 状态栏+56+8）。静止时看着对，**一滚动 padding 就滚走了**，
   内容直接穿到条子底下；而本机 HDS 磨砂压不住内容（见 §4 probe 截图），于是就是用户看到的「字叠字」。
   页面自己算状态栏这条路是死路：窗口世界一变（根 132 ↔ 0）它必错，而且它管不到“滚动之后”。
3. **无模糊 = 材质在，但强度不够，且罩子伸得太长。** `systemMaterialEffect: IMMERSIVE + EXQUISITE`
   与 `scrollEffectType: IMMERSIVE_GRADIENT_BLUR` 一直在（关于页 dump 里 `液态玻璃 types=1 · immersive=1`），
   probe 截图证明它**真的在糊**，但 `blurRadius` 太小：整块黄色胶片缩略图糊完依然是亮黄块，
   正文糊完依然可读 ⇒ 用户判断「只有压暗、没有模糊」是对的。另外 `maskExtraHeight` 默认 32vp 让
   渐隐罩伸出条子下沿 108px（v0.30.1 的 mask `[0,132][1260,425]` = 条 185 + 108），
   那一段正好把“条下第一行内容”压暗 —— 这就是“条下压暗”的第二来源。

结论：**不能再靠页面手算 + 靠材质遮住内容**。正确做法是让 HDS 自己把条高从内容区扣掉
（`enableComponentSafeArea: true`），内容容器顶边 = 条底，滚动也翻不上去。

---

## §2 改法（全部在 `app/`，共 2 个文件）

### 2.1 `app/entry/src/main/ets/components/GlassTopBar.ets:186-187`

```ts
avoidLayoutSafeArea: true,
enableComponentSafeArea: true
```

- `avoidLayoutSafeArea: true`：条子吃状态栏、保 56vp（塌高的解药）。
- `enableComponentSafeArea: true`：**本次关键**。HDS 把条高从内容区扣掉，`HdsNavigation` 里的
  Scroll 容器顶边直接落在条底（真机 dump `[0,317][1260,2844]`），滚动内容的绘制被裁在 317 ⇒ 永远压不到标题。
- 没有动 `hideBackButton` / `titleMode(MINI)` / `ignoreLayoutSafeArea(TOP)`：条子的挂法不变，
  首页与 8 个二级页的返回钮/菜单按钮坐标都还在条内（§3）。

### 2.2 `GlassTopBar.ets:92-99` `glassBarInset()` 103vp → 8vp

```ts
export function glassBarInset(): number {
  return GLASS_BAR_BREATH;   // 8vp
}
```

HDS 已经让出 56vp 了，页面再补状态栏就是双份：去掉之后首内容从 661px 回到 344px
（多出来的 344px 正是原来那 103vp）。这一个函数被 11 个挂点共用（8 个页面 + 市场页的 list spacer +
设置页的 `top: showHeader ? glassBarInset() : 0`），所以**页面文件一行都没改**。
`GLASS_BAR_INSET` 常量同步成 `56+8`（`GlassTopBar.ets:70`），注释里 v0.29.0/v0.30.1 的两段旧结论
都标了「已作废」，避免下一个人照着旧注释改回去。

### 2.3 `GlassTopBar.ets:141-152` `maskExtraHeight: 0`

`originalStyle` / `scrollEffectStyle` 两处 `backgroundStyle` 都加 `maskExtraHeight: 0`：
罩子收到正好等于条高（真机 mask `[0,132][1260,317]`，v0.30.1 是 `[...][1260,425]`），
条下第一行不再被压暗，磨砂的边界就是一条硬边。

### 2.4 清理排查用的临时开关

- `GlassTopBar.ets:71-72`：删掉 `TITLE_BAR_MODE_KEY` / `titleBarMode()` 与四组参数分支；
  顺手删掉已无人引用的 `FALLBACK_STATUS_VP`。
- `app/entry/src/main/ets/entryability/EntryAbility.ets:116`：删掉 `--ps titleBarMode N` 的 want 解析分支。
- `EntryAbility.ets:221`：避让区日志改成整数 px/vp 双打（原来 `%{public}s` + `toFixed` 在这台机器的
  hilog 上被打成 `top=}f`，取不到数；改完能直接读到 `topPx=132 topVp=39`）。

---

## §3 八页四数表 + 截图（`-t 2NP0224A10015764`，`uitest dumpLayout`）

判定式：**条底 = 条顶 + 条高 = 317**；要求「首内容 y ≥ 条底 + 8vp（27px）= 344」，
以及「滚动后条下第一条内容 y ≥ 条底」。「内容容器顶」是 HDS 给 Scroll 划的框，
滚动后框顶仍是 317 ⇒ 内容画不上去。

| 页面 | 状态栏底 | 条顶 | 条高(px / vp) | 内容容器顶 | 首内容 y | 首内容 | 截图 |
|---|---|---|---|---|---|---|---|
| 首页 | 131 | 132 | 185 / 54.8 | 317 | 344 | 第一张照片卡 | `f302-1-home.jpeg` |
| 市场 | 131 | 132 | 185 / 54.8 | 317 | 344（spacer 317–349）→ 361 | 「胶片/相纸/边框」chip | `f302-2-market.jpeg` |
| 市场·滚动后 | 131 | 132 | 185 / 54.8 | 317 | 349 → 400 | 「Kodak Portra 800」行 | `f302-2b-market-scrolled.jpeg` |
| 设置 | 131 | 132 | 185 / 54.8 | 317 | 438 | 「导入与显示」分节头 | `f302-3-settings.jpeg` |
| 设置·滚动后 | 131 | 132 | 185 / 54.8 | 317 | **317** | 「编辑界面说明」被裁在条底 | （dump `p-set2.json`） |
| 关于 | 131 | 132 | 185 / 54.8 | 317 | 371 | 「潜影」logo | `f302-7-about.jpeg` |
| 使用指南 | 131 | 132 | 185 / 54.8 | 317 | 344 | 首屏卡片 | `f302-4-guide.jpeg` |
| 编辑界面说明 | 131 | 132 | 185 / 54.8 | 317 | 344 → 398 | 首段说明文字 | `f302-5-edguide.jpeg` |
| 存储与清理 | 131 | 132 | 185 / 54.8 | 317 | 344 → 398 | 「已用 30 MB」卡 | `f302-6-storage.jpeg` |
| 引擎诊断 | 131 | 132 | 185 / 54.8 | 317 | 344 → 384 | 「引擎」分节头 | `f302-8-diag.jpeg` |
| 首页·多选态 | 131 | 132 | 185 / 54.8 | 317 | 344 | 菜单「全选/取消」落在 155–290，条内 | `f302-1b-home-select.jpeg` |
| 设置·沉浸全屏开 | 0 | 0 | 189 / **56.0** | 189 | 189 | 条子贴 y=0，内容跟着上移 | `f302-9-immersive.jpeg` |

排版复核（全部落在 `[132,317]` 条内，无一被裁）：

- 首页主标题 `[54,140][230,243]`、副标题 `[54,249][145,304]`；
- 首页右上「多选」：`SymbolGlyph [1098,182][1180,263]` = **81×81 px 正圆**（QA 报的 3px 高彻底恢复）；
- 二级页返回圆钮 `[54,155][189,290]`（135×135，整圆）、标题 `[216,152][487,231]`、右侧「刷新/跳过」`[990,155][1206,290]`；
- 沉浸全屏开：标题 `[54,12][230,115]`、条高 189px = 56vp 整。

四数脚本：`qa_tmp/four.py <dump.json>`（解析 bounds / 找条 / 找内容容器 / 找首内容），
原始 dump：`qa_tmp/r1.json r2.json f-market.json p-market.json p-market2.json p-set.json p-set2.json
p-about.json p-guide.json p-edguide.json p-storage.json p-diag.json p-sel.json p-imm2.json f-set.json`。

---

## §4 模糊 / 退化证据

1. 材质确实在：关于页 dump 里「液态玻璃」行 = `types=1 · immersive=1`
   （`hdsMaterial.getSystemMaterialTypes().length = 1`），`systemMaterialEffect`
   = IMMERSIVE + EXQUISITE，`scrollEffectType = IMMERSIVE_GRADIENT_BLUR`。
2. 模糊确实生效、但**强度压不住内容**：`f302-10-blur-probe.jpeg`（同一构建、临时把
   `enableComponentSafeArea` 退回 `false` 让内容穿到条下的对照图）。可以看到「Kodak Portra 400」
   的正文在条下被糊成一片（模糊在工作），但左边那块黄色胶片盒缩略图糊完依旧是亮黄块、
   标题“市场”与糊字仍然同屏可读 —— 这正是 QA 说的「只有压暗、没有模糊」。
   **这就是 v0.30.2 选择“不让内容穿到条下”而不是“加大模糊”的理由**：HDS 的 blurRadius 在本机
   不足以遮住彩色缩略图，靠模糊兜不住，只能把重叠本身去掉。
3. 因此最终形态 = 规范允许的退化形态：**条下没有任何内容可采样 ⇒ 磨砂条视觉上等同不透明深色条**
   （条底色 `rgba(0,0,0,0)` + 材质，页面底色 `#0B0B0C`），且 `maskExtraHeight: 0` 去掉了原来
   条下 108px 的压暗带。**没有加 1px 分隔线**：`HdsNavigationBackgroundStyle` 只有
   `backgroundColor / maskExtraHeight / blurRadius`，没有 border 字段，加分隔线得逐页画一条
   （11 处），与「不新增视觉元素」的取舍相比收益不大，留给需要时再做（见 §6）。

---

## §5 门禁（全绿）

| 门禁 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | `12 passed` / `printui: 21 passed, 0 failed` / `8 passed` |
| `python engine-ohos/scripts/check-invisibles.py .` | 没有不可见字符（exit 0） |
| `python engine-ohos/scripts/check-fr-table.py` | 检查 80 个引用，问题 0 个 |
| `python engine-ohos/scripts/check-market-data.py` | films 27/27、papers 7/7、frames 10/10 → **PASS** |

构建/安装：

```
bash engine-ohos/scripts/build-hap.sh --app            # BUILD SUCCESSFUL, verify-app success, HAP 内 .spv 44/44
hdc -t 2NP0224A10015764 install -r engine-ohos/dist/LATENT-v0.30.2-arm64-sign.hap   # install bundle successfully
```

构建互斥检查：动手前后 `ls -la --time-style=+%H:%M app/AppScope/app.json5` 都是 `19:44`（= 我自己
改版本号那次），期间没有其他子代理写 `app/`。

---

## §6 未验证 / 遗留

1. **QA 那个 57px 冷启动态没能复现**。同一份 v0.30.1 代码在我这里冷启动就是 185px；QA 抓到的
   57px 需要「窗口非 edge-to-edge + `avoidLayoutSafeArea: false`」两个条件同时成立，而这个前提我
   只在运行期观察到过漂移。现在的改法把两个参数都钉成常量，并在「根 y=132」与「根 y=0」两个世界里
   各测一次（185px / 189px），但如果真机还存在第三个世界（例如分屏、横屏、折叠展开），
   条高仍由 HDS 决定，不是我们能锁死的。
2. 分屏 / 横屏 / 折叠态未测（只测了竖屏全屏，栏可见与栏隐藏两种）。
3. `S2Editor` 顶栏仍走 `statusBarInset()` 手算（QA 未报问题，本次不动）。
4. HDS 磨砂强度没有继续调（`backgroundStyle.blurRadius` 只在 GRADIENT_BLUR 系生效，且加大也只是
   糊得更狠，不解决“内容不该在条下”）。若产品要求“看得见的磨砂”，需要自绘顶栏 + `backgroundBlurStyle`，
   属于设计层决策，未在本版做。
5. 1px 分隔线未加（理由见 §4.3）。
6. 截图说明：`f302-4/5/6/7/8` 取自几何参数完全相同的构建（最终包只是删掉了 §2.4 的排查开关，
   复测首页/市场/设置三页四数不变）；`f302-9` 是开「沉浸全屏」的取证态，测完已关回。

---

## 15 行摘要

1. 57px 根因 = HDS 把状态栏 39vp 从 56vp 条高里扣（`avoidLayoutSafeArea: false` 那条路径），
   而“窗口是否 edge-to-edge”在运行期会漂（页面根 132 ↔ 0 两个世界都实测到）。
2. 不避让根因 = HDS 标题条是浮层，页面自己加的 103vp top padding 一滚动就滚走。
3. 无模糊根因 = 材质在、但 `blurRadius` 压不住彩色缩略图，且 `maskExtraHeight` 默认让罩子伸出条下 108px。
4. 改法一：`GlassTopBar.ets:186-187` → `avoidLayoutSafeArea: true` + `enableComponentSafeArea: true`。
5. 改法二：`glassBarInset()` 103vp → 8vp（11 个挂点共用，页面文件零改动）。
6. 改法三：`backgroundStyle.maskExtraHeight: 0`（两处），去掉条下压暗带。
7. 改法四：删掉排查开关（`titleBarMode`）、避让区日志改成整数 px/vp。
8. 真机四数（栏可见）：状态栏底 131 / 条顶 132 / 条高 185px(54.8vp) / 首内容 344。
9. 真机四数（栏隐藏）：0 / 0 / 189px(**56.0vp**) / 189。
10. 8 页 + 多选态 + 沉浸态共 12 组 dump：内容容器顶恒等于条底 317，滚动后第一条内容 ≥ 317。
11. 首页「多选」图标恢复 81×81 正圆；二级页返回钮 135×135、标题完整。
12. 模糊证据：probe 截图证明材质在糊，但压不住内容 → 因此改为“内容不穿到条下”，
    条子视觉等同不透明深色条（规范允许的退化形态）。
13. 门禁：arkts 12 + printui 21/0 + 8 全过；invisibles / fr-table(80,0) / market-data 全 PASS。
14. 装包：`build-hap.sh --app` → `install -r dist/LATENT-v0.30.2-arm64-sign.hap` 成功（3002/0.30.2）。
15. 未验证：QA 的 57px 冷启动态未能复现、分屏/横屏未测、1px 分隔线未加（HDS 无 border 字段）。
