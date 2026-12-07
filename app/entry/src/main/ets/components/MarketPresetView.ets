/**
 * 做什么：市场 › 配方页签（官方/我的配方列表、缩略图分级渲染/缓存、长按菜单、详情面板、重命名弹层）。
 * 依赖谁：model/marketModel、model/officialPresets、model/preset、services/officialPresetService、
 *         services/presetService、services/presetPreviewService、services/marketPresetOps、theme/*。
 * 被谁用：pages/S7Market.ets。
 */
import { common } from '@kit.AbilityKit';
import { DARK, FONT_FAMILY, METRICS, RADIUS, SPACE, TYPE } from '../theme/tokens';
import { PILL } from '../theme/layout';
import { glassBlur, glassFillColor } from '../theme/glass';
import { glassBarInset } from './GlassTopBar';
import { GlassBottomTail, TAB_BAR_HEIGHT, tabBarReserve, TAIL_BREATH } from './GlassBottomTail';
import { pageCurve, pageMotionDuration } from './motion';
import { PresetMeta } from '../model/preset';
import { OfficialPreset } from '../model/officialPresets';
import { officialPresets } from '../services/officialPresetService';
import { presetService } from '../services/presetService';
import { PresetPreviewResult, presetPreviewService } from '../services/presetPreviewService';
import {
  buildMinePresetCard,
  buildOfficialPresetCard,
  chunkPresetRows,
  filterPresetSections,
  formatPresetParamLines,
  PRESET_SECTION_TITLES,
  PresetCard,
  presetCategoryOptionsFrom,
  presetRowKey,
  PresetSection,
  presetSectionKey
} from '../model/marketModel';
import {
  deletePresetById,
  exportPresetWithPicker,
  importPresetWithPicker,
  renamePresetById,
  sharePresetCard
} from '../services/marketPresetOps';
import { hapticBoundary } from '../services/haptics';

const TAB_BAR_RESERVE = tabBarReserve() + TAIL_BREATH;
/** 卡片缩略图高度（vp）：两列等宽，固定高比 aspectRatio 更稳。 */
const PRESET_THUMB_H = 100;
/** 二级回退用的内置样张（CC0，见 rawfile/sample/LICENSE.txt）。 */
const PRESET_SAMPLE_RAWFILE = 'sample/default_scene.jpg';
/** 随包内置的官方配方封面（320px，构建期真渲）。 */
const PRESET_COVER_RAWFILE_DIR = 'presets/covers';
/** 配方网格列间距（vp）。 */
const PRESET_CARD_GAP = SPACE.s;
/** 分类条高度（vp）。 */
const FILTER_STRIP_H = 40;

/** 市场各分组共用头：标题 + 数量单位。 */
@ComponentV2
export struct MarketSectionHeader {
  @Require @Param title: string;
  @Require @Param count: number;
  @Require @Param unit: string;
  @Require @Param hasImmersive: boolean;

  build() {
    Row() {
      Text(this.title)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textSecondary)
        .letterSpacing(1)
        .layoutWeight(1)
      Text(`${this.count} ${this.unit}`)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textSecondary)
    }
    .width('100%')
    .height(32)
    .padding({ left: SPACE.pageH, right: SPACE.pageH })
    .backgroundColor(glassFillColor('overlay', this.hasImmersive))
    .backgroundBlurStyle(glassBlur('overlay', this.hasImmersive))
    .border({ width: { bottom: 1 }, color: { bottom: DARK.lineSubtle } })
  }
}

/** 配方列表与覆盖层共享的响应式状态与预览队列控制器。 */
@ObservedV2
export class MarketPresetStore {
  @Trace official: OfficialPreset[] = [];
  @Trace mine: PresetMeta[] = [];
  @Trace presetCards: PresetCard[] = [];
  @Trace presetThumbs: Map<string, string> = new Map<string, string>();
  @Trace presetStages: Map<string, string> = new Map<string, string>();

  loadPresets(context: common.UIAbilityContext): void {
    this.loadPresetsAsync(context).catch((): void => {
      // 读不到就维持上一次的列表（与同步版里 presetService 自己兜底的语义一致）。
    });
  }

