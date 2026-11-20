/**
 * 做什么：S0 启动页；只做「项目库就绪 + 字标」这一件事，然后进首页。
 * 依赖谁：services/projectStore、theme/tokens、@kit.ArkUI。
 * 被谁用：EntryAbility 首屏与 main_pages。
 *
 * ★ 引擎不在这里创建（设计 07 §5）：首页不需要引擎，进编辑器才 boot，
 *   否则冷启动要多付 create + warm_up 的 ~800 ms，FR-23 的 ≤600 ms 直接不成立。
 */
import { common } from '@kit.AbilityKit';
import { router } from '@kit.ArkUI';
import { loadOnboardingSeen } from '../services/debugService';
import { projectStore } from '../services/projectStore';
import { DARK, FONT_FAMILY, FONT_TABULAR, SPACE, TYPE } from '../theme/tokens';
import { pageCurve } from '../components/motion';

/** 字标至少停留这么久，避免闪一下黑屏。 */
const SPLASH_MIN_MS = 260;

@Entry
@ComponentV2
struct S0Splash {
  @Local note: string = '正在打开项目库…';

  aboutToAppear(): void {
    const started = Date.now();
    const context = getContext(this) as common.UIAbilityContext;
    projectStore(context).countProjects().then((count: number) => {
      this.note = count > 0 ? `${count} 张照片` : '还没有照片';
      this.leave(started);
    }).catch(() => {
      this.note = '项目库不可用';
      this.leave(started);
    });
  }

  private leave(started: number): void {
    const rest = SPLASH_MIN_MS - (Date.now() - started);
    // ★ v0.49.x：首启隐私声明由 AGC 隐私托管弹出，应用不再自建隐私门禁
    // （自建页会与托管弹窗叠成「双弹窗」，华为审核通知要求删除）。
    // 启动链只剩「看过使用指南没有」这一个判断。
    const context = getContext(this) as common.UIAbilityContext;
    const target = loadOnboardingSeen(context) ? 'pages/MainPage' : 'pages/OnboardingPage';
    setTimeout(() => {
      // v0.46.2：replaceUrl 在 API 20 上不触发 pageTransition（实测 onEnter/onExit 均不回调，
      // 首跳仍是单帧），改成 pushUrl 让 320ms 淡入真正生效，转场结束后再清掉启动页。
      // v0.59.21：clear 的延时 300 → 400，必须长于 320ms 的出场转场。
      router.pushUrl({ url: target }).then(() => {
        setTimeout(() => {
          router.clear();
        }, 400);
      }).catch(() => {
        // 跳转失败只能停在启动页，下一次点击/重启再试。
      });
    }, rest > 0 ? rest : 0);
  }

  // AGENTS §1.4：启动链首跳也必须挂转场，否则 replaceUrl 会单帧瞬切（历史 48ms 驳回）。
  pageTransition() {
    PageTransitionEnter({ duration: 320, curve: pageCurve() }).opacity(0);
    PageTransitionExit({ duration: 320, curve: pageCurve() }).opacity(0)
      .onExit((type: RouteType, progress: number) => {
        if (progress <= 0) console.info(`[MOTION] exit S0Splash start t=${Date.now()}`);
        if (progress >= 1) console.info(`[MOTION] exit S0Splash end t=${Date.now()}`);
      });
  }

  build() {
    Column() {
      Blank()
      Text('潜影')
        .fontFamily(FONT_FAMILY)
        .fontSize(34)
        .fontWeight(FontWeight.Medium)
        .fontColor(DARK.textPrimary)
        .letterSpacing(6)
        .fontFeature(FONT_TABULAR)
      Text('SPEKTRA FILM ENGINE')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textSecondary)
        .letterSpacing(1.2)
        .margin({ top: SPACE.s })

      Text(this.note)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.captionSize)
        .fontColor(DARK.textTertiary)
        .margin({ top: SPACE.xxxl })

      Blank()
      Text('M1 · ARM64')
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textTertiary)
        .margin({ bottom: SPACE.xl })
    }
    .width('100%')
    .height('100%')
    .padding({ left: SPACE.pageH, right: SPACE.pageH })
    .backgroundColor(DARK.bgBase)
  }
}
