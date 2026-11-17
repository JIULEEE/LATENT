# LATENT 显影 / 重建负片 性能调研报告

> 只读调研。未修改 `app/entry/src/main/ets/**` 与 `engine-ohos/upstream/engine/src/**`。
> 测量脚本：`qa_tmp/perf/{measure.py,micro.py,bench.py}`；原始数据：`qa_tmp/perf/*.json` 与 `qa_tmp/perf/host-*.log`。
> 唯一改动的产品文件：`engine-ohos/upstream/engine/host/main.cpp`（宿主 main，任务允许）——新增 `warm_up` 方法以便单独测 shader/管线/剖面预热，不改引擎行为。

---

## §1 测量环境与原始数据

### 1.1 环境

| 项 | 值 |
|---|---|
| 机器 | Windows，NVIDIA RTX 3060 Ti（8 GB），Vulkan 1.3 |
| 引擎构建 | `engine-ohos/build/host-film/host/spektralab-host.exe`，`spektrafilm-native 0.1.0 (Nov  8 2026 13:32:09, math=probed)` |
| 编译器 | mingw64 g++（`-O2`） |
| 测试图 | `qa_tmp/perf/in4000x2681.jpg`（10.7 MP）、`qa_tmp/perf/in6000x4000.jpg`（24 MP），另加 320×214 / 1600×1066 / 1602×1068 / 1700×1139 / 2400×1608 用于分离固定开销 |
| 参数 | `input=ProPhoto RGB, output=sRGB, film=kodak_portra_400, print=kodak_portra_endura, preview_long_edge=1600, product_defaults=true` |
| 计时口径 | 每次 `render` 回包的 `timings_ms.engine`（引擎内部，**不含**宿主 CPU 编码）；每档取 5 次中位数；先跑一次 `preview` 把 shader 编译/管线创建付掉，避免把一次性成本算进稳态 |

命令（示例）：

```bash
python qa_tmp/perf/bench.py --input qa_tmp/perf/in6000x4000.jpg --tag b6000 --repeat 5
python qa_tmp/perf/micro.py livewarm        # open → preview(付管线) → live 冷 → live 重印 → full 冷
SPEKTRAFILM_NODE_TIMINGS=1 python qa_tmp/perf/measure.py --input ... --node-timings
SPEKTRAFILM_TRANSFER_TIMINGS=1 python qa_tmp/perf/measure.py --input ... --transfer-timings
```

> 注意：`SPEKTRAFILM_TRANSFER_TIMINGS=1` 会给每次 submit 加额外同步与统计，**总耗时会被抬高 30–50%**，故「分阶段/传输」数据只用于看**占比**，绝对值以无埋点的 `bench.py` 为准。

### 1.2 三档总耗时（引擎 ms，稳态，中位数）

| 档位 | 24 MP 冷渲染 | 24 MP 重印 | 10.7 MP 冷渲染 | 10.7 MP 重印 |
|---|---|---|---|---|
| `live`（长边 1600） | **37.0** | **11.8** | 35.1 | 11.6 |
| `preview`（长边 3400） | **100.8** | **36.2** | 97.9 | 34.0 |
| `full`（长边=原图） | **263.8** | **122.9** | 131.9 | 57.3 |

（min 值：37.0/11.1 · 100.8/34.9 · 263.8/90.4；`full` 在 24 MP 上抖动 ±50–100 ms。）

**关键结论 A**：`live` / `preview` 的耗时**与原图尺寸无关**（10.7 MP 与 24 MP 差 <5%），因为档位图在 `live=1600`、`preview=3400` 处就封顶；只有 `full` 随像素线性增长（10.7→24 MP，131.9→263.8 = 2.0×，与像素比 2.24 基本一致）。
**关键结论 B**：`重印(reprint)` 只省「负片链」，`full` 仍要 122.9 ms（占冷渲染 47%），`preview` 36.2 ms（36%），`live` 11.8 ms（32%）。

### 1.3 分阶段耗时（`SPEKTRAFILM_NODE_TIMINGS=1`，24 MP，节点和 = 被计时部分）

`live` 冷渲染 41.89 ms，节点和 35.08 ms（84%）：

| stage | ms | 占节点和 |
|---|---|---|
| `filming.expose.halation` | 11.01 | 31.4% |
| `filming.develop.dir_couplers` | 9.94 | 28.3% |
| `filming.develop.grain` | 3.67 | 10.5% |
| `filming.expose.upsample` | 2.74 | 7.8% |
| `printing.expose.enlarger_spectral` | 1.42 | 4.0% |
| `filming.expose.exposure` | 1.32 | 3.8% |
| `scanning.scan_spectral` | 1.19 | 3.4% |
| `scanning.unsharp` | 0.89 | 2.5% |
| `preprocess.auto_exposure` | 0.68 | 1.9% |
| `scanning.glare` | 0.49 | 1.4% |

