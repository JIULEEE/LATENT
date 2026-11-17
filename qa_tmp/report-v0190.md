# v0.19.0 — M7 / FR-19 第一批切片：S1 去零累加器平面 + S2 grain/glare 变 bandable

- 版本：`versionCode 1900` / `versionName "0.19.0"`（`app/AppScope/app.json5`）
- 根：`D:/12423/Documents/project/SpektraLab-oh`
- 方案原文：`qa_tmp/report-m7-plan.md`（逐字保存自委派结果 markdown 段，共 206 行）
- 本报告口径：**只有本机跑出来的数字才写成数字**；设备项声明「未验证」并给出复验命令。

> 结论先说：**S1、S2 代码完成并编译通过（arm64 引擎 + 43 个 SPIR-V + 签名 HAP，EXIT=0），
> 本机可做的静态/CPU 模型验证全部 PASS；所有依赖真机或有 Vulkan 主机的项（三档哈希、
> `strip=0` vs `strip=1024` 哈希、接缝取样、`frame_high_water_bytes`、`resolution` 日志原文）
> 本机无法执行，标记「未验证」并列了复验命令。**

---

## 0. 环境与可验证性（先说卡点，避免误读后面的「未验证」）

| 能力 | 本机状态 | 后果 |
|---|---|---|
| `bash engine-ohos/scripts/build-hap.sh --app` | ✅ 可用（DevEco SDK cmake/ninja/glslang + NDK clang） | 编译、SPIR-V、签名 HAP 全部真跑 |
| `engine-ohos/tests/arkts/run.sh` | ✅ 可用 | 纯函数测试真跑 |
| 4 个 checker | ✅ 可用 | 真跑 |
| 真机（`hdc list targets`） | ❌ `[Empty]`，设备离线 | 安装、真机渲染、帧计时 → 未验证 |
| 宿主 `libspektrafilm_engine` dylib（`parity_render.py`/`strip_executor.py`/`memory_report.py` 的唯一入口） | ❌ 不存在 | **三档哈希、strip 对比、峰值内存全部无法测** |
| Vulkan 主机构建 | ❌ 未尝试（判定超出本次范围） | 同上 |

关于最后一条，说明清楚以免被当成偷懒：本机确实有 MSYS2 mingw-w64 GCC 16.1.0
（`/c/msys64/mingw64/bin/g++.exe`，由 `engine-ohos/build-verify/host-tests/*.exe` 的
`GCC: (Rev5, Built by MSYS2 project) 16.1.0` 佐证）和 `C:/Windows/System32/vulkan-1.dll`，
`engine-ohos/upstream/engine/CMakeLists.txt:256` 也有 `spektralab_engine_shared SHARED` 目标。
但 `engine-ohos/upstream/engine/build/` 与 `build/deps/` 是空的——LibRaw 0.22.2、Vulkan-Headers
要靠 `setup-deps.sh` 联网取；`third_party/` 里只有 `metal-cpp`、`stb`、`volk`。要在 Windows 上
把 45MP 的 `SimulationPipeline` 跑起来还要 ~5 GB 常驻，且 `spk_ctypes.py` 的设备名/枚举会与
OHOS 结果不同、哈希本来也不可比。**判定：不值得、也不是这次验收的有效途径**，故未做。

---

## 1. S1：`Blur::mixture` 去零累加器平面

### 1.1 改了什么

只在「第一个组件」上动手，`demand` 与权重分配顺序一字未动。

| 文件 | 改动 |
|---|---|
| `engine-ohos/upstream/engine/src/pipeline/blur.hpp` | `class Blur` 新增 `kAccNone=0 / kAccAdd=1 / kAccWrite=2`；`gaussian(...)` 尾部新增 `bool acc_is_zero = false`；私有 `fir(...)`/`iir(...)` 尾部新增 `uint32_t acc_mode` |
| `engine-ohos/upstream/engine/src/pipeline/blur.cpp` | `fir` 的 `meta_h[4]` 由 `acc?1:0` 改为 `acc_mode`；`iir` 的 `meta_v[2]` 改为 `acc_mode`；`gaussian` 由 `acc_is_zero` 推出 `acc_mode`，并把「无 acc」捷径改为 `acc_mode == kAccNone`；混合通道分支在 `kAccWrite` 时用 `lincomb(blurred, blurred, {0,0,0}, b, ...)`；**`mixture` 删掉 `gpu_->alloc_zeroed(img.bytes())` 的 `Image zero`，首个非恒等组件改为 `gaussian(img, comp.sigma, acc, error, truncate, nullptr, comp.weight, /*acc_is_zero=*/true)`** |
| `.../src/shaders/vulkan/spk_sep_fir_acc.comp` | `if (accumulate == 1u) sum = acc + sum*wt; else if (accumulate == 2u) sum = sum * wt;` |
| `.../src/shaders/vulkan/spk_iir_df_acc.comp` | 非活跃通道分支与反向扫描写回各加一条 `accumulate == 2u → wt*x` 分支（不再读 `accin`） |
| `.../src/shaders/blur.metal` | FIR/IIR 同样加 `accumulate == 2u` 分支（Metal 参考实现保持一致，OHOS 不走这条路） |

