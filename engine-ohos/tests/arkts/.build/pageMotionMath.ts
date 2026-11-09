/**
 * 页面级转场时长的**纯算术**（可离线测试）。
 *
 * 为什么要单独抽出来：华为应用市场审核（2026-11）要求「全屏页面转场时长」按设备尺寸分档：
 *   <8.5" ≥200ms、8.5–12" ≥250ms、>12" ≥300ms。
 * 设备尺寸拿不到，只能用窗口宽度（vp）近似分档（<600 / 600–840 / >840）。
 * 分档表写死在 UI 文件里既没法单测、也容易被后来的「顺手调快」改回 160ms，
 * 所以放这里由 `engine-ohos/tests/arkts/motion.test.mjs` 钉住。
 *
 * 依赖谁：无（纯函数，不 import 任何 @kit）。
 * 被谁用：components/motion.ets（pageMotionDuration）。
 */

/** <8.5 英寸档：审核下限 200ms，留 20ms 余量。 */
export const PAGE_MS_SMALL = 220;
/** 8.5–12 英寸档：审核下限 250ms。 */
export const PAGE_MS_MEDIUM = 250;
/** >12 英寸档：审核下限 300ms。 */
export const PAGE_MS_LARGE = 300;

/** 分档边界（vp）：600 以下按手机、840 以上按大屏平板。 */
export const PAGE_W_SMALL_MAX = 600;
export const PAGE_W_LARGE_MIN = 840;

/**
 * 按窗口宽度取转场时长（ms）。
 * 宽度非法（≤0 / NaN）时按最小档处理 —— 宁可短一档也不能落到 0ms 的「单帧切换」。
 */
export function pageMotionDurationForWidth(widthVp: number): number {
  if (!Number.isFinite(widthVp) || widthVp <= 0) return PAGE_MS_SMALL;
  if (widthVp < PAGE_W_SMALL_MAX) return PAGE_MS_SMALL;
  if (widthVp <= PAGE_W_LARGE_MIN) return PAGE_MS_MEDIUM;
  return PAGE_MS_LARGE;
}
