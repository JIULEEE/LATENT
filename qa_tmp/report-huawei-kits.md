# 华为能力调研：XEngine Kit / ArkGraphics 2D

调研时间：2026-11-09　范围：只读调研，不改代码
取正文方式：文档站是 Angular SPA，`curl` 直取只有 `<app-root>`。实测可用其内部接口取全文：
`POST https://svc-drcn.developer.huawei.com/community/servlet/consumer/cn/documentPortal/getDocumentById`，
body `{"objectId":"<slug>","language":"cn"}`，`value.content.content` 即整页 HTML。
下表"官方作用/版本/接口名"均取自该正文，非推测。

---

## 0 先给结论（一句话）

XEngine Kit 的 10 项能力**全部面向图形管线（render pass + 片元着色 + 送显）的 3D 游戏场景，且仅 Maleoon GPU、仅中国大陆、不支持模拟器**；
本项目是**纯 Vulkan compute（storage buffer 进、CPU readback 出）+ 色彩保真**的 RAW 修图引擎，两者架构正交，
**没有一项能落到热路径上**。ArkGraphics 2D 里 `drawing` / `displaySync` **值得评估**，`NativeBuffer/NativeWindow` **值得前置实验**。

本项目 SDK 事实：`app/build-profile.json5:9-10` → `targetSdkVersion 6.1.1(24)` / `compatibleSdkVersion 6.1.0(23)`；
本机 DevEco（6.1.1.125 / API 24）的 NDK 里 **不存在** `libxengine.so` 与 `xengine/xeg_*.h`（`sysroot/usr/lib/aarch64-linux-ohos`、
`sysroot/usr/include` 均无匹配，syscap 里也无 `Graphic.XEngine`）→ 试 XEngine 必须先额外装 Kit 组件，**第一条硬成本**。

---

## 1 能力对照表

| 能力 | 官方作用（一句） | 需要的 API 版本 / 设备 | 与我们的关系 | 可接入点 | 预期收益 | 成本(人日) |
|---|---|---|---|---|---|---|
| 空域GPU超分 | 单帧空域超采样重建高分辨率，倍率建议 [1.2,1.5] | 5.0.2(14) 增 Tablet/PC，5.1.1(19) 增 TV；Maleoon | **不适用**（超分改像素值，毁色彩保真；且我们无 FBO） | 仅预览纹理路径可挂 `HMS_XEG_CmdRenderSpatialUpscale` | 未知/为负 | 3 |
| 时域AI超分 | 相机 jitter 融合多帧 + NN 抗锯齿，倍率 [1.25,2.0] | 6.0.0(20) 补 GLES；5.1.0(18) Tablet/PC | **不适用**（需 jitter/depth/motion vector，静态图没有） | — | 无 | 5 |
| 空域AI超分 | GPU+NPU 协同单帧超分，倍率 ≤1.5 | 5.1.0(18) Tablet/PC；**Vulkan 要到 26.0.0** | **不适用**（NPU 不可复现，破坏"预览==导出"） | — | 无 | 5 |
| 自适应VRS | 按内容动态降片元着色率，视觉无损换性能 | 5.0.2(14)；Maleoon | **不适用**（VRS 只作用片元着色，我们 100% compute dispatch） | — | 0 | 0 |
| Subpass Shading | `VK_HUAWEI_subpass_shading`：Subpass 内 Compute 用 `SubpassLoad` 读 tile buffer 省带宽 | 5.0.2(14)；5.1.0(18) 增 TV | **不适用**（需 render pass + tile memory，我们无 attachment） | — | 0 | 0 |
| 光追反射 | FERT 求交加速的 RT 反射 | 6.0.0(20)；需 `VK_KHR_acceleration_structure`+`ray_query` | **不适用**（无场景几何/BVH） | — | 0 | 0 |
| 光追阴影和AO | RT 阴影/AO，少光线达高画质 | 6.0.0(20)；同上 | **不适用**（同上） | — | 0 | 0 |
| 光追全局光照 | DDGI / NNGI 实时 GI（含端云结合） | 6.0.0(20)；同上 | **不适用**（同上；"端云"=上传 RAW 到云，合规不可接受） | — | 0 | 0 |
| 控显分离 | 折叠屏展开态上下分屏：上渲染、下触控 | **26.0.0(API 26) 起**；仅部分折叠屏；仅 Vulkan 游戏 | **不适用**（需 `module.json5` 声明游戏，与 ArkUI + 手势冲突） | — | 0 | 0 |
| Maleoon API | 目录仅一行"高性能GPU排序"，正文实为 HPS / Radix Sort | 6.0.0(20)；Vulkan；`XEG_HPS_RADIX_SORT_EXTENSION_NAME` | **不适用**（只有 GPU 基数排序，我们无排序负载） | — | 0 | 0 |

> 通用约束（`xengine-kit-introduction`）：支持 Phone/Tablet/PC-2in1/TV，**仅中国境内**、**不支持模拟器**；调用前须查
> `SystemCapability.Graphic.XEngine`，且"**仅在使用 Maleoon GPU 芯片的设备上受支持**"，机型间特性集不同（逐设备 enumerate）。

