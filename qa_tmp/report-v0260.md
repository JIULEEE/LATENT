# v0.26.0 实现报告：首次使用指南 + 编辑界面说明

> 用户原话（m13145）：「给我们软件加上一次的使用指南，指导用户怎么操作，然后在设置界面加一个介绍，介绍编辑界面里面每个功能和滑块是干嘛的写详细点」
>
> 范围：app 侧两件事（A 首用指南 / B 编辑界面说明详页），版本 0.26.0。**不改** `engine-ohos/`、`doc/`、`design/`。

## 0 进度日志（边做边追加）

- [x] 读编辑器结构、参数 spec、设置/首启链、既有 GuidePage
- [x] 状态键 + 路由（`latent_onboarding_seen_v1`，S0Splash / PrivacyPage → OnboardingPage，删旧 GuidePage）
- [x] OnboardingPage（4 步）
- [x] editorGuide 数据（五页签全量条目，37 条）
- [x] EditorGuidePage（List + ListItemGroup + 吸顶组标题）
- [x] 设置入口（关于卡下新增「使用指南」「编辑界面说明」）+ 版本号 0.26.0
- [x] 构建 + 三项校验（HAP 25,214,928 B / 0.26.0-2600；测试 0 failed；两个脚本 0 问题）
- [x] 覆盖核对表（26 个面向用户的键逐条对上，12 个未开放键说明理由）

## 1 事实基础（写文案前核对过，不是猜的）

- 五页签与 chip 来源：`app/entry/src/main/ets/pages/S2Editor.ets` 的 `LAUNCHERS`（:61）、`deckLabels()`（:2018）、`printDeck()/shootDeck()/frameDeck()/paperDeck()/filmDeck()`。
- 参数范围/单位/刻度：`app/entry/src/main/ets/model/printParams.ets`（`PRINT_SPECS`）、`shootParams.ets`（`SHOOT_SPECS`/`SHOOT_GROUPS`）、`frameParams.ets`（`FRAME_FORMATS`）；`paramSpec.ets` 只定义 `SliderSpec` 窄契约，**本身没有键**。
- 语义口径：`doc/05-开发文档/22-v0.5.0-宽容度接入.md`（room/rolloff）、`engine-ohos/upstream/engine/src/pipeline/contrast_mask.cpp:46-58`（N 档 = 离核心 4 档处向核心收 N 档）、上游 `param_manifest.py`（DIR/光晕/颗粒 tooltip）。
- 现有首启链：S0Splash → PrivacyPage（未同意）→ GuidePage（`guide_done` 为 false）→ MainPage。设置卡顺序：导入与显示 → 导出 → 存储与清理 → 关于 → 高级与诊断。

## 2 任务 A：首次使用指南

### 2.1 文件与状态

| 项 | 内容 |
| --- | --- |
| 新页 | `app/entry/src/main/ets/pages/OnboardingPage.ets`（4 步 Swiper + 圆点 + 跳过 + 下一步/开始使用） |
| 状态键 | `latent_onboarding_seen_v1`，写在 `services/debugService.ets` 的 `KEY_ONBOARDING` |
| 旧键迁移 | 旧 `guide_done`（原三步 GuidePage）命中即搬到新键并删除旧键，老用户升级后不会再被拦一次 |
| 首启触发 | `S0Splash`（已同意隐私）→ `OnboardingPage`；未同意 → `PrivacyPage`，同意后同样去 `OnboardingPage`。**隐私同意永远在前**，指南不插队 |
| 重看入口 | 设置 → 关于卡下方「使用指南」，`pushUrl({url:'pages/OnboardingPage', params:{replay:true}})` |
| 路由 | `main_pages.json` 用 `pages/OnboardingPage` 替换 `pages/GuidePage`；旧页删除（避免死路由与两份重叠文案） |

### 2.2 四步文案（截图级）

