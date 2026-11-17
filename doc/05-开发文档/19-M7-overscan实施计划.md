# M7：overscan 胶片边框 + 日期背印移植（P-03）实施计划

- 日期：2026-11-03
- 上游基线：`engine-ohos/upstream/engine`（`4e4a5e9` + 已应用补丁 `0001-P-06` / `0002-P-01` / `0003-P-02`）
- 目标平台：HarmonyOS NEXT，Maleoon 910，Vulkan 1.2.309，无 Accelerate / CoreGraphics / CoreText
- 上游登记：`doc/04-技术架构.md:1196`（P-03，原定「v1.2 只登记方案」）、`doc/04-技术架构.md:1220-1221`（补丁顺序 P-04 → P-06 → P-01 → P-02 → P-05 → P-03）
- 本文件是 P-03 的实施计划，**取代** `doc/04-技术架构.md:1196` 里「只登记方案」的结论
- 只读分析，未改任何代码；所有结论带 `文件:行号`

---

## 0.0 执行进度（2026-11-03 实时）

| Stage | 内容 | 状态 | 产物 |
|---|---|---|---|
| A | 几何解封（`overscan_gate_long_mm` / `overscan_frame` / 拒绝开关） | ✅ 完成 | 补丁 `0004`，`doc/05-开发文档/20` |
| B | `spk_overscan_canvas` + `spk_overscan_add_mask` kernel | ✅ 完成（38 个 kernel） | 补丁 `0005`/`0006`，`doc/05-开发文档/23`/`25` |
| C | 覆盖率光栅器 `ovs_rasterise` | ✅ 完成（宿主测试 0 失败） | 补丁 `0008`，`doc/05-开发文档/28` |
| C | 文字光栅 `ovs_text_width` / Text op | ✅ 完成（宿主 8 条断言全过） | 补丁 `0009`，`doc/05-开发文档/32` |
| D | 齿孔与片门细节（`holes` / burr / 微调） | ✅ 代码完成（`doc/05-开发文档/39`），真机待验 | 补丁 `0011`（38 → 40 kernel） |
| E | 日期背印（11 个 `date_imprint` 字段接线） | ✅ 代码完成（`doc/05-开发文档/34`），真机待验 | 补丁 `0010` |
| F | 字体（Nimbus 家族 + 公制核对） | ✅ 资产就位（`third_party/fonts/`），代码随 C | `doc/05-开发文档/30` |

**真机验证**：`stage 10`（几何）/ `stage 11`（覆盖率）/ `stage 12`（文字）/ `stage 13`（日期背印）/ `stage 14`（齿孔光路，探针包 `latent-probe-v11`）**一次都没跑** ——
设备自 2026-11-03 08:02 起 `hdc list targets` 恒为 `[Empty]`。
所有"完成"仅指**代码与宿主侧测试**，不代表真机出图正确。

**风险升级（新增）**：补丁 `0008` 之后 `node_overscan` 的 `if (!rasterise(...)) continue;` 不再跳过，
mask 上传**第一次真的发生** —— 若 `0006` 的 `spk_overscan_add_mask` 有 bug，会在真机首次暴露。

---

## 0 结论摘要（先看这一节）

**这是「盖房」型任务，不是 P-02 那种「拆墙」型任务。**

| 判断 | 依据 |
|---|---|
| 参数面零改动 | overscan 14 字段 + date_imprint 11 字段**全部已在** `src/core/params.cpp:151-190` 的 `kFields[]`，连 `data_text`/`text_b`/`pair`/`carrier` 都在（`params.cpp:180-190`）。delta 校验、JSON 序列化、app 侧能力探测都不需要动 |
| shader 从零写 4 个 | `src/shaders/overscan.metal` 有 4 个 kernel（`:144`/`:208`/`:305`/`:331`），`src/shaders/vulkan/` 的 36 个 `.comp` 里**没有任何等价物**，`CMakeLists.txt:129-142` 的 kernel 列表也没有 |
| 宿主侧约 1200 行是纯数学 | `overscan.cpp` 2342 行里，Apple API 只集中在 3 个函数、43 处（`:22-24`、`:859-992`、`:1375-1390`）。其余（10 种画幅表、gate_shape、light_weights、7 段数码管、5x7/7x9/8x12/12x16/3x5 点阵、DX 条码、imprint 布局）是**可直接编译的 C++** |
| 字体不用引第三方库 | `third_party/stb/stb_truetype.h`（v1.26，public domain/MIT）**已经在树内**，`third_party/README.md:10` 明确写着它的用途包含 "the portable overscan text raster"。只缺一个可分发字体文件 |
| 但 5 个函数必须真实现 | `windows_unported.cpp:8-43` 的 8 个实现里，`overscan_gate_long_mm`（`:11`）和 `overscan_frame`（`:13-15`）**不是拒绝函数，是占位桩**。前者直接决定全链像素 pitch（`pipeline.cpp:100`、`pipeline.cpp:1861-1862`），删守卫而不实现会让所有微米级效果静默错位——这是 P-02 完全没有的坑 |
| 6 个阶段，22–28 人日 | stage 10 几何 → 11 canvas → 12 字码 → 13 齿孔光路 → 14 日期背印 → 15 字体族 |

**一句话计划**：先用 `#if defined(__APPLE__)` 把 `overscan.cpp` 的 Apple 三处切掉（保留全部纯数学段，**与 macOS 共用同一份源码**，几何因此天然逐位一致），补一个可移植的 coverage 光栅器 + 4 个 `.comp`，再按 6 个可独立回滚的补丁落地。

---

## 1 背景与现状证据

### 1.1 上游能力面（已在引擎里，只是被拒绝）

| 证据 | 内容 |
|---|---|
| `src/pipeline/overscan.cpp:22-24` | 仅三行 Apple 头：`<Accelerate/Accelerate.h>`、`<CoreGraphics/CoreGraphics.h>`、`<CoreText/CoreText.h>` |
| `src/pipeline/overscan.cpp:32-64` | `enum OsP`（261 个 float 参数槽，`P_COUNT=261`）；`kMaxLeaks=12`(`:65`)、`kMaxQuads=8`(`:70`)、`kPairAdvanceMM=19.0`(`:69`) |
| `src/pipeline/overscan.cpp:96-125` | `kFormats[]` 10 种画幅（135 / 135_half / 120_645 / 6x6 / 6x7 / 6x8 / 6x9 / 135_xpan / 6x12 / 6x17），带实测片门尺寸 |
| `src/pipeline/overscan.cpp:482-841` | 5 个 `Pipeline` 方法：`overscan_wanted` / `overscan_gate_long_mm` / `overscan_frame` / `set_overscan_frame` / `overscan_layout` + `overscan_params_block` |
| `src/pipeline/overscan.cpp:1393-2153` | `imprint_groups()`：135 五族（Kodak / Fuji neg / Fuji slide / Ilford / CineStill / Cine）× 120 三族（Fuji / CineStill / Kodak）的全套片边字码 + 日期背印布局 |
| `src/pipeline/overscan.cpp:2189-2340` | 3 个图节点 `node_overscan` / `node_overscan_film_present` / `node_overscan_light`，已按 Vulkan 的 buffer 语义写好 dispatch（`:2222`、`:2297`、`:2318`、`:2336`） |
| `src/shaders/overscan.metal:1-394` | 4 个 kernel + 全部几何/噪声 helper，读写都是 `device const float*` buffer（不是纹理）——**移植到 SSBO 是 1:1 的** |
| `tests/overscan_checks.py:1-852` | 上游自带的 852 行验收脚本，含物理量断言（画布毫米数、孔边缘 10–90% 宽度、DX 码回读）——**这是我们能拿到的最好金标准** |

### 1.2 参数面已就绪（不需要改一行）

- overscan 14 字段：`params.cpp:151-161`（active/format/mode/camera_seed/frame_seed/fog/leaks/edge_text/f_number/gate/holes）+ `:180`（frame_number）+ `:183`（carrier）+ `:186`（pair）
- date_imprint 11 字段：`params.cpp:162-170`（active/text/placement/exposure_ev/style/size/corner/inset_x/inset_y）+ `:187`（text_b）+ `:190`（data_text）
- 默认值：`src/core/params.hpp` 的 `OverscanParams`（`format="135"`、`gate="auto"`、`holes="white"`、`carrier="none"`、`fog=1.0`、`leaks=0.0`）与 `DateImprintParams`（`style="lcd"`、`corner="br"`、`inset_x=3.0`、`inset_y=2.4`、`exposure_ev=3.5`）
- 结论：**不要碰 `params.cpp` / `params.hpp`**。任何「新增字段」的冲动都是走偏了。

### 1.3 目标平台约束

