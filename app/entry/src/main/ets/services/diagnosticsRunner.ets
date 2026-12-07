/**
 * 做什么：引擎诊断页的底层采集与 14 项探针执行服务（从 `pages/DiagnosticsPage.ets` 抽离）。
 *         负责：
 *         1. 相册/文件 URI 与内置样张解码（含 RAW/TIFF native 暂存与普通图 Image Kit 解码）；
 *         2. 四块诊断链路（图片信息 → 资源部署/init → 开会话 → 渲染/缓存/内存快照 → 关会话）；
 *         3. 14 项引擎探针自检（stage 1–14）与 `latent.log` 逐行落盘。
 * 依赖谁：services/engineService、services/imageService、services/resourceService、services/logService、
 *         model/materials、model/shootParams、model/rawGuard、model/renderLifecycle、model/types。
 * 被谁用：pages/DiagnosticsPage.ets。
 */
import { image } from '@kit.ImageKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import {
  closeSession, encodeJpeg444Native, engineCapabilities, initEngine, measureSceneLatitude,
  memoryReportAsync, openSession, renderDigitalIntermediate, renderSession, regradeSession, solveSession
} from './engineService';
import { ensureResourcesAsync } from './resourceService';
import {
  discardStaged, disposePrepared, prepareImageAsync, prepareRaw, prepareTiff, PreparedImage,
  SAMPLE_RAWFILE, scalePrepared, stageTiff
} from './imageService';
import { LogService } from './logService';
import { extensionOf, isLibRawName } from '../model/rawGuard';
import { ALL_PAPERS, DEFAULT_FILM_ID, defaultPaperFor, findFilm } from '../model/materials';
import { shootDefaultsFor } from '../model/shootParams';
import { InitReport, MemoryReport, RenderParams } from '../model/types';
import { regradeCacheTag } from '../model/renderLifecycle';

/** 诊断渲染统一缩到 800 长边：够看过程、又不会因为 24MP 把诊断本身跑挂。 */
export const DIAG_LONG_EDGE = 800;
/** 色域外的兜底：设置页没写过 AppStorage 时按 sRGB 读，与 EditorVM 一致。 */
export const DEFAULT_INPUT_SPACE = 'sRGB';

const TAG = 'diag';

export interface DiagImageMeta {
  imgName: string;
  imgSource: string;
  imgBytes: string;
  imgDecode: string;
}

export interface DiagDecodedInput {
  prepared: PreparedImage;
  rawW: number;
  rawH: number;
  mime: string;
  meta: DiagImageMeta;
}

export interface DiagImageDecodedInfo {
  imgName: string;
  imgSize: string;
  imgDepth: string;
  imgSpace: string;
}

export interface DiagSessionInfo {
  sesId: string;
  sesFormat: string;
  sesTier: string;
  sesLinear: string;
  sesOpenMs: string;
}

export interface DiagRenderInfo {
  renTotal: string;
  renStages: string;
  renKernel: string;
  renSize: string;
  renStatus: string;
  renStatusOk: boolean;
  renReason: string;
  capsText: string;
  memCaptured: boolean;
  memReason: string;
  mem: MemoryReport | null;
  clearEmptyReason: boolean;
}

export interface DiagPipelineSink {
  onBusyLabel: (label: string) => void;
  onImageDecoded: (info: DiagImageDecodedInfo) => void;
  onEnvReason: (reason: string) => void;
  onInitResult: (init: InitReport, capsText: string) => void;
  onInitFailed: (init: InitReport) => void;
  onSessionFailed: (stage: string, error: string) => void;
  onSessionOpened: (info: DiagSessionInfo) => void;
  onRenderResult: (info: DiagRenderInfo) => void;
  onPipelineError: (message: string) => void;
}

export interface ProbeStageSink {
  onStep: (index: number, ok: boolean, row: string) => void;
  onSummary: (summary: string, passCount: number) => void;
  onError: (message: string) => void;
}

export function formatDiagError(error: Object): string {
  return error instanceof Error ? error.message : `${error}`;
}

