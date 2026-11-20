/**
 * 做什么：引擎诊断页（设计文档 §1 的 DiagnosticsPage、设计文档 附录 C 的 C2 决策）。
 *          选一张图 → 真跑一次「解码 → 开会话 → 渲染」，把四块信息原样摊开：
 *          图片（文件名/尺寸/位深/色彩空间/文件大小）、会话（id/画幅/片基/相纸/档位/线性）、
 *          渲染（总耗时/分阶段/kernel 命中/`status=` 原文）、环境（Vulkan 设备/驱动/spv/引擎版本）。
 *          外加「复制全部」——真机出问题时把这段文本发回来，比让人翻日志快得多。
 * 依赖谁：services/engineService、services/imageService、services/resourceService、
 *         model/colorSpace、theme/tokens、@kit.BasicServicesKit（pasteboard）。
 * 被谁用：S6Settings →「引擎诊断」。
 *
 * 为什么单独一页而不是塞进设置：设置页是给人改开关的地方，这一页是给
 * 「把状态原样搬出来」用的，两者的信息密度和生命周期都不一样。
 *
 * v0.30.x 修「选了图片下面没有信息」（用户原话）：旧版选完文件只解一张 PixelMap，
 * 然后仅打一行 `OK · WxH · ms`，下面全是空的。现在选图即建真会话并渲一帧，
 * 四块各自有标题与取数来源；失败/缺项一定给一行原因，绝不空白。
 */
import { deviceInfo, pasteboard } from '@kit.BasicServicesKit';
import { image } from '@kit.ImageKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { bundleManager, common } from '@kit.AbilityKit';
import {
  HdsNavigation,
  HdsNavigationMenuContentOptions,
  HdsNavigationMenuItemOptions,
  HdsNavigationTitleMode,
  TextStyleMode
} from '@kit.UIDesignKit';
import { cutoutShift, glassBarInset, GLASS_SAFE_AREA_EDGES, GLASS_SAFE_AREA_TYPES, glassTitleBar } from '../components/GlassTopBar';
import {
  closeSession, encodeJpeg444Native, engineCapabilities, engineStatusAsync, initEngine, measureSceneLatitude,
  memoryReportAsync, openSession, renderDigitalIntermediate, renderSession, regradeSession, solveSession
} from '../services/engineService';
import { ensureResourcesAsync } from '../services/resourceService';
import {
  discardStaged, disposePrepared, prepareImage, prepareImageAsync, prepareRaw, prepareTiff, PreparedImage,
  SAMPLE_RAWFILE,
  scalePrepared, stageTiff
} from '../services/imageService';
import { extensionOf, isLibRawName } from '../model/rawGuard';
import { LogService } from '../services/logService';
import { ALL_PAPERS, DEFAULT_FILM_ID, defaultPaperFor, findFilm } from '../model/materials';
import { shootDefaultsFor } from '../model/shootParams';
import { RenderParams } from '../model/types';
import { InitReport, MemoryReport } from '../model/types';
import { DARK, FONT_FAMILY, METRICS, RADIUS, SPACE, TYPE } from '../theme/tokens';
import { pageCurve } from '../components/motion';
import { probeSection } from '../model/probeText';
import { regradeCacheTag } from '../model/renderLifecycle';
import { ownRefresh, spvCountNote, statusNote, withTimeout } from '../model/asyncGuard';

/**
 * 「标签 + 值」一行。为什么不用带参数的 @Builder：ArkUI V2 下 `@Builder readout(label, value)`
 * 只在首次 build 时取一次实参，之后 `@Local` 变了也不会重建——v0.55.0 诊断页环境块永远
 * 「读取中…」就是这条（异步 refresh 落值晚于首帧）。子组件的 `@Param` 才会跟着父状态刷新。
 */
@ComponentV2
struct DiagRow {
  @Param label: string = '';
  @Param value: string = '';
  @Param warn: boolean = false;

  build() {
    Row() {
      Text(this.label)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textTertiary)
        .width(96)
      Text(this.value)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(this.warn ? DARK.warnText : DARK.textPrimary)
        .layoutWeight(1)
        .maxLines(4)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .padding({ top: 6, bottom: 6 })
  }
}

/** 失败/缺失时的一行原因（红字），绝不空白；同样必须走子组件才会随状态刷新。 */
@ComponentV2
struct DiagReason {
  @Param text: string = '';

  build() {
    Text(this.text)
      .fontFamily(FONT_FAMILY)
      .fontSize(TYPE.microSize)
      .fontColor(DARK.warnText)
      .width('100%')
      .padding({ top: 6, bottom: 6 })
  }
}

/** 诊断渲染统一缩到 800 长边：够看过程、又不会因为 24MP 把诊断本身跑挂。 */
const DIAG_LONG_EDGE = 800;
/**
 * v0.55.0 诊断页「永远读取中」防御：每一步异步都配一次性超时。
 * 正常路径 10ms 内全部 settle（真机实测），这些值只兜「某一步不返回」。
 */
const DIAG_STATUS_TIMEOUT_MS = 3000;
const DIAG_MEM_TIMEOUT_MS = 3000;
const DIAG_SPV_TIMEOUT_MS = 8000;
const DIAG_LIST_TIMEOUT_MS = 3000;
const TAG = 'diag';
/** 色域外的兜底：设置页没写过 AppStorage 时按 sRGB 读，与 EditorVM 一致。 */
const DEFAULT_INPUT_SPACE = 'sRGB';

@Entry
@ComponentV2
struct DiagnosticsPage {
  @Local status: InitReport | null = null;
  @Local mem: MemoryReport | null = null;
  /** v0.47.5：渲染回包里抓到的内存快照（closeSession 后池已归还，refresh 会读到 0）。 */
  @Local memCaptured: boolean = false;
  @Local memReason: string = '';
  @Local failed: string = '';
  @Local copied: string = '';
  /** 液态玻璃可用与否：与设置页同源。 */
  @Local hasImmersive: boolean = false;

  // ---- 图片块 ----
  @Local imgName: string = '';
  @Local imgSource: string = '';
  @Local imgSize: string = '';
  @Local imgDepth: string = '';
  @Local imgSpace: string = '';
  @Local imgBytes: string = '';
  /** v0.47.5：这张图实际走的是哪条解码链路（Image Kit / LibRaw / 自写 TIFF）。 */
  @Local imgDecode: string = '';

  // ---- 会话块 ----
  @Local sesId: string = '';
  @Local sesFormat: string = '';
  @Local sesTier: string = '';
  @Local sesLinear: string = '';
  @Local sesOpenMs: string = '';

  // ---- 渲染块 ----
  @Local renTotal: string = '';
  @Local renStages: string = '';
  @Local renKernel: string = '';
  @Local renStatus: string = '';
  @Local renStatusOk: boolean = true;
  @Local renSize: string = '';
  @Local renReason: string = '';

  // ---- 环境块 ----
  @Local envGpu: string = '';
  @Local envDriver: string = '';
  @Local envSpv: string = '';
  @Local envVersion: string = '';
  @Local envReason: string = '';
  /** worker 线程 init 的原始回包（UI 线程能看到的那份 caps 可能为空，见 refresh 注释）。 */
  @Local initReport: InitReport | null = null;
  /** worker 回包里的 capabilities 快照（stringify 后），环境块优先用它。 */
  @Local capsText: string = '';
  /** spv 计数失败时的原文，直接显示到环境块，不静默变 0。 */
  @Local spvError: string = '';
  /**
   * v0.55.0 leftover / 项 4：沙箱 spk/vulkan 下的 .spv 个数。-1 = 还没数完（异步，`countSpvAsync`）。
   * 环境块在 -1 时显示「读取中…」，不闪 0、不抛。
   */
  @Local spvTotal: number = -1;
  /** 引擎状态 / 内存正在 TaskPool 里查（刷新期间的占位，不清空上一次的值）。 */
  @Local refreshing: boolean = false;
  /** memoryReport 这条异步失败/超时的原因（正常路径为空），失败时显示「读取失败：…」。 */
  @Local memFail: string = '';
  /** 刷新代次：后发起的刷新先回来时，先发起那次的结果直接丢弃。 */
  private refreshSeq: number = 0;

