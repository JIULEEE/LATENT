# 报告 · 导出面板的「分享」

版本：**不改版本号**（仅 UI/服务层改动，构建 `assembleHap` 通过）
日期：2026-11-09
用户原话：「然后分享在导出里面并没有做，你看怎么弄吧」

## 1. 现象与根因

- 结果区原本有「分享」按钮（`components/ExportPanel.ets` 旧 `doneBlock`），但：
  `enabled(this.vm.shareUri.length > 0)` —— `shareUri` 只在导出成功后才赋值。
- 因此「没先导出」时按钮是灰的；点了只 toast「先导出一次」，用户看到的就是「没做」。
- 16bit TIFF / `.cube` 其实**已经**在成功时回填 `shareUri`（见 §3），但入口只有结果区，
  导出前完全不可见。

## 2. 改动清单（file:line）

| 文件 | 位置 | 改动 |
|---|---|---|
| `app/entry/src/main/ets/model/exportPolicy.ets` | `shouldPrepareShare` / `shareActionLabel`（文件末尾，新增） | 纯函数：`shareUri 空 && exportState !== 'running'` 才按需生成；按钮文案「准备中…」/「分享」 |
| `app/entry/src/main/ets/viewmodels/EditorVM.ets` | `250` 后新增 `SharePrepResult` | 按需分享返回 `{ok, uri, path, name, reason}` |
| 同上 | `3747` `prepareShareJpeg()` | 渲染 preview 档 → `exportJpegFile` 以 `stagingOnly + stagingDir=${cacheDir}/share + fileName=latent_share_<ms>.jpg` 写临时 JPEG；不碰 `exportState`；full 档导出销毁会话后先 `rebuildShoot` |
| `app/entry/src/main/ets/services/exportService.ets` | `127` `stagingDir?`、`132` 起 `fileName?` | `ExportRequest` 新增 staging 目录与文件名覆盖 |
| 同上 | `387-388` | 文件名优先 `request.fileName` |
| 同上 | `652-653`、`702-714` | `writeFilesCopy(..., request.stagingDir)`，默认仍是 `filesDir/staging`（批量导出不受影响） |
| `app/entry/src/main/ets/components/ExportPanel.ets` | `18` import、`101` `shareBusy` | 引入 `shouldPrepareShare/shareActionLabel`、新增生成中状态 |
| 同上 | `310-338` `shareCurrent()` | 有 uri 直接分享；无 uri 先 `prepareShareJpeg()`；生成中禁用；失败 toast 带原因 |
| 同上 | `347-361` `sharePill()` | 结果区药丸（原位置），忙碌时「准备中…」+0.55 透明度 |
| 同上 | `369-384` `shareRow()` | **导出前**的全宽「分享」入口，与「保存到相册」并列 |
| 同上 | `621`、`774` | 结果区 / 待导态分别挂上两个入口 |
| `app/entry/src/main/ets/services/shareService.ets` | `42/71/74` | 日志统一为 `share: failed reason=…` / `share: canceled code=…` |

未改：`app/AppScope/app.json5`（版本号）；`pages/S2Editor.ets`。

## 3. 四条路径走查（实际分支）

1. **导出前点分享**（idle，`shareUri=''`）
   `ExportPanel.ets:774 shareRow()` → `:310 shareCurrent()` →
   `shouldPrepareShare('', 'idle') === true`（`model/exportPolicy.ets`）→
   `EditorVM.ets:3747 prepareShareJpeg()` → `exportService.ets:652` staging 分支
   （`via='staging'`，path=`<cacheDir>/share/latent_share_<ms>.jpg`）→
   `shareImage(context, fileUri, name, general.jpeg)`。
   生成中按钮「准备中…」并禁用；失败 toast `分享准备失败：<reason>`。

2. **导出后点分享**（JPG done）
   `ExportPanel.ets:621 sharePill()` → `:310 shareCurrent()` →
   `vm.shareUri` 非空 → `shouldPrepareShare(...) === false` →
   直接 `shareImage`（图库 uri；picker 时为用户选定 uri）。

