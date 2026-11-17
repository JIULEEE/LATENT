# v0.20.0 — FR-19 切片 S3：解封 `overscan + striped`

版本：`versionCode 2000` / `versionName "0.20.0"`（`app/AppScope/app.json5:5-6`）。
范围：`engine-ohos/upstream/engine` 的 pipeline + overscan + 三个画布 kernel（Vulkan/Metal 双份），
`tests/strip_executor.py` / `tests/overscan_checks.py` 两个探针，`imageService.ets` 的一条注释 + TODO。
不改 `doc/`、`design/`。

---

## 1. 一句话结论

`overscan + striped` 以前在 `overscan.cpp` 里被一行 `return false` 拦掉，现在能跑，而且
**分带渲染与不分带逐字节相同**（1200×800 / 4000×2681 / 45 MP 三档，sha1 全等），
45 MP 边框在本机 8 GB 卡上**只有分带跑得通**（不分带 `VkResult -2`，分配失败）。

改的是四件事：整段 stage 改形状后**重算计划**；画布生成**按画布行分带**；
画布侧 kernel 收**画布行基址 `i0`**；`film_present` / `light` 的尺寸闸从「必须是整张画布」
放宽成「必须是画布宽 + 落在画布内的整带」。布局仍**只抽一次**（见 §3.2），所以齿孔相位跨带连续。

---

## 2. 改了什么（含「为什么」）

### 2.1 重算计划 —— `src/pipeline/pipeline.cpp:2296-2297, 2409-2427`

```cpp
std::vector<StripSpan> active = plan;      // :2296
uint32_t plan_h = chain.cur.h;             // :2297
...
for (const StripSpan& span : active) { ... }          // 内层循环用 active
...
if (chain.cur.h != plan_h) {                          // :2418
    Progress::StripRun::Replan re;
    re.after_stage = uint32_t(i);
    re.plane_h    = chain.cur.h;
    re.spans      = strip_plan(chain.cur.h);
    active = re.spans;  plan_h = chain.cur.h;
    report.replans.push_back(std::move(re));          // :2426
}
```

为什么：`strip_plan` 在 `run_film_striped`（`:2486+`，计划在 `:2500`）里是**一次性**按 `cur.h` 算好的，
而 `film_overscan` 会把 8192×5464 换成 8578×7965 的画布 —— 计划里的行号属于换形状之前的平面，
照着走就会读出界。判据用 `chain.cur.h != plan_h` 而不是「遇到 whole 就重算」：其余 whole stage
不换形状，重算只会往报告里塞噪声；换了才记一条 `replans`，报告读者能看出形状在哪一步变的。

### 2.2 进度报告 —— `src/pipeline/pipeline.hpp:220-227`、`src/pipeline/engine.cpp:2315-2336`

`Progress::StripRun` 新增

```cpp
struct Replan { uint32_t after_stage; uint32_t plane_h; std::vector<StripSpan> spans; };
std::vector<Replan> replans;
```

`engine.cpp` 序列化成 `seg["replans"] = [{after_stage: <stage 名>, plane_h, plan: [{y0,rows}]}]`
（阶段名用 `run.stages[rp.after_stage].name` 查回，越界记 `"?"`）。
为什么：探针要钉住「哪一段把形状换了、换成多少、新计划是否仍是划分」，只报 `passes` 数字是看不到的。
`StripRun::plan` 的语义注释同时写清：**它永远是「该段输入平面」的计划**，画布的计划在 `replans` 里。

### 2.3 解封 + 画布分带 —— `src/pipeline/overscan.cpp:2259-2265`

删掉的就是这一行（旧 `:513-515`）：

```cpp
if (params_.settings.striped) {
    error = "overscan: not supported by the striped executor yet (RFC-032 §27); render with striped = false";
    return false;
}
```

换成按画布行分带（画布仍是**一整张**，`canvas.buf` 在 `:2246-2248` 一次性分配）：

