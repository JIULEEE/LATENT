# 说明页内容校订（数据层）— `model/editorGuide.ets`

范围：只改 `app/entry/src/main/ets/model/editorGuide.ets`；页面布局（玻璃顶栏、chips 行黑底、滚动）未动。
对账依据：`app/entry/src/main/ets/pages/S2Editor.ets`、`app/entry/src/main/ets/viewmodels/EditorVM.ets`、
`app/entry/src/main/ets/model/{printParams,shootParams,frameParams,cropMath,materials}.ets`，以及 SDK
`D:/Software/DevEco Studio/sdk/default/openharmony/toolchains/id_defined.json`（4027 个 symbol，type == "symbol"）。

判定口径：**保留** = 文案与图标都对；**改写** = 内容有错/缺；**改名** = 条目名改成界面上真实的名字；
**新增** = 界面上有、说明页没有的控件。

## §1 对账表（57 条）

> 任务书说「41 条」，实际改前是 **50 条**（`grep -c "new GuideEntry("` = 51，含 `EMPTY_GUIDE_ENTRY`）。
> 下面按改后的 **57 条**逐条列；左箭头 = 改名。

| 组 | 名称 | 判定 | 图标（旧 → 新） | 说明 |
|---|---|---|---|---|
| 界面与顶栏 | 底部胶囊 · 五个页签 | 改写 | square_grid_2x2 → square_grid_3x1_below_line_grid_1x2 | 4 格图标配 5 个页签，语义不符；`launcherIcon()` = movie/camera/slider_horizontal_2_square/square_dashed/circle_grid_2x2，没有「五格」图标，换成 3+线+2 的五格字形；`pick` 2→0（默认选第一格） |
| 界面与顶栏 | 返回 | 保留 | chevron_left → chevron_left | 与 `topBar()` 左钮一致 |
| 界面与顶栏 | 撤销 / 重做 | 改写 | undo → undo | 补「栈深 20」（`HISTORY_DEPTH`）、补「变灰＝没得退」（`roundEnabled()`） |
| 界面与顶栏 | 导出 | 改写 | arrowshape_up_to_line → arrowshape_up_to_line | 旧文案「打开导出菜单」含糊；实际是右上角下拉 + 一颗保存/导出钮（`exportDrop()`） |
| 界面与顶栏 | 直方图（左上浮钮）→ 直方图与图片信息 | 改名+改写 | rays → histogram | 太阳光芒 ≠ 直方图；`statsButton()` 是手绘三根柱，`histogram` 才对；旧文案「RGB 与亮度」错，实际只画红/绿/蓝三通道 64 档 |
| 界面与顶栏 | 分屏（右上浮钮）→ 分屏开关（右上浮钮） | 改名+改写 | circle_dashed → square_split_2x1_dash | 虚线圈 ≠ 分屏；真实控件是「一实一虚两块 + 中缝」（`splitToggle()`），该 symbol 字形一致 |
| 界面与顶栏 | 分屏中线圆钮 | 改写 | slider_horizontal_2_square → arrow_left_arrow_right | 旧图标是「两窗格+滑杆」，界面中线圆钮里是 `chevron_left`+`chevron_right`；补「±40 vp 点中线回单张」 |
| 界面与顶栏 | 长按照片看原图 | 改写 | camera → hand_point_up_tap | 相机 = 拍摄，语义错；全页唯一的手势是长按（`COMPARE_HOLD_MS=300` / 停 1.2 s） |
| 界面与顶栏 | 分屏缩略图带 | 新增 | — → rectangle_split_2x1 | 照片正下方 34 vp 窄带（`splitBar()`），左原图右成品；切成单张后唯一回分屏入口 |
| 界面与顶栏 | 点照片进全屏 | 新增 | — → arrow_up_left_and_arrow_down_right | 全屏手势一整套（单击退、双击 2.5×、双指缩放、拖动、右下倍率钮）说明页全缺 |
| 界面与顶栏 | 卡片上的「!」 | 新增 | — → exclamationmark_circle | `materialHelpBadge()`：胶片/边框/相纸卡片右上角 |
| 界面与顶栏 | 参数旁的「!」 | 新增 | — → exclamationmark_circle | `helpBadge()`/`openHelp()`：滑杆与开关标题旁，弹同一份文案 |
| 界面与顶栏 | 背印设置面板 | 新增 | — → calendar | 前期 → 背印 → 开关下的「设置」打开半屏面板（格式/位置/字号/亮度） |
| 界面与顶栏 | 显影期整页上锁 | 新增 | — → hourglass | `renderingLocked()`：`renderState === 'render'` 时整页吞点击 |
| 界面与顶栏 | 安全模式 / 重试 | 新增 | — → exclamationmark_triangle | `vm.degraded` 时照片左上角的常驻标签 + 可点的「重试」 |
| 胶片 | 胶片卡片 | 改写 | movie → movie | 旧文案「名称下面写 ISO、类型和重建 2.3 s」是编的：卡片只有一行名字（`filmCards()`）；补「换卷重置前期值、印相保留」「自动配对相纸」 |
| 胶片 | 未安装 / 灰掉的胶片 | 改写 | movie → movie | 删掉「或提示未开放」：`onClick` 里先判 `available`，点灰卡什么都不发生 |
| 印相 | 曝光 | 保留 | sun_max → sun_max | — |
| 印相 | M 滤镜 | 保留 | circle_grid_2x2 → circle_grid_2x2 | — |
| 印相 | Y 滤镜 | 保留 | rays → rays | — |
| 印相 | 预闪 | 保留（图标订正） | sun_min → sun_max | `deckIcon('预闪')` 取的是 sun_max，光靠「低太阳」会与界面不一致 |
| 印相 | 局部对比（开关） | 保留 | circle_grid_2x2 → circle_grid_2x2 | — |
| 印相 | 高光提亮 | 保留 | sun_max → sun_max | — |
| 印相 | 阴影压暗 | 保留 | moon → moon | — |
| 印相 | 保护范围 | 保留 | circle_dashed → circle_dashed | — |
| 印相 | 范围 → 局部对比范围 | 改名 | circle_dashed → circle_dashed | 界面与 `PRINT_SPECS` 的 label 都是「局部对比范围」（`printParams.ets:170`）；旧别名表 `'局部对比范围' → '范围'` 一并删掉 |
| 印相 | 眩光 | 保留 | sun_max → sun_max | — |
| 印相 | 扫描虚化 | 保留（图标订正） | camera_filters → circle_dashed | camera_filters 是相纸/滤镜语义；虚化用虚线圈 |
| 印相 | 白点校正 | 保留 | sun_max → sun_max | — |
| 印相 | 黑点校正 | 保留 | moon → moon | — |
| 前期 | 颗粒（开关） | 改写 | circle_grid_2x2 → circle_grid_2x2 | 旧文案「打开才会有颗粒量和分层颗粒两个 chip」错：分层颗粒常驻（`deckLabels()`） |
| 前期 | 颗粒量 | 保留 | circle_grid_2x2 → circle_grid_2x2 | — |
| 前期 | 分层颗粒 | 保留 | circle_grid_2x2 → circle_grid_2x2 | — |
| 前期 | 光晕（开关） | 改写 | sun_min → sun_min | 删「重建约 2.2 秒」这个查无出处的数（代码只写 `halation_active` 开关，无耗时注释） |
| 前期 | 光晕量 | 保留 | sun_min → sun_min | — |
| 前期 | 光晕提升 | 保留 | sun_max → sun_max | — |
| 前期 | 耦合（DIR）→ DIR 耦合 | 改名 | link → link | 开关的真实标题是「DIR 耦合」（`S2Editor.ets:3347`）；别名 `'耦合' → 'DIR 耦合'` |
| 前期 | 耦合量 | 保留 | link → link | — |
| 前期 | 宽容度（开关 + 一键测量） | 改写 | moon → moon | **事实错误**：旧文案「打开且两侧为 0 时自动补 1.5 档高光 / 1.0 档阴影」，`measureLatitude()`（`EditorVM.ets:1385`）只做引擎拟合，从无自动补值；改成「开关只启用这一层，数值要手调或点一键测量」 |
| 前期 | 高光收容 | 保留 | sun_max → sun_max | — |
| 前期 | 阴影提升 | 保留 | moon → moon | — |
| 前期 | 滚降 | 保留 | rays → rays | — |
| 前期 | 光晕扩散 | 保留 | sun_min → sun_min | — |
| 前期 | 去防光晕层 | 保留 | moon → moon | — |
| 前期 | 曝光补偿 | 保留 | sun_max → sun_max | — |
| 前期 | 显影伽马 | 保留 | circle_grid_2x2 → circle_grid_2x2 | — |
| 前期 | 镜头虚化 | 保留 | camera → camera | — |
| 前期 | 日期背印（背印 chip）→ 日期背印 | 改名 | calendar → calendar | 界面开关标题就是「日期背印」；去掉括号尾巴；别名 `'背印' → '日期背印'` |
| 前期 | 背印格式 | 保留 | textformat → textformat | — |
| 前期 | 背印位置 | 保留 | arrow_up_left_and_arrow_down_right → 同 | — |
| 前期 | 背印字号 | 保留 | textformat_size_square → 同 | — |
| 前期 | 背印亮度 | 保留 | sun_max → sun_max | — |
| 边框 | 无边框 | 保留 | square_dashed → square_dashed | — |
| 边框 | 十种片门 | 改写 | square_dashed → square_dashed | **事实错误**：旧文案「竖构图会自动按 w:h 反推」，`cropMath.cropRectFor()`（`cropMath.ets:80`）只按固定比例居中裁切，不转 90° |
| 边框 | 片边的隐藏参数（未开放） | 保留 | square_dashed → square_dashed | — |
| 相纸 | 相纸卡片 | 改写 | camera_filters → camera_filters | 「灰掉＝与当前胶片不兼容」不准：灰是 `available` / `paperHidden`，工艺不匹配是点下去才被 `isCompatible` 拒绝并提示 |
| 相纸 | 未安装的相纸 | 保留 | camera_filters → camera_filters | 40% 透明度与虚线描边对得上 `paperDeck()` |

