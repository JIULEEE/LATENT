/**
 * 做什么：S6 设置内容（首页第二个 Tab / 编辑器 `⋯` 的压栈页共用）。
 *          渲染与导出开关、诊断（液态玻璃 + 两份日志）、版本号。
 * 依赖谁：services/engineService、services/debugService、model/frameStore、@kit.CoreFileKit。
 * 被谁用：MainPage 的第二个 Tab（内嵌）、pages/SettingsPage（压栈，`showHeader: false`）。
 */
import { common, bundleManager } from '@kit.AbilityKit';
import { promptAction, router } from '@kit.ArkUI';
import { HdsNavigation, HdsNavigationTitleMode } from '@kit.UIDesignKit';
import { DEFAULT_INPUT_SPACE, INPUT_SPACES, normalizeSpace, spaceLabel, spaceNote, SPACE_MISMATCH_HINT } from '../model/colorSpace';
import { ColorSpaceOption } from '../model/colorSpace';
import {
  loadAllow24mp,
  loadImmersiveFullscreen,
  loadImportOriginal,
  loadKeepExportCopy,
  loadShowStrip,
  saveAllow24mp,
  saveExperimentalUi,
  saveImmersiveFullscreen,
  saveInputSpace,
  saveKeepExportCopy,
  saveShowStrip
} from '../services/debugService';
import { formatBytes, quickReport } from '../services/storageService';
import { CARD_ON_EXPORT_KEY, loadCardOnExport, saveCardOnExport } from '../services/cardService';
import { loadLiveCards, saveLiveCards } from '../services/marketConfig';
// v0.49.x：导出水印（服务层早已存在，这里只补开关与文字入口）。
import {
  DEFAULT_WATERMARK,
  WatermarkOptions,
  loadWatermark,
  saveWatermark
} from '../services/watermark';
import { hapticBoundary, hapticTick, hapticsEnabled, initHaptics, setHapticsEnabled } from '../services/haptics';
import { pageCurve } from '../components/motion';
import { prefsTourStore, restartTourFlow } from '../services/tour';
import { filmPreviewService } from '../services/filmPreviewService';
import { editorVM } from '../viewmodels/EditorVM';
import { DARK, FONT_FAMILY, RADIUS, SPACE, TYPE } from '../theme/tokens';
import type { ImportLimit } from '../model/imageBudget';
import { loadImportLimit, saveImportLimit } from '../services/imageService';
import { cutoutShift, glassBarInset, GLASS_SAFE_AREA_EDGES, GLASS_SAFE_AREA_TYPES, glassTitleBar } from '../components/GlassTopBar';
import { EdgeFadeBottom } from '../components/EdgeFade';
import { GlassBottomTail } from '../components/GlassBottomTail';
import { ThemePicker } from '../components/ThemePicker';
import { applySystemBarsOf, IMMERSIVE_KEY } from '../services/systemBars';
// v0.56.1：加入 QQ 群反馈入口，拉起链（QQ 深链 → 浏览器回落）统一走全应用外链出口 services/openUrl。
import { joinQQGroup, QQ_GROUP_NUMBER } from '../services/openUrl';

/** 悬浮胶囊底栏的垂直避让（与 S2Editor 的 SCROLL_BOTTOM_PAD 一致）。 */

/**
 * 设置卡里的一行（v0.27.0 抽出来）。
 * 为什么用对象而不是七个位置参数：调用点要能只看一行就知道这行是什么样子，
 * 位置参数一多就会把「哪个是 aciton 哪个是 chevron」搞混。
 */
interface SettingsRowSpec {
  title: string;
  /** 副标题，空串 = 不显示。 */
  sub: string;
  /** 右侧值，空串 = 不显示。 */
  value: string;
  /** 右侧值用强调色（可清理大小 / 当前色域）。 */
  accent: boolean;
  /** 右侧箭头：能跳二级页或能触发动作的都画。 */
  chevron: boolean;
  /** 整行置灰（当前不可用，例如没有异常日志）。 */
  dim: boolean;
  action: () => void;
}

/**
 * 设置页所有列表行的统一高度（v0.41.0 打磨，单位 vp）。
 * 用户原话：「设置界面的每个列表的高度都不一致要保持一致，例如关于这个就矮，
 *   存储的与清理的高度也不很高，每一个要保持一致」。
 * 原状（dumpLayout 实测 1260x2844 屏）：行容器一律 149px ≈ 44vp，但「关于」「存储与清理」
 *   两张卡只有左右 padding、没有上下 padding，整块看起来矮一截；带副标题的 settingsRow 用
 *   constraintSize({minHeight:44}) 会随两行副标题长高，带开关 / 纯文字行却写死 .height(44)，
 *   分离线有的带 8vp 上下 margin、有的不带，于是「行 + 间距」观感高低不齐。
 * 定案（v0.42.0 修正）：全部行写死 48vp —— 实测最高的内容是「卡片实时预览」的两行副标题
 *   （标题 17.7vp + 2vp 间距 + 两行副标题 25.7vp = 45.4vp），48 留 2.6vp 呼吸即可；
 *   上一轮的 56vp 有 10.6vp 死白，用户反馈「太高」。卡片四边仍统一 16vp padding；
 *   分隔线统一不带 margin。dump 里所有行容器高度相等（48vp = 168px @3.5x）。
 * 不要改 METRICS.touchMin(44)：那是全 app 共用的触摸底线，动它会波及 About/Export/Onboarding。
 */
const SETTINGS_ROW_HEIGHT = 48;

// v0.46.1 审核合规（A3）：S6Settings 此前没挂 pageTransition，作为压栈页
// SettingsPage 的内容体直接以默认 0ms 瞬切出现，被判「转场 6 帧 / 48ms」。
// 挂上全应用统一的淡入淡出规格（220/250/300ms 分档 + 临界阻尼弹簧）。
// S6Settings 是 @ComponentV2、不是 @Entry，转场由宿主 SettingsPage 触发；
// 宿主 SettingsPage 已挂 pageTransition，这里补挂保证独立路由时也生效。
@ComponentV2
export struct S6Settings {
  /** 压栈页 SettingsPage 自带「← 设置」顶栏，这里关掉内部的标题行。 */
  @Param showHeader: boolean = true;
  /**
   * 玻璃条自带的返回键（R10）。
   * 为什么要有这个参数：同一条玻璃条在两个宿主里要求相反——MainPage 的 Tab 里是**一级页**，
   * 返回键必须藏（`false`）；SettingsPage 是路由压栈页，返回键是唯一的退出入口（`true`）。
   * 之前在页面里把 hideBackButton 写死成 true，逼得 SettingsPage 自己画了一条假玻璃顶栏。
   */
  @Param showBack: boolean = false;

