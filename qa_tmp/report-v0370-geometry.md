# v0.37.0 几何接线（Sprint B1）— 收尾报告

> 版本：**0.37.0 / versionCode 3700**（`app/AppScope/app.json5`）
> FR：**FR-106**（90° 步进旋转与镜像）、**FR-107**（片门锁定裁切）
> 引擎：**零改动**，未 `--rebuild-engine`；`engine-ohos/upstream/**` 只读
> 禁改清单确认未触碰：`pages/MainPage.ets`、`pages/S7Market.ets`、`pages/S6Settings.ets`、`components/GlassBottomTail.ets`、`app/entry/src/main/cpp/**`

---

## §1 上一轮遗留与本次补齐

| 项 | 开工时状态（已核实） | 本轮 |
|---|---|---|
| `model/geometryParams.ets` | 451 行、导出 26 个符号，完整（`toEngineKeys` / `isNeutralGeometry` / `sourceCropFor` / `centeredCrop` / `tightnessOf` / `panCrop` / `parseGeometry` / `sameGeometry` / `mockGeometryFrame` …） | **未改对外签名**；仅确认被 VM/UI 全量使用 |
| `tests/arkts/geometryParams.test.mjs` | 344 行，`35 passed / 0 failed` | 保持；**把它接进 `run.sh`**（此前不在门禁里，等于这套用例一直被跳过） |
| `EditorVM.ets` 几何层 | 大部分已接（`rotateQuarter` / `setMirrorH/V` / `setLockGate` / `setGeometryTightness` / `setGeometryPan` / `commitGeometry` / `runGeometryCommit` / `Snapshot.geometry` / `UndoLayer='geometry'` / `geometryJsonForSession`），**缺 `setGeometryRotation`（微调角度）** | 补 `setGeometryRotation()`；`Recipe.geometry` 读写补齐（`projectStore` + `applyRecipe` + `persistRecipeNow`）；mock 渲染两处（`renderLive` / `regradeLive`）接 `mockGeometryFrame`，否则模拟器上旋转裁切全是黑屏 |
| `pages/S2Editor.ets` | `geometry` 命中 **0**，UI 完全没接 | 新增 chip 5 颗 + 5 个 Builder（见 §4） |

一句话：**上一轮留下的是"模型层完整、VM 半接、UI 全无"**，本轮把 VM 收口 + UI 从零写完 + 三处状态同步补齐。

---

## §2 九键映射表

引擎九键出处 `engine-ohos/upstream/engine/src/core/params.cpp:61-68`，全部 **SHOOT / `live=false`**（"松手提交"是引擎硬约束，不是我们的取舍）。

| 引擎键 | 类型 | 合法域 | `GeometryParams` 字段 | 换算 | 谁发它 |
|---|---|---|---|---|---|
| `geometry_crop_x` | F | 0 … 1 | `crop.x`（**源图方向**） | `sourceCropFor(quarterTurns, crop).x` | `geometryParams.ets#toEngineKeys` |
| `geometry_crop_y` | F | 0 … 1 | `crop.y` | 同上 | 同上 |
| `geometry_crop_w` | F | 1e-4 … 1 | `crop.w` | 同上 | 同上 |
| `geometry_crop_h` | F | 1e-4 … 1 | `crop.h` | 同上 | 同上 |
| `geometry_rotation_deg` | F | −45 … 45 | `rotationDeg` | 原值（step 0.5） | `S2Editor#geoRotationPanel` → `setGeometryRotation` → `commitGeometry` |
| `geometry_quarter_turns` | I | 0 … 3 | `quarterTurns` | 原值，**只允许 0/90/180/270 四档** | `S2Editor#geoQuarterRow` → `rotateQuarter` |
| `geometry_flip_h` | B | 0/1 | `flipH` | 原值 | `S2Editor#geoMirrorPanel` → `setMirrorH` |
| `geometry_flip_v` | B | 0/1 | `flipV` | 原值 | 同上 → `setMirrorV` |

- `lockGate` **不在上表**：它是应用层"裁切框锁片门比例"开关，只影响我们算出的 `crop`，不发给引擎。
- **裁切框坐标系**：UI/VM 一律说**显示方向**坐标，`toEngineKeys()` 一处翻译成引擎**输入帧（源图）**坐标。所以「先转 90° 再拉左右微调」框不跳位；单测「旋转后裁切坐标换算」一组守这条。
- **为什么 90° 不能写成 `rotation_deg=90`**：`rotation_deg` 域上限 45（`validate_delta` 直接拒），且它是"在裁切框内部转"，不换宽高；换宽高必须走 `quarter_turns`。

---

## §3 松手契约与分流

