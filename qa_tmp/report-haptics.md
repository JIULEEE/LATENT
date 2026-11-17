# 触感与动效落实报告（v0.34.0 阶段）

> 范围：`services/haptics.ets`（新建）+ 6 个页面的接入行 + `module.json5` 补一条权限。
> 真机离线 ⇒ 全部结论来自「读码 + 编译 + 静态门禁」，触感**手感**一律未验证（见 §7）。

---

## §1 SDK 依据（任务书里的 `hapticFeedback` 在本 SDK 上不存在）

本机 SDK = `D:/Software/DevEco Studio/sdk/default`（OpenHarmony API 24 / HarmonyOS 6.1.1）。

| 结论 | 依据文件:行 |
| --- | --- |
| `@kit.SensorServiceKit` **只导出 `sensor` 与 `vibrator`**，没有 `hapticFeedback` 函数 | `openharmony/ets/kits/@kit.SensorServiceKit.d.ts:21-22`：`import sensor from '@ohos.sensor'; import vibrator from '@ohos.vibrator'; export { sensor, vibrator };` |
| 等价 API：`vibrator.startVibration(effect, attribute)`，返回 `Promise<void>`，需要 `ohos.permission.VIBRATE` | `openharmony/ets/api/@ohos.vibrator.d.ts:190`（callback 版在 `:141`，同权限） |
| 三种语义映射到 SDK 预设枚举 `HapticFeedback`（`@since 12`） | `@ohos.vibrator.d.ts:570-620`：`EFFECT_SOFT='haptic.effect.soft'`、`EFFECT_HARD='haptic.effect.hard'`、`EFFECT_SHARP='haptic.effect.sharp'` |
| `VibratePreset` 形状：`{ type: 'preset'; effectId: string }` | `@ohos.vibrator.d.ts:952-954`；`VibrateEffect = VibrateTime \| VibratePreset \| VibrateFromFile \| VibrateFromPattern`（`:862`） |
| `VibrateAttribute.usage` 必填，取 `Usage`（含 `'touch'`） | `@ohos.vibrator.d.ts:753-765` |
| 权限级别：**system_grant + normal**，安装即授予、无运行时弹窗 | `openharmony/toolchains/lib/PermissionDefinitions.json:495`（`"grantMode": "system_grant"`, `"availableLevel": "normal"`, `"since": 7`） |
| ArkUI 自带的 `HapticFeedbackMode`（`component/common.d.ts:18425`）**不能替代**：只服务菜单/长按菜单的振动档位 | 同上 |

**任务书 vs 现实的差异（必须记一笔）**：
- 任务书写 `'SlideAndClick'` / `'longPress'` —— 那是 **Android** 的 `HapticFeedbackConstants` 名字，OpenHarmony 没有。
  落地映射：轻触 → `EFFECT_SOFT`、选中/落位 → `EFFECT_HARD`、边界 → `EFFECT_SHARP`。
- `import { hapticFeedback } from '@kit.SensorServiceKit'` 会直接编译失败（No exported member），故未采用。

**超出「允许改」清单的一处（已在下面说明理由）**：
`app/entry/src/main/module.json5` 的 `requestPermissions` 从 1 条变 2 条，新增 `ohos.permission.VIBRATE`。
不加则 `startVibration` 恒抛 201（权限拒绝），触感整条链路是死的；该权限是 system_grant + normal，
安装即授予、不弹窗、不进 ACL，与仓内已有的 `DETECT_GESTURE`（同文件同段）完全同级。

---

## §2 实现（`app/entry/src/main/ets/services/haptics.ets`，147 行）

### 2.1 三个语义 + 唯一马达出口

