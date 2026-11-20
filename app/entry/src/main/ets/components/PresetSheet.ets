/**
 * 做什么：编辑器里的「配方」底部弹层（v0.48.0 / Sprint C1-c）。
 *         列表 / 套用 / 存为当前配方 / 重命名 / 导出 / 删除 / 设为封面 / 导入。
 * 依赖谁：model/preset（applyPlan 与 schema）、services/presetService（磁盘读写）、
 *         model/materials（列表副标题的胶片/相纸名）、theme/tokens。
 * 被谁用：pages/S2Editor.ets 顶栏「配方」圆钮（自绘遮罩，不用 bindSheet）。
 *
 * ★ 为什么自绘而不是 `.bindSheet`：S2Editor 根节点的 sheet 槽位已经被参数说明占用，
 *   两层系统 sheet 会互相顶掉（与 MaterialDetailSheet / imprintLayer 同一条结论）。
 * ★ 套用必须**一次**重建：本组件只产出 `applyPlan` 的 merged Recipe，交给页面调用
 *   `EditorVM.applyPreset()`（内部一次 rebuildShoot → syncParams 一份 delta），
 *   绝不在这里逐项 set。
 * ★ 缩略图：保存 / 设为封面都传当前渲染 PixelMap，由 presetService 统一缩到 320 长边；
 *   没有画面（引擎未就绪）时不阻塞保存，列表退灰底首字。
 */
import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';
import { picker } from '@kit.CoreFileKit';
import { promptAction } from '@kit.ArkUI';
import { DARK, FONT_FAMILY, RADIUS, SPACE, TYPE } from '../theme/tokens';
import { PILL } from '../theme/layout';
import { glassFill, glassBlur, glassBorderColor, glassBorderWidth } from '../theme/glass';
import { findFilm, findPaper } from '../model/materials';
import { PRESET_CATEGORIES, presetCategoryOf } from '../model/presetCategory';
import {
  PRESET_SCHEMA, PresetBody, PresetMeta, applyPlan, normalizePresetName
} from '../model/preset';
import { presetService } from '../services/presetService';
import { officialPresets } from '../services/officialPresetService';
import { OfficialPreset } from '../model/officialPresets';
import { PresetPreviewResult, presetPreviewService } from '../services/presetPreviewService';
import { Recipe } from '../services/projectStore';

/** 热区：可点文字/按钮统一撑到 44vp（AGENTS §1.2）。 */
const HIT = 44;
/** 卡片右上角「⋯」的**视觉**圆直径（vp）：只画这么大，点击由外层 44vp 容器兜。 */
const DOTS_SIZE = 26;
/** 「⋯」字形字号（fp）。 */
const DOTS_FONT = 14;
/** 视觉圆距卡片右上角的内边距（vp）：不贴边、不压缩略图。 */
const DOTS_INSET = 8;
/** 网格卡片缩略图高：2 列时约 3:2，列表一屏能放 4 行。 */
const THUMB_H = 96;
/** 官方卡片图区固定高度（vp）：不随内容收缩，图片失败也保留占位。 */
const OFFICIAL_THUMB_H = 72;
/** 随包内置的官方配方封面（320px，构建期真渲）；首屏不等运行时渲染。 */
const OFFICIAL_COVER_DIR = 'presets/covers';
/** 官方卡片名字行高度（vp）。 */
const OFFICIAL_NAME_H = 16;
/** 官方卡片整行高度 = 图区 + 间距 + 名字行，供横向 Scroll 定高。 */
const OFFICIAL_ROW_H = OFFICIAL_THUMB_H + 2 + OFFICIAL_NAME_H;
/** 题材分类条高度（vp）：28 药丸 + 上下各 6 呼吸，与市场分类条同口径。 */
const GENRE_STRIP_H = 40;

@ComponentV2
export struct PresetSheet {
  /** 当前编辑配方（打开弹层时的快照）；套用时作为 applyPlan 的 current。 */
  @Require @Param current: Recipe;
  /** 套用：页面拿到 merged 后走一次 EditorVM.applyPreset()（必须可 await，失败不能关弹层）。 */
  @Event onApply: (recipe: Recipe) => Promise<void> = async (recipe: Recipe): Promise<void> => {};
  /** 关闭弹层（遮罩 / 关闭按钮 / 套用成功后）。 */
  @Event onClose: () => void = () => {};
  /** 当前画面 PixelMap；引擎未就绪时返回 null（缩略图退灰底，不阻塞）。 */
  @Event captureThumb: () => image.PixelMap | null = () => null;

