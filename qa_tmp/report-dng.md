# G7 · 线性 DNG 导出（16bit / LinearRaw）

- 日期：2026-11-09
- 范围：新增「DNG（线性，16bit）」导出档，与既有 16bit TIFF 共用同一帧
  `spk_render_digital_intermediate` 输出。
- 版本号：**未改**（按任务要求）。未打 arm64 包。

## 1. 改了什么

| 文件 | 改动 |
|---|---|
| `app/entry/src/main/cpp/dng_writer.h` | 新增（418 行，纯头文件）：Cineon 反解 + DNG 1.4 IFD + RowsPerStrip=64 流式写 |
| `app/entry/src/main/cpp/napi_init.cpp` | 新增 `exportDng(token, dngPath, logPath[, meta[, mode]])`，注册 `exportDng`；渲染仍走 `spk_render_digital_intermediate` |
| `app/entry/src/main/cpp/types/liblatent/Index.d.ts` | 声明 `exportDng` |
| `app/entry/src/main/ets/model/types.ets` | `DiReport` 增 `linear? / mode? / log?` |
| `app/entry/src/main/ets/services/engineService.ets` | `exportDngTask`（@Concurrent）+ `exportLinearDng` 包装 |
| `app/entry/src/main/ets/services/exportService.ets` | `exportDngLinear(...)`：staging → 引擎写 DNG → 保存选择器；**不进图库** |
| `app/entry/src/main/ets/viewmodels/EditorVM.ets` | `exportDNG()`：与 `exportDI` 同一把会话门/重建/flush，仅换落盘器 |
| `app/entry/src/main/ets/pages/S2Editor.ets` | 导出下拉新增「DNG（线性，16bit）」；按钮分派 `3=TIFF / 4=DNG / 5=LUT` |
| `engine-ohos/tests/dng_writer/` | 宿主单测 `main.cpp`、独立 Python 解析器 `check_dng.py`、第三方 `check_dng_tifffile.py`、`run.sh` |

## 2. 色彩语义（关键决策）

引擎 DI 输出是 **Cineon 对数码**（`engine.cpp:1746` 自报 `encoding:"cineon"`），
不是线性光。DNG 的 `PhotometricInterpretation=LinearRaw(34892)` 要求线性，
所以写盘前用 `core/digital_intermediate.hpp:56` 的**精确反函数**解回：

```
b = 10^((95-685)/300)
lin = (10^((code01*1023-685)/300) - b) / (1 - b)
```

- **不做 sRGB 编码**（否则 Lightroom 会再套一条曲线）。
- 线性量程取 `WhiteLevel=65535 ↔ 线性 16.0`：Cineon code=1.0 对应线性 ≈13.4，
  留 0.25 stop 余量；16bit 步长 2.4e-4 细于源 1023 级量化。
- `mode=code` 仅供对照（Cineon 码原样装容器），生产路径固定 `linear`。

## 3. 实测 tag dump（`qa_tmp/dng-tag-dump.txt`，28 个 IFD 字段）

样本：`qa_tmp/dng-sample-linear.dng`，37×133（含非紧密 stride=41、最后一根短条带），30,242 B。

```
254  LONG  1 = 0                        256  LONG  1 = 37
257  LONG  1 = 133                      258  SHORT 3 = 16,16,16
259  SHORT 1 = 1 (none)                 262  SHORT 1 = 34892 (LinearRaw)
270  ASCII 55 = 胶片: 测试片 × 相纸: 测试纸 · 画幅: 35mm
271  ASCII 7 = HUAWEI                   272  ASCII 20 = HUAWEI Pura 80 Pro+
273  LONG  3 = [716, 14924, 29132]      274  SHORT 1 = 1
277  SHORT 1 = 3                        278  LONG  1 = 64
279  LONG  3 = [14208, 14208, 1110]     284  SHORT 1 = 1 (chunky)
305  ASCII 23 = LATENT dng_writer_test  306  ASCII 20 = 2026:11:09 17:00:00
339  SHORT 3 = 1,1,1
50706 BYTE  4 = 1,4,0,0                 (DNGVersion 1.4.0.0)
50707 BYTE  4 = 1,1,0,0                 (DNGBackwardVersion 1.1.0.0)
50708 ASCII 27 = LATENT HUAWEI Pura 80 Pro+
50714 RATIONAL 3 = 0/1,0/1,0/1          (BlackLevel)
50717 SHORT 1 = 65535                   (WhiteLevel)
50719 LONG  2 = 0,0                     (DefaultCropOrigin)
50720 LONG  2 = 37,133                  (DefaultCropSize)
50721 SRATIONAL 9 = 3240454/1e6, -1537139/1e6, -498531/1e6,
                    -969266/1e6, 1876011/1e6, 41556/1e6,
                    55643/1e6, -204026/1e6, 1057225/1e6
50728 RATIONAL 3 = 1/1,1/1,1/1          (AsShotNeutral)
50778 SHORT 1 = 21                      (CalibrationIlluminant1 = D65)
```

