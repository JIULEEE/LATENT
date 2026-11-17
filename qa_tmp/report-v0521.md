# v0.52.1 审查修复报告（B1/B2 + M1–M16 + m1–m16）

- 版本：**5201 / 0.52.1**（`app/AppScope/app.json5`，本轮唯一写入者）
- 基线：`qa_tmp/review-v0520.md`（结论「不建议签收」）
- 引擎未改（SPIR-V 45/45，`build-hap.sh --app` 不重建引擎）
- 仓库无 `.git`，无法提供 commit；以下 file:line 均指本轮修改后的文件。

## 一、Blocker

### B1 教程浮层吃触摸 —— 已修，模拟器 PASS

**问题**：`TourOverlay` 由 `OverlayManager.addComponentContent()` 挂在窗口级 wrapper 上；实测无论根节点 `Transparent`、`responseRegion`、`HitTestMode.None` 还是把根缩到气泡矩形，洞口点击都到不了编辑器真实控件。定位过程见 `qa_tmp/s3..s22.jpeg`：同一坐标关掉教程后可点、开教程不可点，且缩小根节点直接不渲染。

**改法（架构调整）**
1. `app/entry/src/main/ets/components/TourOverlay.ets:153` `maskBlock` 与 `:184` 高亮描边均 `HitTestMode.None`；根 Stack（`:283-287`）`hitTestBehavior(HitTestMode.Transparent)`，气泡 `Column` 保持默认命中。
2. `app/entry/src/main/ets/pages/S2Editor.ets:3704`：`TourOverlay` 改为 **S2Editor 根 Stack 的最后一个兄弟节点**，不再走 OverlayManager。
3. `S2Editor.ets:1110` `scheduleTour()`（未 seen 则 400ms 后弹）、`:1131` `showTourInline()`（`window.getLastWindow().getWindowProperties().windowRect` → px2vp，失败退 display）、`:1144` `hideTour(markSeen)`；`onPageShow :1158` 只收起不写 seen（M8），`onPageHide :1267` / `aboutToDisappear :1287` 清定时器并收起（M7）。
4. `app/entry/src/main/ets/pages/MainPage.ets`：移除 TourHost/tourTimer/scheduleEditorTour/tourScreen/showTour/abandonTourIfShowing 与 display/window 导入；只保留 `restartTour()` 的 `setTourSeen(false)` + 回首页。

**证据（模拟器 1276×2848）**
- 日志：`[TOUR] inline show 364.57x813.71` → `[TOUR] step 2` → `[TOUR] step 3` → … → `[TOUR] step 6` → `[TOUR] finish completed=true`。
- 步骤 3/6 点击真实胶囊「印相」(498,2620)：`qa_tmp/s24.jpeg` 显示教程仍在 3/6，底部参数区已从「材料」切到「印相」（黄色高亮）。
- 步骤 6/6 点击真实右上导出 (1153,241)：`qa_tmp/s29.jpeg` 显示教程仍在 6/6，导出下拉（分享 3400 长边 / 原尺寸 / 高像素 / TIFF / LUT / 保存）已展开。
- 完成教程后 `latent_tour` preferences 回读 `<bool value="true"/>`；再次进编辑器不再弹。

### B2 分享/配方预览文件无法回收 —— 已修，模拟器 PASS

**改法**
- `app/entry/src/main/ets/services/storageService.ets:163` 新增 `share`（`${context.cacheDir}/share`，「分享临时文件」），`:168` 新增 `presetPreviews`（`${filesDir}/preset-previews`，「配方预览缓存」）；两者 `kind:'dir' / action:'clear' / clearable:true`。`:337` `purgeDir()` 递归删除、`:457` `clearTarget()` 对 dir 走 `purgeDir`，`accumulate()` 本就按 dir 递归统计。
- `storageService.ets:426` 新增 `pruneShareCopies(context, keepPath)`：只保留本次分享文件，删除 `cache/share` 下其它 `latent_share_*`；`EditorVM.prepareShareJpeg` 成功后调用（`EditorVM.ets:3790` 附近）。

