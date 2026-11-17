# v0.28.0 实现报告：色彩空间可切换 + 切档自动重建

创建：2026-11-05　维护：实现子代理　状态：**已完成（真机项未验证）**

目标（用户原话）：**「色彩空间怎么不能切换了，换成 rgb 之后怎么图片这么红了」**

根因（定论见 `qa_tmp/report-colorspace.md`，本版不再复述调研）：

1. **不能切换 = 回归**：设置行丢了 `.onClick`（旧快照 `qa_tmp/S6Settings.before.ets:652-654` 有
   `this.cycleInputSpace()`），`cycleInputSpace()` 全仓零调用点，成了死代码。
2. **很红 = 档位停在宽色域**：数据其实是 sRGB，但按所选色域做 RGB→XYZ
   （`engine-ohos/upstream/engine/src/core/hanatos.cpp:203-210` `tc_b_matrix` →
   `pipeline.cpp:208-214`），纯红线性 R 被抬到 2.03 后顶死、肤色 R 加 G 减，灰轴不动。
3. **即使能切也不生效**：`input_color_space` 是 SHOOT 类参数
   （`engine-ohos/upstream/engine/src/core/params.cpp:59`），只在 `spk_open` 建会话时下发，
   `spk_set_params` 改不动，必须重开会话。

## 进度

- [x] 1. 恢复可点，改成四选一选择器（bindSheet）
- [x] 2. 切档持久化 + `inputSpaceRev` 自增 + EditorVM 监听自动重建
- [x] 3. 设置页切档后提示「返回编辑器将自动重建」
- [x] 4. 兜底显示当前档（编辑器状态行徽标 + 图片信息表 + 设置行值）
- [x] 5. `colorSpace.ets` 文案补「选错会整体偏红/偏艳」
- [x] 6. 版本号 2700/0.27.0 → 2800/0.28.0
- [x] 7. 构建 + HAP 回读 + 三套自检
- [x] 8. 附加自检 ④（宿主侧用引擎自己的矩阵验「切回 sRGB 不溢出」）

---

## 1. 控件改动前后

| | 改动前 | 改动后 |
|---|---|---|
| 行本体 | `app/entry/src/main/ets/pages/S6Settings.ets:842-855`，`settingsRow({ title: '输入色彩空间' })`，**无 `onClick`**，只有静态 `value` | 同一行改成 `chevron: true` + `action: () => { this.spaceOpen = true; }`（`S6Settings.ets:852-854`） |
| 交互 | 旧快照里是「点一下切到下一个」（`qa_tmp/S6Settings.before.ets:652-654` → `cycleInputSpace()`），4 档循环，点三次才知道自己在哪 | 点行弹 `bindSheet`，四行平铺，当前档打 `✓`，一次看清再点 |
| 选择器 | 无 | `S6Settings.ets:497-547` `@Builder spaceSheet()`：`ForEach(INPUT_SPACES, (option: ColorSpaceOption) => ...)`，每行 `option.label` + `option.note`（来自 `model/colorSpace.ets:36-61`），当前项 `Text('✓')`（行 523），`onClick` → `this.chooseInputSpace(option.id)`（行 534），底部一句 `SPACE_MISMATCH_HINT` |
| 挂载 | 无 | `S6Settings.ets:1044-1051` 内容列上 `.bindSheet(this.spaceOpen, this.spaceSheet(), { height: 400, dragBar: true, ... })`（与 `S1Home` 的「选胶片」同一写法，复用既有设计语言） |
| 副标题 | 恒为 `spaceNote(this.inputSpace)` | 切过档后变 `已切换为 X，返回编辑器将自动重建`（`S6Settings.ets:843-847`，`@Local spaceChanged` 控制） |
| 死代码 | `S6Settings.ets:77-83` `cycleInputSpace()` | 已删除；`grep -rn cycleInputSpace app/` 零命中（`qa_tmp/verify-v0280-wiring.mjs` 里有反向断言） |

