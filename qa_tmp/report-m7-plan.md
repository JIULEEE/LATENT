# M7 / FR-19 45MP 分块导出 — 可施工技术方案

- 日期：2026-11-05　范围：`engine-ohos/upstream/engine` + `app`
- 前提：**分块执行器已经存在**（`Pipeline::run_stages_striped`，RFC-020 §4），45MP 的敌人不是"没有分块"，而是
  **12 个 stage 里有 5 个是 `Whole`**，以及 **overscan 与 striped 互斥**。

## 0 结论摘要

| 问题 | 结论 |
|---|---|
| 需要新架构吗 | **不需要**。`StageClass / run_stages_striped / band_from / band_into / strip_plan / band_row0_` 就是落点（`src/pipeline/pipeline.hpp:531-600`，`pipeline.cpp:2157-2270`） |
| 真实瓶颈 | `film_blurs`（halation 尾部的 IIR，σ≈5.9 px @45MP）与 `film_couplers`（DIR 20 µm → 4.55 px）是 `carried` → 整帧扫；整帧 4 个平面 ×512 MiB = **2.0 GiB**，overscan 下画布 68.3 MP → **3.1 GiB** |
| midgrey 是不是全局统计 | **不是**。`print_exposure_gain_[3]` 来自 host 的 1×1 midgrey 探针（`printing.cpp:110-182`、`pipeline.cpp:1602-1616`），不读图像。doc/26 §2.2 的这条判断要纠正 |
| glare 是不是必须整帧 | 场是逐像素 RNG（`Rng(i,…)`），模糊 σ = `glare.blur(0.5)×tier_ratio×√amount` ≈ 0.5 px → **FIR，可分块，halo≈2 px**；唯一障碍是 RNG 用了帧内绝对索引 |
| 分块能省多少内存 | 只把 bandable 段变便宜（3 band × 140 MiB ≈ 420 MiB）；**峰值由 whole stage 决定，分块本身几乎不降峰值** |
| 最小可见价值 | ①去零累加器平面（1 commit，省 512–782 MiB）②grain/glare 传基址索引 → 两个 Whole 变 bandable ③解封 overscan+striped |

## 1 Q1：逐 stage 的全局性、可分块性、overlap

派发顺序即 `kFilmStages`（`pipeline.cpp:2071-2079`）与 `kPrintStages`（`:2081-2087`）的表序；
每个 stage 内部的 node 顺序见 `pipeline.cpp:1897-2065`。

