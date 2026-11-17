# M7a：overscan 几何与参数解封（P-03a / stage 10）

- 日期：2026-11-03
- 前置：`0001-P-06`、`0002-P-01`、`0003-P-02` 已应用（见 `12-M5-1-补丁验收.md`、`17-M5-2-contrast-mask移植.md`）
- 施工依据：`19-M7-overscan实施计划.md` §5「Stage A / stage 10」
- 本阶段**只做几何**：不写字码、不写任何 `.comp`、不加 kernel

---

## 0 一句话结果

`overscan_active: true` 不再被拒绝，`spk_overscan_geometry()` 由**真实现**回答，
`unsupported_features` 从 `["overscan","date_imprint"]` 降到 `["date_imprint"]`；
四个 overscan kernel 仍缺席，所以**画面还是出不来**（这是 Stage B 的事），
本阶段的正确性由 geometry JSON 与物理量断言保证。

arm64 构建通过：`libentry.so` 1,161,472 B、`libspektralab_engine.a` 1,229,598 B、SPIR-V 仍 36 个。

---

## 1 改了什么

### 1.1 `src/pipeline/overscan.cpp`（唯一被 Apple 污染的翻译单元，现在两端共用）

| 位置 | 改动 |
|---|---|
| `:25` | 三个 Apple 头（`Accelerate` / `CoreGraphics` / `CoreText`，原 `:22-24`）移入 `#if defined(__APPLE__)` |
| `:41` | 非 Apple 改为 `#include "overscan_host.hpp"` —— 平台缝从"三个系统框架"收缩成"三个函数" |
| `:876` / `:896` / `:1401` | `rasterise()` / `make_text()` / `text_width()` 三个函数的**函数体**按 `__APPLE__` 分叉：Apple 走原 CoreGraphics/CoreText 代码，非 Apple 转调 `ovs_rasterise` / `ovs_text_width` |

**这是本阶段最重要的结构决定**：`overscan_layout`（10 种画幅表、片门 SDF、齿孔相位、漏光几何、
`kPairAdvanceMM` 等）与 macOS 版**是同一份源码、同一份浮点运算**，因此几何天然逐位一致，
不存在"移植版和 Mac 版画幅差 0.3 mm"这类问题。Stage C/D 之后画布合成也复用这份 layout。

### 1.2 新增 `src/pipeline/overscan_host.{hpp,cpp}`（平台缝）

```cpp
bool ovs_rasterise(const OverscanLayout&, const Group&, std::vector<float>& cov,
                   int& x0, int& y0, int& w, int& h);
double ovs_text_width(const char* font, double size_mm, const std::string& text,
                      double tracking_mm, double hscale);
bool ovs_text_ready();
```

Stage A 的三个实现全是桩（`overscan_host.cpp:10-24`）：`ovs_rasterise` 返回 `false`、
`ovs_text_width` 返回 `0.0`、`ovs_text_ready` 返回 `false`。
**Stage C 只替换这三个函数体，`overscan.cpp` 不再需要改动** —— 这正是计划 §5 想要的接缝。

### 1.3 `src/pipeline/windows_unported.cpp`：整段占位实现进开关

`:15` `#if !defined(SPK_ENABLE_PORTED_OVERSCAN)` … `:52` `#endif`，包住 8 个上游占位实现
（`overscan_wanted` / `overscan_gate_long_mm` / `overscan_frame` / `set_overscan_frame` /
`overscan_geometry_json` / `node_overscan` / `node_overscan_film_present` / `node_overscan_light`）。

**注意这两个不是拒绝函数**：`overscan_gate_long_mm()` 决定全链像素 pitch（`pipeline.cpp:100`、
`pipeline.cpp:1861-1862`），`overscan_frame()` 决定 session 缓存的画布尺寸（`engine.cpp:1116`）。
计划 §0 已指出：只删守卫不实现会让所有微米级效果静默错位。本阶段让 `overscan.cpp` 的真实现
被编进来，两者都从真实 layout 取值。

### 1.4 `src/pipeline/windows_unported.hpp`

`windows_unported_error(di, latitude, mask, overscan, date)` 里 `overscan` 的拒绝语句移进
`#if !defined(SPK_ENABLE_PORTED_OVERSCAN)`；`date` 保持无条件拒绝（Stage E 才解封），文案一字未改。

