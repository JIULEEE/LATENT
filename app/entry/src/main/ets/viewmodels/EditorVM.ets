/**
 * 做什么：启动编排（资源→引擎→会话→首帧）、材料选择、印相参数、撤销/重做。
 * 依赖谁：services/*、model/*、@kit.ImageKit、@kit.CoreFileKit。
 * 被谁用：S0Splash、S2Editor、FilmSheet、PaperSheet、PrintPanel。
 *
 * 线程约定：所有 NAPI 调用都在 taskpool（engineService），UI 线程只 await。
 * 会话约定：一个 `spk_session` 对应一份负片；印相层（曝光/M/Y/预闪/相纸）
 * 只 `setParams` + `reprint`（348 ms），换胶片才 `closeSession` 重建（2.3 s）。
 */
import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { promptAction } from '@kit.ArkUI';
import { logOverscan, logParams, logUndo } from '../services/engineLog';
import { ensureResourcesAsync } from '../services/resourceService';
import {
  closeSession,
  gradeRgba8,
  initEngine,
  measureSceneLatitude,
  memoryReportAsync,
  openSession,
  openSessionLinear,
  cancelRender,
  regradeSession,
  renderProgress,
  renderSession,
  setSessionParams,
  solveSession,
  takeLiveFrame
} from '../services/engineService';
import { loadAllow24mp, loadMockRender } from '../services/debugService';
import { ENGINE_OWNER_EDITOR, engineLock } from '../services/engineLock';
import {
  bindCardContext,
  CARD_ON_EXPORT_KEY,
  loadCardOnExport,
  renderCard,
  saveCard,
  saveCardToFd,
  systemLanguage
} from '../services/cardService';
import { bindSaveDialogContext } from '../services/saveDialog';
import { beginTempWrite, endTempWrite, pruneShareCopies } from '../services/storageService';
import {
  encodeJpeg,
  exportCube,
  exportDiTiff,
  exportDngLinear,
  exportJpeg as exportJpegFile,
  ExportSource,
  ExportTier,
  GalleryTarget,
  abandonGalleryAsset,
  closeGalleryTarget,
  loadDiTagging,
  reserveGalleryAsset,
  RenderPixels
} from '../services/exportService';
import type { SourceExif } from '../services/exifReader';
import {
  BORDER_PIXELS,
  cropToRatio,
  disposePrepared,
  fitPixelBudgetForBorder,
  inspectTiffBuffer,
  OPEN_PIXELS_HIGH,
  PreparedImage,
  preparedFromPixelMap,
  preparedToPixelMap,
  prepareSample,
  readSource
} from '../services/imageService';
import { ProjectStore, Recipe } from '../services/projectStore';
import { normalizeRawWb, RawWb } from '../model/rawGuard';
import { LogService } from '../services/logService';
import { FrameStore } from '../model/frameStore';
import { evenUp } from '../model/cropMath';
import {
  InitReport,
  NeutralFilters,
  OverscanGeometry,
  RenderParams,
  RenderReport,
  SolveReport
} from '../model/types';
import { PictureRect, pictureRectFromGates } from '../model/splitMath';
// v0.55.0 borderfix：单窗片门取景的判定与像素矩形（纯函数，Node 单测 gateFrame.test.mjs）；
// 像素实现在 services/pairCompose#gatePreparedRect，与批量共用。
import { GATE_CROP_MIGRATION, planGateFrame, staleGateCrop } from '../model/gateCrop';
import { friendlyError } from '../model/errorText';
import { solvedFrom, latitudeFailure, latitudeRefusal, solveFailure } from '../model/solveMath';
import {
  CropRect,
  FrameDims,
  GeometryParams,
  KeystoneCorners,
  NEUTRAL_GEOMETRY,
  centeredCrop,
  clampGeometry,
  displayCropFor,
  displayDims,
  effectiveCrop,
  fitCropToAspect,
  gateAspect,
  geometryDelta,
  geometryJson,
  isNeutralGeometry,
  mapCropFromUnit,
  mockGeometryFrame,
  panCrop,
  panXOf,
  panYOf,
  parseGeometry,
  rebaseKeystone,
  recropFor,
  sameGeometry,
  sourceCropFor,
  tightnessOf
} from '../model/geometryParams';
import { needsSpaceRebuild, normalizeSpace, OUTPUT_COLOR_SPACE } from '../model/colorSpace';
import {
  DEFAULT_FILM_ID,
  DEFAULT_PAPER_ID,
  NONE_FILM_ID,
  CompatResult,
  FilmStock,
  FilmKind,
  findFilm,
  findPaper,
  isNoFilm,
  MVP_FILMS,
  MVP_PAPERS,
  PaperStock,
  defaultPaperFor,
  ensureCompatiblePaper,
  strengthLabel
} from '../model/materials';
import { NEUTRAL_PRINT, PrintKey, PrintParams, PrintToggleKey, engineOf, printDelta, samePrint, specOf, withPrint, withPrintFlag, withPrintIlluminant, getPrintUi, FILTER_SHIFT_SCALE, engineBaselinePrint, neutralResyncDelta } from '../model/printParams';
import {
  CurveChannel,
  CurvesParams,
  GradeKey,
  HslAttr,
  HslParams,
  GradeParams,
  LggGroup,
  LggKey,
  LggParams,
  NEUTRAL_GRADE,
  copyCurves,
  copyHsl,
  copyLgg,
  curveOf,
  curveToArray,
  getGrade,
  getHsl,
  getLgg,
  gradeToArray,
  hslToArray,
  isNeutralCurves,
  isNeutralGrade,
  isNeutralHsl,
  isNeutralLgg,
  lggToArray,
  lggUiToValue,
  lggValueToUi,
  neutralCurves,
  neutralHsl,
  neutralLgg,
  parseCurves,
  parseGrade,
  parseHsl,
  parseLgg,
  resetCurve,
  resetHslBand,
  resetLggGroup,
  sameCurves,
  sameHsl,
  sameGrade,
  sameLgg,
  withCurvePoint,
  withHslBand,
  withGrade,
  withLgg
} from '../model/gradeParams';
import {
  LocalAdjustKey,
  LocalAdjustParams,
  LocalAdjustSliderKey,
  NEUTRAL_LOCAL_ADJUST,
  localDelta,
  localJson,
  normalizeLocalAdjust,
  sameLocalAdjust,
  withLocalAdjust
} from '../model/localAdjust';
// v0.58.x：默认态直出（无胶片 + 默认相纸 + 印相/边框/调色全中性）的判据是纯函数，
// 引擎只收 `io.source_direct` 一个显式布尔键；离线单测见 sourceDirect.test.mjs。
import type { SourceDirectState } from '../model/sourceDirect';
import { shouldSourceDirect } from '../model/sourceDirect';
import {
  ShootKey,
  ShootParams,
  getShoot,
  latitudeCurveDelta,
  normalizeShoot,
  sameShoot,
  shootDefaultsFor,
  shootDelta,
  shootJson,
  withShoot
} from '../model/shootParams';
import { frameForEngine,
  FrameKey,
  FrameParams,
  NEUTRAL_FRAME,
  frameDelta,
  frameJson,
  frameLabelFor,
  frameGateRatio,
  frameRatioFor,
  getFrame,
  normalizeFrame,
  sameFrame,
  withFrame
} from '../model/frameParams';
// 135 半格双帧：拼版几何与像素搬运（纯函数，Node 单测覆盖）。
import { halfPairGeometry } from '../model/halfFrame';
import { needsSessionRebuild, sharePrepBlockReason, shouldInvalidateShare } from '../model/exportPolicy';
// 编辑器 / 批量共用的拼版入口（12 MP 预算 + 分块让出 UI 线程）。
import { composePairPrepared, gatePreparedRect } from '../services/pairCompose';
// R11：渲染中断这一层的判断（epoch 超车 / 单飞合并 / 防抖阈值 / 重试上限）全在纯函数里，
// 离线单测见 engine-ohos/tests/arkts/renderLifecycle.test.mjs。
import {
  canEnterRender,
  DEBOUNCE_MS,
  endStateFor,
  isSuperseded,
  MEM_GROWTH_BUDGET_BYTES,
  memoryGrowthExceeded,
  nextEpoch,
  isDeveloping,
  PENDING_REBUILD_FUSE_MS,
  RENDER_WATCHDOG_MS,
  noticeAfterSuccess,
  RenderEndReason,
  RETRY_CAP,
  retryAllowed,
  shouldAnnounceFailure,
  shouldCoalesce,
  watchdogExpired,
  filmStockDelta
} from '../model/renderLifecycle';
import { LATITUDE_DEFAULT_CURVE_DELTA, defaultEditState, isLatitudeCurve, latitudeCurveOr } from '../model/editorDefaults';
import { formatBytes, formatDimension, formatMs } from '../util/format';
import { DRAFT_DEBOUNCE_MS, draftChanged } from '../model/draftPolicy';

export type PhaseState = 'pending' | 'running' | 'done' | 'failed' | 'blocked';
/** idle 没在跑；open 在开负片；render 在重建；reprint 在重印；full 完成；failed 报错；
 *  unsupported 本机跑不了引擎（无 Vulkan / 初始化失败）——**不是**「显影中」，不上锁（FR-102）。 */
export type RenderState = 'idle' | 'open' | 'render' | 'reprint' | 'full' | 'failed' | 'unsupported';
/** 撤销分级：PRINT 层即时重印，SHOOT 层整条重建，GRADE 层只重跑调色（不进引擎）。
 *  `geometry` 也是 SHOOT 层（引擎八条 `io.geometry.*` 全是 live=false），单独一级只为日志/文案好读（v0.35.4）。 */
export type UndoLayer = 'print' | 'shoot' | 'grade' | 'geometry' | 'local' | 'preset';
/** 导出状态：面板据此在按钮 / 进度 / 完成 / 失败四态间切换。 */
export type ExportState = 'idle' | 'running' | 'done' | 'failed' | 'canceled';

/** 「分享」按需生成的结果：`uri`/`path` 指向 `cacheDir/share` 下的临时 JPEG。 */
export interface SharePrepResult {
  ok: boolean;
  uri: string;
  path: string;
  name: string;
  /** `ok=false` 时的用户可读原因（面板直接拼进 toast）。 */
  reason: string;
}

/**
 * FR-11 参数卡的纯数据快照：导出那一刻从 VM 组装一次，之后卡片只读它。
 * 数值字段保持引擎单位；M/Y 的 CC 换算在绘制侧复用 printParams 的 scale=40。
 * 字符串哨兵保持语言无关：'' = 无 / 关，避免中文漏进英文卡片。
 */
export interface RecipeSnapshot {
  filmTitle: string;
  filmBrand: string;
  filmType: FilmKind;
  paperTitle: string;
  paperBrand: string;
  paperProcess: string;
  iso: string;
  printExposure: number;
  mShift: number;
  yShift: number;
  preflash: number;
  /** '' = 无（当前版本没有机内滤镜 UI，字段预留给引擎的 camera_filter）。 */
  cameraFilter: string;
  /** v0.48.0：画幅长边（如 '35 mm'）与放大机光源代号，参数卡右侧格显示。 */
  filmFormat: string;
  enlarger: string;
  /** v0.48.0：滤镜中性值，`C/M/Y` 的 CC 读数；默认 0/65/55。 */
  filterNeutral: string;
  /** '' = 关，否则如 '1.55×'。 */
  grain: string;
  halation: string;
  couplers: string;
  /** '' = 关，否则 '高光/阴影'，如 '1.5/1.0'。 */
  latitude: string;
  date: string;
  sourceDims: string;
}

/** 一次可回退的状态快照。胶片/相纸 + 印相层 + 前期层 + 边框层；相机参数（曝光/画幅）进 M3 后也放这里。 */
/** 几何参数里允许单独改的那几项。 */
interface GeometryPatch {
  quarterTurns?: number;
  /** 微调角度 −45..45（v0.37.0 补：G 档「旋转」chip 的滑杆）。 */
  rotationDeg?: number;
  crop?: CropRect;
  flipH?: boolean;
  flipV?: boolean;
  lockGate?: boolean;
  /** A2 透视：源帧归一的四角（恒等时由 `clampGeometry` 归一成 undefined）。 */
  keystone?: KeystoneCorners;
}

/**
 * 几何参数的部分更新。ArkTS 不支持对象展开（写 `{ ...geom, crop }` 会报
 * `arkts-no-spread: It is possible to spread only arrays or classes derived from arrays`），
 * 所以统一走这个显式构造：只传要改的项，其余保持原值。
 */
function withGeometry(base: GeometryParams, patch: GeometryPatch): GeometryParams {
  return {
    quarterTurns: patch.quarterTurns !== undefined ? patch.quarterTurns : base.quarterTurns,
    rotationDeg: patch.rotationDeg !== undefined ? patch.rotationDeg : base.rotationDeg,
    flipH: patch.flipH !== undefined ? patch.flipH : base.flipH,
    flipV: patch.flipV !== undefined ? patch.flipV : base.flipV,
    crop: patch.crop !== undefined ? patch.crop : base.crop,
    lockGate: patch.lockGate !== undefined ? patch.lockGate : base.lockGate,
    keystone: patch.keystone !== undefined ? patch.keystone : base.keystone
  };
}

export interface Snapshot {
  filmId: string;
  paperId: string;
  print: PrintParams;
  shoot: ShootParams;
  /** 局部调整（LOCAL 层）：形状 / 中心 / 角度 / 范围 / 羽化 / EV。 */
  localAdjust: LocalAdjustParams;
  /** 边框 / 日期背印：撤销时要连画幅一起回退，所以也进快照。 */
  frame: FrameParams;
  /**
   * 调色 6 滑杆（FR-105①）。
   * ★ 为什么必须在快照里：撤销/重做是按快照整体回退的，漏了这一项 → 「拖完调色再撤销一次印相」，
   *   调色会跟着回到**按下印相之前**那个值（用户会说「撤销怎么把颜色也吃了」）。
   */
  grade: GradeParams;
  /**
   * LGG 三色轮（v0.38.0 / Sprint B2-1）：9 个逐通道参数。
   * ★ 与 `grade` 分开存（不是并进 GradeParams）：两者的中性值不同（0 vs 1），
   *   并进去会把 `isNeutralGrade`/`gradeToArray` 的 ABI 弄乱。进快照的理由与 `grade` 完全一样。
   */
  lgg: LggParams;
  /**
   * 曲线（v0.39.0 / Sprint B2-2）：主曲线 RGB + R/G/B 三条单通道，各 5 个固定控制点。
   * ★ 与 `grade` / `lgg` 同一个提交单元、同一个撤销层（'grade'）；进快照的理由同上。
   */
  curves: CurvesParams;
  /**
   * HSL 八带（v0.41.0 / Sprint B2-3）：8 个带 × 色相/饱和/明度 = 24 个数。
   * ★ 进快照的理由与 `grade` / `lgg` / `curves` 完全一样：它们是同一个提交单元、
   *   同一个撤销层（'grade'），漏一项就会“撤印相把颜色也吃了”。
   */
  hsl: HslParams;
  /**
   * 几何层（v0.35.4 / FR-107）：旋转 / 镜像 / 裁切。
   * ★ 进快照的理由同 `grade`：撤销是按快照整体回退，漏一项 → 撤印相时几何被一起吃掉。
   */
  geometry: GeometryParams;
  /**
   * 宽容度「解算键」四项的 JSON 片段（v0.55.0 重置修复）。
   * ★ 原先不在快照里：撤销「宽容度测量」只把界面四项带回来，knee / norm 仍是测量后的值，
   *   而 `syncParams()` 每次重建都会把 `this.latitudeCurve` 整份发给引擎 → 画面与撤销前不同。
   *   老 history.json 没有这一项：`sanitizeHistory()` 补当前工程的曲线，不抛。
   */
  latitudeCurve: string;
  /**
   * 用户是否手调过 C/M/Y 中性滤镜（v0.55.0 重置修复）。
   * false = 界面读数跟随引擎按「相纸 × 光源 × 胶片」查表的值；重置 / 撤销必须把它一起带回来，
   * 否则「重置」后中性滤镜仍被当成手调值，换相纸时会把旧值补发回去。
   */
  neutralManual: boolean;
}

export interface HistoryEntry {
  snapshot: Snapshot;
  layer: UndoLayer;
  label: string;
}

/** v0.46.3：`history.json` 的磁盘格式（与 recipe.json 分开，避免 30 步快照拖慢项目元数据）。 */
export interface PersistedHistory {
  version: number;
  undo: HistoryEntry[];
  redo: HistoryEntry[];
}

/** 带项目进入编辑器时的一次性载荷：项目原图（已按预算缩过）+ 上次的配方。 */
export interface BootSession {
  prepared: PreparedImage;
  recipe: Recipe;
}

const LIVE_EDGE = 1600;
/**
 * B5：冷渲染的「快帧」长边。开一张 24 MP 的图，1600 档首帧要 1.1 s 左右，
 * 这段时间画布是空的。先用 800 长边出一帧（约四分之一像素量）让画面先有内容，
 * 再照常渲 1600 档把它换掉。
 * 引擎侧 `io.preview_long_edge` 一改就会丢掉 live 档的负片缓存（engine.cpp:1842），
 * 所以第二帧是一次**完整重渲**，总耗时比原来多约四分之一 —— 换来的是首帧提前约 0.8 s。
 */
const QUICK_EDGE = 800;
const HISTORY_DEPTH = 30;
/** 配方落盘防抖：比渲染防抖长得多，一次重建只写一次 recipe.json（FR-23）。
 *  ★ 参数防抖（`DEBOUNCE_MS`）在 R11 挪到了 `model/renderLifecycle.ets` 并且抬到 180 ms，
 *    这样它能被 Node 单测盯住（拖动期间不渲染 / 松手才渲）。 */
const HISTORY_PERSIST_MS = 600;
const RECIPE_DEBOUNCE_MS = 500;
/** 直方图分箱数（与桌面版一致）。 */
const HISTO_BINS = 64;
/** 直方图采样步长：每 4 个像素取 1（水平方向）。 */
const HISTO_SAMPLE_STEP = 4;
/** 直方图分块行数：每次 setTimeout(0) 只扫这么多行，避免阻塞出图。 */
const HISTO_ROWS_PER_TICK = 48;
/** JPEG 质量：PRD FR-10 默认 92，M3 统一 95（设计文档 08 §3）。 */
const EXPORT_QUALITY = 95;
/** 模拟渲染导出的目标长边：画布只有 900 宽，抬到 3400 才像「分享 3400」这一档。 */
const MOCK_EXPORT_LONG_EDGE = 3400;
/** 模拟渲染的 24MP 档目标长边（真机走源分辨率，没有这层重采样）。 */
const MOCK_24MP_LONG_EDGE = 6000;
/** 项目库 preview.jpg 的编码质量（再交给 projectStore 缩到 1600 长边）。 */
const PREVIEW_JPEG_QUALITY = 85;
/** 分享档的长边（引擎 preview 档固定 3400）。 */
const SHARE_LONG_EDGE = 3400;
/** 高像素档的像素上限：24 MP（开关打开时才允许），且绝不超过源图。 */
const HIGH_TARGET_PIXELS = OPEN_PIXELS_HIGH;
/** 源 ≤ 12 MP 时高像素档等于标准档，没有意义：置灰。 */
const HIGH_MIN_SOURCE_PIXELS = 12_000_000;
/** SHOOT 层标称重建耗时（真机 8 MP live 冷渲染 2314.09 ms）。 */
const NOMINAL_REBUILD_MS = 2300;
const MOCK_OPEN_MS = 650;
const MOCK_REBUILD_MS = 1800;
const MOCK_REPRINT_MS = 348;
/** mock 假图的尺寸：reagrade（就地调色）要用同一对数字重建同一张图。 */
const MOCK_WIDTH = 900;
const MOCK_HEIGHT = 600;
/**
 * 分屏/长按对比用的「几何预览」长边上限（v0.43.0）。
 * 对比图只用于肉眼比方向与构图，不需要导出尺寸；1600 已足够，且裁切/旋转都是同步拷贝，
 * 24 MP 直接开会把主线程卡住。
 */
const GEO_PREVIEW_LONG_EDGE = 1600;

function delay(ms: number): Promise<void> {
  return new Promise<void>((resolve) => {
    setTimeout(() => {
      resolve();
    }, ms);
  });
}

/**
 * 模拟帧：横向渐变。参数真的会改变像素，这样"松手后重印"在截图上能看出来
 * （曝光亮暗、M/Y 偏色、预闪抬阴影）。
 *
 * ★ 2026-11-09：删除早期的「对角线」与「8%/12% 琥珀标记线」。它们是调试用的
 *   合成标记，但在模拟器截图里被误认为编辑器多余浮层（照片区不该有任何线，
 *   只保留分屏中线）。重印帧与冷渲染帧的区别改为极轻微的 R+1（肉眼不可见，
 *   但 sha256 不同），仍能满足「证明这是新帧」的验收需求。
 */
function mockFrame(width: number, height: number, params: PrintParams, reprint: boolean): ArrayBuffer {
  const buffer = new ArrayBuffer(width * height * 4);
  const px = new Uint8Array(buffer);
  const exp = params.print_exposure;
  const mShift = params.m_filter_shift;
  const yShift = params.y_filter_shift;
  const pre = params.preflash_exposure;
  for (let y = 0; y < height; y++) {
    const v = y / height;
    const sky = 1 - v;
    for (let x = 0; x < width; x++) {
      const u = x / width;
      let r = (30 + 150 * u * (0.35 + 0.65 * sky)) * exp;
      let g = (34 + 120 * u * (0.30 + 0.70 * sky)) * exp;
      let b = (48 + 90 * u * sky + 60 * sky) * exp;
      r += mShift * 26 + pre * 40;
      g += pre * 34;
      b += yShift * 26 + pre * 40;
      // 重印帧与冷渲染帧保持逐字节不同（R+1，肉眼不可见），不再画标记线。
      if (reprint) {
        r += 1;
      }
      const i = (y * width + x) * 4;
      px[i] = r > 255 ? 255 : r;
      px[i + 1] = g > 255 ? 255 : g;
      px[i + 2] = b > 255 ? 255 : b;
      px[i + 3] = 255;
    }
  }
  return buffer;
}

@ObservedV2
export class EditorVM {
  @Trace engineState: PhaseState = 'pending';
  @Trace engineDetail: string = '等待';
  @Trace resourceState: PhaseState = 'pending';
  @Trace resourceDetail: string = '等待';
  @Trace frameState: PhaseState = 'pending';
  @Trace frameDetail: string = '等待';
  @Trace error: string = '';

  @Trace selectedFilmId: string = NONE_FILM_ID;
  /** 「无」的胶片卡预览直接复用项目源图缩略图，不另开会话渲染。 */
  @Trace sourceThumbPath: string = '';
  @Trace selectedPaperId: string = DEFAULT_PAPER_ID;
  @Trace renderState: RenderState = 'idle';
  /**
   * 连续渲染失败计数（设计文档 ST8 的输入）。
   * 只统计「重建/重印失败」，成功出一帧就清零；`degraded` 一旦为 true 不会自己
   * 变回来 —— 安全模式必须由用户手动重试退出，否则会在坏参数上反复失败。
   */
  @Trace failStreak: number = 0;
  /** 安全模式：≥3 次连续失败后进入。UI 显示常驻标签，并停用光晕/耦合。 */
  @Trace degraded: boolean = false;
  @Trace progressPct: number = 0;
  @Trace lastRenderMs: number = 0;
  @Trace renderError: string = '';
  /** 渲染看门狗（FR-102）：起表时间 / 上一跳的进度 / 每秒 tick 的 interval id。 */
  private watchdogAt: number = 0;
  private watchdogPct: number = -1;
  private watchdogTimer: number = -1;
  /**
   * 「已排期待重建」（v0.34.8 P0-1）：参数/材料入口**同步**置位，`beginRender()` /
   * `endRender()` / `markUnsupported()` 清除。
   *
   * 为什么需要：`测试报告` §7.2 实测——点 chip 之后要过 180 ms 防抖、
   * 再走 `set_params`，到 `runRebuild()` 把 `renderState` 置 `'open'` 时已经过了 0.2–0.4 s；
   * 这一段时间**既不上锁也不提示**，用户再点一下参数就真的改了，与「显影中不许动」冲突。
   * 这个标志把「显影中」的起点从 `renderState = 'open'` 提前到**点击那一刻**。
   *
   * ★ 只给**冷渲染**（SHOOT 层重建）入口用：PRINT 层重印（348 ms）按设计允许边调边看，
   *   不置位。★ 它**不进看门狗**：8 s 计时器只认 `renderState === 'render'`；这里的保险丝是
   *   独立的 `PENDING_REBUILD_FUSE_MS`（4 s），排队期不会把看门狗点火。
   */
  @Trace pendingRebuild: boolean = false;
  private pendingSince: number = 0;
  private pendingTimer: number = -1;
  /**
   * 设备能力事实（v0.34.8 P0-2）：`markUnsupported()` 置位，**只有显式重试成功**
   * （`boot()` 里 `initEngine` 成功那一次）才清。
   *
   * 为什么不能只看 `renderState === 'unsupported'`：模拟器（无 Vulkan）首次进编辑器落
   * `unsupported`，用户一改材料 → `runRebuild` 的 catch → `markFailed()` → `renderState`
   * 变 `failed`，界面就把「当前设备不支持引擎渲染」换成「设备 GPU 精度不达标」。
   * 一次渲染失败不能覆盖设备能力结论（`测试报告` §5 末）。
   */
  @Trace engineUnsupported: boolean = false;

  /**
   * 显影中的**唯一**判据（v0.34.8 P0-1）：排队期 + `open` + `render`。
   * 页面锁 `renderingLocked()` 与画布视觉 `developingOverlay()` 都读它，两者不可能错位。
   */
  get developingNow(): boolean {
    return isDeveloping(this.pendingRebuild, this.renderState);
  }

  /** `unsupported` 的界面判据（P0-2）：设备能力事实，不被后续一次 `failed` 覆盖。
   *  模拟渲染（`mock`）下引擎本来就不参与，不算「本机跑不了」。 */
  get unsupportedNow(): boolean {
    return this.engineUnsupported && !this.mock;
  }

  /**
   * 参数/材料变更入口：登记「已排期待重建」，从点击这一刻起内容区就锁（P0-1）。
   * 每次置位都重置保险丝；保险丝只收标志，不碰 `renderState`（渲染由状态机自己收尾）。
   */
  markPendingRebuild(): void {
    this.pendingRebuild = true;
    // 上一轮留下的 100% 不能带进排队期（否则遮罩会闪一帧「显影中 100%」再掉到 2%）；
    // 真实进度由 `runRebuild()` 从 2% 接管。
    this.progressPct = 0;
    this.pendingSince = Date.now();
    if (this.pendingTimer >= 0) clearTimeout(this.pendingTimer);
    this.pendingTimer = setTimeout(() => {
      this.pendingTimer = -1;
      if (!this.pendingRebuild) return;
      LogService.append(this.logPath, 'render',
        `pending fuse: clear after ${Date.now() - this.pendingSince} ms state=${this.renderState}`);
      this.pendingRebuild = false;
    }, PENDING_REBUILD_FUSE_MS);
  }

  /** 收起「已排期待重建」（`beginRender` / `endRender` / `markUnsupported` 都会调）。 */
  private clearPendingRebuild(): void {
    this.pendingRebuild = false;
    if (this.pendingTimer >= 0) {
      clearTimeout(this.pendingTimer);
      this.pendingTimer = -1;
    }
  }

  /** 记一次渲染失败并推进安全模式计数。所有「渲染失败」都要走这里（内部再走 endRender）。 */
  private markFailed(): void {
    // v0.34.8 P0-2：设备根本没有可用引擎（无 Vulkan）时，这一下**不是**参数/这张图的失败。
    // 保留 `unsupported` 结论（界面仍显示「当前设备不支持引擎渲染」），也不推进安全模式计数——
    // 否则改三次材料就会额外多出一条「连续 3 次渲染失败，已进入安全模式」。
    if (this.engineUnsupported) {
      this.clearPendingRebuild();
      this.endRender('unsupported');
      LogService.append(this.logPath, 'render', 'failed while engine unsupported -> keep unsupported');
      return;
    }
    this.endRender('failed');
    this.failStreak++;
    // 重试上限：`retryAllowed` 数到 RETRY_CAP（3）就不再自动重试，转人工安全模式。
    if (!retryAllowed(this.failStreak) && !this.degraded) {
      this.degraded = true;
      this.notice = `连续 ${RETRY_CAP} 次渲染失败，已进入安全模式（不再自动重试）`;
    }
  }

  /**
   * 唯一的「进入 render 态」入口（FR-102）。
   *
   * 为什么必须收成一个口子：改前有若干个 `this.renderState = 'render'` 散在各处，
   * 每个都靠调用方自己记得收尾；模拟器上引擎初始化失败/openSession 抛错时没人收尾，
   * 页面就永久停在 `'render'`，而 `pages/S2Editor` 的显影锁判据正是它。
   *
   * 引擎不可用（`engineState !== 'done'` 且没开模拟渲染）→ 直接落 `unsupported`，
   * 绝不上锁；返回 false 让调用方早退（不 await、不发布帧）。
   */
  beginRender(): boolean {
    if (!canEnterRender(this.engineState === 'done', this.mock)) {
      this.markUnsupported();
      return false;
    }
    // 真正开始渲染了：排队期的锁由 `renderState` 接手（P0-1）。
    this.clearPendingRebuild();
    this.renderState = 'render';
    this.armWatchdog();
    return true;
  }

  /**
   * 唯一的「离开 render/reprint 态」入口（FR-102）。
   * 落点由 `model/renderLifecycle#endStateFor` 决定，**不可能**再返回 render，
   * 所以「失败必解锁」是结构性的，而不是每个 catch 各自记得写一句。
   */
  endRender(reason: RenderEndReason): void {
    this.stopWatchdog();
    this.clearPendingRebuild();
    const next = endStateFor(reason, this.pixmap !== null);
    this.renderState = next as RenderState;
    if (reason !== 'full') this.stopCreep();
    // BUG-B：渲染成功 = 上一次失败已经过去，失败提示不能再挂在副标题上。
    if (reason === 'full') this.clearFailNotice();
    LogService.append(this.logPath, 'render', `end ${reason} -> ${next}`);
    // v0.43.0：几何预览在显影期挂起，收尾时再补建——此时右侧已是新帧，左右同几何。
    this.flushGeoSource();
  }

  /**
   * 本机跑不了引擎（`initEngine` 失败：缺 Vulkan / 驱动不兼容 / 精度探针失败）。
   * 这是**明确态**，不是「显影中」也不是「显影失败」——照片区显示说明 + 重试/模拟渲染入口。
   */
  markUnsupported(): void {
    this.stopCreep();
    this.stopWatchdog();
    this.clearPendingRebuild();
    // v0.34.8 P0-2：设备能力只在这里置位，且只在**翻转**时写一行日志（重试失败不会刷屏）。
    if (!this.engineUnsupported) {
      this.engineUnsupported = true;
      LogService.append(this.logPath, 'render',
        `engine unsupported: ${this.engineDetail.length > 0 ? this.engineDetail : 'no engine'}`);
    }
    this.renderState = endStateFor('unsupported', this.pixmap !== null) as RenderState;
    this.progressPct = 0;
    this.frameState = 'blocked';
    this.frameDetail = '引擎不可用';
  }

  /**
   * 看门狗上表：`renderState === 'render'` 期间每秒检查一次 `progressPct` 是否还在动。
   * 连续 `RENDER_WATCHDOG_MS`（8 s）没有变化 → 判超时、自动落 failed 并解锁。
   * 有进度（creep 每 140 ms 一跳也算）就续期，长任务不会被误杀。
   */
  private armWatchdog(): void {
    this.stopWatchdog();
    this.watchdogAt = Date.now();
    this.watchdogPct = this.progressPct;
    this.watchdogTimer = setInterval(() => {
      // 已经被别的路径收尾（成功/失败/取消）→ 直接停表，不再开火。
      if (this.renderState !== 'render') { this.stopWatchdog(); return; }
      const now = Date.now();
      if (this.progressPct !== this.watchdogPct) {
        this.watchdogPct = this.progressPct;
        this.watchdogAt = now;
        return;
      }
      if (!watchdogExpired(this.watchdogAt, now)) return;
      const idleMs = now - this.watchdogAt;
      this.stopWatchdog();
      this.renderError = '显影超时，已解锁';
      this.notice = '显影超时，已解锁';
      this.frameState = 'failed';
      this.frameDetail = this.renderError;
      LogService.append(this.logPath, 'render', `watchdog timeout idle=${idleMs} ms`);
      this.markFailed();
    }, 1000);
  }

  private stopWatchdog(): void {
    if (this.watchdogTimer >= 0) {
      clearInterval(this.watchdogTimer);
      this.watchdogTimer = -1;
    }
    this.watchdogAt = 0;
    this.watchdogPct = -1;
  }

  /** 成功出一帧：清零失败计数（安全模式仍由用户手动退出）。 */
  private markRendered(): void {
    this.failStreak = 0;
  }

  /** 安全模式下手动重试：清计数、退出安全模式，然后重建一次。 */
  retryFromDegraded(): void {
    if (!this.degraded) return;
    this.degraded = false;
    this.failStreak = 0;
    this.notice = '已退出安全模式，重新显影';
    // v0.55.0 遗留项 6a：这句是「过程提示」，生命周期与失败提示相同——下一帧成功 /
    // 换项目 / 离开编辑器时由 `clearFailNotice()` 收走。改前它只是普通 notice，没有任何
    // 路径会清它：重试成功后状态行一直挂着「重新显影」，且压住「正在重建负片 · N%」之后的读数。
    // 重试再失败时 `fail()` 会覆盖它（与失败提示同一槽位），不会出现两句叠加。
    this.failNotice = this.notice;
    // 去重窗口重来：重试若再失败是一次新的失败，必须播报（否则同 key 8 s 内会被吞，状态行停在「重新显影」）。
    this.lastFailKey = '';
    this.lastFailAt = 0;
    this.rebuildShoot();
  }

  /** 自动配对/不可选之类的一次性提示，抽屉与读数条都会显示。 */
  @Trace notice: string = '';

  @Trace width: number = 0;
  @Trace height: number = 0;
  /**
   * v0.55.0 / N1：当前这一帧成片里「画面区」的位置（归一化到成片画布）。
   * null = 边框关着 / 引擎没给 ⇒ 对比视图按整幅对齐（与 v0.54 完全一样）。
   * 与 `pixmap` 同一刻更新（都在渲染回包那一步），所以不会出现「新帧配旧矩形」。
   * 调色快路径（regrade）不动画布，沿用上一帧的值。
   */
  @Trace pictureRect: PictureRect | null = null;
  @Trace elapsedMs: number = 0;
  @Trace totalBytes: number = 0;
  @Trace logPath: string = '';
  @Trace frameReady: boolean = false;
  /** 当前负片来源：内置样张 / 用户照片。「换一张照片」右侧标签读它。 */
  @Trace imageLabel: string = '内置样张';
  /** 进引擎前那张负片的实际尺寸（不是画布尺寸）：样张 1600×1067，照片看画幅。 */
  @Trace imageWidth: number = 0;
  @Trace imageHeight: number = 0;
  /** 本次导入是否被像素预算缩小，以及生效的预算（读数行小字用）。 */
  @Trace imageDownscaled: boolean = false;
  @Trace imageBudgetPixels: number = 0;
  /**
   * 当前负片的内部缓冲位深（8 / 16）。16 表示这份负片来自 16bit TIFF，引擎吃到的是
   * native 里那份 0..1 线性 float 缓冲（不是 RGBA8）。徽标与「关于」页读它。
   */
  @Trace imageBits: number = 8;
  /**
   * G9：当前负片是否由 LibRaw 解出。只有 true 时前期 › 光学 才出现「白平衡 / 色调」。
   * 老 RAW 项目在打开时由 `prepareTiff` 的按内容回退补齐（prepared.rawSource）。
   */
  @Trace rawSource: boolean = false;
  /** G9：RAW 解码白平衡（temp=0 = 沿用相机白平衡）。改它要重解码，不是引擎参数。 */
  @Trace rawWbTemp: number = 0;
  @Trace rawWbTint: number = 0;
  /** 像素图不是响应式数据：换帧时自增它来驱动画布重绘。 */
  @Trace frameVersion: number = 0;

  // 印相层四个参数（引擎单位）。拖动中这些值就是显示值，松手才提交。
  @Trace exposure: number = 1.0;
  @Trace mFilter: number = 0;
  @Trace yFilter: number = 0;
  @Trace preflash: number = 0;
  /** 局部对比（PRINT 层）：开关 + 三条量。改它只需要重印，不用重建负片。 */
  @Trace cmActive: boolean = false;
  @Trace cmHighlights: number = 0;
  @Trace cmShadows: number = 0;
  @Trace cmCore: number = 1.0;
  // 局部对比的作用半径（引擎单位 = 占画面宽度比例，量纲 1）。默认 0.03 与引擎 kFields 一致。
  @Trace cmScale: number = 0.03;
  // 印相层第二组（v0.34.0）：眩光乘子 / 扫描虚化 / 白点校正 / 黑点校正。
  // 四个默认值都等于引擎结构体默认值（1 / 0 / false / false），多发的键不改像素。
  @Trace glareAmount: number = 1.0;
  @Trace scanBlur: number = 0;
  @Trace scanWhite: boolean = false;
  @Trace scanBlack: boolean = false;
  // v0.48.0 / Sprint C1-f：滤镜中性值 / 放大机光源 / 眩光总开关。
  @Trace cNeutral: number = 0;
  @Trace mNeutral: number = 65;
  @Trace yNeutral: number = 55;
  /** v0.54.0 审计 A6：用户手动调过中性滤镜（否则跟随引擎按相纸查表的值）。 */
  private neutralManual: boolean = false;
  @Trace illuminant: string = 'TH-KG3';
  @Trace glareActive: boolean = true;
  /** 有未提交/未重印的参数：画布右上角显示待处理标记，但不动画布。 */
  @Trace dirty: boolean = false;
  @Trace sessionOpen: boolean = false;
  @Trace reprintMs: number = 0;
  @Trace autoExposureOn: boolean = false;

