# M7d：齿孔光路的两个 kernel（Stage D）

- 日期：2026-11-03
- 补丁：`0011-P-03d-overscan-perforation-kernels.patch`（21,508 B；2 个文件新增、2 个文件修改）
- 定位：`19-M7-overscan实施计划.md` §5 Stage D（`overscan.metal:305-319` + `:331-394` 两个
  kernel，连同 `film_alpha` / `perf_sdf` / `erf_as` 三个 helper）。kernel 数 **38 → 40**。
- 上游源文件：`engine-ohos/upstream/engine/src/shaders/overscan.metal`（394 行，未改）

## 0 状态

| | |
|---|---|
| `spk_overscan_film_present` 直译（`film_alpha` + `perf_sdf` + `erf_as`） | ✅ 逐字移植，`lowbias32` 常量、`j0..j4` 顺序、全部物理常数未改 |
| `spk_overscan_light` 直译 | ✅ 直译，**例外**：切墙光照按 §7.3 首版降级（`#if 0`，代码保留） |
| 孔内「白/黑」合成（`on_strip` / `in_film` / `mix`） | ✅ 逐字保留（metal `:388-390` → comp `:205-207`） |
| 齿孔 burr（metal `:262-272`） | 🟡 `#if 0`（§7.4 允许；20–50 µm 在 live 档是 1–2 px，四孔之一） |
| 4 个登记点 + 2 个数量常量 | ✅ `vulkan_gpu.cpp:100-101`、`CMakeLists.txt:148`、`build-engine.sh:147`、`build-hap.sh:67`、`resourceService.ets:26` |
| 单独 `glslang_validator` 编译 | ✅ 两个都 0 error / 0 warning |
| 整体构建（arm64） | ✅ `SPIR-V: 40 个`，断言通过 |
| HAP 包内 `.spv` / rawfile 总数 | ✅ 40 / 84 |
| 补丁 `patch -p1 --binary` 复核 | ✅ 整棵树 `diff -rq` 零差异 |
| 真机 stage 14 | ❌ **一次没跑**（`hdc list targets` 自 2026-11-03 08:02 起恒为 `[Empty]`） |
| 真机齿孔亮度阈值 | ❌ 未测（§4 的 5 条断言全部依赖 Vulkan 设备） |

改动只在 `upstream/engine/src/shaders/vulkan/`（2 个新 `.comp`）、`src/gpu/vulkan_gpu.cpp`、
`CMakeLists.txt`。`params.cpp` / `params.hpp` / `overscan.cpp` 的几何与参数面**一行没动**。

## 1 改了什么（文件:行号）

**新增**

| 文件 | 行数 | 行尾 | 说明 |
|---|---|---|---|
| `engine-ohos/upstream/engine/src/shaders/vulkan/spk_overscan_film_present.comp` | 166 | LF | binding 0 `cmy` / 1 `p` / 2 `n` / 3 `out`；`local_size_x = 256` |
| `engine-ohos/upstream/engine/src/shaders/vulkan/spk_overscan_light.comp` | 211 | LF | binding 0 `rgb`，其余同 |

两个文件都照 `spk_overscan_canvas.comp` 的写法：`#define P(i) p.value[i]`、
`uint spk_global_index()`（`gl_GlobalInvocationID.y * (gl_NumWorkGroups.x * gl_WorkGroupSize.x)
+ gl_GlobalInvocationID.x`），因为 macOS 的 `tid.x` 是一维网格、Vulkan 是二维 dispatch。

**修改**