  async loadPresetsAsync(context: common.UIAbilityContext): Promise<void> {
    this.official = officialPresets(context);
    this.mine = await presetService().listAsync(context);
    const thumbs: Map<string, string> = new Map<string, string>();
    const stages: Map<string, string> = new Map<string, string>();
    // m7：保留上一轮已渲好的缩略图/阶段（保存/删除后 loadPresets 不该把整屏打回 loading）。
    const oldThumbs = this.presetThumbs;
    const oldStages = this.presetStages;
    for (let i = 0; i < this.mine.length; i++) {
      const meta = this.mine[i];
      const oldThumb = oldThumbs.get(meta.id);
      if (oldThumb !== undefined) thumbs.set(meta.id, oldThumb);
      const oldStage = oldStages.get(meta.id);
      if (oldStage !== undefined) stages.set(meta.id, oldStage);
      if (meta.thumbPath.length > 0) {
        thumbs.set(meta.id, meta.thumbPath);
        stages.set(meta.id, 'cache');
      } else if (!stages.has(meta.id)) {
        // 我的配方没有封面：与官方渲染失败走同一套二级回退（样张 + 「示例」角标）。
        stages.set(meta.id, 'sample');
      }
    }
    for (let i = 0; i < this.official.length; i++) {
      const id = this.official[i].id;
      const oldThumb = oldThumbs.get(id);
      if (oldThumb !== undefined) thumbs.set(id, oldThumb);
      const oldStage = oldStages.get(id);
      if (oldStage !== undefined) stages.set(id, oldStage);
      if (stages.get(id) !== 'cache') {
        stages.set(id, 'cover');
      }
    }
    this.presetThumbs = thumbs;
    this.presetStages = stages;
    this.rebuildPresetCards(context);
    this.requestOfficialPreviews(context);
    this.requestMinePreviews(context);
  }

  requestMinePreviews(context: common.UIAbilityContext): void {
    const logPath = `${context.filesDir}/latent.log`;
    for (let i = 0; i < this.mine.length; i++) {
      const meta = this.mine[i];
      if (meta.thumbPath.length > 0 || this.presetThumbs.has(meta.id)) continue;
      const body = presetService().load(context, meta.id);
      if (body === null) continue;
      presetPreviewService.preview(context, logPath, meta.id, body,
        (result: PresetPreviewResult): void => {
          this.onPresetPreview(meta.id, result);
        });
    }
  }

  rebuildPresetCards(context: common.UIAbilityContext): void {
    const cards: PresetCard[] = [];
    for (let i = 0; i < this.official.length; i++) {
      cards.push(buildOfficialPresetCard(this.official[i]));
    }
    for (let i = 0; i < this.mine.length; i++) {
      const meta = this.mine[i];
      const body = presetService().load(context, meta.id);
      const card = buildMinePresetCard(meta, body);
      if (card !== null) cards.push(card);
    }
    this.presetCards = cards;
  }

  requestOfficialPreviews(context: common.UIAbilityContext): void {
    const logPath = `${context.filesDir}/latent.log`;
    for (let i = 0; i < this.official.length; i++) {
      const preset = this.official[i];
      presetPreviewService.preview(context, logPath, preset.id, preset.body,
        (result: PresetPreviewResult): void => {
          this.onPresetPreview(preset.id, result);
        });
    }
  }

  onPresetPreview(key: string, result: PresetPreviewResult): void {
    if (result.stage === 'cache' && result.path.length > 0) {
      const next: Map<string, string> = new Map<string, string>();
      this.presetThumbs.forEach((value: string, k: string) => {
        next.set(k, value);
      });
      next.set(key, result.path);
      this.presetThumbs = next;
      this.markPresetStage(key, 'cache');
      return;
    }
    if (this.presetStageOf(key) === 'cover') return;
    this.markPresetStage(key, result.stage);
  }

  presetThumbOf(key: string): string {
    return this.presetThumbs.get(key) ?? '';
  }

  /** 随包封面只有官方配方有（`rawfile/presets/covers/<官方 id>.jpg`）。 */
  hasBundledCover(key: string): boolean {
    for (let i = 0; i < this.official.length; i++) {
      if (this.official[i].id === key) return true;
    }
    return false;
  }

  presetStageOf(key: string): string {
    return this.presetStages.get(key) ?? (this.hasBundledCover(key) ? 'cover' : 'sample');
  }

  markPresetStage(key: string, stage: string): void {
    if (this.presetStageOf(key) === stage) return;
    const next: Map<string, string> = new Map<string, string>();
    this.presetStages.forEach((value: string, k: string) => {
      next.set(k, value);
    });
    next.set(key, stage);
    this.presetStages = next;
  }

  invalidatePreview(context: common.UIAbilityContext, key: string): void {
    presetPreviewService.invalidate(key);
    const card = this.presetCardByKey(context, key);
    if (card === null) {
      this.markPresetStage(key, 'sample');
      return;
    }
    this.markPresetStage(key, this.hasBundledCover(key) ? 'cover' : 'sample');
    presetPreviewService.preview(context, `${context.filesDir}/latent.log`, key, card.body,
      (result: PresetPreviewResult): void => {
        this.onPresetPreview(key, result);
      });
  }

  presetCardByKey(context: common.UIAbilityContext, key: string): PresetCard | null {
    if (key.length === 0) return null;
    if (this.presetCards.length === 0 && (this.official.length > 0 || this.mine.length > 0)) {
      this.rebuildPresetCards(context);
    }
    for (let i = 0; i < this.presetCards.length; i++) {
      if (this.presetCards[i].key === key) return this.presetCards[i];
    }
    return null;
  }

