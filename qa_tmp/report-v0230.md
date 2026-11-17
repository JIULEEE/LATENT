# v0.23.0 / M7 S6：池精确尺寸分配 + 放大率量化

根 `D:/12423/Documents/project/SpektraLab-oh`。前置：`qa_tmp/report-v0220.md` §4（池策略把 50 MiB 请求放大成 132 MiB）、§7（S6 路径排序）、`qa_tmp/report-m7-plan.md`。
版本：`app/AppScope/app.json5` versionCode **2300** / versionName **0.23.0**（HAP 内 `module.json` 回读确认）。

---

## 0. 一句话结论

池的复用从「最小够大、无上界」改成「请求自己的尺寸档（1/8 八分档）」后，**45 MP strip=512 的 `frame_high_water` 2462.1 → 2066.3 MiB（−395.8 MiB，−16.1%）**，`peak` 3848.3 → 3452.4 MiB；池的放大率 2.3656 → **1.0000**，最坏单次放大 26.219× → **1.000×**，`size_class_violations` = 0。
**代价（如实写）**：`total_bytes` 2690.5 → 4311.8 MiB。这不是泄漏，是同一个工作集被真正物化了（详见 §6，「未解决项」）。

---

## 1. 匹配规则（步骤 1）

### 1.1 规则

```
size_class_of(n) = (highest_set_bit(n) << 3) | ((n >> max(bit-3, 0)) & 7)
serves(requested, granted) = granted >= requested && size_class_of(granted) == size_class_of(requested)
```

即：每个 2 的幂区间 `[2^b, 2^(b+1))` 切成 **8 个等宽槽**，槽宽 `W = 2^(b-3)`；复用只允许发生在**同一槽**内，且不得小于请求。实现在 `engine-ohos/upstream/engine/src/gpu/gpu.hpp:195-223`（`size_class_bit` / `size_class_of` / `size_class_serves` / `within_amplification_bound`），两个后端各调一次：

- `engine-ohos/upstream/engine/src/gpu/vulkan_gpu.cpp:849`（`allocate` 的选块谓词）
- `engine-ohos/upstream/engine/src/gpu/metal_gpu.cpp:1018`（`take_reusable_locked`）与 `:1075`（`pending_would_serve_locked`，让 16 MB flush 判断与选块同一谓词）

### 1.2 为什么是 1/8

1. **它给出上界，而且是构造性的。** 槽宽 `W = 2^(b-3) ≤ n/8`，槽内最大元素 `< n + W ≤ n·9/8`。所以 `granted ≤ requested × 1.125` 不是观察值，是选的档距推出来的。1/4 档会允许 25%，1/16 档在已经满足上界之后只增加档数、不减少浪费。
2. **它保住了必须匹配的尺寸。** 一条 strip 的 scratch 在两个行数之间差 < 1%，落同一档；而整帧面与带面差 3.4 个八度（512.25 / 50.2 MiB）≈ 11 档，**再也拿不到**——这正是 S5 的病灶（§4：50 MiB 带暂存拿到 132 MiB 的 `film_blurs` 带平面）。
3. **它不改分配尺寸，只改匹配。** 没有把分配向上取整到档边界：512.25 MiB 刚好卡在 512 MiB 分界上方，向上取整到 576 MiB 会给每张整帧面多付 64 MiB，与目标相反（这条写进了 `gpu.hpp:167-193` 的注释，防止后来人「顺手取整」）。

### 1.3 「带暂存走独立小池」没有做——以及为什么

原本的一条候选是给带暂存单开一个池。实测表明**不需要**：档位匹配本身已经把它隔离（50 MiB 与 132 MiB 差 11 档），再加一个池只会多一份生命周期与一份审计口径。用同一份证据说明：改后 45 MP strip=512 的 `reuse_max_taken / reuse_max_taken_for_request` = 512.25/512.25（= 1.000×），而改前是 512.25/19.54（26.219×）。少一个机制，少一处可能不同步的状态。

