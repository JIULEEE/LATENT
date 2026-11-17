# v0.35.3 · 底栏贴底修正（条高恢复 56，只减「到屏幕底的距离」）

> 版本 **0.35.3 / 3503**（`app/AppScope/app.json5`）｜arm64 交付包 `engine-ohos/dist/LATENT-v0.35.3-arm64-sign.hap` **27,330,188 B**，sha256 前缀 `5b6d5106`（unsigned 27,215,816 B / `67826f99`）｜x86_64 侧载包同批（27,473,666 B / `4b8ab353`）
> 设备：模拟器 `127.0.0.1:5555`（x86_64，**1276×2848 px，密度 3.5 ⇒ 1vp = 3.5px**）｜**真机未验**（`hdc list targets` 只有模拟器）
> 改动文件：`app/entry/src/main/ets/pages/MainPage.ets`、`pages/S7Market.ets`、`components/GlassBottomTail.ets`、`app/AppScope/app.json5`、`doc/**`

---

## §1 误解与更正

用户更正（m14761，verbatim）：

> 「我说的不是tab的高度减半，tab恢复会之前的高度，我说的是tab距离底部的高度减半就是和 `D:/12423/Documents/project/tvbox_oh/GlintPlayer` 这个项目一样」

| | v0.35.1 做的 | v0.35.3 改成 |
|---|---|---|
| 胶囊**条高** | 56 → **28**（误解） | **28 → 56**（恢复原值） |
| 胶囊**下沿到屏幕底** | 16 → 8（方向对，但与 28 条高绑在一起看才「低一半」） | 16 → **8**，语义固定为 `safeBottom + 8` |
| 底栏项 | 横排（图标 18 / 文字 12fp）——28vp 里竖排物理放不下 | **竖排**（图标 22vp / 文字 9fp，行高 12），56vp 装得下 |
| 尾巴 `GLASS_TAIL_HEIGHT` | 108（按旧 56 条高写死，没跟着改） | **100**（= 56 + 8 + 28 + 8 呼吸），文字改由「胶囊下沿–手势条」band 定位 |

参考实现已核实（GlintPlayer）：`src/main/ets/components/DlnaControlBar.ets:167` `return this.safeBottom + lift + 8;`；`EpisodePickerSheet.ets:139` `bottom: this.onStage ? this.safeBottom + 10 : this.safeBottom + Space.barKeepOut`；`common/Theme.ets:501` `barHeight = 58` / `:504` `barKeepOut = 108` / `KEY_SAFE_BOTTOM`（默认 16）。⇒ **贴底 = 避让区 + 8~12vp，条本身高度不变**。

## §2 常量改动

| 文件 | 常量 | 改前 | 改后 | 依据 |
|---|---|---|---|---|
| `components/GlassBottomTail.ets:38` | `TAB_BAR_HEIGHT` | — | **56** | 新增，底栏几何唯一来源 |
| `components/GlassBottomTail.ets:43` | `TAB_BAR_LIFT` | — | **8** | `safeBottom + 8`，对齐 GlintPlayer `DlnaControlBar.ets:167` |
| `components/GlassBottomTail.ets:48` | `TAIL_BREATH` | — | **8** | 最后一行与胶囊顶的呼吸 |
| `components/GlassBottomTail.ets:53` | `GLASS_TAIL_HEIGHT` | 108 | **100** | `TAB_BAR_HEIGHT + TAB_BAR_LIFT + GLASS_BAR_BOTTOM_MIN + TAIL_BREATH` = 56+8+28+8 |
| `pages/MainPage.ets:42` | `BAR_HEIGHT` | 28 | **`TAB_BAR_HEIGHT` = 56** | 从尾巴组件 import，避免两份数字 |
| `pages/MainPage.ets:43` | `BAR_BOTTOM_MARGIN` | 8 | **`TAB_BAR_LIFT` = 8** | `.barFloatingStyle().bottom = BAR_BOTTOM_MARGIN + safeBottomInset()` 未变 |
| `pages/MainPage.ets:50-52` | `TAB_ICON_SIZE` / `TAB_LABEL_SIZE` / `TAB_LABEL_LINE` | 18 / 12 / — | **22 / 9 / 12** | 竖排恢复 |
| `pages/S7Market.ets:56` | `TAB_BAR_RESERVE` | 64 | **92** = `TAB_BAR_HEIGHT + TAB_BAR_LIFT + GLASS_BAR_BOTTOM_MIN` | 胶囊顶到屏底；详情面板/提示条底部 padding |

