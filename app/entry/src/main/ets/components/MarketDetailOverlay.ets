/**
 * 做什么：市场 › 材料详情全屏覆盖层（左原图 / 右成片实时样张渲染 + 显隐开关）。
 * 依赖谁：model/marketData、model/marketModel、services/marketPreviewService、theme/*、components/motion。
 * 被谁用：pages/S7Market.ets。
 */
import { common } from '@kit.AbilityKit';
import { DARK, FONT_FAMILY, METRICS, RADIUS, SPACE, TYPE } from '../theme/tokens';
import { glassBlur, glassFillColor } from '../theme/glass';
import { tabBarReserve, TAIL_BREATH } from './GlassBottomTail';
import { pageCurve, pageMotionDuration } from './motion';
import { findMarketPaper } from '../model/marketData';
import {
  buildMarketRow,
  calcCompareMaxH,
  MarketRow,
  previewAspectOf
} from '../model/marketModel';
import {
  MarketPreviewRequest,
  MarketPreviewResult,
  marketPreviewService
} from '../services/marketPreviewService';

const TAB_BAR_RESERVE = tabBarReserve() + TAIL_BREATH;
/** 相纸详情里配哪支胶片：黑白纸配 Tri-X，彩色纸配 Portra 400（都是已开放、默认相纸可用的组合）。 */
const PAPER_BW_FILM = 'kodak_tri_x_400';
const PAPER_COLOR_FILM = 'kodak_portra_400';
/** 边框详情配哪支胶片（默认 3:2 彩色）。 */
const FRAME_BASE_FILM = 'kodak_portra_400';
/** 详情对比图两半之间的间距（vp）。 */
const COMPARE_GAP = SPACE.s;
/** 边框类成片的哑光内边距（vp）。 */
const FRAME_MATTE_PAD = SPACE.s;

@ComponentV2
export struct MarketDetailOverlay {
  @Require @Param kind: number;
  @Require @Param detailId: string;
  @Require @Param visible: boolean;
  @Require @Param hasImmersive: boolean;
  @Require @Param statusBarVp: number;

  @Event onToggleVisible: (id: string, on: boolean) => void = (_id: string, _on: boolean): void => {};
  @Event onClose: () => void = (): void => {};

  /** 详情左原图/右成片（v0.32.0）：0 未开始 / 1 渲染中 / 2 就绪 / 3 失败。 */
  @Local previewState: number = 0;
  @Local previewPath: string = '';
  @Local previewW: number = 0;
  @Local previewH: number = 0;

  aboutToAppear(): void {
    if (this.detailId.length > 0) {
      this.startPreview();
    }
  }

  aboutToDisappear(): void {
    marketPreviewService.cancel();
  }

  /**
   * 详情打开/切换：渲一张内置样张的对比成片；关掉详情就取消。
   */
  @Monitor('detailId', 'kind')
  onDetailChanged(): void {
    this.startPreview();
  }

  private detailRow(): MarketRow | null {
    if (this.detailId.length === 0) return null;
    return buildMarketRow(this.kind, this.detailId, this.visible);
  }

  private detailTitle(): string {
    const row = this.detailRow();
    if (row === null) return '';
    return row.brand.length > 0 ? `${row.brand} ${row.name}` : row.name;
  }

  private detailMeta(): string {
    const row = this.detailRow();
    if (row === null) return '';
    return `${row.group} · ${row.meta}`;
  }

  private detailDesc(): string {
    const row = this.detailRow();
    if (row === null) return '';
    return row.desc;
  }

  private detailTag(): string {
    const row = this.detailRow();
    if (row === null) return '';
    return row.available ? '已支持' : 'v1.1';
  }

