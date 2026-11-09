/**
 * 做什么：全应用唯一的**触感（振动）出口** —— 轻触 / 选中 / 边界三种反馈 + 一个总开关。
 * 依赖谁：@kit.SensorServiceKit（vibrator）、@kit.ArkData（preferences）、@kit.AbilityKit（common）。
 * 被谁用：components/PrintSlider（档位）、pages/MainPage（页签）、pages/S1Home、
 *         pages/S6Settings、pages/S7Market、pages/EditorGuidePage（勾选/落位/滚动边界）。
 *
 * ★ SDK 依据（本机 SDK = DevEco Studio default，API 24 / 6.1.1）：
 *   - `sdk/default/openharmony/ets/kits/@kit.SensorServiceKit.d.ts:21-22`
 *     `import sensor from '@ohos.sensor'; import vibrator from '@ohos.vibrator'; export { sensor, vibrator };`
 *     → **该 kit 不导出 `hapticFeedback` 函数**，只导出 `sensor` / `vibrator` 两个模块。
 *     任务书里假设的 `import { hapticFeedback } from '@kit.SensorServiceKit'` 在本 SDK 上
 *     编译不过（No exported member）。等价物是 `vibrator.startVibration()`。
 *   - `sdk/default/openharmony/ets/api/@ohos.vibrator.d.ts:190`
 *     `function startVibration(effect: VibrateEffect, attribute: VibrateAttribute): Promise<void>;`
 *     `@permission ohos.permission.VIBRATE`（同文件 :141 的 callback 版同权限）。
 *   - `@ohos.vibrator.d.ts:570-620` `enum HapticFeedback`
 *     EFFECT_SOFT = 'haptic.effect.soft' / EFFECT_HARD = 'haptic.effect.hard' /
 *     EFFECT_SHARP = 'haptic.effect.sharp'（@since 12；本工程 compatibleSdkVersion 6.1.0(23)）。
 *     SDK 里**没有** 'longPress' / 'SlideAndClick' 这类名字（那是 Android 的 HapticFeedbackConstants），
 *     所以三个语义按下面的映射落到 HapticFeedback 枚举上。
 *
 * ★ 为什么整个模块都 try/catch + `.catch()` 双保险：
 *   无马达设备（模拟器/平板）、权限未授予、系统振动总开关关闭时，startVibration 会抛
 *   201/801/14600101。抛出去会直接断掉「拖滑杆」这种高频链路，触感是锦上添花，绝不能反噬交互。
 *   注意 Promise 的 rejection **不会**被 try/catch 接住，必须再挂 `.catch()`。
 *
 * ★ 为什么开关状态放在本模块的字段里、而不是 AppStorage：
 *   触感是同步调用（拖动中每帧都可能问一次），走 AppStorage 读也要过一次类型转换；
 *   这里 `enabled` 是进程内唯一真相，`initHaptics()` 从 preferences 读一次，`setHapticsEnabled()` 写回。
 */

import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { vibrator } from '@kit.SensorServiceKit';

/**
 * preferences 文件：与 services/debugService 同一个库（`latent_debug`）。
 * 为什么复用：设置页那些开关（实验性 / 沉浸全屏 / 保留原图…）都在这里，
 * 触感是同一批「用户偏好」，再开一个库只会让备份/迁移多一处要记的地方。
 */
const STORE = 'latent_debug';
/** 开关键名（任务书写死的名字，别改）。 */
export const HAPTICS_ENABLED_KEY = 'haptics_enabled';

/**
 * 两次振动之间的最小间隔（ms）。
 * 为什么需要：滑杆拖动时 onDraft 每帧都回调、列表边界还可能和页签切换撞在一起；
 * 30ms 内的第二次调用直接丢弃 —— 人手分辨不出 30ms 内的两次短振，系统马达也来不及响应。
 */
const MIN_GAP_MS = 30;

