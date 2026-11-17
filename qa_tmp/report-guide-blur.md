# 说明页标题条「真磨砂」结构改造（EditorGuidePage）

分支：LATENT / 潜影 · 磨砂结构子代理。真机离线，本轮交付 = 结构改造 + 编译 + 判定法。
改动文件：**只有** `app/entry/src/main/ets/pages/EditorGuidePage.ets`（608 → 643 行，+35 / −26 注释）。
未改：其它 `pages/*`、`components/*`、`app.json5`、`module.json5`、`model/editorGuide.ets`；版本号仍是 `0.33.0`。
未回退：chips 黑底修复（`chipBar()` 仍 `Color.Transparent` + `chipScrim()` 渐变）、`EdgeFadeBottom()`、
`glassBarInset()` 103/64 分支、57 条计数（`guideEntryCount()` 仍在副标题里）。

---

## §1 SDK 依据：HDS 出磨砂要**哪个**信号

### 1.1 结论（三句话）

1. HDS 出磨砂需要**「内容在标题条下滚动」的位移信号**。这个信号有**两条**来路，**两者皆可**：
   - **自动路径**：`HdsNavigation` 的**直系子节点就是竖向滚动容器**（`Scroll` / `List`）；
   - **显式路径**：`.bindToScrollable(Array<Scroller>)` 把滚动器交给条子（嵌套/横向容器场景唯一解）。
2. 本页直系子节点是**横向** `Swiper` → 自动路径失效；真正的竖向滚动在 `Swiper` 里的第 2 层 `List`。
   → 必须走**显式路径**。
3. `enableScrollEffect` / `scrollEffectType` 只决定「糊成什么样」（静止档 vs 滚动档、用哪种模糊），
   **不负责触发**。所以不是加个 `enableScrollEffect` 就行。

### 1.2 grep 命中（原文照抄）

```
$ grep -rn "bindToScrollable\|enableScrollEffect\|scrollEffectOpts\|onScrollFrameBegin" \
    "D:/Software/DevEco Studio/sdk/default/openharmony/ets/" | head -40
```
openharmony SDK 里**只有** `NavDestination` 有 `bindToScrollable`（同名不同组件，**不是**本页用的东西）：

```
D:/Software/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/declarations/nav_destination.d.ts:1213:
    bindToScrollable(scrollers: Array<Scroller>): NavDestinationAttribute;
D:/Software/DevEco Studio/sdk/default/openharmony/ets/component/nav_destination.d.ts:1213:
    bindToScrollable(scrollers: Array<Scroller>): NavDestinationAttribute;
（其余命中全是 onScrollFrameBegin：grid/list/scroll/water_flow —— 与本问题无关，只是同名检索路过）
```

HDS 真正的声明在 **HMS 侧**（`@kit.UIDesignKit` → `@hms.hds.hdsBaseComponent`）：

```
$ grep -n "bindToScrollable\|bindToNested" \
    "D:/Software/DevEco Studio/sdk/default/hms/ets/api/@hms.hds.hdsBaseComponent.d.ets"
2383:    bindToScrollable(scrollers: Array<Scroller>): HdsNavigationAttribute;
2393:    bindToNestedScrollable(scrollers: Array<NestedScrollInfo>): HdsNavigationAttribute;
2715:    bindToScrollable(scrollers: Array<Scroller>): HdsNavDestinationAttribute;
2725:    bindToNestedScrollable(scrollers: Array<NestedScrollInfo>): HdsNavDestinationAttribute;
```

### 1.3 签名原文（含 since / 参数说明）

```ts
// @hms.hds.hdsBaseComponent.d.ets:2375-2383
    /**
     * Bind HdsNavigation to scrollable container components.
     *
     * @param { Array<Scroller> } scrollers - The controllers of the scrollable container components.
     * @returns { HdsNavigationAttribute }
     * @syscap SystemCapability.UIDesign.HDSComponent.Core
     * @stagemodelonly
     * @since 6.0.0(20)
     */
    bindToScrollable(scrollers: Array<Scroller>): HdsNavigationAttribute;
```

`Array<Scroller>` 是**复数** —— 官方就是为「一页里有多个滚动容器」准备的（页签/轮播各一页各一个），
本页 6 个 `List` 正好落在它的语义里。

