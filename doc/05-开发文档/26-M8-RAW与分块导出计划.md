# M8 计划：RAW 导入 与 全分辨率分块导出

- 日期：2026-11-03
- 状态：**计划**（未写一行代码）
- 前置：M7（overscan）未完成；本文件不改变 M7 的优先级
- 依据：`doc/04-技术架构.md` 附录 C（A-2 分级销毁、A-4 DI 延后）、
  `doc/research/06-真机实测数据.md`（峰值内存）、`doc/02-不能做的清单与绕过方案.md`（A1/A3）

---

## 0 结论摘要

| 问题 | 结论 |
|---|---|
| RAW 能不能做 | **能，但有一条硬岔路**：系统 Image Kit 的 DNG 解码（API 24+）只能解 **DNG**，不能解 CR3/NEF/ARW；要解各厂 RAW 必须编 LibRaw（LGPL-2.1，动态链接即可，不污染 GPLv3 的 App） |
| 分块导出能不能做 | **能，而且物理上是精确的**：模糊/光晕/颗粒/局部对比都是局部算子（σ 65–200 µm），条带 + halo 重叠不引入误差 |
| 45MP 单帧 | 仍然**不做**（`max_texture_dimension_2d = 8192` 就够不着 8192×5464 的长边，且峰值 2.5 GB 已被真机 DEVICE_LOST 证实） |
| 分块导出的真实上限 | 由**峰值内存**决定，不是 `maxStorageBufferRange`（真机 1 GB，不是瓶颈）。24MP 实测 2.71 GB 池、2.0 GB 峰值——手机上限大约在 **24MP** |
| 工期 | RAW（DNG 路径）2–3 天；RAW（LibRaw 路径）3–5 天 + 3 天集成；分块导出 2–4 周 |

---

## 1 RAW 导入

### 1.1 两条路，先选窄的那条

**路 A：系统 Image Kit（推荐先做）**

| 事实 | 出处 |
|---|---|
| API 24 起 `ImageSource` 可解 RAW 为 `ImageRawData`，并给 `DngMetadata`（DNG 1.4） | 平台文档（`doc/research/03` 记录） |
| 解码格式清单含 **DNG**（另有 JPEG/PNG/HEIF/TIFF…），**不含 CR3/NEF/ARW/RAF** | 同上 |
| 设备能力要查询：`image.getImageSourceSupportedFormats` | 同上 |

代价：只覆盖 DNG（Lightroom / 部分相机 / iPhone ProRAW 转出的 DNG）。
收益：零新增依赖、零 LGPL 义务、零包体增长。

**路 B：LibRaw（覆盖各厂 RAW）**

| 事实 | 出处 |
|---|---|
| 上游 `src/io/raw_decoder.cpp` 已写好，`#include <libraw/libraw.h>` | `engine-ohos/upstream/engine/src/io/raw_decoder.cpp:4` |
| 但 `SPEKTRALAB_BUILD_NATIVE_RAW` 在非 Apple 默认 **OFF** | `CMakeLists.txt:107` |
| LibRaw 0.22.2 源码树由 `SPEKTRALAB_LIBRAW_SOURCE` 指定，经 `cmake/LibRaw.cmake` 引入 | `CMakeLists.txt:11`、`:185` |
| 许可 LGPL-2.1 → 必须**动态链接**（`.so`），且提供替换该库的方式 | `doc/01-可行性评估与风险.md` R9 |

代价：包体 +3–5 MB、多一个 `.so`、交叉编译 LibRaw（它有自己的 autoconf/CMake，需要给 ohos 工具链打补丁）。
收益：CR3/NEF/ARW/RAF 全支持。

**裁决建议**：v1.1 先做路 A（DNG）。路 B 等有人真的拿 CR3 来问再做——
一条只能解 DNG 的 RAW 入口，比一条「号称支持 RAW 但一半机型打不开」的入口诚实。

### 1.2 无论哪条路，都必须解决的三件事

1. **色彩空间**：RAW 的相机原生空间不是 ProPhoto。上游 `raw_decoder` 走 LibRaw 的 `dcraw_process`，
   输出已是 sRGB/AdobeRGB；Image Kit 的 `ImageRawData` 给的是**传感器线性数据 + 元数据**，
   需要自己做去马赛克 + 相机矩阵 → 与 LibRaw 路径的结果**不可能一致**。
   → 必须在 `doc/01` 的风险表里记一条：**两条 RAW 路径出图不同**，不能互相回归。
