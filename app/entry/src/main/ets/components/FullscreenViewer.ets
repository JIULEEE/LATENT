/**
 * 做什么：S2 编辑器全屏查看手势引擎与图像舞台（缩放 / 双击 / 拖动 / 回弹 / 倍率钮 / 提示条）。
 * 依赖谁：components/motion（pageCurve）、theme/tokens。
 * 被谁用：pages/S2Editor.ets（fullscreenLayer）。
 */
import { image } from '@kit.ImageKit';
import { display } from '@kit.ArkUI';
import { pageCurve } from './motion';
import { DARK, FONT_TABULAR, MOTION, RADIUS, SPACE, TYPE } from '../theme/tokens';

/** 全屏缩放：范围 1–5×，双击在 1× 与 2.5× 之间切换（设计文档 §9：180ms EaseOut，不用 spring）。 */
const FS_MIN_SCALE = 1.0;
const FS_MAX_SCALE = 5.0;
const FS_DOUBLE_SCALE = 2.5;
/** 大于这个值就算「已放大」：浮点误差不该让单击退出漏判或误判。 */
const FS_ZOOMED = 1.05;
/** 拖动越界橡皮筋上限（vp）与松手回弹时长（设计文档 §9：200ms EaseOut）。 */
const FS_OVERSHOOT = 24;
const FS_SETTLE_MS = 200;
const FS_DOUBLE_MS = 180;
/** 右下角无障碍倍率钮（32vp 圆）。 */
const FS_BUTTON = 32;
/** 手势结束后这段时间内的 click 一律忽略（多指手势后系统可能补发一次 click）。 */
const FS_GESTURE_QUIET_MS = 350;

/**
 * 全屏层手势与视口状态（由 S2Editor 的返回键、onPageHide、新帧同步共同读写）。
 */
@ObservedV2
export class FullscreenState {
  @Trace hintVisible: boolean = true;
  @Trace zoom: number = FS_MIN_SCALE;
  @Trace offsetX: number = 0;
  @Trace offsetY: number = 0;
  /** 全屏层的实际尺寸（vp），由 onAreaChange 写入；边界按它算。 */
  @Trace stageW: number = 0;
  @Trace stageH: number = 0;

  /** 手势起始快照：捏合/拖动都按「起点 + 增量」算，避免累积误差。 */
  private baseScale: number = FS_MIN_SCALE;
  private baseOffsetX: number = 0;
  private baseOffsetY: number = 0;
  /** 原图像素尺寸（px）：Contain 下先算实际显示尺寸，再乘 scale 才是可拖动范围。 */
  private imgW: number = 0;
  private imgH: number = 0;
  /** 捏合进行中 / 刚结束：onClick 判它，避免缩放后补发的 click 把全屏关掉。 */
  private gestureActive: boolean = false;
  private gestureTimer: number = -1;
  /** 单指拖动是否生效（只有 zoom > 1 才接管，1× 时留给单击退出）。 */
  private panActive: boolean = false;
  private hintTimer: number = -1;

  prepareEnter(pixmap: image.PixelMap | null): void {
    this.ensureStageSize();
    this.readImageSize(pixmap);
    this.resetZoom(false);
    this.hintVisible = true;
    if (this.hintTimer >= 0) clearTimeout(this.hintTimer);
    this.hintTimer = setTimeout(() => {
      this.hintTimer = -1;
      animateTo({ duration: MOTION.settle, curve: Curve.EaseOut }, () => {
        this.hintVisible = false;
      });
    }, 3000);
  }

  prepareExit(): void {
    this.clearTimers();
    this.gestureActive = false;
    this.panActive = false;
    this.resetZoom(false);
    this.hintVisible = true;
  }

  clearTimers(): void {
    if (this.hintTimer >= 0) {
      clearTimeout(this.hintTimer);
      this.hintTimer = -1;
    }
    if (this.gestureTimer >= 0) {
      clearTimeout(this.gestureTimer);
      this.gestureTimer = -1;
    }
  }

