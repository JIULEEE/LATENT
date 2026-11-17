# report-v0462 · v0.46.2 合规收口

日期：2026-11-08 · 范围：转场 / 热区 / 对比度 + 照片区浮动钮回归 · 结论：**PASS**

## 1 现象与改法

### 1.1 转场
- 现象：`motion.pageEnter()/pageExit()` 返回 `pageMotionDuration()` 的函数结果，ArkUI 只认字面量 → 实际 0ms；`S0Splash` 用 `router.replaceUrl`，**不触发任何 pageTransition**（历史 48ms 单帧）。
- 改法：helper 返回 `duration: 250`；14 个 `@Entry` 页统一 `PageTransitionEnter/Exit({ duration: 250, curve: pageCurve() }).opacity(0)`；启动首跳改 `router.pushUrl(...).then(() => setTimeout(() => router.clear(), 300))`；`S2Editor:572` 160→250、`:3166` 补 animation、`S7Market:802/1514` 120→250。
- 证据：`hilog -T MOTION` 实测
  - `enter MainPage start t=1794108340478` → `end t=1794108340760` = **282ms**
  - `exit S0Splash start t=1794108340471` → `end t=1794108340760` = **289ms**
  - `enter S2Editor start t=1794108171853` → `end t=1794108172088` = **235ms**
  - 首页→市场页签：mk1(0ms) 仍首页，mk2(269ms) 已到市场。
- 截图：`qa_tmp/v0462/tr1..tr4.jpeg`、`sp1..sp4`、`mk1..mk3`。

### 1.2 热区
- 56 处 `responseRegion`：高度统一 44vp 居中（`y: -((44-h)/2)`），宽度 `'100%'` / `44` / `'calc(100% + 16vp)'`；视觉尺寸与字号零改动。
- 顶栏 38vp 圆钮原 `x:0` 偏右，改 `x:-3` 居中；照片区两钮 38vp 视觉 + 44vp 热区。
- `SaveButton` 无 `responseRegion` 方法，两处改为控件高 44vp（导出面板、编辑器），报告中单列理由。

### 1.3 对比度
- `#7C8288`(4.42:1)→`#9CA2A8`(6.67:1 于 `#1B1B1E`)；`#8E8E93`(4.13:1)→`#A0A0A6`(6.61:1 / `#0B0B0C` 7.56:1)。覆盖 `tokens.ets`、`cardService.ets`、`PrintSlider.ets`、`S2Editor.ets` 4 处直写。目视复核仍为灰字。

### 1.4 回归
- `statsButton()/splitToggle()` 补回 photoStage 内层 Stack 顶部左右，`zIndex(10)`，开发中隐藏；dump 两钮 154×154px = 44×44vp。

## 2 验收数值

- checker：`检查 44 处图标 · FAIL 0 · WARN 0 · RESULT: PASS`（转场 14/14 页、热区 0、对比度 0）
- ArkTS：`bash engine-ohos/tests/arkts/run.sh` exit 0（printui 25 / 46 / 83 passed，ALL OK）
- 热区抽测 5 处：
  1. 顶栏返回圆钮：视觉 `[56,175][189,308]`，点 (50,170)（视觉外 6px）→ 返回首页 ✅
  2. HSL 色带 chip：视觉 `[238,2030][392,2128]`，点 (300,2024)（上沿外 6px）→ 「红 · 饱和」✅
  3. 引导页圆点：视觉 `[692,2503][713,2524]`，点中心 (702,2513) 与边缘 (694,2505) → 均「第 3 步 / 4」✅
  4. 裁切四角：从 (198,780) 拖到 (320,900) → 裁切框跟手缩小（crop2.jpeg）✅
  5. 照片区直方图/分屏钮：dump `[84,737][238,891]`、`[1082,737][1236,891]` = 44×44vp，点击分别开直方图/切分屏 ✅
- 构建：
  - HAP `dist/LATENT-v0.46.2-arm64-sign.hap` = **24,976,642 B**，sha256 `4676583ae6b0689e1e06338c13c36625e54dfce6d0929802d44ad98ca042bdc4`
  - APP `dist/LATENT-v0.46.2.app` = **14,347,695 B**，sha256 `3550de6ce588b14458102d9b5dc4a6d24a4249f3822d5f7e4d9eace269ec9363`
  - `app/AppScope/app.json5` = versionCode **4602** / versionName **0.46.2**
- 门禁四项：`verify-release --submit` **PASS**；`check-invisibles.py .` 0；`check-fr-table.py` 169 引用 / 0 问题；checker **PASS**。
- 环境：模拟器 `127.0.0.1:5555`（x86_64）在线；真机锁屏，转场/热区/对比度三项真机复核列入 `11-真机测试清单.md §15.37`。

## 3 摘要（最终 12 行）

1. checker 最终行：`检查 44 处图标 · FAIL 0 · WARN 0 · RESULT: PASS`
2. WARN 剩余：**0**（热区 0、对比度 0、转场 0）
3. 转场实测：首跳 282ms / 退出 289ms / 进编辑器 235ms（均 ≥200ms，纯 opacity）
4. 热区 1：顶栏返回圆钮，点视觉外 6px 仍返回首页
5. 热区 2：HSL chip，点上沿外 6px 仍切到「饱和」
6. 热区 3：引导页 6×6 圆点，点边缘 2vp 仍选中第 3 页
7. 热区 4：裁切四角，边缘拖动裁切框跟手缩小
8. 热区 5：直方图/分屏钮 dump 44×44vp，点击功能正常
9. HAP：24,976,642 B，sha256 `4676583ae6b0689e1e06338c13c36625e54dfce6d0929802d44ad98ca042bdc4`
10. APP：14,347,695 B，sha256 `3550de6ce588b14458102d9b5dc4a6d24a4249f3822d5f7e4d9eace269ec9363`
11. 门禁：checker PASS / arkts exit 0 / verify-release PASS / invisibles+fr-table 0
12. 版本：app.json5 4602 · 0.46.2；文档 118 已建，00/45/11 已更新
