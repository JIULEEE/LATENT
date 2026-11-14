/**
 * 做什么：样张矩阵（「设置 › 诊断 › 样张矩阵」）的数据与渲染。
 *         同一张测试图 × 每一支可见胶片 / 每一种相纸 / 每一个片门边框 / 每一种滤镜，
 *         320 px 长边串行出图，落盘 `filesDir/sample-matrix/<key>.jpg`。
 * 依赖谁：engineService（会话 API）、resourceService（首次进入时部署 + init）、
 *         model/materials（胶片/相纸）、model/frameParams（片门边框）、
 *         model/cameraFilters（滤镜）、model/shootParams。
 *
 * ★ v0.30.x 全量口径（用户 2026-11-05：「样张矩阵里面数量不对」）：
 *   胶片 = 市场配置里可见且 available 的全部（27 支，用户隐藏的除外）；
 *   相纸 = `ALL_PAPERS` 全部 7 种（profile 都在，4 种只是产品上标了「v1.1 开放」，
 *          矩阵的职责正是把「能渲但还没开放」也照实渲出来，所以不按 available 过滤）；
 *   边框 = `FRAME_FORMATS` 全部 10 个；滤镜 = `CAMERA_FILTERS` 全部 9 个。
 *   旧版 `MATRIX_FILM_LIMIT = 6` 已删除——6 支只剩 v0.15 的历史，卡片数与市场对不上。
 * 被谁用：pages/SampleMatrixPage.ets。
 *
 * 三条硬约束（都来自引擎，不是选择）：
 * 1) `params.cpp` 的 `set_params` 显式跳过 `film_stock` / `print_stock`
 *    （`if (kv.first == "film_stock" || kv.first == "print_stock") continue;`），
 *    所以**每一格都重开 openSession**，绝不靠 setSessionParams 换片基/相纸；
 * 2) `camera_filter` 是 SHOOT 层，同样只能随 openSession 下发；
 * 3) 会话一次只开一个、渲完立刻 closeSession：800T 这类会在 open 时
 *    `std::bad_alloc`（`SPK_ERR_RESOURCE`）的片基，必须照实记为失败格，
 *    不能让残留会话把后面的格子一起拖死。
 *
 * 为什么不复用 filmPreviewService：那个服务的缓存键/生命周期绑在编辑器的
 * 「当前照片」上，而这里要的是固定测试图 + 全量矩阵，混用会互相清缓存。
 */
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { closeSession, engineStatusAsync, initEngine, openSession, renderSession } from './engineService';
import { ensureResourcesAsync } from './resourceService';
import {
  ALL_FILMS, ALL_PAPERS, DEFAULT_FILM_ID, FilmStock, defaultPaperFor, findPaper, isCompatible
} from '../model/materials';
import { CAMERA_FILTERS } from '../model/cameraFilters';
import { FRAME_FORMATS, FrameFormat } from '../model/frameParams';
import { shootDefaultsFor } from '../model/shootParams';
import { PreparedImage, prepareImageAsync, scalePrepared } from './imageService';
import { LogService } from './logService';
import { RenderParams } from '../model/types';

const TAG = 'sample_matrix';
/** 测试图 rawfile 名（测试报告 生成，蓝天 + 绿植 + 暖高光 + 灰阶）。 */
const SAMPLE_RAWFILE = 'sample_matrix.jpg';
const THUMB_LONG_EDGE = 320;
/**
 * 引擎 `preview_long_edge` 的合法区间是 800–8192（`params.cpp` kFields）。
 * 源图只有 320 px，引擎不会放大，所以给量程下限即可。
 */
const PARAM_LONG_EDGE = 800;
const JPEG_QUALITY = 85;

export type MatrixGroup = 'film' | 'paper' | 'frame' | 'filter';
export type CellState = 'idle' | 'running' | 'done' | 'fail';