  syncFrame(pixmap: image.PixelMap | null): void {
    const oldW = this.imgW;
    const oldH = this.imgH;
    this.readImageSize(pixmap);
    if (this.imgW !== oldW || this.imgH !== oldH) this.resetZoom(false);
  }

  isZoomed(): boolean {
    return this.zoom > FS_ZOOMED || Math.abs(this.offsetX) > 0.5 || Math.abs(this.offsetY) > 0.5;
  }

  /** 复位到 1× 居中；animated 时用 180ms EaseOut 过渡（不用 spring）。 */
  resetZoom(animated: boolean): void {
    if (!animated) {
      this.zoom = FS_MIN_SCALE;
      this.offsetX = 0;
      this.offsetY = 0;
      return;
    }
    animateTo({ duration: FS_DOUBLE_MS, curve: Curve.EaseOut }, () => {
      this.zoom = FS_MIN_SCALE;
      this.offsetX = 0;
      this.offsetY = 0;
    });
  }

  /** 右下角倍率钮：1× ↔ 2.5×（拖不动屏幕的用户也能放大）。 */
  toggleZoom(): void {
    if (this.isZoomed()) {
      this.resetZoom(true);
      return;
    }
    animateTo({ duration: FS_DOUBLE_MS, curve: Curve.EaseOut }, () => {
      this.zoom = FS_DOUBLE_SCALE;
      this.offsetX = 0;
      this.offsetY = 0;
    });
  }

  /** 标记「刚有手势结束」：这段时间内的 click 不当成单击退出。 */
  suppressTap(): void {
    this.gestureActive = true;
    if (this.gestureTimer >= 0) clearTimeout(this.gestureTimer);
    this.gestureTimer = setTimeout(() => {
      this.gestureTimer = -1;
      this.gestureActive = false;
    }, FS_GESTURE_QUIET_MS);
  }

  /** 全屏单击：只在 1× 且没有手势刚结束时退出（放大后单击是误触）。 */
  onFullscreenTap(onExit: () => void): void {
    if (this.gestureActive || this.panActive) return;
    if (this.isZoomed()) return;
    onExit();
  }

  onDoubleTap(event: GestureEvent): void {
    if (event.fingerList.length === 0) return;
    const localX = event.fingerList[0].localX;
    const localY = event.fingerList[0].localY;
    if (this.isZoomed()) {
      this.resetZoom(true);
      return;
    }
    // 以点击位置为锚点：锚点相对画面中心的位移，按倍率反向补偿。
    this.ensureStageSize();
    const anchorX = localX - this.stageW / 2;
    const anchorY = localY - this.stageH / 2;
    const k = FS_DOUBLE_SCALE / this.zoom;
    const nextX = this.offsetX + (anchorX - this.offsetX) * (1 - k);
    const nextY = this.offsetY + (anchorY - this.offsetY) * (1 - k);
    const maxX = this.maxOffsetX(FS_DOUBLE_SCALE);
    const maxY = this.maxOffsetY(FS_DOUBLE_SCALE);
    animateTo({ duration: FS_DOUBLE_MS, curve: Curve.EaseOut }, () => {
      this.zoom = FS_DOUBLE_SCALE;
      this.offsetX = Math.min(maxX, Math.max(-maxX, nextX));
      this.offsetY = Math.min(maxY, Math.max(-maxY, nextY));
    });
  }

  onPinchStart(): void {
    this.suppressTap();
    this.baseScale = this.zoom;
    this.baseOffsetX = this.offsetX;
    this.baseOffsetY = this.offsetY;
  }

