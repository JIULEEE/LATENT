# LATENT v0.15.4 实现报告（B1 / I1 / I2 + I3 说明）

基线 v0.15.3 → v0.15.4。唯一改动目录：`app/`。未动 `engine-ohos/upstream/`、`doc/`、`design/`。
**真机全程掉线**（见 §6），因此本报告所有「行为」结论均为代码级证据，截图与拖拽实测缺项已逐条标注。

## 0. 结论摘要

| 项 | 结论 | 落点 |
| --- | --- | --- |
| B1 首页整屏一次性解码 | 已改 `LazyForEach` + 行数据源；**同时**把列表卡片图降到 `thumb.jpg` 并 `.syncLoad(false)`（双保险，理由见 §2.3） | `model/rowDataSource.ets`、`pages/S1Home.ets:77/111/445/545/591` |
| I1 List 里拖拽失效 | `onActionCancel` 落盘（v0.15.3 已有，保留）；手柄 pan 加 `direction: PanDirection.Vertical`；`dragMove` 出窗口即 `dragEnd()`；拖动中关掉列表手势滚动 | `pages/S7Market.ets:302-330/786-800/874` |
| I2 拖拽无自动滚动 | `List` 绑 `Scroller`，指针进上下 60vp 带 `scrollBy(0, ±DRAG_STEP)`，70 ms 节流 | `pages/S7Market.ets:336-349/852/875-887` |
| I3 市场静息态 | 选 **(a) 维持现状**，理由见 §5 | 无代码改动 |

---

## 1. 版本与构建

- `app/AppScope/app.json5`：`versionCode: 1504`、`versionName: "0.15.4"`（其余字段未动）。

构建命令（**未** export `MSYS_NO_PATHCONV=1`）：

```
bash engine-ohos/scripts/build-hap.sh --app
```

完整日志：`qa_tmp/build-v0154.log`（exit 0）。末尾三段原文：

```
==> verify-app
11-05 09:14:45.623  INFO - Digest verify result: true, DigestAlgorithm: SHA-256
11-05 09:14:45.632  INFO - verify: Verify success
11-05 09:14:45.632  INFO - verify-app success

==> 产物
  文件                                                大小(B)  sha256   备注
  dist/LATENT-v0.15.4-arm64-unsigned.hap                 25363259  56ce1bdf 25M
  dist/LATENT-v0.15.4-arm64-sign.hap                     25444576  9c23d6c0 25M
  HAP 内 .spv: 41（期望 41）
  1158456  2026-11-05 09:13   libs/arm64-v8a/liblatent.so

安装: hdc install -r "/d/12423/Documents/project/SpektraLab-oh/engine-ohos/dist/LATENT-v0.15.4-arm64-sign.hap"
```

### 静态检查（三条全过）

```
$ python engine-ohos/scripts/check-invisibles.py .
没有不可见字符
$ python engine-ohos/scripts/check-fr-table.py .
FR 表实现位置：检查 47 个引用，问题 0 个
$ python engine-ohos/scripts/check-market-data.py .
films: 27 / 27   papers: 7 / 7   frames: 10 / 10
RESULT: PASS
```

---

## 2. B1 首页行式网格的内存（阻断项）

### 2.1 改了什么

1. 新增 `app/entry/src/main/ets/model/rowDataSource.ets`：`RowDataSource implements IDataSource`
   - `totalCount()/getData(index)` 直接读私有 `rows: ProjectMeta[][]`；
   - `setRows(next)` 整表替换后逐个 `listener.onDataReloaded()`；
   - `static keyOf(row)` = **整行 id + updatedAt** 拼接，删中间一项只让真正变了的行重建（对应审查 I5）。
2. `S1Home.ets:77` 新增 `private rowSource: RowDataSource = new RowDataSource();`；
   `S1Home.ets:111` 在 `reload()` 里 `this.rowSource.setRows(this.rowChunks())`（导入 / 删除 / 从编辑器返回都走 `reload`，所以只有这一处需要同步）。
