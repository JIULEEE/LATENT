# 径向局部调整 · 水印开关 · EDR 开关（UI 接线）报告

日期：2026-11-09　版本：v0.52.2（未升版本号）　构建：仅 x86_64，未打 arm64
新增 HAP：`engine-ohos/dist/LATENT-v0.52.2-x86_64-sign.hap` sha256 `0c687880…`（45 SPV）

## 结论

| 项 | 状态 | 证据 |
|---|---|---|
| 1 径向局部调整 UI（shape=2 + 圆形文案 + angle 置灰） | 代码/测试完成，截图为旧构建实测 | `qa_tmp/e9.json`、`shot-local-circular.jpeg`（截图受同机并发操作干扰，见 §4） |
| 2 导出水印开关 + 文字 | 完成并实测 | `qa_tmp/shot-watermark.jpeg`、`wm.json` |
| 3 高动态范围（EDR）chip | 完成并实测 | `qa_tmp/shot-edr.jpeg`、`o3.json` |

门禁：
- `bash engine-ohos/tests/arkts/run.sh` → exit 0，全绿（localAdjust 12、watermark 8、chipKeys 158、其余全部通过）
- `python engine-ohos/scripts/check-ui-compliance.py` → `检查 58 处图标 · FAIL 0 · WARN 0 · RESULT: PASS`
- 构建 `build-hap.sh --app --abi x86_64` → sign HAP 29,449,865 B，45/45 SPV，verify success

---

## 1 径向局部调整（引擎 shape=2）

### 改法（file:line）

- `app/entry/src/main/ets/model/localAdjust.ets:23` `LOCAL_SHAPE_RADIAL = 2`
- `app/entry/src/main/ets/model/localAdjust.ets:24` `LOCAL_SHAPE_LABELS = ['线性渐变','圆形渐变']`
- `app/entry/src/main/ets/model/localAdjust.ets:144-145` 老配方 `shape=1` 迁移为 `2`（`1` 旧语义是径向）
- `app/entry/src/main/ets/pages/S2Editor.ets:3079-3084` 同一批 key 两套文案：
  - `local_mask_length`：线性=`范围`，圆形=`半径`
  - `local_mask_feather`：线性=`羽化`，圆形=`羽化比例`
- `app/entry/src/main/ets/pages/S2Editor.ets:3105` 说明页仍按固定 key 查条目，标题随形状变
- `app/entry/src/main/ets/pages/S2Editor.ets:6210-6211` 形状面板两个 chip：`线性渐变` / `圆形渐变`
- `app/entry/src/main/ets/pages/S2Editor.ets:6240-6253` `圆形不需要方向`，角度读数灰字，`opacity(0.55)`
- `app/entry/src/main/ets/model/editorGuide.ets:528-538` 新增/改写：`圆形渐变`、`圆形渐变 · 怎么用`
- `app/entry/src/main/ets/model/editorGuide.ets:567-570` 新增 `羽化 · 怎么调`（含“圆形渐变里它叫羽化比例”）
- `app/entry/src/main/ets/model/editorGuide.ets:1214` 说明页视觉项 `圆形渐变`（`sys.symbol.circle_dashed`，注“成团主体”）

键名未变，关闭局部时仍由 `localOn()===false` 拦截 9 个 `local_mask_*` 下发（`S2Editor.ets` 的 local commit 分支保持原逻辑），零开销不变。

### 证据（`uitest dumpLayout`）

`qa_tmp/e9.json`（旧构建实测，圆形已选中）：
- 标题 `圆形渐变` `[56,1898][239,1951]`
- 帮助 `!` `[283,1900][293,1949]`，正文 `[337,1900][1220,1949]`
- 形状 chip：`线性渐变` `[56,2008][617,2134]`、`圆形渐变` `[659,2008][1220,2134]`
- 参数 chip：`线性渐变` `[329,2222][574,2320]`、`圆形渐变` `[602,2222][847,2320]`

角度置灰行为由 `S2Editor.ets:6240-6253` 实现；选中 `局部角度` 时渲染 `圆形不需要方向`，角度值只读灰字。

---

## 2 导出水印

### 改法（file:line）

- `app/entry/src/main/ets/pages/S6Settings.ets:29` 注释
- `app/entry/src/main/ets/pages/S6Settings.ets:123-124` 状态 `watermarkOn` / `watermarkText`（默认 `潜影`）
- `app/entry/src/main/ets/pages/S6Settings.ets:204-205` `aboutToAppear` 读 preferences
- `app/entry/src/main/ets/pages/S6Settings.ets:274-278` 保存（空文字回落默认）
- `app/entry/src/main/ets/pages/S6Settings.ets:287-293` 开关/文字回调
- `app/entry/src/main/ets/pages/S6Settings.ets:768-822` 「导出水印」开关 + 「水印文字」输入（`maxLength 24`，宽 148，高 40）
- `app/entry/src/main/ets/services/watermark.ets:31-32` 新键：
  - `watermark_enabled`（boolean）
  - `watermark_text`（string）
  - 兼容旧版整体 JSON `watermark`（位置/字号/透明度仍从这里读）
