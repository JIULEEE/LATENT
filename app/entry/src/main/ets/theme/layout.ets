/**
 * 做什么：**布局几何的单一来源**（设计文档 §1 冻结表的代码出口）。
 *
 * 为什么要有这个文件：v0.54.0 审计（设计文档 §0）发现同一个几何量在页面里有 2–9 份
 * 写法 —— 药丸 9 种、页签 6 种、圆钮两套（`TOP_BTN` / `BTN_ROUND` 都是 38）、
 * deck 高度有 196 / 200 / 210 / 228 四种说法。代理每轮改到哪份就按哪份改，这就是「底栏
 * 高度一改就动」的根因。
 *
 * 规矩（设计文档 §3）：**页面里不许再出现这些数字**。要改尺寸，先改本文件的常量，
 * 报告里写清影响范围，再改调用点。`X / 2` 这类推导只允许出现在本文件内。
 *
 * 依赖谁：theme/tokens（只有 SPACE / RADIUS 级别的依赖，不反向依赖页面）。
 * 被谁用：pages/S2Editor.ets、pages/MainPage.ets、components/GlassBottomTail.ets 的调用方。
 *
 * 注意：ArkTS 1.1 不支持 `as const`（arkts-no-as-const）也不允许无类型对象字面量，
 * 所以每个常量组都是一个显式 interface + 带类型的 const。
 */

/** 编辑器竖向骨架（设计文档 §1.1）。 */
export interface EditorLayout {
  /** 参数区总高：曲线 / 色彩 / 细节页签；材料页签见 materialDeckH（设计文档 §2.4 的 200/210/228 变体作废）。 */
  readonly deckH: number;
  /** 材料页签 deck 总高：比其它页签多一行「品牌筛选」（28 + 8）。
   *  账：18(状态) + 8 + 28(文字切换) + 8 + 28(品牌行) + 8 + 112(卡片) + 22(底) = 232。 */
  readonly materialDeckH: number;
  /** 曲线展开时多出来的高度（面板 300 向上长，胶囊与底行不动）。 */
  readonly deckCurveExtra: number;
  /** deck 内部行高：标题 20 / 控件槽 52 / 二级药丸行 50 / 一级圆行 56 / 行间距 6。
   *  账：20 + 6 + 52 + 6 + 50 + 6 + 56 = 196。总和不是 196 就是写错了。 */
  readonly titleH: number;
  readonly slotH: number;
  readonly pillRowH: number;
  readonly catRowH: number;
  readonly rowGap: number;
  /** 图片选项行（光源/画幅/滤镜）：把控件槽换成缩略图，槽高 74、参数 chip 行压到 28。 */
  readonly imageSlotH: number;
  /** 背印档：内容 64（格式卡 60）+ 行距 2×2。 */
  readonly imprintSlotH: number;
  readonly imprintGap: number;
  /** 材料页卡片行与子切换行。 */
  readonly materialSubH: number;
  readonly materialStatusH: number;
  readonly materialCardH: number;
  /** 照片区最小高度：deck 长高时照片先被压到这里为止。 */
  readonly photoMinH: number;
}

/** 编辑器底部胶囊（浮在照片上，比主页 HdsTabs 的 56 更轻 —— 设计文档 §1.1 明确允许不同）。 */
export interface CapsuleLayout {
  readonly height: number;
  readonly itemHeight: number;
  /** 圆角 = 高度 / 2（唯一允许的推导，且只在本文件里）。 */
  readonly radius: number;
  /** 胶囊下沿到安全区顶的基础边距：与主页 `TAB_BAR_LIFT` 同一个量级。 */
  readonly lift: number;
  readonly iconBox: number;
  readonly iconSize: number;
  readonly labelSize: number;
  readonly labelLine: number;
}

/** 二级药丸（chip）。白底黑字是**唯一**选中态（设计文档 §2 药丸一节）。 */
export interface PillLayout {
  readonly height: number;
  readonly radius: number;
  readonly fontSize: number;
  readonly padH: number;
  readonly gap: number;
}

/** 一级类别圆（材料/印相等页签的「类」）。 */
export interface CatLayout {
  readonly circle: number;
  readonly itemW: number;
  readonly itemH: number;
  readonly icon: number;
  readonly labelSize: number;
  readonly gap: number;
}

/** 圆形图标钮：视觉 38、热区 44（设计文档 §1.3 把 `TOP_BTN` 与 `BTN_ROUND` 合并成这一个）。 */
export interface RoundBtnLayout {
  readonly size: number;
  readonly hit: number;
  readonly border: number;
  readonly glyph: number;
}

/** 底部 sheet 只允许这四档高度（设计文档 §1.3）。 */
export interface SheetLayout {
  readonly fitContent: string;
  readonly h320: number;
  readonly h460: number;
  readonly tall: string;
}

/** 直方图条 / sheet / 分屏缩略图带（编辑器内部尺寸，集中一处便于对照设计稿）。 */
export interface EditorMiscLayout {
  readonly histoSheetH: number;
  readonly splitBarReserve: number;
  readonly splitKnob: number;
  readonly splitLineW: number;
  readonly cardTextH: number;
  readonly cardLabelH: number;
  readonly filmCardW: number;
  readonly filmImgW: number;
  readonly badgeSize: number;
  readonly badgeInset: number;
  readonly tapGuardMs: number;
}

export const EDITOR: EditorLayout = {
  deckH: 196,
  materialDeckH: 232,
  deckCurveExtra: 300,
  titleH: 20,
  slotH: 52,
  pillRowH: 50,
  catRowH: 56,
  rowGap: 6,
  imageSlotH: 74,
  imprintSlotH: 64,
  imprintGap: 2,
  materialSubH: 28,
  materialStatusH: 18,
  materialCardH: 112,
  photoMinH: 120
};

export const CAPSULE: CapsuleLayout = {
  height: 50,
  itemHeight: 48,
  radius: 25,
  lift: 8,
  iconBox: 24,
  iconSize: 22,
  labelSize: 11,
  labelLine: 14
};

export const PILL: PillLayout = {
  height: 28,
  radius: 14,
  fontSize: 11,
  padH: 12,
  gap: 8
};

export const CAT: CatLayout = {
  circle: 36,
  itemW: 46,
  itemH: 56,
  icon: 17,
  labelSize: 11,
  gap: 10
};

export const ROUND_BTN: RoundBtnLayout = {
  size: 38,
  hit: 44,
  border: 1,
  glyph: 19
};

export const SHEET: SheetLayout = {
  fitContent: 'fitContent',
  h320: 320,
  h460: 460,
  tall: '82%'
};

/** 编辑器滚动区底部留白：读 `tabBarReserve()` + `EDITOR_SCROLL_BREATH`，不再写死 78。 */
export const EDITOR_SCROLL_BREATH = 8;

export const EDITOR_MISC: EditorMiscLayout = {
  histoSheetH: 180,
  splitBarReserve: 42,
  splitKnob: 30,
  splitLineW: 1.5,
  cardTextH: 26,
  cardLabelH: 18,
  filmCardW: 100,
  filmImgW: 96,
  badgeSize: 18,
  badgeInset: 3,
  tapGuardMs: 300
};
