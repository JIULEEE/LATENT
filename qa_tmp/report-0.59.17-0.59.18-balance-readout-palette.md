# report · 0.59.17 / 0.59.18 —— 4 区色彩平衡、读数可输入暗示、暗袋配色

- 日期：2026-11-17
- 版本：`0.59.18 / 5918`（`app/AppScope/app.json5:5-6`）。0.59.17 为同一交付轮次的平衡组部分，0.59.18 追加读数加宽与暗袋配色。
- 产物（`engine-ohos/dist/`）
  | 文件 | 大小 (B) | sha256 |
  |---|---:|---|
  | `LATENT-v0.59.18-arm64-sign.hap`（release，AGC） | 26,492,854 | `84ffe3bfd3e67e22c0ed3cb71a4c12785b3fa1217738174d17c5f45594f81e5e` |
  | `LATENT-v0.59.18.app`（AGC） | 15,256,838 | `cf873b7b15f050eb963aff7869271d7b848d7d6ffe3abf444e23836e25b04b73` |
  | `LATENT-v0.59.18-arm64-device-sign.hap`（真机） | 30,015,104 | `047cc7577b6555ce38db19e32c491f246c170ec8549cb761a7600642b3ddeea1` |
  | `LATENT-v0.59.18-arm64-unsigned.hap` | 29,893,648 | — |

- `verify-release.sh … --submit`：**PASS**，`profile type=release`、`acls=0`、`.spv` **45/45**、versionName 0.59.18 / versionCode 5918。
- `app/build-profile.json5` 构建后还原，sha256 `db0653b2b9202be9cbcb0410decdf4689787cd42081d4f1bbfd35c72729ab778`。
- 设备 `2NP0224A10015764`：0.59.18 / 5918，`installTime` 仍 21:17:02（全程 `install -r`，未卸载、未清数据）。

## 1 4 区色彩平衡（0.59.17）

### 改法
- `grade_kernel.h`：`Grade` 加 `balance_hue[4] / balance_sat[4] / balance_lum[4]`（顺序 master / shadows / midtones / highlights）；`Tap` 预计算 `cb[4][3]`、`cb_lum[4]`；新增 `apply_balance()`，权重 `ws=(1-ls)²`、`wh=ls²`、`wm=max(1-ws-wh,0)`，`k = 1 + cb_lum 加权`，三通道先加 cb 再加权乘。
- 顺序：`LUT → 阴影/高光 → apply_tone → apply_balance → apply_hsl → apply_vignette → quantise`。
- **中性判据只认 sat / lum**：只拖色相（sat=0）时 native 判中性，输出逐字节不变；App 的 `isNeutralGrade` 会判「改过」（与 `vignette_mid` 同类取舍，已写进 `design/15 §13`）。
- `grade_take()`：`6…9→6`、`10…11→10`、`12…23→12`、`≥24→24`；`read_grade()` 缓冲 `v[24]`。
- ArkTS：24 键、`GRADE_BALANCE_KEYS`、`BALANCE_ZONES/ATTRS`、`balanceKeyOf`、`isNeutralBalanceZone`、`resetBalanceZone`；`getGrade/withGrade` 对 24 键**逐个显式分支**，删除末位兜底。
- UI：第 5 组「平衡」，4 个区 chip + 「色/饱/明」段控（复用 HSL 26vp 规格），单区重置只 commit 一次。

### 验收（宿主 + 真机）
| 项 | 数值 |
|---|---|
| 内核单测 | **167 passed / 0 failed**（主会话复跑 1 次） |
| ABI 6/10/12/24 全中性 | 257×193、stride 272、198,404 B 逐字节相同 |
| 旧 12 数 vs 24 数尾补 0 | 160×120、stride 168、76,800 B 相同 |
| 只拖色相（sat/lum=0） | 判中性，逐字节相同 |
| 方向 | 全局 120°/饱和 100 → 中灰 G 升 ≥30 DN、R/B 降；阴影/高光各只动本区（≥5 倍选择性）；中间调动中灰；全局明暗 ±100 整幅同向 |
| 性能（宿主 x86_64 -O2，3400×2267） | 只开平衡 27.6 ms；配对增量 5 次 18.8–24.6 ms（min 18.8 ≤25 哨兵）；≤220 ms 硬门禁通过 |
| 真机 | 全局偏绿、阴影只染暗部、中间调中段、高光只染亮部、全局明暗 ±100；单区重置；force-stop 后 `balance_lum_master:-100` 保留 |

## 2 读数「可输入」暗示（0.59.17 起，0.59.18 修截断）

