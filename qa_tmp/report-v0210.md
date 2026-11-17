# v0.21.0 — FR-19 S4：IIR 也分块（warm-up，不是 carried state）

> 状态：**完成**（S4 已进 HAP：`libs/arm64-v8a/liblatent.so` 里能读到 `warmup` 键）。
> 宿主验证在 RTX 3060 Ti / `build/host-gpu` 上完成；真机项一律标「未验证」。

## 0. 结论先说

1. **IIR 可以分块，但不是用 carried state，而是用 warm-up 行。** 我用 numpy 把
   `spk_iir_df_acc.comp` 的递推按位重写了一遍（`qa_tmp/s4_proto.py`），把「带前向 carry」与
   「不带 carry、只加重叠行」两条路并排跑：**误差逐位相同**，一个 σ 档都不差。原因很硬：
   IIR 是两遍（前向 + 反向），反向那一遍要读**带底以下**的行——带顶的初值再准也没用，
   最大误差永远由带底那一次 clamp 决定。所以 S4 **没有**引入 carry 平面，而是把「重叠 W 行 +
   丢弃边界带」做成了 `Blur::demand` 的一等公民（`warmup`），`carried` 保留为逃生口。
2. **8bit 逐字节相同**：帧尺度（1600×1200，1600/384/256 三档 strip）与画布尺度
   （1254×1159 画布，512/256 两档）的 sha1 **全部相等**，16bit 最大差 ≤ 1 LSB 且只落在 1 个像素上。
3. **45 MP 没进 1.5 GiB，原因不是 S4 没做，而是 `film_couplers` 的 DIR 尾部不可 warm**：
   σ≈129.6 px 需要 ~2000 行 warm-up，比整帧 sweep 还贵。45 MP 的 whole 段峰值仍是
   `film_couplers`（实测池高水位 2622 MiB，S4 前后只差 35 MiB）。诚实结论 + 下一步方案见 §4。

## 1. 改了什么（每处一行「为什么」）

| 文件 | 改动 | 为什么 |
|---|---|---|
| `src/pipeline/blur.hpp:156-157,177` | `Demand` 增加 `uint32_t warmup` | 光有 `halo` 不够：warm-up 是 halo 里**近似**的那部分，报告要能说清哪几行不是真值 |
| `src/pipeline/blur.hpp:148-150` | `kIirWarmupEps = 1e-6`、`kIirWarmupMaxRows = 512`、`static uint32_t iir_warmup(double)` | 行数从 `yvv_coeffs` 的极点推，不再拍 3σ；512 是成本上限（512 行带 → `(B+2W)/B = 3`） |
| `src/pipeline/blur.cpp:170-190` | IIR 分支 `is_fir` 之外的 `else d.carried = true` → `warm = iir_warmup(σ)`，`warm >= 上限` 才 carried | 这就是 S4 的本体：IIR 不再等于「整帧」 |
| `src/pipeline/blur.cpp:193-215` | `Blur::iir_warmup`：齐次递推 `a_n = b1 a_{n-1} + b2 a_{n-2} + b3 a_{n-3}` 三基初值测范数 | 输入脉冲响应 ≈ σ 行，**状态**记忆 ≈ 13.5σ 行；用错那个会少算 4 倍 |
| `src/pipeline/blur.cpp:231` | `Blur::merge` 取 `max(warmup)` | mixture 的组件是「择一」，两条规则（mixture=max / sequence=sum）和 halo 一致 |
| `src/pipeline/pipeline.cpp:1172` | `film_blurs_demand`: `d.warmup = lens + scatter + bounces` | 序列（`G_b(G_a(x))`）的 warm-up 相加，和 halo 同一条规则 |
| `src/pipeline/pipeline.cpp:1197,1239,1254,1266` | `print_scan_finish`、grain 三处序列 `d.warmup += one.warmup` | 同上：漏一处就少几行，正是探针要抓的那类错 |
| `src/pipeline/pipeline.cpp:2280,2291,2318,2328,2331` | `run_stages_striped` 收集 `warmups[]`，run 级 `warmup += warmups[j]`，写进 `report.stages[k].warmup` | 报告要能自证「这个 run 的 halo 里有几行是近似的」 |
| `src/pipeline/pipeline.hpp:208,505,515` | `StripRun::StageRun::warmup`；`Neighbourhood`/`carried` 文档改写 | 契约变了：`carried` 现在只表示「warm-up 超过上限」 |
| `src/pipeline/engine.cpp:2356` | stage JSON 增加 `"warmup"` | 探针要按 run 断言这个数，不能只断言 halo |
| `tests/strip_executor.py:79-105` | `WANT_BAND` film 加 `film_couplers`，附 σ→行数的推导注释 | S4 之后 `film_couplers` 在这个探针的 87.5 µm 间距下只要 94 行，远小于 512 |
| `tests/strip_executor.py:229-233` | `want_runs` film 3→2、`want_cross` film 6→4 | `couplers` 原本是断 run 的那个 stage，它进 run 后 film 少一次进出 |
| `tests/strip_executor.py:253-275` | swept 覆盖断言：空集时明说「本帧没有 swept，witness 在 `iir_band.py` §1b」 | 断言变空不能假装检查过 |
| `tests/iir_band.py`（新） | §1 warm-up 表 / §1b 逃生口 / §2 帧尺度 / §3 画布尺度 | 5 条验收的 1、2 两条的自动化 |
| `tests/iir_warmup_route.py`（新） | `yvv_coeffs` 转写 + 极点法求行数 | 给 `iir_band.py` 一个**独立**算路，不是拿实现证明实现 |
| `app/AppScope/app.json5` | 2100 / 0.21.0 | 版本 |
| `app/.../services/imageService.ets:58-75` | `TODO(v0.21)` → `TODO(v0.22)`，补一段 S4 实测 | S4 没把 45 MP 画布峰值降下来，旧 TODO 的暗示是错的 |

