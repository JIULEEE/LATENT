# v0.35.0 Sprint B1 调色层 —— 实施与锚点报告

> 范围：M1 原生核 / M2 应用层接线 / M3 六页签 UI / M4 单测与锚点。**几何（FR-106/107）不在本批**。
> 设备：模拟器 `127.0.0.1:5555`（x86_64，无 Vulkan，`--ps mockRender true`）。
> 版本：任务书要求 0.35.0 / 3500；**本树 `app/AppScope/app.json5` 现为 0.35.1 / 3501**（并行的胶囊批次已占用），
> 本批**没有回退**，合流后按总控定号（详见 §7-6）。文中产物名因而是 `LATENT-v0.35.1-*.hap`。

---

## §1 落点与常数

### 1.1 为什么在 16→8 循环里

`napi_init.cpp` 的 `write_rgba8`（本批从 `:361-381` 的内联循环抽成函数，现 `:474`）是全应用**唯一**把引擎
RGBA16 收成 8bit `.rgba` 的地方。调色插在这里 ⇒ 三个性质免费：量化只发生一次、预览与导出同字节、
全零时短路回旧字节。

| 消费方 | 入口 | 调色 |
| --- | --- | --- |
| 画布 / 导出 JPG | `render(tier='live'/'full'/'preview', …, grade)` → `write_rgba8` | ✅ |
| 只重调色 | `regrade(token,'live',grade,log)` → 缓存 16bit → `write_rgba8` | ✅ 引擎 0 次 |
| mock 渲染 | `gradeRgba8(buf,w,h,grade)`（8bit 原地） | ✅ |
| DI、胶片/相纸预览、诊断 | `RenderDI` / `renderSession` 不传第 5 参 | ⛔ 中性 |

### 1.2 常数表（照 `view_adjust.hpp`，逐项核对）

| 项 | 值 | 出处 |
| --- | --- | --- |
| `kPivot` | `0.3857` | `grade_kernel.h:62` |
| 温度 gain | `{1+0.35t, 1, 1−0.35t}`，`t=温度/100` | `grade_kernel.h` `make_tap` |
| 色调 gain | `g[1] = 1−0.22g`（**正 = 减绿 = 偏品红**） | 同上 |
| 对比 | `(c−kPivot)*(1+1.2k)+kPivot`，`k=对比/100` | `grade_kernel.h:110` |
| 亮度 | `pow(max(c,0), 1/(1+0.8b))` | `tone_at` |
| 饱和 | `c' = l + (c−l)(1+s)`，`l = 0.2126R+0.7152G+0.0722B` | `apply_tone` |
| 鲜艳度 | `k = 1 + v(1−clamp(max−min,0,1))` | `apply_tone` |
| LUT | `kLutBits = 12` / `kLutSize = 4096`，分箱中心 `x=(i*16+8)/65535` | `grade_kernel.h:65-66` |
| 量纲 | −100…+100，step 1，0 = 中性 | `model/gradeParams.ets#GRADE_SPECS` |

顺序：增益 → 对比 → 亮度 → 饱和 → 鲜艳度。参考实现里的阴影/高光/黑白点/曲线/暗角**不做**
（那些是印相页已有能力，FR-104 只要求 6 个滑杆）。

---

## §2 C++ 改动

### 2.1 `grade_kernel.h`（新增，只有标准头）

```
namespace latent_grade {
  struct Grade { double temperature, tint, contrast, brightness, saturation, vibrance; bool enabled; };
  inline void normalise(Grade*);                       // enabled = 任一 |v| > 1e-6
  inline void rgba16_to_rgba8(const uint16_t* src, uint32_t src_stride_px,
                              uint32_t w, uint32_t h, const Grade& g, unsigned char* dst);  // :176
}
```

- `!enabled` → 跑**与 v0.34.x 逐字相同**的整数循环（`(v+128)>>8`），一个字节都不多写。
- 否则：`make_lut(tap)` 建 3×4096 表（`:127`），像素 = `s >> 4` 查表 → `luma` → 饱和 → 鲜艳度 → `quantise`。
- `quantise` 在 `v8 > 255` 时**饱和到 255**（原因见 §5-基线缺陷）。
- 无 `std::thread`、无全局状态、无引擎头依赖 ⇒ 宿主单测直接 `g++ -O2 -I app/entry/src/main/cpp` 编译。