  pageTransition() {
    PageTransitionEnter({ duration: 320, curve: pageCurve() }).opacity(0);
    PageTransitionExit({ duration: 320, curve: pageCurve() }).opacity(0);
  }
  /**
   * 「存储与清理」入口行的版本号（v0.15.3）：存储页清完会写 `AppStorage.storageRev`，
   * 宿主（MainPage / SettingsPage）在 onPageShow 读出来传进来，这里 @Monitor 重算数字。
   * 为什么不用 @StorageLink：V2 组件不支持它，@Param + 版本号是仓内已有的写法（S1Home.reloadToken）。
   */
  @Param storageRev: number = 0;
  /**
   * 设置页「新手教程」行：重置教程标记（宿主 MainPage 负责切回首页）。
   * 在压栈页 SettingsPage 里没人监听，就是一个空回调——本行仍会把标记清掉并在副标题提示。
   */
  @Event onRestartTour: () => void = () => {};
  @Local version: string = '1.0.0';
  /** 版本号 / 构建号：玻璃条显示前者，「关于」行右侧显示 `v版本 · 构建`（= bundleInfo 的两值）。 */
  @Local versionName: string = '';
  @Local buildNo: string = '';
  @Local allow24mp: boolean = false;
  /** 导出水印：开关与文字都落 services/watermark.ets 的 preferences（JPEG 导出时读取）。 */
  @Local watermarkOn: boolean = false;
  @Local watermarkText: string = DEFAULT_WATERMARK.text;
  private watermarkOptions: WatermarkOptions = DEFAULT_WATERMARK;
  @Local showStrip: boolean = false;
  @Local keepCopy: boolean = false;
  /**
   * 触感反馈总开关（默认开）。
   * 为什么直读 services/haptics 而不是 AppStorage：振动是同步调用，
   * 开关的真相只在那个模块的一个字段里（见 services/haptics.ets 文件头）。
   */
  @Local hapticsOn: boolean = true;
  /** 边界触感的闸门：Scroll 首帧也会回调 onReachStart，没滑过就不振。 */
  private scrolledSettings: boolean = false;
  /** FR-11「导出时生成参数卡」，默认关：关掉后导出不产生任何额外文件。 */
  @Local cardOnExport: boolean = false;
  /** 输入色彩空间：引擎按它解释像素值；只能手选，SDK 拿不到 ICC profile。 */
  @Local inputSpace: string = DEFAULT_INPUT_SPACE;
  /** 四选一选择器是否展开（v0.28.0：不再用「点一下切下一个」）。 */
  @Local spaceOpen: boolean = false;
  /** 本次进页面后切过档：行副标题改写成「返回编辑器将自动重建」，否则用户会以为「没反应」。 */
  @Local spaceChanged: boolean = false;
  /** 导入上限三档（v0.44.x G4）：省内存 12MP / 标准 24MP / 按原始尺寸（危险）。 */
  @Local importLimit: ImportLimit = 'standard';
  /** 「按原始尺寸」二次确认面板是否展开。 */
  @Local limitConfirmOpen: boolean = false;
  /** 待确认的档位：用户点「按原始尺寸」后先存这里，确认才落盘。 */
  @Local pendingLimit: ImportLimit = 'standard';
  /** 存储与清理入口行：可清理字节数（明细在二级页里逐项列出）。 */
  @Local storageBytes: number = 0;
  /**
   * 「胶片边框与日期背印」总开关（AppStorage 键名沿用 `experimentalUi`）：关着时**下发给引擎**的
   * 边框/背印一律关闭，配方本身不改，重新打开即恢复（model/frameParams#frameForEngine）。
   * 开关在「指南与显示偏好」卡里，不在关于页。
   */
  @Local experimentalUi: boolean = true;
  /** 「沉浸全屏」：打开后系统栏（状态栏 + 底部导航条）真的不画。默认关。 */
  @Local immersive: boolean = false;
  /** 卡片实时预览：关掉后编辑器卡片只用厂商素材图，不再为每支胶片渲一张（省电）。 */
  @Local liveCards: boolean = true;
  /** 引擎是否支持边框/背印：`editorVM()` boot 时按 capabilities.unsupported_features 写 AppStorage。 */
  @Local frameSupported: boolean = true;
  /** 本机是否有官方沉浸材质：决定玻璃条走系统材质还是纯透明底（与 S7Market 同款）。 */
  @Local hasImmersive: boolean = false;

  /**
   * 选中一个色域（v0.28.0）。
   * 为什么改成列表而不是「点一下切下一个」：四档循环要点三次才知道自己在哪档，还看不见另外两档。
   * 为什么要敲 `inputSpaceRev`：`input_color_space` 是 SHOOT 类参数，会话建好后改不动，
   * 编辑器监听这个版本号，发现与当前会话不同就自动重建（`EditorVM.syncInputSpace`）。
   */
  private chooseInputSpace(id: string): void {
    const next = normalizeSpace(id);
    this.spaceOpen = false;
    if (next === this.inputSpace) return;
    this.inputSpace = next;
    AppStorage.setOrCreate<string>('inputSpace', next);
    saveInputSpace(getContext(this) as common.UIAbilityContext, next);
    AppStorage.setOrCreate<number>('inputSpaceRev', (AppStorage.get<number>('inputSpaceRev') ?? 0) + 1);
    this.spaceChanged = true;
    // 设置页是从编辑器压栈进来的话，编辑器此刻可能还在（只是被盖住）：直接让它重建，
    // 不等 onPageShow——用户返回时看到的就是新色域渲染好的画面。
    editorVM().syncInputSpace();
  }