1. **先放一张照片进来** —— 首页「＋ 导入照片」；小贴士：长按「＋」走文件选择器进 RAW / 16bit TIFF。
2. **胶片决定味道，相纸决定落点** —— 底部胶囊切胶片、再切相纸；小贴士：相纸卡用你的照片实时试印。
3. **先印相，再动前期** —— 印相=只重印（快），前期=改负片（约 2 秒）；小贴士：分屏开关在右上、直方图在左上。
4. **导出，或者直接分享** —— 五档里的三档说明；小贴士：导出中可以离开页面。

> 为什么第 3 步只讲「曝光 / 滤镜 / 颗粒 / 光晕」而不逐条讲滑杆：首用页的职责是给路径，参数含义归任务 B 的详页，两个入口分工不重复。

### 2.3 插图（无新增图片资源）

- 第 1 步：虚线空卡 + `sys.symbol.plus`（纯排版模拟首页入口）。
- 第 2 步：仓库已有的 `spk/covers/film_kodak_portra_400.png` 与 `spk/covers/paper_kodak_portra_endura.png`，按编辑器卡片比例缩到 72×90。
- 第 3 步：三条静态假滑杆（不可拖），对应印相曝光 / M 滤镜 / 颗粒量。
- 第 4 步：三行导出档位，用 `sys.symbol.arrowshape_up_to_line`。

> 为什么不用插画：仓库里只有材料封面，没有 UI 插画；为一个一次性页面新增位图会拖包体，也会在平板/折叠屏上失真。

### 2.4 交互细节

- 左右滑动由 `Swiper` 提供；`.indicator(false)` + 自绘圆点（当前页 18×6，其余 6×6，可点跳页）。
- 「跳过」在最后一步隐藏（避免和「开始使用」并排两个出口）；系统返回键在首启等同「跳过」，重看时正常返回。
- `finish()` 先 `saveOnboardingSeen()` 再跳转；写盘失败也继续走 —— 最多下次再看一遍，不能把人卡在引导页。
- 重看时结束走 `router.back()` 回设置，不 `replaceUrl`，否则会把设置页从栈里顶掉。

## 3 任务 B：编辑界面说明

### 3.1 数据与页面分离

| 文件 | 职责 |
| --- | --- |
| `app/entry/src/main/ets/model/editorGuide.ets` | `class GuideEntry{name,what,effect,advice}`、`class GuideGroup{title,hint,entries}`、`EDITOR_GUIDE`（6 组 37 条）、`guideEntryCount()` |
| `app/entry/src/main/ets/pages/EditorGuidePage.ets` | 只渲染：`List` + `ListItemGroup`（`sticky(StickyStyle.Header)` 吸顶组标题）+ 每条三行「是什么 / 调大调小 / 建议」 |

- 分组：界面与顶栏（8）→ 胶片（2）→ 印相（9）→ 前期（13）→ 边框（3）→ 相纸（2），顺序即上手顺序。
- 为什么用 class 而不是 interface + 字面量：ArkTS 禁无类型对象字面量，`new GuideEntry(...)` 直接合法。
- 字号/间距全部走 `theme/tokens.ets`（`TYPE.sectionSize/bodySize/captionSize/microSize`、`SPACE`、`RADIUS.card`），标题栏用 `glassTitleBar('编辑界面说明', '37 条 · 五个页签', hasImmersive)`。
- 页面顶部留白 `glassBarInset()`（与 S8Storage 同法），内容穿到玻璃条底下，标题栏换档时整页不跳。

### 3.2 覆盖面

