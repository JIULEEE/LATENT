# 报告 · Sprint C1-b：EXIF 写入 + 水印

日期：2026-11-08
范围：JPEG EXIF（APP1）、16bit TIFF 四个 ASCII tag 验证、导出水印服务层。
未构建 HAP、未写 `app/AppScope/app.json5`、未动 `S2Editor.ets` / `S1Home.ets` / `presetService.ets`。

---

## 1 改动文件清单

### 新增

| 文件 | 内容 |
|---|---|
| `app/entry/src/main/ets/services/exifInject.ets` | 手写 APP1：0th IFD + Exif 子 IFD；`injectExif` / `readExifFromSource` / 回读解析器 |
| `app/entry/src/main/ets/services/watermark.ets` | 参数/偏好、`watermarkLayout` 纯函数、`applyWatermark`（OffscreenCanvas 副本） |
| `engine-ohos/tests/arkts/exifInject.test.mjs` | 10 项：段序、长度、字段回读、幂等、缺字段、与 ICC 协作、非 JPEG、有理数解析 |
| `engine-ohos/tests/arkts/watermark.test.mjs` | 8 项：参数清洗、四角锚点、3% 边距、字号比例、退化输入 |
| `engine-ohos/tests/arkts/watermark_pixels.py` | 200×200 白图 + 黑描边白字的区域均值对比（Pillow 复现绘制规则） |
| `doc/05-开发文档/131-EXIF与水印.md` | APP1 结构、字段表、TIFF tag 表、水印规则、验证方法 |

### 修改

| 文件 | 改动 |
|---|---|
| `app/entry/src/main/ets/model/iccInject.ets` | `injectMetadata` 在 `exif === null` 时保留旧 APP1（并放回 APP0 之后、APP2 之前），避免 ICC 写入删掉刚写的 EXIF |
| `app/entry/src/main/ets/services/exportService.ets` | ① import `injectExif` / `readExifFromSource` / `applyWatermark` / `loadWatermark`；② `ExportSource` 加 `sourceUri?`；③ JPEG 分支编码前加水印、EXIF 改 `buildExifMeta`（读源图、Make=HUAWEI、Software=LATENT 0.48）；④ `packBytes` 改为 `injectExif → injectMetadata(icc, null)`；⑤ 签名链 `ExifInput → ExifMeta` |
| `app/entry/src/main/ets/viewmodels/EditorVM.ets` | `ExportSource` 传 `sourceUri: this.sourceFilePath()` |
| `engine-ohos/tests/di_encode_kernel/main.cpp` | 新增最小用例：四个 ASCII tag（271/272/305/306）类型=2、count≥1、内容非空 |
| `engine-ohos/tests/arkts/run.sh` | 复制 services 的 exifInject/watermark（去掉 `@kit.*` import）并执行两个新测试 |

---

## 2 验证输出（原文）

### 2.1 `bash engine-ohos/tests/arkts/run.sh` → exit 0

```
==> node .build/iccInject.test.mjs
iccInject
  ✓ APP1(Exif) 在 APP0 之后、APP2 之前，且三段都能被扫描
  ✓ 字段回读：IFD0 里的 Make/Model/Software/ImageDescription(UTF-8)/Orientation/分辨率
  ✓ Exif 子 IFD：DateTimeOriginal / ColorSpace / 像素尺寸 / UserComment
  ✓ 幂等：注入两次不比一次长（旧 EXIF/ICC 被替换而不是叠加）
  18 passed

==> node .build/exifInject.test.mjs
exifInject
  ✓ isJpegBytes 认 SOI、拒 PNG
  ✓ APP1 紧跟 APP0，长度字段 = 2 + 6 + TIFF
  ✓ 0th IFD 回读：Make 强制 HUAWEI、Model/Software/DateTimeOriginal 正确
  ✓ Exif 子 IFD 回读：曝光/光圈/ISO/焦距/DateTimeOriginal/像素尺寸/UserComment
  ✓ 缺字段不写：只有 make/model/software 时 0th IFD 无 DateTime、子 IFD 无曝光
  ✓ 幂等：重复 injectExif 只有一个 APP1，字节长度不变
  ✓ 与 ICC 协作：injectExif → injectMetadata(icc, null) 保留 APP1，APP2 内容一致
  ✓ 非 JPEG 原样返回（引用相同）
  ✓ parseRational 支持 1/125、0.008、4.5
  ✓ buildExifTiff 是合法 TIFF 头（II + 42 + IFD0 偏移）
exifInject: 10 passed

==> node .build/watermark.test.mjs
watermark
  ✓ 默认关闭、右下角、中号、LATENT
  ✓ sanitize：null / 非法 position / 非法 size / 空文本 / 越界 opacity
  ✓ 200×200 md：短边 3% = 6px 边距，字号不低于 12
  ✓ 四角锚点：br/bl/tr/tl 分别贴对应边
  ✓ 6000×4000 md：字号 140、边距 120、右下角 (5880, 3880)
  ✓ 竖图 4000×6000 tr：短边取宽，x=3880 / y=120
  ✓ 字号 sm < md < lg，同一张图单调递增
  ✓ 1×1 退化输入不产生 0/负坐标
watermark: 8 passed
```

`run.sh` 共 19 个测试文件，全部 exit 0（含 `preset_test.mjs` 27 项、`gradeParams` 83 项、
`renderLifecycle` 52 项等既有套件）。