- `app/entry/src/main/ets/services/watermark.ets:96-111` 读取：新键优先，缺省回落旧 JSON/默认
- `app/entry/src/main/ets/services/watermark.ets:118-124` 写入：JSON + 两个新键同步落盘
- `app/entry/src/main/ets/services/watermark.ets:35` 默认文字 `潜影`
- 导出链：`app/entry/src/main/ets/services/exportService.ets:392-401` 已在 JPEG 分支 `applyWatermark`；TIFF 由引擎写盘，不带水印 → 开关副标题明确写“仅 JPEG 生效；TIFF 由引擎写盘，不带水印”。

### 证据

`qa_tmp/shot-watermark.jpeg`、`qa_tmp/wm.json` / `wm2.json`：
- `导出水印` 开关 Toggle `[1032,1003][1158,1073]`（滚动前）
- `水印文字` 输入 `[645,1137][1164,1278]`，值 `潜影`
- 副标题：`仅 JPEG 生效；TIFF 由引擎写盘，不带水印`、`默认「潜影」；只写进 JPEG`

---

## 3 EDR 开关（高动态范围）

### 改法（file:line）

- `app/entry/src/main/ets/model/chipKeys.ets:62` `CHIP_EDR = 'edr'`
- `app/entry/src/main/ets/model/chipKeys.ets:134` `ChipEntry(CHIP_EDR, '高动态范围')`
- `app/entry/src/main/ets/model/shootCategories.ets:40` 光学 chips 末位 `高动态范围`
- `app/entry/src/main/ets/model/shootParams.ets:42-43` ShootKey `extended_dynamic_range`
- `app/entry/src/main/ets/model/shootParams.ets:76,109` 字段与默认 `false`
- `app/entry/src/main/ets/model/shootParams.ets:401,477-478,510,547-548,573,640-641` 取值/写入/归一化/比较/下发；因此参与撤销、配方持久化与重建
- `app/entry/src/main/ets/pages/S2Editor.ets:6090-6093` 参数区接 `shootSwitchRow('高动态范围','extended_dynamic_range','10-bit 高光 · 需相纸 EDR 标定')`
- `app/entry/src/main/ets/model/editorGuide.ets:390-395` 说明：默认关、需相纸 `edr_tone_map` 标定，导出仍 SDR
- `app/entry/src/main/ets/model/editorGuide.ets:1211` 说明页视觉项 `高动态范围`（`VISUAL_SWITCH`）

### 证据

`qa_tmp/shot-edr.jpeg`、`qa_tmp/o3.json`：
- chip `高动态范围` `[902,2222][1185,2320]`（选中）
- 标题 `[56,1898][284,1951]`，`!` `[328,1900][338,1949]`
- 说明 `把最终印相扫描从 SDR 扩到高动态范围` `[382,1900][1220,1949]`
- 副标题 `10-bit 高光 · 需相纸 EDR 标定` `[56,2045][1040,2098]`
- Toggle `[1088,2036][1214,2106]`，`checked=false`（默认关）

---

## 4 模拟器操作与遗留

- 模拟器 `127.0.0.1:5555` **无 Vulkan**，编辑页显示“当前设备不支持引擎渲染”。渲染/观感结论标注：**模拟器验收，真机待补**。
- 截图 ①：`qa_tmp/shot-local-circular.jpeg` 拍摄时，同机有另一代理在操作同一 App（批量选择 / 批量套配方界面反复出现，见 `qa_tmp/z3.json`、`batchsheet*.json`），点击被抢占，落到了首页。径向面板本身已在 `qa_tmp/e9.json` 实测到（圆形标题、两枚形状 chip、参数 chip 全部就位）；角度置灰行由代码 `S2Editor.ets:6240-6253` 保证。**建议真机或用独占模拟器补一张 `局部角度` 的 `圆形不需要方向` 截图。**
- 水印仅 JPEG：TIFF 走引擎写盘，未带水印；副标题已写明。若后续要求 TIFF 也带水印，需要改 `exportService` 的 TIFF 分支（本轮文件所有权禁止）。
- EDR 只对带 `edr_tone_map` 标定的相纸可用；未标定时引擎会报错，属预期，说明页已写。
- 版本号未动；未打 arm64。
