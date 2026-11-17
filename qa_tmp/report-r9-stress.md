# R9 引擎压测报告（宿主 GPU / CPU 两条路径的「不崩、不漏、不越界」）

> 日期：2026-11-06 · 子代理：R9 引擎压测
> 改动范围：**只加** `engine-ohos/tests/stress/**`（5 个文件 + logs/），新建
> `doc/05-开发文档/92-引擎压测与内存基线.md`。**没有**改 `app/`、**没有**改
> `engine-ohos/upstream/engine/src/**`、**没有**动版本号。
> 被测物：`engine-ohos/build/host-gpu/upstream/engine/spektrafilm_engine.dll`
> （1,921,795 B，`spektrafilm-native 0.1.0`，2026-11-05 17:10）、RTX 3060 Ti 8 GiB、32 GiB 宿主内存。

---

## 1 现有（已经存在的等价性 / 光栅 / 内存设施，以及它们的空档）

| 位置 | 钉住什么 | 缺什么（R9 补的） |
|---|---|---|
| `upstream/engine/tools/windows_stripe_regression.py` | 整帧 vs 分条的 **精确 RGBA16** 对比（`OwnedResult.digest = sha256(pixels.tobytes())`） | 只跑固定几档，靠人手改常量；没有统一的 PASS/FAIL 汇总 |
| `upstream/engine/tools/windows_lifecycle.py` | 反复 open/render/release 的 sha256 稳定性 | 不比较内存曲线（不看第 5 vs 第 30） |
| `upstream/engine/tools/windows_render_matrix.py` | tier × 尺寸矩阵 | 不覆盖 `strip_rows`，不报峰值/耗时 |
| `upstream/engine/tools/memory_report.py`、`upstream/engine/tests/memory_report.py`、`pool_invariants.py` | 池分区（live/free/pending）与不变量 | 单次快照，不是 30 轮曲线；不含 RSS |
| `engine-ohos/tests/overscan_raster/run.sh` | 从**真实源码**编一个宿主程序跑 overscan 光栅 | 不测引擎 DLL 的分条路径 |
| `engine-ohos/tests/{di_encode_kernel,scene_latitude_kernel,jpeg444,tiff16_reader}/run.sh` | 各 kernel 的宿主单测 + 夹具 | kernel 级，非端到端 |
| `engine-ohos/tests/arkts/*.test.mjs` | 参数契约 / crop 数学 / delta 的 TS 侧 | 是应用层，碰不到 GPU |
| `engine-ohos/scripts/emulator_smoke.py`、`scripts/verify-release.sh` | 真机冒烟、HAP 校验 | 需要设备；不产出内存基线 |

结论：**等价性有工具但没有统一入口**，内存只有单点快照，取消与参数边界基本没人测。

---

## 2 新脚本

| 文件 | 作用 | 关键判据 / 输出 |
|---|---|---|
| `engine-ohos/tests/stress/spk_stress_env.py` | 共用层：`SPK_ENGINE_ROOT` 定位、加载 DLL、确定性夹具、`render_result` 取数值 status、池快照、RSS | 供四个脚本共用；无 GPU 时返回 skip 原因 |
| `engine-ohos/tests/stress/stress_sizes.py` | `{64×64, 320×214, 1200×800, 4000×2681, 6000×4000}` × `{0,256,512,1024}` | 同尺寸 sha1 必须等于 `strip=0`；`status<0` 即 FAIL；末位差分档 EXACT/NEAR/FAIL |
| `engine-ohos/tests/stress/stress_params.py` | 99 个 `kFields` 键各取 min/max/默认（字符串取默认+一个合法替代值），单键轮换 | 不崩；均值 ∈ (2,253)；记录每个值耗时；渲染前 `flush` 行列值便于定位崩溃 |
| `engine-ohos/tests/stress/leak_check.py` | 30 次 open→render→release | 第 5 vs 第 30：`pool.total_bytes`、`frame_high_water_bytes`、`persistent`、RSS；>1 MiB WARN、>8 MiB FAIL（RSS 另用 16/64 MiB） |
| `engine-ohos/tests/stress/cancel_stress.py` | 10–90% 处随机取消 50 次（`--seed` 可复跑） | 每次取消后**重开**会话渲 full，均值 ∈ (2,253)；`-7` 记 cancelled，`0` 记 late（不算失败但统计） |
| `engine-ohos/tests/stress/run_all.sh` | 一次跑完 + 汇总表；`--quick` 冒烟 | 聚合每个脚本的 `RESULT` 行；任一 FAIL → 退出码 1；无 GPU → SKIP 且退出码 0 |

设计上的三个决定（为什么这样写）：

