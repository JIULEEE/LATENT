# v0.42.0 UX 重构进度报告

> 角色：LATENT/潜影 v0.42.0 UX 重构子代理
> 根：`D:/12423/Documents/project/SpektraLab-oh`；模拟器 `127.0.0.1:5555`
> 版本目标：**0.42.0 / 4200**（4100/0.41.0 已由收口代理补齐，不得回退）
> 唯一设计依据：`qa_tmp/report-android-ui.md`（641 行，Android 版调研）
> 文件范围：只允许改 `S2Editor.ets` / `components/**`（含新建 CropOverlay）/ `model/geometryParams.ets`（仅裁剪字段）/ `viewmodels/EditorVM.ets`（仅提交出口）/ `engine-ohos/tests/**` / `app/AppScope/app.json5` / `doc/**` / `design/**`。
> 另一代理只改 `S1Home.ets` / `S6Settings.ets`，无文件重叠。
> 构建互斥：开头已执行 `while pgrep -f "hvigor|build-hap|build-app-release" ...`（本环境 MINGW64 无 `pgrep`，改用 `ps -ef | grep -Ei` 等价实现），10:11:44 判定无构建进程，锁空闲，开工。

## 进度日志

- **10:11 (T+0)** 建报告；构建互斥锁空闲；完整读完 `qa_tmp/report-android-ui.md`（641 行）。开始摸代码结构。
- **10:2x-11:0x (T+15-55)** 读完 S2Editor/EditorVM/geometryParams/gradeParams/frameParams 与 Android 报告 §1/§4；定六条实现决策（4 tab 映射、子切换放 deckParams 内、CropOverlay 挂内层 Stack、commitCompose 出口、单杆复用方案、构图子页）。
- **11:1x-11:3x (T+60-90)** A/B/C/D 全部落码：geometryParams 纯函数 + 单测、新建 CropOverlay.ets、EditorVM#commitCompose()、S2Editor 4 tab + 材料子切换 + 构图子页 + 单杆调色；x86_64 构建过（修 onDragEnd 基类冲突，改名 onCropEnd）。
- **11:3x-12:1x (T+95-125)** 装模拟器取 dump/截图：4 格胶囊、材料三态卡、构图子页全对；CropOverlay 布局在 dumpLayout 里 bounds 全对但 snapshot 不可见——排查 rect/rgba/挂载顺序，最终定位 .clip(true) Stack 里需要最后一个子节点 + .zIndex(9)，修复后手柄可见、拖动生效。
- **12:1x-12:3x (T+130-165)** 旋转子页 4 圆钮 + 45 度滑杆验证；调色单杆（基础/LGG/HSL）验证；run.sh 全绿（geometryParams 46 passed）。
- **12:4x (T+170-180)** arm64 构建 + verify-release.sh PASS + check-invisibles 0 + check-fr-table 0；doc/00 版本行与 v0.42.0 条目、新建 104 文档、design/09 与 14 差异表；本报告收口。

## §1 4 tab 结构

`LAUNCHERS`（`pages/S2Editor.ets`）6 项改 **4 项：材料 / 印相 / 前期 / 调色**；`activeTab` 0/1/2/3，图标 `rectangle_on_rectangle / camera / slider_horizontal_2_square / camera_filters`（全部是既有 `sys.symbol`）。胶囊 4 格 `layoutWeight(1)` 等宽，dumpLayout 实测：材料 `[181,2694][259,2743]`、印相 `[475,2694][553,2743]`、前期 `[768,2694][846,2743]`、调色 `[1062,2694][1140,2743]`——格宽 294px 完全一致。

「材料」页内部子切换（`materialSub` 0/1/2 = 胶片/边框/相纸）：一行三 chip 放在 `deckParams()` 内、**卡片行正上方**（`build()` 顺序 `infoRow → deckParams → deckChips`，deckChips 在下方贴胶囊，不能用于「图片上方」——用户明确要求子切换在胶片图片上方）。dumpLayout 实测：子切换 chip 行 y=2104..2181，卡片行在其下（y=2233 起）。三态数据源：
- 胶片 = `orderedFilms()` + `filmPreviewService` 'film' 模式渲染缩略图卡（`filmCards()`）；
- 边框 = `orderedFrames()` + 'frame' 模式片门素材卡（`frameDeck()`，含「无」卡）；
- 相纸 = `orderedPapers()` + 'paper' 模式纸样卡（`paperDeck()`）。

