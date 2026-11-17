# v0.47.6 报告 · 重建快路径（set_params 复用会话）

> 版本 4706 / 0.47.6 · 2026-11-08 · 根 `D:/12423/Documents/project/SpektraLab-oh`
> 设计说明：`doc/05-开发文档/125-v0.47.6-重建快路径.md`

## 1 现象

真机 16.1 MP 每次 `rebuildShoot` 都是 `closeSession → openSession → 首帧`：

- `convert` 1651 ms（v0.47.4 已 LUT 化）
- `open_ms` 158 ms
- 首帧 +300 ms（`spk_close → trim_pool` 归还 800 MB–2.4 GB，下次重新分配/映射）
- 用户感知「重建 2.3 秒」

宿主已证：源图不变时只发 `set_params` 再渲染，像素差 0。

## 2 改法

### 2.1 `EditorVM.ets` 重建快路径

- 新增 `canReuseSession()`：`sessionOpen && token && prepared === sessionPrepared &&
  inputSpace === sessionSpace && !engineUnsupported && (mock || engineState === 'done')`。
- `runRebuild()` 命中快路径 → `runFastRebuild()`：`beginRender → syncParams(全量 delta) → renderLive()`，
  **不 close**。只脏印相层（`invalidated === 'print'`）时 `renderLive(true)` 走 reprint，其余冷渲。
- 快路径失败（会话被拆/引擎拒绝 delta）→ 日志 `fast rebuild failed -> fallback close/open`，
  自动回退原 `close/open` 慢路径，不把失败暴露给用户。
- `sessionPrepared` 在 `openNegative()` 成功后记录，`closeCurrent()` / `clearProject()` 清空。
- 日志：`rebuild fast=1|0 session=… same_prepared=… space=A->B`；`openSession … fast=0`。

### 2.2 显存池

快路径不调 `spk_close`，因此不触发 `trim_pool`。宿主连续 3 次重建
`memory_report.total_bytes`：close+open `0 / 0 / 0`；set_params `592,572,612 ×3`。

### 2.3 两处整帧拷贝

- `cpp/napi_init.cpp`：`reprint=1 && tier=live && 尺寸/档位一致` 时保留上一份 `grade16`
  （`grade16=kept`，重印负片逐字节不变）；冷渲仍只对 `live` 且 ≤48 MiB 拷贝（`grade16=copied`）。
  日志追加 `grade16=… copy16=… ms`。
- `EditorVM.ets#runHistogram`：改为 4 条横向窄带 `pixmap.readPixels(area)`，只回读 ≈h/4 行
  （≈1/4 字节，样本数与旧实现相同）；失败回退整帧 `readPixelsToBuffer`。

## 3 验收数值

### 3.1 门禁

| 项 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | exit 0，6 组 `ALL OK` |
| `check-ui-compliance.py` | 44 处图标 · FAIL 0 · WARN 0 · PASS |
| `check-invisibles.py .` | 0 |
| `check-fr-table.py` | 176 引用 · 0 问题 |
| `verify-release --submit` | **PASS**（SPIR-V 44 / profiles 34 / 字体 5 / 光谱 9,450,196 B / 0.47.6 / 4706 / release 签名） |

### 3.2 包

| 产物 | 字节 | sha256 |
|---|---|---|
| `dist/LATENT-v0.47.6-arm64-sign.hap` | 25,044,288 | `97f3207e5ae79810d14895a753196a7294087ce9372c006962644ebab7e723ab` |
| `dist/LATENT-v0.47.6.app` | 14,395,569 | `e327a7bbdc65333215cb40d835da888c568baa40939a303b27bbd237501dd41b` |

包内容核对（解包 + `llvm-strings`）：

- LUT：`liblatent.so` 含 `latent_srgb::table8/table16/rgba8_to_linear` 符号；
- 裁切 flip：`modules.abc` 含 `geometry_flip_h`、`sourceCropFor`；
- 诊断页：含 `setup_cam16`、`materialise`、`first_frame`；
- ARW 分流：含 `prepareRaw`、`LibRaw`、`decode ext=`；
- 快路径/拷贝：含 `rebuild fast=`、`fast=0`、`fast rebuild failed -> fallback close/open`、
  `grade16=%s copy16=%.2f ms`。

## 4 等价矩阵（宿主 `qa_tmp/perf/rebuildcost.py`）

同一张 `in4000x2681.jpg`；旧 = 新开会话（全量参数）冷渲，新 = 原会话 `set_params` + 渲染。
**7/7 sha256 逐字节相同**（含尺寸变化）。

## 5 耗时与显存（宿主 live）

- 旧 close+open+首帧：engine `460.5/447.6/346.5`，均值 **418.2 ms**；wall 均值 636.4 ms。
- 新 set_params+渲染：engine `14.2/13.3/16.0`，均值 **14.5 ms**；wall 均值 69.5 ms
  （其中 ≈50 ms 是宿主 6.8 MB 像素 IPC 打包，真机 N-API 无此段）。
- **418.2 → 14.5 ms（28.9×）**，满足 ≤60 ms。
- `memory_report.total_bytes`：close+open `0/0/0`；set_params `592,572,612 ×3`（不 trim）。

## 6 真机待补

`fast=1` 命中率、真机 `spk_close` 不出现、`mem: base` 三次不下降、真机 render engine ms、
ARW 全尺寸/driver（v0.47.5 遗留）。模拟器无 Vulkan，渲染类结论以真机为准。

---

```text
改动矩阵（旧 vs 新，sha256 前 16）
film      ada895444fd7a090 = ada895444fd7a090   ✅
paper     ac2f4c8d9f3ad83b = ac2f4c8d9f3ad83b   ✅
exposure  390dc10ecec78dc6 = 390dc10ecec78dc6   ✅
grain     7934222746001c0c = 7934222746001c0c   ✅
rotate90  4227cd652e1c0291 = 4227cd652e1c0291   ✅
crop50    8ccb56ec932a380f = 8ccb56ec932a380f   ✅
border    ab8f667e7e6fec45 = ab8f667e7e6fec45   ✅
耗时  旧 engine 418.2 ms / wall 636.4 ms  →  新 engine 14.5 ms / wall 69.5 ms（28.9×）
显存  close+open 0/0/0  →  set_params 592,572,612 ×3（不 trim）
包    HAP 25,044,288 B 97f3207e…  ·  APP 14,395,569 B e327a7bb…  ·  verify --submit PASS
```