配套的滚动效果声明（**触发之外的**那一半）：

```ts
// :1319-1339
export declare interface ScrollEffectOptions {
    enableScrollEffect?: boolean;        // @default true  @since 5.1.0(18)
    scrollEffectType?: ScrollEffectType; // @default ScrollEffectType.COMMON_BLUR  @since 5.1.0(18)
    ...
}
// :730-763
export declare enum ScrollEffectType {
    COMMON_BLUR = 0,            // @since 5.1.0(18)
    GRADUAL_BLUR = 1,           // @since 6.0.0(20)
    GRADIENT_BLUR = 2,          // @since 6.0.0(20)
    IMMERSIVE_GRADIENT_BLUR = 3 // @since 6.1.0(23)
}
```

工程 `app/build-profile.json5:22-23`：`targetSdkVersion 6.1.1(24)` / `compatibleSdkVersion 6.1.0(23)`
→ `bindToScrollable`（20）与 `IMMERSIVE_GRADIENT_BLUR`（23）**都在**可用范围内；
`GlassTopBar.ets:174-176` 早已是 `IMMERSIVE_GRADIENT_BLUR`，缺的只是「谁把滚动量报给条子」。

### 1.4 仓内实证（不是推断）

| 页面 | 结构 | 是否绑定 | 真机条带（y132–317 灰度） | 结论 |
|---|---|---|---|---|
| `S7Market` | 直系子节点 `List`，但显式绑 `marketScroller` | 绑（`S7Market.ets:1426`） | mean 34.10 / std 47.58（`qa_tmp/report-v0304.md:27`） | 糊了 |
| `S6Settings` | 直系子节点**是**竖向 `Scroll` | 未绑 | mean 33.89 / std 44.46 | 糊了（自动路径） |
| `EditorGuidePage`（改前） | 直系子节点 `Swiper`（横向），内层 `List` 未绑 | 未绑 | 条内能看到「字形残影」= 全透明 | 没糊 |
| `GlintPlayer` 参考实现 | `HdsNavigation` + `body` + `.bindToScrollable([scroller])` | 绑（`HdsChrome.ets:176`） | 用户侧已验证「滚动时那道液态玻璃」 | 糊了 |

`HdsChrome.ets:120-124` 的原话把两条路径讲得很清楚：
「★ 不接 `bindToScrollable`：那样要调用方把 Scroller 递进来……条子本身（材质 + 磨砂背景）
**不依赖它**，只是少了『滚动时那道渐变』」—— 即**静止态材质**靠 `systemMaterialEffect`
（本页已有），**滚动磨砂这一档**靠绑定。本页要的就是那一档。

---

## §2 方案选择：A（保留左右滑动），不采用 B

| | 方案 A：`bindToScrollable(<竖向 Scroller>)` | 方案 B：`List + ListItemGroup + sticky` |
|---|---|---|
| 依据 | 官方 API 存在且签名匹配（§1.3），仓内有 2 处跑通先例 | 无 API 依赖，但改动大 |
| 左右滑动手势 | **保留**（`Swiper` 原样） | 丢失（只能点 chip + `scrollToIndex`） |
| 代码面 | +1 个字段 / +1 个 helper / 2 行属性 | 重写 `groupPage()` + 删 `Swiper` + 改 chip 同步 |
| 风险 | 6 个 `Scroller` 绑定后不可见页是否误触发（未验证，见 §6） | 分组页不再「一页一屏」，57 条与 sticky 表头层级全要重算 |

选 **A**：任务书要求「优先 A」，且 A 的 SDK 语义（`Array<Scroller>` 复数）正好覆盖本页形态。
**B 不使用**，但保留为 §6 的兜底：若真机 A 仍不糊，下一个动作就是 B（那时 Swiper 手势的取舍要写进
「左右滑动换分组」的交互说明里）。

### 2.1 为什么是「6 个 Scroller 整份传入」，而不是「1 个 Scroller 给 6 个 List」/「当前组的那一个」

- **1 个给 6 个**：`Scroller` 与滚动容器是一对一，多个 `List` 抢同一个属于未定义行为（文档无共享用法）。
- **只传当前组 `[this.groupScrollers[this.groupIndex]]`**：需要在切组时重设属性，
  而 `bindToScrollable` 的**重绑行为官方没写**（未验证 = 不引入未知量）。
