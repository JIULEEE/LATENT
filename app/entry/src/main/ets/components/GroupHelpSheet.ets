/**
 * 做什么：分组标题 / chip 行标题 / Swiper 卡片大标题右侧「!」点开后的说明弹框（v0.42.0）。
 *         标题行 = 分组名 +「知道了」，正文两段：这一组干什么 / 什么时候用。
 * 依赖谁：model/editorGuide 的 GuideGroupSummary + groupSummary()（文案唯一来源）、theme/tokens。
 * 被谁用：pages/EditorGuidePage.ets 根 Stack 的一次 bindSheet（该页面没有别的 sheet 槽位）。
 *
 * ★ 为什么单独建一个组件而不复用 ParamHelpSheet：参数弹框是三段（what/effect/advice），
 *   分组弹框是两句（what/advice），GuideEntry 与 GuideGroupSummary 是两个 class；硬塞进
 *   ParamHelpSheet 就得给 effect 传空串，弹框里会多出一条空标题。
 * ★ 为什么文案不写在这里：GROUP_SUMMARIES 已经是唯一副本，页面只按标题取，不硬编码。
 * ★ 为什么不需要 visible 状态：可见性由调用方的 bindSheet 控制，本组件只渲染内容。
 */
import { DARK, FONT_FAMILY, RADIUS, SPACE, TYPE } from '../theme/tokens';
import { GuideGroupSummary } from '../model/editorGuide';

@ComponentV2
export struct GroupHelpSheet {
  /** 已经按分组标题查好的说明；查不到时调用方不会打开弹框。 */
  @Require @Param summary: GuideGroupSummary;
  /** 点「知道了」或下滑关闭。 */
  @Event onClose: () => void = () => {};

  @Builder
  section(title: string, body: string) {
    Column({ space: SPACE.xs }) {
      Text(title)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textTertiary)
        .width('100%')
      Text(body)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.captionSize)
        .fontColor(DARK.textSecondary)
        .lineHeight(TYPE.captionLine)
        .width('100%')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column({ space: SPACE.m }) {
      Row() {
        Text(this.summary.title)
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.sectionSize)
          .fontColor(DARK.textPrimary)
          .layoutWeight(1)
        Text('知道了')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.onAccent)
          .backgroundColor(DARK.accent)
          .borderRadius(RADIUS.control)
          .padding({ left: SPACE.m, right: SPACE.m, top: SPACE.s, bottom: SPACE.s })
          .onClick(() => {
            this.onClose();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Divider().color(DARK.lineSubtle)

      this.section('这一组干什么', this.summary.what)
      this.section('什么时候用', this.summary.advice)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ left: SPACE.l, right: SPACE.l, top: SPACE.m, bottom: SPACE.xl })
  }
}
