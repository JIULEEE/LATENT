/**
 * 做什么：给「官方配方」卡片渲染 320 px 缩略图 —— 内置样张（sample/default_scene.jpg）
 *         × 该配方的胶片/相纸/曝光/调色/片门，真实过一遍引擎，落盘复用。
 * 依赖谁：engineService（open/render/close）、imageService.prepareImage、model 的 normalize/序列化函数。
 * 被谁用：`pages/S7Market.ets` 的配方页签。
 *
 * 与 `marketPreviewService` 的差异：
 * - 市场详情一次只渲一张（单槽 pending）；配方页一次要渲 7 张，所以这里是**任务队列**，
 *   按请求顺序串行跑，每张渲完立刻回调（卡片逐个出图，不阻塞整页）。
 * - 失败**不返回空**：把内置样张原图复制成 `_fallback.jpg` 返回，卡片至少不是白块。
 * - 缓存键 = 配方**可见字段**的确定性投影 + 样张 id + 实现版本；不含创建/更新时间与源图尺寸。
 */
import { normalizeSpace } from '../model/colorSpace';
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { closeSession, engineStatusAsync, initEngine, openSession, renderSession, setSessionParams } from './engineService';
import { pairCanvasRgba } from './pairCompose';
import { DEFAULT_FILM_ID, defaultPaperFor, findFilm, isCompatible, findPaper } from '../model/materials';
import { PreparedImage, prepareImage } from './imageService';
import { frameForEngine, NEUTRAL_FRAME, normalizeFrame, frameJson, frameGateRatio, FrameParams } from '../model/frameParams';
import { geometryJson, isNeutralGeometry, parseGeometry } from '../model/geometryParams';
import type { GeometryParams } from '../model/geometryParams';
import { localJson, normalizeLocalAdjust } from '../model/localAdjust';
import type { LocalAdjustParams } from '../model/localAdjust';
import { FILTER_SHIFT_SCALE } from '../model/printParams';
import type { PrintParams } from '../model/printParams';
import { sessionPrintJson } from '../model/batchMath';
import { PreviewFile, pickPresetPreview } from '../model/previewCache';
import { NEUTRAL_SHOOT, normalizeShoot, shootJson } from '../model/shootParams';
import type { ShootParams } from '../model/shootParams';
import { parseCurves, parseGrade, parseHsl, parseLgg, curveToArray, gradeToArray, hslToArray, lggToArray } from '../model/gradeParams';
import type { CurvesParams, GradeParams, HslParams, LggParams } from '../model/gradeParams';
import { PresetBody } from '../model/preset';
import { ensureResourcesAsync } from './resourceService';
import { LogService } from './logService';
import { RenderParams } from '../model/types';
import { beginTempWrite, endTempWrite } from './storageService';

const TAG = 'preset_preview';
/** 卡片缩略图长边：需求 320 px；引擎不放大，源图就直接切到 320。 */
const SOURCE_EDGE = 320;
/** 引擎 `preview_long_edge` 的合法下限（800–8192），源图小也照填。 */
const PREVIEW_PARAM_LONG_EDGE = 800;
const JPEG_QUALITY = 85;
const SAMPLE_RAWFILE = 'sample/default_scene.jpg';
/**
 * v4：缓存键改用 `previewKeyBody()` 的投影（见下方），不再包含 createdAt / updatedAt /
 * sourceWidth / sourceHeight / sourceBits。官方配方 JSON 没有时间戳，`normalizePresetBody`
 * 每次解析都用 `Date.now()` 补，整份 body 入键会让同一配方每次启动都得到新键：15 张缩略图
 * 全部重渲、旧图被 prune。v3 的磁盘键因此全部作废，升级后重渲一次。
 * v3：反转片开始下发 scan_film=true（v0.59.12）。旧缓存是用「负片→相纸」渲出的
 * 过曝橙红图，而缓存键只看配方正文，升级后正文没变就会命中旧图、永远不重渲。
 * 升版本让旧缓存变成 stale 占位并重渲。v2：135 半格双帧预览按单片门裁切修复。
 */
const CACHE_VERSION = 'v4';

