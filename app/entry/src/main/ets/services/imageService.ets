/**
 * 做什么：把一张图解码成引擎要的 RGBA8888。两入口：
 *         `prepareImage` = 用户照片，保持原始画幅与原始分辨率（只在超过安全上限时缩）；
 *         `prepareSample` = 内置样张，走同一条路径。
 *         文件尾部的「导入来源」段（v0.32.0）另管两套 picker：图库 / 文件。
 * 依赖谁：@kit.ImageKit、@kit.AbilityKit、@kit.CoreFileKit(picker)。
 * 被谁用：EditorVM（首帧 + 换照片）、S1Home（导入来源选择）；不直接调用 NAPI。
 *
 * 尺寸约定：
 * - 引擎对奇数尺寸不友好，短边（以及缩放后的长边）一律向上取偶；
 * - **绝不放大**：源长边 ≤ 上限时原样用。引擎 `full` 档 = 会话里那份负片的原始分辨率，
 *   在这里缩过的图，导出就永远大不了（真机首跑把 1318×1036 放大成了 1600×1258）；
 * - 像素护栏：唯一来源是设置页三档（`model/imageBudget#importLimitPixels`）：
 *   省内存 12 MP / 标准 24 MP / 按原始尺寸 45.4 MP。所有 `prepare*` 的 `maxPixels`
 *   默认都取 `openPixelBudget()`，页面不得再传写死的 MP 数。
 *   真机实测 24 MP 峰值 2.71 GB 可用，45 MP 会 `VK_ERROR_DEVICE_LOST`。
 */
import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { preferences } from '@kit.ArkData';
import { BusinessError } from '@kit.BasicServicesKit';
import { hidebug, hilog } from '@kit.PerformanceAnalysisKit';
import { cropRectFor, fitLongEdgeSize, fitPixelBudgetSize } from '../model/cropMath';
import {
  IMPORT_LIMIT_MEMORY,
  IMPORT_LIMIT_PREF_KEY,
  IMPORT_LIMIT_STANDARD,
  IMPORT_PREFS_STORE,
  importLimitPixels,
  normalizeImportLimit,
  RAM_FALLBACK_MB,
  ramMbFromKb,
  resolveImportLimit
} from '../model/imageBudget';
import type { ImportLimit } from '../model/imageBudget';
import {
  inspectPrepared as inspectPreparedNative,
  prepareRawNative,
  prepareTiffNative,
  probeImageFile,
  probeRawFile,
  releasePrepared as releasePreparedNative
} from './engineService';
import { isLibRawName, probeVerdict, RawWb, normalizeRawWb } from '../model/rawGuard';
import { isXTransModel } from '../model/xtrans';
import { ProbeReport, RawProbeReport, TiffPrepareReport } from '../model/types';
import { beginTempWrite, endTempWrite } from './storageService';
import { readSourceExifBytes } from './exifReader';
import type { SourceExif } from './exifReader';

export interface PreparedImage {
  rgba: ArrayBuffer;
  width: number;
  height: number;
  /** 解码时的原始像素数（缩放前），用来判断是否被像素预算缩过。 */
  sourcePixels: number;
  /** 本次实际生效的像素预算（12 MP 或 24 MP）。 */
  budgetPixels: number;
  /** 是否因像素预算被缩小（源图超过预算）。 */
  downscaled: boolean;
  /**
   * 内部缓冲位深（8 或 16）。8bit 路径永远是 8；16bit TIFF 是 native 侧跑完
   * 往返验证得到的实际值（`prepare.bufferBits`），不是写死的常量。
   */
  bits: number;
  /**
   * 非空 = 引擎输入在 native 侧那份 0..1 线性 float 缓冲里，`rgba` 只是 UI 预览。
   * 此时开会话必须走 `openSessionLinear(token)`，绝不能再用 `rgba`。
   */
  nativeToken: string;
  /**
   * 非空 = 这份是 16bit 源的**片门取景**：`"x,y,w,h"`（native 缓冲里的像素矩形）。
   * `nativeToken` 仍指向那份完整的 float 缓冲（与未裁的那份共用，不另占一份），
   * 开会话时由 native 按这个矩形裁出来送引擎；`rgba` / `width` / `height` 是裁后的预览。
   */
  nativeCrop?: string;
  /** `linear`（16bit 线性光）或 `sdr8`。 */
  dynamicRange: string;
  /**
   * G9：true = 这份缓冲由 LibRaw 解出（含从 TIFF 路径按内容回退过来的 RAW）。
   * 只有它为 true 时编辑器才显示「白平衡」；8bit / 真正 16bit TIFF 不显示。
   */
  rawSource?: boolean;
  /** G9：本次解码用的白平衡；temp=0 = 沿用相机白平衡（缺省 / 旧行为）。 */
  rawWb?: RawWb;
  /**
   * 非空 = 这次解码有一句必须告诉用户的话（目前只有 RAW 走了半尺寸）。
   * 由导入页在 `createFrom()` 之后 toast，不在解码层直接弹（这里没有 UI 上下文）。
   */
  scaledNote?: string;
  /**
   * 与 `scaledNote` 同值，语义更明确的别名：非空 = 导入成功但有话要说
   * （RAW 半尺寸 / X-Trans 近似解码）。页面只 toast 一次即可。
   */
  warning?: string;
}

/**
 * `probeRaw` 的预判字段。native 已经返回这些键，但共享的 `RawProbeReport` 定义在
 * `model/types.ets`（本批由别的代理维护，不能改），所以在服务层用扩展接口接住。
 * 运行时就是同一个 JSON 对象，不影响序列化。
 */
interface RawProbePreflight extends RawProbeReport {
  /** LibRaw filters==9，或 DNG CFARepeatPatternDim/CFAPattern 是 6x6 排列。 */
  xtrans?: boolean;
  /** TIFF/DNG 的 Compression(259)；34892 = 有损 DNG。0 = 文件没写。 */
  compression?: number;
  /** DNGVersion(50706) 的人读串，如 `1.4.0.0`；非 DNG 为 `0.0.0.0`。 */
  dngVersion?: string;
}

/** 边框预算的结果：`pm` 还是同一个 PixelMap（原地缩放），`scaled` 表示缩过。 */
export interface BorderFit {
  pm: image.PixelMap;
  scaled: boolean;
}

/**
 * 默认会话像素上限（「导入保留原图」关掉时）：12 MP，省内存。
 * G4 起不再写独立魔法数：与设置页「省内存」档共用 `imageBudget` 的同一常量。
 */
export const OPEN_PIXELS_DEFAULT = IMPORT_LIMIT_MEMORY;
/**
 * 高像素会话上限（默认）：真机实测峰值 2.71 GB，45 MP 直接 `VK_ERROR_DEVICE_LOST`。
 * 与设置页「标准」档共用同一常量；真正生效的预算由 `openPixelBudget()` 按用户档位给出。
 */
export const OPEN_PIXELS_HIGH = IMPORT_LIMIT_STANDARD;
/**
 * 边框（overscan）会话的像素预算。引擎侧边框要一整张 float32 三通道画布，
 * 24 MP 的会话会让这张画布更大，所以开边框时一律压到 12 MP（设计文档 §1）。
 *
 * TODO(v0.22): 这是 FR-19 S3（分带执行器解封 overscan）之后唯一还能抬的常量。
 * S3 只把「边框画布一次 launch」拆成按画布行分带，画布本身仍是**一整张**
 * （45 MP 片门 → 8578×7965 ≈ 68 MP，三通道 float32 ≈ 782 MiB），所以分母没变；
 * 变的只是执行期间的那一份带拷贝。宿主机（RTX 3060 Ti，8 GB）实测：
 * 12 MP 边框样本 4000×2681（画布 4182×3862 = 16.15 MP）峰值池 1109 MiB
 * （strip_rows=1024；不分带 1163 MiB），总内存 1421 MB（不分带 1592 MB）；
 * 45 MP 边框只在分带下跑得通（不分带 `VkResult -2` 失败）。
 * 抬到 24 MP 需要的是**真机**边框峰值，本批没有设备（掉线），未测 → 不改。
 *
 * v0.21.0（FR-19 S4）把 IIR 也变成了带 warm-up 的分带，45 MP 帧的
 * `film_blurs` 因此从整帧 sweep 降到 450 行 halo 的带（实测峰值池 2622 MiB，
 * 其中仍占大头的是 `film_couplers`：DIR 尾部 σ≈130 px 的 IIR 要 ~2000 行
 * warm-up，比整帧 sweep 还贵，所以它仍然整帧跑）。**45 MP 的边框画布峰值没变**，
 * 这个常量继续按真机实测再抬。
 */
