# report-v0550-device-r2（真机补验）

> 来源：真机补验代理的交付内容，由主会话抽查证据后落盘（子代理环境不允许写 .md）。接 `report-v0550-device.md`。
> 设备：HBN-AL00（`2NP0224A10015764`）。包：**debug** 0.55.0 / 5500（未重装，`updateTime` 1794394438508 未变），**不作性能结论**。
> **补验没有做完**：22:39 代理主动停手，因为另有一个 uitest 客户端同时在驱动这台手机。
> 证据：`qa_tmp/device-v0550/R2-*`（106 个文件），过程在同目录 `notes.txt`。没有改源码、没有构建、安装或 git 操作。

## 干扰与误点（先看）

1. **另有 uitest 客户端在驱动手机**（22:26 起，到停手时仍在）：22:32:06–10 新建了 9 个项目，并打开过 `mwc2lyrq8sni`（recipe mtime 变为 22:33:02）等项目。21:14:33 还有一个 hdc 客户端装并启动了 `com.ohport.soundscape`。都不是本代理的操作。
2. **一次点击落进了别的应用**：21:14:42 的 (884,2550) 落进刚抢到前台的 soundscape 窗口（`R2-11-unexpected-fg.jpeg`，未见选中声音）。之后的点击都加了前台守卫。
3. **两次点击落在首页而不是编辑器**（22:27:21、22:27:26，LATENT 被别人冷启动后）：第 1 下点中首页上一个弹层（`Click try accept SheetWrapper`），第 2 下无响应。这段时间没有相册或文件选择器的启动记录。
4. 机主本人同时在用手机：21:17 点过温度（已撤回）、21:29–21:30 在测试项目上换过边框和胶片、21:40 起点完新手教程 8 步、22:04 取消了批量套配方的保存选择器。

## 结果

| 项 | 结果 | 验收数值 / 日志原文 |
|---|---|---|
| DNG 项目切回无边框 | PASS | 打开时停在 120_6x6 失败态；切后 `set_params: {"overscan_active":false}` → `frame: pixelmap 1421x1065` → `render: end full -> full`。成片 4:3，片门裁切 w=0.888 关边框后仍留在几何里（是否预期未核实） |
| B 翻转 + 边框对比对齐 | PASS（看图判断） | 水平翻转 key `p4\|1600x1067\|0\|10\|0.01641,0.00000,0.96717,1.00000`，加垂直翻转 `…\|0\|11\|…`；`picture rect: cx=0.49684 cy=0.50117 w=0.95694 h=0.69061 tilt=-0.210deg canvas=1672x1545 gates=1 vertical=0`（沿用翻转前那条） |
| D 显影中点调色「重置」被拦 | PASS | `21:26:53.076 render: rebuild fast=1` → `.274` 点击 → `21:26:54.356 render: end`；其间无 `graded` / `history: push`，读数仍 +6。拦截来自 `renderingLock()`（`S2Editor.ets:7427`） |
| D 「重置」热区 | PASS（部分） | Text 149×95 px ≈ 43.9×28 vp；上方 5.9vp、下方 5.9vp 触发；上方 12.1vp 不触发。没有严格点在 8vp 边界；下方热区外对照点无效 |
| F 新手教程重置后立即重播 | PASS | `[TOUR] home show 373.3333333333333x842.6666666666666 step=1/8`（21:40:30.084） |
| F 导入取消提示、`device ram` 行 | 需人工 | 只能经系统选择器或相册 |
| G 批量「预览画质」长边 ≤1600 | PASS | 样张 `fit long edge 1600 → 1600x1478`；DNG `→ 1600x1199`；取回文件实测一致 |
| G 批量不改项目裁切 | PASS | 保存选择器 Back 取消：`export: picker canceled`，「成功 0 张 / 已取消保存」，两个 recipe.json mtime 未变 |
| G 完整档 3400 | 部分，仅日志 | `export: mock upscale 1684x1557 → 3400x3144`（主会话在证据里核到这一行），文件没取回 |
| G 批量套配方第 2 张（16bit） | **FAIL** | 见 BUG-D |
| G 套配方后 recipe 保留来源字段 | 需人工 | 写回只在保存成功后（`batchExport.ets:255`），保存要往用户文档目录写文件 |
| G 编辑器导出 vs 批量导出像素差 | 取景色调一致，颗粒级不同 | 缩到同尺寸：逐像素 mean 3.15/255、max 175、>8 的像素 20.2%；高斯 r=12 后 mean 0.40、max 8；平均 RGB 58.20/68.79/78.39 对 58.14/68.72/78.30；最佳位移 (0,0) |
| G 市场页预览 | 仅被动证据 | `files/market-previews` 只有 `film_kodak_portra_800_560x374_42e5623c.jpg`，无 `_push1`；页面截图未验 |
| G 配方面板圆钮 / 角标截图 | 未验 | `R2-35-presetsheet.jpeg` 实际是首页，不能当证据 |
| G 改配方后先旧图后新图 | 未验 | 要改「我的配方」，会动用户已有配方，建议人工 |
| H UI 合规 | 本轮没有新测 | 顺带数据：转场 MainPage 249/246 ms、S2Editor 280/252/255 ms、Splash→Main 266 ms；顶栏圆钮 128 px ≈ 37.7 vp |

