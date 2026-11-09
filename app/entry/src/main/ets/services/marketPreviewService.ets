/**
 * 做什么：市场「材料详情」的左右对比成片 —— 用内置样张（sample/default_scene.jpg）
 *         按当前胶片 / 相纸 / 片门真实渲染一张 560 px 级 JPEG，右侧显示它，左侧显示原图。
 *
 * 为什么独立服务（而不是复用 filmPreviewService）：
 * - 编辑器预览是「当前照片 × 每支胶片」的批量卡片，源图来自 EditorVM；
 *   市场详情只有一张「内置样张 × 当前材料」，生命周期完全跟着详情覆盖层开关；
 * - 市场页不进编辑器，也不能借用 EditorVM 的会话；这里自己开/关一个会话，
 *   一次只渲一张，切走即取消，不占着引擎内存。
 *
 * 与 filmPreviewService 相同的三个硬约束：
 * - **换片必须重建会话**：`params.cpp` 里 `film_stock`/`print_stock` 在 set_params 时被
 *   `continue` 跳过（只发增量不会换片），所以每个请求都 open → render → close，
 *   不做会话复用（详情页一次只渲一张，开一次会话的代价可以接受）。
 * - 失败吞掉只写日志 + 回一个 `ok=false` 的结果：详情页据此画降级块，绝不抛到 UI。
 * - 落盘 cache：`filesDir/market-previews/<kind>_<id>_<w>x<h>_<rev>.jpg`，
 *   同一材料再次进详情直接读盘，不重渲。
 *
 * 调用方：`pages/S7Market.ets`（detailId 变化 → `preview`，关覆盖层 → `cancel`）。
 */
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { closeSession, engineStatus, initEngine, openSession, renderSession } from './engineService';
import { DEFAULT_FILM_ID, defaultPaperFor, findFilm, findPaper, isCompatible } from '../model/materials';
import { shootDefaultsFor } from '../model/shootParams';
import { PreparedImage, prepareImage } from './imageService';
import { FRAME_FORMATS, FrameFormat } from '../model/frameParams';
import { ensureResources } from './resourceService';
import { LogService } from './logService';
import { RenderParams } from '../model/types';

const TAG = 'market_preview';
/** 详情对比图长边：需求 520–640，取中间 560（两端都是同一比例，左右并排对齐）。 */
/** 胶片详情送进引擎的样张长边：560 → 成品就是 560（需求 520–640）。 */
const SOURCE_EDGE_FILM = 560;
/** 片门要按门比例裁，裁完长边只剩 1/1.49；800 裁出来 533，落在 520–640 里。 */
const SOURCE_EDGE_FRAME = 800;
/**
 * 引擎 `preview_long_edge` 必须是 PRINT 层合法值（800–8192），源图只有 560 px，
 * 引擎不会凭空放大，给量程下限即可（同 filmPreviewService）。
 */
const PREVIEW_PARAM_LONG_EDGE = 800;
const JPEG_QUALITY = 88;
/** 内置样张（CC0，见 rawfile/sample/LICENSE.txt）。 */
const SAMPLE_RAWFILE = 'sample/default_scene.jpg';
/** 源图身份：换样张/改尺寸都要让旧缓存失效。 */
const SAMPLE_ID = 'default_scene';
const CACHE_VERSION = 'v1';

/** 'film' = 胶片细则；'paper' = 相纸（该胶片 × 该纸）；'frame' = 片门（带门成片）。 */
export type MarketPreviewKind = 'film' | 'paper' | 'frame';

export interface MarketPreviewRequest {
  kind: MarketPreviewKind;
  /** film：胶片 id；paper：相纸 id；frame：片门 id（必须与 FRAME_FORMATS 一致）。 */
  id: string;
  /** paper/frame 用哪支胶片做底；'film' 模式下忽略。 */
  baseFilmId: string;
}

export interface MarketPreviewResult {
  kind: MarketPreviewKind;
  id: string;
  ok: boolean;
  path: string;
  width: number;
  height: number;
  /** 引擎 render 的耗时（ms），缓存命中为 0。 */
  elapsedMs: number;
  /** 命中内存/磁盘缓存（没有重新开会话）。 */
  cached: boolean;
  error: string;
}

interface CachedEntry {
  path: string;
  width: number;
  height: number;
}

function messageOf(error: Object): string {
  return error instanceof Error ? error.message : String(error);
}

