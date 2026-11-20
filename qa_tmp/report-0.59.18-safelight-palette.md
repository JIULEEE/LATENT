# 0.59.18 · 暗袋皮肤换色（A 暖灰黑底 + B 安全灯红强调）

> 版本：**0.59.18 / 5918**（`app/AppScope/app.json5` 与 `model/changelog.ets` 已由 2c 落库；
> 本报告全程不写这两处，避免版本回退）。
> 日期 2026-11-17（2026-11-18 补收口）。设备：HBN-AL00（`2NP0224A10015764`），竖屏已验 / 横屏待补。
> 用户对配色本身明确「不用上真机」，真机帧只用于**确认落地的就是选定的那版**。

---

## 1 现象

用户 2026-11-17：「第二主题这个配色不喜欢换几个」——第二套皮肤「暗袋」（`THEME_ORDER[1]`）。

对齐后确认的痛点（多选）：**底色偏红发紫**（`#0B0709` / `#221821`）、**太闷太暗**；
方向选「中性暖黑（红退成点缀）」，强调色选「暗袋单独换」。

## 2 改法

用户先看 `qa_tmp/safelight-v2-preview.html`（HTML 界面预览，四版同屏切换），
选定 **A 的底 + B 的强调色**。只改 `theme/palettes.ets#SAFELIGHT` 一个纯数据对象，
调用点零改动（`applyTheme` 逐字段拷贝到 `DARK`）。

| Token | 旧值（暖红黑） | 新值（暖灰黑 + 安全灯红） |
|---|---|---|
| `bgBase` | `#0B0709` | `#0C0B0A` |
| `bgSurface` | `#161014` | `#171513` |
| `bgRaised` | `#221821` | `#221F1B` |
| `lineSubtle` / `lineStrong` | `#2E2129` / `#433039` | `#2E2A25` / `#4A443B` |
| `textPrimary` | `#F0E1DE` | `#EDE6DC` |
| `textSecondary` | `#C8969A`（灰玫瑰） | `#A99C8C` |
| `textTertiary` | `#B57F85` | `#918676` |
| `accent` | `#E8A33D`（共用琥珀） | **`#FF8A70`（本档独立）** |
| `accentPressed` | `#C98528` | `#E06E56` |
| `accentGhost` | `rgba(232,163,61,0.14)` | `rgba(255,138,112,0.14)` |
| `accentInk` | `#E8A33D` | `#FF8A70`（深色档 `=== accent`） |
| `onAccent` | `#1A0A0D` | `#2A0E08` |
| `pillFill` / `pillText` | `#F6EDEA` / `#170E11` | `#F6EFE6` / `#2A0E08` |
| `overlay` / `scrim` | `rgba(10,4,8,.72)` / `.32` | `rgba(12,11,10,.72)` / `.32` |
| `overlayText` / Dim | `#F0E1DE` / `#C8969A` | `#EDE6DC` / `#A99C8C` |
| `glassFill` | `rgba(34,24,33,0.34)` | `rgba(34,31,27,0.34)` |
| `glassFallback` | `#0B0709` | `#0C0B0A` |
| `warn` / `warnText` | `#D2553F` / `#FF7A5C` | `#C9584A` / `#D5695A` |
| `wash` / `stage` | 未动 | `rgba(255,255,255,.07)` / `#0F0F11` |

`stage` 仍冻结 `#0F0F11` —— 照片上的亚克力板（`ACRYLIC_SCRIM`）与三颗浮钮**不受影响**。

**为什么 `textTertiary` 与 `warnText` 比预览里亮 1 步**：A 版初值 `#8F8474` / `#D26354`
在 `bgRaised #221F1B` 上只有 **4.47 / 4.42**，低于 4.5 门槛。抬到 `#918676` / `#D5695A` 后
为 **4.59 / 4.69**，层级（tertiary < secondary）与色相不变。

## 3 验收数值

### 3.1 数据契约门禁（`engine-ohos/tests/arkts/palette.test.mjs`）

```
结果：49 项通过，0 项失败（对比度 24 条，ColorTokens 26 字段）
```
暗袋 6 条对比度（**按测试里的配对写全，注意弱字/accentInk 是压 `bgBase`，不是 `bgRaised`**）：