## 新问题与根因

### BUG-D（新）批量套「半格 复古」时 16bit DNG 那张渲染失败

- 复现：首页多选两个测试项目 → 批量套配方 → 半格 复古 → 开始。
- 日志（代理报告）：`batch: gate … kind=engine refit=false aspect=1.333 src=3474x2314` → `render: FAILED status=-5 … overscan: a 3474 x 2314 frame is not the 135_half gate's shape (24 x 18)`。主会话在 `R2-*.txt` 里没 grep 到这行 FAILED 原文，证据待补核。
- 根因判断：`model/gateCrop.ets:74-83` 因项目里残留的 4:3 裁切判成 `kind:'engine'` 交给引擎，而引擎校验的是裁切前的画幅。与 BUG-A / C 同根。

### 观察 2 → 确认为 bug：顶栏重置后调色页一直显示「参数已改 · 松手后重建负片」

- 复现：项目选了胶片 → 停在「调色」页 → 点顶栏重置。渲染正常结束，但提示不消失，切到「印相」再回来才恢复（`R2-obs2-after-reset.jpeg`，主会话看过：读数 0，提示仍在）。
- 根因（代理读代码）：`committedShoot`（`EditorVM.ets:1037`，主会话确认是普通 private 字段）不是 `@Trace`，`pendingShoot`（`:1175`）只追踪到 `shoot`；回写 `committedShoot` 不触发重算。
- 建议：给 `committedShoot` 加 `@Trace`，或回写处自增一个 `@Trace` 版本号。

### 观察 (a) → 确认：边框开着时裁切框盖住整张带片基的画布

- `S2Editor.ets:2457` 给 `CropOverlay` 的 rect 是 `imageRectValue()`，比例取带片基的成片画布；片门画面区 `pic()`（`:544`）只给对比用。
- 建议：边框开着且 `vm.pictureRect !== null` 时裁切层改用 `pic()` 的矩形。

### BUG-A / C 触发条件比上一轮记录的更宽

- **只做水平翻转（无自由裁切）** 时选 135_half / XPAN / 645 全部失败。
- 16bit 源 + 120_6x6 打开即失败：`a 1600 x 1065 frame is not the 120_6x6 gate's shape (56 x 56)`。
- 根因：`EditorVM.ets:3365` `if (!isNeutralGeometry(this.geometry)) return false;`（主会话确认该行存在）；引擎校验在 `engine-ohos/upstream/engine/src/pipeline/overscan.cpp:533-541`，容差 5%。

### BUG-B 再次复现

副标题英文原话在渲染恢复后、换项目后仍显示；出口是 `S2Editor.ets:7540-7556` 的 `statusNote()`。

### 其它

- `S1Home.ets:759` 的 `applyPresetToSelection` 全工程没有调用点，是死代码。
- 材料页副标题出现过「已退出安全模式，重新显影」（`EditorVM.ets:725`），来源未查。

## 手机上的状态

- 应用仍是 0.55.0 / 5500 debug 包，停在别人打开的项目的编辑器「材料 > 边框」页。
- 用户原有 7 个项目的 recipe.json mtime 与基线逐行一致（22:37:58 核对）。
- 测试项目 `mwc0azjl3yiz`：Gold 200 + 135 全画幅 + 水平翻转。`mwc2lyrq8sni`：22:32 后被另一个客户端改写过，当前内容未核对。
- 另一个客户端新建的 9 个项目：`mwc7wse6n8rx`、`mwc7wsn572lo`、`mwc7wtbmfhj4`、`mwc7wtm7j29l`、`mwc7wu06efem`、`mwc7wue7etfl`、`mwc7wurgr5oo`、`mwc7wv3pl339`、`mwc7wvhlaxj4`。
- 代理留下的文件：`cache/share/` 下 3 个 `latent_share_*.jpg`；`/data/local/tmp/` 下 `dv.json`、`dv.jpeg`、`dv2.json`、`dv2.jpeg`、`dv2h.jpeg`；`Download/latent_qa_v0550_sample-raw.dng/` 仍在。
- 新手教程标记被重置过，机主已重新点完。

## 仍未验

配方面板截图、市场页截图、改配方换图、图标 ≥8vp 的 dumpLayout 抽测、完整档成片文件、需人工的三项。建议等另一个客户端停手后再补。