2. **headroom**：`src/io/raw_headroom.cpp` 有专门的曝光余量处理（高光恢复）。RAW 的价值一半在这里，
   不做就等于「用 JPEG 的宽容度跑 RAW」。
3. **首帧预算**：真机 12MP JPEG 的 `open_ms = 197 ms`；RAW 解码 + 去马赛克通常 3–8×，即 **0.6–1.6 s**。
   按 `doc/05-开发文档/15` 的规则（>200 ms 必须有可见反馈），RAW 导入必须走**带进度的遮罩**，
   不能沿用现在「正在导入」的转圈。

---

## 2 全分辨率分块导出

### 2.1 为什么单帧 45MP 不行（已实测，不是推测）

| 证据 | 数值 |
|---|---|
| `max_texture_dimension_2d` | 8192（`doc/research/06`） |
| 45MP 8192×5464 三次渲染 | 全部 `VkResult -4`（`VK_ERROR_DEVICE_LOST`） |
| 45MP 峰值 | 2,685,665,520 B（2.5 GiB） |
| 24MP 峰值 / 池 | 2,016,000,192 B / 2.71 GB |
| 12MP 峰值 / 池 | 1,056,000,036 B / 1.37 GB |

**注意**：`max_texture_dimension_2d = 8192` 是**纹理**上限；引擎的平面是 storage buffer，
理论上不受它约束。45MP 失败的直接原因是**峰值内存**（2.5 GiB），不是尺寸。
这一点 `doc/02` 早期写成「尺寸上限」是错的，以本节为准。

### 2.2 分块为什么物理上精确

引擎里所有空间算子的作用半径都以 µm 表达，且远小于一个条带：

| 算子 | 半径 | 出处 |
|---|---|---|
| halation 散射 | σ ≈ 65 µm + 尾巴 | `doc/research/02` |
| DIR coupler 扩散 | 20 µm / 200 µm | 同上 |
| 颗粒团簇模糊 | 亚像素–数像素 | 同上 |
| 局部对比（contrast mask） | 由 `core_radius_mm` 决定，默认 ~1 mm | `params.cpp` |

一个条带只要在上下各多渲 `ceil(3σ / px_size)` 行再裁掉，结果与整帧**逐位相同**（同一 kernel、同一输入）。
唯一不满足局部性的是 **glare**（两次全图高斯，σ 可达数 mm）和 **print LUT 的统计**（midgrey 归一化）。
→ 这两项必须在**整帧缩略图**上算一次，把标量传给各条带。这是分块方案的核心难点，不是拼接。

### 2.3 分块的三条实现路线

| 路线 | 做法 | 工作量 | 风险 |
|---|---|---|---|
| **T1 条带（推荐）** | 按行切 512–1024 px 高的条带，`spk_render` 逐条带、导出时拼 TIFF | 2–3 周 | glare/midgrey 需先在全图缩略图上解出标量 |
| T2 瓦片 | 2D 分块，halo 双向 | 3–4 周 | halo 面积浪费大，收益不明显 |
| T3 只做「大尺寸导出」 | 用 3400 长边渲染后 Lanczos 放大到目标 | 3 天 | **不是真分辨率**，违背「导出必须与画布一致」的铁律 L1 |

**明确不做 T3**。放大出来的 45MP 是假的分辨率，比不给这个选项更糟。

### 2.4 验收（必须先有真机）

1. 同一张图、同一组参数：12MP 分块导出 vs 12MP 单帧导出，**逐像素最大差 ≤ 1 LSB**（8 bit）。
2. 24MP 分块导出峰值内存 < 1.8 GB（当前 24MP 单帧是 2.0 GB 峰值）。
3. 条带之间无可见接缝：在均匀渐变区取样，跨接缝行的差值与条带内部差值的分布一致。
4. 导出耗时：24MP ≤ 90 s（按 12MP 12.6 s 的线性外推 + 拼接开销）。
5. 中途失败（取消/内存不足）不留半张文件。

---

## 3 建议顺序

1. **先做 RAW 路 A（DNG）**：2–3 天，无依赖，能立刻让「专业用户」这条线成立。
2. **再做分块导出 T1**：它是 45MP 的唯一出路，也是 24MP 从「实验性」转正的唯一途径。
3. LibRaw 路 B 与 DI 导出（`digital_intermediate`）一起做——两者都要求「换掉输出端」，共享同一条导出管线改造。

---

## 4 未决问题（需要产品决策）

