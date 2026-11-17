# v0.49.2 首帧提速（P-A / P-F / P-C）

- 日期：2026-11-09
- 范围：只做方案 A（持久线性缓冲 + 分配/转换计时）、F（首画面占位）、C（池 trim 只救重开）。
- 未构建正式包、未改 `app/AppScope/app.json5`、未碰 shader/kernel（本轮无 shader 改动）。
- 基线（16 MP 4640×3472，真机 `qa_tmp/plan-first-frame.md`）：
  convert 1044.4 ms + openSession 697.2 ms + 首帧 render 1786.6 ms = **3528.2 ms**；
  显存池首次触碰 773 MB ≈ 962 ms（1.24 ms/MB）。

---

## A 持久线性缓冲 + 分配/转换分开计时

### 位置与改法

| file:line | 改法 |
|---|---|
| `app/entry/src/main/cpp/srgb_lut.h:102` | 新增 `inline int rgba8_to_linear_into(const void*, uint32_t, uint32_t, float* dst, int threads = 0)`：原转换循环一字不改，只是**写入调用方缓冲**，不 `resize`。 |
| `app/entry/src/main/cpp/srgb_lut.h:134` | `rgba8_to_linear(vector&)` 保留为 `resize` + `_into` 的薄包装（单测/兼容用）。 |
| `app/entry/src/main/cpp/napi_init.cpp:106-107` | 新增进程级 `std::mutex g_linear_mu; std::vector<float> g_linear_buf;`：按容量只增不减，不 shrink。 |
| `app/entry/src/main/cpp/napi_init.cpp:111-131` | 新增 `class LinearLease`：构造时持锁、`size() >= need` 则零分配零清零，只有更大才 `resize(need)`；`alloc_ms` 只计扩容/清零，`reused()` 供日志。租约持有到函数结束（`spk_open` 上传期间 `data()` 必须有效）。 |
| `app/entry/src/main/cpp/napi_init.cpp:381-400` | `RenderSample`：先短临界区确认引擎存在 → `LinearLease` → `_into` 计 `fill_ms` → 再拿 `g_mu` 走 `spk_open`/render。日志：`... in %.1f ms (alloc_ms=%.1f fill_ms=%.1f) px=%zu threads=%d reuse=%d`，总耗时字段仍在（`alloc_ms + fill_ms`）。 |
| `app/entry/src/main/cpp/napi_init.cpp:731-750` | `OpenSession` 同上（同一把租约、同一日志格式）。 |
| `app/entry/src/main/cpp/napi_init.cpp:490-500` | 删除已无意义的 `rgba8_to_linear` 包装声明（避免 unused）。 |

**为什么清零是纯浪费**（已写入 `napi_init.cpp:93-105` 注释）：`vector::resize` 值初始化把 193.3 MB
全写 0，转换器随后把每个元素用查表值覆盖，下游从不读 0；同尺寸第二次导入还要再付一遍 mmap
与 ~47k 次缺页。只增不减的持久缓冲让第一次之后 `alloc_ms ≈ 0`。

**锁顺序**：统一「先 `g_linear_mu`、后 `g_mu`」。`Init/CloseSession/TrimPool` 只拿 `g_mu`，
不会反向等待缓冲锁，无环。代价：两次转换不再并行（原来在 `g_mu` 之外可并行），但转换
本身 11–40 ms（见下），且引擎渲染本就串行。

### 逐位等价证明（宿主，`engine-ohos/tests/linear_lut`）

```
[3] 4640x3472 随机图（16.1 M 像素）
      legacy    2836.7 ms  sha256=ad3f8b3d2bde0fbea0681180ce0f06a91273f16fb845b15f8807edae57f3771b
      new         42.3 ms  sha256=ad3f8b3d2bde0fbea0681180ce0f06a91273f16fb845b15f8807edae57f3771b
  ok   memcmp equal
  ok   sha256 equal (ad3f8b3d2bde0fbea0681180ce0f06a91273f16fb845b15f8807edae57f3771b)
  ok   threads=1 / 2 / 4 bit-exact
[5] 持久缓冲复用（P-A）
  ok   persistent buffer bit-exact
  ok   persistent sha256 ==ad3f8b3d2bde0fbea0681180ce0f06a91273f16fb845b15f8807edae57f3771b
  ok   no write past capacity
  ok   reused buffer bit-exact
  ok   reused sha256 =ad3f8b3d2bde0fbea0681180ce0f06a91273f16fb845b15f8807edae57f3771b
  ok   unaligned dst bit-exact
  ok   unaligned dst leaves head guard
结果：16 passed, 0 failed
```

