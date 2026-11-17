# v0.17.0 文档回填摘要（M5 / FR-15）— 只改 doc/ 与 design/

1. 新建 `doc/05-开发文档/74-M5-数字中间片导出.md`（270 行）：为什么做（DI ≠ JPEG 的四条差异）、三条导出路径表、
   `spk_di_encode` ↔ `src/shaders/nodes.metal:410-465` 逐行映射 + 两处刻意差异（`log(v)*0.4342944819032518`、`mod` vs `fmod`）、
   五处注册、`.cube` 直接导引擎烘焙表的理由（`host/output.cpp:683` 同格式，不跑 33³ 次渲染）、NAPI 契约与返回 JSON、
   TIFF 11 tag + 无 34675/34665 的理由 + hexdump、`.cube` 头与 CC BY-SA 4.0、1975 断言 / 8.643e-07、真机未验 6 项、债 5 条。
2. `45-FR实现对照表.md`：FR-15 ⬜ → 「✅ 代码完成（真机待验）· M5」，实现位置补 `exportService.ets#exportDiTiff`/`#exportCube`、
   `EditorVM.ets#exportDI`/`#exportLUT`、`engineService.ets#renderDigitalIntermediate`、`S2Editor.ets#runDIExport`，证据指 74 号 + `qa_tmp/report-v0170.md`；
   计数口径注补「43 / 131（v0.16.1 时为 42 / 130）」。表格仍 5 列（脚本 52 引用 0 问题）。
3. `42-离线回归与发货检查.md`：新增 §1.5 `engine-ohos/tests/di_encode_kernel/run.sh`（测什么/实测/为什么留着，同 §1 格式）；
   发货检查表下补计数口径行 spv **43**、`EXPECTED_FILES` **131**（注明 v0.16.1 时为 42/130）。
4. `doc/00-项目总览与路线图.md`：版本行 → v0.17.0、状态补「M1–M3、M5 已完成」、积压改 v0.15.0–v0.17.0；新增 v0.17.0 一行；
   交付包行更新（25,552,451 B / 43 spv / `.so` 1,184,320 B）；§7 文档地图加 74 号。
5. `design/11-v1.1-v2-规划.md`：M5 行 ⬜ → **✅ 已交付 v0.17.0**；表下补实测（1975 断言 / 最差 8.6e-07 / HAP 内 `.spv: 43`）+ 一处偏离记录（落盘器是 C++ `di_writer.h`）。

校验：
- `check-fr-table.py` → 检查 52 个引用，问题 0 个（EXIT=0）
- `check-invisibles.py .` → 没有不可见字符（EXIT=0）
- 旧数字核查：74/42/45/00/design-11 里仅存的 130、42 均带「v0.16.1 时」或「41→42」历史标注（其余 `42` 命中是文件编号与 FR-42）
- 未触碰 `app/`、`engine-ohos/` 下任何代码文件
