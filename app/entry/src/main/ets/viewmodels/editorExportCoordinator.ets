/**
 * 做什么：编辑器 5 条导出与按需分享管线编排器（JPEG / DNG / DI / LUT / 分享 JPEG）。
 * 依赖谁：services/exportService、services/cardService、services/storageService、
 *         services/logService、model/exportPolicy、model/frameParams、model/types。
 * 被谁用：viewmodels/EditorVM。
 *
 * 线程与生命周期约定：
 * - 所有耗时导出均运行于后台/TaskPool 服务，UI 状态通过 `ExportHost` 写回 `EditorVM` 的 `@Trace` 字段；
 * - 取消语义（FR-198 / FR-204）为通过 `exportSeq` 作废在途任务、`jobInFlight` 等真正 settle 后才释放互斥门。
 */
import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { fileUri } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { renderCard, saveCard, saveCardToFd, systemLanguage } from '../services/cardService';
import { beginTempWrite, endTempWrite, pruneShareCopies } from '../services/storageService';
import {
  abandonGalleryAsset,
  closeGalleryTarget,
  encodeJpeg,
  exportCube,
  exportDiTiff,
  exportDngLinear,
  exportJpeg as exportJpegFile,
  ExportSource,
  ExportTier,
  GalleryTarget,
  loadDiTagging,
  RenderPixels,
  reserveGalleryAsset
} from '../services/exportService';
import type { SourceExif } from '../services/exifReader';
import { ProjectStore } from '../services/projectStore';
import { LogService } from '../services/logService';
import type { RenderReport } from '../model/types';
import { APP_KEY } from '../model/appKeys';
import { frameLabelFor } from '../model/frameParams';
import { needsSessionRebuild, sharePrepBlockReason } from '../model/exportPolicy';
import type { ExportState, RecipeSnapshot, SharePrepResult } from './EditorVM';

/** JPEG 质量：PRD FR-10 默认 92，M3 统一 95（设计文档 08 §3）。 */
const EXPORT_QUALITY = 95;
/** 模拟渲染导出的目标长边：画布只有 900 宽，抬到 3400 才像「分享 3400」这一档。 */
const MOCK_EXPORT_LONG_EDGE = 3400;
/** 模拟渲染的 24MP 档目标长边（真机走源分辨率，没有这层重采样）。 */
const MOCK_24MP_LONG_EDGE = 6000;
/** 项目库 preview.jpg 的编码质量（再交给 projectStore 缩到 1600 长边）。 */
const PREVIEW_JPEG_QUALITY = 85;

/**
 * 导出协调器与宿主 `EditorVM` 之间的契约：封装只读快照、可观察导出字段写入与引擎/会话回调。
 */
export interface ExportHost {
  getContext: () => common.UIAbilityContext | null;
  getLogPath: () => string;
  isMock: () => boolean;
  isSessionOpen: () => boolean;
  getToken: () => string;
  getSessionSpace: () => string;
  getRenderError: () => string;
  getWidth: () => number;
  getHeight: () => number;
  getSourceWidth: () => number;
  getSourceHeight: () => number;
  getSourcePixels: () => number;
  getHighPixels: () => number;
  getSelectedFilmId: () => string;
  getSelectedPaperId: () => string;
  getOverscanFormat: () => string;
  getSourceUri: () => string;
  getSourceExif: () => SourceExif | undefined;
  getPixmap: () => image.PixelMap | null;
  isCardEnabled: () => boolean;
  getProjectId: () => string;
  getRecipeStore: () => ProjectStore | null;

  getExportState: () => ExportState;
  setExportState: (state: ExportState) => void;
  getExportPct: () => number;
  setExportPct: (pct: number) => void;
  setExportName: (name: string) => void;
  setExportPath: (path: string) => void;
  setExportVia: (via: string) => void;
  setExportFallback: (fallback: string) => void;
  setExportBytes: (bytes: number) => void;
  setExportMs: (ms: number) => void;
  setExportError: (error: string) => void;
  setShareUri: (uri: string) => void;
  setShareName: (name: string) => void;

  markPendingRebuild: () => void;
  rebuildShoot: () => Promise<void>;
  flushPendingEdits: () => Promise<void>;
  renderExportSession: (tier: 'preview' | 'full') => Promise<RenderReport>;
  closeSessionForExport: () => Promise<void>;
  snapshotRecipe: () => RecipeSnapshot;
  showToast: (message: string) => void;
}

export class EditorExportCoordinator {
  private readonly host: ExportHost;
  private exportTimer: number = -1;
  private exportSeq: number = 0;
  /**
   * v0.57.1：在途导出锁。`cancelExport()` 只把 UI 状态置 canceled，native 渲染仍在跑；
   * 这个锁跟的是「任务真正 settle」，期间其它导出/分享入口必须被拒，避免抢同一引擎会话。
   */
  private inflightJob: number = -1;
  private jobInFlight: boolean = false;
  /**
   * M2：按需分享（prepareShareJpeg）自己的繁忙标志。
   * 它在 rebuildShoot/flushPendingEdits 期间不占有 `exportState`，若不另设标志，
   * 用户点「保存到相册」会并发走 renderExportPixels 抢同一个引擎会话。
   */
  private prepShareBusy: boolean = false;

