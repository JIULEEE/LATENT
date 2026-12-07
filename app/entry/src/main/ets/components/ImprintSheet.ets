/**
 * 做什么：S2 编辑器「日期背印」内联参数面板（ImprintDeckPanel）与半屏设置浮层（ImprintModalSheet）。
 * 依赖谁：viewmodels/EditorVM、components/PrintSlider、components/GlassTopBar、
 *         model/frameParams、model/editorGuide、theme/tokens、theme/layout。
 * 被谁用：pages/S2Editor.ets（paramDeck 内联槽位 + imprintLayer 自绘半屏浮层）。
 */
import { EditorVM } from '../viewmodels/EditorVM';
import { PrintSlider } from './PrintSlider';
import { safeBottomInset } from './GlassTopBar';
import { findGuideEntry, findGuideEntryByKey } from '../model/editorGuide';
import {
  FRAME_FORMATS,
  FrameFormat,
  FrameKey,
  frameNeutralUiOf,
  frameSpecOf
} from '../model/frameParams';
import { EDITOR, PILL } from '../theme/layout';
import { DARK, FONT_FAMILY, FONT_TABULAR, RADIUS, SPACE, TYPE } from '../theme/tokens';

/** 背印默认日期（引擎 lcd 七段只认数字/空格/撇号，所以格式一律不带中文与斜杠）＝2026-09-28。 */
export const DEFAULT_DATE_TEXT = "'26 9 28";
/** v0.46.0 / FR-135：背印二级药丸（下标 = imprintSub）。 */
export const IMPRINT_SUB_LABELS: string[] = ['开关', '格式', '位置', '字号', '亮度', '边距'];

const PILL_H = PILL.height;
const PILL_R = PILL.radius;
const PILL_FONT = PILL.fontSize;
const PILL_PAD = PILL.padH;
const PILL_GAP = PILL.gap;
const PILL_ROW_H = EDITOR.pillRowH;
const DECK_IMPRINT_SLOT_H = EDITOR.imprintSlotH;
const DECK_IMPRINT_GAP = EDITOR.imprintGap;

function pillLineOn(): ResourceColor { return Color.Transparent; }
function pillLineOff(): string { return DARK.lineStrong; }
function pillTextOn(): string { return DARK.pillText; }
function pillTextOff(): string { return DARK.textSecondary; }
function pillFillOn(): string { return DARK.pillFill; }
function pillFillOff(): string { return DARK.wash; }

/** 三种日期写法都用 lcd 七段能画的字符（数字/空格/撇号），否则引擎直接跳过该字。 */
export function datePresets(): string[] {
  return [DEFAULT_DATE_TEXT, "'26 09 28", '26 9 28'];
}

/** v0.45.4 / FR-134：每个日期写法下方的 11fp 快捷说明（用途 / 快慢），与 datePresets() 同序。 */
export function dateFormatHints(): string[] {
  return ['默认 · 快', '补零 · 规整', '无撇号 · 简洁'];
}

export function dateCornerIds(): string[] {
  return ['br', 'bl', 'tr', 'tl'];
}

export function dateCornerLabels(): string[] {
  return ['右下', '左下', '右上', '左上'];
}

/** 引擎 in-frame 字形高 h = 1.3 × k mm（lcd 面）→ 0.7 / 1.0 / 1.6 ≈ 0.9 / 1.3 / 2.1 mm。 */
export function dateSizePresets(): number[] {
  return [0.7, 1.0, 1.6];
}

export function dateSizeLabels(): string[] {
  return ['小', '中', '大'];
}

/** 曝光 e = kMidGrey × 2^ev：ev 3.5 是白字基准，1.5 发灰、5.5 烛死（片边也更咬）。 */
export function dateEvPresets(): number[] {
  return [1.5, 3.5, 5.5];
}

export function dateEvLabels(): string[] {
  return ['暗', '标准', '亮'];
}

/** 没写字时给个看得见的默认值（引擎拿空串不画）。 */
export function imprintText(vm: EditorVM): string {
  const text: string = vm.frame.date_imprint_text;
  return text.length > 0 ? text : DEFAULT_DATE_TEXT;
}

