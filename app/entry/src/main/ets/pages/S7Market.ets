/**
 * 做什么：材料市场 —— 胶片/相纸/边框的目录 + 详情 + 勾选显隐 + 拖拽排序（设计 10 的 M2–M7）。
 * 依赖谁：model/marketData（全部文案）、services/marketConfig（顺序与显隐）、@kit.UIDesignKit（HDS 沉浸材质）、theme/tokens。
 * 被谁用：MainPage 的中间 Tab（首页 / 市场 / 设置）。
 *
 * 不用独立路由：详情是同页覆盖层，勾选框改的是 preferences 里那份顺序数组，
 * 编辑器（S2Editor 经 `visibleIds`）下一次读 AppStorage 就是新结果。
 */
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { uniformTypeDescriptor as utd } from '@kit.ArkData';
import { fileUri, picker } from '@kit.CoreFileKit';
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
import {
  findMarketFilm,
  findMarketFrame,
  findMarketPaper,
  MarketFrame,
  MarketFilm,
  MarketPaper
} from '../model/marketData';
import { canonicalIds, availableIds, loadHidden, loadOrder, MarketKind, saveOrder } from '../services/marketConfig';
import { hapticBoundary, hapticSelect, hapticTick } from '../services/haptics';
import { cutoutShift, glassBarInset, GLASS_SAFE_AREA_EDGES, GLASS_SAFE_AREA_TYPES, glassTitleBar, safeBottomInset } from '../components/GlassTopBar';
import { EdgeFadeBottom } from '../components/EdgeFade';
import { GlassBottomTail, TAB_BAR_HEIGHT, TAB_BAR_LIFT, TAIL_BREATH, tabBarReserve } from '../components/GlassBottomTail';
// 详情是**同页全屏覆盖层**，它的进/出场按页面级转场规格走（审核第 3/4 条：≥200ms、纯淡入淡出）。
import { pageCurve, pageMotionDuration } from '../components/motion';
import {
  MarketPreviewRequest,
  MarketPreviewResult,
  marketPreviewService
} from '../services/marketPreviewService';
import { PresetBody, PresetMeta, shareFileName } from '../model/preset';
import { presetService } from '../services/presetService';
import { officialPresets } from '../services/officialPresetService';
import { OfficialPreset } from '../model/officialPresets';
import { findFilm, findPaper } from '../model/materials';
import { PRESET_CATEGORIES, presetCategoryOf } from '../model/presetCategory';
import { FRAME_FORMATS } from '../model/frameParams';
import { PresetPreviewResult, presetPreviewService } from '../services/presetPreviewService';
import { shareImage } from '../services/shareService';
import { marketConfigRect, TourRect, TourScreen } from '../model/tourGeometry';
import { firstStepOfPage, hasStepsForPage, prefsTourStore, setTourSeen, tourFlow } from '../services/tour';
import { TourOverlay } from '../components/TourOverlay';

/**
 * 悬浮胶囊底栏要避让的高度（vp）= 胶囊顶到屏底的距离。
 *
 * ★ v0.35.3：64 → 92，**按条高 + 抬升 + 安全区重算，不再拍数字**：
 *   胶囊恢复到 56 高（`TAB_BAR_HEIGHT`）、下沿只抬 8（`TAB_BAR_LIFT`，= GlintPlayer 的 `safeBottom + 8`），
 *   所以胶囊顶 = 屏底 −（56 + 8 + `safeBottomInset()`）；`safeBottomInset()` 下限是
 *   所以几何只能从 `tabBarReserve()` 取，不在这里再算一份；再加 `TAIL_BREATH` 8vp，
 *   保证最后一个可点元素 bottom ≤ 胶囊顶 − 8vp（v0.52.0 模拟器驳回项）。
 *   顶部提示条 / 详情页按钮 / 配方详情滚动区的底部 padding 都贴这个值。
 */
const TAB_BAR_RESERVE = tabBarReserve() + TAIL_BREATH;
/** 配置行高：拖拽按整行交换，位移换算也靠它。 */
const CONFIG_ROW_H = 56;
/**
 * 过半行才换位：门槛太小，手指一抖就来回跳。
 * ★ 必须与 `CONFIG_ROW_H` 同量纲（半行 = 28），否则 28/34 不一致会让每步多吃 6 px → 回弹抖动。
 */
const DRAG_STEP = CONFIG_ROW_H / 2;
/**
 * 拖拽自动滚动的边缘带（vp）：指针进了列表上下 60vp 就用代码滚半行。
 * 不滚的话 21 条只能看到 12 条，一次拖不过一屏（必须松手 → 滚 → 再拖）。
 */
const DRAG_EDGE = 60;
/** 自动滚动的节流（ms）：PanGesture 每帧都回调，不节流会 28vp/帧 → 一拖就飞过头。 */
const DRAG_SCROLL_MS = 70;
/** 列表缓存行数：拖出可见窗口后还能活这么久，超过就会被 List 回收（见 dragMove 里的窗口判定）。 */
const CACHED_ROWS = 6;
/**
 * ★ v0.35.1：`MAX_VISIBLE`（12 项）已删——用户 2026-11-06 明确要求去掉（m14710）：
 * 「市场的胶圈配置无法取消胶卷提示最多十二项，这个限制去掉吧」。
 * 卡片行本来就是横向可滚动的 List，12 项不是技术约束而是当初的猜测；
 * 相纸（7）/边框（10）从未有过上限，三类现在统一为「只受材料表长度约束」。
 */
/** 拒绝提示的停留时间（1.8 s）。 */
const HINT_MS = 1800;
/** 目录缩略图边长。 */
const THUMB_SIZE = 56;
/** 配置行缩略图边长。 */
const CONFIG_THUMB = 34;
/**
 * ★ v0.32.1：`FAB_SIZE` / `FAB_GAP` / `FAB_LIFT` / `FAB_ACTIVE_BG` / `SEGMENT_RESERVE` 已删。
 * 右侧竖排三颗档位胶囊搬进标题栏成了「类别下拉」（用户：「把市场的胶片、边框、相纸也放到
 * 右上角去和配置一个层级的那种改成下拉的那种选中那个就展示哪个」），
 * 列表右侧不再有任何常驻悬浮控件 → v0.32.0 为避挡而让出的 56vp 轨道也跟着删。
 */
/** 下拉面板宽度（vp）：22 图标 + 文字 + 右侧勾 + 两侧 12 内边距，一行放得下。 */
const KIND_MENU_W = 168;
/** 下拉面板里一行的高度：与 HDS 菜单项同一量级，指腹好点。 */
const KIND_ROW_H = 48;
/** 类别记忆（v0.32.1）：与 marketConfig 同一个 preferences 文件，键名独立，不碰顺序/显隐数组。 */
const TAB_STORE = 'latent_market';
const TAB_KEY = 'market_tab';
/** 相纸详情里配哪支胶片：黑白纸配 Tri-X，彩色纸配 Portra 400（都是已开放、默认相纸可用的组合）。 */
const PAPER_BW_FILM = 'kodak_tri_x_400';
const PAPER_COLOR_FILM = 'kodak_portra_400';
/** 边框详情配哪支胶片（默认 3:2 彩色）。 */
const FRAME_BASE_FILM = 'kodak_portra_400';
/**
 * 详情对比图两半之间的间距（vp）：v0.33.0 之前是左半的 `border right` 1vp 当分割线，
 * 两图直接贴在一起 —— 边框类成片的白片门/齿孔紧挨着原图，看着像叠在一起（用户：「两个图片间距
 * 加一点，现在都重叠了，根本看不到边框」）。改真间距后不再需要那条发丝线。
 */
const COMPARE_GAP = SPACE.s;
/**
 * 边框类成片的哑光内边距（vp）：片门四周的片边与齿孔是这类材料的本体，
 * 0 内边距 + `Cover` 会把它们压在裁切边上，所以单独留一圈。
 */
const FRAME_MATTE_PAD = SPACE.s;
/**
 * 折叠屏合规的基准屏宽（vp）：华为审核以「最窄手机宽度」量折叠态，取 360vp。
 * 见 `compareMaxH()` 的推导。
 */
const REF_PHONE_W = 360;

/** 一行材料：把三类材料的差异抹平成同一个形状，列表与详情只认它。 */
interface MarketRow {  id: string;
  name: string;
  brand: string;
  meta: string;
  desc: string;
  group: string;
  available: boolean;
  on: boolean;
}

/** 配方卡片：官方与我的共用同一形状，`official` 只决定角标与可用操作。 */
interface PresetCard {
  key: string;
  name: string;
  meta: string;
  desc: string;
  official: boolean;
  /** 题材分类（v0.59.31）：官方按 id 显式映射，我的/导入按名称关键词兜底。 */
  category: string;
  body: PresetBody;
}

/** 配方分组：官方 / 我的，各一组。 */
interface PresetSection {
  title: string;
  official: boolean;
  cards: PresetCard[];
}

/**
 * 卡片缩略图高度（vp）：两列等宽，固定高比 `aspectRatio` 更稳（图源比例不统一）。
 * v0.52.0：360vp 屏下卡片宽约 160vp → 100vp 正好 16:10；卡片总高约 166vp（< 200），
 * 不再出现「图占大半张卡、下面一大块空白」。
 */
const PRESET_THUMB_H = 100;
/** 二级回退用的内置样张（CC0，见 rawfile/sample/LICENSE.txt）：市场详情/首页同一张。 */
const PRESET_SAMPLE_RAWFILE = 'sample/default_scene.jpg';
/** 随包内置的官方配方封面（320px，构建期真渲）；一进页面就有图，不等运行时渲染。 */
const PRESET_COVER_RAWFILE_DIR = 'presets/covers';
/** 配方网格列间距（vp）= SPACE.s，与页面其他横向间距同档。 */
const PRESET_CARD_GAP = SPACE.s;
/** 分类条高度（vp）：28 药丸 + 上下各 6 呼吸位；横向可滚，不换行。 */
const FILTER_STRIP_H = 40;
/** 配方页的两个分组标题：分类条与列表分组共用一份，避免两处各写一套中文。 */
const PRESET_SECTION_TITLES: string[] = ['官方配方', '我的配方'];

