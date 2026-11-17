# v0.29.0 实现报告（LATENT → 潜影）

> 范围：只改 `app/`。宿主引擎（`engine-ohos/`）未动一行（另有 worker 在编）。
> 构建：`bash engine-ohos/scripts/build-hap.sh --app`。设备：仅模拟器 `127.0.0.1:5555`（x86_64，无 Vulkan），真机项均标「未验证」。
> 无 git 仓库，改动清单按文件 + 时间戳 + 逐处注释（每处非显然改动都有一行「为什么」）整理。

---

## 0. 交付一览

| # | 任务 | 状态 | 关键证据 |
|---|---|---|---|
| 1 | 预览图跨页签缓存 | 代码完成，模拟器无法产日志（详见 §1.4） | 代码路径 + 日志签名对照 |
| 2 | 顶栏「标题到顶端」压低 | 完成 + 模拟器实测 | 四数对照表 + 4 张截图 |
| 3 | 中文名「潜影」 | 完成 | 替换清单 + HAP 内 `resources.index` 命中 |
| 4 | 首页多选删除 | 完成 + 模拟器实测 | 4 张截图 + 交互流程 |

改动文件（按最后修改时间）：

```
app/AppScope/app.json5                                     versionCode 2900 / versionName 0.29.0
app/AppScope/resources/base/element/string.json            app_name → 潜影
app/entry/src/main/resources/base/element/string.json      EntryAbility_label → 潜影 / module_desc → 潜影影像引擎
app/entry/src/main/ets/components/GlassTopBar.ets          任务2（inset 公式 + avoidLayoutSafeArea + menu 挂点）
app/entry/src/main/ets/components/ExportPanel.ets           任务3（参数卡文件名/分享标题）
app/entry/src/main/ets/model/cardStrings.ets                任务3（ZH/EN 两套字标）
app/entry/src/main/ets/model/errorText.ets                  任务3（相册权限提示）
app/entry/src/main/ets/model/marketData.ets                 任务3（材料介绍文案）
app/entry/src/main/ets/pages/AboutPage.ets                  任务3（关于页字标 + GPL 句）
app/entry/src/main/ets/pages/DiagnosticsPage.ets            任务3（诊断导出抬头）
app/entry/src/main/ets/pages/OnboardingPage.ets             任务3（引导页字标 + 分享句）
app/entry/src/main/ets/pages/PrivacyPage.ets                任务3（隐私页字标）
app/entry/src/main/ets/pages/S0Splash.ets                   任务3（启动页字标）
app/entry/src/main/ets/pages/S1Home.ets                     任务3（标题/分享/存图库）+ 任务4（多选删除）
app/entry/src/main/ets/pages/S2Editor.ets                   任务1（跨页签保留映射、只补缺件、删项目兜底）
app/entry/src/main/ets/pages/S6Settings.ets                 任务3（设置页底部字标）
app/entry/src/main/ets/services/exportService.ets           任务3（导出文件名 潜影_…）
app/entry/src/main/ets/services/filmPreviewService.ets      任务1（缓存键/盘上清理时机）
app/entry/src/main/ets/viewmodels/EditorVM.ets              任务3（注释里的文件名样例）
```

---

## 1. 任务 1：预览图跨页签缓存

用户原话：「在编辑界面你的胶片或者边框加载完的数据你并没有缓存下来，我切换到其他 tab 之后，再切回来，他又重新加载了一遍这肯定不行」

### 1.1 改前的两处「一离开就丢」

| 位置 | 改前 | 后果 |
|---|---|---|
| `app/entry/src/main/ets/pages/S2Editor.ets` `launch()` | 离开胶片页签 `previewPaths = new Map()`；离开边框页签 `framePaths = new Map()`；离开相纸页签 `paperPaths = new Map()` | 内存里的成品路径全丢 → 卡片回白 `Image` → 视觉上「重新加载」 |
| `app/entry/src/main/ets/services/filmPreviewService.ets` `ensure()` | `rev` 一变就 `pruneOthers(previousRev)`：删掉所有不以 `_<新rev>.jpg` 结尾的文件 | `rev` 里含 `mode|filmId`，切一次页签就把**别的模式**的成品从盘上删光 → 连兜底都没了 |
| 同上 `setSource()` | 结尾无条件 `paths.clear()` | 每次进页签都清空整个内存表，即使 source/paper 没变 |

