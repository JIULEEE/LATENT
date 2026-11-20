# 15 · Sprint B：调色层与几何（纯应用层方案）

> 时间：2026-11-06 · 目标版本：**v0.33.0（B1）/ v0.34.0（B2）**，仅为建议，见 §8
> 关系：`11-v1.1-v2-规划.md` 是里程碑总纲；`08-编辑器改版-高保真稿` / `09` / `13` / `14` 管编辑器结构与参数区尺寸；本文只补 **调色层** 与 **几何** 这两块新增面，不改既有结构结论。
> 证据：`qa_tmp/report-android-port.md`（Android 版调研，31,976 B）、`qa_tmp/report-sprintb-plan.md`（本文的调研报告，含 Android 源码逐行行号与两档对比）、`doc/03-PRD-需求文档.md` §8.8（FR-104 ~ FR-107）。
> 口径：**代码已读、未构建、未上真机**（本轮无设备）。性能一律引用 PRD §7 的实测基线 × 1.2 余量，不外推新数字。

## 0 一页结论

| 块 | 结论 | 落点 | 最小可用 | 完整体验 |
|---|---|---|---|---|
| 调色层 | **必须在引擎之后**（§2）；落在「我们的 NAPI 里、`spk_render` 之后、16→8 那一步」，数学在 0..65535 域上做，量化只发生一次 | `app/entry/src/main/cpp/napi_init.cpp:361-381` 的转换循环 | **3.0 人日**：6 个全局滑杆（对比/亮度/饱和/鲜艳/色温/色调） | **+6.0 人日**：5 通道曲线、HSL 3 通道、分离色调 4 区、黑白场、暗角、快路径重调色、DI 16bit 开关、预设 |
| 几何 | **必须在引擎之前**（§5），走既有 `io.geometry.*` 九键；唯一例外是拖拽期用 `PixelMap` 做临时预览 | `engine-ohos/upstream/engine/src/core/params.cpp:61-68` 的九键（引擎已实现，应用层零接线） | **2.5 人日**：90° 步进 + 水平/垂直镜像 + 片门锁定裁切，替换现有破坏性 `cropPrepared` | **+4.5 人日**：自由角度 ±45 + 拖拽预览 + 不锁比例自由裁切 + EXIF 方向 + 裁切预设 |
| 合计 | | | **5.5 人日**（对齐 Android 侧 5–6 人日的估算） | **10.5 人日** |

一句话的取舍：**几何把「拍什么」交给引擎（免费拿到引擎的重采样与颗粒口径），调色把「看起来怎样」留在应用层（零成本拿下预览=导出）**。

## 1 现状基线（先核一遍再谈方案）

| 能力 | 现状 | 证据 |
|---|---|---|
| 旋转 / 镜像 / 自由裁切 | **没有用户可交互入口**。只有导入期的居中裁切（到片门比例），而且是**破坏性**的：先 `fitPixelBudgetForBorder` 缩到 ≤12 MP，再 `crop` 出一份新的 prepared 图 | `model/cropMath.ets`（`cropRectFor` 等 6 个纯函数）、`services/imageService.ets:93`（`BORDER_PIXELS = 12_000_000`）、`:702-706`、`:713-723`；`viewmodels/EditorVM.ets:2014`（`prepareBorderFrame`）、`:2059`（`cropPrepared`）、`:1993`（`gateAspect`） |
| 引擎的几何能力 | **九键齐备但应用层零接线**：`geometry_crop_x/y/w/h`、`geometry_rotation_deg`（−45..45）、`geometry_quarter_turns`（int 0..3）、`geometry_flip_h/flip_v`，全部 `SHOOT, live=false` | `engine-ohos/upstream/engine/src/core/params.cpp:61-68`；全仓 `grep "geometry_" app/entry/src/main/ets` = **0 命中** |
| 应用层调色 | **完全没有**。参数区只有「引擎参数滑杆」：`model/printParams.ets`（印相）、`model/shootParams.ets`（前期）、`model/frameParams.ets`（边框/背印），没有任何曲线 / HSL / 分离色调 | 三个 params 文件 + `pages/S2Editor.ets:89` 的五个页签（胶片·印相·前期·边框·相纸） |
| 导出链 | `services/exportService.ets`：JPEG（优先原生 4:4:4）+ 可选 16bit TIFF（`.tif`）+ `.cube`；ICC/EXIF 已落地 | `exportService.ets:620-655`（`encodeJpeg444`，**强制 RGBA_8888**）、`:370-395`（`pixelMapFromRgba`）、`:594-600`（`iccForExport`） |
| 预览与导出的共同源 | **同一份文件**：`<logPath>.rgba`（CCTF 编码后的 8bit sRGB）。预览读它建 PixelMap，导出读它建 PixelMap 再编码 | 生产：`napi_init.cpp:361-381` + `:372`（`rgba_path = log_path + ".rgba"`）；消费：`EditorVM.ets:2802-2829`、`:2399-2415`、`exportService.ets:370-395` |
| 16bit 直出 | 独立出口，**不经过上面那份 8bit 文件**：`RenderDI` → `latent_di::write_tiff16` | `napi_init.cpp:1436-1463` |
| 撤销 | `UndoLayer = 'print' \| 'shoot'` 两层；`Snapshot` 含 `filmId/paperId/print/shoot/frame` | `EditorVM.ets:139`、`:173-182`、`:2588`（`applySnapshot`）、`:702`（`undoStack`）、`HISTORY_DEPTH = 20` |
| 项目落盘 | `Recipe` 有 `frame?: FrameParams`，缺键按中性补齐；但 `saveRecipe` **逐字段复制** | `services/projectStore.ets:38-55`、`:218-238` |

