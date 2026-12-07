/**
 * 做什么：关于页（设置 → 关于）。版本、引擎、许可、上游署名。
 * 依赖谁：@kit.AbilityKit(bundleManager)、@kit.ArkUI(router)、@kit.BasicServicesKit(pasteboard)、theme/tokens。
 * 被谁用：pages/S6Settings 的「关于」入口。
 *
 * 为什么这一页必须存在：本应用是 GPL-3.0-or-later，且引擎与胶片数据来自上游
 * `andreavolpato/spektrafilm`（CC BY-SA 4.0）。许可要求署名与来源声明出现在
 * 用户能看到的地方，不能只躺在仓库的 LICENSE 文件里。
 */
import { bundleManager } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { router } from '@kit.ArkUI';
import { HdsNavigation, HdsNavigationTitleMode } from '@kit.UIDesignKit';
import { cutoutShift, glassBarInset, GLASS_SAFE_AREA_EDGES, GLASS_SAFE_AREA_TYPES, glassTitleBar } from '../components/GlassTopBar';
import { EdgeFadeBottom } from '../components/EdgeFade';
import { DARK, FONT_FAMILY, METRICS, RADIUS, SPACE, TYPE } from '../theme/tokens';
import { pageCurve } from '../components/motion';
import { APP_KEY } from '../model/appKeys';

/** 上游署名：许可要求保留，不要删改。 */
const ATTRIBUTION = [
  'SPEKTRA FILM ENGINE',
  '胶片光谱模拟参考实现 spektrafilm',
  '© Andrea Volpato · CC BY-SA 4.0',
  'github.com/andreavolpato/spektrafilm',
  '',
  '引擎与胶片/相纸数据在其基础上修改并移植到 HarmonyOS，',
  '按 CC BY-SA 4.0 同样方式共享。'
];

@Entry
@ComponentV2
struct AboutPage {
  @Local version: string = '1.0.0';
  @Local toast: string = '';
  /** 液态玻璃可用与否：与设置页同源（materialTypes>0 才开材质，否则走描边回退）。 */
  @Local hasImmersive: boolean = false;
  private toastTimer: number = -1;

  aboutToAppear(): void {
    try {
      const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      this.version = `${info.versionName} (${info.versionCode})`;
    } catch (error) {
      this.version = '1.0.0';
    }
    this.hasImmersive = (AppStorage.get<number>(APP_KEY.MATERIAL_TYPES) ?? -1) > 0;
  }

  private showToast(text: string): void {
    this.toast = text;
    if (this.toastTimer >= 0) clearTimeout(this.toastTimer);
    this.toastTimer = setTimeout(() => {
      this.toast = '';
      this.toastTimer = -1;
    }, 2000);
  }