`orderedXxx()` / filmPreviewService 三模式 / 卡片「!」详情 / 市场显隐排序全部保留；卡片行高 `cardRowH() = deckTotal - MATERIAL_SUB_H(28)`，参数区总高恒 140-168vp（`deckParamHeight()` 按页返回 `deckTotal` 或 `deckTotal - DECK_CHIP_H`）。

## §2 裁切状态机与坐标

新 `components/CropOverlay.ets`；纯函数进 `model/geometryParams.ets`（`cropHitMode / applyCropDrag / centeredRatioCrop / composeCrop / CROP_MIN=0.04 / CROP_RATIO_CARDS`）。

状态机（两段式，Android M:4421-4465）：

```
已生效 vm.geometry.crop ──进裁切页──> pendingCrop={0,0,1,1}（提案）
     ^                                     | 拖角/框内移动（只改提案，绝不渲染）
     | 取消/重置                            v
resetPendingCrop() <---「应用裁切」--- pendingCrop
              composeCrop(geometry.crop, pendingCrop)        <- 嵌套合成 M:4427-4434
            + setFrameDraft('overscan_format', card.gate)    <- gate+mm 同步 M:4436-4452
            + setGeometryDraft(...) + commitCompose()        <- 一次 set_params
```

- 坐标：归一化 `nx/ny/nw/nh ∈ [0,1]`；屏幕坐标由共享 `imageRectValue()`（`{0,0,photoW(),photoH()}`）换算，`px(n)=rect.left+n*rect.width()`。
- 手势：`onTouch` Down 记 downX/downY/start/drag；`cropHitMode()` 30vp 圆形热区（`Math.hypot<30`）依序判 TL/TR/BL/BR/框内 MOVE/框外 NONE；多指 Down 让位捏合；`GestureGroup(Parallel, Pinch, Pan)`。
- 角拖：对角锚点 + `aspN=aspect*(imageH/imageW)`、`min=0.04`、夹 `[0,1-w]`（Android applyDrag M:4715-4748）。
- 视觉：4 块 60% 压暗 + 1.4vp 白框 + 0.8vp/40% 九宫格 + 4 角 L 形（3vp 白线，臂长 `min(22, 短边*0.28)`）。
- 比例卡：原始/1:1/3:2/2:3/4:3 空心框（`ratioBoxW/H`）；选中锁比例（`centeredRatioCrop` 居中最大内接），手拖自动降级自由（`cropRatioIndex=-2`）。
- gate+mm：比例卡映射片门（1:1→120_6x6、3:2·2:3→135、4:3→120_645），应用时写 `overscan_format`，frame+geometry delta 合并进同一次 `set_params`。
- 删除：紧度/左右/上下三支滑杆（`geoCropPanel/geoPanPanel` 整段移除）；`geometryParams` 九键映射与 `commitGeometry()` 保留。
- 踩坑：1) CropOverlay 在 `.clip(true)`+`borderRadius(12)` 的照片 Stack 里必须**最后一个子节点 + `.zIndex(9)`**，否则被兄弟节点压住（dumpLayout bounds 全对、snapshot 无像素）；2) `onDragEnd` 是 CustomComponent 基类保留名，事件改名 `onCropEnd`；3) `rgba(0,0,0,0.6)` 在模拟器渲染层被吞，改 `#66000000`。

## §3 旋转按钮

一行 4 个等分圆钮（`composeCircle()`：46vp 空心圆 + 15vp glyph + 8vp 汉字，整块可点，`layoutWeight(1)` 等分）：

