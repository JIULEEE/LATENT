/**
 * 做什么：编辑器撤销/重做历史栈、快照比对/默认快照构造与 `history.json` 防抖持久化。
 * 依赖谁：services/projectStore、services/logService、services/engineLog、
 *         model/editorDefaults、model/*Params。
 * 被谁用：viewmodels/EditorVM。
 *
 * 线程与生命周期约定：
 * - 所有历史栈操作在 UI 线程同步完成，写盘通过 600 ms 防抖合并，`flush()` 在离场/落盘时兜底；
 * - 状态读取与快照恢复通过 `HistoryHost` 回调与宿主 `EditorVM` 交互。
 */
import { logUndo } from '../services/engineLog';
import { LogService } from '../services/logService';
import { ProjectStore } from '../services/projectStore';
import { PrintParams, engineBaselinePrint, samePrint } from '../model/printParams';
import {
  CurvesParams,
  GradeParams,
  HslParams,
  LggParams,
  parseCurves,
  parseHsl,
  parseLgg,
  sameCurves,
  sameGrade,
  sameHsl,
  sameLgg
} from '../model/gradeParams';
import { LocalAdjustParams, normalizeLocalAdjust, sameLocalAdjust } from '../model/localAdjust';
import { ShootParams, normalizeShoot, sameShoot } from '../model/shootParams';
import { FrameParams, NEUTRAL_FRAME, normalizeFrame, sameFrame } from '../model/frameParams';
import { GeometryParams, sameGeometry } from '../model/geometryParams';
import { defaultEditState, isLatitudeCurve, latitudeCurveOr } from '../model/editorDefaults';

export const HISTORY_DEPTH = 30;
/**
 * 撤销/重做每提交一次就写一次 `history.json`（30 步快照 ≈ 十几 KB 的 JSON）。
 * 600 ms 防抖合并写；离开编辑器时 `flush()` 兜底，丢不掉最后一步。
 */
export const HISTORY_PERSIST_MS = 600;

/**
 * 撤销分级：PRINT 层即时重印，SHOOT 层整条重建，GRADE 层只重跑调色（不进引擎）。
 * `geometry` 也是 SHOOT 层（引擎八条 `io.geometry.*` 全是 live=false），单独一级只为日志/文案好读（v0.35.4）。
 */
export type UndoLayer = 'print' | 'shoot' | 'grade' | 'geometry' | 'local' | 'preset';

/** 一次可回退的状态快照。胶片/相纸 + 印相层 + 前期层 + 边框层；相机参数（曝光/画幅）进 M3 后也放这里。 */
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

/** 历史栈与宿主 `EditorVM` 之间的契约：封装只读配置、快照读写与可观察计数同步。 */
export interface HistoryHost {
  getLogPath: () => string;
  getProjectId: () => string;
  getRecipeStore: () => ProjectStore | null;
  getCNeutral: () => number;
  getMNeutral: () => number;
  getYNeutral: () => number;
  getLatitudeCurve: () => string;
  isNeutralManual: () => boolean;
  captureSnapshot: () => Snapshot;
  applySnapshot: (snap: Snapshot, layer: UndoLayer) => Promise<void>;
  syncView: (undoCount: number, redoCount: number, undoLayer: UndoLayer | '') => void;
}

