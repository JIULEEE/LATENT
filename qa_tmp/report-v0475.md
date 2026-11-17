# report-v0475 · 诊断页补全 + RAW 尺寸核查

> 版本：0.47.5 / 4705（2026-11-08） · 根：`D:/12423/Documents/project/SpektraLab-oh`
> 约束遵守：未改引擎渲染语义；未碰 `pages/S2Editor.ets`；`app/AppScope/app.json5` 由本轮单一写入。

---

## 1 用户现象 → 根因

| 现象 | 根因 |
|---|---|
| `stages` 只有会话建立 + 渲染 | `render` 回包无 `timings`；引擎逐节点耗时只在 `SPEKTRAFILM_NODE_TIMINGS` 日志里 |
| `kernel=未提供` | 诊断页只在 `engineInit` 时读 caps（`session_cache` 当时必为 0），渲染后未重读 |
| `status=未提供` | 成功回包无 `status`；`striped/strip_rows` 在 `spk_progress`，N-API 未取；`first_frame` 引擎无此字段 |
| `memory total=0.0 MB` | `refresh()` 在 `closeSession` 之后执行，引擎池已归还 → `spk_memory_report.total_bytes=0` |
| `driver=未提供` | caps `backend` 只有 `gpu`（device_name），无 `driverVersion/driverInfo`，也未暴露 device 句柄 |
| 探针 FAIL 只能截图 | `probeStep()` 只写内存数组，未写 `latent.log` |
| **ARW `1616×1080`** | **诊断页 `analyse()` 无条件 `prepareImage()`（Image Kit 内嵌预览）。ARW 预览就是 1616×1080。** `prepareRaw`/`isLibRawName`/`rawGuard` 与 S1Home 导入链路均正确；`raw_source.cpp#finish()` 只走 `unpack→dcraw_process→dcraw_make_mem_image`，不读 thumbnail，half_size 只在 `raw_pixels > max_pixels` 时启用 |

---

## 2 改动清单

### N-API `app/entry/src/main/cpp/napi_init.cpp`
- `SessionSlot` 加 `open_convert_ms/open_ms`（openSession 已有计时，存快照）。
- `RenderSession` 成功回包加 `status:0`、`timings{convert_ms,open_ms,engine_ms,render_wall_ms,materialise_ms,grade_ms,total_ms}`、`progress`（`spk_progress` 原文，含 `strips`）。
  - `materialise_ms = write_rgba8 墙钟 − grade_ms`。
- 新增 `engineCapabilities()`：渲染后重读 `spk_capabilities`。

### 类型/服务
- `app/entry/src/main/cpp/types/liblatent/Index.d.ts`：`engineCapabilities` 声明 + 默认导出成员。
- `app/entry/src/main/ets/model/types.ets`：`RenderTimings/RenderProgress/RenderStripRun/RenderStripSpan`，`RenderReport.timings?/progress?`。
- `app/entry/src/main/ets/services/engineService.ets`：`engineCapabilities()`。

### 诊断页 `app/entry/src/main/ets/pages/DiagnosticsPage.ets`
- `stages`：`convert · open · render · materialise · grade · total`（来自 `timings`）。
- `kernel`：渲染后 `engineCapabilities()` + `capsSection('session_cache')`，显示启用状态、hits/misses、setup_cam16、setup_tc_luts。
- `status`：`ok/fail · status=0 · reprint=0 · striped=yes/no（N 段） · strip_rows=N · first_frame=未上报（引擎无此字段）`。
- 内存：渲染回包 `total_bytes>0` 立即保存，`refresh()` 不覆盖（`memCaptured`）；为 0 显示「未上报（原因）」。
- driver：显示不可获取的具体原因（无字段、无 device 句柄），不伪造。
- **RAW/TIFF 分流**：`extensionOf` + `isLibRawName` → `stageTiff → prepareRaw/prepareTiff`；`rawW/rawH=0`，不再采信 Image Kit 预览；`imgDecode` 记录实际链路并写入 `latent.log`。
- 探针：`probeStep()` 每步写 `probe: stage N PASS/FAIL <name> · <detail>`；结束写 `probe: summary X/14 PASS`。

