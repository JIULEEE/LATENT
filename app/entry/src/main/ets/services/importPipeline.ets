/**
 * 做什么：首页图片导入管线服务 —— 临时文件暂存、像素预算与降采样门禁计算、
 *         单张/多张与 RAW/TIFF 解码落盘建项目、外部「分享/打开方式」导入、临时文件清理。
 * 依赖谁：services/imageService、services/exifReader、services/storageService、
 *         services/projectStore、model/imageBudget、model/rawGuard、model/editorDefaults。
 * 被谁用：pages/S1Home.ets（纯业务抽离，不依赖 ArkUI 组件树与主题 token）。
 */
import { common } from '@kit.AbilityKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import {
  currentImportLimit,
  deviceRamMb,
  discardStaged,
  disposePrepared,
  ImportSource,
  isStagedCopy,
  isSupportedImageUri,
  logImport,
  PreparedImage,
  prepareImageAsync,
  prepareImageAtSizeAsync,
  prepareImported,
  prepareTiff,
  probeDimensions,
  readSourceExif,
  stageIncoming,
  stageTiff
} from './imageService';
import type { SourceDimensions } from './imageService';
import { sourceExifHasData } from './exifReader';
import type { SourceExif } from './exifReader';
import { extensionOf, isLibRawName, probeVerdict } from '../model/rawGuard';
import {
  clampToEngineSize,
  ENGINE_MAX_HEIGHT,
  ENGINE_MAX_PIXELS,
  ENGINE_MAX_WIDTH,
  importEmptyKind,
  importLimitLabel,
  importLimitPixels,
  multiImportBudget,
  overRamBudget,
  planImport,
  ramCapNote,
  ramThresholdMiB,
  retry75Size
} from '../model/imageBudget';
import { beginTempWrite, endTempWrite } from './storageService';
import { isProjectLimitError, ProjectStore, Recipe } from './projectStore';
import { FilmStock } from '../model/materials';
import { MaterialDefaults, materialDefaultsFor } from '../model/editorDefaults';

/** 一次最多导入几张：再多就没人愿意等，而且 9 张 24MP 解码会很吃内存。 */
export const MAX_IMPORT = 9;

/**
 * 落盘前的尺寸底线（M6）。
 *
 * 为什么不是直接用 `probeVerdict` 的 `MIN_SIDE = 200`：那是给 RAW 预览判定的，
 * 拿来做「所有导入」的通用闸门会把用户 150×150 的小 JPEG 也判死（v0.34.1 之前能导）。
 * 这里只挡「根本不成图」：Image Kit 对坏文件/半截文件会「不报错」地给出 1×1 / 8×8，
 * 而 RAW/TIFF 的 8×8 假图已经在 `imageService` 里按 RAW 口径拦掉了。
 */
export const MIN_IMPORT_SIDE = 16;

/** RAW / 16bit TIFF 文件选择器后缀过滤列表（覆盖 rawGuard.LIBRAW_EXTENSIONS + TIFF/JPG）。 */
const RAW_DOCUMENT_SUFFIX_FILTERS: string[] = [
  '.DNG', '.dng', '.CR2', '.cr2', '.CR3', '.cr3',
  '.NEF', '.nef', '.ARW', '.arw', '.SRF', '.srf', '.SR2', '.sr2',
  '.ORF', '.orf', '.RAF', '.raf', '.RW2', '.rw2', '.PEF', '.pef', '.SRW', '.srw',
  '.JPG', '.jpg', '.TIF', '.tif', '.TIFF', '.tiff'
];

/**
 * 一次导入的解码结果。`tifPath` 非空表示源是 16bit TIFF：那份原文件要跟着项目
 * 落盘（`source.tif`），重新打开项目时靠它重建线性缓冲。
 *
 * `temps` = 这次导入在 cacheDir 里留下的中转文件（分享/文件选择器拷贝的 `incoming_*`、
 * 交给 native 解码的 `import_*.tif`）。落盘一完成就必须删——一张 RAW 中转就是上百 MB，
 * v0.34.1 之前它们**永不删除**，项目建几次就把沙箱撑满（M8）。
 */
export interface Imported {
  prepared: PreparedImage;
  tifPath: string;
  temps: string[];
  /** 原图 uri（相册/文件系统），仅记录不复制。 */
  sourceUri: string;
  /** 原图 APP1 里的拍摄参数；没有 EXIF 时为 null。 */
  sourceExif: SourceExif | null;
}

/**
 * 导入预算门的结论（G4）。
 * - `maxPixels < 0` = 用户取消整批；`0` = 这张被拦下（超引擎上限）；
 * - `targetWidth/targetHeight > 0` = 用户选了「按 75% 导入」，解码时直接交给
 *   Image Kit 的 `desiredSize`，避免先解全尺寸再缩。
 */
export interface BudgetGateResult {
  maxPixels: number;
  targetWidth: number;
  targetHeight: number;
}