| 位置 | 改动 |
|---|---|
| `engine-ohos/upstream/engine/src/gpu/vulkan_gpu.cpp:98-101` | `kKernels[]` 末尾追加两行 + 2 行注释（`{"spk_overscan_film_present", 4, kWorkgroup}` / `{"spk_overscan_light", 4, kWorkgroup}`） |
| `engine-ohos/upstream/engine/CMakeLists.txt:148` | `SPEKTRALAB_VULKAN_KERNELS` 列表追加 `spk_overscan_film_present spk_overscan_light` |
| `engine-ohos/scripts/build-engine.sh:147` | 断言 `"38"` → `"40"`（报错文案同步） |
| `engine-ohos/scripts/build-hap.sh:63-67` | `EXPECTED_SPV=38` → `40`（`EXPECTED_RAW=$((44 + EXPECTED_SPV))` 自动变 84，注释补 Stage D） |
| `app/entry/src/main/ets/services/resourceService.ets:22-26` | `EXPECTED_FILES = 82` → `84`（注释 `+ 40 SPIR-V = 84`） |
| `app/entry/src/main/resources/rawfile/spk/vulkan/` | 拷入 `spk_overscan_film_present.spv`（14,908 B）、`spk_overscan_light.spv`（17,520 B） |
| `engine-ohos/spike/spike_core.cpp:2079-2324` | 新增 `HoleProbe` / `probe_holes()` / `BandStats` / `perforation_band()` / `run_stage14()`；`:2369` 加 `case 14`，`:2371` default 提示改 `0..14`（stage 10–13 一行未动） |

## 2 直译对照表（metal → comp）

| `overscan.metal` | `spk_overscan_film_present.comp` | `spk_overscan_light.comp` |
|---|---|---|
| `canvas_to_film` `:39-43` | `:49-54` | `:58-63` |
| `hash_u`（lowbias32）`:45-48` | `:56-59` | `:65-68` |
| `hash_f` `:49` | `:61-63` | `:70-72` |
| `value_noise` `:50-55` | `:65-69` | `:74-80` |
| `perf_sdf` `:231-272` | `:76-119` | `:82-120` |
| 　└ burr `:262-272` | `:102-116`（`#if 0`） | `:104-118`（`#if 0`） |
| `kHoleEdgeSigma = 0.017f` `:275` | `:128` | `:124` |
| `erf_as`（A&S 7.1.26）`:278-283` | `:131-135` | `:127-132` |
| `film_alpha` `:285-303` | `:138-153` | `:134-143` |
| kernel `spk_overscan_film_present` `:305-319` | `:155-166` | — |
| kernel `spk_overscan_light` `:331-394` | — | `:145-211` |
| 　└ 切墙光照 `:355-378` | — | `:159-195`（`#if 0`） |
| 　└ 孔内 faint flare `:379-383` | — | `:196-200`（**保留**） |
| 　└ `on_strip` / `in_film` / `mix` `:388-390` | — | `:205-207`（逐字） |

逐字保留的关键行（复核时对着看）：

- `film_alpha` 的宽度项：`P(P_CARRIER) > 1.5f ? 1.0f : clamp(min(st.y, W - st.y) / px + 0.5f, 0.0f, 1.0f)`
- 边缘软度：`const float sigma = sqrt(kHoleEdgeSigma * kHoleEdgeSigma + 0.0961f * px * px);` /
  `a *= 0.5f + 0.5f * erf_as(perf_sdf(st, hole) / (1.41421356f * sigma));`
- lowbias32：`x ^= x >> 16; x *= 0x7feb352du; x ^= x >> 15; x *= 0x846ca68bu; x ^= x >> 16;`
- `perf_sdf` 的 `0.016f` / `0.08f` / `0.020f` / `0.024f` / `0.001f` / `0.003f` / `0.05f`
- 合成：`const float in_film = on_strip > 0.0f ? a / on_strip : 0.0f;` +
  `mix(vec3(P(P_CARRIER)), mix(light, c, in_film), on_strip)`

翻译规则（与 `23`/`28` 同）：`fabs` → `abs`、`float2/float3` → `vec2/vec3`、`mix` 同名；
helper 直接读 `p.value[]` 而不传指针；**不引入 `pow`**（`sigma` 仍是 `sqrt`）；
`int`/`uint` 截断、`exp`/`smoothstep`/`length` 的用法与上游一致，没有额外 clamp。
`perf_sdf` 的 `hole` 参数是 `out uint hole`（上游 `thread uint& hole`）。

