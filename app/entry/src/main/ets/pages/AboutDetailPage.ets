/**
 * 做什么：设置 →「关于」二级页（v0.30.0 新建）。把原来挤在设置一级页「关于」卡里的
 *         信息收进来：字标、版本号、文档与许可入口、开源许可与上游致谢，以及「高级与诊断」
 *         那一组（只读事实 + 引擎诊断 / 样张矩阵 / 两份日志 / 内置样张联调入口）。
 *         ★ v0.30.6（用户 m13637）：官网与源码仓库两行删除（「官网链接删了不会有」、
 *         「可以开源但不想把链接放进 App」）。许可证与致谢是法律要求，一律保留。
 *         ★ v0.39.x（用户 m15026）：「这些文字都删了吧」—— 「应用」卡只剩版本一行（渲染 /
 *         胶片两行删除），「高级与诊断」里的构建号 / 包名 / 位深 / 材质四行调试信息删除。
 * 依赖谁：@kit.AbilityKit（bundleManager）、@kit.ArkUI（router）、services/logExportService、
 *         services/openUrl（隐私政策外链）、components/GlassTopBar、theme/tokens、components/motion。
 * 被谁用：S6Settings 一级页的「关于」行（router.pushUrl）。
 *
 * ★ 为什么拆成二级页（用户原话）：「做一个关于的二级界面，点击关于下转到新的界面，
 *   然后把这些关于的功能全部放进去」。一级页原来那张关于卡有 11 项，把「使用指南 /
 *   编辑界面说明 / 输入色彩空间 / 胶片边框」这些常用的挤在中间，找不到。
 * ★ 为什么这一页只放信息、链接与动作，不放开关：开关（模拟渲染）留在一级页的「调试」组，
 *   这样「关于」永远是「只读 + 能跳走」的页面，不会因为藏了某个开关而让人翻不到
 *   （v0.27.0 把开关收进关于后用户找不到，就是这次的起因）。
 * ★ 顶栏与设置页同一套：HdsNavigation + glassTitleBar + glassBarInset()。
 *   自绘标题行在沉浸材质下做不出磨砂，还会把内容顶下去一大截（v0.29.x 的失败态）。
 */
import { bundleManager, common } from '@kit.AbilityKit';
import { router } from '@kit.ArkUI';
import { HdsNavigation, HdsNavigationTitleMode } from '@kit.UIDesignKit';
import { cutoutShift, glassBarInset, GLASS_SAFE_AREA_EDGES, GLASS_SAFE_AREA_TYPES, glassTitleBar } from '../components/GlassTopBar';
import { pageCurve } from '../components/motion';
import { findCrashLog, saveCrashLog, saveEngineLog } from '../services/logExportService';
import { stageBundledSample } from '../services/bundledSample';
import { openUrl } from '../services/openUrl';
import { PRIVACY_URL } from '../services/privacyService';
import { DARK, FONT_FAMILY, METRICS, RADIUS, SPACE, TYPE } from '../theme/tokens';
import { APP_KEY } from '../model/appKeys';

/** 上游署名：许可要求保留，与 AboutPage 同一口径（那边是全文，这边是摘要）。 */
const LICENSE_LINES: string[] = [
  '潜影与其引擎以 GPL-3.0-or-later 发布，源码随包提供。',
  '胶片与相纸的测量数据（profiles / LUT）来自上游 spektrafilm，按 CC BY-SA 4.0 使用；照片成片不受该许可约束。',
  'Nimbus Sans / Nimbus Mono PS（URW base35）· AGPL-3.0'
];

/**
 * 开源组件登记（FR-20b §6 合规项）：每行一个「组件 · 许可 · 来源」，后两行是分发方式说明。
 *
 * ★ 为什么 LibRaw 单独占三行：LGPL-2.1 §6 要求使用者**知悉**这层使用关系并能替换该库，
 *   只写一句「包含 LibRaw」不够——必须写清它是以独立 `libraw.so` 动态分发的。
 * ★ 逐条对应 `设计文档` §1/§3，两边不许只改一边。
 */