/** 单张超预算时交给 UI 弹窗展示的参数。 */
export interface BudgetDialogRequest {
  exceededEngine: boolean;
  message: string;
}

/** 单张超预算弹窗的用户选择。 */
export type BudgetDialogChoice = 'continue' | 'retry75' | 'cancel';

/** 预算门回调：把 UI 弹窗、跨页提示、多选降档计数与业务解耦。 */
export interface BudgetGateCallbacks {
  onRamCapped: () => void;
  onNotice: (text: string) => void;
  askDialog: (req: BudgetDialogRequest) => Promise<BudgetDialogChoice>;
}

/** 批量导入回调。 */
export interface ImportBatchCallbacks {
  onProgress: (label: string) => void;
  onNotice: (text: string) => void;
  askBudgetDialog: (req: BudgetDialogRequest) => Promise<BudgetDialogChoice>;
}

/** 相册 / 文件导入结果。 */
export interface PickImportOutcome {
  kind: 'limit-hit' | 'empty' | 'single' | 'multi';
  toast: string;
  notice: string;
  firstId: string;
  created: number;
}

/** RAW / TIFF 单文件导入结果。 */
export interface RawDocumentOutcome {
  kind: 'bogus' | 'error' | 'ok';
  toast: string;
  notice: string;
  projectId: string;
}

/** 外部「分享 / 打开方式」批量导入结果。 */
export interface ExternalImportOutcome {
  kind: 'single' | 'multi' | 'cancelled' | 'error';
  toast: string;
  notice: string;
  firstId: string;
  created: number;
}

/** ArkTS 要求对象字面量有显式接口：统一从这里构造预算门结论。 */
export function budgetGateResult(maxPixels: number, targetWidth: number = 0,
  targetHeight: number = 0): BudgetGateResult {
  return { maxPixels: maxPixels, targetWidth: targetWidth, targetHeight: targetHeight };
}

/** 同步读取单个照片 uri 的全部字节（供常规 8bit 解码使用）。 */
export function readPhotoBuffer(uri: string): ArrayBuffer {
  const file = fs.openSync(uri, fs.OpenMode.READ_ONLY);
  try {
    const stat = fs.statSync(file.fd);
    const buffer = new ArrayBuffer(stat.size);
    fs.readSync(file.fd, buffer);
    return buffer;
  } finally {
    fs.closeSync(file);
  }
}

/**
 * 后缀判断：只认**真正的扩展名**。
 * M9：v0.34.1 用 `includes('.tif')`，`notes.tif.txt`、`photo.tiff.bak`、甚至
 * 目录名里带 `.tif` 的普通 JPEG 都会被当成 TIFF 送进 16bit 解码器（多一次拷贝、
 * 然后在 RAW 回退里白解一遍）。`rawGuard.extensionOf` 已经剥查询串/取最后一段/转小写，
 * 精确比对两个后缀就够。
 */
export function isTiffUri(uri: string): boolean {
  const ext = extensionOf(uri);
  return ext === '.tif' || ext === '.tiff';
}

/** 删一批 cacheDir 中转文件（只删自家白名单，别的一概不碰）。 */
export function discardTemps(context: common.UIAbilityContext, temps: string[]): void {
  for (let i = 0; i < temps.length; i++) {
    discardStaged(context, temps[i]);
  }
}

/**
 * 外部 uri → 沙箱路径。已经是普通路径（无 scheme）时原样返回；拷贝失败也退回原 uri，
 * 让 `fs.openSync` 直读（API 12 起支持 file uri），不把一次 IO 失败变成「无法打开」。
 */
export function localizeIncomingUri(context: common.UIAbilityContext, uri: string): string {
  if (uri.indexOf('://') < 0) return uri;
  const staged = stageIncoming(context, uri);
  if (staged.length > 0) {
    // 只记长度：uri 里是用户照片的目录名，日志不落路径。
    console.info(`[LATENT-WANT] staged ok into cacheDir len=${uri.length}`);
  }
  return staged.length > 0 ? staged : uri;
}

/** 打开 RAW / 16bit TIFF 单文件选择器，用户取消返回空串。 */
export async function pickRawDocumentUri(context: common.UIAbilityContext): Promise<string> {
  const options = new picker.DocumentSelectOptions();
  options.maxSelectNumber = 1;
  // TIFF 也在这里：16bit TIFF 是 M6 唯一支持的 16bit 输入格式（RAW 走 LibRaw）。
  // RAW 家族把 `rawGuard.LIBRAW_EXTENSIONS` 写全：缺一个后缀，用户在文件选择器里
  // 就根本看不到那份照片（过滤不生效的机型会选进来，再由 isSupportedImageUri 兜底）。
  options.fileSuffixFilters = RAW_DOCUMENT_SUFFIX_FILTERS;
  const documentPicker = new picker.DocumentViewPicker(context);
  const uris = await documentPicker.select(options);
  return uris.length === 0 ? '' : uris[0];
}