export interface MatrixCell {
  /** 组内唯一键，也是落盘文件名（不含扩展名）。 */
  key: string;
  group: MatrixGroup;
  /** 主标签：胶片名 / 相纸名 / 滤镜名。 */
  label: string;
  /** 副标签：这一格真正下发的「胶片 · 相纸」或滤镜说明。 */
  detail: string;
  filmId: string;
  paperId: string;
  filterId: string;
  /** 片门/边框 id（`FRAME_FORMATS`）；空串 = 不套边框。 */
  frameId: string;
  state: CellState;
  /** 本地 jpg 绝对路径；空串 = 还没出图。 */
  path: string;
  /** Image 组件直接吃的 `file://` 串；避免在 build() 里拼字符串。 */
  thumb: string;
  elapsedMs: number;
  /** 失败原文（`stage: error`），不翻译、不回退封面。 */
  error: string;
}

export interface MatrixRenderResult {
  ok: boolean;
  path: string;
  elapsedMs: number;
  wallMs: number;
  /** 失败时的 `stage`（open / render / jpeg / prepare / exception）。 */
  stage: string;
  error: string;
}

export interface MatrixPrepareResult {
  ok: boolean;
  error: string;
  width: number;
  height: number;
}

function messageOf(error: Object): string {
  return error instanceof Error ? error.message : String(error);
}

/** 矩阵的一行：一次渲染请求（不含 UI 状态）。 */
export interface MatrixRequest {
  key: string;
  filmId: string;
  paperId: string;
  filterId: string;
  /** 空串 = 不套片门；其余必须是 `FRAME_FORMATS` 的 id。 */
  frameId: string;
}

// ---------------------------------------------------------------------------
// 矩阵清单（纯函数，页面只负责渲染）
// ---------------------------------------------------------------------------

function cellOf(group: MatrixGroup, key: string, label: string, detail: string,
  filmId: string, paperId: string, filterId: string, frameId: string): MatrixCell {
  return {
    key: key,
    group: group,
    label: label,
    detail: detail,
    filmId: filmId,
    paperId: paperId,
    filterId: filterId,
    frameId: frameId,
    state: 'idle',
    path: '',
    thumb: '',
    elapsedMs: 0,
    error: ''
  };
}

/**
 * 胶片区：**当前可见**的全部 available 胶片 × 它自己的 `defaultPaperFor`（黑白片→黑白纸）。
 * `visibleIds` 来自 `marketConfig.visibleIds('film')`（用户顺序 + 隐藏集合）；
 * 不传或为空时退回 `ALL_FILMS` 全量（冷启动 preferences 还没热起来也不会少格）。
 */
export function buildFilmCells(visibleIds?: string[]): MatrixCell[] {
  const cells: MatrixCell[] = [];
  if (visibleIds !== undefined && visibleIds.length > 0) {
    for (const id of visibleIds) {
      const film = filmOf(id);
      if (film === null || !film.available) continue;
      const paper = defaultPaperFor(film);
      const cell = cellOf('film', `film_${film.id}`, film.name,
        `${film.brand} · ${paper.name}`, film.id, paper.id, '', '');
      // v0.47「无」没有胶片成像可渲：格子里写明不适用，不当作失败。
      if (film.id === 'none') { cell.state = 'done'; cell.detail = '不适用（无胶片）'; }
      cells.push(cell);
    }
    return cells;
  }
  for (const film of ALL_FILMS) {
    if (!film.available) continue;
    const paper = defaultPaperFor(film);
    const cell = cellOf('film', `film_${film.id}`, film.name,
      `${film.brand} · ${paper.name}`, film.id, paper.id, '', '');
    if (film.id === 'none') { cell.state = 'done'; cell.detail = '不适用（无胶片）'; }
    cells.push(cell);
  }
  return cells;
}

/**
 * 相纸区：`ALL_PAPERS` **全部 7 种** × 工艺匹配的胶片（彩色纸 → Portra 400，黑白纸 → 第一支黑白片）。
 *
 * 为什么不按 `available` 过滤：7 份 profile 都在（`rawfile/spk/profiles/` 34 = 27 胶片 + 7 相纸），
 * 引擎能渲；`available: false` 只是产品口径的「v1.1 开放」。矩阵是诊断页，
 * 正是要提前把 4 张未开放纸渲出来看色彩，用户要的汇总行也是「相纸 7」。
 * 真渲不出来会落在失败清单里，不会被静默跳过。
 */
