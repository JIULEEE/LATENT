/**
 * 做什么：参数滑杆 = 刻度尺（设计文档 §8.1）。印相层的四支与前期层的四支共用。
 * 依赖谁：theme/tokens、model/paramSpec（窄契约）、model/printParams（刻度吸附/读数格式）。
 * 被谁用：PrintPanel、ShootPanel。
 *
 * 规格要点：
 * - 细刻度每 `step` 一格（1vp 宽 #242427），主刻度每 `majorStep` 一根 8vp 高；
 *   v0.59.19：长量程（温度 201 格 / 色相 361 格）按轨道实测宽度「每根 ≥4vp」抽稀，
 *   否则 361 根 ×1vp 会向右溢出轨道压住 `+` 与读数（真机 156vp 轨道被画成 361vp）；
 * - 当前值是琥珀竖线 + 上方读数（tabular-nums，数值与单位分开）；
 * - 两端各有 44×44 的 −/+ 热区（WCAG 2.2 AA Dragging Movements）；
 * - 双击刻度尺回到中性值；
 * - 拖动中只回调 `onDraft`（不碰引擎），松手回调 `onCommit`（由 VM 防抖重印）。
 * - 触感：值跨过 1/16 量程的档位时给一次轻触（services/haptics），**按档位而不是按帧**，
 *   否则拖动时每帧都振 = 一直在嗡。
 */
import { DARK, FONT_FAMILY, FONT_TABULAR, RADIUS, SPACE, TYPE } from '../theme/tokens';
import { promptAction } from '@kit.ArkUI';
import { formatUi, parseUiInput, snapUi } from '../model/printParams';
import { SliderSpec } from '../model/paramSpec';
import { hapticTick } from '../services/haptics';

/**
 * 触感档位数：整条量程切成 16 档，跨档才振一次。
 * 为什么是 16：8 档太粗（细滑时几十像素没反馈），32 档在 `step` 很小的参数上又回到「每帧都振」。
 */
const HAPTIC_STEPS = 16;

/**
 * 行模式（v0.44.4）：只画「− | 刻度尺 | + | 读数 | 归零」，共用一条垂直中线。
 * 参数名与「!」已上移到页面自绘的标题行（圆钮在 v0.44.4 被否决并删除）。
 */
const ROW_H = 48;
// v0.59.18：38 → 56。44vp 扣除 SPACE.xs 左右内边距后仍装不下最宽读数
// （`360°` / `+100` / `−100`），末字符 `°` 被 maxLines(1) 截掉——显示错数值比
// 布局位移严重；实测 56 才装下。左侧刻度尺是 layoutWeight(1)，多出的 12vp 只压缩
// 刻度；`归零` 在最右端，位置与行高都不动（真机 dumpLayout 前后实测）。
// 另加 minFontSize(9) / maxFontSize(TYPE.captionSize) 兜底：极端字体缩放下自动缩字，
// 不再裁字符（行模式与非行模式两处读数都加）。
const READOUT_W = 56;

interface TickMark {
  index: number;
  major: boolean;
  zero: boolean;
}

@ComponentV2
export struct PrintSlider {
  @Require @Param spec: SliderSpec;
  /** UI 单位下的当前值。 */
  @Require @Param value: number;
  /** UI 单位下的中性值（双击归零的目标）。 */
  @Require @Param neutralUi: number;
  /** 紧凑模式：嵌在底部操作区里时用（chip 已经写了参数名，标签行压到 16、无下边距）。 */
  @Param compact: boolean = false;
  /** 非空时覆盖 spec.label：情境滑杆用 chip 名（印相曝光/颗粒…）。 */
  @Param labelOverride: string = '';
  /** 非空时覆盖读数文本：情境滑杆要显示「相对中性的差」（+0.12 而不是 1.12）。 */
  @Param valueText: string = '';
  /**
   * v0.44.4 行模式：只保留滑杆本体（刻度尺 / ± / 读数 / 归零），
   * 参数名与「!」由页面自绘的标题行负责——v0.44.0–v0.44.3 的 46vp 圆钮已删除。
   */
  @Param rowMode: boolean = false;
  /** v0.30.5：参数名右侧的「!」。false 时**不占位**（editorGuide 查不到文案就不显示，宁缺勿错）。 */
  @Param showHelp: boolean = false;
  /** 点「!」：由调用方查文案并开弹框，滑杆自己不知道任何说明文字。 */
  @Event onHelp: () => void = () => {};
  @Event onDraft: (ui: number) => void = () => {};
  @Event onCommit: () => void = () => {};