  onPinchUpdate(event: GestureEvent): void {
    const next = Math.min(FS_MAX_SCALE, Math.max(FS_MIN_SCALE, this.baseScale * event.scale));
    const k = next / this.baseScale;
    this.ensureStageSize();
    const anchorX = event.pinchCenterX - this.stageW / 2;
    const anchorY = event.pinchCenterY - this.stageH / 2;
    this.zoom = next;
    this.offsetX = this.clampOffsetX(this.baseOffsetX + (anchorX - this.baseOffsetX) * (1 - k), FS_OVERSHOOT);
    this.offsetY = this.clampOffsetY(this.baseOffsetY + (anchorY - this.baseOffsetY) * (1 - k), FS_OVERSHOOT);
  }

  onPinchEnd(): void {
    this.settleOffsets();
    this.suppressTap();
  }

  onPanStart(): void {
    this.panActive = this.isZoomed();
    this.baseOffsetX = this.offsetX;
    this.baseOffsetY = this.offsetY;
  }

  onPanUpdate(event: GestureEvent): void {
    if (!this.panActive) return;
    this.offsetX = this.clampOffsetX(this.baseOffsetX + event.offsetX, FS_OVERSHOOT);
    this.offsetY = this.clampOffsetY(this.baseOffsetY + event.offsetY, FS_OVERSHOOT);
  }

  onPanEnd(): void {
    if (!this.panActive) return;
    this.panActive = false;
    this.settleOffsets();
  }

  /** 回弹到合法边界内（200ms EaseOut；已经在内就不动，避免无意义动画）。 */
  private settleOffsets(): void {
    const targetX = this.clampOffsetX(this.offsetX, 0);
    const targetY = this.clampOffsetY(this.offsetY, 0);
    if (targetX === this.offsetX && targetY === this.offsetY) return;
    animateTo({ duration: FS_SETTLE_MS, curve: Curve.EaseOut }, () => {
      this.offsetX = targetX;
      this.offsetY = targetY;
    });
  }

  /** 图片在 Contain 下的实际显示尺寸（未缩放）；取不到像素尺寸时退回整屏。 */
  private containScale(): number {
    if (this.imgW <= 0 || this.imgH <= 0 || this.stageW <= 0 || this.stageH <= 0) return 0;
    return Math.min(this.stageW / this.imgW, this.stageH / this.imgH);
  }

  private fitWidth(): number {
    const k = this.containScale();
    return k > 0 ? this.imgW * k : this.stageW;
  }

  private fitHeight(): number {
    const k = this.containScale();
    return k > 0 ? this.imgH * k : this.stageH;
  }

  private maxOffsetX(scale: number): number {
    if (this.stageW <= 0) return 0;
    return Math.max(0, (this.fitWidth() * scale - this.stageW) / 2);
  }

  private maxOffsetY(scale: number): number {
    if (this.stageH <= 0) return 0;
    return Math.max(0, (this.fitHeight() * scale - this.stageH) / 2);
  }

  private clampOffsetX(value: number, slack: number): number {
    const max = this.maxOffsetX(this.zoom) + slack;
    return Math.min(max, Math.max(-max, value));
  }

  private clampOffsetY(value: number, slack: number): number {
    const max = this.maxOffsetY(this.zoom) + slack;
    return Math.min(max, Math.max(-max, value));
  }

  /** onAreaChange 还没跑过时按屏幕尺寸估一个（vp），保证第一次手势的边界不是 0。 */
  private ensureStageSize(): void {
    if (this.stageW > 0 && this.stageH > 0) return;
    try {
      const screen = display.getDefaultDisplaySync();
      this.stageW = px2vp(screen.width);
      this.stageH = px2vp(screen.height);
    } catch (error) {
      this.stageW = 360;
      this.stageH = 780;
    }
  }

  private readImageSize(pixmap: image.PixelMap | null): void {
    this.imgW = 0;
    this.imgH = 0;
    if (pixmap === null) return;
    try {
      const info = pixmap.getImageInfoSync();
      this.imgW = info.size.width;
      this.imgH = info.size.height;
    } catch (error) {
      // 拿不到像素尺寸：边界按整屏算（fitWidth 会退回 stageW）。
    }
  }
}

