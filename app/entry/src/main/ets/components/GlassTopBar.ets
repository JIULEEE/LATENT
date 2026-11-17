/**
 * 做什么：给「首页 / 市场 / 设置」三个一级页（以及 8 个二级页）提供同一份**液态玻璃顶栏**。
 *
 * 为什么收成一处：全站只有 `HdsNavigation.titleBar` 这个挂载点能拿到官方沉浸光感材质，
 * 每个页面手抄一遍参数必然漂（参 `tvbox_oh/GlintPlayer` 的 `components/HdsChrome.ets`）。
 *
 * ★ v0.30.2：真机（HBN-AL00 / API 26）验收报「标题条塌成 57px」+「列表不避让」，改法
 *   当时是 `enableComponentSafeArea: true`：HDS 自己把条高 56vp 从内容区扣掉，页面只留 8vp 呼吸。
 *   条高确实回到 54.8vp，但内容**再也滚不到条子底下**——条子下面没东西可糊，
 *   `IMMERSIVE_GRADIENT_BLUR` 就成了纯色带，用户 m13648 的原话是「都变成不透明的没有用液态玻璃」。
 *
 * ★ v0.30.4：**去掉 `enableComponentSafeArea`（回 false）**，只留 `avoidLayoutSafeArea: true`。
 *   这正是参考实现 `tvbox_oh/GlintPlayer/components/HdsChrome.ets:111-115` 的组合：
 *   「留 avoidLayoutSafeArea（标题避开状态栏）；去掉 enableComponentSafeArea，
 *   否则顶栏把内容顶下去，内容就再也穿不到条子底下」。
 *   代价是内容原点回到窗口 y=0（`ignoreLayoutSafeArea` 已吃掉顶部安全区），
 *   所以 `glassBarInset()` 必须重新把「状态栏 + 56vp 条高 + 8vp 呼吸」算回来。
 *   条高 56vp 由 `avoidLayoutSafeArea: true` 保证（v0.30.1 的 17vp 塌高是 `false` 造成的）。
 *
 * 三条参数是「少了就没有效果」的硬要求（借鉴 GlintPlayer 在真机上的结论）：
 *   1. `systemMaterialEffect` 必须是 IMMERSIVE + EXQUISITE：两档都 ADAPTIVE 时系统按算力挑档，
 *      挑到厚档会把滚上来的内容糊成一片；
 *   2. `originalStyle` / `scrollEffectStyle` 的背景都必须显式写**透明**：
 *      默认那层系统色板（深色档=黑）压在材质上就是一条黑带；
 *   3. `scrollEffectOpts` 只给 `enableScrollEffect + scrollEffectType`，
 *      **不要**加 `blurEffectiveStartOffset/EndOffset`（`LengthMetrics` 在真机会让磨砂常亮）。
 *
 * 依赖谁：@kit.UIDesignKit、theme/tokens。
 * 被谁用：pages/S1Home.ets、pages/S7Market.ets、pages/S6Settings.ets。
 */
import {
  HdsNavigationMenuContentOptions,
  HdsNavigationTitle,
  HdsNavigationTitleBarOptions,
  ScrollEffectType,
  TitleBarContentOptions,
  TitleBarStyleOptions,
  hdsMaterial
} from '@kit.UIDesignKit';
import { DARK } from '../theme/tokens';
import { glassFallbackBg } from '../theme/glass';
import { cutoutInset, cutoutTopInset } from '../services/systemBars';

/**
 * 标题条高度：真机实测 `TitleBar [0,132][1260,317]` = 185px ≈ 56vp
 * （HDS MINI 档固定值，不受内容影响）。`enableComponentSafeArea: true` 之后内容容器
 * 顶边正好是这条底边（`[0,317]`），所以内容不可能再压到标题上。
 */
const GLASS_BAR_TITLE_H = 56;
/** 标题条下沿到内容第一行的呼吸：8vp 就够，多了又变成用户说的「白扔一截」。 */
export const GLASS_BAR_BREATH = 8;
/**
 * 系统栏**被隐藏**时，标题条到屏幕顶的实际呼吸（vp）——只作为取证基线记录，不参与计算。
 *
 * ★ v0.30.1：实测 `setWindowSystemBarEnable([])` 后 HDS 标题条（`avoidLayoutSafeArea: true`）
 *   自己就落在 y=0，标题字上沿 12px ≈ 3.4vp（< 8vp，不属于用户投诉的「标题上方一大块空」）。
 */
