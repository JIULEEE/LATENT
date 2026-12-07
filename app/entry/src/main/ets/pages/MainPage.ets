/**
 * 做什么：应用根页面 —— 首页（S1）、市场（S7）、设置（S6）共享一个悬浮胶囊 Tab。
 * 依赖谁：pages/S1Home、pages/S7Market、pages/S6Settings、@kit.UIDesignKit。
 * 被谁用：S0Splash 预热完成后 `router.replaceUrl` 进来。
 *
 * 编辑器 S2 不在这套 Tab 里：它是独立压栈页，进出时胶囊自动消失（设计 07 §1）。
 */
import {
  hdsMaterial,
  HdsBarWidthRangeOptions,
  HdsTabs,
  HdsTabsController,
  HdsTabsFloatingStyle
} from '@kit.UIDesignKit';
import { common } from '@kit.AbilityKit';
import { S1Home } from './S1Home';
import { S6Settings } from './S6Settings';
import { S7Market } from './S7Market';
import { GLASS_SAFE_AREA_EDGES, GLASS_SAFE_AREA_TYPES, safeBottomInset } from '../components/GlassTopBar';
// v0.52.1：教程浮层移到 S2Editor 页内（OverlayManager 会吞掉洞口点击，见 B1）。
import { prefsTourStore, restartTourFlow } from '../services/tour';
// 转场时长：按窗口宽分档（<600vp 220 / ≤840vp 250 / >840vp 300），见 model/pageMotionMath.ets。
import { pageCurve, pageMotionDuration } from '../components/motion';
import { hapticTick, initHaptics } from '../services/haptics';
import { DARK, FONT_FAMILY } from '../theme/tokens';
// 底栏兜底底色随皮肤（v0.57.2：页面内浮层不再写死深色），唯一出口在 theme/glass。
import { glassFill } from '../theme/glass';
// 底栏几何的唯一来源在 `components/GlassBottomTail.ets`（尾巴要与条高/下沿距同源，否则就是 v0.35.1 那个 bug）。
import { TAB_BAR_HEIGHT, TAB_BAR_LIFT } from '../components/GlassBottomTail';
import { APP_KEY } from '../model/appKeys';

/**
 * 底栏胶囊高度 / 离屏底的距离（vp）。
 *
 * ★ v0.35.3 更正（用户 m14761，verbatim）：「我说的不是tab的高度减半，tab恢复会之前的高度，
 *   我说的是tab距离底部的高度减半就是和 GlintPlayer 这个项目一样」。
 *   ⇒ v0.35.1 把**条高**从 56 砍到 28 是误解，本版改回 **56**；
 *     真正要减半的是**胶囊下沿到屏幕底的距离**：16 → **8**（`safeBottom + 8`，与 GlintPlayer
 *     `DlnaControlBar.ets:167` 的 `return this.safeBottom + lift + 8;` 同一语义）。
 *   ⇒ 条高回来了，底栏项也跟着回到**竖排**（图标 22vp + 文字 9vp，v0.34.x 观感）：
 *     v0.35.1 的横排只是「28vp 里竖排放不下」的权宜，现在没有那个约束了。
 *
 * ★ 与 S2Editor 的胶囊**不共用**：编辑器那颗（`S2Editor.ets:96` 的 `BAR_HEIGHT = 50`）一直是独立常量，
 *   靠的是双反像素级对齐的手感，本版只改首页/市场/设置这三页的导航栏；
 *   拆开是有意的，后续不要再「统一回去」。
 */
const BAR_HEIGHT = TAB_BAR_HEIGHT;          // 56vp：条本身的高度，**不再减半**
const BAR_BOTTOM_MARGIN = TAB_BAR_LIFT;     // 8vp：胶囊下沿再往上抬的一截（+ safeBottomInset()）
/**
 * 底栏项：**竖排**图标 + 文字（v0.35.3 恢复）。
 * 56vp 里 HDS 给的 tab 内容盒约 48vp，22 + 4 间距 + 12 行高 = 38vp，装得下且不裁切
 * （28vp 时内容盒只剩 20vp，竖排物理放不下，v0.35.1 才临时改成横排）。
 */
const TAB_ICON_SIZE = 22;
const TAB_LABEL_SIZE = 9;
const TAB_LABEL_LINE = 12;