  aboutToAppear(): void {
    const context = getContext(this) as common.UIAbilityContext;
    console.info(`[MOTION] enter S6Settings t=${Date.now()}`);
    // 玻璃条的材质档位由 EntryAbility 探测后写进 AppStorage，构造本页时可能还没写，这里再取一次。
    this.hasImmersive = AppStorage.get<boolean>('hasImmersive') ?? false;
    // 触感：载入开关（preferences 读一次）并记录 context（写回用）。
    initHaptics(context);
    this.hapticsOn = hapticsEnabled();
    // AppStorage 只在进程内有效：首帧为空时从 preferences 捞，再回填给导出面板。
    const stored24mp = AppStorage.get<boolean>('allow24mp') ?? loadAllow24mp(context);
    AppStorage.setOrCreate<boolean>('allow24mp', stored24mp);
    const storedStrip = AppStorage.get<boolean>('showSplitStrip') ?? loadShowStrip(context);
    AppStorage.setOrCreate<boolean>('showSplitStrip', storedStrip);
    this.showStrip = storedStrip;
    editorVM().setAllow24mp(stored24mp);
    this.allow24mp = stored24mp;
    // 水印偏好只在导出时被 exportService 读取；这里载入一次供 UI 显示。
    this.watermarkOptions = loadWatermark(context);
    this.watermarkOn = this.watermarkOptions.enabled;
    this.watermarkText = this.watermarkOptions.text;
    const storedSpace = normalizeSpace(AppStorage.get<string>('inputSpace') ?? null);
    AppStorage.setOrCreate<string>('inputSpace', storedSpace);
    this.inputSpace = storedSpace;
    const storedCard = AppStorage.get<boolean>(CARD_ON_EXPORT_KEY) ?? loadCardOnExport(context);
    AppStorage.setOrCreate<boolean>(CARD_ON_EXPORT_KEY, storedCard);
    editorVM().setCardEnabled(storedCard);
    this.cardOnExport = storedCard;
    // 诊断行只读 AppStorage：键名与 EntryAbility 写入的一致。
    const storedCopy = AppStorage.get<boolean>('keepExportCopy') ?? loadKeepExportCopy(context);
    AppStorage.setOrCreate<boolean>('keepExportCopy', storedCopy);
    this.keepCopy = storedCopy;
    // v0.44.x：三档导入上限是唯一事实来源；老布尔键只在首次迁移时读一次。
    const legacyOriginal = AppStorage.get<boolean>('importOriginal') ?? loadImportOriginal(context);
    const storedLimit = loadImportLimit(context, legacyOriginal);
    AppStorage.setOrCreate<string>('importLimit', storedLimit);
    AppStorage.setOrCreate<boolean>('importOriginal', storedLimit !== 'memory');
    this.importLimit = storedLimit;
    // v0.48.0：「胶片边框与日期背印」默认开（是产品卖点）；用户手动关才落 preferences。
    this.experimentalUi = AppStorage.get<boolean>('experimentalUi') ?? true;
    // 「沉浸全屏」同理：EntryAbility 冷启动已回填，这里只在直接进入本页（热重启）时兜底读 preferences。
    this.immersive = AppStorage.get<boolean>(IMMERSIVE_KEY) ?? loadImmersiveFullscreen(context);
    AppStorage.setOrCreate<boolean>(IMMERSIVE_KEY, this.immersive);
    // 卡片实时预览：AppStorage 里先有值（编辑器 boot 时 warmUp 写的），没有就回落到 preferences。
    const storedLive = AppStorage.get<boolean>('liveCards') ?? loadLiveCards(context);
    AppStorage.setOrCreate<boolean>('liveCards', storedLive);
    this.liveCards = storedLive;
    this.frameSupported = AppStorage.get<boolean>('frameSupported') ?? true;
    this.refreshStorageEntry();
    try {
      const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      this.version = `${info.versionName} (${info.versionCode})`;
      this.versionName = info.versionName;
      this.buildNo = `${info.versionCode}`;
    } catch (error) {
      this.version = '1.0.0';
      this.versionName = '1.0.0';
      this.buildNo = '0';
    }
  }

  /** 从存储与清理页返回时重算入口行数字（宿主 onPageShow 改版本号，这里接住）。 */
  @Monitor('storageRev')
  onStorageRev(): void {
    this.refreshStorageEntry();
  }

  private setShowStrip(on: boolean): void {
    AppStorage.setOrCreate<boolean>('showSplitStrip', on);
    saveShowStrip(getContext(this) as common.UIAbilityContext, on);
    this.showStrip = on;
  }

  /** 卡片实时预览：
   *  只影响编辑器要不要为卡片再渲一张。落 preferences + AppStorage（S2Editor 直接读 `liveCards`）。 */
  private setLiveCards(on: boolean): void {
    saveLiveCards(getContext(this) as common.UIAbilityContext, on);
    // 关掉时把尚未开始的预览任务全部取消：否则编辑器里还会继续抢引擎渲卡片（v0.15.1）。
    if (!on) filmPreviewService.cancelPending();
    this.liveCards = on;
  }

  private setAllow24mp(enabled: boolean): void {
    // 真值同时落在 AppStorage（重启后仍在）与 VM（ExportPanel 直接读）。
    AppStorage.setOrCreate<boolean>('allow24mp', enabled);
    saveAllow24mp(getContext(this) as common.UIAbilityContext, enabled);
    editorVM().setAllow24mp(enabled);
    this.allow24mp = enabled;
  }

  private saveWatermarkPrefs(): void {
    const text = this.watermarkText.trim().length > 0
      ? this.watermarkText : DEFAULT_WATERMARK.text;
    saveWatermark(getContext(this) as common.UIAbilityContext, {
      enabled: this.watermarkOn,
      text: text,
      position: this.watermarkOptions.position,
      size: this.watermarkOptions.size,
      opacity: this.watermarkOptions.opacity
    });
  }

  private setWatermarkOn(enabled: boolean): void {
    this.watermarkOn = enabled;
    this.saveWatermarkPrefs();
  }