`grep -rn "对比\|FAB\|浮动按钮\|右上角" model/editorGuide.ets`：无 FAB / 浮动按钮 / 「点击右上角的对比按钮」；
命中的「局部对比」是参数名（4 处）、「分屏对比」是控件说明（1 处）、「对比度」是参数语义（3 处），
「右上角」三处分别是导出下拉、分屏开关、卡片「!」的实际位置，全部合理。

## §2 图标清单

SDK 存在性：文件里用到的 **27 个**不同 symbol 名，全部在 `id_defined.json`（`type == "symbol"`，共 4027 条）里逐个查到。

| symbol | 存在 | 语义 | 对应界面实体 |
|---|---|---|---|
| square_grid_3x1_below_line_grid_1x2 | ✔ | 3 格 + 分隔线 + 2 格 = 五格 | 五格底部胶囊 |
| chevron_left | ✔ | 返回 | 顶栏左钮 |
| undo | ✔ | 撤销 | 顶栏右一（`roundButton('undo')`） |
| arrowshape_up_to_line | ✔ | 导出/上传 | 顶栏右三 |
| histogram | ✔ | 直方图柱 | 照片左上三根小柱圆钮 |
| square_split_2x1_dash | ✔ | 一实一虚两半 + 中缝 | 分屏开关（与前者的手绘形一致） |
| arrow_left_arrow_right | ✔ | 左右拖 | 分屏中线圆钮里的 `<>` |
| rectangle_split_2x1 | ✔ | 左右分栏 | 照片下方原图/成品缩略图带 |
| hand_point_up_tap | ✔ | 点按/长按手势 | 长按看原图 |
| arrow_up_left_and_arrow_down_right | ✔ | 展开/全屏 | 点照片进全屏 |
| exclamationmark_circle | ✔ | 感叹号徽章 | 卡片「!」与参数「!」 |
| hourglass | ✔ | 等待/显影中 | 显影期整页上锁 |
| exclamationmark_triangle | ✔ | 告警/降级 | 安全模式标签 |
| movie | ✔ | 胶片 | 胶片卡片、未安装的胶片 |
| circle_grid_2x2 | ✔ | 印相/局部对比 | 与 `deckIcon()` 一致 |
| rays | ✔ | 黄色滤镜/滚降 | 与 `deckIcon()` 一致 |
| sun_max / sun_min | ✔ | 高光 / 低光 | 与 `deckIcon()` 一致 |
| moon | ✔ | 阴影 | 与 `deckIcon()` 一致 |
| circle_dashed | ✔ | 保护半径 / 虚化 | 保护范围、局部对比范围、扫描虚化 |
| link | ✔ | 耦合 | 与 `deckIcon()` 一致 |
| calendar | ✔ | 日期 | 背印 |
| textformat / textformat_size_square | ✔ | 格式 / 字号 | 背印格式、背印字号 |
| square_dashed | ✔ | 片门 | 与 `deckIcon('边框')` 一致 |

