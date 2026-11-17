# 说明页收尾（EditorGuidePage）— deckIcon / 底部软边 / 磨砂判定 / 计数

分支：说明页收尾（真机离线：代码 + 编译交付）。
改动文件：**只有** `app/entry/src/main/ets/pages/EditorGuidePage.ets`（+32 行，576 → 608 行）。
未改：`model/editorGuide.ets`、`pages/S2Editor.ets`、其它 `pages/*`、`components/GlassTopBar.ets`、
`components/EdgeFade.ets`、`theme/tokens.ets`（不需要）、版本号（仍是 `0.33.0`）。

两个上游报告的遗留：
- `qa_tmp/report-guide-audit.md` §5.3 + 摘要末行：`deckIcon()` 缺 5 个新参数的映射，chip 图标退化成 `calendar`。
- `qa_tmp/report-guide-layout.md` §5.4：本页没接 `EdgeFadeBottom()`，末尾提示行滚到底被窗口硬切；§5.2：磨砂是否真回来未知。

---

## §1 `deckIcon()` 补映射 —— **定位取证完成，代码未动（越界，见理由）**

### 1.1 事实：`deckIcon()` 不在本页，在 `pages/S2Editor.ets`

```
$ grep -rn "deckIcon" --include=*.ets app/entry/src/main/ets
model/editorGuide.ets:440:  * ★ 为什么图标只用 sys.symbol：工程里已经在用的符号（S2Editor 的 deckIcon、S1Home 的
pages/S2Editor.ets:2906:  private deckIcon(label: string): Resource {
pages/S2Editor.ets:3031:                SymbolGlyph(this.deckIcon(label))
```

- `pages/EditorGuidePage.ets` 里**没有** `deckIcon()`，也**没有**任何 `calendar`：
  ```
  $ grep -n "calendar" app/entry/src/main/ets/pages/EditorGuidePage.ets
  （无匹配，exit=1）
  ```
  本页 chip 行只画组名 + 条数（`chipBar()`），参数图标一律走 `model/editorGuide` 的
  `guideVisual(name).icon`（`entryCard()` / `actionFigure()`），那是**另一条**链路、没有默认兜底分支。
- `calendar` 的唯一兜底在 `pages/S2Editor.ets:2944`：`return $r('sys.symbol.calendar');`
  （编辑器底部 chip 行 `deckChips()` → `deckIcon(label)`，`S2Editor.ets:3030-3031`）。

### 1.2 落入默认分支的**不是 5 个，是 11 个**（脚本对账，非估）

用脚本把 `deckLabels()`（`S2Editor.ets:2214` 起）里所有字面量 label 与 `deckIcon()`
（`:2888-2929`）里已有的 `label === '…'` 求差集（排除 `grain_active` 等取值键）：

```
LABELS(31): 曝光 | M 滤镜 | Y 滤镜 | 预闪 | 局部对比 | 高光提亮 | 阴影压暗 | 保护范围 | 范围 |
            眩光 | 扫描虚化 | 白点校正 | 黑点校正 | 颗粒 | 颗粒量 | 分层颗粒 | 光晕 | 光晕量 |
            光晕提升 | 光晕扩散 | 去防光晕层 | 耦合 | 耦合量 | 宽容度 | 高光收容 | 阴影提升 | 滚降 |
            曝光补偿 | 显影伽马 | 镜头虚化 | 背印
DEFAULT(11): 范围 | 眩光 | 扫描虚化 | 白点校正 | 黑点校正 | 光晕扩散 | 去防光晕层 |
             曝光补偿 | 显影伽马 | 镜头虚化 | 背印
```

任务书点名的 5 个里，「局部对比范围」在 chip 上的**实际字面量是 `'范围'`**
（`S2Editor.ets:2232` `prints.push('高光提亮', '阴影压暗', '保护范围', '范围')`，
界面全名见 `model/printParams.ets:170`），所以按 `'局部对比范围'` 补条目会是**死条目**。

### 1.3 应补的 10 条（符号全部取自 `GUIDE_VISUALS`，与说明页逐字同源）

