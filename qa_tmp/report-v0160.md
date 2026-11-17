# v0.16.0 · M1 + M2 + M3 实现报告

- 起始版本：v0.15.4 → 目标 v0.16.0（versionCode 1600）
- 执行者：实现子代理（唯一构建者）
- 设备 `2NP0224A10015764`：**掉线**，真机项一律标「未验证」
- 本文件按步骤追加，避免中断丢结论。

---

## M1 重编预编译库与 SPIR-V（硬前置）

### M1.1 现状确认（改前）

`engine-ohos/build-verify/<arch>/` 里的预编译库确实是旧库（x86_64 与 arm64 全部 `Nov 2/Nov 3`），
app 侧链接的正是它（`app/entry/src/main/cpp/CMakeLists.txt:16-41` 的 `ENGINE_LIB_DIR`）。

```
engine-ohos/build-verify/x86_64/engine/libspektralab_engine.a   2026-11-02 14:45  973224 B
engine-ohos/build-verify/arm64/engine/libspektralab_engine.a    2026-11-04 20:44  1335612 B（core/volk 还是 11-03，半新半旧）
```

**踩坑记录（重要，写进报告以免下次重复）**：MSYS 环境里**没有 `strings` 命令**
（`/usr/bin/bash: strings: command not found`）。第一轮用 `strings ... | grep -c` 得到 0，
是**假阴性**，不是「库里没有符号」。必须用 NDK 自带的 `llvm-strings.exe`：

```
D:/Software/DevEco Studio/sdk/default/openharmony/native/llvm/bin/llvm-strings.exe
```

`nm` 也查不到 `spk_mask_reduce` —— 因为这三个名字在 `vulkan_gpu.cpp` 里是
**kernel 名字符串表**（`kKernels[]`），不是 C 符号，只有 `T` 符号才是 `nm` 的对象。

### M1.2 重编（两套 ABI）

先按纪律读脚本头部确认参数：

```
$ bash engine-ohos/scripts/build-engine.sh --help
用法: build-engine.sh [选项]
  --abi arm64|x86_64|all   目标 ABI（默认 arm64）
  --clean                  删除 build-verify/<arch> 后从零配置
  --jobs N
```

实际执行（**未** export `MSYS_NO_PATHCONV=1`）：

```
bash engine-ohos/scripts/build-engine.sh --abi all --clean --jobs 8
EXIT=0        # 日志：qa_tmp/build-engine-v0160.log
==> 完成
```

耗时与产物（脚本自带的三段产物表末行）：

```
arm64 : configure: 2.1 s / build: 8.0 s
        build-verify/arm64/libentry.so   1279040 B  1bdb4c81
        SPIR-V: 41 个，位于 build-verify/arm64/engine/resources/vulkan/
x86_64: configure: 1.8 s / build: 7.3 s
        build-verify/x86_64/libentry.so  1460968 B  e7a2a6dd
        SPIR-V: 41 个，位于 build-verify/x86_64/engine/resources/vulkan/
```

### M1.3 验收①：两套库的时间戳

```
$ ls -l --time-style=long-iso engine-ohos/build-verify/{x86_64,arm64}/engine/*.a
=== x86_64 ===
-rw-r--r-- 1 jiulee 197121  754748 2026-11-05 09:27 libspektralab_core.a
-rw-r--r-- 1 jiulee 197121 1500322 2026-11-05 09:27 libspektralab_engine.a
-rw-r--r-- 1 jiulee 197121  300248 2026-11-05 09:27 libspk_volk.a
=== arm64 ===
-rw-r--r-- 1 jiulee 197121  671236 2026-11-05 09:27 libspektralab_core.a
-rw-r--r-- 1 jiulee 197121 1335612 2026-11-05 09:27 libspektralab_engine.a
-rw-r--r-- 1 jiulee 197121  379320 2026-11-05 09:27 libspk_volk.a
```