@Entry
@ComponentV2
struct MainPage {
  @Local currentTab: number = 0;
  @Local hasImmersive: boolean = false;
  /** 每次页面重新可见就 +1，首页据此重读项目元数据（编辑器可能刚写了 preview.jpg）。 */
  @Local homeToken: number = 0;
  /** 返回键信号：+1 让市场页关掉详情/配置面板（同页覆盖层，不靠路由）。 */
  @Local marketCloseTick: number = 0;
  /** 存储页清完会把 AppStorage 的 storageRev 推到新值，设置页入口行据此重算数字。 */
  @Local storageRev: number = 0;
  /** 本页是否在前台：push 到编辑器后 onPageHide，首页教程据此暂停（不写 seen）。 */
  @Local pageVisible: boolean = true;
  private tabsCtl: HdsTabsController = new HdsTabsController();
  /** 构造时算好的转场时长（ms）：`animationDuration` 只吃一个数，宽度在进程内不会变。 */
  private tabMs: number = pageMotionDuration();
  aboutToAppear(): void {
    // V2 组件不支持 @StorageProp：EntryAbility 在 loadContent 前已写好 AppStorage。
    this.hasImmersive = AppStorage.get<boolean>(APP_KEY.HAS_IMMERSIVE) ?? false;
    // 触感总开关的首次读取：根页先 init，后面的 S1/S6/S7 只读内存里的值。
    initHaptics(getContext(this) as common.UIAbilityContext);
  }

  /** 从编辑器 `router.back()` 回来：刷新首页卡片。 */
  onPageShow(): void {
    this.pageVisible = true;
    this.homeToken = Date.now();
    // 从「存储与清理」返回时也走到这里：把新版本号传下去，让设置页重算「可清理 X」。
    this.storageRev = AppStorage.get<number>(APP_KEY.STORAGE_REV) ?? 0;
    // 教程从编辑器走到市场步骤：编辑器置位，这里负责真正切页签。
    const goMarket = AppStorage.get<boolean>(APP_KEY.TOUR_GO_MARKET) ?? false;
    if (goMarket) {
      AppStorage.setOrCreate<boolean>(APP_KEY.TOUR_GO_MARKET, false);
      this.currentTab = 1;
    }
  }

  /** 设置页「新手教程」行：重置标记后切回首页，教程立即从 1/6 重放。 */
  private restartTour(): void {
    const context = getContext(this) as common.UIAbilityContext;
    // 教程只在首页运行；清标记后切首页，S1Home 的 active / reloadToken 会重新排期。
    // 必须连跨页进度一起重置：教程中途退出过的话 tourFlow 里 homeDone 还是 true，
    // 只清 seen 首页不会重放（见 services/tour.restartTourFlow）。
    restartTourFlow(prefsTourStore(context));
    this.currentTab = 0;
    this.homeToken += 1;
  }

  /**
   * 系统返回键：@Entry 在这里兜住。
   * 市场页的详情/配置面板是同页覆盖层，不是路由——不拦的话系统直接退 App（v0.15.0 的 bug）。
   * 面板开着 → 让 S7Market 关掉并吞掉返回；没开 → 返回 false，交回系统照旧退。
   */
  /** 页面被编辑器盖住：教程暂停、保留进度（不写 seen）。 */
  onPageHide(): void {
    this.pageVisible = false;
  }

  onBackPress(): boolean {
    if (this.currentTab === 1) {
      const open = AppStorage.get<boolean>(APP_KEY.MARKET_PANEL_OPEN) ?? false;
      if (open) {
        this.marketCloseTick += 1;
        return true;
      }
    }
    return false;
  }

  /**
   * 液态玻璃：与 S2Editor.floatingStyle() 同一份写法（immensive 材质 / 模糊兜底）。
   * 这里不自己发明参数，改一处就得改两处。
   */
  private floatingStyle(): HdsTabsFloatingStyle {
    const width: HdsBarWidthRangeOptions = {
      smallWidth: 300,
      mediumWidth: 380,
      largeWidth: 460
    };
    if (this.hasImmersive) {
      return {
        barWidth: width,
        // ★ v0.30.1：统一读 safeBottomInset()（= max(避让区, 28)）。隐藏系统栏后避让区归零时
        //   胶囊不能落到 14vp（手势热区里）；这里与 S2Editor 共用同一个出口。
        barBottomMargin: Math.round(BAR_BOTTOM_MARGIN + safeBottomInset()),
        lightColor: DARK.accentGhost,
        systemMaterialEffect: {
          materialType: hdsMaterial.MaterialType.IMMERSIVE,
          materialLevel: hdsMaterial.MaterialLevel.EXQUISITE
        }
      };
    }
    return {
      barWidth: width,
      barBottomMargin: Math.round(BAR_BOTTOM_MARGIN + safeBottomInset()),
      lightColor: DARK.accentGhost
    };
  }

  /** 兜底模糊：immersive 材质不可用时 HdsTabs 的默认底会给一层浅色板，这里显式接管。 */
  private barEffect(): BackgroundEffectOptions {
    if (this.hasImmersive) {
      return { radius: 0, color: 'rgba(0,0,0,0)' };
    }
    return { radius: 36, saturation: 1.45, brightness: 1.05, color: glassFill() };
  }

