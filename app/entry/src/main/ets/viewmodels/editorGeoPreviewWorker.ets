/**
 * 做什么：编辑器对比基准（已套用当前几何的源图预览）异步构造器与单飞状态机。
 * 依赖谁：@kit.ImageKit、services/imageService、services/logService、model/geometryParams。
 * 被谁用：viewmodels/EditorVM。
 *
 * 线程与生命周期约定：
 * - 显影期间只记 `geoSourcePending` 延后重建，避免左右窗出现一旧一新的几何；
 * - 每次 `reset()` / `buildGeoSource()` 推进 `geoSourceSeq`，作废过期的异步 crop/rotate/flip；
 * - `geoSourceKey` = `preparedGen` + 源图尺寸 + 几何指纹，避免重复重建。
 */
import { image } from '@kit.ImageKit';
import { PreparedImage, preparedToPixelMap } from '../services/imageService';
import { LogService } from '../services/logService';
import {
  GeometryParams,
  clampGeometry,
  effectiveCrop,
  mockGeometryFrame,
  sourceCropFor
} from '../model/geometryParams';

/**
 * 分屏/长按对比用的「几何预览」长边上限（v0.43.0）。
 * 对比图只用于肉眼比方向与构图，不需要导出尺寸；1600 已足够，且裁切/旋转都是同步拷贝，
 * 24 MP 直接开会把主线程卡住。
 */
const GEO_PREVIEW_LONG_EDGE = 1600;
const MOCK_PREVIEW_WIDTH = 900;
const MOCK_PREVIEW_HEIGHT = 600;

/** 几何源图预览器与宿主 `EditorVM` 之间的契约。 */
export interface GeoPreviewHost {
  getLogPath: () => string;
  isMock: () => boolean;
  isDeveloping: () => boolean;
  getPrepared: () => PreparedImage | null;
  getPreparedGen: () => number;
  getSourceWidth: () => number;
  getSourceHeight: () => number;
  getSessionGeometry: () => GeometryParams;
  getOriginalPixmap: () => image.PixelMap | null;
  buildMockBaseBuffer: (width: number, height: number) => ArrayBuffer;
  onVersionBump: () => void;
}

/**
 * 管理已套用当前几何（裁切 → 90° 步进 → 镜像）的对比源图 `PixelMap` 缓存。
 */
export class EditorGeoPreviewWorker {
  private readonly host: GeoPreviewHost;
  private geoSourcePixmap: image.PixelMap | null = null;
  private geoSourceKey: string = '';
  private geoSourceSeq: number = 0;
  private geoSourceBusy: boolean = false;
  private geoSourcePending: boolean = false;

  constructor(host: GeoPreviewHost) {
    this.host = host;
  }

  /**
   * 对比基准（v0.43.0）：**已经套用当前几何**的源图。
   * 缓存还没建好时先退回未变换原图，保证首帧不会空白。
   */
  getGeoSourcePixelMap(): image.PixelMap | null {
    return this.geoSourcePixmap !== null ? this.geoSourcePixmap : this.host.getOriginalPixmap();
  }

  /** 仅作废指纹（`adoptPrepared` 换底图后由调用方配合 `setOriginal` 重建）。 */
  clearKey(): void {
    this.geoSourceKey = '';
  }

  /** 离场或切换项目时作废在飞任务并释放旧几何预览 `PixelMap`。 */
  reset(): void {
    this.geoSourceSeq++;
    this.geoSourcePending = false;
    this.geoSourceKey = '';
    const oldGeo = this.geoSourcePixmap;
    this.geoSourcePixmap = null;
    this.host.onVersionBump();
    if (oldGeo !== null) {
      try { oldGeo.release(); } catch (e) { /* 释放失败忽略 */ }
    }
  }

  /**
   * 计算当前几何预览缓存键（`preparedGen` + 源尺寸 + 会话几何指纹）。
   *
   * ★ v0.55.0：从 `prepared` 出发（而非 `uncroppedPrepared`），开边框后左右才是同一块画面。
   */
  geoSourceKeyOf(): string {
    // 片门取景烘进 `prepared` 后，对比图也只按「发给引擎的几何」变换（裁切已在图里，不能再裁一次）。
    const g = clampGeometry(this.host.getSessionGeometry());
    const src = this.host.getPrepared();
    const mock = this.host.isMock();
    const w = mock ? MOCK_PREVIEW_WIDTH : (src !== null ? src.width : this.host.getSourceWidth());
    const h = mock ? MOCK_PREVIEW_HEIGHT : (src !== null ? src.height : this.host.getSourceHeight());
    const c = effectiveCrop(g);
    return `p${this.host.getPreparedGen()}|${w}x${h}|${g.quarterTurns}|${g.flipH ? 1 : 0}${g.flipV ? 1 : 0}|` +
      `${c.x.toFixed(5)},${c.y.toFixed(5)},${c.w.toFixed(5)},${c.h.toFixed(5)}`;
  }