/** 一个分组：组名 + 组内材料（顺序 = 用户顺序里它们出现的先后）。 */
interface MarketSection {
  title: string;
  rows: MarketRow[];
}

@ComponentV2
export struct S7Market {
  /** 0 胶片 / 1 相纸 / 2 边框 / 3 配方：与下拉的顺序一致。 */
  @Local kind: number = 0;
  @Local hasImmersive: boolean = false;

  // v0.46.1 审核合规（A3）：S7Market 此前没挂 pageTransition，路由压栈时默认瞬切。
  pageTransition() {
    PageTransitionEnter({ duration: 320, curve: pageCurve() }).opacity(0)
      .onEnter((type: RouteType, progress: number) => {
        if (progress <= 0) console.info(`[MOTION] enter S7Market start t=${Date.now()}`);
        if (progress >= 1) console.info(`[MOTION] enter S7Market end t=${Date.now()}`);
      });
    PageTransitionExit({ duration: 320, curve: pageCurve() }).opacity(0);
  }
  /** 类别下拉展开态（v0.32.1）：点标题栏的「胶片 ▾」切，选一项或点外面收起。 */
  @Local kindMenu: boolean = false;
  /**
   * v0.59.22 市场分类筛选（用户 2026-11-18：「直接在上面展示类型和品牌，用户自己切换」）：
   * `filterGroup` = 类型名（`row.group`，配方页是分组标题），`filterBrand` = 品牌名（`row.brand`）。
   * 两个空 = 全部。点类型与点品牌互斥（点了一个会把另一个清空）。
   */
  @Local filterGroup: string = '';
  @Local filterBrand: string = '';
  /**
   * v0.59.31 配方页题材筛选：与 `filterGroup`（来源：官方配方 / 我的配方）**正交**，
   * 两者可叠加（例如「官方配方 + 人像」）。空串 = 不按题材过滤；不持久化，只做临时视图。
   */
  @Local presetGenre: string = '';
  @Local configMode: boolean = false;
  /** 详情覆盖层：非空即显示。 */
  @Local detailId: string = '';
  /** 配方页签：官方（rawfile）+ 我的（presetService.list）。 */
  @Local official: OfficialPreset[] = [];
  @Local mine: PresetMeta[] = [];
  /**
   * M4：卡片列表是**派生数据**，只在 loadPresets()（打开页签/保存/删除/导入/重命名）后重建一次。
   * 以前 presetSections() 每次 build 都重新 load() 每份「我的配方」，详情面板单帧 N×20 次同步读盘。
   */
  @Local presetCards: PresetCard[] = [];
  /** 配方缩略图：key = 官方 id 或配方 id，value = 磁盘路径（渲染完成/已有封面）。 */
  @Local presetThumbs: Map<string, string> = new Map<string, string>();
  /**
   * 预览状态：key 同上，value ∈ `loading` / `cache` / `sample` / `none`。
   * 与 `presetThumbs` 分开是因为「排队中」和「连样张都没有」都没有路径，
   * 只看 path 空不空无法区分（历史问题：空 Image → 纯黑块）。
   */
  @Local presetStages: Map<string, string> = new Map<string, string>();
  /** 配方详情覆盖层：非空即显示（与材料详情互斥）。 */
  @Local presetDetailKey: string = '';
  /** 重命名弹层：非空即显示；`renameText` 是输入框当前值。 */
  @Local renameId: string = '';
  @Local renameText: string = '';
  /** 长按菜单锚定的配方卡片 key（自绘菜单，不用系统 bindContextMenu）。 */
  @Local menuCardKey: string = '';
  /** 详情左原图/右成片（v0.32.0）：0 未开始 / 1 渲染中 / 2 就绪 / 3 失败。 */
  @Local previewState: number = 0;
  @Local previewPath: string = '';
  @Local previewW: number = 0;
  @Local previewH: number = 0;
  /** 状态栏高度（vp）：详情覆盖层的返回行要避让它（写死值在刘海机上会压内容）。 */
  @Local statusBarVp: number = 0;
  /** 拒绝操作时的提示（胶囊上方 1.8 s）。静默 return 会被当成「按钮坏了」。 */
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
  private dragLast: number = 0;
  private dragAcc: number = 0;
  /** 配置列表的滚动控制器：拖到边缘时用代码滚（手势已经关掉，见 configList）。 */
  private configScroller: Scroller = new Scroller();
  /**
   * 市场列表的滚动控制器。★ v0.30.4：只为交给 `HdsNavigation.bindToScrollable()` ——
   * 官方液态玻璃的滚动磨砂（`IMMERSIVE_GRADIENT_BLUR`）要有人告诉条子「底下在滚」，
   * 不绑就只剩静止态材质（实测就是纯透明，内容原样透上来）。
   */
  private marketScroller: Scroller = new Scroller();
  /** 配置列表的上下边界（vp，屏幕坐标）：onAreaChange 写入，拖拽边缘判定用。 */
  private listTop: number = 0;
  private listBottom: number = 0;
  /** 可见行窗口（列表下标，0 = 表头），List 的 onScrollIndex 写入。 */
  private firstRow: number = 0;
  // 初始给个大值：onScrollIndex 还没回调时不能把拖拽当成「已拖出窗口」而立即收手。
  private lastRow: number = 999;
  /** 上一次自动滚动的时刻（ms），用于节流。 */
  private dragScrollAt: number = 0;
  /**
   * 切页签要保住各分类的隐藏状态：`loadOrder` 会把缺的 id 补回来（并集修补），
   * 每次切都重读等于把用户刚勾掉的又勾上。
   */
  private fullCache: Map<string, string[]> = new Map<string, string[]>();
  private visibleCache: Map<string, string[]> = new Map<string, string[]>();
  /**
   * 边界触感的闸门：`onReachStart` 在列表首帧布局时也会回调一次，
   * 用户还没滑就振一下很怪 —— 只有真正发生过滚动才允许边界反馈。
   */
  private marketTouched: boolean = false;
  private configTouched: boolean = false;

