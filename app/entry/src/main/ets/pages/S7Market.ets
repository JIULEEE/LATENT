/**
 * 做什么：材料市场 —— 胶片/相纸/边框的目录 + 详情 + 勾选显隐 + 拖拽排序（设计 10 的 M2–M7）+ 配方页签入口。
 * 依赖谁：model/marketModel（纯模型与筛选）、services/marketConfig（顺序与显隐）、
 *         services/marketPresetOps（配方导入/转存）、components/MarketDetailOverlay、
 *         components/MarketConfigList、components/MarketPresetView、@kit.UIDesignKit、theme/tokens。
 * 被谁用：MainPage 的中间 Tab（首页 / 市场 / 设置）。
 */
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { SymbolGlyphModifier, display, window } from '@kit.ArkUI';
import {
  HdsNavigation,
  HdsNavigationMenuContentOptions,
  HdsNavigationMenuItemOptions,
  HdsNavigationTitleMode,
  TextStyleMode
} from '@kit.UIDesignKit';
import { DARK, FONT_FAMILY, METRICS, RADIUS, SPACE, TYPE } from '../theme/tokens';
import { PILL } from '../theme/layout';
import { glassBlur, glassFillColor } from '../theme/glass';
import { canonicalIds, availableIds, loadHidden, loadOrder, MarketKind, saveOrder } from '../services/marketConfig';
import { hapticBoundary, hapticSelect, hapticTick } from '../services/haptics';
import { cutoutShift, glassBarInset, GLASS_SAFE_AREA_EDGES, GLASS_SAFE_AREA_TYPES, glassTitleBar, safeBottomInset } from '../components/GlassTopBar';
import { EdgeFadeBottom } from '../components/EdgeFade';
import { GlassBottomTail, TAIL_BREATH, tabBarReserve } from '../components/GlassBottomTail';
import { pageCurve } from '../components/motion';
import {
  buildMarketRow,
  extractBrandOptions,
  extractGroupOptions,
  filterMarketRows,
  groupMarketSections,
  marketCoverPath,
  MarketRow,
  MarketSection,
  moveVisibleInOrder,
  PresetCard,
  projectMarketRows
} from '../model/marketModel';
import { copyOfficialToMine } from '../services/marketPresetOps';
import { MarketDetailOverlay } from '../components/MarketDetailOverlay';
import { MarketCheckBox, MarketConfigList } from '../components/MarketConfigList';
import {
  MarketPresetOverlays,
  MarketPresetStore,
  MarketPresetView,
  MarketSectionHeader
} from '../components/MarketPresetView';
import { marketConfigRect, TourScreen } from '../model/tourGeometry';
import { firstStepOfPage, hasStepsForPage, prefsTourStore, setTourSeen, tourFlow } from '../services/tour';
import { TourOverlay } from '../components/TourOverlay';

/** 悬浮胶囊底栏要避让的高度（vp）= 胶囊顶到屏底的距离 + 8vp 呼吸。 */
const TAB_BAR_RESERVE = tabBarReserve() + TAIL_BREATH;
/** 拒绝提示的停留时间（1.8 s）。 */
const HINT_MS = 1800;
/** 目录缩略图边长。 */
const THUMB_SIZE = 56;
/** 下拉面板宽度（vp）：22 图标 + 文字 + 右侧勾 + 两侧 12 内边距，一行放得下。 */
const KIND_MENU_W = 168;
/** 下拉面板里一行的高度：与 HDS 菜单项同一量级，指腹好点。 */
const KIND_ROW_H = 48;
/** 类别记忆（v0.32.1）：与 marketConfig 同一个 preferences 文件，键名独立，不碰顺序/显隐数组。 */
const TAB_STORE = 'latent_market';
const TAB_KEY = 'market_tab';
/** 分类条高度（vp）：28 药丸 + 上下各 6 呼吸位；横向可滚，不换行。 */
const FILTER_STRIP_H = 40;

@ComponentV2
export struct S7Market {
  /** 0 胶片 / 1 相纸 / 2 边框 / 3 配方：与下拉的顺序一致。 */
  @Local kind: number = 0;
  @Local hasImmersive: boolean = false;