  cancelPreviews(): void {
    presetPreviewService.cancel();
  }
}

@ComponentV2
export struct MarketPresetView {
  @Require @Param store: MarketPresetStore;
  @Require @Param scroller: Scroller;
  @Require @Param hasImmersive: boolean;
  @Require @Param filterGroup: string;
  @Require @Param presetGenre: string;

  @Event onClearFilter: () => void = (): void => {};
  @Event onSelectGroup: (group: string) => void = (_group: string): void => {};
  @Event onSelectGenre: (genre: string) => void = (_genre: string): void => {};
  @Event onOpenDetail: (key: string) => void = (_key: string): void => {};
  @Event onOpenMenu: (key: string) => void = (_key: string): void => {};
  @Event onShowHint: (msg: string) => void = (_msg: string): void => {};

  private marketTouched: boolean = false;

  aboutToAppear(): void {
    this.store.loadPresets(getContext(this) as common.UIAbilityContext);
  }

  aboutToDisappear(): void {
    this.store.cancelPreviews();
  }

  private presetSections(): PresetSection[] {
    if (this.store.presetCards.length === 0
      && (this.store.official.length > 0 || this.store.mine.length > 0)) {
      this.store.rebuildPresetCards(getContext(this) as common.UIAbilityContext);
    }
    return filterPresetSections(this.store.presetCards, this.filterGroup, this.presetGenre);
  }

  private presetCategoryOptions(): string[] {
    return presetCategoryOptionsFrom(this.store.presetCards);
  }

  private chipOn(kind: string, label: string): boolean {
    if (kind === 'all') {
      return this.filterGroup.length === 0 && this.presetGenre.length === 0;
    }
    if (kind === 'g') return this.filterGroup === label;
    return this.presetGenre === label;
  }

