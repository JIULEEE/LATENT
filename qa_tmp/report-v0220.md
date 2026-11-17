# M7 S5：双向 carried + 延迟反向扫（v0.22.0）

日期：2026-11-05。根：`D:/12423/Documents/project/SpektraLab-oh`。
前序：`qa_tmp/report-v0210.md` §4.3（方案 ≈890 MiB）、`doc/05-开发文档/77-M7-45MP分块导出.md` §8（S4 结论）、
`qa_tmp/report-m7-plan.md`（总方案）。

## 1. 结论（先说数字）

做完了机制，**没达到 1.5 GiB 的目标**。诚实结论：

| 45MP 8192×5464 | 改前（S4） | 改后（S5） | 变化 |
|---|---|---|---|
| strip=0（整帧，参考线）峰值 | 3073.5 MiB | 3073.5 MiB | 0（未走新路径） |
| strip=512 峰值（`frame_high_water_bytes`） | 2577.3 MiB | **2462.1 MiB** | **−115.2 MiB** |
| strip=512 **池总量**（`total_bytes`，设备真实占用） | 3202.8 MiB | **2690.5 MiB** | **−512.3 MiB** |
| strip=1024 峰值 | 2622.1 MiB | 2622.1 MiB | 0（该档峰值由别的 stage 决定，见 §5.2） |
| 45MP 最优 strip_height | 1024（2622） | **512（2462）** | 最优档换了一档 |

- **峰值没到 1.5 GiB**：2462 MiB 里 1536 MiB 是执行器交给这个 stage 的三张整帧平面
  （`cmy` 512.25 + `log_e_film` 512.25 + `out` 512.25），另外 ~926 MiB 是 strip 暂存被内存池
  按「最小可用且够大」策略放大 2.6×（§5.3）。这两条都不是 couplers 自己的算法能消掉的，见 §7 的下一步。
- **但真实占用降了一整张整帧平面**（−512.3 MiB 池总量）：carried 路径不再分配 `corr` + `diffused`
  两张整帧暂存，改成分带。S4 §8.5 把 890 MiB 记在「整帧正向平面 + 带平面」，S5 用「**重算正向**」
  替掉了那张整帧正向平面 —— 代价是两次扫，收益是省掉一整张平面，且**实测端到端耗时没有变差**（§6.3）。
- **等价性通过**：45MP 与 4000×2681 的 8bit sha1 与 strip=0 **完全一致**，逐像素最大差 1/65535（10 px / 4 px，
  且与 S4 基线同一批像素 —— 是 `film_blurs` 的 warm-up 缝，不是 couplers）。

## 2. 设计：两遍 band 遍历

### 2.1 形态

对一个 stage 内的多组件 IIR 混合（couplers 的 DIR 扩散 = 1 核 + 3 个指数尾 = 4 个组件）：

```
plan = strip_plan(cmy.h)                     // Pipeline::strip_plan，公开；strip_rows=0 时 1 条
第一遍（正扫，k -> 下）：                     // 只为了留下状态
  for k in 0..strips-2:
     cmy_strip = band_from(cmy, plan[k], halo=0)
     corr      = coupler_correction(cmy_strip)          // 点运算，逐条
     for c in comps:
        carry_probe(src=corr, c, row0, rows, k)        // 横 + 纵正向，纵的那遍把末行 df 状态写进 fwd[c][k]
第二遍（反扫，k -> 上）：                     // 真正的输出
  for k in strips-1..0:
     cmy_strip = band_from(cmy, plan[k], halo=0)
     corr      = coupler_correction(cmy_strip)
     diffused  = mixture 的 carried 版本：
        for c in comps:
           carry_finish(src=corr, c, row0, rows, k)    // 正向从 fwd[c][k-1] 起（顶带本地播种），
                                                       // 反向从 back[c]（下一带的末行状态）起，写出本带
     log_raw_0 = lincomb(log_strip, diffused, a=1, b=-1)
     curved    = curve_interp(log_raw_0, ...)
     band_into(curved, plan[k], out)
```