  constructor(host: ExportHost) {
    this.host = host;
  }

  /**
   * 早退时收回调用方事先建好的图库资产：有 context 就交给 `abandonGalleryAsset` 删条目，
   * 没有就只关 fd 并记一条日志（避免永久 0 字节相册条目）。
   */
  private async abandonEarlyGallery(gallery: GalleryTarget | null, logLine: string): Promise<void> {
    if (gallery === null) return;
    const ctx = this.host.getContext();
    const logPath = this.host.getLogPath();
    if (ctx !== null) {
      await abandonGalleryAsset(ctx, gallery, logPath);
      return;
    }
    closeGalleryTarget(gallery);
    LogService.append(logPath, 'export',
      `${logLine} uri=${gallery.uri} deleted=0 error=context null`);
  }

  /**
   * 导出一档 JPG。模拟分支直接用画布像素；真机分支走 `render(token, tier, ...)`。
   *
   * `gallery` 由调用方（ExportPanel 的 SaveButton 点击）**在点击回调里**先建好：
   * 临时授权只覆盖那一小段时间，慢渲染必须放到拿到 fd 之后。为 null 时落 filesDir 兜底。
   */
  async exportJpeg(tier: ExportTier, gallery: GalleryTarget | null = null): Promise<void> {
    // 早退也必须把调用方已经建好的 fd 关掉：fd 的创建方在页面、消费方在这里，
    // 漏关就是一个永不释放的句柄 + 相册里一条 0 字节的空图（2026-11-04 审查发现）。
    if (this.host.getExportState() === 'running') {
      await this.abandonEarlyGallery(gallery, 'JPEG rejected reason=running');
      return;
    }
    if (this.jobInFlight) {
      await this.abandonEarlyGallery(gallery, 'JPEG rejected reason=job-inflight');
      this.host.showToast('上一次导出正在收尾，请稍候');
      return;
    }
    // M2：分享准备与会话重建在飞时，导出不能同时开跑（共用 renderExportPixels）。
    const shareBusy = sharePrepBlockReason(this.prepShareBusy);
    if (shareBusy !== null) {
      await this.abandonEarlyGallery(gallery, 'JPEG rejected reason=share-prep-busy');
      this.host.showToast(shareBusy);
      return;
    }
    const context = this.host.getContext();
    if (context === null) {
      await this.abandonEarlyGallery(gallery, 'JPEG failed reason=context');
      this.host.setExportState('failed');
      this.host.setExportError('应用上下文未就绪');
      return;
    }
    const logPath = this.host.getLogPath();
    const job = ++this.exportSeq;
    this.host.setExportState('running');
    this.resetExportFields();
    this.beginJob(job);
    // 参数卡跟随导出进相册：SaveButton 的临时授权只覆盖点击后的这一小段时间，
    // 所以必须在这里（与照片同一个授权窗口）把第二个资产预留出来，导出完成后再写字节。
    let cardTarget: GalleryTarget | null = null;
    if (this.host.isCardEnabled() && gallery !== null) {
      try {
        cardTarget = await reserveGalleryAsset(
          context, `潜影-参数卡_${Date.now()}`, logPath);
      } catch (error) {
        this.settleJob(job);
        this.host.setExportState('failed');
        this.host.setExportError(messageOf(error));
        await this.abandonEarlyGallery(gallery, 'JPEG failed reason=card-reserve');
        return;
      }
    }
    const started = Date.now();
    LogService.append(logPath, 'export',
      `start tier=${tier} engine=${this.engineTier(tier)} mock=${this.host.isMock() ? 1 : 0} ` +
        `gallery=${gallery !== null ? 1 : 0} ` +
        `quality=${EXPORT_QUALITY} upscale=${this.exportLongEdge(tier)} ` +
        `canvas=${this.host.getSourceWidth()}x${this.host.getSourceHeight()} ` +
        `live=${this.host.getWidth()}x${this.host.getHeight()}`);
    this.startExportCreep(job);
    try {
      // v0.54.0 审计 E1：12/24MP 导出成功后 releaseSessionAfterExport 会关会话（token 置空）。
      // DNG / DI / 分享都会先重建，唯独 JPEG 没有——同一面板「再导一张」直接拿空 token 去渲染而失败。
      if (!this.host.isMock() && needsSessionRebuild(this.host.isSessionOpen(), this.host.getToken())) {
        LogService.append(logPath, 'export', 'JPEG session missing -> rebuildShoot');
        this.host.markPendingRebuild();
        await this.host.rebuildShoot();
        // cardTarget 由下面的 finally 统一 abandon，这里只关照片的 fd。
        if (job !== this.exportSeq) { await this.abandonEarlyGallery(gallery, 'JPEG superseded after rebuild'); return; }
        if (!this.host.isSessionOpen() || this.host.getToken().length === 0) {
          this.stopExportCreep();
          await this.abandonEarlyGallery(gallery, 'JPEG failed reason=session');
          this.host.setExportState('failed');
          this.host.setExportError(this.formatSessionRebuildError('导出'));
          LogService.append(logPath, 'export',
            `JPEG failed reason=session code=-1 error=rebuild failed ${this.host.getRenderError()}`);
          return;
        }
      }
      await this.host.flushPendingEdits();
      if (job !== this.exportSeq) { await this.abandonEarlyGallery(gallery, 'JPEG superseded before save'); return; }
      const source = this.buildExportSource(tier);
      const result = await exportJpegFile(context, {
        tier: tier,
        inputSpace: this.host.getSessionSpace(),
        quality: EXPORT_QUALITY,
        upscaleToLongEdge: this.exportLongEdge(tier),
        gallery: gallery,
        keepFileCopy: AppStorage.get<boolean>(APP_KEY.KEEP_EXPORT_COPY) ?? false
      }, source, logPath, (): boolean => job !== this.exportSeq);
      if (job !== this.exportSeq) return;
      if (!result.ok) throw new Error(result.error ?? '导出失败');
      this.stopExportCreep();
      if (result.canceled === true) {
        if (cardTarget !== null) {
          await abandonGalleryAsset(context, cardTarget, logPath);
          cardTarget = null;
        }
        this.applyCanceledState(false);
        LogService.append(logPath, 'export', 'export canceled by picker');
        return;
      }
      const name = result.name.length > 0 ? result.name : baseName(result.path);
      const path = result.uri.length > 0 ? result.uri : result.path;
      const ms = Date.now() - started;
      this.host.setExportPct(100);
      this.host.setExportName(name);
      this.host.setExportPath(path);
      this.host.setExportVia(result.via);
      this.host.setExportBytes(result.bytes);
      this.host.setExportMs(ms);
      this.host.setShareUri(result.shareUri);
      this.host.setShareName(name);
      this.host.setExportState('done');
      LogService.append(logPath, 'export',
        `OK tier=${tier} via=${result.via} ms=${ms} bytes=${result.bytes} ` +
          `${result.width}x${result.height} target=${path}`);
      if (cardTarget !== null) {
        await this.autoSaveCard(cardTarget, context);
        cardTarget = null;   // autoSaveCard 内部已经关闭或回滚了资产
      }
      // 成片回写项目库：首页卡片下次显示 preview.jpg（FR-23 验收 ③）。
      await this.saveProjectPreview();
      // 裁决 A-2：full 档渲染会额外常驻一份大负片缓存。3400 保留，12/24 MP 成功后销毁会话。
      if (tier !== 'preview') this.releaseSessionAfterExport();
    } catch (error) {
      if (job !== this.exportSeq) return;
      this.stopExportCreep();
      const errMsg = messageOf(error);
      this.host.setExportState('failed');
      this.host.setExportError(errMsg);
      this.host.setExportMs(Date.now() - started);
      LogService.append(logPath, 'export', `FAILED tier=${tier} ${errMsg}`);
    } finally {
      // 导出失败 / 被新任务顶掉：把已经预留但没写字的参数卡资产收掉，避免 0 字节条目。
      if (cardTarget !== null) {
        await abandonGalleryAsset(context, cardTarget, logPath);
      }
      this.settleJob(job);
    }
  }

