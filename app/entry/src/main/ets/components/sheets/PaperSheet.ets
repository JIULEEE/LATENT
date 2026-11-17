/**
 * 做什么：S4 相纸抽屉（52%）。三支彩色相纸可点，未开放材料置灰并写明原因。
 * 依赖谁：model/materials、viewmodels/EditorVM、theme/tokens。
 * 被谁用：pages/S2Editor。
 * 视觉来源：设计文档 的 `.sheet-h52` 一段，颜色间距照抄。
 */
import { EditorVM } from '../../viewmodels/EditorVM';
import {
  DEFAULT_PAPER_ID,
  MVP_PAPERS,
  openPaperCount,
  OTHER_PAPERS,
  PaperStock,
  paperOrdinal,
  paperReason,
  paperSelectable
} from '../../model/materials';
import { DARK, FONT_FAMILY, FONT_TABULAR, RADIUS, SPACE, TYPE } from '../../theme/tokens';

@ComponentV2
export struct PaperSheet {
  @Require @Param vm: EditorVM;
  @Event onClose: () => void = () => {};

  @Local dragDy: number = 0;

  private cards(): PaperStock[] {
    const list: PaperStock[] = [];
    for (const paper of MVP_PAPERS) {
      list.push(paper);
    }
    for (const paper of OTHER_PAPERS) {
      list.push(paper);
    }
    return list;
  }

  /** 置灰有两层含义：材料没开放，或者与当前胶片工艺冲突（黑白 vs 彩色）。 */
  private selectable(paper: PaperStock): boolean {
    return paperSelectable(this.vm.film, paper);
  }

  private tagOf(paper: PaperStock): string {
    if (!this.selectable(paper)) return '置灰';
    if (paper.id === this.vm.selectedPaperId) return '● 已选';
    if (paper.process === 'B&W') return '● 配套';
    if (paper.id === DEFAULT_PAPER_ID) return '● 默认';
    if (paper.strength === 'alias') return '近似';
    return '可用';
  }

  @Builder
  paperCard(paper: PaperStock) {
    Stack({ alignContent: Alignment.TopStart }) {
      if (paper.id === this.vm.selectedPaperId) {
        Column()
          .width(2)
          .height('calc(100% - 24vp)')
          .margin({ top: 12 })
          .backgroundColor(DARK.accent)
          .borderRadius(1)
      }
      Column({ space: SPACE.xs }) {
        Row({ space: SPACE.s }) {
          Image($rawfile(`spk/covers/paper_${paper.id}.png`))
            .width(34)
            .height(44)
            .borderRadius(3)
            .objectFit(ImageFit.Cover)
            .opacity(this.selectable(paper) ? 1 : 0.42)
          Text(`${paper.brand} ${paper.name}`)
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.bodySize)
            .lineHeight(TYPE.readoutLine)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.selectable(paper) ? DARK.textPrimary : DARK.textTertiary)
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.tagOf(paper))
            .fontSize(TYPE.microSize)
            .lineHeight(TYPE.microLine)
            .fontColor(this.selectable(paper) ? DARK.textSecondary : DARK.textTertiary)
        }
        .width('100%')