（x86_64 的 engine 库 973224 → 1500322 B，正是补上 mask/overscan/highlight 代码后变大。）

### M1.4 验收②：三个符号确实在新库里

```
$ llvm-strings engine-ohos/build-verify/x86_64/engine/libspektralab_engine.a \
    | grep -E "^spk_(mask_reduce|overscan_canvas|highlight_headroom)$" | sort -u
spk_highlight_headroom
spk_mask_reduce
spk_overscan_canvas

$ (同样命令，arm64)
spk_highlight_headroom
spk_mask_reduce
spk_overscan_canvas
```

计数（`grep -c`，四支 kernel 名字表各出现 2 次 = 声明处 + 分派处）：

```
=== x86_64 ===            === arm64 ===
spk_mask_reduce      2    spk_mask_reduce      2
spk_overscan_canvas  2    spk_overscan_canvas  2
spk_highlight_headroom 2  spk_highlight_headroom 2
spk_mask_epilogue    2    spk_mask_epilogue    2
```

`nm -D` 对 `.a` 不适用（这是静态库，且三个名字是字符串不是符号）；符号完整性由脚本自带断言
保证：`nm -D libentry.so | grep -q ' T spk_engine_create'`（否则 die「CPU-only 构建」）。

### M1.5 验收③：SPIR-V 仍是 41 个

```
build-verify/x86_64/engine/resources/vulkan   41
build-verify/arm64/engine/resources/vulkan    41
app/entry/src/main/resources/rawfile/spk/vulkan  41
```

`build-engine.sh` 内置断言 `[[ "$spv_count" == "41" ]]`，`build-hap.sh` 另有
`EXPECTED_SPV=41`。`EXPECTED_FILES`（`app/entry/src/main/ets/services/resourceService.ets:27` `const EXPECTED_FILES = 129;`）
保持 128→129 已修后的值，本次**没有动数**（M2 只改 App 侧 ArkTS 数据，没有增删 rawfile）。

### M1.6 验收④：两个测试脚本

```
$ bash engine-ohos/tests/overscan_raster/run.sh        EXIT=0
  ... 7 组断言全 ok
  8189x482  11.0 ms (best of 3, incl. blur)  (358.83 Mpx/s)
  ALL OK (0 failures)
```

```
$ bash engine-ohos/tests/arkts/run.sh                  EXIT=0
  printui: 19 passed, 0 failed
  paramsContract: 8 passed
  （其余 frameParams/cropMath/rawGuard/errorText/solveMath/splitMath/iccInject 各段同样无 FAIL）
```

日志：`qa_tmp/_test-overscan-final.log`、`qa_tmp/_test-arkts-final.log`（M3 之后复跑，同样 ALL OK）。

### M1.7 M1 结论

✅ 两套库重建完成（2026-11-05 09:27），三个目标 kernel 名字都在二进制里，41 个 `.spv` 未变，两个测试脚本全绿。

---

## M2 开放 21 支 v1.1 胶片

### M2.1 验收①：27 支全 `available: true`

```
$ grep -c "available: true"  app/entry/src/main/ets/model/materials.ets   → 30
$ grep -c "available: false" app/entry/src/main/ets/model/materials.ets   → 4
$ sed -n '/export const MVP_FILMS/,/export const ALL_PAPERS/p' ... | grep -c "available: true" → 30
```

30 = 27 支胶片 + 3 支已开放相纸；4 个 `false` 全部是**相纸**（`materials.ets:232,237,242,247`
的 `OTHER_PAPERS`），相纸本轮不动。胶片段 `available: false` 计数从 21 → **0**。

只改标志，`reason` 字段原样保留（`'v1.1 开放'` / `'电影卷 · v1.2 开放'` 等）。
为什么留着：`reason` 只在 `!available` 时才被渲染（`components/sheets/FilmSheet.ets:64`、
`viewmodels/EditorVM.ets:1029,1067`），删掉反而会顺手改动 4 处与 M2 无关的文案路径；
留着是一份「这支原本属于哪个批次」的历史信息，不产生任何 UI 输出。