/**
 * 导入前的内存预算门（G4）。
 *
 * 返回值：`-1` = 用户取消整批；`0` = 这张超引擎上限，跳过；其余 = 本次解码的像素预算。
 * 探测失败（RAW/TIFF 不支持）时直接放行当前档位，不让预算把能导入的图拦掉。
 * 多选不逐张弹窗：按**真实设备内存**（`deviceRamMb`）预计峰值越过 RAM 35% 的才压到 12 MP，
 * 并通过 `onRamCapped` 计数，由导入结尾的提示一次说清（不允许静默降档）。
 *
 * 为什么多选仍保留降档：导入本身是逐张解码落盘（不会同时持有多张），但落盘尺寸就是之后
 * 进编辑器开会话的尺寸；公式估的是那次会话的峰值。内存不够的机型不在这里压，
 * 用户点开那张时就是无预告的大内存会话。内存够的机型（8 GB 起 24 MP 不越线）不受影响。
 */
export async function evaluateBudgetGate(
  path: string,
  multi: boolean,
  callbacks: BudgetGateCallbacks
): Promise<BudgetGateResult> {
  const limit = importLimitPixels(currentImportLimit());
  // RAW / TIFF 走 native 解码：尺寸由 native 头部探测、超预算时自己半尺寸，
  // Image Kit 的 `desiredSize` 在这里不可用，所以只把用户档位传下去、不弹窗。
  if (isTiffUri(path) || isLibRawName(path)) return budgetGateResult(limit);
  let dims: SourceDimensions;
  try {
    dims = await probeDimensions(path);
  } catch (error) {
    logImport(`probe skipped path=${path} msg=${error instanceof Error ? error.message : error}`);
    return budgetGateResult(limit);
  }
  const plan = planImport(dims.width, dims.height, { border: false, bits: 8, limitPixels: limit });
  const ramMb = deviceRamMb();
  const threshold = ramThresholdMiB(ramMb);
  const overRam = overRamBudget(plan.estPeakMiB, ramMb);
  // 只有「超引擎硬上限」或「预计峰值越过本机内存门槛」才算超预算。
  // 源图只是超过导入档位时仍按原逻辑自动缩到档位，不打扰用户。
  if (!plan.exceededEngine && !overRam) return budgetGateResult(limit);
  logImport(`budget over ${dims.width}x${dims.height} est=${plan.estPeakMiB}MiB ` +
    `threshold=${Math.round(threshold)}MiB ram=${ramMb}MB limit=${limit} ` +
    `engine=${plan.exceededEngine ? 'over' : 'ok'}`);

  // 多选不逐张弹窗（9 张会弹 9 次）：超引擎上限的跳过，超内存的按 12 MP 压并计数，
  // 由导入结尾的提示一次说清（与既有行为一致）。
  if (multi) {
    if (plan.exceededEngine) {
      callbacks.onNotice(plan.reason);
      logImport(`budget reject ${dims.width}x${dims.height} limit=${limit}`);
      return budgetGateResult(0);
    }
    const budget = multiImportBudget(dims.width, dims.height, limit, ramMb);
    if (budget.capped) callbacks.onRamCapped();
    return budgetGateResult(budget.pixels);
  }

  // 单张：解码前把「预计内存 / 当前上限 / 75% 后的尺寸与内存」一次说清。
  const retry = retry75Size(dims.width, dims.height);
  let retryPlan = planImport(retry.width, retry.height,
    { border: false, bits: 8, limitPixels: limit });
  // 75% 后仍可能高于用户档位（例如 48 MP ×0.75 = 27 MP > 标准 24 MP）：
  // 解码尺寸取「75% 再按档位收一次」的最终值，否则解码器仍会先解一大张。
  let retryWidth = retry.width;
  let retryHeight = retry.height;
  if (retryPlan.scaledTo !== undefined) {
    retryWidth = retryPlan.scaledTo.width;
    retryHeight = retryPlan.scaledTo.height;
  }
  // 再按引擎三条硬上限夹一次：fitPixelBudgetSize 两边向上取偶，按 45.4 MP 档
  // 12000×9000 的 75% = 9000×6750 会缩成 7780×5836 = 45,404,080，比 45,400,000
  // 多 4,080 像素。弹窗显示的是这个尺寸，若直接送解码一定被引擎拦下。
  // 夹完用最终尺寸重算计划；弹窗预估与「75% 是否可放行」都只认最终尺寸。
  const retryFit = clampToEngineSize(retryWidth, retryHeight);
  retryWidth = retryFit.width;
  retryHeight = retryFit.height;
  retryPlan = planImport(retryWidth, retryHeight,
    { border: false, bits: 8, limitPixels: limit });
  const gb = (plan.estPeakMiB / 1024).toFixed(1);
  const retryGb = (retryPlan.estPeakMiB / 1024).toFixed(1);
  const thresholdGb = (threshold / 1024).toFixed(1);
  const label = importLimitLabel(currentImportLimit());
  const engineNote = plan.exceededEngine ? '；已超过引擎单帧上限' : '';
  const message = `这张 ${dims.width}×${dims.height}，预计峰值 ${gb} GB。` +
    `当前上限：${label}（本机内存门槛 ${thresholdGb} GB${engineNote}）。` +
    `按 75% 导入为 ${retryWidth}×${retryHeight}，预计峰值 ${retryGb} GB。`;

  const req: BudgetDialogRequest = {
    exceededEngine: plan.exceededEngine,
    message: message
  };
  const decision = await callbacks.askDialog(req);
  if (decision === 'continue') {
    logImport(`budget continue-full ${dims.width}x${dims.height} ` +
      `est=${plan.estPeakMiB}MiB limit=${limit}`);
    return budgetGateResult(limit);
  }
  if (decision === 'cancel') {
    logImport(`budget cancelled by user ${dims.width}x${dims.height}`);
    return budgetGateResult(-1);
  }
  logImport(`budget retry75 ${dims.width}x${dims.height} -> ` +
    `${retryWidth}x${retryHeight} est=${retryPlan.estPeakMiB}MiB limit=${limit}`);
  // 放行判断只认最终尺寸（与弹窗展示的尺寸一致），不再看 75% 原始尺寸的
  // exceededEngine —— 那会把弹窗刚承诺的尺寸再拒一次。clampToEngineSize 已保证能过，
  // 这里按三条边界直接复核，防御未来改动。
  const retryExceeded = retryWidth > ENGINE_MAX_WIDTH || retryHeight > ENGINE_MAX_HEIGHT ||
    retryWidth * retryHeight > ENGINE_MAX_PIXELS;
  if (retryExceeded) {
    // 75% 后仍超引擎硬上限：绝不能送进解码器（DEVICE_LOST 护栏）。
    callbacks.onNotice('按 75% 后仍超过引擎单帧上限，未导入');
    logImport(`budget reject75 ${retryWidth}x${retryHeight}`);
    return budgetGateResult(0);
  }
  return budgetGateResult(limit, retryWidth, retryHeight);
}