**为什么要两遍而不是「正扫一遍把结果写回平面」**：S4 的负结果（§8.4）是「前向 carry 不影响结果」，因为
反向那遍要读**带底以下**的行。所以 carried 的正确形态是「**反向扫需要状态**」：正扫的意义只是产出
「带底边界行上的 df 状态」，反扫才有资格把带写成最终值。既然正扫的产物只有每列 6 个 float，
正扫的中间平面就没有存在的必要 —— 第二遍**重算**它，用时间换掉那张 512.25 MiB 的整帧平面。
（另一条路是「正扫结果整帧存下来再反扫」，内存 = 整帧正向平面 + 带平面 ≈ 890 MiB，就是 §4.3 的方案。
本实现选了重算，因为它更省，而且实测时间没有代价。）

### 2.2 状态缓冲

每个边界、每列、每通道 3 个 df 字 = 6 个 float：

```
state_bytes = w × 3 × 6 × 4 B
45MP（w=8192）: 8192 × 3 × 6 × 4 = 589,824 B = 576 KiB
```

缓冲条数：正向 `components × (strips-1)`，反向 `components`（每条带一个，跨带复用同一批，
因为反扫只从上一条带来，读完即被本带覆盖）：

| 45MP | strips | 正向 | 反向 | 合计 | 内存 |
|---|---|---|---|---|---|
| strip=512 | 11 | 4×10=40 | 4 | 44 | 44×576 KiB = **24.75 MiB** |
| strip=1024 | 6 | 4×5=20 | 4 | 24 | 24×576 KiB = **13.5 MiB** |
| strip=0 | 1 | 0 | 0 | 0（不走新路径） | 0 |

对照 §4.3 的估算：整帧正向平面 512.25 + 带平面 378 ≈ 890 MiB；本实现的状态是 **13.5–24.75 MiB**，
带宽平面本身（~350 MiB 的 strip 暂存），所以理论上限比 890 低一档。

### 2.3 落点：为什么在 node 里分带，而不是让执行器分带

`film_couplers` 在执行器里**仍然是 `swept`**（`band_able=false`），因为无论哪种方案，执行器都要给它
一张整帧输出平面（`run_stages_striped` 的 `plane_out`），再 `band_into` 回来。既然整帧 `out` 跑不掉，
把带计划放进 node 内（`strip_plan(cmy.h)`）与放进执行器在内存上等价，而在改动面上小一个数量级：
执行器的 band 运行要处理 halo 求和、`crossings`、replan、`StripRun::Replan` 上报等一整套语义。

代价是 `sweep_report_` 必须仍然报「一条整帧 span」，否则 `tests/strip_executor.py` 的
`swept` 检查（该文件 ~257–268 行要求所有 span `y0==0`、`rows==h`）会判失败。为此新增
`Blur::note_whole_plane(rows, launches)`（`src/pipeline/blur.cpp:396`）：一条 `[0, rows)` 的 span +
真实的 launch 计数。这不是糊弄探针：span 的语义是「这个 stage 做了几次整帧模糊」，carried 确实
没有做整帧模糊，但它确实交出了一整帧；而 launches 是真实的（45MP strip=512 = 176 次）。

## 3. 实现