  /** 四块共用的「为什么空」一行；非空时用告警色画出来。 */
  @Local emptyReason: string = '未选择图片：点上方「选择图片」，或「选择文件」挑任意格式（含不支持的，用来复现失败）。';
  @Local busy: boolean = false;
  @Local busyLabel: string = '';

  // ---- 探针自检（v0.46.1 / FR-142，替代装探针 HAP） ----
  /** 14 行逐项结果；空串 = 还没跑。 */
  @Local probeRows: string[] = [];
  @Local probeOk: boolean[] = [];
  @Local probeRunning: boolean = false;
  @Local probeDone: boolean = false;
  @Local probeSummary: string = '';
  @Local probeError: string = '';

  aboutToAppear(): void {
    this.hasImmersive = (AppStorage.get<number>('materialTypes') ?? -1) > 0;
    this.refresh();
  }

  /**
   * 右上角「刷新」：v0.30.0 起从自绘标题行搬到玻璃条的 `content.menu`
   * （标题栏只给主/副标题，动作只能挂 menu，参 S1Home 的「选择」）。
   */
  private titleMenu(): HdsNavigationMenuContentOptions {
    const item: HdsNavigationMenuItemOptions = {
      content: {
        label: '刷新',
        type: TextStyleMode.NORMAL,
        action: (): void => {
          this.refresh();
        }
      }
    };
    const menu: HdsNavigationMenuContentOptions = { value: [item] };
    return menu;
  }

  /**
   * 引擎没初始化过时 `engineStatus` 会返回 ok:false —— 那不是错误，照实显示。
   *
   * v0.55.0 leftover / 项 4：`engineStatus` / `memoryReport` 在 native 里都要拿 `g_mu`，后台预热或
   * 预览渲染持锁时 UI 线程同步调会把页面冻到那一帧渲完；`.spv` 计数原来走同步 `ensureResources`
   * （戳不对时会在 UI 线程同步解包 135 个文件 + fsync）。三样都改成异步：
   * - 刷新期间 `refreshing=true`，界面保留上一次的值并标「读取中…」，不清空、不闪 0；
   * - 后发起的刷新先回来时，先发起那次的结果作废（`refreshSeq`）；
   * - 任何一步抛错只写对应字段的原因，不往上抛（调用方都不 await，返回值只给需要等的人用）。
   */
  private async refresh(): Promise<void> {
    this.copied = '';
    const seq = ++this.refreshSeq;
    this.refreshing = true;
    // 环境块先按已有的 caps 填一次（spv 用上次的数 / 「读取中…」），不等任何异步。
    this.fillEnv();
    const statusTask: Promise<InitReport | null> = this.initReport !== null
      ? Promise.resolve<InitReport | null>(this.initReport)
      : withTimeout<InitReport>(engineStatusAsync(), DIAG_STATUS_TIMEOUT_MS, 'engineStatus 超时');
    // v0.47.5：渲染后已经抓过内存快照就不要覆盖——关会话后引擎池已归还，这里必然是 0。
    let memFail: string = '';
    const memTask: Promise<MemoryReport | null> = this.memCaptured
      ? Promise.resolve<MemoryReport | null>(this.mem)
      : withTimeout<MemoryReport>(memoryReportAsync(), DIAG_MEM_TIMEOUT_MS, 'memoryReport 超时')
        .catch((error: Error): MemoryReport | null => {
          memFail = error instanceof Error ? error.message : `${error}`;
          return null;
        });
    const spvTask: Promise<void> = this.countSpvAsync(seq);
    try {
      try {
        // 注意：init 跑在 taskpool worker 里，UI 线程这份 native 实例的 g_init_json
        // 可能是「engineInit has not run」。拿到 worker 的回包（initReport）后以它为准。
        const status = await statusTask;
        if (ownRefresh(seq, this.refreshSeq)) {
          // 等待期间 runPipeline 可能已经拿到 worker 的 init 回包：以它为准，不拿旧查询盖掉。
          this.status = this.initReport !== null ? this.initReport : status;
          this.failed = '';
        }
      } catch (error) {
        if (ownRefresh(seq, this.refreshSeq)) {
          if (this.initReport === null) this.status = null;
          this.failed = error instanceof Error ? error.message : 'engineStatus 失败';
        }
      }
      const mem = await memTask;
      if (ownRefresh(seq, this.refreshSeq) && !this.memCaptured) {
        this.memFail = memFail;
        this.mem = mem;
      }
      await spvTask;
    } catch (error) {
      if (ownRefresh(seq, this.refreshSeq)) {
        this.failed = error instanceof Error ? error.message : `${error}`;
      }
    } finally {
      // 任何退出路径都复位；且只由最新一次复位——被超车的那次不得清掉新一次的加载态。
      if (ownRefresh(seq, this.refreshSeq)) {
        this.refreshing = false;
        this.fillEnv();
      }
    }
  }

  // -------------------------------------------------------------------------
  // 环境块：全部从 `engineStatus().capabilities` 与沙箱资源目录取
  // -------------------------------------------------------------------------

  /**
   * 资源目录里的 .spv 个数（环境块的「spv 数量」），写进 `spvTotal`；失败把原因写进 spvError。
   * v0.55.0 leftover / 项 4：原来是同步 `ensureResources` + `listFileSync`，在 UI 线程上；
   * 现在走异步解包（单飞，戳相同时立即返回）+ 异步 `listFile`。过期的那次（`seq` 不是最新）不写字段。
   */
  private async countSpvAsync(seq: number): Promise<void> {
    try {
      const context = getContext(this) as common.UIAbilityContext;
      // ensureResourcesAsync 返回的就是 `<filesDir>/spk`，别再拼一层 spk。
      // 两道超时：资源解包（首装可能几百 ms）与 listFile；任一步不返回都按失败收口。
      const report = await withTimeout(ensureResourcesAsync(context), DIAG_SPV_TIMEOUT_MS, '资源解包超时');
      const dir = `${report.dir}/vulkan`;
      const names: string[] = await withTimeout<string[]>(fs.listFile(dir), DIAG_LIST_TIMEOUT_MS, 'listFile 超时');
      let n = 0;
      for (const name of names) {
        if (name.endsWith('.spv')) n += 1;
      }
      if (!ownRefresh(seq, this.refreshSeq)) return;
      this.spvError = '';
      this.spvTotal = n;
    } catch (error) {
      if (!ownRefresh(seq, this.refreshSeq)) return;
      this.spvError = error instanceof Error ? error.message : `${error}`;
      this.spvTotal = 0;
    }
  }

