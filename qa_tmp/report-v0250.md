# v0.25.0 实现报告 —— 页面转场动画 + 隐私协议换官方

> 实现子代理 · 2026-11-05 · 根 `D:/12423/Documents/project/SpektraLab-oh`
> 输入：`qa_tmp/report-transition-privacy.md`（只读调研）。本文件**边做边追加**，最后补构建/验收结果。
> 纪律：不改 `engine-ohos/`、不改 `doc/`、不改 `design/`；真机项一律标「未验证」。

## 0. 计划

- A1 `theme/tokens.ets` 加底栏切换时长令牌；`pages/MainPage.ets` 的 `HdsTabs` 加 `.animationDuration(...)`。
- A2 新增 `components/motion.ets`（`pageEnter()/pageExit()` 返回 `PageTransitionOptions` + 位移常量），6 个 `@Entry` 页各加一个 `pageTransition()`。
- B1 新增 `services/privacyService.ets`：`PRIVACY_URL` 占位 + `requestAppPrivacyConsent` 试点 + `getAppPrivacyResult` 读取 + try/catch 兜底。
- B2 `services/debugService.ets` 落盘键迁移 `privacy_agreed` → `privacy_agreed_v1`（读时迁移一次）。
- B3 `pages/PrivacyPage.ets` 瘦身：删自写 6 条正文，改「标题 + 一句摘要 + 打开隐私政策 + 同意/不同意」。
- 版本 `app/AppScope/app.json5` → 2500 / 0.25.0。

## A. 转场动画 —— 已落码

文件清单：
- `app/entry/src/main/ets/theme/tokens.ets`：`MotionTokens` 加 `tab: 220`。
- `app/entry/src/main/ets/pages/MainPage.ets`：`import { DARK, MOTION }`；`.scrollable(false)` 后加 `.animationDuration(MOTION.tab)`。
- `app/entry/src/main/ets/components/motion.ets`（新，~35 行）：`PAGE_SHIFT_Y`、`pageEnter()`、`pageExit()`，全部返回 `PageTransitionOptions`。
- 6 个 `@Entry` 页各加一个 `pageTransition()`：`S2Editor.ets`、`S8Storage.ets`、`AboutPage.ets`、`DiagnosticsPage.ets`、`SampleMatrixPage.ets`、`SettingsPage.ets`。

偏差说明（1 处）：任务书写「命名 `MOTION.quick`」，但 `MOTION.quick` 已是 **160ms**，且 `design/03-交互规格.md` 把 160ms 定义给「抽屉/面板位移、页面转场」；底栏整页内容横滑用 160ms 偏急，任务书又要求 200–260ms。故新增令牌 `MOTION.tab = 220`（`theme/tokens.ets`），不改 `MOTION.quick` 的既有语义。

## B. 隐私协议换官方 —— 已落码

文件清单：
| 文件 | 改动 |
|---|---|
| `app/entry/src/main/ets/services/privacyService.ets`（**新**） | `PRIVACY_URL`（占位 `https://developer.huawei.com/` + 顶部 TODO）、`agcAgreed()`、`loadConsent()`、`requestConsent()`（`privacyManager.requestAppPrivacyConsent` 试点，全 try/catch）、`acceptLocally()`、`PrivacyMode` 枚举 + 一条 hilog |
| `app/entry/src/main/ets/services/debugService.ets` | `KEY_PRIVACY = 'privacy_agreed_v1'`；新增 `KEY_PRIVACY_LEGACY = 'privacy_agreed'`；`loadPrivacyAgreed()` 先读新键、miss 时读旧键并**写新键 + 删旧键**（迁移一次） |
| `app/entry/src/main/ets/pages/PrivacyPage.ets`（重写，165→~160 行，正文从 6 条变 1 句） | 删 `showFull`/`point()`/6 条正文；保留「标题 + 一句摘要 + 打开隐私政策 + 同意/不同意 + 返回键=不同意」；`aboutToAppear` 先 `loadConsent()` 再试点 AGC 弹窗；新增 `openPolicy()` 走 `UIAbilityContext.openLink(PRIVACY_URL)`，URL 为空时按钮置灰 |
| `app/AppScope/app.json5` | `versionCode 2500` / `versionName 0.25.0` |