三点必须先说破，否则方案会做错方向：

1. 今天的片门裁切是**破坏性**的，它在 `openSession` 之前把 prepared 图改小；引擎的 `io.geometry` 是**同一次渲染内的前缀节点**，两者不是同一件事，几何方案要替换的是前者。
2. 引擎的九键几何**已经在 upstream 里实现完了**，本轮不需要（也不允许）改引擎；B1 的几何工作全部是应用层接线 + UI + 提交时机。
3. 调色层不存在「引擎参数」这条路：它不属于胶片/印相物理，进不了 `params.cpp` 的白名单，任何 `setParams` 尝试都会被引擎当未知键拒绝。

## 2 核心判断一：为什么调色层必须在引擎之后

### 2.1 推导（六条，逐条可查）

**① 域不同：调色数学是「显示参考域」的常数，引擎的内部是场景/印相域。**
`apply_pixel` 的第一批常数就是显示域的：`kPivot = 0.3857`（= 18% 灰在 sRGB 编码后的值）、曝光走 `pow(pow(c,2.2)*ev, 1/2.2)`、对比绕 kPivot 旋转、toned 在 kPivot 处分段。这些只在「已经编码成 sRGB 的画面」上成立。引擎在 `node_geometry` 之后跑的是负片生成、颗粒、光晕、overlay、印相 LUT，内部是线性的/密度域；把 sRGB 域常数塞进去，要么顺序错（先 gamma 后物理），要么每加一个效果就要重推一次常数。**结论：调色的输入必须是「已完成的一张照片」。**

**② 唯一能拿到「一张完整照片」的口子在渲染出口。**
`pipeline.cpp:2044-2063` 的 `film_prefix` 顺序是固定的 `input_cast → decode_input → node_geometry → auto_exposure`，之后才是负片/印相/overscan 画布/背印。想在引擎内部插调色，插点只能在 materialise 之前，这样 oversight 的画布边、日期背印是**在调色之后**才生成的 ⇒ 结果会是「画面调了色、画框没调色」。而 Android 的做法是整幅（含画布与背印）一起调：`grade_result` 直接作用在 `spk_result.rgba16` 上（`spektralab_jni.cpp:428-436`）。观感要一致，就必须在**所有**绘制完成之后。

**③ 引擎冻结。** `engine-ohos/upstream/**` 本轮不可改（Sprint B 的前提）。②已经说明「引擎内、materialise 之后」这个位置在 upstream 里并不存在可插的口子，所以这条路连讨论的必要都没有。

**④ 一致性：预览与导出共用同一份 `.rgba`，调色只要生产一次，两边天然一致。**
`napi_init.cpp:361-381` 把 16bit 结果逐行 `(v + 128) >> 8` 写成 `<logPath>.rgba`；`EditorVM.publishFrame`（`:2852-2888`）与 `renderExportPixels`（`:2399-2415`）→ `exportService.pixelMapFromRgba`（`:370-395`）都读这一份。把调色插在**这份文件的生产处**，预览与导出就是同一批字节，不需要第二套实现，也不会出现「滑杆动了、导出没动」这种最典型的调色 bug。

**⑤ 精度：插在 16→8 那一步，量化只发生一次。**
ArkTS 侧只能拿到 `PixelMap`（RGBA_8888，8bit），在那儿做曲线/黑场，暗部必然起梯级；插在 `napi_init.cpp:361-381` 的循环里，输入是 0..65535，`apply_pixel` 在 double 上算完再量化一次 —— 这正是 Android `nativeCopyArgbRange:615-635` 的做法（`c[x] / 65535.0` → `apply_pixel` → `clamp*255+0.5`）。

**⑥ 零成本锚点：全零时必须逐字节等于今天。**
Android 的 `apply()` 第一行 `if (!a.enabled || !px || !w || !h) return;`（`view_adjust.hpp:219-220`），`neutral()` 就是 `!enabled`。照抄这个短路，可以让「没调色 = 现状」变成一条**可用 `cmp` 验证**的不变量（见 §9 锚点 A1），这比任何肉眼验收都硬。

### 2.2 反证：三个候选位置，两个不成立

| 候选位置 | 判定 | 理由 |
|---|---|---|
| 引擎内（upstream 的 node 链里） | **不成立** | ②③：没有 materialise 之后的口子；且 upstream 冻结 |
| 我们的 NAPI 内、`spk_render` 返回之后（16→8 转换处） | **采用** | ①④⑤⑥ 全部满足；改动只在应用层 `napi_init.cpp`，引擎 ABI 不变 |
| ArkTS 侧（`PixelMap` 之后 / `EffectKit`） | **不成立（只能做兜底）** | 只有 8bit（`PixelMapFormat.RGBA_8888`）；`Filter` 只有 `brightness/blur/grayscale/invert/setColorMatrix`，**没有曲线、没有 HSL、没有分离色调**（`@ohos.effectKit.d.ts`），`PixelMap` 上也没有 `applyColorFilter`（`@ohos.multimedia.image.d.ts` API 24 全文件无此符号）；而且要多一份全帧缓冲（3400 档 ≈ 30.8 MB，见 `exportService.ets:370-395` 的注释）与一次全帧拷贝，正撞 PRD §7.5「12MP 导出峰值 ≤1.4 GB」 |