  /** 从 stringify 后的 capabilities 里取一个顶层/嵌套标量字段值（不猜结构，见 EditorVM 同款做法）。 */
  private capsField(text: string, key: string): string {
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
  private capsSection(text: string, key: string): string {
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

  private fillEnv(): void {
    const caps = this.status?.capabilities;
    let text = this.capsText;
    if (text.length === 0 && caps !== undefined && caps !== null) {
      try {
        text = JSON.stringify(caps);
      } catch (error) {
        text = '';
      }
    }
    // v0.55.0 leftover / 项 4：只读 `countSpvAsync` 已数好的值，不在这里做 I/O。
    const spvLine = spvCountNote(this.spvError, this.spvTotal);
    if (text.length === 0 && this.refreshing) {
      // 刷新中、caps 还没回来：占位，不先闪「未提供 / 未初始化」再跳成真值。
      this.envGpu = '读取中…';
      this.envDriver = '读取中…';
      this.envSpv = spvLine;
      this.envVersion = '读取中…';
      this.envReason = '';
      return;
    }
    if (text.length === 0) {
      this.envGpu = '未提供';
      this.envDriver = '未提供（caps 没取到：引擎未初始化或 init 失败）';
      this.envSpv = spvLine;
      this.envVersion = '未提供';
      this.envReason = this.status === null
        ? '引擎未初始化：选图后会自动 init，环境信息要等 init 回包（本页此刻还没跑过渲染）。'
        : '引擎未上报 capabilities（init 没成功），环境信息取不到。';
      return;
    }
    const gpu = this.capsField(text, 'gpu');
    const available = this.capsField(text, 'gpu_available');
    this.envGpu = gpu.length > 0 ? gpu : '未提供（caps 无 backend.gpu）';
    if (available === 'false' || gpu === 'none') {
      this.envGpu = `${gpu === '' ? 'none' : gpu}（gpu_available=false）`;
      this.envReason = '本机无 Vulkan 设备，渲染不可用（caps.backend.gpu_available=false）。';
    } else {
      this.envReason = '';
    }
    // 引擎 caps 只报 device_name（engine.cpp capabilities_json），没有 driverVersion/driverInfo，
    // 也没把 VkPhysicalDevice 句柄交给宿主，所以宿主无法调 vkGetPhysicalDeviceProperties。
    // 照实写原因，不伪造。
    this.envDriver = '引擎未上报（caps.backend 无 driverVersion/driverInfo；引擎只暴露 device_name，'
      + '未暴露 device 句柄，宿主无法调用 vkGetPhysicalDeviceProperties）';
    this.envSpv = spvLine;
    const version = this.capsField(text, 'version');
    const core = this.capsField(text, 'render_core');
    this.envVersion = version.length > 0
      ? `${version}${core.length > 0 ? ` · render_core=${core}` : ''}`
      : '未提供（caps 无 version）';
  }

  private mb(bytes: number | undefined): string {
    if (bytes === undefined) return '—';
    return `${(bytes / 1048576).toFixed(1)} MB`;
  }

  private capsJson(): string {
    if (this.capsText.length > 0) {
      try {
        return JSON.stringify(JSON.parse(this.capsText), null, 2);
      } catch (error) {
        return this.capsText;
      }
    }
    const caps = this.status?.capabilities;
    if (caps === undefined || caps === null) return '（无）';
    try {
      return JSON.stringify(caps, null, 2);
    } catch (error) {
      return '（无法序列化）';
    }
  }

  /** 两位数补零（time 行用，避免手动 padStart 出错）。 */
  private pad2(v: number): string {
    return v < 10 ? `0${v}` : `${v}`;
  }

  /**
   * 「复制全部」头部的四行环境标识：app / device / os / time。
   * 为什么放这里：真机反馈里最常缺的就是"哪台机器、哪个包、什么时间"，
   * 缺一项就多一轮追问。纯数据行，不新增颜色/字号字面量（AGENTS §5）。
   * 取不到一律填「—」，任何一项异常不得拖垮整段文本。
   */
  private headerLines(): string[] {
    const lines: string[] = [];
    let app = '—';
    try {
      const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      app = `${info.versionName}(${info.versionCode})`;
    } catch (error) {
      app = '—';
    }
    lines.push(`app=${app}`);
    let device = '—';
    let os = '—';
    try {
      device = `${deviceInfo.brand} ${deviceInfo.productModel}`;
      os = `${deviceInfo.osFullName} api=${deviceInfo.sdkApiVersion}`;
    } catch (error) {
      device = '—';
      os = '—';
    }
    lines.push(`device=${device}`);
    lines.push(`os=${os}`);
    let time = '—';
    try {
      const now = new Date();
      time = `${now.getFullYear()}-${this.pad2(now.getMonth() + 1)}-${this.pad2(now.getDate())} `
        + `${this.pad2(now.getHours())}:${this.pad2(now.getMinutes())}:${this.pad2(now.getSeconds())}`;
    } catch (error) {
      time = '—';
    }
    lines.push(`time=${time}`);
    return lines;
  }

  /** 一屏能看全的摘要 + 完整 capabilities，纯文本，直接粘给我。 */
  private fullText(): string {
    const s = this.status;
    const lines: string[] = [];
    lines.push('=== 潜影 诊断 ===');
    // 头部四行：包版本 / 机型 / 系统 / 时间（远程排障先对齐"哪台机器哪个包什么时候"）。
    for (const head of this.headerLines()) {
      lines.push(head);
    }
    lines.push(`engine: ok=${s?.ok ?? '?'} stage=${s?.stage ?? '?'}`);
    lines.push(`create_ms=${s?.create_ms ?? '?'} warm_up_ms=${s?.warm_up_ms ?? '?'}`);
    if (s?.error) lines.push(`error: ${s.error}`);
    lines.push('--- 图片 ---');
    lines.push(`name=${this.imgName || '—'} source=${this.imgSource || '—'}`);
    lines.push(`size=${this.imgSize || '—'} depth=${this.imgDepth || '—'}`);
    lines.push(`space=${this.imgSpace || '—'} bytes=${this.imgBytes || '—'}`);
    lines.push(`decode=${this.imgDecode || '—'}`);
    lines.push('--- 会话 ---');
    lines.push(`id=${this.sesId || '—'} format=${this.sesFormat || '—'}`);
    lines.push(`tier=${this.sesTier || '—'} linear=${this.sesLinear || '—'} open_ms=${this.sesOpenMs || '—'}`);
    lines.push('--- 渲染 ---');
    lines.push(`total=${this.renTotal || '—'} size=${this.renSize || '—'}`);
    lines.push(`stages=${this.renStages || '—'}`);
    lines.push(`kernel=${this.renKernel || '—'}`);
    lines.push(`status=${this.renStatus || '—'}`);
    if (this.renReason.length > 0) lines.push(`reason=${this.renReason}`);
    lines.push('--- 环境 ---');
    lines.push(`gpu=${this.envGpu || '—'} driver=${this.envDriver || '—'}`);
    lines.push(`spv=${this.envSpv || '—'} engine=${this.envVersion || '—'}`);
    if (this.envReason.length > 0) lines.push(`env_reason=${this.envReason}`);
    lines.push(`memory: total=${this.memReason.length > 0 ? `未上报（${this.memReason}）` : this.mb(this.mem?.total_bytes)}`);
    // 卡片 #5：自检逐项结果与链路异常原文也要能复制出去，否则只能导日志看失败原因。
    for (const line of probeSection(this.probeRows, this.probeSummary, this.probeError, this.probeRunning)) {
      lines.push(line);
    }
    lines.push('--- capabilities ---');
    lines.push(this.capsJson());
    lines.push('--- audit ---');
    try {
      lines.push(JSON.stringify(this.mem?.audit ?? {}, null, 2));
    } catch (error) {
      lines.push('（无法序列化）');
    }
    return lines.join('\n');
  }

  private async copyAll(): Promise<void> {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.fullText());
      await pasteboard.getSystemPasteboard().setData(data);
      this.copied = '已复制到剪贴板';
    } catch (error) {
      this.copied = error instanceof Error ? error.message : '复制失败';
    }
  }

  // -------------------------------------------------------------------------
  // 选图 → 解码 → 开会话 → 渲染 → 四块填数
  // -------------------------------------------------------------------------