* **`strip=0` 映射成 `striped=false`**，不是 `strip_rows=0`。后者让引擎按 `choose_strip_height`
  自己挑（`pipeline/pipeline.cpp:2321` 里 `requested_rows == 0` → 整帧，但语义上是"没要求"），
  被测对象就换了；`striped=false` 才是明确的整帧基准。
* **不用 `Session.render`**，直接调 `spk_render` 拿 `int32`：`spk_ctypes` 那条路把失败折成
  `EngineError` 文本，丢掉数值 status，而任务要求「任何 `VkResult<0` 记为 FAIL 并打印组合」。
* **`spk_cancel` 要自己声明 argtypes**：`spk_ctypes` 没声明它，裸调会把 64 位 handle 当 `int`
  截断（实测 `OverflowError: int too long to convert`，取消静默失效、50 次全部"late"）。
  已在 `spk_stress_env.cancel()` 里补 `[c_void_p, c_char_p] -> int32`。

日志落在 `engine-ohos/tests/stress/logs/<script>.log`，每篇末行是
`RESULT <name> PASS|FAIL|SKIP <x>/<y> ...`。

---

## 3 结果表（本机实测）

### 3.1 尺寸 × 条高（`stress_sizes.py` 全量）

```
 size      MP  strip  status        ms  mean8  peakMB  sha1
64x    64     0.0    off       0        53   76.1       0  173219c963ac2976  EXACT
320x   214     0.1    256       0        67   76.6       7  6c54db9353bde619  EXACT
1200x   800     1.0    off       0       242   76.7      77  50fdd9e27be20cb5  EXACT
1200x   800     1.0    256       0       314   76.7     110  50fdd9e27be20cb5  EXACT
1200x   800     1.0    512       0       254   76.7      99  50fdd9e27be20cb5  EXACT
4000x  2681    10.7    off       0       681   76.7     859  3f183ab69138c26a  EXACT
6000x  4000    24.0    off       0      1092   76.7    1923  0c50e2eb9cba7fbf  EXACT
6000x  4000    24.0    256       0      2178   76.7    1346  0c50e2eb9cba7fbf  EXACT
6000x  4000    24.0    512       0      1644   76.7    1417  0c50e2eb9cba7fbf  EXACT
6000x  4000    24.0   1024       0      1333   76.7    1557  dd1424b04d2208ed  NEAR 1 px, max 1 LSB

20/20 combos pass (14 exact sha1, 1 within tolerance), 0 fail (5 sizes x 4 strip heights)
RESULT stress_sizes PASS 20/20 combos (14 exact, 1 near)
```

**14 组 sha1 逐位相同**（15 个非基准组合里 14 个），唯一例外是 24 MP + 1024 条高的 1 像素 1 LSB
（坐标 (y=3812, x=4867)，可复现，机制见 §4.4）。加 `--strict` 时它变成明确 FAIL：

```
RESULT stress_sizes FAIL 1/2 combos (0 exact, 0 near)
6000x  4000    24.0   1024       0      1351   76.7    1557  dd1424b04d2208ed  FAIL sha1 dd1424b04d22 != base 0c50e2eb9cba (1 px, max 1 LSB)
```

### 3.2 45 MP（额外矩阵，`--sizes 8192x5464,8192x5504`）

```
8192x  5464    44.8    off       0      1548   76.7    3586  18105fd58df2861c  EXACT
8192x  5464    44.8    256       0      3467   76.7    2483  9bb769ccffcc4983  NEAR 7 px, max 1 LSB
8192x  5464    44.8    512       0      2714   76.7    2579  a9d9f5b69073f0db  NEAR 6 px, max 1 LSB
8192x  5464    44.8   1024      -5      2517                 FAIL render: Vulkan buffer memory failed (VkResult -2)
8192x  5504    45.1    off       0      1581   76.7    3612  2e0d8a3d5ffd0cb1  EXACT
8192x  5504    45.1    256       0      3443   76.7    2498  e0c983511bd78d2b  NEAR 4 px, max 1 LSB
8192x  5504    45.1    512       0      3484   76.7    2594  e070f410004a06da  NEAR 5 px, max 1 LSB
8192x  5504    45.1   1024      -5      2143                 FAIL render: Vulkan buffer memory failed (VkResult -2)
```

### 3.3 泄漏曲线（`leak_check.py --cycles 30 --probe 5 --size 1200x800`）

```
cycle   poolMB    fhwMB persistMB  totalMB    rssMB  renderMs
    1      0.0     76.9       0.0      0.0    114.7       183
    5      0.0     76.9       0.0      0.0    116.4       177
   10      0.0     76.9       0.0      0.0    116.3       181
   20      0.0     76.9       0.0      0.0    116.9       184
   30      0.0     76.9       0.0      0.0    117.3       177

PASS  pool.total_bytes (after release): 0.00 MB -> 0.00 MB (delta +0 KiB)
PASS  pool.frame_high_water_bytes (after render): 76.90 MB -> 76.90 MB (delta +0 KiB)
PASS  persistent.bytes (after release): 0.00 MB -> 0.00 MB (delta +0 KiB)
PASS  process RSS: 116.45 MB -> 117.31 MB (delta +888 KiB)
RESULT leak_check PASS 30/30 cycles
```

