# 胶片「无」选项 · 可行性调研（只读，未改代码、未构建）

版本基线：当前工作树（v0.46.x，`S2Editor.ets` 正被另一代理持有）。
调研范围：`engine-ohos/upstream/engine/src`、`app/entry/src/main/ets`、`engine-ohos/scripts`、`engine-ohos/tests`。

---

## 0 一句话结论

引擎**没有任何**「无胶片 / 恒等」通道：`film_stock=""` 会被 `valid_stock_name` 直接判死
（`profile.cpp:192`），管线本身是 RGB→光谱→密度(CMY)→相纸→光谱→XYZ→RGB，
中间不存在可用的恒等点（`pipeline.cpp:2166-2218`、`pipeline.cpp:2252-2320`）。
因此**推荐方案 A：App 侧旁路引擎**（显示与导出都走已有的「未过引擎」路径 + 已有 `gradeRgba8` 核），
不需要新增 profile、不需要改引擎、不需要 `--rebuild-engine`。

---

## 1 引擎侧：支持「无胶片」吗？—— 不支持

### 1.1 `film_stock` 允许空串吗

| 证据 | 内容 |
|---|---|
| `engine-ohos/upstream/engine/src/core/params.cpp:41` | `{"film_stock", "film.info.stock", S, SHOOT, false, 0, 0, false}` — 纯字符串，**无枚举校验**（对比 `camera_filter` 在 `params.cpp:438-443` 明确写了 `'' for none`） |
| `params.cpp:671` | `if (!load_profile(resources_dir, film_stock, out.film, error)) return false;` |
| `core/profile.cpp:192-193` | `valid_stock_name`: `if (stock.empty() \|\| stock.size() > 96) { error = "bad stock name"; return false; }` |
| `core/profile.cpp:239-241` | `read_json(resources_dir + "/profiles/" + stock + ".json")` → 失败信息 `"no profile '" + stock + "' (...)"` |
| `pipeline/engine.cpp:890-895` | `if (delta.has("film_stock")) film = delta.at("film_stock").as_string(); ... if (!init_params(...)) { g_error = error; return nullptr; }` |

**结论**：空串不会「走默认」，而是 `spk_open` 返回 `nullptr` + `g_error = "bad stock name"`。
UI 上表现为开会话失败（`EditorVM` 抛 `open: bad stock name`）。所以「无」**不能**用空串表达。

### 1.2 SHOOT 层「胶片」到底做了哪几步

`pipeline.cpp:2322-2331` 的 stage 表：

```
kFilmStages[]  = film_scale_and_expose(Pointwise) -> film_boost(Whole) -> film_overscan(Whole)
               -> film_blurs(Neighbourhood) -> film_log_and_curves(Pointwise)
               -> film_couplers(Neighbourhood) -> film_grain(Neighbourhood)
kPrintStages[] = print_spectral -> print_glare -> print_linear -> print_scan_finish -> print_output
```

| 步骤 | 位置 | 干什么 |
|---|---|---|
| 前缀 | `pipeline.cpp:2092-2130` `film_prefix` | input_cast → decode_input(CCTF 反解) → geometry → auto_exposure；记 `pixel_size_um_` |
| 光谱上采样 | `pipeline.cpp:2172` `node_upsample` | RGB→(tc,b)，`spk_lut2d_cubic` 查 Hanatos 光谱重建表（**这一步之后就不是 RGB 了**） |
| 曝光 | `pipeline.cpp:2173` `node_exposure` | 线性增益 2^EV |
| 光晕/镜头模糊 | `pipeline.cpp:2204-2206` | lens_blur + halation 两个混合 |
| 负片曲线 | `pipeline.cpp:2214-2217` `node_expose_log` → `node_film_curves` | `log10` 后按 profile 的 `density_curves` 插值出 **CMY 密度** |
| 染料层/耦合 | `film_couplers` | DIR 耦合扩散，需要 `cmy` + `log_e_film` 两个中间量 |
| 颗粒 | `film_grain` | 需要 `density_curves_layers`（`pipeline.cpp:257-261` 缺了直接报错） |
| 相纸/印相 | `pipeline.cpp:2252` 起 | `if (!params_.io.scan_film) { enlarger_spectral; print_exposure; print_curves; }` → `scan_spectral` → `xyz_to_rgb` → `gamut_compress` → `cctf` |