  // v0.46.1 审核合规（A3）：S7Market 此前没挂 pageTransition，路由压栈时默认瞬切。
  pageTransition() {
    PageTransitionEnter({ duration: 320, curve: pageCurve() }).opacity(0)
      .onEnter((_type: RouteType, progress: number) => {
        if (progress <= 0) console.info(`[MOTION] enter S7Market start t=${Date.now()}`);
        if (progress >= 1) console.info(`[MOTION] enter S7Market end t=${Date.now()}`);
      });
    PageTransitionExit({ duration: 320, curve: pageCurve() }).opacity(0);
  }

  /** 类别下拉展开态（v0.32.1）：点标题栏的「胶片 ▾」切，选一项或点外面收起。 */
  @Local kindMenu: boolean = false;
  /** 市场分类筛选：`filterGroup` = 类型名，`filterBrand` = 品牌名。两个空 = 全部。 */
  @Local filterGroup: string = '';
  @Local filterBrand: string = '';
  /** 配方页题材筛选：与 `filterGroup`（来源：官方配方 / 我的配方）正交。 */
  @Local presetGenre: string = '';
  @Local configMode: boolean = false;
  /** 材料详情覆盖层：非空即显示。 */
  @Local detailId: string = '';
  /** 配方详情 / 重命名 / 长按菜单覆盖层状态（由 S7Market 统一收口以响应系统返回键）。 */
  @Local presetDetailKey: string = '';
  @Local renameId: string = '';
  @Local menuCardKey: string = '';
  /** 状态栏高度（vp）：详情覆盖层的返回行要避让它。 */
  @Local statusBarVp: number = 0;
  /** 拒绝操作时的提示（胶囊上方 1.8 s）。 */
  @Local hint: string = '';
  private hintTimer: number = -1;
  // 新手教程：市场只出「右上角配置」一步；配置按钮矩形按标题栏几何推导。
  @Local private tourOn: boolean = false;
  @Local private tourW: number = 360;
  @Local private tourH: number = 780;
  private tourTimer: number = -1;
  /** MainPage 的返回键信号：+1 即「关掉当前覆盖层」。 */
  @Param closeTick: number = 0;
  /** 当前页签是否在前台：教程只在市场可见时出本页步骤。 */
  @Param active: boolean = false;
  /** 全部 id 的顺序（含隐藏项）：市场列表按它排，勾掉的材料不会沉到末尾。 */
  @Local orderFull: string[] = [];
  /** 落盘的那份 = 可见集合 + 顺序，就是 `saveOrder` 的入参。 */
  @Local visible: string[] = [];
  /** 正在拖的行：只用于高亮，拖动本身是整行交换。 */
  @Local draggingId: string = '';
  /** 配置列表与市场列表滚动控制器（交由 HdsNavigation.bindToScrollable）。 */
  private configScroller: Scroller = new Scroller();
  private marketScroller: Scroller = new Scroller();
  /** 配方页响应式数据与预览队列控制器。 */
  private presetStore: MarketPresetStore = new MarketPresetStore();
  /** 切页签保住各分类的隐藏状态。 */
  private fullCache: Map<string, string[]> = new Map<string, string[]>();
  private visibleCache: Map<string, string[]> = new Map<string, string[]>();
  /** 边界触感的闸门：只有真正发生过滚动才允许边界反馈。 */
  private marketTouched: boolean = false;

  aboutToAppear(): void {
    this.hasImmersive = AppStorage.get<boolean>('hasImmersive') ?? false;
    this.statusBarVp = AppStorage.get<number>('statusBarVp') ?? 0;
    this.loadTab();
    if (!this.isPreset()) {
      this.loadKind();
    }
    AppStorage.setOrCreate<boolean>('marketPanelOpen', false);
    this.scheduleTour();
  }

  /** 教程排期：市场在前台且本页还有步骤时，500ms 后出现（> 页签切换动画）。 */
  private scheduleTour(): void {
    if (this.tourOn || this.tourTimer >= 0 || !this.active) return;
    if (!tourFlow.active || !hasStepsForPage('market') || tourFlow.isPageDone('market')) return;
    this.tourTimer = setTimeout(() => {
      this.tourTimer = -1;
      this.showTour();
    }, 500);
  }

