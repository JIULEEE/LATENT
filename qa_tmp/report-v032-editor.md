# LATENT v0.32.0 · 编辑器（S2）改动报告

> 版本：`app/AppScope/app.json5` → `versionCode 3200` / `versionName "0.32.0"`
> 产物：`engine-ohos/dist/LATENT-v0.32.0-arm64-sign.hap`（25 201 347 B，sha256 首 8 位 `7ea67bcf`）
> 构建：`bash engine-ohos/scripts/build-hap.sh --app`（08:24，`verify-app success`）
> 设备：**未连接**。`hdc list targets` 只有 `COM3/COM4 UART Ready`（无 USB target），
> `hdc tconn 127.0.0.1:5555` → `[Fail]Connect failed`（模拟器也没起）。
> 因此所有需要真机/模拟器的证据（截图、dumpLayout、导出成片像素）**一条都没有**，
> 全部列进 §6。下面 §1–§4 是**代码级**证据 + 可复算的数值。
> 只改了允许的 4 个文件：`pages/S2Editor.ets`、`model/editorGuide.ets`、`app/AppScope/app.json5`
> （`components/ParamHelpSheet.ets` 未改，理由见 §2.4）。

---

## §1 显影/加载期间禁交互 + 防连击

### 1.1 方案：满屏透明拦截层（而不是逐个 `.enabled()`）

`app/entry/src/main/ets/pages/S2Editor.ets:3735` 新增 `@Builder renderingLock()`，
由 `build()` 的根 `Stack` 在**最后一个子节点**挂出（`S2Editor.ets:2134`）：

```ts
if (this.renderingLocked()) { this.renderingLock() }
```

判据（`S2Editor.ets:1484`）：

```ts
private renderingLocked(): boolean { return this.vm.renderState === 'render'; }
```

拦截层本体：

```ts
Column() { if (!this.frameReady()) { /* LoadingProgress + 显影中 N% 药丸 */ } }
  .width('100%').height('100%')
  .justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
  .backgroundColor(Color.Transparent)          // 不显示颜色
  .hitTestBehavior(HitTestMode.Block)          // 自己收事件，兄弟节点收不到
  .onClick(() => { /* 故意留空：吞掉点击 */ })
```

**为什么选拦截层**（二选一里选这个的理由）：
1. 本页有 **20+ 个可点节点**——参数滑杆与加减、chip、五页签胶囊、导出菜单、撤销/重做、
   分屏浮钮与拖拽、胶片/边框/相纸卡片行、每个 `!` 图标。逐个 `.enabled()` 必须一次不漏地
   列全，**漏一个就是「按了没反应」或更糟的「按了但状态被改了」**；一层 Block 是结构性保证。
2. 以后新增控件自动被盖住，不需要再维护一张「哪些控件要禁用」的清单。
3. 顶层 `Block` 同时盖住了**分屏拖拽**（`Gesture` 挂在照片节点上，不是 `onClick`，
   `.enabled()` 对此无效——这是逐控件方案真正的坑）和 `bindSheet` 之外的所有浮层。
4. 顺序保证：`imprintLayer()`（2130）→ `renderingLock()`（2134）→ 锁永远在最上面。

「显影中 N%」提示保留：`frameReady()` 为真时照片上已有药丸（`S2Editor.ets:1636`），
本层此时不画药丸（避免两层叠加）；首帧未到（`!frameReady()`）时由本层补一个同样的药丸。

### 1.2 防连击：300 ms 同键节流

`S2Editor.ets:93` `const TAP_GUARD_MS = 300;`，`S2Editor.ets:1489`：

```ts
private tapAllowed(key: string): boolean {
  if (this.renderingLocked()) return false;              // 显影期全锁
  const now = Date.now(); const last = this.lastTapAt.get(key);
  if (last !== undefined && now - last < TAP_GUARD_MS) return false;
  this.lastTapAt.set(key, now); return true;
}
```

接入点（每处都是 `if (!this.tapAllowed(k)) return;`，键名按操作区分，互不连坐）：