补充一条实测理由：`services/exportService.ets:620-655` 的 `encodeJpeg444` 会先校验 `info.pixelFormat !== image.PixelMapFormat.RGBA_8888` 并抛错。任何「调色顺带改像素格式」的实现都会把导出链打断。

### 2.3 定下的落点（B1 就要这么写）

- 参数载体：`RenderSession::render` 新增一个可选入参（JSON 字符串或 double 数组），由 `napi_init.cpp` 自己解析；**不经过 `setParams`**，引擎不知道它存在。
- 应用点：`napi_init.cpp:361-381` 的循环内，先 `uint16 -> double/65535`，走 `apply_pixel` 等价实现，再量化成 8bit 写 `.rgba`。
- `RenderDI`（`:1436-1463`）默认**不**调色（见 §7 硬约束 3 与 §11 未决 2）。
- ArkTS 侧只需要：一个 `model/gradeParams.ets`（纯函数：中性值、范围夹取、delta 序列化）、`Snapshot`/`Recipe` 加字段、一个页签的 UI。

## 3 调色层：范围建议（逐项）

区间一律沿用 Android 的 UI 口径（−100..100，黑/白场 0..50，暗角中点 0..100 默认 50），因为它们在 `view_adjust.hpp` 里已被证明是「滑到头也不难看」的范围。默认值全部为 0（= 恒等）。

| # | 控件 | 用户价值（一句） | 与引擎既有参数是否重叠 | 默认 / 区间 | 可撤销 | 预览=导出 |
|---|---|---|---|---|---|---|
| 1 | 对比度 | 让片子「立」起来或柔下去，不动印相 | **不重叠**：`contrast_mask_*`（`params.cpp:101-115`）是有空间半径的**局部**对比（需要 `contrast_mask_active`），这里是无半径的全局绕 kPivot 旋转 | 0 / −100..100 | 是（`grade` 层） | 是（同源） |
| 2 | 亮度 | 微调整体明度，不动负片与印相曝光 | **感知重叠**：`print_exposure`（印相曝光）在物理上是「多给纸一点光」，这里是幂律；两者都动曲线斜率，但同时用会打架 ⇒ UI 需标注「后期明度，不动印相」 | 0 / −100..100 | 是 | 是 |
| 3 | 饱和度 | 色彩浓淡 | 不重叠（引擎无全局饱和度键） | 0 / −100..100 | 是 | 是 |
| 4 | 鲜艳度 | 只提「灰的」颜色，不动已经很艳的（皮肤/霓虹） | 不重叠 | 0 / −100..100 | 是 | 是 |
| 5 | 色温 | 冷暖，做「胶片偏黄/偏蓝」的最后一点手感 | **有重叠但语义不同**：`m_filter_shift` / `y_filter_shift` 是放大机 CC 滤镜（PRINT 层，改的是纸的受光，会连带纸 LUT 的非线性），这里是出片后的线性通道增益（`gain = {1+0.35t, 1−0.22g, 1−0.35t}`） | 0 / −100..100 | 是 | 是 |
| 6 | 色调 | 绿-品红轴，修偏色 | 同上 | 0 / −100..100 | 是 | 是 |
| 7 | 高光 / 阴影 | 分区提亮压暗，救回高光或提亮暗部 | **概念重叠**：`contrast_mask_highlights/shadows/core`（局部对比的三个分区权重）与 `scanner_*_correction`（黑白点归一）都能改变两端观感；这里的权重是 `0.45*toned²` / `0.25*(1−toned)²` 的纯亮度分区 | 0 / −100..100 | 是 | 是 |
| 8 | 黑场 / 白场 | 定调「最黑的那点」和「最白的那点」，做真正的 Levels | **概念重叠**：`scanner_white_correction` / `scanner_black_correction`（`printParams.ets:22-23`）是**自动**按画面 y_white / y_black 归一；这里是**手动**定标（`0.3` 系数，注释解释了为什么不是 0.5） | 0 / 0..50 | 是 | 是 |
| 9 | 亮度曲线 / RGB 曲线 | 一个点就能做出胶片肩部/趾部的手感，比 6 个滑杆加起来表达力强 | 不重叠 | 恒等 / 8 控制点 × 5 通道（rgb、luma、r、g、b） | 是 | 是 |
| 10 | HSL 3 通道 | 只动某个颜色（天空更蓝、草更黄），不改整体 | 不重叠 | 0 / 每个通道色相 ±180、饱和/明度 ±100 | 是 | 是 |
| 11 | 分离色调 | 高光暖、阴影冷的经典电影感 | **与 4 区色彩平衡同源**：Android 用 `cb[4][3]` + `cb_lum[4]`（master/shadows/midtones/highlights），权重 `ws=(1−ls)²`、`wh=ls²`、`wm=max(1−ws−wh,0)`；B1 不做，B2 一次做满 4 区 | 0 / 色相 0..360、饱和 0..100 | 是 | 是 |
| 12 | 暗角 | 把视线收回中心，模拟放大机/镜头 | 不重叠（引擎有 `lens_blur_um` 但那是扫描镜头模糊，不是暗角） | 0 / 强度 −100..100、中点 50 / 0..100 | 是 | 是 |
| 13 | 曝光 | —— | **不推荐做**：与 `print_exposure` 及 `exposure_compensation_ev` 双重叠加，用户无法预期哪个在动 | — | — | — |

关于「可撤销」为什么便宜：`UndoLayer` 现在只有 `'print' | 'shoot'`（`EditorVM.ets:139`），加第三个值 `'grade'` 后，调色撤销 = **对缓存的帧重跑一次调色**，不碰引擎。对比一下三层的代价：印相撤销 = 一次 348 ms 重印；前期撤销 = 一次 2.3 s 负片重建；调色撤销 = 一次 20–40 ms 的逐像素重算。`HISTORY_DEPTH = 20` 不变。