  private async showTour(): Promise<void> {
    if (this.tourOn || !this.active) return;
    if (!tourFlow.active || tourFlow.isPageDone('market')) return;
    let widthVp = 360;
    let heightVp = 780;
    try {
      const win = await window.getLastWindow(getContext(this));
      const rect = win.getWindowProperties().windowRect;
      widthVp = px2vp(rect.width);
      heightVp = px2vp(rect.height);
    } catch (error) {
      try {
        const info = display.getDefaultDisplaySync();
        widthVp = px2vp(info.width);
        heightVp = px2vp(info.height);
      } catch (inner) {
        // 保底 360×780。
      }
    }
    if (!this.active) return;
    const switched = this.kind === 3;
    if (switched) {
      this.switchKind(0);
    }
    if (tourFlow.current >= firstStepOfPage('market')) tourFlow.markDone('editor');
    this.tourW = widthVp;
    this.tourH = heightVp;
    if (switched) {
      setTimeout(() => {
        if (!this.active) return;
        this.tourOn = true;
        console.info(`[TOUR] market show ${widthVp}x${heightVp} step=${tourFlow.indexFor('market') + 1}`);
      }, 180);
      return;
    }
    this.tourOn = true;
    console.info(`[TOUR] market show ${widthVp}x${heightVp} step=${tourFlow.indexFor('market') + 1}`);
  }

  private pauseTour(): void {
    console.info(`[TOUR] market pause tourOn=${this.tourOn} active=${this.active}`);
    if (this.tourTimer >= 0) {
      clearTimeout(this.tourTimer);
      this.tourTimer = -1;
    }
    if (this.tourOn) this.tourOn = false;
  }

  @Monitor('active')
  onTourActiveChanged(): void {
    console.info(`[TOUR] market active=${this.active} tourOn=${this.tourOn}`);
    if (this.active) {
      this.scheduleTour();
    } else {
      this.pauseTour();
    }
  }

  aboutToDisappear(): void {
    console.info('[TOUR] market aboutToDisappear');
    this.pauseTour();
    this.presetStore.cancelPreviews();
    this.kindMenu = false;
    if (this.hintTimer >= 0) {
      clearTimeout(this.hintTimer);
      this.hintTimer = -1;
    }
  }

  /** 详情/配置面板/下拉开关同步给 MainPage：返回键据此决定「关面板」还是「退 App」。 */
  @Monitor('detailId', 'configMode', 'kindMenu', 'presetDetailKey', 'renameId', 'menuCardKey')
  onOverlayChanged(): void {
    AppStorage.setOrCreate<boolean>('marketPanelOpen',
      this.detailId.length > 0 || this.configMode || this.kindMenu ||
      this.presetDetailKey.length > 0 || this.renameId.length > 0);
  }

  /** MainPage 按了返回键：先关覆盖层（详情 → 配置面板）。 */
  @Monitor('closeTick')
  onCloseTick(): void {
    this.closeOverlays();
  }

  /** 关掉覆盖层：下拉/重命名/配方详情/材料详情/配置面板。返回「是否有东西被关掉」。 */
  private closeOverlays(): boolean {
    if (this.kindMenu) {
      this.kindMenu = false;
      return true;
    }
    if (this.renameId.length > 0) {
      this.renameId = '';
      return true;
    }
    if (this.presetDetailKey.length > 0) {
      this.presetDetailKey = '';
      return true;
    }
    if (this.detailId.length > 0) {
      this.detailId = '';
      return true;
    }
    if (this.configMode) {
      this.configMode = false;
      this.draggingId = '';
      return true;
    }
    return false;
  }

  /** 拒绝提示：胶囊条上方浮一条，1.8 s 自动消失。 */
  private showHint(msg: string): void {
    this.hint = msg;
    if (this.hintTimer >= 0) clearTimeout(this.hintTimer);
    this.hintTimer = setTimeout(() => {
      this.hintTimer = -1;
      this.hint = '';
    }, HINT_MS);
  }

  // -------------------------------------------------------------------------
  // 状态与类别切换
  // -------------------------------------------------------------------------

  private isPreset(): boolean {
    return this.kind === 3;
  }

  private currentKind(): MarketKind {
    if (this.kind === 1) return 'paper';
    if (this.kind === 2) return 'frame';
    return 'film';
  }

  private unit(): string {
    if (this.kind === 1) return '种';
    if (this.kind === 2) return '个';
    if (this.kind === 3) return '条';
    return '支';
  }