### 1.5 `engine.cpp`：capabilities 再降一项

`:326` 起三级嵌套：

```cpp
#ifdef SPK_ENABLE_PORTED_FEATURES
#  ifdef SPK_ENABLE_PORTED_OVERSCAN
        const char* const kUnported[] = {"date_imprint"};
#  else
        const char* const kUnported[] = {"overscan", "date_imprint"};
#  endif
#else
        // 上游五项
#endif
```

### 1.6 `CMakeLists.txt`

`if(SPK_ENABLE_PORTED_FEATURES AND NOT APPLE)` 块内追加
`src/pipeline/overscan.cpp`、`src/pipeline/overscan_host.cpp`，并定义
`SPK_ENABLE_PORTED_OVERSCAN=1`。**kernel 列表未动**（仍 34 上游 + 2 个 mask = 36）。

### 1.7 探针：`spike/spike_core.cpp` 新增 `run_stage10()`（`:1290`）+ `case 10`（`:1573`）

七组断言，全部**不渲染**：

| 组 | 验什么 |
|---|---|
| `[0]` | 无引擎也能跑：`windows_unported_delta_error` 对 `overscan_active` 返回 null、对 `date_imprint_active` 返回原文案 |
| `[1]` | capabilities：`unsupported_features` 必须**恰好** `[date_imprint]` |
| `[2]` | R7：overscan 打开时 `spk_warm_up` 仍返回 `SPK_OK`（64×64 探针帧必然失败，但不致命） |
| `[3]` | 135 / 1200×800：`mm_per_px == 36.25/1200`、`H*px ∈ (34.8, 35.2]`、`W*px ∈ (36.25+1.4, 36.25+2.0)`、`(H-800)/2*px ∈ (5.3, 5.45)` |
| `[4]` | 120 6×6：`H*px ∈ (60.7, 61.3]` |
| `[5]` | 10 种格式 × vertical × pair 全组合不报错；未知格式报 `overscan: unknown format '110'` 且含 `format` 字段 |
| `[6]` | 同 seed 两次 geometry JSON 逐字节相同；改 `frame_seed` 后尺寸或相位变化 |

阈值全部来自上游自带验收脚本 `tests/overscan_checks.py:131-154` / `:162-176`，
即**上游对真实底片的测量带**，不是我们自己编的数。

---

## 2 构建与静态验证（已执行）

```bash
cd engine-ohos && bash scripts/build-engine.sh --abi arm64
```

| 项 | 值 |
|---|---|
| `build-verify/arm64/libentry.so` | 1,161,472 B（P-02 时为 1,005,752 B） |
| `build-verify/arm64/engine/libspektralab_engine.a` | 1,229,598 B（P-02 时为 973,988 B） |
| SPIR-V | **36 个**（未变；Stage A 不加 kernel） |
| 警告 | 与 P-02 相同的 2 个既有 C-linkage 警告，无新增 |

符号验证（`llvm-nm -C`）：`libspektralab_engine.a` 里出现**真实现**
`Pipeline::overscan_wanted` / `overscan_gate_long_mm` / `overscan_frame` /
`overscan_geometry_json` / `overscan_layout` / `overscan_params_block`（6 个符号、10 处引用），
`libentry.so` 里 `grep "overscan is not implemented"` **为 0** —— 占位桩已被替换。

探针 HAP：

```bash
bash scripts/build-hap.sh --name latent-probe-v7-arm64
```

| 产物 | 大小 | sha256 前缀 |
|---|---|---|
| `dist/latent-probe-v7-arm64-sign.hap` | 22,604,995 B | `070d4c73` |
| `dist/latent-probe-v7-arm64-unsigned.hap` | 22,488,049 B | `a0b8b253` |

HAP 内 `.spv` 36 个；`libs/arm64-v8a/libentry.so` 里 `STAGE 10` 字符串出现 3 次 → stage 10 已编进包。

---

## 3 补丁

`engine-ohos/patches/0004-P-03a-overscan-geometry.patch`（7 个文件，+509/−17，仅覆盖
`upstream/engine/` 内部；spike 与 hap 的构建脚本改动不进补丁，它们是我们的探针工程）。