  /**
   * 失效并（在不显影时）重建几何预览。
   * ★ 显影中只记 pending：显影期右侧还是旧帧，此时换左窗会「左右各一个几何」，比不换更糟。
   */
  invalidateGeoSource(): void {
    this.geoSourceKey = '';
    this.flushGeoSource();
  }

  /** 排一次几何预览重建（单飞；显影期延后到 `endRender`）。 */
  flushGeoSource(): void {
    if (this.host.getPrepared() === null && !this.host.isMock()) return;
    if (this.host.isDeveloping() || this.geoSourceBusy) {
      this.geoSourcePending = true;
      return;
    }
    if (this.geoSourcePixmap !== null && this.geoSourceKeyOf() === this.geoSourceKey) return;
    this.geoSourcePending = false;
    this.buildGeoSource();
  }

  /**
   * 建几何预览：源图 → 限长边 1600 → 源帧裁切 → 90° 步进旋转 → 镜像。
   * 顺序与引擎 `node_geometry` 一致（先裁后转再镜像）；源帧裁切框由 `sourceCropFor()` 从显示帧换算。
   */
  async buildGeoSource(): Promise<void> {
    if (this.geoSourceBusy) {
      this.geoSourcePending = true;
      return;
    }
    this.geoSourceBusy = true;
    const seq = ++this.geoSourceSeq;
    let next: image.PixelMap | null = null;
    // 键在取图的同一刻算：await 期间 `prepared` / 几何若又变了，存下的键对不上新状态，
    // finally 里的 flush 会发现并重建（原先在建完后才取键，会把旧图记成新键）。
    const builtKey = this.geoSourceKeyOf();
    try {
      const geom = clampGeometry(this.host.getSessionGeometry());
      // v0.55.0：从引擎实际使用的那张图出发（含片门裁切 / 双帧拼版），左右才是同一块画面。
      const src = this.host.getPrepared();
      if (this.host.isMock() || src === null) {
        const buffer = this.host.buildMockBaseBuffer(MOCK_PREVIEW_WIDTH, MOCK_PREVIEW_HEIGHT);
        const frame = mockGeometryFrame(buffer, MOCK_PREVIEW_WIDTH, MOCK_PREVIEW_HEIGHT, geom);
        next = image.createPixelMapSync(frame.buffer, {
          size: { width: frame.width, height: frame.height },
          srcPixelFormat: image.PixelMapFormat.RGBA_8888,
          pixelFormat: image.PixelMapFormat.RGBA_8888,
          editable: false
        });
      } else {
        const pm = preparedToPixelMap(src);
        const longEdge = Math.max(src.width, src.height);
        if (longEdge > GEO_PREVIEW_LONG_EDGE) {
          const k = GEO_PREVIEW_LONG_EDGE / longEdge;
          pm.scaleSync(k, k);
        }
        const info = pm.getImageInfoSync();
        const w = info.size.width;
        const h = info.size.height;
        // A2 透视：取景 = 引擎实际下发的裁切（`effectiveCrop()` 已把 quad 的内接框算进来），
        // 这样对比左窗与成片的取景一致；quad 的几何形变这里不做。
        const crop = sourceCropFor(geom.quarterTurns, effectiveCrop(geom), geom.flipH, geom.flipV);
        const rx = Math.max(0, Math.min(w - 1, Math.round(crop.x * w)));
        const ry = Math.max(0, Math.min(h - 1, Math.round(crop.y * h)));
        const rw = Math.max(1, Math.min(w - rx, Math.round(crop.w * w)));
        const rh = Math.max(1, Math.min(h - ry, Math.round(crop.h * h)));
        if (rw !== w || rh !== h || rx !== 0 || ry !== 0) {
          await pm.crop({ x: rx, y: ry, size: { width: rw, height: rh } });
        }
        if (geom.quarterTurns !== 0) await pm.rotate(90 * geom.quarterTurns);
        if (geom.flipH || geom.flipV) await pm.flip(geom.flipH, geom.flipV);
        next = pm;
      }
      if (seq !== this.geoSourceSeq) {
        if (next !== null) next.release();
        return;
      }
      const old = this.geoSourcePixmap;
      this.geoSourcePixmap = next;
      this.geoSourceKey = builtKey;
      this.host.onVersionBump();
      LogService.append(this.host.getLogPath(), 'geo', `compare base rebuilt key=${builtKey}`);
      if (old !== null) setTimeout(() => { try { old.release(); } catch (e) { /* 忽略 */ } }, 0);
    } catch (e) {
      // 预览失败不阻塞编辑器：`getGeoSourcePixelMap()` 会退回未变换原图。
      if (next !== null) {
        try { next.release(); } catch (err) { /* 忽略 */ }
      }
      const msg = (e as Error).message ?? String(e);
      LogService.append(this.host.getLogPath(), 'geo', `preview failed: ${msg}`);
    } finally {
      this.geoSourceBusy = false;
      // 建图期间键变了（换了 prepared / 又提交了一次几何）也要补建，不只看 pending。
      if (this.geoSourcePending || this.geoSourceKey !== this.geoSourceKeyOf()) {
        this.geoSourcePending = false;
        this.flushGeoSource();
      }
    }
  }
}
