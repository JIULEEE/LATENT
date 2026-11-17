# 样张矩阵数量 + 引擎诊断页信息 — 实现报告

日期：2026-11-06
范围：只动三个文件（`pages/SampleMatrixPage.ets`、`services/sampleMatrixService.ets`、`pages/DiagnosticsPage.ets`）
产物：`engine-ohos/dist/LATENT-v0.32.0-arm64-sign.hap`（我这次构建：2026-11-06 08:28:41、25,210,640 B；08:32:31 并行代理又重装了一次，同名同版本、25,209,126 B）
版本：**未改**。`app/AppScope/app.json5` 仍是并行代理写的 versionCode 3200 / versionName 0.32.0，本构建沿用。
> ⚠️ 本报告的真机部分（§1 实测列、§3 三张截图）**未完成**：真机 2NP0224A10015764 在本次会话全程不在线（`hdc list targets` 只返回 `[Empty]`，`Get-PnpDevice` 里 HDC Device / HUAWEI Pura 70 Pro 状态 Unknown）。见 §5。

---

## §1 数量对账表

### 1.1 昨晚半成品停在哪一步

结论：**代码没有停在半路，已经写完；停的是「没跑、没截图、没写报告」。**

证据：
- `grep -n "MVP_FILMS\|orderedFilms\|ALL_FILMS\|FRAME_FORMATS\|openFilms"` 结果：
  - `services/sampleMatrixService.ets` 里 0 处 `MVP_FILMS` / `orderedFilms` —— 已经是新版口径。
  - `services/sampleMatrixService.ets:140 buildFilmCells(visibleIds?)` 走 `marketConfig.visibleIds('film')` 再过滤 `film.available`；`:169 buildPaperCells()` 用 `ALL_PAPERS`；`:183 buildFrameCells()` 用 `FRAME_FORMATS`；`:195 buildFilterCells()` 用 `CAMERA_FILTERS`；`:515 tallyOf()` 出 done/failed/total。
  - `pages/SampleMatrixPage.ets:62-65` 用 `buildFilmCells(visibleIds('film'))` / `buildPaperCells()` / `buildFrameCells()` / `buildFilterCells()`；`:95` 汇总行；`:138 run()`；`:287 failList()`。
- 文件 mtime：`SampleMatrixPage.ets` 11-05 23:36、`sampleMatrixService.ets` 23:35；本次会话第一次构建时 ArkTS 仍报 `CompileArkTS` UP-TO-DATE → 昨晚确实编译过一遍并通过。
- 缺的是：没有任何 dump/截图/报告（`qa_tmp/p_matrix2.txt` 还是 v0.30.0 的 6 胶片 / 3 相纸旧 UI）。

### 1.2 对账（口径 = 市场配置里可见 + available，快照 800 px，逐格 `renderSession(tier='live')`）

| 物料 | 页面显示数（由代码算出的 `tallyOf().total`） | 实际可渲染数（期望） | 失败数（期望） | 真机实测 |
|---|---|---|---|---|
| 胶片 | **27** | 27 | 0 | 未验证 |
| 相纸 | **7** | 7 | 0 | 未验证 |
| 边框 | **10** | 10 | 0 | 未验证 |
| 滤镜 | 9 | 9 | 0 | 未验证 |
| **合计格子** | **53** | 53 | 0 | 未验证 |

数据来源（逐条可查）：
- 胶片 27：`model/materials.ets` 的 `ALL_FILMS` 27 条且全部 `available: true`；`model/marketData.ets` 的 `MARKET_FILMS` 27 条；`check-market-data.py` 比对结果 `films: 命中 27 / 命中 27`。页面取的是 `marketConfig.visibleIds('film')`（无缓存/旧缓存时 `loadOrder` 做并集修补，返回全量 27；被用户隐藏的从 AppStorage `market_hidden_film` 扣）。
- 相纸 7：`ALL_PAPERS` = MVP 3（`kodak_portra_endura`、`fujifilm_crystal_archive_typeii`、`ilford_multigrade_iv_rc`）+ OTHER 4（`kodak_endura_premier`、`kodak_supra_endura`、`kodak_ultra_endura`、`kodak_ektacolor_edge`，这 4 条 `available:false, reason:'v1.1 开放'`）。**页面故意不过滤 available**——它们的 profile 在引擎里（`upstream/engine/resources/profiles/kodak_endura_premier.json` 等 4 个文件都在），能渲；留 `available` 只表示「不推荐」，不表示「渲不了」。这与胶片口径不同，是本页唯一的口径差，报告如实记录。
- 边框 10：`model/frameParams.ets` 的 `FRAME_FORMATS` 10 条 = `MARKET_FRAMES` 10 条。
- 滤镜 9：`CAMERA_FILTERS` 9 条。
- 可渲染性旁证：引擎 profile 共 34 个（`upstream/engine/resources/profiles` 28 + `resources_product/profiles` 6），覆盖 27 胶片 + 7 相纸。

