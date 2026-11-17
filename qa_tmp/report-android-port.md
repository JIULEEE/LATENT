# Android 版 SpektraLab 调研（对照 LATENT / 鸿蒙）

调研对象：`SpektraLab-Android-master/`（上游 https://github.com/SAINTTaiYi/SpektraLab-Android，v1.5.0e / versionCode 181）。
只读调研，未修改任何代码。所有路径以 `SpektraLab-Android-master/` 为前缀；我们的路径以 `app/` / `engine-ohos/` 开头。

一句话结论：**它不是功能更多的 App，而是同一引擎上加了一个「视图层（调色）+ 元数据/ICC 写盘 + 真实 RAW + 设备上限探测」**。
这三块正好是鸿蒙版目前的空白，而且第一块（`view_adjust.hpp`，233 行纯 C++ 头文件）可以几乎原样搬过来。
反过来，我们的分块导出、场景宽容度、DI/.cube、胶片卡预览缓存比它强，别被它的实现方式带回头。

---

## §1 仓库结构与技术栈

### 1.1 目录与体量

```
SpektraLab-Android-master/
├── app/src/main/
│   ├── java/app/spektralab/
│   │   ├── MainActivity.java            10008 行  ← 整个 UI + 全部面板 + 导出编排
│   │   ├── engine/SpektraLabEngine.java   529 行  ← C ABI 的 Java 门面（Session 生命周期）
│   │   ├── DeviceProbe.java               310 行  ← Vulkan 上限 / 内存 / canary 探测
│   │   ├── UpdateCheck.java               209 行
│   │   ├── SpkError.java                  159 行  ← [E-xxxx] 错误码表
│   │   ├── DeviceReport.java              125 行
│   │   ├── DebugSink.java                  67 行  ← 上报到自家 dev endpoint（网络）
│   │   └── CrashTrail.java                 55 行  ← 面包屑，下次启动上报上次退出
│   ├── cpp/
│   │   ├── spektralab_jni.cpp            1164 行  ← 参数/渲染/导出/调色接入
│   │   ├── export_metadata.hpp            337 行  ← EXIF 读写 + ICC APP2（header-only，可复用）
│   │   ├── spektralab_raw_jni.cpp         381 行  ← LibRaw 桥
│   │   ├── view_adjust.hpp                233 行  ← 调色层（纯 C++，无 Android 依赖）
│   │   └── (engine 头/include、libjpeg、zlib、lcms2、LibRaw)
│   ├── res/            仅 2 个 drawable + mipmap + colors/themes：**没有任何 layout XML**
│   └── AndroidManifest.xml   单 Activity、minSdk 24 / targetSdk 36、largeHeap、image/* VIEW
├── app/build/          手写构建链：build-engine.sh / build-native.sh / build-libs*.sh /
│                       gen-stock-catalog.py / libraw-he-sniff.patch / sources.txt
├── patches/engine-android.patch   4140 行 / 25 个文件（引擎侧改动全量）
├── docs/tiling.md      分块与流式渲染设计 + 全部实测数字
├── docs/known-issues.md
├── build-apk.sh        aapt package + 手写 dex + apksigner（**没有 Gradle**）
├── update.json         自建更新通道 update.workshop.skin
├── LICENSE (GPL-3.0) / LICENSE-SPEKTRAFILM.txt (CC BY-SA 4.0，profiles/LUT)
```

对照我们：`app/`（ArkTS 22.5k 行 / 322 文件，30 页）、`engine-ohos/hap/entry/src/main/cpp`（NAPI）、`engine-ohos/upstream/engine`（上游 C++ 移植）。我们是「ArkTS UI + NAPI 门面」，它是「Java UI + JNI 门面」，门面层职责几乎一一对应。

### 1.2 技术栈要点

| 项 | Android | 我们 | 备注 |
|---|---|---|---|
| UI 框架 | 纯 Java View，零 XML、零 AndroidX/AppCompat | ArkUI 声明式 | 只借鉴信息架构，不借鉴代码 |
| GPU | 引擎自渲染到 VkImage → `read_pixels`（RGBA8）→ Java `int[]`/`Bitmap` | 引擎 `spk_render` → `logPath + ".rgba"` 中间文件 → PixelMap | **它没有中间文件**（见 §5 #8） |
| 引擎版本 | upstream `vulkan-engine-1.3.4` @ `445e314` + 4140 行 patch | 更新的 upstream 快照 | 两个分支已分叉，能力互补 |
| RAW | LibRaw（LGPL-2.1，静态打进 `libraw.so`） | 16bit TIFF 自研 + DNG 走 Image Kit 预览 | FR-20b 未做 |
| JPEG | 自带 libjpeg-turbo，4:4:4，同一次写盘注入 APP1 EXIF + APP2 ICC | OHOS ImagePacker（无子采样控制） | 见 §3.2 / §5 #2 |
| 元数据 | 自写 EXIF 解析/写入（`export_metadata.hpp`） | 无 EXIF 写入，只有 ICC 注入 | 缺 |
| 构建 | Termux + aapt/d8/apksigner 手写脚本；arm64 only | Hvigor | 不借鉴 |
| 测试 | **仓库内无测试**；`export_metadata.hpp` 注释提到 host 侧 `jpeg_meta_test`，未随仓库提供（未核实） | 有单测 + 真机脚本 | 我们更强 |
| 资源 | `assets/resources/{profiles,print_luts}/*.json`，由 `gen-stock-catalog.py` 生成目录；**assets 不入库（~30 MB）** | `rawfile/spk/profiles/*.json` + 手写 `model/materials.ets` | 见 §5 #12 |

