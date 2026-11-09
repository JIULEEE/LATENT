/**
 * 做什么：自动握持（左手 / 右手）—— 订阅官方 `motion.on('holdingHandChanged')`，
 *         把「当前该用哪只手」收敛成一个 AppStorage 布尔键（`fabLeft`），三处悬浮控件共用。
 * 依赖谁：@kit.MultimodalAwarenessKit(motion)、@kit.ArkData(preferences)、@kit.AbilityKit、
 *         @kit.PerformanceAnalysisKit、services/debugService（`fab_side` 三态持久化）。
 * 被谁用：entryability/EntryAbility（冷启动回填 + 前后台订阅/退订）。
 *         ★ v0.32.2：「握持方式」设置项与三处悬浮控件（首页导入 FAB / 多选删除圆钮 / 市场档位钮）
 *           已随顶栏迁移全部移除，本文件**暂时没有 UI 消费方**（`fabLeft` 也没人读了）。
 *           保留供后续浮层复用（例如新的底部悬浮控件），**不要因为 grep 不到调用就删掉** ——
 *           删它要连 `EntryAbility` 的 initHandSide / 前后台订阅和 `module.json5` 的
 *           `DETECT_GESTURE` 一起动。
 *
 * 为什么必须以「事件」为唯一来源：`motion` 只有 `on/off`，**没有**同步 getter
 * （`getRecentHoldingHand()` 不存在，`getRecentOperatingHandStatus()` 是触控手，不是握持手）。
 * 因此冷启动首帧只能用 preferences 里上一次的识别结果，事件到了再纠正 —— 否则首帧会先摆右再跳左。
 *
 * 降级：`DETECT_GESTURE` 是 system_grant + normal（只声明、不弹窗），但机型是否开放由 `on()`
 * 的错误码决定（801 = 不支持 / 201 = 权限 / 31500001-3 = 服务异常）。任何异常都只记日志并
 * 保留持久化值，绝不抛到调用方 —— 握持识别失败不该让首页起不来。
 */
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { motion } from '@kit.MultimodalAwarenessKit';
import { bundleManager } from '@kit.AbilityKit';

const DOMAIN = 0xD005;
const TAG = 'LatentHand';

/** 识别 / 手选之后的实际落位。 */
export type HandSide = 'left' | 'right';
/** 设置项三态：跟随握持手 / 固定右手 / 固定左手。 */
export type HandSideMode = 'auto' | 'left' | 'right';

/** AppStorage：生效侧（页面只读它，布尔便于直接进 `@Local fabLeft`）。 */
export const HAND_SIDE_EFFECTIVE_KEY = 'fabLeft';
/** preferences：上一次识别到的握持手（冷启动首帧用它，避免先右后左的抖动）。 */
const STORE = 'latent_hand';
const KEY_DETECTED = 'detected_side';

let appContext: common.UIAbilityContext | null = null;
/** 上一次识别到的手（默认右手 = 历史行为）。 */
let detected: HandSide = 'right';
/** 调试演示用强制值（仅 debug 构建的长按手势会写它）。 */
let forced: HandSide | null = null;
/** `motion.on` 是否已注册成功。 */
let watching: boolean = false;
/** 调用方注册的 UI 监听器（页面离开时注销）。 */
let listeners: Array<(side: HandSide) => void> = [];

function store(): preferences.Preferences | null {
  if (appContext === null) return null;
  try {
    return preferences.getPreferencesSync(appContext, { name: STORE });
  } catch (error) {
    return null;
  }
}

function loadDetected(): HandSide {
  const prefs = store();
  if (prefs === null) return 'right';
  try {
    return (prefs.getSync(KEY_DETECTED, 'right') as string) === 'left' ? 'left' : 'right';
  } catch (error) {
    return 'right';
  }
}

function saveDetected(side: HandSide): void {
  const prefs = store();
  if (prefs === null) return;
  try {
    prefs.putSync(KEY_DETECTED, side);
    prefs.flush();
  } catch (error) {
    // 存不下只影响下次冷启动的首帧
  }
}

/** 设置项里存的三态（`fab_side`）。非法值一律回落 `auto`。 */
export function handSideMode(): HandSideMode {
  const raw = AppStorage.get<string>('fabSide');
  if (raw === 'left') return 'left';
  if (raw === 'right') return 'right';
  return 'auto';
}

/** 当前实际该用哪只手：调试强制 > 手选 > 自动识别。 */
export function effectiveHandSide(): HandSide {
  if (forced !== null) return forced;
  const mode = handSideMode();
  if (mode === 'left' || mode === 'right') return mode;
  return detected;
}

/** 自动识别到的那只手（设置页「自动 · 当前右手」用；手选时也要能显示）。 */
export function detectedHandSide(): HandSide {
  return detected;
}

/**
 * 是否 debug 构建：隐藏的演示手势 / 调试行只在 debug 包里生效。
 * ★ 必须带 `GET_BUNDLE_INFO_WITH_APPLICATION`：只传 `GET_BUNDLE_INFO_DEFAULT` 时
 *   `info.appInfo` 里没有 debug 字段（实测真机拿到 undefined，导致演示入口全部消失）。
 */
export function isDebugBuild(): boolean {
  try {
    const info = bundleManager.getBundleInfoForSelfSync(
      bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION);
    const debug = info.appInfo !== undefined && info.appInfo.debug === true;
    hilog.info(DOMAIN, TAG, 'holding_hand: debug build=%{public}s', debug ? 'yes' : 'no');
    return debug;
  } catch (error) {
    const err = error as BusinessError;
    hilog.warn(DOMAIN, TAG, 'holding_hand: debug check failed code=%{public}d msg=%{public}s',
      err.code, err.message);
    return false;
  }
}