```ts
const MIN_GAP_MS = 30;          // :50  两次振动最小间隔：拖动中每帧都会问，30ms 内直接丢

function fire(effectId: string): void {                 // :105
  if (!enabled) return;                                 // :106
  const now = Date.now();
  if (now - lastFireAt < MIN_GAP_MS) return;            // :108
  lastFireAt = now;
  const effect: vibrator.VibrateEffect = { type: 'preset', effectId: effectId };   // :110
  const attribute: vibrator.VibrateAttribute = { id: 0, usage: 'touch' };          // :112
  try {
    vibrator.startVibration(effect, attribute).catch(() => {   // :114  Promise 的 rejection 只能靠它接
      // 无马达 / 权限被收回 / 系统关了振动：静默。
    });
  } catch (error) {                                     // :117  同步抛（401/801/模块缺失）
    // 参数非法、模块缺失同样吞掉。
  }
}

export function hapticTick(): void     { fire(vibrator.HapticFeedback.EFFECT_SOFT); }   // :127
export function hapticSelect(): void   { fire(vibrator.HapticFeedback.EFFECT_HARD); }   // :136
export function hapticBoundary(): void { fire(vibrator.HapticFeedback.EFFECT_SHARP); }  // :145
```

**为什么 try/catch 和 `.catch()` 都要**：`startVibration` 返回 Promise，异步 rejection 不会被
`try/catch` 捕获；反之参数类型错误是同步抛。只写一种就等于对另一半失败不设防，而无马达设备上
（模拟器 / 部分平板）这正是常态 —— 触感是锦上添花，绝不能反噬主交互。

### 2.2 开关（preferences 键 `haptics_enabled`，默认 true）

```ts
const STORE = 'latent_debug';                            // :41  与 services/debugService 同一个库
export const HAPTICS_ENABLED_KEY = 'haptics_enabled';     // :43
let enabled: boolean = true;                             // :53  进程内唯一真相（默认开）

export function loadHapticsEnabled(context: common.UIAbilityContext): boolean {   // :60
  try {
    const prefs = preferences.getPreferencesSync(context, { name: STORE });
    const stored = prefs.getSync(HAPTICS_ENABLED_KEY, true);
    return stored !== false;                             // 只认显式 false，脏值一律当开
  } catch (error) {
    return true;                                         // 首次启动 / 无沙箱 → 默认开
  }
}

export function initHaptics(context: common.UIAbilityContext): void {   // :74  启动/进设置页各调一次
  appContext = context;
  enabled = loadHapticsEnabled(context);
}

export function setHapticsEnabled(on: boolean): void {   // :88
  enabled = on;
  try {
    if (appContext === null) return;                     // 没 init 过就只改内存，不猜 context
    const prefs = preferences.getPreferencesSync(appContext, { name: STORE });
    prefs.putSync(HAPTICS_ENABLED_KEY, on);
    prefs.flush();
  } catch (error) { /* 落盘失败不影响本次会话 */ }
}
```

调用点：`pages/MainPage.ets:49`（根页首次载入）、`pages/S6Settings.ets:150-151`（进设置页重载 + 画开关）。

---

## §3 接入点（5 类，共 12 处 `hapticXxx()` 调用）

| # | 场景 | 文件:行 | 触发条件 |
| --- | --- | --- | --- |
| ① | 参数滑杆档位 | `components/PrintSlider.ets:91`（`tickOnStep` 内），由 `emitDraft` 在 `:170`（拖动）/`:181`（双击归零）/`:189`（单击跳点）/`:101`（± 步进）调用 | 值跨过 1/16 量程的档位（`HAPTIC_STEPS = 16`，`:23`），同档不重振（`lastHapticBucket`） |
| ② | chip 选择（使用指南分组 chip / Swiper 翻组） | `pages/EditorGuidePage.ets:226`（`pickGroup`） | 分组下标真的变了（`if (index === this.groupIndex) return;` 之后再振） |
| ③ | 页签切换（MainPage 胶囊） | `pages/MainPage.ets:160`（`HdsTabs.onChange`） | `index !== this.currentTab` |
| ④ | 滚动到边界 | `pages/S1Home.ets:1471/1474`、`pages/S6Settings.ets:878/881`、`pages/S7Market.ets:1029/1032`（市场列表）、`1169/1172`（配置列表）、`pages/EditorGuidePage.ets:562/565`（分组列表） | `onReachStart` / `onReachEnd`，且**已发生过滚动**（`scrolledHome` / `scrolledSettings` / `marketTouched` / `configTouched` / `scrolledGuide` 闸门） |
| ⑤ | 市场卡片勾选 / 拖拽落位 | `pages/S7Market.ets:349`（`toggleVisible`）、`:371`（`selectAll`）、`:386`（`restoreDefault`）、`:489`（`dragEnd`） | 勾选成功（三道拦截之后）/ 拖拽结束（`draggingId` 非空） |

