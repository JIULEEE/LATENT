/**
 * 做什么：S2 编辑器右上角导出下拉菜单（ExportDropSheet）、全屏导出进度遮罩（ExportProgressOverlay）
 *         以及跨下拉/进度层共享的导出编排状态（ExportFlowState）。
 * 依赖谁：viewmodels/EditorVM、services/exportService、services/shareService、
 *         services/logService、model/exportPolicy、theme/tokens、theme/layout。
 * 被谁用：pages/S2Editor.ets（exportDrop / exportOverlay）。
 */
import { promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { EditorVM } from '../viewmodels/EditorVM';
import {
  DiTagMode,
  ExportTier,
  GalleryTarget,
  abandonGalleryAsset,
  cleanupPendingAssets,
  galleryAssetTitle,
  loadDiTagging,
  reserveGalleryAsset,
  saveDiTagging
} from '../services/exportService';
import { LogService } from '../services/logService';
import { shareImage, shareUtdFor } from '../services/shareService';
import { shouldPrepareShare } from '../model/exportPolicy';
import { PILL } from '../theme/layout';
import { DARK, FONT_FAMILY, FONT_TABULAR, RADIUS, SPACE, TYPE } from '../theme/tokens';

/**
 * v0.34.5 / FR-103：「TIFF 色彩标签」两行。副标题就是判据（共 12 字内）——
 * 线性给调色软件，显示参考给看图软件。
 */
export interface DiTagRow {
  mode: DiTagMode;
  title: string;
  sub: string;
}

export const DI_TAG_ROWS: DiTagRow[] = [
  { mode: 'linear', title: '线性', sub: '给调色软件' },
  { mode: 'display', title: '显示参考', sub: '给看图软件' }
];

const PILL_H = PILL.height;
const PILL_R = PILL.radius;
const PILL_FONT = PILL.fontSize;
const PILL_PAD = PILL.padH;

function pillLineOff(): string { return DARK.lineStrong; }
function pillTextOff(): string { return DARK.textSecondary; }
function pillFillOff(): string { return DARK.wash; }

/**
 * 跨导出下拉菜单与全屏导出进度遮罩共享的导出编排状态与定时器。
 * 下拉在 `exportMenu = false` 时即刻卸载，而异步导出 + 秒表跨过整个过程，因此状态挂在此对象上。
 */
@ObservedV2
export class ExportFlowState {
  @Trace exportMode: number = 0;
  /** v0.34.5 / FR-103：16bit TIFF 的色彩标签（默认线性）。 */
  @Trace diTagging: DiTagMode = 'linear';
  /** v0.56.6：用户在遮罩上按了「取消」——回来后不再弹「已取消保存」。 */
  @Trace exportCanceledByUser: boolean = false;
  @Trace exportElapsed: number = 0;

  /** MA-1：分享按钮的同步闸门（非状态，不参与绘制）。 */
  private shareBusy: boolean = false;
  /** v0.57.1：导出轮次。旧轮的 finally 只能收自己那轮的遮罩，不能拆掉新导出的。 */
  private exportRunId: number = 0;
  private exportTimer: number = -1;

  init(context: common.UIAbilityContext): void {
    this.diTagging = loadDiTagging(context);
  }

  dispose(onExportingChange?: (v: boolean) => void): void {
    this.endExportClock(onExportingChange);
  }

  exportModes(): string[] {
    // 后三项是 v0.17.0 / FR-15 / G7 的数字中间片与 LUT：不走图库（见 runDIExport）。
    return ['分享 · 3400 长边', '原尺寸 · 最多 12 MP', '高像素 · 24 MP',
      `16bit TIFF（${this.diTagging === 'display' ? '显示参考' : '线性'}，无 ICC）`,
      'DNG（线性，16bit）',
      '3D LUT（.cube, 33³）'];
  }

  /** 前三项是 JPG 档位；>=3 是 FR-15 的 DI / LUT 导出。 */
  diMode(): boolean {
    return this.exportMode >= 3;
  }

  exportTier(): ExportTier {
    return this.exportMode === 0 ? 'preview' : (this.exportMode === 1 ? 'full' : '24mp');
  }

  exportLabel(): string {
    return this.exportModes()[this.exportMode];
  }

  /** v0.34.5 / FR-103：点选色彩标签 → 记内存 + 写 `di_tagging`（下次导出/重启都生效）。 */
  pickDiTagging(context: common.UIAbilityContext, mode: DiTagMode): void {
    this.diTagging = mode;
    saveDiTagging(context, mode);
  }

  beginExportClock(onExportingChange: (v: boolean) => void): number {
    const run = ++this.exportRunId;
    onExportingChange(true);
    this.exportElapsed = 0;
    if (this.exportTimer >= 0) clearInterval(this.exportTimer);
    this.exportTimer = setInterval(() => { this.exportElapsed = this.exportElapsed + 1; }, 1000);
    return run;
  }

  endExportClock(onExportingChange?: (v: boolean) => void, run: number = 0): void {
    if (run !== 0 && run !== this.exportRunId) return;
    if (this.exportTimer >= 0) { clearInterval(this.exportTimer); this.exportTimer = -1; }
    if (onExportingChange !== undefined) onExportingChange(false);
  }

  /**
   * 保存到图库：**必须在 SaveButton 的点击回调里**建资产 + 开 fd（临时授权只覆盖那一小段时间），
   * 之后再跑几秒到十几秒的渲染。顺序反了就拿不到授权、最后什么都没存。
   */
  async runExportMode(
    context: common.UIAbilityContext,
    vm: EditorVM,
    exporting: boolean,
    onExportMenuChange: (v: boolean) => void,
    onExportingChange: (v: boolean) => void
  ): Promise<void> {
    if (this.diMode()) {
      await this.runDIExport(context, vm, exporting, onExportMenuChange, onExportingChange);
      return;
    }
    if (exporting || vm.exportState === 'running') return;
    if (vm.isExportJobBusy()) {
      promptAction.showToast({ message: '上一次导出正在收尾，请稍候' });
      return;
    }
    onExportingChange(true);   // 抢在 await 之前占坑：否则双击时两次调用都能通过守卫
    this.exportCanceledByUser = false;
    const tier = this.exportTier();
    const logPath = vm.logPath.length > 0 ? vm.logPath : `${context.filesDir}/latent.log`;
    onExportMenuChange(false);
    // 此刻正处在 SaveButton 带来的临时授权窗口里，是唯一能删掉「上次失败留下的空条目」的时机。
    await cleanupPendingAssets(context, logPath).catch(() => {});
    if (this.exportCanceledByUser) return;
    const run = this.beginExportClock(onExportingChange);
    try {
      const gallery: GalleryTarget | null = await reserveGalleryAsset(
        context, galleryAssetTitle(vm.film.id), logPath);
      if (gallery === null) {
        promptAction.showToast({ message: '图库不可用，保存时由你选择位置' });
      }
      if (this.exportCanceledByUser) {
        if (gallery !== null) await abandonGalleryAsset(context, gallery, logPath);
        return;
      }
      await vm.exportJpeg(tier, gallery);
      if (vm.exportState === 'done') {
        const inGallery: boolean = vm.exportVia === 'gallery';
        promptAction.showToast({
          message: inGallery ? `已保存到相册 · ${vm.exportName}` : `已由你选择位置保存 · ${vm.exportName}`
        });
      } else if (vm.exportState === 'canceled') {
        if (!this.exportCanceledByUser) promptAction.showToast({ message: '已取消保存' });
      } else if (vm.exportState === 'failed') {
        promptAction.showToast({ message: `导出失败：${vm.exportError}` });
      }
    } finally {
      this.endExportClock(onExportingChange, run);
    }
  }

  /**
   * FR-15：导出 16bit TIFF / DNG / 3D LUT（不走图库，staging 后走保存选择器）。
   */
  async runDIExport(
    context: common.UIAbilityContext,
    vm: EditorVM,
    exporting: boolean,
    onExportMenuChange: (v: boolean) => void,
    onExportingChange: (v: boolean) => void
  ): Promise<void> {
    if (exporting || vm.exportState === 'running') return;
    if (vm.isExportJobBusy()) {
      promptAction.showToast({ message: '上一次导出正在收尾，请稍候' });
      return;
    }
    onExportingChange(true);
    this.exportCanceledByUser = false;
    const logPath = vm.logPath.length > 0 ? vm.logPath : `${context.filesDir}/latent.log`;
    onExportMenuChange(false);
    const run = this.beginExportClock(onExportingChange);
    try {
      if (this.exportMode === 3) {
        await vm.exportDI();
      } else if (this.exportMode === 4) {
        await vm.exportDNG();
      } else {
        await vm.exportLUT();
      }
      if (vm.exportState === 'done') {
        if (this.exportMode === 3) {
          promptAction.showToast({
            message: vm.exportVia === 'gallery'
              ? `已保存到相册 · ${vm.exportName}`
              : `已由你选择位置保存 · ${vm.exportName}`
          });
        } else {
          promptAction.showToast({ message: `已由你选择位置保存 · ${vm.exportName}` });
        }
        LogService.append(logPath, 'export',
          `DI/LUT saved mode=${this.exportMode} via=${vm.exportVia} ` +
          `path=${vm.exportPath.length > 0 ? vm.exportPath : '-'} ` +
          `uri=${vm.shareUri.length > 0 ? vm.shareUri : '-'}`);
      } else if (vm.exportState === 'canceled') {
        if (!this.exportCanceledByUser) promptAction.showToast({ message: '已取消保存' });
      } else if (vm.exportState === 'failed') {
        promptAction.showToast({ message: `导出失败：${vm.exportError}` });
      }
    } finally {
      this.endExportClock(onExportingChange, run);
    }
  }

  /**
   * v0.56.6：导出遮罩上的「取消」。即刻收遮罩；在途任务由 `exportSeq` 守卫作废。
   */
  cancelExportNow(vm: EditorVM, exporting: boolean, onExportingChange: (v: boolean) => void): void {
    if (!exporting) return;
    this.exportCanceledByUser = true;
    vm.cancelExport();
    const run = this.exportRunId;
    this.endExportClock(onExportingChange, run);
    this.exportRunId++;   // 作废这一轮 run：旧 run 的 finally 不得再收新导出的遮罩
  }

  /**
   * MA-1：分享必须用当前画面。先走 `prepareShareJpeg()`。
   */
  async shareFromMenu(context: common.UIAbilityContext, vm: EditorVM): Promise<void> {
    if (this.shareBusy) return;
    this.shareBusy = true;
    try {
      let uri = vm.shareUri;
      let name = vm.shareName;
      if (shouldPrepareShare(uri, vm.exportState)) {
        const prepared = await vm.prepareShareJpeg();
        if (!prepared.ok) {
          promptAction.showToast({ message: `分享准备失败：${prepared.reason}` });
          return;
        }
        uri = prepared.uri;
        name = prepared.name;
        vm.shareUri = prepared.uri;
        vm.shareName = prepared.name;
      }
      if (uri.length === 0) {
        promptAction.showToast({ message: '分享文件不可用，请重新导出' });
        return;
      }
      await shareImage(context, uri, name, shareUtdFor(name));
      LogService.append(vm.logPath, 'share', `share requested uri=${uri}`);
    } catch (error) {
      promptAction.showToast({ message: `分享失败：${error}` });
    } finally {
      this.shareBusy = false;
    }
  }
}

/**
 * 右上角导出下拉菜单。
 */
@ComponentV2
export struct ExportDropSheet {
  @Require @Param vm: EditorVM;
  @Require @Param flow: ExportFlowState;
  @Require @Param exporting: boolean;
  @Event onExportMenuChange: (v: boolean) => void = () => {};
  @Event onExportingChange: (v: boolean) => void = () => {};
  @Event tapAllowed: (key: string) => boolean = () => true;

  /** 导出下拉里的分享入口：与「保存」并列，走 prepareShareJpeg（无成片时按需渲染）。 */
  @Builder
  shareDropRow() {
    Text('分享当前成片')
      .fontFamily(FONT_FAMILY)
      .fontSize(TYPE.captionSize)
      .fontColor(DARK.accentInk)
      .height(44)
      .width('100%')
      .textAlign(TextAlign.Center)
      .borderRadius(RADIUS.control)
      .border({ width: 1, color: DARK.accentInk })
      .margin({ top: SPACE.s })
      .onClick(() => {
        const context = getContext(this) as common.UIAbilityContext;
        this.flow.shareFromMenu(context, this.vm);
      })
  }

  build() {
    Column() {
      Text('导出')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textTertiary)
        .width('100%')
        .margin({ bottom: SPACE.xs })

      ForEach(this.flow.exportModes(), (mode: string, index: number) => {
        Row({ space: SPACE.s }) {
          Column()
            .width(8)
            .height(8)
            .borderRadius(4)
            .backgroundColor(this.flow.exportMode === index ? DARK.accent : DARK.lineStrong)
          Text(mode)
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.captionSize)
            .fontColor(DARK.textPrimary)
            .layoutWeight(1)
        }
        .width('100%')
        .height(36)
        .responseRegion({ x: 0, y: -4, width: '100%', height: 44 })
        .onClick(() => {
          if (!this.tapAllowed(`exportMode:${index}`)) return;
          this.flow.exportMode = index;
        })
      }, (mode: string) => mode)

      // v0.34.5 / FR-103：16bit TIFF 的色彩标签。只在选到 TIFF 时出现。
      if (this.flow.exportMode === 3) {
        Text('TIFF 色彩标签')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
          .width('100%')
          .margin({ top: SPACE.s, bottom: SPACE.xs })

        ForEach(DI_TAG_ROWS, (row: DiTagRow) => {
          Row({ space: SPACE.s }) {
            Column()
              .width(8)
              .height(8)
              .borderRadius(4)
              .backgroundColor(this.flow.diTagging === row.mode ? DARK.accent : DARK.lineStrong)
            Column({ space: 1 }) {
              Text(row.title)
                .fontFamily(FONT_FAMILY)
                .fontSize(TYPE.captionSize)
                .fontColor(DARK.textPrimary)
              Text(row.sub)
                .fontSize(TYPE.microSize)
                .fontColor(DARK.textTertiary)
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
          .height(40)
          .responseRegion({ x: 0, y: -2, width: '100%', height: 44 })
          .onClick(() => {
            if (!this.tapAllowed(`diTag:${row.mode}`)) return;
            this.flow.pickDiTagging(getContext(this) as common.UIAbilityContext, row.mode);
          })
        }, (row: DiTagRow) => row.mode)
      }

      // 前三档是图库导出，必须是 SaveButton：只有安全控件的点击能拿到一次性临时授权。
      if (this.flow.diMode()) {
        Button(this.flow.exportMode === 3 ? '导出 16bit TIFF'
          : (this.flow.exportMode === 4 ? '导出线性 DNG' : '导出 .cube'))
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.onAccent)
          .backgroundColor(DARK.accent)
          .borderRadius(RADIUS.control)
          .height(40)
          .width('100%')
          .margin({ top: SPACE.s })
          .responseRegion({ x: 0, y: -2, width: '100%', height: 44 })
          .onClick(() => {
            if (!this.tapAllowed('export:di')) return;
            const context = getContext(this) as common.UIAbilityContext;
            this.flow.runDIExport(
              context,
              this.vm,
              this.exporting,
              (v: boolean) => this.onExportMenuChange(v),
              (v: boolean) => this.onExportingChange(v)
            );
          })
      } else {
        Column() {
          SaveButton({ icon: SaveIconStyle.FULL_FILLED, text: SaveDescription.SAVE, buttonType: ButtonType.Normal })
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.captionSize)
            .fontColor(DARK.onAccent)
            .backgroundColor(DARK.accent)
            .borderRadius(RADIUS.control)
            .height(44)
            .width('100%')
            .onClick((event: ClickEvent, result: SaveButtonOnClickResult) => {
              if (result !== SaveButtonOnClickResult.SUCCESS) {
                promptAction.showToast({ message: '保存授权失败，请重试' });
                return;
              }
              if (!this.tapAllowed('export:save')) return;
              const context = getContext(this) as common.UIAbilityContext;
              this.flow.runExportMode(
                context,
                this.vm,
                this.exporting,
                (v: boolean) => this.onExportMenuChange(v),
                (v: boolean) => this.onExportingChange(v)
              );
            })
        }
        .width('100%')
        .margin({ top: SPACE.s })
      }
      if (!this.flow.diMode()) {
        this.shareDropRow()
      }
    }
    .width(300)
    .padding(SPACE.m)
    .borderRadius(RADIUS.card)
    .backgroundColor(DARK.bgRaised)
    .border({ width: 1, color: DARK.lineStrong })
    .margin({ top: 62, right: SPACE.pageH })
  }
}

