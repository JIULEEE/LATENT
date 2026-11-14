/**
 * 做什么：关于 →「版本更新记录」二级页。按版本从新到旧列出每一版面向用户的改动。
 * 依赖谁：model/changelog（纯数据）、components/GlassTopBar、components/EdgeFade、theme/tokens、components/motion。
 * 被谁用：pages/AboutPage.ets 的「版本更新记录」入口行。
 *
 * 结构照 AboutPage：HdsNavigation + Scroll + glassTitleBar + 上下软边，转场只做淡入淡出。
 * 列表默认全部收起，只显示版本号与日期；点某一版才展开该版条目。手风琴：展开新的自动收起旧的。
 * 展开内容直接写在 build() 的 if 里（不是带参 @Builder），避免 ArkUI V2 下带参 @Builder 不重建的老坑。
 */
import { HdsNavigation, HdsNavigationTitleMode } from '@kit.UIDesignKit';
import { cutoutShift, glassBarInset, GLASS_SAFE_AREA_EDGES, GLASS_SAFE_AREA_TYPES, glassTitleBar } from '../components/GlassTopBar';
import { EdgeFadeBottom, EdgeFadeTop } from '../components/EdgeFade';
import { pageCurve } from '../components/motion';
import { RELEASE_NOTES, ReleaseNote } from '../model/changelog';
import { DARK, FONT_FAMILY, FONT_TABULAR, METRICS, RADIUS, SPACE, TYPE } from '../theme/tokens';

@Entry
@ComponentV2
struct VersionLogPage {
  /** 液态玻璃可用与否：与关于页同源（materialTypes>0 才开材质，否则走描边回退）。 */
  @Local hasImmersive: boolean = false;
  /** 当前展开的版本号；空串 = 全部收起（默认态，当前版本也不展开）。 */
  @Local expandedVersion: string = '';

  aboutToAppear(): void {
    this.hasImmersive = (AppStorage.get<number>('materialTypes') ?? -1) > 0;
  }

  /** 手风琴：点已展开的版本 / 空白版本号 → 收起；点其它版本 → 只展开它。 */
  private toggleVersion(version: string): void {
    animateTo({ duration: 250, curve: pageCurve() }, () => {
      this.expandedVersion = this.expandedVersion === version ? '' : version;
    });
  }

