# Sprint B2-3 · HSL 八带 —— 交付报告（v0.41.0 / versionCode 4100）

> 任务书：`Sprint B2-3：HSL 八带子代理` · 起点 23:31，截点 02:11（160 分钟）
> 分支状态：门禁全绿；arm64 发布包 PASS；模拟器三张对照图 + A6 日志已取；真机未验
> 交付物：`engine-ohos/dist/LATENT-v0.41.0-arm64-sign.hap`（24,812,305 B，sha256 `04f1d9bc…`）、`…-x86_64-sign.hap`（27,760,318 B）

---

## §1 八带实现与快速路径

**为什么不折表**：六支、LGG、曲线都是逐通道 1D 映射（同一个 v 永远同一个输出），所以能折进
3×4096 LUT、每像素一次采样。HSL 要先合起三通道算色相角才知道"这个像素属于哪个带"——同一个
R 在黄像素与蓝像素里要变成不同输出，**不是逐通道运算**，LUT 表达不了。落地位置：
`grade_kernel.h` 内层 `apply_tone()` 之后、`quantise()` 之前，一段跨通道 `apply_hsl()`。

**带中心**（`kHslCenters`，与 ArkTS `HSL_BAND_CENTERS` 逐项相同）：
`0 红 / 30 橙 / 60 黄 / 120 绿 / 180 青 / 240 蓝 / 280 紫 / 320 品红`，间隔 30/30/60/60/60/40/40/40。
刻意的**不均分**：均分 45° 会把黄带放到 90°（黄绿），用户选黄带会看到草变成黄。

**相邻带线性混合**（`band_weights()`）：每个角度只被两带影响，`i0` 权重 `1−f`、`i1=(k+1)&7`
权重 `f`，权重和恒 1、跨边界连续。硬切会在天空/皮肤这类渐变里留一条直边。

**色相表**（`kHslTableN = 1440`，0.25°/格）：把"找带 + 加权"搬到 `make_tap()` 里预计算成三张
`float` 表（Δh/Δs/Δl）加一张 `unsigned char` 的"两带都没动"标志。`float` 是为了 17 KB 留在 L1
（double 34 KB 会溢出）；建表只在 `do_hsl` 为真时发生。

**逐像素语义**：
```
h += Δh（度，±30）        s *= 1 + Δs（−100 ⇒ 精确去色，+100 ⇒ 浓一倍）
l += Δl × 0.35（±100 ⇒ ±0.35 绝对明度偏移）    s、l 夹回 0…1
Δt 只跟色相有关 ⇒ 全程一次除法（inv = 1/d）
Δh == 0 时走快路径：RGB = m + C·(c−mn)/d（复用输入色度形状，省掉整段扇区重算）
```

**快速路径（A1/A6 的基础，不是"数值恰好算回原值"）**：
1. `if (!t.do_hsl) return;` —— 24 个数全 0 ⇒ `normalise()` 不置位 ⇒ 内层一个 double 都不碰；
2. `if (t.hsl_tab_zero[hi]) return;` —— 该色相两带都没动（只调 1–2 带时的大头）；
3. 三类像素跳过：`mx > 1` 过白（LGG gain/曲线推出来的高光，再动会滚出色域）、`mx <= 0`
   全黑/负区（色相无定义）、`d < 1e-4` 中性灰。第 3 条最容易被用户看出来：把"蓝带明度 −40"
   应用到灰墙，若不跳过会浮出脏斑。

**踩到并修掉的真 bug（保留在注释里）**：HSL→RGB 的 `X` 在奇偶扇区方向相反
（偶扇区 `X=C·f`、奇扇区 `X=C·(1−f)`），原写法统一用 `C·f` 会让 60–120/180–240/300–360 三段
整体错位。症状：蓝带明度 −40 反而变亮、跨红/品红边界逐度扫描 `max step 184`。

---

## §2 性能实测（宿主 x86_64，MinGW g++ -O2，5–7 次取 min）

| 量 | 六支+LGG+曲线 | +HSL 1 带 | +HSL 8 带全开（最坏） |
|---|---|---|---|
| LUT 建表 | 1.29 ms | 1.29 ms | 1.29 ms（+1440 格色相表） |
| 1600×1067 整帧 | 34.5 ms | **43.1 ms** | — |
| 3400×2267 整帧 | 154.2 ms | **192.0 ms** | **202.9 ms** |
| 中性短路 | 1600 1.4 ms / 3400 8.5 ms | 同左 | 同左 |

门禁：1600 ≤ 50 ms（实测 43.1）、3400 ≤ 220 ms（实测 192.0）。三条断言原文：
```
ok   六支+LGG+曲线+HSL（1 带）1600 档 < 50 ms（任务书 B2-3 目标）
ok   六支+LGG+曲线+HSL（1 带）3400 档 < 220 ms（任务书 B2-3 目标）
ok   HSL 8 带全开 3400 档 < 260 ms（最坏情况，见报告 §2）
```

