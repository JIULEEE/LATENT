# 101 · Sprint B2-2 — 曲线（主曲线 RGB + R/G/B 单通道）

> 版本：**v0.39.0（versionCode 3900）** · 2026-11-06
> 对应 FR：调色层曲线（Sprint B2 的第二半；HSL **本轮不做**）
> 设计依据：`design/15-Sprint B-调色层与几何.md` §B2（曲线 = 主曲线 + 四条单通道）
> 锚点：**A1**（全中性逐字节相同）、**A3**（预览与导出一致）、**A6**（撤销不调引擎）
> 引擎侧只读：`engine-ohos/upstream/**` 本轮**零改动**（未 `--rebuild-engine`）

---

## 1. 这一轮到底接了什么

v0.35.0 给了六支全局滑杆，v0.38.0 给了 LGG 的 9 个逐通道参数，两者都是**线性/幂次**的。
曲线是**任意形状**：一条主曲线（三通道同时）加三条单通道曲线（R / G / B），共 4 条。

| 层 | 文件 | 改了什么 |
|---|---|---|
| 纯函数 | `app/entry/src/main/ets/model/gradeParams.ets` | `CurveChannel` / `CurvesParams` / `CURVE_POINTS=5` / `CURVE_X` / `neutralCurves()` / `clampCurve()` / `clampCurves()` / `curveToArray()` / `parseCurves()` / `withCurvePoint()` / `resetCurve()` / `evalCurve()` / `sampleCurve()` / `isMonotoneCurve()` / `isNeutralCurves()` / `sameCurves()` |
| 核 | `app/entry/src/main/cpp/grade_kernel.h` | `Grade` 加 `curve[4][5]`；`Tap` 带上四条曲线与 `do_curve`；`detail::curve_at()` 做单调分段线性；**并入原来那张 3×4096 LUT**（`make_lut()` 里 `tone_at()` 之后两行），内层仍然**每像素一次采样** |
| NAPI | `app/entry/src/main/cpp/napi_init.cpp` | `read_curves()`；`render`/`regrade`/`gradeRgba8` 各加**一个可选末参** `number[20]`；缺参/短数组 = 中性（向后兼容）；日志与 JSON 回填 `curve=[…]` / `curves_enabled` |
| 桥 | `services/engineService.ets`、`types/liblatent/Index.d.ts` | 三个入口透传第 7/6/6 参（缺省空数组） |
| 状态机 | `viewmodels/EditorVM.ets` | `@Trace curves` + `committedCurves`；`setCurveDraft()` / `resetCurveChannel()` / `curvePoints()`；`gradeActive()` 把曲线算进 `enabled`；`stateSnapshot()` / `applySnapshot()` / `regradeLive()` / 导出全带上曲线 |
| 存储 | `services/projectStore.ets` | `Recipe.curves?: CurvesParams`（旧配方缺字段 → `parseCurves()` 读成中性） |
| 控件 | `components/CurveEditor.ets`（新） | 260vp 方形绘图区：4 等分网格 + 对角参考线 + 琥珀折线 + 5 个控制点（端点锁定）+ `RGB/R/G/B` 切换 + 「重置本通道」 |
| UI | `pages/S2Editor.ets` | 调色页签 chip 行加第 10 个 `曲线`；参数区一行「RGB / R / G / B + 编辑曲线」；曲线浮层压在参数区之上、渲染锁之下 |

---

## 2. 折表决策（为什么还是同一张 LUT）

上轮 LGG 的结论仍然成立，而且对曲线**更**成立：曲线是**非线性形状**，后置逐像素做的话
要么走查表（等于再开一张表），要么走分段判断（每像素 4 次除法 + 分支），都比重算 3×4096
一次贵得多。所以沿用 B2-1 的做法：**把曲线算进 `make_lut()`**。

```cpp
v = tone_at(x, tap, ch);                       // 六支 + LGG
if (tap.do_curve) {
    v = curve_at(tap.curve[0], v);             // 主曲线（三通道同时）
    v = curve_at(tap.curve[ch + 1], v);        // 单通道 R / G / B
}
lut.c[ch][i] = float(v);
```

`curve_at()` 只有 9 次浮点运算：`t = clamp(x,0,1)*4`、`k = (int)t`（夹到 ≤3）、`f = t-k`、
`y[k] + (y[k+1]-y[k])*f`。5 点**等距**是刻意的——省掉段界表、省掉二分。

**为什么主曲线先、单通道后**：主曲线是「整体影调」，单通道是「偏色」，用户心智上先整体后局部；
顺序对成本没有影响（都是 9 次浮点），但对**可解释性**有影响——先整体再局部，单通道曲线的
端点仍能把该通道拉回 0/1，不会被主曲线截断。

