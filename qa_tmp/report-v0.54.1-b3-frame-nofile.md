# v0.54.1 / B3：live 帧回传去文件化 + 底部胶囊玻璃（收口报告）

日期 2026-11-10 · 版本 `versionCode 5401 / versionName 0.54.1`

## 1 这一轮做了什么

### 1.1 B3：live 帧不再「写盘再读回」

审计报告 `qa_tmp/report-v0540-perf-audit.md` §2 B3 的判据是「每帧卡顿、导出末段卡死」。
旧链路（v0.53.x 起一直是这条）：

```
spk_render → write_rgba8() 把 RGBA16 转成 RGBA8 **写 <log>.rgba**
           → ArkTS readRgba() 用 fs.readSync **整帧读回**
           → image.createPixelMapSync(buffer)  再拷一次
```

1600 档一帧 13.6 MB，24 MP 档 192 MB —— 每帧两次整帧搬运 + 一次磁盘往返。

现在（`app/entry/src/main/cpp/napi_init.cpp`）：

* `write_rgba8()` 拆成 `materialise_rgba8()`（回读 + 调色核 + 量化，只做内存里的那一趟）
  + 一层可选的文件外壳。落盘不再和转换绑在一起。
* `RenderSession` 新增第 9 个参数 `inMemory`；`keep_in_memory = in_memory && tier == "live"`
  时把 RGBA8 直接放进 `SessionSlot::frame8`，**不写文件**，回包 `rgba_path` 为空串、
  新增 `"in_memory":true`。
* 新增 `takeFrame(token)`：把 `frame8` **move 进堆上的持有者**，用
  `napi_create_external_arraybuffer` 零拷贝交给 JS，finalizer `free_owned_frame` 负责释放。
  交出即清空，同一帧不会给第二次。`frameSize(token)` 给诊断用。
* `Regrade` 同样新增第 8 个参数 `inMemory`（滑杆/撤销比整帧 render 更频繁，更值得去盘）。

ArkTS 侧：

* `services/engineService.ets`：`sessionRenderTask` / `renderSession` / `regradeTask` /
  `regradeSession` 都加尾参 `inMemory = false`；新增 `takeLiveFrame(token)`。
* `viewmodels/EditorVM.ets#renderLive` 与 `#renderGraded`：传 `inMemory=true`，
  帧改为 `takeLiveFrame()` 取，拿不到才退回 `readRgba()`；日志 `frame` 行加 `via=memory|file`。

**只有 live 档内存化**：`preview` / `full` 仍落盘，因为 `exportService` / `batchExport` /
`filmPreviewService` / `marketPreviewService` / `presetPreviewService` / `sampleMatrixService`
都按 `rgba_path` 读文件，导出链路一点没动。

### 1.2 底部胶囊：液态玻璃（用户 20:00 的要求）

`pages/S2Editor.ets#capsuleBar()` 三层：`GLASS_FILL` 底色 + `glassBlur('capsule')` 磨砂 +
`glassSheen('capsule')` 上下渐变（16% → 45% 处 5% → 0 白），描边 `glassBorderColor('capsule')`
= 新增的 `GLASS_BORDER_LIT`（18% 白，原来 6% 在黑底上等于没有边）。
顶栏按用户要求**撤回**液态玻璃，回到 `DARK.glassFallback` 不透明色带。

## 2 门禁

| 脚本 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | 全部 ALL OK（含新增 B3 用例）；`gradeParams` 里 argc 断言同步从 8/7 改成 9/8 |
| `python engine-ohos/scripts/check-invisibles.py .` | EXIT 0，没有不可见字符 |
| `python engine-ohos/scripts/check-fr-table.py` | 213 个引用，问题 0 |
| `python engine-ohos/scripts/check-ui-compliance.py` | 64 处图标 FAIL 0 / WARN 0 → PASS |
| `bash engine-ohos/scripts/build-app-release.sh` | `verify-release --submit`：RESULT PASS |

## 2.1 B6：调色核多线程（本版一起做）

`app/entry/src/main/cpp/grade_kernel.h#rgba16_to_rgba8` 的调色分支改成按行切片并行：
`threads = min(4, max(1, h/64))`，主线程领第一段、其余 `std::thread`，`join` 后返回。
行与行之间零共享（每像素只读自己那格、只写自己那格），所以不需要锁，结果与单线程逐字节相同；
中性快路径一行没动（A1 的字节判据不受影响）。

宿主 A/B（`bash engine-ohos/tests/grade_kernel/run.sh`，同一台机器，只改 `threads` 常量）：

| 项目 | 单线程 | 4 线程 | 倍率 |
|---|---|---|---|
| 1600 档 六支+LGG+曲线 | 36.8 ms | 10.6 ms | 3.5× |
| 1600 档 +HSL 1 带 | 43.9 ms | 12.3 ms | 3.6× |
| 3400 档 六支+LGG+曲线 | 164.0 ms | 43.5 ms | 3.8× |
| 3400 档 +HSL 8 带（最坏） | 209.7 ms | 59.4 ms | 3.5× |