### 2.2 JPEG 字段回读 + hexdump

```
total 478
app1_at 20 segLen 452 tiffLen 444
Make HUAWEI
Model HUAWEI Mate 60 Pro
Software LATENT 0.48
DateTime 2026:11:06 09:30:00
DateTimeOriginal 2026:11:06 09:30:00
ISO 400 ColorSpace 1
tags 10e 10f 110 112 11a 11b 128 131 132 8769 829a 829d 8827 9003 920a 9286 a001 a002 a003
```

```
00000000: ffd8 ffe0 0010 4a46 4946 0001 0100 0001  ......JFIF......
00000010: 0001 0000 ffe1 01c4 4578 6966 0000 4949  ........Exif..II
00000020: 2a00 0800 0000 0a00 0e01 0200 2700 0000  *...........'...
00000030: 8600 0000 0f01 0200 0700 0000 ae00 0000  ................
00000040: 1001 0200 1300 0000 b600 0000 1201 0300  ................
00000050: 0100 0000 0100 0000 1a01 0500 0100 0000  ................
```

`FF E1 01 C4` → APP1 长度 452 = 2 + 6 + 444，与 `exifTiffOf` 解析出的 TIFF 长度一致。
样例文件：`qa_tmp/sample-exif.jpg`。

### 2.3 TIFF 单测

```
bash engine-ohos/tests/di_encode_kernel/run.sh
...
PASS 16bit TIFF header (writer)                           checks=   24 fails=0 bytes=230
PASS 16bit TIFF EXIF tags (v0.33.0)                       checks=   23 fails=0 bytes=520
PASS linear DI tagging + streaming identity (FR-103)      checks=   27 fails=0
==> 2025 项断言，0 项失败
```

新增的 4 条 ASCII 断言包含在 `PASS 16bit TIFF EXIF tags` 里（checks 由 19 → 23）。

```
bash engine-ohos/tests/tiff16_reader/run.sh
== 结果：159 passed, 0 failed
```

### 2.4 水印像素

```
python engine-ohos/tests/arkts/watermark_pixels.py
watermark pixels (200x200, white bg, text='LATENT', pos=br, size=lg)
  margin=6 font=12 stroke=1 anchor=(194,194)
  region tl mean =  255.00
  region tr mean =  255.00
  region bl mean =  255.00
  region br mean =  238.17
  other-region mean = 255.00, br drop = 16.83 (6.6%)
  br min pixel = 0
  sample saved: engine-ohos/tests/arkts/watermark_200x200_br.png
PASS
```

说明：宿主没有 ArkTS Canvas，此脚本按 `watermark.ets` 的同一套几何参数（3% 边距、
短边 5% 字号、白字 + 1px 黑描边）在 Pillow 里复现，验证规则本身；ArkTS 运行时绘制
仍需真机/模拟器补验。

### 2.5 其它门禁

```
python engine-ohos/scripts/check-invisibles.py .   → exit 0（没有不可见字符）
python engine-ohos/scripts/check-fr-table.py       → exit 0（176 个引用，问题 0）
python engine-ohos/scripts/check-ui-compliance.py  → RESULT: PASS（44 处图标，FAIL 0）
```

---

## 3 未做项

1. **未构建 HAP**（本轮约束：另两个代理在跑配方内核与说明页，避免构建锁/版本号冲突）。
   因此 `exifInject.ets` / `watermark.ets` / `exportService.ets` 的 ArkTS 编译只做了人工检查，
   未过 hvigor。收口代理需补 `build-hap.sh --app`。
2. **未做 UI 开关**：设置页「水印」面板、导出面板的水印选项（下一轮 UI 代理）。
   本轮服务层默认 `enabled=false`，导出行为与升级前一致。
3. **未更新** `doc/05-开发文档/45-FR实现对照表.md`、`doc/00-项目总览与路线图.md` 版本行
   （`app.json5` 版本号单一写入者规则，交由收口代理）。
4. **原图 EXIF 可能读不到**：`source.jpg` 是导入时重新编码的副本，且项目未保存原图 uri；
   读不到时机型回落 `HUAWEI`、拍摄参数不写。要根治需项目元数据保存原图 uri（下一轮）。
5. 水印字体固定 `HarmonyOS Sans`，不支持自定义颜色/字体/字号。
6. 水印绘制未在真机验证（模拟器无 Vulkan，但 Canvas 可用；仍需真机看观感与性能）。

---

## 4 结论（末 6 行）

1. JPEG APP1：可解析。`FF E1 01 C4`，长度 452 = 2+6+444，`Make=HUAWEI`、`Model=HUAWEI Mate 60 Pro`、`Software=LATENT 0.48`、`DateTimeOriginal=2026:11:06 09:30:00` 全部回读成功。
2. APP1/APP2 顺序正确且 ICC 逐字节保留；`injectExif → injectMetadata(icc, null)` 不丢 EXIF。
3. TIFF 四个 ASCII tag：可读回（271/272/305/306，类型 2、非空），`di_encode_kernel` 2025 项断言 0 失败。
4. `tiff16_reader`：159 passed, 0 failed。
5. 水印区域对比：右下 238.17 vs 其它三角 255.00，下降 16.83（6.6%），区域内最小像素 0。
6. 单测：`run.sh` 19 个测试文件全绿（exit 0），其中新增 `exifInject` 10 项、`watermark` 8 项，`iccInject` 回归 18 项全过。