新增状态：`@Local spaceOpen`（`S6Settings.ets:85`）、`@Local spaceChanged`（行 87）。

## 2. 「切档 → 重建 → 按新档渲染」的代码路径

```
用户点选某一档
  S6Settings.ets:534        this.chooseInputSpace(option.id)
  S6Settings.ets:110-122    chooseInputSpace(id)
      ├─ 115  AppStorage.setOrCreate<string>('inputSpace', next)        // 持久值的唯一真相
      ├─ 116  saveInputSpace(getContext(this) as common.UIAbilityContext, next)  // 落 preferences，下次启动仍是这档
      ├─ 117  AppStorage.setOrCreate<number>('inputSpaceRev', ... + 1)  // 版本号，照抄 marketRev/storageRev 的模式
      └─ 121  editorVM().syncInputSpace()                                // 编辑器可能还在栈里（只是被盖住），当场重建
  S2Editor.ets:645          onPageShow → this.vm.syncInputSpace()        // 兜底：从设置页返回时再来一次
  EditorVM.ets:1024-1037    syncInputSpace(): boolean
      ├─ 1025 desired = normalizeSpace(AppStorage.get<string>('inputSpace'))
      ├─ 1030 if (!needsSpaceRebuild(this.sessionSpace, desired, this.sessionOpen, this.mock)) return false
      ├─ 1032 LogService.append(this.logPath, 'inputSpace', `rev=... rebuild A -> B`)
      └─ 1036 this.rebuildShoot()          ← 复用已有重建路径，不新开
  EditorVM.ets:2215-2244    rebuildShoot(ownerJob = 0)                   // 已有函数，一行未改
      ├─ 2217 dropStale / 2223 closeCurrent                             // 旧会话先关，旧任务作废
      ├─ 2225 openNegative(job)
      │     ├─ 2298 this.sessionSpace = normalizeSpace(AppStorage.get<string>('inputSpace'))   // ★ 会话档位在此改写
      │     ├─ 2301 this.inputSpace = this.sessionSpace                                        // ★ UI 跟着会话走
      │     └─ 2305 openSessionLinear(..., this.params(LIVE_EDGE))                             // spk_open 带新档
      │            params() 行 2360: input_color_space: normalizeSpace(AppStorage.get<string>('inputSpace'))
      ├─ 2232 syncParams(job) / 2234 renderLive(false, job)              // 新档下的新负片重渲染
      └─ 2238-2243 markRendered / renderState='full' / dirty=false
```

判定核心被抽成纯函数（`app/entry/src/main/ets/model/colorSpace.ets:133-138`）：

```ts
export function needsSpaceRebuild(sessionSpace: string, desired: string,
                                  sessionOpen: boolean, mock: boolean): boolean {
  if (mock) return false;          // 模拟渲染不过引擎，白跑一次没必要
  if (!sessionOpen) return false;  // 没会话：下次 boot 的 openNegative 自己读新档
  return normalizeSpace(desired) !== normalizeSpace(sessionSpace);
}
```

为什么抽出来：`EditorVM`/`S6Settings` 带 `@kit.*` import，Node 上跑不了；把判定放纯函数里，
「该不该重建」这个 bug 的核心就能离线回归（下一节）。

## 3. 证明：重建后画面确实按新档走

真机/宿主整链路渲染都跑不了（原因见 §5），所以拆成两半各自证明。

### 3.1 判定与接线：`qa_tmp/verify-v0280-wiring.mjs`（29 项全过）

```bash
node --experimental-strip-types --no-warnings qa_tmp/verify-v0280-wiring.mjs
```

- **① 真跑纯函数**（把 `.ets` 拷成 `.ts` 后 `import`，与 `engine-ohos/tests/arkts/run.sh` 同一手法）：
  `needsSpaceRebuild` 真值表 6 项；再模拟用户的点击序列 `sRGB → ProPhoto → sRGB`，
  断言**恰好触发 2 次重建**且最终 `sessionSpace === 'sRGB'`。
