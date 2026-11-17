# 局部调整（蒙版）可行性调研

日期：2026-11-08　范围：只读调研（不改代码/构建/文档），交付本报告。
根：`D:/12423/Documents/project/SpektraLab-oh`

## 0 结论速览

- 引擎里所有 `mask_*` 都不是**空间选区**，而是 RFC-024 的「虚拟对比蒙版」——按**影调**（负片曝光）算增益，与像素位置无关。
- 现有键**无法**表达「只提亮/加对比某个椭圆」。缺的是：空间蒙版参数（中心/半径/羽化/角度或位图）+ 每区域一套调色参数 + 消费它们的阶段。
- App 的调色（6 杆/LGG/曲线/HSL）根本不在引擎里，走 `regrade` 的 8bit LUT 路径；因此「引擎内做局部调色」= 先把整套调色移植进引擎，成本远超收益。
- **推荐 B（App 侧后处理）**，MVP = 单区域、线性/径向渐变、局部 6 杆 + LGG/曲线，不做画笔。

## 1 引擎已有能力

### 1.1 所有含 mask 的 schema 键（`engine-ohos/upstream/engine/src/core/params.cpp:107-115`）

| 键 | 路径 | 类型 | 默认 | 范围 | 层 | live |
|---|---|---|---|---|---|---|
| `contrast_mask_active` | `print_render.contrast_mask.active` | B | false | — | PRINT | 否 |
| `contrast_mask_highlights` | `print_render.contrast_mask.highlights` | F | 0.0 | 0…3 | PRINT | 否 |
| `contrast_mask_shadows` | `print_render.contrast_mask.shadows` | F | 0.0 | 0…3 | PRINT | 否 |
| `contrast_mask_core` | `print_render.contrast_mask.core` | F | 1.0 | 0…3 | PRINT | 否 |
| `contrast_mask_scale` | `print_render.contrast_mask.scale` | F | 0.03 | 0.002…0.12 | PRINT | 否 |
| `contrast_mask_scheme` | `print_render.contrast_mask.scheme` | S | `gaussian` | 仅 `gaussian` | PRINT | 否 |

- 唯一合法 scheme：`params.cpp:374` `is_known_contrast_mask_scheme()`；校验在 `params.cpp:456-458`。
- `scanner.unsharp_mask`（`params.hpp:369`，默认 `{0.7,0.7}`）是**内部锐化量**，不是 schema 键、与蒙版无关，别混。
- 结构体定义与语义：`params.hpp:251-283`（`ContrastMaskParams`，注释写明「neutral spatial gain on the enlarger's image exposure before pre-flash」）。
- `active=false` 是**结构性旁路**（节点/内核都不挂），不是 unity gain：`params.hpp:255-257`。

### 1.2 管线阶段

| 环节 | 证据 | 说明 |
|---|---|---|
| 层级 = PRINT | `params.cpp:104-107`；`parity_schema.py:91-96` | 蒙版编辑只需重印缓存负片，不重新显影（RFC-024 §8） |
| 负片分析（整帧一次） | `contrast_mask.cpp:11-13`、`pipeline.cpp:2785` | `prepare_contrast_mask(cmy)` 读负片 |
| 印相曝光前施加增益 | `pipeline.cpp:2332`；`contrast_mask.cpp:15-17` | `node_contrast_mask_epilogue` **替代** `node_enlarger_spectral` |
| 与预闪/相纸的先后 | `spk_mask_epilogue.comp:1-14` | `E = max(2^delta*(a*gain)+flash,0)`：增益乘在**预闪之前** |
| DI（16bit）路径 | `pipeline.cpp:2326-2332` | `di_active_` 提前 return，印相整段不跑 ⇒ 蒙版不影响 16bit DI |
| 不适用条件 | `contrast_mask.cpp:159-169` | 正片、`scan_film`、DI、`lut_mode` 一律不做 |

### 1.3 `spk_mask_reduce` / `spk_mask_epilogue` 语义

- **reduce**（`spk_mask_reduce.comp:1-20,55-68`）：整帧分网格，每格算 `x` 的等权均值；`x` 是三通道 `log2(A_c/A_ref_c)` 的平均（影调坐标），不是几何坐标。输出 `gw×gh` 小网格，主机侧再抽 base（Gaussian/guided）。
- **epilogue**（`spk_mask_epilogue.comp:1-25,67-105`）：逐像素取 `base = a*x+b`（网格双线性采样），`delta=f(base)`，`k=2^delta`，把 `k` 乘到印相曝光上；`core` 内 delta 恰为 0。
- **输入输出**：输入是 Cmy 负片 + 特性曲线 + base 网格 + 系数；输出是 3 通道 log 曝光。
- **支持任意多边形/径向/线性吗？** 不支持。它没有任何几何参数，网格是整帧固定划分；`meta` 里只有 `W,H,row0,gw,gh`（`spk_mask_epilogue.comp:82-95`）。它做的是「局部对比」，与 Lightroom 的线性/径向/画笔选区是两类东西。
- 可复用的**形状**只有「`2^delta` 乘曝光」这个施加点；空间光栅化另有现成设施：`ovs_rasterise` 已支持 `Op::Poly`/`Op::Circle` 覆盖率位图 + 模糊（`overscan_host.cpp:533-600`，声明 `overscan_host.hpp:81`）。