**松手契约**（`EditorVM.ets:1857 commitGeometry()`）：

```
拖动中  onDraft → vm.setGeometryDraft(withGeometry(...))     只改 @Trace 草稿；不 set_params / 不重建
松手    onCommit → vm.commitGeometry()
          markPendingRebuild()                    ← 从点击那刻就算「显影中」（FR-102 的锁）
          clearTimeout(geometryTimer); setTimeout(..., DEBOUNCE_MS)
          → runGeometryCommit()
              before = pendingSnapshot ?? stateSnapshot()
              sameSnapshot(before, next) → 早退（不白跑、不留空撤销步）
              await pushShootCommit()             ← 与边框/前期同一次 set_params + 同一次重建
              pushHistory({ snapshot: before, layer: 'geometry', label: '几何' })
```

- 离散控件（0/90/180/270、H/V、锁片门）按下即松手，自己调一次 `commitGeometry()`（`Toggle` 没有 onCommit）。
- **连点只提交一次**：每次进 `commitGeometry()` 先 `clearTimeout`，0→90→180 三连点只发 `{"geometry_quarter_turns":2}`。
- **只发增量**：`geometryDelta(this.geometry, this.committedGeometry)` 与 `frameDeltaOrEmpty()` 合成同一次 `set_params`；整份八键只在建会话（`geometryJsonForSession()`）写一次。

**与 `cropPrepared()` 的分流**（design/15 §5.3）——两个裁切执行者互斥：

| 谁 | 条件 | 产出 |
|---|---|---|
| `prepareBorderFrame()` → `cropPrepared(base, aspect)` | **几何恒等** 且要换画幅比例 | 换一份 `PreparedImage`（`prepared +1/-1` 日志可见） |
| 引擎 `node_geometry` | **几何非恒等**（用户裁/转/镜像过） | 引擎内部裁，输入帧不动 |

`prepareBorderFrame()` 里一行短路：`if (!isNeutralGeometry(this.geometry)) { … 跳过自己的居中裁切 … }`，注释写明"否则同一张图被裁两次（app 一刀 + 引擎一刀）= 画幅对不上 + 画质白掉一层"。不让引擎全接管的原因：中性是绝大多数场景，多一次 `node_geometry` 就多一次全幅采样，A4 要求中性逐字节等于上一版。

---

## §4 UI 结构

「前期」页签（`deckParams()` tab2）chip 行尾部新增 5 颗，全部复用现有 chip 行与 `PrintSlider`（`compact: true`）：

| chip | 面板 | 控件 |
|---|---|---|
| 旋转 | `geoRotationPanel()` | `geoQuarterRow()`：`GEO_TURNS=[0,90,180,270]` 四颗离散按钮（选中琥珀）+ 「微调」`PrintSlider`（`GEO_ROTATE_SPEC` −45…45 / step 0.5 / neutral 0） |
| 镜像 | `geoMirrorPanel()` | H、V 两个 `Toggle`（复用 `switchRow` 观感） |
| 裁切 | `geoCropPanel()` | 紧度 `PrintSlider`（`GEO_TIGHT_SPEC` 0…80%，VM 侧 `tightnessOf`/`centeredCrop`）+ 「锁片门比例」开关，关掉时行内直写「关闭后会按片门形状再裁一次」 |
| 左右 | `geoPanPanel(0)` | 位置微调 `GEO_PAN_X_SPEC` −100…100（`panCrop`） |
| 上下 | `geoPanPanel(1)` | 同上 `GEO_PAN_Y_SPEC` |

常量在 `S2Editor.ets:122-166`；Builder 在 `:3882-4010`；分发在 `:3728-3739`（`deckChip === '旋转' | '镜像' | '裁切' | '左右' | '上下'`）。

**状态三处同步**：`Snapshot.geometry`（撤销/重做）、`UndoLayer` 增加 `'geometry'`（label「几何」，不触发调色重跑）、`Recipe.geometry?`（`projectStore` 读写 + `parseGeometry()`，旧配方缺字段按中性读，不抛）。

---

## §5 A4/A5 证据

### A4 恒等（**PASS**）

命令：`python qa_tmp/geo_a4_clean.py`（干净装包 `bm clean -n com.latentfilm.app -d` → mock → 内置样张 → 基线 hash → 前期 → 旋转 → 90° → 0° → 再 hash）。

| 项 | 值 |
|---|---|
| 裁剪框 | 画布**固定内块** `box=(300,1000,1000,1500)`（700×500） |
| 基线 | sha256 `f3db6911ecdd49ae19ad8a9379e8ce60935554a738fe2b5201ded7b4cc0c5999`，**1,050,000 B** |
| 90°→0° 回中性 | 同 sha256，**1,050,000 B** |
| `cmp` 意义 | **逐字节相同**（`qa_tmp/v0370-geo/a4.json` `identical: true`） |

