/**
 * 做什么：首次使用指南（4 步，左右滑 + 底部圆点 + 跳过 + 下一步/开始使用）。
 *         只在首启（隐私同意之后）自动出现一次；设置 → 帮助 → 使用指南可重看。
 * 依赖谁：services/debugService（`latent_onboarding_seen_v1`）、theme/tokens、components/motion、@kit.ArkUI。
 * 被谁用：S0Splash（首启）、S6Settings（重看）。
 *
 * ★ 为什么是 4 步而不是把每个滑杆都讲一遍：首用只需要「先干什么」的路径，
 *   参数含义在「设置 → 编辑界面说明」里逐条写，两个入口分工，不重复。
 * ★ 插图不用外部素材：仓库没有 UI 插画，用系统 Symbol + 已有胶片/相纸封面 + 纯排版，
 *   避免为一个一次性页面引入图片资源（也就不需要新增 rawfile）。
 * ★ 状态写完才离开：`saveOnboardingSeen` 失败也继续走，最多下次再看一遍，不能卡在引导页。
 */
import { common } from '@kit.AbilityKit';
import { router } from '@kit.ArkUI';
import {
  HdsNavigation,
  HdsNavigationMenuContentOptions,
  HdsNavigationMenuItemOptions,
  HdsNavigationTitleMode,
  TextStyleMode
} from '@kit.UIDesignKit';
import { cutoutShift, glassBarInset, GLASS_SAFE_AREA_EDGES, GLASS_SAFE_AREA_TYPES, glassTitleBar } from '../components/GlassTopBar';
import { saveOnboardingSeen } from '../services/debugService';
import { DARK, FONT_FAMILY, METRICS, RADIUS, SPACE, TYPE } from '../theme/tokens';
import { pageCurve } from '../components/motion';
import { APP_KEY } from '../model/appKeys';

/** 从设置重看时传 `{ replay: true }`，结束时 back() 而不是 replace 到首页。 */
interface OnboardingParams {
  replay?: boolean;
}

class OnboardingStep {
  kicker: string;
  title: string;
  body: string;
  tip: string;

  constructor(kicker: string, title: string, body: string, tip: string) {
    this.kicker = kicker;
    this.title = title;
    this.body = body;
    this.tip = tip;
  }
}

const STEPS: OnboardingStep[] = [
  new OnboardingStep(
    '第 1 步 / 4 · 导入',
    '先放一张照片进来',
    '首页点「＋ 导入照片」，从系统相册选一张；也可以在别的 App 里把照片分享到潜影。导入后随时能回首页换图。',
    '相机 RAW 和 16bit TIFF 也能进：长按「＋」走文件选择器。'
  ),
  new OnboardingStep(
    '第 2 步 / 4 · 选材料',
    '胶片决定味道，相纸决定落点',
    '编辑器底部胶囊切到「材料」，再在最底行的子切换里挑「胶片」或「相纸」：胶片决定味道，相纸决定落点。选中的卡片有琥珀色描边；换胶片要重建负片，约 2 秒。',
    '相纸卡片会用你的照片实时试印；拿不准就先选 Portra Endura。'
  ),
  new OnboardingStep(
    '第 3 步 / 4 · 调整',
    '先印相，再动前期',
    '「印相」只重印，很快：曝光、M / Y 滤镜、预闪、局部对比。「前期」改的是负片本身：颗粒、光晕、DIR 耦合、宽容度，每次约 2 秒。',
    '照片右上角的分屏开关能左右对比调前 / 调后；直方图浮钮在左上角。'
  ),
  new OnboardingStep(
    '第 4 步 / 4 · 导出',
    '导出，或者直接分享',
    '右上角「导出」选档位：分享 3400 最快；原尺寸保留细节；24MP 最慢。16bit TIFF 和 3D LUT 落在文件里，可再交给别的软件。',
    '导出中可以离开页面，任务会继续；回来还能顺手存一张参数卡。'
  )
];

@Entry
@ComponentV2
struct OnboardingPage {
  @Local index: number = 0;
  /** 从设置进来重看：结束后回设置，而不是 replace 到首页。 */
  @Local replay: boolean = false;
  /** 液态玻璃可用与否：与设置页同源。 */
  @Local hasImmersive: boolean = false;
  private swiper: SwiperController = new SwiperController();

  aboutToAppear(): void {
    const params = router.getParams() as OnboardingParams;
    this.replay = params !== undefined && params !== null && params.replay === true;
    this.hasImmersive = (AppStorage.get<number>(APP_KEY.MATERIAL_TYPES) ?? -1) > 0;
  }

