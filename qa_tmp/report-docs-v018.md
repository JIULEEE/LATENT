# v0.18.0 文档回填（M6 / FR-20 16bit 全链路）· 摘要

改动（只碰 `doc/`、`design/`、`qa_tmp/`，未动 `app/`、`engine-ohos/`，未跑 `build-hap.sh`）：

1. 新建 `doc/05-开发文档/76-M6-16bit全链路.md`（**编号顺延为 76**——`75` 已被 `75-图标重设计-一格片基.md` 占用）：§1 三条「16bit 在 ArkTS 就已死」的事实（`imageService.ets:85` RGBA_8888 / `napi_init.cpp:309,421` 的 `/255.0f` / `engine.cpp:105` 整帧 float）→ §2 三条边界 → §3 支持面 + 6 条拒绝 reason 原文（tiled/CMYK/alpha/大端/浮点/非 TIFF）+ 三个真值坑（LZW 提前换宽、Deflate 两种封装、SamplesPerPixel 缺省 1）→ §4 色域矩阵与 D65 推导 → §5 五个 NAPI 入口与「缓冲留 native」→ §6 为什么 `/255` 是信息删除而不是精度损失 → §7 `(65535,257,32768) → (1.0,0.003921569,0.500007629) →` 读回同值 → §8 110 项断言 → §9 真机未验 7 项 → §10 ArkTS 接线与两处静默降位深阻断 → §11 债 → §12 可照抄验收。
2. `45-FR实现对照表.md`：FR-20 拆成 **FR-20a**（16bit TIFF，✅ 代码完成（真机待验）· M6）与 **FR-20b**（完整 RAW，⬜ 待产品决定是否接 LibRaw）；表头加一段拆分理由；证据指向 `76-M6-16bit全链路.md` 与 `qa_tmp/report-v0180.md`。
3. `doc/00-项目总览与路线图.md`：顶部版本行 v0.17.0→v0.18.0 且「M1–M3、M5、M6 已完成」；新增 v0.18.0 一句话说明；「当前交付包」行改 v0.18.0（25,706,849 B，`liblatent.so` 1,294,680 B）；§4.2 路线图 M6 行由 ⬜ 改 ✅；文档地图补 75（原本缺行）与 76 两行。
4. `design/11-v1.1-v2-规划.md`：M6 行状态改「✅ 16bit 全链路已交付 v0.18.0；RAW 部分待决（拆为 FR-20b）」；里程碑表下新增 **M6 实测** 段（110 断言 0 失败、TIFF 往返无损、两处偏离原计划：自写解码器而非抽 `host/image_io.cpp:444`、没有按行条带）；§3.6 里不存在的 `decodeViaNative` 改为 `prepareTiff`。

验收：`python engine-ohos/scripts/check-fr-table.py .` → 检查 53 个引用、问题 **0**、EXIT 0；`python engine-ohos/scripts/check-invisibles.py .` → 干净、EXIT 0（按脚本要求带 `.` 参数）。另跑 `bash engine-ohos/tests/tiff16_reader/run.sh` → **110 passed, 0 failed**（复核报告数字）。

口径提醒：`prepare`/`probeImage` 等五个入口是 **NAPI 名**，ArkTS 侧名为 `prepareTiffNative`/`probeImageFile`/`stageTiff`/`inspectTiffBuffer`/`disposePrepared`；真机项（导入、`render(live)` 回读、峰值内存 −288/−540 MB、P3 样张、几何上限）全部未验证，已在 76 号 §9 与 `design/11` 实测段如实标注。
