/**
 * 做什么：首页「同组多帧」对比选片面板（B 选片，2 格 / 4 格）。
 * 依赖谁：theme/tokens；`model/photoGroups` 的时间文案由父页面预处理好再传进来。
 * 被谁用：pages/S1Home（`bindSheet`）。
 *
 * 纯展示：不读文件、不解码、不删项目。缩略图只用 `thumb.jpg`（480 长边），
 * `Image.syncLoad(false)` 让 4 格解码走异步线程；**禁止**在这里用 `preview.jpg`
 * （1600 长边，4 张 ≈31MB，见 `155-透视与多帧方案.md` §B3）。
 */

import { DARK, FONT_FAMILY, FONT_TABULAR, RADIUS, SPACE, TYPE } from '../theme/tokens';

/** 一格的数据：父页面从 `ProjectMeta` + 分组结果拼好。 */
export interface CompareItem {
  id: string;
  /** 缩略图绝对路径（`thumb.jpg`）。 */
  thumbPath: string;
  /** 拍摄时间（epoch ms）；0 = 没有拍摄时间。 */
  shotAt: number;
  /** 导入时间（epoch ms）：无拍摄时间时显示它。 */
  importedAt: number;
}

/** 长按删除的门槛，与首页卡片一致（设计 07 §2：400 ms）。 */
const LONG_PRESS_MS = 400;

@ComponentV2
export struct CompareSelectSheet {
  @Param items: CompareItem[] = [];
  /** 面板标题，如「同一次拍摄 · 4 张」。 */
  @Param title: string = '';
  @Local gridSize: number = 2;
  @Local page: number = 0;
  @Event onPick: (id: string) => void = () => {};
  @Event onDelete: (id: string) => void = () => {};
  @Event onClose: () => void = () => {};

  @Monitor('gridSize')
  onGridSizeChanged(): void {
    this.page = 0;
  }

  @Monitor('items')
  onItemsChanged(): void {
    this.page = 0;
  }

  private pageCount(): number {
    if (this.items.length === 0) return 1;
    return Math.ceil(this.items.length / this.gridSize);
  }

  private pageStart(): number {
    return this.page * this.gridSize;
  }

  /** 当前页的格子（末尾不足时少画，不补空位：对比面板不需要对齐网格）。 */
  private visibleItems(): CompareItem[] {
    const start = this.pageStart();
    return this.items.slice(start, start + this.gridSize);
  }

  private thumbUri(path: string): string {
    return path.startsWith('file://') ? path : `file://${path}`;
  }

  private timeLabel(item: CompareItem): string {
    const ts = item.shotAt > 0 ? item.shotAt : item.importedAt;
    if (!Number.isFinite(ts) || ts <= 0) return '';
    const d = new Date(ts);
    const pad2 = (n: number): string => (n < 10 ? `0${n}` : `${n}`);
    const hhmm = `${pad2(d.getHours())}:${pad2(d.getMinutes())}`;
    const mmdd = `${pad2(d.getMonth() + 1)}-${pad2(d.getDate())}`;
    return item.shotAt > 0 ? `${mmdd} ${hhmm}` : `导入 ${mmdd} ${hhmm}`;
  }

  private go(delta: number): void {
    const next = this.page + delta;
    if (next < 0 || next >= this.pageCount()) return;
    this.page = next;
  }

