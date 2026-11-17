# Sprint B 方案调研：调色层与几何

> 时间：2026-11-06 · 根：`D:/12423/Documents/project/SpektraLab-oh`
> 性质：**只读代码 + 只写文档**。本轮未改源码、未构建、未升版本；无真机（`hdc list targets` 为空）。
> 交付物：`design/15-Sprint B-调色层与几何.md`（方案）、`doc/03-PRD-需求文档.md` §8.8（FR-104 ~ FR-107）、本报告。
> 上游输入：`qa_tmp/report-android-port.md`（Android 版调研，31,976 B）。

## 1 参考实现摘要：Android 的调色层

**路径已取到并实际打开**：`SpektraLab-Android-master/app/src/main/cpp/view_adjust.hpp`（233 行）、`SpektraLab-Android-master/app/src/main/cpp/spektralab_jni.cpp`（1164 行）。两份都是本仓同源项目的源码，可逐行引用。

### 1.1 定位（文件自己说的）

`view_adjust.hpp` 头注释：它是 `src/shaders/vulkan/spk_view_grade_body.glsl` 的**逐字移植**（常数、顺序、clamp 都与 kernel 一致），跑在「已完成的 print（RGBA16）」上，且「all controls at zero the pass is skipped entirely and the bytes are the ones the engine produced」。→ 与我们「应用层调色、全零不改字节」的设想是同一套契约。

### 1.2 字段与算法（逐项，行号可查）

| 字段 | 区间 / 单位 | 默认 | 算法要点 | 行号 |
|---|---|---|---|---|
| `temperature` | −100..100 | 0 | 增益 `{1+0.35t, 1−0.22g, 1−0.35t}`，先乘后做其它 | `:120-122` |
| `tint` | −100..100 | 0 | 同上（绿↔品红，只进 g 通道系数） | `:121` |
| `exposure` | −3..3 stops | 0 | `pow(pow(max(c,0),2.2)*ev, 1/2.2)`，`ev==1` 时跳过 | `:123, :134-138` |
| `contrast` | −100..100 | 0 | 绕 `kPivot = 0.3857` 旋转：`(c−kPivot)*(1+c*1.2)+kPivot` | `:119, :141` |
| `brightness` | −100..100 | 0 | 幂律 `pow(max(c,0), 1/(1+b*0.8))` | `:144-146` |
| `shadows` | −100..100 | 0 | 权重 `0.25*(1−toned)²`，`c += s*w*(1−c)` | `:148-151` |
| `highlights` | −100..100 | 0 | 权重 `0.45*toned²`，按符号取 `1−c` / `c` | `:152-155` |
| `black_point` | 0..50 | 0 | 实际位移 `/100*0.3`（注释：0.5 会削掉半张图、读成亮度滑杆） | `:130-131, :159-161` |
| `white_point` | 0..50 | 0 | 镜像；注释说明「除以 `1−black−white` 会变成第二个亮度滑杆」 | `:159-166` |
| `saturation` | −100..100 | 0 | `l + (c−l)*(1+s/100)` | `:130, :174-176` |
| `vibrance` | −100..100 | 0 | `k = 1 + (v/100)*(1−clamp(chroma,0,1))`，注释：上游无此控件，曲线自定 | `:178-183` |
| `cb[4][3]` + `cb_lum[4]` | 4 区 × (hue 度, sat, lum) | 全 0 | 权重 `ws=(1−ls)²`、`wh=ls²`、`wm=max(1−ws−wh,0)`；预计算 `cos(hue−2πc/3)*sat` | `:167-173`；JNI `:385-395` |
| `curve[5][256]` | rgb / luma / r / g / b | 恒等 | Fritsch-Carlson 单调三次（与引擎曲线数学同源）→ 256 表 → 顺序 luma→rgb→通道 | `:63-109, :196-205` |
| `vignette` / `vignette_mid` | −100..100 / 0..100 默认 50 | 0 / 50 | `lo=mid/100*1.2`、`hi=1.5`、smoothstep、`k=1+(v/100)*f*0.9` | `:206-215` |
| `enabled` / `neutral()` | bool | false | `neutral() { return !enabled; }`；`normalise()` 里 `enabled = tone \|\| balance \|\| curves` | `:47, :49-56` |
| `apply()` | uint16 原地 | — | 首行 `if (!a.enabled || !px || !w || !h) return;`（零成本短路） | `:219-231` |