已淘汰（不存在的一个不留，存疑的一个不留）：`slider_horizontal_2_square`（中线，语义＝两窗格滑杆）、
`rays` 用作直方图、`circle_dashed` 用作分屏、`camera` 用作长按、`camera_filters` 用作扫描虚化、
`square_grid_2x2` 用作五格胶囊。这 6 个名字本身都在 SDK 里，问题是**语义不符**。

## §3 文案改动

1. **新增 7 条**（界面与顶栏 8 → 15）：分屏缩略图带、点照片进全屏、卡片「!」、参数「!」、背印设置面板、显影期整页上锁、安全模式/重试。对应用户「很多按钮都没有」。
2. **事实性错误 4 处**：宽容度「自动补 1.5/1.0 档」、胶片卡片「ISO/类型/2.3 s 文字」、十种片门「竖构图自动反推」、相纸「灰掉＝与胶片不兼容」。
3. **过期/不准 3 处**：颗粒开关「打开才有分层颗粒」、光晕「重建约 2.2 秒」、未安装胶片「或提示未开放」。
4. **改名 3 条**：`范围 → 局部对比范围`、`耦合（DIR）→ DIR 耦合`、`日期背印（背印 chip）→ 日期背印`；别名表同步收紧（删 `局部对比范围→范围`、`日期背印→…` 两条冗余）。
5. **长度**：界面与顶栏 15 条按任务书压到每段 40–80 半角字符（实测 40–72，超长即拆句）。
   其余 42 条只做事实校订、不压长度——它们是编辑器「!」弹框的唯一来源（`findGuideEntry()`），
   压成标语会把量程/单位/引擎键名这些只有这里有的话丢掉。