「预览=导出」那一列全写「是（同源）」的原因在 §2.1④：它们吃的是同一份 `<logPath>.rgba`，调色只在这份文件的生产处发生一次。唯一例外是 16bit DI（§7.3）。

## 4 调色层：两档方案

### 4.1 最小可用（M 档，3.0 人日）

| # | 内容 | 人日 |
|---|---|---|
| M1 | 原生调色核：把 `view_adjust.hpp` 中 6 个滑杆需要的子集（温度 / 色调 / 对比 / 亮度 / 饱和 / 鲜艳度）等价实现到 `napi_init.cpp` 的 16→8 循环里；`neutral()` 短路保证全零时字节不变；参数用 double 数组从 NAPI 传入 | 1.0 |
| M2 | 应用层接线：`model/gradeParams.ets`（`GradeParams` + 中性值 + 夹取 + delta 序列化，纯函数、可在 Node 直跑）；`render` 调用处带上参数；`Snapshot` / `UndoLayer` / `Recipe`（含 `projectStore.saveRecipe:218-238` 那段逐字段复制）三处同步 | 1.5 |
| M3 | UI：第六个页签「调色」+ 6 个滑杆（复用 `components/PrintSlider.ets` 与 `model/paramSpec.ets` 的量纲约定），拖动只改字段、松手提交 | 0.5 |
| M4 | 测试：`engine-ohos/tests/arkts/gradeParams.test.mjs`（仿 `cropMath.test.mjs` 的纯函数测法）+ 锚点 A1 的 `cmp` 脚本 | 0.5 |

为什么 M 档只有 6 个滑杆：曲线要一张可触摸的图 + 控制点增删 + 单调插值保护，HSL 要色相盘（Android 侧调研把这两项列为「要做对」的头号工作量：盘面调色相、外圈手柄调饱和必须拆成两件事）。两者都不适合塞进「五页签变六页签、参数区只有 84vp」的现有结构里打头阵，所以它们进 F 档。

### 4.2 完整体验（F 档，+6.0 人日）

| # | 内容 | 人日 |
|---|---|---|
| F1 | 5 通道曲线（rgb / luma / r / g / b）× 8 控制点 + 单调三次插值（Fritsch-Carlson，与引擎的曲线数学同源）+ 触摸曲线编辑器（选中点、双击删点、端点保护） | 1.5 |
| F2 | HSL 3 通道（色相 / 饱和 / 明度）+ 色相盘交互（盘面调色相、外圈手柄调饱和） | 2.0 |
| F3 | 分离色调 4 区（master / shadows / midtones / highlights × 色相 / 饱和 / 明度）+ 高光/阴影 + 黑场/白场 + 暗角 | 0.5 |
| F4 | 快路径 `gradeRgba(path, w, h, params, outPath)`：只改调色时不重印，直接对缓存的 8bit `.rgba` 重算（1600 档约 1.7 MP，估算 20–40 ms + 读盘约 6.8 MB） | 0.5 |
| F5 | DI 16bit 的调色开关（见 §7.3：默认关，且必须先在编码域而非线性域） | 0.5 |
| F6 | 预设 / 复制参数到其他项目 | 0.5 |
| F7 | 与 Android 的金标对拍：同一张图 + 同一组参数，逐像素最大差 ≤1/255 | 0.5 |

真机验收另计：B1 +0.5 人日、B2 +0.5 人日（含 §9 锚点全跑一遍）。

### 4.3 风险

| 风险 | 影响 | 缓解 |
|---|---|---|
| **API 23 上 EffectKit / PixelMap 的滤镜能力不足** | 若实现滑到 ArkTS 侧，曲线与 HSL 直接做不出来（`Filter` 只有 `blur/brightness/grayscale/invert/setColorMatrix`，PixelMap 上没有 `applyColorFilter`） | 已在 §2.2 排除；`setColorMatrix`（@since 12）只用于拖拽期临时预览与灰度辅助 |
| **8bit 阶梯** | 曲线 / 黑场在暗部起梯级 | B1 就插在 16→8 处（§2.1⑤）；F4 快路径是 8bit，需用暗部灰阶图在真机专项看，必要时降级为「松手后走一次完整 render」 |
| **`pow` 的 CPU 成本** | 1.7 MP × 3 通道 × 1–2 次 `pow`，标量实现可能吃掉 420 ms 预算的一大半 | 常数在外层预计算（`ev`、`gain`、`1/(1+0.8b)`）；`ev==1` / `contrast==0` 等分支跳过；必要时 `pow` 换 4096 项 LUT；锚点 A2 盯死 |
| **两档尺度不同** | 1600 档与 3400 档结果必须一致 | 全部逐像素 + 归一化坐标（暗角用 `x/w`、`y/h`），与尺度无关；锚点 A3 用直方图前 5 桶比对 |
| **与分屏对比的交互** | 左侧若显示原图，不应被调色 | 与 Android `spektralab_jni.cpp:615` 的 `!g_result_is_source` 判断同构：只对「成片」一侧调色 |

## 5 核心判断二：为什么几何必须在引擎之前

### 5.1 推导（五条）

