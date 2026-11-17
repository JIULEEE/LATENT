# 首页多选「全选」+ 设置「握持方式」清理（v0.32.2 收尾）

范围：`app/entry/src/main/ets/pages/S1Home.ets`、`pages/S6Settings.ets`、`model/selection.ets`（新）、
`services/handSide.ets`（仅注释）、`engine-ohos/tests/arkts/selection.test.mjs`（新）+ `run.sh`、
`doc/05-开发文档/11-真机测试清单.md`、`doc/05-开发文档/45-FR实现对照表.md`。
**未动**：`S2Editor` / `S7Market` / `EditorGuidePage` / `SampleMatrixPage` / `app.json5` / `EntryAbility`；**未升版本号**（`app.json5` 仍是 0.32.1，产物名里的 `v0.33.0` 由 `build-hap.sh` 按日期戳算，与本次改动无关）。

---

## §1 多选态「全选 / 全不选」

### 1.1 位置：顶栏第三项 `[全选] [删除] [完成]`

**为什么不做底部确认条左侧**：v0.32.1 已经把导入/删除搬进顶栏，**底部确认条已经不存在了** —— 多选态底下只剩
`GlassBottomTail()`（108vp 的尾巴）。为了放一颗全选再造一条浮在底部胶囊上方的悬浮条，等于把上一轮刚拆掉的悬浮层
（两个 FAB + 底部确认条）重新装回去，而且会和 `FAB_LIFT` / `TAB_BAR_RESERVE` 的让位计算打第二次架。顶栏是纯布局，
零新增悬浮层，`[删除] [完成]` 的相对顺序与位置**完全没动**（全选插在它们左边）。

**为什么用文字胶囊而不是图标**：三态里有两态（部分选中、全选）在图标上完全同形，只有「全选 / 全不选」这组文案
能表达「再点一次会清空」。HDS 的 `HdsNavigationMenuItemOptions` 没有颜色字段（见 `report-topright.md` §1.2），
文字项走 `type: TextStyleMode.NORMAL` 就够，不需要额外样式。

**容量**：HDS 默认 `maxCount = 3`，三项正好放满，不会溢出成 `···`。

### 1.2 三态行为

| 当前选中 | 文案 | 点击效果 |
|---|---|---|
| 0 项 | `全选` | 全选当前 `projects` 列表 |
| 部分（0 < n < 总数） | `全选` | **补满**（不是清空） |
| 全选（n = 总数） | `全不选` | 清空 |

空列表时该项 `isEnabled: false`（点了没意义），`[删除]` 同时 `isEnabled: false` 且角标 `-1`（不画）。

### 1.3 代码路径

- 算法抽成纯函数：`app/entry/src/main/ets/model/selection.ets`
  - `allSelected(allIds, selectedIds): boolean` —— 空列表 `false`（空列表「永远不算全选」，否则空项目页会显示「全不选」）；
    逐个 `indexOf` 判断，与顺序无关；选中的 id 多出列表外的项不影响判定。
  - `toggleAllIds(allIds, selectedIds): string[]` —— 已全选返回 `[]`（清空），否则返回 `allIds.slice()`（补满/全选），
    总返回**新数组**、不改入参（V2 状态要换引用才会重算）。
- UI：`pages/S1Home.ets:325 titleMenu()` 多选分支新增 `selectAll` 项，push 顺序 `selectAll → del → done`：
  - 文案：`label: allSelected(this.projectIds(), homeSel.ids) ? '全不选' : '全选'`（`S1Home.ets:333`）
  - 点击：`homeSel.toggleAll(this.projects)`（`S1Home.ets:337`）→ `HomeSelectState.toggleAll` → `toggleAllIds`
  - `private projectIds()`（`S1Home.ets:388`）每次现算当前列表 id，不缓存（列表会随导入/删除变）。
- **计数与删除可用性自动跟随**：`homeSel.ids` 是 `@ObservedV2` 的 `@Trace` 字段，`build()` 里
  `glassTitleBar(homeSel.active ? \`已选 ${homeSel.ids.length}\` : '潜影', ..., this.titleMenu())` 读的就是它，
  所以 `[全选]` 点下去同一次渲染内：标题「已选 N 项」、`[删除]` 角标数字、`[删除]` 的 `isEnabled`、
  以及全选自身文案一起更新，不需要额外状态。

