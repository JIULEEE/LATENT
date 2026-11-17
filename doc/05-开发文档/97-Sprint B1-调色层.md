# 97 · Sprint B1 调色层最小可用（v0.35.0）

> 结论先说：调色**插在引擎之后、量化那一次循环里**——`napi_init.cpp` 的 16→8 循环是全应用**唯一**一处
> 生产 `.rgba` 的地方，所以预览与导出天生同字节，不需要第二份实现。
> 6 个滑杆全部中性时走**与 v0.34.x 完全相同的整数循环**，`cmp` 逐字节相同（**A1，198404 字节**）；
> 非中性时走 4096 项 LUT，宿主 x86_64 `-O2` **1600×1067 = 38.7 ms / 3400×2267 = 170.4 ms**（**A2**）；
> 调色撤销**不调引擎**，只对缓存下来的 16 bit 帧重跑一次核（日志有 `graded: reason=undo`，无 `render:` 行，**A6**）。
> 模拟器（x86_64，mock 渲染）实测 6 个滑杆方向全对、撤销后画面与初始**逐像素相同**（mean diff 0.000 / max 0）。
> 证据：`qa_tmp/report-v0350-grade.md`、宿主 `engine-ohos/tests/grade_kernel/run.sh`（27 项）、
> ArkTS `engine-ohos/tests/arkts/gradeParams.test.mjs`（23 项）。

---

## 1 落点：为什么在 16→8 循环里

设计依据 `design/15-Sprint B-调色层与几何.md` §2.3 / §7，Android 版对照 `spektralab_jni.cpp:597-635`。

### 1.1 唯一生产点

引擎（Vulkan / mock）输出 **RGBA16**（`spk_result`，`engine-ohos/upstream/engine/src/shaders/util.metal:127`
里就是 `(ushort)(v*65535.0f+0.5f)`）；`napi_init.cpp#write_rgba8` 把它按 `(v+128)>>8` 收成 8 bit 写盘。

| 消费方 | 走的函数 | 是否调色 |
| --- | --- | --- |
| 画布（预览） | `render(token,'live',…)` → `write_rgba8` | ✅ |
| 导出 JPG（标准/大图） | `render(token,'full'/'preview',…)` → `write_rgba8` | ✅（同一函数、同一份参数） |
| 只重调色 | `regrade(token,'live',grade,…)` → 缓存的 16 bit → `write_rgba8` | ✅（引擎 0 次） |
| mock 渲染 | `gradeRgba8(buffer,w,h,grade)`（8 bit 原地） | ✅（`v<<8` 再 `(q+128)>>8`，恒等） |
| DI 导出 | `RenderDI` | ⛔ 刻意不调色（§7.3-2：编码域数学套线性域是错的） |
| 胶片/相纸预览、候选矩阵 | `renderSession(…)` 不传第 5 参 | ⛔ 保持中性（`read_grade` 拿不到合法数组就当没有） |

**一个生产点**带来的三个免费性质：预览=导出（FR-105③）、量化只发生一次（FR-104②）、
全零时短路回旧字节（A1）。

### 1.2 参数怎么进原生

不改引擎参数键（引擎冻结）。`render` 与 `regrade` 各多一个**可选**第 5 参 `grade: number[6]`：

```ts
// types/liblatent/Index.d.ts
export const render: (token: string, tier: string, reprint: boolean, logPath: string, grade?: number[]) => string;
export const regrade: (token: string, tier: string, grade: number[], logPath: string) => string;
export const gradeRgba8: (rgba: ArrayBuffer, width: number, height: number, grade: number[]) => void;
```

`napi_init.cpp#read_grade` 起 `:442`：要求 `Array.isArray` 且长度 ≥6，每项有限且 `|v|<1e9`，否则该通道记 0；
拿到 6 项后 `normalise()` 判定 `enabled`（任一 |v|>1e-6）。**缺少参数一律中性**——这就是
胶片预览/诊断页面不改一行也能继续工作的原因。

---

## 2 原生核（`app/entry/src/main/cpp/grade_kernel.h`）

单头文件、无引擎依赖、可被宿主测试单独编译（`engine-ohos/tests/grade_kernel/run.sh`）。

### 2.1 六个滑杆的数学（常数照 `view_adjust.hpp`）