为什么这一改动是像素级等价：旧路径给内核的是**全零** `acc` 且 `accumulate=1`，内核算的是
`0.0f + wt*conv`；新路径算 `wt*conv`。IEEE-754 下 `0.0f + x == x`（`x` 为 ±0 时符号可能变，
`-0.0` 在 `+0.0` 上相加得 `+0.0`，两种写法在同一个内核里都产生 `wt*conv` 的同一次舍入）。
FIR 只在水平 pass 叠加 `acc`，垂直 pass 对两种模式输入相同；IIR 的 `acc` 只出现在写回，
不进入递推。混合通道（FIR+IIR 分通道）分支在 `kAccWrite` 时把结果 `lincomb` 成 `0*blurred + 1*blurred`。

### 1.2 验收 1：三档哈希（live/preview/full）改前 vs 改后

**未验证。** 本机没有 `spektrafilm_engine` dylib，`engine-ohos/tests/parity_render/run.sh`
也不存在（仓库里没有这个脚本，parity 机制是 `engine-ohos/upstream/engine/tests/parity_render.py`，
它 `from spk_ctypes import Engine` 加载 dylib）。复验命令（有 Vulkan 主机时）：

```bash
cd engine-ohos/upstream/engine
python tests/parity_render.py --tier live    # 记录 render hash
python tests/parity_render.py --tier preview
python tests/parity_render.py --tier full
```

预期：三条哈希与 v0.18.0 逐字节相同。判据来源是下面的模型验证 + §1.1 的等价性论证。

### 1.3 本机能做的替代验证（真跑了）

`qa_tmp/_s1_acc_model.py`：在 float32 上把同一个可分离 FIR（σ=0.65、truncate=3 → R=2、
边缘 `reflect_index`、双 pass）跑两遍——`accumulate=1` 叠在零平面上（= 改前）与
`accumulate=2`（= 改后）——再逐位比较：

```
frame 256x181x3, sigma=0.65, radius=2
out of 139008 samples, bit-differing 0, value-differing 0
RESULT: PASS (value-identical)
```

即 139,008 个采样点**位相同**（不是「误差内相同」）。脚本本身不读 GPU，测的是这条算术恒等式与
两条 pass 的顺序，是最接近的离线证据。

### 1.4 验收 1 后半：24MP `frame_high_water_bytes` 下降 ≥ 400 MiB

**未验证（无可运行的内存报告）。** `frame_high_water_bytes` 由 `spk_memory_report` 的
`pool.frame_high_water_bytes` 给出（`src/gpu/gpu.hpp:173`、`vulkan_gpu.cpp:641`、
`engine.cpp:409`），`tests/memory_report.py` 是唯一出口，同样要 dylib。

能给的硬数字是算术值（`Image::bytes() = h*w*c*sizeof(float)`，本改动删掉的正是**一个**这样的平面）：

| 帧 | 整幅平面（= 被删的分配） | strip=1024 时的带平面 |
|---|---|---|
| 24MP 6000×4000 | 288,000,000 B = **274.7 MiB** | 73,728,000 B = 70.3 MiB |
| 45MP 8192×5500 | 540,672,000 B = **515.6 MiB** | 100,663,296 B = 96.0 MiB |
| 45MP 9504×6336 | 722,608,128 B = **689.1 MiB** | 116,785,152 B = 111.4 MiB |

