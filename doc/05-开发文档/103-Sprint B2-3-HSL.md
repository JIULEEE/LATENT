# 103 · Sprint B2-3 — HSL 八带（红橙黄绿青蓝紫品红 × 色相/饱和/明度）

> 版本：**v0.41.0（versionCode 4100）** · 2026-11-07
> 对应 FR：调色层 HSL 八带（Sprint B2 的第三半，B2 至此收口）
> 设计依据：`design/15-Sprint B-调色层与几何.md` §B2（HSL = 八带 × 三属性 = 24 个数）
> 锚点：**A1**（全中性逐字节相同）、**A3**（预览 vs 导出 3400 一致）、**A6**（撤销不调引擎）
> 引擎侧只读：`engine-ohos/upstream/**` 本轮**零改动**（未 `--rebuild-engine`）

---

## 1. 这一轮到底接了什么

v0.35.0 的六支全局滑杆、v0.38.0 的 LGG、v0.39.0 的曲线，全部是**逐通道**运算——同一个
输入值永远得到同一个输出值，所以三者都能折进那张 3×4096 LUT，内层每像素只采样一次。

HSL **不是**逐通道：要先把三通道合起来算色相角，才知道这个像素属于哪个带，改完再拆回 RGB。
同一个 R 值，在黄像素里和在蓝像素里要变成不同的输出。**它折不进 LUT**，只能放在
`apply_tone()` 之后、`quantise()` 之前，做一段跨通道循环——这也是本任务与 B2-1/B2-2 的
根本区别，性能账要重算。

| 层 | 文件 | 改了什么 |
|---|---|---|
| 纯函数 | `app/entry/src/main/ets/model/gradeParams.ets` | `HSL_BAND_COUNT=8` / `HSL_BAND_KEYS` / `HSL_BAND_LABELS`（红橙黄绿青蓝紫品红）/ `HSL_BAND_CENTERS` / `HSL_BAND_SWATCH` / `HSL_HUE_LIMIT=30` / `HslAttr` / `HslBandParams` / `HslParams` / `HSL_SPECS` / `neutralHsl()` / `clampHsl()` / `withHslBand()` / `resetHslBand()` / `isNeutralHsl()` / `sameHsl()` / `hslToArray()` / `parseHsl()` / `hslBandWeights()`（940–1230 行） |
| 核 | `app/entry/src/main/cpp/grade_kernel.h` | `Grade` 加 `hsl[8][3]`；`Tap` 加 8 带 Δh/Δs/Δl + `do_hsl` + **色相表**（`kHslTableN=1440`，0.25°/格）；`detail::band_weights()` 找相邻两带；`detail::apply_hsl()` 跨通道施加；`normalise()` 把 hsl 也算进 `enabled` |
| NAPI | `app/entry/src/main/cpp/napi_init.cpp` | `read_hsl()`（563 行）/ `hsl_on()`（590 行）；`render`/`regrade`/`gradeRgba8` 各加**一个可选末参** `number[24]`；日志与 JSON 回填 `hsl=[…]` / `hsl_enabled`；**顺带修掉三个入口 `argc` 槽位少 1 的静默丢参 bug**（见 §3） |
| 桥 | `services/engineService.ets`、`types/liblatent/Index.d.ts` | 三个入口透传第 8/7/7 参（缺省空数组） |
| 状态机 | `viewmodels/EditorVM.ets` | `@Trace hsl` + `committedHsl`；`hslValue()` / `setHslDraft()` / `resetHsl()`（2055–2072）；`gradeActive()` 四条件；`Snapshot.hsl` / `stateSnapshot()` / `applySnapshot()` / `regradeLive()` / 导出全带上 |
| 存储 | `services/projectStore.ets` | `Recipe.hsl?: HslParams`（73 行注释 + 229 行 `createProject`、`saveRecipe`）；**顺带补掉 v0.38.0 起 lgg 的持久化不对称**（§6） |
| 控件 | `components/HslEditor.ets`（新，152 行） | 8 个色块（选中琥珀环、改过的带降透明度不降环）+ 三支 compact `PrintSlider` + 「重置本带」，总高 82 ≤ `DECK_PARAMS_H` 84 |
| UI | `pages/S2Editor.ets` | 调色页签 chip 行第 11 个 `HSL`；选中后参数区换成 HSL 面板；带动只 draft、松手才提交 |

---

## 2. 八带实现与快速路径

### 2.1 带中心：不是均分 45°

```
红 0° · 橙 30° · 黄 60° · 绿 120° · 青 180° · 蓝 240° · 紫 280° · 品红 320°
```

