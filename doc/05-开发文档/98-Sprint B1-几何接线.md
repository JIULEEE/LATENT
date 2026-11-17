# 98 · Sprint B1 — 几何接线（G 档）

> 版本：**v0.37.0（versionCode 3700）** · 2026-11-06
> 对应 FR：**FR-106**（90° 步进旋转与镜像）、**FR-107**（片门锁定裁切）
> 设计依据：`design/15-Sprint B-调色层与几何.md` §5（几何必须在引擎之前）、§5.3（与 `cropPrepared` 的分流）、§6.1（G 档范围）、§7.1–§7.2、§9（锚点 A4/A5）
> 引擎侧只读：`engine-ohos/upstream/**` 本轮**零改动**（未 `--rebuild-engine`）

---

## 1. 这一轮到底接了什么

v0.35.0 的 Sprint B1 只做了**调色层**；`model/geometryParams.ets` 与 `quarter_turns` 提交链当时都不存在，FR-106/FR-107 挂着 ⬜。本轮把中间三层补齐：

| 层 | 文件 | 改了什么 |
|---|---|---|
| 纯函数 | `app/entry/src/main/ets/model/geometryParams.ets` | 八项几何的**唯一真源**：`GeometryParams` / `clampGeometry` / `toEngineKeys` / `isNeutralGeometry` / `sourceCropFor` / `centeredCrop` / `tightnessOf` / `panCrop` / `parseGeometry` / `sameGeometry` / `mockGeometryFrame` |
| 状态机 | `app/entry/src/main/ets/viewmodels/EditorVM.ets` | `geometry`（草稿）+ `committedGeometry`（已提交）；`setGeometryDraft()` 只改字段，`commitGeometry()` 走 SHOOT 那条重建链路；`Snapshot` / `UndoLayer('geometry')` / `Recipe` 三处同步 |
| UI | `app/entry/src/main/ets/pages/S2Editor.ets` | 「前期」页签 chip 行尾部加 5 颗：**旋转 / 镜像 / 裁切 / 左右 / 上下**，复用现有 chip 行与 `PrintSlider` |

三层的关系只有一条铁律：**UI 永远只写草稿，引擎只认已提交**。所以 A4 不是「碰巧看起来一样」——中性时草稿与已提交相同，`geometryDelta()` 返回空串，`set_params` 一个键都不发。

---

## 2. 九键映射表

引擎九键（`engine-ohos/upstream/engine/src/core/params.cpp:61-68`，全部 **SHOOT 层、`live=false`**，即"松手提交"是引擎侧的硬约束，不是我们的选择）：

| 引擎键 | 类型 | 合法域 | `GeometryParams` 字段 | 换算 | 出处调用点 |
|---|---|---|---|---|---|
| `geometry_crop_x` | F | 0 … 1 | `crop.x`（**源图方向**） | `sourceCropFor(quarterTurns, crop).x` | `geometryParams.ets#toEngineKeys` |
| `geometry_crop_y` | F | 0 … 1 | `crop.y`（源图方向） | 同上 | 同上 |
| `geometry_crop_w` | F | 1e-4 … 1 | `crop.w`（源图方向） | 同上 | 同上 |
| `geometry_crop_h` | F | 1e-4 … 1 | `crop.h`（源图方向） | 同上 | 同上 |
| `geometry_rotation_deg` | F | −45 … 45 | `rotationDeg` | 原值（微调滑杆，step 0.5） | `S2Editor#geoRotationPanel` → `setGeometryRotation` |
| `geometry_quarter_turns` | I | 0 … 3 | `quarterTurns` | 原值（0/90/180/270 **只允许四档**） | `S2Editor#geoQuarterRow` → `rotateQuarter` |
| `geometry_flip_h` | B | 0/1 | `flipH` | 原值 | `S2Editor#geoMirrorPanel` → `setMirrorH` |
| `geometry_flip_v` | B | 0/1 | `flipV` | 原值 | 同上 → `setMirrorV` |

三条换算上的坑：