- 需求：用户看到「120°」以为不可输入。读数原本已接 FR-141（单击弹输入面板 / 长按归零），缺的是视觉暗示。
- 样式：所有 `PrintSlider` 读数（行模式 + 非行模式）加 **数字下 1vp 细线**（`DARK.lineStrong`）+ `SPACE.xs` 内边距，不加底色/四边框。
- **截断修复**：`READOUT_W` 38 → 44 后 `360°` 仍被裁成 `360`（44 扣内边距放不下 3 位+°）；最终 **44 → 56**，并加 `.minFontSize(9)/.maxFontSize(TYPE.captionSize)` 自适应兜底。
- `dumpLayout`（360°，同一状态）：读数 `[930,2059][1079,2120]`（44.0×18.0vp）→ `[889,2059][1078,2120]`（55.8×18.0vp）；`归零` `[1105,2059][1206,2120]` **完全不变**；行高 61 px/18vp 不变。热区 ≥44×44。
- 真机截图（3× 放大，`qa_tmp/device-05917/`）：`zoom-360/120/plus100/minus100/contrast-plus100/sat100/longpress-zero-05918.png`，均完整；单击弹「… · 输入数值」，长按归零。
- 对比度：中性 `textSecondary #9BA3A8` 压 `bgBase` **7.68:1**（bgSurface 7.18、bgRaised 6.71）；脏态 `accentInk` 9.12/8.53/7.97；细线 `lineStrong #3A3A3E` 1.74/1.63/1.52 —— 低于装饰线 3:1，按用户「克制」口径保留（只作暗示）。

## 3 暗袋配色（0.59.18，会话 50 交付）

- `theme/palettes.ets#SAFELIGHT` 26 字段整档替换：暖灰黑底 `#0C0B0A` + 安全灯红 `#FF8A70`（四皮肤里首个独立 accent）。
- 验收：`palette.test.mjs` **49/0**（`onAccent/accent = 7.83:1`）；`theme-contrast.py` **164 组 FAIL 0**（暗袋最差文字 4.59、亚克力 5.83/3.55/3.14、徽标环 3.047/3.020/2.918）；红 accent 亚克力下限 **alpha 0.70**（0.68 时 2.90 不合格）。
- 真机：`safelight-settings-05918.jpeg`（版本 5918、选中块 `(255,148,110)`）、`safelight-market-05918.jpeg`（23 张暖灰黑卡面、红色徽标）。

## 4 门禁（主会话独立复跑）

| 门禁 | 结果 |
|---|---|
| `tests/grade_kernel/run.sh` | **167 / 0**，`ALL OK` |
| `tests/arkts/run.sh` | EXIT=0（代理跑，含 palette 49/0） |
| `check-invisibles.py .` | 0 |
| `check-fr-table.py` | **754 引用 / 0 问题**（新增 FR-226、FR-227） |
| `check-ui-compliance.py` | 69 图标 **FAIL 0 / WARN 0 PASS** |
| `verify-release.sh … --submit` | **RESULT: PASS** |
| `S2Editor.ets` 色值字面量 | 18 → 18；`PrintSlider.ets` 2 |

## 5 版本库欠账（本轮发现，未处理）

34 个被引用文件从未 `git add`（`.gitignore` 的白名单允许 `app/`、`engine-ohos/`，不是被忽略）：

- `app/entry/src/main/ets/` 7 个源文件：`ThemePicker.ets`、`themeApply.ets`、`perspectiveMath.ets`、`sourceDirect.ets`、`theme/active.ets`、`theme/default.ets`、`theme/palettes.ets`；
- ArkTS 测试 4 个（`run.sh` 直接调用）、film_bypass 探针 4 个、`preset-covers/` 3 个脚本；
- 官方配方封面 16 张（`PresetSheet.ets:45` / `S7Market.ets:166` 按 `<id>.jpg` 拼路径）。

`check-fr-table.py` 只查磁盘存在，本机永远绿；**干净 clone 后这些 token 会全部失效**。需用户批准后由一个会话统一 `git add`；另建议把 `engine-ohos/tests/arkts/.build/` 写进 `.gitignore`。

## 6 未做到 / 风险

1. 非行模式读数 `maxFontSize` 改为 `TYPE.captionSize`（13fp，原 15fp）；当前 6 处调用全是 `rowMode:true`，无实际影响。
2. 色/饱/明 段控竖向 44vp 热区被 26vp 父 Row 裁剪（与 HSL 同源），未重构标题行高度。
3. 性能为宿主 -O2；真机包仍 debug `-O0`，真机只验观感/交互/持久化。
4. `qa_tmp/`、`doc/`、`design/` 被 `.gitignore` 顶层白名单排除（仓库注释说明「内部文档不进版本库」），报告只在工作区。
5. `theme/palettes.ets` 及另外 6 个源文件未进版本库（见 §5）。
