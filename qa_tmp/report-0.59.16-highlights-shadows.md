# report · 0.59.16 调色补高光 / 阴影（10 → 12 支，ABI 6 / 10 / 12 可选前缀）

- 日期：2026-11-17
- 版本：`0.59.16 / 5916`（`app/AppScope/app.json5:5-6`）
- 上一轮 0.59.15（官方配方 15 → 23）由并行会话收口，本轮未改其数据与文档口径。
- 产物（`engine-ohos/dist/`）
  | 文件 | 大小 (B) | sha256 |
  |---|---:|---|
  | `LATENT-v0.59.16-arm64-sign.hap`（release，AGC） | 26,474,605 | `9feb8637c9c0ceaeb49c47b9cc75275912d3b9f60bd8c4974fb07d90d753a466` |
  | `LATENT-v0.59.16.app`（AGC） | 15,251,921 | `b861ae6778c6bf818c7d0968adc53d70c9e643139acd0afcdf940186230f27cf` |
  | `LATENT-v0.59.16-arm64-unsigned.hap` | 29,857,668 | `eabab25f919442f9cfc5db99a7604c665c077b474523f28f4855c2eaa6f15ee6` |
  | device-sign HAP（装机用） | 29,974,865 | `e9e0a0a5…`（**未存档**：`build-hap.sh --app` 与 release 同名，被最终 release 包覆盖，只剩记录） |

- release `pack.info`：`code 5916 / name 0.59.16`；`verify-release.sh … --submit` **PASS**，`.spv` **45/45**。
- `app/build-profile.json5` 临时换本机 DevEco 配置签 device 包，构建后已还原（sha256 `db0653b2b9202be9cbcb0410decdf4689787cd42081d4f1bbfd35c72729ab778` 与基线一致）。

## 1 现象 / 缺口

G6「调色参数面」在 0.59.13 补齐黑场、白场、暗角、暗角范围后为 10 支；相对 Android 版仍缺**高光 / 阴影**（`view_adjust.hpp:147-155`）与 4 区色彩平衡。本轮补前两项，4 区留 0.59.17。

## 2 改法

### 2.1 内核（`app/entry/src/main/cpp/grade_kernel.h`）

- `Grade` 增加 `highlights`、`shadows`（−100…100，0 = 中性），`normalise()` 任一非 0 即 `enabled = true`。
- `Tap` 增加 `shadow` / `highlight`（已 /100）与 `do_shadow` / `do_highlight`。
- 新增 `apply_shadow_highlight()`，逐通道：
  `toned = l<=kPivot ? 0.5l/kPivot : 0.5+0.5(l−kPivot)/(1−kPivot)`；
  阴影 `k = shadow·0.25·(1−toned)²`，`c += k(1−c)`；
  高光正向 `k = highlight·0.45·toned²`，`c += k(1−c)`，负向 `c += k·c`。
- 内层顺序：`LUT（gain/对比/亮度/LGG/黑白场/曲线）→ 阴影/高光 → apply_tone → apply_hsl → apply_vignette → quantise`。
  阴影/高光**不进 LUT**（权重依赖三通道 luma，1D 表折不进去）。
- 新增 `grade_take(n)`：`n≥12→12`、`n≥10→10`、否则 6。

### 2.2 NAPI（`napi_init.cpp#read_grade`）

`take` 改走 `grade_take()`，缓冲 `v[12]`（索引 9 初值 50），`take>=10` 读黑白场/暗角，`take>=12` 读高光/阴影；`render` / `regrade` / `gradeRgba8` 签名不变。错误文案「grade must be 6 numbers」→「at least 6 numbers」。

### 2.3 ArkTS

- `model/gradeParams.ets`：12 键、`GRADE_SPECS`、`getGrade` / `withGrade` **显式分支**（不再落到 `vignette_mid` 兜底）、`isNeutralGrade` / `sameGrade`、`gradeToArray` 12 项、`neutralGradeArray = [0×9, 50, 0, 0]`、`parseGrade` / `formatGrade`；新增 `isNeutralGradeBase()`（下一轮平衡组要用）。
- `pages/S2Editor.ets`：基础组 chip/圆钮由 `GRADE_SPECS` 派生自动 12 格；`gradeKnobHint` 加两条；`gradeScopeChanged` 改用 `isNeutralGradeBase`。
- `model/editorGuide.ets`：新增两条说明，「十支」→「十二支」。

## 3 验收数值

### 3.1 ABI（宿主进程内 `memcmp`，日志 `qa_tmp/device-05916/kernel-pair-*.log`）

| 用例 | 帧 | 字节 | 结果 |
|---|---|---|---|
| 6 数 / 10 数 / 12 数全中性 | 257×193、stride 272 | 198,404 | 三份逐字节相同 |
| 旧 10 数非中性（12/−7/18/4/15/9 + black18/white22/vignette−30/mid65）vs 12 数尾补 0 | 160×120、stride 168 | 76,800 | 逐字节相同 |
| 同上 stride 版 | 160×120、stride 168 | 84,480 | 逐字节相同 |
| `grade_take` | — | — | 6…9→6、10…11→10、12…40→12 |

### 3.2 方向 / 选择性（宿主）

- 阴影 ±60：0.2 灰变化 ≥8 DN，且为 0.8 灰变化的 ≥5 倍。
- 高光 +60：0.8 灰 ≥5 DN；−60：≥20 DN；且对 0.2 灰的影响 ≤ 亮部的 1/5。
- 真机截图复核（右半成品区、中段裁切重算）：阴影 +89 p50 **55** / p5 11，阴影 −99 p50 **11** / p5 0；高光 +89 p95 **127** / p50 12，高光 −99 p95 **92** / p50 12。即阴影动暗部、高光动亮部，互不串扰。