export const GLASS_BAR_TITLE_TOP_GAP = 3.4;
/**
 * 导航条隐藏后胶囊仍要躲开的手势条高度（vp）。
 * 28 = 手势条高度量级（GlintPlayer `Theme.barKeepOut` 拆解：条高 58 + 下沿 14 + 手势条约 28 + 呼吸 8）。
 * 「避让区归零」这个未知量靠它变成确定值：任何设备上胶囊离屏幕底都不小于它。
 */
export const GLASS_BAR_BOTTOM_MIN = 28;
/**
 * 内容区要给玻璃条让出的高度 = 状态栏 + 条高 + 呼吸。
 *
 * ★ v0.29.0：**必须带上状态栏**。`glassTitleBar()` 里 `avoidLayoutSafeArea: true` 之后，
 *   HDS 的标题条是**浮在内容上方**画的（沉浸磨砂就是这么来的），所以 `HdsNavigation` 里
 *   那个 Scroll 的原点就是**窗口顶端 0**，不是安全区下沿 —— 页面 padding 得自己把状态栏算进来。
 *   模拟器实测：Scroll 内容原点 y=0、条子下沿 y=332px、状态栏下沿 y=136px。
 *   （v0.28 的 74.3vp 只够到 260px，第一行照片一直压在「潜影 / N 张」上。）
 *
 * ★ v0.30.2：`enableComponentSafeArea: true` 期间上面这段被作废（页面只留 8vp 呼吸）。
 *
 * ★ v0.30.4：恢复成「条高 + 呼吸」= 64vp。内容要穿到条子底下（真玻璃的前提），
 *   HDS 就不再替我们扣条高；但内容容器**仍然从状态栏下沿开始**（实测 `[0,132]`），
 *   所以状态栏不在这条里算 —— 详见下面 `glassBarInset()` 的实测数字。
 */
export const GLASS_BAR_INSET = GLASS_BAR_TITLE_H + GLASS_BAR_BREATH;
const STATUS_BAR_KEY = 'statusBarVp';
const SAFE_BOTTOM_KEY = 'safeBottomVp';


/**
 * 三页 HdsNavigation 统一 `.ignoreLayoutSafeArea(GLASS_SAFE_AREA_TYPES, GLASS_SAFE_AREA_EDGES)`。
 *
 * ★ v0.30.1：试过把 EDGES 从 `[TOP]` 扩到 `[TOP, BOTTOM]`（理由是「布局全屏后底部避让区该一起归零」），
 *   实测两件事都不成立，已回退成 `[TOP]`：
 *   1. 底部铺到底**已经由 `setWindowLayoutFullScreen(true)` 本身做了**（TabContent 底从 2758 变 2856），
 *      加 BOTTOM 没有额外效果；
 *   2. 那次同时出现的「HDS 标题条塌成 17vp」与 edges 无关——换回 `[TOP]` 依旧塌，真因是
 *      `avoidLayoutSafeArea: false`（见 `glassTitleBar()`），改回 `true` 才恢复 56vp。
 *   底部不压胶囊靠 `safeBottomInset()`（`max(raw, 28)`），与这个 safe area 无关。
 */
export const GLASS_SAFE_AREA_TYPES: LayoutSafeAreaType[] = [LayoutSafeAreaType.SYSTEM];
export const GLASS_SAFE_AREA_EDGES: LayoutSafeAreaEdge[] = [LayoutSafeAreaEdge.TOP];

/**
 * 内容区在**标题条以下**还要自己让出的高度。
 *
 * ★ v0.30.4 实测（真机 1260×2844，3.375 px/vp）：**内容原点是屏幕顶 (0)，不是状态栏下沿 (132px)**。
 *   证据：把本函数临时改成 64 时装一个上下都带色的探针行，绿带 132→216、红带 216→433（216px = 64vp）
 *   —— 绿带是「0 起、216px 高」那一行被窗口顶端裁掉 132px 后的残段；`dumpLayout` 里的
 *   `Scroll [0,132][1260,2844]` 只是**窗口裁剪后的 bounds**，不是内容原点。
 *   条子 `HdsTitleBar [0,132][1260,317]`：下沿 317px = 94vp（状态栏 39vp + 条高 55vp）。
 *   所以要让第一行停在条下 8vp，让位高度必须是「状态栏 + 条高 + 呼吸」= 103vp ≈ 348px。
 *   ★ 千万不要把这里写成常量 64：那会让首行落在 216px，直接被条子糊掉一半（v0.30.4 中间版就踩了）。
 */
