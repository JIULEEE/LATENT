/**
 * 做什么：4 个预览渲染服务（preset / film / market / sampleMatrix）的共享基础设施。
 * 依赖谁：engineService（会话与状态）、resourceService（资源部署）、imageService（PreparedImage）、
 *         storageService（写盘忙门）、model/frameParams（片门比例）、logService。
 * 被谁用：presetPreviewService、filmPreviewService、marketPreviewService、sampleMatrixService。
 *
 * 设计原则：只收拢无分歧的底层机制（错误格式化、FNV-1a 短哈希、目录/文件安全操作、
 * 片门比例与居中裁切、RGBA→JPEG 编码写盘、引擎初始化检查、会话开关与渲染回收），
 * 缓存键版本、目录路径、排队策略与对外 API 仍由各服务各自负责，保持 100% 兼容。
 */
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import {
  closeSession,
  engineStatusAsync,
  initEngine,
  openSession,
  renderSession
} from './engineService';
import { ensureResourcesAsync } from './resourceService';
import { PreparedImage } from './imageService';
import { FRAME_FORMATS, FrameFormat, frameGateRatio } from '../model/frameParams';
import { LogService } from './logService';
import { RenderParams } from '../model/types';
import { beginTempWrite, endTempWrite } from './storageService';

/** 将任意异常对象转为可读消息文本。 */
export function messageOf(error: Object): string {
  return error instanceof Error ? error.message : String(error);
}

/** FNV-1a 32 位短哈希（8 位小写十六进制）：只用于缓存键，不用于安全场景。 */
export function shortHash(text: string): string {
  let hash = 0x811c9dc5;
  for (let i = 0; i < text.length; i++) {
    hash = hash ^ text.charCodeAt(i);
    hash = Math.imul(hash, 0x01000193) >>> 0;
  }
  return hash.toString(16).padStart(8, '0');
}

/** 幂等创建目录（已存在时静默忽略）。 */
export function ensureDirSync(dir: string): void {
  if (dir.length === 0) return;
  try {
    fs.mkdirSync(dir, true);
  } catch (error) {
    // 目录已存在
  }
}

/** 安全列出目录文件名；目录不存在或不可读时返回空数组。 */
export function listDirSafe(dir: string): string[] {
  if (dir.length === 0) return [];
  try {
    return fs.listFileSync(dir);
  } catch (error) {
    return [];
  }
}

/** 安全删除单个文件；不存在或删除失败时忽略。 */
export function unlinkSafe(path: string): void {
  if (path.length === 0) return;
  try {
    fs.unlinkSync(path);
  } catch (error) {
    // 删不掉或文件不存在时不阻塞主流程
  }
}

/** 清空目录下所有文件（保留目录本身）。 */
export function clearDirFiles(dir: string): void {
  const names = listDirSafe(dir);
  for (let i = 0; i < names.length; i++) {
    unlinkSafe(`${dir}/${names[i]}`);
  }
}

/** 同步读取 rawfile 并拷贝为独立 ArrayBuffer。 */
export function readRawFileBuffer(context: common.UIAbilityContext, rawfileName: string): ArrayBuffer {
  const raw = context.resourceManager.getRawFileContentSync(rawfileName);
  return raw.buffer.slice(raw.byteOffset, raw.byteOffset + raw.byteLength) as ArrayBuffer;
}

/**
 * 严格按 `FRAME_FORMATS` 查片门裁切比例（宽/高 = 1 / fmt.ratio）；未知 id 返回 0（不裁）。
 */
export function frameCropRatio(frameId: string): number {
  for (let i = 0; i < FRAME_FORMATS.length; i++) {
    const fmt: FrameFormat = FRAME_FORMATS[i];
    if (fmt.id === frameId && fmt.ratio > 0) return 1 / fmt.ratio;
  }
  return 0;
}

/**
 * 片门裁切比例（支持 135 半格双帧 `pair` 口径，未知 id 随 `frameGateRatio` 退回 135）。
 */
export function gateCropRatio(frameId: string, pair: boolean): number {
  const ratio = frameGateRatio(frameId, pair);
  return ratio > 0 ? 1 / ratio : 0;
}

/**
 * 居中裁到 `ratio = 宽/高`（两边取偶）；已经同形或参数无效时原样返回。
 * 产物标记为 8bit `sdr8` 且清空 `nativeToken`，避免拿预览数据去开 16bit 会话。
 */