**① 引擎里现成就有一条「正确位置」的几何节点，而且位置是刻意的。**
`pipeline.cpp:2044-2063` 的 `film_prefix` 顺序是 `input_cast → decode_input → node_geometry → auto_exposure`，即**解码之后、负片之前**。`node_geometry`（`pipeline.cpp:591-660`）第一件事是 `source_long_edge_ = std::max(in.h, in.w)`，注释写明理由：颗粒 / 光晕的尺度要按**裁切前**的长边算，否则裁一刀颗粒就变粗。这条语义只有在「几何在物理之前」时成立。

**② 分辨率：前裁是「按裁后画面重新定采样」，后裁是「从成品里再切一块」。**
引擎按 `pixel_size_um_ = long_mm * 1000 / source_long_edge_` 定像素密度，几何在链首 ⇒ 裁出来的那块仍由**原始解码数据**重采样得到。若在引擎之后裁，用的是已按整幅缩好的 8bit 成品，密度不可能变高，只可能变低，且多一次重采样。

**③ 插值次数与精度：后置旋转是第二次重采样，而且只有 8bit。**
`node_geometry` 用 double-float 两段上传旋转矩阵，注释写着「float32 坐标在 8k 轴远端会偏半像素」。若在应用层对 8bit sRGB 成品做自由旋转，等于在 8bit 上做双线性、四角还要填充；更糟的是颗粒已经被烘进负片，再旋一次会让颗粒方向与画面方向不一致（出现斜向拖影感）。

**④ 与 overscan 的形状判据天然对齐。**
`overscan_layout` 是在**几何之后**检查形状的（调用点在 `node_overscan` 内，`overscan.cpp:2241`，用的是几何后的 `in.w / in.h`），所以「送进引擎的画幅必须与片门同形」这条约束在几何前置时由引擎自己兜住。反过来，若把裁切放到引擎之后：overscan 画布会先按未裁的画幅生成，结果是「画布边按 3:2 做、画面被裁成 1:1」，边框会凭空变宽 —— 这是视觉上立刻能看出来的错。

**⑤ 提交时机是唯一的人机成本。**
几何属 SHOOT 层（`params.cpp:61-68` 全部 `live=false`；`frameParams.ets` 注释记着「改任一 key 要重建负片 ~2.3 s」），按 PRD §7.2 属 **D 级**：拖动中不逐帧渲染，松手才提交。这不是缺陷：它把 2.3 s 藏进「松手」这个用户本来就在等的动作里，且 PRD §7.4 的活线（换胶片完整 2314 ms / ≤2800 ms）与它同一档。

把五条合起来就是一句话：**几何改的是「拍什么」，属于物理输入，必须交给引擎；调色改的是「看起来怎样」，属于显示输出，必须留在应用层。** 两块的分界线正好落在 `spk_render` 返回值这一处，这也是本方案唯一的改动面。

### 5.2 唯一例外：拖拽期的临时预览

拖动裁切框 / 旋转角度时，用 `PixelMap.crop / rotate / flip`（API 9–12 起就有的整图变换）对**当前上屏的那张 PixelMap** 做一次即时变换，让框或角度跟手；松手后丢弃这个临时 PixelMap，提交 `io.geometry` 让引擎出真正的帧。这与 Android 的「松手提交」一致，也符合 PRD §7.2 的 A 级 ≤16 ms（1.7 MP 内的整图变换）。

注意：临时预览**不需要**正确（`rotate` 的边界填充会露黑角），它只负责「跟手感」；成片由引擎出，引擎裁切后没有黑角。

### 5.3 与 `cropPrepared` 的关系（必须先决定，否则会裁两遍）

现有 `prepareBorderFrame`（`EditorVM.ets:2014`，四个调用点 `:1259 / :1386 / :1894 / :2610`）在开 session **之前**把图裁成片门比例，`cropPrepared`（`:2059`）会重新解码或复制 + `fitPixelBudgetForBorder` + `cropToRatio`。它与 `io.geometry` 的区别是「破坏性 vs 非破坏性」，**不能共存**：同时存在就是「裁了一刀又缩了一刀」。

B1 的处理：几何参数非恒等时走 `io.geometry`，跳过 `prepareBorderFrame` 的裁切分支（保留它对 16bit 源的兜底与日志文案）；几何恒等时保持现状。这样「没动几何 = 今天的行为」又是一条可测不变量（锚点 A4）。

## 6 几何：两档方案

### 6.1 最小可用（G 档，2.5 人日）

| # | 内容 | 人日 |
|---|---|---|
| G1 | 参数接线：`model/geometryParams.ets` + `Snapshot` / `Recipe` / `UndoLayer`；`setParams` 下发九个 `geometry_*` 键（注意 `quarter_turns` 是 int、`flip_h/flip_v` 是 bool，构造器按 `paramSpec.ets` 的既有写法，别把 int 写成浮点） | 0.7 |
| G2 | UI：前期页签内 3 个按钮（左转 90° / 右转 90° / 水平镜像），垂直镜像放长按菜单；状态用 `quarter_turns` 表达，按钮即累加（0..3） | 0.8 |
| G3 | 片门锁定裁切：裁切框只能等比缩放 / 平移，四边映射到 `geometry_crop_x/y/w/h`（0..1 比例），松手提交；比例来自 `frameRatioFor(format)`，与 `cropMath.cropRectFor` 同口径（0.5% 内视作已合） | 0.7 |
| G4 | 与 `prepareBorderFrame` 的分流（§5.3）+ 测试（`geometryParams.test.mjs`；重点覆盖 5% 容差、取偶、`evenOffset` 允许 0 这三个边界） | 0.3 |

