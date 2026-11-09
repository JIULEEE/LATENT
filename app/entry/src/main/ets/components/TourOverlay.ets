/**
 * 做什么：交互式新手教程的**浮层本体** + 生命周期封装（TourHost）。
 *         半透明遮罩（四块拼出挖孔）+ 高亮目标描边 + 气泡卡片（标题 / 说明 / n/N / 跳过 / 下一步）。
 * 依赖谁：services/tour（步骤脚本、步骤机、seen 持久化）、model/tourGeometry（矩形与落点算术）、
 *         theme/tokens、components/motion（pageCurve）、@kit.ArkUI（ComponentContent / UIContext）。
 * 被谁用：pages/MainPage.ets（`new TourHost(this.getUIContext())`，第一次进编辑器时 show）。
 *
 * ★ 为什么挂在 OverlayManager（窗口级 ComponentContent）而不是 MainPage 的 Stack：
 *   编辑器 `pages/S2Editor` 是**独立路由压栈页**（MainPage 被盖在下面），
 *   教程必须在 S2Editor 上看得到，而 AGENTS §0 又规定本代理不许改 S2Editor.ets。
 *   `OverlayManager.addComponentContent` 把节点加到当前 UIContext 的浮层树（默认最高层），
 *   不依赖任何一页的 build()。副作用：`pages/MainPage` 必须先等 250ms 页面转场落定再挂
 *   （见 MainPage.scheduleEditorTour 的 400ms 延迟），否则教程会盖在转场动画上。
 *
 * ★ 为什么挖孔是四块遮罩而不是 clipPath / blendMode：
 *   clipPath 与 BlendMode 在部分机型/低版本上对「挖孔 + 背后的实时内容」表现不一致
 *   （AGENTS §4 的「蒙层吃触摸」事故也是同一类兼容性坑）。四块纯色矩形只用到
 *   position / width / height / backgroundColor，没有一条是版本相关能力。
 *
 * ★ 挖孔区域**不盖任何节点** ⇒ 高亮到的真实控件（胶囊 / 导出圆钮）仍然可点：
 *   用户要「指导操作」，能直接照着点比只能看更符合预期。
 */
import { ComponentContent, UIContext } from '@kit.ArkUI';
import { DARK, FONT_FAMILY, RADIUS, SPACE, TYPE } from '../theme/tokens';
import { pageCurve } from './motion';
import {
  bubbleRect,
  capsuleRect,
  exportRect,
  maskRects,
  TourRect,
  TourScreen
} from '../model/tourGeometry';
import { TOUR_STEPS, TourSession, TourStep } from '../services/tour';

/** 遮罩色：比 DARK.overlay（0.72）浅一点，保证透过遮罩仍能看清被高亮的控件。 */
const TOUR_MASK_COLOR = 'rgba(0,0,0,0.62)';
/** 淡入时长（AGENTS §1.4：全屏层 ≥200ms、纯淡入，不位移）。 */
const TOUR_FADE_MS = 220;
/** 高亮洞的描边色（琥珀，和教程按钮同色）。 */
const HOLE_LINE = DARK.accent;
/** 气泡底色：比 DARK.bgSurface 亮一档，遮罩上才不会糊成一片。 */
const BUBBLE_BG = DARK.bgRaised;

/** 传给 ComponentContent 的参数容器（ArkTS 的 builder 只吃一个对象）。 */
export class TourOverlayParams {
  screen: TourScreen = new TourScreen(360, 780, 0, 0);
  startIndex: number = 0;
  onStepChange: (index: number) => void = () => {
  };
  /** completed = true 表示走到「完成」，false 表示「跳过」。两者都写 seen。 */
  onFinish: (completed: boolean) => void = () => {
  };
}

@Builder
export function tourOverlayBuilder(params: TourOverlayParams) {
  TourOverlay({
    screen: params.screen,
    startIndex: params.startIndex,
    onStepChange: params.onStepChange,
    onFinish: params.onFinish
  });
}

@Component
export struct TourOverlay {
  screen: TourScreen = new TourScreen(360, 780, 0, 0);
  startIndex: number = 0;
  onStepChange: (index: number) => void = () => {
  };
  onFinish: (completed: boolean) => void = () => {
  };