/**
 * 导出进度层：整屏遮罩 + 卡片，`onClick` 空实现用来吞掉点击（导出期间不许操作）。
 */
@ComponentV2
export struct ExportProgressOverlay {
  @Require @Param vm: EditorVM;
  @Require @Param flow: ExportFlowState;
  @Require @Param exporting: boolean;
  @Event onExportingChange: (v: boolean) => void = () => {};

  build() {
    Column() {
      Column({ space: SPACE.m }) {
        Row() {
          Text('正在导出')
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.bodySize)
            .fontColor(DARK.textPrimary)
          Blank()
          Text(`${this.vm.exportPct}%`)
            .fontFamily(FONT_FAMILY)
            .fontFeature(FONT_TABULAR)
            .fontSize(TYPE.bodySize)
            .fontColor(DARK.accentInk)
        }
        .width('100%')

        // 进度条：底轨 + 琥珀填充。宽度用百分比，永远是整数，不会抖。
        Stack({ alignContent: Alignment.Start }) {
          Row()
            .width('100%')
            .height(4)
            .borderRadius(2)
            .backgroundColor(DARK.lineStrong)
          Row()
            .width(`${Math.min(100, Math.max(0, this.vm.exportPct))}%`)
            .height(4)
            .borderRadius(2)
            .backgroundColor(DARK.accent)
        }
        .width('100%')
        .height(4)

        Row() {
          Text(this.flow.exportLabel())
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.microSize)
            .fontColor(DARK.textTertiary)
          Blank()
          Text(`${this.flow.exportElapsed} s`)
            .fontFamily(FONT_FAMILY)
            .fontFeature(FONT_TABULAR)
            .fontSize(TYPE.microSize)
            .fontColor(DARK.textTertiary)
        }
        .width('100%')

        // v0.56.6：取消导出。视觉 28vp 药丸，热区外扩 44×44（§1.2）。
        Text('取消')
          .fontFamily(FONT_FAMILY)
          .fontSize(PILL_FONT)
          .fontColor(pillTextOff())
          .height(PILL_H)
          .constraintSize({ minWidth: 64 })
          .padding({ left: PILL_PAD, right: PILL_PAD })
          .borderRadius(PILL_R)
          .border({ width: 1, color: pillLineOff() })
          .backgroundColor(pillFillOff())
          .textAlign(TextAlign.Center)
          .maxLines(1)
          .responseRegion({ x: 0, y: -8, width: '100%', height: 44 })
          .onClick(() => {
            this.flow.cancelExportNow(this.vm, this.exporting, (v: boolean) => this.onExportingChange(v));
          })
      }
      .width(240)
      .padding(SPACE.l)
      .borderRadius(RADIUS.card)
      .backgroundColor(DARK.bgRaised)
      .border({ width: 1, color: DARK.lineStrong })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor(DARK.overlay)
    .onClick(() => {
      // 故意留空：把点击吞掉，避免导出期间误触画布/胶囊。
    })
  }
}