| # | stage（表:行） | 内部 node 顺序 | 输入依赖 | 可分块 | overlap(px) |
|---|---|---|---|---|---|
| 1 | `film_scale_and_expose` (`:2072`) | `node_scene_latitude`→`node_upsample`→`node_exposure` | 纯逐像素；latitude 已消费 `band_row0_/strip_plane_h_`（`scene_latitude.cpp:47-51`） | ✅ | 0 |
| 2 | `film_boost` (`:2073`) | `node_boost`→`node_headroom` | **全帧 max**（`device_max`，`:919`、`:972`） | ❌（无预跑 reduce 时） | 0（只需标量） |
| 3 | `film_overscan` (`:2074`) | `node_overscan` | 整张画布，**尺寸改变**（`overscan.cpp:2243-2252`） | ❌（画布本身可按画布行切，见 §2） | — |
| 4 | `film_blurs` (`:2075`) | `node_lens_blur`→`node_halation` | 序列 blur：`demand.halo = lens + scatter + bounces` 之和（`pipeline.cpp:1146-1161`） | ⚠️ 仅当全部 σ<3 px；默认参数下 **IIR → carried** | 默认 half: `R(σ_tail 5.9px)≈18` |
| 5 | `film_log_and_curves` (`:2076`) | `node_expose_log`→`node_film_curves` | 纯逐像素，**产出第二个平面 `log_e_film`** | ✅ | 0 |
| 6 | `film_couplers` (`:2077`) | `node_dir_couplers` | DIR 扩散 20 µm/pitch = 4.55 px ≥3 → IIR | ❌ carried | `R(σ 4.55px)≈14` |
| 7 | `film_grain` (`:2078`) | `node_grain`→`grain_realise` | `Rng(i, stream, seed)` 逐像素（`grain.metal:23,47`）；dye-cloud blur 仅在 σ>0.4 时开（`pipeline.cpp:65,1369`），45MP 下 σ≈0.03 px → **关** | ⚠️ 实质可分块，只缺 `i0` | 0（简单路径）/ `R(g.blur 0.65)≈2` |
| 8 | `print_spectral` (`:2082`) | `overscan_film_present`→[DI｜`contrast_mask_epilogue`]→`enlarger_spectral`→`print_exposure`→`print_curves`→`scan_spectral`→`bw_correction` | 纯逐像素 + 已备好的 mask 网格（`contrast_mask.cpp:171,345`）；`print_exposure` 是 host 标量 | ✅ | 0 |
| 9 | `print_glare` (`:2083`) | `lognormal_field`→`gaussian(σ=0.5)`→`glare_add` | RNG 场逐像素 + 小 FIR（`pipeline.cpp:1703-1738`） | ⚠️ 实质可分块，只缺 `i0` | 2 |
| 10 | `print_linear` (`:2084`) | `xyz_to_rgb`→`gamut_compress` | 纯逐像素 | ✅ | 0 |
| 11 | `print_scan_finish` (`:2085`) | `scanner_blur`→`unsharp`→`overscan_light` | 序列 FIR（σ ≈ 0.7 px）；`overscan_light` 逐像素但按画布绝对索引 | ✅ | `R_scanner + R_unsharp` ≈ 4 |
| 12 | `print_output` (`:2086`) | `edr`→`cctf` | 纯逐像素 | ✅ | 0 |

stage 表之外的三处"整帧预备"（不在 `run_stages_striped` 里，必须单独处理）：

| 预备 | 位置 | 性质 | 分块策略 |
|---|---|---|---|
| 自动曝光计量 | `engine.cpp:1064-1079`（kMeterLongEdge=1600，`engine.cpp:83`） | 每 session 一次，与 tier 无关 | 不动（已与导出一致） |
| contrast-mask 网格归约 | `contrast_mask.cpp` `prepare_contrast_mask`（`spk_mask_reduce` → 512 cell 长边） | 全帧和，**可结合** | 逐 band 归约后 host 合并（顺序差异在 1e-7 量级） |
| boost/headroom 的 max | `device_max`，`pipeline.cpp:533-551` | max **可结合** → 逐 band reduce + host `fmax` 是**精确**的 | 预跑一遍 band reduce |

关键陷阱（必须写进验收）：**halation 的 FIR/IIR 分支随 tier 翻转**。σ_tail = 9.3 µm / pitch；
live(1600 px, pitch 22.5 µm) → σ 1.14 px → FIR；full(8192 px, pitch 4.39 µm) → σ 5.9 px → IIR。
所以在 live 档做的条带对齐测试**不能**证明 full 档对齐（`Blur::demand` 已是按当前参数算的，报告里 `resolution`
会从 "banded" 变成 "swept"）。

## 2 Q2：叠加/写入路径（`spk_overscan_*`）在分块下怎么贴

事实：`node_overscan` 不是"叠加",而是**换了一张更大的平面**——画布 = 片门 + 沿片方向余量，
横向是整卷片宽（35 mm）（`overscan.cpp:614-639`）。45MP（8192×5464，pitch 4.39 µm）→ 画布 ≈ 8578×7965 = **68.3 MP**，
是帧的 1.53 倍。其后 `overscan_film_present` / `overscan_light` / `add_mask` 都断言
`in.h == canvas_h && in.w == canvas_w`（`overscan.cpp:2331-2347`、`:2349-2366`）。

建议：**"最后统一画一次"**，即画布作为一次 `Whole` stage 生成，之后的 print 段在**画布尺度**上按画布行分块。