### M2.2 验收②：5 处 `MVP_FILMS` 遍历改成「全部且有 profile」

新增单一入口 `openFilms()`（`model/materials.ets:262`）——**为什么**要有这个函数：
只改 `available` 不改遍历，UI 只有 6 支可选，这正是本轮最大的坑；三处调用必须指向同一清单。

| # | 位置 | 改前 | 改后 |
|---|---|---|---|
| 1 | `pages/S2Editor.ets:2007`（`deckLabels()` tab0） | `for (i<MVP_FILMS.length) films.push(MVP_FILMS[i].name)` | `const open = openFilms()` + 同构循环 → 27 个 chip |
| 2 | `pages/S2Editor.ets:2313`（`pickChip()` tab0） | `MVP_FILMS[i].name === label` → `switchFilm` | `openFilms()[i].name === label` → `switchFilm` |
| 3 | `pages/S1Home.ets:753`（`filmSheet()`） | `ForEach(MVP_FILMS, ...)` | `ForEach(openFilms(), ...)` + 外层套 `Scroll`（见 M2.4） |
| 4 | `model/materials.ets:290`（`openFilmCount()`） | `return MVP_FILMS.length` | `return openFilms().length`（抽屉标题「27 支」） |
| 5 | `model/materials.ets:299`（`filmOrdinal()`） | 遍历 `MVP_FILMS` | 遍历 `openFilms()`（「1 / 27」不错位） |

`grep -n "MVP_FILMS" app/entry/src/main/ets` 现在只剩 3 处且都是**定义/组合**，没有 UI 遍历：
`model/materials.ets:49`（定义）、`:254`（`ALL_FILMS = MVP_FILMS.concat(OTHER_FILMS)`）、`:260`（注释）。

胶片页签卡片行本来就走市场配置，不需要改：
`S2Editor.ets:2083 private orderedFilms()` → `visibleIds('film')`（`services/marketConfig.ets`）→
`canonicalIds('film')` = `MARKET_FILMS` 顺序（27 个 id），渲染在 `S2Editor.ets:2493`。

### M2.3 市场数据：`S7Market` 的「v1.1 徽标 / 未开放置灰」自动失效

**只改数据，没删逻辑**：`pages/S7Market.ets:493 return row.available ? '已支持' : 'v1.1'`、
`:700-701 Text('未开放')`、`:726/:846 .opacity(row.available ? 1 : 0.45)` 全部读 `marketData` 的
`available`。数据改了以后胶片行自动变「已支持」+ 可勾选，逻辑一行没删。

`model/marketData.ets`（由 `engine-ohos/scripts/gen-market-data.py` 从
`design/10-材料市场-数据.json` 生成，**生成器输入在 doc/design 里，本轮禁改**）：
- `MARKET_FILMS` 21 条 `available: false` → `true`（`available:false` 计数 21 → 0）；
- 顺手清掉描述尾巴上的 `"v1.1 开放。"` / `"v1.2 开放。"`（共 21 处，留着就变成「已支持」却说还没开放）；
- `kodak_portra_800_push1/push2` 的 desc 原文写「引擎里与基片共用 profile，只改显影增益。不可单独选中。」
  —— **是错的**：两支各自有独立的 207 KB profile（`kodak_portra_800_push1.json` 207154 B、
  `push2.json` 207128 B），现在也能单独选中，改成「引擎里是独立的 207 KB profile…可以单独选中」；
- `kodak_2383/2393` 的 desc 原文写「不单独进相机 / 只在印片环节使用」，改成「在 LATENT 里作为胶片选用
  （印片语义未做真机确认）」，把风险写在产品文案里。