关键常数：`kPivot = 0.3857`（注释「u[12] in the kernel」，即 18% 灰在编码域的位置）；对比增益 `1.2`；亮度指数 `0.8`；阴影/高光权重 `0.25` / `0.45`；黑场系数 `0.3`；色温 `0.35` / 色调 `0.22`；暗角 `0.9`。

### 1.3 接入点（三种消费方式）

| 消费方式 | 位置 | 说明 |
|---|---|---|
| 预览（显示路径） | `spektralab_jni.cpp:597-635`，判断在 `:615`，逐像素在 `:619` | 在「16bit 结果 → ARGB8888」的转换循环里就地调色，**y 用绝对行号 `rowOffset + y`**（暗角依赖全帧坐标），量化到 8bit 只此一次 |
| 导出 JPEG | `:997` `grade_result(result);` | 在 16bit 结果上调（`grade_result` 定义 `:428-436`） |
| 导出 TIFF / DNG | `:1056` / `:1120` | 同上；即 **Android 的 16bit 导出是调过色的** |
| 参数入口 | `nativeSetViewAdjust` `:363-398` / `nativeSetViewCurves` `:404-424` | 25 个 double（12 tone + 4 区×3 + vibrance）；曲线 80 个 double（5 通道 × 8 点 × (x,y)，`x<0` 表示该点未用） |

**与我们的一一对应**：他们的 `nativeCopyArgbRange` 循环 ≈ 我们的 `napi_init.cpp:361-381`（`(v+128)>>8` 那一段），他们的 `grade_result` ≈ 我们目前不存在的那一步。我们的差异是：我们有 overscan 画布与日期背印（在引擎里已烘进结果），所以「在结果上调」这个位置更必须坚持；我们的 16bit DI 走另一条出口（`RenderDI`），Android 没有这个分叉。

### 1.4 面板合计

Android 侧把这块估 **2.5–3.5 人日**（见 `report-android-port.md`），并点出两个真正的成本中心：色相盘交互（盘面调色相 / 外圈手柄调饱和必须拆开）、曲线触摸吸附。

## 2 两档方案对比表

| 维度 | 最小可用（Sprint B1） | 完整体验（Sprint B2） |
|---|---|---|
| 调色控件 | 6 个全局滑杆：对比度 / 亮度 / 饱和度 / 鲜艳度 / 色温 / 色调 | 上述 6 个 + 5 通道曲线 + HSL 3 通道 + 分离色调 4 区 + 高光/阴影 + 黑场/白场 + 暗角 |
| 调色落点 | 原生 16→8 循环内（`napi_init.cpp:361-381`），数学在 0..65535 域 | 同上，另加「只重调色」的 8bit 快路径（不重印） |
| 调色精度 | 16bit 进、8bit 出，量化一次 | 同 + 暗部灰阶专项 + 与 Android 金标逐像素 ≤1/255 |
| 几何能力 | 90° 步进（`quarter_turns`）+ 水平/垂直镜像 + **片门锁定**裁切 | 上述 + 自由角度 ±45 + **不锁比例**自由裁切（仅边框关闭时）+ 裁切预设 + EXIF 方向 |
| 几何落点 | 引擎 `io.geometry.*` 九键（upstream 已有），应用层零接线 → 接线 + UI + 提交 | 同 + 拖拽期 `PixelMap` 临时预览 + 进度浮层 + 取消 |
| 破坏性裁切 | 几何非恒等时停用 `cropPrepared`（避免双裁）；16bit 兜底保留 | 彻底退役 `cropPrepared` 的裁切分支 |
| 撤销 | 调色独占 `'grade'` 层（重算缓存帧，不碰引擎） | 同 + 快路径撤销 |
| 持久化 | `Snapshot` + `Recipe` 加字段，老配方缺键按中性补齐 | 同 + 预设 / 复制到其它项目 |
| 16bit DI | **不调色**（线性域套编码域数学会出错） | 可选开关（须先在编码域算） |
| 人日 | **5.5**（调色 3.0 + 几何 2.5） | **+10.5**（调色 +6.0 + 几何 +4.5） |
| 版本 | v0.33.0 | v0.34.0 |
| 与 Android 的关系 | 对齐（Android 的 5–6 人日估算对应这一档） | **功能面对齐、工作量更大**：Android 的曲线与 4 区色彩平衡已经固化在 shader + `view_adjust.hpp` 里（`cb[4][3]`、`curve[5][256]`），我们是从零写 app 侧实现与触摸 UI；另外多出快路径、16bit DI 开关、金标对拍三件他们没做的事 |