  /**
   * 右上角「跳过」：v0.30.0 起并入玻璃条的 `content.menu`（同理 S1Home 的「选择」）。
   * 最后一步不给「跳过」——下面已经是「开始使用」，两个按钮一起出现只是噪音。
   */
  private titleMenu(): HdsNavigationMenuContentOptions {
    const items: HdsNavigationMenuItemOptions[] = [];
    if (this.index < STEPS.length - 1) {
      const skip: HdsNavigationMenuItemOptions = {
        content: {
          label: '跳过',
          type: TextStyleMode.NORMAL,
          action: (): void => {
            this.finish();
          }
        }
      };
      items.push(skip);
    }
    const menu: HdsNavigationMenuContentOptions = { value: items };
    return menu;
  }

  /** 跳过 / 开始使用 / 返回键都走这里：先落状态，再离开。 */
  private finish(): void {
    const context = getContext(this) as common.UIAbilityContext;
    saveOnboardingSeen(context);
    if (this.replay) {
      router.back();
      return;
    }
    console.info(`[MOTION] onboarding finish tap t=${Date.now()}`);
    // v0.47.8：replaceUrl 在 API 20 上不触发 pageTransition（与 S0Splash v0.46.2 同一实测结论），
    // 首启「使用指南 → 首页」因此是单帧瞬切（审核：2 帧 / 6ms）。改 pushUrl 让 320ms 淡入生效，
    // 转场结束后再 clear() 把引导页从栈里清掉（否则返回键会回到已看过的指南）。
    // v0.59.21：clear 的延时 300 → 400，必须长于 320ms 的出场转场，否则会截断尾段。
    router.pushUrl({ url: 'pages/MainPage' }).then(() => {
      setTimeout(() => {
        router.clear();
      }, 400);
    }).catch(() => {
      // 跳转失败就停在引导页，用户再点一次；不把状态回滚
    });
  }

  /** 系统返回键：首启时等同「跳过」，重看时正常返回。 */
  onBackPress(): boolean {
    if (this.replay) {
      router.back();
      return true;
    }
    this.finish();
    return true;
  }

  private next(): void {
    if (this.index >= STEPS.length - 1) {
      this.finish();
      return;
    }
    this.index = this.index + 1;
    this.swiper.changeIndex(this.index);
  }

  /** 页码点：点哪页跳哪页，省得一步步滑。 */
  private jump(index: number): void {
    if (index === this.index) return;
    this.index = index;
    this.swiper.changeIndex(index);
  }

  // -------------------------------------------------------------------------
  // 插图：四步各一块，全部由 Symbol / 已有封面 / 排版组成
  // -------------------------------------------------------------------------

