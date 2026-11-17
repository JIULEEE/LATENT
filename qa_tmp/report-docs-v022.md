# 文档回填：M7 S5（v0.22.0）· 2026-11-05

1. `doc/05-开发文档/77-M7-45MP分块导出.md`：标题/版本头加 S4+S5 与 v0.22.0；结论句改为「S4 2622 → S5 2462 MiB，仍未达 1.5 GiB，剩余 ~926 MiB 是池策略，S6 单列」；报告链补 `report-v0220.md`。
2. 该文新增 **§9（9.1–9.7）**：9.1 两遍 band 遍历（正扫留状态、反扫重算），576 KiB/边界、44 条 24.75 MiB 替掉 512.25 MiB 整帧正向平面 + node 内分带与 `note_whole_plane`；9.2 三个边界情形（顶带正向本地、底带正向 carried、bit flags 而非 mode，含 2427/65535 与 4,174,620 px 两个 bug 证据）；9.3 等价性表（45MP `7d0fbc49…`、4000×2681 `45182b9b…` 与 strip=0 一致，max 1/65535 = 10 px / 4 px，为 `film_blurs` warm-up 缝；512/1024 在 couplers 上逐位相同）；9.4 内存表（2462.1 / 2690.5、−115.2 / −512.3、peak_bytes 3848.3，**1.5 GiB 未达**）；9.5 耗时 1.9 s 持平；9.6 两个既有 bug（`build-engine.sh:132-145` SIGPIPE、池放大 1174 MiB → `blur.cpp:362-390` `alloc_persistent`）；9.7 回滚（`Blur::carriable` `return false;`）。
3. `doc/05-开发文档/45-FR实现对照表.md` FR-19 行：追加「S5 双向 carried 已做（v0.22.0），45MP strip=512 峰值 2462 MiB，仍未达 1.5 GiB，见 77 §9.4」。
4. `doc/00-项目总览与路线图.md`：版本头 → **v0.22.0**；新增 v0.22.0 一句（2462 MiB +「池的最小够大」+ S6 单列）；交付包改 v0.22.0（25,170,039 B / 44 `.spv`）；M7 行去掉「couplers 仍 carried」的过期表述。
5. `design/11-v1.1-v2-规划.md`：M7 实测 blockquote 追加 S5 一行（2462 MiB、未达标原因、S6 三条指向）。
6. 验收：`check-fr-table.py .` → 检查 53 个引用、问题 0、**EXIT 0**；`check-invisibles.py .` → 无不可见字符、**EXIT 0**。未跑 build（按任务约束）。
7. 未改 `app/`、`engine-ohos/`。诚实结论保留：**1.5 GiB 未达标**，1.9 s 与基线持平，真机内存与 `blur.metal` 仍未验。