- **② 逐条断言接线**并打印行号（就是 §2 那张表），包括：
  `this.spaceOpen = true`（S6:853）、`.bindSheet(...)`（S6:1044）、`ForEach(INPUT_SPACES`（S6:506）、
  `Text('✓')`（S6:523）、`AppStorage.setOrCreate<string>('inputSpace'`（S6:115）、
  `saveInputSpace(`（S6:116）、`inputSpaceRev`（S6:117）、`editorVM().syncInputSpace()`（S6:121）、
  `syncInputSpace(): boolean`（VM:1024）、`needsSpaceRebuild(...)`（VM:1030）、
  `rebuildShoot().catch(`（VM:1036）、
  `this.sessionSpace = normalizeSpace(AppStorage.get<string>('inputSpace'))`（VM:2298）、
  `this.inputSpace = this.sessionSpace`（VM:2301）、`onPageShow` 里的兜底（S2:645）；
  以及反向断言 `this.cycleInputSpace()` 已不存在。

它证明的是：**点选 → 写值 → 通知 → 判定 → 走 `rebuildShoot` → `openNegative` 改写
`sessionSpace` → `spk_open` 带新 `input_color_space`** 这条链是通的、没有断点。

### 3.2 「档位真的决定像素」：`qa_tmp/verify-v0280-colour.py`

```bash
py -3.12 qa_tmp/verify-v0280-colour.py     # → OK
```

直接读引擎实际烘进包里的常量 `app/entry/src/main/resources/rawfile/spk/spektrafilm_constants.bin`
（`SPKR` v1，entry 104 B），取出 `colour/cs/<name>/matrix_RGB_to_XYZ` 与 `colour/cat/CAT16`，
按 `engine-ohos/upstream/engine/src/core/colour.cpp:160-171` 的 `tc_b_matrix`（含 CAT16 色适应）
逐行复现，喂纯红 `(1,0,0)`：

| 输入色域 | XYZ | 回到 sRGB 线性 | 说明 |
|---|---|---|---|
| sRGB | (0.4124, 0.2126, 0.0193) | **R=1.000 G=0 B=0** | 恒等，8bit = (255,0,0) |
| Display P3 | (0.4866, 0.2290, −0.0000) | R=1.225 G=−0.042 B=−0.020 | 报告值 1.225 ✓ |
| Adobe RGB (1998) | (0.5767, 0.2973, 0.0270) | R=1.398 G=0 B=0 | 报告值 1.398 ✓ |
| ProPhoto RGB | (0.7778, 0.2856, 0.0040) | **R=2.079 G=−0.218** | 报告值 2.034（差 2%，见下） |

（上表是 `reference_illuminant = D65` 一组；脚本同时跑了 D50 那组，数值整体再高 2~5%：
sRGB 1.042 / P3 1.272 / Adobe 1.458 / ProPhoto 2.142。）

- **附加自检 ④ 通过**：切回 sRGB 时矩阵换成 sRGB 那份，纯红回到 `R=1.000000 → (255,0,0)`，不溢出。
- **「红」的机制被复现**：ProPhoto 下 R 到 2.079（远大于 1 → 顶死 255）、G 到 −0.218（负 → 夹到 0），
  正是「红得发亮、皮肤糊成一片」；sRGB 那行是恒等 → 灰轴不受影响，与用户「只有鲜艳的地方变红」吻合。
- **诚实说明**：脚本算的 2.079 与根因报告实测 2.034 差 2%。差异我**没有**追到根（可能是报告那次
  走了完整的 film→print→scan 而不是只到 XYZ 就截断）；档位排序与量级完全一致，结论不变。

### 3.3 做不到的部分（明确标未验）

**没有**在宿主上跑通真正的 `prepare → render` 出图。两次尝试都失败：

