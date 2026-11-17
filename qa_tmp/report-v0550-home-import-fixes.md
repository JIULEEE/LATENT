# report-v0550-home-import-fixes

> 来源：首页/导入/启动修复代理的交付内容，由主会话落盘（子代理环境不允许写 .md）。
> 包：debug（`build-hap.sh --app --no-sign`）。设备：无（`hdc list targets` = `[Empty]`）。
> **全部为主机验收，真机待补。**

## 逐条：现象 → 改法 → 状态

| # | 现象 | 改法 | 状态 |
|---|---|---|---|
| 1 | 首页预热直接 `initEngine(filesDir/spk)`，升级后用旧 SPIR-V/constants 建引擎，之后解包又截断正被 mmap 的文件（「全图暗红」同类） | `S1Home.prewarmAfterResources()` 先 `await ensureResourcesAsync` 再 `prewarmEngine(report.dir)`，解包失败不预热。`resourceService.ets` 重写：每个文件先写 `.tmp` 再 `rename`，解包前删戳、写完才落戳；戳 = `versionName:versionCode:updateTime:文件数`（新增 `model/resourceStamp.ets`） | 已修 |
| 10a | 首次解包 135 文件 ≈18 MB 在 UI 线程 `writeSync + fsyncSync` | 新增 `ensureResourcesAsync(context)`（异步 fs + 单飞），首页走它；同步版 `ensureResources` 签名不变，戳相同立即返回 | **部分修**，见「需跟进」 |
| 2 | `deviceRamMb()` 写死 4096，多选时 ≥17.6 MP 被静默压到 12 MP | `imageService.deviceRamMb()` 读 `hidebug.getSystemMemInfo().totalMem`，异常回落 4096；`imageBudget.multiImportBudget()` 只在真实内存越线时压；两个入口结尾提示「N 张因本机内存不足已缩到 12 MP」 | 已修 |
| 6 | `importLimit` / `importOriginal` 只在设置页回填，冷启动回落 24 MP | `EntryAbility.restoreImportLimit()` 在 onCreate 回填；库名/键名/迁移规则收到 `model/imageBudget` | 已修 |
| 7 | 内存预告点「取消」提示成「这张照片读不出来」，cacheDir 副本不删 | `pickAndCreate` / `importExternalBatch` 记 `cancelled`，提示「已取消导入」（`importEmptyKind()`）；取消、超上限、解码抛错三条早退都 `discardStaged` | 已修 |
| 9 | 教程中途退出后设置页重置无效，需重启进程 | `tour.restartTourFlow()` 清 seen 并重置跨页进度，`MainPage.restartTour` 与 `S6Settings` 都走它；文案改为「重置后回到首页，从第一步重新引导」「已重置：新手教程从首页第一步重新开始」 | 已修 |
| 11 | `S1Home` 无 `aboutToDisappear`，四个定时器不清 | 补 `aboutToDisappear`；`deleteFromCompare` 的 260 ms 定时器改存 `compareTimer` | 已修 |
| 12b | `decodeAsync` 在 reject 时不释放 ImageSource | `release()` 移入 `finally` | 已修 |
| 14a | S1Home 新增色值字面量（§5.4） | 弹窗按钮用 `DARK.accent` / `DARK.textSecondary`，徽标用 `DARK.overlay` + `glassBorderColor('capsule')`。审计提到的 `BlurStyle.` 复核时已不存在 | 已修 |

## 验收数值

多选降档判定（`imageBudget.test.mjs`）：

| 设备内存 | 阈值 MiB | 24 MP（估 1923 MiB） | 45 MP 档 |
|---|---|---|---|
| 4096 MB（回落值） | 1434 | 压到 12 MP，有提示 | 未测 |
| 7617 MB（8 GB 机） | 2666 | 不压 | 未测 |
| 11438 MB（12 GB 机） | 4003 | 不压 | 不压 |