  @Local items: PresetMeta[] = [];
  /** 官方配方（rawfile，只读）：直接套用、不可删；用户想改就先「存为当前配方」。 */
  @Local officials: OfficialPreset[] = [];
  /** 官方缩略图（320 px，复用市场那份磁盘缓存）。 */
  @Local officialThumbs: Map<string, string> = new Map<string, string>();
  /** 官方缩略图的三级回退状态：cache / sample / none（用于「示例」角标）。 */
  @Local officialStages: Map<string, string> = new Map<string, string>();
  @Local busy: boolean = false;
  @Local error: string = '';
  /** 缩略图读失败的那一条 id：本次会话内退灰底，不反复重试。 */
  @Local brokenThumb: string = '';
  /** 存为当前配方：输入行展开。 */
  @Local naming: boolean = false;
  @Local nameDraft: string = '';
  /** 操作菜单 / 重命名 / 删除确认，三者互斥。 */
  @Local menuId: string = '';
  @Local renamingId: string = '';
  @Local renameDraft: string = '';
  @Local confirmId: string = '';
  /** v0.48.2 B2：单击只选中预览，双击或点底部按钮才真正套用。 */
  @Local selectedId: string = '';
  /**
   * v0.59.31：题材筛选（与市场 › 配方页同一套 `presetCategoryOf`）。
   * 空串 = 全部；不持久化，只做本次弹层的临时视图。
   */
  @Local genre: string = '';
  /** 长按抬起后 500ms 内不触发 onClick（同一手势会先后发长按与点击）。 */
  private longPressedAt: number = 0;

  aboutToAppear(): void {
    this.refresh();
  }

  private ctx(): common.UIAbilityContext {
    return getContext(this) as common.UIAbilityContext;
  }

  /**
   * 重读「我的配方」。`list()` 是同步逐文件读（每个配方一个 `preset.json`），
   * 弹层每次打开都走一遍会占着 UI 线程；`listAsync` 是同一套逻辑放在 Promise 上跑。
   * `refresh()` 保留 void 签名（十几个调用点不必都改成 await），只是不再阻塞当下这一帧。
   */
  private refresh(): void {
    this.refreshAsync().catch((): void => {
      // 读不到就维持上一次的列表；这与同步版 try/catch 里的行为一致。
    });
  }

  private async refreshAsync(): Promise<void> {
    this.items = await presetService().listAsync(this.ctx());
    this.officials = officialPresets(this.ctx());
    this.requestOfficialPreviews();
    if (this.items.length === 0) {
      this.menuId = '';
      this.renamingId = '';
      this.confirmId = '';
      this.selectedId = '';
    } else if (this.metaOf(this.selectedId) === null) {
      this.selectedId = '';
    }
  }

  /** 官方缩略图：与市场共用 `presetPreviewService` 的缓存，进过市场就不用再渲。 */
  private requestOfficialPreviews(): void {
    const logPath = `${this.ctx().filesDir}/latent.log`;
    for (let i = 0; i < this.officials.length; i++) {
      const preset = this.officials[i];
      presetPreviewService.preview(this.ctx(), logPath, preset.id, preset.body,
        (result: PresetPreviewResult): void => {
          // 随包封面是首屏主图：只有真渲成功（cache）才覆盖；失败/排队不降级。
          if (result.stage !== 'cache' || result.path.length === 0) return;
          this.markOfficialStage(preset.id, 'cache');
          const next: Map<string, string> = new Map<string, string>();
          this.officialThumbs.forEach((value: string, key: string) => {
            next.set(key, value);
          });
          next.set(preset.id, result.path);
          this.officialThumbs = next;
        });
    }
  }

  private officialThumbOf(id: string): string {
    return this.officialThumbs.get(id) ?? '';
  }

  private officialStageOf(id: string): string {
    return this.officialStages.get(id) ?? '';
  }

  /** 状态必须是新 Map，否则 @Local 不触发重绘。 */
  private markOfficialStage(id: string, stage: string): void {
    if (this.officialStageOf(id) === stage) return;
    const next: Map<string, string> = new Map<string, string>();
    this.officialStages.forEach((value: string, key: string) => {
      next.set(key, value);
    });
    next.set(id, stage);
    this.officialStages = next;
  }

  /** 图片读失败：扔掉该 id 的路径（新 Map 才触发重绘），底层占位立刻露出来。 */
  private dropOfficialThumb(id: string): void {
    if (!this.officialThumbs.has(id)) return;
    const next: Map<string, string> = new Map<string, string>();
    this.officialThumbs.forEach((value: string, key: string) => {
      if (key !== id) next.set(key, value);
    });
    this.officialThumbs = next;
  }

