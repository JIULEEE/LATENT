/**
 * 做什么：交互式新手教程的**浮层本体** + 生命周期封装（TourHost）。
 *         半透明遮罩（四块拼出挖孔）+ 高亮目标描边 + 气泡卡片（标题 / 说明 / n/N / 跳过 / 下一步）。
 * 依赖谁：services/tour（步骤脚本、步骤机、seen 持久化）、model/tourGeometry（矩形与落点算术）、
 *         theme/tokens、components/motion（pageCurve）、@kit.ArkUI（ComponentContent / UIContext）。
 * 被谁用：pages/S1Home.ets（首页步骤）、pages/S2Editor.ets（编辑器步骤）、
 *         pages/S7Market.ets（市场配置步骤）。每页只渲染属于自己的那几步。
 *
 * ★ 2026-11 跨页扩展：步骤带 page 归属，切页只换当前页那一段，不消耗、不丢进度。
 *   第 2 步的主按钮「用示例照片开始」直接把用户带进编辑器；编辑器第 1 步锚定照片区中心；
 *   市场最后一步锚定右上角「配置」。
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
  homeImportRect,
  maskRects,
  minSizeRect,
  padRect,
  TOUR_ANCHOR_PAD,
  TourRect,
  TourScreen
} from '../model/tourGeometry';
import {
  nextStepOfPage,
  prevStepOfPage,
  TOUR_STEPS,
  TourPage,
  TourSession,
  TourStep,
  tourFlow
} from '../services/tour';

/** 遮罩色：比 DARK.overlay（0.72）浅一点，保证透过遮罩仍能看清被高亮的控件。 */
// token-exempt: 全屏聚光遮罩
const TOUR_MASK_COLOR = 'rgba(0,0,0,0.62)';
/** 淡入时长（AGENTS §1.4：全屏层 ≥200ms、纯淡入，不位移）。 */
const TOUR_FADE_MS = 220;
/** 高亮洞的描边色（琥珀，和教程按钮同色）。 */
/** ★ 本组件是 V1 @Component，不会订阅皮肤变化：下次出现时读当前皮肤色，已显示的保持旧色。 */
function holeLineColor(): string {
  return DARK.accent;
}

/** 气泡底色：比 DARK.bgSurface 亮一档，遮罩上才不会糊成一片。 */
function bubbleBgColor(): string {
  return DARK.bgRaised;
}

/** 传给 ComponentContent 的参数容器（ArkTS 的 builder 只吃一个对象）。 */
export class TourOverlayParams {
  screen: TourScreen = new TourScreen(360, 780, 0, 0);
  startIndex: number = 0;
  page: TourPage = 'home';
  /** 首页右上「＋」的实测 / 推导矩形（第 1 步锚点）。 */
  importRect: TourRect | null = null;
  /** 首页空态「用示例照片试试」的实测矩形（第 2 步锚点；空态不存在时为 null）。 */
  sampleRect: TourRect | null = null;
  /** 编辑器照片区的实测矩形（长按看原图那一步的锚点）。 */
  photoRect: TourRect | null = null;
  /** 市场右上「配置」按钮的推导矩形（最后一步锚点）。 */
  configRect: TourRect | null = null;
  onStepChange: (index: number) => void = () => {
  };
  /** 该页步骤讲完、需要离开本页（切到下一页或完成）时调用。 */
  onLeavePage: () => void = () => {
  };
  /** 气泡主按钮（目前只有「用示例照片开始」）。 */
  onPrimaryAction: () => void = () => {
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
    page: params.page,
    importRect: params.importRect,
    sampleRect: params.sampleRect,
    photoRect: params.photoRect,
    configRect: params.configRect,
    onStepChange: params.onStepChange,
    onLeavePage: params.onLeavePage,
    onPrimaryAction: params.onPrimaryAction,
    onFinish: params.onFinish
  });
}

@Component
export struct TourOverlay {
  screen: TourScreen = new TourScreen(360, 780, 0, 0);
  startIndex: number = 0;
  page: TourPage = 'home';
  importRect: TourRect | null = null;
  sampleRect: TourRect | null = null;
  photoRect: TourRect | null = null;
  configRect: TourRect | null = null;
  onStepChange: (index: number) => void = () => {
  };
  onLeavePage: () => void = () => {
  };
  onPrimaryAction: () => void = () => {
  };
  onFinish: (completed: boolean) => void = () => {
  };