/** 从 uri 提取可读文件名（处理百分号编码）。 */
export function fileNameOf(uri: string): string {
  const cut = uri.indexOf('?');
  const path = cut >= 0 ? uri.substring(0, cut) : uri;
  const at = path.lastIndexOf('/');
  const name = at >= 0 ? path.substring(at + 1) : path;
  // 相册/文件 uri 的文件名是百分号编码的（`RW%E5%9B%BE%E7%89%87.arw`），解回可读文本。
  try {
    return decodeURIComponent(name);
  } catch (error) {
    return name;
  }
}

/** 从 stringify 后的 capabilities 里取一个顶层/嵌套标量字段值（不猜结构，见 EditorVM 同款做法）。 */
export function capsField(text: string, key: string): string {
  const at = text.indexOf(`"${key}":`);
  if (at < 0) return '';
  let i = at + key.length + 3;
  while (i < text.length && (text.charAt(i) === ' ')) i += 1;
  if (text.charAt(i) === '"') {
    const end = text.indexOf('"', i + 1);
    return end > i ? text.substring(i + 1, end) : '';
  }
  const end = text.indexOf(',', i);
  const stop = end < 0 ? text.length : end;
  return text.substring(i, stop);
}

/** 取 caps 里某个对象字段的原文（大括号配对），用于 `session_cache` 这类嵌套块。 */
export function capsSection(text: string, key: string): string {
  const at = text.indexOf(`"${key}":`);
  if (at < 0) return '';
  const start = text.indexOf('{', at);
  if (start < 0) return '';
  let depth = 0;
  for (let i = start; i < text.length; i += 1) {
    const c = text.charAt(i);
    if (c === '{') depth += 1;
    else if (c === '}') {
      depth -= 1;
      if (depth === 0) return text.substring(start, i + 1);
    }
  }
  return text.substring(start);
}

/** 构造诊断页固定使用的默认渲染参数（135 全画幅、默认片基与相纸）。 */
export function buildDiagRenderParams(inputSpace: string, fallbackPaper: boolean): RenderParams {
  const film = findFilm(DEFAULT_FILM_ID);
  const paper = film === null
    ? (fallbackPaper && ALL_PAPERS.length > 0 ? ALL_PAPERS[0] : null)
    : defaultPaperFor(film);
  const shoot = film === null ? null : shootDefaultsFor(film);
  return {
    input_color_space: inputSpace,
    output_color_space: 'sRGB',
    film_stock: film === null ? DEFAULT_FILM_ID : film.id,
    print_stock: paper === null ? '' : paper.id,
    preview_long_edge: DIAG_LONG_EDGE,
    camera_filter: '',
    // 诊断始终无滤镜：浓度发标称 1.0，引擎行为与加键之前一致。
    camera_filter_density: 1.0,
    grain_active: shoot === null ? true : shoot.grain_active,
    grain_amount: shoot === null ? 1.0 : shoot.grain_amount,
    grain_sublayers_active: true,
    halation_active: shoot === null ? false : shoot.halation_active,
    halation_amount: shoot === null ? 0 : shoot.halation_amount,
    halation_boost_ev: 0
  };
}

/**
 * 解码一张相册/文件 uri。通过 `onMeta` 提前回写文件名与字节数，保证中途抛错时图片块也不留白。
 */
