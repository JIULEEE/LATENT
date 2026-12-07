/**
 * 做什么：设置 →「编辑界面说明」详页（v0.30.8 改版）。
 *         顶部一条液态玻璃标题条；条下是**分组 chip 行**，内容区是 **Swiper**：
 *         左右滑动换分组、点 chip 也换分组，两边双向同步。
 *         每条参数是一张**图文卡**：图标 + 参数名 + 迷你示意图 + 三段文案
 *         （是什么 / 调大调小 / 建议），排版与编辑器的「!」弹框（components/ParamHelpSheet.ets）同构。
 * 依赖谁：model/editorGuide（文案 + 图形元数据的唯一来源）、components/GlassTopBar、theme/tokens、
 *         components/motion、@kit.UIDesignKit（HdsNavigation）。
 * 被谁用：S6Settings 的「编辑界面说明」行（router.pushUrl）。
 *
 * ★ 为什么页面里一条文案都不写：`what / effect / advice` 全在 model/editorGuide.ets；
 *   图标、示意类型、建议区间也在同一文件的 GUIDE_VISUALS 里，条数与数据条数一一对应。
 * ★ 为什么 chip 行是覆盖层、而不是 Column 的第一行（v0.30.8）：
 *   `glassTitleBar` 的沉浸磨砂要有**内容从条子底下穿过**才不是纯色带（见 GlassTopBar 顶部注释）。
 *   把 chip 行做成覆盖层、再把列表的让位 spacer 放进**列表内部**，列表滚上去时内容就真的
 *   从条子底下穿过去了；反过来（让位写在最外层 Column 的 padding 上）内容永远到不了条下。
 * ★ v0.31.0：chip 行**不再有不透明的黑底**。原来 `.backgroundColor(DARK.bgBase)` 让它在
 *   滚动时变成一整块纯色矩形（用户报「滑动内容的时候那个按钮周边都是黑色的 / 那一排都是黑色的」），
 *   现在改成「玻璃条下沿的页面底色 → 全透明」的渐变软底（`chipScrim()`）：卡片是淡出，
 *   chip 行没有硬边，chip 胶囊自己带底色，文字照样清楚。
 * ★ v0.31.0：`HdsNavigation` 的直接子节点必须是**滚动容器**（Swiper）。中间再套一层 Stack 时
 *   HDS 拿不到「内容在条下滚动」的信号，条子停在 `rgba(0,0,0,0)` 的 originalStyle 上，
 *   卡片滚上来直接压在标题字上（用户截图里的「残影字形」）。chip 行与软底于是都挪到
 *   `HdsNavigation` **外面**当兄弟层 —— 与 S6Settings / AboutPage 的 EdgeFade 摆法一致。
 * ★ v0.33.2（本轮）：上一条只说对了一半 —— `Swiper` 是**横向**容器，压根不产生竖向位移，
 *   所以「直系子节点是滚动容器」这条默认路径对横向容器无效，条子仍然停在透明档。
 *   正解是官方接口 `HdsNavigation.bindToScrollable(Array<Scroller>)`：给每一组各建一个竖向
 *   `Scroller`（`groupScrollers`）交给它，条子才收得到「内容在条下滚动」的信号。
 *   详见 `build()` 顶部那段可判定的验证注释。
 * ★ 为什么用 Swiper 而不是 Tabs：Tabs 的 `barMode` 会自带一条可视 tab 条，和自绘 chip 行重影；
 *   Swiper 只负责翻页手势，chip 选中态完全由 `groupIndex` 一处决定。
 * ★ v0.33.1：接上 `EdgeFadeBottom()`（R10 遗留 §4）——末尾提示行滚到底不再被窗口底边硬切。
 *   摆法照 S6Settings / AboutPage：滚动容器的**兄弟**层，层级在 `chipScrim()`/`chipBar()` 之下。
 */
import { HdsNavigation, HdsNavigationTitleMode } from '@kit.UIDesignKit';
import { EdgeFadeBottom } from '../components/EdgeFade';
import {
  cutoutShift,
  glassBarInset,
  GLASS_BAR_BREATH,
  GLASS_SAFE_AREA_EDGES,
  GLASS_SAFE_AREA_TYPES,
  glassTitleBar
} from '../components/GlassTopBar';
import { pageCurve } from '../components/motion';
import { APP_KEY } from '../model/appKeys';
import { GroupHelpSheet } from '../components/GroupHelpSheet';
import { hapticBoundary, hapticTick } from '../services/haptics';
import {
  EDITOR_GUIDE,
  GuideEntry,
  GuideGroup,
  GuideVisual,
  GUIDE_ITEMS,
  guideVisual,
  groupSummary,
  VISUAL_CHOICE,
  VISUAL_SLIDER,
  VISUAL_SWITCH
} from '../model/editorGuide';
import { DARK, FONT_FAMILY, METRICS, MOTION, RADIUS, SPACE, TYPE } from '../theme/tokens';
import { glassBlur, glassBorderColor, glassBorderWidth, glassFillColor } from '../theme/glass';

/**
 * v0.51.0：分组从 7 组涨到 8 组，单行横滑会把「市场与配方」藏到屏幕外。
 * 改成**两行 chip 带**（每行高 44），8 组正好 4 + 4；仍可各自横滑，不会挤压字号与热区。
 * 覆盖层（`chipScrim()`）与列表让位 spacer 共用 CHIP_BAR_H 这个总高。
 */
