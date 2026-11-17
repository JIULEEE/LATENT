/**
 * 做什么：编辑器材料卡片右上角「!」点开的材料详情（v0.33.0）。
 *         大图 + 分组 + 品牌名称 + 已支持/v1.1 徽标 + meta/desc，与市场详情是同一段话。
 * 依赖谁：model/marketData.ets（文案唯一真源）、theme/tokens。
 * 被谁用：pages/S2Editor 的胶片 / 边框 / 相纸三个页签（卡片行）。
 *
 * ★ 文案为什么不写在这里：`model/marketData.ets` 已经是 27 支胶片 / 7 种相纸 / 10 个边框的
 *   唯一副本（由 `engine-ohos/scripts/gen-market-data.py` 从设计稿 JSON 生成），
 *   这里若抄一份，市场页和编辑器就会各说一套。本组件只查表 + 排版。
 * ★ 大图的回退顺序与卡片一致：本机已渲染的成片 → `spk/covers/<prefix>_<id>.png` 素材图。
 *   两者都拿不到时保持空白（与卡片的「渲不出来」态同一套处理，不再另造占位图）。
 * ★ 为什么没有「跳市场并定位」：市场的类别/详情是 S7Market 的页内状态（`kind` / `detailId`），
 *   既没有路由参数也没有 AppStorage 通道，而本版不允许改 S7Market / MainPage，
 *   所以底部只保留「在市场中查看 · 市场 › 胶片 › 分组」这一行路径文案（见报告 §2 / §6）。
 */
import { DARK, FONT_FAMILY, RADIUS, SPACE, TYPE } from '../theme/tokens';
import { findMarketFilm, findMarketFrame, findMarketPaper } from '../model/marketData';

/** 大图高度：168vp ≈ 详情半屏的三分之一，再高就把 desc 顶出屏幕（小屏 640vp 仍放得下）。 */
const HERO_H = 168;
/** 边框素材是 320×400（0.8）的整幅片门，Contain 才不会被裁掉齿孔。 */
const FRAME_COVER_AR = 0.8;

@ComponentV2
export struct MaterialDetailSheet {
  /** 'film' | 'paper' | 'frame'：与 marketData 的三张表一一对应。 */
  @Require @Param kind: string;
  /** marketData 里的 id（胶片/相纸/边框同名字段）。不能叫 `id`：CustomComponent 基类已有 `id()` 属性方法。 */
  @Require @Param materialId: string;
  /** 本机已渲染的成片路径（裸路径，不要带 `file://`）；空串 → 退回 cover 素材图。 */
  @Param previewPath: string = '';
  /** 点右上角「关闭」或遮罩关闭。 */
  @Event onClose: () => void = () => {};

  /** 渲染图读失败（文件被 prune）：这一次会话内退回素材图，不再反复重试。 */
  @Local imgFailed: boolean = false;

  private prefix(): string {
    if (this.kind === 'paper') return 'paper';
    if (this.kind === 'frame') return 'frame';
    return 'film';
  }

  private kindLabel(): string {
    if (this.kind === 'paper') return '相纸';
    if (this.kind === 'frame') return '边框';
    return '胶片';
  }

  /** 品牌 + 名称（边框没有厂商，只写名称）。 */
  private titleText(): string {
    if (this.kind === 'film') {
      const film = findMarketFilm(this.materialId);
      return film === null ? '' : `${film.brand} ${film.name}`;
    }
    if (this.kind === 'paper') {
      const paper = findMarketPaper(this.materialId);
      return paper === null ? '' : `${paper.brand} ${paper.name}`;
    }
    const frame = findMarketFrame(this.materialId);
    return frame === null ? '' : frame.name;
  }

  /** 物理类别分组名（彩色负片 / 彩色相纸 / 135 画幅 …），市场列表头用的是同一个字段。 */
  private groupText(): string {
    if (this.kind === 'film') {
      const film = findMarketFilm(this.materialId);
      return film === null ? '' : film.group;
    }
    if (this.kind === 'paper') {
      const paper = findMarketPaper(this.materialId);
      return paper === null ? '' : paper.group;
    }
    const frame = findMarketFrame(this.materialId);
    return frame === null ? '' : frame.group;
  }

