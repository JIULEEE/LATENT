# v0.15.3 报告 —— 设置页重排 + 「存储与清理」二级页

日期：2026-11-05　版本：0.15.2 → 0.15.3（versionCode 1502 → 1503）
构建者：实现子代理（唯一构建者）。设备 `2NP0224A10015764` 全程掉线（`hdc list targets` = `[Empty]`，只有 COM3/COM4 两个 UART `unknown`），
安装与截图全部未取，见 §5。

---

## 0. 一句话结论

设置页按常用度重排为「导入与显示 → 导出 → 存储与清理 → 关于 → 高级与诊断（原诊断/实验性整组沉底）」，
原「存储」卡片整块删除，改为单入口行跳到新页 `pages/S8Storage`；二级页按白名单逐项统计 8 类数据（含此前完全没覆盖的
`film-previews/` 与 `sample-matrix/`），行内就地二次确认，顶部「清理全部可清理项」。
HAP 构建通过，`.spv: 41`，`verify-app success`；两个 check 脚本干净。设备掉线，截图与像素量测未取。

---

## 1. 改动清单（文件 + 行号 + 为什么）

### 1.1 `app/entry/src/main/ets/pages/S6Settings.ets`（重排，不改任何开关键/行为）

| 位置 | 改动 | 为什么 |
|---|---|---|
| `:27` | import 改为 `{ formatBytes, isCrashLogName, quickReport }`（原 `cacheReport/clearCache` 删除） | 清理逻辑整体搬到 `storageService` 的新 API + 二级页，本页只要一个数字 |
| `:40-48` | 新增 `@Param storageRev: number = 0` | V2 组件不能用 `@StorageLink`，宿主 `onPageShow` 把版本号传进来是本仓既有写法（`S1Home.reloadToken`） |
| `:63` | `@Local storageBytes: number = 0`（替换 `cacheBytes/cacheDetail/confirmClear/cacheState` 四个本地状态） | 明细与确认都搬去二级页，设置页只剩一个数字 |
| `:120` | aboutToAppear 末尾 `this.refreshCache()` → `this.refreshStorageEntry()` | 同上 |
| `:126-134` | 新增 `@Monitor('storageRev') onStorageRev()` | 清完缓存返回时重算「可清理 X」 |
| `:194-196` | 新增 `refreshStorageEntry()`（同步、只算可清理项） | 入口行要毫秒级；真正的 `projects/` 统计在二级页异步做 |
| `:200-207` | 删除本地 `isCrashLogName()`，`findCrashLog()` 改用 `storageService.isCrashLogName` | 原来两份实现（本页 `:216-220` 与 `storageService.ets:27-30`）口径不同，会让两页的「崩溃日志」数字对不上 |
| `:186-191` | 删除 `refreshCache()` / `doClear()` / `clearing()` | 逻辑迁到 `storageService.clearTarget()` + S8Storage |
| `:399-880` | `build()` 整段重写（卡片顺序重排，卡片内部行顺序按需求调整） | 用户要求「常用在前、不常用在后」；**所有 Toggle/onClick/持久化键逐字保留**，只换了位置 |
| `:584-626` | 新「存储与清理」单入口行：副行「缓存、临时文件与日志」+ 右侧「可清理 X MB」+ `chevron_right` | 设计稿的清缓存条目进二级页 |

新顺序（可 `grep -n` 复核，行号即顺序）：
`:409` 导入与显示（`:418` 导入保留原图 → `:442` 卡片实时预览 → `:467` 显示分屏缩略图带）
→ `:496` 导出（`:505` 允许高像素 24MP → `:533` 导出时生成参数卡 → `:561` 导出同时保留文件副本）
→ `:592` 存储与清理（入口行）→ `:629` 关于
→ `:658` 高级与诊断（`:667` 输入色彩空间 → `:696` 引擎诊断 → `:710` 样张矩阵 → `:724` 导出日志 → `:736` 导出异常日志 → `:771` 用内置样张 → `:791` 模拟渲染 → `:819` 胶片边框与日期背印）。

