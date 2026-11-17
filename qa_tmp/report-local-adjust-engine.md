# 局部调整（引擎侧 MVP）· FR-171

> 2026-11-09 · 仅引擎侧，不含 UI（`pages/S2Editor.ets` 未动）。
> 目标：线性渐变 / 径向（椭圆）渐变两种遮罩 + 一个局部曝光 gain，作用在
> **线性域、负片成像之前**；可关闭；参数中性时与改动前逐字节等价。

## 1 参数表（全部 SHOOT 组，默认关闭/中性）

| 键 | 类型 | 默认 | 范围 | 语义 |
|---|---|---|---|---|
| `io.local_adjust_active` | B | `false` | — | 总开关；`false` 时**完全不派发** |
| `io.local_mask_shape` | I | `0` | 0…1 | 0 = 线性，1 = 径向 |
| `io.local_mask_center_x` | F | `0.5` | 0…1 | 遮罩中心 x（归一化帧坐标） |
| `io.local_mask_center_y` | F | `0.5` | 0…1 | 遮罩中心 y |
| `io.local_mask_angle` | F | `0` | −180…180 | 线性渐变方向，度（0 = 从左到右由暗到亮） |
| `io.local_mask_length` | F | `0.5` | 0…2 | 线性：过渡带宽度；径向：全权重内半径（均按半对角线归一化） |
| `io.local_mask_feather` | F | `0.3` | 0…1 | 径向：过渡带宽度 |
| `io.local_adjust_ev` | F | `0` | −8…8 | 局部曝光，EV；`0` 时同样不派发 |

注册点：`src/core/params.cpp:220-227`（`kFields[]`），读写槽
`params.cpp:295-300 / 325 / 363`，结构体 `src/core/params.hpp:451-459`。
`set_params` 接受全部 8 键（`kFields` 未注册即整包拒绝的规则未变）；
`src/pipeline/pipeline.cpp:512` 把 `local_adjust_active` 计入 `node_count_`。
`tests/parity_schema.py` 的 `NATIVE_ONLY` 已同步 8 条（默认值/范围一致）。

## 2 kernel 数学

新 kernel `src/shaders/vulkan/spk_local_mask_apply.comp`（4 binding：
线性 RGB 输入 / 9 个 float 参数 / count / 输出；`local_size_x=256`，
按**像素**派发，三通道共用同一权重）。

设归一化像素坐标 `u = (x+0.5)/W − cx`，`v = (y+0.5)/H − cy`。

线性遮罩：

```
s    = u·cos(angle) + v·sin(angle)
h    = max(0.5·length, 1e-4)
w    = smoothstep(−h, +h, s)              ∈ [0,1]
```

径向遮罩（归一化到**半对角线**，1.0 = 画幅角，因此默认 0.5/0.3 是真正的
“中心亮、四角暗”；`√(0.5²+0.5²) = 0.70710678`）：

```
d     = √(u² + v²) / 0.70710678
inner = max(length, 0)
outer = inner + max(feather, 1e-4)
w     = 1 − smoothstep(inner, outer, d)   ∈ [0,1]
```

增益与输出：

```
gain    = exp2(ev · w)
rgb_out = rgb_in · gain
```

- `w = 0` ⇒ `gain = exp2(0) = 1.0`，逐位恒等；
- `w = 1` ⇒ `gain = exp2(ev)`，`ev=+1` 时精确 2×；
- 参考：**本项目首创，无 Metal/CPU 对应实现**（`src/shaders/nodes.metal`
  里没有局部遮罩 kernel）。公式为常规 `smoothstep` 遮罩 + 线性域 EV 增益。
  Metal 端移植是遗留项（Vulkan-only）。

## 3 插入位置（线性域、halation 之前）

- `pipeline.cpp:2184-2206` `Pipeline::node_local_adjust`：`active==false ||
  ev==0` 时直接 `out = in; return true;`（不上传、不派发、不拷贝），
  否则 `alloc_like` + 一次 `dispatch("spk_local_mask_apply", …)`。
- `pipeline.cpp:2283-2290` `Pipeline::film_local_adjust`：整帧 stage。
- `pipeline.cpp:2438` 阶段表：位于 `film_boost` 之后、`film_overscan` 之前；
  `film_blurs`（`:2292` 起，`node_halation` 在 `:2302`）在其后 ⇒ 满足
  “halation 之前、线性域里”。此时 `in.cur` 是线性 RGB 平面（3 通道），
  `film_log_and_curves` 尚未执行。
