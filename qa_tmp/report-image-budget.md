# 报告：导入预算预告 + 按原始尺寸导入（G4/G5）

日期：2026-11-09 · 版本：v0.53.0（未改版本号，未打 arm64）

## 1. 现象与目标

- 导入预算三处硬编码：`imageService.ets` 的 `OPEN_PIXELS_DEFAULT=12_000_000`、
  `OPEN_PIXELS_HIGH=24_000_000`、`BORDER_PIXELS=12_000_000`；用户导入前看不到
  「这帧要多大内存 / 要多久」，也没有「按原始尺寸」入口。
- 目标：解码前给出峰值内存/耗时预告；三档上限（12 / 24 / 45.4 MP）；超引擎单帧上限
  直接拦下并给半尺寸建议；「按原始尺寸」必须二次确认。

## 2. 改动

### 2.1 新文件 `app/entry/src/main/ets/model/imageBudget.ets`（纯函数）

- 常量：`ENGINE_MAX_WIDTH=14204`、`ENGINE_MAX_HEIGHT=10652`、`ENGINE_MAX_PIXELS=45_400_000`；
  三档 `IMPORT_LIMIT_MEMORY=12_000_000` / `IMPORT_LIMIT_STANDARD=24_000_000` /
  `IMPORT_LIMIT_ORIGINAL=45_400_000`。
- `estimatePeakMiB(w,h,border,bits)`：见 §3 公式。
- `planImport(w,h,{border,bits,limitPixels})`：返回
  `{sessionWidth,sessionHeight,sessionPixels,estPeakMiB,estSeconds,scaledTo?,exceededEngine,suggestedHalf,reason}`。
  缩图复用 `cropMath.fitPixelBudgetSize`，与既有导入路径同一套取偶规则。
- `ramThresholdMiB(ramMb=4096) = ramMb*0.35`，读不到 RAM 用 4096 MB 兜底。
- `currentImportLimit` / `loadImportLimit` / `saveImportLimit` 放在 `imageService.ets:128-175`：
  新键 `importLimit`（`memory|standard|original`）为唯一事实来源；旧布尔键
  `importOriginal` 只用于迁移（false → memory，否则 standard）。

### 2.2 设置页 `pages/S6Settings.ets`

- 「导入与显示」原「导入保留原图」Toggle 换成三档药丸（`limitOption`，`S6Settings.ets:480`）：
  省内存 12MP / 标准 24MP / 按原始尺寸（危险）。选中态实心强调色，高度 52vp（触摸区 ≥44vp）。
- 点「按原始尺寸」先弹 `bindSheet` 二次确认（`S6Settings.ets:507`、`:592`），文案写明
  「大图可能显影失败或变慢：超过约 24 MP … DEVICE_LOST；超过 14204×10652 或 45.4 MP 会被拦下」。
- 设置变更同步写 `importOriginal = (limit !== 'memory')`，保留「关掉保留原图回 12MP」语义，
  没有新增第二个开关。

### 2.3 首页导入 `pages/S1Home.ets`

- 新增 `budgetGate(path, multi)`（`:1095`），在 `decodeOne` 之前：
  - `probeDimensions`（`imageService.ets:184`，只读文件头，不解整图）拿宽高；
  - 超 `14204 / 10652 / 45.4 MP` → 拦下，系统 toast 给出半尺寸建议，返回 `0` 跳过；
  - `estPeakMiB > RAM*35%` → 单张弹 `showDialog`：
    「这张 6000×4000，预计峰值 1.8 GB，可能要 X 秒」→ 继续 / 缩小导入 / 取消；
  - 多选不逐张弹窗，超阈值自动压到 12MP（由既有「超 24 MP 已缩图」提示告知）。
- `decodeOne(..., maxPixels)` 把门返回的预算传给 `prepareImage` / `prepareTiff`；
  分享/文件打开的 `importExternalBatch` 走同一道门（`:1351`）。
- RAW / TIFF 跳过尺寸探测（`ImageSource` 读到的是内嵌预览尺寸，不可信），按当前档位放行。

## 3. 公式与系数来源

| 场景 | 公式（MiB） | 实测锚点 | 来源 |
|---|---|---|---|
| 非边框 ≤24MP | `91 + 76.33 × MP` | 12MP=1007；24MP=1923 | `doc/01-可行性评估与风险.md` §R2 真机 `spk_memory_report`：12MP 1,056,000,036 B、24MP 2,016,000,192 B |
| 非边框 >24MP | `1123.8 + 33.3 × MP` | 45MP=2622 | `design/11-v1.1-v2-规划.md` §S4 / FR-19 S4：45MP 分带峰值池 2622 MiB |
| 边框 | `max(非边框, 894 + 38.4 × MP)` | 12MP=1355；45MP=2622 | `imageService.BORDER_PIXELS` 注释：12MP 边框样本总 1421 MB（1355 MiB）；45MP 边框分带 2622 MiB |
| 16bit / RAW | 8bit 预算 `+ 12 × MP` | 12MP +144；24MP +288 | `imageService` preparedLive 注释：native 线性缓冲 144–288 MB @ 12–24 MP |
| 耗时 | `MP × 1.05 s`（边框 ×1.5） | 12MP full 12.63 s | 既有冷渲染实测，取 1.05 s/MP |

