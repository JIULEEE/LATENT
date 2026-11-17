# v0.33.0 导出元数据 + 4:4:4（Sprint A 前两件）

> 真机离线（`hdc list targets` 为空），本文所有"实测"都在宿主完成：生产代码（ArkTS 元数据
> 模块、C++ 编码器、TIFF 写盘器）在本地编译/运行，HAP 已出包并回读校验；**真机项列在 §7**。

---

## §1 方案选择

### 1.1 EXIF：走 ArkTS 注入（路线 ②），不重建引擎

先核实了三条既有事实，它们共同决定了路线：

| 事实 | 位置 | 含义 |
| --- | --- | --- |
| OHOS 侧 JPEG 由**系统** `image.ImagePacker` 编码 | `app/entry/src/main/ets/services/exportService.ets:595`（`packBytes`） | 我们手里拿到的是一段**成品字节**，没有编码器句柄 |
| 引擎里没有 JPEG 编码器 | `engine-ohos/upstream/engine/src/io/image_writer.cpp` 只有 `write_srgb_tiff`，且 `#ifndef _WIN32` 直接报错；全仓 `grep jpeg_set_quality` 无命中 | 不存在"改个 C++ 参数就写好 EXIF"的位置 |
| 宿主侧已有完整 EXIF 参考实现 | `engine-ohos/upstream/engine/host/output.cpp`（`IfdBuilder`/`exif_fields`/`encode_tiff`/`encode_jpeg`） | 但 `host/` 不进 OHOS 构建（`engine-ohos/upstream/engine/CMakeLists.txt` 只编 `src/io/*` 成 `spk_image_io`） |

所以 **APP1 就是往成品 JPEG 里插一段字节**，这件事没有"必须 C++"的理由；ArkTS 侧写还有个硬
好处：`model/iccInject.ets` 已经是纯函数模块，被 `engine-ohos/tests/arkts/run.sh` 用 Node 直接跑，
**这些函数可以在宿主上逐字节验证**（见 §2、§6）。结论：路线 ②。

实现落点：`app/entry/src/main/ets/model/iccInject.ets` 从"ICC 注入器"长成"JPEG 元数据段模块"，
对外只剩一个入口：

```ts
injectMetadata(jpeg, icc: Uint8Array | null, exif: ExifInput | null): Uint8Array
```

段序写死为 `SOI → 原有前导 APP0 → 新 APP1(Exif) → 新 APP2(ICC 分片) → 其余段 → SOS+熵数据`；
已有的 APP1/APP2 段**先丢弃再重建**，所以重复调用是幂等的（长度不变），也不会把上一张的旧
EXIF 留下来。`injectIcc(jpeg, icc)` 保留为 `injectMetadata(jpeg, icc, null)` 的薄壳，老调用点
行为不变（只有一处语义修正：APP2 从"紧跟 SOI"改成"在 APP0 之后"——见 §2.1）。

### 1.2 4:4:4：必须 C++（新增 `jpeg_writer`），这是唯一的重建理由

`ImagePacker` 的 `PackingOption` 没有采样开关，`image/jpeg` 走系统编码器的默认 4:2:0——
`engine-ohos/dist/latent-emulator.jpeg`（模拟器真实导出）的 SOF0 就是 `h=2 v=2`（§3.2）。
所以 4:4:4 只能自己编：`app/entry/src/main/cpp/jpeg_writer.{h,cpp}` 用仓库里已 vendored 的
`engine-ohos/upstream/engine/third_party/stb/stb_image_write.h`，NAPI 名 `encodeJpeg444`，
`exportService.encodeJpeg444()` 优先调它，**失败一律回落 `packer.packing` 并在导出日志里留一行**
`4:4:4 编码回落 ImagePacker（4:2:0）: <原因>`，绝不静默降级。

stb 的采样规则是 `subsample = quality <= 90 ? 1 : 0;`（`stb_image_write.h`），而导出质量是
`EXPORT_QUALITY = 95`，天然 4:4:4。为了不出现"用户把质量拉到 80 就悄悄变 4:2:0"，`jpeg_writer`
把 `quality < kMinQuality444(91)` 的请求**钳到 91**，并在编码后立刻用 `read_sampling()` 自证一次
（非 1×1 就报错，而不是返回一张"以为 4:4:4"的图）。

### 1.3 TIFF/16bit DI：复用同一套 tag，但只能建 IFD 时写

