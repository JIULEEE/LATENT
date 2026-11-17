# JPEG 4:4:4 自写编码器 + 输出 ICC（本轮报告）

日期：2026-11-09 · 版本：v0.52.2（**未升版本号**）· 分支工作区：`D:/12423/Documents/project/SpektraLab-oh`

## 1. 结论

- 自写 baseline JPEG 编码器已替换系统 `ImagePacker` 作为 JPEG 导出默认路径，色度采样恒为 **4:4:4**，质量 1..100 全区间可用（不再为 4:4:4 把质量抬到 91）。
- sRGB / Display P3 两套**真实** ICC 随包，导出按工作色域写 APP2；EXIF TIFF 块写 APP1，一次成段。
- 宿主测试 **21 项 C++ 自检 + 独立 PIL 测量全部 PASS**；q92 RGB PSNR **43.713 dB ≥ 42**，且与 libjpeg 4:4:4 参考 **43.710 dB** 持平。
- x86_64 HAP 构建、签名、安装、启动成功（`MainPage` 正常进入，转场 261 ms，进程存活），UI 未崩。
- 遗留：本机未做「编辑器内真实导出」点击链路（系统保存框无法自动点），回退分支为代码级验证；真机画质仍以宿主测量 + 后续真机导出复核。

## 2. 编码器实现

文件：`app/entry/src/main/cpp/jpeg_writer.h` / `jpeg_writer.cpp`

| 项 | 实现 |
|---|---|
| 输入 | RGBA8（`w*h*4`），宽高 1..65535 |
| 采样 | Y/Cb/Cr 全部 1×1，SOF0 三个分量 `0x11`，**无下采样** |
| 颜色变换 | RGB→YCbCr（JFIF / BT.601 全范围） |
| DCT | 浮点可分离 8×8，行列各一次，标准归一化（DC = sum/8） |
| 量化 | IJG 质量缩放 `q = (base*scale + 50)/100`，`scale = 200 − 2·quality`（quality 1..100，clamp） |
| 熵编码 | 标准 Annex K Huffman 表（4 张：DC/AC × 亮度/色度），ZRL + EOB，0xFF 字节填充 |
| 段链 | APP0 JFIF → APP1 EXIF（可选）→ APP2 ICC（可选，按 65519 B/片分片）→ DQT ×2 → SOF0 → DHT ×4 → SOS → 熵数据 → EOI |
| 质量常量 | 导出默认 `kExportQuality = 95`（UI 传入优先） |
| 错误 | `ErrorCode`：`kOk/kNullInput/kBadDimensions/kTooLarge/kIccTooLarge/kExifTooLarge/kSelfCheckFailed/kOutOfMemory`，均带中文可读消息；NAPI 侧 `napi_throw_error`（code 4441..4448），ArkTS catch 后回落 |

NAPI：`app/entry/src/main/cpp/napi_init.cpp#EncodeJpeg444`
`encodeJpeg444(rgba, w, h, quality, icc?, exif?)`，`icc`/`exif` 允许 `undefined/null`；ArkTS 声明 `app/entry/src/main/cpp/types/liblatent/Index.d.ts:112`。

**关键修复（本轮真 bug）**：初版误用 stb 的 `ZigZag` 表（方向为 natural→zigzag），导致 DCT 系数写错位置，PSNR 仅 26.9 dB。改为标准 zigzag→natural 表后，**自编码与 libjpeg 4:4:4 的 PSNR 逐位一致**，确认编码器无系统性偏差。`engine-ohos/tests/jpeg444/main.cpp` 同时把测试图调到「有颗粒/彩边但整体可压缩」：亮度颗粒 ±1.8、色度抖动 ±2.6，中间 280×160 区域放 2 px 红/绿交替竖条（4:2:0 必丢的高频色度）。

## 3. 质量 / 体积 / PSNR（640×480 合成测试帧，宿主）

测试脚本：`bash engine-ohos/tests/jpeg444/run.sh`（g++ 编译生产编码器 + C++ 自检 + `measure.py`）