  // -------------------------------------------------------------------------
  // FR-14 场景宽容度（M4）：一键测量的三份状态
  // -------------------------------------------------------------------------
  /** 测量进行中：一次 `spk_scene_latitude` 最长 600 ms，连点会排出一串重建。 */
  @Trace latitudeBusy: boolean = false;
  /** 测过一次且还没撤销：按钮改读「撤销测量」。 */
  @Trace latitudeMeasured: boolean = false;
  /**
   * 引擎里当前的那份"解算键"（norm / 两个 knee / max_lift）的 delta 文本。
   * 为什么需要它：`ShootParams` 只装界面能编辑的四个键，knee 是引擎解出来的、没有滑杆；
   * 但它必须和 room 一起发——只发 room 会让引擎用旧 knee 跑。新会话从引擎默认值开始，
   * 所以初值就写死成默认那一份（`src/core/params.hpp:298-314`）。
   */
  private latitudeCurve: string = LATITUDE_DEFAULT_CURVE_DELTA;
  /** 下一次 SHOOT 提交要额外带上的解算键；发完就清空（避免每次动滑杆都重发一遍）。 */
  private latitudeCurvePending: string = '';
  /** 测量前的界面值 + 解算键：「撤销测量」就靠这两份快照原样写回去。 */
  private latitudePrevShoot: ShootParams | null = null;
  private latitudePrevCurve: string = LATITUDE_DEFAULT_CURVE_DELTA;

  /** 撤销栈的可观察视图（真正的快照在普通数组里）。 */
  @Trace undoCount: number = 0;
  @Trace redoCount: number = 0;
  @Trace undoLayer: UndoLayer | '' = '';

  // 前期层八个参数（引擎单位）。改任一字段都要重建负片；整份替换才会触发 UI。
  @Trace shoot: ShootParams = defaultShoot();

  /**
   * 局部调整（LOCAL 层，v0.49.x）：一个对象装 8 个引擎键。
   * 与 `shoot` 同一个重建链路，但单独一个撤销层（'local'）；关闭时零开销。
   */
  @Trace localAdjust: LocalAdjustParams = NEUTRAL_LOCAL_ADJUST;

  // 边框 / 日期背印（v0.7.0，实验性）。同样是 SHOOT 层：改任一键都重建负片。
  @Trace frame: FrameParams = NEUTRAL_FRAME;

  /**
   * 调色层 6 滑杆（v0.35.0，FR-104）。全部中性时整段短路，输出与不开调色逐字节相同。
   * ★ 为什么不是 6 个 @Trace 数字（像印相那样）：这 6 支是**同一个提交单元**，
   *   分字段存就要在七处列表里各同步一遍；一份 GradeParams 只有一个引用要走。
   */
  @Trace grade: GradeParams = NEUTRAL_GRADE;
  /**
   * LGG 三色轮（v0.38.0 / Sprint B2-1）。与 `grade` 同一个提交单元、同一个撤销层（'grade'）：
   * 一次松手可能同时改了六杆与 LGG，撤销就该整组回退。
   */
  @Trace lgg: LggParams = neutralLgg();
  /**
   * 曲线（v0.39.0 / Sprint B2-2）：拖动中只改这个字段（本地草稿），松手 `commitCurve()`
   * 走同一条 80 ms 防抖 → `regradeLive('grade')`，与六支/LGG 完全同一个提交单元。
   * 中性（四条都是 y = x）时 native 走旧字节路径，A1 不受影响。
   */
  @Trace curves: CurvesParams = neutralCurves();
  /**
   * HSL 八带（v0.41.0 / Sprint B2-3）。拖动中只改这个字段，松手才 `commitGrade()`
   * → `regradeLive('grade')`，与六支 / LGG / 曲线完全同一个提交单元。
   * 24 个数全 0 时 native 的 `do_hsl=false` 整段跳过，与 v0.39.1 逐字节相同（A1）。
   */
  @Trace hsl: HslParams = neutralHsl();
  /**
   * 几何层（v0.35.4 / FR-107）：旋转 / 镜像 / 裁切，映射到引擎八条 `io.geometry.*`（全 SHOOT 层）。
   * ★ 交互契约是**松手提交**（设计文档 §7.2）：拖动中只改这个字段，松手才 `commitGeometry()`
   *   进 debounce → 一次 `set_params` → 一次重建。中性时一个几何键都不发（A4）。
   */
  @Trace geometry: GeometryParams = NEUTRAL_GEOMETRY;
  /**
   * 引擎能力探测：`capabilities.unsupported_features` 里有 `overscan` / `date_imprint`
   * 时为 false，两组控件完全不渲染，S6 显示一行灰字。未知（老引擎不报）按支持处理。
   */
  @Trace frameSupported: boolean = true;

  /** 模拟渲染：模拟器上没有引擎，用它跑通成功路径。仅调试。 */
  @Trace mock: boolean = false;
  @Trace mockReady: boolean = false;

  // M3 导出。状态放在 VM 里而不是面板里：导出中可以离开本 Tab，回来还要看到进度。
  @Trace exportState: ExportState = 'idle';
  @Trace exportPct: number = 0;
  @Trace exportName: string = '';
  /** 图库 uri（图库路径）或 filesDir 路径（兜底）。面板不再把它当文案展示。 */
  @Trace exportPath: string = '';
  /** `gallery` / `gallery+file` / `filesDir`：决定成功提示写「已保存到相册」还是文件路径。 */
  @Trace exportVia: string = '';
  /**
   * 当前会话打开时用的输入色域。导出的 ICC 必须跟它一致，不能重读设置
   * （用户可能在会话打开后改了设置，那会让标签与像素不符）。
   */
  private sessionSpace: string = 'sRGB';
  /**
   * 用户在设置页选的输入色域（v0.28.0）。**不是** `sessionSpace`：后者是当前会话真正用的，
   * 切档到重建完成之间两者会不一致，界面要能分别看到。
   */
  @Trace inputSpace: string = 'sRGB';
  /** 设置页切档时自增的版本号（`AppStorage.inputSpaceRev` 的镜像，日志/调试用）。 */
  @Trace inputSpaceRev: number = 0;
  @Trace exportBytes: number = 0;
  @Trace exportMs: number = 0;
  @Trace exportError: string = '';
  /**
   * F4：DI 回退原因。`via==='filesDir'` 时是相册保存失败的原文（`code=… message`），
   * 页面 toast 必须把它和实际落点一起说出来——「静默回退」等于用户以为没导出。
   */
  @Trace exportFallback: string = '';
  /** 可分享 uri：导出成功时由 exportService 交回（图库 uri 或 filesDir 的 file uri）。 */
  @Trace shareUri: string = '';
  /** 分享标题（= 导出文件名），系统分享面板上显示。 */
  @Trace shareName: string = '';
  /** 设置页「允许 24MP 导出」，默认关；S6 写了 AppStorage 后同步到这里才可观察。 */
  @Trace allow24mp: boolean = false;
  /** 设置页「导出时生成参数卡」，默认关；关掉后导出不产生任何额外文件。 */
  @Trace cardEnabled: boolean = false;
  /** 当前项目 id；空串 = 没有绑定项目库（例如启动页直接进来的旧路径）。 */
  @Trace projectId: string = '';

  private context: common.UIAbilityContext | null = null;

  private pixmap: image.PixelMap | null = null;
  private prepared: PreparedImage | null = null;
  /** 原图（未过引擎）：导入/样张解码时只生成一次，换胶片/相纸/调参都不重算。 */
  private originalPixmap: image.PixelMap | null = null;
  private originalReady: boolean = false;
  /**
   * v0.43.0：已套用当前几何（裁切 → 90° 步进 → 镜像）的源图，分屏左侧与长按对比用它。
   * 与 `originalPixmap`（未变换的源图）并存：几何中性时两者画面相同，非中性时只有它能和
   * 右侧成片同方向。`geoSourceKey` = 源图尺寸 + 几何八项的指纹，避免重复重建。
   */
  private geoSourcePixmap: image.PixelMap | null = null;
  private geoSourceKey: string = '';
  private geoSourceSeq: number = 0;
  private geoSourceBusy: boolean = false;
  private geoSourcePending: boolean = false;
  /** 几何预览帧版本：组件靠它刷新对比图层（换对象不会自动触发 V2 的 @Monitor）。 */
  @Trace geoSourceVersion: number = 0;
  /** 原图帧版本：组件靠它刷新对比图层（对象引用变化触发不了条件渲染）。 */
  @Trace originalVersion: number = 0;
  /** 直方图数据：成片 PixelMap 采样（每 4 像素取 1，亮度 + RGB 三通道，各 64 bin）。 */
  @Trace histoVersion: number = 0;
  @Trace histoMax: number = 0;
  private histoR: Uint16Array = new Uint16Array(HISTO_BINS);
  private histoG: Uint16Array = new Uint16Array(HISTO_BINS);
  private histoB: Uint16Array = new Uint16Array(HISTO_BINS);
  private histoBuf: ArrayBuffer | null = null;
  private histoW: number = 0;
  private histoH: number = 0;
  private histoTimer: number = -1;
  private histoJob: number = 0;
  private jobSeq: number = 0;
  /**
   * 重建请求的 epoch：每次换片 / 换参数 / 换画幅都自增，**只有最新一次允许真正出片**。
   * 为什么不能只靠 `jobSeq`：job 号只管「这次任务还算不算数」，而快速连点 A→B→A 时
   * 中间那次（B）会带着有效的 job 一路走到 `renderSession`，把 2.3 s 白烧掉。
   * epoch 是「用户最后想要的那张」的令牌，中途超车的一律跳过出片。
   */
  private rebuildEpoch: number = 0;
  /** 重建单飞标记：同一时刻只允许一条链碰引擎会话（避免并发 close/open 互相关掉对方）。 */
  private rebuildInFlight: boolean = false;
  /** 当前这条单飞链的编号：`finally` 只在**真正的链尾**收闸（v0.34.1 M1）。 */
  private rebuildChain: number = 0;
  /** 链在跑期间又来了更新请求：由链尾补跑一次（不排队、不并发）。 */
  private rebuildPending: boolean = false;
  /** 被合并掉的那次请求的任务号（页面级打开的 job 要沿用，不能换成新 job）。 */
  private rebuildPendingJob: number = 0;
  /**
   * 在飞的 native 渲染（`latent.render` 全程持 `cpp/napi_init.cpp` 的 `g_mu`）。
   * 离场时 `closeSession` 也要拿同一把锁 → 必须排在它后面，否则 UI 静默等 1–2 s（v0.34.1 M3）。
   */
  private inflightRender: Promise<RenderReport> | null = null;
  /** 当前会话是按哪套「开图条件」开的（胶片|相纸|色域|画幅裁切），A→B→A 时靠它跳过白渲。 */
  private sessionSignature: string = '';
  /**
   * v0.47.6：会话打开时喂进去的那份 `prepared`（对象引用）。
   * 只有它没换（同一张负片、同一画幅裁切、同一位深）且输入色域没变时，重建才可以
   * 只发 `set_params` 再渲染，不必 close/open（省掉 trim_pool 后的首帧 ~300 ms）。
   */
  private sessionPrepared: PreparedImage | null = null;
  /** 后台/被遮住时取消了在飞重建：回前台要按当前参数补渲一次。 */
  private resumeAfterHide: boolean = false;
  /** 失败文案去重（同一句在窗口内只播一次）。 */
  private lastFailKey: string = '';
  /**
   * `fail()` 写进 `notice` 的那一句（BUG-B），以及 `retryFromDegraded()` 的「已退出安全模式」
   * 过程提示（v0.55.0 6a）。只有它们算「一次性提示」：下一次渲染成功 / 换项目 /
   * 离开编辑器时清掉；别的来源写的 notice（换片说明、测量结果…）不归这里管，不会被误清。
   */
  private failNotice: string = '';
  private lastFailAt: number = 0;
  /** 内存回归量：每次出片比较引擎 `total_bytes`，基线是本次打开的第一帧。 */
  private memBaselineBytes: number = 0;
  /**
   * v0.54.1 / B5：基线记在哪个长边上。快帧只有 800 长边，池子按它分配；紧接着的 1600
   * 正式帧合法地再涨一百多 MB。基线跟着长边上移，泄漏盯梢才不会把正常增长报成超预算；
   * 反过来，晚到的小帧报告也不许把基线改小（那是同一次打开里的旧数据）。
   */
  private memBaseEdge: number = 0;
  @Trace memPeakBytes: number = 0;
  @Trace memGrowthBytes: number = 0;
  @Trace rebuildCount: number = 0;
  private creepTimer: number = -1;
  private creepCap: number = 0;
  /**
   * v0.54.0 / B1：渲染期的**真进度**轮询器。
   * 与 creep 的分工：creep 只覆盖「引擎还没开始干活」的 open/convert 段（那段无法测量，
   * 只能按时间爬）；一旦 `renderSession` 在飞，就切到这个 150 ms 的轮询，
   * 读数来自 `spk_progress`，所以「前面慢后面一下跳满」消失。
   */
  private realProgressTimer: number = -1;
  /** v0.54.0 / B1：上一帧的实测渲染时长（毫秒，进程内 EMA，跨项目共用）。 */
  private static lastRenderMs: number = 0;
  /** B5：本会话还没出过快帧。新会话打开时置 true，用过一次就置 false。 */
  private quickFramePending: boolean = true;
  /** 还没测过任何一帧时的分母：真机冷首帧 2.3 s + 13% 余量。 */
  private static readonly DEFAULT_RENDER_MS: number = 2600;
  private commitTimer: number = -1;
  private shootTimer: number = -1;
  private localTimer: number = -1;
  private recipeTimer: number = -1;
  /** v0.54.0 / #51：草稿 `draft.json` 防抖定时器与上一次写下的内容（相同就不重写）。 */
  private draftTimer: number = -1;
  private lastDraftJson: string = '';
  private recipeStore: ProjectStore | null = null;
  /** 当前项目的源图拍摄参数（recipe.json 的 `sourceExif`）；老项目为 null。 */
  private sourceExif: SourceExif | null = null;
  /** 当前项目记录的原始图库 uri；仅作回落读取用。 */
  private sourceUri: string = '';

  private token: string = '';
  private exportTimer: number = -1;
  private exportSeq: number = 0;
  /**
   * v0.57.1：在途导出锁。`cancelExport()` 只把 UI 状态置 canceled，native 渲染仍在跑；
   * 这个锁跟的是「任务真正 settle」，期间其它导出/分享入口必须被拒，避免抢同一引擎会话。
   */
  private inflightJob: number = -1;
  private jobInFlight: boolean = false;
  /**
   * M2：按需分享（prepareShareJpeg）自己的繁忙标志。
   * 它在 rebuildShoot/flushPendingEdits 期间不占有 `exportState`，若不另设标志，
   * 用户点「保存到相册」会并发走 renderExportPixels 抢同一个引擎会话。
   */
  private prepShareBusy: boolean = false;
  /**
   * MA-1：参数提交后让缓存的分享 uri 失效。
   * M1 把按需生成的 uri 回填到 `shareUri` 后，若提交路径不清它，
   * `shouldPrepareShare()` 会一直返回 false，分享发出的是改参数前的旧 JPEG。
   * 只清 uri/name，不动导出结果（面板主按钮仍显示上一次导出）。
   */
  private invalidateShare(reason: string): void {
    if (!shouldInvalidateShare(this.shareUri, this.shareName)) return;
    this.shareUri = '';
    this.shareName = '';
    LogService.append(this.logPath, 'share', `share: invalidated reason=${reason}`);
  }
  /** 本会话里 live 档是否已有负片——决定能不能走 spk_reprint。 */
  private liveReady: boolean = false;
  private committedPrint: PrintParams = NEUTRAL_PRINT;
  /**
   * 引擎里已提交的前期参数。必须 `@Trace`：`pendingShoot` 是 `shoot` 与它的比较，页面状态行
   * （S2Editor.slotStatusText）读到 `pendingShoot === true` 就提前 return，那一次求值的依赖只有
   * `shoot`。重置 / 撤销先改 `shoot`（提示出现），重建完再回写这里——不追踪的话回写不触发重算，
   * 「参数已改 · 松手后重建负片」会一直挂到切页签（真机 obs-2）。只在提交点整份换引用
   * （3 处），不逐键写，不会带来额外重渲染。
   */
  @Trace private committedShoot: ShootParams = defaultShoot();
  /** 引擎里当前已提交的局部调整（关闭时 delta 判断用）。 */
  private committedLocalAdjust: LocalAdjustParams = NEUTRAL_LOCAL_ADJUST;
  private committedFrame: FrameParams = NEUTRAL_FRAME;
  /** 上次看到的「胶片边框与日期背印」设置；null = 还没读过（首读只记录，不触发提交）。 */
  private lastFrameSetting: boolean | null = null;
  /** committedFrame 下发给引擎时用的开关值（frameDeltaOrEmpty 按它还原「引擎里实际是什么」）。 */
  private committedFrameOn: boolean = true;
  private frameTimer: number = -1;
  /** 裁之前那份 prepared：关边框/撤销时原样还回去，不必重新解码。 */
  private uncroppedPrepared: PreparedImage | null = null;
  /** 当前 prepared 是为哪个画幅裁的；空串 = 没裁过。 */
  private cropFormat: string = '';
  /** 当前 prepared 是否已经拼成 135 半格双帧（37:24）。 */
  private cropPair: boolean = false;
  /**
   * v0.55.0 borderfix：单窗片门取景是否已经烘进 `prepared`（见 `prepareBorderFrame()`）。
   * true 时发给引擎的裁切是满幅（`sessionGeometry()`），用户裁切留在 `geometry` 里不动。
   */
  private gateBaked: boolean = false;
  /**
   * v0.55.0 leftover / 项 3：本项目的「16bit 旧片门裁切」迁移标记（`Recipe.gateCropMigrated`）。
   * undefined = 还没做过；有值 = 做过（清没清都算），不再识别。随 `currentRecipe()` 落盘。
   */
  private gateCropMigrated: number | undefined = undefined;
  /** 烘进去的那块取景的指纹（`planGateFrame().key`）：相同就不换图、不重开会话。 */
  private gateKey: string = '';
  /** 烘进去的那块取景在未裁源图显示帧里的位置（裁切页在它之内继续裁）。 */
  private gateDisplay: CropRect = { x: 0, y: 0, w: 1, h: 1 };
  private committedPaperId: string = DEFAULT_PAPER_ID;
  /**
   * 引擎里当前已提交的 `io.source_direct`。引擎默认 false；`syncParams` / 印相 delta /
   * 前期 delta 成功后回写。只在值变化时发键，否则每次印相拖动都会触发一次 pipeline 重建。
   */
  private committedSourceDirect: boolean = false;
  /**
   * 会话里引擎**实际**在用的 film_stock（引擎侧 id：无胶片模式下是 DEFAULT_FILM_ID）。
   * 空串 = 没有会话。v0.54.0 / A2：快路径靠它判断要不要把 `film_stock` 带进 set_params。
   */
  private committedFilmId: string = '';
  private committedGrade: GradeParams = NEUTRAL_GRADE;
  private committedLgg: LggParams = neutralLgg();
  private committedCurves: CurvesParams = neutralCurves();
  private committedHsl: HslParams = neutralHsl();
  private committedGeometry: GeometryParams = NEUTRAL_GEOMETRY;
  private geometryTimer: number = -1;
  private gradeTimer: number = -1;
  private gradePending: Snapshot | null = null;
  private pendingSnapshot: Snapshot | null = null;
  private undoStack: HistoryEntry[] = [];
  private redoStack: HistoryEntry[] = [];
  /**
   * 引擎里当前已提交的宽容度曲线；空串 = 没有会话 / 还没同步过。
   * `canSkipRebuild()` 用它判断「撤销 / 重置只改了曲线」时不能跳过重建。
   */
  private committedLatitudeCurve: string = '';
  /**
   * 下一次 `syncParams()` 强制带上 `print_stock`，让引擎 `digest()` 按表重算 C/M/Y 中性滤镜
   * （engine.cpp：只有 stock_change 才重跑 digest）。只由「重置」置位，同步后清零。
   */
  private neutralRedigest: boolean = false;
  /** `prepared` 每换一份就 +1：几何对比图的缓存键带上它（同尺寸的两份裁切图也必须重建）。 */
  private preparedGen: number = 0;

  getPixelMap(): image.PixelMap | null {
    return this.pixmap;
  }

  /** 原图帧（未过引擎），对比模式用。没有返回 null。 */
  getOriginalPixelMap(): image.PixelMap | null {
    return this.originalPixmap;
  }

  /**
   * 对比基准（v0.43.0）：**已经套用当前几何**的源图。
   * 分屏左窗、长按看原图、分屏缩略图带都读这里；缓存还没建好时先退回未变换原图，
   * 保证首帧不会空白（下一次 `geoSourceVersion` 变化就会换成几何版）。
   */
  getGeoSourcePixelMap(): image.PixelMap | null {
    return this.geoSourcePixmap !== null ? this.geoSourcePixmap : this.originalPixmap;
  }

  /** 直方图三通道（各 HISTO_BINS 个 bin）。先看 histoVersion 判断是否已算完。 */
  getHistoR(): Uint16Array {
    return this.histoR;
  }

  getHistoG(): Uint16Array {
    return this.histoG;
  }

  getHistoB(): Uint16Array {
    return this.histoB;
  }

  /** 直方图 bin 数（画布按它切列）。 */
  get histoBins(): number {
    return HISTO_BINS;
  }

  get film(): FilmStock {
    return findFilm(this.selectedFilmId) ?? MVP_FILMS[0];
  }

  /** v0.47：当前是否「无胶片」（旁路负片成像，保留暗房与边框）。 */
  get noFilm(): boolean {
    return isNoFilm(this.film);
  }

  /** 发给引擎的 film_stock：引擎仍要一个真实 profile，旁路由 `film_bypass` 表达。 */
  private engineFilmId(): string {
    return this.noFilm ? DEFAULT_FILM_ID : this.selectedFilmId;
  }

  /**
   * 当前照片的已解码 RGBA（只读）：胶片行预览用它开第二个小会话。
   * 返回的是 VM 自己还在用的那份，调用方不得修改或 release。
   */
  getPrepared(): PreparedImage | null {
    return this.prepared;
  }

  /**
   * 预览/导出用的源图：边框裁切与 135 半格拼版只服务主会话，
   * 胶片/边框/相纸卡片必须拿未加工的这张，否则会看到「被拼成两格的照片」或二次拼版。
   */
  getPreviewPrepared(): PreparedImage | null {
    return this.uncroppedPrepared !== null ? this.uncroppedPrepared : this.prepared;
  }

  get paper(): PaperStock {
    return findPaper(this.selectedPaperId) ?? MVP_PAPERS[0];
  }

  /** 顶栏标题："Portra 400 · 135"。 */
  get filmTitle(): string {
    return this.noFilm ? this.film.name : `${this.film.name} · 135`;
  }

  /** 抽屉副行："当前 Portra 400 · 实测 · 135"。 */
  get currentLine(): string {
    return this.noFilm ? `当前 ${this.film.name} · 不使用胶片成像` :
      `当前 ${this.film.name} · ${strengthLabel(this.film.strength)} · 135`;
  }

  /** 重建中：画布降透明度。重印不算 busy——重印时旧图必须原样留着。 */
  get busy(): boolean {
    return this.renderState === 'open' || this.renderState === 'render';
  }

  /** 待处理标记：拖动中或重印中。 */
  get pendingMark(): boolean {
    return this.dirty || this.renderState === 'reprint';
  }

  /** SHOOT 层有未提交（或正在重建）的改动：提示文案与"重印"区分开。 */
  get pendingShoot(): boolean {
    return !sameShoot(this.shoot, this.committedShoot);
  }

  /**
   * 会话/负片的真实尺寸（源图，不是画布）：导出档位文案与 24MP 判定都读它。
   * mock 没有负片，退回画布尺寸（900×600），档位文案跟着画布走。
   */
  get sourceWidth(): number {
    return this.imageWidth > 0 ? this.imageWidth : this.width;
  }

  get sourceHeight(): number {
    return this.imageHeight > 0 ? this.imageHeight : this.height;
  }

  get sourcePixels(): number {
    return this.sourceWidth * this.sourceHeight;
  }

  /** 源图 MP（一位小数），档位副行用。 */
  get sourceMp(): number {
    return this.sourcePixels / 1_000_000;
  }

  /** 高像素档的目标像素：min(源像素, 24 MP)——不超过源图，所以不存在放大重采样。 */
  get highPixels(): number {
    return Math.min(this.sourcePixels, HIGH_TARGET_PIXELS);
  }

  get highMp(): number {
    return this.highPixels / 1_000_000;
  }

  /** 源 ≤ 12 MP 时高像素档没有意义（等于标准档）：置灰并写「源图仅 N MP」。 */
  get highAvailable(): boolean {
    return this.sourcePixels > HIGH_MIN_SOURCE_PIXELS;
  }

  /** 分享档的实际长边：引擎 preview 档只降不升，源比 3400 小时出的就是源尺寸（真机实测）。 */
  get shareLongEdge(): number {
    const longEdge = Math.max(this.sourceWidth, this.sourceHeight);
    return longEdge > 0 ? Math.min(longEdge, SHARE_LONG_EDGE) : SHARE_LONG_EDGE;
  }

  /** 长边 = longEdge 时的另一边（按源画幅、向上取偶），档位文案用。 */
  dimsForLongEdge(longEdge: number): string {
    const w = this.sourceWidth;
    const h = this.sourceHeight;
    if (w <= 0 || h <= 0) return `${longEdge}×${longEdge}`;
    const longSide = evenUp(longEdge);
    const shortSide = evenUp((longEdge * Math.min(w, h)) / Math.max(w, h));
    return w >= h ? `${longSide}×${shortSide}` : `${shortSide}×${longSide}`;
  }

  /** 分享档（长边 min(源, 3400)）的像素数，预估内存/耗时用。 */
  get sharePixels(): number {
    const w = this.sourceWidth;
    const h = this.sourceHeight;
    const longEdge = this.shareLongEdge;
    if (w <= 0 || h <= 0) return longEdge * longEdge;
    return longEdge * evenUp((longEdge * Math.min(w, h)) / Math.max(w, h));
  }

  /** 面板右上角与页脚的"重印 348 ms"。 */
  get reprintLabel(): string {
    const ms = this.reprintMs > 0 ? this.reprintMs : MOCK_REPRINT_MS;
    return `重印 ${Math.round(ms)} ms`;
  }

  /** 前期面板右上角：空闲时是标称的 2.3 s，重建中换成进度。 */
  get rebuildLabel(): string {
    if (this.renderState === 'render') return `重建 ${Math.round(this.progressPct)}%`;
    return `重建 ${(NOMINAL_REBUILD_MS / 1000).toFixed(1)} s`;
  }

  get undoHint(): string {
    if (this.undoLayer === '') return '撤销';
    return this.undoLayer === 'shoot' || this.undoLayer === 'geometry' ||
      this.undoLayer === 'preset' ? '撤销 · 重建 2.3 s' : '撤销 · 即时';
  }

  get canUndo(): boolean {
    return this.undoCount > 0;
  }

  get canRedo(): boolean {
    return this.redoCount > 0;
  }

  /** 滑杆读数/位置：必须是 UI 单位，见 `getPrintUi` 的注释。 */
  printValue(key: PrintKey): number {
    return getPrintUi(this.printParams(), key);
  }

  /** 印相层的三个开关（局部对比 / 白点校正 / 黑点校正）：给 chip 的行状态用。 */
  printSwitch(key: PrintToggleKey): boolean {
    if (key === 'contrast_mask_active') return this.cmActive;
    if (key === 'scanner_white_correction') return this.scanWhite;
    if (key === 'glare_active') return this.glareActive;
    return this.scanBlack;
  }

  /**
   * FR-11：导出那一刻组装参数卡快照。只读当前字段，不触发渲染 / solve。
   * 日期与源尺寸也在这里定死，保证卡片和本次导出的状态一致。
   */
  snapshotRecipe(): RecipeSnapshot {
    const film = this.film;
    const paper = this.paper;
    const shoot = this.shoot;
    return {
      filmTitle: this.filmTitle,
      filmBrand: film.brand,
      filmType: film.kind,
      paperTitle: paper.name,
      paperBrand: paper.brand,
      paperProcess: paper.process,
      iso: film.iso > 0 ? `ISO ${film.iso}` : '—',
      printExposure: this.exposure,
      mShift: this.mFilter,
      yShift: this.yFilter,
      preflash: this.preflash,
      cameraFilter: shoot.camera_filter,
      filmFormat: `${shoot.film_format_mm.toFixed(0)} mm`,
      enlarger: this.illuminant,
      filterNeutral: `${this.cNeutral.toFixed(0)}/${this.mNeutral.toFixed(0)}/${this.yNeutral.toFixed(0)}`,
      grain: shoot.grain_active ? `${shoot.grain_amount.toFixed(2)}×` : '',
      halation: shoot.halation_active ? `${shoot.halation_amount.toFixed(2)}×` : '',
      couplers: shoot.dir_couplers_active ? `${shoot.dir_couplers_amount.toFixed(2)}×` : '',
      latitude: shoot.scene_latitude_active
        ? `${shoot.scene_latitude_highlight_room.toFixed(1)}/${shoot.scene_latitude_shadow_room.toFixed(1)}`
        : '',
      date: dateStamp(new Date()),
      sourceDims: `${this.width} × ${this.height}`
    };
  }

  printParams(): PrintParams {
    return {
      print_exposure: this.exposure,
      m_filter_shift: this.mFilter,
      y_filter_shift: this.yFilter,
      preflash_exposure: this.preflash,
      contrast_mask_active: this.cmActive,
      contrast_mask_highlights: this.cmHighlights,
      contrast_mask_shadows: this.cmShadows,
      contrast_mask_core: this.cmCore,
      contrast_mask_scale: this.cmScale,
      glare_amount: this.glareAmount,
      scanner_lens_blur: this.scanBlur,
      scanner_white_correction: this.scanWhite,
      scanner_black_correction: this.scanBlack,
      c_filter_neutral: this.cNeutral,
      m_filter_neutral: this.mNeutral,
      y_filter_neutral: this.yNeutral,
      enlarger_illuminant: this.illuminant,
      glare_active: this.glareActive
    };
  }

  /** 默认态直出的判定输入；几何只作为契约字段，不参与条件（直出仍应用几何）。 */
  private sourceDirectState(): SourceDirectState {
    return {
      noFilm: this.noFilm,
      paperId: this.selectedPaperId,
      // 实验开关关掉时引擎收到的边框本来就是全关（`frameForEngine`），判定必须同口径。
      frame: frameForEngine(this.frame, this.frameSettingOn()),
      print: this.printParams(),
      neutralManual: this.neutralManual,
      grade: this.grade,
      lgg: this.lgg,
      curves: this.curves,
      hsl: this.hsl,
      local: this.localAdjust,
      shoot: this.shoot,
      geometry: this.sessionGeometry()
    };
  }

  /** 需要下发 `io.source_direct=true` 吗？条件全在 `model/sourceDirect`。 */
  private sourceDirectWanted(): boolean {
    return shouldSourceDirect(this.sourceDirectState());
  }

  /**
   * 给 UI 判断控件是否有效：直出态下引擎不跑测光节点，`auto_exposure_method`
   * 改了也不参与渲染。取 `sourceDirectWanted()` 而非已提交值，草稿参数一变
   * UI 立即响应（不需要等下一次 syncParams 成功）。
   */
  sourceDirectActive(): boolean {
    return this.sourceDirectWanted();
  }

  /** `source_direct` 的增量片段：值没变就一个键都不发（非 live，白发会重建 pipeline）。 */
  private sourceDirectDelta(wanted: boolean): string {
    if (wanted === this.committedSourceDirect) return '{}';
    return `{"source_direct":${wanted ? 'true' : 'false'}}`;
  }

  /**
   * 绑定项目库：之后每次配方变更都会 500 ms 防抖写回 `recipe.json`。
   * `id` 为空 = 不落盘（旧路径：S0 启动页直接进编辑器）。
   */
  bindProject(id: string, store: ProjectStore): void {
    if (this.recipeTimer >= 0) {
      clearTimeout(this.recipeTimer);
      this.recipeTimer = -1;
    }
    this.cancelDraftTimer();
    this.lastDraftJson = '';
    this.projectId = id;
    this.recipeStore = store;
    // 新绑定的项目先清空，避免上一个项目的 EXIF 串到这一张。
    this.sourceExif = null;
    this.sourceUri = '';
  }

  /**
   * 恢复配方（FR-23 验收 ④）：胶片 / 相纸 / 印相四值 / 前期八值全部就位。
   * 只改字段不触发渲染：`boot(session)` 里紧接着用项目原图重建一次。
   * 撤销栈清空——旧快照属于上一个会话，回退过去没有意义。
   */
  applyRecipe(recipe: Recipe, keepHistory: boolean = false): void {
    // v0.49.0 审查 M4：打开已有工程**只提示、不改相纸**。静默改相纸再落盘会把用户的
    // 历史配方永久改掉；只有用户主动换胶片/换相纸时才自动配对（switchFilm/switchPaper）。
    const recipeFilm = findFilm(recipe.filmId);
    if (recipeFilm !== null) {
      this.selectedFilmId = recipe.filmId;
      this.selectedPaperId = recipe.paperId;
      const compat = ensureCompatiblePaper(recipe.filmId, recipe.paperId);
      if (compat.changed) {
        this.notice = '此工程用了不兼容的相纸，已按当前设置显示';
        promptAction.showToast({ message: this.notice });
        LogService.append(this.logPath, 'materials',
          `open keep incompatible film=${recipe.filmId} print=${recipe.paperId}`);
      }
    } else if (findPaper(recipe.paperId) !== null) {
      this.selectedPaperId = recipe.paperId;
    }
    this.exposure = recipe.print.print_exposure;
    this.mFilter = recipe.print.m_filter_shift;
    this.yFilter = recipe.print.y_filter_shift;
    this.preflash = recipe.print.preflash_exposure;
    this.cmActive = recipe.print.contrast_mask_active ?? false;
    this.cmHighlights = recipe.print.contrast_mask_highlights ?? 0;
    this.cmShadows = recipe.print.contrast_mask_shadows ?? 0;
    this.cmCore = recipe.print.contrast_mask_core ?? 1.0;
    this.cmScale = recipe.print.contrast_mask_scale ?? 0.03;
    // 老 recipe.json 没有这四支：缺省就回引擎默认值，旧项目打开后像素不变。
    this.glareAmount = recipe.print.glare_amount ?? 1.0;
    this.scanBlur = recipe.print.scanner_lens_blur ?? 0;
    this.scanWhite = recipe.print.scanner_white_correction ?? false;
    this.scanBlack = recipe.print.scanner_black_correction ?? false;
    // v0.48.0 / Sprint C1-f：老 recipe.json 没有这五支，缺省回引擎默认值。
    this.neutralManual = recipe.neutralManual === true;
    // A9：读回测过的宽容度曲线；没有就回到默认曲线（也防止上一个工程的曲线带过来）。
    this.latitudeCurve = isLatitudeCurve(recipe.latitudeCurve) ? (recipe.latitudeCurve as string)
      : LATITUDE_DEFAULT_CURVE_DELTA;
    this.latitudeCurvePending = '';
    this.cNeutral = recipe.print.c_filter_neutral ?? 0;
    this.mNeutral = recipe.print.m_filter_neutral ?? 65;
    this.yNeutral = recipe.print.y_filter_neutral ?? 55;
    this.illuminant = recipe.print.enlarger_illuminant ?? 'TH-KG3';
    this.glareActive = recipe.print.glare_active ?? true;
    this.shoot = normalizeShoot(recipe.shoot);
    this.localAdjust = normalizeLocalAdjust(recipe.localAdjust);
    // 老 recipe.json 没有 frame：normalizeFrame 逐字段补中性值。
    this.frame = normalizeFrame(recipe.frame ?? NEUTRAL_FRAME);
    // 老 recipe.json 没有 grade（v0.35.0 之前写的工程）：parseGrade 补中性，不报错。
    this.grade = parseGrade(recipe.grade ?? NEUTRAL_GRADE);
    this.committedGrade = this.grade;
    // 老 recipe.json 没有 curves（v0.39.0 之前写的工程）：parseCurves 补中性，不报错。
    this.curves = parseCurves(recipe.curves);
    this.committedCurves = this.curves;
    // LGG（v0.41.0 补齐）：`createProject` / `saveRecipe` 一直在写 `recipe.lgg`，
    // 但 v0.38.0 到 v0.39.1 的 `applyRecipe` 从来没读回来（重开工程时 LGG 静默失效）。
    this.lgg = parseLgg(recipe.lgg);
    this.committedLgg = this.lgg;
    // 老 recipe.json 没有 hsl（v0.41.0 之前写的工程）：parseHsl 补中性，不报错。
    this.hsl = parseHsl(recipe.hsl);
    this.committedHsl = this.hsl;
    // 老 recipe.json 没有 geometry（v0.37.0 之前）：parseGeometry 补中性，不报错，也不进 set_params。
    this.geometry = parseGeometry(recipe.geometry);
    this.committedGeometry = this.sessionGeometry();
    // 迁移标记属于项目：套配方时 applyPlan 从 current 带过来，这里照读。
    this.gateCropMigrated = recipe.gateCropMigrated;
    // 源图 EXIF（v0.49.0）：旧项目没有这两个键 → 保持 null/空串，导出时再回落实时读取。
    // 套用外部预设时 recipe 可能不带 sourceExif，不能把当前项目的源图信息冲掉。
    if (recipe.sourceExif !== undefined) this.sourceExif = recipe.sourceExif;
    if (recipe.sourceUri !== undefined) this.sourceUri = recipe.sourceUri;
    // G9：RAW 标记 / 白平衡跟着配方回来。普通项目（无键）一律复位成「非 RAW + 相机白平衡」，
    // 不能让上一个项目的设置串过来。
    this.rawSource = recipe.sourceRaw === true;
    const wb = normalizeRawWb(recipe.rawWb);
    this.rawWbTemp = wb.temp;
    this.rawWbTint = wb.tint;
    if (!keepHistory) {
      this.undoStack = [];
      this.redoStack = [];
      this.pendingSnapshot = null;
      this.syncHistory();
    }
    LogService.append(this.logPath, 'recipe',
      `restored film=${this.selectedFilmId} paper=${this.selectedPaperId} ` +
        `print=${JSON.stringify(recipe.print)} shoot=${JSON.stringify(recipe.shoot)} ` +
        `frame=${JSON.stringify(this.frame)} grade=${JSON.stringify(this.grade)} ` +
        `geometry=${JSON.stringify(this.geometry)}`);
  }