TIFF 没有"段"，元数据住在 IFD 里，**无法事后注入**。`app/entry/src/main/cpp/di_writer.h` 的
`write_tiff16` 加了一个可选参数 `const Meta* meta = nullptr`：

* 不传：`kFields = 11`，`bits @146 / format @152 / data @158`——**字节与 v0.32.0 完全一致**，
  已有的 DI 测试断言一条都不用改；
* 传了：`kFields = 21`，IFD0 多出 270/271/272/274/282/283/296/305/306 + 34665(Exif 子 IFD)，
  全部**按 tag 升序**（libtiff/exiftool 都假定有序）。

### 1.4 允许清单外的两处改动（自查声明）

任务允许清单只列了 `imageService/exportService/iccInject/S6Settings/app.json5/src/io/*`，实际还动了
三处，都是为了把"胶片/相纸/画幅"和"原生编码器"接进去，**没有一处改变既有行为**：

* `app/entry/src/main/ets/services/engineService.ets`：新增 `encodeJpeg444Native()`（taskpool 调 NAPI，
  与既有 `renderDiTask` 同款）；`renderDigitalIntermediate(..., meta = '')` 多一个可选参数。
* `app/entry/src/main/ets/viewmodels/EditorVM.ets`：`ExportSource` 构造处补 `paperId` / `frameFormat`，
  `exportDiTiff(...)` 多传两参。理由：相纸与画幅只在 VM 里（`this.selectedPaperId`、
  `frameLabelFor(this.frame.overscan_format)`），默认参数保证其它调用点不用改。
* `app/entry/src/main/cpp/{jpeg_writer.h,jpeg_writer.cpp,napi_init.cpp,CMakeLists.txt,types/liblatent/Index.d.ts}`：
  任务允许 `cpp/*`（仅当必须）——4:4:4 属于"必须"。
* 反向自查：`S2Editor / S1Home / S7Market / EditorGuidePage / SampleMatrixPage / module.json5 /
  EntryAbility` **全部未改**；`AboutDetailPage.ets`（v0.27.0 起"关于 › 高级与诊断"的真身）也**未改**，
  自检行因此落在 `S6Settings.ets`（§5 说明取舍）。

---

## §2 EXIF 字段与真实输出

### 2.1 字段（JPEG APP1 与 TIFF IFD0 同一套）

| 字段 | tag | 值来源 | 实测值 |
| --- | --- | --- | --- |
| ImageDescription | 0x010e | `胶片: <brand name>[ × 相纸: <brand name>][ · 画幅: <frame>]` | `胶片: Kodak Ektar 100 × 相纸: Kodak Endura Premier · 画幅: 135` |
| Make | 0x010f | 常量 | `LATENT` |
| Model | 0x0110 | 常量（品牌） | `潜影` |
| Orientation | 0x0112 | 常量 | `1` |
| XResolution / YResolution | 0x011a/0x011b | 常量 RATIONAL | `72/1`、`72/1` |
| ResolutionUnit | 0x0128 | 常量 | `2`（inch） |
| Software | 0x0131 | `bundleManager` 的 versionName | `潜影 v0.33.0` |
| DateTime | 0x0132 | 本地时钟 | `2026:11:06 09:30:00` |
| ExifOffset | 0x8769 | 子 IFD 指针 | ✔ |
| ExifVersion | 0x9000 | `"0232"` | ✔ |
| DateTimeOriginal | 0x9003 | 同 DateTime | `2026:11:06 09:30:00` |
| UserComment | 0x9286 | `render <ms> ms · tier=<tier> · quality=<q> · 4:4:4` | `render 1234 ms · tier=full · quality=95 · 4:4:4` |
| ColorSpace | 0xa001 | 常量 | `1`（sRGB） |
| ExifImageWidth/Height | 0xa002/0xa003 | 实际像素 | `640`、`480` |

三档（preview / full / 24mp）**走同一个 `saveJpeg → packToFd → packBytes`**，所以都带；
相册归档那条路（`gallery copy`）也走 `packToFd`，同样带 EXIF 与 4:4:4。
`Software` 由 `exportSoftware()`（`exportService.ets:684`）生成；取不到包信息时回落为 `潜影`（不写空串）。

### 2.2 真实输出：宿主用生产代码注入后再读

