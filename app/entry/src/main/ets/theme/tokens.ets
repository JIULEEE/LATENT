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
  /** 非模态浮层的遮罩（设计文档 §1.3：全站只允许 overlay 0.72 与 scrim 0.32 两档）。 */
  scrim: string;
  /** 玻璃底色（唯一一份）：胶囊 / 面板 / 徽标 / 圆钮。 */
  glassFill: string;
  /** 玻璃描边（唯一一份）。 */
  glassBorder: string;
  /**
   * 玻璃顶栏在没有官方沉浸材质时的兜底色（顶栏/底栏都用它）。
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
  scrim: 'rgba(0,0,0,0.32)',
  glassFill: 'rgba(20,20,22,0.34)',
  glassBorder: 'rgba(255,255,255,0.06)',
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
  // 设计文档 §2：动效一律 ≥ 200ms（`quick 160` / `sweep 150` 低于门槛，v0.54 起作废）。
  // `instant` 留给「无位移的状态色切换」，也已经抬到 200：低于 200 的时长在真机上读成闪一下。
  instant: 200,
  quick: 200,
  sweep: 200,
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

/**
 * 白色 alpha 阶梯（设计文档 §2）：页面里禁止再写 `rgba(255,255,255,...)`。
 * 值就是这几个，别再顺手加 0.10 / 0.20 之类的新档。
 */
export interface WhiteScale {
  readonly w06: string;
  readonly w12: string;
  readonly w18: string;
  readonly w28: string;
  readonly w32: string;
}

export const WHITE: WhiteScale = {
  w06: 'rgba(255,255,255,0.06)',
  w12: 'rgba(255,255,255,0.12)',
  w18: 'rgba(255,255,255,0.18)',
  w28: 'rgba(255,255,255,0.28)',
  w32: 'rgba(255,255,255,0.32)'
};

export const FONT_FAMILY = 'HarmonyOS Sans';
export const FONT_TABULAR = '"tnum" 1';
