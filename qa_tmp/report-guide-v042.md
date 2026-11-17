# 编辑说明页补全报告 v0.42.0

> 子代理：编辑说明页补全。根：`D:/12423/Documents/project/SpektraLab-oh`。模拟器 `127.0.0.1:5555`。
> 用户原话（m15101）：「把新加的功能全部和其他的一样写进编辑说明，然后把标题的感叹号也加上」
> 纪律：不改版本号（不碰 `app/AppScope/app.json5`）；不碰 `S2Editor/S1Home/S6Settings/MainPage/S7Market/engine-ohos/cpp`。
> 本轮文件范围：`model/editorGuide.ets`、`pages/EditorGuidePage.ets`、`components/GroupHelpSheet.ets`(新)、
> `qa_tmp/guide_count_v042.py`(新)、`doc/05-开发文档/105-编辑说明页补全.md`(新)、`design/14` 差异表、`qa_tmp/report-guide-v042.md`。

## 进度日志

- 2026-11-07 10:12 启动。`pgrep` 在本机不可用（`/usr/bin/bash: line 1: pgrep: command not found`），用
  `ps -ef | grep -iE "hvigor|build-hap|build-app-release"` 等价替代执行构建互斥检查，当时无构建进程 → 通过。
- 2026-11-07 10:16 读完全部现状：`editorGuide.ets` 722 行 / 7 组 / 63 条 / 63 图 / 27 个不同 symbol；
  `EditorGuidePage.ets` 671 行；`ParamHelpSheet.ets` 73 行；SDK `id_defined.json` 共 4027 个 symbol。
- 2026-11-07 10:33 确认 v0.42.0 最终结构：底部胶囊 4 项（材料/印相/前期/调色），材料页内子切换，
  裁切拖手柄 + 两段式提交，旋转 4 颗 90° 圆钮 + 独立 ±45° 滑杆，调色「1 杆 N 参」+ 双击归零 + 松手提交。
- 2026-11-07 10:40–10:45 **源码改动完成**：`editorGuide.ets` 63 → 92 条（+29，旧 63 条一条未删，
  只更正 3 条旧文案 + 1 个旧图标）；新增 `GUIDE_ITEMS` 扁平表、`GuideGroupSummary` / `GROUP_SUMMARIES` /
  `groupSummary()`；92 条各配同名 `vis()`。新建 `components/GroupHelpSheet.ets`。
  `EditorGuidePage.ets` 加 3 处 18vp「!」+ 根 `bindSheet`，标题计数改 `GUIDE_ITEMS.length`。
- 2026-11-07 10:46 `python qa_tmp/guide_count.py` PASS；`python qa_tmp/guide_count_v042.py` PASS
  （输出见 §3）。下一步：构建 x86_64 包 → 装模拟器 → dump/截图 → 门禁 → 文档/差异表。

## §1 条目增量表

**旧 63 → 新 92，共 +29 条；旧条目 0 删除。** 7 组 chip 结构保持不变（任务书写的「6 组」是旧计数，
现状一直是 7 组：界面与顶栏 / 胶片 / 印相 / 前期 / 边框 / 相纸 / 调色）。
新条目按最终结构归到已有组里，避免把 chip 组数继续膨胀；几何归「前期」与 groupSummary 示例一致。

