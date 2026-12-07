/**
 * 做什么：市场 › 配置模式（材料显隐勾选 + 手柄拖拽排序 + 全选/恢复默认底栏）。
 * 依赖谁：model/marketModel、services/haptics、theme/*、components/GlassTopBar、components/GlassBottomTail。
 * 被谁用：pages/S7Market.ets。
 */
import { DARK, FONT_FAMILY, METRICS, RADIUS, SPACE, TYPE } from '../theme/tokens';
import { glassBlur, glassFillColor } from '../theme/glass';
import { glassBarInset } from './GlassTopBar';
import { GlassBottomTail } from './GlassBottomTail';
import { marketCoverPath, MarketRow } from '../model/marketModel';
import { hapticBoundary } from '../services/haptics';

/** 配置行高：拖拽按整行交换，位移换算也靠它。 */
const CONFIG_ROW_H = 56;
/** 过半行才换位：必须与 `CONFIG_ROW_H` 同量纲（半行 = 28）。 */
const DRAG_STEP = CONFIG_ROW_H / 2;
/** 拖拽自动滚动的边缘带（vp）：指针进了列表上下 60vp 就用代码滚半行。 */
const DRAG_EDGE = 60;
/** 自动滚动的节流（ms）。 */
const DRAG_SCROLL_MS = 70;
/** 列表缓存行数：拖出可见窗口后还能活这么久，超过就会被 List 回收。 */
const CACHED_ROWS = 6;
/** 配置行缩略图边长。 */
const CONFIG_THUMB = 34;

/** 市场列表与配置列表共用的圆型勾选框（未开放材料为虚线框）。 */
@ComponentV2
export struct MarketCheckBox {
  @Require @Param on: boolean;
  @Require @Param available: boolean;

  build() {
    Stack() {
      if (this.on) {
        Text('✓')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.onAccent)
          .fontWeight(FontWeight.Bold)
      }
    }
    .width(18)
    .height(18)
    .borderRadius(9)
    .backgroundColor(this.on ? DARK.accent : Color.Transparent)
    // 未开放材料用虚线框 + 弱描边：不能勾，也不能看起来像「勾了又没生效」。
    .border({
      width: 1,
      color: this.available ? (this.on ? DARK.accentInk : DARK.lineStrong) : DARK.lineSubtle,
      style: this.available ? BorderStyle.Solid : BorderStyle.Dashed
    })
  }
}

@ComponentV2
export struct MarketConfigList {
  @Require @Param kind: number;
  @Require @Param rows: MarketRow[];
  @Require @Param orderFull: string[];
  @Require @Param visibleCount: number;
  @Require @Param draggingId: string;
  @Require @Param hasImmersive: boolean;
  @Require @Param scroller: Scroller;

  @Event onDraggingIdChange: (id: string) => void = (_id: string): void => {};
  @Event onMoveBy: (step: number) => boolean = (_step: number): boolean => false;
  @Event onDragCommit: () => void = (): void => {};
  @Event onToggleVisible: (id: string) => void = (_id: string): void => {};
  @Event onSelectAll: () => void = (): void => {};
  @Event onRestoreDefault: () => void = (): void => {};

  /** 同步追踪当前拖拽 id，避免父组件 @Param 异步回传导致丢帧。 */
  private activeDragId: string = '';
  private dragLast: number = 0;
  private dragAcc: number = 0;
  private listTop: number = 0;
  private listBottom: number = 0;
  private firstRow: number = 0;
  private lastRow: number = 999;
  private dragScrollAt: number = 0;
  private configTouched: boolean = false;

  @Monitor('draggingId')
  onDraggingPropChanged(): void {
    if (this.draggingId.length === 0) {
      this.activeDragId = '';
      this.dragLast = 0;
      this.dragAcc = 0;
    }
  }

  private dragStart(id: string): void {
    this.activeDragId = id;
    this.dragLast = 0;
    this.dragAcc = 0;
    this.dragScrollAt = 0;
    this.onDraggingIdChange(id);
  }

  /**
   * @param offsetY 相对手势起点的位移（换位数学只认它，与列表滚动无关）。
   * @param pointerY 手指当前的屏幕 y（vp），只用于自动滚动的边缘判定。
   */
  private dragMove(offsetY: number, pointerY: number): void {
    if (this.activeDragId.length === 0) return;
    const rowAt = this.rows.findIndex((row: MarketRow) => row.id === this.activeDragId);
    const listAt = rowAt + 1;
    if (rowAt < 0 || listAt < this.firstRow - CACHED_ROWS || listAt > this.lastRow + CACHED_ROWS) {
      this.dragEnd();
      return;
    }
    this.dragAcc += offsetY - this.dragLast;
    this.dragLast = offsetY;
    while (this.dragAcc > DRAG_STEP) {
      if (!this.moveBy(1)) {
        this.dragAcc = 0;
        break;
      }
      this.dragAcc = 0;
    }
    while (this.dragAcc < -DRAG_STEP) {
      if (!this.moveBy(-1)) {
        this.dragAcc = 0;
        break;
      }
      this.dragAcc = 0;
    }
    this.autoScroll(pointerY);
  }

  /**
   * 指针进入上下 60vp 带就滚半行。
   */
  private autoScroll(pointerY: number): void {
    if (pointerY < 0 || this.listBottom - this.listTop <= DRAG_EDGE * 2) return;
    const now = Date.now();
    if (this.dragScrollAt > 0 && now - this.dragScrollAt < DRAG_SCROLL_MS) return;
    let dy = 0;
    if (pointerY < this.listTop + DRAG_EDGE) {
      dy = -DRAG_STEP;
    } else if (pointerY > this.listBottom - DRAG_EDGE) {
      dy = DRAG_STEP;
    }
    if (dy === 0) return;
    this.dragScrollAt = now;
    this.scroller.scrollBy(0, dy);
  }

