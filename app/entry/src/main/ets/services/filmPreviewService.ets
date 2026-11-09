/**
 * 做什么：为编辑器「胶片」行渲染「当前照片 × 每支胶片」的真实预览缩略图。
 *
 * 为什么要独立服务：
 * - 预览要的是每支胶片的**真实效果**，不能再拿厂商封面图糊弄（用户 2026-11-04）；
 * - 27 支一次全渲代价太大，所以只渲当前可见的几张（懒渲染），滑到右边再接着渲；
 * - 预览绝不能影响主画布：**第二个会话**（不复用 EditorVM 的 token）、320 px 级源图、
 *   串行队列一次只跑一个、所有错误吞掉只写日志。
 *
 * 缓存：`filesDir/film-previews/<id>_<w>x<h>_<rev>.jpg`。
 * `rev` = 照片身份 + 源图尺寸 + 相纸 + 模式 + 胶片的短哈希，换照片/换相纸自动换一批文件名，
 * 不会跨照片串味（缓存命中靠内存里的 `paths`，磁盘只做兜底落点）。
 *
 * ★ v0.29.0 缓存策略（用户：「切到别的 tab 再切回来不该重新加载一遍」）：
 *   - 内存 `paths` 用 `<rev>|<id>` 做键，**三种模式同时常驻**；页签切换、模式切换都不清；
 *   - 盘上只在「换照片 / 换相纸」时整目录清（`purgeDisk`）——切页签绝不删文件；
 *   - 页面级生命周期结束才 `dispose()`（内存表 + 源图一起摘）。
 *   验收：切走再切回只会有 `ensure n=… hit=… miss=0`，不会再有 `… elapsed_ms=…`。
 *
 * 调用方：`pages/S2Editor.ets`（可见区间 → `ensure`），页面销毁 → `dispose`。
 */
import { fileIo as fs } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { closeSession, openSession, renderSession, setSessionParams } from './engineService';
import { DEFAULT_FILM_ID, defaultPaperFor, findFilm, findPaper, isCompatible } from '../model/materials';
import { shootDefaultsFor } from '../model/shootParams';
import { PreparedImage, scalePrepared } from './imageService';
import { FRAME_FORMATS, FrameFormat, frameGateRatio } from '../model/frameParams';
import { pairCanvasRgba } from './pairCompose';
import { LogService } from './logService';
import { RenderParams } from '../model/types';

const TAG = 'film_preview';
/** 预览源图长边：卡片只有 54×66 vp，320 px 已经足够，再大只是浪费一次重印。 */
const PREVIEW_LONG_EDGE = 320;
/**
 * 传给引擎的 preview_long_edge 必须是 PRINT 层合法值（kFields 区间 800–8192）。
 * 源图只有 320 px，引擎不会凭空放大，这里给量程下限即可。
 */
const PREVIEW_PARAM_LONG_EDGE = 800;
const JPEG_QUALITY = 80;

function messageOf(error: Object): string {
  return error instanceof Error ? error.message : String(error);
}

/** FNV-1a 的短哈希：只用来做缓存键，不需要抗碰撞。 */
function shortHash(text: string): string {
  let hash = 0x811c9dc5;
  for (let i = 0; i < text.length; i++) {
    hash = hash ^ text.charCodeAt(i);
    hash = Math.imul(hash, 0x01000193) >>> 0;
  }
  return hash.toString(16).padStart(8, '0');
}