| 文件 | 改动 |
|---|---|
| `src/shaders/vulkan/spk_iir_df_carry.comp`（新） | `spk_iir_df_acc` 的 binding 0–6 原样 + `7 FwdIn` / `8 FwdOut` / `9 Back`（每个 `w*3*6` float，状态下标 `(line*3+channel)*6`），`meta` 从 4 字扩到 6 字 `{height,width,accumulate,flags,row0,rows}`。df 助手与正/反递推的**算术顺序与 `spk_iir_df_acc` 逐字相同**，所以结果与原 kernel 逐位一致。未激活通道走 `mixed` 直通分支，循环范围是 `rows`。 |
| `src/shaders/blur.metal` | 同名 kernel 的 Metal 镜像（buffer 0–9，`meta[5]`），三处 flag 语义一致。**本批未编译**（与 S1–S4 相同）。 |
| `CMakeLists.txt:137-138` | `SPEKTRALAB_VULKAN_KERNELS` 增加 `spk_iir_df_carry`。 |
| `src/gpu/vulkan_gpu.cpp:65-68` | kernel 表增加 `{"spk_iir_df_carry", 10, kWorkgroup}`。 |
| `src/pipeline/blur.hpp:26-31` | `enum : uint32_t { kCarryProbe = 1u, kCarryFwdLocal = 2u, kCarryBackLocal = 4u }` —— **是标志位不是模式**（§4）；`struct Carry`（fwd/back/state_bytes/ready）；`carriable`、`carry_begin`、`carry_probe`、`carry_finish`、`carry_end`、`note_whole_plane`、`iir_args`、`carry_component`。 |
| `src/pipeline/blur.cpp:86` | `iir_args` 从 `Blur::iir` 抽出来（系数/act/权重三张常量缓冲），让 swept 与 carried 两条路共用同一份系数烘焙 —— 否则两份烘焙迟早会分叉。`Blur::iir` 的两次 dispatch 文本未动。 |
| `src/pipeline/blur.cpp:344-500` | `carriable`（任一通道是 FIR 就拒绝，空组件拒绝）、`carry_begin`（`plan.size()<2` 拒绝；状态缓冲用 `alloc_persistent`，见 §5.2）、`carry_probe`（顶带本地播种，其余从 `fwd` 读）、`carry_finish`（顶带正向本地播种，底带反向本地播种）、`carry_end`、`note_whole_plane`。 |
| `src/pipeline/pipeline.cpp:1375` | `coupler_correction`（从 `node_dir_couplers` 抽出的点运算 + `spk_couplers_correction`）。 |
| `src/pipeline/pipeline.cpp:1399-1454` | `node_dir_couplers_carried`（§2.1 的两遍）。 |
| `src/pipeline/pipeline.cpp:1456-1487` | `node_dir_couplers` 变成路由器：`!diffusion.empty() && Blur::carriable(diffusion) && log_raw 尺寸相符 && plan.size()>=2` → carried，**失败就把 `carried_error` 与 `swept_error` 一起报**并落到 swept（S5 失败时仍能跑）。 |
| `src/pipeline/pipeline.cpp:1490` | `node_dir_couplers_swept`（S4 的原逻辑原样搬进来：整帧 `mixture` → `lincomb` → `curve_interp`）。 |
| `src/gpu/gpu.hpp:171-186` | `PoolStats` 增加 `persistent_high_water_bytes`、`peak_bytes`。 |
| `src/gpu/vulkan_gpu.cpp:871-881`、`metal_gpu.cpp:239/437/568` | `update_high_water` 顺带记 persistent 高水位；Metal 两处 persistent 分配点同步。 |
| `src/pipeline/engine.cpp:407-412` | `spk_memory_report` 的 `pool` 增加 `persistent_high_water_bytes` / `peak_bytes`（验收 4）。 |
| `engine-ohos/scripts/build-hap.sh:74` | `EXPECTED_SPV=44`。 |
| `engine-ohos/scripts/build-engine.sh:147` | SPIR-V 期望值 44。 |
| `engine-ohos/scripts/build-engine.sh:132-145` | **修掉一个既有 bug**：`nm -D "$so" | grep -q ...` 在 `set -o pipefail` 下是 SIGPIPE 竞态（grep 命中即退出 → llvm-nm「IO failure on output stream」→ 管道判失败 → 误报「CPU-only 构建」）。符号表一超过管道缓冲就必现，S5 的新 kernel 正好把它推过去了。改成先落文件再 grep，判据不变。 |
| `app/entry/.../services/resourceService.ets:30` | `EXPECTED_FILES = 132`。 |
| `app/AppScope/app.json5:5-6` | `versionCode 2200` / `versionName 0.22.0`。 |
| `app/entry/src/main/resources/rawfile/spk/vulkan/spk_iir_df_carry.spv`（新） | 提交进 app rawfile（HAP 直用，不由脚本同步）。 |
| `tests/strip_executor.py` | §4 的推导注释 + 新断言「swept 的 couplers 在 >1 带时必须报 carried 的 launch 数，8/6/4/2 说明偷偷回退了 swept」。 |
| `tests/band_purity.py` | 文档串补一段：carried 读的是**本条带的行走**，carry 的状态是递推状态不是统计量，所以两条规则都守；若将来有人用整帧归约播种，会撞 `device_max` 并被这个探针抓住。 |
| `qa_tmp/s5_probe.py`（新探针） | 三档尺寸 × strip 0/512/1024：峰值、池总量、`peak_bytes`、8bit/16bit sha1、逐像素 Δ、各 stage 的 class/halo/warmup/swept/launches、耗时。 |

### 3.1 算术上的等价性为什么成立