`preview` 冷渲染 118.19 / 87.11：halation 26.98（31.0%）、dir_couplers 23.00（26.4%）、grain 10.25（11.8%）、scan_spectral 5.11、enlarger 5.06、glare 4.11、unsharp 2.88。

`full` 冷渲染 368.42 / 303.94：

| stage | ms | 占节点和 |
|---|---|---|
| `filming.expose.halation` | 113.83 | 37.5% |
| `filming.develop.dir_couplers` | 89.20 | 29.3% |
| `filming.develop.grain` | 28.32 | 9.3% |
| `filming.expose.upsample` | 12.89 | 4.2% |
| `scanning.scan_spectral` | 12.31 | 4.0% |
| `printing.expose.enlarger_spectral` | 12.22 | 4.0% |
| `filming.expose.exposure` | 10.60 | 3.5% |
| `scanning.glare` | 5.70 | 1.9% |
| `scanning.unsharp` | 4.87 | 1.6% |

`full` 重印 98.69 / 42.02：scan_spectral 12.21、enlarger 12.18、glare 5.35、unsharp 4.68、gamut_compress 2.1、print_curves 1.7、print_exposure 1.6、cctf 1.4。

**关键结论 C**：**halation + dir_couplers 两项恒定占 60–67%**（三档一致），grain 占 9–12%。这三项是负片链的核心卷积/散射，是优化的主战场。

### 1.4 传输 / 回读 / 拷贝（`SPEKTRAFILM_TRANSFER_TIMINGS=1`，24 MP；绝对值被埋点抬高，看占比）

| 阶段 | upload | copy | read |
|---|---|---|---|
| `live` 冷 | 33.2 ms / **113 次** / **5,128 B** | 1.7 ms / 40.9 MB | 7.3 ms / 34.1 MB |
| `live` 重印 | 3.6 ms / 24 次 / 2,560 B | — | 3.2 ms / 13.6 MB |
| `preview` 冷 | 33.3 ms / 117 次 / 5,144 B | 6.3 ms / 184.9 MB | 15.4 ms / 61.6 MB |
| `preview` 重印 | 5.4 ms / 28 次 / 2,656 B | — | 11.1 ms / 61.6 MB |
| `full` 冷 | 57.8 ms / 112 次 / 4,928 B | 8.4 ms / 288.0 MB | 45.4 ms / 192.0 MB |
| `full` 重印 | 8.2 ms / 28 次 / 2,704 B | — | 34.3 ms / 192.0 MB |

**关键结论 D**：每次渲染有 **112–117 次上传，总共只有 ~5 KB（平均 45 B，全是 uniform/常量）**，却花掉 33–58 ms —— 因为 Vulkan 后端**每次上传 = 一次 `vkQueueSubmit` + `vkQueueWaitIdle`**（`engine-ohos/upstream/engine/src/gpu/vulkan_gpu.cpp:799` → `:816` → `:704` → `:727`）。这是**纯固定开销**，与分辨率无关。
**关键结论 E**：`full` 档回读 192 MB（RGBA16）花 34–45 ms，`copy` 288 MB 花 8.4 ms —— 回读比拷贝慢 4 倍，是「显影完到出图」之间的一笔硬成本。
**关键结论 F**：`open` 时上传 288.7 MB（24 MP 源图）花 56.4 ms；`open` 自身 `{decode 242.8 ms, open 639.0 ms}`。

### 1.5 打开会话 / 预热（`warm_up` 方法由本调研新增到宿主 main）

| 场景 | 耗时 |
|---|---|
| 引擎进程**首次** `warm_up(portra_400, endura)` | **618.9 ms** = profiles 8.1 + **pipeline 588.6** + kernels 18.4 |
| 同进程再次 `warm_up` 同组合 | 30.1 ms（pipeline 7.8） |
| 换胶片 `pro_400h` / `ektar_100` / `gold_200` | 62.1 / 66.1 / 61.4 ms（pipeline 40.1 / 41.4 / 39.3） |
| `open`（24 MP，已预热） | `{decode 242.8, open 639.0}`；同进程第二次 open 仅 `{decode 109.3, open 36.3}`（10.7 MP） |
| `open`（10.7 MP，冷进程） | `{decode 108.3, open 609.2}` |

**关键结论 G**：**588 ms 的 CAM16 剖面/TC-LUT 构建是「每进程一次」**，不是每张照片一次；换胶片只额外 40 ms。宿主侧 `open` 的 639 ms 里 ~590 ms 是这一次性成本（真机 `engineInit` 的 `warm_up` 已付，见 `app/entry/src/main/ets/services/engineService.ets:6` 注释「970 ms warm_up」）。**每会话的真实 open 成本是 36–50 ms。**

### 1.6 `set_params` 单项 vs 结构性改动（24 MP）

