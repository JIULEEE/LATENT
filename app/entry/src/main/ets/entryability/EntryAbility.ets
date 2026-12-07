/**
 * 做什么：应用入口，加载 S0 启动页、探测 HDS 系统材质、输出 LATENT 前缀日志。
 * 依赖谁：@kit.AbilityKit、@kit.PerformanceAnalysisKit、@kit.ArkUI、@kit.UIDesignKit。
 * 被谁用：module.json5 的 EntryAbility。
 */
import { LogService } from '../services/logService';
import { AbilityConstant, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { hdsMaterial } from '@kit.UIDesignKit';
import { IncomingImage, parseIncoming } from '../services/intentService';
import { saveMockRender } from '../services/debugService';
import { hydrateSettingsToAppStorage } from '../services/settingsService';
import { applySystemBars, readCutoutInset } from '../services/systemBars';
import { APP_KEY } from '../model/appKeys';
// 皮肤：冷启动回填活色板（页面只读 tokens#DARK），窗口底色/系统栏跟随当前皮肤。
import { barContentColor, bootTheme } from '../services/themeApply';
import { currentThemeId, isDarkTheme } from '../theme/active';
import { DARK } from '../theme/tokens';

const DOMAIN = 0xD005;
const TAG = 'LatentM1';

/** uri 的 scheme（'file://' → 'file'）；没有 scheme 返回 '(none)'，这正是匹配失败的那种形态。 */
function uriScheme(uri: string): string {
  const idx = uri.indexOf('://');
  return idx > 0 ? uri.substring(0, idx) : '(none)';
}

/** 只要后缀，不要路径：诊断日志不能泄露用户照片目录。 */
function uriSuffix(uri: string): string {
  const dot = uri.lastIndexOf('.');
  if (dot < 0 || dot < uri.length - 8) {
    return '(none)';
  }
  return uri.substring(dot).toLowerCase();
}
// 为什么删掉 pendingImageTick：那是 v0.16 的唤醒信号，但首页真正监听的是 MainPage.onPageShow
// → homeToken → S1Home 的 @Monitor('reloadToken')；这个键从头到尾没人读，是死代码。

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, 'onCreate bundle=%{public}s', this.context.applicationInfo.name);
    // 判据只有这一个：getSystemMaterialTypes() 有没有内容。模拟器返回空数组（count=0），
    // 只能验证兜底模糊；真机才有沉浸材质。探测失败按“没有”处理，避免留一块压不暗的浅色板。
    let count = 0;
    // -1 = 探测失败（与「真机上确实 0 种」区分开），S6 诊断行据此显示「未知」。
    let types = -1;
    try {
      types = hdsMaterial.getSystemMaterialTypes().length;
      count = types;
    } catch (e) {
      types = -1;
      count = 0;
    }
    // 全站皮肤：先把上次选择写进活色板（页面只信任 tokens#DARK），再按深浅色档钉进程色档。
    // 顺序不能反：色档要读 bootTheme 之后的 currentThemeId()。
    bootTheme(this.context);
    try {
      this.context.getApplicationContext().setColorMode(
        isDarkTheme(currentThemeId()) ? ConfigurationConstant.ColorMode.COLOR_MODE_DARK
          : ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT);
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'setColorMode failed: %{public}s', JSON.stringify(e));
    }
    AppStorage.setOrCreate(APP_KEY.HAS_IMMERSIVE, count > 0);
    AppStorage.setOrCreate(APP_KEY.MATERIAL_TYPES, types);
    // 新增键必须在这里回填：页面只信任 AppStorage，重启后没人写就等于丢。
    AppStorage.setOrCreate<number>('marketRev', 0);
    AppStorage.setOrCreate<boolean>(APP_KEY.MARKET_PANEL_OPEN, false);
    // v0.15.3：存储页每次清完把 storageRev 推到 Date.now()，设置页入口行的数字
    // 靠它 @Monitor 重算（V2 组件不能用 @StorageLink 监听，只能走版本号）。
    AppStorage.setOrCreate<number>(APP_KEY.STORAGE_REV, 0);
    // v0.28.0：设置页每切一次输入色域把它 +1。`input_color_space` 是 SHOOT 类参数，
    // 会话建好之后 `spk_set_params` 改不动（引擎只在 open 时读），编辑器监听这个版本号
    // 自动重建会话——没有它，用户切完回到编辑器看到的还是旧色域渲染的画面。
    AppStorage.setOrCreate<number>(APP_KEY.INPUT_SPACE_REV, 0);
    // 避让区要等窗口起来才准：先给一个 36 vp 的兜底（绝大多数直板机状态栏高度），
    // onWindowStageCreate 里拿到真值后覆盖。
    AppStorage.setOrCreate<number>(APP_KEY.STATUS_BAR_VP, 36);
    hilog.info(DOMAIN, TAG, 'hds material types=%{public}d immersive=%{public}d',
      count, count > 0 ? 1 : 0);
    // 生产偏好统一回填到 AppStorage（实验性功能 / 输入色域 / 沉浸全屏 / 导入上限三档），
    // 必须在任何页面创建前完成；settingsService 不 import liblatent.so，保持冷启动轻量。
    hydrateSettingsToAppStorage(this.context);
    // 冷启动：只记下 uri，跳页等首页消费（窗口还没起来，这里 pushUrl 会丢）。
    this.applyDebugFlags(want);
    this.applyIncoming(want, false);
  }

  /**
   * 热启动：应用在后台时用户又从图库分享/文件管理器打开了一张图。
   * 这里只写 uri 到 AppStorage；唤醒走系统的 MainPage.onPageShow → homeToken →
   * S1Home.<@Monitor('reloadToken')>，不额外敲信号（那条信号以前是死代码）。
   */
  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, 'onNewWant action=%{public}s', want.action ?? '');
    this.applyIncoming(want, true);
  }

  /** 解析外部入口并落到 AppStorage；不是图片就不动任何键，按普通启动处理。 */
  /**
   * 仅自动化，无 UI 入口（v0.36.0 起设置页的「模拟渲染（仅调试）」开关已删除）。
   * `aa start ... --ps mockRender true` 可直接打开"模拟渲染"，免得在模拟器里找开关
   * （模拟器没有 Vulkan，没有 mock 就看不到任何画面）。
   * 只认布尔 true，且写在 preferences 里（键与旧设置页开关相同，故旧设备上的偏好仍然生效）。
   */
  private applyDebugFlags(want: Want): void {
    const raw = want.parameters?.['mockRender'];
    if (raw === true || raw === 'true' || raw === 1 || raw === '1') {
      saveMockRender(this.context, true);
      AppStorage.setOrCreate(APP_KEY.MOCK_RENDER, true);
      hilog.info(DOMAIN, TAG, 'mockRender enabled by want parameter');
    }
  }

  private applyIncoming(want: Want, warm: boolean): void {
    // 外部入口给的数据形态不可控（不同 App 的 uri / stream 参数差异很大）。
    // 这里绝不能抛：onCreate 里抛会让应用"启动即退出"，用户看到的就是闪退。
    let incoming: IncomingImage | null = null;
    try {
      incoming = parseIncoming(want);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'incoming parse failed: %{public}s', (err as Error).message ?? 'unknown');
      return;
    }
    if (incoming === null) {
      hilog.info(DOMAIN, TAG, 'incoming want carries no image');
      return;
    }
    AppStorage.setOrCreate(APP_KEY.PENDING_IMAGE_URI, incoming.uri);
    AppStorage.setOrCreate(APP_KEY.PENDING_IMAGE_SOURCE, incoming.source);
    // 不打印 uri：那是用户照片的路径。诊断只留「长什么样」——action/type/scheme/后缀，
    // 足够在没有设备时反推系统实际派发过来的 want 形态（v0.27.0 排「分享面板里没有本应用」用）。
    const scheme = uriScheme(incoming.uri);
    hilog.info(DOMAIN, TAG, 'incoming image source=%{public}s warm=%{public}d action=%{public}s type=%{public}s scheme=%{public}s suffix=%{public}s len=%{public}d',
      incoming.source, warm ? 1 : 0, want.action ?? '', want.type ?? '', scheme,
      uriSuffix(incoming.uri), incoming.uri.length);
    console.info(`[LATENT-WANT] source=${incoming.source} warm=${warm ? 1 : 0} ` +
      `action=${want.action ?? ''} type=${want.type ?? ''} scheme=${scheme} ` +
      `suffix=${uriSuffix(incoming.uri)} len=${incoming.uri.length}`);
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    this.updateAvoidArea(windowStage);
    // 转屏/手势条显隐都会改避让区：胶囊下沿跟着重算。
    try {
      windowStage.getMainWindowSync().on('avoidAreaChange', () => {
        this.updateAvoidArea(windowStage);
      });
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'avoidAreaChange hook failed: %{public}s', JSON.stringify(e));
    }
    windowStage.loadContent('pages/S0Splash', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, TAG, 'loadContent failed: %{public}s', JSON.stringify(err));
      } else {
        hilog.info(DOMAIN, TAG, 'S0Splash loaded');
        try {
          windowStage.getMainWindowSync().setWindowLayoutFullScreen(true).catch((error: Error) => {
            hilog.warn(DOMAIN, TAG, 'layout fullscreen unavailable: %{public}s', error.message);
          });
          hilog.info(DOMAIN, TAG, 'setWindowLayoutFullScreen(true) requested (after loadContent)');
        } catch (e) {
          hilog.warn(DOMAIN, TAG, 'layout fullscreen not ready: %{public}s', JSON.stringify(e));
        }
        // 系统默认窗口底是白的：不改成暗色，胶囊兜底模糊会从底部安全区吸到白，
        // 在模拟器上表现为胶囊周围一圈发灰的浅色带。★ 只能等 loadContent 之后调。
        this.paintWindowBase(windowStage);
        // 冷启动回填：上次开着「沉浸全屏」就在这里把栏藏掉（窗口已就绪，分屏等异常下静默失败）。
        const immersive = AppStorage.get<boolean>(APP_KEY.IMMERSIVE_FULLSCREEN) ?? false;
        hilog.info(DOMAIN, TAG, 'cold start immersive=%{public}d → applySystemBars', immersive ? 1 : 0);
        try {
          applySystemBars(windowStage.getMainWindowSync(), immersive);
        } catch (e) {
          hilog.warn(DOMAIN, TAG, 'applySystemBars at cold start failed: %{public}s', JSON.stringify(e));
        }
      }
    });
  }

  /** 进后台：日志缓冲进后台前写盘（后台随时可能被系统回收）。 */
  onBackground(): void {
    // v0.54.0：日志缓冲进后台前写盘（后台随时可能被系统回收）。
    LogService.flushAll();
  }

  /** 暗底 App 必须自己改窗口底色，否则底部手势条区域与回弹都会露白。颜色跟随当前皮肤。 */
  private paintWindowBase(windowStage: window.WindowStage): void {
    try {
      const mainWindow = windowStage.getMainWindowSync();
      const contentColor = barContentColor();
      mainWindow.setWindowBackgroundColor(DARK.bgBase);
      mainWindow.setWindowSystemBarProperties({
        statusBarColor: DARK.bgBase,
        navigationBarColor: DARK.bgBase,
        statusBarContentColor: contentColor,
        navigationBarContentColor: contentColor
      }).catch((error: Error) => {
        hilog.warn(DOMAIN, TAG, 'system bar colors unavailable: %{public}s', error.message);
      });
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'window background unavailable: %{public}s', JSON.stringify(e));
    }
  }

  /** 底部安全区（vp）：`barBottomMargin` 必须加上它，否则胶囊压在手势条上。 */
  private updateAvoidArea(windowStage: window.WindowStage): void {
    try {
      const mainWindow = windowStage.getMainWindowSync();
      const area = mainWindow.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      const bottomVp = mainWindow.getUIContext().px2vp(area.bottomRect.height);
      AppStorage.setOrCreate(APP_KEY.SAFE_BOTTOM_VP, bottomVp);
      // 状态栏（topRect）同样换算成 vp：玻璃顶栏的留白 = 状态栏 + 56，
      // 写死 92 在刘海/挖孔机上会压内容（v0.15.1 修）。
      const topVp = mainWindow.getUIContext().px2vp(area.topRect.height);
      AppStorage.setOrCreate(APP_KEY.STATUS_BAR_VP, topVp);
      // ★ 挖孔在 `TYPE_CUTOUT`，不在 `TYPE_SYSTEM`：隐藏状态栏后 topRect 归零而挖孔仍在，
      //   必须单独发布（`glassBarInset()` / 自绘标题页都读它）。
      readCutoutInset(mainWindow);
      // 取证用：栏显隐前后各看一次，判断「隐藏栏后 topRect 是否真归零」（调研报告 §7 #1）。
      // v0.30.2：改成整数 px/vp 双打（`%{public}s` + toFixed 在这台机器的 hilog 上被打成 `}f`，取不到数）。
      hilog.info(DOMAIN, TAG, 'avoid area topPx=%{public}d topVp=%{public}d bottomVp=%{public}d densityX1000=%{public}d',
        area.topRect.height, Math.round(topVp), Math.round(bottomVp),
        mainWindow.getUIContext().vp2px(1000));
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'avoid area not ready: %{public}s', JSON.stringify(e));
      AppStorage.setOrCreate(APP_KEY.SAFE_BOTTOM_VP, 0);
      // 拿不到避让区就别把顶栏留白归零：退回 36 vp（≈ 状态栏），宁可多留一点。
      AppStorage.setOrCreate(APP_KEY.STATUS_BAR_VP, 36);
      // 挖孔同理：读不到时保持 0（`max(statusBar, cutout)` 仍有 36vp 的状态栏兜底）。
      AppStorage.setOrCreate(APP_KEY.CUTOUT_TOP_VP, 0);
      AppStorage.setOrCreate(APP_KEY.CUTOUT_LEFT_VP, 0);
    }
  }
}
