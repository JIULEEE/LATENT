/**
 * 做什么：5 点曲线控件（Sprint B2-2 / v0.39.0）——调色页签「曲线」组用。
 * 依赖谁：theme/tokens、model/gradeParams（`CURVE_X` / `sampleCurve` / 通道表）。
 * 被谁用：pages/S2Editor 的 `curveDeck()`（浮层，盖在照片上、deck 之上）。
 *
 * 规格要点（设计文档 §8.1 同一套手感）：
 * - 绘图区 260×260：4 等分网格 + 对角参考线（y = x）+ 琥珀折线；
 * - 5 个控制点，中间点 **x / y 双向可拖**；首尾点的 x 锁定 0 / 1（只能上下拖）；
 *   相邻点的 x 至少差 `CURVE_MIN_GAP`，越过邻居时由模型夹住（控件不做第二份逻辑）；
 * - 拖动中回调 `onDraft(index, x, y)`（VM 只改草稿，不渲染）；x/y 都是显式参数，
 *   不再有模块级侧信道；松手回调 `onCommit()`
 *   → 与 PrintSlider 完全同一条 80 ms 防抖 → `regradeLive('grade')`，不进引擎；
 * - 通道切换 RGB / R / G / B 只换要编辑的数组，曲线本身由调用方持有（单一真值）；
 * - 「重置本通道」= 把当前通道拉回 y = x，点一下即提交（一步撤销）。
 * ★ 组件自己**不夹取**：单调与端点由 `model/gradeParams.withCurvePoint` 一处负责，
 *   这样拖动/键盘/撤销三条路走的是同一套规则（曲线控件不该有第二份夹取逻辑）。
 */
import { DARK, FONT_FAMILY, FONT_TABULAR, SPACE, TYPE } from '../theme/tokens';
import {
  CURVE_CHANNELS,
  CURVE_CHANNEL_LABELS,
  CURVE_POINTS,
  CURVE_X,
  CurveChannel,
  sampleCurve
} from '../model/gradeParams';

/** 绘图区边长（vp）：任务书钉的 260，页面上再套一层 10 的内边距给端点圆留位置。 */
const PLOT = 260;
/** 折线采样点数：33 = 每段 8 段（5 个控制点之间 4 段 × 8），视觉上已是折线而非多边形。 */
const SAMPLES = 33;
/** 可拖点的半径（vp）；命中区再用 44 的透明底包一层（WCAG 2.2 AA Dragging Movements）。 */
const DOT_R = 7;
/** 端点锁定 → 画成实心小方块的样子（半径更小、颜色更暗），一眼看出不能拖。 */
const LOCK_R = 4;

@ComponentV2
export struct CurveEditor {
  /** 当前通道的 10 个数 `[x0,y0,…,x4,y4]`（0…1）。**不要在这里改**：只读，改动走 onDraft。 */
  @Require @Param points: number[];
  /** 'rgb' | 'r' | 'g' | 'b'。 */
  @Require @Param channel: string;
  /** 通道切换（父级改自己持有的 channel 状态）。 */
  @Event onChannel: (ch: string) => void = () => {};
  /** 拖动中：点 i 的新 x / y（两个都是显式参数，模型直接消费）。 */
  @Event onDraft: (index: number, x: number, y: number) => void = () => {};
  /** 松手：提交（防抖重跑调色）。 */
  @Event onCommit: () => void = () => {};
  /** 重置本通道。 */
  @Event onReset: () => void = () => {};
  /**
   * v0.45.0 / FR-131：紧凑模式（参数区向上展开的 300vp 富面板用）。
   * 通道行 24 + 间隙 4 + 绘图区 270（260 网格 + 上下各 5 内边距）= 298 ≤ 300；
   * 隐藏底部「暗 / 亮」说明行——网格与控制点优先。
   */
  @Param compact: boolean = false;
  /**
   * v0.46.0 / FR-138：曲线 B 内联面板的通道选择移到二级药丸行（RGB / R / G / B），
   * 面板内不再重复画一行通道 chip。
   */
  @Param showChannels: boolean = true;