3. **TIFF 导出后点分享**
   `EditorVM.exportDI()` 成功：`EditorVM.ets:3662-3663`
   `shareUri = result.uri.length > 0 ? result.uri : fileUri(result.path)`；
   `shareName = result.name`。点分享直接命中路径 2；
   `shareUtdFor('.tif') → general.tiff`（`shareService.ets:92-97`）。

4. **`.cube` 导出后点分享**
   `EditorVM.exportLUT()` 成功：`EditorVM.ets:3723-3724`
   `shareUri = result.uri`（用户选定位置），`shareName = result.name`；
   `shareUtdFor('.cube') → general.plain-text`。

补充：导出被取消时 `shareUri` 被清空（`EditorVM.ets:3478/3649/3711`），
面板进入 `canceled` 态；此时若想分享，可从「重试/再导一张」回到待导态后走路径 1。

## 4. 单测

`engine-ohos/tests/arkts/share.test.mjs`（已注册进 `run.sh`）：

```
1. 何时需要按需生成分享 JPEG
  ok   没导出过（uri 空 + idle）→ 需要
  ok   导出完成但没回填 uri（done + 空）→ 需要
  ok   已有图库/picker uri → 直接分享，不重复渲染
  ok   导出进行中（running）→ 不生成，按钮置灰
2. 按钮文案
  ok   生成中显示「准备中…」
  ok   空闲显示「分享」
3. 面板源码：分享入口不再被 shareUri 置灰
  ok   ExportPanel 不再有 enabled(this.vm.shareUri.length > 0)
7 passed, 0 failed
```

`bash engine-ohos/tests/arkts/run.sh` 全量通过（share 组 7 passed）。

## 5. UTD 对照表

| 文件 | `shareUtdFor` | 备注 |
|---|---|---|
| `.jpg/.jpeg`（含按需生成 `latent_share_*.jpg`） | `general.jpeg` | 默认分支 |
| `.tif/.tiff`（16bit DI） | `general.tiff` | 与扩展名匹配 |
| `.cube` | `general.plain-text` | 系统无 LUT 类型，用纯文本避免“不支持的类型” |

## 6. 构建与静态检查

- `hvigorw assembleHap --no-daemon`：`BUILD SUCCESSFUL in 13 s 166 ms`（未构建发布包、未改版本号）。
- `python engine-ohos/scripts/check-ui-compliance.py`：`检查 55 处图标 · FAIL 0 · WARN 0 · RESULT: PASS`。
- 新入口热区：结果区药丸沿用 `height(36)+responseRegion(height:44)`；待导态全宽按钮
  `height(METRICS.touchMin=44)`，满足 ≥44×44vp。

## 7. 首页分享（说明，未改）

`pages/S1Home.ets` 的 `share()`（约 `1297`）直接分享项目库 `preview.jpg`；
没有导出过时提示「先在编辑器里导出一次」。它与导出面板的差异是：
导出面板现在有一条「按需生成 3400 JPEG」的兜底路径，所以同一项目在编辑器里总能分享；
首页仍以最近一次导出的 `preview.jpg` 为准。本轮未改首页。

## 8. 遗留

- 真机未在线（`hdc list targets` 为空）：分享面板弹出/取消、`cacheDir/share` 落盘、
  TIFF/cube 的接收方兼容性均**未真机验收**，需真机补测。
- `cacheDir/share` 下的历史 `latent_share_*.jpg` 依赖系统缓存清理；本轮未做主动淘汰
  （单个文件约数 MB，系统可随时回收 cacheDir）。
- 首页分享仍要求先导出，未统一成按需生成。

---
按钮现在何时可用：始终可用（导出中与生成中置灰，生成中显示「准备中…」）。
按需生成的落点：`cacheDir/share/latent_share_<毫秒时间戳>.jpg`。
TIFF/cube 是否回填 shareUri：是（原有逻辑，`EditorVM.ets:3662/3723`，本轮核实未改）。
单测数：7 项（share.test.mjs），run.sh 全量通过。
遗留：真机验收待补；cacheDir 分享副本未主动淘汰。
