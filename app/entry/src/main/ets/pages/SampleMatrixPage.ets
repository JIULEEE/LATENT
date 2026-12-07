/**
 * 做什么：样张矩阵页。同一张测试图 × 每支可见胶片 / 每种相纸 / 每种滤镜 / 每个边框，
 *         320 px 串行出图，排成带标签的网格，一屏看出差异、也照实暴露渲染失败的格子。
 * 依赖谁：services/sampleMatrixService（清单 + 渲染）、services/marketConfig（可见胶片）、
 *         theme/tokens、@kit.ArkUI。
 * 被谁用：S6Settings →「设置 › 诊断 › 样张矩阵」。
 *
 * 页面行为（2026-11-05 用户：「样张矩阵里面数量不对」）：
 * - 四个页签：胶片 / 相纸 / 边框 / 滤镜，各自显示全量计数；
 * - 顶部汇总行固定为「胶片 N · 相纸 N · 边框 N · 失败 N」，与市场卡片/文档对得上；
 * - 进度行「已渲 12/53 · 胶片 12/27」与顶部失败清单都实时刷新，失败不静默跳过；
 * - 每格渲完立刻刷新（串行队列，一次只开一个会话），渲完不自动退出。
 */
import { common } from '@kit.AbilityKit';
import {
  CellState, MatrixCell, MatrixGroup, SampleMatrixService, buildFilterCells, buildFilmCells,
  buildFrameCells, buildPaperCells, replaceCell, tallyOf
} from '../services/sampleMatrixService';
import { visibleIds, warmUp } from '../services/marketConfig';
import {
  HdsNavigation,
  HdsNavigationMenuContentOptions,
  HdsNavigationMenuItemOptions,
  HdsNavigationTitleMode,
  TextStyleMode
} from '@kit.UIDesignKit';
import { cutoutShift, glassBarInset, GLASS_SAFE_AREA_EDGES, GLASS_SAFE_AREA_TYPES, glassTitleBar } from '../components/GlassTopBar';
import { EdgeFadeBottom } from '../components/EdgeFade';
import { DARK, FONT_FAMILY, METRICS, RADIUS, SPACE, TYPE } from '../theme/tokens';
import { pageCurve } from '../components/motion';
import { APP_KEY } from '../model/appKeys';

/**
 * 样张单元的目标宽度（vp）：360vp 屏 2 列时 (360-32-8)/2 = 160vp，与改前一致。
 * 列数按「单元宽 ≥ 该值」的最大列数算，展开屏加列而不放大单元，图片比例不变。
 */
const MATRIX_CELL_MIN_W = 160;

@Entry
@ComponentV2
struct SampleMatrixPage {
  @Local group: MatrixGroup = 'film';
  @Local filmCells: MatrixCell[] = [];
  @Local paperCells: MatrixCell[] = [];
  @Local frameCells: MatrixCell[] = [];
  @Local filterCells: MatrixCell[] = [];
  /** 顶部汇总行：胶片 N · 相纸 N · 边框 N · 失败 N（三数之和与市场/文档对得上）。 */
  @Local summaryText: string = '';
  /** 进度行：「已渲 12/53 · 胶片 12/27 · 320 px · 渲染中…」。 */
  @Local progressText: string = '';
  @Local statusWarn: boolean = false;
  @Local busy: boolean = false;
  /** 液态玻璃可用与否：与设置页同源。 */
  @Local hasImmersive: boolean = false;
  /** 网格列数：按可用宽度自适应（见 calcColumns），展开屏靠加列而不是放大单元。 */
  @Local columns: number = 2;

  private service: SampleMatrixService = new SampleMatrixService();
  private cancelled: boolean = false;

  aboutToAppear(): void {
    this.hasImmersive = (AppStorage.get<number>(APP_KEY.MATERIAL_TYPES) ?? -1) > 0;
    const context = getContext(this) as common.UIAbilityContext;
    // 可见胶片来自市场配置（顺序 + 隐藏）；冷启动时 preferences 还没热，warmUp 先灌一份。
    warmUp(context);
    this.rebuildCells();
    this.run();
  }

  /** 四组清单一次重建；用户删/隐了胶片后重跑也走这里。 */
  private rebuildCells(): void {
    this.filmCells = buildFilmCells(visibleIds('film'));
    this.paperCells = buildPaperCells();
    this.frameCells = buildFrameCells();
    this.filterCells = buildFilterCells();
    this.refreshStatus();
  }

  aboutToDisappear(): void {
    // 已开跑的格子会自己跑完并在 finally 里关会话；这里只阻止它再写 UI。
    this.cancelled = true;
    this.service.dispose();
  }