const CHIP_ROW_H = 44;
/** 每行最多几组：等于组数的一半向上取整，新增分组时自动重排。 */
const CHIP_SPLIT = Math.ceil(EDITOR_GUIDE.length / 2);
const CHIP_BAR_H = CHIP_ROW_H * 2;
/** 分组「!」直径：与 S2Editor 材料卡 BADGE_SIZE 同款（18vp 圆 + 「!」+ 44vp 热区）。 */
const GROUP_HELP_BADGE: number = 18;
/**
 * 分组「!」的可点容器边长（AGENTS §1.2）。
 * ★ 必须是**真实布局尺寸**，不能再靠 responseRegion 外扩：真机实测外扩会被父 Row 裁掉，
 *   有效热区只剩标题行高（24vp）。18vp 视觉圆仍居中/贴边放在这个 44vp 容器里。
 */
const GROUP_HELP_HIT: number = METRICS.touchMin;
/** 44 → 18 的单侧回填量；用于保持圆心的视觉位置不变。 */
const GROUP_HELP_HIT_INSET: number = (GROUP_HELP_HIT - GROUP_HELP_BADGE) / 2;

/** `#RRGGBB` → `rgba(r,g,b,a)`：`linearGradient` 的 colors 不吃 8 位 hex，只能拼串。
 *  与 `components/EdgeFade.ets` 的 `withAlpha` 同一算法（那里是私有的，不改共享组件就复制这 5 行）。 */
function withAlpha(hex: string, alpha: number): string {
  const r = Number.parseInt(hex.substring(1, 3), 16);
  const g = Number.parseInt(hex.substring(3, 5), 16);
  const b = Number.parseInt(hex.substring(5, 7), 16);
  return `rgba(${r},${g},${b},${alpha})`;
}

/**
 * chip 行软底（`chipScrim()`）的高度：玻璃条呼吸 8 + chip 行 88 + 下沿间距 12。
 * 正好盖住 chip 行，并在它下面 12vp 处淡到全透明 —— 那 12vp 就是「chips 行与内容之间」的间距
 * （任务书要求 ≥10vp；v0.54.0 从 8 提到 12）。
 */
const CHIP_SCRIM_H = GLASS_BAR_BREATH + CHIP_BAR_H + SPACE.m;
/** 软底三档：条下沿处接近页面底色（标题/胶囊仍然压得住卡片），下沿归零。 */
/** ★ skin：每次现读 DARK.bgBase，模块级常量切皮肤后会留旧色。 */
function chipScrimSolid(): string {
  return withAlpha(DARK.bgBase, 0.94);
}

function chipScrimSoft(): string {
  return withAlpha(DARK.bgBase, 0.58);
}

function chipScrimClear(): string {
  return withAlpha(DARK.bgBase, 0);
}
/** 刻度带格数：24 格可以把 0.15 这种小区间也画出来（再多就碎成点阵）。 */
const TICK_CELLS = 24;
/** ForEach 的 key 源；ArkTS 不允许在 build 里现造数组字面量。 */
const TICK_KEYS: number[] = [
  0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23
];
/**
 * 选择类的选项格数：**跟着数据走**（`GuideVisual.slots`）—— 背印格式/字号/亮度是三档、
 * 背印位置是四个角、胶片与相纸卡片按 5 格画。ArkTS 不允许在 build 里现造数组字面量，
 * 所以每档各备一份常量，由 pickKeys() 选。
 */
const PICK_KEYS_3: number[] = [0, 1, 2];
const PICK_KEYS_4: number[] = [0, 1, 2, 3];
const PICK_KEYS_5: number[] = [0, 1, 2, 3, 4];

/**
 * 每组一个竖向 `Scroller`：`HdsNavigation.bindToScrollable(Array<Scroller>)` 的入参。
 *
 * ★ 为什么不是「一个 Scroller 给 6 个 List 用」：`Scroller` 与滚动容器是一对一的，
 *   多个 List 抢同一个 Scroller 属于未定义行为（官方文档没有共享用法）。
 *   ★ 为什么在模块级建、而不是 `aboutToAppear()` 里 push：`bindToScrollable()` 只在 build 时
 *   取一次值（普通字段，非 `@Local`，后续变化不会重渲染），必须**首次 build 之前**就齐全。
 */
function newGroupScrollers(count: number): Scroller[] {
  const out: Scroller[] = [];
  for (let i = 0; i < count; i++) {
    out.push(new Scroller());
  }
  return out;
}

@Entry
@ComponentV2
struct EditorGuidePage {
  @Local hasImmersive: boolean = false;
  /** 当前分组。chip 选中态与 Swiper 页码都只读它，天然双向同步。 */
  @Local groupIndex: number = 0;
  /** 分组说明弹框：v0.42.0 起三处标题的「!」共用这一个槽位。 */
  @Local groupHelpOpen: boolean = false;
  /** 当前点开的分组标题；文案由 groupSummary(title) 从 model/editorGuide 取。 */
  @Local groupHelpTitle: string = '';
  /** chip 行的横向滚动器：滑到第 5、6、7 组时把当前 chip 滚进可视区（7 个 chip 一屏放不下）。 */
  private chipScroller: Scroller = new Scroller();
  /** 第二行 chip 的 Scroller（v0.51.0 两行 chip 带）。 */
  private chipScrollerB: Scroller = new Scroller();
  /**
   * 七个分组 `List` 的竖向滚动器，下标 = `EDITOR_GUIDE` 下标。
   * ★ 唯一用途：整份交给 `HdsNavigation.bindToScrollable()`，否则条子拿不到竖向滚动信号、
   *   磨砂永不触发（条子停在 `originalStyle` 的全透明档 = 用户看到的「标题上方黑色残影」）。
   */
  private groupScrollers: Scroller[] = newGroupScrollers(EDITOR_GUIDE.length);
  /**
   * 边界触感的闸门，**每个分组一个**（下标 = `EDITOR_GUIDE` 下标）：分组 List 首帧布局也会
   * 回调 onReachStart，没滑过就不振。v0.34.1 M4：六个组共用一个 boolean 时，任意一组滑过之后，
   * 另外五组（内容是短、不需要滚的）首次布局也会各振一次 —— 用户会以为滚到了边界。
   */
  private scrolledGuide: boolean[] = [];