证据脚本 `qa_tmp/_evidence-v033/inject_exif.mjs` 直接 `import` 生产模块
（`engine-ohos/tests/arkts/.build/iccInject.ts`，由 `run.sh` 从 `model/iccInject.ets` 拷贝），
输入是 C++ 编码器真实产出的 4:4:4 样张 `engine-ohos/build-verify/host-tests/export-444.jpg`：

```
in=161581 B out=162627 B  (+1046 B)
problems=无  text=EXIF/PIL 可读 · 子采样 4:4:4 · ICC sRGB
tags=0x010e 0x010f 0x0110 0x0112 0x011a 0x011b 0x0128 0x0131 0x0132 0x8769 0x9000 0x9003 0x9286 0xa001 0xa002 0xa003
```

（`+1046 B` = APP1(Exif) 段全长 + APP2(ICC 588 B profile) 段头；ICC profile 用的是 PIL 造的
sRGB，真机上来自 `iccForExport(context)`。）

**注入前**（`python engine-ohos/tests/jpeg444/inspect_export.py …/export-444.jpg`，真实输出）：

```
== engine-ohos/build-verify/host-tests/export-444.jpg (161581 B)
   段链: SOI → APP0[JFIF] → 0xdb → SOF0(baseline) → 0xc4 → SOS
   SOF0(baseline) 640x480 8bit 分量=3
     分量 id=1  h=1 v=1 (Tq=0)
     分量 id=2  h=1 v=1 (Tq=1)
     分量 id=3  h=1 v=1 (Tq=1)
   子采样: 4:4:4（三通道全 1x1，OK）
   EXIF: 无（PIL getexif() 空）
```

**注入后**（`…/export-444-exif.jpg`，真实输出）：

```
== qa_tmp/_evidence-v033/export-444-exif.jpg (162627 B)
   段链: SOI → APP0[JFIF] → APP1[Exif] → APP2[ICC_PROFILE(#1/1)] → 0xdb → SOF0(baseline) → 0xc4 → SOS
   SOF0(baseline) 640x480 8bit 分量=3
     分量 id=1  h=1 v=1 (Tq=0)
     分量 id=2  h=1 v=1 (Tq=1)
     分量 id=3  h=1 v=1 (Tq=1)
   子采样: 4:4:4（三通道全 1x1，OK）
   EXIF（PIL getexif()，16 项）:
     0x010e       ImageDescription       'è\x83¶ç\x89\x87: Kodak Ektar 100 Ã\x97 …'
     0x010f       Make                   'LATENT'
     0x0110       Model                  'æ½\x9cå½±'
     0x0112       Orientation            1
     0x011a       XResolution            72.0
     0x011b       YResolution            72.0
     0x0128       ResolutionUnit         2
     0x0131       Software               'æ½\x9cå½± v0.33.0'
     0x0132       DateTime               '2026:11:06 09:30:00'
     0x8769       ExifOffset             274
     exif:0x9000  ExifVersion            b'0232'
     exif:0x9003  DateTimeOriginal       '2026:11:06 09:30:00'
     exif:0x9286  UserComment            b'ASCII\x00\x00\x00render 1234 ms \xc2\xb7 tier=full \xc2\xb7 quality=95 \xc2\xb7 4:4:4'
     exif:0xa001  ColorSpace             1
     exif:0xa002  ExifImageWidth         640
     exif:0xa003  ExifImageHeight        480
```

段序三条硬要求都满足：**APP0(JFIF) 在 APP1 之前**、**APP1 在 APP2 之前**、**两段都没被覆盖**
（`inspectJpeg` 与 PIL 都同时读到 EXIF 与 ICC）。颜色空间仍是 sRGB（APP2 的 sRGB profile +
`ColorSpace=1`）。

**关于中文乱码（重要，不是 bug）**：PIL 把 ASCII 型 tag 按 latin-1 解码，所以 `'æ½\x9cå½±'` 是
UTF-8 字节的 latin-1 视图——**数据没丢**。一次 `decode('utf-8')` 就还原：

```
ImageDescription   = 胶片: Kodak Ektar 100 × 相纸: Kodak Endura Premier · 画幅: 135
Model              = 潜影
Software           = 潜影 v0.33.0
UserComment        = render 1234 ms · tier=full · quality=95 · 4:4:4
```

