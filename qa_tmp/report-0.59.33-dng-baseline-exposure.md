# 0.59.33 · 线性 DNG 默认亮度修正（BaselineExposure +4 EV）

- 日期：2026-11-19
- 版本：0.59.33（versionCode 5933）
- 来源：用户 2026-11-19「导出的dng格式会比实际在界面看到的图片暗非常多」
- 方案：A（补 `BaselineExposure`，不改像素、保留 4 档高光余量）

## 1. 现象与根因

导出的线性 DNG 在任何按 DNG 规范读 `WhiteLevel` 的软件（Lightroom / ACR / darktable 等）里整体欠曝 **4 档**。

根因在 `app/entry/src/main/cpp/dng_writer.h`：

- `kLinearWhite = 16.0`，写盘时 `scale = 65535 / 16`，即线性 1.0 写成 **4096**（`dng_writer.h:363`）。
- 同时声明 `WhiteLevel = 65535`（`dng_writer.h:247`）。DNG 规范里它是**饱和/白点**，阅读器把 65535 当 1.0 白。
- 文件里没有任何 tag 说明「65535 只代表线性 16.0」，因此阅读器只能把 4096 当 1/16 饱和。

数值（Cineon 码 467 → 线性 0.17878）：

| 量 | 数值 |
|---|---|
| 未修正时写入的中间灰 | `732 / 65535 = 1.12%` |
| 正确的中间灰 | `~17.88%` |
| 比值 | `16.0` |
| 欠曝 | `log2(16) = 4.01 EV` |

`qa_tmp/report-dng.md` §6 第 3 条已经记过「未写 `BaselineExposure`，若 Lightroom 初次打开亮度观感不符可下一轮补」，本轮补齐。

## 2. 改法

`dng_writer.h#write_dng16` 新增 DNG tag：

- **50730 BaselineExposure**，type 10（SRATIONAL），count 1，值 **4/1 EV**。
- 值由 `kLinearWhite` 推出：`int32_t(std::lround(std::log2(kLinearWhite)))`，不是魔法数 4。
- 同函数内 `static_assert(kLinearWhite == 16.0, ...)`：以后改缩放必须同步改这个 tag，否则编译失败。
- 只加 tag；像素数据、`kLinearWhite`、`WhiteLevel`、ColorMatrix1 / AsShotNeutral、TIFF 码域全部不变。

测试同步：

- `engine-ohos/tests/dng_writer/check_dng.py`：新增 50730 = `(4,1)` 断言；新增中灰回归（+4 EV 后 17.87% ± 0.005）；原有逐像素断言保持不变。
- `engine-ohos/tests/dng_writer/check_dng_tifffile.py`：第三方 tifffile 读回 `BaselineExposure = (4,1) -> 4.0 EV`。

## 3. 验收数值

### 3.1 文件结构

```
linear.dng: IFD fields = 29
tag 50730: type=10 (SRATIONAL) count=1 value=(4, 1)
tag 50717: type=3  count=1 value=65535
```

### 3.2 宿主 DNG 套件

```
bash engine-ohos/tests/dng_writer/run.sh
RESULT PASS
PASS PY  tag 50730 BaselineExposure (+4 EV) = [(4, 1)]
PASS PY  mid-grey restored with +4 EV = 0.17871 (stored 732/65535 = 0.01117)
RESULT PASS pass=30 fail=0
PASS TIFFFILE BaselineExposure = (4, 1) -> 4.0 EV
RESULT PASS tifffile=2023.7.10
```

24 MP 流式写：63 根条带，条带缓冲峰值 **2.20 MB**，文件 **144,001,216 B**。

### 3.3 门禁

| 命令 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | **RC=0**（全部套件 0 failed） |
| `python engine-ohos/scripts/check-invisibles.py .` | **RC=0** |
| `python engine-ohos/scripts/check-fr-table.py` | **804 个引用，问题 0 个** |
| `python engine-ohos/scripts/check-ui-compliance.py` | **69 处图标 · FAIL 0 · WARN 0 · PASS** |

