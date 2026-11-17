# M7 Stage B（部分）：`spk_overscan_canvas` kernel 移植

- 日期：2026-11-03
- 上游基线：`engine-ohos/upstream/engine`（`4e4a5e9` + `0001-P-06` + `0002-P-01` + `0003-P-02` + `0004-P-03a`）
- 补丁：`engine-ohos/patches/0005-P-03b-overscan-canvas-kernel.patch`（3 文件，+241/−1）
- 阶段定位：`doc/05-开发文档/19-M7-overscan实施计划.md` §5「Stage B / stage 11」的**第一半**
  （kernel ① 画布合成）。kernel ② `spk_overscan_add_mask` 属 Stage C，未做。

---

## 0 这一版做到了什么、没做到什么

| | 状态 |
|---|---|
| `spk_overscan_canvas` 的 GLSL 450 实现 | ✅ 逐行直译 `overscan.metal:144-206` + 8 个 helper（`:39-142`） |
| 编译成 SPIR-V（37 个） | ✅ `spk_overscan_canvas.spv` 29,276 B |
| 引擎表 / CMake / 构建脚本三处登记 | ✅ 36 → 37 |
| App rawfile 与 `EXPECTED_FILES` 对齐 | ✅ 75 → 76，HAP 内 37 个 `.spv` |
| arm64 引擎与 HAP 构建 | ✅ 均通过 |
| **画布真的能出图** | ❌ **不能**。`node_overscan` 里画布 buffer 的分配、`spk_overscan_canvas` 的 dispatch 参数装配在 Stage A 只解封到「几何」，真正把 canvas 交给 GPU 的那段（`overscan.cpp:2250-2264`）依赖 `L.valid` 且 `L.canvas_w/h > 0`——stage 10 在真机上还没跑过，`L.valid` 未被证实为真 |
| 真机任何验证 | ❌ 设备 2026-11-03 08:02 起 `hdc list targets` 恒为 `[Empty]` |

**一句话**：kernel 写好了、编出来了、登记齐了，但**没有一行真机证据**。这一版的价值是「把 Stage B 的一半从 0 变成可编译可链接」，不是「overscan 能用了」。

---

## 1 移植方法：直译，不改语义

源：`engine-ohos/upstream/engine/src/shaders/overscan.metal`
- kernel：`:144-206`
- helper：`canvas_to_film`(`:39-43`)、`hash_u`(`:45-48`)、`hash_f`(`:49`)、`value_noise`(`:50-55`)、`sd_quad`(`:58-80`)、`gate_sdf`(`:82-120`)、`penumbra`(`:122-126`)、`sample_frame`(`:128-142`)

目标：`engine-ohos/upstream/engine/src/shaders/vulkan/spk_overscan_canvas.comp`（238 行）

### 逐条对照的翻译决策

| Metal | GLSL 450 | 为什么 |
|---|---|---|
| `enum : uint { P_CW = 0, … }` | `const uint P_CW = 0u, …;` + `#define P(i) p.value[i]` | GLSL 没有 `device const float*` 形参，helper 直接读文件级 binding |
| `float2` / `float3` | `vec2` / `vec3` | — |
| `saturate(x)` | 不用（本 kernel 内源文件也没用） | GLSL 无此内建 |
| `fabs` / `length` / `mix` / `clamp` / `smoothstep` / `asin` / `exp` | 同名 | 语义一致 |
| `M_PI_F` | `const float kPi = 3.14159265358979323846;` | GLSL 无 `M_PI_F` |
| `device const float* q = P + P_Q + kQStride * k;` | `const uint q = P_Q + kQStride * k;` 传索引，`sd_quad(pt, base)` 内部取 8 个分量 | 同上 |
| `uint3 tid [[thread_position_in_grid]]`，`i = tid.x` | `i = spk_global_index()` | **必须**：`vulkan_gpu.cpp` 把超过 `maxComputeWorkGroupCount[0]` 的 dispatch 折成多行 workgroup，直接用 `gl_GlobalInvocationID.x` 会让第二行重复第一行 |
| `float2 v[4] = {...}` | `vec2 v[4] = vec2[4](...)` | GLSL 数组构造语法 |
| `float2(…)` 构造 | `vec2(…)` | — |

### 刻意**没有**改的地方

1. **hash 保持 lowbias32 原样**（`0x7feb352d` / `0x846ca68b`）。不要为了「和 `spk_rng.glsl` 统一」换 Philox——那会改变每一个齿孔的形状与位置。
2. **`penumbra()` 仍是解析面积**（圆盘被直边切割的受光比例），不是高斯。高斯有真实半影没有的尾巴。
3. **所有 `int`/`uint` 截断原样保留**（`uint(P[P_CW])`、`int(P[P_CW])`）。宿主 bbox 已保证非负，没有加自己的 `clamp`。
4. **没有加 `precise`**，也没有开 fast-math。overscan 的算法不依赖 `precise`（不像 `spk_rng.glsl:35-55`），而 Maleoon 驱动不一定尊重它。
5. **循环上界用 `P[P_N_LEAKS]` / `P[P_N_Q]` 的真实计数**（Metal 版即如此，`:194-201`），不是写死 12 / 8。

---

