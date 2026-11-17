# v0.35.2 · 材料卡「!」徽标磨砂化 + 页签图标统一

> 版本 **0.35.2 / 3502**（`app/AppScope/app.json5`）｜arm64 交付包 `engine-ohos/dist/LATENT-v0.35.2-arm64-sign.hap` **27,322,564 B**（sha256 前缀 `b95e165d`，unsigned 27,214,762 B / `a63682cc`）
> x86_64 侧载包 `dist/LATENT-v0.35.2-x86_64-sign.hap` 27,466,046 B（`7746d454`；unsigned 27,357,960 B / `305d0ad4`）
> 设备：模拟器 `127.0.0.1:5555`（x86_64，1276×2848 px，密度 3.5 ⇒ 1vp = 3.5px）｜**真机未验**（`hdc list targets` 只有模拟器）
> 用户原话（m14700）：「这个感叹号圆圈的位置都出图片了，然后现在看不清，你那个圆圈弄成磨砂的那种和上看的对比一样。然后编辑界面的相纸tab 的大小和其他的边框的大小都不一致，而且这个图标不像是相纸」

---

## §1 现状（改之前为什么会变成用户说的那样）

`app/entry/src/main/ets/pages/S2Editor.ets#materialHelpBadge`（v0.33.0 起）：

| 现象 | 代码 | 后果 |
| --- | --- | --- |
| 「位置都出图片了」 | `.position({ right: -2, top: -2 })` | 直径 16vp 的圆有 2vp 落在 `Stack`（＝图片区）**外面**，压在卡片间隙的黑底与相邻卡片上；`Stack` 没有 `clip`，所以真的画到了图片外 |
| 「看不清」 | `.backgroundColor('#16FFFFFF')`（8.6% 白） | Kodak Gold 的亮黄封面上等于没有底，圆本身看不见 |
| 「看不清」 | `.fontColor(DARK.textTertiary)`（`#7C8288` 灰） | 灰字压黄底，对比度不足；压在 Tri-X 的深底上又偏暗 |
| 页签「大小不一致」 | `capsuleBar()` 直接把 `SymbolGlyph` 丢进 `Column`，只给 `fontSize(22)` | `sys.symbol` 各字形墨迹宽高差别很大（`movie` 宽幅、`square_dashed` 细虚线、`circle_grid_2x2` 只有中间四个点），dump 出来的 bounds 每格都不一样 |
| 页签「不像相纸」 | `launcherIcon(4) → $r('sys.symbol.circle_grid_2x2')` | 四个小圆点，读不出「纸」 |

参数区的 `helpBadge`（`S2Editor.ets:2764`，15vp 圆 + `#16FFFFFF` + 灰字）**没有动**：它压在 `DARK.bgSurface` 深色面板上，本来就看得清，改它反而破坏参数区的一贯视觉。

---

## §2 徽标改动（`pages/S2Editor.ets#materialHelpBadge` + 三处卡片 Stack）

新增常量（`S2Editor.ets:129-140` 一带）：

```ts
const BADGE_SIZE = 18;    // 原 16vp
const BADGE_INSET = 8;    // 原 right:-2 / top:-2
```

| 项 | 改前 | 改后 |
| --- | --- | --- |
| 定位 | `position({ right: -2, top: -2 })` | `position({ right: BADGE_INSET, top: BADGE_INSET })` = `right: 8, top: 8` |
| 直径 | 16vp / `borderRadius(8)` | 18vp / `borderRadius(BADGE_SIZE / 2)` |
| 底 | `backgroundColor('#16FFFFFF')` | `backgroundBlurStyle(BlurStyle.COMPONENT_THICK)` + `backgroundColor('rgba(28,28,30,0.34)')` |
| 描边 | 无 | `border({ width: 1, color: 'rgba(255,255,255,0.28)' })` |
| 阴影 | 无 | `shadow({ radius: 6, color: 'rgba(0,0,0,0.45)', offsetY: 1 })` |
| 字形 | 12vp `DARK.textTertiary` | 12vp `Color.White` + `textShadow({ radius: 3, color: 'rgba(0,0,0,0.55)', offsetX: 0, offsetY: 1 })` |
| 热区 | `responseRegion({x:-4,y:-4,w:24,h:24})` | `responseRegion({ x: -3, y: -3, width: 24, height: 24 })`（**仍 24×24**，圆 18 + 外挑 3） |
| 裁切兜底 | 无 | `filmCards` / 边框卡片行 / `paperDeck` 三处图片 `Stack` 各加 `.clip(true)` |
| 防误切 | `materialBadgeTapped()` 300 ms 抑制 | **不变** |