class FilmPreviewService {
  /** 当前照片（VM 那份，只读）与其像素尺寸；用来判断是否换了图。 */
  private source: PreparedImage | null = null;
  private sourceKey: string = '';
  /** 缩到 320 px 的源；第一次真正要渲染时才做（避开首帧）。 */
  private small: PreparedImage | null = null;
  private paperId: string = '';
  /** 边框预览要用当前胶片；胶片预览自己按 id 换片，不看这个字段。 */
  private filmId: string = '';
  /**
   * 'film'  = 胶片行：id 是胶片，相纸按配对规则自动选；
   * 'frame' = 边框行：id 是片门，胶片用当前那支；
   * 'paper' = 相纸行：id 是相纸，胶片用当前那支。
   */
  private mode: string = 'film';
  private logPath: string = '';
  private dir: string = '';
  /** 第二个会话的 token；和 EditorVM 的 token 完全独立。 */
  private token: string = '';
  private queue: string[] = [];
  private running: boolean = false;
  private runningId: string = '';
  /** 每次换图/取消都 +1：在飞任务回来时对不上就丢弃结果。 */
  private epoch: number = 0;
  private rev: string = '';
  /**
   * 成品路径表，键是 `<rev>|<id>`。
   * ★ v0.29.0：以前键只有 id、切模式/换胶片就整表清空 —— 用户切到别的页签再切回来，
   *   卡片要整批重渲一遍（用户原话：「胶片或者边框加载完的数据你并没有缓存下来」）。
   *   rev 里已经含 源图/相纸/模式/胶片，拿它做键就能让三种模式的成品同时留在内存里。
   */
  private paths: Map<string, string> = new Map<string, string>();
  /** 确定渲不出来的项（例如缺 Vulkan kernel）：不要每次滑动都重试。键同 paths。 */
  private failedIds: Set<string> = new Set<string>();
  /** 照片身份（项目 id，内置样张用 'builtin'）：同尺寸的两张照片不能共用 rev，否则串味。 */
  private sourceTag: string = '';
  /** 135 半格双帧：frame 模式下 `135_half` 卡片要拼成 37:24 再渲。 */
  private pair: boolean = false;
  /** 只有源图/相纸变了才允许删盘；切模式、切页签一律不 prune（v0.29.0）。 */
  private pruneOnNextEnsure: boolean = false;
  private onReady: ((id: string, path: string) => void) | null = null;
  /** 取消发生在任务中途时，等它跑完再关会话，避免对已关会话继续操作。 */
  private closeWhenIdle: boolean = false;

  /**
   * 换源。prepared 与 paperId 都没变时是空操作（进入胶片 tab 会反复调）。
   * 源一变：作废队列、丢掉旧 rev 的缓存、把会话关掉。
   */
  setSource(prepared: PreparedImage, paperId: string, logPath: string, filesDir: string,
            filmId: string = '', mode: string = 'film', sourceTag: string = '',
            pair: boolean = false): void {
    const dir = `${filesDir}/film-previews`;
    const sizeKey = `${prepared.width}x${prepared.height}`;
    // 换照片/换相纸 = 整批成品作废（文件名里的 rev 已经对不上了）；
    // 换模式/换胶片/换双帧开关只是换一批 id，成品还能留着（v0.29.0：切页签不再丢缓存）。
    const sourceChanged = this.source !== prepared || this.sourceKey !== sizeKey ||
      this.paperId !== paperId || this.sourceTag !== sourceTag;
    const contextChanged = this.mode !== mode || this.filmId !== filmId || this.pair !== pair;
    if (!sourceChanged && !contextChanged && this.dir === dir) {
      return;
    }
    if (sourceChanged) {
      this.paths.clear();
      this.failedIds.clear();
      this.rev = '';
      // 盘上每一张都属于旧 source/paper 的 rev → 整体失效才清，这是唯一允许删盘的时机。
      this.pruneOnNextEnsure = true;
      this.small = null;
      this.cancelAll();
    } else if (contextChanged) {
      // v0.49.0 审查 S2：双帧开关一变，旧 rev 的预览路径就作废（文件名不同），
      // 不清表会让卡片继续挂单格那张成品。只清内存，不删盘（切页签仍保留缓存）。
      if (this.pair !== pair) {
        this.paths.clear();
        this.failedIds.clear();
        this.rev = '';
      }
      // 只停当前队列：在飞的渲染是按旧模式开的会话，结果对不上新 rev，别让它继续占引擎。
      this.cancelAll();
    }
    this.filmId = filmId;
    this.mode = mode;
    this.pair = pair;
    this.source = prepared;
    this.sourceKey = sizeKey;
    this.paperId = paperId;
    this.sourceTag = sourceTag;
    this.logPath = logPath;
    this.dir = dir;
  }

