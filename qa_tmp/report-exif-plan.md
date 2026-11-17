# 导出元数据 / 4:4:4 / 导出自我诊断 —— Android → HarmonyOS 逐行映射与改动计划

> 只读调研报告（不构建、不改代码）。根：`D:/12423/Documents/project/SpektraLab-oh`
> 依据：`qa_tmp/report-android-port.md` §3.2、§5 #1/#2/#6；`SpektraLab-Android-master/app/src/main/cpp/export_metadata.hpp`(337 行)、`spektralab_jni.cpp:823-960`、`MainActivity.java:1631/6497`
> 约定：结论标 **已核实** / **未核实**（未核实项一律给出"怎么当场验证"）。

## 0. 结论速览

| # | 事项 | 我们的现状 | 唯一推荐改点 | 量级 |
|---|---|---|---|---|
| 1 | EXIF APP1 写入 | **完全没有**：JPEG 由 Image Kit `ImagePacker` 在 ArkTS 侧编码（`exportService.ets:569 packBytes`），napi 只产 `.rgba` | `exportService.ets:569 packBytes()` 内，`injectIcc` **之后**插 APP1 | 1.0–1.5 人日 |
| 2 | JPEG 4:4:4 | `PackingOption` **没有任何子采样字段**，默认值 **未核实** | 先测；真 4:2:0 才谈改造（自编 libjpeg-turbo） | 0.5 人日测 / 5–8 人日改 |
| 3 | 导出自我诊断 | 无。但 `packBytes` 已手握成品字节，可**零成本**结构自检 + 一次 64 行 `readPixels` 比对角向对比度 | 新 `model/exportMeta.ets` 的 `inspectJpeg()`，在 `packBytes` 里调用 | 0.5–1.0 人日 |

三件事**都落在 `exportService.ets:569-586` 这一段**（`packBytes`），彼此不冲突，但必须按 §2.2 的顺序串起来。

---

## 1. EXIF 事实表

### 1.1 Android 侧到底写了什么（逐段，带行号）

`export_metadata.hpp` 的头注释就是设计意图：**allow-list，不是照抄源 EXIF** —— "no GPS, serial numbers, owner fields, thumbnails or maker notes cross into the export"。写入分两个重载：

- `build_exif_app1(software, datetime, width, height)` — `:219`，**无源图信息时**的最小集（本工程当前就等于这个场景）
- `build_exif_app1(software, datetime, width, height, const SourceExif& src)` — `:279`，**有源图 EXIF 时**再追加相机与曝光
- `struct SourceExif { make, model, datetime; double shutter, aperture, iso, focal_mm; bool present }` — `:25`
- `read_jpeg_source_exif(data, size, out)` — `:91`，读源 JPEG 的 APP1
- `load_srgb_profile_file()` `:167`、`write_icc_marker()` `:190`（顺手核对 ICC 分块逻辑，与我们的 `iccInject.ets` 等价）

手写小端 TIFF 的构造规矩（这些是会被解码器挑刺的地方，必须照抄）：

| 规矩 | 出处 | 说明 |
|---|---|---|
| 头 `'I','I'`, 42, ifd0@8 | `:219` | `put16(t,2,42); put32(t,4,8)` |
| `ifd0_size = 2+12*n+4`，`exif_at = ifd0_at + ifd0_size` | 同上 | Exif 子 IFD 紧贴 IFD0 |
| 字符串偶数对齐追加，返回 offset | `add()` | 奇数长度补 `\0`，TIFF 要求 word 对齐 |
| 每个 IFD 末尾 `put32(0)` | `write_ifd()` | **不能有 next IFD 链** |
| 条目 **必须按 tag 数值升序** | `:279` `bytag(ifd0); bytag(exif);` | 原注释 "the spec requires ascending tag order"；不排序某些解析器直接放弃整个 IFD |
| RATIONAL 用 `den = 1000000, n = uint32_t(v*den+0.5)` | `rational()` | 曝光 1/204 → `204000000/1000000` |
| 前缀 `'E','x','i','f',0,0` | 末尾 | APP1 payload 的 6 字节标识 |
| Orientation 恒 **1** | `:219` `{0x0112,3,1,1}` | 注释："The output orientation stays top-left because **the geometry node has already baked any rotation**" |
| ColorSpace **1 (sRGB)** | `:219` `{0xA001,3,1,1}` | 只有当像素确实是 sRGB 时才写 |
| ISO 是 **SHORT**，`uint32_t(iso+0.5)` | `:279` | 类型 3；写成 LONG 会让部分解析器读成 0 |

`:219` 版本的头注释同样值得抄进代码：
> "It says only what is true of this file: who wrote it, when, that its pixels are sRGB, and how many there are. It does **not** copy the source camera's make, model or capture time — this picture is a print, not that exposure."

### 1.2 源 EXIF 读取（Android 的坑，我们要避开的同一个坑）

`read_jpeg_source_exif` `:91` 的头注释记录了动机：

> "The Java side asked `android.media.ExifInterface` for seven attributes and got one back — the capture date — … Rather than guess which reader disagrees, **the export reads the bytes it is about to embed**."

实现要点：段 walk 到 `0xDA/0xD9` 停 / APP1 且 payload 前 6 字节 `Exif\0\0` / 支持 `II` 与 `MM` 两种字节序 / 每处 offset 用 `has(off,n)` 做边界保护 / **IFD0 也要读 `0x0132 DateTime`**（很多手机只填 IFD0 的这个，不填 `Exif.0x9003`；先读 IFD0 后读 Exif IFD，所以 Exif 的值会覆盖 → `0x9003` 优先）/ `0x8827 ISOSpeedRatings` 与 `0x8833 ISOSpeed` 谁先有值用谁 / 只需要文件前 1 KB。

**这对我们是直接可用的逻辑**：`S1Home.readPhoto()`（`pages/S1Home.ets:452`）与 `imageService.prepareImage()`（`services/imageService.ets:183`）手里本来就有**整个文件的 ArrayBuffer**，解析前 1 KB 零 IO 成本。

### 1.3 我们的 tag 事实表（要写进 APP1 的最终集合）

排序即最终字节顺序（升序，照抄 Android）。

