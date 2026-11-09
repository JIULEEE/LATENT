/**
 * 做什么：首页多选态的**串行批量队列**——可选套配方（只写回 recipe.json）、逐张显影、逐张导出。
 * 依赖谁：services/projectStore、services/presetService、model/preset、services/imageService、
 *         services/engineService、services/exportService、model/* 序列化函数、model/batchMath。
 * 被谁用：pages/S1Home（多选底栏「套用配方」「导出」）。
 *
 * 为什么每项都独立开会话：编辑器那套 EditorVM 会话缓存了撤销栈、预览图、调色缓存，
 * 批量复用会把 50 张图的内存叠在一起；这里一项一开、finally 必关，峰值只等于一张图。
 *
 * 取消语义：`cancel()` 只置标记，**不打断正在渲染的那一项**——引擎的 render 不能中途丢，
 * 丢了 native 侧还要等它自己收尾；当前项导出完成后队列在下一项开始前停。
 */

import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { BatchPhase, batchExportName } from '../model/batchMath';
import { OUTPUT_COLOR_SPACE, normalizeSpace } from '../model/colorSpace';
import {
  FrameParams,
  NEUTRAL_FRAME,
  frameGateRatio,
  frameJson,
  frameLabelFor,
  normalizeFrame,
  withFrame
} from '../model/frameParams';
import { CropRect, GeometryParams, NEUTRAL_GEOMETRY, geometryJson } from '../model/geometryParams';
import { localJson, normalizeLocalAdjust } from '../model/localAdjust';
import { halfGateCrop } from '../model/halfFrame';
import {
  curveToArray,
  gradeToArray,
  hslToArray,
  lggToArray,
  parseCurves,
  parseGrade,
  parseHsl,
  parseLgg
} from '../model/gradeParams';
import {
  DEFAULT_FILM_ID,
  ensureCompatiblePaper,
  findFilm,
  findPaper,
  isNoFilm
} from '../model/materials';
import { PresetBody, applyPlan } from '../model/preset';
import { normalizePrint, printJson } from '../model/printParams';
import { OpenReport, RenderParams, RenderReport } from '../model/types';
import { normalizeShoot, shootJson } from '../model/shootParams';
import { presetService } from './presetService';
import { ENGINE_OWNER_BATCH, engineLock } from './engineLock';
import { ProjectMeta, Recipe, projectStore } from './projectStore';
import { disposePrepared, prepareImage, prepareTiff, PreparedImage } from './imageService';
import { composePairPrepared, cropPreparedToAspect } from './pairCompose';
import {
  closeSession,
  engineStatus,
  initEngine,
  openSession,
  openSessionLinear,
  renderSession,
  setSessionParams
} from './engineService';
import { ensureResources } from './resourceService';
import { RenderPixels, exportJpeg } from './exportService';
import { bindSaveDialogContext, copyFileToUri, saveManyToUserLocation } from './saveDialog';
import { loadKeepExportCopy, loadMockRender } from './debugService';

/** 批量导出选项。`presetId` / `presetBody` 都缺省 = 不套配方，只按项目现有 recipe 渲染。 */
export interface BatchOptions {
  presetId?: string;
  /**
   * 官方配方没有落盘文件，由首页直接传内存 body；传了它就不再走 presetService().load。
   * 与 `presetId` 二选一，`presetBody` 优先。
   */
  presetBody?: PresetBody;
  /** `full` = 完整画质，`preview` = 预览档（长边约 1600，速度快很多）。 */
  quality: 'full' | 'preview';
}

/** 进度回调的载荷（index 从 0 开始）。 */
export interface BatchProgress {
  index: number;
  total: number;
  name: string;
  phase: BatchPhase;
}

export interface BatchFailure {
  id: string;
  name: string;
  reason: string;
}

export interface BatchResult {
  ok: string[];
  failed: BatchFailure[];
  /** 用户点过取消：当前项已完成，后面的没做。 */
  cancelled: boolean;
  /**
   * 用户选定位置的展示用目录（picker uri 的父级）；取消时为空。
   * 批量不再写 `filesDir/exports/batch`。
   */
  dir: string;
  /** v0.48.2 M13：改名进批量目录失败；此时 `ok` 里是导出目录的真实路径。 */
  dirFailed: boolean;
  dirError: string;
  /** v0.49.0 审查 M5：逐项说明（相纸自动匹配 / 16bit 跳过双帧），结果页原样展示。 */
  notes: string[];
}

