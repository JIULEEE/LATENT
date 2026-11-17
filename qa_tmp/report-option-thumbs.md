# 参数选项图片化 · 验收报告

- 版本：0.53.0（未升版本号，`app/AppScope/app.json5` 仍为 `versionCode 5300 / versionName 0.53.0`）
- 设备：真机 `2NP0224A10015764`，1260×2844 px，3.3776 px/vp（1vp≈3.3776px）
- HAP：`app/entry/build/default/outputs/default/latent-default-signed.hap`
  - 29,783,395 bytes
  - sha256 `4de2bd18d365ad29ecb47d44138f0fc7e80cec89ac6a08cf1db9d0fd1a9769d2`
- 截图目录：`qa_tmp/v0540/`

## 1. 布局（四页签统一）

自上而下：标题行 → 图片选项行 → chip 行 → 一级类别行 → 胶囊。

| 区域 | 实测 px | 换算 vp | 说明 |
|---|---:|---:|---|
| 标题行 | 68 | 20.1 | 名称 + `!` + 状态 |
| 间距 | 20 | 5.9 | `PARAM_GAP` |
| 图片选项行 | 250 | **74.0** | `IMAGE_OPTION_SLOT_H` |
| 间距 | 20 | 5.9 | |
| chip 行 | 95 | 28.1 | `PILL_H`（图片选项页专用） |
| 间距 | 20 | 5.9 | |
| 一级类别行 | 189 | 56.0 | 圆形类别 |
| **参数区合计** | **662** | **196.0** | 与改前一致 |

- 参数区外层 `Column`：`[0,1900][1260,2582]`，682px = 202vp（`DECK_TOTAL 196 + 6` 外间距）。
- 参数区内层：`[0,1920][1260,2582]`，662px = **196.0vp**。

### 四页签 bounds（必须全等）

| 页签 | dump | 内层参数区 bounds | 高度 |
|---|---|---|---:|
| 材料 | `qa_tmp/v0540/mat1.json` | `[0,1920][1260,2582]` | 662px / 196.0vp |
| 印相 | `qa_tmp/v0540/source1.json` | `[0,1920][1260,2582]` | 662px / 196.0vp |
| 前期 | `qa_tmp/v0540/filter1.json` | `[0,1920][1260,2582]` | 662px / 196.0vp |
| 调色 | `qa_tmp/v0540/grade1.json` | `[0,1920][1260,2582]` | 662px / 196.0vp |

四组数值完全相等。

## 2. 三类图片选项

| 类型 | 缩略图 | 单元宽×高 | 行高 | 标签 | 热区 |
|---|---|---|---:|---|---|
| 光源 | 64×24 色温渐变条 | 88×74vp | 74vp | 9fp 单行省略 | 88×74vp |
| 画幅 | 56×40 片门示意 | 72×74vp | 74vp | 9fp 单行省略 | 72×74vp |
| 滤镜 | 36×36 圆形色块 | 56×56vp | 56vp（不撑高） | 9fp 单行省略 | 56×56vp |

- 选中态：1vp 亮描边 `#FFFFFF` + 标签提亮 `#FFFFFF`；未选中描边 `rgba(255,255,255,0.18)`、标签 `#A0A0A6`。
- 每项整体 `Column` 即点击区，最小 56×56vp，满足 ≥44×44vp。
- 横向滚动，末项右侧留 16vp。
- 滤镜单元实测：`Column [54,2038][243,2227]`，高 189px = 56.0vp；图片 122×122px = 36×36vp。

## 3. 截图

### 光源（印相 › 光源）
![光源](v0540/source1.jpeg)

选中 `Kinoton 75P` 后成片变暖，选中描边落在该单元：
![光源选中](v0540/source2b.jpeg)

### 画幅（前期 › 光学 › 画幅）
![画幅](v0540/frame4.jpeg)

切到 `120 · 60mm`：
![画幅 120](v0540/frame120.jpeg)

### 滤镜（前期 › 光学 › 滤镜）
![滤镜](v0540/filter1.jpeg)