| 编号 | 问题 | 我的建议 |
|---|---|---|
| Q-M8-1 | DNG 之外的 RAW 要不要？ | 先不做；等真实需求 |
| Q-M8-2 | 分块导出的目标是 24MP 还是 45MP？ | 24MP（45MP 峰值不可控） |
| Q-M8-3 | 分块导出要不要暴露「条带数」给用户？ | 不暴露，只显示总进度 |
| Q-M8-4 | DI 导出（16 bit + `.cube`）什么时候做？ | 与 LibRaw 同批，v1.2 |

---

## 8 附录：SDK 24 的 DNG API 核实（2026-11-03，读 d.ts 而非文档站）

本计划 §3 写「RAW 先走系统 Image Kit 的 DNG 路径」。**核实后发现要分成两条子路径，不能笼统说"系统能解 DNG"。**

### 8.1 `ImageSource.createImageRawData()`（`@ohos.multimedia.image.d.ts:12326`，since 24）

```ts
interface ImageRawData {
  buffer: ArrayBuffer;      // 原始数据
  bitsPerPixel: number;     // 每像素实际占用位数（:11162）
}
createImageRawData(): Promise<ImageRawData>;   // throws 7700101 Bad source / 7700102 Unsupported MIME
```

`DngMetadata`（`:10184`）提供：`dngVersion`、`dngBackwardVersion`、`uniqueCameraModel`、
`localizedCameraModel`、`cfaPlaneColor`、`cfaLayout`、`linearizationTable`、`dngPrivateData` 等
（`MetadataType.DNG_METADATA = 16`，`:7199`）。

**关键判断：这是 CFA 原始数据，不是 RGB。** 拿到 `buffer` 之后要做：
去马赛克（Bayer → RGB）、黑电平、线性化表、白平衡（`AsShotNeutral`）、
相机矩阵（`ColorMatrix1/2`）→ XYZ → 我们需要的输入色彩空间。
**这等于自己写一个 mini raw processor（3–6 周），不是「接个 API」。**

### 8.2 `ImageSource.createPixelMap()`（老 API，DNG 在解码格式列表内）

若系统对 DNG 的 `createPixelMap` 走**内嵌预览或系统 RAW 管线**，我们直接拿到 RGBA，代价为零。
这条路**必须在真机上实测**（模拟器 Image Kit 的 DNG 支持不可信）。

### 8.3 因此 M8 的 RAW 子任务顺序改为

1. **M8-R1（半天，需真机）**：对一张 iPhone/相机 DNG 调 `createPixelMap`，
   记录：是否成功、`width×height` 是否等于 RAW 分辨率还是预览分辨率、耗时、内存。
   - 成功且是 RAW 分辨率 → **采用**，M8-R 完成，不做 demosaic。
   - 成功但是预览分辨率（通常 1024×768 或 1616×1216）→ **不可用**（伪 RAW），转 M8-R2。
2. **M8-R2（3–5 天）**：LibRaw 路（`SPEKTRALAB_BUILD_NATIVE_RAW=ON` + `cmake/LibRaw.cmake`），
   LGPL-2.1 → **必须动态链接**（`libraw.so` 单独打包，允许用户替换），并在 `关于` 页登记。
3. **M8-R3（不推荐）**：`createImageRawData` + 自写 demosaic。除非 R1/R2 都失败，否则不做。

### 8.4 对「效果」的影响（必须写进 PRD）

RAW 解码器不同 → 同一张 DNG 出图**不可能**与 macOS 版一致（去马赛克算法、相机矩阵、镜头校正都不同）。
所以 `doc/03-PRD` 里 RAW 的验收只能是「能打开、尺寸正确、不崩、色彩合理」，
**不能**写「与 macOS 版一致」。这条与 `doc/00` 的「measure then claim」一致。

### 附：M8-R1 实测（2026-11-03 23:5x，真机 HBN-AL00）
- 样张：`engine-ohos/tests/fixtures/sample-raw.dng`（6,372,698 B，filesamples 的 `sample1.dng`，DNG 1024×683）。
- 方法：把样张临时打进 rawfile，用 `getRawFileContent()` → `image.createImageSource(ArrayBuffer)` → `getImageInfo()` → `createPixelMap()`。
- 结果（诊断页原文）：`内置 DNG OK · 1024x683 · 读 16 ms · info 6 ms · 解码 18 ms · 解出 1024x683 · image/x-adobe-dng`。
- 结论：**系统 Image Kit 能直接解 DNG**，M8-R1 不必先引 LibRaw；但两条限制必须写进 PRD 验收——①解出来的是不是真正的 CFA 去马赛克结果无法从这条 API 判断（也可能是内嵌预览），需要用一张"预览与主图明显不同"的 DNG 复核；②系统解码器不支持自定义相机矩阵/白平衡，出图不会与 macOS（LibRaw 路径）一致，只能承诺"能打开、尺寸正确、不崩、色彩合理"。
- 探针已从 rawfile 移除该 6.4 MB 样张（发布包不含它），`DiagnosticsPage` 保留「选择文件」路线（`DocumentViewPicker`）供随时复测。