**两个数字：第 5 次 `pool.total_bytes = 0.0 MiB`、`frame_high_water = 76.9 MiB` → 第 30 次
`0.0 MiB`、`76.9 MiB`（都是 +0）；RSS 116.45 → 117.31 MiB（+888 KiB，非单调，判 WARN 线以下）。**
池子恒为 0 不是巧合：`spk_session_release` 在最后一个会话释放时 `trim_pool(0)`
（`pipeline/engine.cpp:2436`），所以**单会话循环里池子根本不会积累**——这也是为什么必须加 RSS 一列。

### 3.4 参数边界（`stress_params.py`，256×171）

```
217/217 values pass, 0 fail, 0 rejected by validate_delta, 99 fields
slowest values:
        33 ms  y_filter_shift=1
        32 ms  film_stock='kodak_portra_400'
        31 ms  geometry_rotation_deg=45
RESULT stress_params PASS 217/217 values
```

### 3.5 取消（`cancel_stress.py --trials 50 --size 2000x1334 --seed 9`）

```
50 cancelled, 0 late (finished before cancel), 0 reopen fail, 0 total fail
RESULT cancel_stress PASS 50/50 cancelled, 0 late
```

50 次全部命中 `-7`，50 次重开会话全部出图（均值 76.7，重开渲一帧 350–380 ms）。

### 3.6 `run_all.sh` 汇总（全量）

```
script         res        sec  detail
stress_sizes   PASS       13s  20/20 combos (14 exact, 1 near)
stress_params  PASS        8s  217/217 values
leak_check     PASS        7s  30/30 cycles
cancel_stress  PASS       36s  50/50 cancelled, 0 late
---------------------------------------------------------------
OVERALL PASS  4/4 pass, 0 skip
```

`--quick` 版（9 s）：`6/6 combos`、`15/15 values`、`8/8 cycles`、`8/8 cancelled`，OVERALL PASS。

---

## 4 发现的风险（只报告，未改引擎）

1. **45 MP 的 1.5 GiB 目标结构性不可达**（不是分条写错）。`run_stages_striped` 的输出平面按整帧
   `frame_h` 分配（`pipeline/pipeline.cpp:2496-2503`），45 MP 一张 3ch float 平面 = 512.25 MiB，
   三张地板 = 1536.75 MiB > 1536。实测最低 2483 MiB（strip=256），整帧 3586/3612 MiB。
   本次实测的每像素常数：整帧 ≈84 B/px、分条 ≈58 B/px ⇒ 1.5 GiB 理论天花板 **整帧 ≈19 MP /
   分条 ≈28 MP**，与应用层 `BORDER_PIXELS = 12_000_000` 同向。
2. **45 MP + `strip_rows=1024` 在 8 GiB 卡上稳定 `VkResult -2`**（`status=-5`）。同一个 45 MP
   用 256/512 都能过（2483/2579 MiB），所以不是总量不够而是**单块分配**撞上
   `VK_ERROR_OUT_OF_DEVICE_MEMORY`；宿主另开浏览器（`nvidia-smi` 已用 1.29 GiB）时更易触发。
   旧二进制（v0.23/0.24，见 `77-M7-45MP分块导出.md` §10）在同一尺寸上 1024 是能过的（2258.3 MiB），
   所以这是**分配余量**问题，不是设计不支持——但压测必须把它记成 FAIL（任务口径：`VkResult<0` 即 FAIL）。
3. **24 MP 的 1 LSB 末位差**（`strip=768/1024/1536`，1 像素，R 通道，坐标 (3812, 4867)）。
   三个"差"的条高都让这个像素落在**带内第 740 行**，是浮点求和顺序的末位，不是越界；
   45 MP 上放大成 4–7 像素。当前 `stress_sizes.py` 用 `--lsb-tolerance 1` / `--diff-pixel-budget 16`
   把它记 NEAR 并打印实际差量，`--strict` 可退回逐位相等——**这条需要产品口径**：如果导出验收
   要求逐位相等，那么 45 MP 的分条导出现在不满足。
4. **宿主 DLL 少导出一个头文件里声明的 API**：`spk_engine.h:243` 声明
   `spk_overscan_geometry(spk_session*, char**)`、`pipeline/engine.cpp:2004` 有定义，但
   `build/host-gpu/upstream/engine/spektrafilm_engine.dll` 的 29 个 `spk_*` 导出里**没有它**
   （实测 `getattr(lib, "spk_overscan_geometry")` → `AttributeError`；其余 28 个都在）。
   说明这份宿主构建**落后于源码**。任何走 `spk_ctypes.overscan_geometry()` 的脚本都会直接抛异常；
   本次压测绕开了它（改用 `spk_progress` 的 `strip_segments[].replans` 拿画布高度）。修复只需重编，
   但按任务约束**没有重编**。
