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
import { ensureResources } from '../services/resourceService';
import {
  closeSession,
  gradeRgba8,
  initEngine,
  measureSceneLatitude,
  memoryReport,
  openSession,
  openSessionLinear,
  regradeSession,
  renderSession,
  setSessionParams,
  solveSession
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
import { LogService } from '../services/logService';
import { FrameStore } from '../model/frameStore';
import { evenUp } from '../model/cropMath';
import { InitReport, RenderParams, RenderReport, SolveReport } from '../model/types';
import { solvedFrom, latitudeFailure, latitudeRefusal, solveFailure } from '../model/solveMath';
import {
  CropRect,
  FrameDims,
  GeometryParams,
  NEUTRAL_GEOMETRY,
  centeredCrop,
  clampGeometry,
  displayCropFor,
  displayDims,
  fitCropToAspect,
  gateAspect,
  geometryDelta,
  geometryJson,
  isNeutralGeometry,
  mockGeometryFrame,
  panCrop,
  panXOf,
  panYOf,
  parseGeometry,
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
import {
  NEUTRAL_PRINT,
  PrintKey,
  PrintParams,
  PrintToggleKey,
  engineOf,
  printDelta,
  samePrint,
  specOf,
  withPrint,
  withPrintFlag,
  withPrintIlluminant,
  getPrintUi
} from '../model/printParams';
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
import {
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
import { halfGateCrop, halfPairGeometry } from '../model/halfFrame';
import { needsSessionRebuild, sharePrepBlockReason, shouldInvalidateShare } from '../model/exportPolicy';
// 编辑器 / 批量共用的拼版入口（12 MP 预算 + 分块让出 UI 线程）。
import { composePairPrepared } from '../services/pairCompose';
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
  RenderEndReason,
  RETRY_CAP,
  retryAllowed,
  shouldAnnounceFailure,
  shouldCoalesce,
  watchdogExpired
} from '../model/renderLifecycle';
import { formatBytes, formatDimension, formatMs } from '../util/format';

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
    lockGate: patch.lockGate !== undefined ? patch.lockGate : base.lockGate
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
const HISTORY_DEPTH = 30;
/** 配方落盘防抖：比渲染防抖长得多，一次重建只写一次 recipe.json（FR-23）。
 *  ★ 参数防抖（`DEBOUNCE_MS`）在 R11 挪到了 `model/renderLifecycle.ets` 并且抬到 180 ms，
 *    这样它能被 Node 单测盯住（拖动期间不渲染 / 松手才渲）。 */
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
    this.rebuildShoot();
  }

  /** 自动配对/不可选之类的一次性提示，抽屉与读数条都会显示。 */
  @Trace notice: string = '';

  @Trace width: number = 0;
  @Trace height: number = 0;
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
  private lastFailAt: number = 0;
  /** 内存回归量：每次出片比较引擎 `total_bytes`，基线是本次打开的第一帧。 */
  private memBaselineBytes: number = 0;
  @Trace memPeakBytes: number = 0;
  @Trace memGrowthBytes: number = 0;
  @Trace rebuildCount: number = 0;
  private creepTimer: number = -1;
  private creepCap: number = 0;
  private commitTimer: number = -1;
  private shootTimer: number = -1;
  private localTimer: number = -1;
  private recipeTimer: number = -1;
  private recipeStore: ProjectStore | null = null;
  /** 当前项目的源图拍摄参数（recipe.json 的 `sourceExif`）；老项目为 null。 */
  private sourceExif: SourceExif | null = null;
  /** 当前项目记录的原始图库 uri；仅作回落读取用。 */
  private sourceUri: string = '';

  private token: string = '';
  private exportTimer: number = -1;
  private exportSeq: number = 0;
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
  private committedShoot: ShootParams = defaultShoot();
  /** 引擎里当前已提交的局部调整（关闭时 delta 判断用）。 */
  private committedLocalAdjust: LocalAdjustParams = NEUTRAL_LOCAL_ADJUST;
  private committedFrame: FrameParams = NEUTRAL_FRAME;
  private frameTimer: number = -1;
  /** 裁之前那份 prepared：关边框/撤销时原样还回去，不必重新解码。 */
  private uncroppedPrepared: PreparedImage | null = null;
  /** 当前 prepared 是为哪个画幅裁的；空串 = 没裁过。 */
  private cropFormat: string = '';
  /** 当前 prepared 是否已经拼成 135 半格双帧（37:24）。 */
  private cropPair: boolean = false;
  private committedPaperId: string = DEFAULT_PAPER_ID;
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
  /** v0.46.3：打开项目时的初始快照（顶栏「重置到初始状态」的落点）。 */
  private initialSnapshot: Snapshot | null = null;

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
      cameraFilter: '',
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

  /**
   * 绑定项目库：之后每次配方变更都会 500 ms 防抖写回 `recipe.json`。
   * `id` 为空 = 不落盘（旧路径：S0 启动页直接进编辑器）。
   */
  bindProject(id: string, store: ProjectStore): void {
    if (this.recipeTimer >= 0) {
      clearTimeout(this.recipeTimer);
      this.recipeTimer = -1;
    }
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
    this.committedGeometry = this.geometry;
    // 源图 EXIF（v0.49.0）：旧项目没有这两个键 → 保持 null/空串，导出时再回落实时读取。
    // 套用外部预设时 recipe 可能不带 sourceExif，不能把当前项目的源图信息冲掉。
    if (recipe.sourceExif !== undefined) this.sourceExif = recipe.sourceExif;
    if (recipe.sourceUri !== undefined) this.sourceUri = recipe.sourceUri;
    if (!keepHistory) {
      this.undoStack = [];
      this.redoStack = [];
      this.pendingSnapshot = null;
      this.syncHistory();
      // v0.46.3：重置落点 = 配方刚恢复、尚未做任何用户修改的那一刻。
      this.initialSnapshot = this.cloneSnapshot(this.stateSnapshot());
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
    if (this.recipeTimer >= 0) {
      clearTimeout(this.recipeTimer);
      this.recipeTimer = -1;
    }
    const store = this.recipeStore;
    const id = this.projectId;
    if (store === null || id.length === 0) return;
    const recipe = this.currentRecipe();
    store.saveRecipe(id, recipe).catch((error: Error) => {
      LogService.append(this.logPath, 'project',
        `save FAILED id=${id} error=${this.messageOf(error)}`);
    });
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
      sourceWidth: this.imageWidth,
      sourceHeight: this.imageHeight,
      // 源图 EXIF / uri：编辑参数触发的防抖保存不能把它们冲掉（v0.49.0）。
      sourceExif: this.sourceExif !== null ? this.sourceExif : undefined,
      sourceUri: this.sourceUri.length > 0 ? this.sourceUri : undefined,
      createdAt: 0,
      updatedAt: Date.now()
    };
  }

  /** 离开编辑器：先把配方落下，再销毁会话（裁决 A-2：内存归还）。 */
  async closeSession(): Promise<void> {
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
    // 配方写盘绑定也必须先断开：B 的字段不能写进 A 的 recipe.json。
    if (this.recipeTimer >= 0) {
      clearTimeout(this.recipeTimer);
      this.recipeTimer = -1;
    }
    this.projectId = id;
    this.sourceThumbPath = '';
    this.recipeStore = null;
    this.sourceExif = null;
    this.sourceUri = '';
    this.width = 0;
    this.height = 0;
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
    this.memPeakBytes = 0;
    this.memGrowthBytes = 0;
    this.rebuildCount = 0;
    this.lastFailKey = '';
    this.lastFailAt = 0;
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
      const resources = ensureResources(context);
      resourcesReady = true;
      this.resourceState = 'done';
      this.resourceDetail = `${resources.fileCount} files · ${resources.elapsedMs} ms` +
        (resources.copied ? ' · 首次拷贝' : ' · 已就绪');
      LogService.append(logPath, 'resources', `${resources.dir} files=${resources.fileCount} ` +
        `copied=${resources.copied} ms=${resources.elapsedMs}`);
      hilog.info(0xD005, 'LatentM1', 'resources ready files=%{public}d copied=%{public}s ms=%{public}d',
        resources.fileCount, resources.copied ? 'true' : 'false', resources.elapsedMs);
    } catch (error) {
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
      LogService.append(logPath, 'frame', 'frame: engine lacks overscan/date_imprint, ui hidden');
    }

    try {
      if (session !== null) this.applyRecipe(session.recipe);
      const prepared = session !== null ? session.prepared : prepareSample(context);
      this.prepared = prepared;
      if (session !== null) this.imageLabel = '我的照片';
      this.setOriginal(prepared);
      this.imageWidth = prepared.width;
      this.imageHeight = prepared.height;
      this.imageDownscaled = prepared.downscaled;
      this.imageBudgetPixels = prepared.budgetPixels;
      this.imageBits = prepared.bits;
      // 「关于」页读的是这个值：它来自实际缓冲（prepare 的 bufferBits），不是版本常量。
      AppStorage.setOrCreate<number>('bufferBits', prepared.bits);
      LogService.append(logPath, 'image',
        `${session !== null ? 'project' : 'sample'} ${prepared.width}x${prepared.height} ` +
        `bits=${prepared.bits} ${prepared.nativeToken.length > 0 ? 'native-f32' : 'RGBA8888'}`);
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
      if (this.initialSnapshot === null) {
        this.initialSnapshot = this.cloneSnapshot(this.stateSnapshot());
      }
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
    if (this.initialSnapshot === null) {
      this.initialSnapshot = this.cloneSnapshot(this.stateSnapshot());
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
    this.notice = `换照片失败 · ${message}`;
    this.fail('image', message, this.logPath);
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
    // 换图 = 新的裁切基线，旧的不裁图立刻失效。
    this.uncroppedPrepared = null;
    this.cropFormat = '';
    this.cropPair = false;
    this.imageLabel = '我的照片';
    this.imageWidth = prepared.width;
    this.imageHeight = prepared.height;
    this.imageDownscaled = prepared.downscaled;
    this.imageBudgetPixels = prepared.budgetPixels;
    this.imageBits = prepared.bits;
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
      geometry: before.geometry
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
      geometry: before.geometry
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
    this.dirty = true;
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
    this.dirty = true;
  }

  /** 放大机光源（字符串枚举）：与滑杆同一条重印路径。 */
  setPrintIlluminant(value: string): void {
    if (this.pendingSnapshot === null) this.pendingSnapshot = this.stateSnapshot();
    const next = withPrintIlluminant(this.printParams(), value);
    this.illuminant = next.enlarger_illuminant;
    this.dirty = true;
  }

  /** 局部对比总开关：与四条印相参数同层，走同一条重印路径。 */
  setContrastMaskActive(active: boolean): void {
    if (this.pendingSnapshot === null) this.pendingSnapshot = this.stateSnapshot();
    this.cmActive = active;
    this.dirty = true;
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
    if (samePrint(next, this.committedPrint) && paperId === this.committedPaperId) {
      this.dirty = false;
      return false;
    }
    // MA-1：印相层已变，之前分享出去的那份 JPEG 不再代表画布。
    this.invalidateShare('print');
    const job = ++this.jobSeq;
    this.dirty = true;
    try {
      if (!this.sessionOpen) {
        // 导出后按 A-2 销毁了会话：先整条重建（重建会带上当前印相参数），别再报「会话未建立」。
        // 这条分支真的是冷渲染，所以要上排队期锁（P0-1）；纯 PRINT 重印不上锁。
        this.markPendingRebuild();
        await this.rebuildShoot(job);
        if (this.dropStale(job)) return false;
        return this.renderState !== 'failed';
      }
      const delta = this.buildDelta(next, paperId);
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
      }
      if (this.dropStale(job)) return false;
      this.committedPrint = next;
      this.committedPaperId = paperId;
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

  private buildDelta(next: PrintParams, paperId: string): string {
    const parts: string[] = [];
    if (paperId !== this.committedPaperId) parts.push(`"print_stock":"${paperId}"`);
    const changed = printDelta(next, this.committedPrint);
    if (changed.length > 2) parts.push(changed.slice(1, changed.length - 1));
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
    const sw = this.mock ? MOCK_WIDTH : this.sourceWidth;
    const sh = this.mock ? MOCK_HEIGHT : this.sourceHeight;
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
    this.dirty = true;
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
    this.setGeometryDraft(withGeometry(this.geometry, { flipH: on }));
    this.commitCompose();
  }

  setMirrorV(on: boolean): void {
    this.setGeometryDraft(withGeometry(this.geometry, { flipV: on }));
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
    // §5.3：几何非恒等时不换图（`prepareBorderFrame()` 已按这条短路），只发 delta。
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
    this.dirty = true;
  }

  /** 「重置本组」：这一组的 R/G/B 一起回中性，点一下就提交（一次点击 = 一步撤销）。 */
  resetLgg(group: LggGroup): void {
    const next = resetLggGroup(this.lgg, group);
    if (sameLgg(next, this.lgg)) return;
    if (this.gradePending === null) this.gradePending = this.stateSnapshot();
    this.lgg = next;
    this.dirty = true;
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
    this.dirty = true;
  }

  /** 「重置本通道」/「重置曲线」：点一下就提交（一次点击 = 一步撤销）。 */
  resetCurveChannel(ch: CurveChannel): void {
    const next = resetCurve(this.curves, ch);
    if (sameCurves(next, this.curves)) return;
    if (this.gradePending === null) this.gradePending = this.stateSnapshot();
    this.curves = next;
    this.dirty = true;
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
    this.dirty = true;
  }

  /** 「重置本带」：这一带的色相/饱和/明度一起回中性，点一下就提交。 */
  resetHsl(band: number): void {
    const next = resetHslBand(this.hsl, band);
    if (sameHsl(next, this.hsl)) return;
    if (this.gradePending === null) this.gradePending = this.stateSnapshot();
    this.hsl = next;
    this.dirty = true;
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
    this.dirty = true;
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
      const report = await regradeSession(this.token, 'live', grade, this.logPath, lgg, curves, hsl);
      if (this.dropStale(job)) return false;
      if (!report.ok) {
        if (report.stage === 'cache') {
          // 没有 16bit 缓存（上次渲的是导出档）：降级成一次普通重印，画面照样对。
          LogService.append(this.logPath, 'regrade',
            `${reason}: no 16-bit cache, falling back to one reprint`);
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
      const buffer = this.readRgba(rgbaPath);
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
      this.dirty = true;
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
      this.dirty = true;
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
      this.dirty = true;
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
    this.dirty = true;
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
    return this.localAdjust.ev;
  }

  /** 双击归零的目标值。 */
  localNeutral(key: LocalAdjustSliderKey): number {
    if (key === 'centerX') return NEUTRAL_LOCAL_ADJUST.centerX;
    if (key === 'centerY') return NEUTRAL_LOCAL_ADJUST.centerY;
    if (key === 'angle') return NEUTRAL_LOCAL_ADJUST.angle;
    if (key === 'length') return NEUTRAL_LOCAL_ADJUST.length;
    if (key === 'feather') return NEUTRAL_LOCAL_ADJUST.feather;
    return NEUTRAL_LOCAL_ADJUST.ev;
  }

  setLocalActive(on: boolean): void {
    if (this.pendingSnapshot === null) this.pendingSnapshot = this.stateSnapshot();
    this.localAdjust = withLocalAdjust(this.localAdjust, 'active', on);
    this.dirty = true;
  }

  setLocalShape(shape: number): void {
    if (this.pendingSnapshot === null) this.pendingSnapshot = this.stateSnapshot();
    this.localAdjust = withLocalAdjust(this.localAdjust, 'shape', shape);
    this.dirty = true;
  }

  /** 拖动中只改字段；松手 `commitLocal()` 防抖一次 set_params + 重建。 */
  setLocalDraft(key: LocalAdjustSliderKey, value: number): void {
    if (this.pendingSnapshot === null) this.pendingSnapshot = this.stateSnapshot();
    this.localAdjust = withLocalAdjust(this.localAdjust, key, value);
    this.dirty = true;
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
        lockGate: this.geometry.lockGate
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
    this.dirty = true;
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
      lockGate: this.geometry.lockGate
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
    this.dirty = true;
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
    const delta = mergeDelta(mergeDelta(mergeDelta(mergeDelta(shootDelta(next, this.committedShoot),
      this.frameDeltaOrEmpty()), geometryDelta(this.geometry, this.committedGeometry)),
      localDelta(this.localAdjust, this.committedLocalAdjust)), curve);
    if (delta === '{}') {
      this.dirty = false;
      this.clearPendingRebuild();
      return false;
    }
    // MA-1：前期/边框/几何/局部任一键变了，分享 uri 都失效。
    this.invalidateShare('shoot');
    const job = ++this.jobSeq;
    this.dirty = true;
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
      this.committedGeometry = this.geometry;
      this.committedLocalAdjust = this.localAdjust;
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
    return frameDelta(this.frame, this.committedFrame);
  }

  /** 新会话的边框全量十五键（与 `shootJson` 同理：引擎默认值不是界面值）。 */
  private frameJsonForSession(): string {
    if (!this.frameSupported) return '{}';
    return frameJson(this.frame);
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
          'frame: 16bit 源暂不支持半格双帧拼版，已清 overscan_pair，改走单窗片门裁切');
        this.notice = '16bit 源暂不支持双帧，已按单格导出';
      } else {
        const composed = await composePairPrepared(basePair, this.logPath);
        if (composed === null) return false;
        if (this.uncroppedPrepared === null) this.uncroppedPrepared = basePair;
        this.adoptPrepared(composed);
        this.cropFormat = format;
        this.cropPair = true;
        LogService.append(this.logPath, 'frame',
          `frame: pair 135_half -> ${composed.width}x${composed.height} ` +
          `tile=${halfPairGeometry(basePair.width, basePair.height).tileWidth}x` +
          `${halfPairGeometry(basePair.width, basePair.height).tileHeight}`);
        return true;
      }
    }
    // ★ v0.49.1 F2：双帧 → 单窗必须先把 prepared 换回未拼版的源图。
    //   否则即使裁切框已经复位，送进引擎的仍是 37:24 的拼版图，单窗片门量它必失败。
    if (this.cropPair) {
      const base = this.uncroppedPrepared;
      this.cropPair = false;
      this.cropFormat = '';
      this.uncroppedPrepared = null;
      if (base !== null) {
        this.adoptPrepared(base);
        LogService.append(this.logPath, 'frame',
          `frame: pair off -> restore ${base.width}x${base.height}`);
        return true;
      }
    }
    // ★ 设计文档 §5.3：几何非恒等时裁切由引擎的 node_geometry 做，这里必须放手。
    //   两边都裁 → 同一块画面被裁两次（裁切框叠乘），而且喂给 overscan 的形状已经不是片门比例了。
    //   判据只看「是否恒等」：只要用户动过旋转/镜像/裁切，就走引擎那条路。
    if (!isNeutralGeometry(this.geometry)) return false;
    if (!this.frame.overscan_active) {
      if (this.cropFormat.length === 0 && !this.cropPair) return false;
      const base = this.uncroppedPrepared;
      this.cropFormat = '';
      this.cropPair = false;
      this.uncroppedPrepared = null;
      if (base === null) return false;
      this.adoptPrepared(base);
      LogService.append(this.logPath, 'frame',
        `frame: crop off -> ${base.width}x${base.height}`);
      return true;
    }
    const aspect = this.gateAspect(prepared.width, prepared.height, frameRatioFor(format));
    if (!this.cropPair && Math.abs(prepared.width / prepared.height / aspect - 1) <= 0.05) {
      // 本来就合片门：只记下画幅，不重开会话（避免白白多一次 2.3 s）。
      this.cropFormat = format;
      return false;
    }
    const base2 = this.uncroppedPrepared ?? prepared;
    // 16bit 源的 ArkTS 裁切会退回 8bit 预览（裁的是 `rgba` 预览缓冲），那等于把负片悄悄降级。
    // v0.49.1 F3：改用**引擎原生几何裁切**——把 geometry.crop 设成居中的片门形状，
    // `node_geometry` 在 overscan 之前完成裁切，nativeToken / 位深都不动。
    if (base2.nativeToken.length > 0) {
      const dims = this.geometryDisplayDims();
      const rawGate = halfGateCrop(dims.width, dims.height, frameRatioFor(format));
      const gate: CropRect = { x: rawGate.x, y: rawGate.y, w: rawGate.w, h: rawGate.h };
      const cur = this.geometry.crop;
      const curAspect = (cur.w * dims.width) / (cur.h * dims.height);
      if (Math.abs(curAspect / aspect - 1) <= 0.01) {
        this.cropFormat = format;
        return false;
      }
      this.setGeometryDraft(withGeometry(this.geometry, { crop: gate }));
      this.cropFormat = format;
      LogService.append(this.logPath, 'frame',
        `frame: 16bit native gate crop ${format} ${aspect.toFixed(3)}:1 ` +
        `crop=${gate.w.toFixed(3)}x${gate.h.toFixed(3)}`);
      return true;
    }
    const cropped = await this.cropPrepared(base2, aspect);
    if (cropped === null) return false;
    if (this.uncroppedPrepared === null) this.uncroppedPrepared = base2;
    this.adoptPrepared(cropped);
    this.cropFormat = format;
    this.cropPair = false;
    LogService.append(this.logPath, 'frame',
      `frame: crop to ${format} ${aspect.toFixed(2)}:1 -> ${cropped.width}x${cropped.height}`);
    return true;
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
          `frame: read source FAILED ${this.messageOf(error)}`);
        pixelMap = null;
      }
    }
    if (pixelMap === null) {
      try {
        pixelMap = preparedToPixelMap(base);
      } catch (error) {
        LogService.append(this.logPath, 'frame',
          `frame: copy prepared FAILED ${this.messageOf(error)}`);
        return null;
      }
    }
    try {
      const fit = fitPixelBudgetForBorder(pixelMap, BORDER_PIXELS);
      if (fit.scaled) {
        LogService.append(this.logPath, 'frame', 'frame: downscaled to 12 MP for overscan');
      }
      const cropped = await cropToRatio(fit.pm, aspect);
      return preparedFromPixelMap(cropped, sourcePixels, BORDER_PIXELS, fit.scaled || base.downscaled);
    } catch (error) {
      LogService.append(this.logPath, 'frame',
        `frame: crop FAILED ${this.messageOf(error)}`);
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

  /** 顶栏「重置」是否可用：有初始快照且不在显影期。 */
  canResetInitial(): boolean {
    return this.initialSnapshot !== null && !this.developingNow;
  }

  /**
   * v0.46.3：恢复到打开项目时的初始快照。
   * 重置本身压一层 'shoot' 撤销（可能换胶片/画幅，必须整条重建），所以可再撤销回来。
   */
  async resetToInitial(): Promise<void> {
    const initial = this.initialSnapshot;
    if (initial === null || this.developingNow) return;
    const before = this.stateSnapshot();
    this.pushHistory({ snapshot: before, layer: 'shoot', label: '重置' });
    LogService.append(this.logPath, 'undo', 'reset to initial snapshot');
    await this.applySnapshot(this.cloneSnapshot(initial), 'shoot');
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
    if (!printPending && !shootPending && !localPending && !gradePending && !this.dirty && !this.pendingShoot) return;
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
    if (localPending) await this.runLocalCommit();
    if (this.pendingShoot || shootPending) await this.runShootCommit();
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
      closeGalleryTarget(gallery);
      return;
    }
    // M2：分享准备与会话重建在飞时，导出不能同时开跑（共用 renderExportPixels）。
    const shareBusy = sharePrepBlockReason(this.prepShareBusy);
    if (shareBusy !== null) {
      closeGalleryTarget(gallery);
      promptAction.showToast({ message: shareBusy });
      return;
    }
    const context = this.context;
    if (context === null) {
      closeGalleryTarget(gallery);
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
    // 参数卡跟随导出进相册：SaveButton 的临时授权只覆盖点击后的这一小段时间，
    // 所以必须在这里（与照片同一个授权窗口）把第二个资产预留出来，导出完成后再写字节。
    let cardTarget: GalleryTarget | null = null;
    if (this.cardEnabled && gallery !== null) {
      cardTarget = await reserveGalleryAsset(
        context, `潜影-参数卡_${Date.now()}`, this.logPath);
    }
    const started = Date.now();
    LogService.append(this.logPath, 'export',
      `start tier=${tier} engine=${this.engineTier(tier)} mock=${this.mock ? 1 : 0} ` +
        `gallery=${gallery !== null ? 1 : 0} ` +
        `quality=${EXPORT_QUALITY} upscale=${this.exportLongEdge(tier)} ` +
        `canvas=${this.sourceWidth}x${this.sourceHeight} live=${this.width}x${this.height}`);
    this.startExportCreep(job);
    try {
      await this.flushPendingEdits();
      if (job !== this.exportSeq) return;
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
      }, source, this.logPath);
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
        this.sourceExif !== null ? this.sourceExif : undefined);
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
    }
  }

  /**
   * FR-15：导出当前相纸的 33³ `.cube`。
   * 数据是引擎烘焙好的那张表（`spk_print_lut_table`），不是 ArkTS 侧复算——
   * 复算要证明与引擎数值一致，而这张表本身就是引擎的答案。
   */
  async exportLUT(): Promise<void> {
    if (this.exportState === 'running') return;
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
    LogService.append(this.logPath, 'export', `CUBE start paper=${this.selectedPaperId}`);
    this.startExportCreep(job);
    try {
      const result = await exportCube(context, this.selectedPaperId, this.logPath);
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
      geometry: this.geometry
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
  private persistHistory(): void {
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
      layer === 'local' || layer === 'preset' || !this.sessionOpen || reframed;
    if (needsShoot) {
      // P0-1：胶片/画幅层是整条重建，`prepareBorderFrame()` 到 `runRebuild()` 置 `open`
      // 之间同样有几百毫秒的空窗，这里先把「已排期待重建」置上。
      this.markPendingRebuild();
      await this.rebuildShoot();
    } else if (layer === 'grade') {
      // 只动调色的那一层：重跑 16bit 缓存上的调色，**不进引擎**（锚点 A6）。
      await this.regradeLive('undo');
    } else {
      await this.pushPrintCommit();
    }
    this.scheduleRecipeSave();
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
      this.endRender('full');
      this.dirty = false;
      LogService.append(this.logPath, 'render', `skipped: session already ${this.sessionSignature}`);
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
    LogService.append(this.logPath, 'render',
      `superseded epoch=${epoch} latest=${this.rebuildEpoch} at ${where}`);
    return true;
  }

  /** 开会话时的条件指纹：只有它变了才真的需要 close/open（材料/色域/裁剪边）。 */
  private currentSignature(): string {
    return `${this.selectedFilmId}|${this.selectedPaperId}|${this.inputSpace}|` +
      `${this.cropFormat}|pair=${this.cropPair ? 1 : 0}`;
  }

  /** 当前会话是不是已经就是「用户最后要的那套」——是的话重建纯属白烧。 */
  private canSkipRebuild(): boolean {
    if (!this.sessionOpen || this.pixmap === null) return false;
    if (this.renderState !== 'full') return false;
    if (this.sessionSignature.length === 0 || this.sessionSignature !== this.currentSignature()) return false;
    return samePrint(this.printParams(), this.committedPrint) &&
      this.selectedPaperId === this.committedPaperId &&
      sameShoot(this.shoot, this.committedShoot) &&
      sameLocalAdjust(this.localAdjust, this.committedLocalAdjust) &&
      sameFrame(this.frame, this.committedFrame) &&
      // 几何同样必须一致：否则「撤印相」会跳过重建，几何改动就留在画面上了。
      sameGeometry(this.geometry, this.committedGeometry);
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
    this.committedGeometry = this.geometry;
    this.committedLocalAdjust = this.localAdjust;
    this.pendingSnapshot = null;
    this.gradePending = null;
  }

  private async closeCurrent(): Promise<void> {
    this.liveReady = false;
    this.sessionOpen = false;
    this.sessionSignature = '';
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
      ? await openSessionLinear(prepared.nativeToken, this.logPath, this.params(LIVE_EDGE))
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
    this.liveReady = false;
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
    // 几何八键同样要整份写（新负片是引擎默认值）；中性时 `geometryJsonForSession()`
    // 返回 `'{}'`，一个几何键都不进 set_params —— A4 的日志证据就靠这一条。
    const delta = mergeDelta(
      mergeDelta(mergeDelta(mergeDelta(mergeDelta(mergeDelta(this.buildDelta(next, this.selectedPaperId),
        shootJson(this.shoot)), this.frameJsonForSession()), this.geometryJsonForSession()),
        this.latitudeCurve), localJson(this.localAdjust)), `{"film_bypass":${this.noFilm}}`);
    if (delta === '{}') {
      this.committedPrint = next;
      this.committedShoot = this.shoot;
      this.committedFrame = this.frame;
      this.committedGeometry = this.geometry;
      this.committedLocalAdjust = this.localAdjust;
      this.committedPaperId = this.selectedPaperId;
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
    }
    if (this.dropStale(job)) return '';
    this.committedPrint = next;
    this.committedShoot = this.shoot;
    this.committedFrame = this.frame;
    this.committedGeometry = this.geometry;
    this.committedLocalAdjust = this.localAdjust;
    this.committedPaperId = this.selectedPaperId;
    return invalidated;
  }

  /** 新会话的几何八键：中性时 `'{}'`（与 `frameJsonForSession()` 同一约定）。 */
  private geometryJsonForSession(): string {
    return isNeutralGeometry(this.geometry) ? '{}' : geometryJson(this.geometry);
  }

  private params(longEdge: number): RenderParams {
    return {
      input_color_space: normalizeSpace(AppStorage.get<string>('inputSpace')),
      output_color_space: OUTPUT_COLOR_SPACE,
      film_stock: this.engineFilmId(),
      print_stock: this.selectedPaperId,
      film_bypass: this.noFilm,
      preview_long_edge: longEdge
    };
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

      // 记下这个 Promise：离场时 closeSession 要排在它后面（native 侧同一把 g_mu）。
      const running = renderSession(this.token, 'live', useReprint, this.logPath,
        gradeToArray(this.grade), lggToArray(this.lgg), curveToArray(this.curves),
        hslToArray(this.hsl));
      this.inflightRender = running;
      let report: RenderReport;
      try {
        report = await running;
      } finally {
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
      const rgbaPath = report.rgba_path ?? `${this.logPath}.rgba`;
      const buffer = this.readRgba(rgbaPath);
      const wasReprint = report.reprint === 1;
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
        `pixelmap ${width}x${height} reprint=${wasReprint ? 1 : 0} ` +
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
    this.trackMemory();
  }

  /**
   * 内存回归盯梢（report-r11-interrupt §4）：每出一帧读一次引擎池 `total_bytes`，
   * 基线是本次打开的第一帧。连续换片后峰值增长 > 64 MiB 就是泄漏嫌疑
   * （`spk_session_release` 的 `trim_pool(0)` 没生效，或旧会话没关干净）。
   */
  private trackMemory(): void {
    if (this.mock) return;
    let bytes = 0;
    try {
      bytes = memoryReport().total_bytes ?? 0;
    } catch (e) {
      return;
    }
    if (bytes <= 0) return;
    if (this.memBaselineBytes === 0) this.memBaselineBytes = bytes;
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
   * 几何预览缓存键：源图尺寸 + 显示帧裁切框 + 步进/翻转。
   * 只认**已应用**的 `this.geometry`（草稿在 180 ms 防抖里，还没进引擎，不能先换对比图）。
   */
  private geoSourceKeyOf(): string {
    const g = clampGeometry(this.geometry);
    const src = this.uncroppedPrepared !== null ? this.uncroppedPrepared : this.prepared;
    const w = this.mock ? MOCK_WIDTH : (src !== null ? src.width : this.sourceWidth);
    const h = this.mock ? MOCK_HEIGHT : (src !== null ? src.height : this.sourceHeight);
    const c = g.crop;
    return `${w}x${h}|${g.quarterTurns}|${g.flipH ? 1 : 0}${g.flipV ? 1 : 0}|` +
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
   */
  private async buildGeoSource(): Promise<void> {
    if (this.geoSourceBusy) {
      this.geoSourcePending = true;
      return;
    }
    this.geoSourceBusy = true;
    const seq = ++this.geoSourceSeq;
    let next: image.PixelMap | null = null;
    try {
      const geom = clampGeometry(this.geometry);
      const src = this.uncroppedPrepared !== null ? this.uncroppedPrepared : this.prepared;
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
        const crop = sourceCropFor(geom.quarterTurns, geom.crop, geom.flipH, geom.flipV);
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
      this.geoSourceKey = this.geoSourceKeyOf();
      this.geoSourceVersion++;
      if (old !== null) setTimeout(() => { try { old.release(); } catch (e) { /* 忽略 */ } }, 0);
    } catch (e) {
      // 预览失败不阻塞编辑器：`getGeoSourcePixelMap()` 会退回未变换原图。
      if (next !== null) {
        try { next.release(); } catch (err) { /* 忽略 */ }
      }
      LogService.append(this.logPath, 'geo', `preview failed: ${this.messageOf(e)}`);
    } finally {
      this.geoSourceBusy = false;
      if (this.geoSourcePending) {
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

  private messageOf(error: Error): string {
    return error.message;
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
      this.notice = message;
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
    sameGeometry(a.geometry, b.geometry);
}

/** 两份 `{...}` delta 拼成一份：印相层与前期层的 key 不重叠。 */
function mergeDelta(a: string, b: string): string {
  const parts: string[] = [];
  if (a.length > 2) parts.push(a.slice(1, a.length - 1));
  if (b.length > 2) parts.push(b.slice(1, b.length - 1));
  return `{${parts.join(',')}}`;
}

/**
 * 引擎默认的宽容度"解算键"（`src/core/params.hpp:298-314`）。
 * 为什么要在 app 里再写一份：撤销测量时必须把它们**显式**写回默认值，
 * 只把 room 归 0 的话引擎里还是上次拟合的 knee——「所有 scene_latitude_* 归零」
 * 这条验收就只剩一半（画面倒是一样，room=0 时那一侧本来就不作用）。
 */
const LATITUDE_DEFAULT_CURVE_DELTA: string =
  '{"scene_latitude_norm":"power","scene_latitude_highlight_knee":2.0000,' +
    '"scene_latitude_shadow_knee":-2.0000,"scene_latitude_max_lift":4.0000}';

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
