# report-v0530 · v0.53.0 合并收口（六条并行线）

日期：2026-11-09 · 根 `D:/12423/Documents/project/SpektraLab-oh` · 版本 **5300 / 0.53.0** · 引擎未改（SPIR-V 45/45）
验收环境：模拟器 `127.0.0.1:5555`（1276×2848，1vp≈3.5px）——**模拟器验收，渲染观感/触感/转场时长真机待补**（模拟器无 Vulkan，画面为 mock 引擎占位）。

## ① 编译问题清单与修法

| # | 现象 | 根因 | 修法 |
|---|---|---|---|
| 1 | 首轮 `build-hap.sh --app --abi x86_64` 在签名段报 `ERROR: hvigor 没有产出已签名 HAP：检查 app/build-profile.json5 的 signingConfigs`（hvigor 本身 `BUILD SUCCESSFUL in 9s743ms`） | `app/build-profile.json5` 无 `default` product 的 `signingConfigs`（调试签名只配了 release 流程） | 模拟器安装改用 `--no-sign` 产物 + `hap-sign-tool` 调试证书签名（`LATENT-v0.53.0-x86_64-sign.hap`）；arm64 正式包走 `build-app-release.sh`（AGC 证书） |
| 2 | 首轮 `build-app-release.sh` 末尾 `RESULT: 1 FAIL` | `verify-release.sh` 的 FR 表校验：`FR-166: 文件不存在 components/PresetPickerSheet.ets`（该文件本轮随批量 v2 收口删除） | 把 FR-166 实现位置改为 `components/BatchSheet.ets`（注明「v0.52.2 起取代 PresetPickerSheet」），复跑 `RESULT: PASS` |
| 3 | 无 ArkTS/C++ 编译错误 | — | 六条线的代码合并后一次编译通过（`hvigor BUILD SUCCESSFUL`，x86_64 与 arm64 各一次） |

## ② 六项验收（截图 + 关键数值）

截图目录 `qa_tmp/v053/`（`emu.sh shot` 出图，`emu.sh dump` 出 `*.json`）。

| 项 | 截图 | 关键数值 |
|---|---|---|
| a 首页多选 → 批量套配方 → 进度 → 结果（3 张） | `01-multiselect.jpeg`、`02-allselected.jpeg`、`03-batchsheet.jpeg`、`04-presetselected.jpeg`、`05-progress1.jpeg`、`06-progress2.jpeg`、`07-state.jpeg`、`08-batchresult.jpeg` | 多选徽标「3」；`BatchSheet` 配方列表可选；进度 `1/3 → 3/3`；结果 `08.json`：「成功 3 张 / 已由你选择位置保存 3 张 / 调试副本已保存到 …/files/exports」；单张复跑 `113-batch-picker.jpeg`、`114-batch-result.jpeg`（「成功 1 张」） |
| b 前期 › 光学 › 滤镜（9 档 / W11 / 撤销） | `30-filter-panel.jpeg`、`31-w11-selected.jpeg`、`32-undo.jpeg`（早前同项：`13-filter9.jpeg`、`15-w11-selected.jpeg`、`16-before-w11.jpeg`、`17-after-w11.jpeg`） | 9 档 = 无 + W8/W11/W12/W15/W21/W25/W47/W58；选 `No.11 黄绿` 后状态行由「无」变为 `No.11 黄绿`；撤销后回「无」；说明条 bounds `[246,1900][1220,1949]` |
| c 前期 › 局部 → 圆形（角度置灰） | `34-radial-shape.jpeg`、`37-angle-disabled.jpeg`、`38-radial-angle-disabled.jpeg`、`39-radial-radius-label.jpeg`、`45-radial-selected.jpeg`、`47-radial-angle-disabled.jpeg`、`48-radial-radius-label.jpeg`、`50-radial-feather-label.jpeg` | 形状 chip `圆形渐变` 选中；参数区原「局部角度」行被灰字提示替换（`localAngleDisabledRow()`），出现「局部半径」「局部羽化」；切回线性后角度恢复可拖 |
| d 设置 › 导出：水印开关 + 文字 | `61-settings-export.jpeg`、`62-watermark-on.jpeg`、`63-watermark-text.jpeg` | 「导出水印」`Toggle.checked=true`，bounds `[1032,1615][1158,1685]`；「水印文字」输入框值「潜影」；副标题「仅 JPEG 生效；TIFF 由引擎写盘，不带水印」；导出日志 `export: watermark text=潜影 pos=br size=md opacity=0.85` |
| e 前期 › 光学：「高动态范围」chip | `70-edr-panel.jpeg`、`77-edr-off.jpeg`、`78-edr-on.jpeg` | chip 文本「高动态范围」bounds `[706,2222][989,2320]`（≈81×28vp，热区 44vp）；点击后 `set_params` 日志含 EDR 键，chip 选中态切换 |
| f 导出 JPEG（444 + ICC） | `113-batch-picker.jpeg`、`114-batch-result.jpeg`、`export-final.jpg` | hilog：`export: jpeg mode=444 size=3091371 icc=588`、`export: save via=staging … sub=4:4:4`；文件 `Portra_400_1109_20261109_171650927.jpg` 3,091,371 B sha256 `b5857f6ed487026751d1cd66af7e68cef94928e2510dc9743daa67408f1abdb6`；SOF0 3400×2267、3 分量采样因子全 `0x11`、APP2 含 `ICC_PROFILE`、PIL 解码通过 |

