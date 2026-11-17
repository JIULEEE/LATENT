# v0.41.0 首页图标 + 设置行高对齐 · 子代理报告

- 报告：`qa_tmp/report-v0410-polish.md`（本文）
- 时间：2026-11-07 09:34–10:05
- 根：`D:/12423/Documents/project/SpektraLab-oh`
- 版本：**未改**，`app/AppScope/app.json5` 仍为 `versionCode 4100` / `versionName 0.41.0`；**未产出新的 `.app`**。
- 构建互斥：开场用 PowerShell 轮询 `hvigor|build-hap|build-app-release`（git-bash 无 `pgrep`），`mutex CLEAR after 0 checks (build procs=0)` @ 09:42:50，收口代理的构建已结束，未等待 30 分钟。
- 设备：模拟器 `127.0.0.1:5555`，`hdc tconn` 后 `TCP Connected localhost hdc`，`uname -m = x86_64`，窗口 `1320x2856`（本轮 1vp = 3.5px）。开场短暂显示 Offline（另一代理隔离了设备），恢复后全程可用。
- 用户原话（m15117）：「首页的加号和多选按钮的图标大小不一样，圆圈大小是一致的，但是里面的图标大小不一致要保持一致，大小去两个的中间值吧。设置界面的每个列表的高度都不一致要保持一致，例如关于这个就矮，存储的与清理的高度也不很高，每一个要保持一致」。

---

## §1 两个图标字号实测与取整

### 1.1 定位

`app/entry/src/main/ets/pages/S1Home.ets` 的 `titleMenu()`（HDS `HdsNavigationMenuContentOptions`）在「非多选」态按 `items.push(pick); items.push(add);` 放两个圆形按钮：

| 按钮 | 图标资源 | 改前写法 | 改前字号 |
|---|---|---|---|
| 左 · 多选 `pick` | `$r('sys.symbol.checkmark_circle')` | 只写 `.fontColor(...)`，**没有 `fontSize`** | ArkUI `SymbolGlyph` 默认 **16fp** = `a` |
| 右 · 导入 `add` | `$r('sys.symbol.plus')` | `.fontSize(22).fontColor(...)` | **22vp** = `b` |

两个圆形 `Button` 的直径由 HDS 渲染，源码里没有直径参数；用户明确「圆圈大小是一致的」，所以**只改圈内图标，不动圆圈**。

### 1.2 `a = 16` 的实测依据（不是猜的）

改前源码 `S1Home.ets` 的 mtime 为 2026-11-06 12:36:49，此后未改，因此旧 dump 与改前源码对应。取 `qa_tmp/n2.json`（另一台 1260×2844 模拟器，同一份源码，`uitest dumpLayout`）：

```
HdsMenuNode [909,128][1206,317]
  Button [909,155][1044,290]  135x135   ← 多选
    SymbolGlyph [950,196][1004,250]  w=54 h=54
  Button [1071,155][1206,290] 135x135   ← ＋
    SymbolGlyph [1101,186][1176,260] w=75 h=74
```

- 右圈显式 22vp → 缩放 `74 / 22 = 3.364 px/vp`（1260×2844 屏）。
- 左圈 `54 / 3.364 = 16.05 ≈ 16`；比值交叉验证 `54/74 = 0.730` vs `16/22 = 0.727`。
- 截图 `qa_tmp/n4.jpeg` 确认左圈是「圆圈内打勾」（多选）、右圈是「＋」，与 push 顺序一致；`qa_tmp/m2.json` 复现同一组 bounds。
- 状态栏 `[716,51]…` 等 y<140 的 4 个系统图标不在范围内；多选态的 trash/全选/完成（旧包 `qa_tmp/b/MS1.json`）也不是用户点名的这两个。

### 1.3 取整与落地

```
round((a + b) / 2) = round((16 + 22) / 2) = round(19) = 19
```

- 新增模块常量 `const HOME_MENU_ICON_SIZE = 19;`（`app/entry/src/main/ets/pages/S1Home.ets:156`，注释里写死 a/b/取整过程与「圆圈直径一律不改」）。
- `pick`（`S1Home.ets:416-418`）和 `add`（`S1Home.ets:427-429`）现在都读 `.fontSize(HOME_MENU_ICON_SIZE)`；删掉 `add` 上原来的 `.fontSize(22)`。
- `S1Home.ets:1445` / `:1490` 的两个 `.fontSize(22)` 属于导入底部面板的 `sourceRow()` / `rawSourceRow()`，不是右上角菜单，按最小改动原则未动。
- 唯一真源只有一个常量，防止以后「给其中一个单独补 fontSize」把差异改回来。