| tag | 名称 | 类型/计数 | 值 / 来源（本工程） | 写吗 |
|---|---|---|---|---|
| `0x010F` | Make | ASCII n | 源 EXIF `Make`；无则**省略**（不写 "LATENT"——那是 Software） | 条件 |
| `0x0110` | Model | ASCII n | 源 EXIF `Model`；无则省略 | 条件 |
| `0x0112` | Orientation | SHORT 1 | **恒 1**（理由见 §1.5，已核实几何烘进像素） | 恒写 |
| `0x0131` | Software | ASCII n | `LATENT <versionName> (HarmonyOS)`；versionName 取 `bundleManager.getBundleInfoForSelfSync(...).versionName`（范式见 `pages/AboutDetailPage.ets:72-73`，失败兜底 `0.0.0`） | 恒写 |
| `0x0132` | DateTime | ASCII 20 | 导出时刻，本地时区 `YYYY:MM:DD HH:MM:SS`（照抄 Android `now_exif_datetime()` `spektralab_jni.cpp:823`） | 恒写 |
| `0x8769` | ExifIFDPointer | LONG 1 | `exif_at` | 恒写 |
| `0x829A` | ExposureTime | RATIONAL 1 | 源 EXIF（`1/204` 形式解析成 double，再 ×1e6 取整） | 条件 |
| `0x829D` | FNumber | RATIONAL 1 | 源 EXIF | 条件 |
| `0x8827` | ISO | **SHORT** 1 | 源 EXIF，取整；>65535 时省略 | 条件 |
| `0x9000` | ExifVersion | UNDEFINED 4 | `"0232"`（LE 打包值 `0x32333230`） | 恒写 |
| `0x9003` | DateTimeOriginal | ASCII 20 | 源 EXIF 拍摄时间（优先 `0x9003`，回退 IFD0 `0x0132`，截到 19 字符） | 条件 |
| `0x920A` | FocalLength | RATIONAL 1 | 源 EXIF | 条件 |
| `0xA001` | ColorSpace | SHORT 1 | **1 (sRGB)**，仅当本次导出确实是 sRGB（见 §1.6）；否则 `0xFFFF`(uncalibrated) | 恒写 |
| `0xA002` | PixelXDimension | LONG 1 | **成品像素宽**（upscale 之后，取 `pixelMap.getImageInfoSync().size`，不是 `ExportSource.width`） | 恒写 |
| `0xA003` | PixelYDimension | LONG 1 | 成品像素高 | 恒写 |
| `0x8825` | GPSInfoIFDPointer | — | **永不写**（隐私） | 否 |
| `0x013B` | Artist | — | 永不写 | 否 |
| `0x9286` | UserComment | — | 永不写（避免带出机型固件串） | 否 |
| `0x0201/0x0202` | JPEGInterchangeFormat | — | 永不写（不嵌缩略图） | 否 |

全部写在 `app/entry/src/main/ets/model/exportMeta.ets` 的 `buildExifApp1()` 里。

段长度：15 个 tag 全齐时 APP1 payload ≈ `6 + (8+54) + (2+12*9+4) + 20*3 + 8*4 + 24` ≈ **330 字节**；最小集（无源 EXIF）≈ **110 字节**。远小于 64 KB 上限，**不需要分块**（这与 ICC 的 65519 分块逻辑无关）。

### 1.4 三个源的 EXIF 从哪读

| 源 | 读取方式 | 结论 |
|---|---|---|
| **JPEG** | 自己写 ~90 行 `readJpegExif(Uint8Array)`（照 `export_metadata.hpp:91` 移植到 TS，纯函数、可 node 测） | **可行且推荐**。Image Kit 的 `image.PropertyKey` **只有 8 个键**（SDK `@ohos.multimedia.image.d.ts:560`：`BITS_PER_SAMPLE / ORIENTATION / IMAGE_LENGTH / IMAGE_WIDTH / GPS_LATITUDE / GPS_LONGITUDE / GPS_LATITUDE_REF / GPS_LONGITUDE_REF`），**拿不到 Make/Model/DateTimeOriginal/曝光/ISO/焦距**。Android 已经踩过 `ExifInterface` 只返回 1/7 字段的坑。 |
| **TIFF / DNG**（`.tif` 走 `tiff16_reader`） | `app/entry/src/main/cpp/tiff16_reader.cpp:104-140` 的 IFD 循环只收 256/257/258/259/262/273/274/277/278/279/284/317/322/323/324/338/339，`default: break;` → **0x010F/0x0110/0x0132/0x8769/0x9003/0x829A/0x829D/0x8827/0x920A 全部收不到** | 两条路：**(a) 不改 C++**，在 `imageService.stageTiff` 之后用同一套 TS 解析器读那个 `.tif` 文件头（TIFF IFD 与 EXIF IFD **同构**，walker 直接复用，只需把"定位 TIFF 头"从 `Exif\0\0` 之后改成文件偏移 0，且只收 `II` 小端——`tiff16_reader.cpp` 已断言只支持小端）；**(b)** 改 `tiff16_reader.cpp` 的 switch 多收 9 个 tag 塞进 `Info`，再经 napi 传出。**推荐 (a)**：零 C++ 改动、零 ABI 变动、可 node 单测。 |
| **HEIF / HEIC 及其它（DNG/CR2/NEF 实际走 Image Kit）** | `getImageProperty` 取不到相机字段；`HeifsPropertyKey`(API 23) 只有 `HEIFS_DELAY_TIME`，`DngPropertyKey`(API 24) 只有 `DNG_VERSION` 一类 | **拿不到**（已核实）。折中：这类源只写最小集（Software / DateTime / Orientation / ColorSpace / 尺寸），`0x9003` 用**文件修改时间**兜底（`fs.statSync(uri).mtime`），并在日志里写明"源相机信息不可读"。**未核实**：Image Kit 是否有隐藏扩展键（设备上可试 `getImageProperty(IMAGE, ['ImageWidth'])` 与任意未知键，看报 401 还是"不支持"）。 |

### 1.5 Orientation 恒 1 —— 我们成立吗？

**成立（已核实）**：ArkTS 侧**没有 geometry 参数**（全仓 grep `geometry` 零命中），裁剪与缩放全是解码期像素操作——

- `model/cropMath.ets:80 cropRectFor(w, h, ratio)`
- `services/imageService.ets:413-419 cropToRatio()` 用 `await src.crop(rect)` 原地裁
- 另有 `fitLongEdge` / `scaleTo` / `box_downscale`

像素进 PixelMap 时几何已经烘死，导出的 JPEG 再被旋转/裁切不可能（`upscalePixelMap` 只改尺寸不改朝向）。**结论：`0x0112 = 1` 恒成立。**
⚠️ 前提必须钉在代码注释里："若将来引入非破坏裁剪/旋转（保存 rect 而不裁像素），这一行必须跟着改，否则相册里会出现二次旋转。"

### 1.6 ColorSpace 标 sRGB —— 我们成立吗？

**仅在 sRGB 输入时成立**，因为 `exportService.ets:557 iccForExport()` 的规则本来就是"只有输入色域是 sRGB 才注入 ICC"：

```ts
const space = inputSpace ?? AppStorage.get<string>('inputSpace');
if (space !== undefined && space !== null && space !== 'sRGB') return null;
return srgbProfile(context);
```

所以**同一条判据同时决定 APP2 与 0xA001**：

| 输入色域 | ICC (APP2) | `0xA001` | 备注 |
|---|---|---|---|
| `sRGB` / 未设置 | 注入 588 字节 `sRGB.icc` | **1** | 像素确实是 sRGB |
| `display-p3` 等 | 不注入（现状） | **0xFFFF**（uncalibrated） | 说"我不知道"比撒谎成 sRGB 好；将来接 P3 profile 时两处一起改 |

必须把 `iccForExport()` 的返回值**同时**喂给 `injectIcc` 和 `buildExifApp1`，不能各自算一遍。