/** FNV-1a 短哈希：只做缓存键，不要求抗碰撞。 */
function shortHash(text: string): string {
  let hash = 0x811c9dc5;
  for (let i = 0; i < text.length; i++) {
    hash = hash ^ text.charCodeAt(i);
    hash = Math.imul(hash, 0x01000193) >>> 0;
  }
  return hash.toString(16).padStart(8, '0');
}

class MarketPreviewService {
  private dir: string = '';
  private logPath: string = '';
  /** 引擎资源目录（`ensureResources` 的落点）：市场页可能没进过编辑器，要自己 init 一次。 */
  private context: common.UIAbilityContext | null = null;
  private resourcesDir: string = '';
  private engineChecked: boolean = false;
  /** 内置样张缩过的版本；第一次请求时才解码（避开市场首帧）。 */
  private source: PreparedImage | null = null;
  /** 解码过的原始样张（换尺寸重切时不必再读 rawfile）。 */
  private raw: ArrayBuffer | null = null;
  /** `source` 当时用的长边：片门要 800、胶片 560，小了就重切一次。 */
  private sourceEdge: number = 0;
  private sourceError: string = '';
  private sourceKey: string = '';
  /** 内存成品表：键 = rev|kind|id|baseFilmId。 */
  private paths: Map<string, CachedEntry> = new Map<string, CachedEntry>();
  /** 最新请求（单槽）：用户连点不同材料时只渲最后一张。 */
  private pending: MarketPreviewRequest | null = null;
  private running: boolean = false;
  /** 每次 cancel/换请求 +1；在飞任务回来时对不上就丢弃结果。 */
  private epoch: number = 0;
  private onResult: ((result: MarketPreviewResult) => void) | null = null;

  /**
   * 请求一张对比成片。命中内存/磁盘缓存时同步回调（`cached=true`），
   * 否则排队渲染；同一个 key 重复请求是廉价的。
   */
  preview(context: common.UIAbilityContext, logPath: string, req: MarketPreviewRequest,
          onResult: (result: MarketPreviewResult) => void): void {
    this.logPath = logPath;
    this.context = context;
    // 只定目录，不在这里解码：样张解码 + 缩放要 100 ms 级，放在同步路径上会让详情打开卡一下。
    this.dir = `${context.filesDir}/market-previews`;
    this.onResult = onResult;
    const key = this.keyOf(req);

    const hit = this.paths.get(key);
    if (hit !== undefined) {
      LogService.append(this.logPath, TAG, `hit kind=${req.kind} id=${req.id} base=${req.baseFilmId}`);
      onResult(this.resultOf(req, hit, true, 0));
      return;
    }

    const disk = this.findOnDisk(req);
    if (disk !== null) {
      this.paths.set(key, disk);
      LogService.append(this.logPath, TAG, `disk kind=${req.kind} id=${req.id} path=${disk.path}`);
      onResult(this.resultOf(req, disk, true, 0));
      return;
    }

    this.pending = req;
    // 作废正在跑的那次：它的结果属于旧材料，写进缓存/UI 只会串味。
    this.epoch++;
    this.pump();
  }

  /** 关掉详情覆盖层：丢掉待办、丢弃在飞结果（会话由那次任务自己关）。 */
  cancel(): void {
    this.pending = null;
    this.onResult = null;
    this.epoch++;
  }

  /** 页面销毁：连源图与成品表一起摘掉。 */
  dispose(): void {
    this.cancel();
    this.source = null;
    this.raw = null;
    this.sourceEdge = 0;
    this.sourceError = '';
    this.sourceKey = '';
    this.paths.clear();
    this.dir = '';
    this.context = null;
    this.engineChecked = false;
  }

  // -------------------------------------------------------------------------
  // 队列：同一时刻最多一个任务
  // -------------------------------------------------------------------------

  private pump(): void {
    if (this.running || this.pending === null) return;
    const req = this.pending;
    this.pending = null;
    this.running = true;
    const epoch = this.epoch;
    this.run(req, epoch).finally(() => {
      this.running = false;
      this.pump();
    });
  }

