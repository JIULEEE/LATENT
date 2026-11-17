# UI 合规静态自检报告（check-ui-compliance.py）

- 日期：2026-11-08
- 脚本：`engine-ohos/scripts/check-ui-compliance.py`（675 行，仅标准库）
- 命令：`python engine-ohos/scripts/check-ui-compliance.py .`
- 扫描范围：`app/entry/src/main/ets/**/*.ets`（82 个文件）
- 结果：**检查 44 处图标 · FAIL 31 · WARN 64 · RESULT: FAIL**
- 自检：`--selftest` → **SELFTEST 5/5**
- 门禁接入：`engine-ohos/scripts/verify-release.sh:276-284`（失败或脚本自身 rc=2 均判整条门禁 FAIL）

> 本报告只读扫描，未改任何 `app/**/*.ets`、未构建、未装包。

---

## 1. FAIL 清单（31 条）

### 1.1 页面转场缺失（2 条，AGENTS §1.4 明确点名的启动链页面）

| 文件:行号 | 结论 | 处理方 |
|---|---|---|
| `app/entry/src/main/ets/pages/S0Splash.ets:18` | `@Entry` 页缺 `pageTransition()`，首跳会瞬切 | **v0.46.1 修复代理处理中**（任务书预期命中） |
| `app/entry/src/main/ets/pages/MainPage.ets:53` | 同上 | **v0.46.1 修复代理处理中**（任务书预期命中） |

全部 12 个 `@Entry` 文件的逐条结果见脚本输出（PASS 项也会打印）：

| @Entry 文件 | pageTransition |
|---|---|
| `pages/AboutDetailPage.ets:75` | PASS |
| `pages/AboutPage.ets:29` | PASS |
| `pages/DiagnosticsPage.ets:49` | PASS |
| `pages/EditorGuidePage.ets:117` | PASS |
| `pages/MainPage.ets:53` | **FAIL** |
| `pages/OnboardingPage.ets:73` | PASS |
| `pages/PrivacyPage.ets:24` | PASS |
| `pages/S0Splash.ets:18` | **FAIL** |
| `pages/S2Editor.ets:747` | PASS |
| `pages/S8Storage.ets:28` | PASS |
| `pages/SampleMatrixPage.ets:32` | PASS |
| `pages/SettingsPage.ets:17` | PASS |

### 1.2 `.transition(...)` 缺动画/时长不足（5 条）

| 文件:行号 | 结论 | 处理方 |
|---|---|---|
| `app/entry/src/main/ets/pages/S1Home.ets:1695` | `.transition(TransitionEffect.OPACITY)` 缺 `.animation({...})` | **v0.46.1 修复代理处理中**（任务书预期命中） |
| `app/entry/src/main/ets/pages/S2Editor.ets:3136` | 同上（全屏查看提示条） | **v0.46.1 修复代理处理中**（任务书预期命中） |
| `app/entry/src/main/ets/pages/S2Editor.ets:572` | `.transition duration 160 <200`（`MOTION.quick`） | **需 v0.46.1 一并处理**（同类问题，任务书未列） |
| `app/entry/src/main/ets/pages/S7Market.ets:802` | `.transition duration 120 <200` | **需 v0.46.1 一并处理** |
| `app/entry/src/main/ets/pages/S7Market.ets:1514` | `.transition duration 120 <200` | **需 v0.46.1 一并处理** |

### 1.3 页面转场 duration 非字面量（22 条，系统性）

AGENTS.md §3 要求 `PageTransitionEnter/Exit` 的 `duration` 是**数字字面量**（ArkTS 会忽略
函数返回值）。当前 11 个页面统一写成 `PageTransitionEnter(pageEnter())` / `PageTransitionExit(pageExit())`，
helper 内部再经 `pageMotionDuration()` 取 220/250/300。脚本能解析出候选值，但按口径仍判 FAIL：

| 文件 | 行号（Enter / Exit） |
|---|---|
| `pages/AboutDetailPage.ets` | 221 / 222 |
| `pages/AboutPage.ets` | 89 / 90 |
| `pages/DiagnosticsPage.ets` | 1030 / 1031 |
| `pages/EditorGuidePage.ets` | 672 / 673 |
| `pages/OnboardingPage.ets` | 427 / 428 |
| `pages/PrivacyPage.ets` | 34 / 35 |
| `pages/S2Editor.ets` | 3215 / 3216 |
| `pages/S6Settings.ets` | 95 / 96 |
| `pages/S7Market.ets` | 136 / 137 |
| `pages/S8Storage.ets` | 441 / 442 |
| `pages/SampleMatrixPage.ets` | 315 / 316 |
| `pages/SettingsPage.ets` | 30 / 31 |