- 选 `Whole` 而非分带：遮罩坐标是整帧归一化坐标，分带会拿不到整帧。

## 4 验证（宿主，Vulkan）

脚本：`qa_tmp/verify_local_adjust.py`；原始数据 `qa_tmp/local_adjust/stats.json`。
输入 `default_scene.jpg` 1600×1067，胶片 Portra 400 / 相纸 Endura。
**所有验证渲染关闭颗粒**：颗粒 RNG 会让同一参数两次渲染相差最多 41 DN
（实测），与遮罩无关；中性/改动前对比另用一份“颗粒按默认”的会话。

### 4.1 中性等价

| 渲染 | sha256（rgba8 线像素） |
|---|---|
| 改动前基线（`local` 键全默认） | `375f9f3afd897c78e68ad76ffaa4327a4f61ac74ee57074a1a6bcea3a96e3e3a` |
| `local_adjust_active=false` | 同上 |
| `local_adjust_active=true` + `ev=0` | 同上 |

三者逐字节相同。另与改动前产物 `qa_tmp/film_bypass/A.png` 比像素：
**maxdiff 0，完全一致**（颗粒按默认复现）。

### 4.2 线性渐变 `ev=+1`

DI（负片密度，成像前）在右侧 10% 条带（`w=1`）与“相机曝光 +1 EV”逐字节相同：

| | R | G | B |
|---|---|---|---|
| 遮罩 +1EV（DI 均值） | 18635.685 | 19772.052 | 22406.298 |
| 相机 +1EV（DI 均值） | 18635.685 | 19772.052 | 22406.298 |
| 基线（DI 均值） | 16036.580 | 16621.746 | 18830.251 |

`maxdiff = 0`，即 `w=1` 处增益精确等于一档（`2^1`）。左侧 10% 条带
（`w=0`）与基线 `maxdiff = 0`。

sRGB 成片均值（给人看的观感数字，**不是 2× 判据**）：

| 区域 | 基线 | 遮罩 +1EV |
|---|---|---|
| 左 10%（w=0） | 40.500 / 63.888 / 88.711 | 40.500 / 63.888 / 88.711 |
| 右 10%（w=1） | 64.810 / 60.035 / 67.229 | 73.710 / 75.533 / 85.335 |

为什么不用“成片右/左 ≈ 2”：两侧是不同的画面内容；而拿“全图 +1EV”作参考时，
`src/core/printing.cpp:172` 会把 `camera.exposure_compensation_ev` 也送进
相纸测光（`print_exposure_compensation`，且该开关不在 `kFields[]` 内、线控
无法关闭），全图 +1EV 的印相增益与遮罩路径不同，成片必然有整体色差
（实测 maxdiff 94~117）。DI 在印相之前，是这条链路上唯一干净的判据。

### 4.3 径向渐变 `ev=+1`

中心区（角归一化 `d<0.2`，`w=1`）与相机 +1EV 的 DI：

| | R | G | B |
|---|---|---|---|
| 遮罩 +1EV | 19749.638 | 24912.015 | 29874.928 |
| 相机 +1EV | 19749.638 | 24912.015 | 29874.928 |

`maxdiff = 1`（16bit 浮点舍入），均值完全一致。边缘区（`d>0.85`，`w=0`）
与基线 `maxdiff = 1`（同上；sRGB 下为 1）。

sRGB 成片均值：

| 区域 | 基线 | 遮罩 +1EV |
|---|---|---|
| 中心 `d<0.2` | 39.575 / 68.454 / 93.074 | 65.196 / 99.627 / 128.153 |
| 边缘 `d>0.85` | 71.562 / 87.878 / 110.762 | 71.562 / 87.878 / 110.762 |

中心亮度高于边缘，边缘与基线一致 ⇒ 径向（椭圆）遮罩方向正确。

### 4.4 改动像素数（1600×1067 = 1,707,200）

| 遮罩 | 改动像素 |
|---|---|
| 线性 | 1,152,023（右半 + 过渡带） |
| 径向 | 1,424,615（`d<0.8` 椭圆内） |

## 5 性能（`tier=live`，中位数，5 次）