| 滑杆 | 量纲 | 数学 | 参考 |
| --- | --- | --- | --- |
| 温度 | −100…+100 | `gain = {1+0.35t, 1, 1−0.35t}`，`t = 温度/100` | `view_adjust.hpp` 同名 |
| 色调 | −100…+100 | `gain[1] = 1−0.22g`，`g = 色调/100`（**正 = 减绿 = 偏品红**） | 同上 |
| 对比 | −100…+100 | `c' = (c−kPivot)(1+1.2k)+kPivot`，`kPivot = 0.3857` | 同上 |
| 亮度 | −100…+100 | `c' = c^(1/(1+0.8b))`（幂律，高光不立刻切白） | 同上 |
| 饱和 | −100…+100 | `c' = l + (c−l)(1+s)`，`l = 0.2126R+0.7152G+0.0722B` | 同上 |
| 鲜艳度 | −100…+100 | `k = 1 + v(1−clamp(chroma,0,1))`，`chroma = max−min` | 同上 |

顺序：增益 → 对比 → 亮度 → 亮度加权 → 饱和 → 鲜艳度（与参考实现一致）。参考实现里的
阴影/高光/黑白点/曲线/暗角**不在本版**（那是印相页已有的能力，不重复）。

### 2.2 LUT 与精度

前四步都是**逐通道**函数 ⇒ 一次 3×4096 的表（`kLutBits = 12`，分箱中心 `x=(i*16+8)/65535`）就够，
后面两步要跨通道（先算 `l`、再算 `chroma`）所以留在循环里。

| 项 | 数字 |
| --- | --- |
| 建表（3×4096，含亮度 `pow`） | **0.78 ms** |
| 每像素 | 3 次表查（`s>>4`）+ 一次 `luma` + 饱和 + 鲜艳度 |
| 量化 | `q = (unsigned)(v*65535+0.5); v8 = (q+128)>>8` |

**A1 的落实**：`!enabled` 时不进 LUT 分支，直接跑 v0.34.x 那段整数循环（逐字节相同，见 §5）。

### 2.3 一个顺带修掉的基线缺陷（**如实记录**）

基线 `(65535+128)>>8 = 256` 被截成 `uint8` ⇒ **0**。也就是说引擎写出的纯白（`v=1.0`）在 v0.34.x 里
落盘成**黑点**——这不是本版引入的，宿主测试里把这条打印成断言（`基线在 65535 上确实截成 0`）。
调色路径的 `quantise` 因此加了 `v8 > 255 ? 255 : v8` **饱和**：一旦某个滑杆把像素推到 ≥1.0，结果是白而不是黑。
A1 判的是**中性**路径的字节，所以旧行为原样保留；这条要不要在 B2 顺手修基线，留给总控决定。

---

## 3 应用层接线

### 3.1 `model/gradeParams.ets`（纯函数，Node 直跑）

只有 `import type { SliderSpec }`——没有 `@kit`、没有 `AppStorage`，所以 `run.sh` 能把它
`cp` 成 `.build/gradeParams.ts` 直接跑单位测试。

| 导出 | 作用 |
| --- | --- |
| `GradeParams` / `GradeKey` / `NEUTRAL_GRADE` | 6 字段，0 = 中性 |
| `GRADE_SPECS` / `GRADE_KEYS` | 量纲（−100…100 / step 1 / majorStep 10 / decimals 0 / scale 1）；**`GRADE_KEYS` 的顺序就是原生下标 ABI** |
| `clampGrade` / `withGrade` / `getGrade` | 夹取（非有限→0）、不可变写入 |
| `gradeToArray` | → `number[6]`，**中性也照传**（原生自己短路，省一次判断不一致） |
| `isNeutralGrade` / `sameGrade` | 中性判定只有这一处 |
| `gradeDelta` / `gradeJson` | 只记非中性键，`toFixed(1)` |
| `parseGrade` | 老 `recipe.json` 没有 `grade` 键 / null / 缺字段 / 脏值 → 中性；**从不抛** |

### 3.2 三处同步（漏一处就会丢参数）