**f 的重要旁证（缺陷）**：水印开启时同一张 3400px 批量导出在 2 GB 模拟器被系统杀进程——hilog `on sessionException errorReason: LowMemoryKill`（17:12:54），暂存文件 0 B；关水印后 2.3 s 完成。判定为模拟器内存不足（水印多一份 3400×2267 像素图），**真机必须复验「水印 + 3400px」**。

## ③ 六道门禁（原文）

```
$ bash engine-ohos/tests/arkts/run.sh
  … tour: 10 组断言全部通过
  all 7 checks passed            (EXIT=0)

$ bash engine-ohos/scripts/verify-release.sh engine-ohos/dist/LATENT-v0.53.0-arm64-sign.hap --submit
  ok   FR 对照表实现位置可解析
  ok   UI 合规静态自检（检查 57 处图标 · FAIL 0 · WARN 0 · RESULT: PASS）
  ok   签名验签通过（hap-sign-tool verify-app）
       profile type=release bundle=com.latentfilm.app acls=0 项
  ok   带签名且证书链可验（LATENT-v0.53.0-arm64-sign.hap）
  RESULT: PASS

$ python engine-ohos/scripts/check-invisibles.py .
  （无输出问题行；退出码 0）

$ python engine-ohos/scripts/check-fr-table.py
  FR 表实现位置：检查 211 个引用，问题 0 个

$ python engine-ohos/scripts/check-ui-compliance.py
  检查 57 处图标 · FAIL 0 · WARN 0 · RESULT: PASS

$ python engine-ohos/scripts/check-market-data.py
  films: 28 / 28
  papers: 7 / 7
  frames: 10 / 10
  RESULT: PASS
```

## ④ 产物

| 产物 | 路径 | 大小 | sha256 |
|---|---|---|---|
| arm64 签名 HAP（真机安装） | `engine-ohos/dist/LATENT-v0.53.0-arm64-sign.hap` | **25,480,321 B** | `16fdffb253d733789e1e692e206dbfeae29d95c1c42e32eacca4f9390d9db7a5` |
| `.app`（AGC 提审） | `engine-ohos/dist/LATENT-v0.53.0.app` | **14,574,661 B** | `e388d4fea0116070e7263c6a1b4854372d1757ce6e65f8df415d49094475e1fe` |
| 模拟器 x86_64 签名 HAP | `engine-ohos/dist/LATENT-v0.53.0-x86_64-sign.hap` | 29,469,254 B | — |

`app/AppScope/app.json5`：`versionCode 5300` / `versionName "0.53.0"`（本轮唯一写入者）。

## ⑤ 遗留（只能真机验）

1. **水印 + 3400px 批量导出**在 2 GB 模拟器被 `LowMemoryKill`；真机需验证内存与耗时（模拟器关水印 2.3 s/张）。
2. 模拟器无 Vulkan：JPEG 成片的**渲染观感**（颗粒/光晕/EDR）与颜色需真机比对；模拟器为 mock 引擎占位图。
3. RAW 预判三类（有损 DNG / X-Trans / 半尺寸）只有宿主单测，需真机用真实 DNG 复验文案与兜底路径。
4. 水印观感（位置 `br`、字号 `md`、不透明度 0.85）与相册保存链路需真机确认。
5. Wratten 滤镜在真实光谱/渲染下的色偏未验（模拟器 mock）。
6. 批量套配方后缩略图刷新（`refreshThumb`）在真机的耗时与观感未验。

## ⑥ 文档

- 新增 `doc/05-开发文档/153-v0.53-批量与滤镜等.md`（六项：现象 → 改法 → 验收数值）
- `doc/05-开发文档/45-FR实现对照表.md`：新增 `## v0.53.0 追加（FR-178 ~ FR-183）`；FR-166 实现位置改为 `components/BatchSheet.ets`
- `doc/00-项目总览与路线图.md`：版本行 → v0.53.0
- `doc/05-开发文档/11-真机测试清单.md`：追加 §15.51（8 条，模拟器已验/真机待验）

## ⑦ 补：Wratten 滤镜面板（缺失报告项，本轮补完并自测）

- **现象**：前期 › 光学无镜头彩色滤镜入口；上一代理在构建前被终止，报告缺失。
- **改法**：`model/cameraFilters.ets`（9 档：无 + `w8/w11/w12/w15/w21/w25/w47/w58`，id 与引擎 `kCameraFilters[].name` 一致）；`pages/S2Editor.ets#cameraFilterRow` 横滑药丸（`PILL_H` 高、`responseRegion` 热区 44vp），选中态读 `vm.shootText('camera_filter')`，空串即「无」；只走 SHOOT 层，`commitShoot()` 不重建几何。
- **验收**：`30-filter-panel.jpeg`（9 档全部可见，含「无」）；`31-w11-selected.jpeg`（选 `No.11 黄绿`，chip 选中态 + 状态行变化）；`32-undo.jpeg`（撤销回「无」）。构建 `BUILD SUCCESSFUL`，无编译错误。