### 1.4 纯函数单测

`engine-ohos/tests/arkts/selection.test.mjs`（新增，已挂进 `run.sh`：把 `selection.ets` 拷成 `.ts` 交给
`node --experimental-strip-types`），12 例全绿：

```
1. allSelected 三态
  ok   空选 → 非全选        ok   部分选 → 非全选      ok   全选 → 全选
  ok   顺序无关             ok   空列表永远不算全选   ok   含列表外 id 但缺一项 → 非全选
2. toggleAllIds 三态
  ok   无选中 → 全选当前列表  ok   部分选中 → 补满（不是清空）  ok   已全选 → 清空
  ok   选中数超出列表但覆盖全部 → 清空  ok   每次都返回新数组    ok   不改入参
PASS 12/12
```

---

## §2 「握持方式」清理

### 2.1 设置页删掉的东西（`pages/S6Settings.ets`，现 831 行）

| 删除项 | 说明 |
|---|---|
| `@Local fabMode / fabLeft / forcedSide / fabSideOpen` | 三个状态只服务 FAB 与 sheet |
| `handListener` + `aboutToDisappear()` | 只为刷新「当前右手」副标题而订阅 |
| `fabSub() / autoNote() / demoForcedSide() / forcedLabel()` | 副标题与调试长按演示 |
| `chooseFabSide() / @Builder fabSideRow() / @Builder fabSideSheet()` | 三档选择 sheet 全部 |
| 设置行「握持方式」+ 其后的 `Divider` | 主入口 |
| 调试卡里「握持演示（仅调试）」行 + 条件 `Divider` | debug 注入入口 |
| `.bindSheet(this.fabSideOpen, this.fabSideSheet(), ...)` | 唯一挂载点 |
| `SettingsRowSpec.longPress?` + `settingsRow` 里的 `.priorityGesture(LongPressGesture 2000)` | 长按只为「握持方式」行存在；留着就是死通路 |
| `aboutToAppear` 里的 `FAB_SIDE_KEY` 回填块（读 AppStorage → 读 preferences → `onHandSideChange`） | 空转的读写入口 |
| import：`handSide` 整组（`cycleForcedHandSide/detectedHandSide/effectiveHandSide/forcedHandSide/HandSide/isDebugBuild/offHandSideChange/onHandSideChange/refreshHandSide`）、`FAB_SIDE_KEY/loadFabSide/saveFabSide` | 已无引用 |

**静态 dump（代替截图，设备离线）**：设置页现在渲染的设置项只剩

```
pages/S6Settings.ets:476  使用指南
pages/S6Settings.ets:490  编辑界面说明
pages/S6Settings.ets:504  输入色彩空间
pages/S6Settings.ets:707  存储与清理
pages/S6Settings.ets:729  关于
（+ 调试卡内「模拟渲染（仅调试）」）
```

「握持方式」行已不存在；`bindSheet` 只剩 `spaceOpen`（输入色彩空间）一处。

### 2.2 grep 验收

```
$ grep -rn "握持\|fab_side" app/entry/src/main/ets
entryability/EntryAbility.ets     5 处（禁改：仅注释 + 回填/订阅调用）
services/debugService.ets         3 处（禁改：FAB_SIDE_KEY / KEY_FAB_SIDE / loadFabSide 注释）
services/handSide.ets            14 处（仅注释：已标注「保留供后续浮层复用」）
$ grep -rn "握持\|fab_side" app/entry/src/main/ets/pages   →   0 命中
```

三处命中全是**预期**：`handSide` 是保留的工具模块、`debugService` 是它的持久化层、`EntryAbility` 是它的生命周期宿主。
UI 层（`pages/`）已彻底没有这个概念的入口。

### 2.3 `AppStorage('fab_side')` 读写入口