/**
 * 一个 URI → 一份可落盘的 `PreparedImage`。
 *
 * 16bit TIFF 与 RAW 家族走同一条路：拷进沙箱交给 native 解码器（TIFF 走 `tiff16_reader`，
 * RAW 走 LibRaw），拿回 token + 8bit 预览；其余格式仍走原来的 `prepareImageAsync`（行为不变）。
 * RAW 落进这段时 `stageTiff` 会把后缀写成 `.tif`，但 `prepareTiff` 失败后会按内容回退到
 * `prepareRaw`（见 `services/imageService.ets` 的 tiff fallback），所以这里只需放行后缀。
 *
 * 整段包在 `beginTempWrite/endTempWrite` 里：这期间 cacheDir 里有文件正被读写，
 * 存储页的「临时文件」清理必须跳过（M5）。
 */
export async function decodeImportOne(
  context: common.UIAbilityContext,
  uri: string,
  sourceUri: string = uri,
  maxPixels: number = importLimitPixels(currentImportLimit()),
  targetWidth: number = 0,
  targetHeight: number = 0
): Promise<Imported> {
  // 来源本身可能已经是 cacheDir 里的中转副本（文件选择器 / 分享都会先 stageIncoming）：
  // 那一份也要在落盘后删掉，否则每次导入都在缓存里留一张原图（M8）。
  const sourceTemp = isStagedCopy(context, uri) ? uri : '';
  beginTempWrite();
  try {
    // FR-20b：RAW 与 16bit TIFF 走同一条路——都要先拷进沙箱交给 native 解。
    if (!(isTiffUri(uri) || isLibRawName(uri))) {
      // G4：用户选了「按 75% 导入」时把目标尺寸交给解码器（sourceSize），
      // 避免先解全尺寸再缩；否则沿用原来的全尺寸解码 + 像素预算。
      const buffer = readPhotoBuffer(uri);
      const retry = targetWidth > 0 && targetHeight > 0;
      const prepared = retry
        ? await prepareImageAtSizeAsync(buffer, targetWidth, targetHeight, maxPixels)
        : await prepareImageAsync(buffer, 0, maxPixels);
      logImport(`decoded srcPx=${prepared.sourcePixels} out=${prepared.width}x${prepared.height} ` +
        `budget=${prepared.budgetPixels} downscaled=${prepared.downscaled} ` +
        `retry75=${retry ? 'yes' : 'no'}`);
      const exif = readSourceExif(uri);
      return {
        prepared: prepared, tifPath: '', temps: sourceTemp.length > 0 ? [sourceTemp] : [],
        sourceUri: sourceUri, sourceExif: sourceExifHasData(exif) ? exif : null
      };
    }
    const logPath = `${context.filesDir}/latent.log`;
    // 用时间戳当 tag：同一张图连续导入两次不会互相覆盖。
    const staged = stageTiff(context, uri, `${Date.now()}`);
    const temps: string[] = [];
    if (staged.length > 0) temps.push(staged);
    if (sourceTemp.length > 0) temps.push(sourceTemp);
    try {
      const prepared = await prepareTiff(context, staged, logPath, 'srgb', maxPixels);
      logImport(`decoded srcPx=${prepared.sourcePixels} out=${prepared.width}x${prepared.height} ` +
        `budget=${prepared.budgetPixels} downscaled=${prepared.downscaled} retry75=no`);
      // B1：token 交出去了，由 `createProjectFromPrepared` 的 finally 负责 dispose；这里只管中转副本。
      // TIFF/RAW 没有 JPEG APP1，`readSourceExif` 返回空对象 → 不写 sourceExif。
      const exif = readSourceExif(staged);
      return {
        prepared: prepared, tifPath: staged, temps: temps,
        sourceUri: sourceUri, sourceExif: sourceExifHasData(exif) ? exif : null
      };
    } catch (error) {
      // 解码（含 TIFF→RAW 回退）失败：这份副本没有第二次用途，立刻删。
      // v0.34.1 之前这里直接往外抛，`import_*.tif` 永远留在缓存里。
      discardTemps(context, temps);
      throw (error instanceof Error ? error : new Error(`${error}`));
    }
  } finally {
    endTempWrite();
  }
}