export interface PresetPreviewResult {
  /** 请求时带的键（官方配方 id / 我的配方 id），供 UI 对号入座。 */
  key: string;
  ok: boolean;
  /**
   * 三级回退的显式状态，UI 据此决定画象与角标：
   * - `cache`：已渲好的 320px 缓存图（正常态）；
   * - `sample`：渲染失败/未完成，给出内置样张副本（需叠「示例」角标）；
   * - `none`：连样张都取不到，UI 必须画深色底 + 首字 + 「暂无预览」。
   */
  stage: PresetPreviewStage;
  path: string;
  width: number;
  height: number;
  cached: boolean;
  error: string;
  /**
   * true = 这张是同一配方**旧正文**的缓存，只是占位：服务已经按当前正文入队重渲，
   * 渲完会用新图再回调一次。UI 照常显示即可，不要把它当最终结果缓存。
   */
  stale?: boolean;
}

export type PresetPreviewStage = 'cache' | 'sample' | 'none';

interface PreviewTask {
  key: string;
  body: PresetBody;
  callback: (result: PresetPreviewResult) => void;
  /** m8：入队时的代际；cancel() 后旧任务不再写盘/回调。 */
  epoch: number;
  /** 入队时已经先给 UI 显示了一张旧图：重渲失败时不再降级成样张。 */
  hasStale: boolean;
}

/** `findOnDisk` 的结果：精确命中 + 可当占位的旧图。 */
interface DiskLookup {
  exact: CachedEntry | null;
  stale: CachedEntry | null;
}

interface CachedEntry {
  path: string;
  width: number;
  height: number;
}

/**
 * 预览缓存键的投影：只保留真正参与 320px 样张渲染的 12 个字段。
 * 刻意不含 createdAt / updatedAt / sourceWidth / sourceHeight / sourceBits（见 `previewKeyBody`）。
 */
interface PreviewKeyBody {
  schema: number;
  filmId: string;
  paperId: string;
  print?: PrintParams;
  shoot?: ShootParams;
  frame?: FrameParams;
  grade?: GradeParams;
  lgg?: LggParams;
  curves?: CurvesParams;
  hsl?: HslParams;
  geometry?: GeometryParams;
  localAdjust?: LocalAdjustParams;
}

function messageOf(error: Object): string {
  return error instanceof Error ? error.message : String(error);
}

/** FNV-1a 短哈希：只做缓存键。 */
function shortHash(text: string): string {
  let hash = 0x811c9dc5;
  for (let i = 0; i < text.length; i++) {
    hash = hash ^ text.charCodeAt(i);
    hash = Math.imul(hash, 0x01000193) >>> 0;
  }
  return hash.toString(16).padStart(8, '0');
}

/**
 * 缓存键用的确定性序列化：对象键名递归排序，数组保持原顺序，undefined 键按
 * `JSON.stringify` 的语义跳过。
 * 为什么不能直接 `JSON.stringify(obj)`：对象键的顺序取决于构造顺序，同一份参数
 * 换个构造路径就会得到不同字符串；缓存键必须是「同值 = 同键」。
 */
function canonicalJson(value: Object | null | undefined): string {
  if (value === null || value === undefined) return 'null';
  if (Array.isArray(value)) {
    const list = value as Object[];
    const items: string[] = [];
    for (let i = 0; i < list.length; i++) items.push(canonicalJson(list[i]));
    return `[${items.join(',')}]`;
  }
  const kind = typeof value;
  if (kind === 'string' || kind === 'number' || kind === 'boolean') {
    return JSON.stringify(value) as string;
  }
  const record = value as Record<string, Object | null | undefined>;
  const keys = Object.keys(record).sort();
  const parts: string[] = [];
  for (let i = 0; i < keys.length; i++) {
    const child = record[keys[i]];
    if (child === undefined) continue;
    parts.push(`${JSON.stringify(keys[i])}:${canonicalJson(child)}`);
  }
  return `{${parts.join(',')}}`;
}

/**
 * 预览缓存键投影：只包含真正影响 320px 样张出图的 12 个字段。
 * 为什么不能直接 `JSON.stringify(body)`：
 * - 官方配方 JSON（rawfile/presets/official.json）没有 createdAt/updatedAt，
 *   `normalizePresetBody` 每次解析都用 `Date.now()` 补；把整份 body 算进键，
 *   同一配方每次启动都会得到新键 → 15 张缩略图全部重渲、旧图被 prune。
 * - sourceWidth/sourceHeight/sourceBits 只是源图元数据，样张固定走内置样张，不参与渲染。
 * 投影后的对象再交给 `canonicalJson` 递归排序，避免字段构造顺序影响键值。
 */