| 按钮 | 状态更新 | 引擎键 |
|---|---|---|
| 左转 90 度 | `turns=((turns-1)%4+4)%4` + `recropForTurns` | `geometry_quarter_turns` |
| 右转 90 度 | `turns=((turns+1)%4+4)%4` + `recropForTurns` | `geometry_quarter_turns` |
| 水平翻转 | `flipH=!flipH` | `geometry_flip_h` |
| 垂直翻转 | `flipV=!flipV` | `geometry_flip_v` |

全部走 `commitCompose()` 出口（`EditorVM#commitCompose()` → `commitGeometry()` → `pushShootCommit()`），**不用** `.rotate()`。精细角度**另起一行**：`0.0°` 读数 + 独立 `Slider(-45..45, step 0.1, SliderChangeMode.End 提交)` + 重置 + 页脚「角度 ±45°；翻转和 90° 是整幅换向，画面不变形」——与 90 度按钮不合并。「重置」只清当前子页（旋转页清 90 度/角度/翻转，**保留 crop**）。dumpLayout 实测四钮 label bounds：`[147,2415][251,2450] / [454,2415][558,2450] / [758,2415][871,2450] / [1065,2415][1178,2450]`，等距分布。

## §4 单杆调色（Android §4.3 方案 A：1 杆 N 参）

- 一级分组 chip：`基础 / LGG / 曲线 / HSL`（`gradeGroup` 0-3）；曲线组仍用 `CurveEditor`（不进单杆）。
- 二级参数 chip（`gradeKnob`）：基础 6（温度/色调/对比/亮度/饱和/鲜艳度）；LGG 9（Lift·Gamma·Gain × R/G/B）；HSL 24（8 带 × 色相/饱和/明度，label「红·色相」…）。
- **同屏永远只有 1 条滑杆**：一行 标题 + 数值(琥珀) + 归零 + 一条 `Slider`（min/max/step 取自 `GRADE_SPECS/LGG_SPECS/HSL_SPECS`）+ 一行 hint；点参数 chip 只换当前编辑对象。
- 提交契约：拖动中 `setGradeDraft/setLggDraft/setHslDraft`（不渲染）；`SliderChangeMode.End || Click` 才 `vm.commitGrade()` 一次（等价 Android「只在 SliderChangeMode.End 提交」；PrintSlider 语义相同由 `onActionEnd` 实现，本页用原生 Slider）。双击圆点原生 Slider 不支持，用「数值可点 + 归零按钮」双路径归零。
- 重置按当前子页：基础=六键归零；LGG=`resetLgg(当前组)`；HSL=`resetHsl(当前带)`；曲线=`resetCurveChannel(当前通道)`。
- `gradeParams.ets` 数据模型、Snapshot/Undo/Recipe 三处同步、NAPI 参数**原样未动**；`PrintSlider` 保留给印相/前期。
- 「数值可点弹出数字输入」未实现（能省则省，见 §8）。

## §5 dump/截图证据（模拟器 127.0.0.1:5555，x86_64 包 `LATENT-v0.42.0-x86_64-sign.hap`）

`qa_tmp/shots-v0420/`：
- `01-home / 02-editor`：首页与编辑器；底部胶囊 4 格（材料/印相/前期/调色），dumpLayout bounds 等宽。
- `04/05-material-*`：材料子切换三态（胶片卡 = 渲染缩略图 Portra 400/160/Gold 200…；边框卡 = 片门素材；相纸卡 = Portra Endura / Crystal Archive II / Multigrade IV RC）；`layout-edit2.json` 记录子切换 chip 行 y=2104..2181 在卡片行（y=2233 起）之上。
- `23-zindex`：CropOverlay 可见（1.4vp 白框 + 九宫格 + 4 角 L 手柄）；`24-drag`：拖 TL 角后框收小、比例自动降级自由；dumpLayout 里手柄/网格 bounds 精确（`layout-crop*.json`）。
- `28/29/30-rotate*`：构图子页 `裁切 / 旋转 · 翻转` chips + 4 圆钮 + `0.0°` 读数 + ±45 度滑杆 + 页脚文案；比例卡 5 张空心框。
- `31-grade`：调色-基础 6 chip + 单杆（温度 90，同屏 1 条滑杆）+ hint「色温：整体冷暖」；`32-lgg`：Lift R…Gamma B 9 chip + 单杆 + hint「Lift：黑位…」；`33-hsl`：红色相…黄明度 24 chip + 单杆 + `0°` 读数 + hint「色相：该色带往相邻色偏」。
- `layout-*.json`：`uitest dumpLayout` 原始证据（中文 text 用 python `unicode_escape` 读）。
- 操作路径（物理 px）：首页缩略图 (155,379) → 胶囊前期 (807,2718) → chip 行横滑 5 次 → 构图 (1173,2545)；材料子切换 (462/660/863, 2142)。