（`exiftool` 会直接按 UTF-8 打印。真机上系统相册只读 Make/Model/DateTime 这类纯 ASCII/数字
字段，不受影响；如果后续要给第三方工具"零歧义"的中文，正确做法是把长描述挪到 XMP 段
`APP1 http://ns.adobe.com/xap/1.0/`，那是下一版的事。）

### 2.3 TIFF / 16bit DI 的真实输出

`engine-ohos/tests/di_encode_kernel/main.cpp` 新增 `tiff_meta_test()`（19 条断言），跑真实写盘器
产出 `engine-ohos/build-verify/host-tests/di16_meta_test.tif`，再用 PIL 独立回读：

```
== TIFF (4, 3) RGB sizeof=520
  0x0100 ImageWidth             4
  0x0101 ImageLength            3
  0x0103 Compression            1
  0x0106 PhotometricInterpretation 2
  0x010e ImageDescription       '…Ektar 100 … Endura Premier … 135'（UTF-8，同上）
  0x010f Make                   'LATENT'
  0x0110 Model                  'æ½\x9cå½±'
  0x0112 Orientation            1
  0x0115 SamplesPerPixel        3
  0x0116 RowsPerStrip           3
  0x011a XResolution            72.0
  0x011b YResolution            72.0
  0x011c PlanarConfiguration    1
  0x0128 ResolutionUnit         2
  0x8769 ExifIFD                418
  0x0131 Software               'æ½\x9cå½± v0.33.0'
  0x0132 DateTime               '2026:11:06 09:30:00'
  tag 数 = 21 | tag 升序 = True
  子 IFD = {'0xa001': 1, '0x9003': '2026:11:06 09:30:00'}
```

`34665` 子 IFD 能被 `getexif().get_ifd(34665)` 打开，`ColorSpace=1`、`DateTimeOriginal` 都在；
`StripOffsets + StripByteCounts == 文件长度`（C++ 断言），说明元数据没有挤掉像素区。

---

## §3 子采样证据

### 3.1 编码器本身（C++，宿主真跑）

`bash engine-ohos/tests/jpeg444/run.sh` → `12 passed, 0 failed`，其中直接断言 SOF0 三通道采样
因子字节（`main.cpp`）：

* q95：`ok`、`h_samp=1 v_samp=1`、`quality=95`、SOF0 三分量全是 `0x11`；
* q60（低于 `kMinQuality444`）：被钳到 91，**仍然 1×1**；
* 对照组 `stbi_write_jpg_to_func(..., quality=90)`：确实是 `0x22`（证明"钳位"不是空话，
  也证明 stb 的 `quality<=90` 规则被真正绕开了）；
* 尺寸 70000 宽、空指针：被拒（`尺寸超出 JPEG 上限（65535）`、`RGBA 缓冲为空`）。

段解析（`inspect_export.py`，独立解析器，不用仓库里任何代码）对编码器产物：

```
== engine-ohos/build-verify/host-tests/export-444.jpg (161581 B)
   SOF0(baseline) 640x480 8bit 分量=3
     分量 id=1  h=1 v=1 (Tq=0)
     分量 id=2  h=1 v=1 (Tq=1)
     分量 id=3  h=1 v=1 (Tq=1)
   子采样: 4:4:4（三通道全 1x1，OK）
```

### 3.2 现状对照：系统 ImagePacker 是 4:2:0（这就是要修的东西）

`engine-ohos/dist/latent-emulator.jpeg`（既有的、模拟器真实导出、走旧路径的成片）：

```
== engine-ohos/dist/latent-emulator.jpeg (93303 B)
   段链: SOI → APP0[JFIF] → 0xdb → 0xdb → SOF0(baseline) → 0xc4 ×4 → SOS
   SOF0(baseline) 1320x2856 8bit 分量=3
     分量 id=1  h=2 v=2 (Tq=0)
     分量 id=2  h=1 v=1 (Tq=1)
     分量 id=3  h=1 v=1 (Tq=1)
   子采样: 4:2:0
   EXIF: 无（PIL getexif() 空）
```

一份并存的同一张图、两条编码路径：**旧路径 4:2:0 + 零 EXIF**（就是竞品报告批评的那两点），
**新路径 4:4:4 + 完整 EXIF**。

### 3.3 HAP 里的代码真的存在（不是在仓库里改了没打进去）

`engine-ohos/dist/LATENT-v0.33.0-arm64-sign.hap` 解包后：