  aboutToAppear(): void {
    // V2 组件不支持 @StorageProp：EntryAbility 在 loadContent 前已写好 AppStorage。
    this.hasImmersive = AppStorage.get<boolean>('hasImmersive') ?? false;
    this.statusBarVp = AppStorage.get<number>('statusBarVp') ?? 0;
    // 先恢复上次看的类别，再按它装列表：反过来的话第一帧会先挂「胶片」再跳一下。
    this.loadTab();
    if (this.isPreset()) {
      this.loadPresets();
    } else {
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
    // 配方页签没有「配置」按钮（isPreset 时 titleMenu 只留类别下拉）；
    // 教程这一步讲的是材料显隐/排序，先切到「胶片」页签，右上角配置钮才会出现。
    const switched = this.kind === 3;
    if (switched) {
      this.switchKind(0);
    }
    if (tourFlow.current >= firstStepOfPage('market')) tourFlow.markDone('editor');
    this.tourW = widthVp;
    this.tourH = heightVp;
    if (switched) {
      // 等胶片页签的标题栏菜单重建完再上高亮，避免气泡/框落在旧布局上。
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
    // 页面离开时停掉详情渲染；成品留在盘上，下次进详情直接命中。
    marketPreviewService.cancel();
    presetPreviewService.cancel();
    this.kindMenu = false;
    if (this.hintTimer >= 0) {
      clearTimeout(this.hintTimer);
      this.hintTimer = -1;
    }
  }

  /**
   * 详情打开/切换：渲一张内置样张的对比成片；关掉详情就取消。
   * 放在 @Monitor 里而不是行的 onClick：返回键/切分类同样会改 detailId，一处收口。
   */
  @Monitor('detailId')
  onDetailChanged(): void {
    this.startPreview();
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

  /** 长按菜单动作分发：菜单只传 label，避免 builder 传函数参数（ArkTS 限制）。 */
  private onMenuAction(label: string): void {
    const card = this.presetCardByKey(this.menuCardKey);
    this.menuCardKey = '';
    if (card === null) return;
    if (label === '加入我的配方') {
      this.copyToMine(card, false);
    } else if (label === '重命名') {
      this.startRename(card);
    } else if (label === '设为封面') {
      this.showHint('设封面需要当前画面，请在编辑器的配方库里操作');
    } else if (label === '导出文件') {
      this.exportPreset(card);
    } else if (label === '分享') {
      this.sharePreset(card);
    } else if (label === '删除') {
      this.confirmDelete(card);
    }
  }

  /** 关掉覆盖层：详情优先，其次配置面板。返回「是否有东西被关掉」。 */
  private closeOverlays(): boolean {
    // v0.32.1：下拉是最晚打开的一层，返回键先收它。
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
  // 状态
  // -------------------------------------------------------------------------

  /** 第四个页签不是「材料」：它不参与 marketConfig 的顺序/显隐，也没有配置模式。 */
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
    // 本页是 marketConfig 的第二个读方（编辑器那侧在 boot 时才 warmUp），所以自己读一次。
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
    // 配方页签没有 orderFull/visible，别把材料的缓存写脏。
    if (this.isPreset()) return;
    this.fullCache.set(this.currentKind(), this.orderFull);
    this.visibleCache.set(this.currentKind(), this.visible);
  }

  private switchKind(index: number): void {
    if (index === this.kind) return;
    this.remember();
    this.kind = index;
    // 分类筛选是「这一页的视图」，换页签必须复位（否则胶片的品牌会继续过滤相纸，
    // 或配方页的「人像」在切走再切回后仍然生效、用户看不见来源）。
    this.filterGroup = '';
    this.filterBrand = '';
    this.presetGenre = '';
    this.detailId = '';
    this.presetDetailKey = '';
    // 配方页签不适用「排序与显隐」：切进来必须退出配置模式。
    if (index === 3) {
      this.configMode = false;
      this.draggingId = '';
      this.loadPresets();
    } else {
      this.loadKind();
    }
  }

  /**
   * 下拉里选中一项（v0.32.1）：切类别 + 记到 preferences + 列表回顶 + 收起菜单。
   * 回顶是必须的：换一份列表还停在上一份的滚动位置，等于看半截内容。
   */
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
  // 配方数据（官方 + 我的）
  // -------------------------------------------------------------------------

  /** 官方 rawfile（同步、进程内缓存）+ 我的配方（presetService 索引）一次性装好。 */
  private loadPresets(): void {
    this.loadPresetsAsync().catch((): void => {
      // 读不到就维持上一次的列表（与同步版里 presetService 自己兜底的语义一致）。
    });
  }

  private async loadPresetsAsync(): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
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
      // 随包封面先占位：一进页面就有图；运行时渲好后再升级为 cache。
      // loading/sample/none 一律拉回 cover —— 预览请求可能一直不回来（引擎忙/失败），
      // 不能让首屏停在「渲染中」的空白块上。
      if (stages.get(id) !== 'cache') {
        stages.set(id, 'cover');
      }
    }
    this.presetThumbs = thumbs;
    this.presetStages = stages;
    this.rebuildPresetCards();
    this.requestOfficialPreviews(context);
    this.requestMinePreviews(context);
  }

  /**
   * M3：「我的配方」没有封面时也要渲一张真实预览，否则永远停在样张 +「示例」角标。
   * 导入的 `.latentpreset` 与官方副本（copyToMine 不给 thumb）都走这里。
   * 内存里已有路径（presetThumbs）就不重复入队。
   */
  private requestMinePreviews(context: common.UIAbilityContext): void {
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

  /** M4：重建一次卡片缓存（正文在这里读一次，build 里只查数组）。 */
  private rebuildPresetCards(): void {
    const cards: PresetCard[] = [];
    for (let i = 0; i < this.official.length; i++) {
      cards.push(this.officialCard(this.official[i]));
    }
    for (let i = 0; i < this.mine.length; i++) {
      const card = this.mineCard(this.mine[i]);
      if (card !== null) cards.push(card);
    }
    this.presetCards = cards;
  }

  /** 官方缩略图串行排队（服务内部一次只开一个会话），每渲完一张就更新对应卡片。 */
  private requestOfficialPreviews(context: common.UIAbilityContext): void {
    const logPath = `${context.filesDir}/latent.log`;
    for (let i = 0; i < this.official.length; i++) {
      const preset = this.official[i];
      presetPreviewService.preview(context, logPath, preset.id, preset.body,
        (result: PresetPreviewResult): void => {
          this.onPresetPreview(preset.id, result);
        });
    }
  }

  private onPresetPreview(key: string, result: PresetPreviewResult): void {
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
    // 官方卡已有随包封面：运行时渲染失败/未完成时**不降级**，否则一进页面就被打回样张。
    if (this.presetStageOf(key) === 'cover') return;
    this.markPresetStage(key, result.stage);
  }

  private presetThumbOf(key: string): string {
    return this.presetThumbs.get(key) ?? '';
  }

  /** 随包封面只有官方配方有（`rawfile/presets/covers/<官方 id>.jpg`）。 */
  private hasBundledCover(key: string): boolean {
    for (let i = 0; i < this.official.length; i++) {
      if (this.official[i].id === key) return true;
    }
    return false;
  }

  /**
   * 未命中说明还在队列里（服务端回调前）。
   * 审计 13：兜底不能一律 `cover`——「我的配方」没有随包封面，置成 cover 会先触发一次
   * `$rawfile` 加载失败再退样张（闪一下）。没有随包封面的直接从样张起步。
   */
  private presetStageOf(key: string): string {
    return this.presetStages.get(key) ?? (this.hasBundledCover(key) ? 'cover' : 'sample');
  }

  /** 状态必须是新 Map，否则 @Local 不触发重绘。 */
  private markPresetStage(key: string, stage: string): void {
    if (this.presetStageOf(key) === stage) return;
    const next: Map<string, string> = new Map<string, string>();
    this.presetStages.forEach((value: string, k: string) => {
      next.set(k, value);
    });
    next.set(key, stage);
    this.presetStages = next;
  }

  /** 官方卡片：meta = `胶片 × 相纸`，desc 显示设计意图。 */
  private officialCard(preset: OfficialPreset): PresetCard {
    const film = findFilm(preset.body.filmId);
    const paper = findPaper(preset.body.paperId);
    const filmName = film !== null ? film.name : preset.body.filmId;
    const paperName = paper !== null ? paper.name : preset.body.paperId;
    return {
      key: preset.id, name: preset.name, meta: `${filmName} × ${paperName}`,
      desc: preset.desc, official: true,
      category: presetCategoryOf(preset.id, preset.name), body: preset.body
    };
  }

  /** 我的卡片：meta 与官方同一口径；缩略图走已存的 `thumb.jpg`（可能还没封面）。 */
  private mineCard(meta: PresetMeta): PresetCard | null {
    const context = getContext(this) as common.UIAbilityContext;
    const film = findFilm(meta.filmId);
    const paper = findPaper(meta.paperId);
    const filmName = film !== null ? film.name : meta.filmId;
    const paperName = paper !== null ? paper.name : meta.paperId;
    const body = presetService().load(context, meta.id);
    // 盘上正文损坏时 list() 已跳过；这里再兜一层，宁可不显示坏卡片。
    if (body === null) return null;
    return {
      key: meta.id, name: meta.name, meta: `${filmName} × ${paperName}`,
      desc: '', official: false,
      category: presetCategoryOf(meta.id, meta.name), body: body
    };
  }

  private presetSections(): PresetSection[] {
    // 防御：极早期（loadPresets 之前）调用时补一次缓存。
    if (this.presetCards.length === 0 && (this.official.length > 0 || this.mine.length > 0)) {
      this.rebuildPresetCards();
    }
    const officialCards: PresetCard[] = [];
    const mineCards: PresetCard[] = [];
    for (let i = 0; i < this.presetCards.length; i++) {
      const card = this.presetCards[i];
      // v0.59.31：来源（filterGroup）与题材（presetGenre）是正交的两个条件，先各自过滤再分组。
      if (this.presetGenre.length > 0 && card.category !== this.presetGenre) continue;
      if (card.official) {
        officialCards.push(card);
      } else {
        mineCards.push(card);
      }
    }
    // v0.59.22：配方页的分类条列「官方配方 / 我的配方」两个来源；空 = 两个都显示。
    const onlyOfficial = this.filterGroup === PRESET_SECTION_TITLES[0];
    const onlyMine = this.filterGroup === PRESET_SECTION_TITLES[1];
    const all: PresetSection[] = [];
    if (!onlyMine) {
      all.push({ title: PRESET_SECTION_TITLES[0], official: true, cards: officialCards });
    }
    if (!onlyOfficial) {
      all.push({ title: PRESET_SECTION_TITLES[1], official: false, cards: mineCards });
    }
    // 题材筛选时「没有命中的组」直接不渲染（避免出现一个只有标题的空分组）；
    // 未选题材时保留原有的空「我的配方」提示。
    if (this.presetGenre.length === 0) return all;
    const out: PresetSection[] = [];
    for (let i = 0; i < all.length; i++) {
      if (all[i].cards.length > 0) out.push(all[i]);
    }
    return out;
  }

  /**
   * v0.59.31：分类条上的题材胶囊，只列当前卡片里**实际出现**的分类，
   * 顺序固定按 `PRESET_CATEGORIES`（人像 → 风景 → … → 其他），不随数据先后跳。
   */
  private presetCategoryOptions(): string[] {
    const present: string[] = [];
    for (let i = 0; i < this.presetCards.length; i++) {
      const category = this.presetCards[i].category;
      if (category.length > 0 && present.indexOf(category) < 0) present.push(category);
    }
    const out: string[] = [];
    for (let i = 0; i < PRESET_CATEGORIES.length; i++) {
      if (present.indexOf(PRESET_CATEGORIES[i]) >= 0) out.push(PRESET_CATEGORIES[i]);
    }
    return out;
  }

  /** 两列一组；奇数张补空占位，避免最后一张被拉伸成整行。 */
  private presetRows(cards: PresetCard[]): PresetCard[][] {
    const rows: PresetCard[][] = [];
    for (let i = 0; i < cards.length; i += 2) {
      const pair: PresetCard[] = [cards[i]];
      if (i + 1 < cards.length) pair.push(cards[i + 1]);
      rows.push(pair);
    }
    return rows;
  }

  /**
   * v0.59.31：筛选后同一分组仍会复用 `ForEach` key，若 key 只含标题/序号，
   * 旧卡片节点不会按新内容重建（@Builder 按值参数不重绘）。把组内卡片 key
   * 并入 key，题材切换才真正换图换文案。
   */
  private presetSectionKey(sec: PresetSection): string {
    let key = sec.title;
    for (let i = 0; i < sec.cards.length; i++) {
      key += `_${sec.cards[i].key}`;
    }
    return key;
  }

  private presetRowKey(title: string, pair: PresetCard[], index: number): string {
    let key = `${title}_${index}`;
    for (let i = 0; i < pair.length; i++) {
      key += `_${pair[i].key}`;
    }
    return key;
  }

  private presetCardByKey(key: string): PresetCard | null {
    if (key.length === 0) return null;
    // M4：查缓存数组，不再每次重建整个 sections（详情面板一帧会调 20+ 次）。
    if (this.presetCards.length === 0 && (this.official.length > 0 || this.mine.length > 0)) {
      this.rebuildPresetCards();
    }
    for (let i = 0; i < this.presetCards.length; i++) {
      if (this.presetCards[i].key === key) return this.presetCards[i];
    }
    return null;
  }

  /** 详情参数摘要（6 行）：胶片/相纸/曝光/反差/饱和/颗粒/片门。 */
  private presetParamLines(card: PresetCard): string[] {
    const body = card.body;
    const grade = body.grade;
    const shoot = body.shoot;
    const print = body.print;
    const signed = (v: number): string => (v > 0 ? `+${v}` : `${v}`);
    const frameId = body.frame !== undefined && body.frame !== null
      ? body.frame.overscan_format : '135';
    const exposure = print !== undefined && print !== null ? print.print_exposure : 1;
    const contrast = grade !== undefined && grade !== null ? grade.contrast : 0;
    const saturation = grade !== undefined && grade !== null ? grade.saturation : 0;
    const vibrance = grade !== undefined && grade !== null ? grade.vibrance : 0;
    const grainOn = shoot !== undefined && shoot !== null ? shoot.grain_active : false;
    const grain = shoot !== undefined && shoot !== null ? shoot.grain_amount : 0;
    return [
      `胶片  ${this.presetFilmName(card)}`,
      `相纸  ${this.presetPaperName(card)}`,
      `曝光  ${exposure.toFixed(2)}×`,
      `反差  ${signed(Math.round(contrast))}   饱和  ${signed(Math.round(saturation))}   自然  ${signed(Math.round(vibrance))}`,
      `颗粒  ${grainOn ? grain.toFixed(2) : '关'}`,
      `片门  ${frameLabelOf(frameId)}`
    ];
  }

  private presetFilmName(card: PresetCard): string {
    const film = findFilm(card.body.filmId);
    return film !== null ? film.name : card.body.filmId;
  }

  private presetPaperName(card: PresetCard): string {
    const paper = findPaper(card.body.paperId);
    return paper !== null ? paper.name : card.body.paperId;
  }

  // -------------------------------------------------------------------------
  // 配方操作（导入 / 导出 / 分享 / 复制 / 重命名 / 删除）
  // -------------------------------------------------------------------------

  private async importPreset(): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    try {
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      options.fileSuffixFilters = ['.latentpreset', '.json'];
      const uris = await new picker.DocumentViewPicker(context).select(options);
      if (uris === undefined || uris === null || uris.length === 0) return;
      const meta = await presetService().importFromUri(context, uris[0]);
      this.loadPresets();
      this.showHint(`已导入「${meta.name}」`);
    } catch (error) {
      const msg = error instanceof Error ? error.message : String(error);
      this.showHint(`导入失败：${msg}`);
    }
  }

  private async exportPreset(card: PresetCard): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    try {
      const options = new picker.DocumentSaveOptions();
      // m1：统一走 shareFileName（非法字符替换 + PRESET_NAME_MAX 截断）。
      options.newFileNames = [shareFileName(card.name)];
      const uris = await new picker.DocumentViewPicker(context).save(options);
      if (uris === undefined || uris === null || uris.length === 0) return;
      if (card.official) {
        await presetService().exportBodyToFile(context, card.name, card.body, uris[0]);
      } else {
        await presetService().exportToFile(context, card.key, uris[0]);
      }
      this.showHint('已导出 .latentpreset');
    } catch (error) {
      const msg = error instanceof Error ? error.message : String(error);
      this.showHint(`导出失败：${msg}`);
    }
  }

