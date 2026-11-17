# v0.35.1 · 材料市场去可见项上限 + 底栏高度减半

> 版本 **0.35.1 / 3501**（`app/AppScope/app.json5`）｜arm64 交付包 `engine-ohos/dist/LATENT-v0.35.1-arm64-sign.hap` **27,319,803 B**，sha256 前缀 `eb27839a`（unsigned 27,212,265 B / `de28efaa`）｜x86_64 侧载包同批（27,464,653 B / `fc5c43aa`）
> 设备：模拟器 `127.0.0.1:5555`（x86_64，1276×2848 px，密度 3.5 ⇒ 1vp = 3.5px）｜**真机未验**（`hdc list targets` 只有模拟器）
> 用户原话（m14710）：「市场的胶圈配置无法取消胶卷提示最多十二项，这个限制去掉吧相纸和边框看看也有这种限制没。然后现在首页、市场设置的那个tab 的高度太高了，我要低一半，修改一下」

---

## §1 上限排查表（用户问的「相纸和边框也有这种限制没」）

排查命令：`grep -rn "MAX_\|最多\|limit\|slice(0," pages/S7Market.ets services/marketConfig.ets model/marketData.ets`
结论先说：**数量上限只有一处，而且只对胶片生效**；相纸、边框都没有数量限流——它们低是因为「材料总数就少」和「未开放闸门」，不是被上限截断。

| # | 位置 | 命中内容 | 判定 | 理由 |
|---|---|---|---|---|
| 1 | `pages/S7Market.ets:60` | `const MAX_VISIBLE = 12;`（注释：卡片行超过 12 项用户就找不到当前那张） | **删** | 上限本体。卡片行本来就是横向可滚的 `List`，12 不是渲染/性能约束，只是当初对「用户会不会找不到」的猜测 |
| 2 | `pages/S7Market.ets:340` | `if (next.length > MAX_VISIBLE) { showHint(\`最多 ${MAX_VISIBLE} 项\`); return; }` | **删** | 勾第 13 支时的静默拒绝。勾选与取消勾选共用这一条路径，所以它同时挡两件事 |
| 3 | `pages/S7Market.ets:358` | `if (next.length >= MAX_VISIBLE) break;` | **删** | 「全选」的截断循环——勾到 12 就停 |
| 4 | `pages/S7Market.ets:365` | `if (usable.length > MAX_VISIBLE) showHint('最多 12 项，已勾前 12 项')` | **删** | 全选截断的提示文案 |
| 5 | `pages/S7Market.ets:66-68`（新注释）、`:347`、`:1485` | 注释里的「三道拦截…/最多 12 项」 | **改** | 注释必须与代码一致：改成「两道拦截（未开放 / 至少 1 项）」，并记下删除依据与用户原话 |
| 6 | `pages/S7Market.ets:1214` | `Text(\`${this.visible.length} 项显示 · 至少 1 项\`)` | **留** | 只是计数+下限说明，没有上限字样；`12` 已不再出现在这句里 |
| 7 | `pages/S7Market.ets#toggleVisible` 首段 | `if (!row.available) { showHint('未开放材料，v1.1 起可用'); return; }` | **留** | 「未开放」是内容闸门（勾了在编辑器里也选不了），与数量无关 |
| 8 | `pages/S7Market.ets#toggleVisible` 末段 | `if (next.length === 0) { showHint('至少保留 1 项'); return; }` | **留** | **下限**不是上限：一支都不剩等于给编辑器一张空卡片行。用户这次说的是「最多十二项」，没说下限 |
| 9 | `services/marketConfig.ets` | `MAX_` / `最多` / `limit` / `slice(0,` **零命中** | **无需改** | `visibleIds()` 只用 `canonicalIds` 兜底「至少 1 项」，没有排序截断 |
| 10 | `model/marketData.ets` | 同上**零命中** | **无需改** | 数据层不参与显隐决策 |
| 11 | `model/marketData.ets#MarketFrame` | **没有 `available` 字段** | **无需改** | 边框 10 条全部可勾、默认全勾，从来没有 12 项问题 |
| 12 | `model/marketData.ets#MARKET_PAPERS` | 7 条里 4 条 `available: false`（文案「v1.1 开放」） | **保留**（不是数量上限） | 相纸「全勾 7」实际只能勾 3：这是**未开放闸门**（UI 上 4 条 45% 透明 + 「未开放」徽标），不是「最多几项」。要放开 7 条得等相纸工艺数据齐（v1.1），与本批无关 |
| 13 | `pages/S1Home.ets:MAX_IMPORT = 9` | 导入上限 | **不动** | 与材料配置是两件事（一次导入的图片张数） |
| 14 | `design/10-材料市场-高保真稿/index.html:751,755` | `.slice(0,12)` + 「已选前 12 项」 | **删/改** | 原型稿也得跟着改，否则下一个人照原型又把上限写回去 |
| 15 | `design/10-材料市场-高保真稿/index.html:265,450,645` | 「多于 12 项会被拒绝」「最多 12 项」「n / 12」 | **改** | 同上 |