日志 `qa_tmp/v0370-geo/log-a4.txt`：

```
（开档：grep -c "set_params" = 0   ← 八项全中性，一个几何键都不发）
[140632] set_params: {"geometry_quarter_turns":1} keys=shoot mock=1
[142903] history: push geometry/几何 depth=1
[148456] set_params: {"geometry_quarter_turns":0} keys=shoot mock=1
[150531] history: push geometry/几何 depth=2
```

→ A4 的两半都成立：**画布字节不变** + **中性不进 `set_params`（开档 0 行，不触发重建）**。

> 踩坑记录：最初用 `Image` 节点 bounds 当裁剪框，该节点**一直铺到页签下面**，参数面板的 90°/180° 按钮落进裁剪区，导致"回中性"永不相等（两次误判）。改固定内块后一次通过。

### A5 合法域（模拟器侧 **部分**，引擎断言未验）

| 档位 | 截图 | 日志 |
|---|---|---|
| 90° | `qa_tmp/v0370-geo/03-rot-090.jpeg` | `{"geometry_quarter_turns":1}` |
| 180° | `qa_tmp/v0370-geo/03-rot-180.jpeg` | `{"geometry_quarter_turns":2}` |
| 270° | `qa_tmp/v0370-geo/03-rot-270.jpeg` | `{"geometry_quarter_turns":3}` |
| 回 0° | `qa_tmp/v0370-geo/03-rot-000.jpeg` | `{"geometry_quarter_turns":0}` |
| 面板/页签 | `01-chips.jpeg`、`02-rotate-panel.jpeg`、`04-mirror-panel.jpeg`、`05-mirror-h-on.jpeg`、`06-crop-panel.jpeg`、`07-crop-tight.jpeg`、`08-pan-x-panel.jpeg` | `{"geometry_flip_h":true}` → `false`；裁切 4 档 `{"geometry_crop_x":0.007640,"geometry_crop_y":0.005000,"geometry_crop_w":0.984720,"geometry_crop_h":0.990000}` |

**未验**：`overscan: … is not the … gate's shape`（`engine-ohos/upstream/engine/src/pipeline/overscan.cpp:535`）本轮**一次都没被真引擎执行**——模拟器无可用 Vulkan，走 `mockGeometryFrame`（CPU 裁→转→镜像），不进 `pipeline/overscan.cpp`。判据在 `:528-533`：`fabs((frame_long/frame_short)/(gate_long/gate_short) - 1) > 0.05`，用 max/min 比 ⇒ 90°/270° 交换宽高天然安全，真正会触发的是"锁片门关掉后裁成任意比例"。

---

## §6 单测与门禁

| 门 | 命令 | 结果 |
|---|---|---|
| 几何单测 | `node engine-ohos/tests/arkts/geometryParams.test.mjs` | **35 passed / 0 failed**，`ALL OK (geometryParams)` |
| 全量 ArkTS | `bash engine-ohos/tests/arkts/run.sh` | rc=0；`PASS 12/12`、`PASS 55/55`、geometry 35，合计 **191** 条 `ok` |
| x86_64 构建 | `bash engine-ohos/scripts/build-hap.sh --app --abi x86_64` | **BUILD SUCCESSFUL**，`dist/LATENT-v0.37.0-x86_64-sign.hap` 27,547,104 B（`0cb06598`），已装 `127.0.0.1:5555` |
| arm64 构建 | `bash engine-ohos/scripts/build-hap.sh --app` | `dist/LATENT-v0.37.0-arm64-sign.hap` **27,403,623 B**（`b8bdd0ba`） |
| 模拟器装机 | `bm dump -n com.latentfilm.app` → `"versionCode": 3700` / `"versionName": "0.37.0"`（`127.0.0.1:5555`） |
| 发货检查 | `bash engine-ohos/scripts/verify-release.sh engine-ohos/dist/LATENT-v0.37.0-arm64-sign.hap` | **RESULT: PASS**（rawfile 齐全、无不可见字符、FR 表可解析、验签通过、profile type=debug） |
| 不可见字符 | `python engine-ohos/scripts/check-invisibles.py .` | rc=0 |
| FR 表 | `python engine-ohos/scripts/check-fr-table.py` | 128 个引用，**问题 0** |