### 2.2 `napi_init.cpp`

| 位置 | 改动 |
| --- | --- |
| `:442` `read_grade` | 解析 `args[4]` / `args[2]` / `args[3]`：必须 `Array`、长度 ≥6、每项有限且 `|v|<1e9`，否则该通道 0；返回 false 时调用方保持 `Grade{}`（中性） |
| `:474` `write_rgba8(result, path, grade, &w, &h, &grade_ms)` | 调核 + 计时 + 写盘；`grade_ms` 进日志 |
| `:1198` `RenderSession` | `argc >= 5` 时读 grade；`:1244` 调 `write_rgba8` 并上报 `grade_ms`/`grade_enabled` |
| `:1251-1262` | `live` 成功后把 16bit 帧扁平化存进 `slot.grade16`（`rw*rh*8 ≤ kGradeCacheMaxBytes = 48 MiB`，`:74`） |
| `:1301` `Regrade` | `regrade(token,tier,grade,log)`；`:1332` 缓存缺失 → `{"ok":false,"stage":"cache","error":"no cached 16-bit frame for tier %s; call render() first"}`；`:1342` 调核 |
| `:1385` `GradeRgba8` | `gradeRgba8(buf,w,h,grade)`，8bit 原地：`wide[i] = src[i] << 8` → 核 → 写回（`(256v+128)>>8 == v`，恒等；**不能**用 `v*257`，那会把 254 抬到 255） |
| `Init()` 表 | `render` / `regrade` / `gradeRgba8` 三项注册 |

### 2.3 `types/liblatent/Index.d.ts`

```ts
export const render: (token: string, tier: string, reprint: boolean, logPath: string, grade?: number[]) => string;
export const regrade: (token: string, tier: string, grade: number[], logPath: string) => string;
export const gradeRgba8: (rgba: ArrayBuffer, width: number, height: number, grade: number[]) => void;
```

第一次构建就是因为漏了这三行而失败（`Expected 4 arguments, but got 5` 等 8 处错误）。

### 2.4 参数不走引擎键

`grep -c "set_params" grade_kernel.h` = 0；`ArkTS` 单测把这条钉成断言。引擎冻结（`engine-ohos/upstream/**`
零改动，`find … -newermt "2026-11-06 14:00"` 为空）。

---

## §3 ArkTS 接线（三处同步）

### 3.1 `model/gradeParams.ets`（纯函数）

`import type { SliderSpec }` 是唯一 import。导出：`GradeParams` / `GradeKey` / `NEUTRAL_GRADE` /
`GRADE_SPECS` / `GRADE_KEYS`（= 原生下标 ABI）/ `gradeSpecOf` / `getGrade` / `clampGrade` / `withGrade` /
`isNeutralGrade` / `sameGrade` / `gradeToArray` / `neutralGradeArray` / `gradeDelta` / `gradeJson` /
`parseGrade` / `formatGrade`。

### 3.2 三处同步

| 处 | 位置 | 若漏掉的症状 |
| --- | --- | --- |
| `Snapshot` | `viewmodels/EditorVM.ets:198`（字段）、`:1031`（`stateSnapshot`）、`applySnapshot`、`switchFilm` `:1485`、`switchPaper` `:1513` | 撤销后滑杆回 0 但画面没回 |
| `UndoLayer` | `export type UndoLayer = 'print' \| 'shoot' \| 'grade'`；`applySnapshot` 的 `grade` 分支 | 撤销被当印相处理，白跑一次重印 |
| `Recipe` | `services/projectStore.ets:39`（`grade?:`）、`:191`（save）、`:234`（load） | 重开项目调色丢失 |

另外导出前的 `flushPendingEdits()`（`:2391`）把 `gradeTimer` 一并落下。