| 改动 | `set_params` ms | invalidated | 之后那次渲染 |
|---|---|---|---|
| 只改曝光 `print_exposure` | **0.4** | `print` | 重印 **11 ms** |
| 换胶片 `film_stock` | 80.1 | `shoot` | 冷渲染 33.6 ms |
| 换回胶片 | 35.4 | `shoot` | — |
| 换相纸 `print_stock` | 35.6 | `print` | 重印 73.5 ms |
| 换回相纸 | 39.9 | `print` | — |
| 开边框 `overscan_active+format` | 25.7 | `shoot` | 冷渲染 114.5 ms |
| 关边框 | 24.9 | `shoot` | — |

**关键结论 H**：**只改印相参数（曝光/滤镜）完全走 `reprint`，11 ms**，已经是正确路径；**换胶片/换相纸/开边框都只花 25–80 ms 的 `set_params`，不会触发全量重建**（引擎 `spk_set_params` 只重载剖面 + 标脏，`engine-ohos/upstream/engine/src/pipeline/engine.cpp:1742+`）。所以「只改印相参数却重跑负片链」**不存在**。

### 1.7 每个会话的「首帧」额外成本（本次调研最重要的发现）

固定用 `live` 档、同一进程、先 `warm_up`：

| 源尺寸 | 首帧 live | 第二帧 live | 是否需降采样 |
|---|---|---|---|
| 320×214 | **12.2** | 4.5 | 否（源 < 1600） |
| 1600×1066 | **303.6** | 38.9 | **否**（正好等于档位长边，`tier_image` 直接复用 `session->source`） |
| 1602×1068 | 341.6 | 49.5 | 是（1.001×） |
| 1700×1139 | 330.1 | 39.2 | 是 |
| 2400×1608 | 359.9 | 47.4 | 是 |
| 4000×2681 | 337.0 | 36.5 | 是 |
| 6000×4000 | 342.3 | 35.0 | 是 |

配套的 `vulkan_allocation` 计数（24 MP，传输埋点开着，绝对值偏高）：

| 渲染 | engine ms | 分配次数 | 分配字节 |
|---|---|---|---|
| 第 1 次 `live` | 386.7 | 33 | **814.8 MB** |
| 第 2 次 `live` | 58.1 | 5 | 34.1 MB |
| 第 1 次 `preview` | 163.2 | 17 | **1047.8 MB** |
| 第 1 次 `full` | 362.9 | 13 | **2400.0 MB** |
| 第 2 次 `full` | 274.1 | 5 | 480.0 MB |

**关键结论 I**：**每个会话的第一帧固定多花 ~300 ms，与档位无关、与源图大小无关（连不需要降采样的 1600×1066 也一样），第二帧就消失。** 它对应「第一次触碰 GPU 内存池」：一次 `live` 要新分配 ~800 MB、一次 `full` 要 ~2.4 GB 显存（1600×1066 那次 30 次分配 218 MB / 317 ms ≈ 1.45 ms/MB，正是 WDDM 首次映射/清零的速度）。**这个 300 ms 没有任何 Timer 覆盖**（`materialise`/`tier_image`/分配都不在 `node_times` 里），所以日志里看不到。

**关键结论 J**：`spk_close` 会 `trim_pool` 释放这些缓冲。因此**「重建负片」= close + open + 首帧，必然重付这 300 ms**；而同一会话内换胶片（`set_params` → 冷渲染）**不用付**（实测 33.6 ms）。这是重建路径与参数路径之间最大的单笔差异。

### 1.8 分带（strip）实测（24 MP）

| `striped` / `strip_rows` | live 冷 | live 重印 | preview 冷 | full 冷 | full 重印 |
|---|---|---|---|---|---|
| false（默认，App 也从不开启） | 39.6 | 13.4 | 112.1 | **265.0** | 86.5 |
| true / 512 | 94.0 | 18.7 | 170.2 | 730.2 | 115.8 |
| true / 1024 | — | — | — | **失败** `Vulkan buffer memory failed (VkResult -2)` | — |
| true / 2048 | — | — | — | **失败** `VkResult -2` | — |
| true / 4000（≈不分带） | 40.2 | — | — | 276.0 | — |

**关键结论 K**：分带是**省显存**的模式，**不是提速**：512 行/带慢 2.4–2.8×（每带都有 halo 重叠 + 额外 submit），1024/2048 在本机 8 GB 卡上直接 OOM（连 `striped=false` 的 2.4 GB 都接近上限）。App 目前从不开启分带（`striped` 恒为默认 false），与「45 MP 必须分带」的既有认知一致，但**在 24 MP 以下开启分带只会更慢**。

### 1.9 CPU 侧（ArkTS / N-API）实测

