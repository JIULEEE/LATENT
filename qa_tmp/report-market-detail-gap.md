# 市场详情：左右图间距 + 边框类成片可见性（v0.33.0 / 2026-11-06）

用户原话：「市场里面的边框的详情，两个图片间距加一点，现在都重叠了，根本看不到边框」

真机离线：本轮只做代码 + 编译交付，未出真机截图（见 §5）。改动文件只有
`app/entry/src/main/ets/pages/S7Market.ets`（`services/marketPreviewService.ets` **未改**，
渲染尺寸已经是对的，错的是页面拿它去摆位的方式）。版本号仍 0.33.0。

---

## §1 现状（改前代码）

### 1.1 结构

`app/entry/src/main/ets/pages/S7Market.ets`（行号为**改前**）：

```
:1186-1196  compareStrip()
  Row() {                                 // ← 没有 space
    this.comparePane('原图', true)
    this.comparePane('成片', false)
  }.width('100%').alignItems(VerticalAlign.Top)

:1197-1260  comparePane(caption, original)
  Stack(TopStart) { Image / 降级块 / 加载块 ; 左上角字幕 Text }
    .layoutWeight(1)                       // 两半各分 50%
    .aspectRatio(this.previewAspect())     // 高度由宽度算
    .borderRadius(RADIUS.card).clip(true)
    .border({ width: original ? { right: RADIUS.hairline } : 0,
              color: { right: DARK.lineStrong } })      // 左 pane 右描边 = 分割线
    .margin(original ? { right: RADIUS.hairline } : { left: RADIUS.hairline })  // 再各让 1vp

:667-674   previewAspect()
  边框：1 / FRAME_FORMATS[id].ratio        // 135 → 0.6702（竖）
  其余：引擎成品 previewW / previewH；未出图兜底 3/2
```

- 左右 pane 宽度分配：`layoutWeight(1)` 对半分，**间距只有 1vp 描边 + 2×1vp margin**（合计 3vp 量级，
  density 3.375 下约 3.4 px），深色底上肉眼就是「贴在一起」。
- 描边当分割线：`RADIUS.hairline = 1`，颜色 `DARK.lineStrong`，只挂在左 pane 的 `right` 边。
- 内边距：**0**。两张图都 `width('100%').height('100%')` 铺满 pane，`clip(true)` 直接裁到圆角。
- `objectFit`：左原图 `ImageFit.Cover`，右成片**也是** `ImageFit.Cover`（三种 kind 一律）。

### 1.2 为什么「根本看不到边框」（两条独立原因）

**(a) 间距≈0。** 白片门/齿孔紧挨着原图的暗部，边界只靠 1vp 描边区分。

**(b) 边框类成片的比例用错，齿孔被 `Cover` 裁掉了 —— 这是主因。**
`previewAspect()` 对边框返回 `1 / FRAME_FORMATS.ratio`（135 → 0.6702，竖），但 overscan 的**成片画布不是门形状**：
画布 = 整条片宽（35 mm）+ 门长再上下各留 0.75–0.95 mm 的过扫余量，即 ≈ 515×558 px = **0.923**。

证据（引擎源码，非推测）：

| 文件:行 | 事实 |
| --- | --- |
| `engine-ohos/upstream/engine/src/pipeline/overscan.cpp:527-538` | 只校验长/短边比（`|ratio-1|>0.05` 才拒），**不区分横竖** —「either way up」 |
| `overscan.cpp:552-560` | `L.vertical = |img_w - across| < |img_h - across|`：竖送 135 → 胶片竖着走，齿孔落在**左右两侧** |
| `overscan.cpp:637-648` | `across_px = (t_hi-t_lo)/px`，`t_hi-t_lo = film_w = 35.0 mm`；`along_px = frame_h + 2*m_px`，`m_px = round(uni(0.75,0.95)/px)` |
| `pipeline.cpp:100-102` | `px = overscan_gate_long_mm / source_long_edge = 36.25/533 = 0.06801 mm/px` |
| `services/marketPreviewService.ets:466-472` + `:202` | `frameCropRatio = 1/ratio`，`cropPrepared` 把 800×533 裁成 **357×533**（竖）送进 `openSession` |

于是成片 ≈ **515×558 px（0.923）**，pane 却是 **0.6702**：`Cover` 按高铺满 → 横向缩放 0.6702/0.923 = 0.727，
**左右各裁掉 13.7% 宽度**。齿孔区在片宽最外侧约 3 mm（≈8.6%/侧，`perf_edge = 2.00 mm`）→ 两条齿孔恰好整条落在裁掉的
区域里，屏幕上只剩中间那块画面。这就是用户说的「看不到边框」。

**(c) 0 内边距 + 圆角裁切。** 即使比例对了，片门白边也会压在 `borderRadius(8)` 的裁切边上，只剩一条细线。

---