| 量 | 六支+LGG | +曲线（S 曲线 + R 曲线 + 平台段） |
| --- | --- | --- |
| 建表（3×4096） | 1.22 ms | **1.30 ms**（+0.07） |
| 1600×1067 整帧 | 34.3 ms | **39.6 ms** |
| 3400×2267 整帧 | 153.5 ms | **175.5 ms** |

任务书的目标（建表 ≤3 ms、1600 ≤45 ms、3400 ≤200 ms）全部满足，所以**没有**退化成第二张 LUT，
也就没有「两次采样 + 多一张 4096×3 缓存」的代价要交代——这条退路备着但没用上。

---

## 3. 单调与夹取（一条规矩，只写在一处）

`clampCurve()` 是**唯一**的夹取点，UI、VM、NAPI 都不各自再夹一遍：

1. 形状不对（`undefined` / 非数组 / 既不是 5 个数的旧格式、也不足 10 个数）⇒ 整条回落中性；
2. 单个点非有限 ⇒ **只有那一点**回落它的中性值（其余保留）；
3. 逐点把 x / y 夹到 0…1 并量化到 1/1000（避免 `0.30000000000000004` 这种脏值进入日志与配方）；
4. x：首尾锁 0 / 1，中间点先右→左压回、再左→右补齐 `0.05` 间距；
   y：从左到右做**前向单调修正** `y[i] = max(y[i], y[i-1])`（首末点的 y 不再钉 0 / 1）。

相邻点相等 = 平台段，合法（S 曲线的暗部常常就是一段平台）。反向单调（后点比前点小）会被
前向修正抬平，所以**任何输入都出不了逆序**。

拖动入口 `withCurvePoint(params, ch, index, y, x?)`：端点（0 / 4）的 x 锁死在 0 / 1，y 仍可拖；
中间点先夹进 `[y[i-1], y[i+1]]`，x 由第 4 步夹进邻居之间，因此拖动过程中不可能产生逆序或
x 穿越，也就不会出现「手指一动曲线就翻折」的手感事故。

native 侧 `read_curves()` 再兜一遍（`[0,1]` 夹取 + `i = 1…4` 前向单调修正）：20 个数是跨
taskpool/NAPI 过来的，不能假设对面守规矩。v0.42.0 起不再强制 `y[0]=0 / y[4]=1`，否则
ArkTS 侧允许的黑点/白点抬升会被 native 悄悄改回去。

---

## 4. 参数范围与序列化

- 每通道 **5 个控制点 × (x, y) = 10 个数**，交错存 `[x0,y0, …, x4,y4]`；x 可不等距，但严格单调。
- 老配方只有 5 个 y 时，`clampCurve()` 按 `0 / 0.25 / 0.5 / 0.75 / 1` 补 x，读回即新格式（向后兼容）。
- `curveToArray()` 输出 **20 个数**，顺序 `rgb[5] r[5] g[5] b[5]`，与 `read_curves()` 的
  `v[ch*5+i]` 严格同序。x 可变的曲线在这里**按 native 固定的 5 个 x 重新采样**（见 §4.1）。
- `Recipe.curves?` / `Snapshot.curves` 都走 `parseCurves()`：**缺字段 = 中性**，不抛。

---

## 4.1 X 拖动（v0.42.0）

用户原话：「曲线调整的点只能在 y 轴那根线上面调整，我看别人的点 x 轴的位置也可以变化」。

- **数据**：每通道从「5 个 y」改成 `[x0,y0,…,x4,y4]`（长度 10，仍是 `number[]`，ArkTS/JSON/native
  三处都直接可穿，不改 `EditorVM.curvePoints()` 的返回类型）。
- **约束**：首点 `x=0`、末点 `x=1`（x 锁定、只动 y）；中间点 x 严格单调，相邻至少
  `CURVE_MIN_GAP = 0.05`；y ∈ [0,1] 且非递减。夹取全在 `clampCurve()` 一处。
- **拖动**：`CurveEditor` 的 5 个点都挂 `PanGesture`，同时取 `offsetX / offsetY`；
  `dotX(i) = points[2i] * PLOT`、`dotY(i) = (1 − points[2i+1]) * PLOT`；拖动中实时连线，
  **松手才 `onCommit()`**（拖动不重渲，延续 v0.39.0 的 80 ms 防抖）。