| 项目 | 数值 |
|---|---|
| `grade_kernel` 1600×1067 调色（含 3×4096 LUT 构建） | **33.3 / 34.5 ms**（中性短路 1.1 ms） |
| `grade_kernel` 3400×2267 调色 | **149.8 / 152.4 ms**（中性短路 6.4 ms） |
| LUT 构建 | 0.69 ms（3×4096 含 pow）；six+LGG 1.22 ms |
| 3400 六滑块+LGG / +曲线 / +HSL 单带 / 8 带全开 | 137.4 / 153.2 / 189.0 / 200.1 ms |
| `napi_init.cpp` 渲染后 16-bit 帧逐行 memcpy 到 `slot.grade16` | 1600×1066×8 B = 13.6 MB，**未计时** |
| 直方图 | `pixmap.readPixelsToBuffer` 整帧回读 + 48 行/片 × 每 4 像素采样（`EditorVM.ets:4194/4203`），**未计时** |

`bash engine-ohos/tests/grade_kernel/run.sh` → `74 passed, 0 failed`。
按 ~19.5 ns/px 外推，**24 MP 全图调色 ≈ 470 ms**（真机 ARM 更慢），这是「导出」路径上的一笔大成本；`live`（1600）33 ms、`preview`（3400）150 ms 则分别落在「拖动滑杆」和「预览」路径上。

### 1.10 重建 vs 参数路径（宿主模拟 App 的真实调用序列）

| 场景 | 实测 |
|---|---|
| 同会话换胶片（`set_params` → invalidated=shoot → 冷渲染） | 80.1 + **33.6** ms |
| close + open + 首帧（= App 的 `rebuildShoot`） | 36（open，已预热）+ **340.9** ms |
| 同会话二次冷渲染（无 close） | 35–38 ms |

→ **重建路径比「参数路径」多花的 300 ms，几乎全部是「关会话丢显存池 → 首帧重新分配」**，不是负片链重算（负片链冷渲染只要 33–38 ms）。

---

## §2 瓶颈结论（按耗时占比排序）

### 2.1 `full` 档（导出/重建后的大图渲染，24 MP = 263.8 ms）

| # | 项 | ms | 占比 | 证据 |
|---|---|---|---|---|
| 1 | `filming.expose.halation` | 113.8 | 43% | §1.3 |
| 2 | `filming.develop.dir_couplers` | 89.2 | 34% | §1.3 |
| 3 | `filming.develop.grain` | 28.3 | 11% | §1.3 |
| 4 | 回读 192 MB RGBA16 | 34–45 | 13–17% | §1.4（`materialise` 后 `read`，**无 Timer**） |
| 5 | `copy` 288 MB | 8.4 | 3% | §1.4 |
| 6 | 上传 112 次（共 4.9 KB） | 57.8 | 22% | §1.4（transfer 埋点下；稳态约 12–20 ms） |
| 7 | `upsample`+`exposure`+`scan_spectral`+`enlarger` | 48.0 | 18% | §1.3 |

（注：halation/couplers/grain 的占比互斥，其余项与它们部分重叠计时口径不同，不严格加和。）

**`full` 的 263.8 ms 里，负片链占 ~230 ms（87%），其中 halation+couplers 占 203 ms（77%）。**

### 2.2 `live` 档（拖动滑杆，37.0 ms）

halation 11.0（31%）+ couplers 9.9（28%）+ grain 3.7（10%）= **24.6 ms（占节点和 70%、占引擎 59%）**；回读 13.6 MB 3.2 ms；上传 24 次 3.6 ms。
**固定开销下限 ~12 ms**（320×214 实测 12.15 ms），即「与像素无关」的部分（113 次 submit 的 wait + 描述符池创建）在 `live` 上就占了 1/3。

### 2.3 `preview` 档（100.8 ms）

halation 27.0（31%）+ couplers 23.0（26%）+ grain 10.3（12%）= 60.3 ms（69%）；回读 61.6 MB 11.1 ms；上传 28 次 5.4 ms。
**preview 档没有做任何「按 full 尺寸」的无谓工作**：`tier_image` 在 3400 封顶（`engine-ohos/upstream/engine/src/pipeline/engine.cpp:1037`），`upsample` 只有 8.3 ms，`overscan` 走的是档位尺寸（`set_source_long_edge` `engine.cpp:1270` 只改 `pixel_size_um_`，`pipeline.cpp:116`）。**结论：preview 没有「多余的高分辨率工作」，它慢是因为它真的在算 3400 长边的负片链。**

### 2.4 「首帧 300 ms」与显存池（重建路径的最大单笔）

- 每会话第一帧固定 +300 ms，第二帧消失（§1.7），**任何 Timer 都没覆盖它**。
- 对应一次 `live` 新分配 814.8 MB、一次 `full` 新分配 **2400 MB** 显存（§1.7）。1600×1066 那次 218.3 MB / 30 次分配 → 1.45 ms/MB，符合「首次映射 + 清零」。
- `spk_close` → `trim_pool` 把池还回去，所以 **App 每次 `rebuildShoot`（`EditorVM.ets:3587`：close → open → 首帧）都重付**。
- 这也解释了 8 GB 卡上 `strip_rows=1024` 直接 OOM：`full` 峰值本来就 2.4 GB。