### 三类材料的实际上限

| 类 | 总数 | 可勾数 | 原 12 项上限是否管到 | 现状 |
|---|---|---|---|---|
| 胶片 `MARKET_FILMS` | **27**（彩色负片 10 / 曝光档别名 2 / 黑白负片 4 / 彩色反转 4 / 电影负片 5 / 印片正片 2） | 27（`available: true` 27 条、`false` 0 条） | **是**——27 > 12，被截到 12 | **无上限**，27 支全可勾 |
| 相纸 `MARKET_PAPERS` | **7**（彩色相纸 6 / 黑白相纸 1） | 3（`available: true` 3 / `false` 4） | 否——7 < 12，从来没被截过 | **无上限**；4 条未开放是 v1.1 闸门 |
| 边框 `MARKET_FRAMES` | **10**（135 画幅 3 / 120 画幅 7） | 10（无 `available` 字段） | 否——10 < 12 | **无上限** |

---

## §2 底栏 56 → 28vp

### 2.1 改动（`app/entry/src/main/ets/pages/MainPage.ets`）

| 常量/属性 | 改前 | 改后 | 说明 |
|---|---|---|---|
| `BAR_HEIGHT` | 56 | **28** | 用户要的「低一半」 |
| `BAR_BOTTOM_MARGIN` | 16 | **8** | 不减的话视觉上仍是一条厚条（胶囊离手势条太远） |
| `TAB_ICON_SIZE`（新） | （默认 24） | **18** | 胶囊内内容盒只有 20vp，24 会撑破 |
| `TAB_LABEL_SIZE`（新） | （默认 10） | **12** | 横排后高度不再是瓶颈，字号反而可以回到 12 |
| 底栏项布局 | `BottomTabBarStyle` + `SymbolGlyphModifier` 竖排 | **`@Builder tabItem()`：`Row({space:6})` 横排（图标 18 + 文字 12）** | 竖排物理放不下，见 2.2 |
| `TAB_BAR_RESERVE`（`pages/S7Market.ets:48`） | 88 | **64** | 胶囊顶 = 屏底 −(8 + 28 手势避让 + 28 高) = 64vp；用于详情面板底部 padding 与 hint 的 `padding({bottom: …})` |
| 与 `S2Editor` 共用常量 | 文件头注释「与 S2Editor 的底栏常量保持一致」 | **不再共用**（`S2Editor.ets:96` 仍是 `BAR_HEIGHT = 50`，未动） | 拆分是有意的：编辑器胶囊是另一套布局（含参数区/工具条），由 Sprint B1 单独维护；共用会让两边互相绑架 |

### 2.2 为什么竖排必须换掉（三次实测，不是猜的）

1. **第一版：只改数字**（`BAR_HEIGHT 28` + 图标 18 + 文字 8fp，仍用 `BottomTabBarStyle`）→ 胶囊高度 98px = 28vp ✓，但 `uitest dumpLayout` 里**三个 tab 完全没有 Text 节点**——竖排放不下，文字被整个丢掉。
2. **第二版：图标压到 14**（文字仍 8fp）→ 出现 `Text [281,2694][352,2708]`，高 **14px = 4vp**，截图 `qa_tmp/v351-bar-crop.png` 里是**半个字被切掉**（"首页/市场/设置"只剩上半截）。根因：`BottomTabBarStyle` 的内容盒 = 28vp − 上下各 4vp 内部 padding = **20vp**，`bar.padding({top:0,bottom:0})` 也去不掉；图标 14vp + 文字 8fp 需要 ≈ 25vp。
3. **最终版：横排**（`@Builder tabItem()`，`Row({space:6})` + 图标 18vp + 文字 12fp，`width('100%').height('100%').justifyContent(FlexAlign.Center)`，选中态 `_fill` 图标 + `DARK.accent`）→ 图标和文字**都完整**，且高度仍是 28vp。