理由（三条，都是代码事实）：
1. 画布 kernel 的输入是 (画布坐标 → 胶片毫米) 的纯函数：`canvas_to_film()` 只用 `P_PX/P_CU/P_CV/P_A*`
   与画布像素坐标（`spk_overscan_canvas.comp:47-62`），无跨行状态 → 按画布行切 = 只需把
   `uint i = spk_global_index()` 换成 `i0 + …`，其余一行不改。
2. 若"按块画"，每块都要 `overscan_layout()` 一次随机布局（`overscan.cpp:2194+`，齿孔相位、扫描旋转、
   漏光种子都在里面），块间会拿到**不同布局** → 接缝处齿孔错位。布局必须**每帧抽一次**。
3. `film_present/light/add_mask` 的参数块 `p` 里已含画布尺寸（`P_CW/P_CH`），分块只需要再加一个基址，
   不必重算布局。

代价诚实说明：画布这一步仍要 782 MiB（3ch float32 @68.3 MP）+ 输入 512 MiB，**无法靠分块消掉**；
它天然是全帧操作。要压它只能改成"画布分带生成 + 分带消费"（画布不落整张），那是第二轮（§6 S3'）。

## 3 Q3：全局统计量怎么算

逐个清点"真正读全图统计量"的只有两处（midgrey 是 host 常量，glare 是逐像素场）：

| 统计量 | 现状 | 分块下需要什么 |
|---|---|---|
| `max_raw`（boost 分母）/ `clip`（headroom） | `device_max`（`pipeline.cpp:533`），每 stage 现算 | **精确的全帧 max** |
| contrast-mask 网格 | `spk_mask_reduce` 全帧归约（`contrast_mask.cpp`） | 逐 band 归约后 host 合并 |
| midgrey / print_exposure | host 常量，1×1 探针（`printing.cpp:110-182`） | 什么都不用 |
| glare 场 | `lognormal_field(seed=print_seed_)`，逐像素 | 只要基址索引 `i0` |

两方案对比：

| 方案 | 误差 | 成本 |
|---|---|---|
| A：1/8 降采样跑统计 | **不可接受**。max 会被低通削掉几个百分点；`node_boost` 用 `x0 = raw_x0/max_raw` 与 `kk ∝ 1/denom`（`pipeline.cpp:927-943`），峰值 3–5% 的误差直接变成高光亮度差；项目判据是 ≤1 LSB | 读 1/8 行（64 MiB）3–5 ms |
| B：全分辨率逐 band reduce + host 合并 | **零误差**（max 可结合，IEEE 下逐位相同） | 全帧读一遍 512 MiB，20–35 ms（一次性） |

推荐 **B**。接口草案（两层，内核层不放新 ABI 也能先做）：

```cpp
// src/pipeline/pipeline.hpp —— 内部：与 strip_plan 共用同一份 band 计划
struct FrameStats { double max_raw = 0.0; double clip = 0.0; };
bool Pipeline::frame_stats(const Image& plane, FrameStats& out, std::string& error);
// 实现 = 对 strip_plan(plane.h) 每 band 调 spk_reduce_max（需要 meta 里加 base 索引 i0），
//        host 侧 std::fmax 合并 256 个 partial；不新增任何平面（partial 只有 1 KiB）。

// include/spektrafilm/spk_engine.h —— 对外（让 app 能显示"分析中"进度）
typedef struct {
    double   max_raw;         /* film 侧全帧最大值：boost 的归一化分母 */
    double   clip;            /* headroom 的裁剪电平（多数片基为 0 时等于 max_raw） */
    uint32_t mask_gw, mask_gh;/* contrast-mask 网格尺寸，已归一化到 512 cell 长边 */
    uint32_t reserved;
} spk_frame_stats;

spk_status spk_frame_stats(spk_session* s, spk_frame_stats* out);
```