### 2.5 每次 submit 都 `vkQueueWaitIdle`（固定开销 12–58 ms）

`engine-ohos/upstream/engine/src/gpu/vulkan_gpu.cpp`：
- `submit_sync()` `:704`：每次 `vkAllocateCommandBuffers` → record → `vkQueueSubmit` → **`:727 vkQueueWaitIdle(queue_)`** → `vkFreeCommandBuffers`。
- `dispatch()` `:535`：**每次 dispatch** 都 `vkCreateDescriptorPool` + `vkAllocateDescriptorSets` + `vkUpdateDescriptorSets` + `submit_sync` + `vkDestroyDescriptorPool`。
- `upload_data()` `:799`：**每次上传**（含 45 B 的 uniform）都 `submit_sync` 一次。
- `flush()` `:616`：`return true; // dispatch is synchronous for this milestone` —— 所以全引擎没有任何批量提交。

→ 一次 `live` 渲染 113 次 submit、一次 `full` 112 次，每次至少一次用户态↔内核往返。**这是「小图也要 12 ms」的根因**，也是唯一一处「改一处、三档全受益」的地方。

### 2.6 结构性改动是否会重跑负片链

不会（§1.6）。`spk_set_params` 只做 `init_params`/`apply_delta` + 标脏（`engine-ohos/upstream/engine/src/pipeline/engine.cpp:1742+`），重活留到下一次渲染；而「只改印相参数」的那次渲染走 `reprint`（11 ms）。**唯一的浪费在 App 层**：`rebuildShoot` 用于 `closeCurrent()` 之后的所有路径（`EditorVM.ets:3587`），其中「材质类」改动其实可以走 `set_params`（`commitShoot` 已经这么做了，`EditorVM.ets:2669`），但**几何/撤销/项目加载仍走重建**，于是每次多付 300 ms 首帧。

### 2.7 多余的整帧拷贝/格式转换

| 位置 | 内容 | 代价 |
|---|---|---|
| `napi_init.cpp:1393-1396` | 渲染后把整帧 RGBA16 逐行 memcpy 到 `slot.grade16`（**每帧都做**，只为了之后可能 `regrade`） | 1600×1066 = 13.6 MB/帧；24 MP = 192 MB/帧，**未计时** |
| `napi_init.cpp:1379` `write_rgba8` | 调色核 + `ofstream` 写整帧 `.rgba` | `live` 33 ms、`preview` 150 ms、`full` ~470 ms（x86 估算） |
| `EditorVM.ets:4194` | `pixmap.readPixelsToBuffer` **整帧再回读一次**做直方图（只采样 1/4 像素） | 24 MP = 96 MB 拷贝，未计时 |
| `materialise` → 回读 | 引擎侧 RGBA16 → host，`full` 192 MB / 34–45 ms | 占 full 13–17% |
| `copy` 288 MB | 引擎内部 plane 间整帧拷贝 | 8.4 ms |

### 2.8 分带 / 池分配粒度