  /**
   * 官方配方套用：**不复制**成我的配方。
   * 理由：套用本来就走 `applyPlan` + 可撤销的 `onApply`，复制只会每次双击都多一条垃圾；
   * 用户想保存/改名时再点「存为当前配方」，语义更清楚。官方条目没有任何写入口 → 天然不可删。
   */
  private async applyOfficial(preset: OfficialPreset): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    try {
      const plan = applyPlan(this.current, preset.body);
      await this.onApply(plan.merged);
      this.toast(`已套用「${preset.name}」`);
      this.selectedId = '';
      this.onClose();
    } catch (e) {
      const message = e instanceof Error ? e.message : '套用配方失败';
      this.error = message;
      this.toast(message);
    } finally {
      this.busy = false;
    }
  }

  private toast(message: string): void {
    promptAction.showToast({ message: message });
  }

  /** 默认名 = 胶片名 + 序号（序号按当前列表长度 +1，同名允许）。 */
  private defaultName(): string {
    const film = findFilm(this.current.filmId);
    const base = film !== null ? film.name : '配方';
    return normalizePresetName(`${base} ${this.items.length + 1}`);
  }

  private metaOf(id: string): PresetMeta | null {
    for (let i = 0; i < this.items.length; i++) {
      if (this.items[i].id === id) return this.items[i];
    }
    return null;
  }

  /** v0.59.31：题材筛选后的官方列表；`genre` 为空时原样返回（不过滤）。 */
  private filteredOfficials(): OfficialPreset[] {
    if (this.genre.length === 0) return this.officials;
    const out: OfficialPreset[] = [];
    for (let i = 0; i < this.officials.length; i++) {
      const preset = this.officials[i];
      if (presetCategoryOf(preset.id, preset.name) === this.genre) out.push(preset);
    }
    return out;
  }

  /** v0.59.31：题材筛选后的「我的配方」；`genre` 为空时原样返回。 */
  private filteredItems(): PresetMeta[] {
    if (this.genre.length === 0) return this.items;
    const out: PresetMeta[] = [];
    for (let i = 0; i < this.items.length; i++) {
      const meta = this.items[i];
      if (presetCategoryOf(meta.id, meta.name) === this.genre) out.push(meta);
    }
    return out;
  }

  /**
   * v0.59.31：切换题材。清 `selectedId` 是必须的 —— 否则底部「套用「X」」
   * 仍指向一张已被筛掉、用户当前看不见的卡片。
   */
  private selectGenre(label: string): void {
    const next = label === '全部' ? '' : label;
    this.genre = this.genre === next ? '' : next;
    this.selectedId = '';
  }

  /** 选中态必须在 `@Builder` 内现读（按值传布尔不会重绘）。 */
  private genreOn(label: string): boolean {
    if (label === '全部') return this.genre.length === 0;
    return this.genre === label;
  }

  /** 当前配方 → 落盘正文：显式列字段（ArkTS 不允许无类型对象字面量，也不建议 spread）。 */
  private bodyOf(recipe: Recipe): PresetBody {
    return {
      schema: PRESET_SCHEMA,
      filmId: recipe.filmId,
      paperId: recipe.paperId,
      print: recipe.print,
      shoot: recipe.shoot,
      frame: recipe.frame,
      grade: recipe.grade,
      lgg: recipe.lgg,
      curves: recipe.curves,
      hsl: recipe.hsl,
      geometry: recipe.geometry,
      localAdjust: recipe.localAdjust,
      sourceWidth: recipe.sourceWidth,
      sourceHeight: recipe.sourceHeight,
      sourceBits: recipe.sourceBits ?? 8,
      createdAt: recipe.createdAt,
      updatedAt: recipe.updatedAt
    };
  }

  private subtitleOf(meta: PresetMeta): string {
    const film = findFilm(meta.filmId);
    const paper = findPaper(meta.paperId);
    const filmName = film !== null ? film.name : '未知胶片';
    const paperName = paper !== null ? paper.name : '未知相纸';
    return `${filmName} · ${paperName}`;
  }

  private firstCharOf(meta: PresetMeta): string {
    const film = findFilm(meta.filmId);
    const name = film !== null && film.name.length > 0 ? film.name : meta.name;
    return name.length > 0 ? name.substring(0, 1) : '配';
  }

  // -------------------------------------------------------------------------
  // 动作
  // -------------------------------------------------------------------------

  private openNaming(): void {
    this.nameDraft = this.defaultName();
    this.naming = true;
    this.error = '';
  }

  private async saveCurrent(): Promise<void> {
    if (this.busy) return;
    const clean = normalizePresetName(this.nameDraft);
    if (clean.length === 0) {
      this.error = '配方名称不能为空';
      this.toast('配方名称不能为空');
      return;
    }
    this.busy = true;
    this.error = '';
    try {
      const thumb = this.captureThumb();
      const meta = await presetService().save(this.ctx(), clean, this.bodyOf(this.current),
        thumb === null ? undefined : thumb);
      this.naming = false;
      this.refresh();
      this.toast(`已保存「${meta.name}」`);
    } catch (e) {
      const message = e instanceof Error ? e.message : '保存配方失败';
      this.error = message;
      this.toast(message);
    } finally {
      this.busy = false;
    }
  }

  private async applyPreset(meta: PresetMeta): Promise<void> {
    if (this.busy) return;
    const body = presetService().load(this.ctx(), meta.id);
    if (body === null) {
      this.error = '配方已损坏，无法套用';
      this.toast(this.error);
      return;
    }
    this.busy = true;
    try {
      const plan = applyPlan(this.current, body);
      // v0.48.2 M4：等页面真正套用成功再关弹层；失败保留弹层并显示原因。
      await this.onApply(plan.merged);
      this.toast(`已套用「${meta.name}」`);
      this.selectedId = '';
      this.onClose();
    } catch (e) {
      const message = e instanceof Error ? e.message : '套用配方失败';
      this.error = message;
      this.toast(message);
    } finally {
      this.busy = false;
    }
  }

  private selectedMeta(): PresetMeta | null {
    return this.selectedId.length > 0 ? this.metaOf(this.selectedId) : null;
  }

  private applySelected(): void {
    const meta = this.selectedMeta();
    if (meta !== null) this.applyPreset(meta);
  }

  private async commitRename(): Promise<void> {
    const meta = this.metaOf(this.renamingId);
    if (meta === null || this.busy) return;
    const clean = normalizePresetName(this.renameDraft);
    if (clean.length === 0) {
      this.error = '配方名称不能为空';
      this.toast(this.error);
      return;
    }
    this.busy = true;
    try {
      await presetService().rename(this.ctx(), meta.id, clean);
      this.renamingId = '';
      this.refresh();
      this.toast('已重命名');
    } catch (e) {
      const message = e instanceof Error ? e.message : '重命名失败';
      this.error = message;
      this.toast(message);
    } finally {
      this.busy = false;
    }
  }

  private async exportPreset(meta: PresetMeta): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    this.error = '';
    try {
      const options = new picker.DocumentSaveOptions();
      options.newFileNames = [`${meta.name}.latentpreset`];
      const documentPicker = new picker.DocumentViewPicker(this.ctx());
      const uris = await documentPicker.save(options);
      if (uris.length === 0) {
        return;
      }
      await presetService().exportToFile(this.ctx(), meta.id, uris[0]);
      this.menuId = '';
      this.toast('已导出配方文件');
    } catch (e) {
      const message = e instanceof Error ? e.message : '导出配方失败';
      this.error = message;
      this.toast(message);
    } finally {
      this.busy = false;
    }
  }

  private async removePreset(meta: PresetMeta): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    try {
      await presetService().remove(this.ctx(), meta.id);
      this.confirmId = '';
      this.menuId = '';
      this.refresh();
      this.toast('已删除配方');
    } catch (e) {
      const message = e instanceof Error ? e.message : '删除配方失败';
      this.error = message;
      this.toast(message);
    } finally {
      this.busy = false;
    }
  }

  private async setCover(meta: PresetMeta): Promise<void> {
    if (this.busy) return;
    const thumb = this.captureThumb();
    if (thumb === null) {
      this.error = '画面还没准备好，稍后再试';
      this.toast(this.error);
      return;
    }
    this.busy = true;
    try {
      await presetService().setThumb(this.ctx(), meta.id, thumb);
      this.menuId = '';
      this.refresh();
      this.toast('已设为封面');
    } catch (e) {
      const message = e instanceof Error ? e.message : '生成缩略图失败';
      this.error = message;
      this.toast(message);
    } finally {
      this.busy = false;
    }
  }

  private async importPreset(): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    this.error = '';
    try {
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      options.fileSuffixFilters = ['.latentpreset'];
      const documentPicker = new picker.DocumentViewPicker(this.ctx());
      const uris = await documentPicker.select(options);
      if (uris.length === 0) {
        return;
      }
      const meta = await presetService().importFromUri(this.ctx(), uris[0]);
      this.refresh();
      this.toast(`已导入「${meta.name}」`);
    } catch (e) {
      const message = e instanceof Error ? e.message : '导入配方失败';
      this.error = message;
      this.toast(message);
    } finally {
      this.busy = false;
    }
  }

  // -------------------------------------------------------------------------
  // 视图
  // -------------------------------------------------------------------------

  @Builder
  header() {
    Row() {
      Text('配方')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.sectionSize)
        .fontColor(DARK.textPrimary)
        .fontWeight(FontWeight.Medium)
        .layoutWeight(1)

      Text('存为当前配方')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.captionSize)
        .fontColor(DARK.accentInk)
        .height(32)
        .padding({ left: SPACE.m, right: SPACE.m })
        .responseRegion({ x: 0, y: -6, width: '100%', height: HIT })
        .onClick(() => {
          this.openNaming();
        })
    }
    .width('100%')
    .height(HIT)
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  namingRow() {
    Column() {
      Row({ space: SPACE.s }) {
        TextInput({ text: this.nameDraft, placeholder: '配方名称' })
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.textPrimary)
          .placeholderColor(DARK.textTertiary)
          .backgroundColor(DARK.bgSurface)
          .borderRadius(RADIUS.control)
          .height(40)
          .layoutWeight(1)
          .onChange((value: string) => {
            this.nameDraft = value;
          })
        Text('保存')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.accentInk)
          .width(HIT)
          .height(HIT)
          .textAlign(TextAlign.Center)
          .onClick(() => {
            this.saveCurrent();
          })
        Text('取消')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.textSecondary)
          .width(HIT)
          .height(HIT)
          .textAlign(TextAlign.Center)
          .onClick(() => {
            this.naming = false;
            this.error = '';
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding({ top: SPACE.s, bottom: SPACE.s })
  }

  @Builder
  emptyState() {
    Column() {
      Text('还没有配方')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.captionSize)
        .fontColor(DARK.textSecondary)
        .width('100%')
        .margin({ bottom: SPACE.xs })
      Text('调好一张后点右上角保存，之后可以一键套用到别的照片')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.captionSize)
        .fontColor(DARK.textTertiary)
        .lineHeight(TYPE.captionLine)
        .width('100%')
    }
    .width('100%')
    .padding({ top: SPACE.xl, bottom: SPACE.xl })
    .alignItems(HorizontalAlign.Start)
  }

  /**
   * v0.59.31：题材胶囊。尺寸/颜色与市场分类条同一出口（`PILL` + `DARK`），
   * 选中态在 builder 内读 `this.genre`，不把布尔按值传进来。
   */
  @Builder
  genreChip(label: string, onTap: () => void) {
    Text(label)
      .fontFamily(FONT_FAMILY)
      .fontSize(PILL.fontSize)
      .fontColor(this.genreOn(label) ? DARK.pillText : DARK.textSecondary)
      .height(PILL.height)
      .padding({ left: PILL.padH, right: PILL.padH })
      .borderRadius(PILL.radius)
      .backgroundColor(this.genreOn(label) ? DARK.pillFill : DARK.wash)
      .border({ width: 1, color: this.genreOn(label) ? Color.Transparent : DARK.lineStrong })
      .maxLines(1)
      .responseRegion({ x: 0, y: -8, width: '100%', height: 44 })
      .accessibilityText(this.genreOn(label) ? `${label}，已选中` : label)
      .onClick(onTap)
  }

  /**
   * v0.59.31：题材分类条。`全部` + 固定 8 个题材，**不随数据隐藏**
   * （否则筛出 0 条后无法在弹层内改回其他题材）。
   */
  @Builder
  genreStrip() {
    Scroll() {
      Row({ space: PILL.gap }) {
        this.genreChip('全部', () => {
          this.selectGenre('全部');
        })
        ForEach(PRESET_CATEGORIES, (category: string) => {
          this.genreChip(category, () => {
            this.selectGenre(category);
          })
        }, (category: string) => `pg:${category}`)
      }
      .height(GENRE_STRIP_H)
      .alignItems(VerticalAlign.Center)
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .width('100%')
    .height(GENRE_STRIP_H)
    .align(Alignment.Start)
  }

  @Builder
  officialCard(preset: OfficialPreset) {
    Column() {
      Stack({ alignContent: Alignment.TopEnd }) {
        // 底层占位：**永远**先画。图片路径空 / 文件坏 / 解码失败都只退到这里，
        // 绝不再出现「图片静默失败 → 整块空白」。
        Text(preset.name.substring(0, 1))
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.titleSize)
          .fontColor(DARK.textSecondary)
          .width('100%')
          .height(OFFICIAL_THUMB_H)
          .textAlign(TextAlign.Center)
          .backgroundColor(DARK.bgSurface)
          .borderRadius(RADIUS.control)
          .border({ width: 1, color: DARK.lineSubtle })

        // 上层 1（随包）：构建期真渲的封面，一进页面就有图。
        if (this.officialStageOf(preset.id) !== 'none') {
          Image($rawfile(`${OFFICIAL_COVER_DIR}/${preset.id}.jpg`))
            .width('100%')
            .height(OFFICIAL_THUMB_H)
            .objectFit(ImageFit.Cover)
            .borderRadius(RADIUS.control)
            .onError(() => {
              // 内置封面缺失/损坏：露出底层占位，绝不空白。
              this.markOfficialStage(preset.id, 'none');
            })
        }

        // 上层 2（运行时）：真渲成功才叠；onError 删掉该 id，自动露出内置封面/占位。
        if (this.officialThumbOf(preset.id).length > 0) {
          Image(`file://${this.officialThumbOf(preset.id)}`)
            .width('100%')
            .height(OFFICIAL_THUMB_H)
            .objectFit(ImageFit.Cover)
            .borderRadius(RADIUS.control)
            .onError(() => {
              this.dropOfficialThumb(preset.id);
            })
        }

        // 角标竖排：官方 + （仅二级回退时）示例，避免两者叠在一起。
        Column({ space: 2 }) {
          Text('官方')
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.microSize)
            .fontColor(DARK.accentInk)
            .padding({ left: 2, right: 2, top: 0, bottom: 0 })
            .backgroundColor(DARK.accentGhost)
            .borderRadius(2)
          if (this.officialStageOf(preset.id) === 'sample') {
            Text('示例')
              .fontFamily(FONT_FAMILY)
              .fontSize(TYPE.microSize)
              .fontColor(DARK.overlayTextDim)
              .padding({ left: 2, right: 2, top: 0, bottom: 0 })
              .backgroundColor(DARK.overlay)
              .borderRadius(2)
          }
        }
        .alignItems(HorizontalAlign.End)
        .margin({ top: 2, right: 2 })
      }
      .width('100%')
      .height(OFFICIAL_THUMB_H)
      .borderRadius(RADIUS.control)
      .clip(true)

      Text(preset.name)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textPrimary)
        .width('100%')
        .height(OFFICIAL_NAME_H)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .margin({ top: 2 })
    }
    // 106 而不是 104：104 时第 4 张卡只露出 12px，被裁成孤立「T/1」；
    // 106 让 3 张卡占满可视区，第 4 张完全滚出（仍可横向滚动）。
    .width(106)
    .onClick(() => {
      this.applyOfficial(preset);
    })
    .accessibilityText(`官方配方 ${preset.name}`)
  }

  /**
   * 官方区提示行。拆出来是为了让题材条插在「提示行」与「官方卡片」之间
   * （用户：「这个位置的下面也加类型切换」）。
   * 间距对齐拆前的 `Column({ space: SPACE.xs })`：提示行下方 4vp。
   */
  @Builder
  officialHint() {
    Text('官方配方 · 点一下直接套用')
      .fontFamily(FONT_FAMILY)
      .fontSize(TYPE.microSize)
      .fontColor(DARK.textTertiary)
      .width('100%')
      .padding({ bottom: SPACE.xs })
  }

  /**
   * 官方横向卡片。拆前它在 `Column({ space: 4 })` 里、外层再垫 8vp；
   * 这里用外层 Column 补齐同样的上下间距，Scroll 自身仍保持 `OFFICIAL_ROW_H` 定高，
   * 不把 padding 加进 Scroll 以免压扁 90vp 的卡片行。
   */
  @Builder
  officialCards() {
    Column() {
      Scroll() {
        Row({ space: SPACE.s }) {
          ForEach(this.filteredOfficials(), (preset: OfficialPreset) => {
            this.officialCard(preset)
          }, (preset: OfficialPreset) => preset.id)
        }
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
      // 定高：Scroll 不写明高度时可能被内容顶成 0 或压住上方小标题。
      .height(OFFICIAL_ROW_H)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ top: SPACE.xs, bottom: SPACE.s })
  }

  @Builder
  thumb(meta: PresetMeta) {
    Stack({ alignContent: Alignment.Center }) {
      if (meta.thumbPath.length > 0 && this.brokenThumb !== meta.id) {
        Image(`file://${meta.thumbPath}`)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
          .backgroundColor(DARK.bgBase)
          .onError(() => {
            this.brokenThumb = meta.id;
          })
      } else {
        Text(this.firstCharOf(meta))
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.titleSize)
          .fontColor(DARK.textSecondary)
          .width('100%')
          .height('100%')
          .textAlign(TextAlign.Center)
          .backgroundColor(DARK.bgSurface)
      }
    }
    .width('100%')
    .height(THUMB_H)
    .borderRadius(RADIUS.control)
    .clip(true)
    .border({ width: 1, color: DARK.lineSubtle })
  }

  @Builder
  card(meta: PresetMeta) {
    Stack({ alignContent: Alignment.TopEnd }) {
      // 可点区：缩略图 + 名字 + 副标题。长按与点击都在这里。
      Column() {
        this.thumb(meta)
        Text(meta.name)
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.textPrimary)
          .width('100%')
          .height(32)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })

        Text(this.subtitleOf(meta))
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
          .width('100%')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .padding({ bottom: SPACE.xs })
      .borderRadius(RADIUS.card)
      .onClick(() => {
        if (Date.now() - this.longPressedAt < 500) return;
        // B2：单击只进入预览选中态，不套用、不清撤销栈。
        this.selectedId = this.selectedId === meta.id ? '' : meta.id;
        this.menuId = '';
        this.renamingId = '';
        this.confirmId = '';
      })
      .gesture(GestureGroup(GestureMode.Exclusive,
        LongPressGesture().onAction(() => {
          this.longPressedAt = Date.now();
          this.menuId = meta.id;
          this.renamingId = '';
          this.confirmId = '';
        }),
        TapGesture({ count: 2 }).onAction(() => {
          // 双击直接套用（仍走可撤销的 onApply）。
          this.applyPreset(meta);
        })))

      // 「⋯」是**兄弟节点**而不是卡片的子节点：点它不会冒泡到套用。
      // 视觉圆 26vp / 字形 14fp，磨砂半透明（AGENTS §1.1 图标尺寸、§1.2 热区）：
      // 热区由外层 44×44 透明容器撑满，视觉圆只占 TopEnd 26vp、距边 8vp。
      Stack({ alignContent: Alignment.TopEnd }) {
        Text('⋯')
          .fontFamily(FONT_FAMILY)
          .fontSize(DOTS_FONT)
          .fontColor(DARK.textPrimary)
          .width(DOTS_SIZE)
          .height(DOTS_SIZE)
          .textAlign(TextAlign.Center)
          .borderRadius(DOTS_SIZE / 2)
          // 玻璃只走 theme/glass.ets（AGENTS §5.3 / §5.4）：圆钮档的模糊、底色、描边。
          .backgroundBlurStyle(glassBlur('roundBtn'))
          .backgroundColor(glassFill())
          .border({ width: glassBorderWidth('roundBtn'), color: glassBorderColor('roundBtn') })
          .margin({ top: DOTS_INSET, right: DOTS_INSET })
      }
      .width(HIT)
      .height(HIT)
      .onClick(() => {
        this.menuId = this.menuId === meta.id ? '' : meta.id;
        this.renamingId = '';
        this.confirmId = '';
      })
    }
    .width('100%')
    .borderRadius(RADIUS.card)
    .border({
      width: this.selectedId === meta.id ? 2 : 0,
      color: DARK.accentInk
    })
  }

  private menuName(): string {
    const meta = this.metaOf(this.menuId);
    return meta !== null ? meta.name : '';
  }

  private confirmName(): string {
    const meta = this.metaOf(this.confirmId);
    return meta !== null ? meta.name : '';
  }

  @Builder
  menuPanel() {
    Column() {
      Row() {
        Text(this.menuName())
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.textSecondary)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text('关闭')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
          .height(32)
          .padding({ left: SPACE.s, right: SPACE.s })
          .responseRegion({ x: 0, y: -6, width: '100%', height: HIT })
          .onClick(() => {
            this.menuId = '';
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Row() {
        Text('重命名')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.textPrimary)
          .height(40)
          .padding({ left: SPACE.m, right: SPACE.m })
          .responseRegion({ x: 0, y: -2, width: '100%', height: HIT })
          .onClick(() => {
            const meta = this.metaOf(this.menuId);
            if (meta !== null) {
              this.renameDraft = meta.name;
              this.renamingId = meta.id;
              this.menuId = '';
            }
          })
        Text('设为封面')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.textPrimary)
          .height(40)
          .padding({ left: SPACE.m, right: SPACE.m })
          .responseRegion({ x: 0, y: -2, width: '100%', height: HIT })
          .onClick(() => {
            const meta = this.metaOf(this.menuId);
            if (meta !== null) this.setCover(meta);
          })
        Text('导出')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.textPrimary)
          .height(40)
          .padding({ left: SPACE.m, right: SPACE.m })
          .responseRegion({ x: 0, y: -2, width: '100%', height: HIT })
          .onClick(() => {
            const meta = this.metaOf(this.menuId);
            if (meta !== null) this.exportPreset(meta);
          })
        Text('删除')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.warn)
          .height(40)
          .padding({ left: SPACE.m, right: SPACE.m })
          .responseRegion({ x: 0, y: -2, width: '100%', height: HIT })
          .onClick(() => {
            this.confirmId = this.menuId;
            this.menuId = '';
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding({ top: SPACE.s, bottom: SPACE.s })
    .border({ width: { top: 1, bottom: 1 }, color: { top: DARK.lineSubtle, bottom: DARK.lineSubtle } })
  }

  @Builder
  renamePanel() {
    Row({ space: SPACE.s }) {
      TextInput({ text: this.renameDraft, placeholder: '配方名称' })
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.captionSize)
        .fontColor(DARK.textPrimary)
        .placeholderColor(DARK.textTertiary)
        .backgroundColor(DARK.bgSurface)
        .borderRadius(RADIUS.control)
        .height(40)
        .layoutWeight(1)
        .onChange((value: string) => {
          this.renameDraft = value;
        })
      Text('确定')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.captionSize)
        .fontColor(DARK.accentInk)
        .width(HIT)
        .height(HIT)
        .textAlign(TextAlign.Center)
        .onClick(() => {
          this.commitRename();
        })
      Text('取消')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.captionSize)
        .fontColor(DARK.textSecondary)
        .width(HIT)
        .height(HIT)
        .textAlign(TextAlign.Center)
        .onClick(() => {
          this.renamingId = '';
          this.error = '';
        })
    }
    .width('100%')
    .padding({ top: SPACE.s, bottom: SPACE.s })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  confirmPanel() {
    Column() {
      Text(`删除「${this.confirmName()}」？`)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.captionSize)
        .fontColor(DARK.textPrimary)
        .width('100%')
        .margin({ bottom: SPACE.xs })
      Row({ space: SPACE.m }) {
        Text('删除')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.warn)
          .height(40)
          .padding({ left: SPACE.m, right: SPACE.m })
          .responseRegion({ x: 0, y: -2, width: '100%', height: HIT })
          .onClick(() => {
            const meta = this.metaOf(this.confirmId);
            if (meta !== null) this.removePreset(meta);
          })
        Text('取消')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.textSecondary)
          .height(40)
          .padding({ left: SPACE.m, right: SPACE.m })
          .responseRegion({ x: 0, y: -2, width: '100%', height: HIT })
          .onClick(() => {
            this.confirmId = '';
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding({ top: SPACE.s, bottom: SPACE.s })
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      // 抓握条：与 MaterialDetailSheet 同一套自绘浮层语言。
      Row()
        .width(36)
        .height(4)
        .borderRadius(2)
        .backgroundColor(DARK.lineStrong)
        .margin({ top: SPACE.s, bottom: SPACE.s })

      this.header()

      if (this.naming) {
        this.namingRow()
      }

      if (this.error.length > 0) {
        Text(this.error)
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.warn)
          .width('100%')
          .margin({ bottom: SPACE.xs })
      }

      if (this.menuId.length > 0) {
        this.menuPanel()
      } else if (this.renamingId.length > 0) {
        this.renamePanel()
      } else if (this.confirmId.length > 0) {
        this.confirmPanel()
      }

      // v0.59.31：最终顺序 = 官方提示行 → 题材条 → 官方卡片 → 我的配方。
      if (this.officials.length > 0) {
        this.officialHint()
      }
      // 题材条固定在浮层内容顶部，任何筛选结果下都保留（可随时改回「全部」）。
      this.genreStrip()
      // 官方命中 0 时只收起横向卡片，不收起提示行与题材条。
      if (this.filteredOfficials().length > 0) {
        this.officialCards()
      }

      if (this.items.length === 0) {
        this.emptyState()
      } else {
        Text('我的配方')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
          .width('100%')
          .margin({ bottom: SPACE.xs })
        if (this.filteredItems().length === 0) {
          // 有配方、只是当前题材命中 0：给可执行的提示，不留纯空白。
          Text('该题材下暂无配方，点「全部」查看其他')
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.captionSize)
            .fontColor(DARK.textSecondary)
            .width('100%')
            .padding({ top: SPACE.l, bottom: SPACE.l })
        } else {
          Grid() {
            ForEach(this.filteredItems(), (meta: PresetMeta) => {
              GridItem() {
                this.card(meta)
              }
            }, (meta: PresetMeta) => meta.id)
          }
          .columnsTemplate('1fr 1fr')
          .columnsGap(SPACE.m)
          .rowsGap(SPACE.m)
          .layoutWeight(1)
          .scrollBar(BarState.Off)
        }
      }

      if (this.selectedMeta() !== null) {
        Row() {
          Text(`套用「${this.selectedMeta()?.name ?? ''}」`)
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.captionSize)
            .fontColor(DARK.bgRaised)
            .height(44)
            .layoutWeight(1)
            .textAlign(TextAlign.Center)
            .backgroundColor(DARK.accent)
            .borderRadius(RADIUS.control)
            .onClick(() => {
              this.applySelected();
            })
        }
        .width('100%')
        .padding({ top: SPACE.s })
      }

      Row() {
        Text('导入配方')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.textSecondary)
          .height(40)
          .padding({ left: SPACE.m, right: SPACE.m })
          .responseRegion({ x: 0, y: -2, width: '100%', height: HIT })
          .onClick(() => {
            this.importPreset();
          })
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .padding({ top: SPACE.s, bottom: SPACE.s })
      .border({ width: { top: 1 }, color: { top: DARK.lineSubtle } })
    }
    .width('100%')
    .height('72%')
    .padding({ left: SPACE.l, right: SPACE.l })
    .alignItems(HorizontalAlign.Center)
    .backgroundColor(DARK.bgRaised)
    .borderRadius({ topLeft: RADIUS.sheetTop, topRight: RADIUS.sheetTop })
    .border({ width: 1, color: DARK.lineStrong })
  }
}