3. `S1Home.ets:591` `gridRows()` 的 `ForEach(this.rowChunks(), ...)` → `LazyForEach(this.rowSource, ...)`，行键 `RowDataSource.keyOf(chunk)`；行内 `Row`/`layoutWeight(1)`/`fillers()` 全部原样，玻璃结构（`Scroll` 直接子节点 + 内容 `padding({top: glassBarInset()})`）**一字未改**。
4. 编译产物确认 LazyForEach 真的生成了节点（不是被编译器退化成 ForEach）：
   `app/entry/build/.../pages/S1Home.ts:701` → `LazyForEach.create("1", this, this.rowSource, __lazyForEachItemGenerateFunction, __lazyForEachItemIdFunc);`

### 2.2 为什么保留 `Scroll`（不换成 `List`）

`Scroll` 的 `Column` 里 `LazyForEach` 是按行切的，行数 ≤ 13（50 项 / 4 列）。玻璃的成立条件是「`HdsNavigation` 的直接子节点是滚动容器」，`Scroll` 已经是；换成 `List` 还要额外赌 `contentStartOffset` 在真机上能把内容滚过偏移区，风险更大，收益只是容器级懒加载，本项不需要。

### 2.3 为什么「已经用了 LazyForEach」还把卡片图降级到 `thumb.jpg`

`S1Home.ets:440-446`：

```
列表卡片统一用 480 长边的 thumb.jpg（≈0.7MB/张），不再优先 preview.jpg（1600 长边 ≈7.7MB/张）。
const path = meta.thumbPath.length > 0 ? meta.thumbPath : meta.previewPath;
```
`S1Home.ets:545` 追加 `.syncLoad(false)`（异步解码，不阻塞首帧）。

理由（也是一个必须写明的残余风险）：SDK 的 `lazy_for_each.d.ts` 没有声明「支持懒加载的容器白名单」，官方文档的口径是 `List/Grid/Swiper/WaterFlow` 才会真的懒加载，其他容器里的 `LazyForEach` 行为与 `ForEach` 一致；**本机真机掉线，无法用 PSS 实测 `Scroll` 内的 `LazyForEach` 是否真的只建视口内的行**。因此不能把 380 MB 的风险全押在「Scroll 内 LazyForEach 真懒」上，第二道保险是缩略图：

- 单卡解码：480×360×4 B = **691,200 B ≈ 0.66 MB**（4:3，`preview.jpg` 是 1600×1200）；
- 本项目上限 50 项：50 × 0.66 MB ≈ **33 MB**（即使容器把 50 张全挂上）；
- 对照旧写法：1600×1200×4 B = 7,680,000 B ≈ **7.32 MB/张**，50 张 = **366 MB**（按 1 MiB=1048576 折算是 348 MiB；审查报告里的 7.7/380 MB 是十进制口径）。
- 视觉不受损的依据：4 列时单卡宽 = (390 − 2×`SPACE.pageH`16 − 3×`SPACE.s`8) / 4 ≈ **83.5 vp**，3.5 倍屏 ≈ 292 px < 480，`thumb.jpg` 仍有余量。

### 2.4 编辑器行为逐条不变

`card()` 只动了 `Image` 的**取图来源**与新增 `.syncLoad(false)`；`.onClick(() => this.openEditor(meta.id))`、`.gesture(LongPressGesture({repeat:false, duration: LONG_PRESS_MS}))`（长按开动作面板）、`.draggable(false)`、`.borderRadius/.aspectRatio/.objectFit` 全部原样（`S1Home.ets:539-556`）。行键仍带 `updatedAt`，`ForEach(chunk, key = id-updatedAt)` 未变，从编辑器返回后该行重建、图刷新。

---

## 3. I1 配置页拖拽（List 内）

### 3.1 `onActionCancel` 已按「正常结束」处理（v0.15.3 就有，保留）

`S7Market.ets:799-801`：`onActionCancel(() => { this.dragEnd(); })`，而 `dragEnd()`（`:379-387`）同时做三件事：复位 `draggingId`、清 `dragAcc/dragLast`、`persist()` 落盘。旧版行号 `S7Market.ets:745` 附近即同一实现——这条本来就没有缺口，本次只补了一行注释说明为什么要留。