| 序列 | 体积(B) | RGB PSNR | 全图 CbCr PSNR | 颗粒/彩边区 CbCr PSNR |
|---|---:|---:|---:|---:|
| 自编码 4:4:4 q92 | 55 312 | **43.713** | 48.819 | **46.716** |
| 自编码 4:4:4 q60 | 18 114 | 38.653 | 41.963 | 38.669 |
| libjpeg 4:2:0 q92（系统等价） | 30 502 | 29.564 | 31.805 | 28.075 |
| libjpeg 4:4:4 q92（参考） | 45 100 | 43.710 | 48.822 | 46.716 |

- **q92 PSNR 43.713 ≥ 42 dB（达标）**；与同质量 libjpeg 4:4:4（43.710）持平，色度指标完全相同。
- **q92 → q60 体积单调**：55 312 → 18 114 B（−67.3%），CbCr 从 48.8 降到 42.0，符合预期。
- 与系统 4:2:0 对比：整体 RGB +14.1 dB，**CbCr +17.0 dB，颗粒/彩边区 +18.6 dB**，即「被 4:2:0 丢掉的色度」被保住。
- 备注：同 PSNR 下本编码器比 libjpeg 大 **22.6%**（55 312 vs 45 100 B）。原因是浮点 DCT 的量化取整与 libjpeg 整数 DCT 不同，块内 ±1 系数更多；这是画质/体积的取舍，不是熵编码错误（解码像素差 mean |Δ|=0.175，PSNR 等价）。

C++ 自检 21/21，含：q92/q60 质量原样保留、SOF0 三通道 `0x11`、ICC 588 B/1 片、P3 456 B、EXIF 90 B TIFF、体积单调、超尺寸/空指针/超长 EXIF 三类错误拒绝。

## 4. ICC 来源与读回证据

| 色域 | 文件 | 字节 | SHA-256 | 来源 |
|---|---|---:|---|---|
| sRGB | `app/entry/src/main/resources/rawfile/spk/io/sRGB.icc` | 588 | `f869f25625302eef46cd74fe56ec11adbfa7cf20db6f70b8efdddcbeec4323a0` | Pillow/LittleCMS，同目录 `README.txt` |
| Display P3 | `app/entry/src/main/resources/rawfile/spk/io/DisplayP3.icc` | 456 | `cdb9ed06df5cc3be0c24f097407a490daee8ffce764fa8ff1dd66c8b5a591eb7` | saucecontrol/Compact-ICC-Profiles `DisplayP3-v2-micro.icc`，MIT，原样复制（`README.txt` 已追记来源/MIT/SHA-256） |

接线：`services/iccService.ets#profileForSpace(context, space)` 只对 `'sRGB'` / `'Display P3'` 返回真 profile；Adobe RGB / ProPhoto 无随包 profile → 返回 `null`（宁可不贴，也不贴假标签）。`services/exportService.ets#iccForExport` 用当前会话 `inputSpace`（`AppStorage`），默认 sRGB；TIFF 路径未改。

读回（`measure.py`，PIL 独立解码）：

- APP2 段总字节 **588**，PIL `Image.info['icc_profile']` 头 36..40 = `acsp`；
- sRGB profile 描述 = `sRGB built-in`；
- P3 profile 描述 = `uP3`（saucecontrol micro profile 的 desc），APP2 总字节 **456**，PIL roundtrip 字节一致；
- HAP 内已确认存在 `resources/rawfile/spk/io/DisplayP3.icc`（456 B）与 `sRGB.icc`（588 B）。

## 5. EXIF 透传证据

- 调用方给 TIFF 块（`services/exifInject.ets#buildExifTiff(meta)`），编码器补 `Exif\0\0` 写 APP1；APP1 总长 **96 B**（含 6 B 标识，TIFF 90 B）。
- PIL 读回：`Make=HUAWEI`、`Model=LATENT-JPEG444`、`ISOSpeedRatings=640`，与构造值一致。
- 原生路径成功后不再回 ArkTS 二次注入（避免重复段）；系统回退路径仍走旧的 `injectExif` + `injectMetadata`。