## 2 现有 mask 键能否表达局部调整

**不能。** 反证：

1. 6 个键里没有位置/半径/羽化/角度/多边形/位图任何一个；`highlights/shadows/core/scale` 全是影调与半径（`params.cpp:107-115`）。
2. 蒙版的「mask」由画面自身曝光推出（`spk_mask_reduce.comp:46-52`），不是用户画的选区。
3. 没有 per-region 调色参数：引擎 schema 里根本没有 `grade_*`/`exposure` 这类印相后调色键（`grep region|local_adjust|brush|radial` 于 `params.cpp/params.hpp` 零命中）。
4. 就算强行用 `highlights` 也只能做「按影调提亮高光」，做不到「只提亮画面左侧那个椭圆」。

缺的环：
- 空间蒙版参数与光栅化（解析式椭圆/线性，或位图）；
- 每区域独立的一套调色参数；
- 消费蒙版的调色阶段（引擎目前没有调色阶段，见 §3）。

## 3 App 侧现状

### 3.1 调色如何进引擎

- 6 杆/LGG/曲线/HSL **不进 `spk_set_params`**，引擎不认识这些键（`napi_init.cpp:456`、`EditorVM.ets:2192-2196`）。
- 路径：`EditorVM.commitGrade()`（`EditorVM.ets:2301`）→ 80 ms 防抖 → `regradeLive('grade')`（`:2339`）→ NAPI `regrade`（`napi_init.cpp:1484,1536`）→ `latent_grade::rgba16_to_rgba8()`（`grade_kernel.h:490`）→ 覆盖同一个 `.rgba`（8bit）。
- 模拟器：`gradeRgba8()`（`napi_init.cpp:1638`，调用点 `EditorVM.ets:2354`）。
- 参数序列化：`gradeToArray`/`lggToArray`/`curveToArray`/`hslToArray`（`gradeParams.ets:223,611,951,1230`）；HSL 控件只读 `values` 24 个数并回调（`HslEditor.ets:1-15,40-60`）。
- 引擎出图是 16bit（`spk_result.rgba16`）；调色与量化在同一趟完成，中性时逐字节等于旧路径（`grade_kernel.h:490-520`）。16bit DI 导出直接写引擎 `result.rgba16`（`napi_init.cpp:1882`），**不含调色**。
- 撤销：`layer='grade'`，不重建负片（`EditorVM.ets:2301-2330`），日志锚点 A6「零 `set_params`」。
- 印相层（含 contrast_mask）另走 `setSessionParams`，改一次是 **348 ms reprint**（`napi_init.cpp:6,60-63`；`EditorVM.ets:1969`）。

### 3.2 App 侧做蒙版的代价（基于现有实测）

实测基线（宿主 x86_64 -O2，`qa_tmp/report-v0350-grade.md:201-203`；HSL 增量 `qa_tmp/report-v0410-hsl.md:52-61`）：

| 档 | 像素 | 全调色 | ns/px | 中性短路 |
|---|---|---|---|---|
| 1600×1067 | 1.71 MP | 38.7 ms | 22.7 | 3.1 ms |
| 3400×2267 | 7.71 MP | 170.4 ms | 22.1 | 8.2 ms |
| 45 MP（8256×5464 估） | 45.1 MP | ~1000 ms（外推） | 22.2 | ~50 ms（外推） |

局部蒙版新增成本（估算，同一台宿主）：

| 组成 | 1600 | 3400 | 45 MP | 依据 |
|---|---|---|---|---|
| 解析式覆盖率（每像素） | 1–2 ms | 4–8 ms | 25–50 ms | 10–15 flop/px |
| 预计算 8bit 蒙版位图 | ~0.2 ms | ~0.8 ms | ~5 ms | 1 B/px 写带宽 |
| 第二套 1D 调色（覆盖 100%） | +9.7 ms | +42.6 ms | +250 ms | 基线的 ~25% |
| 第二套调色（覆盖 25%） | +2.4 ms | +10.7 ms | +63 ms | bbox 外早退 |
| 混合 3 次 lerp（全帧） | ~3.4 ms | ~15 ms | ~90 ms | ~2 ns/px |
| **合计（25% 覆盖、1D 局部参数）** | **~45 ms** | **~185 ms** | **~1110 ms** | — |
| **合计（100% 覆盖 + 局部 HSL）** | **~55 ms** | **~400 ms** | **~2200 ms** | HSL 1 带 ≈ +24.5%（3400） |