  /**
   * 列数 = 满足「单元宽 ≥ MATRIX_CELL_MIN_W」的最大列数（单元宽落在 [160, 168) vp）。
   * 360vp：内容宽 328 → floor((328+8)/168) = 2 列，单元 160vp（与改前完全一致）；
   * 720vp：内容宽 688 → floor((688+8)/168) = 4 列，单元 166vp（改前是 2 列 / 340vp）。
   */
  private calcColumns(width: number): number {
    const content = width - 2 * SPACE.pageH;
    if (!Number.isFinite(content) || content <= 0) return this.columns;
    return Math.max(2, Math.floor((content + SPACE.s) / (MATRIX_CELL_MIN_W + SPACE.s)));
  }

  private columnsTemplate(): string {
    let t = '1fr';
    for (let i = 1; i < this.columns; i++) {
      t += ' 1fr';
    }
    return t;
  }

  private currentCells(): MatrixCell[] {
    if (this.group === 'paper') return this.paperCells;
    if (this.group === 'frame') return this.frameCells;
    if (this.group === 'filter') return this.filterCells;
    return this.filmCells;
  }

  /**
   * 汇总行 + 进度行。汇总行只报四个数（胶片 / 相纸 / 边框 / 失败），
   * 与 `设计文档` 和市场卡片一一对应；滤镜数是额外项，
   * 放在进度行里，不挤占用户要的那四个数。
   */
  private refreshStatus(): void {
    const film = tallyOf(this.filmCells);
    const paper = tallyOf(this.paperCells);
    const frame = tallyOf(this.frameCells);
    const filter = tallyOf(this.filterCells);
    const failed = film.failed + paper.failed + frame.failed + filter.failed;
    const done = film.done + paper.done + frame.done + filter.done;
    const total = film.total + paper.total + frame.total + filter.total;
    this.summaryText = `胶片 ${film.total} · 相纸 ${paper.total} · 边框 ${frame.total} · 失败 ${failed}`;
    this.statusWarn = failed > 0;
    // 当前组进度：用户点开哪一页就看哪一页的 x/y；总进度给四个页签合计。
    const current = this.group === 'paper' ? paper :
      (this.group === 'frame' ? frame : (this.group === 'filter' ? filter : film));
    const groupLabel = this.group === 'paper' ? '相纸' :
      (this.group === 'frame' ? '边框' : (this.group === 'filter' ? '滤镜' : '胶片'));
    const suffix = this.busy ? ' · 渲染中…' : ' · 完成';
    // 主计数用当前页签（用户要的「已渲 12/27」），四页签合计只作参考。
    this.progressText = `已渲 ${current.done + current.failed}/${current.total}` +
      ` · 合计 ${done + failed}/${total} · ${groupLabel} · 320 px${suffix}`;
  }

  /** 失败清单：四个页签里所有 fail 格（页面顶部逐行列出，不靠用户翻页签找红字）。 */
  private failedCells(): MatrixCell[] {
    const out: MatrixCell[] = [];
    const groups: MatrixCell[][] = [this.filmCells, this.paperCells, this.frameCells, this.filterCells];
    for (const cells of groups) {
      for (const cell of cells) {
        if (cell.state === 'fail') out.push(cell);
      }
    }
    return out;
  }

  private patch(group: MatrixGroup, key: string, state: CellState, path: string,
    elapsedMs: number, error: string): void {
    if (group === 'film') {
      this.filmCells = replaceCell(this.filmCells, key, state, path, elapsedMs, error);
    } else if (group === 'paper') {
      this.paperCells = replaceCell(this.paperCells, key, state, path, elapsedMs, error);
    } else if (group === 'frame') {
      this.frameCells = replaceCell(this.frameCells, key, state, path, elapsedMs, error);
    } else {
      this.filterCells = replaceCell(this.filterCells, key, state, path, elapsedMs, error);
    }
    this.refreshStatus();
  }