export function previewKeyBody(body: PresetBody): string {
  const projected: PreviewKeyBody = {
    schema: body.schema,
    filmId: body.filmId,
    paperId: body.paperId,
    print: body.print,
    shoot: body.shoot,
    frame: body.frame,
    grade: body.grade,
    lgg: body.lgg,
    curves: body.curves,
    hsl: body.hsl,
    geometry: body.geometry,
    localAdjust: body.localAdjust
  };
  return canonicalJson(projected);
}

/**
 * 片门裁切比例（宽/高）。必须走 `frameGateRatio`：135 半格双帧（pair）的整幅是
 * 37:24，不是单片门的 24:18；只按 `FRAME_FORMATS.ratio` 会裁出 24:18 的画幅，
 * 引擎直接拒渲染（`a 284 x 214 frame is not the 135_half gate's shape (37 x 24)`）。
 */
function frameCropRatio(frameId: string, pair: boolean): number {
  const ratio = frameGateRatio(frameId, pair);
  return ratio > 0 ? 1 / ratio : 0;
}

/** 居中裁到 `ratio = 宽/高`（取偶）；已经同形时原样返回。 */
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
    bits: 8,
    nativeToken: '',
    dynamicRange: 'sdr8'
  };
}

class PresetPreviewService {
  private dir: string = '';
  private logPath: string = '';
  private context: common.UIAbilityContext | null = null;
  private resourcesDir: string = '';
  private engineChecked: boolean = false;
  private source: PreparedImage | null = null;
  private raw: ArrayBuffer | null = null;
  private sourceError: string = '';
  private paths: Map<string, CachedEntry> = new Map<string, CachedEntry>();
  private holders: Map<string, (result: PresetPreviewResult) => void> = new Map<string, (result: PresetPreviewResult) => void>();
  private queue: PreviewTask[] = [];
  private running: boolean = false;
  /** m8：每次 cancel() 自增，在飞任务在 await 之后发现代际不符就提前收手。 */
  private epoch: number = 0;

  /**
   * 请求一张缩略图。缓存命中同步回调；否则入队。同 key 重复请求会覆盖回调，
   * 只渲一次（7 张卡片 + 切页签回来不会重复排队）。
   */
  preview(context: common.UIAbilityContext, logPath: string, key: string, body: PresetBody,
          callback: (result: PresetPreviewResult) => void): void {
    this.context = context;
    this.logPath = logPath;
    this.dir = `${context.filesDir}/preset-previews`;

    const hit = this.paths.get(key);
    if (hit !== undefined) {
      // 内存表的键只有 id：同一配方改了正文再请求时，表里那张是旧正文的图，不能算命中。
      if (hit.path.startsWith(`${this.dir}/${this.keyStem(key, body)}_`)) {
        this.logStage(key, 'cache', 'memory-hit');
        callback(this.resultOf(key, hit, true, ''));
        return;
      }
      this.paths.delete(key);
    }
    const disk = this.findOnDisk(key, body);
    if (disk.exact !== null) {
      this.paths.set(key, disk.exact);
      this.logStage(key, 'cache', 'disk-hit');
      callback(this.resultOf(key, disk.exact, true, ''));
      return;
    }
    // 审计 8：同一 id 的旧图（正文改过 / 实现版本变了）只当**占位**先显示——
    // 不写内存表、照常入队按精确键重渲；渲完再回调一次新图并删掉旧文件。
    // 原来这里把旧图当正式缓存返回，卡片永远停在旧效果上。
    const hasStale = disk.stale !== null;
    if (disk.stale !== null) {
      this.logStage(key, 'cache', 'disk-stale-placeholder');
      const placeholder = this.resultOf(key, disk.stale, true, '');
      placeholder.stale = true;
      callback(placeholder);
    }

    this.holders.set(key, callback);
    for (let i = 0; i < this.queue.length; i++) {
      if (this.queue[i].key === key) {
        this.queue[i].body = body;
        this.queue[i].hasStale = this.queue[i].hasStale || hasStale;
        return;
      }
    }
    this.queue.push({ key: key, body: body, callback: callback, epoch: this.epoch, hasStale: hasStale });
    this.pump();
  }

  /** 页面销毁 / 退出配方页签：清空待办与回调（在飞任务自己关会话）。 */
  cancel(): void {
    this.epoch += 1;
    this.queue = [];
    this.holders.clear();
  }