| 约束 | 影响 |
|---|---|
| 无 Accelerate | `vImageConvolve_PlanarF`（`overscan.cpp:966-990`）必须手写可分离高斯（约 60 行，CPU） |
| 无 CoreGraphics | `rasterise()` 的 CG 上下文 / CTM / 路径填充（`overscan.cpp:909-961`）必须换成自绘光栅器 |
| 无 CoreText | `make_text()`（`:859-873`）与 `text_width()`（`:1375-1390`）必须换成 stb_truetype + 自带 TTF |
| 无 HelveticaNeue / ArialNarrow / Menlo | 商业字体不可分发（见 §2.6），只能度量近似 |
| float32 三通道 `Image` | `Image::bytes() = w*h*c*4`（`src/pipeline/image.hpp:27`）→ 24 MP 画布 ≈ 300 MB，是真机最大风险（§6.2 R2） |

---

## 2 逐段拆解 `overscan.cpp`（2342 行）

### 2.1 总览：按「依赖性质」分段

| 行段 | 内容 | 依赖 | 移植动作 | 阶段 |
|---|---|---|---|---|
| `:37-93` | `enum`、常量、`Rng`（splitmix64）、`stream()`、`Level` | 纯 C++ | **原样保留** | A |
| `:96-125` | `kFormats` 10 画幅表、`find_format` | 纯 C++ | 原样保留 | A |
| `:139-239` | `Edge135/Edge120` 枚举、`kEdgeLooks`、`edge_look_for` | 纯 C++ | 原样保留 | A |
| `:241-263` | `Op`（Text/Poly/Circle）、`Group` | 纯 C++ | 原样保留 | A |
| `:268-320` | `seven_seg_polys` / `seven_seg_width`（LCD 段码字，带 8° 斜切） | 纯数学 | 原样保留 | A |
| `:322-352` | `light_weights`（光源 × 感光层积分） | 纯数学（依赖 `Colour`/`Blob`） | 原样保留 | A |
| `:360-477` | `gate_shape`（片门圆角/凸四边形/椭圆/边缘粗糙度/三谐波摆动） | 纯数学 | 原样保留 | A |
| `:482-505` | `overscan_wanted` / `gate_long_mm` / `frame` / `set_frame` | 纯 C++ | 原样保留（**替换 `windows_unported.cpp` 的桩**） | A |
| `:507-791` | `overscan_layout`（画幅校验、画布尺寸、A 矩阵、雾/漏光、穴色） | 纯数学 | 原样保留（**王牌：与 macOS 同一份源码**） | A |
| `:793-841` | `overscan_params_block`（261 float 打包） | 纯 C++ | 原样保留 | A |
| `:849-857` | `film_to_canvas_px` | 纯数学 | 原样保留 | A |
| **`:859-873`** | `make_text`（`CFAttributedString` + `kCTFontAttributeName` + kern） | **CoreText/CF** | 删除，改由 `text_width`/字形表承担 | F |
| **`:875-992`** | `rasterise`：bbox(`:885-911`) → CG 画布(`:909-928`) → Poly/Circle/Text(`:934-958`) → 可分离高斯(`:966-990`) | **CoreGraphics + vImage** | 换自绘光栅器 + 手写高斯 | C |
| `:994-1142` | `glyph5x7`(0-9A-Z 等 45 字)、`dot_matrix`、`dx_bits`(ISO 1007 23 位)、`dx_extract_for`(14 个 stock 的 DX 号)、`matrix_text` | 纯数学 | 原样保留 | A |
| `:1144-1339` | `DotFace` + 5 张点阵字模：7x9 名称、12x16 数字、8x12 小数字、3x5 微字、5x7 | 纯数学 | 原样保留 | A |
| `:1340-1373` | `dot` / `dot_rows` / `dot_text` | 纯数学 | 原样保留 | A |
| **`:1375-1390`** | `text_width`（`CTFontCreateWithName` + `CTLineGetTypographicBounds`） | **CoreText** | 换 stb_truetype 的 `GetGlyphHMetrics` 求和 | F |
| `:1393-2153` | `imprint_groups`：135 五族片边字码、120 三族、日期背印 | 纯数学 **+ 7 处 `text_width`**（`:1547`/`:1852`/`:1879`/`:1945-1948`/`:2097`/`:2108`/`:2121`） | 保留，只让 `text_width` 变成本地实现 | C/E/F |
| `:2159-2184` | `overscan_geometry_json` | 纯 C++ | 原样保留 | A |
| `:2189-2304` | `node_overscan`（校验日期参数 → layout → canvas kernel → `imprint_groups` → 逐 group 光栅 + `add_mask` → pair 双帧） | 纯 C++ + 4 次 dispatch | 原样保留 | B/C |
| `:2306-2322` | `node_overscan_film_present`（孔内填 `hole_cmy`） | 1 次 dispatch | 原样保留 | D |
| `:2324-2340` | `node_overscan_light`（孔的扫描视图：白/黑 + 切墙 + flare） | 1 次 dispatch | 原样保留 | D |

**读数**：2342 行里需要「重写」的只有 `:859-992` 与 `:1375-1390`（约 160 行），其余是保留。这也是为什么推荐 **方案 A：切开 Apple 段、保留同一份源码**，而不是另写一个 `overscan_ohos.cpp`——那会复制 1200 行纯数学，从此双份维护、几何不再天然一致。

### 2.2 纯数学段（可直译，0 依赖）

以下函数**不需要任何改动**，非 Apple 直接编译：

- `seven_seg_polys`（`overscan.cpp:268-306`）：只认 `0-9`、空格、`'`，其余字符**静默按 0.45h 前进且不画**（`:290-292`）——这是上游行为，验收时必须知道（见 §6.2 R10）
- `seven_seg_width`（`:308-320`）
- `light_weights`（`:322-352`）：白炽/日光 × 感光层积分，`rear=true` 时清零蓝层
- `gate_shape`（`:360-477`）：4 角独立半径 + 最多 8 个 add/cut 凸四边形 + ±2 椭圆 + `value_noise` 边缘粗糙度
- `glyph5x7` 及 5 张 `kFace*` 点阵（`:994-1339`）：**已覆盖大部分片边字码**（Fuji / Kodak / Ilford / Cine / CineStill 的 135 与 120 分支大多走 `matrix_text` / `dot_text` / `dx_code`）
- `overscan_layout`（`:507-791`）：含 10 种画幅的形状校验、`penumbra = gap/(2N)`（`:571-575`）、画布尺寸与 margin（`:608-640`）、A 矩阵含 vertical 的四分之一转（`:657-666`）、雾/漏光 3 次 `light_weights` 调用（`:704-708`）、Cramer 解穴色（`:711-737`）

> **重要**：`overscan_layout` 里的错误文案必须逐字保留（`:509`、`:520-521`、`:538-541`），因为它们是 app 侧 `spk_open` 的用户可见错误，且 `tests/overscan_checks.py:162-176` 断言错误里含 `format` / `striped`。

### 2.3 CoreGraphics 段：`rasterise()`（`:875-992`）的替代设计

上游做法：为每个 `Group` 建一块 8-bit 灰度 `CGBitmapContext`，用 CTM 链（翻转 → 平移 bbox → 缩 1/px → 平移到 canvas 中心 → `ConcatCTM(A⁻¹)`，`:919-928`）把 film 毫米坐标映射进去，Poly/Circle/Text 直接画，读回 `cov = px/255`（`:963-964`），再对 `cov` 做两次 `vImageConvolve_PlanarF`（`:966-990`，σ = `blur_mm/L.px`，半径 `ceil(3σ)`，两端 extend）。

替代设计（**比 CG 更简单**，因为不必模拟 CTM）：

```
输入: L (OverscanLayout), g (Group) → 输出: cov (float, 0..1), x0,y0,w,h (canvas px)
1. bbox: 对每个 op 用 film-space 半径算包围盒（照抄 :885-911 的估计式，
   Text 用 0.75*size_mm*hscale + tracking*len），再把 4 个角经
   film_to_canvas_px(:849-857) 变换到 canvas 像素，取整包围盒 + pad = 3 + ceil(3σ)（:912）。
2. 光栅化到 float cov（w*h）：
   - Poly: 任意简单多边形 even-odd 扫描线填充（不能假设是轴对齐矩形：
     seven_seg 的 rect 带 skew，CineStill 有三角/箭头），每像素 4×4 超采样 → 0..1
   - Circle: 到 (cs,ct) 的距离场解析覆盖率（0.5px 线性 ramp，等价于 CG 的 antialias，:943）
   - Text: stage F 之前直接 return false（见下）
3. 高斯: σ_px = g.blur_mm / L.px；σ_px <= 0.3 跳过（照抄 :968 的阈值），
   否则 r = ceil(3σ_px)，先横后纵，两端 extend（vImage 的 kvImageEdgeExtend 语义，:985）。
   纯 CPU float；单个 bbox 通常只有几万像素，代价可忽略。
```