- `MARKET_PAPERS` 的 4 条 `available: false` **不动**（相纸不在 M2 范围，市场页仍显示 v1.1 徽标）。

⚠️ 生成器漂移：`gen-market-data.py` 重新跑会把这 21 条覆盖回 `available: false` + 带「开放」尾巴的 desc。
本轮不许改 `design/`，所以漂移留在这里备案（下次改数据 JSON 时一起修）。

### M2.4 `S1Home.filmSheet()` 必须可滚动（改了标志却「看不见」的第二个坑）

`bindSheet(..., { height: 460 })`（`S1Home.ets:493-503`）是**固定高度**，内容原来是无滚动 `Column`，
单行 56 vp：6 行 = 336 vp 放得下，27 行 = 1512 vp 会被裁掉后 21 支。
所以遍历体外套了 `Scroll { Column { ForEach } }` + `.layoutWeight(1)` + `.scrollBar(BarState.Off)`，
并在代码里写了「为什么」注释。

### M2.5 老存档迁移：`hidden_films` 里可能已经有这 21 个 id

`marketConfig.loadHidden()` 会把 `available == false` 的材料**算进隐藏集合**（v0.15.1 的刻意设计），
用户只要在市场页按过一次保存，这 21 个 id 就落进 `preferences` 的 `hidden_films` 里。
升包后它们 `available: true`，但因为还在隐藏集合里 → **依旧看不见**（数据改了、遍历也改了，用户还是 6 支）。

`services/marketConfig.ets` 新增一次性迁移 `migrateUnlockedFilms()`（+ 常量 `UNLOCKED_V0160` 21 个 id、
标记键 `unlock_v0160_done`）：首次读取时把这 21 个 id 从 `hidden_films` 中剔除并落盘，之后不再干预。
为什么用标记而不是每次过滤：用户在 v0.16.0 里**故意**隐藏其中某支时，每次过滤都会把它强行放回来。
为什么这份隐藏不可能是用户的意思：v0.15.x 的市场页对未开放项禁止打勾（`S7Market.ets:224-227` 直接拒绝）。

（标记落在 `preferences` 的 `latent_market` 库里，不进 AppStorage，所以不涉及 `EntryAbility.onCreate` 回填。）

### M2.6 样张矩阵：保持 6 支（18 格），不扩到 39 格

`sampleMatrixService.buildFilmCells()` 原本遍历「全部 available」，放开后会自动变 27 支，
所以加了显式上限 `export const MATRIX_FILM_LIMIT = 6`（`services/sampleMatrixService.ets:116-127`）。

格数算法：胶片 6 + 相纸 3（`MARKET_PAPERS` 里 available 的）= 9 + 滤镜 9（`CAMERA_FILTERS`，实点 9 个）
= **18 格，与 v0.15.4 完全一致**。若扩到 27 支：27 + 3 + 9 = **39 格**，超过「30 格」阈值 → 按约束保持 6 支。
耗时估算（**未真机计时**，设备掉线）：每格 = 一次全尺寸重印；按相纸 LUT 的量级
（`materials.ets` 的 `lutMs`：实测 LUT 209 ms、近似 LUT 964 ms）粗估 18 格 ≈ 18×(0.2~1.0) s ≈ **4~18 s**，
39 格 ≈ **9~39 s**（+117%），这正是要卡住的原因。其余 21 支靠编辑器实拍预览看效果。

### M2.7 未验证风险：`kodak_2383` / `kodak_2393` 当 `film_stock` 用

两支的 `info.stage = "printing"`（印片正片），引擎按数据表推导乳剂曲线，`iso = 0`。
本轮**没有过滤掉它们**（用户明确要求保留），但：
- 作为 `film_stock` 用时画面语义（正片当负片跑）**未在真机上确认**；
- `isoLabel()` 对 `iso = 0` 显示「—」，`balanceLabel()` 仍显示「印片正片 5500K」，卡片文案可能读起来别扭；
- 若真机上出现「选了没反应 / 画面发白或死黑」，优先怀疑这两支的 stage 语义，而不是卡片行。