/** 待统一保存的一张（staging 路径 + 用户在 picker 里看到的文件名）。 */
interface BatchOutput {
  id: string;
  name: string;
  path: string;
}

/** 每项的临时状态；用类而不是对象字面量，finally 里能明确看到要释放什么。 */
class BatchItem {
  prepared: PreparedImage | null = null;
  token: string = '';
  mockPath: string = '';
}

export class BatchExporter {
  private readonly context: common.UIAbilityContext;
  private readonly logPath: string;
  private cancelled: boolean = false;
  private running: boolean = false;
  /** 首页可以直接多选导出，此时引擎可能还没 init（只有 EditorVM.boot 会 init）。 */
  private engineChecked: boolean = false;
  /** 模拟渲染（设置页/`--ps mockRender`）：与编辑器同语义，整批不走引擎。 */
  private mock: boolean = false;
  /** UI 订阅进度；默认空实现，避免调用方忘了赋值时判空。 */
  onProgress: (progress: BatchProgress) => void = (): void => {};
  /** 本轮已渲染好的 staging 产物，全部完成后**一次 picker** 交给用户选位置。 */
  private outputs: BatchOutput[] = [];

  constructor(context: common.UIAbilityContext, logPath: string) {
    this.context = context;
    this.logPath = logPath;
    bindSaveDialogContext(context);
  }

  isRunning(): boolean {
    return this.running;
  }