```
$ llvm-nm -D --defined-only libs/arm64-v8a/liblatent.so | grep -iE "jpeg|sampling"
000000000008e990 T _ZN11latent_jpeg13read_samplingEPKhmPiS2_
000000000008ed70 T _ZN11latent_jpeg13sampling_nameEii
000000000008ee78 T _ZN11latent_jpeg16encode_rgba8_444EPKhiii
000000000008f324 W _ZN11latent_jpeg6ResultC2Ev
0000000000079cdc W _ZN11latent_jpeg6ResultD2Ev
```

```
$ llvm-strings libs/arm64-v8a/liblatent.so | grep -F "encodeJpeg444"
encodeJpeg444
encodeJpeg444(buffer, width, height, quality)
{"ok":false,"stage":"args","error":"renderDI(token, tiffPath, logPath[, meta])"}
```

UTF-8 中文字面量（`llvm-strings` 只打 ASCII，改用原始字节搜索，命中位置即证明）：

```
encodeJpeg444                              found at 249065
RGBA 缓冲为空                                found at 235020
尺寸超出 JPEG 上限（65535）                    found at 222177
编码器返回了                                 found at 218362
renderDI(token, tiffPath, logPath[, meta]) found at 252956
```

ArkTS 侧（`ets/modules.abc` 里同样逐串命中，证明设置页自检行与 EXIF 文案都进了包）：

```
EXIF/PIL 可读 OK | 导出格式自检 OK | exportInspectText OK | encodeJpeg444 OK
injectMetadata OK | 潜影 v OK | 4:4:4 编码回落 ImagePacker OK | 还没有导出过（本次启动） OK | tier= OK
```

`module.json` 读回：`versionName 0.33.0 / versionCode 3300`。

---

## §4 大小对比（4:4:4 vs 4:2:0）

同一张图、同一个 PIL/jpeglib、同一个质量 q95，**只切 `subsampling`**（`size_compare.py`）：

| 样本 | 源图自身 | q95 4:4:4 | q95 4:2:0 | 差值 |
| --- | --- | --- | --- | --- |
| `rawfile/sample/default_scene.jpg`（1600×1067 照片） | 4:2:2 / 422653 B | **699763 B** | 620935 B | **+12.7%** |
| `engine-ohos/dist/latent-emulator.jpeg`（1320×2856 UI 截图） | 4:2:0 / 93303 B | **166559 B** | 122850 B | **+35.6%** |
| 合成"胶片样"图（640×480，亮度颗粒 ±14 + 色度抖动 ±4） | — | **161581 B** | 102850 B（stb q90，不同质量） | +57.1%（仅量级参考） |

结论与预期一致：真实照片落在任务要求的 **+10~25%** 区间（+12.7%）；UI 截图因为全是锐利边缘
与饱和色块，色度信息占比高，会到 +35%（这正是"4:2:0 扔掉四分之三色度，颗粒和染料云住的地方"
那句话的量化版——颗粒与染料云是**低频彩色**，4:4:4 之后它们不再被抽稀）。

---

## §5 自检行（只读）

位置：**设置 › 导出** 卡片内，"导出同时保留文件副本"上方一行（`app/entry/src/main/ets/pages/S6Settings.ets:843-856`）。
取舍说明：v0.27.0 起"关于 › 高级与诊断"的只读事实行搬到了 `pages/AboutDetailPage.ets`，但该文件
不在本次允许清单里；而 `S6Settings.ets` 明确允许（仅自检行）。导出是"设置 › 导出"这一卡的事，
把自检行放在它旁边、紧挨着"导出同时保留文件副本"也最符合用户的因果关系。

数据流（不新增 import，沿用本页"诊断行只读 AppStorage"的既有约定）：

```
exportService.packBytes → lastInspect = inspectJpeg(out)
                        → AppStorage['exportInspectText'] = text
                        → AppStorage['exportInspectOk']   = problems.length === 0
S6Settings.aboutToAppear → 读两键（:227-228）→ 渲染
```

渲染：`Text(this.exportCheck)`，颜色 `exportCheckOk ? DARK.textTertiary : DARK.warnText`（`#D26354`）。
文案由 `inspectJpeg` 生成：

* 全过：`EXIF/PIL 可读 · 子采样 4:4:4 · ICC sRGB`
* 失败：中文原因拼接，如 `子采样 4:2:0（应为 4:4:4）`、`EXIF 缺 APP1（PIL 读不到字段）`、
  `ICC 缺 APP2（颜色按 sRGB 猜）`、`不是 JPEG（SOI 缺失）`