**「什么都不做」现实吗？** 不现实，两条路都堵死：

* **跳过 stage**：`film_couplers` 要 `log_e_film`、`print_spectral` 要 CMY 密度，跳过 `film_log_and_curves`
  就是喂线性 RGB 给光谱印相 —— 需要新写一条支路，不是加个 `if`。
* **恒等参数**：光谱往返（`upsample` 的 LUT2D + `scan_spectral` 的通道积分）本身是通道耦合且非线性的，
  没有一组 `density_curves` / `log_sensitivity` 能让 `RGB_in == RGB_out`。
* 另外 `print_output` 里的 `baked_.output_matrix` 是 `matrix_RGB_to_RGB(output, output)`（近似单位阵，
  `pipeline.cpp:2050` `node_cctf`），**只做传递函数、不做色彩空间转换**；唯一的 RGB→输出空间转换在
  `node_xyz_to_rgb`（`print_linear`）。所以「在 `film_prefix` 之后旁路」也拿不到正确的输出空间。

### 1.3 有没有现成的恒等 / bypass 开关

**没有全链路 bypass。** 只有分项开关（都在 `params.cpp`，都是 SHOOT/PRINT 层）：

`halation_active`(:49) `grain_active`(:52) `grain_sublayers_active`(:53) `dir_couplers_active`(:54)
`contrast_mask_active` `glare_active` `scene_latitude_active`，
以及两个**结构性旁路**：

* `scan_film`（`params.cpp:83`，PRINT 层）—— 直接扫负片，跳过整个印相段；
* `digital_intermediate`（`params.cpp:145`，PRINT 层）—— `pipeline.cpp:290`
  `di_active_ = digital_intermediate && !scan_film && !film.info.is_positive()`，
  打开后 `print_linear` / `print_scan_finish` / `print_output` 三个节点全部 `out = in;` 早退
  （`pipeline.cpp:2274 / 2284 / 2301`）。

两者都**仍然跑完整的胶片层**（负片曲线 + 颗粒 + 耦合），所以都不是「无胶片」。
`params.hpp:486-487` 的 `DebugParams{ deactivate_spatial_effects }` 是调试用、不上 wire。

---

## 2 有没有可当「无」用的档案 —— 没有

* `engine-ohos/upstream/engine/resources/profiles/` 共 28 个 json（27 胶片 + 1 相纸 `kodak_portra_endura`），
  没有 identity / linear / bypass 类。
* 新增一支「恒等胶片」也做不出来：`profile.cpp:62-135` 要求 `wavelengths` 恰好 81 个（380–780nm @5nm）、
  `log_sensitivity` 81×3、`channel_density` 81×3、`base_density` 81、`log_exposure`、`density_curves`(K,3)，
  开了 `grain_sublayers_active` 还必须有 `density_curves_layers`(K,3,3)。
  这些是**实测光谱**，不是能编的常量；而且就算编一支，**相纸段仍会套上相纸曲线**，输出不可能等于原图。
* `app/entry/src/main/ets/model/materials.ets` 的 27 支里**没有**语义上等于「无」的：
  `FilmStock`（materials.ets:21-34）的 `kind` 只有 `color-negative / color-reversal / bw-negative / cine / print-film`，
  `strength` 只有 `measured / derived / alias`；`paperProcessFor()`（:345）把一切都归到 B&W 或 RA-4。
  `DEFAULT_FILM_ID = 'kodak_portra_400'`（:272）就是默认胶片。
* 全仓 grep `film_none` / `no_film` / `无胶片` 无命中（只有 `doc/05-开发文档/19-M7-overscan实施计划.md` 里一处无关用法）。

---

## 3 相纸/印相是否跟着「无」：三种语义的成本与风险

### A：完全旁路引擎（**推荐**）
编辑器直接显示源图（几何 + 调色照用），导出直接写源图（几何 + 调色照用），不开引擎会话。