export function imprintSummary(vm: EditorVM): string {
  if (!vm.frameOn('date_imprint_active')) {
    return vm.frameSupported ? '片边日期字码 · 可设格式/位置/字号' : '当前引擎未启用背印';
  }
  const corners: string[] = dateCornerIds();
  const corner: number = corners.indexOf(vm.frame.date_imprint_corner);
  const sizes: number[] = dateSizePresets();
  const size: number = sizes.indexOf(vm.frame.date_imprint_size);
  return `${imprintText(vm)} · ${corner >= 0 ? dateCornerLabels()[corner] : '右下'} · ` +
    `${size >= 0 ? dateSizeLabels()[size] : '中'}`;
}

function imprintFormatName(fmt: FrameFormat): string {
  if (fmt.id === '135_xpan') return 'Xpan';
  if (fmt.id === '135') return '135';
  return fmt.label;
}

/** 比例文案：≥2 保留两位（2.71 / 2.00 / 3.00），否则一位（1.5 / 1.0）。 */
function ratioText(ratio: number): string {
  return ratio >= 2 ? ratio.toFixed(2) : ratio.toFixed(1);
}

function imprintFormats(): FrameFormat[] {
  const out: FrameFormat[] = [];
  for (let i = 0; i < FRAME_FORMATS.length; i++) {
    const f = FRAME_FORMATS[i];
    if (f.id === '135' || f.id === '135_xpan' || f.id === '120_6x6') out.push(f);
  }
  return out;
}

function hasImprintHelp(label: string): boolean {
  return findGuideEntryByKey(label) !== null || findGuideEntry(label) !== null;
}

/**
 * 背印内联参数区（内容槽 64vp + 二级药丸行 50vp），内部维护 `imprintSub`。
 */
@ComponentV2
export struct ImprintDeckPanel {
  @Require @Param vm: EditorVM;
  @Event onOpenModal: () => void = () => {};
  @Event tapAllowed: (key: string) => boolean = () => true;

  /** v0.46.0：背印内联二级参数（0 开关 / 1 格式 / 2 位置 / 3 字号 / 4 亮度 / 5 边距）。 */
  @Local imprintSub: number = 1;

  private imprintFormatOn(fmt: FrameFormat): boolean {
    return this.vm.frame.overscan_format === fmt.id;
  }

  private commitInline(key: FrameKey, value: number | string): void {
    this.vm.setFrameDraft(key, value);
    this.vm.commitFrame();
  }

  /** v0.46.0 / FR-135：背印二级药丸行 = 开关 / 格式 / 位置 / 字号 / 亮度 / 边距。 */
  @Builder
  imprintPills() {
    Row({ space: PILL_GAP }) {
      Row({ space: 4 }) {
        SymbolGlyph($r('sys.symbol.sun_max'))
          .fontSize(12)
          .fontColor([this.vm.frameOn('date_imprint_active') ? DARK.textPrimary : pillTextOff()])
        Text('开关')
          .fontFamily(FONT_FAMILY)
          .fontSize(PILL_FONT)
          .fontColor(this.vm.frameOn('date_imprint_active') ? DARK.textPrimary : pillTextOff())
        Text(this.vm.frameOn('date_imprint_active') ? '开' : '关')
          .fontFamily(FONT_FAMILY)
          .fontFeature(FONT_TABULAR)
          .fontSize(9)
          .fontColor(this.vm.frameOn('date_imprint_active') ? DARK.textTertiary : pillTextOff())
      }
      .height(PILL_H)
      .padding({ left: PILL_PAD, right: PILL_PAD })
      .borderRadius(PILL_R)
      .backgroundColor(this.vm.frameOn('date_imprint_active') ? DARK.wash : pillFillOff())
      .border({
        width: 1,
        color: this.vm.frameOn('date_imprint_active') ? DARK.lineStrong : pillLineOff()
      })
      .alignItems(VerticalAlign.Center)
      .responseRegion({ x: 0, y: -8, width: '100%', height: 44 })
      .onClick(() => {
        if (!this.tapAllowed('imprint:switch')) return;
        const on = !this.vm.frameOn('date_imprint_active');
        this.vm.setFrameDraft('date_imprint_active', on);
        if (on && this.vm.frame.date_imprint_text.length === 0) {
          this.vm.setFrameDraft('date_imprint_text', DEFAULT_DATE_TEXT);
        }
        this.vm.commitFrame();
      })

      ForEach(IMPRINT_SUB_LABELS, (label: string, index: number) => {
        if (index > 0) {
          Text(label)
            .fontFamily(FONT_FAMILY)
            .fontSize(PILL_FONT)
            .fontColor(this.imprintSub === index ? pillTextOn() : pillTextOff())
            .height(PILL_H)
            .padding({ left: PILL_PAD, right: PILL_PAD })
            .borderRadius(PILL_R)
            .backgroundColor(this.imprintSub === index ? pillFillOn() : pillFillOff())
            .border({ width: 1, color: this.imprintSub === index ? pillLineOn() : pillLineOff() })
            .textAlign(TextAlign.Center)
            .maxLines(1)
            .responseRegion({ x: 0, y: -8, width: '100%', height: 44 })
            .onClick(() => {
              this.imprintSub = index;
            })
        }
      }, (label: string) => `is:${label}`)
    }
    .width('100%')
    .height(PILL_ROW_H)
    .alignItems(VerticalAlign.Center)
  }

