/**
 * 做什么：首页 S1 —— 项目库网格 + 导入 + 长按动作（设计 07 §2、PRD FR-23/FR-24）。
 * 依赖谁：services/projectStore、services/imageService、services/exportService、model/materials。
 * 被谁用：pages/MainPage 的第一个 Tab。
 *
 * 冷启动只读 recipe.json 元数据 + 缩略图路径，不预加载引擎（FR-23 验收 ⑥）。
 */
import { common } from '@kit.AbilityKit';
import { fileIo as fs, fileUri, picker } from '@kit.CoreFileKit';
import { curves, display, promptAction, router, SymbolGlyphModifier, window } from '@kit.ArkUI';
import {
  HdsNavigation,
  HdsNavigationMenuContentOptions,
  HdsNavigationMenuItemOptions,
  HdsNavigationTitleMode,
  TextStyleMode
} from '@kit.UIDesignKit';
import { systemShare } from '@kit.ShareKit';
import {
  discardStaged,
  disposePrepared,
  currentImportLimit,
  deviceRamMb,
  ImportSource,
  isStagedCopy,
  isSupportedImageUri,
  loadImportSource,
  logImport,
  pickImportUris,
  PreparedImage,
  prepareImage,
  prepareImageAsync,
  prepareImageAtSizeAsync,
  prepareImported,
  prepareTiff,
  probeDimensions,
  readSourceExif,
  saveImportSource,
  stageIncoming,
  stageTiff
} from '../services/imageService';
import { sourceExifHasData } from '../services/exifReader';
import type { SourceDimensions } from '../services/imageService';
import type { SourceExif } from '../services/exifReader';
import { extensionOf, isLibRawName, probeVerdict } from '../model/rawGuard';
import {
  clampToEngineSize,
  ENGINE_MAX_HEIGHT,
  ENGINE_MAX_PIXELS,
  ENGINE_MAX_WIDTH,
  importEmptyKind,
  importLimitLabel,
  importLimitPixels,
  multiImportBudget,
  overRamBudget,
  planImport,
  ramCapNote,
  ramThresholdMiB,
  retry75Size
} from '../model/imageBudget';
import { ensureResourcesAsync } from '../services/resourceService';
import type { ResourceDeployReport } from '../services/resourceService';
import { glassBorderColor } from '../theme/glass';
import { takePendingUris } from '../services/intentService';
import { stageBundledSample } from '../services/bundledSample';
import { beginTempWrite, endTempWrite } from '../services/storageService';
import {
  isProjectLimitError,
  ProjectMeta,
  projectStore,
  ProjectStore,
  Recipe
} from '../services/projectStore';
import { saveImageFileToGallery } from '../services/exportService';
import { BatchExporter, BatchFailure } from '../services/batchExport';
import { BatchPhase } from '../model/batchMath';
import { PresetBody, PresetMeta } from '../model/preset';
import { presetService } from '../services/presetService';
import { batchPhaseLabel, batchProgressText, batchSummary } from '../model/batchMath';
import { OfficialPreset, findOfficialPreset } from '../model/officialPresets';
import { officialPresets } from '../services/officialPresetService';
import { BatchSheet } from '../components/BatchSheet';
import { CompareSelectSheet, CompareItem } from '../components/CompareSelectSheet';
import { groupPhotos, PhotoGroup, PhotoTimeInput } from '../model/photoGroups';
import { hapticBoundary } from '../services/haptics';
import { prewarmEngine } from '../services/engineService';
import { NONE_FILM_ID, FilmStock, findFilm, openFilms } from '../model/materials';
import { MaterialDefaults, materialDefaultsFor } from '../model/editorDefaults';
import { DARK, FONT_FAMILY, FONT_TABULAR, RADIUS, SPACE, TYPE } from '../theme/tokens';
import { cutoutShift, glassBarInset, GLASS_SAFE_AREA_EDGES, GLASS_SAFE_AREA_TYPES, glassTitleBar, safeBottomInset, topInset } from '../components/GlassTopBar';
import { EdgeFadeBottom } from '../components/EdgeFade';
import { GlassBottomTail, GLASS_TAIL_HEIGHT } from '../components/GlassBottomTail';
import { RowDataSource } from '../model/rowDataSource';
import { homeImportRect, TourRect, TourScreen } from '../model/tourGeometry';
import { prefsTourStore, firstStepOfPage, hasStepsForPage, setTourSeen, TOUR_STEPS, tourFlow, tourSeen } from '../services/tour';
import { TourOverlay } from '../components/TourOverlay';
import { allSelected, toggleAllIds } from '../model/selection';

/**
 * 一次导入的解码结果。`tifPath` 非空表示源是 16bit TIFF：那份原文件要跟着项目
 * 落盘（`source.tif`），重新打开项目时靠它重建线性缓冲。
 *
 * `temps` = 这次导入在 cacheDir 里留下的中转文件（分享/文件选择器拷贝的 `incoming_*`、
 * 交给 native 解码的 `import_*.tif`）。落盘一完成就必须删——一张 RAW 中转就是上百 MB，
 * v0.34.1 之前它们**永不删除**，项目建几次就把沙箱撑满（M8）。
 */
interface Imported {
  prepared: PreparedImage;
  tifPath: string;
  temps: string[];
  /** 原图 uri（相册/文件系统），仅记录不复制。 */
  sourceUri: string;
  /** 原图 APP1 里的拍摄参数；没有 EXIF 时为 null。 */
  sourceExif: SourceExif | null;
}

/**
 * 导入预算门的结论（G4）。
 * - `maxPixels < 0` = 用户取消整批；`0` = 这张被拦下（超引擎上限）；
 * - `targetWidth/targetHeight > 0` = 用户选了「按 75% 导入」，解码时直接交给
 *   Image Kit 的 `desiredSize`，避免先解全尺寸再缩。
 */
interface BudgetGateResult {
  maxPixels: number;
  targetWidth: number;
  targetHeight: number;
}

/** ArkTS 要求对象字面量有显式接口：统一从这里构造预算门结论。 */
function budgetGateResult(maxPixels: number, targetWidth: number = 0,
  targetHeight: number = 0): BudgetGateResult {
  return { maxPixels: maxPixels, targetWidth: targetWidth, targetHeight: targetHeight };
}

/**
 * ★ v0.32.1：原来的 `TAB_BAR_RESERVE`（88）与 `FAB_LIFT`（56）已删。
 *
 * 导入钮与多选垃圾桶都搬进了玻璃条右上角（HDS `content.menu`），页面底部不再有悬浮圆钮，
 * 这两个数值没有消费方了。卡片多选 / 批量删除的逻辑原样保留（`homeSel` + `bulkConfirmSheet`）。
 */
/** 长按进动作面板的门槛（设计 07 §2：400 ms）。 */
const LONG_PRESS_MS = 400;
/**
 * 首页单卡的目标宽度（vp）：360vp 屏 4 列时正好 (360-32-24)/4 = 76vp，与改前一致。
 * 列数按「单卡宽 ≥ 该值」的最大列数算，于是折叠/展开时卡片尺寸不变、只是列数变多。
 */
const HOME_CARD_MIN_W = 76;
const TOAST_MS = 2200;
/** 一次最多导入几张：再多就没人愿意等，而且 9 张 24MP 解码会很吃内存。 */
const MAX_IMPORT = 9;
/**
 * 落盘前的尺寸底线（M6）。
 *
 * 为什么不是直接用 `probeVerdict` 的 `MIN_SIDE = 200`：那是给 RAW 预览判定的，
 * 拿来做「所有导入」的通用闸门会把用户 150×150 的小 JPEG 也判死（v0.34.1 之前能导）。
 * 这里只挡「根本不成图」：Image Kit 对坏文件/半截文件会「不报错」地给出 1×1 / 8×8，
 * 而 RAW/TIFF 的 8×8 假图已经在 `imageService` 里按 RAW 口径拦掉了。
 */
const MIN_IMPORT_SIDE = 16;
/** 外部入口（分享 / 打开方式）的待处理图片：EntryAbility 写入，首页消费。 */
const KEY_PENDING_IMAGE_URI = 'pendingImageUri';
const KEY_PENDING_IMAGE_SOURCE = 'pendingImageSource';

/**
 * 首页多选态的共享状态（v0.29.0，用户：「右上角看能不能做一个多选的按钮不能多选删除图片」）。
 *
 * 为什么不是页面上的 @Local：网格是 `LazyForEach`，子项不会因为父组件状态变化而重建，
 * 勾圈/着色会一直不出现；把选中态放进 @ObservedV2 + @Trace，卡片上的 `CardSelectLayer`
 * 自己订阅它，切选中只刷新那 22vp 的圈和一层着色 —— 不用重载行（重载会重新解码缩略图）。
 */
@ObservedV2
class HomeSelectState {
  @Trace active: boolean = false;
  @Trace ids: string[] = [];

  has(id: string): boolean {
    return this.ids.indexOf(id) >= 0;
  }

  reset(): void {
    this.active = false;
    this.ids = [];
  }

  toggle(id: string): void {
    const next: string[] = [];
    let removed = false;
    for (let i = 0; i < this.ids.length; i++) {
      if (this.ids[i] === id) {
        removed = true;
      } else {
        next.push(this.ids[i]);
      }
    }
    if (!removed) next.push(id);
    this.ids = next;
  }

  /** 全选 / 全不选：已经全选上时再点一次清空，部分选中时补满（算法见 model/selection）。 */
  toggleAll(all: ProjectMeta[]): void {
    const allIds: string[] = [];
    for (let i = 0; i < all.length; i++) allIds.push(all[i].id);
    this.ids = toggleAllIds(allIds, this.ids);
  }
}

const homeSel: HomeSelectState = new HomeSelectState();

/**
 * 多选垃圾桶的红（v0.30.4）：用户两次贴图指出底部整条红条被胶囊挡掉一半，
 * 改成圆形按钮后要一眼是「危险动作」，所以用系统级的删除红 #FF453A，不用 `DARK.warn`（#C9584A 偏暗，太小一块看不出来）。
 */
const TRASH_RED = '#FF453A';

/** 多选分享上限（用户：「多选也可以分享，最多选九张」）：第 10 张勾选被拒并 toast。 */
const SHARE_MAX = 9;

/**
 * 首页右上角两个圆钮内部 SymbolGlyph 的统一字号（v0.41.0 打磨）。
 * 用户原话：「圆圈大小是一致的，但是里面的图标大小不一致要保持一致，大小去两个的中间值吧」。
 * 实测：多选 pick（checkmark_circle，未写 fontSize → SymbolGlyph 默认 16fp）= 16；
 *       导入 add（plus，原写 fontSize(22)）= 22；取中间值 round((16 + 22) / 2) = 19。
 * 圆形按钮直径由 HDS 决定，一律不改；只统一圆圈里面的图标。
 * 改坏防护：两个图标必须都写这个常量，不要再单独给其中一个补 fontSize。
 */
const HOME_MENU_ICON_SIZE = 19;

/**
 * 卡片上的多选覆盖层：选中着色 + 左上角勾圈。
 * 常态化挂在卡片 Stack 里（`if` 判断放在组件内部），这样切多选态不需要父级重建整行。
 */
@ComponentV2
struct CardSelectLayer {
  @Param cardId: string = '';

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (homeSel.active) {
        if (homeSel.has(this.cardId)) {
          // 暖色薄层：图还看得见，不用整块不透明遮罩。
          Column()
            .width('100%')
            .height('100%')
            .borderRadius(RADIUS.card)
            .backgroundColor(DARK.accentGhost)
        }
        Stack() {
          if (homeSel.has(this.cardId)) {
            // 审核第 1 条：13 → 14（22vp 圆内，留 4vp 呼吸；13 已合规，这里按建议值统一）。
            SymbolGlyph($r('sys.symbol.checkmark'))
              .fontSize(14)
              .fontColor([DARK.onAccent])
          }
        }
        .width(22)
        .height(22)
        .borderRadius(11)
        .margin({ left: 6, top: 6 })
        .backgroundColor(homeSel.has(this.cardId) ? DARK.accent : 'rgba(11,11,12,0.45)') // token-exempt: 未选中勾圈压在照片上
        .border({ width: 1.5, color: homeSel.has(this.cardId) ? DARK.accent : DARK.overlayText }) // token-exempt: 选中环压在照片上
      }
    }
    .width('100%')
    .height('100%')
    // 覆盖层不吃点击：点卡片仍然是 onClick（多选态里由它负责切换选中）。
    .hitTestBehavior(HitTestMode.None)
  }
}

/** 传给编辑器的路由参数（S2Editor 侧按同一形状读）。 */
interface EditorRouteParams {
  projectId: string;
}

@ComponentV2
export struct S1Home {
  /** 父页面在 onPageShow 里递增：从编辑器返回时刷新一次网格（成片缩略图）。 */
  @Param reloadToken: number = 0;
  /** 首页是否在前台（MainPage 的当前页签 + 页面可见性）：教程只在前台运行，进编辑器即暂停。 */
  @Param active: boolean = true;

  @Local projects: ProjectMeta[] = [];
  @Local loading: boolean = true;
  @Local busy: boolean = false;
  /** 导入时的逐张进度文案：`正在导入 2/5`。单张时只显示「正在导入」。 */
  @Local busyLabel: string = '';
  @Local toast: string = '';
  /** 本机是否有官方沉浸材质：决定玻璃条走系统材质还是纯透明底（与 S7Market 同款）。 */
  @Local hasImmersive: boolean = false;
  /** 长按动作面板 */
  @Local actionVisible: boolean = false;
  @Local actionTarget: ProjectMeta | null = null;
  /** 动作面板里的「删除」二次确认态：在 sheet 内部就地切换，不弹系统 dialog。 */
  @Local confirmDelete: boolean = false;
  /** 批量删除的二次确认：同样走 sheet（系统 AlertDialog 在本页真机不弹，v0.14 踩过）。 */
  @Local confirmBulk: boolean = false;
  @Local bulkBusy: boolean = false;
  /** 选胶片 sheet（导入流程的第二步） */
  @Local filmSheetVisible: boolean = false;
  /** 导入来源面板（v0.32.0）：每次点导入都弹，上次用过的那条高亮。 */
  @Local importSheetVisible: boolean = false;
  @Local lastImportSource: ImportSource = 'gallery';
  @Local pendingBuffer: ArrayBuffer | null = null;
  @Local pendingWidth: number = 0;
  @Local pendingHeight: number = 0;
  /** 网格实际高度 / Scroll 视口高度（vp）：照片少时用两者差把品牌尾巴钉到屏幕底。 */
  @Local gridH: number = 0;
  @Local scrollH: number = 0;
  /** Scroll 视口宽度（vp）：卡片解码尺寸按它算，避免按 thumb 原尺寸整张解码。 */
  @Local scrollW: number = 0;
  /** 网格列数：按可用宽度自适应（见 calcColumns），展开屏靠加列而不是放大卡片。 */
  @Local columns: number = 4;

  // ---- 新手教程（只在首页运行；进编辑器 / 切页签只暂停，不写 seen） ----
  @Local tourOn: boolean = false;
  /** 当前步：暂停后回首页从同一步继续。 */
  @Local tourStep: number = 0;
  @Local tourW: number = 360;
  @Local tourH: number = 780;
  private tourTimer: number = -1;
  /** v0.54.1 / B4：引擎预热定时器（进页 1.2 s 后触发一次）。-1 表示没排。 */
  private prewarmTimer: number = -1;
  /** 对比面板长按删除的 260 ms 延迟定时器；页面销毁时要清。 */
  private compareTimer: number = -1;
  /** 本批导入里因本机内存被自动压到 12 MP 的张数（多选不弹窗，结束时一次说清）。 */
  private ramCapped: number = 0;
  /** 首页空态「用示例照片试试」的实测 bounds（vp，窗口坐标）；空态不存在时为 null。 */
  private sampleRect: TourRect | null = null;

  /** 同组多帧对比面板：组内 ≥2 张才打开；items/title 在打开时一次性拼好。 */
  @Local compareVisible: boolean = false;
  @Local compareItems: CompareItem[] = [];
  @Local compareTitle: string = '';
  /** 分组结果（含单张组）与「照片 id → 组下标」，每次 reload 重算。 */
  private groups: PhotoGroup[] = [];
  private groupOfId: Map<string, number> = new Map<string, number>();
  private metaById: Map<string, ProjectMeta> = new Map<string, ProjectMeta>();