- **整份传入**：不可见页的 `List` 不会滚动，也就不会误触发渐变；`Array<Scroller>` 的语义
  （「the controllers of the scrollable container components」）天然覆盖。

---

## §3 改动（前后各 ≤10 行）

### 3.1 改前（横向 Swiper 直系 + 内层 List 无 Scroller）

```ts
    // build() :557-566
    HdsNavigation() {
      Swiper() {
        ForEach(EDITOR_GUIDE, (group: GuideGroup, index: number) => {
          this.groupPage(group, index)
        }, (group: GuideGroup) => group.title)
      }
      ...
    }
    // groupPage() :495
    List({ space: SPACE.s }) {        // ← 没有 Scroller，HDS 永远收不到竖向位移
```
（`build()` 里没有 `.bindToScrollable(...)`：`grep -n "bindToScrollable" pages/EditorGuidePage.ets` 改前 0 命中。）

### 3.2 改后

```ts
// :99-109 模块级 helper（首次 build 前就齐全；Scroller 一对一，不能共享）
function newGroupScrollers(count: number): Scroller[] {
  const out: Scroller[] = [];
  for (let i = 0; i < count; i++) { out.push(new Scroller()); }
  return out;
}
// :125 字段：下标 = EDITOR_GUIDE 下标
private groupScrollers: Scroller[] = newGroupScrollers(EDITOR_GUIDE.length);
// :523 每组 List 认领自己的 Scroller
List({ space: SPACE.s, scroller: this.groupScrollers[index] }) {
// :619 一句把条子的信号补齐
.bindToScrollable(this.groupScrollers)
```

结构层面**没有动**：`HdsNavigation` 的直系子节点仍 `Swiper`（左右滑动保留）、chip 行与
`chipScrim()` / `EdgeFadeBottom()` 仍是 `HdsNavigation` 的兄弟层、让位 spacer 仍在
`groupIntro()` 内部（`:465` `Row().height(glassBarInset() + CHIP_BAR_H + SPACE.s)`）。

### 3.3 注释替换（可证伪 → 可判定）

`build()` 顶部原来那 27 行「按当前代码不触发」的论证，换成了**证据 + 两条判定**（`:563-580`）：
SDK 签名与 since、`nav_destination.d.ts:1213` 的同名陷阱、`S7Market.ets:1426` 同构对照，
以及真机判定（dumpLayout 的 `[0,132][1260,317]` + 卡片顶边 `y < 317`；截图条带内能否读清文字）。

---

## §4 验收

| 项 | 命令 | 结果 |
|---|---|---|
| 编译 | `bash engine-ohos/scripts/build-hap.sh --app` | **BUILD SUCCESSFUL in 10 s 276 ms**；`verify-app success`；`HAP 内 .spv: 44（期望 44）` |
| 产物 | — | `dist/LATENT-v0.33.0-arm64-sign.hap` 27 165 035 B / sha256 `bc86a60d` |
| `modules.abc` 回读 | `python -c` 统计字节串 | `bindToScrollable` ×1、`groupScrollers` ×1（新代码确实进了包，`modules.abc` 1 709 160 B @11:13） |
| ArkTS 单测 | `bash engine-ohos/tests/arkts/run.sh` | **PASS 29/29** |
| 不可见字符 | `python engine-ohos/scripts/check-invisibles.py .` | `没有不可见字符` |
| FR 表 | `python engine-ohos/scripts/check-fr-table.py` | `检查 95 个引用，问题 0 个` |
| 只改一个文件 | — | 是（本轮写入仅 `pages/EditorGuidePage.ets` + 本报告） |

> 注：任务书里的 `tests/arkts/run.sh` 实际在 `engine-ohos/tests/arkts/run.sh`；
> `check-invisibles.py` 需要显式传 repo-root（不传会打印用法并退出）。

---

## §5 真机上「一句话」判定磨砂成功

> **滚动中 `hdc shell uitest dumpLayout -p /data/local/tmp/g.json` 读到 `HdsTitleBar` 为
> `[0,132][1260,317]` 且首张卡片顶边 `y < 317`，同时截屏的条带 y=132–317 里卡片文字与圆角直边被糊掉
> （只剩连续色块，对照 std≈47）→ 磨砂成功；条带里还能读清字 = 仍透明（未触发）。**