  /**
   * 串行跑完四组。顺序是 胶片 → 相纸 → 边框 → 滤镜（胶片是最想看的一页，最先出）。
   * 每组开跑前把页签切过去，进度在屏幕上可见；用户手动切页签也不会打断渲染。
   */
  private async run(): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    this.cancelled = false;
    this.progressText = '准备引擎与测试图…';
    this.statusWarn = false;
    const context = getContext(this) as common.UIAbilityContext;
    const prepared = await this.service.prepare(context);
    if (this.cancelled) {
      this.busy = false;
      return;
    }
    if (!prepared.ok) {
      this.busy = false;
      this.progressText = `准备失败: ${prepared.error}`;
      this.statusWarn = true;
      return;
    }
    await this.runGroup('film', this.filmCells);
    await this.runGroup('paper', this.paperCells);
    await this.runGroup('frame', this.frameCells);
    await this.runGroup('filter', this.filterCells);
    if (this.cancelled) {
      this.busy = false;
      return;
    }
    this.busy = false;
    this.refreshStatus();
  }

  /** 一组内逐格串行：标 running → await 渲染 → 立刻写回 done/fail。 */
  private async runGroup(group: MatrixGroup, cells: MatrixCell[]): Promise<void> {
    for (const cell of cells) {
      if (this.cancelled) return;
      // 「无」格没有胶片成像，直接保持 buildFilmCells 写的「不适用」。
      if (cell.filmId === 'none') continue;
      this.group = group;
      this.patch(group, cell.key, 'running', '', 0, '');
      const result = await this.service.render({
        key: cell.key,
        filmId: cell.filmId,
        paperId: cell.paperId,
        filterId: cell.filterId,
        frameId: cell.frameId
      });
      if (this.cancelled) return;
      if (result.ok) {
        this.patch(group, cell.key, 'done', result.path, result.elapsedMs, '');
      } else {
        // 失败照实显示：`失败: <stage>: <error 原文>`，不翻译、不替换成封面。
        this.patch(group, cell.key, 'fail', '', result.elapsedMs,
          `${result.stage}: ${result.error}`);
      }
    }
  }

  private rerun(): void {
    if (this.busy) return;
    this.service.dispose();
    this.service = new SampleMatrixService();
    this.cancelled = false;
    this.rebuildCells();
    this.run();
  }

  @Builder
  tab(label: string, count: number, value: MatrixGroup) {
    Text(`${label} ${count}`)
      .fontFamily(FONT_FAMILY)
      .fontSize(TYPE.captionSize)
      .fontColor(this.group === value ? DARK.onAccent : DARK.textSecondary)
      .backgroundColor(this.group === value ? DARK.accent : DARK.bgRaised)
      .borderRadius(RADIUS.pill)
      .height(30)
      .padding({ left: SPACE.m, right: SPACE.m })
      .textAlign(TextAlign.Center)
      .responseRegion({ x: 0, y: -7, width: '100%', height: 44 })
      .onClick(() => {
        this.group = value;
      })
  }

  @Builder
  cellCard(cell: MatrixCell) {
    Column({ space: 4 }) {
      Stack() {
        if (cell.thumb.length > 0) {
          Image(cell.thumb)
            .width('100%')
            .aspectRatio(1.5)
            .objectFit(ImageFit.Cover)
            .borderRadius(RADIUS.control)
        } else {
          Column() {
            Text(cell.state === 'running' ? '渲染中…' : (cell.state === 'fail' ? '无图' : (cell.path.length === 0 && cell.state === 'done' ? '不适用' : '等待')))
              .fontFamily(FONT_FAMILY)
              .fontSize(TYPE.microSize)
              .fontColor(cell.state === 'fail' ? DARK.warnText : DARK.textTertiary)
          }
          .width('100%')
          .aspectRatio(1.5)
          .justifyContent(FlexAlign.Center)
          .backgroundColor(DARK.bgRaised)
          .borderRadius(RADIUS.control)
          .border({ width: 1, color: DARK.lineSubtle })
        }
      }
      .width('100%')

      Text(cell.label)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.captionSize)
        .fontColor(DARK.textPrimary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .textAlign(TextAlign.Start)

      Text(cell.detail)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textTertiary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .textAlign(TextAlign.Start)

      if (cell.state === 'fail') {
        Text(`失败: ${cell.error}`)
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.warnText)
          .maxLines(4)
          .width('100%')
          .textAlign(TextAlign.Start)
      } else {
        Text(cell.state === 'done' ? `${cell.elapsedMs.toFixed(0)} ms` : '—')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
          .width('100%')
          .textAlign(TextAlign.Start)
      }
    }
    .width('100%')
    .padding(SPACE.s)
    .backgroundColor(DARK.bgSurface)
    .borderRadius(RADIUS.card)
  }

  /** 失败清单：标题 + 每行「页签 · 名称 — stage: error 原文」。无失败时整块不画。 */
  @Builder
  failList() {
    Column({ space: 4 }) {
      Text(`失败 ${this.failedCells().length} 项（未静默跳过）`)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.captionSize)
        .fontColor(DARK.warnText)
        .width('100%')
      ForEach(this.failedCells(), (cell: MatrixCell) => {
        Text(`${cell.group} · ${cell.label} — ${cell.error}`)
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.warnText)
          .maxLines(3)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }, (cell: MatrixCell) => `fail|${cell.key}|${cell.error}`)
    }
    .width('100%')
    .padding(SPACE.s)
    .margin({ left: SPACE.pageH, right: SPACE.pageH, bottom: SPACE.s })
    .backgroundColor(DARK.bgRaised)
    .borderRadius(RADIUS.card)
    .border({ width: 1, color: DARK.warnText })
  }

  // 页面级转场：纯淡入淡出（审核禁位移切换），时长/曲线只在 components/motion.ets 一处。
  pageTransition() {
    PageTransitionEnter({ duration: 320, curve: pageCurve() }).opacity(0);
    PageTransitionExit({ duration: 320, curve: pageCurve() }).opacity(0);
  }

  /** 右上角「重跑」：搬到玻璃条的 `content.menu`（标题栏上动作只能挂 menu）。 */
  private titleMenu(): HdsNavigationMenuContentOptions {
    const item: HdsNavigationMenuItemOptions = {
      content: {
        label: '重跑',
        type: TextStyleMode.NORMAL,
        action: (): void => {
          this.rerun();
        }
      }
    };
    const menu: HdsNavigationMenuContentOptions = { value: [item] };
    return menu;
  }

  build() {
    // ★ R10：外面这层 Stack 只为了摆底部滚动软边（components/EdgeFade.ets）。
    Stack() {
    HdsNavigation() {
      Column() {
      // 汇总行：胶片 N · 相纸 N · 边框 N · 失败 N（用户要求的四个数，与市场/文档对得上）。
      Text(this.summaryText)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.captionSize)
        .fontColor(this.statusWarn ? DARK.warnText : DARK.textPrimary)
        .width('100%')
        .padding({ left: SPACE.pageH, right: SPACE.pageH, top: SPACE.s })
      // 进度行：已渲 X/Y，当前页签再给一个 x/y；失败数 >0 时转告警色。
      Text(this.progressText)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(this.statusWarn ? DARK.warnText : DARK.textSecondary)
        .width('100%')
        .padding({ left: SPACE.pageH, right: SPACE.pageH })
        .margin({ top: 2, bottom: SPACE.s })

      Row({ space: SPACE.s }) {
        this.tab('胶片', this.filmCells.length, 'film')
        this.tab('相纸', this.paperCells.length, 'paper')
        this.tab('边框', this.frameCells.length, 'frame')
        this.tab('滤镜', this.filterCells.length, 'filter')
      }
      .width('100%')
      .padding({ left: SPACE.pageH, right: SPACE.pageH })
      .margin({ bottom: SPACE.s })

      if (this.failedCells().length > 0) {
        this.failList()
      }

      Grid() {
        ForEach(this.currentCells(), (cell: MatrixCell) => {
          GridItem() {
            this.cellCard(cell)
          }
        }, (cell: MatrixCell) => `${cell.key}|${cell.state}|${cell.elapsedMs}|${cell.error}`)
      }
      .columnsTemplate(this.columnsTemplate())
      .columnsGap(SPACE.s)
      .rowsGap(SPACE.s)
        .padding({ left: SPACE.pageH, right: SPACE.pageH, bottom: SPACE.xl })
        .layoutWeight(1)
        .scrollBar(BarState.Auto)
        // 审核第 2 条：矩阵滑到顶/底要有回弹反馈。
        .edgeEffect(EdgeEffect.Spring)
        // 折叠/展开、分屏改宽度时重算列数：单元尺寸恒定，高度就不会随屏宽翻倍。
        .onAreaChange((_old: Area, now: Area) => {
          const w = Number(now.width);
          if (Number.isFinite(w) && w > 0) {
            const n = this.calcColumns(w);
            if (n !== this.columns) this.columns = n;
          }
        })
      }
      .width('100%')
      .height('100%')
      .padding({ top: glassBarInset() })
    }
    // v0.30.0：与设置页同一套玻璃顶栏（原来这页是自绘的「← 样张矩阵 / 重跑」行）。
    .mode(NavigationMode.Stack)
    .titleMode(HdsNavigationTitleMode.MINI)
    .hideBackButton(false)
    .titleBar(glassTitleBar('样张矩阵', '胶片 / 相纸 / 滤镜逐格试渲染', this.hasImmersive, this.titleMenu()))
    .ignoreLayoutSafeArea(GLASS_SAFE_AREA_TYPES, GLASS_SAFE_AREA_EDGES)
    .backgroundColor(Color.Transparent)
    .width('100%')
    .height('100%')

      // 底部滚动软边（R10）：格子卡片在窗口底边不被硬切。
      EdgeFadeBottom()
    }
    .width('100%')
    .height('100%')
    // 挖孔兜底：整页下移「挖孔超出状态栏」那一段（软边一并下移）。
    .padding({ top: cutoutShift() })
    .backgroundColor(DARK.bgBase)
  }
}