| 组 | 旧 | 新 | 增 | 新增条目（逐字名） | 对应 `sys.symbol` |
|---|---:|---:|---:|---|---|
| 界面与顶栏 | 15 | 21 | +6 | 标题上的「!」（分组说明） | `info_circle` |
| | | | | 多选 / 批量删除 | `checkmark_circle` |
| | | | | 导入来源（图库 / 文件） | `folder_badge_plus` |
| | | | | 存储与清理（8 行白名单） | `externaldrive` |
| | | | | 输入色彩空间四选一 | `color_tone` |
| | | | | 导出 16bit TIFF（线性 / 显示参考） | `doc_plaintext` |
| 胶片（材料） | 2 | 5 | +3 | 材料子切换（胶片 / 边框 / 相纸） | `square_grid_2x2` |
| | | | | 卡片「!」详情弹层 | `info_rectangle_portrait` |
| | | | | 市场里显隐 / 排序 / 拖拽配置 | `gearshape` |
| 印相 | 13 | 13 | 0 | — | — |
| 前期（几何） | 22 | 32 | +10 | 旋转 · 左转 90° | `arrow_counterclockwise` |
| | | | | 旋转 · 右转 90° | `arrow_clockwise` |
| | | | | 水平翻转 | `horizontal_flip` |
| | | | | 垂直翻转 | `vertical_flip` |
| | | | | 裁切手柄（4 角 L 形） | `crop` |
| | | | | 裁切 · 框内移动 | `hand_draw` |
| | | | | 裁切 · 比例卡 | `aspect_ratio` |
| | | | | 裁切 · 取消 / 应用裁切 | `checkmark_circle` |
| | | | | 裁切 · 锁片门比例 | `lock` |
| | | | | ±45° 精细角度 | `angle_adjustment` |
| 边框 | 3 | 3 | 0 | — | — |
| 相纸 | 2 | 2 | 0 | — | — |
| 调色 | 6 | 16 | +10 | 褪色 | `color_fading` |
| | | | | 六支基础 chip 行 | `square_grid_2x2` |
| | | | | Lift（R / G / B） | `arrow_up_to_line` |
| | | | | Gamma（R / G / B） | `dial` |
| | | | | Gain（R / G / B） | `knob` |
| | | | | 曲线（RGB + 单通道 5 控制点） | `waveform` |
| | | | | HSL 八带（色相 / 饱和 / 明度） | `paintpalette` |
| | | | | 「1 杆 N 参」单滑杆 | `slider_horizontal_2_square` |
| | | | | 双击归零 | `hand_tap_fill` |
| | | | | 松手才提交 | `hand_tap_wave_2` |

**旧文案更正（3 条，未删）：**
1. `'底部胶囊 · 六个页签'` → `'底部胶囊 · 四项'`；what 里「六格导航：胶片/印相/前期/边框/相纸/调色」
   改成「四格导航：材料/印相/前期/调色；胶片、边框、相纸并进材料，用卡片行上方子切换挑」；
   `GUIDE_VISUALS` 图标同步 `square_grid_3x1_below_line_grid_1x2` → `square_grid_2x2`（slots=4）。
2. `'卡片上的「!」'` 改为半屏**详情弹层**（大图/分组/品牌/徽标/meta/描述、只读、显影上锁），
   不再是「打开这张材料的详情」一句带过；`'参数旁的「!」'` 补上「标题也加了同款、弹框两句、文案同源」。
3. `GRADE_ENTRIES` 头注释「出片之后的六个滑杆」→「v0.42.0 改为 1 杆 N 参，共用一条滑杆」；
   页面末尾提示 `v0.30.8 的界面` → `v0.42.0 的界面（共 92 条）`；标题条计数由
   `guideEntryCount()` 改成 `GUIDE_ITEMS.length`（`guideEntryCount()` 本身也改为返回 `GUIDE_ITEMS.length`）。

**每条新增都有 what / effect / advice 三段**，与旧 63 条同构；`qa_tmp/guide_count_v042.py` 逐条校验无空段。
建议区间圆点：`±45° 精细角度` 0.47–0.53（±3° / ±45°）、`褪色` 0.55–0.625（+10…+25 / ±100）、
LGG 三组 0.46–0.54 / 0.475–0.525 / 0.475–0.525、`「1 杆 N 参」单滑杆` 0.45–0.55；均由 advice 里的数字换算。

### groupSummary 表（新增，7 组，一句 what + 一句 advice）