## 3 两处 `#if 0` 降级

### 3.1 齿孔 burr（两个 kernel 都有）

metal `:262-272` 是「四孔之一有一枚 20–50 µm 的冲切毛刺」，`19-…md` §7.4 的结论是：
在 live 档（0.023 mm/px）它只有 1–2 px，且只有 25 % 的孔有，**允许首版 `#if 0`**，代码不删，
留给真机 1:1 核对。`spk_overscan_film_present.comp:102-116`、`spk_overscan_light.comp:104-118`
都是原封不动的 `#if 0` 块，注释里写了依据（`19-…md` §7.4）与「不要删」的理由。
`hash_f(hole, seed ^ 0x7u) < 0.25f` 那行在块内，未被改写。

### 3.2 切墙光照（只有 `spk_overscan_light`）

metal `:355-378`（`if (d > -0.03f && d < 0.15f)` 整块：法线、`per_hole`/`patch`/`side`、
`P_WALL_GLOW`/`P_WALL_SCATTER` 的 lift、白孔的内缘变暗）按 §7.3 首版降级，整块
`#if 0`（`spk_overscan_light.comp:159-195`），注释写明「首版降级：`P_WALL_*` 切墙光照未启用，
依据 `19-…md` §7.3」以及「只有 `holes="black"` 贴近看才看得出，2.5 人日，与本期解耦」。

**保留**孔内 faint flare（metal `:379-383` → comp `:196-200`）：它只用 `hash_f` / `exp`，
不依赖任何 `P_WALL_*`，是「孔不是刀切出来的」那条观感的一半。

`seed`（`const uint seed = uint(P(P_PERF_SEED));`）与 `h`（`const int h = int(hole & 0xFFFFu);`）
都在 `#if 0` **之前**求值（comp `:157-158`），因为保留的 flare 块要用它们；`P_WALL_*` 的索引
常量（`P_WALL_T` … `P_WALL_SCATTER`）保留在参数表里并注释「块内 `#if 0` 时读不到，但索引必须
与 `enum OsP` 一致」。

## 4 单独编译（每个 `.comp` 独立验证）

```
"D:/Software/DevEco Studio/sdk/default/openharmony/toolchains/glslang_validator.exe" \
  -V --target-env vulkan1.0 -Isrc/shaders/vulkan -o /tmp/x.spv \
  src/shaders/vulkan/spk_overscan_film_present.comp
```

（`-I` 必须紧跟路径，写成 `-I dir` 会报 `include path must immediately follow option`。）

| `.comp` | 结果 | `.spv` 字节 | sha256 前 8 位 |
|---|---|---|---|
| `spk_overscan_film_present.comp`（166 行） | 0 error / 0 warning | 14,908 | `037394b4` |
| `spk_overscan_light.comp`（211 行） | 0 error / 0 warning | 17,520 | `b6d239df` |

两个 `sha256` 与整体构建产出的同名 `.spv` 一致（见 §5 清单），即单独编译与构建脚本用同一组
flags，没有漂移。

## 5 构建证据

```
bash engine-ohos/scripts/build-engine.sh            # arm64，Release
  → 0 error（唯二 warning 是 engine.cpp:1828/1899 既有的 -Wreturn-type-c-linkage）
  → SPIR-V: 40 个，位于 build-verify/arm64/engine/resources/vulkan/
  → engine/resources (dir) 16M  73 files
  → build-verify/arm64/engine/resources/vulkan/spk_overscan_film_present.spv  14908 B  037394b4
  → build-verify/arm64/engine/resources/vulkan/spk_overscan_light.spv         17520 B  b6d239df
  → engine-ohos/build-verify/arm64/libentry.so            1,278,960 B
  → engine-ohos/build-verify/arm64/engine/libspektralab_engine.a  1,335,404 B
```

