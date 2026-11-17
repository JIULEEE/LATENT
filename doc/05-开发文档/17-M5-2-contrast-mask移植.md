# M5-2：contrast mask（RFC-024 虚拟对比蒙版）移植到非 Apple 后端（P-02）

日期：2026-11-03。基线：上游 commit 4e4a5e9 + 已应用补丁 0001（P-06 progress mutex）、0002（P-01 enable SL & DI）。
本补丁导出为 `engine-ohos/patches/0003-P-02-contrast-mask.patch`（187 行，6 个文件，+48/−17）。

## 1. 背景与目标

RFC-024 的虚拟对比蒙版（virtual contrast mask）上游只在 macOS 编译：宿主半边
`src/pipeline/contrast_mask.cpp` 依赖 `dispatch/dispatch.h`，非 Apple 平台由
`windows_unported.cpp` 提供五个「直接拒绝」的同名函数，Vulkan kernel 表里也没有
对应的 `spk_mask_reduce` / `spk_mask_epilogue` 两个 kernel（GLSL 源文件已存在但从未编译）。

P-02 目标：让 contrast mask 在鸿蒙 arm64（Vulkan 后端）上真正编译进引擎、运行到渲染路径，
且行为可通过开关关闭（回到上游原样的拒绝）。overscan / date imprint 的拒绝逻辑保持不动。

## 2. 逐文件改动

### 2.1 `upstream/engine/src/pipeline/contrast_mask.cpp`（宿主半边，去 dispatch 依赖）

| 位置 | 改动 |
|---|---|
| 31–33 行（原 31 行） | `#include <dispatch/dispatch.h>` 移入 `#ifdef __APPLE__`（37 行起），非 Apple 不再包含 |
| 100–116 行 | `for_each_line()` 模板：Apple 分支保留原 `dispatch_apply_f` 实现（109–113 行），非 Apple 走 `for (uint32_t line = 0; line < lines; ++line) fn(line);`（114 行）。模板上方追加 P-02 注释说明这是注释所指的「串行循环」 |

为什么结果不变：源码注释（100–104 行）已经写明——每个 line 只写自己的输出、只读共享输入，
且每个输出仍由单一线程按相同顺序累加，所以与串行循环**逐位相同（bit-identical）**，
不同的只有墙钟时间（实测 45 MP live 档：串行 Gaussian 约 260 ms / 275 ms，scale 0.093 时约 600 / 631 ms）。
`dispatch_apply_f` 在这里只是并行调度器，不参与数值。

### 2.2 `upstream/engine/src/pipeline/windows_unported.cpp`（拒绝实现）

- 46–49 行：五个 contrast mask 函数（`contrast_mask_wanted` 50、`release_contrast_mask` 53、
  `prepare_contrast_mask` 57、`contrast_mask_field` 66、`node_contrast_mask_epilogue` 72）
  整体包进 `#if !defined(SPK_ENABLE_PORTED_FEATURES)` … `#endif`（76 行）。
- 关掉开关时行为与上游完全一致；打开时真实现来自 2.1 编译进来的 `contrast_mask.cpp`。
- overscan / date imprint 的拒绝（9–39 行）**一行未动**。

### 2.3 `upstream/engine/src/pipeline/windows_unported.hpp`（错误开关）

- 24–26 行：`#ifdef SPK_ENABLE_PORTED_FEATURES` 分支补 `(void)mask;`，
  30 行的 mask 拒绝移入 `#else` 分支（与 di/latitude 同列）。
- 8–12 行：头注释更新为 P-01 + P-02 三个已移植项；52–53 行 delta 门注释同步。
- 效果：`spk_open`（`Pipeline::build` → `windows_unported_error(params_)`）与
  `spk_set_params`（engine.cpp:1722 附近的 delta 门）都不再拒绝 `contrast_mask_active`。

### 2.4 `upstream/engine/src/pipeline/engine.cpp`（capabilities）

- 325 行：`SPK_ENABLE_PORTED_FEATURES` 分支的 `kUnported[]` 从
  `{"contrast_mask","overscan","date_imprint"}` 改为 `{"overscan","date_imprint"}`，
  capabilities 不再把 contrast mask 列为 unsupported。`#else` 分支（327 行）未动。