4 GB 临界点：5000×3500（17.5 MP）不压，5000×3540（17.7 MP）压。

S1Home 色值字面量：19 → 14。

| 门禁 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | exit 0；`imageBudget: 79 assertions passed`、`tour: 16 组断言全部通过`、`homeImportFixes: 26 passed, 0 failed` |
| `check-ui-compliance.py` | exit 0；`检查 62 处图标 · FAIL 0 · WARN 0 · RESULT: PASS` |
| `check-invisibles.py .` | exit 0 |
| `check-fr-table.py` | exit 0；`检查 217 个引用，问题 0 个` |
| hvigor（debug，`--app --no-sign`） | exit 0；`BUILD SUCCESSFUL in 11 s 392 ms`，`ArkTS:ERROR` 0 条，HAP 内 .spv 45/45 |
| `verify-release.sh <hap> --submit` | **未跑**（需签名 release 包，留给收口） |

编译是在另外两个修复代理仍在改文件时跑的，收口前需对最终工作区重编一次。

## 需跟进

- **10a 剩余调用点**仍走同步 `ensureResources`（用户在异步解包完成前进编辑器/市场时仍会在 UI 线程解包，与旧行为相同）。需改成 `await ensureResourcesAsync(context)`：
  - `viewmodels/EditorVM.ets:1744`
  - `services/batchExport.ets:176`
  - `services/presetPreviewService.ets:416`
  - `services/marketPreviewService.ets:314`
  - `pages/DiagnosticsPage.ets:177/572/812`
  - `services/sampleMatrixService.ets:323`
  - `services/storageService.ets:501`
- **14a 视觉差异**（收口需写 `design/` 差异说明）：徽标底 `rgba(11,11,12,0.78)` → `rgba(0,0,0,0.72)`，描边白 16% → 18%；按钮橙 `#FF9F0A` → `#E8A33D`，灰 `#9A9A9F` → `#9BA3A8`。
- 版本号、`doc/` 版本行、FR 对照表未动。

## 真机待补

1. 第 1 条：覆盖安装后冷启动，`hilog | grep -E "PREWARM|LatentResource|engine prewarm"`，确认先 `resources ready copied=true` 再 `engine prewarm done`，进编辑器画面正常。
2. 第 10a 条：`resource: async deploy done files=135 ms=<N>` 的真实耗时，解包期间首页是否掉帧。
3. 第 2 条：`device ram totalKb=<N> mb=<N>` 的真实读数（API 只核对了 SDK `@ohos.hidebug.d.ts`，`@since 12`，未在设备上跑过）。
4. 第 7 条：低内存机单张导入点「取消」，toast 应为「已取消导入」，cacheDir 无残留 `incoming_*`。
5. 第 9 条：教程进编辑器后退出，设置页重置，首页应立刻从 1/8 重放。

## 存疑

- 异步解包中途用户进编辑器：同步路径整套重写、异步路径检测到后收工；两边各用各的临时文件、写同样内容，逻辑上安全，只有代码推演。
- 升级首启会重解包一次（旧格式戳不匹配，属预期）。
- 改了一条既有断言：`v0541.test.mjs` 原先把「直接预热」钉成断言（正是第 1 条的缺陷），已改为断言新顺序。
- 多选降档保留：落盘尺寸即之后编辑会话的尺寸，估的是会话峰值；只有真实内存越线的机型才压。

## 改动文件

- `app/entry/src/main/ets/pages/S1Home.ets`、`S6Settings.ets`、`MainPage.ets`
- `app/entry/src/main/ets/entryability/EntryAbility.ets`
- `app/entry/src/main/ets/services/imageService.ets`、`resourceService.ets`、`tour.ets`
- `app/entry/src/main/ets/model/imageBudget.ets`、`resourceStamp.ets`（新增）
- `engine-ohos/tests/arkts/homeImportFixes.test.mjs`（新增）、`imageBudget.test.mjs`、`v0541.test.mjs`、`run.sh`
