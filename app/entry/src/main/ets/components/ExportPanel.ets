/**
 * 做什么：S5 导出面板（M3）——档位三选一 + 预估 + 导出 JPG 主按钮 + 四态反馈。
 * 依赖谁：viewmodels/EditorVM（exportState/exportPct/exportName/exportError）、theme/tokens。
 * 被谁用：pages/S2Editor 的「导出」Tab。
 * 视觉来源：设计文档 线框稿 S5-a/b/c；样式沿用 PrintPanel 的面板 chrome（顶部 1px、
 *           顶部圆角、底部给悬浮胶囊让位）。
 *
 * 状态都在 VM 里，所以导出中可以切 Tab：进度由 VM 的 exportPct 驱动，回来接着看。
 */
import { common } from '@kit.AbilityKit';
import { promptAction } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { EditorVM, RecipeSnapshot } from '../viewmodels/EditorVM';
import { renderCard, saveCard, systemLanguage } from '../services/cardService';
import { ExportTier, GalleryTarget, galleryAssetTitle, reserveGalleryAsset } from '../services/exportService';
import { shareImage, shareUtdFor } from '../services/shareService';
import { LogService } from '../services/logService';
import { shareActionLabel, shouldPrepareShare } from '../model/exportPolicy';
import { DARK, FONT_FAMILY, FONT_TABULAR, METRICS, RADIUS, SPACE, TYPE } from '../theme/tokens';

/** 面板上的三档；后两档引擎侧都走 `full`（= 会话负片的源分辨率，高像素档再受 min(源, 24MP) 约束）。 */
type ExportChoice = 'share' | 'standard' | 'high';

/**
 * 档位单选项做成独立组件而不是 @Builder：Scroll 里的 @Builder 在 @Local 变化后
 * 偶尔不重绘（真机上点第三档时圆点不跟随），组件参数变化则必然刷新。
 */
@ComponentV2
struct TierRow {
  @Require @Param choice: ExportChoice;
  @Require @Param title: string;
  @Require @Param sub: string;
  @Require @Param active: boolean;
  @Require @Param disabled: boolean;
  /** 置灰时右侧的说明（「设置中开启」或「源图仅 N MP」）。 */
  @Require @Param hint: string;
  @Event onPick: (value: ExportChoice) => void;

  build() {
    Row({ space: SPACE.m }) {
      Stack() {
        if (this.active) {
          Column()
            .width(8)
            .height(8)
            .borderRadius(4)
            .backgroundColor(DARK.accent)
        }
      }
      .width(18)
      .height(18)
      .borderRadius(9)
      .border({ width: 1, color: this.active ? DARK.accentInk : DARK.lineStrong })

      Column({ space: 1 }) {
        Text(this.title)
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.bodySize)
          .fontColor(this.disabled ? DARK.textTertiary : DARK.textPrimary)
        Text(this.sub)
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      if (this.disabled) {
        Text(this.hint)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
      }
    }
    .width('100%')
    .height(44)
    .padding({ left: SPACE.m, right: SPACE.m })
    .alignItems(VerticalAlign.Center)
    .borderRadius(RADIUS.control)
    .border({
      width: 1,
      color: this.active ? DARK.lineStrong : DARK.lineSubtle
    })
    .opacity(this.disabled ? 0.55 : 1)
    .onClick(() => {
      this.onPick(this.choice);
    })
  }
}

@ComponentV2
export struct ExportPanel {
  @Require @Param vm: EditorVM;
  @Local private choice: ExportChoice = 'share';
  /** 24MP 二次确认（S5-c）：展开确认卡，而不是直接开始 25 秒的渲染。 */
  @Local private confirm24: boolean = false;
  /** 参数卡后台生成中：按钮显示「生成中」，避免重复点。 */
  @Local private cardBusy: boolean = false;
  /** 分享按需生成中：按钮显示「准备中…」并禁用，避免重复渲染。 */
  @Local private shareBusy: boolean = false;

  /** 本次导出对应的快照与已生成文件；导出那一刻定死，之后不随参数变化。 */
  private cardSnapshot: RecipeSnapshot | null = null;
  private cardPath: string = '';
  /** 导出代次：切档 / 再导一张后，上一代迟到的卡片结果直接丢弃。 */
  private cardSeq: number = 0;

