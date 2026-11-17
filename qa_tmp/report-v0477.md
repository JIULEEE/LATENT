# v0.47.7 批量提交 · 验收报告

> 日期：2026-11-08 · 根：`D:/12423/Documents/project/SpektraLab-oh`
> 唯一产品源码改动：`engine-ohos/upstream/engine/src/gpu/vulkan_gpu.cpp`
> 详细设计：`doc/05-开发文档/126-v0.47.7-批量提交.md`

## 1 现象

真机 `qa_tmp/device2.log`（Kirin Maleoon 910）：

```
[1214.5] render: OK 1600x1197 engine 858.7 ms ... reprint=0
[1263.9] render: OK 1600x1197 engine 888.5 ms ... reprint=0
[ 493.5] render: OK 1600x1197 engine 302.5 ms ... reprint=1
```

同一档位宿主（RTX 3060 Ti）37 ms。`report-perf.md` §1.4 显示一次渲染 112–117 次上传、
每次上传/分发都走 `submit_sync()` → `vkQueueSubmit + vkQueueWaitIdle`。真机每次 wait ≈ 7 ms，
113 × 7 ≈ 790 ms，与 858 ms 对得上。

## 2 改法

- `begin_frame()` 分配并开始**帧级 primary command buffer**；`end_frame()` 只提交一次并等待一次。
- `dispatch()`：描述符 set 从**帧级描述符池**（64 set × 8 storage buffer，满则新开池）分配，
  只记录 `vkCmdDispatch`；记录前插 `ALL_COMMANDS → COMPUTE_SHADER` 的 `VK_MEMORY_BARRIER`
  （`src=MEMORY_READ|MEMORY_WRITE`，`dst=SHADER_READ|SHADER_WRITE`），复刻「等上一 dispatch」的可见性。
- `upload_data()`：帧内 staging 环（每次上传一个 staging，跨帧复用）+ `vkCmdCopyBuffer` 记录进同一命令缓冲；
  插 `HOST_WRITE → TRANSFER_READ` buffer barrier 与 `TRANSFER_WRITE → ALL_COMMANDS` memory barrier。
- `copy()`：同样只记录，前后各一次全屏障。
- `read()`：回读拷贝也记录进当前命令缓冲，`TRANSFER_WRITE → HOST_READ` 屏障后**提交整帧并等待一次**，再 map/memcpy。
- `flush()`：默认只插 `ALL_COMMANDS → ALL_COMMANDS`、`MEMORY_READ|MEMORY_WRITE` 全屏障，不提交
  （`pipeline.cpp` 每节点一次 flush × 34 次，若都提交则仍是 34 次 submit）；`SPEKTRAFILM_SYNC_DISPATCH=1` 时提交，回旧语义。
- 生命周期：`release()` 在录制期间把 persistent buffer 延迟到提交后销毁；`trim_pool()` 先提交再回收；
  `end_frame()` 释放命令缓冲/描述符池/待销毁缓冲。
- 日志：每帧 `[gpu] submits=N waits=M`。

## 3 等价性（逐字节）

宿主，同一图同一组 `BASE` 参数，改动前二进制 vs 改动后：

| 图 / 档位 | 基线 sha256 | v0.47.7 sha256 | 相同 |
|---|---|---|---|
| 1600×1066 `live` 冷 | `7f6cf75f0dc19fbbab3e5d817b88576816f377b023602afb6e2bc8f39b272062` | 同左 | ✅ |
| 1600×1066 `live` 重印 | `8f6c8f81e4bc1af1fa0e5bc627ee92014353e5e7c3e6c2459d907bb77afc2a1c` | 同左 | ✅ |
| 1600×1066 `preview` 冷 | `ea3a5f65f6fde4e4fa630736ad250300d4c8031283951079ee94877fa66aa8c2` | 同左 | ✅ |
| 1600×1066 `preview` 重印 | `908e5bcf6be957df5680904f6ed7c2e26a3a40e3bed4ae9a2525f85c2eb831cf` | 同左 | ✅ |
| 1600×1066 `full` 冷 | `8a0254367ed1c9d255c2faed0779098d51e467940e8ad8b2e8fac3eb6c6ab96c` | 同左 | ✅ |
| 1600×1066 `full` 重印 | `d7a01188705c39819b9e4dd791bae0d5efe7044357e75361fd7d282441f1f7d7` | 同左 | ✅ |
| 6000×4000 `full` 冷（24 MP） | `8c4d5e9bebf1e60eabc21f4978ee5579010b79dbd396178c9f44e2117c5bc637` | 同左 | ✅ |
| 6000×4000 `full` 重印（24 MP） | `51c8ca564a33ce589de42941ee1ba58a73325cf7d7256670498e08783b499361` | 同左 | ✅ |

`SPEKTRAFILM_SYNC_DISPATCH=1` 复跑 1600 `live`：`7f6cf75f…b272062`（不变），
`[gpu] submits=166 waits=166`（旧路径）。

宿主测试：`overscan_raster` ALL OK (0 failures) · `scene_latitude_kernel` 24117 项 0 失败 ·
`di_encode_kernel` 2021 项 0 失败 · `grade_kernel` 74 passed 0 failed · `linear_lut` 9 passed 0 failed
（4640×3472 sha256 `ad3f8b3d2bde0fbea0681180ce0f06a91273f16fb845b15f8807edae57f3771b`）·
`jpeg444` exit 0 · `tiff16_reader` 159 passed 0 failed · `film_bypass` `film_bypass now True`。
（无 `band_purity` 测试目录。）

## 4 submits / waits

`qa_tmp/hash-v0477b-16-new.log`：

