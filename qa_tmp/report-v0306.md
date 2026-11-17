# v0.30.6 真机验证报告（应用层）

- 设备：`2NP0224A10015764`（1260×2844 px，密度 3.375 px/vp）
- 产物：`engine-ohos/dist/LATENT-v0.30.6-arm64-sign.hap`（`versionCode 3006` / `versionName "0.30.6"`，`app/AppScope/app.json5`）
- 安装：`hdc -t 2NP0224A10015764 install -r ...`（每次改动后重新 install -r，均 `AppMod finish`）
- 取证工具：`qa_tmp/v306.sh`（dump/snap/shot/tap/swipe/launch）、`qa_tmp/region.py`（量区域 bounds）、`qa_tmp/findnode.py`（按文本/类型查节点，CJK 用 `\uXXXX` 传参）
- 未触碰：`pages/S2Editor.ets`、`components/ParamHelpSheet.ets`、`doc/`、`design/`、`engine-ohos/upstream/`

---

## §1 市场：悬浮胶囊 + 配置进标题栏（用户 m13711 + m13714）

### 改动
- `pages/S7Market.ets`
  - 四段竖列 → **三段悬浮胶囊**（胶片/相纸/边框），`Stack` 内 `.position({x:0,y:0})` 叠在列表之上，**不占布局高度**；
    `backgroundBlurStyle(this.glassBlur())` + `glassColor()` 半透明底 + 1px `DARK.lineSubtle` 描边 + 14vp 投影。
  - `SEG_W=62 / SEG_H=28 / SEG_GAP=6 / SEG_PAD=6 / CAPSULE_RADIUS=24 / CAPSULE_GAP=10`（圆角 24 而非 36：36 的大圆弧会切进首尾段框，真机首版实测）。
  - 「配置」从竖列移出 → 标题栏右侧圆形图标按钮（HDS `menu` 槽）：`slider_horizontal_2`（白）↔ 配置态 `checkmark`（琥珀 `DARK.accent`）。
    选 `slider_horizontal_2` 是因为真机 symbol 表里**没有** `slider_horizontal_3`（`gearshape` 存在，但与「设置」页签撞义）。
  - 列表首项让位由 `headBlock` 的 spacer 承担（spacer 高 `glassBarInset()`），胶囊带高 `CAPSULE_H + CAPSULE_GAP`，spacer 随列表滚走 → 胶囊视觉上始终悬浮。
  - 胶囊层 `hitTestBehavior(HitTestMode.Transparent)`：满宽带子的空白区把手势透给列表，否则会按住列表滚动。
- 胶囊内段选中改由 `segActive(k)` 在 builder 内部读状态：`@Builder` 的**值参数**不随状态刷新，首版进配置态后「胶片」一直亮着琥珀。

### 证据（dumpLayout，px）

| 节点 | bounds | 换算 |
| --- | --- | --- |
| 胶囊容器 `Column` | `[956,344][1206,714]` | 250×370 = **74.1×109.6 vp** |
| 段「胶片」 | `[976,367][1186,462]` | 210×95 = 62.2×28.1 vp |
| 段「相纸」 | `[976,482][1186,577]` | 同尺寸 |
| 段「边框」 | `[976,597][1186,692]` | 同尺寸 |
| 首项（`彩色负片` ListItem）顶边 | `y = 742` | 距胶囊底 742−714 = **28 px = 8.3 vp** |
| 配置按钮 HdsMenuNode | `[1071,132][1206,317]` | 圆钮 `Button [1071,155][1206,290]` = 135×135 px = **40 vp** |

**滚动后胶囊 y 不变**（两次 dump，列表内容已滚走）：

```
滚动前(m5)：胶片 [976,367][1186,462]   相纸 [976,482][1186,577]   边框 [976,597][1186,692]
滚动后(m6)：胶片 [976,367][1186,462]   相纸 [976,482][1186,577]   边框 [976,597][1186,692]
```
（同时可用列表侧证明确实滚了：滚动前 `彩色负片 / 10 支` 在 `y=767`，滚动后该位置已是 `Kodak Portra 800` 的正文。）

截图：
- `qa_tmp/v306-m5.jpeg`（首屏：胶囊浮在列表上，首项在其下 8.3vp）
- `qa_tmp/v306-m6.jpeg`（滚动后：胶囊仍在原处）
- `qa_tmp/v306-k1.jpeg`（配置态：拖拽手柄 + 行号 + 勾选框；标题副标题变「排序与显隐」；提示行 `[0,671][1260,715] 拖动手柄调整顺序 · 勾选框决定是否出现在编辑器`）
- `qa_tmp/v306-btn-2up.png`（按钮两态对比：白滑杆 / 琥珀 ✓）

---

## §2 首页：导入 FAB 上移 + 左右手握持（用户 m13727）

### 改动
- `pages/S1Home.ets`：`const FAB_LIFT = 56;`，两个悬浮圆钮外层 `Row` 的 `margin({bottom: TAB_BAR_RESERVE + FAB_LIFT})`；
  垃圾桶**删掉**原来自己多抬的 `bottom: 28`，改为与导入 FAB **同一坑位**（`fabMargin()`），两者坐标完全一致。
