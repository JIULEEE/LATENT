# report · v0.47.3 裁切坐标修复（随 v0.47.4 同包交付）

> 根 `D:/12423/Documents/project/SpektraLab-oh` · 2026-11-08
> 用户原话：「裁切有点问题，我选中的地方在左边，结果他给我裁切的结果是图片右边的」

## 0. 版本说明（必读）

本轮开工时 `app.json5` = **4703 / 0.47.3**。收口前发现并行轮次（v0.47.4 线性化提速）已于 15:37 把
`app/AppScope/app.json5` 写到 **4704 / 0.47.4**，并已落 `doc/00` 版本行与 `doc/05-开发文档/123-v0.47.4-线性化提速.md`。

按 AGENTS §0.4「版本号单一写入者 / 历史上多代理并行写导致 0.44.9 被写回 4406」，
**未把版本回写 4703**：本修复随 v0.47.4 同包交付，文档仍按任务命名 `122-v0.47.3-裁切坐标修复.md`。

## 1. 现象与复现

四方位测试图 `qa_tmp/crop_test/quadrants.png`（1600×1067，TL 红 / TR 绿 / BL 蓝 / BR 黄 + 大字标签 + 10% 网格 + 中心十字），
生成脚本 `qa_tmp/crop_test/make.py`；模拟器 x86_64 包（`--ps mockRender true`）导入后进「前期 › 裁切」。

**模拟器没有显示真实照片**：`mockRender` 下画布是 `EditorVM#mockFrame(900×600)` 的合成渐变（左暗右亮），
照片只在材料卡缩略图里。因此模拟器验收用**解析复算的 mockFrame 均值**作基线（公式与 `mockFrame()` 逐行一致，已写进 `qa_tmp/crop_test/`）。

## 2. 根因

`model/geometryParams.ets` 的 `sourceCropFor()` / `displayCropFor()` 只做了 `quarterTurns` 换轴，**漏了 `flipH/flipV`**。

引擎顺序是 `flip → turns`（`spk_geometry_resample_df.comp`：`if (flips&1) u=ow-u; …` 然后换轴），
所以「显示帧 → 源帧」必须同样**先镜像、再换轴**。镜像开启时：
显示帧左半 `x=0` → 被当成源帧左半 → 引擎裁完源帧左半再水平翻转 → 用户看到**右半**。上下同理。

镜像关闭时该路径本来就正确，所以旧单测（不带 flip）全绿也挡不住这个 bug。

## 3. 改法（一处源头）

| 文件 | 改动 |
|---|---|
| `model/geometryParams.ets` | `sourceCropFor(turns, crop, flipH=false, flipV=false)`：先 `x←1-x-w` / `y←1-y-h`，再 turns 换轴；`displayCropFor(...)` 严格逆序（先换轴、再镜像）；`recropForTurns` 两端带 `prev.flipH/flipV`；`toEngineKeys` 带 `g.flipH/g.flipV` |
| `viewmodels/EditorVM.ets` | `rotateQuarter()` 的「旧显示框→源帧→新显示框」往返带 flip；`buildGeoSource()` 的 `sourceCropFor` 带 flip |
| `pages/S2Editor.ets` | **未改**（`applyCrop` 的 `composeCrop` 两端同帧；`pendingCrop` 两段式、`clip(true)` 未动） |
| 引擎 | **未改**（宿主已证语义正确） |

诊断期加的 3 条 `console.info`（`DBG compose` / `DBG ratio` / `DBG mockgeo`）已全部删除（grep = 0）。

## 4. 验收数字

### 4.1 模拟器（x86_64，mock 900×600）

| 用例 | 实测均值 | 解析基线 | 结论 |
|---|---|---|---|
| 框左半 | `[57.1, 55.2, 90.5]` | 左半 `[56.2, 54.1, 89.0]` | Δ≤1.5/255 |
| 框上半 | `[93.0, 83.6, 123.4]` | 上半 `[94.2, 84.3, 126.0]` | Δ≤2.6/255 |
| 镜像 + 框左半 | `[107.0, 93.6, 113.6]` | 右半 `[106.5, 92.8, 111.4]` | Δ≤0.8（修复前 = 左半，即症状） |
| 左转 90° + 框左半 | `mockgeo 316x600 crop={0,0.1667,0.5263,0.6667} turns=3` | 源帧 `t=3` 公式 | 一致 |
| 1:1 | `mockgeo 600x600` | 600×600 | 1.0000 |
| 2:3 | `mockgeo 400x600` | 400×600 | 0.667 |
| 撤销裁切 | 画布 sha256 `5d750c3e…`→`077feecc…`→`5d750c3e…` | A==C | 回到裁切前 |

### 4.2 宿主 Vulkan（同一张四方位图）

