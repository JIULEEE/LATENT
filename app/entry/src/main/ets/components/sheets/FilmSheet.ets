/**
 * 做什么：S2-b / S2-b2 胶片抽屉。38% 一档（横滑浏览）与 82% 一档（6 卡两行 + 配对 + 重建进度）。
 * 依赖谁：model/materials、viewmodels/EditorVM、theme/tokens。
 * 被谁用：pages/S2Editor。
 * 视觉来源：设计文档 的 `.sheet-h38` / `.sheet-h82` 两段，颜色间距照抄。
 */
import { EditorVM } from '../../viewmodels/EditorVM';
import {
  FilmStock,
  MVP_FILMS,
  balanceLabel,
  filmOrdinal,
  isoLabel,
  openFilmCount,
  OTHER_FILMS,
  shortPaperName,
  strengthLabel,
  approximationFor
} from '../../model/materials';
import { DARK, FONT_FAMILY, FONT_TABULAR, RADIUS, SPACE, TYPE } from '../../theme/tokens';
// v0.30.1：抽屉底边统一读 safeBottomInset()（= max(避让区, 28)），隐藏栏后不会贴着手势条。
import { safeBottomInset } from '../GlassTopBar';

const CELLS = 18;

@ComponentV2
export struct FilmSheet {
  @Require @Param vm: EditorVM;
  /** 0 = 38%，1 = 82%。 */
  @Require @Param level: number;
  @Event onClose: () => void = () => {};
  @Event onLevelChange: (level: number) => void = () => {};
  /** 手势条高度（S2Editor 传进来）：抽屉底部要避开它 + 悬浮胶囊。 */
  @Param safeBottom: number = 0;

  @Local dragDy: number = 0;
  /** 38% 一档的卡宽：三张必须整张可见（切一半的只有 chip 行，不是胶片卡）。 */
  private cardW: number = 100;

  /** 38% 一档要正好露出 3 张卡，所以按实测容器宽度切（不猜屏宽/密度）。 */
  private fitCards(bodyWidth: number): void {
    // bodyWidth 是外层容器宽（含左右 pageH）：扣掉内边距 + 两条间距 + 一点余量，
    // 否则第 3 张卡会被 Scroll 视口切掉右边缘（真机上表现为 ISO「200」显示成「20」）。
    const next = Math.floor((bodyWidth - 2 * SPACE.pageH - 4 * SPACE.s) / 3);
    // 只收不放：测量值偏大时不能把卡撑出视口（真机上第 3 张被切、ISO 少一位就是这么来的）。
    if (next > 0 && next < this.cardW) {
      this.cardW = next;
    }
  }

  private cards(): FilmStock[] {
    const list: FilmStock[] = [];
    for (const film of MVP_FILMS) {
      list.push(film);
    }
    if (this.level === 1) {
      // 82% 才把 18 支未开放材料摊出来：置灰 + 写明原因，但不参与选择。
      for (const film of OTHER_FILMS) {
        list.push(film);
      }
    }
    return list;
  }

  private markOf(film: FilmStock): string {
    if (!film.available) return film.reason ?? '不可选';
    if (film.id === this.vm.selectedFilmId) return '已选';
    return strengthLabel(film.strength);
  }

  private filledCells(): number {
    return Math.max(0, Math.min(CELLS, Math.round(this.vm.progressPct * CELLS / 100)));
  }

  private eta(): string {
    const left = Math.max(0, 100 - this.vm.progressPct);
    return `≈${(left * 0.026).toFixed(1)} s`;
  }

  @Builder
  filmCard(film: FilmStock) {
    Stack({ alignContent: Alignment.BottomStart }) {
      Image($rawfile(`spk/covers/film_${film.id}.png`))
        .width('100%')
        .height('100%')
        .objectFit(ImageFit.Cover)
        .opacity(film.available ? 1 : 0.42)
      Column({ space: 2 }) {
        Text(film.name)
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .lineHeight(TYPE.microLine)
          .fontWeight(FontWeight.Medium)
          .fontColor(DARK.textPrimary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Row({ space: 4 }) {
          Text(isoLabel(film))
            .fontFeature(FONT_TABULAR)
            .fontSize(TYPE.microSize - 1)
            .fontColor(DARK.textSecondary)
          Blank()
          Column()
            .width(6)
            .height(6)
            .borderRadius(RADIUS.pill)
            .border({ width: 1, color: DARK.lineStrong })
            .backgroundColor(film.id === this.vm.selectedFilmId ? DARK.accent : Color.Transparent)
        }
        .width('100%')
      }
      .alignItems(HorizontalAlign.Start)
      .padding({ left: 6, right: 6, top: 4, bottom: 4 })
      .width('100%')
      // token-exempt: 压在缩略图上
      .backgroundColor('rgba(11,11,12,0.74)')
      if (film.id === this.vm.selectedFilmId) {
        Column()
          .width(2)
          .height('100%')
          .backgroundColor(DARK.accent)
      }
    }
    .width(this.level === 1 ? '100%' : this.cardW)
    .height(this.level === 1 ? 148 : 112)
    .borderRadius(RADIUS.card)
    .clip(true)
    // 胶片卡底图是深色缩略图（照片 + rgba(11,11,12,0.74) 压暗条），属固定深色 chrome。
    // token-exempt: 深色缩略图上的选中框，琥珀在深底可见，不用主题面的 accentInk。
    .border({
      width: 1,
      color: film.id === this.vm.selectedFilmId ? DARK.accent : DARK.lineSubtle
    })
    .onClick(() => {
      this.vm.switchFilm(film.id);
    })
  }

  @Builder
  grab() {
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
  }

  @Builder
  head() {
    Row({ space: SPACE.s }) {
      Text('胶片')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.sectionSize)
        .lineHeight(TYPE.sectionLine)
        .fontWeight(FontWeight.Medium)
        .fontColor(DARK.textPrimary)
      Text(`${openFilmCount()} 支`)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textSecondary)
        .letterSpacing(0.9)
      Blank()
      Text(`${filmOrdinal(this.vm.selectedFilmId)} / ${openFilmCount()}`)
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
  }