export const BORDER_PIXELS = 12_000_000;

/** 导入上限的持久化键：三档 `memory | standard | original`（v0.44.x G4）。 */
export const IMPORT_LIMIT_KEY = IMPORT_LIMIT_PREF_KEY;

/**
 * 当前导入上限档位。
 *
 * 新键 `importLimit` 是唯一事实来源；老键 `importOriginal`（布尔）只在迁移时读一次。
 * 迁移规则：老用户关过「保留原图」→ memory（12 MP），否则 standard（24 MP）。
 */
export function currentImportLimit(): ImportLimit {
  const raw = AppStorage.get<string>('importLimit');
  if (raw !== undefined) return normalizeImportLimit(raw);
  const original = AppStorage.get<boolean>('importOriginal');
  return original === false ? 'memory' : 'standard';
}

/**
 * 当前会话像素预算。
 *
 * 由三档导入上限换算：12 / 24 / 45.4 MP（按原始尺寸仍受引擎单帧上限约束）。
 * `allow24mp` 是导出档位的开关，不再兼任导入预算：导入预算只由这一项决定，
 * 否则用户为了导出打开 24 MP，会意外把每张照片的内存都翻倍。
 */
export function openPixelBudget(): number {
  return importLimitPixels(currentImportLimit());
}

/**
 * 读持久化的导入上限。冷启动由 `EntryAbility.onCreate` 回填 AppStorage（同一个库、同一个键、
 * 同一条迁移规则 `resolveImportLimit`），设置页 aboutToAppear 再读一次用于显示。
 * 没有新键时按老布尔键迁移；`legacyOriginal` 由调用方从 debugService 读出。
 */
export function loadImportLimit(context: common.UIAbilityContext, legacyOriginal: boolean): ImportLimit {
  try {
    const prefs = preferences.getPreferencesSync(context, { name: IMPORT_STORE });
    const stored = prefs.getSync(IMPORT_LIMIT_KEY, '') as string;
    return resolveImportLimit(stored, legacyOriginal);
  } catch (error) {
    // 读不到就按迁移规则走，不影响本次会话
  }
  return resolveImportLimit('', legacyOriginal);
}

/** 设备物理内存（MB），进程内只读一次。0 = 还没读。 */
let cachedRamMb = 0;

/**
 * 设备物理内存（MB）：`hidebug.getSystemMemInfo().totalMem`（/proc/meminfo 的 MemTotal，单位 KB，
 * API 12 起可用，无需权限；已核对 SDK `@ohos.hidebug.d.ts`）。
 * 读不到 / 读数异常时回落 `RAM_FALLBACK_MB`（4096），并且**不缓存**失败，下次再试。
 */
export function deviceRamMb(): number {
  if (cachedRamMb > 0) return cachedRamMb;
  try {
    const totalKb = Number(hidebug.getSystemMemInfo().totalMem);
    const mb = ramMbFromKb(totalKb);
    hilog.info(0xD005, 'LatentM1', 'device ram totalKb=%{public}s mb=%{public}d', `${totalKb}`, mb);
    if (totalKb > 0) cachedRamMb = mb;
    return mb;
  } catch (error) {
    hilog.warn(0xD005, 'LatentM1', 'device ram unavailable, fallback %{public}d MB', RAM_FALLBACK_MB);
    return RAM_FALLBACK_MB;
  }
}

/** 持久化导入上限；失败不影响本次会话。 */
export function saveImportLimit(context: common.UIAbilityContext, limit: ImportLimit): void {
  try {
    const prefs = preferences.getPreferencesSync(context, { name: IMPORT_STORE });
    prefs.putSync(IMPORT_LIMIT_KEY, limit);
    // flush 是异步的：不 catch 会变成未处理的 Promise rejection。
    prefs.flush().catch((): void => {
      // 落盘失败只影响下次冷启动的档位
    });
  } catch (error) {
    // 存不下也不影响本次会话
  }
}

/** 源图像素尺寸（探测失败时抛错，由调用方决定是否跳过预算）。 */
export interface SourceDimensions {
  width: number;
  height: number;
}

/**
 * 只读文件头探测源图尺寸：不解码整张图，导入前算预算用。
 *
 * `createImageSource(fd)` 会自己读所需的头部；RAW / TIFF 可能不支持，抛错让调用方兜底。
 * fd 只读打开，探测完立刻关；ImageSource 也显式 release，避免大图反复选时累积。
 */
export async function probeDimensions(path: string): Promise<SourceDimensions> {
  const file = fs.openSync(path, fs.OpenMode.READ_ONLY);
  let source: image.ImageSource | undefined;
  try {
    source = image.createImageSource(file.fd);
    if (source === undefined) throw new Error('cannot create ImageSource');
    const info = await source.getImageInfo();
    const width = info.size.width;
    const height = info.size.height;
    if (width <= 0 || height <= 0) throw new Error('image size invalid');
    return { width: width, height: height };
  } finally {
    if (source !== undefined) {
      try {
        await source.release();
      } catch (error) {
        // 释放失败不影响探测结果
      }
    }
    try {
      fs.closeSync(file);
    } catch (error) {
      // fd 已随 source 释放时忽略
    }
  }
}


/**
 * v0.54.1 / B4：`prepareImage` 的异步版 —— **只把解码那一步挪下 UI 线程**。
 *
 * 为什么要单独一个：`createPixelMapSync` 在 UI 线程解一张 24 MP JPEG 要几百毫秒，
 * 首进编辑页那一下「白屏→出图」主要就等它。`createPixelMap`（Promise 版）是同一套
 * 解码器，只是回调式返回；后面 `fitLongEdge` / `fitPixelBudget` / `readOut` 都是
 * 已经缩过的 PixelMap 上的小操作（几十毫秒），保持同步，调用方语义不变（仍是 await）。
 */
async function decodeAsync(buffer: ArrayBuffer): Promise<image.PixelMap> {
  if (buffer.byteLength === 0) throw new Error('image buffer detached');
  const source = image.createImageSource(buffer);
  if (source === undefined) throw new Error('cannot create ImageSource');
  // try/finally：`createPixelMap` reject（坏图 / 内存不足）时 ImageSource 也必须放掉，
  // 否则它一直攥着整份压缩流，连选几张坏图就是几十 MB。
  try {
    const pixelMap = await source.createPixelMap({ desiredPixelFormat: image.PixelMapFormat.RGBA_8888 });
    if (pixelMap === undefined) throw new Error('decode failed');
    return pixelMap;
  } finally {
    source.release().catch(() => {
      // 释放失败不影响已解码的 PixelMap。
    });
  }
}

/** 解码成 RGBA8888 的 PixelMap（原尺寸，不缩放）。 */
function decode(buffer: ArrayBuffer): image.PixelMap {
  if (buffer.byteLength === 0) throw new Error('image buffer detached');
  const source = image.createImageSource(buffer);
  if (source === undefined) throw new Error('cannot create ImageSource');
  const pixelMap = source.createPixelMapSync({ desiredPixelFormat: image.PixelMapFormat.RGBA_8888 });
  // ImageSource 会一直拿着整份压缩流：解码完就放，避免大图选两次就翻倍。
  source.release().catch(() => {
    // 释放失败不影响已解码的 PixelMap。
  });
  if (pixelMap === undefined) throw new Error('decode failed');
  return pixelMap;
}

