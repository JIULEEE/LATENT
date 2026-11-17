/**
 * 做什么：把一个 http(s) 地址交给系统里的其他应用（默认浏览器）打开 —— 全应用唯一的「外链」出口。
 * 依赖谁：@kit.AbilityKit（common.UIAbilityContext.startAbility）、@kit.ArkUI（promptAction 失败提示）、
 *         @kit.BasicServicesKit（BusinessError 取错误码）、@kit.PerformanceAnalysisKit（hilog）。
 * 被谁用：pages/PrivacyPage（只读政策页「用浏览器打开完整政策」）、pages/AboutDetailPage（「隐私政策」行）、
 *         pages/S6Settings（「加入 QQ 群反馈」行 → joinQQGroup）。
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

/** LATENT 官方 QQ 反馈群号（v0.56.1，设置页「加入 QQ 群反馈」行；UI 文案展示用，改群号只改这里）。 */
export const QQ_GROUP_NUMBER: string = '1014548812';

/**
 * 加群短链（v0.56.3 全应用唯一出口，两条回落路径共用；换群只改这一行）。
 * ★ 群号 1014548812 =【潜影交流群】，链接由 QQ 群「分享→复制链接」生成，不是自己拼的。
 */
export const QQ_GROUP_JOIN_URL: string = 'https://qm.qq.com/q/vf1J8Fgd6a';

/**
 * 加入 QQ 反馈群：拉起 QQ 进群页，失败回落浏览器（v0.56.1，用户原话「可以拉起 qq，然后进入加群的界面」）。
 *
 * ★ 为什么用 `qm.qq.com/q/xxxx` 短链，而不是 `qun.qq.com/join.html?grp=群号`（v0.56.3 真机实测换的）：
 *   鸿蒙 QQ（com.tencent.mqq）**没有认领 qun.qq.com 这个域名** —— 真机 2NP0224A10015764 上，
 *   `qun.qq.com/join.html?...&grp=1014548812` 裸 want 直接 reject（无匹配 ability），
 *   回落浏览器打开的也不是加群界面。而 `qm.qq.com/q/vf1J8Fgd6a` 用
 *   `aa start -U` 实测能直接拉起 QQ 并停在加群页（hilog 里 mqq 进程首帧渲染、NavDestination 获焦）。
 *   所以这里换成短链；`QQ_GROUP_NUMBER` 仍保留，只作 UI 文案展示。
 * ★ 为什么①必须显式指定包名 + abilityName（v0.56.3 真机 2NP0224A10015764 双次实证）：
 *   应用内 `startAbility` 的**隐式** https want 会被「https 默认处理者（浏览器）」抢先解析——
 *   真机点行后 hilog 打出 `handled by qq/app-linking`（startAbility 没 reject），
 *   但 `aa dump -l` 里 FOREGROUND 的是 `com.huawei.hmos.browser`（qun.qq.com 群主页网页），
 *   `com.tencent.mqq` 还在 BACKGROUND。`aa start -U` 命令行能拉起 QQ ≠ 应用内隐式 want 也能。
 *   只给 `bundleName + action + uri`（不给 abilityName）仍不够：真机 reject **16000019**——
 *   QQ 的 qm.qq.com skill 是 `domainVerify:true` 的 App Linking，普通隐式匹配不通过。
 *   `bundleName:'com.tencent.mqq' + abilityName:'EntryAbility' + uri` 显式直达（`aa start -b -a -U`
 *   实测 mqq FOREGROUND、QQ 原生群页），跳过 skill 匹配，装了 QQ 必进 QQ。
 * ★ 为什么②裸 want 仍保留：
 *   QQ 包名/ability 变更或显式 want 被策略拒绝时，隐式匹配是第二道机会；
 *   带上 browsable entity 反而会弹「选择打开方式」，所以裸 want。
 * ★ 为什么③回落 openUrl：
 *   没装 QQ（16000001/16000019 无匹配 ability）时①②都 reject，交给浏览器打开同一短链——
 *   qm.qq.com 短链在浏览器里会续跳 qun.qq.com 群主页（真机截图实证页面正确），
 *   入口不至于点了没反应（审核「假入口」项）。openUrl 自己已有 toast，这里不重复弹。
 * @returns true = 已交给 QQ 或浏览器（不代表进群成功）；false = 三条路都没走通（已 toast）。
 *          **永不 reject**，调用方（S6Settings）不需要 try/catch。
 */
export async function joinQQGroup(context: common.UIAbilityContext): Promise<boolean> {
  const url = QQ_GROUP_JOIN_URL;
  // ① 显式目标 want：包名 + abilityName 直达 QQ EntryAbility，跳过隐式匹配与 domainVerify skill 匹配。
  try {
    await context.startAbility({
      bundleName: 'com.tencent.mqq',
      abilityName: 'EntryAbility',
      action: 'ohos.want.action.viewData',
      uri: url
    });
    hilog.info(DOMAIN, TAG, 'joinQQGroup step1 explicit qq want ok url=%{public}s', url);
    return true;
  } catch (error) {
    // 16000001 目标不存在（没装 QQ）、16000019 没有匹配的 ability。
    const code1 = (error as BusinessError).code;
    hilog.warn(DOMAIN, TAG, 'joinQQGroup step1 explicit qq want failed code=%{public}d, try implicit', code1);
  }
  // ② 裸 viewData want（不带 browsable entity）：隐式匹配，装了 QQ 且注册 App Linking 的设备仍可直达。
  try {
    await context.startAbility({
      action: 'ohos.want.action.viewData',
      uri: url
    });
    hilog.info(DOMAIN, TAG, 'joinQQGroup step2 implicit want ok url=%{public}s', url);
    return true;
  } catch (error) {
    // 16000001 没有能处理该 uri 的 ability（没装 QQ）、16000019 没有匹配的 ability。
    const code2 = (error as BusinessError).code;
    hilog.warn(DOMAIN, TAG, 'joinQQGroup step2 implicit failed code=%{public}d, fallback to browser', code2);
    const opened = await openUrl(context, url);
    hilog.info(DOMAIN, TAG, 'joinQQGroup step3 browser fallback opened=%{public}s', `${opened}`);
    return opened;
  }
}