  /**
   * 页面会在 `exportJpeg` 返回后立刻弹「已保存到相册」的成片 toast；如果卡片 toast 同时弹，
   * 会被成片 toast 覆盖。延迟到成片 toast 结束后再提示，用户才看得到卡片的落点。
   */
  private toastCard(message: string): void {
    setTimeout(() => this.host.showToast(message), 2200);
  }

  /**
   * 导出成功后的参数卡落盘。图库资产 fd 来自 SaveButton 的授权窗口；写失败或没有资产时
   * 回退到 filesDir，保证卡片仍然可用。本方法吞掉所有异常，绝不影响导出的成功状态。
   */
  private async autoSaveCard(
    target: GalleryTarget | null, context: common.UIAbilityContext
  ): Promise<void> {
    const logPath = this.host.getLogPath();
    if (!this.host.isCardEnabled()) {
      if (target !== null) await abandonGalleryAsset(context, target, logPath);
      return;
    }
    const snapshot = this.host.snapshotRecipe();
    if (target !== null) {
      try {
        const pixelMap = await renderCard(snapshot, systemLanguage());
        try {
          await saveCardToFd(pixelMap, target.fd);
        } finally {
          await pixelMap.release();
        }
        closeGalleryTarget(target);
        hilog.info(0xA100, 'LatentCard', 'auto card gallery uri=%{public}s', target.uri);
        LogService.append(logPath, 'card', `auto card gallery uri=${target.uri}`);
        this.toastCard('参数卡已存到相册');
        return;
      } catch (error) {
        hilog.warn(0xA100, 'LatentCard', 'auto card FAILED gallery %{public}s', `${error}`);
        await abandonGalleryAsset(context, target, logPath);
      }
    }
    try {
      const pixelMap = await renderCard(snapshot, systemLanguage());
      let savedUri = '';
      try {
        const saved = await saveCard(pixelMap, `潜影-card-${snapshot.date}-${Date.now()}.jpg`);
        savedUri = saved.uri;
        if (saved.outcome === 'canceled') {
          this.toastCard('已取消保存');
          return;
        }
        if (saved.outcome === 'failed') {
          this.toastCard('参数卡保存失败');
          return;
        }
      } finally {
        await pixelMap.release();
      }
      hilog.info(0xA100, 'LatentCard', 'auto card picker uri=%{public}s', savedUri);
      LogService.append(logPath, 'card', `auto card picker uri=${savedUri}`);
      this.toastCard('参数卡已由你选择位置保存');
    } catch (error) {
      hilog.warn(0xA100, 'LatentCard', 'auto card FAILED %{public}s', `${error}`);
      LogService.append(logPath, 'card', `auto card FAILED error=${error}`);
      this.toastCard('参数卡生成失败');
    }
  }