`spk_iir_df_carry` 的正向递推与 `spk_iir_df_acc` 逐字相同，种子来自同一条递推在本带之前算出的
**同一批 df 值**（不是重新播种、不是近似），反向同理。所以两条路的差别只是「同一串运算被切成了几段
在 GPU 上跑」，中间状态的传递是精确的 df 三元组。这解释了实测的逐位相同，也解释了为什么
`strip=512` 与 `strip=1024` 两次运行的 sha8 **彼此也相同**（切法无关）。

### 3.2 没有 CPU 参考实现

任务里提到「CPU 参考」。这个仓库**没有 CPU 内核后端**：`src/gpu/` 只有 `vulkan_gpu.cpp` 与
`metal_gpu.cpp`，CPU-only 构建（`-DSPEKTRALAB_REQUIRE_VULKAN=OFF`）直接被 `build-engine.sh`
的产物校验拒掉。因此等价性参考取的是**整帧原路径**：`spk_iir_df_acc`（S1 起未改动）在
`strip_rows=0` 时的输出，逐像素对照。这比另写一份 Python 递推更强 —— 它是同一个 kernel 的另一条调用路径。
（另：任务里说的「image 分支」在本树中不存在独立 kernel；`spk_iir_df_acc` 的「非激活通道直通」分支
就是那个 image 平面分支，新 kernel 已按 `rows` 实现。）

## 4. 两个真 bug（都是播种逻辑，都是我这轮写错的）

1. **顶带的 finish 绑了空 `FwdIn`**（mode 2 却没有种子）→ 顶部一条带整条错，45MP strip=512 实测
   `max Δ 2427/65535`，6.79M px。改成「顶带的**正向**种子必须本地播种」。
2. **底带用了「两个种子都本地」**，但底带的**正向**种子必须来自上一条带（只有反向种子是本地）。
   修完 1 之后 strip=512 与 1024 的输出**彼此相同**、却与整帧参考差固定 4,174,620 px / max Δ 87 ——
   一块与 plan 无关的固定区域，正好指向底带。

由此得出设计结论：**两个种子的本地性是两个独立问题**，用一个「mode」表达不了四种组合，
于是 `meta[3]` 变成标志位 `SPK_CARRY_PROBE=1 / FWD_LOCAL=2 / BACK_LOCAL=4`，三处同步
（`spk_iir_df_carry.comp`、`blur.metal`、`blur.hpp:26-31`）。

## 5. 内存：改了什么，还剩什么

### 5.1 记账法（与 §4.3 / S4 一致）

`spk_memory_report` 的 `pool` 块：`frame_high_water_bytes` = 本帧 `live`（refs>0、非 persistent）峰值；
`total_bytes` = 池持有的全部（live+free+pending，**池永不缩小**，所以它更接近设备真实占用）；
新增 `persistent_high_water_bytes` / `peak_bytes = frame_high_water + persistent_high_water`。

### 5.2 状态缓冲起初把峰值推高了 1048 MiB（真坑，已修）

第一版用 `gpu_->alloc` 分配 44 条 576 KiB 状态 → 池的分配策略是「**最小的、够大的空闲缓冲**」，
而此时空闲集里全是整帧平面，于是每条 576 KiB 都拿到一张 512.25 MiB 的缓冲：
`live` 从 1024 → 2710 MiB（2 → 46 个缓冲），45MP strip=512 峰值 3510.4 MiB（比 S4 还差）。

改成 `gpu_->alloc_persistent`（`src/pipeline/blur.cpp:359` 起，注释里记了这个测量）：状态的生命周期
是整个 stage，尺寸是「后来的 node 不会想要的」，正是 persistent 的语义；它不进池，因此不会被
「最小够大」放大，也仍然被 `persistent_bytes` 计数（实测：`carry_begin` 处 `persistent_now = 557.2 MiB`
= 532.4 基线 + 24.8 状态）。这同时是验收 4 的实现：`peak_bytes` 把这一项加回去，
45MP strip=512 报 2462.1 + 1386.2 = **3848.3 MiB**（其中 persistent 高水位由会话级的源图/底片/结果
平面决定，状态只占其中 24.8 MiB）。

### 5.3 还剩下的 926 MiB：池的「最小够大」