用例 ⑤ 模拟真实持久缓冲：容量大于需求、整块先填脏值（`-999` / `-1`）再转换 → 与
`resize` 路径 memcmp/sha256 相同；尾部 4096 个哨兵未被写（不越界）；第二次复用（不重新
分配、不清零）仍逐位相同。旧实现对照：`old 2834.5 ms → new 11.1 ms (speedup 256.03x, threads=4)`。

### 预期收益与风险

- 首次导入：省掉 193.3 MB 的 mmap + 清零 + munmap，真机估 **−150~450 ms**（中位 ~300），
  以 `convert ... alloc_ms=` 实测为准；`fill_ms` 不变（首跑含缺页）。
- 同尺寸第二次导入：`reuse=1`、`alloc_ms≈0`，估 **−340~450 ms**；验收看 `fill_ms` 应 ≤ 首次 60%。
- 风险：
  1. **193.3 MB 常驻**（不随 `spk_session_release` 回落）。按 16 MP 设计可接受；若将来
     支持 >50 MP 需加「大画幅离场释放」策略（本轮未做，属方案 B 范畴）。
  2. 转换被 `g_linear_mu` 串行化（见上，影响可忽略）。
  3. `vector::resize` 的值初始化无法免掉——只发生在增长时，已在注释中说明。

---

## F 首画面占位（体感优化，不动引擎）

### 位置与改法

| file:line | 改法 |
|---|---|
| `app/entry/src/main/ets/pages/S2Editor.ets:1022-1023` | `openProject()` 在 `vm.beginOpen()` 之后、**任何大图解码之前**算 `thumb.jpg` 路径并写 `vm.sourceThumbPath`（原来在 `prepareImage` 之后才写，此时 UI 已经卡完 1.7 s）。`beginOpen()` 会先清空该字段（`EditorVM.ets:1515`），所以不会串上一张图。 |
| `app/entry/src/main/ets/pages/S2Editor.ets:584-597` | 画布新增第三分支 `else if (this.vm.sourceThumbPath.length > 0)`：`Image(file://thumb)`、`Contain`、`interpolation(Low)`、`blur(8)`、`opacity(0.45)`、`transition(OPACITY 250ms pageCurve())`。模糊+压暗+半透明表明是「底片轮廓」而非成片。 |
| `app/entry/src/main/ets/pages/S2Editor.ets:565`（pixmap 分支） | 真实首帧 `Image` 加同款 250 ms OPACITY `transition`，替换占位时淡入而非瞬切（AGENTS §1.4：`transition` 必须配动画）。 |

### 代码走查：分支条件与替换时机

1. `beginOpen()` 先 `pixmap = null` 并清空 `sourceThumbPath` → 画布立刻走「空白」分支。
2. 紧接着（同一同步段）写入新项目的 `thumb.jpg` 路径 → 下一次 UI 刷新进入占位分支
   （**不等待** `loadProject` 的 await，也不等待 `prepareImage` 的同步解码）。
3. 分支优先级：`pixmap != null`（真帧）→ `renderState === 'failed'`（错误）→ 缩略图占位 →
   空白。失败态永远优先，不会被占位盖住；`id.length === 0`（内置样张）没有 thumb，保持空白。
4. 首帧到达时 VM 把 `pixmap` 置为非 null（`vm.boot` → 首帧回调），`if/else` 分支切换：
   占位 `Image` 移除、真帧 `Image` 插入，两者都带 250 ms OPACITY transition，因此是淡入淡出，
   无位移（符合 §1.4）。
5. **与 `developingOverlay()` 的关系**：覆盖层仍只在 `vm.developingNow` 为真时挂在 `Stack`
   末尾（画布之后），判据与文案完全未改；占位 `Image` 在它下层，不遮挡「显影中」进度。
   本改动不新增/修改任何 loading 文案或状态机。