| 配对（`palette.test.mjs` PAIRS） | 实测 |
|---|---|
| textPrimary / bgBase | 15.88 |
| textSecondary / bgRaised | 6.11 |
| textTertiary / bgBase | 5.50 |
| accentInk / bgBase | 8.54 |
| onAccent / accent | 7.83 |
| pillText / pillFill | 15.80 |

（上一稿这里写「弱字 5.36」是 `#8F8474` 初值时代的旧数，抬到 `#918676` 后压 `bgBase` 为 5.50；
压 `bgRaised` 才是 4.59，见 §3.2。两处背景不同，不要混看。）

### 3.2 对比度镜像（`qa_tmp/theme-contrast.py`）

```
共 164 组，FAIL 0 组
ALL PASS
```

暗袋 token 组（门槛 4.5）：

| 组 | 实测 |
|---|---|
| textPrimary / bgBase | **15.88** |
| textSecondary / bgSurface | **6.78** |
| textSecondary / bgRaised | **6.11** |
| textTertiary / bgRaised | **4.59** |
| accentInk / bgRaised | **7.13** |
| onAccent / accent | **7.83**（旧琥珀盘 9.12） |
| warnText / bgBase | **5.62** |
| warnText / bgRaised | **4.69** |

亚克力（照片上的浮钮，四皮肤同一块板，最差组在纯白照片）：

| 角色 | 门槛 | 暗袋实测 |
|---|---|---|
| overlayText（文字/「!」） | ≥4.5 | **5.83** |
| overlayTextDim@0.66（图形） | ≥3.0 | **3.55** |
| accent 选中盘 | ≥3.0 | **3.14** |

### 3.3 静态门禁（`engine-ohos/scripts/check-ui-compliance.py`）

```
检查 69 处图标 · FAIL 0 · WARN 0 · RESULT: PASS
```

rule 21 徽标环 12 组全 ≥2.0（alpha 从 `glass.ets` 现读）：

| 皮肤 | bgBase | bgSurface | bgRaised |
|---|---|---|---|
| negative | 3.041 | 3.023 | 2.954 |
| **safelight** | **3.047** | **3.020** | **2.918** |
| proof | 2.030 | 2.144 | 2.244 |
| lightbox | 2.058 | 2.170 | 2.259 |

（暗袋旧底时这三格更低；换暖灰底后环对比度反而略升。）

### 3.4 亚克力 alpha 下限（新增约束）

红盘对「点亮后的板」余量比琥珀小：

| alpha | 纯白板 | 琥珀 accent | 暗袋红 accent |
|---|---|---|---|
| 0.66 | `#616162` | 2.87 | **2.69** |
| 0.68 | `#5C5C5D` | 3.10 | **2.90（跌破 3.0）** |
| **0.70（现用）** | `#575758` | 3.35 | **3.14** |
| 0.72 | `#525254` | 3.61 | 3.39 |

**结论**：`ACRYLIC_ALPHA = 0.70` 仍是下限，但不能因为「琥珀 0.68 能过」就同步调低 ——
暗袋红盘在 0.68 只有 2.90。已写进 `design/18 §2.1 规则 2`。

### 3.5 低亮度（暗房 / 屏幕调暗）模型复核

「暗袋」的使用场景就是暗房或夜里，所以对**屏幕整体调暗**后各文字对会怎样做了个模型复核：
把前景与背景同时乘以同一个亮度系数（屏幕调暗＝发光强度等比下降），再走 WCAG 公式。

| 皮肤 | 1.00 | 0.797（实测休眠变暗） | 0.70 | 0.60 | 最差组 |
|---|---|---|---|---|---|
| 负片 NEGATIVE | 4.63 | 3.31 | 2.79 | 2.32 | 警示字/浮层 |
| **暗袋 0.59.18** | **4.59** | **3.35** | **2.83** | **2.34** | 弱字/浮层 |
| 暗袋 旧 | 5.19 | 3.69 | 3.08 | 2.54 | 弱字/浮层 |

读法（重要，别把这张表当成「不合格」）：

1. 比值随亮度下降**不是真的对比度崩了**，而是 WCAG 公式里那个固定的 `+0.05`（环境光反射项）不随屏幕调暗而缩，
   分母被抬高的比例越来越大。人眼在暗环境会做亮度适配，实际观感不按这条曲线走。