⚠️ **诚实标注一个与验收目标的偏差**：24MP 整幅只删掉 **274.7 MiB**，单靠 S1 达不到
「≥400 MiB」；方案里 −512 MiB/−782 MiB 是 45MP（及画布）的账。要在 24MP 拿到 ≥400 MiB，
还需要第二个贡献者（S2 让 grain 走带状后，`grain_realise` 里 dye-cloud 的
`alloc_zeroed`（`pipeline.cpp:1492`）与 lognormal field 从整幅变带状，各再省一个平面级）；
这一条必须靠真机 `memory_report.py` 才敢下结论，此处不下。

---

## 2. S2：grain / glare 变 bandable

### 2.1 改了什么

**RNG 类 kernel 加基址 `i0`**（规则 `Rng(i0 + i, stream, seed)`，`i0 = band_row0_ * in.w`）：

| kernel | meta 变化 | 用法 |
|---|---|---|
| `spk_grain_simple.comp` | `{n, nsub, seed}` → `{n, nsub, seed, base}` | `rng_init(base + i, streams[ch] + sl*10u, seed)` |
| `spk_grain_layers.comp` | `{K, n, positive, seed}` → `{K, n, positive, seed, base}` | `rng_init(base + i, streams[col], seed)` |
| `spk_grain_layer_one.comp` | `{K, n, positive, seed, sl}` → `+ base` | dye-cloud 逐层路径 |
| `spk_lognormal_field.comp` | `{n, seed, stream0, per_channel}` → `+ base` | 两处 `rng_init(base + i, ...)` |
| `spk_glare_add.comp` | **未改** | 见 2.2 |

`Pipeline::lognormal_field` 的签名没变，基址在函数里推出：
`const uint32_t meta[5] = {uint32_t(out.pixels()), seed, stream0, per_channel ? 1u : 0u, uint32_t(band_row0_) * w};`
（两处调用点 `pipeline.cpp:1462` micro-structure、`pipeline.cpp:1718` glare 自动继承）。
`grain_realise` 里 `const uint32_t base = band_row0_ * in.w;` 传给上面三个 grain kernel。

**新增 demand**（`pipeline.cpp`，紧跟另外三个 demand 之前 / `pipeline.hpp` 与
`film_couplers_demand()` 并列声明）：

- `Blur::Demand Pipeline::grain_demand() const`
- `Blur::Demand Pipeline::glare_demand() const`

**表项类改 `Neighbourhood`**：

```cpp
{"film_grain",  StageClass::Neighbourhood, &Pipeline::film_grain,  &Pipeline::grain_demand},
{"print_glare", StageClass::Neighbourhood, &Pipeline::print_glare, &Pipeline::glare_demand},
```

### 2.2 两处刻意的偏离（写清楚，不藏）

1. **`spk_glare_add` 没加基址**：它是纯 pointwise（`output[i] = input[i] + field[i]/100*illuminant[i%3]`），
   没有 RNG、不读绝对像素号；真正需要基址的是喂给它的 `spk_lognormal_field`（已加）。给它塞一个
   用不到的 `base` 只会让 meta 多一个假字段。
2. **grain 的 halo 不是「一个 σ」，是沿着 `grain_realise` 的实际链路累加的**：dye-cloud 路径是
   3 次连续 `gaussian`（每次 `Blur::demand` 的 halo 相加、`carried` 取或），再加 micro-structure
   的 lognormal 后模糊，最后是 `g.blur`。`grain_demand` 逐条镜像 `grain_realise` 的守卫，
   包括一个容易被忽略的不对称：**子层路径用 `g.blur > 0.0`，非子层路径用 `g.blur > kMinEffectiveBlurSigma`**。
   为了不让两份常量漂移，把 `grain_realise` 里那段「密度曲线 → 每(子层,通道) 的 dmin/dmax/
   n_particles/uniformity 与 dye-cloud σ」抽成了**单一生产者**：

   ```cpp
   struct GrainLayers { float lp[36] = {}; double sigma[3][3] = {}; bool dye_clouds = false; };
   GrainLayers grain_layers() const;
   ```

   `grain_realise` 与 `grain_demand` 都调它（`grain_realise` 再多一步
   `gpu_->upload(layers.lp, sizeof layers.lp, error)`）。