关键约束（照抄上游语义，写实现时别改）：

- 输出必须是 **float 0..1**：`add_mask` kernel 按 float 读 `mask[i]`（`overscan.metal:220`），宿主按 `sizeof(float)` 上传（`overscan.cpp:2295`）。
- `cov` 允许超出 canvas：`add_mask` 自己做了边界检查（`overscan.metal:216-217`），光栅器**不要**再 clamp（否则边缘 group 会被裁掉一半）。
- `rasterise` 返回 false 时 `node_overscan` 会 `continue`（`overscan.cpp:2293`），**这正是阶段 A/B 关掉字码的开关**——不需要额外的 feature flag。

### 2.4 Accelerate 段：`vImageConvolve_PlanarF`（`:966-990`）

只有一处用途：把 coverage 图按 `blur_mm` 模糊（片边字码的墨迹扩散 0.015–0.038 mm，`overscan.cpp:1462` / `:1751` / `:2053`）。

- 不建议引入任何图像处理库（vips / OpenCV / Accelerate 替代品）：代价 300 KB–10 MB，收益是省 60 行。
- 手写即可：纯 float、可分离、`r = ceil(3σ)`、边界 extend。σ_px 最大约 `0.038 / 0.005 ≈ 8 px`，单 group 面积上限几百×几百像素，总耗时 < 2 ms。

### 2.5 CoreText 段：`make_text` + `text_width`

- `make_text`（`:859-873`）只做一件事：把 `Op` 的 font/size/text/tracking 变成 `CFAttributedString`（含 `kCTKernAttributeName`）。改成 stb_truetype 后**这个函数整体消失**，advance 直接来自 `stbtt_GetGlyphHMetrics`。
- `text_width`（`:1375-1390`）只做一件事：量一行字的排版宽度。它被 7 处布局代码调用（`:1547`/`:1852`/`:1879`/`:1945-1948`），其中日期背印的 3 处（`:2097`/`:2108`/`:2121`）走的是本地 lambda（`seven_seg_width` / `dot_matrix`），与字体无关。
- 结论：`text_width` 与 Text 的绘制**必须共用同一个字体后端**（stb_truetype + 同一 TTF），否则会出现「文字压到片孔上」或「留出巨大空隙」——这类 bug 极难查。

### 2.6 字体方案评估（日期背印/片边字的「字」从哪来）

先说清**只有谁需要字体**（这是最容易高估的部分）：

| 分支 | 字体 | 字符集 |
|---|---|---|
| 135 Kodak（`:1531`/`:1537`/`:1558`） | `HelveticaNeue` / `HelveticaNeue-Bold` | 大写字母 + 数字 + 空格 |
| 135 CineStill（`:1709`/`:1722`） | `Menlo-Bold` | `N`、`NA`、数字 |
| 120 CineStill（`:1848-1880`） | `ArialNarrow` / `HelveticaNeue` | 数字 + 批次号 |
| 120 Kodak（`:1940-1948`） | `HelveticaNeue-Medium` / `-Bold` | 数字 + 名称 |
| 其余全部（Fuji / Ilford / Cine / DX 码 / 日期） | **不用字体**，走 `kFace*` 点阵 / 7 段 / DX 条码 | 已是纯数学 |

即：需要字体的只有 **4 个面**（Sans regular / bold / medium、Narrow、Mono-bold），**字符集是 ASCII 可打印**，字号 `cap 0.71–1.69 mm`，在 6000 px 长边的画布上约 **5–22 px 字高**。

| 方案 | License | 体积 | 覆盖 | 工作量 | 评价 |
|---|---|---|---|---|---|
| ① 内置点阵（现有 `kFace*`） | 自有代码 | 0 | ASCII（已有 45 字 5x7 + 4 张专用） | 0.5 人日 | 最便宜，但 Helvetica 分支会变成方块字，**丢掉「不同胶片不同字体」这个设计意图**；日期背印本身不需要它 |
| ② `stb_truetype` + 子集化 TTF | stb：public domain / MIT（**已在树内** `third_party/stb/stb_truetype.h`，见 `third_party/README.md:10`）；Liberation Sans / Narrow：SIL OFL 1.1；DejaVu Sans Mono：Bitstream Vera（宽松，可再分发/修改） | 3 个 ASCII 子集 TTF ≈ 35 KB/面 → **约 105 KB**；stb 编译后约 90 KB 代码 | 任意字号锐利；metrics 与绘制同源 | 3–4 人日 | **推荐** |
| ③ 预烘焙灰度位图图集 | 派生自 ②（OFL 允许嵌入位图，需附许可） | 4 面 × 95 字 @32 px em ≈ 300 KB 原始，可压到 ~120 KB；代码约 150 行 | 仅烘焙过的字号/字符，放大发糊 | 2.5 人日 | 可选退路：定尺场景够用，但 `cap 0.4–1.69 mm` × 3 档 tier 要多套，反而更麻烦 |
| ④ FreeType | FTL / GPLv2 双许可 | 代码 ≈ 1.2 MB + 仍需 ② 的字体 | 最全 | 5 人日以上 | **不建议**：纯增重，收益为 0 |
| ⑤ 直接用 HelveticaNeue / Menlo / Arial Narrow | 商业字体，**不可分发** | — | — | — | **禁止**（法务风险） |

**推荐 ②**，理由三条：

1. stb_truetype 已在仓库里、已声明用途（`third_party/README.md:10`），**零新增依赖、零新增许可争议**（取 MIT）；
2. `text_width` 与 `Text` 绘制共用同一套 metrics，从结构上消除「量宽和画宽不一致」；
3. 体积 105 KB，相对 22 MB 的 HAP 可忽略；小字号下明显优于位图缩放。

**字体族映射表（写进实现注释，别让下一个人猜）**：

| 上游名字 | 替代 TTF | 说明 |
|---|---|---|
| `HelveticaNeue` | Liberation Sans Regular | OFL 1.1，Arial/Helvetica 度量兼容 |
| `HelveticaNeue-Bold` | Liberation Sans Bold | 同上 |
| `HelveticaNeue-Medium` | Liberation Sans Regular（或与 Bold 50% 混合） | 只用在一个分支，差别不可见 |
| `ArialNarrow` | Liberation Sans Narrow Regular | OFL 1.1 |
| `Menlo-Bold` | DejaVu Sans Mono Bold | Bitstream Vera 许可，等宽 |

**非 ASCII 兜底**：`overscan_edge_text` 是用户自由输入（`overscan.cpp:1528-1547` 会把它整串当片边字码画）。子集 TTF 里没有中文，`stbtt_FindGlyphIndex` 会返回 0（`.notdef`）。策略：**缺字形时回退到 `glyph5x7` 点阵**（`:994-1028`），保证「总有东西打出来」，并留 `TODO`。不要为此引入 CJK 字体（+5 MB）。

### 2.7 明确不移植的东西

| 项 | 理由 |
|---|---|
| `CGBitmapContext` 的字体 hinting / subpixel positioning（`overscan.cpp:915-916`） | 无法复现，也不该复现；验收口径是「结构一致 + 物理量正确」，不是逐像素 |
| `vImage` 的 SIMD 内部实现 | 只要可分离高斯的数学等价 |
| Metal 的 `dispatchThreads` 语义 | Vulkan 侧沿用本仓库既有约定（见 §3.3） |
| striped 执行器支持 | 上游自己也拒（`overscan.cpp:520-521`），`settings.striped` 默认 false，且没有 UI 入口 |

---

## 3 Shader 缺口

### 3.1 `overscan.metal` 的 4 个 kernel

| # | kernel | 行 | 职责 | 输入/输出（全是 buffer） |
|---|---|---|---|---|
| ① | `spk_overscan_canvas` | `:144-206` | 画布逐像素：canvas→film → 片门 SDF → penumbra 覆盖率 → 双线性采样画面 → 片门 flare（`exp(-d/flare_width)`×边缘亮光）→ 边缘雾（双向指数 × 双频 value_noise）+ 12 个漏光高斯×指数 | `frame`(3ch) / `P` / `n` / `out`(3ch) |
| ② | `spk_overscan_add_mask` | `:208-229` | 把一张宿主光栅好的 coverage 图按 `M={x0,y0,w,h,cw,ch,e0,e1,e2}` 叠加成曝光 | `mask` / `M`(9 float inline) / `n` / `canvas`(rw) |
| ③ | `spk_overscan_film_present` | `:305-319` | 打印侧的「无胶片」遮罩：`a=film_alpha`，`out = a*cmy + (1-a)*hole_cmy` | `cmy` / `P` / `n` / `out` |
| ④ | `spk_overscan_light` | `:331-394` | 扫描视图的孔：孔内白/黑 → 切墙（`wall_t`/tilt/parallax/`wall_glow`/`wall_scatter`）→ 孔边 flare → carrier 混色 | `rgb` / `P` / `n` / `out` |