### 2.3 实测（`uitest dumpLayout`，`qa_tmp/v351-home.json` / `v351-fr4.json` / `v351-settings.json`）

```
改后  TabBar          [113,2624][1163,2722]   → 高 98px  ÷ 3.5 = 28vp ✔
      tab 项容器      Column [155,2638][477,2708]  (70px = 20vp 内容盒)
      图标            [155,2642][477,2705]  63px = 18vp
      文字 "首页"     Text  [316,2649][401,2698]  49px = 14vp   （12fp，未被裁）
改前  胶囊 高 56vp = 196px；按同一公式换算 bounds ≈ [113,2498][1163,2694]
      （公式：y_top = 2848 − safeBottom 28vp(98px) − margin(16vp=56px) − 高(196px)）
      ★ 改前那版安装包已被覆盖，这行是换算值，不是本轮重测值
```

- **不裁切**：三个 tab 的图标（18vp）与文字（14px 行高）都在 20vp 内容盒内，截图 `qa_tmp/v351-home.jpeg`（缩图 `v351-home-small.png`）、`qa_tmp/v351-settings.jpeg` 目视无截断。
- **首页内容不被压**：最后一行卡片底 ≈ 2570 < 胶囊顶 2624 ✔。
- 三页截图：`qa_tmp/v351-home.jpeg`（首页）、`qa_tmp/v351-cfgend2-crop.png` + `qa_tmp/v351-tab2*.png`（市场配置）、`qa_tmp/v351-settings.jpeg`（设置，标题副行 `v0.35.1 (3501)`、「关于」行 `v0.35.1 · 3501`）。

---

## §3 市场配置实测

### 3.1 没有「最多 12 项」（UI 级）

胶片 / 相纸 / 边框三个页签的 dump 里 `grep -c 最多` **全为 0**；页头说明现在是「按分组列出全部胶片 · 勾选框 = 是否出现在编辑器」。
源码级：`grep -rn "MAX_VISIBLE" app/` **0 命中**（只剩注释里记录删除缘由的两行文字），`grep -rn "slice(0," pages/S7Market.ets services/marketConfig.ets` 0 命中。
`toggleVisible()` 现存两道拦截（未开放 / 至少 1 项），`selectAll()` 无 `break`、无截断。

### 3.2 27 项确实存得下（持久化级，最硬的一条证据）

从模拟器把应用偏好拷出来（`hdc file recv …/haps/latent/preferences/latent_market`，落 `qa_tmp/latent_market.bin`，16:36 写盘，即本次 v0.35.1 安装后）：

```
order_films   长度 = 27     kodak_portra_400 … kodak_2383, kodak_2393
hidden_films  长度 = 0
order_frames  长度 = 10     135,135_half,135_xpan,120_645,120_6x6,120_6x7,120_6x8,120_6x9,120_6x12,120_6x17
hidden_frames 长度 = 0
order_papers  键不存在（走默认 = 3 条可用相纸全勾）
```
即「胶片 27 支全在、无一隐藏；边框 10 支全在、无一隐藏」，写入与读回都不截断。

### 3.3 尺寸与分组（源码 + UI 双证）

- 胶片：27 支，页面上分组计数 `彩色负片 10 支 / 曝光档别名 2 支 / 黑白负片 4 支 / 彩色反转 4 支 / 电影负片 5 支 / 印片正片 2 支` = 27，滚到底最后一项是 `Kodak 2393`。
- 相纸：7 条，其中 4 条 45% 透明 + 「未开放」徽标（`Text [902,1369][1052,1426] 未开放`），可勾 3 条，全勾无提示。
- 边框：10 条，全部 ✓（`order_frames` 10 项、`hidden_frames` 空）。