  /**
   * G7：导出**线性 DNG**（Adobe DNG 1.4 / LinearRaw，16bit 未压缩）。
   *
   * 与 `exportDI` 共用同一套导出状态字段与同一把会话门，差别只在落盘器与落点：
   * - 像素来源仍是 `spk_render_digital_intermediate`，但 `exportDngLinear` 会先把 Cineon
   *   对数码解回线性光（不做 sRGB 编码），这样 Lightroom 把 DNG 当 raw 处理后拿到的是
   *   正确的线性底片，而不是被再套一条曲线；
   * - DNG 不进图库：相册会把它当坏图缩略，一律走系统保存选择器。
   */
  async exportDNG(): Promise<void> {
    if (this.host.getExportState() === 'running') return;
    const logPath = this.host.getLogPath();
    if (this.jobInFlight) {
      this.host.showToast('上一次导出正在收尾，请稍候');
      LogService.append(logPath, 'export', 'DNG rejected reason=job-inflight');
      return;
    }
    const shareBusy = sharePrepBlockReason(this.prepShareBusy);
    if (shareBusy !== null) {
      this.host.showToast(shareBusy);
      LogService.append(logPath, 'export', 'DNG rejected reason=share-prep-busy');
      return;
    }
    const context = this.host.getContext();
    if (context === null) {
      this.host.setExportState('failed');
      this.host.setExportError('应用上下文未就绪');
      LogService.append(logPath, 'export', 'DNG failed reason=context code=-1 error=context null');
      return;
    }
    if (this.host.isMock()) {
      this.host.setExportState('failed');
      this.host.setExportError('模拟渲染没有引擎会话，DNG 只能在真机导出');
      LogService.append(logPath, 'export', 'DNG failed reason=mock code=-1 error=no engine session');
      return;
    }
    const job = ++this.exportSeq;
    const started = Date.now();
    this.resetExportFields();
    this.host.setExportState('running');
    this.beginJob(job);
    const filmId = this.host.getSelectedFilmId();
    LogService.append(logPath, 'export', `DNG start film=${filmId}`);
    this.startExportCreep(job);
    try {
      if (needsSessionRebuild(this.host.isSessionOpen(), this.host.getToken())) {
        LogService.append(logPath, 'export', 'DNG session missing -> rebuildShoot');
        this.host.markPendingRebuild();
        await this.host.rebuildShoot();
        if (job !== this.exportSeq) return;
        if (!this.host.isSessionOpen() || this.host.getToken().length === 0) {
          this.stopExportCreep();
          this.host.setExportState('failed');
          this.host.setExportError(this.formatSessionRebuildError('导出'));
          LogService.append(logPath, 'export',
            `DNG failed reason=session code=-1 error=rebuild failed ${this.host.getRenderError()}`);
          return;
        }
      }
      await this.host.flushPendingEdits();
      if (job !== this.exportSeq) return;
      const result = await exportDngLinear(context, this.host.getToken(), filmId, logPath,
        this.host.getSelectedPaperId(), frameLabelFor(this.host.getOverscanFormat()),
        this.host.getSourceExif(),
        (): boolean => job !== this.exportSeq);
      if (job !== this.exportSeq) return;
      if (!result.ok) throw new Error(result.error ?? 'DNG 导出失败');
      this.stopExportCreep();
      if (result.canceled === true) {
        this.applyCanceledState(true);
        LogService.append(logPath, 'export', 'DNG canceled by picker');
        return;
      }
      this.host.setExportPct(100);
      this.host.setExportName(result.name);
      this.host.setExportPath(result.uri.length > 0 ? result.uri : result.path);
      this.host.setExportVia(result.via);
      this.host.setExportFallback(result.galleryError);
      this.host.setExportBytes(result.bytes);
      this.host.setExportMs(Date.now() - started);
      this.host.setShareUri(result.uri.length > 0 ? result.uri
        : (result.path.length > 0 ? fileUri.getUriFromPath(result.path) : ''));
      this.host.setShareName(result.name);
      this.host.setExportState('done');
      LogService.append(logPath, 'export',
        `DNG done ${result.width}x${result.height} bytes=${result.bytes} via=${result.via} ` +
          `mean_code=${result.meanCode.join(',')} target=${result.path.length > 0 ? result.path : '-'} ` +
          `uri=${result.uri.length > 0 ? result.uri : '-'}`);
    } catch (error) {
      if (job !== this.exportSeq) return;
      this.stopExportCreep();
      const errMsg = messageOf(error);
      const ms = Date.now() - started;
      this.host.setExportState('failed');
      this.host.setExportError(errMsg);
      this.host.setExportMs(ms);
      LogService.append(logPath, 'export',
        `DNG failed reason=${errMsg} code=-1 ms=${ms}`);
    } finally {
      this.settleJob(job);
    }
  }