  private moveBy(step: number): boolean {
    return this.onMoveBy(step);
  }

  private dragEnd(): void {
    if (this.activeDragId.length === 0) return;
    this.activeDragId = '';
    this.dragLast = 0;
    this.dragAcc = 0;
    this.onDraggingIdChange('');
    this.onDragCommit();
  }

  @Builder
  configHead() {
    Column() {
      Row()
        .width('100%')
        .height(glassBarInset())
      Row() {
        Text('拖动手柄调整顺序 · 勾选框决定是否出现在编辑器')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
          .width('100%')
          .padding({ left: SPACE.pageH, right: SPACE.pageH })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .padding({ top: SPACE.xs, bottom: SPACE.s })
    }
    .width('100%')
  }

  @Builder
  handleBar() {
    Column({ space: 3 }) {
      Row().width(12).height(1).backgroundColor(DARK.textTertiary)
      Row().width(12).height(1).backgroundColor(DARK.textTertiary)
      Row().width(12).height(1).backgroundColor(DARK.textTertiary)
    }
    .width(METRICS.touchMin)
    .height(CONFIG_ROW_H)
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  configRow(row: MarketRow) {
    Row() {
      Text(`${this.orderFull.indexOf(row.id) + 1}`)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textTertiary)
        .textAlign(TextAlign.End)
        .width(20)

      Row() {
        this.handleBar()
      }
      .width(METRICS.touchMin)
      .height(CONFIG_ROW_H)
      .justifyContent(FlexAlign.Center)
      .gesture(
        PanGesture({ fingers: 1, direction: PanDirection.Vertical, distance: 2 })
          .onActionStart(() => {
            this.dragStart(row.id);
          })
          .onActionUpdate((event: GestureEvent) => {
            const fingers: FingerInfo[] = event.fingerList;
            const pointerY = fingers.length > 0 ? fingers[0].globalY : -1;
            this.dragMove(event.offsetY, pointerY);
          })
          .onActionEnd(() => {
            this.dragEnd();
          })
          .onActionCancel(() => {
            this.dragEnd();
          })
      )

      Image($rawfile(marketCoverPath(this.kind, row.id)))
        .width(CONFIG_THUMB)
        .height(CONFIG_THUMB)
        .objectFit(ImageFit.Cover)
        .borderRadius(RADIUS.control)
        .border({ width: 1, color: DARK.lineSubtle })
        .flexShrink(0)

      Column({ space: 2 }) {
        Text(row.brand.length > 0 ? `${row.brand} ${row.name}` : row.name)
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.bodySize)
          .fontColor(DARK.textPrimary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(row.meta)
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .padding({ left: SPACE.m, right: SPACE.s })

      Row() {
        MarketCheckBox({ on: row.on, available: row.available })
      }
      .width(METRICS.touchMin)
      .height(METRICS.touchMin)
      .justifyContent(FlexAlign.End)
      .onClick(() => {
        this.onToggleVisible(row.id);
      })
    }
    .width('100%')
    .height(CONFIG_ROW_H)
    .padding({ left: SPACE.pageH, right: SPACE.pageH })
    .backgroundColor(this.draggingId === row.id ? DARK.bgRaised : Color.Transparent)
    .opacity(row.available ? 1 : 0.45)
    .border({ width: { bottom: 1 }, color: { bottom: DARK.lineSubtle } })
  }

  @Builder
  configFooter() {
    Column() {
      Row() {
        Text('全选')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.textPrimary)
          .height(METRICS.touchMin)
          .padding({ left: SPACE.xs, right: SPACE.m })
          .onClick(() => {
            this.onSelectAll();
          })
        Blank()
        Text('恢复默认')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.textSecondary)
          .height(METRICS.touchMin)
          .padding({ left: SPACE.m, right: SPACE.xs })
          .onClick(() => {
            this.onRestoreDefault();
          })
      }
      .width('100%')
      .height(METRICS.touchMin)
      .alignItems(VerticalAlign.Center)

      Text(`${this.visibleCount} 项显示 · 至少 1 项`)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textTertiary)
        .width('100%')
        .margin({ bottom: SPACE.s })
    }
    .width('100%')
    .padding({ left: SPACE.pageH, right: SPACE.pageH })
    .backgroundColor(glassFillColor('overlay', this.hasImmersive))
    .backgroundBlurStyle(glassBlur('overlay', this.hasImmersive))
    .border({ width: { top: 1 }, color: { top: DARK.lineSubtle } })
  }

  @Builder
  configList() {
    List({ space: 0, scroller: this.scroller }) {
      ListItem() {
        this.configHead()
      }
      ForEach(this.rows, (row: MarketRow) => {
        ListItem() {
          this.configRow(row)
        }
      }, (row: MarketRow) => `${row.id}_${row.on ? 1 : 0}`)
      ListItem() {
        this.configFooter()
      }
      ListItem() {
        GlassBottomTail()
      }
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .cachedCount(CACHED_ROWS)
    .enableScrollInteraction(this.draggingId.length === 0)
    .onScrollIndex((first: number, last: number) => {
      this.firstRow = first;
      this.lastRow = last;
    })
    .onScrollStart(() => {
      this.configTouched = true;
    })
    .onReachStart(() => {
      if (this.configTouched) hapticBoundary();
    })
    .onReachEnd(() => {
      if (this.configTouched) hapticBoundary();
    })
    .onAreaChange((_old: Area, now: Area) => {
      const top = Number(now.globalPosition.y);
      const h = Number(now.height);
      if (Number.isFinite(top) && Number.isFinite(h) && h > 0) {
        this.listTop = top;
        this.listBottom = top + h;
      }
    })
  }

  build() {
    this.configList()
  }
}