```cpp
for (const StripSpan& span : strip_plan(canvas.h)) {
    const uint32_t n[2] = {uint32_t(size_t(span.rows) * size_t(canvas.w)), span.y0};
    gpu_->dispatch("spk_overscan_canvas", {buf(in.buf), buf(pb), inline_bytes(n,2), buf(canvas.buf)},
                   size_t(span.rows) * size_t(canvas.w), error);
}
```

为什么分带却**不省内存**：这一层的收益不是内存，而是让 kernel 里出现一个**画布行基址**，
与打印侧 `film_present` / `light` 分带时用的是同一个基址、同一个表达式 ——
两边要么同时正确、要么同时露馅，不会各算各的（分带的真正内存收益在下游 stage 的带拷贝，见 §5）。

### 2.4 kernel 基址 —— `spk_overscan_canvas.comp:183`、`spk_overscan_film_present.comp:165`、`spk_overscan_light.comp:153`、`overscan.metal:157, 322, 352`

```glsl
const uint g = n.value[1] * cw + i;          // 绝对画布像素 = 带首行*cw + 带内下标
const vec2 st = canvas_to_film(float(g % cw), float(g / cw));
```

`spk_overscan_canvas` 的**写**地址也用 `g`（`out_data.value[3u*g]`），因为它的输出是整张画布；
`film_present` / `light` 的读写仍是 `3u*i`（带内缓冲，band-local），只有算胶片坐标时用 `g`。
为什么：`canvas_to_film`（`.comp:47-62`）是「画布坐标 → 胶片毫米」的纯函数，齿孔相位、扫描旋转、
漏光种子都藏在参数块 `P` 里（`overscan_params_block`，`overscan.cpp:786+`），位置只从像素坐标来 ——
所以**纯函数性就是正确性**：带内下标换成绝对行，函数值不变。meta 从 1 个 uint 变 2 个（`{count, i0}`），
两份 shader（Vulkan + Metal）同步。

### 2.5 尺寸闸放宽 —— `overscan.cpp:2357-2362`（negative）、`:2381-2386`（print）

```cpp
const uint32_t base = strip_plane_h_ ? band_row0_ : 0;
const bool fits = strip_plane_h_ ? (strip_plane_h_ == overscan_.canvas_h && base + in.h <= overscan_.canvas_h)
                                 : in.h == overscan_.canvas_h;
if (!overscan_.valid || in.w != overscan_.canvas_w || !fits) { /* 原错误串不变 */ }
```

为什么是**双侧**而不是删掉：带化时必须证明「这一带的宽度是画布宽」且「这一带落在执行器声称
正在分带的那个高度里」，否则一整帧被误当成一带会静默错位；不分带时仍要求整张画布（旧行为）。
`strip_plane_h_` / `band_row0_` 的语义注释写在 `pipeline.hpp:920-929` 与 `pipeline.cpp:2331-2344`：
它们描述的是**执行器正在分带的那个平面**的行，不是帧的行 —— 边框之前是帧，之后是画布。

`node_overscan_add_mask`（`overscan.cpp:~2360+` 的 `M[9]` 路径）**故意不改**：它的
`o = 3u*(uint(y)*uint(M[4]) + uint(x))` 本来就用绝对画布坐标（`M[4]` = `canvas.w`），
带不带都同一个结果；加 `i0` 只会多一个可能写错的入参。

### 2.6 应用层预算 —— `app/entry/src/main/ets/services/imageService.ets:60-73`

`BORDER_PIXELS = 12_000_000` **没有抬**。按任务要求先量峰值：本批设备掉线，**真机峰值未测**，
所以只写了注释 + `TODO(v0.21)`，把宿主机实测到的数字记在里面（16.15 MP 画布：分带峰值池 1109 MiB /
总内存 1421 MB；不分带 1163 MiB / 1592 MB；45 MP 只有分带能分配）。抬到 24 MP 的依据必须是真机数字，
不是 3060 Ti 的。

