# 报告 · v0.55.0 / #30 局部调色（色温 + 饱和）

日期：2026-11-10 · 版本 `5500 / 0.55.0` · 引擎**已改**（arm64 `--rebuild-engine`，SPIR-V 45/45）
设备：`2NP0224A10015764`（1260×2844）· 包：`engine-ohos/dist/LATENT-v0.55.0-arm64-sign.hap`

## 1 目标与选型

157 未完成清单 §3.4 的 `#30 局部调整只有局部曝光，没有局部调色` 是功能缺口里唯一「用户能立刻感知」的一条。B7（pipeline cache 落盘）与 B8（profile 解析缓存）在本轮之前已被测量证伪（`warm_up_ms≈350–690` 已预热管线、profile JSON 仅 207 KB），i18n 与 UI 约束 C 轮要动 S2Editor 7500 行的面，故本轮做局部调色。

## 2 改动清单

| 层 | 文件 | 要点 |
|---|---|---|
| 引擎 | `engine-ohos/upstream/engine/src/core/params.hpp` | `double local_adjust_temp/sat = 0.0;` |
| 引擎 | `.../src/core/params.cpp` | kFields 两条 `F, SHOOT, -1..1`；`find_field()` 两条路径 |
| 引擎 | `.../src/pipeline/pipeline.cpp#node_local_adjust` | `const bool colour_neutral = ...;` 旁路；`p[9]` → `p[11]` |
| 引擎 | `.../src/shaders/vulkan/spk_local_mask_apply.comp` | `p[9]/p[10]`；`t = temp*w*0.2` 红蓝对摆；`k = 1+sat*w` 绕 Rec.709 luma |
| App | `model/localAdjust.ets` | 字段 + 两条 spec + `signed1()`（缺字段回 0，不能回 min）+ JSON/delta |
| App | `model/chipKeys.ets` | `CHIP_LOCAL_TEMP` / `CHIP_LOCAL_SAT`（52 → 54） |
| App | `model/shootCategories.ets` | 局部类别 11 chip（★ 真正驱动 chip 行的是这里） |
| App | `viewmodels/EditorVM.ets` | `localValue()` / `localNeutral()` 两键 |
| App | `pages/S2Editor.ets` | import + `deckChip` 两个分支 + 开关副标题 |
| App | `model/editorGuide.ets` | 教程文案改三轴 + 中性说明 |
| 门禁 | `engine-ohos/tests/arkts/v0550.test.mjs` | 18 项（引擎/ kernel / 模型 / 接线） |

## 3 设计决策

1. **三轴全中性才旁路**。原来的 `if (!active || ev == 0) out = in;` 会让「关掉曝光但留着冷色」变成静默失效；改成 `ev == 0 && temp == 0 && sat == 0`。
2. **「严格等于 0 就跳分支」而不是乘 1.0**。蒙版外 `w = 0` 时乘 1.0 在 IEEE 上等价，但 `dot()`/`mix()` 的 FMA 融合与精度跨驱动不保证逐位一致；跳过后老配方一条指令都不多。
3. **色温只做红蓝对摆（±0.2 档）**。局部蒙版是「补差」，覆盖钨丝灯偏黄与阴影偏蓝两类主场景；再上绿轴 / 色相环会把它变成第二个全局调色盘。
4. **饱和绕 Rec.709 luma**，与全局调色同一套权重，局部去色不会在亮度上塌出与全局不一致的方向。
5. **只在 SHOOT 层**（与曝光同层）：改的是负片成形前的光，所以要重建负片，UI 写「需重建」；放到印相层会和相纸曲线打架。

## 4 验证

### 4.1 门禁

| 项 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | 775 项 ok / 20 套件 ALL OK（含 `ALL OK (FR-30 local colour)`） |
| `python engine-ohos/scripts/check-invisibles.py .` | EXIT 0 |
| `python engine-ohos/scripts/check-fr-table.py` | 217 引用，问题 0 |
| `python engine-ohos/scripts/check-ui-compliance.py` | 62 处图标 · FAIL 0 · WARN 0 · PASS |
| `bash engine-ohos/scripts/build-app-release.sh` | `verify-release --submit` **RESULT: PASS** |