`grep -rn "haptic" app/entry/src/main/ets | wc -l` = **45**（其中 `services/haptics.ets` 自身 12 行，其余 33 行分布在 7 个文件）。

**闸门（为什么不直接在 `onReachStart` 里振）**：`onReachStart` 在列表首帧布局时会回调一次，
用户还没滑就「嗡」一下很怪。所以每个容器一个 `boolean`，只在 `onScrollStart` 之后才允许边界反馈。
`haptics.ets:50` 的 30ms 去抖再兜一层：拖动中列表回弹 + 页签切换撞在一起也只响一次。

---

## §4 转场时长（核实结论：分档早已实现，缺的是**页签切换**没走它）

### 4.1 数值表（来源：`model/pageMotionMath.ets`）

| 窗口宽度（vp） | 近似设备 | 时长 | 常量 |
| --- | --- | --- | --- |
| `< 600` | < 8.5″ 手机 | **220 ms** | `PAGE_MS_SMALL`（`pageMotionMath.ets:17`） |
| `600 – 840` | 8.5–12″ 折叠展开 / 小平板 | **250 ms** | `PAGE_MS_MEDIUM`（`:19`） |
| `> 840` | > 12″ 大平板 | **300 ms** | `PAGE_MS_LARGE`（`:21`） |
| 非有限值 / ≤0 / display 取不到 | — | 220 ms（回退） | `pageMotionDurationForWidth` 首行（`:30`） |

分档边界：`PAGE_W_SMALL_MAX = 600`、`PAGE_W_LARGE_MIN = 840`（`pageMotionMath.ets:24-25`）。
宽度来源：`components/motion.ets:44` `px2vp(display.getDefaultDisplaySync().width)`，异常 `catch` 后回落 0 → 220ms。

### 4.2 页面转场（本来就是分档的，未改）
`components/motion.ets:58/67` 的 `pageEnter()/pageExit()` = `{ duration: pageMotionDuration(), curve: pageCurve() }`，
`pageCurve()` = `curves.springCurve(0, 1, 228, 30)`（`:36`）；页面侧只写 `.opacity(0)`，**无 translate** ⇒ 符合「淡入淡出、不位移」。

### 4.3 本次改动：页签切换也走分档
- 改前：`pages/MainPage.ets` `.animationDuration(MOTION.tab)`，`MOTION.tab` 在 `theme/tokens.ets` 是**固定 220**。
- 改后：`.animationDuration(this.tabMs)`（`MainPage.ets:156`），`this.tabMs = pageMotionDuration()`（`:43`）。
  手机上仍是 220ms（观感不变），折叠屏/平板自动升到 250/300ms —— 位移动幅变大时需要更多时间。
- `import { DARK, MOTION }` 收窄成 `import { DARK }`（`MOTION` 在本文件已无其它用处）。

---

## §5 edgeEffect 清单（含「仍缺」的部分）

### 5.1 指定必须显式 Spring 的 4 个容器 —— 改前就已具备，本次只补触感回调