---

## 3. 验收逐条

### 3.1 画布 + striped 不再报错，且与不分带逐字节相同（**有真实 GPU 参考**）

宿主侧建了一个 Windows x64 的 Vulkan 版引擎 DLL（同一份 C++/shader，`SPEKTRALAB_BUILD_TEST_DLL=ON`
`SPEKTRALAB_REQUIRE_VULKAN=ON`，`SPK_ENABLE_PORTED_FEATURES` 默认开 → `overscan.cpp` 与
`spk_overscan_*` kernel 都编进去），在 RTX 3060 Ti（8 GB）上真渲染：

| 样本 | 画布 | strip=0 | strip=1024 | strip=256 |
|---|---|---|---|---|
| 1200×800（135，KODAK PORTRA 400） | 1254×1159 | `590162dd…` | 同 | 同 |
| 4000×2681（≈10.7 MP，135 片门形） | 4182×3862（16.15 MP） | `240e6f5f…` | 同 | — |
| 8192×5490（45 MP） | 8564×7910（67.74 MP） | **失败 `VkResult -2`** | `1fdfd704…`，3.3 s | — |

`strip_executor.py`（同一份 DLL）的输出：

```
ok    overscan strip_rows=policy: the canvas is re-planned and partitioned [1254x1159]  -- frame plan 1, canvas plan 1, 3+1 passes
ok    overscan strip_rows=1024:   the canvas is re-planned and partitioned [1254x1159]  -- frame plan 1, canvas plan 2, 5+2 passes
ok    and the banded canvas is the whole canvas  -- b44e2ff0186ed8d8 against b44e2ff0186ed8d8
0 failed
```

即：`film_overscan` 之后**恰好一条** `replans`，`after_stage == "film_overscan"`，
`plane_h == canvas_h`，新计划仍是 `[0, canvas_h)` 的完整划分；帧侧计划仍是 `[0, frame_h)` 的划分
（`frame plan 1` 是 300 行小样本，`canvas plan 1/2` 是 strip=policy/1024）。

另有一条旧断言被**反转**：`overscan_checks.py:163-166` 原来断言「striped 必须被拒」，
现在是

```
PASS striped overscan: 4 canvas bands, the same film as one  -- (1159, 1254, 4) vs (1159, 1254, 4)
PASS striped overscan with the policy strip is the un-striped render
```

为什么不再是「拒绝即通过」：那条断言钉的是 RFC-032 §27 的临时闸，S3 拆了它，探针必须跟着钉新契约，
否则探针还在为旧行为背书。

### 3.2 布局只抽一次（接缝不错位）—— 代码级论证

- `overscan_layout()`（`overscan.cpp:499+`）在 `overscan_.valid && frame_w/h == 本帧 && px == 本帧`
  时**直接返回 true**（`overscan.cpp:495-497`），不再抽相位；首次抽取来自 `set_overscan_frame`（`engine.cpp:1262`）。
- 画布生成、`film_present`、`light` 都只**上传同一份** `overscan_params_block(P)`（`overscan.cpp:2243, 2367, 2391`），
  P 从 `overscan_` 拷出，`overscan_` 在整个 stage 内不变。
- 因此「块间共用同一份布局」不是约定，而是**没有第二条产生布局的路径**；带间唯一的变量是 `i0`。

### 3.3 内存账（画布段 band 峰值）

带内峰值 = 整张画布（保活）+ 帧平面（保活，overscan 读它）+ `band_in` + `band_out`：

- 画布：`canvas.buf = gpu_->alloc(canvas.bytes(), …)`，`canvas.c = 3`（`overscan.cpp:2246-2248`），
  `bytes() = w*h*c*4`。45 MP：8564×7910×3×4 = 812,894,880 B = **775.2 MiB**。
