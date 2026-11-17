/**
 * 做什么：编辑器参数名右侧「!」点开后的说明弹框（v0.30.5）。
 *         标题行 = 参数名 + 「知道了」，正文三段：是什么 / 调大调小会怎样 / 建议值。
 * 依赖谁：model/editorGuide（文案唯一来源）、theme/tokens。
 * 被谁用：pages/S2Editor（PrintSlider 的标签行与 switchRow 的开关行共用这一次 bindSheet）。
 *
 * ★ 为什么文案不写在这里：editorGuide.ets 已经是 26 条参数的唯一副本，
 *   弹框再抄一份就会出现「说明页这么说、弹框那么说」。这里只负责排版。
 * ★ 为什么不需要 visible 状态：可见性由调用方的 bindSheet 控制，本组件只渲染内容。
 */
import { DARK, FONT_FAMILY, RADIUS, SPACE, TYPE } from '../theme/tokens';
import { GuideEntry } from '../model/editorGuide';

@ComponentV2
export struct ParamHelpSheet {
  /** 已经查好的指南条目；调用方查不到时不会打开弹框。 */
  @Require @Param entry: GuideEntry;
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
        Text(this.entry.name)
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.sectionSize)
          .fontColor(DARK.textPrimary)
          .layoutWeight(1)
        // 「知道了」与标题同一行：半屏弹框里再放一颗 48vp 大按钮就太占地方。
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

      this.section('是什么', this.entry.what)
      this.section('调大调小会怎样', this.entry.effect)
      this.section('建议', this.entry.advice)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ left: SPACE.l, right: SPACE.l, top: SPACE.m, bottom: SPACE.xl })
  }
}
