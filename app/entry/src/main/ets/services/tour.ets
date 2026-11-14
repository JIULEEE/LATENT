/**
 * 做什么：**交互式新手教程**的步骤脚本 + 「看过了」持久化 + 步骤机。
 * 依赖谁：@kit.ArkData(preferences)、@kit.AbilityKit(common)、model/tourGeometry（只有类型与常量）。
 * 被谁用：components/TourOverlay.ets（读 TOUR_STEPS / 用 TourSession）、
 *         pages/S1Home.ets（首页跑教程并写 setTourSeen）、pages/S6Settings.ets（resetTour）。
 *
 * ★ 与 pages/OnboardingPage.ets 的分工（用户 2026-11 要求「最好弄个新手教程，可以指导用户操作」）：
 *   - OnboardingPage = **概念介绍**，4 步静态讲解「潜影是什么 / 导入 / 选材 / 导出」，只读，不碰真实界面；
 *   - 本模块 = **交互式教学**，半透明遮罩 + 挖孔高亮真实控件 + 气泡文案 + 「下一步 / 跳过」。
 *     每一步带 `page` 归属：首页只出首页步骤，进编辑器出编辑器步骤，市场出配置步骤；
 *     切页只换当前页那一段，不消耗、不丢进度。两者互不替代，也互不引用。
 *
 * ★ 为什么步骤是 class 数组而不是对象字面量：ArkTS 禁止带元组的匿名对象字面量数组，
 *   且 class 能把 `beforeShow` 回调与 `target` 一起声明出来（spec 里的可选项）。
 * ★ 为什么持久化键带 `_v1`：文案/步骤数以后会改，改完希望老用户再看一遍时把键升成 _v2 即可，
 *   不必写数据迁移。
 */
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';

/** 持久化：看过教程的键。默认「没看过」。 */
export const TOUR_SEEN_KEY = 'tour_seen_v1';
/** preferences 库名（与 debugService 的 latent_debug 分开，重置教程不会碰到别的开关）。 */
const TOUR_STORE = 'latent_tour';

/** 步骤归属页：决定「当前页面只显示哪几步」。 */
export type TourPage = 'home' | 'editor' | 'market';

/**
 * 一步教程。
 * - `page`：这一步属于哪个页面；当前页只显示同页步骤。
 * - `target`：要高亮的目标 id；`'none'` = 只出气泡（无锚点 → 居中偏上，不贴底）。
 * - `approx`：矩形是按常量推导的（不是 onAreaChange 实测），报告里必须标出来。
 * - `action`：气泡里的主按钮动作；`'sample'` = 用示例照片进编辑器，空串 = 没有主按钮。
 * - `beforeShow`：进入这一步前的可选回调（用于先切到对应页签）；跨页驱动不了时为 null。
 */
export class TourStep {
  id: string = '';
  title: string = '';
  body: string = '';
  page: TourPage = 'home';
  target: string = 'none';
  approx: boolean = false;
  action: string = '';
  beforeShow: (() => void) | null = null;

  constructor(id: string, title: string, body: string, page: TourPage, target: string, approx: boolean,
    action: string, beforeShow: (() => void) | null) {
    this.id = id;
    this.title = title;
    this.body = body;
    this.page = page;
    this.target = target;
    this.approx = approx;
    this.action = action;
    this.beforeShow = beforeShow;
  }
}

/**
 * 八步脚本，顺序 = 用户真实操作路径（首页导入/示例 → 编辑器长按看原图 → 药丸/材料/参数/导出 → 市场配置）。
 * 每一步都带 `page`：首页只出前两步，进编辑器自动接第 3 步，市场接最后一步。
 * 第 2 步的主按钮「用示例照片开始」直接把用户带进编辑器，避免教程停在首页讲编辑器。
 */