  private resetBlocks(): void {
    this.imgName = '';
    this.imgSource = '';
    this.imgSize = '';
    this.imgDepth = '';
    this.imgSpace = '';
    this.imgBytes = '';
    this.imgDecode = '';
    this.sesId = '';
    this.sesFormat = '';
    this.sesTier = '';
    this.sesLinear = '';
    this.sesOpenMs = '';
    this.renTotal = '';
    this.renStages = '';
    this.renKernel = '';
    this.renStatus = '';
    this.renStatusOk = true;
    this.renSize = '';
    this.renReason = '';
    this.memCaptured = false;
    this.memReason = '';
    this.emptyReason = '';
  }

  /** 相册选图：正常入口。 */
  private async pickPhoto(): Promise<void> {
    try {
      const options = new picker.PhotoSelectOptions();
      options.MIMEType = picker.PhotoViewMIMETypes.IMAGE_TYPE;
      options.maxSelectNumber = 1;
      const viewPicker = new picker.PhotoViewPicker();
      const result = await viewPicker.select(options);
      if (result.photoUris.length === 0) return;
      await this.analyse(result.photoUris[0], '相册');
    } catch (error) {
      this.emptyReason = `打开相册失败：${this.messageOf(error)}`;
    }
  }

  /** 文件选择：任意后缀，专门用来试 RAW 与「不支持的格式」的失败原文。 */
  private async pickFile(): Promise<void> {
    try {
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      const documentPicker = new picker.DocumentViewPicker(getContext(this));
      const uris = await documentPicker.select(options);
      if (uris.length === 0) return;
      await this.analyse(uris[0], '文件');
    } catch (error) {
      this.emptyReason = `打开文件选择器失败：${this.messageOf(error)}`;
    }
  }

  private messageOf(error: Object): string {
    return error instanceof Error ? error.message : `${error}`;
  }

