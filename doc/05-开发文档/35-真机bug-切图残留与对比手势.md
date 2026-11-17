# 真机 bug：切图残留 + 对比按钮改「按住看原图」

> 状态：**代码完成、构建通过、真机未验证**（2026-11-03，`hdc list targets` 为 `[Empty]`）
> 交付包：`engine-ohos/dist/LATENT-v0.5.7-arm64-sign.hap`
> `versionCode 570` / `versionName 0.5.7`（21,091,037 B）
> 只改了 `app/entry/src/main/ets/pages/S2Editor.ets`、`app/entry/src/main/ets/viewmodels/EditorVM.ets`
> 和版本号 `app/AppScope/app.json5`；未动 `S1Home.ets`、`EntryAbility.ets`、`module.json5`、`services/`、`engine-ohos/`。

---

## 1. Bug 1：打开图 B 时画布仍是图 A，旧进度条还在

### 1.1 真因（修复前行号）

1. **VM 是单例，跨页面复用。**
   `app/entry/src/main/ets/viewmodels/EditorVM.ets:1858-1865` 的 `editorVM()` 返回 `sharedVM`；
   `app/entry/src/main/ets/pages/S2Editor.ets:250` 的 `@Local vm: EditorVM = editorVM()` 每个页面实例都拿同一份状态。
   首页 → A → 返回 → B 时，B 的编辑器页是**新页面实例**，但 `EditorVM` 还是 A 用过的那一份。

2. **打开入口没有任何“清场”。**
   - `app/entry/src/main/ets/pages/S2Editor.ets:285` `aboutToAppear()` → `:296` `openProject()`；
   - `:331` `onPageShow()` 又可能调一次 `openProject()`（页面实例被复用或 mock 失败重跑时）；
   - 修复前的 `openProject()` 在 `store.loadProject(id)` / `readPhoto()` / `prepareImage()` 这些 **await 之前和之后都没有碰 VM 的帧状态**。
   - `EditorVM.boot()`（`app/entry/src/main/ets/viewmodels/EditorVM.ets:626` 起）也没有清 `pixmap / width / height / renderState / progressPct`。
   - 因此 B 加载期间，`pixmap` 仍指向 A 的 `PixelMap`，`width/height` 仍是 A 的尺寸。

3. **画布的回退条件正好是“有 pixmap 就画图”。**
   `app/entry/src/main/ets/pages/S2Editor.ets:131` 的 `CanvasStage.build()`：
   `if (this.pixmap !== null) { Image(...) } else { LoadingProgress + loadingLabel() }`。
   旧 `pixmap` 非空 → 直接画 A；加载态分支根本进不去。

4. **`jobSeq` 没在“开始打开”时自增，旧任务继续收尾。**
   `app/entry/src/main/ets/viewmodels/EditorVM.ets:327` `private jobSeq`。
   修复前只有 `rebuildShoot()` / `pushPrintCommit()` / `pushShootCommit()` / `renderLive()` 内部 `++this.jobSeq`；
   打开新项目时没有作废旧任务。A 的 `startCreep()`（`progressPct += 1`）和 `publishFrame()` 仍会跑，
   于是出现“图 B 在加载、进度条是 A 的进度、A 的帧还可能写回来”的叠加状态。

5. **旧进度条的来源。**
   `app/entry/src/main/ets/pages/S2Editor.ets:766` `progressLine()` 只看 `vm.busy`（`renderState === 'open' | 'render'`）和 `progressPct`；
   `stageRatio()`（`:800`）把 `progressPct` 映射成两段。`progressPct` 没有在打开时归零，旧 creep 也还在跑。

### 1.2 修复点清单（修复后行号）