* 现成地基（这是 A 可行的关键）：
  * `EditorVM.buildGeoSource()` `EditorVM.ets:3936-3990` 已经实现了「源图 → 限长边 1600 → 裁 → 90° 转 → 镜像」，
    顺序与引擎 `node_geometry` 一致（先裁后转再镜像），产出 `geoSourcePixmap`；
  * `getGeoSourcePixelMap()` `EditorVM.ets:927`，`S2Editor.ets:421/441-443/565-592` 已经在用它做对比窗；
  * `gradeRgba8(buffer,w,h,grade,lgg,curves,hsl)` `services/engineService.ets:367-377` 是**独立 napi 核**，
    不依赖会话，8bit RGBA 就地改；
  * 导出侧 `ExportSource.pixelMap`（`EditorVM.ets:3024`，mock 分支就是纯 PixelMap）已经是「不过引擎」的入口。
* 成本：显示 0 引擎工作（切「无」**比现在快**，没有 2.3 s 重建）；导出需要一条 full-res 路径。
* 风险：
  1. **16bit TIFF/RAW 源**：`PreparedImage.rgba` 只是预览（`imageService.ets:51-52` "rgba 只是 UI 预览"），
     真源在 native 线性 float 缓冲里。走 A 就退化成 8bit → 与「原图」承诺不符。需二选一：
     出 8bit 并明示，或补一个 native「identity render」napi（+2 人日）。
  2. **边框/片门/日期（`node_overscan`）是胶片链的一部分**（`film_overscan` stage），A 下必须整体隐藏。
  3. 印相页 / 前期页 / 颗粒 / 光晕 / 宽容度 / DI 导出 / 相纸 LUT 在 A 下全部无意义，需要按状态禁用并给一句解释。

### B：恒等胶片档案（**否决**）
* 需要新增 1 支「胶片」profile（还可能需要一支「恒等相纸」，因为印相段照样套相纸曲线），
  而这类文件是 81 波长实测光谱，编不出来；即使编出来，光谱往返也不可能恒等（见 §1.2）。
* 硬门禁会被打断三处：
  * `engine-ohos/scripts/build-hap.sh:137` `[[ "$raw_profiles" == "34" ]] || die ...` —— **等号断言**，多一个 profile 直接构建失败；
  * `engine-ohos/scripts/check-covers.py:44-77` 要求 materials.ets 里每个 film id 同时有 `film_<id>.png` 与 `profiles/<id>.json`；
  * `engine-ohos/tests/arkts/paramsContract.test.mjs` / `parity_schema.py:49-80`（新 wire 字段要进 `NATIVE_ONLY`）。
* 结论：成本最高、结果最不对。

### C：只跳过胶片层、保留印相（**否决**）
语义是「空白负片印在相纸上」——但引擎里印相段吃的是 CMY 密度（`print_spectral`），
没有胶片就没有密度，需要凭空合成一条 RGB→CMY 的假负片；这是新造一条物理错误链路，
且视觉结果（相纸白 + 相纸曲线）与原图差得远，用户不会认。风险最高、收益为零。

### A2（备选，值得主会话决策）：引擎侧加一个结构性旁路
在 `film_overscan` 之后（边框已画好）切到「跳过 log/curves/couplers/grain + 整个 print 链」，
再走 `gamut_compress` + 一个真正的 RGB(输入空间)→RGB(输出空间) 矩阵（可复用
`spk_output_transform` `engine.cpp:1389` 的 `matrix_RGB_to_RGB(src,dst,"CAT02")`）+ `cctf`。
* 好处：**边框/片门/日期能保住**，导出仍走引擎（16bit 深度不丢），`scan_film`/DI 的早退写法可直接照抄。
* 代价：新 wire 字段（`io.film_bypass`）+ stage 表分支 + 新矩阵 bake + 条纹/band 交互 + 金标回归，
  预估 **6–8 人日引擎**（还要 `--rebuild-engine`），App 侧再 3 人日。风险显著高于 A。

---

## 4 选「无」时对既有功能的影响（以方案 A 为准）

