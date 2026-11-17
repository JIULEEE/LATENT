# 131 · EXIF 写入与水印（Sprint C1-b）

> 版本行：服务层先行，UI 开关下一轮接入。默认关闭，升级用户行为不变。
> 涉及文件：`app/entry/src/main/ets/services/exifInject.ets`（新）、
> `app/entry/src/main/ets/services/watermark.ets`（新）、
> `app/entry/src/main/ets/services/exportService.ets`、`model/iccInject.ets`（兼容改动）。

---

## 1 目标与边界

| 项 | 本轮做 | 本轮不做 |
|---|---|---|
| JPEG EXIF | 手写 APP1，含机身/镜头/拍摄参数 | 不引 exif-js / piexif 等三方库 |
| TIFF EXIF | IFD0 的 Make/Model/Software/DateTime 四个 ASCII tag | 不改 TIFF 现有条目顺序、不重写写盘器 |
| 水印 | 服务层 + preferences + 导出时绘制 | 设置面板 / 导出面板的 UI 开关 |
| 预览 | 不显示水印 | 编辑画布不叠水印 |

硬约束：
- **读不到就不写**。源图没有的曝光/光圈/ISO/焦距一律留空，不用默认值冒充拍摄参数。
- 水印只改 **PixelMap 副本**，原图与预览像素不动。
- 只在单张 JPEG 与 16bit TIFF 上做；DI 的 `.tif` 只写 EXIF tag（沿用 `di_writer.h` 现有实现）。

---

## 2 JPEG APP1(Exif) 结构

段序（`injectExif` + `injectMetadata` 协作后的最终顺序）：

```
FF D8                  SOI
FF E0 <len> "JFIF\0"   APP0（原图已有，原样保留）
FF E1 <len> "Exif\0\0" APP1（本模块写入）
FF E2 <len> "ICC_PROFILE\0" seq/count + profile   APP2（iccInject 写入，可多段）
...                    其它段（原样保留）
<entropy data> FF D9   图像数据与 EOI
```

- `<len>` 是 **2 字节大端**，值 = 2（长度字段自身）+ 载荷长度。
  APP1 载荷 = `Exif\0\0`(6) + TIFF 块，所以 `len = 2 + 6 + tiff.length`。
- APP2 的 `<len>` 同样口径：`2 + 12(ICC_PROFILE\0) + 2(seq/count) + 分片长度`。
- `injectExif` 幂等：先删除旧 `APP1/Exif`，再在 APP0 之后插入新段；重复调用字节长度不变。
- `model/iccInject.injectMetadata(jpeg, icc, exif)` 在 `exif === null` 时**保留已有 APP1**
  （v0.48 改动），否则 `injectExif → injectMetadata` 的链路会把刚写好的 EXIF 删掉。

### 2.1 TIFF 头

```
49 49 2A 00 08 00 00 00
II  42   IFD0 offset = 8（小端）
```

### 2.2 0th IFD

| Tag | 名称 | 类型 | 写入规则 |
|---|---|---|---|
| 0x010E | ImageDescription | ASCII | 胶片 / 相纸 / 画幅（导出链生成） |
| 0x010F | Make | ASCII | 固定 `HUAWEI` |
| 0x0110 | Model | ASCII | 源图 Model；读不到回落 `HUAWEI` |
| 0x0112 | Orientation | SHORT | 1（左上原点） |
| 0x011A | XResolution | RATIONAL | 72/1 |
| 0x011B | YResolution | RATIONAL | 72/1 |
| 0x0128 | ResolutionUnit | SHORT | 2（英寸） |
| 0x0131 | Software | ASCII | 固定 `LATENT 0.48` |
| 0x0132 | DateTime | ASCII | `YYYY:MM:DD HH:MM:SS`；源拍摄时间，缺失用导出时刻 |
| 0x8769 | ExifIFDPointer | LONG | 指向 Exif 子 IFD |

### 2.3 Exif 子 IFD