> 分区命名：`导入与显示` 合并了原「导入」「编辑器」两张卡；`导出` 里 `显示分屏缩略图带` 挪去「导入与显示」；
> 原「诊断」卡内容与「实验性功能」合成为一张「高级与诊断」，`模拟渲染`（仅调试）与实验性开关一起沉底。

### 1.2 `app/entry/src/main/ets/pages/S8Storage.ets`（新文件，391 行）

| 位置 | 内容 |
|---|---|
| `:1-12` | 头注释：这一页取代哪张卡、白名单口径 |
| `:13-26` | 依赖：`storageService` / `filmPreviewService` / `EditorVM` / tokens / GlassTopBar |
| `:28-41` | `@Local targets/projects/scanning/busyId/confirmId/stateText/hasImmersive` |
| `:47-70` | `refresh()`：先 `scanTargets()`（7 行）再 `scanProjects()`（单独一趟，`projects/` 可能上百 MB，不能挡首屏） |
| `:72-96` | `totalBytes()` / `cleanableBytes()` / `exporting()` / `canAct()` |
| `:98-117` | `actionLabel()`（清理/清空/重建/只读）、`confirmNote()`（每行的后果说明） |
| `:119-162` | `runClear()` / `runRebuild()` / `runClearAll()`；清 `previews` 后调 `invalidateDiskCache()`；每处结束 `bumpRev()` |
| `:186-260` | `overview()` 总览卡：已用 / 可清理 + 「清理全部可清理项」（就地确认，副注「跳过引擎资源与项目数据；导出进行中时也跳过导出副本」） |
| `:262-338` | `targetRow()`：标题 + 副行 + 右侧 `formatBytes` + 动作；确认块就地展开（照设置页原 `:857-914` 的「取消 / 确认清理」两格 `bgRaised` 样式，**不用系统 dialog**） |
| `:340-386` | `cacheCard()`：`ForEach(targets)` + 分隔线 + 末尾只读「项目数据 / 照片与配方，不会被清理」行 |
| `:388-420` | `build()`：`HdsNavigation` + `Scroll`；`.titleBar(glassTitleBar('存储与清理','只删可再生的缓存', this.hasImmersive))`；底部说明「不会删除：照片与配方、偏好设置、相册里的成片。」 |

返回钮：用系统返回钮（`.hideBackButton(false)`）。**理由**：本页标题槽已被 `glassTitleBar` 的玻璃条占用，
照 `DiagnosticsPage`/`AboutPage` 再自绘一行 44×44 `chevron_left` 会出现「玻璃条标题 + 「← 标题」」两行重复标题
（那两页没有玻璃条，所以自绘是对的）。规格仍是 44×44 热区、同字号 `chevron_left`，只是由系统放在标题槽左侧。

### 1.3 `app/entry/src/main/ets/services/storageService.ets`（原地重写，119 → 449 行）

**选「就地扩展 storageService」而不是新建 `cacheService.ets`** 的理由：唯一使用方就是设置/存储两页，
路径常量、`formatBytes`、`isCrashLogName` 本来都住在这个文件里；新建文件只会把同一批路径字符串抄一遍，
下一次改目录名就是两处要改。