### 1.3 引擎侧分叉（关键事实）

- 它的头文件有、我们没有：`spk_suspend_session` / `spk_resume_session`、`spk_trim_pool`、`spk_probe_canary`、`spk_max_plane_bytes`、`spk_device_profile`、`spk_error_code`、`spk_export_source`（"the frame before the film"，取出冲洗前的画面，用于 before/after）。
- 我们头文件有、它没有：`spk_contrast_mask_field`（FR-16）、`spk_scene_latitude`（FR-14）、`spk_export_di`（M5）、`spk_render_digital_intermediate`、`spk_output_transform`（色彩空间四档）。
- 我们参数表里**已经有了但 UI 从未暴露**：`lens_blur_um`、`scanner_lens_blur`、`scanner_white_correction`、`scanner_black_correction`、`extended_dynamic_range`、`density_curve_gamma`、`glare_amount`、`halation_scatter_amount`、`antihalation_removed`、`exposure_compensation_ev`、`auto_exposure`、`dir_couplers_amount`、`film_format_mm`、`geometry_{crop_*,rotation_deg,quarter_turns,flip_h,flip_v}`。
  证据：`engine-ohos/upstream/engine/src/core/params.cpp:61-68`（geometry 五键、SHOOT 层、live）与同文件 kFields 全表；对照 `app/entry/src/main/ets/model/{types,printParams,shootParams,frameParams}.ets` 的下发集合。
- 我们完全没有 `pipeline/view_process.cpp`（它的调色阶段），所以「视图层」在鸿蒙侧不存在——这正是 §3.1 要搬的东西。

---

## §2 功能差异表（四段）

图例：✅有 ／ ◐部分 ／ ❌无 ／ ?未核实

### 2.1 相机 / 导入

| 能力 | 我们 | 它 | 证据 |
|---|---|---|---|
| 相册导入 | ✅ | ✅ `ACTION_PICK_IMAGES` | `MainActivity.java:7432` |
| 文件导入 / RAW 文件导入（长按分入口） | ◐（单入口） | ✅ 分「相册」「文件(RAW)」「按原始尺寸」 | `MainActivity.java:6550 showImportMenu`、README 1.2.3 |
| **按原始尺寸导入**（绕过像素上限） | ❌ | ✅ | `MainActivity.java:7857 IMPORT_LONG_EDGE`、`:7956 maxImportPixels` |
| **导入前成本预告**（"这帧要 2.7 GB / 32 s"） | ❌ | ✅ | `MainActivity.java:7062 showImportBudgetDialog`、`:7093 showRawBudgetDialog` |
| **超限自动降采样 + 75% 重试一次** | ❌（硬上限 12/24 MP 直接拒） | ✅ | `:9204 offerSmallerImport`、`:7122 importScale` |
| **设备上限探测**（binding / heap / dispatch 三档 + canary） | ❌ | ✅ | `DeviceProbe.java:37-63` |
| RAW 深度 | ◐ 16bit TIFF + DNG 预览 | ✅ LibRaw 全解码（RW2 实测） | `spektralab_raw_jni.cpp` |
| **half_size 降采样解码**（省 3/4 峰值内存） | ❌ | ✅ | `patches/engine-android.patch:903-955` |
| 白平衡（Kelvin/Tint，RAW 重解码） | ❌ | ✅ 7 个预设 + 自定义 + 重解码 | `:3597 redecodeWithWhiteBalance`、`WB_KELVIN` |
| 多帧并列（相纸条 + 帧 chip） | ❌（单帧 + 项目） | ✅ `rememberFrame/removeFrame/reopenFrame` | `:2292-2433` |
| 会话自动恢复（配方 + 缩略图） | ◐（项目存储） | ✅ SharedPreferences 存整个 Look | `:938 saveSessionState`、`:967 restoreSessionState` |

### 2.2 编辑

| 能力 | 我们 | 它 | 证据 |
|---|---|---|---|
| 胶片/相纸/印相（曝光、滤色片、预闪） | ✅（27/7） | ✅（25/9） | 资源目录不同 |
| 颗粒 / 光晕强度 | ✅ | ✅ | — |
| **眩光（glare_amount）** | ❌ 未暴露 | ✅ | 引擎键已有 |
| **镜头虚化 / 扫描仪虚化 / 白点黑点校正** | ❌ 未暴露 | ✅ 22 个旋钮 | `:3808 buildOpticsPanel` |
| **扩展动态范围 EDR** | ❌ 未暴露 | ✅ 开关 | — |
| **相机滤镜 Wratten 8 档 + 无** | ◐ 只有样张矩阵 | ✅ 面板可选 | `FILTER_IDS` |
| 画幅/片门 9-10 档 | ✅（10） | ✅（9） | — |
| 边框/齿孔/片基/日期背印 | ✅（更全） | ✅ | 我们反而更全 |
| **视图调色：曝光/对比/高光/阴影/黑白场/亮度/饱和/自然饱和/暗角** | ❌ | ✅ 22 参数 | `view_adjust.hpp:18` |
| **四区色彩平衡（阴影/中间/高光 × 色相环）** | ❌ | ✅ | `:3300 ColorWheel`、`view_adjust.hpp` `cb[4][3]` |
| **5 通道曲线（RGB/亮度/R/G/B，8 点）** | ❌ | ✅ | `:3708 CurveView`、`:3661 pushViewCurves` |
| 裁剪 / 旋转 / 翻转 | ◐ 仅解码期裁 | ✅ 非破坏，进引擎 geometry | `:4593 CropOverlay`、Look `geometry*` |
| 直方图 | ✅ RGB 叠加 | ✅ RGB 三通道分别画 | `:2962 HistogramView`、`:3012 drawChannel` |
| 对比视图（分割 + 按住看原片） | ✅ | ✅ 分割线可拖动 + pinch | `:6696 CompareView`、`:6893 drawDivider` |
| 撤销 | ✅ 两级（即时/重建 2.3 s） | ✅ 400 步 JSON 快照 | `:8785-8852`、`UNDO_LIMIT=400` |
| 直方图/示波器之外的诊断 | ✅ 渲染日志 | ◐ 黑边探针 + 导出对比度自检 | `:6496 blackBands`、`:1631 inspectExportedFile` |
| 数值输入 / 双击复位 | ✅ | ✅ | `:3492 editNumber` |