| 操作 | key | 行 |
|---|---|---|
| 返回 | `back` | 1290 |
| 撤销 / 重做 / 导出菜单 | `btn:undo` `btn:redo` `btn:export` | 1457 |
| 直方图/信息 | `histo` | 1356 |
| 分屏浮钮 | `split` | 1390 |
| 五页签胶囊 | `tab:<index>` | 1899 |
| `!` 说明 | `help:<label>` | 2581 |
| 胶片卡片 | `film:<id>` | 2840 |
| chip | `chip:<label>` | 2889 |
| 边框卡片 / 无边框 | `frame:<id>` / `frame:none` | 3054 / 3000 |
| 相纸卡片 | `paper:<id>` | 3107 |
| 一键测量/撤销测量 | `latitude` | 3276 |
| 导出档位 | `exportMode:<index>` | 3608 |
| 导出 DI / LUT | `export:di` | 3628 |
| 保存到图库 | `export:save` | 3646 |
| 背印「设置」/ 选项 / 完成 | `imprint:open` `imprint:<label>` `imprint:done` | 3442 / 3466 / 3516 |

**导出另加重入保护**：`runExportMode()`（2687）与 `runDIExport()`（2730）都是

```ts
if (this.exporting || this.vm.exportState === 'running') return;
```

`this.exporting` 是页面局部量，页面重建（换胶片 → HAP 内实例重建）后会归 false，
而 `EditorVM` 的导出任务可能还在跑（`exportState === 'running'`），所以两个条件都要看。

**证据缺口**：要求的是「渲染中连点 5 次导出/撤销/切页签全部无响应（截图 + 计数日志）」。
设备不在，**这条没有做**，见 §6-1。代码层面可复算的是：`renderingLocked()` 为真时
上表 16 个入口**全部**在函数第一行返回 false，不存在绕过路径（`grep -c "tapAllowed(" = 18`，
其中 16 处消费 + 1 处定义 + 1 处 `renderingLocked` 内的早退）。

---

## §2 日期背印（补完整）

### 2.1 引擎支持什么 vs 现在 UI 暴露什么

引擎侧事实来源：`engine-ohos/upstream/engine/src/core/params.cpp:162-190`（键与区间）、
`engine-ohos/upstream/engine/src/pipeline/overscan.cpp`（`date_imprint_*` 语义、报错文案、七段/点阵字面）。

| 引擎键 | 区间 / 取值 | 引擎语义 | v0.31 及以前 UI | **v0.32.0 UI** |
|---|---|---|---|---|
| `date_imprint_active` | bool | 画不画 | 开关 ✅ | 开关 ✅ |
| `date_imprint_text` | 字符串（App 侧 `sanitizeDateText` 截 24 字） | 日期字串 | ❌ 无入口（默认空 → 引擎不画） | **格式 3 档** ✅（`'26 9 28` / `'26 09 28` / `26 9 28`） |
| `date_imprint_style` | `lcd` \| `dots` \| `data` | 七段 / 点阵 / 数据行 | ❌ | **未开放**（见 2.3 缺口 A） |
| `date_imprint_corner` | `br` \| `bl` \| `tr` \| `tl` | 落哪个角 | ❌ | **位置 4 档** ✅ |
| `date_imprint_size` | 0.4–3.0 | 片边字高 ≈ `1.3 × k` mm（`dots` 面 `0.95 × k`） | ❌ | **字号 3 档**（0.7 / 1.0 / 1.6 → ≈0.9/1.3/2.1 mm）✅ |
| `date_imprint_ev` | −2–8（默认 3.5） | 曝光 `e = kMidGrey × 2^ev` | ❌ | **亮度 3 档**（1.5 / 3.5 / 5.5）✅ |
| `date_imprint_placement` | `frame` \| `rebate` | 画在画面上 / 片边上 | ❌ | ❌ 未开放（`rebate` 需开透扫，见 2.3 缺口 B） |
| `date_imprint_inset_x/y` | 0–30 | 距片边内缩 | ❌ | ❌ 未开放（引擎默认内缩已够；再加两个滑杆会把 84vp 的参数区撑爆） |
| `date_imprint_text_b` / `date_imprint_data_text` | 字符串 | 点阵第二行 / 数据行文本 | ❌ | ❌ 未开放（只对 `dots`/`data` 有意义） |
| **颜色** | — | **没有颜色键**：字色取胶片自己的 `date_rgb`（Portra 暖橙、E100 偏紫） | — | 面板底部一行明说「颜色由胶片决定（引擎无颜色键）」 |

### 2.2 UI 结构（为什么不是一行行滑杆）

`shootDeck()` 的「背印」分支（`S2Editor.ets:3208`）由 1 行变 2 行：