helper 依赖（都在 `overscan.metal` 内，需要一起搬）：

| helper | 行 | 移植难度 |
|---|---|---|
| `canvas_to_film` | `:39-43` | 直译 |
| `hash_u`（lowbias32：`0x7feb352d` / `0x846ca68b`） | `:45-48` | **直译且位精确**（纯整数 mod 2³²，GLSL `uint` 同样回绕） |
| `hash_f` | `:49` | 注意 `float(uint)` 在 ≥2²⁴ 时舍入，GLSL 规则相同 |
| `value_noise` | `:50-55` | 直译（`floor` / `mix` / smoothstep 权重） |
| `sd_quad` | `:58-80` | 直译 |
| `gate_sdf` | `:82-120` | 直译（quads add/cut、椭圆 `sign ±2`、`value_noise` 粗糙度） |
| `penumbra` | `:122-126` | 直译（圆孔径被直边切割的**解析面积**，不是高斯——别改成高斯） |
| `sample_frame` | `:128-142` | 直译（手写双线性，读 buffer） |
| `perf_sdf` + `erf_as` + `film_alpha` | `:231-303` | 直译（A&S 7.1.26 的 erf 近似；`film_alpha` 的 σ 合成 `sqrt(0.017² + 0.0961px²)`） |

### 3.2 与现有 36 个 Vulkan kernel 的对照

`CMakeLists.txt:129-142` 的 36 项（34 上游 + P-02 的 `spk_mask_reduce` / `spk_mask_epilogue`）与 `src/shaders/vulkan/` 的 36 个 `.comp` 一一对应。对照结论：

- **没有任何等价物**：最接近的 `spk_zoom_bilinear_mirror`（双线性缩放）、`spk_geometry_resample_df`（重采样）、`spk_lut3d_trilinear` 语义都不同，不可复用。
- **可复用的只有模式**：`src/shaders/vulkan/spk_mask_reduce.comp:1-32` 是 P-02 新增 kernel 的模板——`#version 450`、`layout(local_size_x = 256) in;`、`layout(set = 0, binding = N, std430) readonly/writeonly buffer`、以及 `spk_global_index()`（`:27-31`）这个「1D 折叠」helper（`vulkan_gpu.cpp` 会把超过 `maxComputeWorkGroupCount[0]=65535` 的 dispatch 折成多行 workgroup）。
- **`spk_rng.glsl` 不可复用**：它是 Philox 4×32 计数式 RNG，`overscan.metal` 用的是自己的 lowbias32 hash + `value_noise`，随机流语义不同。**不要为了「统一 RNG」改 `overscan.metal` 的 hash**，那会改变每一个齿孔的形状。

### 3.3 需要新写的 4 个 `.comp`（规格）

全部放在 `src/shaders/vulkan/`，全部 `#version 450` + `layout(local_size_x = 256) in;` + 沿用 `spk_global_index()`（1D 折叠，足够 6x17 的画布）。

| 文件 | bindings | 参数 | dispatch 线程数 | 备注 |
|---|---|---|---|---|
| `spk_overscan_canvas.comp` | 0 `frame`(r, vec3) / 1 `P`(r, float[261]) / 2 `n`(r, uint) / 3 `out`(w, vec3) | `P` 由 `overscan_params_block` 生成（`overscan.cpp:793-841`） | `canvas.pixels()`（`overscan.cpp:2226`） | 最大的一块；逐像素 12 leaks × 8 quads，循环上界必须用 `P[P_N_LEAKS]`/`P[P_N_Q]` 的真实计数（Metal 版即如此，`:194-201`） |
| `spk_overscan_add_mask.comp` | 0 `mask`(r,float) / 1 `M`(r,float[9]) / 2 `n`(r,uint) / 3 `canvas`(rw) | `M` 是 inline 9 float（`overscan.cpp:2294-2296`） | `w*h` | 近乎逐行翻译（`overscan.metal:208-229`），唯一陷阱：`canvas` 需 read-modify-write，声明成 buffer（不加 readonly/writeonly） |
| `spk_overscan_film_present.comp` | 0 `cmy` / 1 `P` / 2 `n` / 3 `out` | 同 canvas | `canvas.pixels()` | 需要 `perf_sdf`+`erf_as`+`film_alpha`；`P_PERFORATED=0` 时 `film_alpha` 走非齿孔分支，别省 |
| `spk_overscan_light.comp` | 0 `rgb` / 1 `P` / 2 `n` / 3 `out` | 同 canvas | `canvas.pixels()` | 最复杂：切墙的 0.003 mm 差分法线 + `wall_glow`/`wall_scatter`/`carrier` 混色。**建议首版降级**（见 §7.3） |

移植陷阱清单（写代码前先读一遍）：

1. `float3`→`vec3`、`float2`→`vec2`、`mix`/`clamp`/`smoothstep` 同名，但 **`saturate(x)` 没有**，写 `clamp(x, 0.0, 1.0)`。
2. `device const float*` → `layout(set=0, binding=N, std430) readonly buffer X { float value[]; } x;`。**helper 不能再收 `device const float* P` 形参**：最省事的做法是让 helper 直接读文件级 binding 变量（或改用宏 `P_(i)`）。
3. `uint3 tid [[thread_position_in_grid]]` → `gl_GlobalInvocationID`，且**必须走 `spk_global_index()`**（否则 > 65535 workgroup 时第二行会重复第一行）。
4. GLSL 有 `precise`，但 Maleoon 驱动不一定尊重；overscan 里没有依赖 `precise` 的算法（不像 `spk_rng.glsl:35-55`），**不要主动加**，也不要开 fast-math。
5. 所有 `int` 截断（`int(P[P_CW])`、`uint(i % cw)`）必须原样保留：上游 bbox 已保证非负，**别加自己的 clamp**。
6. `P` 是 `float[261]`（`overscan.metal:14-37` 的 enum 必须与 `overscan.cpp:32-64` 的 `enum OsP` **逐个对齐**）。`P` 大小恰好 261×4 = 1044 B，不要补 padding。

### 3.4 登记点（4 处，漏一处就 `find_kernel` 返回 nullptr）

| 位置 | 改动 |
|---|---|
| `src/gpu/vulkan_gpu.cpp:57-101` `kKernels[]` | 追加 4 行 `{"spk_overscan_canvas", 4, kWorkgroup}` 等；`kWorkgroup=256`（`:52`）；binding 数必须与 `.comp` 的 `layout(binding=N)` 和宿主 dispatch 参数个数三方一致 |
| `CMakeLists.txt:129-142` `SPEKTRALAB_VULKAN_KERNELS` | 追加 4 个 kernel 名 → 36→40 |
| `engine-ohos/scripts/build-engine.sh:147` | `"36"` → `"40"` |
| `engine-ohos/scripts/build-hap.sh:63-64` | `EXPECTED_SPV=36` → `40`；`EXPECTED_RAW=$((39 + EXPECTED_SPV))` 自动跟随 |

---

## 4 与 P-02（contrast mask）模式的差异

| 维度 | P-02 做的事 | M7 必须做的事 |
|---|---|---|
| 宿主代码 | 把**已存在**的 `contrast_mask.cpp` 编进来，只把 libdispatch 换成串行循环 | **新写**可移植光栅器（~200 行）+ 字体后端（~150 行）；`overscan.cpp` 用 5 处 `#if` 切开 Apple 段 |
| shader | 两个 `.comp` 上游已写好，只做方言修正（`rsqrt→inversesqrt`、C 风格转型、`CMakeLists` +2） | **从零写 4 个 `.comp`**（约 900 行 GLSL） |
| 拒绝函数 | 5 个拒绝函数原样包 `#if !defined(...)` 即可 | 8 个里只有 3 个是真拒绝；**`overscan_gate_long_mm`（`windows_unported.cpp:11`）和 `overscan_frame`（`:13-15`）是桩**，必须删掉让 `overscan.cpp` 的真实现接上，否则像素 pitch 用错（`pipeline.cpp:100`、`pipeline.cpp:1861-1862`），所有微米级效果静默偏移 |
| 开关粒度 | 一个布尔开关，三个特性一起开（`windows_unported.hpp:17-30`） | 需要**三个独立开关**（DI/SL/mask 共用、overscan、date_imprint），否则 overscan 能落地时日期背印被顺带放开。建议加 `SPK_ENABLE_PORTED_OVERSCAN` / `SPK_ENABLE_PORTED_DATE_IMPRINT`，拒绝文案与顺序**逐字不变** |
| 图结构 | 零节点，纯 epilogue | **3 个节点**（`pipeline.cpp:455-457` 计 3 个 node_count；`:1940-1945` film 侧；`:1999`/`:2046` print 侧），且**输出尺寸变化**（canvas ≠ frame）。下游所有按 `in.w/in.h` 推断尺寸的假设都要复查 |
| 状态 | 无跨调用状态 | `overscan_` 跨 **reprint** 存活（`pipeline.hpp:806-810`），被 `engine.cpp:1111` / `:1239` / `:1674` 三个入口读写（`spk_render` 记 `overscan_frame`，`spk_reprint` 用 `set_overscan_frame` 复原）。P-02 完全没有这个会话状态机 |
| 内存 | mask 是 `grid_w*grid_h` 的小缓冲 | canvas 是 **float32 三通道全画布**（`image.hpp:27`）→ 24 MP ≈ 300 MB（§6.2 R2） |
| 参数 | 已有 | 已有（**这是唯一和 P-02 一样的地方**） |