`cropMath.ets` 的纯函数直接复用（`evenUp / evenDown / evenOffset / cropRectFor`），**不要重写**：它记录了两次真机 bug 的教训（`evenOffset` 复用 `evenDown` 会把 x 变成 2、整体右下移 2px；容差从 5% 收紧到 0.5% 是为了防止反复裁把图越裁越小）。

### 6.2 完整体验（H 档，+4.5 人日）

| # | 内容 | 人日 |
|---|---|---|
| H1 | 自由角度 ±45°（`geometry_rotation_deg`）+ 拖拽转盘 / 双指旋转 + 水平仪 | 1.5 |
| H2 | 拖拽期 `PixelMap` 临时预览 + 松手提交 + 进度浮层（PRD §7.2 D 级的三件套：可离开、可取消、不逐帧） | 1.0 |
| H3 | **不锁比例**自由裁切：仅在 `overscan_active = false` 时开放（§7.1）；开边框时按钮置灰并给出原因文案，不是静默失效 | 1.0 |
| H4 | EXIF 方向消费（FR-06 验收④：旋转 90° 后不二次旋转）+ 裁切预设（1:1 / 4:5 / 16:9 / 片门）+ 恢复原图 | 1.0 |

### 6.3 风险

| 风险 | 影响 | 缓解 |
|---|---|---|
| **D 级 2.3 s 的等待** | 连点三次旋转 = 三次 2.3 s | 任务串行合并：新点击取消前一次，只提交最终状态；进度浮层可取消（PRD §7.2 已要求） |
| **5% 形状容差与取偶打架** | 偶数宽高与片门比例可能差约 0.3%，5% 内没问题；但反复「裁切 → 开边框 → 关边框」可能累积漂移 | 永远从**原始 prepared 尺寸**重算裁切矩形，不从上次的裁切结果再裁（与 `cropMath.cropRectFor` 的 0.5% 判据一致） |
| **24MP / 45MP 的几何** | 几何前置会让负片变小（好事），但自由角度引入全帧重采样 | 引擎侧已有；应用层只需保持 24MP 实验路径的二次确认（PRD §7.6） |
| **`PixelMap.rotate` 的边界填充** | 任意角度旋转后四角露空白 | 见 §5.2：只用于跟手感，不追求正确 |
| **与 `prepareBorderFrame` 双裁** | 最坏情况图被裁小两级 | §5.3 分流 + 锚点 A4（几何恒等时 prepared 尺寸逐字节不变） |

## 7 与引擎耦合的三处硬约束

### 7.1 overscan 的画幅形状判据在几何之后（决定「自由裁切」的合法域）

`overscan_layout`（`overscan.cpp:500-537`）比较画幅与片门的长短边比例，`if (std::fabs(ratio - 1.0) > 0.05)` 才报错；错误原文在 `overscan.cpp:535`：`"overscan: a %u x %u frame is not the %s gate's shape (%g x %g); crop the picture to the gate first"`。调用点在 `node_overscan` 内（`overscan.cpp:2241`），用的是**几何之后**的 `in.w / in.h`。

⇒ 硬约束：**开边框时，裁切只能锁片门比例（±5%）；关边框时才可以任意比例。** 「自由裁切」因此不是一个开关，而是一个「只在 `overscan_active = false` 时可用」的能力。这也解释了 5% 这个数字为什么会同时出现在引擎与应用层（`frameParams.ets` 注释：与引擎的 `|ratio-1| <= 0.05` 判据同一口径）。

### 7.2 几何属 SHOOT 层，任何键变更都重建负片（决定交互契约）

`params.cpp:61-68` 九键全部 `SHOOT, live=false`；`engine.cpp:90-91` 把九键列入「变更需重建」名单；`engine.cpp:209-221` 的 `TierState` 缓存 `image / negative / has_negative / overscan_frame_w / overscan_frame_h`；`engine.cpp:1150 / :1278 / :1713` 在重印前用 `set_overscan_frame` 恢复画布布局。

⇒ 硬约束：几何控件**必须**归 D 级（松手提交 + 可取消 + 进度浮层），不得沿用印相滑杆那套 80 ms 防抖（那套对应 348 ms 重印，物理上承载不了 2.3 s 的重建）。好消息是 `pipeline.cpp:447` 的 `node_count_ += params_.io.geometry.is_identity() ? 0 : 1` 说明恒等时零成本，所以「默认不裁 = 不多花一毫秒」。

### 7.3 「一份已调色的成品」是唯一事实源（决定预览=导出，并排除 16bit DI）

三条出口：预览（`publishFrame` 读 `.rgba`）、JPEG（`encodeJpeg444` + 兜底 `ImagePacker`，强制 `RGBA_8888`）、DI（`RenderDI` → `latent_di::write_tiff16`，16bit）。前两条吃同一份 `.rgba`，第三条**不经过它**（`napi_init.cpp:1436-1463`）。

⇒ 硬约束：
1. 调色只能在这份 `.rgba` 的**生产处**做一次。任何「导出时再补一次」的实现都会与预览不一致，而且 JPEG 那条还强制 `RGBA_8888`（`exportService.ets:647` 一带会抛错），格式不容变更。
2. **DI 不能默认套用同一套调色**：`write_tiff16` 的 `Tagging` 默认是线性域，而调色数学（`kPivot`、`pow(...,2.2)`）是编码域常数。对线性 DI 直接套用会得到一张「暗且灰」的图。B1 的立场：**DI 保持不调色**（它本来就定位成「拿去别的软件继续调」的中间件）；B2 若要支持，必须先在编码域算再转回，并做成显式开关。
3. 预览方与导出方**不得各自实现一份调色**。否则会出现「滑杆动了、导出没动」或「预览偏、导出正」这类最典型的调色 bug，且无法用单点验收抓住。