1. **裁切矩形是「显示方向」还是「源图方向」**——`toEngineKeys()` 里包了一层 `sourceCropFor()`。用户在**已旋转 90° 的画面**上拉「左右」微调，改的是显示坐标；而 `geometry_crop_*` 永远是**引擎输入帧（源图）**坐标。两层坐标都由 `geometryParams.ets` 一处翻译，UI 与 VM 只说显示方向，所以旋转后再裁不会出现"框跳位"。（单测 `geometryParams.test.mjs` 的「旋转后裁切坐标换算」一组就在守这条。）
2. **任意角度不大于 45°**——引擎把 `rotation_deg` 叠加在 `quarter_turns` 之上且在裁切框**内部**旋转，所以 90° 整转必须走 `quarter_turns`（换源帧坐标 + 换宽高），不能写成 `rotation_deg = 90`（会被 `validate_delta` 直接拒）。UI 侧因此是「四个 90° 按钮」+「−45…45 微调」两件套，而不是一根 0…360 的滑杆。
3. **`lockGate` 不是引擎键**——它是应用层的"裁切框锁片门比例"开关（`geometryParams.ets#clampGeometry` / `centeredCrop` 用它挑比例），只影响我们算出来的 `crop`，不发给引擎。所以它没有出现在上表里。

---

## 3. 松手契约（为什么不是拖动就发）

几何属 **SHOOT 层**：改它要重跑整条 `film_render → 存片 → 显影` 链路（模拟器上一次 900×600 也要 0.3 s 以上），拖动中每帧都发等于把滑杆变成卡顿制造机。契约因此分两半：

```
拖动中  PrintSlider.onDraft → vm.setGeometryDraft(withGeometry(...))
        └─ 只改 this.geometry（@Trace），dirty 置位；不 set_params、不重建、不动 committedGeometry

松手    PrintSlider.onCommit → vm.commitGeometry()
        └─ markPendingRebuild()            ← 从点击那一刻就算"显影中"（FR-102 的锁）
           clearTimeout(geometryTimer); setTimeout(..., DEBOUNCE_MS)
           → runGeometryCommit()
               ├─ before = pendingSnapshot ?? stateSnapshot()
               ├─ sameSnapshot(before, next) → 早退（不白跑、不在撤销栈留空步）
               ├─ await pushShootCommit()   ← 与边框/前期共用：一次 set_params + 一次重建
               └─ pushHistory({ snapshot: before, layer: 'geometry', label: '几何' })
```

- **离散按钮**（0/90/180/270 四颗、H/V 两个开关、锁片门开关）按下即松手，所以 `rotateQuarter()` / `setMirrorH()` / `setMirrorV()` / `setLockGate()` 自己调一次 `commitGeometry()`——它们**不走** `onCommit`，因为 `Toggle` 没有"松手"事件。
- **连点只提交一次**：`geometryTimer` 每次先 `clearTimeout`，所以 0→90→180 三连点只发最后一笔（`set_params: {"geometry_quarter_turns":2}`）。
- **提交只发增量**：`pushShootCommit()` 里 `geometryDelta(this.geometry, this.committedGeometry)`，与边框 `frameDeltaOrEmpty()` 合成**同一次** `set_params`。整份八键只在建立会话时写一次（`geometryJsonForSession()`，`EditorVM.ets:3315`）。

---

## 4. 与 `cropPrepared()` 的分流（design/15 §5.3）

同一个"裁切"在仓库里有两个执行者，必须互斥：

| 谁 | 何时用 | 产出 |
|---|---|---|
| `EditorVM#prepareBorderFrame()` → `cropPrepared(base, aspect)` | **几何恒等** 且需要换画幅比例（改画幅/开关边框） | 换一份 `PreparedImage`（`prepared +1/-1` 日志里能看到） |
| 引擎 `node_geometry` | **几何非恒等**（用户裁过/转过/镜像过） | 只在引擎内部裁，输入帧不动 |

实现上是 `prepareBorderFrame()` 里一行短路：

```ts
// ★ 与 cropPrepared() 的分流（design/15 §5.3）：几何非恒等时裁切交给引擎的
//   node_geometry，prepareBorderFrame() 必须**跳过**自己的居中裁切分支，
//   否则同一张图被裁两次（先 app 裁一刀、引擎再裁一刀）= 画幅对不上 + 画质白掉一层。
if (!isNeutralGeometry(this.geometry)) { … 跳过 … }
```