**能照抄 P-02 的 4 件事**（照 `doc/05-开发文档/17-M5-2-contrast-mask移植.md` 的 §2.2–§2.9 抄）：

1. `windows_unported.cpp` 用 `#if !defined(...)` 包住旧实现（`:49-80` 就是模板）；
2. `windows_unported.hpp` 里 `(void)` 掉参数、把 return 留在 `#endif` 外（`:17-30`）；
3. `engine.cpp:319-330` 的 `kUnported[]` 用宏选择数组内容；
4. `spike_core.cpp` 的 stage 函数骨架（`run_stage9()`，`:1092-1219`）与 `case N:` 接入（`:1238-1248`）。

**必须新造的 4 个机制**：

1. **可移植 coverage 光栅器**（替换 CoreGraphics）；
2. **字体后端**（stb_truetype + TTF）与 `text_width` 同源；
3. **三开关的宏布局**（允许 overscan / date 分别落地）；
4. **会话状态 API 的真实现**：`overscan_frame` / `set_overscan_frame` / `overscan_geometry_json`（`engine.cpp:1965-1975` 现在返回 `{"valid":false}`）。

---

## 5 分阶段落地（6 个阶段，stage 10–15）

每个阶段 = **一个独立可回滚的补丁**（`0004`…`0009`），独立验收、独立回滚。阶段划分原则是「验收能跑起来」而不是「代码写完」：stage 10 只验参数与几何（不渲染），stage 11 起才有画面。

### Stage A / stage 10 —— 几何与参数解封（3.5 人日）

**目标**：`overscan_active: true` 不再被拒；`spk_overscan_geometry()` 返回真几何；像素 pitch 正确。**不产生任何字码**（`rasterise` 桩返回 false）。

**改动文件**

| 文件 | 改动 |
|---|---|
| `src/pipeline/overscan.cpp` | ① `:22-24` 三个 include 包 `#if defined(__APPLE__)`；② `make_text`(`:859-873`)、`rasterise`(`:875-992`)、`text_width`(`:1375-1390`) 的**整个函数体**包 `#if defined(__APPLE__) … #else … #endif`，`#else` 转调 host 层；③ `node_overscan:2189-2204` 增加 `#if !defined(SPK_ENABLE_PORTED_DATE_IMPRINT)` 下拒绝 `di.active` 的分支（否则 stage A–D 期间「overscan + 日期」会静默画出半成品日期） |
| `src/pipeline/overscan_host.hpp`（新） | 声明 `bool ovs_rasterise(const OverscanLayout&, const Group&, std::vector<float>& cov, int& x0, int& y0, int& w, int& h);`、`double ovs_text_width(const char* font, double size_mm, const std::string& text, double tracking_mm, double hscale);`、`bool ovs_text_ready();` |
| `src/pipeline/overscan_host.cpp`（新） | stage A 只放桩：`ovs_rasterise → return false`、`ovs_text_width → return 0.0`、`ovs_text_ready → false` |
| `src/pipeline/windows_unported.cpp` | `:8-43` 的 8 个实现整段包 `#if !defined(SPK_ENABLE_PORTED_OVERSCAN)`（保留原样作为开关关闭时的行为） |
| `src/pipeline/windows_unported.hpp` | 在 `#ifdef SPK_ENABLE_PORTED_FEATURES` 块内再加两个子开关，**文案与顺序不变**（`:28-29`） |
| `CMakeLists.txt` | `:70-80` 的 ported 块追加 `src/pipeline/overscan.cpp`、`src/pipeline/overscan_host.cpp`，并 `target_compile_definitions(... SPK_ENABLE_PORTED_OVERSCAN=1)`；`:40-51` 的 option 文案更新 |
| `src/pipeline/engine.cpp` | `:325`（宏 ON 分支）去掉 `"overscan"`，保留 `"date_imprint"` |
| `spike/spike_core.cpp` | 新增 `run_stage10()` + `case 10:` + 文件头注释（照 `:1092-1219` / `:1238-1248`） |

**验收（stage 10，全部不渲染）**

1. delta 门：`{"overscan_active":true}` **accepted**；`{"date_imprint_active":true}` 仍拒绝且文案不变。
2. `spk_capabilities().backend.unsupported_features == ["date_imprint"]`。
3. `spk_overscan_geometry()`：`valid=true`，`canvas_w/h > 0`，`mm_per_px == 36.25 / frame_long_edge`（135）—— 这条专门抓 `overscan_gate_long_mm` 没实现导致的 pitch 错误。
4. **物理量断言**（阈值取自 `tests/overscan_checks.py:131-154`，即上游对真实底片的测量带）：
   - 135：`H*px ∈ (34.8, 35.2]`（画布跨满片宽，不多不少）
   - 135：`W*px ∈ (36.25+1.4, 36.25+2.0)`（画幅 + 两个半格间隙）
   - 135：`(H-800)/2*px ∈ (5.3, 5.45)`（片门距齿孔内缘约 0.6 mm）
   - 120_6x6：`H*px ∈ (60.7, 61.3)`
5. 10 种格式 × `vertical` × `pair=on/off` 全组合调用 geometry 不报错；未知格式报 `overscan: unknown format '110' (...)`（含 `format`，`tests/overscan_checks.py:162-176`）。
6. 同 seed 两次 geometry JSON **逐字节相同**；改 `frame_seed` 后 `canvas_w/h` 或相位变化。
7. `spk_open` 在 `overscan_active:true` 下仍返回 0（warm-up 的 `kernels` 步骤会失败，见 R7，**不算失败**）。

**风险**：warm-up 用 64×64 帧（`engine.cpp:704-716`），任何画幅都不满足形状校验（`overscan.cpp:538-541`），所以 `warm_up` 的 `kernels` 步骤从此恒失败。→ 缓解：spike 显式忽略该字段；另开 TODO 在 `warm_up` 里临时关掉 overscan（1 行，需上游同意）。

### Stage B / stage 11 —— 画布合成，无字码（5 人日）

**目标**：`spk_render` 在 overscan 下出图：片门、齿孔、雾、漏光、片门 flare 全对，**但没有任何字码**。

**改动文件**

| 文件 | 改动 |
|---|---|
| `src/shaders/vulkan/spk_overscan_canvas.comp`（新） | 按 §3.3；helper：`canvas_to_film`/`hash_u`/`hash_f`/`value_noise`/`sd_quad`/`gate_sdf`/`penumbra`/`sample_frame`（直译自 `overscan.metal:39-142`） |
| `src/gpu/vulkan_gpu.cpp:57-101` | `+{"spk_overscan_canvas", 4, kWorkgroup}` |
| `CMakeLists.txt:129-142`、`build-engine.sh:147`、`build-hap.sh:63` | 36→37 |

**验收（stage 11，真机）**

1. `spk_render("live")` 返回 0，输出尺寸 == `canvas_w/h`。
2. **内部保真**：画幅内部（离片门 ≥ 0.3 mm）与关闭 overscan 的同参数渲染，逐像素平均绝对差 < 1e-3（只有重采样差异，没有内容差异）。
3. **画布不越界**：`carrier="none"` 时画布正好到片边（`tests/overscan_checks.py:131-138` 的思路，用 `H*px` 判定）。
4. **孔边缘是一条扫描线，不是刀切**：`tests/overscan_checks.py:235-240` 的判据移植进 spike —— 每条边 10–90% 过渡宽度中位数 ∈ [35, 75] µm、最小值 ≥ 30 µm、样本数 ≥ 12；孔外 0.25–0.45 mm 内没有暗环（`rim.min() ≥ 0.5`）。
5. 同 seed 两次渲染**逐字节相同**（`tests/overscan_checks.py:146-147`）。
6. 耗时：live 档（1600 长边）≤ 25 ms；canvas kernel 单独计时打印。
7. `holes="white"` 的孔内亮度在 canvas 阶段还是曝光 0（由 stage D 补），此处**不验**。