  /**
   * 与 marketPreviewService 同款兜底：首页多选导出不经过编辑器，引擎可能从未 init。
   * 不补这一步，openSession 会以 `engine not initialised` 失败（表现为「本机渲染失败」）。
   */
  private async ensureEngineIfNeeded(): Promise<void> {
    if (this.mock) return;
    await this.ensureEngine();
  }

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
    const dir = ensureResources(this.context).dir;
    const init = await initEngine(dir);
    if (!init.ok) throw new Error(`engine init ${init.stage ?? '?'}: ${init.error ?? 'failed'}`);
    this.engineChecked = true;
  }

  /** 只置标记：正在渲染的那一项会完整跑完，队列在下一项开始前停。 */
  cancel(): void {
    this.cancelled = true;
  }

  async runBatch(ids: string[], opts: BatchOptions): Promise<BatchResult> {
    if (this.running) throw new Error('BATCH_BUSY');
    // v0.48.2 M9：native 会话全局单例，编辑器活跃时拒绝开图，避免 close/open 竞态。
    if (!engineLock.acquire(ENGINE_OWNER_BATCH)) {
      throw new Error('请先退出编辑器');
    }
    this.running = true;
    this.cancelled = false;
    this.outputs = [];
    this.mock = loadMockRender(this.context);
    const result: BatchResult = {
      ok: [],
      failed: [],
      cancelled: false,
      dir: '',
      dirFailed: false,
      dirError: '',
      notes: []
    };
    const total = ids.length;
    let processed = 0;
    let preset: PresetBody | null = null;
    try {
      await this.ensureEngineIfNeeded();
      if (opts.presetBody !== undefined) {
        preset = opts.presetBody;
      } else if (opts.presetId !== undefined && opts.presetId.length > 0) {
        preset = presetService().load(this.context, opts.presetId);
        if (preset === null) throw new Error('配方不存在或已损坏');
      }
      for (let i = 0; i < total; i++) {
        if (this.cancelled) break;
        await this.runOne(ids[i], i, total, opts, preset, result);
        processed++;
      }
      // v0.48.2 M7：最后一项期间取消时，所有项都已完成，不应再报「已取消」。
      if (this.cancelled && processed < total) result.cancelled = true;
      if (result.cancelled) {
        this.cleanupOutputs();
        return result;
      }
      if (this.outputs.length > 0) {
        const names = this.outputs.map((item: BatchOutput): string => item.name);
        const writers = this.outputs.map((item: BatchOutput) =>
          async (uri: string): Promise<void> => {
            copyFileToUri(item.path, uri);
          });
        // 一次 picker 拿 N 个 uri：用户只选一次目录；取消则整批取消。
        const saved = await saveManyToUserLocation(names, 'image/jpeg', writers, this.logPath);
        if (saved.outcome === 'canceled') {
          result.cancelled = true;
        } else if (saved.outcome === 'failed') {
          // v0.50.0：picker/写入失败不再把已渲染的图全丢。回退到应用导出目录，
          // 用户至少能在不重跑整批的情况下从 `files/exports` 取回。
          result.dirFailed = true;
          result.dirError = '保存到所选位置失败，已回退到应用导出目录';
          await this.fallbackToAppExports(result);
        } else {
          for (let i = 0; i < this.outputs.length; i++) result.ok.push(saved.uris[i]);
          const first = saved.uris[0];
          const slash = first.lastIndexOf('/');
          result.dir = slash > 0 ? first.substring(0, slash) : first;
          // 设置里的「导出同时保留文件副本」对批量同样生效：用户选好位置后再留一份在
          // files/exports，方便 hdc 取回与逐张核对；复制失败不影响已经成功的用户文件。
          if (loadKeepExportCopy(this.context)) {
            await this.preserveToAppExports(result);
          }
        }
      }
      this.cleanupOutputs();
      return result;
    } finally {
      this.running = false;
      engineLock.release(ENGINE_OWNER_BATCH);
    }
  }

  /** 单项：load → 可选套配方写回 → 解码 → 开会话 → 渲染 → 导出 → 释放。 */
  private async runOne(id: string, index: number, total: number, opts: BatchOptions,
    preset: PresetBody | null, result: BatchResult): Promise<void> {
    const item = new BatchItem();
    let name = `第 ${index + 1} 张`;
    try {
      const loaded = await projectStore(this.context, this.logPath).loadProject(id);
      if (loaded === null) throw new Error('项目不存在或 recipe.json 已损坏');
      const meta = loaded.meta;
      let recipe = loaded.recipe;
      name = this.labelOf(meta);
      this.emit(index, total, name, 'apply');

      if (preset !== null) {
        // v0.48.2 M6：先在内存里合并供渲染，**渲染成功后**再落盘。
        recipe = applyPlan(recipe, preset).merged;
        // v0.49.0 审查 M5：配方里的胶片可能与项目相纸工艺不同。静默换相纸会让用户
        // 以为「配方就是原样」，这里落回默认相纸并在结果清单里逐项标注。
        const compat = ensureCompatiblePaper(recipe.filmId, recipe.paperId);
        if (compat.changed) {
          recipe.paperId = compat.paperId;
          const paper = findPaper(compat.paperId);
          result.notes.push(`${name}：相纸已改为 ${paper !== null ? paper.name : compat.paperId}`);
        }
      }

      this.emit(index, total, name, 'prepare');
      let prepared: PreparedImage = await this.prepare(meta, recipe);
      // v0.49.0 审查 B2/M1：双帧工程必须与编辑器走同一个 composePairPrepared()。
      let frame: FrameParams = normalizeFrame(recipe.frame ?? NEUTRAL_FRAME);
      const pairWanted = frame.overscan_active && frame.overscan_pair &&
        frame.overscan_format === '135_half';
      let effectivePair = false;
      if (pairWanted) {
        if (prepared.nativeToken.length > 0) {
          // 16bit 源不做 8bit 拼版降级：清 pair，真按单格导出。
          frame = withFrame(frame, 'overscan_pair', false);
          recipe.frame = frame;
          result.notes.push(`${name}：16bit 源暂不支持双帧，已按单格导出`);
        } else {
          const composed = await composePairPrepared(prepared, this.logPath);
          if (composed === null) throw new Error('双帧拼版失败');
          prepared = composed;
          effectivePair = true;
        }
      }
      // v0.49.1 F3/F4：单窗出片前一律先按片门形状居中裁切（24:18，竖幅 18:24）。
      // 与编辑器同一条规则：8bit 在 ArkTS 裁、16bit 用引擎原生几何裁切（不掉位深）。
      if (!effectivePair && frame.overscan_active) {
        const ratio = frameGateRatio(frame.overscan_format, false);
        const gate = ratio >= 1 ? ratio : 1 / ratio;
        const srcGate = Math.max(prepared.width, prepared.height) /
          Math.min(prepared.width, prepared.height);
        if (Math.abs(srcGate / gate - 1) > 0.005) {
          if (prepared.nativeToken.length > 0) {
            const geometry = recipe.geometry ?? NEUTRAL_GEOMETRY;
            const turns = geometry.quarterTurns;
            const dw = turns % 2 === 1 ? prepared.height : prepared.width;
            const dh = turns % 2 === 1 ? prepared.width : prepared.height;
            const rawCrop = halfGateCrop(dw, dh, ratio);
            const crop: CropRect = { x: rawCrop.x, y: rawCrop.y, w: rawCrop.w, h: rawCrop.h };
            const nextGeometry: GeometryParams = {
              quarterTurns: geometry.quarterTurns,
              rotationDeg: geometry.rotationDeg,
              flipH: geometry.flipH,
              flipV: geometry.flipV,
              crop: crop,
              lockGate: geometry.lockGate
            };
            recipe.geometry = nextGeometry;
            result.notes.push(`${name}：16bit 源按片门居中裁切（引擎原生）`);
          } else {
            const cropped = await cropPreparedToAspect(prepared, gate, this.logPath);
            if (cropped === null) throw new Error('片门预裁失败');
            prepared = cropped;
          }
        }
      }
      item.prepared = prepared;
      const params = this.params(recipe);
      this.emit(index, total, name, 'render');
      let outWidth = prepared.width;
      let outHeight = prepared.height;
      let renderPixels: () => Promise<RenderPixels>;
      if (this.mock) {
        // 模拟渲染：把解码后的源像素原样落成 .rgba，导出器压成 JPEG。不碰引擎。
        item.mockPath = this.writeMock(prepared, index);
        const mockPath = item.mockPath;
        const mockPixels: RenderPixels = {
          width: outWidth,
          height: outHeight,
          rgbaPath: mockPath,
          elapsedMs: 0,
          reprint: 0,
          wallMs: 0
        };
        renderPixels = (): Promise<RenderPixels> => Promise.resolve(mockPixels);
      } else {
        const opened: OpenReport = prepared.nativeToken.length > 0
          ? await openSessionLinear(prepared.nativeToken, this.logPath, params)
          : await openSession(prepared.rgba, prepared.width, prepared.height, this.logPath, params);
        if (!opened.ok || opened.token === undefined || opened.token.length === 0) {
          throw new Error(opened.error ?? '引擎会话打开失败');
        }
        item.token = opened.token;
        const delta = this.fullDelta(recipe);
        if (delta.length > 2) {
          const set = await setSessionParams(item.token, delta);
          if (!set.ok) throw new Error(set.error ?? '参数下发失败');
        }
        const tier = opts.quality === 'preview' ? 'preview' : 'full';
        const report: RenderReport = await renderSession(item.token, tier, true, this.logPath,
          gradeToArray(parseGrade(recipe.grade)),
          lggToArray(parseLgg(recipe.lgg)),
          curveToArray(parseCurves(recipe.curves)),
          hslToArray(parseHsl(recipe.hsl)));
        if (!report.ok || report.rgba_path === undefined || report.rgba_path.length === 0) {
          throw new Error(report.error ?? '显影失败');
        }
        outWidth = report.width ?? prepared.width;
        outHeight = report.height ?? prepared.height;
        renderPixels = (): Promise<RenderPixels> => this.pixelsOf(report);
      }

      // v0.48.2 M6：渲染已成功；此时才把套用的配方写回项目。
      // 渲染失败会在上面的分支抛错，recipe.json 保持原样。
      if (preset !== null) {
        await projectStore(this.context, this.logPath).saveRecipe(id, recipe);
      }

      this.emit(index, total, name, 'export');
      const tier = opts.quality === 'preview' ? 'preview' : 'full';
      const exported = await exportJpeg(this.context, {
        tier: tier,
        quality: 95,
        upscaleToLongEdge: 0,
        // 批量档位是「3400 长边 JPEG」：引擎 full 可能给到源图 5600，必须缩到 3400。
        fitLongEdge: 3400,
        gallery: null,
        keepFileCopy: true,
        stagingOnly: true,
        inputSpace: params.input_color_space
      }, {
        pixelMap: null,
        width: outWidth,
        height: outHeight,
        filmId: recipe.filmId,
        paperId: recipe.paperId,
        // 与 EditorVM.exportJpeg 保持同源：画幅段也带上，EXIF 描述才逐字一致。
        frameFormat: frameLabelFor((recipe.frame ?? NEUTRAL_FRAME).overscan_format),
        sourceUri: `${this.context.filesDir}/projects/${id}/source.jpg`,
        // 源图 EXIF（导入时存进 recipe.json）：有就写真值，无则不传保持旧回落。
        sourceExif: recipe.sourceExif,
        render: renderPixels
      }, this.logPath);
      if (!exported.ok || exported.path.length === 0) {
        throw new Error(exported.error ?? 'JPEG 导出失败');
      }
      // 先留在 staging；整批渲染完再统一 picker，避免逐张弹框。
      this.outputs.push({ id: id, name: batchExportName(name, Date.now()), path: exported.path });
    } catch (error) {
      result.failed.push({
        id: id,
        name: name,
        reason: error instanceof Error ? error.message : '未知错误'
      });
    } finally {
      // 顺序与创建相反：先关引擎会话，再释放解码缓冲。任何一步抛错都不影响后面的释放。
      if (item.token.length > 0) {
        try {
          await closeSession(item.token);
        } catch (closeError) {
          // 会话可能已被引擎侧回收；这里只记日志，不把已成功的导出判失败。
        }
      }
      if (item.prepared !== null) {
        try {
          await disposePrepared(item.prepared);
        } catch (disposeError) {
          // 同上：释放失败不能让用户看到「导出失败」。
        }
      }
      if (item.mockPath.length > 0) {
        try {
          fs.unlinkSync(item.mockPath);
        } catch (unlinkError) {
          // 临时 .rgba 删不掉不影响结果。
        }
      }
    }
  }

  private emit(index: number, total: number, name: string, phase: BatchPhase): void {
    this.onProgress({ index: index, total: total, name: name, phase: phase });
  }

  /** 项目显示名：胶片名 + 建立日期；没有项目名字段，这是首页卡片能提供的最稳标识。 */
  private labelOf(meta: ProjectMeta): string {
    const film = findFilm(meta.filmId);
    const filmName = film !== null ? film.name : meta.filmId;
    const d = new Date(meta.createdAt);
    const pad2 = (n: number): string => (n < 10 ? `0${n}` : `${n}`);
    return `${filmName}_${pad2(d.getMonth() + 1)}${pad2(d.getDate())}`;
  }

  /** 16bit/RAW 项目走 prepareTiff（内部会回退 RAW），其余走 8bit prepareImage。 */
  private async prepare(meta: ProjectMeta, recipe: Recipe): Promise<PreparedImage> {
    const dir = `${this.context.filesDir}/projects/${meta.id}`;
    const tifPath = `${dir}/source.tif`;
    const bits = recipe.sourceBits ?? 8;
    if (bits >= 16 && this.exists(tifPath)) {
      return prepareTiff(this.context, tifPath, this.logPath);
    }
    const jpgPath = `${dir}/source.jpg`;
    if (!this.exists(jpgPath)) throw new Error('源图丢失');
    return prepareImage(await this.readFile(jpgPath));
  }

  /** 新会话的渲染参数：与 EditorVM 的 `params()` 同形，批量不读编辑器状态。 */
  private params(recipe: Recipe): RenderParams {
    const film = findFilm(recipe.filmId);
    const noFilm = isNoFilm(film);
    return {
      input_color_space: normalizeSpace(AppStorage.get<string>('inputSpace')),
      output_color_space: OUTPUT_COLOR_SPACE,
      film_stock: noFilm ? DEFAULT_FILM_ID : recipe.filmId,
      print_stock: recipe.paperId,
      film_bypass: noFilm,
      preview_long_edge: 1600
    };
  }

  /** 全量下发配方：新会话里引擎是默认值，只发差异会留下上一张的残留。 */
  private fullDelta(recipe: Recipe): string {
    // v0.49.0 审查 M10：老 recipe 的 shoot/frame/print 可能缺键；这里统一补齐，
    // 否则 printJson/shootJson 会拼出 `"overscan_pair":undefined` 这类非法 JSON。
    const frame: FrameParams = normalizeFrame(recipe.frame ?? NEUTRAL_FRAME);
    const geometry: GeometryParams = recipe.geometry ?? NEUTRAL_GEOMETRY;
    const film = findFilm(recipe.filmId);
    const noFilm = isNoFilm(film);
    const parts: string[] = [];
    this.pushObject(parts, printJson(normalizePrint(recipe.print)));
    this.pushObject(parts, shootJson(normalizeShoot(recipe.shoot)));
    this.pushObject(parts, frameJson(frame));
    this.pushObject(parts, geometryJson(geometry));
    this.pushObject(parts, localJson(normalizeLocalAdjust(recipe.localAdjust)));
    parts.push(`"film_bypass":${noFilm}`);
    return `{${parts.join(',')}}`;
  }

  private pushObject(parts: string[], json: string): void {
    if (json.length > 2) parts.push(json.slice(1, json.length - 1));
  }

  /** 模拟渲染的临时 .rgba：源像素原样落盘，导出后由 runOne 的 finally 删掉。 */
  private writeMock(prepared: PreparedImage, index: number): string {
    // 保存目录要到整批渲染完才由 picker 决定，渲染阶段不能往 `result.dir`（此时为空）写。
    // 临时 RGBA 放 cacheDir：既一定可写，也不会占用户可见的导出目录。
    const path = `${this.context.cacheDir}/_mock_${index}.rgba`;
    const file = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    try {
      const wrote = fs.writeSync(file.fd, prepared.rgba);
      if (wrote !== prepared.rgba.byteLength) throw new Error('模拟渲染写入不完整');
    } finally {
      fs.closeSync(file);
    }
    return path;
  }

  /** 引擎回包 → 导出层要的像素描述（rgba 文件由 exportJpeg 负责删）。 */
  private async pixelsOf(report: RenderReport): Promise<RenderPixels> {
    return {
      width: report.width ?? 0,
      height: report.height ?? 0,
      rgbaPath: report.rgba_path ?? '',
      elapsedMs: report.elapsed_ms ?? 0,
      reprint: (report.reprint ?? 0) > 0 ? 1 : 0,
      wallMs: report.elapsed_ms ?? 0
    };
  }

  /**
   * 用户选择的目录写失败时的兜底：把 staging 产物复制到 `files/exports`。
   * 复制成功的项仍算成功（`ok` 里是真实路径），失败的项进 failed 清单。
   */
  private async fallbackToAppExports(result: BatchResult): Promise<void> {
    const dir = `${this.context.filesDir}/exports`;
    try {
      fs.mkdirSync(dir, true);
    } catch (error) {
      // 目录已存在
    }
    for (const item of this.outputs) {
      try {
        const target = `${dir}/${item.name}`;
        fs.copyFileSync(item.path, target);
        result.ok.push(target);
      } catch (error) {
        result.failed.push({
          id: item.id,
          name: item.name,
          reason: `回退导出失败：${error instanceof Error ? error.message : '未知错误'}`
        });
      }
    }
    result.dir = dir;
    result.notes.push(`文件已回退保存到 ${dir}`);
  }

  /** 成功保存到用户位置后的调试副本；只写 files/exports，不改动 result.ok 的 URI。 */
  private async preserveToAppExports(result: BatchResult): Promise<void> {
    const dir = `${this.context.filesDir}/exports`;
    try {
      fs.mkdirSync(dir, true);
    } catch (error) {
      // 已存在
    }
    for (const item of this.outputs) {
      try {
        fs.copyFileSync(item.path, `${dir}/${item.name}`);
      } catch (error) {
        result.notes.push(`副本保存失败：${item.name}`);
      }
    }
    result.notes.push(`调试副本已保存到 ${dir}`);
  }

  /** 删掉本轮所有 staging 产物：保存成功/取消都不再保留用户看不见的副本。 */
  private cleanupOutputs(): void {
    for (const item of this.outputs) {
      try {
        fs.unlinkSync(item.path);
      } catch (error) {
        // 已删除或未创建
      }
    }
    this.outputs = [];
  }

  private exists(path: string): boolean {
    try {
      return fs.statSync(path).size > 0;
    } catch (error) {
      return false;
    }
  }

  /** v0.48.2 M8：整张 JPEG 的读取改为异步，主线程不再同步搬几十 MB。 */
  private async readFile(path: string): Promise<ArrayBuffer> {
    const file = fs.openSync(path, fs.OpenMode.READ_ONLY);
    try {
      const stat = fs.statSync(file.fd);
      const buffer = new ArrayBuffer(stat.size);
      const got = await fs.read(file.fd, buffer);
      if (got !== stat.size) throw new Error(`读取源图不完整（${got}/${stat.size}）`);
      return buffer;
    } finally {
      fs.closeSync(file);
    }
  }
}