  /**
   * C1-c：一次套用整套配方。
   * `applyRecipe` 只写字段（并清空撤销栈），随后**一次** `rebuildShoot`：
   * 快路径的 `syncParams()` 会把印相 / 前期 / 边框 / 几何写成**一份** delta，
   * 绝不逐项 set；慢路径也是 close/open 一次。
   */
  async applyPreset(recipe: Recipe): Promise<void> {
    // v0.48.2 B2：套用配方必须可撤销——先压入套用前的完整快照（'preset' 层），
    // 再按 keepHistory 恢复字段，不清空撤销栈。落盘仍由 scheduleRecipeSave 防抖完成。
    this.undoStack.push({
      snapshot: this.cloneSnapshot(this.stateSnapshot()),
      layer: 'preset',
      label: '套用配方'
    });
    if (this.undoStack.length > HISTORY_DEPTH) this.undoStack.shift();
    this.redoStack = [];
    this.syncHistory();
    this.persistHistory();
    this.applyRecipe(recipe, true);
    // 审计 I：配方可能改了边框 / 画幅 / 双帧 / 几何，`prepared` 要先换成与之相符的那份
    // （片门裁切、37:24 拼版或还原未裁图），与 `applySnapshot()` 同一个顺序：先换图、后重建。
    // 漏了这一步 → 套「带 6×6 边框」的配方时引擎拿 3:2 的图去量 1:1 片门，报画幅比例不匹配。
    this.markPendingRebuild();
    await this.prepareBorderFrame();
    await this.rebuildShoot();
  }

  /** 配方变更后的 500 ms 防抖：一次重建只写一次盘。 */
  private scheduleRecipeSave(): void {
    if (this.projectId.length === 0 || this.recipeStore === null) return;
    if (this.recipeTimer >= 0) clearTimeout(this.recipeTimer);
    this.recipeTimer = setTimeout(() => {
      this.recipeTimer = -1;
      this.persistRecipeNow();
    }, RECIPE_DEBOUNCE_MS);
  }

  /** 立刻写 `recipe.json`（离开编辑器时用，不等防抖）。 */
  persistRecipeNow(): void {
    this.flushHistory();
    if (this.recipeTimer >= 0) {
      clearTimeout(this.recipeTimer);
      this.recipeTimer = -1;
    }
    const store = this.recipeStore;
    const id = this.projectId;
    if (store === null || id.length === 0) return;
    const recipe = this.currentRecipe();
    // #51：配方落盘后 store 会删 draft.json；本地缓存跟着清，下次改动重新写草稿。
    this.cancelDraftTimer();
    this.lastDraftJson = '';
    store.saveRecipe(id, recipe).catch((error: Error) => {
      LogService.append(this.logPath, 'project',
        `save FAILED id=${id} error=${this.messageOf(error)}`);
    });
  }

  /**
   * v0.54.0 / #51：所有「界面值变了、引擎还没提交」的入口都走这里（原 23 处 `this.dirty = true`）。
   * 除了置脏，还排一次草稿写盘：拖到一半被杀进程，重进能回到拖动中的值。
   */
  private markDirty(): void {
    this.dirty = true;
    this.scheduleDraftSave();
  }

  private scheduleDraftSave(): void {
    if (this.projectId.length === 0 || this.recipeStore === null) return;
    if (this.draftTimer >= 0) return;   // 已排期：拖动中不反复重置，保证 4 s 内至少落一次
    this.draftTimer = setTimeout(() => {
      this.draftTimer = -1;
      this.persistDraftNow();
    }, DRAFT_DEBOUNCE_MS);
  }

  /** 立刻写草稿（页面隐藏 / 离开前调用）。内容与上次相同就跳过。 */
  persistDraftNow(): void {
    this.cancelDraftTimer();
    const store = this.recipeStore;
    const id = this.projectId;
    if (store === null || id.length === 0) return;
    const recipe = this.currentRecipe();
    // updatedAt 每次都变，比较内容时剔掉。
    const probe = JSON.stringify(recipe).replace(/"updatedAt":\d+/, '"updatedAt":0');
    if (!draftChanged(this.lastDraftJson, probe)) return;
    this.lastDraftJson = probe;
    store.saveDraft(id, recipe, Date.now());
    LogService.append(this.logPath, 'draft', `save id=${id} film=${recipe.filmId}`);
  }

  /** 放弃草稿：用户选「不恢复」或已正常落盘时调用。 */
  discardDraft(): void {
    this.cancelDraftTimer();
    this.lastDraftJson = '';
    const store = this.recipeStore;
    if (store !== null && this.projectId.length > 0) store.clearDraft(this.projectId);
  }

  private cancelDraftTimer(): void {
    if (this.draftTimer >= 0) {
      clearTimeout(this.draftTimer);
      this.draftTimer = -1;
    }
  }

  /**
   * C1-c：当前编辑状态的完整配方（与落盘 `recipe.json` 同构）。
   * ★ 配方库套用时先拿它当 `applyPlan(current, preset)` 的 current，
   *   这样 preset 里缺的字段才会按内核约定「保留当前值」。
   */
  currentRecipe(): Recipe {
    return {
      filmId: this.selectedFilmId,
      paperId: this.selectedPaperId,
      print: this.printParams(),
      shoot: this.shoot,
      localAdjust: this.localAdjust,
      frame: this.frame,
      grade: this.grade,
      // LGG（v0.41.0 补齐）：中性时也落盘（9 个中性值），读回时 parseLgg 幂等。
      // ★ v0.38.0 到 v0.39.1 这里一直漏了 `lgg`：不是存不下去，而是**压根没写**，
      //   于是重开工程后对象里这一项不存在（与 hsl 不对称的根因）。
      lgg: copyLgg(this.lgg),
      // 曲线（v0.39.0）：中性时也落盘（四条 y = x），读回时 parseCurves 幂等。
      curves: copyCurves(this.curves),
      // HSL（v0.41.0）：同样中性也写 24 个 0，读回 parseHsl 幂等。
      hsl: copyHsl(this.hsl),
      // 几何也落盘：中性时仍写（八条引擎默认值），读回时 parseGeometry 幂等。
      // G1：落盘前再夹一次，退化裁切（w*h < MIN_CROP²）绝不进 recipe.json。
      geometry: clampGeometry(this.geometry),
      neutralManual: this.neutralManual,
      latitudeCurve: this.latitudeCurve !== LATITUDE_DEFAULT_CURVE_DELTA ? this.latitudeCurve : undefined,
      sourceWidth: this.imageWidth,
      sourceHeight: this.imageHeight,
      // 源图 EXIF / uri：编辑参数触发的防抖保存不能把它们冲掉（v0.49.0）。
      sourceExif: this.sourceExif !== null ? this.sourceExif : undefined,
      sourceUri: this.sourceUri.length > 0 ? this.sourceUri : undefined,
      // G9：RAW 标记 / 白平衡。非 RAW 不写键，老配方形状不变（JSON.stringify 跳过 undefined）。
      sourceRaw: this.rawSource ? true : undefined,
      rawWb: this.rawSource ? { temp: this.rawWbTemp, tint: this.rawWbTint } : undefined,
      gateCropMigrated: this.gateCropMigrated,
      createdAt: 0,
      updatedAt: Date.now()
    };
  }

  /**
   * v0.55.0 leftover / 项 3：老版本（v0.49.1–borderfix 前）在 16bit + 边框时把居中片门裁切写进了
   * 用户几何并存盘。打开项目时识别一次（`model/gateCrop.ets#staleGateCrop`，宁可漏清不可错清），
   * 命中就把裁切还原成满幅；无论清没清都记下迁移标记并落盘，之后不再识别、不再改。
   * 必须在 `prepareBorderFrame()` 之前、用**未裁**的 `prepared` 尺寸调用（旧算法就是拿它算的）。
   * 8bit 源直接跳过：旧代码只在 16bit 分支写过几何，8bit 不标记、不写盘。
   */
  private migrateStaleGateCrop(prepared: PreparedImage): void {
    if (this.mock || this.projectId.length === 0) return;
    if (this.gateCropMigrated !== undefined) return;
    const native = prepared.nativeToken.length > 0;
    if (prepared.bits !== 16 || !native) return;
    const before = this.geometry.crop;
    const verdict = staleGateCrop(prepared.bits, native, prepared.width, prepared.height, this.geometry);
    const cropText = `${before.x.toFixed(6)},${before.y.toFixed(6)},${before.w.toFixed(6)},${before.h.toFixed(6)}`;
    this.gateCropMigrated = GATE_CROP_MIGRATION;
    if (verdict.clear) {
      this.geometry = withGeometry(this.geometry, { crop: { x: 0, y: 0, w: 1, h: 1 } });
      this.committedGeometry = this.sessionGeometry();
      LogService.append(this.logPath, 'migrate',
        `stale gate crop cleared id=${this.projectId} format=${verdict.format} crop=${cropText} ` +
        `src=${prepared.width}x${prepared.height} bits=${prepared.bits}`);
    } else {
      LogService.append(this.logPath, 'migrate',
        `stale gate crop kept id=${this.projectId} reason=${verdict.reason} crop=${cropText} ` +
        `src=${prepared.width}x${prepared.height}`);
    }
    // 标记必须落盘，否则下次打开会再判一次（之后新写出的同值裁切就有被误清的风险）。
    this.scheduleRecipeSave();
  }

  /** 离开编辑器：先把配方落下，再销毁会话（裁决 A-2：内存归还）。 */
  async closeSession(): Promise<void> {
    this.flushHistory();
    this.persistRecipeNow();
    // 在飞的 native 渲染先收尾：render 与 close 共用 `g_mu`，早发只是让 UI 干等（v0.34.1 M3）。
    await this.waitRenderSettled();
    // R11：先作废在飞的打开/渲染，再拆会话。否则 VM 单例下 A 的收尾会在 close 之后
    // 把帧 publish 回来（切到别的项目时闪一张旧片，或把 renderState 从 idle 拉回 full）。
    this.jobSeq++;
    this.rebuildEpoch = nextEpoch(this.rebuildEpoch);
    this.rebuildPending = false;
    this.resumeAfterHide = false;
    this.renderState = 'idle';
    this.clearFailNotice();
    this.stopWatchdog();
    // P0-1：离场也把排队期锁收回（VM 是单例，否则下次进编辑器可能一开始就是「显影中」）。
    this.clearPendingRebuild();
    // 离场释放：VM 是单例，最后一帧和原图不还就一直占着（12MP 一帧 ≈ 48MB × 2）。
    // 挂起的防抖定时器也要清，否则离场后 commitFrame 会对已关闭的 session 提交并误入 failStreak。
    if (this.pixmap !== null) {
      this.frameVersion++;
      this.pixmap.release();
      this.pixmap = null;
    }
    if (this.originalPixmap !== null) {
      this.originalPixmap.release();
      this.originalPixmap = null;
    }
    // v0.43.0：几何预览同样属于这张图，离场一并释放。
    this.geoSourceSeq++;
    this.geoSourcePending = false;
    this.geoSourceKey = '';
    this.geoSourceVersion++;
    if (this.geoSourcePixmap !== null) {
      this.geoSourcePixmap.release();
      this.geoSourcePixmap = null;
    }
    if (this.frameTimer >= 0) {
      clearTimeout(this.frameTimer);
      this.frameTimer = -1;
    }
    if (this.shootTimer >= 0) {
      clearTimeout(this.shootTimer);
      this.shootTimer = -1;
    }
    if (this.localTimer >= 0) {
      clearTimeout(this.localTimer);
      this.localTimer = -1;
    }
    if (this.commitTimer >= 0) {
      clearTimeout(this.commitTimer);
      this.commitTimer = -1;
    }
    if (this.gradeTimer >= 0) {
      clearTimeout(this.gradeTimer);
      this.gradeTimer = -1;
    }
    // 直方图分块任务与 creep 的 interval 也必须停：否则离场后每 tick 都在跑同一个 session 的活。
    this.stopCreep();
    this.stopRealProgress();
    if (this.histoTimer >= 0) { clearTimeout(this.histoTimer); this.histoTimer = -1; }
    this.histoJob++;
    await this.closeCurrent();
    // v0.48.2 M9：编辑器会话生命周期结束，放开引擎互斥，批量才能开图。
    engineLock.release(ENGINE_OWNER_EDITOR);
  }

  /**
   * 打开新项目（或内置样张）的第一件事：作废所有在飞的打开/渲染/直方图任务，
   * 清空上一张图的帧状态。
   *
   * 真机 bug：A → 首页 → B 时画布仍显示 A。根因是 VM 单例，而旧的 openProject
   * 在加载 B 之前没有清 `pixmap / width / height / renderState`，`jobSeq` 也没自增，
   * A 的渲染收尾还会把 A 的帧写回来。画布只有在 `pixmap === null` 时才显示加载态，
   * 所以这里先摘引用再 release，并 bump frameVersion 让 CanvasStage 立刻刷新。
   *
   * @returns 本次打开任务的 job 号，调用方要把它传给 `boot(..., job)`。
   */
  beginOpen(id: string, logPath: string): number {
    // v0.48.2 M9：编辑器从打开到离开期间独占 native 会话；批量在此时拒绝启动。
    // 同一 owner 重复 acquire 是幂等的（重建/切项目不会释放锁）。
    if (!engineLock.acquire(ENGINE_OWNER_EDITOR)) {
      LogService.append(logPath, 'project',
        `engine busy owner=${engineLock.currentOwner()} open id=${id}`);
    }
    const job = ++this.jobSeq;
    this.logPath = logPath;
    LogService.truncate(logPath);
    LogService.append(logPath, 'project', `open id=${id} job=${job}`);
    this.stopCreep();
    if (this.histoTimer >= 0) {
      clearTimeout(this.histoTimer);
      this.histoTimer = -1;
    }
    // 直方图的分块扫描也按 job 作废，旧项目的采样不能再写进新项目。
    this.histoJob++;
    // 先摘引用再 release：组件下一帧读不到已经释放的 PixelMap。
    const oldFrame = this.pixmap;
    this.pixmap = null;
    if (oldFrame !== null) {
      try { oldFrame.release(); } catch (e) { /* 释放失败忽略 */ }
    }
    const oldOriginal = this.originalPixmap;
    this.originalPixmap = null;
    this.originalReady = false;
    if (oldOriginal !== null) {
      try { oldOriginal.release(); } catch (e) { /* 释放失败忽略 */ }
    }
    // v0.43.0：几何预览也属于上一张图，必须一起释放并清指纹。
    this.geoSourceSeq++;
    this.geoSourcePending = false;
    this.geoSourceKey = '';
    const oldGeo = this.geoSourcePixmap;
    this.geoSourcePixmap = null;
    this.geoSourceVersion++;
    if (oldGeo !== null) {
      try { oldGeo.release(); } catch (e) { /* 释放失败忽略 */ }
    }
    // 16bit 的 float 缓冲在 native 里：换项目/换图时必须释放，否则连续导入会一路累积
    // （24 MP × 3 × 4 B ≈ 288 MB 一份）。这里不 await——释放慢不该挡住画布回到加载态。
    if (this.prepared !== null) disposePrepared(this.prepared).catch(() => {});
    this.prepared = null;
    // 裁切基线跟着旧项目一起丢掉，不能带进下一张图。
    this.uncroppedPrepared = null;
    this.cropFormat = '';
    this.cropPair = false;
    this.clearGateFrame();
    // 项 3：迁移标记是上一个项目的，不能带到这一个（applyRecipe 会读回本项目的值）。
    this.gateCropMigrated = undefined;
    // 配方写盘绑定也必须先断开：B 的字段不能写进 A 的 recipe.json。
    if (this.recipeTimer >= 0) {
      clearTimeout(this.recipeTimer);
      this.recipeTimer = -1;
    }
    // #51：草稿同理，A 的草稿定时器不能在 B 上触发。
    this.cancelDraftTimer();
    this.lastDraftJson = '';
    this.projectId = id;
    this.sourceThumbPath = '';
    this.recipeStore = null;
    this.sourceExif = null;
    this.sourceUri = '';
    // G9：上一张图的 RAW 状态不能带进下一张（applyRecipe / boot 会按新图重写）。
    this.rawSource = false;
    this.rawWbTemp = 0;
    this.rawWbTint = 0;
    this.width = 0;
    this.height = 0;
    this.pictureRect = null;
    this.elapsedMs = 0;
    this.totalBytes = 0;
    this.frameReady = false;
    this.frameVersion++;
    this.originalVersion++;
    this.renderState = 'open';
    this.renderError = '';
    this.progressPct = 0;
    this.dirty = false;
    // 上一轮遗留的看门狗必须停：新的一轮自己会上表。
    this.stopWatchdog();
    // 新项目的会话指纹/内存基线/失败去重窗口全部重来。
    this.rebuildPending = false;
    this.resumeAfterHide = false;
    this.sessionSignature = '';
    this.sessionPrepared = null;
    this.memBaselineBytes = 0;
    this.memBaseEdge = 0;
    this.memPeakBytes = 0;
    this.memGrowthBytes = 0;
    this.rebuildCount = 0;
    this.lastFailKey = '';
    this.lastFailAt = 0;
    // BUG-B：VM 是单例，上一个项目的失败提示不能带进这个项目。
    this.clearFailNotice();
    this.frameState = 'running';
    this.frameDetail = '读取照片';
    this.histoR.fill(0);
    this.histoG.fill(0);
    this.histoB.fill(0);
    this.histoMax = 0;
    this.histoVersion++;
    FrameStore.set(null, null, logPath);
    return job;
  }

  /**
   * 启动：资源 → 引擎 → 会话 → 首帧。
   * `session` 非空时（从首页点卡片进来）跳过内置样张，直接用项目原图 + 上次的配方重建。
   * `job` 是 `beginOpen()` 返回的任务号；缺省（旧调用）则沿用当前 jobSeq。
   */
  async boot(
    context: common.UIAbilityContext,
    logPath: string,
    session: BootSession | null = null,
    job: number = 0
  ): Promise<void> {
    const bootJob = job > 0 ? job : this.jobSeq;
    if (this.dropStale(bootJob)) return;
    this.context = context;
    bindCardContext(context);
    bindSaveDialogContext(context);
    this.logPath = logPath;
    this.mock = loadMockRender(context);
    this.mockReady = this.mock;
    // 设置页的 24MP 开关：AppStorage 供本进程内同步，preferences 供重启后恢复。
    this.allow24mp = AppStorage.get<boolean>('allow24mp') ?? loadAllow24mp(context);
    AppStorage.setOrCreate<boolean>('allow24mp', this.allow24mp);
    this.cardEnabled = AppStorage.get<boolean>(CARD_ON_EXPORT_KEY) ?? loadCardOnExport(context);
    AppStorage.setOrCreate<boolean>(CARD_ON_EXPORT_KEY, this.cardEnabled);
    if (this.mock) {
      LogService.append(logPath, 'boot', 'MOCK render enabled — engine bypassed');
      await this.bootMock(bootJob, session);
      return;
    }

    let resourcesReady = false;
    this.resourceState = 'running';
    this.resourceDetail = '拷贝中';
    try {
      // AGENTS §6.1：首次解包要写 135 个文件 ≈18 MB，同步版会卡住 UI 线程；改走异步单飞版。
      const resources = await ensureResourcesAsync(context);
      // 等待期间用户可能已经切到别的项目 / 退回首页：这次打开不再算数，不能再往下写状态。
      if (this.dropStale(bootJob)) return;
      resourcesReady = true;
      this.resourceState = 'done';
      this.resourceDetail = `${resources.fileCount} files · ${resources.elapsedMs} ms` +
        (resources.copied ? ' · 首次拷贝' : ' · 已就绪');
      LogService.append(logPath, 'resources', `${resources.dir} files=${resources.fileCount} ` +
        `copied=${resources.copied} ms=${resources.elapsedMs}`);
      hilog.info(0xD005, 'LatentM1', 'resources ready files=%{public}d copied=%{public}s ms=%{public}d',
        resources.fileCount, resources.copied ? 'true' : 'false', resources.elapsedMs);
    } catch (error) {
      if (this.dropStale(bootJob)) return;
      this.fail('resource', this.messageOf(error), logPath);
      this.resourceState = 'failed';
      this.resourceDetail = this.error;
    }

    if (!resourcesReady) {
      this.engineState = 'blocked';
      this.engineDetail = '资源未就绪';
      // FR-102：资源没部署成 → 引擎不可能跑，落 unsupported（明确态，不上锁）。
      this.markUnsupported();
      this.renderError = this.error;
      FrameStore.set(null, null, logPath);
      return;
    }

    const resourcesDir = `${context.filesDir}/spk`;
    this.engineState = 'running';
    this.engineDetail = 'create + warm_up';
    let init: InitReport;
    try {
      // taskpool：warm_up 970 ms 不再堵 UI 线程。
      init = await initEngine(resourcesDir);
    } catch (error) {
      init = { ok: false, stage: 'taskpool', error: this.messageOf(error) };
    }
    // 等引擎期间用户可能已经返回首页打开了另一张：过期任务不写任何状态。
    if (this.dropStale(bootJob)) return;
    if (!init.ok) {
      this.engineState = 'failed';
      this.engineDetail = init.error ?? 'create failed';
      this.error = this.engineDetail;
      // FR-102：模拟器（无 Vulkan）/驱动不兼容就是这条路径。改前这里只 markFailed，
      // renderState 落 failed 而不是 unsupported，页面看不出「本机跑不了」；
      // 更糟的是若有任何路径把它拉回 'render'，全屏锁就永久挂着。
      this.markUnsupported();
      this.renderError = this.engineDetail;
      const engineError = init.error ?? 'unknown';
      LogService.append(logPath, 'spk_engine_create', `FAILED stage=${init.stage ?? '?'} error=${engineError}`);
      hilog.error(0xD005, 'LatentM1', 'spk_engine_create FAILED stage=%{public}s error=%{public}s',
        init.stage ?? '?', engineError);
      FrameStore.set(null, null, logPath);
      return;
    }

    this.engineState = 'done';
    // v0.34.8 P0-2：设备能力结论只有「显式重试成功」（这次 initEngine 成功）才允许翻回来。
    if (this.engineUnsupported) {
      this.engineUnsupported = false;
      LogService.append(logPath, 'boot', 'engine OK on explicit retry -> unsupported cleared');
    }
    this.engineDetail = `create ${formatMs(init.create_ms ?? 0)} · warm ${formatMs(init.warm_up_ms ?? 0)}`;
    LogService.append(logPath, 'spk_engine_create',
      `OK create_ms=${(init.create_ms ?? 0).toFixed(1)} warm_up_ms=${(init.warm_up_ms ?? 0).toFixed(1)}`);
    hilog.info(0xD005, 'LatentM1', 'spk_engine_create OK create_ms=%{public}.1f', init.create_ms ?? 0);

    // 能力探测：`unsupported_features` 里有边框/背印就不渲染那两组（S6 显示一行灰字）。
    this.frameSupported = frameSupportedBy(init.capabilities);
    AppStorage.setOrCreate<boolean>('frameSupported', this.frameSupported);
    if (!this.frameSupported) {
      LogService.append(logPath, 'frame', 'engine lacks overscan/date_imprint, ui hidden');
    }

    try {
      if (session !== null) this.applyRecipe(session.recipe);
      const prepared = session !== null ? session.prepared : prepareSample(context);
      this.prepared = prepared;
      this.preparedGen++;
      if (session !== null) this.imageLabel = '我的照片';
      this.setOriginal(prepared);
      this.imageWidth = prepared.width;
      this.imageHeight = prepared.height;
      this.imageDownscaled = prepared.downscaled;
      this.imageBudgetPixels = prepared.budgetPixels;
      this.imageBits = prepared.bits;
      // G9：老 RAW 项目没有 sourceRaw 键时，prepareTiff 的按内容回退会带回 rawSource=true；
      // 以实际解码结果为准，下一轮保存就会把标记补齐。
      this.rawSource = prepared.rawSource === true;
      if (prepared.rawWb !== undefined) {
        this.rawWbTemp = prepared.rawWb.temp;
        this.rawWbTint = prepared.rawWb.tint;
      }
      // 「关于」页读的是这个值：它来自实际缓冲（prepare 的 bufferBits），不是版本常量。
      AppStorage.setOrCreate<number>('bufferBits', prepared.bits);
      LogService.append(logPath, 'image',
        `${session !== null ? 'project' : 'sample'} ${prepared.width}x${prepared.height} ` +
        `bits=${prepared.bits} ${prepared.nativeToken.length > 0 ? 'native-f32' : 'RGBA8888'}`);
      // v0.55.0 leftover / 项 3：先清老版本残留的 16bit 片门裁切，再按边框准备底图。
      if (session !== null) this.migrateStaleGateCrop(prepared);
      // 16bit 负片：把 native 缓冲里前几个像素的码值读回来，日志自证没有 /255 截断。
      if (prepared.nativeToken.length > 0) {
        const trace = await inspectTiffBuffer(prepared);
        if (trace.length > 0) LogService.append(logPath, 'tiff16', trace);
      }
      // 边框：配方里开着就先裁到片门比例再开会话（先裁后开，设计文档 §4）。
      await this.prepareBorderFrame();
      if (this.dropStale(bootJob)) return;
      await this.rebuildShoot(bootJob);
      if (this.dropStale(bootJob)) return;
      this.frameReady = true;
      this.frameDetail = `${formatDimension(this.width, this.height)} · ` +
        `${formatMs(this.elapsedMs)} · ${formatBytes(this.totalBytes)}`;
      this.restoreHistory();
    } catch (error) {
      if (this.dropStale(bootJob)) return;
      this.fail('render', this.messageOf(error), this.logPath);
      this.frameState = 'failed';
      this.frameDetail = this.error;
      this.markFailed();
      this.renderError = this.error;
      FrameStore.set(null, null, this.logPath);
    }
  }

  /** 模拟器路径：不开引擎、不读样张，本地渐变帧走同一条状态机。 */
  private async bootMock(job: number, session: BootSession | null): Promise<void> {
    // 模拟器上没有能力表：按支持处理，两组控件照常可看可点（不进引擎）。
    this.frameSupported = true;
    AppStorage.setOrCreate<boolean>('frameSupported', true);
    this.resourceState = 'done';
    this.resourceDetail = '模拟 · 跳过资源拷贝';
    this.engineState = 'done';
    this.engineDetail = 'MOCK · 不走 NAPI';
    this.frameState = 'running';
    this.frameDetail = 'mock live';
    // v0.47：mock 也必须恢复已有项目的胶片，否则重开旧项目会误显示「无」。
    if (session !== null) this.applyRecipe(session.recipe);
    await this.rebuildShoot(job);
    if (this.dropStale(job)) return;
    this.frameReady = this.pixmap !== null;
    if (this.pixmap !== null) {
      this.frameState = 'done';
      this.frameDetail = `${formatDimension(this.width, this.height)} · mock`;
    }
    this.restoreHistory();
  }

  /** 调试开关变化（S6 打开后回到编辑器会重新 boot）。 */
  setMock(enabled: boolean): void {
    this.mock = enabled;
    this.mockReady = enabled;
  }

  /**
   * 设置页切了「输入色彩空间」之后的**唯一**入口（v0.28.0）：发现当前会话不是这个档就重建。
   * 为什么不走 delta：`input_color_space` 是 SHOOT 类参数（engine-ohos/.../src/core/params.cpp:59），
   * 引擎只在 `spk_open` 里读它，`spk_set_params` 改不动——唯一能让新档生效的是重开会话。
   * 返回 true 表示这次真的发起了重建（宿主/单测用它断言监听生效）。
   */
  syncInputSpace(): boolean {
    const desired = normalizeSpace(AppStorage.get<string>('inputSpace'));
    this.inputSpace = desired;
    this.inputSpaceRev = AppStorage.get<number>('inputSpaceRev') ?? 0;
    // 模拟渲染不过引擎：换档对画面没有意义，不白跑一次重建。
    // 判定走 colorSpace.ets 的纯函数（离线回归见 测试报告）。
    if (!needsSpaceRebuild(this.sessionSpace, desired, this.sessionOpen, this.mock)) return false;
    // 还没有负片（引擎没起来 / boot 未完成）：没有会话可重建，下次 boot 自己读新档。
    if (this.prepared === null) return false;
    LogService.append(this.logPath, 'inputSpace',
      `rev=${this.inputSpaceRev} rebuild ${this.sessionSpace} -> ${desired}`);
    // 复用已有重建路径：`beginOpen`/`dropStale` 的去旧任务保护都在 rebuildShoot 里面，不另开一条。
    this.rebuildShoot().catch(() => {
    });
    return true;
  }

  /**
   * v0.54.0 审计 H1：从设置页回来时，「胶片边框与日期背印」开关变了就补一次边框提交。
   * 走已有的 commitFrame 增量路径（frameDeltaOrEmpty 已经按开关过滤），不必整条重开会话。
   */
  syncFrameSetting(): boolean {
    const on = AppStorage.get<boolean>('experimentalUi') ?? true;
    if (on === this.lastFrameSetting) return false;
    const first = this.lastFrameSetting === null;
    this.lastFrameSetting = on;
    if (first || !this.sessionOpen || this.mock) return false;
    LogService.append(this.logPath, 'frame', `setting experimentalUi=${on ? 1 : 0} -> recommit`);
    // frameDeltaOrEmpty 按 committedFrameOn（旧开关）还原引擎现状、按新开关算目标，差异自然出来。
    // 不走 commitFrame：runFrameCommit 先比快照，快照没变（只是设置变了）会早退。
    this.markPendingRebuild();
    this.pushShootCommit().catch(() => {});
    return true;
  }

  /** 当前会话实际用的输入色域（重建后由 `openNegative` 改写成新档）。 */
  get sessionColorSpace(): string {
    return this.sessionSpace;
  }

  /**
   * 用户照片的失败出口：选图/解码失败发生在页面层，也要落到 renderError + 日志。
   */
  failImage(message: string): void {
    this.markFailed();
    this.renderError = message;
    this.frameState = 'failed';
    this.frameDetail = message;
    this.fail('image', message, this.logPath);
    // 这条路有自己的说法；仍记成失败提示，下次成功 / 换项目时一并清掉。
    this.failNotice = `换照片失败 · ${message}`;
    this.notice = this.failNotice;
  }

  /**
   * 换一张照片：换负片来源属于 SHOOT 层，走与换胶片同一条重建状态机（带进度）。
   * 撤销栈直接清空——旧快照的配方还能用，但对应的是另一张负片，回退没有意义。
   *
   * ★ v0.34.1 审查第 8 条复核：**当前没有调用点，但保留**（不是忘了删）。依据：
   *   设计文档 §FR-24 只禁了「编辑器内的换图控件」，图库分享的热启动换图仍在计划内
   *   （`设计文档:555`：「已在后台时再从图库分享 → 应回到已有实例
   *   并换图，日志 warm=1」），入口是 `entryability/EntryAbility.ets:112 onNewWant()`。
   *   那条路径尚未接线（`onNewWant` 现在只打日志），接的时候直接有这条清理逻辑可用：
   *   关旧会话 + `disposePrepared()` 还旧负片缓冲（24 MP × 3 × 4 B ≈ 288 MB）。
   *   若最终决定不做热启动换图，连同本条注释一起删。
   */
  async replaceImage(prepared: PreparedImage): Promise<void> {
    if (prepared.rgba.byteLength === 0) {
      this.failImage('image buffer detached');
      return;
    }
    this.undoStack = [];
    this.redoStack = [];
    this.pendingSnapshot = null;
    this.syncHistory();
    // 先关旧会话：新 PixelMap 进来前把 GPU 侧那块释放掉。
    await this.closeCurrent();
    // 同上：旧负片的 native float 缓冲也要一起还回去。
    if (this.prepared !== null && this.prepared !== prepared) {
      await disposePrepared(this.prepared);
    }
    this.prepared = prepared;
    this.preparedGen++;
    // 换图 = 新的裁切基线，旧的不裁图立刻失效。
    this.uncroppedPrepared = null;
    this.cropFormat = '';
    this.cropPair = false;
    this.clearGateFrame();
    this.imageLabel = '我的照片';
    this.imageWidth = prepared.width;
    this.imageHeight = prepared.height;
    this.imageDownscaled = prepared.downscaled;
    this.imageBudgetPixels = prepared.budgetPixels;
    this.imageBits = prepared.bits;
    // G9：换图后 RAW 状态跟着新负片走（普通图 → 隐藏白平衡控件）。
    this.rawSource = prepared.rawSource === true;
    if (prepared.rawWb !== undefined) {
      this.rawWbTemp = prepared.rawWb.temp;
      this.rawWbTint = prepared.rawWb.tint;
    } else if (!this.rawSource) {
      this.rawWbTemp = 0;
      this.rawWbTint = 0;
    }
    AppStorage.setOrCreate<number>('bufferBits', prepared.bits);
    LogService.append(this.logPath, 'image',
      `replace ${prepared.width}x${prepared.height} bits=${prepared.bits} ` +
      `bytes=${prepared.rgba.byteLength}`);
    this.setOriginal(prepared);
    // 边框开着时新图要先裁到片门比例（先裁后开）。
    await this.prepareBorderFrame();
    await this.rebuildShoot();
    if (this.renderState !== 'failed') {
      this.frameState = 'done';
      this.frameDetail = `${formatDimension(this.width, this.height)} · ` +
        `${formatMs(this.elapsedMs)} · ${formatBytes(this.totalBytes)}`;
    }
  }

  /**
   * G9：RAW 白平衡重解码完成后，用新负片换掉当前会话的输入。
   *
   * 与 `replaceImage()` 的区别：这是**同一张照片**换了线性缓冲（尺寸、几何、配方都不变），
   * 所以保留撤销栈与裁切状态，只关旧会话、还旧 buff、换 prepared、再按原配方重建。
   * 调用方（S2Editor）负责防抖、只保留最后一次，并把过期结果 `disposePrepared()` 掉。
   */
  async replacePreparedForRawWb(prepared: PreparedImage): Promise<void> {
    if (prepared.rawSource !== true || prepared.nativeToken.length === 0) {
      await disposePrepared(prepared);
      throw new Error('RAW 白平衡重解码结果无效');
    }
    const old = this.prepared;
    if (old === prepared) return;
    // 上一版重渲染若还在跑：先让它落地，再作废（否则旧帧可能在新缓冲之后 publish）。
    await this.waitRenderSettled();
    this.jobSeq++;
    this.rebuildEpoch = nextEpoch(this.rebuildEpoch);
    this.rebuildPending = false;
    // 先关旧会话再还旧负片：顺序与 replaceImage 相同，避免引擎还握着已释放的缓冲。
    await this.closeCurrent();
    if (old !== null) await disposePrepared(old);
    this.prepared = prepared;
    this.preparedGen++;
    // 像素数据换了：片门裁切的缓存必须一起失效，否则 prepareBorderFrame 会拿旧缓冲重裁。
    this.uncroppedPrepared = null;
    this.cropFormat = '';
    this.cropPair = false;
    this.clearGateFrame();
    // 尺寸没变，但 raw 缓冲换了：裁切基线仍按当前 prepared 重建。
    this.rawSource = true;
    if (prepared.rawWb !== undefined) {
      this.rawWbTemp = prepared.rawWb.temp;
      this.rawWbTint = prepared.rawWb.tint;
    }
    this.imageWidth = prepared.width;
    this.imageHeight = prepared.height;
    this.imageDownscaled = prepared.downscaled;
    this.imageBudgetPixels = prepared.budgetPixels;
    this.imageBits = prepared.bits;
    AppStorage.setOrCreate<number>('bufferBits', prepared.bits);
    LogService.append(this.logPath, 'image',
      `raw-wb replace ${prepared.width}x${prepared.height} bits=${prepared.bits} ` +
        `wb=${this.rawWbTemp > 0 ? `${this.rawWbTemp}K/${this.rawWbTint}` : 'camera'}`);
    this.setOriginal(prepared);
    await this.prepareBorderFrame();
    await this.rebuildShoot();
    this.scheduleRecipeSave();
  }

  /** G9：界面拖动中的 RAW 白平衡（只改显示值；重解码由页面防抖后发起）。 */
  setRawWbDraft(temp: number, tint: number): void {
    const wb = normalizeRawWb({ temp: temp, tint: tint });
    this.rawWbTemp = wb.temp;
    this.rawWbTint = wb.tint;
  }

  /** G9：当前 RAW 白平衡快照（temp=0 = 相机白平衡）。 */
  rawWb(): RawWb {
    return { temp: this.rawWbTemp, tint: this.rawWbTint };
  }

  /** S6 的「允许 24MP 导出」：真值同时写在 AppStorage，单例直接同步过来。 */
  setAllow24mp(enabled: boolean): void {
    this.allow24mp = enabled;
  }
  /** S6 开关同步入口；持久化由 S6 写 preferences，这里只管可观察状态。 */
  setCardEnabled(enabled: boolean): void {
    this.cardEnabled = enabled;
  }

  /**
   * v0.48.3 / FR-140：统一的兼容闸（换胶片 / 换相纸 / 套配方共用）。
   * 规则本体在 `model/materials#ensureCompatiblePaper`（纯函数，可在 Node 单测）；
   * 这里只负责 toast / notice / 日志三件事，不重复写判断。
   * @param toast 用户主动换材料时为 true；打开项目/恢复配方时传 false（静默修，不打断）。
   */
  private ensureCompatible(filmId: string, paperId: string, toast: boolean = true): CompatResult {
    const fixed = ensureCompatiblePaper(filmId, paperId);
    if (fixed.changed) {
      if (toast) promptAction.showToast({ message: fixed.message });
      this.notice = fixed.message;
      LogService.append(this.logPath, 'materials',
        `auto_pair film=${filmId} print=${paperId}->${fixed.paperId}`);
    }
    return fixed;
  }