  private setWatermarkText(value: string): void {
    this.watermarkText = value;
    this.saveWatermarkPrefs();
  }

  /** 参数卡开关：同时写 AppStorage（进程内可观察）与 preferences（重启后恢复）。 */
  private setCardOnExport(enabled: boolean): void {
    AppStorage.setOrCreate<boolean>(CARD_ON_EXPORT_KEY, enabled);
    saveCardOnExport(getContext(this) as common.UIAbilityContext, enabled);
    editorVM().setCardEnabled(enabled);
    this.cardOnExport = enabled;
  }

  /**
   * 「沉浸全屏」热切换：三件事必须一起做 ——
   *   1. preferences 落盘（否则重启就丢）；
   *   2. AppStorage（`glassBarInset()` 读它算内容让位）；
   *   3. 窗口真隐藏/恢复系统栏（唯一改像素的那一步）。
   * 窗口调用失败（分屏/悬浮窗下系统静默失败）只打日志，不改开关状态 —— 用户下次冷启动还能看到真实影响。
   */
  private setImmersive(enabled: boolean): void {
    this.immersive = enabled;
    AppStorage.setOrCreate<boolean>(IMMERSIVE_KEY, enabled);
    saveImmersiveFullscreen(getContext(this) as common.UIAbilityContext, enabled);
    applySystemBarsOf(getContext(this) as common.UIAbilityContext, enabled);
  }

  /** 导出时额外留一份调试副本在应用内 staging；VM 每次导出现读 AppStorage，不用回填。 */
  private setKeepCopy(enabled: boolean): void {
    AppStorage.setOrCreate<boolean>('keepExportCopy', enabled);
    saveKeepExportCopy(getContext(this) as common.UIAbilityContext, enabled);
    this.keepCopy = enabled;
  }

  /** 导入上限：下一张导入生效（已导入的照片不会被重解码）。 */
  private setImportLimit(limit: ImportLimit): void {
    AppStorage.setOrCreate<string>('importLimit', limit);
    // 同步老键，给仍在读 importOriginal 的旧路径兜底（不重复开开关）。
    AppStorage.setOrCreate<boolean>('importOriginal', limit !== 'memory');
    saveImportLimit(getContext(this) as common.UIAbilityContext, limit);
    this.importLimit = limit;
  }

  /** 点「按原始尺寸」先弹二次确认；其它两档直接生效。 */
  private chooseImportLimit(limit: ImportLimit): void {
    if (limit === 'original' && this.importLimit !== 'original') {
      this.pendingLimit = limit;
      this.limitConfirmOpen = true;
      return;
    }
    this.setImportLimit(limit);
  }

  /**
   * 入口行的「可清理 X」：只算大小，不列明细（明细搬到存储与清理二级页）。
   * 为什么同步：只列缩略图/矩阵/副本/临时文件几个小目录，毫秒级；
   * 真正可能上百 MB 的 `projects/` 由二级页异步统计，本来也不算可清理。
   */
  private refreshStorageEntry(): void {
    this.storageBytes = quickReport(getContext(this) as common.UIAbilityContext).bytes;
  }