为什么不干脆全交给引擎？因为"没动过几何"的用户占绝大多数，那条路径上多一次 `node_geometry` 就多一次全幅采样，而 A4 要求**中性时逐字节等于上一版**——所以中性走旧的 `cropPrepared` 分支，非中性才把裁切权交给引擎。两条路不会同时开。

---

## 5. 锚点验收

### 5.1 A4 恒等（PASS）

做法（`qa_tmp/geo_a4_clean.py`，干净装包 + `mockRender=true`）：

1. `bm clean -n com.latentfilm.app -d` → 首启（同意隐私 → 跳过指南 → 设置页开 mock → 关于页 → 内置样张进编辑器）；
2. 取画布**固定内块** `box=(300,1000,1000,1500)` 的像素哈希 = 基线；
3. 「前期」→ 横滑找 chip → `旋转` → `90°` → 截图 → `0°`（回中性）；
4. 再取同框哈希，与基线比。

结果（`qa_tmp/v0370-geo/a4.json`）：

| 项 | 值 |
|---|---|
| 基线 | sha256 `f3db6911…cc0c5999`，**1,050,000 B**（700×500×3） |
| 90°→0° 回中性 | sha256 `f3db6911…cc0c5999`，**1,050,000 B** |
| 逐字节相同 | **是** |

日志（`qa_tmp/v0370-geo/log-a4.txt`）证明"中性值不进 `set_params`"：

```
（开档阶段：grep -c "set_params" = 0   ← 八项全中性，一个几何键都不发，引擎走 pipeline.cpp:607 短路）
[140632] set_params: {"geometry_quarter_turns":1} keys=shoot mock=1
[142903] history: push geometry/几何 depth=1
[148456] set_params: {"geometry_quarter_turns":0} keys=shoot mock=1
[150531] history: push geometry/几何 depth=2
```

只有两笔：进去转 1/4 圈（发 1 个键），回来再发 1 个键把它转正。**中性的开档零 `set_params`** —— 这就是 A4 的第二半（"中性不进 `set_params`、不触发重建"）。

> 踩过的坑（写在这里免得下一轮重踩）：第一次比对用 `Image` 节点的 bounds 当裁剪框，而这个节点**一直铺到页签下面**，参数面板里的 90°/180° 按钮跑进了裁剪区，于是"回中性"永远不相等。改成**照片本体内部的固定矩形**后一次通过。

### 5.2 A5 合法域（模拟器部分 PASS，引擎断言未验）

90°/180°/270° 各渲一张，画面随档位转（截图：`qa_tmp/v0370-geo/03-rot-090.jpeg`、`03-rot-180.jpeg`、`03-rot-270.jpeg`，返回 0° 为 `03-rot-000.jpeg`；页签与面板见 `01-chips.jpeg` / `02-rotate-panel.jpeg`）。镜像与裁切同轮：`04-mirror-panel.jpeg`、`05-mirror-h-on.jpeg`、`06-crop-panel.jpeg`、`07-crop-tight.jpeg`、`08-pan-x-panel.jpeg`。

同轮 `set_params` 摘录（`geometryParams` 的夹取在各档都落在合法域内）：

```
{"geometry_quarter_turns":1} → 2 → 3 → 0
{"geometry_flip_h":true} → {"geometry_flip_h":false}
{"geometry_crop_x":0.007640,"geometry_crop_y":0.005000,"geometry_crop_w":0.984720,"geometry_crop_h":0.990000}   ← 紧度 4 档
```

**引擎侧的 `not the … gate's shape` 本轮无法在模拟器上验证**：模拟器无可用 Vulkan，走的是 `mockRender`（`mockGeometryFrame` 在 CPU 上做裁→转→镜像），根本不进 `pipeline/overscan.cpp`。那条断言在 `engine-ohos/upstream/engine/src/pipeline/overscan.cpp:535`：

```cpp
std::snprintf(buf, sizeof buf, "overscan: a %u x %u frame is not the %s gate's shape (%g x %g); crop the picture to the gate first", …)
```

