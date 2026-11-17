# v0.39.0 · Sprint B2-2 — 曲线（主曲线 RGB + R/G/B 单通道）

> 构建：`LATENT-v0.39.0-arm64-sign.hap`（见 §6）· `verify-release.sh` **RESULT: PASS**
> 宿主：`bash engine-ohos/tests/grade_kernel/run.sh` **58 passed / ALL OK** · `bash engine-ohos/tests/arkts/run.sh` **exit 0 / gradeParams 56 passed**
> 模拟器：x86_64 `127.0.0.1:5555`，`com.latentfilm.app` 装载 `LATENT-v0.39.0-x86_64-sign.hap`

数据模型：`model/gradeParams.ets` 新增四条通道 × 5 个**固定**控制点（x = 0 / 0.25 / 0.5 / 0.75 / 1，
y ∈ 0…1，首尾锁定 0 / 1）→ `CurvesParams { rgb, r, g, b }`，`curveToArray()` 输出 20 个数
（顺序 rgb 5 / r 5 / g 5 / b 5，与 NAPI `read_curves()` 同序）。

---

## §1 折表与性能

**做进同一张 3×4096 LUT，不是第二张。** `grade_kernel.h` 里 `detail::make_lut()` 的每个表项：

```
v = tone_at(x, tap, ch);            // 曝光 → 对比 → 亮度 → 饱和 + LGG(lift → gamma → gain)
if (tap.do_curve) {
    v = curve_at(tap.curve[0], v);      // 主曲线（三通道同时）
    v = curve_at(tap.curve[ch + 1], v); // 单通道 R/G/B
}
lut.c[ch][i] = float(v);
```

`curve_at(y[5], x)` = 单调分段线性（x 夹 0…1，`t = x*4`，`k = (int)t`，`f = t-k`，
`y[k] + (y[k+1]-y[k])*f`）——**9 次浮点运算**，5 点等距所以既不用查段表也不用二分。
`rgba16_to_rgba8()` 的逐像素内层**一行都没改**：仍然一次 LUT 采样 + `apply_tone()` + `quantise()`。

| 量 | 六支+LGG | +曲线（S 曲线 + R 曲线 + 平台段） |
| --- | --- | --- |
| 建表（3×4096） | 1.22 ms | **1.30 ms**（+0.07 ms） |
| 1600 档整帧 | 34.3 ms | **39.6 ms** |
| 3400 档整帧 | 153.5 ms | **175.5 ms** |

任务书目标（建表 ≤3 ms / 1600 ≤45 ms / 3400 ≤200 ms）**全部满足**，所以**没有**退化成第二张 LUT，
也就没有「两次采样 + 多一张 4096×3 的缓存」的代价要交代。数字来自 `main.cpp` §3 的 ④ 块
（建表取 20 次最小值，整帧 7 / 5 次取最小，宿主 x86_64 -O2）。

## §2 单调与夹取

规则只写在**一处**：`model/gradeParams.clampCurve()`，UI 与 VM 都不再各自夹一遍。

1. 形状不对（`undefined` / 字符串 / 少于 5 个数）⇒ 整条回落中性 `[0, .25, .5, .75, 1]`
   —— 老配方缺 `curves` 键走的就是这条；
2. 单个点非有限 ⇒ **只有那一点**回落它的中性值（其余保留）；
3. 逐点夹到 0…1 并量化到 1/1000（避免拖动抖动产生 0.30000000000000004 这类脏串）；
4. 首尾强制 0 / 1；再做一次**前向单调修正** `y[i] = max(y[i], y[i-1])`（相邻点相等 = 平台段，合法）。

拖动入口 `withCurvePoint(params, ch, index, y)`：端点（0 / 4）直接返回原值（锁定），
中间点先夹进 `[y[i-1], y[i+1]]` 再走 `clampCurve()`，所以**任何一次拖动都不可能产生逆序**。

native 侧同样兜一遍（`read_curves()`）：`y[0]=0; y[4]=1;` + 前向单调修正，
因为 20 个数是从 ArkTS 跨 taskpool/NAPI 传过来的，不能假设对面守规矩。