---

## 2. 放大率统计（步骤 2）

`PoolAudit` 新增三个字段（`engine-ohos/upstream/engine/src/gpu/gpu.hpp:112-121`），由 `spk_memory_report` 的 `pool.audit` 输出（`engine-ohos/upstream/engine/src/pipeline/engine.cpp:434-441`）：

| 字段 | 含义 |
| --- | --- |
| `reuse_amplified` | 交出的比要的多的次数（档内正常现象） |
| `reuse_amplification_bytes` | 多付的字节总和 |
| `reuse_amplification_ratio` | `reuse_bytes_taken / reuse_bytes_requested`，整轮 |
| `size_class_violations` | 破坏 9/8 上界的次数（用 `within_amplification_bound` 独立验算，不复用选块谓词） |

`size_class_violations` 进了 `PoolAudit` 的「必须为零」清单（原三条 → 五条，`gpu.hpp:124-160`）与 `pool_invariants.py` 的 `MUST_STAY_ZERO`：注释不能失败，计数器可以。

### 2.1 前后对比（宿主 Vulkan/DLL，`qa_tmp/_s6_audit.py`）

| 场景 | ratio 前 | ratio 后 | max_taken 前 | max_taken 后 | 最坏请求 |
| --- | --- | --- | --- | --- | --- |
| 45MP strip=512 | **2.3656** | **1.0000** | 512.25 MiB / 19.54 MiB = **26.219×** | 512.25 / 512.25 = **1.000×** | 19.54 MiB |
| 45MP strip=1024 | 1.9914 | 1.0000 | 26.219× | 1.000× | 19.54 MiB |
| 4000×2681 strip=512 | 1.7941 | 1.0000 | 122.73/19.63 = 6.252× | 1.000× | 19.63 MiB |
| 4000×2681 strip=1024 | — | 1.0001 | 6.252× | 1.000× | 1 次 0.3 MiB 档内多付 |
| 45MP strip=0 | — | 1.0000 | 1.000× | 1.000× | — |

改后每一次运行 `size_class_violations` 都是 0，`reuse_amplified` 在 45 MP 三档全是 0。

---

## 3. 验收项 1：45 MP 的 `frame_high_water` / `total_bytes`

改前数字取自 `qa_tmp/_s6_before.json` / `_s6_before.log`（v0.22.0 二进制），改后取自 `qa_tmp/_s6_after.log` / `_s6_after_audit.log`。

| 帧 / strip_rows | high_water 前 | high_water 后 | Δ | peak 前 | peak 后 | total 前 | total 后 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 8192×5464 / **512** | **2462.1** | **2066.3** | **−395.8 (−16.1%)** | 3848.3 | 3452.4 | 2690.5 | 4311.8 |
| 8192×5464 / 1024 | 2622.1 | 2258.3 | −363.8 (−13.9%) | 4008.3 | 3644.4 | 2994.5 | 5607.8 |
| 8192×5464 / 0 | 3073.5 | 3073.5 | 0（不分带，不经过带暂存） | 4459.7 | 4459.7 | 3244.3 | 3605.3 |
| 4000×2681 / 512 | 635.8 | 613.6 | −22.2 (−3.5%) | 983.3 | 961.2 | 851.1 | 1508.3 |
| 4000×2681 / 1024 | 713.9 | 644.7 | −69.2 (−9.7%) | 1061.4 | 992.2 | 999.5 | 2078.6 |
| 4000×2681 / 0 | 736.4 | 736.4 | 0 | 1083.9 | 1083.9 | 777.3 | 878.7 |

**关于 2066.3 的分解**：`frame_high_water` 现在 = 1536（`cmy` + `log_e_film` + `out` 三张整帧面）+ 530.3 MiB 带面/带暂存。530 MiB ÷ 50 MiB ≈ 10.6 份——即目标里的「1536 + 若干 × 50」这一量级，而 S5 是 1536 + 926（七个 132 MiB）。
剩下的 530 里已经没有「50 MiB 拿到 132 MiB」：最坏单次 hand-out 就是 1.000×。