/**
 * 落盘成项目，返回新项目 id。多张导入靠它逐张处理。
 *
 * B1：native 的 `g_prepared` 是一个**无界**的 map，每次 `prepareTiff`/`prepareRaw` 都往里放
 * 一份 144–288 MB 的线性缓冲，只有 `ReleasePrepared` 才会 erase。把「还资源」放在 `finally`：
 * 成功、抛异常、到 50 张上限都走同一条回收路。中转副本（`temps`）同理：项目建好了它就没用了，
 * 建失败更没用（M8）。
 */
export async function createProjectFromPrepared(
  context: common.UIAbilityContext,
  store: ProjectStore,
  prepared: PreparedImage,
  film: FilmStock,
  tifPath: string = '',
  temps: string[] = [],
  sourceUri: string = '',
  sourceExif: SourceExif | null = null
): Promise<string> {
  // M6：这里是**所有**导入路径的唯一汇合点（相册多选/文件/分享/reopen）。
  // 闸门下沉到这里，一处盖住四条路；且必须先于 `createProject`——落盘之后才发现荒谬，目录已经建好了。
  const shortSide = Math.min(prepared.width, prepared.height);
  if (shortSide < MIN_IMPORT_SIDE) {
    await disposePrepared(prepared);
    discardTemps(context, temps);
    throw new Error(`只解出 ${prepared.width}×${prepared.height}，不是有效画面`);
  }
  // v0.55.0：新项目的材料默认值与编辑器「重置」同源（`model/editorDefaults`）。
  const defaults: MaterialDefaults = materialDefaultsFor(film);
  const recipe: Recipe = {
    filmId: defaults.filmId,
    paperId: defaults.paperId,
    print: defaults.print,
    shoot: defaults.shoot,
    sourceWidth: prepared.width,
    sourceHeight: prepared.height,
    // 位深跟着配方走：打开项目时靠它决定要不要重新解 16bit 源。
    sourceBits: prepared.bits,
    // 源图拍摄参数与原始 uri：导出时优先写真值，老项目缺字段即 undefined。
    sourceUri: sourceUri.length > 0 ? sourceUri : undefined,
    sourceExif: sourceExif !== null ? sourceExif : undefined,
    // G9：只有 LibRaw 解出来的才写 RAW 标记；8bit / 16bit TIFF 保持旧配方形状。
    sourceRaw: prepared.rawSource === true ? true : undefined,
    rawWb: prepared.rawSource === true ? prepared.rawWb : undefined,
    createdAt: Date.now(),
    updatedAt: Date.now()
  };
  try {
    const meta = await store.createProject(prepared.rgba, prepared.width, prepared.height,
      recipe, tifPath);
    return meta.id;
  } finally {
    // 顺序无所谓：token 还给 native，副本从缓存里删掉。两个都是「用完即弃」。
    await disposePrepared(prepared);
    discardTemps(context, temps);
  }
}