### 2.3 导出

| 能力 | 我们 | 它 | 证据 |
|---|---|---|---|
| 三档分辨率 | ✅ | ✅ 2048 / 3400 / full | `SpektraLabEngine` tiers |
| **EXIF 写盘**（Make/Model/DateTimeOriginal/快门/光圈/ISO/焦距 + Software + ColorSpace + 像素尺寸） | ❌ | ✅ 直接写进 JPEG | `export_metadata.hpp:221/282` |
| ICC APP2 | ✅（仅 sRGB） | ✅ | `:190 write_icc_marker` |
| **JPEG 4:4:4** | ❌ 无控制（ImagePacker 默认很可能是 4:2:0） | ✅ 显式 4:4:4，实测体积 ×1.6 | `spektralab_jni.cpp:836-870` |
| 16bit TIFF | ✅ | ✅ | `nativeExportTiff` |
| **线性 16bit DNG** | ❌ | ✅ | `nativeExportDng`（engine `write_dng`） |
| DI 16bit TIFF + .cube | ✅ | ❌（打包时直接删掉 7.4 MB 的 DI LUT） | `build-apk.sh` |
| 不经中间文件编码 | ❌（写 `.rgba` 再读） | ✅ 引擎 buffer → libjpeg 逐行 | `spektralab_jni.cpp:961` |
| **导出产物自检**（X/Y 对比度比、尺寸、体积） | ❌ | ✅ | `:1631` |
| 导出中断恢复 | ❌ | ❌（只有 `.prog` 面包屑供下次启动上报） | `prog_line` / `:9234` |
| 相册写入 | ✅ photoAccessHelper | ✅ MediaStore `IS_PENDING` 事务 | `:9785-9819` |
| 分享 | ✅ | ✅（TIFF 走 `ACTION_SEND image/tiff`，因为相册不索引 TIFF） | `:6581/6590` |
| 批量导出 | ❌ | ❌（引擎 ready，未接线） | `docs/known-issues.md` |
| 水印 | ❌ | ❌（未见任何实现，?未核实） | — |
| 预设保存/分享 | ❌ | ❌（只有"每张照片一个 Look"+ 会话恢复，无预设库） | `:722 lookToJson` |

### 2.4 管理

| 能力 | 我们 | 它 | 证据 |
|---|---|---|---|
| 项目管理 / 作品库 | ✅（projectStore） | ❌ 只有会话恢复 | `:938` |
| 材料市场 | ✅ | ❌ | — |
| 胶片卡实时预览 | ✅（可见区懒加载 + 三档缓存） | ✅（后台单线程全量预取 800 长边） | `:5983 startPrefetch` |
| 更新检查 | ✅（应用市场） | ✅ 自建 update.json，3 s 延迟 / 6 h 节流 / 每版本提醒一次 | `UpdateCheck.java` |
| 崩溃面包屑 / 上次退出上报 | ✅（诊断页） | ✅ `CrashTrail` + `ApplicationExitInfo` | `:1493/:1678` |
| 云同步 | ❌ | ❌ | — |
| 智能蒙版（人脸/天空） | ❌ | ❌ | 两家都没有 |

**结论**：真正的差距集中在三处——①视图调色层（22 参数 + 4 区平衡 + 5 曲线）②导出元数据与 JPEG 子采样 ③RAW 与设备上限治理。
「批量/水印/预设/云」它也没有，别把这些算作竞品优势。

---

## §3 五个值得抄的实现

### 3.1 视图调色层：`view_adjust.hpp`（233 行，纯 C++，零依赖）

位置：`SpektraLab-Android-master/app/src/main/cpp/view_adjust.hpp:18-233`（结构与公式）、`app/src/main/cpp/spektralab_jni.cpp:599-700`（预览接入）、`:428`（导出入）、`:363/:404`（参数入口）。