```
日期背印            [开关]      ← 40vp，note 显示 `'26 9 28 · 右下 · 中`
格式 · 位置 · 字号   [设置]      ← 40vp，仅 frameSupported && 打开时出现
```

40 + 40 = 80 ≤ `DECK_PARAMS_H` 84 → **切 chip 不会把照片顶动**（本页的硬约束）。
点「设置」弹半屏浮层 `imprintLayer()`（`S2Editor.ets:3492`），四组胶囊 + 每个组标题一个 `!`。

- 打开开关时若 `date_imprint_text` 为空 → 自动写 `'26 9 28` 再提交
  （引擎拿空串**什么都不画**，不预填用户会以为功能坏了）。
- 每次改动 = `setFrameDraft` + `commitFrame` + 关闭面板：因为改完立刻进入
  `renderState === 'render'` → §1 的锁会把面板一起盖住，不关就是「点了没反应」。
- 浮层不用 `.bindSheet`：说明弹框（`helpSheet`）本身是 `bindSheet`，两层 sheet 抢同一槽位；
  自己画一层反而能把它压在下面（`imprintLayer` 在 `helpOpen` 的 sheet 之下、锁之上）。

### 2.3 缺口（本版没做的，以及为什么）

**A. `dots` / `data` 两种样式做不出来 —— 卡在 `model/frameParams.ets`（不在允许改的文件清单里）。**
该文件 `asStyle()` 只能产出 `'lcd' | 'led'`：

```ts
// app/entry/src/main/ets/model/frameParams.ets
export type FrameStyle = 'lcd' | 'led';
value === 'led' ? 'led' : 'lcd'
```

而引擎只认 `lcd | dots | data`，非法值报
`date_imprint: unknown style '<x>' (lcd, dots, data)`（`overscan.cpp:2220` 附近）。
即：**UI 现在根本送不出 `dots`/`data`**，`'led'` 是历史遗留的非法值。
要开这两种样式，需在 `frameParams.ets` 改 `FrameStyle` 与 `asStyle()`（一行），
再在 `imprintLayer()` 里加一组「字面」胶囊——已列入下一版待办。
**这就是「格式」这一项在 UI 上是三种日期写法、而不是三种字面的原因**，不是偷工。

**B. `placement: rebate` 与 120 画幅的片边背印需要开透扫**，引擎报
`date_imprint: placement 'rebate' requires overscan` / `a 120 format requires overscan`。
本版不透出，避免造出「选了就失败」的控件。

**C. 像素证据未做**（§6-2）：需要真机导出成片后裁右下 300×80 数非底色像素。

### 2.4 文案

`model/editorGuide.ets`：改写 `日期背印（背印 chip）`（原来写着「当前版本只开放开关」
「样式（LCD/LED）」——后者是错的），新增 4 条：`背印格式`、`背印位置`、`背印字号`、`背印亮度`，
每条按本文件既有口径写「是什么 / 变大变小会怎样 / 建议值」。
`!` 直接从 `findGuideEntry()` 查同一段话，所以 **`components/ParamHelpSheet.ets` 不需要改**
（它只渲染，不存文案）。面板行标题显示「格式/位置/字号/亮度」，`helpBadge()` 传的是
带前缀的 `背印格式` 等，避免与别的参数撞名（没有加 `格式`→`背印格式` 这种泛化别名：
一旦别处出现同名字段就会被劫持）。

---

## §3 边框 / 相纸卡片回退素材 + 标签不裁

### 3.1 素材（已 `ls -la` 确认，全部 2026-11-05 23:11）

`app/entry/src/main/resources/rawfile/spk/covers/`：

- `frame_<id>.png` **10 张**：`135` `135_half` `135_xpan` `120_645` `120_6x6` `120_6x7`
  `120_6x8` `120_6x9` `120_6x12` `120_6x17`（7 个 120 画幅 + 3 个 135 画幅）
  —— 与 `FRAME_FORMATS` 的 10 个 id **一一对应**（`model/frameParams.ets:70-79`），没缺口。
- `paper_<id>.png` **7 张**：`kodak_portra_endura` `kodak_endura_premier` `kodak_supra_endura`
  `kodak_ultra_endura` `kodak_ektacolor_edge` `fujifilm_crystal_archive_typeii` `ilford_multigrade_iv_rc`
  —— 与 `ALL_PAPERS` 的 7 个 id **逐字相同**（`model/materials.ets:213-246`）。
- 单文件 39–51 KB，`320×400`（4:5，与卡片 `FRAME_COVER_AR = 0.8` 同比例，`Cover` 不裁内容）。

### 3.2 代码