export function buildPaperCells(): MatrixCell[] {
  const cells: MatrixCell[] = [];
  const colorFilm = DEFAULT_FILM_ID;
  const bwFilm = firstAvailableBwFilm();
  for (const paper of ALL_PAPERS) {
    const filmId = paper.process === 'B&W' ? bwFilm : colorFilm;
    if (filmId.length === 0) continue;
    // v0.46.1 / FR-140：样张矩阵只出合法组合（isCompatible 闸），工艺不匹配的格子不生成。
    const film = filmOf(filmId);
    if (film === null || !isCompatible(film, paper)) continue;
    cells.push(cellOf('paper', `paper_${paper.id}`, paper.name,
      `${paper.kindLabel} · ${filmId}`, filmId, paper.id, '', ''));
  }
  return cells;
}

/** 边框区：`FRAME_FORMATS` 全部 10 个片门 × 默认胶片/相纸。 */
export function buildFrameCells(): MatrixCell[] {
  const cells: MatrixCell[] = [];
  const paper = findPaper(defaultPaperForFilmId());
  const paperId = paper === null ? '' : paper.id;
  for (const fmt of FRAME_FORMATS) {
    cells.push(cellOf('frame', `frame_${fmt.id}`, fmt.label,
      `${fmt.acrossMm} × ${fmt.alongMm} mm · ${DEFAULT_FILM_ID}`, DEFAULT_FILM_ID, paperId, '', fmt.id));
  }
  return cells;
}

/** 滤镜区：每种滤镜 ×（默认胶片 + 默认相纸）。 */
export function buildFilterCells(): MatrixCell[] {
  const cells: MatrixCell[] = [];
  const paper = findPaper(defaultPaperForFilmId());
  const paperId = paper === null ? '' : paper.id;
  for (const filter of CAMERA_FILTERS) {
    const key = filter.id.length === 0 ? 'filter_none' : `filter_${filter.id}`;
    cells.push(cellOf('filter', key, filter.name, `${filter.note} · ${DEFAULT_FILM_ID}`,
      DEFAULT_FILM_ID, paperId, filter.id, ''));
  }
  return cells;
}

function defaultPaperForFilmId(): string {
  for (const film of ALL_FILMS) {
    if (film.id === DEFAULT_FILM_ID) return defaultPaperFor(film).id;
  }
  return '';
}

function firstAvailableBwFilm(): string {
  for (const film of ALL_FILMS) {
    if (film.available && film.kind === 'bw-negative') return film.id;
  }
  return '';
}

export function isBwFilm(filmId: string): boolean {
  for (const film of ALL_FILMS) {
    if (film.id === filmId) return film.kind === 'bw-negative';
  }
  return false;
}

export function filmOf(filmId: string): FilmStock | null {
  for (const film of ALL_FILMS) {
    if (film.id === filmId) return film;
  }
  return null;
}

// ---------------------------------------------------------------------------
// 片门几何（与 filmPreviewService 同一口径，独立一份避免动那个文件）
// ---------------------------------------------------------------------------

/**
 * 引擎口径的「宽/高」：`FRAME_FORMATS.ratio` 是 along/across，所以取倒数。
 * 135 的 1.492 → 0.67（竖着送），与 `overscan` 的报错文案一致。
 */
function frameRatio(frameId: string): number {
  for (let i = 0; i < FRAME_FORMATS.length; i++) {
    const fmt: FrameFormat = FRAME_FORMATS[i];
    if (fmt.id === frameId && fmt.ratio > 0) return 1 / fmt.ratio;
  }
  return 0;
}

/** 居中裁到 `ratio = 宽/高`（两边取偶）；已经同形时原样返回。 */
function cropToFrame(prepared: PreparedImage, frameId: string): PreparedImage {
  const ratio = frameRatio(frameId);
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
    bits: 8,
    nativeToken: '',
    dynamicRange: 'sdr8'
  };
}