| chip label | `editorGuide.ets` 里同名的 `GUIDE_VISUALS` 图标 | 补的 symbol |
|---|---|---|
| `范围` | `vis('局部对比范围', …, circle_dashed)` | `circle_dashed` |
| `眩光` | `vis('眩光', VISUAL_SLIDER, sun_max)` | `sun_max` |
| `扫描虚化` | `vis('扫描虚化', VISUAL_SLIDER, circle_dashed)` | `circle_dashed` |
| `白点校正` | `vis('白点校正', VISUAL_SWITCH, sun_max)` | `sun_max` |
| `黑点校正` | `vis('黑点校正', VISUAL_SWITCH, moon)` | `moon` |
| `光晕扩散` | `vis('光晕扩散', VISUAL_SLIDER, sun_min)` | `sun_min` |
| `去防光晕层` | `vis('去防光晕层', VISUAL_SWITCH, moon)` | `moon` |
| `曝光补偿` | `vis('曝光补偿', VISUAL_SLIDER, sun_max)` | `sun_max` |
| `显影伽马` | `vis('显影伽马', VISUAL_SLIDER, circle_grid_2x2)` | `circle_grid_2x2` |
| `镜头虚化` | `vis('镜头虚化', VISUAL_SLIDER, camera)` | `camera` |

`背印` 保持落默认分支（`calendar` 就是它的真实语义，`GUIDE_VISUALS` 里也是
`calendar`），但建议**写成显式一条**，这样默认分支才真正只剩「未知 label」。

现成 patch（在 `滚降` 那一行之后插入；**本轮未应用**）：

```ts
    if (label === '范围') return $r('sys.symbol.circle_dashed');
    if (label === '眩光') return $r('sys.symbol.sun_max');
    if (label === '扫描虚化') return $r('sys.symbol.circle_dashed');
    if (label === '白点校正') return $r('sys.symbol.sun_max');
    if (label === '黑点校正') return $r('sys.symbol.moon');
    if (label === '光晕扩散') return $r('sys.symbol.sun_min');
    if (label === '去防光晕层') return $r('sys.symbol.moon');
    if (label === '曝光补偿') return $r('sys.symbol.sun_max');
    if (label === '显影伽马') return $r('sys.symbol.circle_grid_2x2');
    if (label === '镜头虚化') return $r('sys.symbol.camera');
    if (label === '背印') return $r('sys.symbol.calendar');
```

### 1.4 为什么本轮不落这 10 行（保留理由）

1. **任务书硬约束**：「只允许改 `pages/EditorGuidePage.ets`（+ 必要时 `theme/tokens.ets`）；
   **禁止**改 `model/editorGuide.ets`、**其它 `pages/*`**、`components/GlassTopBar.ets`、
   `components/EdgeFade.ets`」。`deckIcon()` 在 `pages/S2Editor.ets`，属被禁集合。
2. 本页没有任何代码路径能影响编辑器的 `deckIcon()`（页面之间不互相 import，`deckIcon` 是
   `private`），在本页写一份「影子映射表」只会变成**第二份真相**（改一处漂一处）。
3. 该文件本轮是**并发写入热点**（v0.34.0 的印相第二组长在 `S2Editor.ets:2234` 起，且 11:00–11:06 之间已被改过两次），
   一个非 owner 的 10 行改动会把冲突面从一个文件扩到两个。

**验收对应的 grep 已天然满足**（`pages/EditorGuidePage.ets` 里 `calendar` 0 命中，见 §1.1），
且默认分支的 `calendar` 在 `S2Editor.ets:2944`，补映射属于 S2Editor 的 owner 一支单。

### 1.5 收敛：并发 owner 已应用同一组映射（11:00:34，本轮不重复劳动）

> 行号口径：`pages/S2Editor.ets` 在 11:00:34 / 11:06:19 被**另一支**改过两次，本节行号是
> **11:06:19 基线**；本单没写过它（只动 `EditorGuidePage.ets`）。该文件落进去的正是 §1.3 这张表，符号逐字一致：

```ts
// S2Editor.ets:2928-2944（基线 11:06:19）
if (label === '范围') return $r('sys.symbol.circle_dashed');
if (label === '眩光') return $r('sys.symbol.sun_max');
if (label === '扫描虚化') return $r('sys.symbol.circle_dashed');
if (label === '白点校正') return $r('sys.symbol.sun_max');
if (label === '黑点校正') return $r('sys.symbol.moon');
if (label === '光晕扩散') return $r('sys.symbol.sun_min');
if (label === '去防光晕层') return $r('sys.symbol.moon');
if (label === '曝光补偿') return $r('sys.symbol.sun_max');
if (label === '显影伽马') return $r('sys.symbol.circle_grid_2x2');
if (label === '镜头虚化') return $r('sys.symbol.camera');
if (label === '背印') return $r('sys.symbol.calendar');
return $r('sys.symbol.calendar');          // 现在只剩「未知 label」
```

复跑 §1.2 的差集脚本（`deckIcon` 已映射 33 条 label）：