  private async importPreset(): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    try {
      const meta = await importPresetWithPicker(context);
      if (meta === null) return;
      this.store.loadPresets(context);
      this.onShowHint(`已导入「${meta.name}」`);
    } catch (error) {
      const msg = error instanceof Error ? error.message : String(error);
      this.onShowHint(`导入失败：${msg}`);
    }
  }

  @Builder
  filterChip(label: string, kind: string, onTap: () => void) {
    Text(label)
      .fontFamily(FONT_FAMILY)
      .fontSize(PILL.fontSize)
      .fontColor(this.chipOn(kind, label) ? DARK.pillText : DARK.textSecondary)
      .height(PILL.height)
      .padding({ left: PILL.padH, right: PILL.padH })
      .borderRadius(PILL.radius)
      .backgroundColor(this.chipOn(kind, label) ? DARK.pillFill : DARK.wash)
      .border({ width: 1, color: this.chipOn(kind, label) ? Color.Transparent : DARK.lineStrong })
      .maxLines(1)
      .responseRegion({ x: 0, y: -8, width: '100%', height: 44 })
      .accessibilityText(this.chipOn(kind, label) ? `${label}，已选中` : label)
      .onClick(onTap)
  }

  @Builder
  presetCategoryStrip() {
    Scroll() {
      Row({ space: PILL.gap }) {
        this.filterChip('全部', 'all', () => {
          this.onClearFilter();
        })
        ForEach(PRESET_SECTION_TITLES, (title: string) => {
          this.filterChip(title, 'g', () => {
            this.onSelectGroup(title);
          })
        }, (title: string) => `ps:${title}`)
        if (this.presetCategoryOptions().length > 0) {
          Column()
            .width(1)
            .height(14)
            .backgroundColor(DARK.lineStrong)
            .margin({ left: SPACE.xs, right: SPACE.xs })
          ForEach(this.presetCategoryOptions(), (category: string) => {
            this.filterChip(category, 'c', () => {
              this.onSelectGenre(category);
            })
          }, (category: string) => `pc:${category}`)
        }
      }
      .height(FILTER_STRIP_H)
      .alignItems(VerticalAlign.Center)
      .padding({ right: SPACE.s })
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .width('100%')
    .height(FILTER_STRIP_H)
    .align(Alignment.Start)
  }

  @Builder
  presetHead() {
    Column() {
      Row()
        .width('100%')
        .height(glassBarInset())
      Row({ space: SPACE.m }) {
        Text('官方配方只读 · 我的配方长按可重命名/导出/删除')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
          .layoutWeight(1)
        Row({ space: SPACE.xs }) {
          SymbolGlyph($r('sys.symbol.plus'))
            .fontSize(16)
            .fontColor([DARK.textPrimary])
          Text('导入配方')
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.microSize)
            .fontColor(DARK.textPrimary)
        }
        .height(32)
        .padding({ left: SPACE.m, right: SPACE.m })
        .borderRadius(RADIUS.pill)
        .border({ width: 1, color: DARK.lineStrong })
        .responseRegion({ x: 0, y: -6, width: '100%', height: 44 })
        .onClick(() => {
          this.importPreset();
        })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .padding({ left: SPACE.pageH, right: SPACE.pageH, top: SPACE.xs, bottom: SPACE.s })
      Column() {
        this.presetCategoryStrip()
      }
      .width('100%')
      .padding({ left: SPACE.pageH, right: SPACE.pageH, bottom: SPACE.s })
    }
    .width('100%')
  }

  @Builder
  presetCard(card: PresetCard) {
    Column() {
      Stack({ alignContent: Alignment.TopStart }) {
        if (this.store.presetStageOf(card.key) === 'cache'
          && this.store.presetThumbOf(card.key).length > 0) {
          Image(`file://${this.store.presetThumbOf(card.key)}`)
            .width('100%')
            .height(PRESET_THUMB_H)
            .objectFit(ImageFit.Cover)
            .borderRadius(RADIUS.control)
            .onError(() => {
              this.store.invalidatePreview(getContext(this) as common.UIAbilityContext, card.key);
            })
        } else if (this.store.presetStageOf(card.key) === 'cover') {
          Image($rawfile(`${PRESET_COVER_RAWFILE_DIR}/${card.key}.jpg`))
            .width('100%')
            .height(PRESET_THUMB_H)
            .objectFit(ImageFit.Cover)
            .borderRadius(RADIUS.control)
            .onError(() => {
              this.store.markPresetStage(card.key, 'sample');
            })
        } else if (this.store.presetStageOf(card.key) === 'sample') {
          Image($rawfile(PRESET_SAMPLE_RAWFILE))
            .width('100%')
            .height(PRESET_THUMB_H)
            .objectFit(ImageFit.Cover)
            .borderRadius(RADIUS.control)
            .onError(() => {
              this.store.markPresetStage(card.key, 'none');
            })
        } else if (this.store.presetStageOf(card.key) === 'none') {
          Column({ space: 2 }) {
            Text(card.name.substring(0, 1))
              .fontFamily(FONT_FAMILY)
              .fontSize(TYPE.titleSize)
              .fontColor(DARK.textTertiary)
            Text('暂无预览')
              .fontFamily(FONT_FAMILY)
              .fontSize(TYPE.microSize)
              .fontColor(DARK.textTertiary)
          }
          .width('100%')
          .height(PRESET_THUMB_H)
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
          .borderRadius(RADIUS.control)
          .backgroundColor(DARK.bgRaised)
          .border({ width: 1, color: DARK.lineSubtle })
        } else {
          Column({ space: SPACE.xs }) {
            LoadingProgress()
              .width(16)
              .height(16)
              .color(DARK.textTertiary)
            Text('渲染中')
              .fontFamily(FONT_FAMILY)
              .fontSize(TYPE.captionSize)
              .fontColor(DARK.textTertiary)
          }
          .width('100%')
          .height(PRESET_THUMB_H)
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
          .borderRadius(RADIUS.control)
          .backgroundColor(DARK.bgRaised)
          .border({ width: 1, color: DARK.lineSubtle })
          .opacity(0.4)
        }
        Text(card.official ? '官方' : '我的')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(card.official ? DARK.accentInk : DARK.textSecondary)
          .padding({ left: SPACE.xs, right: SPACE.xs, top: 1, bottom: 1 })
          .borderRadius(2)
          .backgroundColor(card.official ? DARK.accentGhost : DARK.bgBase)
          .margin({ left: SPACE.xs, top: SPACE.xs })
        if (this.store.presetStageOf(card.key) === 'sample') {
          Text('示例')
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.microSize)
            .fontColor(DARK.onAccent)
            .padding({ left: SPACE.xs, right: SPACE.xs, top: 1, bottom: 1 })
            .borderRadius(2)
            .backgroundColor(DARK.accent)
            .margin({ right: SPACE.xs, bottom: SPACE.xs })
            .align(Alignment.BottomEnd)
        }
      }
      .width('100%')

      Text(card.name)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.bodySize)
        .fontColor(DARK.textPrimary)
        .fontWeight(FontWeight.Medium)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .margin({ top: SPACE.s })
      Text(card.meta)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textSecondary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .margin({ top: 2 })
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)
    .padding(SPACE.s)
    .backgroundColor(DARK.bgRaised)
    .borderRadius(RADIUS.card)
    .onClick(() => {
      this.onOpenDetail(card.key);
    })
    .gesture(LongPressGesture({ repeat: false, duration: 420 }).onAction(() => {
      this.onOpenMenu(card.key);
    }))
  }

  @Builder
  presetList() {
    List({ space: 0, scroller: this.scroller }) {
      ListItem() {
        this.presetHead()
      }
      ForEach(this.presetSections(), (sec: PresetSection) => {
        ListItem() {
          MarketSectionHeader({
            title: sec.title,
            count: sec.cards.length,
            unit: '条',
            hasImmersive: this.hasImmersive
          })
        }
        if (sec.cards.length === 0) {
          ListItem() {
            Text('还没有自己的配方 · 点右上角「导入配方」或从官方配方加入')
              .fontFamily(FONT_FAMILY)
              .fontSize(TYPE.captionSize)
              .fontColor(DARK.textTertiary)
              .width('100%')
              .padding({ left: SPACE.pageH, right: SPACE.pageH, top: SPACE.l, bottom: SPACE.l })
          }
        }
        ForEach(chunkPresetRows(sec.cards), (pair: PresetCard[], index: number) => {
          ListItem() {
            Row({ space: PRESET_CARD_GAP }) {
              this.presetCard(pair[0])
              if (pair.length > 1) {
                this.presetCard(pair[1])
              } else {
                Column().layoutWeight(1)
              }
            }
            .width('100%')
            .alignItems(VerticalAlign.Top)
            .padding({ left: SPACE.pageH, right: SPACE.pageH, bottom: PRESET_CARD_GAP })
          }
        }, (pair: PresetCard[], index: number) => presetRowKey(sec.title, pair, index))
      }, (sec: PresetSection) => presetSectionKey(sec))
      if (this.presetSections().length === 0) {
        ListItem() {
          Text('该题材下暂无配方，点「全部」查看其他')
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.captionSize)
            .fontColor(DARK.textSecondary)
            .width('100%')
            .padding({ left: SPACE.pageH, right: SPACE.pageH, top: SPACE.l, bottom: SPACE.l })
        }
      }
      ListItem() {
        GlassBottomTail()
      }
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .onScrollStart(() => {
      this.marketTouched = true;
    })
    .onReachStart(() => {
      if (this.marketTouched) hapticBoundary();
    })
    .onReachEnd(() => {
      if (this.marketTouched) hapticBoundary();
    })
  }

  build() {
    this.presetList()
  }
}