- 新增 `frameCoverSrc(frameId)`（`S2Editor.ets:2340`）：
  `$rawfile(\`spk/covers/frame_${frameId}.png\`)`。
- `frameDeck()` 里**删掉了白块分支**（原来 `Column().backgroundColor(Color.White)`），
  现在 `else` 走素材图（`S2Editor.ets:3029`），`objectFit(Cover)`；渲染图那条仍是
  `file://<jpeg>` + `Contain` + `onError → dropFramePreview()`（文件被服务端 prune 时立即回退素材图）。
- 相纸侧本来就有 `$rawfile(\`spk/covers/paper_${id}.png\`)` 兜底（`S2Editor.ets:2417`），未改。
- 卡片白块彻底消失：全文件 `grep "Color.White"` 在 `frameDeck()` 内已为 0。

### 3.3 标签不裁（根因 + 修法）

根因是**算术**，不是字号：旧 `CARD_TEXT_H = 22`，卡片里 `Column({space:4})` 的实际占用是

```
图 118 (deckTotal 140 − 22) + 间距 4 + 文字行 18 = 140 = deckTotal  ← 间距那 4vp 没进预算
```

于是文字行只剩 18 − 0 可用而 `List` 又把最后 4vp 裁掉 → 「135 全画幅」「Portra Endura」
下半截被切。

修法（`S2Editor.ets:91-93`）：`CARD_TEXT_H = 26`（= 4 间距 + 18 文字 + 4 余量），
文字行显式 `.height(CARD_LABEL_H /* 18 */)` + `.lineHeight(13)` + `.textAlign(Center)`
+ `.width('100%')`：

```
图 114 + 间距 4 + 文字 18 = 136 ≤ 140   ← 留 4vp 余量，不再裁
```

胶片 / 边框 / 相纸三条卡片行（`FILM` 2835、`frame` 2995/3049、`paper` 3102）统一改了这一处常量。

---

## §4 胶片卡片加宽

| | 改前 | 改后 |
|---|---|---|
| 卡片 `Column` 宽 | 58 | **100**（`FILM_CARD_W`，取 96–110 区间中值） |
| 缩略图 `Image` 宽 | 54 | **96**（`FILM_IMG_W`） |
| 图高 | `deckTotal − 22` = 118（140 时） | `deckTotal − 26` = **114** |
| 卡片总高 | 140 | **136**（≤ deckTotal，与其它页签同一 `deckTotal`） |
| `List` 间距 | `SPACE.s` = 8 | 不变 |

- 高度仍由同一个 `deckTotal`（`clamp(round(screenVp*0.15), 140, 168)`）决定，
  `deckParams()` 在 tab0/3/4 用满 `deckTotal` → **五个页签总高不变**，照片位置不动。
- 横向：`pageH 16` 起，卡片 100 + 间距 8 → 步进 108（改前 66）。
  1320 px 宽（3.5 px/vp，377vp）下一屏可见 **3.3 张**（改前 5.5 张）——
  用户说「可少露几张」，符合预期；首项仍从 `x = 16` 开始，不被裁。
- 9sp 的胶片名在 100vp 内单行不截断（最长的 `Ektachrome E100` 约 78vp）。

**dumpLayout 前后 bounds：未取到**（设备不在，§6-3）。上面是可复算的解析值，
真机实测值请按 §6-3 的命令补一次即可。

---

## §5 门禁

| 门禁 | 命令 | 结果 |
|---|---|---|
| ArkTS 参数契约 + 印相读数 | `bash engine-ohos/tests/arkts/run.sh` | **全过**（`printui: 21 passed, 0 failed`；`paramsContract: 8 passed`） |
| 不可见字符 | `python engine-ohos/scripts/check-invisibles.py .` | **没有不可见字符** |
| FR 表实现位置 | `python engine-ohos/scripts/check-fr-table.py` | **检查 86 个引用，问题 0 个** |
| 构建 + 签名 + 校验 | `bash engine-ohos/scripts/build-hap.sh --app` | `BUILD SUCCESSFUL`，`verify-app success`，HAP 内 `.spv: 44（期望 44）` |
| 产物自检（新代码真进去了） | `unzip -p … | grep -a` | `背印格式` / `显影中，暂不可操作` / `spk/covers/frame_` 各命中 1 次 |

> 关于「并行代理重装导致错图」：本轮的 HAP 是 08:24 构建、`versionName=0.32.0`、
> 且 abc 里能查到本轮新字符串——但**没装上去**（设备不在），所以也没有错图风险，
> 只是缺少全部真机证据。