  private async run(req: MarketPreviewRequest, epoch: number): Promise<void> {
    const key = this.keyOf(req);
    // 文件名里的 rev 要在开渲时就钉住：渲染期间用户可能切到片门详情，把源图换成 800。
    const rev = this.revOf();
    const started = Date.now();
    let token = '';
    try {
      const base = this.prepareSource(req);
      if (base === null) throw new Error(this.sourceError.length > 0 ? this.sourceError : 'no source');
      await this.ensureEngine();
      // 片门要求送进来的画幅与门同形，否则引擎直接拒渲染（同 filmPreviewService）。
      const small = req.kind === 'frame' ? cropPrepared(base, frameCropRatio(req.id)) : base;
      try {
        fs.mkdirSync(this.dir, true);
      } catch (error) {
        // 目录已存在
      }
      const params = this.paramsFor(req);
      const opened = await openSession(small.rgba, small.width, small.height, this.logPath, params);
      if (!opened.ok || (opened.token ?? '').length === 0) {
        throw new Error(`${opened.stage ?? 'open'}: ${opened.error ?? 'failed'}`);
      }
      token = opened.token ?? '';
      const report = await renderSession(token, 'live', false, this.logPath);
      if (!report.ok) throw new Error(`${report.stage ?? 'render'}: ${report.error ?? 'failed'}`);
      const width = report.width ?? 0;
      const height = report.height ?? 0;
      const rgbaPath = report.rgba_path ?? '';
      if (width <= 0 || height <= 0 || rgbaPath.length === 0) throw new Error('render 未返回像素');
      const path = `${this.dir}/${req.kind}_${req.id}_${width}x${height}_${rev}.jpg`;
      await this.writeJpeg(rgbaPath, width, height, path);
      if (epoch !== this.epoch) {
        // 用户已经切走/换材料：文件留在盘上（下次按 rev 命中），结果不回 UI。
        return;
      }
      const entry: CachedEntry = { path: path, width: width, height: height };
      this.paths.set(key, entry);
      LogService.append(this.logPath, TAG,
        `render kind=${req.kind} id=${req.id} base=${req.baseFilmId} ${width}x${height} ` +
        `elapsed_ms=${(report.elapsed_ms ?? 0).toFixed(1)} wall_ms=${Date.now() - started}`);
      this.notify(this.resultOf(req, entry, false, report.elapsed_ms ?? 0));
    } catch (error) {
      const msg = messageOf(error);
      LogService.append(this.logPath, TAG,
        `fail kind=${req.kind} id=${req.id} base=${req.baseFilmId} ${msg}`);
      console.error(`${TAG} fail kind=${req.kind} id=${req.id} ${msg}`);
      if (epoch === this.epoch) {
        const failed: MarketPreviewResult = {
          kind: req.kind, id: req.id, ok: false, path: '', width: 0, height: 0,
          elapsedMs: 0, cached: false, error: msg
        };
        this.notify(failed);
      }
    } finally {
      if (token.length > 0) {
        try {
          await closeSession(token);
        } catch (error) {
          // 关会话失败不影响任何用户可见状态
        }
      }
    }
  }

  // -------------------------------------------------------------------------
  // 源图 / 参数
  // -------------------------------------------------------------------------

  private ensureSource(context: common.UIAbilityContext, edge: number): void {
    this.dir = `${context.filesDir}/market-previews`;
    if (this.sourceError.length > 0) return;
    // 已有源图且不比这次要的小，就不再解码（560↔800 之间会重切一次，约 100 ms）。
    if (this.source !== null && this.sourceEdge >= Math.floor(edge * 0.95)) return;
    try {
      if (this.raw === null) {
        const raw = context.resourceManager.getRawFileContentSync(SAMPLE_RAWFILE);
        this.raw = raw.buffer.slice(raw.byteOffset, raw.byteOffset + raw.byteLength) as ArrayBuffer;
      }
      const buffer = this.raw;
      const prepared = prepareImage(buffer, edge);
      this.source = prepared;
      this.sourceEdge = prepared.width >= prepared.height ? prepared.width : prepared.height;
      this.sourceKey = `${prepared.width}x${prepared.height}`;
      LogService.append(this.logPath, TAG,
        `source ${this.sourceKey} raw_bytes=${buffer.byteLength} edge=${edge}`);
    } catch (error) {
      this.sourceError = messageOf(error);
      LogService.append(this.logPath, TAG, `source fail ${this.sourceError}`);
      console.error(`${TAG} source fail ${this.sourceError}`);
    }
  }

  /**
   * 取源图；`run()` 可能在另一个请求把 source 换成别的尺寸之后才开始，所以在这里再校一次
   * （`ensureSource` 对「已经够大」是零成本返回）。
   */
  private prepareSource(req: MarketPreviewRequest): PreparedImage | null {
    const context = this.context;
    if (context !== null) this.ensureSource(context, sourceEdgeFor(req));
    return this.source;
  }