| 处 | 改在哪 | 症状（若漏） |
| --- | --- | --- |
| `Snapshot` | `EditorVM.ets#stateSnapshot` / `#applySnapshot` / `#switchFilm` / `#switchPaper` | 撤销一次调色，滑杆回到 0 但画面没回（或反之） |
| `UndoLayer` | `export type UndoLayer = 'print' \| 'shoot' \| 'grade'` + `#applySnapshot` 的 `grade` 分支 | 撤销被当成印相处理，白跑一次重印 |
| `Recipe` | `services/projectStore.ets#Recipe` 的 `grade?:` + 两处逐字段复制（`:191-194` / `:234-237`） | 关掉项目再打开，调色丢了 |

另外 `#flushPendingEdits()`（导出口）也把 `gradeTimer` 算进去：导出前先把待提交的调色落到当前帧，
否则「拖完立刻导出」导出的是上一份颜色。

### 3.3 撤销 = 重调色，不调引擎

```
commitGrade() → runGradeCommit() → regradeLive('grade') → regradeSession(...) → Regrade()
applySnapshot('grade')  → regradeLive('undo')
```

`Regrade`（`napi_init.cpp:1301`）在 `live` 渲染成功时把 16 bit 帧存进 `slot.grade16`
（扁平化 stride，有 `kGradeCacheMaxBytes` 上限），之后重调色只是「再跑一遍核 + 写同一个 `.rgba`」。
缓存不在（例如刚开项目还没渲染）时返回 `{"ok":false,"stage":"cache",…}`，VM 收到后退回 `renderLive(true, job)` 重建一次——
这是**退化路径**，正常拖动不会走到。

### 3.4 分屏对比：只调成片一侧

对齐 Android `spektralab_jni.cpp:615` 的 `!g_result_is_source`。模拟器实测（温度 +57）：
原图半幅 ΔR +0.01 / ΔG −0.00 / ΔB 0.00，成品半幅 ΔR +20.3 / ΔB −21.2。

### 3.5 拖动只改字段，松手提交

`setGradeDraft` 只写 `this.grade` 并标脏；`commitGrade` 起 480 ms 防抖（与印相同一套 `DEBOUNCE_MS`），
`runGradeCommit` 里用 `sameGrade(next, committedGrade)` 去重，再 `pushHistory({layer:'grade', label:'调色'})`。
`PrintSlider` 的 `onDraft` / `onCommit` 契约原样复用，组件本身没改。

---

## 4 UI：第六个页签

### 4.1 结构

| 处 | 改法 |
| --- | --- |
| `LAUNCHERS` | 末尾加 `{ label: '调色' }`（六个） |
| `launcherIcon` | `camera_filters` |
| `launch` | `index === 5` → `deckChip = GRADE_SPECS[0].label`（温度） |
| `deckLabels` | 页签 5 返回 6 个滑杆名；页签 3/4 仍是空（边框/相纸整页是卡片） |
| `deckParamHeight` / `deckChips` / `deckParams` 的三处 guard | 从 `0/3/4` 扩到 `0/3/4` + 页签 5 走「有 chip 行」的窄屏分支 |
| `gradeDeck()` | 一个 `PrintSlider`（`compact: true`） |
| `deckIcon` | 温度 `sun_max` / 色调 `rays` / 对比 `circle_dashed` / 亮度 `sun_min` / 饱和 `circle_grid_2x2` / 鲜艳度 `camera_filters` |
| `editorGuide` | 新增 `GRADE_ENTRIES`（6 条）+ `EDITOR_GUIDE` 的「调色」组 + 6 条 `GUIDE_VISUALS` |

**为什么一个 chip 只有一个滑杆**：`DECK_PARAMS_H = 84` 只放得下一个 60 vp 的滑杆；6 个并排是 6×60 = 360 vp，
要么破 `design/14` 定的高度、要么让参数区可滚动——两者都被 `design/15` §10 明确否掉。
所以调色页是「chip 选滑杆 + 下方大滑杆」，和印相页 `deckChip='曝光'` 完全同构。

### 4.2 六页签放得下吗（实测，不是估算）

1260 px 宽的胶囊（`BAR_HEIGHT = 50`，`layoutWeight(1)`），六个格：