## 9. R2（LibRaw）现状核查（2026-11-04，离线）

结论：**LibRaw 不在仓库里，R2 必须联网下载 + 交叉编译，且当前没有产品理由去做。**

实测依据：
- `engine-ohos/upstream/engine/third_party/` 只有 `metal-cpp`、`stb`、`volk`、`README.md`，**没有 LibRaw**。
- `engine-ohos/upstream/engine/cmake/LibRaw.cmake:2` 的 `SPEKTRALAB_LIBRAW_SOURCE` 默认指向 `${SPEKTRALAB_DEPS_DIR}/LibRaw-0.22.2`；`:3-4` 文件不存在时直接 `FATAL_ERROR`，并提示运行 `engine/setup-libraw.ps1` / `setup-libraw.sh`。
- `:6-11` 用 `libraw_version.h` 校验**只接受 0.22.2**；`:13` 用 `GLOB_RECURSE src/*.cpp` 全量编译；`:32` 明确选 **LGPL-2.1** 分支；`:33` 单独建 `third-party/LibRaw` 目录（动态链接布局）。

因此 R2 的真实成本 = 下载 0.22.2 源码（约 10 MB）+ 写 OHOS `arm64-v8a` 交叉编译（`OHOS_ARCH`/`OHOS_STL` toolchain）+ 处理 demosaic/白平衡在手机上的耗时（12 MP 单帧预计 2–4 s）+ 交付时按 LGPL 提供可替换 `.so`。

**决策：R2 不做，直到出现明确用户诉求。** 理由：
1. R1 已覆盖主流场景（DNG 走系统 Image Kit，真机 18 ms 解码 1024×683）；
2. 手机相册里的 RAW 绝大多数是 DNG（iPhone ProRAW / 安卓原生 / 相机 DNG），CR3/NEF/ARW 需要用户先从相机导出，链路本来就断在传输上；
3. App 是 GPL-3.0-or-later，LGPL 动态链接在法律上没问题，但会引入"用户可替换库"的发行要求，增加上架复杂度。

若将来要做，验收只能写「能打开、尺寸正确、不崩、色彩合理」——**不可能与 macOS 逐像素一致**（去马赛克算法与相机矩阵不同）。

---

## 10. R3（分块导出 45MP）现状核查与决策（2026-11-04，离线）

**结论：R3 不做。** 45MP 单帧在 HarmonyOS 上是 A 类做不到，分块是唯一理论路径，
但它需要**引擎新增"按矩形区域渲染"的能力**，不是应用层能绕的。

### 实测依据

1. **C 接口没有区域渲染**
   `engine-ohos/upstream/engine/include/spektrafilm/*.h:247` 只有
   `spk_status spk_render(spk_session* session, const char* tier, spk_result* out);`
   —— 没有 offset / region / crop 参数，`spk_render` 永远渲染整幅画布。
   要分块就必须改 `Pipeline::render` 的语义（含 `tier_ratio()` 的换算），属引擎级改动。

2. **glare 是**整帧**的全局高斯场，不是局部算子**
   `engine-ohos/upstream/engine/src/pipeline/pipeline.cpp:1717` 用
   `lognormal_field(in.h, in.w, percent, …)` 在**整幅**上生成场，
   `:1726` 再对整幅做 `blur_.gaussian(field, sigma, …)`，`:1723` 的半径
   `sqrt(glare.amount)` 按 `tier_ratio()` 缩放。
   分块渲染时，条带边缘的 glare 会缺失邻域能量 → 必须**先解出全帧的场与统计量**，
   再喂给各条带；这意味着分块不是"把 render 调 N 次"，而是"把 pipeline 拆成两阶段"。

3. **印相 LUT 的 midgrey 统计是全局标量**
   同样属于"必须先看整帧"的量，条带内自算会得到不同的映射曲线，
   直接表现为**接缝两侧密度跳变**（不是 1–2 个像素的缝，是一条可见的线）。