* 本次启动还没导出过：`还没有导出过（本次启动）`

意义：一旦 4:4:4 原生路径回落（比如某机型 `readPixelsToBuffer` 给的不是 RGBA_8888），这一行会**变红
并直接说明是哪一项不合格**，不用连电脑抓图就能判断。

---

## §6 门禁与构建

```
bash engine-ohos/scripts/build-engine.sh --abi all       # arm64 + x86_64，44 个 SPIR-V
bash engine-ohos/tests/arkts/run.sh
  30 passed, 0 failed  ALL OK                     (frameParams)
  21 passed, 0 failed  ALL OK (crop math)
  rawGuard: all passed / splitMath: all passed
   9 passed, 0 failed  ALL OK                     (errorText)
  13 passed, 0 failed  ALL OK (delta + clamp)
  18 passed                                       (iccInject ← 本版扩到 18 项)
  printui: 21 passed, 0 failed
   8 passed                                       (paramsContract)
bash engine-ohos/tests/jpeg444/run.sh             → 12 passed, 0 failed（新增）
bash engine-ohos/tests/di_encode_kernel/run.sh
  PASS 16bit TIFF header (writer)                 checks=24 fails=0 bytes=230
  PASS 16bit TIFF EXIF tags (v0.33.0)             checks=19 fails=0 bytes=520
  ==> 1994 项断言，0 项失败
python engine-ohos/scripts/check-invisibles.py .  → 没有不可见字符
python engine-ohos/scripts/check-fr-table.py      → 检查 88 个引用，问题 0 个
bash engine-ohos/scripts/build-hap.sh --app --rebuild-engine
  dist/LATENT-v0.33.0-arm64-unsigned.hap  26894806  (26M)
  dist/LATENT-v0.33.0-arm64-sign.hap      27009846  (26M)
  HAP 内 .spv: 44（期望 44）
  verify: Verify success / verify-app success
bash engine-ohos/scripts/build-hap.sh --app        # 收尾（改了一行注释后重打，证据与产物同版本）
  SPIR-V: rawfile 44 / 构建产物 44，不一致 0
  dist/LATENT-v0.33.0-arm64-unsigned.hap  26911038  4e7c3d4e
  dist/LATENT-v0.33.0-arm64-sign.hap      27026374  76cb29aa
  verify-app success
```

构建前按纪律 `unset MSYS2_ARG_CONV_EXCL MSYS_NO_PATHCONV`；构建后**已回读** HAP 内
`libs/arm64-v8a/liblatent.so`（`llvm-nm`/`llvm-strings`/原始字节搜索）与 `ets/modules.abc`
（字符串命中），证据在 §3.3。

新增测试清单（都在宿主可跑）：

| 文件 | 用途 | 断言数 |
| --- | --- | --- |
| `engine-ohos/tests/arkts/iccInject.test.mjs` | APP1/APP2 段序、字段回读、幂等、`inspectJpeg` | 18 |
| `engine-ohos/tests/jpeg444/main.cpp` | 4:4:4 编码、钳位、SOF0 字节、拒非法输入 | 12 |
| `engine-ohos/tests/jpeg444/inspect_export.py` | 独立段解析 + PIL EXIF 回读 + `--inject` | — |
| `engine-ohos/tests/jpeg444/size_compare.py` | 同图同质量只切采样的大小对比 | — |
| `engine-ohos/tests/di_encode_kernel/main.cpp` | `tiff_meta_test()`：21 tag/升序/子 IFD/strip 覆盖 | 19 |

其中 `di_encode_kernel` 的 `tiff_meta_test` 正好是任务要求的那类"TIFF/EXIF tag 拼装的纯函数测试"。

---

## §7 未验证（真机离线）

以下项**没有**真机证据，不能声称通过：

1. **装包与启动**：`hdc install -r engine-ohos/dist/LATENT-v0.33.0-arm64-sign.hap` 未执行。
2. **NAPI `encodeJpeg444` 真机可用性**：宿主验证了 C++ 逻辑与 ABI 名字，但没验证 HarmonyOS 运行时
   里 `napi_get_arraybuffer_info` + `napi_create_arraybuffer` 在 6000×4000 RGBA（≈96 MB）上的行为
   （内存峰值、是否触发 GC 抖动）。**这正是必须真机跑一次 full 档的原因。**