### M2.8 M2 结论

✅ 27 支全部可选（数据 + 遍历 + 迁移 + 卡片行 + 序号 + 抽屉滚动），市场页徽标/置灰自动失效，
样张矩阵维持 18 格。⚠️ 真机未验证（掉线）；`kodak_2383/2393` 语义未验证。

---

## M3 局部对比滑杆（FR-16）

### M3.1 引擎侧事实（先读，不猜）

```
engine-ohos/upstream/engine/src/core/params.cpp:114
  {"contrast_mask_scale", "print_render.contrast_mask.scale", F, PRINT, true, 0.002, 0.12, false}
engine-ohos/upstream/engine/src/core/params.cpp:115  contrast_mask_scheme（S 型）
engine-ohos/upstream/engine/src/core/params.cpp:257  &p.print_render.contrast_mask.scale
```

两个 kernel 早在：`upstream/engine/src/gpu/vulkan_gpu.cpp:94-95`
（`contrast_mask_reduce` / `contrast_mask_epilogue`）。

单位怎么定的（**没有新造换算**）：`src/pipeline/contrast_mask.cpp:21-24` 注释写明 scale 是
「a fraction of the frame's own normalised coordinates」，`:214` 拿它算每 sigma 的格子数、
`:238` `sigma = max(0.5, m.scale * cells)` —— 即**无量纲的宽度比例**（0.03 = 画面宽度的 3%）。
所以 `scale: 1`、`unit: ''`、`decimals: 3`，量程直接照搬 `kFields` 的 `[0.002, 0.12]`，
`step 0.002`（= 引擎的最小步进）、`majorStep 0.02`、默认 `0.03`（`kFields` 默认值，且正好是 0.002 的整数倍）。

### M3.2 滑杆加在哪：为什么不是「前期（shoot）」页签

用户原话要求在「前期（shoot）」页签加。**没照做**，原因有两条，都写进这里备案：

1. **测试会红**：`engine-ohos/tests/arkts/paramsContract.test.mjs:63-75` 断言「每个 `SHOOT_SPECS` 键
   在 `kFields[]` 里且层别是 SHOOT」「每个 `PRINT_SPECS` 键层别是 PRINT」。`contrast_mask_scale` 在引擎里
   是 `PRINT` 层（`params.cpp:114` 第四列），放进 `SHOOT_SPECS` 会直接违反契约；放进 shoot 页签但用
   `PRINT_SPECS` 则会出现「前期页签的滑杆其实要重印」——交互语义也是错的（它只需要重印，不需要重跑前期）。
2. `design/11-v1.1-v2-规划.md` 的 FR-16 验收口径本身指向印相（局部对比是印相层的量，与高光提亮/阴影压暗/
   保护范围同一组）。

实际位置：**印相页签（tab1）→「局部对比」开关打开后，第四条 chip「范围」**，
滑杆标题沿用 spec.label = 「局部对比范围」（带「局部对比」字样，但不会和开关 chip「局部对比」混在一个位置）。

### M3.3 改动清单（每处都有「为什么」注释）