### 2.5 `upstream/engine/src/gpu/vulkan_gpu.cpp`（kernel 表）

- 91–95 行：`kKernels[]` 末尾新增两项：

```cpp
{"spk_mask_reduce",  7, kWorkgroup},
{"spk_mask_epilogue", 8, kWorkgroup},
```

- 绑定数与 dispatch 调用一致（`contrast_mask.cpp` reduce 处 7 个 buffer 参数、epilogue 处 8 个），
  也与 `.comp` 的 `layout(binding=0..5/7)` 对齐：reduce = cmy/chd/base/ixs/p/meta/out（0–6），
  epilogue = cmy/chd/base/ixs/p/coef/meta/out（0–7）。
- workgroup 用 `kWorkgroup`（256，vulkan_gpu.cpp:52），与两个 `.comp` 的
  `layout(local_size_x = 256)` 一致。

### 2.6 `upstream/engine/src/shaders/vulkan/spk_mask_epilogue.comp`（shader 修正）

已存在的两个 `.comp` 首次真正编译，暴露两个与 Metal/GLSL 方言相关的错误：

| 位置 | 原文 | 改为 | 原因 |
|---|---|---|---|
| 63、79 行 | `rsqrt(...)` | `inversesqrt(...)` | Vulkan GLSL 无 `rsqrt` 内建；`inversesqrt` 是同一函数的 GLSL 标准名 |
| 90、91、94 行 | `(float)px` 等 C 风格转型 | `float(px)` 构造转型 | 本工具链 glslang 在表达式上下文不接受 C 风格转型（`unexpected RIGHT_PAREN`） |

数值语义不变（同名内建 / 同一转型）。

### 2.7 `upstream/engine/CMakeLists.txt`

- 43–51 行：`SPK_ENABLE_PORTED_FEATURES` 注释与 option 描述加入 contrast mask。
- 72–80 行：`if(SPK_ENABLE_PORTED_FEATURES AND NOT APPLE)` 块内新增
  `target_sources(spektralab_pipeline PRIVATE src/pipeline/contrast_mask.cpp)`（76 行）。
  开关关闭时不编译，`windows_unported.cpp` 的拒绝仍在——与上游行为对齐。
- 138 行：`SPEKTRALAB_VULKAN_KERNELS` 列表追加 `spk_mask_reduce spk_mask_epilogue`（34 → 36 个）。

### 2.8 `engine-ohos/scripts/build-engine.sh` / `build-hap.sh`

- build-engine.sh:2 头注释 34 → 36；147 行 `spv_count` 校验 34 → 36。
- build-hap.sh:63–65 新增 `EXPECTED_SPV=36`（`--app` 时 34）与 `EXPECTED_RAW=$((39+EXPECTED_SPV))`，
  96、127、133、226 行各校验/提示改用变量。**`--app` 分支（app/ 正由他人改动）数字保持 34/73 不变。**

### 2.9 `engine-ohos/spike/spike_core.cpp`（stage 9 冒烟）

- 1092–1219 行：新增 `run_stage9()`，结构对齐 stage 8：
  - [0] 无引擎的 delta 门检查：`windows_unported_delta_error({"contrast_mask_active":true})`
    期望 accepted（补丁前返回 refusal 文案）；
  - [1] capabilities 解析 `backend.unsupported_features`，确认不再含 `contrast_mask`；
  - [2] mask OFF 的 live 渲染基线（1600 长边）；
  - [3] `contrast_mask_active:true, contrast_mask_highlights:1.0` 开 mask 的 live 渲染，
    打印 status / engine ms / wall ms / 尺寸 / reprint / progress JSON，
    再用 `spk_set_params({"contrast_mask_active":false})` 验证 delta 门；
  - [4] off/on 对比行 + 最终结论（值本身仍需真机验证）。
- 1247 行：`case 9:` 接入 switch，default 文案改 `0..9`；文件头注释加 stage 9 条目。

## 3. 构建结果（arm64，Release）

命令：`cd engine-ohos && bash scripts/build-engine.sh --abi arm64`