| 组 | what | advice |
|---|---|---|
| 界面与顶栏 | 画面之外的所有入口都在这里：顶栏、分屏浮钮、导入、导出、多选、存储与清理，以及每个标题和参数名右侧的「!」。 | 第一次打开先从头滑一遍把入口认全；不确定某一步该去哪儿，就点组标题的「!」。 |
| 胶片 | 「材料」页的胶片子页：选哪一支卷、看它的详情弹层，以及市场里卡片行的显隐与排序。 | 先在这里定卷再动别的；换卷会重置前期默认值，所以顺序别倒过来。 |
| 印相 | 在负片之后、出片之前改曝光与校色，只重印，不重建负片。 | 先定曝光再校偏色；这一层最便宜，能在这里解决的别去动前期。 |
| 前期 | 在引擎之前改几何与胶片物理：裁切、四颗 90° 圆钮、±45° 角度、颗粒、光晕、耦合、宽容度都落在这一层。 | 在引擎之前改几何，会影响颗粒尺度；每改一次要重建负片（约 2.3 秒），定好就别反复拖。 |
| 边框 | 按真实片门给照片加片边，决定成片的画幅比例与片边内容。 | 换片门要重建负片；竖图按同一比例居中裁切，不会自动转 90°。 |
| 相纸 | 决定照片落在哪种纸基与涂层上，只重印，比换胶片快得多。 | 黑白卷只能配黑白纸；不确定就用中性相纸，别拿纸去救曝光。 |
| 调色 | 在引擎之后改编码域：六支基础、LGG、曲线、HSL、单滑杆，不重建负片、也不重印。 | 不重建负片，几十毫秒就出；放最后做，先定胶片与曝光再谈颜色。 |

## §2 标题「!」

- **三处标题各加一颗**：`chipBar()` 每组 chip 标题右侧、`groupIntro()` 分组大标题右侧（在 `Blank()` 之前）、
  `entryCard()` 卡片大标题右侧（`Text(entry.name).layoutWeight(1)` 之后）。
  页面里 `this.groupHelpBadge(` 共 **3 个调用点**，一个 builder 复用。
- **样式核对（说实话：不是参数行那颗的尺寸）**：本页是 **18vp 磨砂圆**
  （`backgroundBlurStyle(BlurStyle.COMPONENT_THICK)` + `rgba(28,28,30,0.34)` + 半透明白描边 + 轻阴影）、
  白「!」12vp + textShadow、`responseRegion({x:-3,y:-3,width:24,height:24})` → 24×24 热区、
  `accessibilityText('这一组干什么：…')`。它与 `S2Editor.ets:3461-3485` 的
  `materialHelpBadge`（材料卡右上角，`BADGE_SIZE=18`）**逐属性相同**；
  但**参数名右侧那颗是另一个紧凑变体**：`S2Editor.ets:3404-3424` 的 `helpBadge` 与
  `components/PrintSlider.ets:202-220` 都是 **15vp 平底**（`#16FFFFFF`）、灰「!」`DARK.textTertiary`、
  29×29 热区。任务书里「与参数行同款（18vp 磨砂圆）」的前提与源码不符——18vp 磨砂是**材料卡**那一颗。
  本页沿用 18vp 磨砂，因为标题行高度足够、且与说明页卡片/材料卡的「浮在图上」语言一致；
  两者共享同一个 `'!'` 字形与 12vp 字号，只是圆底与热区按场景分档。
- **不挡标题文字**：三处都插在 `layoutWeight(1)` 的标题 Text 之后 / `Blank()` 之前，圆是固定 18vp，
  文字自动让位；不用 `position()` 绝对定位，所以不存在压字。
- **不误触发分组切换**：chip 行的「!」是胶囊的**兄弟节点**而不是子节点。ArkUI 的 `onClick` 会冒泡
  （`S2Editor.ets:789-790` 的 `materialBadgeAt` 时间戳就是为这个坑加的），塞进胶囊里点「!」会顺带翻页。
- **弹框**：新建 `components/GroupHelpSheet.ets`，与 `ParamHelpSheet` 同构但只有两段
  （`这一组干什么` / `什么时候用`）+「知道了」按钮；`@Require @Param summary: GuideGroupSummary`、
  `@Event onClose`。页面根 `Stack` 挂一次 `.bindSheet(this.groupHelpOpen, this.groupHelpSheet(),
  {height:SheetSize.FIT_CONTENT, dragBar:false, showClose:false, backgroundColor:DARK.bgSurface,
  onDisappear:…})`；本页没有别的 sheet 槽位（参数说明弹框在 S2Editor，不冲突）。
- **文案不硬编码在页面**：页面只 `@Local groupHelpTitle`，弹框里 `groupSummary(this.groupHelpTitle)`
  从 `GROUP_SUMMARIES` 取；`qa_tmp/guide_count_v042.py` 校验 7 条 what/advice 一句都没落到页面源码里（PASS）。

## §3 计数与 symbol 校验

