# report-v0550-borderfix

> 来源：修复代理的交付内容，由主会话复跑门禁、核对产物后落盘（子代理环境不允许写 .md）。
> 包：**debug**，arm64（`build-hap.sh --app`）。**真机一项都没验**（修复期间真机上另有验收在跑，按要求没碰设备）。
> 宿主单测只覆盖判定函数、像素矩形换算和源码接线；引擎是否真接受、画面是否对齐，全部真机待补。

用户 2026-11-11 拍板：真机验收发现的问题全部修（先 3 个，后追加 3 个，共六项）。

## 六项：现象 → 根因 → 改法 → 验收数值

### BUG-A 边框 + 非中性几何 + 非源图形状片门 → 渲染失败

- **现象**：几何有改动（自由裁切、仅翻转、仅旋转都算）时选 135 半格 / XPAN / 645，`render: FAILED … is not the <gate> gate's shape`。
- **根因**：引擎形状闸量的是会话输入图（裁切前）的形状，几何裁切救不了。
  - `engine-ohos/upstream/engine/src/pipeline/overscan.cpp:2243-2259` 取帧，`:529-541` 以 5% 容差拒绝。
  - `pipeline.cpp:670-671` 的 `source_frame_w_/h_` 就是会话输入图尺寸，只随 90° 旋转换轴。
  - 旧 `prepareBorderFrame()` 遇到非中性几何直接返回 false。
- **改法**：App 自己把取景烘进送引擎的图；引擎源码和 shader 未动。
  - 新增 `planGateFrame()`（`model/gateCrop.ets:166`）：用户裁切当取景，片门比例在其内居中收，片门朝向跟随裁切形状。
  - 引擎几何用 `sessionGeometry()`：裁切置满幅，旋转 / 翻转保留。
  - `this.geometry`（用户参数）不再被改写。
- **验收（宿主单测）**：
  - 1600×1067、裁切 (0.35735, 0, 0.64265, 0.57731)、645 → 像素矩形 831×616，过引擎同式闸。
  - 仅翻转、仅旋转 90°、旋转 + 裁切在 135_half / XPAN / 645 上均判 `bake`。
  - 135 配 3:2 源仍判 `engine`，原路径不变。

### BUG-C 16bit 源 + 135 半格单格 / 6×6 等必败

- **根因**：同上；旧代码还把片门裁切（w=0.888）写进了用户几何。
- **改法**：16bit 保持 16bit，在 native 侧按行拷 float。
  - `cpp/linear_input.h:197` 新增 `crop_rect()`。
  - `cpp/napi_init.cpp` 的 `OpenSessionLinear` 增加可选第 4 参 `"x,y,w,h"`。
  - `PreparedImage.nativeCrop` 把矩形带到 `openNegative()`；会话签名追加 `|gate=<key>`。
  - 项目带边框打开时走的是同一个 `prepareBorderFrame()`。
- **验收**：
  - 3474×2314 + 135_half → 3085×2314（rect.w = 0.888）；645 / 6×6 / XPAN 均过闸。
  - `tiff16_reader` 宿主测试新增 7 条 `crop_rect`（float 逐位相等、越界拒绝），166 passed / 0 failed。
  - HAP 内 `liblatent.so` 含 `gate crop x=` 字符串（代理核对，主会话未复核）。

### BUG-B 失败英文原文一直留在材料页副标题

- **根因**：`fail()` 把引擎原文写进 `notice`，且没有任何清除点。
- **改法**：
  - `fail()` 改写 `friendlyError(message)`，原文仍进日志。
  - `clearFailNotice()` 在完整渲染成功（`EditorVM.ets:657`）、切项目（`:1620`）、关会话（`:1774`）三处调用。
  - 只清自己写的那条：`noticeAfterSuccess()`（`model/renderLifecycle.ets:141`），其它来源的 notice 不动。
- **验收**：单测 3 条；该报错映射为「重建失败 · 画幅比例不匹配」。

### BUG-D 批量同根失败