- **x 怎么进模型**：宿主 `S2Editor.ets` 的 `onDraft(index, y)` 没有 x 参数位，本轮又不改它。
  控件在每帧 `onDraft` 前调用 `stageCurveX(ch, index, x)` 暂存，`withCurvePoint()` 消费一次；
  松手 / 取消时 `clearStagedCurveX()`，不会串到下一次拖动。这是**过渡侧信道**：等宿主回调
  加 x 参数后可以删掉 `stageCurveX` 与三个模块级变量，`withCurvePoint(…, x)` 签名不变。
- **NAPI 方案（最小可行）**：native 的 `curve_at()` / `make_lut()` 只认等距 5 点，改 x 网格要动
  upstream 的 LUT，不在本轮范围。因此 `curveToArray()` 先在 `0 / .25 / .5 / .75 / 1` 上
  `evalCurve()` 重采样，再发同样的 20 个数 —— **NAPI 参数格式不变**，只是形状误差来自
  「折线在 5 个采样点之间再折一次」，视觉上不可分辨。端点 y 现在也会随重采样下发，所以
  native 侧的 `y[0]=0 / y[4]=1` 已删除（只保留夹取 + 单调）。
- **求值**：`evalCurve()` 按控制点真实 x 找段插值；`sampleCurve(n)` 仍按 `i/(n−1)` 采样给折线用。
- **单测**（`engine-ohos/tests/arkts/gradeParams.test.mjs` §9–§11）新增 4 例：x 单调夹取（左右邻居
  两个方向）、首尾 x 锁定、序列化兼容（旧 5-y → 新对）、坐标换算（非等距 x 的 `evalCurve` +
  重采样）。

---

## 5. ABI 与兼容性

| 入口 | 旧签名 | 新签名 | 缺参行为 |
|---|---|---|---|
| `render` | `(token, tier, reprint, logPath, grade?, lgg?)` | 末尾加 `curves?` | `argc < 7` ⇒ 中性 |
| `regrade` | `(token, tier, grade, logPath, lgg?)` | 末尾加 `curves?` | `argc < 6` ⇒ 中性 |
| `gradeRgba8` | `(buf, w, h, grade?, lgg?)` | 末尾加 `curves?` | `argc < 6` ⇒ 中性 |

ArkTS 侧三个封装函数把新参数写成**带默认值 `= []`**，所以 `engineService.ets` 的老调用点
（缺参）编译即通过、运行即中性。`read_curves()` 见到空数组/短数组返回 false，`Grade`
保持 4×5 中性默认值 ⇒ 与 v0.38.0 的 `do_curve=false` 完全同路。

---

## 6. UI

- chip 行：`温度 / 色调 / 对比 / 亮度 / 饱和 / 鲜艳度 / Lift / Gamma / Gain / 曲线`（10 个，横向滚动）。
- 选中 `曲线` → 参数区（84vp，**常量没动**）一行：`RGB R G B` 四个 26vp 通道按钮 +
  「编辑曲线」；某通道非中性时该按钮变琥珀（与 LGG 组的「本组有改动」同一种提示）。
- 点任一通道按钮直接打开浮层并切到该通道；「编辑曲线」打开浮层保持上次通道。
- 浮层：遮罩 + 底部卡片（`margin bottom = 胶囊条`）。卡片里是 `CurveEditor`：
  260vp 绘图区、4 等分网格、`rotate(-45°)` 的对角参考线（y = x）、琥珀折线、
  5 个控制点（5 个都挂 44×44 命中区 + `PanGesture`；首尾画小一号的暗圆，x 锁 0 / 1、只能上下拖；
  中间三点 x / y 双拖，v0.42.0 起见 §4.1）、
  顶部 `RGB/R/G/B` 与「重置本通道」、底部「暗 / 影调输入 → 输出 / 亮」。
- **手感与 `PrintSlider` 一致**：拖动中只 `setCurveDraft()`（改字段 + dirty，**不渲染**），
  松手 `onCommit()` → `commitGrade()` → 80 ms 防抖 → `regradeLive('grade')`：
  对缓存的 16bit 帧重跑一次核，**不进引擎**（`set_params` 不出现）。
- 曲线浮层在**渲染锁之下**：显影期间进不去曲线，与其它入口同一条规矩。

---

## 7. 锚点证据

### A1（全中性逐字节相同）

宿主核测 `engine-ohos/tests/grade_kernel/run.sh`，对照循环**照抄** v0.34.x `write_rgba8`：

```
ok   cmp 逐字节相同 (渐变 16bit)  198404 bytes
ok   cmp 逐字节相同 (随机 16bit)  198404 bytes
ok   LGG 全中性：cmp 逐字节相同  198404 bytes
ok   显式中性曲线 busy=0：逐字节等于 v0.34.x
ok   显式中性曲线仍判中性（enabled=false）
ok   显式中性曲线 busy=1：逐字节等于 v0.34.x
```

