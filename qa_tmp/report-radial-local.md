# 局部调整新增径向（圆形）渐变 — 引擎侧报告

版本：未改版本号、未打包。范围：仅引擎 / NAPI 侧与 rawfile SPIR-V；未修改 `app/entry/src/main/ets/**`。

## 1. 改动点

| 文件 | 行 | 改动 |
|---|---|---|
| `engine-ohos/upstream/engine/src/shaders/vulkan/spk_local_mask_apply.comp` | 49–74 | shape 分支：`shape<1.5` 走原线性代码（0/1）；`shape<2.5` 走新径向；其它 `w=0` |
| `engine-ohos/upstream/engine/src/pipeline/pipeline.cpp` | 2191–2193 | 宿主侧提前返回：`ev=0` 保持原恒等；shape ∉ {0,1,2} 也直接 `out = in`（不 dispatch，逐字节不变） |
| `engine-ohos/upstream/engine/src/core/params.hpp` | 452–459 | 注释改为 0/1 线性、2 径向；length/feather 语义注释 |
| `engine-ohos/upstream/engine/src/core/params.cpp` | 221–223 | 同一把键 `local_mask_shape` 的上限 `1.0 → 2.0`，否则 2 会被参数校验夹成 1（**未新增参数键、未改 `spk_params` 结构体**） |
| `engine-ohos/upstream/engine/CMakeLists.txt` | 282 | 宿主探针列表加入 `local_adjust` |
| `engine-ohos/upstream/engine/tests/parity_schema.py` | 345–348 | 同一键的 schema range `[0,1] → [0,2]`，保持 C++/Python 校验表一致 |
| `engine-ohos/upstream/engine/tests/gpu_vulkan_local_adjust.cpp` | 新增 | 宿主 Vulkan 单测（SHA-256 回归 + 径向几何断言） |
| `engine-ohos/tests/local_mask_kernel/run.sh` | 新增 | 单测入口脚本 |
| `app/entry/src/main/resources/rawfile/spk/vulkan/spk_local_mask_apply.spv` | — | `sync-shaders.sh` 同步后的 SPIR-V |

## 2. shape=2 的数学定义（与 shader 逐行对应）

像素中心归一化：`fx = (x+0.5)/W`，`fy = (y+0.5)/H`；圆心 `(cx, cy)` 用同一套 0..1 帧坐标。

```
dx  = (fx - cx) * W
dy  = (fy - cy) * H
L   = max(W, H)                      // 长边
d   = sqrt(dx^2 + dy^2) / L          // 半径按长边归一化
r   = max(length, 0)                 // local_mask_length
f   = clamp(feather, 0, 1)           // local_mask_feather = 半径比例
inner = r * (1 - f)

w = (f <= 0) ? (d <= r ? 1 : 0) : 1 - smoothstep(inner, r, d)
gain = exp2(ev * w)                  // 线性域；圆外 w=0 → gain=1
```

- `angle` 在 shape=2 完全忽略，线性模式语义不变。
- 像素空间是正圆：x/y 各自乘 W/H 后再除以长边，横竖方向的物理半径一致。

## 3. shape 取值契约

- `0` / `1`：线性分支，代码与改动前逐字节一致（`shape == 0.0 || shape == 1.0`，同一段 `smoothstep`）。
- `2`：径向分支。
- 其它：宿主 `node_local_adjust` 直接 `out = in` 不 dispatch；shader 内也有 `w=0` 兜底。

> 说明（与任务前提不一致之处）：本仓库改动前 shader 的实际契约是 `shape<0.5` 线性、**1 为径向**（`params.hpp` 注释与 app 侧 `LOCAL_SHAPE_RADIAL=1` 均如此）。本轮按任务要求把 **0/1 统一为线性、2 为径向**；app 侧由另一代理把 `LOCAL_SHAPE_RADIAL` 改为 2。因此回归锚点中 shape=0 保持不变，shape=1 的旧输出（旧径向）按新契约变为与 shape=0 相同——见第 5 节对比表。
> 兼容性注意：`local_mask_shape` 的 schema range 现为 `[0,2]`，因此通过 JSON delta 传 3 会被 `validate_delta` 明确拒绝（报 outside range），不会静默变成径向；若结构体被直接写入非 0/1/2（崩溃恢复/旧快照），pipeline 与 shader 都会退化为恒等。

## 4. 单测结果（原文）

入口：`bash engine-ohos/tests/local_mask_kernel/run.sh`
执行环境：Windows 宿主，NVIDIA GeForce RTX 3060 Ti（Vulkan），x86_64 构建产物资源目录。

```
Vulkan device: NVIDIA GeForce RTX 3060 Ti
linear shape0 sha256 79850c7896b4af177f2d5099b4d3d63e4819942a4c10cb3c5cea1cac080c6dfa
linear shape1 sha256 79850c7896b4af177f2d5099b4d3d63e4819942a4c10cb3c5cea1cac080c6dfa
local_adjust: 2048 pixels, linear sha256 79850c7896b4af177f2d5099b4d3d63e4819942a4c10cb3c5cea1cac080c6dfa, radial centre gain 2.37841439, feather monotone, ev=0 and shapes 3/-1 byte-identical
rc=0
```