设计要点（为什么这样落）：
- **AGC 只当加速路径，不当唯一路径**：`requestConsent()` 永不 reject，`1006700003`（未配置 AGC/侧载包）直接 return false → 本地页照常可用，**首启不会被卡住**。
- **权威态在 AGC，本地键只是缓存**：`loadConsent()` 先 `getAppPrivacyResult()`（找 `type=PRIVACY_AGREEMENT && result=FULL_MODE_AGREED`），miss 才读本地键。
- **S0 启动页未改**：仍是同步读本地键（零阻塞）。AGC 场景下若本地键缺失，S0 会多跳一次 PrivacyPage，由该页 `loadConsent()` 立即放行 —— 多一跳但冷启动路径零风险（`getAppPrivacyResult()` 是同步跨进程调用，放 S0 有卡首屏的可能，未验证前不冒险）。
- **不做任何上报**：只有一条本机 hilog（`0xA100 / LatentPrivacy`），与政策「不收集任何信息」一致。
- **默认页路径**：`pages/PrivacyPage` 仍在 `main_pages.json` 里，**没有删任何页面**。

### 等用户提供的字段（缺一项就不是"官方那套"）

| # | 字段 | 落点 | 现状 |
|---|---|---|---|
| 1 | **隐私政策公网 URL**（稳定域名，与 AGC 表单同一 URL） | `privacyService.ets` 的 `PRIVACY_URL` | 占位 `https://developer.huawei.com/` |
| 2 | 是否已在 **AGC 后台为 `com.latentfilm.app` 配置隐私声明** | 决定 `requestAppPrivacyConsent` 是否可用 | 未知；未配置则恒走本地页 |
| 3 | **用户协议 URL** | 暂未落码（`AppPrivacyLinkType.USER_AGREEMENT_LINK` 需要它） | 待给 |
| 4 | **运营主体名称** | 公网政策正文 + AGC 表单 | 待给 |
| 5 | **联系邮箱** | 同上 | 待给 |
| 6 | **生效日期 / 政策版本号** | 同上（改版时把落盘键升到 `privacy_agreed_v2`） | 待给 |
| 7 | 外链打开方式：跳浏览器（当前）还是必须内嵌 Web 页 | 内嵌要多一个 Web 组件页 + 返回键处理，本次不做 | 当前=跳浏览器 |

## C. 转场生效 / 不生效对照表（**说清楚做了哪一半**）

全项目仍然是 **router + HdsTabs**，`HdsNavigation` 没传 `NavPathStack`，只当标题栏壳 —— 它不是导航栈，`HdsNavDestination.systemTransition` / `customTransition` 一条都用不上。所以下面按「页面切换的真实机制」逐条列。

### 会生效（机制上必然走这条路；观感未真机验证）

| 场景 | 触发什么 | 依据 |
|---|---|---|
| 底栏 首页 ↔ 市场 ↔ 设置 | `HdsTabs.animationDuration(220)` 内容横滑 | `HdsTabsAttribute.animationDuration` `@since 6.0.0(20)`（`hms/ets/api/@hms.hds.hdsBaseComponent.d.ets:5458`），compatibleSdk 23 ≥ 20，编译通过 |
| 首页点卡片 → `S2Editor` | S2Editor 的 `pageEnter()`（淡入 + 8px 上移 160ms） | `S1Home.ets:421` `router.pushUrl` |
| `S2Editor` 返回首页 | S2Editor 的 `pageExit()`（淡出 120ms） | `router.back()`；**目标页 MainPage 没写 pageTransition，所以首页不做进场动画**（有意：返回时让"退出的页"负责动效，背景页不抖） |
| 设置 → 存储 / 关于 / 诊断 / 样张矩阵 | 那 4 个页各自的 `pageEnter()` | `S6Settings.ets:617/648/707/721` `pushUrl` |
| 上述 4 页返回设置 | 各自的 `pageExit()` | 同上 |
| `SettingsPage`（独立压栈包装页） | `pageEnter()` / `pageExit()` | `main_pages.json` 注册 + 压栈进入 |

### 不生效 / 不涉及（**没做，别以为做了**）

| 场景 | 现状 |
|---|---|
| **首启四跳** S0 → 隐私 → 引导 → 首页 | **仍然瞬切**。这 4 页走 `router.replaceUrl`，本次**没有**给它们加 `pageTransition()`；且 replace 本身是否产生转场 `PageTransitionOptions.type` 文档只说缺省 `RouteType.None`，未真机验证 |
| 子页之间的「导航栈」转场（NavDestination 级） | 不存在。没有 `NavPathStack`，所以没有共享元素、没有系统 FADE 转场、没有统一玻璃标题栏 —— 那是报告 §A.3 动作 3（P2，1–2 天）的事，本次未做 |
| 页内覆盖层（市场详情面板、film/paper sheet、toast） | 本来就有 `TransitionEffect`/`animateTo`（`S7Market.ets:1061` 160ms 等），**未改动**，也不该被 `pageTransition` 影响 |
| `SettingsPage` → `S6Settings` 内容切换 | 同页内嵌，无转场语义 |
| `MainPage` 自身 | 只有底栏 `animationDuration`；没写 `pageTransition()`（它是被 replace 进来的根页） |