### 测试/文档/版本
- `engine-ohos/tests/arkts/rawGuard.test.mjs`：新增 `RW图片.arw` 小写、`ArW` 混合大小写、中文名 `isRawName` 命中 3 条。
- `doc/05-开发文档/124-v0.47.5-诊断补全与RAW尺寸.md`（新建）。
- `doc/00-项目总览与路线图.md` v0.47.5 版本行；`doc/05-开发文档/11-真机测试清单.md` §15.43；`45-FR实现对照表.md` FR-162。
- `app/AppScope/app.json5`：4705 / 0.47.5。

---

## 3 验收

### 3.1 门禁
| 门禁 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | **全绿**：rawGuard all passed、83 passed/0 failed（gradeParams）、52 passed（geometryParams）等 |
| `check-ui-compliance.py` | `检查 44 处图标 · FAIL 0 · WARN 0 · RESULT: PASS` |
| `check-invisibles.py .` | 0 个不可见字符 |
| `check-fr-table.py` | 176 个引用，0 问题 |
| `verify-release.sh <hap> --submit` | **RESULT: PASS**（SPIR-V 44 / profiles 34 / 字体 5 / version 0.47.5 / 4705 / 签名验签通过） |

### 3.2 产物
| 文件 | 字节 | sha256 |
|---|---|---|
| `engine-ohos/dist/LATENT-v0.47.5-arm64-sign.hap` | 25,040,740 | `160a94bb2802acdb072a14994f2e5d3c3f0f6a9422469da8e0d67218e85cd711` |
| `engine-ohos/dist/LATENT-v0.47.5.app` | 14,393,226 | `b58b26d4896ccc27de4c8811057fb2cb6a2ae7f9936b514c601eef3136f03d4d` |

### 3.3 诊断页预期输出（模拟器/真机跑一次后回填实际值）
- `stages=convert X ms · open X ms · render X ms · materialise X ms · grade X ms · total X ms`
- `kernel=setup 缓存 未启用 · hits=0 misses=0 · setup_cam16=0 setup_tc_luts=0（本次渲染后快照）`
- `status=ok · status=0 · reprint=0 · striped=no · strip_rows=— · first_frame=未上报（引擎无此字段）`
- `memory: total=<非 0> MB` 或 `未上报（原因）`
- `driver=引擎未上报（caps.backend 无 driverVersion/driverInfo…）`
- `latent.log`：14 行 `probe: stage N …` + 1 行 `probe: summary …`

### 3.4 ARW
| 项 | 修前 | 修后 |
|---|---|---|
| 路径 | `prepareImage`（Image Kit 预览） | `stageTiff → prepareRaw`（LibRaw） |
| 尺寸 | 1616×1080 | 以 native 解码为准（相机原生分辨率；本地无 ARW 样张，真机回填） |
| 日志 | — | `diag: decode ext=.arw path=LibRaw（ARW → prepareRaw） size=WxH downscaled=…` |

> 说明：本代理未连到设备（`hdc` 不在 PATH），诊断页截图与真机 ARW 实际尺寸标「待真机」；门禁与产物均已实跑。

---

## 4 末 10 行验收数字

```
run.sh            : rawGuard all passed / 83 passed 0 failed / 52 passed 0 failed
check-ui-compliance: FAIL 0 · WARN 0 · 44 icons · PASS
check-invisibles  : 0
check-fr-table    : 176 refs · 0 issues
verify-release    : PASS · versionName 0.47.5 · versionCode 4705 · SPIR-V 44
HAP bytes         : 25040740
HAP sha256        : 160a94bb2802acdb072a14994f2e5d3c3f0f6a9422469da8e0d67218e85cd711
APP bytes         : 14393226
APP sha256        : b58b26d4896ccc27de4c8811057fb2cb6a2ae7f9936b514c601eef3136f03d4d
ARW size          : 修前 1616×1080（Image Kit 预览）→ 修后 LibRaw 原生分辨率（真机回填）
```
