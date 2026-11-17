# v0.24.0 — M7 S7: `log_e_film` 带宽化评估 + 池 idle trim

版本：`2400` / `0.24.0`（`app/AppScope/app.json5`）。前序：`qa_tmp/report-v0230.md`（S6）、`qa_tmp/report-m7-plan.md`。

**结论先说**：

1. **任务 A（`log_e_film` 带化）——不做**。不是「halo 太贵所以不划算」这一个理由，而是**结构性的**：`run_stages_striped` 的输出平面（`plane_out.cur` / `plane_out.log_e_film`）是**按整帧 `frame_h` 分配**的，带化只能缩小*输入*带，删不掉那张本想删掉的 512 MiB 平面。实测/推算：按派生 halo 带化后高水位 **3792.8 MiB（+1726 MiB，1.84× 变差）**，按加权混合的经验 k=608 也仍 **2522.4 MiB（+456 MiB 变差）**，代价是那一段的 kernel 发射数 ×3.4~×11.75。
2. **任务 B（池 idle trim）——做了**。`spk_session_release` 释放最后一个 session 之后调 `trim_pool(0)`。45MP strip 512：`total_bytes` **4311.8 → 0.0 MiB**，`live 0 free 0 buffers 0`；所有 7 个场景的 `frame_high_water` / `peak` / 8bit·16bit sha1 **逐位不变**。
3. **`≤1.5 GiB` 没达到**，而且这条路到不了：1536.75 MiB 是（`chain.cur` + `plane_out.cur` + `plane_out.log_e_film`）三张整帧平面的地板，任一都能被带化之前，1.5 GiB 都是算术上不可达的。

---

## 1. halo 标定表（45MP 派生 σ；实测见 §1.3）

### 1.1 σ 从哪来

`engine-ohos/upstream/engine/src/pipeline/pipeline.cpp` 的 `dir_coupler_diffusion()`：核心项 σ = `diffusion_size_um / pitch`（= 20/4.2725 = 4.68 px，权重 `1 - wt`），尾部是 `Blur::exponential_components(tail_px, wt)`，σ 比 0.5360 / 1.5236 / 2.7684，幅度 0.1633 / 0.6496 / 0.1870。45MP 的 pitch = 35000/8192 = 4.2725 µm（`tail_px = 200/4.2725 = 46.81`），于是 σ = **4.68 / 25.09 / 71.32 / 129.59 px**。

`film_couplers` 的 halo 由 `Pipeline::film_couplers_demand` → `Blur::demand(dir_coupler_diffusion())` 给出，而 `Blur::demand` 对 IIR 分量的规则是（`blur.cpp:179-199`）：

```cpp
const size_t warm = iir_warmup(sigma);
if (warm >= kIirWarmupCap) { carried = true; continue; }   // 超出上限 -> 整个 stage 只能 swept
halo = std::max<uint32_t>(halo, warm);
```

`kIirWarmupCap = 512`（`blur.hpp`）。也就是说：**σ 一大，`demand` 不是「给一个很大的 halo」，而是「标记 carried、要求整帧扫」**。这是参数本身的用途（`blur.hpp` 原文意思：带宽 `B` 行要复制 `2W` 行上下文，工作量 ×`(B+2W)/B`，在 512 行条带下限、`W=512` 时就是 3×，「past it warming stops being a trade and becomes a slower way to sweep」）。

### 1.2 标定方法（新探针）

新增 `engine-ohos/upstream/engine/tests/gpu_vulkan_halo.cpp`（`CMakeLists.txt:281` 的 `foreach(probe ...)` 列表里加了 `halo`）。

思路：**带就是裁剪**。IIR 的前向扫描从缓冲区第 0 行播种、后向从最后一行播种，所以把整帧裁到 `[r0-k, r0+B+k)` 交给 kernel，**就是**一个"吞了 k 行上下文"的带——比在 CPU 上复刻递推更可信，因为它测的是产品代码里真正跑的那套 kernel。内容用确定性宽带哈希噪声（`[0.2,0.8]`，逐像素 xxhash 式混合）：`strip_fir.py` 的 ramp 测试早就教过一次——斜坡会掩盖尾部。平面 64×8192，被测量的带 B=512 取在 r0=3840，两端各有 ≥3840 行上下文，避免边界比真实情况宽松。