`S2Editor.ets:96` 的 `BAR_HEIGHT = 50` 仍未动（编辑器胶囊独立维护，另一子代理在改）。

## §3 dump 实测（模拟器 1276×2848，1vp = 3.5px）

`uitest dumpLayout` 原始 JSON：`qa_tmp/v353-reg-home.json` / `v353-reg-market.json` / `v353-reg-settings.json` / `v353-home1.json` / `v353-market-b2.json` / `v353-settings-bottom.json`。

### 3.1 胶囊（三页同一个 MainPage 节点，bounds 完全一致）

```
TabBar [113,2526][1163,2722]   h = 196px = 56.0vp      ← 条高恢复（v0.35.1 是 98px/28vp）
胶囊底 2722 → 屏底 2848 = 126px = 36.0vp = safeBottom 28 + 8   ← 贴底
```
> 注：任务书写的是「168px @3x / safeBottom*3+24 ±3」，本机密度是 **3.5**，故 56×3.5 = **196px**、36×3.5 = **126px**；换算成 vp 与任务书口径一致。

### 3.2 底栏 6 个节点（全部在胶囊 2526–2722 内，不裁切）

```
首页图标 [278,2558][355,2635] 77×77px = 22vp     首页文字 [284,2649][348,2691] 64×42px
市场图标 [600,2558][677,2635]                    市场文字 [606,2649][670,2691]
设置图标 [922,2558][999,2635]                    设置文字 [928,2649][992,2691]
内容盒 Column [155,2540][477,2708] h=168px = 48vp（图标 22 + 间距 4 + 行高 12 = 38vp，居中，上下各 5vp 余量）
```

### 3.3 各页最后一行 / 尾巴（滚到底）

| 页 | 最后一行 | 胶囊顶 | 尾巴 | 尾巴字 |
|---|---|---|---|---|
| 首页 | Row 底 **2498** | 2526 | Column [56,2498][1220,2848] h=**350px = 100vp** | Text [56,2740][1220,2785] |
| 市场 | ListItem 底 **2498** | 2526 | ListItem [0,2498][1276,2848] h=350 | Text [0,2740][1276,2785] |
| 设置 | Column 底 **2498** | 2526 | Column [56,2498][1220,2848] h=350 | Text [56,2740][1220,2785] |

末行底 2498 = 胶囊顶 2526 − 28px = 8vp 呼吸 ⇒ **末行不被胶囊压住，页尾不再多出空白**。

### 3.4 市场详情覆盖层（`TAB_BAR_RESERVE` 验证）

`回到列表` Button `[56,2372][1220,2526]` ⇒ 底边 2526 **正好贴胶囊顶**（padding bottom = 92vp = 322px）。

### 3.5 回归

- 页签切换：首页 → 市场 → 设置 → 首页各点一次，三页 dump 的 `TabBar` bounds 不变，内容各自正确（`reg-home` / `reg-market` / `reg-settings` / `reg-home2`）。
- 图标与文字：6 个节点均在胶囊内（见 3.2），无裁切。

## §4 尾巴修复（v0.35.1 §5.3 的两条缺陷）

