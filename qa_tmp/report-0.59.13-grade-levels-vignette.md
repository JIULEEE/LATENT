# report · 0.59.13 调色补黑白场 + 暗角（G6）+ 配方缩略图缓存 v3

- 日期：2026-11-17
- 版本：`0.59.13 / 5913`（`app/AppScope/app.json5`）
- 产物（`engine-ohos/dist/`）
  | 文件 | 大小 (B) | sha256 |
  |---|---:|---|
  | `LATENT-v0.59.13-arm64-sign.hap`（release，AGC） | 26,318,644 | `47c01ad15dfc2029675034449bb03c39c1901babf4c931c1a5c098838ce6233f` |
  | `LATENT-v0.59.13.app`（AGC） | 15,107,535 | `7ae3a430d8691d173a18465d03879f7d8851bc887c4498880573c0a551ec2236` |
  | `LATENT-v0.59.13-arm64-device-sign.hap`（真机） | 29,812,697 | `7513bed77ae44067dcc576bb6eb65b173f6814a8cd012729d5af0344ed4980bf` |
  | `LATENT-v0.59.13-arm64-unsigned.hap` | 29,692,531 | `308f923505ed4b636dce61708300c40f0159bb816b0b088818abb77a5a389c72` |
- device-sign 说明：`app/build-profile.json5` 临时替换为 `.git/build-profile.local.json5`（本机 DevEco 自动签名，debug profile 白名单含 `491DA621…`），`build-hap.sh --app` 由 hvigor SignHap 产出；构建后已还原，sha256 `db0653b2…` 与改动前一致。release 包另由 `build-app-release.sh` 出（profile type=release）。
- 包内 `.spv` 45/45；`libs/arm64-v8a/liblatent.so` 1,333,248 B（21:05）。
- release `pack.info`：`version.code 5913 / version.name 0.59.13`；`ets/modules.abc` 命中 `0.59.13`、`暗角范围`、`black_point`、`配方缩略图缓存升到 v3`。

## 1 功能与实现（G6）

| 项 | 范围 | 中性 | 实现 |
|---|---|---|---|
| 黑场 `black_point` | 0…50 | 0 | `black=v/100*0.3`，在 LGG gain 之后、`make_lut` 曲线之前折进 3×4096 LUT |
| 白场 `white_point` | 0…50 | 0 | `white=v/100*0.3`，同上 |
| 暗角 `vignette` | −100…100 | 0 | 内层 `apply_tone → apply_hsl → apply_vignette → quantise`；逐像素一次 `sqrt`+smoothstep |
| 暗角范围 `vignette_mid` | 0…100 | **50** | `vig_lo=mid/100*1.2`、`vig_hi=1.5`；强度 0 时半径无作用 |

- 基础组 chip 6 → 10（`GRADE_LABELS` 由 `GRADE_SPECS` 派生，无重复表）。
- `normalise()` 只把前 3 支纳入中性判据、**故意不收 `vignette_mid`**（与 Android 一致）；ArkTS `isNeutralGrade` 收全部十键以与 `sameGrade`/`sourceDirect.test.mjs` 一致——刻意分歧，两侧双向断言。
- 老配方缺键经 `parseGrade` 补中性；`resetGradeScope()` 先按 0 清十支、再把 `vignette_mid` 放回 50，只提交一次。

## 2 ABI：6 → 可选 10，旧调用逐字节不变

`read_grade()` 由「恰好 6」放宽为「≥6，6…9 可选」：`take = n>=10 ? 10 : 6`，末 4 个各自 clamp，NaN/inf → 中性。`render` / `regrade` / `gradeRgba8` 签名未动。

字节级证据（宿主 x86_64 -O2，160×120 渐变帧，6 支非中性 12/−7/18/4/15/9，`enabled=1` 两侧）：

```
CMP_PIX_EXIT=0      abi_6.bin vs abi_10.bin          76800 B
CMP_STRIDE_EXIT=0   abi_6_stride.bin vs abi_10_stride.bin  84480 B
sha256 abi_6.bin  = b3d6c69554b30a3254bfd8d1d4468ddff476bc35358e79ac307f2b82a2d268d2
sha256 abi_10.bin = b3d6c69554b30a3254bfd8d1d4468ddff476bc35358e79ac307f2b82a2d268d2
sha256 abi_6_stride.bin  = f5995140539dfbe075617d71a01d9cf09e52d4a42318100f82836cb29676e5e9
sha256 abi_10_stride.bin = f5995140539dfbe075617d71a01d9cf09e52d4a42318100f82836cb29676e5e9
```