  /**
   * 底栏项：竖排图标 + 文字，选中态用颜色区分（图标切 `_fill` 变体 + 琥珀）。
   * 走自绘 builder 而不是 `BottomTabBarStyle`：这样尺寸是显式常量（22 / 9 / 行高 12），
   * dump 里 6 个节点的 bounds 可逐一核对，不受 HDS 缺省值换代影响。
   */
  @Builder
  tabItem(idx: number, normal: Resource, selected: Resource, text: string) {
    Column({ space: 4 }) {
      SymbolGlyph(this.currentTab === idx ? selected : normal)
        .fontSize(TAB_ICON_SIZE)
        .fontColor([this.currentTab === idx ? DARK.accentInk : DARK.textSecondary])
      Text(text)
        .fontSize(TAB_LABEL_SIZE)
        .lineHeight(TAB_LABEL_LINE)
        .fontFamily(FONT_FAMILY)
        .fontColor(this.currentTab === idx ? DARK.accentInk : DARK.textSecondary)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
  }

  // AGENTS §1.4：S0Splash → MainPage 首跳也要渐变，不能单帧瞬切。
  pageTransition() {
    // v0.46.2：临时/长期保留的转场实测日志（AGENTS §1.4 验收口径）。
    PageTransitionEnter({ duration: 320, curve: pageCurve() }).opacity(0)
      .onEnter((type: RouteType, progress: number) => {
        if (progress <= 0) console.info(`[MOTION] enter MainPage start t=${Date.now()}`);
        if (progress >= 1) console.info(`[MOTION] enter MainPage end t=${Date.now()}`);
      });
    PageTransitionExit({ duration: 320, curve: pageCurve() }).opacity(0)
      .onExit((type: RouteType, progress: number) => {
        if (progress <= 0) console.info(`[MOTION] exit MainPage start t=${Date.now()}`);
        if (progress >= 1) console.info(`[MOTION] exit MainPage end t=${Date.now()}`);
      });
  }

  build() {
    HdsTabs({ controller: this.tabsCtl, index: this.currentTab }) {
      TabContent() {
        S1Home({ reloadToken: this.homeToken, active: this.pageVisible && this.currentTab === 0 })
      }
      .tabBar(this.tabItem(0, $r('sys.symbol.house'), $r('sys.symbol.house_fill'), '首页'))

      // 市场夹在首页与设置中间（用户 2026-11-04 定死的位置）。
      // ★ v0.15.2：原来用的 circle_grid_2x2 字形自带巨大内边距，墨迹只有同字号其它图标的一半
      // （真机 dumpLayout + 像素量测：82px 框里只有 36×36 墨迹，首页/设置是 73×69 / 69×72），
      // 用户反馈「市场图标太小」。换成墨迹比 ~93% 的 square_grid_2x2（同类里 67×66），
      // 与 house/gearshape 视觉同级；选中态仍只靠颜色区分（`_fill` 变体不保证存在）。
      TabContent() {
        S7Market({ closeTick: this.marketCloseTick, active: this.pageVisible && this.currentTab === 1 })
      }
      .tabBar(this.tabItem(1, $r('sys.symbol.square_grid_2x2'), $r('sys.symbol.square_grid_2x2'), '市场'))

      TabContent() {
        S6Settings({ storageRev: this.storageRev, onRestartTour: () => {
          this.restartTour();
        } })
      }
      .tabBar(this.tabItem(2, $r('sys.symbol.gearshape'), $r('sys.symbol.gearshape_fill'), '设置'))
    }
    .barOverlap(true)
    .barPosition(BarPosition.End)
    .barHeight(BAR_HEIGHT)
    .barFloatingStyle(this.floatingStyle())
    .barBackgroundColor(Color.Transparent)
    .barBackgroundEffect(this.barEffect())
    .scrollable(false)
    // 底栏切内容：不写就是 0ms 瞬切（tabs.d.ts 缺省值），用户反馈的"切换页面没动画"就是这里。
    // 时长按窗口宽分档（220/250/300，见 pageMotionDuration）：220ms 而非 MOTION.quick(160)
    // 是因为整页横向位移 160ms 观感偏急；折叠屏/平板加宽后位移动幅更大，需要更多时间。
    .animationDuration(this.tabMs)
    .onChange((index: number) => {
      // 换页签的触感：只在真的换页时振（点当前页签的 onChange 不会回调，但防御一下）。
      if (index !== this.currentTab) {
        hapticTick();
      }
      this.currentTab = index;
      // 切回首页时刷新一次：设置里「用内置样张打开编辑器」把 uri 留在 AppStorage，
      // S1Home 的 @Monitor('reloadToken') 是唯一能在 tab 内被叫醒的地方。
      if (index === 0) {
        this.homeToken += 1;
      }
      if (index === 2) {
        this.storageRev = AppStorage.get<number>(APP_KEY.STORAGE_REV) ?? 0;
      }
    })
    .width('100%')
    .height('100%')
    .ignoreLayoutSafeArea(GLASS_SAFE_AREA_TYPES, GLASS_SAFE_AREA_EDGES)
    .backgroundColor(DARK.bgBase)
  }
}