---

## §2 设置行高分布与统一值

### 2.1 改前分布（实测 + 源码）

`app/entry/src/main/ets/pages/S6Settings.ets`（857 行）没有独立的 `components/SettingsRow*.ets`，行构造器是文件内 `@Builder settingsRow(spec: SettingsRowSpec)`；备份见 `qa_tmp/S6Settings.ets.bak-v0410-polish`。

改前 dump（`qa_tmp/b/SET1.json` / `SET2.json`，1260×2844，1vp ≈ 3.386px，源码 mtime 2026-11-06 19:19:51 未变）：**12 个可见行容器一律 `w=1044 h=149` px ≈ 44vp**。所以「行容器本身」并非高低不一，观感不一致来自三处叠加：

1. **两类行写法不同**：10 个「带开关 / 纯文字」行写死 `.height(METRICS.touchMin)` = 44vp；`settingsRow()` 和色彩空间弹层却用 `.constraintSize({ minHeight: METRICS.touchMin })`，遇到两行副标题会自己长高 → 潜在不等高。
2. **卡片 padding 不一致**（用户点名的直接原因）：`导入与显示` / `导出` 是 `.padding(SPACE.l)`；`指南与显示偏好` 只有 `left/right/top`；**`存储与清理`、`关于` 只有 `left/right`，完全没有上下 padding** → 它们的单行贴着卡片上下边，整块看起来矮一截。
3. **分隔线不一致**：3 条 `Divider().color(DARK.lineSubtle)` 无 margin；5 条另带 `.margin({ top: SPACE.s, bottom: SPACE.s })`（8vp 上下）→ 相邻行 pitch 在「指南」卡是 149px、在「导出」卡是 204px，视觉节奏不齐。

### 2.2 统一值：**56 vp**

取「能容纳含副标题行的最小整档高度」：标题行 22vp + 2vp 间距 + 两行副标题 28vp = 52vp，留 4vp 余量 → **56vp**（也是本项目底栏条高既有值，`doc/05-开发文档/70-材料市场与卡片配置.md` §11）。改前 44vp 装两行副标题会溢出/被裁。

- 新增 `const SETTINGS_ROW_HEIGHT = 56;`（`app/entry/src/main/ets/pages/S6Settings.ets:72`，注释记录用户原话、改前分布、取值理由）。
- 所有行容器统一 `.height(SETTINGS_ROW_HEIGHT)`：2 处 `constraintSize({ minHeight })` + 10 处 `.height(METRICS.touchMin)` 全部替换，共 **15 行**（带开关 9、`settingsRow` 带副标题 5、纯文字 1）。
- 五张卡片统一 `.padding(SPACE.l)`（16vp 四边），**补上「关于」「存储与清理」缺的上下 padding**。
- 8 条 `Divider()` 统一为 `.color(DARK.lineSubtle)`，去掉 5 处 8vp 上下 margin，让「行 + 间距」也一致。
- **不改 `METRICS.touchMin`（44）**：`app/entry/src/main/ets/theme/tokens.ets` 里它被 `ExportPanel.ets` / `AboutDetailPage.ets` / `AboutPage.ets` / `DiagnosticsPage.ets` / `OnboardingPage.ets` 共用；`S6Settings.ets` 已从 `../theme/tokens` 的 import 中移除 `METRICS`。
- 文档结论写入 `doc/05-开发文档/70-材料市场与卡片配置.md` 新增 `## 12`（第 334 行起）：「首页图标统一为中间值 19」「设置行高统一为 56 vp」，附三件必须一起做的事，避免再被改坏。

---

## §3 dump 证据

设备：`127.0.0.1:5555` / x86_64 / `1320x2856`，装的包是本次构建的 `engine-ohos/dist/LATENT-v0.41.0-x86_64-sign.hap`（`hdc install -r` → `install bundle successfully.`，`aa start -a EntryAbility -b com.latentfilm.app`）。命令 `hdc -t 127.0.0.1:5555 shell "uitest dumpLayout -p /data/local/tmp/pol-*.json"`，`hdc file recv` 需 `MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*'`。完整原始数据：`qa_tmp/pol-dump-evidence.txt`。