const OPEN_SOURCE_LINES: string[] = [
  'LibRaw 0.22.2 · LGPL-2.1 · github.com/LibRaw/LibRaw',
  '  以独立动态库 `libraw.so` 分发（arm64-v8a），未静态链接、未修改源码；',
  '  按 LGPL-2.1 §6，可用自建的 LibRaw 替换该 .so 后重新打包运行（源码随包提供）。',
  'volk · MIT · github.com/zeux/volk',
  'stb_image_write / stb_truetype · MIT / Public Domain · github.com/nothings/stb',
  'Nimbus Sans / Nimbus Mono PS（URW base35）· AGPL-3.0 · urw-base35-fonts',
  'spektrafilm 胶片/相纸数据 · CC BY-SA 4.0 · github.com/andreavolpato/spektrafilm',
  'libc++_shared.so · Apache-2.0 with LLVM exceptions · HarmonyOS NDK',
  '除 LibRaw 外，以上代码组件静态链入 `liblatent.so`，源码与补丁随包提供。'
];

/**
 * 一行只读信息 / 跳转项。
 * 为什么不用 S6Settings 里的 `settingsRow`：那是页面内的 @Builder，跨文件拿不到；
 * 这里只有 6 个字段，复制一份比为了复用去改设置页的 11 个调用点更稳。
 */
interface AboutRowSpec {
  title: string;
  sub: string;
  value: string;
  accent: boolean;
  chevron: boolean;
  dim: boolean;
  action: () => void;
}

@Entry
@ComponentV2
struct AboutDetailPage {
  @Local versionName: string = '';
  @Local hasImmersive: boolean = false;
  @Local crashLogPath: string = '';
  /** 日志导出的结果行（原来挂在设置页底部）。 */
  @Local exportState: string = '';

  aboutToAppear(): void {
    this.hasImmersive = AppStorage.get<boolean>(APP_KEY.HAS_IMMERSIVE) ?? false;
    this.crashLogPath = findCrashLog((getContext(this) as common.UIAbilityContext).filesDir);
    try {
      const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      this.versionName = info.versionName;
    } catch (error) {
      this.versionName = '0.0.0';
    }
  }

  /**
   * 隐私政策：与 AGC 上架表单/隐私托管指向**同一个** `PRIVACY_URL`，正文由浏览器打开
   * （本应用无 INTERNET 权限，不做内嵌）。失败由 `openUrl` toast，不允许静默无反应。
   */
  private openPrivacyPolicy(): void {
    openUrl(getContext(this) as common.UIAbilityContext, PRIVACY_URL);
  }

  private async exportLog(): Promise<void> {
    this.exportState = '导出中…';
    this.exportState = await saveEngineLog(getContext(this) as common.UIAbilityContext);
  }

  private async exportCrash(): Promise<void> {
    if (this.crashLogPath.length === 0) {
      this.exportState = '没有异常日志';
      return;
    }
    this.exportState = '导出中…';
    this.exportState = await saveCrashLog(getContext(this) as common.UIAbilityContext, this.crashLogPath);
  }

  /**
   * 把 rawfile 里的样张（CC0，`sample/default_scene.jpg`）落到 filesDir，再把 uri 塞进外部入口队列。
   * 为什么绕这一圈：相册选择器是系统窗口，自动化下点不到「完成」；
   * 这条路径顺带把「外部图片进入应用」的整条链路跑了一遍。
   * 本页永远是压栈页（从设置进来），所以直接 back() 回设置即可。
   */
  private openBundledSample(): void {
    const context = getContext(this) as common.UIAbilityContext;
    // 落盘 + 登记待处理图片共用 services/bundledSample，首页空态与编辑器失败态走同一份。
    stageBundledSample(context, 'qa-sample.jpg');
    router.back();
  }

  // -------------------------------------------------------------------------
  // 渲染
  // -------------------------------------------------------------------------

  /** 卡片小标题：与设置页同字号/同字距（一页里只有一种节标题体例）。 */
  @Builder
  section(title: string) {
    Text(title)
      .fontSize(TYPE.microSize)
      .fontColor(DARK.textTertiary)
      .letterSpacing(1.2)
      .width('100%')
      .margin({ bottom: SPACE.s })
  }