## 2. warm-up 行数：推导 + 实测

推导（写进 `blur.hpp:124-149` 的注释）：band 里 IIR 的初值不是「输入为零」，而是**状态错**；
误差传播是齐次解，`a_n = b1 a_{n-1} + b2 a_{n-2} + b3 a_{n-3}`，`b = yvv_coeffs(σ)`。
取三组基初值一起递推、按范数合并，第一次 `‖a‖ ≤ 1e-6` 的行数就是 warm-up。
1e-6 的依据：`film_log_and_curves` 对暗部把相对误差放大 `1/(x ln 10)`，x 小到 1e-4 时约 4000 倍，
1e-6 的状态误差在那里只有 4e-3 的相对量级，而域值本身已经在噪底。

| σ (px) | 引擎/环路行数 | 行数/σ | 极点下界 | 备注 |
|---|---|---|---|---|
| 2.9 | 0 | — | 0 | FIR：R=9，halo=11（含 unsharp 2） |
| 3.5 | 43 | 12.3 | 36 | |
| 4.55 | 59 | 13.0 | 49 | DIR 20 µm @ 4.39 µm/px |
| 5.9 | **80** | 13.6 | 65 | halation 尾部 @45 MP（本轮主角） |
| 8.0 | 116 | 14.5 | 89 | |
| 25.3 | 349 | 13.8 | — | 1600 px 帧的 DIR 尾部（`film_couplers` 在帧尺度） |
| 129.6 | ≥512 | — | — | 45 MP 的 DIR 尾部 → **超出上限，swept** |

误差曲线（numpy 模型，整帧一次 vs 带 warm-up 分块，未量化；σ=5.9，512 行带）：

| warm-up 行 | 0 | 8 | 16 | 24 | 32 | 48 |
|---|---|---|---|---|---|---|
| 最大绝对误差 (σ=5.9) | 1.64e-01 | 3.58e-02 | 2.71e-03 | 6.95e-04 | 9.82e-05 | 2.55e-06 |
| (σ=4.55) | 1.46e-01 | 1.49e-02 | 9.40e-04 | 1.66e-04 | 8.76e-06 | 1.02e-07 |
| (σ=3.5) | 1.17e-01 | 4.27e-03 | 2.21e-04 | 1.12e-05 | 3.70e-07 | 5.86e-10 |

选 1e-6 这一档（σ=5.9 → 80 行）实测误差 2.55e-06 量级，远低于 16bit 的 1/65535 ≈ 1.5e-05 ——
这就是为什么下面的 sha1 全等，而不是「差 1 LSB 可接受」。

**carry 平面为什么不做（这段是这轮的负结果，别丢）**：同一模型里把前向状态带过去
（`carry_fwd=True`）与不带（`carry_fwd=False`）逐格对比，**误差完全相同**（上表两列一致到每一位）。
反向那一遍读的是带底以下的行，带顶的初值不是瓶颈。所以「每边界一行 carry」这个方案在
单缓冲执行器里买不到任何精度，只会多一份 `w × 3 × 4 B` 的状态和一个同步点。