/**
 * 等比缩到长边 = maxLongEdge。不裁切：用户照片的画幅是内容的一部分。
 * 只在「源长边 > maxLongEdge」时缩；`maxLongEdge <= 0` 表示不设长边上限。
 * **不放大**：小图原样用，live 档的 1600 由引擎自己降（render(token, "live")）。
 */
function fitLongEdge(pixelMap: image.PixelMap, maxLongEdge: number): void {
  const info = pixelMap.getImageInfoSync();
  const w = info.size.width;
  const h = info.size.height;
  if (w <= 0 || h <= 0) throw new Error('image size invalid');
  const target = fitLongEdgeSize(w, h, maxLongEdge);
  if (target === null) return;
  scaleTo(pixelMap, target.width, target.height);
}

/**
 * `scaleSync` 用浮点比例，可能落到 ±1px（奇数或差一像素）。
 * 再按实际尺寸补一次缩放，保证最终就是目标尺寸——引擎对奇数边不友好。
 */
function scaleTo(pixelMap: image.PixelMap, targetW: number, targetH: number): void {
  const info = pixelMap.getImageInfoSync();
  if (info.size.width === targetW && info.size.height === targetH) return;
  pixelMap.scaleSync(targetW / info.size.width, targetH / info.size.height);
  const after = pixelMap.getImageInfoSync();
  if (after.size.width !== targetW || after.size.height !== targetH) {
    pixelMap.scaleSync(targetW / after.size.width, targetH / after.size.height);
  }
}

/**
 * 像素预算护栏：`w*h > maxPixels` 时按面积比等比缩（两边都取偶）。
 * 24 MP 是这台机器能稳定开会话的上限；45 MP 会 DEVICE_LOST，绝不能传进去。
 */
function fitPixelBudget(pixelMap: image.PixelMap, maxPixels: number): boolean {
  const info = pixelMap.getImageInfoSync();
  const w = info.size.width;
  const h = info.size.height;
  if (w <= 0 || h <= 0) throw new Error('image size invalid');
  const target = fitPixelBudgetSize(w, h, maxPixels);
  if (target === null) return false;
  scaleTo(pixelMap, target.width, target.height);
  return true;
}

/** 读回 RGBA 字节。PixelMap 在这里释放，调用方拿到的只有 ArrayBuffer。 */
function readOut(pixelMap: image.PixelMap, sourcePixels: number, budgetPixels: number,
  downscaled: boolean): PreparedImage {
  const info = pixelMap.getImageInfoSync();
  const bytes = pixelMap.getPixelBytesNumber();
  const rgba = new ArrayBuffer(bytes);
  pixelMap.readPixelsToBufferSync(rgba);
  pixelMap.release();
  return {
    rgba,
    width: info.size.width,
    height: info.size.height,
    sourcePixels,
    budgetPixels,
    downscaled,
    // Image Kit 解出来的就是 RGBA8888：这里的 8 是本函数的事实，不是猜的。
    bits: 8,
    nativeToken: '',
    dynamicRange: 'sdr8'
  };
}

/**
 * 用户照片：保持原始画幅与原始分辨率，只有两种情况才缩：
 * 1) 长边超过 `maxLongEdge`（默认 0 = 不设长边上限）；
 * 2) 像素数超过像素预算（默认 12 MP；`allow24mp` 打开时 24 MP）。
 * 大图直接在解码结果上 `scaleSync`，不先裁；小图绝不放大。
 *
 * `maxPixels` 默认在调用时读 AppStorage，所以 S6 改完开关，下一次导入立即生效。
 */
export function prepareImage(buffer: ArrayBuffer, maxLongEdge: number = 0,
  maxPixels: number = openPixelBudget()): PreparedImage {
  const pixelMap = decode(buffer);
  const source = pixelMap.getImageInfoSync();
  const sourcePixels = source.size.width * source.size.height;
  fitLongEdge(pixelMap, maxLongEdge);
  const downscaled = fitPixelBudget(pixelMap, maxPixels);
  return readOut(pixelMap, sourcePixels, maxPixels, downscaled);
}

/**
 * v0.54.1 / B4：与 `prepareImage` 逐字节相同的产物，只是解码在 Promise 上跑。
 * 新代码（首进编辑页、导入、批量导出、各类预览）用它；同步版留给单测与同步上下文。
 */
export async function prepareImageAsync(buffer: ArrayBuffer, maxLongEdge: number = 0,
  maxPixels: number = openPixelBudget()): Promise<PreparedImage> {
  const pixelMap = await decodeAsync(buffer);
  const source = pixelMap.getImageInfoSync();
  const sourcePixels = source.size.width * source.size.height;
  fitLongEdge(pixelMap, maxLongEdge);
  const downscaled = fitPixelBudget(pixelMap, maxPixels);
  return readOut(pixelMap, sourcePixels, maxPixels, downscaled);
}

/**
 * G4 的「按 75% 导入」：先把目标尺寸交给解码器（Image Kit `desiredSize` / sourceSize），
 * 让它直接解出一张小图，而不是先解全尺寸再 `scaleSync` —— 后者的峰值正是本功能要避开的。
 *
 * - `sourcePixels` 仍是源图尺寸（`getImageInfo` 头部读出），供调用方判断有没有缩；
 * - 解码器不保证 `desiredSize` 精确，实际尺寸大于目标时再补一次等比缩；
 * - 最后仍走 `fitPixelBudget`，确保目标尺寸无论如何不会突破用户档位。
 * 只收 Image Kit 能解的格式；RAW / TIFF 由 native 侧的 `maxPixels`/halfSize 负责。
 */
export async function prepareImageAtSizeAsync(buffer: ArrayBuffer, targetWidth: number,
  targetHeight: number, maxPixels: number = openPixelBudget()): Promise<PreparedImage> {
  if (buffer.byteLength === 0) throw new Error('image buffer detached');
  if (targetWidth <= 0 || targetHeight <= 0) throw new Error('image size invalid');
  const source = image.createImageSource(buffer);
  if (source === undefined) throw new Error('cannot create ImageSource');
  try {
    const info = await source.getImageInfo();
    const sourcePixels = info.size.width * info.size.height;
    const pixelMap = await source.createPixelMap({
      desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
      desiredSize: { width: targetWidth, height: targetHeight }
    });
    if (pixelMap === undefined) throw new Error('decode failed');
    const actual = pixelMap.getImageInfoSync();
    // 只缩不放：目标尺寸就是上限，解码器四舍五入多给一两个像素时补缩。
    if (actual.size.width > targetWidth || actual.size.height > targetHeight) {
      scaleTo(pixelMap, targetWidth, targetHeight);
    }
    const downscaled = fitPixelBudget(pixelMap, maxPixels);
    const out = readOut(pixelMap, sourcePixels, maxPixels, downscaled);
    logImport(`decode at-size source=${info.size.width}x${info.size.height} ` +
      `target=${targetWidth}x${targetHeight} actual=${out.width}x${out.height} ` +
      `budget=${maxPixels} downscaled=${downscaled}`);
    return out;
  } finally {
    source.release().catch(() => {
      // 释放失败不影响已解码的 PixelMap。
    });
  }
}

/* ------------------------------------------------------------------------- *
 * FR-20 / M6：16bit TIFF 输入
 *
 * 为什么不能走 `prepareImage`：Image Kit 对 RAW/16bit TIFF 要么只给内嵌预览、
 * 要么直接解不出来，16bit 的线性数据必须自己解。解码器在
 * `app/entry/src/main/cpp/tiff16_reader.cpp`，归一化到 0..1 的 float 缓冲
 * 留在 native（`linear_input.h`），这里只拿 token + 一张 8bit 预览。
 * ------------------------------------------------------------------------- */