export function cropPreparedForPreview(prepared: PreparedImage, ratio: number): PreparedImage {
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

/** JPEG 落盘选项。 */
export interface JpegWriteOptions {
  quality: number;
  /** true 时先写 `.tmp` 再原子 rename，避免中断留下半张图。 */
  atomicTemp?: boolean;
  /** true 时通过 storageService 登记写盘忙门，避免与清缓存并发冲突。 */
  trackTempWrite?: boolean;
}

async function writeJpegInner(
  rgbaPath: string,
  width: number,
  height: number,
  path: string,
  quality: number,
  atomicTemp: boolean
): Promise<void> {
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
  const target = atomicTemp ? `${path}.tmp` : path;
  let out: fs.File | null = null;
  try {
    out = fs.openSync(target, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    await packer.packToFile(pixelMap, out.fd, { format: 'image/jpeg', quality: quality });
    fs.closeSync(out);
    out = null;
    if (atomicTemp) {
      fs.renameSync(target, path);
    }
  } catch (error) {
    if (out !== null) {
      fs.closeSync(out);
      out = null;
    }
    unlinkSafe(target);
    throw new Error(`jpeg: ${messageOf(error)}`);
  } finally {
    if (out !== null) fs.closeSync(out);
    await packer.release();
    pixelMap.release();
  }
}

/**
 * 将引擎输出的原始 RGBA 文件编码为 JPEG 写入目标路径，并在 `finally` 释放 PixelMap 与 Packer。
 */
export async function writeJpegFromRgba(
  rgbaPath: string,
  width: number,
  height: number,
  path: string,
  options: JpegWriteOptions
): Promise<void> {
  const atomicTemp = options.atomicTemp === true;
  if (options.trackTempWrite === true) {
    beginTempWrite();
    try {
      await writeJpegInner(rgbaPath, width, height, path, options.quality, atomicTemp);
    } finally {
      endTempWrite();
    }
    return;
  }
  await writeJpegInner(rgbaPath, width, height, path, options.quality, atomicTemp);
}

/**
 * 确保引擎已初始化：先通过 `engineStatusAsync()` 异步探活，未初始化则部署资源并 `initEngine`。
 * 返回实际使用的 `resourcesDir`。
 */
export async function ensureEngineReady(
  context: common.UIAbilityContext | null,
  resourcesDir: string,
  logPath: string,
  tag: string
): Promise<string> {
  let ready = false;
  try {
    // 审计 10b：engineStatus 要拿 native 的 g_mu，首页预热持锁约 1 s；同步调会卡 UI。
    ready = (await engineStatusAsync()).ok;
  } catch (error) {
    ready = false;
  }
  if (ready) return resourcesDir;
  if (context === null) throw new Error('engine 未 init，且没有 context');
  const started = Date.now();
  const dir = resourcesDir.length > 0 ? resourcesDir : (await ensureResourcesAsync(context)).dir;
  const init = await initEngine(dir);
  if (!init.ok) throw new Error(`engine init ${init.stage ?? '?'}: ${init.error ?? 'failed'}`);
  LogService.append(logPath, tag, `engine init wall_ms=${Date.now() - started} resources=${dir}`);
  return dir;
}

/** 安全关闭会话：异常吞掉，可选写入日志。 */
export async function closeSessionSafe(token: string, logPath?: string, tag?: string): Promise<void> {
  if (token.length === 0) return;
  try {
    await closeSession(token);
  } catch (error) {
    if (logPath !== undefined && tag !== undefined && tag.length > 0) {
      LogService.append(logPath, tag, `close ignored ${messageOf(error)}`);
    }
  }
}

/** 传给 `renderSession` 的 4 组调色数组。 */
export interface PreviewGradeArrays {
  grade: number[];
  lgg: number[];
  curves: number[];
  hsl: number[];
}

/** 针对已打开会话执行渲染并写盘的选项。 */
export interface PreviewTokenRenderOptions {
  regrade?: boolean;
  gradeArrays?: PreviewGradeArrays;
  isCancelled?: () => boolean;
}

/** 预览会话渲染请求。 */
export interface PreviewSessionRequest {
  image: PreparedImage;
  logPath: string;
  params: RenderParams;
  resolveOutputPath: (width: number, height: number) => string;
  jpegOptions: JpegWriteOptions;
  isCancelled?: () => boolean;
  beforeRender?: (token: string) => Promise<void>;
  regrade?: boolean;
  gradeArrays?: PreviewGradeArrays;
  closeLogTag?: string;
}

/** 预览会话渲染结果。 */
export interface PreviewSessionResult {
  ok: boolean;
  cancelled: boolean;
  path: string;
  width: number;
  height: number;
  elapsedMs: number;
  stage: string;
  error: string;
}

/**
 * 使用已有 `token` 执行 `renderSession('live')` 并将输出 RGBA 编码落盘为 JPEG。
 */
export async function renderTokenToJpeg(
  token: string,
  logPath: string,
  resolveOutputPath: (width: number, height: number) => string,
  jpegOptions: JpegWriteOptions,
  options?: PreviewTokenRenderOptions
): Promise<PreviewSessionResult> {
  const regrade = options?.regrade === true;
  const arrays = options?.gradeArrays;
  const report = arrays !== undefined
    ? await renderSession(token, 'live', regrade, logPath,
      arrays.grade, arrays.lgg, arrays.curves, arrays.hsl)
    : await renderSession(token, 'live', regrade, logPath);
  if (!report.ok) {
    return {
      ok: false, cancelled: false, path: '', width: 0, height: 0, elapsedMs: 0,
      stage: report.stage ?? 'render', error: report.error ?? 'failed'
    };
  }
  if (options?.isCancelled !== undefined && options.isCancelled()) {
    return {
      ok: false, cancelled: true, path: '', width: 0, height: 0,
      elapsedMs: report.elapsed_ms ?? 0, stage: '', error: ''
    };
  }
  const width = report.width ?? 0;
  const height = report.height ?? 0;
  const rgbaPath = report.rgba_path ?? '';
  if (width <= 0 || height <= 0 || rgbaPath.length === 0) {
    return {
      ok: false, cancelled: false, path: '', width: 0, height: 0, elapsedMs: 0,
      stage: 'render', error: 'render 未返回像素'
    };
  }
  const path = resolveOutputPath(width, height);
  await writeJpegFromRgba(rgbaPath, width, height, path, jpegOptions);
  if (options?.isCancelled !== undefined && options.isCancelled()) {
    return {
      ok: false, cancelled: true, path: path, width: width, height: height,
      elapsedMs: report.elapsed_ms ?? 0, stage: '', error: ''
    };
  }
  return {
    ok: true,
    cancelled: false,
    path: path,
    width: width,
    height: height,
    elapsedMs: report.elapsed_ms ?? 0,
    stage: '',
    error: ''
  };
}

/**
 * 一次性预览会话封装：`openSession` → 可选 `beforeRender` → `renderTokenToJpeg` → `finally closeSessionSafe`。
 * 确保任何异常或取消路径都一定会释放原生会话。
 */
export async function renderPreviewSession(req: PreviewSessionRequest): Promise<PreviewSessionResult> {
  let token = '';
  try {
    const opened = await openSession(
      req.image.rgba, req.image.width, req.image.height, req.logPath, req.params);
    if (!opened.ok || (opened.token ?? '').length === 0) {
      return {
        ok: false, cancelled: false, path: '', width: 0, height: 0, elapsedMs: 0,
        stage: opened.stage ?? 'open', error: opened.error ?? 'failed'
      };
    }
    token = opened.token ?? '';
    if (req.isCancelled !== undefined && req.isCancelled()) {
      return { ok: false, cancelled: true, path: '', width: 0, height: 0, elapsedMs: 0, stage: '', error: '' };
    }
    if (req.beforeRender !== undefined) {
      await req.beforeRender(token);
    }
    return await renderTokenToJpeg(token, req.logPath, req.resolveOutputPath, req.jpegOptions, {
      regrade: req.regrade,
      gradeArrays: req.gradeArrays,
      isCancelled: req.isCancelled
    });
  } catch (error) {
    return {
      ok: false, cancelled: false, path: '', width: 0, height: 0, elapsedMs: 0,
      stage: 'exception', error: messageOf(error)
    };
  } finally {
    await closeSessionSafe(token, req.logPath, req.closeLogTag);
  }
}
