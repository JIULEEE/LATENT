# v0.34.7 · 显影期遮罩与锁统一（报告）

> 根：`D:/12423/Documents/project/SpektraLab-oh` · 设备：`127.0.0.1:5555`（x86_64 模拟器，**无 Vulkan**）· 版本：**0.34.7 / 3407**
> 用户原话（m14616）：「现在点击进编辑界面有两个显影中的圈圈和文字，并且下面的胶片也是能切换的，和之前的那个都不能动的逻辑相冲突」
> 结论：**加载层只剩一处**（`grep -c "LoadingProgress" pages/S2Editor.ets` = **1**）；**显影期全内容锁 + 胶囊/返回逃生口 + 单点判定**；门禁全绿（arm64 `RESULT: PASS`）。

---

## §1 复现（改前）

两条独立缺陷，同一帧上互相叠加。

### 1.1 两颗圈：加载层写了两份

| 份 | 位置（改前） | 判据 |
| --- | --- | --- |
| 第 1 份 | `pages/S2Editor.ets#photoStage()` 内浮层（`LoadingProgress` + `loadingLabel()` + 进度条） | `frameReady() && renderState === 'render'` |
| 第 2 份 | `CanvasStage` 首帧分支（spinner + 文字 + 进度条）+ v0.34.3 的 `renderState === 'open'` 「读取照片」卡片 | 首帧 / `open` |

判据部分重叠 → 同一帧两份都成立 → 照片区中央**两颗圈叠在一起**、「显影中 52%」出现两遍（其中一遍被浮层的 `#5C000000` 底压暗）。
改前截图：`qa_tmp/s347-lockA.jpeg`（`正在重建负片 · 2%`，此帧尚无任何遮罩）。

### 1.2 胶片卡能切：锁的判据漏了 `open` 段

`viewmodels/EditorVM.ets:2577`：`runRebuild()` **先** `this.renderState = 'open'` + `this.progressPct = 2`，
到 `:2591` 进度 45% 才 `beginRender()`。而 v0.34.3 的 `renderingLocked()` 只判 `'render'` ⇒ **2%–44% 整段不锁**。

实测（改前）：点 Gold 卡触发重建 → 0.6 s 内点 Portra 400 卡 →
```
materials: film=kodak_portra_400 print=kodak_portra_endura
history: push shoot/胶片
render: coalesce epoch=4
```
第二条 `materials:` 就是「显影中还能换胶片」的直接证据。

---

## §2 设计推导

### 2.1 为什么 v0.34.3 把锁缩到照片区，现在又敢盖满

`qa_tmp/report-v0343-lock.md` 的结论是：v0.32 的整页锁 `HitTestMode.Block` + 判据 `renderState === 'render'`，
在模拟器（引擎初始化失败 / 渲染永不返回）下**没人把状态收回**，于是顶栏、参数区、胶囊全被吃掉——
用户原话「我怎么点击不了任何了只能点击tab其他的都点不了」。v0.34.3 的处理是**缩小锁的范围**（锁跟着 `photoStage()` 走）。

这是**绕开症状**。v0.34.3 同批还给了四条结构性兜底（本版全部保留，逐条核实仍在）：

1. `RENDER_WATCHDOG_MS = 8000` 看门狗：`render`/`open` 期间每秒比 `progressPct`，变了续期，8 s 不动 → `markFailed()`；
2. `EditorVM#beginRender()` / `#endRender(reason)` 成对且是唯一进出 `render` 的口子，`markFailed()` 内部即 `endRender('failed')`，
   `endStateFor()` 结构上不返回 `render`（`grep "renderState = "` 只剩 5 处）；
3. 任何 `catch` 都落 `markFailed()` / `markUnsupported()`（本版实测：无 Vulkan → `unsupported`；换片失败 → `failed`）；
4. 胶囊/返回是逃生口 + 遮罩只留一行提示（不承载交互）。

⇒ **锁的存活上限已被看门狗钉在 8 s，且有两条随时可用的逃生口**，所以「全内容锁」不再等于死锁风险面。
本版据此把锁从照片区恢复成**内容区整层**（`pages/S2Editor.ets:2245` 的 `if (this.renderingLocked()) this.renderingLock()`），
并给「逃生口」和「一行提示」留出明确位置（§3）。

### 2.2 单点判定

```
isDevelopingState(state) = state === 'open' || state === 'render'   // 画布视觉与页面锁共用
renderingLocked()        = isDevelopingState(vm.renderState)
interactive()            = !renderingLocked()
```

只允许三种用法：