`PYTHONIOENCODING=utf-8 python qa_tmp/guide_count_v042.py`（只读源码）：

```
旧 63 → 新 92 条（+29）
  界面与顶栏    21 条
  胶片        5 条
  印相       13 条
  前期       32 条
  边框        3 条
  相纸        2 条
  调色       16 条
图形总数: 92 ｜缺图: 无 ｜多余: 无 ｜重复: 无
27 → 53 个 symbol 均在 SDK（SDK 共 4027 个 symbol）
  SDK 清单里查不到: 无
  旧 27 个里被更正掉的: ['square_grid_3x1_below_line_grid_1x2'] （六页签图标随「四项」改成 square_grid_2x2）
  本轮新增 27 个: angle_adjustment arrow_clockwise arrow_counterclockwise arrow_up_to_line aspect_ratio
    checkmark_circle color_fading color_tone crop dial doc_plaintext externaldrive folder_badge_plus
    gearshape hand_draw hand_tap_fill hand_tap_wave_2 horizontal_flip info_circle
    info_rectangle_portrait knob lock paintpalette slider_horizontal_2_square square_grid_2x2
    vertical_flip waveform
  页面额外用到: checkmark chevron_right ｜也在 SDK: True
任务书点名 29 项： 全覆盖
what/effect/advice 为空的条目: 无
groupSummary: 7 组 / 分组 7 组 → 标题逐字对齐
页面 groupHelpBadge 调用点: 3 ｜ bindSheet: 1 ｜ GroupHelpSheet 引入: True
  ｜ sheet 文件两段 section: 2 ｜ 页面用 GUIDE_ITEMS.length: True
页面文案硬编码检查（GROUP_SUMMARIES 的 what/advice 不落页面）: PASS
RESULT: PASS
```

`PYTHONIOENCODING=utf-8 python qa_tmp/guide_count.py`（旧脚本，回归）：
`分组数 7 / 条目总数 END: 92 / 图形总数 VIS: 92（去重 92）/ 图形重复键: 无 / 缺图的条目: 无 /
sys.symbol 使用 55 个 / SDK 清单里查不到: 无 / RESULT: PASS`。
55 = editorGuide 的 53 + 页面的 `checkmark` / `chevron_right`。

`GUIDE_ITEMS.length` = `guideEntryCount()` = 各组 `entries.length` 之和 = 92；Swiper 内
`ForEach(group.entries)` 渲染卡片，页面标题条与末尾提示都显示 `GUIDE_ITEMS.length`（= 92）。

## §4 dump / 截图

**证据来源**：模拟器 `127.0.0.1:5555` 上 10:53 打出的 x86_64 包（`qa_tmp/_guide042-x86b.log`），
走查脚本 `qa_tmp/guide_walk_v042.py` 于 11:07–11:17 跑完并 `RESULT: PASS`（原始日志
`qa_tmp/_guide042-walk.txt`）。走查后 `editorGuide.ets`（10:40）与 `GroupHelpSheet.ets`（10:41）未再改；
`EditorGuidePage.ets` 在 12:29 只改了三处注释里的「6 个分组 / 6 个 chip」为「7」（滚动器说明），
无逻辑变化，所以这份走查仍然对应当前行为。
本轮门禁重打的 arm64 包见 §5，**没有**装到真机/模拟器，§4 不冒充它的截图。

**屏幕与产物**：`uitest dumpLayout` 根节点 `[0,0][1320,2856]`，截图 JPEG 同为 1320×2856px。
共 **21 张截图**（7 组 × `top` / `sheet` / `bottom`）+ **87 份 dump JSON**（每组顶部、弹框、
逐屏 `s0…sN`），全部落在 `qa_tmp/g42w_*`。

**逐组实测（脚本按源码查期望值，不硬编码文案）：**