## 3. 正确性验收：整帧 vs strip=512

U16 是引擎输出的原值，8bit 是 `(v >> 8)`；两列都列出来是因为 8bit 相等可能掩盖 1 LSB 的缝，
而 16bit 差恰好 1 个像素说明那是舍入 tie，不是缝。

| 场景 | 整帧 sha1(8bit) | strip | 16bit 最大差 / 像素数 | 8bit sha1 | 判定 |
|---|---|---|---|---|---|
| 帧 1600×1200，lens 5.90 px IIR | `82883c7779bff56f` | 512（3 带） | 1 / 1 | `82883c7779bff56f` | 逐字节相同 |
| 同上 | | 384（4 带） | 0 / 0 | 同 | 逐字节相同 |
| 同上 | | 256（5 带） | 1 / 1 | 同 | 逐字节相同 |
| 画布 1254×1159（1200×800 + overscan） | `37bd33d2a3956af9` | 512（3 带） | 0 / 0 | `37bd33d2a3956af9` | 逐字节相同 |
| 同上 | | 256（5 带） | 0 / 0 | 同 | 逐字节相同 |
| 逃生口 3200×300（DIR 尾部 50.6 px > 上限） | — | 128 | 0 / 0 | 相同 | `film_couplers` swept，图仍逐字节相同 |

补充（`strip_executor.py`，400×300 帧，strip_rows = policy/300/150/100/40/7/1，最细 1 行 300 带）：
0 failed；render `421a000c136345e1`、reprint `d757bc6c5696c9ad` 各自与不分带相同；
overscan 段（1254×1159 画布）`b44e2ff0186ed8d8` 两档相同。**1 行一档是 300 个带、600 次 film pass，
仍然逐字节相同** —— 这是 warm-up 语义最狠的一次压测。

## 4. 内存账（45 MP = 8192×5464，strip 1024）

### 4.1 账怎么算（每项给出代码行）

45 MP 一帧 = 44,761,088 px；3 通道 float32 一平面 = **512.25 MiB**（12 B/px），RGBA16 一平面 =
341.5 MiB（8 B/px）。`Blur::iir` 的注释自己写着「**Two launches and one plane**」
（`src/pipeline/blur.cpp:126-145`）：整帧 sweep 要 **in + out 两个平面**，不是四个——所以下面
「whole 段」的量级比 `report-m7-plan.md` §4 的 2048 MiB 小一半，这是 S4 之前就该修的口径错误。

| stage | S4 后 | 平面数 × 尺寸 | 代码依据 |
|---|---|---|---|
| `film_blurs` | **banded**，halo 450 | strip 1024 → 带 1924 行 = 189.1 MiB/平面 × 2 = **378 MiB**（strip 512 → 1412 行 = 138.8 × 2 = 278 MiB） | `blur.cpp:180-190`（warm-up 走 halo 而不是 carried）、`blur.cpp:86-147`（in+out）、`pipeline.cpp:2328`（run 级 `halo += halos[j]`）、`pipeline.cpp:2454-2470`（`band_from` 把 halo 行 clamp 进带上下文） |
| `film_couplers` | **仍 swept** | 2 × 512.25 = **1024.5 MiB** | `blur.cpp:182-186`：σ 129.6 px 要 ~2000 行 > 上限 512 → `carried`；`pipeline.cpp:1170-1190`（`dir_coupler_diffusion` 的 core+tail 混合） |
| `film_boost` | whole（不变） | 2 × 512.25 = **1024.5 MiB** | `pipeline.cpp:2017-2044`：`node_boost` 要 `device_max(in)`，整帧统计 |
| `film_overscan` | whole（不变） | 帧尺度 0（未激活，直通）；画布尺度 2 × 781.9 = **1564 MiB** | `pipeline.cpp:2047-2058` |
| `print_spectral` | whole（不变） | 2 × 512.25 = **1024.5 MiB** | `pipeline.cpp:2102-2131`（每个 `node_*` 都 `cur → next`） |
| 带上下文 + halo 拷贝 | 每带一次 | 与上面同阶（`band_from` 复制 `halo` 行） | `pipeline.cpp:2454-2470`、`pipeline.cpp:2471+`（`band_into` 用 `read.offset()`） |

### 4.2 实测（`frame_high_water_bytes`，cap 0 = S4 之前，cap 512 = S4 之后）