/**
 * 全屏图像舞台：纯黑底 + Contain 居中 + 双指缩放 / 双击 / 单指平移 + 无障碍倍率钮。
 */
@ComponentV2
export struct FullscreenViewer {
  @Require @Param pixmap: image.PixelMap | null;
  @Require @Param state: FullscreenState;
  @Event onExit: () => void = () => {};

  aboutToDisappear(): void {
    this.state.clearTimers();
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      Column() {
        if (this.pixmap !== null) {
          Image(this.pixmap as image.PixelMap)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Contain)
            .interpolation(ImageInterpolation.High)
            .scale({ x: this.state.zoom, y: this.state.zoom })
        }
      }
      .width('100%')
      .height('100%')
      .translate({ x: this.state.offsetX, y: this.state.offsetY })

      if (this.state.hintVisible) {
        Text('点按退出')
          .fontSize(TYPE.microSize)
          .fontColor(DARK.overlayTextDim)
          .padding({ left: 12, right: 12, top: 6, bottom: 6 })
          .backgroundColor(DARK.overlay)
          .borderRadius(4)
          .margin({ top: SPACE.l })
          .transition(TransitionEffect.OPACITY.animation({ duration: 250, curve: pageCurve() }))
      }

      // 无障碍替代路径（WCAG 2.2 Dragging Movements / 设计文档 §12）：
      // 32vp 圆钮在 1× / 2.5× 之间切换，不能做手势的用户也能放大。
      Text(this.state.isZoomed() ? '1×' : '2.5×')
        .fontSize(TYPE.microSize)
        .fontColor(DARK.overlayTextDim)
        .fontFamily(FONT_TABULAR)
        .textAlign(TextAlign.Center)
        .width(FS_BUTTON)
        .height(FS_BUTTON)
        .borderRadius(FS_BUTTON / 2)
        .backgroundColor(DARK.overlay)
        .border({ width: RADIUS.hairline, color: DARK.overlayTextDim })
        .accessibilityText(this.state.isZoomed() ? '缩小到原始大小' : '放大到 2.5 倍')
        .position({
          x: Math.max(0, this.state.stageW - FS_BUTTON - SPACE.l),
          y: Math.max(0, this.state.stageH - FS_BUTTON - SPACE.l)
        })
        .responseRegion({ x: -6, y: -6, width: 44, height: 44 })
        .onClick(() => {
          // 不能穿透成全屏单击退出（先压 click，再切倍率）。
          this.state.suppressTap();
          this.state.toggleZoom();
        })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(DARK.stage)
    .accessibilityText('全屏查看，双指缩放，双击放大，单击退出')
    .onAreaChange((_old: Area, now: Area) => {
      const w = Number(now.width);
      const h = Number(now.height);
      if (Number.isFinite(w) && w > 0) this.state.stageW = w;
      if (Number.isFinite(h) && h > 0) this.state.stageH = h;
    })
    .gesture(
      GestureGroup(GestureMode.Exclusive,
        TapGesture({ count: 2 })
          .onAction((event: GestureEvent) => {
            this.state.onDoubleTap(event);
          }),
        PinchGesture({ fingers: 2 })
          .onActionStart(() => {
            this.state.onPinchStart();
          })
          .onActionUpdate((event: GestureEvent) => {
            this.state.onPinchUpdate(event);
          })
          .onActionEnd(() => {
            this.state.onPinchEnd();
          })
          .onActionCancel(() => {
            this.state.onPinchEnd();
          }),
        PanGesture({ fingers: 1, distance: 5 })
          .onActionStart(() => {
            this.state.onPanStart();
          })
          .onActionUpdate((event: GestureEvent) => {
            this.state.onPanUpdate(event);
          })
          .onActionEnd(() => {
            this.state.onPanEnd();
          })
          .onActionCancel(() => {
            this.state.onPanEnd();
          })
      )
    )
    .onClick(() => {
      this.state.onFullscreenTap(() => this.onExit());
    })
  }
}