做法（可直接搬）：
- 它**不是**引擎阶段，而是把引擎吐出的 RGBA16 在 App 侧再过一遍；注释写明是 `spk_view_grade_body.glsl` 的逐字移植（同样常量、同样顺序、同样 clamp）。理由：引擎那条链一改就要重跑 8 s，而调色必须跟手。
- `struct ViewAdjust`：温度/色调(-100..100)、曝光(stops)、对比、亮度、饱和、自然饱和、高光、阴影、黑场/白场(0..50)、暗角(-100..100)+暗角中点、`cb[4][3]` 四区色相环（预计算成 `cos(h-2πc/3)*sat*0.25`）、`cb_lum[4]`、`curve[5][256]`；`normalise()` 里 `enabled = tone||balance||curves`，中性时整趟跳过、逐位相等。
- 关键常量/公式：`kPivot=0.3857`；对比 `(c-pivot)*(1+k*1.2)+pivot`；亮度 `pow(c, 1/(1+b*0.8))`；阴影权重 `0.25*(1-toned)^2`、高光 `0.45*toned^2`；黑场白场各只动一端 `d=max(1-black,0.05)`（注释记录：除以 `1-black-white` 会把两端一起动，"读起来像第二个亮度滑杆"）；自然饱和按 `1-chroma` 向灰拉；曲线用 Fritsch-Carlson 单调三次插值（与引擎一致），顺序 = 亮度(比值) → RGB → 单通道；暗角是归一化半径上 `vignette_mid/100*1.2 → 1.5` 的 smoothstep。
- 接入点极省：预览在 16→8 的逐行转换里顺手做（`spektralab_jni.cpp:599` 的 `copyArgbRange`），导出在编码前对 `result.rgba16` 原地做一次（`:428 grade_result`）。**没有额外一趟全图循环、没有额外 buffer。**
- 实现坑（都写进了注释）：色相环用余弦预计算而不是运行时 HSV；`white_point` 必须钳到 ≥0.05；曲线 <2 点用恒等表而不是跳过（否则上一次的表会残留）。

移植到我们这边：
1. 拷 `view_adjust.hpp`（本来就不含任何 Android/JNI 头）。
2. 参数入口 → NAPI `setViewAdjust(token, double[25])` / `setViewCurves(double[40])`，挂在 session 上（我们的 token 机制比它的进程级 `g_adjust` 更干净）。
3. 应用点二选一：(a) 在 `app/entry/src/main/cpp/napi_init.cpp:1005 write_rgba8()` 的逐行 16→8 里应用（最小改动，与它同构）；(b) 日后做零拷贝路径时，在 RGBA16 → PixelMap 转换处应用。
4. UI：一页 8 个滑杆 + 4 个色相盘 + 曲线画布（我们已有 Slider 与 Canvas 用法先例）。
5. 估算 **2.5–3.5 人日**；卡点在色相盘交互（它把"盘面调色相"与"外圈手柄调饱和"拆开，因为一次拖动同时改两者"读起来像坏了"）与曲线触摸吸附。

### 3.2 导出元数据与 JPEG 编码：`export_metadata.hpp` + `write_jpeg_file`

位置：`app/src/main/cpp/export_metadata.hpp:25-337`；`app/src/main/cpp/spektralab_jni.cpp:836-905`（写盘）、`:924-960`（收源 EXIF）。

做法：
- **EXIF 自己读写，不用平台接口**。Android 的 `ExifInterface` 在 7 个字段里只回了 1 个，于是它写了 APP1 解析器（`read_jpeg_source_exif`，`export_metadata.hpp:91`，兼容两种字节序、越界保护）。踩到的坑值得记：**内联 SHORT 取前两字节时要按字节序 `raw & 0xFFFF` 或 `raw >> 16`，否则大端机器上 ISO 64 读成 0**。
- 写：`build_exif_app1()`（`:221`）手写小端 TIFF：IFD0 = Orientation 1 / Software / DateTime / ExifIFD 指针；Exif = ExifVersion "0232"、**ColorSpace=1(sRGB)**、PixelXDimension/YDimension；带源信息的重载（`:282`）追加 Make/Model/DateTimeOriginal/ExposureTime/FNumber/ISO/FocalLength，**条目必须按 tag 排序**（规范要求），有理数分母 1e6。明确不复制 GPS/序列号/机主/缩略图/厂商注记——**allow-list 而非全量拷贝**。
- 写盘顺序（一次 pass）：`jpeg_start_compress` → APP1 EXIF → APP2 ICC（`write_icc_marker`）→ 逐 scanline 16→8 `(v*255 + 32767)/65535`。注释给的理由："让 Java 事后重开文件用 ExifInterface 写属性，要从另一个进程边界重写 10 MB，而且段序、色彩档什么都由不得你。元数据属于知道自己在写什么的那个编码器。"
- **4:4:4**：`comp_info[c].h_samp_factor = v_samp_factor = 1`（`:855-867`），注释："libjpeg 默认 4:2:0，扔掉四分之三的色度分辨率——那正好是颗粒、染料云、光晕边缘住的地方。16.5 MP q95 默认 3.3 MB，4:4:4 约 3 倍，纹理还在。"

移植建议：`export_metadata.hpp` header-only 且不依赖 Android（只用 libjpeg 类型），可整份复用；难点在**编码器**：鸿蒙 `ImagePacker` 不给你选子采样。
- 最小验证（0.5 人日）：导高频色度靶（红/青细条纹），读 JPEG 的 SOF0 采样因子确认是否 2×2 —— **这是当前最可能被忽略的画质缺陷**（我们全仓 grep `4:2:0|4:4:4|subsampl` 零命中）。
- 若确认 4:2:0：接 libjpeg-turbo（OHOS 交叉编译，约 5–8 人日，含 EXIF/ICC 段与逐行转换、目标路径直写）；或先把 `quality` 打到 100 实测是否变 4:4:4（**未核实**）。

