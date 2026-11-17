# v0.38.0 · Sprint B2-1 — LGG 三色轮（Lift / Gamma / Gain）

> 构建：`LATENT-v0.38.0-arm64-sign.hap` 27,451,244 B · sha256 `7134f686` · `verify-release.sh` **RESULT: PASS**
> 宿主：`bash engine-ohos/tests/grade_kernel/run.sh` **43 passed / ALL OK** · `bash engine-ohos/tests/arkts/run.sh` **exit 0 / gradeParams 40 passed**
> 模拟器：x86_64 `127.0.0.1:5555`，`com.latentfilm.app` 装载 `LATENT-v0.38.0-x86_64-sign.hap`（27,594,371 B，`install bundle successfully`）
> 任务书：`design/15-Sprint B-调色层与几何.md` §B2 + 锚点 A1/A3/A6

---

## §1 设计与折表决策

**顺序（不可换）**：LGG 逐通道 → 必须在量化之前 → 必须在 v0.35.0 那四步 LUT 之后。`app/entry/src/main/cpp/grade_kernel.h` 的 `detail::tone_at(c, t, channel)` 现在是：

```
c *= t.gain[channel]            // 曝光（六支）
contrast（围绕 kPivot=0.3857）
brightness
if (t.do_lift)  c = c + t.lift[channel] * (1.0 - c)          // ← LGG lift：c=1 不动 ⇒ 白点保住
if (t.do_gamma) c = std::pow(std::max(c, 0.0), 1.0 / t.gamma[channel])
if (t.do_gain)  c *= t.gain_lgg[channel]
```

**折表**：`tone_at()` 只依赖「输入码值 + 通道号」，所以 `make_lut()` 直接把它算进原来的 3×4096 表（`Lut { float c[3][4096] }`）。九参数**零运行时成本**：内层仍是 `lut.c[c][idx]` 一次采样，不走第二次插值、不跑 pow。

为什么不做「查表后再逐通道修」：那会引入第二次采样与每像素 pow，且容易把 LGG 排到饱和/鲜艳度之后（顺序错）。折表后 `apply_tone()`（luma → 饱和度 → 鲜艳度）依旧在三次查表之后跑，顺序天然正确。

`normalise()` 的 `enabled` 现在同时看六支与九参数（`|lift|>1e-6 || |gamma-1|>1e-6 || |gain-1|>1e-6`），所以「传了 LGG 但全中性」= 走 A1 整数路径。

**参数范围**：`lift ∈ −0.25…0.25`、`gamma/gain ∈ 0.5…2.0`；UI 一律 `−100…100 / step 1`，`lift = ui×0.0025`、`gamma/gain = 2^(ui/100)`。native 量化到 4 位小数并吸回 UI 网格 ⇒ 往返读数稳定。夹取三道：`clampLgg()`（ArkTS）、`read_lgg()` 的 `std::clamp`（NAPI）、`tone_at()` 的 `max(c,0)`（pow 负底数）。中性值 `lift=0 / gamma=1 / gain=1`，与六支的 `0` 不同，所以 `grade` 与 `lgg` 在 `Snapshot` 里是两个字段。

## §2 耗时对比

宿主 x86_64 `-O2`（`engine-ohos/tests/grade_kernel/main.cpp` 的 `test_timing()`，LUT 建表 20 次取 min）：

| 项 | 六支（v0.37.0） | 六支 + LGG（v0.38.0） | 差 |
|---|---|---|---|
| LUT 建表 | **0.69 ms** | **1.22 ms** | **+0.53 ms**（≈3×4096 次 `pow`） |
| 1600×1067 整帧 | 37.0 ms | **33.6 ms** | −3.4 ms（单次噪声 ±3 ms，实际为同量级） |
| 3400×2267 整帧 | — | **153.1 ms** | 目标 ≤200 ms ✅ |

内层每像素成本**没变**（仍是一次 LUT 采样 + 一次 `apply_tone` + 一次 `quantise`）——九参数全部折进表里。

## §3 兼容性

| 入口 | v0.37.0 | v0.38.0 | 旧调用行为 |
|---|---|---|---|
| `render` | `(token, tier, reprint, logPath, grade?)` | `(token, tier, reprint, logPath, grade?, lgg?)` | `argc<6` ⇒ 不读 lgg ⇒ 中性 |
| `regrade` | `(token, tier, grade, logPath)` | `(token, tier, grade, logPath, lgg?)` | `argc<5` ⇒ 中性 |
| `gradeRgba8` | `(buf, w, h, grade)` | `(buf, w, h, grade, lgg?)` | `argc<5` ⇒ 中性 |

`read_lgg()` 对「不是数组 / 长度 < 9 / 元素非 number」一律 `return false` 并**不动** `Grade`（不半途改一半字段）。`LGG_KEYS` 顺序 = native 下标，单测用正则对拍 `std::clamp(v[c])` / `std::clamp(v[3 + c])` / `std::clamp(v[6 + c])` 与 `n < 9` 三行源码。