间隔 30/30/60/60/60/40/40/40。均分 45° 会把「黄带」放到 90°（黄绿），用户选黄带却看见草变黄——
带中心必须落在**色彩学上真实的色相位置**上。这张表与 ArkTS 的 `HSL_BAND_CENTERS` 逐项相同，
`gradeParams.test.mjs` 有一处断言直接比对两边（防止 UI 色块与核错位）。

### 2.2 相邻带线性混合（不做硬边）

```cpp
inline void band_weights(double h, int* i0, int* i1, double* f) {
    int k = 7;
    for (int i = 0; i < 7; ++i) { if (h < kHslCenters[i + 1]) { k = i; break; } }
    const double lo = kHslCenters[k];
    const double hi = (k == 7) ? 360.0 : kHslCenters[k + 1];
    *i0 = k; *i1 = (k + 1) & 7; *f = (h - lo) / (hi - lo);
}
```

每个角度只被**两带**影响、权重和恒 1、跨带边界连续。硬切会在渐变里留一条直边——八带的
相邻段在真实照片里几乎都有渐变（天空、皮肤），这是必须的，不是打磨。

### 2.3 色相表：把「找带 + 加权」搬到建表时

带搜索与加权只跟**色相角**有关，而色相角只有 360° 的取值范围 ⇒ 建表时预计算
`kHslTableN = 1440` 格（0.25°/格）的三张 `float` 表（Δh/Δs/Δl）加一张「两带都没动」的
`unsigned char` 标志：

```cpp
if (t.do_hsl) {
    for (int i = 0; i < kHslTableN; ++i) {
        const double h = (double(i) + 0.5) * (360.0 / double(kHslTableN));
        band_weights(h, &i0, &i1, &f);
        t.hsl_tab_dh[i] = float(t.hsl_dh[i0] * w0 + t.hsl_dh[i1] * f);
        ...
        t.hsl_tab_zero[i] = (t.hsl_zero[i0] && t.hsl_zero[i1]) ? 1u : 0u;
    }
}
```

内层于是只剩「色相 → 下标 → 查三张表」，没有除法、没有循环。**float 而不是 double**：
17 KB 留在 L1，double 会翻到 34 KB 直接溢出一级缓存（实测这一条就值 3–5 ms）。

### 2.4 内层形状与三条跳过规则

```cpp
inline void apply_hsl(double& cr, double& cg, double& cb, const Tap& t) {
    if (!t.do_hsl) return;                      // 全中性：一个 double 都不碰（A1）
    const double mx = std::max({cr,cg,cb}), mn = std::min({cr,cg,cb});
    if (mx > 1.0 || mx <= 0.0) return;           // 过白 / 全黑负区：色相无意义
    const double d = mx - mn;
    if (d < 1e-4) return;                        // 中性灰：不该被某个带染色
    const double inv = 1.0 / d;                  // 全程只做一次除法
    ...
    if (t.hsl_tab_zero[hi]) return;              // 这个色相两带都没动：原样放过
```

三条跳过都不是偷懒：过白像素（LGG gain / 曲线推出来的高光）已经被 `quantise` 饱和，再动只会
滚出色域；灰墙没有色相，若强行按带染色，用户把「蓝带明度 −40」拖到底会看到墙上浮出脏斑。
只调 1–2 个带时，「两带都没动」的早退是最大的收益——这才是真实使用的常态。

### 2.5 语义与快速路径

- 色相：`h += Δh`（度，±30）；
- 饱和：`s *= 1 + Δs`（−100 ⇒ 该带精确去色，+100 ⇒ 浓一倍）；
- 明度：`l += Δl × 0.35`（±100 对应 ±0.35 的绝对明度偏移）；
- `s`、`l` 夹回 0…1；`Δh == 0` 时走「复用输入色度形状」的快路径（`RGB = m + C·F`，色相不变 ⇒
  `F` 就是输入自己的 `(c−mn)/d`），省掉整段扇区重算——只拉饱和/明度是实际使用的大头。

**快速路径的开关就是 `do_hsl`**：24 个数全 0 ⇒ `normalise()` 不置位 ⇒ 内层那句 `if` 直接返回。
A1 与 A6 都靠它，不是靠「数值恰好算回原值」。

---

## 3. 兼容：三处 `argc` 槽位少 1（本轮抓到的真 bug）

`napi_get_cb_info` **只按你给的 `argc` 抄实参**。三个入口原来的槽位是：

