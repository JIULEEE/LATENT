# 文档回填 v0.24.0（M7 S7）

1. `doc/05-开发文档/77-M7-45MP分块导出.md`：标题加 S7 / versionCode 2400；头部加「S7 结论」blockquote；§10.7「留给 S7 的两条」列表后加结论注（第 2 条被否、第 1 条实现）；**新增 §11**（529 → ~712 行）。
2. §11.1 halo 标定表：σ 4.68→k@1e-6 40、25.09→192、71.32→608（warmup 512 封顶）、129.59→1088、混合 608；冗余 @512 = 15.6% / 75% / 238% / 425%；写明 kIirWarmupCap=512 与 blur.cpp:179-199 的「超上限即 swept」。
3. §11.2 **为什么带化不可行**：`pipeline.cpp:2464-2505` 的 `plane_out.cur`/`plane_out.log_e_film` 按整帧 `frame_h` 分配（只有 `band_in.*` 是带大小）+ halo 逐 stage 累加（`halo += halos[j]`，film_blurs 450 行）→ 2302 派生 → 6016 行 → **3792.8 MiB（+1726，1.84×）**；k=608 → 2522.4 MiB（+456）。先用 2066.35（模型）复现 2066.3（实测）。
4. §11.3 结论：**1536.75 MiB 是三张整帧平面的地板，`≤1.5 GiB` 到不了**；M7 最终 **2066.3 MiB**（比 2622/2577 降 20%）；1.5 GiB 目标随本片作废。
5. §11.4 池 idle trim（完成）：`spk_session_release` 末尾 `last = sessions.empty()` → `delete session` → 锁外 `trim_pool(0)`；45MP strip=512 `total_bytes` 4311.8 → **0.0**（live 0/free 0/buffers 0），7 场景全归零；high-water/peak/sha1 逐位不变（2066.3/3452.4；`7d0fbc49286b72ab`/`e358e813d3d6e31c`）。
6. §11.5 构建：HAP 25,176,606 B；`libs/arm64-v8a/liblatent.so` 1,324,536 B / `a34a210e…dca0e2`（v0.23.0 1,324,504 / `d4c3b9fc…`）；`module.json` 2400/0.24.0；44 `.spv`；构建前删 `intermediates/{libs,stripped_native_libs,merged_native_libs}`。
7. §11.6 回滚面（engine.cpp 3 行 / gpu.hpp 注释 / app.json5）与 5 条未验证（真机 trim、真机内存读数、Metal、带化为推算、两项环境限制）。
8. `doc/05-开发文档/45-FR实现对照表.md` FR-19：实现位置列追加「S7 收尾：45MP 分块导出可用，strip=512 峰值 2066.3 MiB（目标 1.5 GiB 未达，理由见 77 §11.2）」+ idle trim 一句。
9. `doc/00-项目总览与路线图.md`：版本头 v0.24.0；新增 v0.24.0 一句话；交付包改 v0.24.0（25,176,606 B）。
10. `design/11-v1.1-v2-规划.md`：M7 blockquote 追加「S7 实测」行（含「地板 1536.75」「带化 3792.8 更差」）。
11. 未动：任何 `.cpp`/`.hpp`/`.ets`/`.spv`/`app.json5`、`77` §8 里的三处脱敏占位、S6 及以前的章节与数字。
12. 验收：`check-fr-table.py .` → 53 引用 / 问题 0，EXIT 0；`check-invisibles.py .` → 无不可见字符，EXIT 0。未跑 build。
13. 遗留：`77` 标题与头部原写「S1..S6 / v0.19–v0.23」，本次只加 S7 位；若要全量重写头部版次列，属下一片的整理活。
