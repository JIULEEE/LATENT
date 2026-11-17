# report-v0540-perf-audit · 渲染慢 / 不流畅 / 进度条跳变 全链路审计

日期：2026-11-10 · 根 `D:/12423/Documents/project/SpektraLab-oh` · 版本基线 **5300 / 0.53.0**（工作区未提交改动 53 文件）
性质：**只读审计，未改代码，未出包**。所有结论来自代码阅读 + 已有真机实测文档（`doc/research/06`、`07`），**本轮没有新的真机测量**。
范围：用户 2026-11-10 原话——「渲染慢，整体不流畅，第一次进编辑界面加载比较慢，点了胶片这种需要重新加载片子的也比较慢，还有导出，导出和加载的进度前面加载慢后面直接一次加载完了」。

---

## 0 一句话结论

慢有三层原因，按「改动小、收益大」排序：

1. **最便宜的一刀**：日常装机包 `liblatent.so` / `libraw.so` 是 **-O0 调试编译**（引擎静态库是 -O3，但 NAPI 桥、调色核、sRGB 转换、TIFF 解码、LibRaw 去马赛克全在 -O0 里）。
2. **UI 线程被同步 I/O 卡住**：每行日志 `fsync`、每帧同步读 `.rgba` 文件、同步 `createPixelMapSync`、同步 `memoryReport()` 跟后台渲染抢同一把全局锁、首进编辑页的整图解码全在 UI 线程。
3. **进度条是假的**：所有百分比都是 `setInterval` 按时间爬，跟引擎干了多少活无关；末段 UI 线程被同步写盘卡住，计时器停摆，下一帧直接画 100%。

另有一个**功能性 bug**（P0）：复用会话的「快路径」换胶片时**从不把新胶片 `film_stock` 发给引擎**，引擎继续用旧胶片 profile 渲染，只有颗粒/光晕等 shoot 默认值变了。

---

## 1 已核实的事实（附出处，本人逐条读过代码）

### 1.1 编译优化级别

| 产物 | 优化 | 证据 |
|---|---|---|
| 引擎静态库 `libspektralab_engine.a` 等 | `-O3 -DNDEBUG` | `engine-ohos/build-verify/arm64/CMakeCache.txt` |
| `liblatent.so` / `libraw.so`（debug 包，`build-hap.sh` 默认） | **`-O0 -g`** | `app/entry/.cxx/default/default/debug/arm64-v8a/compile_commands.json` 中 `napi_init.cpp` |
| 同上（release 包，`build-app-release.sh`） | `-O2 -DNDEBUG` | `app/entry/.cxx/release/.../compile_commands.json` |

`build-hap.sh:189` 直接 `hvigorw assembleHap`，不带 `-p buildMode=release`，所以近几轮真机/模拟器验收用的都是 -O0 包。`app/entry/build-profile.json5:7` `cppFlags: ""`，CMake 里也没有 `CMAKE_BUILD_TYPE`。

**影响面**：调色核 `rgba16_to_rgba8`（每帧全图，单线程，`std::pow` 双精度）、RGBA8→线性 f32 转换、TIFF 16bit 解码、box 降采样、**LibRaw AHD 去马赛克**、4:4:4 JPEG 编码器。GPU 部分不受影响。

> 注意：上架审核包走的是 release（-O2），所以**用户手里的正式版**比测试包快；但你日常感受到的「慢」大概率是 -O0 包放大过的。

### 1.2 换胶片快路径不发 `film_stock`（P0 功能 bug）