`ColorMatrix1` 按 DNG 定义方向写 **XYZ → 相机原生 RGB**；相机空间取线性 sRGB，
所以矩阵是 sRGB→XYZ 的逆（D65），不是字面正向矩阵。

## 4. 测试结果（宿主，`bash engine-ohos/tests/dng_writer/run.sh`）

- 自写 Python 解析器：`RESULT PASS pass=28 fail=0`
  - 必需 tag 逐条 PASS（值 / 类型 / count）；
  - 条带表自洽：3 根条带，末条 1110 B（5 行），文件大小 = 末条带末尾；
  - 像素：`code.dng == ref.tiff` **0 处不同**；
  - 像素：`linear.dng == round(decode(tiff)/16*65535)` **0 处不同**，worst |diff|=0。
- 第三方 `tifffile 2023.7.10` 二次校验（独立实现）：全部 PASS
  （LinearRaw / uint16 / 3 通道 / RowsPerStrip=64 / DNGVersion / 逐像素关系）。
- 失败路径（4 条）均返回非空错误文本：空缓冲、0 宽、stride<width、不可写路径。
- 24 MP（6000×4000）流式写：63 根条带，**条带缓冲峰值 2.20 MB**，
  文件 144,001,196 B；引擎的 rgba16 整帧（24 MP×8 B ≈ 192 MB）不复制，
  写盘器额外占用只有条带 + 约 1.2 KB 头，**全程 < 300 MB**。
  日志原文：`dng: rows=64 strips=63 peak_mb=2.20 rss_peak_mb=-1.00 ...`
  （Windows 无 `/proc/self/statm`，rss=-1；条带峰值是确定值）。
- `bash engine-ohos/tests/arkts/run.sh`：56 passed / 2 failed，失败项是
  `params.cpp 里正好 8 个 geometry 键` 与 `GEOMETRY_KEY_NAMES ...`，属其它代理的
  几何参数改动，与 DNG 无关；DNG 改动不触及这些模型文件。

### 与 16bit TIFF 的差异来源（明确说明）

- 容器模式 `code.dng` 与 TIFF **逐值相等**——证明没有额外量化/裁剪/重排。
- 生产模式只差一次色彩反变换：`linear = decode(cineon_code)` 再按 `16.0 → 65535`
  缩放。TIFF 是对数码、DNG 是线性光，两者本就不该相同。
- 若把 DNG 当显示图直接看会偏暗，这是 LinearRaw 的正常表现；Lightroom/PS 会按
  `ColorMatrix1 + AsShotNeutral` 解释。

## 5. 兼容性（基于什么依据）

- 结构依据：`DNGVersion=1.4.0.0`、`DNGBackwardVersion=1.1.0.0`、`LinearRaw`、
  未压缩、`SamplesPerPixel=3`、`BitsPerSample=16,16,16`、`BlackLevel/WhiteLevel/
  DefaultCrop*/ColorMatrix1/CalibrationIlluminant1/AsShotNeutral` 全部齐备，
  `tifffile` 可读且像素与公式一致。
- 预期可读：Adobe Lightroom / Camera Raw / Photoshop（DNG 原生）、darktable、
  RawTherapee（rawspeed 的 DNG 路径）。
- **未做真机/真实 RAW 软件打开验证**（本机无 exiftool、无 Lightroom）：以上是
  规范与第三方解析器层面的结论，不是「已在 Lightroom 打开」的实测。

## 6. 遗留 / 风险

1. 仅宿主验收；真机导出链路（`files/exports` → picker）未跑，标「宿主验收，真机待补」。
   ArkTS 侧已接好：下拉第 4 档 → `EditorVM.exportDNG()` → `exportDngLinear()`。
2. `tifffile` 读本文件时打了一条 `TiffTag 301 @214 invalid value offset 1` 的
   warning（tag 列表里并无 301，自写解析器与 tifffile 的实际读取/像素均正常），
   暂判为 tifffile 的探测行为，记录待真机 exiftool 复核。
3. 未写 `BaselineExposure / AnalogBalance / NoiseProfile`：不是 LinearRaw 必需项，
   若 Lightroom 初次打开亮度观感不符，可下一轮补（只影响默认显影，不影响数据）。
4. DNG 不进相册（相册会当坏图缩略），统一走保存选择器；这是产品选择，不是缺陷。
5. `UniqueCameraModel` 取 `LATENT <机型>`；若后续要按机型做相机 profile，
   需要稳定命名并同步 `ColorMatrix2`。

## 7. 复现命令

```bash
bash engine-ohos/tests/dng_writer/run.sh          # C++ 写样本 + 自写解析器 + tifffile + 24MP
python engine-ohos/tests/dng_writer/check_dng.py engine-ohos/build-verify/host-tests/dng_writer
python engine-ohos/tests/dng_writer/check_dng_tifffile.py engine-ohos/build-verify/host-tests/dng_writer
python engine-ohos/scripts/check-ui-compliance.py # PASS（图标 57 处，FAIL 0）
```
