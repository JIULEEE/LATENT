# 0.59.18 · 暗袋皮肤换色（A 暖灰黑底 + B 安全灯红强调）

> 版本：**应为 0.59.18 / 5918**。本轮 `app/AppScope/app.json5` 与 `model/changelog.ets`
> **由 2c 在 0.59.17 收口后统一 bump**（2c 本轮正在打包 0.59.17；本文件不写这两处，避免版本回退）。
> 日期 2026-11-17。设备：无（纯配色改动，未上真机）。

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
暗袋 6 条对比度：主字 15.88 / 次字 6.11 / 弱字 5.36 / accentInk 8.54 / onAccent 7.83 / 药丸 15.80。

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

## 4 未做 / 待做

1. **版本号与 changelog 由 2c 收口**：`app.json5` 5917 → **5918 / 0.59.18**，`model/changelog.ets`
   加一条（建议文案见 §6）。
2. **FR 表 FR-220 待 2c 插入**（行文本见 §6）。
3. **未上真机**：用户明确「直接画 html 界面就行不用上真机」。真机观感（尤其安全灯红在
   暗光下的观感）仍属未验，不要写成已验。
4. `doc/00-项目总览与路线图.md` 版本行由 2c 一并更新。

## 5 改动文件
| 文件 | 改动 |
|---|---|
| `app/entry/src/main/ets/theme/palettes.ets` | `SAFELIGHT` 26 字段整档替换 + 注释说明来源 |
| `engine-ohos/tests/arkts/palette.test.mjs` | `OVERLAY_TEXT.safelight` → `['#EDE6DC','#A99C8C']`；注释同步 |
| `design/18-UI硬约束与单一来源.md` | §1.5 暗袋行、v0.59.18 例外说明、遮罩文字值、亚克力 9.12/7.83、alpha 下限补充 |
| `qa_tmp/theme-contrast.py` | 暗袋 8 组 token、OVERLAYS、ACRYLIC_FG、BADGE_FG 全部换值 |
| `qa_tmp/safelight-v2-preview.html` | 新增「选定 = A 底 + B 强调」并设为默认选中；tertiary/warnText 同步 |

未改：`theme/tokens.ets`（仍是 `DARK` 的默认初值来源）、`theme/default.ets`（负片零变化）、
`theme/glass.ets`、任何页面、任何引擎代码、`app.json5`、`changelog.ets`。

## 6 交给 2c 的收口文本

**changelog 条目（建议）**：

```
0.59.18 · 暗袋皮肤换色：暖灰黑底 + 安全灯红
- 旧暖红黑底（#0B0709 / 灰玫瑰次字 #C8969A）判「偏红发紫、太闷太暗」，整档改为暖灰阶 #0C0B0A→#221F1B
- 暗袋成为四套里唯一不与琥珀共用强调色的皮肤：accent #FF8A70 / onAccent #2A0E08 / accentPressed #E06E56
- 门禁：palette.test 49/0；theme-contrast 164 组 FAIL 0；check-ui-compliance FAIL 0 WARN 0
```

**FR-220 行（建议）**：

```
| FR-220 | **暗袋皮肤换色（暖灰黑 + 安全灯红）**（v0.59.18，来源：用户 2026-11-17「第二主题这个配色不喜欢，换几个」）：用户先看 `qa_tmp/safelight-v2-preview.html` 四版 HTML 预览，选定「A 的底 + B 的强调色」。整档替换 `SAFELIGHT` 26 字段：底色走暖灰阶、灰玫瑰次字 #C8969A 改 #A99C8C、**强调色从共用琥珀改为本档安全灯红 #FF8A70**（四皮肤中首个独立 accent）。`textTertiary`/`warnText` 因 4.47/4.42 压 `bgRaised` 不达 4.5，抬为 #918676/#D5695A（4.59/4.69）。`stage` 与亚克力板不变 | `theme/palettes.ets#SAFELIGHT`、`engine-ohos/tests/arkts/palette.test.mjs`、`design/18-UI硬约束与单一来源.md`、`qa_tmp/theme-contrast.py` | palette.test **49/0**（暗袋 15.88/6.11/5.36/8.54/7.83/15.80）；theme-contrast **164 组 FAIL 0**（暗袋最差文字对 4.59；亚克力 5.83/3.55/3.14）；check-ui-compliance 69 图标 **FAIL 0 WARN 0**，徽标环 12 组 ≥2.0（暗袋 3.047/3.020/2.918）；亚克力 alpha 下限复算：红盘 0.68=2.90 跌破、0.70=3.14 通过 | ⏳ 真机观感未验（用户要求只做 HTML 预览）；折叠/横屏未测 |
```

## 7 仓库状态：未跟踪但被引用的文件（本轮不提交，待用户点头）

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
干净 clone 后这 8 个 token 会直接变成「文件不存在」。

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

### 7.5 影响与建议

- 干净 clone **编译不过**（`EntryAbility` / `S2Editor` / `S6Settings` / `EditorVM` 都 import 上述文件）。
- `run.sh` 的 4 个套件在干净 clone 上直接缺文件。
- 建议：0.59.18 出包、用户看到清单并点头后，由**一个会话**一次性
  `git add` 这 18 个源文件 + 16 张封面，其余会话不进 git。**本轮不动 git。**

## 8 0.59.18 changelog 文案终稿（供 2c 取用）

每条 ≤40 字：

```
- 暗袋换暖灰黑底，灰玫瑰次字全退
- 暗袋单独用安全灯红 #FF8A70，其余三套仍共用琥珀
- 弱字/警示字压浮层抬 1 步，过 4.5 门槛
```