- `@Local fabLeft` + `fabMargin()` / `fabAlign()`：左手时 `margin({left: SPACE.pageH})`、`justifyContent(FlexAlign.Start)`，图标与位置一起镜像（只动这两个圆）。
- `@Monitor('reloadToken')` 里补 `refreshFabSide()`：首页是常驻 Tab，`aboutToAppear` 不会因为切页再跑，这是唯一的回访唤醒路径（`MainPage` 切回首页 / `onPageShow` 都会 `homeToken += 1`）。
- `services/debugService.ets`：`export const FAB_SIDE_KEY = 'fabSide'`、`const KEY_FAB_SIDE = 'fab_side'`、`loadFabSide()` / `saveFabSide()`（preferences `latent_debug`，默认 `right`）。
- `entryability/EntryAbility.ets`：`onCreate` 里 `AppStorage.setOrCreate<string>(FAB_SIDE_KEY, loadFabSide(this.context))`（与 `IMMERSIVE_KEY` 同一回填套路）。
- `pages/S6Settings.ets`：`@Local fabLeft / fabSideOpen`、`chooseFabSide()`、`@Builder fabSideSheet()`、`bindSheet(SheetSize.FIT_CONTENT)`；
  「指南与显示偏好」区新增一行「握持方式」（副标题 + 右侧值 `右手 / 左手`），位置在「编辑界面说明」与「输入色彩空间」之间。

### 证据：FAB 与胶囊的间距（右手，dumpLayout）

| 节点 | bounds | 换算 |
| --- | --- | --- |
| 导入 FAB（`Stack` 56vp） | `[1017,2169][1206,2358]` | 189×189 px = 56 vp，右边缘 1206 = 1260−54（`SPACE.pageH`=16vp） |
| 底部胶囊（`TabBar`）顶边 | `y = 2506` | — |
| 间距 | 2506 − 2358 = **148 px** | **43.9 vp ≥ 40vp** ✅ |
| 多选态垃圾桶 | `[1017,2169][1206,2358]` | 与导入 FAB **同一坐标** ✅ |

### 证据：左右手（同一构建，重启前后）

| 状态 | FAB bounds | 说明 |
| --- | --- | --- |
| 右手（`v306-q4.jpeg`，重启后） | `[1017,2169][1206,2358]` | 右边缘贴 `pageH` |
| 左手（`v306-q6.jpeg`，重启后） | `[54,2169][243,2358]` | 左边缘 54 = `pageH`，y 不变 → 只改水平侧 |
| 左手（`v306-q5.jpeg`，设置后立即回首页） | `[54,2169][243,2358]` | 热切换生效（`@Monitor` 路径） |

握持方式设置行 / 选择器：
- 行：`握持方式 [108,1492][311,1551]`，右侧值 `右手/左手 [1011,1518][1113,1577]`（`v306-fin2.jpeg`）
- sheet：`右手 [94,2499][196,2558]`、`左手 [94,2661][196,2720]`、说明「左手模式把导入与删除按钮移到左下」（`v306-g1.jpeg`、`v306-g1-sheet.png`）

**重启保持**（`aa force-stop` + `aa start` 冷启动）：
- 设 `左手` → 冷启动后 FAB `x=54`、设置行仍显示「左手」（`v306-q6.jpeg`）
- 设 `右手` → 冷启动后 FAB `x=1017`、设置行仍显示「右手」（`v306-q4.jpeg`）
- 临时插桩构建（仅取证用，已移除）的 hilog 佐证 preferences 往返：
  `LatentFab: save fab_side=right ok` → 冷启动 `LatentFab: load fab_side=right`；`load fab_side=left` 同理。

截图：`qa_tmp/v306-hands.png`（上=右手、下=左手，同一位置裁切）、`qa_tmp/v306-q3.jpeg`（热切换右手）、`qa_tmp/v306-fin1.jpeg`（最终态还原右手）

---

## §3 关于页清理（用户 m13637）

### 改动（`pages/AboutDetailPage.ets`）
- 删除「官网」「源码仓库」两行及其 `Divider`；原「链接与来源」卡改名「文档」，只留「文档与许可 → AboutPage」。
- 「应用」卡只留：版本 `v0.30.6`、渲染 `Vulkan 1.0 compute · 单帧一引擎`、胶片 `25 支 · 相纸 9 张`。
- 构建号 / 包名 / 内部位深 / 液态玻璃（材质）**移到「高级与诊断」卡顶部**（诊断页没有承载这些字段的位置，故按「放诊断区」处理，不新增页面）。
- 标题栏副标题改为 `v0.30.6`（不再带构建号）。
- 保留：字标、版本号、GPL-3.0-or-later 与 CC BY-SA 4.0 致谢（法律要求）、Upstream 署名、开源组件（字体）列表。

### 证据
截图 `qa_tmp/v306-fin4.jpeg`（应用卡 3 行；无任何 URL / 链文本；许可与致谢完整；「高级与诊断」里 构建号 3006 / 包名 / 内部位深 8bit · RGBA8）。