**证据（模拟器）**
- `qa_tmp/l6.json`：新增两行存在——
  - `分享临时文件` bounds `[112,1767][428,1829]`，说明「按需分享生成的 latent_share_*.jpg · 删掉不影响相册成片」，0 B。
  - `配方预览缓存` bounds `[112,2006][428,2068]`，说明「配方市场卡片预览 · 重进页面会自动重渲」，413 KB。
  - 顶部「可清理 416 KB」「已用 18 MB」。
- 点该行「清理」→ 确认弹窗「确认清理」→ `qa_tmp/l9.json`：该行 **0 B**，顶部「可清理 **3.4 KB**」，状态文案「已清理「配方预览缓存」，释放 **413 KB**」；shell `du` 目录由 428 KB 变 8 KB。
- 说明：本次模拟器未产生真实分享成品，`分享临时文件` 保持 0 B；`pruneShareCopies` 逻辑已随包编译，真机连续分享两次时复验「只留 1 份」。

## 二、Major（M1–M16）

| # | 问题 | 改法（file:line） | 证据/状态 |
|---|---|---|---|
| M1 | 分享结果未回填，重复准备 3400px | `components/ExportPanel.ets:329` 分享成功后写 `vm.shareUri / vm.shareName` | 编译通过；`prepared.ok` 分支复用，下一帧 `shouldPrepareShare` 不再触发 |
| M2 | 分享与导出并发抢 `renderExportPixels` | `viewmodels/EditorVM.ets:965` 新增 `prepShareBusy`；导出入口 `:3411` 与分享入口 `:3763` 双向互斥，`finally` 释放 | 编译通过；提示「正在准备分享/稍后再导出」 |
| M3 | 无 thumbPath 的 mine 配方永远 sample | `pages/S7Market.ets:490` `loadPresets()` 调 `requestMinePreviews()`（:520 附近），对非 thumbPath 的 mine 读 body 入预览队列 | 编译通过 |
| M4 | `mineCard()` 每帧同步 `load()`、`presetSections()` 每帧重建 | `S7Market.ets:512` `rebuildPresetCards()` 仅在 `loadPresets()` 后重建；`presetSections()`/`presetCardByKey()` 只查 `presetCards` 缓存 | 编译通过；偏差：mine 的 body 仍在 `loadPresets` 时读一次（避免详情页首帧空白），未做完全惰性 |
| M5 | 预览 delta 缺 local/geometry | `services/presetPreviewService.ets:307` `applyDelta()` 追加 `localJson(normalizeLocalAdjust(...))` 与 `geometryJson(parseGeometry(...))`（非中性才写） | run.sh `preset` 44 项含 local/geometry 合并断言 |
| M6 | JPEG 写非原子、不校验、坏缓存不失效 | `presetPreviewService.ets:436` tmp+rename；`:370` `findOnDisk` 校验 `size>1024` 并删坏文件；`:193` 新增 `invalidate(key)`，`S7Market.ets:2023` `invalidatePreview()` 清路径并重新入队（卡片 :2051 / 详情 :2326 的 `onError`） | 编译通过 |
| M7 | 400ms 定时器在返回首页后仍弹教程 | 教程调度迁入 `S2Editor`：`:1110` 定时器、`:1267` `onPageHide` 与 `:1287` `aboutToDisappear` 均 `hideTour(false)` 清定时器 | 模拟器进出编辑器无首页误弹 |
| M8 | 回前台 `onPageShow` 无条件写 seen | `S2Editor.ets:1158` 仅 `hideTour(false)`；seen 只在 `:3712` 完成/跳过回调写 | 模拟器切后台回来教程收起、`latent_tour` 未被改写 |
| M9 | 教程坐标取整屏 display | `S2Editor.ets:1131` 优先 `window.getLastWindow().getWindowProperties().windowRect`，失败退 display | 日志 `364.57x813.71`（=窗口 vp，不是 1276×2848 整屏） |
| M10 | `bundledSample` 写 fd 未切片 | `services/bundledSample.ets:36` `raw.buffer.slice(byteOffset, byteOffset+byteLength)` | 编译通过；修掉大 buffer 带别处字节 |
| M11 | `factor>=1` 把 live PixelMap 交给 `packToFile` | `services/presetService.ets` `writeThumb` 的 else 分支改为 `readPixelsToBuffer` + `createPixelMap` 独立 copy 后再编码 | 编译通过 |
| M12 | `restartTour` 先清 seen 再关浮层会被写回 true | 浮层已移入编辑器；`MainPage.ets:196` 只 `setTourSeen(false)`，无浮层回调可写回 | 编译通过 |
| M13 | `tour.ets` `flush()` 未 await | `services/tour.ets:140` `prefs.flush().catch(...)` | 编译通过 |
| M14 | 分享配方用 PLAIN_TEXT | `S7Market.ets:2675` 新增 `presetShareUtd()`：按 `.latentpreset` 扩展名取 UTD，失败回落 `UniformDataType.FILE`；:723 使用 | 编译通过（首次编译 `GENERAL_FILE` 不存在，已改 `FILE`） |
| M15 | `writeBytesToUri` 用 `bytes.buffer` 隐式契约 | `services/exportService.ets:674` 改为 `bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset+bytes.byteLength)` | 编译通过 |
| M16 | 教程导出高亮框 38 小于 44 热区；市场 chevron 需实测 | `model/tourGeometry.ets` `exportRect` 按 44×44 外扩 3vp；`S7Market` 返回 chevron 已包 40×40 + `responseRegion` 44×44 | `tour.test` 已改为 44 宽高、断言右/下各 +3；9 组通过 |