### 3.2 手柄手势：为什么是 `direction: PanDirection.Vertical`（而不是 `.parallelGesture` / `HitTestMode`）

`S7Market.ets:786` `PanGesture({ fingers: 1, direction: PanDirection.Vertical, distance: 2 })`。

- **加方向约束的作用**：手势识别器不再有「先等水平/竖直二选一」的模糊期，位移过 2 vp 就能在竞争里认领；`List` 的内置滚动 pan 需要自己的起始阈值，手柄上的纵向 pan 先成立。
- **为什么不用 `.parallelGesture`**：该 API 的语义是「**本组件**的手势与其**子组件**手势同时触发不互斥」（`common.d.ts` `parallelGesture(gesture, mask)` 的注释及 `GestureMask` 定义）。这里抢手势的是**祖先** `List` 的内置滚动，不是子节点，绑在手柄上不会改变与祖先的竞争结果。
- **为什么不用 `HitTestMode`**：`enums.d.ts:8220` 起的注释写得很明确——`Default`/`Block`/`Transparent`/`None` 只决定「自身/子节点/被遮挡的兄弟节点」谁参与命中测试，**祖先始终在触摸链上**，改它同样解决不了祖先的滚动 pan。
- **实际用的第二条保险**：`S7Market.ets:874` `.enableScrollInteraction(this.draggingId.length === 0)`——拖动期间关掉 `List` 的**手势**滚动（d.ts `common.d.ts:31451` `enableScrollInteraction(value: boolean)`「Sets whether to support scroll gestures」，关掉的是手势，滚动条与 `Scroller` 控制器的程序化滚动不受影响，I2 的 `scrollBy` 正靠它）。拖动中改这个属性只触发 `List` 属性 diff，不重建手柄节点（`configRow` 本来就随 `draggingId` 改 `backgroundColor`，v0.15.3 的拖拽高亮已证明这种中途属性更新不会打断手势）。
- **需真机确认的一条**：`enableScrollInteraction(false)` 是否真的不影响 `scrollBy`。若真机发现自动滚动不动，第一步就是去掉这一行（I2 优先），退回「方向锁 + 子节点优先」的默认仲裁。

### 3.3 `dragMove` 出窗口立即收手

`S7Market.ets:302-330`（`dragMove`）与 `:308` 的窗口判定：

```
const rowAt = this.rows().findIndex((row: MarketRow) => row.id === this.draggingId);
const listAt = rowAt + 1;   // 列表第 0 项是 headBlock
if (rowAt < 0 || listAt < this.firstRow - CACHED_ROWS || listAt > this.lastRow + CACHED_ROWS) {
  this.dragEnd();
  return;
}
```
窗口来自 `List.onScrollIndex(first, last)`（`:875-878`），`CACHED_ROWS = 6` 与 `.cachedCount(CACHED_ROWS)` 同一个常量（`:40/:871`），保证「判断的窗口 = 节点还活着的窗口」。

**为什么是 `可见窗口 ± cachedCount` 而不是「纯可见窗口」**：I2 的自动滚动会让被拖的行相对视口上漂（指针贴边、内容在滚），纯可见窗口判定会让长距离拖拽中途自我取消——两条需求会互相打架。取缓存窗口既满足 I1 的初衷（`draggingId` 不会因为行节点被回收而永久残留），又不打断 I2。`lastRow` 初值 999 是为了 `onScrollIndex` 还没回调时不会误判出窗口（`:101`）。

---

## 4. I2 拖拽自动滚动