4. **内存仍然不划算**
   即使分块，24MP 画布 float32 三通道 ≈ 300 MB / 张；45MP ≈ 560 MB。
   真机 24MP 已到 2.71 GB 峰值（见 `doc/04-技术架构.md` 附录 B 实测表），
   45MP 会直接 `VK_ERROR_DEVICE_LOST`——这与是否分块无关，因为**画布本身**就超了。

### 决策

- **v1 导出上限锁 24 MP**（实验档，设置里默认关），对外文案不承诺 45 MP。
- 若将来要做，前置条件是：引擎提供 `spk_render_region(session, tier, x, y, w, h, out)`
  + pipeline 拆成「全局统计阶段 / 区域渲染阶段」，预估 3–4 周，且仍需解决画布内存上限
  （可能要在区域渲染时用 half 精度或分通道存储）。
- 这一条已同步进 `doc/02-不能做的清单与绕过方案.md` 的 A 类表（A-3 的"分块导出"从
  「可绕过」降级为「不在 v1 范围」），并写清降级理由。

## §11 M8-R1b：系统 Image Kit 的 RAW 格式支持矩阵（2026-11-04 实测）

方法：把样本打进 rawfile → `getRawFileContentSync()` → `image.createImageSource(ArrayBuffer)`
→ `getImageInfo()` → `createPixelMap({desiredSize:{512,512}})`。设备：DevEco 模拟器
Pura 80 Ultra（HarmonyOS 6.1.1 / API 24），App v0.10.6。

| 样本 | 文件大小 | 结果 | 报出的原始尺寸 | `mimeType` | 耗时 |
|---|---|---|---|---|---|
| `sample-raw.dng`（filesamples） | 6.4 MB | ✅ | 1024×683 | `image/x-adobe-dng` | 71 ms |
| `RW图片.ARW`（用户提供，Sony） | 25.3 MB | ✅ | 1616×1080 | `image/x-sony-arw` | 159 ms |
| `CanonRaw.cr2`（exiftool 测试图） | 271 KB | ✅ | **8688×5792** | `image/x-canon-cr2` | 22 ms |
| `FujiFilm.raf`（exiftool 测试图） | 38 KB | ⚠️ | **8×8** | `image/x-fuji-raf` | 2 ms |
| Nikon `.nef` | — | 未测 | — | — | 下载源不可达，样本没拿到 |

**怎么读这张表（重要，别过度乐观）**
1. **「能解」≠「解的是 RAW 传感器数据」**。CR2 那行 8688×5792 只花 22 ms —— 真正做去马赛克
   不可能这么快，说明系统拿到的是**文件内嵌的大尺寸预览图**。DNG 1024×683、ARW 1616×1080
   同样更像预览尺寸而不是全分辨率。
2. 因此产品口径必须是「**能打开、尺寸/色彩合理、不崩**」，不能承诺「等同于相机 RAW 转片」。
   这正是 `doc/02` 里 A/B 类的判定，本次实测没有推翻它。
3. RAF 返回 8×8 说明：**系统对某些格式只是「没报错」**，返回的是垃圾尺寸。所以不能只看
   `createImageSource` 成不成功，必须校验 `width/height` 落在合理区间（例如 ≥ 1000 且宽高比 3:2±20%），
   否则会把 8×8 当成成功导入。
4. 用户在系统相册里能正常看 ARW，与上表一致：**相册能看 ≠ 我们能拿到全分辨率 RAW**，
   相册走的也是同一条系统解码路径。

**对实现的结论（写进 M8 的下一步）**
- R1（不引 LibRaw）继续成立：DNG/CR2/ARW 都能出图，足够支撑「导入 RAW 先能看」。
- 导入时必须做**尺寸合理性校验**，不通过就提示「这张 RAW 只能按预览尺寸导入（W×H）」，
  而不是静默按 8×8 处理。
- NEF 待补样本后再测；`doc/02` 的格式清单在补齐前不写「支持 NEF」。
- 真实 RAW 全分辨率仍要 LibRaw（LGPL-2.1 动态链接），那是 M8-R2 的另一条路，不与本条混谈。

**已落地的对策**：`doc/05-开发文档/63-v0.10.7-RAW导入尺寸校验.md`（`model/rawGuard.ets`，8×8 这类直接拒绝、预览尺寸放行并提示）。

样本现在留在 `engine-ohos/tests/fixtures/`（`sample-raw.dng`、`CanonRaw.cr2`、`FujiFilm.raf`），
**不进 HAP**：`qa-raw.*` 四个文件是临时打进 rawfile 验完即删的，交付包里没有它们。