  /** 批量操作面板：'preset' | 'quality'；空串 = 不显示（结果页走独立锚点）。 */
  @Local batchMode: string = '';
  @Local batchSheetVisible: boolean = false;
  /** 结果单独一个 sheet 锚点：避免「关画质 sheet」的 onDisappear 抢掉刚打开的结果页。 */
  @Local batchResultVisible: boolean = false;
  @Local presetList: PresetMeta[] = [];
  /** 官方配方（rawfile 内置，无缩略图）；与「我的配方」一起在批量抽屉里只读展示。 */
  @Local officialPresetList: OfficialPreset[] = [];
  /** v0.48.2 M12：配方列表异步加载中，抽屉先出壳与骨架。 */
  @Local presetLoading: boolean = false;
  /** 批量导出进行中：全屏进度浮层 + 禁用底栏/顶栏。 */
  @Local batchRunning: boolean = false;
  @Local batchCancelling: boolean = false;
  @Local batchIndex: number = 0;
  @Local batchTotal: number = 0;
  @Local batchName: string = '';
  @Local batchPhase: BatchPhase = 'prepare';
  @Local batchOk: number = 0;
  @Local batchFailures: BatchFailure[] = [];
  /** v0.49.0 审查 M5：批量结果逐项说明（相纸自动匹配 / 16bit 跳过双帧）。 */
  @Local batchNotes: string[] = [];
  @Local batchDir: string = '';
  /** v0.48.2 M13：改名失败时展示的第一个真实文件路径。 */
  @Local batchFirstPath: string = '';
  @Local batchCancelled: boolean = false;
  /** v0.48.2 M13：文件未能移入 batch 目录时，如实报告实际路径与原因。 */
  @Local batchDirFailed: boolean = false;
  @Local batchDirError: string = '';

  private toastTimer: number = -1;
  private creating: boolean = false;
  /** 边界触感的闸门：Scroll 首帧布局也会回调 onReachStart，用户没滑过就不振。 */
  private scrolledHome: boolean = false;
  /**
   * 行式网格的数据源（LazyForEach 的载体）。
   * 为什么不用 @Local 数组：Scroll 里 ForEach 会一次性挂上全部 50 张卡的 Image，
   * Image 挂载即解码（preview.jpg 1600 长边 ≈7.7MB/张）；LazyForEach 只建进入视口的行。
   */
  private rowSource: RowDataSource = new RowDataSource();
  /** 外部入口排队的那些：当前导入没结束时先存这里，结束后接着处理。 */
  private queuedUris: string[] = [];
  /** 来源面板里刚选中的来源：面板 `onDisappear` 时才真正拉 picker（见 chooseImportSource）。 */
  private pendingSource: string = '';
  private logPath: string = '';
  /** 当前批量任务；同一时刻只允许一个。 */
  private batchExporter: BatchExporter | null = null;

  aboutToAppear(): void {
    const context = getContext(this) as common.UIAbilityContext;
    this.logPath = `${context.filesDir}/latent.log`;
    // 玻璃条的材质档位由 EntryAbility 探测后写进 AppStorage，构造本页时可能还没写，这里再取一次。
    this.hasImmersive = AppStorage.get<boolean>('hasImmersive') ?? false;
    // 导入来源面板的默认高亮：上次用过的那条（仍每次弹面板，见 openImportSheet）。
    this.lastImportSource = loadImportSource(context);
    // 多选态是模块级共享状态（见 HomeSelectState）：重进页面时一律回到普通态。
    homeSel.reset();
    this.confirmBulk = false;
    this.reload();
    // M7：冷启动扫一遍「孤儿项目目录」（`createProject` 中途失败时留下的空壳）。
    // `listProjects` 看不到它们、用户也没有入口删，只能在打开首页时顺手收拾。
    this.store().sweepOrphans().catch((): void => {
      // 扫不掉不影响首页：下次启动再试
    });
    // 冷启动：EntryAbility 在 onCreate 里把分享/打开进来的 uri 留在了 AppStorage。
    this.consumePendingImage();
    this.scheduleTour();
    this.schedulePrewarm(context);
  }

  /** 页面销毁：所有挂着的定时器都清掉，回调里不再碰已销毁组件的状态。 */
  aboutToDisappear(): void {
    if (this.prewarmTimer >= 0) {
      clearTimeout(this.prewarmTimer);
      this.prewarmTimer = -1;
    }
    if (this.tourTimer >= 0) {
      clearTimeout(this.tourTimer);
      this.tourTimer = -1;
    }
    if (this.toastTimer >= 0) {
      clearTimeout(this.toastTimer);
      this.toastTimer = -1;
    }
    if (this.compareTimer >= 0) {
      clearTimeout(this.compareTimer);
      this.compareTimer = -1;
    }
  }

  /**
   * v0.54.1 / B4：首页稳定 1.2 s 后把引擎 create+warm_up 预热掉（约 1 s，在 taskpool 里跑）。
   * 用户点开项目的概率远高于「只是想看看首页」，这一秒几乎总能省下来；
   * 失败静默（引擎本来就有自己的失败态与重试入口），不影响首页任何交互。
   */
  private schedulePrewarm(context: common.UIAbilityContext): void {
    if (this.prewarmTimer >= 0) return;
    this.prewarmTimer = setTimeout((): void => {
      this.prewarmTimer = -1;
      this.prewarmAfterResources(context).catch((): void => {
        // 纯优化：失败什么都不做
      });
    }, 1200);
  }

  /**
   * 预热的顺序是硬约束：**先**让 `filesDir/spk` 成为当前安装包的资源，**再** `initEngine`。
   *
   * v0.54.1 直接 `initEngine(filesDir/spk)`：升级后 spk/ 里还是上一版的 SPIR-V / constants，
   * 引擎把旧文件 mmap 进来并缓存 pipeline；之后编辑器才解包新资源，`initEngine` 命中
   * `g_engine != nullptr` 早退 → 旧 shader 配新 .so（AGENTS §4「全图暗红」）。
   * 现在走 `ensureResourcesAsync`（单飞、异步 fs、先写临时文件再 rename、写完才落版本戳）：
   * 它 reject（资源不可用）就不预热，编辑器自己的失败态会把原因说清楚。
   */
  private async prewarmAfterResources(context: common.UIAbilityContext): Promise<void> {
    const report: ResourceDeployReport = await ensureResourcesAsync(context);
    console.info(`[PREWARM] resources ready copied=${report.copied} files=${report.fileCount} ` +
      `ms=${report.elapsedMs} stamp=${report.version}`);
    await prewarmEngine(report.dir);
  }

  /** 教程排期：首页在前台且数据加载完，400ms 后出现一次（> 页面转场 250ms）。 */
  private scheduleTour(): void {
    if (this.tourOn || this.tourTimer >= 0 || !this.active || this.loading) return;
    if (tourSeen(prefsTourStore(getContext(this) as common.UIAbilityContext))) return;
    if (!tourFlow.active) tourFlow.start();
    if (!hasStepsForPage('home') || tourFlow.isPageDone('home')) return;
    this.tourStep = tourFlow.indexFor('home');
    this.tourTimer = setTimeout(() => {
      this.tourTimer = -1;
      this.showTour();
    }, 400);
  }

  /** 取窗口真实尺寸后挂浮层；坐标全部是 vp 窗口坐标。 */
  private async showTour(): Promise<void> {
    if (this.tourOn || !this.active || this.loading) return;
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
    this.tourW = widthVp;
    this.tourH = heightVp;
    this.tourStep = tourFlow.indexFor('home');
    this.tourOn = true;
    console.info(`[TOUR] home show ${widthVp}x${heightVp} step=${this.tourStep + 1}/${TOUR_STEPS.length}`);
  }

  /**
   * 教程第 2 步主按钮：用内置样张进编辑器，并把教程进度切到编辑器第一步。
   * 这里不写 seen、不标 homeDone —— 只有编辑器真的把浮层挂起来，才算首页这一步走通。
   */
  private startTourSample(): void {
    tourFlow.setIndex('home', this.tourStep);
    tourFlow.current = firstStepOfPage('editor');
    this.tourOn = false;
    this.openBundledSample();
  }

  /** 暂停 / 离开首页：只收起浮层与计时器，**不写 seen**（离开应用不算完成）。 */
  private pauseTour(): void {
    if (this.tourTimer >= 0) {
      clearTimeout(this.tourTimer);
      this.tourTimer = -1;
    }
    if (this.tourOn) this.tourOn = false;
  }

  @Monitor('active')
  onTourActiveChanged(): void {
    if (this.active) {
      this.scheduleTour();
    } else {
      this.pauseTour();
    }
  }

  @Monitor('loading')
  onTourLoadingChanged(): void {
    if (!this.loading) this.scheduleTour();
  }

  /**
   * 列数变了行切片就得换：LazyForEach 只认数据源通知，不会因为 @Local 变化重建已有行。
   * 折叠/展开、分屏拖动都会走到这里（列数由 Scroll 的 onAreaChange 计算）。
   */
  @Monitor('columns')
  onColumnsChanged(): void {
    this.rowSource.setRows(this.rowChunks());
  }

  /** 从编辑器回来：成片可能刚写进 preview.jpg，重读一次元数据即可。 */
  @Monitor('reloadToken')
  onReloadToken(): void {
    this.reload();
    // 热启动：应用在后台时又分享进来一张，回到首页时在这里接住。
    this.consumePendingImage();
    // 设置页「新手教程」重置后回首页：seen 已清，这里重新排期。
    this.scheduleTour();
  }

  private store(): ProjectStore {
    return projectStore(getContext(this) as common.UIAbilityContext, this.logPath);
  }

  private async reload(): Promise<void> {
    try {
      this.projects = await this.store().listProjects();
    } catch (error) {
      this.showToast('项目列表读取失败');
    }
    // 数据源必须跟着 projects 一起换：LazyForEach 不读 @Local 数组，靠 onDataReloaded 重建行。
    this.rebuildGroups();
    this.rowSource.setRows(this.rowChunks());
    // 全删光了就没什么可选：退出多选态，回到原来的空状态。
    if (this.projects.length === 0) homeSel.reset();
    this.loading = false;
  }

  /**
   * 重算「同组多帧」分组（B 选片）。
   * v0.54.0：只认真连拍（有拍摄时间、相邻 ≤1.5s、时间不全相同）；无拍摄时间不成组；
   * 内容指纹（字节数 + SHA-256）相同的重复导入不计数（见 model/photoGroups）。
   */
  private rebuildGroups(): void {
    const inputs: PhotoTimeInput[] = [];
    this.metaById = new Map<string, ProjectMeta>();
    for (let i = 0; i < this.projects.length; i++) {
      const meta = this.projects[i];
      inputs.push({
        id: meta.id,
        shotAt: meta.shotAt,
        importedAt: meta.createdAt,
        bytes: meta.sourceBytes,
        hash: meta.sourceHash
      });
      this.metaById.set(meta.id, meta);
    }
    this.groups = groupPhotos(inputs);
    this.groupOfId = new Map<string, number>();
    for (let g = 0; g < this.groups.length; g++) {
      const group = this.groups[g];
      if (group.items.length < 2) continue;
      for (let i = 0; i < group.items.length; i++) {
        this.groupOfId.set(group.items[i].id, g);
      }
    }
  }

  /** 卡片徽标上的组大小；单张/未分组返回 0（不显示徽标）。 */
  private groupCount(id: string): number {
    const index = this.groupOfId.get(id);
    if (index === undefined) return 0;
    return this.groups[index].items.length;
  }

  // -------------------------------------------------------------------------
  // 多选删除（v0.29.0）
  // -------------------------------------------------------------------------

  private enterSelect(): void {
    this.actionVisible = false;
    this.confirmDelete = false;
    homeSel.reset();
    homeSel.active = true;
  }

  /**
   * 勾选/取消一张。
   * ★ v0.54.0 审计 H4：9 张是**系统分享**的上限，不是多选的上限。原来在勾选时就卡 9 张，
   *   导致 ① 10 张以上「全选」永远只选 9 张、再点也不会变成「全不选」；
   *   ② 「全选 → 删除 / 批量导出」静默只处理 9 张。上限只在 shareSelected() 里判。
   */
  private toggleSelect(id: string): void {
    homeSel.toggle(id);
  }

  /** 全选 / 全不选：不截断（分享时再判 9 张上限）。 */
  private toggleSelectAll(): void {
    homeSel.toggleAll(this.projects);
  }

  /**
   * 多选分享：把选中的项目逐个塞进 ShareKit（BATCH 模式，一次分享多张）。
   * 优先成片 `preview.jpg`（3400 长边）；没导出过就退到 `thumb.jpg`，保证缩略图也能分享。
   */
  private async shareSelected(): Promise<void> {
    const ids: string[] = homeSel.ids.slice();
    if (ids.length === 0) return;
    if (ids.length > SHARE_MAX) {
      this.showToast(`系统分享一次最多 ${SHARE_MAX} 张，当前选了 ${ids.length} 张`);
      return;
    }
    const records: systemShare.SharedRecord[] = [];
    for (let i = 0; i < ids.length; i++) {
      const meta = this.metaById.get(ids[i]);
      if (meta === undefined) continue;
      const path = meta.previewPath.length > 0 ? meta.previewPath : meta.thumbPath;
      if (path.length === 0) continue;
      records.push({
        utd: 'general.jpeg',
        uri: fileUri.getUriFromPath(path),
        title: `潜影 · ${this.filmLabel(meta)}`
      });
    }
    if (records.length === 0) {
      this.showToast('选中的照片还没有可分享的文件');
      return;
    }
    try {
      const data = new systemShare.SharedData(records[0]);
      for (let i = 1; i < records.length; i++) data.addRecord(records[i]);
      const controller = new systemShare.ShareController(data);
      await controller.show(getContext(this) as common.UIAbilityContext, {
        selectionMode: systemShare.SelectionMode.BATCH,
        previewMode: systemShare.SharePreviewMode.DEFAULT
      });
    } catch (error) {
      this.showToast('分享失败');
    }
  }

  private exitSelect(): void {
    homeSel.reset();
    this.confirmBulk = false;
  }

  /**
   * 批量删除：逐个 `deleteProject`（它 `rmdirSync` 整个 `projects/<id>`，
   * source/thumb/recipe/preview 一起没），删完统一重读列表。
   */
  private async deleteSelected(): Promise<void> {
    if (this.bulkBusy) return;
    const ids: string[] = homeSel.ids.slice();
    if (ids.length === 0) return;
    this.bulkBusy = true;
    this.confirmBulk = false;
    let done = 0;
    let failed = 0;
    for (let i = 0; i < ids.length; i++) {
      try {
        await this.store().deleteProject(ids[i]);
        done++;
      } catch (error) {
        failed++;
      }
    }
    this.bulkBusy = false;
    // 编辑器若正停在被删的某一张上，让它在 onPageShow 里退回首页。
    AppStorage.setOrCreate<string>('deletedProjectIds', ids.join(','));
    this.exitSelect();
    await this.reload();
    this.showToast(failed === 0 ? `已删除 ${done} 张` : `删除 ${failed} 张失败`);
  }

  // -------------------------------------------------------------------------
  // 批量套配方 / 批量导出（v0.48.0 / C1-d）
  // -------------------------------------------------------------------------

  /** 批量写盘或显影期间锁住其它入口（顶栏、卡片、底栏）。 */
  private batchLocked(): boolean {
    return this.batchRunning || this.bulkBusy;
  }

  /** 打开配方选择：v0.48.2 M12 先出壳，再异步分批读列表。 */
  private async openPresetPicker(): Promise<void> {
    if (this.batchLocked()) {
      this.showToast('请等待当前任务完成');
      return;
    }
    const context = getContext(this) as common.UIAbilityContext;
    this.presetList = [];
    this.officialPresetList = [];
    this.presetLoading = true;
    this.batchMode = 'preset';
    this.batchSheetVisible = true;
    try {
      // 官方配方是 rawfile 同步读 + 缓存；失败不应拖垮「我的配方」列表。
      try {
        this.officialPresetList = officialPresets(context);
      } catch (officialError) {
        console.error(`[S1Home] official presets FAILED ${officialError instanceof Error ? officialError.message : officialError}`);
      }
      const list = await presetService().listAsync(context);
      this.presetList = list;
      if (list.length === 0) {
        this.showToast('还没有配方，先在编辑器里存一个');
      }
    } catch (error) {
      console.error(`[S1Home] preset list FAILED ${error instanceof Error ? error.message : error}`);
      this.showToast('读取配方失败');
    } finally {
      this.presetLoading = false;
    }
  }