- **根因**：`planGateCrop` 对「残留 4:3 裁切 + 16bit」给出 `kind=engine`，引擎必拒。
- **改法**：`batchExport.runOne()` 先问 `planGateFrame`。
  - `bake` 档与编辑器共用 `gatePreparedRect()`（`services/pairCompose.ets:131`）。
  - 非 `bake` 档原 `planGateCrop` 逻辑逐字保留；8bit 中性仍走原 `cropPreparedToAspect`。
  - `prepared` / `geometry` 仅为局部变量，不写回 recipe。
- **验收**：
  - 脏裁切 0.055939 / 0.888121：旧判定 `engine`，新判定 `bake`，像素矩形 [194, 0, 3085, 2314]，位深不变。
  - 9 组「原本成功」的组合判定与旧版一致。
  - `batchPresetFixes.test` 45 passed（主会话复跑一致）。

### 项 5 重置后「参数已改 · 松手后重建负片」不消失

- **根因**：`committedShoot` 没挂 `@Trace`，`pendingShoot` 的依赖里只有 `shoot`，回写基线不触发重算。
- **改法**：`@Trace private committedShoot`（`EditorVM.ets:1056`）。由 `committed*` 派生且被页面读的 getter 只有 `pendingShoot` 一个。
- **验收**：单测 2 条；已通过 hvigor 编译。

### 项 6 开边框时裁切层盖住整张带片基画布

- **根因**：裁切层传的是整框 `imageRectValue()`；`CropOverlay` 本身也忽略 `rect.left/top`。
- **改法**：
  - 新增纯函数 `cropLayerBox()`（`model/splitMath.ets:255`），与对比视图的 `placePicture` 是同一矩形。
  - `S2Editor.cropRectValue()` 在 `pictureRect === null` 时原样返回整框；裁切层和 4 处比例计算改用它。
  - `CropOverlay.ets` 全部坐标加 `rect.left/top` 偏移，触点减偏移后再判命中。
  - 应用裁切时用 `vm.appliedCrop()` 合成，与 A/C 的取景语义一致。
- **用户看到的**：压暗、白框、九宫格、四角只铺在画面区上，片基一圈不压暗、不可裁；满幅框正好贴画面四边。
- **验收**：
  - 单测 5 条。400×300 框、画面区 (0.5, 0.52, 0.8, 0.7) → 层 (40, 51, 320, 210)；画面左上角命中 TL，片基角 (0,0) 不命中。
  - 边框关时返回 (0, 0, W, H)，偏移为 0。
  - 手柄命中半径仍 30vp（热区直径 60 ≥ 44），未改。

## 门禁（最终工作区）

| 门禁 | 代理 | 主会话复跑 |
|---|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | exit 0，48 组 | 第 1 次 exit 1（Windows `UNKNOWN copyfile`，非断言失败），重跑 exit 0；`gateFrame` 35 passed、`batchPresetFixes` 45 passed |
| `tests/grade_kernel/run.sh` | 91 passed / 0 failed | `ALL OK (grade_kernel)` |
| `tests/tiff16_reader/run.sh` | 166 / 0 | 166 passed, 0 failed |
| `tests/linear_lut/run.sh` | 16 / 0 | 未复跑 |
| `check-ui-compliance.py` | 64 处图标，FAIL 0 / WARN 0 | 同 |
| `check-fr-table.py` | 217 个引用，问题 0 | 同 |
| `check-invisibles.py .` | exit 0 | exit 0 |
| arm64 hvigor 编译（debug） | BUILD SUCCESSFUL，ArkTS ERROR 0 | 未独立重编；确认 HAP 之后没有更新的 `.ets/.cpp/.h/.ts` |
| rawfile `.spv` 对 `build-verify/arm64` | 45/45 | 45/45 |
| HAP 内 `.spv` | 45/45 | 未核 |
| `grep -cE "#[0-9A-Fa-f]{6}\|rgba\(" pages/S2Editor.ets` | 76 → 76 | 76 |
| `verify-release.sh <hap> --submit` | **未跑** | 未跑 |

产物：`engine-ohos/dist/LATENT-v0.55.0-borderfix-arm64-sign.hap`，29205167 B，sha256 `7ccf7ed7e555eda2de3f08dd8d32aa8c2b14be3038f33235afb771edf9049d7e`（主会话复算一致）。