// ---------------------------------------------------------------------------
// 渲染服务
// ---------------------------------------------------------------------------

export class SampleMatrixService {
  private small: PreparedImage | null = null;
  private dir: string = '';
  private logPath: string = '';
  private filesDir: string = '';
  private resourcesDir: string = '';

  /**
   * 一次性的准备：部署引擎资源（幂等）→ init（已 init 过就跳过）→ 解码测试图并缩到 320 px。
   * 失败原因原样返回，页面直接显示红字，不做任何自动回退。
   */
  async prepare(context: common.UIAbilityContext): Promise<MatrixPrepareResult> {
    this.filesDir = context.filesDir;
    this.dir = `${context.filesDir}/sample-matrix`;
    this.logPath = `${context.filesDir}/latent.log`;
    try {
      fs.mkdirSync(this.dir, true);
    } catch (error) {
      // 目录已存在
    }
    try {
      const resources = await ensureResourcesAsync(context);
      this.resourcesDir = resources.dir;
    } catch (error) {
      return { ok: false, error: `资源部署: ${messageOf(error)}`, width: 0, height: 0 };
    }
    if (!(await this.engineReady())) {
      let init = await initEngine(this.resourcesDir);
      if (!init.ok) {
        return { ok: false, error: `引擎 init ${init.stage ?? '?'}: ${init.error ?? 'failed'}`,
          width: 0, height: 0 };
      }
    }
    try {
      const raw = context.resourceManager.getRawFileContentSync(SAMPLE_RAWFILE);
      const buffer = raw.buffer.slice(raw.byteOffset, raw.byteOffset + raw.byteLength) as ArrayBuffer;
      this.small = scalePrepared(await prepareImageAsync(buffer), THUMB_LONG_EDGE);
    } catch (error) {
      return { ok: false, error: `测试图: ${messageOf(error)}`, width: 0, height: 0 };
    }
    LogService.append(this.logPath, TAG,
      `prepare ok ${this.small.width}x${this.small.height} dir=${this.dir}`);
    return { ok: true, error: '', width: this.small.width, height: this.small.height };
  }

  /**
   * v0.55.0 leftover / 项 4：`engineStatus` 在 native 里要拿 `g_mu`，后台预热 / 预览渲染持锁时
   * UI 线程同步调会卡住。改用 TaskPool 版（`engineStatusAsync`），语义不变：失败 = 未就绪。
   */
  private async engineReady(): Promise<boolean> {
    try {
      return (await engineStatusAsync()).ok;
    } catch (error) {
      return false;
    }
  }