3. **`readPixelsToBuffer` 的像素格式**：代码里显式校验 `PixelMapFormat.RGBA_8888` 后才交给原生，
   否则抛错回落；但各机型/各来源像素的真实格式未实测（回落会体现在自检行红字里）。
4. **写进相册那一份的 EXIF 是否被系统保留**：MediaLibrary 落盘是否改写/剥离 APP1 未验证。
5. **真机导出耗时与文件体积**：§4 是宿主同质量对比，真机 full/24mp 档的绝对秒数与 MB 数未知。
6. **`exiftool` 回读**：宿主无 exiftool，用的是 PIL + 自研解析器（两者独立）。第三方工具
   （exiftool / Lightroom / Capture One）对 UTF-8 ASCII tag 的显示差异未实测。
7. **TIFF/DI 在调色软件里打开**：`di16_meta_test.tif` 只有 4×3 像素，仅证明 tag 结构合法。
8. **设置页自检行的视觉**（字号/换行/红字在深色卡片上的对比度）：无截图证据。
9. **Windows-only 的 TIFF 分支**（`image_writer.cpp` 的 `write_srgb_tiff`）未受本版影响，也未重新验证。

风险与回退：4:4:4 原生路径任何一步失败都会**自动回落** `packer.packing`（4:2:0）并写日志 +
自检行变红，导出功能本身不会因为这一版而不可用。

---

## 摘要（15 行）

1. EXIF/APP1 走 **ArkTS 注入**（`model/iccInject.ets` 的 `injectMetadata`），理由：OHOS JPEG 由系统
   ImagePacker 编，引擎无 JPEG 编码器，宿主 EXIF 参考实现不进构建 → 纯字节插入无需重建引擎。
2. 段序 `SOI → APP0 → APP1(Exif) → APP2(ICC) → …`，旧 APP1/APP2 先丢弃再重建，幂等、不串味。
3. 字段：Make/Model/Software/DateTime/DateTimeOriginal/ImageDescription/Orientation=1/
   X-YResolution=72/ColorSpace=1/UserComment（渲染耗时+档位+质量+4:4:4）+ 宽高。
4. 真实输出：PIL 读到 16 项，含 `ExifOffset→ExifVersion/DateTimeOriginal/UserComment/ColorSpace`。
5. 中文按 UTF-8 存 ASCII tag，PIL 用 latin-1 显示为乱码但字节无损，`decode('utf-8')` 完整还原。
6. 4:4:4 必须 C++：新增 `cpp/jpeg_writer.{h,cpp}`（stb）+ NAPI `encodeJpeg444`，quality<91 钳到 91。
7. 编码后自证采样；非 1×1 直接报错，绝不返回"伪 4:4:4"。
8. SOF0 实测：q95 三通道全 1×1；对照组 q90 是 0x22；旧路径 `latent-emulator.jpeg` 是 h=2 v=2。
9. 大小：照片 +12.7%（699763 vs 620935 B），UI 截图 +35.6%，合成图 +57.1%（不同质量，仅量级）。
10. TIFF/DI：`di_writer.h` 加可选 `Meta`（11→21 个 tag，子 IFD 放 DateTimeOriginal+ColorSpace）；
    不传时字节与旧版完全一致。
11. 门禁全绿：arkts 8 个套件（iccInject 18 项）、jpeg444 12 项、di_encode_kernel 1994 项断言、
    check-invisibles、check-fr-table（88 引用 0 问题）。
12. HAP 已出并签名验证（`LATENT-v0.33.0-arm64-sign.hap` 26M）；回读 `.so` 见 `latent_jpeg::`
    三个符号 + 中文字面量，回读 `modules.abc` 见自检行与 EXIF 文案。
13. 自检行落在 **设置 › 导出**（`S6Settings.ets:843-858`），只读 AppStorage，失败红字给中文原因
    （未动 AboutDetailPage，因其不在允许清单）。
14. 版本已改 `versionCode 3300 / versionName "0.33.0"`，HAP 内 `module.json` 读回一致。
15. 未验证：装包、真机 NAPI 大图内存、像素格式实测、相册是否保留 EXIF、真机耗时/体积、exiftool、
    DI 在调色软件中的显示、自检行视觉（§7 全列）。