内核单测另有两组：渐变/随机帧「6 数 vs 10 数(0/0/0/50)」各 198,404 B 逐字节相同；「四支全中性 = v0.34.x + 已知缺陷清单」逐字节相同；`vignette=0, mid=49` 判中性且输出与不调色相同。

## 3 门禁与单测

| 门禁 | 结果 |
|---|---|
| `tests/grade_kernel/run.sh` | **126 passed / 0 failed**，`ALL OK` |
| `tests/arkts/run.sh` | **1393 条 ok / 0 failed**（16 个 `ALL OK` 套件） |
| `check-invisibles.py` | 0 |
| `check-fr-table.py` | **735 引用 / 0 问题**（新增 FR-222 后） |
| `check-ui-compliance.py` | 69 处图标 **FAIL 0 / WARN 0 PASS**；rule 21 十二组最低 2.030 |
| `verify-release.sh … --submit` | **RESULT: PASS**（profile type=release / acls=0 / `.spv` 45） |
| `S2Editor.ets` 色值字面量 | 18（HEAD 75，只减不增） |

方向断言（内核）：黑场 +20 暗部 0.12 变暗、中灰变暗、白点仍 255；白场 +20 中灰变亮、黑点仍 0、白点饱和 255；黑场跌幅「暗部 > 亮部」。暗角 −100 左上角变暗、+100 变亮、中心 3×3 ≤1 LSB、四角同值、中心→右边缘单调不变亮；范围 20 vs 80 采样 x=160/200/240/280/319 → Δ=0/0/13/42/73，mid20 每格 ≤ mid80 且至少一格更暗。

## 4 性能（宿主 x86_64 -O2，含 3×4096 建表）

| 场景 | HSL 基线（六支+LGG+曲线） | 全开（黑场20/白场18/暗角−70/范围45） | 增量 |
|---|---|---|---|
| 1600×1067 | 13.5–13.9 ms | **16.0–17.4 ms** | +2.5…+3.5 ms |
| 3400×2267 | 51.0–57.2 ms | **67.9–76.8 ms** | +13.4…+23.4 ms |

- 3400 档目标 ≤220 ms，最好 67.9 ms，**余量 3.2×**；单测判据 `lv3400 <= 220`、`lv3400 − h3400 < 25 ms` 通过。
- 建表：六支 0.70 ms → 六支+LGG 1.23 → +曲线 1.29；黑白场折进 LUT，每帧只多建表。
- 口径：**debug 宿主二进制、x86_64，非真机**。device-sign 包是 `-O0` debug 包，不能用于性能结论。

## 5 真机验收（`2NP0224A10015764`，0.59.13 / 5913）

安装：`hdc install -r` 覆盖 0.59.12，数据保留；`bm dump` / 设置页 / 关于页均为 **0.59.13 · 5913**，版本更新记录顶部为「v0.59.13 当前版本」。

### 5.1 基础组 10 格与四个新控件

`uitest dumpLayout`（`qa_tmp/device-05913/dump-grade.json`，密度 3.386 px/vp）：

| chip | bounds (px) | 尺寸 (vp) | clickable |
|---|---|---|---|
| 黑场 | `[374,2214][535,2309]` | 47.6 × 28.0 | true |
| 白场 | `[562,2214][723,2309]` | 47.6 × 28.0 | true |
| 暗角 | `[750,2214][911,2309]` | 47.6 × 28.0 | true |
| 暗角范围 | `[938,2214][1173,2309]` | 69.4 × 28.0 | true |

- 横向滑到最右后第 10 格「暗角范围」完整可见（右缘 1173 px < 1206 px 内容区右界），chip 行 `Scroll` 高 169 px ≈ 50vp。
- 说明：四个 chip 的可点节点高 **28vp**，与本轮之前六支 chip 用的是同一 builder（非本轮新增缺陷）；§1.2 若按控件实际 bounds 卡 44vp，chip 行需要统一加 `responseRegion`——列为后续项，未在本轮扩散改动。