/** 配方页的三层覆盖层（详情 / 长按菜单 / 重命名弹层），压在 HdsNavigation 与 EdgeFadeBottom 之上。 */
@ComponentV2
export struct MarketPresetOverlays {
  @Require @Param store: MarketPresetStore;
  @Require @Param presetDetailKey: string;
  @Require @Param menuCardKey: string;
  @Require @Param renameId: string;
  @Require @Param hasImmersive: boolean;
  @Require @Param statusBarVp: number;

  @Event onCloseDetail: () => void = (): void => {};
  @Event onCloseMenu: () => void = (): void => {};
  @Event onOpenRename: (id: string) => void = (_id: string): void => {};
  @Event onCloseRename: () => void = (): void => {};
  @Event onApplyPreset: (card: PresetCard) => void = (_card: PresetCard): void => {};
  @Event onCopyToMine: (card: PresetCard, quiet: boolean) => void = (_card: PresetCard, _quiet: boolean): void => {};
  @Event onShowHint: (msg: string) => void = (_msg: string): void => {};

  @Local renameText: string = '';

  private cardByKey(key: string): PresetCard | null {
    return this.store.presetCardByKey(getContext(this) as common.UIAbilityContext, key);
  }

  private hasProject(): boolean {
    const project = AppStorage.get<string>('editorProjectId') ?? '';
    return project.length > 0;
  }

  private onMenuAction(label: string): void {
    const card = this.cardByKey(this.menuCardKey);
    this.onCloseMenu();
    if (card === null) return;
    if (label === '加入我的配方') {
      this.onCopyToMine(card, false);
    } else if (label === '重命名') {
      this.startRename(card);
    } else if (label === '设为封面') {
      this.onShowHint('设封面需要当前画面，请在编辑器的配方库里操作');
    } else if (label === '导出文件') {
      this.exportPreset(card);
    } else if (label === '分享') {
      this.sharePreset(card);
    } else if (label === '删除') {
      this.confirmDelete(card);
    }
  }

