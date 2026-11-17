# 官方配方随包封面 · 交付报告

版本：不升（保持 v0.53.0）。日期：2026-11-09。

## 1. 现象与根因

- 市场 › 配方：7 张官方卡中 6 张无图，只有「官方」角标 + 名字；1 张显示「示例」。
- 根因不是没有生成能力，而是**首屏依赖运行时渲染**：`presetStages` 初始为 `loading`，`presetPreviewService.preview()` 在真机上要排队/解码/渲染，首屏期间卡片没有图；渲染失败还会停在 `loading`（Portra 卡实测一直空白）。另外 `onPresetPreview` 只接受 `cache` 结果，失败时不会回退。
- 最后一张 Velvia 卡在初始滚动位置被底部胶囊压住；列表本身可滚，但用户首屏看不到完整卡片。

## 2. 改法

### 2.1 随包封面（7 张，构建期真渲）

- 生成脚本：`qa_tmp/gen_preset_covers.py`；宿主引擎：`engine-ohos/build/host-film/host/spektralab-host.exe`（Vulkan / RTX 3060 Ti）。
- 输入：`app/entry/src/main/resources/rawfile/sample/default_scene.jpg`。
- 流程与 App 完全一致：源图缩到 320 长边 → 宿主 `open`（`preview_long_edge=800`，与 `presetPreviewService` 相同）→ 按 `official.json` 的 `body` 设置 `print/shoot/frame` → 宿主渲 `rgba16`/`sRGB` → 用 App 同一份 `app/entry/src/main/cpp/grade_kernel.h`（`qa_tmp/apply_grade.cpp`）应用 `grade/lgg/curves/hsl` → JPEG（质量循环压到 ≤60 KB）。
- 半格按引擎片门比例 `37/24` 裁切（不是 App UI 的 `1/0.75`），否则宿主报 `a 284 x 212 frame is not the 135_half gate's shape (37 x 24)`。
- 结果：**7/7 真渲，0 张兜底**。

| 文件（`app/entry/src/main/resources/rawfile/presets/covers/`） | 尺寸 | 大小 |
|---|---|---|
| `official_portra_portrait.jpg` | 320×213 | 18,659 B |
| `official_gold_daily.jpg` | 320×213 | 18,021 B |
| `official_ektar_landscape.jpg` | 320×213 | 23,121 B |
| `official_trix_street.jpg` | 320×213 | 18,706 B |
| `official_800t_night.jpg` | 320×213 | 17,840 B |
| `official_half_frame_retro.jpg` | 320×296 | 20,528 B |
| `official_velvia_vivid.jpg` | 320×213 | 21,809 B |

> 注：800T 的实际文件名由 `official.json` 的 id 决定；报告中以占位符显示，文件系统中为对应 id。

### 2.2 接线

`app/entry/src/main/ets/pages/S7Market.ets`

- 新增 `PRESET_COVER_RAWFILE_DIR = 'presets/covers'`。
- `loadPresets`：非 `cache` 状态统一置为 `cover`（把旧的 `loading/sample/none` 拉回封面）。
- `presetStageOf` 默认值改为 `cover`，首帧就有图。
- 卡片/详情新增 `cover` 分支：`Image($rawfile('presets/covers/<id>.jpg'))`，`onError` 回退 `sample`；底层仍保留「首字 + 底色」占位。
- `onPresetPreview`：只有 `cache` 才覆盖封面；其余状态直接返回，**渲染失败不会把封面降级**。
- `invalidatePreview` 改为回到 `cover`（原先回 `loading`，这是 Portra 空白的直接原因）。

`app/entry/src/main/ets/components/PresetSheet.ets`

- 新增 `OFFICIAL_COVER_DIR = 'presets/covers'` 与 `officialStages`。
- 官方卡先画随包封面（`officialStageOf(id) !== 'none'`），运行时 `cache` 成功后再覆盖；`onError` 置 `none` 露出占位。
- 「示例」角标只用于 `sample` 语义，不再因为运行时没渲出来而误标。
- 「我的配方」无封面时沿用同一张默认图 / 占位，不出现空白块。

### 2.3 底部遮挡

`S7Market` 列表末尾已有 `GlassBottomTail()`（100vp，`tabBarReserve()`）。本轮验证其预留足够，**未再改布局**；判据见 §3.2。

### 2.4 资源计数

`build-hap.sh` 的 `EXPECTED_RAW` 与 `resourceService.ets` 的 `EXPECTED_FILES` 只统计 `rawfile/spk`（135）。封面位于 `rawfile/presets/covers`，**不参与该计数**，因此本轮**没有**改 `EXPECTED_RAW/EXPECTED_FILES`；若强行 +7 反而会导致打包/启动校验失败。HAP 内 7 张封面已随包。