---

## §6 未验证（设备缺失导致的全部缺口）

设备状态：`hdc list targets` → 只有 `COM3/COM4 UART Ready`（拷屏/调试串口，不是设备）；
`hdc -t 2NP0224A10015764` → `[Fail]Not match target founded`；
`hdc tconn 127.0.0.1:5555` → `[Fail]Connect failed`（模拟器镜像未安装，`tools/emulator` 里只有 `emulator.json` 没有 AVD）。
**HAP 未安装、App 未启动、一张截图都没有。**

1. **§1 连点 5 次的计数日志/截图**：未做。补法：装 HAP → 进编辑器 → 拨任一滑杆让
   `renderState==='render'` → 2 秒内连点导出/撤销/切页签各 5 次 → `hdc shell hilog -r | grep -i latent`
   应无对应动作日志，且界面停在原页签。
2. **§2 背印像素证明**：未做（`qa_tmp/imprint-crop.png` 不存在）。补法：背印打开 + `'26 9 28` /
   右下 / 中 / 标准 → 导出 → 裁右下 300×80 → 数非底色像素（期望 >100；关掉背印的对照 ≈0）。
3. **§4 dumpLayout 前后 bounds**：未做。补法：`uitest dumpLayout` 取胶片卡片
   `bounds`（期望 `[16,y][116,y+136]`，改前 `[16,y][74,y+140]`）。
4. **§3 边框 10 张 / 相纸 7 张整页截图**：未做。代码路径已确保「渲染图 → 素材图」二级回退，
   但**素材图实际画出来是什么样**（是否有白块、标签是否完整）只能上机看。
5. **§3 素材图缺失时的行为**：若某 id 的 `frame_<id>.png` 缺失，`Image($rawfile)` 会画空白
   （比白块好，但仍是空洞）。本版 10/10、7/7 都对得上，所以只算已知风险，不算 bug。
6. **§2 `dots`/`data` 样式**：受 `model/frameParams.ets`（不在允许清单）限制，未开放。
7. 三个门禁全过，但 `check-*` 都不覆盖 ArkUI 布局，**§3 的「标签不裁」与 §4 的「宽度」在真机上的
   实际观感**仍需 §6-3/§6-4 的截图确认。

---

## 摘要（最后 15 行）

1. 版本 → `3200 / 0.32.0`；HAP 已构建签名（`LATENT-v0.32.0-arm64-sign.hap`），**未安装**（设备不在）。
2. §1 用「根 Stack 最后一层满屏透明 `HitTestMode.Block`」禁交互，而不是逐个 `.enabled()`——
   20+ 个可点节点 + 分屏 `Gesture` 决定了逐控件方案必漏。
3. §1 全部 15 个入口加 `tapAllowed(key)` 300ms 同键节流；导出额外认 `vm.exportState==='running'`。
4. §2 背印从「只有一个开关」补成「开关 + 设置面板（格式/位置/字号/亮度）」。
5. §2 每个控件都有 `!`，文案写进 `model/editorGuide.ets`（新增 4 条 + 改写总条）。
6. §2 **颜色没有键**（字色由胶片 `date_rgb` 决定），面板底部明说，不摆假控件。
7. §2 **`dots`/`data` 样式做不了**：`frameParams.ets` 的 `asStyle()` 只产出 `lcd|led`（后者是非法值），
   该文件不在允许清单 → 本版「格式」= 三种日期写法，缺口已记。
8. §2 像素证明（裁右下 300×80 数像素）**未做**——无设备。
9. §3 边框卡片白块删除，改回退 `rawfile/spk/covers/frame_<id>.png`（10/10 对得上）。
10. §3 相纸 7/7 素材对得上（本就已兜底）。
11. §3 标签被裁的根因是「4vp 间距没进 `CARD_TEXT_H` 预算」，改成 26 = 4+18+4，文字行固定 18vp。
12. §4 胶片卡 58 → 100（图 54 → 96），高 140 → 136，仍走同一 `deckTotal`，一屏 5.5 → 3.3 张。
13. 门禁：`tests/arkts/run.sh` 全过、`check-invisibles.py` 干净、`check-fr-table.py` 0 问题。
14. 产物自检：HAP 的 `modules.abc` 里能查到 `背印格式` / `显影中，暂不可操作` / `spk/covers/frame_`。
15. 结论：**代码完成、门禁通过、无任何真机证据**；§6 列出了 7 条待补，设备接上后按 §6 的命令逐条补即可。
