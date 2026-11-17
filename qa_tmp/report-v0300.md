# v0.30.0 报告：关于二级页 + 四项上提 + 二级页统一玻璃顶栏

版本：`app/AppScope/app.json5` → `versionCode 3000` / `versionName "0.30.0"`
范围：只改 `app/`；`engine-ohos/` 未改动（`.so` 为既有产物）。
产物：`engine-ohos/dist/LATENT-v0.30.0-arm64-sign.hap`（25.7 MB，sha256 `6277d909`，.spv 44/44）。

## 0. 改动文件表与理由

| 文件 | 改什么 | 为什么 |
| --- | --- | --- |
| `app/AppScope/app.json5` | `versionCode 3000` / `versionName "0.30.0"` | 本次版本号 |
| `app/entry/src/main/ets/pages/AboutDetailPage.ets` | **新建**：关于二级页（信息 / 链接 / 高级与诊断） | 用户原话①「做一个关于的二级界面……把这些关于的功能全部放进去」 |
| `app/entry/src/main/ets/services/logExportService.ets` | **新建**：从 `S6Settings` 抽出 `findCrashLog` / `saveEngineLog` / `saveCrashLog` | 导出日志的入口随「关于」进了二级页；逻辑留在设置页就是死代码 |
| `app/entry/src/main/resources/base/profile/main_pages.json` | 登记 `pages/AboutDetailPage` | 路由需要 |
| `app/entry/src/main/ets/pages/S6Settings.ets` | ①删掉「关于」大卡（11 行 + `materialLine` 诊断行 + 日志导出/内置样张等 9 个方法、`exportState`/`crashLogPath`/`materialTypes`/`immersive` 状态）②新增一级卡「指南与显示偏好」（使用指南 / 编辑界面说明 / 输入色彩空间 / 胶片边框与日期背印）③「关于」收成一行 `v0.30.0 · 3000` → `pages/AboutDetailPage` ④「模拟渲染」独立成「调试」卡 | 用户原话②「把使用指南、编辑界面说明、输入色彩空间、胶片边框与日期背印移到外面来」；③「关于」只做入口，一级页不再同时放信息与开关 |
| `app/entry/src/main/ets/components/GlassTopBar.ets` | 无材质（`withMaterial=false`）时标题条改用不透明底色 `#0B0B0C` 且关掉 `enableScrollEffect` | 见 §3.2：不改的话无材质设备上滚上来的正文直接压在标题文字上（实测「设置」与「使用指南」重叠），正是任务书禁止的失败态之一 |
| `app/entry/src/main/ets/pages/AboutPage.ets` | 删自绘「← 关于」行，改 `HdsNavigation` + `glassTitleBar('文档与许可', '许可全文与上游署名')`；标题改名 | 用户原话③；原名「关于」与上一层同名，会让人以为没跳转 |
| `app/entry/src/main/ets/pages/EditorGuidePage.ets` | 补 `.ignoreLayoutSafeArea(TOP)` | 原本已有玻璃条，但内容从状态栏下沿起算，凭空多出 39vp 空白 |
| `app/entry/src/main/ets/pages/S8Storage.ets` | 同上补 `.ignoreLayoutSafeArea(TOP)` | 同上 |
| `app/entry/src/main/ets/pages/DiagnosticsPage.ets` | 删自绘标题行（含「刷新」），改 `HdsNavigation` + 玻璃条；「刷新」搬进 `content.menu` | 用户原话③；标题条上动作只能挂 menu（同 `S1Home` 的「选择」） |
| `app/entry/src/main/ets/pages/SampleMatrixPage.ets` | 删自绘标题行（含「重跑」），改玻璃条 + 「重跑」进 menu；状态条加 `top: SPACE.s` | 同上；状态条原来是首行，贴玻璃条太紧 |
| `app/entry/src/main/ets/pages/OnboardingPage.ets` | 删自绘「潜影 / 跳过」56vp 行，改玻璃条（副标题「第 n/4 步」，「跳过」进 menu，最后一步不给） | 用户原话③；这一页正是「顶部不是液态玻璃而且非常高」的典型 |
| `app/entry/src/main/ets/pages/PrivacyPage.ets` | 改玻璃条（标题「隐私与数据」，`hideBackButton(true)`），正文去掉重复的小标题 | 与其余二级页同一套；同意门没有上一层，不给返回箭头 |