### 实现取舍（写进代码注释的部分）

- `pageTransition()` 里**不读任何 `@Local`**（报告 §A.4 风险 4），只吃 `motion.ets` 的常量。
- 位移只用 `translate({y:8})` + `opacity`，**不用 `slide()`、不缩放** —— `design/03-交互规格.md:27` 明令禁止 >8px 位移与缩放；含 `IMMERSIVE` 材质条的页面做 scale/rotate 会掉帧（§A.4 风险 1）。
- 六页的转场**只有一个** `pageTransition()` 方法体形态，参数全部来自 `components/motion.ets`，避免六份大对象漂移。

## D. 验收结果

| 项 | 结果 |
|---|---|
| 构建 | `bash engine-ohos/scripts/build-hap.sh --app` → **BUILD SUCCESSFUL in 12s**；构建前已删 `app/entry/build/default/intermediates/{libs,stripped_native_libs,merged_native_libs}` |
| HAP | `engine-ohos/dist/LATENT-v0.25.0-arm64-sign.hap` · **25 187 273 B（25 MB）** · sha256 前缀 `28a11fd3`；unsigned 25 101 778 B / `69558430`；HAP 内 `.spv` 44（期望 44） |
| HAP 内 `module.json` | **versionCode 2500 / versionName 0.25.0**（解包回读，非源码推断）；minAPI 60100023 / targetAPI 60101024 |
| ArkTS 单元测试 | `bash engine-ohos/tests/arkts/run.sh` → 30/21/9/13/12/21/8 全 passed，**0 failed** |
| 不可见字符 | `python engine-ohos/scripts/check-invisibles.py .` → 0 问题（exit 0） |
| 编译告警 | 无新增。仍有既存告警：`getContext` deprecated（多处）、`S2Editor.ets:1632` `Duplicate '@Builder'`（v0.24.0 之前就有，非本次引入） |

## E. 未验证项（设备掉线，全部标「未验证」）

1. **底栏切换观感**：`HdsTabs` 是否真的转发 `animationDuration`（SDK 函数签名在，但 HDS 是否透传到系统 `Tabs` 未验证）。验证法：临时改 1000ms 看是否明显变慢。
2. **push/pop 转场观感**：6 页的淡入 + 8px 上移在真机上是否顺滑；`IMMERSIVE` 材质条（`GlassTopBar.ets:76-81`）在转场中是否闪/掉帧。
3. **`RouteType.None` 是否对 `replaceUrl` 生效**：若生效，首启可以考虑也给 4 个 replace 页加转场（本次刻意没加，避免首启多一段动画）。
4. **AGC 弹窗**：`requestAppPrivacyConsent` 需要真机 + AGC 已配置隐私声明；侧载/调试签名包上预期恒抛 `1006700003`（已 try/catch 落回本地页，但**没在设备上验证过这条降级路径**）。
5. **弹窗与本地页叠加**：AGC 可用时，华为弹窗会盖在本地确认页之上；用户拒绝官方弹窗后仍会看到本地页（兜底设计的代价）。真机看过若不合适，改法：`agcAvailable` 为真时本地页只显示等待态、不显示同意按钮。
6. **`openLink` 外链**：`UIAbilityContext.openLink(PRIVACY_URL)` 会跳到系统浏览器 —— 但当前 `PRIVACY_URL` 是占位域名 `https://developer.huawei.com/`，**必须在拿到正式地址后替换**，否则用户点开看到的是华为开发者首页（虚假陈述风险）。

## F. 遗留（本次刻意未做）

- `doc/05-开发文档/51-隐私确认与首启门.md`、`doc/06-上架材料/04-上架检查清单.md:23`、`doc/06-上架材料/01-隐私政策.md` 需要同步「AGC 模式 + 公网 URL」——本次任务明令**不改 `doc/`**，留给文档更新那一轮。
- 设置页「隐私政策」常驻入口（市场要求设置内可达）本次未加：B 只要求改 `PrivacyPage`；且 `PRIVACY_URL` 还是占位地址，加了就是给自己一个假入口。等正式 URL 到位后，在 `S6Settings.ets` 入口行区补一行即可（`S6Settings.ets:628-656` 之后）。
- 首启 4 页（S0/Privacy/Guide/Main）的转场：等第 3 项验证结论（`RouteType.None` 对 replace 是否生效）再决定加不加。