  /**
   * 市场页可以不进编辑器就直接看详情，而引擎只在 EditorVM.boot / 样张矩阵里 init 过。
   * 没 init 就 openSession 会以 `not initialised` 失败（看起来像「本机渲染失败」）。
   * 这里按 `engineStatus().ok` 判断，缺了就把资源和 init 补齐（已 init 过就只读一次状态）。
   */
  private async ensureEngine(): Promise<void> {
    if (this.engineChecked) return;
    let ready = false;
    try {
      ready = engineStatus().ok;
    } catch (error) {
      ready = false;
    }
    if (ready) {
      this.engineChecked = true;
      return;
    }
    const context = this.context;
    if (context === null) throw new Error('engine 未 init，且没有 context');
    const started = Date.now();
    if (this.resourcesDir.length === 0) {
      this.resourcesDir = ensureResources(context).dir;
    }
    const init = await initEngine(this.resourcesDir);
    if (!init.ok) throw new Error(`engine init ${init.stage ?? '?'}: ${init.error ?? 'failed'}`);
    this.engineChecked = true;
    LogService.append(this.logPath, TAG,
      `engine init wall_ms=${Date.now() - started} resources=${this.resourcesDir}`);
  }

  /** 每个请求都带全量参数（换片换会话，不做增量 setParams）。 */
  private paramsFor(req: MarketPreviewRequest): RenderParams {
    const stockId = req.kind === 'film' ? req.id : req.baseFilmId;
    const film = findFilm(stockId);
    if (film === null) throw new Error(`unknown film ${stockId}`);
    let print = defaultPaperFor(film).id;
    if (req.kind === 'paper') {
      const paper = findPaper(req.id);
      if (paper === null) throw new Error(`unknown paper ${req.id}`);
      // 彩色 × 黑白纸物理上不成立，引擎会报 profile 不匹配；这里先判掉。
      if (!isCompatible(film, paper)) throw new Error(`incompatible ${stockId} x ${req.id}`);
      print = paper.id;
    }
    const shoot = shootDefaultsFor(film);
    const params: RenderParams = {
      input_color_space: 'sRGB',
      output_color_space: 'sRGB',
      // v0.47：「无」没有 profile，引擎仍加载一支真实卷，成像由 film_bypass 旁路。
      film_stock: stockId === 'none' ? DEFAULT_FILM_ID : stockId,
      film_bypass: stockId === 'none',
      print_stock: print,
      preview_long_edge: PREVIEW_PARAM_LONG_EDGE,
      grain_active: shoot.grain_active,
      grain_amount: shoot.grain_amount,
      grain_sublayers_active: shoot.grain_sublayers_active,
      halation_active: shoot.halation_active,
      halation_amount: shoot.halation_amount,
      halation_boost_ev: shoot.halation_boost_ev
    };
    if (req.kind === 'frame') {
      params.overscan_active = true;
      params.overscan_format = req.id;
    }
    return params;
  }

  // -------------------------------------------------------------------------
  // 缓存键 / 落盘
  // -------------------------------------------------------------------------

  /** 源图世代：同一份内置样张 + 同一尺寸 + 同一实现版本。 */
  private revOf(): string {
    const hash = shortHash(`${SAMPLE_ID}|${this.sourceKey}|${CACHE_VERSION}`);
    return hash;
  }

  private keyOf(req: MarketPreviewRequest): string {
    return `${this.revOf()}|${req.kind}|${req.id}|${req.baseFilmId}`;
  }

  /** 同一 rev 下沿用磁盘成品（文件名里带 w x h，解析回来给详情页定比例）。 */
  private findOnDisk(req: MarketPreviewRequest): CachedEntry | null {
    if (this.revOf().length === 0 || this.dir.length === 0) return null;
    const prefix = `${req.kind}_${req.id}_`;
    const suffix = `_${this.revOf()}.jpg`;
    try {
      const names: string[] = fs.listFileSync(this.dir);
      for (let i = 0; i < names.length; i++) {
        const name = names[i];
        if (!name.startsWith(prefix) || !name.endsWith(suffix)) continue;
        const mid = name.substring(prefix.length, name.length - suffix.length);
        const parts = mid.split('x');
        const width = parts.length === 2 ? Number.parseInt(parts[0], 10) : 0;
        const height = parts.length === 2 ? Number.parseInt(parts[1], 10) : 0;
        return {
          path: `${this.dir}/${name}`,
          width: Number.isFinite(width) ? width : 0,
          height: Number.isFinite(height) ? height : 0
        };
      }
    } catch (error) {
      // 目录不存在：还没有任何成品
    }
    return null;
  }