| 入口 | 改前 | 改后 | 后果 |
| --- | --- | --- | --- |
| `RenderSession` | `size_t argc = 7; napi_value args[7]` | `8 / args[8]` | `args[7]` 越界可读，`if (argc >= 8)` **永远为假** |
| `Regrade` | `argc = 6; args[6]` | `7 / args[7]` | `if (argc >= 7)` 永远为假 |
| `GradeRgba8` | `argc = 6; args[6]` | `7 / args[7]` | 同上 |

症状极具迷惑性：**只有 hsl 非中性时预览一个像素都不变**——因为 `read_hsl()` 没跑 ⇒
`normalise()` 没把 `enabled` 置真 ⇒ `gradeRgba8` 整段跳过，画面与「什么都没调」完全相同，
日志里也看不出异常。查到它花了半轮（先怀疑过 UI 没有提交、怀疑过 JIT 缓存、最后靠
`hsl=[…]` 日志确认 JS 侧确实把 24 个数送到了 native 边界）。

修法是把槽位加到正确数量并在注释里写明「少写一个的代价是静默丢参」，同时加**回归断言**
（`gradeParams.test.mjs` 的「入口的 argc 槽位够放下 hsl」）：截取 `napi_value <name>(` 之后
600 字符，断言 `size_t argc = 8;` / `napi_value args[8]`（Render）与 `argc = 7` / `args[7]`
（Regrade、GradeRgba8）。这类错误编译器不管、单测不管、宿主测试也不管，只能这么钉。

### 3.1 参数兼容

| 入口 | 旧签名 | 新签名 | 缺参行为 |
|---|---|---|---|
| `render` | `(token, tier, reprint, logPath, grade?, lgg?, curves?)` | 末尾加 `hsl?: number[]` | 缺/短/含非 number ⇒ 全中性（`read_hsl` 返回 false，不写 `Grade`） |
| `regrade` | `(token, tier, grade, logPath, lgg?, curves?)` | 末尾加 `hsl?` | 同上 |
| `gradeRgba8` | `(rgba, w, h, grade, lgg?, curves?)` | 末尾加 `hsl?` | 同上 |

`parseHsl()` 对老配方（没有 `hsl` 键、`bands` 不足 8 项、项内缺字段）一律补中性、不抛；
`applySnapshot()` 对老快照同理。旧工程打开即中性，行为与 v0.40.0 完全一致。

---

## 4. 性能实测

宿主 x86_64（MinGW g++ 13 `-O2`），1600×1067（live 3:2）与 3400×2267（导出 3:2），
每档 5–7 次取 min，含 3×4096 LUT 建表：

| 量 | 六支+LGG+曲线 | +HSL 1 带 | +HSL 8 带全开（最坏） |
| --- | --- | --- | --- |
| 建表 | 1.29 ms | 1.29 ms | 1.29 ms + 1440 格 |
| 1600 档整帧 | 34.5 ms | **43.1 ms** | — |
| 3400 档整帧 | 154.2 ms | **192.0 ms** | **202.9 ms** |
| 中性短路 | 1600 1.4 ms / 3400 8.5 ms | 同左 | 同左 |

任务书目标（1600 ≤ 50 ms、3400 ≤ 220 ms）满足，8 带全开 202.9 ms 也留在 220 ms 内。

**两轮优化的账要交代清楚**（这是本任务最贵的一课）：

1. 第一版直接把「找带 + 加权 + HSL↔RGB」写进内层：3400 档 **232–241 ms**，超门禁。
2. 上色相表（§2.3）：**227 ms**，只省 3 ms ⇒ **带搜索不是瓶颈**。
3. 试 float 版 + 复用色度形状：232 ms，仍在噪声内 ⇒ **也不是浮点运算本身**。
4. 反汇编（`g++ -O2 -c` + `objdump -d`）才看出真凶：`apply_tone(double c[3])` /
   `apply_hsl(double c[3])` 取了数组地址，gcc 只能把三通道**摆在栈上**，每像素多出
   `movsd %xmm0,0x50(%rsp)` 之类的存回，且全程 scalar 串行。
   改成三个引用参数 `apply_tone(double&, double&, double&)` 并把循环体提到 `c0/c1/c2`
   三个局部量后：**3400 169–175 ms、HSL 205–209 ms、1600 45.7–47.5 ms**——连**基线**
   都一起快了约 10%（3400 185 → 169 ms）。

一句话：HSL 的代价不在「跨通道」这个算法，而在**内层数据有没有留在寄存器里**。

---

## 5. UI

调色页签 chip 行：`饱和 / 鲜艳度 / Lift / Gamma / Gain / 曲线 / HSL / …`（11 个，超出屏宽，
chip 行可横滑）。选中 `HSL` 后参数区（`DECK_PARAMS_H = 84`）换成：