- 分带（§1.8）：512 行/带慢 2.4–2.8×；1024/2048 直接 OOM。**不是优化手段**，是省显存手段。
- 池分配：`allocate()` `engine-ohos/upstream/engine/src/gpu/vulkan_gpu.cpp:837` 按 size class 复用，但 `update_high_water()` 每次分配都 O(#buffers) 扫全表；真正的成本不在这个循环，而在**首次 `vkAllocateMemory` 的 1.45 ms/MB**（§1.7）。

### 2.9 shader 首次编译是否算进用户等待

- 宿主实测：`warm_up` 里 `kernels` 只有 18.4 ms（§1.5），`pipeline`（CAM16/TC-LUT）588.6 ms。所以 **shader 编译本身不贵（~18 ms）**。
- 但 `get_pipeline()`（`vulkan_gpu.cpp:971`）用 `VK_NULL_HANDLE` 建管线、**没有磁盘 pipeline cache**，冷启动进程后第一次用某 shader 仍要现编（宿主上被 `warm_up` 掩掉）。App 的 `engineInit` 已调 `warm_up`（`napi_init.cpp:217`），所以**首帧的 300 ms 不是编译**（§1.7 已证明与档位/尺寸无关、第二帧消失），而是内存池。
- 真机上「第一次拖滑杆卡一下」若存在，需要真机日志确认，**未测**。

### 2.10 连续拖动滑杆是否已做 coalesce

- **渲染层已做**：`EditorVM.ets:3571` `rebuildShoot` 单飞 + `rebuildPending`；`:3690 supersededByNewer`；`:3706 canSkipRebuild`。但**已经开始的渲染无法取消**（`napi_init.cpp` 的 `Render` 是同步的），所以拖动时仍会排队执行若干个 37 ms 的 `live` 渲染。
- **参数层已做**：`commitPrint` 80 ms 防抖（`EditorVM.ets:1859`），`commitShoot` 也有防抖。
- **没有做的**：拖动过程中没有「更低档」的临时渲染（例如 800 长边草稿），也没有「渲染中跳过中间帧」的机制 —— 但 37 ms/帧本身已接近 27 fps，真机若更慢，这条才有意义（**未测**）。

---

## §3 优化清单（按 收益/风险/改动面 排序）

| # | 优化 | 现状 | 预期收益 | 改动位置 | 风险 | 工作量 |
|---|---|---|---|---|---|---|
| 1 | **重建走 `set_params` 而不是 close/open** | 重建 = close+open+首帧，多付 ~300 ms | **省 300 ms/次重建**（约 90% 的重建时间） | `EditorVM.ets:3587 rebuildShoot` 与 `:3774 openNegative`；只对「源图未变」的重建改为 `setSessionParams` + 冷渲染 | 中：需确认引擎对 geometry/undo 的 delta 都能表达；不涉及像素等价 | 1–2 天 |
| 2 | **保留会话 / 不 trim 池**（`spk_close` 前不释放，或复用 engine 的 pool） | 每次重建丢 800 MB–2.4 GB 显存池 | **省 300 ms**，且避免 2.4 GB 反复分配（真机 OOM 风险↓） | `engine-ohos/upstream/engine/src/pipeline/engine.cpp`（`spk_close` 的 `trim_pool`）+ `napi_init.cpp` 会话槽管理 | 中：显存常驻（移动端要权衡）；需真机内存曲线 | 2–3 天 |
| 3 | **批量提交 / 去掉每 dispatch 的 `vkQueueWaitIdle`** | 113 次 submit/帧，每次 wait；12–58 ms 固定开销 | **省 10–45 ms/帧**（`live` 37→~25，`full` 264→~230） | `vulkan_gpu.cpp:704` `submit_sync`、`:535` `dispatch`（描述符池复用）、`:799` `upload_data`（合并小上传到一次 submit） | 中高：要重排 barrier，可能改变浮点求和顺序 → **需要重跑逐字节等价**；改 shader 需 `sync-shaders.sh` | 3–5 天 |
| 4 | **halation / dir_couplers 降本** | 231 ms / 24 MP（76% 节点和） | 各降 20% → **省 ~46 ms（full）/ ~7 ms（live）** | `pipeline.cpp:1388` halation（4 分量高斯）、`:1546` `node_dir_couplers`（8 分量）→ 半分辨率 scatter + 上采样，或分量合并 | **高**：直接改变成像结果，需要重新做视觉基线 | 5–8 天 |
| 5 | **`full` 回读改 8-bit 直出** | 回读 192 MB RGBA16 / 34–45 ms，随后 N-API 再转 RGBA8 | **省 ~30 ms + 192 MB 带宽** | `engine.cpp:1187 materialise`（新增 `spk_materialise_rgba8`）+ `napi_init.cpp:1379` | 低-中：`regrade` 需要 16-bit 源，需保留两条路 | 2–3 天 |
| 6 | **去掉 `slot.grade16` 的每帧整帧 memcpy** | 每帧多拷 13.6–192 MB（未计时） | 估计 5–20 ms（`full`） | `napi_init.cpp:1393-1396`（改成 `regrade` 时再从引擎取，或只拷 live 档） | 低：只影响 `regrade` 前置条件 | 0.5 天 |
| 7 | **直方图不整帧回读** | `readPixelsToBuffer` 整帧（24 MP 96 MB）只为 1/4 采样 | 省一次整帧拷贝（未计时，估计 10–30 ms） | `EditorVM.ets:4194` → 复用 `write_rgba8` 已生成的 `.rgba` 文件，或引擎侧出 256-bin 直方图 | 低 | 0.5–1 天 |
| 8 | **`preview` 档降采样目标**（3400 → 2400） | 100.8 ms | ~50%（按像素 0.5×） | `engineService.ets` 的 `preview_long_edge` 常量 | 低，但**改变观感**（用户可见） | 0.5 天 |
| 9 | **拖动时草稿档**（800 长边） | 无 | `live` 37 → ~15 ms | `EditorVM.renderLive` 增加 `draft` tier + 停手后补一帧 `live` | 中：需要 UI 状态机；引擎侧要新增档位或复用 `preview_long_edge` | 2 天 |
| 10 | **pipeline cache 落盘**（`VkPipelineCache`） | `VK_NULL_HANDLE`，冷启动现编（~18 ms） | ~10–18 ms 冷启动 | `vulkan_gpu.cpp:971` | 低 | 1 天 |
| 11 | 分带提速 | 512 行慢 2.4× | **负收益**，不建议 | — | — | — |

> 收益口径：`live` 37.0 / `preview` 100.8 / `full` 263.8 / 重建 ≈ 340 ms（宿主 RTX 3060 Ti）。

---

## §4 埋点方案（只出方案，不改代码）

目标：拿到一行日志就能回答「这次为什么慢」——是负片链、是回读、是首帧分配、还是 CPU 调色。

### 4.1 需要的字段

| 字段 | 含义 | 现状 |
|---|---|---|
| `tier` | `live`/`preview`/`full` | 有（拼在 reason 里） |
| `src_w×src_h`, `tier_w×tier_h` | 源图 / 档位图尺寸 | **缺** |
| `reprint` | 是否走重印 | 有 |
| `striped`/`strip_rows` | 是否分带 | **缺** |
| `engine_ms` | 引擎内部总耗时（`out->elapsed_ms`） | 有（`elapsed_ms`） |
| `nodes{}` | 逐 stage ms（hal/dc/gr/us/...） | 引擎有（`node_times`），但**被环境变量锁死**，App 拿不到 |
| `readback_ms` | `materialise` + 回读 | **缺**（无 Timer） |
| `upload_ms`/`upload_calls` | 小上传次数与总耗时 | 引擎有（`transfer_timings`），同样被环境变量锁死 |
| `copy_ms` | 引擎内部整帧拷贝 | 同上 |
| `first_frame` | 是否本会话首帧 | **缺**（这是 300 ms 的判据） |
| `alloc_mb` | 本帧新分配显存 | **缺**（有 `vulkan_allocation` 日志行，未汇总） |
| `setparams_ms`/`inv` | 参数变更耗时与被标脏的层 | 有（N-API 返回值），**没打日志** |
| `grade_ms`/`write_ms` | CPU 调色 / 落盘 | 有（`grade_ms`），`write` 未拆 |
| `total_ms` | 端到端（ArkTS 侧 `Date.now()` 差） | 有（`wall_ms`） |

### 4.2 落点

1. **引擎侧**（`engine-ohos/upstream/engine/src/pipeline/engine.cpp`）
   - `render_tier()` `:1219` 已有 `Timer` 体系；在 `:1282 materialise` 外包一个 `Timer("output.materialise")`，在 `:1269 tier_image` 外包 `Timer("tier.image")` —— 这样它们自动进 `node_times`。
   - `:1288` 的返回 JSON 增加 `"readback_ms"`, `"first_frame"`, `"alloc_bytes"`（后者从 `PoolAudit` 取，`vulkan_gpu.cpp` 的 `audit_` 已有统计）。
   - **把 `node_times` 的开关从环境变量改成参数**：`:1240` 目前是 `std::getenv("SPEKTRAFILM_NODE_TIMINGS")`；改成「环境变量 **或** `progress.detailed`」即可让 App 按需打开（App 已能设 `progress`）。
2. **N-API**（`app/entry/src/main/cpp/napi_init.cpp`）
   - `Render()` `:1318`：在 `write_rgba8`（`:1379`）前后加 `std::chrono`，把 `readback`（引擎回包前）、`grade`、`write`、`copy16`（`:1393-1396` 的 memcpy）分开；回包 JSON 增加 `readback_ms`/`write_ms`/`copy16_ms`。
   - 日志行 `:1415` 已有 `engine %.1f wall %.1f reprint=%d grade=%.1f`，**追加字段即可**，不要新 tag。
   - `SetParams()` 处补一行 `setparams <ms> inv=<invalidated>`。
3. **ArkTS**（`app/entry/src/main/ets/services/engineLog.ets`）
   - 新增**一个**导出函数（与现有 4 个同风格、同 tag、同 `isLoggable` 门控）：
     ```ts
     export function logRenderDetail(detail: string): void {   // 调用方拼好 kv 串
       if (!loggable(hilog.LogLevel.INFO)) return;
       hilog.info(DOMAIN, TAG, 'render %{public}s', detail);
     }
     ```
   - 调用点：`engineService.ets:320` `renderSession()`（那里正好有完整 `report`）与 `:277` `setSessionParams()`。

### 4.3 日志格式（一行可 grep，沿用 `LatentEngine` tag / `0xA100`）

```
render live 36.8ms tier=1600x1066 src=6000x4000 reprint=0 striped=0 first=0 alloc=0.0MB
  nodes{hal=11.0,dc=9.9,gr=3.7,us=2.7,enl=1.4,exp=1.3,scan=1.2,uns=0.9}
  up=3.6/24 copy=1.7 read=7.3 grade=33.1 write=4.2 total=88.4
setparams print_exposure 0.4ms inv=print
open session 36.3ms decode=109.3 profile=0 kernels=0 first_frame=0
```

- 全部 `key=value`，用 `hilog -T LatentEngine | grep -E '^(render|setparams|open)'` 抓。
- 只在 INFO 且 `isLoggable` 为真时拼串（现有约定，`engineLog.ets:24`），关闭时零开销。
- `nodes{}` 只在显式开启时输出（拖动时关，复现问题时开），避免热路径拼串。
- 与现有 `render %s %dms` 行**共存**：旧行保留（兼容既有验收脚本按 `render:<tier>` 匹配），新行多一个 `render <tier> <ms>ms ...` 形态；两者同 tag。

### 4.4 真机验收怎么用

1. 复现「慢」→ `hilog -T LatentEngine > perf.log`。
2. `grep 'first=1'` → 有就说明是重建首帧（300 ms 类）。
3. `grep 'alloc='` 看单帧是否 >500 MB。
4. `nodes{hal=...,dc=...}` 若两者 >60% → 负片链本身慢（真机 GPU 弱），否则看 `read`/`grade`/`write`。
5. `reprint=1` 但仍慢 → 看 `scan`/`enl`/`read`（重印只剩这三块）。

---

## §5 建议的第一批（≤3 项，1–2 天可完成且可验证）

| 顺序 | 事项 | 工作量 | 验收数值 |
|---|---|---|---|
| **1** | **先上 §4 埋点**（引擎 2 个 Timer + 3 个 JSON 字段 + N-API 拆分 + `logRenderDetail`） | 0.5–1 天 | 真机日志里能 grep 到 `first=1 alloc=... nodes{...}`；同一帧的 `nodes` 之和与 `engine_ms` 差 <10% |
| **2** | **重建改走 `set_params`**（源图未变时不 close/open） | 1–2 天 | 宿主模拟：重建 340.9 → **≤40 ms**；真机「重建 2.3 s」应显著下降；像素差 = 0（同一 `set_params` 路径已验证 33.6 ms） |
| **3** | **去掉两处整帧多余拷贝**：直方图复用已写出的 `.rgba`；`slot.grade16` 只在 `regrade` 需要时保留（或只保留 `live` 档） | 0.5–1 天 | 24 MP 导出：省一次 96 MB `readPixelsToBuffer` + 192 MB memcpy；`regrade` 仍可用（`napi_init.cpp:1442` 路径回归） |

第 2 批（不在本轮）：批量提交去 `vkQueueWaitIdle`（§3 #3，收益 10–45 ms/帧，但要重跑逐字节等价）、halation/couplers 降本（§3 #4，需视觉基线）。

---

## §6 未测 / 需要什么

| 项 | 原因 | 需要 |
|---|---|---|
| 真机（麒麟/骁龙）GPU 各档耗时 | 本机只有 RTX 3060 Ti + 宿主 Vulkan | 真机 HAP + `hilog -T LatentEngine`，按 §4 埋点抓一轮 |
| 真机首次 `warm_up` 是否仍 970 ms | 同上 | 真机启动日志 |
| `grade_kernel` 在 ARM 上的耗时 | 只在 x86 上跑过 | 真机导出计时（现有 `grade_ms` 字段已能回答） |
| 直方图 / `readPixelsToBuffer` 的真实耗时 | 代码里没有计时 | §4 埋点后再测 |
| `napi_init.cpp` 的 `copy16` 耗时 | 未计时 | 同上 |
| 45 MP 分带 | 手头最大 24 MP；且 1024/2048 行带在本机 OOM | 45 MP 源图 + 真机（真机显存更小，分带是必需的） |
| `spk_open_device`（设备缓冲直入） | Vulkan 后端未实现（`vulkan_gpu.cpp:448` 返回错误），仅 Apple/Metal 有 | 引擎侧实现；潜在省 ~235 ms（Apple 数据，OHOS 未验证） |

---

## 附：复现命令

```bash
# 三档稳态（中位数 5 次）
python qa_tmp/perf/bench.py --input qa_tmp/perf/in6000x4000.jpg --tag b6000 --repeat 5
# 分阶段
SPEKTRAFILM_NODE_TIMINGS=1 python qa_tmp/perf/measure.py --input qa_tmp/perf/in6000x4000.jpg \
    --tag 6000-nodes --node-timings --setparams
# 传输/回读
SPEKTRAFILM_TRANSFER_TIMINGS=1 python qa_tmp/perf/measure.py --input qa_tmp/perf/in6000x4000.jpg \
    --tag 6000-xfer --transfer-timings
# 首帧 / 预热 / 分带 / 重建成本
python qa_tmp/perf/micro.py livewarm
python qa_tmp/perf/micro.py warmups
python qa_tmp/perf/micro.py striped --rows 512
python qa_tmp/perf/micro.py rebuildcost
# CPU 调色核
bash engine-ohos/tests/grade_kernel/run.sh
```