- `EditorVM.ets:4380 canReuseSession()`：同一张图、同一色域、会话在 → 走快路径。换胶片满足条件。
- `EditorVM.ets:4391 runFastRebuild()` → `syncParams()`（`:4545`）→ `buildDelta()`（`:2136`）只在相纸变化时加 `print_stock`，**全文件唯一的 `film_stock` 出现在 `params()`（`:4601`），只给 `openSession` 用**。
- 引擎 `engine.cpp:1783`：`stock_change = delta.has("film_stock") || delta.has("print_stock")`，只有这时才 `init_params` 重读胶片 profile。
- 结果：换胶片后引擎内胶片 profile 不变。若同时自动换了相纸，`init_params` 读的是**当前（旧）**`film_stock`。
- 该问题在已提交的 HEAD 里就存在（v0.47.6 引入快路径起），不是本轮未提交改动造成。
- v0.47.6 的「7/7 sha256 等价」验收（`doc/05-开发文档/125-v0.47.6-重建快路径.md:79`）用的是主机脚本 `qa_tmp/perf/rebuildcost.py` 直接发 `{"film_stock": ...}`，**没有经过 App 的 delta 构造**，所以没测出来。
- **真机自证方法**：换一次胶片后看 `latent.log` 里 `set_params {...}` 那行，没有 `film_stock` 即确认。
- **修法**（1 行）：`syncParams` 的 `mergeDelta` 链里加 `{"film_stock":"${this.engineFilmId()}"}`，或在 `buildDelta` 里比较 `committedFilmId`。注意引擎换胶片会整条重建 pipeline 并丢负片，这本来就是换胶片该有的代价。

### 1.3 进度条为什么「前慢后跳」

| 进度 | 实现 | 位置 |
|---|---|---|
| 导出 % | `setInterval` 每 300ms +1，封顶 90；完成时直接置 100 | `EditorVM.ets:4056-4061`、`:3515` |
| 显影中 %（首进/换胶片） | `setInterval` 每 140ms +1，两段封顶 45 / 96 | `EditorVM.ets:5076`、`:4331-4353` |
| 引擎真进度 | `spk_progress` 存在且线程安全，但 NAPI 只在 `spk_render` **返回后**才调一次，值恒为 100 | `napi_init.cpp:1473` |

跳变的两个机制：
1. 爬速固定 3.3%/s，与实际工作量无关。8 秒导出只爬到约 27%，然后瞬间 100。
2. 末段（同步读 96MB `.rgba`、同步写 JPEG、每行日志 fsync）全在 UI 线程，计时器回调和重绘都被饿死，下一帧就是完成态。

真进度需要两件事同时成立：`spk_progress` 能在渲染进行中被调用（当前每个 NAPI 入口都拿全局锁 `g_mu`，渲染全程持锁），以及 ArkTS 能收到（轮询或 threadsafe function）。

### 1.4 UI 线程同步阻塞点

| 点 | 每次代价（估） | 触发频率 | 位置 |
|---|---|---|---|
| `LogService.append` open+write+**fsync**+close | 数 ms（闪存 fsync） | EditorVM 110 处调用，每次提交 3–6 行 | `services/logService.ets:16-19` |
| `memoryReport()` 同步 NAPI，拿 `g_mu` | **等到后台渲染结束**（胶片卡预览渲染期间可达数百 ms） | 每帧 | `EditorVM.ets:4757`、`napi_init.cpp:292` |
| `readRgba` 同步读帧文件 | 1600 长边 ≈ 6.8MB | 每帧 | `EditorVM.ets:2544` |
| `createPixelMapSync` | 同上一份拷贝 | 每帧 | `EditorVM.ets:4712` |
| `persistHistory` stringify 30 个快照 + 同步写 | 视快照大小 | 每次提交/换胶片 | `EditorVM.ets:4106-4130` |
| 首进编辑页 `readPhoto` + `prepareImage` 全分辨率同步解码 | 代码自注约 **1044ms** | 每次进编辑 | `S2Editor.ets:1131,1164`、`imageService.ets:300` |
| `setOriginal` / `buildGeoSource` 全分辨率 `createPixelMapSync` | 12MP ≈ 48MB 拷贝 ×2 | 首进 + 每次几何提交 | `EditorVM.ets:4892,4836` |
| `ensureResources` 首装/升级同步拷全部资源，每个文件 fsync | 首装一次 | 首装/升级 | `resourceService.ets:84-146` |
| 导出：同步读 `.rgba`（12MP≈46MB / 24MP≈96MB）、同步写 JPEG、全分辨率水印 OffscreenCanvas | 秒级 | 每次导出 | `exportService.ets:489,933`、`watermark.ets:164` |

### 1.5 首进编辑页的串行链