---

## 4. 等价性不回归（验收项 3）

`qa_tmp/s5_probe.py`，8bit sha1（前 16 位）+ 16bit 差直方图，改前/改后逐项相同：

| 场景 | 8bit sha1 前 | 8bit sha1 后 | 16bit sha16 前 | 后 | 与 strip=0 的差 |
| --- | --- | --- | --- | --- | --- |
| 45MP strip=0 | 7d0fbc49286b72ab | **7d0fbc49286b72ab** | 0e966d3e71c9cf77 | **0e966d3e71c9cf77** | — |
| 45MP strip=512 | 7d0fbc49286b72ab | **7d0fbc49286b72ab** | e358e813d3d6e31c | **e358e813d3d6e31c** | max 1/65535 over 10 px（前后同） |
| 45MP strip=1024 | 7d0fbc49286b72ab | **7d0fbc49286b72ab** | 30798e277a5c7b9c | **30798e277a5c7b9c** | max 1/65535 over 4 px（前后同） |
| 4000×2681 strip=0 | 45182b9bfa2325a0 | **45182b9bfa2325a0** | 5e2ff10cf4e58e2f | **5e2ff10cf4e58e2f** | — |
| 4000×2681 strip=512 | 45182b9bfa2325a0 | **45182b9bfa2325a0** | 5e2ff10cf4e58e2f | **5e2ff10cf4e58e2f** | 0 px（前后同） |
| 4000×2681 strip=1024 | 45182b9bfa2325a0 | **45182b9bfa2325a0** | 5e2ff10cf4e58e2f | **5e2ff10cf4e58e2f** | 0 px（前后同） |

像素完全不动，因为改动只在「从空闲集里挑哪一块」，不在任何 kernel、不在任何 halo/warm-up 计划（stage 表逐行与改前一致，见 `_s6_after.log`）。

---

## 5. 单测（验收项 2）

`engine-ohos/upstream/engine/tests/pool_invariants.py`：

- 模块 docstring 第 2 条从「the size policy, pinned as it is（无上界）」改写为「the pool does not multiply a request」，并注明「上一次这里断言的是反面，并说『加上界的提交要先来这里』——这次就是那个提交」。
- `MUST_STAY_ZERO` 加 `size_class_violations`（文档里同步改成 four counters）。
- `question_two` 整段重写：`amplification_ok(requested, taken)` 用**差值形式** `taken - asked <= asked // 8` 判，避开 `requested * 9` 溢出。
- 白名单 `AMPLIFICATION_EXCEPTIONS: tuple = ()` —— **空**，且作为**白名单而不是容差**存在（每条例外要写理由）。注释说明哪些「合法变大」根本不经过池、因此不会出现在这个比例里：`alloc_persistent`（会话源图、缓存负片、渲染的 rgba16 结果）与后端自己的 upload/read staging（按会话内最大传输增长）。

实跑（`python engine-ohos/upstream/engine/tests/pool_invariants.py --dylib .../spektrafilm_engine.dll`，2000×2600）：

```
--- 2. what the pool hands over when the sizes do not match ---
ok    a live-tier render finds buffers of its own sizes in the pool  -- 144 reuses, 9 fresh allocations
ok    and the largest hand-out is within 9/8 of what was asked  -- 59.5 MB taken for 59.5 MB requested, 1.000x
ok    no request takes more than one full-frame plane  -- 59.5 MB taken, one plane is 59.5 MB
ok    and in total the run handed over no more than 9/8 of what it asked for  -- 3,221.7 MB taken for 3,221.7 MB requested, 1.0000x
ok    no hand-out broke the class bound, by the pool's own count  -- size_class_violations 0, amplified hand-outs 2 (0.0 MB of excess, all within 9/8)
ok    the amplification whitelist is empty  -- 0 entries
```