> **状态（2026-11-03，`0005`/`0006`/`0007` 之后）**：上面 7 条**全部尚未真机验证**。
> kernel ① `spk_overscan_canvas` 与 kernel ② `spk_overscan_add_mask` 都已编译、登记（SPIR-V 38 个），
> 但画布 kernel 的 dispatch 依赖 stage 10 的几何数据（`L.valid`、`canvas_w/h > 0`），而 stage 10 一次没跑过；
> 且 `ovs_rasterise` 目前是**占位符**（只算 bbox，返回 `false`、`w = h = 0`），所以 mask 永远不会被叠加——
> stage 11 若真跑起来，预期只能看到「纯画布、没有字码」，这正是本阶段想要的中间态。见 `25-M7c-overscanmask 光栅器.md`。

**风险**：`penumbra()` 是解析面积（`overscan.metal:122-126`），值域 [0,1]，Maleoon 的 `smoothstep`/`exp` 精度可能让边缘出现 ±1 LSB 条带 → 缓解：对结果 `clamp(0,1)`；用「同 seed 两次运行是否位相同」验证驱动稳定性，而不是与 macOS 比对。

### Stage C / stage 12 —— coverage 光栅器 + 点阵字码（5.5 人日）

**目标**：135/120 五族三类的片边字码（不含 Helvetica 的 4 个分支）全部出现，DX 码可回读。

**改动文件**

| 文件 | 改动 |
|---|---|
| `src/pipeline/overscan_host.cpp` | 实现 `ovs_rasterise`（§2.3 三步：bbox → even-odd 扫描线 + 4×4 超采样 + 圆解析覆盖率 → 可分离高斯） |
| `src/shaders/vulkan/spk_overscan_add_mask.comp`（新） | `overscan.metal:208-229` 直译；`canvas` 为 read-modify-write buffer |
| `src/gpu/vulkan_gpu.cpp`、`CMakeLists.txt`、两个脚本 | +1 → 38 |
| `src/pipeline/overscan.cpp` | `rasterise` 的 `#else` 分支转调 `ovs_rasterise`（`#if __APPLE__` 分支保留 CG 版） |

**验收（stage 12）**

1. `overscan_edge_text: "KODAK PORTRA 400"` + `film_stock: kodak_portra_400` → **DX 码回读 == 1277 且奇偶校验通过**（`tests/overscan_checks.py:39-80` 的 `decode_dx()` 移植进 spike，断言见 `:190-193`）。
2. `kodak_gold_200` → 1548（`:195-197`）；`fujifilm_xtra_400` → 628（`:198-201`）。
3. `fujifilm_provia_100f` / `fujifilm_velvia_100` → **读不到 DX 码**（`:202-205`）；`kodak_vision3_250d`（无 DX）→ 读不到（`:241-243`）。
4. 120 Kodak / Fuji / CineStill 各出图一张，人工比对「名称 + 数字 + 批号 + 三角标记」的位置关系（`:283-321`）。
5. 135 Ilford 分支的 180° 翻转（`overscan.cpp:1666-1672` 的 `turn()`）单独验一张。
6. 40 个 group 的 `add_mask` dispatch 总耗时 ≤ 4 ms（live 档）。

**风险**：每 group 一次 `upload` + 一次 dispatch（`overscan.cpp:2290-2302`），Vulkan 上每次都有 barrier，最多约 60 组。缓解：先照抄（正确优先），> 8 ms 再做「N 张 coverage 拼图集 + 索引」合批（**不在本阶段**）。

### Stage D / stage 13 —— 齿孔光路（3.5 人日，含降级）

**目标**：打印侧「孔内无胶片」正确（不再把孔当胶片印黑），扫描视图里孔是白/黑 + 软边，不是刀切的黑块。

**改动文件**

| 文件 | 改动 |
|---|---|
| `src/shaders/vulkan/spk_overscan_film_present.comp`（新） | `overscan.metal:305-319` + helper `perf_sdf`/`erf_as`/`film_alpha`(`:231-303`) |
| `src/shaders/vulkan/spk_overscan_light.comp`（新） | `:331-394`；**首版按 §7.3 降级：跳过切墙（`P_WALL_*`）** |
| `vulkan_gpu.cpp` / `CMakeLists.txt` / 两个脚本 | +2 → 40 |

**验收（stage 13）**

1. `holes="white"` 时孔内 99 分位亮度 > 0.9×满量程（`tests/overscan_checks.py:247-252`）。
2. `holes="black"` 时孔内 99 分位 < 0.25×满量程，且**比周围片基更暗**（孔 1 分位 < 0.5×片基中位数，`:253-258`）。
3. 孔内部颜色纯白，通道差 < 150/65535（`:261-263`）。
4. **打印侧回归**：`scan_film=false` 时导出，孔区域不是密度块（与 stage 12 输出相比，孔区 RGB 差异 > 50%）。
5. `carrier="black"` / `"open"` 各出图一张，画布外沿行为正确（`overscan.metal:157` 的分支）。

**风险**：`film_alpha` 的 σ 合成（`:288-303`）依赖 `P_PX` 与固定的 17 µm / 0.0961 px；若画布 px 与 macOS 不同（同长边不同画幅），软边宽度会变——这是**正确行为**（物理 σ），但验收阈值（35–75 µm）要按 `mm_per_px` 换算后判断，不能写死像素数。

### Stage E / stage 14 —— 日期背印（4 人日）

> **状态（2026-11-03）**：代码已完成，见 `doc/05-开发文档/34`。实际落地与本节计划有三处差异：
> ① 探针编号用 **stage 13**（本节原写 14，stage 0–12 未动）；
> ② **不需要** `SPK_ENABLE_PORTED_DATE_IMPRINT` 这个宏 —— 日期渲染器就在 `overscan.cpp` 里，
>   该宏全树从未定义，删掉它才是解封；`CMakeLists.txt` 因此无需改动；
> ③ `kUnported[]` 不能是零长数组，改成 `const char* const* kUnported = nullptr;` + 计数 0。
> 另外本节没预见到的一点：`rebate` / `data` / 120 在无 overscan 时上游会**静默降级**（`overscan.cpp:2120`/`:2118`/`:2029`），
> 现在这三条改为明确报错，见 `34` §2.3。

**目标**：`date_imprint_active` 解封；`lcd` / `dots` / `data` 三面、四角、`frame`/`rebate` 两种放置、`135`/`120` 两种排版、`pair` 双帧、`text_b`、`data_text` 全部可用。

**改动文件**

| 文件 | 改动 |
|---|---|
| `src/pipeline/overscan.cpp` | 去掉 `:2189-2204` 的临时日期拒绝；确认「date only」恒等 layout 分支（`blur_.affine` 拷贝）在无 overscan 时正确 |
| `src/pipeline/windows_unported.cpp` | `#if !defined(SPK_ENABLE_PORTED_DATE_IMPRINT)`（与 stage A 的 overscan 开关分开） |
| `src/pipeline/windows_unported.hpp` | 同上，`date` 的 return 移进子开关 |
| `src/pipeline/engine.cpp:325-329` | 去掉 `"date_imprint"`；`kUnported[]` 变空数组（宏分支要能编过空数组） |
| `CMakeLists.txt` | `SPK_ENABLE_PORTED_DATE_IMPRINT=1` |
| `spike/spike_core.cpp` | `run_stage14()` |

**验收（stage 14）**

1. 仅日期（`overscan_active:false`）时**输出尺寸不变**（`tests/overscan_checks.py:155-160`）。
2. 日期落在右下：墨迹质心 `x > 0.6W`、`y > 0.7H`（`:156-160`）。
3. `style=dots` 与 `lcd` 的墨迹像素数/位置不同；`corner=tl` 把质心搬到 `x<0.4W, y<0.3H`（`:323-333`）。
4. `size=2.0` 的墨迹面积是 `size=1.0` 的 2.5–6.0 倍（`:334-336`）。
5. `style="neon"` → 报错且错误含 `neon`（`:399-403`）。
6. `inset_x/y = 0` vs `30` 两图不同（`:467-470`）。
7. `135_half` + `pair=true` + `text_b`：第二帧日期只在第二格，且与第一帧不同（`:565-568`、`:640-650`）。
8. 竖幅（portrait）帧的日期沿片向排列，不是正立（`:338-360`）。

**风险**：非数字字符被 `seven_seg_polys` 静默丢弃（`overscan.cpp:290-292`），所以 `date_imprint_text: "2026.05.01"` 只会印出 `20260501`。→ 不是 bug，是上游设计；**验收用上游测试的 `"'26 10 1"` 格式**，并在文档里写清。

### Stage F / stage 15 —— 字体族（4 人日）

**目标**：4 个 Helvetica/Arial/Menlo 分支（`overscan.cpp:1531/1537/1558/1709/1722/1848-1880/1940-1948`）出真字形，`text_width` 与字形同源。