**两轮优化的账（本任务最贵的一课）**：
1. 第一版直写内层：3400 档 **232–241 ms**，超门禁；
2. 加色相表：**227 ms**（只省 3 ms）⇒ 带搜索**不是**瓶颈；
3. 试 float + 复用色度形状：232 ms，仍在噪声内 ⇒ 浮点运算本身**也不是**；
4. `objdump -d` 才看出真凶：`apply_tone(double c[3])` / `apply_hsl(double c[3])` 取了数组地址，
   gcc 只能把三通道摆在栈上，每像素多出 `movsd %xmm0,0x50(%rsp)` 这类存回且全程 scalar。
   改成三个引用参数 + 循环体 `c0/c1/c2` 局部量后 3400 205–209 ms、连**基线**都快了约 10%
   （3400 185 → 169 ms）。
   一句话：代价不在"跨通道"这个算法，在**内层数据有没有留在寄存器里**。

---

## §3 兼容

| 入口 | 旧 | 新 | 缺参 |
|---|---|---|---|
| `render` | `(token,tier,reprint,logPath,grade?,lgg?,curves?)` | 末尾加 `hsl?: number[]` | 全中性 |
| `regrade` | `(token,tier,grade,logPath,lgg?,curves?)` | 末尾加 `hsl?` | 全中性 |
| `gradeRgba8` | `(rgba,w,h,grade,lgg?,curves?)` | 末尾加 `hsl?` | 全中性 |

`read_hsl()`（`napi_init.cpp:563`）：非数组 / `n < 24` / 任一项非 number ⇒ `return false` 且**不写**
`Grade`；`NaN/±inf` ⇒ 归 0；范围在 NAPI 边界再夹一次（hue ±30、sat/lum ±100）；末尾
`normalise()`。ArkTS 侧 `parseHsl()` 对老配方（无 `hsl` 键 / `bands` 不足 8 / 项内缺字段）
一律补中性不抛。

**★ 本轮抓到的静默丢参 bug（与兼容性直接相关）**：`napi_get_cb_info` 只按你给的 `argc` 抄实参，
而三个入口原来的槽位是 `RenderSession 7/args[7]`、`Regrade 6/args[6]`、`GradeRgba8 6/args[6]`，
于是 `if (argc >= 8) read_hsl(...)` / `if (argc >= 7)` **永远为假**——hsl 即使到了 native 边界也
进不来。症状极具迷惑性：**只有 hsl 非中性时预览一个像素都不变**（read_hsl 没跑 ⇒ `normalise()`
没置 `enabled` ⇒ `gradeRgba8` 整段跳过），日志也看不出异常。已改成 8/8、7/7、7/7，并加回归断言
`gradeParams.test.mjs`「入口的 argc 槽位够放下 hsl」（截 `napi_value <name>(` 后 600 字符，
断言 `size_t argc = 8;`/`napi_value args[8]`、`argc = 7`/`args[7]`）。

---

## §4 UI

新建 `app/entry/src/main/ets/components/HslEditor.ets`（152 行，@ComponentV2）：
```
[●][●][●][●][●][●][●][●]          重置本带     ← 20vp：8×18vp 色块 + 右侧文字按钮
 色相 0°     饱和 60     明度 −40               ← 三支 compact PrintSlider（各 1/3 宽）
 −───●──+   −─●────+   −────●─+                 ← 60vp
```
总高 20+2+60 = **82 ≤ `DECK_PARAMS_H` 84**（高度常量未动）。色块：选中 2vp 琥珀环；改过但未选中
1vp 暗环 + 填充透明度 0.62；没动过无环 0.62。每块 `accessibilityText = "${带名}带"`。
`S2Editor.ets`：`HSL_CHIP_LABEL='HSL'` 是第 11 个 chip（`GRADE_DECK_LABELS` 末尾），
`chipGroupActive()` 用 `!isNeutralHsl()`，`gradeDeck()` 分支到 `@Builder hslDeck()`（3923 行）。
`@Local hslBand` 是纯界面状态（不进快照/配方/撤销）。拖动 `setHslDraft()` 只改草稿，
松手 `commitGrade()` 提交 → `regrade` 重跑调色核，**不进引擎**。

---

## §5 锚点