对每个 σ 按几何步长扫 k（0..256 步 8，288..768 步 32，832..1536 步 64，1600..3072 步 128），报出第一个满足 1e-6 / 半个 16-bit code / 半个 8-bit code 的 k，并单独报 `Blur::iir_warmup(σ)` 那个 k 的误差。

```
./build/host-tests/spk_vulkan_halo.exe build/host-tests/resources
```

（探针必须传 `resources` 目录：`build/host-tests/resources` 是 CMake 的拷贝目标，源树 `resources/vulkan` 里没有 `.spv`。`build/host-gpu` 的 cache 里 `BUILD_TESTING:UNINITIALIZED=OFF`，所以另开 `engine-ohos/build/host-tests`，把 host-gpu 的 14 条非 INTERNAL cache 项重放一遍再加 `-DBUILD_TESTING=ON -DSPEKTRALAB_BUILD_TEST_DLL=ON`。）

### 1.3 结果

| σ (px) | `iir_warmup` 返回 | k@1e-6 | k@½16bit | k@½8bit | err@warmup | err@k=0 | k/帧高 | 带行数@B=512 | 冗余 @512 | @1024 |
|---|---|---|---|---|---|---|---|---|---|---|
| 4.68 | 61 | 40 | 32 | 16 | 2.98e-08 | 3.88e-02 | 0.7% | 592 (11%) | 15.6% | 7.8% |
| 25.09 | 346 | 192 | 160 | 40 | 5.96e-08 | 3.88e-02 | 3.5% | 896 (16%) | 75% | 37.5% |
| 71.32 | **512 (封顶)** | 608 | 480 | 136 | 2.65e-06 | 3.88e-02 | 11.1% | 1728 (32%) | 238% | 119% |
| 129.59 | **512 (封顶)** | 1088 | 768 | 240 | 5.78e-04 | 7.99e-02 | 19.9% | 2688 (49%) | 425% | 213% |
| 混合（加权） | 346 | **608** | 288 | 32 | 6.50e-06 | 3.84e-02 | 11.1% | 1728 | 238% | 119% |

混合行的 `demand` 实测返回 `carried 1 halo 346 warmup 346`——即**引擎当前根本不会给 couplers 任何 halo**，因为它认为这个 stage 必须整帧扫。

### 1.4 结论与理由

三条，按分量：

1. **派生 halo 远超 1/4 帧高，且它在代码里不是一个数字而是一个"拒绝"。** 尾部 σ = 129.59 px 的衰减长度按模块自己记载的量级（约 14.5 行/σ px）是 ~2000 行，`iir_warmup` 封顶在 512 后直接返回 512，`demand` 于是置 `carried=1`。要带化，必须把 `kIirWarmupCap` 抬高到 ≥2302——**那正好是 `blur.hpp` 里那段注释存在的目的所否定的**（"past it warming stops being a trade and becomes a slower way to sweep"，在 512 行条带、W=2302 时是 10×）。用经验值 608 代替派生值，等于把 `demand` 的推导换成实测常数，验收里"不许放宽断言"不许这种改法。
2. **就算按最宽松的实测 k=608，也仍不划算**：见 §2 的账——省下的不是 512 MiB，因为那张 512 MiB 的平面根本不归带化管。
3. **冗余占比在 strip=1024 上也难看**：混合 k=608 时 119%（带宽 512+2·(450+608) 相对 1024 行），strip=512 时 238%。

所以 **不做带化**，只做任务 B。这是任务书里写明的合格交付路径。

## 2. 45MP 高水位：为什么带化反而更差（任务 A 的定量部分）

`pipeline.cpp:2464-2505`（banded run 的每个 span）：

```cpp
const uint32_t frame_h = chain.cur.h;
Chain plane_out;
plane_out.cur.h = frame_h;
plane_out.cur.buf = gpu_->alloc(plane_out.cur.bytes(), error);      // 整帧！
plane_out.log_e_film.h = frame_h;
plane_out.log_e_film.buf = gpu_->alloc(plane_out.log_e_film.bytes(), error); // 整帧！
...
band_into(cur.cur, read, plane_out.cur, error);          // 只写带的那些行
band_into(cur.log_e_film, read, plane_out.log_e_film, error);
```

带内小平面只有 `band_in.cur` / `band_in.log_e_film`。另外这一段 run 的 halo 是**逐 stage 累加**的：

```cpp
while (j < count && band_able[j]) { halo += halos[j]; warmup += warmups[j]; ++j; }
```