  /**
   * 换胶片。黑白/彩色不可交叉：目标胶片的工艺决定相纸，不兼容就自动配对并提示。
   * 胶片属于 SHOOT 层：撤销与切换都要整条重建（2.3 s）。
   */
  async switchFilm(id: string, force: boolean = false): Promise<void> {
    if (id === this.selectedFilmId && !force) return;
    const film = findFilm(id);
    if (film === null) return;
    if (!film.available) {
      this.notice = `${film.name} 不可选 · ${film.reason ?? '未开放'}`;
      return;
    }

    // v0.48.3 / FR-140：换胶片不再「拒绝 + 原地不动」，而是自动落到该胶片的默认相纸并
    // toast（用户原话口径：「「Tri-X 400」不支持彩纸，已切到 Multigrade IV RC」）。
    // 引擎调用前的最后一道闸，杜绝非法组合到达引擎。
    const fixed = this.ensureCompatible(film.id, this.selectedPaperId);
    const notice = fixed.changed ? fixed.message : '';
    const paper = findPaper(fixed.paperId) ?? defaultPaperFor(film);

    this.notice = notice;
    LogService.append(this.logPath, 'materials',
      `film=${film.id} print=${paper.id}${notice.length > 0 ? ' auto_pair' : ''}`);

    const before = this.stateSnapshot();
    // 胶片换了，颗粒/光晕量跟着换；后面的 rebuildShoot 会把这套值写进新会话。
    this.shoot = shootDefaultsFor(film);
    const next: Snapshot = {
      filmId: film.id,
      paperId: paper.id,
      print: before.print,
      shoot: this.shoot,
      localAdjust: before.localAdjust,
      frame: before.frame,
      // 调色不属于胶片/相纸，换材料时原样带过去。
      grade: before.grade,
      lgg: before.lgg,
      curves: before.curves,
      hsl: before.hsl,
      geometry: before.geometry,
      latitudeCurve: before.latitudeCurve,
      neutralManual: before.neutralManual
    };
    this.pushHistory({ snapshot: before, layer: 'shoot', label: '胶片' });
    await this.applySnapshot(next, 'shoot');
  }

  /** 换相纸。工艺不同不再「拒绝」：自动落到当前胶片的默认相纸并提示（v0.48.3 / FR-140）。 */
  async switchPaper(id: string): Promise<void> {
    if (id === this.selectedPaperId) return;
    const requested = findPaper(id);
    if (requested === null) return;
    if (!requested.available) {
      this.notice = `${requested.name} 不可选 · ${requested.reason ?? '未开放'}`;
      return;
    }
    // v0.48.3 / FR-140：统一走 ensureCompatible；不兼容时落回该胶片的默认相纸，
    // 不把非法组合送进引擎（原来这里是直接 return，用户点了没反应只看到一条灰提示）。
    const fixed = this.ensureCompatible(this.selectedFilmId, id);
    if (fixed.paperId === this.selectedPaperId) {
      // 默认相纸恰好就是当前这张：值不用改，提示已由 ensureCompatible 给出。
      return;
    }
    const paper = findPaper(fixed.paperId);
    if (paper === null) return;
    this.notice = fixed.changed ? fixed.message : '';
    LogService.append(this.logPath, 'materials', `film=${this.selectedFilmId} print=${paper.id}`);
    const before = this.stateSnapshot();
    const next: Snapshot = {
      filmId: before.filmId,
      paperId: paper.id,
      print: before.print,
      shoot: before.shoot,
      localAdjust: before.localAdjust,
      frame: before.frame,
      grade: before.grade,
      lgg: before.lgg,
      curves: before.curves,
      hsl: before.hsl,
      geometry: before.geometry,
      latitudeCurve: before.latitudeCurve,
      neutralManual: before.neutralManual
    };
    this.pushHistory({ snapshot: before, layer: 'print', label: '相纸' });
    await this.applySnapshot(next, 'print');
  }

  // -------------------------------------------------------------------------
  // 印相参数：拖动只改字段，松手 80 ms 防抖后才 setParams + reprint。
  // -------------------------------------------------------------------------

  setPrintDraft(key: PrintKey, uiValue: number): void {
    if (this.pendingSnapshot === null) this.pendingSnapshot = this.stateSnapshot();
    // 换算必须走 spec.scale（M/Y 是 40，其余是 1）：写死 `/ 40` 时新加的键会被缩小 40 倍，
    // 0.03 落成 0.00075、再被 PRINT_RANGE 夹回 0.002，滑杆看上去「拖了没反应」。
    const engineValue = engineOf(specOf(key), uiValue);
    const next = withPrint(this.printParams(), key, engineValue);
    this.exposure = next.print_exposure;
    this.mFilter = next.m_filter_shift;
    this.yFilter = next.y_filter_shift;
    this.preflash = next.preflash_exposure;
    this.cmHighlights = next.contrast_mask_highlights;
    this.cmShadows = next.contrast_mask_shadows;
    this.cmCore = next.contrast_mask_core;
    this.cmScale = next.contrast_mask_scale;
    this.glareAmount = next.glare_amount;
    this.scanBlur = next.scanner_lens_blur;
    this.cNeutral = next.c_filter_neutral;
    this.mNeutral = next.m_filter_neutral;
    this.yNeutral = next.y_filter_neutral;
    if (key === 'c_filter_neutral' || key === 'm_filter_neutral' || key === 'y_filter_neutral') {
      this.neutralManual = true;
    }
    this.markDirty();
  }

  /**
   * 印相层的开关（局部对比 / 白点校正 / 黑点校正）。
   * 与滑杆同一条重印路径：改字段 → dirty → commitPrint（80 ms 防抖）。
   */
  setPrintSwitch(key: PrintToggleKey, active: boolean): void {
    if (this.pendingSnapshot === null) this.pendingSnapshot = this.stateSnapshot();
    const next = withPrintFlag(this.printParams(), key, active);
    this.cmActive = next.contrast_mask_active;
    this.scanWhite = next.scanner_white_correction;
    this.scanBlack = next.scanner_black_correction;
    this.glareActive = next.glare_active;
    this.markDirty();
  }

  /** 放大机光源（字符串枚举）：与滑杆同一条重印路径。 */
  setPrintIlluminant(value: string): void {
    if (this.pendingSnapshot === null) this.pendingSnapshot = this.stateSnapshot();
    const next = withPrintIlluminant(this.printParams(), value);
    this.illuminant = next.enlarger_illuminant;
    this.markDirty();
  }

  /** 局部对比总开关：与四条印相参数同层，走同一条重印路径。 */
  setContrastMaskActive(active: boolean): void {
    if (this.pendingSnapshot === null) this.pendingSnapshot = this.stateSnapshot();
    this.cmActive = active;
    this.markDirty();
  }

  /** 滑杆松手 / ± 热区点击 / 双击归零都会走到这里。 */
  commitPrint(): void {
    if (this.commitTimer >= 0) clearTimeout(this.commitTimer);
    this.commitTimer = setTimeout(() => {
      this.commitTimer = -1;
      this.runPrintCommit();
    }, DEBOUNCE_MS);
  }

  private async runPrintCommit(): Promise<void> {
    const before = this.pendingSnapshot ?? this.stateSnapshot();
    this.pendingSnapshot = null;
    const next = this.stateSnapshot();
    if (sameSnapshot(before, next)) {
      this.dirty = false;
      return;
    }
    const ok = await this.pushPrintCommit();
    if (ok) this.pushHistory({ snapshot: before, layer: 'print', label: '印相' });
  }

  /** 把当前字段值发给引擎再重印一次；返回是否真的成了。 */
  private async pushPrintCommit(): Promise<boolean> {
    const next = this.printParams();
    const paperId = this.selectedPaperId;
    // 印相数值没变但 `neutralManual` 翻面（手调中性滤镜后拖回原值 / 撤销回未手调）
    // 同样会翻转默认态直出：不能在下面按「印相没变」早退，否则画面停在旧链上。
    const direct = this.sourceDirectWanted();
    if (samePrint(next, this.committedPrint) && paperId === this.committedPaperId &&
      direct === this.committedSourceDirect) {
      this.dirty = false;
      return false;
    }
    // MA-1：印相层已变，之前分享出去的那份 JPEG 不再代表画布。
    this.invalidateShare('print');
    const job = ++this.jobSeq;
    this.markDirty();
    try {
      if (!this.sessionOpen) {
        // 导出后按 A-2 销毁了会话：先整条重建（重建会带上当前印相参数），别再报「会话未建立」。
        // 这条分支真的是冷渲染，所以要上排队期锁（P0-1）；纯 PRINT 重印不上锁。
        this.markPendingRebuild();
        await this.rebuildShoot(job);
        if (this.dropStale(job)) return false;
        return this.renderState !== 'failed';
      }
      const delta = this.buildDelta(next, paperId, direct);
      if (this.mock) {
        await delay(20);
      } else {
        logParams(delta, 'layer=print');
        const reply = await setSessionParams(this.token, delta);
        if (this.dropStale(job)) return false;
        if (!reply.ok) {
          throw new Error(`${reply.stage ?? 'set_params'}: ${reply.error ?? 'failed'}`);
        }
        // 引擎说 shoot 全废了：我们自己也别再做"我还缓存着"的假设。
        if (reply.invalidated === 'shoot') this.liveReady = false;
        LogService.append(this.logPath, 'set_params',
          `${delta} invalidated=${reply.invalidated ?? '?'} ms=${(reply.ms ?? 0).toFixed(1)}`);
        // A6：换相纸 / 光源会让引擎按表重算中性滤镜，手调值要补发。
        if (delta.includes('"print_stock"') || delta.includes('"enlarger_illuminant"')) {
          await this.reconcileNeutral(job, reply.neutral);
          if (this.dropStale(job)) return false;
        }
      }
      if (this.dropStale(job)) return false;
      this.committedPrint = this.printParams();
      this.committedPaperId = paperId;
      this.committedSourceDirect = direct;
      const rendered = await this.renderLive(true, job);
      // 先停 creep 再判超车：否则被顶掉时留下一个每 140 ms 空转的 interval。
      this.stopCreep();
      if (this.dropStale(job)) return false;
      if (rendered) {
        // renderLive 把状态留在 'render'：冷分支（liveReady=false / invalidated:'shoot'）
        // 与模拟器分支的 report.reprint=0 都不自己收尾，必须在这里补齐（v0.34.1 B1）。
        // 漏了这一块 → renderingLock() 永挂、20 处 tapAllowed() 全拒，界面点不动。
        this.progressPct = 100;
        this.markRendered();
        // FR-102：收尾也只有一个口（endRender），不可能落回 render 态。
        this.endRender('full');
        this.frameState = 'done';
      }
      this.dirty = !rendered;
      this.scheduleRecipeSave();
      return rendered;
    } catch (error) {
      if (this.dropStale(job)) return false;
      this.dirty = false;
      this.markFailed();
      this.renderError = this.messageOf(error);
      this.fail('print', this.renderError, this.logPath);
      return false;
    }
  }

  private buildDelta(next: PrintParams, paperId: string, direct: boolean): string {
    const parts: string[] = [];
    if (paperId !== this.committedPaperId) parts.push(`"print_stock":"${paperId}"`);
    const changed = printDelta(next, this.committedPrint);
    if (changed.length > 2) parts.push(changed.slice(1, changed.length - 1));
    // 印相层动一下就可能离开默认态：键必须和印相 delta 同一次发，引擎才会
    // 重建 pipeline（非 live）并丢掉旧负片。
    if (direct !== this.committedSourceDirect) {
      parts.push(`"source_direct":${direct ? 'true' : 'false'}`);
    }
    return `{${parts.join(',')}}`;
  }

  // -------------------------------------------------------------------------
  // 几何层（v0.35.4，FR-107）：旋转 / 镜像 / 裁切 → 引擎八条 io.geometry.*
  //
  // ★ 为什么是「松手提交」而不是像调色那样边拖边算：八条键在 params.cpp 里全是
  //   `SHOOT` 层且 `live=false`，改一个字节就要重建负片（2.3 s）。拖动中每一帧都发
  //   一次 set_params 会让界面彻底卡死，所以拖动只改字段（`setGeometryDraft`），
  //   松手才 `commitGeometry()` → `DEBOUNCE_MS` → 一次 `set_params` + 一次重建。
  //
  // ★ 与 `cropPrepared()` 的分流（设计文档 §5.3）：几何非恒等时裁切交给引擎的
  //   `node_geometry`，`prepareBorderFrame()` 必须**跳过**自己的居中裁切分支，
  //   否则同一块画面被裁两次（裁切框叠乘、overscan 的形状判据也会对不上）。
  //   几何恒等时一切照旧 —— 这就是 A4 恒等锚点。
  // -------------------------------------------------------------------------

  /**
   * 当前显示帧（旋转之后用户看到的那一帧）的像素尺寸。
   * ★ 必须用**源图**尺寸，不能用 `this.width/height`（那是已发布的裁切后帧）：
   *   拿输出尺寸算裁切框 → 每次提交都缩一圈，滑杆会自己往下漂。
   *   mock 没有负片（`imageWidth` 还是 0），它恒以 900×600 画布起步，所以单独取。
   */
  geometryDisplayDims(): FrameDims {
    // v0.55.0 borderfix：片门取景烘进 `prepared` 后，`sourceWidth/Height` 是烘过的那张；
    // 用户裁切是相对**未裁源图**的，基准必须取未裁那份。没烘时与原来逐字相同。
    const base = this.gateBaked ? this.uncroppedPrepared : null;
    const sw = this.mock ? MOCK_WIDTH : (base !== null ? base.width : this.sourceWidth);
    const sh = this.mock ? MOCK_HEIGHT : (base !== null ? base.height : this.sourceHeight);
    return displayDims(sw, sh, this.geometry.quarterTurns);
  }

  /**
   * 片门比例（锁比例的基准）。取边框画幅的 ratio —— 引擎的形状判据
   * （`overscan.cpp:529-537`）只在开边框时生效，两边必须同一个基准，否则锁了比例也白锁。
   * 判据本身朝向无关（长/短），所以旋转 90° 后这里返回倒数即可。
   */
  geometryAspect(): number {
    const dims = this.geometryDisplayDims();
    return gateAspect(dims.width, dims.height,
      frameGateRatio(this.frame.overscan_format, this.frame.overscan_pair));
  }

  /** 裁切紧度 0..MAX_TIGHTEN（滑杆读数）。 */
  geometryTightness(): number {
    const dims = this.geometryDisplayDims();
    return tightnessOf(dims.width, dims.height, this.geometry.crop, this.geometryAspect());
  }

  /** 位置微调读数 -1..1（0 = 居中）。 */
  geometryPanX(): number {
    return panXOf(this.geometry.crop);
  }

  geometryPanY(): number {
    return panYOf(this.geometry.crop);
  }

  /** 几何是否已离开中性（UI 用它决定 chip 上要不要点个点、提示文案）。 */
  geometryActive(): boolean {
    return !isNeutralGeometry(this.geometry);
  }

  /** 拖动中：只改字段 + 置 dirty，**不渲染**。与 `setShootDraft` 共用 pendingSnapshot（同属 SHOOT 层）。 */
  setGeometryDraft(next: GeometryParams): void {
    const clamped = clampGeometry(next);
    if (sameGeometry(clamped, this.geometry)) return;
    if (this.pendingSnapshot === null) this.pendingSnapshot = this.stateSnapshot();
    this.geometry = clamped;
    this.markDirty();
  }

  /**
   * 旋转 90°（步进）。裁切框跟着画面一起转（`recropForTurns`），否则用户会觉得裁切被重置了。
   * 离散按钮 = 按下即松手，所以这里自己也调一次 `commitGeometry()`。
   */
  rotateQuarter(turns: number): void {
    const t = ((Math.round(turns) % 4) + 4) % 4;
    const crop: CropRect = displayCropFor(t,
      sourceCropFor(this.geometry.quarterTurns, this.geometry.crop, this.geometry.flipH, this.geometry.flipV),
      this.geometry.flipH, this.geometry.flipV);
    this.setGeometryDraft(withGeometry(this.geometry, { quarterTurns: t, crop: crop }));
    this.commitCompose();
  }

  /** 「自动按 EXIF 方向」= 回到 0°（导入侧已经按 EXIF 摆正过，见 `prepareSample`）。 */
  autoOrient(): void {
    if (this.geometry.quarterTurns === 0) {
      this.notice = '已经是自动方向了';
      return;
    }
    this.rotateQuarter(0);
  }

  setMirrorH(on: boolean): void {
    // 审计 H：裁切框按新的镜像重新投影，裁的仍是源图上同一块（见 `recropFor`）。
    this.setGeometryDraft(withGeometry(this.geometry, {
      flipH: on,
      crop: recropFor(this.geometry, this.geometry.quarterTurns, on, this.geometry.flipV)
    }));
    this.commitCompose();
  }

  setMirrorV(on: boolean): void {
    this.setGeometryDraft(withGeometry(this.geometry, {
      flipV: on,
      crop: recropFor(this.geometry, this.geometry.quarterTurns, this.geometry.flipH, on)
    }));
    this.commitCompose();
  }

  /**
   * 锁片门比例开关。关掉给提示：输出不再是片门形状，开边框时引擎会在 overscan 那步
   * 报 `not the ... gate's shape`（设计文档 §7.1）—— 这是**已知且被允许**的，不能只留一行报错。
   */
  setLockGate(on: boolean): void {
    this.setGeometryDraft(withGeometry(this.geometry, { lockGate: on }));
    this.notice = on
      ? '已锁片门比例：裁切框按画幅形状收放'
      : '关闭后会按片门形状再裁一次，画面可能与取景不同';
    this.commitCompose();
  }

  /** 裁切紧度（拖动中）：居中重算裁切框，位置微调保留不了（G 档只有「紧度 + 位置」两个自由度）。 */
  setGeometryTightness(tightness: number): void {
    const dims = this.geometryDisplayDims();
    const crop = centeredCrop(dims.width, dims.height, this.geometryAspect(), tightness);
    this.setGeometryDraft(withGeometry(this.geometry, { crop: crop }));
  }

  /**
   * 微调角度（拖动中）：−45..45，负值逆时针。`clampGeometry` 兜底夹取。
   * ★ 不走 `recropForTurns`：只有 90° 整转才换源帧坐标，任意角度是引擎在裁切框内转。
   * ★ 只改字段（`setGeometryDraft`），松手由调用方 `commitGeometry()` —— 这就是松手契约。
   */
  setGeometryRotation(deg: number): void {
    this.setGeometryDraft(withGeometry(this.geometry, { rotationDeg: deg }));
  }

  /** 位置微调（拖动中）：`axis` 0 = 左右，1 = 上下。 */
  setGeometryPan(axis: number, value: number): void {
    const crop = axis === 0
      ? panCrop(this.geometry.crop, value, this.geometryPanY())
      : panCrop(this.geometry.crop, this.geometryPanX(), value);
    this.setGeometryDraft(withGeometry(this.geometry, { crop: crop }));
  }

  /** 松手 / 离散按钮 → 先上锁（从点击那一刻就算显影中），防抖后走 SHOOT 那条重建链路。 */
  commitGeometry(): void {
    this.markPendingRebuild();
    if (this.geometryTimer >= 0) clearTimeout(this.geometryTimer);
    this.geometryTimer = setTimeout(() => {
      this.geometryTimer = -1;
      this.runGeometryCommit();
    }, DEBOUNCE_MS);
  }

  /**
   * v0.42.0 / UX 重构：构图控件（90° 旋转 / 翻转 / 角度 / 裁切）的**唯一提交出口**。
   * 页面只调这一个方法；它和边框/前期共用 `pushShootCommit()`，所以
   * `setFrameDraft('overscan_format', gate)` 与 `setGeometryDraft({crop})` 会在
   * **同一次 set_params** 里一起发出去 —— 这正是不再需要单独 commitFrame 的原因。
   */
  commitCompose(): void {
    this.commitGeometry();
  }

  /** 一次几何提交：与边框/前期共用 `pushShootCommit()`（同一次 set_params、同一次重建）。 */
  private async runGeometryCommit(): Promise<void> {
    const before = this.pendingSnapshot ?? this.stateSnapshot();
    this.pendingSnapshot = null;
    const next = this.stateSnapshot();
    if (sameSnapshot(before, next)) {
      this.dirty = false;
      this.clearPendingRebuild();
      // 几何回中性（或拖动没改值）时 `pushShootCommit` 会早退，但预览仍可能停在旧几何。
      this.invalidateGeoSource();
      return;
    }
    // v0.55.0 borderfix：边框开着且源图不是片门形状时，用户裁切变了 = 片门取景变了，
    // 要先换一份 `prepared`（见 `prepareBorderFrame()`）；换过图就整条重建，与 `runFrameCommit()` 同路。
    // 没换图（边框关 / 源图本身合片门 / 只改了翻转）时照旧只发 delta。
    const reframed = await this.prepareBorderFrame();
    if (reframed) {
      this.invalidateShare('geometry-reframe');
      await this.rebuildShoot();
      if (this.renderState === 'full') {
        this.pushHistory({ snapshot: before, layer: 'geometry', label: '几何' });
      }
      this.scheduleRecipeSave();
      this.invalidateGeoSource();
      return;
    }
    const ok = await this.pushShootCommit();
    if (ok) this.pushHistory({ snapshot: before, layer: 'geometry', label: '几何' });
    this.invalidateGeoSource();
  }

  // -------------------------------------------------------------------------
  // 调色层（v0.35.0，FR-104/105）：拖动只改字段，松手才提交；提交 = 只重跑调色，不进引擎。
  //
  // 与印相层的三处差别：
  //  ① 重跑不需要引擎（16bit 帧已在内存里，`latent.regrade` 就地重算 → 覆盖同一个 `.rgba`）；
  //  ② 因此它有自己的 `UndoLayer = 'grade'`，撤销一次调色不应触发 spk_render；
  //  ③ 参数不进 `spk_set_params`（引擎不认识这 6 个键，FR-104③），所以也没有 delta。
  // -------------------------------------------------------------------------

  /** 滑杆当前值（UI 单位 = 引擎单位，−100…100）。 */
  gradeValue(key: GradeKey): number {
    return getGrade(this.grade, key);
  }

  /**
   * LGG 滑杆当前值：**UI 单位 −100…100**（0 = 中性），由 `lggValueToUi` 从引擎量纲换算。
   * ★ UI 不直接看 0.5…2.0 的 gamma：滑杆上写「×1.41」或「0.0025」都没法读，
   *   统一成 −100…100，与六支同一种手感；换算只在 `model/gradeParams` 一处。
   */
  lggValue(key: LggKey): number {
    return lggValueToUi(key, getLgg(this.lgg, key));
  }

  /** LGG 拖动中：只改字段 + 置 dirty，不渲染（与 `setGradeDraft` 同一条规矩）。 */
  setLggDraft(key: LggKey, ui: number): void {
    const next = withLgg(this.lgg, key, lggUiToValue(key, ui));
    if (sameLgg(next, this.lgg)) return;
    if (this.gradePending === null) this.gradePending = this.stateSnapshot();
    this.lgg = next;
    this.markDirty();
  }

  /** 「重置本组」：这一组的 R/G/B 一起回中性，点一下就提交（一次点击 = 一步撤销）。 */
  resetLgg(group: LggGroup): void {
    const next = resetLggGroup(this.lgg, group);
    if (sameLgg(next, this.lgg)) return;
    if (this.gradePending === null) this.gradePending = this.stateSnapshot();
    this.lgg = next;
    this.markDirty();
    this.commitGrade();
  }

  /** 曲线当前值（UI 用：5 个数，y ∈ 0…1）。拖动中读它画折线。 */
  curvePoints(ch: CurveChannel): number[] {
    return curveOf(this.curves, ch);
  }

  /**
   * 曲线拖动中：只改字段 + 置 dirty，**不渲染**（与 `setGradeDraft` 同一条规矩）。
   * `withCurvePoint` 里已经做了「端点锁定 + 邻居夹住 + 单调修正」，所以这里不需要再判。
   */
  setCurveDraft(ch: CurveChannel, index: number, x: number, y: number): void {
    // v0.44.2：x 走显式参数（原来靠模块级侧信道）。
    const next = withCurvePoint(this.curves, ch, index, y, x);
    if (sameCurves(next, this.curves)) return;
    if (this.gradePending === null) this.gradePending = this.stateSnapshot();
    this.curves = next;
    this.markDirty();
  }

  /** 「重置本通道」/「重置曲线」：点一下就提交（一次点击 = 一步撤销）。 */
  resetCurveChannel(ch: CurveChannel): void {
    const next = resetCurve(this.curves, ch);
    if (sameCurves(next, this.curves)) return;
    if (this.gradePending === null) this.gradePending = this.stateSnapshot();
    this.curves = next;
    this.markDirty();
    this.commitGrade();
  }

  /** HSL 当前值（UI 单位：色相 ±30°、饱和/明度 −100…100）。 */
  hslValue(band: number, attr: HslAttr): number {
    return getHsl(this.hsl, band, attr);
  }

  /** HSL 拖动中：只改字段 + 置 dirty，**不渲染**（与 `setLggDraft` 同一条规矩）。 */
  setHslDraft(band: number, attr: HslAttr, ui: number): void {
    const next = withHslBand(this.hsl, band, attr, ui);
    if (sameHsl(next, this.hsl)) return;
    if (this.gradePending === null) this.gradePending = this.stateSnapshot();
    this.hsl = next;
    this.markDirty();
  }

  /** 「重置本带」：这一带的色相/饱和/明度一起回中性，点一下就提交。 */
  resetHsl(band: number): void {
    const next = resetHslBand(this.hsl, band);
    if (sameHsl(next, this.hsl)) return;
    if (this.gradePending === null) this.gradePending = this.stateSnapshot();
    this.hsl = next;
    this.markDirty();
    this.commitGrade();
  }

  /** 六杆 / LGG / 曲线 / HSL 任一非中性（只给日志的 `enabled=` 用）。 */
  private gradeActive(): boolean {
    return !isNeutralGrade(this.grade) || !isNeutralLgg(this.lgg) || !isNeutralCurves(this.curves) ||
      !isNeutralHsl(this.hsl);
  }

  /**
   * 拖动中：只改字段 + 置 dirty，**不渲染**（与 `setPrintDraft` 同一条规矩）。
   * 拖回原值时连 dirty 都不置：否则松手后要白跑一趟（还会在撤销栈里留一步空提交）。
   */
  setGradeDraft(key: GradeKey, value: number): void {
    const next = withGrade(this.grade, key, value);
    if (sameGrade(next, this.grade)) return;
    if (this.gradePending === null) this.gradePending = this.stateSnapshot();
    this.grade = next;
    this.markDirty();
  }

  /** 松手 / ± / 双击归零 → 80 ms 防抖后提交。拖动期间一次都不重建。 */
  commitGrade(): void {
    if (this.gradeTimer >= 0) clearTimeout(this.gradeTimer);
    this.gradeTimer = setTimeout(() => {
      this.gradeTimer = -1;
      this.runGradeCommit();
    }, DEBOUNCE_MS);
  }

  private async runGradeCommit(): Promise<void> {
    const before = this.gradePending ?? this.stateSnapshot();
    this.gradePending = null;
    const next = this.grade;
    const nextLgg = this.lgg;
    const nextCurves = this.curves;
    const nextHsl = this.hsl;
    // 六杆 / LGG / 曲线 / HSL 是同一个提交单元：四者都回到已提交值才算「白拖一圈」。
    if (sameGrade(next, this.committedGrade) && sameLgg(nextLgg, this.committedLgg) &&
      sameCurves(nextCurves, this.committedCurves) && sameHsl(nextHsl, this.committedHsl)) {
      // 拖了一圈又回到已提交的值：不渲染、不进历史。
      this.dirty = false;
      return;
    }
    // 调色从「非中性」回到「全中性」会翻转默认态直出：这是 SHOOT 层、非 live 的
    // `io.source_direct`，调色快路径（regrade）不经过引擎参数，必须整条重建才能
    // 让胶片/印相链真正退出（或重新进入）。反向（中性 → 非中性）同理。
    if (this.sourceDirectWanted() !== this.committedSourceDirect) {
      this.invalidateShare('grade');
      this.markPendingRebuild();
      await this.rebuildShoot();
      if (this.renderState !== 'failed') {
        this.committedGrade = next;
        this.committedLgg = nextLgg;
        this.committedCurves = nextCurves;
        this.committedHsl = nextHsl;
        this.pushHistory({ snapshot: before, layer: 'grade', label: '调色' });
      }
      this.scheduleRecipeSave();
      return;
    }
    const ok = await this.regradeLive('grade');
    if (ok) {
      this.committedGrade = next;
      this.committedLgg = nextLgg;
      this.committedCurves = nextCurves;
      this.committedHsl = nextHsl;
      this.pushHistory({ snapshot: before, layer: 'grade', label: '调色' });
    }
    this.scheduleRecipeSave();
  }

  /**
   * 只重跑调色。返回画面是否真的发布了。
   * ★ 锚点 A6：这条路径里**没有** `setSessionParams`，也没有 `latent.render`；
   *   缓存不在时才会降级成一次 `renderLive(true)`（日志里会多一行 `regrade … no cache`）。
   */
  private async regradeLive(reason: string): Promise<boolean> {
    // MA-1：调色提交后，旧分享图已经不对应当前画面。
    this.invalidateShare('grade');
    const job = ++this.jobSeq;
    const started = Date.now();
    const grade = gradeToArray(this.grade);
    const lgg = lggToArray(this.lgg);
    const curves = curveToArray(this.curves);
    const hsl = hslToArray(this.hsl);
    if (this.mock) {
      // 模拟器没有 Vulkan：那张假图就地过一遍**同一支**核（8→16→8，中性逐字节不变）。
      if (this.pixmap === null && !this.liveReady) return false;
      const width = MOCK_WIDTH;
      const height = MOCK_HEIGHT;
      await delay(20);
      if (this.dropStale(job)) return false;
      const buffer = mockFrame(width, height, this.printParams(), true);
      gradeRgba8(buffer, width, height, grade, lgg, curves, hsl);
      // 几何也要重跑：调色是**就地重算**，不重建负片，但 mock 帧是从头画的，
      // 不补这一步会把旋转/裁切后的画面变回未几何的原帧（真机路径没有这个问题）。
      const geo = mockGeometryFrame(buffer, width, height, this.geometry);
      this.publishFrame(geo.buffer, geo.width, geo.height, Date.now() - started, 0,
        geo.width * geo.height * 4, '');
      this.dirty = false;
      this.markRendered();
      LogService.append(this.logPath, 'graded',
        `reason=${reason} mock=1 ${width}x${height} grade_ms=${Date.now() - started} ` +
        `enabled=${this.gradeActive() ? 1 : 0} lgg=[${lgg.join(',')}] ` +
        `curves=[${curves.join(',')}] hsl=[${hsl.join(',')}]`);
      return true;
    }
    if (!this.sessionOpen) {
      // 导出后按 A-2 销毁了会话：和印相层一样先整条重建（重建会带上当前调色）。
      this.markPendingRebuild();
      await this.rebuildShoot();
      return this.renderState !== 'failed';
    }
    try {
      // v0.54.1 / B3：调色快路径同样走内存帧（滑杆每松手一次就一帧，比 render 更值得去盘）。
      const report = await regradeSession(this.token, 'live', grade, this.logPath, lgg, curves,
        hsl, true);
      if (this.dropStale(job)) return false;
      if (!report.ok) {
        if (report.stage === 'cache') {
          // 没有 16bit 缓存：native 只给 live 档留缓存，**任何非 live 档渲染**（导出 / 分享走
          // tier=preview|full）都会把它清掉（napi_init.cpp `keep_grade16` 分支）；帧超过
          // kGradeCacheMaxBytes 也不留。这是预期行为——降级成一次 live 重印，画面照样对，
          // 重印会顺手把缓存补回来，下一次调色就重新命中。v0.55.0 6b：措辞写清楚，别读成故障。
          LogService.append(this.logPath, 'regrade',
            `${reason}: live 16-bit cache empty (expected after an export/share render or ` +
            `an over-cap frame), doing one live reprint to refill it`);
          const fallback = await this.renderLive(true, job);
          this.dirty = !fallback;
          return fallback;
        }
        throw new Error(`${report.stage ?? 'regrade'}: ${report.error ?? 'failed'}`);
      }
      const width = report.width ?? 0;
      const height = report.height ?? 0;
      if (width <= 0 || height <= 0) throw new Error('regrade 未返回尺寸');
      const rgbaPath = report.rgba_path ?? `${this.logPath}.rgba`;
      const memoryFrame = takeLiveFrame(this.token);
      const buffer = memoryFrame !== null ? memoryFrame : this.readRgba(rgbaPath);
      this.publishFrame(buffer, width, height, report.elapsed_ms ?? 0, 0,
        report.total_bytes ?? 0, rgbaPath);
      this.dirty = false;
      this.markRendered();
      this.frameState = 'done';
      LogService.append(this.logPath, 'graded',
        `reason=${reason} ${width}x${height} grade_ms=${(report.grade_ms ?? 0).toFixed(1)} ` +
        `wall_ms=${Date.now() - started} enabled=${this.gradeActive() ? 1 : 0} ` +
        `lgg=[${lgg.join(',')}] curves=[${curves.join(',')}] hsl=[${hsl.join(',')}]`);
      return true;
    } catch (error) {
      if (this.dropStale(job)) return false;
      this.dirty = false;
      this.markFailed();
      this.renderError = this.messageOf(error);
      this.fail('grade', this.renderError, this.logPath);
      return false;
    }
  }

  /** 读一帧 `.rgba` 到内存（preview 与 regrade 共用；`renderLive` 里原来是内联的）。 */
  private readRgba(rgbaPath: string): ArrayBuffer {
    const file = fs.openSync(rgbaPath, fs.OpenMode.READ_ONLY);
    try {
      const size = fs.statSync(rgbaPath).size;
      const buffer = new ArrayBuffer(size);
      fs.readSync(file.fd, buffer);
      return buffer;
    } finally {
      fs.closeSync(file);
    }
  }

  /** 自动曝光：spk_solve("exposure") 算完当作一次 PRINT 层改动提交。 */
  setAutoExposure(on: boolean): void {
    this.autoExposureOn = on;
    if (on) this.runSolve('exposure');
  }

  /** 滤镜包：把 M/Y 归零到中性，同样走 PRINT 层提交。 */
  applyFilterPack(): void {
    this.runSolve('filter_pack');
  }

  private async runSolve(target: string): Promise<void> {
    const job = this.jobSeq;
    if (this.pendingSnapshot === null) this.pendingSnapshot = this.stateSnapshot();
    const base = this.printParams();
    try {
      let solved: PrintParams = base;
      if (this.mock) {
        if (target === 'filter_pack') {
          solved = withPrint(withPrint(base, 'm_filter_shift', 0), 'y_filter_shift', 0);
        } else {
          solved = withPrint(base, 'print_exposure', 1.0);
        }
        await delay(60);
      } else {
        if (!this.sessionOpen) throw new Error('会话未建立');
        const report = await solveSession(this.token, target);
        const why = solveFailure(report);
        if (why.length > 0) throw new Error(`${report.stage ?? 'solve'}: ${why}`);
        solved = solvedFrom(report, base);
        LogService.append(this.logPath, 'solve', `${target} ${(report.ms ?? 0).toFixed(1)} ms`);
      }
      if (this.dropStale(job)) return;
      this.exposure = solved.print_exposure;
      this.mFilter = solved.m_filter_shift;
      this.yFilter = solved.y_filter_shift;
      this.preflash = solved.preflash_exposure;
      this.markDirty();
      this.commitPrint();
    } catch (error) {
      this.notice = `解得失败 · ${this.messageOf(error)}`;
      this.pendingSnapshot = null;
    }
  }

  // -------------------------------------------------------------------------
  // FR-14 场景宽容度：一键测量（M4）
  // -------------------------------------------------------------------------

  /**
   * 「一键测量场景」：量当前这张照片，把 `fit.params_delta` 当一次 SHOOT 提交。
   *
   * 分两半发：界面管得到的四个键走 `ShootParams`（滑杆/开关要跟手），
   * 解算出来的 norm / knee / max_lift 走 `latitudeCurvePending`（界面没有滑杆）。
   * 为什么不当一次 delta 发：`shootDelta` 是「界面值 → delta」的唯一出口，
   * 把引擎解出来的值塞进界面状态会让量程/精度两套数打架。
   */
  async measureLatitude(): Promise<void> {
    if (this.latitudeBusy) return;
    if (!this.sessionOpen) {
      this.notice = '会话还没建立，等首帧出来再测';
      return;
    }
    if (this.mock) {
      this.notice = '模拟器没有引擎，量不了宽容度';
      return;
    }
    const job = this.jobSeq;
    const before = this.stateSnapshot();
    this.pendingSnapshot = null;
    this.latitudeBusy = true;
    try {
      const report = await measureSceneLatitude(this.token, '{}');
      const why = latitudeFailure(report);
      if (why.length > 0) throw new Error(why);
      if (this.dropStale(job)) return;
      const fit = report.result === undefined ? undefined : report.result.fit;
      const delta = fit === undefined ? undefined : fit.params_delta;
      if (fit === undefined || fit.valid !== true || delta === undefined) {
        // 拟合被拒不当错误：最常见的原因是这张照片本来就在材料宽容度里。
        this.notice = `无需压缩 · ${latitudeRefusal(report)}`;
        LogService.append(this.logPath, 'scene_latitude', `refused ${latitudeRefusal(report)}`);
        return;
      }
      const hi = delta.scene_latitude_highlight_room;
      const sh = delta.scene_latitude_shadow_room;
      const ro = delta.scene_latitude_rolloff;
      const curve = latitudeCurveDelta(delta);
      // 改前值：界面四项 + 解算键，撤销时原样写回（knee 不在撤销快照里，所以两边都要记）。
      this.latitudePrevShoot = this.shoot;
      this.latitudePrevCurve = this.latitudeCurve;
      this.latitudeCurve = curve;
      this.latitudeCurvePending = curve;
      this.shoot = withShoot(withShoot(withShoot(withShoot(this.shoot,
        'scene_latitude_active', delta.scene_latitude_active === true),
        'scene_latitude_highlight_room', hi === undefined ? 0 : hi),
        'scene_latitude_shadow_room', sh === undefined ? 0 : sh),
        'scene_latitude_rolloff', ro === undefined ? this.shoot.scene_latitude_rolloff : ro);
      this.markDirty();
      const ok = await this.pushShootCommit();
      if (this.dropStale(job)) return;
      if (!ok) {
        // 量出来了但没提交上（重建失败）：不把 latitudeMeasured 置真，
        // 否则按钮会显示「撤销测量」，而实际上画面上什么都没有变。
        this.notice = `测量到了但没提交上 · ${this.renderError}`;
        return;
      }
      this.pushHistory({ snapshot: before, layer: 'shoot', label: '宽容度测量' });
      this.latitudeMeasured = true;
      const stops = report.result === undefined || report.result.medium === undefined
        ? 0 : report.result.medium.latitude_stops;
      this.notice = `已测 ${stops.toFixed(1)} 档 · 高光收 ${(hi ?? 0).toFixed(1)} / ` +
        `阴影提 ${(sh ?? 0).toFixed(1)} 档 · ${(report.ms ?? 0).toFixed(0)} ms`;
      LogService.append(this.logPath, 'scene_latitude',
        `stops=${stops.toFixed(2)} curve=${curve} ms=${(report.ms ?? 0).toFixed(1)}`);
    } catch (error) {
      if (this.dropStale(job)) return;
      this.notice = `测量失败 · ${this.messageOf(error)}`;
      // 一半写进界面一半没提交的话，下回点开的是旧值，把「改前值」也清掉。
      this.latitudePrevShoot = null;
      this.latitudePrevCurve = this.latitudeCurve;
    } finally {
      this.latitudeBusy = false;
    }
  }