观感对齐编辑器分屏圆钮（`SPLIT_KNOB`，`S2Editor.ets:439-446`：白圆 + `shadow({radius:8, rgba(0,0,0,0.40), offsetY:1})`）——
同一套「浮在图上」的层次；差别只在颜色压暗，因为底下可能是 Kodak Gold 的亮黄。

---

## §3 页签改动与符号验证

### 3.1 符号存在性（先验后用）

命令与结果（`D:/Software/DevEco Studio/sdk/default/openharmony/toolchains/id_defined.json`，只看 `type == "symbol"`）：

| 候选 | 命中 | 结论 |
| --- | --- | --- |
| `rectangle_on_rectangle` | **1**（另有 `rectangle_on_rectangle_fill`） | **采用** |
| `doc_plaintext` | **1** | 不采用：语义是「带文字的文档」，会被读成「说明」 |
| `square_on_square` | **0** | 不存在，不可用 |
| `photo` | **0** | 不存在，不可用 |

> 为什么选 `rectangle_on_rectangle`：相纸的实体就是**一张纸**，这个符号是两张叠起的矩形，叠层正好对应相纸成摞/成盒的实物形态；
> 比四个点的 `circle_grid_2x2` 更像纸，也比 `doc_plaintext` 少一层「文档」误读。

### 3.2 尺寸与基线统一

`launcherIcon(4)` 换符号 + `capsuleBar()` 加定尺图标盒：

```ts
const TAB_ICON_BOX = 24;     // 新
const TAB_ICON_SIZE = 22;    // 原为内联 fontSize(22)
const TAB_LABEL_SIZE = 11;   // 原为内联 fontSize(11)
const TAB_LABEL_LINE = 14;   // 新：定行高 + 定高，6 个标签基线一致

Stack({ alignContent: Alignment.Center }) {
  SymbolGlyph(this.launcherIcon(index)).fontSize(TAB_ICON_SIZE).fontColor([...])
}
.width(TAB_ICON_BOX)
.height(TAB_ICON_BOX)
Text(item.label).fontSize(TAB_LABEL_SIZE).lineHeight(TAB_LABEL_LINE).height(TAB_LABEL_LINE).textAlign(TextAlign.Center)
```

卡片行宽度一个 vp 都没动（徽标仍是绝对定位、不参与布局）；胶囊每格仍是 `layoutWeight(1)`（实测 188–189 px）。

---

## §4 dump 证据（`uitest dumpLayout`，单位 px，1vp = 3.5px）

### 4.1 徽标在图片区内（验收条件）

| 页面/卡片 | 图片 bounds | 徽标 bounds | 右间隙 | 上间隙 | inside |
| --- | --- | --- | --- | --- | --- |
| 胶片 Portra 400 | `[119,2092][455,2491]` | `[364,2120][427,2183]` | **28 px (8vp)** | **28 px (8vp)** | ✅ |
| 胶片 Portra 160 | `[497,2092][833,2491]` | `[742,2120][805,2183]` | 28 | 28 | ✅ |
| 胶片 **Gold 200**（亮黄底） | `[875,2092][1211,2491]` | `[1120,2120][1183,2183]` | 28 | 28 | ✅ |
| 胶片 **Tri-X 400**（深底） | `[724,2092][1060,2491]` | `[969,2120][1032,2183]` | 28 | 28 | ✅ |
| 相纸 Portra Endura | `[123,2092][442,2491]` | `[351,2120][414,2183]` | 28 | 28 | ✅ |
| 相纸 Crystal Archive II | `[491,2092][810,2491]` | `[719,2120][782,2183]` | 28 | 28 | ✅ |
| 相纸 Multigrade IV RC | `[858,2092][1177,2491]` | `[1086,2120][1149,2183]` | 28 | 28 | ✅ |
| 边框 135 全画幅 | `[491,2092][810,2491]` | `[719,2120][782,2183]` | 28 | 28 | ✅ |

判据 `badge.left ≥ card.left && badge.right ≤ card.right && badge.top ≥ card.top` 全部成立；
徽标尺寸 63×63 px = **18vp**；`!` 字形 `[391,2127][401,2176]` 居中。

截图：`qa_tmp/v352-deck-gold-crop.png`（Kodak Gold 亮黄）、`qa_tmp/v352-deck-trix-crop.png`（Tri-X 深底）、
`qa_tmp/v352-deck-frame-crop.png`（边框）、徽标放大 `qa_tmp/v352-badge-gold-zoom.png`。