`node_overscan_film_present` / `node_overscan_light` 是**真实现**（不是 `windows_unported` 桩），
因为 `SPK_ENABLE_PORTED_OVERSCAN` 为 ON：

```
llvm-nm -C --defined-only -S build-verify/arm64/libentry.so | grep node_overscan_
  00000000000aeaa8 00000000000002e0 T spk::Pipeline::node_overscan_film_present(spk::Image const&, spk::Image&, std::__n1::basic_string<...>&)
  00000000000aed88 00000000000002e0 T spk::Pipeline::node_overscan_light(spk::Image const&, spk::Image&, std::__n1::basic_string<...>&)

grep -a -o "spk_overscan_[a-z_]*" build-verify/arm64/libentry.so | sort | uniq -c
      1 spk_overscan_add_mask
      3 spk_overscan_canvas
      1 spk_overscan_film_present
      2 spk_overscan_geometry
      1 spk_overscan_light
```

即两个 kernel 名都在 `.so` 里、`dispatch()` 能解析到。`kKernels[]`（`vulkan_gpu.cpp`）与
两个 `node_*`（`overscan.cpp`）都在 `libspektralab_engine.a` 里，`libentry.so` 再链上
`spk_spike_core`（13:45 重编进 stage 14），所以这里是 1,278,960 B。

```
bash engine-ohos/scripts/build-hap.sh --app
  → app/entry/src/main/resources/rawfile/spk: 84 files (17M), 40 spv
  → dist/latent-m1-arm64-sign.hap       21,166,521 B  sha256 cdd62cb6…
  → dist/latent-m1-arm64-unsigned.hap   21,086,735 B  sha256 eb1c7f65…
  → HAP 内 .spv: 40（期望 40）
  → 包内 rawfile/spk/ 84 个文件（unzip -l | grep -c '\.spv' = 40）

bash engine-ohos/scripts/build-hap.sh          # 探针包 latent-probe-v4-arm64
  → dist/latent-probe-v4-arm64-sign.hap  24,006,197 B  sha256 fc3195a4…
  → HAP 内 .spv: 40（期望 40）
```

`spike_core.cpp` 是 `libentry.so` 的编译单元之一（`CMakeFiles/entry.dir/…/spike/spike_core.cpp.o`，
13:45 重新编译），所以 stage 14 也走了一次 NDK clang 语法/类型检查；`grep -a -c "STAGE 14"`
在 `build-verify/arm64/libentry.so` 里为 3。

## 6 补丁复核

base 树 = 工作树把本次 4 处改动逐字节回退（`CMakeLists.txt` 删 1 行、`vulkan_gpu.cpp` 删 5 行、
删两个 `.comp`），放在 `tmp/patchbase11/a`；b = 当前 `upstream/engine` 全树。

```
$ cd tmp/patchcheck11b && patch -p1 --binary < ../../engine-ohos/patches/0011-P-03d-overscan-perforation-kernels.patch
patching file CMakeLists.txt
patching file src/gpu/vulkan_gpu.cpp
patching file src/shaders/vulkan/spk_overscan_film_present.comp
patching file src/shaders/vulkan/spk_overscan_light.comp
patch_exit=0

$ diff -rq patchcheck11b <工作树>/engine-ohos/upstream/engine
（无输出，tree_diff_exit=0）

$ for f in CMakeLists.txt src/gpu/vulkan_gpu.cpp \
           src/shaders/vulkan/spk_overscan_film_present.comp \
           src/shaders/vulkan/spk_overscan_light.comp; do
      diff -q patchcheck11b/$f <工作树>/engine-ohos/upstream/engine/$f; done
BYTE-IDENTICAL ×4
```

行尾：`.comp` 的 hunk 是 LF，`CMakeLists.txt` / `vulkan_gpu.cpp` 的 hunk 是 CRLF（上下文行带
`\r`），**复核一律用 `patch -p1 --binary`**。补丁 21,508 B，sha256
`7b2001a39eff173ef40852964600b5c4d0d74f4947e639c02f4736c8d78d0749`。
`.comp` 用 `--- a/… / +++ b/…` + `@@ -0,0 +1,166 @@` 的新文件形式（`diff -uN /dev/null`），
两个 hunk 头部没有时间戳（`--label`），与 `0006`/`0010` 的写法一致。