落地顺序：`spk_reduce_max` 支持 `i0`（`util.metal:61-88` 的 stride 循环 + `spk_reduce_max.comp`）→
`Pipeline::frame_stats` → `node_boost`/`node_headroom` 改读 `stats_.max_raw/clip`（`pipeline.cpp:919,972`），
这样 `film_boost` 从 `Whole` 降级为 `Pointwise`（表项 `:2073` 改类），省掉一次整帧 out 平面。

## 4 Q4：内存账（45MP = 8192×5464 = 44,761,088 px）

平面单位：3ch float32 = 44,761,088×12 = **512.25 MiB**；1ch = 170.75 MiB；2ch = 341.5 MiB；
RGBA16 输出 = 8 B/px = 341.5 MiB；画布（68.3 MP）3ch = **781.9 MiB**，RGBA16 = 521.3 MiB。
所有数字取自真实分配点：`Image`（`image.hpp`，紧凑无 padding）、`gpu_->alloc/alloc_persistent`
（`engine.cpp:1021-1201`）、`blur.cpp:24-150/235-262`、`grain_realise`（`pipeline.cpp:1328-1420`）。

| 阶段 | 同时存活的满帧平面 | 帧尺度 MiB | 画布尺度 MiB |
|---|---|---|---|
| open/上传 | in 3ch | 512 | — |
| `film_prefix`（cast/decode/geometry + Y 回读 1ch） | 3×3ch + 1×1ch(host) | 1536 + 171 | — |
| `film_scale_and_expose`（`node_upsample`: tc 2ch + b 1ch，`pipeline.cpp:876-882`） | in + tc + b + out | 512+341+171+512 = **1536** | — |
| `film_boost` | in + out | **1024** | 1564 |
| `film_overscan` | in + canvas | 512+782 = **1294** | — |
| `film_blurs`（halation mixture：in + zero + acc + next，`blur.cpp:243-256`） | 4×3ch | **2048** | **3128** |
| `film_log_and_curves` | in + log_e + out | 1536 | 2346 |
| `film_couplers` | in + log_e + acc + out | 2048 | 3128 |
| `film_grain`（dye-cloud 路径：grain + layer + accumulated） | 4×3ch | 2048 | 3128 |
| `print_spectral` | in + out | 1024 | 1564 |
| `print_glare`（field + blurred field 各 1ch） | 2×3ch + 2×1ch | 1366 | 2085 |
| `print_scan_finish` | in + tmp + out | 1536 | 2346 |
| `materialise`（rgb + rgba16 + texture，`engine.cpp:1171-1201`） | 1×3ch + 2×RGBA16 | 1466 | 1824 |

8 bit 与 16 bit 的差别**只存在于最后一步**：管线内部恒为 float32；`spk_to_rgba16` 是唯一出口
（`engine.cpp:1180`，`spk_engine.h:119`），8 bit 是 app 侧 JPEG/PNG 编码。所以"8 bit 45MP"只省
171 MiB（RGBA8 171 MiB vs RGBA16 342 MiB），**峰值不变**。

"4 块 × overlap 64" 的峰值：
- band 行高 = ⌈5464/4⌉ + 2×64 = **1494 行** × 8192 = 12.24 Mpx → 3ch plane = **140 MiB**；
  bandable run（3 个存活 band）≈ **420 MiB**；画布尺度 band（7965/4+128 = 2119 行 × 8578）≈ 218 MiB/plane → 654 MiB。
- **但峰值取 max(bandable, whole)**，而 whole 段仍是 2048 MiB（帧）/ 3128 MiB（画布）→
  分块后峰值 ≈ **2.0 / 3.1 GiB，几乎没动**。
- 去掉零累加器（§6 commit 1）→ whole 降到 1536 / 2346 MiB；
  再把 grain/glare 变 bandable 并把 boost 降级为 Pointwise → whole 只剩 overscan/ blurs / couplers。