  /** 「撤销测量」：把测量前那四个界面键和解算键原样写回（同一条 SHOOT 提交）。 */
  async undoLatitude(): Promise<void> {
    if (this.latitudeBusy) return;
    const prev = this.latitudePrevShoot;
    if (prev === null) return;
    if (!this.sessionOpen) {
      this.notice = '会话还没建立，撤不回去';
      return;
    }
    const job = this.jobSeq;
    const before = this.stateSnapshot();
    this.pendingSnapshot = null;
    this.latitudeBusy = true;
    try {
      this.shoot = prev;
      this.latitudeCurve = this.latitudePrevCurve;
      this.latitudeCurvePending = this.latitudePrevCurve;
      this.latitudePrevShoot = null;
      this.latitudeMeasured = false;
      this.markDirty();
      const ok = await this.pushShootCommit();
      if (this.dropStale(job)) return;
      if (ok) this.pushHistory({ snapshot: before, layer: 'shoot', label: '撤销测量' });
      this.notice = ok ? '已撤销测量，宽容度回到测量前' : '撤销没跑成，再点一次';
      LogService.append(this.logPath, 'scene_latitude', `undo ok=${ok} curve=${this.latitudeCurve}`);
    } catch (error) {
      if (this.dropStale(job)) return;
      this.notice = `撤销失败 · ${this.messageOf(error)}`;
    } finally {
      this.latitudeBusy = false;
    }
  }

  // -------------------------------------------------------------------------
  // 前期参数（SHOOT 层）：改任一字段都要重建负片，80 ms 防抖合并连续改动。
  // -------------------------------------------------------------------------

  /** 开关类 key 的读数。 */
  shootOn(key: ShootKey): boolean {
    const value = getShoot(this.shoot, key);
    if (typeof value === 'boolean') return value;
    if (typeof value === 'number') return value > 0;
    return value.length > 0;
  }

  /** 滑杆读的是引擎单位；Bool key 给 0/1，换算交给 shootParams 的 spec。 */
  shootValue(key: ShootKey): number {
    const value = getShoot(this.shoot, key);
    if (typeof value === 'boolean') return value ? 1 : 0;
    if (typeof value === 'number') return value;
    return 0;
  }

  /** 字符串类 SHOOT key（当前只有 `auto_exposure_method`）。 */
  shootText(key: ShootKey): string {
    const value = getShoot(this.shoot, key);
    return typeof value === 'string' ? value : '';
  }

  setShootDraft(key: ShootKey, value: number | boolean | string): void {
    if (this.pendingSnapshot === null) this.pendingSnapshot = this.stateSnapshot();
    // 手改宽容度 = 用户接管了曲线：测量那次的「改前值」不再可用，
    // 否则再点「撤销测量」会默默抹掉这几下调整。
    if (key.indexOf('scene_latitude') === 0) {
      this.latitudeMeasured = false;
      this.latitudePrevShoot = null;
    }
    this.shoot = withShoot(this.shoot, key, value);
    this.markDirty();
  }

  /** 开关/滑杆都走这里：80 ms 内连续改的多个 SHOOT 字段合并成一次 delta。 */
  commitShoot(): void {
    // v0.34.8 P0-1：从**点击这一刻**就算「显影中」。防抖 180 ms + set_params 到
    // `runRebuild()` 置 `open` 之间原本有 0.2–0.4 s 既不锁也不提示（测试报告 §7.2）。
    // 真正无变化时由 `runShootCommit()` / `pushShootCommit()` 的早退分支收回去。
    this.markPendingRebuild();
    if (this.shootTimer >= 0) clearTimeout(this.shootTimer);
    this.shootTimer = setTimeout(() => {
      this.shootTimer = -1;
      this.runShootCommit();
    }, DEBOUNCE_MS);
  }

  // -------------------------------------------------------------------------
  // 局部调整（LOCAL 层）：与 SHOOT 同一条重建链路，独立撤销层。
  // -------------------------------------------------------------------------

  localOn(): boolean {
    return this.localAdjust.active;
  }

  localShape(): number {
    return this.localAdjust.shape;
  }

  /** 滑杆读数（引擎单位 = UI 单位）。 */
  localValue(key: LocalAdjustSliderKey): number {
    if (key === 'centerX') return this.localAdjust.centerX;
    if (key === 'centerY') return this.localAdjust.centerY;
    if (key === 'angle') return this.localAdjust.angle;
    if (key === 'length') return this.localAdjust.length;
    if (key === 'feather') return this.localAdjust.feather;
    if (key === 'temp') return this.localAdjust.temp;
    if (key === 'sat') return this.localAdjust.sat;
    return this.localAdjust.ev;
  }

  /** 双击归零的目标值。 */
  localNeutral(key: LocalAdjustSliderKey): number {
    if (key === 'centerX') return NEUTRAL_LOCAL_ADJUST.centerX;
    if (key === 'centerY') return NEUTRAL_LOCAL_ADJUST.centerY;
    if (key === 'angle') return NEUTRAL_LOCAL_ADJUST.angle;
    if (key === 'length') return NEUTRAL_LOCAL_ADJUST.length;
    if (key === 'feather') return NEUTRAL_LOCAL_ADJUST.feather;
    if (key === 'temp') return NEUTRAL_LOCAL_ADJUST.temp;
    if (key === 'sat') return NEUTRAL_LOCAL_ADJUST.sat;
    return NEUTRAL_LOCAL_ADJUST.ev;
  }

  setLocalActive(on: boolean): void {
    if (this.pendingSnapshot === null) this.pendingSnapshot = this.stateSnapshot();
    this.localAdjust = withLocalAdjust(this.localAdjust, 'active', on);
    this.markDirty();
  }

  setLocalShape(shape: number): void {
    if (this.pendingSnapshot === null) this.pendingSnapshot = this.stateSnapshot();
    this.localAdjust = withLocalAdjust(this.localAdjust, 'shape', shape);
    this.markDirty();
  }

  /** 拖动中只改字段；松手 `commitLocal()` 防抖一次 set_params + 重建。 */
  setLocalDraft(key: LocalAdjustSliderKey, value: number): void {
    if (this.pendingSnapshot === null) this.pendingSnapshot = this.stateSnapshot();
    this.localAdjust = withLocalAdjust(this.localAdjust, key, value);
    this.markDirty();
  }

  commitLocal(): void {
    this.markPendingRebuild();
    if (this.localTimer >= 0) clearTimeout(this.localTimer);
    this.localTimer = setTimeout(() => {
      this.localTimer = -1;
      this.runLocalCommit();
    }, DEBOUNCE_MS);
  }

  private async runLocalCommit(): Promise<void> {
    const before = this.pendingSnapshot ?? this.stateSnapshot();
    this.pendingSnapshot = null;
    const next = this.stateSnapshot();
    if (sameSnapshot(before, next)) {
      this.dirty = false;
      this.clearPendingRebuild();
      return;
    }
    const ok = await this.pushShootCommit();
    if (ok) this.pushHistory({ snapshot: before, layer: 'local', label: '局部' });
  }

  // -------------------------------------------------------------------------
  // 边框 / 日期背印（SHOOT 层，实验性）：与前期参数同一条重建链路。
  // -------------------------------------------------------------------------

  /** 开关类 key 的读数。 */
  frameOn(key: FrameKey): boolean {
    const value = getFrame(this.frame, key);
    if (typeof value === 'boolean') return value;
    if (typeof value === 'number') return value > 0;
    return value.length > 0;
  }

  /** 滑杆读引擎单位（边框滑杆的 scale 都是 1）。 */
  frameNum(key: FrameKey): number {
    const value = getFrame(this.frame, key);
    return typeof value === 'number' ? value : 0;
  }

  /** 文本类 key（片边字 / 背印文字）。 */
  frameText(key: FrameKey): string {
    const value = getFrame(this.frame, key);
    return typeof value === 'string' ? value : '';
  }

  /** UI 只走这里改边框：不直接碰 `this.frame`，否则撤销的 before 快照会丢。 */
  setFrameDraft(key: FrameKey, value: number | boolean | string): void {
    if (this.pendingSnapshot === null) this.pendingSnapshot = this.stateSnapshot();
    // v0.49.1 F2：离开双帧前先记下「裁切框是双帧锁的 37:24」。withFrame 会把
    // overscan_pair 自动清掉，事后再判就看不到这个状态了。
    const hadPairCrop = this.cropPair;
    this.frame = withFrame(this.frame, key, value);
    // v0.49.0 审查 M2：双帧开启时裁切必须锁死 37:24，否则引擎把拼版画布整幅拉伸。
    // 只夹裁切框，不重置旋转/镜像；越界部分以原框中心为锚点收回。
    if (key === 'overscan_pair' && value === true) {
      const dims = this.geometryDisplayDims();
      const aspect = this.gateAspect(dims.width, dims.height,
        frameGateRatio('135_half', true));
      const fitted = fitCropToAspect(this.geometry.crop, dims.width, dims.height, aspect);
      this.setGeometryDraft({
        quarterTurns: this.geometry.quarterTurns,
        rotationDeg: this.geometry.rotationDeg,
        flipH: this.geometry.flipH,
        flipV: this.geometry.flipV,
        crop: fitted,
        lockGate: this.geometry.lockGate,
        keystone: this.geometry.keystone
      });
    } else if (key === 'overscan_pair' && value === false) {
      // v0.49.1 F2：关掉双帧必须同时把裁切复位到**单片门**（横幅 24:18 / 竖幅 18:24）。
      // 原来只把 pair 置 false，37:24 的 crop_h 残留在 geometry 里，引擎拿 24×18 的
      // 单窗片门去量 37:24 的画布 → `status=-5 gate's shape (24 x 18)`。
      this.resetCropToGate(this.frame.overscan_format);
    } else if (key === 'overscan_format' && hadPairCrop) {
      // 双帧状态下换画幅：withFrame 已清 pair，同样不能把 37:24 的裁切留给新片门。
      this.resetCropToGate(this.frame.overscan_format);
    }
    this.markDirty();
  }

  /** 把裁切框按指定画幅的单片门比例居中复位（保留旋转 / 镜像 / 锁门开关）。 */
  private resetCropToGate(format: string): void {
    const dims = this.geometryDisplayDims();
    const aspect = this.gateAspect(dims.width, dims.height, frameRatioFor(format));
    const crop = centeredCrop(dims.width, dims.height, aspect, 0);
    this.setGeometryDraft({
      quarterTurns: this.geometry.quarterTurns,
      rotationDeg: this.geometry.rotationDeg,
      flipH: this.geometry.flipH,
      flipV: this.geometry.flipV,
      crop: crop,
      lockGate: this.geometry.lockGate,
      keystone: this.geometry.keystone
    });
  }

  /** 开关/画幅/滑杆都走这里：80 ms 内连续改的多个键合并成一次 delta。 */
  commitFrame(): void {
    // P0-1：边框也是 SHOOT 层重建，同样从点击那一刻上锁（无变化时在 runFrameCommit 早退里收回）。
    this.markPendingRebuild();
    if (this.frameTimer >= 0) clearTimeout(this.frameTimer);
    this.frameTimer = setTimeout(() => {
      this.frameTimer = -1;
      this.runFrameCommit();
    }, DEBOUNCE_MS);
  }

  /** 「换一组随机」：两个 seed 各取一次 31 位随机数，跟桌面版同一范围。 */
  randomizeFrameSeeds(): void {
    this.setFrameDraft('overscan_camera_seed', Math.floor(Math.random() * 2147483647));
    this.setFrameDraft('overscan_frame_seed', Math.floor(Math.random() * 2147483647));
    this.commitFrame();
  }

  /** 换胶片后重置为新胶片的默认值；面板的「按胶片默认」按钮也走这里。 */
  resetShootToFilmDefaults(): void {
    // 先记回退点，否则"按胶片默认"会把重置后的状态当成 before，delta 为空什么也不发。
    if (this.pendingSnapshot === null) this.pendingSnapshot = this.stateSnapshot();
    this.shoot = shootDefaultsFor(this.film);
    this.markDirty();
  }

  private async runShootCommit(): Promise<void> {
    const before = this.pendingSnapshot ?? this.stateSnapshot();
    this.pendingSnapshot = null;
    const next = this.stateSnapshot();
    if (sameSnapshot(before, next)) {
      this.dirty = false;
      this.clearPendingRebuild();
      return;
    }
    const ok = await this.pushShootCommit();
    if (ok) this.pushHistory({ snapshot: before, layer: 'shoot', label: '前期' });
  }

  /**
   * 边框提交：先裁后开。
   * 1) 画幅/开关变了且当前负片比例不合 → `prepareBorderFrame()` 换一份 prepared；
   * 2) 换过图就整条重建（复用 `rebuildShoot`，走 `beginOpen`/`dropStale` 保护）；
   * 3) 没换图就只发 delta（复用 `pushShootCommit`，它已把边框键并进同一份 delta）。
   */
  private async runFrameCommit(): Promise<void> {
    const before = this.pendingSnapshot ?? this.stateSnapshot();
    this.pendingSnapshot = null;
    const next = this.stateSnapshot();
    if (sameSnapshot(before, next)) {
      this.dirty = false;
      this.clearPendingRebuild();
      return;
    }
    const recur = await this.prepareBorderFrame();
    if (recur) {
      // MA-1：换图路径不吃 pushShootCommit，必须在这里单独失效分享 uri。
      this.invalidateShare('frame-rebuild');
      // 图像换了：会话必须重开，参数（含边框 15 键）随 syncParams 整份写进去。
      await this.rebuildShoot();
      if (this.renderState === 'full') {
        this.pushHistory({ snapshot: before, layer: 'shoot', label: '边框' });
      }
      this.scheduleRecipeSave();
      return;
    }
    const ok = await this.pushShootCommit();
    if (ok) this.pushHistory({ snapshot: before, layer: 'shoot', label: '边框' });
  }

  /** SHOOT delta → setParams，引擎确认 invalidated=shoot 后冷渲染一帧（旧帧保留）。 */
  private async pushShootCommit(): Promise<boolean> {
    const next = this.shoot;
    // 宽容度的解算键（norm / knee / max_lift）只在测量/撤销那一次带上：
    // 它们已经在引擎里了，每次都重发只会把 delta 日志刷满。
    const curve = this.latitudeCurvePending;
    this.latitudeCurvePending = '';
    // 前期 8 键 + 边框 15 键 + 几何 8 键共用同一次 setParams：引擎只认一次 invalidated。
    // 中性几何的 delta 是 '{}'，merge 后等于没发（A4：中性一个几何键都不进 set_params）。
    // 默认态直出跟着这一份走：边框/局部/宽容度一动，条件就可能翻面。
    const direct = this.sourceDirectWanted();
    const delta = mergeDelta(mergeDelta(mergeDelta(mergeDelta(mergeDelta(shootDelta(next, this.committedShoot),
      this.frameDeltaOrEmpty()), geometryDelta(this.sessionGeometry(), this.committedGeometry)),
      localDelta(this.localAdjust, this.committedLocalAdjust)), curve),
      this.sourceDirectDelta(direct));
    // 这份 delta 是按哪个「边框开关」算的：成功后连同 committedFrame 一起回写。
    const frameOn = this.frameSettingOn();
    if (delta === '{}') {
      // 空 delta = 引擎里的边框已经与「当前开关下的目标」一致，开关基线可以直接跟上。
      this.committedFrameOn = frameOn;
      this.dirty = false;
      this.clearPendingRebuild();
      return false;
    }
    // MA-1：前期/边框/几何/局部任一键变了，分享 uri 都失效。
    this.invalidateShare('shoot');
    const job = ++this.jobSeq;
    this.markDirty();
    try {
      if (!this.sessionOpen) throw new Error('会话未建立');
      if (this.mock) {
        await delay(24);
        // 模拟器上没有引擎：分类由 delta 只含 SHOOT 键保证，真机分支会打引擎的 invalidated。
        LogService.append(this.logPath, 'set_params', `${delta} keys=shoot mock=1`);
      } else {
        logParams(delta, 'layer=shoot');
        const reply = await setSessionParams(this.token, delta);
        if (this.dropStale(job)) return false;
        if (!reply.ok) {
          throw new Error(`${reply.stage ?? 'set_params'}: ${reply.error ?? 'failed'}`);
        }
        LogService.append(this.logPath, 'set_params',
          `${delta} invalidated=${reply.invalidated ?? '?'} ms=${(reply.ms ?? 0).toFixed(1)}`);
        // 负片废了：下一次不能再假装能 reprint。
        if (reply.invalidated === 'shoot') this.liveReady = false;
      }
      if (this.dropStale(job)) return false;
      this.committedShoot = next;
      this.committedFrame = this.frame;
      this.committedFrameOn = frameOn;
      this.committedGeometry = this.sessionGeometry();
      this.committedLocalAdjust = this.localAdjust;
      this.committedSourceDirect = direct;
      if (curve.length > 0) this.committedLatitudeCurve = curve;
      const rendered = await this.renderLive(false, job);
      this.stopCreep();
      if (this.dropStale(job)) return false;
      if (rendered) {
        // renderLive 把状态留在 'render'：重建完成后由这里收尾（与 rebuildShoot 一致）。
        this.progressPct = 100;
        this.markRendered();
        this.endRender('full');
        this.frameState = 'done';
      }
      this.dirty = !rendered;
      this.scheduleRecipeSave();
      return rendered;
    } catch (error) {
      if (this.dropStale(job)) return false;
      this.dirty = false;
      this.stopCreep();
      this.markFailed();
      this.renderError = this.messageOf(error);
      this.fail('shoot', this.renderError, this.logPath);
      return false;
    }
  }

  // -------------------------------------------------------------------------
  // 边框裁切：片门比例 → 居中裁切 → 重建会话（先裁后开）
  // -------------------------------------------------------------------------

  /** 边框键的 delta；引擎不支持时一律不发（老引擎会拒未知 key）。 */
  private frameDeltaOrEmpty(): string {
    if (!this.frameSupported) return '{}';
    // 新值按**当前**开关过滤，旧值按**上次下发时**的开关过滤——两边都按当前开关会在
    // 「刚关掉开关」时算出空 delta（两边都被关成一样），引擎里的边框就留下来了。
    // 审计 L：这里**只算不写**。原先在这里就把 `committedFrameOn` 改成新开关，set_params 若失败，
    // 下一次比较两边都按新开关过滤 → 算出空 delta，引擎里的边框就留下来了。
    // 回写挪到 `pushShootCommit()` 里 set_params 成功之后。
    const on = this.frameSettingOn();
    return frameDelta(frameForEngine(this.frame, on), frameForEngine(this.committedFrame, this.committedFrameOn));
  }

  /** v0.54.0 审计 H1：设置「胶片边框与日期背印」（AppStorage `experimentalUi`，默认开）。 */
  private frameSettingOn(): boolean {
    return AppStorage.get<boolean>('experimentalUi') ?? true;
  }

  /** 下发给引擎的边框：开关关闭时边框/背印一律关闭（配方本身不改）。 */
  private engineFrame(frame: FrameParams): FrameParams {
    return frameForEngine(frame, this.frameSettingOn());
  }

  /** 新会话的边框全量十五键（与 `shootJson` 同理：引擎默认值不是界面值）。 */
  private frameJsonForSession(): string {
    if (!this.frameSupported) return '{}';
    this.committedFrameOn = this.frameSettingOn();
    return frameJson(this.engineFrame(this.frame));
  }

  /** `source.jpg` 的绝对路径；没有绑定项目时返回空串（改用内存里那份未裁图）。 */
  private sourceFilePath(): string {
    const store = this.recipeStore;
    if (store === null || this.projectId.length === 0) return '';
    return `${store.rootDir}/${this.projectId}/source.jpg`;
  }

  /** 片门比例落到这张图自己的朝向上（引擎两种朝向都收）。 */
  private gateAspect(width: number, height: number, ratio: number): number {
    const wide = ratio >= 1 ? ratio : 1 / ratio;
    const tall = ratio >= 1 ? 1 / ratio : ratio;
    return width >= height ? wide : tall;
  }

  /** 把 `prepared` 换成新的一份，并同步所有跟尺寸有关的可观察字段。 */
  private adoptPrepared(prepared: PreparedImage): void {
    this.prepared = prepared;
    // v0.55.0：对比基准从 `prepared` 出发，换图 = 旧对比图作废（同尺寸的两份也算换）。
    this.preparedGen++;
    this.geoSourceKey = '';
    this.imageWidth = prepared.width;
    this.imageHeight = prepared.height;
    this.imageDownscaled = prepared.downscaled;
    this.imageBudgetPixels = prepared.budgetPixels;
    this.imageBits = prepared.bits;
  }

  /**
   * 保证 `prepared` 与当前边框设置一致。**只换图，不碰会话**：
   * 调用方负责重开（`rebuildShoot`），这样 `beginOpen`/`dropStale` 的保护全部保留。
   * @returns 是否换了图（true = 会话必须重开）
   */
  private async prepareBorderFrame(): Promise<boolean> {
    const prepared = this.prepared;
    if (prepared === null) return false;
    if (!this.frameSupported || this.mock) return false;
    const format = this.frame.overscan_format;
    const wantPair = this.frame.overscan_active && this.frame.overscan_pair && format === '135_half';
    // ★ 135 半格双帧：拼版不是「裁到片门比例」，它把照片切成两格再拼成 37:24。
    //   即使几何非恒等也要先拼（引擎的 node_geometry 再按 37:24 裁一次是恒等）。
    if (wantPair) {
      const pairAspect = this.gateAspect(prepared.width, prepared.height,
        frameGateRatio(format, true));
      const already = this.cropPair &&
        Math.abs(prepared.width / prepared.height / pairAspect - 1) <= 0.05;
      if (already) return false;
      const basePair = this.uncroppedPrepared ?? prepared;
      if (basePair.nativeToken.length > 0) {
        // v0.49.0 审查 M1：文案说「按单格」就必须真按单格——清掉 pair，避免仍下发 true
        // 让引擎把同一张照片切成两窗。16bit 源不做 8bit 拼版降级。
        // v0.49.1 F3：清完 pair 不能直接 return——源图还是 3:2，单窗片门是 24:18，
        // 引擎会报「画幅比例不匹配」。继续走下面的单窗裁切分支（16bit 用几何裁切）。
        this.frame = withFrame(this.frame, 'overscan_pair', false);
        LogService.append(this.logPath, 'frame',
          '16bit 源暂不支持半格双帧拼版，已清 overscan_pair，改走单窗片门裁切');
        this.notice = '16bit 源暂不支持双帧，已按单格导出';
      } else {
        const composed = await composePairPrepared(basePair, this.logPath);
        if (composed === null) return false;
        if (this.uncroppedPrepared === null) this.uncroppedPrepared = basePair;
        this.adoptPrepared(composed);
        this.cropFormat = format;
        this.cropPair = true;
        // 拼版图不是片门取景：发给引擎的裁切回到用户几何（双帧锁 37:24 的那份）。
        this.clearGateFrame();
        LogService.append(this.logPath, 'frame',
          `pair 135_half -> ${composed.width}x${composed.height} ` +
          `tile=${halfPairGeometry(basePair.width, basePair.height).tileWidth}x` +
          `${halfPairGeometry(basePair.width, basePair.height).tileHeight}`);
        return true;
      }
    }
    // ★ v0.49.1 F2：双帧 → 单窗必须先把 prepared 换回未拼版的源图。
    //   否则即使裁切框已经复位，送进引擎的仍是 37:24 的拼版图，单窗片门量它必失败。
    //   换回之后**继续往下走**单窗取景（v0.55.0 borderfix：原来这里直接 return，
    //   源图不是新片门形状时仍会被引擎拒）。
    let swapped = false;
    if (this.cropPair) {
      const pairBase = this.uncroppedPrepared;
      this.cropPair = false;
      this.cropFormat = '';
      this.uncroppedPrepared = null;
      if (pairBase !== null) {
        this.adoptPrepared(pairBase);
        LogService.append(this.logPath, 'frame',
          `pair off -> restore ${pairBase.width}x${pairBase.height}`);
        swapped = true;
      }
    }
    // ★ v0.55.0 borderfix（真机 BUG-A / BUG-C）：单窗取景统一由 `planGateFrame()` 判定。
    //   原来「几何非恒等 → 放手给引擎」「16bit → 把片门裁切写进 geometry.crop」两条路都指望
    //   引擎的 node_geometry 把画面裁成片门形状；但引擎的形状闸量的是**裁切前**的画幅
    //   （overscan.cpp:2251 `ovs_layout_frame(in, source_frame_w_/h_)` → :535），几何裁切救不了。
    //   现在：源图不是片门形状就由 App 把取景烘进送引擎的图（8bit 裁 RGBA，16bit 裁 native
    //   float 缓冲、位深不变），引擎几何只留旋转 / 翻转（`sessionGeometry()` 裁切发满幅，不叠乘）。
    //   `this.geometry`（用户几何，写进项目的那份）**不改**。
    const base = this.uncroppedPrepared ?? this.prepared ?? prepared;
    const plan = planGateFrame(this.frame.overscan_active, format, base.width, base.height,
      this.geometry);
    if (plan.kind !== 'bake') {
      // 边框关，或源图本来就是片门形状：送引擎的是未裁源图，裁切照旧交给引擎。
      this.clearGateFrame();
      this.cropFormat = plan.kind === 'engine' ? format : '';
      const restore = this.uncroppedPrepared;
      this.uncroppedPrepared = null;
      if (restore !== null && restore !== this.prepared) {
        this.adoptPrepared(restore);
        LogService.append(this.logPath, 'frame',
          `gate off (${plan.kind}) -> restore ${restore.width}x${restore.height}`);
        return true;
      }
      return swapped;
    }
    if (this.gateBaked && this.gateKey === plan.key && this.prepared !== base) {
      // 取景没变（例如只改了翻转，或换了一个同形状的画幅）：不换图，不重开会话。
      this.cropFormat = format;
      this.gateDisplay = plan.display;
      return swapped;
    }
    let next: PreparedImage | null = null;
    let via = '';
    if (base.nativeToken.length > 0) {
      // 16bit：ArkTS 这边只裁 8bit 预览；引擎吃的 float 缓冲由 native 开会话时按同一矩形裁
      // （`nativeCrop`，共用 nativeToken，位深不变）。
      next = gatePreparedRect(base, plan.rect, this.logPath);
      via = 'native-f32';
    } else if (plan.centered) {
      // 几何中性的居中片门：修复前就能成功的路径，像素实现原样不动。
      next = await this.cropPrepared(base, plan.aspect);
      via = 'centered';
    } else {
      next = gatePreparedRect(base, plan.rect, this.logPath);
      via = 'rgba';
    }
    if (next === null) return swapped;
    if (this.uncroppedPrepared === null) this.uncroppedPrepared = base;
    this.adoptPrepared(next);
    this.cropFormat = format;
    this.cropPair = false;
    this.gateBaked = true;
    this.gateKey = plan.key;
    this.gateDisplay = plan.display;
    LogService.append(this.logPath, 'frame',
      `gate bake ${format} ${plan.aspect.toFixed(3)}:1 via=${via} refit=${plan.refit ? 1 : 0} ` +
      `rect=${plan.rect.x.toFixed(5)},${plan.rect.y.toFixed(5)},${plan.rect.w.toFixed(5)},` +
      `${plan.rect.h.toFixed(5)} ${base.width}x${base.height} -> ${next.width}x${next.height} ` +
      `bits=${next.bits}`);
    return true;
  }

  /** 片门取景状态归零（没开边框 / 源图本身合片门 / 换项目 / 换照片 / 进双帧）。 */
  private clearGateFrame(): void {
    this.gateBaked = false;
    this.gateKey = '';
    this.gateDisplay = { x: 0, y: 0, w: 1, h: 1 };
  }

  /**
   * 发给引擎的几何。片门取景已经烘进 `prepared` 时裁切发满幅（再发一次就是叠乘），
   * 旋转 / 翻转 / 角度原样；其余情况就是用户几何本身。
   * ★ 引擎会话相关的地方（全量同步 / delta / committed 基线 / 对比基准）一律读这里，
   *   写项目、撤销快照、裁切页读 `this.geometry`。
   */
  private sessionGeometry(): GeometryParams {
    if (!this.gateBaked) return this.geometry;
    const g = this.geometry;
    const k = g.keystone;
    // A2 透视：烘过片门后会话输入图是 `gateDisplay` 那一块（源帧空间 = sourceCropFor），
    // quad 必须重表达在**这张图**之内再下发；裁切发满幅，超出的黑角交给 `engineCropOf()`
    // 自动内接裁切（`toEngineKeys()` 用 `crop=FULL ∩ quad 内接框`）。
    return {
      quarterTurns: g.quarterTurns,
      rotationDeg: g.rotationDeg,
      flipH: g.flipH,
      flipV: g.flipV,
      crop: { x: 0, y: 0, w: 1, h: 1 },
      lockGate: g.lockGate,
      keystone: k !== undefined
        ? rebaseKeystone(k, sourceCropFor(g.quarterTurns, this.gateDisplay, g.flipH, g.flipV))
        : undefined
    };
  }

  /**
   * 画面上此刻显示的那一块，在**未裁源图的显示帧**里的位置。裁切页的提案是相对「眼前这张图」的，
   * 应用时要乘在它上面（`composeCrop(vm.appliedCrop(), pending)`），结果才仍是相对源图的用户裁切。
   * 没烘片门时就是用户裁切本身（与修复前相同）。
   * A2 透视：有 quad 时下发裁切会收成内接框（去黑角），取景框必须跟着显示同一块，
   * 否则「所见非所得」；烘片门时再把它从会话图映射回显示帧。
   */
  appliedCrop(): CropRect {
    if (!this.gateBaked) return effectiveCrop(this.geometry);
    return mapCropFromUnit(this.gateDisplay, effectiveCrop(this.sessionGeometry()));
  }

  /**
   * 裁一份新的 `PreparedImage`：优先从项目 `source.jpg` 重新解码（最干净、可反复切换），
   * 没有项目时用内存里那份未裁图。两边都先压到 12 MP（边框画布是 float32 三通道）。
   */
  private async cropPrepared(base: PreparedImage, aspect: number): Promise<PreparedImage | null> {
    let pixelMap: image.PixelMap | null = null;
    let sourcePixels = base.sourcePixels;
    const path = this.sourceFilePath();
    if (path.length > 0) {
      try {
        pixelMap = readSource(path);
        const info = pixelMap.getImageInfoSync();
        sourcePixels = info.size.width * info.size.height;
      } catch (error) {
        LogService.append(this.logPath, 'frame',
          `read source FAILED ${this.messageOf(error)}`);
        pixelMap = null;
      }
    }
    if (pixelMap === null) {
      try {
        pixelMap = preparedToPixelMap(base);
      } catch (error) {
        LogService.append(this.logPath, 'frame',
          `copy prepared FAILED ${this.messageOf(error)}`);
        return null;
      }
    }
    try {
      const fit = fitPixelBudgetForBorder(pixelMap, BORDER_PIXELS);
      if (fit.scaled) {
        LogService.append(this.logPath, 'frame', 'downscaled to 12 MP for overscan');
      }
      const cropped = await cropToRatio(fit.pm, aspect);
      return preparedFromPixelMap(cropped, sourcePixels, BORDER_PIXELS, fit.scaled || base.downscaled);
    } catch (error) {
      LogService.append(this.logPath, 'frame',
        `crop FAILED ${this.messageOf(error)}`);
      return null;
    }
  }

  // -------------------------------------------------------------------------
  // 撤销 / 重做：PRINT 层即时重印，SHOOT 层整条重建；栈深 30（v0.46.3）。
  // -------------------------------------------------------------------------

  /** v0.46.3：快照深拷贝——初始快照/磁盘历史不能与当前可变对象共享引用。 */
  private cloneSnapshot(snap: Snapshot): Snapshot {
    return JSON.parse(JSON.stringify(snap)) as Snapshot;
  }

  /**
   * 「默认状态」快照 = 新建项目刚打开时的状态（`model/editorDefaults#defaultEditState`，
   * 与 `S1Home.createFrom()` 的新项目配方同源）：无胶片 + 默认相纸 + 印相中性 + 前期默认 +
   * 边框 / 调色 / LGG / 曲线 / HSL / 几何 / 局部全中性 + 默认宽容度曲线 + 中性滤镜跟随引擎。
   *
   * ★ C/M/Y 中性滤镜不写死 0/65/55：真值由引擎按「相纸 × 光源 × 胶片」查表。这里先填**当前读数**
   *   （于是 delta 里不带这三个键），再由 `neutralRedigest` 让引擎重查一次表、`reconcileNeutral()`
   *   把界面读数改成引擎真值——与 `resetPrintBaseline()` 的做法一致。
   */
  private defaultSnapshot(): Snapshot {
    const d = defaultEditState();
    return {
      filmId: d.filmId,
      paperId: d.paperId,
      print: engineBaselinePrint(this.cNeutral, this.mNeutral, this.yNeutral),
      shoot: d.shoot,
      localAdjust: d.localAdjust,
      frame: d.frame,
      grade: d.grade,
      lgg: d.lgg,
      curves: d.curves,
      hsl: d.hsl,
      geometry: d.geometry,
      latitudeCurve: d.latitudeCurve,
      neutralManual: d.neutralManual
    };
  }

  /** 当前是不是已经在默认状态（顶栏「重置」置灰 / 重置早退的判据）。 */
  isDefaultState(): boolean {
    return sameSnapshot(this.stateSnapshot(), this.defaultSnapshot());
  }

  /** 顶栏「重置」是否可用：不在显影期，且确实有东西可重置。 */
  canReset(): boolean {
    return !this.developingNow && !this.isDefaultState();
  }

  /**
   * 重置 = 所有操作回默认值（用户 2026-11-11 口径），**不是**回到「打开项目那一刻」。
   * - 源图信息（sourceExif / sourceUri / 尺寸）不在快照里，不会被冲掉；
   * - 压一层 'shoot' 撤销（会换胶片 / 画幅 / 裁切，必须整条重建），撤销能回到重置前；
   * - 已经是默认状态：不压历史、不重建，返回 false。
   * @returns 是否真的做了重置
   */
  async resetToDefault(): Promise<boolean> {
    if (this.developingNow) return false;
    // 还在防抖里的改动先落地：否则重置完 80 ms 后旧定时器再把改动提交回来。
    await this.flushPendingEdits();
    if (this.developingNow) return false;
    const before = this.stateSnapshot();
    const target = this.defaultSnapshot();
    if (sameSnapshot(before, target)) {
      LogService.append(this.logPath, 'reset', 'already default -> no-op');
      return false;
    }
    // 手调过中性滤镜 / 换过光源：引擎里的中性值不是这套默认材料的表值，必须重查一次表。
    this.neutralRedigest = before.neutralManual ||
      before.print.enlarger_illuminant !== target.print.enlarger_illuminant;
    this.pushHistory({ snapshot: before, layer: 'shoot', label: '重置' });
    LogService.append(this.logPath, 'reset',
      `to default film=${before.filmId}->${target.filmId} paper=${before.paperId}->${target.paperId} ` +
      `frame=${before.frame.overscan_active ? before.frame.overscan_format : 'off'}->off ` +
      `geometry=${isNeutralGeometry(before.geometry) ? 'neutral' : 'edited'}->neutral ` +
      `redigest=${this.neutralRedigest ? 1 : 0}`);
    await this.applySnapshot(target, 'shoot');
    return true;
  }

  async undo(): Promise<void> {
    LogService.append(this.logPath, 'undo', `request stack=${this.undoStack.length}`);
    const entry = this.undoStack.pop();
    if (entry === undefined) {
      return;
    }
    this.redoStack.push({ snapshot: this.stateSnapshot(), layer: entry.layer, label: entry.label });
    if (this.redoStack.length > HISTORY_DEPTH) this.redoStack.shift();
    this.syncHistory();
    this.persistHistory();
    LogService.append(this.logPath, 'undo', `${entry.layer} ${entry.label}`);
    logUndo('pop', `${entry.layer} ${entry.label}`);
    await this.applySnapshot(entry.snapshot, entry.layer);
  }

  async redo(): Promise<void> {
    const entry = this.redoStack.pop();
    if (entry === undefined) {
      return;
    }
    this.undoStack.push({ snapshot: this.stateSnapshot(), layer: entry.layer, label: entry.label });
    if (this.undoStack.length > HISTORY_DEPTH) this.undoStack.shift();
    this.syncHistory();
    this.persistHistory();
    LogService.append(this.logPath, 'redo', `${entry.layer} ${entry.label}`);
    logUndo('redo', `${entry.layer} ${entry.label}`);
    await this.applySnapshot(entry.snapshot, entry.layer);
  }