1. 宿主引擎跑图工具 `engine-ohos/upstream/engine/tests/render_fixture.cpp`（host-tests 构建带
   `SPEKTRALAB_BUILD_TEST_DLL=ON`）：`ninja -C engine-ohos/build/host-tests spk_render_fixture`
   起不来——本机 `C:\msys64\mingw64\bin\g++.exe` 现在编译任何 `.cpp` 都静默失败（exit 1，无错误输出）。
2. Python 上游 `spektrafilm-main`：缺 `colour`（colour-science）依赖；`py -3.12` 有 numpy 2.4.5 /
   numba 0.65.1 / Pillow 13 但没有 colour，`python3.8` 太旧（`str | None` 语法错）。

所以「整条管线之后落在哪个 8bit 码值」这一步本版**未验**。设备回来后的验证命令：

```bash
# 设备上：设置页选 ProPhoto → 返回编辑器（应自动重建）；再选回 sRGB → 再返回。
# 观测点 1：编辑器状态行徽标应显示 ProPhoto RGB / sRGB（S2Editor.ets:1659）
# 观测点 2：日志里应有 inputSpace rev=N rebuild ProPhoto RGB -> sRGB 一行（VM:1032 写的）
adb shell "run-as com.latent.spektra cat files/logs/*.log" | grep inputSpace
# 观测点 3：纯红测试图（R=255,G=0,B=0 的 png）在 sRGB 档下应仍是 (255,0,0) 不溢出
```

## 4. 兜底显示当前档（要求 4）

- 编辑器状态行新增常显徽标 `Text(spaceLabel(this.vm.inputSpace))`（`S2Editor.ets:1659-1670`），
  夹在 diag 文本与 `LIVE` 徽标**之间**，宽色域用 `DARK.accent`、sRGB 用 `DARK.textTertiary`
  （不抢 LIVE 的视觉权重），`accessibilityText('输入色域 ...')`，`maxLines` 与高度沿用同行规格 → 不挤掉既有信息。
- 「图片信息」表新增 `this.infoLine('输入色域', spaceLabel(this.vm.inputSpace))`（`S2Editor.ets:1176`）。
- 设置行右侧 `value: spaceLabel(this.inputSpace)` 一直显示当前档。
- 注意：编辑器这枚徽标读的是 `vm.inputSpace`，它在 `openNegative`（VM:2301）里才会被改写成
  **会话实际用的档**——所以「重建中」时它不会提前跳，始终等于当前画面按哪个档解释。

## 5. 构建与自检

构建（引擎未改，只出 app）：

```bash
rm -rf app/entry/build/default/intermediates/{libs,stripped_native_libs,merged_native_libs}
bash engine-ohos/scripts/build-hap.sh --app
```

- `BUILD SUCCESSFUL in 14 s 946 ms`；`verify-app` Digest verify success。
- 唯一 WARN 是既有的 `S2Editor.ets:1638 Duplicate '@Builder'`（本版未触碰，与本次改动无关）。
- 产物：`engine-ohos/dist/LATENT-v0.28.0-arm64-sign.hap` **25,678,677 B**（sha256 `e3f19868…`）、
  `LATENT-v0.28.0-arm64-unsigned.hap` **25,590,630 B**（`b1976879…`）；HAP 内 `.spv` 44/44；
  `libs/arm64-v8a/liblatent.so` 1,324,536 B。
- **HAP 内 `module.json` 回读**：`versionName=0.28.0`、`versionCode=2800`（sign/unsigned 两份一致），
  `minAPIVersion=60100023`、`targetAPIVersion=60101024`。

自检（三套，全 0 问题）：

| 检查 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | 30 / 21 / 9 / 13 / 43 / 38 / **colorSpace 32** / 12 / 21 / 8，全部 `0 failed` |
| `python engine-ohos/scripts/check-invisibles.py .` | 0（"没有不可见字符"） |
| `python engine-ohos/scripts/check-fr-table.py .` | 检查 64 个引用，问题 0 |

