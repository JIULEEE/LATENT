# v0.57.3 报告：材料页品牌行独立成排（FR-202）

版本 5703 / 0.57.3；工作区 master，仅增量修改，未 commit。本轮只改材料页布局，引擎 / shader / 导出链路未动。

## 1 现象（用户反馈）

用户截图标注（浅色皮肤）：

1. 「这个 tab 放到胶片那三个 tab 和下面胶片图片的中间，把胶片的图片再往下挪动一点」——品牌筛选药丸与「胶片 / 边框 / 相纸」文字切换挤在同一行，层级不清、横滑区被挤压；要求品牌行单独一排，胶片图片整体下移。
2. 同图红框：「显影中，完成后可继续调整」提示条与画布中央「显影中」卡片仍是黑底，浅色皮肤下文字不可读——该项由 5d 在 **0.57.2** 修复（`DARK.bgRaised` / `textSecondary` / `lineStrong`，删除 `#5C000000` / `rgba(11,11,12,0.72)`），本轮复核确认已生效，不重复改。

## 2 改法与文件

| 文件 | 行 | 改动 |
|---|---|---|
| `app/entry/src/main/ets/theme/layout.ets` | 21–25 | `deckH` 注释改为「曲线 / 色彩 / 细节页签；材料页签见 materialDeckH」，新增 `readonly materialDeckH: number` 与 232 账目注释 |
| 同上 | 114 | `EDITOR` 新增 `materialDeckH: 232`（`deckH: 196` 不变） |
| `pages/S2Editor.ets` | 228 / 445 | 材料卡高注释改为 `232 = 18+8+28+8+28+8+112+22` |
| 同上 | 434–440 | 新增 `const MATERIAL_DECK_TOTAL = EDITOR.materialDeckH`；`DECK_TOTAL` 注释去掉材料页旧账 |
| 同上 | 3422–3427 | `filmBrandStrip()` 注释重写为「v0.57.3 起独立成排」，删除旧「同一行 / 卡图掉到 50vp」论证 |
| 同上 | 3502–3505 | 从 `materialTextSwitch()` 删除 `if (materialSub === 0) filmBrandStrip()`；「135 半格双帧」分支保留 |
| 同上 | 5250–5260 | 新增 `deckBodyHeight()`（`activeTab === 0 ? MATERIAL_DECK_TOTAL : DECK_TOTAL`）；`deckParamHeight()` / `deckOuterHeight()` 改用它 |
| 同上 | 5371 | deck 本体 `.height(DECK_TOTAL)` → `.height(this.deckBodyHeight())` |
| 同上 | 5397–5407 | `materialDeck()` 在文字切换与卡片行之间插入 28vp 品牌行：`materialSub === 0` 渲染 `filmBrandStrip()`，边框 / 相纸保留空行 |
| 同上 | 5241–5242 | `deckExpanded()` 注释补充「材料页多一行品牌筛选（232），互切允许图片区变化 36vp」 |

材料 deck 行序与账目：状态 18 + 间距 8 + 文字切换 28 + 间距 8 + **品牌行 28** + 间距 8 + 卡片 112 + 底 22 = **232**；卡图 112 − 26 = **86vp**（≥80 下限）。曲线 / 色彩 / 细节页签仍 196；曲线展开仍 +300。

## 3 验收数值

**静态结构（主会话复核）**
- `filmBrandStrip`：定义 L3429，唯一调用 L5401（位于材料 deck 品牌行内）；`materialTextSwitch` 内已无调用。
- `MATERIAL_DECK_TOTAL`：定义 L440，使用 L5252；`deckBodyHeight`：定义 L5251，使用 L5256 / L5260 / L5371。
- `materialDeck()` 子节点顺序 L5389–5412：状态行 18 → 文字切换 28 → 品牌行 28 → 卡片行 112，间距 3×8、底 22，合计 **232**；边框 / 相纸子页仍渲染同高 28 空行，卡片行 y 不变。
- 色值字面量：`grep -cE "#[0-9A-Fa-f]{6}|rgba\(" pages/S2Editor.ets` 改前 **22** → 改后 **22**（无新增）。
- `deckH` 仍 196；页面内无新增尺寸字面量，232 只来自 `EDITOR.materialDeckH`。

**真机 / dumpLayout**
- 待补：材料页 deck 实测 232、其它页签 196；品牌行 / 卡片行 bounds；三子页签切换卡片行 y 差 = 0；卡图 86×?；参数 ↔ 材料页照片区 36vp 变化。

## 4 门禁（0.57.3 最终源码，主会话复核）

