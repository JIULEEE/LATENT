/**
 * 做什么：裁切框覆盖层（v0.42.0 UX 重构 / B）。照片上层画出「可拖动的边框」——
 *   4 块半透明黑压暗框外、1.4vp 白边框、3×3 九宫格、4 个角 L 形手柄。
 *   角度/位置全部由归一化 `CropRect` + 共享 `ImageRect` 换算，屏幕坐标只算一次。
 * 依赖谁：model/geometryParams（纯函数 `cropHitMode` / `applyCropDrag` / `rectW` / `rectH`）。
 * 被谁用：pages/S2Editor 的 `photoStage()`（仅在「前期 → 构图 → 裁切」子页挂载）。
 *
 * 为什么用声明式 Shape 而不是 Canvas：ArkUI 没有 `invalidate()`，Canvas 的 `draw()` 必须
 * 在每个手势回调里手动重画；而遮罩/边框/九宫格/手柄都是随 `@Param crop` 变化的形状，
 * 声明式让 V2 状态驱动重绘，一次都不会漏（Android 用 `View.invalidate()`，见报告 §1.3）。
 *
 * 为什么框外也要接手势：Android 的 `cornerAt()` 在框外返回 0 并把事件让给图片缩放
 * （`M:4673`）；这里用 `HitTestMode.Transparent` 让同层兄弟也能收到事件，`drag=0` 时
 * 本组件不消费位移，等同「让位」。
 *
 * ★ v0.44.7 FR-111 跟手修复（设计文档）：v0.44.6 及以前压暗/九宫格/L 手柄
 *   都写在 `@Builder`（`dimRect` / `gridLine` / `cornerL`）里，靠**值类型实参**传坐标。
 *   ArkUI 的 `@Builder` 按值传参时子树被缓存复用，父组件 build 重跑也不会用新实参刷新
 *   `.position`——于是白框（build 里直接写的表达式）跟手，其余三类元素停在首帧。
 *   v0.43.0 曾以为问题在 `ForEach` 复用节点，改成直调四次 builder 仍不跟，正是因为
 *   真正的原因是**可观察性**。现在三类元素各自变成 `@ComponentV2` 子组件，几何量走
 *   `@Param`（V2 可观察），拖动一次全部同帧移动。
 */
import {
  applyCropDrag,
  CROP_ARM_VP,
  CROP_DRAG_NONE,
  cropHitMode,
  CropRect,
  ImageRect,
  rectH,
  rectW
} from '../model/geometryParams';

/**
 * 一块框外压暗（vp 绝对坐标）。
 * 用子组件而不是 `@Builder`：`@Param` 是可观察的，值一改子组件就重绘（见文件头）。
 */
@ComponentV2
struct CropDimRect {
  @Require @Param x: number;
  @Require @Param y: number;
  @Require @Param w: number;
  @Require @Param h: number;

  build() {
    Column()
      .width(Math.max(0, this.w))
      .height(Math.max(0, this.h))
      .backgroundColor('#66000000')
      .position({ x: this.x, y: this.y })
      .hitTestBehavior(HitTestMode.None)
  }
}

/** 九宫格的一条内线（0.8vp / 40% 白）。 */
@ComponentV2
struct CropGridLine {
  @Require @Param x: number;
  @Require @Param y: number;
  @Require @Param w: number;
  @Require @Param h: number;

  build() {
    Column()
      .width(Math.max(0.5, this.w))
      .height(Math.max(0.5, this.h))
      .backgroundColor('rgba(255,255,255,0.4)')
      .position({ x: this.x, y: this.y })
      .hitTestBehavior(HitTestMode.None)
  }
}

/**
 * 一个角：两条 3vp 白线，臂长 `min(22, 短边*0.28)`，L 形朝框内。
 * `flipX` / `flipY` 表示这个角在右/下侧（线向右/下伸进框里）。
 */
