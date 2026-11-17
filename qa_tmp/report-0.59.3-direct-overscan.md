# v0.59.3 直出内渲染边框与日期背印 · 收口报告

> 版本 **5903 / 0.59.3**（2026-11-16）· 规格 `doc/05-开发文档/165-v0.59.3-直出内渲染边框.md` · FR-213 · 前期分析 `qa_tmp/report-fr206-analysis.md`

## 1 现象

FR-206 的可感知主体：无胶片时打开边框 / 日期背印会退出直出，画面主体被换成印相链色调。宿主实测主体 RMSE ≈40.5、最大分箱 ±67 DN；日期本身只影响自身 302×65 区域。

## 2 改法（方案 A）

- 引擎 `run_source_direct`：`node_geometry` 后按 `film_prefix` 同口径赋 `pixel_size_um_`；`overscan_wanted() || date_imprint.active` 时先 `node_overscan`（在 `matmul3` 之前）；边框开时追加 `node_overscan_light`（alpha 合成，只替换齿孔与片基）。
- `build()` 直出 node_count 计入 overscan / overscan_light。
- App `sourceDirect.ets` 删除 `frameBordersOff` 门控；契约改为「原图 + 用户选定的边框/背印」。

方案 B（印相链 1D 标定）已证不可行：全场景最优 1D RMSE 8.3–13.3，高彩度（sat>32）28.7。

## 3 验收

### 3.1 回归（全部 maxabs 0）

| 路径 | 结果 |
|---|---|
| 无边框 direct vs 0.59.0 基线 | 0 |
| 无胶片 AE 开 / AE 关 / 真实胶片 vs `baseline_pre_ae/` | 0 / 0 / 0 |

### 3.2 直出 + 边框

- 画布 1672×1545，gate box [28,237,1632,1310]（1604×1073），`mm_per_px=0.02265625`。
- 主体区：通道均值差 **+0.398 / +0.159 / −0.191 DN**、中位绝对差 0.24–0.32、p99 **3.914**、RMSE **0.955**；>1 DN 10.31%、>2 DN 3.63%。
- 旋转对照（seed 49，0.0037°）：RMSE 1.022 → 差异来自套准重采样 + 8bit 量化。
- 边框：齿孔中位 255 / 均值 ≈251.9（白）；边码位置一致、direct 更白；片基 direct 中位 [42,17,9] vs print [15,15,18]（偏暖偏亮）。

### 3.3 直出 + 日期

- 掩膜 bbox 与印相链完全一致；掩膜外最大 2 DN（70 px 抗锯齿边缘），>1 掩膜下最大 1。
- 消字 direct 均值 [202.3,60.2,7.5] vs print [158.5,102.0,32.8]。

### 3.4 门禁

| 项 | 结果 |
|---|---|
| `run.sh` | **1303 ok / 0 failed / exit 0** |
| `check-ui-compliance.py` | 69 处 / FAIL 0 / PASS |
| `check-invisibles.py .` | 0 |
| `check-fr-table.py` | 249 引用 / 0 问题 |
| `build-hap.sh --app --no-sign --rebuild-engine` | BUILD SUCCESSFUL / ArkTS ERROR 0 / `.spv` 45/45 |

## 4 发布包

| 项 | 数值 |
|---|---|
| HAP `LATENT-v0.59.3-arm64-sign.hap` | **26,135,563 B** · sha256 `0b32842fb9704c957086260eac30cecb27572f21b1e057eceb873944962a286a` |
| `.app` `LATENT-v0.59.3.app` | **14,941,740 B** · sha256 `cbe6ac2b53a958bd1e40c7f7192144437cfb6db1a9d5ae9a04266fbcb6bba470` |
| 未签 HAP | 29,498,819 B · sha256 `01b9102d…` |
| 版本回读 | `versionCode 5903 / 0.59.3`（5902 → 5903 递增） |
| HAP 内 SPIR-V | 45 个，与 build-verify 一致；`spk_math_probe.spv` `4aec9766…3fec388` |
| `verify-release --submit` | **RESULT: PASS** |

## 5 裁定与遗留

1. 接受套准重采样（色调等价，均值 <0.5 DN）；不采用「整数贴回」。
2. 边框片基偏暖偏亮于印相链版本（跳过显影/印相），作为胶片物理基底接受，真机复验。
3. 直出进度 stage 文案仍为 `scanning.cctf`（百分比/done 正确），文案遗留另修。
4. DNG/DI 导出仍强制 `source_direct=false`，边框场景下与画布色调不同——负片中间文件的既有语义。
5. 真机未验（宿主结论），解冻后补边框/日期截图。

## 6 fc 只读复核

**结论：可发。** 六点核对：

1. **调用条件充要**：`overscan_wanted()` 即 `film_render.overscan.active`；date-only 走 `date_only` 身份布局（不建画布），所以 `overscan_wanted() || date.active` 不多不少。顺带修掉旧隐患：0.59.0 的 pitch 在函数尾部才写，date-only 布局会拿上一轮 `pixel_size_um_`。
2. **pitch 口径**：`node_geometry` 恒等判断之前无条件写 `source_long_edge_`（裁前长边），与 `film_prefix:2224` 逐项对齐；`> 0 ? : 35.0` 兜底不可达（schema 4..200），且关 overscan 时直出不消费 pitch。
3. **输入域一致**：film_bypass 下正常链到 overscan 前只剩 `node_exposure`，而直出要求曝光补偿 0 ⇒ 增益恒 1；其余节点均被跳过。**唯一遗留（非阻断）**：`pipeline.cpp:2634-2637` 注释把「input is linear RGB」写成普遍成立——host harness 成立，App 侧 `input_cctf_decoding=false` + sRGB→sRGB 时帧是已编码 sRGB、`source_direct_transform_=false`，片基在编码域合成。这正是 p99 3.9 DN 的已知取舍，登记下轮改注释。
4. **进度**：node_count 与 Timer 逐项对应；`node_overscan` 的 Timer 在 date-only 早退之后、与计数同条件；`run_print` 直出早退再 `begin_progress()` 但 `done` 仍 true，pct 恒 100%，无回落。
5. **DNG/DI**：导出用 `source_direct=false` 的新 pipeline 跑 `run_film`，`node_geometry` 自算 pitch、`node_overscan` 按同一 `overscan.active` 生成画布 → 负片即画布尺寸，与「非直出 + 边框」导出 DI 完全同构；`negative_for` 在直出会话不被调用，不存在拿直出帧当负片。
6. **测试**：`sourceDirect.test.mjs:290-318` 钉住 `gate < pitch < node_overscan < node_overscan_light < matmul3` 与调用条件；`:320-329` 钉住 node_count 两行。

遗留（下轮）：第 3 条的注释措辞。