export async function decodeUriForDiagnostics(
  context: common.UIAbilityContext,
  uri: string,
  source: string,
  onMeta: (meta: DiagImageMeta) => void
): Promise<DiagDecodedInput> {
  const imgName = fileNameOf(uri);
  let bytes = 0;
  try {
    const f = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    bytes = fs.statSync(f.fd).size;
    fs.closeSync(f);
  } catch (error) {
    bytes = 0;
  }
  const imgBytes = bytes > 0 ? `${(bytes / 1024).toFixed(1)} KB（${bytes} B）` : '未提供（读不到文件大小）';
  onMeta({ imgName, imgSource: source, imgBytes, imgDecode: '' });

  // 原始像素尺寸 / MIME：Image Kit 能给就给，给不了就用解码后的
  let rawW = 0;
  let rawH = 0;
  let mime = '';
  try {
    const src = image.createImageSource(uri);
    if (src !== undefined && src !== null) {
      const info = await src.getImageInfo();
      rawW = info.size.width;
      rawH = info.size.height;
      mime = info.mimeType ?? '';
      src.release();
    }
  } catch (error) {
    rawW = 0;
  }
  if (bytes <= 0) throw new Error('文件为 0 B 或读不到文件大小（uri 可能已失效）');

  const logPath = `${context.filesDir}/latent.log`;
  const ext = extensionOf(uri);
  const rawLike = isLibRawName(uri) || ext === 'tif' || ext === 'tiff';
  let prepared: PreparedImage;
  let imgDecode = '';
  if (rawLike) {
    // v0.47.5：RAW/TIFF 必须走 native 解码。这里以前无条件 `prepareImage`，
    // Image Kit 对 ARW 只给内嵌预览（典型 1616×1080），诊断页就把预览尺寸
    // 当成「原尺寸解码」——这就是 ARW 显示 1616×1080 的根因。
    // 尺寸改由 native 解码结果决定（rawW/rawH 清零，不再采信 Image Kit）。
    rawW = 0;
    rawH = 0;
    const staged = stageTiff(context, uri, `diag_${Date.now()}`);
    try {
      prepared = isLibRawName(uri)
        ? await prepareRaw(context, staged, logPath)
        : await prepareTiff(context, staged, logPath);
    } finally {
      discardStaged(context, staged);
    }
    imgDecode = isLibRawName(uri)
      ? `LibRaw（${ext.toUpperCase()} → prepareRaw）`
      : `自写 TIFF 解码（${ext.toUpperCase()}）`;
  } else {
    const file = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    const buffer = new ArrayBuffer(bytes);
    // 审计 12a：读抛错（文件被删 / 权限收回）时也要关 fd，否则每点一次漏一个。
    try {
      await fs.read(file.fd, buffer);
    } finally {
      fs.closeSync(file);
    }
    prepared = await prepareImageAsync(buffer);
    imgDecode = 'Image Kit（RGBA8）';
  }
  const meta: DiagImageMeta = { imgName, imgSource: source, imgBytes, imgDecode };
  onMeta(meta);
  LogService.append(logPath, 'diag',
    `decode ext=${ext} path=${imgDecode} size=${prepared.width}x${prepared.height} downscaled=${prepared.downscaled}`);
  return { prepared, rawW, rawH, mime, meta };
}

/** 解码内置样张（`SAMPLE_RAWFILE`）。 */
export async function decodeSampleForDiagnostics(
  context: common.UIAbilityContext,
  onMeta: (meta: DiagImageMeta) => void
): Promise<DiagDecodedInput> {
  const raw = context.resourceManager.getRawFileContentSync(SAMPLE_RAWFILE);
  const buffer = raw.buffer.slice(raw.byteOffset, raw.byteOffset + raw.byteLength) as ArrayBuffer;
  const meta: DiagImageMeta = {
    imgName: SAMPLE_RAWFILE,
    imgSource: '内置样张（rawfile）',
    imgBytes: `${(buffer.byteLength / 1024).toFixed(1)} KB（${buffer.byteLength} B）`,
    imgDecode: 'Image Kit（rawfile JPEG）'
  };
  onMeta(meta);
  const prepared = await prepareImageAsync(buffer);
  return { prepared, rawW: 0, rawH: 0, mime: 'image/jpeg', meta };
}

/**
 * 四块填数的唯一执行链路：图片块收尾 → init → 开会话 → 渲一帧 → 关会话。
 * 任何一步失败都通过 `sink` 回写原因，不在外层抛未处理异常，返回总耗时（ms）。
 */