  /**
   * M6：卡片 onError 时作废该 key 的内存**和磁盘**缓存（坏文件可能 >1 KB，
   * `usable()` 只拦得住 0 字节/半张；不删盘上文件的话下次 `preview()` 仍走
   * `disk-hit` 把同一张坏图塞回来，onError 会被无限触发）。
   */
  invalidate(key: string): void {
    this.paths.delete(key);
    if (this.dir.length === 0) return;
    let names: string[] = [];
    try {
      names = fs.listFileSync(this.dir);
    } catch (error) {
      return;
    }
    // 复用严格文件名解析：`abc` 不会误删 `abc_def_…` 的图。
    const pick = pickPresetPreview(names, safeKey(key), '');
    for (let i = 0; i < pick.stale.length; i++) {
      try {
        fs.unlinkSync(`${this.dir}/${pick.stale[i].name}`);
      } catch (error) {
        // 删不掉不影响下次重渲
      }
    }
  }

  dispose(): void {
    this.cancel();
    this.source = null;
    this.raw = null;
    this.sourceError = '';
    this.paths.clear();
    this.fallbackPath = '';
    this.dir = '';
    this.context = null;
    this.engineChecked = false;
  }

  private pump(): void {
    if (this.running || this.queue.length === 0) return;
    const task = this.queue.shift() as PreviewTask;
    this.running = true;
    this.run(task).finally(() => {
      this.running = false;
      this.pump();
    });
  }

  private async run(task: PreviewTask): Promise<void> {
    const started = Date.now();
    let token = '';
    try {
      const base = this.prepareSource();
      if (base === null) throw new Error(this.sourceError.length > 0 ? this.sourceError : 'no source');
      await this.ensureEngine();
      const frame = normalizeFrame(task.body.frame ?? NEUTRAL_FRAME);
      const film = findFilm(task.body.filmId);
      const paper = findPaper(task.body.paperId);
      if (film === null) throw new Error(`unknown film ${task.body.filmId}`);
      const printId = paper !== null && isCompatible(film, paper)
        ? paper.id : defaultPaperFor(film).id;
      // 片门要按门比例裁，否则引擎拒渲染（overscan 形状闸）。
      // 135 半格双帧是例外：必须走 `pairCanvasRgba` 拼成 37:24（与编辑器/批量同一入口）。
      // 只把单张图裁成 37:24 虽然能过形状闸，但引擎会把一张照片切成左右两扇「错位窗」。
      let small = base;
      if (frame.overscan_active) {
        if (frame.overscan_pair && frame.overscan_format === '135_half') {
          const paired = pairCanvasRgba(base);
          small = paired !== null
            ? paired : cropPrepared(base, frameCropRatio(frame.overscan_format, true));
        } else {
          small = cropPrepared(base, frameCropRatio(frame.overscan_format, frame.overscan_pair));
        }
      }
      try {
        fs.mkdirSync(this.dir, true);
      } catch (error) {
        // 已存在
      }
      const params: RenderParams = {
        // v0.54.0 审计 A11：与编辑器 / 批量一致，按用户设置的输入色域开会话。
        input_color_space: normalizeSpace(AppStorage.get<string>('inputSpace')),
        output_color_space: 'sRGB',
        film_stock: task.body.filmId === 'none' ? DEFAULT_FILM_ID : task.body.filmId,
        film_bypass: task.body.filmId === 'none',
        print_stock: printId,
        preview_long_edge: PREVIEW_PARAM_LONG_EDGE,
        filter_shift_scale: FILTER_SHIFT_SCALE
      };
      const opened = await openSession(small.rgba, small.width, small.height, this.logPath, params);
      if (!opened.ok || (opened.token ?? '').length === 0) {
        throw new Error(`${opened.stage ?? 'open'}: ${opened.error ?? 'failed'}`);
      }
      token = opened.token ?? '';
      if (task.epoch !== this.epoch) return;
      // 全量下发：新会话里引擎是默认值，只发差异会带着上一次的残留。
      await this.applyDelta(token, task.body, frame);
      const report = await renderSession(token, 'live', true, this.logPath,
        gradeToArray(parseGrade(task.body.grade)),
        lggToArray(parseLgg(task.body.lgg)),
        curveToArray(parseCurves(task.body.curves)),
        hslToArray(parseHsl(task.body.hsl)));
      if (!report.ok) throw new Error(`${report.stage ?? 'render'}: ${report.error ?? 'failed'}`);
      // m8：退出页签/切页后不再编码写盘（白烧一次 320px 渲染）。
      if (task.epoch !== this.epoch) return;
      const width = report.width ?? 0;
      const height = report.height ?? 0;
      const rgbaPath = report.rgba_path ?? '';
      if (width <= 0 || height <= 0 || rgbaPath.length === 0) throw new Error('render 未返回像素');
      const path = `${this.dir}/${this.keyStem(task.key, task.body)}_${width}x${height}.jpg`;
      await this.writeJpeg(rgbaPath, width, height, path);
      if (task.epoch !== this.epoch) return;
      const entry: CachedEntry = { path: path, width: width, height: height };
      this.paths.set(task.key, entry);
      LogService.append(this.logPath, TAG,
        `id=${task.key} stage=cache reason=rendered wall_ms=${Date.now() - started}`);
      this.notify(task.key, this.resultOf(task.key, entry, false, ''));
      // 新图已经交给 UI：同一 id 的旧正文缓存没用了，删掉（否则每改一次配方就多留一张）。
      this.pruneStale(task.key, task.body);
    } catch (error) {
      if (task.epoch !== this.epoch) return;
      const msg = messageOf(error);
      console.error(`${TAG} fail key=${task.key} ${msg}`);
      if (task.hasStale) {
        // 已经有旧图占位：重渲失败就让它继续显示，不降级成样张（下次请求还会再试）。
        this.logStage(task.key, 'cache', `stale-kept ${msg}`);
        this.holders.delete(task.key);
        return;
      }
      // m9 的原注释（已废止）：此前失败只回 `stage=sample` + 空 path，UI 无图可画；
      // 本设备编辑器里引擎被主会话占着时必然空白。现在三级回退**落一张真文件**：
      // 内置样张原字节复制成 `preset-previews/_fallback.jpg`，path 非空，卡片 2 s 内可见。
      const fallback = this.ensureFallback();
      if (fallback.length > 0) {
        // 二级回退：样张占位 + stage=sample（UI 必须叠「示例」角标，不能冒充配方效果）。
        this.logStage(task.key, 'sample', msg);
        this.notify(task.key, {
          key: task.key, ok: false, stage: 'sample', path: fallback,
          width: 0, height: 0, cached: false, error: msg
        });
      } else {
        // 三级回退：连样张都没有，UI 画深色底 + 首字 + 「暂无预览」。
        this.logStage(task.key, 'none', msg.length > 0 ? msg : 'no-sample');
        this.notify(task.key, {
          key: task.key, ok: false, stage: 'none', path: '',
          width: 0, height: 0, cached: false, error: msg
        });
      }
    } finally {
      if (token.length > 0) {
        try {
          await closeSession(token);
        } catch (error) {
          // 关会话失败不影响用户可见状态
        }
      }
    }
  }