## §6 回归

- 单测：`geometryParams.test.mjs` **46 passed**（新增 cropHitMode 30vp 热区六态 / applyCropDrag 平移+锁比例+CROP_MIN / centeredRatioCrop 横竖构图 / composeCrop 嵌套合成与夹取）；`bash engine-ohos/tests/arkts/run.sh` **全绿 exit 0**（frameParams 30、cropMath 21、delta 13、printui 25、geometryParams 46、gradeParams 83、renderLifecycle/selection/motion/colorSpace/iccInject/paramsContract 全 ALL OK）。
- 引擎路径回归（旋转 corr 0.589/0.983/0.588、镜像 H 0.994/V 0.971、A4 逐字节 cmp）：**模拟器无 Vulkan（`spk_engine_create FAILED … fma is not fused`）无法出渲染帧，本轮未执行**；替代证据 = 1) 几何数学未改（`sourceCropFor/displayCropFor/recropForTurns/mockGeometryFrame` 原样，单测全过）；2) 每次构图提交链路有触发（latent.log 每笔一次 `shoot: FAILED 会话未建立`——会话未建立是引擎不可用的预期结果，证明 `commitCompose → runGeometryCommit → pushShootCommit` 被走到）；3) 单测断言中性几何 delta=`'{}'`（A4 的 ArkTS 侧前提）。真机待验（§8）。

## §7 门禁

- 版本：`app/AppScope/app.json5` `versionCode: 4200` / `versionName: "0.42.0"`（verify-release.sh 的 versionName 一致性检查过）。
- arm64 包：`engine-ohos/dist/LATENT-v0.42.0-arm64-sign.hap` **27,776,903 B**，sha256 `ae869198b67f20d1d3e0cf1d7c958ffcdf69c2448d521ece78c6536b6b83441c`；`bash engine-ohos/scripts/verify-release.sh <hap>` **RESULT: PASS**（权限 2 项白名单、arm64-v8a、符号 4、封面 27/7/10、profiles 27、rawfile 6、签名验签过；profile 是 debug）。
- `python engine-ohos/scripts/check-invisibles.py .` **exit 0**（无不可见字符）。
- `python engine-ohos/scripts/check-fr-table.py` **130 引用 0 问题 exit 0**。
- 文档：`doc/00-项目总览与路线图.md` 版本行改 v0.42.0（27,776,903 B / sha256 `ae869198`）+ v0.42.0 长条目；新建 `doc/05-开发文档/104-v0.42-UX重构.md`（§1 4 tab 结构 / §2 裁切状态机 / §3 旋转按钮 / §4 单杆调色 / §5 Android 借鉴逐条对照 / §6 门禁 / §7 未验证）；`design/09-v0.14-编辑器增补.md` 加「胶囊 6→4 项、材料内子切换」注记；`design/14-v0.32-编辑器与市场增补.md` 差异表第 9 行。

## §8 未验证