| 容器 | 文件:行（容器） | edgeEffect 行 | 本次新增 |
| --- | --- | --- | --- |
| S1Home 的 Scroll（包网格） | `pages/S1Home.ets:1431` | `:1465` | `onScrollStart` / `onReachStart` / `onReachEnd`（`:1467-1475`） |
| S7Market 的市场 List | `pages/S7Market.ets:999` | `:1023` | 同上（`:1024-1033`） |
| S7Market 的配置 List | `pages/S7Market.ets:1134` | `:1155` | 同上（`:1165-1173`） |
| S6Settings 的 Scroll | `pages/S6Settings.ets:399` | `:873` | 同上（`:874-882`） |
| EditorGuidePage 的内层分组 List | `pages/EditorGuidePage.ets:528` | `:555` | 同上（`:557-566`） |

### 5.2 全仓滚动容器盘点（脚本 `qa_tmp/scan_edge.py`，人工逐条复核）

`Scroll | List | Grid | WaterFlow | Swiper` 共 **25 个，改前 25/25 已有 `edgeEffect(EdgeEffect.Spring)` 或 Swiper 的 `effectMode(EdgeEffect.Spring)`；改后仍 25/25`。

- `components/sheets/FilmSheet.ets:351` Grid → `:363`；`:372` Scroll → `:382`
- `components/sheets/PaperSheet.ets:186` List → `:195`
- `pages/AboutDetailPage.ets:237` Scroll → `:463`；`pages/AboutPage.ets:102` → `:203`
- `pages/DiagnosticsPage.ets:761` Scroll → `:843`
- `pages/EditorGuidePage.ets:150` chip List → `:183`；`:528` 分组 List → `:555`；`:603` Swiper → `:613`（`effectMode`）
- `pages/OnboardingPage.ets:354` Scroll → `:403`；`:434` Swiper → `:444`（`effectMode`）
- `pages/S1Home.ets:1251` Scroll → `:1288`；`:1431` → `:1465`
- `pages/S2Editor.ets:1242` → `:1294`；`:1969` → `:1978`；`:2950` List → `:3011`；`:3026` → `:3059`；`:3132` List → `:3237`；`:3245` List → `:3299`
- `pages/S6Settings.ets:399` Scroll → `:873`
- `pages/S7Market.ets:999` → `:1023`；`:1134` → `:1155`；`:1350` → `:1418`
- `pages/S8Storage.ets:429` → `:453`；`pages/SampleMatrixPage.ets:369` Grid → `:383`

**「全仓仍缺 edgeEffect 的滚动容器」：0 个（改前 0，改后 0）。**
扫脚本第一次跑出 3 个 MISSING（`AboutDetailPage.ets:237` / `DiagnosticsPage.ets:761` / `S6Settings.ets:399`）
是**脚本误报**：这三个容器的修饰链有缩进不齐（如 `.columnsGap` 与 `.padding` 不同缩进），
启发式提前 break 了；逐行核对后 `:463`、`:843`、`:873` 都有 `.edgeEffect(EdgeEffect.Spring)`。
`scan_edge.py` 已修正为「同缩进 or 更深缩进都算、遇到更深之前的缩进回退才停」，当前输出 25/25 OK。

---

## §6 门禁

| 门禁 | 结果 |
| --- | --- |
| `bash engine-ohos/scripts/build-hap.sh --app` | **BUILD SUCCESSFUL**（`CompileArkTS 9s`，仅既有的 `getContext deprecated` / `S2Editor:1782 Duplicate '@Builder'` WARN）；签名与 `verify-app` 通过；产物 `engine-ohos/dist/LATENT-v0.33.0-arm64-sign.hap` |
| `modules.abc` 回读 | `unzip` 后 `ets/modules.abc` 中命中：`src/main/ets/services/haptics.ts`×1、`latent/src/main/ets/services/haptics`×2、`hapticTick`×2、`hapticSelect`×2、`hapticBoundary`×2、`hapticsEnabled`×2、`hapticsOn`×1、`haptics_enabled`×1 |
| `bash engine-ohos/tests/arkts/run.sh` | **PASS 29/29**，rc=0（含 `pageMotionMath` 分档用例组，`motion.test.mjs`） |
| `python engine-ohos/scripts/check-invisibles.py .` | 无不可见字符，rc=0 |
| `python engine-ohos/scripts/check-fr-table.py` | 检查 95 个引用，问题 0 个，rc=0 |
| `grep -rn "haptic" app/entry/src/main/ets \| wc -l` | **45**（要求 ≥10） |

---

## §7 未验证（真机离线，交付为「代码 + 编译」）

1. **振动是否真的发生**：`haptic.effect.soft/hard/sharp` 是 `API 12` 起的预设，若真机马达固件不认，
   `startVibration` 返回 `401`（参数错误）被 `.catch()` 静默吞掉 —— 表现就是「开关是开的但没感觉」。
   需真机逐档验证（建议 `hdc shell hilog | grep -i vibrator`）。
2. **手感强度**：SOFT 在滑杆 1/16 档上的密度、30ms 去抖是否够；HARD 在勾选上会不会显得突兀。
3. **`onReachStart` 首帧是否真的会触发**：闸门是按「首帧可能回调」写的，若真机上根本不回调，
   闸门无副作用；若在滚动中途也频繁回调，边界感觉会偏吵（需真机调 `MIN_GAP_MS`）。
4. **VIBRATE 在真实装机路径上是否被授予**：`system_grant + normal` 的结论来自 SDK 权限表的静态读取，
   签名 profile（`OpenHarmonyProfileRelease.pem`）里没显式列 ACL，理论上无需；装机后建议
   `hdc shell bm dump -n com.latent.app | grep -i vibrate` 复核（包名以 `module.json5` 为准）。
5. **页签切换的 250/300ms 档**：手上只有手机宽度，只能验证 220ms 档；折叠屏/平板观感未测。
6. **系统「振动」总开关关闭时的表现**：预期静默（系统层面直接返回），未实测。

---

## 摘要（最后 10 行）

1. 任务书假设的 `hapticFeedback` 在 `@kit.SensorServiceKit` 里**不存在**（该 kit 只导出 `sensor`/`vibrator`），改用 `vibrator.startVibration` + `HapticFeedback` 三个预设。
2. 新建 `app/entry/src/main/ets/services/haptics.ets`：`hapticTick/hapticSelect/hapticBoundary`，双保险静默（`try/catch` + `.catch()`），30ms 去抖。
3. 开关走 preferences `haptics_enabled`（默认 true），`initHaptics/setHapticsEnabled/hapticsEnabled` 三件套；设置页「指南与显示偏好」卡新增「触感反馈」开关（`S6Settings.ets:613-645`）。
4. 接入 5 类共 12 处：滑杆 1/16 档位、指南 chip/翻组、MainPage 页签、5 个滚动容器的到顶/到底、市场勾选与拖拽落位。
5. 必须补 `ohos.permission.VIBRATE`（`module.json5`）—— 唯一超出允许文件清单的改动，system_grant+normal、安装即授予，理由已写在报告 §1。
6. 转场分档本来就有（`pageMotionMath.ets` 220/250/300，按窗口宽 600/840vp 切）；本次把 `MainPage` 页签从固定 `MOTION.tab=220` 改成 `pageMotionDuration()`。
7. edgeEffect 全仓 25 个滚动容器**改前就已全部 Spring**，改后仍 25/25 ⇒ 缺失清单为空；脚本首跑出的 3 个 MISSING 是缩进启发式误报，已核对并修正脚本。
8. 门禁：HAP 构建成功 + 签名校验通过；`modules.abc` 命中 `services/haptics.ts` 与三个 `hapticXxx` 符号；arkts 单测 29/29、`check-invisibles`、`check-fr-table` 全 rc=0。
9. `grep -rn "haptic"` = 45 行（要求 ≥10）。
10. 未验证：真机是否真的振、三档强度手感、`onReachStart` 首帧行为、装机后 VIBRATE 实际授予、250/300ms 档观感。