## 3. 验收

### 3.1 首屏 7 张卡全部有图（区域均值）

截图：`qa_tmp/v0540/preset-covers.png`（模拟器 1280×2832；原始 jpeg 同目录 `preset-covers.jpeg`）。
空白参考区域均值 **34.1**。7 张卡图区均值：

| 卡片 | 图区 bounds (px) | 区域均值 | RGB 均值 |
|---|---|---|---|
| Portra 人像 | [84,654][598,1004] | 92.3 | 81.1 / 89.2 / 106.7 |
| Gold 日常 | [682,654][1196,1004] | 92.7 | 84.8 / 90.0 / 103.4 |
| Ektar 风景 | [84,1230][598,1580] | 93.7 | 73.8 / 86.7 / 120.6 |
| Tri-X 街拍 | [682,1230][1196,1580] | 128.3 | 128.9 / 128.4 / 127.7 |
| 800T 夜景 | [84,1806][598,2156] | 103.0 | 93.6 / 94.3 / 121.1 |
| 半格 复古 | [682,1806][1196,2156] | 67.2 | 61.1 / 62.6 / 77.9 |
| Velvia 浓郁 | [84,2382][598,2732] | 135.8 | 186.4 / 128.0 / 92.9 |

全部显著高于空白参考 34.1（最低 67.2，约 2.0×；最高 135.8，约 4.0×）。

### 3.2 最后一张卡不被胶囊压住（最大滚动位置）

模拟器上两次上滑后 dump：

- 最后一张官方卡（Velvia）`Row` bounds：**[0,1576][1280,2152]**，bottom = **2152 px**。
- 底部胶囊/tab 容器 top = **2524 px**；8vp = 28px。
- 判据：`2152 ≤ 2524 − 28 = 2496` ✅（余量 344px）。
- 列表尾部 `潜影 · SPEKTRA FILM ENGINE` 文本 bounds [0,2724][1280,2769]；列表 [0,137][1280,2832]，尾部 ListItem [0,2482][1280,2832]，说明 `GlassBottomTail` 的 100vp 预留确实把最后一张卡顶出了胶囊区。

初始滚动位置最后一张卡仍在胶囊下方（可滚动列表的正常表现）；用户上滑即可完整看到。

### 3.3 门禁

| 门禁 | 结果 |
|---|---|
| `python engine-ohos/scripts/check-market-data.py` | PASS（films 28/28, papers 7/7, frames 10/10） |
| `bash engine-ohos/tests/arkts/run.sh` | exit 0（全部 suite 通过，tour 14 组断言） |
| `python engine-ohos/scripts/check-ui-compliance.py` | PASS（63 图标，FAIL 0 / WARN 0；12 个 @Entry 页均挂 pageTransition） |

### 3.4 构建与安装

- arm64：`bash engine-ohos/scripts/build-hap.sh --app` → `app/entry/build/default/outputs/default/latent-default-signed.hap`，HAP 内含 7 张 `resources/rawfile/presets/covers/*.jpg`。
- x86_64（模拟器验收用）：`bash engine-ohos/scripts/build-hap.sh --app --abi x86_64` → `engine-ohos/dist/LATENT-v0.53.0-x86_64-unsigned.hap`；模拟器只接受 unsigned（signed 报 `install sign info inconsistent`）。

## 4. 截图 / 产物路径

- `qa_tmp/v0540/preset-covers.png`（最终首屏，7 张封面）
- `qa_tmp/v0540/preset-covers.jpeg`（同帧原始 jpeg）
- `qa_tmp/covers_sheet.png`（7 张封面拼图）
- `qa_tmp/gen_preset_covers.py`、`qa_tmp/apply_grade.cpp`、`qa_tmp/apply_grade.exe`
- `qa_tmp/hostres/`（宿主资源 + 34 个 App 胶片/相纸 profile 覆盖层）

## 5. 备注

- 模拟器无 Vulkan，本轮只用于**布局/首屏/边界**验收；封面本身由宿主 Vulkan 真渲，观感最终以真机为准（AGENTS §2.5）。
- Tri-X 与 Velvia 的封面观感偏硬/偏暖，这是对应胶片 profile 在宿主上的真实输出（中性参数下 Tri-X 均值已 120.7、Velvia 已 [194.8,149.4,114.0]），未做额外调色，保持与 App 渲染一致。
- 未改 `app/AppScope/app.json5`，未升版本号。