  @Builder
  progress() {
    Column({ space: 6 }) {
      Row() {
        Text(this.vm.renderState === 'failed' ? '重建失败' : '正在重建负片')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.captionSize)
          .lineHeight(TYPE.captionLine)
          .fontColor(this.vm.renderState === 'failed' ? DARK.warnText : DARK.textPrimary)
        Blank()
        Row() {
          Text(`${Math.round(this.vm.progressPct)}`)
            .fontFeature(FONT_TABULAR)
            .fontSize(TYPE.captionSize)
            .fontWeight(FontWeight.Medium)
            .fontColor(DARK.textPrimary)
          Text('% ')
            .fontSize(TYPE.microSize)
            .fontColor(DARK.textSecondary)
          Text(this.eta())
            .fontFeature(FONT_TABULAR)
            .fontSize(TYPE.microSize)
            .fontColor(DARK.textSecondary)
        }
      }
      .width('100%')

      Row({ space: 1 }) {
        ForEach(this.cellIndexes(), (index: number) => {
          Column()
            .layoutWeight(1)
            .height(8)
            .backgroundColor(index < this.filledCells() ? DARK.accent : DARK.lineSubtle)
        }, (index: number) => `cell_${index}`)
      }
      .width('100%')
      .height(8)

      Row() {
        Text(this.statusLine())
          .fontSize(TYPE.microSize)
          .lineHeight(TYPE.microLine)
          .fontColor(this.vm.renderState === 'failed' ? DARK.warnText : DARK.textSecondary)
          .layoutWeight(1)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.vm.renderState === 'failed' ? '重试' : '取消')
          .fontSize(TYPE.microSize)
          .letterSpacing(0.9)
          .fontColor(DARK.textSecondary)
          .padding({ left: SPACE.m })
          .onClick(() => {
            if (this.vm.renderState === 'failed') {
              this.vm.switchFilm(this.vm.selectedFilmId, true);
            } else {
              this.vm.cancelRender();
            }
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding({ top: SPACE.m })
    .border({ width: { top: 1 }, color: { top: DARK.lineSubtle } })
  }

  private cellIndexes(): number[] {
    const list: number[] = [];
    for (let i = 0; i < CELLS; i++) {
      list.push(i);
    }
    return list;
  }

  private statusLine(): string {
    if (this.vm.renderState === 'failed') {
      const detail = this.vm.renderError.length > 0 ? this.vm.renderError : '引擎未启动';
      return `重建失败 · ${detail}`;
    }
    if (this.vm.renderState === 'render') {
      return `负片重建中 ${Math.round(this.vm.progressPct)}% · 旧图保持`;
    }
    if (this.vm.renderState === 'reprint') {
      return '重印中 · 负片命中缓存';
    }
    if (this.vm.renderState === 'full') {
      return `1600 已上屏 · ${Math.round(this.vm.lastRenderMs)} ms`;
    }
    return this.vm.notice.length > 0 ? this.vm.notice : '等待重建';
  }

  @Builder
  pairRow() {
    Row() {
      Row() {
        Text('配对 ')
          .fontSize(TYPE.microSize)
          .lineHeight(TYPE.microLine)
          .fontColor(DARK.textSecondary)
        Text(shortPaperName(this.vm.paper))
          .fontSize(TYPE.microSize)
          .lineHeight(TYPE.microLine)
          .fontWeight(FontWeight.Medium)
          .fontColor(DARK.textPrimary)
        Text(' ✓')
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textSecondary)
      }
      Blank()
      Text(this.approxLine())
        .fontSize(TYPE.microSize)
        .lineHeight(TYPE.microLine)
        .fontColor(DARK.textSecondary)
    }
    .width('100%')
    .padding({ top: SPACE.xs })
  }

  private approxLine(): string {
    const other = approximationFor(this.vm.film, this.vm.paper);
    if (other === null) {
      return this.vm.paper.process === 'B&W' ? '无 LUT · 直接重印' : '无可替代相纸';
    }
    return `${other.strength === 'alias' ? '近似' : '备选'} ${shortPaperName(other)}`;
  }

  private printCost(): string {
    const paper = this.vm.paper;
    if (paper.lutMs <= 0) return '重印 直接 0.4–1.2 s';
    return `重印 ${paper.lutMs} ms`;
  }

  @Builder
  foot() {
    Row() {
      Text('profile 光谱数据 · 未修改')
        .fontSize(TYPE.microSize)
        .lineHeight(TYPE.microLine)
        .fontColor(DARK.textTertiary)
      Blank()
      Text(`${this.printCost()} / 重建 ${Math.round(this.vm.lastRenderMs)} ms`)
        .fontFeature(FONT_TABULAR)
        .fontSize(TYPE.microSize)
        .lineHeight(TYPE.microLine)
        .fontColor(DARK.textTertiary)
    }
    .width('100%')
    .padding({ top: SPACE.s, bottom: SPACE.xl })
    .border({ width: { top: 1 }, color: { top: DARK.lineSubtle } })
  }

  build() {
    Column() {
      this.grab()
      this.head()
      Text(this.vm.currentLine)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .lineHeight(TYPE.microLine)
        .fontColor(DARK.textSecondary)
        .width('100%')
        .height(28)

      Column({ space: SPACE.m }) {
        if (this.level === 1) {
          Grid() {
            ForEach(this.cards(), (film: FilmStock) => {
              GridItem() {
                this.filmCard(film)
              }
            }, (film: FilmStock) => film.id)
          }
          .columnsTemplate('1fr 1fr 1fr')
          .columnsGap(SPACE.s)
          .rowsGap(SPACE.s)
          .scrollBar(BarState.Off)
          // 审核第 2 条：滑到顶/底要给回弹反馈（不许边缘「硬停」）。
          .edgeEffect(EdgeEffect.Spring)
          .layoutWeight(1)

          this.pairRow()

          if (this.vm.busy || this.vm.renderState === 'failed') {
            this.progress()
          }
        } else {
          Scroll() {
            Row({ space: SPACE.s }) {
              ForEach(this.cards(), (film: FilmStock) => {
                this.filmCard(film)
              }, (film: FilmStock) => `row_${film.id}`)
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          // 横向同样要有左右边界回弹。
          .edgeEffect(EdgeEffect.Spring)
          .width('100%')
          .height(112)
          .onAreaChange((oldArea: Area, newArea: Area) => {
            this.fitCards(Number(newArea.width));
          })

          Row() {
            Text(`横滑浏览 · ${openFilmCount()} 支`)
              .fontSize(TYPE.microSize)
              .lineHeight(TYPE.microLine)
              .fontColor(DARK.textSecondary)
            Blank()
            Text(this.vm.notice.length > 0 ? this.vm.notice : '约 2.8 s 重建')
              .fontSize(TYPE.microSize)
              .lineHeight(TYPE.microLine)
              .fontColor(this.vm.notice.length > 0 ? DARK.accentInk : DARK.textSecondary)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .width('100%')
        }
      }
      .layoutWeight(1)
      .padding({ top: SPACE.s, bottom: SPACE.s })
      .alignItems(HorizontalAlign.Start)

      if (this.level === 1) {
        this.foot()
      }
    }
    .width('100%')
    .height(this.level === 1 ? '82%' : '46%')
    .padding({
      left: SPACE.pageH, right: SPACE.pageH,
      // 胶囊浮在抽屉之上：底部留 88 让它压不到卡片和页脚。
      // ★ v0.30.1：避让区归零时（隐藏系统栏）不能退到 88，必须仍有 ≥28vp 的手势条呼吸。
      bottom: 88 + safeBottomInset()
    })
    .backgroundColor(DARK.bgSurface)
    .borderRadius({ topLeft: RADIUS.sheetTop, topRight: RADIUS.sheetTop })
    .border({ width: { top: 1 }, color: { top: DARK.lineStrong } })
    .clip(true)
    .offset({ y: this.dragDy })
    .gesture(
      PanGesture({ direction: PanDirection.Vertical, distance: 8 })
        .onActionUpdate((event: GestureEvent) => {
          const dy = event.offsetY;
          // 82% 只能往下拖；38% 往下拖直接关闭（位移给一层阻尼）。
          this.dragDy = dy > 0 ? dy : 0;
        })
        .onActionEnd((event: GestureEvent) => {
          const dy = event.offsetY;
          const fast = Math.abs(event.velocityY) > 500;
          this.dragDy = 0;
          if (dy < -40 || (fast && event.velocityY < 0)) {
            if (this.level === 0) this.onLevelChange(1);
          } else if (dy > 40 || (fast && event.velocityY > 0)) {
            if (this.level === 1) {
              this.onLevelChange(0);
            } else {
              this.onClose();
            }
          }
        })
    )
  }
}