- 帧：`in` 仍是整帧 float32×3，8192×5490×12 = 539,721,600 B = **514.7 MiB**。
- `band_in` / `band_out`：`band_from`（`pipeline.cpp:2454+`）按 `canvas_w × (span.rows + 2·halo) × 3 × 4` 分配，
  strip=1024 时 8564×(1024+2·halo)×12 ≈ **100.4 MiB**（halo 由 stage 表的 `print_scan_finish_demand` 决定，本样本 ≤8 行）。

合计 ≈ 775 + 515 + 2×100 = **1490 MiB**，与实测 `frame_high_water_bytes` 3908 MiB 的差值来自同级其它
whole stage 的保活平面（S1/S2 已记录，S3 不动它们）。12 MP 样本实测：分带池峰值 **1109 MiB**
（不分带 1163 MiB，−54 MiB），总内存 **1421 MB**（不分带 1592 MB，−171 MB），
audit 复用计数 447（不分带 149），`over_releases`/`live_underflows` 均为 0。
**注意：S3 降低的是「执行期的带拷贝」，不是 782 MiB 的画布本身。**

### 3.4 构建与门禁（全部实跑）

```
bash engine-ohos/scripts/build-hap.sh --app      → rc=0
  app/entry/src/main/resources/rawfile/spk: 131 files (19M), 43 spv
  dist/LATENT-v0.20.0-arm64-unsigned.hap  24458341  b8ae92c8
  dist/LATENT-v0.20.0-arm64-sign.hap      24549764  9b9c5c49
  HAP 内 .spv: 43（期望 43）        verify-app: Verify success
python engine-ohos/scripts/check-invisibles.py .            → 没有不可见字符
python engine-ohos/scripts/check-fr-table.py .              → 检查 53 个引用，问题 0 个
python engine-ohos/scripts/check-rawrefs.py . <hap>         → 无匹配 0 个（rc=0）
python engine-ohos/scripts/check-market-data.py             → RESULT: PASS
bash engine-ohos/tests/arkts/run.sh                         → 30+21+9+13+… 合计 93 passed, 0 failed
PYTHONUTF8=1 python engine-ohos/upstream/engine/tests/band_purity.py → P4 holds
```

kernel 没有新增/改名（只改了 meta 宽度与取址），所以三处计数不动：43 spv / 131 files。

宿主侧 DLL 的一处环境噪音（不影响以上门禁）：Windows 宿主的导出表 `windows_exports.def` 没有
`spk_overscan_geometry`，`spk_ctypes.Session.overscan_geometry()` 在该 DLL 上抛
`AttributeError: function 'spk_overscan_geometry' not found`，于是 `overscan_checks.py` 跑到
**它自己的第 242 行**（`mm = hs.overscan_geometry()["mm_per_px"]`）才中断 —— S3 的两条新断言在那之前已通过。
没有改 `windows_exports.def`（宿主专用文件，超出本切片范围）。

---

## 4. 未验证 / 待查（**不要当成已通过**）

1. **真机**：设备掉线，本批**没有**任何 ARM64 / 真机渲染证据。§3.1 的逐字节相同是 **Windows + 3060 Ti**
   上的同一份源码/同一份 shader；Vulkan 驱动不同不保证位相等，真机需重跑
   `overscan_checks.py` 的两条 striped 断言与 `strip_executor.py` 的 S3 段。
2. **真机内存**：`BORDER_PIXELS` 抬到 24 MP 的依据（真机边框峰值）**未测**，故未改，只留 `TODO(v0.21)`。
3. **`date_imprint` 的 date-only 路径**在本宿主 DLL 上画不出东西：只开 `date_imprint_active`
   （不开边框）时与基准**相差 0 像素**，但 `overscan_active + placement="rebate"` 时有 14587 像素 ——
   说明文字栅格化没问题，是 frame-only 那条分支在这台机器上不出图
   （`overscan_checks.py` 打印 `FAIL the date lands lower right -- 0 px at (0, 0)`）。
   S3 **没有碰**这条分支（`overscan.cpp:2233 date_only` / `:2266-2284`），也**没有**修改该断言；
   是否在同一台机器上、改动前就已如此**无法回溯**（仓库不是 git 仓库，拿不到基线）。**待查，不算 S3 回归。**