所以能到 `film_couplers` 的带，必然也背着 `film_blurs` 的 450 行。

**先验证模型**（这一步很重要，不然下面的推算是没有根的）：v0.23.0 的 2066.3 MiB

```
3 张整帧平面  chain.cur 512.25 + plane_out.cur 512.25 + plane_out.log_e_film 512.25 = 1536.75
4 张带平面    band_in.cur / band_in.log_e_film / mixture acc / mixture next
             每张 (512 + 2*450)/5464 * 512.25 = 132.4 MiB  → 529.6
合计 2066.35 MiB  （实测 2066.3，差 0.1）
```

模型对得上，才敢用它算"如果带化"：

| 方案 | 整帧平面 | 带行数 | 带平面 ×4 | 合计 | 相对 2066.3 |
|---|---|---|---|---|---|
| v0.23.0（couplers swept） | 1536.75 | 1412 | 529.6 | **2066.3** | — |
| 带化，派生 halo 2302 | 1536.75 | 512+2·2752 = **6016** | 2256.0 | **3792.8** | **+1726.5（1.84×）** |
| 带化，实测 k 608（混合） | 1536.75 | 2628 | 985.6 | **2522.4** | **+456.1** |

带化**省不掉**那 512 MiB：`plane_out.log_e_film` 无论带不带都是 `frame_h` 高。它唯一的效果是把 4 张带平面撑大。要真正省下它，得让 `run_stages_striped` 的输出平面也能按带分配（并让下游整帧 stage 消费带输出），那是另一个量级的改动，不在 S7 的切面内，也不该在 S7 里顺手做。

**验收项 2**：45MP `frame_high_water` / `peak`

| strip | 改前（v0.23.0 = 本版 trim-off 复现值） | 改后（v0.24.0） |
|---|---|---|
| 512 | 2066.3 / 3452.4 MiB | **2066.3 / 3452.4 MiB（不变）** |
| 1024 | 2258.3 / 3644.4 MiB | **2258.3 / 3644.4 MiB（不变）** |
| 0（整帧） | 3073.5 / 4459.7 MiB | 3073.5 / 4459.7 MiB（不变） |

`≤1.5 GiB` **未达到**：地板 1536.75 MiB 是三张整帧平面，带化删不掉其中任何一张（§2）。任务 B 改的是"批次结束后归还"，不是峰值。

## 3. 等价性（8bit / 16bit sha1，改前 vs 改后）

| 场景 | 8bit sha1（v0.23.0 = v0.24.0） | 16bit sha1（v0.23.0 = v0.24.0） |
|---|---|---|
| 8192×5464 strip 0 | `7d0fbc49286b72ab` | `0e966d3e71c9cf77` |
| 8192×5464 strip 512 | `7d0fbc49286b72ab` | `e358e813d3d6e31c` |
| 8192×5464 strip 1024 | `7d0fbc49286b72ab` | `30798e277a5c7b9c` |
| 4000×2681 strip 0 | `45182b9bfa2325a0` | `5e2ff10cf4e58e2f` |
| 4000×2681 strip 512 | `45182b9bfa2325a0` | `5e2ff10cf4e58e2f` |
| 1200×800 strip 0 | `ca24e72ea12da9a0` | `be42fe0a8f9334c9` |
| 1200×800 strip 512 | `ca24e72ea12da9a0` | `be42fe0a8f9334c9` |

**改前与改后逐位相同，7/7 场景、8bit 与 16bit 都是。** 改后的原始输出见 `qa_tmp/_s7_after.log`；改前是 A/B 的 trim-off 那一遍，它复现了 v0.23.0 的每一个 high-water / peak / total，以及它打印出的每个 sha8/sha16，v0.23.0 的 8bit 值另见 `qa_tmp/report-v0230.md` 的表格，逐个对得上。这是预期的：任务 B 只改最后一个 session 释放之后的行为，渲染期一行没动；任务 A 没动代码。

表中几处 16bit 互不相同而 8bit 全等，是 v0.23.0 就有的既有事实（strip 0 与 strip 512 的 16bit 差在条带化的 1 个 code），不是本版引入。

## 4. 任务 B：池 idle trim

### 4.1 原始理由：`trim_pool` 为什么"不属渲染路径"