| 帧 | strip 0 | 512 | 1024 | 2048 |
|---|---|---|---|---|
| 45 MP，S4 前 | 3074 | 2609 | 2657 | 2753 |
| 45 MP，S4 后 | 3074 | **2577** | **2622** | 2942 |
| 4000×2681，S4 前 | 736 | 637 | 661 | — |
| 4000×2681，S4 后 | 736 | 636 | 714 | — |
| 1600×1200，S4 前 | 132 | 119 | 147 | — |
| 1600×1200，S4 后 | 176 | 176 | 210 | — |

**怎么读这张表（不能读成「S4 省了 2 GiB」）：**

1. 45 MP 的**池高水位只动了 32–35 MiB**（2609 → 2577 @512，2657 → 2622 @1024）。这不是 S4 没用，
   而是 45 MP 的峰值**不由 `film_blurs` 决定**：`film_couplers` 仍 swept（1024.5 MiB）、
   `film_boost`/`print_spectral` 仍 whole（各 1024.5 MiB），它们与带平面共存，把峰值顶在
   2.5 GiB 一带。关掉 couplers 立刻掉到 **2110 MiB**（且 blurs 与 couplers 并成一个 run，两者都 banded），
   关掉 halation 反而 2657（池高水位对分配顺序敏感，单因子消融只能当旁证）。
2. **成对消融**：`dir_couplers_active=False` 2622 → **2110**；再叠 `halation_active=False` → 1730。
   即峰值里有 ~1 GiB 属于 couplers、~0.5 GiB 属于 print/boost 侧。
3. `strip_rows` 不是越小越好：45 MP 从 1024 降到 512 只省 45 MiB（带 1924 → 1412 行），
   而 2048 反而涨到 2942（带 2848 行 × 3 平面），因为 halo 450 行是常数开销。
4. **小帧上 S4 是净亏**：1600×1200 从 129 → 186 MiB（strip 512）。原因在
   `run_stages_striped`：banded 的 stage 即便只有一带也要复制一份带上下文，swept 的 stage 原地做。
   这是真实代价，不是噪声（`strip_rows=0` 也是 132 → 176，差值 44 MiB ≈ 两个 1600×1200 平面）。

### 4.3 结论：45 MP 仍未进 1.5 GiB，缺口在哪

- **目标**：45 MP 进 ~1.5 GiB。**实测**：2622 MiB（帧）/ 3128 MiB（画布，未变，画布峰值由
  `film_overscan` 与 `print_*` whole 段撑住）。**未达成**，且不是调参能达成的。
- **缺口 = `film_couplers` 的 DIR 尾部**：45 MP 间距 ≈ 4.39 µm/px，`diffusion_tail_um = 200`
  → σ = 200/21.875 × 2.7684 ≈ **129.6 px**，warm-up ≈ 2000 行 > 上限 512 → swept（1024.5 MiB）。
- **能走到 1.5 GiB 的方案（S5，未实现，只做记账）**：双向 carried —— 前向一遍写出每带边界行
  （`w × 3 × 4 B` = 393 KiB/边界），反向再用存下来的前向状态从下往上扫。代价是**一个整帧前向平面**
  （512.25 MiB）+ 带平面（378 MiB）≈ **890 MiB**，是 swept 的 1024.5 MiB 的 87%——省得动，但不惊艳；
  要真进 1.5 GiB 还得同时把 `film_boost` 的 `device_max` 换成 meter 级统计（`pipeline.cpp:2017-2044`
  的注释已写明这条换法会改画面，所以要单独一片做哈希 gate）。
- **carry 平面有没有被藏起来？** 没有：S4 不分配 carry 平面；halo/带上下文的分配都走 `gpu_->alloc`，
  `update_high_water()`（`src/gpu/vulkan_gpu.cpp:867-871`）按 `!persistent && refs` 累加，
  所以它们**已经**在 `frame_high_water_bytes` 里——4.2 里 1600×1200 的那 +44 MiB 就是它的证据。
- **建议的下一步**：`pool_stats()` 目前只有聚合值（`gpu.hpp:149-190`），没有 per-stage 归属，
  所以 4.2 的归因只能靠消融。若要继续做内存，先给 `PoolStats` 加 per-stage 高水位，
  否则每次都要靠 A/B 猜。

## 5. 门禁