### 1.2 缓存策略（保留 / 清空 矩阵）

```
                    │ 内存 paths（键 = <rev>|<id>，三模式同时常驻）
 切页签 胶片↔边框↔相纸 └─ 保留（launch() 不再清表）
 切胶片 / 切相纸        └─ 保留（只是换一批 id，rev 不同 → 键不同，互不覆盖）
 换源图 / 换相纸        └─ 清（syncPreviewGroup() 发现 previewGroup 变了才整表作废）
 页面 aboutToDisappear  └─ 清（+ filmPreviewService.dispose()）

                    │ 盘上 filesDir/film-previews/*.jpg
 切页签 / 切胶片        └─ 保留（ensure() 换 rev 时只换 rev，不再 purge）
 换源图 / 换相纸        └─ 清（setSource() 置 pruneOnNextEnsure = true → 下一次 ensure 调 purgeDisk()）
 页面销毁 dispose()     └─ 不删盘（下次进来 findOnDisk() 直接复用，跨进程也命中）
```

设计要点：

- **内存键带 rev**：`keyOf(rev, id) = <rev>|<id>`（`filmPreviewService.ets:448`）。三种模式（film/frame/paper）的 rev 不同，于是同一个 `paths` 表可以同时装三批成品，切页签不会互相覆盖 —— 这也是「不需要再按模式清表」的前提。
- **rev 加入照片身份**：`revFor()` = `shortHash(<sourceTag>|<尺寸>|<相纸>|<长边>|v6|<mode>|<filmId>)`（`filmPreviewService.ets:438`）。顺手修掉一个老隐患：以前 rev 只看**尺寸**，两张同尺寸的照片会共用一个 rev（切项目时卡片会拿上一个人的成品）。
- **盘上文件名** `<id>_<w>x<h>_<rev>.jpg`，`findOnDisk()` 用「前缀 `<id>_` + 后缀 `_<rev>.jpg`」匹配（`filmPreviewService.ets:453`）→ 同一 rev 的旧文件跨进程复用，不再重渲。

### 1.3 代码路径证明「切回来不产生新的渲染」

四道闸门，任一处命中都不会进渲染队列：

1. `S2Editor.ets:1050` `launch()` — 已删除三个 `= new Map()`，只调 `syncPreviewGroup()`；后者用 `previewGroup = <项目id>|<尺寸>|<相纸>|<胶片>` 判定，切页签**不改变**这个键 → 表原样保留（注释里写明了「切页签不在其中」）。
2. `S2Editor.ets:2342` `armFilmPreview()` — `if (this.previewArmed || this.previewPaths.size > 0) { … refreshFilmPreview(); return; }`，缓存命中时连那 1.5 s 首帧延迟都跳过（延迟只为「让主图先出首帧」，缓存命中时没有渲染要抢引擎）。
3. `S2Editor.ets:2374` `refreshFilmPreview()` — 组装可见 id 后
   `if (this.missingOf(ids, this.previewPaths).length === 0) return;`
   → 全命中时**根本不调用** `filmPreviewService.ensure()`。
4. `S2Editor.ets:2249/2279` `ensureFramePreviews()/ensurePaperPreviews()` — 同样先 `missingOf(all, framePaths/paperPaths)`，`ids.length === 0` 直接 return；只剩缺件才 `setSource()+ensure(ids)`。

即使某一张真的缺（例如上一次在飞被取消），服务侧 `ensure()` 也先查内存、再查盘：

```
filmPreviewService.ets:140 ensure()
  cached = paths.get(<rev>|<id>)       → hit，直接 notify（不渲）
  否则 findOnDisk(id) 命中             → hit，回填 paths 并 notify（不渲）
  两者都不中才 miss++ → queue.push → run()（只有 run() 才写 elapsed_ms 日志）
```