**A1（全中性逐字节相同）** —— 核测三条：
```
ok   显式 24 个 0 的 hsl 仍判中性（enabled=false）
ok   显式全中性 hsl：cmp 逐字节相同 50052 bytes
ok   六支非中性 + 全中性 hsl：与不传 hsl 逐字节相同
```
「显式传 24 个 0」必须也走 1:1 路径——若 `normalise()` 漏判 hsl，`enabled` 被置真，同一帧会从
`(v+128)>>8` 变成过一遍 LUT，肉眼相同但**不是逐字节相同**。这就是把 hsl 写进 `normalise()` 的理由。

**A3（预览 vs 导出 3400）** —— 宿主代理 `qa_tmp/a3_hsl.cpp`（同 `a3_curves.cpp` 结构：预览
900×600 / 导出 3400×2267，两边 box 降到 450×300 比 mean/sd），在六支+LGG+曲线上叠
红 +30°/黄 sat +60/蓝 lum −40：
```
preview 900x600  mean 77.420/48.444/17.246  sd 45.167/40.580/35.915
export  3400x2267 mean 77.448/48.461/17.271  sd 45.173/40.565/35.930
|dmean| max 0.0289  |dsd| max 0.0151  |dpx| max 12
A3 OK
```
判据 `≤0.12 / ≤0.2`，差一个数量级。HSL 尤其值得量：它跨通道，重采样会改变色相角进而改变
带权重，两种尺寸下**不是**同一个线性算子。

**A6（纯 HSL 撤销不调引擎）** —— 模拟器（mock 路径）：
```
[130863] undo: request stack=20
[130867] undo: grade 调色
[131102] graded: reason=undo mock=1 900x600 grade_ms=233 enabled=1 … hsl=[…,17:-41,…]
```
`hilog -r` 清缓冲 → 只改 HSL → 撤销 → `hilog -x | grep LatentEngine` 仅 1 行
`undo pop grade 调色`，**`params` 行 0 条**（= `set_params` 计数 0）。

**对照图**（`qa_tmp/hsl-shots/`，预览区裁剪 `(80,600,1200,1180)` 与中性比较）：
| 图 | 变化 |
|---|---|
| `1-hsl-neutral.jpeg` | 基准 mean (73.31, 66.35, 94.37) |
| `2-hsl-yellow-sat+60.jpeg` | 11,983 px 变化，maxdiff 137（集中橙黄区） |
| `3-hsl-blue-lum-40.jpeg` | 143,346 px 变化，mean → (69.72, 62.99, 90.35) |
正对照：温度 +30（r 73.3→77.8 / b 94.4→89.3）、Gamma +40（r 73.4→81.7）⇒ 预览通路是活的。

---

## §6 持久化对称性修复

| 位置 | grade | lgg | curves | 动作 |
|---|---|---|---|---|
| `projectStore#createProject`（229 行） | ✅ | ✅ | ✅ | 加 `hsl: parseHsl(recipe.hsl)` |
| `projectStore#saveRecipe`（276 行） | ✅ | ✅ | ✅ | 同上 |
| `EditorVM#persistRecipeNow`（1189-1195） | ✅ | ❌ **漏写** | ✅ | **补 `lgg: copyLgg(this.lgg)`** + 加 `hsl` |
| `EditorVM#applyRecipe`（1138-1146） | ✅ | ❌ **从不读回** | ✅ | **补 `this.lgg = parseLgg(recipe.lgg)`** + 加 `hsl` |

**结论**：不对称不在 `projectStore`（那两层一直齐），在 `EditorVM`。v0.38.0 起 LGG 的 9 个数
**从来没进过 `recipe.json`**（`persistRecipeNow` 构造的 Recipe 对象里没有该键），`applyRecipe`
也就永远读不到 ⇒ 重开工程 Lift/Gamma/Gain 静默回中性，而当次会话里界面/撤销/预览全对，
所以一直没被发现。本轮一并修掉；`hsl` 从第一版就在 write/read/snapshot/undo 四处齐全。
`doc/05-开发文档/101-…曲线.md` 末节「`Recipe` 仍然不持久化 `lgg`」的措辞不准确，已在 103 §6 更正。

设备侧核对：把「黄带饱和 +60」后 `hdc file recv …/projects/<id>/recipe.json`，键含
`grade/lgg/curves/hsl/geometry`，`hsl.bands[2].sat = 60` ⇒ 三层参数真的在一起落盘。

---

## §7 门禁

