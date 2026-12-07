# v0.59.36 认知成本治理第六批验收报告（NAPI 拆分 & 4 预览服务底座抽离）

- **日期**：2026-11-26
- **目标**：消除原生 `napi_init.cpp`（2,479 行）单体耦合与 4 个预览服务（2,381 行）重复样板代码，保持全部 NAPI 导出契约、C++ 宿主机测试、缓存键语义与 FR 表 100% 兼容（全程未碰 `app/AppScope/app.json5`、`pages/S2Editor.ets`、`viewmodels/EditorVM.ets`）。

---

## 一、改法与改动清单

1. **拆分 `app/entry/src/main/cpp/napi_init.cpp`（2,479 → 78 行纯注册表 + 5 个职责编译单元）**：
   - `app/entry/src/main/cpp/napi_state.h`（193 行）+ `napi_state.cpp`（227 行）：共享状态槽 `SessionSlot`/`PreparedSlot`/`ActiveRender`/`LinearLease` 与 JSON/路径工具；`grade_kernel.h`/`dng_writer.h`/`di_writer.h` 保持头文件自包含性（宿主机测试 0 改动）。
   - `napi_engine.cpp`（127 行）：`EngineInit`/`EngineStatus`/`MemoryReport`/`EngineCapabilities`/`TrimPool`/`ExportLog`。
   - `napi_input.cpp`（443 行）：`ProbeImage`/`PrepareImage`/`ProbeRaw`/`PrepareRaw`/`InspectPrepared`/`ReleasePrepared`（仅此处包含 `raw_source.h`/`tiff16_reader.h`）。
   - `napi_session.cpp`（1,142 行）：`OpenSession`/`OpenSessionLinear`/`SetParams`/`RenderSession`/`Regrade`/`GradeRgba8`/`RenderProgress`/`CancelRender`/`TakeFrame`/`CloseSession`/`SolveSession`/`SceneLatitude` 及参数读取（仅此处包含 `grade_kernel.h`/`core/params.hpp`）。
   - `napi_export.cpp`（375 行）：`EncodeJpeg444`/`RenderDI`/`ExportDng`/`ExportCube`（仅此处包含 `di_writer.h`/`dng_writer.h`/`jpeg_writer.h`）。
   - `napi_init.cpp`（78 行）：纯粹模块注册入口；同步更新 `app/entry/src/main/cpp/CMakeLists.txt`（141 行）。
   - 同步更新 `engine-ohos/tests/arkts/` 中 9 个读取原生源码的断言测试，以及 `doc/05-开发文档/45-FR实现对照表.md` 中全部 `napi_init.cpp` 引用。

2. **抽离 4 个预览服务公共底座 `app/entry/src/main/ets/services/previewBase.ets`（399 行）**：
   - 统一收口 `shortHash`、`frameCropRatio`/`gateCropRatio`/`cropPreparedForPreview`、`writeJpegFromRgba`、`ensureEngineReady`、`closeSessionSafe`、`renderTokenToJpeg`/`renderPreviewSession` 与目录清理/错误格式化。
   - 4 个业务预览服务共精简 **554 行**（5 文件合计 **2,381 → 2,226 行，净减 155 行**）：
     - `presetPreviewService.ets`：766 → **597 行**（-169）
     - `filmPreviewService.ets`：583 → **448 行**（-135）
     - `marketPreviewService.ets`：504 → **369 行**（-135）
     - `sampleMatrixService.ets`：528 → **413 行**（-115）
   - 保留所有对外符号与缓存键（`v4` 等）；同步更新 `batchPresetFixes.test.mjs`、`leftover.test.mjs` 与 FR 表（FR-83/FR-86）。

---

## 二、验收数值

| 验收项 | 命令 | 结果 |
|---|---|---|
| ArkTS Node 单测全集 | `bash engine-ohos/tests/arkts/run.sh` | **全量 PASS（exit 0）**：`previewCacheKey` 14/14、`batchPresetFixes` 45/45、`gradeParams` 102/0、`auditFixes` 21/21、`leftover` 28/28、`sourceDirect` 45/45 等全部通过 |
| C++ 宿主机测试 | `app/.../cpp/tests/run.sh` + `grade_kernel` + `dng_writer` + `di_encode_kernel` + `jpeg444` + `tiff16_reader` | **全量 PASS（exit 0）**：128/0 + 167/0 + PASS + 2039/0 + 21/0 + 166/0 |
| 不可见字符门禁 | `python engine-ohos/scripts/check-invisibles.py .` | **PASS**（没有不可见字符） |
| FR 对照表门禁 | `python engine-ohos/scripts/check-fr-table.py` | **PASS**（检查 **804 个引用，问题 0 个**） |
| UI 合规门禁 | `python engine-ohos/scripts/check-ui-compliance.py` | **PASS**（扫描 141 个 `.ets`，检查 67 处图标 · FAIL 0 · WARN 0） |
| Release 正式包构建与提审校验 | `bash engine-ohos/scripts/build-app-release.sh` | **exit 0**；`hvigor BUILD SUCCESSFUL in 2 s 931 ms`；产出 `LATENT-v0.59.36-arm64-sign.hap`（26,681,671 B）+ `LATENT-v0.59.36.app`（15M，sha256 `4b067f2d`）；`verify-release --submit` **RESULT: PASS**（`.spv` 45/45） |
| `app.json5` / `build-profile.json5` | `git diff app/AppScope/app.json5 app/build-profile.json5` | **0 行改动** |

---

## 三、真机回归验收（HBN-AL00 · 2NP0224A10015764）

- **装包**：`engine-ohos/dist/LATENT-v0.59.36-b6-sign.hap`（30,178,512 B，sha256 `28c56f08`，`liblatent.so` 1,330,904 B）安装启动正常。
- **Market / `previewBase` 链路**：打开材料库与材料详情页，实景样张列表与详情预览正常渲染，无崩溃。
- **引擎诊断 14 阶段探针（`Maleoon 910`）**：**14/14 PASS**（覆盖 5 个拆分后的 `napi_*.cpp` 编译单元全接口）：
  - `stage 1`：资源部署 + 引擎 init · create `64ms` · warm `666ms`
  - `stage 2`：内置样张解码（`prepareImage`）· `1600×1067` · 8bit · sdr8
  - `stage 3`：像素预算缩放（`scalePrepared`）· `800×534`（目标 800 长边）
  - `stage 4`：开会话（`openSession`）· open `27.8ms`
  - `stage 5`：整帧渲染（`renderSession live`）· `800×534` · `239.2ms`
  - `stage 6`：重印（`renderSession` 第二次）· `120.8ms` · `cache=rendered`
  - `stage 7`：solve 曝光（`solveSession exposure`）· `0.1ms`
  - `stage 8`：solve 滤镜组（`solveSession filter_pack`）· `0.1ms`
  - `stage 9`：调色快路径（`regradeSession`）· `14.1ms` · `cache=hit`
  - `stage 10`：场景宽容度（`measureSceneLatitude`）· `lat_ms=66.0`
  - `stage 11`：数字中间片（`renderDigitalIntermediate`）· `800×534` · `2503.291015625KB`
  - `stage 12`：JPEG 4:4:4 编码（`encodeJpeg444Native`）· `225.8KB`
  - `stage 13`：内存审计（`memoryReport`）· `55.1MB`
  - `stage 14`：关会话（`closeSession`）· `ok`
- **`hilog` 日志核查**：无崩溃/JS 异常（`NO_CRASH_IN_HILOG`）；`LatentEngine` 实测 `render:live 74ms / 239ms / 121ms`、`regrade:live:hit 14ms`、`di:linear 224ms`。
