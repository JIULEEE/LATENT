# 报告 · v0.59.9 `check-fr-table.py` 修复 + FR 表腐化清理

日期：2026-11-16 · 版本 `5908 / 0.59.8`（**未升版本号**，本轮是门禁修复 + 文档纠错，无运行时改动）

---

## 1 现象：门禁报「0 问题」，实际 62% 的引用从未被检查

`python engine-ohos/scripts/check-fr-table.py` 长期输出「检查 258 个引用，问题 0 个」，看起来全绿。

实际上脚本第 59 行是：

```python
if not (token.endswith('.ets') or token.endswith('.test.mjs')):
    continue
```

FR 表「实现位置」列的 token 有四种写法，**只有第一种能通过这个判断**：

| 写法 | 数量 | 旧脚本 |
|---|---|---|
| `pages/S1Home.ets` | 258 | ✅ 检查 |
| `viewmodels/EditorVM.ets#exportJpeg` | 348 | ❌ **静默跳过** |
| `pages/X.ets:2017` / `:135-148` | 52 | ❌ **静默跳过** |
| `theme/glass.ets#a/b/c` | 21 | ❌ **静默跳过** |

**421 / 679 = 62.0% 的引用从未被检查。**（旧脚本实测只检查 **258** 个，见 §2.3；5d 会话早先报的「426 / 683」是当时表还没改完的口径，比例一致。） 脚本一直报「0 问题」，是虚假绿灯。

这条是 5d 会话在 0.59.8 收口时发现的，我独立复现并确认。

## 2 修法

### 2.1 支持四种 token 形式

`engine-ohos/scripts/check-fr-table.py` 重写解析：

| 写法 | 判什么 |
|---|---|
| `pages/S1Home.ets` | 文件存在 |
| `viewmodels/EditorVM.ets#exportJpeg` | 文件里出现该标识符 |
| `pages/X.ets:2017` / `:135-148` / `:415,596` | 行号在文件范围内（支持多段） |
| `theme/glass.ets#a/b/c` | `/` 是**符号分隔符**，三个都要在 |

三个具体坑（都是第一版写错后发现的）：

1. **`#a/b/c` 里的 `/` 不是路径分隔符。** 我第一版按路径解析，把 FR-217 的 `theme/glass.ets#BADGE_RING_ALPHA/glassBorderBadge/glassBorderColor` 判成「文件不存在」——那是我自己上一轮写的行。
2. **`~~删线~~` 表示已移除。** FR-197 的实现位置写着 `` ~~`...#CanvasStage.filmKindText`~~（0.59.5 删除） ``，被删掉的符号当然找不到。脚本现在尊重这个标记，两种反引号顺序都处理：`` ~~`X`~~ `` 与 `` `~~X~~` ``。
3. **`#glassBarInset()` 带括号。** 原 `\bfunc\b` 在 `)` 后匹配不到边界。现在先剥参数表再查。

### 2.2 加 `--selftest`（13 条）

抽 `check_table(table_text, index)` 为纯函数，在内存里造表跑用例，覆盖：文件存在/缺失、`#func` 存在/缺失、行号正常/超范围/区间、多符号全在/缺一个、带括号函数、删线跳过、删线后接活 token、省略号跳过。

**为什么必须有**：这个脚本本身修过一次「62% 从未被检查」的洞，没有自检的话，下一个人改正则很容易把洞改回去而不自知。

### 2.3 反证

| 版本 | 检查数 | 问题数 | 性质 |
|---|---|---|---|
| 旧版（HEAD，原地复跑） | **258** | **0** | 虚假绿灯 |
| 新版 | **679** | **24** | 暴露真实腐化 |

## 3 暴露的 24 条：全是真腐化

逐条派代理核实「现在叫什么」，我抽查了关键证据。**没有一条是误报。**

