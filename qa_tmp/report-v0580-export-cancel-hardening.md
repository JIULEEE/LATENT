# v0.58.0 报告：导出取消竞态与资源泄漏加固

版本：修复并入 **0.58.0**（`app.json5` / changelog 由 3d 收口；本报告代码落地时工作树为 0.57.1 / 5701）。本轮只改导出取消链路与两处已确认 UI 缺陷，未动透视/四角/几何。

## 1 现象（对抗性审核确认）

1. **取消后立刻再导，旧调用拆掉新导出的遮罩**：`cancelExportNow()` 同步 `endExportClock()` 后，旧 `runExportMode/runDIExport` 的 `finally` 仍无条件 `endExportClock()`，清掉新任务的单例 `exportTimer` 并把 `exporting` 置 false → 新导出遮罩中途消失、进度冻结、返回键/画布提前解锁；旧调用还可能对新任务状态重复 toast。
2. **取消提前释放导出互斥门**：`cancelExport()` 立即把 `exportState` 置 `'canceled'`，而所有入口只把 `'running'` 当门；native 渲染仍在跑时，可再起 JPG/DI/DNG/LUT 或「分享当前成片」，与旧任务抢同一引擎会话（`exportDI` 的注释本身就写明这把门是为防抢会话）。
3. **`exportJpeg` 早退 fd 泄漏**：`flushPendingEdits()` 后的 `if (job !== this.exportSeq) return;` 不关照片 fd；`cancelExport()` 让该守卫首次变为可达 → fd 泄漏 + 相册永久 0 字节条目。
4. **0 字节条目不会被清理**：JPG 取消检查点只 `closeGalleryTarget`；`cleanupPendingAssets` 只处理 `abandonGalleryAsset` 入队的 URI，`createAsset` 不入队 → 被取消的 JPEG 在相册留下**永久**空条目。
5. **cleanup 窗口取消被吞**：`beginExportClock()` 里的 `exportCanceledByUser = false` 在 `await cleanupPendingAssets()` 之后执行，取消被重置，导出继续并重新弹遮罩。
6. **其它早退只 close**：running / shareBusy / rebuild 后失效 / 会话重建失败等路径同样只关 fd、不删条目。
7. **品牌筛选把「无胶片」钉第一**：`filmCardData()` 无条件 `unshift(cur)`，默认 `none` 时选 Fujifilm/Kodak 第一张永远是「无胶片」。
8. **背印「开关」ON 态不可读**：`pillTextOn()`（负片皮肤 `#0B0B0C`）压 `DARK.wash`（≈`#2A2A2D`）≈**1.3:1**，浅色皮肤同样不可读。

## 2 改法

### `app/entry/src/main/ets/viewmodels/EditorVM.ets`

| 行 | 改动 |
|---|---|
| 1047-1049 | 新增 `inflightJob` / `jobInFlight`；只由任务真正 settle 清除 |
| 3890-3901 | `abandonEarlyGallery()`：有 context 走 `abandonGalleryAsset`；无 context 只 close + 记 `deleted=0` |
| 3910-3913 | `running` 早退也改 abandon（覆盖 ExportPanel 路径） |
| 3915-3919 | `jobInFlight` 门 + toast；3923/3929 shareBusy/context 早退改 abandon |
| 3946 | `beginJob(job)`，位于参数卡 `await reserveGalleryAsset` 之前 |
| 3953-3960 | 参数卡预留 try/catch：异常 `settleJob` + failed + abandon 照片资产 |
| 3977/3980/3991 | rebuild 后失效 / 会话重建失败 / flush 后失效三处早退改 abandon（原 3928 泄漏点） |
| 4059-4064 | `finally` 末尾 `settleJob(job)` |
| 4144-4149 / 4172 / 4235-4236 | DNG：jobInFlight 门 / beginJob / settle |
| 4251-4256 / 4283 / 4353-4354 | DI：同上 |
| 4365-4370 / 4388 / 4427-4428 | CUBE：同上 |
| 4447 | `prepareShareJpeg` 增加 jobInFlight 拒绝 |
| 4617-4621 | `beginJob/settleJob/isExportJobBusy()`；`cancelExport()` 不清锁 |

### `app/entry/src/main/ets/pages/S2Editor.ets`

| 行 | 改动 |
|---|---|
| 141 | import 改 `abandonGalleryAsset`（移除 `closeGalleryTarget`） |
| 1073 | `private exportRunId` |
| 1501 | `aboutToDisappear` 保持无参强制收 |
| 4997-5003 | JPG 入口加 `isExportJobBusy()` toast 门；`exporting=true` 后置 `exportCanceledByUser=false` |
| 5010-5012 | cleanup 后检查取消，再 `const run = beginExportClock()` |
| 5023 | reserve 窗口取消改 `abandonGalleryAsset` |
| 5040 | `endExportClock(run)` |
| 5055-5060 / 5064 / 5096 | DI 入口门 + 复位 + run/end |
| 5100-5107 | `beginExportClock(): number`（移除 flag 复位） |
| 5109-5114 | `endExportClock(run)`：旧 run 直接早退 |
| 5124-5126 | 取消用本 run 收层后 `exportRunId++`，旧 run 的 finally 不得再收新遮罩 |
| 4432 | `filmCardData()` 的兜底加 `cur.id !== 'none'` |
| 7072/7076 | 背印「开关」ON 态改 `DARK.textPrimary` |