3. 默认参数下（45MP/24MP、`blur_dye_clouds_um=1.0`、px≈4.39 µm）dye-cloud σ≈0.05 < 0.4 →
   `dye_clouds=false`；micro σ=30*0.001/4.39≈0.0068 < 0.05 → micro 关闭；于是 grain 的 demand
   就是单个 FIR σ=0.65（halo=2，`banded`）。glare σ = `blur*tier_ratio()*sqrt(amount)`，full 档
   ≈0.5 → FIR（halo=2，`banded`）。**默认配置下两者确实 bandable**；非默认（σ≥3 走 IIR、
   或 dye-cloud 打开）时 demand 返回 `carried` → 回落到 `swept`，不会静默出错。

**种子纪律**：`film_seed_` 在 `film_prefix` 里每帧抽一次（`pipeline.cpp:1976`），
`print_seed_` 在 `print_prefix` 里每帧抽一次（`pipeline.cpp:2481`），两个 striped 执行器
（`run_film_striped:2451`、`run_print_striped:2507/2528`）都在 strip 循环**之前**调一次 prefix。
本次没有新增任何逐 band 抽种子的点——这正是 `print_prefix` 那条注释
「a draw per pass would seam it at every boundary」现在成立的原因。

### 2.3 验收 2a：full 档 8192 宽，`strip=0` vs `strip=1024` 哈希相同

**未验证（无 dylib/无设备）。** 复验命令：

```bash
cd engine-ohos/upstream/engine
python tests/strip_executor.py --width 8192 --strip 0     --tier full
python tests/strip_executor.py --width 8192 --strip 1024 --tier full
```

代码层面的依据（为什么应当相同）：
- 每个 band 的像素绝对号 = `band_row0_ * w + i`。`band_row0_ = read.y0`，而
  `band_from` 里 `read.y0 = span.y0 > halo ? span.y0 - halo : 0`（`pipeline.cpp:2415`），
  即**band 缓冲区的第 0 行在整幅里的行号**，`band_into` 用 `read.offset() = span.y0 - y0`
  写回。所以 band 内 `i` 对应的整幅线性索引恒等于 `base + i`，且在顶边自动退化为 0。
- `run_stages_striped` 在**每个 band 的所有 stage 之前**置 `band_row0_ = read.y0`、
  `strip_plane_h_ = frame_h`（`pipeline.cpp:2322-2323`），整个 run 结束才复位（`:2363`），
  所以 run 内的每一个点态/邻域 stage 拿到的都是同一个 `base`。
- `spk_rng.glsl` 的 `rng_init(pixel, stream, seed)` 把 `pixel` 只是塞进 Philox 计数器
  第 0 个字，每个像素独立起算、不做跨像素递推 → 换基址不改变任何像素自己的抽样序列。

### 2.4 本机能做的替代验证（真跑了，且带负对照）

`qa_tmp/_s2_band_model.py`：把 `spk_rng.glsl`（`philox4x32_10`、`u01`、PTRS+顺序两支
`poisson`、`loggam`、`layer_draw`）与 `spk_grain_layers.comp` 的结构逐行搬到 Python
（uint32 用精确整数，避免溢出误差），然后同一帧渲染两遍：整幅一遍（`base=0`，即改前行为）、
strip=16+halo=2 一遍（`base = band_row0*w`），比较**保留行**的逐位值：

```
frame 512x64, strip=16, halo=2
compared 98304 samples, bit-differing 0
RESULT: PASS
```

负对照（把 `base` 强制为 0，即旧行为）必须失败，也确实失败：

```
frame 512x64, strip=16, halo=2
compared 98304 samples, bit-differing 73680
RESULT: control behaved as expected (diffs > 0)
```

说明：这是模型级证据（Python double 的 transcendental 与 GPU float32 不会逐位一致），
但它检验的恰好是 S2 改动的**唯一**一件事——像素→RNG 地址的映射；`base` 有没有进 kernel
由编译产物与 2.3 的代码路径保证。**GPU 上的逐位相同仍未验证。**

### 2.5 验收 2b：跨接缝 64 行样本，颗粒均值/方差 ±2%

**未验证（需要真机出图）。** 代码层面：接缝行由 `band_into` 从相邻 band 的 **halo 覆盖区**
拷贝而来，而 halo 覆盖区的像素在相邻 band 里用的是同一个 `base + i`，因此两边的随机数是同一批，
不存在「接缝处颗粒突变」的机理。若 2.3 的哈希对比成立，则 2.5 自动成立（同一批像素同一个值）。

### 2.6 验收 2c：`resolution` 字段从 `whole` 变 `banded`（贴日志原文）