  private async exportPreset(card: PresetCard): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    try {
      const saved = await exportPresetWithPicker(context, card);
      if (saved) this.onShowHint('已导出 .latentpreset');
    } catch (error) {
      const msg = error instanceof Error ? error.message : String(error);
      this.onShowHint(`导出失败：${msg}`);
    }
  }

  private async sharePreset(card: PresetCard): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    try {
      await sharePresetCard(context, card);
    } catch (error) {
      const msg = error instanceof Error ? error.message : String(error);
      this.onShowHint(`分享失败：${msg}`);
    }
  }

  private startRename(card: PresetCard): void {
    if (card.official) return;
    this.renameText = card.name;
    this.onOpenRename(card.key);
  }

  private async confirmRename(): Promise<void> {
    const id = this.renameId;
    const name = this.renameText.trim();
    if (id.length === 0) return;
    if (name.length === 0) {
      this.onShowHint('配方名称不能为空');
      return;
    }
    const context = getContext(this) as common.UIAbilityContext;
    try {
      const meta = await renamePresetById(context, id, name);
      this.onCloseRename();
      this.store.loadPresets(context);
      this.onShowHint(`已重命名为「${meta.name}」`);
    } catch (error) {
      const msg = error instanceof Error ? error.message : String(error);
      this.onShowHint(`重命名失败：${msg}`);
    }
  }

  private confirmDelete(card: PresetCard): void {
    if (card.official) {
      this.onShowHint('官方配方只读，不能删除');
      return;
    }
    AlertDialog.show({
      title: '删除配方',
      message: `「${card.name}」会被永久删除（含封面），不可恢复。`,
      autoCancel: true,
      primaryButton: {
        value: '取消',
        action: (): void => {
        }
      },
      secondaryButton: {
        value: '删除',
        fontColor: DARK.warnText,
        action: (): void => {
          this.doDelete(card);
        }
      }
    });
  }

  private async doDelete(card: PresetCard): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    try {
      await deletePresetById(context, card.key);
      if (this.presetDetailKey === card.key) this.onCloseDetail();
      this.store.loadPresets(context);
      this.onShowHint('已删除');
    } catch (error) {
      const msg = error instanceof Error ? error.message : String(error);
      this.onShowHint(`删除失败：${msg}`);
    }
  }

  @Builder
  menuRow(label: string, primary: boolean) {
    Row() {
      Text(label)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.bodySize)
        .fontColor(primary ? DARK.accentInk : DARK.textPrimary)
        .layoutWeight(1)
    }
    .width('100%')
    .height(METRICS.touchMin)
    .padding({ left: SPACE.l, right: SPACE.l })
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.onMenuAction(label);
    })
  }

  @Builder
  presetMenuLayer() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(DARK.overlay)
        .onClick(() => {
          this.onCloseMenu();
        })

      if (this.cardByKey(this.menuCardKey) !== null) {
        Column({ space: 0 }) {
          Text((this.cardByKey(this.menuCardKey) as PresetCard).name)
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.captionSize)
            .fontColor(DARK.textPrimary)
            .width('100%')
            .padding({ left: SPACE.l, right: SPACE.l, top: SPACE.m, bottom: SPACE.m })
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          this.menuRow('加入我的配方', true)
          if (!(this.cardByKey(this.menuCardKey) as PresetCard).official) {
            this.menuRow('重命名', false)
            this.menuRow('设为封面', false)
          }
          this.menuRow('导出文件', false)
          this.menuRow('分享', false)
          if (!(this.cardByKey(this.menuCardKey) as PresetCard).official) {
            this.menuRow('删除', false)
          }
          this.menuRow('取消', false)
        }
        .width('100%')
        .padding({ bottom: TAB_BAR_HEIGHT })
        .backgroundColor(glassFillColor('overlay', this.hasImmersive))
        .backgroundBlurStyle(glassBlur('overlay', this.hasImmersive))
        .borderRadius({ topLeft: RADIUS.card, topRight: RADIUS.card })
        .border({ width: 1, color: DARK.lineSubtle })
      }
    }
    .width('100%')
    .height('100%')
    .transition(TransitionEffect.OPACITY.animation({ duration: 250 }))
  }

  @Builder
  presetDetailPanel() {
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
          this.onCloseDetail();
        })

        Text('配方详情')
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

      if (this.cardByKey(this.presetDetailKey) !== null) {
        Scroll() {
          Column({ space: SPACE.m }) {
            Stack({ alignContent: Alignment.Center }) {
              if (this.store.presetStageOf(this.presetDetailKey) === 'cache'
                && this.store.presetThumbOf(this.presetDetailKey).length > 0) {
                Image(`file://${this.store.presetThumbOf(this.presetDetailKey)}`)
                  .width('100%')
                  .height('100%')
                  .objectFit(ImageFit.Contain)
                  .onError(() => {
                    this.store.invalidatePreview(
                      getContext(this) as common.UIAbilityContext,
                      this.presetDetailKey
                    );
                  })
              } else if (this.store.presetStageOf(this.presetDetailKey) === 'cover') {
                Image($rawfile(`${PRESET_COVER_RAWFILE_DIR}/${this.presetDetailKey}.jpg`))
                  .width('100%')
                  .height('100%')
                  .objectFit(ImageFit.Contain)
                  .onError(() => {
                    this.store.markPresetStage(this.presetDetailKey, 'sample');
                  })
              } else if (this.store.presetStageOf(this.presetDetailKey) === 'sample') {
                Image($rawfile(PRESET_SAMPLE_RAWFILE))
                  .width('100%')
                  .height('100%')
                  .objectFit(ImageFit.Contain)
                  .onError(() => {
                    this.store.markPresetStage(this.presetDetailKey, 'none');
                  })
              } else if (this.store.presetStageOf(this.presetDetailKey) === 'none') {
                Column({ space: 2 }) {
                  Text((this.cardByKey(this.presetDetailKey) as PresetCard).name.substring(0, 1))
                    .fontFamily(FONT_FAMILY)
                    .fontSize(TYPE.titleSize)
                    .fontColor(DARK.textTertiary)
                  Text('暂无预览')
                    .fontFamily(FONT_FAMILY)
                    .fontSize(TYPE.microSize)
                    .fontColor(DARK.textTertiary)
                }
              } else {
                Column({ space: SPACE.s }) {
                  LoadingProgress()
                    .width(16)
                    .height(16)
                    .color(DARK.textTertiary)
                  Text('渲染中')
                    .fontFamily(FONT_FAMILY)
                    .fontSize(TYPE.captionSize)
                    .fontColor(DARK.textTertiary)
                }
                .opacity(0.4)
              }
              if (this.store.presetStageOf(this.presetDetailKey) === 'sample') {
                Text('示例')
                  .fontFamily(FONT_FAMILY)
                  .fontSize(TYPE.microSize)
                  .fontColor(DARK.onAccent)
                  .padding({ left: SPACE.xs, right: SPACE.xs, top: 1, bottom: 1 })
                  .borderRadius(2)
                  .backgroundColor(DARK.accent)
                  .margin({ right: SPACE.m, bottom: SPACE.m })
                  .align(Alignment.BottomEnd)
              }
            }
            .width('100%')
            .aspectRatio(4 / 3)
            .backgroundColor(DARK.bgRaised)
            .borderRadius(RADIUS.card)
            .border({ width: 1, color: DARK.lineSubtle })

            Row() {
              Text((this.cardByKey(this.presetDetailKey) as PresetCard).name)
                .fontFamily(FONT_FAMILY)
                .fontSize(TYPE.titleSize)
                .fontColor(DARK.textPrimary)
                .fontWeight(FontWeight.Medium)
                .layoutWeight(1)
              Text((this.cardByKey(this.presetDetailKey) as PresetCard).official ? '官方' : '我的')
                .fontFamily(FONT_FAMILY)
                .fontSize(TYPE.microSize)
                .fontColor((this.cardByKey(this.presetDetailKey) as PresetCard).official
                  ? DARK.accentInk : DARK.textSecondary)
                .padding({ left: SPACE.xs, right: SPACE.xs, top: 1, bottom: 1 })
                .borderRadius(2)
                .border({ width: 1, color: DARK.lineSubtle })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            Text((this.cardByKey(this.presetDetailKey) as PresetCard).meta)
              .fontFamily(FONT_FAMILY)
              .fontSize(TYPE.captionSize)
              .fontColor(DARK.textSecondary)
              .width('100%')

            if ((this.cardByKey(this.presetDetailKey) as PresetCard).desc.length > 0) {
              Text((this.cardByKey(this.presetDetailKey) as PresetCard).desc)
                .fontFamily(FONT_FAMILY)
                .fontSize(TYPE.bodySize)
                .fontColor(DARK.textSecondary)
                .lineHeight(TYPE.bodyLine)
                .width('100%')
            }

            Column({ space: SPACE.xs }) {
              ForEach(formatPresetParamLines(this.cardByKey(this.presetDetailKey) as PresetCard),
                (line: string) => {
                  Text(line)
                    .fontFamily(FONT_FAMILY)
                    .fontSize(TYPE.captionSize)
                    .fontColor(DARK.textSecondary)
                    .width('100%')
                }, (line: string, index: number) => `${index}_${line}`)
            }
            .width('100%')
            .padding(SPACE.m)
            .backgroundColor(DARK.bgRaised)
            .borderRadius(RADIUS.card)

            if (this.hasProject()) {
              Button('套用到当前照片')
                .width('100%')
                .height(METRICS.touchMin)
                .fontFamily(FONT_FAMILY)
                .fontSize(TYPE.bodySize)
                .fontColor(DARK.onAccent)
                .backgroundColor(DARK.accent)
                .borderRadius(RADIUS.control)
                .onClick(() => {
                  this.onApplyPreset(this.cardByKey(this.presetDetailKey) as PresetCard);
                })
            }

            if ((this.cardByKey(this.presetDetailKey) as PresetCard).official) {
              Button('加入我的配方')
                .width('100%')
                .height(METRICS.touchMin)
                .fontFamily(FONT_FAMILY)
                .fontSize(TYPE.bodySize)
                .fontColor(DARK.textPrimary)
                .backgroundColor(DARK.bgRaised)
                // ★ Button 的 border 不带 radius 会把圆角重置成 0 —— v0.59.4 统一补 radius。
                .border({ width: 1, color: DARK.lineStrong, radius: RADIUS.control })
                .borderRadius(RADIUS.control)
                .onClick(() => {
                  this.onCopyToMine(this.cardByKey(this.presetDetailKey) as PresetCard, false);
                })
            }

            Row({ space: SPACE.m }) {
              Button('导出文件')
                .layoutWeight(1)
                .height(METRICS.touchMin)
                .fontFamily(FONT_FAMILY)
                .fontSize(TYPE.bodySize)
                .fontColor(DARK.textPrimary)
                .backgroundColor(DARK.bgRaised)
                // ★ Button 的 border 不带 radius 会把圆角重置成 0 —— v0.59.4 统一补 radius。
                .border({ width: 1, color: DARK.lineStrong, radius: RADIUS.control })
                .borderRadius(RADIUS.control)
                .onClick(() => {
                  this.exportPreset(this.cardByKey(this.presetDetailKey) as PresetCard);
                })
              Button('分享')
                .layoutWeight(1)
                .height(METRICS.touchMin)
                .fontFamily(FONT_FAMILY)
                .fontSize(TYPE.bodySize)
                .fontColor(DARK.textPrimary)
                .backgroundColor(DARK.bgRaised)
                // ★ Button 的 border 不带 radius 会把圆角重置成 0 —— v0.59.4 统一补 radius。
                .border({ width: 1, color: DARK.lineStrong, radius: RADIUS.control })
                .borderRadius(RADIUS.control)
                .onClick(() => {
                  this.sharePreset(this.cardByKey(this.presetDetailKey) as PresetCard);
                })
            }
            .width('100%')

            if (!(this.cardByKey(this.presetDetailKey) as PresetCard).official) {
              Button('删除配方')
                .width('100%')
                .height(METRICS.touchMin)
                .fontFamily(FONT_FAMILY)
                .fontSize(TYPE.bodySize)
                .fontColor(DARK.warnText)
                .backgroundColor(Color.Transparent)
                // ★ Button 的 border 不带 radius 会把圆角重置成 0 —— v0.59.4 统一补 radius。
                .border({ width: 1, color: DARK.warnText, radius: RADIUS.control })
                .borderRadius(RADIUS.control)
                .onClick(() => {
                  this.confirmDelete(this.cardByKey(this.presetDetailKey) as PresetCard);
                })
            }
          }
          .width('100%')
          .padding({ left: SPACE.pageH, right: SPACE.pageH, bottom: TAB_BAR_RESERVE })
        }
        .layoutWeight(1)
        .width('100%')
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(DARK.bgBase)
    .transition(TransitionEffect.OPACITY.animation({ duration: pageMotionDuration(), curve: pageCurve() }))
  }

  @Builder
  renameLayer() {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(DARK.overlay)
        .onClick(() => {
          this.onCloseRename();
        })

      Column({ space: SPACE.m }) {
        Text('重命名配方')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.bodySize)
          .fontColor(DARK.textPrimary)
          .fontWeight(FontWeight.Medium)
          .width('100%')
        TextInput({ text: this.renameText, placeholder: '配方名称' })
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.bodySize)
          .fontColor(DARK.textPrimary)
          .placeholderColor(DARK.textTertiary)
          .backgroundColor(DARK.bgBase)
          .borderRadius(RADIUS.control)
          .border({ width: 1, color: DARK.lineStrong })
          .height(METRICS.touchMin)
          .onChange((value: string) => {
            this.renameText = value;
          })
        Row({ space: SPACE.m }) {
          Button('取消')
            .layoutWeight(1)
            .height(METRICS.touchMin)
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.bodySize)
            .fontColor(DARK.textPrimary)
            .backgroundColor(DARK.bgBase)
            .borderRadius(RADIUS.control)
            .onClick(() => {
              this.onCloseRename();
            })
          Button('保存')
            .layoutWeight(1)
            .height(METRICS.touchMin)
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.bodySize)
            .fontColor(DARK.onAccent)
            .backgroundColor(DARK.accent)
            .borderRadius(RADIUS.control)
            .onClick(() => {
              this.confirmRename();
            })
        }
        .width('100%')
      }
      .width('86%')
      .padding(SPACE.l)
      .backgroundColor(glassFillColor('overlay', this.hasImmersive))
      .backgroundBlurStyle(glassBlur('overlay', this.hasImmersive))
      .borderRadius(RADIUS.card)
      .border({ width: 1, color: DARK.lineSubtle })
    }
    .width('100%')
    .height('100%')
    .transition(TransitionEffect.OPACITY.animation({ duration: 250 }))
  }

  build() {
    Stack() {
      if (this.presetDetailKey.length > 0) {
        this.presetDetailPanel()
      }
      if (this.menuCardKey.length > 0) {
        this.presetMenuLayer()
      }
      if (this.renameId.length > 0) {
        this.renameLayer()
      }
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(
      this.presetDetailKey.length > 0 || this.menuCardKey.length > 0 || this.renameId.length > 0
        ? HitTestMode.Default : HitTestMode.None
    )
  }
}