  @Local ticks: TickMark[] = [];
  /**
   * v0.59.19：实际画出来的刻度（`ticks` 的抽稀子集）。
   * 为什么单独一份：`ticks` 只随 spec 变，抽稀比例还随轨道实测宽度变；分两份后
   * 旋转 / 切参数只需重算 `visibleTicks`，不用重建整张刻度表。
   */
  @Local visibleTicks: TickMark[] = [];
  @Local trackW: number = 0;
  /** v0.46.1 / FR-141：点读数弹出的数字输入面板（bindSheet FIT_CONTENT）。 */
  @Local inputSheetOpen: boolean = false;
  @Local inputText: string = '';
  /**
   * v0.59.21（华为审核驳回 2026-11-18「长按读数超过 800ms 无响应」）：
   * toast 是系统浮窗、2 秒后消失，审核的自动化检查在控件树里看不到任何变化，
   * 于是判「手势无响应」。这里让读数**本身**变文案（`已归零`）停留 1.5s：
   * 控件树里是一次真实的文本变化，肉眼也看得见，且不改宽高、不位移。
   */
  @Local zeroNudge: boolean = false;
  private zeroNudgeTimer: number = -1;
  private dragFrom: number = 0;
  /** 上一次触发触感的档位（-1 = 还没触发过；松手不重置，连拖两次不会重复响同一档）。 */
  private lastHapticBucket: number = -1;

  aboutToAppear(): void {
    this.rebuildTicks();
  }

  aboutToDisappear(): void {
    if (this.zeroNudgeTimer >= 0) {
      clearTimeout(this.zeroNudgeTimer);
      this.zeroNudgeTimer = -1;
    }
  }

  /**
   * v0.54.0 审计 B12：印相页 / 调色页在**同一个分支**里只换 `spec`，ArkUI 复用组件实例，
   * aboutToAppear 不会再跑——切到量程不同的参数（曝光 41 格 → C 中性 201 格）时刻度停在旧的。
   * 所以 spec / neutralUi 一变就重建刻度，触感档位也从头算。
   */
  @Monitor('spec', 'neutralUi')
  onSpecChanged(): void {
    this.lastHapticBucket = -1;
    this.rebuildTicks();
  }

  private rebuildTicks(): void {
    const count = Math.round((this.spec.max - this.spec.min) / this.spec.step);
    const ticks: TickMark[] = [];
    for (let i = 0; i <= count; i++) {
      const ui = this.spec.min + i * this.spec.step;
      const steps = (ui - this.spec.min) / this.spec.majorStep;
      ticks.push({
        index: i,
        major: Math.abs(steps - Math.round(steps)) < 1e-6,
        zero: Math.abs(ui - this.neutralUi) < 1e-6
      });
    }
    this.ticks = ticks;
    this.rebuildVisibleTicks();
  }

