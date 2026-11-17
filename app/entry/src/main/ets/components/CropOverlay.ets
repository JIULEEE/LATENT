/**
 * 做什么：裁切框 / 透视四角覆盖层（v0.42.0 UX 重构 / B；v0.56.0 A2 透视）。
 *   裁切模式：4 块半透明黑压暗框外、1.4vp 白边框、3×3 九宫格、4 个角 L 形手柄。
 *   透视模式（`mode = CROP_MODE_KEYSTONE`）：四边形轮廓 + 双线性 3×3 网格 + 4 个角手柄，
 *   手柄拖动只改提案（`onKeystoneDraft`），不渲染。
 *   角度/位置全部由归一化 `CropRect` / `KeystoneCorners` + 共享 `ImageRect` 换算，
 *   屏幕坐标只算一次。
 * 依赖谁：model/geometryParams（纯函数 `cropHitMode` / `applyCropDrag` / `rectW` / `rectH` +
 *         `KeystoneCorners` 类型）。
 * 被谁用：pages/S2Editor 的 `photoStage()`（「前期」页签的裁切 / 透视子页）。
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
 *
 * ★ A2 透视的坐标系：`quad` 由页面换算成「**显示帧裁切框内**的归一化位置」并按显示顺序
 *   （tl→tr→br→bl 首尾相连）传进来（`geometryParams#keystoneInCrop` + `displayCornerOrder`）。
 *   拖动时本组件只回传 (slot, u, v)，逆运算由页面 `dragKeystoneInCrop()` 做——
 *   这样 quad 的合法性约束（凸性 / 面积 / −0.5..1.5）只有一份实现，且手柄 1:1 跟手。
 */
import {
  applyCropDrag,
  CROP_ARM_VP,
  CROP_DRAG_NONE,
  cropHitMode,
  CropRect,
  ImageRect,
  KeystoneCorners,
  KeystonePoint,
  rectH,
  rectW
} from '../model/geometryParams';

/** 裁切模式（默认，行为与 v0.55.0 逐像素相同）。 */
export const CROP_MODE_CROP = 0;
/** A2 透视模式：四角手柄 + 四边形网格。 */
export const CROP_MODE_KEYSTONE = 1;