| 参数 | 输出 | 四角 | 结论 |
|---|---|---|---|
| `x=0,y=0,w=.5,h=1` | 800×1067 | 上红下蓝 | 左半 |
| `x=0,y=0,w=1,h=.5` | 1600×534 | 左红右绿 | 上半 |
| `x=.5,w=.5,flip_h` | 800×1067 | 上绿下黄 | 右半再镜像 |
| `y=0,h=.5,turns=1` | 534×1600 | 上蓝下红 | 旋转后源上半 |
| `x=.1667,w=.6667` | 1067×1067 | 四色俱全 | 1:1 = 1.0000 |
| `x=.1667,y=0,w=.6667,h=.5263,turns=3` | 562×1067 | 上绿下红 | 与 UI 产出的 keys 一致 |

`qa_tmp/crop_test/ui_engine_parity.py`（真实 `toEngineKeys()` → 宿主）7 组用例**象限色相签名全一致**。
注意：整帧 vs 裁切的曝光不同（均值差 9–33），**不能**用像素差当判据，脚本已用色相签名并在头注释说明。

### 4.3 单测

`bash engine-ohos/tests/arkts/run.sh` → **ALL OK**；`geometryParams` **52 passed 0 failed**（新增镜像×裁切 5 组，含 `[10,20,30,40] → [40,30]` 回归）。

## 5. 门禁

| 门禁 | 结果 |
|---|---|
| `tests/arkts/run.sh` | ALL OK（geometryParams 52 / gradeParams 83） |
| `check-ui-compliance.py` | 44 处图标 · FAIL 0 · WARN 0 · PASS |
| `check-invisibles.py .` | 没有不可见字符 |
| `check-fr-table.py` | 176 个引用 · 问题 0 |
| `verify-release.sh …--submit` | **RESULT: PASS** |

## 6. 产物

| 文件 | 字节 | sha256(16) |
|---|---|---|
| `engine-ohos/dist/LATENT-v0.47.4-arm64-sign.hap` | 25030820 | `2d95409a81ea127d` |
| `engine-ohos/dist/LATENT-v0.47.4-arm64-unsigned.hap` | 28014587 | `e83bb78fe4bd1111` |
| `engine-ohos/dist/LATENT-v0.47.4.app` | 14389546 | `7740093c8be4dfbf` |
| `engine-ohos/dist/LATENT-v0.47.3-x86_64-sign.hap`（模拟器验证包） | 28029842 | `f5494c734abdd64b` |

HAP 内 `.spv` 44 / 期望 44；`libs/arm64-v8a/liblatent.so` 1461656 B。
`rawfile/sample/default_scene.jpg` 已从备份还原（md5 `7c0aba6cf64a89afe680cafc6fa5a912`，与原件相同）。

## 7. 证据文件

`qa_tmp/crop_test/`：`quadrants.png`、`make.py`、`host_probe.py`、`keys.mjs`、`ui_engine_parity.py`、`emu.py`、
`left-result.png`（模拟器左半成片 vs 宿主左半成片并排）、`emu-crop-left.jpeg`、`emu-crop-applied.jpeg`、
`crop_left_half.png`、`crop_top_half.png`、`crop_left_half_flip_h.png`、`crop_left_half_turn1.png`、
`emu_turn3_nested.png`、`turn3_display_left.png`、`ratio_1to1.png`、`ui_engine_parity.json`、`emu.log`。

## 8. 未覆盖

- 模拟器无 Vulkan（mock 光栅）；真机需复核真引擎下「镜像 + 裁切」的观感（宿主同参数已验）。
- 任意角度微调在裁切框内部转，不参与本换算（引擎行为，未改）。
- 片门锁定（`lockGate`）走同一 `toEngineKeys`，公式相同，未单独造图。

## 9. 验收数字（末 10 行）

1. 模拟器 框左半：`[57.1,55.2,90.5]` vs 解析左半 `[56.2,54.1,89.0]`，Δ≤1.5/255 ✅
2. 模拟器 框上半：`[93.0,83.6,123.4]` vs 解析上半 `[94.2,84.3,126.0]`，Δ≤2.6/255 ✅
3. 模拟器 镜像+框左半：`[107.0,93.6,113.6]` vs 解析右半 `[106.5,92.8,111.4]`，Δ≤0.8 ✅（修复前为左半）
4. 模拟器 左转90°+框左半：`mockgeo 316x600 turns=3`，宿主同参 562×1067 上绿下红 ✅
5. 比例 1:1：模拟器 600×600、宿主 1067×1067 = **1.0000**；2:3 = 0.667 ✅
6. 宿主 vs UI：7 组用例象限色相签名全一致（像素差不可用：曝光差 9–33）✅
7. 撤销：画布 sha256 `5d750c3e…` → `077feecc…` → `5d750c3e…`（A==C）✅
8. 单测：`geometryParams` 52 passed 0 failed；`tests/arkts/run.sh` ALL OK ✅
9. 门禁：UI 合规 FAIL 0/WARN 0、invisibles 0、FR 表 0、`verify-release --submit` **PASS** ✅
10. 产物：arm64 sign hap 25030820 B `2d95409a…`、app 14389546 B `7740093c…`、x86_64 hap 28029842 B `f5494c73…` ✅