  /**
   * v0.59.19 刻度抽稀（缺陷 A）：`Row(width('100%'))` 里的刻度若按 spec.step 全画，
   * 温度 201 根 / 色相 361 根会以 SpaceBetween 铺满**行剩余宽**而不是轨道宽 —— 真机
   * 轨道实测只有 156vp，361 根 1vp 刻度连成一条浅灰横带并向右溢出 ≈144vp，
   * 压住 `+`、读数与 `归零`。
   *
   * 规则：
   * - 每根刻度至少占 4vp：`maxTicks = max(8, floor(trackW / 4))`。下限 8 保证极窄轨道
   *   仍能看出尺子两端（否则只剩中性值一根）。
   * - 超量时用 `stride = ceil(total / maxTicks)` 等距抽稀，保留「主刻度」与「中性值」
   *   不抽掉 —— 它们是读数参照物，抽掉比密一点更难读。
   * - `trackW` 为 0（首帧尚未 onAreaChange）时先保留全部，宽度到达后会由
   *   `@Monitor('trackW')` 重算。
   *
   * 主批次对照组：抽稀只影响刻度，`360°` 读数宽度（56）与 `归零` bounds 不应变化。
   */
  private rebuildVisibleTicks(): void {
    const all = this.ticks;
    if (all.length === 0) {
      this.visibleTicks = [];
      return;
    }
    if (this.trackW <= 0) {
      this.visibleTicks = all;
      return;
    }
    const maxTicks = Math.max(8, Math.floor(this.trackW / 4));
    if (all.length <= maxTicks) {
      this.visibleTicks = all;
      return;
    }
    const stride = Math.ceil(all.length / maxTicks);
    const visible: TickMark[] = [];
    for (let i = 0; i < all.length; i++) {
      const tick = all[i];
      if (tick.index % stride === 0 || tick.major || tick.zero) visible.push(tick);
    }
    this.visibleTicks = visible;
  }

  /** 轨道宽度变化（首帧测量、旋转、换参数导致布局重排）时重算抽稀比例。 */
  @Monitor('trackW')
  onTrackChanged(): void {
    this.rebuildVisibleTicks();
  }

  /** 0…1 的位置，用来放琥珀竖线。 */
  private ratio(): number {
    const span = this.spec.max - this.spec.min;
    if (span <= 0) return 0;
    return Math.min(1, Math.max(0, (this.value - this.spec.min) / span));
  }

  /**
   * 值 → 触感档位：跨档才 `hapticTick()`。
   * ★ 放在 emitDraft 里而不是三个手势回调里各写一遍：双击归零、单击跳点、拖动
   *   都走同一个出口，漏一条就没有反馈。
   */
  private tickOnStep(ui: number): void {
    const span = this.spec.max - this.spec.min;
    if (!(span > 0)) return;
    const bucket = Math.round(((ui - this.spec.min) / span) * HAPTIC_STEPS);
    if (bucket === this.lastHapticBucket) return;
    this.lastHapticBucket = bucket;
    hapticTick();
  }

  /** `onDraft` 的唯一出口：先按档位振一下，再交给调用方。 */
  private emitDraft(ui: number): void {
    this.tickOnStep(ui);
    this.onDraft(ui);
  }

  /** 圆钮/读数的「已改」判定：与中性值差 < 1e-6 视为中性（与调色页同一个阈值）。 */
  private isDirty(): boolean {
    return Math.abs(this.value - this.neutralUi) >= 1e-6;
  }

  private readoutText(): string {
    return this.valueText.length > 0 ? this.valueText : formatUi(this.spec, this.value);
  }

  /**
   * v0.46.1 / FR-141（104-v0.42-UX重构.md:79 挂账）：点读数弹数字输入面板。
   * 输入值与拖动走同一条路：parseUiInput（clamp + 吸附 step）→ emitDraft → onCommit。
   * v0.48.3：越界不再拒收（旧版 toast 后关面板，白输一次），改成夹到 min/max + 提示后照常提交；
   * 非法输入保留面板不关，用户可以直接重输。
   */
  private openInputSheet(): void {
    this.inputText = formatUi(this.spec, this.value);
    this.inputSheetOpen = true;
  }

  private commitInput(): void {
    const result = parseUiInput(this.spec, this.inputText);
    if (!result.ok) {
      promptAction.showToast({ message: result.message });
      return;
    }
    if (result.clamped) promptAction.showToast({ message: result.message });
    // v0.49.0 审查 S3：值没变就不发 draft / 不提交，避免无意义重建。
    if (Math.abs(result.value - this.value) < 1e-9) {
      this.inputSheetOpen = false;
      return;
    }
    this.emitDraft(result.value);
    this.onCommit();
    this.inputSheetOpen = false;
  }

