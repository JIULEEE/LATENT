# report-v0470 · LATENT v0.47.0「胶片 · 无」与引擎旁路

日期：2026-11-08
基线：v0.46.3（4603）→ 本版 v0.47.0（4700）
结论：**代码与门禁全绿；UI 模拟器已验；引擎旁路运行时数值因模拟器无 Vulkan / host C++ 工具链损坏未能实测，已在 §5 列明阻塞与真机复核项。**

---

## 1. 需求与方案（A → B）

- 用户 m16178 更正：「只是没有一键的胶片效果，其他的都要能操作边框什么的都要可以用」。
- 最终方案 B：新增伪胶片「无」，引擎加布尔参数 `io.film_bypass`；为真时只跳过**负片成像链**
  （光谱 upsample、胶片曲线、颗粒、光晕、晕影、染料耦合），保留印相、相纸、边框、日期背印、
  几何、调色与全部导出格式。
- 不新增 film profile（避开 `build-hap.sh:137 raw_profiles==34` 等号断言），不新增 shader/kernel。

## 2. 改动清单

### 2.1 引擎

| 文件 | 改动 |
|---|---|
| `engine-ohos/upstream/engine/src/core/params.hpp:445` | `bool film_bypass = false;` |
| `engine-ohos/upstream/engine/src/core/params.cpp:216` | `{"film_bypass","io.film_bypass",B,SHOOT,false,0,0,false}` |
| `engine-ohos/upstream/engine/src/core/params.cpp:307` | `bool_slot` 绑定 |
| `engine-ohos/upstream/engine/tests/parity_schema.py:335` | `NATIVE_ONLY` 同步 |
| `engine-ohos/upstream/engine/src/pipeline/pipeline.cpp:2153` | 跳过 `node_upsample`（保留线性 RGB） |
| `.../pipeline.cpp:2184` | `film_boost` 直通 |
| `.../pipeline.cpp:2212` | 保留 `lens_blur`，跳过 `halation` |
| `.../pipeline.cpp:2226-2240` | 旁路：`D = -log10(E)`（`affine s=-1,t=0`）替代胶片曲线 |
| `.../pipeline.cpp:2245` | `film_couplers` 直通 |
| `.../pipeline.cpp:2259` | `film_grain` 直通 |

关键点：`print_spectral` 仍收到 CMY 密度，印相/相纸/overscan 无需改动。
`film_overscan` 始终执行，边框与日期背印天然保留。

### 2.2 App

- `model/materials.ets`：`FilmKind` 加 `'none'`；`NONE_FILM_ID='none'`；`MVP_FILMS` 首位
  `NONE_FILM`；`isNoFilm()`、`balanceLabel`、`isCompatible`（none 恒真）、`defaultPaperFor`。
- `model/marketData.ets` + `design/10-材料市场-数据.json`：28 胶片，首条「无」。
- `rawfile/spk/covers/film_none.png`：320×400 中性灰底 + 居中「无」+ `NO FILM`；
  `gen-material-covers.py#draw_none_card()` 生成，`--check` PASS。
- `viewmodels/EditorVM.ets`：默认 `selectedFilmId=NONE_FILM_ID`；`noFilm`；`engineFilmId()`
  把 none 映射为真实 profile；`params()`/`syncParams` 下发 `film_bypass`；`defaultShoot` none；
  `bootMock(job, session)` 恢复 `recipe`（修复旧项目在 mock 下误显示「无」）。
- `pages/S1Home.ets`：三个导入入口默认 `NONE_FILM_ID`；市场「常用」标记改「无」。
- `pages/S2Editor.ets`：`orderedFilms()` 把「无」提到首位；`filmPreviewSrc` 对 none 用
  `vm.sourceThumbPath`；`refreshFilmPreview` 跳过 none；`shootCatLocked` 置灰颗粒/光晕 +
  toast「需要选择胶片」；`@Monitor('vm.selectedFilmId')` 在切「无」时把停留的锁定类别退回曝光；
  HSL 标题行 20→26vp 修复段控裁切。
- `services/filmPreviewService.ets`、`marketPreviewService.ets`：none→真实 profile + bypass。
- `services/sampleMatrixService.ets`：none cell `detail='不适用（无胶片）'`；
  `SampleMatrixPage.runGroup` 跳过 none。
- `model/editorGuide.ets`：新增「无（不使用胶片）」条目。
- `model/cardStrings.ets`：`noFilm` 字段（避免与既有 `none` 重复标识符）。
- `build-hap.sh`：`RES_BASE 88→89`；`resourceService.EXPECTED_FILES 132→133`。
- `app/AppScope/app.json5`：`versionCode 4700` / `versionName 0.47.0`。

## 3. 验收（实测）

| 项 | 结果 |
|---|---|
| 已有项目保持原胶片 | 设备 recipe `filmId=kodak_portra_400`；重开编辑器选中 Portra 400（`qa_tmp/v0470/s6.jpeg`） |
| 切「无」 | 点「无」卡片后选中态切换，卡片预览复用源图缩略（`s10.jpeg`） |
| 前期置灰 | 颗粒/光晕透明度 0.35；点颗粒 toast「需要选择胶片」，不进入类别（`s12.jpeg`、`s13.jpeg`） |
| 边框仍可用 | 「无」下边框页列「无边框 + 10 款片门」，无边框选中（`s20.jpeg`） |
| HSL 段控 | 色/饱/明各 **105×91 px = 31.1×27.0 vp**（≥26vp），与滑杆无交叠（`l6.json`、`s17.jpeg`） |
| 参数编入产物 | HAP 内 `libs/arm64-v8a/liblatent.so` 含 `io.film_bypass`（grep 命中 1 次） |
| 门禁 | `run.sh` 83 passed / 0 failed；`check-ui-compliance.py` 44 图标 FAIL 0 / WARN 0；`check-market-data.py` PASS；`check-invisibles.py` 0；`check-fr-table.py` 176 refs 0 issues；`verify-release --submit` PASS |