2. 这张表**只在同样的模型下横向比较才有意义**：新暗袋 3.35 与常年在用的负片 3.31 **基本齐平**，
   说明这套暖灰黑底在低亮度下的行为与默认皮肤同档，不是异常档。
3. 旧暗袋偏高（3.69），是因为它整体更亮、最差对是 5.19；新档把最差对压到 4.59（设计上更"退"的弱字），
   暗光余量随之变小。这是选的这个底带来的**已知取舍**，不是缺陷；
   若以后要补余量，动的是 `textTertiary`（`#918676` → 再亮一步 ≈ `#9A9080`），不要动底。

结论：不新增代码改动；「暗光观感」这一项由 **模型复核 + 与负片同档** 收口，真机主观观感仍未取景（用户明确要求不上真机）。

## 4 收口状态（2026-11-18 更新）

1. **版本号与 changelog：已完成（2c）** —— `app.json5` = **5918 / 0.59.18**；
   `model/changelog.ets` 顶部已加 0.59.18 条目（current=true）；`doc/00` 版本行已更新。
2. **FR 表：已插入，编号为 FR-227**（不是本报告原建议的 FR-220 —— 220 已被 v0.59.11
   「说明页分组「!」热区」占用，2c 取的是当前最大号 227 之后的值，正确）。
3. **构建：已完成（2c）** —— `engine-ohos/dist/LATENT-v0.59.18-arm64-{unsigned,sign,device-sign}.hap`
   + `.app`，`ets/modules.abc` 时间 23:40，晚于本改动的 23:35:56。
4. **真机：已验（2c，23:46）** —— `qa_tmp/device-05917/safelight-settings-05918.jpeg`、
   `safelight-market-05918.jpeg`。

### 4.1 本会话补做的独立复核（读包，不重新构建）

**重打后的包（2026-11-18 00:00–00:01，changelog 文案修正版）**：

| 产物 | 大小 | sha256（前 16） |
|---|---|---|
| `LATENT-v0.59.18-arm64-device-sign.hap` | 30,015,124 B | `a55425c31a15cdfb…` |
| `LATENT-v0.59.18-arm64-sign.hap` | 26,492,866 B | `e8e833e29d242e58…` |
| `LATENT-v0.59.18-arm64-unsigned.hap` | 29,893,628 B | `a7e3bcbe0fa7fb39…` |
| `LATENT-v0.59.18.app` | 15,256,723 B | `4598470637791ce0…` |

（device-sign 与 .app 的完整值：`a55425c31a15cdfb07227f834c1b303ad74e95b5e09591812f529d7279cea514`、
`4598470637791ce01103f109f62665836a546263f707f8bd8183ca5470b27607`。）

**包内证据**（`unzip -p …device-sign.hap 'ets/*' | grep -ac`）：

| 字符串 | 命中 | 含义 |
|---|---|---|
| `FF8A70` | 1 | 暗袋 `accent`（与 `accentInk` 同值，编译期并入同一字符串表项；上一版量到 2 是未去重） |
| `0C0B0A` | 1 | 暗袋 `bgBase` |
| `A99C8C` | 1 | 暗袋 `textSecondary` |
| `918676` | 1 | 暗袋 `textTertiary`（本轮抬高到 4.59 的那一值） |
| `E8A33D` | 1 | 其余三套仍共用琥珀 |
| `其余外观仍为琥珀` | 1 | 修正后的 changelog 文案已进包 |

`module.json`：`versionName 0.59.18 / versionCode 5918`。

**真机截图像素**（`qa_tmp/device-05917/safelight-settings-05918.jpeg`，JPEG，取样为中位数）：

| 位置 | 实测 | Token | 差 |
|---|---|---|---|
| 选中胶囊底（「标准 24MP」） | `#FF8971` | `#FF8A70` | 1 LSB |
| 页面底（卡片左边距） | `#0C0B09` | `#0C0B0A` | 1 LSB |
| 卡片面 | `#161513` | `#171513` | 1 LSB |

截图同时显示「设置 v0.59.18 (5918)」、外观四选一处「暗袋」选中环为安全灯红。

**第二屏（市场页）复核**（`qa_tmp/device-05917/safelight-market-05918.jpeg`，同样取中位数）：