  /** 背印内容槽（64vp）：开关摘要 / 3 张格式卡 / 位置 / 字号 / 亮度 / 边距入口。 */
  @Builder
  imprintContent() {
    if (this.imprintSub === 0) {
      Row({ space: SPACE.m }) {
        Text(imprintSummary(this.vm))
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.textSecondary)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })

        Toggle({ type: ToggleType.Switch, isOn: this.vm.frameOn('date_imprint_active') })
          .selectedColor(DARK.accent)
          .onChange((on: boolean) => {
            if (!this.tapAllowed('imprint:switch:row')) return;
            this.vm.setFrameDraft('date_imprint_active', on);
            if (on && this.vm.frame.date_imprint_text.length === 0) {
              this.vm.setFrameDraft('date_imprint_text', DEFAULT_DATE_TEXT);
            }
            this.vm.commitFrame();
          })
      }
      .width('100%')
      .height(40)
    } else if (this.imprintSub === 1) {
      Row({ space: PILL_GAP }) {
        ForEach(imprintFormats(), (fmt: FrameFormat, index: number) => {
          this.imprintFormatCard(fmt, index)
        }, (fmt: FrameFormat) => fmt.id)
      }
      .width('100%')
      .height(64)
      .alignItems(VerticalAlign.Center)
    } else if (this.imprintSub === 2) {
      this.imprintPlacementRow()
    } else if (this.imprintSub === 3) {
      this.imprintOptionRow(dateSizeLabels(),
        dateSizePresets().indexOf(this.vm.frame.date_imprint_size), (index: number) => {
          this.commitInline('date_imprint_size', dateSizePresets()[index]);
        })
    } else if (this.imprintSub === 4) {
      this.imprintOptionRow(dateEvLabels(),
        dateEvPresets().indexOf(this.vm.frame.date_imprint_ev), (index: number) => {
          this.commitInline('date_imprint_ev', dateEvPresets()[index]);
        })
    } else {
      Row({ space: SPACE.m }) {
        Column({ space: 2 }) {
          Text(`水平 ${this.vm.frame.date_imprint_inset_x.toFixed(1)} mm · 垂直 ${this.vm.frame.date_imprint_inset_y.toFixed(1)} mm`)
            .fontFamily(FONT_FAMILY)
            .fontFeature(FONT_TABULAR)
            .fontSize(TYPE.captionSize)
            .fontColor(DARK.textPrimary)
            .maxLines(1)
          Text('字码距片门边缘的距离')
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.microSize)
            .fontColor(DARK.textTertiary)
            .maxLines(1)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Text('设置')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.accentInk)
          .padding({ left: SPACE.m, right: SPACE.m })
          .height(28)
          .borderRadius(RADIUS.control)
          .border({ width: 1, color: DARK.accentInk })
          .responseRegion({ x: 0, y: -8, width: '100%', height: 44 })
          .onClick(() => {
            if (!this.tapAllowed('imprint:inset')) return;
            this.onOpenModal();
          })
      }
      .width('100%')
      .height(48)
      .alignItems(VerticalAlign.Center)
    }
  }

  /** v0.48.0：背印位置 = 四角（frame）+ 片边（rebate），单行横滑。 */
  @Builder
  imprintPlacementRow() {
    Scroll() {
      Row({ space: PILL_GAP }) {
        ForEach(dateCornerIds(), (id: string, index: number) => {
          this.imprintChip(dateCornerLabels()[index],
            this.vm.frame.date_imprint_placement === 'frame' && this.vm.frame.date_imprint_corner === id,
            () => {
              this.vm.setFrameDraft('date_imprint_placement', 'frame');
              this.commitInline('date_imprint_corner', id);
            })
        }, (id: string) => `pc:${id}`)
        this.imprintChip('片边', this.vm.frame.date_imprint_placement === 'rebate', () => {
          this.commitInline('date_imprint_placement', 'rebate');
        })
      }
      .height(PILL_ROW_H)
      .alignItems(VerticalAlign.Center)
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .width('100%')
    .height(PILL_ROW_H)
  }

  /** 背印的位置 / 字号 / 亮度：一行 28vp 药丸（与前两级同一套语言）。 */
  @Builder
  imprintOptionRow(labels: string[], selected: number, onPick: (index: number) => void) {
    Row({ space: PILL_GAP }) {
      ForEach(labels, (label: string, index: number) => {
        Text(label)
          .fontFamily(FONT_FAMILY)
          .fontSize(PILL_FONT)
          .fontColor(selected === index ? pillTextOn() : pillTextOff())
          .height(PILL_H)
          .padding({ left: PILL_PAD, right: PILL_PAD })
          .borderRadius(PILL_R)
          .backgroundColor(selected === index ? pillFillOn() : pillFillOff())
          .border({ width: 1, color: selected === index ? pillLineOn() : pillLineOff() })
          .textAlign(TextAlign.Center)
          .maxLines(1)
          .responseRegion({ x: 0, y: -8, width: '100%', height: 44 })
          .onClick(() => {
            onPick(index);
          })
      }, (label: string) => `io:${label}`)
    }
    .width('100%')
    .height(PILL_ROW_H)
    .alignItems(VerticalAlign.Center)
  }

  /** v0.46.0 / FR-135：背印格式卡（104×60）：`名称 · 1:比例`，比例按 FRAME_FORMATS 现算。 */
  @Builder
  imprintFormatCard(fmt: FrameFormat, index: number) {
    Column({ space: 3 }) {
      Text(imprintFormatName(fmt))
        .fontFamily(FONT_FAMILY)
        .fontSize(12)
        // token-exempt：选中底色 pillFill 在父卡片 Column 上（见本 builder 末尾），不在本条链。
        .fontColor(this.imprintFormatOn(fmt) ? DARK.pillText : DARK.textPrimary)
        .maxLines(1)
      Text(`${imprintFormatName(fmt)} · 1:${ratioText(fmt.ratio)}`)
        .fontFamily(FONT_FAMILY)
        .fontFeature(FONT_TABULAR)
        .fontSize(9)
        // token-exempt：同上，底色在父卡片 Column 上。
        .fontColor(this.imprintFormatOn(fmt) ? DARK.pillText : DARK.textTertiary)
        .maxLines(1)
    }
    .width(104)
    .height(60)
    .justifyContent(FlexAlign.Center)
    .borderRadius(RADIUS.card)
    .backgroundColor(this.imprintFormatOn(fmt) ? DARK.pillFill : pillFillOff())
    .border({ width: 1, color: this.imprintFormatOn(fmt) ? pillLineOn() : pillLineOff() })
    .onClick(() => {
      if (!this.tapAllowed(`imprint:fmt:${index}`)) return;
      this.vm.setFrameDraft('overscan_format', fmt.id);
      this.vm.commitFrame();
    })
  }

  @Builder
  imprintChip(label: string, selected: boolean, onTap: () => void) {
    Text(label)
      .fontFamily(FONT_FAMILY)
      .fontFeature(FONT_TABULAR)
      .fontSize(TYPE.microSize)
      .fontColor(selected ? DARK.onAccent : DARK.textPrimary)
      .maxLines(1)
      .textAlign(TextAlign.Center)
      .padding({ left: SPACE.m, right: SPACE.m })
      .height(32)
      .borderRadius(RADIUS.pill)
      .backgroundColor(selected ? DARK.accent : DARK.wash)
      .border({ width: 1, color: selected ? DARK.accentInk : DARK.lineStrong })
      .responseRegion({ x: 0, y: -6, width: '100%', height: 44 })
      .onClick(() => {
        if (!this.tapAllowed(`imprint:${label}`)) return;
        onTap();
      })
  }

  build() {
    Column({ space: DECK_IMPRINT_GAP }) {
      Row() {
        this.imprintContent()
      }
      .width('100%')
      .height(DECK_IMPRINT_SLOT_H)
      .justifyContent(FlexAlign.Center)

      this.imprintPills()
    }
    .width('100%')
  }
}