| 功能 | 位置 | 选「无」后 |
|---|---|---|
| 开会话 / 重建 2.3 s | `EditorVM.boot()` `:1417`、`rebuildShoot()` | **不建会话**。`params()` `:3715` 根本不发 `film_stock`。`sessionSignature()` `:3577` 需要加 `none` 分支（否则 A→无→A 会误判「同签名」而跳过重建） |
| 前期页（颗粒/光晕/耦合/宽容度） | `shootParams.ets:387-409`、S2Editor 前期面板 | 全部无意义 → 隐藏；`shoot` 保持 `shootDefaultsFor` 的结果不写引擎 |
| 印相页（曝光/M-Y/预闪/对比掩模/眩光/扫描模糊） | `PRINT_SPECS`、`PrintSlider` | 全部无意义 → 隐藏；`committedPrint` 不参与 |
| 边框 / 片门 / 日期 | `node_overscan`（`film_overscan` stage） | **不可用**（引擎特性）→ 隐藏并提示 |
| 调色三页（六杆 / LGG / 曲线 / HSL） | `regradeLive()` `:2229`、`gradeRgba8` | **可用**：走 `gradeRgba8` 就地算，不进引擎 |
| 几何（裁切/旋转/镜像） | `buildGeoSource()` `:3936` | **可用**：PixelMap 操作，已与 `node_geometry` 同序 |
| 卡片预览（`filmPreviewService`） | `:318-352` `ensureSession` 每支胶片重开会话 | 需跳过 `none`；「无」的卡片直接用源图缩略图 |
| 样张矩阵（`sampleMatrixService`） | `buildFilmCells()` `:139`、`filmOf/isBwFilm/defaultPaperForFilmId` `:211-235` | 「无」格子不能进引擎 → 单独走 App 路径，或整列排除 |
| 首页胶片条 | `S1Home.ets:1394 ForEach(openFilms())`、`:1409 DEFAULT_FILM_ID` | 「无」必须出现在列表且可默认选中 |
| 胶片抽屉 | `FilmSheet.ets:52-63 cards()`、`:88-92` 封面 `film_<id>.png`、`markOf()` `:65`、序号 `filmOrdinal` | 「无」放第一张；需要一张封面；序号显示要特殊处理（27 → 28？或「无」不占号） |
| 配方保存/恢复 | `EditorVM:1234` 写 `filmId`、`applyRecipe()` `:1155-1166` | **兼容风险**：`applyRecipe` 里 `findFilm(recipe.filmId)===null` 时**静默保留旧胶片** → 旧版本 App 打开含 `"none"` 的配方会默默渲染 Portra 400。需要版本位或缺失时的显式提示 |
| 撤销/历史 | `pushHistory({layer:'shoot'\|'print'\|'grade'})` | 无会话时 `shoot`/`print` 层历史条目应不再产生；`grade` 层仍是即时重算 |
| 导出 JPEG | `exportJpeg()` `:2967`、`exportService.exportFileName(filmId)` `:180` | 走 `ExportSource.pixelMap`（full-res 源图 + 几何 + grade），文件名会带 `_none_`；EXIF 的胶片字段需改写或留空 |
| 导出 TIFF / DI | `exportDI()` `:3132` → `exportDiTiff(token, filmId)` | 需要会话 → **不可用**（DI 的定义就是「负片→数字中间片」） |
| 导出 3D LUT | `exportLUT()` `:3200` → `spk_print_lut_table` | 不可用 |
| `isCompatible()` 闸门 | `materials.ets:352` `paper.process === paperProcessFor(film)` | 「无」没有工艺：`paperProcessFor` 需要新分支（返回 `'none'`），`switchFilm` 的 `'黑白负片请配黑白相纸'` 闸门（`EditorVM.ets:1712-1723`）必须放行，`defaultPaperFor` 也不能把「无」配成 Multigrade |

---

## 5 推荐方案

**A（App 侧旁路）+ 明确的产品裁剪**，理由：