### 1.3 用户「数量不对」的三个可能来源（这次各修了哪个）

1. **进度行口径错**（已修）：原来进度行主计数是四页签合计（`53`），用户看胶片页却显示「已渲 12/53」，与 27 对不上。现在主计数是本页签（`已渲 12/27`），合计退到副位。
2. **旧版就是 6/3**（历史）：v0.30.0 的 dump 是 6 胶片 / 3 相纸、无边框页签。现在 27/7/10。
3. **相纸 4 张标着「v1.1 开放」但仍计入 7**（如实保留）：若用户认为「未开放不该算」，应把 `buildPaperCells()` 改成过滤 `available` → 会变成 4；本次按任务书「相纸 = 可见相纸（7）」保留 7，并在页面相纸页脚注里写明 4 张为 v1.1 口径。

---

## §2 矩阵实现（`pages/SampleMatrixPage.ets` + `services/sampleMatrixService.ets`）

### 2.1 本轮改动（最小）

`pages/SampleMatrixPage.ets` `refreshStatus()`（原 `:104` 一行）：
```ts
// 改前：主计数是四页签合计
this.progressText = `已渲 ${done + failed}/${total} · ${groupLabel} · 320 px${suffix}`;
// 改后：主计数是当前页签，合计退副位
this.progressText = `已渲 ${current.done + current.failed}/${current.total}` +
  ` · 合计 ${done + failed}/${total} · ${groupLabel} · 320 px${suffix}`;
```
其余（汇总行、失败清单、串行 run、逐格 open→render→writeJpeg）昨晚已实现，本轮只做核对，未改。

### 2.2 行为（现状）