export const TOUR_STEPS: TourStep[] = [
  new TourStep(
    'import',
    '导入照片',
    '首页右上角的「＋」就是入口：从相册或文件里挑图，一次可以选多张。',
    'home',
    'home_import',
    false,
    '',
    null
  ),
  new TourStep(
    'sample',
    '用示例照片试试',
    '没有照片也能先试：点下面的按钮，会用内置样张直接进编辑器。',
    'home',
    'home_sample',
    false,
    'sample',
    null
  ),
  new TourStep(
    'longpress',
    '长按照片看原图',
    '在照片上按住不放 = 临时看原图，松手回到成片；用来对比调色前后。',
    'editor',
    'editor_photo',
    false,
    '',
    null
  ),
  new TourStep(
    'capsule',
    '底部四颗药丸',
    '材料 / 印相 / 前期 / 调色：点哪一颗就换哪一块参数区，照片始终停在上方。',
    'editor',
    'editor_capsule',
    false,
    '',
    null
  ),
  new TourStep(
    'material',
    '材料：胶片 · 边框 · 相纸',
    '子切换在参数区最底行。换胶片会重算整张照片；边框和相纸只换外框与纸基。',
    'editor',
    // v0.54.0 / #67：原来是 'none'（只有气泡、无高亮）。锚定材料页的「胶片/边框/相纸」子切换行。
    'editor_material',
    false,
    '',
    null
  ),
  new TourStep(
    'params',
    '参数怎么调',
    '滑杆拖动改数值，点右侧读数可以直接输入精确值，长按参数名归零。',
    'editor',
    // v0.54.0 / #67：原来是 'none'。锚定印相页的参数区（标题 + 滑杆 + 二级药丸行）。
    'editor_params',
    false,
    '',
    null
  ),
  new TourStep(
    'export',
    '导出与分享',
    '右上「导出」：JPEG 三档、16bit TIFF、3D LUT、参数卡；导完可以直接分享或存图库。',
    'editor',
    'editor_export',
    false,
    '',
    null
  ),
  new TourStep(
    'config',
    '右上角「配置」',
    '这里决定哪些胶片 / 相纸 / 边框出现在编辑器里；进入后还能拖动排序。',
    'market',
    'market_config',
    true,
    '',
    null
  )
];

/** 某页第一步的全局下标；没有该页步骤时返回 -1。 */
export function firstStepOfPage(page: TourPage): number {
  for (let i = 0; i < TOUR_STEPS.length; i++) {
    if (TOUR_STEPS[i].page === page) return i;
  }
  return -1;
}

/** 某页最后一步的全局下标；没有该页步骤时返回 -1。 */
export function lastStepOfPage(page: TourPage): number {
  for (let i = TOUR_STEPS.length - 1; i >= 0; i--) {
    if (TOUR_STEPS[i].page === page) return i;
  }
  return -1;
}

/** 该页是否有步骤；没有就不显示气泡。 */
export function hasStepsForPage(page: TourPage): boolean {
  return firstStepOfPage(page) >= 0;
}

/** 从 from 之后找同页的下一步；找不到返回 -1（= 该页讲完了）。 */
export function nextStepOfPage(page: TourPage, from: number): number {
  for (let i = from + 1; i < TOUR_STEPS.length; i++) {
    if (TOUR_STEPS[i].page === page) return i;
  }
  return -1;
}

/** 从 from 之前找同页的上一步；找不到返回 -1。 */
export function prevStepOfPage(page: TourPage, from: number): number {
  for (let i = from - 1; i >= 0; i--) {
    if (TOUR_STEPS[i].page === page) return i;
  }
  return -1;
}

/**
 * 跨页进度（模块级单例）。
 * 每页各自记住停在第几步；切页时只换 `current` 到该页保存的下标，不重置其他页。
 * `*Done` 表示该页步骤已经全部讲过，回该页不再弹气泡。
 */
export class TourFlow {
  active: boolean = false;
  current: number = 0;
  homeIndex: number = 0;
  editorIndex: number = 0;
  marketIndex: number = 0;
  homeDone: boolean = false;
  editorDone: boolean = false;
  marketDone: boolean = false;

  start(): void {
    this.active = true;
    this.current = 0;
    this.homeIndex = firstStepOfPage('home');
    this.editorIndex = firstStepOfPage('editor');
    this.marketIndex = firstStepOfPage('market');
    this.homeDone = false;
    this.editorDone = false;
    this.marketDone = false;
  }

  stop(): void {
    this.active = false;
  }

  indexFor(page: TourPage): number {
    if (page === 'editor') return this.editorIndex;
    if (page === 'market') return this.marketIndex;
    return this.homeIndex;
  }

  setIndex(page: TourPage, index: number): void {
    if (index < 0) return;
    this.current = index;
    if (page === 'editor') {
      this.editorIndex = index;
    } else if (page === 'market') {
      this.marketIndex = index;
    } else {
      this.homeIndex = index;
    }
  }

  markDone(page: TourPage): void {
    if (page === 'editor') {
      this.editorDone = true;
    } else if (page === 'market') {
      this.marketDone = true;
    } else {
      this.homeDone = true;
    }
  }

  isPageDone(page: TourPage): boolean {
    if (page === 'editor') return this.editorDone;
    if (page === 'market') return this.marketDone;
    return this.homeDone;
  }
}