```
aboutToAppear
 └ openProject
    ├ loadProject           同步读 recipe.json
    ├ readPhoto+prepareImage 同步全图解码 ~1.0s  ← UI 线程
    └ boot
       ├ ensureResources    同步
       ├ initEngine         TaskPool ~0.7–1.0s（create+warm_up，进程内仅首次）
       ├ setOriginal        同步全图拷贝
       ├ prepareBorderFrame 可能再解码一次 source.jpg
       └ rebuildShoot
          ├ openSession     UI 线程先 rgba.slice(0) 全图拷贝 → TaskPool 转 f32 + spk_open
          ├ setParams       TaskPool
          ├ renderLive      TaskPool：spk_render(live 1600) → 写 .rgba 文件
          └ readRgba + createPixelMapSync + memoryReport   ← UI 线程
```

可并行而未并行：`initEngine` 与 `prepareImage` 互不依赖，却串行。引擎初始化可在 S1Home 就提前 `warm_up`。

另外：胶片卡预览的 1.5s 延迟是从 `onPageShow` 开始计，不是从首帧出来开始计。首帧超过 1.5s 时，胶片卡预览会**紧跟首帧立刻开跑**，和用户的第一次操作抢 `g_mu`。

### 1.6 原生侧

| 项 | 现状 | 位置 |
|---|---|---|
| 全局锁 | `g_mu` 覆盖 22 个入口，`render` 全程持锁（含写文件） | `napi_init.cpp:52,1427` |
| 取消 | 引擎有 `spk_cancel`，NAPI **未导出**；被新参数取代的旧渲染照样跑完 | grep 无 `spk_cancel` |
| 帧回传 | GPU→malloc→8bit vector→写 `.rgba` 文件→JS `readSync`→`createPixelMapSync`：约 5 次整帧拷贝 + 一读一写文件 | `vulkan_gpu.cpp:678`、`napi_init.cpp:665-678` |
| 调色核 | 单线程、双精度 `std::pow`，叠加 -O0 | `grade_kernel.h` |
| `VkPipelineCache` | 无，每次冷启动驱动重编约 45 个 kernel | `vulkan_gpu.cpp:1244` |
| profile 缓存 | 无，每次换胶片重读重解析 JSON + 约 40 次小表上传 | `profile.cpp:235-269` |
| 每帧 stderr | 无条件 `fprintf(stderr,"[gpu] submits=…")` | `vulkan_gpu.cpp:429` |
| 分条执行 | 有，但 `striped=false` 默认关；12/24MP 导出整帧 | `params.hpp:508` |
| 导出后 | 12/24MP 导出成功即关会话，下次编辑重开（~2.3s），下次导出 full 档又是冷渲染 | `EditorVM.ets:4022` |

### 1.7 列表与状态（流畅度）

- ArkTS 已全面 V2（`@ObservedV2/@Trace`），拖动时不进引擎，只在松手 + 180ms 防抖后渲染。**状态层本身不是大问题。**
- S1Home 的 `LazyForEach` 放在 `Column` 里（`S1Home.ets:1989,2662`），**不虚拟化**，全部行一次构建。
- S7Market 用普通 `ForEach`，`sections()/rows()` 每次 build 重建数组。
- `PrintSlider` 每个实例在 `aboutToAppear` 建一个刻度节点 per step，调色类 −100..100 就是 **201 个 Column**，每次切 tab/chip 重建（`PrintSlider.ets:76-88`）。
- `shoot/frame/localAdjust` 每次拖动 tick 整对象替换且无相等判断，`vm.frame` 有约 52 处读者（`EditorVM.ets:2741,2811,2864`）。

---

## 2 建议：按「收益 / 改动」排成三档

### 档 A · 一行到十行，先做（每条独立，可分给不同代理并行，均不碰 S2Editor）

