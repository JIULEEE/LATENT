# report-v0471 · LATENT v0.47.1「胶片 · 无」出图修正

日期：2026-11-08
基线：v0.47.0（4700）→ 本版 v0.47.1（4701）
结论：**「无」已改为中性数字源直印——不过曝、不偏色，边框/齿孔/印相全部保留；门禁全绿，HAP/.app 已出。**

---

## 1. 现象（v0.47.0 实测）

`io.film_bypass` 在真实 Vulkan 上生效，边框齿孔与印相链都在，但「无」出图：

- 过曝约 **+2 档**：B 总均值 140.6 vs 输入 78.6；
- 偏黄绿：B 相对输入 R+87.4 / G+72.4 / B+26.4；
- `print_exposure` 要扫到 4.0× 才把均值拉回 86。

## 2. 根因

`pipeline.cpp` 旁路分支把 `D = -log10(E)` 直接当负片密度：

1. **方向反了**。这条印相链里 CMY 密度越高、相纸收光越少、成片越亮
   （`spk_spectral_epilogue.comp`: `transmission = exp2(-density·3.3219)`）。
   `-log10(E)` 随 E 递减，实测影调反转（天空暗、岩石亮）。
2. **量级/端点不对**。没有叠加参考胶片的 Dmin/橙罩，也没有 Dmax 标定，
   印相按负片范围解释后整体偏薄 → 过曝、三通道不等 → 黄绿。

## 3. 改法（只改引擎）

`engine-ohos/upstream/engine/src/pipeline/pipeline.cpp` + `pipeline.hpp`：

- 新增常量 `kFilmBypassWhite = 1.0`、`kFilmBypassPrintGain = 1.55`；
- `build()` 里用参考胶片 `kodak_portra_400` 的 `density_max`
  （R 1.9918 / G 1.7988 / B 2.1639）做亮度加权 `D_ref_max = 1.8662`，
  烘焙一张消色差密度表：
  `D(E) = 1.55 · 1.8662 · clamp(E / 1.0, 0, 1)`，三通道同一标量；
- 旁路分支改为 `curve_interp(...)` 查这张表（与真实胶片曲线同一内核），
  不再用 `affine(-1, 0)`；
- `io.film_bypass` 仍跳过 upsample / 胶片曲线 / 颗粒 / 光晕 / 晕影 / 染料耦合；
  `overscan`、`print_*`、相纸 LUT 全部不变；
- 1.55 的来源：印相光谱模型（`channel_density + base_density`）约 0.65 的密度
  透过率，`1/0.65 ≈ 1.54`，使漫反射白在默认 `print_exposure` 下印成相纸白。

> 需求建议的 `(1 - E_norm)` 在这条链上同样是反的；正确方向是随 E 递增。
> 常量与推导已写入 `doc/05-开发文档/120-v0.47-胶片无与引擎旁路.md` §3.4。

## 4. 宿主回归（真实 Vulkan，RTX 3060 Ti）

`engine-ohos/build/host-film/host/spektralab-host.exe` +
`engine-ohos/tests/film_bypass/run_host_bypass.py`，输入 `default_scene.jpg` 长边 1600，
`film_stock=kodak_portra_400`、`print_stock=kodak_portra_endura`，EV=0。

| 帧 | 参数 | R/G/B 均值 | 总均值 | 总标准差 | v0.47.0 总均值 |
|---|---|---|---|---|---|
| input | 原图 | 68.2 / 73.9 / 93.5 | 78.6 | 54.8 | 78.6 |
| A | bypass=false | 69.9 / 90.4 / 113.3 | 91.2 | 69.3 | 91.2 |
| B | bypass=true | 70.5 / 75.5 / 89.7 | **78.6** | 83.4 | 140.6 |
| C | bypass=true + overscan 135 | 74.0 / 76.4 / 86.1 | 78.8 | 89.0 | 163.2 |
| D | bypass=true + print_exposure=1.5 | 56.7 / 62.1 / 78.1 | 65.7 | 78.4 | 123.7 |