### 3.4 编译

`bash engine-ohos/scripts/build-hap.sh --app`：

- `hvigor BUILD SUCCESSFUL in 9 s 283 ms`（33 tasks）
- `BuildNativeWithNinja` 5 s 670 ms；`liblatent.so` 重建时间 **2026-11-19 08:06:16**（晚于 `dng_writer.h` 的 08:02:29），确认头文件被编译。
- 脚本最后 `RC=1` 停在签名步骤：`ERROR: hvigor 没有产出已签名 HAP`。这是开源版 `app/build-profile.json5` 的既定设计（`signingConfigs: []`，正式签名由 `build-app-release.sh` 用 hap-sign-tool 完成），不是编译错误。

### 3.5 真机验收（2026-11-19，`2NP0224A10015764` Pura 70 Pro）

**打包**：临时把 DevEco debug 签名材料（`~/.ohos/config/default_app_*.p7b`，设备 UDID `491DA621…` 在白名单）注入 `app/build-profile.json5#signingConfigs`，`hvigor --mode module -p product=default -p buildMode=debug assembleHap` → `latent-default-signed.hap`（30,381,238 B，module.json 显示 `debug: true`），随后**还原** `build-profile.json5`（`git diff` 为空，仅留 `qa_tmp/build-profile.json5.bak`）。

**安装**：已装的 AppGallery 0.59.23 与 debug 签名不一致（`9568332 install sign info inconsistent`），经用户批准卸载后装 0.59.33（versionCode 5933、`appProvisionType: debug`）。卸载会清空应用内项目/配方/设置，**用户明确授权**。

**链路**：跳过引导 → 首页空态「用示例照片试试」载入内置 CC0 样张 → 导出版点右上分享键 → 导出菜单选 `DNG（线性，16bit）` → 按钮变「导出线性 DNG」→ 系统保存选择器选 `Download`。

**产物与结构**（`/storage/media/100/local/files/Docs/Download/latent_20261119_212506989_none_linear.dng`，真机 `sha256sum` 与本机拉取一致）：

| 量 | 值 |
|---|---|
| 大小 / 宽度×高 | **10,244,034 B** / 1600×1067 |
| sha256 | `68766e7525c9f1f05ba414ba617b136cfd666989391c0564af4e8f092d9f4791` |
| IFD 字段数 | **29**（宿主脚本同值） |
| tag 50730 | type=10 (SRATIONAL) count=1 **value=(4, 1)** |
| tag 50717 | type=3 count=1 **value=65535** |
| 50728 AsShotNeutral / 50721 ColorMatrix | `[(1,1)]×3` / XYZ→sRGB(D65) |
| 256/257/278/273 | 1600×1067，RowsPerStrip=64，**17 条带** |

**亮度对照**（把 DNG 按阅读器口径 +4 EV：×16 → sRGB 编码；`50721=XYZ→sRGB` + `AsShotNeutral=1` 组合在阅读器里等价于 identity，存储值即线性 sRGB）：

| 口径 | mean RGB | p50 亮度 | 与界面「成品」半边均值偏差 |
|---|---|---|---|
| 界面截图 | [65.65, 67.86, 84.66] | 54.3 | 基准 |
| DNG +4 EV | [64.93, 68.10, 90.83] | 24.7 | **mean |Δ|=2.37/255（0.93%）** |
| DNG 不加 tag（旧行为） | [33.44, 31.55, 44.76] | 1.7 | p50 |Δ|=52.7/255 |

局部区域（界面框映射到 DNG 坐标）：水面纹理 patch mean |Δ| **9.4**（旧 44.3）、岩块 **23.7**（旧 44.1）。**仍与界面有差异的部分是色调曲线形状，不是亮度**：界面 p90=159（印相压缩）而线性 p90=254（高光抵饱和），p10=1.7（线性阴影压死）vs 界面 12.7——LinearRaw 中间片没有内嵌印相曲线，符合预期（§4 第 3 条）。