  @Builder
  modeChip(label: string, size: number) {
    Row() {
      Text(label)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.captionSize)
        .fontColor(this.gridSize === size ? DARK.onAccent : DARK.textSecondary)
    }
    .height(44)
    .padding({ left: SPACE.m, right: SPACE.m })
    .justifyContent(FlexAlign.Center)
    .borderRadius(RADIUS.control)
    .backgroundColor(this.gridSize === size ? DARK.accent : DARK.bgRaised)
    .onClick(() => {
      this.gridSize = size;
    })
    .accessibilityText(`每页 ${size} 格`)
  }

  @Builder
  cell(item: CompareItem, ordinal: number) {
    Column({ space: 2 }) {
      Stack({ alignContent: Alignment.TopStart }) {
        Image(this.thumbUri(item.thumbPath))
          .width('100%')
          .aspectRatio(1)
          .objectFit(ImageFit.Cover)
          .borderRadius(RADIUS.card)
          .backgroundColor(DARK.bgSurface)
          // 异步解码：4 格同时同步解码会按住 sheet 首帧。
          .syncLoad(false)
          .draggable(false)
        // 序号：22vp 圆内一个字，实际渲染 ≥8vp（AGENTS §1.1）。
        Text(`${ordinal}`)
          .fontFamily(FONT_TABULAR)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.overlayText)
          .width(22)
          .height(22)
          .textAlign(TextAlign.Center)
          .borderRadius(11)
          // token-exempt: 压在照片上
          .backgroundColor('rgba(11,11,12,0.72)')
          .margin({ left: 6, top: 6 })
      }
      .width('100%')

      Text(this.timeLabel(item))
        .fontFamily(FONT_TABULAR)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textTertiary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
    }
    .layoutWeight(1)
    .onClick(() => {
      this.onPick(item.id);
    })
    .gesture(
      LongPressGesture({ repeat: false, duration: LONG_PRESS_MS })
        .onAction(() => {
          this.onDelete(item.id);
        })
    )
    .accessibilityText(`第 ${ordinal} 张，点选进编辑器，长按删除`)
  }

  @Builder
  closeButton() {
    Stack() {
      SymbolGlyph($r('sys.symbol.xmark'))
        .fontSize(16)
        .fontColor([DARK.textSecondary])
    }
    .width(44)
    .height(44)
    .alignContent(Alignment.Center)
    .borderRadius(22)
    .onClick(() => {
      this.onClose();
    })
    .accessibilityText('关闭对比')
  }

  @Builder
  pagerButton(delta: number) {
    Stack() {
      SymbolGlyph(delta < 0 ? $r('sys.symbol.chevron_left') : $r('sys.symbol.chevron_right'))
        .fontSize(18)
        .fontColor([this.canGo(delta) ? DARK.textPrimary : DARK.textTertiary])
    }
    .width(44)
    .height(44)
    .alignContent(Alignment.Center)
    .borderRadius(22)
    .backgroundColor(DARK.bgRaised)
    .opacity(this.canGo(delta) ? 1 : 0.4)
    .enabled(this.canGo(delta))
    .onClick(() => {
      this.go(delta);
    })
    .accessibilityText(delta < 0 ? '上一组照片' : '下一组照片')
  }

  private canGo(delta: number): boolean {
    const next = this.page + delta;
    return next >= 0 && next < this.pageCount();
  }

  build() {
    Column({ space: SPACE.s }) {
      Row() {
        Text(this.title)
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.sectionSize)
          .fontColor(DARK.textPrimary)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        this.closeButton()
      }
      .width('100%')

      Row({ space: SPACE.xs }) {
        this.modeChip('2 格', 2)
        this.modeChip('4 格', 4)
        Text('点选进编辑器 · 长按删除')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
          .layoutWeight(1)
          .textAlign(TextAlign.End)
      }
      .width('100%')

      if (this.gridSize === 2) {
        Row({ space: SPACE.s }) {
          ForEach(this.visibleItems(), (item: CompareItem, index: number) => {
            this.cell(item, this.pageStart() + index + 1)
          }, (item: CompareItem) => `${item.id}-${this.page}`)
          // 末页只剩 1 张时补一个空槽：否则最后一张会横跨整行，2 格不再「左右并排」。
          if (this.visibleItems().length < 2) {
            Column().layoutWeight(1)
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
      } else {
        Column({ space: SPACE.s }) {
          Row({ space: SPACE.s }) {
            ForEach(this.visibleItems().slice(0, 2), (item: CompareItem, index: number) => {
              this.cell(item, this.pageStart() + index + 1)
            }, (item: CompareItem) => `${item.id}-${this.page}`)
            if (this.visibleItems().length < 2) {
              Column().layoutWeight(1)
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Top)
          if (this.visibleItems().length > 2) {
            Row({ space: SPACE.s }) {
              ForEach(this.visibleItems().slice(2), (item: CompareItem, index: number) => {
                this.cell(item, this.pageStart() + index + 3)
              }, (item: CompareItem) => `${item.id}-${this.page}`)
              if (this.visibleItems().length < 4) {
                Column().layoutWeight(1)
              }
            }
            .width('100%')
            .alignItems(VerticalAlign.Top)
          }
        }
        .width('100%')
      }

      if (this.pageCount() > 1) {
        Row({ space: SPACE.m }) {
          this.pagerButton(-1)
          Text(`第 ${this.page + 1} / ${this.pageCount()} 页`)
            .fontFamily(FONT_TABULAR)
            .fontSize(TYPE.microSize)
            .fontColor(DARK.textSecondary)
          this.pagerButton(1)
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .margin({ top: SPACE.xs })
      }
    }
    .width('100%')
    .padding({ left: SPACE.l, right: SPACE.l, top: SPACE.m, bottom: SPACE.l })
  }
}