## 三、Minor（m1–m16）

| # | 改法 | 状态 |
|---|---|---|
| m1 | `model/preset.ets:180` `shareFileName()` 先 `normalizePresetName`（≤24 字）再替换非法字符；导出/分享/写盘统一使用 | 编译通过 |
| m2 | `presetService.exportToFile()` 改为 `copyBody + metaForBody`，不再复制含 `thumbPath` 的 preset.json | 编译通过 |
| m3 | `presetService.readTextFromUri():479` 8 MB 上限 + 64 KB 分块循环，空文件/超限给中文错误 | 编译通过 |
| m4 | `model/preset.ets:426-434` `ApplyPlan` 增加 `geometryChanged / localChanged`（`sameJson` 比较） | preset_test 新增 3 条断言通过 |
| m5 | `model/localAdjust.ets:147/150/178/182` length 夹到 0.02–2、ev 夹到 −8–8（UI 滑杆仍 0.02–1 / −3–3），与引擎 `io.local_mask_length [0,2]`、`io.local_adjust_ev [-8,8]` 对齐 | localAdjust 11 项通过 |
| m6 | `pages/EditorGuidePage.ets:672` 底注 v0.51.0 → v0.52.0（指南内容版本） | 编译通过 |
| m7 | `S7Market.loadPresets()` 合并旧 `presetThumbs/presetStages`，仅新出现的 id 置 loading，避免整表闪 loading | 编译通过 |
| m8 | `presetPreviewService.cancel()` `epoch += 1`；任务带 `epoch`，在 open/render/write 后与 catch 入口校验，取消后旧任务不再写文件 | 编译通过 |
| m9 | 删除 `ensureFallback()` 复制 `_fallback_*.jpg` 的逻辑；sample 阶段直接发 `path=''` 由 UI 走 rawfile | 编译通过；旧包遗留文件已在 B2 清理中删除 |
| m10 | `writeJpeg` 的 `openSync` 移入 try，catch 关 fd + 删 tmp，finally release packer/pixelMap | 编译通过 |
| m11 | 同 M11（独立 PixelMap copy） | 编译通过 |
| m12 | 同 M12（浮层迁出 MainPage） | 编译通过 |
| m13 | 同 M13（flush catch） | 编译通过 |
| m14 | 同 M14（UTD 按扩展名） | 编译通过 |
| m15 | 同 M15（ArrayBuffer slice） | 编译通过 |
| m16 | 同 M16（44 热区 + chevron 容器/responseRegion） | tour 9 组通过 |

## 四、单测与门禁