6. **与 `renderingLocked()` 的关系**：`renderingLocked()` 只返回 `vm.developingNow`（VM 状态），
   用于手势/交互门禁；它是 VM 字段，不读画布节点。占位 `Image` 没有任何手势、没有设置
   `hitTestBehavior`，也不参与 `open`/`boot` 的 job 作废逻辑，因此不会改变锁的取值与时机。

### 预期收益与风险

- 体感首画面：3528 ms → **~300 ms**（只等一次 `fs.accessSync` + 解码 1–2 MB 缩略图）；
  引擎首帧耗时 **0 变化**（完全不动引擎路径）。
- 风险：
  1. 缩略图是 8bit JPEG（可能被裁切/降采样），与最终成片构图可能有差异；用模糊 8 + 45%
     不透明度弱化，仍可能在替换瞬间有轻微「跳变」（构图不同时）。可接受，因为同时有显影进度。
  2. 旧项目若 `thumb.jpg` 缺失 → 占位不出现，回落空白（与改前一致，不会报错）。
  3. 占位按视口 `Contain` 铺满，不跟随用户当前缩放/平移（此时通常尚未交互）；若将来
     `beginOpen` 后立即恢复上次视口，需要把同一变换套到占位图上（本轮未做）。

---

## C 池 trim 策略：只救重开

### 位置与改法

| file:line | 改法 |
|---|---|
| `engine-ohos/upstream/engine/src/pipeline/engine.cpp:299` | `spk_engine` 新增 `bool pool_keep = true;`（默认保留池），注释说明同尺寸 close→open 的 773 MB 是马上要复用的热池。 |
| `engine-ohos/upstream/engine/src/pipeline/engine.cpp:856` | `trim = engine->pool_keep ? frame_changed : (previous_session_gone || frame_changed);`——保留池时**只有画幅真的变了**才 trim；同尺寸 close→open 的 `previous_session_gone` 不再触发。 |
| `engine-ohos/upstream/engine/src/pipeline/engine.cpp:2450` | `spk_session_release` 末尾：`if (last && engine->gpu && !engine->pool_keep) engine->gpu->trim_pool(0);`——默认不 trim（其余语义不变：仍从 `sessions` 摘除、`delete session`、`last` 判定保留）。 |
| `engine-ohos/upstream/engine/src/pipeline/engine.cpp:2457` | 新增 `size_t spk_trim_pool(spk_engine*)`：`trim_pool(0)` 并返回释放字节数。 |
| `engine-ohos/upstream/engine/include/spektrafilm/spk_engine.h:381` | 声明 `size_t spk_trim_pool(spk_engine* engine);`。 |
| `app/entry/src/main/cpp/napi_init.cpp:1721` / `:2090` | napi `TrimPool()` → `{ok, freed_bytes, ms}`，注册表 `trimPool`。 |
| `app/entry/src/main/cpp/types/liblatent/Index.d.ts:50,126` | `trimPool: () => string`。 |
| `app/entry/src/main/ets/services/engineService.ets:416-421` | `@Concurrent trimPoolTask` + `trimPool()`，走 taskpool。 |
| `app/entry/src/main/ets/pages/S2Editor.ets:1163-1175` | `finishLeave()`：`closeSession()` 之后 fire-and-forget `trimPool().catch(...)` 再 `router.back()`，不阻塞返回动画。 |

**trim 语义**：`trim_pool(0)` 只释放 `refs == 0` 的池内平面（gpu.hpp 契约），所以
「先 closeSession 再 trim」是安全的；`spk_session_release` 不再 trim 不改变任何句柄
生命周期，只改变「空闲页归谁保管」。画幅变化仍会 trim（`frame_changed`），避免大池在
换画幅后长期占着。

### 等价性与单测

- 数值/渲染结果：**零变化**（只影响空闲缓冲是否保留；转换与 kernel 未动）。
- C++ 侧验证（本轮禁止完整构建，故做编译级验证 + 现有测试）：
  - `clang++ --target=aarch64-linux-ohos --sysroot=<OHOS NDK> -std=c++20 -fsyntax-only ... src/pipeline/engine.cpp`
    → 通过（仅 2 条既有的 `-Wreturn-type-c-linkage` 警告：`medium_probe_params` / `side_json`）。
  - `napi_init.cpp` 同参数 `-fsyntax-only` → **0 error / 0 warning**。
  - `bash engine-ohos/tests/linear_lut/run.sh` → 16 passed, 0 failed。
  - `bash engine-ohos/tests/arkts/run.sh` → **28 passed, 0 failed, ALL OK**。
  - `python engine-ohos/scripts/check-ui-compliance.py` → PASS（48 处图标 FAIL 0）。