别名/生命周期那两条（1a `live_bytes == 0`、1b 五个必须为零的计数器）与复用发生/不发生（第 3 段）仍全绿：17 个边界全部 `live 0.0 MB`，`1457 reuses / 175 allocations`；「同一 render 再来一次 → `allocations` 0」。**这一条特别重要**：档位匹配没有把复用打断，第二次同尺寸 render 仍然零分配。

---

## 6. 代价与未解决项（诚实段）

### 6.1 `total_bytes` 上升：2690.5 → 4311.8 MiB（45MP strip=512）

改后 `allocations` 16 → 61，运行结束时 59 块 buffer 全部 free、合计 4311.8 MiB。原因不是泄漏，是**工作集被物化了**：

- 改前池里只有 16 块、合计 2690.5 MiB，其中 5 张 512.25 MiB 整帧面占 2561 MiB；带暂存之所以「便宜」，是因为它们**借用了这 5 张整帧面的空闲松弛**——那正是同时把 `frame_high_water` 推高 926 MiB 的同一个机制。
- 改后每个尺寸各留一块（5×512.25 = 2561 MiB 整帧面 + 约 1750 MiB 带面/带暂存），合计 4311.8 MiB。这是这张帧真正同时需要的尺寸集合。

判断：**准入指标（`frame_high_water` / `peak`，决定这一帧能不能放下）下降；常驻集（`total_bytes`，决定两次渲染之间占多少）上升。** 两种口径的取舍不该由实现者自己宣布胜利，所以：

- 帧切换时引擎本来就会 `trim_pool(0)`（`engine-ohos/upstream/engine/src/pipeline/engine.cpp:846-852`），所以换帧尺寸后这 4.3 GB 会还回去；
- 但 Vulkan 后端**没有 idle trim**（metal 有 `idle_keep_bytes()` → `trim_pool(keep)`，`metal_gpu.cpp:835`；Vulkan 的 `take_critical_pressure()` 直接 `return false`，`vulkan_gpu.cpp:681`）。本机 `spk_memory_report` 的 `pressure.monitor` 也是 `false`。所以「渲染完就还」这条在 Vulkan 上现在只有帧切换这一个触发点。
- **留给 S7 的具体项**：给 Vulkan 补一条与 metal 对称的「空闲 X 秒 → trim 到帧高水位」；或给空闲集加每档上限。这属于 trim 语义，本次明确不碰（任务约束：`trim_pool` 不进渲染路径）。

回滚面见 §9——这两件事互不耦合。

### 6.2 步骤 3（可选）：`log_e_film` 带化——**只写设计，不改代码**

评估结论：风险超过「两小时内自证等价」，按任务允许的方式留给 S7。

**现状（`engine-ohos/upstream/engine/src/pipeline/pipeline.cpp:2438-2505`）**：一个 run 的 strip 循环结束时，除了 `cur` 还要把 `log_e_film` **整帧组装**到一张全高平面（`:2495-2501`），因为 `film_couplers` 要同时读 `cmy` 与 `log_e_film` 两张平面（`:2487` 的 `node_dir_couplers(in.cur, in.log_e_film, ...)`）。这就是 1536 MiB 地板里的第二张 512.25 MiB。

**算术上的奖品**：45 MP strip=512 现在是 2066.3 = 512.25(`cmy`) + 512.25(`log_e_film`) + 512.25(`out`) + 530.3(带)。`2066.3 − 512.25 = 1554.0`——正好落在「1536 + 18」上。**也就是说 §3 的目标只有靠这一步才能完全达到，S6 的池策略只能吃到 2066。**