选中 `No.8 黄`：
![滤镜 No.8](v0540/filterw8.jpeg)

## 4. 点选生效（引擎日志）

| 操作 | 引擎参数日志 | 渲染日志 | 结论 |
|---|---|---|---|
| 画幅 135→120 | `params {"film_format_mm":60.0000} layer=shoot` @23:09:14.714 | `render render:live 281ms` @23:09:15.326 | 重建生效 |
| 滤镜 无→No.8 黄 | `params {"camera_filter":"w8"} layer=shoot` @23:11:17.180 | `render render:live 283ms` @23:11:17.880 | 生效 |
| 光源 →Kinoton 75P | `params {"enlarger_illuminant":"K75P"} layer=print` @23:15:24.848 | `render render:live:reprint 209ms` @23:15:25.316 | 重印生效 |

- 状态行文案：点选后进入 `参数已改 · 松手后重建负片`（画幅/滤镜），重印路径为 `参数已改 · 松手后重印（不重跑负片）`；引擎日志显示渲染随后完成。
- 说明：`camera_filter` 在现有引擎里属于 **SHOOT 层**（`services/sampleMatrixService.ets:21` 明确写明只能随 `openSession` 下发），所以切滤镜会重建负片，不会重建几何/裁切。若产品要求“连负片也不重跑”，需引擎把 `camera_filter` 移到 PRINT 层，本轮未改引擎。画幅与光源的行为分别符合“重建/重印”预期。

## 5. 资源与脚本

- `engine-ohos/scripts/gen-option-thumbs.py`（PIL，258 行）生成 32 张 PNG：
  - `rawfile/opts/frame/` 13 张（10 个 FRAME_FORMATS id + 35/60/127）
  - `rawfile/opts/filter/` 9 张（`none` + w8…w58）
  - `rawfile/opts/source/` 10 张（TH-KG3…D65）
- 总字节 **21,486 B = 21.0 KB**（<200 KB）；`--check` 输出 `checked 32 files, 21.0 KB, 0 bad`。
- 打包脚本的 `EXPECTED_RAW` / `RES_BASE` 与 `services/resourceService.ets` 的 `EXPECTED_FILES` 只统计 `rawfile/spk`，新增 `rawfile/opts` 不改变计数（仍为 135），无需同步；已确认构建断言通过。

## 6. 门禁

| 门禁 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | PASS（all 7 checks + tour 14 组断言） |
| `python engine-ohos/scripts/check-ui-compliance.py` | PASS（64 图标，FAIL 0，WARN 0） |
| `python engine-ohos/scripts/check-market-data.py` | PASS（films 28/28，papers 7/7，frames 10/10） |
| 真机安装/启动 | 成功，三页截图与点选日志如上 |

## 7. 备注

- 设备与其它代理共用，期间出现过教程重置、页面被切走、dump 与截图不同步。上述 bounds 与截图均为本功能页面在稳定时刻抓取；功能结论以引擎日志为准。
- 未改版本号；未改引擎/shader；未改其它纯文字参数的 pill 组件。

## 8. 代码改动

- `app/entry/src/main/ets/pages/S2Editor.ets`
  - 新增常量 `IMAGE_OPTION_SLOT_H = 74`、`IMAGE_LABEL_H = 12`。
  - 新增 `isImageOptionDeck()`、`deckSlotH()` 图片槽分支、`pillRowH()` 28vp 分支、`imageOptionOn()`、`shortOptionLabel()`、`imageOptionCell()`。
  - `printIlluminantRow()` / `filmFormatRow()` / `cameraFilterRow()` 改为图片选项行；其余纯文字参数继续使用原 pill 组件。
- `engine-ohos/scripts/gen-option-thumbs.py`（新增，PIL 生成/校验缩略图）。
- `app/entry/src/main/resources/rawfile/opts/{frame,filter,source}/*.png`（新增 32 张，21.0 KB）。
- 未改 `app/AppScope/app.json5`，未改引擎/shader。