1. **结构锁**：内容区 Stack 末位一层满屏遮罩（`zIndex(3)` + `HitTestMode.Block` + 空 `onClick`），
   盖住照片区/浮钮/信息行/参数 chip/滑杆/卡片行/缩略图行；顶栏与胶囊在该 Stack 之外，天然是逃生口。
2. **语义锁**：撤销/重做/导出要「灰掉」，统一走 `roundEnabled(kind)` 首句 `if (!this.interactive()) return false;`。
3. **画布视觉**：`CanvasStage` 用同一个 `isDevelopingState()` 决定画不画显影指示。

**禁止**再出现「各入口自己调 `tapAllowed()` 做显影判断」的散点写法——`tapAllowed()` 现在只保留 300 ms 同键节流。

### 2.3 加载层唯一

`CanvasStage#developingOverlay()`（`:284`）= 27vp `LoadingProgress`（`:286`，`DARK.accent`）+ 一行 `显影中 N%`（无百分比时 `显影中`）
+ 一条 120×2vp 进度条，挂在画布 Stack 末位（`:483`），条件 `isDevelopingState()`——`open` 与 `render` 共用同一份。
分屏层与 `splitBar()` 在显影期**不画**（`:359`、`:387`）：改前 46% 时白色分屏圆钮正压在「显影中」三个字上，也就是用户截图里「被另一层压暗」的来源。

---

## §3 改动行号（`app/entry/src/main/ets/pages/S2Editor.ets`）

| 行 | 内容 |
| --- | --- |
| `:194` | 新增 `function isDevelopingState(state: string): boolean` |
| `:284`–`:303` | 新增 `CanvasStage#developingOverlay()`（唯一 `LoadingProgress` 在 `:286`） |
| `:353` | 注释：显影中的画由 `developingOverlay()` 承担，首帧分支不再画 |
| `:359` / `:387` | 分屏层与「原图/成品」标签加 `!isDevelopingState(...)` |
| `:483`–`:494` | `if (isDevelopingState(this.vm.renderState)) { … this.developingOverlay() … }`，画布 Stack 末位 |
| `:1598` | `roundEnabled(kind)` 首句 `if (!this.interactive()) return false;`（撤销/重做/导出） |
| `:1626` | `renderingLocked()` = `isDevelopingState(...)`（doc 写明四条兜底并引用 `report-v0343-lock.md`） |
| `:1636` | 新增 `interactive()` |
| `:1641` | `tapAllowed()` doc：显影期判据不在这里 |
| `:1810` | `photoStage()` 注释：显影期不再叠第二层浮层/锁 |
| `:2245` | `build()` 内容区 Stack 末尾 `if (this.renderingLocked()) { this.renderingLock() }` |
| `:4143` | `renderingLock()` 改纯遮罩：一行 `显影中，完成后可继续调整` + `zIndex(3)` + `HitTestMode.Block`，**无** `LoadingProgress` |
| 删除 | `photoStage()` 的 v0.32 照片浮层、`loadingLabel()`、`renderState === 'open'` 的「读取照片」分支 |

`app/AppScope/app.json5`：`versionCode 3406 → 3407`、`versionName "0.34.6" → "0.34.7"`。

`grep -c "LoadingProgress" app/entry/src/main/ets/pages/S2Editor.ets` → **1**。
唯一位置的归属：`CanvasStage#developingOverlay()`，只在 `renderState ∈ {open, render}`（显影中）时渲染；
`unsupported` / `failed` / 就绪三态都不走这个 builder，因此**三态各自都没有 LoadingProgress、也没有「显影中」字样**。

---

## §4 模拟器证据（五项）

环境：`--ps mockRender true`（`MOCK_REBUILD_MS=1800`、`MOCK_REPRINT_MS=348`），`hdc install -r engine-ohos/dist/LATENT-v0.34.7-x86_64-sign.hap`。
坐标（1276×2848）：返回 `(122,241)`、撤销 `(803,241)`、胶片卡 Portra 400/160/Gold 200 中心 y=2330（x=287/665/1043）、
胶囊 胶片`(186,2663)`/印相`(412,2663)`/前期`(638,2663)`/边框`(864,2663)`/相纸`(1090,2663)`、照片中心 `(638,1140)`。

### 4.1 进入瞬间只有一颗圈一行字

- 截图 `qa_tmp/s347-enter-fixed.jpeg`（3%）、`qa_tmp/s347-enter2.jpeg`（45%）、`qa_tmp/s347-T1-during.jpeg`（48%）：
  照片区中央**一颗**琥珀色圈 + `显影中 N%` + 一条进度条；顶部一行 `显影中，完成后可继续调整`；无第二颗圈、无重复文字。