### 3.1 P1 两个 `SymbolGlyph` bounds 相等（`qa_tmp/pol-home.json`）

```
SymbolGlyph [993,201][1060,268]   w=67 h=67   Button [956,164][1096,304]  140x140   ← 多选
SymbolGlyph [1161,201][1228,268]  w=67 h=67   Button [1124,164][1264,304] 140x140   ← ＋
```

- **两个图标宽高完全相等（67×67）**；改前是 54×54 / 75×74。
- **两个圆圈仍相等且未改**：140×140 = 40vp（改前 135×135 = 40vp，两台模拟器密度不同，换算成 vp 一致）。
- 19vp × 3.5 = 66.5px ≈ 67px，正好落在 54 与 75 的中间。
- 截图：`qa_tmp/pol-home.jpeg`（整屏，潜影 / 5 张，右上两个等大圆圈内图标等大）、`qa_tmp/pol-home-icons.jpeg`（右上裁切 410×230）。

### 3.2 P2 设置页所有行容器 bounds 高度相等

三次 dump 覆盖整页（窗口裁切的行以滚动后完整值为准）：`qa_tmp/pol-settings-top.json`、`qa_tmp/pol-settings-mid.json`、`qa_tmp/pol-settings-bottom.json`。

| 行 | 类型 | bounds | 高 |
|---|---|---|---|
| 导入保留原图 | 带开关 | `[112,531][1208,727]` | **196** |
| 卡片实时预览 | 带开关 | `[112,727][1208,923]` | **196** |
| 显示分屏缩略图带 | 带开关 | `[112,923][1208,1119]` | **196** |
| 使用指南 | 带副标题 | `[112,1346][1208,1542]` | **196** |
| 编辑界面说明 | 带副标题 | `[112,1543][1208,1739]` | **196** |
| 输入色彩空间 | 带副标题 | `[112,1740][1208,1936]` | **196** |
| 胶片边框与日期背印 | 带开关 | `[112,1937][1208,2133]` | **196** |
| 沉浸全屏 | 带开关 | `[112,2134][1208,2330]` | **196** |
| 触感反馈 | 带开关 | `[112,2331][1208,2527]` | **196** |
| 允许高像素处理（24MP） | 带开关 | `[112,1170][1208,1366]` | **196** |
| 导出时生成参数卡 | 带开关 | `[112,1367][1208,1563]` | **196** |
| 导出格式自检 | 纯文字 | `[112,1564][1208,1760]` | **196** |
| 导出同时保留文件副本 | 带开关 | `[112,1761][1208,1957]` | **196** |
| **存储与清理** | 带副标题 | `[112,2111][1208,2307]` | **196** |
| **关于** | 带副标题 | `[112,2461][1208,2657]` | **196** |

```
行数=15  高度集合=[196]  最大差=0px  (验收要求 ±1px → PASS)
```

- 196px ÷ 3.5 = **56vp**，与 `SETTINGS_ROW_HEIGHT` 一致；宽都是 1096px。
- 相邻行 pitch 196~197px（531→727→923 / 1346→1543→1740→1937→2134→2331 / 1170→1367→1564→1761），分隔线 margin 去掉后节奏统一。
- 用户点名的两张卡不再矮：存储与清理行底 2307 → 关于行顶 2461，间距 154px = 16vp 下 padding(56) + 12vp 卡片间距(42) + 16vp 上 padding(56)；改前只有约 42px。截图 `qa_tmp/pol-settings-mid.jpeg` 可见两张卡上下留白已补齐。
- 三类行截图：`qa_tmp/pol-row-toggle.jpeg`（带开关 ×3）、`qa_tmp/pol-row-subtitle.jpeg`（带副标题 ×3，含 chevron / sRGB 值）、`qa_tmp/pol-row-plaintext.jpeg`（纯文字「导出格式自检」）。整屏截图另有 `qa_tmp/pol-settings-top.jpeg` / `pol-settings-mid.jpeg` / `pol-settings-bottom.jpeg`。

---

## §4 门禁

### 4.1 模拟器装 x86_64 包 + 截图 + dump（Gate 1）— PASS