**为什么它 > 5 处、且不能在两小时内自证等价**：
1. `film_couplers` 现在是 `swept`（`_s6_after.log` 的 stage 表：`halo 0 warmup 0 bands 1 launches 176`，走 `blur_.set_sweep_report` 那条整帧分支），要消费带就必须进带内 run，即把它变成 band-able，并给它一个 halo/warm-up 规格（它的方向性拖尾是跨带耦合的来源，halo 不是 0 就能带化）。
2. `Chain` 要能承载「`log_e_film` 只有带、没有平面」这一半状态：`band_from(chain.log_e_film, ...)`（`:2449`）、`plane_out.log_e_film` 的惰性分配（`:2495`）、`band_into(cur.log_e_film, ...)`（`:2503`）三处都要改语义。
3. run 组装顺序/halo 组合（`:2425-2434` 的 `halo += halos[j]`）要重算，`strip_plane_h_` / `band_row0_`（`:2470-2472`）对 couplers 的坐标假设要复核。
4. `band_purity.py` / `strip_executor.py` / `strip_fir.py` 的 stage 表断言要跟着改（`band_purity.py` 会直接指出「stage 行点名的函数不存在」这类结构错）。
5. 等价性只能靠 45 MP 全帧 sha1 + 10 px/65535 的容差论证，而 couplers 的跨带耦合正是最容易被带化改坏的那一类（S4/S5 都在这上面栽过两次）。

**S7 建议的最小切法**：先把 couplers 的 halo 标定出来（用 `iir_band.py` 的既有方法：比较 halo=0/64/128… 的 16-bit 差直方图），再只把 `log_e_film` 的**组装**换成「带内直接喂 couplers」，`cmy` 的平面保留。这样只动 §6.2 的 1、2 两项，4、5 作为门槛。

---

## 7. 构建与 HAP 内证据（验收项 4）

`bash engine-ohos/scripts/build-hap.sh --app --rebuild-engine` → `qa_tmp/_build-v0230.log`，退出码 0。

末尾三段：

```
==> 签名 HAP
==> 使用 hvigor 产物（DevEco 自动签名的 profile）: latent-default-signed.hap
==> verify-app
11-05 15:06:12.445  INFO - Digest verify result: true, DigestAlgorithm: SHA-256
11-05 15:06:12.453  INFO - verify: Verify success
11-05 15:06:12.453  INFO - verify-app success

==> 产物
```

### 7.0 一次真实的产物链陈旧，以及它怎么被证伪的（必读）

第一次打包（15:06）之后我只改了一处**注释**（`src/pipeline/blur.cpp` 里 `alloc_persistent` 的论证段落，§1.2 尾部提到的那段），然后按纪律重新执行 `--rebuild-engine`（15:09，日志 `_build-v0230.log`）。引擎侧确实重编了：`[2/4] Building CXX object .../src/pipeline/blur.cpp.o` → `[3/4]` `[4/4]` 重链。但打包出的 HAP 内 `libs/arm64-v8a/liblatent.so` 时间戳仍是 **15:06**，且 HAP sha256 与上一次**逐字节相同**。

继续查下去发现：`app/` 工程自己的中间件里，`intermediates/stripped_native_libs/default/arm64-v8a/liblatent.so` 也是 15:06 —— 即 hvigor 把 `@PackageHap` 之前的 copy/strip 步骤判成 up-to-date（`BuildNativeWithCmake` 只花 15 ms，没有重链），HAP 就打了一份旧的 strip 结果。**这正是 S4/S5 栽的那个坑的另一种形态：不是「没重建」，是「重建了但没重新打包」。**

处理：删掉 `app/entry/build/default/intermediates/{libs,stripped_native_libs}` 强制重打包（`qa_tmp/_build-v0230-repack.log`，`@PackageHap ... after 399 ms`），得到时间戳 15:11 的新产物。关键结果：

```
新 stripped liblatent.so  sha256 d4c3b9fc9a7ee68e81a7965b7126b809851a988f2e2084a45851b7dca9650d15
旧 stripped liblatent.so  sha256 d4c3b9fc9a7ee68e81a7965b7126b809851a988f2e2084a45851b7dca9650d15   ← 完全相同
```