4. **`strip=0` vs `strip=1024` 的「布局参数哈希」**：`overscan_geometry()` 在宿主 DLL 上不可用（§3.4），
   所以给的是「P 只有一处生成 + 布局抽取提前返回」的代码级论证 + 整幅 sha1 相等，而不是参数哈希对比。
   ARM64 上该 API 是导出的，真机可补这一项。
5. **Metal 那份 shader 没编译**：`src/shaders/overscan.metal:157/322/352` 与 Vulkan 三份同步改好了，
   但本批的两条构建路径（宿主 mingw DLL、HAP 的 glslang spv）都**不编 `.metal`**，所以它只是逐行镜像，
   未经编译器验证；macOS 侧要过一次 `xcrun metal`。

---

## 5. 如果 S3 有回归：最小回滚面

按「回滚成本从低到高」排，**shader 与 C++ 的 meta 宽度必须同进同退**（2 个 uint ↔ 1 个 uint）：

1. **恢复闸门（1 处）**：`overscan.cpp:2259` 之前加回
   `if (params_.settings.striped) { error = "overscan: not supported by the striped executor yet (RFC-032 §27); render with striped = false"; return false; }`。
   只回这一处 → 边框仍按整张画布走，`film_present`/`light` 的分带闸自然不被触发。
2. **画布单次派发（1 处）**：`overscan.cpp:2259-2265` 的 `for (strip_plan(canvas.h))` 换回一次
   `n[1] = {uint32_t(canvas.pixels())}`（shader 仍认 `n[1]`，只是恒为 0，无需改 shader）。
3. **分带闸（2 处）**：`overscan.cpp:2357-2362` 与 `:2381-2386` 换回
   `in.h == overscan_.canvas_h`（`base` 恒 0，`n[1]` 恒 0）。
4. **重算计划（3 处）**：`pipeline.cpp:2296-2297`（`active`/`plan_h`）、`:2409-2427`（`chain.cur.h != plan_h` 块）、
   内层循环改回 `for (const StripSpan& span : plan)`。`Progress::StripRun::Replan` 与
   `engine.cpp:2315-2336` 可以留着（没有消费者，多一个空数组而已）。
5. **kernel/metal（4 文件 6 处）**：只在需要恢复 1-uint meta 时才动 —— `spk_overscan_canvas.comp:183`、
   `spk_overscan_film_present.comp:165`、`spk_overscan_light.comp:153`、`overscan.metal:157/322/352`。

顺序建议反过来做：先 4 → 2 → 3 → 1 关闭新行为，再决定是否动 shader；每一步都能单独构建 + 跑
`strip_executor.py` 的 S3 段（会以 `no replan recorded` / 尺寸不符报出来）。

---

## 6. 探针改动（照 S1/S2 做法，附推导注释）

- `tests/strip_executor.py`
  - 新增 `pass_count(seg, plan, plan_after=None, after_index=-1)`：一次 run 的 pass 数取决于它跑在
    重算之前还是之后，所以按 run 逐段累加，再与 `seg["passes"]` 对账（旧代码 `band_runs * len(plan)`
    在换形状后会算错 —— 这正是 S3 让这个恒等式失效的地方）。
  - 新增末段 `# --- FR-19 S3: a whole stage that changes the plane's height ---`：`S135` 开 135 边框，
    800×1200 帧，`rows ∈ (0, 1024)`，断言「恰好一条 replan、`after_stage=="film_overscan"`、
    `plane_h==canvas_h`、画布计划是 `[0,canvas_h)` 的划分、print 段计划与之一致、帧侧计划仍是帧的划分、
    两档 sha1 相等」。
- `tests/overscan_checks.py`：把「striped 必须被拒」反转成「4 带 == 整张」+「strip=0 == 未分带」两条断言。
