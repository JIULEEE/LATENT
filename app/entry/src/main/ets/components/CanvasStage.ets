/**
 * 做什么：S2 编辑器主画布组件（v0.42.0 UX 重构；v0.55.0 pictureRect；从 S2Editor.ets 抽离）。
 *   负责成品/原图渲染、分屏对比竖线与圆钮手势、长按原图对比、点击进全屏、显影中进度浮层与失败缺图重开样张入口。
 * 依赖谁：viewmodels/EditorVM、model/splitMath、model/errorText、theme/tokens、theme/layout、components/motion。
 * 被谁用：pages/S2Editor 的 `photoStage()`。
 *
 * 画布是独立组件：只读同一个 `EditorVM` 单例，像素图只在 `frameVersion` 变化时刷新。
 * 显影期（FR-102）判据已收到 VM 里：`EditorVM#developingNow` = 排队期（`pendingRebuild`）+ `open`
 * （0–45%，开负片）+ `render`（45–100%，出片）。v0.34.8 新增了排队期这一段（P0-1）：
 * 点参数/胶片到 `runRebuild()` 置 `open` 之间还有 0.2–0.4 s，这段时间必须已经锁上，
 * 否则用户第二下就落到参数上（`测试报告` §7.2）。
 * 画布视觉、页面锁、撤销/重做/导出都读**同一个 getter**，不可能再错位。
 * `reprint`（重印 348 ms，只换 print 参数）不算显影：允许边调边看。
 */
import { image } from '@kit.ImageKit';
import { EditorVM } from '../viewmodels/EditorVM';
import { explainError } from '../model/errorText';
import { alignRect, placePicture, PlacedRect, splitFromDrag } from '../model/splitMath';
import { EDITOR_MISC } from '../theme/layout';
import { DARK, FONT_FAMILY, FONT_TABULAR, MOTION, RADIUS, SPACE, TYPE } from '../theme/tokens';
import { pageCurve } from './motion';

/**
 * 分屏中线的圆钮直径（用户 2026-11-04 21:25 的参考图标尺寸）。
 * 2026-11 复审：回到 30vp，两枚 12fp chevron 各装 12×12 容器、间距 2vp（合计 26vp），
 * 左右各留 2vp；整组在圆内水平/垂直居中。
 */
const SPLIT_KNOB = EDITOR_MISC.splitKnob;
/** 分屏抓握点里的两枚 chevron：边长 5.5vp 的方块各去两条边、转 ±45°，两枚容器间留 3vp。 */
const SPLIT_CHEV = 5;
const SPLIT_CHEV_GAP = 4;
/** chevron 线宽（vp），与用户参考图一致：细线，不是粗杠。 */
const SPLIT_CHEV_STROKE = 1.2;
/** 分割线宽度（vp）。圆钮与线的中心对齐都从这一个常量推导。 */
const SPLIT_LINE_W = EDITOR_MISC.splitLineW;
/** 长按多久显示原图（M4-1）。 */
const COMPARE_HOLD_MS = 300;

@ComponentV2
export struct CanvasStage {
  @Require @Param vm: EditorVM;
  /** 整块画布可点：全屏层在页面层，画布只上报意图（R-02.2 改为点图进全屏，去掉 ⤢ 按钮）。 */
  @Event onFullscreen: () => void = () => {};
  /** 对比模式：按住显示原图（M4-1）。 */
  @Param comparing: boolean = false;
  /** 分屏：左原图、右成品（经理 2026-11-04 要求，默认开）。 */
  @Param splitMode: boolean = true;
  /** v0.46.3：裁切态不画分屏中线/圆钮，也不接管拖拽（避免误触分屏）。 */
  @Param cropActive: boolean = false;
  @Local dragActive: boolean = false;
  private dragMoved: boolean = false;
  /** 分屏分割位置（0–1，按画布宽度归一化）。 */
  @Param splitRatio: number = 0.5;
  @Event onSplitRatio: (ratio: number) => void = () => {};
  @Event onSplitToggle: () => void = () => {};
  @Event onCompareStart: () => void = () => {};
  @Event onCompareEnd: () => void = () => {};
  /** 失败/缺源图时的遗生口：载入内置样张（CC0），与首页空态走同一条链路。 */
  @Event onLoadSample: () => void = () => {};
  @Local pixmap: image.PixelMap | null = null;
  @Local originalPixmap: image.PixelMap | null = null;
  /** 上一笔手指位置（vp）：拖动走"逐笔增量累加"，不依赖 offsetX 的增量/累计语义。 */
  private dragLastX: number = 0;
  /** 画布实测尺寸（vp）：分屏要按像素对齐，不能用百分比缩放原图。 */
  @Local stageW: number = 0;
  @Local stageH: number = 0;

