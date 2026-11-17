/**
 * 做什么：皮肤生效的**系统层唯一出口**——冷启动读偏好回填活色板，运行期切换时写偏好 + 色档 + 窗口底色。
 * 依赖谁：@kit.AbilityKit（common / ConfigurationConstant）、@kit.ArkUI（window）、
 *         @kit.PerformanceAnalysisKit（hilog）、theme/active、theme/palettes、theme/tokens。
 * 被谁用：entryability/EntryAbility.ets（冷启动）、后续皮肤选择 UI（运行期切换）。
 *
 * ★ 页面永远不调这里的函数：它们只改 `theme/tokens.ets#DARK` 活对象，V2 组件自动重绘。
 * ★ 所有窗口/色档调用都吞异常：切皮肤失败只影响本次观感，不能把用户踢出页面。
 */
import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { applyTheme, currentThemeId, isDarkTheme, loadThemeId, saveThemeId } from '../theme/active';
import type { ThemeId } from '../theme/palettes';
import { DARK } from '../theme/tokens';

const DOMAIN = 0xD005;
const TAG = 'LatentM1';
/** 系统栏内容色（图标/文字）：深色皮肤提亮，浅色皮肤用墨色。与 EntryAbility 冷启动同一口径。 */
const BAR_CONTENT_DARK = '#F2F2F4';
const BAR_CONTENT_LIGHT = '#1B1A16';

/** 当前皮肤下系统栏内容色（系统层唯一来源：EntryAbility 冷启动也调它）。 */
export function barContentColor(): string {
  return isDarkTheme(currentThemeId()) ? BAR_CONTENT_DARK : BAR_CONTENT_LIGHT;
}

/**
 * 冷启动回填：读 preferences 里的皮肤 id 并写进活色板（`DARK`）。
 * 必须在任何页面创建前调用，且**不落盘**（没有新选择，写回只会多一次 I/O）。
 */
export function bootTheme(context: common.UIAbilityContext): void {
  applyTheme(loadThemeId(context));
}

/**
 * 运行期切换皮肤：改活对象（触发全站重绘）→ 写偏好 → 改进程色档 → 改窗口底色/系统栏。
 * 失败项逐条 hilog.warn，不向调用方抛。
 */
export async function applyAppTheme(context: common.UIAbilityContext, id: ThemeId): Promise<void> {
  applyTheme(id);
  saveThemeId(context, id);
  try {
    context.getApplicationContext().setColorMode(
      isDarkTheme(id) ? ConfigurationConstant.ColorMode.COLOR_MODE_DARK
        : ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT);
  } catch (e) {
    hilog.warn(DOMAIN, TAG, 'setColorMode failed: %{public}s', JSON.stringify(e));
  }
  try {
    const win = await window.getLastWindow(context);
    win.setWindowBackgroundColor(DARK.bgBase);
    await win.setWindowSystemBarProperties({
      statusBarColor: DARK.bgBase,
      navigationBarColor: DARK.bgBase,
      statusBarContentColor: barContentColor(),
      navigationBarContentColor: barContentColor()
    });
  } catch (e) {
    hilog.warn(DOMAIN, TAG, 'window theme colors failed: %{public}s', JSON.stringify(e));
  }
}