「显式传了中性曲线」也被 `normalise()` 判成 `enabled=false`，所以「传了中性」与「没传」
在像素上是同一条路——这是 A1 覆盖「显式中性」的关键。

### A3（预览与导出一致）

宿主代理（`qa_tmp/a3_curves.cpp`，与 v0.38.0 的 a3_check 同法）：同一源帧，900×600 走一次
`rgba16_to_rgba8()`，最近邻放大到 3400×2267 再走一次，两张都缩到 450×300 后比 mean/sd。
本轮把**曲线开满**（S 曲线 + R 高光压低 + G 中间调平台）并叠上 LGG：

```
preview 900x600   mean 76.460/27.766/18.567  sd 43.716/49.037/37.994
export  3400x2267 mean 76.489/27.801/18.597  sd 43.725/49.052/38.018
|dmean| max 0.0356  |dsd| max 0.0241  (1/255 单位)
curves enabled=1
A3 OK
```

判据沿用 v0.38.0：`|Δmean| ≤ 0.12`、`|Δsd| ≤ 0.2` —— 实测 0.0356 / 0.0241，余量很大。

### A6（纯曲线改动撤销不调引擎）

模拟器（x86_64）上真机日志 `latent.log`，一次 S 曲线提交、一次单通道 R 拖动、一次撤销：

```
[187851] graded: reason=grade mock=1 900x600 grade_ms=408 enabled=1 curves=[0,0.147,0.5,0.75,1, …]
[187858] history: push grade/调色 depth=1
[189502] graded: reason=grade mock=1 900x600 grade_ms=463 enabled=1 curves=[0,0.147,0.5,0.853,1, …]
[219510] graded: reason=grade mock=1 900x600 grade_ms=388 enabled=1 curves=[…,  r:0,0.25,0.5,0.635,1, …]
[257035] undo: request stack=3
[257040] undo: grade 调色
[257466] graded: reason=undo mock=1 900x600 grade_ms=422 enabled=1 curves=[…,  r:0,0.25,0.5,0.75,1, …]
```

- 撤销**只**回滚了 R 通道（`r` 从 `0.635` 回到 `0.75`，主曲线保持 S）；
- `grep -c set_params` = **0**（同一份日志，整段无 `set_params` ⇒ 没有重跑引擎）。

---

## 8. 单测与门禁

| 项 | 结果 |
| --- | --- |
| `engine-ohos/tests/arkts/run.sh` | **exit 0**，`gradeParams` **83 passed**（v0.42.0：X 拖动 + 兼容用例） |
| `engine-ohos/tests/grade_kernel/run.sh` | **58 passed / 0 failed / ALL OK**（v0.38.0 是 43） |
| `check-invisibles.py .` | exit 0 |
| `check-fr-table.py` | 0 问题 |
| `verify-release.sh` | **RESULT: PASS**（`LATENT-v0.42.0-arm64-sign.hap`） |
| 模拟器对照 | 中性 / S 曲线 / 单通道 R 压低高光 三张（`qa_tmp/shot-1-neutral.jpeg`、`shot-2-scurve.jpeg`、`shot-3-rcurve.jpeg`） |

新增曲线用例（`gradeParams.test.mjs` §8–§11）：中性判定与 `neutralCurves()` 恒等、
越界与逆序的单调修正、NaN 单点回落、`parseCurves()` 对 `undefined`/短数组/字符串的容错、
20 个数的通道映射与顺序、S 曲线采样点严格递增（`isMonotoneCurve`）、`withCurvePoint()`
对端点的锁定、`resetCurve()` 只清一条通道。

---

## 9. 未验证 / 已知

- **真机（arm64）未验**：本轮所有设备证据来自 x86_64 模拟器（mock 帧，无 Vulkan）。
  曲线在真机上的观感（尤其是单通道曲线对肤色的影响）需要真机签字。
- **模拟器是 mock 帧**：`grade_ms` 400+ ms 是 mock 帧走 JS 边界 + 900×600 的整帧重绘，
  不代表真机性能；性能数字以宿主 `-O2` 的核测为准（§2）。
- **导出 3400 档在本机是「放大的预览帧」**（`engine=preview` + mock upscale，与 v0.38.0 同），
  所以 A3 用的是宿主代理，不是模拟器导出件。
- `Recipe` 仍然**不持久化 `lgg`**（v0.38.0 遗留），本轮没动；曲线的持久化是新增的，
  两者在 `projectStore.ets` 里不对称，等下一轮一起收。