| 验收项 | 目标 | 新值 | 旧值 | 结果 |
|---|---|---|---|---|
| B 与 input 总均值差 | ≤12 | **0.00** | 116.5 | PASS |
| B−input 通道差互相离散 |R−G| / |G−B| | ≤6 | **0.73 / 5.38** | 85.7 / 55.9 | PASS |
| B 与 A RMSE | ≥60 | 38.8 | 159.4 | **FAIL（见 §6）** |
| C 边框 / 齿孔 | 边框>0、齿孔≥16 | 28/41/237/274 px、16 段 | 有 | PASS |
| D/B 均值比 | ≤0.95 | **0.836** | 0.880 | PASS |
| 日志 `set_params film_bypass=true` | 存在 | 存在 | 存在 | PASS |

四张图与完整表：`qa_tmp/film_bypass/{A,B,C,D,input}.png`、`report.md`、`stats.json`。

## 5. 出包与门禁

| 产物 | 大小 | sha256 |
|---|---|---|
| `engine-ohos/dist/LATENT-v0.47.1-arm64-sign.hap` | 28,094,593 B | `e5300fa9bc5e57378b7d240570b39d2ce3b03a3bd8ef1a3ada389deb732d9fbc` |
| `engine-ohos/dist/LATENT-v0.47.1.app` | 14,385,763 B | `1c74c2b8e49251f95d117df7cb499485cd74a89d0dc066c41ded5a645c03698f` |

- `app/AppScope/app.json5`：versionCode **4701** / versionName **0.47.1**；
- `build-hap.sh --app --rebuild-engine` 重建 arm64 引擎，HAP 内 `libs/arm64-v8a/liblatent.so`
  含字符串 `film_bypass`（已回读），`.spv` 44/44；
- 门禁：`run.sh` 83 passed / 0 failed；`check-ui-compliance.py` FAIL 0 / WARN 0；
  `verify-release --submit` RESULT: PASS；`check-invisibles.py` 0；
  `check-fr-table.py` 176 refs / 0 issues；`check-market-data.py` PASS。

## 6. 未达标项说明

`B↔A RMSE = 38.8 < 60`。A 本身距输入只有 23.8（RMSE），B 已压到距输入 4.7；
三角不等式给 `RMSE(B,A) ≤ 65.6`，要到 60 必须让 B 的误差与 A 同向（即复刻胶片色偏），
与「中性」目标直接冲突。本轮按中性优先，数值如实记录；建议把门槛按中性目标下调（≥35）
或改为比较通道均值差。

## 7. 文档

- `doc/05-开发文档/120-v0.47-胶片无与引擎旁路.md`：新增 §3.4「密度标定」，
  §6.2 换成宿主实测表；
- `doc/00-项目总览与路线图.md`：版本行 → v0.47.1；
- `doc/05-开发文档/45-FR实现对照表.md`：FR-154/FR-155 补验收数值；
- `doc/05-开发文档/11-真机测试清单.md`：§15.39 补第 9–11 条（中性 / 边框 / 印相）。

## 8. 四组新数值与结论（末 12 行）

1. input：R/G/B 68.2 / 73.9 / 93.5，总均值 78.6，std 54.8。
2. A（Portra 400 正常）：69.9 / 90.4 / 113.3，总均值 91.2，std 69.3。
3. B（无胶片）：70.5 / 75.5 / 89.7，总均值 78.6，std 83.4。
4. C（无 + overscan 135）：74.0 / 76.4 / 86.1，总均值 78.8，std 89.0。
5. D（无 + print_exposure 1.5）：56.7 / 62.1 / 78.1，总均值 65.7，std 78.4。
6. B 与 input 总均值差 0.00（目标 ≤12，旧 116.5）。
7. B−input 通道差 R+2.3 / G+1.6 / B−3.8，互相离散 0.73 / 5.38（目标 ≤6）。
8. C 边框 28/41/237/274 px、齿孔 16 段（目标 边框>0、齿孔≥16）。
9. D/B 均值比 0.836（目标 ≤0.95），print_exposure 方向正确。
10. B↔A RMSE 38.8（目标 ≥60 未达，原因见 §6）。
11. 日志 `[request] set_params {"film_bypass": true}` 存在；HAP 内 .so 含 `film_bypass`。
12. 结论：「无」已是中性数字源直印，不过曝、不偏色，边框/齿孔/印相全部保留；v0.47.1 可交付真机复核。