  /**
   * 渲一格：openSession（带 film/print/camera_filter）→ render('live') → jpg → closeSession。
   * **任何失败都返回 ok:false + 原始 stage/error**，不抛异常、不重试、不回退。
   */
  async render(request: MatrixRequest): Promise<MatrixRenderResult> {
    const started = Date.now();
    const prepared = this.small;
    if (prepared === null) {
      return this.failed('prepare', '测试图未就绪', started);
    }
    // 边框格：先居中裁到片门形状，否则引擎直接拒
    // （`overscan: a 214 x 320 frame is not the 135_half gate's shape (24 x 18); crop the picture to the gate first`）。
    const small = request.frameId.length > 0 ? cropToFrame(prepared, request.frameId) : prepared;
    const film = filmOf(request.filmId);
    const shoot = film === null ? null : shootDefaultsFor(film);
    const params: RenderParams = {
      input_color_space: 'sRGB',
      output_color_space: 'sRGB',
      film_stock: request.filmId,
      print_stock: request.paperId,
      preview_long_edge: PARAM_LONG_EDGE,
      camera_filter: request.filterId,
      // 颗粒/光晕按该胶片自己的默认值下发，否则各格共用引擎默认值、彼此雷同。
      grain_active: shoot === null ? true : shoot.grain_active,
      grain_amount: shoot === null ? 1.0 : shoot.grain_amount,
      grain_sublayers_active: true,
      halation_active: shoot === null ? false : shoot.halation_active,
      halation_amount: shoot === null ? 0 : shoot.halation_amount,
      halation_boost_ev: 0
    };
    if (request.frameId.length > 0) {
      params.overscan_active = true;
      params.overscan_format = request.frameId;
    }
    let token = '';
    try {
      const opened = await openSession(small.rgba, small.width, small.height, this.logPath, params);
      if (!opened.ok || (opened.token ?? '').length === 0) {
        return this.failed(opened.stage ?? 'open', opened.error ?? 'failed', started);
      }
      token = opened.token ?? '';
      const report = await renderSession(token, 'live', false, this.logPath);
      if (!report.ok) {
        return this.failed(report.stage ?? 'render', report.error ?? 'failed', started);
      }
      const width = report.width ?? 0;
      const height = report.height ?? 0;
      const rgbaPath = report.rgba_path ?? '';
      if (width <= 0 || height <= 0 || rgbaPath.length === 0) {
        return this.failed('render', 'render 未返回像素', started);
      }
      const path = `${this.dir}/${request.key}.jpg`;
      await this.writeJpeg(rgbaPath, width, height, path);
      const elapsedMs = report.elapsed_ms ?? 0;
      const wallMs = Date.now() - started;
      LogService.append(this.logPath, TAG,
        `cell=${request.key} film=${request.filmId} print=${request.paperId} ` +
        `filter=${request.filterId.length === 0 ? '-' : request.filterId} ` +
        `frame=${request.frameId.length === 0 ? '-' : request.frameId} ` +
        `${width}x${height} elapsed_ms=${elapsedMs.toFixed(1)} wall_ms=${wallMs} path=${path}`);
      return { ok: true, path: path, elapsedMs: elapsedMs, wallMs: wallMs, stage: '', error: '' };
    } catch (error) {
      return this.failed('exception', messageOf(error), started);
    } finally {
      if (token.length > 0) {
        try {
          await closeSession(token);
        } catch (error) {
          LogService.append(this.logPath, TAG, `close ignored ${messageOf(error)}`);
        }
      }
    }
  }

  private failed(stage: string, error: string, started: number): MatrixRenderResult {
    LogService.append(this.logPath, TAG, `FAIL stage=${stage} error=${error}`);
    return {
      ok: false,
      path: '',
      elapsedMs: 0,
      wallMs: Date.now() - started,
      stage: stage,
      error: error
    };
  }

  /** rgba → jpg：与 filmPreviewService 同一套写法，独立一份避免动那个文件。 */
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

  /** 页面销毁：只摘引用。每格的会话已在 render() 的 finally 里关掉了。 */
  dispose(): void {
    this.small = null;
  }
}

/** 把一组格子里的某一格换成新状态，返回**新数组**（@Local 靠赋值触发重绘）。 */
export function withCellState(cell: MatrixCell, state: CellState, path: string,
  elapsedMs: number, error: string): MatrixCell {
  return {
    key: cell.key,
    group: cell.group,
    label: cell.label,
    detail: cell.detail,
    filmId: cell.filmId,
    paperId: cell.paperId,
    filterId: cell.filterId,
    frameId: cell.frameId,
    state: state,
    path: path,
    thumb: path.length > 0 ? `file://${path}` : '',
    elapsedMs: elapsedMs,
    error: error
  };
}

/** 在一组格子里定位 `key` 并把状态换掉；未命中时原样返回。 */
export function replaceCell(cells: MatrixCell[], key: string, state: CellState, path: string,
  elapsedMs: number, error: string): MatrixCell[] {
  const out: MatrixCell[] = [];
  for (const cell of cells) {
    out.push(cell.key === key ? withCellState(cell, state, path, elapsedMs, error) : cell);
  }
  return out;
}

/** 汇总：成功 / 失败 / 总数（顶部计数行用）。 */
export interface MatrixTally {
  done: number;
  failed: number;
  total: number;
}

export function tallyOf(cells: MatrixCell[]): MatrixTally {
  let done = 0;
  let failed = 0;
  for (const cell of cells) {
    if (cell.state === 'done') done++;
    else if (cell.state === 'fail') failed++;
  }
  return { done: done, failed: failed, total: cells.length };
}