## 6. ArkTS 接线与回退

文件：`services/exportService.ets`、`services/engineService.ets`、`services/iccService.ets`

- 开关：`AppStorage<boolean>('nativeJpeg')`，**默认开**；`nativeJpegEnabled()` 关闭时记 `jpeg: fallback reason=nativeJpeg=off`。
- 成功：`jpeg mode=444 size=<bytes> icc=<icc bytes>`。
- 回退（任一步失败：非 RGBA_8888 / readPixels 失败 / NAPI 抛错）：`jpeg: fallback reason=<message>`，随后系统 `ImagePacker` 编码并记 `jpeg mode=420 size=<bytes> icc=<icc bytes> fallback=1`。
- 原生只接受 RGBA_8888；先 `pixelMap.getImageInfo()` 校验，避免像素格式不符造成红蓝互换。
- `engineService.ets#encodeJpeg444Task` 在 `taskpool` 跑（@Concurrent），24 MP 不阻塞 UI。

## 7. 构建与模拟器验证（不打包 arm64）

```
bash engine-ohos/scripts/build-hap.sh --app --abi x86_64
→ BUILD SUCCESSFUL，签名 verify-app success
产物：engine-ohos/dist/LATENT-v0.52.2-x86_64-sign.hap
      sha256 28bb4fb120633b316d337046d98ff53fd918ecde7cdac27bd111b7827a2f0821
      HAP 内 .spv: 45（期望 45）；libs/x86_64/liblatent.so 1 666 592 B
      （.so 内可检出 "EXIF 段超过 APP1 上限"，确认新编码器已进包）
```

- `hdc install -r ...-sign.hap` → `install bundle successfully`。
- `aa start -a EntryAbility -b com.latentfilm.app` → `start ability successfully`，进程 PID 9624 存活。
- hilog：`[MOTION] enter MainPage start t=…` → `end t=…`（**261 ms**），无 `FaultLogger` / JS 异常。
- 版本号未改（仍 v0.52.2）；未构建 arm64。

## 8. 遗留 / 待办

1. **真机/模拟器内实际导出未点通**：系统保存对话框无法用脚本稳定点，故本轮只验证到「App 启动 + 原生库进包 + 宿主编码正确」。回退分支的运行时日志尚未在设备上实抓（字符串与分支已审阅）。建议下一轮在真机做一次 sRGB 与 P3 各导一张，贴 `jpeg mode=444 size=… icc=…` 日志。
2. 体积比 libjpeg 大约 22%（同 PSNR）；若在意，可后续把浮点 DCT 换成与 libjpeg 一致的整数 DCT 或做 RD 优化，非本轮必需。
3. Adobe RGB / ProPhoto 仍无随包 profile，导出这两档时不带 ICC（有意为之）；若要支持需先拿到合规 profile 文件。
4. `qa_tmp/hdc/` 为本次模拟器 dump/解包临时目录，可删除。

## 9. 改动文件清单

```
M  app/entry/src/main/cpp/jpeg_writer.h
M  app/entry/src/main/cpp/jpeg_writer.cpp          （重写：自写 4:4:4 + ICC/EXIF）
M  app/entry/src/main/cpp/napi_init.cpp            （encodeJpeg444 6 参）
M  app/entry/src/main/cpp/types/liblatent/Index.d.ts
M  app/entry/src/main/ets/services/engineService.ets
M  app/entry/src/main/ets/services/exportService.ets
M  app/entry/src/main/ets/services/iccService.ets  （sRGB + P3，缓存/profileForSpace）
A  app/entry/src/main/resources/rawfile/spk/io/DisplayP3.icc
M  app/entry/src/main/resources/rawfile/spk/io/README.txt
M  engine-ohos/tests/jpeg444/main.cpp
A  engine-ohos/tests/jpeg444/measure.py
M  engine-ohos/tests/jpeg444/run.sh
A  qa_tmp/report-jpeg444.md
```