- `bash engine-ohos/scripts/build-hap.sh --app --abi x86_64` → `EXIT=0`，`BUILD SUCCESSFUL in 11 s 994 ms`，`CompileArkTS ... 5 s 143 ms`（仅既有 `pushUrl` / `getContext` deprecation WARN），`verify-app success`，日志 `qa_tmp/build-v0410-polish-x86.log`。
- 产物 `engine-ohos/dist/LATENT-v0.41.0-x86_64-sign.hap` 27,761,329 B，sha256 `fca89b29347dc97223de7133f15479d09bcaacc2f7244f125dfdc164265292d5`，包内 `libs/x86_64/liblatent.so`、44 个 `.spv`。
- 装机 + 拉起 + dump + 截图见 §3；`app/entry/build-profile.json5` 的 `abiFilters` 构建后已还原 `arm64-v8a`。

### 4.2 arm64 包 + 四项检查（Gate 2）— PASS

- `bash engine-ohos/scripts/build-hap.sh --app` → `EXIT=0`，`BUILD SUCCESSFUL in 6 s 552 ms`，日志 `qa_tmp/build-v0410-polish-arm64.log`；产物 `engine-ohos/dist/LATENT-v0.41.0-arm64-sign.hap` 27,618,809 B，sha256 `996f3c36a9f8d28e3ac4176f966d2e32709fc106a2ec3a383e1039b9537e99a3`，`libs/arm64-v8a/liblatent.so`。
- `bash engine-ohos/scripts/verify-release.sh engine-ohos/dist/LATENT-v0.41.0-arm64-sign.hap` → **EXIT 0 / `RESULT: PASS`**（日志 `qa_tmp/pol-verify-release.log`）：`versionName 0.41.0（与 app.json5 一致）`、`versionCode 4100`、`bundleName com.latentfilm.app`、profiles 34 / 字体 5 / 44 spv / 光谱 blob 9,450,196 B、`含 arm64-v8a`、符号 4 项、covers 27/7/10、2 项权限白名单、源码与文档无不可见字符、FR 对照表可解析、`签名验签通过（hap-sign-tool verify-app）`、`profile type=debug ... acls=0 项`。
- `python3 engine-ohos/scripts/check-invisibles.py .` → **`没有不可见字符`，EXIT 0**（写完文档 §12 后又复跑一次仍为 0）。
- `python3 engine-ohos/scripts/check-fr-table.py` → **`FR 表实现位置：检查 130 个引用，问题 0 个`，EXIT 0**（文档 §12 写入后复跑仍为 0）。
- `bash engine-ohos/tests/arkts/run.sh` → **EXIT 0 / 全绿**（439 行日志 `qa_tmp/pol-arkts-tests.log`）：frameParams 30、crop math 21、rawGuard all passed、splitMath all passed、delta 9、delta+clamp 13、iccInject 18、printui 25、paramsContract 8、pageMotionMath all passed、renderLifecycle/selection all passed、geometryParams 35、gradeParams **76 passed, 0 failed / ALL OK (gradeParams)**。

### 4.3 文档（Gate 3）— PASS

`doc/05-开发文档/70-材料市场与卡片配置.md` 新增 `## 12. v0.41.0 首页图标 / 设置行高最终结论（2026-11-07）`（§12.1 首页图标统一为中间值 **19vp**、§12.2 设置行高统一为 **56 vp**），写明 a/b 实测、取整式、唯一真源常量、改前三处根因、三件必须一起做的事、以及「不要改 `METRICS.touchMin`」的警告。

### 4.4 改动文件清单（未越界）

- 允许范围内：`app/entry/src/main/ets/pages/S1Home.ets`、`app/entry/src/main/ets/pages/S6Settings.ets`、`doc/05-开发文档/70-材料市场与卡片配置.md`。
- 未触碰：`pages/S2Editor.ets`、`pages/MainPage.ets`、`pages/S7Market.ets`、`engine-ohos/**` 源码、`app/entry/src/main/cpp/**`。`qa_tmp/**` 只新增证据/日志/备份。
- 版本号保持 4100 / 0.41.0；**没有生成新的 `.app`**。

---

## §5 未验证 / 已知残留