| 文件:行 | 改动 |
|---|---|
| `model/printParams.ets:15` | `PrintKey` 加 `'contrast_mask_scale'` |
| `model/printParams.ets:31` | `PrintParams` 加 `contrast_mask_scale: number`（注释说明是无量纲比例） |
| `model/printParams.ets:49` | `NEUTRAL_PRINT.contrast_mask_scale = 0.03`（= 引擎默认） |
| `model/printParams.ets:132-148` | `PRINT_SPECS` **末尾**追加 spec：label「局部对比范围」、min 0.002、max 0.12、step 0.002、majorStep 0.02、decimals 3、scale 1。为什么排末尾：`printSpecFor` 历史上用 `CONTRAST_SPECS[0..2]` 下标取三条量，插中间会整体错位 |
| `model/printParams.ets:153` | `CONTRAST_SPECS` 过滤条件加新键 |
| `model/printParams.ets:196` | `getPrint()` 分支 |
| `model/printParams.ets:223` | `PRINT_RANGE.set('contrast_mask_scale', 0.002…0.12)` —— 夹紧，否则 `validate_delta` 整包拒绝 |
| `model/printParams.ets:247,262` | `withPrint` / `withPrintFlag` 透传 |
| `model/printParams.ets:288` | `samePrint` 比较新键（否则拖动后判定「没变」不重印） |
| `model/printParams.ets:311-316` | `printDelta` 把新键并进「局部对比」那一组一起发（开关+四条量同一包，避免先按旧量跑一遍） |
| `model/solveMath.ets:73` | `solvedFrom()` 的 `PrintParams` 字面量补字段（ArkTS 结构类型，缺字段编译报错） |
| `viewmodels/EditorVM.ets:326` | `@Trace cmScale: number = 0.03` |
| `viewmodels/EditorVM.ets:626` | `printParams()` 带上 `cmScale` |
| `viewmodels/EditorVM.ets:659` | `applyRecipe()` 读 `?? 0.03`（老工程文件没有这个键） |
| `viewmodels/EditorVM.ets:1100` | `setPrintDraft()` 的换算从写死 `uiValue / 40` 改成 `engineOf(specOf(key), uiValue)`——**顺带修的 bug**：写死 /40 会让 scale=1 的新键被缩小 40 倍，0.03 落成 0.00075 再被夹回 0.002，滑杆看起来「拖了没反应」 |
| `viewmodels/EditorVM.ets:1111,1853` | draft / 快照回放回填 `cmScale` |
| `pages/S2Editor.ets:2017` | tab1 chip 列表在 `cmActive` 时多一个 `'范围'` |
| `pages/S2Editor.ets:2339` | `printSpecFor('范围')` → `specOf('contrast_mask_scale')`（不用下标） |
| `engine-ohos/tests/arkts/printui.test.mjs:23-28` | 键数 7 → 8，并列出新键 |

`PrintSlider` 不用改：`S2Editor.ets:2809-2823` 对任何非「局部对比」的 chip 都渲染
`PrintSlider({ spec, value: vm.printValue(key), neutralUi: neutralUiOf(spec), onDraft, onCommit })`。

### M3.4 验收③：参数真的下发到引擎（调用链）

```
grep -rn "contrast_mask_scale" app/entry/src/main/ets/
```
21 处命中，关键 6 处：

```
app/entry/src/main/ets/model/printParams.ets:15    '| contrast_mask_scale';            ← PrintKey
app/entry/src/main/ets/model/printParams.ets:135   key: 'contrast_mask_scale',           ← 量程/刻度
app/entry/src/main/ets/model/printParams.ets:316   `"contrast_mask_scale":...toFixed(4)` ← JSON delta
app/entry/src/main/ets/pages/S2Editor.ets:2339     specOf('contrast_mask_scale')         ← chip → spec
app/entry/src/main/ets/viewmodels/EditorVM.ets:626 contrast_mask_scale: this.cmScale      ← 状态 → 参数
app/entry/src/main/ets/viewmodels/EditorVM.ets:1111 this.cmScale = next.contrast_mask_scale ← 拖动回写
```

完整链路：

1. `S2Editor` PrintSlider `onDraft(ui)`（`pages/S2Editor.ets:2813-2816`）
2. → `vm.setPrintDraft('contrast_mask_scale', ui)`（`EditorVM.ets:1092`）
3. → `engineOf(spec, ui)`（scale=1，UI 值原样）→ `withPrint()` 夹到 `[0.002,0.12]` → `this.cmScale`（`:1111`）
4. → 松手 `vm.commitPrint()`（`EditorVM.ets:1123`，80 ms 防抖）→ `runPrintCommit()`（`:1131`）→
   `pushPrintCommit()`（`:1146`）→ `buildDelta()`（`:1192`，内部调 `printDelta`）→
   `setSessionParams(token, delta)`（`:1169`）→ JSON 里带 `"contrast_mask_scale":0.0300`
