import { curves, display } from '@kit.ArkUI';
import { pageMotionDurationForWidth } from '../model/pageMotionMath';

/**
 * 做什么：全应用唯一的**页面级转场**规格 —— 纯淡入淡出（无位移、无缩放），
 *         时长按屏幕宽度分档（<600vp 220ms / 600–840vp 250ms / >840vp 300ms）。
 * 依赖谁：@kit.ArkUI（display / curves）、model/pageMotionMath（分档表）。
 * 被谁用：9 个 @Entry 压栈页（S2Editor / S8Storage / AboutPage / AboutDetailPage /
 *         DiagnosticsPage / EditorGuidePage / OnboardingPage / SampleMatrixPage / SettingsPage）
 *         的 `pageTransition()`。
 *
 * ★ 为什么单独一个文件：九页各抄一份大对象必然漂移（本项目已有一份重复 6 遍的自绘返回行）。
 *
 * ★ 2026-11 华为应用市场审核第 3/4 条（这次改动的唯一原因）：
 *   1. 全屏页面转场时长 ≥200ms（<8.5"）/ ≥250ms（8.5–12"）/ ≥300ms（>12"）；
 *   2. 页面转场必须是**淡入淡出**：不许单帧切换、不许左右/上下位移切换，曲线优先弹簧。
 *   旧规格是 160ms + 8px 上移（设计文档 §27），两条都撞在审核意见上，已整体替换：
 *   `translate` 全部删除（位移即"上下位移切换"，审核明确不接受），时长走分档函数。
 *   位移常量 PAGE_SHIFT_Y 随之删除 —— 留着就会有人再把它接回去。
 *
 * ★ 曲线：`curves.springCurve(0, 1, 228, 30)` —— velocity 0 / mass 1 / stiffness 228 /
 *   damping 30 是临界阻尼（不弹跳、不过冲）的常用档，观感是"稳稳收住"而不是 ease-out 的急停。
 *   选它而不是 `interpolatingSpring` / `springMotion`：后两者**自带时长**，会盖掉我们显式给的
 *   duration，审核要的 220/250/300ms 就无从保证；`springCurve` 只提供曲线形状，
 *   时长仍由 `PageTransitionOptions.duration` 决定，两条要求能同时满足。
 *   `PageTransitionOptions.curve` 的类型是 `Curve | string | ICurve`（page_transition.d.ts），
 *   `springCurve` 返回 `ICurve`，类型合法。
 */

/**
 * 页面进/出场统一曲线：临界阻尼弹簧（不过冲）。
 * 为什么不是 `Curve.Friction`：Friction 也满足"非位移"要求，但它是三段速度表，
 * 中段会"滑一下再停"；弹簧的收尾更贴合本 App 的玻璃材质观感。
 */
export function pageCurve(): ICurve {
  return curves.springCurve(0, 1, 228, 30);
}

/**
 * 当前设备的页面转场时长（ms）。
 * 用**窗口宽度**近似设备尺寸分档：手机竖屏 ≈360–430vp、折叠展开/小平板 ≈600–840vp、
 * 大平板 >840vp。拿不到 display 时按最小档（220ms），任何情况下都不会低于审核下限 200ms。
 */
export function pageMotionDuration(): number {
  let widthVp = 0;
  try {
    widthVp = px2vp(display.getDefaultDisplaySync().width);
  } catch (error) {
    widthVp = 0;
  }
  return pageMotionDurationForWidth(widthVp);
}

/**
 * 进场参数：**字面量** 320ms + 弹簧曲线。页面自己只写 `.opacity(0)`，**不许再给 translate/scale**。
 * duration 必须是字面量 —— AGENTS §3：ArkTS 会忽略函数返回值，`duration: pageMotionDuration()`
 * 在 PageTransitionEnter/Exit 里不生效。
 *
 * v0.59.21（2026-11-18 华为审核驳回「转场动效时长过短 · 页面切换 11 帧 / 159ms」）：
 * 250 → **320**。320 仍满足 AGENTS §1.4 三档（≥200 / ≥250 / ≥300，>12″ 也过），
 * 同时按审核那套「画面有可见变化的帧」口径留出余量：弹簧曲线(0,1,228,30) 在标称时长的
 * 前 ~64% 就走完大部分变化，250 × 0.64 ≈ 159ms —— 正好是驳回里那个数；320 × 0.64 ≈ 205ms。
 * 改这个字面量必须同一轮改 design/18 §1 的转场行。
 *
 * `pageMotionDuration()` 仍保留给页签切换（HdsTabs.animationDuration）使用。
 */
export function pageEnter(): PageTransitionOptions {
  return { duration: 320, curve: pageCurve() };
}

/**
 * 出场参数：与进场同档同曲线，同样使用字面量 320ms（理由见 pageEnter）。
 */
export function pageExit(): PageTransitionOptions {
  return { duration: 320, curve: pageCurve() };
}