注：以上是宿主数字；真机 arm64 未测（`report-v0350-grade.md:268`），按经验再乘 1.5–3×。3400 档「只重调色 ≤420 ms」的判据（FR-104②）在最坏情况下会贴边。

## 4 两条路线对比

| 维度 | A 引擎内（新 mask 参数 + 新 stage） | B App 侧后处理（`rgba16_to_rgba8` 之后/之内） |
|---|---|---|
| 改动面 | `params.cpp/hpp` + `parity_schema.py` NATIVE_ONLY 顺序 + 新 shader + 光栅化 + `pipeline.cpp` 阶段 + `spk_engine.h` + App `printParams/preset/UI`；**且引擎没有调色栈**，局部彩色调整需先移植 LGG/曲线/HSL，或只做曝光/对比 | `grade_kernel.h` + `napi_init.cpp` + ArkTS `maskParams/preset/Snapshot/UI`；不动引擎、不重打包 shader |
| 性能 | GPU 单帧低（45 MP 串行 Gaussian 参考 260 ms，`doc/05-开发文档/17-M5-2-contrast-mask移植.md:29`）；但每次编辑是 PRINT 层 ⇒ 348 ms reprint，滑杆无实时拖动 | CPU：见 §3.2，25% 覆盖 ~+7%，100%+HSL 最多 ~2×；仍是「重跑调色」，3400 档 170→185–400 ms |
| 撤销 | 走 `layer='print'` ⇒ reprint 348 ms，甚至 `spk_open` 2.3 s（`napi_init.cpp:6`） | 走 `layer='grade'`，瞬时、零引擎调用（A6） |
| 配方 | 进 print 参数，`preset.ets:155-159` 已有同类模式；需 schema/版本迁移 | 进 grade 快照与配方（`EditorVM.ets:292-321`），与现有调色同层、同提交单元；老配方补中性即可 |
| 16bit | **无优势**：DI 在印相前就 return（`pipeline.cpp:2326-2332`），蒙版同样进不去 | 同样不影响 16bit DI（`napi_init.cpp:1882`）——现状即如此 |
| 主要风险 | 工作量最大、要过引擎门禁（重打包 + `sync-shaders.sh` + `verify-release --submit` + parity）；调色双实现违反 FR-105③ | 8bit 羽化带可能出带状；大区域 + HSL 时延；位图存储（画笔）体积 |
| 结论 | 只适合「引擎原生曝光型局部调整」，且交互要接受 reprint | **与现有架构一致，代价可控** |

## 5 工作量（人天，1 人）

| 项 | 线性/径向渐变 | 画笔 |
|---|---|---|
| 核与数据模型（coverage + 第二 Tap/Lut + blend） | 3–4 | 4–6（位图/笔画回放） |
| NAPI 入参与缓存/序列化 | 1–2 | 1–2 |
| ArkTS 参数模型 + 快照 + 配方 + preset | 3–4 | 3–4 |
| UI（选区手势、覆盖层、chip/滑杆、44vp 热区、转场合规） | 5–7 | 7–10 |
| 测试与验收（A1 中性、耗时、撤销、配方往返） | 2–3 | 3–4 |
| **小计** | **14–20** | **18–26**（增量 10–15） |
| 若改走引擎（仅曝光/对比） | 12–18 | 20–28 |

画笔存储建议：**存笔画矢量**（点序列 + 半径/硬度/流量）在打开时重放到位图，配方只有 KB 级；若存位图，1600 档 1.7 MB、3400 档 7.7 MB、45 MP 45 MB，配方文件不可接受。

## 6 MVP 与验收建议

- 单区域；类型 `linear | radial`；参数 `{cx,cy,r,feather,angle,p0,p1,invert}`（归一化 0…1）。
- 局部参数复用现有 6 杆 + LGG + 曲线（全 1D，能折进第二张 LUT，最省）；暂不做 per-region HSL、不做多区域。
- 进 `Snapshot` 与配方；中性时 `mask=null` 走原路径，A1 逐字节不变。
- 只在 8bit 预览/导出生效；16bit DI 明确标注「不含调色与局部调整」（与现状一致）。
- 验收：`uitest dumpLayout` 贴选区手柄 bounds（≥44×44vp）；`graded:` 日志贴 1600/3400 的 `grade_ms`；配方往返单测；撤销一次不进引擎。

---
推荐路线：B（App 侧后处理，`grade_kernel.h` 内叠加蒙版调色）。
MVP 范围：单区域线性/径向渐变 + 局部 6 杆/LGG/曲线，8bit 路径，画笔与多区域后置。
工作量：线性/径向 MVP 14–20 人天；画笔再加 10–15 人天。
最大风险：8bit 羽化带状 + 大区域带 HSL 时 3400 档逼近 420 ms 预算（真机未测）。
是否需要引擎改动：否（16bit DI 本来就不含调色，引擎现有 mask 键不可复用）。