## §2 改动（`pages/S7Market.ets` 单文件，5 处）

| 位置（改后行号） | 改前 | 改后 |
| --- | --- | --- |
| `:84-94` 新常量 | — | `const COMPARE_GAP = SPACE.s`（8vp，真间距）；`const FRAME_MATTE_PAD = SPACE.s`（8vp，边框类哑光内边距） |
| `:672-689` `previewAspect()` | 边框先返回 `1/ratio`，**永远**不用成品尺寸 | **成品尺寸 `previewW/previewH` 优先**（三种 kind 一致）；没出图时边框才用 `1/ratio` 占位，其余 3/2 |
| `:1204-1212` `compareStrip()` | `Row()` 无间距 | `Row({ space: COMPARE_GAP })` — `layoutWeight(1)` 在 `space` 之后分剩余宽度，总宽仍 `100%`，不溢出 |
| `:1227` 成片 `Image` | `objectFit(ImageFit.Cover)` 一律 | `objectFit(this.kind === 2 ? ImageFit.Contain : ImageFit.Cover)` — 边框类允许留边，绝不裁门 |
| `:1270-1278` pane 修饰链 | `.border({right: hairline})` + `.margin(±hairline)` 当分割线 | 删掉描边/margin；新增 `.padding(this.kind === 2 && !original ? FRAME_MATTE_PAD : 0)` 与 `.backgroundColor(DARK.bgRaised)`（内边距露出的那一圈就是哑光边；胶片/相纸图铺满，看不出差别） |

保留：`aspectRatio(this.previewAspect())`（高度自适应，不写死）、`borderRadius(RADIUS.card)` + `clip(true)`、
`Row.alignItems(VerticalAlign.Top)`、左原图 `Cover` 同比例裁、两侧页边距仍是 `SPACE.pageH`（16vp，容器 `100% - 32`）。

`services/marketPreviewService.ets` 未改：它返回的 `width/height` 本来就是画布尺寸，本轮只是让页面**用它**。

### 配置模式勾选列（上一轮修复）无回退

`pages/S7Market.ets:1026-1105` `configRow()`：行 `.padding({ left: SPACE.pageH, right: SPACE.pageH })`；
右端 `checkBox` 容器 `width(METRICS.touchMin=44)` + `.justifyContent(FlexAlign.End)`；v0.32.1 已删掉右侧悬浮轨道
（`:1103` 的注释「右侧轨道随悬浮胶囊一起删」），列表右侧无常驻控件 → 勾选列不会被挡。本轮未触碰这段。

---

## §3 三 kind 布局表（按代码推导，密度 3.375 / 屏 1260×2844 px = 373.33 vp）

容器 = `373.33 - 2×16 = 341.33 vp`；`Row(space: 8)` → 单 pane = `(341.33 - 8)/2 = 166.67 vp = 562.5 px`。

| kind | pane 宽 | margin（图间） | pane padding | `aspectRatio`(宽/高) | pane 高 | `objectFit`（原图/成片） |
| --- | --- | --- | --- | --- | --- | --- |
| film（Portra 400 等） | 166.67 vp | 8 vp（`Row.space`） | 0 | `560/373 = 1.5010`（引擎成品） | 111.0 vp | `Cover` / `Cover` |
| paper（× Portra 400） | 166.67 vp | 8 vp | 0 | `560/373 = 1.5010` | 111.0 vp | `Cover` / `Cover` |
| frame（135 全画幅） | 166.67 vp | 8 vp | **8 vp（仅成片一侧）** | 出图前 `0.6702` → 出图后 **`515/558 = 0.9229`** | 出图前 248.7 vp → 出图后 **180.6 vp** | `Cover` / **`Contain`** |

水平像素边界（屏 1260 px，`SPACE.pageH=16vp=54 px`）：

```
容器  54 → 1206 px（1152 px = 341.33 vp）
左pane 54.0 → 616.5 px
间距  616.5 → 643.5 px   = 27 px = 8 vp  ← 改前是 1 vp 描边（3.4 px）
右pane 643.5 → 1206.0 px
边框类成片的哑光边：右 pane 内侧再内缩 8 vp（27 px）→ 图占 [670.5, 1179] × 高 -16 vp，Contain 再自己居中留边
```

推导图（**不是真机截图**）：`qa_tmp/report-market-detail-gap-geometry.png`。

其余边框规格（同 `cropPrepared` + 画布公式推算，未在真机验证）：
135_xpan ≈ 287×547 px（0.525）→ pane 高 ≈ 317 vp；120_6x12 ≈ 290×541（0.536）→ 311 vp；
120_6x17 ≈ 193×544（0.355）→ **≈ 469 vp**（详情正文要靠 `Scroll` 往下翻，见 §5 风险 3）。
所有规格都比改前更矮或相当，且不再裁掉两条片边。

---

## §4 门禁（全部本机通过）