/** 相册 / 文件选择器返回一批 URI 后，逐张解码落盘并汇总提示文案。 */
export async function importPickedUris(
  context: common.UIAbilityContext,
  store: ProjectStore,
  from: ImportSource,
  uris: string[],
  defaultFilm: FilmStock,
  callbacks: ImportBatchCallbacks
): Promise<PickImportOutcome> {
  const multi = uris.length > 1;
  let created = 0;
  let failed = 0;
  let firstId = '';
  let limitHit = false;
  // 失败分开计数：多选时只有「一张都没成」才需要把具体原因说清楚。
  let notImage = 0;
  let readFailed = 0;
  // 超过本次生效档位的张数：缩图不是错，但必须让用户知道。
  let oversized = 0;
  /** 第一张超上限的原图像素数：提示里说具体多少 MP，比只说「超上限」有用。 */
  let oversizePx = 0;
  // RAW 超预算时 native 按半尺寸解码（`PreparedImage.scaledNote`）：它与「后级缩图」
  // 是两件事，提示文案要分开说，所以单独记一句。
  let halfNote = '';
  // 超引擎硬上限被预算门拦下的张数（不是解码失败，文案要分开）。
  let budgetRejected = 0;
  // 只有 RAW 的失败文案是给人看的（`imageService` 的四类中文）；其余格式的异常
  // 可能是英文/系统码，仍走下面「这张照片读不出来」的兜底。
  let failNote = '';
  // 用户在「大图内存预告」里点了取消：不是失败，结尾不许说「读不出来」。
  let cancelled = false;
  let ramCapped = 0;
  const gateCallbacks: BudgetGateCallbacks = {
    onRamCapped: (): void => { ramCapped += 1; },
    onNotice: callbacks.onNotice,
    askDialog: callbacks.askBudgetDialog
  };
  // 逐张处理：解码一张、落盘一张、下一张。一次性把 9 张 24MP 全解码会直接 OOM。
  for (let i = 0; i < uris.length; i++) {
    callbacks.onProgress(multi ? `正在导入 ${i + 1}/${uris.length}` : '正在导入');
    let path = uris[i];
    // 记录用户原始 uri（files 来源下面会把 path 换成 cacheDir 副本）。
    const sourceUri = path;
    // 文件选择器的后缀过滤不是所有机型都生效：选进来一个 zip 会在解码器里抛英文。
    if (!isSupportedImageUri(path)) {
      notImage += 1;
      logImport(`reject not-image source=${from}`);
      continue;
    }
    if (from === 'files') {
      // 文件选择器给的是 file:// uri + 一次性临时授权：先拷进 cacheDir 再读，
      // 与分享入口同一条理由（见 imageService.stageIncoming）。失败返回空串。
      const staged = stageIncoming(context, path);
      if (staged.length === 0) {
        readFailed += 1;
        logImport('copy failed source=files');
        continue;
      }
      path = staged;
    }
    try {
      // G4：解码前先算内存预算；超引擎上限的图不进解码器（DEVICE_LOST 护栏）。
      let gate = budgetGateResult(importLimitPixels(currentImportLimit()));
      try {
        gate = await evaluateBudgetGate(path, multi, gateCallbacks);
      } catch (error) {
        logImport(`budget gate failed msg=${error instanceof Error ? error.message : error}`);
      }
      if (gate.maxPixels < 0) {
        // 取消：文件来源已经拷进 cacheDir 的那份副本没有第二次用途，立刻删。
        cancelled = true;
        discardStaged(context, path);
        logImport(`budget cancelled by user source=${from}`);
        break;
      }
      if (gate.maxPixels === 0) {
        budgetRejected += 1;
        discardStaged(context, path);
        continue;
      }
      const maxPixels = gate.maxPixels;
      const imported = await decodeImportOne(context, path, sourceUri, maxPixels,
        gate.targetWidth, gate.targetHeight);
      const note = imported.prepared.scaledNote ?? '';
      if (note.length > 0 && halfNote.length === 0) halfNote = note;
      // 超出本次实际生效档位才算「被缩过」：按原始尺寸档（45.4 MP）时 24–45 MP 不该报。
      if (imported.prepared.sourcePixels > maxPixels) {
        oversized += 1;
        if (oversizePx === 0) oversizePx = imported.prepared.sourcePixels;
        logImport(`oversize srcPx=${imported.prepared.sourcePixels} ` +
          `budget=${imported.prepared.budgetPixels}`);
      }
      const id = await createProjectFromPrepared(context, store, imported.prepared, defaultFilm,
        imported.tifPath, imported.temps, imported.sourceUri, imported.sourceExif);
      created += 1;
      if (firstId.length === 0) firstId = id;
    } catch (error) {
      const reason = error instanceof Error ? error : new Error(`${error}`);
      // 解码失败：把真原因留在日志里（toast 只给人看一句），排查时不用猜。
      logImport(`decode failed source=${from} msg=${reason.message}`);
      // 没走到 `createProjectFromPrepared`（解码就抛了）时中转副本没人删；走到了的话它已经删过，这里是空操作。
      // 相册 uri 不在 cacheDir 里，`discardStaged` 不会碰用户的照片。
      discardStaged(context, path);
      if (isProjectLimitError(reason)) {
        limitHit = true;
        break;
      }
      // RAW 的四类失败文案（不是 RAW / 有损 DNG / 解不开 / 尺寸荒谬）已经是一句人话，
      // 别在这里吞掉换成泛泛的「这张照片读不出来」。
      if (failNote.length === 0 && isLibRawName(path)) failNote = reason.message;
      failed += 1;
    }
  }
  if (limitHit) {
    return {
      kind: 'limit-hit',
      toast: `已到 50 张上限，先删几张旧照片（本次导入 ${created} 张）`,
      notice: '',
      firstId: firstId,
      created: created
    };
  }
  if (created === 0) {
    const kind = importEmptyKind(cancelled, readFailed, notImage, failNote.length, budgetRejected);
    let toast = '';
    let notice = '';
    if (kind === 'cancelled') {
      // 用户自己点的取消：不是「读不出来」。
      toast = '已取消导入';
    } else if (kind === 'readFailed') {
      toast = '读取失败，换个位置再试';
    } else if (kind === 'notImage') {
      toast = '不是支持的图片格式';
    } else if (kind === 'failNote') {
      notice = failNote;
    } else if (kind === 'unreadable') {
      toast = '这张照片读不出来';
    }
    // kind === 'budget'：门里已经用系统 toast 说过具体原因（含半尺寸建议），这里不再重复。
    return {
      kind: 'empty',
      toast: toast,
      notice: notice,
      firstId: '',
      created: 0
    };
  }
  // 多选被本机内存压到 12 MP 的张数：没有逐张弹窗，所以结尾必须说一次。
  const capNote = ramCapped > 0 ? `，${ramCapNote(ramCapped)}` : '';
  const limitLabel = importLimitLabel(currentImportLimit());
  const sizeNote = (oversized > 0 ? `（超出当前上限 ${limitLabel} 的已缩图）` : '') + capNote;
  // 跳过的（非图片 / 拷不动）也要算进「失败」，否则多选时用户少了一张却看到全绿。
  const bad = failed + notImage + readFailed + budgetRejected;
  if (!multi) {
    let notice = '';
    if (halfNote.length > 0 || oversized > 0) {
      // 半尺寸是 RAW 独有的（native 隔行取样），优先说它，因为它决定了成品长边。
      const mp = Math.round(oversizePx / 1_000_000);
      notice = halfNote.length > 0 ? halfNote
        : `原图 ${mp} MP 超过当前上限 ${limitLabel}，已缩图导入`;
    }
    return {
      kind: 'single',
      toast: '',
      notice: notice,
      firstId: firstId,
      created: created
    };
  }
  return {
    kind: 'multi',
    toast: bad > 0 ? `已导入 ${created} 张，${bad} 张失败${sizeNote}`
      : `已导入 ${created} 张${sizeNote}`,
    notice: '',
    firstId: firstId,
    created: created
  };
}