| 位置 | 实测 | Token | 差 |
|---|---|---|---|
| 页面底（卡片竖缝 / 标题区左侧） | `#0C0B09` | `#0C0B0A` | 1 LSB |
| 卡片面（卡 1 / 卡 2 标题下） | `#24211C` / `#201F1B` | `#221F1B` | ≤2 LSB（JPEG） |
| 底栏「市场」图标+字（亮簇饱和取样） | `#FB8B72` | `accent #FF8A70` | 约 4 LSB |

（最后一行是**细笔画抗锯齿采样**，不是实心填充，本来就取不到满值；`#FB8B72` 只在色相/饱和度上证明是安全灯红，
不能当精确色值用。23 条官方配方卡与「官方」徽标均为暖色调，无灰玫瑰残留。）

**全量单测**（`bash engine-ohos/tests/arkts/run.sh`，2026-11-18 00:1x）：

```
EXIT=0
55 个套件 · 1457 条 ok · 0 条失败
```

（日志 `qa_tmp/runsh-05918.log`；3 处 `FAIL` 字样是测试用例名/复制文本，不是失败。）

### 4.2 仍未验 / 未做

1. **横屏**：未测。0.59.18 的设备会话由 2c 持有（`qa_tmp/device-05918/` 有 00:00 后的新帧），
   按「设备单持有者」不并发抢占；已请他顺手补两张横屏帧。
2. **折叠 / 展开**：**本机不可测** —— 设备为 HBN-AL00（Pura 70 Pro，直板机），无折叠态；
   历史清单里的折叠项是给 Mate X5 的，未接入。
3. **暗光环境观感**：**已用模型复核收口**（§3.5）—— 屏幕等比调暗后新暗袋最差文字对 3.35，
   与常用皮肤负片 3.31 齐平；真机主观观感未取景（用户已明确「不用上真机」）。
4. `engine-ohos/scripts/check-ui-compliance.py` 的 `SELFTEST_PALETTES` 常量里仍是旧暗袋值 ——
   那是 `--selftest` 的**合成夹具**，不是生产镜像（rule 17/21 运行时都从 `palettes.ets` 现读），
   故意未改。

## 5 改动文件
| 文件 | 改动 |
|---|---|
| `app/entry/src/main/ets/theme/palettes.ets` | `SAFELIGHT` 26 字段整档替换 + 注释说明来源 |
| `engine-ohos/tests/arkts/palette.test.mjs` | `OVERLAY_TEXT.safelight` → `['#EDE6DC','#A99C8C']`；注释同步 |
| `design/18-UI硬约束与单一来源.md` | §1.5 暗袋行、v0.59.18 例外说明、遮罩文字值、亚克力 9.12/7.83、alpha 下限补充 |
| `design/33-v0.59.18-暗袋换色.md` | **新增**：本轮设计差异说明（候选与选择、新旧色板、对比度、alpha 下限、未验项） |
| `design/28-v0.58.1-照片浮钮.md` | 顶部加「已被 v0.59.8 取代，别照抄数值」横幅（该文的按皮肤染色表已作废） |
| `doc/05-开发文档/45-FR实现对照表.md` | FR-227 行的 `textTertiary/bgBase` 5.36 → **5.50**（旧值，抬色后复算） |
| `qa_tmp/theme-contrast.py` | 暗袋 8 组 token、OVERLAYS、ACRYLIC_FG、BADGE_FG 全部换值 |
| `qa_tmp/safelight-v2-preview.html` | 新增「选定 = A 底 + B 强调」并设为默认选中；tertiary/warnText 同步 |

未改：`theme/tokens.ets`（仍是 `DARK` 的默认初值来源）、`theme/default.ets`（负片零变化）、
`theme/glass.ets`、任何页面、任何引擎代码、`app.json5`、`changelog.ets`。

> **入库注意**：`.gitignore` 第 11 行是 `/*` 白名单模式，`doc/**/*.md` 与 `design/**/*.md` **不在**豁免里，
> 按仓库约定要 `git add -f`。`design/33-…md` 是新文件，`git status` 里**看不见**（被忽略），
> 提交时必须显式 `git add -f "design/33-v0.59.18-暗袋换色.md"`，否则又会变成「本地有、库里没有」。