## 1. 一级页最终分组与顺序

`设置` 一级页自上而下：

1. **导入与显示**（导入保留原图 / 卡片实时预览 / 显示分屏缩略图带）— 原有
2. **指南与显示偏好**（**新**）：使用指南 → `OnboardingPage?replay=true`；编辑界面说明 → `EditorGuidePage`；输入色彩空间 → `bindSheet` 四选一（右侧值 `sRGB` 强调色）；胶片边框与日期背印（开关行，`frameSupported=false` 时补一行「当前引擎未启用边框/背印」）
3. **导出**（24MP / 参数卡 / 保留副本）— 原有
4. **存储与清理**（单行入口，右侧「已清理/可清理 X」）
5. **关于**（单行入口，右侧 `v0.30.0 · 3000`）
6. **调试**（模拟渲染（仅调试））

顺序理由：

- 「指南与显示偏好」紧跟「导入与显示」：四行里三行是「怎么看 / 怎么调」，与「显示」同族；而**输入色彩空间影响的是导入解码**，紧接在导入相关分组之后符合实际使用顺序（导入 → 看说明 → 校色 → 调观感）。
- 「关于」压到倒数第二：它是信息入口而非操作项，属于「翻到底才找」的类别，与 iOS/Android 设置页惯例一致。
- 「调试」独占最末：「模拟渲染」是开关，**不进「关于」**。v0.27.0 曾把所有开关收进「关于」，结果用户找不到，正是本次改版的起因；因此这次明确划线——「关于」只放信息与链接。
- **诊断三项（引擎诊断 / 样张矩阵 / 导出日志 / 导出异常日志）放在「关于」二级页的「高级与诊断」小节，一级页不重复。** 选这条而不是「一级保留三项」的理由：①它们是排障工具不是日常设置，与版本/许可同属「关于这台应用」；②沿用 v0.27.0 用户原话「把高级和诊断收进关于」；③一级页因此保持 6 组，不再像旧版那样一屏塞 11 项。

## 2. 关于二级页内容清单（`pages/AboutDetailPage.ets`）

顶栏：`关于` / 副标题 `v0.30.0 · 3000` / 返回箭头可用（`hideBackButton(false)`）。

| 区块 | 内容 | 类型 |
| --- | --- | --- |
| 字标 | 「潜影」30vp + `LATENT · 胶片光谱模拟` | 信息 |
| 应用 | 版本 `v0.30.0` / 构建号 `3000` / 包名 `com.latentfilm.app` / 渲染 `Vulkan 1.0 compute · 单帧一引擎` / 内部位深 `8bit · RGBA8`（读 `bufferBits`）/ 胶片 `25 支 · 相纸 9 张` / 液态玻璃 `types=N · immersive=1\|0` | 只读事实 |
| 链接与来源 | 文档与许可 → `pages/AboutPage`（行式，带箭头）；官网 `待上线`；源码仓库 `待上线`（这两行 `dim`，不假装能点） | 链接 + 占位 |
| 许可与致谢 | `GPL-3.0-or-later`（源码随包提供）；profiles / LUT 来自上游 spektrafilm，`CC BY-SA 4.0`；Nimbus Sans / Nimbus Mono PS `AGPL-3.0`；`上游 SPEKTRA FILM ENGINE · © Andrea Volpato` | 信息 |
| 高级与诊断 | 引擎诊断 → `DiagnosticsPage`；样张矩阵 → `SampleMatrixPage`；导出日志；导出异常日志（无异常时副标题写「没有异常日志：上次是正常退出的」）；用内置样张打开编辑器（`router.back()` 回首页） | 动作 |

**不放任何功能开关**（模拟渲染、边框背印留在设置一级页）。

## 3. 七 + 一 个二级页的顶栏四数表

模拟器 1320×2856，density≈3.5。`glassBarInset()` = 状态栏 39 + `GLASS_BAR_TITLE_H` 56 + `GLASS_BAR_BREATH` 8 = **103vp = 360px**。

共用基准（所有页一致）：

| 项 | 值 |
| --- | --- |
| 状态栏 | y = 0 – 136（39vp） |
| 标题条 | y = 136 – 332（56vp = 196px） |
| `glassBarInset()` | 360px（103vp） |
| 标题文字（有副标题） | y = 161 – 243（顶部距状态栏下沿 25px ≈ 7vp） |
| 标题文字（无副标题） | y = 148 – 255（首页 / 设置） |

