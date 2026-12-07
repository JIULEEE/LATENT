/**
 * 做什么：编辑器异步直方图采样器（防抖调度 + 分带 PixelMap 读取 + 整帧回退 + RGB 64-bin 统计）。
 * 依赖谁：@kit.ImageKit。
 * 被谁用：viewmodels/EditorVM。
 *
 * 线程与生命周期约定：
 * - 通过 `setTimeout(0)` 分带/分块让出事件循环，避免阻塞渲染与 UI 交互；
 * - 每次 `schedule()` / `cancel()` / `reset()` 自增 `histoJob`，作废过期异步采样。
 */
import { image } from '@kit.ImageKit';

/** 直方图分箱数（与桌面版一致）。 */
export const HISTO_BINS = 64;
/** 直方图采样步长：每 4 个像素取 1（水平方向）。 */
const HISTO_SAMPLE_STEP = 4;
/** 直方图分块行数：每次 setTimeout(0) 只扫这么多行，避免阻塞出图。 */
const HISTO_ROWS_PER_TICK = 48;

/** 直方图采样器与宿主 `EditorVM` 之间的契约：读取当前成片像素图并回写可观察版本号与峰值。 */
export interface HistogramHost {
  getPixmap: () => image.PixelMap | null;
  onUpdated: (max: number) => void;
}

/** 异步 RGB 直方图采样器。 */
export class EditorHistogramWorker {
  private readonly host: HistogramHost;
  private histoR: Uint16Array = new Uint16Array(HISTO_BINS);
  private histoG: Uint16Array = new Uint16Array(HISTO_BINS);
  private histoB: Uint16Array = new Uint16Array(HISTO_BINS);
  private histoBuf: ArrayBuffer | null = null;
  private histoW: number = 0;
  private histoH: number = 0;
  private histoTimer: number = -1;
  private histoJob: number = 0;

  constructor(host: HistogramHost) {
    this.host = host;
  }

  /** 直方图 bin 数（画布按它切列）。 */
  getBins(): number {
    return HISTO_BINS;
  }

  /** 直方图 R 通道（HISTO_BINS 个 bin）。 */
  getR(): Uint16Array {
    return this.histoR;
  }

  /** 直方图 G 通道（HISTO_BINS 个 bin）。 */
  getG(): Uint16Array {
    return this.histoG;
  }

  /** 直方图 B 通道（HISTO_BINS 个 bin）。 */
  getB(): Uint16Array {
    return this.histoB;
  }

  /** 直方图：出图后 setTimeout(0) 起一个分块统计，避免阻塞渲染线程。 */
  schedule(): void {
    if (this.histoTimer >= 0) clearTimeout(this.histoTimer);
    this.histoTimer = setTimeout((): void => {
      this.histoTimer = -1;
      this.runHistogram();
    }, 0);
  }

  /** 取消挂起定时器并作废在飞采样任务。 */
  cancel(): void {
    if (this.histoTimer >= 0) {
      clearTimeout(this.histoTimer);
      this.histoTimer = -1;
    }
    this.histoJob++;
  }

  /** 作废在飞任务、清零三通道计数并通知宿主刷新版本。 */
  reset(): void {
    this.cancel();
    this.histoR.fill(0);
    this.histoG.fill(0);
    this.histoB.fill(0);
    this.host.onUpdated(0);
  }

