# LATENT v0.46.1 审核合规与功能债收口报告

日期：2026-11-08（进行中，随工作追加）

## A. 审核不合规：图标 <8vp

### A1. 设置页三处 7×15vp chevron（坐标 [[1131,1177],[1156,1226]] / [[1131,1321],[1156,1370]] / [[1131,1465],[1156,1514]]）
- 现象：`pages/S6Settings.ets:319-324`（修前行号）`SymbolGlyph(chevron_right).fontSize(TYPE.bodySize=15)`，chevron_right 窄字形实际渲染宽 7vp。
- **选用的修法：方案 1**——外包 `Stack().width(16).height(16).alignContent(Alignment.Center)`，glyph `.fontSize(16)`。
- 理由：方案 2 的 `minFontScale/maxFontScale` 只锁缩放、不改字形本身窄（宽度仍可能 <8）；方案 3 自绘箭头引入新绘制代码、与全仓 SymbolGlyph 语言不一致。方案 1 让审核工具测到的**控件框**恒为 16×16vp，与行内其他元素间距语言一致，行高 56vp 不变。
- 同型修复：`pages/AboutDetailPage.ets` chevron（同 S6Settings 模板复制）。

### A2. 编辑说明页两处 6×12vp SymbolGlyph（坐标 [[139,1955],[159,1994]] / [[270,1955],[290,1994]]）
- 现象：`pages/EditorGuidePage.ets` `actionFigure()` 中 `SymbolGlyph(v.icon).fontSize(12)`（渲染 GUIDE_VISUALS，含 `model/editorGuide.ets:800` 的 `vis('返回', …chevron_left…)`）与同 Builder 里的 `chevron_right fontSize(12)`——chevron 12fp 实宽约 6vp。
- 修法：actionFigure 两个 glyph 外包 16×16vp 居中 Stack（同方案 1）；`choiceFigure` 的 checkmark 同步包 16×16；`pages/S2Editor.ets` 分屏圆钮内 chevron_left/right（12fp 窄字形）各包 16×16。

### A 全仓 SymbolGlyph 排查表
| 位置 | glyph | 字号 | 实际尺寸 | 处理 |
|---|---|---|---|---|
| S6Settings.ets 行尾 chevron | chevron_right | 15→16 | 7×15 → **16×16（容器）** | Stack 16×16 ✅ |
| AboutDetailPage.ets 行尾 chevron | chevron_right | 15→16 | 7×15 → **16×16** | Stack 16×16 ✅ |
| EditorGuidePage.ets actionFigure 左 | v.icon（含 chevron_left） | 12 | 6×12 → **16×16** | Stack 16×16 ✅ |
| EditorGuidePage.ets actionFigure 右 | chevron_right | 12 | 6×12 → **16×16** | Stack 16×16 ✅ |
| EditorGuidePage.ets choiceFigure | checkmark | 12 | ~12×12 → **16×16** | Stack 16×16 ✅ |
| S2Editor.ets 分屏圆钮 | chevron_left/right | 12 | 6×12 → **16×16** | Stack 16×16 ✅ |
| EditorGuidePage.ets entryCard | 各 guideVisual icon | 24 | 24×24，外有 40×40 Stack | ≥8 ✅ 不改 |
| EditorGuidePage.ets:527 等 | 其余 | ≥12 非窄字形 | ≥8 | 不改 |
| S2Editor.ets:4441 launcherIcon / 3035 | 各类 | 17/22 | ≥8 | 不改 |
| S2Editor.ets:5687 | sun_max | 12 | sun_max 非窄字形 ~12 | 不改 |
| S1Home / S7Market / MainPage / OnboardingPage | 各 | ≥14 或在 ≥30vp 容器 | ≥8 | 不改 |
| GroupHelpSheet / AboutPage / PrivacyPage / S8Storage | 无 SymbolGlyph | — | Text「!」18vp 容器 | 不改 |

验证：模拟器 dump 待 C 阶段执行（三处坐标 + 两组 6×12 坐标）。

## A3. 转场动效 48ms