  /**
   * FR-15：导出数字中间片（16bit TIFF）。
   *
   * 与 `exportJpeg` 共用同一套导出状态字段（页面进度层只看 `exportState`），但语义不同：
   * - **落点先相册、失败才回退 filesDir**（v0.40.0 / F4）：`via==='gallery'` 时本地不留副本，
   *   `exportPath` 为空串、分享走 `shareUri`（相册 uri）；`via==='filesDir'` 时 `exportFallback`
   *   带相册失败原文，页面 toast 必须报出实际落点；
   * - **不关会话**：引擎的 DI pipeline 是临时的，导完切回相纸只是 `reprint`（设计 §M5 验收 ③）。
   */
  async exportDI(): Promise<void> {
    if (this.host.getExportState() === 'running') return;
    const logPath = this.host.getLogPath();
    if (this.jobInFlight) {
      this.host.showToast('上一次导出正在收尾，请稍候');
      LogService.append(logPath, 'export', 'DI rejected reason=job-inflight');
      return;
    }
    // M2：DI 与 JPG/CUBE/按需分享共用同一把门，否则会和 prepareShareJpeg 抢会话。
    const shareBusy = sharePrepBlockReason(this.prepShareBusy);
    if (shareBusy !== null) {
      this.host.showToast(shareBusy);
      LogService.append(logPath, 'export', 'DI rejected reason=share-prep-busy');
      return;
    }
    const context = this.host.getContext();
    if (context === null) {
      this.host.setExportState('failed');
      this.host.setExportError('应用上下文未就绪');
      LogService.append(logPath, 'export', 'DI failed reason=context code=-1 error=context null');
      return;
    }
    // 模拟渲染只有画布像素，没有 `spk_session`，DI 在它上面根本没有输入。
    if (this.host.isMock()) {
      this.host.setExportState('failed');
      this.host.setExportError('模拟渲染没有引擎会话，DI 只能在真机导出');
      LogService.append(logPath, 'export', 'DI failed reason=mock code=-1 error=no engine session');
      return;
    }
    const job = ++this.exportSeq;
    const started = Date.now();
    this.resetExportFields();
    // M2：`running` 必须在首个 await（rebuildShoot）之前置位，否则这几百毫秒空窗里
    // 分享准备可以挤进来，两个调用同时重建/渲染。
    this.host.setExportState('running');
    this.beginJob(job);
    const filmId = this.host.getSelectedFilmId();
    LogService.append(logPath, 'export', `DI start film=${filmId}`);
    this.startExportCreep(job);
    try {
      // v0.49.1 F5/R2：JPEG 导出后按 A-2 销毁了会话，紧接着点 DI 会报「会话未建立」。
      // 照 `pushPrintCommit()` 的做法先整条重建（重建会带上当前参数），再导出。
      if (needsSessionRebuild(this.host.isSessionOpen(), this.host.getToken())) {
        LogService.append(logPath, 'export', 'DI session missing -> rebuildShoot');
        this.host.markPendingRebuild();
        await this.host.rebuildShoot();
        if (job !== this.exportSeq) return;
        if (!this.host.isSessionOpen() || this.host.getToken().length === 0) {
          this.stopExportCreep();
          this.host.setExportState('failed');
          this.host.setExportError(this.formatSessionRebuildError('导出'));
          LogService.append(logPath, 'export',
            `DI failed reason=session code=-1 error=rebuild failed ${this.host.getRenderError()}`);
          return;
        }
      }
      // DI 用的是会话当前参数：未提交的草稿必须先落地，否则导出的不是画布上那张。
      await this.host.flushPendingEdits();
      if (job !== this.exportSeq) return;
      // v0.34.5 / FR-103：TIFF 色彩标签由导出面板的偏好驱动（`di_tagging`），
      // 默认 linear = 线性 DI；display = 显示参考（kSrgbLegacy 字节）。
      const tagging = loadDiTagging(context);
      const result = await exportDiTiff(context, this.host.getToken(), filmId, logPath,
        this.host.getSelectedPaperId(), frameLabelFor(this.host.getOverscanFormat()), tagging,
        this.host.getSourceExif(),
        (): boolean => job !== this.exportSeq);
      if (job !== this.exportSeq) return;
      if (!result.ok) throw new Error(result.error ?? 'DI 导出失败');
      this.stopExportCreep();
      if (result.canceled === true) {
        this.applyCanceledState(true);
        LogService.append(logPath, 'export', 'DI canceled by picker');
        return;
      }
      this.host.setExportPct(100);
      this.host.setExportName(result.name);
      this.host.setExportPath(result.uri.length > 0 ? result.uri : result.path);
      this.host.setExportVia(result.via);
      this.host.setExportFallback(result.galleryError);
      this.host.setExportBytes(result.bytes);
      this.host.setExportMs(Date.now() - started);
      this.host.setShareUri(result.uri.length > 0 ? result.uri
        : (result.path.length > 0 ? fileUri.getUriFromPath(result.path) : ''));
      this.host.setShareName(result.name);
      this.host.setExportState('done');
      LogService.append(logPath, 'export',
        `DI done ${result.width}x${result.height} bytes=${result.bytes} via=${result.via} ` +
          `mean_code=${result.meanCode.join(',')} target=${result.path.length > 0 ? result.path : '-'} ` +
          `uri=${result.uri.length > 0 ? result.uri : '-'} ` +
          `gallery_error=${result.galleryError.length > 0 ? result.galleryError : '-'}`);
    } catch (error) {
      if (job !== this.exportSeq) return;
      this.stopExportCreep();
      const errMsg = messageOf(error);
      const ms = Date.now() - started;
      this.host.setExportState('failed');
      this.host.setExportError(errMsg);
      this.host.setExportMs(ms);
      LogService.append(logPath, 'export',
        `DI failed reason=${errMsg} code=-1 ms=${ms}`);
    } finally {
      this.settleJob(job);
    }
  }