- `bash engine-ohos/tests/arkts/run.sh` → **exit 0**：`preset 44 通过 / 0 失败`（含新增 3 条：ApplyPlan 合并 local/geometry、未变时两标志 false、localJson 八键 + 中性 `{}` + `isNeutralGeometry` 门）、`localAdjust 11 passed / 0 failed`、`tour 9 组断言全部通过`、其他套件全绿。
- `verify-release.sh engine-ohos/dist/LATENT-v0.52.1-arm64-sign.hap --submit` → `RESULT: PASS`（签名/证书链/profile release）。
- `check-invisibles.py .` → 0 处不可见字符。
- `check-fr-table.py` → 检查 **198** 个引用，问题 **0**。
- `check-ui-compliance.py` → 检查 **57** 处图标，**FAIL 0 / WARN 0 / RESULT: PASS**（所有 @Entry 均有 pageTransition）。
- `check-market-data.py` → films **28/28**、papers **7/7**、frames **10/10**，PASS。
- `build-app-release.sh` → `RESULT: PASS`（含上述门禁 + HAP 签名验签 + SPIR-V 45/45）。

## 五、产物

- arm64 签名 HAP：`engine-ohos/dist/LATENT-v0.52.1-arm64-sign.hap`，**25,450,220 B**，sha256 `3e62768476604a87b1cc4c7ab20c49cc122dbd25bd94d43171537abb555a052b`。
- `.app`：`engine-ohos/dist/LATENT-v0.52.1.app`，**14,563,007 B**，sha256 `d8f5005dfd3983d12d185fa54b07c44ae33088ba0fa353cad0cf95fd699b7a81`。
- 模拟器 x86_64 签名 HAP：`engine-ohos/dist/LATENT-v0.52.1-x86_64-sign.hap`，**29,397,314 B**，sha256 `9adba623f8c759d28d9d60bbde6290d94bd4c3b45d2e1a7e7afd6b852d3a29b1`（含本轮 B1 最终改法）。

## 六、模拟器验收

| 项 | 结果 | 证据 |
|---|---|---|
| B1 教程期间点真实胶囊 | **PASS** | `[TOUR] step 3`；`qa_tmp/s24.jpeg` 参数区已切「印相」，教程仍 3/6 |
| B1 教程期间点真实导出 | **PASS** | `[TOUR] step 6`；`qa_tmp/s29.jpeg` 导出下拉展开，教程仍 6/6 |
| B2 两条新项出现 | **PASS** | `qa_tmp/l6.json`：「分享临时文件」0 B、「配方预览缓存」413 KB |
| B2 可清 + 容量下降 | **PASS** | `qa_tmp/l9.json`：413 KB → 0 B；可清理 416 KB → 3.4 KB；文案「释放 413 KB」 |
| B2 分享只留最近 1 份 | **待真机** | 模拟器无真实分享成品；`pruneShareCopies` 已编译进包 |

## 七、遗留 / 风险

1. **M4 偏差**：mine 配方 body 仍在 `loadPresets()` 时同步读一次（缓存卡片后不再每帧读），未做完全惰性；若要求严格零 I/O，下版把 body 也做成异步缓存。
2. **B2「分享临时文件」未做真实分享复验**：需真机连续分享两次后看 `cache/share` 只剩 1 份。
3. `TourHost` 类仍保留在 `TourOverlay.ets` 但已无调用方，属兼容残留；下版可删。
4. 模拟器无 Vulkan，渲染观感/触感/转场时长仍需真机按 §15.50 复验。
5. 文档编号：任务书写 §15.45，该号已被 v0.47.7 占用，实际追加为 **§15.50** 并已在节首注明。

---
包路径：engine-ohos/dist/LATENT-v0.52.1-arm64-sign.hap
HAP：25,450,220 B · sha256 3e62768476604a87b1cc4c7ab20c49cc122dbd25bd94d43171537abb555a052b
APP：engine-ohos/dist/LATENT-v0.52.1.app · 14,563,007 B · sha256 d8f5005dfd3983d12d185fa54b07c44ae33088ba0fa353cad0cf95fd699b7a81
门禁：run.sh exit0 · verify-release PASS · invisibles 0 · fr-table 198/0 · ui-compliance 57/FAIL0/WARN0 · market 28/28·7/7·10/10
模拟器：B1 PASS（胶囊+导出） · B2 PASS（两行/413KB→0B/416KB→3.4KB）；分享 prune 待真机
遗留：M4 body 同步读一次；分享真实复验；TourHost 残留；真机 Vulkan/触感/转场待验