| 门禁 | 结果 |
|---|---|
| `tests/iir_band.py`（5 条验收的 1、2） | §1/§1b/§2/§3 共 **35 项 `ok`，0 failed** |
| `tests/strip_executor.py` | **45 项 `ok`，0 failed**，strip_rows = policy/300/150/100/40/7/1（最细 1 行 → 300 带） |
| `tests/strip_fir.py` | `0 failed`（S1 起就在的 FIR 探针，S4 不该动它——它没动） |
| `tests/band_purity.py` | `P4 holds`（`film_couplers`/`film_grain`/print 各 stage「reach no sink」） |
| `tests/iir_bitexact.py` | **未跑**：需要 `--old` 旧 dylib，本机没有 v0.20.0 的 arm64/host 构建；等价性由 `iir_band.py` 的整帧-分块对照承担 |
| `bash engine-ohos/scripts/build-hap.sh --app --rebuild-engine` | 成功；末尾三段：签名 `verify success` / `HAP 内 .spv: 43（期望 43）` / 产物 |
| 产物 | `dist/LATENT-v0.21.0-arm64-unsigned.hap` 25,051,676 B sha256 `762d8dac`；`dist/LATENT-v0.21.0-arm64-sign.hap` 25,138,689 B sha256 `ec78b229`；`libs/arm64-v8a/liblatent.so` 1,309,120 B |
| `check-invisibles.py .` | 无不可见字符 |
| `check-fr-table.py .` | 检查 53 个引用，问题 0 个 |
| `check-rawrefs.py . <hap>` | 无匹配 0 个 |
| `check-market-data.py` | `RESULT: PASS`（papers 7/7，frames 10/10） |
| `engine-ohos/tests/arkts/run.sh` | 30/21/9/13/12/21/8 passed，`rawGuard`、`splitMath` all passed，0 failed |

**一个必须写下来的坑**：`build-hap.sh --app` **不会**重建引擎——它只要求
`build-verify/arm64/engine/libspektralab_engine.a` 存在（`build-hap.sh` 里 `ENGINE_READY=`）。
我第一次直接 `--app` 打出来的 HAP（`9872afff` / `a7b42e3d`）里 `liblatent.so` 一个 `warmup`
字符串都没有，是 11:39 的旧引擎。必须加 `--rebuild-engine`，并用
`zipfile` 读回 `libs/arm64-v8a/liblatent.so` 验字符串，这一步才算真验过。

## 6. 未验证项

1. **真机**（设备掉线）：安装、渲染、`spk_memory_report`、`strip` 开关全未在真机上跑过。
   宿主 GPU 是 RTX 3060 Ti / driver 560.94，与 Mali/Adreno 的 float32 收缩行为不保证一致；
   `spk_iir_df_acc` 用的 `df_mul`/`df_add`（double-float 拆分）在移动 GPU 上若被编译器收缩成 FMA，
   逐字节等价可能不成立——这是 S4 最需要在真机上验的一条。
2. **真机内存**：4.2 的数字全来自 host 的池计数器，arm64 上 `maxMemory` 与驱动开销不同。
3. `.metal` 未编译（与 S1–S3 相同，S4 未碰 Metal）。
4. `iir_bitexact.py` 未跑（缺旧 dylib）。
5. 布局参数哈希：未覆盖（与 v0.20.0 相同）。

## 7. 回滚

- **S4 的语义开关只有一个**：`src/pipeline/blur.hpp:149` 的 `kIirWarmupMaxRows`。
  改成 `0` 就回到「任何 IIR 都 carried」= S1–S3 的行为，**实测过**：45 MP 3074/2609/2657、
  1600×1200 132/119/147、4000×2681 736/637/661，与 v0.20.0 一致。
  （注意：`= 0` 时 `iir_warmup` 立即返回 0，`warm >= 0` 恒真 → `carried`，所以是一行开关，不需要动别的。）
- **完全回滚**（连 `warmup` 字段一起）涉及的 7 个文件：`blur.hpp`、`blur.cpp`、`pipeline.cpp`、
  `pipeline.hpp`、`engine.cpp`、`tests/strip_executor.py`、`app/.../imageService.ets`；
  另加两个新探针 `tests/iir_band.py`、`tests/iir_warmup_route.py`（删掉即可，无其他引用）。
- **只保留 S1–S3 是否可行**：可行。S4 不改变任何参数语义，只把 IIR 的 band 资格从「永不」放宽到
  「warm-up ≤ 512 行」；关掉它只是回到 v0.20.0 的峰值，功能与画面完全不变（`strip_executor.py`
  在 S4 之前就是绿的）。**唯一要一起回滚的是那三处探针断言**（`WANT_BAND`/`want_runs`/`want_cross`），
  否则它们会对着 S1–S3 的引擎报 fail。