| 格 | x 范围（px） | 图标 | 标签宽 / 格宽 |
| --- | --- | --- | --- |
| 胶片 | 61–249 | 22 px | 44 / 188 |
| 印相 | 249–437 | 22 px | 44 / 188 |
| 前期 | 437–625 | 22 px | 44 / 188 |
| 边框 | 625–813 | 22 px | 44 / 188 |
| 相纸 | 813–1001 | 22 px | 44 / 188 |
| 调色 | 1001–1189 | 22 px | 44 / 188 |

两字标签在 11 fp 下约 44 px，格宽 188 px ⇒ **不截断、不换行**，与五页签时的图标位置完全一致（每格只是从
225 px 收到 188 px）。`uitest dumpLayout` 的完整 bounds 见 `qa_tmp/report-v0350-grade.md` §4。

### 4.3 chip 行：五格几何放不下六个

第一版直接复用 chip 的 52 vp + `SPACE.l`(16) ⇒ 6×52+5×16 = 392 vp > 可用 328 vp，
**第 6 个「鲜艳度」整颗在 `Scroll` 视口外**（模拟器上只看到 5 颗，第 6 颗要横滑）。
改成页签 5 专用 `GRADE_CHIP_W = 44` / `GRADE_CHIP_SPACE = 8`（6×44+5×8 = 304 vp），
实测六颗全在屏内、文字 ≤95 px 未截断（`SPACE.l` 与 52 vp 只对页签 5 生效，别的页签零影响）。

### 4.4 说明与撤销

6 条 `GRADE_ENTRIES` 复用 `ParamHelpSheet`（滑杆标题旁的 `!`）：是什么 / 有什么用 / 怎么给，各带具体数值
（温度 ±5…±12、对比 +10…+20、饱和 +8…+15…）。**方向全部由实测反推**——第一版按轴名叫「色调 + 加绿」，
量出来 G 是**减**的，已改成「往正走减绿、偏品红」。调色页的每次提交都可撤销（`UNDO` 按钮，见 §5 A6）。

---

## 5 锚点证据（A1 / A2 / A3 / A6）

### A1 全中性 ⇒ 逐字节相同

宿主 `engine-ohos/tests/grade_kernel/run.sh` 里把 v0.34.x 的 `(v+128)>>8` 循环**原样抄了一份**当基线
（`legacy_rgba16_to_rgba8()`），再用 `Grade` 全 0 走 `rgba16_to_rgba8`，两张图逐字节比：

```
ok   A1 中性：257x193 stride=272 渐变图 逐字节相同
ok   A1 中性：随机 16bit（含 65535 / 0 / 65534 边界）逐字节相同
     198404 bytes 相同（含行填充垃圾字节）
```

`stride` 用 272（>257，故意让行尾有填充）就是为了证明**不越界写 padding、也不读错行**。

### A2 单帧耗时（宿主 x86_64 / g++ -O2 / 含建表）

| 档 | 尺寸 | 调色 min / max | 中性（短路） | 判据 |
| --- | --- | --- | --- | --- |
| 1600（live） | 1600×1067 | **38.7 / 40.7 ms** | 3.1 ms | ✅ < 120 ms |
| 3400（导出） | 3400×2267 | **170.4 / 178.6 ms** | 8.2 ms | ✅ < 600 ms（导出预算 2800 ms 的零头） |
| LUT 建表 | 3×4096 | 0.78 ms | — | ✅ < 5 ms |

3400 档超过 120 ms 是**已知且可接受**的：120 ms 是 live 档的内部预算，导出档一帧只调一次色，
而它要满足的真正判据是 FR-104② 的「渲染+调色 ≤2800 ms」与「只重调色 ≤420 ms」。若要再压，
下一步是行级并行（`std::thread`，8 核预期 ≈4×），本版没做——不引入线程也就没有线程相关的不确定性。

> 注意：mock 模式下日志里的 `grade_ms`（400–550 ms）是**整条模拟链路**（`mockFrame` + 调色 + 发布像素），
> 不是核的耗时，不能当 A2 引用。

### A3 预览 = 导出

结构上只有一个生产点（§1.1），所以不存在「两边各实现一份」的可能；`renderLive` 与 `renderExportPixels`
调用 `renderSession` 时传的是**同一个** `gradeToArray(this.grade)`。mock 分支的导出直接拿
`this.pixmap`（已经是调色后的画布）升采样，等于更强的一致性。