| 档位 | 实际 live 尺寸 | 关闭 | 开启 | 增量 |
|---|---|---|---|---|
| 1600 | 1600×1067 | 23.194 ms | 25.864 ms | +2.670 ms（+11.5%） |
| 3400 | 3400×2267 | 84.886 ms | 87.635 ms | +2.749 ms（+3.2%） |

同一脚本前一轮测得 1600 +0.276 ms（+1.16%）、3400 +4.440 ms（+5.05%），
说明本机计时噪声 >2 ms；两档增量均 <15%，一次全帧派发（~1.7M / ~7.7M 像素，
每像素一条 `exp2` + 两次 `smoothstep`）符合预期。

## 6 SPIR-V 与注册

- `src/gpu/vulkan_gpu.cpp:116`：`{"spk_local_mask_apply", 4, kWorkgroup}`。
- `CMakeLists.txt` `SPEKTRALAB_VULKAN_KERNELS` 追加，44 → **45**。
- `engine-ohos/scripts/build-engine.sh` 断言改为 `45`。
- `app/entry/src/main/ets/services/resourceService.ets`：
  `EXPECTED_FILES` 133 → **134**（rawfile 137 → 138）。
- `bash engine-ohos/scripts/sync-shaders.sh --raw app/entry/src/main/resources/rawfile/spk
  --spv engine-ohos/build/host-film/resources/vulkan` 同步 1 个；回读：

```
spk_local_mask_apply.spv sha256
f450c4ce5e8d0d7f62ac8304a06d54060774d613e10940f60428cc1abda40110
build/host-film/resources/vulkan/ 与 rawfile/spk/vulkan/ 内容一致
rawfile .spv 45 / 构建产物 45，不一致 0，缺失 0，多余 0
```

## 7 门禁

| 检查 | 结果 |
|---|---|
| `check-invisibles.py .` | 0 不可见字符 |
| `check-fr-table.py` | 引用 184（含新增 FR-171），问题 0 |
| `check-ui-compliance.py` | 48 处图标 FAIL 0 / WARN 0 · PASS |
| `parity_schema.py` | 本机无 `engine/build/dump_json.exe`，未运行；`NATIVE_ONLY` 8 条已按默认值/范围手工对齐 |

未改版本号、未构建 HAP（按任务约束）。

## 8 遗留

1. **UI 未接**（下一轮）：8 键已可 `set_params`，但编辑器没有入口。
2. **Metal 端无对应 kernel**：macOS/Metal 后端在 `local_adjust_active=true`
   时会报未知 kernel；需补 `nodes.metal` 实现（本仓库目标为 OpenHarmony
   Vulkan，本轮未做）。
3. 径向 `length/feather` 按半对角线归一化（1.0 = 角）；若后续 UI 要“半径
   按短边”，需在 UI 侧换算，kernel 不再改。
4. 颗粒 RNG 使同参数渲染非确定（±41 DN），验证脚本必须关颗粒；这是既有
   行为，不是本改动引入。
5. `print_exposure_compensation` 不在线控参数面，导致“全图 EV”不能作为
   局部增益的成片参考；本轮用 DI 规避，若以后要开放该开关需另立 FR。

---

## 结论（末 6 行）

1. 新参数：**8 个全部注册**（`local_adjust_active`、`local_mask_shape`、`center_x`、`center_y`、`angle`、`length`、`feather`、`local_adjust_ev`），`set_params` 接受，默认关闭/中性。
2. kernel：`spk_local_mask_apply` 已编译、出图（线性/径向均验证），SPIR-V 与 rawfile 内容一致。
3. 中性：`active=false`、`ev=0` 与改动前 sha256 均 `375f9f3a…a96e3e3a`；与 `A.png` maxdiff 0。
4. 线性 `ev=+1`：`w=1` 的 DI 与相机 +1EV maxdiff 0（均值 18635.685/19772.052/22406.298），`w=0` maxdiff 0；径向中心与 +1EV maxdiff 1、边缘与基线 maxdiff 1。
5. SPIR-V：**44 → 45**，`spk_local_mask_apply.spv` sha256 `f450c4ce5e8d0d7f62ac8304a06d54060774d613e10940f60428cc1abda40110`。
6. 遗留：UI 未接；Metal 无对应 kernel（Vulkan-only）；径向半径按半对角线归一化；未改版本号、未打 HAP。
