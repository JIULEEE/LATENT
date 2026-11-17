/**
 * 做什么：外观（皮肤）选择器——四枚圆形色块（负片 / 暗袋 / 校样 / 灯箱）**排成一排**，
 *         点选后即时切换全站色板。不再使用会换行的文字 chip。
 * 依赖谁：theme/palettes（纯数据）、theme/active（活对象与偏好）、services/themeApply（系统层出口）。
 * 被谁用：pages/S6Settings 的「指南与显示偏好」卡。
 *
 * ★ 本组件只负责「选」与「生效」，不实现窗口/色档逻辑：系统层唯一出口是 applyAppTheme()。
 * ★ 颜色只用 DARK.* / paletteOf(...)，不写字面量；字号只用 TYPE.*。
 * ★ 一行四个圆：每项 layoutWeight(1)，圆 44×44，整项 72vp 高、整项可点（≥44×44 热区）。
 */
import { common } from '@kit.AbilityKit';
import { currentThemeId } from '../theme/active';
import { paletteOf, THEME_META } from '../theme/palettes';
import type { ThemeId, ThemeMeta } from '../theme/palettes';
import { applyAppTheme } from '../services/themeApply';
import { DARK, FONT_FAMILY, RADIUS, SPACE, TYPE } from '../theme/tokens';

/** 圆形色块直径 44vp：同时满足 ≥44×44 的单项热区。 */
const SWATCH_SIZE = 44;
/** 圆内主色示意点 14vp（视觉唯一用途是区分 accent）。 */
const SWATCH_DOT = 14;
/** 单项高度 72vp：44 圆 + 4 间距 + 一行 11fp 文字。 */
const SWATCH_ITEM_HEIGHT = 72;
/** 选中/未选中描边宽度。 */
const SWATCH_BORDER_SELECTED = 2;
const SWATCH_BORDER_IDLE = 1;

@ComponentV2
export struct ThemePicker {
  /** 区块标题；默认「外观」。 */
  @Param title: string = '外观';
  /** 区块副标题；传空串可隐藏。 */
  @Param sub: string = '选择编辑时的环境光';

  /** 当前生效皮肤；点击时同步更新，保证选中态立即重绘。 */
  @Local private selected: ThemeId = currentThemeId();

  /** 读屏文案：负片不标色温，按「自然」描述。 */
  private a11yText(meta: ThemeMeta): string {
    if (meta.id === 'negative') {
      return `${meta.name}，色温自然`;
    }
    return `${meta.name}，色温 ${meta.tempLabel}`;
  }

  /**
   * 选中一枚皮肤：只更新本组件选中态，并把其余全部交给 `applyAppTheme()` 这一个出口
   * （活色板 / AppStorage / 偏好 / 色档 / 窗口底色 / 系统栏都在那里做）。
   * 这里不再重复调用 applyTheme / saveThemeId，避免同一次选择写两遍。
   */
  private select(id: ThemeId): void {
    const context = getContext(this) as common.UIAbilityContext;
    this.selected = id;
    applyAppTheme(context, id);
  }

  /**
   * 单枚色块：外圆用皮肤 bgBase 做底、accentInk 做示意点，选中加 2vp accentInk 描边。
   * 整项（72vp 高）可点，热区 ≥44×44；文字单行不换行。
   */
  @Builder
  swatch(meta: ThemeMeta) {
    Column({ space: SPACE.xs }) {
      Stack() {
        Row()
          .width(SWATCH_DOT)
          .height(SWATCH_DOT)
          .borderRadius(SWATCH_DOT / 2)
          .backgroundColor(paletteOf(meta.id).accentInk)
      }
      .width(SWATCH_SIZE)
      .height(SWATCH_SIZE)
      .borderRadius(SWATCH_SIZE / 2)
      .backgroundColor(paletteOf(meta.id).bgBase)
      .border({
        width: this.selected === meta.id ? SWATCH_BORDER_SELECTED : SWATCH_BORDER_IDLE,
        color: this.selected === meta.id ? DARK.accentInk : DARK.lineSubtle
      })
      .alignContent(Alignment.Center)

      Text(meta.name)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(this.selected === meta.id ? DARK.textPrimary : DARK.textSecondary)
        .maxLines(1)
    }
    .layoutWeight(1)
    .height(SWATCH_ITEM_HEIGHT)
    .justifyContent(FlexAlign.Center)
    .accessibilityText(this.a11yText(meta))
    .onClick(() => {
      this.select(meta.id);
    })
  }

  build() {
    Column({ space: SPACE.s }) {
      Column({ space: SPACE.xs }) {
        Text(this.title)
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
          .letterSpacing(1.2)
          .width('100%')

        if (this.sub.length > 0) {
          Text(this.sub)
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.microSize)
            .fontColor(DARK.textTertiary)
            .width('100%')
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)

      Row({ space: SPACE.s }) {
        ForEach(THEME_META, (meta: ThemeMeta) => {
          this.swatch(meta);
        }, (meta: ThemeMeta) => meta.id)
      }
      .width('100%')
    }
    .width('100%')
    .padding(SPACE.l)
    .backgroundColor(DARK.bgSurface)
    .borderRadius(RADIUS.card)
    .alignItems(HorizontalAlign.Start)
  }
}