| Tag | 名称 | 类型 | 写入规则 |
|---|---|---|---|
| 0x829A | ExposureTime | RATIONAL | 源图 `ExposureTime`，如 `1/125` |
| 0x829D | FNumber | RATIONAL | 源图 `FNumber`，如 `18/10` = f/1.8 |
| 0x8827 | ISOSpeedRatings | SHORT | 源图 ISO |
| 0x9003 | DateTimeOriginal | ASCII | 源图 `DateTimeOriginal`，格式同上 |
| 0x920A | FocalLength | RATIONAL | 源图焦距，如 `70/10` = 7mm |
| 0x9286 | UserComment | UNDEFINED | 8 字节头 `ASCII\0\0\0` + UTF-8 正文（渲染耗时/档位） |
| 0xA001 | ColorSpace | SHORT | 1（sRGB） |
| 0xA002 | PixelXDimension | LONG | 导出宽 |
| 0xA003 | PixelYDimension | LONG | 导出高 |

- 值 ≤ 4 字节内联在条目里，否则写相对 TIFF 头的偏移；偏移区按 2 字节对齐。
- 条目按 tag 升序写入（EXIF 规范要求）。
- ASCII 值必须 NUL 结尾；文本内的 NUL 会被替换成空格。

### 2.4 源图读取

`readExifFromSource(uri)` 用 `image.createImageSource(uri)` +
`getImageProperties([...])` 一次读取，字段映射：

| EXIF 字段 | Image Kit PropertyKey |
|---|---|
| Make | `image.PropertyKey.MAKE` |
| Model | `image.PropertyKey.MODEL` |
| Software | `image.PropertyKey.SOFTWARE` |
| DateTimeOriginal | `image.PropertyKey.DATE_TIME_ORIGINAL` |
| ExposureTime | `image.PropertyKey.EXPOSURE_TIME` |
| FNumber | `image.PropertyKey.F_NUMBER` |
| ISO | `image.PropertyKey.ISO_SPEED_RATINGS` |
| FocalLength | `image.PropertyKey.FOCAL_LENGTH` |
| 像素尺寸 | `PIXEL_X_DIMENSION` / `PIXEL_Y_DIMENSION` |
| 描述 | `IMAGE_DESCRIPTION` |

任何一步抛错都返回空字段（`{make:'', model:'', software:''}`），不阻断导出。
`parseRational` 支持 `1/125`、`0.008`、`4.5`；非法值返回 `undefined`，对应 tag 不写。

---

## 3 16bit TIFF 的四个 ASCII tag

`app/entry/src/main/cpp/di_writer.h` 的 `write_tiff16(..., meta, ...)` 已有 Meta 支持，
本轮只补验证用例，不改条目顺序：

| Tag | 名称 | 写入值 |
|---|---|---|
| 0x010F (271) | Make | `LATENT` |
| 0x0110 (272) | Model | `潜影`（UTF-8） |
| 0x0131 (305) | Software | `潜影 v<versionName>`（取不到包信息时 `潜影`） |
| 0x0132 (306) | DateTime | 导出时刻 `YYYY:MM:DD HH:MM:SS` |

`engine-ohos/tests/di_encode_kernel/main.cpp` 新增「四个 ASCII tag 同时可读回」的最小用例：
类型必须为 2、count ≥ 1、内容非空。原有断言（271/272/305/306、子 IFD 36867/40961）
保持不动，DI 的 `.tif` 因此也自动带这四个 tag。

---

## 4 水印

### 4.1 参数与存储

```ts
interface WatermarkOptions {
  enabled: boolean;                 // 默认 false
  text: string;                     // 默认 'LATENT'
  position: 'br' | 'bl' | 'tr' | 'tl'; // 默认 'br'
  size: 'sm' | 'md' | 'lg';         // 默认 'md'
  opacity: number;                  // 0..1，默认 0.85
}
```

- preferences 库：`latent_export`，键 `watermark`，值为整条 JSON。
- `loadWatermark` / `saveWatermark`：读坏 / 缺失 / 非法字段全部回落默认；`enabled` 只认 `true`。
- `sanitizeWatermark`：非法 position/size 回落默认，opacity 夹到 0..1，空文本回落 `LATENT`。

### 4.2 绘制规则