三处状态同步：`Snapshot.lgg`（`stateSnapshot()` / `applySnapshot()`）、`UndoLayer='grade'`（`runGradeCommit()` 用 `sameGrade() && sameLgg()` 去重，一次提交一笔历史）、`Recipe.lgg?`（`createProject` / `saveRecipe` 写 `parseLgg()`；旧配方缺字段 → `parseLgg(undefined)` → 中性）。

**超出任务书字面白名单但必需的四个文件**（任务 ③ 要求改 NAPI 与三处同步）：`app/entry/src/main/cpp/napi_init.cpp`、`app/entry/src/main/cpp/types/liblatent/Index.d.ts`、`services/engineService.ets`、`services/projectStore.ets`。`engine-ohos/upstream/**` 零改动（未 `--rebuild-engine`），`components/**`、`pages/MainPage|S6|S7`、`model/geometryParams.ets` 未触碰。

## §4 UI

- chip 行 9 颗：`温度 色调 对比 亮度 饱和 鲜艳度 | Lift Gamma Gain`（`GRADE_DECK_LABELS = GRADE_LABELS.concat(LGG_CHIP_LABELS)`，`deckIcon()` 给三组各配一个 `sys.symbol`）。
- 选中组 chip → 参数区顶部 16vp：`提升 · R/G/B`（`lggGroupName()`） + 右对齐 accent「重置本组」（`resetLggGroup()`，按下即提交）；下方一行三支 compact `PrintSlider`（`labelOverride` = `R`/`G`/`B`，外层 `Column().layoutWeight(1)`，`showHelp:false`）。
- 总高 16 + 2 + 60 = **78 ≤ `DECK_PARAMS_H` 84**，参数区高度常量一个没动。
- 取舍：三支并排 ⇒ 每支 ~100 vp，标尺可见段 ~33 vp（`±` 各占 34 vp）。精调走 `±`/双击复位；组 chip 文字用 accent 色表示「该组非中性」。
- 实测截图：`qa_tmp/v380-lgg-preview.jpeg`（Lift 组 R +100 / B −100，mock 预览右半「成品」明显偏暖红，左半「原图」冷蓝）、`qa_tmp/v380-gamma.jpeg`（`伽马 · R/G/B` + Gamma chip 白圈）。

## §5 A1 / A3 / A6 证据

**A1（零调色逐字节相同）** 宿主 `test_lgg()` 三条对照 `cmp` 全部 **198404 B**：渐变帧 257×193（stride 272）、随机帧、以及 **LGG 显式传九参数但全中性**。后者证明「传了等于没传」也走整数路径（`g.enabled == false`）。

**A3（预览与导出一致）**
- 设备侧：导出 `分享 · 3400 长边` → 保存成功，日志
  `export: start tier=preview engine=preview mock=1 gallery=1 quality=95 upscale=3400 canvas=900x600 live=900x600` → `export: mock upscale 900x600 → 3400x2267` → `export: OK … ms=773 bytes=375478 3400x2267`。即导出**就是放大已调色的预览帧**（同一 `Grade`、同一 lgg 数组、同一次 `rgba16_to_rgba8`）。
- 像素判据：`qa_tmp/a3_check.cpp`（同一源帧 + 同一 LGG：`lift R +0.25 / B −0.25 / gamma G 1.2 / gain R 1.15`，900×600 预览 vs 导出尺寸，双双框缩到 450×300）：

| 导出尺寸 | \|Δmean\| max | \|Δsd\| max | 判据 ≤1/255 |
|---|---|---|---|
| 1600×1067 | 0.1177 | 0.1106 | **OK** |
| 3400×2267 | 0.0381 | 0.0154 | **OK** |

（`|Δpx|` max 16/34 是最近邻上采样的重采样相位差，不是调色差。）

**A6（撤销不调引擎）** 设备上 Lift R→+100、B→−100（两笔 `reason=grade`，`lgg=[0.25,0,-0.25,1,1,1,1,1,1]`），再撤销：

```
[750233] undo: request stack=15
[750235] undo: grade 调色
[750605] graded: reason=undo mock=1 900x600 grade_ms=366 enabled=1 lgg=[0.25,0,0,1,1,1,1,1,1]
```

`grep -c set_params latent.log` = **0**（整场 15 笔调色提交 + 1 笔撤销全为 0）。

**附带证据（持久化）**：改完 LGG 后 `Back` 退出编辑页、再点项目卡进入，Lift 组读数仍是 `R 100 / G 0 / B −100` ⇒ `Recipe.lgg` 落盘 + 读回正确。

## §6 单测与门禁

