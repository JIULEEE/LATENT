# v0.34.1 审查问题修复报告（LATENT / 潜影）

- 输入：`qa_tmp/review-v0340.md`（只读审查，1 blocker + 3 major + 12 minor）
- 版本：`app/AppScope/app.json5` → `versionCode 3401` / `versionName 0.34.1`
- 构建：`bash engine-ohos/scripts/build-hap.sh --app` → `engine-ohos/dist/LATENT-v0.34.1-arm64-sign.hap`
- 限制遵守：未改 `engine-ohos/upstream/**`、`components/GlassTopBar.ets`、`components/EdgeFade.ets`、`model/editorGuide.ets`、`model/marketData.ets`；参数区 84vp / 胶囊 57vp 口径 / `glassBarInset()` 103·64 / 分屏钮 34vp / 胶片卡 100vp / 卡片行无空带 全部零改动（见 §7 门禁）。

---

## §1 B1（blocker）`pushPrintCommit` 缺渲染收尾 → `renderState` 滞留 `'render'`

- 文件：`app/entry/src/main/ets/viewmodels/EditorVM.ets`（原 `:1355-1359`）

改前：
```ts
const rendered = await this.renderLive(true, job);
if (this.dropStale(job)) return false;
this.dirty = !rendered;
this.scheduleRecipeSave();
```
改后：
```ts
const rendered = await this.renderLive(true, job);
this.stopCreep();                       // 先停 creep 再判超车（§6-④ 的 140 ms 空转）
if (this.dropStale(job)) return false;
if (rendered) {
  this.progressPct = 100; this.markRendered();
  this.renderState = 'full'; this.frameState = 'done';   // 与 pushShootCommit :1712-1719 同构
}
```

**根因一句话**：`renderLive()` 只在 `report.reprint === 1` / mock 的 `useReprint` 分支里把状态收回 `'full'`（`:2660-2663`、`:2631`）；改印相参数触发引擎回 `invalidated:'shoot'` → `liveReady=false` → `renderLive(true, …)` 走冷分支 → `reprint=0` → **print 路径没有任何人收尾**，而 shoot 路径（`pushShootCommit`）早已补了同一块收尾——所以 `renderingLocked()`（`pages/S2Editor.ets:1531`）永真、`:2190-2192` 的全屏 `HitTestMode.Block` 上锁层永不摘、20 处 `tapAllowed()` 全拒。

核对清单（按任务书要求逐项确认）：`progressPct=100` ✅、`markRendered()`（内含 `frameReady`/`frameDetail` 收尾）✅、`frameState='done'` ✅、`stopCreep()` ✅、与 `:1712-1719` 的顺序完全一致（`stopCreep` → `dropStale` → 收尾块 → `dirty` → `scheduleRecipeSave`）。

---

## §2 M1（major）单飞闸门被 `ownerJob > 0` 旁路 + `finally` 提前收闸

- 文件：`app/entry/src/main/ets/model/renderLifecycle.ets`（原 `:47`）
- 文件：`app/entry/src/main/ets/viewmodels/EditorVM.ets`（原 `:2373-2394`）

改前（闸门本体）：
```ts
export function shouldCoalesce(inFlight: boolean, ownerJob: number): boolean {
  return inFlight && ownerJob <= 0;
}
```
改后：
```ts
export function shouldCoalesce(inFlight: boolean, ownerJob: number = 0): boolean {
  return inFlight;   // 同 owner 也不可并发：ownerJob 只决定补跑用哪个 job 号
}
```

改前（链）：
```ts
if (shouldCoalesce(this.rebuildInFlight, ownerJob)) { this.rebuildPending = true; return; }
this.rebuildInFlight = true;
...
} finally { this.rebuildInFlight = false; }
```
改后：
```ts
if (shouldCoalesce(this.rebuildInFlight, ownerJob)) {
  this.rebuildPending = true;
  if (ownerJob > 0) this.rebuildPendingJob = ownerJob;   // 页面级打开不能被悄悄作废
  return;
}
const chain = ++this.rebuildChain;
this.rebuildInFlight = true;
...
} finally {
  if (this.rebuildChain === chain) {          // 只有真正的链尾才收闸
    this.rebuildInFlight = false; this.rebuildPendingJob = 0;
  }
}
```