/** 顶部实际需要让出的高度 = `max(状态栏, 挖孔)`。
 *
 * ★ 挖孔必须单独算：见 `services/systemBars.ets` 的 `CutoutInset`。隐藏状态栏后
 *   `statusBarInset()` 归零，而顶部居中挖孔仍在 —— 只取状态栏会让标题/内容重新钻到挖孔底下
 *   （Pura 80 Pro+ 直板、Mate X5 展开态驳回）。自绘标题页（`S2Editor`）也统一读这个函数，
 *   不再自己写 statusBar 高度。
 */
export function topInset(): number {
  return Math.max(statusBarInset(), cutoutInset().top);
}

/** 挖孔呼吸：标题条上沿离挖孔下沿至少 8vp（接受标准 y ≥ 挖孔底 + 8vp）。 */
const GLASS_CUTOUT_BREATH = 8;

/** 挖孔高出状态栏的原始量（不含呼吸）。 */
function cutoutRawShift(): number {
  return Math.max(0, cutoutInset().top - statusBarInset());
}

/**
 * 页面根容器要整体下移的量 = 挖孔高出状态栏那一段 + 8vp 呼吸（通常为 0）。
 *
 * HDS 的 `avoidLayoutSafeArea: true` 只避让「系统安全区」：隐藏状态栏后它把标题条画在窗口
 * y=0，而 `TYPE_CUTOUT` 不在安全区里 —— 标题（「编辑界面说明」等）会被顶部挖孔压住。
 * HDS 的 `titleBar.padding` 只有 start/end（`@hms.hds.hdsBaseComponent.d.ets:1920-1944`），
 * 没有 top；所以只能把整个页面根容器下移，标题保持左对齐（AGENTS §1.5）。
 * 状态栏可见且挖孔在状态栏内时恒为 0，不影响旧机型。
 */
export function cutoutShift(): number {
  const raw = cutoutRawShift();
  return raw > 0 ? raw + GLASS_CUTOUT_BREATH : 0;
}

export function glassBarInset(): number {
  // ★ 挖孔：页面根容器已按 `cutoutShift()`（含 8vp 呼吸）整体下移；这里只扣掉**原始**
  //   挖孔差量，保证内容绝对位置 = max(状态栏, 挖孔) + 56 + 8，且标题条下沿再留 8vp。
  return topInset() - cutoutRawShift() + GLASS_BAR_TITLE_H + GLASS_BAR_BREATH;
}

/**
 * 状态栏高度（vp）：给**没有 HDS 标题栏**的页面（S2Editor 顶栏）让位用。
 * 布局全屏后窗口原点就是屏幕 (0,0)，这些页面不再被窗口安全区挡住，必须自己加这一段。
 */
export function statusBarInset(): number {
  return AppStorage.get<number>(STATUS_BAR_KEY) ?? 0;
}

/**
 * 所有底部留白的唯一出口：胶囊、抽屉、列表 padding 都读它。
 * `Math.max(raw, 28)` 把「隐藏栏后 `TYPE_NAVIGATION_INDICATOR.bottomRect` 归零」这个未知量
 * 变成确定值：最差也有 28vp，手指点上滑不会误触回桌面。非全屏/分屏回切回来 raw>28 时用原值。
 */
export function safeBottomInset(): number {
  const raw = AppStorage.get<number>(SAFE_BOTTOM_KEY) ?? 0;
  return Math.max(raw, GLASS_BAR_BOTTOM_MIN);
}

/**
 * 无官方沉浸材质时的标题条底色（DARK.bgBase 不透明版加 8% 透）。
 *
 * ★ v0.30.0：模拟器/无 Vulkan 设备上 `hasImmersive === false`，标题条退回「无材质」——
 *   背景是透明的，滚上来的内容直接压在标题字上（实测设置页「设置」与「使用指南」重叠）。
 *   与其让它变成两种失败态之一，不如退成一条不透明的色带：字永远看得到，只是没有磨砂。
 *
 * ★ skin：不再缓存成模块级常量（切皮肤后会留旧色），现读 `glassFallbackBg()`。
 */