| 位置 | 内容 |
|---|---|
| `:32-35` | `CacheTargetId`（8 类）/ `CacheAction`（'clear'\|'truncate'\|'rebuild'\|'none'） |
| `:37-50` | `CacheTarget { id,label,note,path,action,clearable,bytes,files }` |
| `:52-59` | `CacheReport`（保留旧结构：入口行仍然只取 `bytes`） |
| `:62-65` | `isCrashLogName()`：唯一口径（`crash-*` / `probe-stage*` / `*.log.bak`，且排除 `latent.log`） |
| `:67-...` | `specs(context)`：**白名单** 8 条，`kind: 'dir' | 'crash' | 'file'` |
| `:150-192` | `accumulate()` / `accumulateCrashLogs()`：异步 `fs.listFile` + `fs.stat`，单个条目失败只跳过 |
| `:223-231` | `scanTargets()`：7 行（不含 `projects`） |
| `:234-238` | `scanProjects()`：单独一趟 |
| `:245-303` | `purgeDir()` / `purgeCrashLogs()`：递归删文件（目录保留），返回实际释放字节 |
| `:306-330` | `clearTarget()`：`truncate` 走 `LogService.truncate`（引擎持有 fd，删文件会写出空洞）；`rebuild/none` 直接返回 0 |
| `:333-346` | `rebuildResources()`：删 `spk/VERSION` 后 `ensureResources()` 重解包 129 个资源，返回是否成功 |
| `:388-422` | `quickReport()`：给入口行用的同步小统计，**口径与二级页一致**（否则「入口 3 MB、进去全是 0」会被当 bug） |
| `:425-435` | `formatBytes()`（原样保留） |

**白名单，绝不遍历 `filesDir` 全清**：`projects/`（照片与配方）与 `spk/`（引擎资源）必须活下来 —— 这是本页唯一
不可回退的错误类型。逐条路径/名字规则见文件头注释 `:13-27`。

### 1.4 `app/entry/src/main/ets/services/filmPreviewService.ets:186-207`（新增 `invalidateDiskCache()`）

```ts
invalidateDiskCache(): void {
  this.paths.clear();
  this.failedIds.clear();
  this.rev = '';
  this.queue = [];
  this.epoch++;
  if (this.running) { this.closeWhenIdle = true; } else { this.closeSessionAsync(); }
}
```
为什么必须加：清掉 `film-previews/` 后内存里 `paths` 仍指向已删文件、`rev` 也没变，`ensure()` 既不重渲也不自愈，
编辑器卡片会**一直空白**（research §6 风险 1）。这里保留 `source`/`onReady`（同 `cancelPending` 语义），
所以回编辑器时 `S2Editor.onPageShow`（`:634`）/`attachFilmPreview()` 再调 `ensure()` 就会按落空 → 重新排队渲染。

### 1.5 刷新链路（AppStorage 版本号，不是 onPageShow 重算）

为什么用 `storageRev` 而不是让 S6Settings 自己在 onPageShow 重算：`S6Settings` 是 `@ComponentV2` **非 `@Entry`** 组件，
没有 `onPageShow`；而它有两个宿主（`MainPage` 的 Tab 与压栈页 `SettingsPage`），两边都能可靠拿到页面回调的只有
宿主自己。于是：S8Storage 清完写 `AppStorage.storageRev = Date.now()` → 宿主 `onPageShow` 读出来 → `@Param` 传下去 →
`@Monitor('storageRev')` 重算。

| 文件:行 | 改动 |
|---|---|
| `entryability/EntryAbility.ets:59-61` | `onCreate` 回填 `AppStorage.setOrCreate<number>('storageRev', 0)`（新增 AppStorage 键必须在这里回填） |
| `pages/MainPage.ets:36-37` | `@Local storageRev: number = 0` |
| `pages/MainPage.ets:47-51` | `onPageShow()` 里读 `storageRev`（从二级页返回时走过这里） |
| `pages/MainPage.ets:134` | `S6Settings({ storageRev: this.storageRev })` |
| `pages/MainPage.ets:150-154` | `onChange` 切到设置 Tab（index 2）时也读一次 |
| `pages/SettingsPage.ets:17,21,26` | `@Local storageRev` + `aboutToAppear` / 新增 `onPageShow` 读取 |
| `pages/SettingsPage.ets:68` | `S6Settings({ showHeader: false, storageRev: this.storageRev })` |

### 1.6 其它

| 文件:行 | 改动 |
|---|---|
| `app/entry/src/main/resources/base/profile/main_pages.json:10` | 追加 `"pages/S8Storage"`（不登记 `router.pushUrl` 会失败） |
| `app/AppScope/app.json5:5-6` | `versionCode 1503` / `versionName "0.15.3"` |
| `qa_tmp/reorder_s6.py` | 一次性重排脚本（把 `build()` 按行块搬位置，避免手抄 590 行出错）；`qa_tmp/S6Settings.before.ets` 是重排前快照，供 diff 复核 |