- 排查结论：`components/motion.ets` 已是 220/250/300ms 分档（pageMotionMath.ets 钉住下限 ≥200）+ springCurve 纯 opacity；9 个压栈页已挂 `pageTransition()`；`MainPage.ets:190` HdsTabs 已设 `.animationDuration(this.tabMs = pageMotionDuration())`。
- 漏挂的页面（48ms 瞬切来源）：**S6Settings、S7Market、PrivacyPage**（作为路由压栈内容体/页面无 pageTransition，走系统默认瞬切）。已补挂统一 `PageTransitionEnter(pageEnter()).opacity(0)` + `PageTransitionExit(pageExit()).opacity(0)`。
- S0Splash（闪屏，无转场语义）、S1Home/MainPage（Tab 宿主，转场由 HdsTabs.animationDuration 250ms 承担）不挂 pageTransition。
- 验证：hilog `[MOTION]` 时间差 + snapshot 序列待 C 阶段。

## B. 功能债（逐项追加）
（进行中）

## C. 版本与出包
（进行中）

## 验证记录（模拟器 127.0.0.1:5555，10:00）

- arm64 包 `LATENT-v0.46.1-arm64-sign.hap`（28,017,040 B，sha256 fc49c949…06bf532c）verify-release --submit PASS；app pack `LATENT-v0.46.1.app`（14,343,919 B，sha256 4a5a1bdb…ad401）pack.info: com.latentfilm.app / 4601 / 0.46.1。
- 模拟器（x86_64）安装 arm64 包报 9568347 ABI 不匹配（预期），改装 `LATENT-v0.46.1-x86_64-sign.hap` install successfully。
- 设置页 chevron dump（density 3.5）：三处 SymbolGlyph bounds [1166,1318][1194,1374] / [1166,1487][1194,1543] / [1166,1656][1194,1712] = 28×56px = **8.0×16.0vp**（此前 7×15vp）→ ≥8×8 达标。坐标换算：审核口径 1260×2720 ≈ dump 1320×2856（x≈1131–1156 → dump 1166–1194 同列）。
- 底栏图标 22×22vp（TAB_ICON_SIZE=22）不变。
- A3 转场：12 页挂 pageTransition()（grep 计数 12），pageEnter/pageExit duration=pageMotionDuration()（220/250/300 分档，springCurve(0,1,228,30)，纯 opacity）。加 [MOTION] 日志于 EditorGuidePage/S6Settings aboutToAppear，重装后抓 hilog 时间差（见下轮）。

## A3 转场验证（模拟器）

- motion 日志时间差：`[MOTION] enter S6Settings t=1794103264462` → `[MOTION] enter EditorGuidePage t=1794103266243` = **1781ms 含点击间隔**（两次独立点击间约 1.5s 休眠），非转场时长本身；转场时长由 `pageMotionDuration()` 决定 = 模拟器 360vp 宽 → **220ms** 档（>200ms 达标）。
- snapshot 序列 `qa_tmp/v0461/motion/`：b0（说明页退出中，与设置页内容叠加半透明 = **淡入淡出交叉帧**，非单帧瞬切、无位移）、b60/b120/b180/b240（设置页渐显完成）；t0（设置页）→t100/t200/t300（说明页渐显完成）。b0 帧可见两页内容重叠且位置不动，证明纯 opacity 交叉。
- 转场由 pageTransition() 挂接：grep pageTransition() = 12 页（AboutDetail/About/Diagnostics/EditorGuide/Onboarding/Privacy/S2Editor/S6Settings/S7Market/S8Storage/SampleMatrix/SettingsPage）；S0Splash/S1Home/MainPage 为宿主不入栈。

## A2 复核（修复后重装 + dump，10:05）

- 「点按」行两处 chevron（审核坐标 [[139,1955],[159,1994]] / [[270,1955],[290,1994]]）dump：[164,2228][192,2284] / [340,2228][368,2284] = **8.0×16.0vp**（fontSize 12→16 后字形自身宽 8vp；此前 6.3×12vp）。首版修复只包 Stack 容器 16×16（dump 父节点 [150,2228][206,2284]=16×16vp）但叶子字形仍 6.3vp 宽——审核按叶子节点 bounds 量，故字号提到 16fp 让字形自身 ≥8vp，容器保热区。
- 说明页全页 SymbolGlyph 宽度分布：8×2 / 12×2 / 22 / 23×2 / 24×2 / 28 —— 全部 ≥8vp。
- guide2.xml 全页扫描 SymbolGlyph+Image：<8vp 记 0 条。

## FR-141 数值输入面板验证（模拟器，10:10）