- `S7Market.ets:94` `private configScroller: Scroller = new Scroller();`，`:852` `List({ space: 0, scroller: this.configScroller })`（只有配置态的列表需要，目录态未动）。
- 边界：`:880-887` `.onAreaChange` 写 `listTop/listBottom`（`Number(now.globalPosition.y)` / `+ Number(now.height)`，vp，与项目里 `PrintSlider.ets:122`、`S2Editor.ets:1867` 同一写法）。用实测边界而不是写死屏高，胶囊/手势条/分屏都能兼容。
- 指针位置：`:790-793` 从 `GestureEvent.fingerList[0].globalY` 取（`gesture.d.ts:1062` `FingerInfo.globalY`），`fingerList` 为空时传 -1（`autoScroll` 直接返回）。
- 规则（`:336-349`）：进上 60 vp 带 `scrollBy(0, -DRAG_STEP)`，进下 60 vp 带 `scrollBy(0, +DRAG_STEP)`，`DRAG_STEP = CONFIG_ROW_H/2 = 28`（复用现有常量，不新造量纲）。
- **不做过冲**：`DRAG_SCROLL_MS = 70` 节流（`:38/:339`）。`PanGesture.onActionUpdate` 是逐帧回调（~16 ms），不节流就是 28 vp/帧 ≈ 1700 vp/s，一碰边缘就飞到底；70 ms 一次 ≈ 400 vp/s，一次一笔。列表高度不足 120 vp 时两条带会重叠，`autoScroll` 开头直接 return（`:337`）。
- 顺序仍只由手指位移决定（`moveBy` 未改），滚动只是把更多行带进视口。

---

## 5. I3 市场静息态：选 (a) 维持现状

结论：**静息黑是结构决定的，不是回归**。`S7Market.ets:592-601` `headBlock()` 里玻璃条让位那一段是 `Row().width('100%').height(glassBarInset())` 的**透明占位**，静息时条子正下方本来就没有内容，`IMMERSIVE_GRADIENT_BLUR` 无内容可糊；只有列表滚动后行才会从条子下穿过（这也是 v0.15.2 那次改动的目标）。报告 §5 的亮度数据（市场 mean 16.2 / 首页 69.9）与该结构自洽。

不选 (b)（把占位压到 `glassBarInset() - 24`）的原因：那会让第一行（chip 行，自带 `glassColor` + `backgroundBlurStyle`）上移 24 vp 顶进标题区，chip 行与 `LATENT` 标题、`胶片/相纸/边框` 的排版间距全部要重排；而本条收益只是「静息时条子里多一条 24 vp 的模糊带」，**本机掉线无法用真机目测确认排版不坏**，按任务默认取 (a)。

---

## 6. 设备状态：掉线（无截图、无拖拽实测）

```
$ hdc list targets
[Empty]
$ hdc shell "echo ok"
[Fail]ExecuteCommand need connect-key? please confirm a device by help info
```
（hdc：`D:/Software/DevEco Studio/sdk/default/openharmony/toolchains/hdc.exe`）

因此以下验收项**未完成**，只能用代码级证据替代：

| 缺项 | 代码级证据 |
| --- | --- |
| 首页滚动 + 静止截图 | 结构未变：`S1Home.ets:811-822` 仍是 `Scroll { Column { gridRows; 底部占位 TAB_BAR_RESERVE+64 } .padding({top: glassBarInset()}) }`，只有 `gridRows()` 的容器换成 `LazyForEach` |
| 市场配置页拖拽前后顺序（dumpLayout 序号） | 拖拽数学未改语义：`moveBy` 仍只在 `visible` 上交换、再按旧槽位回填 `orderFull`（`S7Market.ets:357-377`）；`dragEnd` 仍 `persist()` |
| 「上下拖 3 格以上成功」实测 | 未做（掉线）。风险点见 §3.2 最后两条 |
| 50 项库的 PSS 增量 | 未做（掉线）；用 §2.3 的算式给上界 |

---

## 7. 本次未做（不在任务范围，留给下一版）

审查报告的 I4（chip 行滚走无回顶）、I5 之外的「建议」项（`glassBarInset` 的 0 值语义、`insetRev` 响应性、`HOME_COLS` 提常量、`fill-${slot}` 键、FAB 漏 `safeBottom` 等）均未改；I5（行键用整行 id）已随 `RowDataSource.keyOf` 一并解决。