> 这 22 条**不是** v0.46.1 已列明的修复项，需要主会话决策：
> a) 接受「helper 返回值」写法 → 调整 AGENTS §3 与脚本口径；
> b) 改成字面量（例如统一 `duration: 300`）→ 满足审核下限但放弃按屏宽分档。
> 在决策前，`verify-release.sh` 会一直因这 22 条判 FAIL。

### 1.4 预期命中但已被 v0.46.1 提前修掉（本次未再 FAIL）

- `pages/S2Editor.ets:626` / `:634`：分屏抓握点两枚 `chevron_left/right` 已包 `Stack().width(16).height(16)`（原 12fp 实宽 6vp）。
- `pages/AboutDetailPage.ets:182`：`chevron_right` 已包 16×16 容器。
- `pages/S6Settings.ets:337`、`pages/S7Market.ets:1331`：chevron 也已有 16×16 / 40×40 容器。

---

## 2. WARN 清单（64 条）

| 类别 | 数量 | 分布 |
|---|---|---|
| 热区 <44 且无 `responseRegion` | 56 | `S2Editor.ets` 32、`ExportPanel.ets` 7、`DiagnosticsPage.ets` 4、`CurveEditor.ets` 2、`HslEditor.ets` 2、`PrintSlider.ets` 2、`FilmSheet.ets` 1、`PaperSheet.ets` 1、`MaterialDetailSheet.ets` 1、`EditorGuidePage.ets` 1、`OnboardingPage.ets` 1、`S7Market.ets` 1、`SampleMatrixPage.ets` 1 |
| 低对比度前景色 | 7 | `PrintSlider.ets:33`、`S2Editor.ets:4454/4462/5272/5709`、`cardService.ets:34`、`theme/tokens.ets:40` |
| 图标估宽 ==8vp（临界） | 1 | `OnboardingPage.ets:294`（`arrowshape_up_to_line` 16fp → 8.0vp） |

热区代表性命中（已知历史坑，AGENTS §1.2）：

- `S2Editor.ets:1690` / `:1860`：38×38 顶栏圆钮（宽高均 <44）。
- `S2Editor.ets:5422`：`height(16)` 的「重置本组」文本可点。
- `OnboardingPage.ets:417`：6vp 引导圆点可点（无 `responseRegion`）。
- `HslEditor.ets:93`：26×20 色带可点。
- `CurveEditor.ets:216`：34×24 通道 chip 可点。

对比度：`#8E8E93` 压深底实测 4.13:1、`#7C8288` 4.42:1，均 <4.5:1；`theme/tokens.ets:40`
是 `textTertiary` 的源头，改这一处可覆盖多数使用点。

> 56 条热区 WARN 多为**存量**问题，不属于本轮 v0.46.1 的 4 条审核驳回项；`--strict`
> 下它们会阻塞提审，需单独排期。完整 `文件:行号` 见脚本输出。

---

## 3. 脚本自检（5 个假输入）

| # | 用例 | 断言 | 结果 |
|---|---|---|---|
| 1 | `icon_narrow_fail` | chevron 12fp 无容器 → 图标 FAIL ×1 | PASS |
| 2 | `icon_wrapped_ok` | chevron 12fp 包 16×16 Stack → 不误报 | PASS |
| 3 | `entry_missing_transition` | `@Entry` 无 `pageTransition` → FAIL ×1 | PASS |
| 4 | `transition_duration` | `duration: 120` FAIL + 缺 `.animation` FAIL + 220/250 不误报 | PASS |
| 5 | `hotspot_and_contrast` | 30×30 onClick WARN + `#8E8E93` WARN；48×48 带 `responseRegion` 不误报 | PASS |

末行：`SELFTEST 5/5`。

---

## 4. 复跑

```bash
python engine-ohos/scripts/check-ui-compliance.py --selftest   # 5/5
python engine-ohos/scripts/check-ui-compliance.py .            # 当前 FAIL 31 / WARN 64
python engine-ohos/scripts/check-ui-compliance.py --strict .   # WARN 也阻塞
bash engine-ohos/scripts/verify-release.sh <hap>               # §5.9 自动调用
```