同一可执行文件直接跑交付 SPIR-V（`build-verify/x86_64/engine/resources`）结果相同：

```
Vulkan device: NVIDIA GeForce RTX 3060 Ti
linear shape0 sha256 79850c7896b4af177f2d5099b4d3d63e4819942a4c10cb3c5cea1cac080c6dfa
linear shape1 sha256 79850c7896b4af177f2d5099b4d3d63e4819942a4c10cb3c5cea1cac080c6dfa
local_adjust: 2048 pixels, linear sha256 79850c7896b4af177f2d5099b4d3d63e4819942a4c10cb3c5cea1cac080c6dfa, radial centre gain 2.37841439, feather monotone, ev=0 and shapes 3/-1 byte-identical
rc=0
```

断言覆盖：
- 径向圆心增益 = `2^1.25 = 2.37841439`（逐像素读回）；
- 半径外所有像素 `memcmp == 0`（掩码外一个字节都没动）；
- 羽化段增益沿半径单调不升，且与 float64 参考 `exp2(ev*w)` 误差 ≤ 2e-5，并确认确实出现 `0<w<1` 的过渡像素；
- shape=2 且 `ev=0`：输出与输入逐字节相同；
- shape=3 和 shape=-1（未知）：输出与输入逐字节相同；
- 线性 shape 输出与 float64 参考 `smoothstep` 转录逐像素误差 ≤ 2e-6。

`bash engine-ohos/tests/arkts/run.sh` 全量通过（含 `localAdjust: 11 passed, 0 failed`）。

## 5. shape=0/1 回归 sha256 对比

固定输入：64×32、3 通道、确定性采样（见 `gpu_vulkan_local_adjust.cpp` 的 `make_image`）。线性参数：`ev=1.25, angle=30°, length=0.40, feather=0.30, center=(0.50,0.40)`。

| 用例 | 改动前 sha256 | 改动后 sha256 | 结论 |
|---|---|---|---|
| shape=0 线性 | `79850c7896b4af177f2d5099b4d3d63e4819942a4c10cb3c5cea1cac080c6dfa` | `79850c7896b4af177f2d5099b4d3d63e4819942a4c10cb3c5cea1cac080c6dfa` | **逐字节不变**（锚点已写死在单测里） |
| shape=1 | `67b8173f612f4611f630c25919da644467e446ad54acc0973e024d65bf91c7ba`（旧径向） | `79850c7896b4af177f2d5099b4d3d63e4819942a4c10cb3c5cea1cac080c6dfa` | 按新契约改为线性，与 shape=0 相同（见第 3 节说明） |

## 6. SPIR-V 同步与哈希回读

```
$ bash engine-ohos/scripts/sync-shaders.sh \
    --raw app/entry/src/main/resources/rawfile/spk \
    --spv engine-ohos/build-verify/x86_64/engine/resources/vulkan
  内容不一致 spk_local_mask_apply.spv: rawfile 8081da6cf0fc / 构建产物 bf3e73ece4f8
  SPIR-V: rawfile 45 / 构建产物 45，本次同步 1，不一致 1，缺失 0，多余 0
```

数量保持 45，`EXPECTED_SPV` / `resourceService.EXPECTED_FILES` 无需改动。

```
9ac69c0ff3245dae87e3f09649049bdefcc347019623b1818a09c1f2a2fe51c0 *engine-ohos/upstream/engine/src/shaders/vulkan/spk_local_mask_apply.comp
bf3e73ece4f8b25d0b6fa3a30299e4aa2456190fc6c2993d88a22770e0eb66b6 *engine-ohos/build-verify/x86_64/engine/resources/vulkan/spk_local_mask_apply.spv
bf3e73ece4f8b25d0b6fa3a30299e4aa2456190fc6c2993d88a22770e0eb66b6 *app/entry/src/main/resources/rawfile/spk/vulkan/spk_local_mask_apply.spv
```

构建产物与 rawfile 的 SPIR-V 哈希一致（`bf3e73ec…6b6`）。

## 7. 构建与 Metal 参考

- `bash engine-ohos/scripts/build-engine.sh --abi x86_64`：成功，45 个 SPIR-V，产物清单中 `spk_local_mask_apply.spv` 6260 B，短哈希 `bf3e73ec`。
- Metal：全仓库检索 `local_mask|local_adjust` 仅命中 `params.cpp` / `params.hpp` / `pipeline.cpp` / `gpu/vulkan_gpu.cpp` / shader 自身；`shaders/nodes.metal` 无该 kernel（shader 头注释也写明 “no Metal counterpart exists”）。**无可同步的 Metal 实现**，本轮不新增未接入渲染链的 Metal 代码。

## 8. 未做 / 待补

- 按要求未打包、未改版本号、未更新文档版本行。
- 真机 Vulkan 验证待补（本报告为 Windows 宿主 Vulkan 结果）。