| # | 页 | 标题 | 标题文字 y | 首内容 y | 与条下沿(332)间距 |
| --- | --- | --- | --- | --- | --- |
| 1 | `S1Home`（对照，未改） | 潜影 | 148–255 | 空态「还没有照片」1192（居中空态，不计） | — |
| 2 | `S6Settings`（对照，改内容） | 设置 | 148–255 | 458「导入与显示」 | 126px（36vp） |
| 3 | `OnboardingPage` | 使用指南 · 第 1/4 步 | 161–243 | 388（Swiper 卡片顶，卡内首字 867） | 56px（16vp） |
| 4 | `EditorGuidePage` | 编辑界面说明 | 161–243 | 416「这一页把编辑器里能点的东西…」 | 84px（24vp） |
| 5 | `S8Storage` | 存储与清理 | 161–243 | 416「已用」 | 84px（24vp） |
| 6 | `AboutDetailPage`（新） | 关于 · v0.30.0 · 3000 | 161–243 | 388「潜影」字标 | 56px（16vp） |
| 7 | `DiagnosticsPage` | 引擎诊断 | 161–243 | 402「引擎」 | 70px（20vp） |
| 8 | `SampleMatrixPage` | 样张矩阵 | 161–243 | 360（状态条，含 8vp padding） | 28px（8vp） |
| 9 | `AboutPage` | 文档与许可 | 161–243 | 416「潜影」字标 | 84px（24vp） |
| 10 | `PrivacyPage` | 隐私与数据（无副标题） | 180–287 | 980（居中留白后的字标） | — |

截图（`snapshot_display`，与本表同一轮 dump）：

- `qa_tmp/v0300-m-01-home.jpeg`
- `qa_tmp/v0300-m-02-settings-top.jpeg` / `qa_tmp/v0300-m-03-settings-bottom.jpeg`
- `qa_tmp/v0300-m-04-onboarding.jpeg`
- `qa_tmp/v0300-m-05-editor-guide.jpeg`
- `qa_tmp/v0300-m-06-storage.jpeg`
- `qa_tmp/v0300-m-07-about-detail.jpeg` / `qa_tmp/v0300-m-07b-about-detail-bottom.jpeg`
- `qa_tmp/v0300-m-08-diagnostics.jpeg`
- `qa_tmp/v0300-m-09-matrix.jpeg`
- `qa_tmp/v0300-m-10-about-doc.jpeg`
- 首启链路：`qa_tmp/v0300-p1-privacy.jpeg`、`qa_tmp/v0300-p2-onboarding-firstlaunch.jpeg`

### 3.1 为什么必须补 `ignoreLayoutSafeArea`

未加时 `HdsNavigation` 的 NavBarContent 从状态栏下沿（136）开始布局，而玻璃条是浮层、条子本身又占掉 39vp，于是内容起点被推后一倍：实测 `EditorGuidePage` 首行在 496（玻璃条下沿 332 之后 164px），用户看到的「顶部非常高」就是这个。补上 `.ignoreLayoutSafeArea([SYSTEM],[TOP])` 后与设置页同为 416。

### 3.2 无材质设备的回退（模拟器唯一的视觉差异）

`GlassTopBar.glassTitleBar()` 原来把 `originalStyle` / `scrollEffectStyle` 背景都设成全透明，靠 `systemMaterialEffect` 的磨砂托底。当 `hasImmersive=false`（模拟器无 Vulkan，`materialTypes=0`）时既没有磨砂也没有底色，滚上来的正文直接压在标题文字上——实测「设置」与「使用指南」在同一条 y 上重叠。

改法：`withMaterial=false` 时
- 背景 `#0B0B0C`（= `DARK.bgBase`，不透明）；
- `scrollEffectOpts: { enableScrollEffect: false }`（开着的话 HDS 会自己接管绘制并忽略背景色，实测传 rgba 仍是透明的）。

真机（有材质）路径完全不变。这条改动同时修好了首页/市场/设置三个一级页在模拟器上的同款重叠。

## 4. 门禁输出