  /**
   * 声明「这些胶片现在需要预览」。按传入顺序排队，已渲染过的直接回调。
   * 重复调用是廉价的：不在列表里的待办会被丢掉（用户连续滑动 = 取消尚未开始的任务）。
   */
  ensure(filmIds: string[], onReady: (id: string, path: string) => void): void {
    if (this.source === null) return;
    this.onReady = onReady;
    const rev = this.revFor();
    if (rev !== this.rev) {
      // ★ v0.29.0：换 rev **不再** prune（以前这里会把别的模式的成品全删掉，
      //   切回页签就只能重渲）。只换当前 rev，旧的成品在内存里按 `<rev>|<id>` 各自留着。
      this.rev = rev;
      this.queue = [];
      this.epoch++;
    }
    if (this.pruneOnNextEnsure) {
      this.pruneOnNextEnsure = false;
      this.purgeDisk();
    }
    const wanted: string[] = [];
    for (let i = 0; i < filmIds.length; i++) {
      if (wanted.indexOf(filmIds[i]) < 0) wanted.push(filmIds[i]);
    }
    this.queue = this.queue.filter((id: string) => wanted.indexOf(id) >= 0);
    // 失败不终身拉黑：预览失败多半是「同时开着编辑器会话 → 内存不足」，用户再滑回来时值得重试一次。
    this.failedIds.clear();
    let hit = 0;
    let miss = 0;
    for (let i = 0; i < wanted.length; i++) {
      const id = wanted[i];
      const key = this.keyOf(rev, id);
      const cached = this.paths.get(key);
      if (cached !== undefined) {
        hit++;
        this.notify(id, cached);
        continue;
      }
      if (this.queue.indexOf(id) < 0 && this.runningId !== id) {
        // 内存里没有（例如刚进页面），但盘上还有同一 rev 的成品：先用它，不重渲。
        const reused = this.findOnDisk(id);
        if (reused.length > 0) {
          hit++;
          this.paths.set(key, reused);
          this.notify(id, reused);
          continue;
        }
        miss++;
        this.queue.push(id);
      }
    }
    LogService.append(this.logPath, TAG,
      `ensure n=${wanted.length} hit=${hit} miss=${miss} ids=${wanted.join(',')}`);
    this.pump();
  }

  /** 关闭胶片行时调用：清空待办、丢弃在飞结果、关掉第二会话。 */
  cancelAll(): void {
    this.queue = [];
    this.epoch++;
    this.onReady = null;
    if (this.running) {
      this.closeWhenIdle = true;
    } else {
      this.closeSessionAsync();
    }
  }

  /**
   * 用户把「卡片实时预览」关掉时调用：清空待办 + 作废在飞结果（epoch++），
   * 但**保留** sourceKey/rev/onReady——开关再打开时能直接用上已出炉的路径，
   * 也还能把回调接回去（cancelAll 会置空 onReady，那是「离开此行」的语义）。
   */
  cancelPending(): void {
    this.queue = [];
    this.epoch++;
    if (this.running) {
      this.closeWhenIdle = true;
    } else {
      this.closeSessionAsync();
    }
  }

  /**
   * 磁盘缓存被外部清掉后调用（设置 → 存储与清理 →「预览缓存」）。
   * 为什么必须清内存：`paths` 里存的还是已删文件的路径，`rev` 也没变，
   * 于是 `ensure()` 既不重渲也不自愈，编辑器卡片会一直空白。
   * 这里保留 source/onReady（同 `cancelPending` 的语义），清空后编辑器
   * `onPageShow` 再调 `ensure()` 就会按 `findOnDisk` 落空 → 重新排队渲染。
   */
  invalidateDiskCache(): void {
    this.paths.clear();
    this.failedIds.clear();
    this.rev = '';
    this.queue = [];
    this.epoch++;
    if (this.running) {
      this.closeWhenIdle = true;
    } else {
      this.closeSessionAsync();
    }
  }