## 7 未验证

1. **真机 stage 14 一次没跑**（`hdc list targets` 恒 `[Empty]`）。§4 的 5 条断言在设备上全部
   未证实；`spike_core.cpp` 只过了编译期检查。
2. **孔内亮度阈值**：`holes="white"` 的 99 分位 > 0.9 / `holes="black"` 的 < 0.25 依赖
   `spk_to_rgba16` 的编码约定（线性 → 16 bit）。宿主侧测的是同一把尺子（`tests/overscan_checks.py`
   的 `perf_values`），但**本仓库没有任何一次真机读数**。这里写不出数字，也不编。
3. **齿孔位置带（2.3–4.5 mm）**：stage 14 用 `mm_per_px` 把 `y` 反推成胶片毫米，
   前提是 `carrier="none"`（画布即片宽）且 `vertical=false`。竖幅/带 carrier 的画幅用的是
   另一条轴向的采样分支（`perforation_band` 里 `vertical` 那支），**从未跑过**。
4. **确定性 `memcmp`**：两次同 seed 的 session 在宿主上没跑过（需要设备）；`overscan.cpp:560`
   的 `camera_seed` / `frame_seed` 是参数派生的，理应逐位相同，但这是推理不是读数。
5. **切墙光照缺席的观感**：`holes="black"` 贴近看应该有暗暖边，首版没有。是否真的「只在 1:1
   看得出」未在设备上确认（§7.3 的 2.5 人日就是留给它的）。
6. **burr 与 `#if 0` 的代价**：四孔之一的毛刺消失后，`reference_film/135` 的逐像素比对没做
   （没有 Apple 侧参考输出）。
7. `spk_overscan_light` 的 `P_WALL_*` 常量在 `#if 0` 下未被读取，某些编译器可能报 unused；
   glslang 与 NDK clang 都没有报（0 warning），但真机驱动侧的 SPIR-V 校验没跑。

## 8 回滚

```
cd engine-ohos/upstream/engine
patch -p1 -R --binary < ../../../patches/0011-P-03d-overscan-perforation-kernels.patch
```

回滚后：两个 `.comp` 删除、`kKernels[]` 与 `CMakeLists.txt` 恢复 38 个 kernel，`overscan.cpp`
里 `node_overscan_film_present` / `node_overscan_light` 会走 `windows_unported.cpp` 的桩
（`#if !defined(SPK_ENABLE_PORTED_OVERSCAN)`），`node_overscan` 只做画布 + mask，齿孔里不会
有光——即 Stage C 的行为。

**补丁之外还要手工回退**（不在 `0011` 里，因为它们在 `upstream/engine/` 之外）：

1. `engine-ohos/scripts/build-engine.sh:147` `"40"` → `"38"`
2. `engine-ohos/scripts/build-hap.sh:67` `EXPECTED_SPV=40` → `38`
3. `app/entry/src/main/ets/services/resourceService.ets:26` `EXPECTED_FILES = 84` → `82`
4. 删 `app/entry/src/main/resources/rawfile/spk/vulkan/spk_overscan_{film_present,light}.spv`
5. `spike_core.cpp` 的 stage 14 可留（只在显式 `--stage 14` 时跑；回滚后它会 FAIL 在
   「孔区不是白」上，不会伪造通过）

## 9 下一步

真机跑 `stage 14`：1) `unsupported_features` 去掉 `overscan` 之后，主 App 的「齿孔」开关是否
真的能开；2) 白/黑两档的 99 分位读数；3) 若黑孔贴近看出现刀切暗块，就是切墙光照该补的信号
（§7.3，2.5 人日）——这正是 `#if 0` 保留下来的原因。