  /** 当前步下标（@State 是重绘触发器；真值同步在 session.index，见 sync()）。 */
  @State private idx: number = 0;
  /** 淡入进度 0 → 1（220ms），避免教程「啪」地砸在转场上。 */
  @State private veil: number = 0;
  /** 气泡实测高度：先给兜底值，onAreaChange 量到后重排一次 y。 */
  @State private bubbleH: number = 190;
  private session: TourSession = new TourSession(TOUR_STEPS);
  private alive: boolean = true;

  aboutToAppear(): void {
    this.session = new TourSession(TOUR_STEPS, this.startIndex);
    this.idx = this.session.index;
    setTimeout(() => {
      if (!this.alive) return;
      animateTo({ duration: TOUR_FADE_MS, curve: pageCurve() }, () => {
        this.veil = 1;
      });
    }, 16);
  }

  aboutToDisappear(): void {
    this.alive = false;
  }

  private stepNow(): TourStep {
    return TOUR_STEPS[this.idx];
  }

  /** 当前步要高亮的洞；`null` = 这一步只出气泡（跨页取不到实测 bounds）。 */
  private holeNow(): TourRect | null {
    const step = this.stepNow();
    if (step.target === 'capsule') return capsuleRect(this.screen);
    if (step.target === 'export') return exportRect(this.screen);
    return null;
  }

  private maskList(): TourRect[] {
    return maskRects(this.screen, this.holeNow());
  }

  private bubble(): TourRect {
    return bubbleRect(this.screen, this.holeNow(), this.bubbleH);
  }

  private label(): string {
    return `${this.idx + 1}/${TOUR_STEPS.length}`;
  }

  private isLast(): boolean {
    return this.idx >= TOUR_STEPS.length - 1;
  }

  /** 换一步：同步 session、跑可选的 beforeShow、通知外部（MainPage 只用它记日志）。 */
  private goTo(index: number): void {
    this.session = new TourSession(TOUR_STEPS, index);
    this.session.index = index;
    this.idx = this.session.index;
    this.onStepChange(this.idx);
    const hook = TOUR_STEPS[this.idx].beforeShow;
    if (hook !== null) {
      hook();
    }
  }

  private nextStep(): void {
    if (this.isLast()) {
      this.onFinish(true);
      return;
    }
    this.goTo(this.idx + 1);
  }

  private prevStep(): void {
    if (this.idx <= 0) return;
    this.goTo(this.idx - 1);
  }

  @Builder
  maskBlock(r: TourRect) {
    Column()
      .width(r.width)
      .height(r.height)
      .position({ x: r.x, y: r.y })
      .backgroundColor(TOUR_MASK_COLOR)
      // AGENTS §4：蒙层不得吃触摸。四块遮罩只负责画，命中直接穿透到下面的真实控件。
      .hitTestBehavior(HitTestMode.None)
  }

  /** 高亮洞的描边：只画框、不吃触摸（洞口要留给真实控件）。 */
  @Builder
  holeRing(r: TourRect) {
    Column()
      .width(r.width)
      .height(r.height)
      .position({ x: r.x, y: r.y })
      .borderRadius(RADIUS.card + 4)
      .border({ width: 1.5, color: HOLE_LINE })
      .hitTestBehavior(HitTestMode.None)
  }