### 3.3 提交 / 撤销 / 重调色

```
setGradeDraft(key, ui)         // :1672  只写字段 + dirty，首次变更时存 gradePending 快照
commitGrade()                  // :1681  480 ms 防抖
runGradeCommit()               // :1689  sameGrade 去重 → regradeLive('grade') → pushHistory(layer:'grade')
applySnapshot('grade')         //        → regradeLive('undo')
regradeLive(reason)            // :1711  mock: mockFrame + gradeRgba8 + publishFrame
                               //        真机: regradeSession(token,'live',grade,log)（:1739）
                               //        stage==='cache' → 退化 renderLive(true, job)
```

`renderLive` `:3115` 与 `renderExportPixels` `:2698` 都把 `gradeToArray(this.grade)` 作为第 5 参传给
`renderSession` —— **同一个数组、同一个生产点**（A3 的构造性证据）。

### 3.4 分屏对比只调成片一侧

扫描/对比的「原图」侧来自 `FrameStore` 里的原始帧，不经 `write_rgba8`，因此天然不调色。
模拟器实测（温度 +57）：原图半幅 ΔR +0.01 / ΔG −0.00 / ΔB 0.00；成品半幅 ΔR +20.3 / ΔB −21.2。

---

## §4 UI 布局实测

### 4.1 六页签（1260 px 胶囊，实测 bounds）

| 格 | bounds x（px） | 图标 | 标签 px / 格宽 |
| --- | --- | --- | --- |
| 胶片 | 61–249 | 22 | 44 / 188 |
| 印相 | 249–437 | 22 | 44 / 188 |
| 前期 | 437–625 | 22 | 44 / 188 |
| 边框 | 625–813 | 22 | 44 / 188 |
| 相纸 | 813–1001 | 22 | 44 / 188 |
| 调色 | 1001–1189 | 22 | 44 / 188 |

`uitest dumpLayout` 的标签节点：`胶片/印相/前期/边框/相纸/调色` 各 78×50 px、**单行不截断**，无换行、
无省略号。结论：六页签放得下，不需要退化为「图标 + 短标签」，也没有动 `DECK_PARAMS_H = 84`。

### 4.2 chip 行：第一版放不下（真实缺陷）

按通用几何（52 vp 宽 + `SPACE.l`=16）6 颗需要 392 vp，可用只有 328 vp ⇒ **第 6 颗「鲜艳度」整颗在
`Scroll` 视口外**，模拟器上只能看到 5 颗、要横滑才出来。

修法（只作用于页签 5）：`S2Editor.ets:104-105` `GRADE_CHIP_W = 44` / `GRADE_CHIP_SPACE = 8`
（6×44+5×8 = 304 vp < 328），`:3184` 与 `:3204` 按 `activeTab === 5` 切换。

修后实测（px）：温度 151–215、色调 333–397、对比 515–579、亮度 697–761、饱和 879–943、鲜艳度 1046–1141；
标签文字宽 ≤ 95 px（字号 9 fp，三字约 27 vp），无截断。

### 4.3 一个 chip 一个滑杆

`DECK_PARAMS_H = 84` 只容得下一个 60 vp 滑杆；6 个并排是 360 vp，要破 `design/14` 的高度或让参数区滚动，
两者都被 `design/15 §10` 否掉。所以调色页与印相页同构：上排 chip 选滑杆、下方大滑杆（`gradeDeck()` `:3534`，
`gradeSpecFor()` `:2877`）。**没有新增任何高度常量。**

### 4.4 说明（「!」）与撤销

- 6 条 `GRADE_ENTRIES`（`editorGuide.ets:414`）+ `EDITOR_GUIDE` 的「调色」组（`:461`）+ 6 条 `GUIDE_VISUALS`；
  说明页总条数从 57 → **63**（15/2/13/22/3/2/6），副标题由 `guideEntryCount()` 现算，已在设置页核到
  `编辑界面说明 · 六个页签、每个滑杆分别是什么、怎么用`。
