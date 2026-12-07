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
import { engineStatusAsync, memoryReportAsync } from '../services/engineService';
import { ensureResourcesAsync } from '../services/resourceService';
import { disposePrepared, PreparedImage } from '../services/imageService';
import {
  capsField, decodeSampleForDiagnostics, decodeUriForDiagnostics, DEFAULT_INPUT_SPACE, DiagImageDecodedInfo,
  DiagImageMeta, DiagPipelineSink, DiagRenderInfo, DiagSessionInfo, executeDiagnosticPipeline, executeProbeStages,
  executeProbeStep, fileNameOf, formatDiagError, ProbeStageSink
} from '../services/diagnosticsRunner';
import { InitReport, MemoryReport } from '../model/types';
import { DARK, FONT_FAMILY, METRICS, RADIUS, SPACE, TYPE } from '../theme/tokens';
import { pageCurve } from '../components/motion';
import { probeSection } from '../model/probeText';
import { ownRefresh, spvCountNote, statusNote, withTimeout } from '../model/asyncGuard';
import { APP_KEY } from '../model/appKeys';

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

/**
 * v0.55.0 诊断页「永远读取中」防御：每一步异步都配一次性超时。
 * 正常路径 10ms 内全部 settle（真机实测），这些值只兜「某一步不返回」。
 */