1600 vs 3400 的**直方图前 5 桶 ≤2%** 这条需要真机（或至少能跑引擎的宿主），模拟器无 Vulkan，
本版**没测**——见 §7。

### A6 撤销不调引擎

模拟器日志（`/data/app/el2/100/base/com.latentfilm.app/haps/latent/files/latent.log`）：

```
undo: request stack=2
undo: grade 调色
graded: reason=undo mock=1 900x600 grade_ms=471 enabled=1
```

两次 `undo` 之间**没有任何 `render:` 行，也没有 `set_params`**；紧接着的一次 `undo` 打出 `… enabled=0`
（回到中性）。提交一侧是：

```
graded: reason=grade mock=1 900x600 grade_ms=505 enabled=1
history: push grade/调色 depth=1
```

### 方向与撤销的画面证据（模拟器，6 滑杆各 +57）

基准（温度 0）成品半幅 `R99.8 G87.8 B99.3 Y91.2 σ27.8 C18.4`：

| 滑杆 | dR | dG | dB | dY | dσ | dC | 方向 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 温度 | +18.9 | 0.0 | −18.8 | +2.7 | +0.1 | +21.1 | 偏暖 ✓ |
| 色调 | 0.0 | −10.4 | 0.0 | −7.4 | −0.2 | +9.3 | 偏品红 ✓ |
| 对比 | −0.6 | −8.8 | −0.8 | −6.5 | +9.1 | +12.7 | σ↑ ✓ |
| 亮度 | +32.9 | +33.6 | +32.4 | +33.3 | −3.2 | −1.2 | 变亮 ✓ |
| 饱和 | +5.0 | −1.9 | +4.8 | 0.0 | 0.0 | +10.6 | chroma↑ ✓ |
| 鲜艳度 | +4.6 | −1.8 | +4.3 | 0.0 | 0.0 | +9.7 | chroma↑ ✓ |

六个滑杆各自撤销回 0（每次都回读数值框确认）。撤销后的整幅与初始整幅比：
照片内部 `[960:1500, 60:1218]` **mean diff 0.000 / max 0 / 0 像素超阈**——
整图非零差异只来自状态栏时钟、撤销/重做按钮态和对比手柄。

---

## 6 门禁

| 门禁 | 结果 |
| --- | --- |
| `node engine-ohos/tests/arkts/gradeParams.test.mjs` | **23 passed / 0 failed** |
| `bash engine-ohos/tests/grade_kernel/run.sh` | **27 passed / 0 failed** |
| `bash engine-ohos/scripts/build-hap.sh --app` | exit 0，`dist/LATENT-v0.35.1-arm64-{unsigned,sign}.hap`（27,211,005 / 27,321,175 B），`.spv` 44 |
| `bash engine-ohos/scripts/verify-release.sh …-arm64-sign.hap` | **RESULT: PASS** |
| `python engine-ohos/scripts/check-invisibles.py .` | exit 0 |
| `python engine-ohos/scripts/check-fr-table.py` | 检查 103 个引用，问题 0 个 |

ArkTS 单测里还钉了两条「跨语言契约」，防止以后单边改动：

- `napi_init.cpp` 里 `out->temperature = v[0] … out->vibrance = v[5]` 的**下标顺序**必须等于 `GRADE_KEYS`；
- `grade_kernel.h` 里**不得出现** `set_params`（调色不改引擎）。

---

## 7 没有验证的部分（如实）

1. **A3 的 1600 vs 3400 直方图**：模拟器无 Vulkan，引擎跑不起来，只有 mock 链路。构造上一致（单一生产点），
   但「前 5 桶相对误差 ≤2%」这个数字没量。
2. **A1 的设备侧 `cmp`**：本版 A1 是宿主逐字节（基线循环原样抄写）。设备侧等真机：渲染两次同一参数、
   `cmp` 两个 `.rgba`。
3. **A2 的设备耗时**：表里是 Windows x86_64。鸿蒙侧要在真机上量 `regrade` 的 `wall_ms`
   （日志已带 `grade_ms=` 与 `wall_ms=`）。