---

## 2 建议立刻用

**没有。** 逐条查证后 XEngine 无一命中热路径；ArkGraphics 2D 里"零风险可立刻用"的项我们已在用（`Canvas`/`CanvasRenderingContext2D`），无净收益。
若必须交 1 条最低风险的：**不接任何 Kit，先把 795 ms 首帧分配打掉**（瓶颈见 §4 空域GPU超分行），自研项、收益确定。

---

## 3 建议评估后再定（3 条）

1. **`OH_NativeBuffer` + `PixelMap` 零拷贝交付链路**（ArkGraphics 2D「图形缓冲区」，C API）
   - 现状：引擎 `read()` 从 staging 拷到 CPU（`engine-ohos/upstream/engine/src/gpu/vulkan_gpu.cpp:532-561`），NAPI 再转
     `PixelMap` 给 `Image()`（`app/entry/src/main/ets/pages/S2Editor.ets:2203`、`:3527`）。
   - 设想：输出直接落 `OH_NativeBuffer`（`OH_NativeBuffer_Alloc`/`Map`），经 Surface 路径交给 ArkUI，省一次全图 memcpy + 一次 PixelMap 分配。
   - **前置实验**：16MP(≈12000×9000) 测「现状 readback→PixelMap」vs「NativeBuffer→PixelMap」端到端 ms，且连续 20 次不崩不泄漏（`Unreference` 配平）。
   - 收益未知（上限≈memcpy 时间，**不是** 795 ms 那段）。3 人日。
   - 风险：`native-image` 官方定位是 **GLES 外部纹理**（`GL_TEXTURE_EXTERNAL_OES`），与 Vulkan compute 不同栈，可能要绕 GL 上下文。

2. **`drawing` 模块（`@ohos.graphics.drawing`，首批接口 @since 11）重写直方图与曲线**
   - 现状：直方图 = ArkUI `Canvas`+`CanvasRenderingContext2D`，每帧 `beginPath/moveTo/lineTo×64/fill`×3 通道
     （`app/entry/src/main/ets/pages/S2Editor.ets:1719-1743`，实例 `:1746`、`:1776`）；曲线 = 声明式 `Polyline`+5 `Circle`
     （`app/entry/src/main/ets/components/CurveEditor.ets:245`、`:154`）。
   - 可用 API：`drawing.Canvas`/`Path`/`Brush`/`Pen`、`ShaderEffect.createLinearGradient/createRadialGradient/createSweepGradient`、
     `ImageFilter`、`PathEffect.createDashPathEffect`、`MaskFilter`。
   - **前置实验**：64-bin 三通道直方图改用 `drawing` 的 **C API（`capi-drawing`）在 NAPI 线程画**，量首帧/拖动重绘 ms 对比；曲线量 33 点 `Polyline` vs `drawing.Path` 手感。
   - 收益未知（底层同一引擎，**不保证更快**，真收益在"移出 UI 线程"）。2+2 人日。风险：单位是 **px 物理像素**，vp 换算易错。

3. **`displaySync`（`@ohos.graphics.displaySync`，@since 11）解耦自绘帧率**
   - 现状：曲线拖动 → 80 ms 防抖 → `regradeLive('grade')`（`CurveEditor.ets` 头注释），regrade 与 UI 帧率耦合。
   - API：`displaySync.create()` → `setExpectedFrameRateRange({expected,min,max})` → `on('frame',cb)` → `start()/stop()`；Native 侧 `NativeDisplaySoloist`。
   - **前置实验**：曲线拖动刷新挂 `displaySync`（expected 30/60），量掉帧率与发热。收益未知（痛点在渲染耗时不是调度）。1.5 人日，风险低（可回退）。

---

## 4 明确不用（含理由）

| 能力 | 理由（按硬性程度排序） |
|---|---|
| 时域/空域AI超分 | ① 破坏"预览==导出"（NN 不可逐像素复现）；② 需 jitter+depth+motion vector，静态图没有；③ 空域AI超分的 **Vulkan 到 26.0.0**，我们 compatibleSdk=23 |
| 空域GPU超分 | ① 只对"先低分辨率渲染再放大"的管线有意义，我们原地全分辨率 compute；② 超分改像素值 = 砸产品定位；③ 收益上限几 ms，而首帧 795 ms 的瓶颈在**缓冲分配/清零**（`app/entry/src/main/cpp/napi_init.cpp:109-129` 的 `LinearLease::alloc_ms_`），与超分无关 |
| 自适应VRS | **架构不匹配**：VRS 控片元着色率，我们 dispatch 无片元阶段 |
| Subpass Shading | **架构不匹配**：需 render pass + tile memory + `SubpassLoad`；我们 buffer→dispatch→readback，无 attachment（`vulkan_gpu.cpp:258-263` 建 Device 不解任何扩展） |
| 光追反射/阴影AO/GI | **只对 3D 场景生效**：需 BLAS/TLAS；我们处理 2D 图像，无几何无光线；GI 的"端云"会传 RAW 上云，合规否 |
| 控显分离 | ① **只对游戏生效**（`module.json5` 声明 + 全局单例监听）；② 仅折叠屏、仅 API 26；③ 与 ArkUI 布局 + 自研手势冲突 |
| Maleoon API / HPS 排序 | **无负载**：`HMS_XEG_CmdRadixSortHPS` 只做基数排序，我们不建 BVH、不排粒子 |
| 设备覆盖 | 以上全部：**仅 Maleoon、仅中国境内、不支持模拟器**；模拟器验收全部失效 |