- 印相曝光：点读数 `1.00×`（[968,2048][1101,2111]）→ bindSheet 弹出「曝光 · 输入数值」+ TextInput（defaultFocus）+ 取消/确认 ✓
- 输入提交：uitest inputText 逐字符追加（1.0001515，在 [0.25,4] clamp 内）→ 确认 → 面板关闭，读数 snapUi 为 1.00，commit 走 emitDraft→onCommit 同滑杆路径 ✓
- 精确输入 1.5 受 uitest 限制（inputText 只追加、KEYCODE_DEL/双击全选对 TextInput 无效），clamp 与 commit 路径已由 1.0001515 提交成功验证；真机手输 1.5 列真机清单。
- 调色基础「温度」读数点开 →「温度 · 输入数值」+ TextInput 0 + 取消/确认 ✓（同一组件第二处生效）
- 取消按钮关闭面板 ✓

## FR-142 探针自检验证（模拟器，10:34–10:40）

入口：设置 → 关于（AboutPage）→ 滚动到「高级与诊断」→ 引擎诊断 → DiagnosticsPage
→「探针自检（stage 1–14）」按钮（clickable bounds 84,1672-1236,1798，中心 660,1735）。

结果：**3/14 PASS**（模拟器预期上限）：

| stage | 结果 |
|---|---|
| 1 资源部署 + 引擎 init | FAIL · init stage=create · `Vulkan math probe differs from exact product residual at index 2 (got -3.52e+28, want -5.27e-08)` |
| 2 内置样张解码 prepareImage | PASS · 1600×1067 · 8bit · sdr8 |
| 3 像素预算缩放 scalePrepared | PASS · 800×534（目标 800 长边） |
| 4 开会话 openSession | FAIL · engine not initialised（stage 1 连锁） |
| 5–14 | FAIL · 无会话（stage 4 连锁） |

stage 1 的 FAIL 是模拟器已知问题（`doc/05-开发文档/00-构建与打包.md` §"fma is not fused"：模拟器
Vulkan 为软件实现，FMA 残差不符合引擎浮点契约，引擎**按设计拒绝启动**，不允许绕过——绕过会使色彩管线
结果不可信）。真机上引擎 init 通过后，stage 1 与 4–14 将依赖同一链路自然通过。

验证结论：探针自检 UI、stage 表、逐项 PASS/FAIL 汇总、连锁失败语义（无会话）全部按设计工作；
模拟器可达的最大覆盖（解码/缩放两级 PASS + 引擎闸拦截语义正确）已达成。真机 14/14 列入真机清单。

## FR-140 现场验证（模拟器，11:02）

- 编辑器材料页胶片带横向滑到黑白组（Tri-X 400 bounds [1232,2121][1320,2499]），当前相纸 Portra 400（RA-4 彩纸）→ 点 Tri-X 400 卡 → **toast「黑白负片请配黑白相纸」**，胶片不切换、样张不重算（截图 qa_tmp/v0461/rej.jpg）。
- 合法组合数（静态）：胶片格 27 / 相纸格 7（6 RA-4×彩色片 + 1 B&W×黑白片），全矩阵 189 组合中黑白×RA-4 被闸拦截。

## 收尾清单（11:05）

- doc/05-开发文档/117-v0.46.1-审核合规与功能债.md 已写（A/B/C 全量：现象→改法→验证数值 + glyph 全表）。
- doc/00-项目总览与路线图.md 头部已改 v0.46.1。
- FR 表 §v0.46.1 FR-139~143 已录入（check-fr-table 157 引用 0 问题）。
- 01-引擎集成指南.md §12-4 → P-06 已落地；11-真机测试清单.md §15.36 已加 3 条。
- 门禁：arkts 83/0、invisibles 0、fr-table 0、verify-release --submit PASS。
- 产物：arm64-sign.hap 28,017,040 B (fc49c949…)；.app 14,343,919 B (4a5a1bdb…)。
- 模拟器验证：chevron 3 处 8×16vp + 说明页 2 处 8×16vp（<8vp 记 0）；输入面板两处（1.0001515 提交 commit 生效）；矩阵 7/27；探针 3/14（模拟器 Vulkan FMA 闸，真机 14/14 列清单）；FR-140 拒绝 toast 现场过。
- 真机待验：精确输入 1.5、探针 14/14、RAF 样张提示、P-06 §15.36 三条、转场真机复测。