| 位置 | 改动 |
|---|---|
| `EditorVM.ets:635` `beginOpen(id, logPath)` | **新增**。打开新项目第一件事：`++this.jobSeq`、`LogService.truncate` + 写 `project: open id=<id> job=<n>`、停 creep / 直方图计时器、`histoJob++`、先摘引用再 `release()` 旧成片与原图、清 `prepared`、断开配方写盘（`recipeStore = null`，防止 B 的字段写进 A 的 `recipe.json`）、`width/height = 0`、`frameReady = false`、`frameVersion++`、`originalVersion++`、`renderState = 'open'`、`progressPct = 0`、`dirty = false`、直方图清零、`histoVersion++`、`FrameStore.set(null, …)`，返回 job 号 |
| `EditorVM.ets:694` `boot(..., job)` | 接收 `beginOpen()` 的 job；在 `initEngine` await 之后、`rebuildShoot` 之后、catch 里都重新校验；过期直接 return，**不写任何状态** |
| `EditorVM.ets:811` `bootMock(job)` | 同样把 job 传给 `rebuildShoot` 并在 await 后校验 |
| `EditorVM.ets:1515` `rebuildShoot(ownerJob = 0)` | `ownerJob > 0` 时沿用调用方的 job（否则 boot 的守卫会把自己误判成过期）；所有 await 后改用 `dropStale(job)` |
| `EditorVM.ets:1579` `openNegative(job)` | `openSession` 返回后若任务已过期：不写 `token/sessionOpen`，并把刚开出来的 token `closeSession()` 掉，避免 A 的会话残留在引擎里 |
| `EditorVM.ets:1608` `syncParams(job)` | `setSessionParams` await 后校验，过期不写 `committed*` |
| `EditorVM.ets:1648` `renderLive(reprint, job)` | 入口先校验；mock / 真机 / catch 三处 await 后统一用 `dropStale(job)` |
| `EditorVM.ets:1000` / `:1153` `pushPrintCommit` / `pushShootCommit` | `setSessionParams`、`renderLive` 之后校验，过期不写 `committed*` / `dirty` |
| `EditorVM.ets:1067` `runSolve` | 记录发起时 job，`solveSession` 返回后校验，过期不写曝光/M/Y/预闪 |
| `EditorVM.ets:1882` `dropStale(job)` | **新增**。过期时只写一行 `project: stale job=<n> dropped`，绝不改状态 |
| `S2Editor.ets:285` `@Local openedProjectId` | 记录已发起打开的 projectId |
| `S2Editor.ets:304` `openProject(force)` | 同一 projectId 不重复打开；**读完 id 后立刻** `vm.beginOpen(id, logPath)`，再 await `loadProject` / `readPhoto` / `prepareImage`；`boot(..., job)` 传入同一个 job |
| `S2Editor.ets:343` `onPageShow()` | mock 失败重跑用 `openProject(true)`；否则只有路由 projectId 变了才重开 |
| `S2Editor.ets:131` 起 `CanvasStage.build()` | 不改条件，但因为 `beginOpen` 已把 `pixmap` 置空并 bump `frameVersion`，`@Monitor('vm.frameVersion')` 会立刻把本地 `pixmap` 置空 → 进入已有 `LoadingProgress` + `loadingLabel()` 加载态，**不回退显示旧图** |

### 1.3 为什么这样修

- **清场放在最前面，而不是每个分支加 `if`。** 串图是“上一张图的状态还在”，不是某一个分支判断错了；只在画布上加 `if (loading)` 会留下旧进度条、旧直方图、旧配方写盘三处残留。
- **`jobSeq` 自增 = 一次性作废所有在飞任务。** creep、直方图、open/render、setParams 全部共用 `jobSeq`（直方图另有 `histoJob`），入口自增后旧任务的所有“收尾写状态”都会被 `dropStale` 拦下。
- **先摘引用再 `release()`。** ArkUI 的 `Image` 可能在下一帧还持有旧 `PixelMap`；先让 VM 和 `frameVersion` 指向 `null`，再释放，避免画到已释放对象。
- **`recipeStore = null` 是必要的副作用防护。** 否则 B 的 `applyRecipe` 在 `bindProject` 之前触发的防抖写盘会落到 A 的目录。
- **`openedProjectId` 去重**解决 `aboutToAppear` 与 `onPageShow` 先后触发导致的重复 `boot`（重复 boot 会二次 truncate 日志、二次开引擎）。
- **没有改 `CanvasStage` 的渲染分支**：现有“无 pixmap 才显示加载态”本来就是对的，缺的只是打开时把 pixmap 清掉。

### 1.4 日志格式

真机 `filesDir/latent.log` 里可直接 grep：

```text
[<ms>] project: open id=<projectId> job=<n>
[<ms>] project: stale job=<n> dropped
```