```
==> build-hap.sh --app            BUILD SUCCESSFUL in 14 s / verify-app success
   dist/LATENT-v0.30.0-arm64-sign.hap   25751019  6277d909   25M
   HAP 内 .spv: 44（期望 44）

==> engine-ohos/tests/arkts/run.sh
   ✓ 每个 SHOOT_SPECS 键都在 kFields[] 里⋯ ✓ 夹值后仍越界的键为 0 ⋯ ✓ NaN / Infinity 被夹成有限值
   8 passed

==> engine-ohos/scripts/check-fr-table.py
   FR 表实现位置：检查 64 个引用，问题 0 个

==> engine-ohos/scripts/check-invisibles.py .
   没有不可见字符

==> engine-ohos/scripts/check-market-data.py
   films 27/27  papers 7/7  frames 10/10    RESULT: PASS
```

模拟器联调打包：`build-hap.sh --app --abi x86_64` → `dist/LATENT-v0.30.0-x86_64-sign.hap`（验证完毕，`abiFilters` 已由脚本还原为 arm64）。

## 5. 未验证项

1. **真机液态玻璃外观**：模拟器 `materialTypes=0`，本轮所有截图走的都是无材质回退（不透明条 + 无磨砂）。`systemMaterialEffect`（IMMERSIVE + EXQUISITE）这条路径本次没有真机截图可验，只有 v0.29.0 真机结论与代码一致。
2. **引擎相关画面**：模拟器无 Vulkan，`DiagnosticsPage` 显示「失败 · ?」、`SampleMatrixPage` 显示「准备失败: Vulkan math probe differs…」，属环境预期，不代表渲染回归。
3. **导出日志 / 导出异常日志**：搬到 `AboutDetailPage` 后只验证了行存在与文案，未实际点进系统文件选择器完成一次导出（模拟器选择器交互繁琐）。
4. **用内置样张打开编辑器**：迁移后代码同源（`FrameStore` + `router.back()`），但模拟器无引擎，未跑通。
5. **横屏 / 平板高状态栏**：`glassBarInset()` 的 `FALLBACK_STATUS_VP` 兜底与 `AppStorage['statusBarHeightVp']` 读取路径本轮未构造异常值验证。
6. **首启链路只跑了一次**：「隐私页 → 同意 → 使用指南（无返回箭头）→ 跳过 → 首页」，`replay` 分支（有返回箭头）另行验证过。
7. **输入色彩空间 bindSheet**：行位置与右侧值验证过，切换后的「已切换为 X，返回编辑器将自动重建」副标题未实际触发（需编辑器会话）。

## 15 行摘要

1. 新增 `pages/AboutDetailPage.ets`：字标、版本/构建/包名/位深/材质、文档与许可链接、GPL/CC BY-SA 致谢、高级与诊断五项动作。
2. `S6Settings` 的「关于」大卡整块拆掉，一级页只留一行「关于」，右侧直接显示 `v0.30.0 · 3000`。
3. 「使用指南 / 编辑界面说明 / 输入色彩空间 / 胶片边框与日期背印」上提为一级新卡「指南与显示偏好」，紧接「导入与显示」。
4. 诊断三项随「关于」进二级页，一级页不再重复；「模拟渲染」单独成「调试」卡放最末。
5. 日志导出逻辑抽到 `services/logExportService.ets`，`S6Settings` 删掉 9 个方法、4 个状态、6 个导入。
6. 7 个既有二级页 + 新关于页全部改成 `HdsNavigation` + `glassTitleBar()` + `padding({ top: glassBarInset() })`。
7. `EditorGuidePage` / `S8Storage` 补 `.ignoreLayoutSafeArea([SYSTEM],[TOP])`，内容起点从 496 → 416。
8. 手绘标题行（含返回箭头、刷新、重跑、跳过）全部删除，动作按钮改挂 `content.menu`。
9. `AboutPage` 标题改名「文档与许可」，避免与上一层「关于」同名。
10. `PrivacyPage` 也统一玻璃条，`hideBackButton(true)`（同意门没有上一层）。
11. 无材质设备回退：标题条改不透明 `#0B0B0C` 并关掉 `enableScrollEffect`，修掉「正文压在标题上」。
12. 顶栏四数：状态栏 0–136、标题条 136–332（56vp）、inset 360（103vp）、首内容 360–458 因页而异。
13. 门禁全绿：build-hap（arm64 签名包）、arkts 8 passed、check-fr-table 0 问题、check-invisibles 干净、check-market-data PASS。
14. 未验证集中在真机材质外观、引擎相关画面、文件选择器导出、高状态栏兜底。
15. 文档未改（交由 docs 子代理统一回填）。