## 6 收口文本（已由 2c 采用，以下保留为原始建议）

> **状态**：已落库 —— changelog 见 `model/changelog.ets` 0.59.18 条目；FR 行为 **FR-227**
> （本段原写的 FR-220 与 v0.59.11 的「说明页分组「!」热区」撞号，已作废）。

**changelog 条目（建议）**：

```
0.59.18 · 暗袋皮肤换色：暖灰黑底 + 安全灯红
- 旧暖红黑底（#0B0709 / 灰玫瑰次字 #C8969A）判「偏红发紫、太闷太暗」，整档改为暖灰阶 #0C0B0A→#221F1B
- 暗袋成为四套里唯一不与琥珀共用强调色的皮肤：accent #FF8A70 / onAccent #2A0E08 / accentPressed #E06E56
- 门禁：palette.test 49/0；theme-contrast 164 组 FAIL 0；check-ui-compliance FAIL 0 WARN 0
```

**FR 行（建议；已以 FR-227 落库）**：

```
| FR-227 | **暗袋皮肤换色（暖灰黑 + 安全灯红）**（v0.59.18，来源：用户 2026-11-17「第二主题这个配色不喜欢，换几个」）：用户先看 `qa_tmp/safelight-v2-preview.html` 四版 HTML 预览，选定「A 的底 + B 的强调色」。整档替换 `SAFELIGHT` 26 字段：底色走暖灰阶、灰玫瑰次字 #C8969A 改 #A99C8C、**强调色从共用琥珀改为本档安全灯红 #FF8A70**（四皮肤中首个独立 accent）。`textTertiary`/`warnText` 因 4.47/4.42 压 `bgRaised` 不达 4.5，抬为 #918676/#D5695A（4.59/4.69）。`stage` 与亚克力板不变 | `theme/palettes.ets#SAFELIGHT`、`engine-ohos/tests/arkts/palette.test.mjs`、`design/18-UI硬约束与单一来源.md`、`qa_tmp/theme-contrast.py` | palette.test **49/0**（暗袋 15.88/6.11/5.36/8.54/7.83/15.80）；theme-contrast **164 组 FAIL 0**（暗袋最差文字对 4.59；亚克力 5.83/3.55/3.14）；check-ui-compliance 69 图标 **FAIL 0 WARN 0**，徽标环 12 组 ≥2.0（暗袋 3.047/3.020/2.918）；亚克力 alpha 下限复算：红盘 0.68=2.90 跌破、0.70=3.14 通过 | ⏳ 真机观感未验（用户要求只做 HTML 预览）；折叠/横屏未测 |
```

## 7 仓库状态：曾未跟踪、**已由 2c 入库**（2026-11-18 复核）

> **闭环状态（2026-11-18 复核）**：下列文件已全部进版本库，本节的原始清单保留作事故记录。
> ```
> $ git status --porcelain | grep -c '^??'      → 0
> $ git ls-files --error-unmatch app/entry/src/main/ets/theme/palettes.ets  → TRACKED
> $ 18 个源/工具文件逐个 ls-files --error-unmatch → 18/18 ok
> $ git ls-files '.../presets/covers/official_*.jpg' | wc -l → 23（磁盘 23 张，全跟踪）
> ```
> 落地提交：`54cfe00 chore: 补齐从未入库的源文件、测试套件、探针脚本与配方封面`；
> 封面随 `8b3e3e5 release: v0.59.18 …` 一带入库。干净 clone 可编译这一项**已恢复**。

### 7.1 `app/entry/src/main/ets/` 下 7 个（都被**已跟踪**文件 import）

| 文件 | 行数 | 用途 | 所属 FR / 版本 | 已跟踪 importer |
|---|---|---|---|---|
| `components/ThemePicker.ets` | 130 | 皮肤选择 UI（设置页「外观」卡） | 主题系统 v0.57.1 | `pages/S6Settings.ets:46` |
| `services/themeApply.ets` | 62 | 启动时应用已存皮肤 | 主题系统 v0.57.1 | `entryability/EntryAbility.ets:21` |
| `theme/active.ets` | 125 | 皮肤生效层：写 `DARK` 活对象 + preferences | 主题系统 v0.57.1 | `EntryAbility.ets:22`、`theme/glass.ets:31` |
| `theme/default.ets` | 39 | 负片默认色板快照（单一来源） | 主题系统 v0.57.1 | `theme/tokens.ets:6` |
| `theme/palettes.ets` | 171 | 四皮肤纯数据（**本轮改暗袋**） | 主题系统 v0.57.1 / 0.59.18 | 间接：`active.ets:15-16` |
| `model/perspectiveMath.ets` | 664 | 透视 / 梯形校正数学 | **FR-203 / v0.58.0** | `model/geometryParams.ets:36-37` |
| `model/sourceDirect.ets` | 131 | 默认态直出契约 | **FR-209 / v0.59.0** | `viewmodels/EditorVM.ets:200-201`、`services/batchExport.ets:52` |

`ets/` 下未跟踪文件**恰好这 7 个**，没有第 8 个被 import 的。

### 7.2 另外 11 个源 / 工具文件（不在 `ets/`，但被 `run.sh` 与 FR 表点名）

| 文件 | 引用方 |
|---|---|
| `tests/arkts/palette.test.mjs` | `run.sh:276`；本轮门禁就是它 |
| `tests/arkts/perspective.test.mjs` | `run.sh:141-142`；FR-203 |
| `tests/arkts/previewCacheKey.test.mjs` | `run.sh:268-269` |
| `tests/arkts/sourceDirect.test.mjs` | `run.sh:280-281`；FR-209 |
| `tests/film_bypass/probe_direct_overscan_0593.py` | FR-213「实现位置」列 |
| `tests/film_bypass/probe_fr206.py`、`probe_fr206_three.py` | FR-206 调查 |
| `tests/film_bypass/run_source_direct.py` | FR-209 / FR-219 |
| `scripts/preset-covers/{README.md, apply_grade.cpp, gen_preset_covers.py}` | 0.59.15 官方配方封面生成链 |

**注意**：`check-fr-table.py` 只查「文件在磁盘上存在」，所以在本地跑是绿的；
干净 clone 后这 8 个 token 会直接变成「文件不存在」。（现已入库，见本节顶部闭环状态。）

### 7.3 16 张封面（不是孤儿）

`app/entry/src/main/resources/rawfile/presets/covers/official_*.jpg`（16 张）——
0.59.15 官方配方封面。路径按 `<id>.jpg` **约定拼接**，不在 `official.json` 里存文件名：
`components/PresetSheet.ets:45`、`pages/S7Market.ets:166`；`batchPresetFixes.test.mjs:456`
还断言每个官方配方的封面文件存在。缺了它们，市场页与批次页的官方配方卡没有封面。

### 7.4 为什么一直没进版本库（三条都查了）

```
$ git check-ignore -v app/entry/src/main/ets/theme/palettes.ets
（无输出 = 未被忽略；7 个文件逐个跑，全部 not ignored）