- 要让 45MP 进 1.5 GiB，必须把 IIR 也分块（carried state：横向 0 halo，纵向状态 = 每 band 边界
  w×3×4 float = 8192×3×4×4 B = 393 KiB）。那是 5–8 人日的第二轮，不是 3–5 人日能碰的。

与实测对账：doc/26 记录 45MP 峰值 2,685,665,520 B（2.5 GiB）、24MP 2,016,000,192 B（1.88 GiB）、
12MP 1,056,000,036 B（0.98 GiB）。上面的 whole 段数字与之同量级且同趋势（多出来的差是 pool 未及时回收的
前几个平面），说明模型可用。

## 5 Q5：3–5 人日的三个候选切片

| 切片 | 内容 | 人日 | 价值 | 风险 | 验收 |
|---|---|---|---|---|---|
| **S1 去零累加器平面** | `Blur::mixture` 首个组件不再 `alloc_zeroed`，改 `accumulate=2`（`out = wt*conv`，不加 acc）。改 `blur.metal:44-46`、`:87`、`:109` + `spk_sep_fir_acc.comp:60`、`spk_iir_df_acc.comp:97,120`（Vulkan 的 image 分支） | 1–1.5 | 45MP whole 段 −512 MiB，画布段 −782 MiB；halation 一开就受益 | 权重语义改错会静默改变画面（必须 ≤1 LSB 对账） | `parity_render` 在所有 tier 哈希不变；`memory_report.frame_high_water_bytes` 24MP < 1.7 GB |
| **S2 grain/glare 变 bandable** | 内核 meta 加基址 `i0`（`grain.metal:23,58,79,118`、`spk_lognormal_field`、`spk_glare_add`），host 传 `band_row0_ * in.w`；新增 `grain_demand()`/`glare_demand()`（σ<3 时 `halo=R`，否则 carried）；表项 `pipeline.cpp:2078`、`:2083` 改 Neighbourhood | 2–3 | 12 个 stage 里 5 个 Whole 掉到 3 个；strip 报告里 `resolution` 从 "whole" 变 "banded"；导出档可用 strip 出图而不牺牲颗粒/眩光 | RNG 必须**逐位**同帧：`Rng(i0+i, stream, seed)`；`film_seed_`/`print_seed_` 必须每帧抽一次（`pipeline.cpp:1879`、`:2372`）——若改成"每次调用抽种子"就会接缝 | full 档 8192 宽：strip=1024 vs strip=0 哈希相同；颗粒区跨接缝取样分布一致 |
| **S3 解封 overscan + striped** | 删 `overscan.cpp:513-515` 的拒绝；`run_stages_striped` 在"改变形状的 whole stage"之后**重新 `strip_plan`**（现在 plan 在 `pipeline.cpp:2356/2434` 一次性算好，`frame_h` 在 `:2216` 固定）；print 段按画布行切 | 3–4 | 边框/齿孔/边码从 12 MP 上限抬到 24 MP（`BORDER_PIXELS=12_000_000` 正是画布翻倍造成的，`imageService.ets:46`） | 画布 1.53× 帧（68.3 MP），S3 只降 band 内存，不降画布那 782 MiB；`P_CW/P_CH` 与索引基址必须一致 | 12 MP 边框：strip on/off 画布哈希相同、`canvas_w/h` 相同；24 MP 边框峰值 < 1.8 GB |

不建议的切片：把 `spk_render` 改成"每块调一次"。原因有代码依据：`film_seed_`（`pipeline.cpp:1879`）
与 `print_seed_`（`:2372`）是**每帧一次**的抽样，逐块调用会让每块换一个颗粒/眩光 realization；
`contrast_mask` 的网格与 `overscan_layout` 的随机布局也是每帧一次。分块必须是"一次调用内多带"，
而不是"多次调用各画一块"。若非要给 app 一个流式接口，形态应是回调而不是 N 次调用：

```c
typedef bool (*spk_row_sink)(void* user, const uint16_t* rgba16, uint32_t row_stride_px,
                             uint32_t y0, uint32_t rows);
spk_status spk_render_stream(spk_session* s, const char* tier, spk_row_sink sink, void* user,
                             spk_result* out);   /* 一次 session、一次种子、逐带写出 */
```