拆开就是两条独立判定（缺一条会误判）：

1. **几何前提**（内容有没有穿到条下）
   `y < 317` → 有内容穿到条下，问题只在磨砂；`y ≥ 317` → 让位算错（查 `glassBarInset()` 的 103/64），
   **与磨砂无关**，别照着磨砂调。
2. **磨砂结果**（那一档有没有上）
   条带内能读清一行字 / 看得见卡片圆角那条直边 = 未触发；只剩连续色块、直边被糊掉 = 已触发。
   量化参照：`qa_tmp/v304_band.py` 同口径下，市场页 `mean 34.10 / std 47.58`（糊了）、
   `S6Settings` `33.89 / 44.46`（糊了）；纯透明态会接近卡片文字的锐利边缘（std 更高、min/max 拉到 0/255）。

---

## §6 未验证（离线，必须留给真机）

1. **6 个 `Scroller` 整份绑定是否被 HDS 全部接受**：`Array<Scroller>` 语义上支持多容器，
   但「一次绑 6 个、其中 5 个不在可视区」这个具体组合，官方文档没有用例；真机若不糊，
   第一个要试的是**只传当前组** `[this.groupScrollers[this.groupIndex]]`（改 1 行）。
2. **`Swiper` 横向手势与内层 `List` 竖向滚动的竞争**：本轮没动手势配置（既没设 `Swiper.nestedScroll`
   也没给 `List` 设），真机要确认「斜着划」时不会两页一起动。
3. **`scroller` 与 `Swiper` 懒构建**：`Swiper` 只建当前页 ± 缓存页，首次 build 时其余 5 个 `List`
   尚未创建 —— `bindToScrollable` 提前拿到未挂载的 `Scroller` 是否报错/丢监听，未知。
   兜底：把 `groupPage()` 的 `List` 改成始终挂载（或改用方案 B）。
4. **`IMMERSIVE_GRADIENT_BLUR` 的版本降级**：该枚举 `@since 6.1.0(23)`，本机 compatible 是 23，
   但**6.0 设备**上会拿不到这一档（应退成 `GRADIENT_BLUR`）—— 未测。
5. **观感本身**：条带磨砂的浓度、`chipScrim()` 三档（0.94 / 0.58 / 0）叠在磨砂上的最终亮度，
   都要真机截图定；本轮只保证「信号送得到条子」。
6. **方案 B 未做**：若 §5 判定为「仍透明」，下一轮按 `qa_tmp/report-guide-layout.md` §5.2 改
   `List + ListItemGroup + sticky(StickyStyle.Header)`，并需在交互说明里写清「左右滑动换分组消失、
   改为点 chip」的取舍。

---

## 摘要（最后 10 行）

1. SDK 正解= `HdsNavigation.bindToScrollable(scrollers: Array<Scroller>)`（`@hms.hds.hdsBaseComponent.d.ets:2383`，`@since 6.0.0(20)`）。
2. 触发与效果是两件事：绑定负责「有人报滚动量」，`scrollEffectOpts` 只决定糊成什么样。
3. 自动路径（直系子节点是竖向 `Scroll`）对横向 `Swiper` 无效 → 本页必须显式绑定。
4. 选方案 A：`Swiper` 原样保留，左右滑动不丢；方案 B（sticky 表头）只作兜底。
5. 改动 3 处：`newGroupScrollers()` helper、`private groupScrollers`、`List` 收 scroller + `.bindToScrollable(this.groupScrollers)`。
6. 6 个 Scroller 整份传入（`Array<Scroller>` 本就是复数语义），避免重绑未知量与 scroller 共享。
7. 结构零改动：chip 行/`chipScrim()`/`EdgeFadeBottom()`/让位 spacer/57 条计数全部原样。
8. 编译通过（10 s 276 ms）+ `modules.abc` 回读含 `bindToScrollable`；arkts 29/29、invisibles、FR 表全绿。
9. 判定一句话：dumpLayout 条 `[0,132][1260,317]` 且卡片顶边 `y<317` + 条带内读不清字 = 磨砂成功。
10. 未验证：6 个 Scroller 同时绑定、Swiper 手势竞争、懒构建时序、6.0 设备降级、实际观感。