## 3 与引擎耦合的三处硬约束

### 3.1 overscan 的片门形状判据发生在几何**之后**（决定自由裁切的合法域）

- 判据：`engine-ohos/upstream/engine/src/overscan/overscan.cpp:500-537`（`overscan_layout`），`if (std::fabs(ratio - 1.0) > 0.05)` 才报错；错误原文 `overscan.cpp:535`：`"overscan: a %u x %u frame is not the %s gate's shape (%g x %g); crop the picture to the gate first"`。
- 调用点：`overscan.cpp:2241`，在 `node_overscan` 内，用的是**几何之后**的 `in.w / in.h`。
- 后果：开边框时，送进引擎的画幅必须与片门同形（±5%）；关边框时任意比例合法。⇒ 「自由裁切」不是开关，而是「只在 `overscan_active = false` 时可用」的能力；开边框时只能锁片门比例。
- 应用层一致性：`model/frameParams.ets` 注释已写「与引擎的 `|ratio-1| <= 0.05` 判据同一口径」，`model/cropMath.ets#cropRectFor` 用 0.5% 收紧（防反复裁越裁越小）。**这两个数字故意不同，不得统一。**

### 3.2 几何属 SHOOT 层：任何键变更都重建负片（决定交互契约）

- 参数：`engine-ohos/upstream/engine/src/core/params.cpp:61-68` 九键全部 `SHOOT, live=false`。
- 重建语义：`engine.cpp:90-91` 把九键列入「变更需重建」；`engine.cpp:209-221` 的 `TierState` 缓存 `image/negative/has_negative/overscan_frame_w/overscan_frame_h`；`engine.cpp:1150 / :1278 / :1713` 重印前 `set_overscan_frame(...)`。
- 零成本侧：`pipeline.cpp:447` `node_count_ += params_.io.geometry.is_identity() ? 0 : 1` ⇒ 恒等时不插入节点。
- 后果：几何控件必须归 PRD §7.2 的 **D 级**（松手提交 + 进度浮层 + 可取消），不能沿用印相滑杆的 80 ms 防抖（那套对应 348 ms 重印）；连点必须合并为一次提交。

### 3.3 「一份已调色的成品」是唯一事实源（决定预览=导出，并排除 16bit DI）

- 生产：`app/entry/src/main/cpp/napi_init.cpp:361-381`（16→8 逐行）+ `:372`（`rgba_path = log_path + ".rgba"`）。
- 消费：预览 `viewmodels/EditorVM.ets:2817-2829` → `:2852-2888`（`createPixelMapSync`）；导出 `:2399-2415` → `services/exportService.ets:370-395`（`pixelMapFromRgba`）→ `:620-655`（`encodeJpeg444`，**强制 RGBA_8888**，格式不对直接抛错）。
- 例外：`napi_init.cpp:1436-1463` 的 `RenderDI` → `latent_di::write_tiff16`，**不经过**那份 `.rgba`，且 `Tagging` 默认线性域。
- 后果三条：①调色只能在这份字节的生产处做一次；②DI 默认不调色（线性域套 `kPivot`/`pow(2.2)` 这类编码域数学 = 暗且灰）；③预览与导出不得各写一份实现（否则「滑杆动了、导出没动」这种 bug 无法用单点验收抓住）。