即「注释改动 → 二进制逐字节不变」这件事现在**是被证明的，不是被假设的**。所以 15:06 那份 HAP 在功能上本来就对，但当时无法证明；15:11 这份可以。下面所有产物数字取 15:11 这一份。

### 7.1 产物与 HAP 内 `.so` 回读

```
==> 产物
  文件                                                大小(B)  sha256   备注
  dist/LATENT-v0.23.0-arm64-unsigned.hap                 25087208  c5812b82 24M
  dist/LATENT-v0.23.0-arm64-sign.hap                     25176640  0de128e1 25M
  HAP 内 .spv: 44（期望 44）
  1324504  2026-11-05 15:11   libs/arm64-v8a/liblatent.so
```

（两份 HAP 的 sha256 与 15:06 那次不同：zip 内条目时间戳变了，`.so` 载荷不变 —— 见上，`stripped` 载荷 sha256 两边都是 `d4c3b9fc…`。）

解包 `libs/arm64-v8a/liblatent.so`（1,324,504 B，15:11，sha256 `d4c3b9fc9a7ee68e81a7965b7126b809851a988f2e2084a45851b7dca9650d15`）后逐个 grep 新字符串，全部命中：

```
reuse_amplification_ratio        1
size_class_violations            1
reuse_amplified                  1
reuse_amplification_bytes        1
```

`module.json` 回读（同一份 HAP）：`versionCode 2300`、`versionName 0.23.0`。SPIR-V 44 个（本次没有新 shader，`EXPECTED_SPV=44` 未改）。

### 7.2 其余门槛

| 项 | 结果 |
| --- | --- |
| `check-covers.py . <hap>` | covers 胶片 27/27 · 相纸 7/7 · 相框 10；profiles 27/27 有 json |
| `check-fr-table.py` | 检查 53 个引用，问题 0 |
| `check-invisibles.py .` | 没有不可见字符 |
| `check-market-data.py` | frames 10/10，RESULT: PASS |
| `check-rawrefs.py . <hap>` | `spk/covers/film_*` 27、`paper_*` 7、`$rawfile` 2，无匹配 0 |
| `engine-ohos/tests/arkts/run.sh` | `8 passed`（frameParams / cropMath / rawGuard 等） |
| `strip_executor.py` | **0 failed**（strip_rows=1 与无分带逐像素同；overscan 分带重规划；banded canvas == whole canvas） |
| `strip_fir.py` | **0 failed**（6 个高度全 `beb19627b327eb58`，5 个带边界全内部） |
| `band_purity.py --self-test` | **0 failed**（结构自检：点名不存在的函数会被抓） |
| `iir_band.py` | **0 failed**（strip 512/256，canvas 与整帧 byte-identical，`max |Δ|` 0 over 0 px） |
| `pool_invariants.py` | 全绿（§5） |

`memory_report.py`：5 failed —— **环境限制，不是回归**：本机 `spk_memory_report` 的 `pressure.monitor` 为 `false`（Windows 宿主没有内存压力源），所以「压力事件被计数」类断言必然为 0。改前在同一宿主上同样失败（同一代码路径，Vulkan 的 `take_critical_pressure()` 恒 `false`，本次未改动它）。
`frame_switch_footprint.py`：需要 macOS 的 `/usr/bin/footprint`，Windows 无法运行。

---

## 8. 未验证项