链尾补跑改用记下的 job（`for(;;)` 循环里 `job = this.rebuildPendingJob; this.rebuildPendingJob = 0;`），因此 `beginOpen`/`boot` 的 `dropStale(bootJob)` 保护仍然成立——页面级打开只是被**延后到链尾**，不再并发。

**根因一句话**：闸门把「页面级打开」写成特权分支，而 `pushPrintCommit` 的 `!sessionOpen` 分支带着刚领的 `job`（`:1332`）进来，于是判为「页面级」直接开第二条链；两条链各持一份 16bit native 缓冲，且先跑完的那条的 `finally` 无条件把闸门清成 `false`，闸门就此彻底失真（下一条请求又能插进来）。

同型调用点：`:1056`（`boot`）、`:1083`（`bootMock`）、`:1337`（`pushPrintCommit` 的 `!sessionOpen` 分支）——三处现在全部走合并 + 链尾补跑。

单测（`engine-ohos/tests/arkts/renderLifecycle.test.mjs`，§2 组）新增：
- `链在跑 + 页面级打开（ownerJob=42）→ 仍然只记 pending（同 owner 也不可并发）`
- `链在跑 + 任意 ownerJob → 一律合并（1..5 逐个查）`
- `ownerJob 默认 0：单飞判定与不传参一致`

---

## §3 M2（major）发布门禁权限段 fail-open

- 文件：`engine-ohos/scripts/verify-release.sh`（原 `:85-149`）

改前：
```bash
PERM_LINES=$(python - "${MOD}" "${ROOT}" <<'PY' ... PY )   # 抛错 → 空串
PERM_N=0
while ... done <<< "${PERM_LINES}"
if [[ "${PERM_N}" -eq 0 ]]; then note "requestPermissions 0 项（无系统权限…）"
```
改后：
```bash
perm_report() { PYTHONIOENCODING=utf-8 python - "$1" "${ROOT}" <<'PY' ... PY }   # 失败 → 非 0
perm_report_selftest                     # 坏输入必须报错、空数组必须放行（5 例）
PERM_OUT=$(perm_report "${MOD}"); PERM_RC=$?
if [[ "${PERM_RC}" -ne 0 || -z "${PERM_OUT}" ]]; then
  bad "权限段解析失败（rc=${PERM_RC}）：module.json 缺 module / requestPermissions 不是数组 / JSON 损坏"
else ... while ... done <<< "${PERM_OUT}" ...
```
解析器现在先打一行成功标志 `A\t<项数>\t`，再打 `P`/`T` 行；Python 侧显式拒绝三种坏输入（`module` 不是对象、`requestPermissions` 不是数组、JSON 损坏）→ 非 0 退出。bash 侧再加两道闸：缺 `A` 行 → `bad`；`A` 声明项数 ≠ 实际 `P` 行数 → `bad`；出现无法识别的行 → `bad`。零权限仍然只是 `note`，但**只有解析成功**时才可能走到那里。

**根因一句话**：`set -uo pipefail` 没有 `-e`，解析器抛错只让 `PERM_LINES` 变空，而「空」与「真的没声明权限」共用同一条 `note` 出口 → 白名单门禁用「零权限」语义把失败模式放行了。

自检证据（对新 HAP 实跑，见 §7）：`ok 权限解析自检 5/5（坏输入 3 个报错 · 空数组/单项放行）`。

---

## §4 M3（major）显影中二次返回：`closeSession` 撞 native 全局锁，1–2 s 无反馈

- 文件：`app/entry/src/main/ets/pages/S2Editor.ets`（原 `:727-745`、`:766-776`）
- 文件：`app/entry/src/main/ets/viewmodels/EditorVM.ets`（新增 `inflightRender` / `renderInFlight` / `waitRenderSettled`）