```
[●][●][●][●][●][●][●][●]              重置本带      ← 20vp：8 个 18vp 色块 + 右侧文字按钮
 色相 0°        饱和 60        明度 −40            ← 三支 compact PrintSlider（各占 1/3 宽）
 −────●───+    −──●─────+    −─────●──+            ← 60vp（滑轨 + ±）
```

- 色块：选中的画 2vp 琥珀环；**改过但未选中的**画 1vp 暗琥珀环并把填充透明度降到 0.62
  （一眼看出「哪几个带动过」，不用逐带点开）；没动过的无环、0.62 透明。
- `重置本带` 只清当前带的三支，`tapAllowed()` 300 ms 防连击。
- 拖动 `onDraft → vm.setHslDraft()` 只改草稿；松手 `onCommit → vm.commitGrade()` 提交，
  走 `regrade`（重跑调色核，**不进引擎**）。
- 辅助功能：每个色块的 `accessibilityText` 是「红带 / 橙带 / …」，`dumpLayout` 与自动化都能定位。
- `@Local hslBand` 是纯界面状态（当前选中哪一带），**不进快照、不进配方、不进撤销**——
  撤销一次不该把面板的选中带也一起改掉。

---

## 6. 持久化对称性：v0.38.0 起 lgg 一直没落盘

任务书要求顺带核对 `Recipe.lgg` / `Recipe.curves` 与 `Recipe.hsl` 是否一致。逐处查完的结论是
**不对称不在 `projectStore`，在 `EditorVM`**：

| 位置 | grade | lgg | curves | 本轮动作 |
| --- | --- | --- | --- | --- |
| `projectStore.ets#createProject` | ✅ | ✅ | ✅ | 加 `hsl: parseHsl(recipe.hsl)` |
| `projectStore.ets#saveRecipe` | ✅ | ✅ | ✅ | 加 `hsl: parseHsl(recipe.hsl)` |
| `EditorVM#persistRecipeNow` | ✅ | ❌ **漏写** | ✅ | **补 `lgg: copyLgg(this.lgg)`** + 加 `hsl` |
| `EditorVM#applyRecipe` | ✅ | ❌ **从不读回** | ✅ | **补 `this.lgg = parseLgg(recipe.lgg)`** + 加 `hsl` |

即：v0.38.0 之后 LGG 的 9 个数**从来没进过 `recipe.json`**（`persistRecipeNow` 构造的 Recipe
对象里没有那个键），`applyRecipe` 也就永远读不到——重开工程 Lift/Gamma/Gain 静默回到中性，
而界面、撤销、预览在当次会话里全都是对的，所以没人发现。v0.41.0 一并修掉，并让 `hsl` 从
第一版起就在 write / read / snapshot / undo 四处齐全（避免重犯）。

`doc/05-开发文档/101-…-曲线.md` 最后一节曾写「`Recipe` 仍然不持久化 `lgg`」——不准确
（`projectStore` 那两层一直是齐的），错的是 `EditorVM` 这一层。此处更正。

设备侧核对：模拟器里把「黄带饱和 +60」之后 `hdc file recv …/projects/<id>/recipe.json`，
键含 `grade / lgg / curves / hsl / geometry`，且 `hsl.bands[2].sat = 60` —— 三层参数现在是真的
一起落盘。

---

## 7. 锚点证据

### A1 · 全中性逐字节相同

核测（`engine-ohos/tests/grade_kernel`）三条：

```
ok   显式 24 个 0 的 hsl 仍判中性（enabled=false）
ok   显式全中性 hsl：cmp 逐字节相同 50052 bytes
ok   六支非中性 + 全中性 hsl：与不传 hsl 逐字节相同
```

「显式传 24 个 0」也必须走 1:1 路径——如果 `normalise()` 漏判 hsl，`enabled` 会被置真，
中性帧就会从「`(v+128)>>8` 直接量化」变成「过一遍 LUT」，虽然肉眼相同但**不是逐字节相同**，
A1 会当场破。这就是把 hsl 写进 `normalise()` 的理由。

### A3 · 预览 vs 导出 3400

宿主代理 `qa_tmp/a3_hsl.cpp`（与 B2-2 的 `a3_curves.cpp` 同构）：同一张合成帧，预览按
900×600 渲染、导出按 3400×2267 渲染，两边都 box 降到 450×300 比 mean/sd（单位 1/255）。
本轮在六支 + LGG + 曲线之上再叠 **红 +30° / 黄 sat +60 / 蓝 lum −40**：