1. **引擎渲染路径**（模拟器无 Vulkan）：旋转/镜像/裁切的出图正确性、corr 参考值、A4 逐字节 cmp、几何撤销回退——真机 `2NP0224A10015764`（PIN 锁屏）待人工解锁后跑。
2. **gate+mm 联动的引擎断言**（`overscan.cpp:535 not the gate's shape`）：代码路径已接（`setFrameDraft('overscan_format',…)`），但只在真机可验。
3. **调色数值可点弹出数字输入**：按任务书「能省则省」未实现；当前「数值可点=归零」。
4. **CropOverlay 在真机上的手感**（30vp 热区、臂长、压暗观感）只有模拟器证据。
5. 双击圆点归零：原生 Slider 不支持 TapGesture 计数，用「数值可点 + 归零按钮」替代，未做双击。
6. 材料子切换在 168vp 大屏参数区的观感（本轮 deckTotal=140）。

## 摘要（最后 16 行）

1. v0.42.0 / versionCode 4200；胶囊 6→4 项（材料/印相/前期/调色），`LAUNCHERS` 重排、图标全用既有 `sys.symbol`。
2. 「材料」页内 胶片·边框·相纸 三段子切换放在卡片行正上方（用户要求「图片上方」），三套卡片/预览服务/详情徽标/市场配置全部保留。
3. 裁切 = 图片上可拖动边框手柄：新 `CropOverlay.ets`（压暗 4 块 + 1.4vp 白框 + 九宫格 + 4 角 L 手柄 + 30vp 热区），纯函数进 `geometryParams.ets` 并带单测。
4. 两段式提交：拖动只改 `pendingCrop` 提案绝不渲染；「应用裁切」`composeCrop()` 嵌套合成 + gate/mm 同步（`overscan_format`）+ `commitCompose()` 一次 set_params。
5. 比例卡 5 张（原始/1:1/3:2/2:3/4:3）空心框，选中锁比例、手拖降级自由；删掉紧度/左右/上下三支滑杆，九键映射与 `commitGeometry()` 保留。
6. 旋转 = 4 个 46vp 圆钮（左转/右转/水平/垂直）点一下 90 度/翻转，`recropForTurns` 让裁切框跟转；±45 度独立滑杆另起一行；页脚注明整幅换向不变形。
7. 所有构图控件统一 `EditorVM#commitCompose()` 出口（frame+geometry delta 合并同一次 set_params）；「重置」只清当前子页不抹裁剪。
8. 调色改两级 chip + 单杆（基础 6 / LGG 9 / HSL 24 个参数 chip），同屏只有 1 条滑杆 + 标题/数值/归零/hint；`SliderChangeMode.End/Click` 才提交；曲线仍用 CurveEditor；数据模型与 NAPI 未动。
9. 踩坑三条：`.clip(true)` Stack 里 overlay 需最后子节点 + `.zIndex(9)`；`onDragEnd` 是基类保留名（改 `onCropEnd`）；`rgba(0,0,0,0.6)` 模拟器渲染层吞掉（改 `#66000000`）。
10. 模拟器证据齐：4 格胶囊、材料三态、裁切手柄拖动前后、4 圆钮、基础/LGG/HSL 单杆（`qa_tmp/shots-v0420/` 23-33 + dumpLayout json）。
11. 单测：`geometryParams.test.mjs` 46 passed（新增 cropHitMode/applyCropDrag/centeredRatioCrop/composeCrop）；`run.sh` 全绿 exit 0。
12. 门禁：arm64 `LATENT-v0.42.0-arm64-sign.hap` 27,776,903 B sha256 `ae869198`；`verify-release.sh` PASS；`check-invisibles.py .` exit 0；`check-fr-table.py` 130 引用 0 问题。
13. 文档：`doc/00` 版本行 + v0.42.0 条目；新建 `doc/05-开发文档/104-v0.42-UX重构.md`；`design/09`/`design/14` 差异表注明「胶囊 6→4 项、材料内子切换」。
14. 未验证（模拟器无 Vulkan）：旋转/镜像 corr 参考、A4 逐字节 cmp、几何撤销出图、gate 断言——数学未动 + 单测代偿，真机待验。
15. 「数值可点弹数字输入」「双击圆点归零」按「能省则省」未实现（数值可点=归零按钮替代）。
16. 遗留：真机 PIN 锁屏仍需人工解锁；材料子切换 168vp 大屏观感待验。