两段非边框公式在 24MP 处连续（均为 1923）。24MP 边框无实测，用两点连线后取
`max(非边框, 边框线)` 保证「边框 ≥ 非边框」的单调性。所有数字是预算，不是逐帧承诺。

RAM 门槛：`deviceInfo` 当前 SDK（API 12–24）d.ts 没有 `memory` 字段，`deviceRamMb()`
（`S1Home.ets:1136`）固定返回 4096 MB 兜底 → 阈值 1433.6 MiB。代码注释写明原因，
不假装读到了真实 RAM。

## 4. 单测

文件：`engine-ohos/tests/arkts/imageBudget.test.mjs`，已接入 `run.sh`（`imageBudget.ts` 先于套件拷贝）。
覆盖 12/24/45MP × 边框开/关 × 8/16bit，实测点误差断言 ≤15%，并测单调性、档位换算、
RAM 阈值、缩图计划、超引擎拦截与半尺寸建议。

实跑输出：

```
==> node .../.build/imageBudget.ts
imageBudget: 48 assertions passed
```

关键断言原文：

```
near('12MP no-border = 1007 MiB', estimatePeakMiB(4000, 3000, false, 8), 1007);
near('12MP border = 1355 MiB', estimatePeakMiB(4000, 3000, true, 8), 1355);
near('24MP no-border = 1923 MiB', estimatePeakMiB(6000, 4000, false, 8), 1923);
near('45MP no-border = 2622 MiB', estimatePeakMiB(6000, 7500, false, 8), 2622);
near('45MP border = 2622 MiB', estimatePeakMiB(6000, 7500, true, 8), 2622);
near('12MP 16bit adds 144 MiB', p12_16 - p12_8, 144);
```

完整 `run.sh` 结果：`56 passed, 2 failed`，2 条失败均在 `geometryParams` 组
（`params.cpp 里正好 8 个 geometry 键`，实际为 16 键），属于并行代理正在改的几何键，
与本轮 `imageBudget` 无关；`imageBudget` 组 48/48 全绿。

## 5. 构建证据

```
bash engine-ohos/scripts/build-hap.sh --app --abi x86_64 --no-sign
BUILD SUCCESSFUL
dist/LATENT-v0.53.0-x86_64-unsigned.hap  29,469,792 B  sha256 261bc9e8…
HAP 内 .spv: 45（期望 45）
libs/x86_64/liblatent.so  1,727,168 B  2026-11-09 17:53
```

另单独跑 `default@CompileArkTS`：`BUILD SUCCESSFUL in 14 s 546 ms`（ArkTS 无错误）。
`check-ui-compliance.py`：`检查 57 处图标 · FAIL 0 · WARN 0 · RESULT: PASS`。

构建期间 `app/entry/src/main/cpp/dng_writer.h:362` 曾被并行代理写成 vexing parse 导致
native 编译失败；该文件于 17:52 由对方修复后重跑构建通过，本代理未改 `cpp/**`。

## 6. 模拟器验收

**未完成。** 构建出的 unsigned x86_64 HAP 无法安装：`hdc list targets` 返回 `[Empty]`，
`hdc tconn 127.0.0.1:5555` 返回 `Connect failed`（本轮开始时该端口曾有设备，中途模拟器退出），
本机也没有可启动的已部署模拟器镜像（`%LOCALAPPDATA%/Huawei/Emulator/deployed` 为空）。

因此以下三条路径**待补测**，HAP 已就绪，模拟器恢复后可直接执行：

1. 小图不弹窗：导入 4000×3000 示例，确认 `hilog` 无 `budget over`、无确认框。
2. 45MP 拦截：生成 8000×6000 JPEG 导入，确认系统 toast 文案含
   「超过引擎单帧上限（14204×10652 / 45.4 MP）」与半尺寸建议。
3. 「按原始尺寸」二次确认：设置 › 导入与显示 › 按原始尺寸，确认 `bindSheet`
   出现且「取消」不落盘、确认后才写 `importLimit=original`。

## 7. 遗留

- 模拟器三条路径未跑（原因见 §6），真机亦未测；本轮只能给出单测、ArkTS 编译与静态 UI 检查证据。
- `deviceInfo.memory` 不可读，RAM 门槛实际恒为 4096 MB；若后续 API 提供总内存，替换
  `S1Home.deviceRamMb()` 一处即可。
- 24 MP 边框峰值是两点插值（无实测），已用 `max(非边框, 边框线)` 保证单调；
  真机有 24MP 边框样本后应替换系数。
- 多选超阈值静默压到 12MP（不逐张弹窗）是产品取舍；如需逐张确认，改成 `multi=false` 的门即可。