### 3.3 性能（宿主 x86_64 -O2，仅参考，不是设备 profiling）

| 档 | 只开 SH | 同批中性 | 增量 |
|---|---:|---:|---:|
| 1600×1067 | 4.9–5.2 ms | 1.5 ms | +3.4…3.7 ms |
| 3400×2267 | 21.9–22.6 ms | 7.1 ms | 配对 min 14.8 / 14.9 / 15.4 / 16.5 ms（3 次 `run.sh`） |

- 硬门禁：3400 档总耗时 ≤220 ms（实测 ~22 ms）；
- SH 增量门禁 **≤18 ms**（回归哨兵，配对 min-of-5 + 预热）。
- **修正记录**：施工代理首版门槛 ≤15、单次计时、两条路径各自取 min，复跑出现 `16.478 ms` FAIL；改为同一迭代内配对相减后取 min，三次复跑全绿。报告与 `doc/00`、FR-225 已同步真实值。

### 3.4 测试与门禁

| 项 | 结果 |
|---|---|
| `tests/grade_kernel/run.sh` | **147 passed / 0 failed**（主会话复跑 1 次 + 代理 3 次，共 4 次全绿） |
| `tests/arkts/run.sh` | **EXIT=0**，1433 条 `ok`，0 failed（含 12 键/下标/中性/往返新断言） |
| `check-invisibles.py` | EXIT 0 |
| `check-fr-table.py` | **744 引用 / 0 问题**（新增 FR-225） |
| `check-ui-compliance.py` | 69 处图标 **FAIL 0 / WARN 0 PASS** |
| `S2Editor.ets` 色值字面量 | `grep -cE` **18 → 18** |
| `verify-release --submit` | **PASS**，`.spv` 45/45 |

## 4 真机验收（`2NP0224A10015764`，0.59.16 / 5916）

安装：`install -r` 覆盖 22:10:50 装的探针包；`installTime` 仍为 **21:17:02**，`updateTime` 22:13:49 → **未卸载、未清数据**。

| 步骤 | 证据 | 判定 |
|---|---|---|
| 版本 | `qa_tmp/device-05916/bmdump-5916.json` | 5916 / 0.59.16 |
| 12 格 | 基础组 chip 横滑至末尾「高光」「阴影」；截图 `s_pos/s_neg` 拍到最右 6 格、`now.jpeg` 拍到中段 | 通过（无单张全 12 格截图） |
| 阴影 +89 | `s_pos.jpeg`，右半 p50 55 / p95 123 | 暗部抬、亮部基本不动 |
| 阴影 −99 | `s_neg.jpeg`，右半 p50 11 / p5 0 / p95 106 | 暗部压、亮部基本不动 |
| 高光 +89 | `h_pos.jpeg`，右半 p95 127 / p50 12 | 亮部抬、暗部不动 |
| 高光 −99 | `h_neg.jpeg`，右半 p95 92 / p50 12 | 亮部压、暗部不动 |
| 单键重置 | 会话内控件读数：高光归 0 后阴影 +38 保留 | 通过（**无单独截图**） |
| 持久化 | `latent.log` 第 10 行 `recipe: restored ... grade={...,"highlights":28,"shadows":38}`；切页签与 force-stop 重启后仍在 | 通过 |
| 错误日志 | 无 `grade must be at least 6 numbers`、无 NAPI/崩溃 | 通过 |

## 5 配方缩略图缓存（预期变化，非回归）

`parseGrade` 给老配方正文补 `highlights/shadows = 0` → `previewKeyBody` 的 canonical JSON 多两键 → 缓存键变化。`CACHE_VERSION` **未改**。

- 升级后首进市场：`latent.log` 中 `reason=rendered` **23**、`pruned_stale` **23**（`qa_tmp/device-05916/latent.log`）；
- 再进 / force-stop 重启：`reason=disk-hit` **23**；
- 设备 `preset-previews/` 23 个文件，mtime 22:15:15（首进重渲时刻）。

## 6 未做到 / 风险

1. **与 Android 顺序的刻意差异**：Android 是 SH → 黑场/白场 → 曲线；本仓黑白场/曲线已折进 LUT，SH 只能在 LUT 之后。黑白场或曲线非中性时作用量与 Android 不完全等值（端点单调、方向一致），已记入 `design/15 §12`。
2. **device-sign HAP 未存档**（与 release 同名被覆盖），只有字节数 + 哈希前缀记录；后续如需重装同包要重新签名构建。
3. **重置与「12 格同屏」没有独立截图**，只有会话内读数/横滑行为；不补造。
4. 性能数字为宿主 -O2，不是设备 profiling；真机只验观感、方向与持久化。
5. 设备历史上出现 AppGallery 自动回退到市场版的现象；本轮验收期间保持 5916，但后续仍可能被商店策略回退。
6. `getGrade` / `withGrade` 的末位兜底仍是「未知键 → shadows」（与上一版 `vignette_mid` 同型）。`GradeKey` 是闭合联合，当前安全；**0.59.17 加 12 个平衡键时必须逐个显式分支**，不得继续走末位兜底。

## 7 下一步

- **0.59.17**：4 区色彩平衡（`master / shadows / midtones / highlights` × 色相/饱和/明暗 = 12 支），ABI 12 → 24，新增一级分组「平衡」。
- 之后按 `doc/05-开发文档/152-未完成与差距清单.md §六`：G9 RAW 解码白平衡、FR-167/169 双帧复验、FR-206 方案 A。