```
[gpu] submits=1 waits=1      # warm_up
[gpu] submits=2 waits=2      # open
[gpu] submits=1 waits=1      # live 冷
[gpu] submits=1 waits=1      # live 重印
[gpu] submits=1 waits=1      # preview 冷
[gpu] submits=1 waits=1      # preview 重印
[gpu] submits=1 waits=1      # full 冷
[gpu] submits=1 waits=1      # full 重印
```

- 旧：每次渲染 **112–117** 次 submit + 同数 wait。
- 新：每次渲染 **1** 次（`full` 中途 2 次 host read 时为 2–3 次，≤3 达标）。
- `open`：2 次（源图上传 + 首帧前回读）。

## 5 耗时（宿主 RTX 3060 Ti，引擎 `timings_ms.engine`）

同一进程、同一会话，连续 3 次取第 2/3 次（避开首帧显存池首次映射 ~300 ms）：

| 场景 | v0.47.6 | v0.47.7 | 变化 |
|---|---|---|---|
| 1600×1066 `live` 第 2 帧 | 39.5 ms | 30.0 ms | −24% |
| 1600×1066 `live` 第 3 帧 | 41.3 ms | 24.9 ms | −40% |
| 24 MP `full` 第 2 帧 | 259.8 ms | 251.1 ms | −3.3% |
| 24 MP `full` 第 3 帧 | 257.7 ms | 243.9 ms | −5.4% |

全档位同进程（`live → preview → full`，含首帧分配）：

| 档位 | v0.47.6 | v0.47.7 | 变化 |
|---|---|---|---|
| `live` 冷 | 369.9 | 362.1 | −2% |
| `live` 重印 | 12.3 | 9.1 | −26% |
| `preview` 冷 | 136.5 | 115.8 | −15% |
| `preview` 重印 | 33.9 | 30.9 | −9% |
| `full` 冷 | 332.7 | 294.4 | −11.5% |
| `full` 重印 | 104.2 | 83.7 | −20% |

节点耗时（24 MP `full` 第 3 帧）：212.8 ms（含 wait）→ 16.1 ms（只记录）；
GPU 执行时间转移到 `read`/`end_frame` 的等待里，`read` 埋点因此显示整帧时间（记账位置变化）。

**未达标（诚实记录）**：宿主 24 MP `full` 243.9 ms > 230 ms、1600 `live` 第 3 帧 24.9 ms > 20 ms。
批量提交后剩余 ~213 ms 是 kernel 纯 GPU 执行（halation + dir_couplers + grain 占 60%+），
不属于提交开销；`live` 重印 9.1 ms 已满足 ≤20 ms。真机收益需按 §15.45 复测。

## 6 门禁

| 门禁 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | 83 passed, 0 failed（ALL OK） |
| `check-ui-compliance.py` | 44 处图标 · FAIL 0 · WARN 0 · PASS |
| `check-invisibles.py .` | 无不可见字符 |
| `check-fr-table.py` | 176 个引用，问题 0 |
| `verify-release.sh <hap> --submit` | RESULT: PASS（release profile、签名可验、SPIR-V 44、profiles 34、字体 5、blob 9450196 B） |

## 7 产物与版本

- `app/AppScope/app.json5`：`versionCode 4707` / `versionName 0.47.7`（唯一写入者）。
- `engine-ohos/dist/LATENT-v0.47.7-arm64-sign.hap`：**25,052,020 B**，
  sha256 `93c37a7336e8062c729b6627e076dd24c28bb9a085cea479ece4fa0b48bc8134`
- `engine-ohos/dist/LATENT-v0.47.7.app`：**14,400,753 B**，
  sha256 `bd5da5f52c998a14d1c54aa8fd464fcf5a600647c764e669ee1173f9e955b452`
- 包内 `libs/arm64-v8a/liblatent.so` 1,254,040 B，含 `submits=`、`probe:`、`vulkan_transfer`；
  `srgb_lut.h` 是 release arm64 编译依赖（`.ninja_deps` 命中）；`ets/modules.abc` 含
  `fast rebuild failed -> fallback close/open` 与 `geometry_flip_h`。

## 8 文档

- 新建 `doc/05-开发文档/126-v0.47.7-批量提交.md`（语义对照、屏障矩阵、等价证据、submits/waits、三档耗时、未达标项）。
- `doc/00-项目总览与路线图.md` 新增 v0.47.7 版本行。
- `doc/05-开发文档/11-真机测试清单.md` 新增 §15.45（6 条）。

## 9 末 12 行验收

```
submits/waits : 113 → 1（full 2–3）· open 2 · sync 开关 166
live 1600     : 39.5/41.3 → 30.0/24.9 ms（第 2/3 帧）
preview 3400  : 136.5/33.9 → 115.8/30.9 ms（冷/重印）
full 24MP     : 259.8/257.7 → 251.1/243.9 ms（第 2/3 帧）
full 重印     : 104.2 → 83.7 ms
sha256 1600   : 7f6cf75f… / 8f6c8f81… / ea3a5f65… / 908e5bcf… / 8a025436… / d7a01188…（8/8 相同）
sha256 24MP   : 8c4d5e9b… / 51c8ca56…（冷/重印，相同）
等价性        : 1600 六档 + 24 MP 冷/重印，逐字节相同
门禁          : arkts 83/0 · UI FAIL0/WARN0 · invisibles 0 · FR 0 · verify --submit PASS
版本          : 4707 / 0.47.7
hap           : 25,052,020 B  93c37a73…
app           : 14,400,753 B  bd5da5f5…
未达标        : 宿主 24MP 243.9 > 230 ms、live 24.9 > 20 ms（GPU kernel 执行占主导）
真机          : 待 §15.45 复测（目标 live 冷 ≤400 ms、重印 ≤150 ms）
```