/** 比对两份快照是否在所有可撤销字段上语义一致。 */
export function sameSnapshot(a: Snapshot, b: Snapshot): boolean {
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

/** 管理撤销/重做栈、`history.json` 防抖落盘与启动恢复。 */
export class EditorHistoryStore {
  private readonly host: HistoryHost;
  private undoStack: HistoryEntry[] = [];
  private redoStack: HistoryEntry[] = [];
  private historyTimer: number = -1;

  constructor(host: HistoryHost) {
    this.host = host;
  }

  /** v0.46.3：快照深拷贝——初始快照/磁盘历史不能与当前可变对象共享引用。 */
  cloneSnapshot(snap: Snapshot): Snapshot {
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
  defaultSnapshot(): Snapshot {
    const d = defaultEditState();
    return {
      filmId: d.filmId,
      paperId: d.paperId,
      print: engineBaselinePrint(this.host.getCNeutral(), this.host.getMNeutral(), this.host.getYNeutral()),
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

  /** 压入一条历史记录，清空重做栈，同步可观察计数并安排防抖写盘。 */
  push(entry: HistoryEntry): void {
    this.undoStack.push(entry);
    if (this.undoStack.length > HISTORY_DEPTH) this.undoStack.shift();
    this.redoStack = [];
    this.sync();
    this.persist();
    LogService.append(this.host.getLogPath(), 'history',
      `push ${entry.layer}/${entry.label} depth=${this.undoStack.length}`);
  }

  /** 撤销一步并把当前快照推入重做栈。 */
  async undo(): Promise<void> {
    const logPath = this.host.getLogPath();
    LogService.append(logPath, 'undo', `request stack=${this.undoStack.length}`);
    const entry = this.undoStack.pop();
    if (entry === undefined) {
      return;
    }
    this.redoStack.push({ snapshot: this.host.captureSnapshot(), layer: entry.layer, label: entry.label });
    if (this.redoStack.length > HISTORY_DEPTH) this.redoStack.shift();
    this.sync();
    this.persist();
    LogService.append(logPath, 'undo', `${entry.layer} ${entry.label}`);
    logUndo('pop', `${entry.layer} ${entry.label}`);
    await this.host.applySnapshot(entry.snapshot, entry.layer);
  }

  /** 重做一步并把当前快照推回撤销栈。 */
  async redo(): Promise<void> {
    const entry = this.redoStack.pop();
    if (entry === undefined) {
      return;
    }
    this.undoStack.push({ snapshot: this.host.captureSnapshot(), layer: entry.layer, label: entry.label });
    if (this.undoStack.length > HISTORY_DEPTH) this.undoStack.shift();
    this.sync();
    this.persist();
    LogService.append(this.host.getLogPath(), 'redo', `${entry.layer} ${entry.label}`);
    logUndo('redo', `${entry.layer} ${entry.label}`);
    await this.host.applySnapshot(entry.snapshot, entry.layer);
  }

  /** 清空撤销与重做栈并刷新宿主可观察状态。 */
  clear(): void {
    this.undoStack = [];
    this.redoStack = [];
    this.sync();
  }

  /** 600 ms 防抖安排一次 `history.json` 写盘。 */
  persist(): void {
    if (this.historyTimer >= 0) clearTimeout(this.historyTimer);
    this.historyTimer = setTimeout((): void => {
      this.historyTimer = -1;
      this.writeNow();
    }, HISTORY_PERSIST_MS);
  }

  /** 立刻落一次 history（离场/配方落盘时用）。 */
  flush(): void {
    if (this.historyTimer < 0) return;
    clearTimeout(this.historyTimer);
    this.historyTimer = -1;
    this.writeNow();
  }

  /** 打开项目后恢复历史；文件缺失/损坏/字段不合法 → 静默回空栈，不崩。 */
  restore(): void {
    const store = this.host.getRecipeStore();
    const id = this.host.getProjectId();
    if (store === null || id.length === 0) return;
    const text = store.readHistoryText(id);
    if (text.length === 0) return;
    const logPath = this.host.getLogPath();
    try {
      const parsed = JSON.parse(text) as PersistedHistory;
      const undo = parsed.undo;
      const redo = parsed.redo;
      if (!Array.isArray(undo) || !Array.isArray(redo)) {
        this.undoStack = [];
        this.redoStack = [];
        this.sync();
        return;
      }
      this.undoStack = this.sanitizeHistory(undo);
      this.redoStack = this.sanitizeHistory(redo);
      this.sync();
      LogService.append(logPath, 'history',
        `restored undo=${this.undoStack.length} redo=${this.redoStack.length}`);
    } catch (error) {
      this.undoStack = [];
      this.redoStack = [];
      this.sync();
      LogService.append(logPath, 'history', 'restore failed -> empty stacks');
    }
  }

  private writeNow(): void {
    const store = this.host.getRecipeStore();
    const id = this.host.getProjectId();
    if (store === null || id.length === 0) return;
    const payload: PersistedHistory = {
      version: 1,
      undo: this.undoStack,
      redo: this.redoStack
    };
    store.writeHistoryText(id, JSON.stringify(payload));
  }

  private sanitizeHistory(list: HistoryEntry[]): HistoryEntry[] {
    const out: HistoryEntry[] = [];
    const fallbackCurve = this.host.getLatitudeCurve();
    const fallbackManual = this.host.isNeutralManual();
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
      entry.snapshot.latitudeCurve = isLatitudeCurve(rawCurve) ? (rawCurve as string) : fallbackCurve;
      const rawManual = entry.snapshot.neutralManual as boolean | undefined;
      entry.snapshot.neutralManual = rawManual === true || rawManual === false
        ? rawManual : fallbackManual;
      out.push(entry);
    }
    if (out.length > HISTORY_DEPTH) out.splice(0, out.length - HISTORY_DEPTH);
    return out;
  }

  private sync(): void {
    const top = this.undoStack.length > 0 ? this.undoStack[this.undoStack.length - 1].layer : '';
    const layer: UndoLayer | '' = top === 'print' || top === 'shoot' || top === 'grade' ||
      top === 'geometry' || top === 'local' || top === 'preset' ? top : '';
    this.host.syncView(this.undoStack.length, this.redoStack.length, layer);
  }
}