`gpu.hpp:508-522` 原文（改前）："**Never** a buffer with `refs > 0` ... The two callers are a frame switch (RFC-020 §3.1, `keep_bytes == 0`) and the memory-pressure handler (§3.2: the frame's live high-water for `warn`, everything for `critical`)."

所以它本来就有"不属于渲染路径"的正当理由，只是**没有第三个调用者**。Metal 侧有 idle timer（`maybe_trim_idle` / `idle_trim_seconds` / `idle_trims`），Vulkan 侧没有等价物。真正的实现原因：**一个批次跑完就再也没人开新帧**，`open_frame` 的 frame-switch trim（`engine.cpp:827-852`，条件是 `previous_session_gone || frame_changed`）因此永不再触发，`trim_pool(0)` 在 Vulkan 上一次都不跑，于是这个批次碰过的每个 size class 都留在池里——45MP：2066.3 MiB 的高水位身后躺着 4311.8 MiB 的池。

### 4.2 改动

`engine-ohos/upstream/engine/src/pipeline/engine.cpp:2410` `spk_session_release`：

```cpp
    bool last = false;
    {   // 原有锁块
        ...
        engine->sessions.erase(removed, engine->sessions.end());
        last = engine->sessions.empty();      // 新增：本批次最后一个 session
    }
    delete session;                            // 先删，让它的平面回到 refs == 0
    if (last && engine->gpu) engine->gpu->trim_pool(0);   // v0.24.0：批次结束即 idle trim
```

为什么这三行这么写（每行一个理由，代码里也留了注释）：

- **在 `spk_session_release`，不在渲染中途**：此时最后一个 session 已经 `delete`，没有任何东西能处于渲染中，被释放的平面全都已经 `refs == 0`——正是 `trim_pool` 文档要求的不变量。
- **`last`（`sessions.empty()`）而不是每次 release**：多 session 并存时，别的 session 的平面还在用，"整个池"就不是可回收的判断；`last` 恰好是 `open_frame` 里 `previous_session_gone` 用的同一个判断。
- **锁外调用**：`trim_pool` 自己拿池锁，放在 engine 锁里会嵌套；而 `delete session` 之后没有任何东西需要 engine 锁保护。
- **`keep_bytes = 0`**：这就是"整个池"的意思，和不含 idle 的 `open_frame` frame-switch trim 同一个语义（所以下一次开帧的行为与 v0.23.0 在"关掉 session 再开"时完全一致，没有新增冷启动）。

`gpu.hpp` 的 `trim_pool` 文档同步改为"三个调用者"，并把 v0.24.0 这条写成 §3.1 的 idle 形态（Metal 是定时器，这里是"没有 session 了"这个时刻），数字留在注释里（45MP：4311.8 MiB 池 / 2066.3 MiB 高水位）。

### 4.3 数字（`qa_tmp/_s7_audit.py`，7 个场景）

| 场景 | 改前 total_bytes（session 关闭后） | 改后 | live / free / buffers（改后） |
|---|---|---|---|
| 8192×5464 strip 0 | 3605.3 MiB | **0.0 MiB** | 0 / 0 / 0 |
| 8192×5464 strip 512 | 4311.8 MiB | **0.0 MiB** | 0 / 0 / 0 |
| 8192×5464 strip 1024 | 5607.8 MiB | **0.0 MiB** | 0 / 0 / 0 |
| 4000×2681 strip 0 | 878.7 MiB | **0.0 MiB** | 0 / 0 / 0 |
| 4000×2681 strip 512 | 1508.3 MiB | **0.0 MiB** | 0 / 0 / 0 |
| 1200×800 strip 0 | 87.9 MiB | **0.0 MiB** | 0 / 0 / 0 |
| 1200×800 strip 512 | 213.3 MiB | **0.0 MiB** | 0 / 0 / 0 |

`live == 0` 且 `free == total`（都是 0）——比验收要求的"回落到 `frame_high_water` 量级"更彻底：池被清空，而不是留一层缓存。这正是 `keep_bytes = 0` 的语义，也是 frame-switch trim 在 v0.23.0 里已经做过的事（"关掉再开"时用户本来就要付这个代价），所以不是新增行为。

`frame_high_water` / `peak` / 全部 sha1 见 §2、§3：**一字未变**。

### 4.4 重复开合不退化