  /**
   * FR-15：导出当前相纸的 33³ `.cube`。
   * 数据是引擎烘焙好的那张表（`spk_print_lut_table`），不是 ArkTS 侧复算——
   * 复算要证明与引擎数值一致，而这张表本身就是引擎的答案。
   */
  async exportLUT(): Promise<void> {
    if (this.host.getExportState() === 'running') return;
    const logPath = this.host.getLogPath();
    if (this.jobInFlight) {
      this.host.showToast('上一次导出正在收尾，请稍候');
      LogService.append(logPath, 'export', 'CUBE rejected reason=job-inflight');
      return;
    }
    // M2：CUBE 与 JPG/DI/按需分享共用同一把门。
    const shareBusy = sharePrepBlockReason(this.prepShareBusy);
    if (shareBusy !== null) {
      this.host.showToast(shareBusy);
      LogService.append(logPath, 'export', 'CUBE rejected reason=share-prep-busy');
      return;
    }
    const context = this.host.getContext();
    if (context === null) {
      this.host.setExportState('failed');
      this.host.setExportError('应用上下文未就绪');
      LogService.append(logPath, 'export', 'CUBE failed reason=context code=-1 error=context null');
      return;
    }
    const job = ++this.exportSeq;
    const started = Date.now();
    this.resetExportFields();
    this.host.setExportState('running');
    this.beginJob(job);
    const paperId = this.host.getSelectedPaperId();
    LogService.append(logPath, 'export', `CUBE start paper=${paperId}`);
    this.startExportCreep(job);
    try {
      const result = await exportCube(context, paperId, logPath,
        (): boolean => job !== this.exportSeq);
      if (job !== this.exportSeq) return;
      if (!result.ok) throw new Error(result.error ?? '.cube 导出失败');
      this.stopExportCreep();
      if (result.canceled === true) {
        this.applyCanceledState(false);
        LogService.append(logPath, 'export', 'CUBE canceled by picker');
        return;
      }
      this.host.setExportPct(100);
      this.host.setExportName(result.name);
      this.host.setExportPath(result.uri !== undefined ? result.uri : '');
      this.host.setExportVia('picker');
      this.host.setExportBytes(result.bytes);
      this.host.setExportMs(Date.now() - started);
      this.host.setShareUri(result.uri !== undefined ? result.uri : '');
      this.host.setShareName(result.name);
      this.host.setExportState('done');
      LogService.append(logPath, 'export',
        `CUBE done size=${result.size} bytes=${result.bytes} first=${result.first.join(',')} ` +
          `uri=${result.uri !== undefined ? result.uri : '-'}`);
    } catch (error) {
      if (job !== this.exportSeq) return;
      this.stopExportCreep();
      const errMsg = messageOf(error);
      const ms = Date.now() - started;
      this.host.setExportState('failed');
      this.host.setExportError(errMsg);
      this.host.setExportMs(ms);
      LogService.append(logPath, 'export',
        `CUBE failed reason=${errMsg} code=-1 ms=${ms}`);
    } finally {
      this.settleJob(job);
    }
  }