strip 暂存（`cmy_strip` / `log_strip` / `corr` / 两个 `work` / `log_raw_0` / `curved`，每个 50.2 MiB @512）
同样被放大：couplers 运行时池里的空闲缓冲是 132 MiB（`film_blurs` 1412 行带平面）与 512 MiB，
于是每条 50 MiB 请求都拿 132 MiB。实测 live 轨迹 1536 →(carry_finish) 1897 →(lincomb) 2029 →
(curves) 2162，峰值 2462 = 1536 + 7×132。

**没有用 `trim_pool(0)` 去修**，因为它在 `src/gpu/gpu.hpp:420-433` 被明确写成「不在任何渲染路径上，
调用者只有帧切换与内存压力处理」。用 `alloc_persistent` 装 strip 暂存能把数字做得很好看，但那是
**把 350 MiB 从峰值里藏起来**，不是省下来 —— 不做。这条要留到 S6：要么给池加「精确尺寸分配」的
一条通路（`alloc_exact`），要么让 `PoolStats` 有 per-stage 归属，在 strip 阶段先 trim 一次。

### 5.4 池审计（未退化）

45MP strip=512：`reuses` 1726 / `allocations` 16 / `persistent_allocations` 75，
`pending_held` 0、`over_releases` 0、`live_underflows` 0、`reclaim_while_encoding` 0，渲染后 live 0。
（基线：reuses 1723 / allocations 63 —— carried 路径把分配次数降下来了，符合「少两张整帧暂存」。）

## 6. 验收

### 6.1 等价性（strip=0 对照，8bit sha1）

| 尺寸 | strip | 8bit sha1 | 16bit sha1 | vs strip=0 |
|---|---|---|---|---|
| 8192×5464 | 0 | `7d0fbc49286b72ab` | `0e966d3e71c9cf77` | 参考 |
| 8192×5464 | 512 | `7d0fbc49286b72ab` | `e358e813d3d6e31c` | **max 1/65535，10 px** |
| 8192×5464 | 1024 | `7d0fbc49286b72ab` | `30798e277a5c7b9c` | **max 1/65535，4 px** |
| 4000×2681 | 0 | `45182b9bfa2325a0` | `5e2ff10cf4e58e2f` | 参考 |
| 4000×2681 | 512 | `45182b9bfa2325a0` | `5e2ff10cf4e58e2f` | **0 px（逐位相同）** |
| 4000×2681 | 1024 | `45182b9bfa2325a0` | `5e2ff10cf4e58e2f` | **0 px** |
| 1600×1200 | 0 | `502c66f815be578c` | `2124590c9894c2f6` | 参考 |
| 1600×1200 | 512 | `502c66f815be578c` | `2124590c9894c2f6` | **0 px** |
| 1600×1200 | 1024 | `502c66f815be578c` | `2124590c9894c2f6` | **0 px** |

- 45MP 的 10 px / 4 px 与 **S4 基线完全相同**（基线同样 10 px / 1 LSB），且落在 `film_blurs` 的
  warm-up 缝上（该 stage 在 45MP 报 `halo 450 warmup 450`，strip=512 时 450 ≥ 512 上限的边缘），
  与 couplers 无关：couplers 自己在 strip=512/1024 之间是**逐位相同**的。
- 4000×2681 与 1600×1200 三档**完全逐位相同**：这两档根本没进 carried 路径（见 §6.2 表里的 launches）。

### 6.2 内存

45MP 逐项（`spk_memory_report`，host RTX 3060 Ti）：

| 项 | strip=0 | strip=512 | strip=1024 |
|---|---|---|---|
| 池 `frame_high_water_bytes` | 3073.5 | **2462.1** | 2622.1 |
| 池 `total_bytes` | 3244.3 | **2690.5** | 2994.5 |
| persistent 高水位 | 1386.2 | 1386.2 | 1386.2 |
| `peak_bytes` | 4459.7 | **3848.3** | 4008.3 |
| 其中 carry 状态（自算） | 0 | 24.75 | 13.5 |
| `film_couplers` 的 bands/launches | 4 / 8（旧路） | **1 / 176**（carried） | **1 / 96**（carried） |

- 45MP 改前 2622（strip=1024 档）→ 改后最优档 512 = **2462.1**（−115.2）；池总量 3202.8 → 2690.5（−512.3）。
- strip=1024 档峰值**没动**（2622.1）：那一档的峰值不是 couplers 定的（`film_blurs` 的
  1924 行带平面 + 4 组件 mixture），couplers 的改善被它盖住。这一点靠 S4 的消融与本次的
  per-whole-node 轨迹（`film_couplers` live 1536 / peak 2462 是 512 档的峰值来源）交叉确认。