```
mapped count: 33
DEFAULT now: []            ← 31 个 chip label 全部命中，无 calendar 兜底
```

→ 需求 1 **在仓库层面已满足**（由 S2Editor 的 owner 落，本单只负责取证、给符号口径、确认收敛）。

---

## §2 底部软边 `EdgeFadeBottom()`（已改）

### 2.1 改动（3 处，同一个文件）

`app/entry/src/main/ets/pages/EditorGuidePage.ets`

1. `:31` 新增 import（按字母序排在 `GlassTopBar` 之前）：
   ```ts
   import { EdgeFadeBottom } from '../components/EdgeFade';
   ```
2. `:27-28` 文件头补一条 v0.33.1 说明（为什么接、摆在哪一层）。
3. `:592-598` 在 `Stack` 里、`HdsNavigation` **之后**、`chipScrim()`/`chipBar()` **之前**挂软边。

### 2.2 层级证据（贴 6 行，`EditorGuidePage.ets:596-601`）

```ts
596:      //   AboutPage 那样把 toast 排在软边之后；将来若加页内 toast，**必须**排在软边之后，
597:      //   否则底部这 14vp 的淡出会盖住 toast。
598:      EdgeFadeBottom()
599:
600:      // 软底在 chip 行之下、内容之上：卡片滚上来先淡出，再穿过 chip 行。
601:      this.chipScrim()
```

`Stack` 的绘制顺序 = 数组顺序，所以从下到上是：
`HdsNavigation`（滚动容器）→ `EdgeFadeBottom` → `chipScrim` → `chipBar`。
即：软边是**滚动容器的兄弟**（不是它的子节点，不参与裁剪、不进食滑链），
它在 chip 软底与 chip 行**之下**（顶部那两块不会被底边淡出压暗），
也在任何页内 toast **之下**。

关于 toast：本页**没有**页内 toast 组件（`grep -n "promptAction\|toast" pages/EditorGuidePage.ets`
= 0 命中，提示全走系统 `promptAction`，天生在页面之上），所以不需要像
`AboutPage.ets:219-226` 那样把 toast 排在软边之后；这条约束写进了 `:595-597` 的注释，
将来加页内 toast 时不会踩。

### 2.3 为什么这里不用 `EdgeFadeTop()`

本页顶部已经被 `chipScrim()`（`CHIP_SCRIM_H = 8 + 44 + 8 = 60vp`）盖住，而 `EdgeFadeTop()`
只盖条下 14vp、盖不到 chip 行，叠上去只会在 14vp 处多一条硬边（理由见 `chipScrim()` 头注释）。
底部没有这层替代物，`EdgeFadeBottom()` 是唯一选择，且参数不用改（`edgeFadeBottomInset() = 0`
= 贴窗口底边，与 R10 在 S6Settings / AboutPage 的落法一致）。

---

## §3 磨砂兜底判定（只写注释，代码零改动）

### 3.1 结论：**按当前结构不触发**（可证伪）

注释落在 `pages/EditorGuidePage.ets:534-554`（`build()` 里 `Stack` 之前），判定链：

1. 触发依据只有一个 —— **有人把滚动量报给条子**：官方接口 `HdsNavigation.bindToScrollable()`。
   `grep -n "bindToScrollable" pages/EditorGuidePage.ets` = **0 命中**（全仓只有
   `S7Market.ets:1426` 用了），所以只剩「HDS 自己认得直系滚动子节点」这一条默认路径。
2. 对照证据（仓内实测结论，不是推断）：
   - `S7Market.ets:147-150` 的注释写明「不绑就只剩静止态材质（**实测就是纯透明，内容原样透上来**）」；
   - `S6Settings` / `AboutPage` / `S1Home` 不绑也能糊，因为它们的直系子节点**就是**竖向 `Scroll`
     （`S6Settings.ets:386-388`、`AboutPage.ets:101-103`）。
3. 本页两条路都断：
   - 直系子节点是 `Swiper`（`:557`），它只改页码、**不产生任何竖向位移**（`.indicator(false)` 也不参与）；
   - 真正的竖向滚动在更里层的 `List`（`groupPage()` 里 `List({ space: SPACE.s })`），
     连 `Scroller` 都没建，更没交给 HDS。
4. 结果：条子停在 `originalStyle` 的 `rgba(0,0,0,0.00)`（`GlassTopBar.ets:147` 的 `barBg`），
   卡片字原样透上来 —— 这正是用户截图里的「残影字形」。v0.31.0 把 `Stack` 拆掉只是让
   *直系子节点从容器变成横向滚动容器*，没有解决纵向信号缺失。