改前：
```ts
private leaveEditor(): void {
  if (this.leaving) return;
  this.leaving = true;
  this.vm.closeSession().then(() => { router.back(); })...
```
改后：
```ts
private leaveEditor(): void {
  if (this.leaving) return;
  this.leaving = true;
  if (this.vm.renderInFlight) {                       // cancelRender 已复位状态，但 native 还在跑
    promptAction.showToast({ message: '正在停止显影…', duration: 1500 });
    this.vm.waitRenderSettled().then(() => this.finishLeave()).catch(() => this.finishLeave());
    return;
  }
  this.finishLeave();                                 // finishLeave = closeSession → router.back()
```
VM 侧配套（`renderLive` 真渲染分支）：
```ts
const running = renderSession(this.token, 'live', useReprint, this.logPath);
this.inflightRender = running;
try { report = await running; } finally { if (this.inflightRender === running) this.inflightRender = null; }
```
```ts
get renderInFlight(): boolean { return this.inflightRender !== null; }
async waitRenderSettled(timeoutMs: number = 4000): Promise<void> {
  const running = this.inflightRender;
  if (running === null) return;
  await Promise.race([running.then(() => {}, () => {}), delay(timeoutMs)]);
}
```
`closeSession()` 开头也 `await this.waitRenderSettled()`，作为所有离场路径（返回键、`aboutToDisappear`）的总兜底；4 s 超时后照常 close（native 侧 `g_mu` 仍串行化，只放弃等待）。

注释更新：原 `:727-730`「原生层会对已关闭的 session 渲染（真机上是崩溃风险）」改为——导出中照样拒绝离开（在途导出持 token、遮罩/定时器会变僵尸），但**不会崩**：`app/entry/src/main/cpp/napi_init.cpp:44` 的 `g_mu` 把 render/close 串行化，代价是排队（1–2 s）。

**根因一句话**：`cancelRender()` 只 bump `jobSeq`/`epoch`、复位 JS 状态，taskpool 上的 `latent.render` 仍持 `g_mu`，`closeSession` 只能排在它后面，而页面此时 `leaving=true`、无 spinner 无 toast → 用户看到的是「按了没反应」。

---

## §5 M4（major）说明页六组共用一个滚动闸门 → 边界触感串组

- 文件：`app/entry/src/main/ets/pages/EditorGuidePage.ets`（原 `:128`、`:559-566`、`:621-626`）

改前：
```ts
private scrolledGuide: boolean = false;
.onScrollStart(() => { this.scrolledGuide = true })
.onReachStart(() => { if (this.scrolledGuide) hapticBoundary() })
.onReachEnd(() => { if (this.scrolledGuide) hapticBoundary() })
```
改后：
```ts
private scrolledGuide: boolean[] = [];
.onScrollStart(() => { this.scrolledGuide[index] = true })
.onReachStart(() => { if (this.scrolledGuide[index] === true) hapticBoundary() })
.onReachEnd(() => { if (this.scrolledGuide[index] === true) hapticBoundary() })
```

滑页触感（§6-①，与 M4 合并）改前：
```ts
.onChange((index: number) => { this.groupIndex = index; })
```
改后：
```ts
.onChange((index: number) => { this.selectGroup(index); })   // 与 chip 点击同一入口 → 发 hapticTick
```
`pickGroup()` 拆成两层：`pickGroup = selectGroup + syncChipScroll`（chip 点击要滚 chip），`selectGroup = groupIndex + hapticTick`（不滚，滑页路径仍由 `onAnimationEnd` 在动画结束后滚，避免 chip 行抖动）。`index === groupIndex` 的早退保证 chip 点击（`.index` 回写触发 `onChange`）不会双发触感。

**根因一句话**：`scrolledGuide` 是页面级单例 bool，任何一组滑过一次就永久为真；而 `onReachStart`/`onReachEnd` 在 List **首帧布局**时也会回调 → 切到内容短、根本不用滚的组时也各振一次（Swiper 6 页同时构建），用户会误以为滚到了边界。

---

## §6 次要项

### ① 滑页无触感（与 §5 合并）
见 §5：`onChange` 现在经 `selectGroup()`，与 `:225` 注释「chip 点击与 Swiper 滑页都汇到这里」一致（原注释与代码矛盾的记录见 `review-v0340.md` §6-3）。