4. **3400 档 170 ms > 120 ms**：见 §5 的说明，靠 2800/420 ms 的真实判据兜住，若总控认为不够，下一步加行级并行。
5. **基线白点截断**（`65535 → 0`）：v0.34.x 就有，本版中性路径原样保留、调色路径饱和。要不要修基线留给 B2。
6. **版本号**：本批次按任务书写 v0.35.0，但同树并行的「胶囊瘦身 / 市场取消数量上限」批次已把
   `app/AppScope/app.json5` 提到 **0.35.1（3501）** 并写了 v0.35.1 的验收项。本批**没有回退**版本号
   （回退会导致已装 0.35.1 的设备无法覆盖安装），合流后按总控定号。
7. **滑杆名**：UI 用短名（温度/色调/对比/亮度/饱和/鲜艳度），PRD FR-104 写的是全名
   （色温/色调/对比度/亮度/饱和度/鲜艳度），同一组滑杆，短名与印相页（曝光/M 滤镜…）的风格一致。

---

## 8 改动清单

| 文件 | 性质 |
| --- | --- |
| `app/entry/src/main/cpp/grade_kernel.h` | **新增** · 调色核（LUT + 中性短路） |
| `app/entry/src/main/cpp/napi_init.cpp` | 改 · `read_grade` / `write_rgba8` / `RenderSession` 第 5 参 + `grade16` 缓存 / `Regrade` / `GradeRgba8` / Init 注册 |
| `app/entry/src/main/cpp/types/liblatent/Index.d.ts` | 改 · `render` 可选第 5 参 + `regrade` + `gradeRgba8` |
| `app/entry/src/main/ets/model/gradeParams.ets` | **新增** · 纯函数模型 |
| `app/entry/src/main/ets/model/types.ets` | 改 · `RenderReport.grade_ms` / `cache` |
| `app/entry/src/main/ets/services/engineService.ets` | 改 · `renderSession` 带 grade、`regradeSession`、`gradeRgba8` |
| `app/entry/src/main/ets/services/projectStore.ets` | 改 · `Recipe.grade?` + 两处复制 |
| `app/entry/src/main/ets/viewmodels/EditorVM.ets` | 改 · grade 状态 / 提交 / 重调色 / 快照 / 撤销 / 导出前 flush |
| `app/entry/src/main/ets/pages/S2Editor.ets` | 改 · 第 6 页签、`gradeDeck`、chip 几何 |
| `app/entry/src/main/ets/model/editorGuide.ets` | 改 · `GRADE_ENTRIES` + 组 + 可视化 |
| `app/entry/src/main/ets/pages/S6Settings.ets` | 改 · 副标题「六个页签」 |
| `engine-ohos/tests/arkts/gradeParams.test.mjs` | **新增** · 23 项 |
| `engine-ohos/tests/grade_kernel/{main.cpp,run.sh}` | **新增** · 27 项 |

`engine-ohos/upstream/**` 零改动（`find engine-ohos/upstream -newermt "2026-11-06 14:00" -type f` 输出为空）。

---

## 9 v0.35.2：材料卡「!」徽标磨砂化 + 页签图标统一

> 用户原话（m14700）：「这个感叹号圆圈的位置都出图片了，然后现在看不清，你那个圆圈弄成磨砂的那种和上看的对比一样。
> 然后编辑界面的相纸tab 的大小和其他的边框的大小都不一致，而且这个图标不像是相纸」
> 证据：`qa_tmp/report-v0352-badge.md`（§2 徽标、§3 页签、§4 dump 表、§5 回归）。

### 9.1 徽标为什么看不清：负偏移 + 淡白底 + 灰字

v0.33.0 的写法是 `position({ right: -2, top: -2 })` + `backgroundColor('#16FFFFFF')` + `DARK.textTertiary`。
三件事一起坏：① 负偏移让直径 16vp 的圆有 2vp 跑到图片区**外面**，压在卡片间隙的黑底上（"位置都出图片了"）；
② `#16FFFFFF` 是 8.6% 白，在 Kodak Gold 的亮黄卡上等于没有底；③ `#7C8288` 灰字压黄底，对比度不足 —— 用户说的
"看不清"。参数区那颗 `helpBadge`（`15vp` 圆）没动：它压在 `DARK.bgSurface` 深底上，本来就看得清。

### 9.2 改法（`pages/S2Editor.ets#materialHelpBadge`）