  /** 是否还有 native 渲染在跑（`renderState` 已被 cancel 复位，但仍占着 g_mu）。 */
  get renderInFlight(): boolean {
    return this.inflightRender !== null;
  }

  /**
   * 等在飞的 native 渲染收尾（离场用，v0.34.1 M3）。
   * 为什么不在 UI 线程等：`latent.render` 全程持 native 的 `g_mu`，`closeSession` 只能排在它后面；
   * 真机一次冷渲染 2.3 s，返回键直接 close 会静默 1–2 s 像卡死。
   * 超时兜底 `timeoutMs`：native 侧仍会串行化，只是不再让页面一直等。
   */
  async waitRenderSettled(timeoutMs: number = 4000): Promise<void> {
    const running = this.inflightRender;
    if (running === null) return;
    await Promise.race([running.then(() => {}, () => {}), delay(timeoutMs)]);
  }

  /** 抽屉里的"取消"：丢掉这一次任务，画布保持上一帧。 */
  cancelRender(): void {
    // 作废在飞的打开/渲染/直方图：jobSeq 管「任务还算不算数」，epoch 管「这张还算不算最后那张」。
    this.jobSeq++;
    this.rebuildEpoch = nextEpoch(this.rebuildEpoch);
    this.rebuildPending = false;
    this.stopCreep();
    this.stopRealProgress();
    // B2：用户点「取消」要真的停下来，不能只丢结果让引擎白烧一遍。
    this.cancelInflight();
    this.progressPct = 0;
    // 有上一张成片就回到它（返回键/后台中断不能把画布停在半截或「显影中」）。
    if (this.pixmap !== null) this.markRendered();
    this.endRender('cancelled');
    this.renderError = '';
    this.dirty = false;
    LogService.append(this.logPath, 'render', 'cancelled by user');
  }

  /**
   * 页面被遮住/切后台（S2Editor.onPageHide 调）。
   *
   * 规则（report-r11-interrupt §2-④）：
   *  - 取消在飞渲染、清 pending 队列；
   *  - **不关会话**：回来要复用（关了就得重开 2.3 s，16bit native 缓冲还要重传）；
   *  - 记一个 `resumeAfterHide`，回前台按当前参数补渲一次（否则改到一半的参数永远不会生效）。
   */
  handlePageHide(): void {
    const wasRendering = this.renderState === 'open' || this.renderState === 'render' ||
      this.renderState === 'reprint';
    const hadPending = this.dirty || this.rebuildPending;
    if (!wasRendering && !hadPending) return;
    this.jobSeq++;
    this.rebuildEpoch = nextEpoch(this.rebuildEpoch);
    this.rebuildPending = false;
    this.stopCreep();
    // 挂起的防抖定时器留着没意义：回前台会按当前字段整体重渲。
    if (this.frameTimer >= 0) { clearTimeout(this.frameTimer); this.frameTimer = -1; }
    if (this.shootTimer >= 0) { clearTimeout(this.shootTimer); this.shootTimer = -1; }
    if (this.localTimer >= 0) { clearTimeout(this.localTimer); this.localTimer = -1; }
    if (this.commitTimer >= 0) { clearTimeout(this.commitTimer); this.commitTimer = -1; }
    if (this.gradeTimer >= 0) { clearTimeout(this.gradeTimer); this.gradeTimer = -1; }
    // 审计 L：几何定时器原先漏清——切后台 180 ms 后它照样开一次 set_params + 冷渲染。
    if (this.geometryTimer >= 0) { clearTimeout(this.geometryTimer); this.geometryTimer = -1; }
    this.endRender('cancelled');
    this.progressPct = 0;
    this.resumeAfterHide = true;
    LogService.append(this.logPath, 'render',
      `page hide: cancelled (rendering=${wasRendering} pending=${hadPending} session=${this.sessionOpen})`);
  }

  /** 回到前台（S2Editor.onPageShow 调）：只补渲一次，不做别的。 */
  handlePageShow(): void {
    if (!this.resumeAfterHide) return;
    this.resumeAfterHide = false;
    LogService.append(this.logPath, 'render', `page show: resume session=${this.sessionOpen} dirty=${this.dirty}`);
    if (!this.sessionOpen) {
      // 会话没了（离场释放/引擎失败）：整条重建；空画布不抢。
      if (this.projectId.length > 0 && !this.degraded) this.rebuildShoot();
      return;
    }
    // 会话还在：参数变了就整条重渲（材料/色域/裁切可能已变），否则什么都不做。
    if (this.dirty || this.renderState === 'failed') this.rebuildShoot();
  }

  // -------------------------------------------------------------------------
  // 导出（M3）：渲染一档 → PixelMap → JPEG → 落地文件。全程写 export 日志。
  // -------------------------------------------------------------------------

  /**
   * 导出前把 80 ms 防抖里还没提交的草稿立刻交给引擎。
   * 否则「滑杆刚松手就点导出」会导出上一格的配方（设计文档 08 §2，PRD L3）。
   */
  async flushPendingEdits(): Promise<void> {
    const printPending = this.commitTimer >= 0;
    const shootPending = this.shootTimer >= 0;
    const localPending = this.localTimer >= 0;
    const gradePending = this.gradeTimer >= 0;
    // 审计 L：边框 / 几何也有自己的防抖定时器，原先不冲刷——「改完画幅 / 转完 90° 立刻点导出」
    // 会导出上一格的边框 / 方向（定时器 80 ms 后才到，导出已经开跑）。
    const framePending = this.frameTimer >= 0;
    const geometryPending = this.geometryTimer >= 0;
    if (!printPending && !shootPending && !localPending && !gradePending && !framePending &&
      !geometryPending && !this.dirty && !this.pendingShoot) return;
    if (framePending) {
      clearTimeout(this.frameTimer);
      this.frameTimer = -1;
    }
    if (geometryPending) {
      clearTimeout(this.geometryTimer);
      this.geometryTimer = -1;
    }
    if (printPending) {
      clearTimeout(this.commitTimer);
      this.commitTimer = -1;
    }
    if (shootPending) {
      clearTimeout(this.shootTimer);
      this.shootTimer = -1;
    }
    if (localPending) {
      clearTimeout(this.localTimer);
      this.localTimer = -1;
    }
    if (gradePending) {
      clearTimeout(this.gradeTimer);
      this.gradeTimer = -1;
    }
    LogService.append(this.logPath, 'export',
      `flush print=${printPending ? 1 : 0} shoot=${shootPending ? 1 : 0} local=${localPending ? 1 : 0} ` +
        `grade=${gradePending ? 1 : 0} dirty=${this.dirty ? 1 : 0}`);
    // 调色排在前面：它只重算调色，不碰引擎，几十毫秒；先把它落到当前帧上，
    // 后面印相/前期的重建会带着同一份参数再渲一次（结果相同，但不会漏）。
    if (gradePending) await this.runGradeCommit();
    // SHOOT 层重建会顺带把印相层同步进新会话，所以只跑一次就够了。
    // 两道都要执行：shoot delta 不含 print 键，只跑 shoot 会把印相层的草稿丢掉。
    if (printPending || this.dirty) await this.runPrintCommit();
    // 边框排在前期 / 局部 / 几何之前：它可能要换 `prepared`（片门裁切）并整条重建，
    // 重建的 syncParams 会把其余 SHOOT 键一并写进去；后面几道发现快照没变就各自早退。
    if (framePending) await this.runFrameCommit();
    if (localPending) await this.runLocalCommit();
    if (this.pendingShoot || shootPending) await this.runShootCommit();
    if (geometryPending) await this.runGeometryCommit();
  }

  /**
   * 早退时收回调用方事先建好的图库资产：有 context 就交给 `abandonGalleryAsset` 删条目，
   * 没有就只关 fd 并记一条日志（避免永久 0 字节相册条目）。
   */
  private async abandonEarlyGallery(gallery: GalleryTarget | null, logLine: string): Promise<void> {
    if (gallery === null) return;
    const ctx = this.context;
    if (ctx !== null) {
      await abandonGalleryAsset(ctx, gallery, this.logPath);
      return;
    }
    closeGalleryTarget(gallery);
    LogService.append(this.logPath, 'export',
      `${logLine} uri=${gallery.uri} deleted=0 error=context null`);
  }

  /**
   * 导出一档 JPG。模拟分支直接用画布像素；真机分支走 `render(token, tier, ...)`。
   *
   * `gallery` 由调用方（ExportPanel 的 SaveButton 点击）**在点击回调里**先建好：
   * 临时授权只覆盖那一小段时间，慢渲染必须放到拿到 fd 之后。为 null 时落 filesDir 兜底。
   */
  async exportJpeg(tier: ExportTier, gallery: GalleryTarget | null = null): Promise<void> {
    // 早退也必须把调用方已经建好的 fd 关掉：fd 的创建方在页面、消费方在这里，
    // 漏关就是一个永不释放的句柄 + 相册里一条 0 字节的空图（2026-11-04 审查发现）。
    if (this.exportState === 'running') {
      await this.abandonEarlyGallery(gallery, 'JPEG rejected reason=running');
      return;
    }
    if (this.jobInFlight) {
      await this.abandonEarlyGallery(gallery, 'JPEG rejected reason=job-inflight');
      promptAction.showToast({ message: '上一次导出正在收尾，请稍候' });
      return;
    }
    // M2：分享准备与会话重建在飞时，导出不能同时开跑（共用 renderExportPixels）。
    const shareBusy = sharePrepBlockReason(this.prepShareBusy);
    if (shareBusy !== null) {
      await this.abandonEarlyGallery(gallery, 'JPEG rejected reason=share-prep-busy');
      promptAction.showToast({ message: shareBusy });
      return;
    }
    const context = this.context;
    if (context === null) {
      await this.abandonEarlyGallery(gallery, 'JPEG failed reason=context');
      this.exportState = 'failed';
      this.exportError = '应用上下文未就绪';
      return;
    }
    const job = ++this.exportSeq;
    this.exportState = 'running';
    this.exportPct = 0;
    this.exportError = '';
    this.exportName = '';
    this.exportPath = '';
    this.exportVia = '';
    this.exportFallback = '';
    this.exportBytes = 0;
    this.exportMs = 0;
    this.shareUri = '';
    this.shareName = '';
    this.beginJob(job);
    // 参数卡跟随导出进相册：SaveButton 的临时授权只覆盖点击后的这一小段时间，
    // 所以必须在这里（与照片同一个授权窗口）把第二个资产预留出来，导出完成后再写字节。
    let cardTarget: GalleryTarget | null = null;
    if (this.cardEnabled && gallery !== null) {
      try {
        cardTarget = await reserveGalleryAsset(
          context, `潜影-参数卡_${Date.now()}`, this.logPath);
      } catch (error) {
        this.settleJob(job);
        this.exportState = 'failed';
        this.exportError = this.messageOf(error);
        await this.abandonEarlyGallery(gallery, 'JPEG failed reason=card-reserve');
        return;
      }
    }
    const started = Date.now();
    LogService.append(this.logPath, 'export',
      `start tier=${tier} engine=${this.engineTier(tier)} mock=${this.mock ? 1 : 0} ` +
        `gallery=${gallery !== null ? 1 : 0} ` +
        `quality=${EXPORT_QUALITY} upscale=${this.exportLongEdge(tier)} ` +
        `canvas=${this.sourceWidth}x${this.sourceHeight} live=${this.width}x${this.height}`);
    this.startExportCreep(job);
    try {
      // v0.54.0 审计 E1：12/24MP 导出成功后 releaseSessionAfterExport 会关会话（token 置空）。
      // DNG / DI / 分享都会先重建，唯独 JPEG 没有——同一面板「再导一张」直接拿空 token 去渲染而失败。
      if (!this.mock && needsSessionRebuild(this.sessionOpen, this.token)) {
        LogService.append(this.logPath, 'export', 'JPEG session missing -> rebuildShoot');
        this.markPendingRebuild();
        await this.rebuildShoot();
        // cardTarget 由下面的 finally 统一 abandon，这里只关照片的 fd。
        if (job !== this.exportSeq) { await this.abandonEarlyGallery(gallery, 'JPEG superseded after rebuild'); return; }
        if (!this.sessionOpen || this.token.length === 0) {
          this.stopExportCreep();
          await this.abandonEarlyGallery(gallery, 'JPEG failed reason=session');
          this.exportState = 'failed';
          this.exportError = this.renderError.length > 0
            ? `会话重建失败：${this.renderError}`
            : '引擎会话未建立，请等首帧渲染完再导出';
          LogService.append(this.logPath, 'export',
            `JPEG failed reason=session code=-1 error=rebuild failed ${this.renderError}`);
          return;
        }
      }
      await this.flushPendingEdits();
      if (job !== this.exportSeq) { await this.abandonEarlyGallery(gallery, 'JPEG superseded before save'); return; }
      const source: ExportSource = {
        pixelMap: this.mock ? this.pixmap : null,
        width: this.width,
        height: this.height,
        filmId: this.selectedFilmId,
        // EXIF 的「相纸 / 画幅」两段（v0.33.0）：导出时把这两个 id 带下去，
        // 元数据就不必回头去读全局设置——用户可能在渲染过程中改过它们。
        paperId: this.selectedPaperId,
        frameFormat: frameLabelFor(this.frame.overscan_format),
        // 源图路径：没有存下的 EXIF 时从它实时读（机型/曝光/拍摄时间）。
        sourceUri: this.sourceUri.length > 0 ? this.sourceUri : this.sourceFilePath(),
        // 导入时存进 recipe.json 的源图拍摄参数：有就优先写真值。
        sourceExif: this.sourceExif !== null ? this.sourceExif : undefined,
        render: this.mock ? null : (): Promise<RenderPixels> => this.renderExportPixels(tier)
      };
      const result = await exportJpegFile(context, {
        tier: tier,
        inputSpace: this.sessionSpace,
        quality: EXPORT_QUALITY,
        upscaleToLongEdge: this.exportLongEdge(tier),
        gallery: gallery,
        keepFileCopy: AppStorage.get<boolean>('keepExportCopy') ?? false
      }, source, this.logPath, (): boolean => job !== this.exportSeq);
      if (job !== this.exportSeq) return;
      if (!result.ok) throw new Error(result.error ?? '导出失败');
      this.stopExportCreep();
      if (result.canceled === true) {
        if (cardTarget !== null) {
          await abandonGalleryAsset(context, cardTarget, this.logPath);
          cardTarget = null;
        }
        this.exportPct = 0;
        this.exportPath = '';
        this.exportVia = 'canceled';
        this.shareUri = '';
        this.exportName = '';
        this.exportState = 'canceled';
        LogService.append(this.logPath, 'export', 'export canceled by picker');
        return;
      }
      this.exportPct = 100;
      this.exportName = result.name.length > 0 ? result.name : baseName(result.path);
      this.exportPath = result.uri.length > 0 ? result.uri : result.path;
      this.exportVia = result.via;
      this.exportBytes = result.bytes;
      this.exportMs = Date.now() - started;
      this.shareUri = result.shareUri;
      this.shareName = this.exportName;
      this.exportState = 'done';
      LogService.append(this.logPath, 'export',
        `OK tier=${tier} via=${result.via} ms=${this.exportMs} bytes=${result.bytes} ` +
          `${result.width}x${result.height} target=${this.exportPath}`);
      if (cardTarget !== null) {
        await this.autoSaveCard(cardTarget, context);
        cardTarget = null;   // autoSaveCard 内部已经关闭或回滚了资产
      }
      // 成片回写项目库：首页卡片下次显示 preview.jpg（FR-23 验收 ③）。
      await this.saveProjectPreview();
      // 裁决 A-2：full 档渲染会额外常驻一份大负片缓存。3400 保留，12/24 MP 成功后销毁会话。
      if (tier !== 'preview') this.releaseSessionAfterExport();
    } catch (error) {
      if (job !== this.exportSeq) return;
      this.stopExportCreep();
      this.exportState = 'failed';
      this.exportError = this.messageOf(error);
      this.exportMs = Date.now() - started;
      LogService.append(this.logPath, 'export', `FAILED tier=${tier} ${this.exportError}`);
    } finally {
      // 导出失败 / 被新任务顶掉：把已经预留但没写字的参数卡资产收掉，避免 0 字节条目。
      if (cardTarget !== null) {
        await abandonGalleryAsset(context, cardTarget, this.logPath);
      }
      this.settleJob(job);
    }
  }

  /**
   * 导出成功后的参数卡落盘。图库资产 fd 来自 SaveButton 的授权窗口；写失败或没有资产时
   * 回退到 filesDir，保证卡片仍然可用。本方法吞掉所有异常，绝不影响导出的成功状态。
   */
  /**
   * 页面会在 `exportJpeg` 返回后立刻弹「已保存到相册」的成片 toast；如果卡片 toast 同时弹，
   * 会被成片 toast 覆盖。延迟到成片 toast 结束后再提示，用户才看得到卡片的落点。
   */
  private toastCard(message: string): void {
    setTimeout(() => promptAction.showToast({ message }), 2200);
  }

  private async autoSaveCard(
    target: GalleryTarget | null, context: common.UIAbilityContext
  ): Promise<void> {
    if (!this.cardEnabled) {
      if (target !== null) await abandonGalleryAsset(context, target, this.logPath);
      return;
    }
    const snapshot = this.snapshotRecipe();
    if (target !== null) {
      try {
        const pixelMap = await renderCard(snapshot, systemLanguage());
        try {
          await saveCardToFd(pixelMap, target.fd);
        } finally {
          await pixelMap.release();
        }
        closeGalleryTarget(target);
        hilog.info(0xA100, 'LatentCard', 'auto card gallery uri=%{public}s', target.uri);
        LogService.append(this.logPath, 'card', `auto card gallery uri=${target.uri}`);
        this.toastCard('参数卡已存到相册');
        return;
      } catch (error) {
        hilog.warn(0xA100, 'LatentCard', 'auto card FAILED gallery %{public}s', `${error}`);
        await abandonGalleryAsset(context, target, this.logPath);
      }
    }
    try {
      const pixelMap = await renderCard(snapshot, systemLanguage());
      let savedUri = '';
      try {
        const saved = await saveCard(pixelMap, `潜影-card-${snapshot.date}-${Date.now()}.jpg`);
        savedUri = saved.uri;
        if (saved.outcome === 'canceled') {
          this.toastCard('已取消保存');
          return;
        }
        if (saved.outcome === 'failed') {
          this.toastCard('参数卡保存失败');
          return;
        }
      } finally {
        await pixelMap.release();
      }
      hilog.info(0xA100, 'LatentCard', 'auto card picker uri=%{public}s', savedUri);
      LogService.append(this.logPath, 'card', `auto card picker uri=${savedUri}`);
      this.toastCard('参数卡已由你选择位置保存');
    } catch (error) {
      hilog.warn(0xA100, 'LatentCard', 'auto card FAILED %{public}s', `${error}`);
      LogService.append(this.logPath, 'card', `auto card FAILED error=${error}`);
      this.toastCard('参数卡生成失败');
    }
  }

  /**
   * G7：导出**线性 DNG**（Adobe DNG 1.4 / LinearRaw，16bit 未压缩）。
   *
   * 与 `exportDI` 共用同一套导出状态字段与同一把会话门，差别只在落盘器与落点：
   * - 像素来源仍是 `spk_render_digital_intermediate`，但 `exportDngLinear` 会先把 Cineon
   *   对数码解回线性光（不做 sRGB 编码），这样 Lightroom 把 DNG 当 raw 处理后拿到的是
   *   正确的线性底片，而不是被再套一条曲线；
   * - DNG 不进图库：相册会把它当坏图缩略，一律走系统保存选择器。
   */
  async exportDNG(): Promise<void> {
    if (this.exportState === 'running') return;
    if (this.jobInFlight) {
      promptAction.showToast({ message: '上一次导出正在收尾，请稍候' });
      LogService.append(this.logPath, 'export', 'DNG rejected reason=job-inflight');
      return;
    }
    const shareBusy = sharePrepBlockReason(this.prepShareBusy);
    if (shareBusy !== null) {
      promptAction.showToast({ message: shareBusy });
      LogService.append(this.logPath, 'export', 'DNG rejected reason=share-prep-busy');
      return;
    }
    const context = this.context;
    if (context === null) {
      this.exportState = 'failed';
      this.exportError = '应用上下文未就绪';
      LogService.append(this.logPath, 'export', 'DNG failed reason=context code=-1 error=context null');
      return;
    }
    if (this.mock) {
      this.exportState = 'failed';
      this.exportError = '模拟渲染没有引擎会话，DNG 只能在真机导出';
      LogService.append(this.logPath, 'export', 'DNG failed reason=mock code=-1 error=no engine session');
      return;
    }
    const job = ++this.exportSeq;
    const started = Date.now();
    this.resetExportFields();
    this.exportState = 'running';
    this.beginJob(job);
    LogService.append(this.logPath, 'export', `DNG start film=${this.selectedFilmId}`);
    this.startExportCreep(job);
    try {
      if (needsSessionRebuild(this.sessionOpen, this.token)) {
        LogService.append(this.logPath, 'export', 'DNG session missing -> rebuildShoot');
        this.markPendingRebuild();
        await this.rebuildShoot();
        if (job !== this.exportSeq) return;
        if (!this.sessionOpen || this.token.length === 0) {
          this.stopExportCreep();
          this.exportState = 'failed';
          this.exportError = this.renderError.length > 0
            ? `会话重建失败：${this.renderError}`
            : '引擎会话未建立，请等首帧渲染完再导出';
          LogService.append(this.logPath, 'export',
            `DNG failed reason=session code=-1 error=rebuild failed ${this.renderError}`);
          return;
        }
      }
      await this.flushPendingEdits();
      if (job !== this.exportSeq) return;
      const result = await exportDngLinear(context, this.token, this.selectedFilmId, this.logPath,
        this.selectedPaperId, frameLabelFor(this.frame.overscan_format),
        this.sourceExif !== null ? this.sourceExif : undefined,
        (): boolean => job !== this.exportSeq);
      if (job !== this.exportSeq) return;
      if (!result.ok) throw new Error(result.error ?? 'DNG 导出失败');
      this.stopExportCreep();
      if (result.canceled === true) {
        this.exportPct = 0;
        this.exportPath = '';
        this.exportVia = 'canceled';
        this.exportFallback = '';
        this.shareUri = '';
        this.exportName = '';
        this.exportState = 'canceled';
        LogService.append(this.logPath, 'export', 'DNG canceled by picker');
        return;
      }
      this.exportPct = 100;
      this.exportName = result.name;
      this.exportPath = result.uri.length > 0 ? result.uri : result.path;
      this.exportVia = result.via;
      this.exportFallback = result.galleryError;
      this.exportBytes = result.bytes;
      this.exportMs = Date.now() - started;
      this.shareUri = result.uri.length > 0 ? result.uri
        : (result.path.length > 0 ? fileUri.getUriFromPath(result.path) : '');
      this.shareName = result.name;
      this.exportState = 'done';
      LogService.append(this.logPath, 'export',
        `DNG done ${result.width}x${result.height} bytes=${result.bytes} via=${result.via} ` +
          `mean_code=${result.meanCode.join(',')} target=${result.path.length > 0 ? result.path : '-'} ` +
          `uri=${result.uri.length > 0 ? result.uri : '-'}`);
    } catch (error) {
      if (job !== this.exportSeq) return;
      this.stopExportCreep();
      this.exportState = 'failed';
      this.exportError = this.messageOf(error);
      this.exportMs = Date.now() - started;
      LogService.append(this.logPath, 'export',
        `DNG failed reason=${this.exportError} code=-1 ms=${this.exportMs}`);
    } finally {
      this.settleJob(job);
    }
  }

  /**
   * FR-15：导出数字中间片（16bit TIFF）。
   *
   * 与 `exportJpeg` 共用同一套导出状态字段（页面进度层只看 `exportState`），但语义不同：
   * - **落点先相册、失败才回退 filesDir**（v0.40.0 / F4）：`via==='gallery'` 时本地不留副本，
   *   `exportPath` 为空串、分享走 `shareUri`（相册 uri）；`via==='filesDir'` 时 `exportFallback`
   *   带相册失败原文，页面 toast 必须报出实际落点；
   * - **不关会话**：引擎的 DI pipeline 是临时的，导完切回相纸只是 `reprint`（设计 §M5 验收 ③）。
   */
  async exportDI(): Promise<void> {
    if (this.exportState === 'running') return;
    if (this.jobInFlight) {
      promptAction.showToast({ message: '上一次导出正在收尾，请稍候' });
      LogService.append(this.logPath, 'export', 'DI rejected reason=job-inflight');
      return;
    }
    // M2：DI 与 JPG/CUBE/按需分享共用同一把门，否则会和 prepareShareJpeg 抢会话。
    const shareBusy = sharePrepBlockReason(this.prepShareBusy);
    if (shareBusy !== null) {
      promptAction.showToast({ message: shareBusy });
      LogService.append(this.logPath, 'export', 'DI rejected reason=share-prep-busy');
      return;
    }
    const context = this.context;
    if (context === null) {
      this.exportState = 'failed';
      this.exportError = '应用上下文未就绪';
      LogService.append(this.logPath, 'export', 'DI failed reason=context code=-1 error=context null');
      return;
    }
    // 模拟渲染只有画布像素，没有 `spk_session`，DI 在它上面根本没有输入。
    if (this.mock) {
      this.exportState = 'failed';
      this.exportError = '模拟渲染没有引擎会话，DI 只能在真机导出';
      LogService.append(this.logPath, 'export', 'DI failed reason=mock code=-1 error=no engine session');
      return;
    }
    const job = ++this.exportSeq;
    const started = Date.now();
    this.resetExportFields();
    // M2：`running` 必须在首个 await（rebuildShoot）之前置位，否则这几百毫秒空窗里
    // 分享准备可以挤进来，两个调用同时重建/渲染。
    this.exportState = 'running';
    this.beginJob(job);
    LogService.append(this.logPath, 'export', `DI start film=${this.selectedFilmId}`);
    this.startExportCreep(job);
    try {
      // v0.49.1 F5/R2：JPEG 导出后按 A-2 销毁了会话，紧接着点 DI 会报「会话未建立」。
      // 照 `pushPrintCommit()` 的做法先整条重建（重建会带上当前参数），再导出。
      if (needsSessionRebuild(this.sessionOpen, this.token)) {
        LogService.append(this.logPath, 'export', 'DI session missing -> rebuildShoot');
        this.markPendingRebuild();
        await this.rebuildShoot();
        if (job !== this.exportSeq) return;
        if (!this.sessionOpen || this.token.length === 0) {
          this.stopExportCreep();
          this.exportState = 'failed';
          this.exportError = this.renderError.length > 0
            ? `会话重建失败：${this.renderError}`
            : '引擎会话未建立，请等首帧渲染完再导出';
          LogService.append(this.logPath, 'export',
            `DI failed reason=session code=-1 error=rebuild failed ${this.renderError}`);
          return;
        }
      }
      // DI 用的是会话当前参数：未提交的草稿必须先落地，否则导出的不是画布上那张。
      await this.flushPendingEdits();
      if (job !== this.exportSeq) return;
      // v0.34.5 / FR-103：TIFF 色彩标签由导出面板的偏好驱动（`di_tagging`），
      // 默认 linear = 线性 DI；display = 显示参考（kSrgbLegacy 字节）。
      const tagging = loadDiTagging(context);
      const result = await exportDiTiff(context, this.token, this.selectedFilmId, this.logPath,
        this.selectedPaperId, frameLabelFor(this.frame.overscan_format), tagging,
        this.sourceExif !== null ? this.sourceExif : undefined,
        (): boolean => job !== this.exportSeq);
      if (job !== this.exportSeq) return;
      if (!result.ok) throw new Error(result.error ?? 'DI 导出失败');
      this.stopExportCreep();
      if (result.canceled === true) {
        this.exportPct = 0;
        this.exportPath = '';
        this.exportVia = 'canceled';
        this.exportFallback = '';
        this.shareUri = '';
        this.exportName = '';
        this.exportState = 'canceled';
        LogService.append(this.logPath, 'export', 'DI canceled by picker');
        return;
      }
      this.exportPct = 100;
      this.exportName = result.name;
      this.exportPath = result.uri.length > 0 ? result.uri : result.path;
      this.exportVia = result.via;
      this.exportFallback = result.galleryError;
      this.exportBytes = result.bytes;
      this.exportMs = Date.now() - started;
      this.shareUri = result.uri.length > 0 ? result.uri
        : (result.path.length > 0 ? fileUri.getUriFromPath(result.path) : '');
      this.shareName = result.name;
      this.exportState = 'done';
      LogService.append(this.logPath, 'export',
        `DI done ${result.width}x${result.height} bytes=${result.bytes} via=${result.via} ` +
          `mean_code=${result.meanCode.join(',')} target=${result.path.length > 0 ? result.path : '-'} ` +
          `uri=${result.uri.length > 0 ? result.uri : '-'} ` +
          `gallery_error=${result.galleryError.length > 0 ? result.galleryError : '-'}`);
    } catch (error) {
      if (job !== this.exportSeq) return;
      this.stopExportCreep();
      this.exportState = 'failed';
      this.exportError = this.messageOf(error);
      this.exportMs = Date.now() - started;
      LogService.append(this.logPath, 'export',
        `DI failed reason=${this.exportError} code=-1 ms=${this.exportMs}`);
    } finally {
      this.settleJob(job);
    }
  }

  /**
   * FR-15：导出当前相纸的 33³ `.cube`。
   * 数据是引擎烘焙好的那张表（`spk_print_lut_table`），不是 ArkTS 侧复算——
   * 复算要证明与引擎数值一致，而这张表本身就是引擎的答案。
   */
  async exportLUT(): Promise<void> {
    if (this.exportState === 'running') return;
    if (this.jobInFlight) {
      promptAction.showToast({ message: '上一次导出正在收尾，请稍候' });
      LogService.append(this.logPath, 'export', 'CUBE rejected reason=job-inflight');
      return;
    }
    // M2：CUBE 与 JPG/DI/按需分享共用同一把门。
    const shareBusy = sharePrepBlockReason(this.prepShareBusy);
    if (shareBusy !== null) {
      promptAction.showToast({ message: shareBusy });
      LogService.append(this.logPath, 'export', 'CUBE rejected reason=share-prep-busy');
      return;
    }
    const context = this.context;
    if (context === null) {
      this.exportState = 'failed';
      this.exportError = '应用上下文未就绪';
      LogService.append(this.logPath, 'export', 'CUBE failed reason=context code=-1 error=context null');
      return;
    }
    const job = ++this.exportSeq;
    const started = Date.now();
    this.resetExportFields();
    this.exportState = 'running';
    this.beginJob(job);
    LogService.append(this.logPath, 'export', `CUBE start paper=${this.selectedPaperId}`);
    this.startExportCreep(job);
    try {
      const result = await exportCube(context, this.selectedPaperId, this.logPath,
        (): boolean => job !== this.exportSeq);
      if (job !== this.exportSeq) return;
      if (!result.ok) throw new Error(result.error ?? '.cube 导出失败');
      this.stopExportCreep();
      if (result.canceled === true) {
        this.exportPct = 0;
        this.exportPath = '';
        this.exportVia = 'canceled';
        this.shareUri = '';
        this.exportName = '';
        this.exportState = 'canceled';
        LogService.append(this.logPath, 'export', 'CUBE canceled by picker');
        return;
      }
      this.exportPct = 100;
      this.exportName = result.name;
      this.exportPath = result.uri !== undefined ? result.uri : '';
      this.exportVia = 'picker';
      this.exportBytes = result.bytes;
      this.exportMs = Date.now() - started;
      this.shareUri = result.uri !== undefined ? result.uri : '';
      this.shareName = result.name;
      this.exportState = 'done';
      LogService.append(this.logPath, 'export',
        `CUBE done size=${result.size} bytes=${result.bytes} first=${result.first.join(',')} ` +
          `uri=${result.uri !== undefined ? result.uri : '-'}`);
    } catch (error) {
      if (job !== this.exportSeq) return;
      this.stopExportCreep();
      this.exportState = 'failed';
      this.exportError = this.messageOf(error);
      this.exportMs = Date.now() - started;
      LogService.append(this.logPath, 'export',
        `CUBE failed reason=${this.exportError} code=-1 ms=${this.exportMs}`);
    } finally {
      this.settleJob(job);
    }
  }

  /**
   * 「分享」按需生成：没先导出、或导出格式没有可分享 uri 时，渲染一档 3400 长边 JPEG
   * 落到 `cacheDir/share/latent_share_<时间>.jpg`，返回可直接交给 Share Kit 的 file uri。
   *
   * 不走 `exportJpeg` 的四态状态机：分享是面板上的独立动作，不该覆盖用户当前看到的
   * 导出结果，也不该把按钮变成「正在导出」。失败只返回原因，由面板 toast。
   */
  async prepareShareJpeg(): Promise<SharePrepResult> {
    const fail = (reason: string): SharePrepResult => {
      LogService.append(this.logPath, 'share', `share: failed reason=${reason}`);
      return { ok: false, uri: '', path: '', name: '', reason: reason };
    };
    const context = this.context;
    if (context === null) return fail('应用上下文未就绪');
    if (this.exportState === 'running') return fail('正在导出，稍后再分享');
    if (this.jobInFlight) return fail('上一次导出正在收尾，稍后再分享');
    if (this.prepShareBusy) return fail('正在准备分享，稍后再试');
    this.prepShareBusy = true;
    // MA-5：渲染/落盘期间登记写盘忙门，存储页清理 share/预览目录时必须等待。
    beginTempWrite();
    try {
      // full 档导出成功后会话会被销毁（A-2）；分享要渲染就必须先把会话重建回来。
      if (!this.mock && needsSessionRebuild(this.sessionOpen, this.token)) {
        this.markPendingRebuild();
        await this.rebuildShoot();
        if (!this.sessionOpen || this.token.length === 0) {
          return fail(this.renderError.length > 0
            ? `会话重建失败：${this.renderError}` : '引擎会话未建立，请等首帧渲染完再分享');
        }
      }
      // 与导出同一个约定：分享必须是画布上那一刻的参数，不是未提交的草稿。
      await this.flushPendingEdits();
      const name = `latent_share_${Date.now()}.jpg`;
      const source: ExportSource = {
        pixelMap: this.mock ? this.pixmap : null,
        width: this.width,
        height: this.height,
        filmId: this.selectedFilmId,
        paperId: this.selectedPaperId,
        frameFormat: frameLabelFor(this.frame.overscan_format),
        sourceUri: this.sourceUri.length > 0 ? this.sourceUri : this.sourceFilePath(),
        sourceExif: this.sourceExif !== null ? this.sourceExif : undefined,
        render: this.mock ? null : (): Promise<RenderPixels> => this.renderExportPixels('preview')
      };
      const result = await exportJpegFile(context, {
        tier: 'preview',
        inputSpace: this.sessionSpace,
        quality: EXPORT_QUALITY,
        upscaleToLongEdge: this.exportLongEdge('preview'),
        gallery: null,
        keepFileCopy: false,
        stagingOnly: true,
        stagingDir: `${context.cacheDir}/share`,
        fileName: name
      }, source, this.logPath);
      if (!result.ok) return fail(result.error !== undefined ? result.error : '渲染失败');
      // B2：只保留最新一份 latent_share_*（分享是低频动作，旧副本不再有用）。
      await pruneShareCopies(context, result.path);
      LogService.append(this.logPath, 'share', `share: on-demand export ok path=${result.path}`);
      return {
        ok: true,
        uri: result.shareUri,
        path: result.path,
        name: result.name.length > 0 ? result.name : name,
        reason: ''
      };
    } catch (error) {
      return fail(this.messageOf(error));
    } finally {
      endTempWrite();
      this.prepShareBusy = false;
    }
  }

  /** 三个导出入口（JPG / DI / LUT）开工前都要清的那一组状态。 */
  private resetExportFields(): void {
    this.exportPct = 0;
    this.exportError = '';
    this.exportName = '';
    this.exportPath = '';
    this.exportVia = '';
    this.exportFallback = '';
    this.exportBytes = 0;
    this.exportMs = 0;
    this.shareUri = '';
    this.shareName = '';
  }

  /**
   * 导出成功后把画布那一帧编成 JPEG 交给项目库。
   * 用画布（≤1600）而不是导出档的像素：preview.jpg 只给网格和分享用，
   * 不必为了它再编一遍 24 MP；projectStore.savePreview 会再缩到 1600 长边。
   */
  private async saveProjectPreview(): Promise<void> {
    const store = this.recipeStore;
    const id = this.projectId;
    if (store === null || id.length === 0 || this.pixmap === null) return;
    try {
      const jpeg = await encodeJpeg(this.pixmap, PREVIEW_JPEG_QUALITY);
      await store.savePreview(id, jpeg);
    } catch (error) {
      LogService.append(this.logPath, 'project',
        `preview FAILED id=${id} error=${this.messageOf(error)}`);
    }
  }

  /**
   * 引擎只有 live/preview/full：full 档 = 会话负片的原始分辨率，所以「标准」就是源尺寸。
   * 模拟渲染的画布只有 900 宽，所以「分享 3400」也要抬到 3400 才有该档的样子。
   */
  private engineTier(tier: ExportTier): 'preview' | 'full' {
    return tier === 'preview' ? 'preview' : 'full';
  }

  /**
   * 重采样目标长边；0 = 不重采样（直接用渲染结果）。
   * 「高像素」= min(源像素, 24 MP)：源图 ≤ 24 MP 时目标就等于源尺寸，不再放大。
   */
  private exportLongEdge(tier: ExportTier): number {
    if (this.mock) {
      if (tier === '24mp') return MOCK_24MP_LONG_EDGE;
      if (tier === 'preview') return MOCK_EXPORT_LONG_EDGE;
      return 0;
    }
    if (tier !== '24mp') return 0;
    const target = this.highPixels;
    if (target <= 0 || target >= this.sourcePixels) return 0;
    if (this.sourceWidth <= 0 || this.sourceHeight <= 0) return 0;
    return Math.round(Math.sqrt(target * (this.sourceWidth / this.sourceHeight)));
  }

