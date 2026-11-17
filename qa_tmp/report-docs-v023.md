# 文档回填：M7 S6 / v0.23.0（16 行摘要）

1. `doc/05-开发文档/77-M7-45MP分块导出.md`：标题与版本头补 S6（v0.23.0 / versionCode 2300），追加 **§10 S6：池精确尺寸分配**（529 行，§10.1–§10.7 全按任务清单落）。
2. §10.1 问题：`alloc` 按「最小够大」给 —— 50.2 MiB 带暂存拿到 `film_blurs` 还回来的 **132 MiB 带平面**；放大率 **2.3656**、最坏单次 512.25/19.54 = **26.219×**（七份带暂存共 926 MiB 是 `frame_high_water` 被推高的元凶）。
3. §10.2 方案：1/8 八分档，`size_class_of(n) = (highest_set_bit(n) << 3) | ((n >> max(bit-3,0)) & 7)`、`serves = granted>=requested && 同档`，槽宽 `W ≤ n/8` ⇒ **构造性上界 `granted < n·9/8`**；实现 `gpu.hpp:195-223`（`size_class_bit`/`size_class_of`/`size_class_serves`/`within_amplification_bound`），三处选块谓词统一（`vulkan_gpu.cpp:849`、`metal_gpu.cpp:1018`/`:1075`）。
4. §10.2 保留了三条理由（上界是构造的 / 保住必须匹配的尺寸 / 不改分配尺寸只改匹配，`gpu.hpp:167-193` 注释防「顺手取整」）、「带暂存独立小池没做」的原因、以及**一行可观测开关**（`size_class_serves` 换回 `granted >= requested`）。
5. §10.3 观测：`PoolAudit` 新增 `reuse_amplified` / `reuse_amplification_bytes` / `reuse_amplification_ratio` / `size_class_violations`（`gpu.hpp:112-121`，输出 `engine.cpp:434-441`），后者进「必须为零」清单（3→5 条）与 `MUST_STAY_ZERO`；`AMPLIFICATION_EXCEPTIONS` 为空但仍是白名单。
6. §10.4 数字：45MP strip=512 `frame_high_water` **2462.1 → 2066.3（−395.8，−16.1%）**、`peak` 3848.3 → 3452.4；strip=1024 2622.1 → 2258.3；4000×2681 两档 −22.2 / −69.2。放大率 2.3656 → **1.0000**、最坏 26.219× → **1.000×**、`size_class_violations` 0。
7. §10.4 还写了 2066.3 的分解：1536（`cmy`+`log_e_film`+`out`）+ 530.3 带面 ≈ 10.6×50 —— 已经是「1536 + 若干 × 50」的量级，不再是 1536 + 926。
8. §10.5 等价性：六场景 8bit sha1 前后全同（`7d0fbc49286b72ab` / `45182b9bfa2325a0`），16bit sha1 同值，与 strip=0 的差仍是 10 px / 4 px 的 1 LSB（与 S4 基线同一批像素）；单测 `pool_invariants.py` 全绿（`1457 reuses / 175 allocations`，同一 render 再来一次 `allocations` 0）。
9. §10.6 **构建陷阱**（按要求写成必读段）：hvigor 把 copy/strip 判 up-to-date，`--rebuild-engine` 管不到中间件缓存，HAP 里 `.so` 时间戳停在 **15:06**；删 `intermediates/{libs,stripped_native_libs}` 强制重打包后 `stripped liblatent.so` sha256 **与旧值完全相同**（`d4c3b9fc…`），证明注释改动**零二进制差异**。纪律：每次 `--rebuild-engine` 回读 HAP 内 `.so` 的 mtime + sha256。
10. §10.6 附产物：HAP 内 `.so` 1,324,504 B / 15:11 / `d4c3b9fc9a7ee68e81a7965b7126b809851a988f2e2084a45851b7dca9650d15`，44 个 `.spv`，四个新字符串各命中 1 次，`module.json` 回读 2300 / 0.23.0。
11. §10.7 遗留：`total_bytes` 2690.5 → **4311.8** 是「工作集被物化」不是泄漏（59 块结束全 free、`live 0`，改前是靠借用整帧面的松弛）；Vulkan 缺 idle trim（`vulkan_gpu.cpp:681` 恒 false vs metal `:835`），只有帧切换 `trim_pool(0)`（`engine.cpp:846-852`）；**`log_e_film` 带化留 S7**（`2066.3 − 512.25 = 1554.0`，正好落在地板上）。
12. `45-FR实现对照表.md`：FR-19 行追加 S6 段（八分档 + 三处谓词 + 四项观测 + 2066.3 / 1.0000 / `size_class_violations` 0 / sha1 不变），并写明「仍差 1.5 GiB 一截（地板 1536，减 512.25 的 `log_e_film` 正好 1554）」。
13. `doc/00-项目总览与路线图.md`：版本头 → **v0.23.0**；新增 v0.23.0 一条（池 1/8 八分档，`frame_high_water` 2462.1→2066.3、放大率 2.3656→1.0000、`total_bytes` 4311.8 的诚实账）；当前交付包 → `LATENT-v0.23.0-arm64-sign.hap`（25,176,640 B）。
14. `design/11-v1.1-v2-规划.md`：M7 实测 blockquote 追加 **S6 实测（v0.23.0）** 一行（谓词 + 上界推导 + 前后数字 + 未达标原因 + 代价）。
15. 纪律：四个文件都是**先读后改**（另一 docs 会话 14:58–14:59 的改动全部保留，含 77 §9 的三处 `kIirWarmupMaxRows` 占位未动）；只碰 `doc/` 与 `design/`，未触碰 `app/`、`engine-ohos/`。
16. 验收：`check-fr-table.py .` → 53 引用 / 问题 0 / **EXIT 0**；`check-invisibles.py .` → **EXIT 0**。**未跑 build**。