  /**
   * 一条链路跑完四块。失败不吞：哪一步炸就把 step 写进 `emptyReason` 与 `renReason`，
   * status/stage/error 原文都留着。
   */
  /**
   * 解码一张 uri（相册/文件）。解码失败在这里收口（红字原因），成功转 runPipeline。
   * 设备相册为空时用「内置样张」按钮走 pickSample()，四块取数完全同一套。
   */
  private async analyse(uri: string, source: string): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    this.busyLabel = '解码中…';
    this.copied = '';
    this.resetBlocks();
    let prepared: PreparedImage | null = null;
    try {
      this.imgSource = source;
      this.imgName = this.fileNameOf(uri);
      let bytes = 0;
      try {
        const f = fs.openSync(uri, fs.OpenMode.READ_ONLY);
        bytes = fs.statSync(f.fd).size;
        fs.closeSync(f);
      } catch (error) {
        bytes = 0;
      }
      this.imgBytes = bytes > 0 ? `${(bytes / 1024).toFixed(1)} KB（${bytes} B）` : '未提供（读不到文件大小）';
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
      const context = getContext(this) as common.UIAbilityContext;
      const logPath = `${context.filesDir}/latent.log`;
      const ext = extensionOf(uri);
      const rawLike = isLibRawName(uri) || ext === 'tif' || ext === 'tiff';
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
        this.imgDecode = isLibRawName(uri)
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
        this.imgDecode = 'Image Kit（RGBA8）';
      }
      LogService.append(logPath, 'diag',
        `decode ext=${ext} path=${this.imgDecode} size=${prepared.width}x${prepared.height} downscaled=${prepared.downscaled}`);
      await this.runPipeline(prepared, rawW, rawH, mime);
    } catch (error) {
      if (prepared !== null) {
        try {
          await disposePrepared(prepared);
        } catch (ignored) {
          // 释放失败不影响报错
        }
      }
      this.renStatusOk = false;
      this.renStatus = '未提供（异常，见下方原因）';
      this.renReason = `这个文件没能解码/进入渲染：${this.messageOf(error)}`;
      this.emptyReason = `这个文件没能解码/进入渲染：${this.messageOf(error)}`;
      if (this.imgName.length === 0) this.imgName = this.fileNameOf(uri);
      // 图片块不能留白：解不出来的项逐条写「未提供 + 原因」。
      if (this.imgSize.length === 0) this.imgSize = '未提供（解码失败，见下方原因）';
      if (this.imgDepth.length === 0) this.imgDepth = '未提供（解码失败）';
      if (this.imgSpace.length === 0) this.imgSpace = '未提供（解码失败）';
      if (this.imgBytes.length === 0) this.imgBytes = '未提供（读不到文件大小）';
      this.refresh();
    } finally {
      this.busy = false;
      this.busyLabel = '';
    }
  }

  /** 内置样张：设备相册为空时的等价入口（同一套 prepareImage → 会话 → 渲染）。
   *  图源 = `SAMPLE_RAWFILE`（`sample/default_scene.jpg`），与编辑器默认图同一张。 */
  private async pickSample(): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    this.busyLabel = '解码内置样张…';
    this.copied = '';
    this.resetBlocks();
    let prepared: PreparedImage | null = null;
    try {
      const context = getContext(this) as common.UIAbilityContext;
      const raw = context.resourceManager.getRawFileContentSync(SAMPLE_RAWFILE);
      const buffer = raw.buffer.slice(raw.byteOffset, raw.byteOffset + raw.byteLength) as ArrayBuffer;
      this.imgName = SAMPLE_RAWFILE;
      this.imgSource = '内置样张（rawfile）';
      this.imgBytes = `${(buffer.byteLength / 1024).toFixed(1)} KB（${buffer.byteLength} B）`;
      this.imgDecode = 'Image Kit（rawfile JPEG）';
      prepared = await prepareImageAsync(buffer);
      await this.runPipeline(prepared, 0, 0, 'image/jpeg');
    } catch (error) {
      if (prepared !== null) {
        try {
          await disposePrepared(prepared);
        } catch (ignored) {
          // 释放失败不影响报错
        }
      }
      this.renStatusOk = false;
      this.renStatus = '未提供（内置样张解码失败）';
      this.renReason = `内置样张解码失败：${this.messageOf(error)}`;
      this.emptyReason = `内置样张解码失败：${this.messageOf(error)}`;
      if (this.imgSize.length === 0) this.imgSize = '未提供（解码失败，见下方原因）';
      if (this.imgDepth.length === 0) this.imgDepth = '未提供（解码失败）';
      if (this.imgSpace.length === 0) this.imgSpace = '未提供（解码失败）';
      this.refresh();
    } finally {
      this.busy = false;
      this.busyLabel = '';
    }
  }

  /**
   * 四块填数的唯一路径：图片块收尾 → init → 开会话 → 渲一帧 → 关会话。
   * 任何一步失败都写 `renReason`/`emptyReason`（红字），不抛给上层。
   */
  private async runPipeline(prepared: PreparedImage, rawW: number, rawH: number,
    mime: string): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    const started = Date.now();
    let token = '';
    try {
      // --- 图片块（尺寸/位深/色彩空间） ---
      this.imgSize = `${rawW > 0 ? `${rawW}×${rawH}` : `${prepared.width}×${prepared.height}`}` +
        `${prepared.downscaled ? `（按像素预算缩到 ${prepared.width}×${prepared.height}）` : '（原尺寸解码）'}` +
        `${mime.length > 0 ? ` · ${mime}` : ''}` +
        `${this.imgDecode.length > 0 ? ` · 解码=${this.imgDecode}` : ''}`;
      this.imgDepth = `${prepared.bits} bit · ${prepared.dynamicRange === 'linear' ? '16bit 线性光' : 'RGBA8 sRGB'}`;
      const space = AppStorage.get<string>('inputSpace') ?? DEFAULT_INPUT_SPACE;
      this.imgSpace = `${space}（设置 › 输入色彩空间）· 引擎输出 sRGB`;
      if (this.imgName.length === 0) this.imgName = '未提供（uri 无文件名）';

      // --- 环境块：init。taskpool worker 回包才是真身（UI 线程的 engineStatus 会报 not run） ---
      this.busyLabel = '初始化引擎…';
      let resourcesDir = '';
      try {
        resourcesDir = (await ensureResourcesAsync(context)).dir;
      } catch (error) {
        this.envReason = `资源部署失败：${this.messageOf(error)}`;
      }
      const init = await initEngine(resourcesDir);
      this.initReport = init;
      this.status = init;
      try {
        this.capsText = init.capabilities === undefined ? '' : JSON.stringify(init.capabilities);
      } catch (error) {
        this.capsText = '';
      }
      console.info(`${TAG} init ok=${init.ok} capsLen=${this.capsText.length} initReport=${this.initReport === null ? 'null' : 'set'}`);
      this.fillEnv();
      if (!init.ok) {
        this.renStatusOk = false;
        this.renStatus = '未提供（init 失败，没有会话）';
        this.renReason = `引擎 init ${init.stage ?? '?'} 失败：${init.error ?? 'failed'}，本机无法渲染。`;
        this.renTotal = '未提供（没有会话）';
        this.renStages = '未提供（没有会话）';
        this.renKernel = '未提供（没有会话）';
        this.renSize = '—';
        this.memReason = '引擎未上报（init 失败，没有渲染，无内存快照）';
        this.emptyReason = '';
        return;
      }

      // --- 会话块 ---
      this.busyLabel = '建立会话…';
      const film = findFilm(DEFAULT_FILM_ID);
      const paper = film === null ? (ALL_PAPERS.length > 0 ? ALL_PAPERS[0] : null) : defaultPaperFor(film);
      const shoot = film === null ? null : shootDefaultsFor(film);
      const small = scalePrepared(prepared, DIAG_LONG_EDGE);
      const params: RenderParams = {
        input_color_space: AppStorage.get<string>('inputSpace') ?? DEFAULT_INPUT_SPACE,
        output_color_space: 'sRGB',
        film_stock: film === null ? DEFAULT_FILM_ID : film.id,
        print_stock: paper === null ? '' : paper.id,
        preview_long_edge: DIAG_LONG_EDGE,
        camera_filter: '',
        grain_active: shoot === null ? true : shoot.grain_active,
        grain_amount: shoot === null ? 1.0 : shoot.grain_amount,
        grain_sublayers_active: true,
        halation_active: shoot === null ? false : shoot.halation_active,
        halation_amount: shoot === null ? 0 : shoot.halation_amount,
        halation_boost_ev: 0
      };
      const opened = await openSession(small.rgba, small.width, small.height,
        `${context.filesDir}/latent.log`, params);
      if (!opened.ok || (opened.token ?? '').length === 0) {
        this.renStatusOk = false;
        this.renStatus = '未提供（会话没开）';
        this.renReason = `建立会话失败：${opened.error ?? 'failed'}（stage=${opened.stage ?? 'open'}）`;
        this.renTotal = '未提供（会话没开）';
        this.renStages = '未提供（会话没开）';
        this.renKernel = '未提供（会话没开）';
        this.renSize = '—';
        this.memReason = '引擎未上报（会话没开，无渲染内存快照）';
        return;
      }
      token = opened.token ?? '';
      this.sesId = token.length > 8 ? `${token.substring(0, 8)}…（${token.length} 字符）` : token;
      this.sesFormat = `135 全画幅 · 片基 ${film === null ? DEFAULT_FILM_ID : film.id} · 相纸 ` +
        `${paper === null ? '—' : paper.id}（诊断固定默认，不套片门）`;
      this.sesTier = 'live';
      this.sesLinear = prepared.dynamicRange === 'linear'
        ? '是（native 侧 16bit 线性缓冲；本页为了四块一致仍用 8bit 预览渲一帧）'
        : '否（RGBA8 输入）';
      this.sesOpenMs = `${opened.open_ms === undefined ? '—' : opened.open_ms.toFixed(1)} ms`;

      // --- 渲染块 ---
      this.busyLabel = '渲染中…';
      const report = await renderSession(token, 'live', false, `${context.filesDir}/latent.log`);
      const t = report.timings;
      const ms = (v: number | undefined): string => v === undefined ? '—' : `${v.toFixed(1)} ms`;
      this.renTotal = ms(t?.total_ms ?? report.elapsed_ms);
      this.renSize = report.width === undefined || report.height === undefined
        ? '—' : `${report.width}×${report.height}`;
      // v0.47.5：分阶段耗时由 N-API 的 `timings` 透传（convert/open/engine/materialise/grade）。
      if (t === undefined) {
        this.renStages = `会话建立 ${ms(opened.open_ms)} · 渲染 ${ms(report.elapsed_ms)}`
          + `（引擎未返回 timings）`;
      } else {
        this.renStages = `convert ${ms(t.convert_ms)} · open ${ms(t.open_ms)} · render ${ms(t.engine_ms)}`
          + ` · materialise ${ms(t.materialise_ms)} · grade ${ms(t.grade_ms)} · total ${ms(t.total_ms)}`;
      }
      // kernel：init 时的 caps 是冷启动快照（hits/misses 必为 0），渲染后重读才是本次的值。
      let capsLive = '';
      try {
        capsLive = JSON.stringify(engineCapabilities());
      } catch (error) {
        capsLive = '';
      }
      if (capsLive.length > 0 && capsLive !== '{}') this.capsText = capsLive;
      const cacheText = capsLive.length > 0 ? this.capsSection(capsLive, 'session_cache') : '';
      if (cacheText.length > 0) {
        const enabled = this.capsField(cacheText, 'enabled');
        const hits = this.capsField(cacheText, 'hits');
        const misses = this.capsField(cacheText, 'misses');
        const cam16 = this.capsField(cacheText, 'setup_cam16');
        const tc = this.capsField(cacheText, 'setup_tc_luts');
        this.renKernel = `setup 缓存 ${enabled === 'true' ? '启用' : '未启用'} · hits=${hits || '0'}`
          + ` misses=${misses || '0'} · setup_cam16=${cam16 || '0'} setup_tc_luts=${tc || '0'}`
          + `（本次渲染后快照）`;
      } else {
        this.renKernel = '引擎未上报（caps 无 backend.session_cache）';
      }
      this.renStatusOk = report.ok;
      const strips = report.progress?.strips;
      const stripRuns = strips === undefined ? 0 : strips.length;
      const stripRows = strips !== undefined && strips.length > 0 && strips[0].plan !== undefined
        ? strips[0].plan.length : 0;
      // `status=` 只放引擎原值（数字）；ok/reprint/striped 都是同一帧的事实，放同一行。
      this.renStatus = `${report.ok ? 'ok' : 'fail'}`
        + ` · status=${report.status === undefined ? '—' : `${report.status}`}`
        + ` · reprint=${report.reprint === undefined ? '—' : `${report.reprint}`}`
        + ` · striped=${stripRuns > 0 ? `yes（${stripRuns} 段）` : 'no'}`
        + ` · strip_rows=${stripRuns > 0 ? `${stripRows}` : '—'}`
        + ` · first_frame=未上报（引擎无此字段）`;
      if (!report.ok) {
        this.renReason = `渲染失败（stage=${report.stage ?? '?'}）：${report.error ?? 'failed'}`;
      } else {
        this.emptyReason = '';
        // v0.47.5：内存必须在会话还活着时抓（closeSession 之后池会归还，refresh 只能读到 0）。
        if (report.total_bytes !== undefined && report.total_bytes > 0) {
          this.memCaptured = true;
          this.memReason = '';
          this.mem = { total_bytes: report.total_bytes };
        } else {
          this.memCaptured = false;
          this.memReason = '引擎未上报（渲染后 spk_memory_report total_bytes=0：池已归还或统计未启用）';
        }
      }
    } catch (error) {
      this.renStatusOk = false;
      this.renStatus = '未提供（异常）';
      this.renReason = `渲染链路异常：${this.messageOf(error)}`;
      this.memReason = '引擎未上报（链路异常，无渲染内存快照）';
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
      await this.refresh();
      console.info(`${TAG} afterRefresh statusOk=${this.status === null ? 'null' : `${this.status.ok}`} initReport=${this.initReport === null ? 'null' : 'set'} envGpu=${this.envGpu}`);
      this.copied = `诊断完成 · ${Date.now() - started} ms`;
    }
  }

  // -------------------------------------------------------------------------
  // 探针自检
  // -------------------------------------------------------------------------

  // ---- 探针自检（v0.46.1 / FR-142） ----
  // 探针 HAP（dist/latent-probe-*.hap）真机安装报 9568257 fail to verify pkcs7，
  // 改成应用内等价入口：同一张内置样张，把「init → 解码 → 开会话 → 渲染 →
  // solve → regrade → scene latitude → DI → JPEG444 → 关会话」整条链路逐项跑一遍，
  // 14 行 PASS/FAIL。不是探针 HAP 的逐字节复刻（那是独立 App 的自检集），
  // 但验收的是同一个引擎栈在本机能不能跑、每一级 API 是否健康。

  private probeSet(index: number, ok: boolean, detail: string): void {
    this.probeRows[index] = `${ok ? 'PASS' : 'FAIL'} · ${detail}`;
    this.probeOk[index] = ok;
  }

  /** 一条 step 的安全包衣：炸了就记 FAIL，不中断整链。 */
  private async probeStep(index: number, name: string,
    body: () => Promise<string>): Promise<void> {
    let ok = false;
    let detail = '';
    try {
      detail = await body();
      ok = true;
      this.probeRows[index] = `PASS · ${name} · ${detail}`;
      this.probeOk[index] = true;
    } catch (error) {
      detail = error instanceof Error ? error.message : `${error}`;
      this.probeRows[index] = `FAIL · ${name} · ${detail}`;
      this.probeOk[index] = false;
    }
    // v0.47.5：14 行结果同时写进 latent.log，用户导出日志就能看到哪一条 FAIL，
    // 不用再截图。格式：`probe: stage N PASS/FAIL <name> · <detail>`。
    try {
      const context = getContext(this) as common.UIAbilityContext;
      LogService.append(`${context.filesDir}/latent.log`, 'probe',
        `stage ${index + 1} ${ok ? 'PASS' : 'FAIL'} ${name} · ${detail}`);
    } catch (ignored) {
      // 日志失败不影响自检
    }
  }

  private async runProbeStages(): Promise<void> {
    if (this.probeRunning || this.busy) return;
    this.probeRunning = true;
    this.probeDone = false;
    this.probeError = '';
    this.probeSummary = '';
    this.probeRows = new Array(14).fill('… 运行中');
    this.probeOk = new Array(14).fill(false);
    let token = '';
    let prepared: PreparedImage | null = null;
    try {
      const context = getContext(this) as common.UIAbilityContext;
      const logPath = `${context.filesDir}/latent.log`;

      // 样张准备（stage 1–3 的共同依赖）。
      const raw = context.resourceManager.getRawFileContentSync(SAMPLE_RAWFILE);
      const buffer =
        raw.buffer.slice(raw.byteOffset, raw.byteOffset + raw.byteLength) as ArrayBuffer;
      prepared = await prepareImageAsync(buffer);
      const small = scalePrepared(prepared, DIAG_LONG_EDGE);

      const film = findFilm(DEFAULT_FILM_ID);
      const paper = film === null ? null : defaultPaperFor(film);
      const shoot = film === null ? null : shootDefaultsFor(film);
      const params: RenderParams = {
        input_color_space: AppStorage.get<string>('inputSpace') ?? DEFAULT_INPUT_SPACE,
        output_color_space: 'sRGB',
        film_stock: film === null ? DEFAULT_FILM_ID : film.id,
        print_stock: paper === null ? '' : paper.id,
        preview_long_edge: DIAG_LONG_EDGE,
        camera_filter: '',
        grain_active: shoot === null ? true : shoot.grain_active,
        grain_amount: shoot === null ? 1.0 : shoot.grain_amount,
        grain_sublayers_active: true,
        halation_active: shoot === null ? false : shoot.halation_active,
        halation_amount: shoot === null ? 0 : shoot.halation_amount,
        halation_boost_ev: 0
      };

      // stage 1：资源部署 + 引擎 init。
      await this.probeStep(0, '资源部署 + 引擎 init', async () => {
        const dir = (await ensureResourcesAsync(context)).dir;
        const init = await initEngine(dir);
        if (!init.ok) throw new Error(`init stage=${init.stage ?? '?'} ${init.error ?? ''}`);
        return `create ${init.create_ms?.toFixed(0) ?? '—'}ms · warm ${init.warm_up_ms?.toFixed(0) ?? '—'}ms`;
      });

      // stage 2：内置样张解码。
      await this.probeStep(1, '内置样张解码（prepareImage）', async () => {
        if (prepared === null || prepared.rgba.byteLength === 0) {
          throw new Error('rgba 空');
        }
        return `${prepared.width}×${prepared.height} · ${prepared.bits}bit · ` +
          `${prepared.dynamicRange}`;
      });

      // stage 3：缩放（scalePrepared）。
      await this.probeStep(2, '像素预算缩放（scalePrepared）', async () => {
        return `${small.width}×${small.height}（目标 ${DIAG_LONG_EDGE} 长边）`;
      });

      // stage 4：开会话。
      await this.probeStep(3, '开会话（openSession）', async () => {
        const opened = await openSession(small.rgba, small.width, small.height, logPath,
          params);
        if (!opened.ok || (opened.token ?? '').length === 0) {
          throw new Error(`stage=${opened.stage ?? '?'} ${opened.error ?? ''}`);
        }
        token = opened.token ?? '';
        return `open ${opened.open_ms?.toFixed(1) ?? '—'}ms`;
      });

      // stage 5：整帧渲染（live 档）。
      await this.probeStep(4, '整帧渲染（renderSession live）', async () => {
        if (token.length === 0) throw new Error('无会话（stage 4 失败）');
        const report = await renderSession(token, 'live', false, logPath);
        if (!report.ok) throw new Error(`stage=${report.stage ?? '?'} status=${report.status ?? '?'}`);
        return `${report.width}×${report.height} · ${report.elapsed_ms?.toFixed(1) ?? '—'}ms`;
      });

      // stage 6：重印（同参数第二帧，应命中缓存/快速重印）。
      await this.probeStep(5, '重印（renderSession 第二次）', async () => {
        if (token.length === 0) throw new Error('无会话');
        const report = await renderSession(token, 'live', false, logPath);
        if (!report.ok) throw new Error(`stage=${report.stage ?? '?'} status=${report.status ?? '?'}`);
        return `${report.elapsed_ms?.toFixed(1) ?? '—'}ms · cache=${report.cache ?? 'rendered'}`;
      });

      // stage 7：solve 曝光。
      await this.probeStep(6, 'solve 曝光（solveSession exposure）', async () => {
        if (token.length === 0) throw new Error('无会话');
        const solve = await solveSession(token, 'exposure');
        if (!solve.ok) throw new Error(`stage=${solve.stage ?? '?'} ${solve.error ?? ''}`);
        return `target=exposure · ${solve.ms?.toFixed(1) ?? '—'}ms`;
      });

      // stage 8：solve 滤镜组。
      await this.probeStep(7, 'solve 滤镜组（solveSession filter_pack）', async () => {
        if (token.length === 0) throw new Error('无会话');
        const solve = await solveSession(token, 'filter_pack');
        if (!solve.ok) throw new Error(`stage=${solve.stage ?? '?'} ${solve.error ?? ''}`);
        return `target=filter_pack · ${solve.ms?.toFixed(1) ?? '—'}ms`;
      });

      // stage 9：调色快路径（regrade）。
      await this.probeStep(8, '调色快路径（regradeSession）', async () => {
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
      await this.probeStep(9, '场景宽容度（measureSceneLatitude）', async () => {
        if (token.length === 0) throw new Error('无会话');
        const lat = await measureSceneLatitude(token, '{}');
        if (!lat.ok) throw new Error(`stage=${lat.stage ?? '?'} ${lat.error ?? ''}`);
        return `lat_ms=${lat.ms?.toFixed(1) ?? '—'}`;
      });

      // stage 11：数字中间片（DI 写 16bit TIFF）。
      await this.probeStep(10, '数字中间片（renderDigitalIntermediate）', async () => {
        if (token.length === 0) throw new Error('无会话');
        const di = await renderDigitalIntermediate(token, `${context.filesDir}/probe-di.tif`,
          logPath);
        if (!di.ok) throw new Error(`stage=${di.stage ?? '?'} ${di.error ?? ''}`);
        return `${di.width ?? '?'}×${di.height ?? '?'} · ${(di.bytes ?? 0) / 1024}KB`;
      });

      // stage 12：JPEG 4:4:4 编码。
      await this.probeStep(11, 'JPEG 4:4:4 编码（encodeJpeg444Native）', async () => {
        const jpg = await encodeJpeg444Native(small.rgba.slice(0), small.width, small.height, 92);
        if (jpg.byteLength === 0) throw new Error('输出 0 字节');
        return `${(jpg.byteLength / 1024).toFixed(1)}KB`;
      });

      // stage 13：内存审计（memoryReport）。
      await this.probeStep(12, '内存审计（memoryReport）', async () => {
        // v0.55.0 leftover / 项 4：TaskPool 版，不在 UI 线程等 g_mu。
        const mem = await memoryReportAsync();
        const total = mem.total_bytes ?? 0;
        if (total <= 0) throw new Error('total_bytes=0');
        return `${(total / 1024 / 1024).toFixed(1)}MB`;
      });

      // stage 14：关会话。
      await this.probeStep(13, '关会话（closeSession）', async () => {
        if (token.length === 0) throw new Error('无会话');
        await closeSession(token);
        token = '';
        return 'ok';
      });

      const passCount = this.probeOk.filter((ok: boolean) => ok).length;
      this.probeSummary = `${passCount}/14 PASS${passCount === 14 ? '' : '（FAIL 项见上）'}`;
      this.probeDone = true;
      try {
        const context = getContext(this) as common.UIAbilityContext;
        LogService.append(`${context.filesDir}/latent.log`, 'probe',
          `summary ${passCount}/14 PASS`);
      } catch (ignored) {
        // 日志失败不影响自检
      }
    } catch (error) {
      this.probeError = error instanceof Error ? error.message : `${error}`;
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
      this.probeRunning = false;
    }
  }

  @Builder
  probeBlock() {
    this.card('探针自检（stage 1–14）')
    Column() {
      Row({ space: SPACE.s }) {
        Button(this.probeRunning ? '自检运行中…' : '探针自检（stage 1–14）')
          .buttonStyle(ButtonStyleMode.NORMAL)
          .fontSize(TYPE.captionSize)
          .height(36)
          .backgroundColor(this.probeRunning ? DARK.bgRaised : DARK.accent)
          .fontColor(this.probeRunning ? DARK.textTertiary : DARK.onAccent)
          .enabled(!this.probeRunning && !this.busy)
          .layoutWeight(1)
          .responseRegion({ x: 0, y: -4, width: '100%', height: 44 })
          .onClick(() => {
            this.runProbeStages();
          })
      }
      .width('100%')
      if (this.probeSummary.length > 0) {
        Text(this.probeSummary)
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.captionSize)
          .fontColor(this.probeOk.filter((ok: boolean) => ok).length === 14 ?
            DARK.accentInk : DARK.warnText)
          .width('100%')
          .margin({ top: SPACE.s })
      }
      if (this.probeError.length > 0) {
        DiagReason({ text: `自检链路异常：${this.probeError}` })
      }
      if (this.probeDone || this.probeRunning) {
        ForEach(this.probeRows, (row: string, index: number) => {
          Row() {
            Text(`stage ${index + 1}`)
              .fontFamily(FONT_FAMILY)
              .fontSize(TYPE.microSize)
              .fontColor(DARK.textTertiary)
              .width(64)
            Text(row)
              .fontFamily(FONT_FAMILY)
              .fontSize(TYPE.microSize)
              .fontColor(row.startsWith('PASS') ? DARK.textPrimary : DARK.warnText)
              .layoutWeight(1)
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .width('100%')
          .padding({ top: 4, bottom: 4 })
        }, (row: string, index: number) => `${index}-${row.substring(0, 8)}`)
      } else {
        DiagReason({ text: '未运行：点上方按钮，按 stage 表逐项跑一遍引擎链路（替代探针 HAP 的应用内入口）。' })
      }
    }
    .width('100%')
    .padding(SPACE.s)
    .backgroundColor(DARK.bgRaised)
    .borderRadius(RADIUS.card)
  }

  private fileNameOf(uri: string): string {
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

  // -------------------------------------------------------------------------
  // UI
  // -------------------------------------------------------------------------

  @Builder
  card(title: string) {
    Text(title)
      .fontSize(TYPE.microSize)
      .fontColor(DARK.textTertiary)
      .letterSpacing(1.2)
      .width('100%')
      .margin({ top: SPACE.m, bottom: SPACE.s })
  }

  @Builder
  imgBlock() {
    this.card('图片')
    Column() {
      if (this.imgName.length === 0) {
        DiagReason({ text: this.emptyReason })
      } else {
        DiagRow({ label: '文件名', value: this.imgName })
        DiagRow({ label: '尺寸', value: this.imgSize.length > 0 ? this.imgSize : '未提供（解码失败，见下方原因）' })
        DiagRow({ label: '位深', value: this.imgDepth.length > 0 ? this.imgDepth : '未提供（解码失败）' })
        DiagRow({ label: '色彩空间', value: this.imgSpace.length > 0 ? this.imgSpace : '未提供（解码失败）' })
        DiagRow({ label: '文件大小', value: this.imgBytes.length > 0 ? this.imgBytes : '未提供（读不到文件大小）' })
        DiagRow({ label: '来源', value: this.imgSource })
        if (this.emptyReason.length > 0) {
          DiagReason({ text: this.emptyReason })
        }
      }
    }
    .width('100%')
    .padding(SPACE.s)
    .backgroundColor(DARK.bgRaised)
    .borderRadius(RADIUS.card)
  }

  @Builder
  sessionBlock() {
    this.card('会话')
    Column() {
      if (this.sesId.length === 0) {
        DiagReason({ text: this.renReason.length > 0 ? this.renReason :
          (this.emptyReason.length > 0 ? this.emptyReason : '无会话：选图后自动建立。') })
      } else {
        DiagRow({ label: '会话 id', value: this.sesId })
        DiagRow({ label: '画幅/片基/相纸', value: this.sesFormat })
        DiagRow({ label: '目标档位', value: this.sesTier })
        DiagRow({ label: '16bit 线性', value: this.sesLinear })
        DiagRow({ label: '建立耗时', value: this.sesOpenMs })
      }
    }
    .width('100%')
    .padding(SPACE.s)
    .backgroundColor(DARK.bgRaised)
    .borderRadius(RADIUS.card)
  }

  @Builder
  renderBlock() {
    this.card('渲染')
    Column() {
      if (this.renTotal.length === 0) {
        DiagReason({ text: this.busy ? (this.busyLabel.length > 0 ? this.busyLabel : '渲染中…') :
          (this.emptyReason.length > 0 ? this.emptyReason : '未渲染：选图后自动渲一帧。') })
      } else {
        DiagRow({ label: '总耗时', value: this.renTotal })
        DiagRow({ label: '阶段', value: this.renStages })
        DiagRow({ label: 'kernel 命中', value: this.renKernel })
        DiagRow({ label: '输出尺寸', value: this.renSize })
        Row() {
          Text('状态')
            .fontSize(TYPE.microSize)
            .fontColor(DARK.textTertiary)
            .width(96)
          Text(this.renStatus)
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.microSize)
            .fontColor(this.renStatusOk ? DARK.textPrimary : DARK.warnText)
            .layoutWeight(1)
            .maxLines(4)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
        .padding({ top: 6, bottom: 6 })
        if (this.renReason.length > 0) {
          DiagReason({ text: this.renReason })
        }
      }
    }
    .width('100%')
    .padding(SPACE.s)
    .backgroundColor(DARK.bgRaised)
    .borderRadius(RADIUS.card)
  }

  @Builder
  envBlock() {
    this.card('环境')
    Column() {
      DiagRow({ label: 'Vulkan 设备', value: this.envGpu })
      DiagRow({ label: '驱动版本', value: this.envDriver })
      DiagRow({ label: 'spv 数量', value: this.envSpv })
      DiagRow({ label: '引擎版本', value: this.envVersion })
      if (this.envReason.length > 0) {
        DiagReason({ text: this.envReason })
      }
    }
    .width('100%')
    .padding(SPACE.s)
    .backgroundColor(DARK.bgRaised)
    .borderRadius(RADIUS.card)
  }

  // 页面级转场：纯淡入淡出（审核禁位移切换），时长/曲线只在 components/motion.ets 一处。
  pageTransition() {
    PageTransitionEnter({ duration: 320, curve: pageCurve() }).opacity(0);
    PageTransitionExit({ duration: 320, curve: pageCurve() }).opacity(0);
  }

  build() {
    HdsNavigation() {
      Column() {
        Scroll() {
        Column() {
          Row({ space: SPACE.s }) {
            Button(this.busy ? this.busyLabel : '选择图片')
              .buttonStyle(ButtonStyleMode.NORMAL)
              .fontSize(TYPE.captionSize)
              .height(36)
              .backgroundColor(DARK.accent)
              .fontColor(DARK.onAccent)
              .enabled(!this.busy)
              .layoutWeight(1)
              .responseRegion({ x: 0, y: -4, width: '100%', height: 44 })
              .onClick(() => { this.pickPhoto(); })
            Button('选择文件')
              .buttonStyle(ButtonStyleMode.NORMAL)
              .fontSize(TYPE.captionSize)
              .height(36)
              .backgroundColor(DARK.bgRaised)
              .fontColor(DARK.accentInk)
              .enabled(!this.busy)
              .layoutWeight(1)
              .responseRegion({ x: 0, y: -4, width: '100%', height: 44 })
              .onClick(() => { this.pickFile(); })
            Button('内置样张')
              .buttonStyle(ButtonStyleMode.NORMAL)
              .fontSize(TYPE.captionSize)
              .height(36)
              .backgroundColor(DARK.bgRaised)
              .fontColor(DARK.accentInk)
              .enabled(!this.busy)
              .layoutWeight(1)
              .responseRegion({ x: 0, y: -4, width: '100%', height: 44 })
              .onClick(() => { this.pickSample(); })
          }
          .width('100%')
          .margin({ bottom: SPACE.s })
          Text('选一张图真跑一次渲染；「选择文件」可挑任意格式（含不支持的，用来复现失败原文）')
            .fontSize(TYPE.captionSize)
            .fontColor(DARK.textTertiary)
            .width('100%')

          this.imgBlock()
          this.sessionBlock()
          this.renderBlock()
          this.probeBlock()
          this.envBlock()

          this.card('引擎')
          DiagRow({
            label: '状态',
            value: statusNote(this.status === null, this.refreshing, this.failed,
              this.status?.ok === true, this.status?.stage ?? ''),
            warn: this.failed.length > 0
          })
          if (this.failed.length > 0) {
            DiagRow({ label: '异常', value: this.failed })
          }
          if (this.status?.error) {
            DiagRow({ label: '错误', value: this.status.error })
          }
          DiagRow({ label: '创建', value: this.status?.create_ms === undefined ? '—' :
            `${this.status.create_ms.toFixed(1)} ms` })
          DiagRow({ label: '预热', value: this.status?.warm_up_ms === undefined ? '—' :
            `${this.status.warm_up_ms.toFixed(1)} ms` })
          DiagRow({
            label: '内存',
            value: this.memFail.length > 0 ? `读取失败：${this.memFail}`
              : (this.memReason.length > 0 ? `未上报（${this.memReason}）`
                : (this.mem === null && this.refreshing ? '读取中…' : this.mb(this.mem?.total_bytes))),
            warn: this.memFail.length > 0
          })

          this.card('能力面（原始 JSON）')
          Text(this.capsJson())
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.microSize)
            .fontColor(DARK.textSecondary)
            .width('100%')
            .padding(SPACE.s)
            .backgroundColor(DARK.bgRaised)
            .borderRadius(RADIUS.card)

          if (this.copied.length > 0) {
            Text(this.copied)
              .fontSize(TYPE.microSize)
              .fontColor(DARK.accentInk)
              .width('100%')
              .margin({ top: SPACE.m })
          }
        }
        .width('100%')
        .padding({ left: SPACE.l, right: SPACE.l, bottom: 120 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      // 审核第 2 条：诊断日志滚到边界要有回弹反馈。
      .edgeEffect(EdgeEffect.Spring)
      .align(Alignment.Top)

      Row() {
        Button('复制全部')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.bodySize)
          .fontColor(DARK.onAccent)
          .backgroundColor(DARK.accent)
          .borderRadius(RADIUS.control)
          .height(METRICS.touchMin)
          .layoutWeight(1)
          .onClick(() => {
            this.copyAll();
          })
      }
        .width('100%')
        .padding({ left: SPACE.l, right: SPACE.l, top: SPACE.m, bottom: SPACE.l })
      }
      .width('100%')
      .height('100%')
      .padding({ top: glassBarInset() })
    }
    // v0.30.0：与设置页同一套玻璃顶栏（原来这页是自绘的「← 引擎诊断 / 刷新」行）。
    .mode(NavigationMode.Stack)
    .titleMode(HdsNavigationTitleMode.MINI)
    .hideBackButton(false)
    .titleBar(glassTitleBar('引擎诊断', '选图 → 图片/会话/渲染/环境', this.hasImmersive, this.titleMenu()))
    .ignoreLayoutSafeArea(GLASS_SAFE_AREA_TYPES, GLASS_SAFE_AREA_EDGES)
    // 挖孔兜底：整页下移「挖孔超出状态栏」那一段（保持左对齐）。
    .padding({ top: cutoutShift() })
    .backgroundColor(Color.Transparent)
    .width('100%')
    .height('100%')
  }
}