- 五页签的每个 chip：印相 5 个常驻 + 局部对比开启后 4 个；前期 5 个开关 chip + 4 个量/值 chip + 背印 chip；胶片/边框/相纸整页卡片各成条目。
- 顶栏四钮（返回 / 撤销 / 重做 / 导出）、照片两颗浮钮（直方图 / 分屏）、分屏中线圆钮、底部胶囊五页签、长按照片看原图，全部有独立条目。
- 语义不猜：局部对比的「N 档」按 `engine-ohos/upstream/engine/src/pipeline/contrast_mask.cpp:46-58`（离核心 4 档处向核心收 N 档）写；`core` / `scale` 分别按「保护半径 / 高斯半径占长边比例」写；宽容度按 `doc/05-开发文档/22-v0.5.0-宽容度接入.md` 写；光晕提升、DIR、颗粒按上游 `param_manifest.py` 的 tooltip 写。

### 3.3 设置里的两个入口

在「关于」卡（`S6Settings.ets:629`）下方新增一张两行卡片：「使用指南」→ OnboardingPage(replay)，「编辑界面说明」→ EditorGuidePage。

> 为什么不新开「帮助」分区标题：两条都是低频「看说明」，贴着版本信息比再起一个 11px 标题更省一次视觉跳转，也不改动既有的五段顺序（导入与显示 → 导出 → 存储与清理 → 关于 → 高级与诊断）。

## 4 构建与校验

### 4.1 构建

```
rm -rf app/entry/build/default/intermediates/{libs,stripped_native_libs,merged_native_libs}
bash engine-ohos/scripts/build-hap.sh --app
```

- `BUILD SUCCESSFUL`；未加 `--rebuild-engine`（引擎未改）。
- 产物：`engine-ohos/dist/LATENT-v0.26.0-arm64-sign.hap` = **25,214,928 B**（24.0 MiB），unsigned 25,131,350 B。
- HAP 内回读 `module.json`：`app.versionName = 0.26.0`、`app.versionCode = 2600`、`module.name = latent`。
- HAP 内 `resources/base/profile/main_pages.json` 含 `pages/OnboardingPage`、`pages/EditorGuidePage`，不含 `pages/GuidePage`。

### 4.2 三项校验

| 检查 | 结果 |
| --- | --- |
| `bash engine-ohos/tests/arkts/run.sh` | **0 failed**：frameParams 30、cropMath 21、rawGuard all passed、splitMath all passed、delta 9、params 13、icc 12、printui 21、paramsContract 8 |
| `python engine-ohos/scripts/check-invisibles.py .` | **没有不可见字符**（0 问题） |
| `python engine-ohos/scripts/check-fr-table.py .` | 检查 54 个引用，**问题 0 个** |

> 说明：`run.sh` 在本次改动前也是全绿，说明新增文案与页面没有碰到参数契约（`paramsContract` 仍逐键对齐 `kFields[]`）。

## 5 覆盖核对表（键 → 说明页条目）

### 5.1 先纠一个前提

`app/entry/src/main/ets/model/paramSpec.ets` **只有类型**（`interface SliderSpec`），**一个键都没有**；真正的键在
`model/printParams.ets`（`PRINT_SPECS` + `contrast_mask_active`）、`model/shootParams.ets`（`SHOOT_SPECS` + 5 个 `*_active`）、
`model/frameParams.ets`（`FrameKey`）、`model/types.ets`（`film_stock` / `print_stock`）。
所以下表按这三份 spec 的实际键核对，而不是按 `paramSpec.ets`。

### 5.2 面向用户的键（26/26 全覆盖）