/**
 * 日期背印半屏设置浮层内容（自绘遮罩由页面层 `imprintLayer()` 包装）。
 */
@ComponentV2
export struct ImprintModalSheet {
  @Require @Param vm: EditorVM;
  @Event onClose: () => void = () => {};
  @Event onOpenHelp: (label: string) => void = () => {};
  @Event tapAllowed: (key: string) => boolean = () => true;

  /** 背印某项的提交：写草稿 → 提交 SHOOT（重渲染）→ 关面板（渲染期整页上锁）。 */
  private commitImprint(key: FrameKey, value: number | string): void {
    this.vm.setFrameDraft(key, value);
    this.vm.commitFrame();
    this.onClose();
  }

  /** v0.48.0：浮层内改背印项不关面板（连续调位置 / 边距）。 */
  private commitFrameValue(key: FrameKey, value: number | string): void {
    this.vm.setFrameDraft(key, value);
    this.vm.commitFrame();
  }

  @Builder
  imprintChip(label: string, selected: boolean, onTap: () => void) {
    Text(label)
      .fontFamily(FONT_FAMILY)
      .fontFeature(FONT_TABULAR)
      .fontSize(TYPE.microSize)
      .fontColor(selected ? DARK.onAccent : DARK.textPrimary)
      .maxLines(1)
      .textAlign(TextAlign.Center)
      .padding({ left: SPACE.m, right: SPACE.m })
      .height(32)
      .borderRadius(RADIUS.pill)
      .backgroundColor(selected ? DARK.accent : DARK.wash)
      .border({ width: 1, color: selected ? DARK.accentInk : DARK.lineStrong })
      .responseRegion({ x: 0, y: -6, width: '100%', height: 44 })
      .onClick(() => {
        if (!this.tapAllowed(`imprint:${label}`)) return;
        onTap();
      })
  }