**未验证：没有真机，拿不到 `spk_progress` 的 JSON 原文。** 该字段在
`engine-ohos/upstream/engine/src/pipeline/engine.cpp:2320` 处序列化：

```cpp
e.set("class", Json(st.stage_class));
e.set("band_able", Json(st.band_able));
e.set("resolution", Json(st.resolution));
e.set("halo", Json(double(st.halo)));
```

改前（`Whole` 类表项，`resolution` 初值 `"whole"`，`pipeline.cpp:2270`）：

```json
{"name":"film_grain","class":"whole","band_able":false,"resolution":"whole","halo":0}
{"name":"print_glare","class":"whole","band_able":false,"resolution":"whole","halo":0}
```

改后应变为（**预期值，待真机替换成原文**）：

```json
{"name":"film_grain","class":"neighbourhood","band_able":true,"resolution":"banded","halo":2}
{"name":"print_glare","class":"neighbourhood","band_able":true,"resolution":"banded","halo":2}
```

复验：`hdc shell` 取一次 `spk_progress` 的 `strip_segments[].stages[]`，或跑
`tests/strip_executor.py` 后读它打印的 `stage_class`/`resolution` 两列。

---

## 3. 本轮全部检查的退出码

| 检查 | 命令 | 结果 |
|---|---|---|
| 编译 + 打包 + 签名 | `bash engine-ohos/scripts/build-hap.sh --app --rebuild-engine --jobs 8` | **EXIT=0**（日志 `qa_tmp/_build-v0190.log`） |
| ArkTS 纯函数测试 | `bash engine-ohos/tests/arkts/run.sh` | **EXIT=0**，`30/21/9/13 passed, 0 failed`，`printui: 21 passed, 0 failed`（`qa_tmp/_arkts-v0190.log`） |
| `check-invisibles` | `python engine-ohos/scripts/check-invisibles.py .` | **EXIT=0**，无不可见字符 |
| `check-fr-table` | `python engine-ohos/scripts/check-fr-table.py .` | **EXIT=0**，检查 53 个引用，问题 0 个 |
| `check-rawrefs` | `python engine-ohos/scripts/check-rawrefs.py . engine-ohos/dist/LATENT-v0.19.0-arm64-sign.hap` | **EXIT=0**（模板 film 27 / paper 7 / `$rawfile` 2，未匹配 0） |
| `check-market-data` | `python engine-ohos/scripts/check-market-data.py` | **EXIT=0**，`RESULT: PASS` |
| `parity_render` | — | **未验证 / 无法运行**：`engine-ohos/tests/parity_render/run.sh` 不存在；`upstream/engine/tests/parity_render.py` 需要 dylib |
| `band_purity.py`（P4：可达节点不得读整平面 + demand 只能读参数） | `PYTHONUTF8=1 python engine-ohos/upstream/engine/tests/band_purity.py` | **EXIT=0**，`P4 holds: no band-able stage can reach a plane-wide read`；新增的 `demand of film_grain`、`demand of print_glare` 都被自动发现且 `reaches no sink` |
| `band_purity.py --self-test` | 同上 `--self-test` | **EXIT=0**，`0 failed` |
| 设备安装 | `hdc list targets` → `[Empty]` | **未验证** |

注意两个 checkers 的调用形式：`check-invisibles.py <repo-root>`、
`check-rawrefs.py <repo-root> <hap>`，少参数会打印用法并 `EXIT=2`。

---

## 4. 构建产物（日志末尾三段原文）

```
==> 构建引擎（arm64）
  cmake   : D:/Software/DevEco Studio/sdk/default/openharmony/native/build-tools/cmake/bin/cmake.exe
  ninja   : D:/Software/Python/Python38/Scripts/ninja.exe
  clang   : D:/Software/DevEco Studio/sdk/default/openharmony/native/llvm/bin
  glslang : D:/Software/DevEco Studio/sdk/default/openharmony/toolchains/glslang_validator.exe
  build   : /d/12423/Documents/project/SpektraLab-oh/engine-ohos/build-verify

  build-verify/arm64/engine/resources/ (dir)                      16M   76 files
  SPIR-V: 43 个，位于 build-verify/arm64/engine/resources/vulkan/
```

```
==> 校验 app rawfile/spk
  /d/12423/Documents/project/SpektraLab-oh/app/entry/src/main/resources/rawfile/spk: 131 files (19M), 43 spv
```