### ② `model/renderLifecycle.ets:52 commitDelayMs` 死代码 → **删除**
改前：
```ts
/** 松手后的提交延时；拖动中返回 -1 表示「这一下不提交」。 */
export function commitDelayMs(dragging: boolean): number { return dragging ? -1 : DEBOUNCE_MS; }
```
改后：**整段删除**（`grep -rn commitDelayMs` 全仓只剩定义本身，没有任何调用点；保留会让人以为「拖动中不提交」已经生效）。单测同步改为断言它不存在：`ok('commitDelayMs 死代码已删（提交延时只由 DEBOUNCE_MS 一个口径定义）', () => assert.equal(R.commitDelayMs, undefined))`，并保留 `DEBOUNCE_MS ≥ 180 / ≤ 400` 两条阈值断言。回读 `ets/modules.abc`：`commitDelayMs` 命中 **0**。

### ③ `services/haptics.ets:94` `flush()` 未 catch
改前：`prefs.flush();` → 改后：`prefs.flush().catch(() => {});`（与本文件其它地方一致，落盘失败不再变成 unhandled rejection）。

### ④ 超车后遗留 140 ms 空转 interval
改前：
```ts
const rendered = await this.renderLive(false, job);
if (this.dropStale(job)) return false;     // ← 超车先返回，stopCreep 在下一行，永远走不到
this.stopCreep();
```
改后（`pushShootCommit`）：
```ts
const rendered = await this.renderLive(false, job);
this.stopCreep();                          // 先停，再判
if (this.dropStale(job)) return false;
```
另外 `renderLive()` 内三处早退（mock 超车、真渲染超车、catch 里的 `dropStale`）都补了 `this.stopCreep()`；`supersededByNewer()` 本来就会停，未改。B1 补的 print 路径收尾同样先 `stopCreep()`。

### ⑤ `EditorVM.ets replaceImage()` 无调用点 → **保留 + 加注释**（二选一的依据）
保留，理由落在注释里：`doc/03-PRD` 的 FR-24 只禁「编辑器内的换图控件」，而**图库分享热启动换图仍在计划内**（`doc/05-开发文档/11-真机测试清单.md:555`：「已在后台时再从图库分享 → 应回到已有实例并换图，日志 warm=1」），入口是 `entryability/EntryAbility.ets:112 onNewWant()`（现在只打日志、尚未接线）。这条清理逻辑（关旧会话 + `disposePrepared()` 还 24 MP×3×4 B 旧缓冲）正是那条路径要用的；注释同时写明「若最终不做热启动换图，连同本条注释一起删」。没有选择删除，是因为删掉会让那条已被列入测试清单的能力在接线时重复实现一遍释放逻辑（易漏 `disposePrepared`）。

---

## §7 门禁

全部针对新包 `engine-ohos/dist/LATENT-v0.34.1-arm64-sign.hap`（27,194,823 B / sha256 `c3b6012cbfbda333d6aeba5bbc5d724744c1d1052fb7f11ee3cfbb8d881b5af7`；未签名 `LATENT-v0.34.1-arm64-unsigned.hap` 27,072,727 B / `929cd616d0a46e00049238b64ca3db57df7528af82f6c01351a5200101644161`）。

| 门禁 | 结果 |
|---|---|
| `bash engine-ohos/scripts/build-hap.sh --app` | **RC=0**，`BUILD SUCCESSFUL in 18 s 595 ms`，HAP 内 `.spv` 44/44 与 `build-verify/arm64` 逐字节相同（`sync-shaders.sh` 已接进构建） |
| `bash engine-ohos/tests/arkts/run.sh` | **RC=0，PASS 30/30**（含 M1 新增三条 + M2 无关；`commitDelayMs` 改为断言不存在） |
| `bash engine-ohos/scripts/verify-release.sh engine-ohos/dist/LATENT-v0.34.1-arm64-sign.hap` | **RC=0，RESULT: PASS** |
| `python engine-ohos/scripts/check-invisibles.py .` | **PASS**（`没有不可见字符`） |
| `python engine-ohos/scripts/check-fr-table.py` | **PASS**（`检查 102 个引用，问题 0 个`） |
| `python engine-ohos/scripts/check-market-data.py` | **PASS**（胶片 27/27、相纸 7/7、相框 10/10） |
| `python engine-ohos/scripts/gen-market-data.py --check` | **PASS**（`marketData.ets` 与 `design/10-材料市场-数据.json` 同步） |