## 6 推荐路线 + 工作量 + 前三个 commit

路线：**先把"Whole 的个数"从 5 降到 2（S1+S2），再解封 overscan（S3），最后才碰 IIR carried 与流式 ABI。**
理由：峰值由 Whole 段决定（§4），分块本身不降峰值；而 S1/S2 的收益在所有档位都成立（不只 45MP），
风险面也小（S1 只改权重语义、S2 只改索引基址，两者都能用哈希逐位验证）。

工作量：S1 1.5 + S2 3 + S3 4 = **8.5 人日**到"24MP 边框可导、45MP 需关 halation"；
再加 IIR carried bands（4）+ 流式导出 ABI 与 app 拼接 TIFF/PNG（4）= **16.5 人日**到"真 45MP 全功能"。

前三个 commit：

1. **`blur.cpp` 去零累加器**（0.5 人日）
   `src/pipeline/blur.cpp:247-256`：首个组件不再 `gpu_->alloc_zeroed`，改传 `accumulate=2`；
   同步 `src/shaders/blur.metal:44-46`（FIR）与 `:87,109`（IIR）、`src/shaders/vulkan/spk_sep_fir_acc.comp:60`
   与 `spk_iir_df_acc.comp:97,120` 加 "只乘 wt、不加 acc" 分支。
2. **基址索引 `i0` 一次铺开**（0.5 人日，纯管道）
   `src/pipeline/pipeline.cpp:2221`（`band_row0_ = read.y0` 处）+ `:1316`（`node_grain`）、`:1703`（`node_glare`）：
   把 `uint32_t n[1] = {pixels}` 扩成 `n[2] = {pixels, band_row0_ * in.w}`；`src/shaders/grain.metal:23,58,79,118`
   改 `uint i = meta[4] + thread_position_in_grid.x;`。
3. **grain/glare 降级为 Neighbourhood**（2 人日）
   `src/pipeline/pipeline.cpp:2078`（`{"film_grain", StageClass::Whole, …, nullptr}` → `Neighbourhood` + `&Pipeline::grain_demand`）
   与 `:2083`（`print_glare` 同改）；新增 `Pipeline::grain_demand()` 放 `:1146` 附近（与 `film_blurs_demand` 并列），
   σ = `g.blur * tier_ratio()` 与 dye-cloud σ 取 max 后 `Blur::demand()`；`pipeline.cpp:65` 的
   `kMinEffectiveBlurSigma` 是唯一的"是否真有模糊"判据，demand 必须复用同一个常量。
```

补充三点调研中发现、报告里已写但与既有文档冲突的事实，供你决定是否同步改 `doc/05-开发文档/26-M8-RAW与分块导出计划.md`：

1. doc/26 §2.2 说"print LUT 的 midgrey 统计需整帧缩略图"——错。`print_exposure_gain_` 来自 host 常量表（`printing.cpp:110-182`，`pipeline.cpp:1602-1616`），不读任何图像。
2. doc/26 §2.2 说"条带 + 3σ halo 对 halation 精确"——在 full 档不成立：σ_tail = 9.3 µm/pitch = 5.9 px ≥ `kSmallSigmaMax=3`，走 IIR，`Blur::demand()` 返回 `carried=true`（`blur.cpp:161-168`），执行器把它整帧扫。live 档（pitch 22.5 µm）反而是 FIR，"在小图验证对齐"会得到假阳性。
3. `blur.cpp:243-256` 的注释还在说 IIR 需要 transpose（"a transpose, a result, and a transpose back"），但 `iir()` 的注释与实现（`blur.cpp:113-140`）已明确 transpose 被删除——注释漂移，做内存账时别按注释算。

产物落盘：本子代理只读，未创建 `qa_tmp/report-m7-plan.md`；上面代码块即全文，可直接写入。