# 100 · Sprint B2-1 — LGG 三色轮（Lift / Gamma / Gain）

> 版本：**v0.38.0（versionCode 3800）** · 2026-11-06
> 对应 FR：调色层 LGG 三色轮（Sprint B2 的第一半；曲线与 HSL **本轮不做**）
> 设计依据：`design/15-Sprint B-调色层与几何.md` §B2（LGG = Lift/Gamma/Gain 三色轮）
> 锚点：**A1**（零调色逐字节相同）、**A3**（预览与导出一致）、**A6**（撤销不调引擎）
> 引擎侧只读：`engine-ohos/upstream/**` 本轮**零改动**（未 `--rebuild-engine`）

---

## 1. 这一轮到底接了什么

v0.35.0 的调色层只有六支全局滑杆（温度 / 色调 / 对比 / 亮度 / 饱和 / 鲜艳度）。LGG 是**逐通道**的三段式：`lift`（抬阴影、白点不动）、`gamma`（中间调）、`gain`（乘性增益）。它不是新的六支，而是 3 段 × 3 通道 = **9 个参数**。

| 层 | 文件 | 改了什么 |
|---|---|---|
| 纯函数 | `app/entry/src/main/ets/model/gradeParams.ets` | 新增 `LggParams` / `LGG_KEYS` / `LGG_SPECS` / `neutralLgg()` / `lggToArray()` / `parseLgg()` / `sameLgg()` / `clampLgg()` / `lggValueToUi()` / `lggUiToValue()` / `withLgg()` / `withLggUi()` / `resetLggGroup()` / `isNeutralLgg()` / `lggJson()` / `lggGroupOf()` / `lggSpecsOfGroup()` |
| 核 | `app/entry/src/main/cpp/grade_kernel.h` | `Grade` 加 `lift[3]/gamma[3]/gain[3]`；`Tap` 带上九参数与三个 `do_*` 开关；**折进原来的 3×4096 LUT**（`tone_at()` 末尾四行），内层循环仍然**每像素一次采样** |
| NAPI | `app/entry/src/main/cpp/napi_init.cpp` | `read_lgg()` + `render(...)` / `regrade(...)` / `gradeRgba8(...)` 各加**一个可选末参** `number[9]`；缺参/短数组 = 中性（向后兼容） |
| 桥 | `services/engineService.ets`、`types/liblatent/Index.d.ts` | 三个入口透传第 6/5/5 参 |
| 状态机 | `viewmodels/EditorVM.ets` | `@Trace lgg` + `committedLgg`；`setLggDraft()` / `resetLgg()` / `lggValue()`；`gradeActive()` 让 `enabled` 同时看六支与九参数 |
| 存储 | `services/projectStore.ets` | `Recipe.lgg?: LggParams`（旧配方缺字段 → `parseLgg()` 读成中性） |
| UI | `pages/S2Editor.ets` | 调色页签 chip 行 = 6 基础 + 3 组（`Lift` / `Gamma` / `Gain`）；选中组 → 顶部「重置本组」+ 三支 R/G/B `PrintSlider`（compact） |

---

## 2. 折表决策（为什么是 LUT 而不是后置逐通道）

三条约束决定了顺序：**LGG 必须逐通道**、**必须在量化之前**、**必须还在现有四步 LUT 之后**。

`tone_at(c, t, channel)` 现在的顺序（v0.35.0 的六支一行没动）：

```
c *= gain_six      // 曝光
contrast           // 对比（围绕 kPivot=0.3857）
brightness         // 亮度
c = c + lift[c] * (1 - c)      // ← LGG lift：c=1 时不动，白点保住
c = pow(max(c,0), 1/gamma[c])  // ← LGG gamma
c *= gain_lgg[c]               // ← LGG gain
```

因为 `tone_at()` 是**只依赖输入码值与通道号**的纯函数，它被 `make_lut()` 预先算进 3 张 4096 表里——所以九参数**零运行时成本**，只多 3×4096 次建表。

好处（相对「先查表再逐通道修」的写法）：

1. **一次采样**：内层仍是 `lut.c[c][idx]`，不引入第二次插值、不走 pow；
2. **A1 自动成立**：九参数全中性时 `do_lift/do_gamma/do_gain` 全 false，`tone_at()` 的算术与 v0.37.0 一字不差；
3. **与饱和/鲜艳度的顺序天然正确**：`apply_tone()`（luma → 饱和度 → 鲜艳度）跑在三次查表**之后**，LGG 是逐通道的事，必须先落。

建表代价（宿主 x86_64 `-O2`，`engine-ohos/tests/grade_kernel`）：