- 现有 C++/probe 断言检索结论：`upstream/engine/tests/pool_invariants.py` 断言的是
  `live_bytes == 0`（活句柄），与池是否保留无关；`idle_trim.py` 是 **Metal** 后端的定时
  trim 探针（`metal_gpu.cpp` 的 `idle_trim_seconds`），Vulkan 没有该定时器，不受本次改动
  影响。没有 C++ 单测断言「session_release 必须 trim」。

### 省掉的是哪一段（对应 950 ms 的来源）

方案里 950 ms 的拆解：保留池 = 773 MB 常驻显存，首次触碰成本 `773 × 1.24 ms/MB ≈ 962 ms`
（真机实测 1.24 ms/MB，`qa_tmp/plan-first-frame.md`）。改前「回首页再进 / 撤销跨 prepared
重建」路径上：`spk_session_release` → `trim_pool(0)` 把 773 MB 全放掉 → 下一次同尺寸
`spk_open` 重新 mmap/首次写 → 重付 ~962 ms。改后：`close` 不 trim，下一次 `open` 的
`frame_changed == false` 也**不 trim**，池直接复用 → 该段 **~950 ms 归零**（重开首帧）。
注意：C 对**首次**打开收益为 0（池本来就是空的），只救重开。

### 预期收益与风险

- 重开（撤销到 prepared 重建、退出再进同尺寸项目）：**−950 ms 量级**；首次打开：0。
- 风险：
  1. **池常驻**：编辑期间 773 MB（16 MP）不归还；Vulkan 后端无内存压力回调，只能靠
     `finishLeave()` 的 `trimPool`。若进程被杀/崩溃则随进程释放，无泄漏。
  2. `finishLeave` 是 fire-and-forget：若 `trimPool` 失败（或页面被并发重建），池会留到
     下次离场；已有 `.catch` 兜底，不影响功能。
  3. 若将来出现「编辑器内切到别的项目但同尺寸」路径，池会跨项目保留——这正是目标行为
     （同尺寸即复用），但峰值内存会比改前高 773 MB。真机低内存（≤6 GB）需观察 OOM 日志。
  4. `pool_keep` 无运行时开关（默认 true）；回退只需把该字段改 false（napi/App 侧无需改）。

---

## 门禁结果汇总

| 命令 | 结果 |
|---|---|
| `bash engine-ohos/tests/linear_lut/run.sh` | 16 passed, 0 failed；sha256 `ad3f8b3d…f3771b` 新旧一致 |
| `bash engine-ohos/tests/arkts/run.sh` | 28 passed, 0 failed (`ALL OK`) |
| `python engine-ohos/scripts/check-ui-compliance.py` | PASS（48 图标 FAIL 0） |
| `clang++ -fsyntax-only`（engine.cpp / napi_init.cpp） | 0 error（engine 仅 2 条既有警告） |

未跑：`verify-release.sh <hap> --submit`、`check-invisibles.py`、`check-fr-table.py`——本轮
不构建正式包，且 `app.json5` 版本号未动（单一写入者规则，交由收口代理）。

## 结论（6 行）

- A 完成：持久线性缓冲 + `alloc_ms`/`fill_ms` 拆分日志，宿主单测逐位等价（sha256 `ad3f8b3d…f3771b`）。
- F 完成：缩略图占位在 `beginOpen` 后即挂上，首帧到达 250 ms 淡入替换，loading 覆盖层语义未改。
- C 完成：默认保留池，`close/open` 同尺寸不 trim，离场 `finishLeave` 显式 `trimPool`。
- 逐位等价：A 的 `_into`（含复用脏缓冲、非对齐 dst）与旧 `resize` 路径 memcmp/sha256 全同；单测 linear_lut 16/16 + arkts 28/28 + UI 合规 PASS。
- 预期首帧：首次 ~3.1–3.4 s（A −150~450 ms，待真机 `alloc_ms` 复核），体感首画面 ~300 ms，重开 −950 ms 量级。
- 遗留风险：A 193 MB 常驻、C 池 773 MB 常驻（依赖离场 trim）、占位与成片构图可能轻微跳变，均需真机复核。