---

## 2. 插入点决策

### 2.1 现在的字节流路径（已核实）

```
pixelMap ──packer.packing()──► ArrayBuffer
                                  │
        exportService.ets:569  packBytes(packer, pixelMap, options, icc)
                                  │   bytes = new Uint8Array(raw)
                                  │   return icc === null ? bytes : injectIcc(bytes, icc)   ← 现在唯一一处字节级改写
                                  ├──► :587 packToFd()   → 图库 fd (:429 / :472)
                                  ├──► :615 writeJpeg()  → filesDir 副本 (:534 writeFilesCopy)
                                  └──► (:390 encodeJpeg 只给缩略图/preview 用，不走 packBytes)
```

`injectIcc`（`model/iccInject.ets:53`）的插入位置是**硬编码 offset 2**（"在 SOI 之后、第一个其它段之前"），返回一个新数组。

### 2.2 唯一推荐插入点：`exportService.ets:569 packBytes()`

```ts
async function packBytes(packer, pixelMap, options, icc, exif): Promise<Uint8Array> {
  const raw = await packer.packing(pixelMap, options);
  let bytes = new Uint8Array(raw);
  if (icc !== null) bytes = injectIcc(bytes, icc);        // ① 先 APP2（保持现状不动）
  if (exif !== null) bytes = injectExif(bytes, exif);     // ② 后 APP1（新）
  return bytes;
}
```

`injectExif` 与 `injectIcc` 的差别只有一处：**要落在 APP0 之后**（见 §2.3），所以不能复用 `injectIcc` 的"固定 offset 2"。

**四条理由（为什么是这里，不是别处）**

1. **一处改，三条落盘通道全覆盖。** 图库 fd（`:429` 分享/存相册）、filesDir 副本（`:534`→`:615`，`keepExportCopy`）、`packToFd` 直写，全部经过 `packBytes`。放在 `saveJpeg` 或 `exportJpeg` 里会分裂成"相册有 EXIF、文件没有"。
2. **与 ICC 同址。** 字节已在内存，多插 110–330 字节是零成本，不需要第二次打开文件。
3. **不能在 napi 做。** 我们的 JPEG **不是 native 编的**——`app/entry/src/main/cpp/napi_init.cpp:430 write_rgba8()` 只写裸 `.rgba`（`napi_init.cpp:1010 const std::string rgba_path = log_path + ".rgba"` → `:1013`）。要在 native 写 APP1，只能等 ArkTS 编完再"重开文件重写整个 JPEG"，Android 明确否决过这条路（`spektralab_jni.cpp:833` 附近注释：*"letting Java reopen the finished file … rewrites a ten-megabyte JPEG from another process boundary, and nothing in that path is ours: not the segment order, not the colour profile"*）。另一条路是把编码整体搬进 native（= 自编 libjpeg，见 §3.4，5–8 人日），那是第 2 件事的账，不该由第 1 件事付。
4. **不能用 `packToFile`。** `PackingOption` 没有元数据字段（这也是当初引入 `packBytes` 的原因，`exportService.ets:569` 上方注释已写明）。

### 2.3 段顺序：APP0 → APP1 → APP2

`ImagePacker` 的产物**带 APP0(JFIF)**——`qa_tmp/` 里 220+ 张模拟器截图的段序实测全是 `APP0 | DB | DB | SOF0 | DHT…| SOS`（已核实；**我们自己的导出产物是否同样带 APP0 未核实**，第一次导图就能看到）。

于是**不能**照抄 `injectIcc` 的 offset 2：APP1 会落在 APP0 前面，而 Exif 规范 2.32 要求 APP1 紧跟 SOI；APP0 在前会被部分严格解析器忽略（Windows 属性面板、macOS 预览一般宽容，`exiftool -validate` 会警告）。正确写法：

```ts
// model/exportMeta.ets
export function injectExif(jpeg: Uint8Array, payload: Uint8Array): Uint8Array {
  if (hasExif(jpeg)) return jpeg;                    // 幂等
  let at = 2;
  if (jpeg.length > 6 && jpeg[0] === 0xFF && jpeg[1] === 0xD8
      && jpeg[2] === 0xFF && jpeg[3] === 0xE0) {     // 跳过 APP0/JFIF
    at = 2 + 2 + ((jpeg[4] << 8) | jpeg[5]);
  }
  const seg = new Uint8Array(4 + payload.length);
  const len = payload.length + 2;
  seg[0] = 0xFF; seg[1] = 0xE1; seg[2] = len >> 8; seg[3] = len & 0xFF;
  seg.set(payload, 4);
  const out = new Uint8Array(jpeg.length + seg.length);
  out.set(jpeg.subarray(0, at), 0); out.set(seg, at); out.set(jpeg.subarray(at), at + seg.length);
  return out;
}
```

产物段序 = `SOI, APP0, APP1(Exif), APP2(ICC), DB…`——**与 Android 的 libjpeg 产物完全一致**（那里 `jpeg_start_compress` 先写 APP0，再 `jpeg_write_marker(APP1)`、`write_icc_marker(APP2)`，即 `spektralab_jni.cpp:833-960` 的顺序），所以这个布局是"被大量真实解码器验证过"的。

### 2.4 备选方案与否决理由

| 备选 | 否决理由 |
|---|---|
| **A. 在 napi 侧 `write_rgba8` 旁边写 sidecar JSON**，再由 ArkTS 读 | 多一次 IO + 一次跨语言；`RenderSession` 的 `.rgba` 与成品之间隔着 PixelMap/upscale，映射关系还要额外维护。收益 0。 |
| **B. `DocumentViewPicker.save()` 之后再 `fs.open(uri, WRITE_ONLY)` 重写整个文件** | 24MP JPEG 8–15MB 重写一遍；且"存到相册"走 `MediaAssetChangeRequest` 的 fd，**不可重开写**。Android 已否决同一思路。 |
| **C. `photoAccessHelper` 的 `modifyImageProperty` 事后写回相册** | 只支持那 8 个 `PropertyKey`（SDK d.ts:560），写不到 `0x9003/0x829A`；还要额外权限。 |
| **D. 把编码搬回 native，用自编 libjpeg 一次写 APP1+APP2** | 即 §3.4 的 5–8 人日改造。**只有在 §3 实测确认 4:2:0 且产品决定必须 4:4:4 时才值得**；那时 EXIF 顺带变成 native 的事，本报告 §1 的 ArkTS 注入代码要作废一半——**所以先做第 1 步、后做第 2 步**，顺序不能反。 |
| **E. 等 Image Kit 将来给 `PackingOption.metadata`** | 当前 SDK 没有该字段（已核实 d.ts）。不能拿"等 SDK"当交付。 |

### 2.5 元数据的传递链（别踩 `sourceBits` 那个坑）

源 EXIF 在导入时读到，导出时要能用，而且**关掉项目再打开**还得在（`S2Editor.ets:619-636` 是从 `recipe.json` + `source.jpg` 重建的）。现成通道是 `Recipe`（`services/projectStore.ets:34-53`，`frame?` / `sourceBits?` 已有"老 recipe 没有这个键 → undefined"的向后兼容先例）：