  /**
   * 导出后的分级销毁（设计文档 裁决 A-2）：12/24 MP（full 档）导出成功后关掉会话，
   * 把 GPU 侧那份大负片缓存还回去；下次调印相/前期时 pushPrintCommit 会自己重建。
   * 放进 setTimeout：保存成功那一帧先画完，别让 close 卡住 UI。
   */
  private releaseSessionAfterExport(): void {
    setTimeout(() => {
      if (!this.sessionOpen) return;
      this.closeCurrent().then(() => {
        LogService.append(this.logPath, 'export', 'release session OK (A-2 full 档导出后销毁)');
      }).catch((error: Error) => {
        LogService.append(this.logPath, 'export', `release session FAILED ${this.messageOf(error)}`);
      });
    }, 0);
  }

  /** 真机：跑一档渲染并把 `.rgba` 的位置交回导出链。`reprint=true` 由引擎自己降级。 */
  private async renderExportPixels(tier: ExportTier): Promise<RenderPixels> {
    const started = Date.now();
    const report = await renderSession(this.token, this.engineTier(tier), true, this.logPath,
      gradeToArray(this.grade), lggToArray(this.lgg), curveToArray(this.curves),
      hslToArray(this.hsl));
    if (!report.ok) {
      throw new Error(`${report.stage ?? 'render'}: ${report.error ?? 'failed'}`);
    }
    const width = report.width ?? 0;
    const height = report.height ?? 0;
    if (width <= 0 || height <= 0) throw new Error('render 未返回尺寸');
    return {
      width: width,
      height: height,
      rgbaPath: report.rgba_path ?? `${this.logPath}.rgba`,
      elapsedMs: report.elapsed_ms ?? 0,
      reprint: report.reprint ?? 0,
      wallMs: Date.now() - started
    };
  }

  /** 引擎 render 没有进度回调：90% 之前按时间爬，剩下留给编码与落盘。 */
  private startExportCreep(job: number): void {
    this.stopExportCreep();
    this.exportTimer = setInterval(() => {
      if (job !== this.exportSeq) return;
      if (this.exportPct < 90) this.exportPct += 1;
    }, 300);
  }

  private stopExportCreep(): void {
    if (this.exportTimer >= 0) {
      clearInterval(this.exportTimer);
      this.exportTimer = -1;
    }
  }

  private beginJob(job: number): void { this.inflightJob = job; this.jobInFlight = true; }
  private settleJob(job: number): void {
    if (this.inflightJob === job) { this.inflightJob = -1; this.jobInFlight = false; }
  }
  isExportJobBusy(): boolean { return this.jobInFlight; }

  /**
   * v0.56.6：导出遮罩上的「取消」。
   *
   * ★ 语义 = **作废**在途任务，不是打断引擎：native 渲染跑在 taskpool 上会自然跑完，
   *   结果由各导出路径既有的 `job !== this.exportSeq` 守卫丢弃；四条落盘链
   *   （JPEG/DI/DNG/CUBE）在「引擎写完 staging、进相册/picker 之前」也各查一次取消，
   *   已取消就不弹系统保存选择器、直接删 staging 返回 canceled 形态。
   *   真正的引擎中断（`cancelRender`）只适用于显影重建，导出没有对应的 native 取消点。
   */
  cancelExport(): void {
    if (this.exportState !== 'running') return;
    this.exportSeq++;              // 各路径既有的 job 守卫随即作废在途任务
    this.stopExportCreep();
    this.exportPct = 0;
    this.exportState = 'canceled';
    this.exportVia = 'canceled';
    this.exportName = '';
    this.exportPath = '';
    this.shareUri = '';
    LogService.append(this.logPath, 'export', 'export: canceled by user');
  }

  /** 面板的「再导一张」：回到待导态，保留 tier 与参数。 */
  resetExportState(): void {
    if (this.exportState === 'running') return;
    this.exportState = 'idle';
    this.exportPct = 0;
    this.exportName = '';
    this.exportPath = '';
    this.exportVia = '';
    this.exportBytes = 0;
    this.exportMs = 0;
    this.exportError = '';
    this.shareUri = '';
    this.shareName = '';
  }

  // -------------------------------------------------------------------------
  // 渲染管线
  // -------------------------------------------------------------------------

  private stateSnapshot(): Snapshot {
    return {
      filmId: this.selectedFilmId,
      paperId: this.selectedPaperId,
      print: this.printParams(),
      shoot: this.shoot,
      localAdjust: this.localAdjust,
      frame: this.frame,
      grade: this.grade,
      lgg: this.lgg,
      curves: this.curves,
      hsl: this.hsl,
      geometry: this.geometry,
      latitudeCurve: this.latitudeCurve,
      neutralManual: this.neutralManual
    };
  }

  private pushHistory(entry: HistoryEntry): void {
    this.undoStack.push(entry);
    if (this.undoStack.length > HISTORY_DEPTH) this.undoStack.shift();
    this.redoStack = [];
    this.syncHistory();
    this.persistHistory();
    LogService.append(this.logPath, 'history',
      `push ${entry.layer}/${entry.label} depth=${this.undoStack.length}`);
  }

  /**
   * v0.46.3：撤销历史落到项目目录的 `history.json`（不塞进 recipe.json）。
   * 每步存完整快照本体（纯数字/字符串，无 16bit 帧引用），30 步约几十 KB。
   */
  /**
   * 撤销/重做每提交一次就写一次 `history.json`（30 步快照 ≈ 十几 KB 的 JSON）。
   * 原来这里是**同步**写盘，连点 5 次撤销就是 5 次整文件写 + JSON.stringify 全在 UI 线程上。
   * 现在改成 600 ms 防抖合并写；离开编辑器时 `flushHistory()` 兜底，丢不掉最后一步。
   */
  private historyTimer: number = -1;

  private persistHistory(): void {
    if (this.historyTimer >= 0) clearTimeout(this.historyTimer);
    this.historyTimer = setTimeout((): void => {
      this.historyTimer = -1;
      this.writeHistoryNow();
    }, HISTORY_PERSIST_MS);
  }

  /** 立刻落一次 history（离场/配方落盘时用）。 */
  private flushHistory(): void {
    if (this.historyTimer < 0) return;
    clearTimeout(this.historyTimer);
    this.historyTimer = -1;
    this.writeHistoryNow();
  }

  private writeHistoryNow(): void {
    const store = this.recipeStore;
    const id = this.projectId;
    if (store === null || id.length === 0) return;
    const payload: PersistedHistory = {
      version: 1,
      undo: this.undoStack,
      redo: this.redoStack
    };
    store.writeHistoryText(id, JSON.stringify(payload));
  }

  /** 打开项目后恢复历史；文件缺失/损坏/字段不合法 → 静默回空栈，不崩。 */
  private restoreHistory(): void {
    const store = this.recipeStore;
    const id = this.projectId;
    if (store === null || id.length === 0) return;
    const text = store.readHistoryText(id);
    if (text.length === 0) return;
    try {
      const parsed = JSON.parse(text) as PersistedHistory;
      const undo = parsed.undo;
      const redo = parsed.redo;
      if (!Array.isArray(undo) || !Array.isArray(redo)) {
        this.undoStack = [];
        this.redoStack = [];
        this.syncHistory();
        return;
      }
      this.undoStack = this.sanitizeHistory(undo);
      this.redoStack = this.sanitizeHistory(redo);
      this.syncHistory();
      LogService.append(this.logPath, 'history',
        `restored undo=${this.undoStack.length} redo=${this.redoStack.length}`);
    } catch (error) {
      this.undoStack = [];
      this.redoStack = [];
      this.syncHistory();
      LogService.append(this.logPath, 'history', 'restore failed -> empty stacks');
    }
  }

  private sanitizeHistory(list: HistoryEntry[]): HistoryEntry[] {
    const out: HistoryEntry[] = [];
    for (let i = 0; i < list.length; i++) {
      const entry = list[i];
      if (entry === null || entry === undefined || entry.snapshot === undefined) continue;
      if (entry.layer !== 'print' && entry.layer !== 'shoot' &&
        entry.layer !== 'grade' && entry.layer !== 'geometry' &&
        entry.layer !== 'local' && entry.layer !== 'preset') continue;
      // v0.49.0 审查 M9：老 history.json 的 frame/shoot 可能缺键；读历史时补齐，
      // 否则 applySnapshot 之后第一次 shootJson 会拿到 undefined。
      entry.snapshot.frame = normalizeFrame(entry.snapshot.frame ?? NEUTRAL_FRAME);
      entry.snapshot.shoot = normalizeShoot(entry.snapshot.shoot);
      entry.snapshot.localAdjust = normalizeLocalAdjust(entry.snapshot.localAdjust);
      // v0.55.0：老 history.json 没有这两项（当时不进快照 = 撤销不动它们）。
      // 补成**当前工程**的值，保持「老历史撤销不改曲线 / 不改手调标志」的原有行为；不抛。
      const rawCurve = entry.snapshot.latitudeCurve as string | undefined;
      entry.snapshot.latitudeCurve = isLatitudeCurve(rawCurve) ? (rawCurve as string) : this.latitudeCurve;
      const rawManual = entry.snapshot.neutralManual as boolean | undefined;
      entry.snapshot.neutralManual = rawManual === true || rawManual === false
        ? rawManual : this.neutralManual;
      out.push(entry);
    }
    if (out.length > HISTORY_DEPTH) out.splice(0, out.length - HISTORY_DEPTH);
    return out;
  }

  private syncHistory(): void {
    this.undoCount = this.undoStack.length;
    this.redoCount = this.redoStack.length;
    const top = this.undoStack.length > 0 ? this.undoStack[this.undoStack.length - 1].layer : '';
    this.undoLayer = top === 'print' || top === 'shoot' || top === 'grade' ||
      top === 'geometry' || top === 'local' || top === 'preset' ? top : '';
  }

  /**
   * 把界面切到目标快照。
   * - 胶片变了（或没有会话）：close + open + render，2.3 s，按钮标"重建"；
   * - 只动印相层：setParams + reprint，348 ms。
   */
  private async applySnapshot(snap: Snapshot, layer: UndoLayer): Promise<void> {
    const filmChanged = snap.filmId !== this.selectedFilmId;
    // MA-1：撤销/重做/换材料都会改画面，先让缓存的分享 uri 失效。
    this.invalidateShare('snapshot');
    this.selectedFilmId = snap.filmId;
    this.selectedPaperId = snap.paperId;
    this.exposure = snap.print.print_exposure;
    this.cmActive = snap.print.contrast_mask_active;
    this.cmHighlights = snap.print.contrast_mask_highlights;
    this.cmShadows = snap.print.contrast_mask_shadows;
    this.cmCore = snap.print.contrast_mask_core;
    this.cmScale = snap.print.contrast_mask_scale;
    this.glareAmount = snap.print.glare_amount;
    this.scanBlur = snap.print.scanner_lens_blur;
    this.scanWhite = snap.print.scanner_white_correction;
    this.scanBlack = snap.print.scanner_black_correction;
    this.cNeutral = snap.print.c_filter_neutral ?? 0;
    this.mNeutral = snap.print.m_filter_neutral ?? 65;
    this.yNeutral = snap.print.y_filter_neutral ?? 55;
    this.illuminant = snap.print.enlarger_illuminant ?? 'TH-KG3';
    this.glareActive = snap.print.glare_active ?? true;
    this.mFilter = snap.print.m_filter_shift;
    this.yFilter = snap.print.y_filter_shift;
    this.preflash = snap.print.preflash_exposure;
    this.shoot = normalizeShoot(snap.shoot);
    this.localAdjust = normalizeLocalAdjust(snap.localAdjust);
    this.frame = normalizeFrame(snap.frame ?? NEUTRAL_FRAME);
    // v0.55.0：宽容度解算键 + 手调中性滤镜标志跟着快照回来（老快照缺项 → 默认曲线 / false）。
    const nextCurve = latitudeCurveOr(snap.latitudeCurve);
    const curveChanged = nextCurve !== this.latitudeCurve;
    this.latitudeCurve = nextCurve;
    // 增量路径（pushShootCommit）靠 pending 带曲线；整条重建由 syncParams 整份写。
    this.latitudeCurvePending = curveChanged ? nextCurve : '';
    // 「撤销测量」的改前值属于旧时间线：快照已经把曲线带回来了，不能再让它覆盖一次。
    this.latitudePrevShoot = null;
    this.latitudePrevCurve = nextCurve;
    this.latitudeMeasured = false;
    this.neutralManual = snap.neutralManual === true;
    // FR-105①：调色跟着快照回来。老快照没有这一项 → parseGrade 补中性。
    this.grade = parseGrade(snap.grade);
    // LGG 同理（老快照没有这一项 → parseLgg 补中性）。
    this.lgg = parseLgg(snap.lgg);
    // 曲线同理（老快照没有这一项 → parseCurves 补中性）。
    this.curves = parseCurves(snap.curves);
    // HSL 同理（v0.41.0；老快照没有这一项 → parseHsl 补中性）。
    this.hsl = parseHsl(snap.hsl);
    // FR-107：几何同理。老快照/老配方没有这一项 → parseGeometry 补中性（不抛）。
    this.geometry = parseGeometry(snap.geometry);
    // 撤销/重做可能把画幅改回另一个比例：先把 prepared 调回目标画幅，再决定要不要重开。
    const reframed = await this.prepareBorderFrame();
    // 'geometry' 与 'shoot' 同一条路：几何键也是 live=false，撤一次要整条重建负片。
    const needsShoot = filmChanged || layer === 'shoot' || layer === 'geometry' ||
      layer === 'local' || layer === 'preset' || !this.sessionOpen || reframed || curveChanged;
    if (needsShoot) {
      // P0-1：胶片/画幅层是整条重建，`prepareBorderFrame()` 到 `runRebuild()` 置 `open`
      // 之间同样有几百毫秒的空窗，这里先把「已排期待重建」置上。
      this.markPendingRebuild();
      // 审计 E：重建被 `canSkipRebuild()` 跳过时，`runRebuild()` 自己会补一次调色重算。
      await this.rebuildShoot();
    } else if (layer === 'grade') {
      // 撤销/重做可能把调色从「全中性」翻到「非中性」（或反过来）：`io.source_direct`
      // 是 SHOOT 层、非 live 的键，`regradeLive` 只重跑 16bit 缓存上的调色，不会让
      // 胶片/印相链退出或重新进入。条件翻面时必须整条重建。
      if (this.sourceDirectWanted() !== this.committedSourceDirect) {
        this.markPendingRebuild();
        await this.rebuildShoot();
        // 重建成功时 commitPrintHistoryReset() 已把调色四组落成当前值；失败则保持旧基线。
      } else {
        // 只动调色的那一层：重跑 16bit 缓存上的调色，**不进引擎**（锚点 A6）。
        // 审计 F：成功后必须回写 committed 调色四组，否则「撤销后把滑杆拖回原值」
        // 会被 `runGradeCommit()` 拿过期基线判成「没变」而跳过。
        const ok = await this.regradeLive('undo');
        if (ok) this.syncCommittedGrade();
      }
    } else {
      const ok = await this.pushPrintCommit();
      if (ok) {
        // 重印那一帧带的就是当前调色。
        this.syncCommittedGrade();
      } else if (!this.gradeCommitted() && this.renderState !== 'failed' && !this.developingNow) {
        // 印相没变（pushPrintCommit 早退）但调色与画面不一致：补一次调色重算。
        const regraded = await this.regradeLive('snapshot');
        if (regraded) this.syncCommittedGrade();
      }
    }
    this.scheduleRecipeSave();
  }

  /** 画面上的调色四组是不是就是当前字段值（审计 E / F 的唯一判据）。 */
  private gradeCommitted(): boolean {
    return sameGrade(this.grade, this.committedGrade) && sameLgg(this.lgg, this.committedLgg) &&
      sameCurves(this.curves, this.committedCurves) && sameHsl(this.hsl, this.committedHsl);
  }

  /** 画面已经按当前调色出过一帧：把四组基线一起推到当前值。 */
  private syncCommittedGrade(): void {
    this.committedGrade = this.grade;
    this.committedLgg = this.lgg;
    this.committedCurves = this.curves;
    this.committedHsl = this.hsl;
    this.gradePending = null;
  }

  /** SHOOT 层：整条重来。进度条两段（开负片 0→45，出片 45→100）。
   *  `ownerJob > 0` 时沿用调用方（beginOpen / boot）的任务号，不另起一个。
   *
   *  R11：这里同时是「重建单飞闸门」。
   *  - 每次请求先领一个 epoch（只有最新的 epoch 允许出片）；
   *  - 已有一条链在跑时，新请求只记一个 pending 位，由链尾用**最新**字段补跑一次；
   *  - 这样快速连点 A→B→A 不会排三条 close/open 队列，中间那次也不会把 2.3 s 白烧在
   *    「渲完再丢掉」上（跳过而不是排队，见 report-r11-interrupt §2-②）。 */
  private async rebuildShoot(ownerJob: number = 0): Promise<void> {
    const epoch = nextEpoch(this.rebuildEpoch);
    this.rebuildEpoch = epoch;
    // 单飞：**任何**请求（含 ownerJob>0 的页面级打开）都不许另起一条链。
    // v0.34.1 M1：旧写法 `inFlight && ownerJob <= 0` 让「'open' 期改印相参数」这类
    // `!sessionOpen` 分支直接开第二条链 → 引擎同时握两份 16bit 缓冲。
    // 页面级打开的「必须执行」语义改由链尾承接：把它的 job 一起记下来。
    if (shouldCoalesce(this.rebuildInFlight, ownerJob)) {
      this.rebuildPending = true;
      if (ownerJob > 0) this.rebuildPendingJob = ownerJob;
      LogService.append(this.logPath, 'render',
        `coalesce epoch=${epoch} film=${this.selectedFilmId} ` +
        `(rebuild in flight, pendingJob=${this.rebuildPendingJob})`);
      return;
    }
    const chain = ++this.rebuildChain;
    this.rebuildInFlight = true;
    try {
      let current = epoch;
      let job = ownerJob;
      for (;;) {
        this.rebuildPending = false;
        await this.runRebuild(job, current);
        // 链尾补跑沿用被合并掉的那次的任务号（页面级打开不能被悄悄作废）。
        job = this.rebuildPendingJob;
        this.rebuildPendingJob = 0;
        if (!this.rebuildPending) break;
        current = this.rebuildEpoch;
        LogService.append(this.logPath, 'render', `rerun epoch=${current} (coalesced)`);
      }
    } finally {
      // 只有真正的链尾才收闸：被超车的旧链不能替还在跑的那条把闸门打开。
      if (this.rebuildChain === chain) {
        this.rebuildInFlight = false;
        this.rebuildPendingJob = 0;
      }
    }
  }

  /** 重建单飞链里的一趟。`epoch` 被超车就早退并置 pending，不判失败也不留半截状态。 */
  private async runRebuild(ownerJob: number, epoch: number): Promise<void> {
    const job = ownerJob > 0 ? ownerJob : ++this.jobSeq;
    if (this.dropStale(job)) return;
    // A→B→A 的第三下：会话里已经就是这套参数，重建没有意义（白烧 2.3 s）。
    if (ownerJob <= 0 && this.canSkipRebuild()) {
      LogService.append(this.logPath, 'render', `skipped: session already ${this.sessionSignature}`);
      // 审计 E：`canSkipRebuild()` 只看进引擎的那些层；调色（六杆 / LGG / 曲线 / HSL）不进引擎。
      // 只动过调色时点重置 / 套配方 / 撤销，这里若直接收尾，滑杆归零了画面还是旧调色。
      if (!this.gradeCommitted()) {
        const ok = await this.regradeLive('skip-rebuild');
        if (ok) {
          this.syncCommittedGrade();
          this.endRender('full');
          this.dirty = false;
        } else if (this.renderState !== 'failed') {
          this.clearPendingRebuild();
        }
        return;
      }
      this.endRender('full');
      this.dirty = false;
      return;
    }
    // 任何一条早退都要停 creep，否则离场后 interval 还在跑（R11 内存/泄漏项）。
    const bail = (): void => {
      this.stopCreep();
    };
    this.renderError = '';
    this.renderState = 'open';
    // v0.47.6：源图/画幅/色域/位深都没变时，不必 close/open——只发 set_params 再渲染。
    // 依据 测试报告 §2.4：每次 spk_close 都会 trim_pool，下次首帧重付 ~300 ms。
    const fast = this.canReuseSession();
    LogService.append(this.logPath, 'render',
      `rebuild fast=${fast ? 1 : 0} session=${this.sessionOpen ? 1 : 0} ` +
      `same_prepared=${this.prepared !== null && this.prepared === this.sessionPrepared ? 1 : 0} ` +
      `space=${this.sessionSpace}->${this.inputSpace}`);
    if (fast) {
      const fastOk = await this.runFastRebuild(job, epoch);
      if (fastOk) return;
      if (this.dropStale(job)) return;
      // 快路径失败（会话被外部拆掉/引擎拒绝 delta）：回退到 close/open 慢路径，
      // 保证「重建」这个用户动作不会因为优化路径而失败。
      LogService.append(this.logPath, 'render', 'fast rebuild failed -> fallback close/open');
      this.renderError = '';
      this.renderState = 'open';
    }
    this.progressPct = 2;
    this.startCreep(45, job);
    try {
      await this.closeCurrent();
      if (this.dropStale(job)) { bail(); return; }
      if (this.supersededByNewer(epoch, 'after close')) { bail(); return; }
      await this.openNegative(job);
      if (this.dropStale(job)) { bail(); return; }
      if (this.supersededByNewer(epoch, 'after open')) { bail(); return; }
      this.stopCreep();
      this.progressPct = 45;
      // FR-102：进入 render 的唯一入口。引擎不可用（模拟器无 Vulkan / 初始化失败）
      // 就落 unsupported 并解锁，绝不把页面挂在「显影中」上。
      if (!this.beginRender()) { bail(); return; }
      this.startCreep(96, job);
      // 新会话的负片是新的，print 参数要重新写一遍（open 只带材料与边）。
      await this.syncParams(job);
      if (this.dropStale(job)) { bail(); return; }
      if (this.supersededByNewer(epoch, 'before render')) { bail(); return; }
      const ok = await this.renderLive(false, job, epoch);
      if (this.dropStale(job)) { bail(); return; }
      this.stopCreep();
      this.progressPct = ok ? 100 : this.progressPct;
      if (ok) {
        this.markRendered();
        this.endRender('full');
        this.frameState = 'done';
        this.dirty = false;
        this.commitPrintHistoryReset();
        this.rebuildCount++;
      }
    } catch (error) {
      if (this.dropStale(job)) { bail(); return; }
      this.stopCreep();
      this.markFailed();
      this.renderError = this.messageOf(error);
      this.frameState = 'failed';
      this.frameDetail = this.renderError;
      this.fail('render', this.renderError, this.logPath);
      LogService.append(this.logPath, 'render', `stack=${(error as Error).stack ?? '(none)'}`);
    }
  }

  /**
   * v0.47.6：这次重建能不能复用现有会话。
   * 必须重开的情况只有四种：换了 `prepared`（新图/画幅裁切/位深）、输入色域变了、
   * 会话已经不在、引擎这次不可用。胶片/相纸/印相/前期/几何/边框都只是参数，走 delta。
   */
  private canReuseSession(): boolean {
    if (!this.sessionOpen || this.token.length === 0) return false;
    if (this.prepared === null || this.prepared !== this.sessionPrepared) return false;
    if (this.inputSpace !== this.sessionSpace) return false;
    if (this.engineUnsupported) return false;
    return this.mock || this.engineState === 'done';
  }

  /**
   * 快路径的一趟：不 close/open，`syncParams` 发全量 delta 后渲染一帧。
   * 返回 false 表示「快路径本身不可用」，由调用方回退慢路径（这里不判失败）。
   */
  private async runFastRebuild(job: number, epoch: number): Promise<boolean> {
    const bail = (): void => {
      this.stopCreep();
    };
    this.progressPct = 45;
    try {
      if (!this.beginRender()) { bail(); return false; }
      this.startCreep(96, job);
      const invalidated = await this.syncParams(job);
      if (this.dropStale(job)) { bail(); return true; }
      if (this.supersededByNewer(epoch, 'before fast render')) { bail(); return true; }
      // 只脏了印相层（曝光/M/Y/相纸）就重印，省掉负片链；其余（胶片/边框/几何）冷渲。
      const ok = await this.renderLive(invalidated === 'print', job, epoch);
      if (this.dropStale(job)) { bail(); return true; }
      this.stopCreep();
      if (!ok) {
        LogService.append(this.logPath, 'render', `fast render not ok state=${this.renderState}`);
        return false;
      }
      this.progressPct = 100;
      this.markRendered();
      this.endRender('full');
      this.frameState = 'done';
      this.dirty = false;
      this.commitPrintHistoryReset();
      this.rebuildCount++;
      return true;
    } catch (error) {
      if (this.dropStale(job)) { bail(); return true; }
      this.stopCreep();
      LogService.append(this.logPath, 'render',
        `fast rebuild error=${this.messageOf(error)} -> fallback`);
      return false;
    }
  }

  /**
   * 中途被更新的请求超车：置 pending 并让本条链提前收尾。
   * 注意「跳过 ≠ 取消用户意图」：链尾会按最新字段补跑，所以只是丢掉这条过期链路。
   */
  private supersededByNewer(epoch: number, where: string): boolean {
    if (!isSuperseded(epoch, this.rebuildEpoch)) return false;
    this.rebuildPending = true;
    this.stopCreep();
    // B2：只作废任务号的话，旧帧还要跑完 2.3 s 才让位（真机上就是「连点两下，第二下要等」）。
    // 引擎在下一个节点边界退出，这里立刻把它打停。
    this.cancelInflight();
    LogService.append(this.logPath, 'render',
      `superseded epoch=${epoch} latest=${this.rebuildEpoch} at ${where}`);
    return true;
  }

  /** 开会话时的条件指纹：只有它变了才真的需要 close/open（材料/色域/裁剪边）。 */
  private currentSignature(): string {
    return `${this.selectedFilmId}|${this.selectedPaperId}|${this.inputSpace}|` +
      `${this.cropFormat}|pair=${this.cropPair ? 1 : 0}|gate=${this.gateKey}`;
  }

  /** 当前会话是不是已经就是「用户最后要的那套」——是的话重建纯属白烧。 */
  private canSkipRebuild(): boolean {
    if (!this.sessionOpen || this.pixmap === null) return false;
    if (this.renderState !== 'full') return false;
    if (this.sessionSignature.length === 0 || this.sessionSignature !== this.currentSignature()) return false;
    return samePrint(this.printParams(), this.committedPrint) &&
      this.selectedPaperId === this.committedPaperId &&
      this.engineFilmId() === this.committedFilmId &&
      sameShoot(this.shoot, this.committedShoot) &&
      sameLocalAdjust(this.localAdjust, this.committedLocalAdjust) &&
      sameFrame(this.frame, this.committedFrame) &&
      // 几何同样必须一致：否则「撤印相」会跳过重建，几何改动就留在画面上了。
      sameGeometry(this.sessionGeometry(), this.committedGeometry) &&
      // v0.55.0：宽容度解算键也是会话状态；撤销 / 重置只改了曲线时不能跳过。
      this.latitudeCurve === this.committedLatitudeCurve &&
      // 重置要求引擎重查中性滤镜表：这次必须真的发一次 set_params。
      !this.neutralRedigest &&
      // 默认态直出是 SHOOT 层、非 live：条件变了就必须重建 pipeline，不能跳过。
      this.sourceDirectWanted() === this.committedSourceDirect;
  }

  /** 新负片的印相参数基线：本次打开时的值就是"已提交"值。 */
  private commitPrintHistoryReset(): void {
    this.committedPrint = this.printParams();
    this.committedPaperId = this.selectedPaperId;
    // 调色层同理：刚重建完的帧已经带上了当前调色，所以它就是"已提交"基线。
    this.committedGrade = this.grade;
    this.committedLgg = this.lgg;
    this.committedCurves = this.curves;
    this.committedHsl = this.hsl;
    // 几何：新负片就是按当前八键开的，所以它也是基线（否则第一次拖几何会发空 delta）。
    this.committedGeometry = this.sessionGeometry();
    this.committedLocalAdjust = this.localAdjust;
    // 刚同步完的会话就是按当前条件建的：直出基线跟引擎一起落。
    this.committedSourceDirect = this.sourceDirectWanted();
    this.pendingSnapshot = null;
    this.gradePending = null;
  }

  /**
   * v0.54.0 审计 A2 / A8：新会话 = 引擎默认印相层。
   * - `committedPrint` 置为引擎基线（中性滤镜用会话真值），下一次 syncParams 补发所有与之不同的键；
   * - 用户没手调过中性滤镜时，界面读数跟着引擎真值走（原先写死 0/65/55，与画面不符）。
   */
  private resetPrintBaseline(neutral: NeutralFilters | undefined): void {
    const c = neutral !== undefined ? neutral.c : NEUTRAL_PRINT.c_filter_neutral;
    const m = neutral !== undefined ? neutral.m : NEUTRAL_PRINT.m_filter_neutral;
    const y = neutral !== undefined ? neutral.y : NEUTRAL_PRINT.y_filter_neutral;
    this.committedPrint = engineBaselinePrint(c, m, y);
    // 新会话的引擎参数全是默认值（`io.source_direct=false`）。基线必须回到 false，
    // 否则「在直出状态下换图 / 导出后重建」时 `buildDelta` 会因为 wanted 与旧基线
    // 同为 true 而**不发**这个键，新会话就悄悄跑回印相链。
    this.committedSourceDirect = false;
    if (!this.neutralManual && neutral !== undefined) {
      this.cNeutral = c;
      this.mNeutral = m;
      this.yNeutral = y;
    }
  }

  /**
   * v0.54.0 审计 A6：换相纸 / 光源后引擎 digest() 按表重算了中性滤镜。
   * - 用户手调过：把界面值补发回去（否则静默丢失）；
   * - 没手调过：界面读数改成引擎新值。
   * 返回 true 表示又发了一次 set_params。
   */
  private async reconcileNeutral(job: number, neutral: NeutralFilters | undefined): Promise<boolean> {
    if (neutral === undefined) return false;
    if (!this.neutralManual) {
      this.cNeutral = neutral.c;
      this.mNeutral = neutral.m;
      this.yNeutral = neutral.y;
      return false;
    }
    const fix = neutralResyncDelta(true, this.cNeutral, this.mNeutral, this.yNeutral,
      neutral.c, neutral.m, neutral.y);
    if (fix.length === 0 || this.mock) return false;
    const reply = await setSessionParams(this.token, fix);
    if (this.dropStale(job)) return false;
    if (!reply.ok) throw new Error(`${reply.stage ?? 'set_params'}: ${reply.error ?? 'failed'}`);
    LogService.append(this.logPath, 'set_params', `${fix} reason=neutral_resync`);
    return true;
  }

  private async closeCurrent(): Promise<void> {
    this.liveReady = false;
    this.sessionOpen = false;
    this.sessionSignature = '';
    this.committedFilmId = '';
    this.sessionPrepared = null;
    if (this.token.length === 0 || this.mock) {
      this.token = '';
      return;
    }
    const token = this.token;
    this.token = '';
    try {
      await closeSession(token);
      LogService.append(this.logPath, 'closeSession', `token=${token}`);
    } catch (error) {
      LogService.append(this.logPath, 'closeSession', `ignored ${this.messageOf(error)}`);
    }
  }

  private async openNegative(job: number): Promise<void> {
    if (this.mock) {
      await delay(MOCK_OPEN_MS);
      if (this.dropStale(job)) return;
      this.token = `mock-${job}`;
      this.sessionOpen = true;
      this.sessionPrepared = this.prepared;
      this.committedFilmId = this.engineFilmId();
      this.resetPrintBaseline(undefined);
      this.liveReady = false;
      return;
    }
    const prepared = this.prepared;
    if (prepared === null) {
      // 引擎没起来时 prepared 永远是 null。直接报「样张未准备」会让用户以为是照片坏了，
      // 实际是 boot 失败（模拟器/无 Vulkan 设备）。把真正的错误抬上来，安全模式的重试才有意义。
      if (this.engineState === 'failed' || this.engineState === 'blocked') {
        throw new Error(`引擎不可用 ${this.error.length > 0 ? this.error : this.engineDetail}`);
      }
      throw new Error('样张未准备');
    }
    this.sessionSpace = normalizeSpace(AppStorage.get<string>('inputSpace'));
    // 新会话已经按这个档开了：界面上「当前档」的显示要跟着会话走，而不是跟着设置走。
    this.inputSpace = this.sessionSpace;
    // 16bit：引擎输入是 native 里那份 0..1 线性 float 缓冲，全程不过 8bit；
    // 其余格式仍旧把 RGBA8 送过去（`openSession` 语义不变）。
    const report = prepared.nativeToken.length > 0
      ? await openSessionLinear(prepared.nativeToken, this.logPath, this.params(LIVE_EDGE),
        prepared.nativeCrop ?? '')
      : await openSession(prepared.rgba, prepared.width, prepared.height, this.logPath,
        this.params(LIVE_EDGE));
    if (this.dropStale(job)) {
      // 会话已经开出来了但任务作废：把这份 token 关掉，别把 A 的会话留在引擎里。
      const staleToken = report.token ?? '';
      if (staleToken.length > 0) closeSession(staleToken).catch(() => {});
      return;
    }
    if (!report.ok) throw new Error(`${report.stage ?? 'open'}: ${report.error ?? 'failed'}`);
    this.token = report.token ?? '';
    this.sessionOpen = this.token.length > 0;
    // 记下「这套开图条件」（材料/色域/裁剪边）：A→B→A 回到同一套时直接跳过重建。
    this.sessionSignature = this.currentSignature();
    this.sessionPrepared = this.prepared;
    // params() 开会话时已经带了 film_stock：这就是会话里的胶片。
    this.committedFilmId = this.engineFilmId();
    // v0.54.0 审计 A2：新会话的印相层是引擎默认值。基线从这里重来，syncParams 才会把
    // 用户调过、之后没再动的键（曝光、M/Y、预闪…）重新发进去。
    this.resetPrintBaseline(report.neutral);
    this.liveReady = false;
    // B5：新会话从 1600 档起步，先给一帧 800 的快帧。
    this.quickFramePending = true;
    if (!this.sessionOpen) throw new Error('open 未返回 token');
    LogService.append(this.logPath, 'openSession',
      `token=${this.token} ${report.width}x${report.height} ` +
      `bits=${prepared.nativeToken.length > 0 ? 16 : 8} ` +
      `open_ms=${(report.open_ms ?? 0).toFixed(1)} fast=0`);
  }

  /** 会话建立后把印相层 + 前期层参数同步进去（只在重建时用，重印走增量 delta）。 */
  private async syncParams(job: number): Promise<string> {
    const next = this.printParams();
    // 新会话的负片参数是引擎默认值，不是界面值：SHOOT 层（含边框 15 键）要整份写一遍。
    // 宽容度那四个"解算键"不在 interface 状态里，但新会话同样回到引擎默认值——
    // 量过之后再换胶片/换照片重建时，房间还在、knee 却静默回默认，所以这里跟着写一份。
    // 几何八键同样要整份写。★ 中性时也必须发（v0.54.0 撤销失效根因）：复用会话
    // （fast rebuild）时引擎里还留着上一次的 `geometry_quarter_turns`，若中性只发 `'{}'`，
    // 撤销回 0° 的画面不会转回来。A4 恒等锚点说的是「编辑 delta 不发几何键」，
    // 由 `geometryDelta()` 保证，与这里整份同步不冲突。
    // v0.54.0 / A2：复用会话时换了胶片必须带 film_stock，否则引擎不重读 profile（engine.cpp:1783）。
    // 与会话里已提交的胶片相同就不带，免得每次同步都触发 stock_change 整条重建。
    const engineFilm = this.engineFilmId();
    // 默认态直出：新会话的引擎默认是 false，所以首次同步必须把 true 发进去。
    const direct = this.sourceDirectWanted();
    let delta = mergeDelta(mergeDelta(mergeDelta(
      mergeDelta(mergeDelta(mergeDelta(mergeDelta(mergeDelta(
        this.buildDelta(next, this.selectedPaperId, direct),
        shootJson(this.shoot)), this.frameJsonForSession()), this.geometryJsonForSession()),
        this.latitudeCurve), localJson(this.localAdjust)), `{"film_bypass":${this.noFilm}}`),
      filmStockDelta(engineFilm, this.committedFilmId)),
      `{"scan_film":${this.film !== null && this.film.kind === 'color-reversal'}}`);
    const sentCurve = this.latitudeCurve;
    // 重置：强制带 print_stock（值不变），引擎走 stock_change → digest() 重查中性滤镜表，
    // 回包里的 neutral 再由下面的 reconcileNeutral 写回界面读数。
    if (this.neutralRedigest && !delta.includes('"print_stock"')) {
      delta = mergeDelta(delta, `{"print_stock":"${this.selectedPaperId}"}`);
    }
    this.neutralRedigest = false;
    if (delta === '{}') {
      this.committedPrint = next;
      this.committedShoot = this.shoot;
      this.committedFrame = this.frame;
      this.committedGeometry = this.sessionGeometry();
      this.committedLocalAdjust = this.localAdjust;
      this.committedPaperId = this.selectedPaperId;
      this.committedFilmId = engineFilm;
      this.committedLatitudeCurve = sentCurve;
      this.committedSourceDirect = direct;
      return '';
    }
    let invalidated = '';
    if (this.mock) {
      await delay(16);
    } else {
      logParams(delta, 'layer=print');
      const reply = await setSessionParams(this.token, delta);
      if (this.dropStale(job)) return '';
      if (!reply.ok) throw new Error(`${reply.stage ?? 'set_params'}: ${reply.error ?? 'failed'}`);
      invalidated = reply.invalidated ?? '';
      LogService.append(this.logPath, 'set_params',
        `${delta} invalidated=${invalidated.length > 0 ? invalidated : '?'} ms=${(reply.ms ?? 0).toFixed(1)}`);
      // A6：delta 里带了相纸 / 胶片 / 光源时引擎会重跑 digest()，中性滤镜可能被表值覆盖。
      if (delta.includes('"print_stock"') || delta.includes('"film_stock"') ||
        delta.includes('"enlarger_illuminant"')) {
        await this.reconcileNeutral(job, reply.neutral);
        if (this.dropStale(job)) return '';
      }
    }
    if (this.dropStale(job)) return '';
    // 中性滤镜跟随引擎时，next 里还是换纸前的旧值；以 reconcile 之后的界面值为准。
    this.committedPrint = this.printParams();
    this.committedShoot = this.shoot;
    this.committedFrame = this.frame;
    this.committedGeometry = this.sessionGeometry();
    this.committedLocalAdjust = this.localAdjust;
    this.committedPaperId = this.selectedPaperId;
    this.committedFilmId = engineFilm;
    this.committedLatitudeCurve = sentCurve;
    this.committedSourceDirect = direct;
    // 快路径不经 openNegative：会话里的材料已经换成当前这套，指纹跟着更新，
    // 否则 A→B（快路径）→A 时 canSkipRebuild 会拿旧指纹 A 判「已经是 A」而跳过，引擎停在 B。
    this.sessionSignature = this.currentSignature();
    return invalidated;
  }