  aboutToAppear(): void {
    this.pixmap = this.vm.getPixelMap();
    // v0.43.0：对比基准必须是已套用当前几何的源图（先用兜底，缓存建好后由版本号刷新）。
    this.originalPixmap = this.vm.getGeoSourcePixelMap();
  }

  @Monitor('vm.frameVersion')
  onFrameChanged(): void {
    this.pixmap = this.vm.getPixelMap();
  }

  @Monitor('vm.originalVersion', 'vm.geoSourceVersion', 'vm.frameVersion')
  onOriginalChanged(): void {
    this.originalPixmap = this.vm.getGeoSourcePixelMap();
  }

  /**
   * 分屏分割线的 x（vp）——**唯一真源**。
   * 裁剪宽度与竖线位置必须用同一个取整结果：分别算 `stageW * ratio` 时，
   * 一个用 floor 一个用原值，会在照片上显出两条相差 1px 的竖线（用户 2026-11-04 反馈）。
   */
  /** 手势当前的横坐标，统一换算成 vp（`fingerList[0].localX` 实测是物理像素）。 */
  private fingerX(event: GestureEvent): number {
    const f = event.fingerList;
    if (f === undefined || f.length === 0) return NaN;
    return Number(f[0].localX);
  }

  splitX(): number {
    if (this.stageW <= 0) return 0;
    const x = Math.round(this.stageW * this.splitRatio);
    // 最左侧留 3vp、最右侧留 3vp，避免竖线贴着圆角被裁掉一半。
    return Math.min(this.stageW, Math.max(0, x));
  }

  /**
   * 成片在画布里的实际显示矩形（vp）。
   *
   * 分屏的前提是"原图"和"成片"用同一个缩放、同一个位置：任何一边自己 Contain 一次，
   * 两幅画的取景框就不一样，拖动分割线时看起来就是"图在滑"。所以两边都按成片的
   * 显示矩形摆放（原图用 Fill 填进这个矩形）。
   */
  private alignW(): number {
    return alignRect(this.stageW, this.stageH, this.vm.width, this.vm.height).w;
  }

  private alignH(): number {
    return alignRect(this.stageW, this.stageH, this.vm.width, this.vm.height).h;
  }

  /**
   * v0.55.0 / N1：开边框时原图该铺在哪——成片显示矩形里的「画面区」（引擎给的片门四角）。
   * 只在 `vm.pictureRect !== null`（边框开着且引擎给了几何）的分支里用；边框关着走原来的代码。
   */
  private pic(): PlacedRect {
    return placePicture(alignRect(this.stageW, this.stageH, this.vm.width, this.vm.height), this.vm.pictureRect);
  }

