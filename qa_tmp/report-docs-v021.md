# 文档回填：M7 S4 / v0.21.0（16 行摘要）

1. `doc/05-开发文档/77-M7-45MP分块导出.md`：标题与版本头改到 S1+S2+S3+S4（v0.21.0 / versionCode 2100），结论段改成「45 MP 峰值 2622 MiB，仍未进 1.5 GiB」。
2. 新增 **§8 S4：IIR warm-up 分块**：`Blur::demand` 的 IIR 由「一律 `carried`」改为 `warm = iir_warmup(σ)`，≤ 上限就走 halo、只有超限才 carried；`Demand::warmup` 经 `pipeline.hpp:505,515`→`engine.cpp:2356` 进 stage JSON。
3. warm-up 行数推导：齐次解 `a_n = b1 a_{n-1} + b2 a_{n-2} + b3 a_{n-3}`（`b = yvv_coeffs(σ)`）、三基种子按范数合并、`kIirWarmupEps = 1e-6`（`blur.hpp:148-150`、`blur.cpp:193-215`）；实测 σ→行数 3.5→43 / 4.55→59 / 5.9→80 / 8.0→116 / 25.3→349（≈13.5σ）。
4. 与「3σ」差 4 倍的原因写清了：3σ 是 PSF 宽度，warm-up 要的是状态极点衰减到 1e-6 的步数（模长 ≈ e^(−1/13.5σ)）；附 numpy 误差曲线（σ=5.9 取 80 行 → 2.55e-06，远低于 16bit 的 1.5e-05）。
5. §8.1 负结果：**carry 平面不做**——numpy 按位复刻 `spk_iir_df_acc.comp`，带/不带前向 carry 误差逐格相同；因为 IIR 反向那遍读带底以下的行，带顶初值不是瓶颈，误差由带底那次 clamp 决定。
6. §8.2 等价性：帧 1600×1200 `82883c7779bff56f`（strip 512/384/256 全等）、画布 1254×1159 `37bd33d2a3956af9`（512/256 全等）、逃生口 3200×300 仍逐字节相同；`strip_executor.py` 最细 1 行一带 = 300 带 / 600 次 film pass 0 failed；`iir_band.py` 35 项 ok；`iir_bitexact.py` 未跑（缺旧 dylib）。
7. §8.3 内存账（口径已修正为 in+out 两平面）：`film_blurs` 1024.5→**378 MiB**（strip 1024、halo 450），但 **45 MP 峰值 2622 MiB**（strip 1024；S4 前 2657，只差 35 MiB）。
8. 瓶颈写实：`film_couplers` 仍 swept **1024.5 MiB**（σ≈129.6 px 要 ~2000 行 > 512），`film_boost`/`print_spectral` 各 1024.5 MiB；关 couplers 2622→2110、再关 halation→1730；strip 1024→512 只省 45 MiB，2048 反涨 2942。
9. 小帧净亏也记了：1600×1200 strip 512 由 129 → **186 MiB**（banded stage 即便一带也要复制带上下文）。
10. §8.4 回滚：`blur.hpp:149` 上限 512 → 0（一行回到 S1–S3，实测 3074/2609/2657 与 132/119/147、736/637/661 与 v0.20.0 一致），并列出彻底回滚的 7 文件 + 2 探针。
11. §8.5 下一步：双向 carried + 延迟反向扫（边界 `w×3×4 B`=393 KiB，代价 ≈890 MiB = swept 的 87%），5–8 人日；另需 `PoolStats` 加 per-stage 高水位才能不靠消融归因。
12. §2 表下与 §4 结论各加一句指针，说明行 4/6 判据已变、旧 whole 段口径偏大一倍，避免与 §8 矛盾。
13. `doc/05-开发文档/45-FR实现对照表.md` FR-19 实现位置列补：「S4 已做 IIR warm-up 分块（v0.21.0）；45 MP 峰值仍 2622 MiB，未达 1.5 GiB 目标，见 77 §8.3」。
14. `doc/00-项目总览与路线图.md`：版本头 v0.21.0；新增 v0.21.0 段（warm-up 行数 + 2622 MiB + 378 MiB 的诚实数字 + §8.5 下一步）；交付包行换 `LATENT-v0.21.0-arm64-sign.hap`（25,138,689 B，已核 dist 实文件）。
15. `design/11-v1.1-v2-规划.md`：M7 实测 blockquote 追加 S4 一行（含「2622 MiB 未达标」），并把旧句「IIR 仍 `carried`」改为「warm-up 超 512 行的 IIR 仍 `carried`」。
16. 未触碰 `app/` 与 `engine-ohos/`（只读 `blur.hpp`/`blur.cpp` 核对行号）；门禁 `check-fr-table.py .` 53 引用 / 0 问题、`check-invisibles.py .` 均 EXIT 0；**未跑 build**。
