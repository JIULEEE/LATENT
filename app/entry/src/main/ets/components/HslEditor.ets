/**
 * 做什么：HSL 八带控件（Sprint B2-3 / v0.41.0）——调色页签「HSL」组用。
 * 依赖谁：theme/tokens、model/gradeParams（`HSL_BAND_*` / `HSL_SPECS` / `hslToArray` 顺序）。
 * 被谁用：pages/S2Editor 的 `hslDeck()`。
 *
 * 形状（设计文档 §10 的 84vp 定高不许破）：
 * - 第一行 20vp：8 个色块（红橙黄绿青蓝紫品红，一圈 18vp 圆）+ 右侧「重置本带」；
 * - 第二行 60vp：三支 compact PrintSlider（色相 ±30° / 饱和 −100…100 / 明度 −100…100）；
 * - 合计 20 + 2 + 60 = 82 ≤ 84，切 chip 时照片不会被顶动。
 *
 * 三条规矩（与 CurveEditor / LGG 组完全一致）：
 * ① 组件**不持有参数**：24 个数由父级（VM）单一真值持有，这里只读 `values`；
 * ② 拖动只回调 `onDraft`（VM 只改草稿、不渲染），松手 `onCommit` → 80 ms 防抖 → 只重跑调色；
 * ③ 夹取只在 `model/gradeParams`（`withHslBand` / `clampHsl`）一处，组件不写第二份。
 * ★ 带边界是**线性混合**（见 native `band_weights`）：所以这里**不能**给色块加"选中即硬切"
 *   的暗示——色块只表示"我要调哪一带"，画面上的过渡由色相角连续插值决定。
 */
import { DARK, FONT_FAMILY, SPACE, TYPE } from '../theme/tokens';
import { PrintSlider } from './PrintSlider';
import {
  HSL_ATTRS,
  HSL_ATTR_LABELS,
  HSL_BAND_LABELS,
  HSL_BAND_SWATCH,
  HslAttr,
  HslParamSpec,
  hslSpecOf
} from '../model/gradeParams';

/** 色块直径（vp）：一行 8 个 + 4 的间距 ≈ 218，右侧还留得下「重置本带」。 */
const SWATCH = 18;
/** 色块外框（命中区）：26×20 —— 与 LGG 组 16vp 的标题行同一量级，不额外吃高度。 */
const SWATCH_BOX_W = 26;
const SWATCH_BOX_H = 20;
/** 8 个带的下标：ForEach 只吃现成数组，不在 build 里现算（ArkTS 的 ForEach 数据源必须是稳定数组）。 */
const BAND_INDEXES: number[] = [0, 1, 2, 3, 4, 5, 6, 7]; // 长度 = HSL_BAND_COUNT

@ComponentV2
export struct HslEditor {
  /** 正在编辑的带（0…7，顺序见 `HSL_BAND_KEYS`）。**不要在这里改**：点击走 onSelect。 */
  @Require @Param band: number;
  /** 24 个数（`hslToArray()` 的顺序：band 大序 × hue/sat/lum）。只读。 */
  @Require @Param values: number[];
  /** 8 个「本带改过没」（父级用 `isNeutralHslBand` 算好）：只影响色块的描边与「重置」的可用感。 */
  @Require @Param changed: boolean[];
  /** 选带。 */
  @Event onSelect: (band: number) => void = () => {};
  /** 拖动中：带 + 属性 + UI 值（不渲染）。 */
  @Event onDraft: (band: number, attr: string, ui: number) => void = () => {};
  /** 松手：提交（防抖重跑调色）。 */
  @Event onCommit: () => void = () => {};
  /** 重置本带（三个属性一起回中性，点一下就提交）。 */
  @Event onReset: (band: number) => void = () => {};

  /** 第 band 带的某个属性（越界一律 0：老配方/老快照可能是空数组）。 */
  private valueAt(attr: HslAttr): number {
    const idx = this.band * 3 + (attr === 'hue' ? 0 : attr === 'sat' ? 1 : 2);
    const v = idx >= 0 && idx < this.values.length ? this.values[idx] : 0;
    return Number.isFinite(v) ? v : 0;
  }

  private isChanged(band: number): boolean {
    return band >= 0 && band < this.changed.length && this.changed[band];
  }

  /** 色块描边：选中 = 琥珀实线（2vp），改过 = 淡琥珀 1vp，其余 = 无。 */
  private ringColor(band: number): string {
    if (band === this.band) return DARK.accent;
    return this.isChanged(band) ? DARK.accentPressed : '#00000000';
  }

  private ringWidth(band: number): number {
    if (band === this.band) return 2;
    return this.isChanged(band) ? 1 : 0;
  }

  @Builder
  bandChip(band: number) {
    Column() {
      Circle()
        .width(SWATCH)
        .height(SWATCH)
        .fill(HSL_BAND_SWATCH[band])
        // 中性带压暗一点：一眼看出"这条带还没动过"，不需要额外的文字图例。
        .opacity(this.isChanged(band) ? 1 : 0.62)
    }
    .width(SWATCH_BOX_W)
    .height(SWATCH_BOX_H)
    .justifyContent(FlexAlign.Center)
    .borderRadius(SWATCH_BOX_H / 2)
    .borderWidth(this.ringWidth(band))
    .borderColor(this.ringColor(band))
    .responseRegion({ x: 0, y: -12, width: 44, height: 44 })
    .onClick(() => {
      this.onSelect(band);
    })
    .accessibilityText(`${HSL_BAND_LABELS[band]}带`)
    .accessibilityDescription(`调${HSL_BAND_LABELS[band]}带的色相、饱和、明度`)
  }

  build() {
    Column({ space: 2 }) {
      // 第一行：选带 + 重置本带。
      Row({ space: SPACE.xs }) {
        ForEach(BAND_INDEXES, (band: number) => {
            this.bandChip(band)
          }, (band: number) => `hsl-band-${band}`)
        // 「重置本带」靠右：本带中性时只是灰字（点了也没事，VM 会早退），
        // 不置灰成 disabled —— 那会让整行在切换带时抖动。
        Blank()
        Text('重置本带')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(this.isChanged(this.band) ? DARK.accent : DARK.textTertiary)
          .height(SWATCH_BOX_H)
          .padding({ left: SPACE.xs, right: SPACE.xs })
          .responseRegion({ x: 0, y: -12, width: '100%', height: 44 })
          .onClick(() => {
            this.onReset(this.band);
          })
      }
      .width('100%')
      .height(SWATCH_BOX_H)

      // 第二行：三支 compact 滑杆（高度账 20 + 2 + 60 = 82 ≤ 84）。
      Row({ space: SPACE.xs }) {
        ForEach(HSL_ATTRS, (attr: HslAttr) => {
          // 外面套一层 Column 才敢 layoutWeight：PrintSlider 自己写着 width('100%')，
          // 两个宽度约束直接压在一起会打架（与 lggDeck 同一条理由）。
          Column() {
            PrintSlider({
              compact: true,
              spec: hslSpecOf(attr),
              value: this.valueAt(attr),
              neutralUi: 0,
              showHelp: false,
              onDraft: (value: number) => {
                this.onDraft(this.band, attr, value);
              },
              onCommit: () => {
                this.onCommit();
              }
            })
          }
          .layoutWeight(1)
          .height(60)
        }, (attr: HslAttr) => `hsl-${attr}`)
      }
      .width('100%')
      .height(60)
    }
    .width('100%')
  }
}