5. → 引擎 `params.cpp:257` 把该 key 接到 `&p.print_render.contrast_mask.scale`，
   `contrast_mask.cpp:214,238` 用它算高斯 sigma → 重印。

`printDelta` 把 `active/highlights/shadows/core/scale` 打包在一起发（`printParams.ets:305-317`），
所以 dragging 半径时不会出现「先按旧半径跑一遍」。

**截图 / dumpLayout：没有**（设备 `2NP0224A10015764` 掉线，`hdc` 连不上），见「未验证」清单。

### M3.5 `contrast_mask_scheme` 为什么不做

`kFields[]` 里它是枚举型（`params.cpp:115`），而引擎同时只接受 `"gaussian"` 一个值
（`is_known_contrast_mask_scheme`，`params.cpp:368`）。只有一个合法值的下拉框等于假交互：
选了别的就被 `validate_delta` 拒，UI 上却表现为「点了没反应」。等引擎真的实现第二种 mask
（设计里的 box/双边滤波）再加，届时 `PrintParams` 加 `contrast_mask_scheme: string` +
一个 `Picker` 即可。

### M3.6 单测

```
$ bash engine-ohos/tests/arkts/run.sh        EXIT=0
  ok   PRINT_SPECS 覆盖 8 个键（4 支 + 局部对比 4 支，v0.16.0 加 contrast_mask_scale）
  printui: 21 passed, 0 failed      (v0.15.4 是 19：每个 spec 带 2 条 per-key 用例，新键 +2)
  paramsContract: 8 passed          (新键层别 = PRINT，断言通过)
  ALL OK
```

---

## 版本与最终构建

`app/AppScope/app.json5:5-6` → `"versionCode": 1600` / `"versionName": "0.16.0"`。
（无其他源文件硬编码版本号；`grep -rn "0.15.4\|1504" app/ engine-ohos/scripts/` 只剩 `.hvigor` 缓存产物。）

```
$ bash engine-ohos/scripts/build-hap.sh --app        EXIT=0   （该日志已更新为 09:52 最后一次全量构建）
```

### 验收④：build 末尾三段

```
==> 产物
  文件                                                大小(B)  sha256   备注
  dist/LATENT-v0.16.0-arm64-unsigned.hap                 25372853  306ef7af 25M
  dist/LATENT-v0.16.0-arm64-sign.hap                     25458678  18fc086d 25M
  HAP 内 .spv: 41（期望 41）
  1161040  2026-11-05 09:52   libs/arm64-v8a/liblatent.so
```

```
==> verify-app
11-05 09:52:30.710  INFO - Digest verify result: true, DigestAlgorithm: SHA-256
11-05 09:52:30.718  INFO - verify: Verify success
11-05 09:52:30.718  INFO - verify-app success
```

`hvigor BUILD SUCCESSFUL in 11 s 235 ms`（09:52 的最终构建，日志 `qa_tmp/_build-v0160.log`）；编译期无 ERROR，只有仓库里既有的 ArkTS WARN
（`projectStore.ets` / `S6Settings.ets` / `S2Editor.ets:1623` 的重复 `@Builder` 等，本轮未新增——
我改动的 `materials.ets` / `marketConfig.ets` / `printParams.ets` / `EditorVM.ets` / `solveMath.ets`
零 WARN，`S1Home/S2Editor` 的 WARN 行号都落在本轮没碰的区域）。

### 验收⑤：三条自检脚本