  /** 当前步下标（@State 是重绘触发器；真值同步在 session.index，见 sync()）。 */
  @State private idx: number = 0;
  /** 淡入进度 0 → 1（220ms），避免教程「啪」地砸在转场上。 */
  @State private veil: number = 0;
  /** 气泡实测高度：先给兜底值，onAreaChange 量到后重排一次 y。 */
  @State private bubbleH: number = 190;
  /** 当前步锚点的**实测**矩形（getRectangleById，px→vp）；取不到时保持 null。 */
  @State private measured: TourRect | null = null;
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
    this.measureSoon();
  }

  aboutToDisappear(): void {
    console.info(`[TOUR] overlay disappear page=${this.page} idx=${this.idx}`);
    this.alive = false;
  }

  private stepNow(): TourStep {
    return TOUR_STEPS[this.idx];
  }

  /** 当前步的锚点组件 id；没有可实测的锚点时返回空串。 */
  private anchorId(): string {
    const target = this.stepNow().target;
    if (target === 'editor_photo') return 'tour_photo';
    if (target === 'editor_capsule') return 'tour_capsule';
    if (target === 'editor_export') return 'tour_export';
    if (target === 'editor_material') return 'tour_material';
    if (target === 'editor_params') return 'tour_params';
    return '';
  }

  /** 读锚点真实 bounds。getRectangleById 的单位是 px，统一换成 vp。 */
  private measureAnchor(): void {
    const id = this.anchorId();
    if (id.length === 0) {
      if (this.measured !== null) this.measured = null;
      return;
    }
    let next: TourRect | null = null;
    try {
      const info = this.getUIContext().getComponentUtils().getRectangleById(id);
      const x = px2vp(info.windowOffset.x);
      const y = px2vp(info.windowOffset.y);
      const w = px2vp(info.size.width);
      const h = px2vp(info.size.height);
      if (Number.isFinite(x) && Number.isFinite(y) && Number.isFinite(w) && Number.isFinite(h) &&
        w > 0 && h > 0) {
        next = new TourRect(x, y, w, h);
      }
    } catch (e) {
      next = null;
    }
    this.measured = next;
    if (next === null) {
      console.info(`[TOUR] anchor ${id} none`);
    } else {
      console.info(`[TOUR] anchor ${id} ${next.x.toFixed(1)},${next.y.toFixed(1)},` +
        `${next.width.toFixed(1)},${next.height.toFixed(1)}`);
    }
  }

  /**
   * 锚点往往在转场/图片解码后才定尺寸：48ms 先量一次，再在 260/700/1200ms 复量。
   * 复量只对同一步生效，避免旧步骤的定时器覆盖新步骤的框。
   */
  private measureSoon(): void {
    const id = this.anchorId();
    for (const delay of [48, 260, 700, 1200]) {
      setTimeout(() => {
        if (!this.alive || this.anchorId() !== id) return;
        this.measureAnchor();
      }, delay);
    }
  }

  /** 当前步要高亮的洞；`null` = 这一步只出气泡（无锚点 → 气泡居中偏上）。 */
  private holeNow(): TourRect | null {
    const step = this.stepNow();
    if (step.target === 'home_import') {
      const r = this.importRect !== null ? this.importRect : homeImportRect(this.screen);
      return padRect(r, TOUR_ANCHOR_PAD);
    }
    if (step.target === 'home_sample') {
      return this.sampleRect !== null ? padRect(this.sampleRect, TOUR_ANCHOR_PAD) : null;
    }
    if (step.target === 'editor_photo') {
      // 照片在图片解码后才按比例定高；onAreaChange 的实时矩形优先于可能过早的实测值。
      const r = this.photoRect !== null ? this.photoRect : this.measured;
      return r !== null ? padRect(r, TOUR_ANCHOR_PAD) : null;
    }
    if (step.target === 'editor_capsule') {
      return this.measured !== null ? padRect(this.measured, TOUR_ANCHOR_PAD) : null;
    }
    if (step.target === 'editor_export') {
      // 视觉 38vp、热区 44vp：先补到 44 再留 4vp 内边距。
      return this.measured !== null ? padRect(minSizeRect(this.measured, 44), TOUR_ANCHOR_PAD) : null;
    }
    if (step.target === 'editor_material' || step.target === 'editor_params') {
      // v0.54.0 / #67：材料子切换行 / 参数区都是实测锚点（getRectangleById），取不到就只出气泡。
      return this.measured !== null ? padRect(this.measured, TOUR_ANCHOR_PAD) : null;
    }
    if (step.target === 'market_config') {
      return this.configRect !== null ? padRect(minSizeRect(this.configRect, 44), TOUR_ANCHOR_PAD) : null;
    }
    return null;
  }

  private maskList(): TourRect[] {
    return maskRects(this.screen, this.holeNow());
  }

  /** 描边用 ForEach 包一层：换步时 key 变化才会真正重画，否则 ArkUI 会复用旧框。 */
  private ringList(): TourRect[] {
    const h = this.holeNow();
    return h !== null ? [h] : [];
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

  /** 换一步：同步 session 与本页进度、跑可选的 beforeShow、通知外部。 */
  private goTo(index: number): void {
    this.session = new TourSession(TOUR_STEPS, index);
    this.session.index = index;
    this.idx = this.session.index;
    this.measured = null;
    tourFlow.setIndex(this.page, this.idx);
    this.onStepChange(this.idx);
    const hook = TOUR_STEPS[this.idx].beforeShow;
    if (hook !== null) {
      hook();
    }
    // 锚点组件通常已经布局完成，先同步量一次，避免换步时高亮框先消失 48ms。
    this.measureAnchor();
    this.measureSoon();
  }

  private nextStep(): void {
    // 先找**同页**下一步；同页讲完就标记本页完成，切到全局下一步（可能属于下一页）。
    const samePage = nextStepOfPage(this.page, this.idx);
    console.info(`[TOUR] next page=${this.page} idx=${this.idx} same=${samePage}`);
    if (samePage >= 0) {
      this.goTo(samePage);
      return;
    }
    tourFlow.markDone(this.page);
    const nextGlobal = this.idx + 1;
    if (nextGlobal >= TOUR_STEPS.length) {
      this.onFinish(true);
      return;
    }
    tourFlow.current = nextGlobal;
    this.onStepChange(nextGlobal);
    this.onLeavePage();
  }

  private prevStep(): void {
    const samePage = prevStepOfPage(this.page, this.idx);
    if (samePage < 0) return;
    this.goTo(samePage);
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
      .border({ width: 1.5, color: holeLineColor() })
      .hitTestBehavior(HitTestMode.None)
  }

  build() {
    Stack() {
      // 1) 遮罩：四块拼出挖孔（无洞时一块整屏）
      ForEach(this.maskList(), (r: TourRect, i: number) => {
        this.maskBlock(r);
      }, (r: TourRect, i: number) => `${i}-${r.x}-${r.y}-${r.width}-${r.height}`)

      // 2) 高亮描边（key 带矩形，换步必重建，避免沿用上一步的框）
      ForEach(this.ringList(), (r: TourRect) => {
        this.holeRing(r);
      }, (r: TourRect) => `${r.x}-${r.y}-${r.width}-${r.height}`)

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
            .fontColor(DARK.accentInk)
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

        // 第 2 步的主按钮：用内置样张直接进编辑器，教程随即接上编辑器步骤。
        if (this.stepNow().action === 'sample') {
          Button('用示例照片开始')
            .type(ButtonType.Normal)
            .width('100%')
            .height(44)
            .borderRadius(RADIUS.pill)
            .backgroundColor(DARK.accent)
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.captionSize)
            .fontColor(DARK.onAccent)
            .onClick(() => {
              this.onPrimaryAction();
            })
        }

        Row() {
          Button('跳过')
            .type(ButtonType.Normal)
            .height(44)
            .constraintSize({ minWidth: 64 })
            .padding({ left: SPACE.m, right: SPACE.m })
            .borderRadius(RADIUS.pill)
            .backgroundColor(DARK.wash)
            // ★ `border()` 不带 radius 会把 borderRadius 重置成 0（方角）——v0.59.4 修。
            .border({ width: 1, color: DARK.lineSubtle, radius: RADIUS.pill })
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.captionSize)
            .fontColor(DARK.textPrimary)
            .onClick(() => {
              this.onFinish(false);
            })

          Blank()

          // 同页还有上一步才显示：跨页回退会把用户拽回上一页，体验上不成立。
          if (prevStepOfPage(this.page, this.idx) >= 0) {
            Button('上一步')
              .type(ButtonType.Normal)
              .height(44)
              .constraintSize({ minWidth: 64 })
              .padding({ left: SPACE.m, right: SPACE.m })
              .margin({ right: SPACE.s })
              .borderRadius(RADIUS.pill)
              .backgroundColor(DARK.wash)
              // ★ 同上：border 不带 radius 会重置成方角。
              .border({ width: 1, color: DARK.lineSubtle, radius: RADIUS.pill })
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
            .fontColor(DARK.onAccent)
            .onClick(() => {
              this.nextStep();
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
      .width(this.bubble().width)
      .padding({ left: SPACE.l, right: SPACE.l, top: SPACE.m, bottom: SPACE.m })
      .backgroundColor(bubbleBgColor())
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
    // 浮层内嵌在首页根 Stack 中：根节点 Transparent 不阻塞兄弟节点，
    // 遮罩块全部 None，气泡单独 Default（MA-4）→ 洞口点击直达真实「＋」/示例卡，
    // 气泡区域里的按钮可点且不会穿透到首页控件。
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