  /** 离开编辑器：比 cancelAll 更彻底，连源图引用一起摘掉。 */
  dispose(): void {
    this.cancelAll();
    this.source = null;
    this.small = null;
    this.sourceKey = '';
    this.sourceTag = '';
    this.paths.clear();
    this.failedIds.clear();
    this.rev = '';
    this.dir = '';
    this.pruneOnNextEnsure = false;
  }

  // -------------------------------------------------------------------------
  // 队列：同一时刻最多一个任务
  // -------------------------------------------------------------------------

  private pump(): void {
    if (this.running || this.queue.length === 0 || this.source === null) return;
    const id = this.queue.shift();
    if (id === undefined) return;
    this.running = true;
    this.runningId = id;
    const epoch = this.epoch;
    // rev 在排队期间可能被 ensure 换掉：把开跑时的 rev 钉住，产物才不会写到新 rev 名下。
    const rev = this.rev;
    this.run(id, epoch, rev).catch((error: Object) => {
      this.failedIds.add(this.keyOf(rev, id));
      LogService.append(this.logPath, TAG, `fail ${this.mode}=${id} ${messageOf(error)}`);
      // 也走 hilog：预览失败时用户端看不到日志文件，开发机上 `hdc shell hilog` 能立刻看到原因。
      console.error(`${TAG} fail mode=${this.mode} id=${id} ${messageOf(error)}`);
    }).finally(() => {
      if (this.runningId === id) this.runningId = '';
      this.running = false;
      if (this.closeWhenIdle) {
        this.closeWhenIdle = false;
        this.closeSessionAsync();
      }
      this.pump();
    });
  }