  /**
   * 全编辑器**唯一**一处「显影中」视觉（v0.34.7 P0-A）。
   *
   * ★ 之前这里（首帧分支）和页面上的两个浮层各画一份：同一帧里两颗圈、两行「显影中 N%」，
   *   其中一份还被另一层的半透明底压暗（用户 2026-11-06 截图原话「有两个显影中的圈圈和文字」）。
   * ★ 现在只有这一份，判据唯一：`vm.developingNow`（v0.34.8 起 = 已排期待重建 + open 0–45% + render 45–100%，
   *   与页面锁 `renderingLocked()` 同一个 getter）。
   *   failed / unsupported / 就绪（full·idle·reprint）**不出现**这个组件，也就不出现「显影中」字样。
   */
  @Builder
  developingOverlay() {
    Column({ space: SPACE.s }) {
      LoadingProgress()
        .width(27)
        .height(27)
        .color(DARK.accentInk)
      Text(this.vm.progressPct > 0 ? `显影中 ${Math.round(this.vm.progressPct)}%` : '显影中')
        .fontFamily(FONT_FAMILY)
        .fontFeature(FONT_TABULAR)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textPrimary)
        .letterSpacing(0.5)
      // 进度条只在真有百分比时出现：0% 时一条空槽看起来像卡死。
      if (this.vm.progressPct > 0) {
        Row() {
          Column()
            .width(`${Math.max(2, Math.min(100, this.vm.progressPct))}%`)
            .height(2)
            .backgroundColor(DARK.accent)
        }
        .width(120)
        .height(2)
        .backgroundColor(DARK.lineSubtle)
        .borderRadius(1)
        .clip(true)
      }
    }
    .padding({ left: SPACE.l, right: SPACE.l, top: SPACE.m, bottom: SPACE.m })
    .backgroundColor(DARK.bgRaised)
    .border({ width: 1, color: DARK.lineStrong })
    .borderRadius(RADIUS.control)
    .alignItems(HorizontalAlign.Center)
    .accessibilityText('显影中')
  }

  /**
   * 画布不再自算尺寸：外层给它一个 `layoutWeight(1)` + 46% 上限的容器，
   * 图片用 Contain 装进去（竖图不被裁），留的边与卡片同色。
   */
  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      if (this.pixmap !== null) {
        Image(this.pixmap as image.PixelMap)
          .width('100%')
          .height('100%')
          // Contain 而不是 Cover：竖图必须整幅可见（R-02.1），多出的部分留给底色。
          .objectFit(ImageFit.Contain)
          .interpolation(ImageInterpolation.High)
          // 只在重建（SHOOT 层）时降透明度；重印时旧图原样留着，不闪白。
          .opacity(this.vm.busy ? 0.4 : 1)
          .animation({ duration: MOTION.quick, curve: Curve.EaseOut })
          // v0.49.2：首帧替换占位缩略图时淡入（AGENTS §1.4：transition 必须配 animation）。
          .transition(TransitionEffect.OPACITY.animation({ duration: 250, curve: pageCurve() }))
      } else if (this.vm.renderState === 'failed') {
        Column({ space: SPACE.m }) {
          Text(explainError(this.vm.renderError).title)
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.bodySize)
            .fontColor(DARK.warnText)
            .textAlign(TextAlign.Center)
            .constraintSize({ maxWidth: 240 })
          Text(explainError(this.vm.renderError).action)
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.captionSize)
            .fontColor(DARK.textTertiary)
            .textAlign(TextAlign.Center)
            .constraintSize({ maxWidth: 240 })
          // 缺源图 / 项目已不存在时，项目本身没救，但不必让用户空手离开：
          // 用内置样张（CC0）重新开一张，链路与首页空态完全一致。
          Text('载入示例照片')
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.captionSize)
            .fontColor(DARK.textPrimary)
            .height(44)
            .padding({ left: SPACE.l, right: SPACE.l })
            .borderRadius(RADIUS.control)
            .border({ width: 1, color: DARK.lineStrong })
            .backgroundColor(DARK.bgRaised)
            .onClick(() => {
              this.onLoadSample();
            })
            .accessibilityText('载入内置示例照片，CC0 免费素材')
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
      } else if (this.vm.sourceThumbPath.length > 0) {
        // v0.49.2 / P-F：引擎首帧到达前先显示项目缩略图（体感 3.5 s → ~0.3 s）。
        // 模糊 + 压暗 + 半透明：明确是「底片轮廓」而不是成片，避免假成片错觉；
        // 「显影中」进度仍由 `developingOverlay()`（判据 `vm.developingNow`）单独负责，
        // 本分支不改变 loading 覆盖层语义，也不参与 `renderingLocked()`（那是 VM 状态，不是画布节点）。
        Image(`file://${this.vm.sourceThumbPath}`)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Contain)
          .interpolation(ImageInterpolation.Low)
          .blur(8)
          .opacity(0.45)
          .transition(TransitionEffect.OPACITY.animation({ duration: 250, curve: pageCurve() }))
      }
      // 注：`open`（0–45%）不再单独画「读取照片」——显影两段共用**唯一**那处视觉，
      //     它在 Stack 的末尾（`developingOverlay()`，判据同为 `vm.developingNow`）。
      //     少一个「同一件事画两遍」的机会（v0.34.7 P0-A 的根因就是这种分叉）。

      // 原图层：分屏时按像素对齐地只露出左侧 ratio 部分；按住对比时整幅盖住。
      // 宽度必须用实测像素（stageW * ratio），不能用百分比——百分比会让 Image 按窄容器重新
      // 做 Contain，原图会被缩小，与右侧成片错位。
      if (this.pixmap !== null && this.originalPixmap !== null && !this.vm.developingNow) {
        // v0.55.0 / N1：开边框时成片比原图多一圈片基，原图只铺在「画面区」上（`pic()`，引擎给的
        // 片门四角）；片基那一圈左右两侧都是成片自己的边框，所以分割线划过时边框连续、画面对齐。
        // 引擎是把画面**拉伸**进片门的，这里用 Fill 与它一致。边框关着（pictureRect 为 null）
        // 走下面原封不动的旧分支。
        if (this.comparing && this.vm.pictureRect !== null) {
          Image(this.originalPixmap as image.PixelMap)
            .width(this.pic().w)
            .height(this.pic().h)
            .objectFit(ImageFit.Fill)
            .position({ x: this.pic().x, y: this.pic().y })
            .rotate({ angle: this.pic().angle })
            .transition(TransitionEffect.OPACITY.animation({ duration: 250 }))
        } else if (this.comparing) {
          Image(this.originalPixmap as image.PixelMap)
            .width(this.alignW())
            .height(this.alignH())
            .objectFit(ImageFit.Cover)
            .position({ x: (this.stageW - this.alignW()) / 2, y: (this.stageH - this.alignH()) / 2 })
            .transition(TransitionEffect.OPACITY.animation({ duration: 250 }))
        } else if (this.splitMode && this.stageW > 0 && this.vm.pictureRect !== null) {
          Stack({ alignContent: Alignment.TopStart }) {
            Image(this.originalPixmap as image.PixelMap)
              .width(this.pic().w)
              .height(this.pic().h)
              .objectFit(ImageFit.Fill)
              .interpolation(ImageInterpolation.High)
              .position({ x: this.pic().x, y: this.pic().y })
              .rotate({ angle: this.pic().angle })
          }
          .width(this.splitX())
          .height(this.stageH)
          .position({ x: 0, y: 0 })
          .clip(true)
        } else if (this.splitMode && this.stageW > 0) {
          Stack({ alignContent: Alignment.TopStart }) {
            // 原图与成片同矩形、同缩放：拖动分割线时画面是"被揭开/盖住"，不是"在滑"。
            Image(this.originalPixmap as image.PixelMap)
              .width(this.alignW())
              .height(this.alignH())
              .objectFit(ImageFit.Cover)
              .interpolation(ImageInterpolation.High)
              .position({ x: (this.stageW - this.alignW()) / 2, y: (this.stageH - this.alignH()) / 2 })
          }
          .width(this.splitX())
          .height(this.stageH)
          .position({ x: 0, y: 0 })
          .clip(true)
        }
      }

      // 分屏中线 + 两侧小标签（经理要求：原图在左、成品在右，各带一个小标签）。
      // 显影期不画：旧帧正在被替换，画着分割线和「原图/成品」只会与「显影中」叠在一起。
      if (this.splitMode && !this.comparing && !this.cropActive &&
        this.pixmap !== null && this.originalPixmap !== null &&
        this.stageW > 0 && !this.vm.developingNow) {
        Text('原图')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          // token-exempt: 压在照片上
          .fontColor('rgba(255,255,255,0.92)')
          // token-exempt: 压在照片上
          .backgroundColor('rgba(11,11,12,0.55)')
          .borderRadius(3)
          .padding({ left: 5, right: 5, top: 1, bottom: 1 })
          .position({ x: 8, y: this.stageH - 24 })
        Text('成品')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          // token-exempt: 压在照片上
          .fontColor('rgba(255,255,255,0.92)')
          // token-exempt: 压在照片上
          .backgroundColor('rgba(11,11,12,0.55)')
          .borderRadius(3)
          .padding({ left: 5, right: 5, top: 1, bottom: 1 })
          .position({ x: this.stageW - 44, y: this.stageH - 24 })

        Column() {
          Column()
            .width(SPLIT_LINE_W)
            .height(this.stageH)
            // 参考 https://spektralab.app/zh/：分割线是细的、低对比的白线，
            // 不是一条粗白杠（用户 2026-11-04 要求参照官方观感）。
            // token-exempt: 压在照片上
            .backgroundColor('rgba(255,255,255,0.72)')
          // 抓握点：白色圆钮 + 一对外向 chevron（`<>`），停在竖直中线。
          // 用户 2026-11-04 21:25 给了参考图标：白色实心圆、深色 `<>`、线穿过圆心。
          Stack({ alignContent: Alignment.Center }) {
            // ★ 2026-11 复审二：不再用 SymbolGlyph，也不用 Path 画。
            //   ① `sys.symbol.chevron_left/right` 的字形包围盒左右留白不一样，塞进等宽容器
            //      仍然「左箭离圆心远、右箭离圆心近」，怎么调 space 都不对称（用户两次指出）。
            //   ② `Path().commands()` 在本机被按包围盒缩放，真机截图里只剩一个黑点。
            //   现在用「去两条边的方块转 ±45°」拼 chevron：几何完全由我们决定，
            //   两枚各装 8×8 等宽容器、Row 居中 → 关于圆心严格对称，与字体/符号表无关。
            Row({ space: SPLIT_CHEV_GAP }) {
              Stack() {
                Column()
                  .width(SPLIT_CHEV)
                  .height(SPLIT_CHEV)
                  // token-exempt: 压在照片上
                  .border({ width: { left: SPLIT_CHEV_STROKE, top: SPLIT_CHEV_STROKE }, color: '#1C1C1E' })
                  .rotate({ angle: -45 })
              }
              .width(8)
              .height(8)
              .alignContent(Alignment.Center)
              Stack() {
                Column()
                  .width(SPLIT_CHEV)
                  .height(SPLIT_CHEV)
                  // token-exempt: 压在照片上
                  .border({ width: { right: SPLIT_CHEV_STROKE, top: SPLIT_CHEV_STROKE }, color: '#1C1C1E' })
                  .rotate({ angle: 45 })
              }
              .width(8)
              .height(8)
              .alignContent(Alignment.Center)
            }
          }
          .width(SPLIT_KNOB)
          .height(SPLIT_KNOB)
          .borderRadius(SPLIT_KNOB / 2)
          // token-exempt: 压在照片上
          .backgroundColor('#F2F2F2')
          // 圆钮中心 x = 分割线中心 x：线左边缘在 splitX − SPLIT_LINE_W/2，
          // 圆钮左边缘相对线容器再左移 SPLIT_KNOB/2 − SPLIT_LINE_W/2。
          .position({ x: -(SPLIT_KNOB / 2 - SPLIT_LINE_W / 2), y: this.stageH / 2 - SPLIT_KNOB / 2 })
        }
        .width(SPLIT_LINE_W)
        .height(this.stageH)
        .position({ x: this.splitX() - SPLIT_LINE_W / 2, y: 0 })

        // 命中区铺满整幅画布（原来只有 44 宽，手指一离开就收不到手势 → "拖不动"）。
        Row()
          .width('100%')
          .height(this.stageH)
          .backgroundColor(Color.Transparent)
          .position({ x: 0, y: 0 })
          // Block：否则 click 会冒泡到根 Stack，点中线会同时"退分屏 + 进全屏"。
          // ★ v0.54.0 审计 B1：Block 同时挡住祖先节点的手势——父 Stack 上的「长按看原图」与
          //   「点照片进全屏」在分屏（默认开启）下都收不到。所以这一层**自己**接这两件事：
          //   中线 ±40vp 内单击 = 退分屏，其余位置单击 = 全屏；长按任意处 = 看原图。
          .hitTestBehavior(HitTestMode.Block)
          .onClick((event: ClickEvent) => {
            // event.x 是这个层的局部坐标（贴 x=0，等价画布局部坐标，vp）
            // 拖动结束后 ArkUI 仍会补发一次 click：必须吞掉，否则"拖一下 = 顺手关掉分屏"。
            if (this.dragMoved) return;
            if (Math.abs(event.x - this.splitX()) <= 40) {
              this.onSplitToggle();
            } else {
              this.onFullscreen();
            }
          })
          .parallelGesture(
            LongPressGesture({ repeat: false, duration: COMPARE_HOLD_MS })
              .onAction(() => {
                if (this.dragMoved) return;
                this.onCompareStart();
              })
              .onActionEnd(() => {
                this.onCompareEnd();
              })
              .onActionCancel(() => {
                this.onCompareEnd();
              })
          )
          .gesture(
            PanGesture({ direction: PanDirection.Horizontal, distance: 1 })
              .onActionStart((event: GestureEvent) => {
                // 注意：fingerX 是屏幕坐标，splitX 是画布局部坐标，不能直接相减比较。
                // 命中层已铺满整幅画布，所以"在照片上横滑"就等于拖分割线，不再做距离判定。
                const g = this.fingerX(event);
                this.dragActive = true;
                this.dragLastX = g;
              })
              .onActionUpdate((event: GestureEvent) => {
                if (this.stageW <= 0 || !this.dragActive) return;
                // 增量法：线跟着手指走了多远就走多远（绝对映射会让"轻碰一下"直接跳过去，太灵敏）。
                const x = this.fingerX(event);
                if (!Number.isFinite(x)) return;
                const dx = x - this.dragLastX;
                this.dragLastX = x;
                this.dragMoved = true;
                this.onSplitRatio(splitFromDrag(this.splitRatio, dx, this.stageW));
              })
              .onActionEnd(() => {
                // 拖动结束后 ArkUI 会补发 click，延时复位标记把那次 click 吞掉。
                this.dragActive = false;
                setTimeout(() => { this.dragMoved = false; }, 300);
              })
              .onActionCancel(() => {
                this.dragActive = false;
                setTimeout(() => { this.dragMoved = false; }, 300);
              })
          )
      }

      // ★ v0.34.7 P0-A：全页**唯一**的「显影中」视觉——注意它是 Stack 的**最后一个**子节点
      //   （所有上层画完才画它），否则分屏中线/圆钮会盖在它上面（2026-11-06 实测：46% 时
      //   「显影中」三个字被白色圆钮压掉一半，看起来就像「文字被另一层压暗」）。
      //   判据与页面锁**同一个** `vm.developingNow`（排队期 + open + render），视觉与锁不可能再错位。
      //   hitTestBehavior 透明：不抢照片区的手势，显影期的「不许动」由页面级的渲染锁负责（FR-102）。
      if (this.vm.developingNow) {
        Column() {
          this.developingOverlay()
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .hitTestBehavior(HitTestMode.Transparent)
      }

    }
    .width('100%')
    .height('100%')
    .clip(true)
    // 记录实测尺寸：分屏的原图裁剪依赖像素宽度（见上面的注释）。
    .onAreaChange((_old: Area, area: Area) => {
      this.stageW = Number(area.width);
      this.stageH = Number(area.height);
    })
    // 整块画布就是全屏热区（不必瞄准角落）；长按 300 ms 看原图（M4-1），两者不冲突。
    .onClick(() => {
      this.onFullscreen();
    })
    .gesture(
      LongPressGesture({ repeat: false, duration: COMPARE_HOLD_MS })
        .onAction(() => {
          this.onCompareStart();
        })
        .onActionEnd(() => {
          this.onCompareEnd();
        })
        .onActionCancel(() => {
          this.onCompareEnd();
        })
    )
    // 底色用 bgBase：和页面同色，Contain 留的边不会变成两块深浅不一的板。
    .backgroundColor(DARK.bgBase)
    .borderRadius(12)
  }
}
