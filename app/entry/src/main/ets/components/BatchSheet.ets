/**
 * 做什么：首页多选态的「批量套配方」抽屉——官方配方 + 我的配方只读列表，
 *         选中一个后显示「将套用到 N 张」+ 3400 长边 JPEG 档位 + 开始。
 * 依赖谁：model/preset（PresetMeta）、model/officialPresets、model/materials、theme/tokens。
 * 被谁用：pages/S1Home。
 *
 * 纯展示：不读文件、不写盘、不开引擎；套用/导出全部由父页面走 services/batchExport。
 */
import { PresetMeta } from '../model/preset';
import { OfficialPreset, officialMeta } from '../model/officialPresets';
import { FilmStock, PaperStock, findFilm, findPaper, shortPaperName } from '../model/materials';
import { DARK, FONT_FAMILY, RADIUS, SPACE, TYPE } from '../theme/tokens';

@ComponentV2
export struct BatchSheet {
  @Param official: OfficialPreset[] = [];
  @Param presets: PresetMeta[] = [];
  @Param count: number = 0;
  /** 我的配方列表异步加载中：先出骨架，避免打开抽屉卡一下。 */
  @Param loading: boolean = false;
  /** 选中项：`official:<id>` / `mine:<id>` / 空串 = 未选。 */
  @Local selectedKey: string = '';
  @Event onStart: (presetId: string, official: boolean) => void = () => {};
  @Event onClose: () => void = () => {};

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

  private selectedId(): string {
    const colon = this.selectedKey.indexOf(':');
    return colon > 0 ? this.selectedKey.substring(colon + 1) : '';
  }

  private selectedIsOfficial(): boolean {
    return this.selectedKey.startsWith('official:');
  }

  private selectedName(): string {
    const id = this.selectedId();
    if (id.length === 0) return '';
    if (this.selectedIsOfficial()) {
      for (let i = 0; i < this.official.length; i++) {
        if (this.official[i].id === id) return this.official[i].name;
      }
      return '';
    }
    for (let i = 0; i < this.presets.length; i++) {
      if (this.presets[i].id === id) return this.presets[i].name;
    }
    return '';
  }

  private rowBackground(key: string): string {
    return this.selectedKey === key ? DARK.accentGhost : DARK.bgRaised;
  }

  private rowBorder(key: string): number {
    return this.selectedKey === key ? 1 : 0;
  }

  @Builder
  sectionTitle(text: string) {
    Text(text)
      .fontFamily(FONT_FAMILY)
      .fontSize(TYPE.captionSize)
      .fontColor(DARK.textSecondary)
      .width('100%')
      .margin({ top: SPACE.xs })
  }

  @Builder
  officialRow(item: OfficialPreset) {
    Row({ space: SPACE.m }) {
      Stack() {
        Text(item.name.substring(0, 1))
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.sectionSize)
          .fontColor(DARK.accentInk)
      }
      .width(48)
      .height(48)
      .borderRadius(RADIUS.card)
      .backgroundColor(DARK.bgBase)
      .alignContent(Alignment.Center)

      Column({ space: 2 }) {
        Text(item.name)
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.bodySize)
          .fontColor(DARK.textPrimary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(officialMeta(item))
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
    .height(64)
    .padding({ left: SPACE.s, right: SPACE.s })
    .backgroundColor(this.rowBackground(`official:${item.id}`))
    .borderRadius(RADIUS.card)
    .border({ width: this.rowBorder(`official:${item.id}`), color: DARK.accentInk })
    .onClick(() => {
      this.selectedKey = `official:${item.id}`;
    })
  }

  @Builder
  mineRow(item: PresetMeta) {
    Row({ space: SPACE.m }) {
      if (item.thumbPath.length > 0) {
        Image(this.thumbUri(item.thumbPath))
          .width(48)
          .height(48)
          .objectFit(ImageFit.Cover)
          .borderRadius(RADIUS.card)
          .backgroundColor(DARK.bgBase)
      } else {
        Stack() {
          Text('无预览')
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.microSize)
            .fontColor(DARK.textTertiary)
        }
        .width(48)
        .height(48)
        .borderRadius(RADIUS.card)
        .backgroundColor(DARK.bgBase)
        .alignContent(Alignment.Center)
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
    .height(64)
    .padding({ left: SPACE.s, right: SPACE.s })
    .backgroundColor(this.rowBackground(`mine:${item.id}`))
    .borderRadius(RADIUS.card)
    .border({ width: this.rowBorder(`mine:${item.id}`), color: DARK.accentInk })
    .onClick(() => {
      this.selectedKey = `mine:${item.id}`;
    })
  }

  build() {
    Column({ space: SPACE.s }) {
      Row() {
        Text('批量套配方')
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

      if (this.official.length === 0 && this.presets.length === 0 && !this.loading) {
        Column({ space: SPACE.s }) {
          Text('还没有可用配方')
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.bodySize)
            .fontColor(DARK.textPrimary)
          Text('官方配方缺失，且你还没有在编辑器里存过配方')
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.captionSize)
            .fontColor(DARK.textTertiary)
            .textAlign(TextAlign.Center)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        Scroll() {
          Column({ space: SPACE.xs }) {
            if (this.official.length > 0) {
              this.sectionTitle('官方配方')
              ForEach(this.official, (item: OfficialPreset) => {
                this.officialRow(item)
              }, (item: OfficialPreset) => item.id)
            }
            if (this.presets.length > 0) {
              this.sectionTitle('我的配方')
              ForEach(this.presets, (item: PresetMeta) => {
                this.mineRow(item)
              }, (item: PresetMeta) => item.id)
            } else if (this.loading) {
              this.sectionTitle('我的配方')
              ForEach([0, 1], (index: number) => {
                Column()
                  .width('100%')
                  .height(64)
                  .borderRadius(RADIUS.card)
                  .backgroundColor(DARK.bgRaised)
              }, (index: number) => `${index}`)
            }
          }
          .width('100%')
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
      }

      if (this.selectedKey.length > 0) {
        Column({ space: SPACE.xs }) {
          Text(`将套用到 ${this.count} 张`)
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.bodySize)
            .fontColor(DARK.textPrimary)
            .width('100%')
          Text(`${this.selectedName()} · 3400 长边 JPEG`)
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.captionSize)
            .fontColor(DARK.textSecondary)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
        .width('100%')
        .padding(SPACE.m)
        .backgroundColor(DARK.bgRaised)
        .borderRadius(RADIUS.card)

        Button('开始')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.bodySize)
          .fontColor(DARK.onAccent)
          .backgroundColor(DARK.accent)
          .borderRadius(RADIUS.control)
          .height(48)
          .width('100%')
          .onClick(() => {
            this.onStart(this.selectedId(), this.selectedIsOfficial());
          })
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: SPACE.l, right: SPACE.l, top: SPACE.s, bottom: SPACE.m })
  }
}