  aboutToAppear(): void {
    this.hasImmersive = (AppStorage.get<number>(APP_KEY.MATERIAL_TYPES) ?? -1) > 0;
    console.info(`[MOTION] enter EditorGuidePage t=${Date.now()}`);
  }

  // -------------------------------------------------------------------------
  // 分组标题的「!」（v0.42.0）
  // -------------------------------------------------------------------------

  /**
   * 18vp 圆 + 「!」，与 S2Editor 材料卡 materialHelpBadge 同一套控件语言（帮助/提示徽标）。
   * 本页徽标不压照片，按 design/18 §1.4 走 `badge` 档（COMPONENT_THICK + 随皮肤的 glassFill）。
   * 底色**跟随皮肤**（`glassFillColor`），收边用 `glassBorderBadge()`（0.36 主文字色）。
   * 四套皮肤的**形状线索全部只由那圈 36% 描边承担**：深色皮肤是亮环，浅色皮肤是墨环。
   * 浅色皮肤的盘面与页面底几乎同亮度（线性模型值 1.00–1.10:1，四皮肤 × 三底；
   * 盘面几乎不提供形状线索），所以「浅色靠盘压底」的说法不成立；
   * `badge` 档的 6% 描边对 18vp 小圆也不够
   * （真机实测负片/校样两皮肤，盘 1.22–1.26、环 1.17–1.24，等于没有），因此单独走 `glassBorderBadge()`。
   *
   * 真机实测（设备 2NP0224A10015764，截图像素采样；环 vs 底）：
   * | 调用点 | 底 | 负片 | 校样 |
   * |---|---|---|---|
   * | 卡片头（`bgSurface`） | 卡片面 | 2.84:1 | 2.24:1 |
   * | 分组引言 / chip 行（`bgBase`） | 页面底 | 2.53:1 | 2.35:1 |
   *
   * 这是该强度的**已知上限**：1px 细线受抗锯齿与背景模糊影响，实测低于理论值。
   * 0.59.5 之前是深 2.48 / 浅 2.08，本轮是深 2.5–2.8 / 浅 2.2–2.4，均高于旧值，
   * 但**未达 `design/18` 的 3:1 装饰线门槛** —— 属明确接受的取舍（用户已确认保持 0.36）。
   * `acrylic` 只给照片上的三颗浮钮，这里不用。
   * 页面不直接写 BlurStyle / 色值，模糊与底色都经 theme/glass.ets。
   * 圆不参与标题文字的 layoutWeight：标题 Row 末尾固定 18vp，文字自动让位，不会挡字。
   *
   * ★ 热区（v0.59.11）：外层是**真实布局 44×44** 的 Stack，`onClick` / `accessibilityText`
   *   都挂在它上面；18vp 视觉圆只是 Stack 的子节点。旧写法把 18vp 组件用
   *   `responseRegion({ x:-13, y:-13, width:44, height:44 })` 外扩，真机实拍外扩部分被父 Row
   *   裁掉，有效热区只有标题行高（24vp）。按 AGENTS §1.2 改成真实尺寸后不再依赖父级裁剪行为。
   *
   * 横向回填 `margin.left`：44vp 容器比原来的 18vp 多占 26vp，直接用会把圆推走。
   *   · `Alignment.Center`（chip 行 / 分组标题）：左回填 13，圆心位置不变；
   *   · `Alignment.End`（卡片标题，右侧是卡片 padding）：左回填 26，圆贴容器右缘，
   *     视觉圆与旧布局重合，且不挤占左侧参数名的 layoutWeight。
   * 纵向：
   *   · chip 行 / 卡片标题：Stack 高度 44 直接作为 Row 的一行，圆心居中；
   *   · 分组标题（`Alignment.Top`）：标题行被锁成 44 高后，圆从顶部偏移 (24-18)/2 = 3，
   *     与 24vp 标题行的中线对齐；Row 用 `margin.bottom: -20` 把多出的 20vp 回填，
   *     分组引言的总高度与视觉位置保持不变。
   */
  @Builder
  groupHelpBadge(title: string, align: Alignment) {
    Stack({ alignContent: align }) {
      Column() {
        Text('!')
          .fontFamily(FONT_FAMILY)
          .fontSize(12)
          // 「!」是文字：必须用 textPrimary（design/18 §1.4）。
          .fontColor(DARK.textPrimary)
      }
      .width(GROUP_HELP_BADGE)
      .height(GROUP_HELP_BADGE)
      .borderRadius(GROUP_HELP_BADGE / 2)
      .justifyContent(FlexAlign.Center)
      .backgroundBlurStyle(glassBlur('badge'))
      .backgroundColor(glassFillColor('badge'))
      .border({ width: glassBorderWidth('badge'), color: glassBorderColor('badge') })
      // 圆本身不参与触摸：整块 44×44 都归外层 Stack。
      .hitTestBehavior(HitTestMode.None)
      // `Alignment.Top` 时把圆下移 (24-18)/2 = 3vp，对齐 24vp 标题行的中线；其它档居中。
      .margin({ top: align === Alignment.Top ? (TYPE.sectionLine - GROUP_HELP_BADGE) / 2 : 0 })
    }
    .width(GROUP_HELP_HIT)
    .height(GROUP_HELP_HIT)
    // Center → 左回填 13；End → 左回填 26（圆贴右缘）；Top → 同 Center。
    .margin({ left: align === Alignment.End ? -GROUP_HELP_HIT_INSET * 2 : -GROUP_HELP_HIT_INSET })
    .flexShrink(0)
    .accessibilityText(`这一组干什么：${title}`)
    .onClick(() => {
      this.openGroupHelp(title);
    })
  }

