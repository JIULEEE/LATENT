/**
 * 做什么：系统栏（状态栏 + 底部导航条）显隐的**唯一出口**。
 * 依赖谁：@kit.ArkUI(window)、@kit.AbilityKit、@kit.PerformanceAnalysisKit。
 * 被谁用：entryability/EntryAbility（冷启动回填）、pages/S6Settings（开关热切换）、
 *          pages/S2Editor（全屏查看层进出）。
 *
 * 为什么收成一处：「真全屏」要两把 API 一起用，缺一个就只藏一半 ——
 *   1. `setWindowSystemBarEnable([])`：`navigation` 参数在 HarmonyOS **无设备支持**，
 *      只能藏状态栏；`['status','navigation']` 才是全显。
 *   2. `setSpecificSystemBarEnabled('navigationIndicator', false)`：底部导航（导航条/三键）
 *      只能靠这个名字藏（`SpecificSystemBar` 的 `'navigation'` 同样无支持）。
 * 三条页面共用同一份，避免「设置页藏了、编辑器退出又显了」这种不同步。
 *
 * ★ 生效前提：只在**布局全屏**（`setWindowLayoutFullScreen(true)`，EntryAbility 启动即调）
 *   的窗口上可靠生效；分屏/悬浮窗下调用不生效也不报错（系统文档明写），所以这里一律 catch，
 *   失败只打日志，绝不抛。
 */
import { window } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { APP_KEY } from '../model/appKeys';

const DOMAIN = 0xD005;
const TAG = 'LatentBars';

/** 冷启动回填 / 全屏层退出时读的那一个键（`AppStorage` 与 preferences 同名语义）。 */
export const IMMERSIVE_KEY = APP_KEY.IMMERSIVE_FULLSCREEN;

/** 对一个已拿到的窗口应用显隐。`hide=true` → 两条栏都不画。 */
export function applySystemBars(win: window.Window, hide: boolean): void {
  const names: Array<'status' | 'navigation'> = hide ? [] : ['status', 'navigation'];
  win.setWindowSystemBarEnable(names).then(() => {
    hilog.info(DOMAIN, TAG, 'setWindowSystemBarEnable(%{public}s) ok', hide ? '[]' : '[status,navigation]');
  }).catch((error: Error) => {
    hilog.warn(DOMAIN, TAG, 'setWindowSystemBarEnable(%{public}s) failed: %{public}s',
      hide ? '[]' : '[status,navigation]', error.message);
  });
  // 底部导航条（含三键）只有这个名字管得住；单独调用，上面那条失败也不影响它。
  win.setSpecificSystemBarEnabled('navigationIndicator', !hide).then(() => {
    hilog.info(DOMAIN, TAG, 'navigationIndicator enable=%{public}d ok', hide ? 0 : 1);
  }).catch((error: Error) => {
    hilog.warn(DOMAIN, TAG, 'navigationIndicator enable=%{public}d failed: %{public}s',
      hide ? 0 : 1, error.message);
  });
}

/**
 * 全屏查看层进出时留痕：`enter` / `enter-skip` / `exit`。
 * 设备上一条 `hdc shell hilog -x | grep LatentBars` 就能还原「谁在什么时候改了栏」，
 * 排查「退出全屏层后栏没回来」时不用再猜是哪一侧漏调。
 */
export function logBars(event: string): void {
  hilog.info(DOMAIN, TAG, 'viewer fullscreen: %{public}s', event);
}

/**
 * 页面侧入口：自己不持有窗口句柄，用 `getLastWindow` 拿主窗。
 * `hide=true` 用于「沉浸全屏」开关打开后即时生效；`false` 恢复两条栏。
 */
export function applySystemBarsOf(context: common.UIAbilityContext, hide: boolean): void {
  window.getLastWindow(context).then((win: window.Window) => {
    applySystemBars(win, hide);
  }).catch((error: Error) => {
    hilog.warn(DOMAIN, TAG, 'getLastWindow failed (hide=%{public}d): %{public}s', hide ? 1 : 0, error.message);
  });
}

/**
 * 全屏查看层退出时用：恢复到**用户设置的那一态**，不是无条件显示。
 * 否则设置里开着「沉浸全屏」、从编辑器全屏层退出来，栏会莫名出现。
 */
export function restoreSystemBarsOf(context: common.UIAbilityContext): void {
  const immersive = AppStorage.get<boolean>(IMMERSIVE_KEY) ?? false;
  applySystemBarsOf(context, immersive);
}

/**
 * 挖孔/刘海占据的顶部与左侧避让（vp）。
 *
 * ★ 为什么必须单独读 `TYPE_CUTOUT`：`TYPE_SYSTEM` 只描述**系统栏**，挖孔本身不在里面。
 *   隐藏状态栏（沉浸全屏）后 `TYPE_SYSTEM.topRect` 归零，HDS 标题条就贴到窗口 y=0，
 *   顶部居中的挖孔正好压住「编辑界面说明」这种左对齐大标题（Pura 80 Pro+ / Mate X5 展开态驳回）。
 *   `TYPE_CUTOUT` 与系统栏显隐无关，隐藏栏后仍返回挖孔矩形，是唯一可靠的来源。
 */
export interface CutoutInset {
  /** 顶部挖孔带高度（vp）：标题/内容下移的最小值。 */
  top: number;
  /** 左侧挖孔宽度（vp）：横屏或左侧挖孔时要额外让出的左内边距。 */
  left: number;
}

/** AppStorage 键：`EntryAbility.updateAvoidArea` 写入，页面同步读（与 statusBarVp 同一套）。 */
export const CUTOUT_TOP_KEY = APP_KEY.CUTOUT_TOP_VP;
export const CUTOUT_LEFT_KEY = APP_KEY.CUTOUT_LEFT_VP;

/**
 * 从已拿到的窗口读挖孔避让并发布到 AppStorage + 打日志。
 * 只在 EntryAbility 的 `updateAvoidArea`（窗口就绪后 / `avoidAreaChange`）调；失败不抛。
 */
export function readCutoutInset(win: window.Window): CutoutInset {
  let top = 0;
  let left = 0;
  try {
    const cutout = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_CUTOUT);
    top = win.getUIContext().px2vp(cutout.topRect.height);
    left = win.getUIContext().px2vp(cutout.leftRect.width);
    AppStorage.setOrCreate<number>(CUTOUT_TOP_KEY, top);
    AppStorage.setOrCreate<number>(CUTOUT_LEFT_KEY, left);
    hilog.info(DOMAIN, TAG, 'cutout area topPx=%{public}d leftPx=%{public}d topVp=%{public}d leftVp=%{public}d',
      cutout.topRect.height, cutout.leftRect.width, Math.round(top), Math.round(left));
  } catch (e) {
    hilog.warn(DOMAIN, TAG, 'cutout area unavailable: %{public}s', JSON.stringify(e));
  }
  return { top: top, left: left };
}

/** 页面同步入口：读 `readCutoutInset()` 发布的 AppStorage 值（未就绪时 0）。 */
export function cutoutInset(): CutoutInset {
  return {
    top: AppStorage.get<number>(CUTOUT_TOP_KEY) ?? 0,
    left: AppStorage.get<number>(CUTOUT_LEFT_KEY) ?? 0
  };
}

/** 顶部挖孔高度（vp），自绘标题页直接用：`topInset()` 之外只需这一项。 */
export function cutoutTopInset(): number {
  return AppStorage.get<number>(CUTOUT_TOP_KEY) ?? 0;
}