  private async run(id: string, epoch: number, rev: string): Promise<void> {
    const base = this.smallSource();
    if (base === null) return;
    // 边框：先裁到片门形状，否则引擎拒渲染（见 frameRatio 注释）。
    // 135 半格双帧：拼成 37:24 的两格图，不能把整图直接缩进片门（见 halfFrame.ets 头注）。
    const small = this.mode === 'frame'
      ? (this.pair && id === '135_half' ? pairPrepared(base) : cropPrepared(base, frameRatio(id)))
      : base;
    try {
      fs.mkdirSync(this.dir, true);
    } catch (error) {
      // 目录已存在
    }
    const started = Date.now();
    const token = await this.ensureSession(id, small);
    if (token.length === 0) return;
    const report = await renderSession(token, 'live', false, this.logPath);
    if (!report.ok) {
      throw new Error(`${report.stage ?? 'render'}: ${report.error ?? 'failed'}`);
    }
    const width = report.width ?? 0;
    const height = report.height ?? 0;
    const rgbaPath = report.rgba_path ?? '';
    if (width <= 0 || height <= 0 || rgbaPath.length === 0) {
      throw new Error('render 未返回像素');
    }
    const path = `${this.dir}/${id}_${width}x${height}_${rev}.jpg`;
    await this.writeJpeg(rgbaPath, width, height, path);
    if (epoch !== this.epoch) return;   // 用户已经换图/离开，结果不留用
    this.paths.set(this.keyOf(rev, id), path);
    this.notify(id, path);
    LogService.append(this.logPath, TAG,
      `${this.mode}=${id} ${width}x${height} elapsed_ms=${(report.elapsed_ms ?? 0).toFixed(1)} ` +
      `wall_ms=${Date.now() - started} path=${path}`);
  }

/**
   * 每支胶片**重开会话**：params.cpp 里 `film_stock`/`print_stock` 在 set_params 时被显式跳过
   * （`if (kv.first == "film_stock" || kv.first == "print_stock") continue; // the caller loads profiles`），
   * 只发增量根本不会换胶片 —— 27 张预览会长得一模一样（用户 2026-11-04：「感觉这几个没什么区别」）。
   */
  private async ensureSession(filmId: string, small: PreparedImage): Promise<string> {
    if (this.token.length > 0) await this.dropSession();
    // 只有 'film' 模式的 id 才是胶片；'frame'（片门）与 'paper'（相纸）都用编辑器当前那支胶片。
    const stockId = this.mode === 'film' ? filmId : this.filmId;
    // 黑白片必须配黑白纸，否则黑白负片印在 RA-4 彩纸上出棕金色。
    // 'paper' 模式下 id 就是这张相纸；其余模式按配对规则自动选。
    const pair = this.mode === 'paper' ? filmId : paperForFilm(stockId, this.paperId);
    const film = findFilm(stockId);
    const shoot = film === null ? null : shootDefaultsFor(film);
    const params: RenderParams = {
      input_color_space: 'sRGB',
      output_color_space: 'sRGB',
      // v0.47：「无」仍要一个真实 profile，旁路由 film_bypass 表达。
      film_stock: stockId === 'none' ? DEFAULT_FILM_ID : stockId,
      film_bypass: stockId === 'none',
      print_stock: pair,
      preview_long_edge: PREVIEW_PARAM_LONG_EDGE,
      grain_active: shoot === null ? true : shoot.grain_active,
      grain_amount: shoot === null ? 1.0 : shoot.grain_amount,
      grain_sublayers_active: true,
      halation_active: shoot === null ? false : shoot.halation_active,
      halation_amount: shoot === null ? 0 : shoot.halation_amount,
      halation_boost_ev: 0
    };
    if (this.mode === 'frame') {
      params.overscan_active = true;
      params.overscan_format = filmId;
      params.overscan_pair = this.pair && filmId === '135_half';
    }
    if (this.mode === 'paper') {
      const paper = findPaper(filmId);
      // 彩色胶片 × 黑白相纸（或反过来）物理上不成立，PRD §8.1 也禁止选中：
      // 这里不渲，直接判失败，卡片保留素材图。
      if (paper === null || !paper.available || (film !== null && !isCompatible(film, paper))) {
        throw new Error(`incompatible ${stockId} x ${filmId}`);
      }
    }
    const report = await openSession(small.rgba, small.width, small.height, this.logPath, params);
    if (!report.ok || (report.token ?? '').length === 0) {
      throw new Error(`${report.stage ?? 'open'}: ${report.error ?? 'failed'}`);
    }
    this.token = report.token ?? '';
    LogService.append(this.logPath, TAG,
      `session open token=${this.token} ${small.width}x${small.height} film=${stockId} print=${pair}`);
    return this.token;
  }

  private async dropSession(): Promise<void> {
    const token = this.token;
    this.token = '';
    if (token.length === 0) return;
    try {
      await closeSession(token);
    } catch (error) {
      LogService.append(this.logPath, TAG, `close ignored ${messageOf(error)}`);
    }
  }

  private closeSessionAsync(): void {
    this.dropSession().catch(() => {
      // 关会话失败不影响任何用户可见状态
    });
  }

  private smallSource(): PreparedImage | null {
    if (this.small !== null) return this.small;
    if (this.source === null) return null;
    this.small = scalePrepared(this.source, PREVIEW_LONG_EDGE);
    return this.small;
  }

  // -------------------------------------------------------------------------
  // 落盘
  // -------------------------------------------------------------------------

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
      size: { width, height },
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
  // 缓存键与回调
  // -------------------------------------------------------------------------