- 滑杆标题旁的「!」`hasHelp()` = `findGuideEntry(label) !== null`，6 个滑杆名都能命中（截图中「温度 !」可见）。
- 撤销：顶栏 UNDO 生效（`undoCount` 增加），连续 6 次撤销全部回 0。

### 4.5 截图

`qa_tmp/shots/final_tab5.jpeg`（终版：六页签 + 六 chip + 温度 0 中性 + 分屏对比）、
`qa_tmp/shots/base_tab5.jpeg`（基准）、`qa_tmp/shots/iso2_温度.jpeg` / `iso2_色调.jpeg` / `iso2_对比.jpeg` /
`iso2_亮度.jpeg` / `iso2_饱和.jpeg` / `iso2_鲜艳度.jpeg`（各 +57）、`qa_tmp/shots/g_undo2.jpeg`（撤销后）。

---

## §5 锚点 A1 / A2 / A3 / A6

### A1 零调色逐字节相同 —— ✅

```
ok   A1 中性：257x193 stride=272 渐变图 逐字节相同
ok   A1 中性：随机 16bit（含 65535 / 0 / 65534 边界）逐字节相同
     198404 bytes 相同（含行填充垃圾字节）
```

基线函数 `legacy_rgba16_to_rgba8()` 是 v0.34.x 循环的**原样拷贝**，不是「等价重写」。
`stride = 272 > 257` 用于证明不碰行填充。

**一个顺带发现的基线缺陷（不是本版引入）**：`(65535+128)>>8 = 256` 截成 `uint8` ⇒ **0**，
即引擎写出的纯白在 v0.34.x 里落盘成黑点。调色路径的 `quantise` 因此饱和到 255；中性路径保持旧字节（A1 判据所在）。

### A2 耗时 —— ✅（宿主 x86_64，`g++ -O2`，含建表）

| 档 | 尺寸 | 调色 min / max | 中性短路 | 判据 |
| --- | --- | --- | --- | --- |
| 1600（live） | 1600×1067 | **38.7 / 40.7 ms** | 3.1 ms | ✅ < 120 ms |
| 3400（导出） | 3400×2267 | **170.4 / 178.6 ms** | 8.2 ms | ✅ < 600 ms |
| LUT 建表 | 3×4096 | **0.78 ms** | — | ✅ < 5 ms |

首版无 LUT 时是 338.8 ms / 1548.7 ms，才上 4096 项表（任务书要求的触发条件）。
3400 档 >120 ms 的取舍见 §7-4。**mock 日志里的 `grade_ms`（400–550 ms）是整条模拟链路，不是核耗时**。

### A3 预览 = 导出 —— 🟡 构造性满足，直方图未测

单一生产点 + 同一个 `gradeToArray(this.grade)`（`EditorVM.ets:2698` / `:3115`）+ mock 导出复用已调色的
`pixmap`。1600 与 3400 的「前 5 桶相对误差 ≤2%」需要能跑引擎的设备，模拟器无 Vulkan ⇒ **未测**。

### A6 撤销不进引擎 —— ✅

```
undo: request stack=2
undo: grade 调色
graded: reason=undo mock=1 900x600 grade_ms=471 enabled=1
```

两次 undo 之间**无 `render` 行、无 `set_params`**；下一次 undo 打出 `enabled=0`。提交侧：
`graded: reason=grade … enabled=1` + `history: push grade/调色 depth=1`。

### 方向与撤销的画面证据

基准（温度 0）成品半幅 `R99.8 G87.8 B99.3 Y91.2 σ27.8 C18.4`，每杆 +57：

| 滑杆 | dR | dG | dB | dY | dσ | dC | 方向 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 温度 | +18.9 | 0.0 | −18.8 | +2.7 | +0.1 | +21.1 | 偏暖 ✓ |
| 色调 | 0.0 | −10.4 | 0.0 | −7.4 | −0.2 | +9.3 | 偏品红 ✓ |
| 对比 | −0.6 | −8.8 | −0.8 | −6.5 | +9.1 | +12.7 | σ↑ ✓ |
| 亮度 | +32.9 | +33.6 | +32.4 | +33.3 | −3.2 | −1.2 | 变亮 ✓ |
| 饱和 | +5.0 | −1.9 | +4.8 | 0.0 | 0.0 | +10.6 | chroma↑ ✓ |
| 鲜艳度 | +4.6 | −1.8 | +4.3 | 0.0 | 0.0 | +9.7 | chroma↑ ✓ |

