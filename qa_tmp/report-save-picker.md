# 非图库导出改走官方保存选择器 · 报告（2026-11-09）

## 0 背景

华为审核原文：「导出里面如果不是导出到图库都要调用官方 api 让用户自己选择保存位置，现在这种导出用户看不到导出的文件。」

本轮把所有**不进图库**的导出（16bit TIFF、`.cube`、批量非相册项、参数卡兜底）统一改为
`picker.DocumentViewPicker.save()`：用户选目录 → 写进用户选定 URI；取消就是取消，不再写回
`filesDir/exports`。图库路径（`photoAccessHelper` + `SaveButton`）保持不变，只有图库不可用时才降级。

## 1 改动清单（file:line）

### 1.1 新统一出口

| 文件 | 位置 | 内容 |
|---|---|---|
| `app/entry/src/main/ets/services/saveDialog.ets` | `:26` | `bindSaveDialogContext(context)` |
| 同上 | `:62` | `requestSaveUris(fileNames, mime, logPath)`：**一次** picker 拿 N 个 uri；空/异常 → null（取消） |
| 同上 | `:114` | `saveToUserLocation(fileName, mime, writer, logPath)` → `saved | canceled | failed` |
| 同上 | `:128` | `saveManyToUserLocation(fileNames, mime, writers, logPath)` |
| 同上 | `:147` | `writeBytesToUri(uri, ArrayBuffer)`（JPEG 内存字节） |
| 同上 | `:168` | `copyFileToUri(srcPath, destUri)`（TIFF/CUBE/批量分块复制，1 MB） |
| `app/entry/src/main/ets/model/saveOutcome.ets` | `:21` | `decideSaveOutcome()`：空/null → `canceled` |
| 同上 | `:26` | `decideManySaveOutcome()`：数量不符 → `failed`，空 → `canceled` |

### 1.2 导出服务

| 文件 | 位置 | 改动 |
|---|---|---|
| `app/entry/src/main/ets/services/exportService.ets` | `:47` | import 统一出口 |
| 同上 | `:122` | `ExportRequest.stagingOnly`：批量只写 staging |
| 同上 | `:158` | `ExportResult.canceled` |
| 同上 | `:643-686` | JPEG 图库不可用 → `saveToUserLocation`；取消返回 `via: 'canceled'` |
| 同上 | `:1090` | `exportsDir()` → `stagingDir()`，路径 `${filesDir}/staging` |
| 同上 | `:1275-1335` | 16bit TIFF 相册失败 → picker；取消删 staging，返回 `canceled` |
| 同上 | `:1431-1455` | `.cube` 写 staging → picker → 复制后删 staging；日志 `CUBE saved uri=…` |

### 1.3 批量

| 文件 | 位置 | 改动 |
|---|---|---|
| `app/entry/src/main/ets/services/batchExport.ets` | `:109` | `BatchOutput { id, name, path }` |
| 同上 | `:214-238` | 全部渲染完后 **一次** `saveManyToUserLocation`；取消整批；失败逐项记 failed |
| 同上 | `:384` | `exportJpeg(..., stagingOnly: true)`，不再逐张走 picker |
| 同上 | `:524` | `cleanupOutputs()`：成功/取消都删 staging |
| `app/entry/src/main/ets/pages/S1Home.ets` | `:1660` | 结果页：`已取消保存（未写入任何文件）` / `已由你选择位置保存 N 张` |

### 1.4 参数卡

| 文件 | 位置 | 改动 |
|---|---|---|
| `app/entry/src/main/ets/services/cardService.ets` | `:278` | `CardSaveResult { outcome, uri }` |
| 同上 | `:287` | `saveCard()` 改为 picker，不再写 `filesDir/exports` |
| `app/entry/src/main/ets/components/ExportPanel.ets` | `:234` | 适配新返回值；取消/失败/成功三种 toast |
| `app/entry/src/main/ets/viewmodels/EditorVM.ets` | `:3551` | 自动参数卡兜底同样走 picker；取消/失败不报错 |

### 1.5 VM / UI 状态与文案

| 文件 | 位置 | 改动 |
|---|---|---|
| `app/entry/src/main/ets/viewmodels/EditorVM.ets` | `:250` | `ExportState` 增加 `'canceled'` |
| 同上 | `:1598` | `bindSaveDialogContext(context)` |
| 同上 | `:3470-3485` | JPG 取消分支；取消时放弃预留的参数卡资产 |
| 同上 | `:3640-3655` | DI 取消分支 |
| 同上 | `:3700-3715` | LUT 取消分支；成功时 `exportPath = result.uri` |
| `app/entry/src/main/ets/components/ExportPanel.ets` | `:476` | 新增 `canceledBlock()`（「已取消保存」+「重新导出」） |
| 同上 | `:502` | done 文案改「已由你选择位置保存」 |
| `app/entry/src/main/ets/pages/S2Editor.ets` | `:4316-4319` | JPG toast：相册 / 你选择的位置 / 已取消 |
| 同上 | `:4356-4366` | TIFF/LUT toast 同上 |