## 行为变化与风险

- **`planGateCrop` 与编辑器没有完全统一**：失败路径（`bake`）两边共用 `planGateFrame` + `gatePreparedRect`；批量的非 `bake` 档保留 `planGateCrop`，以保证原成功输出不变。
- 边框开且源图非片门形状时，几何提交会重开会话，比原来的快路径慢。
- 双帧切回单格不再提前返回，会继续走片门取景。
- **老版本弄脏的项目没有自动修**：用户几何里残留的居中片门裁切（如 w=0.888）与用户有意的裁切无法可靠区分。新代码把它当取景，能正常渲染，不再写入新的；用户可用裁切页重置或顶栏重置清掉。
- **8bit 取景裁切在 UI 线程同步做**：`cropRgba` 是内存行拷贝，不是 I/O，但 12MP 图约 48MB，耗时没量（AGENTS §6 风险点，待 release 包真机量）。
- 项 6 的裁切层不跟随画面倾斜（≤1°，取同中心正放矩形）；画面区小于 40vp 时退回整框。

## 真机复验清单（全部待补）

1. **A**：8bit 1600×1067 开边框 645 / 135_half / XPAN，分别做自由裁切、仅翻转、仅旋转 90°。期望 `frame: gate bake <format> … via=rgba refit=<0|1> rect=…` → `render: end full -> full`，不再出现 `is not the … gate's shape`。
2. **C**：DNG 3474×2314 开 135_half 单格和 120_6x6，包括带边框保存后直接打开。期望 `frame: gate bake … via=native-f32 … bits=16` 和 `openSessionLinear … gate crop x= y= -> WxH (f32 rows copied, bits kept)`。
3. **回退**：关边框、换回 135、重置、撤销 / 重做。期望 `frame: gate off (off|engine) -> restore WxH`，几何里没有残留片门裁切。
4. **对比视图**：`bake` 档下长按对比和分屏，原图与成片对齐。
5. **B**：制造一次失败，副标题是中文；之后成功渲染、切项目、退出重进都不再残留。
6. **D**：批量导出含上述 8bit / 16bit 项目。期望 `batch: gate id=… kind=bake …`；原本成功的批次输出不变。
7. **项 5**：改前期参数后点顶栏重置，提示立即消失。
8. **项 6**：开边框进裁切页，框贴画面四边、片基不压暗；拖四角后应用，裁出内容与框内一致；关边框时与旧版一致；双帧 37:24 也测一次。

## 改动文件

- 应用（`app/entry/src/main/` 下）：`ets/model/gateCrop.ets`（`planGateFrame`、`gatePixelRect`、`cropRgba`）、`ets/model/splitMath.ets`（`cropLayerBox`）、`ets/model/renderLifecycle.ets`（`noticeAfterSuccess`）、`ets/services/pairCompose.ets`（`gatePreparedRect`）、`ets/services/imageService.ets`（`PreparedImage.nativeCrop`）、`ets/services/engineService.ets`（`openSessionLinear` 第 4 参）、`ets/services/batchExport.ets`（`runOne`）、`ets/viewmodels/EditorVM.ets`、`ets/components/CropOverlay.ets`、`ets/pages/S2Editor.ets`（`applyCrop` 一行、`cropRectValue` 及 5 处调用）、`cpp/linear_input.h`、`cpp/napi_init.cpp`、`cpp/types/liblatent/Index.d.ts`。
- 测试：新增 `engine-ohos/tests/arkts/gateFrame.test.mjs` 并接入 `run.sh`；`engine-ohos/tests/tiff16_reader/main.cpp` 加 7 条 `crop_rect`。
- **改了一条既有断言**：`half_frame.test.mjs` 原要求「编辑器 16bit 走 `halfGateCrop`」，那正是 BUG-C 的失败路径，已改为断言新设计。
- 未碰 `app/AppScope/app.json5`（0.55.0 / 5500），无 git 操作，未碰设备。
- 未做：FR 对照表、路线图版本行、`design/` 差异说明（留给收口）。项 6 属 UI 变更，收口时要补 `design/` 说明。