  /**
   * 设置行：全卡共用一套行样式（标题 + 可选副标题 + 可选右侧值 + 可选箭头）。
   * 为什么抽（v0.27.0 任务 3，用户原话「导出日志的按钮和引擎诊断要一样」）：
   * 之前「引擎诊断 / 样张矩阵 / 用内置样张」是描边透明按钮、「导出日志」是橙底实心按钮、
   * 「存储与清理 / 关于」是行式，同一张页里三种体例。现在全部走这一套，
   * 区别只剩「右侧值」和「右侧值用不用强调色」。
   */
  @Builder
  settingsRow(spec: SettingsRowSpec) {
    Row() {
      Column({ space: 2 }) {
        Text(spec.title)
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.bodySize)
          .fontColor(spec.dim ? DARK.textTertiary : DARK.textPrimary)
        if (spec.sub.length > 0) {
          Text(spec.sub)
            .fontSize(TYPE.microSize)
            .fontColor(DARK.textTertiary)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (spec.value.length > 0) {
        Text(spec.value)
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.bodySize)
          .fontColor(spec.accent ? DARK.accentInk : DARK.textTertiary)
      }

      if (spec.chevron) {
        // v0.46.1 审核合规：审核工具按控件的实际渲染框判定，chevron_right 字形本身宽
        // 只有 7vp（fontSize 15 时），直接写 <8vp 被驳回。外包 16×16vp 的居中容器，
        // 控件实测尺寸恒为 16×16vp；字号同步升到 16 使箭头视觉重量与 15fp 正文匹配。
        // 行高 SETTINGS_ROW_HEIGHT (48vp) 不变。
        Stack() {
          SymbolGlyph($r('sys.symbol.chevron_right'))
            .fontSize(16)
            .width(16)
            .height(16)
            .fontColor([DARK.textTertiary])
        }
        .width(16)
        .height(16)
        .alignContent(Alignment.Center)
        .margin({ left: SPACE.xs })
      }
    }
    .width('100%')
    .height(SETTINGS_ROW_HEIGHT)
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      spec.action();
    })
  }

  /**
   * 输入色彩空间四选一（v0.28.0）。
   * 为什么每行都带 note：四个名字对普通用户没有区分度，判断依据是「照片从哪来」。
   * 底部的提醒不是安全声明，而是这次用户看到「整幅偏红」后的根因说明。
   */
  @Builder
  spaceSheet() {
    Column({ space: SPACE.xs }) {
      Text('输入色彩空间')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.sectionSize)
        .fontColor(DARK.textPrimary)
        .width('100%')
        .padding({ left: SPACE.s, bottom: SPACE.s })

      ForEach(INPUT_SPACES, (option: ColorSpaceOption) => {
        Row() {
          Column({ space: 2 }) {
            Text(option.label)
              .fontFamily(FONT_FAMILY)
              .fontSize(TYPE.bodySize)
              .fontColor(DARK.textPrimary)
            Text(option.note)
              .fontFamily(FONT_FAMILY)
              .fontSize(TYPE.microSize)
              .fontColor(DARK.textTertiary)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          // 当前档打勾（原来是彩色文字值，用户反馈「不知道点了有没有生效」）。
          if (option.id === this.inputSpace) {
            Text('✓')
              .fontFamily(FONT_FAMILY)
              .fontSize(TYPE.bodySize)
              .fontColor(DARK.accentInk)
          }
        }
        .width('100%')
        .height(SETTINGS_ROW_HEIGHT)
        .padding({ left: SPACE.m, right: SPACE.m })
        .alignItems(VerticalAlign.Center)
        .onClick(() => {
          this.chooseInputSpace(option.id);
        })
      }, (option: ColorSpaceOption) => option.id)

      Text(SPACE_MISMATCH_HINT)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textTertiary)
        .width('100%')
        .padding({ left: SPACE.s, top: SPACE.s })
    }
    .width('100%')
    .padding({ left: SPACE.l, right: SPACE.l, top: SPACE.m, bottom: SPACE.l })
  }

  /** 三档上限的单选药丸；选中态用强调色实心，未选中留描边。 */
  @Builder
  limitOption(limit: ImportLimit, label: string, note: string) {
    Column({ space: 1 }) {
      Text(label)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(this.importLimit === limit ? DARK.onAccent : DARK.textPrimary)
      Text(note)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(this.importLimit === limit ? DARK.onAccent : DARK.textTertiary)
    }
    .layoutWeight(1)
    .height(52)
    .justifyContent(FlexAlign.Center)
    .backgroundColor(this.importLimit === limit ? DARK.accent : DARK.bgBase)
    .borderRadius(10)
    .border({
      width: 1,
      color: this.importLimit === limit ? DARK.accentInk : DARK.lineSubtle
    })
    .onClick(() => {
      this.chooseImportLimit(limit);
    })
  }

  /** 「按原始尺寸」的二次确认：写明风险，默认不替用户选危险档。 */
  @Builder
  importLimitConfirmSheet() {
    Column({ space: SPACE.m }) {
      Text('按原始尺寸导入？')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.sectionSize)
        .fontColor(DARK.textPrimary)
        .width('100%')
      Text('大图可能显影失败或变慢：超过约 24 MP 的帧在部分设备上会显存不足（DEVICE_LOST），' +
        '超过 14204×10652 或 45.4 MP 的图会被引擎直接拦下。')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.bodySize)
        .fontColor(DARK.textSecondary)
        .width('100%')
      Row({ space: SPACE.s }) {
        Button('取消')
          .layoutWeight(1)
          .height(44)
          .fontSize(TYPE.bodySize)
          .fontColor(DARK.textPrimary)
          .backgroundColor(DARK.bgBase)
          .onClick(() => {
            this.limitConfirmOpen = false;
          })
        Button('我了解风险，继续')
          .layoutWeight(1)
          .height(44)
          .fontSize(TYPE.bodySize)
          .fontColor(DARK.onAccent)
          .backgroundColor(DARK.accent)
          .onClick(() => {
            this.setImportLimit(this.pendingLimit);
            this.limitConfirmOpen = false;
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: SPACE.l, right: SPACE.l, top: SPACE.m, bottom: SPACE.l })
  }

  build() {
    // v0.27.0 起一级页按用户要求重排，当前卡片顺序：
    //   导入与显示 → 指南与显示偏好 → 导出 → 存储与清理 → 加入 QQ 群 → 关于。
    // 「高级与诊断」、文档与许可、致谢全部在「关于」二级页（pages/AboutDetailPage）；
    // 「胶片边框与日期背印」是观感开关，留在本页「指南与显示偏好」卡里。
    // 标题与版本号搬进液态玻璃条：官方沉浸材质只挂在 `HdsNavigation.titleBar` 上。
    //
    // ★ R10：外面这层 Stack 只为了摆底部滚动软边（components/EdgeFade.ets）。
    //   蒙层必须是滚动容器的**兄弟**，不能塞进 HdsNavigation 里 —— 沉浸材质要求「直接子节点
    //   就是滚动容器」（见 GlassTopBar 头注释）。HdsNavigation 的属性链一行没改。
    Stack() {
    HdsNavigation() {
      Scroll() {
        // 页面内容列：左右留白与底部胶囊让位都由它承担。
        Column() {
          Column() {
            Text('导入与显示')
              .fontSize(TYPE.microSize)
              .fontColor(DARK.textTertiary)
              .letterSpacing(1.2)
              .width('100%')
              .margin({ bottom: SPACE.s })

            Column({ space: SPACE.s }) {
              Column({ space: 2 }) {
                Text('导入上限')
                  .fontFamily(FONT_FAMILY)
                  .fontSize(TYPE.bodySize)
                  .fontColor(DARK.textPrimary)
                Text('省内存 12MP / 标准 24MP / 按原始尺寸（危险）')
                  .fontSize(TYPE.microSize)
                  .fontColor(DARK.textTertiary)
              }
              .alignItems(HorizontalAlign.Start)
              .width('100%')

              Row({ space: SPACE.s }) {
                this.limitOption('memory', '省内存', '12MP')
                this.limitOption('standard', '标准', '24MP')
                this.limitOption('original', '按原始尺寸', '危险')
              }
              .width('100%')
            }
            .width('100%')
            .padding({ top: SPACE.s, bottom: SPACE.s })
            .alignItems(HorizontalAlign.Start)
            .bindSheet(this.limitConfirmOpen, this.importLimitConfirmSheet(), {
              height: 320,
              dragBar: true,
              backgroundColor: DARK.bgSurface,
              onDisappear: () => {
                this.limitConfirmOpen = false;
              }
            })

            Row() {
              Column({ space: 2 }) {
                Text('卡片实时预览')
                  .fontFamily(FONT_FAMILY)
                  .fontSize(TYPE.bodySize)
                  .fontColor(DARK.textPrimary)
                Text('用当前照片渲染胶片/边框/相纸的缩略图；关掉只用素材图，省电')
                  .fontSize(TYPE.microSize)
                  .fontColor(DARK.textTertiary)
                  .maxLines(2)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Toggle({ type: ToggleType.Switch, isOn: this.liveCards })
              .selectedColor(DARK.accent)
              .switchPointColor(DARK.bgBase)
              .onChange((isOn: boolean) => {
                this.setLiveCards(isOn);
              })
            }
            .width('100%')
            .height(SETTINGS_ROW_HEIGHT)
            .alignItems(VerticalAlign.Center)

            Row() {
              Column({ space: 2 }) {
                Text('显示分屏缩略图带')
                  .fontFamily(FONT_FAMILY)
                  .fontSize(TYPE.bodySize)
                  .fontColor(DARK.textPrimary)
                Text('照片下方那条原图/成品小图；关掉画面更大')
                  .fontSize(TYPE.microSize)
                  .fontColor(DARK.textTertiary)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Toggle({ type: ToggleType.Switch, isOn: this.showStrip })
              .selectedColor(DARK.accent)
              .switchPointColor(DARK.bgBase)
              .onChange((isOn: boolean) => {
                this.setShowStrip(isOn);
              })
            }
            .width('100%')
            .height(SETTINGS_ROW_HEIGHT)
            .alignItems(VerticalAlign.Center)
          }
          .width('100%')
          .padding(SPACE.l)
          .backgroundColor(DARK.bgSurface)
          .borderRadius(RADIUS.card)
          .margin({ top: SPACE.m })

          // v0.30.0 用户原话：「把使用指南、编辑界面说明、输入色彩空间、胶片边框与日期背印移到外面来」。
          // 本卡都是「怎么看 / 怎么调」的用户向入口，原来夹在「关于」卡的版本号与诊断行之间，
          // 既翻不到也不该跟版本号同组。顺序按「刚上手 → 查参数 → 调色彩 → 调观感」排，
          // 后续追加的皮肤选择与新手教程也按这个口径放在本卡。
          Column() {
            Text('指南与显示偏好')
              .fontSize(TYPE.microSize)
              .fontColor(DARK.textTertiary)
              .letterSpacing(1.2)
              .width('100%')
              .margin({ bottom: SPACE.s })

            ThemePicker()
              .margin({ bottom: SPACE.s })

            this.settingsRow({
              title: '使用指南',
              sub: '四步上手：导入、选材、调整、导出',
              value: '',
              accent: false,
              chevron: true,
              dim: false,
              action: () => {
                router.pushUrl({ url: 'pages/OnboardingPage', params: { replay: true } });
              }
            })

            Divider().color(DARK.lineSubtle)

            // 交互式新手教程（v0.49.x）：与上面那份「概念说明」分工不同——
            // 这份是遮罩 + 高亮真实控件 + 下一步/跳过的引导，首次回到首页时自动出现；这一行让它从首页第一步重放。
            this.settingsRow({
              title: '新手教程',
              sub: '重置后回到首页，从第一步重新引导',
              value: '',
              accent: false,
              chevron: true,
              dim: false,
              action: () => {
                const context = getContext(this) as common.UIAbilityContext;
                // 清 seen + 重置跨页进度（中途退出过也能重放），再由宿主切回首页。
                restartTourFlow(prefsTourStore(context));
                this.onRestartTour();
                promptAction.showToast({ message: '已重置：新手教程从首页第一步重新开始', duration: 2200 });
              }
            })

            Divider().color(DARK.lineSubtle)

            this.settingsRow({
              title: '编辑界面说明',
              sub: '六个页签、每个滑杆分别是什么、怎么用',
              value: '',
              accent: false,
              chevron: true,
              dim: false,
              action: () => {
                router.pushUrl({ url: 'pages/EditorGuidePage' });
              }
            })

            Divider().color(DARK.lineSubtle)

            this.settingsRow({
              title: '输入色彩空间',
              // 切完要把「会重建」写出来：否则用户回到编辑器只看到闪一下，以为是「没反应」。
              sub: this.spaceChanged
                ? `已切换为 ${spaceLabel(this.inputSpace)}，返回编辑器将自动重建`
                : spaceNote(this.inputSpace),
              value: spaceLabel(this.inputSpace),
              accent: true,
              chevron: true,
              dim: false,
              action: () => {
                this.spaceOpen = true;
              }
            })

            Divider().color(DARK.lineSubtle)

            // 从「关于」卡搬出来（v0.30.0）：它是观感开关，不是版本信息。
            Row() {
              Column({ space: 2 }) {
                Text('胶片边框与日期背印')
                  .fontFamily(FONT_FAMILY)
                  .fontSize(TYPE.bodySize)
                  .fontColor(DARK.textPrimary)
                Text('默认开启；关闭后导出不带边框与日期背印')
                  .fontSize(TYPE.microSize)
                  .fontColor(DARK.textTertiary)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Toggle({ type: ToggleType.Switch, isOn: this.experimentalUi })
              .selectedColor(DARK.accent)
              .switchPointColor(DARK.bgBase)
              .onChange((isOn: boolean) => {
                this.experimentalUi = isOn;
                AppStorage.setOrCreate<boolean>('experimentalUi', isOn);
                saveExperimentalUi(getContext(this) as common.UIAbilityContext, isOn);
              })
            }
            .width('100%')
            .height(SETTINGS_ROW_HEIGHT)
            .alignItems(VerticalAlign.Center)

            if (!this.frameSupported) {
              Text('当前引擎未启用边框/背印')
                .fontSize(TYPE.microSize)
                .fontColor(DARK.textTertiary)
                .width('100%')
                .margin({ top: SPACE.s })
            }

            Divider().color(DARK.lineSubtle)

            // ★ v0.30.1：观感开关，默认关。打开后状态栏/导航条真隐藏（截图也不含状态栏）。
            Row() {
              Column({ space: 2 }) {
                Text('沉浸全屏')
                  .fontFamily(FONT_FAMILY)
                  .fontSize(TYPE.bodySize)
                  .fontColor(DARK.textPrimary)
                Text('隐藏状态栏与底部导航条；截屏不含状态栏')
                  .fontSize(TYPE.microSize)
                  .fontColor(DARK.textTertiary)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Toggle({ type: ToggleType.Switch, isOn: this.immersive })
              .selectedColor(DARK.accent)
              .switchPointColor(DARK.bgBase)
              .onChange((isOn: boolean) => {
                this.setImmersive(isOn);
              })
            }
            .width('100%')
            .height(SETTINGS_ROW_HEIGHT)
            .alignItems(VerticalAlign.Center)

            Divider().color(DARK.lineSubtle)

            // 触感反馈：与「沉浸全屏」同一张卡（都是「摸得到」的偏好），默认开。
            Row() {
              Column({ space: 2 }) {
                Text('触感反馈')
                  .fontFamily(FONT_FAMILY)
                  .fontSize(TYPE.bodySize)
                  .fontColor(DARK.textPrimary)
                Text('滑杆过档、切换页签、勾选与滑到边界时轻振一下')
                  .fontSize(TYPE.microSize)
                  .fontColor(DARK.textTertiary)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Toggle({ type: ToggleType.Switch, isOn: this.hapticsOn })
              .selectedColor(DARK.accent)
              .switchPointColor(DARK.bgBase)
              .onChange((isOn: boolean) => {
                this.hapticsOn = isOn;
                setHapticsEnabled(isOn);
                // 打开时当场振一下（确认真的有了）；关闭时 hapticTick 内部已因开关变 false 而静默。
                hapticTick();
              })
            }
            .width('100%')
            .height(SETTINGS_ROW_HEIGHT)
            .alignItems(VerticalAlign.Center)
          }
          .width('100%')
          .padding(SPACE.l)
          .backgroundColor(DARK.bgSurface)
          .borderRadius(RADIUS.card)
          .margin({ top: SPACE.m })

          Column() {
            Text('导出')
              .fontSize(TYPE.microSize)
              .fontColor(DARK.textTertiary)
              .letterSpacing(1.2)
              .width('100%')
              .margin({ bottom: SPACE.s })

            Row() {
              Column({ space: 2 }) {
                Text('允许高像素处理（24MP）')
                  .fontFamily(FONT_FAMILY)
                  .fontSize(TYPE.bodySize)
                  .fontColor(DARK.textPrimary)
                Text('更慢、更占内存；仅在需要大图导出时开启')
                  .fontSize(TYPE.microSize)
                  .fontColor(DARK.textTertiary)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Toggle({ type: ToggleType.Switch, isOn: this.allow24mp })
              .selectedColor(DARK.accent)
              .switchPointColor(DARK.bgBase)
              .onChange((isOn: boolean) => {
                this.setAllow24mp(isOn);
              })
            }
            .width('100%')
            .height(SETTINGS_ROW_HEIGHT)
            .alignItems(VerticalAlign.Center)

            Divider().color(DARK.lineSubtle)

            Row() {
              Column({ space: 2 }) {
                Text('导出水印')
                  .fontFamily(FONT_FAMILY)
                  .fontSize(TYPE.bodySize)
                  .fontColor(DARK.textPrimary)
                Text('仅 JPEG 生效；TIFF 由引擎写盘，不带水印')
                  .fontSize(TYPE.microSize)
                  .fontColor(DARK.textTertiary)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Toggle({ type: ToggleType.Switch, isOn: this.watermarkOn })
              .selectedColor(DARK.accent)
              .switchPointColor(DARK.bgBase)
              .onChange((isOn: boolean) => {
                this.setWatermarkOn(isOn);
              })
            }
            .width('100%')
            .height(SETTINGS_ROW_HEIGHT)
            .alignItems(VerticalAlign.Center)

            Divider().color(DARK.lineSubtle)

            Row({ space: SPACE.m }) {
              Column({ space: 2 }) {
                Text('水印文字')
                  .fontFamily(FONT_FAMILY)
                  .fontSize(TYPE.bodySize)
                  .fontColor(DARK.textPrimary)
                Text('默认「潜影」；只写进 JPEG')
                  .fontSize(TYPE.microSize)
                  .fontColor(DARK.textTertiary)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              TextInput({ text: this.watermarkText, placeholder: DEFAULT_WATERMARK.text })
                .fontFamily(FONT_FAMILY)
                .fontSize(TYPE.bodySize)
                .fontColor(DARK.textPrimary)
                .placeholderColor(DARK.textTertiary)
                .backgroundColor(DARK.bgBase)
                .borderRadius(RADIUS.control)
                .border({ width: 1, color: DARK.lineStrong })
                .height(40)
                .width(148)
                .maxLength(24)
                .onChange((value: string) => {
                  this.setWatermarkText(value);
                })
            }
            .width('100%')
            .height(SETTINGS_ROW_HEIGHT)
            .alignItems(VerticalAlign.Center)

            Divider().color(DARK.lineSubtle)

            Row() {
              Column({ space: 2 }) {
                Text('导出时生成参数卡')
                  .fontFamily(FONT_FAMILY)
                  .fontSize(TYPE.bodySize)
                  .fontColor(DARK.textPrimary)
                Text('导出同时把参数卡存到相册')
                  .fontSize(TYPE.microSize)
                  .fontColor(DARK.textTertiary)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Toggle({ type: ToggleType.Switch, isOn: this.cardOnExport })
              .selectedColor(DARK.accent)
              .switchPointColor(DARK.bgBase)
              .onChange((isOn: boolean) => {
                this.setCardOnExport(isOn);
              })
            }
            .width('100%')
            .height(SETTINGS_ROW_HEIGHT)
            .alignItems(VerticalAlign.Center)

            Divider().color(DARK.lineSubtle)

            Row() {
              Column({ space: 2 }) {
                Text('导出同时保留文件副本')
                  .fontFamily(FONT_FAMILY)
                  .fontSize(TYPE.bodySize)
                  .fontColor(DARK.textPrimary)
                Text('仅调试：除相册外再写一份到应用内 staging')
                  .fontSize(TYPE.microSize)
                  .fontColor(DARK.textTertiary)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Toggle({ type: ToggleType.Switch, isOn: this.keepCopy })
              .selectedColor(DARK.accent)
              .switchPointColor(DARK.bgBase)
              .onChange((isOn: boolean) => {
                this.setKeepCopy(isOn);
              })
            }
            .width('100%')
            .height(SETTINGS_ROW_HEIGHT)
            .alignItems(VerticalAlign.Center)
          }
          .width('100%')
          .padding(SPACE.l)
          .backgroundColor(DARK.bgSurface)
          .borderRadius(RADIUS.card)
          .margin({ top: SPACE.m })

          Column() {
            this.settingsRow({
              title: '存储与清理',
              sub: '缓存、临时文件与日志',
              value: this.storageBytes > 0 ? `可清理 ${formatBytes(this.storageBytes)}` : '已清理',
              accent: this.storageBytes > 0,
              chevron: true,
              dim: false,
              action: () => {
                router.pushUrl({ url: 'pages/S8Storage' });
              }
            })
          }
          .width('100%')
          .padding(SPACE.l)
          .backgroundColor(DARK.bgSurface)
          .borderRadius(RADIUS.card)
          .margin({ top: SPACE.m })

          // v0.56.1 用户原话：「在设置里面加一个加入qq群反馈问题吧，就是可以拉起qq，然后进入加群的界面」。
          // 单独一张卡、一级页一行；拉起链（QQ 深链 → 浏览器回落 → toast）收在 services/openUrl#joinQQGroup。
          // 复用 settingsRow：chevron 16×16 容器与 48vp 行高自动满足审核 §1.1/§1.2，冻结数值未动。
          Column() {
            this.settingsRow({
              title: '加入 QQ 群反馈',
              sub: `群号 ${QQ_GROUP_NUMBER} · 点击拉起 QQ 加入【潜影交流群】`,
              value: '',
              accent: false,
              chevron: true,
              dim: false,
              action: () => {
                joinQQGroup(getContext(this) as common.UIAbilityContext);
              }
            })
          }
          .width('100%')
          .padding(SPACE.l)
          .backgroundColor(DARK.bgSurface)
          .borderRadius(RADIUS.card)
          .margin({ top: SPACE.m })

          // v0.30.0 用户原话：「做一个关于的二级界面，点击关于下转到新的界面，然后把这些关于的
          // 功能全部放进去」。一级页只剩一行入口，右侧直接写出版本号+构建号（原来要点进去才看得到）。
          // 版本号 / 构建号 / 文档与许可 / 许可与致谢 / 高级与诊断全部搬进 pages/AboutDetailPage。
          Column() {
            this.settingsRow({
              title: '关于',
              sub: '版本、许可、致谢与诊断工具',
              value: `v${this.versionName} · ${this.buildNo}`,
              accent: false,
              chevron: true,
              dim: false,
              action: () => {
                router.pushUrl({ url: 'pages/AboutDetailPage' });
              }
            })
          }
          .width('100%')
          .padding(SPACE.l)
          .backgroundColor(DARK.bgSurface)
          .borderRadius(RADIUS.card)
          .margin({ top: SPACE.m })

          // v0.36.0 起「调试」组整组删除（原来组里只有一个仅调试的开关）：
          // 邀测/上架版本不暴露调试开关，自动化仍可用 EntryAbility 的 --ps mockRender true。

          // 与首页 / 市场共用同一条尾巴：最后一块卡片仍能滚到胶囊上方，
          // 尾巴本身占住胶囊下沿到屏底，滚到底时看到的是「潜影 · SPEKTRA FILM ENGINE」而不是死黑。
          GlassBottomTail()
        }
        .width('100%')
        .padding({
          left: SPACE.pageH,
          right: SPACE.pageH,
            // 玻璃条那一段的高度由页面自己让出来：交给系统算的话，条子换档时内容会跟着跳。
          top: this.showHeader ? glassBarInset() : 0,
            // 内嵌在 MainPage 的 Tab 里要给悬浮胶囊让位；压栈页（SettingsPage）没有胶囊。
          // 尾巴自带 108vp 让位（= 胶囊顶 −8vp 呼吸 + 胶囊 + 下沿），这里不再叠加 padding。
          bottom: 0
        })
        // 输入色彩空间的选择器：挂内容列上（与 S1Home 的「选胶片」同一种写法）。
        .bindSheet(this.spaceOpen, this.spaceSheet(), {
          height: 400,
          dragBar: true,
          backgroundColor: DARK.bgSurface,
          onDisappear: () => {
            this.spaceOpen = false;
          }
        })
      }
      .width('100%')
      .height('100%')
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .backgroundColor(DARK.bgBase)
      // 审核第 2 条：设置页滚到顶/底要有回弹反馈（与首页/市场一致）。
      .edgeEffect(EdgeEffect.Spring)
      .onScrollStart(() => {
        this.scrolledSettings = true;
      })
      .onReachStart(() => {
        if (this.scrolledSettings) hapticBoundary();
      })
      .onReachEnd(() => {
        if (this.scrolledSettings) hapticBoundary();
      })
    }
    .mode(NavigationMode.Stack)
    .titleMode(HdsNavigationTitleMode.MINI)
    // R10：Tab 里是一级页（藏返回键）；SettingsPage 压栈时要给返回入口（showBack）。
    .hideBackButton(!this.showBack)
    .titleBar(glassTitleBar('设置', 'v' + this.version, this.hasImmersive))
    // v0.27.0：同首页/市场，不再让 HDS 把状态栏高度算两遍（顶部那条空带）。
    .ignoreLayoutSafeArea(GLASS_SAFE_AREA_TYPES, GLASS_SAFE_AREA_EDGES)
    // 压栈页（SettingsPage）原先自带「← 设置」顶栏，R10 已删；这里只在宿主明确不要时藏。
    .hideTitleBar(!this.showHeader)
    // 内容从玻璃条底下穿过去（`glassTitleBar` 里没打开 enableComponentSafeArea）。
    .backgroundColor(Color.Transparent)
    .width('100%')
    .height('100%')

      // 底部滚动软边：卡片在窗口底边被硬切一半的那条边（R10）。
      EdgeFadeBottom()
    }
    .width('100%')
    .height('100%')
    // 挖孔兜底：整页下移「挖孔超出状态栏」那一段（保持左对齐）。
    .padding({ top: cutoutShift() })
    .backgroundColor(DARK.bgBase)
  }
}