| 组 | 组标题 bounds | 组标题右侧「!」 | 弹框 what / advice 与 `GROUP_SUMMARIES` 逐字相等 | 两段标签 | 卡片名可见 |
|---|---|---|---|---:|---:|
| 界面与顶栏 | `[56,542][354,612]` | 有 `[409,553][419,602]` | OK / OK | 这一组干什么 / 什么时候用 | 21/21 |
| 胶片 | `[56,542][175,612]` | 有 `[230,553][240,602]` | OK / OK | 同上 | 5/5 |
| 印相 | `[56,542][175,612]` | 有 `[230,553][240,602]` | OK / OK | 同上 | 13/13 |
| 前期 | `[56,542][175,612]` | 有 `[230,553][240,602]` | OK / OK | 同上 | 32/32 |
| 边框 | `[56,542][175,612]` | 有 `[230,553][240,602]` | OK / OK | 同上 | 3/3 |
| 相纸 | `[56,542][175,612]` | 有 `[230,553][240,602]` | OK / OK | 同上 | 2/2 |
| 调色 | `[56,542][175,612]` | 有 `[230,553][240,602]` | OK / OK | 同上 | 16/16 |

（「!」bounds 是 dump 里那枚 `Text('!')` 的文本盒，不是 18vp 圆的盒子；圆的命中区由
`.responseRegion({x:-3,y:-3,width:24,height:24})` 保证，见 §2。）

**三处「!」同时在屏上**：顶部 chip 行每组都有独立「!」——`g42w_g0_top.json` 里可见
`界面与顶栏 [101,411][329,464]` + `21 [350,415]` + `! [480,413][490,462]`、
`胶片 [589,411]` + `5` + `! [810,413]`、`印相 [919,411]` + `13` + `! [1162,413]`；
组内卡片大标题右侧也有（同 dump：`底部胶囊 · 四项 [294,829][1103,891]` 右侧
`! [1172,836][1182,885]`、`返回 [294,2057]` 右侧 `! [1172,2064]`）。

**弹框实测**（`g42w_g0_sheet.json`）：标题 `界面与顶栏 [56,2123][1043,2193]`、
按钮 `知道了 [1043,2103][1264,2212]`、`这一组干什么 [56,2297]`、正文
「画面之外的所有入口都在这里：顶栏、分屏浮钮、导入、导出、多选、存储与清理，以及每个标题和参数名右侧的「!」。」、
`什么时候用 [56,2587]`、正文「第一次打开先从头滑一遍把入口认全；不确定某一步该去哪儿，就点组标题的「!」。」——
与 `GROUP_SUMMARIES` 中「界面与顶栏」两条逐字一致，未出现第三段（参数弹框的 effect）。

**底部与计数**：`g42w_g6_s11.json` 末尾提示为
「以上对应 v0.42.0 的界面（共 92 条）。数值与单位以引擎参数为准；带「重建」的调整会让照片重新显影，属于正常现象。」
说明页标题条 `编辑界面说明 [224,161][644,243]`；走查汇总脚本输出
`卡片名累计可见: 92 / 92`、`RESULT: PASS`。

> 未截图/未 dump：说明页之外的编辑器本体。本轮不改 `S2Editor.ets`，组标题「!」与
> 材料卡 / 参数行两颗「!」只在源码层对样式（§2，已写明 18vp 与 15vp 两档），没有重新截编辑器的弹框。

## §5 门禁

构建前互斥检查（任务书要求）：`ps -ef | grep -E "hvigor|build-hap|build-app-release" | grep -v grep`
当次为空，随后才起构建。全部日志留在 `qa_tmp/_gate-v042-*.log`。

| # | 命令 | 结果 |
|---|---|---|
| 1 | `bash engine-ohos/scripts/build-hap.sh --app`（arm64） | **PASS**：`BUILD SUCCESSFUL in 13 s 61 ms`，`EXIT=0`；产物 `engine-ohos/dist/LATENT-v0.42.0-arm64-unsigned.hap` 27,660,767 B / sha256 `ea382320…`，签名包 `LATENT-v0.42.0-arm64-sign.hap` 27,776,904 B / sha256 `2cd9f3f7…`，HAP 内 `.spv` 44/44 |
| 2 | `bash engine-ohos/scripts/verify-release.sh engine-ohos/dist/LATENT-v0.42.0-arm64-sign.hap` | **PASS**（`EXIT=0`，末行 `RESULT: PASS`）：versionCode 4200、权限 2 项白名单、arm64 `liblatent.so` + 4 个 `spk_*` 符号、封面 27/27·7/7·10、rawfile 引用 0 缺失、不可见字符 0、FR 位置可解析、签名链可验（profile type=debug，**未**用 `--submit`） |
| 3 | `python engine-ohos/scripts/check-invisibles.py .` | **PASS**：`EXIT=0`，输出「没有不可见字符」 |
| 4 | `python engine-ohos/scripts/check-fr-table.py` | **PASS**：`EXIT=0`，`检查 130 个引用，问题 0 个` |
| 5 | `bash engine-ohos/tests/arkts/run.sh` | **全绿**：`EXIT=0`；各套件 `9 passed / 13 passed / 18 passed / printui 25 passed / 8 passed / 46 passed / 83 passed`，无 failed，末行 `ALL OK (gradeParams)` |