- `uitest dumpLayout`（显影期，`qa_tmp/v347_during.json`）：
  - `LoadingProgress` 节点数 = **1**，bounds `[591,1041][686,1136]`；
  - 「显影中」文本 = 2 条且语义不同：指示器 `显影中 48%` `[532,1164][744,1209]`、遮罩提示 `显影中，完成后可继续调整` `[372,374][905,447]`；
  - 遮罩节点：`Column [0,346][1276,2575]`（`zIndex` 3 / `HitTestMode.Block`），顶栏 `[0,137][1276,346]` 与胶囊 `[73,2579][299,2697]` 都在其外。

### 4.2 显影期点「胶片卡 / 撤销 / 照片」→ 全部无状态变化

一次窗口内连点（`mark` 取日志行数，只列新增行）：
```
uitest uiInput click 1043 2330     # Gold 200 卡（触发重建）
uitest uiInput click 665 2330      # Portra 160 卡（锁内）
uitest uiInput click 803 241       # 撤销（锁内）
uitest uiInput click 638 1140      # 照片中心（锁内，不能进全屏）
--- 新增日志
[71588] materials: film=kodak_gold_200 print=kodak_portra_endura
[71605] history: push shoot/胶片 depth=3
[74520] render: end full -> full
```
只有**触发重建的那一次**有业务行；锁内三连点零新增，也没有 `coalesce`、没有进全屏。
另一轮（单点胶片卡，`sleep 0.2` 后点 Portra 160）：新增行只有 `materials: film=kodak_gold_200` + `history: push shoot/胶片` + `render: end full -> full`。

### 4.3 显影期点「参数 chip」→ 无变化

重置到「颗粒」chip → 点 Toggle（`grain_active`）触发重建 → `sleep 1.0`（深在显影期）→ 点「光晕量」chip → 2 s 后复查 dump：
活动参数行仍是 `颗粒`，`正在重建负片` 行消失、`LoadingProgress` = 0；新增日志只有
```
[265737] set_params: {"grain_active":true} keys=shoot mock=1
[267963] render: end full -> full
[267966] history: push shoot/前期 depth=9
```
（`组` 的切换生效的是**触发渲染的那一次** toggle，chip 那一击被遮罩吃掉。）

### 4.4 显影结束后同样四项 → 有变化

```
[T2] uitest uiInput click 665 2330   → [91527] materials: film=kodak_portra_160 print=kodak_portra_endura
     uitest uiInput click 803 241    → [94683] undo: request stack=4
                                       [94695] undo: shoot 胶片
[解锁后]   click 665 2330             → [339893] materials: film=kodak_portra_160 print=kodak_portra_endura
```
即：胶片卡切换 → `materials: film=` 变化；撤销 → `undo: request` + `undo: shoot 胶片`；卡片选中态与 `history depth` 同步推进。

### 4.5 逃生口：显影期胶囊可点、返回可用

- 显影期（`显影中 55%` + 遮罩在）点「印相」胶囊 `(412,2663)` → dump（`qa_tmp/v347_escape.json`）里印相 chip `曝光` / `M 滤镜` 已出现，
  同时 `LoadingProgress=1`、两条「显影中」文本仍在 ⇒ 页签切换生效、锁不拦胶囊。
- 显影期（`materials: film=kodak_portra_160` 起渲染后 0.5 s）点返回 `(122,241)` → 1.5 s 后 dump 已在首页（`Text '潜影' [56,148][239,255]`），
  日志出现 `project: stale job=18 dropped` ×2，进程存活、再次进入编辑器正常 ⇒ **显影中返回不卡死**。截图 `qa_tmp/s347-back-during.jpeg`。

---

## §5 unsupported 态（无 Vulkan，mock 关）

模拟渲染是**持久化 preference**：`--ps mockRender false` 无效（`entryability/EntryAbility.ets:119-128` 的 `applyDebugFlags()` 只认 `true|'true'|1|'1'`）。
本版测试时删除了 `/data/app/el2/100/base/com.latentfilm.app/haps/latent/preferences/latent_debug`（原内容含 `mock_render=true`、`experimental_ui=true`），
冷启动后引擎创建失败：

```
resources: /data/storage/el2/base/haps/latent/files/spk files=132 copied=true ms=545
spk_engine_create: FAILED stage=create error=Vulkan math probe differs from exact product residual at index 36 (got 1.40129846e-45, want 4.16564944e-07)
```

界面（`qa_tmp/s347-unsupported.jpeg`、dump `qa_tmp/v347_unsupported.json`）：