### 5.2 方向与数值（截图见 `qa_tmp/device-05913/`）

| 操作 | 读数 | 画面证据 |
|---|---:|---|
| 黑场拖到右 | **28** | `07-black-point-dragged.jpeg`：右半成品暗部明显压黑、天空仍亮；左半原图不变 |
| 白场拖到右 | **28** | `08-white-point-dragged.jpeg`：高光端点被压亮/裁切，暗部保持 |
| 暗角拖到左 | **−82** | `09-vignette-dragged.jpeg`：四角压暗、中心不变 |
| 暗角范围默认 | **50** | `10-vignette-range-default.jpeg`：knob 居中，提示「起始半径，越大越往角上靠」 |
| 暗角 −82 + 范围 18 vs 100 | 18 / 100 | `11-vig-range-20.jpeg` vs `12-vig-range-80.jpeg`（实际读数 18 / 100）：同一处天空 p50 **97 → 195**（Δ98），小半径几乎全画面压暗、大半径只在角上压暗 |
| 重置（`[810,2413][959,2508]`） | 范围回 **50** | `18-reset-grade-ok.jpeg`：成品恢复为原图；证明 `resetGradeScope` 把 `vignette_mid` 放回 50 而不是 0 |
| 退出 → 重开工程 | 暗角 **−82**、范围 **100** | `14-reopen-editor.jpeg` / `15-vignette-persisted.jpeg` / `16-range-persisted.jpeg`：持久化与 `parseGrade` 生效 |

### 5.3 配方缩略图缓存 v3（升级路径，已验）

> **前置事件（诚实记录）**：本会话曾明确禁止卸载 App；另一会话在收到该约束前（21:17）执行了 `hdc uninstall`，装 0.59.11 后覆盖升级到 0.59.13。设备当时只有种子样张与缓存、无用户工程（卸载后 0 project），但这一步违反了「不卸载、不清数据」的约束，已同步给用户。

- **before（0.59.11）**：等 35 s 后 `10-before-upgrade-5911.jpeg` 复现 Velvia / Kodachrome 橙红。
- **升级**：`install -r` 0.59.13（未清数据），`bm dump` = 0.59.13 / 5913。
- **日志链路**（`qa_tmp/device-05913/latent.log`）：**15 × `stage=cache reason=disk-stale-placeholder` → 15 × `rendered wall_ms=204…543` → 15 × `pruned_stale`**。即旧 v2 文件被识别为 stale、全部重渲、旧文件删除。
- **磁盘**：`haps/latent/files/preset-previews/` 15 个文件全部 **21:24** 生成；文件名 hash 随 v3 变化（如 Velvia 由 `7c4b20f1` → `bf6f5f4d`），旧文件已不在。
- **新缩略图像素**：Velvia `[72.3, 83.9, 118.7]`（≥250 占 12.13%）、Kodachrome `[79.6, 80.0, 89.4]`（0.11%）；修复前为 `[222,161,120]` / `[226,149,109]`。
- **视觉**：`24-after-upgrade-presets.jpeg`（同页同位置）、`25-after-upgrade-scrolled.jpeg`（两张完整卡片）均正常，无橙红。
- 判定：✅ v3 缓存键让旧 v2 图失配并被 prune，升级后自动重渲成立。

## 6 未做到 / 存疑

1. **performance 未真机**：真机包是 `-O0` debug 签名包；性能数字只代表宿主 x86_64 `-O2`。
2. **第 10 格热区 28vp**（见 §5.1），与旧六支同一 builder，未在本轮改动。
3. **「强度 0 时单拖暗角范围会退出 `source_direct` 并整条重建」**：ArkTS `isNeutralGrade` 包含 `vignette_mid` 的刻意分歧导致，视觉不变但有一次重建；未真机量化耗时。
4. `build-app-release.sh` 无 `app.json5` mtime 门禁（83 提醒）：本轮出包前 `app.json5` 为 21:04、最新源码 20:59，版本一致；后续出包仍需人工核。
5. **卸载事件**：另一会话为做升级验证执行了 `hdc uninstall`，违反了「不卸载、不清数据」。设备侧原数据为种子样张 + 缓存、无用户工程（卸载后首页 0 project）；升级路径验证本身成立（§5.3）。后续任何卸载必须由用户明确批准。