| 缺陷（v0.35.1） | 根因 | 本版 |
|---|---|---|
| 尾巴文字与胶囊重叠 **17px** | 胶囊减到 28 后尾巴仍按 56 条高写死 108，文字压在 2705–2750、胶囊下沿 2722 | 文字改由 `padding bottom = safeBottomInset() − 10` 定位：**2740–2785** |
| 页尾多出约 **44vp** 空白 | 同上：尾巴高度没跟着条高走（末行 2470 距胶囊顶 2624 有 154px） | 尾巴 100vp，末行 2498 距胶囊顶 2526 只 28px（8vp 呼吸） |

现在的手势条可见条实测在 **2800–2816px**（截图 `qa_tmp/v353-home1-bottom.jpeg` 底部那颗胶囊），于是：

```
胶囊下沿 2722 ── 18px ── 字顶 2740 · 字底 2785 ── 15px ── 手势条顶 2800
```

⇒ 字完整落在「胶囊下沿与手势条之间」，两头都没压。截图：`qa_tmp/v353-home1.jpeg`、`qa_tmp/v353-market-b2.jpeg`、`qa_tmp/v353-settings-bottom.jpeg`（对应裁切：`v353-home1-bottom.jpeg` / `v353-market-b2-crop.jpeg` / `v353-settings-bottom-crop.jpeg`）。

几何现在只有一处可改：`GlassBottomTail.ets` 导出 `TAB_BAR_HEIGHT` / `TAB_BAR_LIFT` / `tabBarReserve()` / `GLASS_TAIL_HEIGHT`，`MainPage.ets` 与 `S7Market.ets` 都从它 import ⇒ 不会再出现「一边改、一边忘」。

## §5 门禁

| 门禁 | 命令 | 结果 |
|---|---|---|
| x86_64 侧载包 | `bash engine-ohos/scripts/build-hap.sh --app --abi x86_64` | BUILD SUCCESSFUL（12.7 s 增量）；`dist/LATENT-v0.35.3-x86_64-sign.hap` 27,473,666 B / `4b8ab353`；安装并实测三页 |
| arm64 交付包 | `bash engine-ohos/scripts/build-hap.sh --app --abi arm64` | BUILD SUCCESSFUL；sign **27,330,188 B / `5b6d5106`**，unsigned 27,215,816 B / `67826f99`；`libs/arm64-v8a/liblatent.so` 1,412,784 B；`.spv` 44 |
| 发货检查 | `PATH=qa_tmp/shim:$PATH TMPDIR=qa_tmp/tmpvar bash engine-ohos/scripts/verify-release.sh <hap>` | **RESULT: PASS**：profiles 34 / 字体 5 / 光谱 blob 9,450,196 B / `versionName 0.35.3` + `versionCode 3503` / 含 arm64-v8a / 胶片 27 有 json / rawfile 引用齐全 / 无不可见字符 / 签名验签通过 / profile debug acls=0 |
| 不可见字符 | `python engine-ohos/scripts/check-invisibles.py .` | 「没有不可见字符」**exit 0**（改完 doc 复跑一次仍 0） |
| FR 对照表 | `python engine-ohos/scripts/check-fr-table.py` | 「检查 128 个引用，问题 0 个」 |

文档同步：`doc/00-项目总览与路线图.md` 版本头 → v0.35.3 + 新条目；`doc/05-开发文档/70-材料市场与卡片配置.md` §10.2 加「已被 §11 更正」横幅、新增 **§11 底栏最终结论**（误解与更正 / 五个常量表 / 几何算式 / 尾巴为什么必须跟着条高走）。

## §6 未验证