export async function executeDiagnosticPipeline(
  context: common.UIAbilityContext,
  inputSpace: string,
  prepared: PreparedImage,
  rawW: number,
  rawH: number,
  mime: string,
  imgDecode: string,
  imgName: string,
  sink: DiagPipelineSink
): Promise<number> {
  const started = Date.now();
  let token = '';
  try {
    // --- 图片块（尺寸/位深/色彩空间） ---
    const imgSize = `${rawW > 0 ? `${rawW}×${rawH}` : `${prepared.width}×${prepared.height}`}` +
      `${prepared.downscaled ? `（按像素预算缩到 ${prepared.width}×${prepared.height}）` : '（原尺寸解码）'}` +
      `${mime.length > 0 ? ` · ${mime}` : ''}` +
      `${imgDecode.length > 0 ? ` · 解码=${imgDecode}` : ''}`;
    const imgDepth = `${prepared.bits} bit · ${prepared.dynamicRange === 'linear' ? '16bit 线性光' : 'RGBA8 sRGB'}`;
    const imgSpace = `${inputSpace}（设置 › 输入色彩空间）· 引擎输出 sRGB`;
    sink.onImageDecoded({
      imgName: imgName.length === 0 ? '未提供（uri 无文件名）' : imgName,
      imgSize,
      imgDepth,
      imgSpace
    });

    // --- 环境块：init。taskpool worker 回包才是真身（UI 线程的 engineStatus 会报 not run） ---
    sink.onBusyLabel('初始化引擎…');
    let resourcesDir = '';
    try {
      resourcesDir = (await ensureResourcesAsync(context)).dir;
    } catch (error) {
      sink.onEnvReason(`资源部署失败：${formatDiagError(error)}`);
    }
    const init = await initEngine(resourcesDir);
    let capsText = '';
    try {
      capsText = init.capabilities === undefined ? '' : JSON.stringify(init.capabilities);
    } catch (error) {
      capsText = '';
    }
    console.info(`${TAG} init ok=${init.ok} capsLen=${capsText.length} initReport=set`);
    sink.onInitResult(init, capsText);
    if (!init.ok) {
      sink.onInitFailed(init);
      return Date.now() - started;
    }

    // --- 会话块 ---
    sink.onBusyLabel('建立会话…');
    const film = findFilm(DEFAULT_FILM_ID);
    const paper = film === null ? (ALL_PAPERS.length > 0 ? ALL_PAPERS[0] : null) : defaultPaperFor(film);
    const small = scalePrepared(prepared, DIAG_LONG_EDGE);
    const params = buildDiagRenderParams(inputSpace, true);
    const opened = await openSession(small.rgba, small.width, small.height,
      `${context.filesDir}/latent.log`, params);
    if (!opened.ok || (opened.token ?? '').length === 0) {
      sink.onSessionFailed(opened.stage ?? 'open', opened.error ?? 'failed');
      return Date.now() - started;
    }
    token = opened.token ?? '';
    sink.onSessionOpened({
      sesId: token.length > 8 ? `${token.substring(0, 8)}…（${token.length} 字符）` : token,
      sesFormat: `135 全画幅 · 片基 ${film === null ? DEFAULT_FILM_ID : film.id} · 相纸 ` +
        `${paper === null ? '—' : paper.id}（诊断固定默认，不套片门）`,
      sesTier: 'live',
      sesLinear: prepared.dynamicRange === 'linear'
        ? '是（native 侧 16bit 线性缓冲；本页为了四块一致仍用 8bit 预览渲一帧）'
        : '否（RGBA8 输入）',
      sesOpenMs: `${opened.open_ms === undefined ? '—' : opened.open_ms.toFixed(1)} ms`
    });

    // --- 渲染块 ---
    sink.onBusyLabel('渲染中…');
    const report = await renderSession(token, 'live', false, `${context.filesDir}/latent.log`);
    const t = report.timings;
    const ms = (v: number | undefined): string => v === undefined ? '—' : `${v.toFixed(1)} ms`;
    const renTotal = ms(t?.total_ms ?? report.elapsed_ms);
    const renSize = report.width === undefined || report.height === undefined
      ? '—' : `${report.width}×${report.height}`;
    // v0.47.5：分阶段耗时由 N-API 的 `timings` 透传（convert/open/engine/materialise/grade）。
    const renStages = t === undefined
      ? `会话建立 ${ms(opened.open_ms)} · 渲染 ${ms(report.elapsed_ms)}（引擎未返回 timings）`
      : `convert ${ms(t.convert_ms)} · open ${ms(t.open_ms)} · render ${ms(t.engine_ms)}`
        + ` · materialise ${ms(t.materialise_ms)} · grade ${ms(t.grade_ms)} · total ${ms(t.total_ms)}`;

    // kernel：init 时的 caps 是冷启动快照（hits/misses 必为 0），渲染后重读才是本次的值。
    let capsLive = '';
    try {
      capsLive = JSON.stringify(engineCapabilities());
    } catch (error) {
      capsLive = '';
    }
    const nextCapsText = (capsLive.length > 0 && capsLive !== '{}') ? capsLive : '';
    const cacheText = capsLive.length > 0 ? capsSection(capsLive, 'session_cache') : '';
    let renKernel = '引擎未上报（caps 无 backend.session_cache）';
    if (cacheText.length > 0) {
      const enabled = capsField(cacheText, 'enabled');
      const hits = capsField(cacheText, 'hits');
      const misses = capsField(cacheText, 'misses');
      const cam16 = capsField(cacheText, 'setup_cam16');
      const tc = capsField(cacheText, 'setup_tc_luts');
      renKernel = `setup 缓存 ${enabled === 'true' ? '启用' : '未启用'} · hits=${hits || '0'}`
        + ` misses=${misses || '0'} · setup_cam16=${cam16 || '0'} setup_tc_luts=${tc || '0'}`
        + `（本次渲染后快照）`;
    }

    const strips = report.progress?.strips;
    const stripRuns = strips === undefined ? 0 : strips.length;
    const stripRows = strips !== undefined && strips.length > 0 && strips[0].plan !== undefined
      ? strips[0].plan.length : 0;
    // `status=` 只放引擎原值（数字）；ok/reprint/striped 都是同一帧的事实，放同一行。
    const renStatus = `${report.ok ? 'ok' : 'fail'}`
      + ` · status=${report.status === undefined ? '—' : `${report.status}`}`
      + ` · reprint=${report.reprint === undefined ? '—' : `${report.reprint}`}`
      + ` · striped=${stripRuns > 0 ? `yes（${stripRuns} 段）` : 'no'}`
      + ` · strip_rows=${stripRuns > 0 ? `${stripRows}` : '—'}`
      + ` · first_frame=未上报（引擎无此字段）`;

    let renReason = '';
    let memCaptured = false;
    let memReason = '';
    let mem: MemoryReport | null = null;
    let clearEmptyReason = false;
    if (!report.ok) {
      renReason = `渲染失败（stage=${report.stage ?? '?'}）：${report.error ?? 'failed'}`;
    } else {
      clearEmptyReason = true;
      // v0.47.5：内存必须在会话还活着时抓（closeSession 之后池会归还，refresh 只能读到 0）。
      if (report.total_bytes !== undefined && report.total_bytes > 0) {
        memCaptured = true;
        memReason = '';
        mem = { total_bytes: report.total_bytes };
      } else {
        memCaptured = false;
        memReason = '引擎未上报（渲染后 spk_memory_report total_bytes=0：池已归还或统计未启用）';
      }
    }
    sink.onRenderResult({
      renTotal,
      renStages,
      renKernel,
      renSize,
      renStatus,
      renStatusOk: report.ok,
      renReason,
      capsText: nextCapsText,
      memCaptured,
      memReason,
      mem,
      clearEmptyReason
    });
  } catch (error) {
    sink.onPipelineError(formatDiagError(error));
  } finally {
    if (token.length > 0) {
      try {
        await closeSession(token);
      } catch (error) {
        // 关会话失败不影响四块信息
      }
    }
    try {
      await disposePrepared(prepared);
    } catch (error) {
      // 释放失败不影响四块信息
    }
  }
  return Date.now() - started;
}