- `LoadingProgress` = **0**、「显影中」**零处**；
- 照片区给明确态：「当前设备不支持引擎渲染」+ 诊断行 `缺少 Vulkan · Vulkan math probe differs …` + 逃生文案「设置 › 调试 › 模拟渲染（仅调试）」；
- **交互全可用**（与锁无关）：
  - 点 Portra 160 卡 → `materials: film=kodak_portra_160 print=kodak_portra_endura` + `history: push shoot/胶片 depth=1`，
    随后 `render: end failed -> failed` + `render: FAILED 引擎不可用 …`（失败**成对收尾**，不残留 `open`/`render`）；
  - 点撤销 `(803,241)` → `undo: request stack=1` + `undo: shoot 胶片`；
  - 点「前期」胶囊 → 页签切换；点 chip → 活动参数变成 `光晕量`；
  - 失败后卡片文案变「设备 GPU 精度不达标 / 这台设备的 Vulkan 实现无法跑本引擎，请换机测试」+ 状态行「重建失败 · 设备 GPU 精度不达标」——**仍无「显影中」**。

⚠️ 现象记录：首次进编辑器是 `unsupported` 卡片，一旦用户改材料就落 `failed` 卡片（`runRebuild` 的 catch → `markFailed()`）。
两者都不显示「显影中」、都不锁交互；是否要把「引擎不可用」在失败态里保持 `unsupported` 文案，留给下一版取舍（§7）。

---

## §6 门禁

| 项 | 命令 | 结果 |
| --- | --- | --- |
| x86_64 构建 | `bash engine-ohos/scripts/build-hap.sh --app --abi x86_64 --rebuild-engine` | **EXIT 0**，`BUILD SUCCESSFUL`，`.spv 44/44`（`qa_tmp/build0347-x86.log`、`-x86c.log`） |
| arm64 构建 | `bash engine-ohos/scripts/build-hap.sh --app --abi arm64 --rebuild-engine` | **EXIT 0**，`dist/LATENT-v0.34.7-arm64-sign.hap` **27,251,536 B**（sha256 `df752d35`），`libs/arm64-v8a/liblatent.so` 1,396,288 B（`qa_tmp/build0347-arm64.log`） |
| 发布校验 | `bash engine-ohos/scripts/verify-release.sh $PWD/engine-ohos/dist/LATENT-v0.34.7-arm64-sign.hap` | **RESULT: PASS**（`versionCode 3407`、权限 5/5、含 arm64-v8a、4 个 `spk_*` 符号、胶片 27/27 · 相纸 7/7 · 相框 10、封面对齐、`源码与文档无不可见字符`、`FR 对照表实现位置可解析`、验签通过） |
| 不可见字符 | `python engine-ohos/scripts/check-invisibles.py .` | `没有不可见字符`，**exit 0** |
| FR 表 | `python engine-ohos/scripts/check-fr-table.py` | `检查 103 个引用，问题 0 个`，**exit 0** |
| 文档 | FR-102 改写（全内容锁 + 胶囊逃生口 + 单点判定）、新建 `doc/05-开发文档/96-显影期交互锁与加载层统一.md`、`doc/00` 版本行 → v0.34.7 | 已落 |

编译期还有一条**改动前就存在**的告警：`S2Editor.ets:1860:3 Duplicate '@Builder' decorators for method are not allowed`（旧日志同样 1 条，本版未处理）。

---

## §7 未验证 / 已知边角

1. **真机完全未验**：本机 `hdc list targets` 只有模拟器 `127.0.0.1:5555`。8 s 看门狗的**真实时长**、真机手势边界（阴影/长按菜单是否穿透遮罩）、
   以及「显影中返回」在 native 持锁 1–2 s 时的表现，都要上真机。
2. **参数改动 → `beginRender()` 之间约 0.2–0.4 s 的窗口不锁**：`set_params` 之后、`runRebuild` 把状态置 `open` 之前，
   点击仍会落到参数上（实测：延时仅 ~0.25 s 时 chip 从「颗粒」变「光晕提升」；延时 1.0 s 时同样点击被拦住）。
   这段时间界面**没有任何「显影中」提示**，与用户投诉的语义（显示了显影中却能动）不同，故本版不改判据；
   若要收紧，需给 `EditorVM` 加「已排期待重建」标志并并入 `isDevelopingState()`。
3. **两处偶发观察未深究**：①某些连点场景 `render: end full -> full` 会紧邻出现两条（疑似重印路径双收尾），未见状态异常；
   ②无 Vulkan 下「改材料后由 `unsupported` 变 `failed`」（§5 末），文案取舍待定。
4. **本版测试环境变动**：为关掉 mock 删除了 `latent_debug` preference，`experimental_ui=true` 与 24MP 开关同时被清（不影响本次结论）。
5. 印相层的快捷键/滑杆用的是**重印**（348 ms）路径，窗口太短，不适合当锁的验证对象——§4 的锁证据全部来自冷渲染（1800 ms）。