### 未实测（阻塞）

1. **模拟器无 Vulkan**：`/vendor/lib64`、`/system/lib64` 均无 `libvulkan*`，App 只能 mock，
   引擎不参与。因此 `set_params` 日志、film vs none 均值差、切回恢复、PSNR 等运行时数值无法在
   本机取得。
2. **Host C++ 工具链损坏**：`C:/msys64/mingw64/bin/g++.exe -c` 对任意文件静默退出 1 且不产出
   `.obj`（连 `#include <vector>` 的 3 行文件也失败），无法重建 `spk_render_fixture` 做 CPU 对比。
3. **新项目默认「无」的 UI dump 未取得**：模拟器图库/文件选择器打开即返回（无照片可选），
   无法走完「新建项目」流程。静态证据：`EditorVM.ets:447` 初始值 `NONE_FILM_ID`，
   `S1Home.ets:518/659/895` 导入入口均用 `NONE_FILM_ID`。已有项目恢复路径已实测。

## 4. 产物

| 文件 | 字节 | sha256 |
|---|---:|---|
| `engine-ohos/dist/LATENT-v0.47.0-arm64-sign.hap` | 25,024,548 | `75a35d19f9df36065f4369be8d8ed4ed11a7fab571c4e70ab1488f6bc79bd767` |
| `engine-ohos/dist/LATENT-v0.47.0.app` | 14,385,402 | `aa09c6dfcce54860d3b6f05c6cc2d4bf3029e76764adf7159d6bd3c733f746a6` |

- `app/AppScope/app.json5` = **4700 / 0.47.0**（单一写入者）。
- HAP 内 `.spv` 44（期望 44）；arm64 `liblatent.so` 1,237,320 B（解包后）。

## 5. 文档

- 新增 `doc/05-开发文档/120-v0.47-胶片无与引擎旁路.md`（语义表、为什么 B、管线位置、置灰规则、
  验收数值、已知限制）。
- `doc/00-项目总览与路线图.md` 顶部新增 v0.47.0 版本行。
- `doc/05-开发文档/45-FR实现对照表.md` 追加 FR-154~FR-159。
- `design/10-材料市场与编辑器材料配置.md` 追加 v0.47 差异说明。
- `doc/05-开发文档/11-真机测试清单.md` 追加 §15.39（8 条）。

## 6. 已知限制

- 引擎不能加载 `film_stock='none'`，App 必须映射到真实 profile + `film_bypass`。
- 「无」下边框比例来自 overscan 参数，不是胶片 profile。
- 16bit 源在「无」下仍走 16bit 管线；JPEG 导出仍 8bit，16bit TIFF/DI 不降级。
- 颗粒/光晕/晕影在「无」下无参数可调；切回胶片后参数保留。

---

## 最后 14 行摘要

1. 方案 B 落地：`io.film_bypass` 只跳过负片成像链，印相/相纸/边框/背印/几何/调色/导出全保留。
2. 引擎参数已注册：`params.hpp:445`、`params.cpp:216,307`、`parity_schema.py:335`；HAP 内 `.so` grep 到 `io.film_bypass`。
3. 管线：跳过 upsample/boost/halation/胶片曲线/dir_couplers/grain；`D=-log10(E)` 进印相；overscan 不动。
4. 材料层：「无」id=`none`，28 胶片首位，`film_none.png` 320×400 灰卡，市场 JSON 同步 PASS。
5. 默认值：`EditorVM.selectedFilmId=NONE_FILM_ID`；S1Home 三入口默认 none；已有项目 recipe 恢复原胶片。
6. 已有项目实测：recipe portra400 → 重开仍选中 Portra 400（s6.jpeg）。
7. 切「无」实测：卡片选中切换、预览复用源图缩略（s10.jpeg）。
8. 前期置灰实测：颗粒/光晕 0.35 透明，点击 toast「需要选择胶片」且不进入（s12/s13）。
9. 边框实测：选「无」后仍列 10 款片门，「无边框」可选（s20.jpeg）。
10. HSL 修复实测：色/饱/明各 105×91px = 31.1×27.0vp，与滑杆无交叠（l6.json/s17）。
11. 门禁：run.sh 83/0；UI 44 图标 FAIL 0/WARN 0；market PASS；invisibles 0；FR 176 refs 0；verify-release PASS。
12. 阻塞：模拟器无 Vulkan，引擎运行时数值（set_params/bypass 日志、均值差、PSNR）未实测。
13. 阻塞：host g++ `-c` 静默失败，无法重建 CPU 对比工具；新项目 UI dump 因选择器无照片未取得。
14. 产物：arm64 HAP 25,024,548 B / sha256 75a35d19…；.app 14,385,402 B / sha256 aa09c6df…；app.json5 4700/0.47.0。