  private tier(): ExportTier {
    if (this.choice === 'share') return 'preview';
    return this.choice === 'standard' ? 'full' : '24mp';
  }

  private choiceTitle(): string {
    if (this.choice === 'share') return '分享 3400';
    return this.choice === 'standard' ? '标准 原尺寸' : '高像素 24MP';
  }

  private estimate(): string {
    const vm = this.vm;
    // 渲染失败时画布与源图尺寸都还是 0：这时候任何估算都是编的（会显示 3400×3400 / 8.3 s），
    // 宁可说不知道，也不要给一个用户会当真的数字。
    if (vm.sourcePixels <= 0) return '尺寸未知 · 渲染失败后无法估算';
    if (this.choice === 'share') {
      return `≈ ${vm.dimsForLongEdge(vm.shareLongEdge)} · ${this.memoryMb(vm.sharePixels)} 内存 · ` +
        `约 ${this.previewSecs(vm.sharePixels)}`;
    }
    if (this.choice === 'standard') {
      return `≈ 原图 ${vm.sourceMp.toFixed(1)} MP · ${this.memoryMb(vm.sourcePixels)} 内存 · ` +
        `约 ${this.coldSecs(vm.sourcePixels)}（热 ${this.hotSecs(vm.sourcePixels)}）`;
    }
    return `≈ 原图 ${vm.highMp.toFixed(1)} MP · ${this.memoryMb(vm.highPixels)} 内存 · ` +
      `约 ${this.coldSecs(vm.highPixels)}`;
  }

  /** 导出缓冲按 RGBA8 算：像素数 × 4 字节（与档位文案原来的口径一致，12 MP → 48 MB）。 */
  private memoryMb(pixels: number): string {
    return `${((pixels * 4) / 1_000_000).toFixed(1)} MB`;
  }

  /** preview 档冷渲染 ≈ 0.72 s/MP（真机 3400 长边 5.76 s）。 */
  private previewSecs(pixels: number): string {
    return `${((pixels / 1_000_000) * 0.72).toFixed(1)} s`;
  }

  /** 冷渲染 ≈ 1.05 s/MP（真机 12 MP full 档 12.63 s）。 */
  private coldSecs(pixels: number): string {
    return `${((pixels / 1_000_000) * 1.05).toFixed(1)} s`;
  }

  /** 重印 ≈ 0.117 s/MP（真机 12 MP 热档 1.4 s）。 */
  private hotSecs(pixels: number): string {
    return `${((pixels / 1_000_000) * 0.117).toFixed(1)} s`;
  }

  /** 高像素档不可用时的原因：源图不够大是硬限制，优先于设置开关。 */
  private highHint(): string {
    if (!this.vm.highAvailable) {
      return this.vm.sourcePixels > 0 ? `源图仅 ${this.vm.sourceMp.toFixed(1)} MP` : '尺寸未知';
    }
    return '设置中开启';
  }

  /** S5-c 的失败文案：显存类错误按计划退回 3400 长边，其余原样显示。 */
  private failureText(): string {
    const raw = this.vm.exportError;
    if (raw.length === 0) return '导出失败';
    const low = raw.toLowerCase();
    if (low.indexOf('device_lost') >= 0 || low.indexOf('memory') >= 0 ||
      raw.indexOf('显存') >= 0 || raw.indexOf('内存') >= 0) {
      return '显存不足，已退回 3400 长边';
    }
    return raw;
  }

  private canOpen(): boolean {
    return this.vm.exportPath.indexOf('file://') === 0;
  }

  private pick(choice: ExportChoice): void {
    if (this.vm.exportState === 'running') return;
    if (choice === 'high' && !this.vm.allow24mp) {
      promptAction.showToast({ message: '在「设置 → 允许高像素处理（24MP）」中开启' });
      return;
    }
    if (choice === 'high' && !this.vm.highAvailable) {
      promptAction.showToast({ message: `源图仅 ${this.vm.sourceMp.toFixed(1)} MP，导出就是原尺寸` });
      return;
    }
    this.choice = choice;
    this.confirm24 = false;
    if (this.vm.exportState === 'done' || this.vm.exportState === 'failed' ||
      this.vm.exportState === 'canceled') {
      this.vm.resetExportState();
      this.clearCard();
    }
  }