`verify-release.sh` 逐项（32 行 `ok`，无 `bad`/`note` 未解项）：

```
  ok   SPIR-V 44 个（与 build-verify 一致）
  ok   profiles 34 个（≥34）· 字体 5 个（≥5）· 光谱 blob 9450196 B
  ok   versionName 0.34.1（与 app.json5 一致）· versionCode 3401 · bundleName com.latentfilm.app
  ok   权限解析自检 5/5（坏输入 3 个报错 · 空数组/单项放行）        ← M2 新增自检
  ok   权限 ohos.permission.DETECT_GESTURE：system_grant / normal
  ok   权限 ohos.permission.VIBRATE：system_grant / normal
       requestPermissions 2 项（白名单上限 2 项，逐项见上）        ← 不再因「非零权限」判红
  ok   源码无运行期权限申请
  ok   含 arm64-v8a · 符号 spk_overscan_canvas / spk_overscan_light / spk_mask_reduce / spk_scene_latitude
       covers: 胶片 27/27 · 相纸 7/7 · 相框 10 · profiles 胶片 27/27 有对应 json
  ok   材料封面图齐全（film/paper/frame 三个模板各 27/7/10 命中，$rawfile 引用 6 个无匹配 0）
  ok   rawfile 引用齐全 · 源码与文档无不可见字符 · FR 对照表实现位置可解析
  ok   签名验签通过（hap-sign-tool verify-app）
       profile type=debug bundle=com.latentfilm.app acls=0 项
  ok   带签名且证书链可验（LATENT-v0.34.1-arm64-sign.hap）
RESULT: PASS
```

`modules.abc`（1,724,428 B，v0.34.0 是 1,721,364 B，+3,064 B）符号回读：

| 符号 | 次数 | 归属 |
|---|---|---|
| `rebuildPendingJob` | 1 | M1 |
| `rebuildChain` | 1 | M1 |
| `shouldCoalesce` | 2 | M1 |
| `inflightRender` | 1 | M3 |
| `renderInFlight` | 2 | M3 |
| `waitRenderSettled` | 2 | M3 |
| `finishLeave` | 2 | M3 |
| `selectGroup` | 2 | M4 ① |
| `scrolledGuide` | 1 | M4 |
| `hapticTick` / `hapticBoundary` | 2 / 2 | M4 ① |
| `正在停止显影` | 1 | M3 toast 文案 |
| `commitDelayMs` | **0** | §6-② 已删 |

未回退核对（禁止改的四个文件 + 五条视觉数字）：`git` 不可用（仓库无 `.git`），改以「本轮一次 `edit` 也没发到这四个文件」+ 门禁证据替代：`components/GlassTopBar.ets` / `components/EdgeFade.ets` / `model/editorGuide.ets` / `model/marketData.ets` 本轮零写入（`gen-market-data.py --check` 过，`marketData.ets` 未被重写）；`FR 对照表` 里 FR-92 记的 `FILM_CARD_W = 100`、FR-97 的 `CHIP_SCRIM_H = 60`、`DECK_PARAMS_H = 84`、`glassBarInset()` 103/64、分屏钮 34vp 均无涉及行被改。

---

## §8 未验证