| FR | 表里写的 | 现状 | 证据 |
|---|---|---|---|
| FR-61 | 6 个行号全过期 | 现为 4099 / 441 / 89 / 1323 / 344 / 29 | 逐文件 `grep -n pageTransition()` |
| FR-62 | `requestConsent` / `agcAgreed` / `loadPrivacyAgreed` / `privacy_agreed` | **全仓 0 命中**，`@kit.AppGalleryKit` 也没 import | `privacyService.ets` 只剩 12 行 1 个常量 |
| FR-79 | `kindFabs` / `fabLayer` | v0.32.1 删，改为标题栏下拉 `kindMenuLayer` / `kindMenuItem` | `S7Market.ets:93-99` 删除说明原文 |
| FR-97 | `#deckIcon` | 搬到 `model/editorGuide.ets#guideVisual` | 旧名只剩一句过期注释 |
| FR-102 | `#isDevelopingState` | 现为 `renderLifecycle#isDeveloping` + `EditorVM#developingNow` | 需求列自己写了「已删」 |
| FR-106 | `geoQuarterRow` / `geoRotationPanel` / `geoMirrorPanel` | v0.42.0 删，现为 `rotatePanel`（↺/↻/⇆/⇅）+ `rotateAngleRow` | 全仓无旧名 |
| FR-107 | `geoCropPanel` / `geoPanPanel` | v0.42.0 删，现为 `cropActions` + `CropOverlay` 拖框 | `doc/104:54` 明确记载 |
| FR-113/114 | `#gradeDeck` | 现为 `gradeBody` + `deckParams` | |
| FR-116 | `gradeParams#stageCurveX` | v0.44.2 删侧信道，x 走 `withCurvePoint` 显式参数 | 注释在 `:875` |
| FR-124/125 | `gradeChipRow` / `gradeGroupRow` / `DECK_TOTAL_MIN` | 现为 `deckSecondRow` / `catCircleRow` / `DECK_TOTAL`(=196，原「下限 184」) | |
| FR-126/130 | `shootCategoryRow` / `printCategoryRow` | 现为 `catCircleRow` | 需求数值也过期（7 类 19 chip → 10 类 33 chip） |
| FR-152 | `initialSnapshot:920` | v0.46.3 语义已改，现为 `defaultSnapshot` / `resetToDefault` | 页面注释自述 |
| FR-165 | `PrivacyPage#goNext` | v0.49.x 随同意流程删除，现落 `S0Splash#leave` / `OnboardingPage#finish` | |

## 4 FR-62 是最严重的一条：把计划写成了已完成

不是漏实现，是**方案在 v0.49.x 被主动废弃**，但 FR 表和 PRD 都没改。

**代码侧（全部确认 0 命中）**：`requestConsent` / `agcAgreed` / `loadPrivacyAgreed` / `savePrivacyAgreed` / `loadConsent` / `acceptLocally` / `PrivacyMode` / `KEY_PRIVACY` / `privacy_agreed` / `AppGalleryKit` / `privacyManager`。

**代码里写明了原因**（`privacyService.ets` 文件头）：

> 已接入 Huawei AGC **隐私托管**，首次启动的隐私声明弹窗由华为应用市场托管。应用若再自绘同意页/再请求同意，首启就会「双弹窗」——华为审核通知明确要求删除自建弹窗。

**启动链佐证**（`S0Splash.ets:38-42`）：

```ts
// ★ v0.49.x：首启隐私声明由 AGC 隐私托管弹出，应用不再自建隐私门禁
const target = loadOnboardingSeen(context) ? 'pages/MainPage' : 'pages/OnboardingPage';
```

只剩「看过使用指南没有」一个分支。

**文档链完整**：`doc/79 §9`（v0.49.x 追加）、`doc/146:28-33`（v0.50.0 合并）、`doc/145:28` AP-007（审核反馈双弹窗，状态「已修待验」）、`qa_tmp/report-privacy-hosting.md`。

**我改了 FR 表 + PRD 两处**：
- `doc/05-开发文档/45-FR实现对照表.md:87` 整行重写为「AGC 隐私托管 + 政策外链」
- `doc/03-PRD-需求文档.md:735`（需求正文）+ `:740`（服务接口清单）+ `:742`（边界说明）——原正文要求「自建本地确认页」，与代码**方向相反**

## 5 顺带修的两处 PRD 过期

| 位置 | 改前 | 改后 |
|---|---|---|
| `doc/03:734` FR-61 | 「进场淡入 + 8px 上移 160ms，出场淡出 120ms」 | 「纯淡入淡出 250ms，不位移」——AGENTS §1.4 明令禁止位移式转场且要求 ≥200ms，`PAGE_SHIFT_Y` 已删 |
| `doc/03:734` FR-61④ | 「首启链**不要求**转场」 | 「首启链**必须显式动画兜底**」——历史驳回 2 帧 / 6ms |
| `doc/03:742` 边界 | 「`PRIVACY_URL` 仍是占位地址，替换前是假入口」 | 「已是正式地址 `agreementId=2076989633148810688`，是真入口」 |

## 6 验收数字