  /** 三处「!」的唯一入口：只记标题，文案在 groupHelpSheet() 里按标题查表。 */
  private openGroupHelp(title: string): void {
    this.groupHelpTitle = title;
    this.groupHelpOpen = true;
  }

  /** 根 Stack 的 bindSheet 内容；与 ParamHelpSheet 同构，但只有两句（what / advice）。 */
  @Builder
  groupHelpSheet() {
    GroupHelpSheet({
      summary: groupSummary(this.groupHelpTitle),
      onClose: () => {
        this.groupHelpOpen = false;
      }
    })
  }

  // -------------------------------------------------------------------------
  // 顶部分组 chip 行
  // -------------------------------------------------------------------------

  /**
   * 覆盖在内容上方的一条工具行。
   *
   * ★ v0.31.0：底色 = `Color.Transparent`。原来这里是 `DARK.bgBase` 的不透明底，滚动时
   *   整排变成一块纯黑矩形（用户报「那一排都是黑色的」）。现在让位给下面的 `chipScrim()`
   *   渐变软底：卡片是淡出而不是被硬切，chip 胶囊自带 `bgRaised` 底色，文字对比度不变。
   */
  @Builder
  chipBar() {
    Column({ space: 0 }) {
      // ★ 两行：`chipRow(0)` = 前半组，`chipRow(1)` = 后半组。
      //   单行时 8 组会滑出屏幕，用户看不到「市场与配方」；两行各自横滑，保留 scrollToIndex。
      this.chipRow(0)
      this.chipRow(1)
    }
    .width('100%')
    .height(CHIP_BAR_H)
    // ★ 只占 chip 带本身的高度、整体下移一个玻璃条让位：**不能让任何底铺到玻璃条底下**，
    //   否则条子下面永远是一块纯色，磨砂没有内容可糊（= 假玻璃）。
    .margin({ top: glassBarInset() })
    .alignItems(HorizontalAlign.Start)
    // v0.31.0：不再画不透明底（见本函数头注释）。
    .backgroundColor(Color.Transparent)
  }

  /** 一行分组 chip：前 4 组在 row 0，后 4 组在 row 1；每行独立 Scroller，滑到第 4 组才能自己滚进来。 */
  @Builder
  chipRow(row: number) {
    List({ space: SPACE.s, scroller: row === 0 ? this.chipScroller : this.chipScrollerB }) {
      ForEach(
        EDITOR_GUIDE.slice(row === 0 ? 0 : CHIP_SPLIT, row === 0 ? CHIP_SPLIT : EDITOR_GUIDE.length),
        (group: GuideGroup, i: number) => {
          ListItem() {
            // ★ 「!」是 chip 胶囊的**兄弟**而不是子节点：ArkUI 的 onClick 会冒泡，
            //   塞进胶囊里点「!」会顺带把分组翻走（S2Editor 的 materialBadgeAt 时间戳就是这坑）。
            Row({ space: 4 }) {
              Row({ space: 6 }) {
                Text(group.title)
                  .fontFamily(FONT_FAMILY)
                  .fontSize(TYPE.captionSize)
                  .fontColor(this.groupIndex === (row === 0 ? i : CHIP_SPLIT + i) ? DARK.onAccent : DARK.textSecondary)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .flexShrink(1)
                Text(`${group.count}`)
                  .fontFamily(FONT_FAMILY)
                  .fontSize(TYPE.microSize)
                  .fontColor(this.groupIndex === (row === 0 ? i : CHIP_SPLIT + i) ? DARK.onAccent : DARK.textTertiary)
                  .opacity(0.72)
              }
              .height(32)
              .padding({ left: SPACE.m, right: SPACE.m })
              .borderRadius(RADIUS.pill)
              .backgroundColor(this.groupIndex === (row === 0 ? i : CHIP_SPLIT + i) ? DARK.accent : DARK.bgRaised)
              .border({
                width: 1,
                color: this.groupIndex === (row === 0 ? i : CHIP_SPLIT + i) ? DARK.accentInk : DARK.lineSubtle
              })
              .responseRegion({ x: 0, y: -6, width: '100%', height: 44 })
              .onClick(() => {
                // 点 chip = 直接翻到那一组的第一条（Swiper 认 `.index()` 的变化）。
                this.pickGroup(row === 0 ? i : CHIP_SPLIT + i);
              })
              // 44×44 热区就落在这条 44vp 高的 Row 内，不需要再外扩。
              this.groupHelpBadge(group.title, Alignment.Center)
            }
            .height(CHIP_ROW_H)
          }
          .height(CHIP_ROW_H)
        },
        (group: GuideGroup) => group.title
      )
    }
    .listDirection(Axis.Horizontal)
    .alignListItem(ListItemAlign.Center)
    .padding({ left: SPACE.pageH, right: SPACE.pageH })
    .scrollBar(BarState.Off)
    // 审核第 2 条：chip 行是横向列表，滑到最左/最右也要回弹。
    // ★ 原来是 EdgeEffect.None（不反馈），是审核意见直接点名的场景。
    .edgeEffect(EdgeEffect.Spring)
    .width('100%')
    .height(CHIP_ROW_H)
  }