74 条断言全过（含 A1 逐字节、A6 调色快路径）。

## 3 产物

| 文件 | 字节 | sha256 |
|---|---|---|
| `engine-ohos/dist/LATENT-v0.54.1-arm64-sign.hap` | 25,954,501 | `73805ba54601f3a32b475542ec87fd4f0688f1a21da8bf7dc4facd3b73c01543` |
| `engine-ohos/dist/LATENT-v0.54.1.app` | 14,860,819 | `638080b4e49d09f20791d6fb5a859aca640fb7118e37ab17b84d51bd729b1ddb` |

## 4 没验的（真机断连）

写这份报告时 `hdc list targets` 是空的（设备在 20:45 前后掉线，`hdc kill/start` 也没回来），
所以**这一版没有装到真机上**。待设备回来必须验的三条：

1. 进编辑器出帧正常（`frame` 日志里 `via=memory`），且 `<files>/logs/*.log.rgba` 不再被写；
2. 拖调色滑杆（regrade 快路径）画面跟手，`via=memory`；
3. 导出 12 MP / 24 MP 仍正常（导出走 preview/full，仍走文件，回归面确认没被带坏）。

## 4.1 B4 首进编辑页并行化（第一刀：引擎预热）

`services/engineService.ets` 新增 `prewarmEngine(resourcesDir)`：模块级 `prewarmPromise`
去重，失败即清（下次进编辑器还会真心重试），成功留一个已 resolve 的 promise。
依赖 native `engineInit` 的幂等性（`napi_init.cpp`：`if (g_engine != nullptr) return g_init_json;`）。

`pages/S1Home.ets`：`aboutToAppear` 末尾 `schedulePrewarm(context)`，进页 1.2 s 后在 taskpool
里跑一次 `initEngine(${context.filesDir}/spk)`（实测 create+warm_up ≈ 970 ms）。
失败完全静默 —— 引擎自己有失败态和「重试」入口，预热只是省时间。

效果预期：点开项目到出首帧少掉整段 engine create（约 1 s）；**待真机确认**。
## 4.2 B4 第二刀：`prepareImageAsync`（解码下 UI 线程）

`services/imageService.ets` 新增 `decodeAsync()` + `prepareImageAsync()`：只把 `createPixelMapSync`
换成 Promise 版 `createPixelMap`（同一套解码器），`fitLongEdge` / `fitPixelBudget` / `readOut`
保持同步（这时已经在缩过的 PixelMap 上，几十毫秒）。产物与 `prepareImage` 逐字节相同。

换用的调用点（都是 async 上下文）：`pages/S2Editor.ets`（打开项目重解源图）、
`pages/S1Home.ets`（导入 / 批量导入两处）、`pages/DiagnosticsPage.ets`（三处探针）、
`services/batchExport.ets`、`services/sampleMatrixService.ets`。
**没换**：`marketPreviewService` / `presetPreviewService` 的 `ensureSource()` 是同步函数
（改 async 会牵动整条取源链），这两个服务解的是 560/800 缩略样张，代价小，保持同步版。
`prepareSample()`（内置样张薄封装）同样保持同步。

## 4.3 死代码与「用时间赌顺序」的两处（B10/B11 + 小项）

| 项 | 改法 |
|---|---|
| `S2Editor.histoStrip()` | 删。没有任何调用点，而且它的 `bindSheet` 挂在「可能被卸载的组件」上（审计 B5 的隐患）。连带删掉只给它用的 `histoSettings` / `histoCtx` / `HISTO_STRIP_H`（以及 `theme/layout.ets` 的 `histoStripH`） |
| `S2Editor.onHistoChanged()` | 原来每帧往那块看不见的 `histoCtx` 也画一遍 —— 现在只画 sheet 里的大图 |
| `S2Editor.compareButton()` | 删。真正在用的是握持比较那颗圆钮（`startCompare`/`endCompare` 仍被它调用，逻辑没丢） |
| `S2Editor.dragBase` | 删。只在一处赋值，从没读过（手势用的是 `dragLastX` 增量） |
| 胶片卡预览闸门 | 「进页等 1.5 s」→「首帧出来后立即放行，1.5 s 只是兜底」：新增 `kickFilmPreview()`，挂在 `@Monitor('vm.histoVersion','vm.frameVersion')` 上 |
| `EditorVM.persistHistory` | 每次撤销/重做都同步写整份 `history.json` → 改 600 ms 防抖（`HISTORY_PERSIST_MS`），`flushHistory()` 在 `persistRecipeNow()` 与 `closeSession()` 兜底 |
| `PresetSheet.refresh` / `S7Market.loadPresets` | 改用 `presetService().listAsync()`（保留 void 签名，内部 `refreshAsync`/`loadPresetsAsync`） |