  /** 绘图区外层的内边距：普通 10（端点圆不裁），紧凑 5。 */
  private plotPad(): number {
    return this.compact ? 5 : 10;
  }

  private panelW(): number {
    return PLOT + this.plotPad() * 2;
  }

  /** 正在拖的点（-1 = 没在拖）：只影响被拖点的描边，不改曲线。 */
  @Local private dragIndex: number = -1;
  /** 起拖时的 y / x：拖动的绝对量从这里算，不累积误差。 */
  private dragFromY: number = 0;
  private dragFromX: number = 0;

  /** 折线的屏幕坐标：x 均匀、y 按 1 − y 翻（屏幕 y 向下）。 */
  private linePoints(): number[][] {
    const ys = sampleCurve(this.points, SAMPLES);
    const out: number[][] = [];
    for (let i = 0; i < ys.length; i++) {
      out.push([(i * PLOT) / (SAMPLES - 1), (1 - ys[i]) * PLOT]);
    }
    return out;
  }

  /** 第 i 个控制点的 x（越界回落中性 x）。points 是 `[x,y,…]` 交错对。 */
  private pointX(i: number): number {
    const arr = this.points;
    const at = i * 2;
    return at >= 0 && at < arr.length && Number.isFinite(arr[at]) ? arr[at] : CURVE_X[i];
  }

  private pointY(i: number): number {
    const arr = this.points;
    const at = i * 2 + 1;
    return at >= 0 && at < arr.length && Number.isFinite(arr[at]) ? arr[at] : CURVE_X[i];
  }

  /** 第 i 个控制点（i ∈ 0…4）的屏幕坐标；越界按中性画，绝不留空。 */
  private dotX(i: number): number {
    return this.pointX(i) * PLOT;
  }

  private dotY(i: number): number {
    return (1 - this.pointY(i)) * PLOT;
  }

  /** 通道色：主曲线随皮肤用 accentInk；单通道固定色在深浅底上都可辨。 */
  private channelColor(ch: string): string {
    if (ch === 'r') return '#E06B5A';
    if (ch === 'g') return '#69B87C';
    if (ch === 'b') return '#5C8FD6';
    return DARK.accentInk;
  }

  private gridLines(): number[] {
    const out: number[] = [];
    for (let i = 0; i <= 4; i++) out.push((i * PLOT) / 4);
    return out;
  }

  @Builder
  private grid() {
    // 4 等分网格：竖 5 根 + 横 5 根（含边框），1vp #242427。
    ForEach(this.gridLines(), (pos: number) => {
      Column()
        .width(1)
        .height(PLOT)
        .backgroundColor(DARK.lineSubtle)
        .position({ x: pos, y: 0 })
      Row()
        .width(PLOT)
        .height(1)
        .backgroundColor(DARK.lineSubtle)
        .position({ x: 0, y: pos })
    }, (pos: number) => `g${pos}`);
  }

  @Builder
  private diagonal() {
    // 对角参考线 y = x：一条 45° 的细线，长度就是对角线。
    Row()
      .width(PLOT * 1.4142)
      .height(1)
      .backgroundColor(DARK.lineStrong)
      .rotate({ angle: -45 })
      .position({ x: -(PLOT * 1.4142 - PLOT) / 2, y: (PLOT - 1) / 2 })
  }