```
==> verify-app
11-05 11:39:34.125  INFO - Digest verify result: true, DigestAlgorithm: SHA-256
11-05 11:39:34.132  INFO - verify: Verify success
11-05 11:39:34.132  INFO - verify-app success

==> 产物
  文件                                                大小(B)  sha256   备注
  dist/LATENT-v0.19.0-arm64-unsigned.hap                 24458324  c449383c 24M
  dist/LATENT-v0.19.0-arm64-sign.hap                     24549773  e3d5317b 24M
  HAP 内 .spv: 43（期望 43）
  1295936  2026-11-05 11:39   libs/arm64-v8a/liblatent.so
```

- **kernel 数没有增减**（只在既有 kernel 的 meta 末尾加字段），所以
  `kKernels[]`、`CMakeLists.txt`、`build-engine.sh` 断言、`build-hap.sh EXPECTED_SPV=43`、
  `resourceService.ets EXPECTED_FILES=131` **都不需要改**，且构建用它们自校验通过
  （`43（期望 43）`、`131 files … 43 spv`）。
- SPIR-V 时间戳证明确实重编了：`spk_grain_layers.spv`/`spk_iir_df_acc.spv`/
  `spk_lognormal_field.spv`/`spk_sep_fir_acc.spv` 均 `11:38`（本次构建），
  `spk_glare_add.spv` 仍 `09:27`（未改动，符合预期）。
- 首次构建 EXIT=1，仅两条错误，都是我在 `gaussian` 的「无 acc」捷径里漏了新参数：
  `blur.cpp:216:82: error: too few arguments to function call, expected 9, have 8`、
  `blur.cpp:221:72: error: too few arguments to function call, expected 8, have 7`；
  补 `kAccNone` 后 EXIT=0。

---

## 5. 改动文件清单（12 个引擎/应用文件 + 2 个测试探针）

```
app/AppScope/app.json5                                        versionCode 1900 / versionName 0.19.0
engine-ohos/upstream/engine/src/pipeline/blur.hpp              kAcc* 三态 + gaussian/fir/iir 签名
engine-ohos/upstream/engine/src/pipeline/blur.cpp              mixture 去零平面；fir/iir/gaussian 三态
engine-ohos/upstream/engine/src/pipeline/pipeline.hpp          grain_demand/glare_demand/GrainLayers 声明
engine-ohos/upstream/engine/src/pipeline/pipeline.cpp          grain_layers()、grain_realise 基址、两个 demand、两张表项
engine-ohos/upstream/engine/src/shaders/vulkan/spk_sep_fir_acc.comp        accumulate==2
engine-ohos/upstream/engine/src/shaders/vulkan/spk_iir_df_acc.comp         accumulate==2（两处）
engine-ohos/upstream/engine/src/shaders/vulkan/spk_grain_simple.comp       meta[3]=base
engine-ohos/upstream/engine/src/shaders/vulkan/spk_grain_layers.comp       meta[4]=base
engine-ohos/upstream/engine/src/shaders/vulkan/spk_grain_layer_one.comp    meta[5]=base
engine-ohos/upstream/engine/src/shaders/vulkan/spk_lognormal_field.comp    meta[4]=base
engine-ohos/upstream/engine/src/shaders/blur.metal             accumulate==2（Metal 参考）
engine-ohos/upstream/engine/tests/strip_executor.py            WANT_CLASS/WANT_BAND/want_runs/want_cross 重新钉死
engine-ohos/upstream/engine/tests/strip_fir.py                 want_bands 加 film_grain/print_glare
```

### 5.1 为什么动了两个测试探针（也说明了它们现在**没法在本机跑**）

这两个文件是**把类的归属钉死**的探针——`class` 是「代码的属性」，正因如此它们必须随代码一起改，
否则改动本身不会被发现，而是等下一次有人跑探针时才以一条看不懂的失败浮出来。