同一个 engine 上 1200×800 / strip 256，三轮 open → render → close：三轮 sha8 都是 `7d69e992b9f50698`，开着时池 255.2 MiB，每轮关闭后回到 0.0 MiB（`live 0 free 0 buffers 0`）。没有泄漏，也没有因为 trim 造成的分配抖动。

## 5. 构建与验证

### 5.1 构建

```
$ bash engine-ohos/scripts/build-hap.sh --app --rebuild-engine
> hvigor Finished :latent:default@PackageHap... after 420 ms
> hvigor Finished :latent:default@SignHap... after 1 s 932 ms
> hvigor BUILD SUCCESSFUL in 10 s 855 ms
==> 签名 HAP
==> 使用 hvigor 产物（DevEco 自动签名的 profile）: latent-default-signed.hap
==> verify-app
Digest verify result: true, DigestAlgorithm: SHA-256
verify: Verify success
==> 产物
  dist/LATENT-v0.24.0-arm64-unsigned.hap   25087240  52ec2592  24M
  dist/LATENT-v0.24.0-arm64-sign.hap       25176606  cccb8851  25M
  HAP 内 .spv: 44（期望 44）
  1324536  2026-11-05 15:33   libs/arm64-v8a/liblatent.so
```

### 5.2 HAP 里的 `.so` 确实是本版编的（先堵 S6 的坑）

S6 已经证明 hvigor 会把 strip/copy 判成 up-to-date，让 HAP 里躺着上一次的 `.so`。这次**构建前先删**：

```
rm -rf app/entry/build/default/intermediates/{libs,stripped_native_libs,merged_native_libs}
```

删过之后整条链都是新的（源码改动时间：`engine.cpp` 15:28、`gpu.hpp` 15:31）：

| 环节 | 大小 | 时间 | sha256 |
|---|---|---|---|
| 交叉编译引擎目标 `engine-ohos/build-verify/arm64/engine/CMakeFiles/spektralab_pipeline.dir/src/pipeline/engine.cpp.o` | 544392 | 15:33 | — |
| 未 strip `.../intermediates/cmake/default/obj/arm64-v8a/liblatent.so` | 2810176 | 15:33 | — |
| 同一份 `.../intermediates/libs/default/arm64-v8a/liblatent.so` | 2810176 | 15:33 | — |
| **strip 后 `.../intermediates/stripped_native_libs/default/arm64-v8a/liblatent.so`** | **1324536** | 15:33 | **`a34a210ecfe20cfae17c3eeea59223864ae5f73c09318024b8ccf86232dca0e2`** |
| **HAP 内 `libs/arm64-v8a/liblatent.so`**（解包读取） | **1324536** | **15:33:16** | **`a34a210e…dca0e2`，与上一行逐字节相同** |

对比 v0.23.0 交出去的那份：1,324,504 B / 15:11 / `d4c3b9fc9a7ee68e81a7965b7126b809851a988f2e2084a45851b7dca9650d15`。本版 **+32 B、sha256 不同、时间戳 15:33 晚于全部源码改动**，可以确定 HAP 里不是 15:06/15:11 那份旧 `.so`。

HAP 内 `module.json`（1700 B，sha256 `2f4fcd941bc7353d9253c3a761e5a82c5ebd504b26cfcbc05a03053c0c8067c2`）：`app.bundleName com.latentfilm.app`、`versionCode 2400`、`versionName "0.24.0"`、`minAPIVersion 60100023` / `targetAPIVersion 60101024`；`.spv` 44 个。

### 5.3 检查器与测试

| 项 | 结果 |
|---|---|
| `check-covers.py . <hap>` | covers 胶片 27/27 · 相纸 7/7 · 相框 10；profiles 27/27 有 json |
| `check-fr-table.py` | 检查 53 个引用，问题 **0** 个 |
| `check-invisibles.py .` | 没有不可见字符 |
| `check-market-data.py` | films 27/27、papers 7/7、frames 10/10，`RESULT: PASS` |
| `check-rawrefs.py . <hap>` | 模板命中 27 + 7；`$rawfile` 引用 2 个（含模板），无匹配 **0** 个 |
| `engine-ohos/tests/arkts/run.sh` | printui **21 passed, 0 failed**；paramsContract **8 passed** |
| `tests/pool_invariants.py --dylib <DLL>` | 全 ok，**0 failed**（reuse 1.0000×，`size_class_violations 0`，第二次渲染 0 fresh / 153 reused） |
| `tests/strip_executor.py --dylib <DLL>` | **0 failed** |
| `tests/iir_band.py --dylib <DLL>` | **0 failed**（1600×1200 strip 256：`film_couplers 502/498 (banded)`，max|Δ| 1 / 1 px，8bit 相同；canvas max|Δ| 0） |
| `tests/band_purity.py --self-test` 与全量 | 自检 **0 failed**；全量 `P4 holds: no band-able stage can reach a plane-wide read` |
| `tests/strip_fir.py --dylib <DLL>` | **0 failed**（每 case 6 个高度同一 digest；1200×800/lens 172.1 µm：film_blurs halo 11、film_couplers halo 11、print_scan_finish halo 8） |
| `tests/gpu_vulkan_halo.cpp`（新探针） | §1.3 的表就是它的输出 |
| `qa_tmp/_s7_audit.py` | §2 / §3 / §4.3 的数字就是它的输出（`qa_tmp/_s7_after.log`） |

