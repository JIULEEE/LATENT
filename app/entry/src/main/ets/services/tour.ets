/**
 * 做什么：**交互式新手教程**的步骤脚本 + 「看过了」持久化 + 步骤机。
 * 依赖谁：@kit.ArkData(preferences)、@kit.AbilityKit(common)、model/tourGeometry（只有类型与常量）。
 * 被谁用：components/TourOverlay.ets（读 TOUR_STEPS / 用 TourSession）、
 *         pages/MainPage.ets（读 tourSeen / 写 setTourSeen）、pages/S6Settings.ets（resetTour）。
 *
 * ★ 与 pages/OnboardingPage.ets 的分工（用户 2026-11 要求「最好弄个新手教程，可以指导用户操作」）：
 *   - OnboardingPage = **概念介绍**，4 步静态讲解「潜影是什么 / 导入 / 选材 / 导出」，只读，不碰真实界面；
 *   - 本模块 = **交互式教学**，半透明遮罩 + 挖孔高亮真实控件 + 气泡文案 + 「下一步 / 跳过」，
 *     第一次进编辑器自动出现一次。两者互不替代，也互不引用。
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

/**
 * 一步教程。
 * - `target`：要高亮的目标 id；`'none'` = 只出气泡（跨页取不到实测 bounds 的步骤）。
 * - `approx`：矩形是按编辑器常量推导的（不是 onAreaChange 实测），报告里必须标出来。
 * - `beforeShow`：进入这一步前的可选回调（用于先切到对应页签）；跨页驱动不了时为 null。
 */
export class TourStep {
  id: string = '';
  title: string = '';
  body: string = '';
  target: string = 'none';
  approx: boolean = false;
  beforeShow: (() => void) | null = null;

  constructor(id: string, title: string, body: string, target: string, approx: boolean,
    beforeShow: (() => void) | null) {
    this.id = id;
    this.title = title;
    this.body = body;
    this.target = target;
    this.approx = approx;
    this.beforeShow = beforeShow;
  }
}

/**
 * 六步脚本，顺序 = 用户真实操作路径（首页导入 → 进编辑器 → 换材料 → 调参数 → 导出）。
 * 第 1/2 步在编辑器里已经看不到首页，第 4/5 步要先切页签（S2Editor 的 activeTab 是页面私有状态，
 * 另一页写不进去），所以这四步只出气泡、不挖孔。
 */
export const TOUR_STEPS: TourStep[] = [
  new TourStep(
    'import',
    '导入照片',
    '首页右上角的「＋」就是入口：从相册或文件里挑图，一次可以选多张。',
    'none',
    false,
    null
  ),
  new TourStep(
    'sample',
    '没有照片也能先试试',
    '首页空态里的「用示例照片试试」会直接打开一张内置样张，不用先找图。',
    'none',
    false,
    null
  ),
  new TourStep(
    'capsule',
    '底部四颗药丸',
    '材料 / 印相 / 前期 / 调色：点哪一颗就换哪一块参数区，照片始终停在上方。',
    'capsule',
    true,
    null
  ),
  new TourStep(
    'material',
    '材料：胶片 · 边框 · 相纸',
    '子切换在参数区最底行。换胶片会重算整张照片；边框和相纸只换外框与纸基。',
    'material_sub',
    false,
    null
  ),
  new TourStep(
    'params',
    '参数怎么调',
    '滑杆拖动改数值，点右侧读数可以直接输入精确值，长按参数名归零。',
    'params',
    false,
    null
  ),
  new TourStep(
    'export',
    '导出与分享',
    '右上「导出」：JPEG 三档、16bit TIFF、3D LUT、参数卡；导完可以直接分享或存图库。',
    'export',
    true,
    null
  )
];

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

  /** 步骤号文案：`3/6`。 */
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
