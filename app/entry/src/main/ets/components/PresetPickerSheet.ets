/**
 * 做什么：批量套配方时的配方选择抽屉（只读列表，不负责套用/写盘）。
 * 依赖谁：model/preset、model/materials、theme/tokens。
 * 被谁用：pages/S1Home（多选底栏「套用配方」）。
 *
 * 为什么单独建：`components/PresetSheet.ets` 由另一条线维护，本页只消费它的数据形状；
 * 这里保持纯展示（`@Param presets` + `@Event onPick`），不 import 任何服务，避免两边耦合。
 */
import { PresetMeta } from '../model/preset';
import { FilmStock, PaperStock, findFilm, findPaper, shortPaperName } from '../model/materials';
import { DARK, FONT_FAMILY, RADIUS, SPACE, TYPE } from '../theme/tokens';

@ComponentV2
export struct PresetPickerSheet {
  @Param presets: PresetMeta[] = [];
  /** v0.48.2 M12：异步列表加载中，先画骨架。 */
  @Param loading: boolean = false;
  @Event onPick: (id: string) => void = () => {};
  @Event onClose: () => void = () => {};
  @Local brokenThumb: string = '';

  /** v0.48.2 M3：缩略图是绝对路径，Image 必须带 file:// 前缀，否则整列为空。 */
  private thumbUri(path: string): string {
    return path.startsWith('file://') ? path : `file://${path}`;
  }

  private filmName(id: string): string {
    const film: FilmStock | null = findFilm(id);
    return film !== null ? film.name : id;
  }

  private paperName(id: string): string {
    const paper: PaperStock | null = findPaper(id);
    return paper !== null ? shortPaperName(paper) : id;
  }

  build() {
    Column({ space: SPACE.s }) {
      Row() {
        Text('套用配方')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.sectionSize)
          .fontColor(DARK.textPrimary)
          .layoutWeight(1)
        Text('取消')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.bodySize)
          .fontColor(DARK.textSecondary)
          .height(44)
          .padding({ left: SPACE.m, right: SPACE.m })
          .textAlign(TextAlign.Center)
          .responseRegion({ x: 0, y: 0, width: '100%', height: '100%' })
          .onClick(() => {
            this.onClose();
          })
      }
      .width('100%')
      .height(44)

      if (this.loading && this.presets.length === 0) {
        Column({ space: SPACE.s }) {
          ForEach([0, 1, 2], (index: number) => {
            Row({ space: SPACE.m }) {
              Column()
                .width(56)
                .height(56)
                .borderRadius(RADIUS.card)
                .backgroundColor(DARK.bgRaised)
              Column({ space: SPACE.xs }) {
                Column()
                  .width('60%')
                  .height(12)
                  .borderRadius(6)
                  .backgroundColor(DARK.bgRaised)
                Column()
                  .width('40%')
                  .height(10)
                  .borderRadius(5)
                  .backgroundColor(DARK.bgRaised)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
            }
            .width('100%')
            .height(68)
            .padding({ left: SPACE.s, right: SPACE.s })
          }, (index: number) => `${index}`)
        }
        .width('100%')
        .layoutWeight(1)
      } else if (this.presets.length === 0) {
        Column({ space: SPACE.s }) {
          Text('还没有配方')
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.bodySize)
            .fontColor(DARK.textPrimary)
          Text('先在编辑器里调好一张，点「存配方」')
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.captionSize)
            .fontColor(DARK.textTertiary)
        }
        .width('100%')
        .height(180)
        .justifyContent(FlexAlign.Center)
      } else {
        Scroll() {
          Column({ space: SPACE.xs }) {
            ForEach(this.presets, (item: PresetMeta) => {
              Row({ space: SPACE.m }) {
                if (item.thumbPath.length > 0 && this.brokenThumb !== item.id) {
                  Image(this.thumbUri(item.thumbPath))
                    .width(56)
                    .height(56)
                    .objectFit(ImageFit.Cover)
                    .borderRadius(RADIUS.card)
                    .backgroundColor(DARK.bgRaised)
                    .onError(() => {
                      this.brokenThumb = item.id;
                    })
                } else {
                  Stack() {
                    Text('无预览')
                      .fontFamily(FONT_FAMILY)
                      .fontSize(TYPE.microSize)
                      .fontColor(DARK.textTertiary)
                  }
                  .width(56)
                  .height(56)
                  .borderRadius(RADIUS.card)
                  .backgroundColor(DARK.bgRaised)
                }
                Column({ space: 2 }) {
                  Text(item.name)
                    .fontFamily(FONT_FAMILY)
                    .fontSize(TYPE.bodySize)
                    .fontColor(DARK.textPrimary)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(`${this.filmName(item.filmId)} · ${this.paperName(item.paperId)}`)
                    .fontFamily(FONT_FAMILY)
                    .fontSize(TYPE.microSize)
                    .fontColor(DARK.textTertiary)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
              }
              .width('100%')
              .height(68)
              .padding({ left: SPACE.s, right: SPACE.s })
              .borderRadius(RADIUS.card)
              .onClick(() => {
                this.onPick(item.id);
              })
            }, (item: PresetMeta) => item.id)
          }
          .width('100%')
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: SPACE.l, right: SPACE.l, top: SPACE.s, bottom: SPACE.m })
  }
}
