# M7c：`ovs_rasterise` 覆盖率光栅器（Stage C 前半）

- 日期：2026-11-03
- 补丁：`0008-P-03c-overscan-coverage-raster.patch`（1 文件 +256/−17）
- 定位：`19-M7-overscan实施计划.md` §5 Stage C 的前半。Stage C 的后半（画布调度 / 与
  `spk_overscan_add_mask` 的联调）、Stage D/E/F 仍未做。

## 0 状态

| | |
|---|---|
| bbox（Poly 顶点 / Circle 半径 / Text 旋转四角、`pad = 3 + 3·blur_mm/px`、裁剪） | ✅ 与 `overscan.cpp:870-900` 逐式一致（Stage B 已写，本次原样复用） |
| Poly 填充：even-odd，y 方向子扫描线、x 方向解析 | ✅ `kSubY = 8`，含顶点的行 `kSubYVertex = 64` |
| Circle：解析像素覆盖率（不是逐点采样） | ✅ 误差 ≤0.07/255（对 256×256 超采样） |
| Text：`ovs_text_ready() == false` 时整 op 跳过、不写 cov | ✅ |
| 高斯：`sigma = blur_mm/px`，`> 0.3` 才做，半径 `ceil(3σ)`，可分离、edge extend、先横后纵 | ✅ 与 Apple 分支同参数同顺序 |
| `gain` clamp 到 `[0,1]` | ✅ `std::clamp(float(op.gain), 0.0f, 1.0f)` |
| 确定性：同一 `Group` 两次调用逐字节相同 | ✅ host `memcmp` 通过 |
| 覆盖率误差 | ✅ 实测 max **0.81/255**（承诺 ≤2/255） |
| 边缘过渡单调 | ✅ host 实测单调，边缘像素 = 亚像素覆盖率 |
| 真机 stage 11 | ❌ 未跑（`hdc list targets` 恒为 `[Empty]`） |
| 与 Apple 输出逐位一致 | ❌ 未测，且**不承诺**（见 §2） |

改动只在 `upstream/engine/src/pipeline/overscan_host.cpp`：`ovs_rasterise` 从「算完 bbox
`return false`」变成真填 `cov` 并 `return true`。`overscan.cpp`、`overscan_host.hpp`、
`pipeline.hpp`、任何 `.comp`、`CMakeLists.txt` 都没动（SPIR-V 仍是 38 个）。

## 1 算法选择：为什么不用超采样

任务书直接给了结论，这里补上量化的理由。

**几何**：135 的画布在全分辨率导出时是 8189 × 约 6000 px，一条边缘条带（一个 imprint
`Group` 的 bbox）就是 8189 × 512 ≈ 4.19 Mpx。

**超采样的代价**：4×4 超采样 = 每像素 16 次 inside 测试，条带就是 67 M 次；按解析路径
实测的每采样成本（≈1.5 ns）估，**单组 ≈100 ms**，一次导出 8–12 个 `Group` 就是 0.8–1.2 s，
而且是纯 CPU（Vulkan 那边的 canvas kernel 还没跑）。这不是「慢一点」，是把全分辨率导出的
预算吃光。

**解析路径**：y 方向用 `kSubY` 条子扫描线（中点法），x 方向解出区间端点后按部分覆盖写入。
复杂度是「每行 O(边数 log 边数) + 每行 O(w) 次加法」，实测 8189 × 482 条带**纯填充 1–2 ms**
（≈2 Gpx/s 量级），加 5 tap 双向模糊 10–11 ms。

**误差来源与 `kSubYVertex = 64`**：中点法对「一行内 span 长度随 y 线性变化」是精确的，
误差只出现在**行内有顶点**的行（水平边、尖刺）——那里 span 长度是分段线性的，一行内只有一个
中点值。实测（host，对精确多边形面积）：全部用 `kSubY = 8` 时，带亚像素偏移的轴对齐矩形
**max 12.75/255**，超出承诺的 2/255；把「含顶点的行」提到 64 条子扫描线后降到 **0.80/255**。
代价可以忽略：一个多边形只有 1–2 行命中这条路径。

这与任务书「`kSubY = 8` 条子扫描线」的建议有出入，是**有意的偏差**，理由就是上面那组数字；
不是为了让数字好看而加精度，是因为 8 条达不到任务书自己要求的 ≤2/255。

**圆**：`disc_pixel_area()` 是解析的——先用最近/最远点判整格内/外，再把圆与像素方格的交点
（≤8 个 y 断点）排序，逐段按「整宽 / 左裁 / 右裁 / 自由」四类用圆弓形原函数
`∫√(r²−u²)du = ½(u√(r²−u²) + r²asin(u/r))` 精确积分。对 256×256 超采样的最大误差
0.07/255（r = 0.8 / 3.7 / 10.3 px 三个尺度）。

## 2 与 CG 的差异

**不承诺逐位一致**，承诺两条：**覆盖率误差 ≤2/255**、**边缘 1 px 内过渡单调**。两条都在
host 上实测过（§0 表、§5 证据），真机上未测。