  private copyAttribution(): void {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, ATTRIBUTION.join('\n'));
      // setDataSync 而不是 setData：同步版出错会直接抛，不用在 promise 里接 unknown 参数。
      pasteboard.getSystemPasteboard().setDataSync(data);
      this.showToast('已复制署名信息');
    } catch (error) {
      this.showToast('复制失败');
    }
  }

  @Builder
  keyValue(label: string, value: string) {
    Row({ space: SPACE.m }) {
      Text(label)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.captionSize)
        .fontColor(DARK.textSecondary)
      Blank()
      Text(value)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.captionSize)
        .fontColor(DARK.textPrimary)
        .textAlign(TextAlign.End)
    }
    .width('100%')
    .constraintSize({ minHeight: 32 })
    .alignItems(VerticalAlign.Center)
  }

  // 页面级转场：纯淡入淡出（审核禁位移切换），时长/曲线只在 components/motion.ets 一处。
  pageTransition() {
    PageTransitionEnter({ duration: 320, curve: pageCurve() }).opacity(0);
    PageTransitionExit({ duration: 320, curve: pageCurve() }).opacity(0);
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      HdsNavigation() {
        Scroll() {
          Column({ space: SPACE.l }) {
            // 字标 + 一行定位，不放图标不放插画。
            Column({ space: SPACE.xs }) {
              Text('潜影')
                .fontFamily(FONT_FAMILY)
                .fontSize(30)
                .letterSpacing(6)
                .fontColor(DARK.textPrimary)
              Text('LATENT · 胶片光谱模拟')
                .fontFamily(FONT_FAMILY)
                .fontSize(TYPE.captionSize)
                .fontColor(DARK.textSecondary)
                .letterSpacing(1)
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .padding({ top: SPACE.l, bottom: SPACE.s })

            Column({ space: 2 }) {
              this.keyValue('版本', this.version)
              // 版本更新记录入口：整行 44vp 热区，右侧 chevron 外包 16×16vp 容器（窄字形审核项）。
              Row({ space: SPACE.m }) {
                Text('版本更新记录')
                  .fontFamily(FONT_FAMILY)
                  .fontSize(TYPE.bodySize)
                  .fontColor(DARK.textPrimary)
                Blank()
                Stack() {
                  SymbolGlyph($r('sys.symbol.chevron_right'))
                    .fontSize(16)
                    .width(16)
                    .height(16)
                    .fontColor([DARK.textTertiary])
                }
                .width(16)
                .height(16)
                .alignContent(Alignment.Center)
              }
              .width('100%')
              .height(METRICS.touchMin)
              .alignItems(VerticalAlign.Center)
              .onClick(() => {
                router.pushUrl({ url: 'pages/VersionLogPage' });
              })
            }
            .width('100%')
            .padding(SPACE.l)
            .backgroundColor(DARK.bgSurface)
            .borderRadius(RADIUS.card)

            Column({ space: SPACE.s }) {
              Text('许可')
                .fontSize(TYPE.microSize)
                .fontColor(DARK.textTertiary)
                .letterSpacing(1.2)
                .width('100%')
              Text('潜影与其引擎以 GPL-3.0-or-later 发布，源码随包提供。')
                .fontFamily(FONT_FAMILY)
                .fontSize(TYPE.captionSize)
                .fontColor(DARK.textSecondary)
                .width('100%')
              Text('胶片与相纸的测量数据来自 spektrafilm，按 CC BY-SA 4.0 使用；照片成片不受该许可约束。')
                .fontFamily(FONT_FAMILY)
                .fontSize(TYPE.captionSize)
                .fontColor(DARK.textSecondary)
                .width('100%')
              Text('Nimbus Sans / Nimbus Mono PS（URW base35）· AGPL-3.0')
                .fontFamily(FONT_FAMILY)
                .fontSize(TYPE.captionSize)
                .fontColor(DARK.textSecondary)
                .width('100%')
            }
            .width('100%')
            .padding(SPACE.l)
            .backgroundColor(DARK.bgSurface)
            .borderRadius(RADIUS.card)

            Column({ space: SPACE.xs }) {
              ForEach(ATTRIBUTION, (line: string) => {
                Text(line)
                  .fontFamily(FONT_FAMILY)
                  .fontSize(TYPE.microSize)
                  .fontColor(line.length === 0 ? DARK.textTertiary : DARK.textSecondary)
                  .width('100%')
              }, (line: string, index: number) => `${index}`)
            }
            .width('100%')
            .padding(SPACE.l)
            .backgroundColor(DARK.bgSurface)
            .borderRadius(RADIUS.card)

            Button('复制署名信息')
              .fontFamily(FONT_FAMILY)
              .fontSize(TYPE.bodySize)
              .fontColor(DARK.textPrimary)
              .backgroundColor(Color.Transparent)
              // ★ Button 的 border 不带 radius 会把圆角重置成 0 —— v0.59.4 统一补 radius。
              .border({ width: 1, color: DARK.lineStrong, radius: RADIUS.control })
              .borderRadius(RADIUS.control)
              .height(METRICS.touchMin)
              .width('100%')
              .onClick(() => {
                this.copyAttribution();
              })

            Text('本产品不隶属于柯达、富士、伊尔福或任何胶片厂商；胶片名称仅用于描述所模拟的材料。')
              .fontFamily(FONT_FAMILY)
              .fontSize(TYPE.microSize)
              .fontColor(DARK.textTertiary)
              .width('100%')
              .padding({ bottom: SPACE.xl })
          }
          .width('100%')
          .padding({ left: SPACE.pageH, right: SPACE.pageH, top: glassBarInset() })
        }
        .width('100%')
        .height('100%')
        .scrollBar(BarState.Off)
        // 审核第 2 条：滚动到顶/底要有回弹反馈。
        .edgeEffect(EdgeEffect.Spring)
        .align(Alignment.Top)
      }
      // v0.30.0：与设置页同一套玻璃顶栏（原来这页是自绘的「← 关于」行，普通底色、不是液态玻璃）。
      .mode(NavigationMode.Stack)
      .titleMode(HdsNavigationTitleMode.MINI)
      .hideBackButton(false)
      // 标题不叫「关于」：上一层已经是「关于」，两层同名会让人以为没跳转；
      // 这一页回答的是「许可怎么写的、上游是谁」，入口行也叫「文档与许可」。
      .titleBar(glassTitleBar('文档与许可', '许可全文与上游署名', this.hasImmersive))
      .ignoreLayoutSafeArea(GLASS_SAFE_AREA_TYPES, GLASS_SAFE_AREA_EDGES)
      .backgroundColor(Color.Transparent)
      .width('100%')
      .height('100%')

      // 底部滚动软边（R10）：许可/署名段落不硬切在窗口底边。
      EdgeFadeBottom()

      if (this.toast.length > 0) {
        Text(this.toast)
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.textPrimary)
          .padding({ left: SPACE.l, right: SPACE.l, top: SPACE.s, bottom: SPACE.s })
          .backgroundColor(DARK.bgRaised)
          .border({ width: 1, color: DARK.lineSubtle })
          .borderRadius(RADIUS.control)
          .margin({ bottom: 120 })
      }
    }
    .width('100%')
    .height('100%')
    // 挖孔兜底：整页下移「挖孔超出状态栏」那一段（保持左对齐）。
    .padding({ top: cutoutShift() })
    .backgroundColor(DARK.bgBase)
  }
}