| 项 | 改前 | 改后 | 理由 |
| --- | --- | --- | --- |
| 定位 | `right: -2, top: -2` | `right: 8, top: 8`（常量 `BADGE_INSET`） | 正偏移 ⇒ 圆**完全落在图片区**；8vp 是「不压在画面主体上、又不像贴边」的折中 |
| 直径 | 16vp | 18vp（常量 `BADGE_SIZE`） | 卡片图高 60vp 上下，18 是「看得见但不抢戏」；相纸/边框卡宽 48–63vp 时也只占 1/3 |
| 底 | `#16FFFFFF` 淡白 | `backgroundBlurStyle(BlurStyle.COMPONENT_THICK)` + `rgba(28,28,30,0.34)` | 磨砂：厚模糊把底下的黄/黑揉开，深色半透明保证白字有对比 |
| 描边 | 无 | `1vp rgba(255,255,255,0.28)` | 与编辑器分屏圆钮（`SPLIT_KNOB`：白圆 + `shadow({radius:8,…})`）同一套「浮在图上」的观感 |
| 阴影 | 无 | `radius 6 / rgba(0,0,0,0.45) / offsetY 1` | 亮底上把圆从卡面「抬」起来 |
| 字形 | 12vp `DARK.textTertiary` | 12vp `Color.White` + `textShadow({radius:3, rgba(0,0,0,0.55)})` | Kodak Gold（亮黄）与 Tri-X（近黑）两种底上都要读得出 |
| 热区 | `responseRegion` 24×24 | 不变（圆 18 → 外挑 3） | 24×24 是审核下限，也是「不盖住相邻卡片」的上限 |
| 兜底 | 无 | 三处卡片图的 `Stack` 加 `clip(true)` | 今后谁再把偏移写成负数，最多被裁掉，不会跑到别人卡片上 |

行为不变：「!」点击仍走 `tapAllowed('mat:…')` + `materialBadgeTapped()` 的 300ms 抑制，点「!」不切换材料
（实测：点第 3 张相纸的「!」→ 详情 sheet 打开、卡片名行像素与点之前**逐像素相同**，选中的还是第 1 张）。

### 9.3 页签图标：符号选择 + 同尺寸同基线

**符号验证**（`D:/Software/DevEco Studio/sdk/default/openharmony/toolchains/id_defined.json`，
`type == "symbol"`）：

| 候选 | 在符号表里 | 判定 |
| --- | --- | --- |
| `rectangle_on_rectangle` | ✅（`order` 命中，含 `_fill`） | **选它** |
| `doc_plaintext` | ✅ | 不选：是「带文字的文档」，读不出「一张相纸」 |
| `square_on_square` | ❌ 0 命中 | 不可用 |
| `photo` | ❌ 0 命中 | 不可用 |

**为什么选 `rectangle_on_rectangle`**：相纸的实体就是「一张纸」，这个符号是**两张叠起的矩形**——叠层正好对应
相纸成盒/成摞的实物形态，比四个点的 `circle_grid_2x2` 更像纸。`doc_plaintext` 的语义是文档，会被误读成「说明」。

**尺寸不一致的根因**：`sys.symbol` 的字形宽高各不相同（`movie` 是宽幅胶片、`square_dashed` 是细虚线框、
`circle_grid_2x2` 的墨迹只有中间四个点），而 v0.35.0 是直接把 `SymbolGlyph` 放进 `Column` 里靠 `fontSize(22)` 定大小
——dump 出来的每个 bounds 都不一样，看起来就是「相纸 tab 的大小和别的边框大小不一致」。
改法：加一层**定尺图标盒** `Stack(24×24)`（常量 `TAB_ICON_BOX`，字形 `TAB_ICON_SIZE = 22` 居中），
文字统一 `TAB_LABEL_SIZE = 11` / `TAB_LABEL_LINE = 14` 定高 + `textAlign(Center)`。
实测 6 个页签：图标盒 **84×84 px（24vp）**、字形 **77×77 px（22vp）**、标签 **78×49 px（11fp / 14vp）**，
三者的 y 起点分别为 2591 / 2595 / 2686，**六格完全一致**，六个格子宽 188–189 px（`layoutWeight(1)`）。