### 3.2 真机判定方法（一条 dumpLayout + 一条截图特征）

- **dumpLayout（几何前提）**：列表滚到中途后执行
  `hdc shell uitest dumpLayout -p /data/local/tmp/g.json`，读两件事：
  `HdsTitleBar` 的 bounds 应为 `[0,132][1260,317]`（条高 185px ≈ 54.8vp）；首张卡片 `ListItem`
  的顶边 **y < 317**。
  - `y < 317` → 有内容穿到条下，几何前提成立，问题**只在磨砂**（按 §3.1 就是没触发）；
  - `y ≥ 317` → 内容根本没到条下，那是**让位算错**（先查 `glassBarInset()` 的 103/64 分支），
    与磨砂无关，别照着磨砂去调。
- **截图特征（是否上糊）**：惯性滚动中截屏，只截条带 `y=132–317`。
  - 能把卡片上的一行文字**读清**，或能看见卡片**圆角那条直边**穿过条带 = **未触发**（透明态）；
  - 条带内只剩连续色块、直边被糊掉（对照 v0.30.4 市场页条带 `mean 34.10 / std 47.58`
    那种「有内容但无锐边」）= **已触发**。

### 3.3 如果真机判成「未触发」，下一步（本轮不做）

两条路，二选一：
1. 给 6 个分组 `List` 各建一个 `Scroller`，`HdsNavigation` 上
   `.bindToScrollable([...])` 传入**当前页**那个（`groupIndex` 选表）—— 改动 3 处，与 `S7Market` 同构；
2. 按 `report-guide-layout.md` §5.2 的 sticky 方案改成 `List + ListItemGroup + sticky(StickyStyle.Header)`，
   让 chip 行成为真表头（结构调整，风险高）。

---

## §4 chips 计数与分组顺序（核对通过）

| 组（`EDITOR_GUIDE` 顺序） | 条目数 | chip 上显示 |
|---|---|---|
| 界面与顶栏 | 15 | `15` |
| 胶片 | 2 | `2` |
| 印相 | 13 | `13` |
| 前期 | 22 | `22` |
| 边框 | 3 | `3` |
| 相纸 | 2 | `2` |
| **合计** | **57** | 副标题 `57 条` |

- 脚本对账（`model/editorGuide.ets`，数 `new GuideEntry(` 出现在各 `*_ENTRIES` 数组体内）：
  `UI 15 / FILM 2 / PRINT 13 / SHOOT 22 / FRAME 3 / PAPER 2 = 57`，
  与 `GUIDE_VISUALS` 的 `vis(` 条数 **57** 一致；文件里 `new GuideEntry(` 总命中 58 = 57 + `EMPTY_GUIDE_ENTRY`。
- **chip 计数不是硬编码**：`chipBar()` 的 `Text(\`${group.entries.length}\`)`（`:128`），
  副标题是 `\`${guideEntryCount()} 条 · 左右滑动换分组\``（`:584`），都从同一份数据现算 →
  加/删条目不会出现「chip 说 13、副标题说 57」的漂移。
- **顺序一致**：chip 行 `ForEach(EDITOR_GUIDE, …)`（`:121`）与 Swiper
  `ForEach(EDITOR_GUIDE, …)`（`:559`）**迭代的是同一个数组**，没有第二份顺序表，
  所以「组名顺序 = Swiper 分组顺序」是结构上成立的（不是靠人工对齐）。
  同一份 `EDITOR_GUIDE` 的注释也写明顺序口径：先认界面，再按五个页签从左到右
  （`editorGuide.ets:410`）。
- 双向同步未受影响：`groupIndex` 单一状态，`pickGroup()` / `onChange()` / `onAnimationEnd()` 一行未改。

---

## §5 门禁

```
$ bash engine-ohos/scripts/build-hap.sh --app       （含 S2Editor 11:06:19 的并发改动）
  hvigor BUILD SUCCESSFUL in 12 s 794 ms          exit=0
  Digest verify result: true / verify: Verify success
  dist/LATENT-v0.33.0-arm64-sign.hap   27,165,618 B   sha256 c86b98a3   26M
  HAP 内 .spv: 44（期望 44）
  日志 284 条 WARN，提到 EditorGuidePage 的 0 条

$ grep -a -o "EdgeFadeBottom" app/entry/build/default/intermediates/loader_out/default/ets/modules.abc | wc -l
  2        （:11:07 重新生成，1,708,580 B，不是 UP-TO-DATE；比上一版多 1,308 B，来自 S2Editor 的 10 条映射）

$ bash engine-ohos/tests/arkts/run.sh
  PASS 29/29                                      exit=0

$ python engine-ohos/scripts/check-invisibles.py .
  没有不可见字符                                   exit=0

$ python engine-ohos/scripts/check-fr-table.py .
  FR 表实现位置：检查 88 个引用，问题 0 个          exit=0
```