版本号：`app/AppScope/app.json5` 保持 `versionCode 4200` / `versionName "0.42.0"`（mtime 11:31，
本轮未写），与任务书一致。源码计数复核：`new GuideEntry(` 93 处 = 92 条 + 1 个
`EMPTY_GUIDE_ENTRY`；`new GuideGroup(` 7；`new GuideGroupSummary(` 8 = 7 条 + 1 个
`EMPTY_GROUP_SUMMARY`；`EDITOR_GUIDE`（`model/editorGuide.ets:638`）7 组。

## §6 未验证

- **真机**：本轮 arm64 包只过构建/验签，**没有安装**到 `2NP0224A10015764`；§4 全部是模拟器
  x86_64 证据。真机上的磨砂材质、18vp 圆的实际手感/命中率、弹框动效与触感均未验。
- **像素级一致性**：组标题「!」与材料卡「!」只做了源码对账（18vp / `COMPONENT_THICK` /
  `rgba(28,28,30,0.34)` / `rgba(255,255,255,0.28)` / 白 12vp + textShadow / 24×24 热区全同）；
  与参数行「!」（15vp / `#16FFFFFF` / 灰字 / 29×29）则**本来就不是同一尺寸**（§2），
  也没有把两处并排截图比对。
- **极端布局**：小屏 / 横屏 / 分屏 / 悬浮窗 / 浅色主题下，7 个 chip + 每颗「!」是否挤成两行、
  组标题是否会压到右侧条数、弹框长文案是否溢出，均未跑。
- **无障碍**：`accessibilityText('这一组干什么：…')` 只写进源码；TalkBack/屏幕朗读实际读法未验。
- **内容正确性**：92 条文案与 v0.42.0 界面的逐条人工复核只做了 symbol 与分组对齐；
  文案里的数值（0.47–0.53、±3°/±45°、+10…+25 等）未逐项回读引擎/UI 源码二次确认。
- **旧 63 条回归**：只验了计数与名字可见，没有逐条比对旧文案是否被意外改写（报告称仅更正
  3 条旧文案 + 1 个图标，未做 diff 级证明）。


## 摘要（最后 10 行）

1. 说明页条目 **63 → 92（+29）**，旧 63 条 0 删除，仅更正 3 条旧文案 + 1 个旧图标。
2. 7 组保持：界面与顶栏 21 / 胶片 5 / 印相 13 / 前期 32 / 边框 3 / 相纸 2 / 调色 16。
3. 三处标题（chip 行 / 组头 / 卡片大标题）各一颗 **18vp 磨砂白「!」**，共 3 个调用点。
4. 弹框 `GroupHelpSheet` 两段（这一组干什么 / 什么时候用），7 条文案只在 `GROUP_SUMMARIES`。
5. 「!」是 chip 的兄弟节点，避免冒泡误翻组；热区 24×24、accessibilityText 齐全。
6. 诚实核对：18vp 磨砂与**材料卡**同款，**参数行**是 15vp 平底灰字（任务书前提有误，已记录）。
7. 模拟器走查 PASS：7/7 组标题有「!」、7/7 弹框逐字命中、卡片名 **92/92** 可见。
8. 门禁全过：arm64 构建 + verify-release PASS、invisibles 0、FR 0 问题、ArkTS 全绿。
9. 文档新增 `doc/05-开发文档/105-编辑说明页补全.md`；`design/14-v0.32-编辑器与市场增补.md` 差异表补第 9 行。
10. 版本号未动（4200 / 0.42.0）；真机安装与像素级并排比对仍未验。