### 1.7 导出竞态（research §6 风险 2）

`S8Storage.exporting()` 读 `editorVM().exportState === 'running'`：
- 「导出副本」行在导出在飞时 `canAct()` 返回 false → 动作文字置灰、点了没反应；
- 「清理全部可清理项」逐项循环时**跳过** `exports/`，并在状态行写明「（导出进行中，导出副本已跳过）」。

检查放在页面层而不是 `storageService` 里，理由是服务层不该 import ViewModel（否则清理逻辑无法在没有编辑器的场景下复用）。

---

## 2. 验收证据

### 2.1 构建（`bash engine-ohos/scripts/build-hap.sh --app`，未设 `MSYS_NO_PATHCONV`）

完整日志：`qa_tmp/_build-v0153.log`（exit=0，无 ERROR 行，`BUILD SUCCESSFUL in 12 s 396 ms`）。末尾三段原文：

```
==> verify-app
11-05 09:01:24.120  INFO - Digest verify result: true, DigestAlgorithm: SHA-256
11-05 09:01:24.128  INFO - verify: Verify success
11-05 09:01:24.129  INFO - verify-app success

==> 产物
  文件                                                大小(B)  sha256   备注
  dist/LATENT-v0.15.3-arm64-unsigned.hap                 25353384  c2d71967 25M
  dist/LATENT-v0.15.3-arm64-sign.hap                     25429806  f5e29bc3 25M
  HAP 内 .spv: 41（期望 41）
  1158456  2026-11-05 09:01   libs/arm64-v8a/liblatent.so
```

编译只报 `getContext` deprecated 警告（与既有页面同样，全仓沿用），无 ArkTS 严格模式错误、无 `as any`/`typeof`/无类型对象字面量。

### 2.2 脚本检查

```
$ python engine-ohos/scripts/check-invisibles.py .
       没有不可见字符

$ python engine-ohos/scripts/check-fr-table.py
  FR 表实现位置：检查 47 个引用，问题 0 个
```

### 2.3 设置页顺序（静态证据，取代截图）

`grep -n` 输出的行号顺序即渲染顺序（卡片按源码先后渲染），见 §1.1 末尾的 21 条行号清单：
`409 导入与显示 → 496 导出 → 592 存储与清理 → 629 关于 → 658 高级与诊断`，
组内顺序 `418/442/467`、`505/533/561`、`667/696/710/724/736/771/791/819` 与需求逐条一致。

### 2.4 二级页 8 行（静态证据）

`storageService.ets:67-...` 的 `specs()` 顺序 = 页面行顺序：预览缓存 → 样张矩阵 → 导出副本 → 临时文件 →
崩溃日志 → 当前日志 → 引擎资源 → 项目数据；`note` 文案逐条对应需求（导出副本副行原文
「导出时额外保留的副本；图库写入失败时的成片也在这里」；项目数据「照片与配方，属于你的作品，不会被清理」）。

### 2.5 清缓存后编辑器不空白（代码路径证据）

清 `previews` → `S8Storage.runClear()` 调 `filmPreviewService.invalidateDiskCache()`（`:195`，清 `paths`/`failedIds`/`rev`）
→ 返回编辑器触发 `S2Editor.onPageShow`（`:634` 起，`activeTab === 0` 时 `attachFilmPreview()`）
→ `ensure()` 里 `rev !== this.rev`（rev 已被置空）走重建分支 → `findOnDisk()` 落空 → 重新排队渲染并回调 `onReady`
→ `filmPaths/framePaths` 更新 + tick → 卡片拿到新 JPEG。这条链不依赖任何"用户是否再点一次"的交互。

---

## 3. 设备状态与未取项（如实记录）