  /**
   * 缓存键：源图 + 相纸 + 预览尺寸。**不能把可见胶片列表算进来**——否则每次滑动的
   * 可见区间一变就整批失效，已经渲好的卡片会被反复重渲（实测 54cb2f75 → 17f1b89e）。
   * 每支胶片的文件名里已经带 filmId，不同胶片之间不会串味。
   */
  private revFor(): string {
    // |v2：预览改为按每支胶片自己的配对相纸渲染（黑白片→黑白纸），旧缓存必须失效。
    // |v6：把照片身份（sourceTag）算进来 —— 两张同尺寸的照片以前共用一个 rev，会串味。
    return shortHash(
      `${this.sourceTag}|${this.sourceKey}|${this.paperId}|${PREVIEW_LONG_EDGE}|` +
      `${this.mode}|${this.filmId}|pair=${this.pair ? 1 : 0}|v6`
    );
  }

  /** 内存缓存的键：rev + id。rev 已经含源图/相纸/模式/胶片，所以互不覆盖。 */
  private keyOf(rev: string, id: string): string {
    return `${rev}|${id}`;
  }

  /** 同一 rev 下沿用磁盘成品（文件名带尺寸，所以只能前缀+后缀匹配）。 */
  private findOnDisk(id: string): string {
    if (this.rev.length === 0 || this.dir.length === 0) return '';
    try {
      const prefix = `${id}_`;
      const suffix = `_${this.rev}.jpg`;
      const names: string[] = fs.listFileSync(this.dir);
      for (let i = 0; i < names.length; i++) {
        const name = names[i];
        if (name.startsWith(prefix) && name.endsWith(suffix)) {
          return `${this.dir}/${name}`;
        }
      }
    } catch (error) {
      // 目录不存在：还没有任何成品
    }
    return '';
  }

  /**
   * 清空整个预览目录：只在**源图或相纸变了**时调用（`pruneOnNextEnsure`）。
   * ★ v0.29.0：原来的 `pruneOthers(keepRev)` 会删掉所有不属于当前 rev 的文件 ——
   *   而「当前 rev」里带着 mode/filmId，于是切一次页签就把别的模式的成品删光。
   *   现在一个目录里的文件都属于同一次 source/paper 世代，整代作废时全删才是对的。
   */
  private purgeDisk(): void {
    try {
      const names: string[] = fs.listFileSync(this.dir);
      for (let i = 0; i < names.length; i++) {
        try {
          fs.unlinkSync(`${this.dir}/${names[i]}`);
        } catch (error) {
          // 单个文件删不掉就留着，下一次再试
        }
      }
    } catch (error) {
      // 目录还不存在：第一次运行，没什么可清
    }
  }

  private notify(id: string, path: string): void {
    const callback = this.onReady;
    if (callback !== null) callback(id, path);
  }
}

/** 全局单例：预览是编辑器级别的资源，页面来回进出也只该有一份。 */
export const filmPreviewService: FilmPreviewService = new FilmPreviewService();

/**
 * 片门形状：引擎要求「送进来的画幅」与片门同形，否则直接拒渲染
 * （`overscan: a 214 x 320 frame is not the 135_half gate's shape (24 x 18); crop the picture to the gate first`）。
 * 这里的 ratio 是引擎口径：**宽/高 = across / along**（135 是 0.67，即竖着送）。
 */
function frameRatio(frameId: string): number {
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
    // 这里裁的是 8bit 预览（胶片行卡片），引擎输入永远不来自这份数据：
    // 所以 token 必须清空，否则会拿一份裁过的预览去开 16bit 会话。
    bits: 8,
    nativeToken: '',
    dynamicRange: 'sdr8'
  };
}

/** 卡片预览的拼版：复用 services/pairCompose 的唯一实现（失败时退回原图，不崩预览）。 */
function pairPrepared(prepared: PreparedImage): PreparedImage {
  return pairCanvasRgba(prepared) ?? prepared;
}

/** 预览用的相纸：与该胶片默认配对（黑白片→Multigrade 黑白纸），否则退回当前相纸。 */
function paperForFilm(filmId: string, fallback: string): string {
  const film = findFilm(filmId);
  if (film === null) return fallback;
  const paper = defaultPaperFor(film);
  return paper.id.length > 0 ? paper.id : fallback;
}