// -------------------------------------------------------------------------
// 探针自检（v0.46.1 / FR-142，替代装探针 HAP）
// -------------------------------------------------------------------------
// 同一张内置样张，把「init → 解码 → 开会话 → 渲染 → solve → regrade →
// scene latitude → DI → JPEG444 → 内存审计 → 关会话」整条链路逐项跑一遍，
// 14 行 PASS/FAIL。

/** 一条 step 的安全包衣：炸了就记 FAIL，不中断整链，并落盘到 latent.log。 */
export async function executeProbeStep(
  context: common.UIAbilityContext,
  index: number,
  name: string,
  body: () => Promise<string>,
  onStep: (index: number, ok: boolean, row: string) => void
): Promise<boolean> {
  let ok = false;
  let detail = '';
  try {
    detail = await body();
    ok = true;
    onStep(index, true, `PASS · ${name} · ${detail}`);
  } catch (error) {
    detail = formatDiagError(error);
    onStep(index, false, `FAIL · ${name} · ${detail}`);
  }
  // v0.47.5：14 行结果同时写进 latent.log，用户导出日志就能看到哪一条 FAIL，
  // 不用再截图。格式：`probe: stage N PASS/FAIL <name> · <detail>`。
  try {
    LogService.append(`${context.filesDir}/latent.log`, 'probe',
      `stage ${index + 1} ${ok ? 'PASS' : 'FAIL'} ${name} · ${detail}`);
  } catch (ignored) {
    // 日志失败不影响自检
  }
  return ok;
}