1. **B1 的真机观感**：宿主/模拟器只能证明「`renderState` 一定会写回 `'full'`」（代码路径唯一、单测不可达 ArkTS 状态机），`renderingLocked()` 是否与解锁同步摘掉遮罩、遮罩淡出是否还有一帧残影，只能真机看。
2. **M1 的时序**：单测覆盖的是闸门函数与「链号相同才收闸」的判定，不是真并发。真机上「改参数 + 立刻换片」两条链的真实交错、以及 `rebuildPendingJob` 补跑是否会多用掉一次 16bit 缓冲（内存峰值），未验证。
3. **M2 的自检只覆盖解析器**：`perm_report_selftest()` 喂的是手写 JSON 片段，不是真 HAP 里被篡改过的 `module.json`；「真 HAP 权限段损坏」这条路径靠的是同一个函数 + `bad` 分支，逻辑上闭合但没端到端跑过。
4. **M3 是否真的「1–2 s → <200 ms」无卡**：`cancelRender` 只作废 JS 任务，native `render` 仍要把当前带跑完（45 MP 一次显影 1–2 s），`waitRenderSettled(4000)` 只是**把等待变成有反馈的等待**，不是真取消；真机上 `g_mu` 的持锁时长、toast 与 `router.back()` 的先后、4 s 超时后 close 会不会与 render 抢锁（不会崩，但会不会再顿一下）都未验证。
5. **M4 的「每组一次」**：`scrolledGuide[index]` 与 `onReachStart` 首帧布局回调的关系是 `ArkUI` 运行时行为，宿主测不了；`onChange → selectGroup → hapticTick` 与 chip 点击（`.index` 回写触发 `onChange`）是否真的不双发，也要真机听。
6. **触感六类仍缺三类**：`HapticFeedback` 枚举只有 `EFFECT_SOFT/HARD/SHARP`，「长按 / 成功 / 失败」在 API 24 没有独立预设，本版未扩（FR-99 仍记 🟡）。
7. **`replaceImage()` 保留的决定**依赖「热启动换图仍要做」这个计划；如果产品最终砍掉，这条注释与函数要一起删（见 §6-⑤）。
8. **未跑**：`engine-ohos/tests/stress/run_all.sh`（本轮没碰引擎与 Vulkan 路径，且耗时 64 s + 需 GPU）、x86_64 出包（按惯例只出 arm64）、提审口径 `verify-release.sh --submit`（无 AGC 证书）。
9. **`doc/00` 里 v0.34.0 那两条 FAIL 的收尾**（权限白名单改逐项核对、市场 JSON 重生成）不在本轮允许改动范围内，未做审计，只在本轮门禁里确认它们现在都过了。

---

## 摘要

1. 版本 **0.34.1 / 3401**，包 `LATENT-v0.34.1-arm64-sign.hap` 27,194,823 B / sha256 `c3b6012c…`。
2. **B1 已修**：`pushPrintCommit` 收尾补 `renderState='full'`+`frameState='done'`+`progressPct=100`+`markRendered()`，与 `pushShootCommit` 同构——改相纸参数不再锁死编辑页。
3. **M1 已修**：`shouldCoalesce` 去掉 `ownerJob<=0` 特权（同 owner 也不并发）+ `rebuildChain` 链尾判定 + `rebuildPendingJob` 延后不丢。
4. **M2 已修**：`perm_report()` 解析失败/项数不符/无法识别行一律 `bad`，并加 5 例自检（门禁实跑 `5/5`）。
5. **M3 已修**：渲染中返回先 toast「正在停止显影…」再 `waitRenderSettled(4000)`，`closeSession()` 兜底等待；过期「崩溃风险」注释已改。
6. **M4 已修**：`scrolledGuide` 改按组索引，Swiper 滑页经 `selectGroup()` 补 `hapticTick()`。
7. 次要五项全部完成：删 `commitDelayMs`、`flush()` 补 catch、超车即 `stopCreep()`、`replaceImage()` 保留并注明依据。
8. 单测 **PASS 30/30**（新增「同 owner 不可并发」三条）；构建 **BUILD SUCCESSFUL**，`.spv` 44/44。
9. 门禁**全部 PASS**：`verify-release`（新 HAP）/`check-invisibles`/`check-fr-table`(102 引用 0 问题)/`check-market-data`/`gen-market-data --check`。
10. `modules.abc` 回读新符号全在（`waitRenderSettled`2/`renderInFlight`2/`selectGroup`2/`rebuildChain`1），`commitDelayMs` **0**。
11. `45-FR实现对照表.md`：FR-99 补 v0.34.1 两处接入缺陷，新增 **FR-100**（渲染状态收敛与门禁 fail-open 修复），FR-98 实现位置里去掉已删的 `#commitDelayMs`。
12. `doc/00` 版本行/交付包/v0.34.1 变更条已更新。
13. 未验证集中在真机（摘锁时机、返回卡顿实测、每组触感只振一次）与「取消不是真取消」，见 §8。
14. 本轮**零新增权限、零引擎改动**，禁止改的四个文件与五条视觉规格零触碰。
