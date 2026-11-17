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
import {
  BatchPhase,
  batchCancelled,
  batchExportEdges,
  batchExportName,
  batchShouldStop,
  mergeBatchRecipe,
  sessionPrintJson
} from '../model/batchMath';
import { OUTPUT_COLOR_SPACE, normalizeSpace } from '../model/colorSpace';
import { frameForEngine,
  FrameParams,
  NEUTRAL_FRAME,
  frameJson,
  frameLabelFor,
  normalizeFrame,
  withFrame
} from '../model/frameParams';
import { parseGeometry, GeometryParams, geometryJson } from '../model/geometryParams';
import { localJson, normalizeLocalAdjust } from '../model/localAdjust';
import { planGateCrop, planGateFrame } from '../model/gateCrop';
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
  findFilm,
  isNoFilm
} from '../model/materials';
import { shouldSourceDirect } from '../model/sourceDirect';
import { PresetBody } from '../model/preset';
import { normalizePrint, neutralResyncDelta, FILTER_SHIFT_SCALE } from '../model/printParams';
import { NeutralFilters, OpenReport, RenderParams, RenderReport } from '../model/types';
import { normalizeShoot, shootJson } from '../model/shootParams';
import { presetService } from './presetService';
import { ENGINE_OWNER_BATCH, engineLock } from './engineLock';
import { ProjectMeta, Recipe, projectStore } from './projectStore';
import { LogService } from './logService';
import { disposePrepared, prepareImage, prepareImageAsync, prepareTiff, PreparedImage } from './imageService';
import { composePairPrepared, cropPreparedToAspect, gatePreparedRect } from './pairCompose';
import {
  closeSession,
  engineStatusAsync,
  initEngine,
  openSession,
  openSessionLinear,
  renderSession,
  setSessionParams
} from './engineService';
import { ensureResourcesAsync } from './resourceService';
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
  /**
   * v0.54.0 审计 E3：套配方后的新配方，**文件真正落到用户位置之后**才写回项目。
   * 原来渲染成功就写，导出失败 / 用户取消目录选择时项目也已经被改了。null = 没套配方。
   */
  recipe: Recipe | null;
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
      // 审计 10b：engineStatus 要拿 native 的 g_mu；首页预热持锁约 1 s，同步调会把 UI 卡住。
      ready = (await engineStatusAsync()).ok;
    } catch (error) {
      ready = false;
    }
    if (ready) {
      this.engineChecked = true;
      return;
    }
    // 首次解包要写 135 个文件约 18 MB：走异步单飞版，不在 UI 线程同步写（AGENTS §6.1）。
    const dir = (await ensureResourcesAsync(this.context)).dir;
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
        if (batchShouldStop(this.cancelled)) break;
        await this.runOne(ids[i], i, total, opts, preset, result);
        processed++;
      }
      // v0.48.2 M7：最后一项期间取消时，所有项都已完成，不应再报「已取消」。
      if (batchCancelled(this.cancelled, processed, total)) result.cancelled = true;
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
          await this.commitRecipes(this.outputs.map((item: BatchOutput): string => item.id));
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
      // ★ `recipe` 既是渲染依据，也是之后 commitRecipes() 写回项目的那一份：
      //   下面为了出片临时改的东西（清双帧、片门裁切几何）一律放在 `frame` / `geometry`
      //   两个局部变量里，**不得**赋回 `recipe`（审计 4：原来会把临时几何写进项目）。
      let recipe = loaded.recipe;
      name = this.labelOf(meta);
      this.emit(index, total, name, 'apply');

      if (preset !== null) {
        // v0.48.2 M6：先在内存里合并供渲染，**渲染成功后**再落盘。
        // v0.52.2：批量合并保护项目几何/裁切/局部调整，避免套配方抹掉用户构图。
        const merge = mergeBatchRecipe(recipe, preset);
        recipe = merge.recipe;
        if (merge.paperNote.length > 0) {
          result.notes.push(`${name}：${merge.paperNote}`);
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
          // 16bit 源不做 8bit 拼版降级：清 pair，真按单格导出（只影响本次渲染，不写回项目）。
          frame = withFrame(frame, 'overscan_pair', false);
          result.notes.push(`${name}：16bit 源暂不支持双帧，已按单格导出`);
        } else {
          const composed = await composePairPrepared(prepared, this.logPath);
          if (composed === null) throw new Error('双帧拼版失败');
          prepared = composed;
          effectivePair = true;
        }
      }
      // 单窗片门裁切：判定与编辑器 `prepareBorderFrame()` 同一套规则（model/gateCrop.ets）。
      // - 用户动过几何 → 裁切全交给引擎，这里不再预裁（原来 8bit 会被裁两次）；
      // - 几何中性、源图已是片门形状（5% 内）→ 不裁；
      // - 否则 8bit 在 ArkTS 居中裁，16bit 用引擎原生几何裁切（不掉位深）。
      let geometry: GeometryParams = parseGeometry(recipe.geometry);
      if (!effectivePair) {
        // v0.55.0 borderfix（真机 BUG-D）：源图不是片门形状时，引擎原生几何裁切过不了形状闸——
        // 引擎量的是裁切**前**的画幅（overscan.cpp:2251 → :535）。与编辑器同一份判定
        // `planGateFrame()`：把取景烘进送引擎的图（16bit 裁 native float 缓冲，位深不变），
        // 引擎几何只留旋转 / 翻转。`frame` / `geometry` / `prepared` 都只是本次渲染的局部变量。
        const gate = planGateFrame(frame.overscan_active, frame.overscan_format,
          prepared.width, prepared.height, geometry);
        if (gate.kind === 'bake') {
          const native = prepared.nativeToken.length > 0;
          // 8bit + 几何中性：原来就能成功的居中预裁，像素实现原样不动。
          const baked = gate.centered && !native
            ? await cropPreparedToAspect(prepared, gate.aspect, this.logPath)
            : gatePreparedRect(prepared, gate.rect, this.logPath);
          if (baked === null) throw new Error('片门预裁失败');
          prepared = baked;
          geometry = gate.session;
          if (gate.refit) {
            result.notes.push(
              `${name}：裁切与片门比例不符，本次已在裁切内按片门比例居中收（项目里的裁切未改）`);
          } else if (native) {
            result.notes.push(`${name}：16bit 源按片门取景（保持 16bit，项目里的裁切未改）`);
          }
          LogService.append(this.logPath, 'batch',
            `gate id=${id} kind=bake centered=${gate.centered} refit=${gate.refit} ` +
            `aspect=${gate.aspect.toFixed(3)} native=${native ? 1 : 0} ` +
            `src=${prepared.width}x${prepared.height}`);
        } else {
          // 没开边框，或源图本来就是片门形状：引擎的形状闸本来就过，沿用原判定（行为不变）。
          const plan = planGateCrop(frame.overscan_active, frame.overscan_format,
            prepared.width, prepared.height, geometry, prepared.nativeToken.length > 0);
          if (plan.kind === 'prepared') {
            const cropped = await cropPreparedToAspect(prepared, plan.aspect, this.logPath);
            if (cropped === null) throw new Error('片门预裁失败');
            prepared = cropped;
          } else if (plan.kind === 'geometry') {
            // 仅本次渲染用的几何：不赋回 recipe，项目里的构图不变。
            geometry = plan.geometry;
            result.notes.push(plan.refit
              ? `${name}：裁切与片门比例不符，本次已按片门比例收拢（项目里的裁切未改）`
              : `${name}：16bit 源按片门居中裁切（引擎原生，项目里的裁切未改）`);
          }
          LogService.append(this.logPath, 'batch',
            `gate id=${id} kind=${plan.kind} refit=${plan.refit} aspect=${plan.aspect.toFixed(3)} ` +
            `src=${prepared.width}x${prepared.height}`);
        }
      }
      item.prepared = prepared;
      const direct = this.sourceDirect(recipe, frame);
      const params = this.params(recipe, direct);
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
          ? await openSessionLinear(prepared.nativeToken, this.logPath, params,
            prepared.nativeCrop ?? '')
          : await openSession(prepared.rgba, prepared.width, prepared.height, this.logPath, params);
        if (!opened.ok || opened.token === undefined || opened.token.length === 0) {
          throw new Error(opened.error ?? '引擎会话打开失败');
        }
        item.token = opened.token;
        const delta = this.fullDelta(recipe, frame, geometry, opened.neutral, direct);
        if (delta.length > 2) {
          const set = await setSessionParams(item.token, delta);
          if (!set.ok) throw new Error(set.error ?? '参数下发失败');
          // 与 EditorVM.reconcileNeutral 同语义：delta 里带了光源时引擎会重跑 digest()，
          // 手调的中性滤镜可能被表值盖掉，这里按回包补发一次；没手调过就跟引擎走。
          const want = normalizePrint(recipe.print);
          const now = set.neutral;
          if (recipe.neutralManual === true && now !== undefined) {
            const fix = neutralResyncDelta(true, want.c_filter_neutral, want.m_filter_neutral,
              want.y_filter_neutral, now.c, now.m, now.y);
            if (fix.length > 0) {
              const again = await setSessionParams(item.token, fix);
              if (!again.ok) throw new Error(again.error ?? '中性滤镜补发失败');
            }
          }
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

      // v0.54.0 审计 E3：配方**不在这里**写回。渲染成功不等于文件保存成功——后面的导出
      // 可能失败，最后的目录选择也可能被取消。写回推迟到 commitRecipes()，只对真正保存了的项。

      this.emit(index, total, name, 'export');
      const tier = opts.quality === 'preview' ? 'preview' : 'full';
      // 审计 5：预览档不放大、长边压到 1600（界面文案「预览画质 · 长边约 1600」）；
      // 完整档仍是固定 3400（小图补到 3400，超大图压回 3400，见 设计文档 §7.4）。
      const edges = batchExportEdges(opts.quality);
      const exported = await exportJpeg(this.context, {
        tier: tier,
        quality: 95,
        upscaleToLongEdge: edges.upscaleToLongEdge,
        fitLongEdge: edges.fitLongEdge,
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
        // 与 EditorVM.exportJpeg 同口径：优先原图 uri，没有再回落项目里的 source.jpg。
        sourceUri: recipe.sourceUri !== undefined && recipe.sourceUri.length > 0
          ? recipe.sourceUri : `${this.context.filesDir}/projects/${id}/source.jpg`,
        // 源图 EXIF（导入时存进 recipe.json）：有就写真值，无则不传保持旧回落。
        // 套配方后的 recipe 也必须带着它（applyPlan 保留 `current.sourceExif`，审计 3）。
        sourceExif: recipe.sourceExif,
        render: renderPixels
      }, this.logPath);
      if (!exported.ok || exported.path.length === 0) {
        throw new Error(exported.error ?? 'JPEG 导出失败');
      }
      // 先留在 staging；整批渲染完再统一 picker，避免逐张弹框。
      this.outputs.push({ id: id, name: batchExportName(name, Date.now()), path: exported.path,
        recipe: preset !== null ? recipe : null });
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
    return await prepareImageAsync(await this.readFile(jpgPath));
  }

  /** 新会话的渲染参数：与 EditorVM 的 `params()` 同形，批量不读编辑器状态。 */
  private params(recipe: Recipe, direct: boolean): RenderParams {
    const film = findFilm(recipe.filmId);
    const noFilm = isNoFilm(film);
    return {
      input_color_space: normalizeSpace(AppStorage.get<string>('inputSpace')),
      output_color_space: OUTPUT_COLOR_SPACE,
      film_stock: noFilm ? DEFAULT_FILM_ID : recipe.filmId,
      print_stock: recipe.paperId,
      film_bypass: noFilm,
      // 默认态直出：配方全默认时，批量出的图必须和编辑器的原图一致。
      // 引擎只认这一个显式键，判定口径与 EditorVM 共用 `model/sourceDirect`。
      source_direct: direct,
      preview_long_edge: 1600,
      filter_shift_scale: FILTER_SHIFT_SCALE
    };
  }

  /**
   * 批量侧的默认态直出判定：配方里带着与编辑器快照相同的全部字段，直接套
   * `shouldSourceDirect()`（单一口径）。几何不参与判定，直出路径仍应用几何。
   */
  private sourceDirect(recipe: Recipe, frame: FrameParams): boolean {
    return shouldSourceDirect({
      noFilm: isNoFilm(findFilm(recipe.filmId)),
      paperId: recipe.paperId,
      // 与 `fullDelta()` 同口径：设置里关掉边框/背印时引擎收到的就是全关。
      frame: frameForEngine(frame, AppStorage.get<boolean>('experimentalUi') ?? true),
      print: normalizePrint(recipe.print),
      neutralManual: recipe.neutralManual === true,
      grade: parseGrade(recipe.grade),
      lgg: parseLgg(recipe.lgg),
      curves: parseCurves(recipe.curves),
      hsl: parseHsl(recipe.hsl),
      local: normalizeLocalAdjust(recipe.localAdjust),
      shoot: normalizeShoot(recipe.shoot),
      geometry: parseGeometry(recipe.geometry)
    });
  }

  /** 全量下发配方：新会话里引擎是默认值，只发差异会留下上一张的残留。 */
  private fullDelta(recipe: Recipe, frame: FrameParams, geometry: GeometryParams,
    neutral: NeutralFilters | undefined, direct: boolean): string {
    // v0.49.0 审查 M10：老 recipe 的 shoot/frame/print 可能缺键；统一补齐后再序列化，
    // 否则会拼出 `"overscan_pair":undefined` 这类非法 JSON。
    // `frame` / `geometry` 由 runOne 传入：它们可能是「仅本次渲染」的版本（清双帧 / 片门裁切）。
    const film = findFilm(recipe.filmId);
    const noFilm = isNoFilm(film);
    const parts: string[] = [];
    // 审计 15：中性滤镜没手调过就不下发存盘的读数（跟引擎按相纸查表的值走），与编辑器一致。
    this.pushObject(parts, sessionPrintJson(recipe.print, recipe.neutralManual === true,
      neutral !== undefined ? neutral.c : Number.NaN,
      neutral !== undefined ? neutral.m : Number.NaN,
      neutral !== undefined ? neutral.y : Number.NaN));
    this.pushObject(parts, shootJson(normalizeShoot(recipe.shoot)));
    // v0.54.0 审计 H1：设置里关了「胶片边框与日期背印」就不下发边框/背印。
    this.pushObject(parts, frameJson(frameForEngine(frame, AppStorage.get<boolean>('experimentalUi') ?? true)));
    this.pushObject(parts, geometryJson(geometry));
    this.pushObject(parts, localJson(normalizeLocalAdjust(recipe.localAdjust)));
    // v0.54.0 审计 A9：测过的宽容度曲线随配方保存了，批量也要发，否则与编辑器效果不同。
    const curve = recipe.latitudeCurve;
    if (curve !== undefined && curve.length > 2 && curve[0] === '{') this.pushObject(parts, curve);
    parts.push(`"film_bypass":${noFilm}`);
    // 会话是按同一个判定开的；这里再显式写一次，避免任何参数树重建把它带回 false。
    parts.push(`"source_direct":${direct}`);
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
    const savedIds: string[] = [];
    for (const item of this.outputs) {
      try {
        const target = `${dir}/${item.name}`;
        fs.copyFileSync(item.path, target);
        result.ok.push(target);
        savedIds.push(item.id);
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
    await this.commitRecipes(savedIds);
  }

  /** 把套用的配方写回**已经保存成功**的那些项目（E3）。单项写失败只记一条说明，不影响别的项。 */
  private async commitRecipes(ids: string[]): Promise<void> {
    const store = projectStore(this.context, this.logPath);
    for (const item of this.outputs) {
      if (item.recipe === null || ids.indexOf(item.id) < 0) continue;
      try {
        await store.saveRecipe(item.id, item.recipe);
      } catch (error) {
        LogService.append(this.logPath, 'batch',
          `recipe write-back FAILED id=${item.id} ${error instanceof Error ? error.message : ''}`);
      }
    }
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