  /** 读数输入面板：TextInput + 取消 / 确认。 */
  @Builder
  inputSheet() {
    Column({ space: 12 }) {
      Text(`${this.labelOverride.length > 0 ? this.labelOverride : this.spec.label} · 输入数值`)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.bodySize)
        .fontColor(DARK.textPrimary)
      Row({ space: 8 }) {
        TextInput({ text: this.inputText })
          // v0.49.0 审查 M7：min<0 的参数（M/Y 滤镜、曝光补偿）必须允许输入前导 `-`；
          // NUMBER_DECIMAL 键盘没有负号，改成 Normal 才能输负数。
          .type(this.spec.min < 0 ? InputType.Normal : InputType.NUMBER_DECIMAL)
          .enterKeyType(EnterKeyType.Done)
          .fontFamily(FONT_TABULAR)
          .fontSize(TYPE.bodySize)
          .fontColor(DARK.textPrimary)
          .backgroundColor(DARK.bgRaised)
          .borderRadius(RADIUS.control)
          .layoutWeight(1)
          .onChange((v: string) => {
            this.inputText = v;
          })
          // v0.49.0 审查 S4：软键盘「完成」直接提交，不用先收键盘再点确认。
          .onSubmit(() => {
            this.commitInput();
          })
          .defaultFocus(true)
        Text(this.spec.unit)
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
      }
      .alignItems(VerticalAlign.Center)
      Row({ space: 8 }) {
        Button('取消')
          .layoutWeight(1)
          .backgroundColor(DARK.bgRaised)
          .fontColor(DARK.textSecondary)
          .onClick(() => {
            this.inputSheetOpen = false;
          })
        Button('确认')
          .layoutWeight(1)
          .backgroundColor(DARK.accent)
          .fontColor(DARK.onAccent)
          .onClick(() => {
            this.commitInput();
          })
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 16, bottom: 24 })
  }

  /** 点圆钮 = 归零：先按中性值走一次 draft（触感/回调同拖动），再提交一次。 */
  private zero(): void {
    if (Math.abs(this.value - this.neutralUi) < 1e-9) return;
    this.emitDraft(this.neutralUi);
    this.onCommit();
  }

  private paramLabel(): string {
    return this.labelOverride.length > 0 ? this.labelOverride : this.spec.label;
  }

  /**
   * 审核驳回修复「长按超过 800ms 无响应」：长按读数与点「归零」都走这里。
   * 根因：旧版直接调 `zero()`，值已在中性值时第一行就 return，屏幕毫无变化。
   * 现在无论改没改都 **触感 + toast**；已中性时文案不同，用户能确认手势被识别。
   */
  private zeroWithFeedback(): void {
    this.showZeroNudge();
    if (Math.abs(this.value - this.neutralUi) < 1e-9) {
      hapticTick();
      promptAction.showToast({ message: `${this.paramLabel()}已是中性值` });
      return;
    }
    this.zero();
    promptAction.showToast({ message: `已归零 · ${this.paramLabel()}` });
  }

  /** 读数上的可见回执（1.5s）：不依赖 toast，控件树里也能看到这次长按被识别了。 */
  private showZeroNudge(): void {
    this.zeroNudge = true;
    if (this.zeroNudgeTimer >= 0) clearTimeout(this.zeroNudgeTimer);
    this.zeroNudgeTimer = setTimeout(() => {
      this.zeroNudgeTimer = -1;
      this.zeroNudge = false;
    }, 1500);
  }

  private bump(direction: number): void {
    const next = snapUi(this.spec, this.value + direction * this.spec.step);
    if (Math.abs(next - this.value) < 1e-9) return;
    this.emitDraft(next);
    this.onCommit();
  }

  @Builder
  stepZone(sign: number) {
    Column() {
      Text(sign > 0 ? '+' : '−')
        .fontSize(TYPE.sectionSize)
        .fontColor(DARK.textSecondary)
    }
    // v0.59.19：`+` 盒 34 → 26，字形右移约 4vp（行模式下轨道同时 +8vp）。`−` 保持 34。
    // 为什么只收 `+`：左端 `−` 的外侧就是屏幕边，收了只会更贴边；右端 `+` 与读数之间
    // 原本就没有呼吸位，收 8vp 正好补回来，且不挪读数 / `归零`（主批次对照组）。
    .width(sign > 0 ? 26 : 34)
    .height(34)
    .justifyContent(FlexAlign.Center)
    .borderRadius(4)
    // 视觉尺寸可变，热区恒为 44×44（WCAG 2.5.5）：`−` 外挑 5vp，`+` 盒窄 8vp 后外挑 9vp。
    .responseRegion({ x: sign > 0 ? -9 : -5, y: -5, width: 44, height: 44 })
    .onClick(() => {
      this.bump(sign);
    })
  }

  /** 行模式右端读数：固定宽度，读数与单位分开；中性灰、改动后琥珀（与圆钮描边同色）。 */
  @Builder
  readout() {
    Row({ space: 2 }) {
      // v0.59.21：长按后 1.5s 内读数换成「已归零」——审核口径要的是**控件自己有变化**。
      Text(this.zeroNudge ? '已归零' : this.readoutText())
        .fontFamily(FONT_TABULAR)
        .fontFeature(FONT_TABULAR)
        .fontSize(TYPE.captionSize)
        .fontWeight(600)
        .fontColor(this.zeroNudge || this.isDirty() ? DARK.accentInk : DARK.textSecondary)
        .width(READOUT_W)
        .height(18)
        // v0.59.18：读数下划线改用「文字下划线装饰线」，线与字形严格等宽、只落在文字下。
        // 旧写法 .border({ width: { bottom: … } }) 的线横跨整个布局宽度（固定 56vp），
        // 短读数（0°、1.00）的线远长于文字，非行模式还会外溢压到下方内容。
        // 宽高与热区都不动，整行没有位移。
        // 中性字 textSecondary (#9BA3A8) 压 bgBase = 7.68:1；脏态 accentInk = 9.12:1。
        .decoration({ type: TextDecorationType.Underline, color: DARK.lineStrong })
        .padding({ left: SPACE.xs, right: SPACE.xs })
        .textAlign(TextAlign.End)
        .maxLines(1)
        // v0.59.18：极端字体缩放下自动缩字（9…13fp），而不是把末字符裁掉。
        .minFontSize(9)
        .maxFontSize(TYPE.captionSize)
        .responseRegion({ x: 0, y: -13, width: READOUT_W, height: 44 })
        .gesture(
          // v0.48.3 / FR-141：单击 → 数字输入；长按 → 归零。两个手势互斥，
          // 单击再也不可能直接归零（旧版读数点击就是归零，误触代价太大）。
          GestureGroup(GestureMode.Exclusive,
            LongPressGesture({ repeat: false, duration: 600 })
              .onAction(() => {
                this.zeroWithFeedback();
              }),
            TapGesture({ count: 1 })
              .onAction(() => {
                this.openInputSheet();
              })
          )
        )
      if (this.valueText.length === 0) {
        Text(this.spec.unit)
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
      }
    }
    .alignItems(VerticalAlign.Center)
  }

  /** 「归零」：与读数同一基线；18vp 高，两侧各 4vp 内边距把热区做到 ≥28×18。 */
  @Builder
  zeroLabel() {
    Text('归零')
      .fontFamily(FONT_FAMILY)
      .fontSize(TYPE.microSize)
      .fontColor(DARK.textTertiary)
      .height(18)
      .padding({ left: 4, right: 4 })
      .responseRegion({ x: 0, y: -13, width: 44, height: 44 })
      .onClick(() => {
        this.zeroWithFeedback();
      })
  }

  @Builder
  ruler() {
    // v0.54.0：容器 30 → 34vp。原来抓握点（13vp 圆 + 24vp 竖线）与刻度同高，
    // 圆点下沿正好压在容器底边，实机截图看起来像「下半截被切」。现在刻度行在 34vp
    // 里垂直居中，圆点中心也落在同一条中线上，上下各留 ≥5vp 余量。
    Stack({ alignContent: Alignment.Start }) {
      Row() {
        // v0.59.19：只画抽稀后的 `visibleTicks`。全量 `ticks` 在长量程下会把 Row 撑到
        // 361vp 并向右溢出（见 rebuildVisibleTicks 注释）。key 仍按 index 唯一。
        ForEach(this.visibleTicks, (tick: TickMark) => {
          Column()
            .width(tick.zero ? 1.5 : 1)
            .height(tick.zero ? 7 : (tick.major ? 7 : 2))
            .backgroundColor(tick.zero ? DARK.textSecondary : (tick.major ? DARK.lineStrong : DARK.lineSubtle))
        }, (tick: TickMark) => `${tick.index}-${tick.major ? 1 : 0}${tick.zero ? 1 : 0}`)
      }
      .width('100%')
      .height(8)
      .justifyContent(FlexAlign.SpaceBetween)
      .alignItems(VerticalAlign.Center)

      // 当前值：琥珀竖线 + 抓握点。竖线 24vp 从圆点上方 8vp 起、下方露 3vp。
      Stack({ alignContent: Alignment.Top }) {
        Column()
          .width(1.5)
          .height(24)
          .backgroundColor(DARK.accent)
          .margin({ top: 2.5 })
        Column()
          .width(13)
          .height(13)
          .borderRadius(8)
          .backgroundColor(DARK.bgRaised)
          .border({ width: 1.5, color: DARK.accentInk })
          .margin({ top: 10.5 })
      }
      .width(15)
      .height(34)
      // v0.54.0 回归修复：offset 以左边缘为原点，Stack 不能用 Center 对齐；
      // 末端夹到轨道内，否则圆钮画在命中区之外，用户按不到（曝光 1.20 拖不回去）。
      .offset({ x: this.trackW > 0 ? Math.min(this.trackW - 15, Math.max(0, this.ratio() * this.trackW - 8)) : 0 })
    }
    .width('100%')
    .height(34)
    // v0.59.19：兜底裁剪。抽稀后正常不会再溢出，但别把「不溢出」只押在抽稀公式上；
    // 旋钮与琥珀竖线都在这层 Stack 内，offset 已夹在 [0, trackW-15]，不会被裁到。
    .clip(true)
    .onAreaChange((_old: Area, now: Area) => {
      const width = Number(now.width);
      if (Number.isFinite(width) && width > 0) this.trackW = width;
    })
    .gesture(
      GestureGroup(GestureMode.Parallel,
        PanGesture({ fingers: 1, direction: PanDirection.Horizontal, distance: 1 })
          .onActionStart(() => {
            this.dragFrom = this.value;
          })
          .onActionUpdate((event: GestureEvent) => {
            if (this.trackW <= 0) return;
            const span = this.spec.max - this.spec.min;
            this.emitDraft(snapUi(this.spec, this.dragFrom + (event.offsetX / this.trackW) * span));
          })
          .onActionEnd(() => {
            this.onCommit();
          })
          .onActionCancel(() => {
            this.onCommit();
          }),
        GestureGroup(GestureMode.Exclusive,
          TapGesture({ count: 2 })
            .onAction(() => {
              this.emitDraft(this.neutralUi);
              this.onCommit();
            }),
          TapGesture({ count: 1 })
            .onAction((event: GestureEvent) => {
              if (this.trackW <= 0 || event.fingerList.length === 0) return;
              const span = this.spec.max - this.spec.min;
              const x = event.fingerList[0].localX;
              this.emitDraft(snapUi(this.spec, this.spec.min + (x / this.trackW) * span));
              this.onCommit();
            })
        )
      )
    )
  }

  /**
   * 「!」：行模式 18vp 圆 + 24×24 热区（v0.44.3 统一规格），标签行仍是 15vp（行高只有 16/20vp）。
   * ★ 为什么不直接做成 28vp 的盒子：标签行只有 16/20vp 高，撑大盒子会把滑杆往下推。
   */
  @Builder
  helpBadge(big: boolean) {
    Column() {
      Text('!')
        .fontFamily(FONT_FAMILY)
        // 审核第 1 条：有语义的图标 ≥12vp（原 10vp）。圆不放大——标签行只有 16/20vp 高。
        .fontSize(12)
        .fontColor(DARK.textTertiary)
    }
    .width(big ? 18 : 15)
    .height(big ? 18 : 15)
    .borderRadius(big ? 9 : 8)
    .backgroundColor(DARK.wash)
    .justifyContent(FlexAlign.Center)
    .responseRegion(big ? { x: -3, y: -3, width: 24, height: 24 } : { x: -7, y: -7, width: 29, height: 29 })
    .accessibilityText('参数说明')
    .onClick(() => {
      this.onHelp();
    })
  }

  build() {
    if (this.rowMode) {
      // v0.44.4：一行装完——− | 刻度尺 | + | 读数 | 归零。
      // 参数名与「!」不在这里：页面标题行（paramTitle）在滑杆行上方单独一行。
      Row({ space: SPACE.s }) {
        this.stepZone(-1)
        Column() {
          this.ruler()
        }
        .layoutWeight(1)
        this.stepZone(1)
        this.readout()
        this.zeroLabel()
      }
      .width('100%')
      .height(ROW_H)
      .alignItems(VerticalAlign.Center)
      .bindSheet(this.inputSheetOpen, this.inputSheet(), {
        height: SheetSize.FIT_CONTENT,
        showClose: false,
        backgroundColor: DARK.bgSurface
      })
    } else {
      Column() {
        Row() {
          // 「!」紧跟参数名（用户：名字的右边），不是贴到行尾的读数旁边。
          Row({ space: 5 }) {
            Text(this.labelOverride.length > 0 ? this.labelOverride : this.spec.label)
              .fontFamily(FONT_FAMILY)
              .fontSize(TYPE.captionSize)
              .fontColor(DARK.textSecondary)
            if (this.showHelp) {
              this.helpBadge(false)
            }
          }
          .layoutWeight(1)
          .alignItems(VerticalAlign.Center)
          // 曝光是倍率不是 EV：给一行灰字说明 1.00 是“相对中性”（设计文档 §4）。
          if (this.spec.key === 'print_exposure') {
            Text('相对中性')
              .fontSize(TYPE.microSize)
              .fontColor(DARK.textTertiary)
              .margin({ right: SPACE.s })
          }
          Text(this.zeroNudge ? '已归零'
            : (this.valueText.length > 0 ? this.valueText : formatUi(this.spec, this.value)))
            .fontFamily(FONT_FAMILY)
            .fontFeature(FONT_TABULAR)
            .fontSize(TYPE.readoutSize)
            .fontColor(this.zeroNudge || this.isDirty() ? DARK.accentInk : DARK.textSecondary)
            // v0.59.18：与行模式读数同一套「文字下划线装饰线」外观（同一个视觉出口）。
            .height(18)
            .decoration({ type: TextDecorationType.Underline, color: DARK.lineStrong })
            .padding({ left: SPACE.xs, right: SPACE.xs })
            // v0.59.18：与行模式同一套兜底——极端情况自动缩字，不裁字符。
            .maxLines(1)
            .minFontSize(9)
            .maxFontSize(TYPE.captionSize)
            // v0.48.3 / FR-141：非行模式的读数同样可点（弹输入）与长按（归零），
            // 热区外扩到 44×44，与行模式一致。
            .responseRegion({ x: -8, y: -12, width: 60, height: 44 })
            .gesture(
              GestureGroup(GestureMode.Exclusive,
                LongPressGesture({ repeat: false, duration: 600 })
                  .onAction(() => {
                    this.zeroWithFeedback();
                  }),
                TapGesture({ count: 1 })
                  .onAction(() => {
                    this.openInputSheet();
                  })
              )
            )
          Text(this.spec.unit)
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.microSize)
            .fontColor(DARK.textTertiary)
        }
        .width('100%')
        .height(this.compact ? 16 : 20)
        .alignItems(VerticalAlign.Bottom)

        Row() {
          this.stepZone(-1)
          Column() {
            this.ruler()
          }
          .layoutWeight(1)
          this.stepZone(1)
        }
        .width('100%')
        .height(44)
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')
      .margin({ bottom: this.compact ? 0 : 10 })
      .bindSheet(this.inputSheetOpen, this.inputSheet(), {
        height: SheetSize.FIT_CONTENT,
        showClose: false,
        backgroundColor: DARK.bgSurface
      })
    }
  }
}