@ComponentV2
struct CropCornerHandle {
  @Require @Param x: number;
  @Require @Param y: number;
  @Require @Param arm: number;
  @Require @Param flipX: boolean;
  @Require @Param flipY: boolean;

  private cornerAlign(): Alignment {
    if (this.flipX && this.flipY) return Alignment.BottomEnd;
    if (this.flipX) return Alignment.TopEnd;
    if (this.flipY) return Alignment.BottomStart;
    return Alignment.TopStart;
  }

  build() {
    Stack({ alignContent: this.cornerAlign() }) {
      Column()
        .width(this.arm)
        .height(3)
        .backgroundColor('#FFFFFF')
      Column()
        .width(3)
        .height(this.arm)
        .backgroundColor('#FFFFFF')
    }
    .width(this.arm)
    .height(this.arm)
    .position({
      x: this.flipX ? this.x - this.arm : this.x,
      y: this.flipY ? this.y - this.arm : this.y
    })
    .hitTestBehavior(HitTestMode.None)
  }
}

@ComponentV2
export struct CropOverlay {
  /** 被裁画面在照片框里的矩形（vp）。边框关 = 整框（left/top 为 0）；
   *  边框开 = 画面区（`cropLayerBox()`），left/top 是片基那一圈的宽度。 */
  @Require @Param rect: ImageRect;
  /** 待应用的裁切框（显示帧归一化）。拖动中只改这个提案，绝不渲染。 */
  @Require @Param crop: CropRect;
  /** 锁定的像素宽高比；0 = 自由。只在拖动过程中生效，松手由父层降级为自由。 */
  @Param aspect: number = 0;
  /** 拖动中的提案（每帧一次，仅改 UI）。 */
  @Event onDraft: (next: CropRect) => void = () => {};
  /** 松手：父层据此把比例卡降级为「手拖自由」。 */
  @Event onCropEnd: () => void = () => {};

  private downX: number = 0;
  private downY: number = 0;
  private start: CropRect = { x: 0, y: 0, w: 1, h: 1 };
  private drag: number = CROP_DRAG_NONE;

  aboutToAppear(): void {
    console.info(`crop overlay mount rect=${JSON.stringify(this.rect)} crop=${JSON.stringify(this.crop)} aspect=${this.aspect}`);
  }

  private wVp(): number {
    return Math.max(1, rectW(this.rect));
  }

  private hVp(): number {
    return Math.max(1, rectH(this.rect));
  }

  /** 画面区左上角相对照片框的偏移（vp）。边框关时恒为 0。 */
  private ox(): number {
    return this.rect.left;
  }

  private oy(): number {
    return this.rect.top;
  }