### 1.6 文档 / 测试

- `doc/05-开发文档/102-导出落盘与引擎日志.md`：更新 §9.3，新增 §9.6「非图库导出必须走官方保存选择器」。
- `doc/05-开发文档/145-上架审核问题台账.md`：新增 AP-008（2026-11-09，处理中），汇总 8 条。
- `engine-ohos/tests/arkts/saveOutcome.test.mjs`：7 项；`run.sh` 增加拷贝与执行。

## 2 静态验收（原命令）

```
$ grep -rn "files/exports\|filesDir}/exports" app/entry/src/main/ets
0 hits

$ grep -rn "DocumentViewPicker" app/entry/src/main/ets
components/PresetSheet.ets:238 / :304        # 既有：配方导出
pages/DiagnosticsPage.ets:386                # 既有：诊断导出
pages/S1Home.ets:935                         # 既有：批量配方导入
services/imageService.ets:852                # 既有：导入
services/logExportService.ets:81             # 既有：日志导出
model/saveOutcome.ets:6                      # 注释
services/presetService.ets:296               # 注释
services/saveDialog.ets:2 / :75              # ★ 新增统一出口（导出调用点）
```

## 3 取消语义

- `DocumentViewPicker.save()` 返回空数组 → `requestSaveUris` 返回 null → `saveToUserLocation` 返回 `'canceled'`。
- picker **抛异常**同样按 `'canceled'` 处理（不同机型取消行为不一致）。
- 取消后：JPEG/TIFF/CUBE/批量/参数卡均返回 `canceled`，**不写** `filesDir/exports`，并清理 staging。
- 页面统一 toast「已取消保存」；批量结果页显示「已取消保存（未写入任何文件）」。
- `decideSaveOutcome` 单测固定了 `[] / null / undefined → canceled`。

## 4 批量语义

- 先逐张渲染并写应用内 staging（`stagingOnly: true`）。
- **整批只弹一次 picker**：`newFileNames` 传入本轮 N 个文件名，一次拿到 N 个 uri。
- 逐张 `copyFileToUri(staging, userUri)`；任意一张写失败 → 整批判 `failed`（已写文件保留）。
- 用户取消 → 整批 `cancelled`，`ok` 为空，清理全部 staging。
- 数量不匹配（系统少返回/多返回）→ `failed`，由 `decideManySaveOutcome` 判定。

## 5 编译验证

命令（不构建发布包、不改版本号）：

```
cd app
DEVECO_SDK_HOME="D:/Software/DevEco Studio/sdk" \
  "/d/Software/DevEco Studio/tools/hvigor/bin/hvigorw" default@CompileArkTS --no-daemon
```

- 修掉本轮唯一错误（`batchExport.ets:220` async 箭头函数返回 number）后，曾得到 `BUILD SUCCESSFUL`。
- 当前最后一次全量编译：`COMPILE RESULT:FAIL {ERROR:6 WARN:371}`，**6 个错误全部在未触碰文件**：
  `services/presetService.ets:347/376`、`services/presetPreviewService.ets:276`、
  `pages/S7Market.ets:248/249`（另有重复计数）；与本轮 `saveDialog` / `exportService` /
  `batchExport` / `cardService` / `EditorVM` / `S2Editor` / `ExportPanel` / `S1Home` 无关。
  这些文件在本轮期间被并行改动，需由对应代理收口。

单测：

```
bash engine-ohos/tests/arkts/run.sh
...
all 7 checks passed
```

## 6 遗留 / 真机待补

1. 设备离线（`hdc list targets` 无设备），未做真机 picker 路径验证；需实测 TIFF / LUT / 批量 N 张 / 参数卡四类。
2. picker 返回的 URI 权限因机型/系统版本可能有差异；`copyFileToUri` 用 `OpenMode.CREATE|TRUNC` 打开，若某机型只给只写权限需补回读校验。
3. 旧版本残留的 `filesDir/exports/` 不再被清理页列出（已改为 staging）；如需兼容旧安装，可后续加一次性迁移/清理。

---
改名文件：`services/saveDialog.ets`、`model/saveOutcome.ets`；改 `exportService` / `batchExport` / `cardService` / `EditorVM` / `S2Editor` / `ExportPanel` / `S1Home` / `storageService` / `debugService` / `S6Settings` / 两篇文档 / 测试。
grep：`files/exports|filesDir}/exports` → **0 命中**；`DocumentViewPicker` 新出口在 `services/saveDialog.ets:75`。
批量：**一次 picker**（`newFileNames` 数组 + 逐张 copy）。
编译：本轮文件无错误；最后一次全量编译仅剩并行改动的 `presetService` / `presetPreviewService` / `S7Market` 共 6 个错误。
遗留：真机 picker 路径未验、部分机型 URI 写权限差异、旧 `filesDir/exports` 残留未迁移。