### 4.2 六个页签同尺寸同基线（`qa_tmp/v352-paper.json`）

| 页签 | 图标盒 bounds | 图标盒 w×h | 字形 bounds | 字形 w×h | 标签 bounds | 标签 w×h | 格宽 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 胶片 | `[125,2591][209,2675]` | 84×84 | `[129,2595][206,2672]` | 77×77 | `[128,2686][206,2735]` | 78×49 | 188 |
| 印相 | `[313,2591][397,2675]` | 84×84 | `[317,2595][394,2672]` | 77×77 | `[316,2686][394,2735]` | 78×49 | 189 |
| 前期 | `[502,2591][586,2675]` | 84×84 | `[506,2595][583,2672]` | 77×77 | `[505,2686][583,2735]` | 78×49 | 188 |
| 边框 | `[690,2591][774,2675]` | 84×84 | `[694,2595][771,2672]` | 77×77 | `[693,2686][771,2735]` | 78×49 | 188 |
| 相纸 | `[878,2591][962,2675]` | 84×84 | `[882,2595][959,2672]` | 77×77 | `[881,2686][959,2735]` | 78×49 | 189 |
| 调色 | `[1067,2591][1151,2675]` | 84×84 | `[1071,2595][1148,2672]` | 77×77 | `[1070,2686][1148,2735]` | 78×49 | 188 |

**6 个图标盒 84×84、字形 77×77、标签 78×49，y 起点分别恒为 2591 / 2595 / 2686 ⇒ 同尺寸同基线**；
标签 49 px = 14vp 行高，`maxLines(1)` 无截断（字宽 78 px < 格宽 188 px）。
截图：`qa_tmp/v352-tabs-crop.png`（整条胶囊）、`qa_tmp/v352-tab-paper-zoom.png`（相纸图标放大：两张叠纸）。

---

## §5 回归（Sprint B1：六滑杆 + 显影锁）

| # | 项 | 方法 | 结果 |
| --- | --- | --- | --- |
| 1 | 调色页签可切换 | 点胶囊第 6 格 → dump | ✅ 6 个 chip `温度/色调/对比/亮度/饱和/鲜艳度` + 读数 `0` + 滑杆轨 `[175,2244][1101,2272]` |
| 2 | 滑杆仍生效 | 在「温度」轨上 `swipe 400,2258 → 780,2258` | ✅ 读数 `0 → 31` |
| 3 | 显影期仍锁 | 点胶片卡触发渲染，设备侧连抓 10 帧（0.15 s 间隔） | ✅ 第 1/2 帧（`显影中 46%` / `显影中 52%`）都带拦截层文案 `显影中，完成后可继续调整`（`hitTestBehavior(HitTestMode.Block)` + `zIndex(3)`）；第 3 帧起回到 `LIVE 900`，即渲染结束自动解锁 |
| 4 | 点「!」不切材料 | 相纸页签点**第 3 张**（Multigrade IV RC）的「!」→ 关掉 sheet → 与点之前截图比对 | ✅ 详情 sheet 打开且内容是被点的第 3 张；卡片名行（`[100,2495][1200,2575]`）`ImageChops.difference` **bbox=None（逐像素相同）**，第 1 张 Portra Endura 仍是唯一亮字（bright px 1106 vs 3 / 4）→ 选中的材料没变 |

---

## §6 门禁

| 项 | 命令 | 结果 |
| --- | --- | --- |
| x86_64 侧载包 | `bash engine-ohos/scripts/build-hap.sh --app --abi x86_64` | BUILD SUCCESSFUL；`dist/LATENT-v0.35.2-x86_64-sign.hap` **27,466,046 B**（unsigned 27,357,960 B）；`.spv` 44/44；安装 `install bundle successfully` |
| arm64 交付包 | `bash engine-ohos/scripts/build-hap.sh --app --abi arm64` | BUILD SUCCESSFUL；sign **27,322,564 B**（sha256 `b95e165d`），unsigned 27,214,762 B（`a63682cc`）；`libs/arm64-v8a/liblatent.so` 1,412,784 B |
| 发货检查 | `PATH=qa_tmp/shim:$PATH TMPDIR=qa_tmp/tmpvar bash engine-ohos/scripts/verify-release.sh engine-ohos/dist/LATENT-v0.35.2-arm64-sign.hap` | **RESULT: PASS**（0 FAIL）：`.spv` 44 / profiles 34 / 字体 5 / 光谱 blob 9,450,196 B / `versionName 0.35.2` + `versionCode 3502` / 权限 5-5 自检 / 含 arm64-v8a / 四符号齐全 / 封面 27·7·10 / rawfile 失配 0 / 无不可见字符 / FR 表可解析 / 验签通过 / profile debug acls=0 |
| 不可见字符 | `python engine-ohos/scripts/check-invisibles.py .` | 「没有不可见字符」 **exit 0** |
| FR 对照表 | `python engine-ohos/scripts/check-fr-table.py` | 「检查 128 个引用，问题 0 个」 |