---

## 5 ArkGraphics 2D 小结（能否替代现有 Canvas / 提速缩略图·曲线·直方图）

| 条目 | 判定 |
|---|---|
| 简介 `arkgraphics2d-introduction` | 能力地图：图像效果/色域/**可变帧率**/HDR/**自绘制 `drawing`**/NativeWindow·Buffer·Image·Vsync·Drawing |
| 可变帧率 `displaysync` | **可用**（§3-3）：`@ohos.graphics.displaySync` **@since 11**；NDK `NativeDisplaySoloist` |
| 过度绘制调试 `overdraw-dfx-guidelines` | 只是调试工具（看 overdraw），非 API；可排查 `HdsNavigation` 玻璃叠加层数 |
| 图形绘制与显示 `graphic-drawing-and-display` | **可用**，`drawing` **@since 11**（原文："本模块首批接口从 API version 11 开始支持"）。注意单位 **px**、单线程需自管 |
| 文本 `text` | 无净收益（已用 `Text`/`fillText`） |
| 离线图像处理 → `effectkit-filter-c` | **不可用于调色**：`effectKit`（@since 9）只有 brightness/blur/grayscale/取色，8-bit sRGB，会毁线性光管线；仅装饰可用 |
| NativeVSync `native-vsync-guidelines` | 须配合 displaySync/DisplaySoloist，单独用无意义 |
| 图形缓冲区 `native-surface` | **最值得评估**（§3-1）：`OH_NativeBuffer_Alloc/Map/Unreference`、`OH_NativeWindow_*`、`OH_NativeImage_*`（后者定位 GLES 外部纹理） |
| 术语 `graphic-term` | 无 |

**结论**：ArkGraphics 2D 里**没有**"直接替换 `Canvas` 且必然更快"的 API——`drawing` 与 `CanvasRenderingContext2D` 底层同一引擎，
收益只能来自"移出 UI 线程 / 少一次 JS↔native 穿越"；真正可能省时间的只有图形缓冲区（零拷贝），需实测。
缩略图 ArkGraphics 2D **不提供**解码/缩放（那是 Image Kit），**正文未取得，不建议据此决策**。

---

## 6 来源 URL（全部实取正文）

前缀：`G=`https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/　`R=`https://developer.huawei.com/consumer/cn/doc/harmonyos-references/　`C=`https://developer.huawei.com/consumer/cn/doc/doccenter-capabilities/

XEngine Kit
- 目录 C+xengine-kit-guide
- 简介（Maleoon-only / 仅中国境内 / 不支持模拟器 / SysCap）G+xengine-kit-introduction
- 开发准备 G+xengine-kit-preparations
- 空域GPU超分 G+xengine-kit-gpu-spatial-upscaling
- 空域AI超分（26.0.0 起支持 Vulkan）G+xengine-kit-ai-spatial-upscaling
- 时域AI超分 G+xengine-kit-ai-temporal-upscaling
- 自适应VRS G+xengine-kit-adaptive-vrs
- Subpass Shading G+xengine-kit-subpass-shading
- 光追反射 G+xengine-kit-rt-reflection
- 光追阴影和AO G+xengine-kit-rt-shadow-and-ao
- 光追全局光照 G+xengine-kit-rt-global-illumination
- 控显分离（API 26 起）G+xengine-kit-control-display-separation
- Maleoon API（正文仅"高性能GPU排序"）G+xengine-kit-maleoon-api
- 高性能GPU排序（HPS/RadixSort）G+xengine-kit-high-performance-gpu-sorting

ArkGraphics 2D
- 目录 C+arkgraphics-2d
- 简介 G+arkgraphics2d-introduction
- 图形绘制与显示 G+graphic-drawing-and-display
- 复杂绘制效果 ArkTS（ShaderEffect/ImageFilter/PathEffect/MaskFilter 用法）G+complex-drawing-effect-arkts
- `@ohos.graphics.drawing`（@since 11）R+js-apis-graphics-drawing
- `@ohos.graphics.displaySync`（@since 11）R+js-apis-graphics-displaysync
- `@ohos.effectKit`（@since 9）R+js-apis-effectkit
- NativeBuffer / NativeImage / NativeWindow：G+native-buffer-guidelines ・ G+native-image-guidelines ・ G+native-window-guidelines

> 未取得正文：`@ohos.multimedia.image` 的 `createPixelMap(desiredSize)` / `createThumbnail` 接口页（只拿到索引页）。
> 相关缩略图结论**仅基于目录名，不建议据此决策**。