### 3.3 RAW 桥：`spektralab_raw_jni.cpp`（LibRaw，381 行）

位置：`app/src/main/cpp/spektralab_raw_jni.cpp`（全文）；引擎侧 `patches/engine-android.patch:903-955`（`decode_raw_compatible` + `half_size`）。

四个值得抄的点：
1. **按 session 存元数据**，不用进程级全局：`static std::mutex g_raw_info_mutex; static std::unordered_map<jlong, RawSessionInfo> g_raw_info;`，`RawSessionInfo{width,height,source_width,source_height,raw_flip,SourceExif,camera_from_xyz[9]}`。注释记录真实 bug：共享全局曾让"另开一张 RAW 改变了已有 session 报告的尺寸"，表现为偶发旋转/尺寸错乱。
2. **两个上限一起用**：`maxPixels`（面积）与 `maxLongEdge`（长边），超出则 **box-average** 重采样（`sum/n`），理由："一个平面 12 B/px，同样长边下 3:4 的帧比 3:2 多一半像素"。
3. **先读头再解码**：`nativeRawDimensions(path)` 只 `LibRaw probe; probe.open_file()` 读 `imgdata.sizes`，"几毫秒 vs 50 MP 解码 600 MB float"，让导入面板先报价。
4. **`half_size` 提前于 `unpack()`**：`sensor_pixels > 4*max_pixels` 时设 `params.half_size = 1`，"减半是精确的，峰值内存变成四分之一（50 MP DNG 604 MB → 151 MB）"，并在 `decoder_name` 追加 `" (half-size)"` 让 UI 能说出来。
5. 附带：`nativeRawMulForKelvin()` 用 `camera_from_xyz` 把 CIE 黑体/日光轨迹换成 per-sensor 通道增益（<4000 K 用 Planckian、以上用 daylight locus），tint 用 `mul[1] *= pow(2,-tint/300)`，超出色域（响应 ≤0）返回 null 回落"拍摄时白平衡"。这套矩阵只有 LibRaw 提供。

对我们的意义：FR-20b 的决定依据可以更清楚——
- LibRaw 是 **LGPL-2.1**：鸿蒙侧必须**动态链接可替换**（`libraw.so` 进 hap 的 libs），这点与它静态打包不同，是硬约束。
- 它是**唯一**能同时给 demosaic + 相机矩阵 + 白平衡增益 + 拍摄 EXIF 的路径；我们现在的 16bit TIFF 解码器读不到这些。
- 成本最高的一项（15–25 人日，见 §5 #9）。

### 3.4 设备上限治理：三档 ceiling + canary + 导入预算

位置：`DeviceProbe.java:37-63`（常量与实测）、`MainActivity.java:7861 ensureEngine()`（env 顺序）、`:7956/:7984 maxImportPixels`、`:7062/:7093`（预算弹窗）、`:9204 offerSmallerImport`、`:7122 importScale`。

做法：
- 三个上限分开算：**dispatch 上限**（`65535 × 256 = 16,776,960`，1.2.3 已用分块修掉，注释明确"这个数字只作为内存策略保留"）、**单缓冲 range**（`maxStorageBufferRange`，128 MiB ≈ 11 MP）、**内存**（`availMem / 76 B/px`）。取 min，且**绝不回落到 binding 上限**。
- `valid` 标志是重点：解析失败曾与"设备无单缓冲上限"都表现为 `maxStorageBufferRange = 0`，于是 14.8 MP 导入通过、渲染死在 `spk_sep_fir_acc: buffer argument 0 needs 168.9 MiB, this device allows 128.0 MiB`，界面上却写着 `? · 无单缓冲上限`。
- canary：`CANARY_NEED_BYTES = 42 MP × 12 = 504 MB`，`spk_probe_canary(need)` 真分配一块越过"上报上限"的 buffer 并写探针，学习驱动到底执不执行 `maxStorageBufferRange`；返回 `reported_range/cap/probe_ok/effective_range/skipped/tiers`。
- **env 必须在 create 之前设置**（有注释）：`SPK_BAND_ROWS=512`（"分块胶片链默认开；16.7 MP 峰值 1354.5→1163.8 MiB，13088→12378 ms，逐位相同 hash 6a19bb88851e5304"）、`SPK_SCRATCH_DIR=cacheDir`（"app 进程里 tmpfile() 没有可写家目录，不设这个每次 suspend 都被拒"）、`SPEKTRAFILM_STORAGE_LIMIT`（调试模拟 128 MiB）。
- 超限交互：不是硬拒，而是"缩到 75% 重试一次 / 按原始尺寸硬来"，因为"一圈弹窗比报错更糟"（`:9204`）；片门画布按实测 **1.6 倍**放大预算（`:7984`）。
- 顺带：`suspend()/resume()` 把常驻平面落到 scratch 文件，让"预览 + 导出"不同时持有两帧（`SpektraLabEngine.java:264-278`、`spektralab_jni.cpp:115`）。

对我们的意义：我们硬编码 `12 MP / 24 MP / 边框 12 MP`（`app/entry/src/main/ets/services/imageService.ets:57-88`），而引擎已能分块导出 45 MP —— **导入上限比导出上限还低**，收益直接。
成本 **2.5–3.5 人日**；卡点：`spk_probe_canary` / `spk_device_profile` / `spk_suspend_session` 只在**它的**引擎分支里，我们的快照没有 → 要么 cherry-pick（patch 里能定位），要么先只做"读 `spk_capabilities` + 内存预算 + 预算弹窗"（0.5–1 人日拿到 80% 收益）。