| 项 | 规则 |
|---|---|
| 字号 | 短边 × 2.5% / 3.5% / 5.0%（sm/md/lg），下限 12px |
| 边距 | 短边 × 3%，下限 1px |
| 锚点 | `br` → 右下、`bl` → 左下、`tr` → 右上、`tl` → 左上 |
| 颜色 | 填充 `#FFFFFF`，描边 `#000000` |
| 描边宽度 | 1px 基准，按字号 6% 等比放大（`max(1, round(fontSize*0.06))`），避免 4K 图上 1px 被缩放吃掉 |
| 透明度 | `globalAlpha = opacity`，文字与描边共用 |
| 字体 | `HarmonyOS Sans`（系统默认字体族） |
| 像素 | `OffscreenCanvas(w,h)` + `drawImage(pixelMap)` 到副本，再 `getPixelMap()` 返回 |

`applyWatermark` 在 `enabled === false` 时原样返回入参（调用方不要重复 release）；
开启时返回新 PixelMap，调用方负责 release 副本。

### 4.3 与导出链的接线

```
渲染/上采样 → PixelMap
      ↓  applyWatermark（像素层，仅 JPEG）
      ↓  encodeJpeg444 / ImagePacker
      ↓  injectExif（字节层，APP1）
      ↓  injectMetadata(icc, exif=null)（APP2，保留 APP1）
      ↓  写 fd / 文件
```

- 水印必须在编码前；EXIF/ICC 在编码后。
- `exportJpeg` 只在单张 JPEG 分支做水印；TIFF / DI 分支不经过 `applyWatermark`。
- 源图路径由 `EditorVM` 的 `ExportSource.sourceUri` 传入（`sourceFilePath()`）；
  指向的是重新编码过的 `source.jpg` 时读不到原始 EXIF，此时机型回落 `HUAWEI`、
  拍摄参数不写——这是已知限制，见 §6。

---

## 5 验证方法

### 5.1 JPEG（宿主）

```bash
bash engine-ohos/tests/arkts/run.sh
# 内部执行 exifInject.test.mjs：
#  - APP1 紧跟 APP0、长度字段 = 2+6+TIFF
#  - 0th/子 IFD 回读 Make/Model/Software/DateTimeOriginal/曝光/光圈/ISO/焦距/尺寸/UserComment
#  - 幂等、缺字段不写、非 JPEG 原样返回
#  - injectExif → injectMetadata(icc, null) 后 APP1 仍在、APP2 内容逐字节一致
```

实测（v0.48 宿主）：

```
app1_at 20  segLen 452  tiffLen 444
Make HUAWEI
Model HUAWEI Mate 60 Pro
Software LATENT 0.48
DateTime 2026:11:06 09:30:00
DateTimeOriginal 2026:11:06 09:30:00
ISO 400  ColorSpace 1
tags 10e 10f 110 112 11a 11b 128 131 132 8769 829a 829d 8827 9003 920a 9286 a001 a002 a003
```

hexdump（APP0 → APP1 起点）：

```
00000000: ffd8 ffe0 0010 4a46 4946 0001 0100 0001  ......JFIF......
00000010: 0001 0000 ffe1 01c4 4578 6966 0000 4949  ........Exif..II
00000020: 2a00 0800 0000 0a00 0e01 0200 2700 0000  *...........'...
00000030: 8600 0000 0f01 0200 0700 0000 ae00 0000  ................
00000040: 1001 0200 1300 0000 b600 0000 1201 0300  ................
00000050: 0100 0000 0100 0000 1a01 0500 0100 0000  ................
```

`FF E1 01 C4`：APP1 长度 452 = 2 + 6 + 444，与解析出的 TIFF 长度一致。

### 5.2 TIFF（宿主）

```bash
bash engine-ohos/tests/di_encode_kernel/run.sh
# PASS 16bit TIFF EXIF tags (v0.33.0)  checks=23 fails=0
# 新增：ASCII tag Make/Model/Software/DateTime readable（4 条）
bash engine-ohos/tests/tiff16_reader/run.sh
# 结果：159 passed, 0 failed
```

### 5.3 水印像素（宿主）

ArkTS 的 `OffscreenCanvas` 只在设备运行时可用，宿主用 Pillow 按同一套参数复现：

```bash
python engine-ohos/tests/arkts/watermark_pixels.py
```

200×200 纯白图、`text=LATENT`、`pos=br`、`size=lg`、margin=6、font=12、stroke=1：

| 区域（60×60） | 灰度均值 |
|---|---|
| 左上 | 255.00 |
| 右上 | 255.00 |
| 左下 | 255.00 |
| **右下** | **238.17** |