1. **真机未验**：手边只有模拟器（`hdc list targets` 单台 x86_64/3.5 密度）。真机 `safeBottomInset()` 若非 28（如 34/40），胶囊会更远离屏幕底一些，但 `BAR_BOTTOM_MARGIN + safeBottomInset()` 与 `GLASS_TAIL_HEIGHT` 的**相对关系不变**（尾巴 100vp 是按 28 的下限算的，真机 >28 时末行会多留 (raw−28) vp，属保守方向，不压内容）。
2. **文字 9fp 的可读性**：静态截图在小屏上偏小（v0.34 默认是 10fp），任务书要求「回到 v0.34.x 观感（22+9）」，按书执行；如用户觉得小，改 `TAB_LABEL_SIZE` 一个数即可（56vp 内到 11fp 仍放得下）。
3. **手势条可见条位置**（2800–2816px）由截图量得，不是系统 API 读出来的；不同模拟器/真机的可见条高度可能不同，`safeBottomInset() − 10` 是按 28vp 避让区推的。
4. **`pages/S6Settings.ets:851` 注释仍写「尾巴自带 108vp 让位」**：只是注释、代码读常量，该文件不在本批允许改动清单，未改（已写进 §11 末尾的「已知未同步」）。
5. **市场列表末行在非底部状态会从胶囊底下穿过**（`barOverlap(true)` 的设计），只在「滚到底」时满足「末行底 ≤ 胶囊顶」的验收口径。
6. 本批未跑 `S2Editor`（另一子代理在改）与首页/设置的其它交互回归，仅覆盖底栏相关的点击切换。

---

## 摘要（10 行）

1. 用户 m14761 更正：要减的是「tab 到屏幕底的距离」，不是 tab 高度 ⇒ **`BAR_HEIGHT` 28 → 56 恢复**，`BAR_BOTTOM_MARGIN` 固定 8（`safeBottom + 8`，对齐 GlintPlayer `DlnaControlBar.ets:167`）。
2. 底栏项随条高回**竖排**：图标 22vp + 文字 9fp / 行高 12（内容是 48vp 的盒子，实测装得下，6 个节点不裁切）。
3. `GlassBottomTail.ets` 升级为**底栏几何唯一来源**：新增 `TAB_BAR_HEIGHT 56` / `TAB_BAR_LIFT 8` / `TAIL_BREATH 8` / `tabBarReserve()`，`GLASS_TAIL_HEIGHT 108 → 100`。
4. 尾巴文字改由 `padding bottom = safeBottomInset() − 10` 定位 ⇒ 2740–2785px，落在胶囊下沿（2722）与手势条（≈2800）之间，下距 18px / 上距 15px。
5. v0.35.1 §5.3 的两条缺陷（文字压胶囊 17px、页尾多 44vp 空白）都随尾巴重算消失：末行底 2498 距胶囊顶 2526 只 8vp，尾巴区 100vp 无冗余。
6. `pages/S7Market.ets` 的 `TAB_BAR_RESERVE 64 → 92`（= 56 + 8 + `GLASS_BAR_BOTTOM_MIN` 28），市场详情「回到列表」按钮底 2526 正好贴胶囊顶。
7. 实测（模拟器 1276×2848 / 3.5）：`TabBar [113,2526][1163,2722]` = **196px = 56vp**，胶囊底到屏底 **126px = 36vp = 28 + 8**；首页末卡 / 市场末行 / 设置末卡底均 **2498 ≤ 2526**。
8. 页签切换回归通过（首页→市场→设置→首页，TabBar bounds 不变）；三页截图 `qa_tmp/v353-{home1,market-b2,settings-bottom}.jpeg` 分别标注「条高恢复」「贴底减半」「尾巴不压字」。
9. 门禁：arm64 `27,330,188 B / 5b6d5106`，`verify-release.sh` **RESULT: PASS**（versionName 0.35.3 / versionCode 3503），`check-invisibles.py` exit 0，`check-fr-table.py` 0 问题。
10. 文档：`doc/00` → v0.35.3 条目；`doc/05-开发文档/70-…md` §10.2 标「已被更正」+ 新增 §11「条高 56 不变、只贴底」最终结论。未验证：真机（只有模拟器）、9fp 可读性、`S6Settings` 里那条 108 注释（文件不在允许清单）。