```
preview 900x600  mean 77.420/48.444/17.246  sd 45.167/40.580/35.915
export  3400x2267 mean 77.448/48.461/17.271  sd 45.173/40.565/35.930
|dmean| max 0.0289  |dsd| max 0.0151  |dpx| max 12
A3 OK
```

判据 `|Δmean| ≤ 0.12`、`|Δsd| ≤ 0.2`，实测差一个数量级。HSL 尤其值得量：它是跨通道的，
重采样会改变像素的色相角，进而改变带权重——两种尺寸下**不是**同一个线性算子。

### A6 · 纯 HSL 改动撤销，不调引擎

模拟器（`127.0.0.1:5555`，mock 路径）只改 hsl 再撤销：

```
[130863] undo: request stack=20
[130867] undo: grade 调色
[131102] graded: reason=undo mock=1 900x600 grade_ms=233 enabled=1 …hsl=[0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,-41,0,0,0,0,0,0]
```

`hilog -r` 清缓冲 → 改 HSL → 撤销 → `hilog -x | grep LatentEngine` 只剩一行
`undo pop grade 调色`，**`params` 行 0 条**（即 `set_params` 计数 0，引擎没被叫醒）。

### 对照图（x86_64 模拟器）

`qa_tmp/hsl-shots/`：`1-hsl-neutral.jpeg` / `2-hsl-yellow-sat+60.jpeg` / `3-hsl-blue-lum-40.jpeg`。
预览区裁剪后与中性的数值差：黄带饱和 +60 有 **11,983** 个像素变化（maxdiff 137，集中在橙黄区），
蓝带明度 −40 有 **143,346** 个像素变化、均值 (73.3,66.4,94.4) → (69.7,63.0,90.4)。
同轮还有正对照：温度 +30（r 73.3 → 77.8）、Gamma +40（r 73.4 → 81.7），证明预览本身是活的。

---

## 8. 单测与门禁

| 项 | 结果 |
|---|---|
| `engine-ohos/tests/arkts/run.sh` | **PASS**（各套 30/21/9/13/18/25/8/35/**76** 全绿） |
| ↳ `gradeParams.test.mjs` | **76 passed, 0 failed**（HSL 新增 35 条：中性恒等、夹取、24 数映射、序列化与老配方兼容、带边界混合单调，另加 1 条 `argc` 槽位回归） |
| `engine-ohos/tests/grade_kernel/run.sh` | **74 passed, 0 failed / ALL OK**（HSL 新增 13 条 + 3 条计时） |
| A1 | `cmp` **50052 bytes** 逐字节相同 ×3 |
| A3 | `\|Δmean\| 0.0289` / `\|Δsd\| 0.0151`（判据 0.12 / 0.2） |
| A6 | `graded: reason=undo`，`params` 行 **0** |
| arm64 包 | `engine-ohos/scripts/build-app-release.sh` → `LATENT-v0.41.0-arm64-sign.hap` 24,812,305 B / sha256 `04f1d9bc…`，`RESULT: PASS` |
| `verify-release.sh` | PASS（rawfile 齐全、签名链、profile type=release、无不可见字符、FR 表 0 问题） |
| `check-invisibles.py .` | exit 0 |
| `check-fr-table.py` | 检查 128 个引用，**问题 0 个** |

---

## 9. 未验证 / 已知

- **真机未验**：`2NP0224A10015764` 在线但本轮只在 x86_64 模拟器上跑了对照图与 A6 日志；
  arm64 包只做了构建与签名校验。真机特有的「GPU 路径 vs mock 路径」差异（HSL 对真实
  16bit 帧的观感）未取图。
- **8 带全开的最坏情况**只测了合成帧 202.9 ms；真实照片若大面积是高饱和渐变，每像素都要
  走完整 HSL↔RGB，耗时可能再高 5–10%，仍在 220 ms 内但余量不大。
- **色相 ±30° 的硬上限**是刻意的（再大就会把黄推到橙、把皮肤推成橙色），但用户若在
  单带上叠加色相 + 饱和 + 明度三项，观感可能过冲——这属于调色本身的自由度，不做额外限制。
- `hslBandWeights()` 与 native `band_weights()` 是两份实现（一份给 UI 预览与单测、一份给核），
  靠单测比对中心表与混合值一致；若将来改带中心，**两处都要改**（单测会失败提醒，但不会自动同步）。
- 模拟器 HSL 面板的 chip 行需要横滑才能看到 `HSL`（11 个 chip 超出 1260px），
  真实设备（更宽或更窄）上首屏可见数会不同，未加自动滚动到选中项。