| | Apple（CG） | 本实现 | 影响 |
|---|---|---|---|
| 位深 | 8 bit 灰度位图，最后 `px[i]/255` | `float` 累加，最后 clamp 到 [0,1] | CG 量化到 1/255，本实现连续；逐位一致不可能，也不需要 |
| 同一 `Group` 内多 op 重叠 | `CGContextFillPath` 的 source-over：后画的覆盖先画的 | `cov += gain·coverage`，全组画完再 clamp | 不重叠时等价；**重叠时本实现更亮**。overscan 的 `Group` 由互不重叠的 `rect()` 组成，实践等价；这一点**未验证**（见 §7） |
| even-odd | `CGContextEOFillPath` | 子扫描线交点排序后偶数-奇数配对 | 同规则 |
| 抗锯齿 | CG 自己的覆盖率（FreeType/AAGG 类，不可控） | y 8 级（顶点行 64 级）× x 解析 | 都是「≈1 px 过渡」，形状不同 |
| 高斯 | vImage，`kvImageEdgeExtend`，横→纵 | 同 `sigma`、同 `radius = ceil(3σ)`、同 `exp(-0.5i²/σ²)` 归一化、同顺序、index clamp = edge extend | 核相同；累加顺序不同（float 逐 tap 累加 vs vImage 内部实现） |
| 文字 | CoreText 光栅化 | **跳过**（`ovs_text_ready() == false`，Stage F） | 当前 `Group` 里的 Text op 不产生任何像素 |

`cov` 在模糊前统一 clamp 到 [0,1]：这是为了让重叠累加不爆到 >1，也让模糊核的输入有界。

## 3 性能预算

host 实测（x86_64，MSYS2 mingw g++ 16.1，`-O2`，best of 3）：

| 场景 | 尺寸 | 耗时 |
|---|---|---|
| 边缘条带，含 5 tap 双向高斯（σ = 0.5 px） | 8189 × 482 = 3.95 Mpx | **10–11 ms**（≈360 Mpx/s） |
| 同上，纯填充（blur_mm = 0） | 同上 | **1–2 ms** |
| 一个 135 片门矩形（80% 画面），含高斯 | 7010 × 440 = 3.08 Mpx | 7–9 ms |

**估算**（不是实测）：arm64 单核跑同类可分离卷积一般比 x86 单核慢 2–4×，所以一条全分辨率
条带估 **25–45 ms**；一次导出按 8–12 个 `Group` 算，overscan 的 host 侧总成本估
**0.2–0.5 s**。这个数在 Stage C 后半（画布 kernel 与 add_mask 联调）时要用真机数据替换。

**内存**：`cov` 与模糊的临时缓冲各 `4·w·h` 字节。全分辨率条带 8189 × 512 时各 16.8 MB，
峰值 ≈33.5 MB；这是每 `Group` 一次性的，`node_overscan` 逐组处理、用完即弃。

## 4 stage 11 的 5 条断言：编译期可验证 / 需真机

| # | 断言 | 分类 | 说明 |
|---|---|---|---|
| 1 | `overscan_geometry` 对 135 返回 `canvas_w/h > 0` | **需真机** | 要 `spk_open` + `spk_render` 才有 layout；stage 10 已验证同一行，这里是复述 |
| 2 | `ovs_rasterise` 返回 true、`w/h > 0`、`x0/y0` 在画布内、`cov.size() == w·h`、中心 `≈ gain`、bbox 外四角为 0 | **需真机**（逻辑本身已在 host 用合成 layout 验证） | 断言读的是设备上算出来的 layout，host 无法替代 |
| 3 | 同一输入连跑两次 `memcmp` 相同 | **需真机** | 同上；host 已通过，但那是 x86 + 同一份代码 |
| 4 | 打印 bbox / 均值 / 最大值 / 耗时 | **需真机** | 纯输出，但数据来自设备 |
| 5 | `text_ready == 0` 且说明 Text op 被跳过 | **编译期可验证** | `ovs_text_ready()` 就是 `return false`（`libentry.so` 里 8 字节），任何平台都恒 0 |

也就是说：5 条里只有第 5 条能在构建期确定，1–4 条全部落在「真机未跑」这一栏。不要把它读成「通过」。

## 5 构建证据

```
bash engine-ohos/scripts/build-engine.sh --abi arm64
  → 0 error（唯二 warning 是 engine.cpp:1828/1899 既有的 -Wreturn-type-c-linkage）
  → SPIR-V: 38 个（未新增 .comp）
  → engine-ohos/build-verify/arm64/libentry.so

llvm-nm -C --defined-only -S build-verify/arm64/libentry.so | grep ovs_
  00000000000aae28 0000000000001af0 T spk::ovs_rasterise(...)   ← 6,896 B（桩是 8 B）
  00000000000ad128 0000000000000008 T spk::ovs_text_ready()

bash engine-ohos/scripts/build-hap.sh --name latent-probe-v8-arm64
  → engine-ohos/dist/latent-probe-v8-arm64-sign.hap  22,722,751 B  sha256 340547c5…
  → HAP 内 .spv: 38（期望 38），rawfile 77
  → 包内 libs/arm64-v8a/libentry.so 含 "STAGE 11" 字符串 4 处
```