  @Builder
  private dots() {
    ForEach([0, 1, 2, 3, 4], (i: number) => {
      Stack() {
        Circle()
          .width(i === 0 || i === CURVE_POINTS - 1 ? LOCK_R * 2 : DOT_R * 2)
          .height(i === 0 || i === CURVE_POINTS - 1 ? LOCK_R * 2 : DOT_R * 2)
          .fill(this.channelColor(this.channel))
          .opacity(i === 0 || i === CURVE_POINTS - 1 ? 0.55 : 1)
        // 被拖的点加一圈描边，拖的时候看得见自己在哪个点上。
        if (this.dragIndex === i) {
          Circle()
            .width(DOT_R * 2 + 10)
            .height(DOT_R * 2 + 10)
            .fill(Color.Transparent)
            .stroke(this.channelColor(this.channel))
            .strokeWidth(1)
        }
      }
      .width(44)
      .height(44)
      .position({ x: this.dotX(i) - 22, y: this.dotY(i) - 22 })
      // 端点也能上下拖（x 由模型锁死 0 / 1），所以 5 个点都挂手势。
      .hitTestBehavior(HitTestMode.Default)
      .gesture(
        PanGesture()
          .onActionStart(() => {
            this.dragIndex = i;
            this.dragFromX = this.pointX(i);
            this.dragFromY = this.pointY(i);
          })
          .onActionUpdate((event: GestureEvent) => {
            // 向上 = 提亮（屏幕 y 反向）；向右 = x 变大，两者都从起拖值算绝对量。
            const nx = this.dragFromX + event.offsetX / PLOT;
            const ny = this.dragFromY - event.offsetY / PLOT;
            // v0.44.2：x 直接作为参数传给模型（不再暂存到模块级变量）。
            this.onDraft(i, nx, ny);
          })
          .onActionEnd(() => {
            this.dragIndex = -1;
            this.onCommit();
          })
          .onActionCancel(() => {
            this.dragIndex = -1;
            this.onCommit();
          })
      )
    }, (i: number) => `dot${i}`);
  }

  @Builder
  private channelRow() {
    Row({ space: SPACE.xs }) {
      ForEach(CURVE_CHANNELS, (ch: CurveChannel, i: number) => {
        Text(CURVE_CHANNEL_LABELS[i])
          .fontSize(TYPE.microSize)
          .fontFamily(FONT_FAMILY)
          .fontFeature(FONT_TABULAR)
          .fontColor(this.channel === ch ? DARK.bgBase : DARK.textSecondary)
          .textAlign(TextAlign.Center)
          .width(34)
          .height(24)
          .borderRadius(12)
          .backgroundColor(this.channel === ch ? this.channelColor(ch) : DARK.bgRaised)
          .responseRegion({ x: 0, y: -10, width: 44, height: 44 })
          .onClick(() => this.onChannel(ch))
      }, (ch: string) => ch);
      Blank();
      Text('重置本通道')
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textSecondary)
        .height(24)
        .padding({ left: SPACE.s, right: SPACE.s })
        .borderRadius(12)
        .backgroundColor(DARK.bgRaised)
        .responseRegion({ x: 0, y: -10, width: '100%', height: 44 })
        .onClick(() => this.onReset());
    }
    .width(this.panelW())
    .height(this.compact ? 24 : 28)
    .alignItems(VerticalAlign.Center);
  }

  build() {
    Column({ space: this.compact ? 4 : SPACE.s }) {
      if (this.showChannels) {
        this.channelRow()
      }
      // 10 的内边距：端点圆（半径 7）在边界上也不会被裁掉一半。
      Stack() {
        Stack() {
          this.grid()
          this.diagonal()
          Polyline({ width: PLOT, height: PLOT })
            .points(this.linePoints())
            .stroke(this.channelColor(this.channel))
            .strokeWidth(2)
            .fill('none')
          this.dots()
        }
        .width(PLOT)
        .height(PLOT)
      }
      .width(this.panelW())
      .height(PLOT + this.plotPad() * 2)
      .padding(this.plotPad())
      .borderRadius(12)
      .backgroundColor(DARK.bgSurface)
      .border({ width: 1, color: DARK.lineSubtle })
      if (!this.compact) {
        Row() {
        Text('暗')
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
        Blank()
        Text('影调输入 → 输出')
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
        Blank()
        Text('亮')
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
      }
      .width(PLOT + 20)
      }
    }
    .width(this.panelW())
    .alignItems(HorizontalAlign.Center)
    .padding({ bottom: this.compact ? 0 : SPACE.s })
  }
}