**独立复核（主代理执行）**：临时仓库里放「0001+0002+0003 已应用」的 9 个文件
（与工作树逐字节一致，见 `17-…md` §5.1），`git apply --check` 通过 → `git apply` 后
`CMakeLists.txt` / `engine.cpp` / `windows_unported.{cpp,hpp}` / `overscan.cpp` /
`overscan_host.{cpp,hpp}` 7 个文件与工作树**逐字节相同**。

---

## 4 未验证（重要，不要当成已验证）

1. **stage 10 的 7 组断言没有执行过**。原因：`hdc list targets` 为空（真机掉线），
   而引擎的 `spk_engine_create` 需要 Vulkan 设备，Windows 主机上没有可用 ICD，
   断言无法在宿主上跑。断言代码在 `spike/spike_core.cpp:1290-1470`，装
   `latent-probe-v7-arm64-sign.hap` 后点 `stage 10` 即可得到 PASS/FAIL 逐行输出。
2. **物理量断言的阈值是上游对 macOS 版的测量带**，Maleoon 上是否落在同一带内待真机确认
   （理论上应该落，因为 layout 是同一份源码、同一份 double 运算）。
3. **R7 的副作用未实测**：overscan 打开后 `warm_up` 的 kernels 步骤会失败
   （64×64 探针帧不匹配任何画幅，`engine.cpp:704-716` + `overscan.cpp:538-541`）。
   代码层面确认 `spk_warm_up` 对失败的步骤不返回错误，但真机日志未取。

---

## 5 已知限制（写下来免得下阶段踩）

- `SPK_ENABLE_PORTED_OVERSCAN` 在 `upstream/engine/CMakeLists.txt:88`、
  `hap/entry/src/main/cpp/CMakeLists.txt:71`、`spike/CMakeLists.txt:17` 三处**各自硬编码为 1**，
  不是 `option()` 变量，所以 `-DSPK_ENABLE_PORTED_OVERSCAN=OFF` 不会传播。
  当前无影响（没人会关它），但注释里"cannot drift"的说法不成立 —— 后续若要支持关闭，
  应在 engine 的 CMakeLists 里 `option(SPK_ENABLE_PORTED_OVERSCAN ... ON)` 并由两个子工程读缓存变量。
- Stage A 之后**画布仍然出不来**：`node_overscan` 会调用 4 个不存在的 kernel 而失败
  （`find_kernel` 返回 nullptr → `Vulkan kernel not ported: spk_overscan_canvas`）。
  这是预期行为，Stage B 补 `spk_overscan_canvas.comp` 后才出图。
- `rasterise`/`make_text`/`text_width` 的非 Apple 分支是桩，所以**片边字码与日期背印一个都不会画**
  （Stage C/E）。

---

## 6 回滚

```bash
cd engine-ohos/upstream/engine && git apply -R ../../patches/0004-P-03a-overscan-geometry.patch
```

或关闭总开关（回到"上游拒绝 overscan"的行为，`overscan.cpp` 不再编译）：

```bash
bash scripts/build-engine.sh --abi arm64 -DSPK_ENABLE_PORTED_FEATURES=OFF
```

探针侧回滚：删 `run_stage10()`（`spike_core.cpp:1290-1470`）与 `case 10`（`:1573`）。

---

## 7 下一步（Stage B / stage 11）

1. 新写 `src/shaders/vulkan/spk_overscan_canvas.comp`（计划 §3.3：8 个 helper 从
   `overscan.metal:39-142` 直译）
2. `vulkan_gpu.cpp` kernel 表 +1 → 37；`CMakeLists.txt` / `build-engine.sh` / `build-hap.sh` 的
   期望值 36 → 37
3. 验收：`spk_render("live")` 返回 0 且尺寸 == `canvas_w/h`；画幅内部与关 overscan 渲染的
   平均绝对差 < 1e-3；孔边缘 10–90% 过渡宽度中位数 ∈ [35,75] µm；同 seed 两次逐字节相同；
   live 档 ≤ 25 ms
4. **风险 R2 要在这里就量**：float32 三通道画布 24 MP ≈ 300 MB，峰值可能破 1 GB；
   超预算则加画布像素上限报 `SPK_ERR_USER`（计划 §7.7，需要产品确认「45 MP 导出不支持 overscan」）