```ts
// projectStore.ets:34-53 Recipe 新增（字段名沿用 doc/04-技术架构.md:397-413 的 exif 对象）
export interface ExifFacts {
  make?: string; model?: string; dateTime?: string;   // "YYYY:MM:DD HH:MM:SS"
  shutter?: number; aperture?: number; iso?: number; focalLength?: number;
}
// Recipe 里加：exif?: ExifFacts;
```

⚠️ **必须同时改三处字面量**，否则字段会在第一次防抖保存后消失：

1. `services/projectStore.ets:176-188`（`createProject` 的 `const stored: Recipe`）
2. `services/projectStore.ets:206-222`（`saveRecipe` 的 `const next: Recipe`）
3. `viewmodels/EditorVM.ets:731-742`（`persistRecipeNow()` 组装 `const recipe: Recipe`）

**这不是假想风险**：`saveRecipe`（`:206-222`）与 `persistRecipeNow`（`:731-742`）**现在都没有携带 `sourceBits`**，所以 `recipe.json` 里的 `sourceBits` 在编辑器第一次保存后就被抹掉，`S2Editor.ets:624` 的 `(project.recipe.sourceBits ?? 8) >= 16` 从此为假 → 16bit 项目重开时静默降级成 8bit。**顺手在同一个 PR 里修掉**（两处各 1 行），并把 `exif` 一起加进去。

---

## 3. JPEG 色度子采样

### 3.1 我们的编码器是谁，默认值多少

- 编码器：**Image Kit `ImagePacker`**，调用点 `app/entry/src/main/ets/services/exportService.ets:393`（`packer.packing(pixelMap, {format:'image/jpeg', quality})`）。导出质量 `EXPORT_QUALITY = 95`（`viewmodels/EditorVM.ets:181`）；分享路径还有一处硬编码 `{quality: 95}`（`exportService.ets:429`）。
- 引擎侧 `engine-ohos/upstream/engine/src/io/image_writer.cpp` **不参与导出**；`napi_init.cpp` 无任何 JPEG 编码（只有 `.rgba` 与 `write_tiff16`）。全仓 grep `4:2:0|4:4:4|subsampl` **零命中**。
- 默认子采样：**未核实**。`PackingOption` 里没有任何采样相关字段（SDK d.ts：`format` / `quality` / `bufferSize?` / `frameCount` / `delayTimeList` / `disposalTypes?` / `loopCount?` / `index?`），只能**从产物字节反推**。
- 旁证（不可直接采信）：`qa_tmp/` 里 220+ 张模拟器 `.jp*g`（系统截图，非本 App 产物）SOF0 全是 `id1 2x2, id2 1x1, id3 1x1` = 4:2:0，说明该平台的 JPEG 编码器**默认**大概率是 4:2:0。**必须实测我们的导出图**。

### 3.2 验证步骤（命令级）

**Step A — 造样本**（同一帧、三种参数，比值才有意义）

```bash
hdc list targets                          # 确认设备
# 1) 默认：编辑器里导出 1 张（q95、inputSpace=sRGB、不开 upscale）
# 2) 高画质：把导出质量拉到 100 再导一张
# 3) 对照：Android 版同图同参数导一张（4:4:4 基准）
```

若 UI 不暴露 quality，加一个**只在测试期存在**的调试按钮（合并前删），直接调 `exportJpeg` 三次（quality 95 / 100 / 95 + `inputSpace:'display-p3'`），产物名带参数后缀。

**Step B — 把产物拉回本机**

```bash
# filesDir 副本（先打开 keepExportCopy，或走"保存到文件"分支）
hdc file recv /data/app/el2/100/base/com.latentfilm.app/haps/entry/files/exports ./qa_tmp/exifcheck
# 相册里的（一般没有读权限，走中转）：
#   hdc shell "cp /data/storage/el2/base/haps/entry/files/exports/x.jpg /data/local/tmp/"
#   hdc file recv /data/local/tmp/x.jpg ./qa_tmp/exifcheck/
```
（`/data/local/tmp` 中转是否可行**未核实**本设备。）

**Step C — 解析 SOF0**（把 §3.3 脚本存成 `qa_tmp/jpeg_probe.py`，纯标准库、只读）

```bash
python qa_tmp/jpeg_probe.py qa_tmp/exifcheck/*.jpg | tee qa_tmp/exifcheck/probe.txt
```

判据：

- **4:4:4** → 每个分量 `(h,v) == (1,1)`，输出 `nf=3 4:4:4`
- **4:2:0** → `id1 2x2, id2 1x1, id3 1x1`，输出 `nf=3 4:2:0`（现有截图就是这个）
- **4:2:2** → `id1 2x1`

这张表顺带验证 §2 的段序（`APP0 | APP1(Exif) | APP2(ICC 1/1)`）与 `0xA002/0xA003` 是否等于 SOF 宽高——**这就是 §4 的判据 C**。

### 3.3 探针脚本（逻辑已在本机验证，直接落盘可用）