  /** 导出前先选画质：完整 / 预览。 */
  private openQualityPicker(): void {
    if (this.batchLocked()) {
      this.showToast('请等待当前任务完成');
      return;
    }
    if (homeSel.ids.length === 0) return;
    this.batchMode = 'quality';
    this.batchSheetVisible = true;
  }

  private closeBatchSheet(): void {
    this.batchSheetVisible = false;
    this.batchMode = '';
  }

  /**
   * 关闭批量结果页（v0.48.3 B1）：结果页是批量任务的**终点**，关掉它就等于这一轮批量结束。
   * 之前只复位结果字段，`homeSel.active` 还留着 true —— 结果页消失后底部三按钮与卡片勾圈
   * 仍然挂在屏幕上，用户以为「完成」没生效。这里一次性把结果状态与多选态一起收掉。
   */
  private closeBatchResult(): void {
    this.batchResultVisible = false;
    this.batchOk = 0;
    this.batchFailures = [];
    this.batchNotes = [];
    this.batchDir = '';
    this.batchFirstPath = '';
    this.batchCancelled = false;
    this.batchDirFailed = false;
    this.batchDirError = '';
    // 多选态复位：底部操作条（homeSel.active）与顶栏 [全选][删除][完成] 都读这两个字段。
    this.exitSelect();
  }