**`check-fr-table.py` 的一个盲区**（本轮实测发现，未修，见 §7-5）：它只判「裸文件名」token（`...ets` 结尾），`file.ets#func` 这种带 `#` 的一律被 `token.endswith('.ets')` 过滤掉，`#func` 那条分支实际是死代码——所以它报的「128 个引用 / 0 问题」**不会**校验 FR-106/107 新写的 26 个 `#func`。这 26 个引用本轮另用一次性脚本核过：文件存在 + 文件里出现 `func(`/`func:`/`func =`，**0 处不存在**（`python` 临时脚本，输出 `bad: []`）。

`run.sh` 本轮补了两行（`cp .../geometryParams.ets → .build/geometryParams.ts` + 末尾执行 `geometryParams.test.mjs`）——这套 35 条用例此前**不在任何门禁里**。

单测五组：中性判定（八项默认；只动 `lockGate` 仍算中性）、夹取（0..1 / w,h ≥ 1e-4 / ±45 / 圈数取模）、序列化兼容（`undefined` / `null` / `{}` / 缺 `lockGate`）、旋转后裁切坐标换算（`sourceCropFor`↔`displayCropFor` 往返）、`sameGeometry`（同内容 true，差 1e-3 false）。

---

## §7 未验证

1. **引擎侧片门断言（A5 的真身）**：`overscan.cpp:535` 那条错误在模拟器上不可能出现（无 Vulkan → mock）。需真机或给 `overscan_raster` 加"非片门比例"用例：锁片门关 → 裁 3:2 → 开边框 → 期望日志出现 `is not the … gate's shape` 且不崩。
2. **真机手感**：0.5° 步长微调的抖动、`Toggle` 之后整条重建的等待感（几何是 SHOOT 层，比调色层重）。
3. **`lockGate` 关掉的画质**：按片门再裁一次 ⇒ 有效像素变少，观感需真机判断。
4. **`check-fr-table.py` 不校验 `file#func`**：`engine-ohos/scripts/check-fr-table.py:56` 的 `if not (token.endswith('.ets') or token.endswith('.test.mjs')): continue` 把带 `#func` 的 token 全丢了，`:59` 起的 `if func:` 分支永不可达。修它一行就够（改成 `path, _, func = token.partition('#')` 之后再判 `path.endswith(...)`），但一修可能让表里历史行的腐化 ref 一起变红——本轮不动门禁脚本，只在这里记账。
5. **模拟器只有 mock 证据**：A4 的"逐字节"是**画布像素**层面（PNG 解码后 raw 比对），不是导出文件的 `cmp`；真机跑真引擎后应补一次导出文件级 `cmp`。

---

## 摘要（14 行）

1. 版本 0.37.0 / 3700，引擎零改动（未 `--rebuild-engine`），禁改清单五项未触碰。
2. `geometryParams.ets` 对外签名未改；VM 补 `setGeometryRotation()`、`Recipe.geometry` 读写、mock 两处 `mockGeometryFrame`。
3. UI 新增 5 颗 chip（旋转/镜像/裁切/左右/上下）+ 5 个 Builder，复用 chip 行与 `PrintSlider`。
4. 九键映射：裁切四边 + 微调角度 + 四档 90° + H/V；`lockGate` 不是引擎键。
5. 裁切坐标系一处翻译（`sourceCropFor`），显示方向 ↔ 源图方向，转完再裁框不跳位。
6. 松手契约：拖动只改草稿，`onCommit → commitGeometry()` 防抖后走 `pushShootCommit()` 同一次 set_params。
7. 离散按钮按下即提交；连点靠 `clearTimeout` 合并成最后一笔。
8. 与 `cropPrepared()` 分流：几何非恒等时 `prepareBorderFrame()` 短路，裁切权交引擎，绝不双裁。
9. 状态三处同步：`Snapshot.geometry` + `UndoLayer='geometry'` + `Recipe.geometry?`（旧配方按中性读）。
10. **A4 PASS**：90°→0° 往返后画布固定内块 1,050,000 B sha256 逐字节不变；开档 `set_params` 行数 0。
11. **A5 部分**：90/180/270 截图与 `set_params` 全在合法域；`overscan` 片门断言因模拟器无 Vulkan **未验**。
12. 单测 35 passed，并首次接入 `run.sh`（全量 191 条 `ok`）；x86_64 + arm64 双构建通过，`verify-release.sh` **RESULT: PASS**。
13. `check-invisibles.py` rc=0、`check-fr-table.py` 128 引用 0 问题；FR-106/FR-107 由 ⬜ 升 🟡。
14. 文档：新建 `doc/05-开发文档/98-Sprint B1-几何接线.md`（九键表/松手契约/分流/A4·A5/回滚四条路径）；`doc/00` 升 v0.37.0 并加逐版条目。