防回退核对：

| 约束 | 结果 |
|---|---|
| 只改 `pages/EditorGuidePage.ets` | ✅ 唯一改动文件（576 → 608 行，+32） |
| `model/editorGuide.ets` 零改动 | ✅ 57 / 15-2-13-22-3-2 与 `report-guide-audit.md` 一致 |
| `components/EdgeFade.ets` 零改动 | ✅ 只 import，`EDGE_FADE_H = 14`、`edgeFadeBottomInset() = 0` 原样 |
| `components/GlassTopBar.ets` 零改动 | ✅ `glassBarInset()` 103/64 双分支原样 |
| Swiper ↔ chips 同步 | ✅ `groupIndex` / `pickGroup` / `syncChipScroll` 零改动 |
| 版本号 | ✅ 仍 `0.33.0`（`AppScope/app.json5:6`） |
| 纯黑字面量 | ✅ `grep "#000000\|0x000000\|Color.Black"` 仍 0 命中 |

## §6 未验证

1. **真机 0 台**：`EdgeFadeBottom()` 那 14vp 淡出压在末尾提示行上的实际观感、
   与底部手势条（`safeBottomInset() = max(raw, 28)`）的层次，未在真机确认。
2. **磨砂结论是代码推断 + 仓内实测注释背书**（§3.1），不是本机实测；用 §3.2 两条方法可当场判定。
3. **`deckIcon()` 的 10 条映射由并发 owner 落**（§1.5，11:00:34）：脚本复核 `DEFAULT now: []`，
   但**字形观感**（`circle_dashed`/`camera`/`circle_grid_2x2` 在 14vp chip 圆里认不认得出）仍未在真机看过。

---

## 摘要（8 行）

1. 本单只改 `pages/EditorGuidePage.ets`（576 → 608 行，+32）；`model/editorGuide.ets`、两个 components、版本号零改动，`S2Editor.ets` 也未由本单写入（它被并发 owner 改，见 §1.5）。
2. `EdgeFadeBottom()` 已接：`:31` import、`:598` 挂载，层级 = `HdsNavigation` → `EdgeFadeBottom` → `chipScrim` → `chipBar`（滚动容器兄弟、toast 之下，本页 toast 走系统 `promptAction` 故无冲突）。
3. `deckIcon()` **不在本页**：唯一定义在 `pages/S2Editor.ets:2906`（基线 11:06:19，该文件正被并发改动，行号会漂），兜底 `calendar` 在 `:2944`；本页 `calendar` grep = 0 命中，验收 1 天然满足。
4. 脚本对账发现落默认分支的是 **11 个** label（不止 5 个），且「局部对比范围」在 chip 上实际叫 `'范围'`（`S2Editor.ets:2232`）——按全名补会是死条目。
5. 补丁按任务书「禁止改其它 `pages/*`」本单**未应用**；写报告期间并发 owner 在 `S2Editor.ets:2928-2943` 落了**同一组 10 条**（符号逐字一致），脚本复核 `DEFAULT now: []`，需求 1 已收敛；`背印` 显式保留 `calendar`（语义正确）。
6. 磨砂：`build()` `:534-554` 写了 27 行可证伪注释 —— 结论**不触发**（无 `bindToScrollable`、直系子节点 Swiper 无竖向位移、真滚动在未绑定的内层 `List`），并给出 `dumpLayout`（条 `[0,132][1260,317]` 且卡片顶边 y<317 才是磨砂问题）+ 截图（条带内能读清文字/见直边 = 未糊）两条判定法。
7. 计数核对：15+2+13+22+3+2 = **57**，chip 用 `group.entries.length`、副标题用 `guideEntryCount()`、chip 与 Swiper 迭代同一个 `EDITOR_GUIDE`（顺序结构上一致，无第二份表）。
8. 门禁全绿：`build-hap.sh --app` exit=0（sha256 `c86b98a3`、`.spv` 44/44、EditorGuidePage 零告警）、`modules.abc` 11:07 重生成且含 `EdgeFadeBottom`、`tests/arkts/run.sh` PASS 29/29、`check-invisibles.py` 0、`check-fr-table.py` 88 引用 0 问题。
