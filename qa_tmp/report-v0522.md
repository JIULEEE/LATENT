# v0.52.2 复审修复报告（MA-1…MA-5）

- 版本：**5202 / 0.52.2**（`app/AppScope/app.json5:5-6`，本轮唯一写入者）
- 基线：`qa_tmp/review-v0521-round2.md`（MA-1…MA-5）
- 日期：2026-11-09 · 根 `D:/12423/Documents/project/SpektraLab-oh`
- 引擎：未改，HAP 内 SPIR-V **45/45**

---

## MA-1 分享 uri 永不失效 → 统一 `invalidateShare()`

**改法**
- `app/entry/src/main/ets/model/exportPolicy.ets`：新增 `sharePrepBlockReason(prepShareBusy)`、`shouldInvalidateShare(shareUri, shareName)`。
- `app/entry/src/main/ets/viewmodels/EditorVM.ets:972`：新增 `private invalidateShare(reason)`，非空才清 `shareUri/shareName` 并写日志 `share: invalidated reason=…`。
- 五条提交路径收口：
  - 印相 `pushPrintCommit` → `EditorVM.ets:2077`
  - 调色 `regradeLive` → `EditorVM.ets:2467`
  - 画幅重建 `runFrameCommit` → `EditorVM.ets:2967`
  - 前期 `pushShootCommit` → `EditorVM.ets:2998`
  - 快照 `applySnapshot`（filmChanged）→ `EditorVM.ets:4097`
- 补分享入口（原 `components/ExportPanel.ets` 的分享行已随 `exportView` 变成未挂载死代码，视图里没有分享按钮）：`app/entry/src/main/ets/pages/S2Editor.ets:7010` 渲染 `shareDropRow()`、`:7023` 气泡/按钮（高 44vp、百分百宽）、`:7043` `shareFromMenu()` 走 `shouldPrepareShare → vm.prepareShareJpeg → shareImage`。

**证据（模拟器 127.0.0.1:5555，mock 渲染）**
```
[24898] export: save via=staging name=latent_share_1794206117727.jpg bytes=339982 sub=4:4:4
[24924] share: share: on-demand export ok path=.../latent_share_1794206117727.jpg
（切「调色」页签，温度 +2，graded reason=grade grade_ms=384/390）
[57460] share: share: invalidated reason=grade
（再次导出 → 分享）
[85838] export: save via=staging name=latent_share_1794206178725.jpg bytes=340597 sub=4:4:4
[85846] share: share: on-demand export ok path=.../latent_share_1794206178725.jpg
```
→ 第二次分享文件名时间戳/字节数都变（339,982 → 340,597 B），确认改参数后重新渲染，未发旧 JPEG。

## MA-2 互斥不全（DI / CUBE / 按需分享）

**改法**
- DI 入口查门：`EditorVM.ets:3625` `const shareBusy = sharePrepBlockReason(this.prepShareBusy)`（toast + `DI rejected reason=share-prep-busy`）。
- CUBE 入口查门：`EditorVM.ets:3730`（`CUBE rejected reason=share-prep-busy`）。
- DI `exportState = 'running'` 提前到首个 `await rebuildShoot()` 之前：`EditorVM.ets:3650`（rebuild 在 `:3659` 的 try 内）。
- `prepareShareJpeg` 与三者共用忙门：`EditorVM.ets:3805` `beginTempWrite()`、`:3855` 循环末 `endTempWrite()`，全程 `prepShareBusy=true`。
- JPG 入口同一把门：`EditorVM.ets:3431`。

**证据（单测 + 源码断言）**
- `engine-ohos/tests/arkts/share.test.mjs` §5：断言 JPG/DI/CUBE 三入口都含 `sharePrepBlockReason`，且 DI 的 `running` 位置早于 `await this.rebuildShoot()`。
- `engine-ohos/tests/arkts/export_di.test.mjs`：切 `async exportDI(`…`async exportLUT(`，断言 rebuild 前已 running、错误字符串在 rebuild 之后。
- `run.sh`：share 14 passed、export_di 3 passed、ALL OK。

## MA-3 quickReport 重复计数

**改法**
- `app/entry/src/main/ets/services/storageService.ets:573`：`temps` spec 改走白名单顶层统计（`listFileSync` 单层 + `isTempFileName` + `statSync` 跳目录），与 `purgeTemps` 同口径，不再递归 `cacheDir`（`share/` 在 cacheDir 下会被重复算一次）。

**证据（设置 › 存储与清理）**
```
已用 19 MB / 可清理 668 KB
临时文件        0 B
分享临时文件   665 KB
```
若旧递归逻辑生效，「分享临时文件」665 KB 会同时被「临时文件」统计，可清理应为 ~1.3 MB；实测 668 KB ≈ 665 KB(share) + 3.6 KB(当前日志)，**未重复**。

## MA-4 气泡点击不沉底