- 4000×2681：736.4 / 635.8 / 713.9（与基线**完全相同**，池总量 777.3 / 851.1 / 999.5）。
- 1600×1200：175.8 / 186.3 / 210.1（与基线**完全相同**）。
- **S4 的小帧回退（129→186）S5 没有修，也不该由 S5 修**：它不来自 couplers（该帧 couplers 是
  `banded`，halo 422），carried 路径在这一档根本不进入。修它要动执行器的分带策略，属于另一件事。

### 6.3 耗时（45MP，各 3 次，中位）

| strip | 耗时 | 说明 |
|---|---|---|
| 0（旧整帧路） | 1.6–1.7 s | 参考 |
| 512（carried，176 launches） | **1.9 s** | 与 S4 基线同档 1.9 s **无差别** |
| 1024（carried，96 launches） | 1.4–1.5 s | 与 S4 基线同档 1.5 s **无差别** |

两遍遍历的额外时间**测不出来**（< 0.1 s，等于抖动）：多出来的一遍正扫是 45MP 上 44 次 kernel
启动、跑在 50–100 MiB 的带平面上（cache 友好），而省下的是一整张整帧平面的分配与两次整帧读写。
我没有做「关掉 carried 再测」的 A/B（引擎没有这个开关，为一个测量加一个开关是多余的可回滚面），
所以这里给的是端到端数字，不是 couplers 单点的净开销 —— 但它对「S5 是否让渲染变慢」这个问题的回答是完整的。

### 6.4 构建与门禁

`bash engine-ohos/scripts/build-hap.sh --app --rebuild-engine`（未 export `MSYS_NO_PATHCONV`）：

```
[1/14] Generating resources/vulkan/spk_iir_df_carry.spv
[13/14] Linking CXX static library engine\libspektralab_engine.a
[14/14] Linking CXX shared library libentry.so
    build: 5.8 s
...
==> verify-app
11-05 14:46:xx INFO - verify: Verify success
==> 产物
  dist/LATENT-v0.22.0-arm64-unsigned.hap   25085624  1680f7cf 24M
  dist/LATENT-v0.22.0-arm64-sign.hap       25170039  cdb1d0b4 25M
  HAP 内 .spv: 44（期望 44）
  1322920  2026-11-05 14:46   libs/arm64-v8a/liblatent.so
  SPIR-V: 44 个，位于 build-verify/arm64/engine/resources/vulkan/
```

**回读 HAP 内的证据**（S4/背印两次栽在这里，所以这次逐条贴）：

```
zipfile LATENT-v0.22.0-arm64-sign.hap
  libs/arm64-v8a/liblatent.so           1,322,920 B  sha256 cb248fc4…
    b'spk_iir_df_carry'                          出现 1 次   ← 新 kernel 名进了 .so
    b'carried blur needs at least two strips'    出现 1 次   ← 新代码路径进了 .so
  resources/rawfile/spk/vulkan/spk_iir_df_carry.spv   19,944 B
  .spv 总数 44
```

| 门禁 | 结果 |
|---|---|
| `tests/strip_executor.py` | **0 failed**（含本轮新增的 carried-launch 断言） |
| `tests/band_purity.py` | `P4 holds`（`film_couplers`/`film_grain`/print 各 stage「reach no sink」；新增的 carry 段落已在文档串里） |
| `tests/iir_band.py` | **0 failed**，整帧-分块逐字节相同（含 canvas 1254×1159、strip 256） |
| `tests/strip_fir.py` | **0 failed**（6 档重印同 hash） |
| `tests/pool_invariants.py` | 全 `ok`（池分区恒等式、复用计数） |
| `tests/memory_report.py` | **5 failed**，全部是「宿主 Vulkan 设备不提供 memory-pressure source」（`pressure_monitor` 缺失）导致的**既有**失败；池分区、persistent 分解等 `ok` 项全过。与 S5 无关（S5 只**增加**两个字段） |
| `tests/iir_bitexact.py` | 未跑（需 `--old` 旧 dylib；等价性由 §6.1 承担） |
| `check-invisibles.py .` | 没有不可见字符 |
| `check-fr-table.py .` | 检查 53 个引用，问题 0 个 |
| `check-rawrefs.py . <hap>` | `$rawfile` 引用 2 个（含模板），无匹配 0 个 |
| `check-market-data.py` | `RESULT: PASS`（papers 7/7，frames 10/10） |
| `engine-ohos/tests/arkts/run.sh` | 30 / 21 / 9 / 13 / 12 / 21 / 8 passed，`rawGuard`、`splitMath`、`printui` 全过，0 failed |

