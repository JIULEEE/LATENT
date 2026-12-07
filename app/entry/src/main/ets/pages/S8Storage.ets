/**
 * 做什么：设置 →「存储与清理」二级页（v0.15.3 从设置页的「存储」卡片独立出来）。
 *          设计要求稿里那 4 个清缓存条目在实物里只剩 1 个按钮，而且漏了最大的两块
 *          （卡片缩略图 `film-previews/`、样张矩阵 `sample-matrix/`）——这里按白名单
 *          逐项列出，每行自带大小与就地确认。
 * 依赖谁：services/storageService（统计/清理）、services/filmPreviewService（清预览后失效内存缓存）、
 *         viewmodels/EditorVM（导出在飞时禁清 `exports/`）、theme/tokens、components/GlassTopBar。
 * 被谁用：S6Settings 的「存储与清理」入口行（router.pushUrl）。
 */
import { common } from '@kit.AbilityKit';
import { HdsNavigation, HdsNavigationTitleMode } from '@kit.UIDesignKit';
import {
  CacheTarget,
  clearTarget,
  formatBytes,
  rebuildResources,
  scanProjects,
  scanTargets,
  tempWriteBusy
} from '../services/storageService';
import { filmPreviewService } from '../services/filmPreviewService';
import { editorVM } from '../viewmodels/EditorVM';
import { DARK, FONT_FAMILY, FONT_TABULAR, METRICS, RADIUS, SPACE, TYPE } from '../theme/tokens';
import { pageCurve } from '../components/motion';
import { cutoutShift, glassBarInset, GLASS_SAFE_AREA_EDGES, GLASS_SAFE_AREA_TYPES, glassTitleBar } from '../components/GlassTopBar';
import { EdgeFadeBottom } from '../components/EdgeFade';
import { APP_KEY } from '../model/appKeys';

@Entry
@ComponentV2
struct S8Storage {
  /** 7 行可清理/可重建项；`projects/` 单独一趟异步统计后填到 `projects`。 */
  @Local targets: CacheTarget[] = [];
  @Local projects: CacheTarget | null = null;
  @Local scanning: boolean = true;
  /** 正在处理的目标 id（行内显示「…」，同时禁掉其它行的动作）。 */
  @Local busyId: string = '';
  /** 就地二次确认的目标 id（'all' = 顶部「清理全部」）。不用系统 dialog：真机上会静默失败。 */
  @Local confirmId: string = '';
  @Local stateText: string = '';
  @Local hasImmersive: boolean = false;

  aboutToAppear(): void {
    this.hasImmersive = (AppStorage.get<number>(APP_KEY.MATERIAL_TYPES) ?? -1) > 0;
    this.refresh();
  }

