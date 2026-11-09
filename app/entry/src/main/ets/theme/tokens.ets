/**
 * 做什么：LATENT 设计 token，唯一颜色/字号/间距来源。
 * 依赖谁：设计文档 §4。
 * 被谁用：所有页面与组件。
 */

export interface ColorTokens {
  bgBase: string;
  bgSurface: string;
  bgRaised: string;
  lineSubtle: string;
  lineStrong: string;
  textPrimary: string;
  textSecondary: string;
  textTertiary: string;
  accent: string;
  accentPressed: string;
  accentGhost: string;
  warn: string;
  warnText: string;
  overlay: string;
  /**
   * 玻璃顶栏在没有官方沉浸材质时的兜底色。
   *
   * 为什么单独一个 token 而不直接写 bgBase：两者**当前同值**（#0B0B0C），但语义不同——
   * 一个是整页底色，一个是「玻璃条色板」。R10 统一时 S2Editor 的自绘顶栏也吃这一个值，
   * 以后若着色板，两个页面会一起变，不会再出现「一页真玻璃一页近黑条」。
   */
  glassFallback: string;
}

export const DARK: ColorTokens = {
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
  glassFallback: '#0B0B0C'
};

export interface TypeTokens {
  displaySize: number;
  titleSize: number;
  sectionSize: number;
  bodySize: number;
  captionSize: number;
  microSize: number;
  readoutSize: number;
  readoutLargeSize: number;
  displayLine: number;
  titleLine: number;
  sectionLine: number;
  bodyLine: number;
  captionLine: number;
  microLine: number;
  readoutLine: number;
  readoutLargeLine: number;
}

export const TYPE: TypeTokens = {
  displaySize: 28,
  titleSize: 22,
  sectionSize: 17,
  bodySize: 15,
  captionSize: 13,
  microSize: 11,
  readoutSize: 15,
  readoutLargeSize: 28,
  displayLine: 34,
  titleLine: 28,
  sectionLine: 24,
  bodyLine: 22,
  captionLine: 18,
  microLine: 14,
  readoutLine: 20,
  readoutLargeLine: 32
};

export interface SpaceTokens {
  xs: number;
  s: number;
  m: number;
  l: number;
  xl: number;
  xxl: number;
  xxxl: number;
  pageH: number;
}

export const SPACE: SpaceTokens = {
  xs: 4,
  s: 8,
  m: 12,
  l: 16,
  xl: 24,
  xxl: 32,
  xxxl: 48,
  pageH: 16
};

export interface RadiusTokens {
  control: number;
  card: number;
  sheetTop: number;
  pill: number;
  hairline: number;
}

export const RADIUS: RadiusTokens = {
  control: 4,
  card: 8,
  sheetTop: 20,
  pill: 999,
  hairline: 1
};

export interface MotionTokens {
  instant: number;
  quick: number;
  sweep: number;
  settle: number;
  /** 底栏（HdsTabs）内容切换帧数。比 quick 长：整页内容横向滑动，160ms 会显得被"拽"过去。 */
  tab: number;
}

export const MOTION: MotionTokens = {
  instant: 120,
  quick: 160,
  sweep: 150,
  settle: 200,
  tab: 220
};

export interface MetricTokens {
  touchMin: number;
  progressBarHeight: number;
}

export const METRICS: MetricTokens = {
  touchMin: 44,
  progressBarHeight: 56
};

export const FONT_FAMILY = 'HarmonyOS Sans';
export const FONT_TABULAR = '"tnum" 1';