  build() {
    Stack() {
      // 1) 遮罩：四块拼出挖孔（无洞时一块整屏）
      ForEach(this.maskList(), (r: TourRect, i: number) => {
        this.maskBlock(r);
      }, (r: TourRect, i: number) => `${i}-${r.x}-${r.y}-${r.width}-${r.height}`)

      // 2) 高亮描边
      if (this.holeNow() !== null) {
        this.holeRing(this.holeNow() as TourRect)
      }

      // 3) 气泡卡片
      Column({ space: SPACE.m }) {
        Row() {
          Text(this.stepNow().title)
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.sectionSize)
            .fontColor(DARK.textPrimary)
            .layoutWeight(1)
            .maxLines(1)
          Text(this.label())
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.microSize)
            .fontColor(DARK.accent)
            .margin({ left: SPACE.s })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        // 说明 ≤2 行（用户要求）：超了走 maxLines + 省略号，不撑爆气泡。
        Text(this.stepNow().body)
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.captionSize)
          .lineHeight(TYPE.captionLine)
          .fontColor(DARK.textSecondary)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')

        Row() {
          Button('跳过')
            .type(ButtonType.Normal)
            .height(44)
            .constraintSize({ minWidth: 64 })
            .padding({ left: SPACE.m, right: SPACE.m })
            .borderRadius(RADIUS.pill)
            .backgroundColor('rgba(255,255,255,0.08)')
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.captionSize)
            .fontColor(DARK.textPrimary)
            .onClick(() => {
              this.onFinish(false);
            })

          Blank()

          // 非末步多给一个「上一步」：教程是 6 步，中途想回看不会被迫走完。
          if (this.idx > 0) {
            Button('上一步')
              .type(ButtonType.Normal)
              .height(44)
              .constraintSize({ minWidth: 64 })
              .padding({ left: SPACE.m, right: SPACE.m })
              .margin({ right: SPACE.s })
              .borderRadius(RADIUS.pill)
              .backgroundColor('rgba(255,255,255,0.08)')
              .fontFamily(FONT_FAMILY)
              .fontSize(TYPE.captionSize)
              .fontColor(DARK.textPrimary)
              .onClick(() => {
                this.prevStep();
              })
          }

          Button(this.isLast() ? '完成' : '下一步')
            .type(ButtonType.Normal)
            .height(44)
            .constraintSize({ minWidth: 76 })
            .padding({ left: SPACE.m, right: SPACE.m })
            .borderRadius(RADIUS.pill)
            .backgroundColor(DARK.accent)
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.captionSize)
            .fontColor(DARK.bgBase)
            .onClick(() => {
              this.nextStep();
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
      .width(this.bubble().width)
      .padding({ left: SPACE.l, right: SPACE.l, top: SPACE.m, bottom: SPACE.m })
      .backgroundColor(BUBBLE_BG)
      .borderRadius(RADIUS.card + 6)
      .border({ width: 1, color: DARK.lineStrong })
      .position({ x: this.bubble().x, y: this.bubble().y })
      // MA-4：气泡显式 Default —— 自身与子节点（按钮）响应，并阻塞同层兄弟（遮罩）；
      // 不能用 Block：ArkUI 的 Block 会连**子节点**一起阻塞，按钮直接点不动（模拟器实测）。
      .hitTestBehavior(HitTestMode.Default)
      .onAreaChange((_oldArea: Area, newArea: Area) => {
        const h = Number(newArea.height);
        if (!Number.isFinite(h) || h <= 0) return;
        if (Math.abs(h - this.bubbleH) > 1) {
          this.bubbleH = h;
        }
      })
    }
    // 浮层内嵌在 S2Editor 页面 Stack 中：根节点 Transparent 不阻塞兄弟节点，
    // 遮罩块全部 None，气泡单独 Block（MA-4）→ 洞口点击直达真实胶囊/导出钮，
    // 气泡区域里的按钮可点且不会穿透到编辑器控件。
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.Transparent)
    .opacity(this.veil)
  }
}

/**
 * 浮层的生命周期封装：MainPage 只跟这三个方法打交道。
 * 为什么不让 MainPage 自己持 ComponentContent：`.dispose()` 漏一次就是整页内存不释放，
 * 收敛到一个类里只有一处创建/一处销毁。
 */
export class TourHost {
  private ui: UIContext;
  private content: ComponentContent<TourOverlayParams> | null = null;

  constructor(ui: UIContext) {
    this.ui = ui;
  }

  isShowing(): boolean {
    return this.content !== null;
  }

  show(screen: TourScreen, startIndex: number,
    onStepChange: (index: number) => void,
    onFinish: (completed: boolean) => void): void {
    this.hide();
    const params = new TourOverlayParams();
    params.screen = screen;
    params.startIndex = startIndex;
    params.onStepChange = onStepChange;
    params.onFinish = onFinish;
    const content = new ComponentContent<TourOverlayParams>(this.ui, wrapBuilder(tourOverlayBuilder), params);
    this.content = content;
    try {
      this.ui.getOverlayManager().addComponentContent(content);
    } catch (error) {
      // 浮层挂不上就当作没有教程：绝不因此挡住编辑器（用户可继续手动操作）。
      this.content = null;
      content.dispose();
    }
  }

  hide(): void {
    const content = this.content;
    if (content === null) return;
    this.content = null;
    try {
      this.ui.getOverlayManager().removeComponentContent(content);
    } catch (error) {
      // 已经不在树上：忽略。
    }
    content.dispose();
  }
}