## 6. 改动清单（每处非显然改动的「为什么」）

`app/AppScope/app.json5:5-6`：`versionCode 2800` / `versionName "0.28.0"`。

`app/entry/src/main/ets/model/colorSpace.ets`
- 新增 `SPACE_MISMATCH_HINT`：「选错会整体偏红或偏艳，要和照片的实际色域一致」——用户不知道
  「色域」是什么，先告诉他**症状**，才知道该不该动这一项。
- 新增 `needsSpaceRebuild()`（行 133）：见 §2，为了能离线回归。
- `nextSpace()` 注释改成「给离线测试用」：UI 已不再循环切换，留着是因为
  `engine-ohos/tests/arkts/colorSpace.test.mjs` 拿它当「四档完整性」的枚举夹具。

`app/entry/src/main/ets/entryability/EntryAbility.ets`
- `AppStorage.setOrCreate<number>('inputSpaceRev', 0)`：放在 `storageRev` 旁边，同理——VM 要在
  任何时刻都能读到一个数字，缺省 0 表示「没有人切过档」。

`app/entry/src/main/ets/pages/S6Settings.ets`
- `chooseInputSpace()`（行 110-122）：先关 sheet 再判断同档（否则点当前档会留下一个关不掉的空面板手感）；
  同档直接 return（不写盘、不自增 rev、不重建，避免无意义重渲染）。
- 写 `AppStorage` + `saveInputSpace` + rev 自增 + 直接调 `editorVM().syncInputSpace()`：用户从设置页
  返回时**不应该**再等一次 onPageShow 触发重建（那样会先闪一张旧档画面）。
- `bindSheet` 挂在内容列上而不是行上：与 `S1Home`「选胶片」一致，视觉/手势统一。
- `spaceChanged` 只置 true 不回落：本次进入设置页期间「已切换」的提示要一直留着，
  用户可能连着改两次再返回。

`app/entry/src/main/ets/viewmodels/EditorVM.ets`
- `@Trace inputSpace` / `@Trace inputSpaceRev`：要让状态行徽标随会话变化重绘。
  `sessionSpace` 保持私有，通过 `get sessionColorSpace()` 暴露给测试。
- `syncInputSpace()` 里 `if (this.prepared === null) return false`：没负片就没会话可重建，
  直接 `rebuildShoot()` 会抛「样张未准备」并把页面打成 failed（比不改档更糟）。
- `openNegative` 里 `this.inputSpace = this.sessionSpace`：**徽标跟着会话走，不跟设置走**——
  否则重建失败时界面会骗用户「已经是 sRGB 了」，而画面还是旧档。

`app/entry/src/main/ets/pages/S2Editor.ets`
- `onPageShow` 调 `syncInputSpace()`：设置页是通过路由压栈进来的，返回时不一定会走到 VM 的构造；
  这里兜底，且对「已在设置页里被重建过」的情况是幂等的（同档 → 直接 return）。

## 7. 未验证项

1. **真机切档观感**：设备掉线，四档切换后画面是否「肉眼立刻变」、重建耗时（预期 1~3 s 开图 + 渲染）
   是否可接受 —— **未验证**。
2. **ProPhoto 档是否仍偏红到不可用**：本版只保证「能切回来 / 切对」。ProPhoto 是给真正的
   ProPhoto 数据用的；用它解释 sRGB 图**本来就会**偏红（§3.2 的 2.079 就是原因）。是否需要
   在 UI 上再拦一道（比如「你的照片可能不是 ProPhoto，确定吗？」）留给产品判断 —— **未验证/未做**。
3. **整条 prepare→render 之后的 8bit 码值**：见 §3.3，宿主跑不起来，**未验**，命令已给出。
4. 重建期间用户快速连点两个不同档：依赖 `rebuildShoot` 内部 `dropStale/jobSeq` 去旧任务
   （既有机制，`EditorVM.ets:2216-2217`），本版没有为它新增测试 —— **未验证**。