撤销后照片内部 `[960:1500, 60:1218]` 与初始比：**mean 0.000 / max 0 / 0 像素超阈**。

**过程中修的两处真错**：
1. 说明文案按轴名写成「色调 + 加绿」，实测 G 是**减**的 ⇒ 改成「往正走减绿（偏品红）」，建议值符号同步翻转。
2. `uitest uiInput drag` 会同时触发 pan-end 与单击 ⇒ **一次拖动提交两次**（日志两条 `graded`），
   撤销只回一步到中间值。单个 `uiInput click` 才是干净的一次提交（组件本身没改）。

---

## §6 门禁

| 命令 | 结果 |
| --- | --- |
| `node engine-ohos/tests/arkts/gradeParams.test.mjs` | **23 passed / 0 failed**（`ALL OK (gradeParams)`） |
| `bash engine-ohos/tests/grade_kernel/run.sh` | **27 passed / 0 failed**（`ALL OK (grade_kernel)`） |
| `bash engine-ohos/scripts/build-hap.sh --app --abi x86_64 --no-sign` | exit 0 · `LATENT-v0.35.1-x86_64-unsigned.hap` 27,355,463 B `59ed353d`（sign 27,463,281 B `10190086`） |
| `bash engine-ohos/scripts/build-hap.sh --app` | exit 0 · arm64 unsigned 27,211,005 B `9b43fe18` / sign 27,321,175 B `0185c7ab` · `.spv` 44 |
| `bash engine-ohos/scripts/verify-release.sh engine-ohos/dist/LATENT-v0.35.1-arm64-sign.hap` | **RESULT: PASS** |
| `python engine-ohos/scripts/check-invisibles.py .` | exit 0（`没有不可见字符`） |
| `python engine-ohos/scripts/check-fr-table.py` | `检查 128 个引用，问题 0 个`（本批新增 25 个引用全部解析通过） |
| 装包 + 启动 | `hdc install -r …x86_64-sign.hap` → `install bundle successfully`；六页签/六 chip/中性态截图见 §4.5 |

`gradeParams.test.mjs` 里有两条跨语言契约：`napi_init.cpp` 的 `out->x = v[i]` 下标顺序必须等于
`GRADE_KEYS`；`grade_kernel.h` 不得出现 `set_params`。

---

## §7 未验证 / 已知边界

1. **A3 直方图**（1600 vs 3400 前 5 桶 ≤2%）：模拟器无 Vulkan，只有 mock 链路可跑 ⇒ 未测。
2. **A1 设备侧 `cmp`**：本版 A1 是宿主逐字节（基线循环原样抄写）。设备侧需真机渲染两次同参数再 `cmp` 两个 `.rgba`。
3. **A2 设备耗时**：表内是 Windows x86_64；鸿蒙侧要在真机看 `regrade` 的 `wall_ms`（日志已带 `grade_ms=` / `wall_ms=`）。
4. **3400 档 170 ms > 120 ms**：120 ms 是 live 档内部预算；导出档一帧只调一次色，实际判据是
   FR-104②「渲染+调色 ≤2800 ms」「只重调色 ≤420 ms」。要再压就加行级并行（`std::thread`，8 核约 4×），
   本版没做——不引入线程也就没有线程不确定性。
5. **基线白点截断**（`65535 → 0`）：v0.34.x 已有，中性路径原样保留（A1 判据），调色路径饱和。修基线留给 B2。
6. **版本号**：`app.json5` 现为 **0.35.1 / 3501**（并行胶囊批次在 15:59 改的，注释也写成 v0.35.1），
   而任务书要求 0.35.0 / 3500。本批**未回退**（回退会让已装 0.35.1 的设备无法覆盖安装），
   `doc/00` 头部与本批条目按任务书写 v0.35.0 并注明产物名是 `v0.35.1`。合流后由总控定号。
