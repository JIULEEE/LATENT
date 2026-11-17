/**
 * 做什么：负片皮肤的**纯数据快照**（现网默认视觉）。
 * 依赖谁：只有 `./tokens` 的 `ColorTokens` 接口（`import type`，零运行期依赖）。
 * 被谁用：theme/tokens.ets（LiveTokens 的字段初值）、engine-ohos/tests/arkts/palette.test.mjs。
 *
 * ★ 本文件只放数据：不 import `@kit/*`、不写装饰器、不加任何行为（单测把它直接拷成 .ts 运行）。
 * ★ 这是单一来源：`LiveTokens` 的初值全部读这里，不要在别处再抄一遍这 26 个值。
 */
import type { ColorTokens } from './tokens';

/** 负片皮肤（当前生效默认值）。字段集合与 `ColorTokens` 必须一致。 */
export const NEGATIVE_DEFAULT: ColorTokens = {
  bgBase: '#0B0B0C',
  bgSurface: '#141416',
  bgRaised: '#1B1B1E',
  lineSubtle: '#242427',
  lineStrong: '#3A3A3E',
  textPrimary: '#EDEDEF',
  textSecondary: '#9BA3A8',
  textTertiary: '#9CA2A8',
  accent: '#E8A33D',
  accentPressed: '#C98528',
  accentGhost: 'rgba(232,163,61,0.12)',
  warn: '#C9584A',
  warnText: '#D26354',
  overlay: 'rgba(0,0,0,0.72)',
  overlayText: '#EDEDEF',
  overlayTextDim: '#9CA2A8',
  scrim: 'rgba(0,0,0,0.32)',
  glassFill: 'rgba(20,20,22,0.34)',
  glassBorder: 'rgba(255,255,255,0.06)',
  glassFallback: '#0B0B0C',
  accentInk: '#E8A33D',
  onAccent: '#0B0B0C',
  pillFill: '#FFFFFF',
  pillText: '#0B0B0C',
  wash: 'rgba(255,255,255,0.06)',
  stage: '#0F0F11'
};