### 3.5 持久化与自检：Look JSON / 撤销 / 导出与渲染完整性探针

位置：`MainActivity.java:622-720`（Look）、`:722 lookToJson` / `:818 lookFromJson`、`:938 saveSessionState` / `:967 restoreSessionState`、`:8785-8852`（撤销）、`:1631 inspectExportedFile`、`:6496 blackBands`、`SpektraLabEngine.java:224-330`。

做法：
- **配方就是全部状态**：`Look` 有 80+ 字段，短键全量序列化；会话存 `[{uri,raw,name,look}] + current + collapsed`，**不存像素**（"一张解出来的 RAW 是 12 B/px；进程被回收后别的都没了，只有配方还在"）。缩略图单独 PNG 缓存 `cacheDir/thumb_<hash>.png`。
- 撤销 = 存**编辑后**状态的 JSON 快照，`ArrayDeque` 上限 400、600 ms 防抖、与上一条相同则去重；新照片 `resetUndo()`；**渲染失败 `cancelUndo()`**（"绝不让撤销重放一个错误"）。
- 参数下发拆两半：`applyParams()` 只发滑杆（便宜），`applyParams(stock,paper,longEdge)` 是"即将绘制"那半且**每次都带 `film_stock`**——因为引擎是"看到键就重建管线"而不是"看值变没变"（`:8729/:8758/:8771` 注释写明）。这是很贵的教训：滑杆里混进 `film_stock` 会让每次拖动都重建，"滑杆感觉像死的"。
- 导出自检：`inspectExportedFile()` 解码输出（`inSampleSize=2`），算水平相邻与垂直相邻的平均绝对差，比值落在 0.35..3.0 之外就报 `"X/Y contrast %.2f (X %.1f, Y %.1f) at %dx%d"`——"一张照片两个方向都有（比值接近 1），单向拉伸的图没有"。成本极低，适合每次导出都跑，也是"图偶尔花一次、再也复现不了"报告唯一留下的证据。
- `blackBands()`：统计上下完全黑（≤0x060606）的行数，作为"两条黑边"渲染完整性探针。
- 三件套：`[E-xxxx]` 错误码（`SpkError.java`）+ 面包屑（`CrashTrail.java`）+ 导出 `.prog` 侧车（`prog_line(...)`，`MainActivity.java:9234 uploadStaleExportProgress` 下次启动捡起），让用户报告能落到具体阶段。

对我们的意义：撤销我们已有两级（即时 / 重建 2.3 s），不必学 400 步 JSON；真正值得抄的是 **`inspectExportedFile` / `blackBands` 这类零成本自检**，以及"delta 的键集合要按引擎的重建语义分组"这条教训（我们 `EditorVM` 的 80 ms 合并 delta 已接近，但需核对是否会把 `film_stock` 混进滑杆批次）。成本 **0.5–1 人日**。

---

## §4 明确不要抄的

| 项 | 原因 |
|---|---|
| 纯 Java View + 零 XML 的 UI 构建方式（`MainActivity.java` 一万行） | ArkUI 声明式已经更好；这是它为"无 AndroidX"付出的代价 |
| Termux + aapt/d8/apksigner 手写构建链（`build-apk.sh`） | 与 hvigor 无关；价值只在"能离线打 APK" |
| AndroidX / AppCompat / Material | 鸿蒙不需要，且会带进 Jetpack 依赖 |
| **RenderScript** | 它**没有用**（全仓无命中）。我们的并行计算已在 Vulkan 引擎里，不要为"小滤镜"引入任何额外 GPU 后端 |
| `android.media.ExifInterface` / `ImageDecoder` / `Bitmap` / `MediaStore` / `ACTION_SEND` / `FileProvider` | 平台 API；对应我们有 Image Kit（`getImageProperty`、`createImageSource`）、`photoAccessHelper`、`shareService` |
| `DebugSink` 上传到 `*.workshop.skin` 自家 endpoint | 网络上报，隐私与合规成本高；我们的诊断页写本地文件即可 |
| `libjpeg_8.so` / `libz_1.so` 改名 + DT_NEEDED 等长改写（`build-libs.sh`） | APK 安装器只解压 `lib/` 下 `.so` 的畸形约束；但"用自带 jpeg 而非平台编码器"这个**决定**可以借（§5 #2） |
| `assets/` 不入库的打包方式 | 我们不缺资源；但"目录由资源生成"可借（§5 #12） |
| 它的 25 支胶片 / 9 支相纸清单 | 我们 27/7，且 `model/materials.ets:5-18` 已逐个核对 profile 名与派生关系；盲目对齐会引入未验证 profile。差的 2 支相纸**未核实**（assets 不入库） |
| 把 `spk_export_di` 的 LUT 从包里删掉（`build-apk.sh` 删 `assets/resources/DI/`） | 它删是因为"JNI 从不调用 `spk_export_di`"；我们正靠 DI/.cube 做卖点（M5） |
| 60 fps 预览 / 实时全分辨率 | 它也没有（2048 长边约 1 s + 防抖），别被"实时"这个词带偏 |