/** 统一构造三页共用的标题栏。`withMaterial` = 本机有官方沉浸材质（`hasImmersive`）。 */
export function glassTitleBar(mainTitle: string, subTitle: string,
  withMaterial: boolean, menu?: HdsNavigationMenuContentOptions): HdsNavigationTitleBarOptions {
  const title: HdsNavigationTitle = { mainTitle: mainTitle };
  if (subTitle.length > 0) {
    title.subTitle = subTitle;
  }
  const content: TitleBarContentOptions = { title: title };
  const barBg = withMaterial ? 'rgba(0,0,0,0.00)' : glassFallbackBg();
  // ★ v0.29.0：右上角动作按钮只能挂在 `content.menu`（TitleBar 上没有另一个 menu 入口）。
  // 目前只有首页用它放「选择」/「全选 · 取消」。
  if (menu !== undefined) content.menu = menu;

  // ★ v0.30.2：`maskExtraHeight: 0` —— 默认 32vp 的渐隐/模糊罩会伸到条子**下面** 108px，
  //   内容既然已经被裁在条底（`enableComponentSafeArea`），那 108px 就变成「第一行内容被压暗」，
  //   正是用户报的「条下压暗」。罩子收到正好等于条高，磨砂边界就是一条硬边。
  //
  // ★ v0.30.4：**把 `maskExtraHeight: 0` 去掉（回默认）**。它是「条下不要再压暗」的补丁，
  //   但它同时也把磨砂罩的高度收到 0 —— 真机实测条子变成**纯透明**：下面的内容原样透上来，
  //   一个字都不糊，用户说的「没有用液态玻璃」说的就是这个态。
  //   参考实现 `HdsChrome.ets:88-97` 的 `backgroundStyle` 里**只有** `backgroundColor`，
  //   雾面与遮挡全靠 `systemMaterialEffect` + `scrollEffectOpts` 给，这里照它来。
  const style: TitleBarStyleOptions = {
    originalStyle: {
      backgroundStyle: { backgroundColor: barBg },
      contentStyle: {
        titleStyle: { mainTitleColor: DARK.textPrimary, subTitleColor: DARK.textTertiary }
      }
    },
    scrollEffectStyle: {
      backgroundStyle: { backgroundColor: barBg },
      contentStyle: {
        titleStyle: { mainTitleColor: DARK.textPrimary, subTitleColor: DARK.textTertiary }
      }
    },
    scrollEffectOpts: withMaterial
      ? { enableScrollEffect: true, scrollEffectType: ScrollEffectType.IMMERSIVE_GRADIENT_BLUR }
      : { enableScrollEffect: false }
  };
  if (withMaterial) {
    style.systemMaterialEffect = {
      materialType: hdsMaterial.MaterialType.IMMERSIVE,
      materialLevel: hdsMaterial.MaterialLevel.EXQUISITE
    };
  }
  const options: HdsNavigationTitleBarOptions = {
    content: content,
    style: style,
    /**
     * ★ v0.29.0：true → false。`true` 时 HDS 先把标题条挪到状态栏下方、条子内部又让一遍
     * 状态栏，标题文字被顶到 284px≈81vp（用户说的「LATENT 离顶部太高」）；`false` 时条子
     * 直接贴在安全区里画，文字落在 148px≈42vp（状态栏图标下沿 136px≈39vp）。
     * 滚动内容仍然穿到条子底下（没开 `enableComponentSafeArea`），磨砂还是玻璃不是色板。
     *
     * ★ v0.30.1 推翻上面那句「false」：窗口开了 `setWindowLayoutFullScreen(true)` 之后，
     *   `false` 会让 HDS 把状态栏 39vp 从 56vp 条高里扣掉——条子只剩 59px（17vp），
     *   标题文字被裁掉一半（dumpLayout: `HdsTitleBar [0,137][1320,196]`，标题 Text 消失）。
     *   `true` 下条子恢复 `[0,137][1320,332]`、标题 `(56,148,239,255)`，与 v0.30.0 逐像素一致；
     *   栏隐藏时它自己贴到 y=0（条高 196px，标题 12..119px）。
     *
     * ★ v0.30.2 真机四组实测（HBN-AL00，1260×2844）：`true/true` 条高 56vp 但内容被顶到条底
     *   （不穿透 → 条子下面没内容 → 假玻璃）；`true/false` = 条 56vp 且内容从条下穿过
     *   （当时被当成缺陷，其实是「真玻璃」的必要条件）；`false/*` = 条被扣掉状态栏塌成 17vp。
     *
     * ★ v0.30.4：取 `true/false`（`enableComponentSafeArea` 不再传，默认 false）。
     *   条高靠 `avoidLayoutSafeArea: true` 保住；穿透靠不扣内容区；
     *   内容第一行不压在条上靠 `glassBarInset()` 的 padding（见上）。三项缺一不可。
     */
    avoidLayoutSafeArea: true
  };
  return options;
}