| 命令 | 结果 | 日志 |
| --- | --- | --- |
| `bash engine-ohos/scripts/build-hap.sh --app` | **PASS** — `BUILD SUCCESSFUL`、`verify-app success`、`HAP 内 .spv: 44（期望 44）`、`dist/LATENT-v0.33.0-arm64-sign.hap` | `qa_tmp/_build-v033-market-gap.log` |
| `bash engine-ohos/tests/arkts/run.sh` | **PASS 12/12**（selection 三态 12 项 + `pageMotionMath: all passed`，101 条 ok） | `qa_tmp/_arkts-v033-market-gap.log` |
| `python engine-ohos/scripts/check-invisibles.py .` | **PASS** — 没有不可见字符（exit 0） | `qa_tmp/_check-invisibles-v033-market-gap.log` |
| `python engine-ohos/scripts/check-fr-table.py` | **PASS** — FR 表实现位置：88 个引用，问题 0 个 | `qa_tmp/_check-fr-v033-market-gap.log` |
| `python engine-ohos/scripts/check-market-data.py` | **PASS** — films 27/27、papers 7/7、frames 10/10 | `qa_tmp/_check-mkt-v033-market-gap.log` |

注：10:45 那次构建曾因**另一个子代理正在写** `pages/SettingsPage.ets`（`SettingsPage.ets:33:12`
「'build' 方法只能有一个根节点」）而失败一次；该文件落盘完成后重跑即通过，与本轮改动无关。

---

## §5 未验证 / 风险

1. **无真机**：`hdc` 不在线，三张详情截图（胶片/相纸/边框）出不了；§3 的数字全部来自代码 + 引擎画布公式。
   真机复验只需看两件事：图间是否有一条 ≥8vp 的可视缝隙；边框类成片左右两条齿孔是否完整。
2. **出图瞬间的比例跳变**：边框类 pane 从占位 `0.6702`（高 248.7 vp）切到成品 `0.9229`（高 180.6 vp），
   首帧会「缩短 68 vp」。渲染中那块本来就是 `LoadingProgress`，但真机观感未看。若嫌跳，可在出图前也用
   画布公式估一个占位比例（需要 `film_w`，属 `FRAME_FORMATS` 之外的常量）。
3. **窄长片门的详情很高**：135_xpan / 120_6x12 / 120_6x17 的成品是竖长条（0.36–0.54），pane 高 311–469 vp，
   会把「名称/说明/开关」推到首屏之外。这是 `aspectRatio` 自适应的固有结果（改前更高），未真机确认是否可接受。
4. **`Row({ space })` + `layoutWeight` 的分配假设**：按 ArkUI 语义 `space` 先扣再分权重，总宽仍 100%；
   未真机量边界，若右 pane 越界 8vp 只需把两个 pane 改成 `width('49%')` 显式值。
5. **胶片/相纸的观感**：只是两侧各窄 4vp（`(341.33-8)/2` vs `170.5`）并多了一条 8vp 缝，`Cover` 与 padding=0
   不变；未出图对照。
6. `services/marketPreviewService.ets` 的缓存 `CACHE_VERSION = 'v1'` 未改 —— 本轮不动渲染，不需要失效。

---

## 摘要（10 行）

1. 病根两个：图间只有 1vp 描边（看着重叠）；边框类 pane 用门比例 0.6702 装 0.923 的 overscan 成片，`Cover` 把两条齿孔整条裁掉。
2. `previewAspect()` 改成「引擎成品尺寸优先」，边框不再按门比例摆（`pages/S7Market.ets:672-689`）。
3. `compareStrip()` 用 `Row({ space: COMPARE_GAP = SPACE.s = 8vp })`，删掉描边/margin 那条假分割线（`:1204-1212`）。
4. 边框类成片 `objectFit: Cover → Contain`，pane 加 `FRAME_MATTE_PAD = 8vp` 哑光内边距（`:1227`、`:1273`）。
5. 两种 pane 等宽等比例 → 天然顶部对齐，高度仍由 `aspectRatio` 自适应，未写死。
6. 像素结果：左 pane [54, 616.5]、间距 [616.5, 643.5] = 27 px = 8 vp、右 pane [643.5, 1206]，不溢出屏。
7. 三 kind：胶片/相纸 `166.67×111.0 vp`、padding 0、`Cover`；边框 `166.67×180.6 vp`、padding 8、`Contain`。
8. 门禁全绿：build-hap（含签名/verify，spv 44/44）、arkts tests 12/12、invisibles、fr-table 88/0、market-data 27/7/10。
9. 配置模式勾选列未回退（`:1026-1105` 的 `pageH` 内边距 + 44vp 勾选列 + 已无右侧轨道）。
10. 未做：真机截图（离线）；出图瞬间比例跳变、窄长片门详情过高、`Row.space` 实际分配待真机确认。