  /**
   * 「分享」按需生成：没先导出、或导出格式没有可分享 uri 时，渲染一档 3400 长边 JPEG
   * 落到 `cacheDir/share/latent_share_<时间>.jpg`，返回可直接交给 Share Kit 的 file uri。
   *
   * 不走 `exportJpeg` 的四态状态机：分享是面板上的独立动作，不该覆盖用户当前看到的
   * 导出结果，也不该把按钮变成「正在导出」。失败只返回原因，由面板 toast。
   */
  async prepareShareJpeg(): Promise<SharePrepResult> {
    const logPath = this.host.getLogPath();
    const fail = (reason: string): SharePrepResult => {
      LogService.append(logPath, 'share', `share: failed reason=${reason}`);
      return { ok: false, uri: '', path: '', name: '', reason: reason };
    };
    const context = this.host.getContext();
    if (context === null) return fail('应用上下文未就绪');
    if (this.host.getExportState() === 'running') return fail('正在导出，稍后再分享');
    if (this.jobInFlight) return fail('上一次导出正在收尾，稍后再分享');
    if (this.prepShareBusy) return fail('正在准备分享，稍后再试');
    this.prepShareBusy = true;
    // MA-5：渲染/落盘期间登记写盘忙门，存储页清理 share/预览目录时必须等待。
    beginTempWrite();
    try {
      // full 档导出成功后会话会被销毁（A-2）；分享要渲染就必须先把会话重建回来。
      if (!this.host.isMock() && needsSessionRebuild(this.host.isSessionOpen(), this.host.getToken())) {
        this.host.markPendingRebuild();
        await this.host.rebuildShoot();
        if (!this.host.isSessionOpen() || this.host.getToken().length === 0) {
          return fail(this.formatSessionRebuildError('分享'));
        }
      }
      // 与导出同一个约定：分享必须是画布上那一刻的参数，不是未提交的草稿。
      await this.host.flushPendingEdits();
      const name = `latent_share_${Date.now()}.jpg`;
      const source = this.buildExportSource('preview');
      const result = await exportJpegFile(context, {
        tier: 'preview',
        inputSpace: this.host.getSessionSpace(),
        quality: EXPORT_QUALITY,
        upscaleToLongEdge: this.exportLongEdge('preview'),
        gallery: null,
        keepFileCopy: false,
        stagingOnly: true,
        stagingDir: `${context.cacheDir}/share`,
        fileName: name
      }, source, logPath);
      if (!result.ok) return fail(result.error !== undefined ? result.error : '渲染失败');
      // B2：只保留最新一份 latent_share_*（分享是低频动作，旧副本不再有用）。
      await pruneShareCopies(context, result.path);
      LogService.append(logPath, 'share', `share: on-demand export ok path=${result.path}`);
      return {
        ok: true,
        uri: result.shareUri,
        path: result.path,
        name: result.name.length > 0 ? result.name : name,
        reason: ''
      };
    } catch (error) {
      return fail(messageOf(error));
    } finally {
      endTempWrite();
      this.prepShareBusy = false;
    }
  }

  isExportJobBusy(): boolean {
    return this.jobInFlight;
  }

  /**
   * v0.56.6：导出遮罩上的「取消」。
   *
   * ★ 语义 = **作废**在途任务，不是打断引擎：native 渲染跑在 taskpool 上会自然跑完，
   *   结果由各导出路径既有的 `job !== this.exportSeq` 守卫丢弃；四条落盘链
   *   （JPEG/DI/DNG/CUBE）在「引擎写完 staging、进相册/picker 之前」也各查一次取消，
   *   已取消就不弹系统保存选择器、直接删 staging 返回 canceled 形态。
   *   真正的引擎中断（`cancelRender`）只适用于显影重建，导出没有对应的 native 取消点。
   */
  cancelExport(): void {
    if (this.host.getExportState() !== 'running') return;
    this.exportSeq++;              // 各路径既有的 job 守卫随即作废在途任务
    this.stopExportCreep();
    this.host.setExportPct(0);
    this.host.setExportState('canceled');
    this.host.setExportVia('canceled');
    this.host.setExportName('');
    this.host.setExportPath('');
    this.host.setShareUri('');
    LogService.append(this.host.getLogPath(), 'export', 'export: canceled by user');
  }

  /** 面板的「再导一张」：回到待导态，保留 tier 与参数。 */
  resetExportState(): void {
    if (this.host.getExportState() === 'running') return;
    this.host.setExportState('idle');
    this.resetExportFields();
  }

  private buildExportSource(tier: ExportTier): ExportSource {
    const isMock = this.host.isMock();
    return {
      pixelMap: isMock ? this.host.getPixmap() : null,
      width: this.host.getWidth(),
      height: this.host.getHeight(),
      filmId: this.host.getSelectedFilmId(),
      // EXIF 的「相纸 / 画幅」两段（v0.33.0）：导出时把这两个 id 带下去，
      // 元数据就不必回头去读全局设置——用户可能在渲染过程中改过它们。
      paperId: this.host.getSelectedPaperId(),
      frameFormat: frameLabelFor(this.host.getOverscanFormat()),
      // 源图路径：没有存下的 EXIF 时从它实时读（机型/曝光/拍摄时间）。
      sourceUri: this.host.getSourceUri(),
      // 导入时存进 recipe.json 的源图拍摄参数：有就优先写真值。
      sourceExif: this.host.getSourceExif(),
      render: isMock ? null : (): Promise<RenderPixels> => this.renderExportPixels(tier)
    };
  }

  private formatSessionRebuildError(action: string): string {
    const renderErr = this.host.getRenderError();
    return renderErr.length > 0
      ? `会话重建失败：${renderErr}`
      : `引擎会话未建立，请等首帧渲染完再${action}`;
  }

  private applyCanceledState(clearFallback: boolean): void {
    this.host.setExportPct(0);
    this.host.setExportPath('');
    this.host.setExportVia('canceled');
    if (clearFallback) this.host.setExportFallback('');
    this.host.setShareUri('');
    this.host.setExportName('');
    this.host.setExportState('canceled');
  }

  /** 三个导出入口（JPG / DI / LUT）开工前都要清的那一组状态。 */
  private resetExportFields(): void {
    this.host.setExportPct(0);
    this.host.setExportError('');
    this.host.setExportName('');
    this.host.setExportPath('');
    this.host.setExportVia('');
    this.host.setExportFallback('');
    this.host.setExportBytes(0);
    this.host.setExportMs(0);
    this.host.setShareUri('');
    this.host.setShareName('');
  }