  private async applyDelta(token: string, body: PresetBody, frame: FrameParams): Promise<void> {
    const parts: string[] = [];
    // 配方正文没有 neutralManual：套用后编辑器按「没手调」处理、中性滤镜跟引擎查表走，
    // 预览也一样——不把正文里存的中性读数当用户值下发（与批量同一个纯函数）。
    pushObject(parts, sessionPrintJson(body.print, false, Number.NaN, Number.NaN, Number.NaN));
    pushObject(parts, shootJson(normalizeShoot(body.shoot ?? NEUTRAL_SHOOT)));
    pushObject(parts, frameJson(frameForEngine(frame, AppStorage.get<boolean>('experimentalUi') ?? true)));
    // M5：卡片预览必须反映局部调整与几何（与「套用后」一致）；关闭/中性时零开销。
    pushObject(parts, localJson(normalizeLocalAdjust(body.localAdjust)));
    const geom = parseGeometry(body.geometry);
    if (!isNeutralGeometry(geom)) pushObject(parts, geometryJson(geom));
    parts.push(`"film_bypass":${body.filmId === 'none'}`);
    await setSessionParams(token, `{${parts.join(',')}}`);
  }

  private ensureSource(): void {
    if (this.sourceError.length > 0) return;
    if (this.source !== null) return;
    try {
      if (this.raw === null) {
        const context = this.context;
        if (context === null) throw new Error('no context');
        const raw = context.resourceManager.getRawFileContentSync(SAMPLE_RAWFILE);
        this.raw = raw.buffer.slice(raw.byteOffset, raw.byteOffset + raw.byteLength) as ArrayBuffer;
      }
      const buffer = this.raw;
      this.source = prepareImage(buffer, SOURCE_EDGE);
    } catch (error) {
      this.sourceError = messageOf(error);
      LogService.append(this.logPath, TAG, `source fail ${this.sourceError}`);
    }
  }