```
$ hdc list targets
[Empty]
$ hdc list targets -v
COM3  UART  Ready  unknown...  hdc
COM4  UART  Ready  unknown...  hdc
$ hdc install -r engine-ohos/dist/LATENT-v0.15.3-arm64-sign.hap
[Fail]ExecuteCommand need connect-key? please confirm a device by help info
```
（`hdc` 不在 PATH，用的是 `D:/Software/DevEco Studio/sdk/default/openharmony/toolchains/hdc.exe`。）

因此下列验收项**未取**，替代证据见括注：

1. `qa_tmp/s3-settings.jpeg`（设置页新顺序，两张滚动截图）—— 未取，替代：§2.3 行号顺序 + `qa_tmp/_build-v0153.log`。
2. `qa_tmp/s3-storage.jpeg`（二级页每行大小数字）—— 未取，替代：§2.4 `specs()` 顺序 + `quickReport`/`scanTargets` 口径一致性（同一份 `specs()` 驱动，不会两页不一致）。
3. `qa_tmp/s3-editor.jpeg`（清预览缓存后卡片不是空白）—— 未取，替代：§2.5 代码路径。
4. 安装 HAP —— 未执行，设备回来直接 `hdc install -r engine-ohos/dist/LATENT-v0.15.3-arm64-sign.hap`。

## 4. 用户 08:33 的「文字上面一大截空白」

**未量测**（无设备，取不到像素 mean/std）。只给可静态推导的数值，供设备回来后 30 秒内复核：

- 三页的内容顶边距都等于 `glassBarInset()` = `round(statusBarVp + 56)`（`components/GlassTopBar.ets:40-46`，
  `GLASS_BAR_TITLE_H = 56`，`GLASS_BAR_INSET` 兜底 92）。
- 设置页第一行文字是 `导入与显示` 小标题，其顶边 ≈ `statusBarVp + 56 + SPACE.l(16)`；首页同理为 `glassBarInset()` 后的第一张卡片。
- 也就是说「状态栏下边界 → 第一行文字」区间里，理论上只塞了玻璃条自身的 56 vp 标题槽；
  **若那 56 vp 里玻璃条标题（`设置` / `LATENT` / `市场`）确实绘制在区间中央**，观感就会有上下各约一截空白。

判定方法（设备回来后照 `qa_tmp/report-v0152.md` §3）：取该区间条带灰度 `mean/std` —— `std≈0` 且 `mean<8` = 纯黑空带（才动 `glassBarInset()`）；
有文字/有内容透出（`std` 明显 >0）= 只是玻璃条留白，**不改**。**本轮未改 `components/GlassTopBar.ets` 任何一行。**

## 5. 未做项 / 已知取舍

1. **「清理引擎内存」没有做**：PRD NFR-06 规定负片缓存不落盘，`napi_init.cpp` 只导出 10 个函数，没有清内存的出口（research §3）。
   二级页因此没有这一行 —— 设计稿的 4 个条目对应到实物是「预览缓存 / 样张矩阵 / 导出副本 / 临时文件」。
2. **不删 `latent.log`，只清空**：引擎持有 fd，删文件会写出空洞（research §6 风险 5）。行文案已写明「只能清空不能删」。
3. **`rebuildResources()` 是同步解包**（`ensureResources` 为同步 API，129 个文件 1–3 s）。为了至少让用户看到「…」，
   `runRebuild()` 先 `await` 一帧（`setTimeout 32ms`）再调用；期间 UI 会短暂无响应，已在确认文案里写「期间别退出 App」。
   若后续要彻底解决，需要把解包改成 taskpool —— 超出本次范围。
4. **`快照/替换` 未做**：`film-previews` 清理与编辑器渲染之间仍有一个极小窗口（清理瞬间正在写的那张会写回一个新文件），
   代价是多一个几十 KB 的再生文件，不影响正确性；`invalidateDiskCache()` 会让下一次 `ensure()` 再 prune 一次。
5. 截图、像素量测、真机点击验收 —— 全部等设备回来补（`hdc install -r engine-ohos/dist/LATENT-v0.15.3-arm64-sign.hap`）。