其它三角平均 255.00，右下角下降 16.83（6.6%），区域内最小像素 0（黑描边存在）。
样例图：`engine-ohos/tests/arkts/watermark_200x200_br.png`。

---

## 6 未做项 / 已知限制

1. 设置页与导出面板的水印开关（下一轮 UI 代理）。
2. 编辑预览不显示水印（按需求刻意不做）。
3. ~~`source.jpg` 是导入时重新编码的副本，可能没有原始 EXIF；原图 uri 未保留。~~
   v0.49.0 已在导入时把 APP1 关键字段存进 `recipe.json.sourceExif`，并记录
   `sourceUri`；仅对旧项目（无这两个键）仍按副本读取/回落。
4. 水印字体固定 `HarmonyOS Sans`，不支持字号/颜色/描边自定义。
5. 未构建 HAP（本轮约束），ArkTS 编译由收口代理统一验证。
6. 未更新 `doc/05-开发文档/45-FR实现对照表.md` 与路线图版本行（版本号单一写入者规则）。

---

## 7 源图 EXIF 保留（v0.49.0）

### 7.1 为什么加

v0.48 及以前只保存 `source.jpg`（导入时重新编码的副本），原始 APP1 已经丢了。
导出时再按 `sourceUri` 去读，读到的是副本，光圈/快门/ISO/镜头/拍摄时间全为空，
只能回落 `Make=HUAWEI`。v0.49.0 改为**导入时读一次、存进 recipe.json、导出时优先用存下的值**。

### 7.2 字段与存储

`app/entry/src/main/ets/services/exifReader.ets` 自写 JPEG APP1/TIFF IFD 解析器
（不引三方库），只读 0th IFD + Exif 子 IFD：

| tag | 字段 | 存储类型 | 示例 |
|---|---|---|---|
| 271 | Make | string | `FUJIFILM` |
| 272 | Model | string | `X-T5` |
| 36867 | DateTimeOriginal | string | `2026:11:08 19:20:30` |
| 33434 | ExposureTime | string（有理数文本） | `1/250` |
| 33437 | FNumber | string（十进制文本） | `1.8` |
| 34855 | ISOSpeedRatings | number | `400` |
| 37386 | FocalLength | string（十进制文本） | `35` |
| 42036 | LensModel | string | `XF 35mmF1.4 R` |

`projectStore.Recipe` 新增：

```ts
sourceExif?: SourceExif;
sourceUri?: string;   // 原图 uri，仅记录不复制
```

旧 `recipe.json` 没有这两个键时 `readRecipe` 直接得到 `undefined`，不报错；
导出链按「`sourceExif` → `sourceUri` 实时读 → 默认值」三级回落。

### 7.3 写入链路

- JPEG：`exifMetaFromSource(source, base)` 把 `SourceExif` 映射为 `ExifMeta`，
  `buildExifTiff` 的 `Make` 改为 `meta.make` 优先、空串回落 `HUAWEI`；
  新增 `LensModel(42036)`，曝光/光圈/ISO/焦距沿用原有 tag。
- TIFF：`app/entry/src/main/cpp/di_writer.h` 的 `Meta` 增加
  `exposure_time/f_number/iso/focal_length/lens_model`，Exif 子 IFD 在有值时
  按 tag 升序追加 33434/33437/34855/37386/42036；无值时仍写旧的 2 条目，
  保证既有字节断言不变。
- NAPI 边界：`renderDI` 的竖线串从 5 段扩到 10 段，旧调用少传的段按空串处理。

### 7.4 实测

样张 `app/entry/src/main/resources/rawfile/sample/default_scene.jpg`（422653 字节）：

```json
{}
```

该样张本身没有 APP1/Exif 段，解析器如实返回空对象，导入时不会写 `sourceExif`。
完整 EXIF 的解析结果由 `engine-ohos/tests/arkts/exif_reader.test.mjs` 的
手工字节样本覆盖（8 项断言）。

### 7.5 验收

```bash
bash engine-ohos/tests/arkts/run.sh
# exifReader: 8 项通过；exifInject: 10 passed

bash engine-ohos/tests/di_encode_kernel/run.sh
# PASS 16bit TIFF source EXIF tags (v0.49.0) checks=14 fails=0
# ==> 2039 项断言，0 项失败
```