/**
 * 把生效侧写进 AppStorage 并通知页面。
 * 只在**值真的变了**时写/通知：`holdingHandChanged` 会在握持姿势微调时重复上报，
 * 每次都 set 会让三个页面各重排一次布局。
 */
function publish(): void {
  const side = effectiveHandSide();
  const prev = AppStorage.get<boolean>(HAND_SIDE_EFFECTIVE_KEY);
  AppStorage.setOrCreate<boolean>(HAND_SIDE_EFFECTIVE_KEY, side === 'left');
  if (prev === (side === 'left')) return;
  for (let i = 0; i < listeners.length; i++) {
    try {
      listeners[i](side);
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'holding_hand: listener failed: %{public}s', JSON.stringify(error));
    }
  }
}

/** 页面注册变化回调（`aboutToAppear`），离开时务必 `offHandSideChange`。 */
export function onHandSideChange(cb: (side: HandSide) => void): void {
  if (listeners.indexOf(cb) < 0) listeners.push(cb);
}

/**
 * 重新发布生效侧（v0.30.7）：设置页改完 `fab_side` 后调用 ——
 * 首页 / 市场是常驻 Tab，不会重建，必须靠 publish 的监听器同步翻转。
 * ★ v0.32.2：设置页的「握持方式」入口已移除，本函数**暂时没有调用方**，
 *   保留给后续浮层（比如新的底部悬浮控件）复用；不要当死代码删。
 */
export function refreshHandSide(): void {
  publish();
}

export function offHandSideChange(cb: (side: HandSide) => void): void {
  const idx = listeners.indexOf(cb);
  if (idx >= 0) listeners.splice(idx, 1);
}

/**
 * 冷启动初始化（EntryAbility.onCreate）：读回上一次识别结果 + 发布生效侧。
 * `fabSide` 三态已由 EntryAbility 写进 AppStorage，这里只补识别值。
 */
export function initHandSide(context: common.UIAbilityContext): void {
  appContext = context;
  detected = loadDetected();
  publish();
}

/**
 * 强制指定一侧（调试演示用）：`null` 取消强制。
 * ★ v0.32.2：设置页里的长按 / 「握持演示（仅调试）」入口已移除，本函数暂时无 UI 入口，
 *   只保留 API 供后续浮层复用。
 */
export function forceHandSide(side: HandSide | null): void {
  forced = side;
  hilog.info(DOMAIN, TAG, 'holding_hand: forced side=%{public}s', side === null ? 'none' : side);
  publish();
}

/** 调试演示手势：循环 强制左 → 强制右 → 取消强制。 */
export function cycleForcedHandSide(): HandSide | null {
  if (forced === null) {
    forceHandSide('left');
  } else if (forced === 'left') {
    forceHandSide('right');
  } else {
    forceHandSide(null);
  }
  return forced;
}

/** 是否处于强制演示态（设置页文案据此加「调试」后缀）。 */
export function forcedHandSide(): HandSide | null {
  return forced;
}

/**
 * 订阅握持变化。可重复调用（重复调用只注册一次）。
 * ★ 只在应用可见时调（EntryAbility.onForeground / onWindowStageCreate）；
 *   `onBackground` 调 `stopHoldingWatch`，避免后台常驻耗电。
 */
export function startHoldingWatch(): void {
  if (watching) return;
  try {
    const cb: Callback<motion.HoldingHandStatus> = (status: motion.HoldingHandStatus): void => {
      // 只认单手握持：NOT_HELD / BOTH_HANDS_HELD / UNKNOWN_STATUS 一律保持当前值
      // （双手握持时切到任一侧都会让按钮在两手之间来回跳）。
      if (status === motion.HoldingHandStatus.LEFT_HAND_HELD) {
        hilog.info(DOMAIN, TAG, 'holding_hand: event=left');
        applyDetected('left');
      } else if (status === motion.HoldingHandStatus.RIGHT_HAND_HELD) {
        hilog.info(DOMAIN, TAG, 'holding_hand: event=right');
        applyDetected('right');
      } else {
        hilog.info(DOMAIN, TAG, 'holding_hand: event=ignore status=%{public}d', status);
      }
    };
    motion.on('holdingHandChanged', cb);
    watching = true;
    hilog.info(DOMAIN, TAG, 'holding_hand: on ok');
  } catch (error) {
    watching = false;
    const be = error as BusinessError;
    hilog.warn(DOMAIN, TAG, 'holding_hand: on failed code=%{public}d msg=%{public}s',
      be.code ?? -1, be.message ?? 'unknown');
  }
}

function applyDetected(side: HandSide): void {
  if (detected === side) {
    // 同值重复上报：不落盘、不重排，只保证 AppStorage 有值（冷启动首帧没写进的时候）。
    publish();
    return;
  }
  detected = side;
  saveDetected(side);
  publish();
}

/** 退订（应用进后台 / 窗口销毁）。未注册时静默返回。 */
export function stopHoldingWatch(): void {
  if (!watching) return;
  try {
    motion.off('holdingHandChanged');
    hilog.info(DOMAIN, TAG, 'holding_hand: off ok');
  } catch (error) {
    const be = error as BusinessError;
    hilog.warn(DOMAIN, TAG, 'holding_hand: off failed code=%{public}d msg=%{public}s',
      be.code ?? -1, be.message ?? 'unknown');
  }
  watching = false;
}

/** 诊断用：`hdc shell hilog | grep holding_hand` 能一眼看出订阅是否成功。 */
export function holdingWatchActive(): boolean {
  return watching;
}
