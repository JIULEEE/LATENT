# 源图 EXIF 保留（v0.49.0）

## 现象

`services/exifInject.ets` 之前只能写死 `Make=HUAWEI`、`Software=LATENT`、导出时刻；
`source.jpg` 是导入时重新编码的副本，原始光圈/快门/ISO/镜头/拍摄时间全部丢失。
`qa_tmp/report-exif-watermark.md` 已把「原图 uri 未保留」记为遗留。

## 改法

| 文件 | 改动 |
|---|---|
| `app/entry/src/main/ets/services/exifReader.ets`（新） | 自写 JPEG APP1 / TIFF IFD 解析器，只读 0th IFD + Exif 子 IFD，约 300 行，不引三方库 |
| `app/entry/src/main/ets/services/imageService.ets` | 新增 `readSourceExif(uri)`：`fs` 读前 256 KB → 解析器；失败返回 `{}` |
| `app/entry/src/main/ets/services/projectStore.ets` | `Recipe` 增加 `sourceExif?: SourceExif`、`sourceUri?: string`；`createProject` / `saveRecipe` 两处透传 |
| `app/entry/src/main/ets/pages/S1Home.ets` | `Imported` 增加源图字段；四条导入路径（相册多选 / 文件 / RAW / 外部分享）写入项目 |
| `app/entry/src/main/ets/viewmodels/EditorVM.ets` | `applyRecipe` 恢复 `sourceExif/sourceUri`；`exportJpeg` 传给 `ExportSource`；`exportDiTiff` 传 TIFF 分支 |
| `app/entry/src/main/ets/services/exportService.ets` | `ExportSource.sourceExif` 优先于实时读取；JPEG 写真 Make/Model/LensModel；TIFF 元数据串扩到 10 段 |
| `app/entry/src/main/ets/services/exifInject.ets` | `ExifMeta.lensModel`；`buildExifTiff` 的 Make 改为真实值优先；新增 `exifMetaFromSource`；写 tag 42036 |
| `app/entry/src/main/cpp/di_writer.h` | `Meta` 增加 5 个源图字段；Exif 子 IFD 动态追加 33434/33437/34855/37386/42036，无值时保持旧 2 条目 |
| `app/entry/src/main/cpp/napi_init.cpp` | `renderDI` 竖线串 5 段 → 10 段，旧调用兼容 |
| `engine-ohos/tests/arkts/exif_reader.test.mjs`（新） | 5 个手工 JPEG 头样本 + 3 条辅助断言，共 8 项 |
| `engine-ohos/tests/arkts/run.sh` | 拷贝 `exifReader.ets`，修正 import 扩展名，纳入新测试 |
| `engine-ohos/tests/arkts/exifInject.test.mjs` | Make 断言改为真实值；补 LensModel 回读 |
| `engine-ohos/tests/di_encode_kernel/main.cpp` | 新增 `tiff_source_exif_test`：14 条断言读回 7 条目子 IFD |
| `doc/05-开发文档/131-EXIF与水印.md` | 追加 §7「源图 EXIF 保留」，更新遗留 #3 |

## 解析器字段表

| tag | 字段 | 读取类型 | 输出示例 |
|---|---|---|---|
| 271 | Make | ASCII | `FUJIFILM` |
| 272 | Model | ASCII | `X-T5` |
| 36867 | DateTimeOriginal | ASCII | `2026:11:08 19:20:30` |
| 33434 | ExposureTime | RATIONAL | `1/250`（约分后） |
| 33437 | FNumber | RATIONAL | `1.8`（十进制文本） |
| 34855 | ISOSpeedRatings | SHORT/LONG | `400` |
| 37386 | FocalLength | RATIONAL | `35`（十进制文本） |
| 42036 | LensModel | ASCII | `XF 35mmF1.4 R` |

非 JPEG、无 APP1、TIFF magic 错误、截断 IFD 都返回 `{}`，不抛错。
`sourceExifHasData()` 决定空对象不写进 `recipe.json`。

## 样本实测

`app/entry/src/main/resources/rawfile/sample/default_scene.jpg`（422653 字节，SOI `FF D8`）：

```json
{}
```

该样张没有 APP1/Exif 段，解析器如实返回空对象；导入时不会写 `sourceExif`，
导出时按旧逻辑回落。完整字段的读回由手工字节样本证明：

```
exifReader: 8 项通过
```

样本覆盖：完整 EXIF、只有 Make、无 APP1、损坏 APP1、大端 TIFF。

## TIFF tag 读回证据

`engine-ohos/tests/di_encode_kernel/run.sh`：

```
PASS 16bit TIFF source EXIF tags (v0.49.0) checks=14 fails=0 bytes=578
==> 2039 项断言，0 项失败
```

断言内容：
- IFD0 仍为 22 个 tag（21 + 线性 TransferFunction），Make/Model 为真实值；
- Exif 子 IFD 7 条目；
- 33434 = 1/250、33437 = 18/10、34855 = 400、37386 = 35/1；
- 36867 与 DateTime 同串，42036 = `XF 35mmF1.4 R`；
- 40961 = 0xFFFF（线性 DI）。

无源图参数时仍走旧 2 条目子 IFD，`tiff_meta_test` 的 21 fields / 2 entries /
sha256 断言未变。

## 旧项目兼容

- `Recipe.sourceExif` / `sourceUri` 均为可选；`readRecipe` 直接 `JSON.parse`，
  缺键得到 `undefined`，不报错、不补默认拍摄参数。
- 导入新项目才写这两个键；`EditorVM.currentRecipe()` 会把它们带回，`saveRecipe`
  重写时原样保留，改参数触发的防抖保存不会冲掉，批量套配方也不会。
- 导出回落顺序：`sourceExif` → `sourceUri` 实时读 → `Make=HUAWEI` / 不写拍摄参数。
- `applyRecipe` 只在 recipe 显式带键时覆盖，套用外部预设不会清空当前项目源图信息。

## 门禁

```
bash engine-ohos/tests/arkts/run.sh            # 全绿；exifReader 8 项、exifInject 10 项
bash engine-ohos/tests/di_encode_kernel/run.sh # 2039 项断言，0 失败
python engine-ohos/scripts/check-ui-compliance.py # FAIL 0 · RESULT: PASS
python engine-ohos/scripts/check-invisibles.py .  # 没有不可见字符
```

未构建 HAP、未安装、未改 `app/AppScope/app.json5`。

## 遗留

1. 样张 `default_scene.jpg` 本身无 EXIF，真实机型参数需真机导入相册照片复验。
2. TIFF 分支只在有 `sourceExif` 时写新 tag；旧项目/无 EXIF 项目仍无拍摄参数。
3. 批量导出 `services/batchExport.ets` 按约束未改，仍只传 `sourceUri`（重新编码副本）。