判据是 `fabs((frame_long/frame_short)/(gate_long/gate_short) - 1) > 0.05`（`:528-533`）——用 **max/min** 比，所以 90°/270° 交换宽高天然安全；真正会触发的是"锁片门关掉后裁成任意比例"。这条只能在真机（或宿主 `overscan_raster`）验，见 §7。

---

## 6. 单测与门禁

| 门 | 命令 | 结果 |
|---|---|---|
| 几何纯函数 | `node engine-ohos/tests/arkts/geometryParams.test.mjs` | **35 passed, 0 failed**（`ALL OK (geometryParams)`） |
| 全量 ArkTS | `bash engine-ohos/tests/arkts/run.sh` | rc=0，`PASS 12/12` + `PASS 55/55` + geometry 35，合计 **191** 条 `ok` |
| x86_64 构建 | `bash engine-ohos/scripts/build-hap.sh --app --abi x86_64` | BUILD SUCCESSFUL（27,547,104 B，已装 `127.0.0.1:5555`） |
| arm64 构建 | `bash engine-ohos/scripts/build-hap.sh --app` | `dist/LATENT-v0.37.0-arm64-sign.hap` 27,403,623 B |
| 发货检查 | `bash engine-ohos/scripts/verify-release.sh <hap>` | **RESULT: PASS** |
| 不可见字符 | `python engine-ohos/scripts/check-invisibles.py .` | rc=0（无） |
| FR 表 | `python engine-ohos/scripts/check-fr-table.py` | 128 个引用，**问题 0** |

`geometryParams.test.mjs` 的五组：中性判定（八项默认值、以及"只动 `lockGate` 也算中性"）、夹取（裁切 0..1 / w,h ≥1e-4 / 角度 ±45 / 圈数 0..3 取模）、序列化兼容（旧配方 `undefined` / `null` / `{}` / 缺 `lockGate` 一律按中性或默认读）、旋转后裁切坐标换算（`sourceCropFor`/`displayCropFor` 往返）、`sameGeometry`（同内容 true、差 1e-3 false）。

`run.sh` 之前没有 geometry 这一项，本轮补了两行（`cp geometryParams.ets → .build/geometryParams.ts` + 末尾 `node … geometryParams.test.mjs`），否则这套单测不会被门禁跑到。

---

## 7. 回滚方式

几何是**纯增量**：引擎零改动、参数键早就在 `params.cpp` 里，所以回滚只需要把 UI 入口摘掉，不必动引擎、不必重编 native。

| 想回到 | 怎么做 |
|---|---|
| 表面上的 v0.36.0（UI 没有几何） | `pages/S2Editor.ets` 的 `deckLabels()` 里删掉 `'旋转','镜像','裁切','左右','上下'` 五项（`deckParams()` 的 5 个分支一起删）——VM 与 model 保留，编译即过 |
| 连提交链一起回 | 再把 `EditorVM` 的 `geometry`/`committedGeometry` 字段与 `commitGeometry()`/`runGeometryCommit()` 删掉，`pushShootCommit()` 里去掉 `geometryDelta(...)` 那一项 |
| 只剩模型层 | 删 `model/geometryParams.ets` + `run.sh` 的两行 + `tests/arkts/geometryParams.test.mjs` |

两条**不必回滚**的东西（留着无害）：`Snapshot.geometry` / `UndoLayer='geometry'` / `Recipe.geometry?`——旧配方缺字段时 `parseGeometry()` 读成中性，中性时不发任何键（A4 保证），所以存在与否对画面字节没有影响。

---

## 8. 已知未验 / 下一轮

1. **引擎侧片门断言（A5 的真身）**：模拟器没有 Vulkan，`overscan.cpp:535` 那条错误本轮一次都没被真引擎执行过。要在真机（或给 `overscan_raster` 加一档"非片门比例"用例）上验：锁片门关 → 裁成 3:2 → 开边框 → 期望日志里出现 `is not the … gate's shape`，且不是崩溃。
2. **真机手感**：微调滑杆 0.5° 步长的抖动、`Toggle` 切换后的重影（几何提交要整条重建），只能上设备看。
3. **`lockGate` 关掉后的画质**：按片门再裁一次意味着有效像素变少，观感是否可接受需真机判断。