  /**
   * 重建/复用会话时的几何八键：**始终整份发**，中性也发。
   * v0.54.0：`applySnapshot('geometry')` 撤销回中性后，复用会话里引擎仍是旧角度；
   * 只发 `'{}'` 会让画面停在旋转后的状态（真机撤销失效）。
   */
  private geometryJsonForSession(): string {
    return geometryJson(this.sessionGeometry());
  }

  private params(longEdge: number): RenderParams {
    return {
      input_color_space: normalizeSpace(AppStorage.get<string>('inputSpace')),
      output_color_space: OUTPUT_COLOR_SPACE,
      film_stock: this.engineFilmId(),
      print_stock: this.selectedPaperId,
      film_bypass: this.noFilm,
      preview_long_edge: longEdge,
      filter_shift_scale: FILTER_SHIFT_SCALE
    };
  }

  /**
   * B5 快帧：把 live 档的长边临时降到 800 渲一帧并发布，然后把长边调回 1600。
   * 全程吞掉错误——快帧是纯优化，它失败不能让正式那一帧跟着失败。
   * 注意 finally 里必须把长边调回去：否则后面的正式渲染也停在 800，画面永远是糊的。
   */
  private async tryQuickFrame(job: number): Promise<void> {
    const started = Date.now();
    try {
      const applied = await setSessionParams(this.token, `{"preview_long_edge":${QUICK_EDGE}}`);
      if (!applied.ok) return;
      const report = await renderSession(this.token, 'live', false, this.logPath,
        gradeToArray(this.grade), lggToArray(this.lgg), curveToArray(this.curves),
        hslToArray(this.hsl), true);
      if (this.dropStale(job) || !report.ok) return;
      const width = report.width ?? 0;
      const height = report.height ?? 0;
      if (width <= 0 || height <= 0) return;
      const buffer = takeLiveFrame(this.token);
      if (buffer === null) return;
      this.notePictureRect(report.overscan);
      this.publishFrame(buffer, width, height, report.elapsed_ms ?? 0, 0,
        report.total_bytes ?? 0, '');
      LogService.append(this.logPath, 'frame',
        `quick ${width}x${height} edge=${QUICK_EDGE} wall_ms=${Date.now() - started}`);
    } catch (error) {
      LogService.append(this.logPath, 'frame', `quick failed: ${this.messageOf(error)}`);
    } finally {
      try {
        await setSessionParams(this.token, `{"preview_long_edge":${LIVE_EDGE}}`);
      } catch (error) {
        LogService.append(this.logPath, 'frame', `quick restore failed: ${this.messageOf(error)}`);
      }
    }
  }

  /**
   * 一次出片。`reprint=true` 只在 live 档已有负片时才真的重印——冷档一律
   * `reprint=false`，否则引擎会静默补跑负片并回 `reprint=0`（engine.cpp:1232），
   * 界面就会把 2.3 s 谎报成 348 ms。
   */
  private async renderLive(reprint: boolean, job: number, epoch: number = this.rebuildEpoch): Promise<boolean> {
    if (this.dropStale(job)) return false;
    const useReprint = reprint && this.liveReady;
    if (!useReprint) {
      // 冷渲染也必须走 beginRender()：它同时上表看门狗（引擎卡死 8 s → 自动解锁）。
      if (!this.beginRender()) { this.stopCreep(); return false; }
      // 从 45% 重新起：上一次渲染收尾留的 100% 不能带到新的冷渲染里。
      this.progressPct = 45;
      this.startCreep(96, job);
    } else {
      this.renderState = 'reprint';
    }
    const started = Date.now();
    try {
      if (this.mock) {
        await delay(useReprint ? MOCK_REPRINT_MS : MOCK_REBUILD_MS);
        if (this.dropStale(job)) { this.stopCreep(); return false; }
        if (this.supersededByNewer(epoch, 'after mock render')) return false;
        const width = MOCK_WIDTH;
        const height = MOCK_HEIGHT;
        const buffer = mockFrame(width, height, this.printParams(), useReprint);
        // 调色层（v0.35.0）：假图也过一遍**同一支** native 核（8→16→8），否则在
        // 没有 Vulkan 的模拟器上拖滑杆画面不会变——验收就没法截图。
        gradeRgba8(buffer, width, height, gradeToArray(this.grade), lggToArray(this.lgg),
          curveToArray(this.curves), hslToArray(this.hsl));
        // 几何（v0.37.0 / FR-107）：同一条理由。模拟器上引擎不跑，用 `model/geometryParams`
        // 的 mock 核（先裁 → 再转 → 再镜像，与 `pipeline.cpp` 的 node_geometry 同序）。
        // ★ 中性时它**原样返回入参 buffer**，所以 A4 的「与上一版逐字节相同」不受影响。
        // ★ 任意角度（rotation_deg）在 mock 核里不做插值：只有 90° 步进 / 镜像 / 裁切可见。
        const geo = mockGeometryFrame(buffer, width, height, this.geometry);
        this.notePictureRect(undefined);
        this.publishFrame(geo.buffer, geo.width, geo.height, useReprint ? MOCK_REPRINT_MS : 2314.09,
          useReprint ? 1 : 0, 44000000, '');
        this.lastRenderMs = Date.now() - started;
        if (useReprint) this.reprintMs = this.lastRenderMs;
        this.liveReady = true;
        this.dirty = false;
        this.markRendered();
        if (useReprint) this.endRender('full');
        return true;
      }

      // B5：冷渲染（画布上还没有帧）先出一张 800 长边的快帧，再渲正式档。
      // 只在本会话第一次出图时做，之后的重印/调色快路径都不受影响。
      if (!useReprint && this.quickFramePending) {
        this.quickFramePending = false;
        await this.tryQuickFrame(job);
        if (this.dropStale(job)) { this.stopCreep(); return false; }
      }

      // 记下这个 Promise：离场时 closeSession 要排在它后面（native 侧同一把 g_mu）。
      // v0.54.1 / B3：live 档要**内存帧**（inMemory=true）。native 不再写 `<log>.rgba`，
      // 帧在渲染里直接留成 RGBA8，下面 `takeLiveFrame` 零拷贝拿走。
      const running = renderSession(this.token, 'live', useReprint, this.logPath,
        gradeToArray(this.grade), lggToArray(this.lgg), curveToArray(this.curves),
        hslToArray(this.hsl), true);
      this.inflightRender = running;
      // B1：假爬到此为止，改读引擎快照。
      this.startRealProgress(job);
      const renderStartedAt = Date.now();
      let elapsedMs = 0;
      let report: RenderReport;
      try {
        report = await running;
        elapsedMs = report.elapsed_ms ?? (Date.now() - renderStartedAt);
      } finally {
        this.stopRealProgress();
        if (elapsedMs > 0) this.noteRenderMs(elapsedMs);
        if (this.inflightRender === running) this.inflightRender = null;
      }
      if (this.dropStale(job)) { this.stopCreep(); return false; }
      // 被更新请求超车：这一帧已经过期，不发布（避免「旧参数成片闪一下又变」）。
      if (this.supersededByNewer(epoch, 'after renderSession')) return false;
      if (!report.ok) {
        throw new Error(`${report.stage ?? 'render'}: ${report.error ?? 'failed'}`);
      }
      const width = report.width ?? 0;
      const height = report.height ?? 0;
      // B3：先取内存帧；拿不到（老包/未开 inMemory）才退回读盘。
      const rgbaPath = report.rgba_path ?? `${this.logPath}.rgba`;
      const memoryFrame = takeLiveFrame(this.token);
      const buffer = memoryFrame !== null ? memoryFrame : this.readRgba(rgbaPath);
      const wasReprint = report.reprint === 1;
      this.notePictureRect(report.overscan);
      this.publishFrame(buffer, width, height, report.elapsed_ms ?? 0, report.reprint ?? 0,
        report.total_bytes ?? 0, rgbaPath);
      this.lastRenderMs = Date.now() - started;
      this.liveReady = true;
      if (wasReprint) {
        this.reprintMs = report.elapsed_ms ?? 0;
        this.markRendered();
        this.endRender('full');
      }
      this.dirty = false;
      LogService.append(this.logPath, 'frame',
        `pixelmap ${width}x${height} via=${memoryFrame !== null ? 'memory' : 'file'} ` +
        `reprint=${wasReprint ? 1 : 0} ` +
        `elapsed_ms=${(report.elapsed_ms ?? 0).toFixed(1)} wall_ms=${Date.now() - started} ` +
        `grade_ms=${(report.grade_ms ?? 0).toFixed(1)} ` +
        `total_bytes=${report.total_bytes ?? 0}`);
      return true;
    } catch (error) {
      if (this.dropStale(job)) { this.stopCreep(); return false; }
      this.stopCreep();
      this.markFailed();
      this.renderError = this.messageOf(error);
      this.dirty = false;
      this.fail('render', this.renderError, this.logPath);
      return false;
    }
  }

  /**
   * v0.55.0 / N1：记下这一帧的画面区（渲染回包里的 `overscan`）。必须紧挨在 `publishFrame()` 之前调。
   * 值来自引擎当帧的片门四角，不是按画幅比例推的；无效 / 缺失一律记 null。
   */
  private notePictureRect(o: OverscanGeometry | undefined): void {
    let next: PictureRect | null = null;
    if (o !== undefined && o !== null && o.valid === true) {
      next = pictureRectFromGates(o.canvas_w ?? 0, o.canvas_h ?? 0, o.vertical === true, o.gates);
      if (next === null) {
        LogService.append(this.logPath, 'frame', 'picture rect: engine geometry rejected, full-canvas align');
      }
    }
    const prev = this.pictureRect;
    const same = (prev === null && next === null) ||
      (prev !== null && next !== null && prev.cx === next.cx && prev.cy === next.cy &&
        prev.w === next.w && prev.h === next.h && prev.angle === next.angle);
    if (same) return;
    this.pictureRect = next;
    if (next === null) {
      LogService.append(this.logPath, 'frame', 'picture rect: none (border off)');
    } else {
      LogService.append(this.logPath, 'frame',
        `picture rect: cx=${next.cx.toFixed(5)} cy=${next.cy.toFixed(5)} w=${next.w.toFixed(5)} ` +
        `h=${next.h.toFixed(5)} tilt=${next.angle.toFixed(3)}deg canvas=${o?.canvas_w ?? 0}x${o?.canvas_h ?? 0} ` +
        `gates=${o?.gates?.length ?? 0} vertical=${o?.vertical === true ? 1 : 0}`);
    }
  }

  private publishFrame(
    buffer: ArrayBuffer,
    width: number,
    height: number,
    elapsedMs: number,
    reprint: number,
    totalBytes: number,
    rgbaPath: string
  ): void {
    const pixelMap = image.createPixelMapSync(buffer, {
      size: { width: width, height: height },
      srcPixelFormat: image.PixelMapFormat.RGBA_8888,
      pixelFormat: image.PixelMapFormat.RGBA_8888,
      editable: false
    });
    // 旧帧不能就地 release（CanvasStage 与全屏层还指着同一对象），延迟一 tick 再还。
    const prevFrame = this.pixmap;
    this.pixmap = pixelMap;
    if (prevFrame !== null) setTimeout(() => { prevFrame.release(); }, 0);
    this.width = width;
    this.height = height;
    this.elapsedMs = elapsedMs;
    this.totalBytes = totalBytes;
    this.frameReady = true;
    this.frameVersion++;
    FrameStore.set(pixelMap, {
      ok: true,
      tier: 'live',
      width: width,
      height: height,
      elapsed_ms: elapsedMs,
      reprint: reprint,
      total_bytes: totalBytes,
      rgba_path: rgbaPath,
      log_path: this.logPath
    }, this.logPath);
    // 模拟器：没有 `prepared` 原图，用中性参数的合成帧当原图（只生成一次）。
    if (this.mock && !this.originalReady) {
      this.ensureMockOriginal(width, height);
    }
    // 直方图允许过期：渲染完成后异步重算，不阻塞出图。
    this.scheduleHistogram();
    this.trackMemory(width > height ? width : height);
  }

  /**
   * 内存回归盯梢（report-r11-interrupt §4）：每出一帧读一次引擎池 `total_bytes`，
   * 基线是本次打开的第一帧。连续换片后峰值增长 > 64 MiB 就是泄漏嫌疑
   * （`spk_session_release` 的 `trim_pool(0)` 没生效，或旧会话没关干净）。
   */
  private trackMemory(edge: number): void {
    if (this.mock) return;
    // v0.54.0：原来是同步 memoryReport()，要等 native 全局锁；后台预览渲染时会冻住 UI。
    memoryReportAsync().then((report) => {
      this.recordMemory(report.total_bytes ?? 0, edge);
    }).catch(() => {
      // 内存统计只是诊断，拿不到不影响编辑。
    });
  }

  private recordMemory(bytes: number, edge: number): void {
    if (bytes <= 0) return;
    // 小帧的报告晚到（memoryReportAsync 是异步的）：它属于这次打开的旧基线，丢弃。
    if (edge > 0 && edge < this.memBaseEdge) return;
    if (this.memBaselineBytes === 0 || edge > this.memBaseEdge) {
      this.memBaselineBytes = bytes;
      this.memPeakBytes = bytes;
      this.memBaseEdge = edge;
    }
    if (bytes > this.memPeakBytes) this.memPeakBytes = bytes;
    this.memGrowthBytes = this.memPeakBytes - this.memBaselineBytes;
    LogService.append(this.logPath, 'mem',
      `rebuild=${this.rebuildCount} total=${formatBytes(bytes)} ` +
      `base=${formatBytes(this.memBaselineBytes)} peak=${formatBytes(this.memPeakBytes)} ` +
      `growth=${formatBytes(this.memGrowthBytes)}`);
    if (memoryGrowthExceeded(this.memPeakBytes, this.memBaselineBytes, MEM_GROWTH_BUDGET_BYTES)) {
      LogService.append(this.logPath, 'mem',
        `PEAK GROWTH ${formatBytes(this.memGrowthBytes)} > budget ${formatBytes(MEM_GROWTH_BUDGET_BYTES)} ` +
        `after ${this.rebuildCount} rebuilds`);
    }
  }

  /**
   * 几何预览缓存键：**引擎实际在用的那张图**（`prepared`）的代号与尺寸 + 显示帧裁切框 + 步进/翻转。
   * 只认**已应用**的 `this.geometry`（草稿在 180 ms 防抖里，还没进引擎，不能先换对比图）。
   *
   * ★ v0.55.0：原先取 `uncroppedPrepared ?? prepared`。开边框后 `prepareBorderFrame()` 已把
   *   `prepared` 裁成片门比例（或拼成 37:24 双帧），引擎吃的是裁后的图，而对比图还是未裁源图
   *   → 左右取景不同（用户反馈「原图与成品不是同一张图」）。`uncroppedPrepared` 只该给
   *   胶片 / 边框 / 相纸**卡片预览**用（`getPreviewPrepared()`，见 report-half-frame-impl §3-4），
   *   对比基准不属于那一类。
   */
  private geoSourceKeyOf(): string {
    // 片门取景烘进 `prepared` 后，对比图也只按「发给引擎的几何」变换（裁切已在图里，不能再裁一次）。
    const g = clampGeometry(this.sessionGeometry());
    const src = this.prepared;
    const w = this.mock ? MOCK_WIDTH : (src !== null ? src.width : this.sourceWidth);
    const h = this.mock ? MOCK_HEIGHT : (src !== null ? src.height : this.sourceHeight);
    const c = effectiveCrop(g);
    return `p${this.preparedGen}|${w}x${h}|${g.quarterTurns}|${g.flipH ? 1 : 0}${g.flipV ? 1 : 0}|` +
      `${c.x.toFixed(5)},${c.y.toFixed(5)},${c.w.toFixed(5)},${c.h.toFixed(5)}`;
  }

  /**
   * 失效并（在不显影时）重建几何预览。
   * ★ 显影中只记 pending：显影期右侧还是旧帧，此时换左窗会「左右各一个几何」，比不换更糟。
   */
  private invalidateGeoSource(): void {
    this.geoSourceKey = '';
    this.flushGeoSource();
  }

  /** 排一次几何预览重建（单飞；显影期延后到 `endRender`）。 */
  private flushGeoSource(): void {
    if (this.prepared === null && !this.mock) return;
    if (this.developingNow || this.geoSourceBusy) {
      this.geoSourcePending = true;
      return;
    }
    if (this.geoSourcePixmap !== null && this.geoSourceKeyOf() === this.geoSourceKey) return;
    this.geoSourcePending = false;
    this.buildGeoSource();
  }

  /**
   * 建几何预览：源图 → 限长边 1600 → 源帧裁切 → 90° 步进旋转 → 镜像。
   * 顺序与引擎 `node_geometry` 一致（先裁后转再镜像）；源帧裁切框由 `sourceCropFor()` 从显示帧换算。
   * 模拟器没有负片，直接用 `mockGeometryFrame()` 的同一支核，保证截图里的方向与真机同解。
   * ★ A2 透视：梯形形变本身不在预览里重采样（ArkTS 逐像素太贵，会卡 UI 线程），
   *   预览只跟随 `effectiveCrop()` 的内接裁切（与引擎下发裁切同一块），左窗是无形变的取景。
   *   观感一致性属渲染结论，**真机待补**。
   */
  private async buildGeoSource(): Promise<void> {
    if (this.geoSourceBusy) {
      this.geoSourcePending = true;
      return;
    }
    this.geoSourceBusy = true;
    const seq = ++this.geoSourceSeq;
    let next: image.PixelMap | null = null;
    // 键在取图的同一刻算：await 期间 `prepared` / 几何若又变了，存下的键对不上新状态，
    // finally 里的 flush 会发现并重建（原先在建完后才取键，会把旧图记成新键）。
    const builtKey = this.geoSourceKeyOf();
    try {
      const geom = clampGeometry(this.sessionGeometry());
      // v0.55.0：从引擎实际使用的那张图出发（含片门裁切 / 双帧拼版），左右才是同一块画面。
      const src = this.prepared;
      if (this.mock || src === null) {
        const buffer = mockFrame(MOCK_WIDTH, MOCK_HEIGHT, NEUTRAL_PRINT, false);
        const frame = mockGeometryFrame(buffer, MOCK_WIDTH, MOCK_HEIGHT, geom);
        next = image.createPixelMapSync(frame.buffer, {
          size: { width: frame.width, height: frame.height },
          srcPixelFormat: image.PixelMapFormat.RGBA_8888,
          pixelFormat: image.PixelMapFormat.RGBA_8888,
          editable: false
        });
      } else {
        const pm = preparedToPixelMap(src);
        const longEdge = Math.max(src.width, src.height);
        if (longEdge > GEO_PREVIEW_LONG_EDGE) {
          const k = GEO_PREVIEW_LONG_EDGE / longEdge;
          pm.scaleSync(k, k);
        }
        const info = pm.getImageInfoSync();
        const w = info.size.width;
        const h = info.size.height;
        // A2 透视：取景 = 引擎实际下发的裁切（`effectiveCrop()` 已把 quad 的内接框算进来），
        // 这样对比左窗与成片的取景一致；quad 的几何形变这里不做（见下方注释）。
        const crop = sourceCropFor(geom.quarterTurns, effectiveCrop(geom), geom.flipH, geom.flipV);
        const rx = Math.max(0, Math.min(w - 1, Math.round(crop.x * w)));
        const ry = Math.max(0, Math.min(h - 1, Math.round(crop.y * h)));
        const rw = Math.max(1, Math.min(w - rx, Math.round(crop.w * w)));
        const rh = Math.max(1, Math.min(h - ry, Math.round(crop.h * h)));
        if (rw !== w || rh !== h || rx !== 0 || ry !== 0) {
          await pm.crop({ x: rx, y: ry, size: { width: rw, height: rh } });
        }
        if (geom.quarterTurns !== 0) await pm.rotate(90 * geom.quarterTurns);
        if (geom.flipH || geom.flipV) await pm.flip(geom.flipH, geom.flipV);
        next = pm;
      }
      if (seq !== this.geoSourceSeq) {
        if (next !== null) next.release();
        return;
      }
      const old = this.geoSourcePixmap;
      this.geoSourcePixmap = next;
      this.geoSourceKey = builtKey;
      this.geoSourceVersion++;
      LogService.append(this.logPath, 'geo', `compare base rebuilt key=${builtKey}`);
      if (old !== null) setTimeout(() => { try { old.release(); } catch (e) { /* 忽略 */ } }, 0);
    } catch (e) {
      // 预览失败不阻塞编辑器：`getGeoSourcePixelMap()` 会退回未变换原图。
      if (next !== null) {
        try { next.release(); } catch (err) { /* 忽略 */ }
      }
      LogService.append(this.logPath, 'geo', `preview failed: ${this.messageOf(e)}`);
    } finally {
      this.geoSourceBusy = false;
      // 建图期间键变了（换了 prepared / 又提交了一次几何）也要补建，不只看 pending。
      if (this.geoSourcePending || this.geoSourceKey !== this.geoSourceKeyOf()) {
        this.geoSourcePending = false;
        this.flushGeoSource();
      }
    }
  }

  /**
   * 生成原图帧（未过引擎）。只应在解码/换图时调一次：
   * `prepared.rgba` 已是 1600 长边的 RGBA8888，直接建 PixelMap 即可。
   */
  private setOriginal(prepared: PreparedImage): void {
    if (this.originalPixmap !== null) {
      try { this.originalPixmap.release(); } catch (e) { /* 释放失败忽略 */ }
      this.originalPixmap = null;
    }
    try {
      this.originalPixmap = image.createPixelMapSync(prepared.rgba, {
        size: { width: prepared.width, height: prepared.height },
        srcPixelFormat: image.PixelMapFormat.RGBA_8888,
        pixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: false
      });
      this.originalVersion++;
    } catch (e) {
      this.originalPixmap = null;
    }
    this.originalReady = true;
    // v0.43.0：新源图 = 新的几何预览基线，旧缓存立刻失效。
    this.invalidateGeoSource();
  }
  private ensureMockOriginal(width: number, height: number): void {
    const buffer = mockFrame(width, height, NEUTRAL_PRINT, false);
    if (this.originalPixmap !== null) {
      try { this.originalPixmap.release(); } catch (e) { /* 忽略 */ }
    }
    try {
      this.originalPixmap = image.createPixelMapSync(buffer, {
        size: { width: width, height: height },
        srcPixelFormat: image.PixelMapFormat.RGBA_8888,
        pixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: false
      });
      this.originalVersion++;
    } catch (e) {
      this.originalPixmap = null;
    }
    this.originalReady = true;
    // v0.43.0：模拟器原图也是几何预览的基线。
    this.invalidateGeoSource();
  }

  /** 直方图：出图后 setTimeout(0) 起一个分块统计，避免阻塞渲染线程。 */
  private scheduleHistogram(): void {
    if (this.histoTimer >= 0) clearTimeout(this.histoTimer);
    this.histoTimer = setTimeout(() => {
      this.histoTimer = -1;
      this.runHistogram();
    }, 0);
  }

  /**
   * 读成片像素 → 分块统计 R/G/B 三通道（各 64 bin），统计完 bump histoVersion。
   * v0.47.6：不再整帧 `readPixelsToBuffer`。按 4 条横向窄带（各 h/16 行）用
   * `readPixels(area)` 只回读约 1/4 字节，再按 1/4 行距均匀采样，样本数与旧实现相同。
   * 任一带失败就退回整帧读取（老设备/格式不支持时仍有直方图）。
   */
  private runHistogram(): void {
    const pixmap = this.pixmap;
    if (pixmap === null) return;
    const info = pixmap.getImageInfoSync();
    const w = info.size.width;
    const h = info.size.height;
    if (w <= 0 || h <= 0) return;
    const job = ++this.histoJob;
    const bands = 4;
    const rowsPerBand = Math.max(1, Math.floor(h / (bands * 4)));
    const need = w * rowsPerBand * 4;
    if (this.histoBuf === null || this.histoBuf.byteLength < need) {
      this.histoBuf = new ArrayBuffer(need);
    }
    this.histoW = w;
    this.histoH = h;
    this.histoR.fill(0);
    this.histoG.fill(0);
    this.histoB.fill(0);
    const buf = this.histoBuf;
    const readBand = (index: number): void => {
      if (job !== this.histoJob) return;
      if (index >= bands) {
        this.finishHistogram(job);
        return;
      }
      const y = Math.min(h - rowsPerBand, Math.floor(index * h / bands));
      const area: image.PositionArea = {
        pixels: buf,
        offset: 0,
        stride: w * 4,
        region: { x: 0, y: y, size: { width: w, height: rowsPerBand } }
      };
      pixmap.readPixels(area)
        .then(() => {
          if (job !== this.histoJob) return;
          this.tallyBand(new Uint8Array(buf, 0, need), w, rowsPerBand);
          setTimeout(() => readBand(index + 1), 0);
        })
        .catch(() => {
          if (job !== this.histoJob) return;
          this.runHistogramFull(pixmap, w, h, job);
        });
    };
    readBand(0);
  }

  /** 回退路径：整帧 `readPixelsToBuffer` + 每 4 像素采样（与 v0.47.5 相同）。 */
  private runHistogramFull(pixmap: image.PixelMap, w: number, h: number, job: number): void {
    const need = w * h * 4;
    const buf = new ArrayBuffer(need);
    pixmap.readPixelsToBuffer(buf)
      .then(() => {
        if (job !== this.histoJob) return;
        this.tallyHistogram(buf, w, h, job);
      })
      .catch(() => { /* 读取失败（像素图被替换）就跳过这一轮 */ });
  }

  /** 一条窄带的全部像素（行内不跳样，靠“只读 1/4 行”控制总量）。 */
  private tallyBand(px: Uint8Array, w: number, rows: number): void {
    const bins = HISTO_BINS;
    for (let y = 0; y < rows; y++) {
      let i = y * w * 4;
      for (let x = 0; x < w; x++) {
        const r = px[i];
        const g = px[i + 1];
        const b = px[i + 2];
        this.histoR[(r * bins) >> 8]++;
        this.histoG[(g * bins) >> 8]++;
        this.histoB[(b * bins) >> 8]++;
        i += 4;
      }
    }
  }

  /** 三通道共用的峰值，保证叠加时各通道尺度一致；然后 bump 版本号。 */
  private finishHistogram(job: number): void {
    if (job !== this.histoJob) return;
    const bins = HISTO_BINS;
    let max = 0;
    for (let k = 0; k < bins; k++) {
      if (this.histoR[k] > max) max = this.histoR[k];
      if (this.histoG[k] > max) max = this.histoG[k];
      if (this.histoB[k] > max) max = this.histoB[k];
    }
    this.histoMax = max;
    this.histoVersion++;
  }

  /** 分块扫描：每轮只扫 HISTO_ROWS_PER_TICK 行，行间让出事件循环。 */
  private tallyHistogram(buf: ArrayBuffer, w: number, h: number, job: number): void {
    const px = new Uint8Array(buf);
    this.histoR.fill(0);
    this.histoG.fill(0);
    this.histoB.fill(0);
    const bins = HISTO_BINS;
    let yFrom = 0;
    const tick = (): void => {
      if (job !== this.histoJob) return;
      const yTo = Math.min(h, yFrom + HISTO_ROWS_PER_TICK);
      for (let y = yFrom; y < yTo; y++) {
        let i = y * w * 4;
        const end = i + w * 4;
        for (let x = 0; x < w; x += HISTO_SAMPLE_STEP) {
          const r = px[i];
          const g = px[i + 1];
          const b = px[i + 2];
          this.histoR[(r * bins) >> 8]++;
          this.histoG[(g * bins) >> 8]++;
          this.histoB[(b * bins) >> 8]++;
          i += HISTO_SAMPLE_STEP * 4;
        }
      }
      yFrom = yTo;
      if (yFrom < h) {
        setTimeout(tick, 0);
        return;
      }
      this.finishHistogram(job);
    };
    setTimeout(tick, 0);
  }

  /**
   * 过期任务只记一行日志，绝不写任何状态。
   * 日志格式固定为 `project: stale job=<n> dropped`，真机 `latent.log` 里可直接 grep。
   */
  private dropStale(job: number): boolean {
    if (job === this.jobSeq) return false;
    LogService.append(this.logPath, 'project', `stale job=${job} dropped`);
    return true;
  }

  private startCreep(cap: number, job: number): void {
    this.stopCreep();
    this.creepCap = cap;
    this.creepTimer = setInterval(() => {
      if (job !== this.jobSeq) return;
      if (this.progressPct < this.creepCap) this.progressPct += 1;
    }, 140);
  }

  private stopCreep(): void {
    if (this.creepTimer >= 0) {
      clearInterval(this.creepTimer);
      this.creepTimer = -1;
    }
  }

  /**
   * v0.54.0 / B1：渲染期的进度模型。
   *
   * 为什么不是「直接读引擎的 pct」：引擎的进度单位是**节点**（`fired/total_nodes`），
   * 一帧 live 只有 3 个节点（`queued` → `filming.expose.*` → `scanning.cctf`），
   * 真机实测 0.5 s 内就从 0 跳到 100%（见 测试报告 的 hilog），
   * 然后把 12 s 留在同一个节点里 —— 拿它当百分比就是用户说的「前面慢后面一下跳满」。
   *
   * 所以进度 = **实测时长模型**：用上一帧的实测总时长（EMA）做分母，`elapsed/expect` 即进度；
   * 引擎的 stage 只用来给读数归类（诊断在 `renderProgress` 那一层）。这不是「随便爬」：
   * 分母来自真机测出来的同一台设备、同一档位、同一张图的上一次渲染，收敛后误差 <10%，
   * 而且单调、封顶 98（100 只在帧真的发布时写）。
   *
   * `expectMs_` 的初值 2600 来自真机冷首帧 2.3 s + 13% 余量；第一次渲染后就被实测值接管。
   */
  private startRealProgress(job: number): void {
    this.stopRealProgress();
    // 时间爬必须让位：两套同时写 `progressPct` 会让读数又变成「按时间跳」。
    this.stopCreep();
    const startedAt = Date.now();
    const floorPct = this.progressPct;
    const expectMs = EditorVM.lastRenderMs > 0 ? EditorVM.lastRenderMs : EditorVM.DEFAULT_RENDER_MS;
    this.realProgressTimer = setInterval(() => {
      if (job !== this.jobSeq) return;
      // 引擎快照仍要读：`null` 说明这一帧已经收尾（或还没起来），此时不再推进。
      const p = renderProgress(this.token);
      if (p === null) return;
      const frac = Math.min(0.98, (Date.now() - startedAt) / expectMs);
      const next = Math.max(floorPct, 45 + 53 * frac);
      if (next > this.progressPct) this.progressPct = Math.min(98, next);
    }, 120);
  }

  /** 渲染结束后把本次实测时长并入 EMA（`0.5` 权重：换图/换档后两三帧内就跟上）。 */
  private noteRenderMs(elapsedMs: number): void {
    if (!(elapsedMs > 200) || elapsedMs > 60000) return;
    EditorVM.lastRenderMs = EditorVM.lastRenderMs > 0
      ? Math.round(0.5 * EditorVM.lastRenderMs + 0.5 * elapsedMs)
      : Math.round(elapsedMs);
  }

  private stopRealProgress(): void {
    if (this.realProgressTimer >= 0) {
      clearInterval(this.realProgressTimer);
      this.realProgressTimer = -1;
    }
  }

  /**
   * v0.54.0 / B2：把在途的那一帧真正打停（不是只作废任务号）。
   * 只对**本项目当前会话**生效（native 侧按 token 过滤），所以导出/批量的渲染不会被误伤。
   */
  private cancelInflight(): void {
    if (this.inflightRender === null || this.token.length === 0) return;
    if (cancelRender(this.token)) {
      LogService.append(this.logPath, 'render', 'cancel requested for inflight render');
    }
  }

  private messageOf(error: Error): string {
    return error.message;
  }

  /**
   * 清掉由 `fail()` 留下的失败提示。`notice` 已被别的来源改写时只忘掉记号、不动文案。
   */
  private clearFailNotice(): void {
    if (this.failNotice.length === 0) return;
    this.notice = noticeAfterSuccess(this.notice, this.failNotice);
    this.failNotice = '';
    // 去重窗口一并重来：成功之后再失败是一次新的失败，要重新播报。
    this.lastFailKey = '';
    this.lastFailAt = 0;
  }

  private fail(stage: string, message: string, logPath: string): void {
    this.error = message;
    const key = `${stage}|${message}`;
    const now = Date.now();
    // R11：同一句失败文案在 8 s 窗口内只播一次。连续重试/连点换片打同一句时，
    // 状态行不再每次重写（真机上看起来就是「重建失败」反复弹）。
    if (shouldAnnounceFailure(this.lastFailKey, key, this.lastFailAt, now)) {
      this.lastFailKey = key;
      this.lastFailAt = now;
      // BUG-B：状态行不贴引擎英文原话（原话在下面的日志和诊断面板里），走 `friendlyError`。
      this.failNotice = friendlyError(message);
      this.notice = this.failNotice;
    }
    LogService.append(logPath, stage, `FAILED ${message}`);
    // F5：overscan 拒片没有独立回调，只能从 `set_params` / `render` 的 error 文本里识别。
    // 引擎自己的 warning 原文就带 `overscan: ` 前缀，这里只补一个阶段名，
    // 免得日志成 `overscan render render: overscan: …` 那样叠字。
    const marker = 'overscan: ';
    const at = message.indexOf('overscan');
    if (at >= 0) {
      logOverscan(`${stage} ${message.slice(message.indexOf(marker) >= 0 ? message.indexOf(marker) + marker.length : at)}`);
    }
  }
}

/**
 * `capabilities.unsupported_features` 里有没有 `overscan` / `date_imprint`。
 * 能力表是引擎侧的嵌套对象（`{backend:{unsupported_features:[...]}}`），这里不去猜结构，
 * 直接 stringify 后取那个数组；没有这个字段（老引擎不报）按“支持”处理。
 */
function frameSupportedBy(caps: Object | undefined): boolean {
  if (caps === undefined || caps === null) return true;
  let text = '';
  try {
    text = JSON.stringify(caps);
  } catch (error) {
    return true;
  }
  const at = text.indexOf('unsupported_features');
  if (at < 0) return true;
  const open = text.indexOf('[', at);
  const close = text.indexOf(']', open);
  if (open < 0 || close < 0) return true;
  const list = text.substring(open, close);
  return list.indexOf('overscan') < 0 && list.indexOf('date_imprint') < 0;
}

function sameSnapshot(a: Snapshot, b: Snapshot): boolean {
  return a.filmId === b.filmId && a.paperId === b.paperId && samePrint(a.print, b.print) &&
    sameShoot(a.shoot, b.shoot) && sameFrame(a.frame, b.frame) && sameGrade(a.grade, b.grade) &&
    sameLocalAdjust(a.localAdjust, b.localAdjust) &&
    sameGeometry(a.geometry, b.geometry) &&
    // 审计 L：LGG / 曲线 / HSL 与六杆是同一个提交单元，漏比会把「只动了曲线」判成没变。
    sameLgg(parseLgg(a.lgg), parseLgg(b.lgg)) && sameCurves(parseCurves(a.curves), parseCurves(b.curves)) &&
    sameHsl(parseHsl(a.hsl), parseHsl(b.hsl)) &&
    // v0.55.0：宽容度曲线与手调中性标志也在快照里（老快照缺项按默认 / false 比）。
    latitudeCurveOr(a.latitudeCurve) === latitudeCurveOr(b.latitudeCurve) &&
    (a.neutralManual === true) === (b.neutralManual === true);
}

/** 两份 `{...}` delta 拼成一份：印相层与前期层的 key 不重叠。 */
function mergeDelta(a: string, b: string): string {
  const parts: string[] = [];
  if (a.length > 2) parts.push(a.slice(1, a.length - 1));
  if (b.length > 2) parts.push(b.slice(1, b.length - 1));
  return `{${parts.join(',')}}`;
}

// `LATITUDE_DEFAULT_CURVE_DELTA` / `isLatitudeCurve` 已移到 `model/editorDefaults.ets`
// （重置的默认状态、快照兼容与这里共用同一份，Node 单测可直接跑）。

/** 启动时的 SHOOT 初值：默认胶片的 profile 默认颗粒/光晕。 */
function dateStamp(now: Date): string {
  const month = now.getMonth() + 1;
  const day = now.getDate();
  const mm = month < 10 ? `0${month}` : `${month}`;
  const dd = day < 10 ? `0${day}` : `${day}`;
  return `${now.getFullYear()}-${mm}-${dd}`;
}

function defaultShoot(): ShootParams {
  return shootDefaultsFor(findFilm(NONE_FILM_ID) ?? MVP_FILMS[0]);
}

/** 从 URI / 绝对路径里取文件名：面板只显示 `潜影_....jpg` 这一截。 */
function baseName(path: string): string {
  const cut = path.lastIndexOf('/');
  return cut >= 0 ? path.slice(cut + 1) : path;
}

// 启动页拉起引擎，编辑器页继续用同一份状态：单例，两页各取 editorVM()。
let sharedVM: EditorVM | null = null;

export function editorVM(): EditorVM {
  if (sharedVM === null) {
    sharedVM = new EditorVM();
  }
  return sharedVM;
}