/** 沙箱里的临时预览文件名：同一时刻只可能有一张在导入，固定名即可。 */
const TIFF_PREVIEW_NAME = 'tiff16_preview.rgba';

/**
 * ArkTS 侧自己数的「还没归还的 native 槽」。
 *
 * 为什么要在 ArkTS 再数一遍：native 的 `g_prepared` 是个无界 map（`napi_init.cpp`），
 * 只有 `ReleasePrepared` 会 erase，里面每份是 144–288 MB 的线性缓冲。设备上看不到它，
 * 所以这里镜像一份计数，导入/导出每走一次都记 `prepared +1/-1 live=N`：
 * 导入 3 次之后 `live` 必须回到 0，否则就是漏了 `disposePrepared`（B1 的验收证据）。
 */
let preparedLive: number = 0;

function trackPrepared(token: string): void {
  preparedLive += 1;
  logImport(`prepared +1 live=${preparedLive} tokenLen=${token.length}`);
}

function untrackPrepared(token: string): void {
  if (preparedLive > 0) preparedLive -= 1;
  logImport(`prepared -1 live=${preparedLive} tokenLen=${token.length}`);
}

/** 当前未归还的 native 槽数量（诊断/测试用；正常情况下任何时刻 ≤ 正在导入的批数）。 */
export function preparedLiveCount(): number {
  return preparedLive;
}

/**
 * 归还 native 槽（失败路径专用）：native 侧已经不在时也当成功——上层要的是「不泄漏」。
 */
async function releaseTokenQuietly(token: string): Promise<void> {
  try {
    await releasePreparedNative(token);
  } catch (error) {
    // token 已失效：没有需要归还的东西了
  }
  untrackPrepared(token);
}

/**
 * 把用户选中的 TIFF 拷进沙箱。
 *
 * 媒体库/文件选择器给的是 URI，native 侧 `fopen` 只认沙箱路径；直接传 URI 会在
 * 解码器里变成「打不开文件」，用户看到的却是「文件损坏」。所以先进沙箱。
 */