/** RAW / 16bit TIFF 单文件解码、尺寸合理性校验与建项目。 */
export async function importRawDocument(
  context: common.UIAbilityContext,
  store: ProjectStore,
  uri: string,
  film: FilmStock
): Promise<RawDocumentOutcome> {
  try {
    const imported = await decodeImportOne(context, uri);
    const prepared: PreparedImage = imported.prepared;
    // 系统 Image Kit 对部分 RAW 会"不报错但返回 8×8"（实测富士 RAF），这里挡掉。
    const verdict = probeVerdict(prepared.width, prepared.height);
    if (verdict.kind === 'bogus') {
      // M6：v0.34.1 这里直接 return —— native token 与 `import_*.tif` 都留在那儿。
      await disposePrepared(prepared);
      discardTemps(context, imported.temps);
      return { kind: 'bogus', toast: verdict.message, notice: '', projectId: '' };
    }
    const id = await createProjectFromPrepared(context, store, prepared, film,
      imported.tifPath, imported.temps, imported.sourceUri, imported.sourceExif);
    // RAW 半尺寸解码（>48 MP）必须说一声，否则用户会以为成品就该只有一半长边。
    const halfNote = prepared.scaledNote ?? '';
    const depth = prepared.bits >= 16 ? ' · 16bit 线性' : '';
    return {
      kind: 'ok',
      toast: verdict.kind === 'preview' ? verdict.message + depth : '',
      notice: halfNote,
      projectId: id
    };
  } catch (error) {
    // RAW 的失败已由 imageService 归成四类中文文案（每类一句），别在前面再叠一层
    // 「这个文件解不开 ·」；TIFF/其它格式保留原来的前缀 + 真实原因。
    const reason = error instanceof Error ? error.message : '未知错误';
    return {
      kind: 'error',
      toast: isLibRawName(uri) ? reason : `这个文件解不开 · ${reason}`,
      notice: '',
      projectId: ''
    };
  }
}