  @Builder
  row(spec: AboutRowSpec) {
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
        // v0.46.1 审核合规：同 S6Settings，chevron 字形宽 7vp < 8vp，外包 16×16vp 容器。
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
    .constraintSize({ minHeight: METRICS.touchMin })
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      spec.action();
    })
  }

  /** 只读一行：左标签右值，不画箭头（视觉上与可跳转行区分开）。 */
  @Builder
  fact(label: string, value: string) {
    Row({ space: SPACE.m }) {
      Text(label)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.captionSize)
        .fontColor(DARK.textSecondary)
      Blank()
      Text(value)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.captionSize)
        .fontColor(DARK.textPrimary)
        .textAlign(TextAlign.End)
    }
    .width('100%')
    .constraintSize({ minHeight: 32 })
    .alignItems(VerticalAlign.Center)
  }

  pageTransition() {
    PageTransitionEnter({ duration: 320, curve: pageCurve() }).opacity(0);
    PageTransitionExit({ duration: 320, curve: pageCurve() }).opacity(0);
  }

  build() {
    HdsNavigation() {
      Scroll() {
        Column({ space: SPACE.l }) {
          // 字标 + 一行定位，不放图标不放插画。
          Column({ space: SPACE.xs }) {
            Text('潜影')
              .fontFamily(FONT_FAMILY)
              .fontSize(30)
              .letterSpacing(6)
              .fontColor(DARK.textPrimary)
            Text('LATENT · 胶片光谱模拟')
              .fontFamily(FONT_FAMILY)
              .fontSize(TYPE.captionSize)
              .fontColor(DARK.textSecondary)
              .letterSpacing(1)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding({ top: SPACE.s, bottom: SPACE.xs })

          // 版本单独一行（v0.39.x，用户 m15026：「渲染 / 胶片」两行诊断删掉后，
          // 「应用」分组只剩一条事实，标题与卡片一并简化为一行版本号）。
          Column({ space: 2 }) {
            this.fact('版本', `v${this.versionName}`)
          }
          .width('100%')
          .padding(SPACE.l)
          .backgroundColor(DARK.bgSurface)
          .borderRadius(RADIUS.card)

          // v0.30.6（用户 m13637）：官网与源码仓库两行删掉 —— 「官网链接删了不会有」、
          // 「可以开源但不想把链接放进 App」。许可与上游署名的正文仍在下一张卡里（法律要求）。
          Column() {
            this.section('文档')

            this.row({
              title: '文档与许可',
              sub: '许可全文、上游署名、渲染参数',
              value: '',
              accent: false,
              chevron: true,
              dim: false,
              action: () => {
                router.pushUrl({ url: 'pages/AboutPage' });
              }
            })

            // 市场要求「设置内可达」：设置 → 关于 → 隐私政策，外链到 AGC 托管的正文。
            this.row({
              title: '隐私政策',
              sub: '正式政策正文 · 在浏览器打开',
              value: '',
              accent: false,
              chevron: true,
              dim: false,
              action: () => {
                this.openPrivacyPolicy();
              }
            })
          }
          .width('100%')
          .padding({ left: SPACE.l, right: SPACE.l, top: SPACE.l })
          .backgroundColor(DARK.bgSurface)
          .borderRadius(RADIUS.card)

          Column({ space: SPACE.s }) {
            this.section('许可与致谢')
            ForEach(LICENSE_LINES, (line: string) => {
              Text(line)
                .fontFamily(FONT_FAMILY)
                .fontSize(TYPE.captionSize)
                .fontColor(DARK.textSecondary)
                .lineHeight(TYPE.captionSize + 6)
                .width('100%')
            }, (line: string) => line)
            Text('上游 SPEKTRA FILM ENGINE · © Andrea Volpato · CC BY-SA 4.0')
              .fontFamily(FONT_FAMILY)
              .fontSize(TYPE.microSize)
              .fontColor(DARK.textTertiary)
              .width('100%')
              .margin({ top: SPACE.xs })
          }
          .width('100%')
          .padding(SPACE.l)
          .backgroundColor(DARK.bgSurface)
          .borderRadius(RADIUS.card)

          // FR-20b：LibRaw（LGPL-2.1）以独立 libraw.so 分发，登记与替换说明都必须出现在
          // 用户能看到的页面（LGPL-2.1 §6 的「告知 + 可替换」），不能只躺在仓库文档里。
          Column({ space: SPACE.xs }) {
            this.section('开源组件')
            ForEach(OPEN_SOURCE_LINES, (line: string) => {
              Text(line)
                .fontFamily(FONT_FAMILY)
                .fontSize(TYPE.microSize)
                .fontColor(line.startsWith('  ') ? DARK.textTertiary : DARK.textSecondary)
                .lineHeight(TYPE.microSize + 6)
                .width('100%')
            }, (line: string, index: number) => `${index}`)
          }
          .width('100%')
          .padding(SPACE.l)
          .backgroundColor(DARK.bgSurface)
          .borderRadius(RADIUS.card)

          // 「高级与诊断」：v0.27.0 用户要求「把高级和诊断收进关于里面去」，
          // v0.30.0 关于变成二级页后这组跟着进来，一级页不再重复。
          // v0.39.x（用户 m15026）：「这些文字都删了吧」—— 构建号 / 包名 / 内部位深 / 液态玻璃
          // 四行调试信息直接删除；分组标题保留（引擎诊断等入口仍在）。
          Column() {
            this.section('高级与诊断')

            this.row({
              title: '引擎诊断',
              sub: '引擎会话、设备能力与运行时开关',
              value: '',
              accent: false,
              chevron: true,
              dim: false,
              action: () => {
                router.pushUrl({ url: 'pages/DiagnosticsPage' });
              }
            })

            Divider().color(DARK.lineSubtle)

            this.row({
              title: '样张矩阵',
              sub: '内置样张逐张跑一遍，看渲染是否正常',
              value: '',
              accent: false,
              chevron: true,
              dim: false,
              action: () => {
                router.pushUrl({ url: 'pages/SampleMatrixPage' });
              }
            })

            Divider().color(DARK.lineSubtle)

            this.row({
              title: '导出日志',
              sub: '把引擎日志与运行日志打包到下载目录',
              value: '',
              accent: false,
              chevron: true,
              dim: false,
              action: () => {
                this.exportLog();
              }
            })

            Divider().color(DARK.lineSubtle)

            this.row({
              title: '导出异常日志',
              sub: this.crashLogPath.length > 0
                ? `上次未完成：${this.crashLogPath.substring(this.crashLogPath.lastIndexOf('/') + 1)}`
                : '没有异常日志：上次是正常退出的',
              value: '',
              accent: false,
              chevron: true,
              dim: this.crashLogPath.length === 0,
              action: () => {
                this.exportCrash();
              }
            })

            Divider().color(DARK.lineSubtle)

            // 模拟器/无相册环境下的联调入口：把内置样张拷进沙箱，再走与「分享进来」完全相同的
            // 消费路径（写 AppStorage → 首页 consumePendingImage → 导入 → 进编辑器）。
            this.row({
              title: '用内置样张打开编辑器',
              sub: '不选照片，直接拿内置样张走一遍导入链路',
              value: '',
              accent: false,
              chevron: true,
              dim: false,
              action: () => {
                this.openBundledSample();
              }
            })

            if (this.exportState.length > 0) {
              Text(this.exportState)
                .fontSize(TYPE.microSize)
                .fontColor(DARK.textSecondary)
                .width('100%')
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .margin({ top: SPACE.s })
            }
          }
          .width('100%')
          .padding({ left: SPACE.l, right: SPACE.l, top: SPACE.l })
          .backgroundColor(DARK.bgSurface)
          .borderRadius(RADIUS.card)

          Text('潜影 · SPEKTRA FILM ENGINE')
            .fontSize(TYPE.microSize)
            .fontColor(DARK.textTertiary)
            .letterSpacing(1.0)
            .margin({ top: SPACE.l, bottom: SPACE.s })
        }
        .width('100%')
        .padding({
          left: SPACE.pageH,
          right: SPACE.pageH,
          top: glassBarInset(),
          bottom: SPACE.xxl + SPACE.xl
        })
        .backgroundColor(DARK.bgBase)
      }
      .width('100%')
      .height('100%')
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
    }
    .mode(NavigationMode.Stack)
    .titleMode(HdsNavigationTitleMode.MINI)
    .hideBackButton(false)
    // v0.30.6：副标题不再带构建号（用户要求把调试信息移出「关于」的第一眼）。
    .titleBar(glassTitleBar('关于', `v${this.versionName}`, this.hasImmersive))
    // 与设置页同一条：不让 HDS 把状态栏高度算两遍（顶部那条空带）。
    .ignoreLayoutSafeArea(GLASS_SAFE_AREA_TYPES, GLASS_SAFE_AREA_EDGES)
    // 挖孔兜底：状态栏被隐藏时把整页下移「挖孔超出状态栏」那一段（左对齐，不居中取巧）。
    .padding({ top: cutoutShift() })
    // 内容从玻璃条底下穿过去（`glassTitleBar` 里没打开 enableComponentSafeArea）。
    .backgroundColor(Color.Transparent)
    .width('100%')
    .height('100%')
  }
}