**改动文件**

| 文件 | 改动 |
|---|---|
| `third_party/fonts/`（新） | 3 个子集 TTF：`LiberationSans-Regular/Bold`、`LiberationSansNarrow-Regular`、`DejaVuSansMono-Bold`（各约 35 KB，仅 ASCII 0x20–0x7E）+ `OFL.txt` |
| `src/pipeline/overscan_host.cpp` | `stb_truetype` 实现：`ovs_text_width`（`stbtt_ScaleForPixelHeight` + `GetGlyphHMetrics` 求和 + tracking）、Text 的 coverage 绘制（`stbtt_GetGlyphBitmapBox` / `MakeGlyphBitmap` + 亚像素定位）、缺字回退 `glyph5x7` |
| `src/pipeline/overscan.cpp` | `make_text` 直接删除（`#else` 分支里 Text 走 host 层） |
| `CMakeLists.txt` | include dir 加 `third_party/stb`（`:66-69` 现只有 `include`、`src`）；字体放 `resources/fonts/` 以复用 `:147-152` 的 `copy_directory resources` |
| `src/pipeline/overscan_host.hpp` | 增加 `bool ovs_load_fonts(const std::string& res_dir)`，由 engine 初始化调用 |
| `spike/spike_core.cpp` | `run_stage15()` |

**验收（stage 15）**

1. `kodak_portra_400` + 135：片边「KODAK PORTRA 400」不再是方块字；字形高度 == `cap_mm/px`（用墨迹包围盒量）；`text_width` 与墨迹宽度差 < 5%。
2. `cinestill_800t` 135：`N` / `NA`（Menlo 面）与数字可区分；120 分支的 `ArialNarrow` 批次号不超框（`:1879` 的 `while` 截断逻辑仍生效）。
3. 120 Kodak 的 `HelveticaNeue-Medium` 尾字与 `Bold` 头字在视觉上不同字重。
4. 非 ASCII：`overscan_edge_text="测试"` → 回退点阵，**不崩溃、不留空白**。
5. 字体缺失（`resources/fonts` 不存在）→ `ovs_text_ready()==false`，`rasterise` 退回 stage C 行为，**不影响其他分支**。

**风险**：`stbtt_PackFontRanges` 需要 `stb_rect_pack.h`（**仓库里没有**）。→ 缓解：不用 atlas，逐字形 `stbtt_MakeGlyphBitmap` 到栈上小位图再 blit（每 glyph ≤ 32×48 B），零新依赖。

---

## 6 工作量与风险

### 6.1 人日估算

| 阶段 | 内容 | 人日 | 累计 |
|---|---|---|---|
| A (stage 10) | 切 Apple 段、三开关宏、host 桩、CMake/脚本、stage10 + 7 组断言 | 3.5 | 3.5 |
| B (stage 11) | `spk_overscan_canvas.comp`（8 个 helper 直译）+ 内部保真/孔边缘验证 | 5.0 | 8.5 |
| C (stage 12) | coverage 光栅器 + `add_mask` + DX 回读验证 | 5.5 | 14.0 |
| D (stage 13) | `film_present` + `light`（含 §7.3 降级） | 3.5 | 17.5 |
| E (stage 14) | 日期背印解封 + 8 组断言 | 4.0 | 21.5 |
| F (stage 15) | 字体子集 + stb_truetype 后端 + 5 组断言 | 4.0 | 25.5 |
| 集成 | app 入口/导出尺寸回归、`spk_overscan_geometry` 消费、补丁链复核 | 2.0 | **27.5** |
| 合计 | | | **22–28**（含 20% 缓冲） |

依赖顺序：A → B → C → D；E 只依赖 A（可与 C/D 并行）；F 只依赖 C（可与 D/E 并行）。**最短关键路径 22 人日**。

### 6.2 TOP 风险

| # | 风险 | 概率 | 影响 | 缓解 / 判据 |
|---|---|---|---|---|
| R1 | **没有 macOS 逐像素参照**，视觉一致性无法证伪 | 高 | 中 | 走「同一份 `overscan_layout` 源码」+ 上游 `tests/overscan_checks.py` 的物理量阈值。**放弃逐位一致**，只承诺「结构一致 + 物理量在带内」 |
| R2 | **内存**：float32 3ch 画布，24 MP ≈ 300 MB（`image.hpp:27`），叠加负片/中间缓冲峰值可能 > 1 GB | 高 | 高（OOM kill） | stage 11 就测 full tier 峰值内存；超预算则加**画布像素上限**（如 32 MP）报 `SPK_ERR_USER`，并在文档写清「45 MP 导出不支持 overscan」。**不要**偷偷降采样 |
| R3 | Maleoon 驱动浮点收缩 / `exp`/`smoothstep` 精度差异 → 边框噪声条带 | 中 | 中 | `hash_u` 是纯整数（位精确）；其余用两次运行位相同性验证驱动稳定性；噪声幅度 < 1 LSB 时接受 |
| R4 | **性能**：canvas kernel 逐像素 12 leaks + 8 quads + `value_noise`，24 MP 可能 > 200 ms | 中 | 中 | stage 11 先量 live（目标 ≤ 25 ms）；超了就加 early-out（`gate_sdf` 远场且 `fog_amp==0` 时跳过 leaks），再考虑分块 |
| R5 | 每 group 一次 dispatch（最多约 60 次） | 高 | 低 | stage 12 量总耗时；> 8 ms 再做图集合批（延后，不做也能量产） |
| R6 | 宿主光栅器在 arm64 上的 CPU 时间（40 group × 小 bbox + 2 次高斯） | 中 | 低 | 单 group bbox 通常 < 200×100，总 < 5 ms；超了先合并同 exposure 的 group |
| R7 | warm-up 的 64×64 帧永远不匹配任何画幅（`engine.cpp:704-716` + `overscan.cpp:538-541`） | 高 | 低 | 已知副作用：`warm_up.kernels` 步骤恒失败。spike 忽略；另开 TODO |
| R8 | `add_mask` 未对 `exposure` 做 clamp → 高光溢出（`overscan.metal:222-228`） | 中 | 中 | 保持上游行为（曝光是线性量，溢出由后续曲线处理），但 stage 12 要验「字码处不死白」 |
| R9 | `edge_text` 任意输入（含中文）→ 缺字形 | 高 | 低 | 回退 `glyph5x7`；文档写明「非 ASCII 走点阵」 |
| R10 | 日期文本里的 `.`/`-`/`/` 被 7 段表静默丢弃（`overscan.cpp:290-292`） | 高 | 低（视觉） | 记录为上游行为；app 侧格式化只产生 `"'26 10 1"` 形状 |
| R11 | **reprint 状态机**：`set_overscan_frame`（`engine.cpp:1239`/`:1674`）与 `overscan_` 的跨 tier 一致性 | 中 | 高 | stage 10 就加断言：full 渲染 → 切 live → reprint，画布尺寸/相位与原 full 一致（`tests/overscan_checks.py:404-460`） |

---

## 7 明确不建议做的（以及降级方案）

### 7.1 不建议自研/引入 vImage 等价库
省 60 行代码，代价 300 KB–10 MB 依赖 + 许可审查。**降级：手写可分离高斯**（§2.4）。

### 7.2 不建议引入 FreeType
`third_party/stb/stb_truetype.h` 已在树内且体积小一个数量级。**降级：stb_truetype**（§2.6）。

### 7.3 不建议首版实现「切墙」光照（`overscan.metal:331-394` 的 `P_WALL_*` 部分）
- **省什么**：`wall_t` / `wall_tilt` / `wall_parallax` / `wall_glow` / `wall_scatter` 的差分法线（0.003 mm 三点采样）、per-hole 斜切、base 散射 → 占 `light` kernel 约 40% 复杂度，约 **2.5 人日**。
- **代价**：仅 `holes="black"` 且近距离观看时，孔边缘少一圈暗暖色斜壁；`holes="white"`（默认）几乎看不出。
- **降级方案**：`light` kernel 保留 `film_alpha` 软边 + 孔边 flare + carrier 混色，`P_WALL_*` 参数照读但不参与着色（留 `// TODO(P-03): cut wall`，保证参数面不变）。
- **什么时候补**：真机反馈「黑孔像贴纸/剪纸」时再补，2.5 人日，与当前阶段解耦。

### 7.4 不建议移植齿孔 burr（`overscan.metal:256-262`）
20–50 µm 毛刺在 live 档（0.023 mm/px）只有 1–2 px，且只有 25% 的孔有。**首版保留代码但可整段 `#if 0`**（省 0.5 人日），判据：真机 1:1 看不到 → 永久不做。