  private async sharePreset(card: PresetCard): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    try {
      const path = card.official
        ? await presetService().fileForBodyShare(context, card.name, card.body)
        : await presetService().fileForShare(context, card.key);
      await shareImage(context, fileUri.getUriFromPath(path), shareFileName(card.name),
        presetShareUtd());
    } catch (error) {
      const msg = error instanceof Error ? error.message : String(error);
      this.showHint(`分享失败：${msg}`);
    }
  }

  /** 官方 → 我的（正文深拷贝 + 名字去重），返回新配方 id。 */
  private async copyToMine(card: PresetCard, quiet: boolean): Promise<string> {
    const context = getContext(this) as common.UIAbilityContext;
    try {
      // 只把**真实渲染图**继承给「我的配方」；样张占位继承过去会丢掉「示例」灯标记。
      const thumb = this.presetStageOf(card.key) === 'cache' ? this.presetThumbOf(card.key) : '';
      const meta = await presetService().saveFromOfficial(context, card.name, card.body,
        thumb.length > 0 ? thumb : undefined);
      this.loadPresets();
      if (!quiet) this.showHint(`已加入我的配方「${meta.name}」`);
      return meta.id;
    } catch (error) {
      const msg = error instanceof Error ? error.message : String(error);
      this.showHint(`加入失败：${msg}`);
      return '';
    }
  }

  /**
   * 有当前项目时的入口：市场页拿不到编辑器会话，这里只把配方落进「我的」并把 id 交给
   * AppStorage，真正的渲染仍由编辑器发起（详见报告「遗留」）。
   */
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

  private startRename(card: PresetCard): void {
    if (card.official) return;
    this.renameId = card.key;
    this.renameText = card.name;
  }

  private async confirmRename(): Promise<void> {
    const id = this.renameId;
    const name = this.renameText.trim();
    if (id.length === 0) return;
    if (name.length === 0) {
      this.showHint('配方名称不能为空');
      return;
    }
    const context = getContext(this) as common.UIAbilityContext;
    try {
      const meta = await presetService().rename(context, id, name);
      this.renameId = '';
      this.loadPresets();
      this.showHint(`已重命名为「${meta.name}」`);
    } catch (error) {
      const msg = error instanceof Error ? error.message : String(error);
      this.showHint(`重命名失败：${msg}`);
    }
  }

  private confirmDelete(card: PresetCard): void {
    if (card.official) {
      this.showHint('官方配方只读，不能删除');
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
      await presetService().remove(context, card.key);
      if (this.presetDetailKey === card.key) this.presetDetailKey = '';
      this.loadPresets();
      this.showHint('已删除');
    } catch (error) {
      const msg = error instanceof Error ? error.message : String(error);
      this.showHint(`删除失败：${msg}`);
    }
  }

  private isVisible(id: string): boolean {
    return this.visible.indexOf(id) >= 0;
  }

  private persist(): void {
    // 传完整顺序（含隐藏项）：隐藏项保住原位，重启后勾回不会落到队尾（v0.15.1）。
    saveOrder(getContext(this) as common.UIAbilityContext, this.currentKind(), this.visible, this.orderFull);
  }

  /** 勾选框 = 显隐。顺序取自 orderFull，所以勾回来会回到原位，不会跑到末尾。 */
  private toggleVisible(id: string): void {
    // 未开放材料在编辑器里根本选不了：勾上只会把卡片行塞满废物（v0.15.1）。
    const row = this.buildRow(id);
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
    // 一支都不剩等于给编辑器一张空卡片行：拦住，不改盘。
    if (next.length === 0) {
      this.showHint('至少保留 1 项');
      return;
    }
    this.visible = next;
    this.remember();
    this.persist();
    // 勾选/取消的落位反馈：放在两道拦截（未开放 / 至少 1 项）之后，
    // 被拦住的点击只弹 hint，不该振。
    hapticSelect();
  }

  /** 全选：只勾「已开放」的（21 支未开放材料不能一起勾上）；保留当前顺序。 */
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

  /** 恢复默认：顺序与勾选一起回出厂——但同样只勾已开放的材料。 */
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

  // -------------------------------------------------------------------------
  // 拖拽排序（手柄上的 PanGesture，整行交换）
  // -------------------------------------------------------------------------

  private dragStart(id: string): void {
    this.draggingId = id;
    this.dragLast = 0;
    this.dragAcc = 0;
    this.dragScrollAt = 0;
  }

  /**
   * @param offsetY 相对手势起点的位移（换位数学只认它，与列表滚动无关）。
   * @param pointerY 手指当前的屏幕 y（vp），只用于自动滚动的边缘判定。
   */
  private dragMove(offsetY: number, pointerY: number): void {
    if (this.draggingId.length === 0) return;
    // 拖出「可见窗口 + 缓存窗口」就收手：那时行节点已被 List 回收，onActionEnd 可能不会再回来，
    // draggingId 会一直亮着。留 CACHED_ROWS 的余量是因为自动滚动会让被拖的行往上漂（I2）。
    const rowAt = this.rows().findIndex((row: MarketRow) => row.id === this.draggingId);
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
      // 每步归零：门槛已是半行，再扣一整行会把回弹越积越大（v0.15.1）。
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
   * 只调 scrollBy 不改顺序：顺序仍然由手指位移决定，滚动只是把更多行带进视口。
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
    this.configScroller.scrollBy(0, dy);
  }

  /**
   * 把正在拖的那行在**可见数组**上挪一格；到边界返回 false，让累积位移归零免得回弹。
   * ★ 必须在 visible 上交换：在 orderFull 上换，隐藏项会把相邻的可见项隔开，
   *   拖动一格看起来就是「拖了没反应」（v0.15.0 的 bug）。
   *   换完再按旧槽位把可见项填回 orderFull，隐藏项原地不动。
   */
  private moveBy(step: number): boolean {
    const from = this.visible.indexOf(this.draggingId);
    const to = from + step;
    if (from < 0 || to < 0 || to >= this.visible.length) return false;
    const vis = this.visible.slice();
    const moved = vis[from];
    vis.splice(from, 1);
    vis.splice(to, 0, moved);
    const slots: number[] = [];
    for (let i = 0; i < this.orderFull.length; i++) {
      if (this.visible.indexOf(this.orderFull[i]) >= 0) slots.push(i);
    }
    const full = this.orderFull.slice();
    for (let i = 0; i < slots.length && i < vis.length; i++) {
      full[slots[i]] = vis[i];
    }
    this.visible = vis;
    this.orderFull = full;
    this.remember();
    return true;
  }

  private dragEnd(): void {
    if (this.draggingId.length === 0) return;
    this.draggingId = '';
    this.dragLast = 0;
    this.dragAcc = 0;
    // 拖动过程只改内存：一次拖动换十几格，不该写十几次 preferences。
    this.persist();
    // 落位反馈（"咚"一下的实心触感）：前面已拦住未拖动的情况。
    hapticSelect();
  }

  // -------------------------------------------------------------------------
  // 数据 → 行
  // -------------------------------------------------------------------------

  private buildRow(id: string): MarketRow | null {
    const on = this.isVisible(id);
    if (this.kind === 0) {
      const film: MarketFilm | null = findMarketFilm(id);
      if (film === null) return null;
      return {
        id: film.id, name: film.name, brand: film.brand, meta: film.meta,
        desc: film.desc, group: film.group, available: film.available, on: on
      };
    }
    if (this.kind === 1) {
      const paper: MarketPaper | null = findMarketPaper(id);
      if (paper === null) return null;
      return {
        id: paper.id, name: paper.name, brand: paper.brand, meta: paper.meta,
        desc: paper.desc, group: paper.group, available: paper.available, on: on
      };
    }
    const frame: MarketFrame | null = findMarketFrame(id);
    if (frame === null) return null;
    // 边框没有厂商与开放状态：全部可读。
    return {
      id: frame.id, name: frame.name, brand: '', meta: frame.meta,
      desc: frame.desc, group: frame.group, available: true, on: on
    };
  }

  private rows(): MarketRow[] {
    const out: MarketRow[] = [];
    for (let i = 0; i < this.orderFull.length; i++) {
      const row = this.buildRow(this.orderFull[i]);
      if (row !== null) out.push(row);
    }
    return out;
  }

  /** 分类条筛选后的行：类型与品牌各自精确匹配，空则不过滤。 */
  private filteredRows(): MarketRow[] {
    const rows = this.rows();
    if (this.filterGroup.length === 0 && this.filterBrand.length === 0) return rows;
    const out: MarketRow[] = [];
    for (let i = 0; i < rows.length; i++) {
      const row = rows[i];
      if (this.filterGroup.length > 0 && row.group !== this.filterGroup) continue;
      if (this.filterBrand.length > 0 && row.brand !== this.filterBrand) continue;
      out.push(row);
    }
    return out;
  }

  /** 分类条上的「类型」：顺序 = 用户顺序里第一次出现的先后（与分组顺序同源）。 */
  private groupOptions(): string[] {
    const out: string[] = [];
    const rows = this.rows();
    for (let i = 0; i < rows.length; i++) {
      const g = rows[i].group;
      if (g.length > 0 && out.indexOf(g) < 0) out.push(g);
    }
    return out;
  }

  /** 分类条上的「品牌」：同上；边框没有品牌，返回空数组（不画那一段）。 */
  private brandOptions(): string[] {
    const out: string[] = [];
    const rows = this.rows();
    for (let i = 0; i < rows.length; i++) {
      const b = rows[i].brand;
      if (b.length > 0 && out.indexOf(b) < 0) out.push(b);
    }
    return out;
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

  /** v0.59.31：题材单选，与来源（`filterGroup`）叠加而不是互斥；再点一次取消。 */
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

  /**
   * 胶囊是否选中。必须在 `@Builder` 内调用（读 `@Local` 才会登记依赖）：
   * `@Builder` 的**按值参数**变化不触发重绘，把布尔值传进去会导致选中态永远不刷新。
   * `kind`：`all` = 未筛选；`g` = 类型（材料组名 / 配方分组标题）；`b` = 品牌；`c` = 配方题材。
   */
  private chipOn(kind: string, label: string): boolean {
    if (kind === 'all') {
      return this.filterGroup.length === 0 && this.filterBrand.length === 0
        && this.presetGenre.length === 0;
    }
    if (kind === 'g') return this.filterGroup === label;
    if (kind === 'c') return this.presetGenre === label;
    return this.filterBrand === label;
  }

  /** 按 group 分组，组间顺序 = 各组第一项在用户顺序里的先后。 */
  private sections(): MarketSection[] {
    const rows = this.filteredRows();
    const out: MarketSection[] = [];
    for (let i = 0; i < rows.length; i++) {
      const row = rows[i];
      let found = -1;
      for (let k = 0; k < out.length; k++) {
        if (out[k].title === row.group) {
          found = k;
          break;
        }
      }
      if (found < 0) {
        out.push({ title: row.group, rows: [row] });
      } else {
        out[found].rows.push(row);
      }
    }
    return out;
  }

  private coverPath(id: string): string {
    let prefix = 'film';
    if (this.kind === 1) prefix = 'paper';
    else if (this.kind === 2) prefix = 'frame';
    return `spk/covers/${prefix}_${id}.png`;
  }

  private kindHint(): string {
    if (this.kind === 1) return '相纸按工艺分组 · 勾选框 = 是否出现在编辑器';
    if (this.kind === 2) return '边框缩略图按真实片门比例 · 勾选框 = 是否出现在编辑器';
    if (this.kind === 3) return '官方配方只读 · 我的配方长按可重命名/导出/删除';
    return '按分组列出全部胶片 · 勾选框 = 是否出现在编辑器';
  }

  /** 当前类别名（下拉未展开时就显示它 + 小箭头）。顺序与下标 0..3 一致。 */
  private kindLabel(): string {
    if (this.kind === 1) return '相纸';
    if (this.kind === 2) return '边框';
    if (this.kind === 3) return '配方';
    return '胶片';
  }

  /**
   * 上次看的是哪一类（v0.32.1，用户：「改成下拉的那种选中那个就展示哪个」）。
   * 同步读：首帧就要是对的页签，异步读会让列表先闪一下「胶片」再跳。
   * 读失败 / 没存过都按胶片：这只是「记住上次」，不该拦着页面。
   */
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
  // 详情
  // -------------------------------------------------------------------------

  private detailRow(): MarketRow | null {
    if (this.detailId.length === 0) return null;
    return this.buildRow(this.detailId);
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

  private setDetailVisible(on: boolean): void {
    // Toggle 的 onChange 也会在初始绑定后触发一次：状态一致就不动盘。
    if (this.isVisible(this.detailId) === on) return;
    this.toggleVisible(this.detailId);
  }

  // -------------------------------------------------------------------------
  // 详情对比成片（v0.32.0）
  // -------------------------------------------------------------------------

  /**
   * 当前详情要渲哪张：胶片 / 相纸 / 边框各一种请求。
   * 相纸与边框都要一支底片：相纸按纸的工艺选（黑白纸配 Tri-X，否则 Portra 400），
   * 边框用 Portra 400。选已开放且默认相纸可用的组合，避免「材料详情里先失败」。
   */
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

  /**
   * 对比图的宽高比（宽/高）：**引擎实际返回的尺寸优先**，三种 kind 一致 —— 边框的成片画布
   * 比片门本身宽（overscan 的片边 + 齿孔），按门比例摆会把两侧齿孔裁掉。
   * 还没出图时：边框用门的形状（`FRAME_FORMATS.ratio` 是 along/across，展示要取倒数），
   * 胶片/相纸按源图 3:2 占位。
   */
  private previewAspect(): number {
    // 成品尺寸优先于任何推导值（v0.33.0）：边框走 overscan，成片画布比片门本身多出片边 +
    // 齿孔（竖送 135 时约 35mm 宽 × 38mm 高），按门比例 1/ratio 摆会把两侧齿孔裁掉 ——
    // 那正是「看不到边框」的第二个原因。未出图前才用门形状占位。
    if (this.previewW > 0 && this.previewH > 0) return this.previewW / this.previewH;
    if (this.kind === 2) {
      const frame = findMarketFrame(this.detailId);
      if (frame !== null && frame.ratio > 0) return 1 / frame.ratio;
    }
    return 3 / 2;
  }

  /**
   * 对比图的高度上限（vp）——折叠屏合规（v0.47.7）。
   *
   * 审核驳回：「上下图文结构中展开态图片高度超过折叠态的 1.2 倍」。市场 › 材料详情
   * 两张对比图折叠态 319px、展开态 701px（2.197×）。根因：`comparePane` 只有
   * `layoutWeight(1)` + `aspectRatio`，高度 = 半屏宽 ÷ 比例，**屏越宽图越高，没有上限**。
   *
   * 推导（基准 = 最窄手机宽度 360vp，`SPACE.pageH = 16`，`COMPARE_GAP = SPACE.s = 8`）：
   *   内容宽 = 360 − 16×2 = 328vp
   *   单图宽 = (328 − 8) / 2 = 160vp
   *   单图高 = 160 / 比例  → 3:2 = 106.67vp（向上取整 107vp）；边框 2:3 竖幅 = 239vp
   * 把这个高度作为 `constraintSize.maxHeight`：窄屏仍按比例缩，宽屏被卡住，
   * 同一材料在所有屏宽下高度恒定 → 展开/折叠倍数 = 1.0（≤1.2）。
   */
  private compareMaxH(): number {
    const paneW = (REF_PHONE_W - SPACE.pageH * 2 - COMPARE_GAP) / 2;
    return Math.ceil(paneW / this.previewAspect());
  }

  // -------------------------------------------------------------------------
  // 外观
  // -------------------------------------------------------------------------
  // 玻璃参数唯一出口在 `theme/glass.ets`（设计文档 §1.4 / §2.1 规则 5）：
  // 本页悬浮件（菜单/条/弹层/提示/圆钮）统一 `glassBlur('overlay', hasImmersive)` +
  // `glassFillColor('overlay', hasImmersive)`，原页内私有 glassColor()/glassBlur() 已删。

  // -------------------------------------------------------------------------
  // 组件
  // -------------------------------------------------------------------------

  /**
   * 下拉里的一行：图标 + 名称 + 选中勾（v0.32.1）。
   * 选中项图标/文字用琥珀 + accentGhost 底：菜单展开时一眼能看出「现在看的是哪类」。
   */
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

  /**
   * 类别下拉的展开态（v0.32.1）。
   *
   * 为什么自己画而不 bindMenu：入口在 HDS 的 `content.menu` 里，那是 HDS 内部画的按钮，
   * 页面拿不到能当锚点的节点（`HdsNavigationIconOptions.componentId` 只是标识），
   * 而且 HDS 菜单项只能挂单击，做不出「展开后是三选一」。
   *
   * 层级：它是 HdsNavigation 的兄弟节点，压在列表之上、详情面板之下 —— 列表滚不动也无所谓，
   * 全屏透明遮罩本来就要吃掉「点外面收起」那一下。
   * 位置：钉在右上角，right = SPACE.pageH（与两页图标列同一个右边界），
   * top = 玻璃条下沿（`glassBarInset()` 再让 4vp 贴住标题行）。
   */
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
      // v0.30.7：档位钮搬到右下角后不再遮住说明文字，右侧让位取消（只留页边）。
      .padding({ left: SPACE.pageH, right: SPACE.pageH })
  }

  /**
   * 列表头：玻璃条让位 + 「胶囊让位 spacer」。
   *
   * 为什么整块搬进列表（v0.15.2）：`glassTitleBar` 的沉浸材质只认「HdsNavigation 的直接子节点是
   * 滚动容器」。原来这里是固定 Column 的首行 —— 列表被它挡在条子下面、永远滚不到条子底下，
   * 磨砂没有内容可糊（真机截图上就是纯黑）。现在让位那一段是透明占位、跟着列表一起滚走，
   * 材料行才能从条子底下穿过。
   * ★ v0.30.7：三段档位改成右下角悬浮圆钮后，列表顶部不再被遮挡，
   * 头块里**不再需要**给胶囊留 spacer（v0.30.6 的「胶囊高 + 10」已删）。
   * 列表底部仍靠 `GlassBottomTail` 保证最后一项能滚到圆钮上方。
   */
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
      // v0.59.22：分类条放在提示行下面、列表内容之上；配置模式（排序与显隐）不出现，
      // 否则筛选会把要拖的那几行藏起来。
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

  /**
   * 标题栏右上角（v0.32.1，用户：「把市场的胶片、边框、相纸也放到右上角去和配置一个层级的
   * 那种、改成下拉的、选中哪个就展示哪个」）。
   *
   * 数组顺序 = 屏上左→右：`[类别下拉] [配置]` —— 两者同一层级并排，配置仍在最右。
   * 下拉未展开时是一颗文字胶囊「胶片 ▾」（当前类别 + 小箭头）；展开后的三选一由
   * `kindMenuLayer` 画（原因见那里的注释）。
   *
   * 配置钮的图标：`slider_horizontal_2`（系统符号表里没有 _3 档的），配置态换 `checkmark` + 琥珀。
   * 为什么换符号而不是只改颜色：HDS 圆形图标钮自带底光，「白 → 琥珀」的字色差在真机上几乎看不出。
   */
  private titleMenu(): HdsNavigationMenuContentOptions {
    // 配置态右上角只保留「完成」：类别下拉与配置钮都收起，也不放任何破坏性动作
    // （删除/移出只留在底部操作条，用户：「右上角的配置怎么有个删除按钮这个删了，只能在下面操作」）。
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
    // 配方页签没有排序/显隐（官方只读、我的走长按菜单），配置钮直接不出现。
    if (this.isPreset()) return { value: [pick] };
    const menu: HdsNavigationMenuContentOptions = { value: [pick, config] };
    return menu;
  }

  /**
   * 分类胶囊（v0.59.22）：直接列出「全部 / 类型 / 品牌」，点哪个就只看哪个。
   * 一个视觉一个出口 —— 尺寸/圆角/字号全取 `theme/layout.ets#PILL`；
   * 选中 = `pillFill` 实心 + `pillText`，未选中 = 细描边 + 浅底 + `textSecondary`。
   * 视觉 28vp，热区上下各外扩 8 → 44（AGENTS §1.2）。
   *
   * v0.59.23：`on` 不能按值传参 —— `@Builder` 的按值参数变化不触发重绘，胶囊会一直停在
   * 首次渲染的样式（用户反馈「切换没有选中效果」）。选中态改为在 builder 内读状态
   * （`this.chipOn()`），与 `kindMenuItem`、`S2Editor#pillOn` 同一写法。
   */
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

  /**
   * 分类条：全部 + 类型 + 品牌。类型与品牌之间一根 1vp 竖线分隔。
   * 边框没有品牌（`brandOptions()` 为空）→ 只有类型；配方页是
   * 「全部 / 官方配方 / 我的配方 │ 题材…」——来源与题材正交，可叠加筛选。
   */
  @Builder
  categoryStrip() {
    Scroll() {
      Row({ space: PILL.gap }) {
        this.filterChip('全部', 'all', () => {
          this.clearFilter();
        })
        if (this.isPreset()) {
          ForEach(PRESET_SECTION_TITLES, (title: string) => {
            this.filterChip(title, 'g', () => {
              this.selectGroup(title);
            })
          }, (title: string) => `ps:${title}`)
          // v0.59.31：来源与题材之间一根竖线；题材是独立的单选维度（可与来源叠加）。
          if (this.presetCategoryOptions().length > 0) {
            Column()
              .width(1)
              .height(14)
              .backgroundColor(DARK.lineStrong)
              .margin({ left: SPACE.xs, right: SPACE.xs })
            ForEach(this.presetCategoryOptions(), (category: string) => {
              this.filterChip(category, 'c', () => {
                this.selectGenre(category);
              })
            }, (category: string) => `pc:${category}`)
          }
        } else {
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
  sectionHeader(title: string, count: number) {
    Row() {
      Text(title)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textSecondary)
        .letterSpacing(1)
        .layoutWeight(1)
      Text(`${count} ${this.unit()}`)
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

  @Builder
  checkBox(on: boolean, enabled: boolean) {
    Stack() {
      if (on) {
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
    .backgroundColor(on ? DARK.accent : Color.Transparent)
    // 未开放材料用虚线框 + 弱描边：不能勾，也不能看起来像「勾了又没生效」。
    .border({
      width: 1,
      color: enabled ? (on ? DARK.accentInk : DARK.lineStrong) : DARK.lineSubtle,
      style: enabled ? BorderStyle.Solid : BorderStyle.Dashed
    })
  }

  @Builder
  marketRow(row: MarketRow) {
    Row() {
      // 可点区域（缩略图 + 文案）：勾选框不在里面，就不存在「点勾选框把详情也点了」的问题。
      Row() {
        Image($rawfile(this.coverPath(row.id)))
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
        this.checkBox(row.on, row.available)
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
    .padding({ top: SPACE.l, bottom: SPACE.l })
    // v0.32.1：悬浮胶囊已删，右侧不再需要让位（勾选框回到 pageH 内边界）。
    .padding({ left: SPACE.pageH, right: SPACE.pageH })
    // 未开放材料整行减淡：一眼能看出「有这文材料，但现在用不了」。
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
        // 分组头不再吸顶：sticky 会把它钉在 y=0，也就是玻璃条底下，跟标题撞在一起。
        ListItem() {
          this.sectionHeader(sec.title, sec.rows.length)
        }
        ForEach(sec.rows, (row: MarketRow) => {
          ListItem() {
            this.marketRow(row)
          }
        }, (row: MarketRow) => `${row.id}_${row.on ? 1 : 0}`)
      // key 里带行数：分类筛掉一部分后 `sectionHeader` 的计数是按值传参（不会自己刷新），
      // 行数变化必须让这一项重建，否则分组头会一直显示筛选前的条数。
      }, (sec: MarketSection) => `${sec.title}_${sec.rows.length}`)
      // 最后一项不占手势：列表底 padding 换成等高的品牌尾巴，
      // 最后一行仍停在胶囊上方 8vp，胶囊下沿到屏底则露出一行字（不再是死黑）。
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
    // 到顶/到底的回弹 + 触感：Spring 的拉扯感本身还不够，配一下短促的边界信号。
    .onReachStart(() => {
      if (this.marketTouched) hapticBoundary();
    })
    .onReachEnd(() => {
      if (this.marketTouched) hapticBoundary();
    })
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
      // 只认竖向 pan：方向确定了就能在位移阈值（2vp）上立即认领手势，不与列表的竖向滚动拉词。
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
          // 手势被系统/列表打断也当正常结束：否则 draggingId 会一直亮着，后续点击判定跟着错乱。
          .onActionCancel(() => {
            this.dragEnd();
          })
      )

      Image($rawfile(this.coverPath(row.id)))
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
        this.checkBox(row.on, row.available)
      }
      .width(METRICS.touchMin)
      .height(METRICS.touchMin)
      .justifyContent(FlexAlign.End)
      .onClick(() => {
        this.toggleVisible(row.id);
      })
    }
    .width('100%')
    .height(CONFIG_ROW_H)
    // v0.32.1：右侧轨道随悬浮胶囊一起删（v0.32.0 的「勾选列不被遮挡」不再需要让位）。
    .padding({ left: SPACE.pageH, right: SPACE.pageH })
    .backgroundColor(this.draggingId === row.id ? DARK.bgRaised : Color.Transparent)
    .opacity(row.available ? 1 : 0.45)
    .border({ width: { bottom: 1 }, color: { bottom: DARK.lineSubtle } })
  }

  @Builder
  configList() {
    List({ space: 0, scroller: this.configScroller }) {
      ListItem() {
        this.headBlock()
      }
      ForEach(this.rows(), (row: MarketRow) => {
        ListItem() {
          this.configRow(row)
        }
      }, (row: MarketRow) => `${row.id}_${row.on ? 1 : 0}`)
      // 底部的全选/恢复默认原来是 Column 的固定尾行（列表因此在它上面被裁住，滚不到条子底下），
      // 现在进列表当最后一项，跟着列表滚。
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
    // 拖动中关掉手势滚动：List 的内置 pan 会比手柄的 PanGesture 先启动（它挂在祖先上，
    // 命中链一直在），关掉后手只能落到手柄上。程序化滚动（autoScroll 的 scrollBy）不受影响。
    .enableScrollInteraction(this.draggingId.length === 0)
    .onScrollIndex((first: number, last: number) => {
      this.firstRow = first;
      this.lastRow = last;
    })
    // 配置列表也有回弹：拖到首位/末尾时给边界触感（同 marketList 的闸门逻辑）。
    .onScrollStart(() => {
      this.configTouched = true;
    })
    .onReachStart(() => {
      if (this.configTouched) hapticBoundary();
    })
    .onReachEnd(() => {
      if (this.configTouched) hapticBoundary();
    })
    // 屏幕坐标边界：自动滚动的 60vp 边缘带按它算（写在页面里比写死屏高更稳，胶囊/手势条都能兼容）。
    .onAreaChange((_old: Area, now: Area) => {
      const top = Number(now.globalPosition.y);
      const h = Number(now.height);
      if (Number.isFinite(top) && Number.isFinite(h) && h > 0) {
        this.listTop = top;
        this.listBottom = top + h;
      }
    })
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
            this.selectAll();
          })
        Blank()
        Text('恢复默认')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.textSecondary)
          .height(METRICS.touchMin)
          .padding({ left: SPACE.m, right: SPACE.xs })
          .onClick(() => {
            this.restoreDefault();
          })
      }
      .width('100%')
      .height(METRICS.touchMin)
      .alignItems(VerticalAlign.Center)

      Text(`${this.visible.length} 项显示 · 至少 1 项`)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textTertiary)
        .width('100%')
        .margin({ bottom: SPACE.s })
    }
    .width('100%')
    // v0.32.1：右侧轨道随悬浮胶囊一起删。
    .padding({ left: SPACE.pageH, right: SPACE.pageH })
    .backgroundColor(glassFillColor('overlay', this.hasImmersive))
    .backgroundBlurStyle(glassBlur('overlay', this.hasImmersive))
    .border({ width: { top: 1 }, color: { top: DARK.lineSubtle } })
  }

  /**
   * 左原图 / 右成片（v0.32.0，用户 m13xxx：「市场里面的胶片详情页，最好是左边是原图，
   * 右边是该胶片的效果，用内置的样张照片来渲染」）。
   *
   * 两半用同一个 `previewAspect()`：右图是引擎出的尺寸，左图 `ImageFit.Cover` 按同一比例居中裁，
   * 于是「左原图裁成与胶片同比例」是字面意义上的同比例，不会拉伸，也不会一边高一边矮。
   * 高度不写死（以前的 208vp 大图）：由容器宽度 × 比例算出来，片门越窄图越高，文字区不被挤。
   *
   * v0.33.0：两半之间用 `SPACE.s` 的真间距，不再靠左半的 `border right` 当分割线 —— 1vp 的分隔
   * 在深色底上等于「零距离」，片门白边贴着原图就看不出边界。`layoutWeight(1)` 在 `Row` 的
   * `space` 之后分剩余宽度，所以总宽仍是 100%，不会溢出屏。
   */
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
        // 沙箱里的裸路径 Image 不认，必须补 `file://`（同 S2Editor 的 framePreviewSrc）。
        // 边框类的观感主体就是片门/齿孔：`Contain` 允许留边，宁可有空隙也不裁掉门边。
        Image(`file://${this.previewPath}`)
          .width('100%')
          .height('100%')
          .objectFit(this.kind === 2 ? ImageFit.Contain : ImageFit.Cover)
      } else if (this.previewState === 3) {
        // 降级：右侧白色块 + 一行小字，左侧原图照常显示（不能两边都空）。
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
    // 折叠屏合规：宽度仍由 layoutWeight 撑满，高度被「最窄屏高」卡住，不再随屏宽线性增长。
    // 宽屏时 `ImageFit.Cover` 上下裁切（边框的 `Contain` 居中留边），两图仍等宽等高。
    .constraintSize({ maxHeight: this.compareMaxH() })
    // 边框类的成片留一圈哑光边：片门白边/齿孔不贴着圆角裁切边，左原图不受影响（仍铺满）。
    .padding(this.kind === 2 && !original ? FRAME_MATTE_PAD : 0)
    // 内边距露出的底：胶片/相纸的图铺满整块看不出区别，边框类那圈就是哑光边。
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
          this.detailId = '';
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

            Toggle({ type: ToggleType.Switch, isOn: this.isVisible(this.detailId) })
              .selectedColor(DARK.accent)
              .switchPointColor(DARK.bgBase)
              .onChange((isOn: boolean) => {
                this.setDetailVisible(isOn);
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
            this.detailId = '';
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

  // -------------------------------------------------------------------------
  // 配方页签 UI
  // -------------------------------------------------------------------------

  /** 配方页的头：玻璃条让位 + 说明 + 「导入配方」按钮（材料的 headBlock 不带按钮）。 */
  @Builder
  presetHead() {
    Column() {
      Row()
        .width('100%')
        .height(glassBarInset())
      Row({ space: SPACE.m }) {
        Text(this.kindHint())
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
        // 视觉 32vp，热区 44vp（AGENTS §1.2）。
        .responseRegion({ x: 0, y: -6, width: '100%', height: 44 })
        .onClick(() => {
          this.importPreset();
        })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .padding({ left: SPACE.pageH, right: SPACE.pageH, top: SPACE.xs, bottom: SPACE.s })
      // v0.59.22：配方页的分类条（官方配方 / 我的配方），与材料页同一套胶囊与筛选语义。
      Column() {
        this.categoryStrip()
      }
      .width('100%')
      .padding({ left: SPACE.pageH, right: SPACE.pageH, bottom: SPACE.s })
    }
    .width('100%')
  }

  /** M6：卡片 onError → 作废内存/磁盘缓存并重新入队，避免本次进程内永远显示「示例」。 */
  private invalidatePreview(key: string): void {
    presetPreviewService.invalidate(key);
    const card = this.presetCardByKey(key);
    if (card === null) {
      this.markPresetStage(key, 'sample');
      return;
    }
    const context = getContext(this) as common.UIAbilityContext;
    // 重渲期间继续显示随包封面；不能退回 'loading' 留一块空白。
    // 审计 13：只有官方配方有随包封面，「我的配方」直接退样张（原来先置 cover →
    // `$rawfile` 加载失败 → onError 再退样张，每次刷新闪一下）。
    this.markPresetStage(key, this.hasBundledCover(key) ? 'cover' : 'sample');
    presetPreviewService.preview(context, `${context.filesDir}/latent.log`, key, card.body,
      (result: PresetPreviewResult): void => {
        this.onPresetPreview(key, result);
      });
  }

  @Builder
  presetCard(card: PresetCard) {
    Column() {
      Stack({ alignContent: Alignment.TopStart }) {
        if (this.presetStageOf(card.key) === 'cache' && this.presetThumbOf(card.key).length > 0) {
          // 一级：已渲好的 320px 缓存图。
          // 沙箱裸路径 Image 不认（会走 $rawfile/资源查找并报 `GetAsset failed`），必须补 `file://`。
          Image(`file://${this.presetThumbOf(card.key)}`)
            .width('100%')
            .height(PRESET_THUMB_H)
            .objectFit(ImageFit.Cover)
            .borderRadius(RADIUS.control)
            .onError(() => {
              // 文件被清掉/损坏：M6 先作废缓存再重渲，重渲完成前退到样张。
              this.invalidatePreview(card.key);
            })
        } else if (this.presetStageOf(card.key) === 'cover') {
          // 一级（随包）：官方配方封面，构建期真渲，首屏不等引擎。
          Image($rawfile(`${PRESET_COVER_RAWFILE_DIR}/${card.key}.jpg`))
            .width('100%')
            .height(PRESET_THUMB_H)
            .objectFit(ImageFit.Cover)
            .borderRadius(RADIUS.control)
            .onError(() => {
              // 内置封面缺失/损坏：退到样张，至少不是空白。
              this.markPresetStage(card.key, 'sample');
            })
        } else if (this.presetStageOf(card.key) === 'sample') {
          // 二级：样张占位（不冒充配方效果，右下角叠「示例」）。
          Image($rawfile(PRESET_SAMPLE_RAWFILE))
            .width('100%')
            .height(PRESET_THUMB_H)
            .objectFit(ImageFit.Cover)
            .borderRadius(RADIUS.control)
            .onError(() => {
              this.markPresetStage(card.key, 'none');
            })
        } else if (this.presetStageOf(card.key) === 'none') {
          // 三级：连样张都取不到 —— 深色底 + 首字 + 「暂无预览」。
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
          // 加载态：渲染排队中，0.4 透明度 + 16vp 小号进度，不留空白。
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
        // 角标：官方 / 我的。文字不是图标 → 不涉及 §1.1 的 8vp 图标下限。
        Text(card.official ? '官方' : '我的')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(card.official ? DARK.accentInk : DARK.textSecondary)
          .padding({ left: SPACE.xs, right: SPACE.xs, top: 1, bottom: 1 })
          .borderRadius(2)
          .backgroundColor(card.official ? DARK.accentGhost : DARK.bgBase)
          .margin({ left: SPACE.xs, top: SPACE.xs })
        // 二级回退的「示例」角标：压低误导（这不是该配方的成片）。
        if (this.presetStageOf(card.key) === 'sample') {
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
      this.presetDetailKey = card.key;
    })
    .gesture(LongPressGesture({ repeat: false, duration: 420 }).onAction(() => {
      this.menuCardKey = card.key;
    }))
  }

  @Builder
  presetList() {
    List({ space: 0, scroller: this.marketScroller }) {
      ListItem() {
        this.presetHead()
      }
      ForEach(this.presetSections(), (sec: PresetSection) => {
        ListItem() {
          this.sectionHeader(sec.title, sec.cards.length)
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
        ForEach(this.presetRows(sec.cards), (pair: PresetCard[], index: number) => {
          ListItem() {
            Row({ space: PRESET_CARD_GAP }) {
              this.presetCard(pair[0])
              if (pair.length > 1) {
                this.presetCard(pair[1])
              } else {
                // 奇数张的空位，保持卡片半宽。
                Column().layoutWeight(1)
              }
            }
            .width('100%')
            .alignItems(VerticalAlign.Top)
            .padding({ left: SPACE.pageH, right: SPACE.pageH, bottom: PRESET_CARD_GAP })
          }
        }, (pair: PresetCard[], index: number) => this.presetRowKey(sec.title, pair, index))
      }, (sec: PresetSection) => this.presetSectionKey(sec))
      // 题材筛出 0 条时不能只剩一条空列表：给一句可执行的提示（点「全部」回全量）。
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

  /** 长按菜单（自绘底部动作条）：与项目其它弹层一致，不引入系统 ContextMenu。 */
  @Builder
  presetMenuLayer() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(DARK.overlay)
        .onClick(() => {
          this.menuCardKey = '';
        })

      if (this.presetCardByKey(this.menuCardKey) !== null) {
        Column({ space: 0 }) {
          Text((this.presetCardByKey(this.menuCardKey) as PresetCard).name)
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.captionSize)
            .fontColor(DARK.textPrimary)
            .width('100%')
            .padding({ left: SPACE.l, right: SPACE.l, top: SPACE.m, bottom: SPACE.m })
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          this.menuRow('加入我的配方', true)
          if (!(this.presetCardByKey(this.menuCardKey) as PresetCard).official) {
            this.menuRow('重命名', false)
            this.menuRow('设为封面', false)
          }
          this.menuRow('导出文件', false)
          this.menuRow('分享', false)
          if (!(this.presetCardByKey(this.menuCardKey) as PresetCard).official) {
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
          this.presetDetailKey = '';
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

      if (this.presetCardByKey(this.presetDetailKey) !== null) {
        Scroll() {
          Column({ space: SPACE.m }) {
            // 详情大图：与卡片同一套三级回退；必须 Contain + 深灰底（避免黑块）。
            Stack({ alignContent: Alignment.Center }) {
              if (this.presetStageOf(this.presetDetailKey) === 'cache'
                && this.presetThumbOf(this.presetDetailKey).length > 0) {
                // 沙箱裸路径 Image 不认，必须补 `file://`（卡片同款）。
                Image(`file://${this.presetThumbOf(this.presetDetailKey)}`)
                  .width('100%')
                  .height('100%')
                  .objectFit(ImageFit.Contain)
                  .onError(() => {
                    this.invalidatePreview(this.presetDetailKey);
                  })
              } else if (this.presetStageOf(this.presetDetailKey) === 'cover') {
                Image($rawfile(`${PRESET_COVER_RAWFILE_DIR}/${this.presetDetailKey}.jpg`))
                  .width('100%')
                  .height('100%')
                  .objectFit(ImageFit.Contain)
                  .onError(() => {
                    this.markPresetStage(this.presetDetailKey, 'sample');
                  })
              } else if (this.presetStageOf(this.presetDetailKey) === 'sample') {
                Image($rawfile(PRESET_SAMPLE_RAWFILE))
                  .width('100%')
                  .height('100%')
                  .objectFit(ImageFit.Contain)
                  .onError(() => {
                    this.markPresetStage(this.presetDetailKey, 'none');
                  })
              } else if (this.presetStageOf(this.presetDetailKey) === 'none') {
                Column({ space: 2 }) {
                  Text((this.presetCardByKey(this.presetDetailKey) as PresetCard).name.substring(0, 1))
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
              if (this.presetStageOf(this.presetDetailKey) === 'sample') {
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
              Text((this.presetCardByKey(this.presetDetailKey) as PresetCard).name)
                .fontFamily(FONT_FAMILY)
                .fontSize(TYPE.titleSize)
                .fontColor(DARK.textPrimary)
                .fontWeight(FontWeight.Medium)
                .layoutWeight(1)
              Text((this.presetCardByKey(this.presetDetailKey) as PresetCard).official ? '官方' : '我的')
                .fontFamily(FONT_FAMILY)
                .fontSize(TYPE.microSize)
                .fontColor((this.presetCardByKey(this.presetDetailKey) as PresetCard).official
                  ? DARK.accentInk : DARK.textSecondary)
                .padding({ left: SPACE.xs, right: SPACE.xs, top: 1, bottom: 1 })
                .borderRadius(2)
                .border({ width: 1, color: DARK.lineSubtle })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            Text((this.presetCardByKey(this.presetDetailKey) as PresetCard).meta)
              .fontFamily(FONT_FAMILY)
              .fontSize(TYPE.captionSize)
              .fontColor(DARK.textSecondary)
              .width('100%')

            if ((this.presetCardByKey(this.presetDetailKey) as PresetCard).desc.length > 0) {
              Text((this.presetCardByKey(this.presetDetailKey) as PresetCard).desc)
                .fontFamily(FONT_FAMILY)
                .fontSize(TYPE.bodySize)
                .fontColor(DARK.textSecondary)
                .lineHeight(TYPE.bodyLine)
                .width('100%')
            }

            Column({ space: SPACE.xs }) {
              ForEach(this.presetParamLines(this.presetCardByKey(this.presetDetailKey) as PresetCard),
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
                  this.applyPreset(this.presetCardByKey(this.presetDetailKey) as PresetCard);
                })
            }

            if ((this.presetCardByKey(this.presetDetailKey) as PresetCard).official) {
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
                  this.copyToMine(this.presetCardByKey(this.presetDetailKey) as PresetCard, false);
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
                  this.exportPreset(this.presetCardByKey(this.presetDetailKey) as PresetCard);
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
                  this.sharePreset(this.presetCardByKey(this.presetDetailKey) as PresetCard);
                })
            }
            .width('100%')

            if (!(this.presetCardByKey(this.presetDetailKey) as PresetCard).official) {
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
                  this.confirmDelete(this.presetCardByKey(this.presetDetailKey) as PresetCard);
                })
            }
          }
          .width('100%')
          // 配方详情没有固定底栏，最后一个按钮就是「导出文件 / 分享」：滚动区底部必须
          // 让出整颗胶囊 + 8vp 呼吸，否则滚到底时按钮仍被底部胶囊压住一半（v0.52.0）。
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

  /** 重命名弹层：自绘（不用 TextInputDialog，项目统一玻璃风格）。 */
  @Builder
  renameLayer() {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(DARK.overlay)
        .onClick(() => {
          this.renameId = '';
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
              this.renameId = '';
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
      HdsNavigation() {
        // 为什么这里只剩一个滚动容器（v0.15.2）：沉浸材质要求 HdsNavigation 的直接子节点就是滚动容器。
        // 顶部分级导航（chip 行）和底部操作条都已下沉进列表，见 headBlock() / configList()。
        if (this.configMode) {
          this.configList()
        } else if (this.isPreset()) {
          this.presetList()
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
      // ★ v0.30.4：把这条列表交给官方条子，滚动时才会画那道渐变磨砂（见 marketScroller 注释）。
      .bindToScrollable(this.configMode ? [this.configScroller] : [this.marketScroller])
      // v0.27.0：不让 HDS 把状态栏高度算第二遍（标题上方那条 ≈44vp 空带就是它）。
      .ignoreLayoutSafeArea(GLASS_SAFE_AREA_TYPES, GLASS_SAFE_AREA_EDGES)
      // 内容从玻璃条底下穿过去（`glassTitleBar` 里没打开 enableComponentSafeArea），
      // 所以条子那一段的高度由页面自己让出来。
      .backgroundColor(Color.Transparent)
      .width('100%')
      .height('100%')

      // 底部滚动软边（R10）：材料卡在窗口底边不被硬切。
      // 层级压在 HdsNavigation 之上、kindMenu 与详情面板之下（后两者要能盖住它）。
      EdgeFadeBottom()

      // ★ v0.32.1：类别从「右下角竖排三颗悬浮胶囊」改成标题栏的「下拉」
      // （用户：「…改成下拉的那种选中那个就展示哪个」）。
      // 下拉是页面级覆盖层：HDS 的菜单项只能挂单击，展开态做不出三选一（见 kindMenuLayer）。
      if (this.kindMenu) {
        this.kindMenuLayer()
      }

      if (this.detailId.length > 0) {
        this.detailPanel()
      }

      // 配方详情（与材料详情互斥：切页签时两者都会被清空）。
      if (this.presetDetailKey.length > 0) {
        this.presetDetailPanel()
      }

      if (this.menuCardKey.length > 0) {
        this.presetMenuLayer()
      }

      if (this.renameId.length > 0) {
        this.renameLayer()
      }

      // 拒绝提示（至少 1 项 / 未开放）：压在胶囊上方，不接管触摸。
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

      // 新手教程最后一步：锚定右上角「配置」，说明它决定编辑器里出现哪些材料。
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
          onFinish: (completed: boolean) => {
            setTourSeen(prefsTourStore(getContext(this) as common.UIAbilityContext), true);
            tourFlow.stop();
            this.tourOn = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    // 挖孔兜底：整页下移「挖孔超出状态栏」那一段（软边/下拉/详情层一并下移）。
    .padding({ top: cutoutShift() })
    .backgroundColor(DARK.bgBase)
  }
}

/** m14：按扩展名取真实 UTD；系统不认识 `.latentpreset` 时回落到通用文件类型。 */
function presetShareUtd(): string {
  try {
    return utd.getUniformDataTypeByFilenameExtension('.latentpreset',
      utd.UniformDataType.FILE);
  } catch (error) {
    return utd.UniformDataType.FILE;
  }
}

/** 片门 id → 中文短名（配方详情用；与 `FRAME_FORMATS.label` 同一来源）。 */
function frameLabelOf(frameId: string): string {
  for (let i = 0; i < FRAME_FORMATS.length; i++) {
    if (FRAME_FORMATS[i].id === frameId) return FRAME_FORMATS[i].label;
  }
  return frameId;
}