  private async writeJpeg(rgbaPath: string, width: number, height: number, path: string): Promise<void> {
    const size = fs.statSync(rgbaPath).size;
    if (size <= 0) throw new Error('render rgba 为空');
    const buffer = new ArrayBuffer(size);
    const source = fs.openSync(rgbaPath, fs.OpenMode.READ_ONLY);
    try {
      fs.readSync(source.fd, buffer);
    } finally {
      fs.closeSync(source);
    }
    const pixelMap = image.createPixelMapSync(buffer, {
      size: { width: width, height: height },
      srcPixelFormat: image.PixelMapFormat.RGBA_8888,
      pixelFormat: image.PixelMapFormat.RGBA_8888,
      editable: false
    });
    const packer = image.createImagePacker();
    let out: fs.File | null = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    try {
      await packer.packToFile(pixelMap, out.fd, { format: 'image/jpeg', quality: JPEG_QUALITY });
    } catch (error) {
      if (out !== null) {
        fs.closeSync(out);
        out = null;
      }
      try {
        fs.unlinkSync(path);
      } catch (inner) {
        // 文件可能还没建出来
      }
      throw new Error(`jpeg: ${messageOf(error)}`);
    } finally {
      if (out !== null) fs.closeSync(out);
      await packer.release();
      pixelMap.release();
    }
  }

  // -------------------------------------------------------------------------
  // 结果
  // -------------------------------------------------------------------------

  private resultOf(req: MarketPreviewRequest, entry: CachedEntry, cached: boolean,
                   elapsedMs: number): MarketPreviewResult {
    return {
      kind: req.kind, id: req.id, ok: true, path: entry.path,
      width: entry.width, height: entry.height,
      elapsedMs: elapsedMs, cached: cached, error: ''
    };
  }

  private notify(result: MarketPreviewResult): void {
    const callback = this.onResult;
    if (callback !== null) callback(result);
  }
}

/** 全局单例：详情页的渲染资源跟市场页同寿命。 */
export const marketPreviewService: MarketPreviewService = new MarketPreviewService();

/** 片门要按门比例裁，源图得比成品大一号（见 SOURCE_EDGE_FRAME）。 */
function sourceEdgeFor(req: MarketPreviewRequest): number {
  return req.kind === 'frame' ? SOURCE_EDGE_FRAME : SOURCE_EDGE_FILM;
}

/**
 * 片门形状：`FRAME_FORMATS.ratio` 是 高/宽（along/across），
 * 引擎要的是 宽/高，且送进来的画幅必须与门同形（135 是 0.67，即竖着送）。
 */
function frameCropRatio(frameId: string): number {
  for (let i = 0; i < FRAME_FORMATS.length; i++) {
    const fmt: FrameFormat = FRAME_FORMATS[i];
    if (fmt.id === frameId && fmt.ratio > 0) return 1 / fmt.ratio;
  }
  return 0;
}

/** 居中裁到 `ratio = 宽/高`（两边取偶）；已经同形时原样返回。 */
function cropPrepared(prepared: PreparedImage, ratio: number): PreparedImage {
  if (ratio <= 0) return prepared;
  const w = prepared.width;
  const h = prepared.height;
  if (w <= 0 || h <= 0) return prepared;
  let cw = w;
  let ch = Math.round(w / ratio);
  if (ch > h) {
    ch = h;
    cw = Math.round(h * ratio);
  }
  cw -= cw % 2;
  ch -= ch % 2;
  if (cw <= 0 || ch <= 0 || (cw >= w && ch >= h)) return prepared;
  const x0 = Math.floor((w - cw) / 2);
  const y0 = Math.floor((h - ch) / 2);
  const out = new ArrayBuffer(cw * ch * 4);
  const src = new Uint8Array(prepared.rgba);
  const dst = new Uint8Array(out);
  const rowBytes = cw * 4;
  for (let y = 0; y < ch; y++) {
    const from = ((y0 + y) * w + x0) * 4;
    dst.set(src.subarray(from, from + rowBytes), y * rowBytes);
  }
  return {
    rgba: out,
    width: cw,
    height: ch,
    sourcePixels: prepared.sourcePixels,
    budgetPixels: prepared.budgetPixels,
    downscaled: prepared.downscaled,
    // 这份是 8bit 预览，引擎输入永远不来自它：token 必须清空。
    bits: 8,
    nativeToken: '',
    dynamicRange: 'sdr8'
  };
}