- 每次打开项目/样张一行 `open`（`id=` 为空表示内置样张）。
- 旧任务在任一 await 后被发现过期，就写一行 `stale`；正常情况下打开 B 时只应看到 **1 行 `open id=B`**，若 A 的任务还没结束，会多出 `stale job=<A 的 job> dropped`。
- 不应再出现 A 的 `frame: pixelmap …` 在 B 的 `open` 之后。

### 1.5 最小复现路径（真机）

1. 首页点图 A → 等首帧出现（读数行有尺寸/耗时）→ 系统返回首页。
2. 立刻点图 B（A 的引擎会话可能还在关）。
3. 观察：画布应立刻变成 `读取照片` → `显影中 x%`，**没有任何 A 的残影**；进度条从 0 开始，不继承 A 的百分比。
4. （可选）`hdc shell` 取 `latent.log`，确认 `open id=<B>` 之后没有 A 的 `frame: pixelmap`，且出现过 `stale job=… dropped`。

### 1.6 未验证项

- 真机时序（A 的 `openSession` 2.3 s 内返回首页再开 B）未实测；静态推演覆盖了 `boot` / `rebuildShoot` / `openNegative` / `renderLive` 的 await 点。
- 旧 `PixelMap.release()` 与 ArkUI `Image` 的帧竞争未在真机确认（先摘引用再释放是保守做法）。
- `router.pushUrl` 是否在某些系统版本复用页面实例未实测；`openedProjectId` 对两种情况都成立。

---

## 2. Bug 2：对比按钮改为「按住看原图」

### 2.1 改动

| 位置 | 改动 |
|---|---|
| `S2Editor.ets:817-845` 读数行 | 文案固定为「对比」；`onTouch`：`TouchType.Down` → `startCompare()`，`Up` / `Cancel` → `endCompare()`；按住时底色 `DARK.bgRaised`、文字/边框琥珀；`accessibilityText('按住查看原图')` |
| `S2Editor.ets:608` `startCompare()` | 保留：按住期间取消淡出计时；没有原图则直接返回 |
| `S2Editor.ets:618` `endCompare()` | 保留：松手后 `COMPARE_LINGER_MS = 1200` 才淡出 |
| `S2Editor.ets:216` `LongPressGesture` | **保留**画布长按 300 ms 入口，与按钮共用 `startCompare/endCompare` |
| `toggleCompare()` | **删除**（已无调用方，避免死代码） |

### 2.2 为什么这样改

- 用户要的是「按住才看原图」的瞬时对比，不是“点一下切过去再点一下切回来”的持久状态；按住/松手与画布长按语义一致。
- 两条入口共用同一对函数，画布长按与按钮不会出现两套状态机。
- 读屏用户拿不到长按类手势，这是设计裁决（见 `doc/05-开发文档/18-M4-1-对比与直方图.md` §已知限制），按钮仍保留 `accessibilityText` 记录预期语义。
- 未新增依赖、未新增权限、未改 `design/00` token（`DARK.bgRaised` / `DARK.accent` 都是既有 token）。

### 2.3 未验证项

- 真机触摸反馈（按下瞬间底色/文字变化）与松手 1.2 s 淡出未实测。
- 按钮 `onTouch` 与读数行/滚动容器的触摸竞争未实测。
- 画布长按与 `onClick`（进全屏）的手势竞争沿用旧实现，未在本次真机复测。

---

## 3. 构建与产物

```bash
cd D:/12423/Documents/project/SpektraLab-oh/app
export DEVECO_SDK_HOME="D:\\Software\\DevEco Studio\\sdk"
node "D:/Software/DevEco Studio/tools/hvigor/bin/hvigorw.js" \
  --mode module -p product=default -p buildMode=debug assembleHap
```

结果：`BUILD SUCCESSFUL in 10 s 92 ms`，0 error（仅既有 deprecated API 警告）。

- 构建产物：`app/entry/build/default/outputs/default/latent-default-signed.hap`
- 交付副本：`engine-ohos/dist/LATENT-v0.5.7-arm64-sign.hap`（21,091,037 B）
  - `sha256 9568c3f47dd2150c29d6b0ce56f3013fd1446531be3fa31172c307ce576d6c17`
  - 包内 `module.json`：`versionCode 570` / `versionName 0.5.7` / `bundleName com.latentfilm.app`
- 未覆盖 `engine-ohos/dist/LATENT-v0.5.6-*`。