截图：`qa_tmp/device-verify/e0.jpeg`（编辑器分屏）、`dng_plus4ev.png` / `dng_noev.png`、`ui_crop.png`；解析脚本 `qa_tmp/device-verify/inspect_dng.py`、对照脚本 `qa_tmp/device-verify/compare_dng_ui.py`。

### 3.5.1 第三方 RAW 引擎读取（宿主，2026-11-19）

**Adobe Camera Raw 引擎（DNG Converter 18.7，Windows）**：

- 把真机导出的 DNG 交给 DNG Converter 重写（`-c <file> -p2`），产物 `latent_…_linear_1.dng`（4,672,762 B）。
- 重写后的 IFD 里 **50730 保留为 `[400, 100]` = 4.0 EV**，说明 Adobe 解析并回写了该 tag；产物新增 256×171 缩略图与 1024×683 JPEG 预览（`qa_tmp/device-verify/adobe_preview.jpg`）。
- Adobe 引擎渲染的预览右半边均值 **RGB [86.18, 86.96, 104.64]**（L p50=25.0），对比界面「成品」右半 [65.65, 67.86, 84.66]（p50=54.3）、未加 tag 的模拟 [33.44, 31.55, 44.76]：**4 档欠曝已消除**，剩余差异是 ACR 默认色彩/色调 look（比 App 印相曲线更亮、高光更硬），属 LinearRaw 中间片 + ACR 默认 profile 的预期差异。
- 结论：**Lightroom/ACR 实开这一项降级为「ACR 引擎已验，Lightroom UI 未实开」**。

**RawTherapee 5.13 / LibRaw（rawpy 0.21）**：

- 两者 develop 同一 DNG 的均值分别为 [28.74, 28.32, 50.17] 与 [31.22, 30.78, 54.45]，即 **未应用 `BaselineExposure`**——它们的 LinearRaw 3 通道路径不读该 tag。属于报告 §4 第 4 条「不读 tag 的看图器」，不是 tag 写错；旧行为下这些工具同样是欠曝。



## 4. 遗留 / 风险

1. **Lightroom UI 未实开**：已用 **Adobe Camera Raw 引擎（DNG Converter 18.7）** 验证——50730 被保留为 4.0 EV，渲染预览比不加 tag 亮约 2.3×（sRGB 域），4 档欠曝消除；Lightroom 界面的默认 look 仍待人工看一次。
2. **旧文件不会自动修正**：此前导出的 DNG 里没有 50730，需要重新导出。
3. **界面与 DNG 仍不会逐像素一致**：界面是 sRGB 显示编码 + 印相曲线，DNG 是线性中间片。修完后**平均亮度**一致（真机 +4EV 均值偏差 0.93%），但界面 p50/p90 的色调曲线形状差异仍在（线性高光抵饱和、阴影压死），这是 LinearRaw 的正常表现。
4. **不读 `BaselineExposure` 的看图器仍会偏暗**：RawTherapee 5.13 / LibRaw 0.21 实测均忽略该 tag（LinearRaw 3 通道路径）；本轮没有加内嵌预览 IFD，系统相册/文件管理器的缩略图问题仍按产品选择「DNG 不进图库」处理。
5. 真机验收用了 **debug 签名包**（正式签名在零售机被拒 `9568322`），过程卸载了 AppGallery 版 0.59.23（用户批准），应用内项目/偏好已清空。
6. 出过正式包：`engine-ohos/dist/LATENT-v0.59.33-arm64-sign.hap` / `.app`，`verify-release.sh --submit` **RESULT PASS**；该包仅用于提审/验收，零售机本地安装被拒。
5. 未出 release HAP / `.app`，未跑 `verify-release.sh --submit`（本轮未要求打包）。

## 5. 复现

```bash
bash engine-ohos/tests/dng_writer/run.sh
python engine-ohos/scripts/check-fr-table.py
python engine-ohos/scripts/check-invisibles.py .
python engine-ohos/scripts/check-ui-compliance.py
bash engine-ohos/tests/arkts/run.sh
```