（`verify-release.sh` 仍需 `qa_tmp/shim` 包一层：脚本假设 `python` 看得懂 MSYS 的 `/tmp` 与 `/d/…`，本机只有 Windows Python。）

改动范围自检：只动了 `app/entry/src/main/ets/pages/S2Editor.ets`、`app/AppScope/app.json5`、`doc/**`、`qa_tmp/**`；
`pages/MainPage.ets`、`pages/S7Market.ets`、`app/entry/src/main/cpp/**`、`viewmodels/**`、`engine-ohos/upstream/**` 零改动。

---

## §7 未验证（如实）

1. **真机未验**：`hdc list targets` 只有模拟器 `127.0.0.1:5555`，徽标磨砂在真机 GPU 上的实际模糊半径/亮度没有量过
   （模拟器 x86_64 是软件合成，`COMPONENT_THICK` 的表现可能与真机有差）。
2. **对比度只做了目视**：白色 `!` 压 Kodak Gold 与 Tri-X 两种底的截图目视清晰，但没有算 WCAG 对比度数值
   （磨砂底是把底下像素揉开，静态采样值不具代表性）。
3. **符号字形只在 22vp 看过**：`rectangle_on_rectangle` 的官方设计稿没查，仅凭「两张叠起的矩形」判断语义；
   若真机字重偏细，可换 `rectangle_on_rectangle_fill`（同表已验存在）。
4. **`clip(true)` 的回归面**：三处卡片 `Stack` 加裁切后截图无变化（图片自带 `borderRadius`），但没做「缩略图异步换图」的专项回归。
5. **显影锁只抓到 mock 渲染的窗口**：`显影中 46%/52%` 两帧足够证明拦截层在，但真机 Vulkan 长渲染（数秒）下锁的持续时间未测。
6. **`doc/05-开发文档/67-v0.14-编辑器交互收口.md:52`** 仍写着「相纸用 `circle_grid_2x2`」——那是 v0.14 的历史记录，
   本次没有回改（历史文档只记当时），新符号的依据写在 `97-Sprint B1-调色层.md` §9。

---

## 摘要（末 12 行）

1. 徽标负偏移 `right:-2/top:-2` 改成 **`right:8/top:8`**，dump 证明 `badge` 完全在图片内（右/上间隙各 28px = 8vp）。
2. 徽标直径 16→**18vp**，热区仍 24×24，`clip(true)` 兜底，点「!」不切材料（卡片名行逐像素不变）。
3. 徽标底从 `#16FFFFFF` 换成**磨砂**：`BlurStyle.COMPONENT_THICK` + `rgba(28,28,30,0.34)` + 1vp 白描边 + 阴影。
4. 字形 `#7C8288` → **白色 + textShadow**，Kodak Gold 亮黄与 Tri-X 深底都读得出（两张截图）。
5. 「相纸」页签符号 `circle_grid_2x2`（四个点）→ **`rectangle_on_rectangle`**（两张叠起的纸）。
6. 符号先在 SDK `id_defined.json` 验过：`rectangle_on_rectangle` ✅、`doc_plaintext` ✅ 但语义不符、
7. `square_on_square` 与 `photo` **0 命中**（不存在，任务书候选里这两个不可用）。
8. 6 个页签加定尺图标盒：图标盒 84×84px、字形 77×77px、标签 78×49px、格宽 188–189px，**同尺寸同基线**。
9. 回归：调色页签可切换、温度滑杆 0→31、显影期锁仍在（`显影中 46%/52%` 两帧均见拦截层）。
10. 门禁：x86_64 27,466,046 B 装机实测；arm64 27,322,564 B / `b95e165d`，`verify-release.sh` **PASS**。
11. `check-invisibles.py` exit 0，`check-fr-table.py` 128 引用 0 问题；`doc/00` 版本头 → v0.35.2，97 文档新增 §9。
12. 未验：真机磨砂效果与对比度数值、`rectangle_on_rectangle` 真机字重、Vulkan 长渲染下锁的持续时间。