| 门禁 | 结果 |
|---|---|
| `check-fr-table.py` | **679 引用 / 0 问题**（旧版实测 258 / 0，虚假绿灯） |
| `check-fr-table.py --selftest` | **13/13** |
| `check-ui-compliance.py` | FAIL 0 · WARN 0 · PASS |
| `check-ui-compliance.py --selftest` | **24/24** |
| `check-invisibles.py` | 0 |
| `run.sh` | **1343 ok / 0 FAIL** |
| `build-hap.sh --app --no-sign` | BUILD SUCCESSFUL · ArkTS ERROR 0 · `.spv` **45/45** |
| HAP | 见 §8.7 —— 不写死哈希（验证构建会反复覆盖 `dist/`） |

**引用没有被降级成空壳**：改完后仍有 **348 个带 `#func`** + **21 个多符号** + **52 个带行号** = 421 个在做实质检查，只有 258 个本来就是纯文件名（348+21+52+258 = 679）。

> 初稿写「54 个带行号 / 423 个实质检查」——数错了，实测 52 与 421。已按脚本同一套解析逻辑重算（`#a/b` 归多符号、带行号的归行号，互斥）。

## 7 遗留

1. **`composeDeck()` 死代码**：`pages/S2Editor.ets:3329` 无任何调用方，导致 `cropPanel()`（:3162）与 `rotatePanel()`（:3262）整段不可达。已在 FR-106/107 行内标注，**未清理**（属行为改动，应单开一轮）。
2. **`EditorVM` 死方法**：`rotateQuarter` / `autoOrient` / `setMirrorH` / `setMirrorV` / `setLockGate` / `setGeometryTightness` / `setGeometryPan` 均无 UI 调用方。
3. **过期注释**：`model/editorGuide.ets:1000` 仍写「S2Editor 的 deckIcon」。
4. **版本号未升**：本轮无运行时改动（只改门禁脚本 + 文档），未动 `app.json5`。若要出包，建议与 0.59.8 一起或单独升 0.59.9。

---

## 8 同轮处置：0.59.7 unsigned 包污染事故

### 8.1 事实

fc 会话复核发现，`dist/LATENT-v0.59.7-arm64-unsigned.hap`（20:56:43，29,502,722 B，sha256 `046eee4d…`）**混入了 0.59.8 的代码**：

| 符号 | 0.59.7 unsigned（污染） | 0.59.7 device-sign（19:35） |
|---|---|---|
| `acrylicGlyph` | **True** | False |
| `acrylicGlyphDim` | **True** | False |
| `acrylicSelectedEffect` | **True** | False |
| `modules.abc` 大小 | 3,491,744 | 3,490,424 |

而 `module.json` 里写的仍是 `0.59.7 / 5907`——**从包内版本号完全看不出来**。

### 8.2 时间线（复现）

```
20:54:16  pages/S2Editor.ets  改成 0.59.8 代码
20:56:43  构建 → 产出「版本号 0.59.7、代码 0.59.8」的包
21:00:35  app/AppScope/app.json5 才改成 5908 / 0.59.8
```

「先改代码、后改版本号」的窗口期被构建踩中。

### 8.3 全包审计

只此一个污染，其余版本号与内容一致：

```
0.59.6-arm64-sign         ver=0.59.6 abc=2,006,408 0.59.8符号=False
0.59.6-arm64-unsigned     ver=0.59.6 abc=3,489,868 False
0.59.6-device-sign        ver=0.59.6 abc=3,489,868 False
0.59.7-...-POLLUTED       ver=0.59.7 abc=3,491,744 True   <<< 唯一污染
0.59.7-device-sign        ver=0.59.7 abc=3,490,424 False
0.59.8-arm64-sign         ver=0.59.8 abc=2,008,272 True
0.59.8-arm64-unsigned     ver=0.59.8 abc=3,492,064 True
```

### 8.4 处置

按仓库「归档同版本旧文件」惯例**改名而非删除**（保留构建记录，但名字本身不可能被误用）：

`LATENT-v0.59.7-arm64-unsigned-POLLUTED-contains-0598-code.hap`

**0.59.7 可信产物只剩 `device-sign`**（29,623,748 B · `c17dfc25…`）。**不重编干净的 0.59.7 unsigned**：现在源码是 0.59.8，重编要先退版本号再改回，这个来回本身就是再污染风险，且 0.59.7 已被 0.59.8 取代。

### 8.5 新增构建门禁：`build-hap.sh` 版本一致性

**第一版设计是错的，实测推翻了它。** 我最初写「比对 `app.json5` 的 versionName 与 HAP 内 `module.json` 的 versionName」——实测把 `app.json5` 改成 0.59.9 后构建，包内也是 0.59.9，**校验照样通过**：hvigor 会用 `app.json5` 重新生成 `module.json`，两边永远相等。

真正要抓的是「**代码改了、版本号没改**」。改成按 mtime 判定：