### 4.2 真机（debug 包 `LATENT-v0.55.0-t2`）

| # | 项 | 证据 |
|---|---|---|
| L1 | 两个新 chip | chip 行：`局部调整 / 线性渐变 / 圆形渐变 / 局部曝光 / 局部色温 / 局部饱和 / 中心 X / 中心 Y` |
| L2 | 饱和 −100% | `set_params {"local_adjust_sat":-1.0000}`；成品半区 `meanChroma 33.93 → 10.95`，中心 `meanRGB (95.0,103.7,122.0) → (98.5,104.1,113.1)` |
| L3 | 蒙版外不动 | 同一对截图：左上角通道均值差 **0.0**、右下角 **0.9** |
| L4 | 色温 +100% | `set_params {"local_adjust_temp":1.0000}`；中心 `R 95.0→102.0`、`B 122.0→113.7`、`G 103.7→103.1` |
| L5 | 中性恒等 | 三轴全 0（局部开）vs 局部关：成品区通道均值差 **0.00**，单像素平均差 0.24（JPEG 重编码） |
| L6 | 老配方回读 | **待验**（设备上没有存过局部曝光配方的工程） |

日志时间线（同一次会话）：

```
23:17:39 set_params: {"local_adjust_active":true,…,"local_adjust_temp":0.0000,"local_adjust_sat":0.0000} ms=3.0
23:18:03 set_params: {"local_mask_shape":2} ms=6.3
23:18:26 set_params: {"local_adjust_sat":-1.0000} ms=6.5
23:18:48 set_params: {"local_adjust_sat":0.0000} ms=3.3
23:19:09 set_params: {"local_adjust_temp":1.0000} ms=7.6
23:19:24 set_params: {"local_adjust_temp":0.0000} ms=2.4
23:20:41 set_params: {"local_adjust_active":false} ms=3.0
```

### 4.3 截图

`qa_tmp/s2.jpeg`（编辑器本体）、`qa_tmp/s3.jpeg`（饱和 −100）、`qa_tmp/s4.jpeg`（三轴归零）、`qa_tmp/s5.jpeg`（色温 +100）、`qa_tmp/n2.jpeg` / `qa_tmp/n4.jpeg`（中性 vs 关闭）。

## 5 产物

| 文件 | 大小 | sha256 |
|---|---|---|
| `engine-ohos/dist/LATENT-v0.55.0-arm64-sign.hap` | 25,954,468 B | `a8bbf990d0a45834fb6163a7d59e73a81ef14c6048d3ef5451be4064d4658d5b` |
| `engine-ohos/dist/LATENT-v0.55.0.app` | 14,861,124 B | `8732da85e40f398ff85fba43f4cf49deefe6576f3b4ef4b4a2378f2433cb6b85` |

## 6 踩到的坑

1. **chip 行不读 `CHIP_ENTRIES`**。第一次改完 `chipKeys.ets` 後真机上 chip 一个都没多出来——驱动 chip 行的是 `model/shootCategories.ets#shootChipsOf()`。门禁 `v0550` §4 现在同时钉两处。
2. **漏 `find_field` = 静默丢弃**。`params.cpp` 只加 kFields 不加 `find_field` 时 `set_params` 不报错，值直接丢；靠真机日志逐键核对才发现。
3. **缺字段不能用 `clamp()`**。`clamp(undefined, -1, 1)` 走 `min= -1` 分支，等于给所有老配方加满冷色；新增 `signed1()` 缺值回 0。
4. **Python 改 `.ets` 必须 `newline=''`**，否则 CRLF 被写坏、`;\n` 式正则门禁静默变松（v0.54.2 轮已踩过一次）。`shootCategories.ets` 本身是 CRLF，用 edit 工具后核对 77/77 行仍是 CRLF。
5. **`uitest uiInput drag` 在本机不动**，拖动一律 `ui.swipe`；局部 Toggle 点 `(1140,2069)` 才命中，点 1120 无效。