| 项 | 值 |
|---|---|
| 配置 | 2.0 s；编译 67/67 目标，6.4 s（-j20） |
| `build-verify/arm64/libentry.so` | 1,005,752 B |
| `build-verify/arm64/engine/libspektralab_engine.a` | 973,988 B |
| SPIR-V | 36 个；`spk_mask_reduce.spv` 8,228 B、`spk_mask_epilogue.spv` 13,680 B |
| 警告 | 仅 2 个既有 C-linkage 警告（engine.cpp:1841/1912，与本次改动无关） |

首次编译失败两次，均已修复（见 2.6）。链接期即验证了符号替换：
`llvm-nm` 显示 `libentry.so` 里是 `contrast_mask.cpp` 的真实现
（`Pipeline::prepare_contrast_mask` / `contrast_mask_field` / `node_contrast_mask_epilogue` 等），
`windows_unported` 的拒绝版本不再出现。

## 4. 探针 HAP 与 stage 9

命令：`bash scripts/build-hap.sh --name latent-probe-v6-arm64`

- 产物：`engine-ohos/dist/latent-probe-v6-arm64-sign.hap`，22,164,110 B，
  sha256 前缀 `9501e8d3`（unsigned 22,036,049 B / `f47b91ac`），`verify-app` 通过。
- HAP 内 36 个 `.spv`（含两个 mask kernel）；`libs/arm64-v8a/libentry.so` 含
  `STAGE 9: P-02 contrast mask on the live tier` 字符串与两个 kernel 名——**stage 9 代码路径已编译进 HAP**。
- `hdc list targets` 为空（无真机连接），按约定**未安装、未取回设备数值**。
  stage 9 在真机上的预期读数：`[0] contrast_mask_active accepted`、
  `[1] contrast_mask advertised unsupported: no`、`[3] spk_render status 0 (SPK_OK)`、
  `[4] on 相对 off 的 engine ms 增量`。任一不符即回滚。

## 5. 尚未验证

1. **真机数值**：stage 9 的实际耗时、内存、progress JSON 都未在设备上跑过（无设备）。
2. **视觉正确性**：Vulkan 版 `spk_mask_reduce/epilogue` 的输出与 Metal 版是否逐位一致
   （尤其 `inversesqrt` 与 Metal `rsqrt` 的 ULP 差异）未比对。
3. **性能代价**：宿主串行 Gaussian 在 arm64 上的墙钟开销（上游实测数据来自 Intel Mac）未知；
   若 live 档超预算，可后续把 `for_each_line` 的非 Apple 分支换成 `std::thread` 池——算法不变。
4. kernel 表绑定数只做了静态核对（.comp binding 声明 + dispatch 参数个数），未在 GPU 上跑过 dispatch。

## 5.1 补丁链独立复核（2026-11-03，主代理）

在干净临时仓库里把当前工作树 9 个文件先 `git apply -R` 逆序剥掉 0003→0002→0001 得到基线，
再正序 `git apply` 0001→0002→0003，逐文件 `diff` 与工作树比对：**9 个文件全部一致**
（CMakeLists.txt / vulkan_gpu.cpp / contrast_mask.cpp / engine.cpp / pipeline.cpp / pipeline.hpp /
timer.hpp / windows_unported.cpp / windows_unported.hpp）。
结论：三补丁链可从上游基线一次复现当前引擎树，无隐性手改。

## 6. 回滚方法

- 应用层回滚：`cd engine-ohos/upstream/engine && git apply -R ../../patches/0003-P-02-contrast-mask.patch`
  （对已应用 0001→0002 的树；已验证 `git apply --check` 正序可用）。
- 关闭而不回滚：CMake `-DSPK_ENABLE_PORTED_FEATURES=OFF` 重新配置，恢复上游拒绝行为
  （此时 `contrast_mask.cpp` 不编译、五个拒绝函数重新生效）。
- HAP/脚本侧：build-hap.sh 的 `EXPECTED_SPV` 回 34、build-engine.sh:147 回 34 即可回到 34-kernel 布局。
- spike 回滚：删 `run_stage9()`（spike_core.cpp:1092–1219）、`case 9:`（1247 行）与文件头 stage 9 注释。