## 8 里程碑与版本建议

| 阶段 | 内容 | 人日 | 建议版本 | 交付判据 |
|---|---|---:|---|---|
| **B1** | 调色层 M1–M4 + 几何 G1–G4（FR-104 ~ FR-107） | **5.5** | v0.33.0 | §9 锚点 A1–A6 全绿；六页签不破 `design/14` 已定的 `DECK_PARAMS_H = 84` / `DECK_TOTAL_MIN = 140` |
| **B2** | 曲线 / HSL / 分离色调 / 自由角度 / 自由裁切（F1–F7、H1–H4） | **10.5** | v0.34.0 | 与 Android 金标对拍 ≤1/255；真机两档直方图一致；暗部灰阶无可见梯级 |

B1 的 5.5 人日与 Android 侧「调色 2.5–3.5 + 几何 2.5–3.5 = 5–6 人日」对齐。差额来源是一进一出：我们没有 shader 与 JNI 的现成件（+），但有引擎的 `io.geometry` 九键现成件（−）。B2 的 10.5 人日是 Android 版**没有**的部分：曲线 / HSL / 分离色调的触摸 UI、快路径、DI 开关、金标对拍。

## 9 验收锚点（可测量；有一半不构建也能跑）

| 锚点 | 判据 | 怎么测 |
|---|---|---|
| **A1 零调色 = 现状** | 调色参数全中性时，`<logPath>.rgba` 与改动前**逐字节相同** | 固定一张图 + 固定 tier，`cmp` 两份文件 |
| **A2 调色不破预算** | live 档单帧「渲染 + 调色」仍 ≤2800 ms；只重调色的快路径 ≤420 ms | 日志打点（`elapsed_ms` 已有）+ 真机 20 次取中位数 |
| **A3 预览 = 导出** | 同参数下 1600 档与 3400 档导出图直方图前 5 桶相对误差 ≤2%；同档下预览与导出用的 `.rgba` 完全一致 | 脚本导出 PNG 比直方图 |
| **A4 几何恒等 = 现状** | 九个键全默认时，`prepareBorderFrame` 的产物尺寸与今天逐字相同（不额外裁一刀） | `inspectPrepared` 输出对比 |
| **A5 几何与边框的合法域** | `overscan_active = true` 时下发的裁切比例与片门比例差 ≤5%；故意下发错误比例必须看到引擎原文报错 | `geometryParams.test.mjs` + 故意造一次错误 |
| **A6 撤销便宜** | 调色撤销不触发任何引擎调用（日志无 `render` 行，只有一次重调色） | 日志断言 |

## 10 不做的事

- **不改 `engine-ohos/upstream/**`**：两块能力都用应用层现成接口实现，九键几何与 `spk_render` 的输出足够。
- **不做「曝光」滑杆**（§3 第 13 行）：与 `print_exposure` / `exposure_compensation_ev` 三重叠加，用户无法归因。
- **不给 DI 默认调色**（§7.3-2）：线性域套编码域数学是错的，宁可先不做。
- **不改五页签的结构性结论**：第六个页签只是 +1 chip，不重开 `design/14` 已定的参数区高度。
- **不做云端 / 本地预设库**：B2 只做「当前参数的复制粘贴」，预设市场属另一条线。

> 未覆盖：真机观感（曲线在 OLED 暗部的梯级、色相盘在 6.1 寸上的可点性、旋转提交的 2.3 s 等待是否可忍）、浅色主题下的新页签、横屏与分屏布局 —— 本轮无设备，`hdc list targets` 为空，全部留到真机验收。

## 11 v0.59.13 实现差异（2026-11-17）

- §3 表 **#8 黑场/白场** 与 **#12 暗角** 已按本文区间落地：黑/白场 0…50（0 = 中性），暗角强度 −100…100、中点 50（0…100）。默认全中性，老配方经 `parseGrade` 补中性，无迁移。
- 与本文的一处**刻意差异**：`normalise()`（native 中性判据）**不包含 `vignette_mid`**——强度为 0 时中点无作用，与 Android 一致；ArkTS `isNeutralGrade` 为与 `sameGrade` / `sourceDirect.test.mjs` 一致而包含全部十键。代价是「强度 0 时单拖中点」视觉不变但会退出 `source_direct` 并触发一次整条重建，尚未真机量化。
- A3（预览 = 导出）：黑白场折进 3×4096 LUT、暗角在 16→8 之前按归一化坐标逐像素乘，1600/3400 两档同公式；A6（撤销）：调色撤销仍走 `regradeSession` 快路径，未新增引擎调用。
- §3 其余的 4 区色相环与分离色调仍未做（高光/阴影已在 v0.59.16 落地，见 §12；见 `doc/05-开发文档/152-未完成与差距清单.md`）。

## 12 v0.59.16 实现差异：高光 / 阴影（2026-11-17）