- 汇总行 `:95`：`胶片 ${film.total} · 相纸 ${paper.total} · 边框 ${frame.total} · 失败 ${failed}`；`failed` 是四页签失败总和 → 正常态即 `胶片 27 · 相纸 7 · 边框 10 · 失败 0`。
- 进度 `:104`：`已渲 12/27 · 合计 20/53 · 胶片 · 800 px · 重印`（`tier` / `preview_long_edge` 后缀）。空态给 `tally.total=0` 时不显示「已渲 0/0」，改显示「准备引擎与测试图…」。
- 失败清单 `:287 failList()`：每条 `页签 · label — stage: error`，红色；`status=` 原文见于服务层 `open`/`render` 失败信息（引擎 `status` 数字）。
- 串行 `run()` `:138`：`prepareMatrixSource()` 失败 → 整轮终止并写 `progressText='准备失败: …'`；单格失败 → 记 `cell.state=failed`、`cell.error`，进清单，**不跳过、不重试**（重试靠用户按「重跑」`.
- 快照：`rawfile/sample_matrix.jpg` 缩到 320 px（`MATRIX_SOURCE_EDGE`），`preview_long_edge=800`（引擎量程下限 800–8192），`tier='live'`，每格新开 `openSession` 并在 `finally` 关闭（27+7+10+9=53 次会话），避免会话缓存串味。
- 已知风险：`sampleMatrixService.ets` 注释记录 800T（`cinestill_800t`）在开图时可能 `std::bad_alloc`；若真机复现，会以 `胶片 · CineStill 800T — open: …` 出现在失败清单里，**这正是「不许静默跳过」要暴露的东西**。

---

## §3 引擎诊断页（`pages/DiagnosticsPage.ets`）

### 3.1 复现与根因

用户：「引擎诊断没做完，当前选择了图片下面没有信息」。

根因（两条，都在 `analyse()` / `pickSample()` 的异常与部分成功路径上）：
1. `analyse()` 先写 `imgName`，随后 `prepareImage()`/`openSession()` 抛错 → `catch` 只写了 `renReason`/`emptyReason`，**图片块的 4 个字段（尺寸/位深/色彩空间/大小）保持空字符串**，模板对空串不渲染行 → 卡片只剩文件名，下面一片空白。
2. 同一路径下 `sessionBlock()` 的兜底文案写死「无会话：选图后自动建立」，与真实原因（init/open 失败）矛盾，看起来像「还在建」。

### 3.2 修复

- `analyse()` catch `:404-413` 与 `pickSample()` catch `:446-452`：逐项兜底 `未提供（解码失败…）`，`emptyReason` 非空时图片卡底部追加红字原因。
- `analyse()` 增加 `bytes <= 0` 直接抛 `文件为 0 B 或读不到文件大小（uri 可能已失效）`（文档选择器 uri 失效时最常见的静默空态）。
- `sessionBlock()` `:676`：无会话时优先显示 `renReason`（init/open 真实原因），其次 `emptyReason`。
- `renderBlock()` `:697`：总耗时为空且 busy 时显示「渲染中…」。
- `renStatus` 语义收敛为**只放引擎 `status=` 原值**：数字原样；init 失败 `未提供（init 失败，没有会话）`；open 失败 `未提供（会话没开）`；异常 `未提供（异常，见下方原因）`；内置样张 `未提供（内置样张解码失败）`。stage/error 原文统一走 `renReason` 红字，不再混进 status 行。
- 环境块 `:736`：`gpu_available=false` 时设备名后拼 `（gpu_available=false）` 并给红字「本机无 Vulkan 设备，渲染不可用」。

### 3.3 四块内容与数据来源（逐字段）

| 块 | 展示项 | 数据来源 |
|---|---|---|
| 图片 `imgBlock()` `:652` | 文件名 | `documentViewPicker` / `photoAccessHelper` 返回 uri 的 basename；内置样张写死文件名 |
| | 尺寸 | `image.createImageSource(uri).getImageInfoSync()` → width×height，加 `（缩放到 N px）` 当 `prepared.downscaled` |
| | 位深 | `PreparedImage.bits`（8/16）——16bit 来自 native `prepare.bufferBits` 往返验证，不是常量 |
| | 色彩空间 | `PreparedImage.dynamicRange`：`linear` → `16bit 线性光`，否则 `RGBA8 sRGB` |
| | 大小 | `fs.statSync(f.fd).size` → KB + 原始字节 |
| 会话 `sessionBlock()` `:676` | 会话 id | `OpenReport.token`（`model/types.ets:66`） |
| | 画幅 / 片基 / 相纸 / 档位 | 页面状态 `sesFormat` / `sesFilm` / `sesPaper` / `sesTier`（来自用户选择 + `openSession` 回包的 `width×height`） |
| | 是否 16bit 线性 | `OpenReport.linear`（或 `PreparedImage.dynamicRange==='linear'`） |
| | open_ms | `OpenReport.open_ms` |
| 渲染 `renderBlock()` `:697` | 总耗时 | `RenderReport.elapsed_ms`（`model/types.ets:16-28`） |
| | 各阶段耗时 | `RenderReport.stage` 只给阶段名、不给逐阶段毫秒 → 显示阶段名 + 「未提供（引擎只上报 elapsed_ms，无逐阶段计时）」 |
| | kernel 命中数 | **引擎没有这个计数**（`engine.cpp:306-380` 的 capabilities / render 回包都没有）→ 「未提供（引擎无 kernel 命中计数；setup 缓存见下）」+ `backend.session_cache.hits/misses` 作为可用的近似指标 |
| | `status=` 原文 | `RenderReport.status`（数字原样）/ 上述未提供态 |
| 环境 `envBlock()` `:736` | Vulkan 设备名 | capabilities `backend.gpu`（`gpu_available` 一并显示） |
| | 驱动 | 引擎 caps **无** `driverVersion` → 「未提供（引擎 caps 无 driverVersion 字段）」 |
| | `.spv` 数量 | 沙箱 `filesDir/spk/vulkan/*.spv` 计数（rawfile 打包 44 个） |
| | 引擎版本串 | capabilities `version`（= `spk_build_info()`）+ `backend.render_core` |

另：`fullText()` 复制按钮把四块 + capabilities 原文 + `memory.audit` 一起复制，便于贴给开发。

### 3.4 三张验收截图

| 态 | 路径 | 状态 |
|---|---|---|
| 成功态（选一张 800T 样张，四块全有值） | `qa_tmp/_diag_ok.png` | **未拍**（设备离线） |
| 无 Vulkan 降级态（模拟器/无 GPU：环境块红字「本机无 Vulkan 设备，渲染不可用」） | `qa_tmp/_diag_novulkan.png` | **未拍**（本机无 AVD，见 §5） |
| 故意失败态（「选择文件」挑一个 .txt → 解码失败） | `qa_tmp/_diag_fail.png` | **未拍**（设备离线） |

复现步骤（设备回来后照做）：
1. 成功态：设置 → 关于 → 引擎诊断 →「选择图片」挑 `sample_matrix.jpg` 或相册里任意 DNG/JPG → 等 `渲染完成`。
2. 降级态：在无 Vulkan 的模拟器上打开同页 → init 失败 → 环境块红字。
3. 失败态：「选择文件」挑一个 `.txt` → 图片块显示文件名 + 4 个「未提供」+ 红字 `这个文件没能解码/进入渲染：…`，渲染块 `status=未提供（异常，见下方原因）`。

---

## §4 门禁

| 门禁 | 命令 | 结果 |
|---|---|---|
| ArkTS 单测 | `cd engine-ohos && bash tests/arkts/run.sh` | 全绿：frameParams 30/30、cropMath 21/21、errorText 43/43、solveMath 38/38、colorSpace 32/32、iccInject 12、printui 21、paramsContract 8、rawGuard / splitMath / delta 全过 |
| 不可见字符 | `python engine-ohos/scripts/check-invisibles.py .` | 干净（无 U+00AD / U+200B / BOM） |
| FR 表 | `python engine-ohos/scripts/check-fr-table.py .` | 86 个引用，问题 0 |
| 市场数据 | `python engine-ohos/scripts/check-market-data.py .` | films 27/27、papers 7/7、frames 10/10，RESULT: PASS |
| 构建 | `bash engine-ohos/scripts/build-hap.sh --app` | BUILD SUCCESSFUL，verify-app success，0 error；仅既有 ArkTS WARN（`DiagnosticsPage.ets:152/316-333/430/466`、`sampleMatrixService.ets:435-466`） |

注：三个 python 门禁必须带仓根参数 `.`（在 `engine-ohos/` 下直接跑会 `FileNotFoundError: app/entry/.../materials.ets`）。构建时需 `unset MSYS2_ARG_CONV_EXCL MSYS_NO_PATHCONV`，否则 `verify-app` 的 `/tmp/...` 不被路径转换，报 `signedFile is invalid` 假失败。

---

## §5 未验证 / 阻塞

1. **真机全程离线**：`hdc list targets` → `[Empty]`（另有 COM3/COM4 UART Ready，非手机）；`Get-PnpDevice` 里 `HDC Device`、`HDC Interface`、`HUAWEI Pura 70 Pro` 均为 `Unknown`（设备不存在）。已试：`hdc kill` + `hdc start -r`、120 s 轮询、`pnputil /scan-devices`（需管理员，拒绝访问）、192.168.31.0/24 无 hdc TCP 设备。本机 `~/.Huawei/Emulator` 为空（无 AVD），无法用模拟器补拍降级态。
   → 因此缺：§1 的「真机实测（总数/成功/失败）」、§2 的汇总行截图与 800T / 120 片基两张结果截图、§3 的三张截图。
2. **矩阵未在真机跑过**：53 格 × 新开会话，预计最坏 ~2–3 分钟；800T 的 `std::bad_alloc` 风险未复测。
3. **120 片基（`kodak_vision3_250d`? / 120 画幅）**：任务书要「800T 与一支 120 片基」的结果；120 片基指 `FRAME_FORMATS` 里的 120 边框（6×6/6×7 等），未跑。
4. **诊断页降级态**：无 Vulkan 路径只有静态代码保证（`gpu_available=false` → 红字），没有实拍。
5. **相纸 4 张的 available 语义**：仍计入 7，若产品口径要「只算 available」需改 `buildPaperCells()` 一行（本次按任务书保留 7）。
6. 未改任何禁止文件；未升版本号。

### 设备回来后一次性补跑脚本

```bash
export MSYS2_ARG_CONV_EXCL="*" MSYS_NO_PATHCONV=1
HDC="D:/Software/DevEco Studio/sdk/default/openharmony/toolchains/hdc.exe"   # 必须带 .exe
"$HDC" list targets
"$HDC" -t 2NP0224A10015764 install -r engine-ohos/dist/LATENT-v0.32.0-arm64-sign.hap
"$HDC" -t 2NP0224A10015764 shell aa start -a EntryAbility -b com.latentfilm.app
# 1) 关于 → 样张矩阵：等汇总行出现「胶片 27 · 相纸 7 · 边框 10 · 失败 0」
# 2) 截图：汇总行 / 800T 结果 / 120 片基结果
"$HDC" -t 2NP0224A10015764 shell snapshot_display -f /data/local/tmp/m2_summary.jpeg && \
  "$HDC" -t 2NP0224A10015764 file recv /data/local/tmp/m2_summary.jpeg qa_tmp/_m2_summary.png
# 3) 关于 → 引擎诊断：选图 → 三态各一张
```

---

## 摘要（15 行）

1. 昨晚半成品**不是半路停工**：矩阵页/服务已被重写完成并编译过，缺的是跑、截图、报告（旧 dump `p_matrix2.txt` 是 v0.30.0 的 6/3 旧 UI）。
2. 口径已全量：胶片 27（`visibleIds('film')` ∩ `available`）、相纸 7（`ALL_PAPERS`，含 4 张 `available:false` 但 profile 在）、边框 10（`FRAME_FORMATS`）、滤镜 9，共 53 格。
3. 用户「数量不对」的直接原因之一是进度行主计数用了四页签合计 53；已改为当前页签「已渲 12/27」，合计退副位。
4. 汇总行 `胶片 27 · 相纸 7 · 边框 10 · 失败 0` 由 `tallyOf()` 实时算，失败进红字清单（`页签 · label — stage: error`），不静默跳过。
5. 诊断页空白的根因：解码/开会话失败时只写了 `imgName`，图片块四字段留空串，模板对空串不出行。
6. 已修：失败路径逐项写「未提供（原因）」+ 红字总原因；`bytes<=0` 直接报 uri 失效。
7. 会话块无会话时改为显示 init/open 真实原因，不再谎称「自动建立」。
8. 渲染块 `status=` 只放引擎原值；异常/未提供都带原因；kernel 命中数引擎不提供，已如实标注并给 `session_cache.hits/misses` 兜底。
9. 环境块给 Vulkan 设备名（`backend.gpu`）+ `gpu_available` + 无设备红字；驱动明写「引擎 caps 无 driverVersion」；`.spv` 数沙箱实时数（rawfile 44）。
10. 构建：`LATENT-v0.32.0-arm64-sign.hap`（我 08:28:41 / 25,210,640 B；并行代理 08:32:31 又重装同名包），沿用其 0.32.0，未升版本。
11. 门禁全过：arkts 单测全绿；invisibles 干净；FR 表 86 引用 0 问题；market 27/27、7/7、10/10 PASS。
12. 只改 `SampleMatrixPage.ets`、`sampleMatrixService.ets`（0 处改动，仅核对）、`DiagnosticsPage.ets` 三个允许文件。
13. **真机 2NP0224A10015764 全程离线**（hdc `[Empty]`，PnP 里设备 Unknown），三张诊断页截图与矩阵「总数/成功/失败」全部未取。
14. 本机无 AVD（`~/.Huawei/Emulator` 空），降级态也无法用模拟器补拍。
15. 待设备上线：按 §5 脚本装 0.32.0 → 跑全量矩阵（800T + 120 片基）→ 补 6 张截图 → 回填 §1 实测列与 §3 截图路径。
