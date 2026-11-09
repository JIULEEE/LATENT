/**
 * 做什么：给滚动内容加「软边」——视口顶部与底部各压一条 14vp 的 LinearGradient 蒙层，
 * 让滚到边缘的卡片/缩略图淡进底色，而不是被视口硬切掉一半。
 *
 * 为什么需要：玻璃条是**浮在内容上方**画的（`glassTitleBar` 里没开 `enableComponentSafeArea`，
 * 见 GlassTopBar 顶部注释），所以内容穿到条子底下再滚出来时，条子下沿就是一条硬边：
 * 半张卡片的直边正好贴在那条线上，观感像「卡片被切了一半」。底部同理（窗口底边）。
 *
 * 为什么是蒙层而不是给 Scroll 加 mask：`mask` 会连触摸/裁剪一起改，且 ArkUI 的 mask
 * 不支持渐变（只能形状），做不出「12–16vp 内从实色到全透明」。蒙层只画不接触摸
 * （整棵子树都写 `HitTestMode.None`，注意**不递归**——只关外层会让子节点照常吃触摸，
 * v0.34.6 前就是这样导致整页点不动的，见下面 `EdgeFadeTop` 的 ★）。
 *
 * 位置怎么定：
 *   · 顶部 = `glassBarInset() - GLASS_BAR_BREATH`：内容让位是「状态栏 + 56 条高 + 8 呼吸」，
 *     条子下沿其实在呼吸之前，所以减掉那 8vp，渐变正好从条子下沿开始往下淡出；
 *   · 底部 = 窗口底边（不再叠加 `safeBottomInset()`）：安全区那一截内容本来就被系统手势条压着，
 *     再往上抬会变成一条悬空的压暗带（v0.30.2 的 `maskExtraHeight` 就是栽在这上面）。
 *
 * 依赖谁：theme/tokens（底色）、components/GlassTopBar（让位高度）。
 * 被谁用：pages/S1Home、S7Market、S6Settings、S8Storage、AboutPage、SampleMatrixPage。
 */
import { DARK } from '../theme/tokens';
import { GLASS_BAR_BREATH, glassBarInset } from './GlassTopBar';

/** 上下两条渐变的高度（vp）：12 以下还看得出边，16 以上像一条压暗带。 */
export const EDGE_FADE_H = 14;

/** `#RRGGBB` → `rgba(r,g,b,a)`：LinearGradient 的 color 不吃 8 位 hex，只能拼串。 */
function withAlpha(hex: string, alpha: number): string {
  const r = Number.parseInt(hex.substring(1, 3), 16);
  const g = Number.parseInt(hex.substring(3, 5), 16);
  const b = Number.parseInt(hex.substring(5, 7), 16);
  return `rgba(${r},${g},${b},${alpha})`;
}

/** 不透明端 = 页面底色；透明端同色 0 透明，渐变过去才是「淡出」而不是「变灰」。 */
const FADE_SOLID = withAlpha(DARK.bgBase, 1);
const FADE_CLEAR = withAlpha(DARK.bgBase, 0);

/** 顶端渐变的起点：玻璃条下沿（内容让位减法条下沿那 8vp 呼吸，见文件头）。 */
export function edgeFadeTopInset(): number {
  return Math.max(0, glassBarInset() - GLASS_BAR_BREATH);
}

/** 底端渐变的落点：贴窗口底边（0），不做安全区让位（理由见文件头）。 */
export function edgeFadeBottomInset(): number {
  return 0;
}

/**
 * 顶部软边。放在滚动容器的**兄弟**位置（同一个 Stack 里，排在其后），
 * 满屏压一层 + 只画顶部一条，因此不需要页面知道自己滚到哪。
 *
 * ★ v0.34.6 模拟器实测（用户「点击不了任何…只有切换tab有反应」）：这里原来用 `Blank()` 把那条
 *   渐变顶到顶部，`Column` 自己写 `HitTestMode.None` 只挡自己——**子节点照样参与命中测试**，
 *   `Blank()` 与内层渐变 `Column` 都是默认 `Default`，于是这个满屏蒙层把下面整页内容的触摸全部
 *   截胡（dumpLayout 里就是 `Column[0,137][1276,2848] None > Blank[0,381][1276,2848] Default`），
 *   表现成「除了页签栏（在覆盖层之外）点什么都没反应」。
 *   现在起：不用 `Blank`（改用 `justifyContent` 定位），内层渐变也写 `HitTestMode.None`，
 *   整棵软边子树彻底不接触摸。
 */
@Builder
export function EdgeFadeTop() {
  Column() {
    Column()
      .width('100%')
      .height(EDGE_FADE_H)
      .linearGradient({
        angle: 180,
        colors: [[FADE_SOLID, 0], [FADE_CLEAR, 1]]
      })
      .hitTestBehavior(HitTestMode.None)
  }
  .width('100%')
  .height('100%')
  .padding({ top: edgeFadeTopInset() })
  .justifyContent(FlexAlign.Start)
  // 只画不接触摸：压满整屏也不许挡住滚动手势与卡片点击（子节点同样要 None，见文件头注释）。
  .hitTestBehavior(HitTestMode.None)
  .accessibilityLevel('no')
}

/** 底部软边：与 `EdgeFadeTop` 同一份参数，方向相反（透明 → 实色）。 */
@Builder
export function EdgeFadeBottom() {
  Column() {
    Column()
      .width('100%')
      .height(EDGE_FADE_H)
      .linearGradient({
        angle: 180,
        colors: [[FADE_CLEAR, 0], [FADE_SOLID, 1]]
      })
      .hitTestBehavior(HitTestMode.None)
  }
  .width('100%')
  .height('100%')
  .padding({ bottom: edgeFadeBottomInset() })
  .justifyContent(FlexAlign.End)
  .hitTestBehavior(HitTestMode.None)
  .accessibilityLevel('no')
}