## 4 建议的里程碑切分

| 阶段 | 范围 | 人日 | FR | 关键交付判据 |
|---|---|---|---|---|
| **B1-a 调色核**（1.5 d） | 原生 6 滑杆核 + `neutral` 短路 + NAPI 入参 | 1.5 | FR-104① | 中性参数下 `.rgba` 与基线逐字节相同（`cmp`） |
| **B1-b 调色接线 + UI**（1.5 d） | `gradeParams.ets`、`Snapshot`/`UndoLayer`/`Recipe`、第六页签 6 滑杆 | — | FR-104②③、FR-105① | 撤销不产生 `render` 日志；重启后参数还在 |
| **B1-c 几何接线 + UI**（1.5 d） | 九键下发、3 按钮、片门锁定裁切框、与 `cropPrepared` 分流 | — | FR-106、FR-107 | 几何恒等时 prepared 尺寸不变；连点合并为一次提交 |
| **B1-d 测试 + 真机**（1.5 d） | `gradeParams.test.mjs` / `geometryParams.test.mjs`、锚点 A1–A6、真机一轮 | — | 全部 | 锚点全绿 |
| **B1 合计** | | **5.5** | FR-104 ~ FR-107 | v0.33.0 |
| **B2-a 曲线 + HSL + 分离色调**（4.0 d） | F1–F3 | 4.0 | （B2，暂不立 FR） | 触摸可选中/删点；盘面与外圈手柄分离 |
| **B2-b 几何完整**（3.5 d） | H1–H4 | 3.5 | | 自由角度跟手；不锁比例仅在边框关闭时可用 |
| **B2-c 快路径 + DI + 金标**（3.0 d） | F4–F7 | 3.0 | | 快路径与完整渲染 8bit 逐字节相同；与 Android 差 ≤1/255 |
| **B2 合计** | | **+10.5** | | v0.34.0 |

排序理由：B1-a 先行（它是 A1 锚点的唯一前提，也是所有 UI 的地基）；几何独立成 B1-c，因为它只碰参数与提交路径、与调色零交集，可并行；B2-a 与 B2-b 也可并行（一个碰原生核、一个碰参数），B2-c 必须最后（金标对拍要等前两组定稿）。

## 5 未决问题（5 条，各带推荐答案）