        Row() {
          Text(paper.lutMs > 0 && paper.strength !== 'alias' ? `${paper.note} · 重印 ` : paper.note)
            .fontSize(TYPE.microSize)
            .lineHeight(TYPE.microLine)
            .fontColor(this.selectable(paper) ? DARK.textSecondary : DARK.textTertiary)
          if (paper.lutMs > 0 && paper.strength !== 'alias') {
            Text(`${paper.lutMs}`)
              .fontFeature(FONT_TABULAR)
              .fontSize(TYPE.microSize)
              .lineHeight(TYPE.microLine)
              .fontWeight(FontWeight.Medium)
              .fontColor(DARK.textPrimary)
            Text(' ms')
              .fontSize(TYPE.microSize)
              .lineHeight(TYPE.microLine)
              .fontColor(DARK.textSecondary)
          }
          if (!this.selectable(paper)) {
            Text(` · ${paperReason(this.vm.film, paper)}`)
              .fontSize(TYPE.microSize)
              .lineHeight(TYPE.microLine)
              .fontColor(DARK.textTertiary)
          }
        }
        .width('100%')
      }
      .alignItems(HorizontalAlign.Start)
      .justifyContent(FlexAlign.Center)
      .padding({ left: SPACE.m, right: SPACE.m, top: 10, bottom: 10 })
      .width('100%')
      .height('100%')
    }
    .width('100%')
    .height(80)
    .backgroundColor(DARK.bgSurface)
    .borderRadius(RADIUS.card)
    .border({
      width: 1,
      color: paper.id === this.vm.selectedPaperId ? DARK.accentInk : DARK.lineSubtle
    })
    .onClick(() => {
      this.vm.switchPaper(paper.id);
    })
  }

  build() {
    Column() {
      Row() {
        Column()
          .width(32)
          .height(4)
          .borderRadius(RADIUS.pill)
          .backgroundColor(DARK.lineStrong)
      }
      .width('100%')
      .height(16)
      .justifyContent(FlexAlign.Center)

      Row({ space: SPACE.s }) {
        Text('相纸')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.sectionSize)
          .lineHeight(TYPE.sectionLine)
          .fontWeight(FontWeight.Medium)
          .fontColor(DARK.textPrimary)
        Text(`${openPaperCount()} 张`)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textSecondary)
          .letterSpacing(0.9)
        Blank()
        Text(`${paperOrdinal(this.vm.selectedPaperId)} / ${openPaperCount()}`)
          .fontFeature(FONT_TABULAR)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textSecondary)
        Text('✕')
          .fontSize(18)
          .fontColor(DARK.textSecondary)
          .width(44)
          .height(40)
          .textAlign(TextAlign.Center)
          .responseRegion({ x: 0, y: -2, width: '100%', height: 44 })
          .onClick(() => {
            this.onClose();
          })
      }
      .width('100%')
      .height(40)
      .alignItems(VerticalAlign.Center)
      .border({ width: { bottom: 1 }, color: { bottom: DARK.lineSubtle } })

      Text(this.subLine())
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .lineHeight(TYPE.microLine)
        .fontColor(this.vm.notice.length > 0 ? DARK.accentInk : DARK.textSecondary)
        .width('100%')
        .height(32)

      // 用 List 而不是 Scroll + Column：Scroll 在内容比视口短时会塌到内容高度，
      // 52% 这一档就会被压成"只露 2 张 + 半张"，所以换成 List 吃满剩余高度。
      List({ space: SPACE.m }) {
        ForEach(this.cards(), (paper: PaperStock) => {
          ListItem() {
            this.paperCard(paper)
          }
        }, (paper: PaperStock) => paper.id)
      }
      .scrollBar(BarState.Off)
      // 审核第 2 条：相纸列表滑到边界要有回弹反馈。
      .edgeEffect(EdgeEffect.Spring)
      .width('100%')
      .layoutWeight(1)

      Row() {
        Text('B&W 相纸无 LUT，直接重印 0.4–1.2 s')
          .fontSize(TYPE.microSize)
          .lineHeight(TYPE.microLine)
          .fontColor(DARK.textTertiary)
      }
      .width('100%')
      // M2a 遗留：页脚贴底，只留 8vp，不再漂在中间。
      .padding({ top: SPACE.s, bottom: SPACE.s })
      .border({ width: { top: 1 }, color: { top: DARK.lineSubtle } })
    }
    .width('100%')
    .height('52%')
    .padding({ left: SPACE.pageH, right: SPACE.pageH })
    .backgroundColor(DARK.bgSurface)
    .borderRadius({ topLeft: RADIUS.sheetTop, topRight: RADIUS.sheetTop })
    .border({ width: { top: 1 }, color: { top: DARK.lineStrong } })
    .clip(true)
    .offset({ y: this.dragDy })
    .gesture(
      PanGesture({ direction: PanDirection.Vertical, distance: 8 })
        .onActionUpdate((event: GestureEvent) => {
          this.dragDy = event.offsetY > 0 ? event.offsetY : 0;
        })
        .onActionEnd((event: GestureEvent) => {
          const dy = event.offsetY;
          const fast = Math.abs(event.velocityY) > 500;
          this.dragDy = 0;
          if (dy > 40 || (fast && event.velocityY > 0)) {
            this.onClose();
          }
        })
    )
  }

  private subLine(): string {
    if (this.vm.notice.length > 0) return this.vm.notice;
    return this.vm.film.kind === 'bw-negative' ? '黑白负片 × 黑白相纸 —— 可印' : '彩色负片 × 彩色相纸 —— 可印';
  }
}