export const tourFlow = new TourFlow();

/**
 * 「看过了」的存储口。
 * 抽出接口的唯一理由：单测（engine-ohos/tests/arkts/tour.test.mjs）在 Node 里没有 preferences，
 * 用内存实现替掉即可，测的仍是同一份 TourSession / 同一条写入时机。
 */
export interface TourSeenStore {
  read(): boolean;

  write(seen: boolean): void;
}

/** preferences 实现：键 `tour_seen_v1`，默认 false（= 没看过，下次进编辑器要出教程）。 */
export class PrefsTourSeenStore implements TourSeenStore {
  private context: common.UIAbilityContext;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  read(): boolean {
    try {
      const prefs = preferences.getPreferencesSync(this.context, { name: TOUR_STORE });
      return prefs.getSync(TOUR_SEEN_KEY, false) as boolean;
    } catch (error) {
      // 读不到就当没看过：宁可多教一次，也不要第一次进编辑器什么都不出来。
      return false;
    }
  }

  write(seen: boolean): void {
    try {
      const prefs = preferences.getPreferencesSync(this.context, { name: TOUR_STORE });
      prefs.putSync(TOUR_SEEN_KEY, seen);
      // m13：flush 是异步的，不 catch 会变成未处理 Promise。
      prefs.flush().catch((error: Error) => {
        console.warn(`[TOUR] flush failed ${error.message}`);
      });
    } catch (error) {
      // 存不下只影响「下次还出教程」，不影响本次流程。
    }
  }
}

export function prefsTourStore(context: common.UIAbilityContext): TourSeenStore {
  return new PrefsTourSeenStore(context);
}

/** 教程是否已经看过（默认 false）。 */
export function tourSeen(store: TourSeenStore): boolean {
  return store.read();
}

/** 写「看过了」。完成与跳过都写同一个 true。 */
export function setTourSeen(store: TourSeenStore, seen: boolean): void {
  store.write(seen);
}

/** 设置页「重看新手教程」：清掉标记，下次进编辑器再出一次。 */
export function resetTour(store: TourSeenStore): void {
  store.write(false);
}

/**
 * 「重看新手教程」的唯一入口：清 seen **并且**把跨页进度整个重置。
 *
 * 为什么不能只清 seen：`tourFlow` 是模块级单例。教程走到一半退出（进过编辑器 → `homeDone=true`，
 * `active` 仍是 true）之后，首页的排期条件是 `!tourFlow.active` 才 `start()`，于是进度不重置、
 * `isPageDone('home')` 仍为真 → 清了标记也不重放，只能杀进程。
 */
export function restartTourFlow(store: TourSeenStore): void {
  resetTour(store);
  tourFlow.start();
}

/**
 * 步骤机（前进 / 回退 / 末步判定 / `n/N`）。纯内存，不碰存储——
 * 「看完」的那一刻由调用方显式写 seen，避免中途关掉 App 也算「看过」。
 */
export class TourSession {
  private steps: TourStep[] = [];
  index: number = 0;

  constructor(steps: TourStep[], startIndex: number = 0) {
    this.steps = steps;
    this.index = this.clampIndex(startIndex);
  }

  private clampIndex(value: number): number {
    if (this.steps.length === 0) return 0;
    if (value < 0) return 0;
    if (value > this.steps.length - 1) return this.steps.length - 1;
    return value;
  }

  count(): number {
    return this.steps.length;
  }

  /** 当前步；越界时夹到末步，调用方不用再判空。 */
  step(): TourStep {
    return this.steps[this.clampIndex(this.index)];
  }

  /** 步骤号文案：`3/8`（全局步数，不按页重置）。 */
  label(): string {
    return `${this.clampIndex(this.index) + 1}/${this.steps.length}`;
  }

  isLast(): boolean {
    return this.clampIndex(this.index) >= this.steps.length - 1;
  }

  /** 前进；已经在最后一步返回 false（调用方据此走「完成」而不是「下一步」）。 */
  next(): boolean {
    if (this.index >= this.steps.length - 1) {
      this.index = this.steps.length - 1;
      return false;
    }
    this.index += 1;
    return true;
  }

  /** 回退；已经在第一步返回 false。 */
  prev(): boolean {
    if (this.index <= 0) {
      this.index = 0;
      return false;
    }
    this.index -= 1;
    return true;
  }

  /** 完成 / 跳过：写 seen 的唯一入口。 */
  finish(store: TourSeenStore): void {
    setTourSeen(store, true);
  }
}