  /**
   * 先统计 7 行、再单独统计 `projects/`：
   * 60 张照片的项目目录上千个文件，一起做会把首屏数字压到最后才出。
   */
  private async refresh(): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    try {
      this.targets = await scanTargets(context);
    } catch (error) {
      this.stateText = '统计失败';
    }
    this.scanning = false;
    try {
      this.projects = await scanProjects(context);
    } catch (error) {
      this.projects = null;
    }
  }

  private totalBytes(): number {
    let sum = 0;
    for (let i = 0; i < this.targets.length; i++) sum += this.targets[i].bytes;
    const p = this.projects;
    if (p !== null) sum += p.bytes;
    return sum;
  }

  private cleanableBytes(): number {
    let sum = 0;
    for (let i = 0; i < this.targets.length; i++) {
      if (this.targets[i].clearable) sum += this.targets[i].bytes;
    }
    return sum;
  }

  /**
   * 导出在飞时不能清 `exports/`：写副本的那一路可能正把文件写进这个目录，
   * 删目录会让这次导出变成「图库成功、副本丢失」的半成品。
   */
  private exporting(): boolean {
    return editorVM().exportState === 'running';
  }

  /**
   * 临时文件目录（cacheDir）正在被用：导入解码、预览缓冲读写都算。
   * M5：v0.34.1 之前只挡导出，结果「导入进行中清临时文件」会把正在用的
   * `import_*.tif` / `*_preview.rgba` 删掉，导入当场失败（或建出一条没有源的项目）。
   */
  private cacheBusy(): boolean {
    return this.exporting() || tempWriteBusy();
  }

  private canAct(t: CacheTarget): boolean {
    if (this.busyId.length > 0) return false;
    if (t.action === 'rebuild') return true;
    if (!t.clearable) return false;
    if (t.id === 'exports' && this.exporting()) return false;
    // 导入/渲染在飞时「临时文件」整类不给清：白名单里的文件此刻正被读写
    if (t.id === 'temps' && this.cacheBusy()) return false;
    return t.bytes > 0 || t.files > 0;
  }

  private actionLabel(t: CacheTarget): string {
    if (t.action === 'truncate') return '清空';
    if (t.action === 'rebuild') return '重建';
    if (t.action === 'clear') return '清理';
    return '只读';
  }

  /** 每行确认时才展开的一句后果说明（删什么、留什么、要不要等）。 */
  private confirmNote(t: CacheTarget): string {
    if (t.id === 'resources') return '会删掉 spk/ 里的 131 个资源重新解包，约 1–3 秒；期间别退出 App。';
    if (t.id === 'log') return '只清空内容、保留文件——引擎正持有它，删文件会写出空洞。';
    if (t.id === 'exports') return '这些副本删掉无法恢复；相册里的成片不受影响。';
    if (t.id === 'temps') return '只删导入中转、解码预览缓冲与日志；正在导入时会整个跳过。';
    if (t.id === 'previews') return '卡片缩略图换照片就会重建；项目里的原图与配方不动。';
    return '只删缓存文件；照片与配方不动。';
  }

  private async runClear(t: CacheTarget): Promise<void> {
    this.confirmId = '';
    this.busyId = t.id;
    const context = getContext(this) as common.UIAbilityContext;
    // 临时文件在导入/渲染在飞时整类跳过（与 `canAct` 同口径，防止确认弹窗在飞时状态变了）
    const coolOff = t.id === 'temps' && this.cacheBusy();
    const freed = coolOff ? 0 : await clearTarget(context, t.id);
    // 清预览缓存后必须让 filmPreviewService 忘掉内存里的旧路径，
    // 否则编辑器卡片指向已删文件、既不重渲也不自愈（会一直空白）。
    if (t.id === 'previews') filmPreviewService.invalidateDiskCache();
    this.busyId = '';
    this.stateText = coolOff ? '正在导入或导出，稍后再清临时文件'
      : freed > 0 ? `已清理「${t.label}」，释放 ${formatBytes(freed)}`
        : `「${t.label}」已经是空的`;
    this.bumpRev();
    await this.refresh();
  }

  private async runRebuild(t: CacheTarget): Promise<void> {
    this.confirmId = '';
    this.busyId = t.id;
    // 先让一帧把「…」画出来：`rebuildResources` 内部是同步解包 131 个资源（1–3 秒），
    // 不先让出事件循环的话 UI 会直接卡住、用户看不到任何反馈。
    await new Promise<void>((resolve) => {
      setTimeout(() => {
        resolve();
      }, 32);
    });
    const context = getContext(this) as common.UIAbilityContext;
    const ok = await rebuildResources(context);
    this.busyId = '';
    this.stateText = ok ? '引擎资源已重建' : '重建失败：重启 App 会重新解包一次';
    await this.refresh();
  }

  /** 清全部可清理项：逐项走 `clearTarget`，导出在飞时自动跳过 `exports/`。 */
  private async runClearAll(): Promise<void> {
    this.confirmId = '';
    const context = getContext(this) as common.UIAbilityContext;
    let freed = 0;
    let skipped = false;
    for (let i = 0; i < this.targets.length; i++) {
      const t = this.targets[i];
      if (!t.clearable) continue;
      if (t.id === 'exports' && this.exporting()) {
        skipped = true;
        continue;
      }
      if (t.id === 'temps' && this.cacheBusy()) {
        skipped = true;
        continue;
      }
      this.busyId = t.id;
      freed += await clearTarget(context, t.id);
    }
    this.busyId = '';
    filmPreviewService.invalidateDiskCache();
    this.stateText = freed > 0
      ? `已释放 ${formatBytes(freed)}${skipped ? '（正在导入/导出，副本与临时文件已跳过）' : ''}`
      : skipped ? '正在导入或导出，稍后再清理'
        : '可清理项已经是空的';
    this.bumpRev();
    await this.refresh();
  }

  /** 让设置页入口行重算数字（V2 组件没有 @StorageLink，用版本号 + @Monitor 传下去）。 */
  private bumpRev(): void {
    AppStorage.setOrCreate<number>(APP_KEY.STORAGE_REV, Date.now());
  }

  @Builder
  section(title: string) {
    Text(title)
      .fontSize(TYPE.microSize)
      .fontColor(DARK.textTertiary)
      .letterSpacing(1.2)
      .width('100%')
      .margin({ bottom: SPACE.s })
  }

  /** 顶部总览：已用 / 可清理 + 一键清理。 */
  @Builder
  overview() {
    Column() {
      Row() {
        Column({ space: 2 }) {
          Text('已用')
            .fontSize(TYPE.microSize)
            .fontColor(DARK.textTertiary)
          Text(this.scanning ? '统计中…' : formatBytes(this.totalBytes()))
            .fontFamily(FONT_TABULAR)
            .fontSize(TYPE.titleSize)
            .fontColor(DARK.textPrimary)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Column({ space: 2 }) {
          Text('可清理')
            .fontSize(TYPE.microSize)
            .fontColor(DARK.textTertiary)
          Text(this.scanning ? '统计中…' : formatBytes(this.cleanableBytes()))
            .fontFamily(FONT_TABULAR)
            .fontSize(TYPE.titleSize)
            .fontColor(this.cleanableBytes() > 0 ? DARK.accentInk : DARK.textSecondary)
        }
        .alignItems(HorizontalAlign.End)
      }
      .width('100%')
      .alignItems(VerticalAlign.Bottom)

      if (this.confirmId === 'all') {
        Row({ space: SPACE.s }) {
          Row() {
            Text('取消')
              .fontFamily(FONT_FAMILY)
              .fontSize(TYPE.bodySize)
              .fontColor(DARK.textPrimary)
          }
          .layoutWeight(1)
          .height(44)
          .justifyContent(FlexAlign.Center)
          .borderRadius(RADIUS.control)
          .backgroundColor(DARK.bgRaised)
          .onClick(() => {
            this.confirmId = '';
          })

          Row() {
            Text('确认清理')
              .fontFamily(FONT_FAMILY)
              .fontSize(TYPE.bodySize)
              .fontColor(DARK.warnText)
          }
          .layoutWeight(1)
          .height(44)
          .justifyContent(FlexAlign.Center)
          .borderRadius(RADIUS.control)
          .backgroundColor(DARK.bgRaised)
          .onClick(() => {
            this.runClearAll();
          })
        }
        .width('100%')
        .margin({ top: SPACE.m })

        Text('跳过引擎资源与项目数据；导出进行中时也跳过导出副本。')
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
          .width('100%')
          .margin({ top: SPACE.xs })
      } else {
        Button('清理全部可清理项')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.bodySize)
          .fontColor(DARK.textPrimary)
          .backgroundColor(Color.Transparent)
          .borderRadius(RADIUS.control)
          // ★ Button 的 border 不带 radius 会把圆角重置成 0 —— v0.59.4 统一补 radius。
          .border({ width: 1, color: DARK.lineStrong, radius: RADIUS.control })
          .height(METRICS.touchMin)
          .width('100%')
          .enabled(this.busyId.length === 0 && this.cleanableBytes() > 0)
          .margin({ top: SPACE.m })
          .onClick(() => {
            this.confirmId = 'all';
            this.stateText = '';
          })
      }

      if (this.stateText.length > 0) {
        Text(this.stateText)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textSecondary)
          .width('100%')
          .margin({ top: SPACE.xs })
      }
    }
    .width('100%')
    .padding(SPACE.l)
    .backgroundColor(DARK.bgSurface)
    .borderRadius(RADIUS.card)
  }

  /** 一行：标题 + 副行说明 + 右侧大小/动作；确认块就地展开在行下面。 */
  @Builder
  targetRow(t: CacheTarget) {
    Column() {
      Row() {
        Column({ space: 2 }) {
          Text(t.label)
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.bodySize)
            .fontColor(t.action === 'none' ? DARK.textSecondary : DARK.textPrimary)
          Text(t.note)
            .fontSize(TYPE.microSize)
            .fontColor(DARK.textTertiary)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Column({ space: 2 }) {
          Text(this.busyId === t.id ? '…' : formatBytes(t.bytes))
            .fontFamily(FONT_TABULAR)
            .fontSize(TYPE.bodySize)
            .fontColor(t.bytes > 0 ? DARK.textPrimary : DARK.textTertiary)
          Text(this.actionLabel(t))
            .fontSize(TYPE.microSize)
            .fontColor(this.canAct(t) ? DARK.accentInk : DARK.textTertiary)
            .padding({ left: SPACE.xs, right: SPACE.xs, top: 2, bottom: 2 })
            .onClick(() => {
              if (!this.canAct(t)) return;
              this.confirmId = t.id;
              this.stateText = '';
            })
        }
        .alignItems(HorizontalAlign.End)
      }
      .width('100%')
      .constraintSize({ minHeight: METRICS.touchMin })
      .alignItems(VerticalAlign.Center)

      if (this.confirmId === t.id) {
        Row({ space: SPACE.s }) {
          Row() {
            Text('取消')
              .fontFamily(FONT_FAMILY)
              .fontSize(TYPE.bodySize)
              .fontColor(DARK.textPrimary)
          }
          .layoutWeight(1)
          .height(44)
          .justifyContent(FlexAlign.Center)
          .borderRadius(RADIUS.control)
          .backgroundColor(DARK.bgRaised)
          .onClick(() => {
            this.confirmId = '';
          })

          Row() {
            Text(t.action === 'rebuild' ? '确认重建' : '确认清理')
              .fontFamily(FONT_FAMILY)
              .fontSize(TYPE.bodySize)
              .fontColor(DARK.warnText)
          }
          .layoutWeight(1)
          .height(44)
          .justifyContent(FlexAlign.Center)
          .borderRadius(RADIUS.control)
          .backgroundColor(DARK.bgRaised)
          .onClick(() => {
            if (t.action === 'rebuild') {
              this.runRebuild(t);
            } else {
              this.runClear(t);
            }
          })
        }
        .width('100%')
        .margin({ top: SPACE.s })

        Text(this.confirmNote(t))
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
          .width('100%')
          .margin({ top: SPACE.xs })
      }
    }
    .width('100%')
  }

  @Builder
  cacheCard() {
    Column() {
      ForEach(this.targets, (t: CacheTarget) => {
        this.targetRow(t)
        Divider()
          .color(DARK.lineSubtle)
          .strokeWidth(RADIUS.hairline)
          .margin({ top: SPACE.s, bottom: SPACE.s })
      }, (t: CacheTarget) => `${t.id}-${t.bytes}-${t.files}`)

      // 项目数据：只读展示，明确告诉用户它不属于缓存
      Row() {
        Column({ space: 2 }) {
          Text('项目数据')
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.bodySize)
            .fontColor(DARK.textSecondary)
          Text('照片与配方，不会被清理')
            .fontSize(TYPE.microSize)
            .fontColor(DARK.textTertiary)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Text(this.projects === null ? '统计中…' : formatBytes(this.projects.bytes))
          .fontFamily(FONT_TABULAR)
          .fontSize(TYPE.bodySize)
          .fontColor(DARK.textSecondary)
      }
      .width('100%')
      .constraintSize({ minHeight: METRICS.touchMin })
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding(SPACE.l)
    .backgroundColor(DARK.bgSurface)
    .borderRadius(RADIUS.card)
    .margin({ top: SPACE.m })
  }

  // 页面级转场：纯淡入淡出（审核禁位移切换），时长/曲线只在 components/motion.ets 一处。
  pageTransition() {
    PageTransitionEnter({ duration: 320, curve: pageCurve() }).opacity(0);
    PageTransitionExit({ duration: 320, curve: pageCurve() }).opacity(0);
  }

  build() {
    // ★ R10：外面这层 Stack 只为了摆底部滚动软边（components/EdgeFade.ets）：
    //   蒙层必须是滚动容器的**兄弟**，不能塞进 HdsNavigation 里（沉浸材质要求直接子节点是滚动容器）。
    Stack() {
    HdsNavigation() {
      Scroll() {
        Column() {
          this.overview()
          this.cacheCard()
          Text('不会删除：照片与配方、偏好设置、相册里的成片。')
            .fontSize(TYPE.microSize)
            .fontColor(DARK.textTertiary)
            .width('100%')
            .margin({ top: SPACE.m })
        }
        .width('100%')
        .padding({
          left: SPACE.pageH,
          right: SPACE.pageH,
          top: glassBarInset(),
          bottom: SPACE.xxl + SPACE.xl
        })
        // 背景压到内容上，卡片才是唯一的高亮面（与设置页一致）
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
    .titleBar(glassTitleBar('存储与清理', '只删可再生的缓存', this.hasImmersive))
    // 与设置页对齐：不忽略顶部安全区时，NavBarContent 从状态栏下沿开始，
    // 玻璃条那 39vp 会被再空白一遍（首行离标题条远一截）。
    .ignoreLayoutSafeArea(GLASS_SAFE_AREA_TYPES, GLASS_SAFE_AREA_EDGES)
    .backgroundColor(Color.Transparent)
    .width('100%')
    .height('100%')

      // 底部滚动软边（R10）：缓存卡片在窗口底边不被硬切。
      EdgeFadeBottom()
    }
    .width('100%')
    .height('100%')
    // 挖孔兜底：整页下移「挖孔超出状态栏」那一段（软边一并下移）。
    .padding({ top: cutoutShift() })
    .backgroundColor(DARK.bgBase)
  }
}