```
app/entry/src/main/ets 下最新 .ets 的 mtime > app.json5 的 mtime
  → 说明改了代码却没 bump 版本号 → die
```

**双向反证**：

| 场景 | 结果 |
|---|---|
| `touch` 一个 `.ets`（模拟事故） | **ERROR: 改了代码但没改版本号**，退出码 **1** |
| 正常状态（`app.json5` 不比 `.ets` 旧） | `app.json5 不比 .ets 旧（版本号已跟上代码）`，构建成功 |

副作用：测试时误产出过一个 `LATENT-v0.59.9-arm64-unsigned.hap` 空壳包，已删除。

### 8.5.1 fc 复核发现门禁自身有两个洞（已修，双向反证）

fc 只读复核指出，§8.5 那一版门禁有两个漏洞——**两个都成立**，且第二个会让门禁在最重要的场景下整块失效。

**洞 ①：校验在 `cp` 之后。** 原顺序是 `:209` `cp -f "$UNSIGNED"`、`:270` `cp -f "$SIGNED"`、`:274` 才开始校验。门禁红了也只是在**已经被新代码覆盖的** `dist/LATENT-v<旧版本>-...hap` 上多打一行 ERROR —— 那正是 0.59.7 事故的形态。`die()` 是纯 `exit 1`，没有回滚 trap。

**修法**：整段上移到 `mkdir -p "$DIST"` 之前。校验只依赖 `$APP_JSON` 与 `ets_dir`，不依赖 HAP，上移无副作用。注释里写明理由：「`die()` 是纯 exit 1，没有回滚 trap，所以唯一可靠的做法是根本不写」。

**洞 ②：`--name` 完全绕过校验。** `APP_JSON` 原先只在「`--app` **且** 没给 `--name`」的分支里赋值，而校验块的条件是 `[[ "$APP" == 1 && -n "${APP_JSON:-}" && -f "$APP_JSON" ]]`。于是：

```bash
build-hap.sh --app --name LATENT-v0.59.9-arm64   # APP_JSON 为空 → 校验整块跳过
```

而 `--name` 正是「手工指定版本号产物名」的入口 —— 用它出包时恰恰是版本号与代码最容易错位的场景，门禁却恰好不生效。

**修法**：`APP_JSON` 在参数解析后**无条件**赋值（`--app` 时），`--name` 只覆盖 `NAME`。

**双向反证（实测）**：

| 场景 | 结果 |
|---|---|
| `--app --name LATENT-v0.59.8-arm64`，`app.json5` mtime 回拨到 20:26:04 | **REAL EXIT=1**；`最新 .ets: EditorGuidePage.ets (22:09:29)` vs `app.json5 (20:26:04)` |
| 同一场景检查 `dist` | `LATENT-v0.59.8-arm64-unsigned.hap` mtime 仍为 **22:18:11**（fc 那次构建），**未被写** |
| `touch app.json5` 后重跑 | EXIT=0，`app.json5 不比 .ets 旧`，BUILD SUCCESSFUL，`.spv` 45/45 |

### 8.6 fc 纠正我的一个真错

我一直写 `run.sh`「1336 断言 / **21 套**」。实测：

| 口径 | 数值 |
|---|---|
| `==> node` 调用次数（真实套件数） | **54** |
| 打印了 `passed, 0 failed` 汇总行的套件数 | 21 |
| `ok` 断言总数 | 1343 |

**21 是「打印了汇总行的套件数」，不是套件总数。** 这个错误跨了 0.59.6 / 0.59.7 / 0.59.8 三轮报告。fc 已在 `report-0.59.7-badge-ring.md` 注 3、FR-217、`report-0.59.8-photo-scrim.md` §4 三处更正。

### 8.7 §6 的 HAP 哈希不再写死

§6 原写 `HAP 29,503,175 B · sha256 df04b5be…`。该文件已被多次验证构建覆盖（fc 的 22:18 一次 → `42e68f0a…`，我为验证门禁又跑了几次 → 最后 22:26:47 `fa77f7e3…`）。**本报告不再引用 unsigned 包的具体哈希**，改为包内自检：

| 项 | 值 |
|---|---|
| `module.json` versionName / versionCode | `0.59.8` / `5908` |
| `modules.abc` 大小 | 3,492,064 B |
| 五个 0.59.8 符号 | `acrylicGlyph` / `acrylicGlyphDim` / `acrylicSelectedEffect` / `BADGE_RING_ALPHA` / `source_direct` 全部存在 |
| HAP 内 `.spv` | 45 |

验证构建会覆盖 `dist/` 是常态；报告里的哈希只在「发布包」那一轮才有意义。