  private armVp(): number {
    return Math.min(CROP_ARM_VP, Math.min(this.wVp(), this.hVp()) * 0.28);
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 1) 4 块半透明黑遮罩（框外压暗 60%）。
      CropDimRect({ x: this.ox(), y: this.oy(), w: this.wVp(), h: this.crop.y * this.hVp() })
      CropDimRect({
        x: this.ox(),
        y: this.oy() + this.crop.y * this.hVp(),
        w: this.crop.x * this.wVp(),
        h: this.crop.h * this.hVp()
      })
      CropDimRect({
        x: this.ox() + (this.crop.x + this.crop.w) * this.wVp(),
        y: this.oy() + this.crop.y * this.hVp(),
        w: this.wVp() - (this.crop.x + this.crop.w) * this.wVp(),
        h: this.crop.h * this.hVp()
      })
      CropDimRect({
        x: this.ox(),
        y: this.oy() + (this.crop.y + this.crop.h) * this.hVp(),
        w: this.wVp(),
        h: this.hVp() - (this.crop.y + this.crop.h) * this.hVp()
      })
      // 2) 1.4vp 白边框。
      Column()
        .width(Math.max(1, this.crop.w * this.wVp()))
        .height(Math.max(1, this.crop.h * this.hVp()))
        .border({ width: 1.4, color: '#FFFFFF' })
        .position({ x: this.ox() + this.crop.x * this.wVp(), y: this.oy() + this.crop.y * this.hVp() })
        .hitTestBehavior(HitTestMode.None)
      // 3) 0.8vp / 40% 白九宫格（坐标全从当前 crop 现算，走 @Param 传进子组件）。
      CropGridLine({
        x: this.ox() + this.crop.x * this.wVp() + this.crop.w * this.wVp() / 3,
        y: this.oy() + this.crop.y * this.hVp(),
        w: 0.8,
        h: this.crop.h * this.hVp()
      })
      CropGridLine({
        x: this.ox() + this.crop.x * this.wVp() + this.crop.w * this.wVp() * 2 / 3,
        y: this.oy() + this.crop.y * this.hVp(),
        w: 0.8,
        h: this.crop.h * this.hVp()
      })
      CropGridLine({
        x: this.ox() + this.crop.x * this.wVp(),
        y: this.oy() + this.crop.y * this.hVp() + this.crop.h * this.hVp() / 3,
        w: this.crop.w * this.wVp(),
        h: 0.8
      })
      CropGridLine({
        x: this.ox() + this.crop.x * this.wVp(),
        y: this.oy() + this.crop.y * this.hVp() + this.crop.h * this.hVp() * 2 / 3,
        w: this.crop.w * this.wVp(),
        h: 0.8
      })
      // 4) 4 个角 L 形手柄（不画边中点）。
      CropCornerHandle({
        x: this.ox() + this.crop.x * this.wVp(),
        y: this.oy() + this.crop.y * this.hVp(),
        arm: this.armVp(),
        flipX: false,
        flipY: false
      })
      CropCornerHandle({
        x: this.ox() + (this.crop.x + this.crop.w) * this.wVp(),
        y: this.oy() + this.crop.y * this.hVp(),
        arm: this.armVp(),
        flipX: true,
        flipY: false
      })
      CropCornerHandle({
        x: this.ox() + this.crop.x * this.wVp(),
        y: this.oy() + (this.crop.y + this.crop.h) * this.hVp(),
        arm: this.armVp(),
        flipX: false,
        flipY: true
      })
      CropCornerHandle({
        x: this.ox() + (this.crop.x + this.crop.w) * this.wVp(),
        y: this.oy() + (this.crop.y + this.crop.h) * this.hVp(),
        arm: this.armVp(),
        flipX: true,
        flipY: true
      })
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.Transparent)
    .align(Alignment.TopStart)
    .onTouch((event: TouchEvent) => {
      if (event.type === TouchType.Down) {
        // 多指：放弃裁切（Android 把第二根手指让给图片捏合，M:4680）。
        if (event.touches.length > 1) {
          this.drag = CROP_DRAG_NONE;
          return;
        }
        const t = event.touches[0];
        // 触点换到画面区坐标系：命中判定以画面四角为准（热区可以伸到片基上）。
        this.downX = Number(t.x) - this.ox();
        this.downY = Number(t.y) - this.oy();
        this.start = { x: this.crop.x, y: this.crop.y, w: this.crop.w, h: this.crop.h };
        this.drag = cropHitMode(this.downX, this.downY, this.start, this.wVp(), this.hVp());
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        if (this.drag !== CROP_DRAG_NONE) {
          this.drag = CROP_DRAG_NONE;
          this.onCropEnd();
        }
      }
    })
    .gesture(
      GestureGroup(GestureMode.Parallel,
        PinchGesture({ fingers: 2 }).onActionStart(() => {
          this.drag = CROP_DRAG_NONE;
        }),
        PanGesture({ fingers: 1, distance: 1 })
          .onActionUpdate((event: GestureEvent) => {
            if (this.drag === CROP_DRAG_NONE) return;
            const w = this.wVp();
            const h = this.hVp();
            if (w <= 0 || h <= 0) return;
            const next = applyCropDrag(this.start, this.drag,
              event.offsetX / w, event.offsetY / h, w, h, this.aspect);
            this.onDraft(next);
          })
      )
    )
  }
}