### 3.4 诚实说明：交互级「勾满 27」没跑通

`uitest uiInput click/tap` 打在行尾勾选框上（例如边框「135 全画幅」的 `✓ [1175,699][1202,755]`，点 (1188,727)、(1150,690)）**不触发 `toggleVisible`**——✓ 不变化、无 hint、无日志。推测是行上 `PanGesture({ fingers: 1, direction: PanDirection.Vertical, distance: 2 })`（拖拽换序）把点击吃掉了。所以「一支一支勾满 27」这个动作只在**代码级 + 持久化级**被证明（§3.1/§3.2），**交互级留待真机手工补**（§5）。

---

## §4 门禁

| 门禁 | 命令 | 结果 |
|---|---|---|
| x86_64 侧载包 | `bash engine-ohos/scripts/build-hap.sh --app --abi x86_64` | BUILD SUCCESSFUL；`dist/LATENT-v0.35.1-x86_64-sign.hap` 27,464,653 B / `fc5c43aa`；安装并实测三页 |
| arm64 交付包 | `bash engine-ohos/scripts/build-hap.sh --app --abi arm64 --rebuild-engine` | BUILD SUCCESSFUL；sign 27,319,803 B / `eb27839a`，unsigned 27,212,265 B / `de28efaa`；`libs/arm64-v8a/liblatent.so` 1,412,784 B |
| 发货检查 | `bash engine-ohos/scripts/verify-release.sh engine-ohos/dist/LATENT-v0.35.1-arm64-sign.hap` | **RESULT: PASS**（0 FAIL）：`.spv` 44 / profiles 34 / 字体 5 / 光谱 blob 9,450,196 B / `versionName 0.35.1` + `versionCode 3501` + `bundleName com.latentfilm.app` / 权限 5-5 自检 + 2 项 system_grant / 含 arm64-v8a / 四个符号齐全 / 封面 胶片 27·相纸 7·相框 10 / rawfile 引用 400 失配 0 / 无不可见字符 / FR 表可解析 / 签名验签通过 / profile debug acls=0 |
| 不可见字符 | `python engine-ohos/scripts/check-invisibles.py .` | 「没有不可见字符」**exit 0** |
| FR 对照表 | `python engine-ohos/scripts/check-fr-table.py` | 「检查 128 个引用，问题 0 个」 |

> 备注：这台机器上 `verify-release.sh` 必须包一层 shim（脚本假设 `python` 看得懂 MSYS 的 `/tmp` 与 `/d/…`，而本机只有 Windows Python 3.8）：`qa_tmp/shim/python` 逐参 `cygpath -w` 后 `exec` 真 python，调用时 `PATH="$PWD/qa_tmp/shim:$PATH" TMPDIR="$PWD/qa_tmp/tmpvar" bash engine-ohos/scripts/verify-release.sh <hap>`。不加 shim 会得到 21 条假 FAIL（`grep: /tmp/tmp.xxx/.namelist: No such file`、`can't open file '/d/.../check-covers.py'`）。

文档同步：`doc/05-开发文档/70-材料市场与卡片配置.md` 新增 §10「v0.35.1：去掉可见项上限 + 底栏减半」（§10.1 原理由与四条反驳、§10.2 底栏四数 + `TAB_BAR_RESERVE`）、§6.4 常量表 `TAB_BAR_RESERVE 88→64`、§5 验收加一句；`design/10-材料市场与编辑器材料配置.md` §2/§4.4/§7/§11/§12 同步；`design/10-材料市场-高保真稿/index.html` 三处残留上限清掉；`doc/05-开发文档/11-真机测试清单.md:494`（M12）改为「勾满 27 不出现任何上限提示」；`doc/00-项目总览与路线图.md` 版本头 → v0.35.1 + 新版本条目；`grep -rn "12 项\|12项" doc/ design/` 现在只剩「说明它已被删除」的历史叙述。

---

## §5 未验证 / 遗留

