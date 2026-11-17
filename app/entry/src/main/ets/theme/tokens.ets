/**
 * 做什么：LATENT 设计 token，唯一颜色/字号/间距来源。
 * 依赖谁：设计文档 §4、theme/default（负片纯数据快照）。
 * 被谁用：所有页面与组件。
 */
import { NEGATIVE_DEFAULT } from './default';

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
  /** 压在 DARK.overlay / 玻璃 overlay 上的主文字，四档都是浅色，不随深浅反转。 */
  overlayText: string;
  /** 同上，次级文字。 */
  overlayTextDim: string;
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
  /**
   * 文字级琥珀：深色皮肤等于 `accent`；浅色皮肤必须用深化后的琥珀，
   * 否则琥珀压浅底过不了 4.5:1（对比度由 palette.test.mjs 逐套验算）。
   */
  accentInk: string;
  /** 琥珀填充钮上的字色（深色皮肤用整页底色）。 */
  onAccent: string;
  /**
   * 药丸选中态底色。与 `pillText`、`wash` 成对使用：
   * 三者共同保证「选中 = 最大对比」在深/浅皮肤都成立（design/18 的选中态反转律）——
   * 深色皮肤选中底取亮白、浅色皮肤选中底取墨黑，选中字永远压在该底上 ≥ 4.5:1。
   */
  pillFill: string;
  /** 药丸选中态文字色（压在 `pillFill` 上）；与 `pillFill` 成对，保证选中态最大对比。 */
  pillText: string;
  /** 惰性药丸/未选中填充的浅色底：深色=白 6%，浅色=墨 6%；与选中态 `pillFill` 成对区分。 */
  wash: string;
  /** 编辑器判片舞台底色：四套皮肤同值 #0F0F11，不随皮肤漂移。 */
  stage: string;
}

/**
 * ★ 这是「当前生效皮肤」的活对象：`theme/active.ets#applyTheme()` 会把所选皮肤的
 *   字段逐个拷贝进来。页面继续只读 `DARK.*`，所以现网默认（负片）视觉与行为不变。
 *
 * @ObservedV2 + @Trace：切皮肤时原地改字段，所有读 `DARK.*` 的 V2 组件自动重绘。
 * `DARK` 这个名字沿用历史，语义是「当前生效色板」，不专指深色皮肤。
 *
 * 字段初值一律读 `NEGATIVE_DEFAULT`（单一来源），不要在本文件再抄一遍色值。
 */
@ObservedV2
export class LiveTokens implements ColorTokens {
  @Trace bgBase: string = NEGATIVE_DEFAULT.bgBase;
  @Trace bgSurface: string = NEGATIVE_DEFAULT.bgSurface;
  @Trace bgRaised: string = NEGATIVE_DEFAULT.bgRaised;
  @Trace lineSubtle: string = NEGATIVE_DEFAULT.lineSubtle;
  @Trace lineStrong: string = NEGATIVE_DEFAULT.lineStrong;
  @Trace textPrimary: string = NEGATIVE_DEFAULT.textPrimary;
  @Trace textSecondary: string = NEGATIVE_DEFAULT.textSecondary;
  @Trace textTertiary: string = NEGATIVE_DEFAULT.textTertiary;
  @Trace accent: string = NEGATIVE_DEFAULT.accent;
  @Trace accentPressed: string = NEGATIVE_DEFAULT.accentPressed;
  @Trace accentGhost: string = NEGATIVE_DEFAULT.accentGhost;
  @Trace warn: string = NEGATIVE_DEFAULT.warn;
  @Trace warnText: string = NEGATIVE_DEFAULT.warnText;
  @Trace overlay: string = NEGATIVE_DEFAULT.overlay;
  @Trace overlayText: string = NEGATIVE_DEFAULT.overlayText;
  @Trace overlayTextDim: string = NEGATIVE_DEFAULT.overlayTextDim;
  @Trace scrim: string = NEGATIVE_DEFAULT.scrim;
  @Trace glassFill: string = NEGATIVE_DEFAULT.glassFill;
  @Trace glassBorder: string = NEGATIVE_DEFAULT.glassBorder;
  @Trace glassFallback: string = NEGATIVE_DEFAULT.glassFallback;
  @Trace accentInk: string = NEGATIVE_DEFAULT.accentInk;
  @Trace onAccent: string = NEGATIVE_DEFAULT.onAccent;
  @Trace pillFill: string = NEGATIVE_DEFAULT.pillFill;
  @Trace pillText: string = NEGATIVE_DEFAULT.pillText;
  @Trace wash: string = NEGATIVE_DEFAULT.wash;
  @Trace stage: string = NEGATIVE_DEFAULT.stage;
}

/** 当前生效皮肤（活对象）。名字沿用 DARK 以保持调用点零改动；语义见上方注释。 */
export const DARK: LiveTokens = new LiveTokens();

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