/** 进程内开关（默认开：审核/用户预期是「有触感」优先）。 */
let enabled: boolean = true;
/** 首次 initHaptics 记下的 context，只用于写 preferences。 */
let appContext: common.UIAbilityContext | null = null;
/** 上次真正喂给马达的时刻（ms）。 */
let lastFireAt: number = 0;

/** 读 preferences 里的开关；读不到（首次启动、无沙箱）按 **true**。 */
export function loadHapticsEnabled(context: common.UIAbilityContext): boolean {
  try {
    const prefs = preferences.getPreferencesSync(context, { name: STORE });
    const stored = prefs.getSync(HAPTICS_ENABLED_KEY, true);
    return stored !== false;
  } catch (error) {
    return true;
  }
}

/**
 * 启动时调用一次（MainPage / S6Settings 的 aboutToAppear）：记下 context 并把开关载入内存。
 * 重复调用是安全的 —— 只覆盖同一个字段。
 */
export function initHaptics(context: common.UIAbilityContext): void {
  appContext = context;
  enabled = loadHapticsEnabled(context);
}

/** 当前是否开着触感（设置页画开关用）。 */
export function hapticsEnabled(): boolean {
  return enabled;
}

/**
 * 总开关：写内存 + 落 preferences。
 * 没有 `initHaptics()` 过（appContext 为空）时只改内存 —— 不为了一个键去猜 context。
 */
export function setHapticsEnabled(on: boolean): void {
  enabled = on;
  try {
    if (appContext === null) return;
    const prefs = preferences.getPreferencesSync(appContext, { name: STORE });
    prefs.putSync(HAPTICS_ENABLED_KEY, on);
    // flush 返回 Promise：落盘失败不能变成 unhandled rejection（本文件其它处一律 .catch）。
    prefs.flush().catch(() => {});
  } catch (error) {
    // 落盘失败不影响本次会话的开关状态。
  }
}

/**
 * 唯一真正碰马达的地方。
 * @param effectId 必须是 SDK `vibrator.HapticFeedback` / `EffectId` 里的预设名，
 *                 传错只会得到 401，被下面的 catch 吞掉。
 */
function fire(effectId: string): void {
  if (!enabled) return;
  const now = Date.now();
  if (now - lastFireAt < MIN_GAP_MS) return;
  lastFireAt = now;
  const effect: vibrator.VibrateEffect = { type: 'preset', effectId: effectId };
  // usage='touch'：与应用市场审核口径一致（这是交互反馈，不是通知/闹钟）。
  const attribute: vibrator.VibrateAttribute = { id: 0, usage: 'touch' };
  try {
    vibrator.startVibration(effect, attribute).catch(() => {
      // 无马达 / 权限被收回 / 系统关了振动：静默。
    });
  } catch (error) {
    // 同步抛（参数非法、模块缺失）同样吞掉。
  }
}

/**
 * 轻触：滑杆档位变化、chip/页签切换。
 * 对应 SDK：`HapticFeedback.EFFECT_SOFT`（'haptic.effect.soft'）—— 最轻的一档，
 * 高频（拖动中每 1/16 步一次）不会显得吵。
 */
export function hapticTick(): void {
  fire(vibrator.HapticFeedback.EFFECT_SOFT);
}

/**
 * 选中 / 落位：市场卡片勾选、拖拽松手。
 * 对应 SDK：`HapticFeedback.EFFECT_HARD`（'haptic.effect.hard'）——
 * SDK 没有 Android 的 'longPress' 预设，最接近的是这一档「实心、短、重」的触感。
 */
export function hapticSelect(): void {
  fire(vibrator.HapticFeedback.EFFECT_HARD);
}

/**
 * 滚动到边界：列表到顶/到底、Swiper 到首/尾。
 * 对应 SDK：`HapticFeedback.EFFECT_SHARP`（'haptic.effect.sharp'）——
 * 「咔」一下的短促边沿感，跟 EdgeEffect.Spring 的回弹同时出现。
 */
export function hapticBoundary(): void {
  fire(vibrator.HapticFeedback.EFFECT_SHARP);
}