7. **滑杆名**：UI 用短名（温度/色调/对比/亮度/饱和/鲜艳度），PRD FR-104 写全名
   （色温/色调/对比度/亮度/饱和度/鲜艳度）；同一组滑杆，短名与印相页（曝光 / M 滤镜…）风格一致。
8. **mock 下的「调色耗时」不可引用**：`grade_ms=471` 含 `mockFrame` 整条链路，只在 A6 用于证明
   「没有引擎调用」，不用于 A2。
9. **六页签在更窄屏（360 vp 以下）未测**：本机 1276 px ≈ 360 vp，六格 188 px 已是最紧的一档；
   更窄屏要等真机或改窗口尺寸再量。
10. **几何（FR-106/107）**：另一子代理的范围，本批未触碰 `model/cropMath.ets` 与 `quarter_turns` 提交链。

---

## 16 行摘要

1. 调色插在引擎之后、`write_rgba8` 那一次 16→8 量化里，全应用唯一生产点 ⇒ 预览=导出、量化一次、全零短路。
2. 新 `grade_kernel.h`（单头文件、无引擎依赖）：`kPivot=0.3857`、gain `{1+0.35t,1−0.22g,1−0.35t}`、对比 1.2、亮度 0.8、饱和、鲜艳度 `1+v(1−chroma)`。
3. 前四步逐通道 ⇒ 3×4096 LUT（建表 0.78 ms）；后两步跨通道留在循环里。
4. A1：中性 path 与 v0.34.x 逐字节相同，`cmp` **198404 B**（含行填充），渐变 + 随机 16bit 双样本。
5. A2：1600×1067 **38.7 ms**、3400×2267 **170.4 ms**、中性短路 3.1/8.2 ms（宿主 x86_64 -O2）。
6. 参数走 `render`/`regrade` 的可选第 5 参 `number[6]`，不新增引擎键；`read_grade` 缺参/脏值一律中性。
7. `regrade` 用缓存的 16bit 帧（48 MiB 上限）重跑核；`gradeRgba8` 给 mock 链路做 8bit 原地（`v<<8` 恒等）。
8. `model/gradeParams.ets` 纯函数（零 @kit），23 项 ArkTS 单测含「下标顺序 = GRADE_KEYS」「核里无 set_params」两条跨语言契约。
9. 三处同步全部落地：`Snapshot`（含 switchFilm/switchPaper）、`UndoLayer: 'grade'`、`Recipe.grade?` + 两处逐字段复制；导出前 flush 也带 grade。
10. 撤销 = 重调色：日志 `graded: reason=undo`，两次 undo 之间零 `render:`/零 `set_params`（A6 ✅）；撤销后画面与初始 mean 0.000 / max 0。
11. 第六页签落地：六格各 188 px、标签 44 px 不截断；**chip 行第一版放不下**（392 vp > 328 vp），改页签 5 专用 44/8 后六颗全可见。
12. 「调色」页 = chip 选滑杆 + 下方一个 `PrintSlider`，不破 `DECK_PARAMS_H = 84`（六个并排 360 vp 被 design/15 §10 否掉）。
13. 6 条说明进 `GRADE_ENTRIES`（说明页 57 → **63** 条），方向文案由实测反推（「色调 +」其实是减绿，已改）。
14. 模拟器六杆各 +57 全部方向正确，分屏对比原图半幅 Δ≤0.01（对齐 Android `!g_result_is_source`）。
15. 门禁：ArkTS 23 / 宿主 27 全过；arm64 + x86_64 构建 exit 0；`verify-release.sh` **PASS**；invisibles 0；FR 表 128 引用 0 问题。
16. 未验证：A1 设备侧 `cmp`、A2 设备耗时、A3 直方图（无 Vulkan）；3400 档 170 ms 靠 2800/420 ms 判据兜住；基线 `65535→0` 白点截断留 B2；版本号 0.35.0（任务书）vs 0.35.1（树内）待总控定。