**改法**
- `app/entry/src/main/ets/components/TourOverlay.ets:275`：气泡容器 `.hitTestBehavior(HitTestMode.Default)`（根仍 `Transparent:289`，遮罩/描边仍 `None:160/172`）。
- 说明：**不能按字面用 `HitTestMode.Block`**。ArkUI 语义 `Block` = 自身响应、**阻塞子节点**、兄弟与祖先；改成 Block 后模拟器实测「下一步/跳过」完全无响应（`dump` 里 Button clickable=true，但 `[TOUR]` 无日志）。`Default` = 自身及子节点响应、阻塞兄弟、不影响祖先，正好满足“气泡吃点击、洞口穿透”。
- 单测：`engine-ohos/tests/arkts/tour.test.mjs` 新增第 10 组，断言气泡含 `Default`、不含 `Block`、根含 `Transparent`。

**证据**
- `hilog`：`[TOUR] step 2 / step 3 / step 4 / step 5 / step 6`（14:21:38 → 14:22:31），点「完成」`[TOUR] finish completed=true`（14:22:58）。
- 教程期间点真实胶囊「调色」成功进入参数区（出现 对比/饱和/曲线）；step5 点「下一步」位置与「调色」热区重叠后，step6 底层仍是材料卡（Portra 400/160），未出现调色滑杆 → 未下沉改参数，B1 洞口穿透未回退。

## MA-5 清理与写盘竞态

**改法**
- `storageService.ets:429`：`pruneShareCopies` 开头 `if (tempWriteBusy()) return 0;`。
- `storageService.ets:485`：`clearTarget` 对 `share`/`presetPreviews` 两条目录型 spec 在 `purgeDir` 前等 `tempWriteBusy()` 归零（`:469-471` temps 原有门保留）。
- 写盘方登记：`services/presetService.ets`（`fileForBodyShare`/`copyForShare` try/finally 包 `beginTempWrite/endTempWrite`）、`services/presetPreviewService.ets`（`writeJpeg` → `writeJpegInner` + try/finally）、`EditorVM.prepareShareJpeg`（`:3805/:3855`）。

**证据**
- 点「分享临时文件 · 清理」→ 确认「确认清理」→ toast：`已清理「分享临时文件」，释放 665 KB`；随后 `分享临时文件 0 B`、可清理 `668 KB → 3.6 KB`、`已用 19 MB → 18 MB`。
- 同一时刻「临时文件」保持 `0 B`，未误删、未重复统计。

---

## 门禁与产物（原文摘要）

1. `bash engine-ohos/tests/arkts/run.sh` → **all 7 checks passed**（tour 10 组、share 14 passed、export_di 3 passed，全部 ALL OK）。
2. `bash engine-ohos/scripts/verify-release.sh engine-ohos/dist/LATENT-v0.52.2-arm64-sign.hap --submit` → **RESULT: PASS**（profile type=release、证书链可验、SPIR-V/符号/封面/rawfile/FR/UI 合规全 ok）。
3. `python engine-ohos/scripts/check-invisibles.py .` → 无不可见字符（0）。
4. `python engine-ohos/scripts/check-fr-table.py` → 198 个引用，问题 0。
5. `python engine-ohos/scripts/check-ui-compliance.py` → 57 处图标 · FAIL 0 · WARN 0 · RESULT: PASS。
6. `python engine-ohos/scripts/check-market-data.py` → 28/28 · 7/7 · 10/10 RESULT: PASS。

产物（`engine-ohos/dist/`）：
- `LATENT-v0.52.2-arm64-sign.hap` 25,453,716 B sha256 `d2191c519879e63d9baf67f3f0b6f1ede62fafef44d5798a6c44304144698f5a`
- `LATENT-v0.52.2.app` 14,565,719 B sha256 `64188521f0fb88647589b4e71daad5ad14c6a65e0a5f4331e4466c97d2e4e164`
- 模拟器 `LATENT-v0.52.2-x86_64-sign.hap` 29,409,840 B `31579333`（HAP 内 .spv 45/45）

---

## 结论（6 行）

1. 包：arm64 签名 HAP 25,453,716 B `d2191c51` + `.app` 14,565,719 B `64188521` — **PASS**
2. 门禁：`run.sh` all 7 checks passed；`verify-release --submit` RESULT: PASS — **PASS**
3. 门禁：check-invisibles 0 / check-fr-table 198·0 / check-ui-compliance FAIL 0 WARN 0 / check-market-data 28·7·10 — **PASS**
4. 模拟器①：教程「下一步」step2→6 可点、期间真实胶囊可点（B1 未回退）— **PASS**
5. 模拟器②：存储页两项不重复（0 B / 665 KB），清理释放 665 KB 且不误删 — **PASS**
6. 模拟器③：分享→调色 +2→`share: invalidated reason=grade`→再分享新文件 339,982→340,597 B — **PASS**；遗留：模拟器无 Vulkan，渲染/观感**真机待补**；MA-2 并发仅单测+源码断言；旧 `ExportPanel.ets` 仍未挂载（分享入口已移到导出下拉）。