  /**
   * 导出成功后把画布那一帧编成 JPEG 交给项目库。
   * 用画布（≤1600）而不是导出档的像素：preview.jpg 只给网格和分享用，
   * 不必为了它再编一遍 24 MP；projectStore.savePreview 会再缩到 1600 长边。
   */
  private async saveProjectPreview(): Promise<void> {
    const store = this.host.getRecipeStore();
    const id = this.host.getProjectId();
    const pixmap = this.host.getPixmap();
    if (store === null || id.length === 0 || pixmap === null) return;
    try {
      const jpeg = await encodeJpeg(pixmap, PREVIEW_JPEG_QUALITY);
      await store.savePreview(id, jpeg);
    } catch (error) {
      LogService.append(this.host.getLogPath(), 'project',
        `preview FAILED id=${id} error=${messageOf(error)}`);
    }
  }

  /**
   * 引擎只有 live/preview/full：full 档 = 会话负片的原始分辨率，所以「标准」就是源尺寸。
   * 模拟渲染的画布只有 900 宽，所以「分享 3400」也要抬到 3400 才有该档的样子。
   */
  private engineTier(tier: ExportTier): 'preview' | 'full' {
    return tier === 'preview' ? 'preview' : 'full';
  }

  /**
   * 重采样目标长边；0 = 不重采样（直接用渲染结果）。
   * 「高像素」= min(源像素, 24 MP)：源图 ≤ 24 MP 时目标就等于源尺寸，不再放大。
   */
  private exportLongEdge(tier: ExportTier): number {
    if (this.host.isMock()) {
      if (tier === '24mp') return MOCK_24MP_LONG_EDGE;
      if (tier === 'preview') return MOCK_EXPORT_LONG_EDGE;
      return 0;
    }
    if (tier !== '24mp') return 0;
    const target = this.host.getHighPixels();
    const sourcePixels = this.host.getSourcePixels();
    const sourceWidth = this.host.getSourceWidth();
    const sourceHeight = this.host.getSourceHeight();
    if (target <= 0 || target >= sourcePixels) return 0;
    if (sourceWidth <= 0 || sourceHeight <= 0) return 0;
    return Math.round(Math.sqrt(target * (sourceWidth / sourceHeight)));
  }

  /**
   * 导出后的分级销毁（设计文档 裁决 A-2）：12/24 MP（full 档）导出成功后关掉会话，
   * 把 GPU 侧那份大负片缓存还回去；下次调印相/前期时 pushPrintCommit 会自己重建。
   * 放进 setTimeout：保存成功那一帧先画完，别让 close 卡住 UI。
   */
  private releaseSessionAfterExport(): void {
    const logPath = this.host.getLogPath();
    setTimeout(() => {
      if (!this.host.isSessionOpen()) return;
      this.host.closeSessionForExport().then(() => {
        LogService.append(logPath, 'export', 'release session OK (A-2 full 档导出后销毁)');
      }).catch((error: Error) => {
        LogService.append(logPath, 'export', `release session FAILED ${messageOf(error)}`);
      });
    }, 0);
  }

  /** 真机：跑一档渲染并把 `.rgba` 的位置交回导出链。`reprint=true` 由引擎自己降级。 */
  private async renderExportPixels(tier: ExportTier): Promise<RenderPixels> {
    const started = Date.now();
    const report = await this.host.renderExportSession(this.engineTier(tier));
    if (!report.ok) {
      throw new Error(`${report.stage ?? 'render'}: ${report.error ?? 'failed'}`);
    }
    const width = report.width ?? 0;
    const height = report.height ?? 0;
    if (width <= 0 || height <= 0) throw new Error('render 未返回尺寸');
    return {
      width: width,
      height: height,
      rgbaPath: report.rgba_path ?? `${this.host.getLogPath()}.rgba`,
      elapsedMs: report.elapsed_ms ?? 0,
      reprint: report.reprint ?? 0,
      wallMs: Date.now() - started
    };
  }

  /** 引擎 render 没有进度回调：90% 之前按时间爬，剩下留给编码与落盘。 */
  private startExportCreep(job: number): void {
    this.stopExportCreep();
    this.exportTimer = setInterval(() => {
      if (job !== this.exportSeq) return;
      const pct = this.host.getExportPct();
      if (pct < 90) this.host.setExportPct(pct + 1);
    }, 300);
  }

  private stopExportCreep(): void {
    if (this.exportTimer >= 0) {
      clearInterval(this.exportTimer);
      this.exportTimer = -1;
    }
  }

  private beginJob(job: number): void {
    this.inflightJob = job;
    this.jobInFlight = true;
  }

  private settleJob(job: number): void {
    if (this.inflightJob === job) {
      this.inflightJob = -1;
      this.jobInFlight = false;
    }
  }
}

function messageOf(error: Error): string {
  return error.message;
}

/** 从 URI / 绝对路径里取文件名：面板只显示 `潜影_....jpg` 这一截。 */
function baseName(path: string): string {
  const cut = path.lastIndexOf('/');
  return cut >= 0 ? path.slice(cut + 1) : path;
}