  private loadKind(): void {
    const kind = this.currentKind();
    const cachedFull = this.fullCache.get(kind);
    const cachedVisible = this.visibleCache.get(kind);
    if (cachedFull !== undefined && cachedVisible !== undefined) {
      this.orderFull = cachedFull;
      this.visible = cachedVisible;
      return;
    }
    const ctx = getContext(this) as common.UIAbilityContext;
    const order = loadOrder(ctx, kind);
    const hidden = loadHidden(ctx, kind);
    this.orderFull = order;
    const shown: string[] = [];
    for (let i = 0; i < order.length; i++) {
      if (hidden.indexOf(order[i]) < 0) shown.push(order[i]);
    }
    this.visible = shown;
  }

  private remember(): void {
    if (this.isPreset()) return;
    this.fullCache.set(this.currentKind(), this.orderFull);
    this.visibleCache.set(this.currentKind(), this.visible);
  }

  private switchKind(index: number): void {
    if (index === this.kind) return;
    this.remember();
    this.kind = index;
    this.filterGroup = '';
    this.filterBrand = '';
    this.presetGenre = '';
    this.detailId = '';
    this.presetDetailKey = '';
    if (index === 3) {
      this.configMode = false;
      this.draggingId = '';
    } else {
      this.loadKind();
    }
  }

  /** 下拉里选中一项：切类别 + 记到 preferences + 列表回顶 + 收起菜单。 */
  private selectKind(index: number): void {
    this.kindMenu = false;
    this.configMode = false;
    this.draggingId = '';
    if (index === this.kind) return;
    this.switchKind(index);
    this.saveTab();
    this.marketScroller.scrollEdge(Edge.Top);
  }

  // -------------------------------------------------------------------------
  // 配方转存与套用（保留与 round2Fixes 的契约）
  // -------------------------------------------------------------------------

  /** 官方 → 我的（正文深拷贝 + 名字去重），返回新配方 id。 */
  private async copyToMine(card: PresetCard, quiet: boolean): Promise<string> {
    const context = getContext(this) as common.UIAbilityContext;
    try {
      const thumb = this.presetStore.presetStageOf(card.key) === 'cache'
        ? this.presetStore.presetThumbOf(card.key) : '';
      const meta = await copyOfficialToMine(context, card, thumb);
      this.presetStore.loadPresets(context);
      if (!quiet) this.showHint(`已加入我的配方「${meta.name}」`);
      return meta.id;
    } catch (error) {
      const msg = error instanceof Error ? error.message : String(error);
      this.showHint(`加入失败：${msg}`);
      return '';
    }
  }

  private async applyPreset(card: PresetCard): Promise<void> {
    // v0.54.0 审计 H3：「我的配方」不再复制一份（原来每点一次就多一条同名配方）。
    const id = card.official ? await this.copyToMine(card, true) : card.key;
    if (id.length === 0) return;
    AppStorage.setOrCreate<string>('pendingPresetApply', id);
    // H2：编辑器 onPageShow 会消费这个键；直接返回编辑器，用户马上看到套用结果。
    this.showHint(card.official ? '已加入我的配方 · 返回编辑器后套用' : '返回编辑器后套用');
  }

  private hasProject(): boolean {
    const project = AppStorage.get<string>('editorProjectId') ?? '';
    return project.length > 0;
  }

  // -------------------------------------------------------------------------
  // 材料显隐与排序持久化
  // -------------------------------------------------------------------------

  private isVisible(id: string): boolean {
    return this.visible.indexOf(id) >= 0;
  }

  private persist(): void {
    saveOrder(getContext(this) as common.UIAbilityContext, this.currentKind(), this.visible, this.orderFull);
  }

  private toggleVisible(id: string): void {
    const row = buildMarketRow(this.kind, id, this.isVisible(id));
    if (row !== null && !row.available) {
      this.showHint('未开放材料，v1.1 起可用');
      return;
    }
    const on = !this.isVisible(id);
    const next: string[] = [];
    for (let i = 0; i < this.orderFull.length; i++) {
      const cid = this.orderFull[i];
      const keep = cid === id ? on : this.isVisible(cid);
      if (keep) next.push(cid);
    }
    if (next.length === 0) {
      this.showHint('至少保留 1 项');
      return;
    }
    this.visible = next;
    this.remember();
    this.persist();
    hapticSelect();
  }

  private setDetailVisible(id: string, on: boolean): void {
    if (this.isVisible(id) === on) return;
    this.toggleVisible(id);
  }