1. 引擎侧做不到，且改引擎（A2）要 6–8 人日 + `--rebuild-engine` + 金标回归，收益只是「保住边框」；
2. A 需要的基础设施**已经在仓里**：`buildGeoSource()`（几何）、`gradeRgba8()`（调色）、`ExportSource.pixelMap`（导出）；
3. A 的语义最诚实：调色/几何仍生效，其余（胶片/相纸/颗粒/光晕/边框）就是「不做」，与用户说的「把原始照片当结果」一致；
4. A 不需要新增 profile → **不触碰 `build-hap.sh:137` 的 `== 34` 断言**，不触碰 `--rebuild-engine`，风险面最小。

若产品要求「选无也要能加边框/日期」，则改用 **A2**，并把工期改成 9–11 人日、含一次引擎重打包与金标回归。

### 需要改/新增的文件（10 个）

| # | 文件 | 改动 |
|---|---|---|
| 1 | `app/entry/src/main/ets/model/materials.ets` | 新增 `NONE_FILM`（id `'none'`，`kind:'none'`），`paperProcessFor`/`isCompatible`/`defaultPaperFor` 加 `none` 分支；`ALL_FILMS` 保持 27（避免污染矩阵/预览循环），另加 `SELECTABLE_FILMS = [NONE_FILM].concat(MVP_FILMS)` |
| 2 | `app/entry/src/main/ets/components/sheets/FilmSheet.ets` | 首卡「无」，`cards()` 用 `SELECTABLE_FILMS`，`markOf`/序号/封面兜底 |
| 3 | `app/entry/src/main/ets/viewmodels/EditorVM.ets` | `noFilm` 状态机：`boot`/`switchFilm`/`applySnapshot`/`sessionSignature`/`syncParams`/`renderLive`/`regradeLive`/`publishFrame`/`exportJpeg`/`applyRecipe`/`pushHistory` |
| 4 | `app/entry/src/main/ets/pages/S2Editor.ets` | 无胶片时隐藏 前期/印相/边框 入口与抽屉，画布显示 `geoSource + grade` 帧（另一代理正持有该文件，需串行） |
| 5 | `app/entry/src/main/ets/services/exportService.ets` | `filmId='none'` 的文件名/EXIF 处理；确认 `ExportSource.pixelMap` 分支在真机（非 mock）下可用 |
| 6 | `app/entry/src/main/ets/services/filmPreviewService.ets` | `mode==='film'` 时跳过 `none`，卡片直接用源图缩略 |
| 7 | `app/entry/src/main/ets/services/sampleMatrixService.ets` | `buildFilmCells` 对 `none` 走 App 路径或排除 |
| 8 | `engine-ohos/scripts/check-covers.py` | 给 `none` 开豁免（否则「materials 里的 film 必须有 profiles/<id>.json」这条会挂） |
| 9 | `app/entry/src/main/resources/rawfile/spk/covers/film_none.png` | **新增**封面（约 1 张） |
| 10 | `doc/05-开发文档/45-FR实现对照表.md` + `doc/00-项目总览与路线图.md` + `design/` | FR 与版本行、视觉差异说明 |

### 预估

| 块 | 人日 |
|---|---|
| 1–2 数据与抽屉 | 1.5 |
| 3 状态机（含撤销/配方/签名） | 3 |
| 4 UI 裁剪与画布 | 1.5 |
| 5 导出（8bit 源图路径） | 1.5 |
| 6–7 卡片/矩阵 | 1 |
| 8–10 门禁与文档 | 0.5 |
| **合计（8bit）** | **9** |
| 追加：16bit TIFF/RAW 的 identity napi | +2 |
| 追加：若选 A2（保边框） | +6~8 引擎 +1 重打包回归 |

---

## 6 验收锚点（怎么证明「无」真的等于原图）

1. **逐字节**：几何中性 + 调色中性时，`publishFrame` 的 RGBA 与 `prepared.rgba` 的 `sha256` **完全相等**
   （路径就是同一份字节：`prepared.rgba` → PixelMap → `readPixelsToBufferSync`，无重采样）。
   报告里贴两个 sha256 与 `cmp` 结果。
2. **调色可逆**：`无 + 调色全中性` 与 `无 + 六杆全部 0` 两帧 `sha256` 相等；把 `print_exposure` 推到 ±2 再回来，画面与锚点 1 仍逐字节相等（证明印相参数确实没进管线）。
3. **几何**：`无 + 90°` 的成片尺寸 = 源图宽高互换；与 `buildGeoSource` 同一输入的结果
   逐字节相等（两者同序：先裁后转再镜像）。