6. 保留原有全部量程与引擎键名（`contrast_mask_scale`、`date_imprint_size` 等），只改说错的部分。

## §4 计数

- 条目总数：**57**（改前 50）。`grep -c "new GuideEntry("` = **58**，其中 1 条是 `EMPTY_GUIDE_ENTRY` 占位，不是卡片。
- 分组：界面与顶栏 **15** / 胶片 **2** / 印相 **13** / 前期 **22** / 边框 **3** / 相纸 **2** = 57。
- `GUIDE_VISUALS` 条目 **57**，与 `EDITOR_GUIDE` 一一对应（脚本核对：无缺图、无孤儿图）。
- 页面计数：`EditorGuidePage.ets:502` 用 `guideEntryCount()` 现算，副标题会自动变「57 条」；
  全仓**没有** `GUIDE_PARAM_COUNT` 常量，页面文件未改、不需要改。
- 版本号未动（产物仍是 `LATENT-v0.33.0-arm64-sign.hap`）。

## §5 未验证

1. **图标字形观感**：只核了「SDK 里存在 + 语义对」。`$r('sys.symbol.*')` 是运行时解析的，编译通过**不能**证明名字合法，所以额外用 `id_defined.json` 逐个核名；但 `square_grid_3x1_below_line_grid_1x2` 在 24–40 vp 下的实际字形没在真机看过。
2. **真机未连**（离线）：滚动时 chips 行周边发黑、玻璃顶栏、`deckChips()` 高度 0 的黑带——都在页面层，由并行子代理处理，本报告不背书。
3. **页面层图标 bug（不在本次可改范围）**：`deckIcon()` 没有为「眩光 / 扫描虚化 / 白点校正 / 黑点校正 / 局部对比范围」建映射，这几个 chip 实际画的是 `calendar`（默认兜底）。说明页给的是语义正确的图标，两边仍不一致，需页面侧修。
4. **引擎语义**：眩光、扫描虚化、白点/黑点校正、光晕扩散、去防光晕层的物理描述沿用改前文案（无引擎源码在本轮范围内回读），只删了查无出处的耗时数字。
5. **「变更后重建 2.3 s」这类耗时**来自 `NOMINAL_REBUILD_MS` 与各开关 note（0.6 / 1.1 / 0.4 s），真机实际耗时未测。

---

**摘要**

- 只改了 `app/entry/src/main/ets/model/editorGuide.ets` 一个文件，页面/组件零改动，版本号未升。
- 条目 50 → 57：界面与顶栏 8 → 15，补上全屏、缩略图带、两个「!」、背印面板、显影上锁、安全模式。
- 6 个语义不符的图标换掉（含 `rays`→`histogram`、`circle_dashed`→`square_split_2x1_dash`、`camera`→`hand_point_up_tap`）。
- 修掉 4 处事实错误：宽容度「自动补 1.5/1.0 档」、胶片卡片「ISO/类型/2.3 s」、片门「竖构图自动反推」、相纸「不兼容＝灰掉」。
- 3 条改名对齐界面真名：局部对比范围 / DIR 耦合 / 日期背印；别名表同步收紧。
- 界面与顶栏 15 条压到每段 40–80 半角字符；其余组只做事实校订，保住量程与引擎键名。
- 文件里用到的 27 个不同 symbol 名全部在 SDK `id_defined.json` 里逐个核准，无「不存在」项（脚本比对，missing = []）。
- `grep 对比/FAB/浮动按钮/右上角` 无失效描述，命中处均为参数名或真实位置。
- `bash engine-ohos/scripts/build-hap.sh --app` → BUILD SUCCESSFUL（12 s），签名 verify 通过，`.spv` 44/44。
- `bash engine-ohos/tests/arkts/run.sh` 全绿；`check-invisibles.py .` 退出码 0。
- 页面副标题用 `guideEntryCount()` 现算，会显示 57 条；无 `GUIDE_PARAM_COUNT` 需同步。
- 未验证：真机字形观感、页面层黑底/玻璃（并行子代理）、`deckIcon()` 缺映射导致 chip 图标仍是 calendar。
- 建议下一步：页面侧给「眩光/扫描虚化/白点/黑点/局部对比范围」补 `deckIcon()` 条目。