```
$ grep -n "http" app/entry/src/main/ets/pages/AboutDetailPage.ets
EXIT=1        # 0 命中
```

dumpLayout 侧证（`-p` 前缀省略）：
```
应用卡: 版本 [108,783] v0.30.6 [1009,783]   渲染 / 胶片 …
文档卡: 文档与许可 [108,1343]
许可与致谢 [108,1580] … GPL-3.0-or-later … CC BY-SA 4.0 … © Andrea Volpato
高级与诊断 [108,2470]：构建号 3006 [1051,2570] · 包名 com.latentfilm.app [781,2678]
```

---

## §4 门禁

| 门禁 | 结果 |
| --- | --- |
| `engine-ohos/tests/arkts/run.sh`（仓库根下无 `tests/`，实际路径在 engine-ohos） | `8 passed` |
| `engine-ohos/scripts/check-invisibles.py .` | 无不可见字符 |
| `engine-ohos/scripts/check-fr-table.py` | `检查 86 个引用，问题 0 个` |
| `engine-ohos/scripts/check-market-data.py` | `films 27/27 · papers 7/7 · frames 10/10` → `RESULT: PASS` |
| 构建 | `hvigor BUILD SUCCESSFUL`（ArkTS 编译 + 签名 + `HAP 内 .spv 44/44`） |

构建注意（踩过）：`build-hap.sh --app` 不能在 `MSYS_NO_PATHCONV=1` / `MSYS2_ARG_CONV_EXCL="*"` 下运行 —— 脚本把 `mktemp -d` 的 `/tmp/...` 交给 Windows JDK，`hap-sign-tool` 会报 `signedFile is invalid`。只有 hdc 需要这两个变量。

---

## §5 未验证 / 剩余风险

1. 左手模式下**多选删除圆钮**只做了代码同坑位保证（`fabMargin()` 共用），真机只截图了导入 FAB；多选态左手未单独截图。
2. 胶囊「滚动不动」用一次慢速 swipe 验证；快速 fling / 惯性滚动未单独取证（结构上是 `Stack` 叠层，不随 List 滚动，风险低）。
3. 胶囊层 `hitTestBehavior(Transparent)` 的点击穿透只验证了滚动与首项点击，未测胶囊正下方区域的长按（该区域本身被胶囊遮挡，属预期）。
4. 平板 / 折叠屏 / 横屏未测（仅 1260×2844 竖屏）。
5. 只测深色：App 没有浅色主题，未涉及。
6. 关于页「文档与许可」二级页（AboutPage）未回归——本次只删了入口行，未改该页。
7. 编辑器相关（`S2Editor.ets` / `ParamHelpSheet.ets`）未回归：并行子代理正在改，本次未触碰也未验证。
8. preferences 仅通过「重启后行为」间接确认（无 root，读不到 `/data/app/el2/100/base/com.latentfilm.app/...`），未做字节级校验。

---

## 摘要（15 行）

1. 版本：`versionCode 3006` / `versionName "0.30.6"`（仅改 `app/AppScope/app.json5`）。
2. 市场四段竖列改三段**悬浮胶囊**（`position` 叠在 List 上，不占布局高度）。
3. 胶囊 bounds `[956,344][1206,714]` = 74.1×109.6 vp，带毛玻璃 + 1px 描边 + 投影。
4. 首项顶边 `y=742`，距胶囊底 28 px = **8.3 vp**，spacer 随列表滚走。
5. 滚动前后胶囊三段 bounds 完全一致（`m5`/`m6`）→ 滚动时固定不动 ✅。
6. 「配置」从竖列移入标题栏圆形按钮（40vp，`slider_horizontal_2` ↔ 配置态琥珀 `checkmark`）。
7. 修复 `@Builder` 值参数不刷新导致的选中态卡死（改 `segActive()` 内部读状态）。
8. 首页 FAB 抬高：`FAB_LIFT = 56`，FAB 底 2358 vs 胶囊顶 2506 → **43.9 vp ≥ 40vp** ✅。
9. 多选垃圾桶与导入 FAB 共用同一坑位，bounds 完全相同 `[1017,2169][1206,2358]`。
10. 新增设置项「握持方式」（指南与显示偏好区），`bindSheet` 二选一，文案含「左手模式把导入与删除按钮移到左下」。
11. 键名 `fab_side`（preferences `latent_debug`）+ `EntryAbility.onCreate` 回填，冷启动保持已验证（左 54 / 右 1017）。
12. 左手只镜像两个悬浮圆钮（`margin.left = SPACE.pageH` + 左对齐），y 不变、其余布局未动。
13. 关于页删除官网与源码链接；构建号/包名/位深/材质移入「高级与诊断」；许可证与致谢保留。
14. 门禁：arkts `8 passed`、invisibles 干净、FR 表 86 引用 0 问题、市场数据 PASS。
15. 遗留：左手多选垃圾桶、fling 滚动、折叠屏、AboutPage 二级页、编辑器回归未验证（见 §5）。
