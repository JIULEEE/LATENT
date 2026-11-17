/**
 * 做什么：给滚动内容加「底部软边」——视口底部压一条 14vp 的 LinearGradient 蒙层，
 * 让滚到窗口底边的卡片/缩略图淡进底色，而不是被视口硬切掉一半。
 *
 * v0.56.5：删除顶部软边。用户真机截图反馈设置页玻璃标题栏下沿
 * 有一条很明显的黑线，线下还有一段发黑的渐变阴影。根因是顶部渐变第一档色
 * `FADE_SOLID` 完全不透明，且起点（`glassBarInset() - GLASS_BAR_BREATH`）正好贴在
 * 玻璃条下沿 —— 视觉上就是「实心黑线 + 向下渐隐的阴影」。HDS 沉浸材质 +
 * `IMMERSIVE_GRADIENT_BLUR` 已负责条子边界的过渡，不需要在内容上再压一层。
 * 底部软边保留：方向相反（透明 → 页面底色），不会在边缘产生实心黑线。
 *
 * 为什么是蒙层而不是给 Scroll 加 mask：`mask` 会连触摸/裁剪一起改，且 ArkUI 的 mask
 * 不支持渐变（只能形状），做不出「12–16vp 内从透明到实色」。蒙层只画不接触摸
 * （整棵子树都写 `HitTestMode.None`，注意**不递归**——只关外层会让子节点照常吃触摸，
 * v0.34.6 前就是这样导致整页点不动的）。
 *
 * 位置怎么定：底部 = 窗口底边（不再叠加 `safeBottomInset()`）：安全区那一截内容本来就被
 * 系统手势条压着，再往上抬会变成一条悬空的压暗带（v0.30.2 的 `maskExtraHeight` 就栽在这上面）。
 *
 * 依赖谁：theme/tokens（底色）。
 * 被谁用：pages/S1Home、S7Market、S6Settings、S8Storage、AboutPage、SampleMatrixPage、VersionLogPage。
 */
import { DARK } from '../theme/tokens';

/** 底部渐变的高度（vp）：12 以下还看得出边，16 以上像一条压暗带。 */
export const EDGE_FADE_H = 14;

/** `#RRGGBB` → `rgba(r,g,b,a)`：LinearGradient 的 color 不吃 8 位 hex，只能拼串。 */
function withAlpha(hex: string, alpha: number): string {
  const r = Number.parseInt(hex.substring(1, 3), 16);
  const g = Number.parseInt(hex.substring(3, 5), 16);
  const b = Number.parseInt(hex.substring(5, 7), 16);
  return `rgba(${r},${g},${b},${alpha})`;
}

/** 不透明端 = 页面底色；透明端同色 0 透明，渐变过去才是「淡出」而不是「变灰」。 */
/** ★ skin：必须每次现读 DARK.bgBase，模块级常量切皮肤后会留旧色。 */
function fadeSolid(): string {
  return withAlpha(DARK.bgBase, 1);
}

function fadeClear(): string {
  return withAlpha(DARK.bgBase, 0);
}

/** 底端渐变的落点：贴窗口底边（0），不做安全区让位（理由见文件头）。 */
export function edgeFadeBottomInset(): number {
  return 0;
}

/** 底部软边：透明 → 页面底色，方向朝下，只画不接触摸。 */
@Builder
export function EdgeFadeBottom() {
  Column() {
    Column()
      .width('100%')
      .height(EDGE_FADE_H)
      .linearGradient({
        angle: 180,
        colors: [[fadeClear(), 0], [fadeSolid(), 1]]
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