```python
#!/usr/bin/env python3
"""jpeg_probe.py -- 只读 JPEG 结构探针：段顺序 / SOF 采样因子 / EXIF tag / ICC 分块。
用法: python qa_tmp/jpeg_probe.py <file.jpg> [...]
判据: SOF 每个分量 (h,v) 全为 1 = 4:4:4；Y=(2,2) 其余 (1,1) = 4:2:0。
"""
import sys, struct

TYPES = {1: 1, 2: 1, 3: 2, 4: 4, 5: 8, 6: 1, 7: 1, 8: 2, 9: 4, 10: 8, 11: 4, 12: 8}
NAMES = {0x010F: 'Make', 0x0110: 'Model', 0x0112: 'Orientation', 0x0131: 'Software',
         0x0132: 'DateTime', 0x8769: 'ExifIFDPointer', 0x9000: 'ExifVersion',
         0x9003: 'DateTimeOriginal', 0x829A: 'ExposureTime', 0x829D: 'FNumber',
         0x8827: 'ISO', 0x920A: 'FocalLength', 0xA001: 'ColorSpace',
         0xA002: 'PixelXDimension', 0xA003: 'PixelYDimension'}

def parse_exif(payload):
    if payload[:6] != b'Exif\x00\x00':
        return {}
    t = payload[6:]
    if len(t) < 8 or t[:2] not in (b'II', b'MM'):
        return {}
    bo = '<' if t[:2] == b'II' else '>'
    out = {}
    def walk(off, label):
        if off + 2 > len(t):
            return
        count = struct.unpack(bo + 'H', t[off:off + 2])[0]
        for i in range(count):
            e = off + 2 + 12 * i
            if e + 12 > len(t):
                return
            tag, typ, cnt = struct.unpack(bo + 'HHI', t[e:e + 8])
            size = TYPES.get(typ, 1) * cnt
            if size > 4:
                vo = struct.unpack(bo + 'I', t[e + 8:e + 12])[0]
                val = t[vo:vo + size]
            else:
                val = t[e + 8:e + 8 + size]
            name = NAMES.get(tag, '0x%04X' % tag)
            if typ == 2:
                v = val.split(b'\x00')[0].decode('latin1', 'replace')
            elif typ == 3:
                v = struct.unpack(bo + 'H', val[:2])[0] if len(val) >= 2 else None
            elif typ == 4:
                v = struct.unpack(bo + 'I', val[:4])[0] if len(val) >= 4 else None
            elif typ == 5:
                v = struct.unpack(bo + 'II', val[:8]) if len(val) >= 8 else None
            else:
                v = val.hex()
            out[label + ':' + name] = v
            if tag == 0x8769 and size <= 4:
                walk(struct.unpack(bo + 'I', t[e + 8:e + 12])[0], 'Exif')
    walk(struct.unpack(bo + 'I', t[4:8])[0], 'IFD0')
    return out

def probe(path):
    b = open(path, 'rb').read()
    print('== %s (%d bytes)' % (path, len(b)))
    if b[:2] != b'\xff\xd8':
        print('   不是 JPEG')
        return
    at, segs = 2, []
    while at + 4 <= len(b) and b[at] == 0xFF:
        m = b[at + 1]
        if m in (0xDA, 0xD9):
            segs.append('SOS' if m == 0xDA else 'EOI')
            break
        ln = struct.unpack('>H', b[at + 2:at + 4])[0]
        body = b[at + 4:at + 2 + ln]
        tag = 'APP%d' % (m - 0xE0) if 0xE0 <= m <= 0xEF else '%02X' % m
        if m == 0xE1 and body[:6] == b'Exif\x00\x00':
            tag += '(Exif)'
        if m == 0xE2 and body[:12] == b'ICC_PROFILE\x00':
            tag += '(ICC %d/%d)' % (body[12], body[13])
        if m in (0xC0, 0xC1, 0xC2):
            nf = body[5]
            samp = [((body[6 + 3 * i + 1] >> 4), (body[6 + 3 * i + 1] & 15)) for i in range(nf)]
            h = struct.unpack('>H', body[1:3])[0]
            w = struct.unpack('>H', body[3:5])[0]
            verdict = ('4:4:4' if all(s == (1, 1) for s in samp) else
                       '4:2:0' if nf > 1 and samp[0] == (2, 2) and all(s == (1, 1) for s in samp[1:]) else
                       '4:2:2' if nf > 1 and samp[0] == (2, 1) else 'other')
            tag += '(%dx%d nf=%d %s)' % (w, h, nf, verdict)
        segs.append(tag)
        at += 2 + ln
    print('   segments:', ' | '.join(segs))
    at = 2
    while at + 4 <= len(b) and b[at] == 0xFF and b[at + 1] not in (0xDA, 0xD9):
        ln = struct.unpack('>H', b[at + 2:at + 4])[0]
        if b[at + 1] == 0xE1:
            got = parse_exif(b[at + 4:at + 2 + ln])
            if got:
                print('   EXIF:', ', '.join('%s=%r' % (k, v) for k, v in sorted(got.items())))
        at += 2 + ln

if __name__ == '__main__':
    for p in sys.argv[1:]:
        probe(p)
```

本机已有输出（这 3 行就是"通过/不通过"的读法）：

```
== qa_tmp/v0301-editor.jpeg (147160 bytes)
   SOF 1320x2856 comps=3 ['id1 2x2', 'id2 1x1', 'id3 1x1']
   segments: APP0 | DB | DB | C0(1320x2856 nf=3 4:2:0) | C4 | C4 | C4 | C4 | SOS
```

有 exiftool 时交叉验证：`exiftool -a -G1 -s file.jpg | grep -Ei 'sampling|colorspace|orient'`，4:2:0 会显示 `Y Cb Cr Sub Sampling : YCbCr4:2:0 (2 2)`。

### 3.4 若确认 4:2:0：改造方案与代价

| 方案 | 做法 | 代价 | 评价 |
|---|---|---|---|
| **A1. 试 quality=100** | 只改 `EditorVM.ets:181` 与 `exportService.ets:429` 的字面量 | 0.1 人日 | 某些 Skia 版本在 q=100 时把采样切成 1×1（**本平台未核实**）。先测，成本几乎为 0。副作用：q100 的体积/质量语义都不等于 Android 的 "q95+4:4:4"。 |
| **A2. 接受 4:2:0，改画质策略** | 维持现状 + 把"颗粒被色度下采样吃掉"记入已知限制；必要时先 `upscalePixelMap` 2× 再编码（变相提高色度分辨率） | 0.3 人日 | 治不了根且体积 ×4。仅当 A1 失败、产品愿让步时选。 |
| **B. 自编 libjpeg-turbo，编码搬回 native** | ① `third_party/libjpeg-turbo`（v3.x，CMake 子目录）编进 native 库（arm64-v8a + x86_64 模拟器）② 新 napi `encodeJpeg(rgbaPtr, w, h, quality, exifPayload, iccPayload, fdOrPath)` ③ `exportService.packBytes` 分支改调它（`ImagePacker` 仅供 preview） | **5–8 人日**；**+0.5–1.2 MB/ABI**；换来 4:4:4、EXIF/ICC 原生写入、省掉 8–15 MB JS 侧字节搬运 | 唯一"根治"路径（Android 就是这条路：`spektralab_jni.cpp:833 write_jpeg_file` 里三处 `comp_info[c].h_samp_factor=1`）。**注意**：走这条后 §2 的 ArkTS 注入代码会作废，EXIF 直接进 native marker，所以**顺序必须先 1 后 2**。 |
| **C. 等 Image Kit 暴露 subsampling** | 无 | — | 不可交付。 |

**前置依赖（B 的硬门槛，已核实）**：NDK sysroot `.../native/sysroot/usr/lib/aarch64-linux-ohos` **没有 libjpeg / jpeglib.h**（只有 `libimage_packer.so`、`libimage_common.so` 等），必须把 libjpeg-turbo 源码 vendored 进来自己编，并接进 `engine-ohos/scripts/build-engine.sh` 与 `app/entry/src/main/cpp/CMakeLists.txt` 两条构建链（后者当前只编 `napi_init.cpp` + `tiff16_reader.cpp`）。

**建议决策点**：A1 测完再决定。若 A1 得 4:4:4 且体积可接受 → 直接收工，B 不做。

---

## 4. 导出自我诊断判据

Android 有两处（`MainActivity.java:1631 inspectExportedFile` 的 X/Y 比值、`:6497 blackBands` 的黑带），都是为了抓"成品被意外拉伸/裁切/黑边"这类**几何事故**——最典型的是横向拉伸帧：行内变化密集、列方向几乎一致，肉眼看缩略图很难发现。