### 1.4 「改前 / 改后」日志对照

日志签名（`filmPreviewService.ets:309`）：

```
film_preview: <mode>=<id> <w>x<h> elapsed_ms=<n> wall_ms=<n> path=<dir>/<id>_<w>x<h>_<rev>.jpg
film_preview: ensure n=<n> hit=<n> miss=<n> ids=<...>          ← 只在真的调用 ensure() 时出现
```

| 场景 | 改前（v0.28） | 改后（v0.29） |
|---|---|---|
| 首次进胶片页签 | `ensure n=5 hit=0 miss=5` + 5 条 `elapsed_ms=` | 同（这一次本来就该渲） |
| 胶片 → 边框 → 胶片 | 进边框：`pruneOthers` 删光胶片成品；回胶片：`ensure n=5 hit=0 miss=5` + **5 条新的 `elapsed_ms=`** | 回胶片：`refreshFilmPreview` 全命中 → **一行日志都不产生**（连 `ensure` 都不调） |
| 胶片 → 边框（第一次） | 边框成品 + 胶片成品互相删 | 边框只 `ensure` 缺件，胶片盘上文件不动 |
| 换源图 / 换相纸 | 清表 + 删盘（本来就该） | 同（`purgeDisk` 只在 `pruneOnNextEnsure` 时执行） |

**诚实标注：这一节的「改后」是代码路径推导，不是设备实测日志。** 原因：模拟器无 Vulkan，引擎走 MOCK/无法渲出 JPEG，且模拟器无相册照片（`hdc shell id` = uid 2000 shell，`/data/app`、`/storage/media/**` 全部 Permission denied，无法推送照片，也无法伪造 `projects/` 目录），因此无法进入「已有成品 → 切页签 → 回读 latent.log」的真实链路。真机上按上表逐行核对的步骤：`hdc file recv /data/app/el2/100/base/com.latentfilm.app/haps/entry/files/latent.log`，只数 `film_preview: film=` / `frame=` 行的时间戳是否在切页签后新增。**真机未验证。**

### 1.5 兜底（保留）

- 卡片 `Image.onError` 的 drop 回调保留（`S2Editor.ets` 三处）→ 盘上文件真被系统清理时，卡片自己退回素材图/白块并等待重渲，不会卡死在裂图上。
- 首页批量删除后回到编辑器：`S2Editor.onPageShow()` 读 `AppStorage['deletedProjectIds']`，当前项目在被删列表里就 `leaveEditor()`（见 §4）。

---

## 2. 任务 2：顶栏——把「标题到顶端」真正压低

用户原话：「你现在是没有把顶部的tab高度调低，但是把顶部到下面的图片的高度调低了…你要把这个 latent 的文字到顶部的高度调低啊」

### 2.1 根因

`glassTitleBar()` 里 `avoidLayoutSafeArea: true`。HDS MINI 档在 `true` 时是「先把整条标题栏挪到状态栏下方，条子内部又按状态栏让了一遍」——实测标题条节点 137→468px，而标题文字到 284px 才起笔，等于**白扔 135px（≈39vp）**。v0.27 的报告里记过这个现象，当时的结论是「只能控制自己让多少」，于是把 inset 定成 `状态栏 + 52`，结果内容被顶到 318px，正好落在标题文字 284–391px 的区间里 —— 照片压在「LATENT / N 张」上，就是用户圈出来那处。

### 2.2 改法

1. `avoidLayoutSafeArea: true → false`：条子自己贴在安全区里画，高度稳定为 196px（56vp），标题文字 148px 起笔（状态栏图标下沿 136px，留 12px）。
2. `glassBarInset()` 语义修正：`avoidLayoutSafeArea: false` 之后 HDS 的标题条是**浮层**，`HdsNavigation` 里那个 Scroll 的内容原点就是**窗口顶端 y=0**，所以页面 padding 必须**自己把状态栏算进来**：