| # | 动作 | 文件 | 预期 | 验收 |
|---|---|---|---|---|
| A1 | **修换胶片不发 `film_stock`** | `EditorVM.ets syncParams` | 换胶片真正生效 | `latent.log` 的 `set_params` 行含 `film_stock`；换 Portra→Ektar 前后 sha256 不同 |
| A2 | 原生库强制 Release：`build-profile.json5` `arguments` 加 `-DCMAKE_BUILD_TYPE=Release`，或 `CMakeLists.txt` 顶部 `if(NOT CMAKE_BUILD_TYPE) set(CMAKE_BUILD_TYPE Release)`；`target_compile_options(latent PRIVATE -O3)` | `app/entry/build-profile.json5` / `cpp/CMakeLists.txt` | 调色核、LibRaw、JPEG 编码、f32 转换数倍提速（-O0→-O3 在这类循环上常见 3–10×，**待实测**） | debug 包 `compile_commands.json` 中 `napi_init.cpp` 为 `-O3`；`render` 日志 `grade_ms` 前后对比 |
| A3 | `LogService.append` 去掉 `fsyncSync`，改内存缓冲 + 每 500ms 或页面隐藏时异步刷一次 | `services/logService.ets` | 每次提交少 3–6 次 fsync | 提交一次后 hilog 时间戳差 |
| A4 | 删掉每帧 `memoryReport()`，或改成 TaskPool 异步、仅诊断页开 | `EditorVM.ets:4757` | 消除后台渲染时的 UI 冻结 | 胶片卡预览期间拖滑杆不卡 |
| A5 | `persistHistory` 并入 500ms 的 recipe 防抖，改异步写 | `EditorVM.ets:4106` | 每次提交少一次大 JSON 同步写 | — |
| A6 | 胶片卡预览的 1.5s 闸门改为「首帧发布后再计时」 | `S2Editor.ets:4087-4104`（S2Editor 持有者做） | 首帧后的第一次操作不排在卡片渲染后 | — |
| A7 | `PrintSlider` 刻度改成一个 `Canvas` 画，或只画主刻度 | `components/PrintSlider.ets:76-88,324` | 切 tab/chip 少建上百个节点 | 切 tab 帧耗时 |
| A8 | `setShootDraft/setFrameDraft/setLocalDraft` 加相等判断早退 | `EditorVM.ets:2741,2811,2864` | 拖动少无效刷新 | — |
| A9 | PresetSheet / S7Market 改用已有的 `presetService().listAsync()` | `PresetSheet.ets:94`、`S7Market.ets:542` | 打开配方抽屉不卡 | — |
| A10 | 原生每帧 `fprintf(stderr)` 与 `log_line` 反复 fopen/fclose 收敛 | `vulkan_gpu.cpp:429`、`napi_init.cpp:184-193` | 小 | — |

### 档 B · 半天到两天，结构性但局部

| # | 动作 | 解决用户哪句话 | 要点 |
|---|---|---|---|
| B1 | **真进度**：NAPI 新增 `renderProgress(token)`，**不拿 `g_mu`**，只读 session 的原子进度；ArkTS 在渲染期间每 100ms 从 UI 线程轮询；进度按 `fired/total_nodes` 映射，导出再按阶段加权（渲染 0–80 / 编码 80–95 / 写盘 95–100） | 「进度前面慢后面一次加载完」 | 引擎 `spk_progress` 已线程安全（`spk_engine.h:383-389`）。必须同时把末段同步 I/O 挪走（B3），否则计时器仍被饿死 |
| B2 | **导出可取消 + 旧渲染作废**：导出 `spk_cancel`；新参数到达时取消在途渲染；`g_mu` 收窄到 session 表查找 | 「整体不流畅」、松手后连续改参数排队 | 引擎取消在 node 边界检查，粒度够用 |
| B3 | **帧回传去文件化**：原生直接 `OH_PixelMap` 创建或 `napi_create_external_arraybuffer` 返回，ArkTS 在 TaskPool 里 `createPixelMap` | 每帧卡顿、导出末段卡死 | 去掉一写一读 + 两次整帧拷贝；导出 24MP 省约 200MB 峰值 |
| B4 | **首进编辑页并行化**：S1Home 就 `initEngine` 预热；`prepareImage` 改异步 `createPixelMap` 或进 TaskPool；`setOriginal`/`buildGeoSource` 改从 1600 缩略源构建而非全分辨率 | 「第一次进编辑界面加载比较慢」 | 预计首帧省 1–2s（解码 1.0s 与预热 0.7–1.0s 重叠）**待实测** |
| B5 | **先出低清再出 live**：首帧先渲 800 长边（推算 ≈580ms，`doc/04 §0`），再补 1600 | 同上 | 引擎已支持 `preview_long_edge`，但改它会丢 live 档缓存（`engine.cpp` 注释），需单独 tier 或第二会话 |
| B6 | 调色核多线程（按行分给 4 个 `std::thread`，同 `srgb_lut.h` 做法）+ float 查表替代 `std::pow` | 每帧、调色滑杆松手 | 叠加 A2 效果 |
| B7 | `VkPipelineCache` 落盘到 `filesDir` | 冷启动 warm_up | 驱动编译省一大半（**待实测**） |
| B8 | profile 解析结果按 stock 名缓存 | 换胶片 | 省 JSON 解析 + 部分上传 |
| B9 | S1Home 改 `List/Grid` + `LazyForEach` + `cachedCount` + `@Reusable` | 首页滑动不流畅 | 项目多时明显 |
| B10 | 导出后不立刻关会话，改为 `onMemoryLevel` 或 30s 空闲后关 | 「导出慢」+ 导出后回编辑慢 | 连续导出时 full 档负片可复用 |