  private prepareSource(): PreparedImage | null {
    this.ensureSource();
    return this.source;
  }

  /** 上一次写好的 `_fallback.jpg`（目录变了/文件被删就重写）。 */
  private fallbackPath: string = '';

  /**
   * 二级回退：把内置样张的**原字节**复制成 `${dir}/_fallback.jpg`，返回可读路径。
   * 与市场 `PRESET_SAMPLE_RAWFILE` 同一张图、同一口径（stage=sample + 「示例」角标）；
   * 区别只是这里给的是文件路径，因为编辑器弹层不像市场那样能直接 `$rawfile`。
   * 注意：**不入 `paths` 内存缓存**，下次请求还会先试真渲，渲染成功就覆盖成真图。
   */
  private ensureFallback(): string {
    const raw = this.raw;
    if (raw === null || this.dir.length === 0) return '';
    const path = `${this.dir}/_fallback.jpg`;
    if (this.fallbackPath === path) {
      try {
        if (fs.statSync(path).size > 1024) return path;
      } catch (error) {
        // 文件被清掉了，下面重写
      }
    }
    try {
      fs.mkdirSync(this.dir, true);
    } catch (error) {
      // 已存在
    }
    const tmp = `${path}.tmp`;
    beginTempWrite();
    let out: fs.File | null = null;
    try {
      if (raw.byteLength <= 0) throw new Error('empty sample');
      out = fs.openSync(tmp, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.writeSync(out.fd, raw, { offset: 0, length: raw.byteLength });
      fs.closeSync(out);
      out = null;
      fs.renameSync(tmp, path);
      this.fallbackPath = path;
      return path;
    } catch (error) {
      try {
        fs.unlinkSync(tmp);
      } catch (inner) {
        // tmp 可能还没建出来
      }
      LogService.append(this.logPath, TAG, `fallback fail ${messageOf(error)}`);
      return '';
    } finally {
      if (out !== null) fs.closeSync(out);
      endTempWrite();
    }
  }

  /** 市场页/配方页可能没进过编辑器，引擎没 init 就自己补一次。 */
  private async ensureEngine(): Promise<void> {
    if (this.engineChecked) return;
    let ready = false;
    try {
      // 审计 10b：engineStatus 要拿 native 的 g_mu，首页预热持锁约 1 s；同步调会卡 UI。
      ready = (await engineStatusAsync()).ok;
    } catch (error) {
      ready = false;
    }
    if (ready) {
      this.engineChecked = true;
      return;
    }
    const context = this.context;
    if (context === null) throw new Error('engine 未 init，且没有 context');
    if (this.resourcesDir.length === 0) this.resourcesDir = (await ensureResourcesAsync(context)).dir;
    const init = await initEngine(this.resourcesDir);
    if (!init.ok) throw new Error(`engine init ${init.stage ?? '?'}: ${init.error ?? 'failed'}`);
    this.engineChecked = true;
    LogService.append(this.logPath, TAG, `engine init resources=${this.resourcesDir}`);
  }

  /**
   * 正文指纹：只对预览真正用到的字段做确定性投影（不含时间戳 / 源图尺寸）。
   * 正文里影响出图的字段或实现版本改动后，旧图自然失配。
   */
  private bodyHash(key: string, body: PresetBody): string {
    return shortHash(`${key}|${previewKeyBody(body)}|${CACHE_VERSION}`);
  }

  /** 缓存文件名主干 = `<safeKey>_<指纹>`（解析规则见 model/previewCache.ets）。 */
  private keyStem(key: string, body: PresetBody): string {
    return `${safeKey(key)}_${this.bodyHash(key, body)}`;
  }

  private listDir(): string[] {
    if (this.dir.length === 0) return [];
    try {
      return fs.listFileSync(this.dir);
    } catch (error) {
      // 目录还不存在
      return [];
    }
  }

  /**
   * 精确键命中才算缓存；同一 id 的旧正文缓存只作为占位返回（由 `preview()` 决定怎么用）。
   * 判定是纯函数 `pickPresetPreview`：按字段拆文件名，`abc` 不会再捡到 `abc_def` 的图。
   */
  private findOnDisk(key: string, body: PresetBody): DiskLookup {
    const pick = pickPresetPreview(this.listDir(), safeKey(key), this.bodyHash(key, body));
    const exact = pick.exact !== null ? this.usable(pick.exact) : null;
    let stale: CachedEntry | null = null;
    if (exact === null) {
      for (let i = 0; i < pick.stale.length && stale === null; i++) stale = this.usable(pick.stale[i]);
    }
    return { exact: exact, stale: stale };
  }

  /** M6：只认像样的 JPEG（>1 KB）；写一半 / 0 字节的坏缓存直接删掉。 */
  private usable(file: PreviewFile): CachedEntry | null {
    const full = `${this.dir}/${file.name}`;
    let ok = false;
    try {
      ok = fs.statSync(full).size > 1024;
    } catch (error) {
      ok = false;
    }
    if (!ok) {
      try {
        fs.unlinkSync(full);
      } catch (error) {
        // 删不掉就跳过
      }
      return null;
    }
    return { path: full, width: file.width, height: file.height };
  }

  /** 精确键的新图已落盘后，清掉同一 id 的旧正文缓存。 */
  private pruneStale(key: string, body: PresetBody): void {
    const pick = pickPresetPreview(this.listDir(), safeKey(key), this.bodyHash(key, body));
    if (pick.exact === null) return;
    for (let i = 0; i < pick.stale.length; i++) {
      try {
        fs.unlinkSync(`${this.dir}/${pick.stale[i].name}`);
      } catch (error) {
        // 删不掉不影响显示
      }
    }
    if (pick.stale.length > 0) {
      LogService.append(this.logPath, TAG, `id=${key} pruned_stale=${pick.stale.length}`);
    }
  }

  private async writeJpeg(rgbaPath: string, width: number, height: number, path: string): Promise<void> {
    // MA-5：写盘期间登记忙门，存储页清「配方预览缓存」时必须等这次 tmp+rename 结束。
    beginTempWrite();
    try {
      await this.writeJpegInner(rgbaPath, width, height, path);
    } finally {
      endTempWrite();
    }
  }

  private async writeJpegInner(rgbaPath: string, width: number, height: number, path: string): Promise<void> {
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
    // M6：先写 `.tmp` 再 rename，进程中途被杀不会留下半张最终缓存。
    // m10：openSync 放进 try，失败也能在 finally 里 release packer/pixelMap。
    const tmp = `${path}.tmp`;
    let out: fs.File | null = null;
    try {
      out = fs.openSync(tmp, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      await packer.packToFile(pixelMap, out.fd, { format: 'image/jpeg', quality: JPEG_QUALITY });
      fs.closeSync(out);
      out = null;
      fs.renameSync(tmp, path);
    } catch (error) {
      if (out !== null) {
        fs.closeSync(out);
        out = null;
      }
      try {
        fs.unlinkSync(tmp);
      } catch (inner) {
        // tmp 可能还没建出来
      }
      throw new Error(`jpeg: ${messageOf(error)}`);
    } finally {
      if (out !== null) fs.closeSync(out);
      await packer.release();
      pixelMap.release();
    }
  }

  private resultOf(key: string, entry: CachedEntry, cached: boolean, error: string): PresetPreviewResult {
    return {
      key: key, ok: error.length === 0, stage: 'cache', path: entry.path,
      width: entry.width, height: entry.height, cached: cached, error: error
    };
  }

  /** 统一日志口径：`preset_preview: id=<id> stage=<cache|sample|none> reason=<...>`。 */
  private logStage(key: string, stage: PresetPreviewStage, reason: string): void {
    LogService.append(this.logPath, TAG,
      `id=${key} stage=${stage} reason=${reason.length > 0 ? reason : 'ok'}`);
  }

  private notify(key: string, result: PresetPreviewResult): void {
    const callback = this.holders.get(key);
    this.holders.delete(key);
    if (callback !== undefined) callback(result);
  }
}

function safeKey(key: string): string {
  let out = '';
  for (let i = 0; i < key.length; i++) {
    const ch = key.charAt(i);
    out += /[a-zA-Z0-9_-]/.test(ch) ? ch : '_';
  }
  return out.length > 0 ? out : 'preset';
}

function pushObject(parts: string[], json: string): void {
  if (json.length > 2) parts.push(json.slice(1, json.length - 1));
}

/** 全局单例：配方缩略图与市场页同寿命。 */
export const presetPreviewService: PresetPreviewService = new PresetPreviewService();