const DIAG_STATUS_TIMEOUT_MS = 3000;
const DIAG_MEM_TIMEOUT_MS = 3000;
const DIAG_SPV_TIMEOUT_MS = 8000;
const DIAG_LIST_TIMEOUT_MS = 3000;
const TAG = 'diag';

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
    this.hasImmersive = (AppStorage.get<number>(APP_KEY.MATERIAL_TYPES) ?? -1) > 0;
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
    const gpu = capsField(text, 'gpu');
    const available = capsField(text, 'gpu_available');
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
    const version = capsField(text, 'version');
    const core = capsField(text, 'render_core');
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

  private applyImageMeta(meta: DiagImageMeta): void {
    this.imgName = meta.imgName;
    this.imgSource = meta.imgSource;
    this.imgBytes = meta.imgBytes;
    this.imgDecode = meta.imgDecode;
  }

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
      const context = getContext(this) as common.UIAbilityContext;
      const decoded = await decodeUriForDiagnostics(context, uri, source, (meta: DiagImageMeta): void => {
        this.applyImageMeta(meta);
      });
      prepared = decoded.prepared;
      await this.runPipeline(prepared, decoded.rawW, decoded.rawH, decoded.mime);
      prepared = null;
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
      this.renReason = `这个文件没能解码/进入渲染：${formatDiagError(error)}`;
      this.emptyReason = `这个文件没能解码/进入渲染：${formatDiagError(error)}`;
      if (this.imgName.length === 0) this.imgName = fileNameOf(uri);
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
      const decoded = await decodeSampleForDiagnostics(context, (meta: DiagImageMeta): void => {
        this.applyImageMeta(meta);
      });
      prepared = decoded.prepared;
      await this.runPipeline(prepared, decoded.rawW, decoded.rawH, decoded.mime);
      prepared = null;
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
      this.renReason = `内置样张解码失败：${formatDiagError(error)}`;
      this.emptyReason = `内置样张解码失败：${formatDiagError(error)}`;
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
   * 四块填数的唯一路径：委托 `services/diagnosticsRunner.ets#executeDiagnosticPipeline`。
   * 任何一步失败都写 `renReason`/`emptyReason`（红字），不抛给上层。
   */
  private async runPipeline(prepared: PreparedImage, rawW: number, rawH: number,
    mime: string): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    const inputSpace = AppStorage.get<string>(APP_KEY.INPUT_SPACE) ?? DEFAULT_INPUT_SPACE;
    const sink: DiagPipelineSink = {
      onBusyLabel: (label: string): void => {
        this.busyLabel = label;
      },
      onImageDecoded: (info: DiagImageDecodedInfo): void => {
        this.imgName = info.imgName;
        this.imgSize = info.imgSize;
        this.imgDepth = info.imgDepth;
        this.imgSpace = info.imgSpace;
      },
      onEnvReason: (reason: string): void => {
        this.envReason = reason;
      },
      onInitResult: (init: InitReport, capsText: string): void => {
        this.initReport = init;
        this.status = init;
        this.capsText = capsText;
        this.fillEnv();
      },
      onInitFailed: (init: InitReport): void => {
        this.renStatusOk = false;
        this.renStatus = '未提供（init 失败，没有会话）';
        this.renReason = `引擎 init ${init.stage ?? '?'} 失败：${init.error ?? 'failed'}，本机无法渲染。`;
        this.renTotal = '未提供（没有会话）';
        this.renStages = '未提供（没有会话）';
        this.renKernel = '未提供（没有会话）';
        this.renSize = '—';
        this.memReason = '引擎未上报（init 失败，没有渲染，无内存快照）';
        this.emptyReason = '';
      },
      onSessionFailed: (stage: string, error: string): void => {
        this.renStatusOk = false;
        this.renStatus = '未提供（会话没开）';
        this.renReason = `建立会话失败：${error}（stage=${stage}）`;
        this.renTotal = '未提供（会话没开）';
        this.renStages = '未提供（会话没开）';
        this.renKernel = '未提供（会话没开）';
        this.renSize = '—';
        this.memReason = '引擎未上报（会话没开，无渲染内存快照）';
      },
      onSessionOpened: (info: DiagSessionInfo): void => {
        this.sesId = info.sesId;
        this.sesFormat = info.sesFormat;
        this.sesTier = info.sesTier;
        this.sesLinear = info.sesLinear;
        this.sesOpenMs = info.sesOpenMs;
      },
      onRenderResult: (info: DiagRenderInfo): void => {
        this.renTotal = info.renTotal;
        this.renStages = info.renStages;
        this.renKernel = info.renKernel;
        this.renSize = info.renSize;
        this.renStatus = info.renStatus;
        this.renStatusOk = info.renStatusOk;
        this.renReason = info.renReason;
        if (info.capsText.length > 0) this.capsText = info.capsText;
        if (info.clearEmptyReason) this.emptyReason = '';
        this.memCaptured = info.memCaptured;
        this.memReason = info.memReason;
        if (info.mem !== null) this.mem = info.mem;
      },
      onPipelineError: (message: string): void => {
        this.renStatusOk = false;
        this.renStatus = '未提供（异常）';
        this.renReason = `渲染链路异常：${message}`;
        this.memReason = '引擎未上报（链路异常，无渲染内存快照）';
      }
    };
    const elapsedMs = await executeDiagnosticPipeline(
      context, inputSpace, prepared, rawW, rawH, mime, this.imgDecode, this.imgName, sink
    );
    await this.refresh();
    console.info(`${TAG} afterRefresh statusOk=${this.status === null ? 'null' : `${this.status.ok}`} initReport=${this.initReport === null ? 'null' : 'set'} envGpu=${this.envGpu}`);
    this.copied = `诊断完成 · ${elapsedMs} ms`;
  }

  // -------------------------------------------------------------------------
  // 探针自检（薄委托 → services/diagnosticsRunner.ets）
  // -------------------------------------------------------------------------

  /** 单步探针委托（保留签名供 FR-162 引用）。 */
  private async probeStep(index: number, name: string,
    body: () => Promise<string>): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    await executeProbeStep(context, index, name, body, (i: number, ok: boolean, row: string): void => {
      this.probeRows[i] = row;
      this.probeOk[i] = ok;
    });
  }

  private async runProbeStages(): Promise<void> {
    if (this.probeRunning || this.busy) return;
    this.probeRunning = true;
    this.probeDone = false;
    this.probeError = '';
    this.probeSummary = '';
    this.probeRows = new Array(14).fill('… 运行中');
    this.probeOk = new Array(14).fill(false);
    try {
      const context = getContext(this) as common.UIAbilityContext;
      const inputSpace = AppStorage.get<string>(APP_KEY.INPUT_SPACE) ?? DEFAULT_INPUT_SPACE;
      const sink: ProbeStageSink = {
        onStep: (index: number, ok: boolean, row: string): void => {
          this.probeRows[index] = row;
          this.probeOk[index] = ok;
        },
        onSummary: (summary: string, _passCount: number): void => {
          this.probeSummary = summary;
          this.probeDone = true;
        },
        onError: (message: string): void => {
          this.probeError = message;
        }
      };
      await executeProbeStages(context, inputSpace, sink);
    } finally {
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