- §3 表 **#7 高光/阴影** 按本文权重落地：`toned = l<=kPivot ? 0.5*l/kPivot : 0.5+0.5*(l-kPivot)/(1-kPivot)`；阴影 `w = 0.25*(1-toned)^2`，`c += shadow*w*(1-c)`；高光 `w = 0.45*toned^2`，正向 `c += highlight*w*(1-c)`、负向 `c += highlight*w*c`。区间 −100…100、默认 0；`GRADE_KEYS` 追加在 `vignette_mid` 之后（索引 10/11），老配方由 `parseGrade` 补 0，无迁移。
- **顺序**：本仓插在 3×4096 LUT（gain/对比/亮度/LGG/黑白场/曲线）**之后**、`apply_tone`（亮度/饱和/鲜艳度）**之前**。与 Android `view_adjust.hpp` 的差异在此：Android 是「先 SH、后黑场/白场与曲线」，本仓把黑白场与曲线折进了 LUT，所以 SH 看到的是**过曲线后**的值。原因：① 黑白场/曲线在 0.59.13 已折进 LUT，拆出来会让中性路径多一次逐像素运算、破坏旧包逐字节一致；② SH 要用 `toned` 判亮暗区，LUT 后的编码值正是 §3 定义的判据域。代价：黑白场或曲线非中性时，SH 的作用量与 Android 不完全等值（端点仍单调、方向一致），本轮未做跨实现逐像素对齐。
- **中性判据**：native `normalise()` **包含** `highlights`/`shadows`（与 `vignette_mid` 的刻意排除不同——SH 为 0 时确实无作用），因此 6 数 / 10 数调用与 12 数全零调用走同一条中性短路，逐字节不变。ArkTS `isNeutralGradeBase()` 仍按 12 键（含 `vignette_mid`）判断 `source_direct` 退出，行为与 0.59.13 的十键版一致，只多两支。
- A3（预览 = 导出）：预览与导出走同一 `grade` 数组；A6（撤销）：调色撤销仍走 `regradeSession` 快路径，未新增引擎调用。

## 13 v0.59.17 实现差异：4 区色彩平衡（2026-11-17）

- §3 的 **4 区色调（master / shadows / midtones / highlights × 色相 / 饱和 / 明暗）** 已落地，12 项接在基础 12 支之后（ABI 下标 12…23），`grade_take` 四档：6 / 10 / 12 / 24，旧 6/10/12 数调用逐字节不变。色相 0…360°、饱和 0…100、明暗 −100…100；`cb = cos(hue − 120°·c) × sat/100×0.25`、`cb_lum = lum/100×0.25`，与 Android `view_adjust.hpp:183-195` 同量纲。
- **顺序差异**：本仓是 `LUT → 阴影/高光 → apply_tone → apply_balance → apply_hsl → vignette → quantise`。Android 的平衡在饱和度/鲜艳度之后、曲线/HSL 之前，本仓把曲线折进了 LUT，所以平衡看到的是**过曲线后**的值；但「用 `apply_tone` 之后的 luma 分档」与 Android 一致（Android 在 vibrance 之后重算 luma 前已更新 `l` 吗？本仓显式重算，见 `grade_kernel.h` 主循环）。实现上把 `wm = 1−ws−wh` 代数折叠成常数项（`cb_base/cb_sm/cb_hm`），内层每通道少一次乘法，结果只差 ~1e-16。
- **中性判据的两侧刻意分歧**：native `normalise()` **只把 sat / lum 非 0 计入**——只拖色相时颜色量恒为 0、画面逐字节不变，因此仍走中性短路；ArkTS `isNeutralGrade()` 则把 12 个平衡键全算进去（与 `sameGrade` / `source_direct` 退出同口径），所以「只拖色相」在 App 侧记为改过、在 native 侧判中性。这与 0.59.13 对 `vignette_mid` 的处理是同一类分歧。
- A3（预览 = 导出）：同一 `gradeToArray()` 24 项；A6（撤销）：平衡提交仍走 `regradeSession` 快路径。单区「重置」只清该区 3 键并只提交一次。
- **读数 affordance（v0.59.17 追加，用户反馈「看不出能输入」）**：所有 `PrintSlider` 读数（行模式与非行模式）只加「文字下划线装饰线」（`v0.59.18 起` `.decoration({ type: TextDecorationType.Underline, color: DARK.lineStrong })`）+ `SPACE.xs` 水平内边距，像可填写的下划线；不加底色、不加四边框，单位仍在线外。**旧写法已废弃**：`.border({ width: { bottom: RADIUS.hairline }, … })` 的线横跨整个布局宽度（固定 56vp），短读数的线远长于文字、非行模式还会外溢压到下方内容；改装饰线后线与字形严格等宽、只落在文字下，宽高与热区均不变。**`READOUT_W` 38 → 56（v0.59.18 复验修正）**：38vp 装不下最宽读数（`120°` / `360°` / `+100`），末字符被 `maxLines(1)` 截掉，显示错数值不可接受；44 仍裁 `360°` 的 `°`（真机放大截图实证），实测 **56 才装下** `+100` / `360°`。左侧刻度尺是 `layoutWeight(1)`，相对 44 多 12vp 只轻微压缩刻度，`归零` 在最右端，位置与行高都不动（真机 dumpLayout 前后实测）。另给两处读数加 `.minFontSize(9)` + `.maxFontSize(TYPE.captionSize)` 兜底：极端字体缩放下自动缩字，不再裁字符。高度 18、热区 ≥44×44 与整行高度都不变，手势仍是单击输入、长按归零。中性字 `DARK.textSecondary` `#9BA3A8` 压 `bgBase #0B0B0C` = 7.68:1（`bgSurface` 7.18:1、`bgRaised` 6.71:1），脏态 `accentInk #E8A33D` = 9.12 / 8.53 / 7.97:1；下划线 `lineStrong #3A3A3E` 压三底 = 1.74 / 1.63 / 1.52:1，**低于设计稿装饰线 3:1 门槛**，按用户「克制」口径保留（下划线只做可输入暗示，不承担信息边界）。