### `app/entry/src/main/ets/services/exportService.ets`

| 行 | 改动 |
|---|---|
| 423-433 | JPG 取消检查点：非空 target 改 `await abandonGalleryAsset(context, target, logPath)` 并置 null；注释改为「删不掉才入 pending，`cleanupPendingAssets` 只处理该清单」 |

## 3 验收数值（主会话复核）

- `bash engine-ohos/scripts/build-hap.sh --app --no-sign`：**EXIT 0 / BUILD SUCCESSFUL / ArkTS ERROR 0**。
  - 产物 `engine-ohos/dist/LATENT-v0.57.1-arm64-unsigned.hap`：**29,468,979 B**，sha256 `6eaf98210026810a4ee3a22f06accc05484549a1ee16cdda780a1850ab134afe`。
  - HAP 内 `.spv` **45/45**，无 x86_64 污染。
- `bash engine-ohos/tests/arkts/run.sh`：**EXIT 0，49 通过 / 0 失败**。
- `check-ui-compliance.py`：**PASS**，69 处图标 FAIL 0 / WARN 0。
- `check-invisibles.py .`：**0**。
- `check-fr-table.py`：**229 引用 / 0 问题**。
- 静态：`EditorVM.ets` 内 `closeGalleryTarget(gallery)` 只剩 `abandonEarlyGallery` 的 context-null 分支 1 处；页面内已无 `closeGalleryTarget` 调用。
- `build-hap.sh --app`（带签名）：EXIT 1，唯一原因是 `app/build-profile.json5` 已恢复为开源空 `signingConfigs: []`；**代码编译通过**，不是本轮改动引起。

## 4 构建与签名

- 本轮遵守构建互斥：0.57.1 由 5d 构建并释放锁后，本补丁才落地；本补丁只跑 `--no-sign` 编译验证，release 构建由 3d 在 0.58.0 统一执行。
- `app/build-profile.json5` 当前为空签名配置；0.58.0 release 构建需临时配置 release 材料，**不得提交**该文件。
- 0.57.1 正式产物（5d）：`LATENT-v0.57.1-arm64-sign.hap` 26,121,687 B、sha256 `580980da…31ee794`；`.app` 14,930,630 B、sha256 `79ca16ca…ef228d0`。该包**不含**本报告的取消加固，0.58.0 才是最终载体。

## 5 真机待复验（模拟器无 Vulkan，不作最终判定）

1. 取消 JPG / TIFF / DNG / LUT：遮罩即收、不再弹系统保存选择器、`staging` 无残留；JPG 相册无新增 0 字节条目（取消前后各数一次）。
2. 取消后立即再导/分享：出现「上一次导出正在收尾，请稍候」，旧任务 settle 后可正常导出；新导出的遮罩不被旧 `finally` 关闭（抓 `export: canceled by user` 与后续 `start`/`OK` 时间戳）。
3. JPG 取消后检查 fd：同进程连续取消 3 次，fd 数不增长。
4. 品牌筛选：Fujifilm/Kodak 下「无胶片」不再置顶；当前真实胶片仍第一张可见。
5. 背印「开关」ON 态：四皮肤下可读（重点校样/灯箱）。
6. 胶片类型标签：四皮肤、亮/暗照片、分屏/非分屏各看一次。

## 6 已知未改（记录）

- `jobInFlight` 无超时兜底：若 native 任务永久挂起，后续导出/分享会一直被拒，直到 `finally` 执行。
- 取消不释放 full-tier 会话缓存（成功路径才 `releaseSessionAfterExport`）。
- `context === null` 时只能关 fd、无法删除相册条目（能力边界）。
- 分屏时左下角标签仍压在「原图」半幅上方，语义仍偏；本轮只修对比度（改为 `DARK.overlayText`），位置未动。
- 取消按钮仍是页面内自绘药丸（低优先，未改）。

## 7 协作记录

- 0.57.1 主题轮（5d）与透视接线（3d）并行；本补丁在两个前置条件（3d 释放文件 + 5d 构建锁释放）同时满足后才落，避免把半成品写进 0.57.1 HAP。
- `app.json5` / `changelog` 仍由 5d（0.57.1）→ 3d（0.58.0）单一写入；本会话不写。
- 审核中确认的浅色皮肤玻璃 overlay、胶片类型标签对比度、QQ 群号双来源已由 5d/3d 在各自范围修复（glass.ets 改为浅色 `overlayText` + 0.72 遮罩；标签改用 `DARK.overlayText`；S6Settings 改用 `QQ_GROUP_NUMBER`）。
