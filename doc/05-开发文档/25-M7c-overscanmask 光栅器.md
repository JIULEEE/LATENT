# M7c：`spk_overscan_add_mask` kernel 与 `ovs_rasterise` 桩

- 日期：2026-11-03
- 补丁：`0006-P-03b-overscan-add-mask-kernel.patch`（3 文件 +52/−2）
  `0007-P-03b-overscan-rasterise-stub.patch`（3 文件 +63/−39）
- 定位：`19-M7-overscan实施计划.md` §5 Stage B 的第二半。Stage C 的 coverage 光栅器**未做**。

## 0 状态

| | |
|---|---|
| `spk_overscan_add_mask.comp`（48 行，直译 `overscan.metal:208-229`） | ✅ |
| SPIR-V 3,972 B，总数 37 → **38**，rawfile 76 → **77** | ✅ |
| 五处登记 + arm64 引擎 + HAP 构建 | ✅ `LATENT-v0.5.3-arm64-sign.hap` 19,936,907 B |
| `ovs_rasterise` 的 bbox（非 Apple） | ✅ 与 Apple 分支同式，`x0/y0` 真实 |
| mask 真的被叠加 | ❌ 占位符：算完 bbox 返回 `false`、`w = h = 0` |
| 真机验证 | ❌ `hdc list targets` 恒为 `[Empty]` |

## 1 直译决策（3 条）

| Metal | GLSL 450 | 为什么 |
|---|---|---|
| `uint i [[thread_position_in_grid]]` | `spk_global_index()` | 与 canvas kernel 同因：大 dispatch 被折成多行 workgroup，`gl_GlobalInvocationID.x` 会让第二行重复第一行 |
| `int(i % mw)` | `int(i % uint(M.value[2]))` | `gl_GlobalInvocationID.x` 是 `uint`，`%` 两边须同为无符号 |
| `device float* cv` 形参 | `layout(binding=3) buffer` + `canvas.value[]` | GLSL 无指针形参 |

刻意不动：`cv[o] += c * M[6..8]` 保持 read-modify-write（canvas 不能 `writeonly`，也不换 `imageAtomicAdd`——
曝光是 float，原子加会改变舍入顺序）；越界判断顺序、`c <= 0.0f` 早退原样保留；无 `precise`、无 fast-math。

## 2 binding 表

| binding | 名字 | 类型 | 宿主参数（`overscan.cpp:2336`） |
|---|---|---|---|
| 0 | `mask` | `buffer float[]` 只读 | `Arg::buf(mb)`，`w*h` coverage |
| 1 | `M` | `buffer float[]` 只读，9 个 | `Arg::inline_bytes(M, 9)` = `x0,y0,mw,mh,cw,ch,e_r,e_g,e_b` |
| 2 | `n` | `buffer uint[]` 只读，1 个 | `Arg::inline_bytes(n, 1)` = `w*h` |
| 3 | `canvas` | `buffer float[]` 读-写 | `Arg::buf(canvas.buf)`，`cw*ch*3` |

`M` 是 **inline 9 float**：`inline_bytes` 被包成普通 storage buffer，所以 `.comp` 里写 `buffer` 不是 `uniform`。

## 3 登记点（5 处）

`src/gpu/vulkan_gpu.cpp:97` · `CMakeLists.txt:147`（37→38）· `build-engine.sh:147`（`"37"`→`"38"`）·
`build-hap.sh:63`（`EXPECTED_SPV=37`→`38`，`EXPECTED_RAW=39+38=77`）· `resourceService.ets:24`（`76`→`77`）。

## 4 `ovs_rasterise` 为什么只做 bbox

做：合法性守卫 → 逐 op 求 film-mm 包围盒（`Text` 用 `len = (0.75*size_mm*hscale + tracking_mm*(scale_advances?hscale:1))*text.size() + size_mm`，四角 `a ∈ {-0.3*size_mm, len}`、`b ∈ {-1.1*size_mm, 0.4*size_mm}`）→ `pad = 3.0 + 3.0*g.blur_mm/L.px` 夹到画布 → 写 `x0/y0`。
不做：填 `cov`。真 coverage 要 even-odd scanline + `penumbra` 面积 + `hscale`/`skew` 仿射字形（4–5 人日），
且依赖画布调度层的真机证据。返回 `false` 且 `w = h = 0` 还有硬约束：零尺寸 dispatch 在 Vulkan 非法，
`node_overscan` 的 `if (!ok) continue;` 正好跳过。

为此把 `Op` / `Group` 从 `overscan.cpp` 匿名命名空间搬到 `overscan_host.hpp`（`namespace spk`）：
原先只有 `struct Group;` 前置声明，`overscan_host.cpp` 看到的是不完整类型，连 bbox 都算不了。字段一个没动。

## 5 构建证据

```
glslang_validator -V --target-env vulkan1.0 → 3,972 B（0 error 0 warning）
build-engine.sh --abi arm64 → spk_overscan_add_mask.spv 3972 B 3cb5cf05 → SPIR-V: 38 个
build-hap.sh --app --name LATENT-v0.5.3-arm64 → HAP 内 .spv: 38（期望 38），sha256 4d4970fd…
```
`app.json5`：`versionCode 530`、`versionName "0.5.3"`。

**偏差**：任务书写 spv 8–16 KB，实测 3,972 B。那是 238 行画布 kernel（29 KB）的量级，48 行加法 kernel 不可能达到；
引擎最小 kernel 也有 1,872 B。没有为凑体积塞无用代码。

## 6 补丁复核

两个补丁均在手工还原的 base 树上 `patch -p1 --binary` 后与工作树 `diff -q` 全部一致。
`0006` 的 `vulkan_gpu.cpp` hunk 报 `fuzz 2`（`0005` 报 `fuzz 1`，同类 MSYS 行为），落点正确、输出逐字节一致。
行尾按段落混排：`.cpp`/`CMakeLists.txt` 的 hunk 用 CRLF，`.comp` 新文件 hunk 用 LF。用 `patch --binary`，不要 `git apply`。

## 7 未验证

1. **stage 11 的画布调度依赖 stage 10 几何**：`L.valid`、`canvas_w/h > 0` 真机未证实，stage 10 的 7 组断言一次没跑。
2. 因此 add_mask 的 dispatch **从未发生**（`ovs_rasterise` 恒 `false`，没有 mask 上传）。
3. `i → (x,y)` 是单射、canvas 每像素只被一个 invocation 命中，理论无竞争，但**未实测**。
4. `spk_render("live")` 的输出尺寸 / 像素差 / 耗时未测。

## 8 回滚 / 下一步

```
patch -p1 -R --binary < ../../patches/0007-P-03b-overscan-rasterise-stub.patch
patch -p1 -R --binary < ../../patches/0006-P-03b-overscan-add-mask-kernel.patch
```
再把 38/77 改回 37/76、删掉 `app/.../rawfile/spk/vulkan/spk_overscan_add_mask.spv`、`app.json5` 退回 `520 / "0.5.2"`。

下一步：真机跑 stage 10 → stage 11 出纯画布图 → Stage C 把 `return false` 换成真 coverage 并打开 `w/h`。