  // 页面级转场：纯淡入淡出（审核禁位移切换），时长/曲线只在 components/motion.ets 一处。
  pageTransition() {
    PageTransitionEnter({ duration: 250, curve: pageCurve() }).opacity(0);
    PageTransitionExit({ duration: 250, curve: pageCurve() }).opacity(0);
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      HdsNavigation() {
        Scroll() {
          Column({ space: SPACE.l }) {
            Text('每一版改了什么，按新到旧排列。')
              .fontFamily(FONT_FAMILY)
              .fontSize(TYPE.captionSize)
              .fontColor(DARK.textSecondary)
              .width('100%')
              .padding({ top: SPACE.l, bottom: SPACE.xs })

            ForEach(RELEASE_NOTES, (note: ReleaseNote) => {
              Column({ space: SPACE.s }) {
                Row({ space: SPACE.s }) {
                  Text(`v${note.version}`)
                    .fontFamily(FONT_FAMILY)
                    .fontFeature(FONT_TABULAR)
                    .fontSize(TYPE.bodySize)
                    .fontColor(DARK.textPrimary)
                  if (note.current) {
                    Text('当前版本')
                      .fontFamily(FONT_FAMILY)
                      .fontSize(TYPE.microSize)
                      .fontColor(DARK.accent)
                      .backgroundColor(DARK.accentGhost)
                      .borderRadius(RADIUS.pill)
                      .padding({ left: SPACE.s, right: SPACE.s, top: SPACE.xs, bottom: SPACE.xs })
                  }
                  Blank()
                  Text(note.date)
                    .fontFamily(FONT_FAMILY)
                    .fontFeature(FONT_TABULAR)
                    .fontSize(TYPE.captionSize)
                    .fontColor(DARK.textSecondary)
                  // 展开指示：两个窄字形各自包 16×16vp 容器（审核量控件 bounds，不看字号）。
                  if (this.expandedVersion === note.version) {
                    Stack() {
                      SymbolGlyph($r('sys.symbol.chevron_down'))
                        .fontSize(TYPE.sectionSize)
                        .width(SPACE.l)
                        .height(SPACE.l)
                        .fontColor([DARK.textTertiary])
                    }
                    .width(SPACE.l)
                    .height(SPACE.l)
                    .alignContent(Alignment.Center)
                  } else {
                    Stack() {
                      SymbolGlyph($r('sys.symbol.chevron_right'))
                        .fontSize(TYPE.sectionSize)
                        .width(SPACE.l)
                        .height(SPACE.l)
                        .fontColor([DARK.textTertiary])
                    }
                    .width(SPACE.l)
                    .height(SPACE.l)
                    .alignContent(Alignment.Center)
                  }
                }
                .width('100%')
                .height(METRICS.touchMin)
                .alignItems(VerticalAlign.Center)
                .onClick(() => {
                  this.toggleVersion(note.version);
                })

                // 默认不渲染；点开才插入，手风琴由 expandedVersion 单一值保证。
                if (this.expandedVersion === note.version) {
                  Column({ space: SPACE.s }) {
                    ForEach(note.items, (item: string) => {
                      Row({ space: SPACE.s }) {
                        Text('•')
                          .fontFamily(FONT_FAMILY)
                          .fontSize(TYPE.captionSize)
                          .fontColor(DARK.textTertiary)
                          .lineHeight(TYPE.captionLine)
                        Text(item)
                          .fontFamily(FONT_FAMILY)
                          .fontSize(TYPE.captionSize)
                          .fontColor(DARK.textSecondary)
                          .lineHeight(TYPE.captionLine)
                          .layoutWeight(1)
                      }
                      .width('100%')
                      .alignItems(VerticalAlign.Top)
                    }, (item: string, index: number) => `${note.version}-${index}`)
                  }
                  .width('100%')
                  // 只做透明度，不做位移；时长与页面转场同档，避免单帧展开。
                  .transition(TransitionEffect.OPACITY.animation({ duration: 250, curve: pageCurve() }))
                }
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
              .padding(SPACE.l)
              .backgroundColor(DARK.bgSurface)
              .borderRadius(RADIUS.card)
              // 当前版本用强调色细描边区分；其余版本不描边。
              .border({ width: note.current ? 1 : 0, color: note.current ? DARK.accent : DARK.bgSurface })
              // 卡片任意位置都可切换；头部行已有同逻辑，内层命中后外层不会重复触发。
              .onClick(() => {
                this.toggleVersion(note.version);
              })
            }, (note: ReleaseNote) => note.version)

            Text('版本号与日期来自发布记录；旧版本的改动只做摘要。')
              .fontFamily(FONT_FAMILY)
              .fontSize(TYPE.microSize)
              .fontColor(DARK.textTertiary)
              .width('100%')
              .padding({ top: SPACE.xs, bottom: SPACE.xl })
          }
          .width('100%')
          .padding({ left: SPACE.pageH, right: SPACE.pageH, top: glassBarInset() })
        }
        .width('100%')
        .height('100%')
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .align(Alignment.Top)
      }
      .mode(NavigationMode.Stack)
      .titleMode(HdsNavigationTitleMode.MINI)
      .hideBackButton(false)
      .titleBar(glassTitleBar('版本更新记录', '每一版改了什么', this.hasImmersive))
      .ignoreLayoutSafeArea(GLASS_SAFE_AREA_TYPES, GLASS_SAFE_AREA_EDGES)
      .backgroundColor(Color.Transparent)
      .width('100%')
      .height('100%')

      // 上下滚动软边：卡片不硬切在玻璃条下沿与窗口底边。
      EdgeFadeTop()
      EdgeFadeBottom()
    }
    .width('100%')
    .height('100%')
    // 挖孔兜底：整页下移「挖孔超出状态栏」那一段（保持左对齐）。
    .padding({ top: cutoutShift() })
    .backgroundColor(DARK.bgBase)
  }
}