export function stageTiff(context: common.UIAbilityContext, uri: string, tag: string): string {
  const dest = `${context.cacheDir}/import_${tag}.tif`;
  const file = fs.openSync(uri, fs.OpenMode.READ_ONLY);
  // M5：告诉存储页「缓存里有正在写的中间副本」，清理时整行跳过。
  beginTempWrite();
  try {
    const size = fs.statSync(file.fd).size;
    if (size <= 0) throw new Error('文件为空');
    const buffer = new ArrayBuffer(size);
    fs.readSync(file.fd, buffer);
    const out = fs.openSync(dest, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    try {
      const copied = fs.writeSync(out.fd, buffer);
      // M4：`writeSync` 可能短写。不看返回值就会把半张 TIFF 交给解码器，报错全是「文件损坏」。
      if (copied < size) throw new Error(`拷贝不完整 ${copied}/${size}`);
    } finally {
      fs.closeSync(out.fd);
    }
  } catch (error) {
    // 拷贝失败留下的是半截文件：没人会再用它，删掉。
    discardStaged(context, dest);
    throw (error instanceof Error ? error : new Error(`${error}`));
  } finally {
    fs.closeSync(file);
    endTempWrite();
  }
  return dest;
}

/**
 * 读源图 JPEG 头部的 EXIF（只读前 256 KB，不解码整张图）。
 * 非 JPEG / 没有 APP1 / 损坏都返回空对象——导入流程不因 EXIF 失败而失败。
 */
export function readSourceExif(uri: string): SourceExif {
  if (uri.length === 0) return {};
  let fd = -1;
  try {
    const file = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    fd = file.fd;
    const size = Math.min(fs.statSync(fd).size, 256 * 1024);
    if (size < 4) return {};
    const buffer = new ArrayBuffer(size);
    const got = fs.readSync(fd, buffer);
    if (got < 4) return {};
    return readSourceExifBytes(new Uint8Array(buffer, 0, got));
  } catch (error) {
    return {};
  } finally {
    if (fd >= 0) {
      try {
        fs.closeSync(fd);
      } catch (error) {
        // 已经关闭
      }
    }
  }
}

/**
 * 是不是我们自己拷进 `cacheDir` 的导入中间副本（`import_*.tif` / `incoming_*`）。
 *
 * B1/M8：这些副本只在**一次**导入里用一次——项目落盘后（或导入失败）必须删掉，
 * 否则每导入一张 RAW 就在缓存里多留一份和原图等大的拷贝（25–90 MB）。
 * 用户自己的文件（相册 uri / 文件管理器给的路径）不在 cacheDir 里，这里一律返回 false，
 * 绝不会去删用户的照片。
 */
export function isStagedCopy(context: common.UIAbilityContext, path: string): boolean {
  const prefix = `${context.cacheDir}/`;
  if (path.length === 0 || path.indexOf(prefix) !== 0) return false;
  const name = path.substring(prefix.length);
  return name.startsWith('import_') || name.startsWith('incoming_');
}

/** 删掉一份 staged 副本；不在 cacheDir 里（用户原文件）时什么都不做。 */
export function discardStaged(context: common.UIAbilityContext, path: string): void {
  if (!isStagedCopy(context, path)) return;
  try {
    fs.unlinkSync(path);
  } catch (error) {
    // 已经删过 / 从未真正落盘：都不是错误
  }
}

/**
 * 把「分享 / 打开方式」进来的外部文件 uri 拷进 `cacheDir`，返回沙箱路径；失败返回 ''。
 *
 * 为什么必要（v0.27.0）：外部入口给的是别的应用的文件 uri，读它靠的是一次性临时授权，
 * 而导入要 readPhoto → 解码 → 写项目目录几步，中途授权一失效就表现为「无法打开这张图片」。
 * 拷进自家 cacheDir 后：①不再依赖那份临时授权；②不需要申请 READ_IMAGEVIDEO（保住零权限承诺）；
 * ③`fs.openSync` 自 API 12 本就直吃 file uri，所以拷一次就够，不用走 base64/ArrayBuffer 中转。
 * 后缀必须保留：`S1Home.isTiffUri` 与 Image Kit 都靠它判格式。
 */
export function stageIncoming(context: common.UIAbilityContext, uri: string): string {
  const dest = `${context.cacheDir}/incoming_${Date.now()}${extOf(uri)}`;
  beginTempWrite();
  try {
    const src = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    try {
      const size = fs.statSync(src.fd).size;
      if (size <= 0) return '';
      const buffer = new ArrayBuffer(size);
      fs.readSync(src.fd, buffer);
      const out = fs.openSync(dest, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      try {
        const copied = fs.writeSync(out.fd, buffer);
        if (copied < size) throw new Error(`拷贝不完整 ${copied}/${size}`);
      } finally {
        fs.closeSync(out.fd);
      }
    } finally {
      fs.closeSync(src);
    }
    return dest;
  } catch (err) {
    // 拷不动就返回空串，调用方退回原 uri：多一层失败不应该让分享整体不可用。
    // 半截副本要删掉（否则每次失败的分享都留一份等大的垃圾）。
    discardStaged(context, dest);
    console.warn(`[LATENT-WANT] stage failed: ${(err as Error).message ?? 'unknown'}`);
    return '';
  } finally {
    endTempWrite();
  }
}

/** 取 uri 的后缀（含点），只接受像扩展名的（≤6 个字符），否则给 `.img`。 */
function extOf(uri: string): string {
  const cut = uri.indexOf('?');
  const path = cut >= 0 ? uri.substring(0, cut) : uri;
  const dot = path.lastIndexOf('.');
  if (dot < 0 || path.length - dot > 6) return '.img';
  const ext = path.substring(dot).toLowerCase();
  return /^\.[a-z0-9]+$/.test(ext) ? ext : '.img';
}

/** 文件头探测：能不能进、为什么不能进（reason 原文直接给用户看）。 */
export async function probeTiff(path: string): Promise<ProbeReport> {
  return probeImageFile(path);
}

/**
 * 16bit TIFF → `PreparedImage`。
 *
 * 返回的对象里 `rgba` 是 **8bit 预览**（给画布/缩略图看），引擎真正吃的是
 * native 里那份 float 缓冲，靠 `nativeToken` 复用。`bits` 取 native 报的
 * `bufferBits`——对 16bit 源是跑完 65536 个码值往返验证后的 16，不是写死的。
 */
async function prepareTiffOnly(context: common.UIAbilityContext, tiffPath: string,
  logPath: string, gamut: string, maxPixels: number): Promise<PreparedImage> {
  const probe = await probeImageFile(tiffPath);
  if (!probe.ok) throw new Error(probe.reason ?? 'TIFF 读取失败');
  const previewPath = `${context.cacheDir}/${TIFF_PREVIEW_NAME}`;
  // 单行 ASCII JSON：native 的参数校验会拒掉多行/非 ASCII，避免路径里塞进换行搞坏日志。
  const opts = `{"inputGamut":"${gamut}","maxPixels":${maxPixels},"previewPath":"${previewPath}"}`;
  const report: TiffPrepareReport = await prepareTiffNative(tiffPath, opts, logPath);
  if (!report.ok) throw new Error(report.reason ?? report.error ?? 'TIFF 解码失败');
  const width = report.width ?? 0;
  const height = report.height ?? 0;
  const token = report.token ?? '';
  if (width <= 0 || height <= 0 || token.length === 0) throw new Error('TIFF 解码返回不完整');
  // B2：native 槽从这一行起已经建好，后面任何一步失败都必须先归还再抛——
  // 原来只关文件不释放 token，一次失败导入就漏一份 144–288 MB 的线性缓冲，
  // 而 `prepareTiff` 的 RAW 回退还会再建一份，一次失败叠两份。
  // M5：预览缓冲正在这个窗口里被写：期间存储页不得清 `cacheDir`。
  beginTempWrite();
  try {
    const rgba = new ArrayBuffer(width * height * 4);
    const file = fs.openSync(previewPath, fs.OpenMode.READ_ONLY);
    try {
      const got = fs.readSync(file.fd, rgba);
      if (got < rgba.byteLength) throw new Error(`预览缓冲不完整 ${got}/${rgba.byteLength}`);
    } finally {
      fs.closeSync(file);
    }
    // M6：尺寸闸门下沉到这里，相册多选 / 分享 / 单文件三条路共用一处（原来只有单张 RAW 那条判）。
    if (probeVerdict(width, height).kind === 'bogus') {
      throw new Error(`TIFF 只解出 ${width}×${height}，不是有效画面`);
    }
    trackPrepared(token);
    return {
      rgba,
      width,
      height,
      sourcePixels: (probe.width ?? width) * (probe.height ?? height),
      budgetPixels: maxPixels,
      downscaled: (report.scaled ?? 1) > 1,
      bits: report.bufferBits ?? 0,
      nativeToken: token,
      dynamicRange: report.dynamicRange ?? 'linear'
    };
  } catch (error) {
    await releaseTokenQuietly(token);
    // 原样抛出：上层靠 message 分类（TIFF 前缀 / RAW 四类文案）。
    throw (error instanceof Error ? error : new Error(`${error}`));
  } finally {
    endTempWrite();
  }
}

/** 沙箱里的 RAW 预览文件名：与 TIFF 那条分开，同一张图不会被两条路互相覆盖。 */
const RAW_PREVIEW_NAME = 'raw_preview.rgba';

/**
 * 16bit TIFF → `PreparedImage`，并带一条 **RAW 回退**。
 *
 * 为什么需要回退：项目目录里的源文件统一叫 `source.tif`（`projectStore` 的命名，见
 * `services/projectStore.ets:151`），RAW 项目的这份文件里其实是 DNG/CR2 字节；
 * `pages/S2Editor.ets:660` 重开项目时无条件调 `prepareTiff(source.tif)`。后缀不可信，
 * 所以 TIFF 这条解不动时按**内容**再问一次 LibRaw：能 open 就交给 `prepareRaw`，
 * 问不通仍然抛 TIFF 自己的原因（原有错误语义不变）。
 *
 * 代价：只有 TIFF 失败路径才会多一次 LibRaw open（宿主实测毫秒级），
 * 正常 16bit TIFF 完全不受影响。
 */
export async function prepareTiff(context: common.UIAbilityContext, tiffPath: string,
  logPath: string, gamut: string = 'srgb',
  maxPixels: number = openPixelBudget()): Promise<PreparedImage> {
  try {
    return await prepareTiffOnly(context, tiffPath, logPath, gamut, maxPixels);
  } catch (err) {
    const reason = err instanceof Error ? err.message : 'TIFF 读取失败';
    let rawUsable = false;
    try {
      const raw = await probeRawFile(tiffPath);
      rawUsable = raw.ok === true;
    } catch (probeErr) {
      rawUsable = false;
    }
    if (!rawUsable) throw new Error(reason);
    logImport(`tiff fallback -> raw path=${tiffPath} reason=${reason}`);
    return prepareRaw(context, tiffPath, logPath, maxPixels);
  }
}

/** 四类结局的最终文案：导入页 toast 直接显示这一句，`[IMPORT]` 日志里再带 kind。 */
export const RAW_NOT_RAW =
  '这不是相机原始文件（RAW）· 换一份 DNG / CR2 / CR3 / NEF / ARW / ORF / RAF / RW2 再试';
export const RAW_LOSSY_DNG =
  '这张 DNG 用了有损压缩（iPhone ProRAW / compression 34892）· LibRaw 解不了，' +
  '请用相机原始 DNG 或导出 TIFF 再导入';
export const RAW_XTRANS_NOTE =
  'X-Trans 传感器按 Bayer 近似解码 · 颗粒与锐度会与相机直出差一点';
export const RAW_DECODE_FAILED =
  '这个 RAW 解不开 · 文件可能不完整，请从相机或存储卡重新拷一份';

/**
 * 「超预算已按半尺寸解码」的那句提示。阈值由 native 的 `half_size_for()` 决定：
 * v0.34.4 / FR-103 起 `raw_pixels > max_pixels` 就降，所以 24 MP 预算的触发线是 24 MP。
 *
 * 必须给**实际尺寸**（原图 WxH → 解码 WxH）和**原因**（内存预算），否则用户只看到
 * 「长边只有一半」会以为是画质故障。
 */
export function rawHalfSizeNote(rawWidth: number, rawHeight: number, decodedWidth: number,
  decodedHeight: number, maxPixels: number): string {
  const mp = Math.max(1, Math.round(maxPixels / 1_000_000));
  const srcW = rawWidth > 0 ? rawWidth : decodedWidth * 2;
  const srcH = rawHeight > 0 ? rawHeight : decodedHeight * 2;
  return `原图 ${srcW}×${srcH} 超过 ${mp} MP 内存预算 · 已按半尺寸解码为 ` +
    `${decodedWidth}×${decodedHeight}`;
}

/** RAW 头部探测：机型 / 位深 / CFA / 是否是有损 DNG（iPhone ProRAW 那种解不了）。 */
export async function probeRaw(path: string): Promise<RawProbeReport> {
  return probeRawFile(path);
}

/**
 * v0.48.3 / FR-143：X-Trans 的 probe 阶段判定。
 * v0.49.0 审查 M6：不再「富士就拦」，改为按 Model 精确匹配白名单（model/xtrans）。
 * 未知机型返回 false —— 宁可少一句提示，也不误伤 Bayer 富士。
 */
export function isXTransProbe(make: string | undefined, model: string | undefined): boolean {
  return isXTransModel(make, model);
}

/**
 * 解码一张 RAW（DNG/CR2/CR3/NEF/ARW/RAF/ORF/RW2…）成引擎要的 RGBA8888 预览。
 *
 * 与 `prepareTiff` 的差别只在「谁解」：RAW 走 LibRaw（去马赛克 + 相机白平衡 + 恒等 gamma），
 * 出来的是 0..1 线性 sRGB float，与 TIFF 那条路汇到同一个 `PreparedSlot`，所以
 * `nativeToken` / `inspectTiffBuffer` / `disposePrepared` 全部照用。
 *
 * 失败时不静默吞：先用 `rawGuard.probeVerdict()` 把「尺寸明明不对」这类文件挑出来给一句人话，
 * 其余按 `classifyRawFailure()` 归到四类结局之一（每类一句固定文案 + 一行 `[IMPORT]`）。
 */
export async function prepareRaw(context: common.UIAbilityContext, rawPath: string,
  logPath: string, maxPixels: number = openPixelBudget(),
  wb: RawWb = { temp: 0, tint: 0 }): Promise<PreparedImage> {
  const probe = await probeRawFile(rawPath) as RawProbePreflight;
  // 有损 DNG（iPhone ProRAW / Adobe lossy）在 probe 阶段就能判定：Compression(259)=34892
  // 是文件头一手证据。即使 native 的 open_file 失败，这个字段也会带回来；
  // 别等 unpack 失败后再去猜英文。
  if (probe.lossyDng === true || probe.compression === 34892) {
    logImport(`raw: lossy-dng path=${rawPath} reason=compression=34892 ` +
      `dngVersion=${probe.dngVersion ?? '0.0.0.0'}`);
    throw new Error(RAW_LOSSY_DNG);
  }
  if (!probe.ok) throw new Error(await rawFailureMessage(rawPath, probe.reason ?? 'RAW 读取失败'));
  // v0.48.3 / FR-143：X-Trans 也提前到 probe 阶段判定。优先用 native 的
  // filters==9 / CFARepeatPatternDim 6x6（一手判据），机型白名单只作旧版本兜底，
  // 这样未知的 X-Trans 机身也不会被静默当成 Bayer。
  const xtrans = probe.xtrans === true || isXTransProbe(probe.make, probe.model);
  if (xtrans) {
    logImport(`raw: xtrans make=${probe.make ?? ''} model=${probe.model ?? ''} ` +
      `cfa=${probe.cfaPattern ?? '?'} filters=${probe.xtrans === true ? 9 : '?'} ` +
      `reason=bayer-approx note=${RAW_XTRANS_NOTE}`);
  }
  const previewPath = `${context.cacheDir}/${RAW_PREVIEW_NAME}`;
  // inputGamut 固定 linear：LibRaw 出来的就是线性 sRGB，传别的只会误导。
  // halfSize（v0.34.4 / FR-103）：`auto` = 由 native 按 maxPixels 预算自判（超预算就先半解，
  // 而不是先全解 270MB+545MB 再丢）；`off` 是显式关掉（maxPixels=0 时预算无限）。
  // 这个键取代了 v0.33.0 那个从来没人传、只靠子串匹配的 `"allowHalfSize":false`。
  const halfSize = maxPixels > 0 ? 'auto' : 'off';
  const wbValue = normalizeRawWb(wb);
  // 缺省（temp=0 且 tint=0）**不要**把键写进 opts：native 保持 use_camera_wb=1，旧结果逐字节不变。
  // 只调色调（temp=0, tint≠0）也要下发：native 会在 cam_mul 上只乘绿色增益。
  const wbJson = (wbValue.temp > 0 || wbValue.tint !== 0)
    ? `,"wbTemp":${wbValue.temp},"wbTint":${wbValue.tint}` : '';
  const opts = `{"inputGamut":"linear","maxPixels":${maxPixels},"halfSize":"${halfSize}",` +
    `"previewPath":"${previewPath}"${wbJson}}`;
  const wbLabel = wbValue.temp > 0 ? `${wbValue.temp}K/${wbValue.tint}`
    : (wbValue.tint !== 0 ? `camera/${wbValue.tint}` : 'camera');
  logImport(`raw: decode wb=${wbLabel} path=${rawPath}`);
  const report = await prepareRawNative(rawPath, opts, logPath);
  if (!report.ok) {
    throw new Error(await rawFailureMessage(rawPath, report.reason ?? report.error ?? 'RAW 解码失败'));
  }
  const width = report.width ?? 0;
  const height = report.height ?? 0;
  const token = report.token ?? '';
  if (width <= 0 || height <= 0 || token.length === 0) throw new Error('RAW 解码返回不完整');
  // v0.46.1 / FR-143：X-Trans 提示带上解码成功后的说明（判定已在 probe 阶段完成）。
  if (xtrans) logImport(`raw: xtrans decoded make=${probe.make ?? ''} ` +
    `decoder=${probe.decoder ?? ''} reason=bayer-approx`);
  // B2：同 prepareTiffOnly —— token 建好之后的失败路径必须归还，否则一次失败漏一份线性缓冲。
  beginTempWrite();
  try {
    const rgba = new ArrayBuffer(width * height * 4);
    const file = fs.openSync(previewPath, fs.OpenMode.READ_ONLY);
    try {
      const got = fs.readSync(file.fd, rgba);
      if (got < rgba.byteLength) throw new Error(`预览缓冲不完整 ${got}/${rgba.byteLength}`);
    } finally {
      fs.closeSync(file);
    }
    // M6：系统 Image Kit / LibRaw 都可能「不报错但返回 8×8」，尺寸荒谬就别往回交。
    const verdict = probeVerdict(width, height);
    if (verdict.kind === 'bogus') throw new Error(verdict.message);
    trackPrepared(token);
    const half = (report.halfSize ?? 0) === 1;
    logImport(`RAW ${probe.make ?? ''} ${probe.model ?? ''} ` +
      `${probe.rawWidth ?? 0}x${probe.rawHeight ?? 0} ${probe.bitDepth ?? 0}bit ` +
      `${probe.cfaPattern ?? '?'} -> ${width}x${height} half=${report.halfSize ?? 0}`);
    const notes: string[] = [];
    if (half) {
      const srcW = probe.rawWidth ?? probe.width ?? width;
      const srcH = probe.rawHeight ?? probe.height ?? height;
      logImport(`raw: half-size raw=${srcW}x${srcH} ` +
        `budget=${maxPixels} out=${width}x${height} reason=pixel-budget`);
      notes.push(rawHalfSizeNote(srcW, srcH, width, height, maxPixels));
    }
    if (xtrans) notes.push(RAW_XTRANS_NOTE);
    const note = notes.join('；');
    return {
      rgba,
      width,
      height,
      sourcePixels: (probe.width ?? width) * (probe.height ?? height),
      budgetPixels: maxPixels,
      downscaled: (report.scaled ?? 1) > 1 || half,
      bits: report.bufferBits ?? 0,
      nativeToken: token,
      dynamicRange: report.dynamicRange ?? 'linear',
      scaledNote: note,
      warning: note,
      // G9：只有 LibRaw 解出来的缓冲才带这两个字段（编辑器据此显示白平衡控件）。
      rawSource: true,
      rawWb: wbValue
    };
  } catch (error) {
    await releaseTokenQuietly(token);
    throw (error instanceof Error ? error : new Error(`${error}`));
  } finally {
    endTempWrite();
  }
}

/**
 * 四类结局的分类器（只做字符串判定，不碰 IO）。判据全部是 LibRaw/native 侧的原文关键字：
 * - `Unsupported file format or not RAW file (-2)` → 不是 RAW；
 * - `compression 34892 (lossy DNG / JPEG)` → 有损 DNG（NODEPS 无 JPEG 解码器）；
 * - 其余（`-100009` I/O、`internal errors`、抛异常）→ 解码失败。
 */
export type RawFailureKind = 'not-raw' | 'lossy-dng' | 'decode' | 'bogus';

export function classifyRawFailure(reason: string): RawFailureKind {
  const text = reason.toLowerCase();
  if (text.indexOf('34892') >= 0 || text.indexOf('lossy dng') >= 0) return 'lossy-dng';
  if (text.indexOf('not raw file') >= 0 || text.indexOf('unsupported file format') >= 0) {
    return 'not-raw';
  }
  return 'decode';
}

/**
 * RAW 解码失败时的兜底文案。
 *
 * `rawGuard` 的最小边过滤（短边 <200 / 长短边比例越界）**只在失败路径上用**：正常解码出来的
 * 尺寸是 LibRaw 从文件结构里读的，比猜的准，没理由再拿阈值挡一次；但一个 100×80 的东西
 * 声称自己是 RAW，用户需要的是「这个文件不是有效画面」而不是 LibRaw 的英文错误。
 * 除了这一种，其余一律落到四类固定文案；native 的原文只进 `[IMPORT]` 日志（带 kind）。
 */
async function rawFailureMessage(rawPath: string, reason: string): Promise<string> {
  let kind: RawFailureKind = classifyRawFailure(reason);
  let text = kind === 'lossy-dng' ? RAW_LOSSY_DNG
    : kind === 'not-raw' ? RAW_NOT_RAW : RAW_DECODE_FAILED;
  if (kind === 'decode') {
    try {
      const again = await probeRawFile(rawPath);
      if (again.ok) {
        const verdict = probeVerdict(again.width ?? 0, again.height ?? 0);
        if (verdict.kind === 'bogus') {
          kind = 'bogus';
          text = verdict.message;
        }
      }
    } catch (err) {
      // 再探一次都失败：保留上面的分类，别让兜底把真正的原因盖住。
    }
  }
  logImport(`raw: fail kind=${kind} path=${rawPath} reason=${reason}`);
  return text;
}

/** 导入链路的分流口：按后缀决定走 RAW 还是 TIFF 那条路（都落到同一个 PreparedImage）。 */
export async function prepareImported(context: common.UIAbilityContext, filePath: string,
  logPath: string, gamut: string = 'srgb',
  maxPixels: number = openPixelBudget()): Promise<PreparedImage> {
  if (isLibRawName(filePath)) return prepareRaw(context, filePath, logPath, maxPixels);
  return prepareTiff(context, filePath, logPath, gamut, maxPixels);
}

export async function disposePrepared(prepared: PreparedImage): Promise<void> {
  if (prepared.nativeToken.length === 0) return;
  const token = prepared.nativeToken;
  await releasePreparedNative(token);
  prepared.nativeToken = '';
  untrackPrepared(token);
}

/** 读回 native 缓冲的码值（验收证据用）：`codes` 与 `floats` 必须互相符合。 */
export async function inspectTiffBuffer(prepared: PreparedImage): Promise<string> {
  if (prepared.nativeToken.length === 0) return '';
  const report = await inspectPreparedNative(prepared.nativeToken);
  if (!report.ok) return '';
  const codes = (report.codes ?? []).join(',');
  const floats = (report.floats ?? []).join(',');
  return `bufferBits=${report.bufferBits ?? 0} levels=${report.levels ?? 0} ` +
    `codes=[${codes}] floats=[${floats}]`;
}

/** 内置样张的 rawfile 路径（CC0，见 `rawfile/sample/LICENSE.txt` 与《86-内置样张与版权》）。 */
export const SAMPLE_RAWFILE = 'sample/default_scene.jpg';

/**
 * 内置样张：`prepareImage` 的薄封装。
 *
 * 不做 3:2 裁切——样张是 1600×1067（比例 1.4995）的瑞士 Bettmerhorn 冰川日出，
 * 强制 3:2 会切掉天空渐变与前景岩石。导入的用户照片同样保持原画幅，两者行为一致。
 */
export function prepareSample(context: common.UIAbilityContext): PreparedImage {
  const raw = context.resourceManager.getRawFileContentSync(SAMPLE_RAWFILE);
  const sourceBuffer = raw.buffer.slice(raw.byteOffset, raw.byteOffset + raw.byteLength) as ArrayBuffer;
  return prepareImage(sourceBuffer);
}

/* ------------------------------------------------------------------------- *
 * 边框：按片门比例裁切
 * ------------------------------------------------------------------------- */

/** 从磁盘读一张图并解码成 RGBA8888 的 PixelMap（可编辑，能原地裁）。 */
export function readSource(path: string): image.PixelMap {
  const file = fs.openSync(path, fs.OpenMode.READ_ONLY);
  try {
    const size = fs.statSync(file.fd).size;
    if (size <= 0) throw new Error('图片为空');
    const buffer = new ArrayBuffer(size);
    fs.readSync(file.fd, buffer);
    return decode(buffer);
  } finally {
    fs.closeSync(file);
  }
}

/** `PreparedImage` → 可编辑 PixelMap（裁切要原地改，`editable` 必须 true）。 */
export function preparedToPixelMap(prepared: PreparedImage): image.PixelMap {
  return image.createPixelMapSync(prepared.rgba, {
    size: { width: prepared.width, height: prepared.height },
    srcPixelFormat: image.PixelMapFormat.RGBA_8888,
    pixelFormat: image.PixelMapFormat.RGBA_8888,
    editable: true
  });
}

/** `PreparedImage` 的逆操作：读回字节并释放 PixelMap。 */
export function preparedFromPixelMap(pixelMap: image.PixelMap, sourcePixels: number,
  budgetPixels: number, downscaled: boolean): PreparedImage {
  return readOut(pixelMap, sourcePixels, budgetPixels, downscaled);
}

/**
 * 预览缩略图的源：把已解码的照片等比缩到长边 `maxLongEdge`（只缩不放）。
 *
 * 胶片行的预览要的是 300 px 级的图，用它避免把整张 24 MP 的 PixelMap 交给第二会话。
 * 缩放是同步的（`PixelMap.scaleSync`），调用方要放在主图出片之后再做。
 */
export function scalePrepared(prepared: PreparedImage, maxLongEdge: number): PreparedImage {
  const pm = preparedToPixelMap(prepared);
  fitLongEdge(pm, maxLongEdge);
  return readOut(pm, prepared.width * prepared.height, prepared.budgetPixels, true);
}

/**
 * 边框用的像素预算：`w*h > maxPixels` 时按面积比等比缩（两边都取偶），且只缩不放。
 * 返回的 `scaled` 决定要不要给用户打一行「已按 12 MP 处理」。
 */
export function fitPixelBudgetForBorder(src: image.PixelMap,
  maxPixels: number = BORDER_PIXELS): BorderFit {
  const scaled = fitPixelBudget(src, maxPixels);
  return { pm: src, scaled };
}

/**
 * 按 `ratio = 宽/高` 居中裁切，**原地改 src 并返回它**（调用方要保证 src 是独立副本，
 * 不能是别处还在用的那张）。尺寸两边都取偶；已经匹配时原样返回，不做无意义裁切。
 */
export async function cropToRatio(src: image.PixelMap, ratio: number): Promise<image.PixelMap> {
  const info = src.getImageInfoSync();
  const rect = cropRectFor(info.size.width, info.size.height, ratio);
  if (rect === null) return src;
  // PixelMap.crop 是原地裁切（返回 Promise<void>），裁完的尺寸就是 rect.size。
  await src.crop(rect);
  return src;
}

/* ------------------------------------------------------------------------- *
 * v0.32.0：导入来源选择（图库 / 文件）
 *
 * 用户原话（m13883）：「导入的时候，让用户可以选择是从图库导入还是从文件导入」。
 *
 * 为什么收在 service 而不是页面里：两条 picker 的差异全在参数和报错形态上——
 * 图库按 MIME 过滤、取消时给空数组；文件按后缀过滤、取消/权限失败可能抛不同 code。
 * 页面只该拿到「一串 uri + 一个失败原因」，不该为两套 API 各写一份 try/catch；
 * 「上次用了哪个」也要落盘，键名同样不该散落在页面里。
 * ------------------------------------------------------------------------- */

/** 导入来源：`gallery` = 系统图库（现状），`files` = 系统文件选择器（v0.32.0 新增）。 */
export type ImportSource = 'gallery' | 'files';

/** preferences 库名与键名：只用来给选择面板打「上次」，不改变「每次都问」的行为。 */
const IMPORT_STORE = IMPORT_PREFS_STORE;
const IMPORT_SOURCE_KEY = 'import_source';

/**
 * 文件选择器的后缀过滤。格式是 `描述|.后缀,.后缀`（@ohos.file.picker.d.ts 的
 * `fileSuffixFilters` 约定），描述会显示在文件管理器的筛选条上。
 * 与图库那条 `image/*` 等价的一套：Image Kit 能解的 + RAW 家族。
 * RAW 后缀必须与 `IMAGE_EXTS` / `rawGuard.LIBRAW_EXTENSIONS` 同集：这里漏一个，
 * 文件选择器里就看不到那份照片（选不到，后面的分流再对也没用）。
 */
const FILE_IMAGE_FILTER = '图片|.jpg,.jpeg,.png,.heic,.heif,.webp,' +
  '.dng,.cr2,.cr3,.nef,.arw,.srf,.sr2,.orf,.raf,.rw2,.pef,.srw,.tif,.tiff';

/** 上面那串的集合形式：有的系统/文件管理器不认后缀过滤，选进来的还得再判一次。 */
/**
 * 允许进入导入链路的后缀。
 *
 * RAW 家族要和 `rawGuard.LIBRAW_EXTENSIONS` 保持同集：漏一个后缀，多选导入那一步就会
 * 在 `isSupportedImageUri()` 处被当成「不是图片」丢掉（这里曾经只有 `.dng`，CR2/NEF/ARW 全被拦）。
 * `.heic/.heif` 仍是 Image Kit 那条路；`.tif/.tiff` 之后由 `prepareTiff` 再按内容分流。
 */
const IMAGE_EXTS: string[] = [
  '.jpg', '.jpeg', '.png', '.heic', '.heif', '.webp',
  '.dng', '.cr2', '.cr3', '.nef', '.arw', '.srf', '.sr2',
  '.orf', '.raf', '.rw2', '.pef', '.srw',
  '.tif', '.tiff'
];

const IMPORT_LOG_DOMAIN = 0xA102;
const IMPORT_LOG_TAG = 'LatentImport';

/** 一行 `[IMPORT]` 日志：真机上 `hdc hilog | grep IMPORT` 就能把整条导入链路串起来。 */
export function logImport(line: string): void {
  hilog.info(IMPORT_LOG_DOMAIN, IMPORT_LOG_TAG, '[IMPORT] %{public}s', line);
}

/**
 * 一次挑选的结果。
 * `reason` 是 '' 表示选到了；其它值给页面分派文案：
 * `cancel` = 用户取消、`denied` = 权限被拒、`failed` = 其它失败（打不开选择器）。
 */
export interface ImportPick {
  uris: string[];
  reason: string;
}

/** 图库：系统相册多选（行为与 v0.31 完全一致，只是把 try/catch 收进 service）。 */
async function pickFromGallery(maxSelect: number): Promise<string[]> {
  const options = new picker.PhotoSelectOptions();
  options.MIMEType = picker.PhotoViewMIMETypes.IMAGE_TYPE;
  // 多选：一次最多 9 张，导入后全部进项目库；只有单张时才直接进编辑器。
  options.maxSelectNumber = maxSelect;
  const viewPicker = new picker.PhotoViewPicker();
  const result = await viewPicker.select(options);
  return result.photoUris;
}

/** 文件：系统文件选择器，按图片后缀过滤。`context` 必须传（picker 要挂到 UIAbility 上）。 */
async function pickFromFiles(context: common.UIAbilityContext, maxSelect: number): Promise<string[]> {
  const options = new picker.DocumentSelectOptions();
  options.maxSelectNumber = maxSelect;
  options.fileSuffixFilters = [FILE_IMAGE_FILTER];
  const documentPicker = new picker.DocumentViewPicker(context);
  return await documentPicker.select(options);
}

/**
 * 把 picker 抛出来的错误收敛成三种原因。
 * 各版本对「用户取消」的表示不统一（空数组 / 抛 13900042 / 文案里带 cancel），
 * 所以先看 code，再退回消息关键字；空数组那种由调用方当 `cancel` 处理。
 */
function classifyPickError(err: BusinessError, source: ImportSource): string {
  const code = err.code ?? 0;
  const msg = `${err.message ?? ''}`.toLowerCase();
  logImport(`pick error source=${source} code=${code} msg=${msg}`);
  // 13900012 = 权限被拒（Write/Read 授权）；文案兜底防止老版本换成别的 code。
  if (code === 13900012 || msg.indexOf('permission') >= 0 || msg.indexOf('denied') >= 0) return 'denied';
  if (msg.indexOf('cancel') >= 0) return 'cancel';
  return 'failed';
}

/**
 * 拉起选择器并拿一路 uri。两条来源共用这一个入口，页面只判 `reason`。
 *
 * `maxSelect` 沿用调用方的单张/多张逻辑（首页是 9）。
 */
export async function pickImportUris(context: common.UIAbilityContext, source: ImportSource,
  maxSelect: number): Promise<ImportPick> {
  try {
    const uris = source === 'files'
      ? await pickFromFiles(context, maxSelect)
      : await pickFromGallery(maxSelect);
    if (uris.length === 0) {
      // 系统选择器「取消」的正常表现：不报错、给空数组。
      logImport(`cancel source=${source}`);
      return { uris: [], reason: 'cancel' };
    }
    logImport(`picked source=${source} count=${uris.length}`);
    return { uris: uris, reason: '' };
  } catch (error) {
    return { uris: [], reason: classifyPickError(error as BusinessError, source) };
  }
}

/**
 * 这个 uri 像不像图片。
 *
 * 文件选择器的后缀过滤不是所有系统都生效（有的机型把「所有文件」也列出来），
 * 选进来一个 zip 会在解码器里抛一句英文，用户看到的是「这张照片读不出来」。
 * **没有后缀的一律放行**：宁可让 Image Kit 判，也不要误杀一个合法但未命名的图。
 */
export function isSupportedImageUri(uri: string): boolean {
  const cut = uri.indexOf('?');
  const path = (cut >= 0 ? uri.substring(0, cut) : uri).toLowerCase();
  const slash = path.lastIndexOf('/');
  const name = slash >= 0 ? path.substring(slash + 1) : path;
  const dot = name.lastIndexOf('.');
  if (dot <= 0) return true;
  return IMAGE_EXTS.indexOf(name.substring(dot)) >= 0;
}

function importStore(context: common.UIAbilityContext): preferences.Preferences {
  return preferences.getPreferencesSync(context, { name: IMPORT_STORE });
}

/**
 * 上次用的导入来源，默认图库。
 *
 * 只用于「选择面板把上次那条高亮」——面板仍然每次都弹（用户没要求记忆直接跳转）。
 */
export function loadImportSource(context: common.UIAbilityContext): ImportSource {
  try {
    const raw = importStore(context).getSync(IMPORT_SOURCE_KEY, 'gallery') as string;
    return raw === 'files' ? 'files' : 'gallery';
  } catch (error) {
    return 'gallery';
  }
}

export function saveImportSource(context: common.UIAbilityContext, source: ImportSource): void {
  try {
    const prefs = importStore(context);
    prefs.putSync(IMPORT_SOURCE_KEY, source === 'files' ? 'files' : 'gallery');
    prefs.flush();
  } catch (error) {
    // 存不下只影响下次的高亮，不影响本次导入。
  }
}