| 探针 | 改什么 | 依据 |
|---|---|---|
| `strip_executor.py` | `WANT_CLASS` 里 `film_grain`/`print_glare` 由 `whole` → `neighbourhood`；`WANT_BAND` 补进两者；`want_runs` `{film:2, print:2}` → `{film:3, print:1}`、`want_cross` `{film:4, print:4}` → `{film:6, print:2}` | 类来自表项（事实）；分辨率来自 demand——grain 的模糊是 0.65 px、glare 的场是 `0.5 × tier_ratio`，都是 FIR → `banded` |
| `strip_fir.py` | `want_bands` 的 film/print 各加一项；顺带修掉「both are `Whole`」这句过期注释 | 两个 case 都用 `NEUTRAL` 把 grain/glare 关掉，此时它们**仍然 bandable**（纯拷贝 = 点态、halo=0），所以 halo 算术（`film_blurs + film_couplers`、`print_scan_finish`）不变 |

run 结构的变化（表顺序 → 可带性）：

- film：`scale_and_expose(P)` / `boost(Whole)` / `overscan(Whole)` / `blurs(N)` / `log_and_curves(P)` / `couplers(N→carried)` / `grain(N→banded)`
  → 3 个 band run：`{scale}`、`{blurs, log}`（中间的 couplers 解析为 `carried`，**不进 run**）、
  `{grain}`；crossings = 6。
- print：`spectral(P)` / `glare(N→banded)` / `linear(P)` / `scan_finish(N→banded)` / `output(P)`
  → **合并成 1 个 run**；crossings = 2（改前是 2 个 run / 4 个 crossing）。

⚠️ **诚实标注**：这两个探针都要 `libspektrafilm_engine` dylib，本机跑不了，上面的
`want_runs`/`want_cross` 是**从表结构与 demand 推导出来的**，不是跑出来的。第一次在真机上
跑 `strip_executor.py` 时若这三条钉死值不对，请以它的实际输出为准并回改（推导过程已写在注释里，
便于核对）。唯一**跑过**的相关探针是 `band_purity.py`（纯源码分析，见 §3）。

未改：`doc/`、`design/`、`spk_glare_add.comp`、ArkTS 侧任何 `.ets`。
（`app/AppScope/resources/base/media/app_icon.png` 的 mtime 变了，是 hvigor 打包时重新生成
分层图标的副作用，不是手改。）

---

## 6. 「未验证」清单与 S1/S2 可否拆开发货

**未验证项（全部需要真机或有 Vulkan 的宿主）**

1. live/preview/full 三档渲染哈希改前 vs 改后逐字节相同。
2. 24MP `frame_high_water_bytes` 的下降量（尤其「≥400 MiB」这一条，见 §1.4 的算术质疑）。
3. full 档 8192 宽 `strip=0` vs `strip=1024` 输出哈希相同。
4. 跨接缝 64 行颗粒均值/方差 ±2%。
5. `spk_progress` 里 `film_grain`/`print_glare` 的 `resolution` 由 `whole` → `banded` 的日志原文。
6. 真机安装与帧计时（`hdc list targets` 为 `[Empty]`）。

**如果 S2 卡住，S1 能否独立发货：能，而且互不依赖。**

- S1 只碰 `Blur::mixture`/`fir`/`iir`/`gaussian` 与两个 blur kernel，S2 只碰 grain/glare 的
  RNG 基址、两个 demand、两张表项，改动的文件集在 `blur.*` 与 `pipeline.*` 里几乎不相交
  （`pipeline.*` 只有 S2 在改）。
- 撤回 S2 的最小操作是把两张表项改回 `StageClass::Whole` + `nullptr`（4 行）；
  此时 striped 执行器走「whole」分支，`band_row0_` 恒为 0，kernel 收到的 `base` 也就是 0，
  与改前行为一致——**S2 的 kernel 改动在 S2 回滚后是惰性的**，不需要回滚 kernel。
- 反过来只发 S2 不发 S1 也成立（S1 与 S2 的 RNG 地址无关）。
- 因此当前这一版（S1+S2 同时在内）即使真机验收发现 S2 有问题，也可以只按上面 4 行回滚 S2
  而保住 S1 的收益；两者都不影响 kernel 计数与资源清单。

**建议的下一步（拿到设备后一次跑完）**

```bash
hdc list targets
hdc install -r engine-ohos/dist/LATENT-v0.19.0-arm64-sign.hap
# 1) 三档哈希（改前/改后各一份，改前的用 v0.18.0 的 HAP 或 dylib）
# 2) strip=0 vs 1024 的 hash + 接缝 64 行统计
# 3) spk_memory_report 取 frame_high_water_bytes（24MP）
# 4) spk_progress 里抓 film_grain/print_glare 的 resolution 原文
```