  private previewRequest(): MarketPreviewRequest | null {
    if (this.detailId.length === 0) return null;
    if (this.kind === 0) {
      return { kind: 'film', id: this.detailId, baseFilmId: this.detailId };
    }
    if (this.kind === 1) {
      const paper = findMarketPaper(this.detailId);
      const bw = paper !== null && paper.groupKey === 'bw';
      return { kind: 'paper', id: this.detailId, baseFilmId: bw ? PAPER_BW_FILM : PAPER_COLOR_FILM };
    }
    return { kind: 'frame', id: this.detailId, baseFilmId: FRAME_BASE_FILM };
  }

  private startPreview(): void {
    this.previewPath = '';
    this.previewW = 0;
    this.previewH = 0;
    const req = this.previewRequest();
    if (req === null) {
      marketPreviewService.cancel();
      this.previewState = 0;
      return;
    }
    const context = getContext(this) as common.UIAbilityContext;
    this.previewState = 1;
    marketPreviewService.preview(context, `${context.filesDir}/latent.log`, req, this.onPreviewResult);
  }

  /** 结果回来时详情可能已经换了材料：对不上就丢（服务侧也会按 epoch 丢弃）。 */
  private onPreviewResult: (result: MarketPreviewResult) => void = (result: MarketPreviewResult): void => {
    const req = this.previewRequest();
    if (req === null || result.kind !== req.kind || result.id !== req.id) return;
    if (result.ok && result.path.length > 0) {
      this.previewPath = result.path;
      this.previewW = result.width;
      this.previewH = result.height;
      this.previewState = 2;
    } else {
      this.previewState = 3;
    }
  };

  private previewAspect(): number {
    return previewAspectOf(this.kind, this.detailId, this.previewW, this.previewH);
  }

  private compareMaxH(): number {
    return calcCompareMaxH(this.previewAspect(), SPACE.pageH, COMPARE_GAP);
  }