打包时脚本会 `llvm-strip`，所以 HAP 里那份 `libentry.so` 的符号表是空的（`llvm-nm` 报
`no symbols`）；`llvm-nm` 证据取自 `build-verify/arm64/libentry.so`（同一次构建、strip 前），
HAP 侧用 `"STAGE 11"` 字符串证明新代码确实进了包。

`app/` 未改，主 App 包未动。

## 6 补丁复核

base 树 = 上游 `SpektraLab-main/engine` 依次 `patch -p1 --binary` 0001→0007（0004 之后把
`CMakeLists.txt`、`src/gpu/vulkan_gpu.cpp`、`src/pipeline/overscan.cpp`、`overscan_host.cpp`、
`overscan_host.hpp` 这 5 个文件转 CRLF，再打 0005/0006/0007），与工作树
`diff -r -q` 只差两个 P-02 遗留的 `.comp`（`spk_mask_reduce.comp`、`spk_mask_epilogue.comp`，
`patches/` 里没有任何补丁产出它们，需从工作树拷入 base 才能零差异）。

```
$ patch -p1 --binary < 0008-P-03c-overscan-coverage-raster.patch
patching file src/pipeline/overscan_host.cpp
patch_exit=0
$ cmp src/pipeline/overscan_host.cpp <工作树>/overscan_host.cpp
BYTE-IDENTICAL
$ diff -r -q . <工作树>/engine
（除上面两个 .comp 外无差异）

$ git init && git add -A && git commit
$ git apply -p1 --check 0008-…patch   → 0
$ git apply -p1 0008-…patch           → 0
$ cmp …                                → GIT-APPLY BYTE-IDENTICAL
```

行尾：补丁里 `.cpp` 的 hunk 是 CRLF（上下文行带 `\r`），`---`/`+++` 与 `@@` 行是 LF。
**验证一律用 `patch -p1 --binary`**；`git apply` 本补丁也实测可用（仓库无 `.gitattributes`、
`core.autocrlf=false` 时按字节匹配）。

注意：任务书写「apply 到只含 0004/0005/0006/0007 的树」——这一点**做不到**，已实测：
0004 的 `CMakeLists.txt`/`engine.cpp`/`windows_unported.hpp` hunk 依赖 0001–0003 的改动，
0005/0006 的 hunk 依赖 0004 做的 CRLF 转换（报 `different line endings`）。所以复核用的是
「上游 + 0001…0007」的 base，它与工作树逐字节一致（除那两个 `.comp`），等价性更强。

## 7 未验证

1. **真机 stage 11 一次没跑**（`hdc list targets` 恒 `[Empty]`）。§4 的 1–4 条断言在设备上全部未证实。
2. **mask 上传第一次真的会发生**：`ovs_rasterise` 现在返回 true，`node_overscan` 的
   `if (!rasterise(...)) continue;` 不再跳过，`spk_overscan_add_mask` 会被 dispatch。
   这条路径在真机上从未跑过——如果 add_mask 有 bug，会在这里第一次暴露。
3. 同组内 op 重叠时的 source-over 差异（§2）未构造用例验证。
4. arm64 耗时未测，§3 的 25–45 ms 是估算。
5. 与 Apple 输出的逐位/逐像素差异未测（无 Apple 设备，也没有参考输出）。
6. `Text` 的 bbox 仍按 Stage B 的估算式参与包围盒，但 op 不画；因此含 Text 的 `Group`
   会得到一个偏大的 bbox（多出来的区域全是 0），对结果无影响，只是多算一点。

## 8 回滚

```
cd engine-ohos/upstream/engine
patch -p1 -R --binary < ../../../patches/0008-P-03c-overscan-coverage-raster.patch
```

回滚后 `ovs_rasterise` 回到「算 bbox、`return false`、`w = h = 0`」，`node_overscan` 恢复
跳过 mask dispatch，行为与 Stage B 完全一致。`spike_core.cpp` 的 stage 11 是探针代码，
不在补丁里；它调用 `ovs_rasterise` 本身不受影响（回滚后 stage 11 会 FAIL 在「返回 true」那条），
不需要一起回滚。HAP 侧删掉 `dist/latent-probe-v8-arm64-*.hap` 即可，主 App 包未动过。

## 9 下一步

Stage C 后半：真机跑 stage 11 → 若 1–4 条断言过，用 `spk_render` 出纯画布图看 mask 是否真的叠上
（`spk_overscan_add_mask` 的联调）。之后才是 Stage D（penumbra）、Stage E（日期后背）、
Stage F（字体，`ovs_text_ready()` 才会返回 true）。