我们有个 Android 没有的优势：**`packBytes` 里已经握着成品字节**，所以先做零成本的结构自检（C），再叠一次很便宜的像素自检（A，64 行 = 几十毫秒）。三条判据全是纯函数，放进新的 `app/entry/src/main/ets/model/exportMeta.ets`（这样能被 `engine-ohos/tests/arkts/run.sh` 的 node 测试直接覆盖）。

### 4.1 判据 A —— X/Y 相邻差比值（0.35–3.0）

- **取哪块像素**：`pixelMap` 中间 **64 行整宽**条带（不是全图 `inSampleSize=2`）
  - 为什么中间：上下可能有片门黑边（见 §4.2），中间条带一定是有效画面；
  - 为什么 64 行：`64 × 4000 × 4B ≈ 1 MB` 一次 `readPixels`，几十毫秒；统计量已有 `64 × w ≈ 25 万` 对水平差、`63 × w` 对垂直差，足够稳定；
  - 为什么不全图：24MP × 4B = 96 MB buffer，只为自检不值得。
- **怎么读**：

```ts
const info = pixelMap.getImageInfoSync();        // ⚠️ 用成品 w/h（upscale 之后），不是 ExportSource.width
const w = info.size.width, h = info.size.height;
const band = Math.min(64, h), y0 = Math.max(0, Math.floor((h - band) / 2));
const buf = new ArrayBuffer(w * band * 4);
await pixelMap.readPixels({                      // PositionArea{ pixels, offset, stride, region: Region }
  pixels: buf, offset: 0, stride: w * 4,
  region: { x: 0, y: y0, size: { width: w, height: band } },
});
```

（`stride` 以**字节**计、`region` 字段按 SDK 的 `Region{x,y,size}`；**设备上第一次跑要打日志确认**——这是本报告里最容易踩空的一处 API 细节，**未核实**。）

- **怎么算**（照抄 Android 的三通道绝对差）：

```ts
let sx = 0, nx = 0, sy = 0, ny = 0;
for (let y = 0; y < band; y++) {
  for (let x = 0; x < w; x++) {
    const i = (y * w + x) * 4;
    if (x > 0) { const j = i - 4; sx += Math.abs(p[i] - p[j]) + Math.abs(p[i+1] - p[j+1]) + Math.abs(p[i+2] - p[j+2]); nx++; }
    if (y > 0) { const j = i - w * 4; sy += Math.abs(p[i] - p[j]) + Math.abs(p[i+1] - p[j+1]) + Math.abs(p[i+2] - p[j+2]); ny++; }
  }
}
const dx = nx ? sx / nx : 0, dy = ny ? sy / ny : 0;
const ratio = dy > 0 ? dx / dy : Infinity;
```

- **阈值**：`0.35 ≤ ratio ≤ 3.0`（Android 实测区间；胶片颗粒各向同性，dx≈dy）。三个前置条件缺一不可，否则报 `skip` 而不是 `fail`：
  1. `w ≥ 64 && h ≥ 64`（Android 的 `<64 → null`）；
  2. `nx ≥ 4096 && ny ≥ 4096`（本判据样本变小了，加下限防噪声）；
  3. `dy > 0`（纯色/极暗帧 dy 可能为 0 → 无法判定，`skip`）。
- 报警文案（字段照 Android，便于两边对照）：`X/Y contrast 1.87 (X 4.21, Y 2.25) at 4000x3000`。

### 4.2 判据 B —— 上下全黑行数

- **取哪块像素**：顶部 24 行 + 底部 24 行（两条带，各 `24 × w`），另做两次 `readPixels`（`region.y = 0` 与 `region.y = h - 24`）。
- **怎么算**：一行内 `max(R,G,B) ≤ 6` 的像素占比 `≥ 0.98` 记为黑行（阈值 `0x06` 照抄 Android 的 `& 0xFFFFFF <= 0x060606`；占比放宽到 0.98 是躲 JPEG 振铃的零星亮点）。数出连续顶部黑行 `top` 与底部黑行 `bottom`。
- **判据**：`top + bottom === 0` 正常；`0 < top + bottom < 64` → **WARN**（疑似导出裁切错位/黑边）；`≥ 64` → `skip`（这是片门边框，正常现象）。
- ⚠️ **我们独有的坑**：`model/frameParams.ets:37-53 FrameParams` 有 `overscan_active` 与 `date_imprint_active`。**`overscan_active === true` 时必须整条跳过判据 B**（片门边框本身就是接近黑的），否则每次带边框导出都误报；`date_imprint_active` 会把日期烧在下边，干扰 `bottom` → 同样跳过。

### 4.3 判据 C —— 结构自检（零成本，必须做）

在 `packBytes` 把字节拼完之后，用 `iccInject.ets:parseIccSegments` 同样的段 walk 走一遍**成品数组**，断言：

1. `SOF0/1/2` 的 `w/h` **等于** `pixelMap.getImageInfoSync().size`（抓 upscale 未生效）；
2. APP1 恰好 1 个，且 `0xA002/0xA003` 与 SOF 一致（抓 EXIF 写错尺寸——`upscalePixelMap` 之后最容易错）；
3. APP2 的 `seq/count` 完整（`1/1`）且总长等于 ICC 字节数（抓 ICC 被截断）；
4. 若 `exif` 非空但成品里没有 APP1 → `fail`（插到了错误位置或被后续写盘截断）。

成本：遍历几百字节头部，**< 1 ms**，能抓到"静默丢 ICC"这类真实事故。**建议默认开启**（不受调试开关限制），结论写日志。

### 4.4 报警写到哪里

| 去处 | 写法 | 用途 |
|---|---|---|
| 增量日志（**必有**） | `LogService.append(this.logPath, 'export-check', 'ratio=1.87 dx=4.21 dy=2.25 band=64x4000 ...')`；`skip` 也写一行并注明原因（`skip reason=overscan`） | `services/logService.ets` 的 `append(path, tag, detail)` 格式是 `[ms] tag: detail`，tag 自由字符串；日志导出（`services/logExportService`）能把它带出来 |
| 状态行（可选，推荐） | `ExportResult` 新增可选字段 `check?: string`（`exportService.ets:60`），`EditorVM.exportJpeg` 存进 `@Trace exportCheck: string`，导出结果面板小字显示，**不阻塞分享** | 用户能截屏反馈；比"报错弹窗"温和 |
| hilog | 不需要（ArkTS 侧已进日志文件） | — |

**开关**：判据 A/B 受 `AppStorage.get<boolean>('exportSelfCheck') ?? debug` 控制（默认关，调试/内测开）；判据 C 恒开。原因：A/B 依赖 `readPixels` 的 stride/region 语义，第一次上设备可能要调；而它只是"事后诊断"，不参与成片正确性。

### 4.5 单测怎么落

`exportMeta.ets` 全部是纯函数（`buildExifApp1` / `readJpegExif` / `parseExif` / `injectExif` / `inspectJpeg`），放 `app/entry/src/main/ets/model/` 后 `engine-ohos/tests/arkts/run.sh` 会自动拷成 `.ts` 编译跑（现成先例：`iccInject.test.mjs`）。用 **§3.3 的探针当"参照实现"**：测试里把 `buildExifApp1` 的产物拼成假 JPEG，再断言解析回来的 tag 值一致（round-trip）；再用手写的 `II`/`MM` 两套 fixture 覆盖 `readJpegExif`。