  private metaText(): string {
    if (this.kind === 'film') {
      const film = findMarketFilm(this.materialId);
      return film === null ? '' : film.meta;
    }
    if (this.kind === 'paper') {
      const paper = findMarketPaper(this.materialId);
      return paper === null ? '' : paper.meta;
    }
    const frame = findMarketFrame(this.materialId);
    return frame === null ? '' : frame.meta;
  }

  private descText(): string {
    if (this.kind === 'film') {
      const film = findMarketFilm(this.materialId);
      return film === null ? '' : film.desc;
    }
    if (this.kind === 'paper') {
      const paper = findMarketPaper(this.materialId);
      return paper === null ? '' : paper.desc;
    }
    const frame = findMarketFrame(this.materialId);
    return frame === null ? '' : frame.desc;
  }

  /** 开放状态徽标：边框全部可读，所以恒为「已支持」（与 S7Market.buildRow 的同一判据）。 */
  private available(): boolean {
    if (this.kind === 'film') {
      const film = findMarketFilm(this.materialId);
      return film !== null && film.available;
    }
    if (this.kind === 'paper') {
      const paper = findMarketPaper(this.materialId);
      return paper !== null && paper.available;
    }
    return true;
  }

  private tagText(): string {
    return this.available() ? '已支持' : 'v1.1';
  }

  private coverPath(): string {
    return `spk/covers/${this.prefix()}_${this.materialId}.png`;
  }

  @Builder
  hero() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.previewPath.length > 0 && !this.imgFailed) {
        // 沙箱裸路径 Image 不认，必须补 `file://`（同 S2Editor 的 framePreviewSrc）。
        Image(`file://${this.previewPath}`)
          .width('100%')
          .height('100%')
          .objectFit(this.kind === 'frame' ? ImageFit.Contain : ImageFit.Cover)
          .backgroundColor(DARK.bgBase)
          .onError(() => {
            this.imgFailed = true;
          })
      } else {
        Image($rawfile(this.coverPath()))
          .width('100%')
          .height('100%')
          .objectFit(this.kind === 'frame' ? ImageFit.Contain : ImageFit.Cover)
          .backgroundColor(DARK.bgBase)
      }
    }
    .width('100%')
    .height(HERO_H)
    .borderRadius(RADIUS.card)
    .clip(true)
    .border({ width: 1, color: DARK.lineSubtle })
  }

  build() {
    Column({ space: SPACE.m }) {
      // 抓握条 + 标题 + 关闭：自绘浮层没有系统 sheet 的 ✕，这里自己给一颗。
      Row() {
        Text('材料详情')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.textTertiary)
          .layoutWeight(1)
        Text('关闭')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.accentInk)
          .height(32)
          .padding({ left: SPACE.m, right: SPACE.m })
          .responseRegion({ x: 0, y: -6, width: '100%', height: 44 })
          .onClick(() => {
            this.onClose();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      this.hero()

      Row() {
        Text(this.titleText())
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.titleSize)
          .fontColor(DARK.textPrimary)
          .fontWeight(FontWeight.Medium)
          .layoutWeight(1)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        // 徽标与市场详情同款：细描边小胶囊，不动用 accent（它不是操作）。
        Text(this.tagText())
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
          .padding({ left: SPACE.xs, right: SPACE.xs, top: 1, bottom: 1 })
          .borderRadius(2)
          .border({ width: 1, color: DARK.lineSubtle })
          .margin({ left: SPACE.s })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Row({ space: SPACE.s }) {
        Text(this.groupText())
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textSecondary)
          .padding({ left: SPACE.xs, right: SPACE.xs, top: 1, bottom: 1 })
          .borderRadius(2)
          .backgroundColor(DARK.bgSurface)
        Text(this.metaText())
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textSecondary)
          .layoutWeight(1)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Text(this.descText())
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.captionSize)
        .fontColor(DARK.textSecondary)
        .lineHeight(TYPE.captionLine)
        .width('100%')

      Row({ space: SPACE.xs }) {
        Text('在市场中查看')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textSecondary)
        Text(`市场 › ${this.kindLabel()} › ${this.groupText()}`)
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .height(28)
      .padding({ top: SPACE.s })
      .alignItems(VerticalAlign.Center)
      .border({ width: { top: 1 }, color: { top: DARK.lineSubtle } })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ left: SPACE.l, right: SPACE.l, top: SPACE.m, bottom: SPACE.l })
  }
}