  @Builder
  imprintChip2(label: string, hint: string, selected: boolean, onTap: () => void) {
    Column({ space: 1 }) {
      Text(label)
        .fontFamily(FONT_FAMILY)
        .fontFeature(FONT_TABULAR)
        .fontSize(TYPE.microSize)
        .fontColor(selected ? DARK.onAccent : DARK.textPrimary)
        .maxLines(1)
        .textAlign(TextAlign.Center)
      Text(hint)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .lineHeight(TYPE.microLine)
        .fontColor(selected ? DARK.onAccent : DARK.textTertiary)
        .maxLines(1)
        .textAlign(TextAlign.Center)
    }
    .constraintSize({ minWidth: 96 })
    .padding({ left: SPACE.s, right: SPACE.s, top: 5, bottom: 5 })
    .borderRadius(RADIUS.pill)
    .backgroundColor(selected ? DARK.accent : DARK.wash)
    .border({ width: 1, color: selected ? DARK.accentInk : DARK.lineStrong })
    .responseRegion({ x: 0, y: -3, width: '100%', height: 44 })
    .onClick(() => {
      if (!this.tapAllowed(`imprint:${label}`)) return;
      onTap();
    })
  }

  @Builder
  helpBadge(label: string) {
    Column() {
      Text('!')
        .fontFamily(FONT_FAMILY)
        .fontSize(12)
        .fontColor(DARK.textTertiary)
    }
    .width(15)
    .height(15)
    .borderRadius(8)
    .backgroundColor(DARK.wash)
    .justifyContent(FlexAlign.Center)
    .responseRegion({ x: -14, y: -14, width: 44, height: 44 })
    .accessibilityText(`参数说明：${label}`)
    .onClick(() => {
      if (!this.tapAllowed(`help:${label}`)) return;
      this.onOpenHelp(label);
    })
  }