---

## 5. 风险

| 风险 | 评估 | 处置 |
|---|---|---|
| **破坏现有 ICC 注入** | **低**。`injectIcc` 只"插入"、不重排；APP1/APP2 各自独立段长；ICC 588 字节单块（< 65519）不需要分块。唯一硬约束是**顺序**：必须 `injectIcc` 先、`injectExif` 后（两者都返回新数组；写反会让 APP2 落到 APP0 之前，不致命但偏离现状、也让 `hasIcc` 的目视排查变乱）。`hasIcc` 幂等性不受影响。 | `packBytes` 里用一行注释钉住顺序；判据 C 断言 APP2 完整 |
| **`ImagePacker` 重排/丢弃段** | **低**。我们是**编码之后**才插段，`ImagePacker` 没有机会重排。注意 `encodeJpeg()`（`:390`，preview 用）**不走 `packBytes`**，缩略图天然没有 EXIF/ICC——这是有意的，别顺手改（否则每个项目的 `preview.jpg` 多 300 字节 × 50 个项目）。 | 不改 `encodeJpeg` |
| **APP0 缺失导致插错位置** | **低**。`injectExif` 检测 `FF D8 FF E0` 才跳过 APP0，否则退回 offset 2（对）。**未核实**我们的 `ImagePacker` 产物是否带 APP0——第一次导图看 `jpeg_probe.py` 的 `segments:` 行即可。 | Step 1 的验收命令就是看这一行 |
| **与 16bit TIFF / DI 冲突** | **无功能冲突**：`exportDiTiff` 走 native `write_tiff16`（`app/entry/src/main/cpp/di_writer.h:23`），与 JPEG 路径完全分离；`di_writer.h` 头注释明确"刻意不写 ICC(34675) 与 EXIF(34665)"（PRD 要求 DI 是线性中间片）。 | 保持现状。⚠️ 若将来给 TIFF 加 EXIF，`kFields = 11` 必须改，新 tag 必须插在升序位置（现为 256,257,258,259,262,273,277,278,279,284,339；34665 恰好在 339 之后，是**唯一"追加末尾"也合法的例外**） |
| **文件体积/内存** | **中**。EXIF +330 B 可忽略；若 Step 2 上 4:4:4，24MP q95 会从 ~8–15 MB 涨到 **~25–45 MB**：`packToFd` 的 JS 侧 `Uint8Array` 要占这么多，`fs.writeSync` 一次写 45 MB，`ExportResult.bytes` 展示值也变。 | 若上 4:4:4，同时把 `keepFileCopy` 默认关、考虑分块写 fd |
| **隐私泄露** | **低但必须守**。只写 §1.3 的 15 个 tag，绝不写 GPS(0x8825)/Artist(0x013B)/UserComment(0x9286)/缩略图(0x0201)。源解析只取 7 个字段，**不整段搬运源 APP1**（Android 的 allow-list 就是这个意思）。 | 单测加一条"产物字节里不得出现 `GPS` 关键字"的断言 |
| **时间字段语义错** | 低。`0x0132` 是**导出时刻**、`0x9003` 是**拍摄时刻**，不能混。源无拍摄时间 → 省略 `0x9003`，**不要**写空串或 `0000:00:00 00:00:00`（相册会显示 1970）。 | 单测覆盖 |
| **`readPixels` API 细节** | **中（唯一真正的不确定项）**。`PositionArea{ pixels, offset, stride, region: Region }` 的 `stride` 单位（字节 vs 像素）与 `Region.size` 确切字段名，SDK 里存在但语义**未核实**。 | Step 3 第一步：把 `getImageInfoSync()` 与一次 `readPixels` 的结果打进日志（`w/h/stride/首像素`），对一张已知图核对；若语义不符只改 `stride` 表达式，判据逻辑不变 |
| **自检误报拉低信任** | 中。片门/日期戳会让黑带判据误报（§4.2 已按 `overscan_active` 跳过）；极端构图（大面积天空）可能让 ratio 越界。 | 判据只写日志 + 非阻塞状态行，**永不 fail 导出**；`fail` 只留给判据 C（确定性错误） |

---

## 6. 三步拆分（可独立验收）

依赖：**Step 1 与 Step 3 互不依赖，Step 2 必须排在 Step 1 之后**（若 Step 2 决定走 libjpeg，会作废 Step 1 的 ArkTS 注入代码）。推荐执行顺序 **1 → 3 → 2(测量) →（必要时）2(改造)**。

### Step 1 — EXIF APP1 写入（P0）

| 项 | 内容 |
|---|---|
| **改哪些文件** | 新增 `app/entry/src/main/ets/model/exportMeta.ets`（`ExifFacts` / `parseExif` / `readJpegExif` / `readTiffExif` / `buildExifApp1` / `injectExif` / `hasExif`）；改 `app/entry/src/main/ets/services/exportService.ets:557-586`（`iccForExport` 结果同时喂 EXIF；`packBytes` 加 `exif` 参数；`packToFd`/`writeJpeg`/`saveJpeg`/`exportJpeg` 透传）；改 `app/entry/src/main/ets/services/projectStore.ets:34-53/176-188/206-222`（`Recipe.exif?` + 顺手补 `sourceBits`）；改 `app/entry/src/main/ets/viewmodels/EditorVM.ets:731-742`（`persistRecipeNow` 带上 `exif` 与 `sourceBits`）与 `:1840-1909`（导出时组装 `ExifFacts`，`Software` 用 `bundleManager.getBundleInfoForSelfSync`）；改 `app/entry/src/main/ets/services/imageService.ets`（`PreparedImage` 增 `exif?`，`prepareImage` 里解析 JPEG 前 1 KB，`prepareTiff` 里解析 TIFF 头）；新增 `engine-ohos/tests/arkts/exportMeta.test.mjs` |
| **验收命令** | ① `./engine-ohos/tests/arkts/run.sh` → `exportMeta` 全绿（round-trip、`II`/`MM` 两套 fixture、tag 升序断言、"无 GPS 关键字"断言）<br>② `hdc file recv /data/app/el2/100/base/com.latentfilm.app/haps/entry/files/exports ./qa_tmp/exifcheck` + `python qa_tmp/jpeg_probe.py qa_tmp/exifcheck/*.jpg` → 期望 `segments: APP0 \| APP1(Exif) \| APP2(ICC 1/1) \| DB…`，`EXIF:` 行含 `IFD0:Orientation=1`、`IFD0:Software='LATENT <ver> (HarmonyOS)'`、`Exif:ColorSpace=1`、`Exif:PixelXDimension=<成品宽>`<br>③ 相册长按"查看详情" / Windows 资源管理器"详细信息"能看到相机与拍摄时间（人工）<br>④ `encodeJpeg` 的 preview **不出现** APP1（探针对 `preview.jpg` 应无 `APP1`） |
| **人日** | **1.0–1.5**（EXIF 构造/解析各 ~0.3，链路透传 + 三处 `Recipe` 字面量 ~0.3，单测 0.3，设备验收 0.2） |