/** 顺序执行全部 14 项引擎探针自检，通过 `sink` 实时回写每步状态与最终汇总。 */
export async function executeProbeStages(
  context: common.UIAbilityContext,
  inputSpace: string,
  sink: ProbeStageSink
): Promise<void> {
  let token = '';
  let prepared: PreparedImage | null = null;
  let passCount = 0;
  const runStep = async (index: number, name: string, body: () => Promise<string>): Promise<void> => {
    const ok = await executeProbeStep(context, index, name, body, sink.onStep);
    if (ok) passCount += 1;
  };
  try {
    const logPath = `${context.filesDir}/latent.log`;

    // 样张准备（stage 1–3 的共同依赖）。
    const raw = context.resourceManager.getRawFileContentSync(SAMPLE_RAWFILE);
    const buffer = raw.buffer.slice(raw.byteOffset, raw.byteOffset + raw.byteLength) as ArrayBuffer;
    prepared = await prepareImageAsync(buffer);
    const small = scalePrepared(prepared, DIAG_LONG_EDGE);
    const params = buildDiagRenderParams(inputSpace, false);

    // stage 1：资源部署 + 引擎 init。
    await runStep(0, '资源部署 + 引擎 init', async () => {
      const dir = (await ensureResourcesAsync(context)).dir;
      const init = await initEngine(dir);
      if (!init.ok) throw new Error(`init stage=${init.stage ?? '?'} ${init.error ?? ''}`);
      return `create ${init.create_ms?.toFixed(0) ?? '—'}ms · warm ${init.warm_up_ms?.toFixed(0) ?? '—'}ms`;
    });

    // stage 2：内置样张解码。
    await runStep(1, '内置样张解码（prepareImage）', async () => {
      if (prepared === null || prepared.rgba.byteLength === 0) {
        throw new Error('rgba 空');
      }
      return `${prepared.width}×${prepared.height} · ${prepared.bits}bit · ${prepared.dynamicRange}`;
    });

    // stage 3：缩放（scalePrepared）。
    await runStep(2, '像素预算缩放（scalePrepared）', async () => {
      return `${small.width}×${small.height}（目标 ${DIAG_LONG_EDGE} 长边）`;
    });

    // stage 4：开会话。
    await runStep(3, '开会话（openSession）', async () => {
      const opened = await openSession(small.rgba, small.width, small.height, logPath, params);
      if (!opened.ok || (opened.token ?? '').length === 0) {
        throw new Error(`stage=${opened.stage ?? '?'} ${opened.error ?? ''}`);
      }
      token = opened.token ?? '';
      return `open ${opened.open_ms?.toFixed(1) ?? '—'}ms`;
    });

    // stage 5：整帧渲染（live 档）。
    await runStep(4, '整帧渲染（renderSession live）', async () => {
      if (token.length === 0) throw new Error('无会话（stage 4 失败）');
      const report = await renderSession(token, 'live', false, logPath);
      if (!report.ok) throw new Error(`stage=${report.stage ?? '?'} status=${report.status ?? '?'}`);
      return `${report.width}×${report.height} · ${report.elapsed_ms?.toFixed(1) ?? '—'}ms`;
    });

    // stage 6：重印（同参数第二帧，应命中缓存/快速重印）。
    await runStep(5, '重印（renderSession 第二次）', async () => {
      if (token.length === 0) throw new Error('无会话');
      const report = await renderSession(token, 'live', false, logPath);
      if (!report.ok) throw new Error(`stage=${report.stage ?? '?'} status=${report.status ?? '?'}`);
      return `${report.elapsed_ms?.toFixed(1) ?? '—'}ms · cache=${report.cache ?? 'rendered'}`;
    });

    // stage 7：solve 曝光。
    await runStep(6, 'solve 曝光（solveSession exposure）', async () => {
      if (token.length === 0) throw new Error('无会话');
      const solve = await solveSession(token, 'exposure');
      if (!solve.ok) throw new Error(`stage=${solve.stage ?? '?'} ${solve.error ?? ''}`);
      return `target=exposure · ${solve.ms?.toFixed(1) ?? '—'}ms`;
    });

    // stage 8：solve 滤镜组。
    await runStep(7, 'solve 滤镜组（solveSession filter_pack）', async () => {
      if (token.length === 0) throw new Error('无会话');
      const solve = await solveSession(token, 'filter_pack');
      if (!solve.ok) throw new Error(`stage=${solve.stage ?? '?'} ${solve.error ?? ''}`);
      return `target=filter_pack · ${solve.ms?.toFixed(1) ?? '—'}ms`;
    });

    // stage 9：调色快路径（regrade）。
    await runStep(8, '调色快路径（regradeSession）', async () => {
      if (token.length === 0) throw new Error('无会话');
      // native read_grade() 只认 6 个数（temperature/tint/contrast/brightness/saturation/
      // vibrance）；旧的 4 个数会被整条拒成 `stage=args`。0.5 仍然是非中性值。
      const grade = [0.5, 0.5, 0.5, 0.5, 0.5, 0.5];
      const report = await regradeSession(token, 'live', grade, logPath);
      if (!report.ok) throw new Error(`stage=${report.stage ?? '?'} status=${report.status ?? '?'}`);
      // 6b：regrade 回包没有 `cache` 字段，旧写法这里永远显示 `cache=rendered`。
      return `${report.grade_ms?.toFixed(1) ?? '—'}ms · cache=${regradeCacheTag(report.ok, report.stage)}`;
    });

    // stage 10：场景宽容度（scene latitude）。
    await runStep(9, '场景宽容度（measureSceneLatitude）', async () => {
      if (token.length === 0) throw new Error('无会话');
      const lat = await measureSceneLatitude(token, '{}');
      if (!lat.ok) throw new Error(`stage=${lat.stage ?? '?'} ${lat.error ?? ''}`);
      return `lat_ms=${lat.ms?.toFixed(1) ?? '—'}`;
    });

    // stage 11：数字中间片（DI 写 16bit TIFF）。
    await runStep(10, '数字中间片（renderDigitalIntermediate）', async () => {
      if (token.length === 0) throw new Error('无会话');
      const di = await renderDigitalIntermediate(token, `${context.filesDir}/probe-di.tif`, logPath);
      if (!di.ok) throw new Error(`stage=${di.stage ?? '?'} ${di.error ?? ''}`);
      return `${di.width ?? '?'}×${di.height ?? '?'} · ${(di.bytes ?? 0) / 1024}KB`;
    });

    // stage 12：JPEG 4:4:4 编码。
    await runStep(11, 'JPEG 4:4:4 编码（encodeJpeg444Native）', async () => {
      const jpg = await encodeJpeg444Native(small.rgba.slice(0), small.width, small.height, 92);
      if (jpg.byteLength === 0) throw new Error('输出 0 字节');
      return `${(jpg.byteLength / 1024).toFixed(1)}KB`;
    });

    // stage 13：内存审计（memoryReport）。
    await runStep(12, '内存审计（memoryReport）', async () => {
      // v0.55.0 leftover / 项 4：TaskPool 版，不在 UI 线程等 g_mu。
      const mem = await memoryReportAsync();
      const total = mem.total_bytes ?? 0;
      if (total <= 0) throw new Error('total_bytes=0');
      return `${(total / 1024 / 1024).toFixed(1)}MB`;
    });

    // stage 14：关会话。
    await runStep(13, '关会话（closeSession）', async () => {
      if (token.length === 0) throw new Error('无会话');
      await closeSession(token);
      token = '';
      return 'ok';
    });

    const summary = `${passCount}/14 PASS${passCount === 14 ? '' : '（FAIL 项见上）'}`;
    sink.onSummary(summary, passCount);
    try {
      LogService.append(`${context.filesDir}/latent.log`, 'probe', `summary ${passCount}/14 PASS`);
    } catch (ignored) {
      // 日志失败不影响自检
    }
  } catch (error) {
    sink.onError(formatDiagError(error));
  } finally {
    if (token.length > 0) {
      try {
        await closeSession(token);
      } catch (ignored) {
        // 收尾失败不影响结果行
      }
    }
    if (prepared !== null) {
      try {
        await disposePrepared(prepared);
      } catch (ignored) {
        // 收尾失败不影响结果行
      }
    }
  }
}