  @Builder
  imprintGroupTitle(title: string, help: string) {
    Row({ space: 5 }) {
      Text(title)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textTertiary)
      if (hasImprintHelp(help)) {
        this.helpBadge(help)
      }
    }
    .width('100%')
    .margin({ top: SPACE.s })
  }

  build() {
    Column() {
      Row() {
        Text('日期背印')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.bodySize)
          .fontColor(DARK.textPrimary)
        Blank()
        Text('完成')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.accentInk)
          .height(32)
          .padding({ left: SPACE.m, right: SPACE.m })
          .responseRegion({ x: 0, y: -6, width: '100%', height: 44 })
          .onClick(() => {
            if (!this.tapAllowed('imprint:done')) return;
            this.onClose();
          })
      }
      .width('100%')

      this.imprintGroupTitle('格式', '背印格式')
      Row({ space: SPACE.s }) {
        ForEach(datePresets(), (value: string, index: number) => {
          this.imprintChip2(value, dateFormatHints()[index],
            imprintText(this.vm) === value, () => {
              this.commitImprint('date_imprint_text', value);
            })
        }, (value: string) => value)
      }
      .width('100%')

      this.imprintGroupTitle('位置', '背印位置')
      Row({ space: SPACE.s }) {
        ForEach(dateCornerIds(), (id: string, index: number) => {
          this.imprintChip(dateCornerLabels()[index],
            this.vm.frame.date_imprint_placement === 'frame' && this.vm.frame.date_imprint_corner === id,
            () => {
              this.vm.setFrameDraft('date_imprint_placement', 'frame');
              this.commitFrameValue('date_imprint_corner', id);
            })
        }, (id: string) => id)
        this.imprintChip('片边', this.vm.frame.date_imprint_placement === 'rebate', () => {
          this.commitFrameValue('date_imprint_placement', 'rebate');
        })
      }
      .width('100%')

      this.imprintGroupTitle('边距', '背印边距')
      PrintSlider({
        compact: true,
        rowMode: true,
        spec: frameSpecOf('date_imprint_inset_x'),
        value: this.vm.frameNum('date_imprint_inset_x'),
        neutralUi: frameNeutralUiOf(frameSpecOf('date_imprint_inset_x')),
        onDraft: (value: number) => {
          this.vm.setFrameDraft('date_imprint_inset_x', value);
        },
        onCommit: () => {
          this.vm.commitFrame();
        }
      })
      PrintSlider({
        compact: true,
        rowMode: true,
        spec: frameSpecOf('date_imprint_inset_y'),
        value: this.vm.frameNum('date_imprint_inset_y'),
        neutralUi: frameNeutralUiOf(frameSpecOf('date_imprint_inset_y')),
        onDraft: (value: number) => {
          this.vm.setFrameDraft('date_imprint_inset_y', value);
        },
        onCommit: () => {
          this.vm.commitFrame();
        }
      })

      this.imprintGroupTitle('字号', '背印字号')
      Row({ space: SPACE.s }) {
        ForEach(dateSizePresets(), (value: number, index: number) => {
          this.imprintChip(dateSizeLabels()[index],
            this.vm.frame.date_imprint_size === value, () => {
              this.commitImprint('date_imprint_size', value);
            })
        }, (value: number) => `${value}`)
      }
      .width('100%')

      this.imprintGroupTitle('亮度', '背印亮度')
      Row({ space: SPACE.s }) {
        ForEach(dateEvPresets(), (value: number, index: number) => {
          this.imprintChip(dateEvLabels()[index],
            this.vm.frame.date_imprint_ev === value, () => {
              this.commitImprint('date_imprint_ev', value);
            })
        }, (value: number) => `${value}`)
      }
      .width('100%')

      Text('颜色由胶片决定（引擎无颜色键）；点阵/数据背与 120 片边需开透扫，本版未开放')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textTertiary)
        .width('100%')
        .margin({ top: SPACE.m })
    }
    .width('100%')
    .padding({ left: SPACE.pageH, right: SPACE.pageH, top: SPACE.l, bottom: Math.max(SPACE.xl, safeBottomInset()) })
    .backgroundColor(DARK.bgRaised)
    .borderRadius({ topLeft: RADIUS.sheetTop, topRight: RADIUS.sheetTop })
    .border({ width: 1, color: DARK.lineStrong })
  }
}