宿主用例（`main.cpp` §2c）：显式中性曲线逐字节等于基线；S 曲线中调不动 ±1 LSB、阴影变暗、高光变亮；
R 曲线只动 R（G/B 逐值相等）；4096 点斜坡过**很陡的 S 曲线 + 平台段**，8bit 输出非递减（R 与 G 各一条）；
六支 + LGG + 曲线全部顶到边界时 alpha 全 255。

## §3 兼容

| 面 | 旧调用 | 处理 |
| --- | --- | --- |
| NAPI `render(token, tier, reprint, logPath, grade?, lgg?)` | 5 / 6 个参数 | `argc >= 7` 才读 `args[6]`；缺省 = 中性 |
| NAPI `regrade(token, tier, grade, logPath, lgg?)` | 4 / 5 个参数 | `argc >= 6` 才读 `args[5]` |
| NAPI `gradeRgba8(buf, w, h, grade?, lgg?)` | 4 / 5 个参数 | 同上 |
| `read_curves()` | 数组长度 < 20 / 非数组 | 返回 false，`Grade` 保持 4×5 中性默认值 |
| `Recipe.curves?` | 老 recipe.json 无此键 | `parseCurves(undefined)` → 中性，不抛 |
| `Snapshot.curves` | 老快照无此键（运行期不会出现，但撤销栈可能跨版本） | `parseCurves(snap.curves)` → 中性 |
| A1 字节等价 | 中性 = 旧整数路径 | `normalise()` 把「显式传入的中性曲线」也判成 `enabled=false`，仍走旧循环 |

`isNeutralCurves()` 与 native 的判据一致（阈值 1e-6），所以「传了中性曲线」与「没传」在像素上同一条路。

## §4 UI

- 调色页签 chip 组新增 `曲线`（排在六支 + LGG 三组之后，共 10 个 chip，横向滚动）。
  chip 名在该组任一条非中性时变琥珀（与 LGG 组同一种「本组有改动」的提示）。
- 参数区（84vp）里只放一行：`RGB / R / G / B` 四个通道按钮 + 「编辑曲线」。
  有改动的通道按钮描边/文字变琥珀。**不挤照片**：`DECK_PARAMS_H` 没改。
- 真正的控件是新组件 `components/CurveEditor.ets`：260vp 方形绘图区（4 等分网格 + 对角参考线
  y = x + 琥珀折线 + 5 个控制点）。首尾两点画成小一号的暗圆、**不挂手势**（锁定）；中间三点是
  44×44 的命中区（WCAG 2.2 AA），`PanGesture` 拖动 → `onDraft(index, y)`，松手 `onCommit()`。
  顶部 `RGB/R/G/B` 切换 + 「重置本通道」；通道色：主曲线琥珀、R `#E06B5A`、G `#69B87C`、B `#5C8FD6`。
- 浮层位置：底部卡片（`margin bottom = 胶囊条`），上方半透明遮罩点击即关；「完成」也关。
  渲染锁在它之外——显影期间进不去。
- 手感与 `PrintSlider` 一致：拖动中只 `setCurveDraft()`（改字段 + dirty，**不渲染**），
  松手 `commitGrade()` → 80 ms 防抖 → `regradeLive('grade')` → **只重跑调色，不进引擎**。

## §5 锚点 A1 / A3 / A6

### A1 — 全中性（含显式中性与中性 LGG）逐字节相同

`bash engine-ohos/tests/grade_kernel/run.sh`（对照循环照抄 v0.34.x `write_rgba8`，不是等价实现）：

```
ok   cmp 逐字节相同 (渐变 16bit)  198404 bytes
ok   cmp 逐字节相同 (随机 16bit)  198404 bytes
ok   LGG 全中性：cmp 逐字节相同  198404 bytes
ok   显式中性曲线 busy=0：逐字节等于 v0.34.x
ok   显式中性曲线仍判中性（enabled=false）
ok   显式中性曲线 busy=1：逐字节等于 v0.34.x
```

**198404 B** 是测试帧的字节数（取自 `main.cpp#test_neutral_identical()` 打印值）。关键：`normalise()` 把「显式传入的中性曲线」判成 `enabled=false`，所以「传了中性」与「没传」
走同一条旧字节路径，A1 才真的覆盖「显式中性」。

### A3 — 预览 vs 导出（3400 档）