5. **`strip_budget_bytes` 目前是死参数**：`choose_strip_height`（`pipeline/pipeline.cpp:2321`）
   里 `(void)node_count; (void)budget_bytes;`，字段接受并记录但不影响计划。也就是说现在无法
   "给个 1536 MiB 预算让引擎自己选条高"，压测只能穷举条高——这与 §4.1 的结论叠加，解释了为什么
   45 MP 的可用配置只剩 `256/512` 两档。
6. **取消是按 stage/带边界检查的，不是逐 dispatch**：请求到 `spk_render` 返回之间普遍还有
   10–140 ms（1200×800 上整帧 216 ms 时，取消后墙钟 155–181 ms）。对「划走就停」够用，
   但对 45 MP（整帧 1.5 s）单次 `spk_cancel` 可能仍要跑完一两带的量。50 次测试没有一次失败，
   所以只是性能边界，不是正确性缺陷。

---

## 5 未做

* **overscan × striped 没进自动矩阵**。手工复核过一组（1200×800 + `strip_rows=256` +
  `overscan_active=true`）：画布 1254×1159、`replans = [{after_stage:"film_overscan",
  plane_h:1159, plan:5 带}]`、print 段 spans 4→5、film 段 passes 8→9。要做成断言需要给
  `stress_sizes.py` 加 `--overscan` 并把画布尺寸纳入比较（引擎输出的就是画布尺寸）。
* **取消的刀口没按 stage 对齐**（现在按时间比例 `uniform(0.1,0.9)×T`），"恰好落在 film/print
  交界"这种场景没被固定覆盖。
* **45 MP 的逐 stage 内存归因没做**：§3.2 里与 `77` §10 的 512.25 MiB 差值是**推断**（等于一张 3ch
  整帧平面，指向 print 段），要确证得先给 `spk_progress` 加 per-stage 字节字段。
* **没有 >100 轮的长曲线**（30 轮 RSS 只涨 0.9 MiB，单调性还看不出来）；1000 轮约 40 分钟。
* **没测 CPU 路径的等价性**（`--cpu` 后端）。本次「CPU 路径」只覆盖到 `spk_spike` 的探针存在性，
  四个脚本都在 `native-vulkan` 下跑；无 Vulkan 的宿主会被 SKIP 而不是回落到 CPU 重跑。
* **没在鸿蒙真机上跑**（需要设备与 HAP 安装；`scripts/emulator_smoke.py` 那条路本次没碰）。

---

## 摘要（12 行）

1. 新增 `engine-ohos/tests/stress/`：`run_all.sh` + `stress_sizes.py` / `stress_params.py` / `leak_check.py` / `cancel_stress.py` + 共用 `spk_stress_env.py`。
2. 只加测试与文档：没改 `app/`、没改 `upstream/engine/src/**`、没升版本号。
3. 全量汇总 `OVERALL PASS 4/4 pass, 0 skip`（13 + 8 + 7 + 36 = 64 s）。
4. 尺寸矩阵 20/20 通过：**14 组 sha1 与整帧逐位相同**，1 组 24 MP/1024 是 1 像素 1 LSB（NEAR）。
5. `--strict` 下同一组是明确 FAIL：`sha1 dd1424b04d22 != base 0c50e2eb9cba`。
6. 24 MP 整帧峰值 1923 MiB / 1092 ms；strip=256 降到 1346 MiB 但慢到 2178 ms。
7. 45 MP 最低 2483 MiB（strip=256），整帧 3586–3612 MiB：**1.5 GiB 结构性不可达**（三张整帧面地板 1536.75）。
8. 45 MP + `strip_rows=1024` 在 8 GiB 卡上稳定 `status=-5 / VkResult -2`（分配余量问题，非设计）。
9. 泄漏：第 5 次 `pool 0.0 MiB / high-water 76.9 MiB` → 第 30 次 `0.0 / 76.9`（+0）；RSS 116.45 → 117.31 MiB。
10. 参数边界 217/217 值不崩、不黑白，最慢 33 ms；取消 50/50 命中且 50/50 重开出图。
11. 顺手发现宿主 DLL 落后于源码：29 个 `spk_*` 导出里缺 `spk_overscan_geometry`（头文件 `:243` 有声明）。
12. 结论写成 `doc/05-开发文档/92-引擎压测与内存基线.md`（§1 架构 / §2 脚本 / §3 基线 / §4 边界 / §5 复跑）。