1. **行内勾选框点不动**（§3.4）：模拟器上 `uitest uiInput click/tap` 无法触发 `toggleVisible`，疑为行内 `PanGesture` 抢手势。⇒ 「手动一支一支勾满 27 / 逐个取消」未做交互级验收，**建议真机补**（真实触摸与注入事件的差异在这里可能就是全部原因）。
2. **配置页尾部 footer 不在渲染树**（**预存在缺陷，与本次改动无关**）：`pages/S7Market.ets:1147` 的 `ListItem(){ this.configFooter() }`（含「全选」「恢复默认」「n 项显示 · 至少 1 项」）在 dump 里不存在——滚到胶片列表真正的末尾（最后一项 `Kodak 2393` @ `[294,2187][1038,2414]`）之后直接是 `[0,2470][1276,2848]` 的 `GlassBottomTail`，中间 56px 空白；`grep -c 全选` = 0；三个页签都复现。⇒ 所以「全选」按钮这轮根本点不到，`selectAll()` 的改动只能代码级验证。**建议单独开一条修**（`ListItem` 内 `Column` 高度塌陷）。
3. **`GlassBottomTail` 与新胶囊高度不匹配**（文件不在本批允许改动清单）：`components/GlassBottomTail.ets` 的 `GLASS_TAIL_HEIGHT = 108` 是按旧胶囊（100vp 顶）算的，胶囊现在顶在 64vp ⇒ 品牌尾巴文字 `Text [56,2705][1220,2750]` 与胶囊下沿（2722）**重叠 17px**，且页尾多出约 44vp 空白。不压内容，只影响观感；建议后续把 108 调到 ~64（`S1Home.ets:1573` 用同一常量算弹性间距，要一起看）。
4. **真机未验**：手边只有模拟器（`hdc list targets` 单台 x86_64）。底栏在真机的避让（手势条 28vp 假设）、字体渲染、触感都未验。
5. **改前 bounds 是换算值**：改前那版安装包已被覆盖，`[113,2498][1163,2694]` 由公式推算（见 §2.3 公式），不是同一轮重测。
6. **相纸 4/7 仍未开放**：这是 v1.1 工艺数据闸门，不是数量上限；本次只保证「能勾的都勾得满、不提示」。

---

## 摘要（12 行）

1. 12 项上限删的是**逻辑本身**：`MAX_VISIBLE` 常量 + 勾选越限拒绝 + 全选 `break` + 全选截断提示，四处全删，没改成更大的数字。
2. 排查结论：数量上限**全局只有这一处、且只对胶片生效**；`marketConfig.ets`/`marketData.ets` 零限流代码。
3. 相纸 7 条里 4 条是 `available:false`（v1.1 开放闸门），可勾 3；边框 10 条无 `available` 字段、全可勾——两者从来不是 12 项的受害者。
4. 保留下来的两道拦截是「未开放材料」与「至少保留 1 项」（下限，不是上限）。
5. 持久化证据：模拟器偏好 `order_films` 长度 **27**、`hidden_films` 空、`order_frames` **10**、`hidden_frames` 空。
6. 底栏 `BAR_HEIGHT 56→28`、`BAR_BOTTOM_MARGIN 16→8`，`S7Market` 的 `TAB_BAR_RESERVE 88→64`。
7. 竖排在 28vp 里放不下（内容盒只剩 20vp：文字节点先整个消失、压到 14vp 图标后仍被截半个字）⇒ 底栏项改**横排**自定义 builder（图标 18vp + 文字 12fp）。
8. 实测胶囊 `[113,2624][1163,2722]` = 98px = **28vp**，图标 63px、文字 49px 均在胶囊内不裁切；首页末卡底 2570 < 胶囊顶 2624。
9. 与 `S2Editor.ets:96` 的 `BAR_HEIGHT = 50` **有意拆分**，编辑器胶囊未动（Sprint B1 在改它）。
10. 门禁：arm64 `27,319,803 B / eb27839a`，`verify-release.sh` **RESULT: PASS**，`check-invisibles.py` exit 0，`check-fr-table.py` 0 问题。
11. 交互级「手动勾满 27」没跑通（`uitest` 点击打不到勾选框）+ 配置页 footer（全选/恢复默认）本就渲染不出来——两条都写进 §5，第一条建议真机补，第二条是预存在缺陷。
12. 遗留：`GlassBottomTail` 108 未随胶囊变矮，尾巴文字与胶囊重叠 17px、页尾多 ~44vp 空白（文件不在允许清单，未改）。