| 门禁 | 结果 |
|---|---|
| `bash engine-ohos/scripts/build-hap.sh --app --no-sign` | **EXIT 0**，BUILD SUCCESSFUL，ArkTS ERROR **0** |
| HAP 产物 | `engine-ohos/dist/LATENT-v0.57.3-arm64-unsigned.hap`，**29,472,769 B**，sha256 `6306d552dacec9bc8098c39dcb7095d30704f9946dec535c1020982aabb3c32f` |
| HAP 内 `.spv` | **45/45**；`x86_64` 命中 **0**；`libs/` 仅 `arm64-v8a` |
| 包内文案回读 | `ets/modules.abc` 命中「品牌筛选单独成行」×1、「0.57.3」×1 |
| `bash engine-ohos/tests/arkts/run.sh` | **EXIT 0**，44 / 170 / 150 / 49 四组全通过，0 失败（changelog 组断言 `current 版本号为 0.57.3` 通过） |
| `python engine-ohos/scripts/check-ui-compliance.py` | **PASS**，69 处图标 · FAIL 0 · WARN 0 |
| `python engine-ohos/scripts/check-invisibles.py .` | **0** |
| `python engine-ohos/scripts/check-fr-table.py` | **248 引用 / 0 问题**（含 FR-196 改写与 FR-202 新增） |

## 5 版本与文档

| 文件 | 改动 |
|---|---|
| `app/AppScope/app.json5` | 5702 / 0.57.2 → **5703 / 0.57.3**（本轮唯一写入者） |
| `model/changelog.ets` | 最前插 0.57.3 三条；0.57.2 `current: false`；全数组恰好一条 `current: true` 且在首位 |
| `engine-ohos/tests/arkts/changelog.test.mjs` | current 版本断言 `0.57.2 → 0.57.3` |
| `design/18-UI硬约束与单一来源.md §1.1` | 冻结表：参数 deck 196（曲线/色彩/细节）/ 232（材料）；材料内部行 232 账目 |
| `design/26-v0.57.3-材料品牌行.md` | 本轮差异说明（含「参数 ↔ 材料页允许 36vp 变化」） |
| `design/23-v0.56.6-差异说明.md` | 追加「v0.57.3 推翻同行结论」追溯注记 |
| `doc/05-开发文档/45-FR实现对照表.md` | 新增 FR-202；FR-196 改为独立品牌行口径 |
| `doc/00-项目总览与路线图.md` | 版本行更新为 v0.57.3 |

## 6 真机待复验（模拟器无 Vulkan，不作最终判定）

1. 材料页 `uitest dumpLayout`：deck 高度 **232**，其它页签 **196**；卡图高度 **86vp**。
2. 三子页签（胶片 / 边框 / 相纸）来回切换：卡片行 `bounds.top` 差 = 0，无跳动；品牌行在边框 / 相纸子页为空白但仍占 28vp。
3. 参数页签 ↔ 材料页：照片区变化 36vp，顶栏 / 底部胶囊不位移；小屏（≤8.5″）照片区压到 `minHeight 120` 时无裁切。
4. 品牌横滑：独立行内不被文字切换挤占，右端药丸可完整露出；选中 / 切页复位「全部」仍正常。
5. 0.57.2 遗留：四皮肤下「显影中」提示条 / 中央卡片可读性一并复验。

## 7 已知未改

- 曲线展开只属于调色页签，材料页无 300 面板；材料页 deck 232 与展开逻辑无交叉。
- 参数 ↔ 材料页照片区 36vp 变化是设计要求，不是回归；已写入 `design/18 §1.1` 与 `design/26`。
- 本轮只出 `--no-sign` 验证包；release 签名包由 3d 统一出（`app/build-profile.json5` 不得提交证书材料）。

## 8 协作记录

- 5d 的 0.57.2（浅色浮层主题化）先落并释放 `pages/S2Editor.ets`；本轮在其工作树上增量修改，未回退任何 0.57.2 改动（`DARK.overlay` 仅保留全屏压暗用途）。
- 版本号单一写入者：本轮由本会话收口代理写 `app.json5` / changelog / 断言；未越界写 0.58.0 的 FR-203~206。
- 构建互斥：实现与收口两次构建前均确认无 `hvigor / build-hap / build-app-release` 进程。

## 9 发布载体（0.58.0，3d 收口）

本轮布局改动随后并入 **0.58.0** 正式包（`app.json5` = 5800 / 0.58.0，changelog 最前插 0.58.0，0.57.3 条目保留为 `current: false`）。主会话对最终包独立复核：

| 项 | 实测 |
|---|---|
| `dist/LATENT-v0.58.0-arm64-sign.hap` | **26,132,709 B**，sha256 `09bb39ae709477a045dd84922c36055c0dd43480683e3c0f1b3a6a7a90ab255b` |
| `dist/LATENT-v0.58.0.app` | **14,933,148 B**，sha256 `ad07815a57c21e4680211856f153f3620fff344f34618edd6239212283c4bf2d` |
| `verify-release.sh … --submit` | **RESULT: PASS**（签名验签、profile type=release、证书链、`.spv`、rawfile 引用、UI 合规全 ok） |
| `.spv` / 架构 | 45/45；`x86_64` 0；`libs/` 仅 `arm64-v8a` |
| 包内文案 | `modules.abc` 命中 0.57.3 的「材料页胶片图片下移」「品牌筛选单独成行」各 1 |

因此最终提审用 **0.58.0 的 `.app`**；`LATENT-v0.57.3-arm64-unsigned.hap` 仅为本轮中间验证包。