| | 建表 20 次取 min |
|---|---|
| 六支 | **0.69 ms** |
| 六支 + LGG | **1.22 ms**（+0.53 ms，≈ 3×4096 次 `pow`） |

整帧（含建表）：1600×1067 **33.6 ms**（六支 37.0 ms，差在噪声内）、3400×2267 **153.1 ms**。目标 1600 档 ≤45 ms / 3400 档 ≤200 ms，均达标。

---

## 3. 参数范围与 UI 软化

| 段 | native | UI（−100…100，step 1） | 换算 |
|---|---|---|---|
| Lift | −0.25 … +0.25 | −100 … 100 | `native = ui × 0.0025` |
| Gamma | 0.5 … 2.0 | −100 … 100 | `native = 2^(ui/100)` |
| Gain | 0.5 … 2.0 | −100 … 100 | `native = 2^(ui/100)` |

- UI 一律整数（`decimals: 0`），换算走上面两式；native 值**量化到 4 位小数**并在解析时吸回 UI 网格，所以 `ui → native → ui` 往返读数不变、序列化稳定。
- `sameLgg()` 容差 `1e-4`（比量化步长 0.0025 / 2^(1/100) 都小一个量级）。
- **三处夹取**：`clampLgg()`（ArkTS 入口）、`read_lgg()`（NAPI，`std::clamp`，越界值就地夹住而不是拒绝整帧）、`tone_at()` 里的 `max(c,0)`（`pow` 负底数保护）。故意重三道：配方是从磁盘读回来的。
- 中性值为 `lift=0 / gamma=1 / gain=1`，与六支的 `0` 不同——所以 `Snapshot` 里 `grade` 与 `lgg` 是**两个字段**，不合并。

---

## 4. ABI 与兼容性

`LGG_KEYS` 的顺序**就是** native 下标，测试里有正则锁死：

```
[ liftR, liftG, liftB, gammaR, gammaG, gammaB, gainR, gainG, gainB ]
   ↑ v[0..2]            ↑ v[3..5]               ↑ v[6..8]
```

NAPI 一律「加一个末尾可选参」，**不改既有位置**：

| 入口 | v0.37.0 | v0.38.0 |
|---|---|---|
| `render` | `(token, tier, reprint, logPath, grade?)` | `(token, tier, reprint, logPath, grade?, lgg?)` |
| `regrade` | `(token, tier, grade, logPath)` | `(token, tier, grade, logPath, lgg?)` |
| `gradeRgba8` | `(buf, w, h, grade)` | `(buf, w, h, grade, lgg?)` |

旧调用（只传 6 个数）→ `argc` 不够 → `read_lgg()` 根本不被调用 → `Grade` 里的 LGG 保持默认中性，`normalise()` 的 `enabled` 判断也不会因为 LGG 而亮起。**向后兼容是零成本的**，没有版本探测。

三处状态同步：

1. `Snapshot.lgg`（`stateSnapshot()` / `applySnapshot()`）；
2. `UndoLayer = 'grade'`（LGG 与六支共用一个 layer，`runGradeCommit()` 用 `sameGrade() && sameLgg()` 去重）；
3. `Recipe.lgg?`（`createProject` / `saveRecipe` 写 `parseLgg()`，`loadRecipe` 读同一条路）。

---

## 5. UI

调色页签的 chip 行从 6 颗变 9 颗：`温度 色调 对比 亮度 饱和 鲜艳度 | Lift Gamma Gain`（分隔不画线，靠组名区分）。选中组 chip 时：

- 参数区顶部一行 16vp：「`提升 · R/G/B`」+ 右对齐 accent 色「重置本组」（`resetLggGroup()`，按下即提交）；
- 下面一行三支 compact `PrintSlider`（`labelOverride` 为 `R`/`G`/`B`，`layoutWeight(1)`，`showHelp: false`）；
- 总高 16 + 2 + 60 = **78 ≤ `DECK_PARAMS_H` 84**，参数区高度常量没动。

**取舍**：三支并排后每支约 100 vp，标尺可见段只剩 ~33 vp（`±` 各占 34 vp）。精调靠 `±` 与双击复位，粗调靠拖动——chip 组切换时 chip 文字用 accent 色标出「这一组非中性」，等于给了一个全局导航。

---

## 6. 锚点证据

### A1（零调色逐字节相同）

宿主 `bash engine-ohos/tests/grade_kernel/run.sh` → `ALL OK (grade_kernel)`，43 passed。其中 `test_lgg()` 的三条中性对照 `cmp` 全是 **198404 B**：