| 键 | 说明页条目 |
| --- | --- |
| `film_stock` | 胶片 · 胶片卡片 |
| `print_stock` | 相纸 · 相纸卡片 |
| `print_exposure` | 印相 · 曝光 |
| `m_filter_shift` | 印相 · M 滤镜 |
| `y_filter_shift` | 印相 · Y 滤镜 |
| `preflash_exposure` | 印相 · 预闪 |
| `contrast_mask_active` | 印相 · 局部对比（开关） |
| `contrast_mask_highlights` | 印相 · 高光提亮 |
| `contrast_mask_shadows` | 印相 · 阴影压暗 |
| `contrast_mask_core` | 印相 · 保护范围 |
| `contrast_mask_scale` | 印相 · 范围 |
| `grain_active` | 前期 · 颗粒（开关） |
| `grain_amount` | 前期 · 颗粒量 |
| `grain_sublayers_active` | 前期 · 分层颗粒 |
| `halation_active` | 前期 · 光晕（开关） |
| `halation_amount` | 前期 · 光晕量 |
| `halation_boost_ev` | 前期 · 光晕提升 |
| `dir_couplers_active` | 前期 · 耦合（DIR） |
| `dir_couplers_amount` | 前期 · 耦合量 |
| `scene_latitude_active` | 前期 · 宽容度（开关 + 一键测量） |
| `scene_latitude_highlight_room` | 前期 · 高光收容 |
| `scene_latitude_shadow_room` | 前期 · 阴影提升 |
| `scene_latitude_rolloff` | 前期 · 滚降 |
| `date_imprint_active` | 前期 · 日期背印（背印 chip） |
| `overscan_active` | 边框 · 无边框 / 十种片门（共用开关） |
| `overscan_format` | 边框 · 十种片门 |

无参数键但可点的控件（8 条，均在「界面与顶栏」组）：返回、撤销 / 重做、导出、直方图浮钮、分屏浮钮、分屏中线圆钮、长按照片看原图、底部胶囊五页签。

### 5.3 不在 UI 里的键（12 个，写了会骗人；均标在「片边的隐藏参数（未开放）」条目里）

| 键 | 不面向用户的理由 |
| --- | --- |
| `overscan_holes` | 齿孔颜色（白/黑）属美术选项，v1 固定默认，UI 未暴露 |
| `overscan_leaks` | 漏光量需整卷重建，且当前没有可视预设，留在引擎默认 |
| `overscan_fog` | 同上（雾化），默认 1.0 |
| `overscan_edge_text` | 片边字要逐卷输入，v1 未做输入框 |
| `overscan_frame_number` | 帧号只在连拍/多张拼版时有意义，v1 单图 |
| `overscan_camera_seed` | 机背随机种子，调试用 |
| `overscan_frame_seed` | 帧种子，调试用 |
| `date_imprint_text` | 日期字符串需文本输入，v1 只给开关 |
| `date_imprint_style` | LCD/LED 二选一，v1 未做选择器 |
| `date_imprint_corner` | 四角位置，v1 未做选择器 |
| `date_imprint_ev` | 背印曝光补偿，v1 未做滑杆 |
| `date_imprint_size` | 背印字号，v1 未做滑杆 |

另：`overscan_gate` / `overscan_carrier` / `overscan_pair` / `date_imprint_placement` / `date_imprint_inset_x` / `date_imprint_inset_y` / `date_imprint_text_b` / `date_imprint_data_text` 连 `FrameKey` 类型里都没有（`frameParams.ets` 文件头注明 v1 不暴露），自然也不进说明页。

## 6 未验证项

| 项 | 原因 | 状态 |
| --- | --- | --- |
| 真机滑动/圆点/按钮手感（Swiper 阻尼、圆点 6→18 动画、跳过点击区） | 设备掉线，只有编译与逻辑验证 | **未验证** |
| 首启顺序（S0Splash → PrivacyPage → OnboardingPage → MainPage）与「只弹一次」 | 需真机连续两次冷启动 | **未验证** |
| 重看入口返回后设置页是否保持滚动位置 | 依赖 router.back 的真机行为 | **未验证** |
| `EditorGuidePage` 吸顶组标题在玻璃条下的观感（`glassBarInset` 真值） | 需刘海/挖孔机 | **未验证** |
| 旧键 `guide_done` 迁移 | 逻辑已写，未在带旧数据的设备上跑过 | **未验证** |
| 37 条文案的排版换行（长句在窄屏折行） | 需真机 360/390vp 宽 | **未验证** |