### 档 C · 需要排期的架构项

| # | 动作 | 说明 |
|---|---|---|
| C1 | 拆 `S2Editor.ets`（7453 行）与 `EditorVM.ets`（5193 行） | **不是为了性能**，是为了解决「同一个 UI 问题反复改」。按页签拆成 `MaterialDeck / PrintDeck / ShootDeck / GradeDeck` 四个 `@ComponentV2`，VM 按层拆成 `PrintLayer / ShootLayer / GradeLayer / ExportController`。拆完后 AGENTS §0.2 的单持有者瓶颈也解除 |
| C2 | 引擎侧渲染服务层（`doc/04 §1.2` 设计过但未落地的 RenderQueue / Epoch / 取消 / 内存预算） | 把 B1/B2 的临时方案收编 |
| C3 | 打开分条执行器 `striped=true` 用于 full 档导出 | 降低 12/24MP 导出峰值内存，减少 LMK 风险 |
| C4 | LibRaw：预览用 half-size，导出才全质量 AHD | RAW 首进提速 |

---

## 3 建议执行顺序

1. **今天**：A1（换胶片 bug）+ A2（-O3）+ A3（日志去 fsync）+ A4（删 memoryReport）。四个改动合计约 20 行，全部不碰 S2Editor。出一个 debug 包在真机上对比首帧、换胶片、导出三项耗时，**把数字贴回本报告 §4**。
2. **本周**：B1 + B3（进度与帧回传是同一块代码，一起改）、B4（首进并行化）、A5–A9。
3. **过审后**：C1 拆文件，配合 `design/18-UI硬约束与单一来源.md` 的迁移轮次。

---

## 4 验收数值（待填：本轮只读，未测）

| 项 | 改前（真机，release 包） | 改前（真机，debug 包） | 改后 |
|---|---|---|---|
| 首进编辑页：点击→首帧（ms） | | | |
| 换胶片：点击→新帧（ms） | | | |
| 12MP 导出：点击→完成（ms） | | | |
| 导出进度：50% 出现时刻 / 总时长 | | | |
| `render` 日志 `grade_ms`（1600 长边） | | | |

**测量方法**：`hdc hilog | grep LatentLog`，用 `LogService` 行首 `[ms]` 时间戳相减；首进以 `[MOTION] enter S2Editor start` 到首条 `frame: pixelmap` 为准。

---

## 5 未覆盖与风险

- 本轮**没有**真机 profile（无 `hiTraceMeter` 埋点，代码里也没有），上表「预期」列中标「待实测」的都是推算。
- 引擎上游 `engine-ohos/upstream/` 按 `doc/05-开发文档/02 §1.2` 规定「只读，改走 patches/」，B7/B8/A10 的引擎改动需走补丁流程。
- A2 改编译级别后需跑 `engine-ohos/tests/arkts/run.sh` 与调色锚点 A1/A6（逐字节等价）确认 -O3 没有改变浮点结果；若有差异，调色核加 `-ffp-contract=off`。
- 对抗性审核（编辑页交互 + 参数链路）结果见 `qa_tmp/report-v0540-editor-audit.md`。