```ts
const GLASS_BAR_TITLE_H = 56;              // 实测 332−136
const GLASS_BAR_BREATH = 8;                // 条下沿到第一行的呼吸
const FALLBACK_STATUS_VP = 39;
export const GLASS_BAR_INSET = FALLBACK_STATUS_VP + GLASS_BAR_TITLE_H + GLASS_BAR_BREATH;   // 103

export function glassBarInset(): number {
  const statusVp = AppStorage.get<number>(STATUS_BAR_KEY);
  if (statusVp === undefined || statusVp <= 0) return GLASS_BAR_INSET;
  return Math.round(statusVp + GLASS_BAR_TITLE_H + GLASS_BAR_BREATH);
}
```

3. 三个页面各自加一层留白（原有写法，未改结构）：首页/市场 `top: glassBarInset()`、设置 `top: this.showHeader ? glassBarInset() : 0`。

### 2.3 四数对照（模拟器 1320×2856，实测缩放 3.5 px/vp）

| 项 | 改前 v0.28 | 改后 v0.29 | 差 |
|---|---|---|---|
| 状态栏高 | 136 px / 38.9 vp | 136 px / 38.9 vp | 0 |
| 标题行高（状态栏以下） | 331 px / 94.6 vp（`avoidLayoutSafeArea:true`，条内重复计入状态栏 136 px） | **196 px / 56 vp** | −135 px |
| 标题文字顶 | 284 px | **148 px** | **−136 px** |
| `glassBarInset()` | `statusVp + 52` = 91 vp → 318 px（旧构建取到过 22.3 vp 的异常值 → 74.3 vp / 260 px） | `statusVp + 56 + 8` = **103 vp → 360 px** | +42 px |
| 首页内容起点（首行照片顶） | 260–318 px（落在标题文字 284–391 内 → 照片压标题） | **360 px**（条下沿 332 + 28 px 呼吸） | 不再重叠 |
| 市场 chip 行顶 | 旧：跟着 inset 走（重叠） | **360 px**（chip 文字 386） | 不再重叠 |
| 设置首卡顶 | 旧：360 px 区间内与标题条重叠 | **≈404 px**（卡内「导入与显示」文字 458） | 不再重叠 |

四数（状态栏 / 标题行 / inset / 内容起点）改后：**136 px(38.9vp) / 196 px(56vp) / 103 vp / 360 px**。

### 2.4 截图（均在 `qa_tmp/`）

| 文件 | 内容 |
|---|---|
| `qa_tmp/v0290-final-home.jpeg` | 改后首页空状态：`潜影` 紧贴状态栏，标题下 2vp 即「0 张」，右上「选择」按钮 |
| `qa_tmp/v0290-t4-home-grid.jpeg` | 改后首页有 3 张：首行照片顶 360px，完整落在玻璃条之下 |
| `qa_tmp/v0290-t4-market.jpeg` | 改后市场：chip 行 360px，标题「市场」在 148px |
| `qa_tmp/v0290-t4-settings.jpeg` | 改后设置：`设置` + `v0.29.0 (2900)` 贴近顶部，首卡在条下 |
| `qa_tmp/v0290-t4-home-grid.jpeg` / `v0290-t4-select-*.jpeg` | 多选态（任务 4） |
| `qa_tmp/v0290-before-layout.json`、`v0290-t4-*-layout.json` | `uitest dumpLayout` 原始 bounds |
| `qa_tmp/v0290-after-03-grid.jpeg` | 中间态（inset=72vp 未修正时）：照片 252px 压住副标题 —— 就是「四数」推导的依据 |

---

## 3. 任务 3：中文名「潜影」

用户原话：「我们软件名称叫做潜影你改一下，都要改成中文名」

### 3.1 系统级 label

| 文件 | 改动 |
|---|---|
| `app/AppScope/app.json5` | `versionCode 2800 → 2900`、`versionName "0.28.0" → "0.29.0"`（label 仍指向 `$string:app_name`） |
| `app/AppScope/resources/base/element/string.json` | `app_name: "LATENT" → "潜影"` |
| `app/entry/src/main/resources/base/element/string.json` | `EntryAbility_label: "LATENT" → "潜影"`、`module_desc: "LATENT engine M1 application" → "潜影影像引擎"` |