  private selectAll(): void {
    const usable = availableIds(this.currentKind());
    const next: string[] = [];
    for (let i = 0; i < this.orderFull.length; i++) {
      if (usable.indexOf(this.orderFull[i]) < 0) continue;
      next.push(this.orderFull[i]);
    }
    if (next.length === 0) {
      this.showHint('没有可用材料');
      return;
    }
    this.visible = next;
    this.remember();
    this.persist();
    hapticSelect();
  }

  private restoreDefault(): void {
    const ids = canonicalIds(this.currentKind());
    const usable = availableIds(this.currentKind());
    const shown: string[] = [];
    for (let i = 0; i < ids.length; i++) {
      if (usable.indexOf(ids[i]) >= 0) shown.push(ids[i]);
    }
    this.orderFull = ids;
    this.visible = shown;
    this.remember();
    this.persist();
    hapticSelect();
  }

  private moveBy(step: number): boolean {
    const result = moveVisibleInOrder(this.orderFull, this.visible, this.draggingId, step);
    if (result === null) return false;
    this.visible = result.visible;
    this.orderFull = result.orderFull;
    this.remember();
    return true;
  }

  private dragEnd(): void {
    this.draggingId = '';
    this.persist();
    hapticSelect();
  }

  // -------------------------------------------------------------------------
  // 数据投影与筛选
  // -------------------------------------------------------------------------

  private rows(): MarketRow[] {
    return projectMarketRows(this.kind, this.orderFull, this.visible);
  }

  private filteredRows(): MarketRow[] {
    return filterMarketRows(this.rows(), this.filterGroup, this.filterBrand);
  }

  private groupOptions(): string[] {
    return extractGroupOptions(this.rows());
  }

  private brandOptions(): string[] {
    return extractBrandOptions(this.rows());
  }

  private clearFilter(): void {
    if (this.filterGroup.length === 0 && this.filterBrand.length === 0
      && this.presetGenre.length === 0) return;
    this.filterGroup = '';
    this.filterBrand = '';
    this.presetGenre = '';
    hapticTick();
  }

  private selectGroup(group: string): void {
    const same = this.filterGroup === group && this.filterBrand.length === 0;
    this.filterBrand = '';
    this.filterGroup = same ? '' : group;
    hapticTick();
  }

  private selectGenre(genre: string): void {
    this.presetGenre = this.presetGenre === genre ? '' : genre;
    hapticTick();
  }

  private selectBrand(brand: string): void {
    const same = this.filterBrand === brand;
    this.filterGroup = '';
    this.filterBrand = same ? '' : brand;
    hapticTick();
  }

  private chipOn(kind: string, label: string): boolean {
    if (kind === 'all') {
      return this.filterGroup.length === 0 && this.filterBrand.length === 0
        && this.presetGenre.length === 0;
    }
    if (kind === 'g') return this.filterGroup === label;
    if (kind === 'c') return this.presetGenre === label;
    return this.filterBrand === label;
  }

  private sections(): MarketSection[] {
    return groupMarketSections(this.filteredRows());
  }

  private kindHint(): string {
    if (this.kind === 1) return '相纸按工艺分组 · 勾选框 = 是否出现在编辑器';
    if (this.kind === 2) return '边框缩略图按真实片门比例 · 勾选框 = 是否出现在编辑器';
    if (this.kind === 3) return '官方配方只读 · 我的配方长按可重命名/导出/删除';
    return '按分组列出全部胶片 · 勾选框 = 是否出现在编辑器';
  }

  private kindLabel(): string {
    if (this.kind === 1) return '相纸';
    if (this.kind === 2) return '边框';
    if (this.kind === 3) return '配方';
    return '胶片';
  }

  private loadTab(): void {
    try {
      const prefs = preferences.getPreferencesSync(getContext(this), { name: TAB_STORE });
      const raw = prefs.getSync(TAB_KEY, 0) as number;
      if (raw >= 0 && raw <= 3) this.kind = raw;
    } catch (error) {
      this.kind = 0;
    }
  }

  private saveTab(): void {
    try {
      const prefs = preferences.getPreferencesSync(getContext(this), { name: TAB_STORE });
      prefs.putSync(TAB_KEY, this.kind);
      prefs.flush();
    } catch (error) {
      // 存不下不影响本次会话
    }
  }