| 门禁 | 命令 | 结果 |
|---|---|---|
| LGG 单测 | `engine-ohos/tests/arkts/gradeParams.test.mjs` | **40 passed, 0 failed**（原 23 + 17） |
| ArkTS 全量 | `bash engine-ohos/tests/arkts/run.sh` | **exit 0** |
| 核测 | `bash engine-ohos/tests/grade_kernel/run.sh` | **43 passed, 0 failed / ALL OK (grade_kernel)** |
| 构建（arm64 签名） | `bash engine-ohos/scripts/build-hap.sh --app` | **exit 0** |
| 构建（x86_64） | `… --abi x86_64 --no-sign` + 签名 | **exit 0** |
| 发版校验 | `bash engine-ohos/scripts/verify-release.sh engine-ohos/dist/LATENT-v0.38.0-arm64-sign.hap` | **RESULT: PASS** |
| 不可见字符 | `python engine-ohos/scripts/check-invisibles.py .` | **exit 0**（0 处） |
| FR 对照表 | `python engine-ohos/scripts/check-fr-table.py` | **128 引用 / 0 问题** |
| 版本号 | `app/AppScope/app.json5` | `versionCode 3800` / `versionName "0.38.0"` |
| 文档 | `doc/00-…md` 版本行 + v0.38.0 条目；`doc/05-开发文档/100-Sprint B2-1-LGG.md` | 已写 |

新增 LGG 用例（17 条）：中性 / `lggToArray` = `[0,0,0,1,1,1,1,1,1]` / `neutralLggArray` 一致 / 9 支互不串 / UI↔native 往返 9×5 刻度 / 换算方向（`liftR +100 = 0.25`、`gammaR −100 = 0.5`、`gammaB 50 = 1.4142`）/ 夹取（lift ±0.25、gamma & gain 0.5…2.0、NaN → 中性）/ `parseLgg` 的 null·undefined·`{}`·脏值 / `lggJson` 只写非中性键 / `sameLgg` 容差 / 分组与 `resetLggGroup` / `LGG_SPECS` 9 条 / `LGG_KEYS` 顺序 / 与 `napi_init.cpp` 三条 `std::clamp` 及 `n < 9` 的对拍 / `grade_kernel.h` 三行默认值。

## §7 未验证

1. **真机未验**（arm64 设备侧）：模拟器无 Vulkan，走 `mockFrame` → `gradeRgba8`；`liblatent.so` 的 `read_lgg → tone_at` 只在宿主 x86_64 执行过（同一头文件、同一 `-O2`），arm64 上未跑。
2. **导出文件读回**：`file://media/Photo/…` 在模拟器上 shell 无权读（`/storage/media/100` permission denied，无 root），所以 A3 用「日志 + 宿主代理」而不是直接比对导出文件像素。
3. **模拟器 chip 行 hit-test**：横滚后右端两颗（Gamma / Gain）点不动，先点一颗能吃的 chip（触发重排）再点即可。`dumpLayout` 坐标正确，属 ArkUI `Scroll` 横滚后命中区未刷新，本轮不改组件层。
4. **三支并排标尺变窄**（可见段 ~33 vp），真机观感待判断；若要「一组一页」需改 `DECK_PARAMS_H` 预算。
5. 3400 档 153.1 ms 为宿主数值，设备（arm64）耗时未测。

---

## 摘要（14 行）

1. v0.38.0 / 3800：LGG 三色轮（Lift / Gamma / Gain）落地，曲线与 HSL 未碰。
2. 9 参数 = 3 段 × 3 通道，`lift ±0.25`、`gamma/gain 0.5…2.0`，UI 软化 −100…100。
3. 折表：LGG 三行写进 `tone_at()`，`make_lut()` 一起算进原 3×4096 表 ⇒ 每像素仍一次采样。
4. 建表 0.69 → 1.22 ms（+0.53 ms）；1600×1067 33.6 ms、3400×2267 153.1 ms（目标 45/200）。
5. NAPI 只加末尾可选参，旧调用（只传 6 数）零成本兼容。
6. `Snapshot.lgg` / `UndoLayer='grade'` / `Recipe.lgg?` 三处同步，旧配方缺字段读中性。
7. UI：chip 行 6 基础 + 3 组，选中组 →「重置本组」+ 三支 R/G/B compact 滑杆（78 ≤ 84）。
8. A1：三条中性对照 `cmp` 均 198404 B（含「显式传全中性 LGG」）。
9. A3：导出 = 放大的预览帧（日志 `engine=preview` + `upscale 3400`），`|Δmean| ≤ 0.118`、`|Δsd| ≤ 0.111`（判据 1/255）。
10. A6：纯 LGG 改动撤销 = `undo: grade 调色` + `graded: reason=undo`，`grep -c set_params` = 0。
11. 单测 `gradeParams` 40 passed、核测 43 passed、`run.sh` exit 0。
12. 门禁：arm64 签名包 27,451,244 B `7134f686`，`verify-release.sh` PASS；`check-invisibles` exit 0；`check-fr-table` 0 问题。
13. 文档：`doc/00` 升 v0.38.0 + 版本条目；新增 `doc/05-开发文档/100-Sprint B2-1-LGG.md`。
14. 未验证：真机（arm64 设备）未跑、导出文件因沙箱权限未读回、模拟器 chip 行横滚后命中区不刷新、3400 档设备耗时。