模拟器是 mock 帧（无 Vulkan，导出件 = 放大的预览帧），所以 A3 用**宿主代理**
`qa_tmp/a3_curves.cpp`（v0.38.0 的 a3_check 同法，加了曲线）：900×600 直接上一次核，
最近邻放大到 3400×2267 再上一次核，两张都缩到 450×300 比 mean/sd。

```
preview 900x600   mean 76.460/27.766/18.567  sd 43.716/49.037/37.994
export  3400x2267 mean 76.489/27.801/18.597  sd 43.725/49.052/38.018
|dmean| max 0.0356  |dsd| max 0.0241  |dpx| max 13  (1/255 units)
curves enabled=1
A3 OK   (判据 |Δmean| ≤ 0.12、|Δsd| ≤ 0.2，沿用 v0.38.0)
```

曲线开满：主曲线 S `[0, .15, .5, .85, 1]`、R `[0, .25, .5, .62, 1]`、G `[0, .27, .5, .5, 1]`
（最后一条带平台段，顺便证明平台合法）。

### A6 — 纯曲线改动撤销

设备日志 `/data/app/el2/100/base/com.latentfilm.app/haps/latent/files/latent.log`（整份 12 行）：

```
[187851] graded: reason=grade mock=1 900x600 grade_ms=408 enabled=1 lgg=[0,0,0,1,1,1,1,1,1] curves=[0,0.147,0.5,0.75,1, …]
[187858] history: push grade/调色 depth=1
[189502] graded: reason=grade mock=1 900x600 grade_ms=463 enabled=1 … curves=[0,0.147,0.5,0.853,1, …]
[219510] graded: reason=grade mock=1 900x600 grade_ms=388 enabled=1 … curves=[… ,0,0.25,0.5,0.635,1, …]
[257035] undo: request stack=3
[257040] undo: grade 调色
[257466] graded: reason=undo mock=1 900x600 grade_ms=422 enabled=1 … curves=[… ,0,0.25,0.5,0.75,1, …]
```

- 撤销**只**回滚 R 通道（`0,0.25,0.5,0.635,1` → `0,0.25,0.5,0.75,1`），主曲线的 S 保持不变；
- `grep -c set_params` = **0**（整份日志无 `set_params` ⇒ 撤销没有重跑引擎）。

## §6 门禁

| 门禁 | 结果 |
| --- | --- |
| x86_64 模拟器装机 | `LATENT-v0.39.0-x86_64-sign.hap` 27,677,928 B 装上 `127.0.0.1:5555` |
| 模拟器对照图 | `qa_tmp/shot-1-neutral.jpeg`（中性）/ `shot-2-scurve.jpeg`（S 曲线）/ `shot-3-rcurve.jpeg`（R 通道压低高光）；浮层本体另存 `shot-2b-scurve-panel.jpeg`、`shot-3b-rcurve-panel.jpeg` |
| arm64 包 | `LATENT-v0.39.0-arm64-sign.hap` **24,790,114 B**，sha256 `3be8c09f…` |
| `verify-release.sh` | **RESULT: PASS**（签名验签 / profile release / 证书链可验 / 材料封面图齐全 / rawfile 引用齐全 / 无不可见字符 / FR 对照表可解析） |
| `check-invisibles.py .` | exit **0**（无不可见字符） |
| `check-fr-table.py` | 检查 **128** 个引用，问题 **0** |
| `grade_kernel` 核测 | **58 passed / 0 failed / ALL OK** |
| `arkts` 全量 | **exit 0**；`gradeParams` **56 passed**（+16 条曲线用例） |
| `doc/00` | 头部升 **v0.39.0（3900）** + 新增 v0.39.0 条目 |
| 新文档 | `doc/05-开发文档/101-Sprint B2-2-曲线.md` |

模拟器取证命令（本机无 `pgrep`，用 `ps -W | grep -ci hvigor` 判占用，构建前为 0；
装包前 `hdc list targets` 有第二台真机 `2NP0224A10015764`，全程 `-t 127.0.0.1:5555` 指定目标）：

```
ps -W | grep -ci hvigor            # 0
bash engine-ohos/scripts/build-hap.sh --app --abi x86_64
hdc -t 127.0.0.1:5555 install -r engine-ohos/dist/LATENT-v0.39.0-x86_64-sign.hap
bash engine-ohos/scripts/build-app-release.sh      # arm64 + verify -> RESULT: PASS
```