/** 透视角手柄的命中半径（vp）：直径 64vp，满足 AGENTS §1.2 的 44×44 热区。 */
export const KEYSTONE_HIT_RADIUS = 32;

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
      // token-exempt: 裁切遮罩压在照片上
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
  /** 0 = 裁切（默认）；1 = 透视四角（`CROP_MODE_KEYSTONE`）。 */
  @Param mode: number = CROP_MODE_CROP;
  /** 透视模式：四角在「裁切框内」的归一化位置，**按显示帧 tl→tr→br→bl 顺序**（见文件头）。 */
  @Param quad: KeystoneCorners = {
    tl: { x: 0, y: 0 },
    tr: { x: 1, y: 0 },
    br: { x: 1, y: 1 },
    bl: { x: 0, y: 1 }
  };
  /** 拖动中的提案（每帧一次，仅改 UI）。 */
  @Event onDraft: (next: CropRect) => void = () => {};
  /** 松手：父层据此把比例卡降级为「手拖自由」。 */
  @Event onCropEnd: () => void = () => {};
  /** 透视：拖动中的角（显示帧 slot 0=tl/1=tr/2=br/3=bl）与裁切框内归一化目标点。 */
  @Event onKeystoneDraft: (slot: number, u: number, v: number) => void = () => {};
  /** 透视：松手。 */
  @Event onKeystoneEnd: () => void = () => {};

  private downX: number = 0;
  private downY: number = 0;
  private start: CropRect = { x: 0, y: 0, w: 1, h: 1 };
  private drag: number = CROP_DRAG_NONE;
  /** 透视拖动状态：-1 = 没在拖；否则是显示帧 slot（0..3）。 */
  private kSlot: number = -1;
  private kStartU: number = 0;
  private kStartV: number = 0;

  aboutToAppear(): void {
    console.info(`crop overlay mount rect=${JSON.stringify(this.rect)} crop=${JSON.stringify(this.crop)} aspect=${this.aspect} mode=${this.mode}`);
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

  /** 透视四角（裁切框内归一化）→ 舞台 vp。u/v 走双线性插值，网格与轮廓共用一支。 */
  private kx(u: number, v: number): number {
    const a: KeystonePoint = this.quad.tl;
    const b: KeystonePoint = this.quad.tr;
    const c: KeystonePoint = this.quad.br;
    const d: KeystonePoint = this.quad.bl;
    const x = (1 - u) * (1 - v) * a.x + u * (1 - v) * b.x + u * v * c.x + (1 - u) * v * d.x;
    return this.ox() + x * this.wVp();
  }

  private ky(u: number, v: number): number {
    const a: KeystonePoint = this.quad.tl;
    const b: KeystonePoint = this.quad.tr;
    const c: KeystonePoint = this.quad.br;
    const d: KeystonePoint = this.quad.bl;
    const y = (1 - u) * (1 - v) * a.y + u * (1 - v) * b.y + u * v * c.y + (1 - u) * v * d.y;
    return this.oy() + y * this.hVp();
  }

  private kCenterX(): number {
    return (this.quad.tl.x + this.quad.tr.x + this.quad.br.x + this.quad.bl.x) / 4;
  }

  private kCenterY(): number {
    return (this.quad.tl.y + this.quad.tr.y + this.quad.br.y + this.quad.bl.y) / 4;
  }

  /** 双线性坐标下的一条线段 → Shape 的 path 命令（vp 绝对坐标）。 */
  private seg(u1: number, v1: number, u2: number, v2: number): string {
    return `M${this.kx(u1, v1)} ${this.ky(u1, v1)} L${this.kx(u2, v2)} ${this.ky(u2, v2)}`;
  }

  /** slot 0..3 = 显示帧 tl/tr/br/bl 的 (u,v)。 */
  private slotU(slot: number): number {
    return slot === 0 || slot === 3 ? 0 : 1;
  }

  private slotV(slot: number): number {
    return slot === 0 || slot === 1 ? 0 : 1;
  }

  /** 手柄 L 形朝向：在四边形质心的右/下侧就往里画。 */
  private kFlipX(slot: number): boolean {
    return this.slotU(slot) > this.kCenterX();
  }

  private kFlipY(slot: number): boolean {
    return this.slotV(slot) > this.kCenterY();
  }

  /** 命中最近的手柄 slot；超出 `KEYSTONE_HIT_RADIUS` 返回 -1。 */
  private kHitSlot(x: number, y: number): number {
    let best = -1;
    let bestD = KEYSTONE_HIT_RADIUS * KEYSTONE_HIT_RADIUS;
    for (let s = 0; s < 4; s++) {
      const u = this.slotU(s);
      const v = this.slotV(s);
      const dx = x - this.kx(u, v);
      const dy = y - this.ky(u, v);
      const d = dx * dx + dy * dy;
      if (d <= bestD) {
        bestD = d;
        best = s;
      }
    }
    return best;
  }

  /** 透视模式的触摸：按下选角、抬起收尾（位移交给 PanGesture）。 */
  private keystoneTouch(event: TouchEvent): void {
    if (event.type === TouchType.Down) {
      if (event.touches.length > 1) {
        this.kSlot = -1;
        return;
      }
      const t = event.touches[0];
      this.kSlot = this.kHitSlot(Number(t.x), Number(t.y));
      if (this.kSlot >= 0) {
        this.kStartU = this.slotU(this.kSlot);
        this.kStartV = this.slotV(this.kSlot);
      }
    } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      if (this.kSlot >= 0) {
        this.kSlot = -1;
        this.onKeystoneEnd();
      }
    }
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.mode === CROP_MODE_CROP) {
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
      } else {
        // A2 透视：四边形轮廓 + 双线性 3×3 网格（内插点连线，梯形也贴着边）。
        // `Shape` 的直接子节点只能是 Rect/Path/Circle/Ellipse/Shape/Polyline/Polygon/Image/Text/
        // Column/Row（Line 不在名单里，编译会报 10905219），所以每条边写成 `Path().commands()`。
        Shape() {
          Path()
            .commands(this.seg(0, 0, 1, 0))
            .stroke('#FFFFFF')
            .strokeWidth(1.4)
            .fill(Color.Transparent)
          Path()
            .commands(this.seg(1, 0, 1, 1))
            .stroke('#FFFFFF')
            .strokeWidth(1.4)
            .fill(Color.Transparent)
          Path()
            .commands(this.seg(1, 1, 0, 1))
            .stroke('#FFFFFF')
            .strokeWidth(1.4)
            .fill(Color.Transparent)
          Path()
            .commands(this.seg(0, 1, 0, 0))
            .stroke('#FFFFFF')
            .strokeWidth(1.4)
            .fill(Color.Transparent)
          Path()
            .commands(this.seg(1 / 3, 0, 1 / 3, 1))
            .stroke('rgba(255,255,255,0.4)')
            .strokeWidth(0.8)
            .fill(Color.Transparent)
          Path()
            .commands(this.seg(2 / 3, 0, 2 / 3, 1))
            .stroke('rgba(255,255,255,0.4)')
            .strokeWidth(0.8)
            .fill(Color.Transparent)
          Path()
            .commands(this.seg(0, 1 / 3, 1, 1 / 3))
            .stroke('rgba(255,255,255,0.4)')
            .strokeWidth(0.8)
            .fill(Color.Transparent)
          Path()
            .commands(this.seg(0, 2 / 3, 1, 2 / 3))
            .stroke('rgba(255,255,255,0.4)')
            .strokeWidth(0.8)
            .fill(Color.Transparent)
        }
        .width('100%')
        .height('100%')
        .hitTestBehavior(HitTestMode.None)
        // 4 个角手柄：视觉 L 形同裁切，热区由 `kHitSlot()` 的 32vp 半径保证（64×64vp）。
        CropCornerHandle({
          x: this.kx(0, 0),
          y: this.ky(0, 0),
          arm: this.armVp(),
          flipX: this.kFlipX(0),
          flipY: this.kFlipY(0)
        })
        CropCornerHandle({
          x: this.kx(1, 0),
          y: this.ky(1, 0),
          arm: this.armVp(),
          flipX: this.kFlipX(1),
          flipY: this.kFlipY(1)
        })
        CropCornerHandle({
          x: this.kx(1, 1),
          y: this.ky(1, 1),
          arm: this.armVp(),
          flipX: this.kFlipX(2),
          flipY: this.kFlipY(2)
        })
        CropCornerHandle({
          x: this.kx(0, 1),
          y: this.ky(0, 1),
          arm: this.armVp(),
          flipX: this.kFlipX(3),
          flipY: this.kFlipY(3)
        })
      }
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.Transparent)
    .align(Alignment.TopStart)
    .onTouch((event: TouchEvent) => {
      if (this.mode === CROP_MODE_KEYSTONE) {
        this.keystoneTouch(event);
        return;
      }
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
          this.kSlot = -1;
        }),
        PanGesture({ fingers: 1, distance: 1 })
          .onActionUpdate((event: GestureEvent) => {
            if (this.mode === CROP_MODE_KEYSTONE) {
              if (this.kSlot < 0) return;
              const u = this.kStartU + event.offsetX / this.wVp();
              const v = this.kStartV + event.offsetY / this.hVp();
              this.onKeystoneDraft(this.kSlot, u, v);
              return;
            }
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