  /**
   * 导出前先把图库资产建出来（R-01）：`SaveButton` 的临时授权只覆盖点击那一小段时间，
   * 而一档渲染要几秒到十几秒，所以顺序必须是「点击 → 建资产 + 开 fd → 渲染 → 写 fd」。
   * 授权拿不到（createAsset 报 201/13900012）时 `gallery` 为 null，服务层自动落 filesDir。
   */
  private async runExport(): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    const logPath = this.vm.logPath.length > 0
      ? this.vm.logPath : `${context.filesDir}/latent.log`;
    this.clearCard();
    const seq = this.cardSeq;
    const gallery: GalleryTarget | null = await reserveGalleryAsset(
      context, galleryAssetTitle(this.vm.film.id), logPath);
    if (gallery === null) {
      promptAction.showToast({ message: '图库不可用，保存时由你选择位置' });
    }
    await this.vm.exportJpeg(this.tier(), gallery);
    await this.afterExport(seq);
  }

  /**
   * 导出成功后拍一份快照（供「存参数卡」手动分享）。参数卡的自动落盘已经收进
   * `EditorVM.exportJpeg`（所有导出入口共用），这里不再生成第二份。
   */
  private async afterExport(seq: number): Promise<void> {
    if (seq !== this.cardSeq || this.vm.exportState !== 'done') return;
    this.cardSnapshot = this.vm.snapshotRecipe();
  }

  private clearCard(): void {
    this.cardSeq++;
    this.cardPath = '';
    this.cardSnapshot = null;
    this.cardBusy = false;
  }

  private async generateCard(snapshot: RecipeSnapshot): Promise<string> {
    const pixelMap = await renderCard(snapshot, systemLanguage());
    try {
      const saved = await saveCard(pixelMap, `潜影-card-${snapshot.date}-${Date.now()}.jpg`);
      if (saved.outcome === 'canceled') {
        promptAction.showToast({ message: '已取消保存' });
        return '';
      }
      if (saved.outcome === 'failed') {
        promptAction.showToast({ message: '参数卡保存失败' });
        return '';
      }
      promptAction.showToast({ message: '参数卡已由你选择位置保存' });
      return saved.uri;
    } finally {
      await pixelMap.release();
    }
  }

  /** 「存参数卡」：有缓存就复用，否则用本次导出的快照现生成，然后走系统分享。 */
  private async saveCardAndShare(): Promise<void> {
    if (this.cardBusy) return;
    const seq = this.cardSeq;
    let path = this.cardPath;
    if (path.length === 0) {
      let snapshot = this.cardSnapshot;
      if (snapshot === null) {
        snapshot = this.vm.snapshotRecipe();
        this.cardSnapshot = snapshot;
      }
      this.cardBusy = true;
      try {
        path = await this.generateCard(snapshot);
        if (seq !== this.cardSeq) return;
        this.cardPath = path;
      } catch (error) {
        hilog.warn(0xA100, 'LatentCard', 'manual card failed %{public}s', `${error}`);
        promptAction.showToast({ message: '参数卡生成失败' });
        return;
      } finally {
        if (seq === this.cardSeq) this.cardBusy = false;
      }
    }
    if (path.length === 0) return;
    const context = getContext(this) as common.UIAbilityContext;
    shareImage(context, path, '潜影 参数卡').catch((error: Error) => {
      promptAction.showToast({ message: `分享失败：${error.message}` });
    });
  }

  private startExport(): void {
    if (this.vm.exportState === 'running') return;
    if (this.choice === 'high' && !this.confirm24) {
      this.confirm24 = true;
      return;
    }
    this.confirm24 = false;
    this.runExport();
  }

  private retry(): void {
    // 显存类失败按 S5-c 承诺自动退回 3400；其他错误在原档位重试。
    if (this.failureText() === '显存不足，已退回 3400 长边') this.choice = 'share';
    this.vm.resetExportState();
    // 重试也是一次「保存到图库」：只有 SaveButton 的点击能拿到临时授权，
    // 所以这里不直接导出，而是把用户引回那个安全控件。
    promptAction.showToast({ message: '点「保存到相册」重试' });
  }

  /**
   * 分享当前成片。已有 uri（导出成功回填的图库/picker uri）就直接分享；
   * 没有时（还没导出、导出被取消、或导出格式没回填）按需渲染一份 3400 长边 JPEG
   * 落到 `cacheDir/share`，再拉起系统分享。
   * 取消/失败的处理都在 shareService 里：取消静默返回 false，真失败才 toast。
   */
  private async shareCurrent(): Promise<void> {
    if (this.shareBusy) return;
    if (this.vm.exportState === 'running') {
      promptAction.showToast({ message: '正在导出，完成后即可分享' });
      return;
    }
    let uri = this.vm.shareUri;
    let name = this.vm.shareName;
    if (shouldPrepareShare(uri, this.vm.exportState)) {
      this.shareBusy = true;
      try {
        const prepared = await this.vm.prepareShareJpeg();
        if (!prepared.ok) {
          promptAction.showToast({ message: `分享准备失败：${prepared.reason}` });
          return;
        }
        uri = prepared.uri;
        name = prepared.name;
        // M1：回填到 VM，否则 shouldPrepareShare() 永远为真 —— 每点一次分享都重渲 3400px。
        this.vm.shareUri = prepared.uri;
        this.vm.shareName = prepared.name;
      } catch (error) {
        promptAction.showToast({ message: `分享准备失败：${error}` });
        return;
      } finally {
        this.shareBusy = false;
      }
    }
    if (uri.length === 0) {
      promptAction.showToast({ message: '分享文件不可用，请重新导出' });
      return;
    }
    const context = getContext(this) as common.UIAbilityContext;
    // 不同导出的 MIME 不同：JPG / 16bit TIFF / .cube（见 shareUtdFor 的注释）。
    await shareImage(context, uri, name, shareUtdFor(name));
    LogService.append(this.vm.logPath, 'share', `share requested uri=${uri}`);
  }

  /** 结果区的分享药丸：按需生成中显示「准备中…」并禁用。 */
  @Builder
  sharePill() {
    Text(shareActionLabel(this.shareBusy))
      .fontSize(TYPE.captionSize)
      .fontColor(this.shareBusy ? DARK.textTertiary : DARK.textSecondary)
      .height(36)
      .padding({ left: SPACE.l, right: SPACE.l })
      .borderRadius(RADIUS.control)
      .border({ width: 1, color: DARK.lineSubtle })
      .textAlign(TextAlign.Center)
      .enabled(!this.shareBusy)
      .opacity(this.shareBusy ? 0.55 : 1)
      .responseRegion({ x: 0, y: -4, width: '100%', height: 44 })
      .onClick(() => {
        this.shareCurrent();
      })
  }

  /**
   * 导出前也能看到的分享入口：与「保存到相册」上下并列。
   * 没有现成成片时点它会按需渲染一份 3400 JPEG（不弹保存选择器）。
   */
  @Builder
  shareRow() {
    Text(shareActionLabel(this.shareBusy))
      .fontFamily(FONT_FAMILY)
      .fontSize(TYPE.bodySize)
      .fontColor(DARK.accentInk)
      .height(METRICS.touchMin)
      .width('100%')
      .textAlign(TextAlign.Center)
      .borderRadius(RADIUS.control)
      .border({ width: 1, color: DARK.accentInk })
      .backgroundColor(DARK.accentGhost)
      .enabled(!this.shareBusy)
      .opacity(this.shareBusy ? 0.55 : 1)
      .onClick(() => {
        this.shareCurrent();
      })
  }

  private openFile(): void {
    if (!this.canOpen()) {
      promptAction.showToast({ message: this.vm.exportPath });
      return;
    }
    const context = getContext(this) as common.UIAbilityContext;
    context.startAbility({
      action: 'ohos.want.action.viewData',
      uri: this.vm.exportPath,
      type: 'image/jpeg'
    }).catch(() => {
      promptAction.showToast({ message: this.vm.exportPath });
    });
  }

  /**
   * 主按钮：必须是 SaveButton（安全控件），点击才带一次性临时授权。
   * 这是「不弹文件选择框、不申请 WRITE_IMAGEVIDEO」的唯一合法路径。
   * 安全控件只支持 borderWidth/borderColor（没有 border），也没有 margin，所以外垫一层 Column。
   */
  @Builder
  saveButton(label: SaveDescription) {
    Column() {
      SaveButton({ icon: SaveIconStyle.FULL_FILLED, text: label, buttonType: ButtonType.Normal })
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.bodySize)
        .fontColor(DARK.accentInk)
        .backgroundColor(DARK.accentGhost)
        .borderRadius(RADIUS.control)
        .borderWidth(1)
        .borderColor(DARK.accentInk)
        .height(METRICS.touchMin)
        .width('100%')
        .onClick((event: ClickEvent, result: SaveButtonOnClickResult) => {
          if (result !== SaveButtonOnClickResult.SUCCESS) {
            promptAction.showToast({ message: '保存授权失败，请重试' });
            return;
          }
          this.startExport();
        })
    }
    .width('100%')
    .margin({ top: 6, bottom: 6 })
  }

  @Builder
  confirmCard() {
    Column({ space: SPACE.s }) {
      Text('高像素导出')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.bodySize)
        .fontColor(DARK.textPrimary)
      Text(`峰值内存约 ${(2.71 * this.vm.highMp / 24).toFixed(1)} GB，设备需 ≥ ` +
        `${(3.2 * this.vm.highMp / 24).toFixed(1)} GB 可用；预计 ${this.coldSecs(this.vm.highPixels)}。` +
        '失败会退回 3400 长边。')
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textSecondary)
        .lineHeight(18)
      Row({ space: SPACE.s }) {
        Text('取消')
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.textSecondary)
          .height(36)
          .padding({ left: SPACE.l, right: SPACE.l })
          .borderRadius(RADIUS.control)
          .border({ width: 1, color: DARK.lineSubtle })
          .textAlign(TextAlign.Center)
          .responseRegion({ x: 0, y: -4, width: '100%', height: 44 })
          .onClick(() => {
            this.confirm24 = false;
            this.choice = 'share';
          })
        Blank()
        // 「仍要导出」同样是保存动作，也走 SaveButton：否则拿不到临时授权。
        SaveButton({ icon: SaveIconStyle.LINES, text: SaveDescription.SAVE, buttonType: ButtonType.Normal })
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.accentInk)
          .backgroundColor(Color.Transparent)
          .borderRadius(RADIUS.control)
          .borderWidth(1)
          .borderColor(DARK.accentInk)
          .height(44)
          .onClick((event: ClickEvent, result: SaveButtonOnClickResult) => {
            if (result !== SaveButtonOnClickResult.SUCCESS) {
              promptAction.showToast({ message: '保存授权失败，请重试' });
              return;
            }
            this.startExport();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding(SPACE.m)
    .alignItems(HorizontalAlign.Start)
    .backgroundColor(DARK.bgRaised)
    .borderRadius(RADIUS.card)
    .border({ width: 1, color: DARK.lineStrong })
  }

  /** O1 的进度条样式：32dp 内联条 + 阶段 + 百分比 + 可离开提示。 */
  @Builder
  runningBlock() {
    Column({ space: SPACE.s }) {
      Row() {
        Text(`⟳ 正在导出 · ${this.choiceTitle()}`)
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.textPrimary)
        Blank()
        Text(this.vm.exportPct > 0 ? `${this.vm.exportPct}%` : '准备中')
          .fontFamily(FONT_FAMILY)
          .fontFeature(FONT_TABULAR)
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.accentInk)
      }
      .width('100%')

      Stack({ alignContent: Alignment.Start }) {
        Row()
          .width('100%')
          .height(3)
          .borderRadius(2)
          .backgroundColor(DARK.lineSubtle)
        Row()
          .width(`${this.vm.exportPct}%`)
          .height(3)
          .borderRadius(2)
          .backgroundColor(DARK.accent)
      }
      .width('100%')
      .height(3)

      Row() {
        Text('可离开本页，导出继续')
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
        Blank()
        Text(this.estimate())
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
      }
      .width('100%')
    }
    .width('100%')
    .padding(SPACE.m)
    .borderRadius(RADIUS.control)
    .border({ width: 1, color: DARK.lineSubtle })
  }

  /** 图库路径只用于内部日志；界面上一律说「相册」。 */
  private savedToGallery(): boolean {
    return this.vm.exportVia.indexOf('gallery') === 0;
  }

  @Builder
  canceledBlock() {
    Column({ space: 4 }) {
      Text('已取消保存')
        .fontSize(TYPE.captionSize)
        .fontColor(DARK.textSecondary)
        .width('100%')
      Text('重新导出')
        .fontSize(TYPE.captionSize)
        .fontColor(DARK.accentInk)
        .height(36)
        .padding({ left: SPACE.l, right: SPACE.l })
        .borderRadius(RADIUS.control)
        .border({ width: 1, color: DARK.accentInk })
        .textAlign(TextAlign.Center)
        .responseRegion({ x: 0, y: -4, width: '100%', height: 44 })
        .onClick(() => {
          this.vm.resetExportState();
          this.clearCard();
        })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  doneBlock() {
    Column({ space: 4 }) {
      Row() {
        Text(this.savedToGallery() ? '已保存到相册' : '已由你选择位置保存')
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.textSecondary)
        Blank()
        Text(`${(this.vm.exportBytes / 1024).toFixed(1)} KB · ${Math.round(this.vm.exportMs)} ms`)
          .fontFamily(FONT_FAMILY)
          .fontFeature(FONT_TABULAR)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      // 图库路径对用户无意义（R-01）：存进相册后只留文件名，不显示 uri/路径。
      Text(this.vm.exportName)
        .fontFamily(FONT_FAMILY)
        .fontFeature(FONT_TABULAR)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textPrimary)
        .width('100%')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      // 只有调试兜底（落 filesDir）时才把路径露出来，方便 hdc 取回。
      if (!this.savedToGallery()) {
        Text(this.vm.exportPath)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
          .width('100%')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }

      Row({ space: SPACE.s }) {
        if (!this.savedToGallery()) {
          Text('打开所在位置')
            .fontSize(TYPE.captionSize)
            .fontColor(this.canOpen() ? DARK.accentInk : DARK.textTertiary)
            .height(36)
            .padding({ left: SPACE.l, right: SPACE.l })
            .borderRadius(RADIUS.control)
            .border({ width: 1, color: this.canOpen() ? DARK.accentInk : DARK.lineSubtle })
            .textAlign(TextAlign.Center)
            .enabled(this.canOpen())
            .responseRegion({ x: 0, y: -4, width: '100%', height: 44 })
            .onClick(() => {
              this.openFile();
            })
        }
        this.sharePill()
        Text(this.cardBusy ? '生成中' : '存参数卡')
          .fontSize(TYPE.captionSize)
          .fontColor(this.cardBusy ? DARK.textTertiary : DARK.textSecondary)
          .height(36)
          .padding({ left: SPACE.l, right: SPACE.l })
          .borderRadius(RADIUS.control)
          .border({ width: 1, color: DARK.lineSubtle })
          .textAlign(TextAlign.Center)
          .enabled(!this.cardBusy)
          .opacity(this.cardBusy ? 0.55 : 1)
          .responseRegion({ x: 0, y: -4, width: '100%', height: 44 })
          .onClick(() => {
            this.saveCardAndShare();
          })
        Text('再导一张')
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.textSecondary)
          .height(36)
          .padding({ left: SPACE.l, right: SPACE.l })
          .borderRadius(RADIUS.control)
          .border({ width: 1, color: DARK.lineSubtle })
          .textAlign(TextAlign.Center)
          .responseRegion({ x: 0, y: -4, width: '100%', height: 44 })
          .onClick(() => {
            this.vm.resetExportState();
            this.clearCard();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding(SPACE.m)
    .alignItems(HorizontalAlign.Start)
    .borderRadius(RADIUS.control)
    .border({ width: 1, color: DARK.lineStrong })
  }

  @Builder
  failedBlock() {
    Column({ space: SPACE.s }) {
      Text(this.failureText())
        .fontSize(TYPE.captionSize)
        .fontColor(DARK.warnText)
        .width('100%')
      Row({ space: SPACE.s }) {
        Text('重试')
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.accentInk)
          .height(36)
          .padding({ left: SPACE.xl, right: SPACE.xl })
          .borderRadius(RADIUS.control)
          .border({ width: 1, color: DARK.accentInk })
          .textAlign(TextAlign.Center)
          .responseRegion({ x: 0, y: -4, width: '100%', height: 44 })
          .onClick(() => {
            this.retry();
          })
        Text(this.vm.exportError)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
          .layoutWeight(1)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding(SPACE.m)
    .alignItems(HorizontalAlign.Start)
    .borderRadius(RADIUS.control)
    .border({ width: 1, color: DARK.warn })
  }

  build() {
    Column() {
      Row({ space: SPACE.s }) {
        Text('导出')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.sectionSize)
          .fontColor(DARK.textPrimary)
        Text(' · JPEG')
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
        Blank()
        Text('q95 · sRGB')
          .fontFamily(FONT_FAMILY)
          .fontFeature(FONT_TABULAR)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textSecondary)
      }
      .width('100%')
      .height(44)
      .alignItems(VerticalAlign.Center)

      // 预估行跟着档位走，固定在标题下：主按钮不能被它挤出屏幕。
      Text(this.estimate() + (this.vm.mock ? ' · 估算' : ''))
        .fontFamily(FONT_FAMILY)
        .fontFeature(FONT_TABULAR)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textTertiary)
        .width('100%')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .margin({ bottom: 6 })

      Column({ space: 5 }) {
        TierRow({
          choice: 'share',
          title: '分享 3400',
          sub: '长边 3400 · 最快，适合发出去',
          active: this.choice === 'share',
          disabled: false,
          hint: '',
          onPick: (value: ExportChoice) => this.pick(value)
        })
        TierRow({
          choice: 'standard',
          title: '标准 原尺寸',
          sub: this.vm.sourcePixels > 0 ? `源分辨率 · ${this.vm.sourceMp.toFixed(1)} MP` : '源分辨率 · 未知',
          active: this.choice === 'standard',
          disabled: false,
          hint: '',
          onPick: (value: ExportChoice) => this.pick(value)
        })
        TierRow({
          choice: 'high',
          title: '高像素 24MP',
          sub: this.vm.sourcePixels > 0 ? `源 ${this.vm.highMp.toFixed(1)} MP · 慢，慎用` : '慢，慎用',
          active: this.choice === 'high',
          disabled: !this.vm.allow24mp || !this.vm.highAvailable,
          hint: this.highHint(),
          onPick: (value: ExportChoice) => this.pick(value)
        })
      }
      .width('100%')
      .padding({ bottom: SPACE.s })

      // 动作区跟在档位后面，统一由外层 Scroll 滚动。
      if (this.confirm24) {
        this.confirmCard()
      } else if (this.vm.exportState === 'running') {
        this.runningBlock()
      } else if (this.vm.exportState === 'done') {
        this.doneBlock()
      } else if (this.vm.exportState === 'canceled') {
        this.canceledBlock()
      } else if (this.vm.exportState === 'failed') {
        this.failedBlock()
      } else {
        this.saveButton(SaveDescription.SAVE_TO_GALLERY)
        this.shareRow()
      }
    }
    .width('100%')
    // 外层 Scroll 统一负责滚动与底部避让（S2Editor），这里只画面板 chrome。
    .padding({ left: SPACE.pageH, right: SPACE.pageH })
    .backgroundColor(DARK.bgSurface)
    .borderRadius({ topLeft: RADIUS.sheetTop, topRight: RADIUS.sheetTop })
    .border({ width: { top: 1 }, color: { top: DARK.lineStrong } })
    .clip(true)
  }
}
