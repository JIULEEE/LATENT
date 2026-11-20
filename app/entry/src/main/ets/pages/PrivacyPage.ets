/**
 * 做什么：**只读**隐私政策页（v0.49.x 起）。正文摘要 + 「用浏览器打开完整政策」，返回上一页。
 *         不再承担首启同意门禁：首次启动的隐私声明由 AGC 隐私托管弹出。
 * 依赖谁：services/privacyService（仅 PRIVACY_URL 常量）、services/openUrl（外链）、
 *         components/GlassTopBar、theme/tokens、components/motion、@kit.AbilityKit、@kit.ArkUI。
 * 被谁用：main_pages.json 注册；**应用内暂无入口**（设置 → 关于 →「隐私政策」直接外链 PRIVACY_URL，
 *         不再进本页）。保留它只作为可被系统深链/后续入口复用的只读页。
 *
 * ★ 为什么删掉「同意/不同意」：已接入 AGC 隐私托管，官方会在首次启动弹出标准隐私声明；
 *   应用再自绘一套同意页就是「双弹窗」，华为审核通知明确要求删除自建弹窗。
 *   因此本页不写任何同意态（本地同意键已随 v0.49.x 一并删除），也不阻断启动链。
 * ★ 正文为什么搬走：条款写在 App 里就必然与公网政策、AGC 表单三处文案打架；单一事实源 = PRIVACY_URL。
 * ★ 文案与产物一致：本应用 `module.json5` 无 `requestPermissions`、无 INTERNET 权限，改代码时若加权限，这里的摘要必须同步改。
 */
import { common } from '@kit.AbilityKit';
import { router } from '@kit.ArkUI';
import { HdsNavigation, HdsNavigationTitleMode } from '@kit.UIDesignKit';
import { cutoutShift, glassBarInset, GLASS_SAFE_AREA_EDGES, GLASS_SAFE_AREA_TYPES, glassTitleBar } from '../components/GlassTopBar';
import { OPEN_URL_FAILED, openUrl } from '../services/openUrl';
import { PRIVACY_URL } from '../services/privacyService';
import { DARK, FONT_FAMILY, RADIUS, SPACE, TYPE } from '../theme/tokens';
import { pageCurve } from '../components/motion';

@Entry
@ComponentV2
struct PrivacyPage {
  /** 外链打不开时的提示（没有浏览器/设备策略禁止），比静默无反应可查。 */
  @Local linkNote: string = '';
  /** 液态玻璃可用与否：与设置页同源。 */
  @Local hasImmersive: boolean = false;

  // AGENTS §1.4：每个 @Entry 页都必须挂统一淡入淡出转场。
  pageTransition() {
    PageTransitionEnter({ duration: 320, curve: pageCurve() }).opacity(0);
    PageTransitionExit({ duration: 320, curve: pageCurve() }).opacity(0)
      .onExit((type: RouteType, progress: number) => {
        if (progress <= 0) console.info(`[MOTION] exit PrivacyPage start t=${Date.now()}`);
        if (progress >= 1) console.info(`[MOTION] exit PrivacyPage end t=${Date.now()}`);
      });
  }

  aboutToAppear(): void {
    this.hasImmersive = (AppStorage.get<number>('materialTypes') ?? -1) > 0;
  }

  /** 返回键 = 回上一页（本页是普通二级页，不再有「不同意=退出应用」的语义）。 */
  onBackPress(): boolean {
    router.back();
    return true;
  }

  /**
   * 打开公网政策：正文的单一事实源，和 AGC 上架表单里填的必须是同一个 URL。
   * 走 services/openUrl（startAbility + entity.system.browsable）—— 本应用无 INTERNET 权限，
   * 不能用 Web 组件内嵌；失败由 openUrl toast，这里再补一行行内提示。
   */
  private openPolicy(): void {
    if (PRIVACY_URL.length === 0) {
      this.linkNote = '政策链接未配置';
      return;
    }
    const context = getContext(this) as common.UIAbilityContext;
    openUrl(context, PRIVACY_URL).then((opened: boolean) => {
      this.linkNote = opened ? '' : OPEN_URL_FAILED;
    });
  }

  build() {
    HdsNavigation() {
      Column() {
        Blank()

        Text('潜影')
          .fontFamily(FONT_FAMILY)
          .fontSize(28)
          .fontWeight(FontWeight.Medium)
          .fontColor(DARK.textPrimary)
          .letterSpacing(5)
        // 一句摘要代替原来的 6 条正文：细节以公网政策为准，这里只回答「我的照片去哪了」。
        Text('照片不会离开这台手机：显影、印相、导出全部在本机完成，应用没有联网权限，不申请任何系统权限，也不收集任何信息。')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.textSecondary)
          .lineHeight(22)
          .width('100%')
          .padding(SPACE.l)
          .backgroundColor(DARK.bgSurface)
          .borderRadius(RADIUS.card)
          .margin({ top: SPACE.xxl })

        // 政策链接未配置时置灰：不假装能点，也不弹一个空页。
        Text(PRIVACY_URL.length > 0 ? '用浏览器打开完整政策' : '政策链接未配置')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.captionSize)
          .fontColor(PRIVACY_URL.length > 0 ? DARK.accentInk : DARK.textTertiary)
          .height(44)
          .width('100%')
          .textAlign(TextAlign.Center)
          .margin({ top: SPACE.m })
          .enabled(PRIVACY_URL.length > 0)
          .onClick(() => {
            this.openPolicy();
          })

        if (this.linkNote.length > 0) {
          Text(this.linkNote)
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.microSize)
            .fontColor(DARK.warnText)
            .width('100%')
            .textAlign(TextAlign.Center)
        }

        Blank()
      }
      .width('100%')
      .height('100%')
      // 玻璃条是浮层：顶部让出状态栏 + 条高 + 呼吸（原来是手写的 SPACE.xl，字会被压）
      .padding({ left: SPACE.pageH, right: SPACE.pageH, top: glassBarInset(), bottom: SPACE.l })
      .backgroundColor(DARK.bgBase)
    }
    // 统一玻璃顶栏；本页是普通二级页，显示返回箭头（v0.49.x：返回 = router.back()）。
    .mode(NavigationMode.Stack)
    .titleMode(HdsNavigationTitleMode.MINI)
    .hideBackButton(false)
    .titleBar(glassTitleBar('隐私与数据', '政策正文在浏览器打开', this.hasImmersive))
    .ignoreLayoutSafeArea(GLASS_SAFE_AREA_TYPES, GLASS_SAFE_AREA_EDGES)
    // 挖孔兜底：整页下移「挖孔超出状态栏」那一段（保持左对齐）。
    .padding({ top: cutoutShift() })
    .backgroundColor(Color.Transparent)
    .width('100%')
    .height('100%')
  }
}