  /** 第 1 步：一张虚线「＋ 导入照片」空卡，模拟首页入口。 */
  @Builder
  visualImport() {
    Stack() {
      Column({ space: SPACE.s }) {
        Stack() {
          SymbolGlyph($r('sys.symbol.plus'))
            .fontSize(28)
            .fontColor([DARK.accentInk])
        }
        .width(56)
        .height(56)
        .borderRadius(28)
        .backgroundColor(DARK.accentGhost)

        Text('导入照片')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.bodySize)
          .fontColor(DARK.textPrimary)
        Text('首页 · 右下角 ＋')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
      }
      .padding({ left: SPACE.xxl, right: SPACE.xxl, top: SPACE.xl, bottom: SPACE.xl })
      .justifyContent(FlexAlign.Center)
      .borderRadius(RADIUS.card)
      .border({ width: 1, color: DARK.lineStrong, style: BorderStyle.Dashed })
      .margin(SPACE.l)
    }
    .width('100%')
    .height(232)
    .backgroundColor(DARK.bgSurface)
    .borderRadius(RADIUS.card)
    .border({ width: 1, color: DARK.lineSubtle })
    .clip(true)
  }

  /** 第 2 步：胶片 + 相纸两张真实封面，缩成编辑器卡片行的样子。 */
  @Builder
  visualMaterials() {
    Stack() {
      Row({ space: SPACE.l }) {
        Column({ space: SPACE.xs }) {
          Image($rawfile('spk/covers/film_kodak_portra_400.png'))
            .width(72)
            .height(90)
            .objectFit(ImageFit.Cover)
            .borderRadius(RADIUS.control)
            .border({ width: 1.5, color: DARK.accentInk })
          Text('胶片')
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.microSize)
            .fontColor(DARK.textTertiary)
        }

        Column({ space: SPACE.xs }) {
          Image($rawfile('spk/covers/paper_kodak_portra_endura.png'))
            .width(72)
            .height(90)
            .objectFit(ImageFit.Cover)
            .borderRadius(RADIUS.control)
          Text('相纸')
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.microSize)
            .fontColor(DARK.textTertiary)
        }
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .height(232)
    .backgroundColor(DARK.bgSurface)
    .borderRadius(RADIUS.card)
    .border({ width: 1, color: DARK.lineSubtle })
    .clip(true)
  }

  /** 第 3 步：三条静态滑杆示意（不是控件，不可拖），对应印相 / 前期 / 局部对比。 */
  @Builder
  mockSlider(label: string, value: string, fill: number) {
    Column({ space: 6 }) {
      Row() {
        Text(label)
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textSecondary)
        Blank()
        Text(value)
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textPrimary)
      }
      .width('100%')

      Stack({ alignContent: Alignment.Start }) {
        Column()
          .width('100%')
          .height(3)
          .borderRadius(2)
          .backgroundColor(DARK.lineSubtle)
        Column()
          .width(`${fill}%`)
          .height(3)
          .borderRadius(2)
          .backgroundColor(DARK.accent)
      }
      .width('100%')
      .height(3)
    }
    .width('100%')
  }

  @Builder
  visualAdjust() {
    Stack() {
      Column({ space: SPACE.l }) {
        this.mockSlider('印相 · 曝光', '1.00×', 38)
        this.mockSlider('印相 · M 滤镜', '0 CC', 50)
        this.mockSlider('前期 · 颗粒量', '1.00×', 46)
      }
      .width('100%')
      .padding({ left: SPACE.xl, right: SPACE.xl })
      .justifyContent(FlexAlign.Center)
    }
    .width('100%')
    .height(232)
    .backgroundColor(DARK.bgSurface)
    .borderRadius(RADIUS.card)
    .border({ width: 1, color: DARK.lineSubtle })
    .clip(true)
  }

  /** 第 4 步：导出档位清单，用符号 + 文字，不画假按钮。 */
  @Builder
  exportLine(title: string, note: string) {
    Row({ space: SPACE.m }) {
      Stack() {
        SymbolGlyph($r('sys.symbol.arrowshape_up_to_line'))
          .fontSize(16)
          .width(16)
          .height(16)
          .fontColor([DARK.accentInk])
      }
      .width(16)
      .height(16)
      Column({ space: 2 }) {
        Text(title)
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.textPrimary)
        Text(note)
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
          .maxLines(1)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  visualExport() {
    Stack() {
      Column({ space: SPACE.m }) {
        this.exportLine('分享 3400', '最快，适合发出去')
        this.exportLine('原尺寸 · 24MP', '保留细节，24MP 更慢')
        this.exportLine('16bit TIFF / 3D LUT', '落文件，交给别的软件')
      }
      .width('100%')
      .padding({ left: SPACE.xl, right: SPACE.xl })
      .justifyContent(FlexAlign.Center)
    }
    .width('100%')
    .height(232)
    .backgroundColor(DARK.bgSurface)
    .borderRadius(RADIUS.card)
    .border({ width: 1, color: DARK.lineSubtle })
    .clip(true)
  }

  @Builder
  visual(kind: number) {
    if (kind === 0) {
      this.visualImport()
    } else if (kind === 1) {
      this.visualMaterials()
    } else if (kind === 2) {
      this.visualAdjust()
    } else {
      this.visualExport()
    }
  }

  // -------------------------------------------------------------------------
  // 单页 / 底部
  // -------------------------------------------------------------------------

  @Builder
  stepPage(step: OnboardingStep, index: number) {
    Scroll() {
      Column({ space: SPACE.l }) {
        this.visual(index)

        Column({ space: SPACE.s }) {
          Text(step.kicker)
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.microSize)
            .fontColor(DARK.accentInk)
            .letterSpacing(1)
          Text(step.title)
            .fontFamily(FONT_FAMILY)
            .fontSize(26)
            .fontColor(DARK.textPrimary)
            .width('100%')
          Text(step.body)
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.bodySize)
            .fontColor(DARK.textSecondary)
            .lineHeight(TYPE.bodySize + 9)
            .width('100%')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        Row({ space: SPACE.s }) {
          Column()
            .width(2)
            .height(30)
            .borderRadius(1)
            .backgroundColor(DARK.accent)
          Text(step.tip)
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.captionSize)
            .fontColor(DARK.textTertiary)
            .lineHeight(TYPE.captionSize + 6)
            .layoutWeight(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
        .padding({ top: SPACE.xs })
      }
      .width('100%')
      .padding({ left: SPACE.pageH, right: SPACE.pageH, top: SPACE.l, bottom: SPACE.l })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    // 审核第 2 条：上/下滑到边界要有回弹反馈。
    .edgeEffect(EdgeEffect.Spring)
    .align(Alignment.Top)
  }

  @Builder
  dots() {
    Row({ space: 6 }) {
      ForEach([0, 1, 2, 3], (i: number) => {
        Column()
          .width(i === this.index ? 18 : 6)
          .height(6)
          .borderRadius(3)
          .backgroundColor(i === this.index ? DARK.accent : DARK.lineStrong)
          // v0.59.21：160 → 200。设计 §2「动效一律 ≥200ms」；低于 200 的长条伸缩在真机上读成闪一下。
          .animation({ duration: 200, curve: Curve.EaseOut })
          .responseRegion({ x: 0, y: -19, width: 44, height: 44 })
          .onClick(() => {
            this.jump(i);
          })
      }, (i: number) => `${i}`)
    }
    .height(METRICS.touchMin)
    .alignItems(VerticalAlign.Center)
  }

  pageTransition() {
    // v0.47.8：转场实测日志（AGENTS §1.4 验收口径：onEnter/onExit 时间戳）。
    PageTransitionEnter({ duration: 320, curve: pageCurve() }).opacity(0)
      .onEnter((type: RouteType, progress: number) => {
        if (progress <= 0) console.info(`[MOTION] enter OnboardingPage start t=${Date.now()}`);
        if (progress >= 1) console.info(`[MOTION] enter OnboardingPage end t=${Date.now()}`);
      });
    PageTransitionExit({ duration: 320, curve: pageCurve() }).opacity(0)
      .onExit((type: RouteType, progress: number) => {
        if (progress <= 0) console.info(`[MOTION] exit OnboardingPage start t=${Date.now()}`);
        if (progress >= 1) console.info(`[MOTION] exit OnboardingPage end t=${Date.now()}`);
      });
  }

  build() {
    HdsNavigation() {
      Column() {
        Swiper(this.swiper) {
          ForEach(STEPS, (step: OnboardingStep, index: number) => {
            this.stepPage(step, index)
          }, (step: OnboardingStep) => step.title)
        }
        .index(this.index)
        .indicator(false)
        .loop(false)
        .duration(220)
        .curve(Curve.EaseOut)
        // 审核第 2 条：loop(false) 所以首/尾页是硬边界，用 Swiper 自带的 effectMode 给回弹。
        .effectMode(EdgeEffect.Spring)
        .layoutWeight(1)
        .onChange((index: number) => {
          this.index = index;
        })

        this.dots()

        Column() {
          Button(this.index >= STEPS.length - 1 ? '开始使用' : '下一步')
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.bodySize)
            .fontColor(DARK.onAccent)
            .backgroundColor(DARK.accent)
            // v0.59.4：引导主按钮与教程气泡按钮统一成胶囊（用户：「都改成椭圆的那种」）。
            .borderRadius(RADIUS.pill)
            .height(METRICS.touchMin)
            .width('100%')
            .onClick(() => {
              this.next();
            })
        }
        .width('100%')
        .padding({ left: SPACE.pageH, right: SPACE.pageH, top: SPACE.s, bottom: SPACE.xl })
      }
      .width('100%')
      .height('100%')
      // 玻璃条浮在内容上方画，状态栏 + 条高 + 呼吸要自己让出来（否则首屏插图压在标题下）。
      .padding({ top: glassBarInset() })
      .backgroundColor(DARK.bgBase)
    }
    // v0.30.0：与设置页同一套玻璃顶栏（原来这页是自绘的「潜影 / 跳过」56vp 实心行，
    // 用户说的「顶部不是液态玻璃、而且非常高」就是这种行）。
    .mode(NavigationMode.Stack)
    .titleMode(HdsNavigationTitleMode.MINI)
    // 首启时这一页是根页面，没有可回的地方：不给返回箭头（「跳过」在右上角 menu）；
    // 从设置重看时才有上一层，箭头要能回去。
    .hideBackButton(!this.replay)
    .titleBar(glassTitleBar('使用指南', `第 ${this.index + 1} / ${STEPS.length} 步`,
      this.hasImmersive, this.titleMenu()))
    .ignoreLayoutSafeArea(GLASS_SAFE_AREA_TYPES, GLASS_SAFE_AREA_EDGES)
    // 挖孔兜底：整页下移「挖孔超出状态栏」那一段（保持左对齐）。
    .padding({ top: cutoutShift() })
    .backgroundColor(Color.Transparent)
    .width('100%')
    .height('100%')
  }
}