**许可证结论**：App 是 **GPL-3.0**（与 GPL-3.0-or-later 兼容）；profiles/LUT 是 **CC BY-SA 4.0**（与我们同源、已合规；注意"改动记 CHANGELOG.txt、不得改 LICENSE 原件"）；**无 AGPL、无商业字体**（仓库内无 ttf/otf，全用系统字体）。唯一额外约束是 **LibRaw LGPL-2.1 必须动态链接可替换**。

---

## §5 借鉴清单（按性价比排序）

成本 = 人日粗估（含 UI + 联调 + 单测）；卡点 = 最可能卡住的地方。

| # | 是什么 | 我们缺不缺 | 成本 | 卡点 | 优先级 |
|---|---|---|---|---|---|
| 1 | **导出 EXIF 写入**（Make/Model/DateTimeOriginal/快门/光圈/ISO/焦距 + Software + ColorSpace + 像素尺寸），allow-list 不做全量拷贝；EXIF 与 ICC 同一 pass 写 | ❌ 完全没有 | 1.0–1.5 | 源 EXIF 读取：JPEG 用 `export_metadata.hpp` 的 APP1 解析器即可，DNG/TIFF 源要另写（我们已有 TIFF 解析基础）；`ImagePacker` 是否允许插自定义段需实测，否则落到 #2 | **P0** |
| 2 | **验证 JPEG 色度子采样**，确认后改 4:4:4 | ❌ 从未考虑 | 0.5（验证）/ 5–8（接 libjpeg） | 验证：导高频色度靶读 SOF0。改造：OHOS 交叉编译 libjpeg-turbo、逐行 16→8、目标路径直写 | **P0**（验证）/ P1（改造） |
| 3 | **把已有引擎参数接出 UI**：`glare_amount`、`lens_blur_um`、`scanner_lens_blur`、`scanner_white/black_correction`、`extended_dynamic_range`、`density_curve_gamma`、`exposure_compensation_ev`、`auto_exposure`、`halation_scatter_amount`、`antihalation_removed` | ❌ 引擎有、UI 无 | 1.5–2.0（10 个旋钮 + 分组） | 每个键要确认是否触发负片重建（`invalidated` 层），否则滑杆"像死的"（§3.5 教训）；虚化类属 SHOOT 层，重建 2.3 s，需"松手才重建" | **P0**（零引擎成本，性价比最高） |
| 4 | **视图调色层**（22 参数 + 4 区色相 + 5 曲线，`view_adjust.hpp` 原样搬） | ❌ 引擎里也没有这一层 | 2.5–3.5 | 色相盘交互、曲线触摸；性能上必须挂在 16→8 转换里逐行做，不能另起一趟全图 | **P0 / P1** |
| 5 | **导入上限改设备探测 + 预算弹窗 + 75% 重试** | ◐ 硬编码 12/24 MP | 0.5–1.0（只读 `spk_capabilities` + 内存）/ 2.5–3.5（含 canary、suspend） | `spk_probe_canary`/`spk_device_profile`/`spk_suspend_session` 在我们的引擎快照里不存在 → 先做降级版；真机验证 40 MP+ 是否 `VK_ERROR_DEVICE_LOST` | **P0**（降级版）/ P1（完整版） |
| 6 | **导出/渲染零成本自检**：X/Y 相邻差比值、黑边行数、`.prog` 侧车 | ❌ | 0.5–1.0 | 无。`exportService.ets` 已有 PixelMap，直接算 | **P1**（顺带给"导出异常"留现场证据，可替代一半"导出中断恢复"） |
| 7 | **非破坏几何**（裁剪/旋转/翻转走引擎 `geometry_*`，进撤销与配方） | ◐ 现在解码期裁，改了要重开 session | 2.5–3.5 | 引擎里 geometry 属 SHOOT 层 → 拖裁剪框会触发负片重建，必须"松手提交"；`cropMath.ets` 改成"只算 UI 矩形，提交时下发 4 个 0..1 比值" | **P1** |
| 8 | **导出不经中间 `.rgba` 文件**（引擎 buffer 直写编码/直出 PixelMap） | ❌ 24 MP 多 96 MB 写 + 96 MB 读 | 2.0–4.0 | NAPI 需把 `spk_result.rgba16` 交给编码器或 `OH_PixelmapNative`；引擎侧要"不落盘"的 render 变体（`napi_init.cpp:1005` 集中在一处，改动面可控） | P1 |
| 9 | **RAW（LibRaw）**：头探测、双上限 box 降采样、`half_size`、per-session 元数据、Kelvin→相机增益矩阵 | ❌（FR-20b 未定） | 15–25 | LGPL-2.1 必须动态链接可替换；OHOS 交叉编译；50 MP 峰值内存；`half_size` 要改上游 `raw_decoder`（它的 `decode_raw_compatible` 签名与我们快照不同 → 合并 patch） | **P1**（若 RAW 是 v1 卖点则 P0） |
| 10 | **DNG 导出**（线性 16bit） | ❌（有 TIFF16 + DI） | 3–5 | `write_dng` 在它的引擎分支里；我们快照有 `spk_export_di` 但无 DNG writer | P2 |
| 11 | **"按原始尺寸导入"入口**（"我知道风险"） | ❌ | 0.5（依赖 #5） | 无 | P2 |
| 12 | **材料目录由资源生成**（`gen-stock-catalog.py` → JSON），UI 只读生成物 | ❌ 手写 `materials.ets` | 0.5 | 需要构建期脚本（hvigor task），否则退化成"生成后提交"，收益打折 | P2 |
| 13 | **会话自动恢复**（配方 JSON + 缩略图缓存） | ◐ 有 projectStore，未见"上次未保存编辑"恢复 | 1.0–2.0 | 与项目模型的关系要先定；**我们是否已有等效实现未核实** | P2 |
| 14 | 400 步 JSON 撤销 | ✅ 已有两级撤销 | — | 不抄：我们的"即时/重建"两级更贴合 2.3 s 的引擎成本 | 不做 |
| 15 | 批量导出 / 水印 / 预设分享 / 云同步 | ❌ | — | **它也没有**，无可借鉴实现 | 不做（无证据） |
| 16 | `DebugSink` 网络上报 / `update.json` 自建通道 | ❌ | — | 隐私与合规；我们走应用市场 | 不做 |