1. **`verify-release.sh --submit` 为 FAIL**（日志 `qa_tmp/pol-verify-release-submit.log`，`FAIL profile 类型是 debug，提审必须是 release` / `RESULT: 1 FAIL`）。`build-hap.sh --app` 用 DevEco 自动签名的 debug profile；出 release 签名要走 `build-app-release.sh`，而它会产 `.app` —— 本次明确「不要出 `.app`（后续统一出）」，故不在范围内。任务要求的是 `verify-release.sh` PASS（不带 `--submit`），已通过。提审前请统一用 release 签名重出。
2. **`engine-ohos/dist/LATENT-v0.41.0.app` 不含本次改动**：该文件 mtime 2026-11-07 09:39，由收口代理在我 09:56 改动之前产出。**后续统一出 `.app` 时必须重新构建**，否则会把这次两个打磨丢掉。我没有产任何 `.app`。
3. **真机未验证**：只在 x86_64 模拟器（127.0.0.1:5555）上装机验证；收口代理占用的真机 `2NP0224A10015764`（HBN-AL00）未跑。arm64 HAP 只做了静态 `verify-release.sh`，未装真机。
4. **改前/改后 px 不能直接比大小**：改前 dump 来自 1260×2844 屏（1vp≈3.364px），改后来自 1320×2856 屏（1vp=3.5px）。结论都在 vp 维度对齐（16→19→22vp；44→56vp；圆圈 40vp 未变），px 差异含密度因素，不是图标变大了 54→67。
5. **多选态菜单图标未重新测量**：进入多选后是 trash / 全选 / 完成 三个图标，用户只点名「加号和多选按钮」，按最小改动未动、未截图。旧包 `qa_tmp/b/MS1.json` 显示其 trash 为 75×74，若以后要统一需另开任务。
6. **色彩空间弹层 `spaceSheet()` 的选项行未做 dump 截图**：它同样改成了 `SETTINGS_ROW_HEIGHT = 56`（`S6Settings.ets:371`），但弹层未打开，不在 §3 的 15 行表格内；主列表的「输入色彩空间」行已验证 196px。
7. **设置页 `S6Settings.ets` 末尾既有陈旧注释**（`doc/.../70-...md` §11 末尾提到「尾巴自带 108vp 让位」）未按本次范围清理，仅为注释、代码读常量；留待后续处理。
8. **纯 ArkTS 改动未经 UI 自动化测试框架断言**：验收靠 `uitest dumpLayout` 的 bounds 数值 + 人工截图，未写自动化断言脚本；数值证据已落盘 `qa_tmp/pol-dump-evidence.txt`。
9. 构建日志里 `ArkTS:WARN 'pushUrl' has been deprecated`（`AboutDetailPage.ets:354`）、`getContext has been deprecated`（`S8Storage.ets`）均为改动前既有告警，与本次无关。

---

## 摘要（最后 10 行）

1. P1 实测 a=16fp（多选图标未写 fontSize）、b=22vp（＋ 显式 fontSize），中间值 round((16+22)/2)=19。
2. 新增 `S1Home.ets:156 const HOME_MENU_ICON_SIZE = 19`，两个图标共用；圆圈 40vp 直径一点没动。
3. 改后 dump：两个 SymbolGlyph 均 67×67（改前 54×54 / 75×74），两个 Button 仍 140×140，截图已存。
4. P2 根因：行高 44vp 两种写法 + 存储与清理/关于卡缺上下 padding + 分隔线 8vp margin 不一致。
5. 定案 `S6Settings.ets:72 const SETTINGS_ROW_HEIGHT = 56`；15 行统一 .height(56)、5 卡统一 16vp padding、8 条分隔线去 margin。
6. 改后 3 次 dump 合并：15 行容器全部 h=196px（=56vp），高度集合 [196]，最大差 0px（要求 ±1px）；三类行截图齐全。
7. Gate1 x86_64 包装模拟器、dump + 截图 PASS；Gate2 arm64 包 verify-release.sh RESULT: PASS。
8. check-invisibles.py EXIT 0、check-fr-table.py 0 问题、ArkTS 单测 EXIT 0 全绿（含 gradeParams 76 passed）。
9. 文档 §12 已记「首页图标统一为中间值 19」「设置行高统一为 56 vp」；版本仍 4100/0.41.0，未出 .app。
10. 未验证：--submit 提审签名 FAIL（debug profile，既有）、既有 .app 是改动前的需统一重出、真机/多选态/弹层选项行未测；详见 §5。