`bundleName` 保持 `com.latentfilm.app`（HAP 回读确认）。

### 3.2 改了的（用户可见文案）

| 文件:行 | 改前 | 改后 |
|---|---|---|
| `pages/S0Splash.ets:55` | `Text('LATENT')` | `Text('潜影')` |
| `pages/OnboardingPage.ets:400` | `Text('LATENT')` | `Text('潜影')` |
| `pages/OnboardingPage.ets:42` | `…分享到 LATENT。` | `…分享到潜影。` |
| `pages/PrivacyPage.ets:85` | `LATENT` 字标 | `潜影` |
| `pages/AboutPage.ets:133` | 字标 `LATENT` | 字标 `潜影`（副标保留 `LATENT · 胶片光谱模拟`） |
| `pages/AboutPage.ets:168` | `LATENT 与其引擎以 GPL-3.0-or-later 发布…` | `潜影与其引擎以 GPL-3.0-or-later 发布…` |
| `pages/DiagnosticsPage.ets:69` | `=== LATENT 诊断 ===` | `=== 潜影 诊断 ===` |
| `pages/S1Home.ets:1159` 标题 | `glassTitleBar('LATENT', …)` | `glassTitleBar(homeSel.active ? '已选 N' : '潜影', …)` |
| `pages/S1Home.ets:645` | 分享标题 `'LATENT · ' + filmLabel` | `'潜影 · ' + filmLabel` |
| `pages/S1Home.ets:669` | 存图库名 `'LATENT ' + dateLabel` | `'潜影 ' + dateLabel` |
| `pages/S6Settings.ets:1028` | `'LATENT · SPEKTRA FILM ENGINE'` | `'潜影 · SPEKTRA FILM ENGINE'` |
| `model/cardStrings.ets:40/53/69/82` | `title/tagline: 'LATENT · 潜影'`、`'Shot on LATENT'` | `'潜影 · LATENT'`×3（主名中文，英文作副标）、`'Shot on LATENT'` 保留英文 |
| `model/errorText.ets:89` | `在系统设置里允许 LATENT 访问照片后重试` | `…允许潜影访问照片后重试` |
| `model/marketData.ets:171` | `…在 LATENT 里作为胶片选用…` | `…在潜影里作为胶片选用…` |
| `services/exportService.ets:126-136/710/763` | 导出文件名 `LATENT_<ts>_…` | `潜影_<ts>_…`（jpg / tif / cube 三处 + 注释） |
| `components/ExportPanel.ets:247/279` | `LATENT-card-…`、分享标题 `'LATENT 参数卡'` | `潜影-card-…`、`'潜影 参数卡'` |
| `viewmodels/EditorVM.ets:2702` | 注释里的 `LATENT_....jpg` | `潜影_....jpg` |

### 3.3 故意没改的

| 类别 | 位置 | 理由 |
|---|---|---|
| hilog / console TAG | `EntryAbility.ets:16` `'LatentM1'`、`services/cardService.ets:22` `'LatentCard'`、`services/privacyService.ets:21` `'LatentPrivacy'`、`EditorVM.ets:892/933/943` | 日志检索约定（`hdc shell hilog -T LatentM1`），改了等于断掉既有排障手法 |
| 调试前缀 | `EntryAbility.ets:49/143`、`S1Home.ets:607`、`imageService.ets:261` 的 `[LATENT-DBG]` / `[LATENT-WANT]` | 同上，且开发期仍在用 |
| 注释 | `GlassTopBar.ets:111`（引用用户原话）、`tokens.ets:2`、`S1Home.ets:1114`、`EntryAbility.ets:2` | 不可见；`GlassTopBar` 那条是原始诉求的引用，留作溯源 |
| 英文副标 | `cardStrings.ets:82` `Shot on LATENT`、`AboutPage.ets:138` `LATENT · 胶片光谱模拟`、`S6Settings.ets` `SPEKTRA FILM ENGINE` | 品牌调性：中文主名 + 英文副标，用户明确要「主标题必须是中文」 |
| ArkTS 类名/文件名/常量 | 全仓 | 避免大面积回归（`FilmPreviewService`、`LatentXxx` 等一律未动） |