- **设置页**：读（`AppStorage.get(FAB_SIDE_KEY)` + `loadFabSide`）与写（`saveFabSide` + `setOrCreate`）**已全部删除**。
- **`EntryAbility`**：仍在 `onCreate` 里 `AppStorage.setOrCreate<string>(FAB_SIDE_KEY, loadFabSide(context))`。
  本任务禁改 `EntryAbility`，且这一行**无副作用**（写入的值现在没有任何消费方，`handSide.publish()` 写出的
  `fabLeft` 也没有页面监听），因此保留；如后续要彻底清掉，需要同步改 `EntryAbility` + `debugService` 两个禁改文件，建议单独一轮做。

### 2.4 `services/handSide.ets`：保留，不删

文件头部「被谁用」已改为：

> 被谁用：entryability/EntryAbility（冷启动回填 + 前后台订阅/退订）。
> ★ v0.32.2：「握持方式」设置项与三处悬浮控件（首页导入 FAB / 多选删除圆钮 / 市场档位钮）已随顶栏迁移全部移除，
> 本文件**暂时没有 UI 消费方**（`fabLeft` 也没人读了）。保留供后续浮层复用，**不要因为 grep 不到调用就删掉** ——
> 删它要连 `EntryAbility` 的 initHandSide / 前后台订阅和 `module.json5` 的 `DETECT_GESTURE` 一起动。

`refreshHandSide()`（原「设置页改完 fab_side 后调用」）与 `forceHandSide()`（原「靠设置页长按 2s 演示」）两处注释也
同步标注「暂时没有调用方 / 入口已移除，只保留 API」。函数签名与行为未改。

### 2.5 文档

- `doc/05-开发文档/11-真机测试清单.md` §15.33：在「4. 自动握持生效」前插入 v0.32.2 注 ——
  「第 4–7 条涉及的自动握持 / 导入 FAB / 多选垃圾桶 / 市场圆钮**已随 FAB 迁移移除界面入口**……这四条只作历史记录保留，
  不再执行；底层订阅与 `DETECT_GESTURE` 权限仍在，等后续浮层复用时再验」。
- `doc/05-开发文档/45-FR实现对照表.md:221` FR-77：结论由 ✅ 改为 🟡 并补「**v0.32.2：界面入口已随 FAB 迁移移除**
  （设置页无「握持方式」行、三处悬浮控件已改顶栏），`handSide` 订阅与 `DETECT_GESTURE` 保留供后续浮层复用」。

---

## §3 `DETECT_GESTURE` 权限结论：**保留**

`app/entry/src/main/module.json5` **未改**。判定依据（先查引用再决定）：

1. `services/handSide.ets:startHoldingWatch()` 仍然 `motion.on('holdingHandChanged', ...)`，这是需要
   `ohos.permission.DETECT_GESTURE` 的那个能力，函数本身保留（§2.4）。
2. 它的唯一调用方是 `entryability/EntryAbility.ets` —— `onWindowStageCreate` 与 `onForeground` 调 `startHoldingWatch()`，
   `onBackground` 调 `stopHoldingWatch()`；`EntryAbility` 在本任务禁改清单里。
3. 因此删权限会让 `motion.on` 变成无权限订阅（本轮无法上机复验，风险不可接受）。

结论：权限**保留**，`module.json5` 零改动。等后续真要做「浮层复用握持」时一并评估；若要删，必须同时去掉
`EntryAbility` 的订阅与 `handSide` 的 `motion.on`，三者是一次性改动。

---

## §4 门禁

| 项 | 命令 | 结果 |
|---|---|---|
| HAP 构建 | `bash engine-ohos/scripts/build-hap.sh --app` | ✅ `BUILD SUCCESSFUL`；`verify-app success`；`dist/LATENT-v0.33.0-arm64-sign.hap` 27,027,784 B，sha256 `f1d56885…`；HAP 内 `.spv` 44（期望 44）；`libs/arm64-v8a/liblatent.so` 1,392,728 B |
| ArkTS 单测 | `bash engine-ohos/tests/arkts/run.sh` | ✅ 全绿（含新增 `selection.test.mjs` 12/12；`printui` 21 passed） |
| 不可见字符 | `python engine-ohos/scripts/check-invisibles.py .` | ✅ 没有不可见字符（exit 0） |
| FR 表 | `python engine-ohos/scripts/check-fr-table.py` | ✅ 检查 88 个引用，问题 0 个（FR-77 行改动后仍通过） |