> 坐标坑记一笔：`uitest uiInput click` 用的是**设备像素**，截图预览是 717×1600（缩放 1.78）；
> 更稳的办法是 `uitest dumpLayout -p /tmp/lay.json` 直接读控件 bounds（本轮「编辑曲线」
> 按 1.78 换算差了 76 px，读 bounds 后一次点中——不是控件的问题）。

## §7 未验证 / 已知

1. **真机（arm64）未验**：所有设备证据来自 x86_64 模拟器。曲线的观感（尤其单通道曲线对肤色）
   必须真机签字；`grade_ms` 400+ ms 是 mock 帧 + JS 边界的开销，不代表真机。
2. **模拟器导出件不是真 3400 档**：mock 模式下导出 = 放大的预览帧，所以 A3 用宿主代理。
3. **`Recipe` 仍不持久化 `lgg`**（v0.38.0 遗留）；本轮只加了 `curves`，两者不对称，留给下一轮。
4. **触摸落点未覆盖端点锁定**：端点不挂手势是刻意设计，真机上「手指落在端点上会落到画布」
   （即什么也不发生）这一点只能靠手感确认。
5. **改了允许清单之外的文件**：`napi_init.cpp`、`types/liblatent/Index.d.ts`、
   `services/engineService.ets`、`services/projectStore.ets` —— 第 3 项（NAPI 末参）与第 5 项
   （`Recipe.curves?`）做不到不改它们；`engine-ohos/upstream/**` 与其它禁改文件**零改动**。

---

## 14 行摘要

1. 版本升 **0.39.0 / 3900**；臂包 `LATENT-v0.39.0-arm64-sign.hap` 24,790,114 B（sha256 `3be8c09f`），`verify-release.sh` PASS。
2. 数据层：4 条曲线 × 5 个固定控制点，`curveToArray()` 出 **20 个数**（rgb/r/g/b 各 5），旧配方缺字段＝中性。
3. 单调只在 `clampCurve()` 一处修：形状不对整条回中性、单点 NaN 只回该点、夹 0…1 并量化 1/1000、前向单调修正。
4. 拖动入口 `withCurvePoint()` 把中间点夹在 `[y[i-1], y[i+1]]`、端点直接拒绝 ⇒ 拖不出逆序。
5. C++：曲线**并入同一张 3×4096 LUT**（`tone_at` 后先主曲线后单通道，`curve_at()` 9 次浮点），逐像素仍一次采样。
6. 建表 1.22 → **1.30 ms**（+0.07）；1600 档 34.3 → **39.6 ms**、3400 档 153.5 → **175.5 ms**，目标 45 / 200 全满足，**没有**第二张 LUT。
7. NAPI：`render`/`regrade`/`gradeRgba8` 只加末尾可选参 `number[20]`，缺参/短数组＝中性，旧调用零成本。
8. 三处同步：`Snapshot.curves`、`UndoLayer='grade'`、`Recipe.curves?`；撤销/重做/导出/持久化全带上。
9. UI：第 10 个 chip `曲线` + 参数区一行「RGB/R/G/B + 编辑曲线」+ 新组件 `CurveEditor.ets`（260vp、网格、对角参考、5 点、通道切换、重置）。
10. 手感同 `PrintSlider`：拖动只改草稿，松手 `commitGrade()` → 80 ms 防抖 → `regradeLive('grade')`，不进引擎。
11. **A1**：中性 `cmp` **198404 B** ×3，且显式中性曲线 busy=0/1 均逐字节等于 v0.34.x、判为 `enabled=false`。
12. **A3**：曲线开满时 |Δmean| **0.0356**、|Δsd| **0.0241**（判据 0.12 / 0.2）；**A6**：`undo: grade 调色` + `graded: reason=undo`，`set_params` 计数 **0**。
13. 单测 `gradeParams` **56 passed**（+16）、核测 **58 passed**、arkts 全量 exit 0、`check-invisibles` 0、`check-fr-table` 128 引用 0 问题。
14. 模拟器三张对照图（中性 / S 曲线 / R 压低高光）已成；真机未验；`Recipe.lgg` 与 `Recipe.curves` 的持久化不对称留待下轮。