改完复查：`grep -rn "LATENT\|Latent" app/entry/src/main/ets --include=*.ets` 只剩 24 行，全部落在上表「故意没改」的三类里。

---

## 4. 任务 4：首页多选删除

用户原话：「右上角看能不能做一个多选的按钮不能多选删除图片」

### 4.1 交互流程

```
首页（普通态）
  ├─ 右上角 [✓◎ 选择]（sys.symbol.checkmark_circle，挂在 HdsNavigation 的 content.menu）
  │     ↓ 点
多选态
  ├─ 标题 → 「已选 N」，副标题清空（不再显示「N 张」）
  ├─ 右上角两颗文字胶囊 → 「全选」/「全不选」（按 已选<总数 自动切换）+「取消」
  ├─ 每张卡片左上角 22vp 勾圈：未选=半透明黑底 + 白描边；已选=暖色实心 + ✓
  │   点卡片 = 切换选中（不再进编辑器）；勾圈层 hitTestBehavior(None)，点击永远落到卡片上
  ├─ 卡片下方出现暖色薄层 rgba(226,163,58,0.20)（只盖图片，不盖整列）
  ├─ 底部 [删除 N 项]（DARK.warn 同色系，N=0 时禁用、文案退化为「删除」），位置 = 胶囊底栏上方
  └─ 点删除 → 二次确认 sheet（本页系统 AlertDialog 真机不弹，v0.14 踩过）
        「删除 N 张照片？」/「原图、缩略图、配方和成片会一起删掉，不能恢复。」
        [取消] [删除]（删除中显示「删除中…」并禁用）
          ↓ 确认
        逐个 store().deleteProject(id) → 计数 done/failed
        → AppStorage['deletedProjectIds'] = ids.join(',')
        → 退出多选态 → reload() → toast「已删除 N 张」/「删除 N 张失败」
退出多选态（取消 / 删完 / 列表清空）→ 恢复普通点击进编辑器
空列表 → 回到原空状态（「还没有照片 / 导入一张，开始显影 / 导入照片」），并自动重置多选态
```

实现细节（S1Home.ets）：

- 共享状态放模块级 `@ObservedV2 class HomeSelectState`（`@Trace active` / `@Trace ids`）——网格是 `LazyForEach`，子项不会因父组件重建而重绘，勾圈必须自己订阅。入口 `homeSel.reset()`。
- 菜单：`glassTitleBar(main, sub, material, menu?)` 新增第四参 `HdsNavigationMenuContentOptions`（HDS 只有 `content.menu` 这一个挂点，`TitleBar` 上没有第二个 menu 入口）。
- 底部按钮与确认 sheet 用 `bindSheet(..., { height: SheetSize.FIT_CONTENT, dragBar: false, backgroundColor: DARK.bgSurface })`，`margin({ bottom: TAB_BAR_RESERVE })` 避开胶囊底栏；`bulkBusy` 期间按钮禁用防重复点。
- 悬浮「+」按钮在多选态隐藏（`!this.busy && !homeSel.active`）。

### 4.2 删除范围

`store().deleteProject(id)` = `fs.rmdirSync(projects/<id>)` 递归删除整个项目目录，即：

```
projects/<id>/source.jpg|source.tif   （原图）
projects/<id>/thumb.jpg               （首页缩略图 480 长边）
projects/<id>/preview.jpg             （成片）
projects/<id>/recipe.json             （配方 / 参数）
```

未删除的：`filesDir/film-previews/` 预览缓存（按 rev 命名，源图变了下次自然不再命中，留作跨项目复用）；`filesDir/latent.log`；系统相册里已经导出过的成片（用户资产，不代删）。

编辑器兜底：`S2Editor.onPageShow()` 开头读 `AppStorage['deletedProjectIds']`，若当前 `projectId` 在其中 → 清空该 key 并 `leaveEditor()`，避免停在一个已删项目的空壳上。

### 4.3 截图