  /**
   * 批量套配方并导出：官方配方直接传内存 body，我的配方也先 load 成 body。
   * 这样 BatchSheet 只需回传 id/来源，具体文件读取留在页面里，组件保持纯展示。
   */
  private async startPresetBatch(presetId: string, official: boolean): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    let body: PresetBody | null = null;
    let presetName = '配方';
    if (official) {
      const found = findOfficialPreset(this.officialPresetList, presetId);
      if (found !== null) {
        body = found.body;
        presetName = found.name;
      }
    } else {
      body = presetService().load(context, presetId);
      const meta = presetService().metaOf(context, presetId);
      if (meta !== null) presetName = meta.name;
    }
    if (body === null) {
      this.showToast('配方不存在或已损坏');
      return;
    }
    await this.startBatch('full', body, presetName);
  }

  /** 启动串行队列。进度通过 BatchExporter.onProgress 回写 @Local。 */
  private async startBatch(quality: 'full' | 'preview', presetBody?: PresetBody,
    presetName?: string): Promise<void> {
    this.closeBatchSheet();
    if (this.batchRunning || homeSel.ids.length === 0) return;
    const context = getContext(this) as common.UIAbilityContext;
    const exporter = new BatchExporter(context, this.logPath);
    this.batchExporter = exporter;
    this.batchRunning = true;
    this.batchCancelling = false;
    this.batchOk = 0;
    this.batchFailures = [];
    this.batchNotes = [];
    this.batchDir = '';
    this.batchFirstPath = '';
    this.batchCancelled = false;
    this.batchDirFailed = false;
    this.batchDirError = '';
    this.batchIndex = 0;
    this.batchTotal = homeSel.ids.length;
    this.batchName = presetName !== undefined ? presetName : '';
    this.batchPhase = 'prepare';
    exporter.onProgress = (progress): void => {
      this.batchIndex = progress.index;
      this.batchTotal = progress.total;
      this.batchName = progress.name;
      this.batchPhase = progress.phase;
    };
    const ids: string[] = homeSel.ids.slice();
    try {
      const result = await exporter.runBatch(ids, { quality: quality, presetBody: presetBody });
      this.batchOk = result.ok.length;
      this.batchFailures = result.failed;
      this.batchNotes = result.notes ?? [];
      this.batchDir = result.dir;
      this.batchFirstPath = result.ok.length > 0 ? result.ok[0] : '';
      this.batchCancelled = result.cancelled;
      this.batchDirFailed = result.dirFailed;
      this.batchDirError = result.dirError;
      this.batchRunning = false;
      this.batchCancelling = false;
      this.batchResultVisible = true;
      await this.reload();
    } catch (error) {
      console.error(`[S1Home] batch FAILED ${error instanceof Error ? error.message : error}`);
      this.batchRunning = false;
      this.batchCancelling = false;
      this.showToast(error instanceof Error ? error.message : '批量导出失败');
    } finally {
      this.batchExporter = null;
    }
  }

  /** 只置标记：正在渲染的那一项会跑完，队列在下一项开始前停。 */
  private cancelBatch(): void {
    if (this.batchExporter !== null) {
      this.batchCancelling = true;
      this.batchExporter.cancel();
      return;
    }
    this.batchCancelling = true;
  }

  /**
   * 顶栏右上角（v0.32.1，用户：「把首页的加号放到右上角去，你看多选和加号怎么个先后顺序更好点」）。
   *
   * 顺序 `[多选] [＋]`（数组顺序即 HDS 的左→右）：
   * - `＋`（导入）是首页最高频的主操作，放最外侧（最右）达成「主操作在外」，也离右手拇指最近；
   * - `多选` 是低频的多步操作（进选择态后还要逐个点），靠内一档，离 `＋` 远一点避免误触。
   *
   * 多选态换成 `[全选] [分享] [完成]`：删除已按用户要求只留在底部操作条（顶栏不再放破坏性动作）；
   * 分享是 label 胶囊，选中 0 张时禁用，最多 9 张（第 10 张拒绝并 toast）。
   *
   * ★ HDS 的菜单项没有颜色入口（`@hms.hds.hdsBaseComponent.d.ets` 的 `HdsNavigationIconOptions`
   *   只有 icon / label / isEnabled / action / type，见 1520-1575），也没有长按手势字段，
   *   所以「红」只能落在 `SymbolGlyphModifier.fontColor` 上：删除用垃圾桶图标 + TRASH_RED，
   *   而不是红字胶囊；原来的长按「＋」进 RAW 也改到导入面板第三行（见 rawSourceRow）。
   *   多选态是三项 `[全选] [分享] [完成]`（v0.54.x）：`maxCount` 默认 3，正好放满；
   *   全选用文字胶囊而不是图标，因为三态（全选 / 全不选）必须靠文案才看得懂，图标只能表达「勾」
   *   不能表达「再点一次清空」。`[删除][完成]` 的相对顺序与位置完全没动。
   *
   *   ★ 为什么不做「底部确认条的左侧」：v0.32.1 已经把删除搬进顶栏，底部那条悬浮确认条
   *     本身就不存在了；为了放一颗全选再新造一条浮在胶囊上的底栏，等于把刚拆掉的悬浮层装回去。
   *
   * ★ 配色（v0.33.0，用户：「把首页右上角的加号颜色改成白色的，不要黑色的」）：
   *   SymbolGlyphModifier 不写 fontColor 时取系统默认色（浅色主题下是近黑 `#000000`），
   *   而顶栏底色是深色玻璃（`glassTitleBar` 的未取到材质时是 `#0B0B0C`，取到材质时也是覆盖在
   *   `DARK.bgBase #0B0B0C` 之上），黑图标几乎不可见。所以 `＋` 与 `多选` 都显式给
   *   `fontColor([DARK.textPrimary])`（#EDEDEF，与同一条栏里的标题字同 token）：
   *   相对 `#0B0B0C` 的对比度 ≈ 16.9:1（白 20.4:1 会略抢标题，故不用纯白）。
   *   删除保持 `TRASH_RED`（#FF453A），深底上对比度 ≈ 4.9:1，且红是语义色不能改成白。
   *   `全选/完成` 是 label 胶囊，`HdsNavigationIconOptions.label` 没有颜色字段（见上），
   *   只能跟随 HDS 主题色，本版不动。
   */
  private titleMenu(): HdsNavigationMenuContentOptions {
    const items: HdsNavigationMenuItemOptions[] = [];
    if (homeSel.active) {
      const count = homeSel.ids.length;
      // 三态文案：空选 / 部分选 → 「全选」，全选 → 「全不选」。读的是 @Trace 的 homeSel.ids，
      // 点卡片切换选中时顶栏会跟着重算（角标同理）。
      const selectAll: HdsNavigationMenuItemOptions = {
        content: {
          label: allSelected(this.projectIds(), homeSel.ids) ? '全不选' : '全选',
          type: TextStyleMode.NORMAL,
          isEnabled: this.projects.length > 0,
          action: (): void => {
            if (this.batchLocked()) return;
            this.toggleSelectAll();
          }
        }
      };
      const share: HdsNavigationMenuItemOptions = {
        content: {
          label: '分享',
          type: TextStyleMode.NORMAL,
          isEnabled: count > 0,
          action: (): void => {
            if (this.batchLocked()) return;
            this.shareSelected();
          }
        }
      };
      const done: HdsNavigationMenuItemOptions = {
        content: {
          label: '完成',
          type: TextStyleMode.NORMAL,
          action: (): void => {
            if (this.batchLocked()) return;
            this.exitSelect();
          }
        }
      };
      items.push(selectAll);
      items.push(share);
      items.push(done);
    } else {
      const pick: HdsNavigationMenuItemOptions = {
        content: {
          // 与「＋」同色：两个图标并排时若一白一黑，看起来像其中一个被禁用。
          icon: new SymbolGlyphModifier($r('sys.symbol.checkmark_circle'))
            .fontSize(HOME_MENU_ICON_SIZE)
            .fontColor([DARK.textPrimary]),
          action: (): void => {
            if (this.batchLocked()) return;
            this.enterSelect();
          }
        }
      };
      const add: HdsNavigationMenuItemOptions = {
        content: {
          // 白（DARK.textPrimary #EDEDEF）：不写 fontColor 时是系统默认近黑色，深色玻璃栏上看不见。
          icon: new SymbolGlyphModifier($r('sys.symbol.plus'))
            .fontSize(HOME_MENU_ICON_SIZE)
            .fontColor([DARK.textPrimary]),
          action: (): void => {
            if (this.batchLocked()) return;
            this.openImportSheet();
          }
        }
      };
      items.push(pick);
      items.push(add);
    }
    const menu: HdsNavigationMenuContentOptions = { value: items };
    return menu;
  }

  /** 当前列表的全部 id（全选判断 / 文案用）。 */
  private projectIds(): string[] {
    const out: string[] = [];
    for (let i = 0; i < this.projects.length; i++) out.push(this.projects[i].id);
    return out;
  }

  private showToast(text: string): void {
    this.toast = text;
    if (this.toastTimer >= 0) clearTimeout(this.toastTimer);
    this.toastTimer = setTimeout(() => {
      this.toast = '';
      this.toastTimer = -1;
    }, TOAST_MS);
  }

  // -------------------------------------------------------------------------
  // 导入：选择来源（图库 / 文件）→ 系统选图 → prepareImage → createProject
  // -------------------------------------------------------------------------

  /**
   * 导入入口（v0.32.0，用户 m13883：「导入的时候，让用户可以选择是从图库导入还是从文件导入」）。
   * 面板每次都弹，不因为「记得上次」就直接跳转；记住的只是高亮哪一条。
   */
  private openImportSheet(): void {
    if (this.busy) return;
    this.lastImportSource = loadImportSource(getContext(this) as common.UIAbilityContext);
    this.importSheetVisible = true;
  }

  /**
   * 空态「用示例照片试试」：内置样张（CC0）落盘后交回已存在的外部入口链路
   * （`consumePendingImage → importExternalBatch → createFrom → openEditor`），
   * 因此不需要在首页复制一套解码/落盘逻辑。
   */
  private openBundledSample(): void {
    if (this.busy) return;
    try {
      stageBundledSample(getContext(this) as common.UIAbilityContext, 'home-sample.jpg');
    } catch (error) {
      const reason = error instanceof Error ? error : new Error(`${error}`);
      this.showToast(`示例照片载入失败：${reason.message}`);
      return;
    }
    this.consumePendingImage();
  }

  /**
   * 面板里选中一条来源。
   *
   * 为什么不在点击里直接拉 picker：sheet 收起有一段动画，系统 picker 立刻起来会跟它抢窗口。
   * 这里只记下选择、关面板，等 `onDisappear`（面板真正消失）再拉起。
   */
  private chooseImportSource(source: ImportSource): void {
    this.pendingSource = source;
    saveImportSource(getContext(this) as common.UIAbilityContext, source);
    this.lastImportSource = source;
    this.importSheetVisible = false;
  }

  /**
   * 跨页提示：消息要在跳进编辑器之后仍然看得见（页内 `toast` 会被 pushUrl 盖住）。
   * 系统 toast 挂在窗口上，不受页面栈影响。
   */
  private showImportNotice(text: string): void {
    logImport(`notice ${text}`);
    try {
      this.getUIContext().getPromptAction().showToast({ message: text, duration: 2600 });
    } catch (error) {
      this.showToast(text);
    }
  }

  /** 导入入口：按来源选图（≤9 张）→ 逐张解码落盘；只有单张时直接进编辑器。 */
  private async pickAndCreate(source: string = 'gallery'): Promise<void> {
    if (this.busy) return;
    const from: ImportSource = source === 'files' ? 'files' : 'gallery';
    const context = getContext(this) as common.UIAbilityContext;
    const picked = await pickImportUris(context, from, MAX_IMPORT);
    if (picked.reason === 'cancel') {
      // 系统选择器「取消」不是错误：给一句「已取消」就够，不要吓人。
      this.showToast('已取消');
      return;
    }
    if (picked.reason === 'denied') {
      this.showToast('没有访问权限，请在系统设置里允许后再试');
      return;
    }
    if (picked.reason.length > 0) {
      this.showToast(from === 'files' ? '打开文件失败' : '打开相册失败');
      return;
    }
    const uris = picked.uris;
    const defaultFilm = findFilm(NONE_FILM_ID);
    if (defaultFilm === null) {
      this.showToast('默认胶片缺失');
      return;
    }
    this.busy = true;
    const multi = uris.length > 1;
    let created = 0;
    let failed = 0;
    let firstId = '';
    let limitHit = false;
    // 失败分开计数：多选时只有「一张都没成」才需要把具体原因说清楚。
    let notImage = 0;
    let readFailed = 0;
    // 超过本次生效档位的张数：缩图不是错，但必须让用户知道。
    let oversized = 0;
    /** 第一张超上限的原图像素数：提示里说具体多少 MP，比只说「超上限」有用。 */
    let oversizePx = 0;
    // RAW 超预算时 native 按半尺寸解码（`PreparedImage.scaledNote`）：它与「后级缩图」
    // 是两件事，提示文案要分开说，所以单独记一句。
    let halfNote = '';
    // 超引擎硬上限被预算门拦下的张数（不是解码失败，文案要分开）。
    let budgetRejected = 0;
    // 只有 RAW 的失败文案是给人看的（`imageService` 的四类中文）；其余格式的异常
    // 可能是英文/系统码，仍走下面「这张照片读不出来」的兜底。
    let failNote = '';
    // 用户在「大图内存预告」里点了取消：不是失败，结尾不许说「读不出来」。
    let cancelled = false;
    this.ramCapped = 0;
    // 逐张处理：解码一张、落盘一张、下一张。一次性把 9 张 24MP 全解码会直接 OOM。
    for (let i = 0; i < uris.length; i++) {
      this.busyLabel = multi ? `正在导入 ${i + 1}/${uris.length}` : '正在导入';
      let path = uris[i];
      // 记录用户原始 uri（files 来源下面会把 path 换成 cacheDir 副本）。
      const sourceUri = path;
      // 文件选择器的后缀过滤不是所有机型都生效：选进来一个 zip 会在解码器里抛英文。
      if (!isSupportedImageUri(path)) {
        notImage += 1;
        logImport(`reject not-image source=${from}`);
        continue;
      }
      if (from === 'files') {
        // 文件选择器给的是 file:// uri + 一次性临时授权：先拷进 cacheDir 再读，
        // 与分享入口同一条理由（见 imageService.stageIncoming）。失败返回空串。
        const staged = stageIncoming(context, path);
        if (staged.length === 0) {
          readFailed += 1;
          logImport('copy failed source=files');
          continue;
        }
        path = staged;
      }
      try {
        // G4：解码前先算内存预算；超引擎上限的图不进解码器（DEVICE_LOST 护栏）。
        let gate = budgetGateResult(importLimitPixels(currentImportLimit()));
        try {
          gate = await this.budgetGate(path, multi);
        } catch (error) {
          logImport(`budget gate failed msg=${error instanceof Error ? error.message : error}`);
        }
        if (gate.maxPixels < 0) {
          // 取消：文件来源已经拷进 cacheDir 的那份副本没有第二次用途，立刻删。
          cancelled = true;
          discardStaged(context, path);
          logImport(`budget cancelled by user source=${from}`);
          break;
        }
        if (gate.maxPixels === 0) {
          budgetRejected += 1;
          discardStaged(context, path);
          continue;
        }
        const maxPixels = gate.maxPixels;
        const imported = await this.decodeOne(path, sourceUri, maxPixels,
          gate.targetWidth, gate.targetHeight);
        const note = imported.prepared.scaledNote ?? '';
        if (note.length > 0 && halfNote.length === 0) halfNote = note;
        // 超出本次实际生效档位才算「被缩过」：按原始尺寸档（45.4 MP）时 24–45 MP 不该报。
        if (imported.prepared.sourcePixels > maxPixels) {
          oversized += 1;
          if (oversizePx === 0) oversizePx = imported.prepared.sourcePixels;
          logImport(`oversize srcPx=${imported.prepared.sourcePixels} ` +
            `budget=${imported.prepared.budgetPixels}`);
        }
        const id = await this.createFrom(imported.prepared, defaultFilm, imported.tifPath,
          imported.temps, imported.sourceUri, imported.sourceExif);
        created += 1;
        if (firstId.length === 0) firstId = id;
      } catch (error) {
        const reason = error instanceof Error ? error : new Error(`${error}`);
        // 解码失败：把真原因留在日志里（toast 只给人看一句），排查时不用猜。
        logImport(`decode failed source=${from} msg=${reason.message}`);
        // 没走到 `createFrom`（解码就抛了）时中转副本没人删；走到了的话它已经删过，这里是空操作。
        // 相册 uri 不在 cacheDir 里，`discardStaged` 不会碰用户的照片。
        discardStaged(context, path);
        if (isProjectLimitError(reason)) {
          limitHit = true;
          break;
        }
        // RAW 的四类失败文案（不是 RAW / 有损 DNG / 解不开 / 尺寸荒谬）已经是一句人话，
        // 别在这里吞掉换成泛泛的「这张照片读不出来」。
        if (failNote.length === 0 && isLibRawName(path)) failNote = reason.message;
        failed += 1;
      }
    }
    // H6：`reload()` 抛异常时 busy 必须已经放掉，否则首页永久停在「正在导入」。
    try {
      await this.reload();
    } finally {
      this.busy = false;
      this.busyLabel = '';
    }
    if (limitHit) {
      this.showToast(`已到 50 张上限，先删几张旧照片（本次导入 ${created} 张）`);
      this.drainQueued();
      return;
    }
    if (created === 0) {
      const kind = importEmptyKind(cancelled, readFailed, notImage, failNote.length, budgetRejected);
      if (kind === 'cancelled') {
        // 用户自己点的取消：不是「读不出来」。
        this.showToast('已取消导入');
      } else if (kind === 'readFailed') {
        this.showToast('读取失败，换个位置再试');
      } else if (kind === 'notImage') {
        this.showToast('不是支持的图片格式');
      } else if (kind === 'failNote') {
        this.showImportNotice(failNote);
      } else if (kind === 'unreadable') {
        this.showToast('这张照片读不出来');
      }
      // kind === 'budget'：门里已经用系统 toast 说过具体原因（含半尺寸建议），这里不再重复。
      this.drainQueued();
      return;
    }
    // 多选被本机内存压到 12 MP 的张数：没有逐张弹窗，所以结尾必须说一次。
    const capNote = this.ramCapped > 0 ? `，${ramCapNote(this.ramCapped)}` : '';
    const limitLabel = importLimitLabel(currentImportLimit());
    const sizeNote = (oversized > 0 ? `（超出当前上限 ${limitLabel} 的已缩图）` : '') + capNote;
    // 跳过的（非图片 / 拷不动）也要算进「失败」，否则多选时用户少了一张却看到全绿。
    const bad = failed + notImage + readFailed + budgetRejected;
    if (!multi) {
      // 单张：导入即进编辑器（PRD FR-24，不弹选胶片）。
      this.openEditor(firstId);
      if (halfNote.length > 0 || oversized > 0) {
        // 页内 toast 跳页后会被编辑器盖掉，这类提示改用系统 toast。
        // 半尺寸是 RAW 独有的（native 隔行取样），优先说它，因为它决定了成品长边。
        const mp = Math.round(oversizePx / 1_000_000);
        this.showImportNotice(halfNote.length > 0 ? halfNote
          : `原图 ${mp} MP 超过当前上限 ${limitLabel}，已缩图导入`);
      }
      this.drainQueued();
      return;
    }
    this.showToast(bad > 0 ? `已导入 ${created} 张，${bad} 张失败${sizeNote}`
      : `已导入 ${created} 张${sizeNote}`);
    this.drainQueued();
  }

  /**
   * RAW 入口（M8-R1）：长按「+」走文件选择器，明确只收相机原始格式。
   * 相册 picker 按 MIME 过滤，DNG/CR2 未必列得出来，所以 RAW 单独一条路。
   * 解码仍交给系统 Image Kit（真机实测 1024×683 的 DNG 解码 18 ms）。
   */
  private async pickRawDocument(): Promise<void> {
    if (this.busy) return;
    let uri = '';
    try {
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      // TIFF 也在这里：16bit TIFF 是 M6 唯一支持的 16bit 输入格式（RAW 走 LibRaw）。
      // RAW 家族把 `rawGuard.LIBRAW_EXTENSIONS` 写全：缺一个后缀，用户在文件选择器里
      // 就根本看不到那份照片（过滤不生效的机型会选进来，再由 isSupportedImageUri 兜底）。
      options.fileSuffixFilters = ['.DNG', '.dng', '.CR2', '.cr2', '.CR3', '.cr3',
        '.NEF', '.nef', '.ARW', '.arw', '.SRF', '.srf', '.SR2', '.sr2',
        '.ORF', '.orf', '.RAF', '.raf', '.RW2', '.rw2', '.PEF', '.pef', '.SRW', '.srw',
        '.JPG', '.jpg', '.TIF', '.tif', '.TIFF', '.tiff'];
      const documentPicker = new picker.DocumentViewPicker(getContext(this));
      const uris = await documentPicker.select(options);
      if (uris.length === 0) return;
      uri = uris[0];
    } catch (error) {
      this.showToast('打开文件失败');
      return;
    }
    const film = findFilm(NONE_FILM_ID);
    if (film === null) {
      this.showToast('默认胶片缺失');
      return;
    }
    this.busy = true;
    this.busyLabel = '读取文件';
    try {
      const imported = await this.decodeOne(uri);
      const prepared: PreparedImage = imported.prepared;
      // 系统 Image Kit 对部分 RAW 会"不报错但返回 8×8"（实测富士 RAF），这里挡掉。
      const verdict = probeVerdict(prepared.width, prepared.height);
      if (verdict.kind === 'bogus') {
        // M6：v0.34.1 这里直接 return —— native token 与 `import_*.tif` 都留在那儿。
        await disposePrepared(prepared);
        this.discardTemps(imported.temps);
        this.showToast(verdict.message);
        return;
      }
      const id = await this.createFrom(prepared, film, imported.tifPath, imported.temps,
        imported.sourceUri, imported.sourceExif);
      this.openEditor(id);
      // RAW 半尺寸解码（>48 MP）必须说一声，否则用户会以为成品就该只有一半长边。
      const halfNote = prepared.scaledNote ?? '';
      if (halfNote.length > 0) this.showImportNotice(halfNote);
      const depth = prepared.bits >= 16 ? ' · 16bit 线性' : '';
      if (verdict.kind === 'preview') this.showToast(verdict.message + depth);
    } catch (error) {
      // RAW 的失败已由 imageService 归成四类中文文案（每类一句），别在前面再叠一层
      // 「这个文件解不开 ·」；TIFF/其它格式保留原来的前缀 + 真实原因。
      const reason = error instanceof Error ? error.message : '未知错误';
      this.showToast(isLibRawName(uri) ? reason : `这个文件解不开 · ${reason}`);
    } finally {
      this.busy = false;
      this.busyLabel = '';
    }
  }

  private readPhoto(uri: string): ArrayBuffer {
    const file = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    try {
      const stat = fs.statSync(file.fd);
      const buffer = new ArrayBuffer(stat.size);
      fs.readSync(file.fd, buffer);
      return buffer;
    } finally {
      fs.closeSync(file);
    }
  }

  /**
   * 后缀判断：只认**真正的扩展名**。
   * M9：v0.34.1 用 `includes('.tif')`，`notes.tif.txt`、`photo.tiff.bak`、甚至
   * 目录名里带 `.tif` 的普通 JPEG 都会被当成 TIFF 送进 16bit 解码器（多一次拷贝、
   * 然后在 RAW 回退里白解一遍）。`rawGuard.extensionOf` 已经剥查询串/取最后一段/转小写，
   * 精确比对两个后缀就够。
   */
  private isTiffUri(uri: string): boolean {
    const ext = extensionOf(uri);
    return ext === '.tif' || ext === '.tiff';
  }

  /**
   * 导入前的内存预算门（G4）。
   *
   * 返回值：`-1` = 用户取消整批；`0` = 这张超引擎上限，跳过；其余 = 本次解码的像素预算。
   * 探测失败（RAW/TIFF 不支持）时直接放行当前档位，不让预算把能导入的图拦掉。
   * 多选不逐张弹窗：按**真实设备内存**（`deviceRamMb`）预计峰值越过 RAM 35% 的才压到 12 MP，
   * 并计入 `ramCapped`，由导入结尾的提示一次说清（不允许静默降档）。
   *
   * 为什么多选仍保留降档：导入本身是逐张解码落盘（不会同时持有多张），但落盘尺寸就是之后
   * 进编辑器开会话的尺寸；公式估的是那次会话的峰值。内存不够的机型不在这里压，
   * 用户点开那张时就是无预告的大内存会话。内存够的机型（8 GB 起 24 MP 不越线）不受影响。
   */
  private async budgetGate(path: string, multi: boolean): Promise<BudgetGateResult> {
    const limit = importLimitPixels(currentImportLimit());
    // RAW / TIFF 走 native 解码：尺寸由 native 头部探测、超预算时自己半尺寸，
    // Image Kit 的 `desiredSize` 在这里不可用，所以只把用户档位传下去、不弹窗。
    if (this.isTiffUri(path) || isLibRawName(path)) return budgetGateResult(limit);
    let dims: SourceDimensions;
    try {
      dims = await probeDimensions(path);
    } catch (error) {
      logImport(`probe skipped path=${path} msg=${error instanceof Error ? error.message : error}`);
      return budgetGateResult(limit);
    }
    const plan = planImport(dims.width, dims.height, { border: false, bits: 8, limitPixels: limit });
    const ramMb = deviceRamMb();
    const threshold = ramThresholdMiB(ramMb);
    const overRam = overRamBudget(plan.estPeakMiB, ramMb);
    // 只有「超引擎硬上限」或「预计峰值越过本机内存门槛」才算超预算。
    // 源图只是超过导入档位时仍按原逻辑自动缩到档位，不打扰用户。
    if (!plan.exceededEngine && !overRam) return budgetGateResult(limit);
    logImport(`budget over ${dims.width}x${dims.height} est=${plan.estPeakMiB}MiB ` +
      `threshold=${Math.round(threshold)}MiB ram=${ramMb}MB limit=${limit} ` +
      `engine=${plan.exceededEngine ? 'over' : 'ok'}`);

    // 多选不逐张弹窗（9 张会弹 9 次）：超引擎上限的跳过，超内存的按 12 MP 压并计数，
    // 由导入结尾的提示一次说清（与既有行为一致）。
    if (multi) {
      if (plan.exceededEngine) {
        this.showImportNotice(plan.reason);
        logImport(`budget reject ${dims.width}x${dims.height} limit=${limit}`);
        return budgetGateResult(0);
      }
      const budget = multiImportBudget(dims.width, dims.height, limit, ramMb);
      if (budget.capped) this.ramCapped += 1;
      return budgetGateResult(budget.pixels);
    }

    // 单张：解码前把「预计内存 / 当前上限 / 75% 后的尺寸与内存」一次说清。
    const retry = retry75Size(dims.width, dims.height);
    let retryPlan = planImport(retry.width, retry.height,
      { border: false, bits: 8, limitPixels: limit });
    // 75% 后仍可能高于用户档位（例如 48 MP ×0.75 = 27 MP > 标准 24 MP）：
    // 解码尺寸取「75% 再按档位收一次」的最终值，否则解码器仍会先解一大张。
    let retryWidth = retry.width;
    let retryHeight = retry.height;
    if (retryPlan.scaledTo !== undefined) {
      retryWidth = retryPlan.scaledTo.width;
      retryHeight = retryPlan.scaledTo.height;
    }
    // 再按引擎三条硬上限夹一次：fitPixelBudgetSize 两边向上取偶，按 45.4 MP 档
    // 12000×9000 的 75% = 9000×6750 会缩成 7780×5836 = 45,404,080，比 45,400,000
    // 多 4,080 像素。弹窗显示的是这个尺寸，若直接送解码一定被引擎拦下。
    // 夹完用最终尺寸重算计划；弹窗预估与「75% 是否可放行」都只认最终尺寸。
    const retryFit = clampToEngineSize(retryWidth, retryHeight);
    retryWidth = retryFit.width;
    retryHeight = retryFit.height;
    retryPlan = planImport(retryWidth, retryHeight,
      { border: false, bits: 8, limitPixels: limit });
    const gb = (plan.estPeakMiB / 1024).toFixed(1);
    const retryGb = (retryPlan.estPeakMiB / 1024).toFixed(1);
    const thresholdGb = (threshold / 1024).toFixed(1);
    const label = importLimitLabel(currentImportLimit());
    const engineNote = plan.exceededEngine ? '；已超过引擎单帧上限' : '';
    const message = `这张 ${dims.width}×${dims.height}，预计峰值 ${gb} GB。` +
      `当前上限：${label}（本机内存门槛 ${thresholdGb} GB${engineNote}）。` +
      `按 75% 导入为 ${retryWidth}×${retryHeight}，预计峰值 ${retryGb} GB。`;
    // 按钮按风险分档：
    // - 超引擎单帧上限：全尺寸必然 DEVICE_LOST，只给「按 75% / 取消」；
    // - 只是预计峰值越过本机内存门槛：用户仍可自愿按全尺寸继续（旧行为），
    //   只是默认建议降一档，不能替用户把能力收掉。
    let continueFull = false;
    let cancelled = false;
    if (plan.exceededEngine) {
      const choice = await this.getUIContext().getPromptAction().showDialog({
        title: '导入内存预告',
        message: message,
        buttons: [
          { text: '按 75% 导入', color: DARK.accentInk },
          { text: '取消', color: DARK.textSecondary }
        ]
      });
      // index 0 = 75%，其余（含取消/dismiss）都不进解码器。
      cancelled = choice.index !== 0;
    } else {
      const choice = await this.getUIContext().getPromptAction().showDialog({
        title: '导入内存预告',
        message: message,
        buttons: [
          { text: '继续导入', color: DARK.accentInk },
          { text: '按 75% 导入', color: DARK.textSecondary },
          { text: '取消', color: DARK.textSecondary }
        ]
      });
      // index 0 = 全尺寸继续，1 = 75%，2 / 其它 = 取消。
      if (choice.index === 0) {
        continueFull = true;
      } else if (choice.index !== 1) {
        cancelled = true;
      }
    }
    if (continueFull) {
      logImport(`budget continue-full ${dims.width}x${dims.height} ` +
        `est=${plan.estPeakMiB}MiB limit=${limit}`);
      return budgetGateResult(limit);
    }
    if (cancelled) {
      logImport(`budget cancelled by user ${dims.width}x${dims.height}`);
      return budgetGateResult(-1);
    }
    logImport(`budget retry75 ${dims.width}x${dims.height} -> ` +
      `${retryWidth}x${retryHeight} est=${retryPlan.estPeakMiB}MiB limit=${limit}`);
    // 放行判断只认最终尺寸（与弹窗展示的尺寸一致），不再看 75% 原始尺寸的
    // exceededEngine —— 那会把弹窗刚承诺的尺寸再拒一次。clampToEngineSize 已保证能过，
    // 这里按三条边界直接复核，防御未来改动。
    const retryExceeded = retryWidth > ENGINE_MAX_WIDTH || retryHeight > ENGINE_MAX_HEIGHT ||
      retryWidth * retryHeight > ENGINE_MAX_PIXELS;
    if (retryExceeded) {
      // 75% 后仍超引擎硬上限：绝不能送进解码器（DEVICE_LOST 护栏）。
      this.showImportNotice('按 75% 后仍超过引擎单帧上限，未导入');
      logImport(`budget reject75 ${retryWidth}x${retryHeight}`);
      return budgetGateResult(0);
    }
    return budgetGateResult(limit, retryWidth, retryHeight);
  }

  /**
   * 一个 URI → 一份可落盘的 `PreparedImage`。
   *
   * 16bit TIFF 与 RAW 家族走同一条路：拷进沙箱交给 native 解码器（TIFF 走 `tiff16_reader`，
   * RAW 走 LibRaw），拿回 token + 8bit 预览；其余格式仍走原来的 `prepareImage`（行为不变）。
   * RAW 落进这段时 `stageTiff` 会把后缀写成 `.tif`，但 `prepareTiff` 失败后会按内容回退到
   * `prepareRaw`（见 `services/imageService.ets` 的 tiff fallback），所以这里只需放行后缀。
   *
   * 整段包在 `beginTempWrite/endTempWrite` 里：这期间 cacheDir 里有文件正被读写，
   * 存储页的「临时文件」清理必须跳过（M5）。
   */
  private async decodeOne(uri: string, sourceUri: string = uri,
    maxPixels: number = importLimitPixels(currentImportLimit()),
    targetWidth: number = 0, targetHeight: number = 0): Promise<Imported> {
    const context = getContext(this) as common.UIAbilityContext;
    // 来源本身可能已经是 cacheDir 里的中转副本（文件选择器 / 分享都会先 stageIncoming）：
    // 那一份也要在落盘后删掉，否则每次导入都在缓存里留一张原图（M8）。
    const sourceTemp = isStagedCopy(context, uri) ? uri : '';
    beginTempWrite();
    try {
      // FR-20b：RAW 与 16bit TIFF 走同一条路——都要先拷进沙箱交给 native 解。
      if (!(this.isTiffUri(uri) || isLibRawName(uri))) {
        // G4：用户选了「按 75% 导入」时把目标尺寸交给解码器（sourceSize），
        // 避免先解全尺寸再缩；否则沿用原来的全尺寸解码 + 像素预算。
        const buffer = this.readPhoto(uri);
        const retry = targetWidth > 0 && targetHeight > 0;
        const prepared = retry
          ? await prepareImageAtSizeAsync(buffer, targetWidth, targetHeight, maxPixels)
          : await prepareImageAsync(buffer, 0, maxPixels);
        logImport(`decoded srcPx=${prepared.sourcePixels} out=${prepared.width}x${prepared.height} ` +
          `budget=${prepared.budgetPixels} downscaled=${prepared.downscaled} ` +
          `retry75=${retry ? 'yes' : 'no'}`);
        const exif = readSourceExif(uri);
        return {
          prepared: prepared, tifPath: '', temps: sourceTemp.length > 0 ? [sourceTemp] : [],
          sourceUri: sourceUri, sourceExif: sourceExifHasData(exif) ? exif : null
        };
      }
      const logPath = `${context.filesDir}/latent.log`;
      // 用时间戳当 tag：同一张图连续导入两次不会互相覆盖。
      const staged = stageTiff(context, uri, `${Date.now()}`);
      const temps: string[] = [];
      if (staged.length > 0) temps.push(staged);
      if (sourceTemp.length > 0) temps.push(sourceTemp);
      try {
        const prepared = await prepareTiff(context, staged, logPath, 'srgb', maxPixels);
        logImport(`decoded srcPx=${prepared.sourcePixels} out=${prepared.width}x${prepared.height} ` +
          `budget=${prepared.budgetPixels} downscaled=${prepared.downscaled} retry75=no`);
        // B1：token 交出去了，由 `createFrom` 的 finally 负责 dispose；这里只管中转副本。
        // TIFF/RAW 没有 JPEG APP1，`readSourceExif` 返回空对象 → 不写 sourceExif。
        const exif = readSourceExif(staged);
        return {
          prepared: prepared, tifPath: staged, temps: temps,
          sourceUri: sourceUri, sourceExif: sourceExifHasData(exif) ? exif : null
        };
      } catch (error) {
        // 解码（含 TIFF→RAW 回退）失败：这份副本没有第二次用途，立刻删。
        // v0.34.1 之前这里直接往外抛，`import_*.tif` 永远留在缓存里。
        this.discardTemps(temps);
        throw (error instanceof Error ? error : new Error(`${error}`));
      }
    } finally {
      endTempWrite();
    }
  }

  /** 删一批 cacheDir 中转文件（只删自家白名单，别的一概不碰）。 */
  private discardTemps(temps: string[]): void {
    const context = getContext(this) as common.UIAbilityContext;
    for (let i = 0; i < temps.length; i++) {
      discardStaged(context, temps[i]);
    }
  }

  /**
   * 落盘成项目，返回新项目 id。多张导入靠它逐张处理。
   *
   * B1（本轮最重的一条）：native 的 `g_prepared` 是一个**无界**的 map，每次
   * `prepareTiff`/`prepareRaw` 都往里放一份 144–288 MB 的线性缓冲，只有 `ReleasePrepared`
   * 才会 erase。v0.34.1 的导入路径**从不**调用 `disposePrepared`，导一张漏一张，
   * 连导三张就是 0.5–0.9 GB——直到进程被杀。
   * 所以这里把「还资源」放在 `finally`：成功、抛异常、到 50 张上限都走同一条回收路。
   * 落盘只需要 `prepared.rgba` 与 `tifPath`，`createProject` 返回时两者都已经进了项目目录。
   * 中转副本（`temps`）同理：项目建好了它就没用了，建失败更没用（M8）。
   */
  private async createFrom(prepared: PreparedImage, film: FilmStock,
    tifPath: string = '', temps: string[] = [],
    sourceUri: string = '', sourceExif: SourceExif | null = null): Promise<string> {
    // M6：这里是**所有**导入路径的唯一汇合点（相册多选/文件/分享/reopen）。
    // v0.34.1 的尺寸闸门只在「单张 RAW 文件选择器」那条路上（`pickRawDocument`），
    // 多选和分享进来的 8×8「假图」会直接当成正常项目落盘，且失败分支不释放 token、
    // 不删 `import_*.tif`（一次失败导入漏一份 144–288 MB 线性缓冲）。闸门下沉到这里，
    // 一处盖住四条路；且必须先于 `createProject`——落盘之后才发现荒谬，目录已经建好了。
    const shortSide = Math.min(prepared.width, prepared.height);
    if (shortSide < MIN_IMPORT_SIDE) {
      await disposePrepared(prepared);
      this.discardTemps(temps);
      throw new Error(`只解出 ${prepared.width}×${prepared.height}，不是有效画面`);
    }
    // v0.55.0：新项目的材料默认值与编辑器「重置」同源（`model/editorDefaults`）。
    const defaults: MaterialDefaults = materialDefaultsFor(film);
    const recipe: Recipe = {
      filmId: defaults.filmId,
      paperId: defaults.paperId,
      print: defaults.print,
      shoot: defaults.shoot,
      sourceWidth: prepared.width,
      sourceHeight: prepared.height,
      // 位深跟着配方走：打开项目时靠它决定要不要重新解 16bit 源。
      sourceBits: prepared.bits,
      // 源图拍摄参数与原始 uri：导出时优先写真值，老项目缺字段即 undefined。
      sourceUri: sourceUri.length > 0 ? sourceUri : undefined,
      sourceExif: sourceExif !== null ? sourceExif : undefined,
      // G9：只有 LibRaw 解出来的才写 RAW 标记；8bit / 16bit TIFF 保持旧配方形状。
      sourceRaw: prepared.rawSource === true ? true : undefined,
      rawWb: prepared.rawSource === true ? prepared.rawWb : undefined,
      createdAt: Date.now(),
      updatedAt: Date.now()
    };
    try {
      const meta = await this.store().createProject(prepared.rgba, prepared.width, prepared.height,
        recipe, tifPath);
      return meta.id;
    } finally {
      // 顺序无所谓：token 还给 native，副本从缓存里删掉。两个都是「用完即弃」。
      await disposePrepared(prepared);
      this.discardTemps(temps);
    }
  }

  /** 落盘成项目，然后**直接进编辑器**（导入不打断，不让用户先选胶片）。 */
  private async createWithFilm(film: FilmStock): Promise<void> {
    const buffer = this.pendingBuffer;
    if (buffer === null || this.creating) return;
    this.creating = true;
    this.filmSheetVisible = false;
    this.busy = true;
    const prepared: PreparedImage = {
      rgba: buffer,
      width: this.pendingWidth,
      height: this.pendingHeight,
      sourcePixels: this.pendingWidth * this.pendingHeight,
      budgetPixels: 0,
      downscaled: false,
      // 这条是首页「换胶片」的 8bit 缓冲，位深就是 8。
      bits: 8,
      nativeToken: '',
      dynamicRange: 'sdr8'
    };
    try {
      const id = await this.createFrom(prepared, film);
      this.clearPending();
      await this.reload();
      // 先跳转再提示：进编辑器后 toast 还挂在首页上就没意义了。
      this.openEditor(id);
    } catch (error) {
      const reason = error instanceof Error ? error : new Error(`${error}`);
      this.showToast(isProjectLimitError(reason) ? '已到 50 张上限，先删几张旧照片' : reason.message);
    } finally {
      this.busy = false;
      this.creating = false;
      this.drainQueued();
    }
  }

  private clearPending(): void {
    this.pendingBuffer = null;
    this.pendingWidth = 0;
    this.pendingHeight = 0;
  }

  // -------------------------------------------------------------------------
  // 外部入口：图库「分享」/ 文件管理器「打开方式」
  // -------------------------------------------------------------------------

  /**
   * EntryAbility 只把 uri 写进 AppStorage：窗口没起来时不能跳页，解码也不该发生在 Ability 里。
   * 取出后走与相册导入相同的落盘路径：`prepareImage`（普通图）/ `prepareRaw`（RAW）
   * → `createFrom` → `openEditor`。
   */
  private consumePendingImage(): void {
    const uri = AppStorage.get<string>(KEY_PENDING_IMAGE_URI);
    const first = uri === undefined ? '' : uri;
    // B3：EntryAbility 只往 AppStorage 写第一张，整批在 intentService 的模块级队列里
    // （`takePendingUris` 取走即清）。一批图片只处理一次，失败也不留在键里反复重试。
    const uris = takePendingUris(first);
    if (uris.length === 0) return;
    AppStorage.setOrCreate(KEY_PENDING_IMAGE_URI, '');
    AppStorage.setOrCreate(KEY_PENDING_IMAGE_SOURCE, '');
    this.importExternalBatch(uris);
  }

  /**
   * 外部入口（图库分享 / 文件管理器打开方式）的入口。
   *
   * B3：v0.34.1 只处理 `stream[0]`，而 `module.json5` 声明了 `maxFileSupported: 9`——
   * 用户选 9 张分享，另外 8 张静默丢掉。现在整批走同一条逐张落盘路径
   * （与相册多选 `pickAndCreate` 同构：解一张、落一张、下一张，不会同时持有 9 份 24MP）。
   */
  private async importExternalBatch(uris: string[]): Promise<void> {
    if (uris.length === 0) return;
    // 已有导入在跑：排队等这批结束，并发解码 24MP 会直接顶爆内存。
    if (this.busy || this.creating) {
      this.queuedUris = uris.slice(0, MAX_IMPORT);
      return;
    }
    const defaultFilm = findFilm(NONE_FILM_ID);
    if (defaultFilm === null) {
      this.showToast('默认胶片缺失');
      return;
    }
    this.busy = true;
    const multi = uris.length > 1;
    let created = 0;
    let firstId = '';
    let note = '';
    let failNote = '';
    // 用户在「大图内存预告」里点了取消：不是失败。
    let cancelled = false;
    this.ramCapped = 0;
    for (let i = 0; i < uris.length; i++) {
      this.busyLabel = multi ? `正在导入 ${i + 1}/${uris.length}` : '正在导入';
      const uri = uris[i];
      const context = getContext(this) as common.UIAbilityContext;
      const logPath = `${context.filesDir}/latent.log`;
      // 先把外部 uri 拷进 cacheDir 再读（见 imageService.stageIncoming 的理由）：
      // 分享/打开方式给的是一次性授权，解码 + 写项目这几步里它随时可能失效。
      const local = this.localizeIncoming(uri);
      // G4：外部打开/分享同样先过预算门，避免 45 MP 直接撞 DEVICE_LOST。
      let gate = budgetGateResult(importLimitPixels(currentImportLimit()));
      try {
        gate = await this.budgetGate(local, multi);
      } catch (error) {
        logImport(`budget gate failed msg=${error instanceof Error ? error.message : error}`);
      }
      if (gate.maxPixels < 0) {
        // 取消：`localizeIncoming` 拷进 cacheDir 的副本没有第二次用途，立刻删
        // （不是 staged 副本时 `discardStaged` 什么都不做）。
        cancelled = true;
        discardStaged(context, local);
        logImport('budget cancelled by user source=external');
        break;
      }
      if (gate.maxPixels === 0) {
        failNote = '超过引擎单帧上限，未导入';
        discardStaged(context, local);
        continue;
      }
      const maxPixels = gate.maxPixels;
      // `stageIncoming` 保留原后缀（`incoming_<ts>.<ext>`），所以 TIFF/RAW 能按名字分流；
      // RAW 不走 Image Kit（只能解出内嵌预览甚至 8×8），直接交给 LibRaw。
      const special = this.isTiffUri(local) || isLibRawName(local);
      const temps: string[] = isStagedCopy(context, local) ? [local] : [];
      try {
        const retry = !special && gate.targetWidth > 0 && gate.targetHeight > 0;
        const prepared: PreparedImage = special
          ? await prepareImported(context, local, logPath, 'srgb', maxPixels)
          : retry
            ? await prepareImageAtSizeAsync(this.readPhoto(local), gate.targetWidth,
              gate.targetHeight, maxPixels)
            : await prepareImageAsync(this.readPhoto(local), 0, maxPixels);
        logImport(`decoded srcPx=${prepared.sourcePixels} out=${prepared.width}x${prepared.height} ` +
          `budget=${prepared.budgetPixels} downscaled=${prepared.downscaled} ` +
          `retry75=${retry ? 'yes' : 'no'}`);
        const exif = readSourceExif(local);
        const id = await this.createFrom(prepared, defaultFilm, special ? local : '', temps,
          uri, sourceExifHasData(exif) ? exif : null);
        created += 1;
        if (firstId.length === 0) firstId = id;
        const localNote = prepared.scaledNote ?? '';
        if (localNote.length > 0 && note.length === 0) note = localNote;
      } catch (error) {
        const reason = error instanceof Error ? error : new Error(`${error}`);
        logImport(`external failed source=${multi ? 'batch' : 'single'} msg=${reason.message}`);
        // `createFrom` 的 finally 已经收拾过 token/副本；这里是「还没走到 createFrom」的失败
        // （拷贝失败 / prepare 抛错），副本得自己删。
        this.discardTemps(temps);
        if (isProjectLimitError(reason)) {
          failNote = '已到 50 张上限，先删几张旧照片';
          break;
        }
        if (failNote.length === 0) {
          // RAW 的失败文案已经是四类中的人话；其它格式仍用泛化文案（不去 expose 系统英文）。
          failNote = special && reason.message.length > 0 ? reason.message : '无法打开这张图片';
        }
      }
    }
    this.busy = false;
    this.busyLabel = '';
    if (created > 0) {
      await this.reload();
      if (note.length > 0) this.showImportNotice(note);
      if (!multi) {
        this.openEditor(firstId);
      } else {
        const bad = uris.length - created;
        // 多张分享同样不逐张弹窗：被本机内存压到 12 MP 的张数在这里说一次。
        const capNote = this.ramCapped > 0 ? `，${ramCapNote(this.ramCapped)}` : '';
        this.showToast((bad > 0 ? `已导入 ${created} 张，${bad} 张失败` : `已导入 ${created} 张`) + capNote);
      }
    } else if (cancelled) {
      // 用户自己点的取消：不提示「无法打开这张图片」。
      this.showToast('已取消导入');
    } else {
      this.showImportNotice(failNote.length > 0 ? failNote : '无法打开这张图片');
    }
    this.drainQueued();
  }

  /**
   * 外部 uri → 沙箱路径。已经是普通路径（无 scheme）时原样返回；拷贝失败也退回原 uri，
   * 让 `fs.openSync` 直读（API 12 起支持 file uri），不把一次 IO 失败变成「无法打开」。
   */
  private localizeIncoming(uri: string): string {
    if (uri.indexOf('://') < 0) return uri;
    const staged = stageIncoming(getContext(this) as common.UIAbilityContext, uri);
    if (staged.length > 0) {
      // 只记长度：uri 里是用户照片的目录名，日志不落路径。
      console.info(`[LATENT-WANT] staged ok into cacheDir len=${uri.length}`);
    }
    return staged.length > 0 ? staged : uri;
  }

  /** 当前导入结束后，把排队中的外部图片接着处理（只保留最后一批）。 */
  private drainQueued(): void {
    if (this.queuedUris.length === 0 || this.busy || this.creating) return;
    const next = this.queuedUris;
    this.queuedUris = [];
    this.importExternalBatch(next);
  }

  // -------------------------------------------------------------------------
  // 卡片动作：进编辑器 / 分享 / 存图库 / 删除
  // -------------------------------------------------------------------------

  private openEditor(id: string): void {
    if (this.actionVisible) return;
    const params: EditorRouteParams = { projectId: id };
    // 新手教程的触发信号：MainPage 在 onPageHide 里读它，判定「这次离开是为了进编辑器」。
    // 为什么不让 MainPage 去读 router.getState()：onPageHide 时路由栈可能还没切完（时序依赖），
    // 由发起方同步写一个标记最稳。
    AppStorage.setOrCreate<boolean>('tourEditorOpening', true);
    router.pushUrl({ url: 'pages/S2Editor', params: params }).catch((error: Error) => {
      this.showToast(`打开失败：${error.message}`);
    });
  }

  // -------------------------------------------------------------------------
  // 同组多帧对比选片（B 选片）
  // -------------------------------------------------------------------------

  /** 点卡片右下角徽标：把整组拼成 CompareItem[] 后开面板（缩略图只用 thumb.jpg）。 */
  private openCompare(id: string): void {
    if (this.batchLocked() || homeSel.active) return;
    const index = this.groupOfId.get(id);
    if (index === undefined) return;
    const group = this.groups[index];
    if (group.items.length < 2) return;
    const items: CompareItem[] = [];
    for (let i = 0; i < group.items.length; i++) {
      const item = group.items[i];
      const meta = this.metaById.get(item.id);
      if (meta === undefined) continue;
      items.push({
        id: meta.id,
        thumbPath: meta.thumbPath,
        shotAt: item.shotAt,
        importedAt: item.importedAt
      });
    }
    if (items.length < 2) return;
    this.compareItems = items;
    this.compareTitle = group.kind === 'shot'
      ? `同一次拍摄 · ${items.length} 张`
      : `同一小时导入 · ${items.length} 张`;
    this.compareVisible = true;
  }

  /** 面板里点选一格：关面板并进编辑器。 */
  private pickFromCompare(id: string): void {
    this.compareVisible = false;
    this.openEditor(id);
  }

  /**
   * 面板里长按一格：关面板，走现有删除二次确认（`actionSheet` 的 `confirmDelete` 分支）。
   * 延迟 260ms 再开动作面板：两张 `bindSheet` 同一帧切换会互相抢窗口（批量结果页同款问题）。
   */
  private deleteFromCompare(id: string): void {
    const meta = this.metaById.get(id);
    this.compareVisible = false;
    if (meta === undefined) return;
    if (this.compareTimer >= 0) clearTimeout(this.compareTimer);
    this.compareTimer = setTimeout(() => {
      this.compareTimer = -1;
      this.actionTarget = meta;
      this.confirmDelete = true;
      this.actionVisible = true;
    }, 260);
  }

  /** 分享的是 `preview.jpg`（最近一次成片）；没导出过就没有可分享的东西。 */
  private async share(): Promise<void> {
    const target = this.actionTarget;
    this.actionVisible = false;
    if (target === null) return;
    if (target.previewPath.length === 0) {
      this.showToast('先在编辑器里导出一次');
      return;
    }
    try {
      const record: systemShare.SharedRecord = {
        utd: 'general.jpeg',
        uri: fileUri.getUriFromPath(target.previewPath),
        title: `潜影 · ${this.filmLabel(target)}`
      };
      const controller = new systemShare.ShareController(new systemShare.SharedData(record));
      await controller.show(getContext(this) as common.UIAbilityContext, {
        selectionMode: systemShare.SelectionMode.SINGLE,
        previewMode: systemShare.SharePreviewMode.DEFAULT
      });
    } catch (error) {
      this.showToast('分享失败');
    }
  }

  private async saveToGallery(): Promise<void> {
    const target = this.actionTarget;
    this.actionVisible = false;
    if (target === null) return;
    if (target.previewPath.length === 0) {
      this.showToast('先在编辑器里导出一次');
      return;
    }
    this.busy = true;
    let message = '';
    try {
      message = await saveImageFileToGallery(
        getContext(this) as common.UIAbilityContext,
        target.previewPath,
        `潜影 ${this.dateLabel(target.updatedAt)}`,
        this.logPath);
    } catch (error) {
      // H6：保存失败也必须把 busy 放掉，否则首页整页被遮罩挡住。
      message = error instanceof Error ? error.message : '保存失败';
    } finally {
      this.busy = false;
    }
    this.showToast(message.length === 0 ? '已保存到图库' : message);
  }

  /** 删除二次确认：在 sheet 内部就地切换，不用系统 dialog（系统 dialog 在此页面真机上不弹）。 */
  private askDelete(): void {
    this.confirmDelete = true;
  }

  private async removeProject(id: string): Promise<void> {
    try {
      await this.store().deleteProject(id);
      await this.reload();
      this.showToast('已删除');
    } catch (error) {
      this.showToast(error instanceof Error ? error.message : '删除失败');
    }
  }

  // -------------------------------------------------------------------------
  // 文案
  // -------------------------------------------------------------------------

  /**
   * 卡片图口径（FR-166）：
   * - 卡片图 = 导入时按源图缩的 `thumb.jpg`，**不反映配方**。批量套配方只写 `recipe.json`，
   *   不会重生成 `thumb.jpg`（v0.49.1 的缩略图重生成调用点已随批量套配方的旧入口一起删除，v0.56.0）。
   * - 导出成功后 `EditorVM` 调 `projectStore#savePreview` 更新 `preview.jpg`；只有 `thumbPath`
   *   为空（老项目 / 缩略图缺失）时，这里才回落到 `previewPath`。
   *
   * 列表卡片统一用 480 长边的 thumb.jpg（≈0.7MB/张），不再优先 preview.jpg（1600 长边 ≈7.7MB/张）。
   * 为什么够清晰：4 列时单卡最宽 ~90vp ≈300px（3.5 倍屏），480 长边已经绰绰有余；
   * 配合 .syncLoad(false) 由解码线程异步出图，首屏不再被解码卡住。
   * 注意：不要拿 thumb.jpg 的 480 长边原尺寸解码——50 张 × 675 kB ≈27 MB Graph 是项目库
   * 50 上限的已知瓶颈；`card()` 里的 `.sourceSize(cardDecodeEdge())` 按真实列宽出图，不能删。
   */
  private cardImage(meta: ProjectMeta): string {
    const path = meta.thumbPath.length > 0 ? meta.thumbPath : meta.previewPath;
    return fileUri.getUriFromPath(path);
  }

  private filmLabel(meta: ProjectMeta): string {
    const film = findFilm(meta.filmId);
    return film !== null ? film.name : meta.filmId;
  }

  private dateLabel(ts: number): string {
    const date = new Date(ts);
    const month = date.getMonth() + 1;
    const day = date.getDate();
    const mm = month < 10 ? `0${month}` : `${month}`;
    const dd = day < 10 ? `0${day}` : `${day}`;
    return `${mm}-${dd}`;
  }

  // -------------------------------------------------------------------------
  // 视图
  // -------------------------------------------------------------------------

  @Builder
  emptyState() {
    Column({ space: SPACE.s }) {
      Text('还没有照片')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.sectionSize)
        .fontColor(DARK.textPrimary)
      Text('导入一张，开始显影')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.captionSize)
        .fontColor(DARK.textTertiary)
      // 描边而不是实心：整屏唯一的饱和色块应该留给照片，不留给我们自己的按钮。
      Button('导入照片')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.bodySize)
        .fontColor(DARK.accentInk)
        .backgroundColor(Color.Transparent)
        // ★ Button 的 border 不带 radius 会把圆角重置成 0 —— v0.59.4 统一补 radius。
        .border({ width: 1, color: DARK.accentInk, radius: RADIUS.control })
        .borderRadius(RADIUS.control)
        .height(44)
        .padding({ left: SPACE.xl, right: SPACE.xl })
        .margin({ top: SPACE.m })
        .onClick(() => {
          this.openImportSheet();
        })

      // 示例照片：第一次打开、手里还没有图时也能立刻看到显影效果。
      // 素材 CC0 1.0（可商用、免署名），来源与核对见《86-内置样张与版权》。
      Row({ space: SPACE.m }) {
        Image($rawfile('sample/default_scene_thumb.jpg'))
          .width(56)
          .height(56)
          .objectFit(ImageFit.Cover)
          .borderRadius(RADIUS.card)
          .draggable(false)
          .accessibilityText('示例照片缩略图')
        Column({ space: 2 }) {
          Text('用示例照片试试')
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.bodySize)
            .fontColor(DARK.textPrimary)
          Text('CC0 免费素材，可商用')
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.microSize)
            .fontColor(DARK.textTertiary)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        // chevron 是窄字形，必须包 ≥16vp 容器（AGENTS §1.1）。
        // 审核驳回修复：只包容器时审核量到的是 SymbolGlyph 自身 bounds（14fp → 7×14vp），
        // 因此图标本身也显式给 16×16，字号提到 18fp（实宽 ≥9vp）。
        Stack() {
          SymbolGlyph($r('sys.symbol.chevron_right'))
            .fontSize(18)
            .width(16)
            .height(16)
            .fontColor([DARK.textTertiary])
        }
        .width(16)
        .height(16)
        .alignContent(Alignment.Center)
      }
      .width(300)
      .constraintSize({ maxWidth: '90%' })
      .padding({ left: SPACE.m, right: SPACE.m, top: SPACE.s, bottom: SPACE.s })
      .borderRadius(RADIUS.card)
      .border({ width: 1, color: DARK.lineSubtle })
      .backgroundColor(DARK.bgSurface)
      // 整张卡可点，高 >= 44：热区达标（AGENTS §1.2）。
      .height(72)
      .margin({ top: SPACE.s })
      .onAreaChange((_old: Area, now: Area) => {
        const w = Number(now.width);
        const h = Number(now.height);
        const gx = Number(now.globalPosition.x);
        const gy = Number(now.globalPosition.y);
        if (Number.isFinite(w) && Number.isFinite(h) && w > 0 && h > 0) {
          this.sampleRect = new TourRect(gx, gy, w, h);
        }
      })
      .onClick(() => {
        this.openBundledSample();
      })
      .accessibilityText('用示例照片试试，CC0 免费素材，可商用')
    }
    .width('100%')
    // 直接挂在 HdsNavigation 下面（见 build），父级不再是给了高度的 Column，所以撑满自己。
    .height('100%')
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  card(meta: ProjectMeta) {
    Stack({ alignContent: Alignment.TopStart }) {
      // 5 列后单格只有 ~60vp，文字放不下也不可读：卡片只留图，胶片名去编辑器顶栏看。
      Image(this.cardImage(meta))
        .width('100%')
        .aspectRatio(1)
        .objectFit(ImageFit.Cover)
        // 解码尺寸按住列宽，不用 thumb 的 480 长边：实测 480×360×4 ≈675 kB/张，
        // 50 张就是 27 MB Graph，而卡片只显示 268×268。
        .sourceSize({ width: this.cardDecodeEdge(), height: this.cardDecodeEdge() })
        // 为什么异步：50 张卡同时同步解码会把首帧按住 1s 以上；异步解码只影响出图时机，不影响尺寸。
        .syncLoad(false)
        .borderRadius(RADIUS.card)
        .backgroundColor(DARK.bgSurface)
        .draggable(false)
        .onClick(() => {
          if (this.batchLocked()) return;
          // 多选态里点卡片 = 切换选中，不再进编辑器（v0.29.0）。
          if (homeSel.active) {
            this.toggleSelect(meta.id);
          } else {
            this.openEditor(meta.id);
          }
        })
        .gesture(
          LongPressGesture({ repeat: false, duration: LONG_PRESS_MS })
            .onAction(() => {
              if (this.batchLocked()) return;
              // 多选态下长按不再弹动作面板，否则两套删除入口会打架。
              if (homeSel.active) return;
              this.actionTarget = meta;
              this.confirmDelete = false;
              this.actionVisible = true;
            })
        )

      // 多选覆盖层（着色 + 勾圈）常挂，内部靠 `homeSel` 自己显隐，见 CardSelectLayer。
      CardSelectLayer({ cardId: meta.id })

      // 同组 ≥2 张时在右下角给一个徽标（如 ×3）：热区 44×44（AGENTS §1.2），
      // 视觉只是一颗 22vp 的药丸。绝对定位到卡片右下角，不覆盖整张图，
      // 所以点徽标进对比、点其它地方仍进编辑器/多选。
      if (this.groupCount(meta.id) >= 2) {
        Stack({ alignContent: Alignment.BottomEnd }) {
          Text(`×${this.groupCount(meta.id)}`)
            .fontFamily(FONT_TABULAR)
            .fontSize(TYPE.microSize)
            .fontColor(DARK.overlayText) // token-exempt: 同组张数徽标压在照片上
            .height(22)
            .padding({ left: 7, right: 7 })
            .borderRadius(11)
            .backgroundColor(DARK.overlay)
            .border({ width: 1, color: glassBorderColor('capsule') })
        }
        .width(44)
        .height(44)
        .position({ x: '100%', y: '100%' })
        .markAnchor({ x: '100%', y: '100%' })
        .offset({ x: -2, y: -2 })
        .onClick(() => {
          this.openCompare(meta.id);
        })
        .accessibilityText(`同组 ${this.groupCount(meta.id)} 张，打开对比选片`)
      }
    }
    .width('100%')
    // 为什么必须给 Stack 定高：外层 Column 被行高撑满，覆盖层的 height('100%') 会跟着撑成整列，
    // 选中时着色块一路铺到屏幕底部（实测 360→2758px）。锁定 1:1 后覆盖层只盖住图片本身。
    .aspectRatio(1)
  }

  // ---- 行式网格 ---------------------------------------------------------------
  // 为什么不用 Grid：`HdsNavigation` 的沉浸材质只认「直接子节点是滚动容器」的结构，
  // 而 Grid 一旦直接挂在 Navigation 下，玻璃条的让位距离就没处放（Grid 没有 contentStartOffset，
  // 在 Scroll 里又必须显式给高度）。所以改成 Scroll(直接子节点) + 每行 4 格的 Row：
  // 列宽稳定为 1fr、行高由 aspectRatio(1) 决定，视觉与原来的 Grid 一致。

  /**
   * 列数 = 满足「单卡宽 ≥ HOME_CARD_MIN_W」的最大列数（单卡宽落在 [76, 84) vp）。
   * 360vp：内容宽 328 → floor((328+8)/84) = 4 列，单卡 76vp（与改前完全一致）；
   * 720vp：内容宽 688 → floor((688+8)/84) = 8 列，单卡 79vp（改前是 4 列 / 166vp）。
   */
  private calcColumns(width: number): number {
    const content = width - 2 * SPACE.pageH;
    if (!Number.isFinite(content) || content <= 0) return this.columns;
    return Math.max(4, Math.floor((content + SPACE.s) / (HOME_CARD_MIN_W + SPACE.s)));
  }

  /**
   * 卡片解码边长（vp）：按真实列宽算，而不是按 thumb 的 480 长边整张解码。
   * 420vp 宽的屏上单卡 ≈91vp；480×360 解码后的像素面积是显示尺寸的 2.4 倍。
   * 宽度还没测到时退回 HOME_CARD_MIN_W + SPACE.s（=84vp），比实际略小，只会更省。
   */
  private cardDecodeEdge(): number {
    const cols = this.columns;
    const w = this.scrollW;
    if (!Number.isFinite(w) || w <= 0 || cols <= 0) return HOME_CARD_MIN_W + SPACE.s;
    const content = w - 2 * SPACE.pageH;
    const edge = (content - (cols - 1) * SPACE.s) / cols;
    return Number.isFinite(edge) && edge > 0 ? Math.ceil(edge) : HOME_CARD_MIN_W + SPACE.s;
  }

  /** 每 this.columns 张一行。 */
  private rowChunks(): ProjectMeta[][] {
    const out: ProjectMeta[][] = [];
    for (let i = 0; i < this.projects.length; i += this.columns) {
      out.push(this.projects.slice(i, i + this.columns));
    }
    return out;
  }

  /** 末行不足 this.columns 张时的空槽下标：补空位而不是把卡片拉宽。 */
  private fillers(count: number): number[] {
    const out: number[] = [];
    for (let i = count; i < this.columns; i++) {
      out.push(i);
    }
    return out;
  }

  @Builder
  gridRows() {
    Column({ space: SPACE.s }) {
      // 为什么是 LazyForEach：Scroll 里的 ForEach 会把所有行（=所有 Image）一次挂上并解码。
      // 行数据源用 onDataReloaded 通知，行键 = 整行 id，删中间一项只重建真正变了的那几行。
      LazyForEach(this.rowSource, (chunk: ProjectMeta[]) => {
        Row({ space: SPACE.s }) {
          ForEach(chunk, (meta: ProjectMeta) => {
            Column() {
              this.card(meta)
            }
            .layoutWeight(1)
          }, (meta: ProjectMeta) => `${meta.id}-${meta.updatedAt}-g${this.groupCount(meta.id)}`)
          ForEach(this.fillers(chunk.length), (slot: number) => {
            Column().layoutWeight(1)
          }, (slot: number) => `fill-${slot}`)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
      }, (chunk: ProjectMeta[]) => {
        // 行键必须带上组大小：分组变化（导入第 5 张）时卡片 id/updatedAt 都不变，
        // 只拼 id 会让 LazyForEach 复用旧行，右下角徽标停留在 ×4（实测）。
        let key = RowDataSource.keyOf(chunk);
        for (let i = 0; i < chunk.length; i++) {
          key += `g${this.groupCount(chunk[i].id)};`;
        }
        return key;
      })
    }
    .width('100%')
  }

  /** 多选态底部操作条：批量套配方 / 导出 / 删除（删除仍走二次确认）。 */
  @Builder
  bulkActionBar() {
    Row({ space: SPACE.s }) {
      Button('批量套配方')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.captionSize)
        .fontColor(DARK.accentInk)
        .backgroundColor(DARK.bgRaised)
        .borderRadius(RADIUS.control)
        .height(44)
        .layoutWeight(1)
        .enabled(!this.batchLocked())
        .onClick(() => {
          this.openPresetPicker();
        })
      Button('导出')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.captionSize)
        .fontColor(DARK.onAccent)
        .backgroundColor(DARK.accent)
        .borderRadius(RADIUS.control)
        .height(44)
        .layoutWeight(1)
        .enabled(!this.batchLocked())
        .onClick(() => {
          this.openQualityPicker();
        })
      Button('删除')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.captionSize)
        .fontColor(TRASH_RED)
        .backgroundColor(DARK.bgRaised)
        .borderRadius(RADIUS.control)
        .height(44)
        .layoutWeight(1)
        .enabled(!this.batchLocked())
        .onClick(() => {
          this.confirmBulk = true;
        })
    }
    .width('100%')
    .padding(SPACE.s)
    .backgroundColor(DARK.bgSurface)
    .borderRadius(RADIUS.card)
    .border({ width: 1, color: DARK.lineSubtle })
    .margin({ left: SPACE.pageH, right: SPACE.pageH, bottom: 96 })
  }

  /** 同组多帧对比选片面板（B 选片，2 格 / 4 格）。 */
  @Builder
  compareSheet() {
    CompareSelectSheet({
      items: this.compareItems,
      title: this.compareTitle,
      onPick: (id: string): void => {
        this.pickFromCompare(id);
      },
      onDelete: (id: string): void => {
        this.deleteFromCompare(id);
      },
      onClose: (): void => {
        this.compareVisible = false;
      }
    })
  }

  /** 配方 / 画质共用一个 sheet 宿主，靠 batchMode 切换内容；结果页有独立锚点。 */
  @Builder
  batchSheet() {
    if (this.batchMode === 'preset') {
      BatchSheet({
        official: this.officialPresetList,
        presets: this.presetList,
        count: homeSel.ids.length,
        loading: this.presetLoading,
        onStart: (id: string, official: boolean): void => {
          this.startPresetBatch(id, official);
        },
        onClose: (): void => {
          this.closeBatchSheet();
        }
      })
    } else {
      this.qualitySheet()
    }
  }

  @Builder
  qualitySheet() {
    Column({ space: SPACE.s }) {
      Text(`导出 ${homeSel.ids.length} 张`)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.sectionSize)
        .fontColor(DARK.textPrimary)
        .width('100%')
        .padding({ bottom: SPACE.xs })
      this.qualityRow('完整画质', '按项目原尺寸显影，最慢、文件最大', 'full')
      this.qualityRow('预览画质', '长边约 1600，先看效果', 'preview')
      Row() {
        Text('取消')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.bodySize)
          .fontColor(DARK.textSecondary)
          .height(44)
          .padding({ left: SPACE.l, right: SPACE.l })
          .textAlign(TextAlign.Center)
          .responseRegion({ x: 0, y: 0, width: '100%', height: '100%' })
          .onClick(() => {
            this.closeBatchSheet();
          })
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .margin({ top: SPACE.s })
    }
    .width('100%')
    .padding({ left: SPACE.l, right: SPACE.l, top: SPACE.m, bottom: SPACE.l })
  }

  @Builder
  qualityRow(title: string, subtitle: string, quality: 'full' | 'preview') {
    Column({ space: 2 }) {
      Text(title)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.bodySize)
        .fontColor(DARK.textPrimary)
        .width('100%')
      Text(subtitle)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textTertiary)
        .width('100%')
    }
    .width('100%')
    .height(60)
    .padding({ left: SPACE.m, right: SPACE.m })
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Start)
    .backgroundColor(DARK.bgRaised)
    .borderRadius(RADIUS.control)
    .onClick(() => {
      this.startBatch(quality);
    })
  }

  @Builder
  batchResultSheet() {
    Column({ space: SPACE.s }) {
      Text(batchSummary(this.batchOk, this.batchFailures.length))
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.sectionSize)
        .fontColor(DARK.textPrimary)
        .width('100%')
      if (this.batchCancelled) {
        Text(`已完成 ${this.batchOk + this.batchFailures.length} 张，已取消`)
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.warnText)
          .width('100%')
      }
      Text(this.batchCancelled && this.batchOk === 0
        ? '已取消保存（未写入任何文件）'
        : `已由你选择位置保存 ${this.batchOk} 张`)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(this.batchCancelled ? DARK.warnText : DARK.textTertiary)
        .width('100%')
      if (this.batchNotes.length > 0) {
        Text('说明')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.textSecondary)
          .width('100%')
          .margin({ top: SPACE.xs })
        ForEach(this.batchNotes, (note: string) => {
          Text(note)
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.microSize)
            .fontColor(DARK.textTertiary)
            .width('100%')
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }, (note: string) => note)
      }
      if (this.batchFailures.length > 0) {
        Text('失败清单')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.textSecondary)
          .width('100%')
          .margin({ top: SPACE.xs })
        Scroll() {
          Column({ space: SPACE.xs }) {
            ForEach(this.batchFailures, (item: BatchFailure) => {
              Column({ space: 2 }) {
                Text(item.name)
                  .fontFamily(FONT_FAMILY)
                  .fontSize(TYPE.captionSize)
                  .fontColor(DARK.textPrimary)
                  .width('100%')
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(item.reason)
                  .fontFamily(FONT_FAMILY)
                  .fontSize(TYPE.microSize)
                  .fontColor(DARK.warnText)
                  .width('100%')
                  .maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .width('100%')
              .padding({ top: SPACE.xs, bottom: SPACE.xs })
            }, (item: BatchFailure) => `${item.id}-${item.reason}`)
          }
          .width('100%')
        }
        .width('100%')
        .constraintSize({ maxHeight: 220 })
        .scrollBar(BarState.Off)
      }
      Button('完成')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.bodySize)
        .fontColor(DARK.onAccent)
        .backgroundColor(DARK.accent)
        .borderRadius(RADIUS.control)
        .height(48)
        .width('100%')
        .margin({ top: SPACE.s })
        .onClick(() => {
          // v0.48.2 B1：结果页锚点是 batchResultVisible，不是 batchSheetVisible；
          // 这里必须关它并复位结果状态，否则「完成」看起来毫无反应。
          // v0.48.3 B1：关闭时同时退出多选态（底部条 / 顶栏按钮组 / 卡片勾圈一起复位）。
          this.closeBatchResult();
        })
    }
    .width('100%')
    .padding({ left: SPACE.l, right: SPACE.l, top: SPACE.m, bottom: SPACE.l })
  }

  /** 显影/导出进度浮层：全屏吃触摸，防止重复触发。 */
  @Builder
  batchProgressOverlay() {
    Column({ space: SPACE.m }) {
      LoadingProgress()
        .width(32)
        .height(32)
        .color(DARK.accent)
      Text(`${batchProgressText(this.batchIndex, this.batchTotal)} · ${batchPhaseLabel(this.batchPhase)}`)
        .fontFamily(FONT_TABULAR)
        .fontSize(TYPE.sectionSize)
        .fontColor(DARK.overlayText)
      Text(this.batchName.length > 0 ? this.batchName : '准备中')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.bodySize)
        .fontColor(DARK.overlayTextDim)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Button(this.batchCancelling ? '正在完成当前项…' : '取消')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.bodySize)
        .fontColor(DARK.textPrimary)
        .backgroundColor(DARK.bgRaised)
        // ★ Button 的 border 不带 radius 会把圆角重置成 0 —— v0.59.4 统一补 radius。
        .border({ width: 1, color: DARK.lineStrong, radius: RADIUS.control })
        .borderRadius(RADIUS.control)
        .height(44)
        .padding({ left: SPACE.xl, right: SPACE.xl })
        .margin({ top: SPACE.m })
        .enabled(!this.batchCancelling)
        .onClick(() => {
          this.cancelBatch();
        })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor(DARK.overlay)
  }

  /** 批量删除的二次确认（先删列表项/缩略图，再统一 reload，见 deleteSelected）。 */
  @Builder
  bulkConfirmSheet() {
    Column({ space: SPACE.m }) {
      Text(`删除 ${homeSel.ids.length} 张照片？`)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.sectionSize)
        .fontColor(DARK.textPrimary)
        .width('100%')
      Text('原图、缩略图、配方和成片会一起删掉，不能恢复。')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.captionSize)
        .fontColor(DARK.textTertiary)
        .width('100%')
      Row({ space: SPACE.s }) {
        Button('取消')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.bodySize)
          .fontColor(DARK.textPrimary)
          .backgroundColor(DARK.bgRaised)
          .borderRadius(RADIUS.control)
          .height(48)
          .layoutWeight(1)
          .onClick(() => {
            this.confirmBulk = false;
          })
        Button(this.bulkBusy ? '删除中…' : '删除')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.bodySize)
          .fontColor(DARK.textPrimary)
          .backgroundColor(DARK.warn)
          .borderRadius(RADIUS.control)
          .height(48)
          .layoutWeight(1)
          .enabled(!this.bulkBusy)
          .onClick(() => {
            this.deleteSelected();
          })
      }
      .width('100%')
      .margin({ top: SPACE.s })
    }
    .width('100%')
    .padding({ left: SPACE.l, right: SPACE.l, top: SPACE.m, bottom: SPACE.xl })
  }

  @Builder
  actionSheet() {
    Column({ space: SPACE.s }) {
      if (this.confirmDelete) {
        this.deleteConfirm()
      } else {
        this.actionList()
      }
    }
    .width('100%')
    .padding({ left: SPACE.l, right: SPACE.l, top: SPACE.m, bottom: SPACE.xl })
  }

  @Builder
  deleteConfirm() {
    Column({ space: SPACE.m }) {
      Text('删除这张照片？')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.sectionSize)
        .fontColor(DARK.textPrimary)
        .width('100%')
      Text('原图、缩略图、配方和成片会一起删掉，不能恢复。')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.captionSize)
        .fontColor(DARK.textSecondary)
        .width('100%')
      Row({ space: SPACE.m }) {
        Row() {
          Text('取消')
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.bodySize)
            .fontColor(DARK.textPrimary)
        }
        .layoutWeight(1)
        .height(48)
        .justifyContent(FlexAlign.Center)
        .borderRadius(RADIUS.control)
        .backgroundColor(DARK.bgRaised)
        .onClick(() => {
          this.confirmDelete = false;
        })

        Row() {
          Text('删除')
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.bodySize)
            .fontColor(DARK.warnText)
        }
        .layoutWeight(1)
        .height(48)
        .justifyContent(FlexAlign.Center)
        .borderRadius(RADIUS.control)
        .backgroundColor(DARK.bgRaised)
        .onClick(() => {
          const target = this.actionTarget;
          this.confirmDelete = false;
          this.actionVisible = false;
          if (target !== null) {
            this.removeProject(target.id);
          }
        })
      }
      .width('100%')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  actionList() {
    Column({ space: SPACE.s }) {
      Text(this.actionTarget !== null ? this.filmLabel(this.actionTarget) : '')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.captionSize)
        .fontColor(DARK.textTertiary)
        .width('100%')
        .padding({ left: SPACE.s, bottom: SPACE.s })

      Row() {
        Text('分享')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.bodySize)
          .fontColor(DARK.textPrimary)
      }
      .width('100%')
      .height(52)
      .padding({ left: SPACE.m, right: SPACE.m })
      .borderRadius(RADIUS.control)
      .onClick(() => {
        this.share();
      })

      // 这里以前是普通 Row.onClick：没有临时授权，createAsset 在真机上必报 201（2026-11-04 审查发现）。
      // 图库写入只认安全控件的一次性授权，所以必须是 SaveButton，且必须在它的点击回调里立刻建资产。
      SaveButton({ icon: SaveIconStyle.FULL_FILLED, text: SaveDescription.SAVE, buttonType: ButtonType.Normal })
        .width('100%')
        .height(52)
        .backgroundColor(Color.Transparent)
        .fontColor(DARK.textPrimary)
        .onClick(async (event: ClickEvent, result: SaveButtonOnClickResult) => {
          if (result !== SaveButtonOnClickResult.SUCCESS) {
            this.showToast('图库授权失败');
            return;
          }
          await this.saveToGallery();
        })

      Divider()
        .color(DARK.lineSubtle)

      Row() {
        Text('删除')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.bodySize)
          .fontColor(DARK.warnText)
      }
      .width('100%')
      .height(52)
      .padding({ left: SPACE.m, right: SPACE.m })
      .borderRadius(RADIUS.control)
      .onClick(() => {
        this.askDelete();
      })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  /** 极简选胶片：全部已开放胶片（v0.16.0 = 27），不做可用性过滤（过滤在编辑器里做）。 */
  @Builder
  filmSheet() {
    Column({ space: SPACE.xs }) {
      Text('选胶片')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.sectionSize)
        .fontColor(DARK.textPrimary)
        .width('100%')
        .padding({ left: SPACE.s, bottom: SPACE.s })

      // 为什么套 Scroll：v0.15.x 只有 6 行（6×56=336 < sheet 高度 460），换成 27 行后
      // 固定高度 460 的 sheet 会把后面 21 支直接裁掉——不滚动才是真“选不到”。
      Scroll() {
        Column({ space: SPACE.xs }) {
      ForEach(openFilms(), (film: FilmStock) => {
        Row() {
          Column({ space: 2 }) {
            Text(film.name)
              .fontFamily(FONT_FAMILY)
              .fontSize(TYPE.bodySize)
              .fontColor(DARK.textPrimary)
            Text(`${film.brand} · ${film.kindLabel} · ISO ${film.iso}`)
              .fontFamily(FONT_FAMILY)
              .fontSize(TYPE.microSize)
              .fontColor(DARK.textTertiary)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          if (film.id === NONE_FILM_ID) {
            Text('常用')
              .fontSize(TYPE.microSize)
              .fontColor(DARK.accentInk)
          }
        }
        .width('100%')
        .height(56)
        .padding({ left: SPACE.m, right: SPACE.m })
        .borderRadius(RADIUS.control)
        .onClick(() => {
          this.createWithFilm(film);
        })
      }, (film: FilmStock) => film.id)
        }
        .width('100%')
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      // 审核第 2 条：选胶片抽屉滑到列表尾要有回弹。
      .edgeEffect(EdgeEffect.Spring)
      .width('100%')
      .align(Alignment.Top)
    }
    .width('100%')
    .padding({ left: SPACE.l, right: SPACE.l, top: SPACE.m, bottom: SPACE.l })
  }

  /**
   * 导入来源的一行（v0.32.0）。上次用过的那条：图标与标题染 accent、底色用 accentGhost、
   * 右侧多一个「上次」。为什么不直接跳转上次来源：用户没说 « 记住 »，只要求 « 能选 »。
   */
  @Builder
  sourceRow(source: ImportSource, icon: Resource, title: string, desc: string) {
    Row({ space: SPACE.m }) {
      SymbolGlyph(icon)
        .fontSize(22)
        .fontColor([this.lastImportSource === source ? DARK.accentInk : DARK.textSecondary])
      Column({ space: 2 }) {
        Text(title)
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.bodySize)
          .fontColor(this.lastImportSource === source ? DARK.accentInk : DARK.textPrimary)
        Text(desc)
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (this.lastImportSource === source) {
        Text('上次')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.accentInk)
      }
    }
    .width('100%')
    .height(64)
    .padding({ left: SPACE.m, right: SPACE.m })
    .borderRadius(RADIUS.control)
    .backgroundColor(this.lastImportSource === source ? DARK.accentGhost : Color.Transparent)
    .onClick(() => {
      this.chooseImportSource(source);
    })
    .accessibilityText(title)
  }

  /**
   * RAW / 16bit TIFF 入口（v0.32.1 从「长按 ＋」搬到这里）。
   *
   * 导入钮进了 HDS 的 `content.menu` 之后只有单击（菜单项没有手势字段），
   * 所以 RAW 变成导入面板的第三行：功能不丢，路径多一步。
   * 不进 `sourceRow`：`ImportSource` 只有 'gallery' | 'files'（imageService.ets:528），
   * RAW 走的是另一套 picker，也不该覆盖「上次来源」的高亮。
   */
  @Builder
  rawSourceRow() {
    Row({ space: SPACE.m }) {
      SymbolGlyph($r('sys.symbol.camera'))
        .fontSize(22)
        .fontColor([DARK.textSecondary])
      Column({ space: 2 }) {
        Text('相机原始格式')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.bodySize)
          .fontColor(DARK.textPrimary)
        Text('DNG / CR2 / NEF / ARW · 16bit TIFF · 单张')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .height(64)
    .padding({ left: SPACE.m, right: SPACE.m })
    .borderRadius(RADIUS.control)
    .onClick(() => {
      // 和 chooseImportSource 一样：只记下选择、关面板，`onDisappear` 再拉 picker。
      this.pendingSource = 'raw';
      this.importSheetVisible = false;
    })
    .accessibilityText('从相机原始格式导入，单张')
  }

  /** 导入来源面板（v0.32.0 两行 → v0.32.1 加第三行 RAW）。 */
  @Builder
  importSourceSheet() {
    Column({ space: SPACE.xs }) {
      Text('导入照片')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.sectionSize)
        .fontColor(DARK.textPrimary)
        .width('100%')
        .padding({ left: SPACE.s, bottom: SPACE.s })

      this.sourceRow('gallery', $r('sys.symbol.square_grid_2x2'), '从图库',
        '相册里选，最多 9 张')
      this.sourceRow('files', $r('sys.symbol.folder'), '从文件',
        '文件管理里选 · JPG / PNG / HEIC / DNG / TIFF')
      this.rawSourceRow()
    }
    .width('100%')
    .padding({ left: SPACE.l, right: SPACE.l, top: SPACE.m, bottom: SPACE.l })
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      // 一个组件只能挂一张 `bindSheet`（旧 `fab()` 的注释里记过），导入流程有三张面板，
      // 所以摊到三个宿主上：
      //   · 本层容器 Stack → 导入来源面板（点 ＋ 弹）
      //   · HdsNavigation → 选胶片面板（导入完成后弹）
      //   · 下面的零尺寸 Row 锚点 → 多选删除的二次确认
      Stack() {
        // 页头整块搬进液态玻璃条：官方沉浸材质只挂在 `HdsNavigation.titleBar` 上，
        // 页面自己再画一行「LATENT / 张数」就重复了。
        HdsNavigation() {
          if (this.loading) {
            Column({ space: SPACE.m }) {
              LoadingProgress()
                .width(26)
                .height(26)
                .color(DARK.textTertiary)
              Text('读取中')
                .fontFamily(FONT_FAMILY)
                .fontSize(TYPE.captionSize)
                .fontColor(DARK.textTertiary)
                .letterSpacing(1)
            }
            .width('100%')
            .height('100%')
            .justifyContent(FlexAlign.Center)
          } else if (this.projects.length === 0) {
            this.emptyState()
          } else {
            // 为什么是 Scroll：`glassTitleBar` 里的 IMMERSIVE_GRADIENT_BLUR 只在
            // 「导航的直接子节点就是滚动容器」时才会去取下层内容来磨砂；此前这里套了一层
            // 固定高度的 Column，Grid 是孙节点，玻璃条永远糊不到东西（真机上是纯黑）。
            // 让位距离也从此前的 Column padding 挪到内容 Column 的 padding：padding 跟着内容滚走，
            // 照片才会真正从条子底下穿过去。
            Scroll() {
              Column() {
                Column() {
                  this.gridRows()
                }
                .width('100%')
                .onAreaChange((_old: Area, now: Area) => {
                  const h = Number(now.height);
                  // 只在真正变化时写回：否则 spacer 高度变化会反过来触发这里，形成重建循环。
                  if (Number.isFinite(h) && h > 0 && Math.abs(h - this.gridH) > 0.5) {
                    this.gridH = h;
                  }
                })
                // 照片少（一屏能装下）时把尾巴压到屏幕底；多到要滚动时这个间距为 0。
                // v0.32.1：原来还多留 44vp 给右下角悬浮导入钮，导入钮搬到顶栏后不再需要。
                Row().width('100%').height(Math.max(0, this.scrollH - this.gridH - GLASS_TAIL_HEIGHT - glassBarInset()))
                // 末尾不再是空 Row：同一条品牌尾巴让最后一行停在胶囊上方，
                // 胶囊下沿到屏底露出内容（v0.30.3 三页统一）。
                GlassBottomTail()
              }
              .width('100%')
              .padding({ left: SPACE.pageH, right: SPACE.pageH, top: glassBarInset() })
              .backgroundColor(DARK.bgBase)
            }
            .width('100%')
            .height('100%')
            .align(Alignment.Top)
            .onAreaChange((_old: Area, now: Area) => {
              const h = Number(now.height);
              if (Number.isFinite(h) && h > 0 && Math.abs(h - this.scrollH) > 0.5) {
                this.scrollH = h;
              }
              // 折叠/展开、分屏都会改窗口宽度：列数必须跟着重算，不能只在 aboutToAppear 算一次。
              const w = Number(now.width);
              if (Number.isFinite(w) && w > 0) {
                const n = this.calcColumns(w);
                if (n !== this.columns) this.columns = n;
                if (Number.isFinite(w) && w > 0 && Math.abs(w - this.scrollW) > 0.5) {
                  this.scrollW = w;
                }
              }
            })
            .scrollBar(BarState.Off)
            .edgeEffect(EdgeEffect.Spring)
            // 网格/Scroll 到顶或到底：回弹 + 短促边界触感（收藏/市场页同款反馈）。
            .onScrollStart(() => {
              this.scrolledHome = true;
            })
            .onReachStart(() => {
              if (this.scrolledHome) hapticBoundary();
            })
            .onReachEnd(() => {
              if (this.scrolledHome) hapticBoundary();
            })
          }
        }
        .mode(NavigationMode.Stack)
        .titleMode(HdsNavigationTitleMode.MINI)
        .hideBackButton(true)
        .titleBar(glassTitleBar(
          homeSel.active ? `已选 ${homeSel.ids.length}` : '潜影',
          homeSel.active ? '' : `${this.projects.length} 张`,
          this.hasImmersive,
          this.titleMenu()))
        // v0.27.0：让 HdsNavigation 自己吃窗口顶，否则 HDS 会把状态栏高度再算一遍，
        // 标题上方多一条 ≈44vp 空带（用户：「顶部 tab 太高」）。
        .ignoreLayoutSafeArea(GLASS_SAFE_AREA_TYPES, GLASS_SAFE_AREA_EDGES)
        // 内容从玻璃条底下穿过去（`glassTitleBar` 里没打开 enableComponentSafeArea），
        // 条子那一段的高度由上面的 top padding 自己让出来，不交给系统算（换档时会跳）。
        .backgroundColor(Color.Transparent)
        .width('100%')
        .height('100%')
        // 选胶片面板的宿主：导入成功后从这里问「用哪卷胶片」。
        .bindSheet(this.filmSheetVisible, this.filmSheet(), {
          height: 460,
          dragBar: true,
          backgroundColor: DARK.bgSurface,
          onDisappear: () => {
            this.filmSheetVisible = false;
            // 没选就退出：把待导入的 RGBA 放掉（50 MB 级别的内存）。
            if (!this.creating) this.clearPending();
          }
        })
      }
      .width('100%')
      .height('100%')
      // 导入来源面板的宿主。
      .bindSheet(this.importSheetVisible, this.importSourceSheet(), {
        height: SheetSize.FIT_CONTENT,
        dragBar: false,
        backgroundColor: DARK.bgSurface,
        onDisappear: () => {
          this.importSheetVisible = false;
          // 面板真正消失后再拉系统 picker（立刻拉会跟收起动画抢窗口，见 chooseImportSource）。
          const next = this.pendingSource;
          this.pendingSource = '';
          if (next === 'raw') {
            this.pickRawDocument();
          } else if (next.length > 0) {
            this.pickAndCreate(next);
          }
        }
      })

      // 底部滚动软边（R10）：照片卡片在窗口底边不被硬切。
      // 位置是「HdsNavigation 的兄弟、toast 与导入遮罩的下层」：软边只压内容，不压提示。
      EdgeFadeBottom()

      // 零尺寸锚点：多选删除的二次确认要有个宿主。0×0 不占布局、不挡触摸，
      // bindSheet 本身是窗口级浮层，宿主多大都不影响弹出位置。
      Row()
        .width(0)
        .height(0)
        .bindSheet(this.confirmBulk, this.bulkConfirmSheet(), {
          height: SheetSize.FIT_CONTENT,
          dragBar: false,
          backgroundColor: DARK.bgSurface,
          onDisappear: () => {
            this.confirmBulk = false;
          }
        })

      // 零尺寸锚点：批量面板（配方 / 画质 / 结果）的宿主。
      Row()
        .width(0)
        .height(0)
        .bindSheet(this.batchSheetVisible, this.batchSheet(), {
          height: this.batchMode === 'preset' ? 480 : SheetSize.FIT_CONTENT,
          dragBar: false,
          backgroundColor: DARK.bgSurface,
          onDisappear: () => {
            this.batchSheetVisible = false;
            this.batchMode = '';
          }
        })

      // 零尺寸锚点：批量结果单独一个 sheet，避免与画质 sheet 的关闭动画互相覆盖。
      Row()
        .width(0)
        .height(0)
        .bindSheet(this.batchResultVisible, this.batchResultSheet(), {
          height: SheetSize.FIT_CONTENT,
          dragBar: false,
          backgroundColor: DARK.bgSurface,
          onDisappear: () => {
            // 下滑手势关掉结果页也走同一条收尾路径（v0.48.3 B1）。
            this.closeBatchResult();
          }
        })

      // 零尺寸锚点：同组多帧对比选片面板。
      Row()
        .width(0)
        .height(0)
        .bindSheet(this.compareVisible, this.compareSheet(), {
          height: SheetSize.FIT_CONTENT,
          dragBar: false,
          backgroundColor: DARK.bgSurface,
          onDisappear: () => {
            this.compareVisible = false;
          }
        })

      // 多选态底部操作条：三颗按钮，抬到 tab bar 之上。
      if (homeSel.active && !this.batchRunning) {
        this.bulkActionBar()
      }

      if (this.toast.length > 0) {
        Text(this.toast)
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.textPrimary)
          .padding({ left: SPACE.l, right: SPACE.l, top: SPACE.s, bottom: SPACE.s })
          .backgroundColor(DARK.bgRaised)
          .border({ width: 1, color: DARK.lineSubtle })
          .borderRadius(RADIUS.control)
          .margin({ bottom: 120 })
          .transition(TransitionEffect.OPACITY)
          .animation({ duration: 250, curve: curves.springCurve(0, 1, 228, 30) })
      }

      // 导入期间全屏遮罩：解码 + 编码缩略图要 1–2 s，不能只把按钮文字改成「正在导入…」。
      if (this.busy && !this.filmSheetVisible) {
        Column({ space: SPACE.m }) {
          LoadingProgress()
            .width(30)
            .height(30)
            .color(DARK.accent)
          Text(this.busyLabel.length > 0 ? this.busyLabel : '正在导入')
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.bodySize)
            .fontColor(DARK.overlayText)
            .letterSpacing(1)
          Text('解码原图 · 生成预览')
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.microSize)
            .fontColor(DARK.overlayTextDim)
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor(DARK.overlay)
      }
      // 批量显影/导出期间全屏进度（覆盖底栏与顶栏，防止重复触发）。
      if (this.batchRunning) {
        this.batchProgressOverlay()
      }

      // 新手教程：只在首页前台显示。进编辑器 / 切页签 → active=false，浮层卸载、进度保留；
      // 回首页 → 从 tourStep 继续。气泡坐标见 model/tourGeometry（底部安全线 = 屏高 − 96vp）。
      if (this.tourOn && this.active && !this.loading) {
        TourOverlay({
          screen: new TourScreen(this.tourW, this.tourH, topInset(), safeBottomInset()),
          startIndex: this.tourStep,
          page: 'home',
          importRect: homeImportRect(new TourScreen(this.tourW, this.tourH, topInset(), safeBottomInset())),
          sampleRect: this.sampleRect,
          onStepChange: (index: number) => {
            console.info(`[TOUR] home onStepChange ${index}`);
            this.tourStep = index;
          },
          onLeavePage: () => {
            console.info('[TOUR] home onLeavePage');
            this.tourOn = false;
          },
          onPrimaryAction: () => {
            this.startTourSample();
          },
          onFinish: (completed: boolean) => {
            setTourSeen(prefsTourStore(getContext(this) as common.UIAbilityContext), true);
            tourFlow.stop();
            this.tourOn = false;
            this.tourStep = 0;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    // 挖孔兜底：整页下移「挖孔超出状态栏」那一段（软边/面板等兄弟层一并下移）。
    .padding({ top: cutoutShift() })
    .backgroundColor(DARK.bgBase)
    .bindSheet(this.actionVisible, this.actionSheet(), {
      height: SheetSize.FIT_CONTENT,
      dragBar: false,
      backgroundColor: DARK.bgSurface,
      onDisappear: () => {
        this.actionVisible = false;
        this.confirmDelete = false;
      }
    })
  }
}