  /**
   * chip 行的软底：不复用组件内置软边（v0.56.5 已删顶部软边），因为原来的顶部软边只盖「条子下沿往下 14vp」那一条，
   * 而这里要一直淡到 chip 行**下沿以后再 8vp**，否则 chip 行自己会变成一条硬边黑带。
   * 渐变两端都用 `DARK.bgBase`（只是透明度不同），所以视觉上是「淡出到页面底色」，
   * 不是「加一条压暗带」。
   *
   * 位置 = 玻璃条下沿（`glassBarInset() - GLASS_BAR_BREATH`，沿用原顶部软边的算式）。
   * 只画不接触摸：`HitTestMode.None`，chip 行横滑与列表竖滑都不受影响。
   */
  @Builder
  chipScrim() {
    Column()
      .width('100%')
      .height(CHIP_SCRIM_H)
      .linearGradient({
        angle: 180,
        colors: [[chipScrimSolid(), 0], [chipScrimSoft(), 0.55], [chipScrimClear(), 1]]
      })
      .margin({ top: glassBarInset() - GLASS_BAR_BREATH })
      .hitTestBehavior(HitTestMode.None)
      .accessibilityLevel('no')
  }

  /** chip 点击入口：改页码（Swiper 跟 `.index` 走）→ 把 chip 滚进可视区。 */
  private pickGroup(index: number): void {
    if (index === this.groupIndex) return;
    this.selectGroup(index);
    this.syncChipScroll(index);
  }

  /**
   * 换分组的状态 + 轻触：chip 点击与 Swiper 滑页的**唯一**汇合点（`pickGroup` 与 `onChange`
   * 都调它，所以只在一处发触感）。
   * ★ 不在这里滚 chip：滑页途中滚会让 chip 行抖一下，滑页路径由 `onAnimationEnd` 补。
   */
  private selectGroup(index: number): void {
    if (index === this.groupIndex) return;
    this.groupIndex = index;
    hapticTick();
  }

  private syncChipScroll(index: number): void {
    // 越界时 scrollToIndex 会抛，包一层 try：这只是「让 chip 可见」的锦上添花。
    // v0.51.0：两行 chip 带，先按 index 选行，再换成本行内的序号。
    try {
      if (index < CHIP_SPLIT) {
        this.chipScroller.scrollToIndex(index, true, ScrollAlign.CENTER);
      } else {
        this.chipScrollerB.scrollToIndex(index - CHIP_SPLIT, true, ScrollAlign.CENTER);
      }
    } catch (e) {
      // 忽略：布局未完成时滚动失败不影响分组切换本身。
    }
  }

  // -------------------------------------------------------------------------
  // 卡片
  // -------------------------------------------------------------------------

  /** 三行固定结构：左边一行小标签，右边一段话。标签宽度固定，各行文字才能对齐。 */
  @Builder
  factLine(label: string, text: string, accent: boolean) {
    Row({ space: SPACE.m }) {
      Text(label)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(accent ? DARK.accentInk : DARK.textTertiary)
        .width(52)
        .textAlign(TextAlign.Start)
        .margin({ top: 2 })
      Text(text)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.captionSize)
        .fontColor(accent ? DARK.textPrimary : DARK.textSecondary)
        .lineHeight(TYPE.captionSize + 6)
        .layoutWeight(1)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }

  /**
   * 迷你示意图（纯 ArkUI，不用图片资源）：
   *   滑杆 = 24 格刻度带，建议区间那几格填琥珀；开关 = 关/开两枚胶囊；
   *   选择 = 5 个选项方块，默认那格琥珀 + 勾；按钮 = 一颗示意按钮。
   */
  @Builder
  miniFigure(v: GuideVisual) {
    Column({ space: 6 }) {
      if (v.kind === VISUAL_SLIDER) {
        this.sliderFigure(v)
      } else if (v.kind === VISUAL_SWITCH) {
        this.switchFigure()
      } else if (v.kind === VISUAL_CHOICE) {
        this.choiceFigure(v)
      } else {
        this.actionFigure(v)
      }

      Row({ space: SPACE.s }) {
        Text(this.figureScale(v))
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
        Blank()
        Text(this.figureSuggest(v))
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(v.kind === VISUAL_SLIDER ? DARK.accentInk : DARK.textSecondary)
      }
      .width('100%')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ top: SPACE.xs, bottom: SPACE.xs })
  }

  /**
   * 滑杆刻度带：每格按建议区间上色，每 4 格拉高一截，读起来像一把尺；
   * 带子上方的圆点标建议区间的**中点**（任务书的「建议区间圆点」）。
   * 为什么用两个 Blank 的 layoutWeight 定位、不用绝对坐标：刻度带宽度是随屏幕变的，
   * 只有按比例分配才能让圆点永远压在建议区间正中。
   */
  @Builder
  sliderFigure(v: GuideVisual) {
    Column({ space: 2 }) {
      Row() {
        Blank().layoutWeight(this.suggestCenterPct(v))
        Row()
          .width(6)
          .height(6)
          .borderRadius(3)
          .backgroundColor(DARK.accent)
          .border({ width: 1, color: DARK.bgSurface })
        Blank().layoutWeight(100 - this.suggestCenterPct(v))
      }
      .width('100%')
      .height(6)

      Row({ space: 2 }) {
        ForEach(TICK_KEYS, (i: number) => {
          Row()
            .layoutWeight(1)
            .height(i % 4 === 0 ? 10 : 5)
            .borderRadius(2)
            .backgroundColor(this.inSuggest(v, i) ? DARK.accent : DARK.lineSubtle)
        }, (i: number) => `${i}`)
      }
      .width('100%')
      .height(12)
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
  }

  /** 建议区间中点占整条刻度带的比例（0–100，给 layoutWeight 用）。 */
  private suggestCenterPct(v: GuideVisual): number {
    return Math.round((v.lo + v.hi) * 50);
  }

  /** 开关：关（灰胶囊）→ 开（琥珀胶囊），当前建议那一侧描边更实。 */
  @Builder
  switchFigure() {
    Row({ space: SPACE.s }) {
      Text('关')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textTertiary)
        .padding({ left: 10, right: 10, top: 3, bottom: 3 })
        .borderRadius(RADIUS.pill)
        .backgroundColor(DARK.bgRaised)
        .border({ width: 1, color: DARK.lineStrong })
      Text('开')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.accentInk)
        .padding({ left: 10, right: 10, top: 3, bottom: 3 })
        .borderRadius(RADIUS.pill)
        .backgroundColor(DARK.accentGhost)
        .border({ width: 1, color: DARK.accentInk })
      Blank()
    }
    .width('100%')
    .height(24)
    .alignItems(VerticalAlign.Center)
  }

  /** 选择类：一排选项方块，`pick` 那格填琥珀并打勾（胶片卡 / 片门 / 页签都是这个形状）。 */
  @Builder
  choiceFigure(v: GuideVisual) {
    Row({ space: 6 }) {
      ForEach(this.pickKeys(v.slots), (i: number) => {
        Stack() {
          if (i === v.pick) {
            // 审核第 1 条：勾选是有语义的图标，10vp → 12vp（方块高 22vp，装得下）。
            // v0.46.1：checkmark 非窄字形，但统一包 16×16 容器以满足审核口径。
            Stack() {
              SymbolGlyph($r('sys.symbol.checkmark'))
                .fontSize(12)
                .fontColor([DARK.accentInk])
            }
            .width(16)
            .height(16)
            .alignContent(Alignment.Center)
          }
        }
        .layoutWeight(1)
        .height(22)
        .borderRadius(RADIUS.control)
        .backgroundColor(i === v.pick ? DARK.accentGhost : DARK.bgRaised)
        .border({ width: 1, color: i === v.pick ? DARK.accentInk : DARK.lineSubtle })
      }, (i: number) => `${i}`)
    }
    .width('100%')
  }

  /** 按钮 / 手势：一颗示意按钮，把这条的图标放进去。 */
  @Builder
  actionFigure(v: GuideVisual) {
    Row({ space: 6 }) {
      // 审核合规：actionFigure 渲染 GUIDE_VISUALS 里所有示意图标。
      // 「返回」用的 chevron_left 是窄字形：字形宽 ≈ 0.5×字号，16fp 实测约 8.0vp，
      // 卡在审核线上；容器不改变叶子 bounds。**字号提到 18fp** 让字形自身稳定 ≥8vp
      // （与 AGENTS §1.1 的窄字形口径一致），容器保证热区 16×16。
      Stack() {
        SymbolGlyph(v.icon)
          .fontSize(18)
          .fontColor([DARK.accentInk])
      }
      .width(16)
      .height(16)
      .alignContent(Alignment.Center)
      Text('点按')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textSecondary)
      // 审核第 1 条：chevron_right 同为窄字形，12fp → 16fp + 16×16 容器。
      Stack() {
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(16)
          .width(16)
          .height(16)
          .fontColor([DARK.textTertiary])
      }
      .width(16)
      .height(16)
      .alignContent(Alignment.Center)
      Blank()
    }
    .width('100%')
    .height(24)
    .padding({ left: 10, right: 10 })
    .borderRadius(RADIUS.control)
    .backgroundColor(DARK.bgRaised)
    .border({ width: 1, color: DARK.lineStrong })
  }

  /** 按需要画几格：3 / 4 / 其余一律 5。越界的 slots 不用判，反正格子数是示意。 */
  private pickKeys(slots: number): number[] {
    if (slots === 3) return PICK_KEYS_3;
    if (slots === 4) return PICK_KEYS_4;
    return PICK_KEYS_5;
  }

  /** 第 i 格的中心点是否落在建议区间里（lo/hi 是 0–1 的比例）。 */
  private inSuggest(v: GuideVisual, i: number): boolean {
    const center = (i + 0.5) / TICK_CELLS;
    return center >= v.lo && center <= v.hi;
  }

  private figureScale(v: GuideVisual): string {
    if (v.kind === VISUAL_SLIDER) return v.scale;
    if (v.kind === VISUAL_SWITCH) return '两态开关';
    if (v.kind === VISUAL_CHOICE) return '点选即切换';
    return '点按触发';
  }

  private figureSuggest(v: GuideVisual): string {
    if (v.suggest.length > 0) return v.suggest;
    return v.kind === VISUAL_CHOICE ? '选中的有琥珀描边' : '';
  }

  @Builder
  entryCard(entry: GuideEntry, groupTitle: string) {
    Column({ space: SPACE.m }) {
      // 标题行：图标 + 参数名 + 分组「!」（图形把「是什么类的东西」先讲清楚）
      Row({ space: SPACE.m }) {
        Stack() {
          // 24vp：卡片图标要能独立认出形状（任务书 24–32vp），18vp 在深色底上会糊成一团。
          SymbolGlyph(guideVisual(entry.name).icon)
            .fontSize(24)
            .fontColor([DARK.accentInk])
        }
        .width(40)
        .height(40)
        .borderRadius(20)
        .backgroundColor(DARK.accentGhost)
        .border({ width: 1, color: DARK.accentInk })

        Text(entry.name)
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.bodySize)
          .fontColor(DARK.textPrimary)
          .layoutWeight(1)
        // 卡片大标题右侧：与 chip 行 / 组头同一颗，点开讲这一组。
        // End：44 容器只向左回填，视觉圆贴右缘与原位置重合，参数名宽度不变。
        this.groupHelpBadge(groupTitle, Alignment.End)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      this.miniFigure(guideVisual(entry.name))

      Divider().color(DARK.lineSubtle)

      Column({ space: SPACE.s }) {
        this.factLine('是什么', entry.what, false)
        this.factLine('调大调小', entry.effect, false)
        this.factLine('建议', entry.advice, true)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(SPACE.l)
    .backgroundColor(DARK.bgSurface)
    .borderRadius(RADIUS.card)
  }

  // -------------------------------------------------------------------------
  // 分组页
  // -------------------------------------------------------------------------

  /** 组头：组名 + 条数 + 一句话说明。让位 spacer 也在这一页里，跟着列表一起滚走。 */
  @Builder
  groupIntro(group: GuideGroup) {
    Column() {
      // 玻璃条 + chip 行的让位：放在**列表内部**，滚上去时才会穿到条子底下。
      // v0.54.0：间距 8 → 12vp，chips 与第一张卡不再贴在一起。
      Row().width('100%').height(glassBarInset() + CHIP_BAR_H + SPACE.m)

      Row({ space: SPACE.s }) {
        Text(group.title)
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.sectionSize)
          .fontColor(DARK.textPrimary)
        // Top：44vp 热区框从标题行顶边开始，圆下移 3vp 正好对齐 24vp 标题行的中线。
        this.groupHelpBadge(group.title, Alignment.Top)
        Blank()
        // Row 改成顶对齐后，条数要自己锁 24vp 行高再居中，否则会贴到 44vp 的顶边。
        Row() {
          Text(`${group.count} 条`)
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.microSize)
            .fontColor(DARK.textTertiary)
        }
        .height(TYPE.sectionLine)
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')
      .height(GROUP_HELP_HIT)
      .alignItems(VerticalAlign.Top)
      // 多出来的 44-24=20vp 用负底边距回填：标题、提示、组间距的视觉位置都与旧版一致。
      .margin({ bottom: -(GROUP_HELP_HIT - TYPE.sectionLine) })

      Text(group.hint)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textTertiary)
        .lineHeight(TYPE.microSize + 5)
        .width('100%')
        .margin({ top: 3 })
        // 44vp 热区框会盖到提示文字上；提示没有交互，跳过触摸测试，
        // 否则下半段会被 Text 吃掉、点不开「!」。
        .hitTestBehavior(HitTestMode.None)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ bottom: SPACE.s })
  }

  @Builder
  groupPage(group: GuideGroup, index: number) {
    // ★ v0.33.2：把本组的 Scroller 交出去（`build()` 里整份喂给 `bindToScrollable`）。
    List({ space: SPACE.s, scroller: this.groupScrollers[index] }) {
      ListItem() {
        this.groupIntro(group)
      }

      ForEach(group.entries, (entry: GuideEntry) => {
        ListItem() {
          this.entryCard(entry, group.title)
        }
      }, (entry: GuideEntry) => `${group.title}-${entry.name}`)

      ListItem() {
        Text(index === EDITOR_GUIDE.length - 1
          ? `以上对应 v0.52.0 的界面（共 ${GUIDE_ITEMS.length} 条）。数值与单位以引擎参数为准；带「重建」的调整会让照片重新显影，属于正常现象。`
          : '左右滑动换分组，也可以点上面的分组名直接跳过去。')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
          .lineHeight(TYPE.microSize + 5)
          .width('100%')
          .padding({ top: SPACE.s, bottom: SPACE.xxl + SPACE.xl })
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: SPACE.pageH, right: SPACE.pageH })
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .cachedCount(3)
    // 到顶/到底的回弹 + 边界触感（闸门按分组下标各记一份，不串组）。
    .onScrollStart(() => {
      this.scrolledGuide[index] = true;
    })
    .onReachStart(() => {
      if (this.scrolledGuide[index] === true) hapticBoundary();
    })
    .onReachEnd(() => {
      if (this.scrolledGuide[index] === true) hapticBoundary();
    })
  }

  /** 页面级转场：纯淡入淡出（审核禁位移切换），时长/曲线只在 components/motion.ets 一处。 */
  pageTransition() {
    PageTransitionEnter({ duration: 320, curve: pageCurve() }).opacity(0);
    PageTransitionExit({ duration: 320, curve: pageCurve() }).opacity(0);
  }

  build() {
    // ★ v0.31.0 结构：`HdsNavigation` 的**直接子节点就是滚动容器 Swiper**（少掉原来那层
    //   包裹 Stack），chip 行与软底改当它的兄弟层。理由见文件头「直接子节点必须是滚动容器」。
    //
    // ★ v0.33.2 磨砂结构：直系子节点仍是横向 `Swiper`（保住左右滑动手势），磨砂靠**显式绑定**拿信号。
    //
    //   SDK 依据（`sdk/default/hms/ets/api/@hms.hds.hdsBaseComponent.d.ets:2383`）：
    //     bindToScrollable(scrollers: Array<Scroller>): HdsNavigationAttribute;   // @since 6.0.0(20)
    //   本工程 `app/build-profile.json5` compatibleSdkVersion = 6.1.0(23) → 可用。
    //   注意别混：openharmony 侧 `component/nav_destination.d.ts:1213` 的 `bindToScrollable` 属于
    //   `NavDestinationAttribute`（同名不同组件）；`Navigation` 本身没有这个属性，只有 HMS 的
    //   `HdsNavigation` 有。`enableScrollEffect` 是 `scrollEffectOpts` 的字段（GlassTopBar.ets:174
    //   已开 `IMMERSIVE_GRADIENT_BLUR`），它决定「糊成什么样」，**不负责触发**。
    //
    //   为什么必须绑：HDS 只认「有人把竖向滚动量报给条子」。直系子节点 `Swiper` 是横向容器、
    //   不产生竖向位移；真正在滚的是 `groupPage()` 里的 `List`（`this.groupScrollers[index]`）。
    //   同构对照：`S7Market.ets:1426` `.bindToScrollable([this.marketScroller])`，v0.30.4 真机
    //   条带 mean 34.10 / std 47.58 = 已糊；`S6Settings` / `AboutPage` 不绑也能糊，只因为它们的
    //   直系子节点**就是**竖向 `Scroll`（自动路径）。本页两者都不是 → 之前全透明。
    //
    //   真机判定（两条都要看，缺一条会误判）：
    //   · 几何前提：列表滚到中途 `hdc shell uitest dumpLayout -p /data/local/tmp/g.json`，
    //     `HdsTitleBar` bounds 应为 `[0,132][1260,317]`，且首张卡片顶边 **y < 317**（内容确实穿到条下）。
    //     y ≥ 317 = 让位算错（查 `glassBarInset()` 的 103/64），与磨砂无关。
    //   · 磨砂结果：滚动中截屏，只截条带 y=132–317。**能读清**卡片文字 / 看见卡片圆角那条直边
    //     = 没糊（未触发）；只剩连续色块、直边被糊掉 = 已触发（对照 v0.30.4 市场页 34.10/47.58）。
    Stack({ alignContent: Alignment.Top }) {
      HdsNavigation() {
        Swiper() {
          ForEach(EDITOR_GUIDE, (group: GuideGroup, index: number) => {
            this.groupPage(group, index)
          }, (group: GuideGroup) => group.title)
        }
        .index(this.groupIndex)
        .indicator(false)
        .loop(false)
        .duration(MOTION.tab)
        .curve(Curve.EaseOut)
        // 审核第 2 条：左右滑到首/尾组要给回弹（Swiper 用自身 effectMode，不是 edgeEffect）。
        .effectMode(EdgeEffect.Spring)
        .width('100%')
        .height('100%')
        .onAnimationEnd((index: number) => {
          // 滑动结束再滚 chip：滑动途中滚会让 chip 行抖一下。
          this.syncChipScroll(index);
        })
        .onChange((index: number) => {
          // 滑页 → chip 选中态 + 换组轻触（与点 chip 走同一个 selectGroup）。
          this.selectGroup(index);
        })
      }
      .mode(NavigationMode.Stack)
      .titleMode(HdsNavigationTitleMode.MINI)
      .hideBackButton(false)
      .titleBar(glassTitleBar('编辑界面说明', `${GUIDE_ITEMS.length} 条 · ${EDITOR_GUIDE.length} 组 · 左右滑动换分组`, this.hasImmersive))
      // ★ v0.33.2：把 7 个分组 List 的 Scroller **整份**交给条子。
      //   传整份而不是 `[this.groupScrollers[this.groupIndex]]`：后者要在分组切换时重设属性，
      //   `bindToScrollable` 的重新绑定行为官方没写，整份传入没有这个未知量（不可见页的
      //   List 不会滚动，也就不会误触发渐变）。
      .bindToScrollable(this.groupScrollers)
      // 不忽略顶部安全区时，NavBarContent 会从状态栏下沿开始布局，
      // 于是玻璃条本身占掉的那 39vp 又空白一遍（与 S8Storage / OnboardingPage 同一处理）。
      .ignoreLayoutSafeArea(GLASS_SAFE_AREA_TYPES, GLASS_SAFE_AREA_EDGES)
      .backgroundColor(Color.Transparent)
      .width('100%')
      .height('100%')

      // 底部软边（R10 遗留 §4，components/EdgeFade.ets）：末尾提示行滚到底被窗口底边硬切 →
      // 压 14vp 渐变淡进 `bgBase`。层级 = 滚动容器的**兄弟**、`chipScrim()`/`chipBar()` 之下
      // （与 S6Settings.ets:846-847、AboutPage.ets:219-220 同一摆法）。
      // ★ 本页没有页内 toast 组件（提示走系统 `promptAction`，天生在页面之上），所以不需要像
      //   AboutPage 那样把 toast 排在软边之后；将来若加页内 toast，**必须**排在软边之后，
      //   否则底部这 14vp 的淡出会盖住 toast。
      EdgeFadeBottom()

      // 软底在 chip 行之下、内容之上：卡片滚上来先淡出，再穿过 chip 行。
      this.chipScrim()
      this.chipBar()
    }
    .width('100%')
    .height('100%')
    // 挖孔兜底：整页下移「挖孔超出状态栏」那一段（chip 行/软底是兄弟层，一并下移）。
    .padding({ top: cutoutShift() })
    .backgroundColor(DARK.bgBase)
    // ★ 分组标题 / chip 行标题 / 卡片大标题三处「!」共用这一张半屏弹框；
    //   本页没有别的 sheet 槽位，挂在根 Stack 上即可（参数说明弹框在 S2Editor，不冲突）。
    .bindSheet(this.groupHelpOpen, this.groupHelpSheet(), {
      height: SheetSize.FIT_CONTENT,
      dragBar: false,
      showClose: false,
      backgroundColor: DARK.bgSurface,
      onDisappear: () => {
        this.groupHelpOpen = false;
      }
    })
  }
}