- 渐变帧 257×193（stride 272）
- 随机帧（同尺寸）
- LGG **显式传九参数但全中性**（`lift=[0,0,0] / gamma=[1,1,1] / gain=[1,1,1]`）

后两条是这一轮新增的：证明「传了 LGG 但它等于没传」也走同一条整数路径（`g.enabled == false` 分支）。

### A3（预览与导出一致）

**模拟器实测**：导出下拉 → `分享 · 3400 长边` → 保存成功，日志

```
export: start tier=preview engine=preview mock=1 gallery=1 quality=95 upscale=3400 canvas=900x600 live=900x600
export: mock upscale 900x600 → 3400x2267
export: OK tier=preview via=gallery ms=773 bytes=375478 3400x2267
```

即导出**就是把已调好色的预览帧放大**，两者是同一张像素（同一 `Grade`、同一 LGG 数组、同一次 `rgba16_to_rgba8`）。

**像素判据（宿主代理）**：`qa_tmp/a3_check.cpp` 用同一源帧、同一 LGG（`lift R +0.25 / B −0.25 / gamma G 1.2 / gain R 1.15`），分别按 900×600（预览）与导出尺寸渲染，再双双框式缩到 450×300 比较：

| 导出尺寸 | \|Δmean\| max | \|Δsd\| max | 判据（≤1/255） |
|---|---|---|---|
| 1600×1067 | 0.1177 | 0.1106 | **OK** |
| 3400×2267 | 0.0381 | 0.0154 | **OK** |

（另报一个 `|Δpx|` max 16/34，那是最近邻上采样与重采样网格的相位差，不是调色差；A3 的判据是均值/标准差。）

### A6（撤销不调引擎）

模拟器上把 Lift R 拖到 +100、B 拖到 −100（两次 `reason=grade` 提交，日志 `lgg=[0.25,0,-0.25,1,1,1,1,1,1]`），再点撤销：

```
[750233] undo: request stack=15
[750235] undo: grade 调色
[750605] graded: reason=undo mock=1 900x600 grade_ms=366 enabled=1 lgg=[0.25,0,0,1,1,1,1,1,1]
```

只走 `regrade`（对缓存 16bit 帧重跑核），`grep -c set_params latent.log` = **0**。同一次会话里 15 笔调色提交、1 笔撤销，全程 `set_params` 计数都是 0。

---

## 7. 单测与门禁

| 项 | 结果 |
|---|---|
| `engine-ohos/tests/arkts/gradeParams.test.mjs` | **40 passed, 0 failed**（原 23 + LGG 17：中性 / 边界夹取 / 序列化兼容 / 9 键映射 / `sameLgg` / `LGG_KEYS` 与 `read_lgg()` 下标对拍） |
| `bash engine-ohos/tests/arkts/run.sh` | **exit 0**（5×`ALL OK`，`printui: 25 passed` 等累加全绿） |
| `bash engine-ohos/tests/grade_kernel/run.sh` | **43 passed, 0 failed** · `ALL OK (grade_kernel)` |
| `bash engine-ohos/scripts/build-hap.sh --app` | **exit 0**，`LATENT-v0.38.0-arm64-sign.hap` 27,451,244 B sha256 `7134f686` |
| `bash engine-ohos/scripts/verify-release.sh …-arm64-sign.hap` | **RESULT: PASS**（含权限白名单、arm64 `liblatent.so`、五大符号、27/7/10 材料覆盖、rawfile 引用、签名链） |
| `python engine-ohos/scripts/check-invisibles.py .` | **exit 0**，0 处不可见字符 |
| `python engine-ohos/scripts/check-fr-table.py` | **128 个引用，问题 0 个** |

## 8. 未验证 / 已知

1. **真机未验**：x86_64 模拟器无 Vulkan，走 `mockFrame` 的 `gradeRgba8` 路径；`liblatent.so` 里的 `read_lgg → tone_at` 只在宿主 x86_64 被跑过（同一份头文件），arm64 设备侧未执行。
2. **导出落相册的读回**：`file://media/Photo/...` 在模拟器上 shell 无权读取（`/storage/media/100` 权限拒绝，无 root），所以 A3 的「拿导出文件与预览做像素比对」改成了上面那条**宿主代理 + 日志证据**。
3. **模拟器 chip 行 hit-test 不同步**：横滚之后 chip 行右端两颗（Gamma / Gain）点不动，**先点一颗能吃的 chip（触发重排）再点就好了**。属于 ArkUI `Scroll` 横滚后的命中区刷新问题（`dumpLayout` 里坐标是对的），本轮不改组件层。
4. **三支并排的标尺变窄**（见 §5），真机上要不要改成「一组一页」待观感判断。