## 2 登记点（4 处，漏一处就 `find_kernel` 返回 nullptr）

| 位置 | 改动 |
|---|---|
| `src/gpu/vulkan_gpu.cpp:96` | `{"spk_overscan_canvas", 4, kWorkgroup},` |
| `CMakeLists.txt:147` | kernel 列表末尾追加 `spk_overscan_canvas`（36 → 37） |
| `engine-ohos/scripts/build-engine.sh:147` | 断言 `spv_count == "36"` → `"37"` |
| `engine-ohos/scripts/build-hap.sh:63` | `EXPECTED_SPV=36` → `37`（`EXPECTED_RAW=39+37=76` 自动跟随） |
| `app/entry/src/main/ets/services/resourceService.ets:24` | `EXPECTED_FILES = 75` → `76` |

binding 数 4 与宿主 `overscan.cpp:2261-2264` 的四个参数一一对应：
`gpu::Arg::buf(in.buf)` / `gpu::Arg::buf(pb)` / `gpu::Arg::inline_bytes(n, 1)` / `gpu::Arg::buf(canvas.buf)`。

---

## 3 构建证据

```
glslang_validator -V --target-env vulkan1.0 -o ovc.spv spk_overscan_canvas.comp
→ 29,276 B（单独编译通过，0 error 0 warning）

bash engine-ohos/scripts/build-engine.sh
→ build-verify/arm64/engine/resources/vulkan/spk_overscan_canvas.spv  29276 B  31029e28
→ SPIR-V: 37 个
→ ==> 完成

hvigor assembleHap
→ BUILD SUCCESSFUL in 8 s 121 ms
→ unzip -l … | grep -c "spk/vulkan/" = 37
→ engine-ohos/dist/LATENT-v0.5.1-arm64-sign.hap  19,899,727 B
```

`app/AppScope/app.json5`：`versionCode 510`、`versionName "0.5.1"`。

---

## 4 补丁独立复核

`0005` 是**三文件**补丁（`CMakeLists.txt` 一行替换、`vulkan_gpu.cpp` 一行插入、`.comp` 新文件 238 行）。
复核方法：把工作树里两处改动逆向还原成「post-0004」状态（`C:/tmp/sbbase`），在干净目录里 `patch -p1 --binary`：

```
patching file CMakeLists.txt
patching file src/gpu/vulkan_gpu.cpp
Hunk #1 succeeded at 93 with fuzz 1.
patching file src/shaders/vulkan/spk_overscan_canvas.comp
→ 三个文件与工作树 diff -q 全部一致 → APPLY IDENTICAL
```

**行尾约定（踩过的坑，别再踩）**：仓库里 `.comp` / `.metal` 是 **LF**，`.cpp` / `CMakeLists.txt` 是 **CRLF**。
`diff -u` 在 MSYS 下会把 CRLF 文件的上下文行输出成 LF，`git apply` 又会按 `core.autocrlf` 二次转换，
两边都不对。`0005` 是**手工按行尾分段落**生成的：前两个 hunk 用 CRLF，新文件 hunk 用 LF。
用 `patch -p1 --binary` 验证，不要用 `git apply`。

---

## 5 未验证（这是本文件最重要的一节）

以下全部**没有跑过**，因为设备不可用：

1. `spk_render("live")` 在 `overscan_active:true` 下返回 0，且输出尺寸 == `canvas_w × canvas_h`。
2. 画幅内部（离片门 ≥ 0.3 mm）与关闭 overscan 的同参数渲染，逐像素平均绝对差 < 1e-3。
3. 孔边缘过渡宽度中位数 ∈ [35, 75] µm、最小值 ≥ 30 µm、样本数 ≥ 12；孔外 0.25–0.45 mm 内 `rim.min() ≥ 0.5`。
4. 同 seed 两次渲染逐字节相同。
5. live 档（1600 长边）≤ 25 ms。
6. stage 10 的 7 组几何断言（连这个都还没跑）。

**风险提示**：`penumbra()` 的值域是 [0,1]，Maleoon 的 `asin`/`exp` 精度可能让边缘出现 ±1 LSB 条带。
如果真机出现，先看「同 seed 两次是否位相同」——位相同说明是确定的量化，不是驱动抖动。

---

## 6 回滚

```
cd engine-ohos/upstream/engine
patch -p1 -R --binary < ../../patches/0005-P-03b-overscan-canvas-kernel.patch
```

然后把 `build-engine.sh` / `build-hap.sh` / `resourceService.ets` 的 37/76 改回 36/75，
并删掉 `app/.../rawfile/spk/vulkan/spk_overscan_canvas.spv`。

---

## 7 下一步（Stage B 的后半）

1. **真机跑 stage 10**（`latent-probe-v7-arm64-sign.hap`）——先证明 `L.valid` 与 pitch 对，否则画布 kernel 无从谈起。
2. 若 stage 10 通过：检查 `overscan.cpp:2250-2264` 的画布分配与 dispatch 是否已完整（Stage A 未动这段，理论上已可用），补 `stage 11` 断言。
3. Stage C：`spk_overscan_add_mask` + `ovs_rasterise` 的 coverage 光栅器（`19-…md` §5 Stage C）。