### 7.5 不建议追求「与 macOS 逐位一致」
CoreGraphics 的抗锯齿、CoreText 的字形 hinting、`vImage` 的 SIMD 求和顺序都无法复现。**验收口径改为**：几何逐字节一致（同一份源码）、物理量在带内（R1）、同 seed 自洽（两次运行逐字节相同）。

### 7.6 不建议支持 striped 执行器
上游自己拒（`overscan.cpp:520-521`），`settings.striped` 默认 false，没有 UI 入口。**保持拒绝**，错误文案不变。

### 7.7 不建议为 overscan 提高导出上限
45 MP 下画布 ≈ 47 MP ≈ 560 MB，加负片与中间缓冲必 OOM。**降级：画布像素上限 + 明确错误**（R2）。这是「不做」里唯一需要产品确认的一条。

### 7.8 不建议现在把 `add_mask` 改成图集合批
正确性优先。约 60 次小 dispatch 在 Maleoon 上完全可接受；等 stage 12 有实测数据再决定。

---

## 8 一键回归清单（每阶段结束时跑）

```bash
# 1) 引擎（arm64，含 4 个新 kernel 后 EXPECTED_SPV=40）
cd engine-ohos && bash scripts/build-engine.sh --abi arm64
#    期望：40 个 .spv；libentry.so 里能 grep 到 Pipeline::overscan_layout /
#    Pipeline::node_overscan / Pipeline::overscan_geometry_json 的真实现
#    （不再是 windows_unported 的桩），且 4 个 kernel 名在 .so 里可 grep 到

# 2) 补丁链：0001→0002→0003→0004..0009 在干净 clone 上 --check 全部 OK
git apply -p1 --check patches/000*.patch

# 3) HAP 与 stage
bash scripts/build-hap.sh --name latent-probe-v7-arm64
hdc install -r dist/latent-probe-v7-arm64-sign.hap
hdc shell "aa start -a EntryAbility -b <bundle>"
#    stage 10..15 逐个跑，日志落盘（spike 已支持逐行 flush）
```

每阶段必须满足：上一阶段的 spike 检查项**不回归**（尤其 stage 10 的几何断言与 stage 12 的 DX 回读）。

---

## 9 回滚

| 粒度 | 操作 |
|---|---|
| 单个阶段 | `git apply -R patches/000N-P-03*.patch`（每个阶段独立补丁，逆序剥） |
| 全部回滚 | 逆序 `0009 → 0004`；或关掉 `SPK_ENABLE_PORTED_OVERSCAN` / `SPK_ENABLE_PORTED_DATE_IMPRINT` 重新配置（`windows_unported.cpp` 的 8 个原实现重新生效） |
| 脚本/资源 | `build-engine.sh:147` 与 `build-hap.sh:63` 的 `40` 回 `36`；删 4 个 `.comp` 与 `overscan_host.*` |
| spike | 删 `run_stage10..15`、对应 `case`、文件头注释 |
| 字体 | 删 `third_party/fonts/` 与 `ovs_load_fonts` 调用；`ovs_text_ready()` 回 false 即退回点阵路径 |

---

## 附录 A 关键行号索引（下一个 worker 直接照着跳）

**`engine-ohos/upstream/engine/src/pipeline/overscan.cpp`**
`:22-24` Apple 头 · `:32-64` OsP · `:74-93` Rng · `:96-125` kFormats · `:139-239` EdgeLook · `:241-263` Op/Group · `:268-320` 七段 · `:322-352` light_weights · `:360-477` gate_shape · `:482-505` 四个几何方法 · `:507-791` overscan_layout · `:793-841` params_block · `:849-857` film_to_canvas_px · `:859-873` make_text · `:875-992` rasterise（CG `:909-961`，vImage `:966-990`） · `:994-1028` glyph5x7 · `:1030-1142` 点阵/DX/matrix_text · `:1144-1339` 字模表 · `:1340-1373` dot 系列 · `:1375-1390` text_width · `:1393-2153` imprint_groups · `:2159-2184` geometry_json · `:2189-2304` node_overscan · `:2306-2322` film_present · `:2324-2340` light

**`engine-ohos/upstream/engine/src/shaders/overscan.metal`**
`:14-37` P 索引 · `:39-43` canvas_to_film · `:45-55` hash/value_noise · `:58-80` sd_quad · `:82-120` gate_sdf · `:122-126` penumbra · `:128-142` sample_frame · `:144-206` kernel ① · `:208-229` kernel ② · `:231-303` perf_sdf/erf/film_alpha · `:305-319` kernel ③ · `:331-394` kernel ④

**`engine-ohos/upstream/engine/src/pipeline/windows_unported.cpp`**
`:8` overscan_wanted · `:10` gate_long_mm（**桩，必须真实现**） · `:12-14` overscan_frame（**桩**） · `:16-20` set_overscan_frame（拒绝） · `:25` geometry_json（**桩**） · `:27-35` node_overscan（拒绝） · `:37-43` film_present/light 转调 · `:49-80` P-02 的 `#if !defined(...)` 模板

**`engine-ohos/upstream/engine/src/pipeline/windows_unported.hpp`**
`:17-30` 错误开关（**overscan/date 的 return 在 `#endif` 外**，`:28-29`）

**`engine-ohos/upstream/engine/src/pipeline/engine.cpp`**
`:319-330` kUnported[] · `:704-716` warm-up 的 64×64 帧 · `:1111` 记 `overscan_frame` · `:1239`/`:1674` `set_overscan_frame` · `:1721-1727` delta 门注释 · `:1965-1975` `spk_overscan_geometry`

**`engine-ohos/upstream/engine/src/pipeline/pipeline.cpp`**
`:100` pitch 来自 `overscan_gate_long_mm` · `:455-457` node_count 3 · `:1861-1862` 同上 · `:1940-1945` film_overscan 阶段 · `:1999` print 侧 film_present · `:2046` print 侧 light

**`engine-ohos/upstream/engine/src/pipeline/pipeline.hpp`**
`:294-360` `OverscanLayout`（**无 `#ifdef`，可移植 POD**） · `:361-367` 三个几何 API · `:692-701` 节点声明 · `:806-810` `overscan_` 成员

**`engine-ohos/upstream/engine/src/core/params.cpp`**
`:151-190` overscan/date 全部字段（14 + 11）

**`engine-ohos/upstream/engine/CMakeLists.txt`**
`:40-51` option · `:52-64` APPLE/非 APPLE 源文件 · `:70-80` ported 块 · `:129-142` kernel 列表 · `:147-152` 资源拷贝

**`engine-ohos/upstream/engine/src/gpu/vulkan_gpu.cpp`**
`:52` kWorkgroup · `:56` KernelSpec · `:57-101` kKernels（`:98-100` 是 P-02 的两行） · `:103-107` find_kernel

**`engine-ohos/scripts`**
`build-engine.sh:147`（36） · `build-hap.sh:63-64`（36 / 39+36）

**`engine-ohos/spike/spike_core.cpp`**
`:1-20` stage 注释 · `:1092-1219` `run_stage9` 模板 · `:1238-1248` `case` 接入

**上游金标准（只读，不编译）**
`engine-ohos/upstream/engine/tests/overscan_checks.py:39-80` DX 回读 · `:82-110` 孔边缘 · `:131-154` 画布物理量 · `:155-176` 日期/拒绝 · `:190-205` DX 号 · `:235-263` 孔光路 · `:323-360` 日期面/角/尺寸 · `:404-460` reprint · `:640-650` pair

## 附录 B 新 kernel 的移植顺序（降低返工）

1. 先写 `spk_overscan_add_mask.comp`（20 行），验证 `kKernels` 登记 / binding 数 / `spk_global_index` 全链路通；
2. 再写 `spk_overscan_canvas.comp`（大头）：**先删掉 leaks 与 flare 出第一版**，跑通内部保真，再逐项加回（flare → fog → leaks）；
3. `film_present` 是剩下三个里最简单的，用来验证 `perf_sdf` / `film_alpha`；
4. `light` 最后写，且首版按 §7.3 降级；
5. 每加一个 kernel，立刻在 `kKernels` / CMake / 两个脚本里登记，并重跑 `build-hap.sh`（`EXPECTED_SPV` 是最便宜的一致性检查）。

## 附录 C 本计划没有覆盖的事（明确留给后续）

- app 侧 UI（画幅选择、字码输入、日期面板）：`app/entry/src/main/ets/` 目前 grep 不到 overscan/date_imprint，属 M8/M9 的排期，不在 P-03。
- 桌面 host 构建：`engine-ohos/build-verify/` 只有 OHOS 产物，上游 `tests/overscan_checks.py` 需要 dylib + ctypes，无法直接跑；本计划改为把断言移植进 spike（阶段验收即包含此项）。
- 45 MP 导出：见 §7.7，需产品确认后单独开条目。