两个环境项（不是回归）：`band_purity.py` 需要 `PYTHONUTF8=1`，否则 Windows 默认 gbk 读 `pipeline.cpp` 直接 `UnicodeDecodeError: 'gbk' codec can't decode byte 0x94`；探针要传 `build/host-tests/resources` 而不是源树 `resources`（`.spv` 是 CMake 的拷贝目标）。

## 6. 未验证项与最小回滚面

### 6.1 未验证

- **真机**（设备掉线）：`spk_session_release` 的 trim 在 arm64 Vulkan 驱动上没跑过。风险面很小——它释放的全是 `refs == 0` 且早已 `vkDestroyBuffer` 的存量，和 v0.23.0 里 `open_frame` 的 frame-switch trim 做的是同一件事；但「同一件事」是读代码读出来的，不是测出来的。设备回来后要验：一次 45MP 导出后的 `memory_report()` `total_bytes`，以及连续两次导出不崩。
- **真机内存读数**：§2 / §4 的 MiB 全部是 Windows/NVIDIA 主机上的 Vulkan 池账本，不是设备上 `hidumper` / `onMemoryLevel` 的数字。
- **Metal 路径**：`engine.cpp` 是后端无关的，所以这次 trim 在 macOS 上也会在最后一个 session 释放时跑一次；Metal 本来有 idle timer（`idle_trim_seconds` / `idle_trims`），新调用只是让它更早一次、更彻底一次（`keep_bytes = 0`）。本机无法编译/运行 macOS 侧，**这条未验证**；`gpu.hpp` 的改动只是注释。
- `tests/idle_trim.py` 需要设备，未跑；`memory_report.py` 的 5 项失败与 `frame_switch_footprint.py` 与 S6 同因（主机无压力源 / 需要 macOS `footprint`），不是本版回归。
- 任务 A 的结论建立在**主机实测 halo + 从代码读出的平面分配**上；带化本身没有实现，所以「带化后 3792.8 / 2522.4 MiB」是推算（§2 的模型能复现 v0.23.0 的 2066.3 到 0.1 MiB，误差来源已交代）。

### 6.2 最小回滚面

产品代码 **2 处**，加 1 处版本号：

| 文件 | 改动 | 回滚 |
|---|---|---|
| `engine-ohos/upstream/engine/src/pipeline/engine.cpp:2410` `spk_session_release` | `bool last` + `if (last && engine->gpu) engine->gpu->trim_pool(0);` 与注释 | 删掉这 3 行（`last` 与那条 `if`）即回到 v0.23.0 行为，其余一行不用动 |
| `engine-ohos/upstream/engine/src/gpu/gpu.hpp:508-522` | 仅注释（把「两个调用者」改成三个，写清 v0.24.0 这条的语义与数字） | 注释回退，无行为影响 |
| `app/AppScope/app.json5` | `versionCode 2400` / `versionName "0.24.0"` | 改回 2300 / 0.23.0 |

不进产品的辅助件（删掉不影响构建/运行）：`engine-ohos/upstream/engine/tests/gpu_vulkan_halo.cpp`（新探针）、`engine-ohos/upstream/engine/CMakeLists.txt:281` 的 `foreach(probe ... halo)`（一个词）、`qa_tmp/_s7_audit.py`、`qa_tmp/_s7_after.log`、本报告。

**没有**改 `doc/`、`design/`、任何 `.metal`/`.spv`、任何 ArkTS 源码。