  @Builder
  compareStrip() {
    Row({ space: COMPARE_GAP }) {
      this.comparePane('原图', true)
      this.comparePane('成片', false)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  comparePane(caption: string, original: boolean) {
    Stack({ alignContent: Alignment.TopStart }) {
      if (original) {
        Image($rawfile('sample/default_scene.jpg'))
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
      } else if (this.previewState === 2 && this.previewPath.length > 0) {
        Image(`file://${this.previewPath}`)
          .width('100%')
          .height('100%')
          .objectFit(this.kind === 2 ? ImageFit.Contain : ImageFit.Cover)
      } else if (this.previewState === 3) {
        Column() {
          Text('本机渲染失败')
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.microSize)
            .fontColor('#5A5A5E') // token-exempt: 白底模拟画布上的降级文案
            .textAlign(TextAlign.Center)
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        // token-exempt: 模拟照片画布
        .backgroundColor(Color.White)
      } else {
        Column({ space: SPACE.s }) {
          LoadingProgress()
            .width(22)
            .height(22)
            .color(DARK.textSecondary)
          Text('渲染中…')
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.microSize)
            .fontColor(DARK.textTertiary)
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .backgroundColor(DARK.bgRaised)
      }

      Text(caption)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        // token-exempt: 叠在照片上
        .fontColor('#FFFFFF')
        .padding({ left: SPACE.xs, right: SPACE.xs, top: 1, bottom: 1 })
        .borderRadius(RADIUS.control)
        .backgroundColor('rgba(0,0,0,0.45)')
        .margin({ left: SPACE.xs, top: SPACE.xs })
    }
    .layoutWeight(1)
    .aspectRatio(this.previewAspect())
    .constraintSize({ maxHeight: this.compareMaxH() })
    .padding(this.kind === 2 && !original ? FRAME_MATTE_PAD : 0)
    .backgroundColor(DARK.bgRaised)
    .borderRadius(RADIUS.card)
    .clip(true)
  }

  @Builder
  detailPanel() {
    Column() {
      Row() {
        Row() {
          SymbolGlyph($r('sys.symbol.chevron_left'))
            .fontSize(18)
            .fontColor([DARK.textPrimary])
        }
        .width(40)
        .height(40)
        .borderRadius(20)
        .justifyContent(FlexAlign.Center)
        .backgroundColor(glassFillColor('overlay', this.hasImmersive))
        .backgroundBlurStyle(glassBlur('overlay', this.hasImmersive))
        .border({ width: 1, color: DARK.lineSubtle })
        .flexShrink(0)
        .responseRegion({ x: 0, y: -2, width: 44, height: 44 })
        .onClick(() => {
          this.onClose();
        })

        Text('材料详情')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.bodySize)
          .fontColor(DARK.textSecondary)
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
          .padding({ right: 40 })
      }
      .width('100%')
      .height(56 + this.statusBarVp)
      .padding({ left: SPACE.pageH, right: SPACE.pageH, top: this.statusBarVp })
      .alignItems(VerticalAlign.Center)

      Scroll() {
        Column({ space: SPACE.m }) {
          this.compareStrip()

          Row() {
            Text(this.detailTitle())
              .fontFamily(FONT_FAMILY)
              .fontSize(TYPE.titleSize)
              .fontColor(DARK.textPrimary)
              .fontWeight(FontWeight.Medium)
              .layoutWeight(1)
            Text(this.detailTag())
              .fontFamily(FONT_FAMILY)
              .fontSize(TYPE.microSize)
              .fontColor(DARK.textTertiary)
              .padding({ left: SPACE.xs, right: SPACE.xs, top: 1, bottom: 1 })
              .borderRadius(2)
              .border({ width: 1, color: DARK.lineSubtle })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          Text(this.detailMeta())
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.captionSize)
            .fontColor(DARK.textSecondary)
            .width('100%')

          Text(this.detailDesc())
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.bodySize)
            .fontColor(DARK.textSecondary)
            .lineHeight(TYPE.bodyLine)
            .width('100%')

          Row() {
            Column({ space: 2 }) {
              Text('在编辑器中显示')
                .fontFamily(FONT_FAMILY)
                .fontSize(TYPE.bodySize)
                .fontColor(DARK.textPrimary)
              Text('关掉只是从卡片行移除，市场里仍然看得到')
                .fontFamily(FONT_FAMILY)
                .fontSize(TYPE.microSize)
                .fontColor(DARK.textTertiary)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Toggle({ type: ToggleType.Switch, isOn: this.visible })
              .selectedColor(DARK.accent)
              .switchPointColor(DARK.bgBase)
              .onChange((isOn: boolean) => {
                this.onToggleVisible(this.detailId, isOn);
              })
          }
          .width('100%')
          .height(METRICS.touchMin)
          .alignItems(VerticalAlign.Center)
          .border({ width: { top: 1, bottom: 1 }, color: { top: DARK.lineSubtle, bottom: DARK.lineSubtle } })
        }
        .width('100%')
        .padding({ left: SPACE.pageH, right: SPACE.pageH, bottom: SPACE.l })
      }
      .layoutWeight(1)
      .width('100%')
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)

      Row() {
        Button('回到列表')
          .width('100%')
          .height(METRICS.touchMin)
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.bodySize)
          .fontColor(DARK.onAccent)
          .backgroundColor(DARK.accent)
          .borderRadius(RADIUS.control)
          .onClick(() => {
            this.onClose();
          })
      }
      .width('100%')
      .padding({ left: SPACE.pageH, right: SPACE.pageH, bottom: TAB_BAR_RESERVE })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(DARK.bgBase)
    // 160ms（旧值）低于审核下限 200ms；改为按屏幕分档，与 9 个压栈页同一份规格。
    .transition(TransitionEffect.OPACITY.animation({ duration: pageMotionDuration(), curve: pageCurve() }))
  }

  build() {
    Stack() {
      if (this.detailId.length > 0) {
        this.detailPanel()
      }
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(this.detailId.length > 0 ? HitTestMode.Default : HitTestMode.None)
  }
}