/** 外部入口（图库分享 / 文件管理器打开方式）的逐张导入与结果汇总。 */
export async function importExternalUris(
  context: common.UIAbilityContext,
  store: ProjectStore,
  uris: string[],
  defaultFilm: FilmStock,
  callbacks: ImportBatchCallbacks
): Promise<ExternalImportOutcome> {
  const multi = uris.length > 1;
  const logPath = `${context.filesDir}/latent.log`;
  let created = 0;
  let firstId = '';
  let note = '';
  let failNote = '';
  // 用户在「大图内存预告」里点了取消：不是失败。
  let cancelled = false;
  let ramCapped = 0;
  const gateCallbacks: BudgetGateCallbacks = {
    onRamCapped: (): void => { ramCapped += 1; },
    onNotice: callbacks.onNotice,
    askDialog: callbacks.askBudgetDialog
  };
  for (let i = 0; i < uris.length; i++) {
    callbacks.onProgress(multi ? `正在导入 ${i + 1}/${uris.length}` : '正在导入');
    const uri = uris[i];
    // 先把外部 uri 拷进 cacheDir 再读（见 imageService.stageIncoming 的理由）：
    // 分享/打开方式给的是一次性授权，解码 + 写项目这几步里它随时可能失效。
    const local = localizeIncomingUri(context, uri);
    // G4：外部打开/分享同样先过预算门，避免 45 MP 直接撞 DEVICE_LOST。
    let gate = budgetGateResult(importLimitPixels(currentImportLimit()));
    try {
      gate = await evaluateBudgetGate(local, multi, gateCallbacks);
    } catch (error) {
      logImport(`budget gate failed msg=${error instanceof Error ? error.message : error}`);
    }
    if (gate.maxPixels < 0) {
      // 取消：`localizeIncomingUri` 拷进 cacheDir 的副本没有第二次用途，立刻删
      // （不是 staged 副本时 `discardStaged` 什么都不做）。
      cancelled = true;
      discardStaged(context, local);
      logImport('budget cancelled by user source=external');
      break;
    }
    if (gate.maxPixels === 0) {
      failNote = '超过引擎单帧上限，未导入';
      discardStaged(context, local);
      continue;
    }
    const maxPixels = gate.maxPixels;
    // `stageIncoming` 保留原后缀（`incoming_<ts>.<ext>`），所以 TIFF/RAW 能按名字分流；
    // RAW 不走 Image Kit（只能解出内嵌预览甚至 8×8），直接交给 LibRaw。
    const special = isTiffUri(local) || isLibRawName(local);
    const temps: string[] = isStagedCopy(context, local) ? [local] : [];
    try {
      const retry = !special && gate.targetWidth > 0 && gate.targetHeight > 0;
      const prepared: PreparedImage = special
        ? await prepareImported(context, local, logPath, 'srgb', maxPixels)
        : retry
          ? await prepareImageAtSizeAsync(readPhotoBuffer(local), gate.targetWidth,
            gate.targetHeight, maxPixels)
          : await prepareImageAsync(readPhotoBuffer(local), 0, maxPixels);
      logImport(`decoded srcPx=${prepared.sourcePixels} out=${prepared.width}x${prepared.height} ` +
        `budget=${prepared.budgetPixels} downscaled=${prepared.downscaled} ` +
        `retry75=${retry ? 'yes' : 'no'}`);
      const exif = readSourceExif(local);
      const id = await createProjectFromPrepared(context, store, prepared, defaultFilm,
        special ? local : '', temps, uri, sourceExifHasData(exif) ? exif : null);
      created += 1;
      if (firstId.length === 0) firstId = id;
      const localNote = prepared.scaledNote ?? '';
      if (localNote.length > 0 && note.length === 0) note = localNote;
    } catch (error) {
      const reason = error instanceof Error ? error : new Error(`${error}`);
      logImport(`external failed source=${multi ? 'batch' : 'single'} msg=${reason.message}`);
      // `createProjectFromPrepared` 的 finally 已经收拾过 token/副本；这里是「还没走到 createProjectFromPrepared」
      // 的失败（拷贝失败 / prepare 抛错），副本得自己删。
      discardTemps(context, temps);
      if (isProjectLimitError(reason)) {
        failNote = '已到 50 张上限，先删几张旧照片';
        break;
      }
      if (failNote.length === 0) {
        // RAW 的失败文案已经是四类中的人话；其它格式仍用泛化文案（不去 expose 系统英文）。
        failNote = special && reason.message.length > 0 ? reason.message : '无法打开这张图片';
      }
    }
  }
  if (created > 0) {
    if (!multi) {
      return {
        kind: 'single',
        toast: '',
        notice: note,
        firstId: firstId,
        created: created
      };
    }
    const bad = uris.length - created;
    // 多张分享同样不逐张弹窗：被本机内存压到 12 MP 的张数在这里说一次。
    const capNote = ramCapped > 0 ? `，${ramCapNote(ramCapped)}` : '';
    return {
      kind: 'multi',
      toast: (bad > 0 ? `已导入 ${created} 张，${bad} 张失败` : `已导入 ${created} 张`) + capNote,
      notice: note,
      firstId: firstId,
      created: created
    };
  }
  if (cancelled) {
    // 用户自己点的取消：不提示「无法打开这张图片」。
    return {
      kind: 'cancelled',
      toast: '已取消导入',
      notice: '',
      firstId: '',
      created: 0
    };
  }
  return {
    kind: 'error',
    toast: '',
    notice: failNote.length > 0 ? failNote : '无法打开这张图片',
    firstId: '',
    created: 0
  };
}
