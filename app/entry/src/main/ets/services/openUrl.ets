/**
 * 做什么：把一个 http(s) 地址交给系统里的其他应用（默认浏览器）打开 —— 全应用唯一的「外链」出口。
 * 依赖谁：@kit.AbilityKit（common.UIAbilityContext.startAbility）、@kit.ArkUI（promptAction 失败提示）、
 *         @kit.BasicServicesKit（BusinessError 取错误码）、@kit.PerformanceAnalysisKit（hilog）。
 * 被谁用：pages/PrivacyPage（只读政策页「用浏览器打开完整政策」）、pages/AboutDetailPage（「隐私政策」行）。
 *
 * ★ 为什么走 startAbility 隐式 want，而不是应用内 Web 组件内嵌：
 *   `module.json5` 没有 `ohos.permission.INTERNET`（隐私政策里「不联网」这句就靠它成立）。
 *   Web 组件加载公网页面必须申请 INTERNET；而拉起**已安装的浏览器**是跨应用跳转，
 *   联网的是浏览器自己，本应用不需要任何权限 —— 所以选外部浏览器方案。
 * ★ 为什么 action 是 `ohos.want.action.viewData`：
 *   `action.system.browsable` 在 SDK 里**不存在** —— `browsable` 只是 entity
 *   （`@ohos.ability.wantConstant.d.ts:290` `ENTITY_BROWSABLE = 'entity.system.browsable'`）。
 *   浏览器只认「viewData + entity.system.browsable + uri」，与 `components/ExportPanel.ets:326`
 *   打开文件用的是同一个 action。
 * ★ 为什么失败要 toast：没有浏览器 / 设备策略禁止时 startAbility 会 reject。
 *   静默 return 就是「假入口」，比没有链接更糟（审核项），所以这里统一 toast + 返回 false，
 *   调用页可以再补一行行内提示。
 */
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { promptAction } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';

const TAG = 'LatentOpenUrl';
const DOMAIN = 0xA100;

/** 打不开时的统一文案（页面行内提示与 toast 共用，避免两处写不一样）。 */
export const OPEN_URL_FAILED: string = '未能打开浏览器，请检查系统默认浏览器设置';

/**
 * 只放行 http(s)：`uri` 为空或写错 scheme 时隐式 want 必然匹配失败，
 * 提前拦下比让系统抛一个看不懂的错误码好。
 */
function isHttpUrl(url: string): boolean {
  return url.startsWith('https://') || url.startsWith('http://');
}

/**
 * 用系统浏览器打开 url。
 * @returns true = 已交给某个应用（不代表页面加载成功）；false = 没打开（已 toast）。
 *          **永不 reject**：调用方不需要再包 try/catch，也不会因为这里断掉点击链路。
 */
export async function openUrl(context: common.UIAbilityContext, url: string): Promise<boolean> {
  if (!isHttpUrl(url)) {
    hilog.warn(DOMAIN, TAG, 'reject non-http url=%{public}s', url);
    promptAction.showToast({ message: OPEN_URL_FAILED });
    return false;
  }
  try {
    await context.startAbility({
      action: 'ohos.want.action.viewData',
      entities: ['entity.system.browsable'],
      uri: url
    });
    return true;
  } catch (error) {
    // 常见码：16000001 目标不存在（没装浏览器）、16000019 没有匹配的 ability。
    hilog.warn(DOMAIN, TAG, 'open url failed code=%{public}d url=%{public}s',
      (error as BusinessError).code, url);
    promptAction.showToast({ message: OPEN_URL_FAILED });
    return false;
  }
}