| # | 问题 | 推荐答案 | 理由 |
|---|---|---|---|
| 1 | 调色层要不要「曝光」滑杆？ | **不做** | 与 `print_exposure`（印相曝光，物理上给纸多打光）和 `exposure_compensation_ev`（前期 EV）三重叠加，用户无法归因；Android 有它是因为那边没有印相曝光这条完整链路。若真要做，只能 ±1 档并明确标注「仅出片、不动负片」 |
| 2 | 16bit DI（TIFF）要不要调色？ | **B1 不调，B2 做显式开关** | `write_tiff16` 默认线性域，而调色数学是编码域常数（`kPivot=0.3857`、`pow(2.2)`）；直接套用会得到「暗且灰」的错图。DI 的定位本来就是「拿去别的软件继续调」的中间件，保持干净更符合预期。Android 那边调了 DI，但它没有「线性 DI」这个概念差异 |
| 3 | 开边框时允许自由裁切吗？ | **不允许，锁片门比例** | `overscan_layout` 在几何之后按 ±5% 判形状（`overscan.cpp:535`），自由比例会被引擎直接拒绝；与其做「先自由裁、提交时报错」，不如一开始就把框锁住，并在按钮上写清原因。不锁比例的入口放在边框关闭时 |
| 4 | 几何提交用「松手提交」还是「节流渲染」？ | **松手提交（D 级），连点合并** | 九键都是 `SHOOT, live=false`，一次提交 = 一次负片重建（live 档 2.3 s）；节流渲染等于把 2.3 s 乘以拖动次数。PRD §7.2 已规定 D 级「拖动中不逐帧渲染、松手提交、可取消」 |
| 5 | 调色参数是否进 `recipe.json`（项目级持久化）？ | **进**，作为可选 `grade` 键，缺键按中性补齐 | 与 `frame?: FrameParams` 的既有做法一致（`projectStore.ets:38-55`）；不进的话用户重开项目会丢调色，这是不可接受的。**注意 `saveRecipe` 是逐字段复制（`:218-238`），加键必须同步改那里，否则会被静默丢弃** |
## 6 摘要（两档人日与推荐）
- **核心判断一**：调色层必须在**引擎之后** —— 它的数学是编码域常数（`kPivot=0.3857`、`pow(...,2.2)`），引擎内部是场景/印相域；且 overscan 画布与日期背印已经烘进结果，只有 `spk_render` 之后才是「一张完整照片」。
- **核心判断二**：几何必须在**引擎之前** —— `io.geometry` 九键已在 upstream 实现，且排在 decode 之后、负片之前（颗粒尺度按裁切前长边算）；前裁保住分辨率与插值精度，且 overscan 的形状判据在几何之后，由引擎自己兜住。
- **落点**：调色在 `app/entry/src/main/cpp/napi_init.cpp:361-381` 的 16→8 循环（16bit 进、量化一次、全零短路），与 Android `spektralab_jni.cpp:597-635` 同构；几何只做应用层接线到 `params.cpp:61-68` 九键（当前 `grep geometry_` 在 ets 侧 0 命中）。
- **参考实现**：Android `view_adjust.hpp` 233 行已逐项核对（12 个 tone 字段 + `cb[4][3]` 4 区色彩平衡 + `curve[5][256]` + 暗角），常数与运算顺序见 §1.2 表，可照抄语义而不照抄代码。
- **最小可用（B1）**：调色 6 滑杆 **3.0 人日** + 几何（90° 步进 / 镜像 / 片门锁定裁切）**2.5 人日** = **5.5 人日**，交付 FR-104 ~ FR-107，建议 v0.33.0；与 Android 侧 5–6 人日的估算对齐。
- **完整体验（B2）**：曲线 / HSL / 分离色调 / 黑白场 / 暗角 + 自由角度 / 不锁比例裁切 + 只重调色快路径 + DI 开关 + 金标对拍 = **+10.5 人日**，建议 v0.34.0。
- **推荐先做 B1**：5.5 人日里没有一条依赖不确定项，两条主线都能跑到可用；B2 的真正成本中心是曲线与色相盘的触摸 UI（Android 侧也把它列为头号工作量）。
- **三处硬约束**：overscan 形状判据在几何之后（`overscan.cpp:535`，±5%）/ 几何属 SHOOT 层必须松手提交（`params.cpp:61-68`）/ 「一份已调色成品」是唯一事实源（JPEG 强制 RGBA_8888、线性域 DI 不调色）。
- **六条验收锚点**：A1 零调色 = 逐字节相同、A2 不破预算、A3 预览 = 导出、A4 几何恒等 = 现状、A5 边框与裁切的合法域、A6 撤销不调引擎；其中 A1 / A4 不构建也能先跑。
- **编号处理**：任务书写的「§8.6」已被 v0.25.0（FR-61/62）占用，实际落 **§8.8** 并在节内注明；FR 从 **FR-104** 起（现有最大 FR-103）。
- **未决 5 条**均已给推荐答案与理由：不做曝光滑杆 / DI 默认不调 / 开边框时锁比例 / 松手提交 / 调色进 `recipe.json`。
- **风险 TOP3**：8bit 阶梯（对策：16→8 处调色）、`pow` 的 CPU 成本（对策：常数外提 + 分支跳过 + 必要时 4096 项 LUT）、`cropPrepared` 与新几何双裁（对策：分流 + A4 锚点）。
- **本轮边界**：未改源码、未构建、未升版本、无真机；`design/15-Sprint B-调色层与几何.md`、`doc/03-PRD-需求文档.md` §8.8、本报告已落盘，`check-invisibles.py` 见收尾结论。