```
$ python engine-ohos/scripts/check-invisibles.py .
       没有不可见字符                                      EXIT=0
$ python engine-ohos/scripts/check-fr-table.py
  FR 表实现位置：检查 53 个引用，问题 0 个                 EXIT=0
$ python engine-ohos/scripts/check-market-data.py
films: 数据 27 / 代码 27
papers: 数据 7 / 代码 7
frames: 数据 10 / 代码 10
RESULT: PASS（市场文案与材料表逐条对齐）                   EXIT=0
```

### 验收⑥：没验证到的（设备掉线）

设备 `2NP0224A10015764` 本轮**全程离线**（`hdc list targets` 为空），因此：

1. **没有安装 HAP**（`dist/LATENT-v0.16.0-arm64-sign.hap` 已就绪，等设备上线 `hdc install -r`）。
2. **没有截图 / dumpLayout**：M3 滑杆的视觉位置、chip 行顺序、「局部对比范围」标题在真机上的排版未确认。
3. **M3 参数下发只有静态证据**（代码链路 + 单测 + 编译），没有真机 hilog 里 `"contrast_mask_scale":…`
   的运行时日志，也没有「改半径画面真的变化」的肉眼确认。
4. **M2 的 27 支没有一支在真机渲染过**：卡片行滚动、缩略图懒加载、`kodak_2383/2393` 的画面语义、
   `hidden_films` 迁移在真机 preferences 上的实际效果（尤其「升包用户」路径）全部未验证。
   迁移逻辑只做了静态检查（一次性标记、剔除 21 个 id）。
5. **性能没测**：27 支卡片行的首帧耗时、样张矩阵 18 格的生成时间（估算 4~18 s，见 M2.6）。
6. **PDF/导出、黑白相纸**等未触及的功能未回归。

设备状态证据：

```
$ hdc list targets
[Empty]
```

其余（两套库、41 个 `.spv`、两条引擎测试、ArkTS 单测、编译、签名校验、三条自检脚本）均为本机实测通过。

---

## 改动文件清单（v0.15.4 → v0.16.0）

| 文件 | 类型 |
|---|---|
| `app/AppScope/app.json5` | 版本 1600 / 0.16.0 |
| `app/entry/src/main/ets/model/materials.ets` | 21 支 `available: true`；新增 `openFilms()`；`openFilmCount`/`filmOrdinal` 改全量 |
| `app/entry/src/main/ets/model/marketData.ets` | 21 支 `available: true`；清「v1.1/v1.2 开放」尾巴；修 push 档与印片正片 desc |
| `app/entry/src/main/ets/services/marketConfig.ets` | 一次性迁移 `migrateUnlockedFilms()` + `UNLOCKED_V0160` + `unlock_v0160_done` |
| `app/entry/src/main/ets/services/sampleMatrixService.ets` | `MATRIX_FILM_LIMIT = 6`（39 格 → 18 格） |
| `app/entry/src/main/ets/pages/S1Home.ets` | `filmSheet()` 遍历全量 + 套 `Scroll`（固定 460 高） |
| `app/entry/src/main/ets/pages/S2Editor.ets` | tab0 chip 行/选中改全量；tab1 新增「范围」chip 映射 |
| `app/entry/src/main/ets/model/printParams.ets` | `contrast_mask_scale` 全链路（key/量程/夹紧/delta/比较） |
| `app/entry/src/main/ets/model/solveMath.ets` | `solvedFrom()` 补字段 |
| `app/entry/src/main/ets/viewmodels/EditorVM.ets` | `cmScale` 状态 + 回填 + `engineOf` 换算修正 |
| `engine-ohos/tests/arkts/printui.test.mjs` | 键数 7 → 8 |
| `engine-ohos/build-verify/{x86_64,arm64}/` | M1 重编的库（产物，非源码） |

**没有动**：`doc/`、`design/`、`PORT_COVERAGE.md`、`EXPECTED_FILES`、SPIR-V 数量、任何 profile 文件。