$ git ls-files -v | grep -E '^[a-z]'
（空 = 没有 assume-unchanged / skip-worktree）
$ git config --get core.excludesfile
（未设置）
$ git ls-files | grep -E '(^|/)\.gitignore$'
.gitignore          # 只有顶层一个
```

**结论**：没有任何技术阻挡，就是从来没 `git add`。最可能是各文件由不同会话分轮产出，
每轮只改工作区、没做提交。

### 7.5 影响与后续

- 曾有小半年时间**干净 clone 编译不过**（`EntryAbility` / `S2Editor` / `S6Settings` / `EditorVM` 都 import 上述文件），
  `run.sh` 的 4 个套件在干净 clone 上会缺文件 —— **已随 `54cfe00` 修复**。
- 留下的一条经验：`check-fr-table.py` 只查「文件在磁盘上存在」，所以本地跑永远是绿的，
  这类腐化只能靠 `git ls-files` 对比才发现。已记进内存 `latent-multi-session-file-claims`（第 11 条）。

## 8 0.59.18 changelog 文案终稿（供 2c 取用）

每条 ≤40 字：

```
- 暗袋换暖灰黑底，灰玫瑰次字全退
- 暗袋单独用安全灯红 #FF8A70，其余三套仍共用琥珀
- 弱字/警示字压浮层抬 1 步，过 4.5 门槛
```