### Step 2 — 子采样测量 →（必要时）4:4:4（P0 测量 / P1 改造）

| 项 | 内容 |
|---|---|
| **改哪些文件** | 测量阶段：**只加** `qa_tmp/jpeg_probe.py`（§3.3 内容）+ 临时导出参数按钮（合并前删）。改造阶段（若走 libjpeg）：`third_party/libjpeg-turbo/`、`app/entry/src/main/cpp/CMakeLists.txt`、`engine-ohos/scripts/build-engine.sh`、新增 `app/entry/src/main/cpp/jpeg_writer.cpp`、`napi_init.cpp` 导出表（`Init` 在 `:1302` 附近）、`exportService.ets:569` 改分支 |
| **验收命令** | `python qa_tmp/jpeg_probe.py qa_tmp/exifcheck/*.jpg \| grep SOF` → 三条记录（q95 / q100 / Android 对照）。判据：`4:4:4` = 每分量 `1x1`。<br>若改造：同图前后对比 `4:4:4`、体积比（预期 2–3×）、`hdc shell "ls -l"` 写入耗时 |
| **人日** | 测量 **0.5**；A1（q=100 试探）**+0.1**；B（libjpeg 移植）**5–8**（含 x86_64 模拟器 ABI、`build-engine.sh` 串联、20 张样片回归） |

### Step 3 — 导出自我诊断（P1）

| 项 | 内容 |
|---|---|
| **改哪些文件** | `app/entry/src/main/ets/model/exportMeta.ets` 增 `inspectJpeg(bytes)`（判据 C）与 `inspectGeometry(pixelMap, opts)`（判据 A/B）；`app/entry/src/main/ets/services/exportService.ets:569` 末尾调 C、`:587` 之后调 A/B 并 `LogService.append(logPath,'export-check',...)`；`ExportResult`(`:60`) 增 `check?: string`；`viewmodels/EditorVM.ets:1840-1909` 接住并 `@Trace exportCheck`；`engine-ohos/tests/arkts/exportMeta.test.mjs` 加纯函数用例（合成 buffer，不需要设备） |
| **验收命令** | ① `./engine-ohos/tests/arkts/run.sh` → `inspectJpeg` 对"正常图 / 横向拉伸图 / ICC 截断图"三种合成 fixture 分别 `ok` / `WARN ratio=…` / `fail icc`<br>② 设备正常导一张 → 日志 `export-check: ok ratio=1.05 ...`；把 `upscaleToLongEdge` 设为与源相同再导 → 判据 C 仍 ok（`0xA002` == SOF）<br>③ 打开 `overscan_active` 导一张 → 必须 `export-check: skip reason=overscan`（不误报黑带）<br>④ `hdc shell hilog` 无异常；正常导出时 `ExportResult.check` 为空串 |
| **人日** | **0.5–1.0**（纯函数 0.3，`readPixels` 设备排错 0.3–0.5，接线 0.1） |

**合计**：Step 1 + Step 3 = **1.5–2.5 人日**（不含 4:4:4 改造）。与 `qa_tmp/report-android-port.md` §5 的 Sprint A（≈4 人日，含 #2 的 0.5 测量与更保守的测试时间）同量级。

---

## 15 行摘要

1. 我们的 JPEG 是 **Image Kit `ImagePacker` 在 ArkTS 侧编的**（`exportService.ets:393`），napi 只产 `.rgba`——EXIF 只能在编码后插段，native 侧插不了。
2. 唯一推荐插入点：`exportService.ets:569 packBytes()`，**先 `injectIcc` 后 `injectExif`**，一处改动覆盖图库 fd / filesDir 副本 / 直写三条落盘通道。
3. 段序必须 `APP0 → APP1(Exif) → APP2(ICC)`：`injectIcc` 的 offset 2 不能复用，要跳过 APP0（这与 Android libjpeg 产物布局一致）。
4. 要写 15 个 tag（`0x010F/0x0110/0x0112=1/0x0131/0x0132/0x8769` + `0x829A/0x829D/0x8827/0x9000/0x9003/0x920A/0xA001/0xA002/0xA003`），**按 tag 升序、偶数对齐、无 next IFD、ISO 用 SHORT**。
5. 绝不写 GPS/Artist/UserComment/缩略图；源图只取 7 个字段，不整段搬运源 APP1（Android 的 allow-list 意图）。
6. **Orientation 恒 1 在我们这里成立**——全仓无 geometry 参数，裁剪/缩放都是解码期烘像素（`imageService.ets:413-419`）。
7. **ColorSpace 只在 sRGB 时写 1**，与 `iccForExport()`（`:557`）同一判据；非 sRGB 时写 `0xFFFF` 且本来就不带 ICC。
8. 源 EXIF：JPEG 自己解析前 1 KB（`PropertyKey` 只有 8 个键，拿不到相机字段，Android 已踩同坑）；TIFF/DNG 复用同一套 IFD walker 读文件头（`tiff16_reader.cpp` 不读这些 tag）；**HEIF 拿不到**，只写最小集。
9. 元数据要过 `Recipe.exif?` 才能在项目重开后还在——**必须同时改三处字面量**；顺手修 `sourceBits` 在 `saveRecipe` 里被丢的现存 bug。
10. 4:4:4：`PackingOption` 无任何采样字段，默认值**未核实**；`qa_tmp/` 里 220+ 张系统截图全是 `id1 2x2` = 4:2:0，但**必须实测我们自己的导出图**。
11. 验证方式：把 §3.3 的 `jpeg_probe.py` 存到 `qa_tmp/`，`hdc file recv` 拉回产物后跑一遍，判据是每个分量 `(h,v)==(1,1)`。
12. 若确认 4:2:0：先试 `quality=100`（0.1 人日）；不行再自编 libjpeg-turbo 把编码搬进 native（5–8 人日、+0.5–1.2 MB/ABI）——NDK sysroot **没有 libjpeg**，必须 vendored。
13. 自检三判据：**C 结构自检**（零成本、恒开：SOF 尺寸 == pixelMap 尺寸、APP1 唯一、`0xA002` 一致、APP2 `seq/count` 完整）；**A X/Y 比值 0.35–3.0**（中间 64 行条带、`readPixels`）；**B 上下黑行**（阈值 `0x06`、占比 0.98，`overscan_active`/`date_imprint_active` 时跳过）。
14. 报警只写 `LogService.append(logPath,'export-check',…)` + 非阻塞的 `ExportResult.check`；**永远不让自检 fail 导出**（fail 只留给判据 C）。
15. 拆分：Step 1 EXIF（1.0–1.5 人日）、Step 3 自检（0.5–1.0）、Step 2 子采样（0.5 测 / 5–8 改）；顺序 **1 → 3 → 2**，因为 Step 2 若走 libjpeg 会作废 Step 1 的 ArkTS 注入代码。