1. **真机（设备掉线）**：所有 Vulkan-on-OpenHarmony 数字都是宿主 DLL（Windows + mingw Vulkan CPU 设备）上量的。**「手机上 45 MP strip=512 的实际 `frame_high_water` 能否降到 2066 MiB」未验证。**
2. **metal 后端**：改动同形（`take_reusable_locked` + `pending_would_serve`），但本机无 macOS，**一次都没编译/运行过**。这是本次改动里唯一「写了但完全没跑」的地方；风险点在 `pending_would_serve_locked` 收窄后，16 MB flush 策略会变得**更不容易**触发（因为跨档的 pending buffer 不再算「会服务」），理论上只会少 flush，不会多 flush，但没有实测。
3. `memory_report.py` 的压力三档（§7.2）与 `frame_switch_footprint.py`：环境不可用。
4. `idle_trim.py`：本轮未跑（需要多 GB 与分钟级时间），其 docstring 已按新策略更新措辞（原文「smallest that fits with no upper bound」现在指向 v0.22.0 的历史）。
5. ~~宿主测量用的二进制版本~~（已消掉）：`build/host-gpu` 重新 ninja 构建到 15:12（`spektrafilm_engine.dll`，1,921,795 B）后，把 45 MP 的 strip=0/512/1024 与 4000×2681 的三档全部重跑，**每一行数字与哈希都与 §2〜§5 逐字相同**（2066.3/3452.4/4311.8、ratio 1.0000、max 1.000×、`7d0fbc49286b72ab`/`e358e813d3d6e31c`…、`size_class_violations 0`），`pool_invariants.py` 也全绿。所以 §2〜§5 的数字确实属于当前树。
6. **移动端 `total_bytes` 的上界**：§6.1 的 4311.8 MiB 是宿主实测。手机上是否有 system 级内存压力导致池被提前回收（从而比宿主更小）或反而撑爆进程限额，**未验证**。

---

## 9. 最小回滚面

改动全部集中在 5 个文件，**回滚就是把这 5 处改回去，不涉及数据/协议/资源**：

1. `engine-ohos/upstream/engine/src/gpu/gpu.hpp`
   - 新增 `size_class_bit` / `size_class_of` / `size_class_serves` / `within_amplification_bound`（:195-223）与 `PoolAudit` 的 3 个字段（:112-121）。回滚时保留字段也无害（恒 0），**只需把 `size_class_serves` 换回 `granted >= requested`** 即可恢复旧行为。
2. `engine-ohos/upstream/engine/src/gpu/vulkan_gpu.cpp:845-864`：选块谓词 + 统计。回滚 = 谓词换回 `b->bytes >= bytes`。
3. `engine-ohos/upstream/engine/src/gpu/metal_gpu.cpp:1018`（选块）、`:1075`（pending 判定）。同上。
4. `engine-ohos/upstream/engine/src/pipeline/engine.cpp:434-441`：4 个 audit 字段的输出。纯增量，留着不影响旧客户端。
5. `engine-ohos/upstream/engine/tests/pool_invariants.py`：`MUST_STAY_ZERO` + `question_two` 重写 + 白名单。

另外两处**纯注释/措辞**改动，不含行为，回滚面为零：

6. `engine-ohos/upstream/engine/src/pipeline/blur.cpp:373-382`：`alloc_persistent` 的论证段落（原来写的是「池会把 576 KiB state 发一张 512 MiB 整帧面」，S6 后这句已是历史）。论证本身仍成立但理由变了：一个 576 KiB state 与渲染中其它任何请求都不同档，`alloc` 只会把它还给下一个 strip 再原样拿回——「没有收益的复用」。已在 `_build-v0230-repack.log` 证明此处改动不改变二进制（§7.0）。
7. `engine-ohos/upstream/engine/tests/idle_trim.py:46-52`：措辞跟上新策略（原文「smallest that fits with no upper bound」指 v0.22.0）。

**如果只想回到 S6 之前的行为而保留放大率统计**：把 `size_class_serves()` 改成 `granted >= requested`（一行），其余全部保留——统计会重新读出 2.36×，`size_class_violations` 会立刻变成非零并进 `pool_invariants.py` 的失败项。**这就是这次改动的「可观测开关」：不需要回滚代码也能看到旧策略回归。**

新增的 `total_bytes` 膨胀（§6.1）与本次池策略改动**互不耦合**：它来自「不再跨档借用」，而 idle trim / 每档上限是 trim 语义的独立改动，可以单独做、单独回滚。