4. **导出**：导出 JPEG 解码后与源图比 `PSNR >= 45 dB`（JPEG 有损，不能要求逐字节）；
   若开 PNG/TIFF 路径则要求 `max|Δ| = 0`。
5. **没有引擎**：日志里选「无」后**不得**出现 `openSession` / `set_params` / `render` 行；
   `hilog -T` 抓 30 s 应只有 `film=none mode: engine skipped` 一条；`memoryReport().total_bytes` 保持 0。
6. **响应时间**：切「无」→ 出帧 ≤ 300 ms（对比现在 2314 ms 重建），贴 `LogService` 的 `elapsed_ms`。
7. **门禁全绿**：`tests/arkts/run.sh`、`verify-release.sh --submit`、`check-invisibles.py`、`check-fr-table.py`、
   `check-ui-compliance.py`（新增卡片必须有 ≥8vp 图标容器 / ≥44vp 热区 / ≥4.5:1 对比度）。
8. **兼容**：旧配方（无 `filmId` 或旧胶片 id）恢复行为不变；新配方（`filmId:'none'`）在旧版本里
   必须**显式提示**而不是静默换 Portra 400（`applyRecipe` `:1155` 现在的静默分支要改）。

---

## 7 摘要（12 行）

1. 推荐方案：**A —— App 侧完全旁路引擎**（显示走 `buildGeoSource`+`gradeRgba8`，导出走 `ExportSource.pixelMap`）。
2. 引擎侧结论：**不支持「无胶片」**。空串不是「走默认」而是失败：`profile.cpp:192-193` `valid_stock_name` 拒绝空串，
   `params.cpp:671` → `engine.cpp:890-895` `spk_open` 返回 `nullptr`。
3. 管线里不存在恒等点：`pipeline.cpp:2166-2218` 是 RGB→光谱→CMY 密度→相纸→XYZ→RGB；
   `node_cctf`（`pipeline.cpp:2050`）的矩阵是 `matrix_RGB_to_RGB(output,output)` 近似单位阵，只做传递函数。
4. 唯一结构性旁路是 `scan_film`（`params.cpp:83`）与 `digital_intermediate`（`params.cpp:145` / `pipeline.cpp:290`），
   两者都仍跑完整胶片层，都不能当「无」。
5. 没有现成恒等档案：`resources/profiles/` 28 个全是实测光谱；`materials.ets` 27 支无「无」语义。
6. 否决 B（恒等 profile）：编不出 81 波长光谱，且 `build-hap.sh:137` 的 `raw_profiles == 34` 等号断言会直接 die。
7. 否决 C（只跳胶片留相纸）：印相段要 CMY 密度，得凭空合成假负片，语义与视觉都不成立。
8. 备选 A2（引擎加 `io.film_bypass`）能保住边框/日期，但要 +6~8 人日引擎 + `--rebuild-engine` + 金标回归。
9. 需要新增的文件：**`app/entry/src/main/resources/rawfile/spk/covers/film_none.png`**（1 张封面）+ `qa_tmp/report-film-none.md`。
   需改 9 个既有文件（materials / FilmSheet / EditorVM / S2Editor / exportService / filmPreviewService /
   sampleMatrixService / check-covers.py / 两份 doc）。
10. 最大风险：**16bit TIFF/RAW 源走 A 只能出 8bit 预览**（`imageService.ets:51-52`），与「原图」承诺不符；
    次风险：边框/印相/前期整体消失（产品回退），以及旧版本读 `filmId:'none'` 配方时 `applyRecipe` `:1155` 静默换 Portra 400。
11. 验收锚点：几何+调色中性时成片与 `prepared.rgba` **sha256 完全相等**；日志无 `openSession/set_params/render`；
    切「无」出帧 ≤300 ms；导出 JPEG 与源图 PSNR ≥45 dB；五项门禁全绿。
12. 工作量：**9 人日**（8bit），+2 人日补 16bit identity napi，+6~8 人日若选 A2 保边框。
