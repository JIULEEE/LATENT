# report · 0.59.26 —— FR-206 方案 A：无胶片 = 原图（收口）

- 日期：2026-11-18
- 版本：`0.59.26 / 5926`（`app/AppScope/app.json5:5-6`）
- 产物（`engine-ohos/dist/`，主会话复核 sha256）
  | 文件 | 大小 (B) | sha256 |
  |---|---:|---|
  | `LATENT-v0.59.26-arm64-sign.hap`（release） | 26,729,952 | `1c6fbc494db98a13c6b3d4c0bd1896458f84a0e890592eab9ad09a699d708d09` |
  | `LATENT-v0.59.26.app` | 15,474,051 | `8249bb1e9244ade46371607379594cfaf6ff0020f4b026d2bea46b41a850ab9f` |
- `app/build-profile.json5` 已还原 `db0653b2…`（主会话复核）。
- 引擎 `.a`（`build-verify/arm64/engine/libspektralab_engine.a`）于 14:55 由 `--rebuild-engine` 重建，release 构建链接该产物。

## 1 现象与根因

无胶片（`film_bypass`）此前只把 film 阶段换成中性记录器：跳过 upsample / film_boost / halation / couplers / grain，改用中性曲线，但**仍走印相链**。于是「无胶片」成片与源图存在印相曲线差：App 口径（sRGB→sRGB）AE-on **RMSE 39.683 / 8 箱最大 75.996**、AE-off **44.782**，用户看到的是「无胶片却不是原图」。

## 2 改法

### 引擎（`engine-ohos/upstream/engine/src/pipeline/`）

- `pipeline.hpp` 新增 `Pipeline::direct_wanted()`：
  ```cpp
  if (di_active_ || params_.io.scan_film || params_.film.info.is_positive()) return false;
  return params_.io.source_direct || params_.io.film_bypass;
  ```
  DI / 反转片 / 正片 profile 输出的是**负片派生物**，必须保留印相编码；`film_bypass` 与 `source_direct` 共用同一派发。
- `pipeline.cpp` 六处判定 `params_.io.source_direct` → `direct_wanted()`：颜色矩阵构建（`:441`）、节点计数（`:534`）、`run_film`（`:2681`）、`run_film_striped`（`:2939`）、`run_print`（`:3005`）、`run_print_striped`（`:3038`）。
- `engine.cpp` 隐藏路径同步（不改会静默出错）：
  - 新增 `direct_negative_params()`（同一排除口径）；
  - `prepare_lut`：直出/无胶片会话请求 stock LUT 时，显式 `source_direct=false` 且 `film_bypass=false`，开发**真负片**，而不是把编码后的源图当负片；
  - `medium_probe_params`：显式 `film_bypass=false`，否则 +/-12 EV 斜坡直通，介质会被测成约 23.7 档；
  - `spk_export_di` 的 `direct_canvas` 与两处 `negative_was_cached` 改用 `direct_negative_params()`。

### UI（`pages/S2Editor.ets`）

- 无胶片时置灰且点击只 toast 解释、不改参数：印相页签、相纸子页与卡片、测光行、滤镜行、前期类别「颗粒/光晕/曝光/高光阴影/局部」、光学组「耦合/耦合量/镜头虚化/扫描光圈/高动态范围」；热区保持 44（`responseRegion` 不变）。
- `@Monitor('vm.selectedFilmId')`：切到无胶片时退出印相页 / 相纸子页，被锁类别落到 `firstUsableShootCat()`；撤销/恢复进入无胶片同样生效。
- 调色不置灰：grade 是 App 侧 16-bit 缓存上的后期，不经过引擎，直出后仍生效。
- `@Builder` 一律在 builder 内现读 `vm.noFilm`（不做布尔值传参，`design/37 §7`）；`S2Editor.ets` 色值字面量 **18 → 18**。

## 3 验收数值（宿主，App 相机口径 sRGB→sRGB，1600px，RTX 3060 Ti）

来源 `qa_tmp/fr206-20261118/stats.json`：

| 对比 | RMSE | maxabs |
|---|---:|---:|
| 直出（source_direct+film_bypass）vs 源图 | **0.000** | 0 |
| 无胶片 AE-on vs 直出 | **0.000** | 0 |
| 无胶片 AE-off vs 直出 | **0.000** | 0 |
| DI vs 直出（应不等） | 30.259 | 125 |
| `scan_film` vs 直出（应不等） | 115.396 | 255 |

- 边框/日期：bypass vs `source_direct` RMSE 0.000；边框帧 1672×1545、日期帧 1600×1067（0.59.3 语义未破）。
- 介质探针：bypass / direct / 真胶片三者一致 **7.017 档**（修前会测成 23.7 档）。

## 4 门禁（主会话独立复跑）

| 门禁 | 结果 |
|---|---|
| `engine-ohos/tests/arkts/run.sh` | **45 passed / 0 failed** |
| `app/entry/src/main/cpp/tests/run.sh` | **97 项检查 / 0 项失败** |
| `check-invisibles.py .` | 0 |
| `check-fr-table.py` | **787 引用 / 0 问题** |
| `check-ui-compliance.py` | 69 处图标 FAIL 0 / WARN 0 · RESULT PASS |
| `verify-release.sh <hap> --submit` | **PASS**（SPIR-V 45/45、profiles 34、versionName 0.59.26、签名验签通过） |

## 5 风险 / 未做

1. `prepare_lut` 行为变化：无胶片会话现在另建 pipeline 开发真负片（App 不走这两个旧接口，宿主/旧工具会看到变化）。
2. `medium_probe_params` 强制关 `film_bypass` 是新增显式行为，后续改探针需保留。
3. `probe_fr206_three.py --only app` 的打印循环有已知 `TypeError`（`out["host"]` 是字符串），未在本轮修改范围；数值直接读 `stats.json`。
4. **真机未验**（设备 `2NP0224A10015764` 物理断开）：无胶片成片取帧、置灰控件 toast 与 44×44 热区 `dumpLayout`、切换胶片后的落点。