  /**
   * 读成片像素 → 分块统计 R/G/B 三通道（各 64 bin），统计完通知宿主 bump histoVersion。
   * v0.47.6：不再整帧 `readPixelsToBuffer`。按 4 条横向窄带（各 h/16 行）用
   * `readPixels(area)` 只回读约 1/4 字节，再按 1/4 行距均匀采样，样本数与旧实现相同。
   * 任一带失败就退回整帧读取（老设备/格式不支持时仍有直方图）。
   */
  private runHistogram(): void {
    const pixmap = this.host.getPixmap();
    if (pixmap === null) return;
    const info = pixmap.getImageInfoSync();
    const w = info.size.width;
    const h = info.size.height;
    if (w <= 0 || h <= 0) return;
    const job = ++this.histoJob;
    const bands = 4;
    const rowsPerBand = Math.max(1, Math.floor(h / (bands * 4)));
    const need = w * rowsPerBand * 4;
    if (this.histoBuf === null || this.histoBuf.byteLength < need) {
      this.histoBuf = new ArrayBuffer(need);
    }
    this.histoW = w;
    this.histoH = h;
    this.histoR.fill(0);
    this.histoG.fill(0);
    this.histoB.fill(0);
    const buf = this.histoBuf;
    const readBand = (index: number): void => {
      if (job !== this.histoJob) return;
      if (index >= bands) {
        this.finishHistogram(job);
        return;
      }
      const y = Math.min(h - rowsPerBand, Math.floor(index * h / bands));
      const area: image.PositionArea = {
        pixels: buf,
        offset: 0,
        stride: w * 4,
        region: { x: 0, y: y, size: { width: w, height: rowsPerBand } }
      };
      pixmap.readPixels(area)
        .then((): void => {
          if (job !== this.histoJob) return;
          this.tallyBand(new Uint8Array(buf, 0, need), w, rowsPerBand);
          setTimeout((): void => readBand(index + 1), 0);
        })
        .catch((): void => {
          if (job !== this.histoJob) return;
          this.runHistogramFull(pixmap, w, h, job);
        });
    };
    readBand(0);
  }

  /** 回退路径：整帧 `readPixelsToBuffer` + 每 4 像素采样（与 v0.47.5 相同）。 */
  private runHistogramFull(pixmap: image.PixelMap, w: number, h: number, job: number): void {
    const need = w * h * 4;
    const buf = new ArrayBuffer(need);
    pixmap.readPixelsToBuffer(buf)
      .then((): void => {
        if (job !== this.histoJob) return;
        this.tallyHistogram(buf, w, h, job);
      })
      .catch((): void => { /* 读取失败（像素图被替换）就跳过这一轮 */ });
  }

  /** 一条窄带的全部像素（行内不跳样，靠“只读 1/4 行”控制总量）。 */
  private tallyBand(px: Uint8Array, w: number, rows: number): void {
    const bins = HISTO_BINS;
    for (let y = 0; y < rows; y++) {
      let i = y * w * 4;
      for (let x = 0; x < w; x++) {
        const r = px[i];
        const g = px[i + 1];
        const b = px[i + 2];
        this.histoR[(r * bins) >> 8]++;
        this.histoG[(g * bins) >> 8]++;
        this.histoB[(b * bins) >> 8]++;
        i += 4;
      }
    }
  }

  /** 三通道共用的峰值，保证叠加时各通道尺度一致；然后通知宿主 bump 版本号。 */
  private finishHistogram(job: number): void {
    if (job !== this.histoJob) return;
    const bins = HISTO_BINS;
    let max = 0;
    for (let k = 0; k < bins; k++) {
      if (this.histoR[k] > max) max = this.histoR[k];
      if (this.histoG[k] > max) max = this.histoG[k];
      if (this.histoB[k] > max) max = this.histoB[k];
    }
    this.host.onUpdated(max);
  }

  /** 分块扫描：每轮只扫 HISTO_ROWS_PER_TICK 行，行间让出事件循环。 */
  private tallyHistogram(buf: ArrayBuffer, w: number, h: number, job: number): void {
    const px = new Uint8Array(buf);
    this.histoR.fill(0);
    this.histoG.fill(0);
    this.histoB.fill(0);
    const bins = HISTO_BINS;
    let yFrom = 0;
    const tick = (): void => {
      if (job !== this.histoJob) return;
      const yTo = Math.min(h, yFrom + HISTO_ROWS_PER_TICK);
      for (let y = yFrom; y < yTo; y++) {
        let i = y * w * 4;
        for (let x = 0; x < w; x += HISTO_SAMPLE_STEP) {
          const r = px[i];
          const g = px[i + 1];
          const b = px[i + 2];
          this.histoR[(r * bins) >> 8]++;
          this.histoG[(g * bins) >> 8]++;
          this.histoB[(b * bins) >> 8]++;
          i += HISTO_SAMPLE_STEP * 4;
        }
      }
      yFrom = yTo;
      if (yFrom < h) {
        setTimeout(tick, 0);
        return;
      }
      this.finishHistogram(job);
    };
    setTimeout(tick, 0);
  }
}