| 文件 | 内容 |
|---|---|
| `qa_tmp/v0290-t4-select-enter.jpeg` | 刚进多选态：已选 0、全选/取消、卡片勾圈未选、底部删除禁用 |
| `qa_tmp/v0290-t4-select-all.jpeg` | 全选后：已选 3、全不选、勾圈变暖色实心、底部「删除 3 项」 |
| `qa_tmp/v0290-t4-confirm.jpeg` | 二次确认 sheet |
| `qa_tmp/v0290-t4-deleted.jpeg` | 删除完成回落到空状态（0 张） |
| `qa_tmp/v0290-t4-select-layout.json` / `v0290-t4-confirm-layout.json` | bounds 证据 |

交互链路全部在模拟器上点过（`uitest uiInput click`）。**删除确实落盘**这一点只能间接证明：删完 `reload()` 读出 0 个项目、空状态出现；模拟器 shell 无权访问应用沙箱（`/data/app`、`/storage/media/**` Permission denied），无法 `ls` 复核目录已消失。**真机未验证。**

一处实测发现的缺陷已修：覆盖层 `height('100%')` 在外层 Column 被行高撑满时会撑成整列，选中后着色块一路铺到屏幕底部（360→2758 px）。修法是给卡片 `Stack` 加 `.aspectRatio(1)`（图片本身也是 1:1），覆盖层于是只盖图片。

---

## 5. 验收

### 5.1 构建（arm64，最终包）

```
$ bash engine-ohos/scripts/build-hap.sh --app          # 构建前已删 intermediates/{libs,stripped_native_libs,merged_native_libs}
> hvigor BUILD SUCCESSFUL in 11 s
==> 产物
  dist/LATENT-v0.29.0-arm64-unsigned.hap   25629891 B  dd30db3f  25M
  dist/LATENT-v0.29.0-arm64-sign.hap       25714951 B  ca64713f  25M
  HAP 内 .spv: 44（期望 44）
  libs/arm64-v8a/liblatent.so              1324536 B
```

日志：`qa_tmp/_build-v0290-final-arm64.log`（改前基线：`qa_tmp/_build-v0290-before.log`）。

HAP 内 `module.json` 回读：

```
app.versionCode   : 2900
app.versionName   : 0.29.0
app.bundleName    : com.latentfilm.app
module.name       : latent        deviceTypes: ["phone"]
abilities[0].label: $string:EntryAbility_label
resources.index   : 含 UTF-8「潜影」3 处（app_name / EntryAbility_label 等）
```

模拟器验证包（x86_64，模拟器只支持 x86_64，arm64 装不上 `install parse native so failed`）：`dist/LATENT-v0.29.0-x86_64-sign.hap` 25902383 B。

### 5.2 校验脚本

```
$ bash engine-ohos/tests/arkts/run.sh
  30 passed, 0 failed / 21 passed, 0 failed / rawGuard: all passed / splitMath: all passed
  9 passed, 0 failed / 13 passed, 0 failed / 12 passed / printui: 21 passed, 0 failed / 8 passed

$ python engine-ohos/scripts/check-invisibles.py .      → 没有不可见字符
$ python engine-ohos/scripts/check-fr-table.py .        → FR 表实现位置：检查 64 个引用，问题 0 个
```

### 5.3 未验证 / 遗留

1. **真机（有 Vulkan）未验证**：任务 1 的「切页签无新 `elapsed_ms=` 日志」需要真实渲染链路；模拟器无 Vulkan、无相册照片，无法构造「已有成品」的前置条件（详见 §1.4）。
2. 真机删除落盘未 `ls` 复核（模拟器 shell 无权访问沙箱）。
3. 模拟器测试期间的临时 QA 种子（`S1Home.qaSeed()`，往空库塞 3 张渐变图以便截多选）已**整段删除**，最终包不含任何 `QA_SEED`（`grep -rn "QA_SEED" app/entry/src/main/ets` 为空）。
4. 设置页列表底部仍有一行「使用指南」被胶囊底栏压住 —— v0.28 既有行为，不在本次四项范围内，未改。