  // -------------------------------------------------------------------------
  // 组件（顶栏下拉 / 材料列表）
  // -------------------------------------------------------------------------

  @Builder
  kindMenuItem(k: number, icon: Resource, label: string) {
    Row({ space: SPACE.m }) {
      SymbolGlyph(icon)
        .fontSize(20)
        .fontColor([this.kind === k ? DARK.accentInk : DARK.textSecondary])
      Text(label)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.bodySize)
        .fontColor(this.kind === k ? DARK.accentInk : DARK.textPrimary)
        .layoutWeight(1)
      if (this.kind === k) {
        SymbolGlyph($r('sys.symbol.checkmark'))
          .fontSize(16)
          .fontColor([DARK.accentInk])
      }
    }
    .width('100%')
    .height(KIND_ROW_H)
    .padding({ left: SPACE.m, right: SPACE.m })
    .borderRadius(RADIUS.control)
    .backgroundColor(this.kind === k ? DARK.accentGhost : Color.Transparent)
    .onClick(() => {
      this.selectKind(k);
    })
    .accessibilityText(label)
  }

  @Builder
  kindMenuLayer() {
    Stack({ alignContent: Alignment.TopEnd }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(Color.Transparent)
        .onClick(() => {
          this.kindMenu = false;
        })

      Column({ space: 2 }) {
        this.kindMenuItem(0, $r('sys.symbol.movie'), '胶片')
        this.kindMenuItem(1, $r('sys.symbol.camera_filters'), '相纸')
        this.kindMenuItem(2, $r('sys.symbol.square_dashed'), '边框')
        this.kindMenuItem(3, $r('sys.symbol.paintpalette'), '配方')
      }
      .width(KIND_MENU_W)
      .padding({ top: SPACE.xs, bottom: SPACE.xs })
      .margin({ top: glassBarInset() - 4, right: SPACE.pageH })
      .backgroundColor(glassFillColor('overlay', this.hasImmersive))
      .backgroundBlurStyle(glassBlur('overlay', this.hasImmersive))
      .borderRadius(RADIUS.card)
      .border({ width: 1, color: DARK.lineSubtle })
      .shadow({ radius: 18, color: 'rgba(0,0,0,0.45)', offsetY: 6 })
      .transition(TransitionEffect.OPACITY.animation({ duration: 250 }))
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  hintLine() {
    Text(this.configMode ? '拖动手柄调整顺序 · 勾选框决定是否出现在编辑器' : this.kindHint())
      .fontFamily(FONT_FAMILY)
      .fontSize(TYPE.microSize)
      .fontColor(DARK.textTertiary)
      .width('100%')
      .padding({ left: SPACE.pageH, right: SPACE.pageH })
  }

  @Builder
  headBlock() {
    Column() {
      Row()
        .width('100%')
        .height(glassBarInset())
      Row() {
        this.hintLine()
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .padding({ top: SPACE.xs, bottom: SPACE.s })
      if (!this.configMode) {
        Column() {
          this.categoryStrip()
        }
        .width('100%')
        .padding({ left: SPACE.pageH, right: SPACE.pageH, bottom: SPACE.s })
      }
    }
    .width('100%')
  }

  private titleMenu(): HdsNavigationMenuContentOptions {
    if (this.configMode) {
      const done: HdsNavigationMenuItemOptions = {
        content: {
          label: '完成',
          type: TextStyleMode.NORMAL,
          action: (): void => {
            this.configMode = false;
            this.draggingId = '';
          }
        }
      };
      return { value: [done] };
    }
    const pick: HdsNavigationMenuItemOptions = {
      content: {
        label: `${this.kindLabel()} ▾`,
        type: TextStyleMode.NORMAL,
        action: (): void => {
          this.kindMenu = !this.kindMenu;
        }
      }
    };
    const config: HdsNavigationMenuItemOptions = {
      content: {
        icon: new SymbolGlyphModifier($r('sys.symbol.slider_horizontal_2')).fontColor([DARK.textPrimary]),
        action: (): void => {
          this.kindMenu = false;
          this.configMode = true;
          this.draggingId = '';
        }
      }
    };
    if (this.isPreset()) return { value: [pick] };
    const menu: HdsNavigationMenuContentOptions = { value: [pick, config] };
    return menu;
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
  categoryStrip() {
    Scroll() {
      Row({ space: PILL.gap }) {
        this.filterChip('全部', 'all', () => {
          this.clearFilter();
        })
        ForEach(this.groupOptions(), (group: string) => {
          this.filterChip(group, 'g', () => {
            this.selectGroup(group);
          })
        }, (group: string) => `g:${group}`)
        if (this.brandOptions().length > 0) {
          Column()
            .width(1)
            .height(14)
            .backgroundColor(DARK.lineStrong)
            .margin({ left: SPACE.xs, right: SPACE.xs })
          ForEach(this.brandOptions(), (brand: string) => {
            this.filterChip(brand, 'b', () => {
              this.selectBrand(brand);
            })
          }, (brand: string) => `b:${brand}`)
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
  marketRow(row: MarketRow) {
    Row() {
      Row() {
        Image($rawfile(marketCoverPath(this.kind, row.id)))
          .width(THUMB_SIZE)
          .height(THUMB_SIZE)
          .objectFit(ImageFit.Cover)
          .borderRadius(RADIUS.control)
          .border({ width: 1, color: DARK.lineSubtle })
          .flexShrink(0)

        Column({ space: 2 }) {
          Text(row.brand.length > 0 ? `${row.brand} ${row.name}` : row.name)
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.bodySize)
            .fontColor(DARK.textPrimary)
            .fontWeight(FontWeight.Medium)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
          Text(row.meta)
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.microSize)
            .fontColor(DARK.textSecondary)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
          Text(row.desc)
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.captionSize)
            .fontColor(DARK.textTertiary)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .padding({ left: SPACE.m, right: SPACE.s })
      }
      .layoutWeight(1)
      .alignItems(VerticalAlign.Center)
      .onClick(() => {
        this.detailId = row.id;
      })

      if (!row.available) {
        Text('未开放')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
          .padding({ left: SPACE.xs, right: SPACE.xs, top: 1, bottom: 1 })
          .borderRadius(2)
          .border({ width: 1, color: DARK.lineSubtle })
          .margin({ right: SPACE.xs })
      }

      Row() {
        MarketCheckBox({ on: row.on, available: row.available })
      }
      .width(METRICS.touchMin)
      .height(METRICS.touchMin)
      .justifyContent(FlexAlign.End)
      .onClick(() => {
        this.toggleVisible(row.id);
      })
    }
    .width('100%')
    .constraintSize({ minHeight: 96 })
    .padding({ top: SPACE.l, bottom: SPACE.l, left: SPACE.pageH, right: SPACE.pageH })
    .opacity(row.available ? 1 : 0.45)
    .border({ width: { bottom: 1 }, color: { bottom: DARK.lineSubtle } })
  }

  @Builder
  marketList() {
    List({ space: 0, scroller: this.marketScroller }) {
      ListItem() {
        this.headBlock()
      }
      ForEach(this.sections(), (sec: MarketSection) => {
        ListItem() {
          MarketSectionHeader({
            title: sec.title,
            count: sec.rows.length,
            unit: this.unit(),
            hasImmersive: this.hasImmersive
          })
        }
        ForEach(sec.rows, (row: MarketRow) => {
          ListItem() {
            this.marketRow(row)
          }
        }, (row: MarketRow) => `${row.id}_${row.on ? 1 : 0}`)
      }, (sec: MarketSection) => `${sec.title}_${sec.rows.length}`)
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
    Stack() {
      HdsNavigation() {
        if (this.configMode) {
          MarketConfigList({
            kind: this.kind,
            rows: this.rows(),
            orderFull: this.orderFull,
            visibleCount: this.visible.length,
            draggingId: this.draggingId,
            hasImmersive: this.hasImmersive,
            scroller: this.configScroller,
            onDraggingIdChange: (id: string) => {
              this.draggingId = id;
            },
            onMoveBy: (step: number): boolean => this.moveBy(step),
            onDragCommit: () => {
              this.dragEnd();
            },
            onToggleVisible: (id: string) => {
              this.toggleVisible(id);
            },
            onSelectAll: () => {
              this.selectAll();
            },
            onRestoreDefault: () => {
              this.restoreDefault();
            }
          })
        } else if (this.isPreset()) {
          MarketPresetView({
            store: this.presetStore,
            scroller: this.marketScroller,
            hasImmersive: this.hasImmersive,
            filterGroup: this.filterGroup,
            presetGenre: this.presetGenre,
            onClearFilter: () => {
              this.clearFilter();
            },
            onSelectGroup: (group: string) => {
              this.selectGroup(group);
            },
            onSelectGenre: (genre: string) => {
              this.selectGenre(genre);
            },
            onOpenDetail: (key: string) => {
              this.presetDetailKey = key;
            },
            onOpenMenu: (key: string) => {
              this.menuCardKey = key;
            },
            onShowHint: (msg: string) => {
              this.showHint(msg);
            }
          })
        } else {
          this.marketList()
        }
      }
      .mode(NavigationMode.Stack)
      .titleMode(HdsNavigationTitleMode.MINI)
      .hideBackButton(true)
      .titleBar(glassTitleBar('市场', this.configMode ? '排序与显隐'
        : (this.isPreset() ? '官方配方与我的配方' : '材料介绍与卡片配置'), this.hasImmersive,
        this.titleMenu()))
      .bindToScrollable(this.configMode ? [this.configScroller] : [this.marketScroller])
      .ignoreLayoutSafeArea(GLASS_SAFE_AREA_TYPES, GLASS_SAFE_AREA_EDGES)
      .backgroundColor(Color.Transparent)
      .width('100%')
      .height('100%')

      EdgeFadeBottom()

      if (this.kindMenu) {
        this.kindMenuLayer()
      }

      MarketDetailOverlay({
        kind: this.kind,
        detailId: this.detailId,
        visible: this.detailId.length > 0 && this.isVisible(this.detailId),
        hasImmersive: this.hasImmersive,
        statusBarVp: this.statusBarVp,
        onToggleVisible: (id: string, on: boolean) => {
          this.setDetailVisible(id, on);
        },
        onClose: () => {
          this.detailId = '';
        }
      })

      MarketPresetOverlays({
        store: this.presetStore,
        presetDetailKey: this.presetDetailKey,
        menuCardKey: this.menuCardKey,
        renameId: this.renameId,
        hasImmersive: this.hasImmersive,
        statusBarVp: this.statusBarVp,
        onCloseDetail: () => {
          this.presetDetailKey = '';
        },
        onCloseMenu: () => {
          this.menuCardKey = '';
        },
        onOpenRename: (id: string) => {
          this.renameId = id;
        },
        onCloseRename: () => {
          this.renameId = '';
        },
        onApplyPreset: (card: PresetCard) => {
          this.applyPreset(card);
        },
        onCopyToMine: (card: PresetCard, quiet: boolean) => {
          this.copyToMine(card, quiet);
        },
        onShowHint: (msg: string) => {
          this.showHint(msg);
        }
      })

      if (this.hint.length > 0) {
        Column() {
          Text(this.hint)
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.captionSize)
            .fontColor(DARK.textPrimary)
            .padding({ left: SPACE.m, right: SPACE.m, top: SPACE.s, bottom: SPACE.s })
            .borderRadius(RADIUS.pill)
            .backgroundColor(glassFillColor('overlay', this.hasImmersive))
            .backgroundBlurStyle(glassBlur('overlay', this.hasImmersive))
            .border({ width: 1, color: DARK.lineSubtle })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.End)
        .alignItems(HorizontalAlign.Center)
        .padding({ bottom: TAB_BAR_RESERVE })
        .hitTestBehavior(HitTestMode.None)
        .transition(TransitionEffect.OPACITY.animation({ duration: 250 }))
      }

      if (this.tourOn && this.active) {
        TourOverlay({
          screen: new TourScreen(this.tourW, this.tourH, this.statusBarVp, safeBottomInset()),
          startIndex: tourFlow.indexFor('market'),
          page: 'market',
          configRect: marketConfigRect(new TourScreen(this.tourW, this.tourH, this.statusBarVp, safeBottomInset())),
          onStepChange: (index: number) => {
            console.info(`[TOUR] market step ${index + 1}`);
          },
          onLeavePage: () => {
            this.tourOn = false;
          },
          onFinish: (_completed: boolean) => {
            setTourSeen(prefsTourStore(getContext(this) as common.UIAbilityContext), true);
            tourFlow.stop();
            this.tourOn = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .padding({ top: cutoutShift() })
    .backgroundColor(DARK.bgBase)
  }
}