`CompileArkTS` 阶段只有既有 `getContext` deprecated 类警告（`S8Storage.ets` 等，非本次改动引入），无 error。

---

## §5 未验证（设备离线）

1. **没有截图 / dumpLayout**：`hdc list targets` 为空，设置页「无握持行」与首页「三项菜单」都只有代码级证据，
   真机外观（尤其 HDS 顶栏三项在窄屏下的宽度分配）未看。
2. **顶栏三项宽度**：`[全选] [删除] [完成]` 在 373vp（1260px@3.375）与 320vp 窄屏上是否挤压标题，未量。
   若真机出现标题被压，退路是把「全选」换成 `sys.symbol.checkmark_circle` + 靠 `isEnabled` 表达态（会丢「全不选」文案），
   或把 `全选` 移进 `[完成]` 左侧仅图标。
3. **`isEnabled: false` 在文字型菜单项上的视觉**：HDS 对 `type: NORMAL` 的 disabled 态渲染（灰化程度）没上机看过；
   空列表时只是点了不响应，不会崩。
4. **`toggleAll` 与卡片勾选动画的配合**：一次性把 `ids` 换成新数组时，列表项 `Checkbox` 的选中动画是否同时触发，
   未上机。
5. **`maxCount` 真的是 3**：按 SDK d.ts 默认值判断（`report-topright.md` §1.2 同源），若真机 HDS 版本把默认值改成 2，
   第三项会被折叠进溢出菜单 —— 需上机确认一次。
6. **`handSide` 保留后的省电影响**：`onBackground` 会退订，理论上无后台耗电；未用真机测后台电流。

---

## 摘要（10 行）

1. 多选态补回全选，位置选在**顶栏第三项** `[全选] [删除] [完成]`：底部确认条在 v0.32.1 已被拆除，再造一条底部悬浮条等于把刚拆掉的悬浮层装回去；`[删除][完成]` 相对顺序与位置未动。
2. 用文字胶囊而非图标，因为三态里「部分选中 / 全选」图标同形，只有「全选 ↔ 全不选」文案能表达「再点一次清空」。
3. 三档行为：0 选中 → 全选；部分选中 → 补满；已全选 → 清空。空列表时该项与 `[删除]` 一起 `isEnabled:false`。
4. 算法抽成 `model/selection.ets` 的 `allSelected` / `toggleAllIds`（纯函数、总返回新数组、不改入参），新增 12 例单测并挂进 `run.sh`，全绿。
5. 计数角标与删除可用性靠 `@Trace homeSel.ids` 自动跟随：`glassTitleBar(... \`已选 N 项\`, this.titleMenu())` 同一次渲染内一起更新。
6. 设置页删除「握持方式」行、三档 sheet、调试长按通路、`handListener`、`FAB_SIDE_KEY` 回填块与整组 `handSide` import；设置项只剩 使用指南 / 编辑界面说明 / 输入色彩空间 / 存储与清理 / 关于（+ 调试「模拟渲染」）。
7. `grep -rn "握持\|fab_side" app/entry/src/main/ets` 只剩 `handSide.ets`（注释）、`debugService.ets`（持久化层）、`EntryAbility.ets`（生命周期宿主），`pages/` 下 0 命中。
8. `services/handSide.ets` **保留不删**，头部注明「已无 UI 消费方，保留供后续浮层复用，不要 grep 不到就删」；`refreshHandSide` / `forceHandSide` 注释同步。
9. `DETECT_GESTURE` **保留**：`startHoldingWatch` 仍被禁改的 `EntryAbility` 在前后台调用，`module.json5` 零改动。
10. 门禁全过：构建成功（27,027,784 B / sha256 `f1d56885`）、ArkTS 全绿、`check-invisibles` 无误、FR 表 88 引用 0 问题；未验证项见 §5（无真机截图/dump、顶栏三项宽度、HDS disabled 视觉）。