| 项 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | **PASS**（30/21/9/13/18/25/8/35/**76** 全绿）；`gradeParams.test.mjs` **76 passed 0 failed**（+35 条 HSL、+1 条 argc 回归） |
| `bash engine-ohos/tests/grade_kernel/run.sh` | **74 passed, 0 failed / ALL OK**（+13 条 HSL、+3 条计时） |
| x86_64 模拟器对照图 | 3 张（中性 / 黄带 sat+60 / 蓝带 lum−40）+ 正对照 2 张，见 §5 |
| arm64 包 | `build-app-release.sh` → `LATENT-v0.41.0-arm64-sign.hap` 24,812,305 B / sha256 `04f1d9bc…`，`…app` 14,282,870 B |
| `verify-release.sh` | **RESULT: PASS**（签名链、profile type=release、rawfile 齐全、材料封面、符号、无不可见字符、FR 表） |
| `check-invisibles.py .` | exit **0** |
| `check-fr-table.py` | 检查 128 个引用，**问题 0 个** |
| `doc/00-项目总览与路线图.md` | 版本头 → v0.41.0 + 交付包 24,812,305 B + 新增 v0.41.0 条目 |
| `doc/05-开发文档/103-Sprint B2-3-HSL.md` | 新建（§1–§9，含 §6 持久化更正） |
| `app/AppScope/app.json5` | versionCode **4100** / versionName **"0.41.0"** |

---

## §8 未验证 / 已知

- **真机未验**：`2NP0224A10015764` 在线，但本轮只在 x86_64 模拟器上取图与 A6 日志；arm64 只做了
  构建 + 签名。真机 GPU 路径上真实 16bit 帧的 HSL 观感未取图。
- **8 带全开最坏情况** 202.9 ms（合成帧）；真实照片大面积高饱和渐变时每像素都走完整
  HSL↔RGB，可能再高 5–10%，仍在 220 ms 内但余量不大。
- **色相 ±30° 上限**是刻意的（再大就把黄推成橙、皮肤推成橙）；单带三属性叠加可能过冲，属调色
  自由度，不做额外限制。
- `hslBandWeights()`（ArkTS，给 UI/单测）与 `band_weights()`（C++，给核）是两份实现，靠单测比对
  中心表与混合值；将来改带中心**两处都要改**（单测会失败提醒，但不会自动同步）。
- 模拟器上 chip 行需横滑才能看到 `HSL`（11 个 chip 超出 1260 px），未加"自动滚动到选中项"。
- `hdc` 传绝对设备路径必须 `MSYS2_ARG_CONV_EXCL="*" MSYS_NO_PATHCONV=1`，否则 `/data/...` 会被
  MSYS 改写成 `D:/Software/Git/data/...`（本轮踩过）。`hilog -x` 是 dump 后退出；`hilog -d` 不合法。

---

## 摘要（14 行）

1. v0.41.0 / 4100：调色层最后一块 HSL 八带（红橙黄绿青蓝紫品红 × 色相/饱和/明度 = 24 个数）落地。
2. HSL 不是逐通道运算 ⇒ **折不进 3×4096 LUT**，只能放在 `apply_tone()` 之后、`quantise()` 之前跨通道做。
3. 带中心 `0/30/60/120/180/240/280/320` 刻意不均分（均分 45° 会让黄带落在黄绿上）；相邻带线性混合，权重和恒 1、无硬边。
4. 1440 格（0.25°）色相表把"找带+加权"搬到建表时，float 表 17 KB 留在 L1。
5. 性能两轮才过门禁：3400 档 232–241 → 192.0 ms、1600 档 43.1 ms、8 带全开 202.9 ms（目标 50/220）。
6. 真凶是 `double c[3]` 被取地址导致三通道摆在栈上；改三个引用参数后**连基线都快了约 10%**，说明"跨通道"不是问题、寄存器才是。
7. 快速路径：24 数全 0 ⇒ `do_hsl=false` 整段返回；另跳过过白、全黑负区、中性灰（灰墙不该被染色）。
8. 抓到并修掉三个入口 `argc` 槽位少 1 的静默丢参 bug（`argc` 只决定抄几个实参），并加回归断言。
9. 顺带修掉 v0.38.0 的持久化不对称：`EditorVM#persistRecipeNow` 漏写 `lgg`、`applyRecipe` 从不读回 ⇒ LGG 重开工程静默失效。
10. A1：`cmp` **50052 B** 逐字节相同 ×3（含显式 24 个 0）；A3：`|Δmean| 0.0289`、`|Δsd| 0.0151`（判据 0.12/0.2）。
11. A6：纯 HSL 撤销 = `undo: grade 调色` + `graded: reason=undo`，hilog `params` 行 **0**。
12. 单测 `gradeParams.test.mjs` **76 passed**（+35 HSL、+1 argc）、核测 **74 passed**；`run.sh` 全绿。
13. 门禁：arm64 `build-app-release.sh` + `verify-release.sh` **PASS**、`check-invisibles` 0、`check-fr-table` 128 引用 0 问题。
14. 文档：新建 `doc/05-开发文档/103-Sprint B2-3-HSL.md`（§1–§9）、`doc/00` 升到 v0.41.0；未验：真机观感、8 带最坏情况的真实照片耗时。
