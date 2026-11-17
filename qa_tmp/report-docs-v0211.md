# v0.21.1 文档回填 — 摘要（文档子代理，2026-11-05）

1. **新建** `doc/05-开发文档/78-宿主date-only背印修复.md`（77 已占用，顺延 78）。§1 现象 + 带 `add_dll_directory` 的复现命令（`FAIL … 0 px at (0, 0)`）；§2 根因 `overscan_host.cpp:543` 的 `!L.valid`（`valid`=有片边≠能画，`px/canvas_w/canvas_h` 已填好，Apple `rasterise()` 不看它，判定为**既有 bug 非回归**）；§3 为何不能设 `L.valid = true`（`imprint_groups` 走 `gate_along/gate_across/gate_s0`，三者恒等布局全 0 → 排版退化，且顺带打开 `rebate`/`data_drawn`/`fmt` 三条裸帧不该成立的分支）；§4 一行修法 + 6 行注释 + `overscan_raster/main.cpp` 第 8 节「identity layout, valid == false (date alone)」；§5 证据（132 PASS/3 FAIL 对 122/13、翻转 10 条全列、`date vs {}` 3077 px @ (1003,697)、机器码 `0x1894→0x2128` 且 `ldrb w8,[x0]` 消失、HAP 内 .so 逐字节相同、两次构建 sha256 `ce3f5dee`/`c887db02`/`607bc020` 一致）；§6 遗留 3 条 FAIL 逐条列名并注明「修前修后同名同数字」；§7 四条教训（`--app` 不重建引擎、只改条件不能用 `strings`/`spk_build_info` 时间戳当证据、上游不看某字段移植版也别看、零像素须由「出墨」断言捕获）。
2. **订正** `doc/05-开发文档/34-M7e-日期背印解封.md` §2.2：原句「`rasterise()` … 照常叠上去」加删除线保留，后接「2026-11-05 订正：只对 Apple 成立；宿主在 v0.21.1 之前 date-only 出 0 像素，见 78」。
3. **改** `doc/00-项目总览与路线图.md`：版本头 `v0.21.0 → v0.21.1`；新增 v0.21.1 一行（根因 + 132/3 + 3077 px + 真机未验）；交付包改为 `LATENT-v0.21.1-arm64-sign.hap`（25,138,625 B）；§7 文档地图新增 78 号一行。
4. **改** `doc/05-开发文档/45-FR实现对照表.md`：FR-32 行离线证据列补「宿主 date-only 分支 2026-11-05 已修（v0.21.1）」+ 13→3 FAIL，真机列改「🟡 真机待验」。
5. 未改 `app/`、`engine-ohos/`，未跑 build。仅动 `doc/` 下 4 个文件。
6. 验收：`check-fr-table.py .` → `检查 53 个引用，问题 0 个` EXIT 0；`check-invisibles.py .` → `没有不可见字符` EXIT 0。
7. 备注（未改，留给后续）：`42-离线回归与发货检查.md` §1.1 仍写「跑 7 组断言」，而 `overscan_raster/main.cpp` 现为 8 组（本次新增第 8 节），是输入文档的一处事实漂移。
8. 备注：输入清单里的 `qa_tmp/report-date-imprint.md` 在树中不存在（`qa_tmp/*.md` 无此文件），「既有 bug 非回归」的判定依据改用 `qa_tmp/report-v0211.md` §2/§0 原文（「不是移植引入的回归，是移植时多加的一条守卫（既有 bug）」）。