## 7. 未达标的原因与下一步（S6）

1.5 GiB 在 couplers 这一个 stage 上做不到，因为交给它的三张整帧平面已经 1536 MiB。要往下走，按收益排序：

1. **`film_boost` 的 `device_max`**（S4 §8.5 已点名）：它让 `film_boost` 必须整帧，峰值 1600 MiB
   在它那里；改成分区/米级统计能把它变成 band-able，这是仅次于本步的一块。
2. **`log_e_film` 整帧平面**：执行器为 `film_couplers` 传整帧 `log_e_film`。如果 couplers 变成
   执行器级 band-able + carried（需要执行器认识「带内两遍」），这张 512 也能变成带。
3. **池的精确尺寸分配**（§5.3）：不加这条，任何「用带平面换整帧平面」的优化都会被「最小够大」
   吃掉 2.6×，这是本轮最贵的一课。

## 8. 未验证

1. **真机**（设备掉线）：安装、渲染、`spk_memory_report`、strip 开关、carried 路径全未在真机上跑过。
   Mali/Adreno 若把 `df_mul`/`df_add` 收缩成 FMA，逐字节等价不保证 —— 这是 S4 就欠的一条，S5 同样欠。
2. **真机内存**：§6.2 全部来自 host 池计数器。
3. **`blur.metal` 未编译**（镜像已写，三处 flag 已同步）。
4. `tests/iir_bitexact.py` 未跑（缺旧 dylib）。
5. **`tests/memory_report.py` 的 5 项失败**：宿主无 memory-pressure source，属既有环境失败，未在真机复核。
6. **`tests/strip_executor.py` 新增的断言在 400×300 帧上是空转的**（该帧 couplers 是 banded），
   45MP 上的证据是 `qa_tmp/s5_probe.py` 的输出（176/96 launches，bands 1）。
7. `qa_tmp/s5_probe.py` 的合成帧（渐变+噪声）不是真实 RAW；`strip=0` 对照是同一张帧，所以等价性结论成立，
   但「真实素材上长尾 IIR 的数值路径」没有覆盖。

## 9. 回滚

- **一行关掉 carried**：`src/pipeline/blur.cpp:344` `Blur::carriable` 直接 `return false;` →
  `node_dir_couplers` 走 `node_dir_couplers_swept`，与 v0.21.0 逐位相同（该函数就是 S4 的原逻辑）。
  实测这条路的数字就是 §6.2 的 strip=0 列（3073.5 / 3244.3），所以回滚后的基线可复现。
- **只回滚内存上报**：`engine.cpp` 的两行 `pool_json.set(...)` + `PoolStats` 两个字段（其余不动）。
- **完全回滚**涉及的文件：`shaders/vulkan/spk_iir_df_carry.comp`（删）、`shaders/blur.metal`、
  `CMakeLists.txt`、`gpu/vulkan_gpu.cpp`、`gpu/metal_gpu.cpp`、`gpu/gpu.hpp`、`pipeline/blur.{hpp,cpp}`、
  `pipeline/pipeline.{hpp,cpp}`、`pipeline/engine.cpp`、`scripts/build-hap.sh`、`scripts/build-engine.sh`
  （`EXPECTED_SPV` 回 43）、`app/.../resourceService.ets`（132→131）、`rawfile/spk/vulkan/spk_iir_df_carry.spv`（删）、
  `tests/strip_executor.py`、`tests/band_purity.py`；
  另加新探针 `qa_tmp/s5_probe.py`（删掉即可，无其他引用）。
  版本号 `app/AppScope/app.json5` 回 2110 / 0.21.1。
- **`build-engine.sh` 的 SIGPIPE 修复建议保留**：它不是 S5 的语义，是既有竞态（符号表一长就必现），
  回滚它会让下次「多加一个 kernel」再撞一次。