### 建议落地顺序（两条并行）

- **Sprint A（画质与元数据，约 4 人日）**：#1 EXIF → #2 子采样验证 → #6 自检。三件都改 `exportService.ets` / `napi_init.cpp` 同一处，用户立刻能看见（照片在系统图库第一次有拍摄信息、颗粒不再被糊掉）。
- **Sprint B（编辑力，约 5–6 人日）**：#3 接出已有参数 → #4 调色层 → #7 几何。做完之后编辑器从"选胶片 + 8 个滑杆"变成可交付的调色工具，而引擎改动为零。
- #5 可与 A/B 并行，先做 0.5 人日降级版把 24 MP 上限放到内存允许值。

---

## 摘要

1. Android 版 = 同一 Vulkan 引擎（1.3.4 + 4140 行 patch）+ 纯 Java 单 Activity（10008 行）+ 4 个 C++ 文件；无 Gradle、无 XML、无 AndroidX、无 RenderScript。
2. 它比我们多的**只有三块**：应用侧调色层 `view_adjust.hpp`（233 行）、导出元数据/ICC 写入 `export_metadata.hpp`（337 行）、真实 RAW（LibRaw 桥 381 行），外加设备上限治理（`DeviceProbe.java`）。
3. 批量 / 水印 / 预设分享 / 云同步 / 智能蒙版 / 60fps —— **它一个都没有**，别当竞品优势。
4. 我们比它强的：分块导出 45 MP、场景宽容度、局部对比、DI 16bit + .cube、色彩空间四档、胶片卡预览三档缓存、项目库、材料市场。
5. `view_adjust.hpp` 可直接拷：22 参数 + 4 区色相环 + 5 条 8 点曲线，挂在 16→8 转换里逐行做，零额外内存。
6. 它"调色不进引擎"是刻意选择：引擎一改要重跑 8 s，滑杆必须跟手。
7. EXIF 是**自己写**的（平台 ExifInterface 7 个字段只回 1 个）：allow-list 拷贝、条目按 tag 排序、ColorSpace 标 sRGB、几何已烘进像素所以 Orientation 恒 1。
8. **JPEG 显式 4:4:4**，注释直指"4:2:0 扔掉四分之三色度分辨率，正好是颗粒和染料云住的地方"；我们全仓 grep 子采样零命中 → 最可能被忽略的画质缺陷，先花 0.5 人日验证。
9. RAW 四个可抄点：per-session 元数据 map（全局曾导致尺寸/旋转错乱）、双上限 box 降采样、"几毫秒读头"报价、`half_size` 提前于 `unpack()`（峰值内存 ÷4）。
10. `camera_from_xyz` 是唯一能给出 per-sensor 白平衡增益的东西，只有 LibRaw 有；LGPL-2.1 要求鸿蒙侧**动态链接可替换**。
11. 设备上限：dispatch / binding / 内存三档取 min，`valid` 标志区分"解析失败"与"无上限"（否则 14.8 MP 导入后死在 `spk_sep_fir_acc: buffer argument 0 needs 168.9 MiB, this device allows 128.0 MiB`）。
12. 超限不硬拒：缩到 75% 重试一次；片门画布按实测 ×1.6 预算。
13. `SPK_BAND_ROWS=512`、`SPK_SCRATCH_DIR` 必须在 create **之前**设；后者不设则每次 suspend 被拒。
14. 撤销存**编辑后**状态、600 ms 防抖、失败时 `cancelUndo()`；真正的教训是"delta 里混进 `film_stock` 会让每次拖动重建管线，滑杆像死的"。
15. 零成本自检：X/Y 相邻差比值 0.35–3.0 之外报"可能被拉伸"；上下全黑行数当渲染完整性探针。0.5 人日，能替代一半"导出异常"排查。
16. 我们的导入上限（12/24 MP）**低于**引擎导出能力（45 MP）——最不划算的一处自我设限。
17. 我们引擎里已有 13 个参数从未接 UI（眩光、镜头/扫描仪虚化、白黑点校正、EDR、密度 gamma、曝光补偿、自动曝光、散射、去防光晕层、`film_format_mm`、geometry 五键）——1.5 人日就能把面板填厚，零引擎成本。
18. 我们缺的 `view_process` 阶段整块不在上游快照里 → 调色只能在 App 侧做，和它同一个结论。
19. 许可证：App GPL-3.0（兼容）、profiles/LUT CC BY-SA 4.0（同源已合规）、无 AGPL、无商业字体；唯一额外约束是 LibRaw 的 LGPL 动态链接。
20. 建议顺序：Sprint A（EXIF + 子采样验证 + 自检，约 4 人日）、Sprint B（接参数 + 调色层 + 几何，约 5–6 人日），设备上限降级版并行。