新增门禁 `engine-ohos/tests/arkts/v0541.test.mjs`（15 条静态断言，已挂进 `run.sh`）：
把上面每一项都钉住 —— B3 的 `keep_in_memory`/`takeFrame`/`inMemory` 尾参、B6 的线程上限与
「中性快路径前面不许起线程」、预热的去重与失败清缓存、`prepareImageAsync` 只换解码、
死代码真删干净、闸门改成首帧触发、history 防抖 + 离场 flush、两个列表改 `listAsync`。
理由：这一版改的全是看不见的链路，没有截图能证明，只能靠源码级断言防回退。

## 4.4 真机复验追加（22:20 设备重连后）

- **装包限制**：release 签名的 hap 在装了 debug 签名的设备上会报
  `code:9568322 signature verification failed due to not trusted app source`，
  测试一律用 `build-hap.sh --app --name LATENT-v0.54.1-tN`（debug 签名）装。
- `frame: pixelmap 1600x1068 via=memory … grade_ms=4.1` —— B3 与 B6 同时坐实。
- `film_preview: session open` 出现在首帧之后 93 ms（原先是进页固定 1.5 s）。
- **分屏对比抓握点对称修复**（用户 22:24 反馈"还是不对称"）：
  - 病根：`sys.symbol.chevron_left/right` 的字形包围盒左右留白不同，等宽容器也摆不平；
    中途试过 `Path().commands()`，本机把它按包围盒缩放，真机上只剩一个黑点。
  - 现在：两枚 chevron 用「去两条边的 5vp 方块各转 ±45°」画（`SPLIT_CHEV`/`SPLIT_CHEV_GAP`/
    `SPLIT_CHEV_STROKE` 三个常量在 `pages/S2Editor.ets:393-399` 附近），各装 8×8 容器、Row 居中。
  - 真机量测（`qa_tmp/h3.jpeg` 裁剪 + 灰度扫描，圆心=分割线中心 x=132.0）：
    左箭外缘 31.0px / 右箭外缘 32.0px，左内缘 18.0 / 右内缘 19.0，两箭高均 22px ——
    整组关于圆心偏移 ≤0.5 设备像素（0.15vp），左右字形尺寸完全一致。
  - 拖动复验：`uitest uiInput swipe 632 1101 900 1101 500` 后分割线随手指移到 ~880px，命中层正常。
  - 附带修掉 `prewarmEngine` 的 hilog 格式串（`%{public}.1f` 会被原样打印，真机是 `create=}.1f`），
    改成数值先 `toFixed(1)` 再走 `%{public}s`。

## 4.5 B5：冷渲染先出 800 快帧（真机实测后决定保留）

做法：`viewmodels/EditorVM.ets` 新增 `QUICK_EDGE = 800` 与 `private quickFramePending`，
`renderLive` 冷路径里先 `tryQuickFrame(job)`（把 `io.preview_long_edge` 降到 800 → 渲一帧 →
发布 → finally 恢复 1600），再照常渲正式档。`openNegative` 里重置 `quickFramePending = true`。

| 场景 | 首帧可见 | 正式帧 | 备注 |
|---|---|---|---|
| 24 MP 冷进程（改前） | ~1.13 s（空白画布） | 1.13 s | `elapsed_ms=1126` |
| 24 MP 冷进程（改后） | **0.60 s** | 1.56 s | quick 779 ms + full 709 ms |
| 24 MP 温开（改后） | **0.60 s** | 1.22 s | quick 456 ms + full 696 ms |

- 快帧那一跑顺带把管线建好了，所以第二帧反而比原来的单帧快（1126 → 696 ms），
  总耗时基本没变（+90 ms 左右），首帧时间砍半 —— 这是保留它的理由。
- 视觉证据 `qa_tmp/q2.jpeg`：点开 0.62 s 时画布上已经有画面（此前同一时刻是纯黑 + 进度浮层）。
- 代价：`preview_long_edge` 改动会让引擎丢掉 live 档负片（`engine.cpp:1842`），所以第二帧是完整重渲；
  若源图很小（<2 MP）两帧都很快，收益随之变小，但没有额外坏处。
- 新增门禁 1 条（`v0541.test.mjs` 第 16 条）：常量、字段、openNegative 重置、`!useReprint && quickFramePending`
  的插入条件、finally 里恢复 `LIVE_EDGE`。

## 5 下一刀

B4（首进编辑页并行化：S1Home 预热 initEngine + `prepareImage` 异步化）。
B7/B8 在 `engine-ohos/upstream/` 里，按 AGENTS.md 只能走 `patches/`，留到专门一条做。
