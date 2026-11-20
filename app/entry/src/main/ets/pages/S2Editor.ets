/**
 * 做什么：S2 编辑器（v0.42.0 UX 重构）：顶栏四个圆钮 → 照片 → 信息行 → 情境滑杆 → chip → 悬浮胶囊。
 * v0.42.0：胶囊 6 → 4 项（材料 / 印相 / 前期 / 调色）；材料页内子切换 胶片·边框·相纸；
 *   裁切改成图片上可拖动的边框手柄（CropOverlay）；旋转是 4 个 90°/翻转圆钮；
 *   调色改成「两级 chip + 同屏 1 条滑杆」。设计依据：测试报告 §4。
 * 依赖谁：viewmodels/EditorVM、components/*、model/printParams|shootParams、util/format、theme/tokens。
 * 被谁用：首页 S1 点卡片（带 projectId）进来。
 * 视觉来源：设计文档 的 F1–F6（逐屏对照见 设计文档）。
 *
 * 底栏是自绘胶囊（不是 `HdsTabs`）：新语义是「启动器」——四个按钮各自打开抽屉/导出页，
 * 不存在「当前 Tab」这回事，而 `HdsTabs` 的 index 必须有且只有一个选中项。
 * 自绘仍守 设计文档 的七条：`Math.round(barBottomMargin)`、有系统材质挂 IMMERSIVE、
 * 无材质垫真模糊、图标与文字分别给色、`barOverlap` 的 88vp 底部避让。
 *
 * 情境滑杆（PRINT/SHOOT）只是 chip 的延伸：未选 chip 时高度为 0，选后才出现在 chip 行正上方。
 */
import { image } from '@kit.ImageKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { display, promptAction, router, window } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { EditorVM, editorVM, BootSession } from '../viewmodels/EditorVM';
import { explainError, friendlyError, explainUnsupported } from '../model/errorText';
import {
  alignRect, barLeftWidth, cropLayerBox, dragVp, placePicture, PlacedRect, splitBarLayout, SplitBarLayout,
  splitFromDrag
} from '../model/splitMath';
import { CAPSULE, CAT, EDITOR, EDITOR_MISC, EDITOR_SCROLL_BREATH, PILL, ROUND_BTN } from '../theme/layout';
import { glassFill, glassBlur, glassBorderColor, glassSheen, glassEffect, acrylicBorderColor, acrylicGlyph, acrylicGlyphDim, acrylicSelectedEffect, acrylicSelectedGlyph } from '../theme/glass';
import { PrintSlider } from '../components/PrintSlider';
import { CurveEditor } from '../components/CurveEditor';
// v0.41.0 / Sprint B2-3：HSL 八带（8 色块 + 三支 compact 滑杆）。
// v0.30.5：参数名右侧「!」→ 半屏说明弹框。文案仍只从 editorGuide 读，弹框只负责排版。
import { ParamHelpSheet } from '../components/ParamHelpSheet';
import { MaterialDetailSheet } from '../components/MaterialDetailSheet';
// v0.48.0 / C1-c：配方库底部弹层（自绘遮罩，不占 bindSheet 槽位）。
import { PresetSheet } from '../components/PresetSheet';
import { EMPTY_GUIDE_ENTRY, GuideEntry, findGuideEntry, findGuideEntryByKey } from '../model/editorGuide';
import { ExportPanel } from '../components/ExportPanel';
import {
  PrintParamSpec, PrintToggleKey, PRINT_SPECS, CONTRAST_SPECS, neutralUiOf, specOf, uiOf,
  PRINT_CATEGORY_LABELS, PRINT_CATEGORIES, printCategoryOfChip, printChipsOf, printFirstChipOf,
  ILLUMINANT_OPTIONS, IlluminantOption, illuminantLabel
} from '../model/printParams';
import {
  ShootParamSpec, SHOOT_SPECS, ShootKey, shootNeutralUiOf, specOfShoot, shootUiOf,
  EXPOSURE_METHOD_OPTIONS, ExposureMethodOption, FILM_FORMAT_OPTIONS, FilmFormatOption
} from '../model/shootParams';
// 镜头彩色滤镜（Wratten）：引擎键 camera_filter，取值域以该文件为唯一数据源。
import { CAMERA_FILTERS, CameraFilterOption } from '../model/cameraFilters';
// v0.48.0 / C1-c：chip 的状态键与中文文案解耦（状态只存英文 key，显示再映射）。
import {
  CHIP_ANTIHALATION, CHIP_CONTRAST_MASK, CHIP_COUPLERS, CHIP_COUPLERS_AMOUNT, CHIP_CROP,
  CHIP_DENSITY_GAMMA, CHIP_EXPOSURE, CHIP_EXPOSURE_COMP, CHIP_FORMAT, CHIP_GLARE_SWITCH,
  CHIP_GRAIN, CHIP_GRAIN_AMOUNT, CHIP_GRAIN_SUBLAYERS, CHIP_HALATION, CHIP_HALATION_AMOUNT,
  CHIP_HALATION_BOOST, CHIP_HALATION_SCATTER, CHIP_ILLUMINANT, CHIP_IMPRINT, CHIP_LATITUDE,
  CHIP_LATITUDE_HIGH, CHIP_LATITUDE_ROLLOFF, CHIP_LATITUDE_SHADOW, CHIP_LENS_BLUR, CHIP_METERING,
  CHIP_OVERSCAN_F, CHIP_PERSPECTIVE, CHIP_ROTATE, CHIP_SCAN_BLACK, CHIP_SCAN_WHITE, chipKeyOf, chipLabelOf,
  CHIP_C_NEUTRAL, CHIP_CM_CORE, CHIP_CM_HIGHLIGHTS, CHIP_CM_SCALE, CHIP_CM_SHADOWS,
  CHIP_GLARE, CHIP_M_FILTER, CHIP_M_NEUTRAL, CHIP_PREFLASH, CHIP_SCAN_BLUR,
  CHIP_Y_FILTER, CHIP_Y_NEUTRAL,
  CHIP_LOCAL_ACTIVE, CHIP_LOCAL_ANGLE, CHIP_LOCAL_CENTER_X, CHIP_LOCAL_CENTER_Y,
  CHIP_LOCAL_EV, CHIP_LOCAL_FEATHER, CHIP_LOCAL_LENGTH, CHIP_LOCAL_LINEAR, CHIP_LOCAL_RADIAL,
  CHIP_LOCAL_TEMP, CHIP_LOCAL_SAT,
  CHIP_EDR, CHIP_CAMERA_FILTER,
  // G9：RAW 解码白平衡（仅 RAW 源图）。
  CHIP_RAW_WB_TEMP, CHIP_RAW_WB_TINT
} from '../model/chipKeys';
// v0.44.5 / FR-126：前期两级 chip 的类别表（上排类别、下排参数）。
import {
  SHOOT_CATEGORIES,
  SHOOT_CATEGORY_LABELS,
  shootChipsOf
} from '../model/shootCategories';
import { SliderSpec } from '../model/paramSpec';
import {
  LOCAL_SHAPE_LINEAR,
  LOCAL_SHAPE_RADIAL,
  LOCAL_SHAPE_LABELS,
  LocalAdjustSliderKey,
  localAngleEnabled,
  localSpecOf,
  localValueText
} from '../model/localAdjust';
import {
  CropRatioCard,
  cropRatioCards,
  pairCropAspect,
  CropRect,
  GeometryParams,
  ImageRect,
  KeystoneCorners,
  KeystonePoint,
  centeredRatioCrop,
  composeCrop,
  displayCornerOrder,
  dragKeystoneInCrop,
  identityKeystone,
  isDegenerateCrop,
  isKeystoneIdentity,
  keystoneInCrop,
  recropFor,
  recropForTurns
} from '../model/geometryParams';
// v0.42.0 / UX 重构（B）：裁切框 = 图片上可拖动的边框手柄。
// v0.56.0 / A2：同一组件加 `CROP_MODE_KEYSTONE`，透视四角复用这套跟手修复。
import { CROP_MODE_CROP, CROP_MODE_KEYSTONE, CropOverlay } from '../components/CropOverlay';
import {
  GRADE_SPECS,
  GradeKey,
  GradeParamSpec,
  LGG_GROUP_LABELS,
  LggGroup,
  CURVE_CHANNEL_LABELS,
  CURVE_CHANNELS,
  CurveChannel,
  HslAttr,
  LggKey,
  LGG_SPECS,
  HSL_SPECS,
  HSL_ATTRS,
  HSL_ATTR_LABELS,
  HSL_BAND_LABELS,
  BALANCE_ATTR_LABELS,
  BALANCE_ATTR_SPECS,
  BALANCE_ATTR_SHORT,
  BALANCE_ATTRS,
  BALANCE_ZONE_LABELS,
  BALANCE_ZONES,
  balanceKeyOf,
  curveOf,
  formatGrade,
  gradeSpecOf,
  isNeutralBalanceZone,
  isNeutralCurve,
  isNeutralGradeBase,
  isNeutralHsl,
  isNeutralHslBand,
  isNeutralLggGroup,
  lggGroupOfKnob,
  lggGroupOfLabel,
  neutralOf
} from '../model/gradeParams';
import { frameLabelFor, FrameKey, frameSpecOf, frameNeutralUiOf } from '../model/frameParams';
import { ALL_FILMS, ALL_PAPERS, FilmStock, findFilm, findPaper, openFilms, PaperStock } from '../model/materials';
import { FRAME_FORMATS, FrameFormat } from '../model/frameParams';
import { isHidden, liveCardsEnabled, visibleIds, warmUp } from '../services/marketConfig';
import {
  DiTagMode,
  ExportTier,
  GalleryTarget,
  abandonGalleryAsset,
  cleanupPendingAssets,
  galleryAssetTitle,
  loadDiTagging,
  reserveGalleryAsset,
  saveDiTagging
} from '../services/exportService';
import { PreparedImage, disposePrepared, openPixelBudget, prepareImage, prepareImageAsync, prepareRaw, prepareTiff } from '../services/imageService';
import {
  normalizeRawWb, RawWb, RAW_WB_TEMP_MIN, RAW_WB_TEMP_MAX, RAW_WB_TEMP_STEP,
  RAW_WB_TINT_MIN, RAW_WB_TINT_MAX, RAW_WB_TINT_STEP
} from '../model/rawGuard';
import { stageBundledSample } from '../services/bundledSample';
import { LogService } from '../services/logService';
import { filmPreviewService } from '../services/filmPreviewService';
// v0.49.2 / P-C：离开编辑器时显式归还引擎空闲显存池（会话默认保留池）。
import { trimPool } from '../services/engineService';
import { projectStore, LoadedProject, ProjectStore, Recipe, DraftFile } from '../services/projectStore';
import { draftVerdict } from '../model/draftPolicy';
import { applyPlan } from '../model/preset';
import { presetService } from '../services/presetService';
import { formatDimension, formatMs } from '../util/format';
import { isWideSpace, spaceLabel } from '../model/colorSpace';
import { DARK, FONT_FAMILY, FONT_TABULAR, METRICS, MOTION, RADIUS, SPACE, TYPE } from '../theme/tokens';
import { pageCurve } from '../components/motion';
// v0.30.1 真全屏：底部留白统一读 safeBottomInset()，顶栏自己让状态栏（本页没有 HDS 标题栏）。
// 顶部让位必须用 topInset()（= max(状态栏, 挖孔)），不能只读 statusBarInset()。
import { safeBottomInset, topInset } from '../components/GlassTopBar';
// v0.54.0 / 设计文档 §1.1：滚动区底部避让与胶囊下沿都读 `tabBarReserve()`，不再自己写 78/折半。
import { tabBarReserve } from '../components/GlassBottomTail';
// 全屏查看层是全场唯一「没有 HDS 标题栏、内容就是照片」的界面，只有它值得真藏系统栏。
import { applySystemBarsOf, logBars, restoreSystemBarsOf } from '../services/systemBars';
import { hapticTick } from '../services/haptics';
import { shareImage, shareUtdFor } from '../services/shareService';
import { shouldPrepareShare } from '../model/exportPolicy';
// v0.52.1：交互式新手教程改为**页内浮层**。OverlayManager 的满屏 wrapper 会吞掉洞口点击
// （B1：实测 uiInput 点胶囊无效），放进本页根 Stack 后 Transparent 才真正不阻塞兄弟节点。
import { TourRect, TourScreen } from '../model/tourGeometry';
import { firstStepOfPage, hasStepsForPage, prefsTourStore, setTourSeen, TOUR_STEPS, tourFlow } from '../services/tour';
import { TourOverlay } from '../components/TourOverlay';

/** 胶片/相纸是真抽屉；印相/前期也改成抽屉（82%），关掉回 chip 行。 */

type ChipId = 'exposure' | 'filter' | 'grain' | 'halation' | 'contrast' | 'latitude';

/**
 * v0.34.5 / FR-103：「TIFF 色彩标签」两行。副标题就是判据（共 12 字内）——
 * 线性给调色软件，显示参考给看图软件。
 */
interface DiTagRow {
  mode: DiTagMode;
  title: string;
  sub: string;
}

const DI_TAG_ROWS: DiTagRow[] = [
  { mode: 'linear', title: '线性', sub: '给调色软件' },
  { mode: 'display', title: '显示参考', sub: '给看图软件' }
];

/** chip 顺序即稿子顺序（F1）：第 6 个初始被切一半，提示可横滑。 */

interface LauncherDef {
  label: string;
  /** 仅胶囊右侧的图标动作使用（undo/redo/export）；四个 launcher 留空。 */
  id?: string;
}

/**
 * 胶囊四项（v0.42.0 UX 重构）：材料 / 印相 / 前期 / 调色。
 * 用户 2026-11-07：「胶片边框和相纸能不能合到一个 tab 里面，把切换的按钮放到胶片图片的上面，
 * 现在的 tab 确实有点多了，太挤了」→ 边框 / 相纸 合并进「材料」，页内用一行子切换。
 * 四格各 layoutWeight(1)，两字标签 + 22vp 图标在 360vp 屏上仍等宽。
 */
const LAUNCHERS: LauncherDef[] = [
  { label: '材料' }, { label: '印相' }, { label: '前期' }, { label: '调色' }
];
/** 材料页内的子切换（必须在卡片行 / 胶片图片正上方）。 */
const MATERIAL_SUB_LABELS: string[] = ['胶片', '边框', '相纸'];
/**
 * v0.56.6 / FR-196：胶片品牌二级筛选的「全部」项。
 * ★ 必须是第一项；其余品牌不硬编码，从 `orderedFilms()` 的实际数据里去重生成
 *   （市场里新增/隐藏胶片时，药丸自动跟着变）。
 */
const FILM_BRAND_ALL = '全部';
/** 子切换行高（vp）：chip 22 + 上下各 3；卡片行相应从 deckTotal 里扣掉它。
 *  v0.45.4 / FR-132：子切换行挪到参数区**最底行**（贴胶囊），与其它三页的参数 chip 行
 *  同一 y 基准（PILL_H 28 == MATERIAL_SUB_H 28）。 */
const MATERIAL_SUB_H = EDITOR.materialSubH;
/** v0.46.0 / FR-135：背印二级药丸（下标 = imprintSub）。 */
const IMPRINT_SUB_LABELS: string[] = ['开关', '格式', '位置', '字号', '亮度', '边距'];
/** v0.45.4 / FR-132：材料页顶部信息行（状态小字）固定 18vp；卡片行 = 232 − 18 − 8 − 28 − 8 − 28 − 8 − 22 = 112。 */
const MATERIAL_STATUS_H = EDITOR.materialStatusH;
/**
 * v0.45.4 / FR-132：卡片行末尾留白：滚到最右时最后一张卡片右边沿距屏右 ≈16vp。
 * 占位项实体宽 = 16 − SPACE.s：List 的 space(8) 会插在末卡与占位项之间，
 * 实体 8 + 间距 8 = 视觉留白 16（实测 1180px→1260px = 80px = 23.7vp 那次是没减 space）。
 */
const MATERIAL_END_GAP = 16;
/** 调色页第一级分组 chip（v0.42.0 / D：两级 chip + 同屏 1 条滑杆）。 */
const GRADE_GROUP_LABELS: string[] = ['基础', 'LGG', '曲线', 'HSL', '平衡'];
/** v0.46.3：HSL 属性段控的单字标签（色 / 饱 / 明），顺序与 HSL_ATTR_LABELS 一致。 */
const HSL_ATTR_SHORT: string[] = ['色', '饱', '明'];
/**
 * v0.43.0：调色页两排 chip 的统一规格（用户 m15276：「太丑了与整体不符」）。
 * 两排同一个 `pillChip()`，高度/圆角/字号/内边距/间距全部取这里；不要再在调用点写数字。
 * 选中态是「细描边 + 极淡底」，不是满色药丸——与材料页子切换、曲线通道同一套语言。
 */
const PILL_H = PILL.height;
const PILL_R = PILL.radius;
const PILL_FONT = PILL.fontSize;
const PILL_PAD = PILL.padH;
const PILL_GAP = PILL.gap;
/** v0.46.0 / FR-135：参数区行序（自下而上）= 胶囊 → 一级圆行 56 → 二级药丸行 50 → 控件槽 → 标题 20。
 *  行间距 6；196 = 20 + 6 + 52 + 6 + 50 + 6 + 56。 */
const PARAM_GAP = EDITOR.rowGap;
/** 一级类别圆：直径 36 / item 46×56 / 行高 56 / 间距 10 / 图标 17 / 标签 11fp。 */
const CAT_CIRCLE = CAT.circle;
const CAT_ITEM_W = CAT.itemW;
const CAT_ROW_H = CAT.itemH;
const CAT_GAP = CAT.gap;
const CAT_ICON = CAT.icon;
/** 二级药丸行高 50（药丸 28 垂直居中，上下各 11），右缘渐隐 10。 */
const PILL_ROW_H = EDITOR.pillRowH;
const PILL_FADE_W = 10;
/** 控件槽：196 − 20(标题) − 50(二级) − 56(一级) − 3×6(间距) = 52。 */
const DECK_SLOT_H = EDITOR.slotH;
/**
 * 图片选项行（光源 / 画幅 / 滤镜）：196 − 20(标题) − 28(参数 chip 行) − 56(类别行) − 3×6 = 74。
 * 这三类把内容槽从药丸换成缩略图，所以内容槽加高、参数 chip 行压到 PILL_H(28)。
 */
const IMAGE_OPTION_SLOT_H = EDITOR.imageSlotH;
/** 缩略图下方标签行高（9fp 单行，省略号截断）。 */
const IMAGE_LABEL_H = 12;
/** 背印档：内容 64（格式卡 60）+ 行距 2×3，20+2+64+2+50+2+56 = 196。 */
const DECK_IMPRINT_SLOT_H = EDITOR.imprintSlotH;
const DECK_IMPRINT_GAP = EDITOR.imprintGap;
/**
 * 药丸六态改为**函数**而不是模块级 const：`const` 在模块加载时就把色值冻结成字面量，
 * 切皮肤后不会跟着 `DARK` 变；函数在每次 build 时读活对象，选中态才能随皮肤反转
 * （design/18 选中态反转律：选中 = 最大对比）。
 */
function pillLineOn(): string { return 'rgba(0,0,0,0)'; }
function pillLineOff(): string { return DARK.lineStrong; }
function pillTextOn(): string { return DARK.pillText; }
function pillTextOff(): string { return DARK.textSecondary; }
function pillFillOn(): string { return DARK.pillFill; }
function pillFillOff(): string { return DARK.wash; }
/** 一级「曲线」组的下标（曲线的 UI 仍是 CurveEditor 浮层，不进单杆模式）。 */
const GRADE_GROUP_CURVE = 2;
/** 一级「平衡」组（v0.59.17 / G6）：必须追加在末尾，插到 HSL 前会让既有的 `=== 3` 分支错位。 */
const GRADE_GROUP_BALANCE = 4;
/**
 * v0.35.2：胶囊里 6 个页签的**图标盒**固定 24×24、字形 22vp 居中，文字 11fp / 行高 14 定高。
 * 为什么要有这层盒子：`sys.symbol` 的字形宽高各不相同（`movie` 是宽幅胶片、`circle_grid_2x2`
 * 是四个点、`square_dashed` 是细虚线框），直接在 Row 里放字形，dump 出来的 bounds 每个都不一样，
 * 用户就看成「相纸 tab 的大小和别的边框大小不一致」。套一个定尺盒子 + 居中后，6 个图标的
 * bounds 与基线完全一致，字形本身的视觉重量差也只剩字形设计上的那一点。
 */
const TAB_ICON_BOX = 24;
const TAB_ICON_SIZE = 22;
const TAB_LABEL_SIZE = 11;
const TAB_LABEL_LINE = 14;
/** 调色页签的十二个「基础」chip：顺序与 `GRADE_KEYS`（= native 数组下标）一致。 */
const GRADE_LABELS: string[] = GRADE_SPECS.map((spec: GradeParamSpec) => spec.label);
/**
 * 调色页签的 **LGG** 三个 chip（v0.38.0 / Sprint B2-1）：一组一颗，点开看该组的 R/G/B 三支。
 * ★ 为什么不把 9 支平铺成 9 个 chip：chip 行会变成 15 格，而页签宽度只够 6 格；
 *   而 lift/gamma/gain 本来就是「三通道一起看」的量，一组一颗更贴近三色轮的心智。
 */
const LGG_CHIP_LABELS: string[] = LGG_GROUP_LABELS;
/** 调色页签 chip 行的完整顺序：6 基础 + 3 LGG（LGG 永远排在最后，基础组的编号不动）。 */
/**
 * 调色页签的 chip 顺序：十支基础（v0.59.13 起含黑白场与暗角）→ LGG 三组 → 曲线（v0.39.0 / B2-2）。
 * ★ 「曲线」不是一支滑杆，而是打开曲线编辑浮层的入口，所以它**不进** GRADE_SPECS。
 */
const CURVE_CHIP_LABEL = '曲线';
/**
 * HSL 八带（v0.41.0 / Sprint B2-3）：一颗 chip 打开「先选带、再调三支」的面板。
 * ★ 与「曲线」同一个道理：它不是一支滑杆（是 8×3），所以不进 GRADE_SPECS。
 */
const HSL_CHIP_LABEL = 'HSL';
const GRADE_DECK_LABELS: string[] = GRADE_LABELS.concat(LGG_CHIP_LABELS)
  .concat([CURVE_CHIP_LABEL, HSL_CHIP_LABEL]);
/**
 * 调色页的 chip 行比别的页多一格（6 个滑杆 = 6 格）。
 * 1260px 宽的屏上 vp = px/3.5 ≈ 360vp，去掉 pageH 两侧只剩 328vp：
 * 沿用 52 + 16 的间距要 6×52+5×16 = 392vp，实测第 6 格「鲜艳度」整格被推出可视区；
 * 收成 44 + 8 后 6×44+5×8 = 304vp，还留 24vp，文字（fontSize 9 的三字 ≈27vp）不会截断。
 */
const GRADE_CHIP_W = 44;
const GRADE_CHIP_SPACE = 8;
/**
 * v0.42.0 / C：旋转 = 点一下 90° 的按钮（不再用滑杆）。
 * 四颗按钮：左转 / 右转 / 水平翻转 / 垂直翻转；需要精细角度时**另起一行**的独立 Slider。
 * 角度杆的量纲对齐 params.cpp:65：`geometry_rotation_deg` ±45（度）。
 */
const GEO_ANGLE_MIN = -45;
const GEO_ANGLE_MAX = 45;
const GEO_ANGLE_STEP = 0.1;
const GEO_BTN_SIZE = 40;
const GEO_GLYPH_SIZE = 15;
const GEO_CAPTION_SIZE = 8;
/** v0.44.0：参数名圆钮 / 照片下方状态小字。 */
const SLOT_STATUS_H = 18;
/**
 * v0.44.3 参数行一致性：参数 chip 行（印相 / 前期 / 调色）左右各 16vp 的底色渐隐。
 * `linearGradient` 的 colors 不吃 8 位 hex，只能拼 `rgba()`（与 components/EdgeFade 同一算法）。
 */
const CHIP_FADE_W = 16;
function fadeRgba(hex: string, alpha: number): string {
  const r = Number.parseInt(hex.substring(1, 3), 16);
  const g = Number.parseInt(hex.substring(3, 5), 16);
  const b = Number.parseInt(hex.substring(5, 7), 16);
  return `rgba(${r},${g},${b},${alpha})`;
}
/** ★ skin：每次现读 DARK.bgBase，模块级常量切皮肤后会留旧色。 */
function chipFadeSolid(): string {
  return fadeRgba(DARK.bgBase, 1);
}

function chipFadeClear(): string {
  return fadeRgba(DARK.bgBase, 0);
}

// 胶囊右侧三个纯图标动作（无文字，见 capsuleBar 注释）。

/** 胶囊条高：唯一来源 `theme/layout.ets#CAPSULE.height`（50，设计文档 §1.1 冻结）。 */
const BAR_HEIGHT = CAPSULE.height;
/** 用户照片进引擎的长边上限：0 = 不缩，会话按源分辨率打开（引擎 live 档自己降到 1600）。
 *  真机 45 MP 会 `VK_ERROR_DEVICE_LOST`，像素护栏在 imageService（默认 12 MP，开关打开 24 MP）。 */
const PHOTO_LONG_EDGE = 0;
const BAR_BOTTOM_MARGIN = CAPSULE.lift;

/** 画布以下滚动区底部留白：唯一来源 `GlassBottomTail.tabBarReserve()` + 呼吸（设计文档 §1.1）。 */
const SCROLL_BOTTOM_PAD = tabBarReserve() + EDITOR_SCROLL_BREATH;
/** 卡片图高度 = 卡片行总高 −（名称 12 + 间距 10）。
 *  ★ 用户 2026-11-04 21:21：**五个页签的卡片行总高必须一致**，
 *    所以卡片图不写死 66，而是撑满 deckTotal，行内不留黑边（也就没有「空一条」）。 */
/** 卡片名（单行）整块高度：4 间距 + 18 文字 + 4 余量。
 *  ★ 2026-11-05 用户报「135 全画幅 / Portra Endura 被裁掉一半」：原来只给 22 − 4 = 18，
 *    9sp 的行高实测超过 18，下半截被 List 裁掉。现在文字自己吃满 18vp、图高 = deckTotal − 26。 */
const CARD_TEXT_H = EDITOR_MISC.cardTextH;
/** 标签行固定 18vp（验收要求 ≥18），并且显式 lineHeight，避免字体默认行高把它撑破。 */
const CARD_LABEL_H = EDITOR_MISC.cardLabelH;
/**
 * 材料卡「!」徽标：直径 18vp，**正偏移**距图片上/右各 3vp（v0.47.2）。
 * 沿革：v0.35.2 从 -2 改 +8（负偏移会把圆顶出图片区）；v0.47.2 用户「最好贴图片的边缘，
 * 现在还是过于往左往下了」→ 8 → 3，圆外沿距图片边只剩 3vp，视觉上咬住右上角。
 * 仍是正偏移（3vp）+ 图片 Stack 的 `clip(true)`：圆完整落在图片区内，不会被裁。
 */
const BADGE_SIZE = EDITOR_MISC.badgeSize;
const BADGE_INSET = EDITOR_MISC.badgeInset;
/** 胶片卡片宽（用户 2026-11-05：「每一个胶片的图片可以宽一点，现在有点窄」）：96–110 取 100。 */
const FILM_CARD_W = EDITOR_MISC.filmCardW;
const FILM_IMG_W = EDITOR_MISC.filmImgW;
/** 防连击窗口：同一颗按钮 300 ms 内的第二次点击直接丢弃。 */
const TAP_GUARD_MS = EDITOR_MISC.tapGuardMs;
/** 背印默认日期（引擎 lcd 七段只认数字/空格/撇号，所以格式一律不带中文与斜杠）＝2026-09-28。 */
const DEFAULT_DATE_TEXT = "'26 9 28";
/** 边框 / 相纸封面原图是 320×400（0.8）：整幅显示，卡宽按这个比例反推。 */
const FRAME_COVER_AR = 0.8;
// 顶栏一排四个按钮统一尺寸（用户 2026-11-04：要一致，且比旧返回 30 大、比旧圆钮 44 小）。
const TOP_BTN = ROUND_BTN.size;
// 操作区参数干区的**固定**高度：四个 tab、每个 chip 都一样，
// 否则切到「前期」时图片会被顶上去（用户 2026-11-04 反馈）。
// 前期（tab2）参数干区常量高度：每个 chip 只含一个控件，所以小。
// ★ 2026-11-04（第二次）：用户要「不管怎么切 tab，上面的图都不动、不变大变小」。
//   所以底部整块（参数干区 + chip 行）对三个 tab **总高一致**：
//   tab0 把卡片行直接放进参数区（占满 TOTAL），chip 行高 0；
//   tab1/tab2 参数区 PARAMS + chip 行 CHIP = 同一个 TOTAL。
/**
 * 分屏中线的圆钮直径（用户 2026-11-04 21:25 的参考图标尺寸）。
 * 2026-11 复审：回到 30vp，两枚 12fp chevron 各装 12×12 容器、间距 2vp（合计 26vp），
 * 左右各留 2vp；整组在圆内水平/垂直居中。
 */
const SPLIT_KNOB = EDITOR_MISC.splitKnob;
/** 分屏抓握点里的两枚 chevron：边长 5.5vp 的方块各去两条边、转 ±45°，两枚容器间留 3vp。 */
const SPLIT_CHEV = 5;
const SPLIT_CHEV_GAP = 4;
/** chevron 线宽（vp），与用户参考图一致：细线，不是粗杠。 */
const SPLIT_CHEV_STROKE = 1.2;
/** 分割线宽度（vp）。圆钮与线的中心对齐都从这一个常量推导。 */
const SPLIT_LINE_W = EDITOR_MISC.splitLineW;
const DECK_CHIP_H = 56;        // chip / tab 行（用户要求再矮一点）
// 参数干区高度 = 单个 PrintSlider（compact = 标签行 16 + 滑杆行 44 = 60）
//                   + 上下各 12 的呼吸，共 84。
// 这一块**不滚动**：徽标行 → 标签行 → 滑杆 → chip 行按固定槽位排，装不下就是算错了高度。
const PARAM_SLOT_2H = 80;      // 最高的一档：两个控件（switchRow 40 + latitudeMeasureRow 40）
const DECK_PARAMS_H = PARAM_SLOT_2H + 4;   // 84：最高的一档也放得下，还留 4vp 余量
// 底部整块（参数区 + chip 行）的总高：**下限必须是装得下内容的 176**，
// 否则屏幕比例一算小（0.15 × 842 ≈ 126）就会被夹到装不下的值，标签行被裁在徽标行下面。
// v0.44.5：多一级族/类别行（28vp）+ 行内上间距 8vp。最高的一档仍是
// 「宽容度」开关 40 + 一键测量 40 = 80vp：28+8+4+20+4+80+4+28 = 176；
// 调色「曲线」的参数区按 DECK_PARAMS_H = 84 占位，需要 180，所以下限取 184。
// 上限 200：再高就只是把照片往下挤，没有意义。
// v0.45.0 / FR-128：四个参数页签共用参数区总高。176 以下的账：
//   类别/族行 28 + 4 + 标题行 20 + 4 + 内容 80（宽容度两行上限）+ 4 + 参数 chip 28 = 168。
// 取 168：既能装下最高的一档（80）不裁切，又比原来的 184 更贴近用户要求的 132–136 量级。
// v0.57.3 / FR-202：材料页单独 232（多一行品牌筛选），见 MATERIAL_DECK_TOTAL。
const DECK_TOTAL = EDITOR.deckH;
/**
 * G9：RAW 白平衡两支滑杆。
 * 量程 / 步进来自 `model/rawGuard`（native 侧同样会夹一次），这里只给 PrintSlider 的刻度。
 * temp=0 的语义是「相机白平衡」；UI 上把滑块停在 5500K（日光参考）并显示「相机」，
 * 这样第一次拖动不会从 2000K 跳到 12000K，也不会把 0 画在量程外。
 */
const RAW_WB_UI_DEFAULT_TEMP = 5500;
const RAW_WB_TEMP_SPEC: SliderSpec = {
  label: '色温',
  unit: 'K',
  min: RAW_WB_TEMP_MIN,
  max: RAW_WB_TEMP_MAX,
  step: RAW_WB_TEMP_STEP,
  majorStep: 1000,
  decimals: 0,
  scale: 1
};
const RAW_WB_TINT_SPEC: SliderSpec = {
  label: '色调',
  unit: '',
  min: RAW_WB_TINT_MIN,
  max: RAW_WB_TINT_MAX,
  step: RAW_WB_TINT_STEP,
  majorStep: 20,
  decimals: 0,
  scale: 1
};
/** v0.57.3 / FR-202：材料页签比其它页签多一行品牌筛选（28 + 8），deck 232。 */
const MATERIAL_DECK_TOTAL = EDITOR.materialDeckH;
/** v0.46.0 / FR-138：曲线 B 案的内联面板高 300（网格 260 + 底部 40），向上展开、无遮罩无圆角。
 *  展开时参数区总高 = 196 + 300 = 496，照片可见约 162/462 ≈ 35%。 */
const CURVE_PANEL_H = EDITOR.deckCurveExtra;
const CURVE_PLOT_H = 260;
/** 材料卡高 112：232 = 18(状态) + 8 + 28(文字切换) + 8 + 28(品牌行) + 8 + 112 + 22(底)。 */
const MATERIAL_CARD_H = EDITOR.materialCardH;
const FILM_CHIP_H = 96;
const BTN_ROUND = ROUND_BTN.size;
// 触控命中区：图标看起来只有 38，但手指按得到的范围要 44（WCAG 2.5.5）。
const BTN_HIT = ROUND_BTN.hit;


/**
 * 画布是独立组件：只读同一个 `EditorVM` 单例，像素图只在 `frameVersion` 变化时刷新。
 */

/** 长按多久显示原图（M4-1）；松手后再停 1.2 s 才淡出，方便扫视对比。 */
const COMPARE_HOLD_MS = 300;
const COMPARE_LINGER_MS = 1200;
/** 直方图条高与直方图 sheet 高度（设计文档 S2-a）。 */
/** 分屏缩略图带占的高度（34 带 + 8 上边距）：算照片尺寸时要预留，否则会把信息行顶下去。 */
const SPLIT_BAR_RESERVE = EDITOR_MISC.splitBarReserve;
/** 分屏缩略图带高度（vp，原 `.height(34)` 字面量；纯换算 `splitBarLayout` 也要它）。 */
const SPLIT_BAR_H = 34;
const HISTO_SHEET_H = EDITOR_MISC.histoSheetH;

/** 全屏缩放：范围 1–5×，双击在 1× 与 2.5× 之间切换（设计文档 §9：180ms EaseOut，不用 spring）。 */
const FS_MIN_SCALE = 1.0;
const FS_MAX_SCALE = 5.0;
const FS_DOUBLE_SCALE = 2.5;
/** 大于这个值就算「已放大」：浮点误差不该让单击退出漏判或误判。 */
const FS_ZOOMED = 1.05;
/** 拖动越界橡皮筋上限（vp）与松手回弹时长（设计文档 §9：200ms EaseOut）。 */
const FS_OVERSHOOT = 24;
const FS_SETTLE_MS = 200;
const FS_DOUBLE_MS = 180;
/** 右下角无障碍倍率钮（32vp 圆）。 */
const FS_BUTTON = 32;
/**
 * v0.59.21（华为审核驳回 2026-11-18「编辑界面的点击图片放大没有动效」）：
 * 全屏层的淡入淡出时长。180/200 是**手势内部**的时长（双击、回弹），不是页级转场；
 * 页级转场按 AGENTS §1.4 取 300（>12″ 档的下限），实测口径是首帧到画面稳定，
 * 300 给审核的 200ms 门槛留 50% 余量（他们这次量到 11 帧 / 159ms，正是系统栏收起那段）。
 */
const FS_FADE_MS = 300;
/**
 * v0.59.28（用户 2026-11-18「点击图片进入编辑没有转场动画」）：
 * 进页淡入兜底时长。与全仓页级转场字面量一致（AGENTS §1.4 的 320）。
 */
const ENTER_FADE_MS = 320;
/**
 * v0.59.28（用户同一次反馈「点击编辑界面下面 tab 的感叹号没有转场动画」）：
 * 页内浮层（材料详情 / 背印 / 配方库）开合的淡入淡出时长。
 * AGENTS §1.4 的档位下限是 200，这里取 250 留余量；纯透明度、不位移。
 */
const LAYER_FADE_MS = 250;
/** 手势结束后这段时间内的 click 一律忽略（多指手势后系统可能补发一次 click）。 */
const FS_GESTURE_QUIET_MS = 350;

/**
 * 显影期（FR-102）判据已收到 VM 里：`EditorVM#developingNow` = 排队期（`pendingRebuild`）+ `open`
 * （0–45%，开负片）+ `render`（45–100%，出片）。v0.34.8 新增了排队期这一段（P0-1）：
 * 点参数/胶片到 `runRebuild()` 置 `open` 之间还有 0.2–0.4 s，这段时间必须已经锁上，
 * 否则用户第二下就落到参数上（`测试报告` §7.2）。
 * 画布视觉、页面锁、撤销/重做/导出都读**同一个 getter**，不可能再错位。
 * `reprint`（重印 348 ms，只换 print 参数）不算显影：允许边调边看。
 */

@ComponentV2
struct CanvasStage {
  @Require @Param vm: EditorVM;
  /** 整块画布可点：全屏层在页面层，画布只上报意图（R-02.2 改为点图进全屏，去掉 ⤢ 按钮）。 */
  @Event onFullscreen: () => void = () => {};
  /** 对比模式：按住显示原图（M4-1）。 */
  @Param comparing: boolean = false;
  /** 分屏：左原图、右成品（经理 2026-11-04 要求，默认开）。 */
  @Param splitMode: boolean = true;
  /** v0.46.3：裁切态不画分屏中线/圆钮，也不接管拖拽（避免误触分屏）。 */
  @Param cropActive: boolean = false;
  @Local dragActive: boolean = false;
  private dragMoved: boolean = false;
  /** 分屏分割位置（0–1，按画布宽度归一化）。 */
  @Param splitRatio: number = 0.5;
  @Event onSplitRatio: (ratio: number) => void = () => {};
  @Event onSplitToggle: () => void = () => {};
  @Event onCompareStart: () => void = () => {};
  @Event onCompareEnd: () => void = () => {};
  /** 失败/缺源图时的遗生口：载入内置样张（CC0），与首页空态走同一条链路。 */
  @Event onLoadSample: () => void = () => {};
  @Local pixmap: image.PixelMap | null = null;
  @Local originalPixmap: image.PixelMap | null = null;
  /** 上一笔手指位置（vp）：拖动走"逐笔增量累加"，不依赖 offsetX 的增量/累计语义。 */
  private dragLastX: number = 0;
  /** 画布实测尺寸（vp）：分屏要按像素对齐，不能用百分比缩放原图。 */
  @Local stageW: number = 0;
  @Local stageH: number = 0;

  aboutToAppear(): void {
    this.pixmap = this.vm.getPixelMap();
    // v0.43.0：对比基准必须是已套用当前几何的源图（先用兜底，缓存建好后由版本号刷新）。
    this.originalPixmap = this.vm.getGeoSourcePixelMap();
  }

  @Monitor('vm.frameVersion')
  onFrameChanged(): void {
    this.pixmap = this.vm.getPixelMap();
  }

  @Monitor('vm.originalVersion', 'vm.geoSourceVersion', 'vm.frameVersion')
  onOriginalChanged(): void {
    this.originalPixmap = this.vm.getGeoSourcePixelMap();
  }

  /**
   * 分屏分割线的 x（vp）——**唯一真源**。
   * 裁剪宽度与竖线位置必须用同一个取整结果：分别算 `stageW * ratio` 时，
   * 一个用 floor 一个用原值，会在照片上显出两条相差 1px 的竖线（用户 2026-11-04 反馈）。
   */
  /** 手势当前的横坐标，统一换算成 vp（`fingerList[0].localX` 实测是物理像素）。 */
  private fingerX(event: GestureEvent): number {
    const f = event.fingerList;
    if (f === undefined || f.length === 0) return NaN;
    return Number(f[0].localX);
  }

  splitX(): number {
    if (this.stageW <= 0) return 0;
    const x = Math.round(this.stageW * this.splitRatio);
    // 最左侧留 3vp、最右侧留 3vp，避免竖线贴着圆角被裁掉一半。
    return Math.min(this.stageW, Math.max(0, x));
  }

  /**
   * 成片在画布里的实际显示矩形（vp）。
   *
   * 分屏的前提是"原图"和"成片"用同一个缩放、同一个位置：任何一边自己 Contain 一次，
   * 两幅画的取景框就不一样，拖动分割线时看起来就是"图在滑"。所以两边都按成片的
   * 显示矩形摆放（原图用 Fill 填进这个矩形）。
   */
  private alignW(): number {
    return alignRect(this.stageW, this.stageH, this.vm.width, this.vm.height).w;
  }

  private alignH(): number {
    return alignRect(this.stageW, this.stageH, this.vm.width, this.vm.height).h;
  }

  /**
   * v0.55.0 / N1：开边框时原图该铺在哪——成片显示矩形里的「画面区」（引擎给的片门四角）。
   * 只在 `vm.pictureRect !== null`（边框开着且引擎给了几何）的分支里用；边框关着走原来的代码。
   */
  private pic(): PlacedRect {
    return placePicture(alignRect(this.stageW, this.stageH, this.vm.width, this.vm.height), this.vm.pictureRect);
  }

  /**
   * 全编辑器**唯一**一处「显影中」视觉（v0.34.7 P0-A）。
   *
   * ★ 之前这里（首帧分支）和页面上的两个浮层各画一份：同一帧里两颗圈、两行「显影中 N%」，
   *   其中一份还被另一层的半透明底压暗（用户 2026-11-06 截图原话「有两个显影中的圈圈和文字」）。
   * ★ 现在只有这一份，判据唯一：`vm.developingNow`（v0.34.8 起 = 已排期待重建 + open 0–45% + render 45–100%，
   *   与页面锁 `renderingLocked()` 同一个 getter）。
   *   failed / unsupported / 就绪（full·idle·reprint）**不出现**这个组件，也就不出现「显影中」字样。
   */
  @Builder
  developingOverlay() {
    Column({ space: SPACE.s }) {
      LoadingProgress()
        .width(27)
        .height(27)
        .color(DARK.accentInk)
      Text(this.vm.progressPct > 0 ? `显影中 ${Math.round(this.vm.progressPct)}%` : '显影中')
        .fontFamily(FONT_FAMILY)
        .fontFeature(FONT_TABULAR)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textPrimary)
        .letterSpacing(0.5)
      // 进度条只在真有百分比时出现：0% 时一条空槽看起来像卡死。
      if (this.vm.progressPct > 0) {
        Row() {
          Column()
            .width(`${Math.max(2, Math.min(100, this.vm.progressPct))}%`)
            .height(2)
            .backgroundColor(DARK.accent)
        }
        .width(120)
        .height(2)
        .backgroundColor(DARK.lineSubtle)
        .borderRadius(1)
        .clip(true)
      }
    }
    .padding({ left: SPACE.l, right: SPACE.l, top: SPACE.m, bottom: SPACE.m })
    .backgroundColor(DARK.bgRaised)
    .border({ width: 1, color: DARK.lineStrong })
    .borderRadius(RADIUS.control)
    .alignItems(HorizontalAlign.Center)
    .accessibilityText('显影中')
  }

  /**
   * 画布不再自算尺寸：外层给它一个 `layoutWeight(1)` + 46% 上限的容器，
   * 图片用 Contain 装进去（竖图不被裁），留的边与卡片同色。
   */
  build() {
    Stack({ alignContent: Alignment.TopEnd }) {      if (this.pixmap !== null) {
        Image(this.pixmap as image.PixelMap)
          .width('100%')
          .height('100%')
          // Contain 而不是 Cover：竖图必须整幅可见（R-02.1），多出的部分留给底色。
          .objectFit(ImageFit.Contain)
          .interpolation(ImageInterpolation.High)
          // 只在重建（SHOOT 层）时降透明度；重印时旧图原样留着，不闪白。
          .opacity(this.vm.busy ? 0.4 : 1)
          .animation({ duration: MOTION.quick, curve: Curve.EaseOut })
          // v0.49.2：首帧替换占位缩略图时淡入（AGENTS §1.4：transition 必须配 animation）。
          .transition(TransitionEffect.OPACITY.animation({ duration: 250, curve: pageCurve() }))
      } else if (this.vm.renderState === 'failed') {
        Column({ space: SPACE.m }) {
          Text(explainError(this.vm.renderError).title)
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.bodySize)
            .fontColor(DARK.warnText)
            .textAlign(TextAlign.Center)
            .constraintSize({ maxWidth: 240 })
          Text(explainError(this.vm.renderError).action)
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.captionSize)
            .fontColor(DARK.textTertiary)
            .textAlign(TextAlign.Center)
            .constraintSize({ maxWidth: 240 })
          // 缺源图 / 项目已不存在时，项目本身没救，但不必让用户空手离开：
          // 用内置样张（CC0）重新开一张，链路与首页空态完全一致。
          Text('载入示例照片')
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.captionSize)
            .fontColor(DARK.textPrimary)
            .height(44)
            .padding({ left: SPACE.l, right: SPACE.l })
            .borderRadius(RADIUS.control)
            .border({ width: 1, color: DARK.lineStrong })
            .backgroundColor(DARK.bgRaised)
            .onClick(() => {
              this.onLoadSample();
            })
            .accessibilityText('载入内置示例照片，CC0 免费素材')
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
      } else if (this.vm.sourceThumbPath.length > 0) {
        // v0.49.2 / P-F：引擎首帧到达前先显示项目缩略图（体感 3.5 s → ~0.3 s）。
        // 模糊 + 压暗 + 半透明：明确是「底片轮廓」而不是成片，避免假成片错觉；
        // 「显影中」进度仍由 `developingOverlay()`（判据 `vm.developingNow`）单独负责，
        // 本分支不改变 loading 覆盖层语义，也不参与 `renderingLocked()`（那是 VM 状态，不是画布节点）。
        Image(`file://${this.vm.sourceThumbPath}`)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Contain)
          .interpolation(ImageInterpolation.Low)
          .blur(8)
          .opacity(0.45)
          .transition(TransitionEffect.OPACITY.animation({ duration: 250, curve: pageCurve() }))
      }
      // 注：`open`（0–45%）不再单独画「读取照片」——显影两段共用**唯一**那处视觉，
      //     它在 Stack 的末尾（`developingOverlay()`，判据同为 `vm.developingNow`）。
      //     少一个「同一件事画两遍」的机会（v0.34.7 P0-A 的根因就是这种分叉）。

      // 原图层：分屏时按像素对齐地只露出左侧 ratio 部分；按住对比时整幅盖住。
      // 宽度必须用实测像素（stageW * ratio），不能用百分比——百分比会让 Image 按窄容器重新
      // 做 Contain，原图会被缩小，与右侧成片错位。
      if (this.pixmap !== null && this.originalPixmap !== null && !this.vm.developingNow) {
        // v0.55.0 / N1：开边框时成片比原图多一圈片基，原图只铺在「画面区」上（`pic()`，引擎给的
        // 片门四角）；片基那一圈左右两侧都是成片自己的边框，所以分割线划过时边框连续、画面对齐。
        // 引擎是把画面**拉伸**进片门的，这里用 Fill 与它一致。边框关着（pictureRect 为 null）
        // 走下面原封不动的旧分支。
        if (this.comparing && this.vm.pictureRect !== null) {
          Image(this.originalPixmap as image.PixelMap)
            .width(this.pic().w)
            .height(this.pic().h)
            .objectFit(ImageFit.Fill)
            .position({ x: this.pic().x, y: this.pic().y })
            .rotate({ angle: this.pic().angle })
            .transition(TransitionEffect.OPACITY.animation({ duration: 250 }))
        } else if (this.comparing) {
          Image(this.originalPixmap as image.PixelMap)
            .width(this.alignW())
            .height(this.alignH())
            .objectFit(ImageFit.Cover)
            .position({ x: (this.stageW - this.alignW()) / 2, y: (this.stageH - this.alignH()) / 2 })
            .transition(TransitionEffect.OPACITY.animation({ duration: 250 }))
        } else if (this.splitMode && this.stageW > 0 && this.vm.pictureRect !== null) {
          Stack({ alignContent: Alignment.TopStart }) {
            Image(this.originalPixmap as image.PixelMap)
              .width(this.pic().w)
              .height(this.pic().h)
              .objectFit(ImageFit.Fill)
              .interpolation(ImageInterpolation.High)
              .position({ x: this.pic().x, y: this.pic().y })
              .rotate({ angle: this.pic().angle })
          }
          .width(this.splitX())
          .height(this.stageH)
          .position({ x: 0, y: 0 })
          .clip(true)
        } else if (this.splitMode && this.stageW > 0) {
          Stack({ alignContent: Alignment.TopStart }) {
            // 原图与成片同矩形、同缩放：拖动分割线时画面是"被揭开/盖住"，不是"在滑"。
            Image(this.originalPixmap as image.PixelMap)
              .width(this.alignW())
              .height(this.alignH())
              .objectFit(ImageFit.Cover)
              .interpolation(ImageInterpolation.High)
              .position({ x: (this.stageW - this.alignW()) / 2, y: (this.stageH - this.alignH()) / 2 })
          }
          .width(this.splitX())
          .height(this.stageH)
          .position({ x: 0, y: 0 })
          .clip(true)
        }
      }

      // 分屏中线 + 两侧小标签（经理要求：原图在左、成品在右，各带一个小标签）。
      // 显影期不画：旧帧正在被替换，画着分割线和「原图/成品」只会与「显影中」叠在一起。
      if (this.splitMode && !this.comparing && !this.cropActive &&
        this.pixmap !== null && this.originalPixmap !== null &&
        this.stageW > 0 && !this.vm.developingNow) {
        Text('原图')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          // token-exempt: 压在照片上
          .fontColor('rgba(255,255,255,0.92)')
          // token-exempt: 压在照片上
          .backgroundColor('rgba(11,11,12,0.55)')
          .borderRadius(3)
          .padding({ left: 5, right: 5, top: 1, bottom: 1 })
          .position({ x: 8, y: this.stageH - 24 })
        Text('成品')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          // token-exempt: 压在照片上
          .fontColor('rgba(255,255,255,0.92)')
          // token-exempt: 压在照片上
          .backgroundColor('rgba(11,11,12,0.55)')
          .borderRadius(3)
          .padding({ left: 5, right: 5, top: 1, bottom: 1 })
          .position({ x: this.stageW - 44, y: this.stageH - 24 })

        Column() {
          Column()
            .width(SPLIT_LINE_W)
            .height(this.stageH)
            // 参考 https://spektralab.app/zh/：分割线是细的、低对比的白线，
            // 不是一条粗白杠（用户 2026-11-04 要求参照官方观感）。
            // token-exempt: 压在照片上
            .backgroundColor('rgba(255,255,255,0.72)')
          // 抓握点：白色圆钮 + 一对外向 chevron（`<>`），停在竖直中线。
          // 用户 2026-11-04 21:25 给了参考图标：白色实心圆、深色 `<>`、线穿过圆心。
          Stack({ alignContent: Alignment.Center }) {
            // ★ 2026-11 复审二：不再用 SymbolGlyph，也不用 Path 画。
            //   ① `sys.symbol.chevron_left/right` 的字形包围盒左右留白不一样，塞进等宽容器
            //      仍然「左箭离圆心远、右箭离圆心近」，怎么调 space 都不对称（用户两次指出）。
            //   ② `Path().commands()` 在本机被按包围盒缩放，真机截图里只剩一个黑点。
            //   现在用「去两条边的方块转 ±45°」拼 chevron：几何完全由我们决定，
            //   两枚各装 8×8 等宽容器、Row 居中 → 关于圆心严格对称，与字体/符号表无关。
            Row({ space: SPLIT_CHEV_GAP }) {
              Stack() {
                Column()
                  .width(SPLIT_CHEV)
                  .height(SPLIT_CHEV)
                  // token-exempt: 压在照片上
                  .border({ width: { left: SPLIT_CHEV_STROKE, top: SPLIT_CHEV_STROKE }, color: '#1C1C1E' })
                  .rotate({ angle: -45 })
              }
              .width(8)
              .height(8)
              .alignContent(Alignment.Center)
              Stack() {
                Column()
                  .width(SPLIT_CHEV)
                  .height(SPLIT_CHEV)
                  // token-exempt: 压在照片上
                  .border({ width: { right: SPLIT_CHEV_STROKE, top: SPLIT_CHEV_STROKE }, color: '#1C1C1E' })
                  .rotate({ angle: 45 })
              }
              .width(8)
              .height(8)
              .alignContent(Alignment.Center)
            }
          }
          .width(SPLIT_KNOB)
          .height(SPLIT_KNOB)
          .borderRadius(SPLIT_KNOB / 2)
          // token-exempt: 压在照片上
          .backgroundColor('#F2F2F2')
          // 圆钮中心 x = 分割线中心 x：线左边缘在 splitX − SPLIT_LINE_W/2，
          // 圆钮左边缘相对线容器再左移 SPLIT_KNOB/2 − SPLIT_LINE_W/2。
          .position({ x: -(SPLIT_KNOB / 2 - SPLIT_LINE_W / 2), y: this.stageH / 2 - SPLIT_KNOB / 2 })
        }
        .width(SPLIT_LINE_W)
        .height(this.stageH)
        .position({ x: this.splitX() - SPLIT_LINE_W / 2, y: 0 })

        // 命中区铺满整幅画布（原来只有 44 宽，手指一离开就收不到手势 → "拖不动"）。
        Row()
          .width('100%')
          .height(this.stageH)
          .backgroundColor(Color.Transparent)
          .position({ x: 0, y: 0 })
          // Block：否则 click 会冒泡到根 Stack，点中线会同时"退分屏 + 进全屏"。
          // ★ v0.54.0 审计 B1：Block 同时挡住祖先节点的手势——父 Stack 上的「长按看原图」与
          //   「点照片进全屏」在分屏（默认开启）下都收不到。所以这一层**自己**接这两件事：
          //   中线 ±40vp 内单击 = 退分屏，其余位置单击 = 全屏；长按任意处 = 看原图。
          .hitTestBehavior(HitTestMode.Block)
          .onClick((event: ClickEvent) => {
            // event.x 是这个层的局部坐标（贴 x=0，等价画布局部坐标，vp）
            // 拖动结束后 ArkUI 仍会补发一次 click：必须吞掉，否则"拖一下 = 顺手关掉分屏"。
            if (this.dragMoved) return;
            if (Math.abs(event.x - this.splitX()) <= 40) {
              this.onSplitToggle();
            } else {
              this.onFullscreen();
            }
          })
          .parallelGesture(
            LongPressGesture({ repeat: false, duration: COMPARE_HOLD_MS })
              .onAction(() => {
                if (this.dragMoved) return;
                this.onCompareStart();
              })
              .onActionEnd(() => {
                this.onCompareEnd();
              })
              .onActionCancel(() => {
                this.onCompareEnd();
              })
          )
          .gesture(
            PanGesture({ direction: PanDirection.Horizontal, distance: 1 })
              .onActionStart((event: GestureEvent) => {
                // 注意：fingerX 是屏幕坐标，splitX 是画布局部坐标，不能直接相减比较。
                // 命中层已铺满整幅画布，所以"在照片上横滑"就等于拖分割线，不再做距离判定。
                const g = this.fingerX(event);
                this.dragActive = true;
                this.dragLastX = g;
              })
              .onActionUpdate((event: GestureEvent) => {
                if (this.stageW <= 0 || !this.dragActive) return;
                // 增量法：线跟着手指走了多远就走多远（绝对映射会让"轻碰一下"直接跳过去，太灵敏）。
                const x = this.fingerX(event);
                if (!Number.isFinite(x)) return;
                const dx = x - this.dragLastX;
                this.dragLastX = x;
                this.dragMoved = true;
                this.onSplitRatio(splitFromDrag(this.splitRatio, dx, this.stageW));
              })
              .onActionEnd(() => {
                // 拖动结束后 ArkUI 会补发 click，延时复位标记把那次 click 吞掉。
                this.dragActive = false;
                setTimeout(() => { this.dragMoved = false; }, 300);
              })
              .onActionCancel(() => {
                this.dragActive = false;
                setTimeout(() => { this.dragMoved = false; }, 300);
              })
          )
      }

      // ★ v0.34.7 P0-A：全页**唯一**的「显影中」视觉——注意它是 Stack 的**最后一个**子节点
      //   （所有上层画完才画它），否则分屏中线/圆钮会盖在它上面（2026-11-06 实测：46% 时
      //   「显影中」三个字被白色圆钮压掉一半，看起来就像「文字被另一层压暗」）。
      //   判据与页面锁**同一个** `vm.developingNow`（排队期 + open + render），视觉与锁不可能再错位。
      //   hitTestBehavior 透明：不抢照片区的手势，显影期的「不许动」由页面级的渲染锁负责（FR-102）。
      if (this.vm.developingNow) {
        Column() {
          this.developingOverlay()
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .hitTestBehavior(HitTestMode.Transparent)
      }

    }
    .width('100%')
    .height('100%')
    .clip(true)
    // 记录实测尺寸：分屏的原图裁剪依赖像素宽度（见上面的注释）。
    .onAreaChange((_old: Area, area: Area) => {
      this.stageW = Number(area.width);
      this.stageH = Number(area.height);
    })
    // 整块画布就是全屏热区（不必瞄准角落）；长按 300 ms 看原图（M4-1），两者不冲突。
    .onClick(() => {
      this.onFullscreen();
    })
    .gesture(
      LongPressGesture({ repeat: false, duration: COMPARE_HOLD_MS })
        .onAction(() => {
          this.onCompareStart();
        })
        .onActionEnd(() => {
          this.onCompareEnd();
        })
        .onActionCancel(() => {
          this.onCompareEnd();
        })
    )
    // 底色用 bgBase：和页面同色，Contain 留的边不会变成两块深浅不一的板。
    .backgroundColor(DARK.bgBase)
    .borderRadius(12)
  }
}

/** 路由参数：首页点卡片进来时带 `projectId`（无参 = 旧路径，走内置样张）。 */
interface EditorParams {
  projectId?: string;
}

@Entry
@ComponentV2
struct S2Editor {
  @Local vm: EditorVM = editorVM();

  /** 0 = 38%（横滑一档），1 = 82%（六卡 + 配对 + 重建进度）。 */
  @Local private hasImmersive: boolean = false;
  /** 状态栏高度（vp）：布局全屏后窗口原点就是屏幕 (0,0)，顶栏必须自己让这一段。 */
  @Local private statusBar: number = 0;

  /** 当前选中的 chip：空串 = 未选，情境滑杆整段高度为 0（用户拍板的默认态）。 */
  /** 导出页（F5）：顶栏第三圆钮与胶囊第四项都走这里。 */
  /** v0.45.0 / FR-130：印相页上排「类别」下标（PRINT_CATEGORIES）；下排 chip 跟着它换。 */
  @Local printCat: number = 0;
  @Local exportOpen: boolean = false;
  /** 0 胶片 / 1 印相 / 2 前期。导出已移到右上角下拉。 */
  // 用户 2026-11-04：打开图片默认停在「胶片」（原来默认印相）。
  @Local activeTab: number = 0;
  // 新手教程：只在本页内渲染（400ms 等转场落定）。
  /** v0.42.0 / A：材料页内的子切换 0 胶片 / 1 边框 / 2 相纸（卡片行正上方的三个 chip）。 */
  @Local materialSub: number = 0;
  /**
   * v0.56.6 / FR-196：胶片品牌二级筛选（'全部' 或 orderedFilms() 里某个 brand）。
   * ★ 只是**视图过滤**，不写 VM、不持久化：换页签 / 重进编辑器一律复位为「全部」。
   */
  @Local filmBrandFilter: string = FILM_BRAND_ALL;
  /** v0.42.0 / D：调色页第一级分组 0 基础 / 1 LGG / 2 曲线 / 3 HSL。 */
  @Local gradeGroup: number = 0;
  /** v0.42.0 / D：当前正在编辑的参数下标（第二级 chip），同屏只渲染它那一条滑杆。 */
  @Local gradeKnob: number = 0;
  /** v0.42.0 / B：待应用裁切框（显示帧归一化），拖动中只改它，应用前绝不渲染。 */
  @Local pendingCrop: CropRect = { x: 0, y: 0, w: 1, h: 1 };
  /**
   * v0.56.0 / A2：待应用的透视角（**源帧**归一化，与引擎 `geometry_keystone_*` 同空间）。
   * 拖动只改它，点「应用透视」才写进几何并重建；identity 时是单位方框。
   */
  @Local pendingKeystone: KeystoneCorners = identityKeystone();
  /** v0.42.0 / B：比例卡下标（0 原始 / 1 1:1 / 2 3:2 / 3 2:3 / 4 4:3）；-2 = 手拖自由。 */
  @Local cropRatioIndex: number = 0;
  /** v0.42.0 / B：锁定的像素宽高比（0 = 自由）；只在拖动中生效。 */
  @Local cropAspect: number = 0;
  // 分屏缩略图带：设置里可关（默认关）。AppStorage 由 S6Settings/EntryAbility 维护。
  @Local showStrip: boolean = false;
  // 照片区可用高度（由中部 Column 实测）：竖图必须靠它收敛，否则按宽度算出的高度会把信息行顶出屏幕。
  @Local colH: number = 0;
  /** 当前参数 chip 的**稳定英文 key**（不是中文文案）；显示用 `deckLabel()`。 */
  @Local deckChip: string = CHIP_EXPOSURE;
  /** G9：RAW 白平衡正在重解码（滑动只改显示值，防抖后才跑）。 */
  @Local private wbBusy: boolean = false;
  /** G9：重解码防抖定时器 + 版本号（过期结果必须丢弃并 dispose）。 */
  private wbTimer: number = -1;
  private wbSeq: number = 0;
  /** 串行链：同一时刻只允许一次 RAW 重解码（共用一个 preview 临时文件）。 */
  private wbChain: Promise<void> = Promise.resolve();
  /** v0.44.5 / FR-126：前期页上排「类别」下标（SHOOT_CATEGORIES）；下排 chip 跟着它换。 */
  @Local shootCat: number = 0;
  /** v0.46.3：二级 chip 行共用一个 Scroller；切一级/分组时回到最左，避免上一组的滚动偏移把
   *  LGG 的 Gain R/G 等靠右 chip 留在视口外（用户实测「Gain R/G 点不动」= Scroll 裁剪）。 */
  private chipScroller: Scroller = new Scroller();
  /** v0.46.0 / FR-138：曲线 B 案内联展开态（无 sheet、无遮罩）。 */
  @Local curveInline: boolean = false;
  /** v0.46.0：HSL 属性段控下标（0 色相 / 1 饱和 / 2 明度）；与 gradeKnob = 带×3+属性 同步。 */
  @Local hslAttr: number = 0;
  /** v0.59.17 / G6：平衡组的属性段控下标（0 色相 / 1 饱和 / 2 明暗）。 */
  @Local balanceAttr: number = 0;
  /** v0.46.0：背印内联二级参数（0 开关 / 1 格式 / 2 位置 / 3 字号 / 4 亮度）。 */
  @Local imprintSub: number = 1;
  /**
   * v0.45.1 / FR-131：参数区收起态摘要的缓存。
   * ★ 为什么不直接在 Text 里调 `curveSummaryText()`：ArkUI 的 @Builder 子树在弹层开关时
   *   不会重算（实测关闭后仍显示「未修改」），把摘要做成 @Local + 文本直接读它，
   *   在打开/关闭弹层时显式刷新，行为稳定。
   */
  @Local curveSummaryCache: string = 'RGB · 5 点 · 未修改';
  @Local cropSummaryCache: string = '原始';
  /** 正在编辑的通道：'rgb' | 'r' | 'g' | 'b'（组件只换数组，曲线本身在 VM 里）。 */
  @Local curveChannel: string = 'rgb';
  /**
   * 正在编辑的 HSL 带（0…7）。属于「界面选择」而不属于参数：
   * 不进 VM、不进快照/配方/撤销（切带不应产生一步撤销）。
   */
  @Local hslBand: number = 0;
  /**
   * 胶片行预览：filmId → 已落盘的 JPEG 绝对路径。
   * ★ 每次更新都**整体换一个 Map**：V2 的 @Local 只认赋值，不认原地 set。
   */
  @Local private previewPaths: Map<string, string> = new Map<string, string>();
  /** 边框行：片门 id → 渲染成品绝对路径。没有条目＝画白块。 */
  @Local private framePaths: Map<string, string> = new Map<string, string>();
  /** 相纸行预览（当前照片 × 当前胶片 × 每种相纸）的落盘路径。 */
  @Local private paperPaths: Map<string, string> = new Map<string, string>();
  /** Map 内部改动不会触发刷新，用它当版本号。 */
  @Local private frameTick: number = 0;
  /**
   * 三张预览表的「分组键」= 项目 + 源图尺寸 + 相纸 + 胶片。
   * ★ v0.29.0：只有这个键变了才整表作废（换图/换相纸/换胶片）；切页签不动它。
   */
  private previewGroup: string = '';
  /**
   * 配置版本号（marketConfig 每次写盘 +1）：卡片行的 ForEach key 把它带上了，
   * 市场页改完显隐/顺序，回到编辑器就能重建卡片行，不用等页面重进（v0.15.1）。
   */
  @Local private marketRev: number = 0;
  /** 当前可见区间（List 的 onScrollIndex 写入，延迟启动时用它补第一轮）。 */
  private previewFirst: number = 0;
  private previewLast: number = 3;
  private previewTimer: number = -1;
  private previewArmed: boolean = false;
  @Local exportMenu: boolean = false;
  /** MA-1：分享按钮的同步闸门（非状态，不参与绘制）。 */
  private shareBusy: boolean = false;
  @Local exportMode: number = 0;
  /** v0.34.5 / FR-103：16bit TIFF 的色彩标签（默认线性 = v0.34.4 的行为）。
   *  选中即写 preferences 的 `di_tagging`，关面板 / 重启都保留，下次导出生效。 */
  @Local private diTagging: DiTagMode = 'linear';
  /** 导出进行中：盖一层不可穿透的进度层，期间不许做任何操作（用户 2026-11-03 21:18）。 */
  @Local exporting: boolean = false;
  /** v0.57.1：导出轮次。旧轮的 finally 只能收自己那轮的遮罩，不能拆掉新导出的。 */
  private exportRunId: number = 0;
  /** v0.56.6：用户在遮罩上按了「取消」——回来后不要再弹「已取消保存」（那是系统 picker 取消的文案）。 */
  @Local exportCanceledByUser: boolean = false;
  @Local exportElapsed: number = 0;
  private exportTimer: number = -1;
  /** 全屏查看态（R-02.2）：只盖一层黑底 Contain，不动 VM、不重渲染。 */
  @Local fullscreen: boolean = false;
  /** 照片可用框（vp）：由 photoStage 的 onAreaChange 写入，用来算 Contain 尺寸。 */
  @Local boxW: number = 0;
  @Local boxH: number = 0;
  /** 上一笔手指位置（vp）：拖动走"逐笔增量累加"，不依赖 offsetX 的语义。 */
  private dragLastX: number = 0;
  private splitLastX: number = 0;

  /** 手势当前的横坐标，统一换算成 vp（`fingerList[0].localX` 实测是物理像素）。 */
  private fingerX(event: GestureEvent): number {
    const f = event.fingerList;
    if (f === undefined || f.length === 0) return NaN;
    return Number(f[0].localX);
  }
  /** 全屏里那行「点按退出」，3 s 后淡出。 */
  @Local hintVisible: boolean = true;
  /** 全屏用的 PixelMap 就是 VM 缓存那一份（同一对象，不重新解码）。 */
  @Local fullPixmap: image.PixelMap | null = null;
  private hintTimer: number = -1;
  // 新手教程：本页只渲染编辑器步骤；照片区矩形由 photoStage 的 onAreaChange 实测。
  @Local private tourOn: boolean = false;
  @Local private tourPhotoRect: TourRect | null = null;
  @Local private tourW: number = 360;
  @Local private tourH: number = 780;
  private tourTimer: number = -1;

  /** 全屏手势态：zoom 是总倍率，offset 是平移（vp，相对居中位置）。 */
  @Local enterFade: number = 1;
  private enterFadeTimer: number = -1;
  @Local zoom: number = FS_MIN_SCALE;
  @Local offsetX: number = 0;
  @Local offsetY: number = 0;
  /** 手势起始快照：捏合/拖动都按「起点 + 增量」算，避免累积误差。 */
  private baseScale: number = FS_MIN_SCALE;
  private baseOffsetX: number = 0;
  private baseOffsetY: number = 0;
  /** 全屏层的实际尺寸（vp），由 onAreaChange 写入；边界按它算。 */
  private stageW: number = 0;
  private stageH: number = 0;
  /** v0.46.3：参数区可用内容宽（vp），HSL 标题行据此决定是否让位状态提示。 */
  private contentW: number = 360;
  /** 原图像素尺寸（px）：Contain 下先算实际显示尺寸，再乘 scale 才是可拖动范围。 */
  private imgW: number = 0;
  private imgH: number = 0;
  /** 捏合进行中 / 刚结束：onClick 判它，避免缩放后补发的 click 把全屏关掉。 */
  private gestureActive: boolean = false;
  private gestureTimer: number = -1;
  /** 单指拖动是否生效（只有 zoom > 1 才接管，1× 时留给单击退出）。 */
  private panActive: boolean = false;
  /** 对比模式（M4-1）：按住画布或按住「对比」就看原图。 */
  @Local comparing: boolean = false;
  /** 分屏对比（经理 2026-11-04）：左原图、右成品，默认开；点中线切到单张成品。 */
  @Local splitMode: boolean = true;
  @Local dragActive: boolean = false;
  @Local splitRatio: number = 0.5;
  /** 缩略图带实测宽度与拖动基准（PanGesture offsetX 是相对起点的累计量）。 */
  @Local splitBarW: number = 0;
  @Local splitDragBase: number = 0.5;
  private compareTimer: number = -1;
  /** 直方图 sheet。 */
  @Local histoOpen: boolean = false;
  /** v0.30.5 参数说明弹框：entry 为本次点开的那条（查不到文案的标签不会有「!」）。 */
  @Local helpOpen: boolean = false;
  @Local helpEntry: GuideEntry = EMPTY_GUIDE_ENTRY;
  /** v0.32.0 日期背印设置面板：半屏浮层（不是 bindSheet，好让「!」的说明弹框能压在它上面）。 */
  @Local imprintOpen: boolean = false;
  /**
   * v0.33.0 材料详情浮层（胶片/边框/相纸卡片右上角「!」）。
   * kind/id 是 marketData 的键，preview 是本机渲染结果（空串 → 详情退回封面素材）。
   */
  @Local materialOpen: boolean = false;
  @Local materialKind: string = 'film';
  @Local materialId: string = '';
  @Local materialPreview: string = '';
  /** v0.48.0 / C1-c：配方库弹层（顶栏收藏圆钮）。 */
  @Local presetOpen: boolean = false;
  /** 上一次点「!」的时刻（ms）：卡片 onClick 靠它识别「这一下是点「!」冒上来的」。 */
  private materialBadgeAt: number = 0;
  /** 300 ms 同键节流表：key = 操作名（tab:1 / undo / film:portra_400 …）。 */
  private lastTapAt: Map<string, number> = new Map<string, number>();
  private bigHistoSettings: RenderingContextSettings = new RenderingContextSettings(true);
  private bigHistoCtx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.bigHistoSettings);
  /** 印相内点「相纸」钻进 PaperSheet 后，关掉要回到印相抽屉而不是 chip 行。 */
  /** 离开编辑器只跑一次（closeSession 是异步的，系统返回键可能连按）。 */
  private leaving: boolean = false;
  /** 已发起打开的 projectId：aboutToAppear 与 onPageShow 不重复打开同一张。 */
  @Local private openedProjectId: string = '';

  aboutToAppear(): void {
    // 底部操作区 = 屏幕高的 16%（限定 132–180 vp）。
    // 这是用户要的「不管怎么切 tab，照片都不动」的前提：三个 tab 共用同一个总高。
    try {
      const screen = display.getDefaultDisplaySync();
      const screenVp = px2vp(screen.height);
      this.contentW = px2vp(screen.width) - SPACE.pageH * 2;
      // 用户 2026-11-04：参数区上方空白太大 → 整体降一档（照片更大、间距更紧）。
      // v0.45.0 / FR-128：参数区总高改成常量 DECK_TOTAL，不再随屏幕比例浮动；
      // 屏幕比例只用于提示（保留读取，避免未使用变量告警）。
      void screenVp;
      this.showStrip = AppStorage.get<boolean>('showSplitStrip') ?? false;
    } catch (error) {
      this.showStrip = AppStorage.get<boolean>('showSplitStrip') ?? false;
    }

    // V2 组件不支持 @StorageProp：EntryAbility 在 loadContent 前已把探测结果写进 AppStorage。
    this.hasImmersive = AppStorage.get<boolean>('hasImmersive') ?? false;
    this.statusBar = topInset();
    // 卡片行的显示集合/顺序来自「市场 › 材料配置」；进编辑器先把它灌进 AppStorage。
    warmUp(getContext(this) as common.UIAbilityContext);
    // v0.34.5 / FR-103：上次选的 TIFF 色彩标签（没存过 = linear）。
    this.diTagging = loadDiTagging(getContext(this) as common.UIAbilityContext);
    this.openProject();
    // 教程从首页「用示例照片开始」进来时，等转场与首帧落定再挂浮层。
    this.scheduleTour();
    // v0.59.28：进页淡入兜底。`router` 路径上页面级转场可能整段不播
    // （AGENTS §1.4 首启链事故：两页都挂着 250ms，实测仍 2 帧 / 6ms），所以页面自己从 0 淡入，
    // 不依赖 router 语义；`pageTransition()` 保留 —— 两条都生效时只是淡得更快，不会跳变。
    // 必须先归 0：页面实例若被复用，不能停在 1 直接跳出来。
    this.enterFade = 0;
    try {
      this.getUIContext().animateTo({ duration: ENTER_FADE_MS, curve: pageCurve() }, () => {
        this.enterFade = 1;
      });
    } catch (error) {
      this.enterFade = 1;
    }
    // 看门狗：万一当前上下文没有动画（首帧未就绪 / 系统关动画），也必须回到 1，
    // 否则整页停在透明态等于白屏。
    if (this.enterFadeTimer >= 0) clearTimeout(this.enterFadeTimer);
    this.enterFadeTimer = setTimeout(() => {
      this.enterFadeTimer = -1;
      if (this.enterFade < 1) this.enterFade = 1;
    }, ENTER_FADE_MS + 200);
  }

  /** 教程排期：只在本页有步骤、且本页还没讲完时，700ms 后出现。 */
  private scheduleTour(): void {
    if (this.tourOn || this.tourTimer >= 0) return;
    if (!tourFlow.active || !hasStepsForPage('editor') || tourFlow.isPageDone('editor')) return;
    this.tourTimer = setTimeout(() => {
      this.tourTimer = -1;
      this.showTour();
    }, 700);
  }

  /** 取窗口真实尺寸后挂浮层；首页那两步已经走过的话，这里把首页标记为完成。 */
  private async showTour(): Promise<void> {
    if (this.tourOn || this.leaving) return;
    if (!tourFlow.active || tourFlow.isPageDone('editor')) return;
    let widthVp = 360;
    let heightVp = 780;
    try {
      const win = await window.getLastWindow(getContext(this));
      const rect = win.getWindowProperties().windowRect;
      widthVp = px2vp(rect.width);
      heightVp = px2vp(rect.height);
    } catch (error) {
      try {
        const info = display.getDefaultDisplaySync();
        widthVp = px2vp(info.width);
        heightVp = px2vp(info.height);
      } catch (inner) {
        // 保底 360×780。
      }
    }
    if (this.leaving) return;
    if (tourFlow.current >= firstStepOfPage('editor')) tourFlow.markDone('home');
    this.tourW = widthVp;
    this.tourH = heightVp;
    this.tourOn = true;
    console.info(`[TOUR] editor show ${widthVp}x${heightVp} step=${tourFlow.indexFor('editor') + 1}`);
  }

  /** 暂停：只收浮层与计时器，不写 seen（离开页面不算完成）。 */
  private pauseTour(): void {
    if (this.tourTimer >= 0) {
      clearTimeout(this.tourTimer);
      this.tourTimer = -1;
    }
    if (this.tourOn) this.tourOn = false;
  }

  /**
   * 进编辑器：有 `projectId` 就恢复那张照片和它的配方（FR-23），否则走内置样张。
   * 引擎只在这里创建 —— 首页不预加载（FR-23 验收 ⑥）。
   *
   * ★ 真机 bug（A → 首页 → B 画布仍是 A）：VM 是单例，必须先 `vm.beginOpen()`
   *   作废旧任务并清空上一张图的帧状态，再开始任何 await。
   * ★ `openedProjectId` 比对：aboutToAppear 与 onPageShow 可能先后触发，
   *   同一个 projectId 只打开一次（页面实例被复用时尤其重要）。
   * `force` 只给 onPageShow 的「模拟开关改了，失败态重跑」用。
   */
  private async openProject(force: boolean = false): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    const logPath = `${context.filesDir}/latent.log`;
    const params = router.getParams() as EditorParams;
    const id = params !== undefined && params !== null && params.projectId !== undefined
      ? params.projectId : '';
    if (!force && id.length > 0 && id === this.openedProjectId) return;
    this.openedProjectId = id;
    // v0.54.0 审计 H2：市场页「套用到当前照片」靠它判断有没有当前项目（原来全仓没人写）。
    AppStorage.setOrCreate<string>('editorProjectId', id);
    // 第一件事：作废所有在飞的渲染/解码，清空帧状态；画布立刻回到加载态。
    const job = this.vm.beginOpen(id, logPath);
    // v0.49.2 / P-F：缩略图路径必须在**任何大图解码之前**就位。首帧卡顿的真因是
    // `prepareImage` 同步解码 64 MB 原图（1044 ms convert + 697 ms openSession），
    // 在此之前画布什么都没有。这里只做一次 `fs.accessSync`，PATH 在 `loadProject`
    // 的 await 之前就设好，画布立刻能显示模糊占位（体感 3.5 s → ~0.3 s）。
    // `beginOpen` 已清空 sourceThumbPath，所以这里是「新项目的缩略图」而不是上一张的。
    if (id.length > 0) {
      const thumbPath = `${projectStore(context, logPath).rootDir}/${id}/thumb.jpg`;
      this.vm.sourceThumbPath = fs.accessSync(thumbPath) ? thumbPath : '';
    }
    if (id.length === 0) {
      this.vm.boot(context, logPath, null, job).then(() => {
        // boot 期间用户已返回：别再给已销毁的页面跑预览（v0.15.1）。
        if (this.leaving) return;
        this.attachFilmPreview();
      }).catch((error: Error) => {
        this.vm.failImage(error.message);
      });
      return;
    }
    const store = projectStore(context, logPath);
    const project: LoadedProject | null = await store.loadProject(id);
    if (project === null) {
      // v0.54.0 审计 B8：用户已经返回了就别再写单例 VM（failStreak/degraded 会带进下一个工程）。
      if (!this.leaving) this.vm.failImage('项目已不存在');
      return;
    }
    let prepared: PreparedImage | null = null;
    try {
      // 16bit 项目：`source.jpg` 只是预览，真正的源是 `source.tif`——重新解一遍，
      // 这样打开旧项目也不会把 16bit 悄悄降成 8bit。
      const tifPath = `${store.rootDir}/${id}/source.tif`;
      if ((project.recipe.sourceBits ?? 8) >= 16 && fs.accessSync(tifPath)) {
        // G9：RAW 项目要按配方里的白平衡重解；temp=0 / 老项目仍是相机白平衡。
        // `sourceRaw` 缺失的老项目走 prepareTiff 的按内容回退，回退结果会带 rawSource=true。
        prepared = project.recipe.sourceRaw === true
          ? await prepareRaw(context, tifPath, logPath, openPixelBudget(),
            normalizeRawWb(project.recipe.rawWb))
          : await prepareTiff(context, tifPath, logPath);
      } else {
        const buffer = this.readPhoto(`${store.rootDir}/${id}/source.jpg`);
        prepared = await prepareImageAsync(buffer, PHOTO_LONG_EDGE);
      }
    } catch (error) {
      if (!this.leaving) this.vm.failImage(error instanceof Error ? error.message : '原图读取失败');
      return;
    }
    if (this.leaving) return;   // loadProject 期间用户已返回 → 别再起会话
    this.vm.bindProject(id, store);
    // v0.54.0 / #51：上次编辑被打断（杀进程/崩溃）留下了草稿 → 问用户要不要接着改。
    // 在 boot 之前问：恢复就直接用草稿配方起会话，不必先渲一遍旧配方再重建。
    const recipe = await this.resolveDraft(store, id, project.recipe, logPath);
    if (this.leaving) return;
    const session: BootSession = { prepared: prepared, recipe: recipe };
    try {
      await this.vm.boot(context, logPath, session, job);
      // 主图会话已经建好，才把照片交给胶片行预览（预览永远排在主图后面）。
      if (this.leaving) return;   // boot 期间已返回：不再入队
      this.attachFilmPreview();
    } catch (error) {
      this.vm.failImage(error instanceof Error ? error.message : '项目打开失败');
    }
  }

  onPageShow(): void {
    const params = router.getParams() as EditorParams;
    const id = params !== undefined && params !== null && params.projectId !== undefined
      ? params.projectId : '';
    // ★ v0.29.0：首页刚批量删过项目。当前这一张在被删名单里就直接回首页，
    // 别对着已经不存在的目录继续渲染（缩略图会全白）。
    const deleted = AppStorage.get<string>('deletedProjectIds') ?? '';
    if (id.length > 0 && deleted.split(',').indexOf(id) >= 0) {
      AppStorage.setOrCreate<string>('deletedProjectIds', '');
      this.leaveEditor();
      return;
    }
    // 市场页可能刚改过显隐/顺序：重读版本号，卡片行的 ForEach key 随之变化 → 重建。
    this.marketRev = AppStorage.get<number>('marketRev') ?? 0;
    // 设置页可能刚切了输入色彩空间（SHOOT 类参数，只能重开会话生效）：
    // 不一致就在这条已有路径上自动重建，用户返回时看到的已经是新档渲染的画面。
    this.vm.syncInputSpace();
    // v0.54.0 审计 H1：设置页刚切了「胶片边框与日期背印」→ 按新开关补一次边框提交。
    this.vm.syncFrameSetting();
    // R11：如果上一次是被切后台/来电打断的，这里按当前参数补渲一次（取消的那一次不会自己回来）。
    // 放在 syncInputSpace 之后调也没用——它自己会抢一个 epoch，所以先让补渲起链，
    // space 变了再被超车一次就行（单飞闸门只多跑一趟，不并发）。
    this.vm.handlePageShow();
    // 卡片实时预览被关掉时，已经入队的任务也要停（不是只不再新增）。
    if (!liveCardsEnabled()) filmPreviewService.cancelPending();
    // 自动化 mock 标志（--ps mockRender）可能刚被改过：回到编辑器时如果还停在失败态，重跑一次。
    if (this.vm.mock && !this.vm.busy && this.vm.renderState === 'failed') {
      this.openProject(true);
      return;
    }
    // 同一个 projectId 不重复打开；只有路由参数真的换了才重开。
    if (id !== this.openedProjectId) this.openProject();
    // 从后台/其它页回来时，胶片行若还开着，重新起预览队列（照片没变则直接命中缓存）。
    if (this.activeTab === 0) this.syncMaterialPreview();
    this.consumePendingPreset();
    // v0.54.0 审计 B3：onPageHide 会 pauseTour()，原来只有 aboutToAppear 排期，切后台回来教程就没了。
    this.scheduleTour();
  }

  /**
   * v0.54.0 审计 H2：市场页「套用到当前照片」把配方 id 放进 AppStorage `pendingPresetApply`，
   * 原来没有任何地方读它（提示「打开编辑器即可套用」，实际什么都不发生）。
   * 这里与配方抽屉走同一条路：applyPlan(current, body) → vm.applyPreset(merged)，一次重建。
   * 会话还没起来时先不消费，等首帧后下一次 onPageShow 再套（键保留）。
   */
  private consumePendingPreset(): void {
    const pid = AppStorage.get<string>('pendingPresetApply') ?? '';
    if (pid.length === 0) return;
    if (this.vm.developingNow || !this.frameReady()) return;
    AppStorage.setOrCreate<string>('pendingPresetApply', '');
    const body = presetService().load(getContext(this) as common.UIAbilityContext, pid);
    if (body === null) {
      promptAction.showToast({ message: '配方已损坏，无法套用' });
      return;
    }
    const plan = applyPlan(this.vm.currentRecipe(), body);
    this.vm.applyPreset(plan.merged).then(() => {
      promptAction.showToast({ message: '已套用配方' });
    }).catch((error: Error) => {
      promptAction.showToast({ message: `套用失败：${error.message}` });
    });
  }

  /** 系统返回键：全屏 → 导出页 → 回首页。 */
  onBackPress(): boolean {
    // 导出中禁止离开：在途的 taskpool 导出持有会话 token，页面一销毁就 closeSession，
    // 导出遮罩/定时器也会变成僵尸。native 侧其实有 `g_mu` 把 render/close 串行化（不会崩），
    // 但导出没有「取消」语义，让人排队等 2 s 体验更差，所以这里直接拒绝。
    if (this.vm.busy) {
      // R11：正在重建时按返回 = 放弃这次显影（有上一张成片就恢复它并回到 full/idle），
      // 不再把人卡在「显影中」。导出中不这么干（在途 taskpool 持有 token，见下）。
      if (this.exporting) {
        // v0.56.6：导出遮罩上有了「取消」按钮，返回键仍拦截，但把新入口提示给用户。
        promptAction.showToast({ message: '正在导出，可点击「取消」按钮' });
        return true;
      }
      const hadFrame = this.vm.frameReady;
      this.vm.cancelRender();
      if (!hadFrame) {
        // v0.54.0 审计 B4：首帧还没出来就按返回——原来停在一张模糊缩略图上，没有转圈、
        // 没有重试，onPageShow 也不会重开（openedProjectId 已经相同）。没有成片可回，直接离开。
        this.leaveEditor();
        return true;
      }
      promptAction.showToast({ message: '已放弃本次显影，再按一次返回', duration: 1500 });
      return true;
    }
    if (this.exporting) {
      // v0.56.6：返回键仍拦截，提示走遮罩上的「取消」按钮。
      promptAction.showToast({ message: '正在导出，可点击「取消」按钮' });
      return true;
    }
    if (this.fullscreen) {
      if (this.isZoomed()) {
        this.resetZoom(true);
        return true;
      }
      this.exitFullscreen();
      return true;
    }
    // 导出页是同一页面的一个视图，返回键先回 chip 行（不涉及配方，直接切）。
    if (this.exportOpen) {
      this.exportOpen = false;
      return true;
    }
    // v0.54.0 审计 B9：实际用的导出下拉是 exportMenu（exportOpen 从没被置 true）。
    // 菜单开着时返回键先收菜单，而不是直接退出编辑器。
    if (this.exportMenu) {
      this.exportMenu = false;
      return true;
    }
    // v0.59.32：页内浮层开着时，返回键先关浮层，而不是直接退出编辑器。
    // 顺序 = 视觉上最上层优先：说明弹框（bindSheet，挂在根节点、可压在背印之上）→
    // 直方图 sheet（bindSheet）→ 配方库 → 材料详情 → 背印（build() 里挂载顺序即 z 序）。
    // 说明 / 直方图沿用各自 onDisappear 的裸赋值；三个自绘浮层必须走 fadeLayer()，否则关闭侧没有动画。
    if (this.helpOpen) {
      this.helpOpen = false;
      return true;
    }
    if (this.histoOpen) {
      this.histoOpen = false;
      return true;
    }
    if (this.presetOpen) {
      this.fadeLayer(() => {
        this.presetOpen = false;
      });
      return true;
    }
    if (this.materialOpen) {
      this.fadeLayer(() => {
        this.materialOpen = false;
      });
      return true;
    }
    if (this.imprintOpen) {
      this.fadeLayer(() => {
        this.imprintOpen = false;
      });
      return true;
    }
    this.leaveEditor();
    return true;
  }

  /** 离开编辑器：`saveRecipe` →（等 native 渲染收尾）→ `closeSession` → `router.back()`。只执行一次。 */
  private leaveEditor(): void {
    if (this.leaving) return;
    this.leaving = true;
    // 二次返回落在这里时 `cancelRender()` 只作废了 JS 任务，taskpool 上的 `latent.render`
    // 还在跑（全程持 native 的 `g_mu`，cpp/napi_init.cpp:44），而 closeSession 要拿同一把锁
    // → 会静默 1–2 s 像卡死。先给一句反馈，再把 close 排到渲染收尾之后（VM 内部还有 4 s 兜底）。
    if (this.vm.renderInFlight) {
      promptAction.showToast({ message: '正在停止显影…', duration: 1500 });
      this.vm.waitRenderSettled().then(() => {
        this.finishLeave();
      }).catch(() => {
        this.finishLeave();
      });
      return;
    }
    this.finishLeave();
  }

  private finishLeave(): void {
    AppStorage.setOrCreate<string>('editorProjectId', '');
    // v0.49.2 / P-C：关闭会话后显式归还空闲显存池。会话默认保留池（同尺寸重开首帧
    // 省 ~962 ms 的首次触碰），但 773 MB 不能在离开编辑器后常驻 —— Vulkan 后端没有
    // 内存压力回调。fire-and-forget：不和返回动画抢时间，失败也不过是晚一点回收。
    this.vm.closeSession().then(() => {
      trimPool().catch(() => { /* 回收失败下次离场再试 */ });
      router.back();
    }).catch(() => {
      trimPool().catch(() => { /* 同上 */ });
      router.back();
    });
  }

  onPageHide(): void {
    this.pauseTour();
    // R11：先取消在飞渲染 / 清 pending 队列（但不关会话，回来要复用）。
    // 不取消的话：2.3 s 的重建在后台继续烧算力，回来时渲染的已经是走之前的参数。
    this.vm.handlePageHide();
    // 被切后台 / 上滑回桌面也要把配方落下，不能等下一次防抖。
    this.vm.persistRecipeNow();
    // 预览任务在后台没有意义，还会和回来后的首帧抢引擎。
    this.disarmFilmPreview();
    // G9：后台不再发起 RAW 重解码；已排期的作废（回来时用户可再拉一次）。
    if (this.wbTimer >= 0) {
      clearTimeout(this.wbTimer);
      this.wbTimer = -1;
    }
    this.wbSeq++;
    if (this.hintTimer >= 0) {
      clearTimeout(this.hintTimer);
      this.hintTimer = -1;
    }
    if (this.gestureTimer >= 0) {
      clearTimeout(this.gestureTimer);
      this.gestureTimer = -1;
    }
  }

  /** 页面销毁兜底：导出定时器必须停，否则 interval 会一直 mutate 已销毁组件。 */
  aboutToDisappear(): void {
    this.pauseTour();
    if (this.enterFadeTimer >= 0) {
      clearTimeout(this.enterFadeTimer);
      this.enterFadeTimer = -1;
    }
    this.fullPixmap = null;
    // ★ v0.29.0：路径表只在这里（页面真的销毁）才清 —— 切页签一律保留，
    //   否则切回来每个卡片都得重新渲一遍（用户 2026-11-05 的原始诉求）。
    this.previewPaths = new Map<string, string>();
    this.framePaths = new Map<string, string>();
    this.paperPaths = new Map<string, string>();
    // 预览的第二会话必须一起关，否则页面销毁后 native 还留着一个 token。
    this.disarmFilmPreview(true);
    // G9：页面销毁时作废在飞 / 排期的 RAW 重解码（结果会被 dispose，不会碰已销毁的 VM）。
    if (this.wbTimer >= 0) {
      clearTimeout(this.wbTimer);
      this.wbTimer = -1;
    }
    this.wbSeq++;
    // v0.54.0 审计 B7：正常返回时 finishLeave 已经关过会话。再关一次会 jobSeq++ 并释放帧，
    // 若下一个编辑器实例已经 beginOpen（A → 首页 → 快速进 B），就把 B 的任务作废了。
    if (!this.leaving) this.vm.closeSession().catch(() => {});
    this.endExportClock();
  }

  /** 进全屏：不重建像素图，滚动位置和 Tab 都在组件树里原样保留。 */
  private enterFullscreen(): void {
    if (this.fullscreen) return;
    // 成片没出来就别进全屏：进去只有黑底和手势，用户会以为卡住了。
    if (!this.frameReady()) {
      logBars('enter skipped (frame not ready)');
      return;
    }
    this.fullPixmap = this.vm.getPixelMap();
    this.ensureStageSize();
    this.readImageSize();
    this.resetZoom(false);
    // ★ 审核驳回第 2 条（2026-11-18）：这里原来是裸的 `this.fullscreen = true`。
    //   全屏层虽然写了 `.transition(OPACITY.animation(...))`，但**没有动画上下文就不会播**，
    //   实测只有系统栏收起那段（11 帧 / 159ms），放大本身是瞬显的。
    //   状态翻转必须包在 animateTo 里，转场才会按 FS_FADE_MS 走。
    console.info(`[MOTION] fullscreen enter start t=${Date.now()}`);
    animateTo({ duration: FS_FADE_MS, curve: pageCurve() }, () => {
      this.fullscreen = true;
    });
    // 真隐藏两条系统栏：这是全工程唯一「内容就是照片」的界面（同 GlintPlayer 只在自绘播放页藏栏）。
    logBars('enter → hide bars');
    applySystemBarsOf(getContext(this) as common.UIAbilityContext, true);
    this.hintVisible = true;
    if (this.hintTimer >= 0) clearTimeout(this.hintTimer);
    this.hintTimer = setTimeout(() => {
      this.hintTimer = -1;
      animateTo({ duration: MOTION.settle, curve: Curve.EaseOut }, () => {
        this.hintVisible = false;
      });
    }, 3000);
  }

  private exitFullscreen(): void {
    if (this.hintTimer >= 0) {
      clearTimeout(this.hintTimer);
      this.hintTimer = -1;
    }
    if (this.gestureTimer >= 0) {
      clearTimeout(this.gestureTimer);
      this.gestureTimer = -1;
    }
    this.gestureActive = false;
    this.panActive = false;
    // 退出时复位：下次进来（或换图）不会带着上一次的缩放和偏移。
    this.resetZoom(false);
    // 与进场同一个时长：删除节点同样要有动画上下文（见 enterFullscreen 注释）。
    console.info(`[MOTION] fullscreen exit start t=${Date.now()}`);
    animateTo({ duration: FS_FADE_MS, curve: pageCurve() }, () => {
      this.fullscreen = false;
    });
    // 退出恢复成**用户设置的那一态**：设置里开着「沉浸全屏」就继续藏，不能无条件把栏显出来。
    logBars('exit → restore bars');
    restoreSystemBarsOf(getContext(this) as common.UIAbilityContext);
    this.hintVisible = true;
  }

  // ── 全屏手势（缩放 / 双击 / 拖动 / 回弹）───────────────────────────────

  private isZoomed(): boolean {
    return this.zoom > FS_ZOOMED || Math.abs(this.offsetX) > 0.5 || Math.abs(this.offsetY) > 0.5;
  }

  /** 复位到 1× 居中；animated 时用 180ms EaseOut 过渡（不用 spring）。 */
  private resetZoom(animated: boolean): void {
    if (!animated) {
      this.zoom = FS_MIN_SCALE;
      this.offsetX = 0;
      this.offsetY = 0;
      return;
    }
    animateTo({ duration: FS_DOUBLE_MS, curve: Curve.EaseOut }, () => {
      this.zoom = FS_MIN_SCALE;
      this.offsetX = 0;
      this.offsetY = 0;
    });
  }

  /** 右下角倍率钮：1× ↔ 2.5×（拖不动屏幕的用户也能放大）。 */
  private toggleZoom(): void {
    if (this.isZoomed()) {
      this.resetZoom(true);
      return;
    }
    animateTo({ duration: FS_DOUBLE_MS, curve: Curve.EaseOut }, () => {
      this.zoom = FS_DOUBLE_SCALE;
      this.offsetX = 0;
      this.offsetY = 0;
    });
  }

  /** 标记「刚有手势结束」：这段时间内的 click 不当成单击退出。 */
  private suppressTap(): void {
    this.gestureActive = true;
    if (this.gestureTimer >= 0) clearTimeout(this.gestureTimer);
    this.gestureTimer = setTimeout(() => {
      this.gestureTimer = -1;
      this.gestureActive = false;
    }, FS_GESTURE_QUIET_MS);
  }

  /** 全屏单击：只在 1× 且没有手势刚结束时退出（放大后单击是误触）。 */
  private onFullscreenTap(): void {
    if (this.gestureActive || this.panActive) return;
    if (this.isZoomed()) return;
    this.exitFullscreen();
  }

  private onDoubleTap(event: GestureEvent): void {
    if (event.fingerList.length === 0) return;
    const localX = event.fingerList[0].localX;
    const localY = event.fingerList[0].localY;
    if (this.isZoomed()) {
      this.resetZoom(true);
      return;
    }
    // 以点击位置为锚点：锚点相对画面中心的位移，按倍率反向补偿。
    this.ensureStageSize();
    const anchorX = localX - this.stageW / 2;
    const anchorY = localY - this.stageH / 2;
    const k = FS_DOUBLE_SCALE / this.zoom;
    const nextX = this.offsetX + (anchorX - this.offsetX) * (1 - k);
    const nextY = this.offsetY + (anchorY - this.offsetY) * (1 - k);
    // 边界按目标倍率算，不能按当前倍率算。
    const maxX = this.maxOffsetX(FS_DOUBLE_SCALE);
    const maxY = this.maxOffsetY(FS_DOUBLE_SCALE);
    animateTo({ duration: FS_DOUBLE_MS, curve: Curve.EaseOut }, () => {
      this.zoom = FS_DOUBLE_SCALE;
      this.offsetX = Math.min(maxX, Math.max(-maxX, nextX));
      this.offsetY = Math.min(maxY, Math.max(-maxY, nextY));
    });
  }

  private onPinchStart(): void {
    this.suppressTap();
    this.baseScale = this.zoom;
    this.baseOffsetX = this.offsetX;
    this.baseOffsetY = this.offsetY;
  }

  /**
   * 捏合更新：以两指中心为锚点。
   * 画面上某点相对中心的位移 d，屏幕位置 = d * scale + offset；
   * 要让锚点不动，k = 新/旧倍率时 offset' = offset + (anchor - offset) * (1 - k)。
   */
  private onPinchUpdate(event: GestureEvent): void {
    const next = Math.min(FS_MAX_SCALE, Math.max(FS_MIN_SCALE, this.baseScale * event.scale));
    const k = next / this.baseScale;
    this.ensureStageSize();
    const anchorX = event.pinchCenterX - this.stageW / 2;
    const anchorY = event.pinchCenterY - this.stageH / 2;
    this.zoom = next;
    this.offsetX = this.clampOffsetX(this.baseOffsetX + (anchorX - this.baseOffsetX) * (1 - k), FS_OVERSHOOT);
    this.offsetY = this.clampOffsetY(this.baseOffsetY + (anchorY - this.baseOffsetY) * (1 - k), FS_OVERSHOOT);
  }

  private onPinchEnd(): void {
    // 松手把越界部分弹回边界内；quiet 窗口让补发的 click 失效。
    this.settleOffsets();
    this.suppressTap();
  }

  private onPanStart(): void {
    // 1× 时不接管拖动：否则会和单击退出抢手势。
    this.panActive = this.isZoomed();
    this.baseOffsetX = this.offsetX;
    this.baseOffsetY = this.offsetY;
  }

  private onPanUpdate(event: GestureEvent): void {
    if (!this.panActive) return;
    this.offsetX = this.clampOffsetX(this.baseOffsetX + event.offsetX, FS_OVERSHOOT);
    this.offsetY = this.clampOffsetY(this.baseOffsetY + event.offsetY, FS_OVERSHOOT);
  }

  private onPanEnd(): void {
    if (!this.panActive) return;
    this.panActive = false;
    this.settleOffsets();
  }

  /** 回弹到合法边界内（200ms EaseOut；已经在内就不动，避免无意义动画）。 */
  private settleOffsets(): void {
    const targetX = this.clampOffsetX(this.offsetX, 0);
    const targetY = this.clampOffsetY(this.offsetY, 0);
    if (targetX === this.offsetX && targetY === this.offsetY) return;
    animateTo({ duration: FS_SETTLE_MS, curve: Curve.EaseOut }, () => {
      this.offsetX = targetX;
      this.offsetY = targetY;
    });
  }

  /** 图片在 Contain 下的实际显示尺寸（未缩放）；取不到像素尺寸时退回整屏。 */
  private containScale(): number {
    if (this.imgW <= 0 || this.imgH <= 0 || this.stageW <= 0 || this.stageH <= 0) return 0;
    return Math.min(this.stageW / this.imgW, this.stageH / this.imgH);
  }

  private fitWidth(): number {
    const k = this.containScale();
    return k > 0 ? this.imgW * k : this.stageW;
  }

  private fitHeight(): number {
    const k = this.containScale();
    return k > 0 ? this.imgH * k : this.stageH;
  }

  /** 某倍率下允许的最大平移量：放大后的显示尺寸超出画面的那一半。 */
  private maxOffsetX(scale: number): number {
    if (this.stageW <= 0) return 0;
    return Math.max(0, (this.fitWidth() * scale - this.stageW) / 2);
  }

  private maxOffsetY(scale: number): number {
    if (this.stageH <= 0) return 0;
    return Math.max(0, (this.fitHeight() * scale - this.stageH) / 2);
  }

  private clampOffsetX(value: number, slack: number): number {
    const max = this.maxOffsetX(this.zoom) + slack;
    return Math.min(max, Math.max(-max, value));
  }

  private clampOffsetY(value: number, slack: number): number {
    const max = this.maxOffsetY(this.zoom) + slack;
    return Math.min(max, Math.max(-max, value));
  }

  /** onAreaChange 还没跑过时按屏幕尺寸估一个（vp），保证第一次手势的边界不是 0。 */
  private ensureStageSize(): void {
    if (this.stageW > 0 && this.stageH > 0) return;
    try {
      const screen = display.getDefaultDisplaySync();
      this.stageW = px2vp(screen.width);
      this.stageH = px2vp(screen.height);
    } catch (error) {
      this.stageW = 360;
      this.stageH = 780;
    }
  }

  private readImageSize(): void {
    this.imgW = 0;
    this.imgH = 0;
    if (this.fullPixmap === null) return;
    try {
      const info = this.fullPixmap.getImageInfoSync();
      this.imgW = info.size.width;
      this.imgH = info.size.height;
    } catch (error) {
      // 拿不到像素尺寸：边界按整屏算（fitWidth 会退回 stageW）。
    }
  }

  /** 顶栏尺寸行：首帧未到时显示 `—`，不要写 `0×0`。 */
  private dimensionLabel(): string {
    if (this.vm.width <= 0 || this.vm.height <= 0) return '—';
    return formatDimension(this.vm.width, this.vm.height);
  }

  /** 图库 URI / 项目内文件路径 → ArrayBuffer。 */
  private readPhoto(uri: string): ArrayBuffer {
    const file = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    try {
      const size = fs.statSync(file.fd).size;
      if (size <= 0) throw new Error('图片为空');
      const buffer = new ArrayBuffer(size);
      fs.readSync(file.fd, buffer);
      return buffer;
    } finally {
      fs.closeSync(file);
    }
  }

  /** 被像素预算缩过的提示：开关关时源图 > 12 MP 就是「已按 12 MP 处理」。 */
  private downscaleNote(): string {
    const mp = Math.round(this.vm.imageBudgetPixels / 1_000_000);
    return `已按 ${mp} MP 处理`;
  }

  /** 设计文档 ST6：超过 1.5 GB 只把 pool 读数染色 + 加一行字，不弹 toast。 */
  private memoryHigh(): boolean {
    return this.vm.totalBytes > 1.5 * 1024 * 1024 * 1024;
  }

  private signed(value: number): string {
    const rounded = Math.round(value);
    return rounded > 0 ? `+${rounded}` : `${rounded}`;
  }

  // -------------------------------------------------------------------------
  // 悬浮胶囊（自绘启动器）：几何 + 材质 + 兜底
  // -------------------------------------------------------------------------

  /**
   * 从 `HdsTabs` 改成自绘胶囊的理由：胶囊现在是「启动器」（四个按钮各自开抽屉/切页），
   * 没有「当前 Tab」这回事，而 `HdsTabs` 的 index 必须有且只有一个选中项。
   * 设计文档 的七条逐条守住：
   * ★ 下沿 = `Math.round(BAR_BOTTOM_MARGIN + safeBottom)`：底层要 int32，safeBottom 常带小数（37.9）。
   * ★ hasImmersive 时挂系统材质（COMPONENT_THICK）；无材质时垫真模糊，不允许「什么都没」。
   * ★ 图标与文字分别给色（SymbolGlyph 与 Text 各写一次），不靠继承。
   * ★ barOverlap：页面底部留 `SCROLL_BOTTOM_PAD`，胶囊盖不到 chip 行最后一行。
   */
  private capsuleBottom(): number {
    // 用户 2026-11-04 22:39：「这个 tab 和底部的间距还要缩短一半」——
    // 原来 = 安全区(≈38) + 16 设计边距 ≈ 54vp，现在取一半 ≈ 27vp。
    // ★ v0.30.1：改读 safeBottomInset()（= max(避让区, 28)）。隐藏系统栏后避让区会归零，
    //   直接吃 raw 会让胶囊落到 4vp（手势热区里），上滑误触回桌面。
    // ★ v0.30.1 实测回填：布局全屏后 `TYPE_SYSTEM.bottomRect` 在**两种世界下都是 0**
    //   （栏可见/隐藏都一样，日志 `avoid area top=38.9 bottom=0.0`），所以折半值 22vp 会
    //   落进 28vp 的手势条区域（dump：胶囊下沿 2779px，手势条 2758..2856）。
    //   用户要「贴合」，手势条高度是硬下限：两者取大。
    // v0.54.0 / 设计文档 §1.1：折半公式作废，改读与主页同一个量 `CAPSULE.lift + safeBottomInset()`。
    // 于是编辑器胶囊与主页 HdsTabs 在同一条基线上（下沿同为 8 + safe），切页不再跳。
    return CAPSULE.lift + Math.round(safeBottomInset());
  }

  /**
   * 胶囊的玻璃：唯一出口 `theme/glass.ets`（设计文档 §2.1 规则 2）。
   * 编辑器胶囊不是页签，HdsTabs 的官方材质挂不上，所以固定 `COMPONENT_THICK` + `GLASS_FILL`；
   * 原来那套 0.92 不透明底 + 36/1.45/1.05 自绘模糊已作废（它让胶囊看起来是黑条而不是玻璃）。
   */
  private capsuleBlur(): BlurStyle {
    return glassBlur('capsule');
  }

  /** 高亮项：跟随当前 tab。 */
  private launcherIndex(): number {
    return this.activeTab;
  }

  /** 胶囊 = tab：v0.42.0 四项 0 材料 / 1 印相 / 2 前期 / 3 调色。 */
  /**
   * v0.54.0 / #51：草稿判定 + 恢复提示。返回本次 boot 要用的配方。
   * - 没有草稿 / 草稿无效：用盘上配方，无效草稿顺手删掉；
   * - 草稿有效：弹「继续上次编辑」。继续 → 用草稿配方（立即写回 recipe.json，草稿随之删除）；
   *   放弃 → 删草稿，用盘上配方。对话框失败按「放弃」处理，绝不阻塞打开。
   */
  private async resolveDraft(store: ProjectStore, id: string, disk: Recipe, logPath: string): Promise<Recipe> {
    const draft: DraftFile | null = store.loadDraft(id);
    const verdict = draftVerdict(draft !== null ? draft.meta : null, id, disk.updatedAt, Date.now());
    if (verdict === 'none' || draft === null) return disk;
    if (verdict === 'discard') {
      store.clearDraft(id);
      LogService.append(logPath, 'draft', `discard stale id=${id}`);
      return disk;
    }
    let restore = false;
    try {
      const choice = await this.getUIContext().getPromptAction().showDialog({
        title: '继续上次编辑？',
        message: '上次编辑这张照片时没有正常退出，还有未保存的调整。',
        buttons: [
          { text: '继续编辑', color: DARK.accentInk },
          { text: '放弃', color: DARK.textSecondary }
        ]
      });
      restore = choice.index === 0;
    } catch (error) {
      restore = false;
    }
    LogService.append(logPath, 'draft', `${restore ? 'restore' : 'drop'} id=${id} saved_at=${draft.meta.savedAt}`);
    if (!restore) {
      store.clearDraft(id);
      return disk;
    }
    const merged: Recipe = draft.recipe;
    // 源图信息以盘上为准：草稿只管编辑参数。
    merged.sourceWidth = disk.sourceWidth;
    merged.sourceHeight = disk.sourceHeight;
    merged.sourceBits = disk.sourceBits;
    merged.sourceExif = disk.sourceExif;
    merged.sourceUri = disk.sourceUri;
    merged.createdAt = disk.createdAt;
    // 落成正式配方（saveRecipe 成功后会删 draft.json），再进 boot。
    await store.saveRecipe(id, merged);
    return merged;
  }

  /**
   * v0.54.0 / #67：教程讲到材料 / 参数时先切到对应页签，高亮的才是气泡说的那块。
   * 材料步 → 材料页「胶片」子页；参数步 → 印相页（有滑杆、二级药丸）。其余步骤不动页签。
   * 已经在目标页签就不再 launch，免得重置用户刚选的类别/chip。
   */
  private syncTourTab(index: number): void {
    const target = index >= 0 && index < TOUR_STEPS.length ? TOUR_STEPS[index].target : '';
    if (target === 'editor_material') {
      if (this.activeTab !== 0) this.launch(0);
      if (this.materialSub !== 0) this.pickMaterialSub(0);
    } else if (target === 'editor_params') {
      if (this.activeTab === 0) this.launch(1);
    }
  }

  private launch(index: number): void {
    // v0.56.6 / FR-196：品牌筛选是临时视图，换页签即复位「全部」（不持久化）。
    this.filmBrandFilter = FILM_BRAND_ALL;
    // 胶片行预览只在材料页的「胶片」子页里跑：切走就取消，别和主图重印抢引擎。
    if (this.activeTab === 0 && index !== 0) {
      this.disarmFilmPreview();
    }
    this.syncPreviewGroup();
    this.activeTab = index;
    this.exportMenu = false;
    if (index === 0) {
      this.deckChip = '';
      this.syncMaterialPreview();
    } else if (index === 1) {
      // v0.45.0 / FR-130：切回印相时类别与下排 chip 一起复位到「曝光」，
      // 否则从「扫描」切走再回来会出现标题=曝光、下排=扫描的错位。
      this.printCat = 0;
      this.deckChip = CHIP_EXPOSURE;
    } else if (index === 2) {
      // v0.44.5：前期默认停在第一类「曝光 · 曝光补偿」；类别与下排 chip 一起复位。
      // v0.59.35：默认落点跳过无胶片下被锁的 chip（光学组的耦合 / 耦合量 / 画幅）。
      this.shootCat = 0;
      this.deckChip = chipKeyOf(this.shootFirstUsableChipOf(this.shootCat));
      this.resetPendingCrop();
      this.resetPendingKeystone();
    } else {
      // 调色：两级 chip（分组 + 参数），默认停在「基础 · 温度」。
      this.deckChip = '';
      this.gradeGroup = 0;
      this.gradeKnob = 0;
    }
  }

  /**
   * v0.42.0 / A：材料页三个子页各自的数据源。
   * 胶片 = 渲染缩略图（filmPreviewService 'film'），边框 = 片门素材（'frame'），相纸 = 纸样（'paper'）。
   * 三个预览表都保留、都接到这里 —— 换子页只换「谁在跑」，不会把别的表清掉。
   */
  private syncMaterialPreview(): void {
    if (this.activeTab !== 0) return;
    if (this.materialSub === 0) {
      this.attachFilmPreview();
      this.armFilmPreview();
      return;
    }
    this.disarmFilmPreview();
    if (this.materialSub === 1) {
      this.ensureFramePreviews();
    } else {
      this.ensurePaperPreviews();
    }
  }

  /** 材料页子切换：只换卡片行的数据源与卡片样式。 */
  private pickMaterialSub(index: number): void {
    if (this.materialSub === index) return;
    this.materialSub = index;
    this.syncMaterialPreview();
  }

  // -------------------------------------------------------------------------
  // M4-1：对比（长按画布 / 按住按钮看原图）与直方图
  // -------------------------------------------------------------------------

  /** 按住期间不设超时；只取消上一次的淡出计时。 */
  private startCompare(): void {
    if (this.compareTimer >= 0) {
      clearTimeout(this.compareTimer);
      this.compareTimer = -1;
    }
    if (this.vm.getGeoSourcePixelMap() === null) return;
    this.comparing = true;
  }

  /** 松手后再留 1.2 s 才淡出，扫视对比不会一闪而过。 */
  private endCompare(): void {
    // 松手立刻恢复：原来有 1.2 s 停留，真机上被读成"点一下也能看原图、过一会自动恢复"，
    // 与「按住才展示原图」的语义冲突（用户 2026-11-03 20:08）。
    if (this.compareTimer >= 0) {
      clearTimeout(this.compareTimer);
      this.compareTimer = -1;
    }
    this.comparing = false;
  }

  /** 三通道叠加画法：lighter 混合让重叠区发白，边缘留色，像密度计的三色曲线。 */
  private drawHistogram(ctx: CanvasRenderingContext2D, w: number, h: number): void {
    ctx.clearRect(0, 0, w, h);
    const bins = this.vm.histoBins;
    const max = Math.max(1, this.vm.histoMax);
    const chans: Uint16Array[] = [this.vm.getHistoR(), this.vm.getHistoG(), this.vm.getHistoB()];
    // token-exempt: 直方图 RGB 三色是数据可视化色，不随皮肤
    const colors: string[] = ['rgba(210,99,84,0.62)', 'rgba(140,186,138,0.62)', 'rgba(122,150,196,0.62)'];
    ctx.globalCompositeOperation = 'lighter';
    for (let c = 0; c < chans.length; c++) {
      const data = chans[c];
      ctx.beginPath();
      ctx.moveTo(0, h);
      for (let i = 0; i < bins; i++) {
        // 极值裁到 0.98：单个尖峰不把整条曲线压扁。
        const y = h - Math.min(1, data[i] / max) * (h - 1) * 0.98;
        ctx.lineTo((i / (bins - 1)) * w, y);
      }
      ctx.lineTo(w, h);
      ctx.closePath();
      ctx.fillStyle = colors[c];
      ctx.fill();
    }
    ctx.globalCompositeOperation = 'source-over';
  }

  @Builder
  histoSheet() {
    Scroll() {
      Column({ space: SPACE.s }) {
      Text('直方图')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.captionSize)
        .fontColor(DARK.textSecondary)
        .width('100%')
      Canvas(this.bigHistoCtx)
        .width('100%')
        .height(HISTO_SHEET_H)
        .backgroundColor(DARK.bgBase)
        .borderRadius(6)
        .onReady(() => {
          this.drawHistogram(this.bigHistoCtx, this.bigHistoCtx.width, this.bigHistoCtx.height);
        })
      Text('红 / 绿 / 蓝三通道 · 64 档 · 每 4 像素采样')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textTertiary)
        .width('100%')

      Divider()
        .color(DARK.lineSubtle)
        .margin({ top: SPACE.s, bottom: SPACE.xs })

      Text('图片信息')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.captionSize)
        .fontColor(DARK.textSecondary)
        .width('100%')
      this.infoLine('成片', this.vm.width > 0 ? `${this.vm.width} × ${this.vm.height}` : '未出图')
      this.infoLine('源图', this.vm.sourceWidth > 0 ? `${this.vm.sourceWidth} × ${this.vm.sourceHeight}` : '未知')
      this.infoLine('预览档位', this.liveBadgeText())
      this.infoLine('耗时', this.vm.lastRenderMs > 0 ? `${this.vm.lastRenderMs} ms` : '—')
      this.infoLine('胶片', this.vm.filmTitle)
      this.infoLine('相纸', this.vm.paper.name)
      this.infoLine('画幅', frameLabelFor(this.vm.frame.overscan_format))
      // 输入色域：重建后 VM 这里的值就是新会话真正用的档（`openNegative` 把它改成 `sessionSpace`）。
      this.infoLine('输入色域', spaceLabel(this.vm.inputSpace))
      this.infoLine('内存', `${Math.round(this.vm.totalBytes / 1048576)} MB`)
      if (this.vm.renderState === 'failed') {
        this.infoLine('错误建议', explainError(this.vm.renderError).action)
        this.infoLine('错误原文', this.vm.renderError.length > 0 ? this.vm.renderError : '（空）')
      }
    }
      .width('100%')
      .padding({ left: SPACE.l, right: SPACE.l, top: SPACE.s, bottom: SPACE.xl })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .scrollBar(BarState.Off)
    // 审核第 2 条：直方图抽屉滚到顶/底要有回弹。
    .edgeEffect(EdgeEffect.Spring)
    .align(Alignment.Top)
  }

  /**
   * v0.54.0 审计 B2：全屏层握着进入时那一份 PixelMap。全屏期间出了新帧（防抖提交、回前台补渲），
   * publishFrame 会在下一 tick release() 旧帧——全屏图变黑 / 花屏，getImageInfoSync 也可能抛。
   * 新帧一到就换成新的那份（同一帧尺寸不变时缩放状态保留）。
   */
  @Monitor('vm.frameVersion')
  onFrameForFullscreen(): void {
    if (!this.fullscreen) return;
    const next = this.vm.getPixelMap();
    if (next === null || next === this.fullPixmap) return;
    const oldW = this.imgW;
    const oldH = this.imgH;
    this.fullPixmap = next;
    this.readImageSize();
    if (this.imgW !== oldW || this.imgH !== oldH) this.resetZoom(false);
  }

  /**
   * G9：RAW 状态变化（打开项目 / 换图）时，光学组的 chip 集合会多/少两项。
   * 当前 chip 若已不存在（例如从 RAW 项目回到普通图），交给 normalizeDeckChip 回退。
   */
  @Monitor('vm.rawSource')
  onRawSourceChanged(): void {
    if (this.activeTab === 2) this.normalizeDeckChip();
  }

  /** v0.47：切到「无」时，若正停在颗粒/光晕类别，退回曝光，避免锁定参数仍留在屏上。 */
  @Monitor('vm.selectedFilmId')
  onFilmChanged(): void {
    if (this.vm.noFilm && this.shootCatLocked(this.shootCat)) {
      this.shootCat = 0;
      this.resetChipScroll();
      this.pickChip('曝光补偿');
    }
    // v0.59.35：切到「无」时若停在光学组的耦合 / 耦合量 / 画幅上，挪到第一颗可用 chip。
    if (this.activeTab === 2) this.normalizeDeckChip();
  }

  /** 帧或直方图变了就重画两条（小结/大图各自独立）。 */
  @Monitor('vm.histoVersion', 'vm.frameVersion')
  onHistoChanged(): void {
    // 只重画真正挂着的那条（sheet 里的大图）。删掉 histoStrip 之后没有第二个 Canvas 了，
    // 原来这里还往一个看不见的 `histoCtx` 上每帧画一遍 —— 纯浪费 CPU。
    if (this.histoOpen) {
      this.drawHistogram(this.bigHistoCtx, this.bigHistoCtx.width, this.bigHistoCtx.height);
    }
    // 首帧一到就放行胶片卡预览（通常比 1.5 s 兜底早得多）。
    this.kickFilmPreview();
  }

  /**
   * 顶栏（设计文档 F1）：左 1 个、右 3 个 44vp 圆钮，高 60、左右 16。没有文字按钮。
   * 左 = 返回首页（配方落盘走 leaveEditor）；右 = 撤销 / 重做 / 导出页。
   *
   * ★ R10（玻璃一致性）：本页顶栏**继续自绘**（方案 A，最小风险）。为什么没换 `HdsNavigation`：
   *   这条行下面紧跟着照片区的参数区/卡片行/胶囊分屏逻辑，换成 HDS 会重新分配整页高度，
   *   而 R10 期间同类正在改本页的中断处理，不允许动这块布局。
   *   视觉对齐只做了一件事：底色改成 `DARK.glassFallback`（玻璃条色板，当前 #0B0B0C，与 bgBase 同值），
   *   圆钮 = bgRaised 面 + 1vp lineSubtle（design/18 §1.3 的圆钮描边）。
   *   与真玻璃仍然存在的差异（如实记录）：没有 IMMERSIVE_GRADIENT_BLUR 磨砂、没有滚动穿透、
   *   高 60（玻璃条 56 + 8 呼吸）、没有副标题。本页内容不滚到顶栏下面，所以硬边软边也不适用。
   */
  @Builder
  topBar() {
    Row() {
      Stack() {
        SymbolGlyph($r('sys.symbol.chevron_left'))
          .fontSize(TYPE.sectionSize + 2)
          .fontColor([DARK.textPrimary])
      }
      .width(TOP_BTN)
      .height(TOP_BTN)
      .borderRadius(TOP_BTN / 2)
      .backgroundColor(DARK.bgRaised)
      .border({ width: 1, color: DARK.lineSubtle })
      .accessibilityText('返回首页')
      .responseRegion({ x: -3, y: -3, width: 44, height: 44 })
      .onClick(() => {
        if (!this.tapAllowed('back')) return;
        this.leaveEditor();
      })

      Blank()

      Row({ space: SPACE.m }) {
        this.presetButton()
        this.roundButton('reset')
        this.roundButton('undo')
        this.roundButton('redo')
        this.roundButton('export')
      }
    }
    .width('100%')
    // 布局全屏后顶栏从屏幕 0 起：不加状态栏高度就会被状态栏图标压住（这是本页没有 HDS 标题栏的代价）。
    .height(60 + this.statusBar)
    .padding({ left: SPACE.pageH, right: SPACE.pageH, top: this.statusBar })
    .alignItems(VerticalAlign.Center)
    // ★ v0.54.0（用户 2026-11-10 20:00）：顶栏**不要**液态玻璃，恢复不透明色带。
    //   v0.54.0 试过把它做成玻璃浮层，但横构图照片在照片区里居中、上下留黑，
    //   条子底下采到的永远是黑底 —— 玻璃既看不出来又多了一层浮层的复杂度，故撤回。
    .backgroundColor(DARK.glassFallback)
  }

  /**
   * 「对比」：与顶栏圆钮同尺寸/同描边，按住显示原图、松手回成片。
   * 用文字而不是图标：屏幕上没有公认的"显示原图"符号，`eye` 更像"隐藏"。
   */
  @Builder
  infoLine(label: string, value: string) {
    Row() {
      Text(label)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textTertiary)
      Blank()
      Text(value)
        .fontFamily(FONT_FAMILY)
        .fontFeature(FONT_TABULAR)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textSecondary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .height(22)
  }

  /**
   * 直方图 + 图片信息合一入口：三根小柱子的图标，点开是一张 sheet。
   *
   * 照片上的浮钮 = **固定深色磨砂板**（design/18 §1.3 / §1.4，v0.59.8）：
   * 单层 `backgroundEffect(glassEffect('acrylic'))` —— 模糊 20 / 饱和 1.4 / 亮度 1.04 +
   * `DARK.stage` @ alpha 0.70（**四皮肤同一块板**，不再按皮肤染色）。
   * **不许再叠 `backgroundColor`**（双层染色 = 0.58.1 的灰泥圆）。
   * 外轮廓 1vp `acrylicBorderColor()`（= `overlayText@0.30`）只收边。
   * 图标 `acrylicGlyph()`（= `DARK.overlayText`）：四皮肤压板最差 5.68:1。
   */
  @Builder
  statsButton() {
    // ★ 内层 30 圆保持视觉尺寸，外层 44×44 透明命中区——手指点得准，看不出变大。
    Column() {
      Row({ space: 1.5 }) {
        Column().width(2.5).height(7).borderRadius(1).backgroundColor(acrylicGlyph())
        Column().width(2.5).height(12).borderRadius(1).backgroundColor(acrylicGlyph())
        Column().width(2.5).height(9).borderRadius(1).backgroundColor(acrylicGlyph())
      }
      .width(BTN_ROUND)
      .height(BTN_ROUND)
      .justifyContent(FlexAlign.Center)
      .borderRadius(BTN_ROUND / 2)
      // 单层亚克力：backgroundEffect 自带染色，不再写 backgroundColor。
      .backgroundEffect(glassEffect('acrylic'))
      .border({ width: 1, color: acrylicBorderColor(), radius: BTN_ROUND / 2 })
    }
    .width(BTN_HIT)
    .height(BTN_HIT)
    .justifyContent(FlexAlign.Center)
    .responseRegion({ x: 0, y: 0, width: 44, height: 44 })
    .accessibilityText('直方图与图片信息')
    .onClick(() => {
      if (!this.tapAllowed('histo')) return;
      this.histoOpen = true;
    })
    .bindSheet(this.histoOpen, this.histoSheet(), {
      height: HISTO_SHEET_H + 320,
      dragBar: true,
      backgroundColor: DARK.bgSurface,
      onDisappear: () => {
        this.histoOpen = false;
      }
    })
  }

  /**
   * 分屏滑块总开关：关掉后只显示成片，缩略图带仍保留（可点它单独看原图）。
   *
   * 照片上的浮钮 = **固定深色磨砂板**（同上）。
   * ★ **选中态由盘面承担，不只染字形**（v0.59.8，design/18 §1.4 第 4 条）：
   *   未选中 = 深板 `glassEffect('acrylic')` + 次字形 `acrylicGlyphDim()`（vs 板最差 3.48）
   *   选中   = **实心琥珀盘** `acrylicSelectedEffect()` + `acrylicSelectedGlyph()`
   *            （字形 vs 盘 **9.12:1**，与底下照片完全无关）
   * 为什么不只是把字形染成琥珀：琥珀 vs 深板最差只有 3.35，**低于**未选中次字形的 3.48
   * —— 选中反而更弱，正是用户反复驳回的「选中不明显」（见 design/18 选中态反转律）。
   * 选中环用实色 `DARK.accent`（不是 `acrylicBorderColor()`），与盘面同色收成一体。
   */
  @Builder
  splitToggle() {
    Column() {
      Row({ space: 0 }) {
        Column().width(7).height(12).borderRadius({ topLeft: 2, bottomLeft: 2 })
          .backgroundColor(this.splitMode ? acrylicSelectedGlyph() : acrylicGlyphDim())
        Column().width(1.2).height(14)
          .backgroundColor(this.splitMode ? acrylicSelectedGlyph() : acrylicGlyphDim())
        Column().width(7).height(12).borderRadius({ topRight: 2, bottomRight: 2 })
          .border({ width: 1,
            color: this.splitMode ? acrylicSelectedGlyph() : acrylicGlyphDim(),
            radius: { topRight: 2, bottomRight: 2 } })
      }
      .width(BTN_ROUND).height(BTN_ROUND).justifyContent(FlexAlign.Center)
      .borderRadius(BTN_ROUND / 2)
      // 单层亚克力：backgroundEffect 自带染色，不再写 backgroundColor。
      // 选中时换成不透明的实心琥珀盘（仍走 backgroundEffect，避免双层染色）。
      .backgroundEffect(this.splitMode ? acrylicSelectedEffect() : glassEffect('acrylic'))
      // 选中环用 `acrylicSelectedGlyph()`（= `DARK.onAccent`，深色）而不是 `DARK.accent`：
      // ① 与盘面同色会画成一条看不见的边；② 深色细线让实心琥珀盘在**亮照片**上也有边
      //    （琥珀盘 vs 亮黄照片只有 1.43:1）。③ rule 16b 禁止 `.border` 用 `DARK.accent`
      //    （浅色皮肤描边对比度不足），这里正好不需要它。
      .border({ width: 1,
        color: this.splitMode ? acrylicSelectedGlyph() : acrylicBorderColor(),
        radius: BTN_ROUND / 2 })
    }
    .width(BTN_HIT).height(BTN_HIT).justifyContent(FlexAlign.Center)
    .responseRegion({ x: 0, y: 0, width: 44, height: 44 })
    .accessibilityText(this.splitMode ? '关闭分屏对比' : '开启分屏对比')
    .onClick(() => {
      if (!this.tapAllowed('split')) return;
      this.splitMode = !this.splitMode;
    })
  }

  /**
   * v0.48.0 / C1-c：顶栏「配方」圆钮。
   * 40vp 视觉尺寸 + 44×44 热区；`sys.symbol.bookmark` 已在本机系统符号表（system.img）里确认存在。
   */
  @Builder
  presetButton() {
    Stack() {
      SymbolGlyph($r('sys.symbol.bookmark'))
        .fontSize(TYPE.sectionSize + 2)
        .fontColor([DARK.textPrimary])
    }
    .width(40)
    .height(40)
    .borderRadius(20)
    .backgroundColor(DARK.bgRaised)
    .border({ width: 1, color: DARK.lineSubtle })
    .accessibilityText('配方')
    .responseRegion({ x: -2, y: -2, width: 44, height: 44 })
    .onClick(() => {
      if (!this.tapAllowed('preset')) return;
      this.fadeLayer(() => {
        this.presetOpen = true;
      });
    })
  }

  /**
   * 圆形图标钮（F1/F5）：可用 = bgRaised + 1vp lineSubtle + 主字色；
   * 不可用 = 透明底 + lineSubtle 描边 + 三级灰（F5 的撤销/重做就是这一态，位置仍占着）。
   */
  @Builder
  roundButton(kind: string) {
    Stack() {
      SymbolGlyph(kind === 'undo' ? $r('sys.symbol.undo')
        : (kind === 'redo' ? $r('sys.symbol.redo')
          : (kind === 'reset' ? $r('sys.symbol.arrow_counterclockwise')
            : $r('sys.symbol.arrowshape_up_to_line'))))
        .fontSize(TYPE.sectionSize + 2)
        .fontColor([this.roundEnabled(kind) ? DARK.textPrimary : DARK.textTertiary])
    }
    .id(kind === 'export' ? 'tour_export' : `tour_btn_${kind}`)
    .width(TOP_BTN)
    .height(TOP_BTN)
    .borderRadius(TOP_BTN / 2)
    .backgroundColor(this.roundEnabled(kind) ? DARK.bgRaised : Color.Transparent)
    .border({ width: 1, color: DARK.lineSubtle })
    .enabled(this.roundEnabled(kind))
    .accessibilityText(kind === 'undo' ? '撤销'
      : (kind === 'redo' ? '重做' : (kind === 'reset' ? '重置全部参数' : '导出')))
    .responseRegion({ x: -3, y: -3, width: 44, height: 44 })
    .onClick(() => {
      if (!this.tapAllowed(`btn:${kind}`)) return;
      if (kind === 'undo') {
        // v0.54.0 审计 B6：与「重置」一致，失败要告诉用户（原来是未处理的 Promise）。
        // A2：撤销/重做可能把 quad 一起改掉（快照里带着 keystone），提案必须跟着回读。
        this.vm.undo().then(() => {
          this.resetPendingKeystone();
        }).catch(() => { promptAction.showToast({ message: '撤销失败，请重试' }); });
      } else if (kind === 'redo') {
        this.vm.redo().then(() => {
          this.resetPendingKeystone();
        }).catch(() => { promptAction.showToast({ message: '重做失败，请重试' }); });
      } else if (kind === 'reset') {
        this.onResetToDefault();
      } else {
        this.openExport();
      }
    })
  }

  /**
   * 导出页没有「参数状态」可回退（F5 的撤销/重做是置灰态）：
   * 在导出页按撤销会退到编辑页的状态，语义是错的。
   */
  private roundEnabled(kind: string): boolean {
    // FR-102（v0.34.7）：显影期顶栏右上三钮（撤销/重做/导出）也冻结。
    // 这是锁的**唯一**第二处消费点（第一处是内容区那层 Block），两边同一个 `interactive()`。
    // 返回钮不经过这里，所以永远可点（逃生口）。
    if (!this.interactive()) return false;
    if (kind === 'export') return true;
    if (this.exportOpen) return false;
    // 已经是默认状态时置灰：点了也没有东西可重置（不白压一层历史、不白重建）。
    if (kind === 'reset') return this.vm.canReset();
    return kind === 'undo' ? this.vm.canUndo : this.vm.canRedo;
  }

  /**
   * 重置 = 全部参数回默认值（无胶片、无边框、不裁切、调色中性；与新建项目同一份默认）。
   * 可撤销（VM 压一层 'shoot' 历史）。v0.46.3 的旧语义是「回到打开项目那一刻」，已废弃。
   */
  private onResetToDefault(): void {
    if (!this.vm.canReset()) return;
    hapticTick();
    this.vm.resetToDefault().then((done: boolean) => {
      // 画面真的回去了才说「已重置」：重建失败时 VM 已经落了 failed 态，不能再报成功。
      if (!done) return;
      // A2：重置回 NEUTRAL_GEOMETRY（无 quad），透视提案也要回单位方框。
      this.resetPendingKeystone();
      if (this.vm.renderState === 'failed') {
        promptAction.showToast({ message: '重置失败，请重试', duration: 1500 });
        return;
      }
      promptAction.showToast({ message: '已重置为默认', duration: 1500 });
    }).catch(() => {
      promptAction.showToast({ message: '重置失败，请重试', duration: 1500 });
    });
  }

  /**
   * 显影期的**唯一**判据（FR-102）：`open`（0–45%，开负片）与 `render`（45–100%，出片）两段。
   *
   * ★ v0.34.7 实测修正：只判 `'render'` 会漏掉 0–45% 这一段——`runRebuild()`（`EditorVM.ets:2577`）
   *   先 `renderState = 'open'` 再 `beginRender()`，所以卡片行在「正在重建负片 · 2%」时仍然可点
   *   （`qa_tmp` 回归里点到 `materials: film=kodak_portra_400` + `render: coalesce`，见报告 §4-③）。
   *   两段都属于「显影中」，必须同一个判据，否则就退回散点写法。
   *   `reprint`（重印 348 ms，只换 print 参数）不锁：那不是显影，允许边调边看。
   *
   * ★ v0.34.7 P0-B：锁回到「**全内容区**」。v0.34.3 曾把它收进照片区，原因是当时
   *   `renderState === 'render'` 没有任何兜底出口，模拟器上引擎不返回就永久死锁
   *   （用户原话「我怎么点击不了任何了只能点击tab」，见 `测试报告` §1）。
   *   现在死锁已被根治，所以可以恢复全内容锁：
   *   ① `RENDER_WATCHDOG_MS = 8000` 看门狗（`EditorVM#armWatchdog`，8 s 无进展自动落 failed）；
   *   ② `beginRender()/endRender()` 是唯一入口/出口（`grep "renderState = "` 只剩 5 处）；
   *   ③ 任何 catch 都落 `markFailed()`（内部先 `endRender('failed')`）；
   *   ④ 遮罩上那一行「显影中，完成后可继续调整」+ 胶囊始终可点 = 用户逃生口。
   */
  private renderingLocked(): boolean {
    // 排队期也算显影中（v0.34.8 P0-1）：判据唯一在 VM 的 `developingNow`。
    return this.vm.developingNow;
  }

  /**
   * 全部可点入口的**单点**开关（返回与底部胶囊除外，它们在锁的外面）。
   * ★ 不再让每个入口自己判显影态：内容区（照片 / 浮钮 / 参数 chip / 滑杆 / 胶片·边框·相纸卡片行 /
   *   缩略图行）由 `renderingLock()` 那**一层** `HitTestMode.Block` 统一拦住；
   *   顶栏右上三个圆钮（撤销/重做/导出）用 `.enabled(this.interactive())`（见 `roundEnabled`）。
   */
  private interactive(): boolean {
    return !this.renderingLocked();
  }

  /** 300 ms 同键节流；返回 false 表示这次点击直接丢掉（防连击/防暴击）。
   *  显影期能不能点**不在这里判**：锁只有一个点，`interactive()` / `renderingLock()`。 */
  private tapAllowed(key: string): boolean {
    const now = Date.now();
    const last = this.lastTapAt.get(key);
    if (last !== undefined && now - last < TAP_GUARD_MS) return false;
    this.lastTapAt.set(key, now);
    return true;
  }

  private openExport(): void {
    // 导出已改成右上角下拉（用户 2026-11-03 20:29）：这里必须切 exportMenu，
    // 老的整页 exportView 已经不在 build() 里渲染，只是保留代码未删。
    this.exportMenu = !this.exportMenu;
    return;
  }


  /**
   * 分屏缩略图带：照片正下方一条 34vp，左原图右成品，中间可拖的分割线。
   * 拖动即改 splitRatio 并自动回到分屏（点轴切成单张后，这是唯一的"回到分屏"入口）。
   */
  /** 缩略图带左半宽度：用它自己实测的宽度算，保证带上那条琥珀线与照片中线重合。 */
  splitBarLeft(): number {
    return barLeftWidth(this.splitBarW > 0 ? this.splitBarW : this.stageW, this.splitRatio);
  }

  /**
   * v0.55.0 leftover / 项 2：开边框时缩略图带的两层摆放（`splitBarLayout`，与画布 `pic()` 同一套画面区）。
   * 边框关（`pictureRect` 为 null）返回 null ⇒ `splitBar()` 走原来左右两半各自 Cover 的分支。
   */
  private splitBarLay(): SplitBarLayout | null {
    const w = this.splitBarW > 0 ? this.splitBarW : this.stageW;
    return splitBarLayout(w, SPLIT_BAR_H, this.vm.width, this.vm.height, this.vm.pictureRect);
  }

  /** 缩略图带角标（「原图」/「成品」）：两条分支共用一份样式。 */
  @Builder
  splitBarTag(label: string, ml: number, mr: number) {
    Text(label)
      .fontFamily(FONT_FAMILY)
      .fontSize(TYPE.microSize)
      .fontColor(DARK.overlayText)
      .padding({ left: 3, right: 3, top: 1, bottom: 1 })
      // token-exempt: 压在照片上
      .backgroundColor('rgba(11,11,12,0.62)')
      .borderRadius(3)
      .margin({ left: ml, right: mr, bottom: 3 })
  }

  @Builder
  splitBar() {
    if (this.frameReady() && this.vm.getGeoSourcePixelMap() !== null && this.vm.getPixelMap() !== null) {
      Row() {
        if (this.splitBarLay() !== null) {
          // 开边框：成片整条 Cover 一次（含片基），原图只铺在画面区上、裁左半；
          // 分割线两侧的片基都是成片自己的，画面区与主画布对比视图同一套矩形。
          Stack({ alignContent: Alignment.TopStart }) {
            Image(this.vm.getPixelMap() as image.PixelMap)
              .width((this.splitBarLay() as SplitBarLayout).finished.w)
              .height((this.splitBarLay() as SplitBarLayout).finished.h)
              .objectFit(ImageFit.Fill)
              .position({
                x: (this.splitBarLay() as SplitBarLayout).finished.x,
                y: (this.splitBarLay() as SplitBarLayout).finished.y
              })
            Stack({ alignContent: Alignment.TopStart }) {
              Image(this.vm.getGeoSourcePixelMap() as image.PixelMap)
                .width((this.splitBarLay() as SplitBarLayout).original.w)
                .height((this.splitBarLay() as SplitBarLayout).original.h)
                .objectFit(ImageFit.Fill)
                .position({
                  x: (this.splitBarLay() as SplitBarLayout).original.x,
                  y: (this.splitBarLay() as SplitBarLayout).original.y
                })
                .rotate({ angle: (this.splitBarLay() as SplitBarLayout).original.angle })
            }
            .width(this.splitBarLeft())
            .height('100%')
            .position({ x: 0, y: 0 })
            .clip(true)
            Column()
              .width(2)
              .height('100%')
              .backgroundColor(DARK.accent)
              .position({ x: this.splitBarLeft(), y: 0 })
            Stack({ alignContent: Alignment.BottomStart }) {
              this.splitBarTag('原图', 4, 0)
            }
            .width('100%')
            .height('100%')
            .position({ x: 0, y: 0 })
            .hitTestBehavior(HitTestMode.Transparent)
            Stack({ alignContent: Alignment.BottomEnd }) {
              this.splitBarTag('成品', 0, 4)
            }
            .width('100%')
            .height('100%')
            .position({ x: 0, y: 0 })
            .hitTestBehavior(HitTestMode.Transparent)
          }
          .width('100%')
          .height('100%')
          .clip(true)
        } else {
        Stack({ alignContent: Alignment.BottomStart }) {
          Image(this.vm.getGeoSourcePixelMap() as image.PixelMap)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Cover)
          this.splitBarTag('原图', 4, 0)
        }
        // 左半宽度 = 分割线位置 - 1：琥珀线（2vp）正好覆盖 [splitX-1, splitX+1]，
        // 与画布上的竖线（2vp，x = splitX-1）逐像素重合。
        .width(this.splitBarLeft())
        .height('100%')
        .clip(true)

        Column()
          .width(2)
          .height('100%')
          .backgroundColor(DARK.accent)

        Stack({ alignContent: Alignment.BottomEnd }) {
          Image(this.vm.getPixelMap() as image.PixelMap)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Cover)
          this.splitBarTag('成品', 0, 4)
        }
        .layoutWeight(1)
        .height('100%')
        .clip(true)
        }
      }
      .width(this.photoW())
      .height(SPLIT_BAR_H)
      .margin({ top: SPACE.s })
      .borderRadius(4)
      .clip(true)
      .onAreaChange((_o: Area, area: Area) => {
        this.splitBarW = Number(area.width);
      })
      .gesture(
        PanGesture({ direction: PanDirection.Horizontal, distance: 1 })
          .onActionStart((event: GestureEvent) => {
            // 必须先记起点：否则首次 dx = x-0，比例直接甩到 0/1。
            this.splitLastX = this.fingerX(event);
            this.splitDragBase = this.splitRatio;
            this.splitMode = true;
          })
          .onActionUpdate((event: GestureEvent) => {
            if (this.splitBarW <= 0) return;
            const x = this.fingerX(event);
            if (!Number.isFinite(x)) return;
            const dx = x - this.splitLastX;
            this.splitLastX = x;
            this.splitRatio = splitFromDrag(this.splitRatio, dx, this.splitBarW);
            this.splitMode = true;
          })
      )
    }
  }

  /**
   * 照片区（F1）：圆角 12、左右 16、Contain、bgBase。
   * 高度 `layoutWeight(1)` + 120 下限 + 46% 上限：换负片时画布收缩，也不会把 chip 行顶出屏（设计文档 规则）。
   */
  @Builder
  photoStage() {
    // alignContent 必须是 Top：安全模式徽章是这一个 Stack 的第二个子节点，
    // 若设成 Center 它会压在画布中央的失败文案上（2026-11-04 模拟器实测：
    // 「安全模式 / 重试」与「设备 GPU 精度不达标」叠在一起，两段字互相穿插）。
    // 照片自己的垂直居中由内层 Column 的 justifyContent 负责，与这里无关。
    Stack({ alignContent: Alignment.TopStart }) {
      // 照片在这块空间里**垂直居中**（用户 2026-11-03 18:34：图片应该上下居中）。
      Column() {
        // 对比钮压在**照片内部**的右上角（用户 2026-11-03 19:15 的参考图）。
        // 尺寸按"在可用框里做 Contain 适配"算出来，而不是交给 aspectRatio：
        // aspectRatio 只按宽度算高度，遇到竖图会溢出容器、把信息行压在照片上（20:12 真机踩到）。
        Stack({ alignContent: Alignment.Top }) {
          CanvasStage({
            vm: this.vm,
            comparing: this.comparing,
            splitMode: this.splitMode,
            cropActive: this.showCropOverlay(),
            splitRatio: this.splitRatio,
            onSplitRatio: (ratio: number) => {
              this.splitRatio = ratio;
            },
            onSplitToggle: () => {
              // 点中线 = 切到单张成品；要回到分屏，拖一下下面的缩略图带即可。
              this.splitMode = false;
            },
            onFullscreen: () => {
              this.enterFullscreen();
            },
            onCompareStart: () => {
              this.startCompare();
            },
            onCompareEnd: () => {
              this.endCompare();
            },
            onLoadSample: () => {
              this.loadBundledSampleFromEditor();
            }
          })
            .width('100%')
            .height('100%')

          // FR-102 明确态：本机没有可用 Vulkan（模拟器）→ 说明 + 逃生口，
          // **不是**一片死锁遮罩冒充加载（那正是 v0.34.2 的模拟器死锁）。
          // v0.34.8 P0-2：判据换成 `unsupportedNow`（设备能力事实）——改材料引发的失败
          // 不会再把这一块换成「设备 GPU 精度不达标」。
          if (this.vm.unsupportedNow) {
            this.unsupportedNotice()
          }

          // ★ v0.42.0 / B：裁切 = 图片上可拖动的边框手柄（不是滑杆）。
          //   只在「前期 → 构图 → 裁切」子页挂载；拖动只改 pendingCrop（提案），应用后才重建。
          //   ★ 必须是内层 Stack 的**最后一个**子节点（unsupportedNotice 之后）：
          //   挪到它前面时会被「当前设备不支持引擎渲染」那张不透明卡片整块盖住。
          //   ★ zIndex(9)：内层 Stack 有 `.clip(true)` + `borderRadius(12)`，无 zIndex 时
          //   overlay 会被同一 Stack 里前一个非 position 兄弟节点压住（模拟器实测不可见）。
          if (this.showCropOverlay()) {
            CropOverlay({
              rect: this.cropRectValue(),
              crop: this.pendingCrop,
              aspect: this.cropAspect,
              mode: this.deckChip === CHIP_PERSPECTIVE ? CROP_MODE_KEYSTONE : CROP_MODE_CROP,
              quad: this.perspView(),
              onDraft: (next: CropRect) => {
                this.pendingCrop = next;
              },
              onCropEnd: () => {
                this.onCropDragEnd();
              },
              onKeystoneDraft: (slot: number, u: number, v: number) => {
                this.onPerspDraft(slot, u, v);
              },
              onKeystoneEnd: () => {
                this.onPerspDragEnd();
              }
            })
              .zIndex(9)
          }

          // v0.46.2 回归修复：v0.46.0 重构 photoStage 时把这两颗浮钮的调用点漏掉了。
          // 左 = 直方图/图片信息（statsButton），右 = 分屏对比（splitToggle）。
          // zIndex(10) 必须高于 CropOverlay 的 9，裁切态也要能看见/可点。
          // 显影期不显示，避免压在加载遮罩上；Row 用 Transparent 让空白处透传给照片。
          if (this.interactive()) {
            Row() {
              this.statsButton()
              this.splitToggle()
            }
            .width('100%')
            .justifyContent(FlexAlign.SpaceBetween)
            .alignItems(VerticalAlign.Top)
            .padding({ left: 8, right: 8, top: 8 })
            .hitTestBehavior(HitTestMode.Transparent)
            .zIndex(10)
          }
        }
        .width(this.photoW())
        .height(this.photoH())
        // 教程「长按照片看原图」锚点：这是照片本身的矩形（含原图/成品标签）。
        .id('tour_photo')
        .onAreaChange((_old: Area, now: Area) => {
          const gx = Number(now.globalPosition.x);
          const gy = Number(now.globalPosition.y);
          const gw = Number(now.width);
          const gh = Number(now.height);
          if (Number.isFinite(gx) && Number.isFinite(gy) && Number.isFinite(gw) && Number.isFinite(gh) &&
            gw > 0 && gh > 0) {
            const prev = this.tourPhotoRect;
            if (prev === null || Math.abs(prev.x - gx) > 0.5 || Math.abs(prev.y - gy) > 0.5 ||
              Math.abs(prev.width - gw) > 0.5 || Math.abs(prev.height - gh) > 0.5) {
              this.tourPhotoRect = new TourRect(gx, gy, gw, gh);
            }
          }
        })
        .borderRadius(12)
        .clip(true)

        if (this.showStrip) {
          this.splitBar()
        }
      }
      .width('100%')
      // 高度必须是**确定值**：Stack 里写 '100%' 时父高由子内容决定，百分比会被忽略，
      // 结果是内容顶在上方、下方留一大片黑（用户 2026-11-04：「图片怎么靠上了，我要居中」）。
      // 高度只包住照片本身（原来等于整块可用高度，照片在框里居中 → 信息行被推下去一大截）。
      .height(this.boxW > 0 ? Math.floor(Number(this.photoW()) / this.photoRatio()) + 12 : 240)
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)

    }
    .width('100%')
    // 不能再给 layoutWeight(1)：那样这块会吃掉照片区的全部剩余高度，
    // 照片在框里居中、信息行被推到很下面，看起来就是「照片与信息行之间一大片黑」。
    // 留 8% 给信息行 + 状态行：失败态照片区会撑满，挤掉这两行后红字会压在「曝光」上（2026-11-04 模拟器截图）。
    .constraintSize({ minHeight: 120 })
    .onAreaChange((_old: Area, now: Area) => {
      const w = Number(now.width);
      const h = Number(now.height);
      if (Number.isFinite(w) && Number.isFinite(h) && w > 0 && h > 0) {
        this.boxW = w - SPACE.pageH * 2;  // onAreaChange 的宽已含 padding，要扣掉左右留白
        this.boxH = h;
      }
    })
    // 页面 Column 不管横向留白（chip 行要横滑到屏幕边缘），照片自己补 16。
    .padding({ left: SPACE.pageH, right: SPACE.pageH })
  }

  // ===========================================================================
  // v0.42.0 / B + C：构图（裁切框 / 90° 圆钮 / 翻转）
  // 设计依据：测试报告 §4.1 / §4.2
  // ===========================================================================

  /** 共享 imageRect（vp）：照片层的实际矩形就是 CropOverlay 的坐标系，只算这一次。 */
  /** 照片实际矩形（vp）。`photoW()` 在首个 onAreaChange 之前返回 `'100%'`，
   *  直接 `Number()` 会得到 NaN → 覆盖层只剩 1×1vp，所以这里按 `boxW/availPhotoH` 自己算一遍。 */
  private imageRectValue(): ImageRect {
    const ratio = this.photoRatio();
    const availH = this.availPhotoH();
    const box = this.boxW > 0 ? this.boxW : (this.colH > 0 ? this.colH * ratio : 240 * ratio);
    const w = this.boxW > 0 ? Math.max(40, Math.floor(Math.min(box, availH * ratio))) : Math.max(40, Math.floor(240 * ratio));
    const h = Math.max(40, Math.floor(w / ratio));
    return { left: 0, top: 0, right: w, bottom: h };
  }

  /**
   * v0.55.0 borderfix / 项 6：裁切层的矩形 = 被裁的画面。边框关（`pictureRect` 为 null）就是整框，
   * 与原来逐位相同；边框开时只铺在画面区上，框、比例卡、归一化 crop 都以画面为基准。
   */
  private cropRectValue(): ImageRect {
    const full: ImageRect = this.imageRectValue();
    if (this.vm.pictureRect === null) return full;
    const box = cropLayerBox(full.right, full.bottom, this.vm.pictureRect);
    return { left: box.x, top: box.y, right: box.x + box.w, bottom: box.y + box.h };
  }

  /** v0.45.0 / FR-129：构图拆成两个独立类别，「裁切」本身就是类别。 */
  private isComposePage(): boolean {
    return this.activeTab === 2 && (this.deckChip === CHIP_CROP || this.deckChip === CHIP_ROTATE);
  }

  /** v0.46.0 / FR-131：裁切改为内联，选中「裁切」类别即挂载四角手柄。
   *  v0.56.0 / A2：透视类别复用同一覆盖层（`CROP_MODE_KEYSTONE`），只是画四边形。
   *  不把 `frameReady()` 写进判据：模拟器无 Vulkan 时也要能验证手柄几何与拖动契约。 */
  private showCropOverlay(): boolean {
    return this.activeTab === 2 && (this.deckChip === CHIP_CROP || this.deckChip === CHIP_PERSPECTIVE);
  }

  /** v0.49.0 审查 M2：双帧开启时只允许 37:24，裁切手柄与比例卡都锁死。 */
  private pairActive(): boolean {
    const f = this.vm.frame;
    return f.overscan_active && f.overscan_pair && f.overscan_format === '135_half';
  }

  private ratioCards(): CropRatioCard[] {
    return cropRatioCards(this.pairActive());
  }

  /** 卡片的实际比例：双帧时按显示朝向取 37:24 / 24:37。 */
  private cropDisplayAspect(card: CropRatioCard): number {
    if (card.aspect <= 0) return 0;
    if (!this.pairActive()) return card.aspect;
    const rect: ImageRect = this.cropRectValue();
    return pairCropAspect(rect.right - rect.left, rect.bottom - rect.top);
  }

  /** 提案复位成满幅：进裁切页 / 取消 / 应用之后。 */
  private resetPendingCrop(): void {
    this.pendingCrop = { x: 0, y: 0, w: 1, h: 1 };
    if (this.pairActive()) {
      this.cropRatioIndex = 1;
      const rect: ImageRect = this.cropRectValue();
      this.cropAspect = pairCropAspect(rect.right - rect.left, rect.bottom - rect.top);
      return;
    }
    this.cropRatioIndex = 0;
    this.cropAspect = 0;
  }

  // -------------------------------------------------------------------------
  // v0.56.0 / A2 透视（梯形校正）：提案只活在 `pendingKeystone`，点「应用透视」才写几何并重建。
  //
  // 坐标链（三份空间，各只换算一次）：
  //   源帧归一化（存盘 / 发引擎，identity = 单位方框）
  //     ↕ `sourcePointFromDisplay` / `displayPointFromSource`（先镜像后逆 90° 步进）
  //   显示帧归一化
  //     ↕ `keystoneInCrop` / `dragKeystoneInCrop`（按**用户裁切框** `geometry.crop` 归一化）
  //   裁切框内归一化（覆盖层 `quad`，按显示顺序 tl→tr→br→bl）
  //   覆盖层再按 vp 矩形换成舞台坐标。拖动时覆盖层只回传 (slot,u,v)，合法性（凸性 /
  //   面积 ≥25% / −0.5..1.5）统一由 `dragKeystoneInCrop` 兜底，UI 不会拖出非法 quad。
  //
  // ★ 为什么手柄基准是 `geometry.crop` 而不是 `vm.appliedCrop()`（自动内接框）：
  //   内接框由 quad 反算，用它做基准会「拖角 → 基准变 → 手柄跳」，无法跟手；
  //   用户裁切框在整段拖动里不变，`keystoneInCrop` 与 `dragKeystoneInCrop` 严格互逆。
  //   代价：成片是内接裁切后的画面，手柄在框角时与画面角可能差一个内接量（通常 0–10%），
  //   见报告「已知限制」。
  // -------------------------------------------------------------------------

  /** 覆盖层用的四角：裁切框内归一化，且**按显示顺序**重排（镜像会反转绕向，见 `displayCornerOrder`）。 */
  private perspView(): KeystoneCorners {
    const g: GeometryParams = this.vm.geometry;
    const local: KeystoneCorners =
      keystoneInCrop(this.pendingKeystone, g.quarterTurns, g.flipH, g.flipV, g.crop);
    const order: number[] = displayCornerOrder(g.quarterTurns, g.flipH, g.flipV);
    const pts: KeystonePoint[] = [local.tl, local.tr, local.br, local.bl];
    return { tl: pts[order[0]], tr: pts[order[1]], br: pts[order[2]], bl: pts[order[3]] };
  }

  /** 覆盖层拖动（显示帧 slot 0..3）→ 源帧角标 → 提案。 */
  private onPerspDraft(slot: number, u: number, v: number): void {
    const g: GeometryParams = this.vm.geometry;
    const order: number[] = displayCornerOrder(g.quarterTurns, g.flipH, g.flipV);
    const corner = order[((slot % 4) + 4) % 4];
    this.pendingKeystone = dragKeystoneInCrop(this.pendingKeystone, corner,
      g.quarterTurns, g.flipH, g.flipV, g.crop, u, v);
  }

  /** 松手：只落提案，等「应用透视」。 */
  private onPerspDragEnd(): void {
    console.info(`persp drag end quad=${JSON.stringify(this.pendingKeystone)}`);
  }

  /** 进透视页 / 取消：提案回到已生效的 quad（没存过 = identity）。 */
  private resetPendingKeystone(): void {
    const k = this.vm.geometry.keystone;
    this.pendingKeystone = k !== undefined ? k : identityKeystone();
  }

  /** 应用透视：一次 `commitCompose()`（与裁切应用同一条 SHOOT 提交链）。 */
  private applyPerspective(): void {
    if (!this.tapAllowed('persp:apply')) return;
    const g: GeometryParams = this.vm.geometry;
    const applied: KeystoneCorners = this.pendingKeystone;
    this.vm.setGeometryDraft({
      quarterTurns: g.quarterTurns,
      rotationDeg: g.rotationDeg,
      flipH: g.flipH,
      flipV: g.flipV,
      crop: g.crop,
      lockGate: g.lockGate,
      keystone: applied
    });
    this.commitCompose();
    // ★ 不在这里 `resetPendingKeystone()`：commit 是 180 ms 防抖，此刻 `vm.geometry` 还是旧值，
    //   读它会把提案打回旧 quad（手柄跳回去）。提案本来就是刚应用的那份，保持不动即可。
    console.info(`persp apply quad=${JSON.stringify(applied)}`);
  }

  /** 重置透视：提案 + 已生效 quad 一起回单位方框（裁切框不动），一次提交。 */
  private resetPerspective(): void {
    if (!this.tapAllowed('persp:reset')) return;
    const g: GeometryParams = this.vm.geometry;
    this.pendingKeystone = identityKeystone();
    this.vm.setGeometryDraft({
      quarterTurns: g.quarterTurns,
      rotationDeg: g.rotationDeg,
      flipH: g.flipH,
      flipV: g.flipV,
      crop: g.crop,
      lockGate: g.lockGate,
      keystone: identityKeystone()
    });
    this.commitCompose();
  }

  /** 取消透视：只丢提案，不动已生效几何（与裁切「取消」一致）。 */
  private cancelPerspective(): void {
    if (!this.tapAllowed('persp:cancel')) return;
    this.resetPendingKeystone();
  }

  /** 面板提示：有 quad 时说明「会自动内接收边」，中性时说明怎么用。 */
  private perspHint(): string {
    const k = this.vm.geometry.keystone;
    const active = !isKeystoneIdentity(k) || !isKeystoneIdentity(this.pendingKeystone);
    if (active) return '拖动四角校正梯形 · 应用后自动内接裁切去黑边';
    return '拖动画面四角：竖线拉直即可，中心不动';
  }

  /**
   * G1：「重置」必须**同时**清提案（pendingCrop）与已生效裁切（vm.geometry.crop）。
   * 只清提案的话，应用时 `composeCrop(旧crop, 满幅提案)` 仍等于旧 crop —— 这就是
   * 「重置 → 应用写回旧裁切」的根因。这里把两者都归满幅并提交，后续应用读到的是重置值。
   */
  private resetCrop(): void {
    this.resetPendingCrop();
    const g: GeometryParams = this.vm.geometry;
    this.vm.setGeometryDraft({
      quarterTurns: g.quarterTurns,
      rotationDeg: g.rotationDeg,
      flipH: g.flipH,
      flipV: g.flipV,
      crop: { x: 0, y: 0, w: 1, h: 1 },
      lockGate: g.lockGate,
      keystone: g.keystone
    });
    this.commitCompose();
    this.refreshCropSummary();
  }

  /** 选中比例卡：只换提案窗口，不渲染（Android `applyCropRatio`）。 */
  private pickCropRatio(index: number): void {
    const cards: CropRatioCard[] = this.ratioCards();
    if (index < 0 || index >= cards.length) return;
    const card: CropRatioCard = cards[index];
    const aspect = this.cropDisplayAspect(card);
    this.cropRatioIndex = index;
    this.cropAspect = aspect;
    const rect: ImageRect = this.cropRectValue();
    this.pendingCrop = aspect <= 0
      ? { x: 0, y: 0, w: 1, h: 1 }
      : centeredRatioCrop(rect.right - rect.left, rect.bottom - rect.top, aspect);
  }

  /** 松手：手拖之后自动降级为自由比例（Android `cropRatioIndex = -2`）。双帧除外。 */
  private onCropDragEnd(): void {
    // v0.44.7：落点只震一次（onCropEnd 只在手势 Up/Cancel 时回调一次，拖动过程不震）。
    hapticTick();
    if (this.pairActive()) {
      // 手柄限比例：松手后仍锁 37:24，不降级成自由比例。
      this.cropRatioIndex = 1;
      const rect: ImageRect = this.cropRectValue();
      this.cropAspect = pairCropAspect(rect.right - rect.left, rect.bottom - rect.top);
      return;
    }
    if (this.cropAspect > 0) {
      this.cropAspect = 0;
      this.cropRatioIndex = -2;
    }
  }

  private cancelCrop(): void {
    if (!this.tapAllowed('crop:cancel')) return;
    this.resetPendingCrop();
    // v0.46.0：裁切内联，「取消」只丢弃提案（手柄留在原地）。
    this.refreshCropSummary();
  }

  /** 片门的 mm 读数（只用于日志核对；gate + mm 同步靠 `overscan_format`）。 */
  private gateMmText(id: string): string {
    for (let i = 0; i < FRAME_FORMATS.length; i++) {
      if (FRAME_FORMATS[i].id === id) {
        return `${FRAME_FORMATS[i].acrossMm}x${FRAME_FORMATS[i].alongMm}`;
      }
    }
    return '';
  }

  /**
   * 应用裁切：两段式提交 —— 提案 × 已生效几何 = 新裁切框，一次 `commitCompose()`。
   * 同步 gate + mm：比例卡选中时把 `overscan_format` 换成同形状片门（Android M:4436-4452），
   * `pushShootCommit()` 会把 frame delta 与 geometry delta 合并进同一次 set_params。
   */
  private applyCrop(): void {
    if (!this.tapAllowed('crop:apply')) return;
    const g: GeometryParams = this.vm.geometry;
    // borderfix：提案相对眼前这张图；开边框时它是片门取景（`appliedCrop()`），不一定等于 g.crop。
    const composed: CropRect = composeCrop(this.vm.appliedCrop(), this.pendingCrop);
    // G1：退化保护 —— `w*h < MIN_CROP²` 不落盘（composeCrop/clampCrop 已兜底，这里再挡一次）。
    if (isDegenerateCrop(composed)) {
      console.info(`crop: skip degenerate w=${composed.w.toFixed(6)} h=${composed.h.toFixed(6)}`);
      this.vm.notice = '裁切框太小，至少保留 5% 宽高';
      return;
    }
    const cards: CropRatioCard[] = this.ratioCards();
    const idx = this.cropRatioIndex >= 0 ? Math.min(this.cropRatioIndex, cards.length - 1) : 0;
    const card: CropRatioCard = cards[idx];
    if (card.gate.length > 0) {
      this.vm.setFrameDraft('overscan_format', card.gate);
      console.info(`crop: gate=${card.gate} mm=${this.gateMmText(card.gate)}`);
    }
    this.vm.setGeometryDraft({
      quarterTurns: g.quarterTurns,
      rotationDeg: g.rotationDeg,
      flipH: g.flipH,
      flipV: g.flipV,
      crop: composed,
      lockGate: g.lockGate,
      keystone: g.keystone
    });
    this.commitCompose();
    this.resetPendingCrop();
    // v0.46.0：裁切内联，应用后留在裁切页，摘要回到「原始」。
    this.refreshCropSummary();
  }

  /** 构图控件唯一提交出口（v0.42.0 / C）。 */
  private commitCompose(): void {
    this.vm.commitCompose();
  }

  /** 90° 步进：`turns = ((turns+dir)%4+4)%4`，裁切框跟着转（recropForTurns）。 */
  private composeTurn(dir: number): void {
    if (!this.tapAllowed(`geo:turn:${dir}`)) return;
    const g: GeometryParams = this.vm.geometry;
    const t = ((g.quarterTurns + dir) % 4 + 4) % 4;
    this.vm.setGeometryDraft({
      quarterTurns: t,
      rotationDeg: g.rotationDeg,
      flipH: g.flipH,
      flipV: g.flipV,
      crop: recropForTurns(g, t),
      lockGate: g.lockGate,
      // A2：quad 存源帧坐标 = 跟内容走，90° 步进不需要改写它（裁切框才需要重投影）。
      keystone: g.keystone
    });
    this.commitCompose();
  }

  /**
   * 翻转：整幅换向。裁切框按新的镜像重新投影（`recropFor`），裁的仍是源图上同一块——
   * 原样保留显示框的话，偏心裁切翻转后会换成源图另一侧的画面（审计 H）。
   */
  private composeFlip(horizontal: boolean): void {
    if (!this.tapAllowed(`geo:flip:${horizontal ? 'h' : 'v'}`)) return;
    const g: GeometryParams = this.vm.geometry;
    const flipH: boolean = horizontal ? !g.flipH : g.flipH;
    const flipV: boolean = horizontal ? g.flipV : !g.flipV;
    this.vm.setGeometryDraft({
      quarterTurns: g.quarterTurns,
      rotationDeg: g.rotationDeg,
      flipH: flipH,
      flipV: flipV,
      crop: recropFor(g, g.quarterTurns, flipH, flipV),
      lockGate: g.lockGate,
      // A2：quad 存源帧坐标，镜像只换显示朝向，不改 quad。
      keystone: g.keystone
    });
    this.commitCompose();
  }

  /** 「重置」只清当前类别：旋转清 90°/角度/翻转，但不抹掉刚框好的裁剪；裁切清提案 + 已生效裁切。 */
  private resetComposePage(): void {
    if (!this.tapAllowed('compose:reset')) return;
    if (this.deckChip === CHIP_CROP) {
      // G1：裁切页的「重置」= 清提案 + 清已生效裁切，否则应用会写回旧 crop。
      this.resetCrop();
      return;
    }
    if (this.deckChip === CHIP_PERSPECTIVE) {
      // A2：透视页的「重置」= 提案 + 已生效 quad 都回单位方框（不碰裁切）。
      this.resetPerspective();
      return;
    }
    const g: GeometryParams = this.vm.geometry;
    this.vm.setGeometryDraft({
      quarterTurns: 0,
      rotationDeg: 0,
      flipH: false,
      flipV: false,
      // 审计 H：「不抹掉刚框好的裁剪」= 裁的仍是源图上那一块。`g.crop` 是**旧朝向**下的显示框，
      // 原样带到 0° / 不镜像会指向另一块区域；先还原到源帧再投影回新朝向。
      crop: recropFor(g, 0, false, false),
      lockGate: g.lockGate,
      keystone: g.keystone
    });
    this.commitCompose();
  }

  private angleText(): string {
    return `${this.vm.geometry.rotationDeg.toFixed(1)}°`;
  }

  private cropHint(): string {
    if (this.cropRatioIndex < 0) {
      return '自由比例：拖动四角改框，框内拖动整框';
    }
    const cards: CropRatioCard[] = this.ratioCards();
    const idx = Math.min(this.cropRatioIndex, cards.length - 1);
    if (this.pairActive()) {
      return `锁 ${cards[idx].label}（双帧）：拖四角改框，应用时才重建`;
    }
    return `锁 ${cards[idx].label}：拖四角改框，应用时才重建`;
  }

  /** 一颗构图圆钮：46vp 空心圆 + 15vp glyph + 8vp 汉字，圆与字都可点。 */
  @Builder
  composeCircle(glyph: string, label: string, onTap: () => void) {
    Column({ space: 2 }) {
      Stack({ alignContent: Alignment.Center }) {
        Column()
          .width(GEO_BTN_SIZE)
          .height(GEO_BTN_SIZE)
          .borderRadius(GEO_BTN_SIZE / 2)
          // token-exempt: 压在照片上
          .border({ width: 1, color: 'rgba(255,255,255,0.34)' })
        Text(glyph)
          .fontSize(GEO_GLYPH_SIZE)
          .fontColor(DARK.textPrimary)
      }
      .width(GEO_BTN_SIZE)
      .height(GEO_BTN_SIZE)
      Text(label)
        .fontFamily(FONT_FAMILY)
        .fontSize(GEO_CAPTION_SIZE)
        .fontColor(DARK.textSecondary)
        .height(10)
        .maxLines(1)
    }
    .layoutWeight(1)
    .height(52)
    .justifyContent(FlexAlign.Center)
    .accessibilityText(label)
    .onClick(() => {
      onTap();
    })
  }

  /** 旋转 = 点一下 90°；精细角度另起一行（不合并成一个控件）。 */
  @Builder
  rotatePanel() {
    Column() {
      Row({ space: 6 }) {
        this.composeCircle('↺', '左转 90°', () => {
          this.composeTurn(-1);
        })
        this.composeCircle('↻', '右转 90°', () => {
          this.composeTurn(1);
        })
        this.composeCircle('⇆', '水平翻转', () => {
          this.composeFlip(true);
        })
        this.composeCircle('⇅', '垂直翻转', () => {
          this.composeFlip(false);
        })
      }
      .width('100%')
      .height(52)
      .justifyContent(FlexAlign.SpaceBetween)

      Row({ space: 6 }) {
        Text(this.angleText())
          .fontFamily(FONT_TABULAR)
          .fontSize(TYPE.readoutSize)
          .fontColor(DARK.accentInk)
          .width(52)
          .height(20)
        Slider({
          value: this.vm.geometry.rotationDeg,
          min: GEO_ANGLE_MIN,
          max: GEO_ANGLE_MAX,
          step: GEO_ANGLE_STEP,
          style: SliderStyle.OutSet
        })
          .layoutWeight(1)
          .height(26)
          .trackThickness(3)
          .selectedColor(DARK.accent)
          .trackColor(DARK.lineSubtle)
          .blockColor(DARK.textPrimary)
          .onChange((value: number, mode: SliderChangeMode) => {
            this.vm.setGeometryRotation(value);
            if (mode === SliderChangeMode.End) {
              this.commitCompose();
            }
          })
        Text('重置')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
          .height(26)
          .padding({ left: 6, right: 6 })
          .responseRegion({ x: 0, y: -9, width: 44, height: 44 })
          .onClick(() => {
            this.resetComposePage();
          })
      }
      .width('100%')
      .height(28)
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
  }

  // ===========================================================================
  // v0.42.0 / A：材料 = 胶片 · 边框 · 相纸（子切换在卡片行正上方）
  // ===========================================================================

  /**
   * v0.45.4 / FR-132：材料页行序自下而上：
   *   胶囊 → 卡片行(112) → 品牌行(28) → 文字切换行(28) → 信息行(18)。
   * v0.57.3 / FR-202：deck 232 = 18(状态) + 8 + 28(文字切换) + 8 + 28(品牌行) + 8 + 112(卡片) + 22(底)；
   *   卡图 = 112 − CARD_TEXT_H(26) = 86vp。
   * ⛔ 材料页没有单个参数标题：paramTitle() 不再出现（用户：「材料里面的标题去掉」）。
   */
  private cardRowH(): number {
    return MATERIAL_CARD_H;
  }

  /** v0.45.1 / FR-131：曲线摘要（参数区内容槽一行）。例：`RGB · 5 点 · 已修改`。 */
  private curveSummaryText(): string {
    // v0.46.0：曲线改为内联展开，摘要不再依赖弹层开关，只读 `vm.curves`。
    let chLabel = 'RGB';
    for (let i = 0; i < CURVE_CHANNELS.length; i++) {
      if (CURVE_CHANNELS[i] === this.curveChannel) chLabel = CURVE_CHANNEL_LABELS[i];
    }
    let changed = false;
    for (let i = 0; i < CURVE_CHANNELS.length; i++) {
      if (!isNeutralCurve(curveOf(this.vm.curves, CURVE_CHANNELS[i]))) changed = true;
    }
    return `${chLabel} · 5 点 · ${changed ? '已修改' : '未修改'}`;
  }

  /** v0.45.1 / FR-131：裁切摘要（参数区内容槽一行）。例：`原始` / `1:1` / `自由比例`。 */
  private cropSummaryText(): string {
    // v0.46.0：裁切内联，摘要只读比例索引。
    if (this.cropRatioIndex < 0) return '自由比例';
    const cards: CropRatioCard[] = this.ratioCards();
    const idx = Math.min(this.cropRatioIndex, cards.length - 1);
    return cards[idx].label;
  }

  /** v0.45.1：刷新参数区摘要（打开 / 关闭 / 应用裁切时调用）。 */
  private refreshCurveSummary(): void {
    this.curveSummaryCache = this.curveSummaryText();
  }

  private refreshCropSummary(): void {
    this.cropSummaryCache = this.cropSummaryText();
  }

  /**
   * v0.45.1 / FR-131：富内容在参数区的“收起态” = 一行摘要 + 一颗主按钮。
   * 真正的编辑器在底部弹层；这样内容槽永远 ≤ 80vp，四页签不再被顶出屏幕。
   */
  @Builder
  editSlot(summary: string, action: string, onTap: () => void) {
    Row({ space: SPACE.s }) {
      Text(summary)
        .fontFamily(FONT_TABULAR)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textSecondary)
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(action)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.onAccent)
        .height(28)
        .padding({ left: 16, right: 16 })
        .borderRadius(RADIUS.pill)
        .backgroundColor(DARK.accent)
        .textAlign(TextAlign.Center)
        .responseRegion({ x: 0, y: -8, width: '100%', height: 44 })
        .onClick(() => {
          onTap();
        })
    }
    .width('100%')
    .height(40)
    .padding({ left: SPACE.pageH, right: SPACE.pageH })
    .alignItems(VerticalAlign.Center)
  }

  /**
   * v0.56.6 / FR-196：胶片品牌筛选条（横向可滑，「全部」在最前）。
   * ★ v0.57.3 / FR-202：独立成排，位于「胶片 / 边框 / 相纸」子切换与卡片行之间。
   *   材料 deck 232 = 18(状态) + 8 + 28(文字切换) + 8 + 28(品牌行) + 8 + 112(卡片) + 22(底)，
   *   卡图仍 86vp。边框 / 相纸子页保留同高空行（28），三个子页签切换时卡片行 y 不变。
   */
  @Builder
  filmBrandStrip() {
    Scroll() {
      Row({ space: PILL_GAP }) {
        ForEach(this.filmBrands(), (label: string, index: number) => {
          this.pillChip(label, index, 9, () => {
            if (!this.tapAllowed(`fbrand:${label}`)) return;
            if (this.filmBrandFilter === label) return;
            this.filmBrandFilter = label;
            // 过滤后列表会重建：按「可见区间从 0 起」重新预取，避免新卡空白。
            this.previewFirst = 0;
            this.previewLast = 3;
            this.refreshFilmPreview(this.previewFirst, this.previewLast);
          }, false)
        }, (label: string) => `fbrand:${label}`)
      }
      .height(MATERIAL_SUB_H)
      .alignItems(VerticalAlign.Center)
      // 最后一个药丸与屏右缘留一点空气，滑到端点时不被裁掉半个。
      .padding({ right: PILL_FADE_W })
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .layoutWeight(1)
    .height(MATERIAL_SUB_H)
    .align(Alignment.Start)
  }

  /**
   * v0.59.1：材料页子切换改成与品牌行 / 调色 / 印相 / 前期同一套药丸 `pillChip()`：
   * 选中 = `pillFill` 实心底 + `pillText` 字，未选中 = 细描边 + 浅底 + `textSecondary` 灰字。
   *（v0.46.0 的「文字 + 下划线」方案作废，浅色档选中不明显。）
   */
  @Builder
  materialTextSwitch() {
    Row({ space: PILL_GAP }) {
      ForEach(MATERIAL_SUB_LABELS, (label: string, index: number) => {
        this.pillChip(label, index, 2, () => {
          if (!this.tapAllowed(`msub:${index}`)) return;
          this.pickMaterialSub(index);
        }, false)
      }, (label: string) => label)
      // v0.49.0：135 半格双帧——只在「边框 · 135 半格」下出现，是片门内的子选项，
      // 不是第 11 张卡（卡片 id 直接当 `overscan_format` 用，加卡会和引擎枚举耦合）。
      if (this.materialSub === 1 && this.vm.frameOn('overscan_active') &&
        this.vm.frame.overscan_format === '135_half') {
        Row()
          .layoutWeight(1)
          .height(1)
        this.pillChip('半格双帧', 0, 8, () => {
          if (!this.tapAllowed('frame:pair')) return;
          this.vm.setFrameDraft('overscan_pair', !this.vm.frame.overscan_pair);
          this.vm.commitFrame();
          // 预览的 rev 里带 pair 标记（缓存文件名不同），必须清表重渲，
          // 否则卡片还挂着单格那张成品，开关看起来「没反应」。
          if (this.framePaths.size > 0) this.framePaths = new Map<string, string>();
          this.frameTick++;
          this.ensureFramePreviews();
        }, false)
      }
    }
    .width('100%')
    .height(MATERIAL_SUB_H)
    .padding({ left: SPACE.pageH, right: SPACE.pageH })
    .justifyContent(FlexAlign.Start)
    .alignItems(VerticalAlign.Center)
    // v0.54.0 / #67：教程 5/8「材料：胶片 · 边框 · 相纸」的高亮锚点。
    .id('tour_material')
  }

  /** 材料页：卡片行（中部，撑满）+ 子切换（底行）。信息行由 deckParams 给。 */
  @Builder
  materialCards() {
    Column() {
      if (this.materialSub === 0) {
        this.filmCards()
      } else if (this.materialSub === 1) {
        this.frameDeck()
      } else {
        this.paperDeck()
      }
    }
    .width('100%')
    .height('100%')
  }

  /**
   * v0.44.0：照片下方的顶部槽位。
   * 调色页 = 族 chip（基础 / LGG / 曲线 / HSL + 重置），材料页 = 子切换（胶片 / 边框 / 相纸）；
   * 两页用**完全相同**的容器（pageH 内边距、PILL_H 行高、同一行状态小字），保证 dump 的
   * 行 bounds 像素级一致。其余页签保留原来的信息行。
   */
  /**
   * v0.44.4：参数区最上面一行 = 当前参数名 + 紧跟的「!」+ 右侧状态小字。
   * 用户原话：「在上面就是当前选择的标题然后加一个感叹号，就是之前的印相和前期」。
   * 46vp 空心圆钮在 v0.44.4 被否决：参数名回到这一行；归零走滑杆右端读数、「归零」与双击刻度尺。
   * 「!」查不到 editorGuide 文案时**不占位**（与 helpBadge 同一规则）。
   */
  private paramTitleLabel(): string {
    if (this.activeTab === 3) {
      // 曲线不是滑杆：标题固定「曲线」；其余组取当前编辑对象的完整名字（LGG/HSL 带分组）。
      if (this.gradeGroup === GRADE_GROUP_CURVE) return CURVE_CHIP_LABEL;
      return this.gradeKnobTitle();
    }
    return this.deckLabel();
  }

  /** 状态 key → 界面文案；材料页/调色页的 deckChip 是空串，返回空。 */
  private deckLabel(): string {
    // 局部调整同一批键要按形状换文案：线性叫「范围 / 羽化」，圆形叫「半径 / 羽化比例」。
    if (this.deckChip === CHIP_LOCAL_LENGTH) {
      return this.vm.localShape() === LOCAL_SHAPE_RADIAL ? '半径' : '范围';
    }
    if (this.deckChip === CHIP_LOCAL_FEATHER) {
      return this.vm.localShape() === LOCAL_SHAPE_RADIAL ? '羽化比例' : '羽化';
    }
    return chipLabelOf(this.deckChip);
  }

  /**
   * 标题行「!」要查的 editorGuide 键：调色的曲线 / LGG / HSL 在说明书里是**组条目**，
   * 参数名（「曲线」「红 · 色相」）本身查不到；这里映射到组条目，查不到时仍按规则不占位。
   */
  private paramHelpLabel(): string {
    if (this.activeTab === 3) {
      if (this.gradeGroup === GRADE_GROUP_CURVE) return '曲线（RGB + 单通道 5 控制点）';
      if (this.gradeGroup === 1) {
        const g = Math.floor(this.knobIndex() / 3);
        if (g === 0) return 'Lift（R / G / B）';
        if (g === 1) return 'Gamma（R / G / B）';
        return 'Gain（R / G / B）';
      }
      if (this.gradeGroup === 3) return 'HSL 八带（色相 / 饱和 / 明度）';
      // v0.59.17：平衡组的「!」映射到 editorGuide 的组条目。
      if (this.gradeGroup === GRADE_GROUP_BALANCE) return '色彩平衡（4 区）';
    }
    if (this.deckChip === CHIP_LOCAL_LENGTH || this.deckChip === CHIP_LOCAL_FEATHER) {
      // 标题随形状变成「半径 / 羽化比例」，说明页仍按同一批键的固定条目查。
      return this.deckChip === CHIP_LOCAL_LENGTH ? '局部范围' : '局部羽化';
    }
    return this.paramTitleLabel();
  }

  /**
   * 标题行的「!」：16vp 圆 / 1vp 描边 / 12fp，热区 24×24（不占布局高度）。
   * ⛔ 不吃 label 参数：ArkUI 的 if 分支在「有文案 → 有文案」之间切换时不会重建 builder 实参，
   *    会把上一个组的名字（例如从「温度」切到「曲线」）带进弹框。label 一律在点击 / 构建时现取。
   */
  @Builder
  titleHelpBadge() {
    Column() {
      Text('!')
        .fontFamily(FONT_FAMILY)
        .fontSize(12)
        .fontColor(DARK.textTertiary)
    }
    .width(16)
    .height(16)
    .borderRadius(8)
    .border({ width: 1, color: DARK.lineSubtle })
    .backgroundColor(DARK.wash)
    .justifyContent(FlexAlign.Center)
    .responseRegion({ x: -4, y: -4, width: 24, height: 24 })
    .accessibilityText(`参数说明：${this.paramHelpLabel()}`)
    .onClick(() => {
      const label = this.paramHelpLabel();
      if (!this.tapAllowed(`help:${label}`)) return;
      this.openHelp(label);
    })
  }

  /** v0.46.3：HSL 属性段控只在这一组出现。 */
  private hslTitleSegments(): boolean {
    return this.activeTab === 3 && this.gradeGroup === 3;
  }

  /** HSL 三属性紧凑段控（20vp 高，与冻结标题行 20vp 同高；deck 内部行总和保持 196，见 design/18 §1）。 */
  @Builder
  hslAttrSegments() {
    Row({ space: 6 }) {
      ForEach(HSL_ATTR_LABELS, (label: string, index: number) => {
        Text(HSL_ATTR_SHORT[index])
          .fontFamily(FONT_FAMILY)
          .fontSize(11)
          .fontColor(this.hslAttr === index ? pillTextOn() : pillTextOff())
          .height(20)
          .constraintSize({ minWidth: 30 })
          .padding({ left: 7, right: 7 })
          .borderRadius(10)
          .backgroundColor(this.hslAttr === index ? pillFillOn() : pillFillOff())
          .border({ width: 1, color: this.hslAttr === index ? pillLineOn() : pillLineOff() })
          .textAlign(TextAlign.Center)
          .maxLines(1)
          .responseRegion({ x: -7, y: -12, width: 44, height: 44 })
          .onClick(() => {
            this.hslAttr = index;
          })
      }, (label: string) => `hs:${label}`)
    }
    .height(20)
    .alignItems(VerticalAlign.Center)
  }

  /** v0.59.17：平衡属性段控只在「平衡」组出现。 */
  private balanceTitleSegments(): boolean {
    return this.activeTab === 3 && this.gradeGroup === GRADE_GROUP_BALANCE;
  }

  /** 平衡三属性段控：**逐项复刻** `hslAttrSegments` 的 20vp / 11fp / 44×44 热区，不新造样式。 */
  @Builder
  balanceAttrSegments() {
    Row({ space: 6 }) {
      ForEach(BALANCE_ATTR_LABELS, (label: string, index: number) => {
        Text(BALANCE_ATTR_SHORT[index])
          .fontFamily(FONT_FAMILY)
          .fontSize(11)
          .fontColor(this.balanceAttr === index ? pillTextOn() : pillTextOff())
          .height(20)
          .constraintSize({ minWidth: 30 })
          .padding({ left: 7, right: 7 })
          .borderRadius(10)
          .backgroundColor(this.balanceAttr === index ? pillFillOn() : pillFillOff())
          .border({ width: 1, color: this.balanceAttr === index ? pillLineOn() : pillLineOff() })
          .textAlign(TextAlign.Center)
          .maxLines(1)
          .responseRegion({ x: -7, y: -12, width: 44, height: 44 })
          .onClick(() => {
            this.balanceAttr = index;
          })
      }, (label: string) => `bal:${label}`)
    }
    .height(20)
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  paramTitle() {
    Row({ space: 6 }) {
      Text(this.paramTitleLabel())
        .fontFamily(FONT_FAMILY)
        .fontSize(13)
        .fontColor(DARK.textPrimary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.hasHelp(this.paramHelpLabel())) {
        this.titleHelpBadge()
      }
      if (this.hslTitleSegments()) {
        // v0.47：窄屏先让「该色带的亮暗」提示让位，段控不能被挤到滑杆上。
        if (this.contentW >= 380) {
          this.titleStatus()
        } else {
          Blank().layoutWeight(1)
        }
        this.hslAttrSegments()
      } else if (this.balanceTitleSegments()) {
        // v0.59.17：平衡组同一条规则——窄屏先收状态小字，段控不能压到滑杆上。
        if (this.contentW >= 380) {
          this.titleStatus()
        } else {
          Blank().layoutWeight(1)
        }
        this.balanceAttrSegments()
      } else {
        this.titleStatus()
      }
    }
    .width('100%')
    // 段控 20vp，与冻结标题行 20vp 同高；deck 内部行总和保持 196（design/18 §1）。
    .height(EDITOR.titleH)
    .alignItems(VerticalAlign.Center)
  }

  /** 标题行右侧的状态小字：安全模式时兼做「重试」入口（见 slotStatusText）。 */
  @Builder
  titleStatus() {
    Text(this.slotStatusText())
      .fontFamily(FONT_FAMILY)
      .fontFeature(FONT_TABULAR)
      .fontSize(12)
      .fontColor(this.vm.degraded ? DARK.warnText : DARK.textSecondary)
      .layoutWeight(1)
      .textAlign(TextAlign.End)
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
      .responseRegion({ x: 0, y: -8, width: '100%', height: 44 })
      .onClick(() => {
        if (this.vm.degraded) this.vm.retryFromDegraded();
      })
  }

  /** 槽位第二行：固定 18vp 的小字，右对齐，不因有无内容而抖动。 */
  @Builder
  statusLine() {
    Text(this.slotStatusText())
      .fontFamily(FONT_FAMILY)
      .fontFeature(FONT_TABULAR)
      .fontSize(TYPE.microSize)
      .fontColor(this.vm.renderState === 'failed' || this.vm.degraded ? DARK.warnText : DARK.textTertiary)
      .width('100%')
      .height(SLOT_STATUS_H)
      .textAlign(TextAlign.End)
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
      // 安全模式文案兼「重试」入口：不再用照片上的浮层标签（会压住顶栏圆钮）。
      .responseRegion({ x: 0, y: -8, width: '100%', height: 44 })
      .onClick(() => {
        if (this.vm.degraded) this.vm.retryFromDegraded();
      })
  }

  private slotStatusText(): string {
    // 安全模式是持续状态，优先于参数提示；点这一行即重试（见 statusLine/paramTitle）。
    if (this.vm.degraded) return '安全模式 · 点此重试';
    if (this.activeTab === 3) {
      // v0.44.1：调色页的状态行改放「当前参数说明」——有未提交改动时优先报改动。
      // ⛔ 这里不接 `diagText()`：设备无 Vulkan 之类的失败已在照片区大卡片里说明，
      //   18vp 的槽位留给参数提示（验收要求：温度选中时这行必须正好是「整体冷暖」）。
      // v0.44.2：不再用 `diagVisible()` 门住——渲染失败时「参数已改」也必须能看见。
      // v0.44.3 FR-123：提示短句统一剥掉开头的「参数名：/参数名 · 」前缀（圆钮里已经写了名字）。
      if (this.vm.pendingShoot) return '参数已改 · 松手后重建负片';
      if (this.vm.pendingMark) return '参数已改 · 松手后重印（不重跑负片）';
      if (this.vm.busy) return `正在重建负片 · ${Math.round(this.vm.progressPct)}%`;
      if (this.gradeGroup === GRADE_GROUP_CURVE) return this.hintBody('曲线：拖动控制点调整影调');
      return this.hintBody(this.gradeKnobHint());
    }
    // v0.44.2：印相 / 前期——先报未提交改动，否则报当前参数说明（what 短句）。
    // 诊断信息（无 Vulkan 等）仍留给照片区大卡片，18vp 槽位只放参数提示，
    // 否则模拟器上永远显示「不支持引擎渲染」而不是验收要求的参数说明。
    // ★ 材料页（0）不读 deckChip：它的 deckChip 还停在印相的值上，会串台。
    if (this.activeTab === 1 || this.activeTab === 2) {
      if (this.vm.pendingShoot) return '参数已改 · 松手后重建负片';
      if (this.vm.pendingMark) return '参数已改 · 松手后重印（不重跑负片）';
      if (this.vm.busy) return `正在重建负片 · ${Math.round(this.vm.progressPct)}%`;
      const hint = this.paramHint(this.deckChip);
      if (hint.length > 0) return hint;
    }
    if (this.diagVisible()) return this.diagText();
    return `${spaceLabel(this.vm.inputSpace)} · ${this.liveBadgeText()}`;
  }

  /**
   * v0.44.2：参数说明短句 = `!` 文案 what 的第一个短句。
   * ★ 只截到第一个逗号/句号/分号：状态行只有 18vp、单行省略号，整段 what 读不完。
   * ★ 不手写第二份文案：`findGuideEntry` 与「!」弹框/编辑说明页同源。
   * ★ v0.44.3 FR-123：不再拼「参数名：」——圆钮里已经写了参数名，前缀是重复信息。
   */
  private paramHint(label: string): string {
    if (label.length === 0) return '';
    // label 可能是英文 key（印相/前期）或中文参数名（调色）；先按 key 查，再回退文案查。
    const byKey = findGuideEntryByKey(label);
    const entry = byKey !== null ? byKey : findGuideEntry(label);
    if (entry === null) return '';
    let cut = entry.what.length;
    const stops: string[] = ['，', '。', '；', ';'];
    for (let i = 0; i < stops.length; i++) {
      const at = entry.what.indexOf(stops[i]);
      if (at > 0 && at < cut) cut = at;
    }
    const short = entry.what.substring(0, cut);
    return short.length > 0 ? this.hintBody(short) : '';
  }

  /**
   * v0.44.3 FR-123：剥掉状态行短句开头的「参数名：」或「参数名 · 」。
   * ★ 只给参数说明用，**不要**套在「参数已改 · 松手后…」上（那句的「参数已改」不是前缀）。
   * ★ 前缀长度限 1–6 个字符：正常参数名最多 6 字，再长就不是「名字：」而是正文。
   */
  private hintBody(text: string): string {
    if (text.length === 0) return text;
    const colon = text.match(/^[^：:]{1,6}[：:]\s*/);
    if (colon !== null && colon[0].length < text.length) {
      return text.substring(colon[0].length).trim();
    }
    const dot = text.match(/^[^：:·]{1,6}\s*·\s*/);
    if (dot !== null && dot[0].length < text.length) {
      return text.substring(dot[0].length).trim();
    }
    return text;
  }

  /**
   * 照片下方**唯一**的一行信息（用户 2026-11-04 21:14）：
   * 「这一段文字去了」= 去掉原来的 `Ektar 100 · ISO 100 · 135 全画幅`；
   * 「把这个文字放到这个位置来」= 状态文字（`正在重建负片 · 46% · 已按 12 MP 处理`）上移到这一行。
   * 右侧档位徽标（LIVE / 重建耗时）保留。
   *
   * ★ v0.34.8 P1：这条 doc 上方原本还夹着一条 `@Builder`（F1 的 .metarow 注释留下），
   *   同一方法两个 `@Builder` → 编译告警 `S2Editor.ets:1860:3 Duplicate '@Builder' decorators
   *   for method are not allowed`，已删除。
   */
  @Builder
  infoRow() {
    Row({ space: SPACE.s }) {
      Text(this.diagVisible() ? this.diagText() : '')
        .fontFamily(FONT_FAMILY)
        .fontFeature(FONT_TABULAR)
        .fontSize(TYPE.microSize)
        .fontColor(this.vm.renderState === 'failed' ? DARK.warnText : DARK.textTertiary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)

      // 兜底显示当前输入档（v0.28.0）：照片「整幅偏红」时，第一件要能确认的事就是
      // 「现在按哪个色域在解释像素」。宽色域用强调色，sRGB 用次要色（不抢 LIVE 徽标）。
      Text(spaceLabel(this.vm.inputSpace))
        .fontFamily(FONT_FAMILY)
        .fontFeature(FONT_TABULAR)
        .fontSize(TYPE.microSize)
        .fontColor(isWideSpace(this.vm.inputSpace) ? DARK.accentInk : DARK.textTertiary)
        .height(20)
        .padding({ left: 8, right: 8 })
        .borderRadius(RADIUS.pill)
        .border({ width: 1, color: DARK.lineSubtle })
        .textAlign(TextAlign.Center)
        .accessibilityText(`输入色域 ${this.vm.inputSpace}`)

      Text(this.liveBadgeText())
        .fontFamily(FONT_FAMILY)
        .fontFeature(FONT_TABULAR)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textSecondary)
        .height(20)
        .padding({ left: 8, right: 8 })
        .borderRadius(RADIUS.pill)
        .border({ width: 1, color: DARK.lineSubtle })
        .textAlign(TextAlign.Center)
    }
    .width('100%')
    .height(24)
    .margin({ top: SPACE.s, bottom: SPACE.xs })
    .padding({ left: SPACE.pageH, right: SPACE.pageH })
  }

  /** 照片在可用框里做 Contain 之后的实际宽（vp）。竖图时变窄，不溢出。 */
  /**
   * 成片是否真的可看。
   * 三个条件缺一不可：状态是 rendered、持有 PixelMap、尺寸非零。
   * 供照片内两个浮钮共用——加载中 / 失败 / 首帧未到时它们都不该出现。
   */
  frameReady(): boolean {
    // RenderState 的取值是 'idle' | 'open' | 'render' | 'reprint' | 'full' | 'failed'
    // （成功后回到 'idle'），**没有 'rendered'** —— 硬写会被编译器拦下来。
    const state = this.vm.renderState;
    if (state === 'open' || state === 'render' || state === 'failed') {
      return false;
    }
    const map = this.vm.getPixelMap();
    return map !== null && this.vm.width > 0 && this.vm.height > 0;
  }

  /** 照片可用高度：中部实测高度 −（分屏缩略图带 42）。状态行已搬进操作区。 */
  private availPhotoH(): number {
    const base = this.colH > 0 ? this.colH : this.boxH;
    if (base <= 0) return 240;
    const strip = this.frameReady() && this.showStrip ? SPLIT_BAR_RESERVE : 0;
    return Math.max(120, base - 8 - strip);
  }

  private photoW(): number | string {
    const ratio = this.photoRatio();
    if (this.boxW <= 0) return '100%';
    const availH = this.availPhotoH();
    const fitW = Math.min(this.boxW, availH * ratio);
    return Math.max(40, Math.floor(fitW));
  }

  private photoH(): number | string {
    const ratio = this.photoRatio();
    if (this.boxW <= 0) return '100%';
    const availH = this.availPhotoH();
    const fitW = Math.min(this.boxW, availH * ratio);
    return Math.max(40, Math.floor(fitW / ratio));
  }

  /** 画面宽高比（未出图时按 3:2 估）。 */
  private photoRatio(): number {
    const w = this.vm.width;
    const h = this.vm.height;
    if (w > 0 && h > 0) return w / h;
    return 1.5;
  }

  private metaText(): string {
    const iso = this.vm.film.iso > 0 ? `ISO ${this.vm.film.iso}` : '—';
    // 第三段原来是 `1318×1036`：真机上一定被省略号切掉，而且像素尺寸右侧 `LIVE 1318` 徽章已经说了。
    // 换成画幅（135 / 6×6 …），这是"这条配方在讲哪台相机"的信息，比重复的像素宽更有用。
    const format = this.vm.frame.overscan_active ? frameLabelFor(this.vm.frame.overscan_format) : '135';
    // 16bit 徽标读实际缓冲位深（VM 从 prepare 的 bufferBits 取，不是写死）：用户要能
    // 一眼看出这张负片没有在导入时被拍成 8bit。
    const depth = this.vm.imageBits >= 16 ? ' · 16bit · 线性' : '';
    return `${this.vm.film.name} · ${iso} · ${format}${depth}`;
  }

  /** LIVE 徽章从画布搬到信息行（F1）：重建/重印态优先于分辨率。 */
  private liveBadgeText(): string {
    if (this.vm.busy) return 'REBUILD 2.3 s';
    if (this.vm.renderState === 'reprint') return 'REPRINT';
    if (this.vm.dirty) return '待重印';
    // 渲染失败时没有帧尺寸：显示 `LIVE —`，不要显示 `LIVE 0`（那是「0 像素」的假事实）。
    const px = Math.max(this.vm.width, this.vm.height);
    return px > 0 ? `LIVE ${px}` : 'LIVE —';
  }

  /** 诊断文字只在真有话说时出现（失败/提示/重建/待重印/降采样/内存偏高）。 */
  private diagVisible(): boolean {
    return this.vm.renderState === 'failed' || this.vm.notice.length > 0 || this.vm.busy ||
      this.vm.pendingShoot || this.vm.pendingMark || this.vm.imageDownscaled || this.memoryHigh();
  }

  private diagText(): string {
    const base = this.statusNote();
    return this.vm.imageDownscaled ? `${base} · ${this.downscaleNote()}` : base;
  }

  // -------------------------------------------------------------------------
  // 胶囊启动器（F）+ 抽屉（F4）
  // -------------------------------------------------------------------------

  private launcherIcon(index: number): Resource {
    // v0.42.0：胶囊 4 项（材料 / 印相 / 前期 / 调色）。图标全部是既有 `sys.symbol`（验过存在）。
    if (index === 0) return $r('sys.symbol.rectangle_on_rectangle');
    if (index === 1) return $r('sys.symbol.camera');
    if (index === 2) return $r('sys.symbol.slider_horizontal_2_square');
    if (index === 3) return $r('sys.symbol.camera_filters');
    return $r('sys.symbol.arrowshape_up_to_line');
  }

  @Builder
  capsuleBar() {
    Column() {
      Row() {
        ForEach(LAUNCHERS, (item: LauncherDef, index: number) => {
          Column({ space: 3 }) {
            // 定尺图标盒：6 个页签的图标在 dump 里必须是同一份 bounds（见 TAB_ICON_BOX 注释）。
            Stack({ alignContent: Alignment.Center }) {
              SymbolGlyph(this.launcherIcon(index))
                .fontSize(TAB_ICON_SIZE)
                .fontColor([this.launcherIndex() === index ? DARK.accentInk : DARK.textSecondary])
            }
            .width(TAB_ICON_BOX)
            .height(TAB_ICON_BOX)
            Text(item.label)
              .fontFamily(FONT_FAMILY)
              .fontSize(TAB_LABEL_SIZE)
              .lineHeight(TAB_LABEL_LINE)
              .height(TAB_LABEL_LINE)
              .textAlign(TextAlign.Center)
              .fontColor(this.launcherIndex() === index ? DARK.accentInk : DARK.textSecondary)
              .maxLines(1)
          }
          .layoutWeight(1)
          .height(48)
          .justifyContent(FlexAlign.Center)
          .accessibilityText(item.label)
          .onClick(() => {
            if (!this.tapAllowed(`tab:${index}`)) return;
            this.launch(index);
          })
        }, (item: LauncherDef) => item.label)

      }
      .id('tour_capsule')
      .width('100%')
      .height(BAR_HEIGHT)
      .padding({ left: SPACE.xs, right: SPACE.xs })
      .borderRadius(BAR_HEIGHT / 2)
      // ★ v0.54.0：底部胶囊要**液态玻璃**（用户 2026-11-10 20:00）。
      //   底色与磨砂仍走 `theme/glass.ets`（`GLASS_FILL` + `glassBlur('capsule')`），
      //   「液」的那层光是 `glassSheen('capsule')` 的上下渐变：顶部 16% 白 → 42% 处 5% → 底部 0。
      //   描边同步提到 18% 白（`glassBorderColor('capsule')`），原来 6% 在黑底上等于没有边。
      .border({ width: 1, color: glassBorderColor('capsule') })
      .backgroundColor(glassFill())
      .backgroundBlurStyle(this.capsuleBlur())
      .linearGradient(glassSheen('capsule'))
    }
    .width('100%')
    .padding({ left: SPACE.pageH, right: SPACE.pageH })
    .margin({ bottom: this.capsuleBottom() })
  }

  /** 印相/前期**内联面板**：占下半屏、自己滚，右下留 88 避胶囊；无蒙层、无抽屉圆角。 */
  /** 导出页（F5）：沿用 ExportPanel，只换外壳（顶栏三圆钮 + 底部胶囊）。 */
  @Builder
  exportView() {
    Scroll() {
      Column() {
        ExportPanel({ vm: this.vm })
      }
      .width('100%')
      .padding({ bottom: SCROLL_BOTTOM_PAD + safeBottomInset() })
    }
    .scrollBar(BarState.Off)
    // 审核第 2 条：导出面板滚到顶/底要有回弹。
    .edgeEffect(EdgeEffect.Spring)
    .layoutWeight(1)
    .align(Alignment.Top)
  }

  /**
   * 全屏层：纯黑 #000000（不是 bgBase）+ 整幅 Contain 居中，盖住标题栏/读数/面板/底栏。
   *
   * 手势：双指捏合缩放（1–5×，以两指中心为锚点）、双击 1×/2.5× 切换（以点击位置为锚点）、
   * 放大后单指拖动平移（越界 24vp 橡皮筋，松手 200ms 回弹）。
   * 手势挂在最外层 Stack（固定占满，手势区域稳定）；平移挂在外层 Column、缩放挂在 Image：
   * 两个变换在不同节点上，平移量按 vp 直接生效、不会被缩放放大，锚点公式才是 vp 的线性插值。
   */
  @Builder
  fullscreenLayer() {
    Stack({ alignContent: Alignment.Top }) {
      Column() {
        if (this.fullPixmap !== null) {
          Image(this.fullPixmap as image.PixelMap)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Contain)
            .interpolation(ImageInterpolation.High)
            .scale({ x: this.zoom, y: this.zoom })
        }
      }
      .width('100%')
      .height('100%')
      .translate({ x: this.offsetX, y: this.offsetY })

      if (this.hintVisible) {
        Text('点按退出')
          .fontSize(TYPE.microSize)
          .fontColor(DARK.overlayTextDim)
          .padding({ left: 12, right: 12, top: 6, bottom: 6 })
          .backgroundColor(DARK.overlay)
          .borderRadius(4)
          .margin({ top: SPACE.l })
          .transition(TransitionEffect.OPACITY.animation({ duration: 250, curve: pageCurve() }))
      }

      // 无障碍替代路径（WCAG 2.2 Dragging Movements / 设计文档 §12）：
      // 32vp 圆钮在 1× / 2.5× 之间切换，不能做手势的用户也能放大。
      Text(this.isZoomed() ? '1×' : '2.5×')
        .fontSize(TYPE.microSize)
        .fontColor(DARK.overlayTextDim)
        .fontFamily(FONT_TABULAR)
        .textAlign(TextAlign.Center)
        .width(FS_BUTTON)
        .height(FS_BUTTON)
        .borderRadius(FS_BUTTON / 2)
        .backgroundColor(DARK.overlay)
        .border({ width: RADIUS.hairline, color: DARK.overlayTextDim })
        .accessibilityText(this.isZoomed() ? '缩小到原始大小' : '放大到 2.5 倍')
        .position({
          x: Math.max(0, this.stageW - FS_BUTTON - SPACE.l),
          y: Math.max(0, this.stageH - FS_BUTTON - SPACE.l)
        })
        .onClick((event: ClickEvent) => {
          // 不能穿透成全屏单击退出（先压 click，再切倍率）。
          this.suppressTap();
          this.toggleZoom();
        })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(DARK.stage)
    // 全屏层也是「全屏页面级」切换：不能单帧冒出/消失。纯淡入淡出 + 字面量时长（≥200ms）。
    // v0.59.21：`pageMotionDuration()`（手机上 220）→ 字面量 300，见 FS_FADE_MS 注释。
    .transition(TransitionEffect.OPACITY.animation({ duration: FS_FADE_MS, curve: pageCurve() }))
    .accessibilityText('全屏查看，双指缩放，双击放大，单击退出')
    .onAreaChange((_old: Area, now: Area) => {
      const w = Number(now.width);
      const h = Number(now.height);
      if (Number.isFinite(w) && w > 0) this.stageW = w;
      if (Number.isFinite(h) && h > 0) this.stageH = h;
    })
    .gesture(
      GestureGroup(GestureMode.Exclusive,
        TapGesture({ count: 2 })
          .onAction((event: GestureEvent) => {
            this.onDoubleTap(event);
          }),
        PinchGesture({ fingers: 2 })
          .onActionStart(() => {
            this.onPinchStart();
          })
          .onActionUpdate((event: GestureEvent) => {
            this.onPinchUpdate(event);
          })
          .onActionEnd(() => {
            this.onPinchEnd();
          })
          .onActionCancel(() => {
            this.onPinchEnd();
          }),
        PanGesture({ fingers: 1, distance: 5 })
          .onActionStart(() => {
            this.onPanStart();
          })
          .onActionUpdate((event: GestureEvent) => {
            this.onPanUpdate(event);
          })
          .onActionEnd(() => {
            this.onPanEnd();
          })
          .onActionCancel(() => {
            this.onPanEnd();
          })
      )
    )
    .onClick(() => {
      this.onFullscreenTap();
    })
  }

  // 页面级转场：纯淡入淡出（审核禁位移切换），时长/曲线只在 components/motion.ets 一处。
  pageTransition() {
    // v0.46.2：转场实测日志（AGENTS §1.4 验收口径）。
    PageTransitionEnter({ duration: 320, curve: pageCurve() }).opacity(0)
      .onEnter((type: RouteType, progress: number) => {
        if (progress <= 0) console.info(`[MOTION] enter S2Editor start t=${Date.now()}`);
        if (progress >= 1) console.info(`[MOTION] enter S2Editor end t=${Date.now()}`);
      });
    PageTransitionExit({ duration: 320, curve: pageCurve() }).opacity(0);
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column() {
        this.topBar()

        // ★ v0.34.7 FR-102（P0-B）：内容区（照片 + 状态行 + 参数 chip + 滑杆 + 胶片/边框/相纸卡片行
        //   + 分屏缩略图行）整体包进这个 Stack，显影锁是它的**最后一个**子节点
        //   → 结构上盖住全部可点入口。顶栏（返回仍在）与底部胶囊在这一层之外，所以
        //   「除返回与胶囊外都不能动」是结构保证，不靠 20 个入口各自记得判一次。
        Stack({ alignContent: Alignment.Bottom }) {
          Column() {
            // 上半：照片 + 信息行 + 状态行，吃掉所有剩余高度。
            Column() {
              this.photoStage()
            }
            .width('100%')
            .layoutWeight(1)
        .onAreaChange((_o: Area, now: Area) => {
          const h = Number(now.height);
          if (Number.isFinite(h) && h > 0) this.colH = h;
        })
        // ★ 用户 2026-11-04 21:21：照片要**居中**（上面那条「贴底」被否掉了）。
        //   卡片行高度已统一撑满 deckTotal，操作区不再忽高忽低，居中才不会显得偏。
        .justifyContent(FlexAlign.Center)
        // 兜底裁切：任何情况下都不许子节点溢出到下方操作区（溢出会盖住「曝光」行）。
        .clip(true)

        // 下半：固定高度操作区（DECK_HEIGHT）。参数怎么变都不挤压照片。
        Column() {
          // ★ 用户 2026-11-04 21:47：状态行（正在重建负片 · 46% / REBUILD 2.3 s）
          //   从照片下方搬到参数区最上面，五个页签都一样——照片到参数之间不再空一截。
          // v0.45.0 / FR-128：材料页的子切换搬进 deckParams() 的「类别行」槽位，
          // 状态小字并入标题行右侧——四个页签从此同一个参数区结构 / 同一个总高。
          this.deckParams()
          this.deckChips()
        }
        .width('100%')
        // v0.46.0 / FR-138：常规 202vp；曲线展开时 502vp（多出 300），照片区相应缩短，
        // 曲线面板因此从参数区**向上**长出，胶囊与底行完全不动。
        .height(this.deckOuterHeight())
        // 胶囊的占位**不放在这里**：放在操作区里会让卡片行与胶囊之间空出一条
        // 和胶囊一样高的黑带（用户 2026-11-04 21:37 第四次反馈）。改到外层 Column 的
        // padding-bottom，卡片就贴着胶囊上沿。
        .padding({ top: 6 })
        .clip(false)
        // 底色 + 层级：照片区的最后一行（状态行）万一算高了 20vp，也只会被操作区盖住，
        // 而不是把红字画到「曝光」上（2026-11-04 反复出现的观感 bug）。
        .backgroundColor(DARK.bgBase)
        .zIndex(2)
          }
          .width('100%')
          .height('100%')

          // FR-102：显影期**唯一**的一层内容锁（返回与胶囊在层外，仍可点）。
          if (this.renderingLocked()) {
            this.renderingLock()
          }
        }
        .width('100%')
        .layoutWeight(1)
      }
      .width('100%')
      .height('100%')
      // 底部让出胶囊条（高度 + 下边距 + 手势条），卡片行紧贴胶囊上沿。
      .padding({ bottom: BAR_HEIGHT + this.capsuleBottom() })

      // 导出下拉钉在右上角：根 Stack 是 Bottom 对齐（胶囊要在底部），
      // 所以下拉自己包一层满屏容器把它推到 TopEnd。
      if (this.exportMenu) {
        // 遮罩与菜单必须是**兄弟**：之前把 onClick(关闭) 挂在包着菜单的 Column 上，
        // 点「保存」时父节点也会收到 click → 菜单先关、SaveButton 的回调被吞，表现为"点保存没反应"。
        Stack() {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor(Color.Transparent)
            .hitTestBehavior(HitTestMode.Block)
            .onClick(() => { this.exportMenu = false; })
          Column() {
            this.exportDrop()
          }
          .width('100%')
          .height('100%')
          .alignItems(HorizontalAlign.End)
          .justifyContent(FlexAlign.Start)
        }
        .width('100%')
        .height('100%')
      }

      this.capsuleBar()

      if (this.fullscreen) {
        this.fullscreenLayer()
      }

      if (this.exporting) {
        this.exportOverlay()
      }

      // 背印设置面板（§2）：盖在胶囊/导出层之上、渲染锁之下的半屏浮层。
      if (this.imprintOpen) {
        this.imprintLayer()
      }

      // v0.46.0：曲线 / 裁切都不再有弹层——曲线从参数区向上展开，裁切手柄直接压在照片上。

      // 材料详情（胶片/边框/相纸卡片右上角「!」）：与背印面板同层、同在渲染锁之下。
      if (this.materialOpen) {
        this.materialLayer()
      }

      // v0.48.0 / C1-c：配方库与材料详情同层；套用走 VM 一次重建。
      if (this.presetOpen) {
        this.presetLayer()
      }

      // 新手教程：最后挂，盖住所有页内层；遮罩不吃触摸，气泡按钮自己响应。
      if (this.tourOn) {
        TourOverlay({
          screen: new TourScreen(this.tourW, this.tourH, topInset(), safeBottomInset()),
          startIndex: tourFlow.indexFor('editor'),
          page: 'editor',
          photoRect: this.tourPhotoRect,
          onStepChange: (index: number) => {
            console.info(`[TOUR] editor step ${index + 1}`);
            this.syncTourTab(index);
          },
          onLeavePage: () => {
            this.tourOn = false;
            // 教程跨页：导出之后下一步是「市场 › 配置」。编辑器退栈前置位，
            // MainPage.onPageShow 读到后切到市场页签（市场页再切「胶片」并高亮配置钮）。
            if (tourFlow.current === firstStepOfPage('market')) {
              AppStorage.setOrCreate<boolean>('tourGoMarket', true);
              this.leaveEditor();
            }
          },
          onFinish: (completed: boolean) => {
            setTourSeen(prefsTourStore(getContext(this) as common.UIAbilityContext), true);
            tourFlow.stop();
            this.tourOn = false;
          }
        })
      }

      // ★ v0.34.7 FR-102：显影锁**已经**回到内容区整层（见上面的 Stack + renderingLock()）。
      //   区别在于它不再是「整页最后一个子节点」：胶囊与顶栏返回都在它之外，
      //   而且死锁的三道兜底（8 s 看门狗 / beginRender-endRender 成对 / catch→markFailed）已就位。
    }
    .width('100%')
    .height('100%')
    .backgroundColor(DARK.bgBase)
    // v0.59.28：整页淡入（见 aboutToAppear 的兜底说明）。默认 1，仅进入时由 0 动画到 1。
    .opacity(this.enterFade)
    // 参数说明弹框：全页只挂一次，PrintSlider 的「!」与 switchRow 的「!」共用（v0.30.5）。
    .bindSheet(this.helpOpen, this.helpSheet(), {
      height: SheetSize.FIT_CONTENT,
      dragBar: false,
      // 系统自带的 ✕ 会压到标题行右侧的「知道了」，关掉它，关法只有「知道了」/下滑。
      showClose: false,
      backgroundColor: DARK.bgSurface,
      onDisappear: () => {
        this.helpOpen = false;
      }
    })
  }

  // -------------------------------------------------------------------------
  // 下方操作区：chip 行随 tab 换，参数区随 chip 换
  // -------------------------------------------------------------------------

  private deckLabels(): string[] {
    // v0.42.0：4 个 tab。材料 / 调色都是页内自带切换行，没有通用 chip。
    if (this.activeTab === 0 || this.activeTab === 3) return [];
    if (this.activeTab === 1) {
      // v0.45.0 / FR-130：下排只列「当前类别」下的参数 chip。
      // 13 个 key（10 滑杆 + 3 开关）全部分配到 6 个类别，见 model/printParams.ets。
      return printChipsOf(this.printCat).slice();
    }
    // v0.44.5 / FR-126：下排只列「当前类别」下的参数 chip；类别表见 model/shootCategories。
    // G9：光学组在 RAW 源上追加「白平衡 / 色调」两项（动态，不改静态表）。
    return this.shootChipsDynamic();
  }

  // -------------------------------------------------------------------------
  // 胶片行预览（懒渲染）：只渲可见的几张，滑到右边再继续
  // -------------------------------------------------------------------------

  /**
   * 照片身份：项目 id（内置样张用 'builtin'）。
   * 为什么需要：预览的 rev 以前只看源图**尺寸**，两张同尺寸的照片会共用一个 rev，
   * 切换项目时卡片会拿上一个人的成品（v0.29.0 顺手修掉）。
   */
  private previewSourceTag(): string {
    return this.openedProjectId.length > 0 ? this.openedProjectId : 'builtin';
  }

  /**
   * 预览缓存的分组键 = 项目 + 源图尺寸 + 相纸 + 胶片。
   * 三者任一变化才需要整表作废（旧成品已被服务按 rev 淘汰）；**切页签不在其中**。
   */
  private syncPreviewGroup(): void {
    const prepared = this.vm.getPreviewPrepared();
    const size = prepared === null ? '' : `${prepared.width}x${prepared.height}`;
    const key = `${this.previewSourceTag()}|${size}|${this.vm.paper.id}|${this.vm.film.id}`;
    if (key === this.previewGroup) return;
    this.previewGroup = key;
    // 只在真有存量时才换 Map：空表赋值会让 V2 白白重跑一轮卡片刷新。
    if (this.previewPaths.size > 0) this.previewPaths = new Map<string, string>();
    if (this.framePaths.size > 0) this.framePaths = new Map<string, string>();
    if (this.paperPaths.size > 0) this.paperPaths = new Map<string, string>();
  }

  /** 把 `all` 里还没进映射的 id 挑出来（v0.29.0：进页签只补缺件）。 */
  private missingOf(all: string[], paths: Map<string, string>): string[] {
    const out: string[] = [];
    for (let i = 0; i < all.length; i++) {
      if (!paths.has(all[i])) out.push(all[i]);
    }
    return out;
  }

  /** 预览图 src：已渲染用自己的 JPEG，没有就退回厂商封面。 */
  private filmPreviewSrc(film: FilmStock): ResourceStr {
    if (film.id === 'none' && this.vm.sourceThumbPath.length > 0) {
      return `file://${this.vm.sourceThumbPath}`;
    }
    const path = this.previewPaths.get(film.id);
    if (path !== undefined && path.length > 0) return `file://${path}`;
    return $rawfile(`spk/covers/film_${film.id}.png`);
  }

  /** 预览文件失效（被 prune 或没写成功）：丢掉这条记录，退回封面。 */
  private dropPreview(filmId: string): void {
    if (!this.previewPaths.has(filmId)) return;
    const next = new Map<string, string>();
    this.previewPaths.forEach((value: string, key: string) => {
      if (key !== filmId) next.set(key, value);
    });
    this.previewPaths = next;
  }

  /** 边框预览文件失效：丢掉记录，卡片回退素材图。 */
  private dropFramePreview(frameId: string): void {
    if (!this.framePaths.has(frameId)) return;
    const next = new Map<string, string>();
    this.framePaths.forEach((value: string, key: string) => {
      if (key !== frameId) next.set(key, value);
    });
    this.framePaths = next;
  }

  /**
   * 卡片行要显示的材料：顺序与显隐由「市场 › 材料配置」决定（`services/marketConfig.ets`）。
   *
   * ★ 兜底：当前材料即使被用户隐藏，也**必须留在第一张**——
   *   照片的配方里还存着它（`vm.film.id`），如果卡片行里彻底看不到，
   *   用户会以为「当前用的东西不存在」，且再也点不回来。
   *   卡片本身用虚线描边区分「已隐藏」（见 filmCards/frameDeck/paperDeck）。
   */
  private orderedFilms(): FilmStock[] {
    const ids = visibleIds('film');
    const out: FilmStock[] = [];
    for (let i = 0; i < ids.length; i++) {
      const film = findFilm(ids[i]);
      if (film !== null) out.push(film);
    }
    // v0.47：「无」永远排在胶片行最前（市场里被隐藏时不强行插回）。
    for (let i = 0; i < out.length; i++) {
      if (out[i].id === 'none') {
        const none = out.splice(i, 1)[0];
        out.unshift(none);
        break;
      }
    }
    const cur = this.vm.film;
    let has = false;
    for (let i = 0; i < out.length; i++) {
      if (out[i].id === cur.id) has = true;
    }
    if (!has) out.unshift(cur);
    return out;
  }

  /**
   * v0.56.6 / FR-196：胶片品牌筛选条的数据源。
   * 第一项永远是「全部」，其余按 `orderedFilms()` 出现顺序去重。
   * ★ 不硬编码 Kodak/Fujifilm…：厂商名单由 materials 数据决定，市场里加/减胶片自动同步。
   * ★ 「无」（id = 'none'，brand = 'LATENT' 是内部占位）是旁路项而不是厂商，不进品牌列表。
   */
  private filmBrands(): string[] {
    const out: string[] = [FILM_BRAND_ALL];
    const films = this.orderedFilms();
    for (let i = 0; i < films.length; i++) {
      if (films[i].id === 'none') continue;
      const brand = films[i].brand;
      if (brand.length > 0 && out.indexOf(brand) < 0) out.push(brand);
    }
    return out;
  }

  /**
   * v0.56.6 / FR-196：按品牌过滤后的胶片卡片数据。
   * 「全部」= orderedFilms() 原序；某个品牌 = 保持原序过滤。
   * ★ 当前胶片即使不属于所选品牌，也必须**留在第一张**（与 `orderedFilms()` 的兜底同一语义：
   *   照片配方里还存着它，看不到就会被误以为「丢了」）。
   */
  private filmCardData(): FilmStock[] {
    const all = this.orderedFilms();
    if (this.filmBrandFilter === FILM_BRAND_ALL) return all;
    const out: FilmStock[] = [];
    for (let i = 0; i < all.length; i++) {
      if (all[i].brand === this.filmBrandFilter) out.push(all[i]);
    }
    const cur = this.vm.film;
    let has = false;
    for (let i = 0; i < out.length; i++) {
      if (out[i].id === cur.id) has = true;
    }
    if (!has && cur.id !== 'none') out.unshift(cur);
    return out;
  }

  private orderedPapers(): PaperStock[] {
    const ids = visibleIds('paper');
    const out: PaperStock[] = [];
    for (let i = 0; i < ids.length; i++) {
      const paper = findPaper(ids[i]);
      if (paper !== null) out.push(paper);
    }
    const cur = this.vm.paper;
    let has = false;
    for (let i = 0; i < out.length; i++) {
      if (out[i].id === cur.id) has = true;
    }
    if (!has) out.unshift(cur);
    return out;
  }

  private orderedFrames(): FrameFormat[] {
    const ids = visibleIds('frame');
    const out: FrameFormat[] = [];
    const current = this.vm.frame.overscan_format;
    for (let i = 0; i < ids.length; i++) {
      for (let j = 0; j < FRAME_FORMATS.length; j++) {
        if (FRAME_FORMATS[j].id === ids[i]) out.push(FRAME_FORMATS[j]);
      }
    }
    let has = false;
    for (let i = 0; i < out.length; i++) {
      if (out[i].id === current) has = true;
    }
    for (let j = 0; j < FRAME_FORMATS.length; j++) {
      if (FRAME_FORMATS[j].id === current && !has) out.unshift(FRAME_FORMATS[j]);
    }
    return out;
  }

  /** 该材料是否被用户从卡片行里隐藏了（隐藏项仍显示，但描虚线）。 */
  private filmHidden(id: string): boolean {
    return isHidden('film', id);
  }

  private paperHidden(id: string): boolean {
    return isHidden('paper', id);
  }

  private frameHidden(id: string): boolean {
    return isHidden('frame', id);
  }

  /** 边框卡片兑底素材：app/entry/src/main/resources/rawfile/spk/covers/frame_<id>.png（320×400）。 */
  private frameCoverSrc(frameId: string): ResourceStr {
    return $rawfile(`spk/covers/frame_${frameId}.png`);
  }

  /** 边框卡片 src：已渲染用 JPEG，否则返回空串（调用方回退素材图）。 */
  private framePreviewSrc(frameId: string): string {
    const path = this.framePaths.get(frameId);
    return path !== undefined ? path : '';
  }

  /**
   * 边框行预览：同一张照片分别套进每个片门真渲染一张。
   * 用户 2026-11-04 21:44：「直接渲染当前图片吧，如果渲染不出来就直接用白色」
   * ——所以卡片没有成品时画白块，而不是回退到占位素材。
   */
  private ensureFramePreviews(): void {
    if (!liveCardsEnabled()) return;
    const prepared = this.vm.getPreviewPrepared();
    if (prepared === null) return;
    this.syncPreviewGroup();
    // 只渲可见的片门：隐藏的卡片不占队列时间（用户可能把 10 个片门裁到 3 个）。
    // v0.15.1：以前这里拿的是 FRAME_FORMATS 全量，配置被完全无视。
    const all: string[] = this.orderedFrames().map((f: FrameFormat) => f.id);
    // ★ v0.29.0：映射里已有的直接渲染，只把缺的 id 交给服务 —— 切回页签不再全量请求。
    const ids: string[] = this.missingOf(all, this.framePaths);
    if (ids.length === 0) return;
    const context = getContext(this) as common.UIAbilityContext;
    const logPath = this.vm.logPath.length > 0 ? this.vm.logPath : `${context.filesDir}/latent.log`;
    filmPreviewService.setSource(prepared, this.vm.paper.id, logPath, context.filesDir,
      this.vm.film.id, 'frame', this.previewSourceTag(), this.vm.frame.overscan_pair);
    filmPreviewService.ensure(ids, (id: string, path: string) => {
      const next = new Map<string, string>();
      this.framePaths.forEach((value: string, key: string) => {
        next.set(key, value);
      });
      next.set(id, path);
      this.framePaths = next;
      this.frameTick++;
    });
  }

  /**
   * 相纸行预览：同一张照片 × 当前胶片，分别印在每种相纸上。
   * 相纸只有 3–7 种，一次全渲；黑白/彩色交叉的组合引擎渲不出来，卡片退回素材图。
   */
  private ensurePaperPreviews(): void {
    if (!liveCardsEnabled()) return;
    const prepared = this.vm.getPreviewPrepared();
    if (prepared === null) return;
    this.syncPreviewGroup();
    const all: string[] = [];
    const papers = this.orderedPapers();
    for (let i = 0; i < papers.length; i++) {
      if (papers[i].available) all.push(papers[i].id);
    }
    // ★ v0.29.0：同上，只补缺件（已渲好的相纸卡片切回来直接复用映射）。
    const ids: string[] = this.missingOf(all, this.paperPaths);
    if (ids.length === 0) return;
    const context = getContext(this) as common.UIAbilityContext;
    const logPath = this.vm.logPath.length > 0 ? this.vm.logPath : `${context.filesDir}/latent.log`;
    filmPreviewService.setSource(prepared, this.vm.paper.id, logPath, context.filesDir,
      this.vm.film.id, 'paper', this.previewSourceTag());
    filmPreviewService.ensure(ids, (id: string, path: string) => {
      const next = new Map<string, string>();
      this.paperPaths.forEach((value: string, key: string) => {
        next.set(key, value);
      });
      next.set(id, path);
      this.paperPaths = next;
      this.frameTick++;
    });
  }

  /** 相纸卡片 src：有真实预览用它，否则退回素材图。 */
  private paperPreviewSrc(paper: PaperStock): ResourceStr {
    const path = this.paperPaths.get(paper.id);
    if (path !== undefined && path.length > 0) return `file://${path}`;
    return $rawfile(`spk/covers/paper_${paper.id}.png`);
  }

  /** 相纸预览文件失效：丢掉记录，退回素材图。 */
  private dropPaperPreview(paperId: string): void {
    if (!this.paperPaths.has(paperId)) return;
    const next = new Map<string, string>();
    this.paperPaths.forEach((value: string, key: string) => {
      if (key !== paperId) next.set(key, value);
    });
    this.paperPaths = next;
  }

  /** 把当前照片交给预览服务。同一张图/同一个相纸重复调用是空操作。 */
  private attachFilmPreview(): void {
    // 开关关掉时不入队：否则设置里关了「实时预览」，编辑器还在抢引擎渲卡片。
    if (!liveCardsEnabled()) return;
    const prepared = this.vm.getPreviewPrepared();
    if (prepared === null) return;
    const context = getContext(this) as common.UIAbilityContext;
    const logPath = this.vm.logPath.length > 0 ? this.vm.logPath : `${context.filesDir}/latent.log`;
    this.syncPreviewGroup();
    filmPreviewService.setSource(prepared, this.vm.paper.id, logPath, context.filesDir,
      '', 'film', this.previewSourceTag());
    if (this.activeTab === 0) this.armFilmPreview();
  }

  /**
   * 进胶片行后延迟 1.5 s 再开跑：先让主图出片，预览不能抢在首帧前面。
   * 已经跑过（previewArmed）就直接按当前可见区间补一轮，不再等。
   */
  private armFilmPreview(): void {
    // ★ v0.29.0：`previewPaths` 里已经有成品（刚从这个页签切走又切回来）时不值得再等 1.5 s
    // ——那个延迟是为了「让主图先出首帧」，缓存命中时根本不会有渲染来抢引擎。
    if (this.previewArmed || this.previewPaths.size > 0) {
      this.previewArmed = true;
      if (this.activeTab === 0 && this.materialSub === 0) {
        this.refreshFilmPreview(this.previewFirst, this.previewLast);
      }
      return;
    }
    if (this.previewTimer >= 0) return;
    // v0.54.1：闸门从「进页 1.5 s」改成「首帧出来后 1.5 s」。原来固定等 1.5 s 是拿时间赌
    // 「主图已经出帧」，冷开 24 MP 时主图还在渲就把引擎抢走了；反过来小图 300 ms 就出帧的
    // 情况又白等 1.2 s。`kickFilmPreview()` 在首帧发布时（@Monitor 的 frameVersion）提前放行。
    this.previewTimer = setTimeout(() => {
      this.previewTimer = -1;
      if (this.activeTab !== 0 || this.materialSub !== 0) return;
      this.previewArmed = true;
      this.refreshFilmPreview(this.previewFirst, this.previewLast);
    }, 1500);
  }

  /** 首帧出来了就别再空等：把胶片卡预览的闸门提前放行（`armFilmPreview` 的兜底计时器一并取消）。 */
  private kickFilmPreview(): void {
    if (this.previewArmed || this.previewTimer < 0) return;
    if (!this.frameReady()) return;
    clearTimeout(this.previewTimer);
    this.previewTimer = -1;
    if (this.activeTab !== 0 || this.materialSub !== 0) return;
    this.previewArmed = true;
    this.refreshFilmPreview(this.previewFirst, this.previewLast);
  }

  /** 离开胶片行/退到后台：停计时器，并取消尚未开始的预览任务。 */
  private disarmFilmPreview(dispose: boolean = false): void {
    if (this.previewTimer >= 0) {
      clearTimeout(this.previewTimer);
      this.previewTimer = -1;
    }
    this.previewArmed = false;
    if (dispose) {
      filmPreviewService.dispose();
    } else {
      filmPreviewService.cancelAll();
    }
  }

  /** 可见区间（前后各预取 1 个）→ 预览队列；不可选的胶片不渲染。 */
  private refreshFilmPreview(first: number, last: number): void {
    if (!this.previewArmed || this.activeTab !== 0 || this.materialSub !== 0) return;
    if (!liveCardsEnabled()) return;
    // v0.56.6 / FR-196：与 filmCards() 渲染的数据同源（下标必须对得上，否则预取错卡）。
    const films = this.filmCardData();
    const from = Math.max(0, first - 1);
    const to = Math.min(films.length - 1, last + 1);
    const ids: string[] = [];
    for (let i = from; i <= to; i++) {
      // 「无」没有胶片成像可预览，卡片直接复用项目源图缩略图。
      if (films[i].available && films[i].id !== 'none') ids.push(films[i].id);
    }
    if (ids.length === 0) return;
    // ★ v0.29.0 缓存命中提前返回：可见区间全都已在映射里 = 切回页签的常态，
    // 此时连 ensure 都不调（服务侧也就不会写 `ensure n=…` / 更不会有 `elapsed_ms=` 行）。
    if (this.missingOf(ids, this.previewPaths).length === 0) return;
    filmPreviewService.ensure(ids, (id: string, path: string) => {
      const next = new Map<string, string>();
      this.previewPaths.forEach((value: string, key: string) => {
        next.set(key, value);
      });
      next.set(id, path);
      this.previewPaths = next;
    });
  }

  private onFilmsScroll(first: number, last: number): void {
    this.previewFirst = first;
    this.previewLast = last;
    this.refreshFilmPreview(first, last);
  }

  private paperLabels(): string[] {
    const out: string[] = [];
    for (let i = 0; i < ALL_PAPERS.length; i++) {
      out.push(ALL_PAPERS[i].name);
    }
    return out;
  }

  private chipSelected(label: string): boolean {
    if (this.activeTab === 0) return this.vm.film.name === label;
    return this.deckChip === chipKeyOf(label);
  }

  private pickChip(label: string): void {
    if (this.activeTab === 0) {
      const open = openFilms();
      for (let i = 0; i < open.length; i++) {
        if (open[i].name === label) {
          this.vm.switchFilm(open[i].id);
          return;
        }
      }
      return;
    }
    // v0.59.35：无胶片下耦合 / 耦合量 / 画幅在引擎里整段旁路，和颗粒/光晕一样锁掉。
    if (this.activeTab === 2 && this.shootChipLocked(chipKeyOf(label))) {
      promptAction.showToast({ message: '需要选择胶片' });
      return;
    }
    this.deckChip = chipKeyOf(label);
    // v0.46.0：换参数即收回曲线内联面板（FR-138）。
    this.curveInline = false;
    if (this.deckChip === CHIP_CROP) {
      // v0.45.0 / FR-129：裁切是独立类别；进入即复位提案（满幅 + 原始比例）。
      this.resetPendingCrop();
    } else if (this.deckChip === CHIP_PERSPECTIVE) {
      // v0.56.0 / A2：透视是独立类别；进入即把提案对齐到已生效的 quad。
      this.resetPendingKeystone();
    }
  }

  private pickPaper(label: string): void {
    for (let i = 0; i < ALL_PAPERS.length; i++) {
      if (ALL_PAPERS[i].name === label) {
        this.vm.switchPaper(ALL_PAPERS[i].id);
        return;
      }
    }
  }

  /**
   * v0.30.5：参数名右侧的「!」→ 半屏说明弹框。
   * ★ 宁缺勿错：editorGuide 里查不到文案的参数**不显示问号**，也不占位。
   * ★ 文案不在页面里：`findGuideEntry` 直读 model/editorGuide，与「界面说明」页永远同一段话。
   */
  private hasHelp(label: string): boolean {
    return findGuideEntryByKey(label) !== null || findGuideEntry(label) !== null;
  }

  private openHelp(label: string): void {
    const byKey = findGuideEntryByKey(label);
    const entry = byKey !== null ? byKey : findGuideEntry(label);
    if (entry === null) {
      return;
    }
    this.helpEntry = entry;
    this.helpOpen = true;
  }

  /** 与 PrintSlider.helpBadge 同形：15vp 圆 + responseRegion 撑到 29×29 热区（不占布局高度）。 */
  @Builder
  helpBadge(label: string) {
    Column() {
      Text('!')
        .fontFamily(FONT_FAMILY)
        // 审核第 1 条：有语义的图标 ≥12vp（原 10vp）。圆仍是 15vp：标签行只有 16/20vp 高，
        // 撑大圆会把滑杆往下推（见 PrintSlider.helpBadge 的注释），12vp 字形正好装得下。
        .fontSize(12)
        .fontColor(DARK.textTertiary)
    }
    .width(15)
    .height(15)
    .borderRadius(8)
    .backgroundColor(DARK.wash)
    .justifyContent(FlexAlign.Center)
    .responseRegion({ x: -7, y: -7, width: 29, height: 29 })
    .accessibilityText(`参数说明：${label}`)
    .onClick(() => {
      if (!this.tapAllowed(`help:${label}`)) return;
      this.openHelp(label);
    })
  }

  @Builder
  helpSheet() {
    ParamHelpSheet({
      entry: this.helpEntry,
      onClose: () => {
        this.helpOpen = false;
      }
    })
  }

  /**
   * 材料卡片右上角「!」（v0.33.0，用户：「给编辑界面的胶片、边框、相纸里面的具体的胶片图片
   * 加个感叹号放到图片里面的右上角，然后点击可以弹框展示市场里面胶片里面的内容那种」）。
   *
   * 形状跟着参数区的 helpBadge 走：同一个 `'!'` 字形、同一个 `'!'` 字符——参数名的「!」和材料卡的
   * 「!」必须是同一套控件语言，不然就成了两种东西。
   * 尺寸：直径 18vp、字形 12vp（参数区那颗是 15vp/12vp，因为标签行只有 16/20vp 高；材料卡图片有
   * 60+vp，可以大一号）。
   *
   * 叠法：`position({ right: BADGE_INSET, top: BADGE_INSET })` 绝对定位在图片的 Stack 里，
   * **不参与 Column 的布局** → 卡片宽度（胶片 FILM_CARD_W=100、边框/相纸按 deckTotal 算）一个 vp 都不变。
   * 热区：18vp 圆，responseRegion 各向外挑 13 → 44×44（v0.47.2 按 项目约定 §1.2 恢复 ≥44）。
   * 视觉圆不动，只是点击面积变大；卡片行高 60vp 上下，热区上下会盖住一部分相邻卡片的同列区域，
   * 但徽标固定在每张图右上角，重叠的只是「右上角」这一小块，切换卡片点卡片中部仍然有效。
   *
   * 偏移 +8（正偏移 = 圆完全在图片区内），三处卡片图的 Stack 上有 `clip(true)` 兜底。
   *
   * 照片上的徽标 = **固定深色磨砂板**（design/18 §1.3 / §1.4，v0.59.8）：单层
   * `backgroundEffect(glassEffect('acrylic'))`，1vp `acrylicBorderColor()` 收边，
   * 字形 `acrylicGlyph()`（= `DARK.overlayText`，四皮肤压板最差 5.68 —— 「!」是文字，要 ≥4.5）。
   * **禁止**再叠 `backgroundColor`（双层染色 = 0.58.1 的灰泥圆）。
   */
  @Builder
  materialHelpBadge(kind: string, id: string, preview: string, name: string) {
    Column() {
      Text('!')
        .fontFamily(FONT_FAMILY)
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        // 「!」是**文字**（≥4.5）：板是固定的深色，字也必须固定浅色 —— 用 `overlayText`
        // 而不是 `textPrimary`，否则浅色皮肤会变成深墨字压深板（对比度崩掉）。
        // design/18 §1.3 已冻结。
        .fontColor(acrylicGlyph())
    }
    .width(BADGE_SIZE)
    .height(BADGE_SIZE)
    .borderRadius(BADGE_SIZE / 2)
    .justifyContent(FlexAlign.Center)
    // 单层亚克力：backgroundEffect 自带染色，不再写 backgroundColor。
    .backgroundEffect(glassEffect('acrylic'))
    .border({ width: 1, color: acrylicBorderColor(), radius: BADGE_SIZE / 2 })
    .position({ right: BADGE_INSET, top: BADGE_INSET })
    .responseRegion({ x: -13, y: -13, width: 44, height: 44 })
    .accessibilityText(`材料详情：${name}`)
    .onClick(() => {
      if (!this.tapAllowed(`mat:${kind}:${id}`)) return;
      this.openMaterial(kind, id, preview);
    })
  }

  /**
   * v0.58.2：胶片卡片左下角类型徽标（彩色反转 / 彩色负片 / 黑白负片 / 电影负片 / 印片正片 / 无胶片）。
   * 视觉语言与右上角 `materialHelpBadge` 同一套：`bgRaised` 不透明底 + 1vp `lineStrong` 描边 +
   * `textSecondary` 字，不做模糊叠色。纯展示：`HitTestMode.None`，不拦卡片点击。
   * 叠法：与图片等大的透明 Column 用 End/Start 对齐把徽标压在左下角，不参与卡片布局，
   * 卡片宽度与行高一个 vp 都不变。
   */
  @Builder
  filmKindBadge(film: FilmStock) {
    Column() {
      Text(film.id === 'none' ? '无胶片' : film.kindLabel)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontWeight(FontWeight.Medium)
        .fontColor(DARK.textSecondary)
        .backgroundColor(DARK.bgRaised)
        .border({ width: 1, color: DARK.lineStrong })
        .borderRadius(RADIUS.control)
        .padding({ left: SPACE.xs, right: SPACE.xs, top: 1, bottom: 1 })
        .maxLines(1)
    }
    .width(FILM_IMG_W)
    .height(this.cardRowH() - CARD_TEXT_H)
    .padding({ left: BADGE_INSET, bottom: BADGE_INSET })
    .justifyContent(FlexAlign.End)
    .alignItems(HorizontalAlign.Start)
    .hitTestBehavior(HitTestMode.None)
  }

  /**
   * v0.59.28：页内浮层（材料详情 / 背印 / 配方库）开合的**唯一出口**。
   * `.transition(...)` 只有在状态翻转被动画上下文包住时才播（0.59.21 全屏图同一条结论）；
   * 开、关两侧都走这里，否则总有一侧是瞬变。纯透明度，不位移（AGENTS §1.4）。
   */
  private fadeLayer(apply: () => void): void {
    try {
      this.getUIContext().animateTo({ duration: LAYER_FADE_MS, curve: pageCurve() }, () => {
        apply();
      });
    } catch (error) {
      apply();
    }
  }

  private openMaterial(kind: string, id: string, preview: string): void {
    this.materialKind = kind;
    this.materialId = id;
    this.materialPreview = preview;
    this.materialBadgeAt = Date.now();
    this.fadeLayer(() => {
      this.materialOpen = true;
    });
  }

  /**
   * 卡片 onClick 的前置闸：ArkUI 的 click 是从里往外冒泡的，点「!」时外层卡片 Column
   * 也会收到一次 click（→ 换胶片 / 换边框，相当于点了「!」又顺手切了材料）。
   * 所以「!」记一个时间戳，`TAP_GUARD_MS`（300 ms）内的卡片点击一律不认。
   */
  private materialBadgeTapped(): boolean {
    return this.materialBadgeAt > 0 && Date.now() - this.materialBadgeAt < TAP_GUARD_MS;
  }

  /** 胶片预览的裸路径（无 `file://`）：详情大图用；没渲出来时返回空串 → 退回封面素材。 */
  private filmPreviewPath(filmId: string): string {
    const path = this.previewPaths.get(filmId);
    return path === undefined ? '' : path;
  }

  /** 相纸预览的裸路径（同上）。 */
  private paperPreviewPath(paperId: string): string {
    const path = this.paperPaths.get(paperId);
    return path === undefined ? '' : path;
  }

  /** v0.48.2 M10：按稳定英文 key 分派；未知 key 返回 undefined，由调用处跳过。 */
  private printSpecFor(key: string): PrintParamSpec | undefined {
    if (key === CHIP_CM_HIGHLIGHTS) return CONTRAST_SPECS[0];
    if (key === CHIP_CM_SHADOWS) return CONTRAST_SPECS[1];
    if (key === CHIP_CM_CORE) return CONTRAST_SPECS[2];
    // 用 specOf 而不是 CONTRAST_SPECS[3]：新键是后加的，下标会随 CONTRACT_SPECS 顺序漂移。
    if (key === CHIP_CM_SCALE) return specOf('contrast_mask_scale');
    if (key === CHIP_M_FILTER) return PRINT_SPECS[1];
    if (key === CHIP_Y_FILTER) return PRINT_SPECS[2];
    // v0.48.0：滤镜中性值三条（CC），与 M/Y 同族但独立成 chip。
    if (key === CHIP_C_NEUTRAL) return specOf('c_filter_neutral');
    if (key === CHIP_M_NEUTRAL) return specOf('m_filter_neutral');
    if (key === CHIP_Y_NEUTRAL) return specOf('y_filter_neutral');
    if (key === CHIP_PREFLASH) return PRINT_SPECS[3];
    // v0.34.0 的第二组：用 specOf 按 key 取，避免下标漂移。
    if (key === CHIP_GLARE) return specOf('glare_amount');
    if (key === CHIP_SCAN_BLUR) return specOf('scanner_lens_blur');
    if (key === CHIP_EXPOSURE) return PRINT_SPECS[0];
    return undefined;
  }

  /**
   * chip 名 → LGG 组（v0.38.0）。空串 = 这不是 LGG 的 chip，走基础组那十支滑杆。
   * ★ 按 label 反查而不是按下标：chip 行的顺序以后可能再变，靠下标迟早漂移。
   */
  private lggGroupOfChip(chip: string): LggGroup | '' {
    return lggGroupOfLabel(chip);
  }

  /** 这一组是否被改过（chip 文字用 accent 色标出来，否则用户不知道哪组动过）。 */
  private lggGroupActive(group: LggGroup): boolean {
    return !isNeutralLggGroup(this.vm.lgg, group);
  }

  /** 该 chip 是不是「改过的 LGG 组」（基础 chip 一律 false）。 */
  private chipGroupActive(label: string): boolean {
    if (label === CURVE_CHIP_LABEL) {
      // 曲线组：任一通道非中性 → chip 名亮琥珀（与 LGG 组同一种「本组有改动」的提示）。
      for (let i = 0; i < CURVE_CHANNELS.length; i++) {
        if (!isNeutralCurve(curveOf(this.vm.curves, CURVE_CHANNELS[i]))) return true;
      }
      return false;
    }
    if (label === HSL_CHIP_LABEL) return !isNeutralHsl(this.vm.hsl);
    const group = this.lggGroupOfChip(label);
    return group !== '' && this.lggGroupActive(group);
  }

  /** chip 名 → 调色 spec（十个基础 chip 与十个 spec 一一对应，按 label 反查）。 */
  private gradeSpecFor(chip: string): GradeParamSpec {
    for (let i = 0; i < GRADE_SPECS.length; i++) {
      if (GRADE_SPECS[i].label === chip) return GRADE_SPECS[i];
    }
    return GRADE_SPECS[0];
  }

  private shootSpecFor(key: string): ShootParamSpec {
    for (let i = 0; i < SHOOT_SPECS.length; i++) {
      if (SHOOT_SPECS[i].key === key) return SHOOT_SPECS[i];
    }
    return SHOOT_SPECS[0];
  }

  private commitShootSwitch(key: string, on: boolean): void {
    this.vm.setShootDraft(key as ShootKey, on);
    this.vm.commitShoot();
    this.normalizeDeckChip();
  }

  /**
   * 前期 chip 列表是动态的（开关关掉后，它的参数 chip 会消失）。
   * 如果当前选中的 chip 刚好被隐藏，就回到第一个，否则右侧会变成空白「选一项开始调节」。
   */
  private normalizeDeckChip(): void {
    // v0.42.0：材料 / 调色页的 chip 在 deckParams() 内部管理，不用这个通用 chip 行。
    if (this.activeTab === 0 || this.activeTab === 3) {
      return;
    }
    // v0.59.35：旧配方 / 旧会话可能停在无胶片下无效的耦合 / 耦合量 / 画幅上，
    // 挪到当前类别第一颗可用 chip；整类都不可用（没有二级参数）就退回类别名。
    if (this.activeTab === 2 && this.shootChipLocked(this.deckChip)) {
      const usable = this.shootFirstUsableChipOf(this.shootCat);
      this.deckChip = usable.length > 0
        ? chipKeyOf(usable)
        : chipKeyOf(SHOOT_CATEGORY_LABELS[this.shootCat]);
      return;
    }
    const labels: string[] = this.deckLabels();
    for (let i = 0; i < labels.length; i++) {
      if (chipKeyOf(labels[i]) === this.deckChip) {
        return;
      }
    }
    this.deckChip = labels.length > 0 ? chipKeyOf(labels[0]) : '';
  }

  /**
   * 宽容度的开关要顺手补默认收容量：引擎里 `highlight_room`/`shadow_room` 为 0 表示该侧关闭，
   * 只打开 active 画面不会有任何变化（用户会以为功能坏了）。
   */
  private commitSceneLatitude(on: boolean): void {
    if (on) {
      if (this.vm.shootValue('scene_latitude_highlight_room') <= 0) {
        this.vm.setShootDraft('scene_latitude_highlight_room', 1.5);
      }
      if (this.vm.shootValue('scene_latitude_shadow_room') <= 0) {
        this.vm.setShootDraft('scene_latitude_shadow_room', 1.0);
      }
    }
    this.commitShootSwitch('scene_latitude_active', on);
  }

  private exportModes(): string[] {
    // 后两项是 v0.17.0 / FR-15 的数字中间片：不走图库（见 runDIExport），
    // 文案按 PRD 要求写明「线性、无 ICC」。
    return ['分享 · 3400 长边', '原尺寸 · 最多 12 MP', '高像素 · 24 MP',
      `16bit TIFF（${this.diTagging === 'display' ? '显示参考' : '线性'}，无 ICC）`,
      'DNG（线性，16bit）',
      '3D LUT（.cube, 33³）'];
  }

  /** 前三项是 JPG 档位；>=3 是 FR-15 的 DI / LUT 导出。 */
  private diMode(): boolean {
    return this.exportMode >= 3;
  }

  private exportTier(): ExportTier {
    return this.exportMode === 0 ? 'preview' : (this.exportMode === 1 ? 'full' : '24mp');
  }

  private exportLabel(): string {
    return this.exportModes()[this.exportMode];
  }

  /** v0.34.5 / FR-103：点选色彩标签 → 记内存 + 写 `di_tagging`（下次导出/重启都生效）。 */
  private pickDiTagging(mode: DiTagMode): void {
    this.diTagging = mode;
    saveDiTagging(getContext(this) as common.UIAbilityContext, mode);
  }

  /**
   * 保存到图库：**必须在 SaveButton 的点击回调里**建资产 + 开 fd（临时授权只覆盖那一小段时间），
   * 之后再跑几秒到十几秒的渲染。顺序反了就拿不到授权、最后什么都没存（用户 21:18 反馈的现象）。
   */
  private async runExportMode(): Promise<void> {
    // FR-15 的两项不是图库导出：没有 SaveButton 的临时授权，也没有 fd。
    if (this.diMode()) {
      await this.runDIExport();
      return;
    }
    // 重入保护：双击 / 两指同时点 SaveButton 时，第二次点击会再建一个图库资产，
    // 而 VM 的 exportJpeg 会因 `running` 直接返回 → 相册多一条 0 字节空图、多占一个 fd。
    // 更糟的是第二次的 finally 会把 exporting 置 false，让第一次的遮罩中途消失。
    if (this.exporting || this.vm.exportState === 'running') return;
    if (this.vm.isExportJobBusy()) {
      promptAction.showToast({ message: '上一次导出正在收尾，请稍候' });
      return;
    }
    this.exporting = true;   // 抢在 await 之前占坑：否则双击时两次调用都能通过守卫
    this.exportCanceledByUser = false;
    const tier = this.exportTier();
    const context = getContext(this) as common.UIAbilityContext;
    const logPath = this.vm.logPath.length > 0 ? this.vm.logPath : `${context.filesDir}/latent.log`;
    this.exportMenu = false;
    // 此刻正处在 SaveButton 带来的临时授权窗口里，是唯一能删掉「上次失败留下的空条目」的时机。
    // 放在渲染之前：一次授权窗口里先把旧账清掉，再建新资产。
    await cleanupPendingAssets(context, logPath).catch(() => {});
    // cleanup 也是一次 await：这个窗口里的取消不能被吞掉。
    if (this.exportCanceledByUser) return;
    const run = this.beginExportClock();
    try {
      const gallery: GalleryTarget | null = await reserveGalleryAsset(
        context, galleryAssetTitle(this.vm.film.id), logPath);
      if (gallery === null) {
        promptAction.showToast({ message: '图库不可用，保存时由你选择位置' });
      }
      // v0.56.6：`reserveGalleryAsset` 是一次 await —— 用户可能在这个窗口里按「取消」。
      // 那时 VM 还没进 running，`cancelExport()` 是空操作，所以必须在这里自己收口：
      // 关掉刚 reserve 的 fd、直接返回，别让导出在没有遮罩的情况下继续跑。
      if (this.exportCanceledByUser) {
        if (gallery !== null) await abandonGalleryAsset(context, gallery, logPath);
        return;
      }
      await this.vm.exportJpeg(tier, gallery);
      if (this.vm.exportState === 'done') {
        // 图库授权没拿到时必须说清楚「位置是你选的」，否则用户不知道文件去哪了。
        const inGallery: boolean = this.vm.exportVia === 'gallery';
        promptAction.showToast({
          message: inGallery ? `已保存到相册 · ${this.vm.exportName}` : `已由你选择位置保存 · ${this.vm.exportName}`
        });
      } else if (this.vm.exportState === 'canceled') {
        // v0.56.6：用户在遮罩上按「取消」已经收层静默返回；「已取消保存」只属于系统 picker 取消。
        if (!this.exportCanceledByUser) promptAction.showToast({ message: '已取消保存' });
      } else if (this.vm.exportState === 'failed') {
        promptAction.showToast({ message: `导出失败：${this.vm.exportError}` });
      }
    } finally {
      this.endExportClock(run);
    }
  }

  /**
   * FR-15：导出 16bit TIFF / 3D LUT。
   *
   * **不走图库**：相册会把它们当普通图片去缩略，而 DI 是给调色软件吃的对数码文件、
   * `.cube` 根本不是图。两者都先落应用内 staging，再调官方保存选择器由用户选位置；
   * 取消就什么都不留。所以这个入口不需要 `SaveButton` 的一次性授权（那是图库专用的）。
   */
  private async runDIExport(): Promise<void> {
    // 与 JPG 路径同一条重入保护（v0.32.0 加上 VM 侧的 running 状态：
    // 页面重建后 this.exporting 会归 false，而 VM 的导出任务可能还在跑）。
    if (this.exporting || this.vm.exportState === 'running') return;
    if (this.vm.isExportJobBusy()) {
      promptAction.showToast({ message: '上一次导出正在收尾，请稍候' });
      return;
    }
    this.exporting = true;   // 抢在 await 之前占坑，与 JPG 路径同一条重入保护
    this.exportCanceledByUser = false;
    const context = getContext(this) as common.UIAbilityContext;
    const logPath = this.vm.logPath.length > 0 ? this.vm.logPath : `${context.filesDir}/latent.log`;
    this.exportMenu = false;
    const run = this.beginExportClock();
    try {
      if (this.exportMode === 3) {
        await this.vm.exportDI();
      } else if (this.exportMode === 4) {
        // G7：线性 DNG（Cineon 解码回线性光，未压缩 16bit LinearRaw）。
        await this.vm.exportDNG();
      } else {
        await this.vm.exportLUT();
      }
      if (this.vm.exportState === 'done') {
        // 图库成功 → 相册；图库失败 → 用户在 picker 里选的位置。
        if (this.exportMode === 3) {
          promptAction.showToast({
            message: this.vm.exportVia === 'gallery'
              ? `已保存到相册 · ${this.vm.exportName}`
              : `已由你选择位置保存 · ${this.vm.exportName}`
          });
        } else {
          promptAction.showToast({ message: `已由你选择位置保存 · ${this.vm.exportName}` });
        }
        LogService.append(logPath, 'export',
          `DI/LUT saved mode=${this.exportMode} via=${this.vm.exportVia} ` +
          `path=${this.vm.exportPath.length > 0 ? this.vm.exportPath : '-'} ` +
          `uri=${this.vm.shareUri.length > 0 ? this.vm.shareUri : '-'}`);
      } else if (this.vm.exportState === 'canceled') {
        // v0.56.6：用户按「取消」已收层静默返回；「已取消保存」只属于系统 picker 取消。
        if (!this.exportCanceledByUser) promptAction.showToast({ message: '已取消保存' });
      } else if (this.vm.exportState === 'failed') {
        promptAction.showToast({ message: `导出失败：${this.vm.exportError}` });
      }
    } finally {
      this.endExportClock(run);
    }
  }

  private beginExportClock(): number {
    const run = ++this.exportRunId;
    this.exporting = true;
    this.exportElapsed = 0;
    if (this.exportTimer >= 0) clearInterval(this.exportTimer);
    this.exportTimer = setInterval(() => { this.exportElapsed = this.exportElapsed + 1; }, 1000);
    return run;
  }

  private endExportClock(run: number = 0): void {
    if (run !== 0 && run !== this.exportRunId) return;
    if (this.exportTimer >= 0) { clearInterval(this.exportTimer); this.exportTimer = -1; }
    this.exporting = false;
  }

  /**
   * v0.56.6：导出遮罩上的「取消」。即刻收遮罩；在途任务由 `exportSeq` 守卫作废，
   * 落盘链在「进相册/picker 之前」查到取消后删 staging、不再弹系统保存选择器
   * （见 exportService 各 `isCanceled` 检查点与 EditorVM#cancelExport 注释）。
   */
  private cancelExportNow(): void {
    if (!this.exporting) return;
    this.exportCanceledByUser = true;
    this.vm.cancelExport();
    const run = this.exportRunId;
    this.endExportClock(run);
    this.exportRunId++;   // 作废这一轮 run：旧 run 的 finally 不得再收新导出的遮罩
  }

  /** 胶片卡片行（tab0）：占满整个底部操作区，卡片垂直居中，保证与其它 tab 等总高。 */
  @Builder
  filmCards() {
    List({ space: SPACE.s }) {
      ForEach(this.filmCardData(), (film: FilmStock) => {
        ListItem() {
          Column({ space: 4 }) {
            // 优先用「当前照片 × 这支胶片」的真实渲染缩略图，未就绪时退回封面。
            // 用户 2026-11-05：卡片太窄 → 图 54→96、卡 58→100（96–110 区间取中），高度仍由 deckTotal 决定。
            // v0.33.0：图外面套一层 TopEnd 的 Stack，用来叠右上角那颗「!」；
            // v0.58.2：左下角再叠一枚胶片类型徽标（与右上「!」同一套不透明主题面）。
            // 用 position/等大透明层定位所以不占布局，卡片宽度仍是 FILM_CARD_W = 100，不会被挤变形。
            Stack({ alignContent: Alignment.TopEnd }) {
              Image(this.filmPreviewSrc(film))
                .width(FILM_IMG_W)
                .height(this.cardRowH() - CARD_TEXT_H)
                .objectFit(ImageFit.Cover)
                .borderRadius(RADIUS.control)
                .opacity(film.available ? 1 : 0.40)
                // 预览文件会被服务端 prune（换胶片/相纸/模式都会让 rev 变化）。路径失效时
                // Image 只会画一片空白，所以这里主动把那条记录丢掉，立刻退回厂商封面。
                .onError(() => {
                  this.dropPreview(film.id);
                })
                // 被「材料配置」隐藏的胶片仍留在行里（配方还指着它），用虚线区分。
                .border({
                  width: this.filmHidden(film.id) && this.vm.film.id !== film.id
                    ? 1 : (this.vm.film.id === film.id ? 1.5 : 0),
                  color: this.vm.film.id === film.id ? DARK.accentInk
                    : (this.filmHidden(film.id) ? DARK.lineStrong : Color.Transparent),
                  style: this.filmHidden(film.id) && this.vm.film.id !== film.id
                    ? BorderStyle.Dashed : BorderStyle.Solid
                })
              // v0.58.2：左下角胶片类型徽标（纯展示，不拦卡片点击）。
              this.filmKindBadge(film)
              this.materialHelpBadge('film', film.id, this.filmPreviewPath(film.id), film.name)
            }
            .width(FILM_IMG_W)
            .height(this.cardRowH() - CARD_TEXT_H)
            // v0.35.2 兜底：徽标已经改成正偏移（完全在图片内），这层裁切只防今后再写负偏移时
            // 把「!」顶到卡片外面去（裁掉看得见，跑到别人卡片上就不一定看得见）。
            .clip(true)
            Text(film.name)
              .fontFamily(FONT_FAMILY)
              .fontSize(9)
              .lineHeight(13)
              .fontColor(this.vm.film.id === film.id ? DARK.textPrimary : DARK.textTertiary)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
              .height(CARD_LABEL_H)
              .textAlign(TextAlign.Center)
          }
          .width(FILM_CARD_W)
          .onClick(() => {
            // 先判「!」：点「!」那一下会冒泡到这里，不能顺手把胶片换掉。
            if (this.materialBadgeTapped()) return;
            if (!this.tapAllowed(`film:${film.id}`)) return;
            if (film.available) {
              this.vm.switchFilm(film.id);
            } else {
              // v0.54.0 审计 B14：灰卡原来点了没任何反馈。
              promptAction.showToast({ message: `${film.name} 暂不可用${film.reason !== undefined ? ' · ' + film.reason : ''}` });
            }
          })
        }
      }, (film: FilmStock) => `${film.id}_${this.marketRev}`)
      // v0.45.4 / FR-132：末尾留白 16vp —— 滚到最右时最后一张卡片右边沿距屏右 ≈16vp。
      ListItem() {
        Row()
          .width(MATERIAL_END_GAP - SPACE.s)
          .height(1)
      }
    }
    .listDirection(Axis.Horizontal)
    .alignListItem(ListItemAlign.Center)
    // v0.45.4 / FR-132：左内边距 = SPACE.pageH（首卡左边界与标题行同一栅格）；
    // 右端不再用 padding，改用末尾 16vp 空白 ListItem（滚到最右时留白可测）。
    .padding({ left: SPACE.pageH })
    .scrollBar(BarState.Off)
    // 审核第 2 条：胶片卡片行滑到最左/最右要有回弹。
    .edgeEffect(EdgeEffect.Spring)
    .width('100%')
    .height('100%')
    .onScrollIndex((first: number, last: number) => {
      this.onFilmsScroll(first, last);
    })
  }

  @Builder
  deckChips() {
    // v0.44.2：四个页签的参数 chip 都搬进参数区顶部（28vp 胶囊行），
    // 这里必须留 0 高，否则空 chip 行会顶出一条黑带。
    Column().width('100%').height(0)
  }

  // 参数区高度按内容给：单支滑杆贴紧，多支控件也装得下——**不靠滚动**
  /**
   * 参数干区的高度。
   * ★ 必须是**常量**：早期版按 chip 返回 74/78/250，切到「前期」的三支滑杆组时
   *   图片会被顶上去。
   * ★ 现在由 DECK_PARAMS_H（84）固定：单控件（60）上下各留 12，双控件（80）上下各留 2，
   *   两者都装得下，所以参数区不需要滚动（见 deckParams()）。
   *   胶片 / 边框 / 相纸（tab0、tab3、tab4）用卡片行自带高度，直接占满 deckTotal。
   */
  /**
   * 底部操作区的高度——参数页签总高一致；材料页多一行品牌筛选（232，见 deckBodyHeight），
   * 与参数页签互切时图片区允许变化 36vp。
   * tab0/tab3/tab4：卡片行占满整个 deckTotal（chip 行高 0）。
   * tab1/tab2/tab5：参数区 DECK_PARAMS_H + chip 行 DECK_CHIP_H。
   */
  private deckExpanded(): boolean {
    return this.activeTab === 3 && this.gradeGroup === GRADE_GROUP_CURVE && this.curveInline;
  }

  /** 当前页签的 deck 本体高度：材料页 232（多一行品牌筛选），其余页签 196。 */
  private deckBodyHeight(): number {
    return this.activeTab === 0 ? MATERIAL_DECK_TOTAL : DECK_TOTAL;
  }

  private deckParamHeight(): number {
    return this.deckBodyHeight() + (this.deckExpanded() ? CURVE_PANEL_H : 0);
  }

  private deckOuterHeight(): number {
    return this.deckBodyHeight() + 6 + (this.deckExpanded() ? CURVE_PANEL_H : 0);
  }

  private deckGap(): number {
    // 宽容度 chip 的控件槽是「开关 40 + 一键测量 40」两行，必须收紧间距才不越界。
    if (this.isLatitudeDeck()) return 4;
    return (this.activeTab === 2 && this.deckChip === CHIP_IMPRINT) ? DECK_IMPRINT_GAP : PARAM_GAP;
  }

  private deckSlotH(): number {
    if (this.isLatitudeDeck()) return PARAM_SLOT_2H;
    if (this.isImageOptionDeck()) return IMAGE_OPTION_SLOT_H;
    return (this.activeTab === 2 && this.deckChip === CHIP_IMPRINT) ? DECK_IMPRINT_SLOT_H : DECK_SLOT_H;
  }

  /** 光源 / 画幅 / 滤镜：内容槽是图片选项行，参数 chip 行压到 28vp 以保持总高 196。 */
  private isImageOptionDeck(): boolean {
    if (this.activeTab === 1) return this.deckChip === CHIP_ILLUMINANT;
    if (this.activeTab === 2) return this.deckChip === CHIP_FORMAT || this.deckChip === CHIP_CAMERA_FILTER;
    return false;
  }

  /** 图片选项的选中态：kind = 'source' | 'frame' | 'filter'。 */
  private imageOptionOn(kind: string, id: string): boolean {
    if (kind === 'source') return this.vm.illuminant === id;
    if (kind === 'filter') return this.vm.shootText('camera_filter') === id;
    return `${this.vm.shootValue('film_format_mm')}` === id;
  }

  /** 图片选项标签：去掉光源中文名后的英文代号括号，单行更耐看。 */
  private shortOptionLabel(label: string): string {
    const cut = label.indexOf('（');
    return cut > 0 ? label.substring(0, cut) : label;
  }

  /** 宽容度 chip 的控件槽内容恰好 80vp（两个 40vp 行）；药丸行同步压到 28vp。 */
  private isLatitudeDeck(): boolean {
    return this.activeTab === 2 && this.deckChip === CHIP_LATITUDE;
  }

  private pillRowH(): number {
    if (this.isImageOptionDeck()) return PILL_H;
    return this.isLatitudeDeck() ? PILL_H : PILL_ROW_H;
  }

  private printCatIcons(): Resource[] {
    return [
      $r('sys.symbol.sun_max'),
      $r('sys.symbol.camera_filters'),
      $r('sys.symbol.sun_min'),
      $r('sys.symbol.rays'),
      $r('sys.symbol.circle_grid_2x2'),
      $r('sys.symbol.sun_min'),
      $r('sys.symbol.doc_plaintext')
    ];
  }

  private shootCatIcons(): Resource[] {
    return [
      $r('sys.symbol.sun_max'),
      $r('sys.symbol.circle_grid_2x2'),
      $r('sys.symbol.rays'),
      $r('sys.symbol.moon'),
      $r('sys.symbol.camera'),
      $r('sys.symbol.circle_grid_2x2'),
      $r('sys.symbol.calendar'),
      $r('sys.symbol.arrow_clockwise'),
      $r('sys.symbol.crop'),
      // v0.56.0 / A2：透视（梯形校正）= 一组斜向收角的符号。
      $r('sys.symbol.perspective')
    ];
  }

  private gradeCatIcons(): Resource[] {
    return [
      $r('sys.symbol.slider_horizontal_2'),
      $r('sys.symbol.color_tone'),
      $r('sys.symbol.waveform'),
      $r('sys.symbol.paintpalette'),
      // v0.59.17 / G6：4 区平衡 → 复用已在用的四宫格符号（不新增资源名）。
      $r('sys.symbol.circle_grid_2x2')
    ];
  }

  /** 调色二级：基础 10 / LGG 9 / 曲线 4 / HSL 8（设计 §5.3；v0.59.13 起基础组 +4）。 */
  private gradeSecondLabels(): string[] {
    if (this.gradeGroup === 1) return this.gradeKnobLabels();
    if (this.gradeGroup === GRADE_GROUP_CURVE) return CURVE_CHANNEL_LABELS;
    // v0.46.0：HSL 二级 = 8 个色带；属性（色相/饱和/明度）落在控件槽里。
    if (this.gradeGroup === 3) return HSL_BAND_LABELS;
    // v0.59.17：平衡二级 = 4 个区；属性（色相/饱和/明暗）落在标题行段控里。
    if (this.gradeGroup === GRADE_GROUP_BALANCE) return BALANCE_ZONE_LABELS;
    return GRADE_LABELS;
  }

  /**
   * v0.46.0 / FR-135～138：参数区结构（四页统一，自下而上）
   *   胶囊 → 一级类别圆行 56 → 二级药丸行 50 → 控件槽 52 → 标题 20。
   * 材料页：状态 18 → 文字切换 28 → 品牌行 28 → 卡片 112（总高 232）；曲线仍 +300。
   * 曲线 B：在 196 之上再展开 300 的内联面板（无遮罩 / 无圆角 / 不盖胶囊）。
   */
  @Builder
  deckParams() {
    Column() {
      if (this.deckExpanded()) {
        this.curvePanel()
      }
      Column() {
        if (this.activeTab === 0) {
          this.materialDeck()
        } else {
          this.paramDeck()
        }
      }
      .width('100%')
      .height(this.deckBodyHeight())
      .justifyContent(FlexAlign.End)
      // v0.54.0 / #67：教程 6/8「参数怎么调」的高亮锚点（参数区本体：材料页 232、其余 196，不含曲线面板）。
      .id('tour_params')
    }
    .width('100%')
    .height(this.deckParamHeight())
    .justifyContent(FlexAlign.End)
    .clip(true)
    .padding({
      left: this.activeTab === 0 ? 0 : SPACE.pageH,
      right: this.activeTab === 0 ? 0 : SPACE.pageH,
      bottom: 0
    })
  }

  @Builder
  materialDeck() {
    Column({ space: 8 }) {
      Row() {
        this.statusLine()
      }
      .width('100%')
      .height(MATERIAL_STATUS_H)
      .padding({ left: SPACE.pageH, right: SPACE.pageH })
      this.materialTextSwitch()
      // v0.57.3 / FR-202：品牌筛选独立成排，位于子切换与卡片行之间。
      // 边框/相纸子页保留同高空行，三个子页签切换时卡片行 y 不变。
      Row() {
        if (this.materialSub === 0) {
          this.filmBrandStrip()
        }
      }
      .width('100%')
      .height(MATERIAL_SUB_H)
      .padding({ left: SPACE.pageH, right: SPACE.pageH })
      .alignItems(VerticalAlign.Center)
      Row() {
        this.materialCards()
      }
      .width('100%')
      .height(MATERIAL_CARD_H)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.End)
    .padding({ bottom: 22 })
  }

  @Builder
  paramDeck() {
    Column({ space: this.deckGap() }) {
      this.paramTitle()
      Row() {
        this.deckContent()
      }
      .width('100%')
      .height(this.deckSlotH())
      .justifyContent(FlexAlign.Center)
      this.deckSecondRow()
      this.deckFirstRow()
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.End)
  }

  @Builder
  deckContent() {
    if (this.activeTab === 1) {
      this.printDeck()
    } else if (this.activeTab === 2) {
      if (this.deckChip === CHIP_CROP) {
        this.cropActions()
      } else if (this.deckChip === CHIP_PERSPECTIVE) {
        this.perspActions()
      } else if (this.deckChip === CHIP_ROTATE) {
        this.rotateActions()
      } else {
        this.shootDeck()
      }
    } else {
      if (this.gradeGroup === GRADE_GROUP_CURVE) {
        this.curveHintRow()
      } else {
        // v0.46.3：HSL 的三属性段控移到标题行，控件槽恢复整宽滑杆。
        this.gradeBody()
      }
    }
  }

  @Builder
  deckSecondRow() {
    Column() {
      if (this.activeTab === 1) {
        if (printChipsOf(this.printCat).length >= 2) {
          this.pillRow(3, (index: number) => {
            this.pickChip(printChipsOf(this.printCat)[index]);
          })
        }
      } else if (this.activeTab === 2) {
        if (this.deckChip === CHIP_ROTATE) {
          this.rotateAngleRow()
        } else if (this.deckChip === CHIP_CROP) {
          this.cropRatioPills()
        } else if (this.deckChip === CHIP_IMPRINT) {
          this.imprintPills()
        } else if (shootChipsOf(this.shootCat).length >= 2) {
          this.pillRow(3, (index: number) => {
            this.pickChip(this.shootChipsDynamic()[index]);
          })
        }
      } else {
        if (this.gradeGroup === GRADE_GROUP_CURVE) {
          this.pillRow(6, (index: number) => {
            this.curveChannel = CURVE_CHANNELS[index];
          })
        } else {
          this.pillRow(1, (index: number) => {
            this.pickGradeKnob(index);
          })
        }
      }
    }
    .width('100%')
    .height(this.pillRowH())
  }

  @Builder
  deckFirstRow() {
    if (this.activeTab === 1) {
      this.catCircleRow(PRINT_CATEGORY_LABELS, this.printCatIcons(), 5, (index: number) => {
        this.pickPrintCat(index);
      })
    } else if (this.activeTab === 2) {
      this.catCircleRow(SHOOT_CATEGORY_LABELS, this.shootCatIcons(), 4, (index: number) => {
        this.pickShootCat(index);
      })
    } else {
      this.catCircleRow(GRADE_GROUP_LABELS, this.gradeCatIcons(), 0, (index: number) => {
        this.pickGradeGroup(index);
      })
    }
  }

  /** 一级：36vp 圆 + 圆下 11fp 标签；行高 56、item 46、间距 10、可横滑。 */
  @Builder
  catCircleRow(labels: string[], icons: Resource[], kind: number, onPick: (index: number) => void) {
    Stack({ alignContent: Alignment.End }) {
      Scroll() {
        Row({ space: CAT_GAP }) {
          ForEach(labels, (label: string, index: number) => {
            this.catCircle(label, index, kind, icons[index], () => {
              onPick(index);
            })
          }, (label: string) => label)
          // 调色页（kind 0）：族圆钮之后紧跟「重置」——只重置当前子页（见 resetGradeScope）。
          // v0.44 它在族 chip 行末尾，v0.46 族行改成圆钮行时漏接；这里按原位置接回。
          if (kind === 0) {
            this.resetChip()
          }
        }
        .height(CAT_ROW_H)
        .alignItems(VerticalAlign.Center)
        .padding({ right: PILL_FADE_W })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      .width('100%')
      .height(CAT_ROW_H)
      .align(Alignment.Start)

      Column()
        .width(PILL_FADE_W)
        .height(CAT_ROW_H)
        .linearGradient({ angle: 270, colors: [[chipFadeSolid(), 0], [chipFadeClear(), 1]] })
        .hitTestBehavior(HitTestMode.None)
    }
    .width('100%')
    .height(CAT_ROW_H)
  }

  @Builder
  catCircle(label: string, index: number, kind: number, icon: Resource, onTap: () => void) {
    Column() {
      Stack({ alignContent: Alignment.Center }) {
        Column()
          .width(CAT_CIRCLE)
          .height(CAT_CIRCLE)
          .borderRadius(CAT_CIRCLE / 2)
          .backgroundColor(this.pillOn(kind, index, label) ? DARK.pillFill : DARK.wash)
          .border({
            width: 1,
            color: this.pillOn(kind, index, label) ? Color.Transparent : DARK.lineStrong
          })
        SymbolGlyph(icon)
          .fontSize(CAT_ICON)
          .fontColor([this.pillOn(kind, index, label) ? DARK.pillText : DARK.textTertiary])
      }
      .width(CAT_CIRCLE)
      .height(CAT_CIRCLE)

      Text(label)
        .fontFamily(FONT_FAMILY)
        .fontSize(11)
        // 审核驳回第 3 条（2026-11-18）：名字在圆钮**外面**、压在页面底上。
        // 之前选中态用 pillText（浅色档是近白，暗色档是近黑），
        // 与 bgBase 几乎同色 → 实测对比度 1.0。选中强调由实心圆钮 + 图标承担，名字只区分主/次。
        .fontColor(this.pillOn(kind, index, label) ? DARK.textPrimary : DARK.textTertiary)
        .height(14)
        .maxLines(1)
    }
    .width(CAT_ITEM_W)
    .height(CAT_ROW_H)
    .justifyContent(FlexAlign.Center)
    .opacity(kind === 4 && this.shootCatLocked(index) ? 0.35 : 1)
    .onClick(() => {
      if (kind === 4 && this.shootCatLocked(index)) {
        promptAction.showToast({ message: '需要选择胶片' });
        return;
      }
      onTap();
    })
  }

  /**
   * v0.46.3：labels 必须在 builder 内部按状态现算。
   * `@Builder` 的值传参在 ArkUI 里不会随状态刷新（v0.46.2 及以前切一级类别后下排仍是首帧列表），
   * 只有在这里读 `shootCat / printCat / gradeGroup` 才会被追踪到。
   */
  private pillLabelsFor(kind: number): string[] {
    if (kind === 6) return CURVE_CHANNEL_LABELS;
    if (kind === 1) return this.gradeSecondLabels();
    if (kind === 3) {
      if (this.activeTab === 1) return printChipsOf(this.printCat);
      if (this.activeTab === 2) return this.shootChipsDynamic();
    }
    return [];
  }

  /** 二级：28vp 扁药丸行（50vp），横滑 + 右缘 10vp 渐隐。 */
  @Builder
  pillRow(kind: number, onPick: (index: number) => void) {
    Stack({ alignContent: Alignment.End }) {
      Scroll(this.chipScroller) {
        Row({ space: PILL_GAP }) {
          ForEach(this.pillLabelsFor(kind), (label: string, index: number) => {
            this.pillChip(label, index, kind, () => {
              onPick(index);
            }, false)
          }, (label: string) => `p${kind}:${label}`)
        }
        .height(this.pillRowH())
        .alignItems(VerticalAlign.Center)
        .padding({ right: PILL_FADE_W })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      .width('100%')
      .height(this.pillRowH())
      .align(Alignment.Start)

      Column()
        .width(PILL_FADE_W)
        .height(this.pillRowH())
        .linearGradient({ angle: 270, colors: [[chipFadeSolid(), 0], [chipFadeClear(), 1]] })
        .hitTestBehavior(HitTestMode.None)
    }
    .width('100%')
    .height(this.pillRowH())
  }

  /** 曲线 B 面板：1vp 平顶线 + 260 网格 + 底部「重置本通道 / 完成」，总高 300。 */
  @Builder
  curvePanel() {
    Column() {
      Row().width('100%').height(1).backgroundColor(DARK.lineSubtle)
      CurveEditor({
        compact: true,
        showChannels: false,
        points: curveOf(this.vm.curves, this.curveChannel as CurveChannel),
        channel: this.curveChannel,
        onChannel: (ch: string) => {
          this.curveChannel = ch;
        },
        onDraft: (index: number, x: number, y: number) => {
          this.vm.setCurveDraft(this.curveChannel as CurveChannel, index, x, y);
        },
        onCommit: () => {
          this.vm.commitGrade();
        },
        onReset: () => {
          this.resetCurveChannelInline();
        }
      })
      Row({ space: SPACE.s }) {
        Text('重置本通道')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textSecondary)
          .height(24)
          .padding({ left: 12, right: 12 })
          .borderRadius(12)
          .backgroundColor(DARK.bgRaised)
          .responseRegion({ x: 0, y: -10, width: '100%', height: 44 })
          .onClick(() => {
            this.resetCurveChannelInline();
          })
        Blank()
        Text('完成')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.accentInk)
          .height(24)
          .padding({ left: 12, right: 12 })
          .responseRegion({ x: 0, y: -10, width: 44, height: 44 })
          .onClick(() => {
            this.curveInline = false;
          })
      }
      .width('100%')
      .height(29)
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .height(CURVE_PANEL_H)
    .backgroundColor(DARK.bgSurface)
    .alignItems(HorizontalAlign.Center)
  }

  private resetCurveChannelInline(): void {
    if (!this.tapAllowed('curve:reset')) return;
    this.vm.resetCurveChannel(this.curveChannel as CurveChannel);
    this.refreshCurveSummary();
  }

  /** 曲线展开时 52vp 控件槽只放一行提示（拖动即时重算）。 */
  @Builder
  curveHintRow() {
    Row({ space: SPACE.s }) {
      Text(`通道 ${this.curveChannel.toUpperCase()} · 拖动控制点，松手重算`)
        .fontFamily(FONT_FAMILY)
        .fontFeature(FONT_TABULAR)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textSecondary)
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(this.curveInline ? '收起' : '展开')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.accentInk)
        .height(26)
        .padding({ left: 10, right: 10 })
        .responseRegion({ x: 0, y: -9, width: '100%', height: 44 })
        .onClick(() => {
          this.curveInline = !this.curveInline;
        })
    }
    .width('100%')
    .height(52)
    .alignItems(VerticalAlign.Center)
  }

  /** 裁切的参数区内容：取消 / 应用裁切 / 重置 + 一行提示（无 sheet）。 */
  @Builder
  cropActions() {
    Column({ space: 4 }) {
      Row({ space: 10 }) {
        Text('取消')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textSecondary)
          .height(28)
          .padding({ left: 16, right: 16 })
          .borderRadius(RADIUS.pill)
          .border({ width: 1, color: DARK.lineStrong })
          .textAlign(TextAlign.Center)
          .responseRegion({ x: 0, y: -8, width: '100%', height: 44 })
          .onClick(() => {
            this.cancelCrop();
          })
        Text('应用裁切')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.onAccent)
          .height(28)
          .padding({ left: 16, right: 16 })
          .borderRadius(RADIUS.pill)
          .backgroundColor(DARK.accent)
          .textAlign(TextAlign.Center)
          .responseRegion({ x: 0, y: -8, width: '100%', height: 44 })
          .onClick(() => {
            this.applyCrop();
          })
        Blank()
        Text('重置')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
          .height(28)
          .padding({ left: 8, right: 8 })
          .responseRegion({ x: 0, y: -8, width: '100%', height: 44 })
          .onClick(() => {
            this.resetComposePage();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Text(this.cropHint())
        .fontFamily(FONT_FAMILY)
        .fontSize(8)
        .fontColor(DARK.textTertiary)
        .width('100%')
        .maxLines(1)
        .textAlign(TextAlign.Center)
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
  }

  /** v0.56.0 / A2：透视的参数区内容：取消 / 应用透视 / 重置 + 一行提示（无 sheet）。 */
  @Builder
  perspActions() {
    Column({ space: 4 }) {
      Row({ space: 10 }) {
        Text('取消')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textSecondary)
          .height(28)
          .padding({ left: 16, right: 16 })
          .borderRadius(RADIUS.pill)
          .border({ width: 1, color: DARK.lineStrong })
          .textAlign(TextAlign.Center)
          .responseRegion({ x: 0, y: -8, width: '100%', height: 44 })
          .onClick(() => {
            this.cancelPerspective();
          })
        Text('应用透视')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.onAccent)
          .height(28)
          .padding({ left: 16, right: 16 })
          .borderRadius(RADIUS.pill)
          .backgroundColor(DARK.accent)
          .textAlign(TextAlign.Center)
          .responseRegion({ x: 0, y: -8, width: '100%', height: 44 })
          .onClick(() => {
            this.applyPerspective();
          })
        Blank()
        Text('重置')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
          .height(28)
          .padding({ left: 8, right: 8 })
          .responseRegion({ x: 0, y: -8, width: '100%', height: 44 })
          .onClick(() => {
            this.resetComposePage();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Text(this.perspHint())
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textTertiary)
        .width('100%')
        .maxLines(1)
        .textAlign(TextAlign.Center)
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  cropRatioPills() {
    Row({ space: PILL_GAP }) {
      ForEach(this.ratioCards(), (card: CropRatioCard, index: number) => {
        Text(card.label)
          .fontFamily(FONT_FAMILY)
          .fontSize(PILL_FONT)
          .fontColor(this.cropRatioIndex === index ? pillTextOn() : pillTextOff())
          .height(PILL_H)
          .padding({ left: PILL_PAD, right: PILL_PAD })
          .borderRadius(PILL_R)
          .backgroundColor(this.cropRatioIndex === index ? pillFillOn() : pillFillOff())
          .border({
            width: 1,
            color: this.cropRatioIndex === index ? pillLineOn() : pillLineOff()
          })
          .textAlign(TextAlign.Center)
          .maxLines(1)
          // v0.54.0 审计 B13：28vp 药丸要外扩到 44vp 热区（AGENTS §1.2）。
          .responseRegion({ x: 0, y: -8, width: '100%', height: 44 })
          .onClick(() => {
            if (!this.tapAllowed(`crop:ratio:${index}`)) return;
            this.pickCropRatio(index);
          })
      }, (card: CropRatioCard) => card.label)
    }
    .width('100%')
    .height(PILL_ROW_H)
    .alignItems(VerticalAlign.Center)
  }

  /** 旋转：四颗动作圆（内容槽 52）。 */
  @Builder
  rotateActions() {
    Row({ space: 6 }) {
      this.composeCircle('↺', '左转 90°', () => {
        this.composeTurn(-1);
      })
      this.composeCircle('↻', '右转 90°', () => {
        this.composeTurn(1);
      })
      this.composeCircle('⇆', '水平翻转', () => {
        this.composeFlip(true);
      })
      this.composeCircle('⇅', '垂直翻转', () => {
        this.composeFlip(false);
      })
    }
    .width('100%')
    .height(52)
    .justifyContent(FlexAlign.SpaceBetween)
  }

  /** 旋转：±45° 角度杆（占据「无二级行」的 50vp 槽，不是药丸行）。 */
  @Builder
  rotateAngleRow() {
    Row({ space: 6 }) {
      Text(this.angleText())
        .fontFamily(FONT_TABULAR)
        .fontSize(TYPE.readoutSize)
        .fontColor(DARK.accentInk)
        .width(52)
        .height(20)
      Slider({
        value: this.vm.geometry.rotationDeg,
        min: GEO_ANGLE_MIN,
        max: GEO_ANGLE_MAX,
        step: GEO_ANGLE_STEP,
        style: SliderStyle.OutSet
      })
        .layoutWeight(1)
        .height(26)
        .trackThickness(3)
        .selectedColor(DARK.accent)
        .trackColor(DARK.lineSubtle)
        .blockColor(DARK.textPrimary)
        .onChange((value: number, mode: SliderChangeMode) => {
          this.vm.setGeometryRotation(value);
          if (mode === SliderChangeMode.End) {
            this.commitCompose();
          }
        })
      Text('重置')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textTertiary)
        .height(26)
        .padding({ left: 6, right: 6 })
        .responseRegion({ x: 0, y: -9, width: 44, height: 44 })
        .onClick(() => {
          this.resetComposePage();
        })
    }
    .width('100%')
    .height(PILL_ROW_H)
    .alignItems(VerticalAlign.Center)
  }


  /**
   * 「边框」页签（胶囊第 4 项）。
   * 尺寸与胶片卡片**完全一致**（用户 2026-11-04 21:12：太小了，要跟胶片一样大）：
   * 卡片宽 58、图 54×66、名字 9sp、选中描边 accent。
   */
  @Builder
  frameDeck() {
    List({ space: SPACE.s }) {
      // 「无」＝关闭边框：与画幅卡片同尺寸，一次点击完成开关
      ListItem() {
        Column({ space: 4 }) {
          Stack() {
            Text('无')
              .fontFamily(FONT_FAMILY)
              .fontSize(TYPE.microSize)
              .fontColor(this.vm.frameOn('overscan_active') ? DARK.textTertiary : DARK.textPrimary)
          }
          .width(Math.round((this.cardRowH() - CARD_TEXT_H) * FRAME_COVER_AR))
          .height(this.cardRowH() - CARD_TEXT_H)
          .borderRadius(RADIUS.control)
          .backgroundColor(DARK.bgSurface)
          .border({
            width: this.vm.frameOn('overscan_active') ? 0 : 1.5,
            color: this.vm.frameOn('overscan_active') ? Color.Transparent : DARK.accentInk
          })
          Text('无边框')
            .fontFamily(FONT_FAMILY)
            .fontSize(9)
            .lineHeight(13)
            .fontColor(this.vm.frameOn('overscan_active') ? DARK.textTertiary : DARK.textPrimary)
            .maxLines(1)
            .width('100%')
            .height(CARD_LABEL_H)
            .textAlign(TextAlign.Center)
        }
        .width(Math.round((this.cardRowH() - CARD_TEXT_H) * FRAME_COVER_AR) + 6)
        .onClick(() => {
          if (!this.tapAllowed('frame:none')) return;
          this.vm.setFrameDraft('overscan_active', false);
          this.vm.commitFrame();
        })
      }

      ForEach(this.orderedFrames(), (fmt: FrameFormat) => {
        ListItem() {
          Column({ space: 4 }) {
            // 用户 2026-11-04 21:44：优先把当前照片真实套进片门渲染；
            // ★ 2026-11-05 用户（v0.32.0）：渲不出来 / 还没渲好时**不再画白块**，
            //   回退到 spk/covers/frame_<id>.png 的素材图（与相纸卡片同一套兑底）。
            // v0.33.0：同上，图外层 Stack 只给「!」定位，不参与布局（宽高与图片一致）。
            Stack({ alignContent: Alignment.TopEnd }) {
              if (this.framePreviewSrc(fmt.id).length > 0) {
                Image(`file://${this.framePreviewSrc(fmt.id)}`)
                  .width(Math.round((this.cardRowH() - CARD_TEXT_H) * FRAME_COVER_AR))
                  .height(this.cardRowH() - CARD_TEXT_H)
                  // Contain：整条边框（含齿孔与片边）都要看见，裁掉就分不出画幅了。
                  .objectFit(ImageFit.Contain)
                  .backgroundColor(DARK.bgBase)
                  .borderRadius(RADIUS.control)
                  .onError(() => {
                    this.dropFramePreview(fmt.id);
                  })
                  .border({
                    width: this.vm.frameOn('overscan_active') && this.vm.frame.overscan_format === fmt.id ? 1.5 : 0,
                    color: this.vm.frameOn('overscan_active') && this.vm.frame.overscan_format === fmt.id
                      ? DARK.accentInk : Color.Transparent
                  })
              } else {
                Image(this.frameCoverSrc(fmt.id))
                  .width(Math.round((this.cardRowH() - CARD_TEXT_H) * FRAME_COVER_AR))
                  .height(this.cardRowH() - CARD_TEXT_H)
                  .objectFit(ImageFit.Cover)
                  .borderRadius(RADIUS.control)
                  .border({
                    width: this.vm.frameOn('overscan_active') && this.vm.frame.overscan_format === fmt.id ? 1.5 : 0,
                    color: this.vm.frameOn('overscan_active') && this.vm.frame.overscan_format === fmt.id
                      ? DARK.accentInk : Color.Transparent
                  })
              }
              // 边框详情：预渲图存在就用它，否则交给 sheet 自己退到 frame_<id>.png。
              this.materialHelpBadge('frame', fmt.id, this.framePreviewSrc(fmt.id), fmt.label)
            }
            .width(Math.round((this.cardRowH() - CARD_TEXT_H) * FRAME_COVER_AR))
            .height(this.cardRowH() - CARD_TEXT_H)
            // v0.35.2 兜底：同 filmCards，徽标不出图片区。
            .clip(true)
            Text(fmt.label)
              .fontFamily(FONT_FAMILY)
              .fontSize(9)
              .lineHeight(13)
              .fontColor(this.vm.frameOn('overscan_active') && this.vm.frame.overscan_format === fmt.id
                ? DARK.textPrimary : DARK.textTertiary)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
              .height(CARD_LABEL_H)
              .textAlign(TextAlign.Center)
          }
          .width(Math.round((this.cardRowH() - CARD_TEXT_H) * FRAME_COVER_AR) + 6)
          .onClick(() => {
            if (this.materialBadgeTapped()) return;
            if (!this.tapAllowed(`frame:${fmt.id}`)) return;
            this.vm.setFrameDraft('overscan_format', fmt.id);
            this.vm.setFrameDraft('overscan_active', true);
            this.vm.commitFrame();
          })
        }
      }, (fmt: FrameFormat) => `${fmt.id}_${this.marketRev}`)
      // v0.45.4 / FR-132：末尾留白 16vp。
      ListItem() {
        Row()
          .width(MATERIAL_END_GAP - SPACE.s)
          .height(1)
      }
    }
    .listDirection(Axis.Horizontal)
    .alignListItem(ListItemAlign.Center)
    // v0.45.4 / FR-132：左内边距 = SPACE.pageH；右端改用末尾 16vp 空白 ListItem。
    .padding({ left: SPACE.pageH })
    .scrollBar(BarState.Off)
    // 审核第 2 条：边框卡片行滑到最左/最右要有回弹。
    .edgeEffect(EdgeEffect.Spring)
    .width('100%')
    .height('100%')
  }

  /** 「相纸」页签（胶囊第 5 项）：卡片尺寸同样对齐胶片卡片（宽 58、图 54×66）。 */
  @Builder
  paperDeck() {
    List({ space: SPACE.s }) {
      ForEach(this.orderedPapers(), (paper: PaperStock) => {
        ListItem() {
          Column({ space: 4 }) {
            // v0.33.0：同上，图外层 Stack 只给「!」定位，不参与布局。
            Stack({ alignContent: Alignment.TopEnd }) {
              Image(this.paperPreviewSrc(paper))
                .width(Math.round((this.cardRowH() - CARD_TEXT_H) * FRAME_COVER_AR))
                .height(this.cardRowH() - CARD_TEXT_H)
                .objectFit(ImageFit.Contain)
                .borderRadius(RADIUS.control)
                .opacity(paper.available ? 1 : 0.40)
                .onError(() => {
                  this.dropPaperPreview(paper.id);
                })
                .border({
                  width: this.paperHidden(paper.id) && this.vm.paper.id !== paper.id
                    ? 1 : (this.vm.paper.id === paper.id ? 1.5 : 0),
                  color: this.vm.paper.id === paper.id ? DARK.accentInk
                    : (this.paperHidden(paper.id) ? DARK.lineStrong : Color.Transparent),
                  style: this.paperHidden(paper.id) && this.vm.paper.id !== paper.id
                    ? BorderStyle.Dashed : BorderStyle.Solid
                })
              this.materialHelpBadge('paper', paper.id, this.paperPreviewPath(paper.id), paper.name)
            }
            .width(Math.round((this.cardRowH() - CARD_TEXT_H) * FRAME_COVER_AR))
            .height(this.cardRowH() - CARD_TEXT_H)
            // v0.35.2 兜底：同 filmCards，徽标不出图片区。
            .clip(true)
            Text(paper.name)
              .fontFamily(FONT_FAMILY)
              .fontSize(9)
              .lineHeight(13)
              .fontColor(this.vm.paper.id === paper.id ? DARK.textPrimary : DARK.textTertiary)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
              .height(CARD_LABEL_H)
              .textAlign(TextAlign.Center)
          }
          .width(Math.round((this.cardRowH() - CARD_TEXT_H) * FRAME_COVER_AR) + 6)
          .onClick(() => {
            if (this.materialBadgeTapped()) return;
            if (!this.tapAllowed(`paper:${paper.id}`)) return;
            if (paper.available) {
              this.vm.switchPaper(paper.id);
            } else {
              promptAction.showToast({ message: `${paper.name} 暂不可用${paper.reason !== undefined ? ' · ' + paper.reason : ''}` });
            }
          })
        }
      }, (paper: PaperStock) => `${paper.id}_${this.marketRev}`)
      // v0.45.4 / FR-132：末尾留白 16vp。
      ListItem() {
        Row()
          .width(MATERIAL_END_GAP - SPACE.s)
          .height(1)
      }
    }
    .listDirection(Axis.Horizontal)
    .alignListItem(ListItemAlign.Center)
    // v0.45.4 / FR-132：左内边距 = SPACE.pageH；右端改用末尾 16vp 空白 ListItem。
    .padding({ left: SPACE.pageH })
    .scrollBar(BarState.Off)
    // 审核第 2 条：相纸卡片行滑到最左/最右要有回弹。
    .edgeEffect(EdgeEffect.Spring)
    .width('100%')
    .height('100%')
  }

  @Builder
  filmDeck() {
    Column({ space: 2 }) {
      Text(`${this.vm.film.brand} ${this.vm.film.name}`)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.bodySize)
        .fontColor(DARK.textPrimary)
        .maxLines(1)
      Text(`${this.vm.film.iso > 0 ? 'ISO ' + this.vm.film.iso : '—'} · ${this.vm.film.kindLabel} · 换胶片重建负片约 2.3 s`)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textTertiary)
        .maxLines(2)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  printDeck() {
    if (this.deckChip === CHIP_CONTRAST_MASK) {
      // ★ 2026-11-04 用户：和光晕一样——这里只放开关，打开后
      //   「高光提亮 / 阴影压暗 / 保护范围 / 范围」四个 chip 插在它后面。
      Column() {
        this.switchRow('局部对比', '提亮高光 · 压暗阴影 · 重印', this.vm.cmActive, (on: boolean) => {
          this.vm.setContrastMaskActive(on);
          // v0.54.0 审计 F1：只改字段不提交，开关翻了但照片不重印（printSwitchRow 都会 commit）。
          this.vm.commitPrint();
          this.normalizeDeckChip();
        })
      }
      .width('100%')

    } else if (this.deckChip === CHIP_ILLUMINANT) {
      // v0.48.0：放大机光源（引擎枚举，默认 TH-KG3）。
      this.printIlluminantRow()

    } else if (this.deckChip === CHIP_GLARE_SWITCH) {
      // v0.48.0：引擎默认开，关掉后眩光量滑杆无效。
      this.printSwitchRow('眩光', 'glare_active', '镜头眩光扩散 · 引擎默认开')

    } else if (this.deckChip === CHIP_SCAN_WHITE || this.deckChip === CHIP_SCAN_BLACK) {
      // v0.34.0：扫描仪的黑/白场校正（引擎默认都是关）。
      // 两个芯片各自只管自己那一位，不串成一对——用户可能只需要一端。
      Column() {
        this.printSwitchRow(this.deckLabel(), this.deckChip === CHIP_SCAN_WHITE ? 'scanner_white_correction' :
          'scanner_black_correction', this.deckChip === CHIP_SCAN_WHITE ? '按纸白归一扫描的高光' : '按片基归一扫描的黑场')
      }
      .width('100%')

    } else if (this.printSpecFor(this.deckChip) !== undefined) {
      PrintSlider({
        compact: true,
        rowMode: true,
        spec: this.printSpecFor(this.deckChip) as PrintParamSpec,
        value: this.vm.printValue((this.printSpecFor(this.deckChip) as PrintParamSpec).key),
        neutralUi: neutralUiOf(this.printSpecFor(this.deckChip) as PrintParamSpec),
        onDraft: (value: number) => {
          this.vm.setPrintDraft((this.printSpecFor(this.deckChip) as PrintParamSpec).key, value);
        },
        onCommit: () => {
          this.vm.commitPrint();
        }
      })
    }
  }

  /** 图片选项单元：缩略图 + 单行标签；选中态 1vp 亮描边 + 标签提亮（与药丸选中语义一致）。 */
  @Builder
  imageOptionCell(kind: string, id: string, thumb: ResourceStr, tw: number, th: number,
    iw: number, cellH: number, round: boolean, label: string, onTap: () => void) {
    Column({ space: 3 }) {
      Stack() {
        Image(thumb)
          .width(tw)
          .height(th)
          .objectFit(ImageFit.Contain)
          .borderRadius(round ? th / 2 : 2)
      }
      .width(tw + 2)
      .height(th + 2)
      .alignContent(Alignment.Center)
      .borderRadius(round ? (th + 2) / 2 : 4)
      .border({ width: 1, color: this.imageOptionOn(kind, id) ? DARK.textPrimary : DARK.lineStrong })

      Text(label)
        .fontFamily(FONT_FAMILY)
        .fontSize(9)
        .lineHeight(IMAGE_LABEL_H)
        .fontColor(this.imageOptionOn(kind, id) ? DARK.textPrimary : DARK.textTertiary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .textAlign(TextAlign.Center)
    }
    .width(iw)
    .height(cellH)
    .justifyContent(FlexAlign.Center)
    .onClick(() => {
      onTap();
    })
  }

  /** 光源：10 个枚举改成 64×24 色温渐变条 + 单行标签。 */
  @Builder
  printIlluminantRow() {
    Scroll() {
      Row({ space: 10 }) {
        ForEach(ILLUMINANT_OPTIONS, (opt: IlluminantOption) => {
          this.imageOptionCell('source', opt.id, $rawfile(`opts/source/${opt.id}.png`),
            64, 24, 88, IMAGE_OPTION_SLOT_H, false, this.shortOptionLabel(opt.label), () => {
              if (!this.tapAllowed(`illuminant:${opt.id}`)) return;
              this.vm.setPrintIlluminant(opt.id);
              this.vm.commitPrint();
            })
        }, (opt: IlluminantOption) => opt.id)
      }
      .height(IMAGE_OPTION_SLOT_H)
      .alignItems(VerticalAlign.Center)
      .padding({ right: 16 })
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .width('100%')
    .height(IMAGE_OPTION_SLOT_H)
  }

  /** 画幅：3 个长边预设改成 56×40 片门示意 + `135 · 35mm` 标签。 */
  @Builder
  filmFormatRow() {
    Scroll() {
      Row({ space: 10 }) {
        ForEach(FILM_FORMAT_OPTIONS, (opt: FilmFormatOption) => {
          this.imageOptionCell('frame', `${opt.mm}`, $rawfile(`opts/frame/${opt.mm}.png`),
            56, 40, 72, IMAGE_OPTION_SLOT_H, false, opt.label, () => {
              if (!this.tapAllowed(`format:${opt.mm}`)) return;
              this.vm.setShootDraft('film_format_mm', opt.mm);
              this.vm.commitShoot();
            })
        }, (opt: FilmFormatOption) => `${opt.mm}`)
      }
      .height(IMAGE_OPTION_SLOT_H)
      .alignItems(VerticalAlign.Center)
      .padding({ right: 16 })
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .width('100%')
    .height(IMAGE_OPTION_SLOT_H)
  }

  /** v0.48.0：自动测光方法 = 横滑药丸（7 个引擎枚举）。 */
  @Builder
  exposureMethodRow() {
    Scroll() {
      Row({ space: PILL_GAP }) {
        ForEach(EXPOSURE_METHOD_OPTIONS, (opt: ExposureMethodOption) => {
          // v0.54.0：label 已含英文代号，见上；只显示一次中文名 + 一次括号英文。
          Text(opt.label)
            .fontFamily(FONT_FAMILY)
            .fontSize(PILL_FONT)
            .fontColor(this.vm.shootText('auto_exposure_method') === opt.id ? pillTextOn() : pillTextOff())
            .height(PILL_H)
            .padding({ left: PILL_PAD, right: PILL_PAD })
            .borderRadius(PILL_R)
            .backgroundColor(this.vm.shootText('auto_exposure_method') === opt.id ? pillFillOn() : pillFillOff())
            .border({
              width: 1,
              color: this.vm.shootText('auto_exposure_method') === opt.id ? pillLineOn() : pillLineOff()
            })
            .textAlign(TextAlign.Center)
            .maxLines(1)
            // 直出态没有测光节点：整排降透明度，点击只解释原因（见 onClick）。
            .opacity(this.vm.sourceDirectActive() ? 0.35 : 1)
            .responseRegion({ x: 0, y: -8, width: '100%', height: 44 })
            .onClick(() => {
              if (this.vm.sourceDirectActive()) {
                promptAction.showToast({ message: '默认状态直出，改动任一参数后可选测光方式' });
                return;
              }
              if (!this.tapAllowed(`meter:${opt.id}`)) return;
              this.vm.setShootDraft('auto_exposure_method', opt.id);
              this.vm.commitShoot();
            })
        }, (opt: ExposureMethodOption) => opt.id)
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

  /**
   * 镜头彩色滤镜（Wratten）：36×36 圆形色块 + 单行标签，9 档（无 + w8…w58）。
   * 数据直接取 `CAMERA_FILTERS`（id 与引擎 `kCameraFilters[].name` 一致）；
   * 选中态用 `vm.shootText('camera_filter')`，空串即「无滤镜」。
   */
  @Builder
  cameraFilterRow() {
    Scroll() {
      Row({ space: 10 }) {
        ForEach(CAMERA_FILTERS, (opt: CameraFilterOption) => {
          this.imageOptionCell('filter', opt.id,
            $rawfile(`opts/filter/${opt.id.length === 0 ? 'none' : opt.id}.png`),
            36, 36, 56, 56, true, opt.name, () => {
              if (!this.tapAllowed(`camera_filter:${opt.id}`)) return;
              this.vm.setShootDraft('camera_filter', opt.id);
              this.vm.commitShoot();
            })
        }, (opt: CameraFilterOption) => opt.id)
      }
      .height(IMAGE_OPTION_SLOT_H)
      .alignItems(VerticalAlign.Center)
      .padding({ right: 16 })
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .width('100%')
    .height(IMAGE_OPTION_SLOT_H)
  }

  /**
   * 「调色」页签（胶囊第 6 项，v0.35.0 / FR-104）。
   *
   * 一个 chip 一支滑杆：参数区只有 `DECK_PARAMS_H = 84`，一支 PrintSlider 正好 60，
   * 六支叠起来是 360 —— 要么改高度（设计文档 §10 明令不破 84），要么滚动，
   * 两个都不该在第一版里做。所以沿用印相/前期的既有形状：chip 行选一支，参数区调它。
   *
   * 拖动只走 `setGradeDraft`（只改字段），松手/± /双击才 `commitGrade()` → 只重跑调色，
   * 不进引擎（FR-105②）。所以这里可以放心把 `onDraft` 写成高频。
   */
  // ---------------------------------------------------------------------------
  // v0.42.0 / D：调色 = 两级 chip + 同屏 1 条滑杆（1 杆 N 参 / `knob()` 模式）
  // 设计依据：测试报告 §4.3 方案 A
  // ---------------------------------------------------------------------------

  private pickGradeGroup(index: number): void {
    if (this.gradeGroup === index) return;
    this.gradeGroup = index;
    this.gradeKnob = 0;
    this.resetChipScroll();
    // v0.46.0 / FR-138：点一级「曲线」即向上展开内联面板；切走任何其它组立即收回。
    this.curveInline = index === GRADE_GROUP_CURVE;
    this.refreshCurveSummary();
  }

  /** 二级 chip 行回到起点：切换类别后不复用上一组的滚动偏移。 */
  private resetChipScroll(): void {
    try {
      this.chipScroller.scrollEdge(Edge.Start);
    } catch (error) {
      // 行尚未挂载（首帧）时忽略
    }
  }

  private pickGradeKnob(index: number): void {
    this.gradeKnob = index;
    // v0.46.0：HSL 的二级 = 色带，gradeKnob 直接就是 band。
    if (this.gradeGroup === 3) this.hslBand = index;
  }

  /**
   * v0.44.5 / FR-126：前期切类别。下排 chip 跟着换，并默认选中该类别第一项；
   * 参数值不改（只是换编辑对象）。重复点当前类别不重置选择。
   */
  /**
   * v0.45.0 / FR-130：印相切类别。下排 chip 跟着换，并默认选中该类别第一项；
   * 参数值不改（只是换编辑对象）。
   */
  private pickPrintCat(index: number): void {
    if (index < 0 || index >= PRINT_CATEGORIES.length) return;
    if (this.printCat === index) return;
    if (!this.tapAllowed(`pcat:${index}`)) return;
    this.printCat = index;
    this.resetChipScroll();
    const first = printFirstChipOf(index);
    if (first.length > 0) this.pickChip(first);
  }

  /** v0.47：「无」没有负片，颗粒/光晕/晕影不可调；几何与背印仍在。 */
  private shootCatLocked(index: number): boolean {
    if (!this.vm.noFilm) return false;
    if (index < 0 || index >= SHOOT_CATEGORIES.length) return false;
    const label = SHOOT_CATEGORIES[index].label;
    return label === '颗粒' || label === '光晕';
  }

  /**
   * v0.59.35：无胶片下耦合 / 耦合量 / 画幅在引擎里整段旁路
   * （pipeline.cpp film_couplers / grain_demand / film_format_mm），
   * 和颗粒/光晕一样灰显并提示，避免拖了没反应。
   */
  private shootChipLocked(key: string): boolean {
    if (!this.vm.noFilm) return false;
    return key === CHIP_COUPLERS || key === CHIP_COUPLERS_AMOUNT || key === CHIP_FORMAT;
  }

  /** 进入前期类别时的默认落点：跳过无胶片下被锁的 chip；全被锁返回空串（回退类别名）。 */
  private shootFirstUsableChipOf(index: number): string {
    const chips = shootChipsOf(index);
    for (let i = 0; i < chips.length; i++) {
      if (!this.shootChipLocked(chipKeyOf(chips[i]))) return chips[i];
    }
    return '';
  }

  /**
   * 二级参数药丸是否锁定。★必须在 `pillChip()` 内部现场调用：
   * `@Builder` 按值传参不会随 `vm.noFilm` / `activeTab` 刷新。
   * 只在前期页签的「参数」行（kind 3）生效，印相同 key 的 chip 不受影响。
   */
  private shootPillLocked(kind: number, label: string): boolean {
    return kind === 3 && this.activeTab === 2 && this.shootChipLocked(chipKeyOf(label));
  }

  private pickShootCat(index: number): void {
    if (index < 0 || index >= SHOOT_CATEGORIES.length) return;
    if (this.shootCatLocked(index)) {
      promptAction.showToast({ message: '需要选择胶片' });
      return;
    }
    if (this.shootCat === index) return;
    if (!this.tapAllowed(`scat:${index}`)) return;
    this.shootCat = index;
    this.resetChipScroll();
    if (SHOOT_CATEGORIES[index].label === '裁切') this.refreshCropSummary();
    if (SHOOT_CATEGORIES[index].label === '透视') this.resetPendingKeystone();
    const first = this.shootFirstUsableChipOf(index);
    // 背印 / 旋转 / 裁切 没有二级参数 chip：直接用类别名作为当前编辑对象。
    this.pickChip(first.length > 0 ? first : SHOOT_CATEGORIES[index].label);
  }

  /** 第二级 chip 的标签：基础 10 / LGG 9（3 组 × R/G/B）/ HSL 8 带 × 3 属性。 */
  private gradeKnobLabels(): string[] {
    const labels: string[] = [];
    if (this.gradeGroup === 1) {
      for (let i = 0; i < LGG_SPECS.length; i++) {
        labels.push(LGG_SPECS[i].label);
      }
      return labels;
    }
    if (this.gradeGroup === 3) {
      for (let b = 0; b < HSL_BAND_LABELS.length; b++) {
        for (let a = 0; a < HSL_ATTR_LABELS.length; a++) {
          labels.push(`${HSL_BAND_LABELS[b]}${HSL_ATTR_LABELS[a]}`);
        }
      }
      return labels;
    }
    // v0.59.17：平衡组二级 = 4 个区（属性由标题行段控决定）。
    if (this.gradeGroup === GRADE_GROUP_BALANCE) {
      for (let z = 0; z < BALANCE_ZONE_LABELS.length; z++) labels.push(BALANCE_ZONE_LABELS[z]);
      return labels;
    }
    for (let i = 0; i < GRADE_SPECS.length; i++) {
      labels.push(GRADE_SPECS[i].label);
    }
    return labels;
  }

  /** 当前编辑对象的下标（换组后越界时夹回 0）。 */
  private knobIndex(): number {
    const n = this.gradeKnobLabels().length;
    if (n <= 0) return 0;
    return this.gradeKnob >= 0 && this.gradeKnob < n ? this.gradeKnob : 0;
  }

  /** v0.59.17：当前编辑的 GradeKey（基础组 = GRADE_SPECS[k]，平衡组 = 区 + 属性）。 */
  private gradeKnobKey(): GradeKey {
    const k = this.knobIndex();
    if (this.gradeGroup === GRADE_GROUP_BALANCE) {
      return balanceKeyOf(BALANCE_ZONES[k], BALANCE_ATTRS[this.balanceAttr]);
    }
    return GRADE_SPECS[k].key as GradeKey;
  }

  private gradeKnobSpec(): SliderSpec {
    const k = this.knobIndex();
    if (this.gradeGroup === 1) return LGG_SPECS[k];
    if (this.gradeGroup === 3) return HSL_SPECS[this.hslAttr];
    if (this.gradeGroup === GRADE_GROUP_BALANCE) return BALANCE_ATTR_SPECS[this.balanceAttr];
    return GRADE_SPECS[k];
  }

  private gradeKnobValue(): number {
    const k = this.knobIndex();
    if (this.gradeGroup === 1) return this.vm.lggValue(LGG_SPECS[k].key);
    if (this.gradeGroup === 3) return this.vm.hslValue(k, HSL_ATTRS[this.hslAttr] as HslAttr);
    return this.vm.gradeValue(this.gradeKnobKey());
  }

  /** 拖动中只改字段（不渲染）；`SliderChangeMode.End` 才 `commitGrade()` 一次。 */
  private setGradeKnobDraft(value: number): void {
    const k = this.knobIndex();
    if (this.gradeGroup === 1) {
      this.vm.setLggDraft(LGG_SPECS[k].key, value);
      return;
    }
    if (this.gradeGroup === 3) {
      this.vm.setHslDraft(k, HSL_ATTRS[this.hslAttr] as HslAttr, value);
      return;
    }
    this.vm.setGradeDraft(this.gradeKnobKey(), value);
  }

  private gradeKnobTitle(): string {
    const k = this.knobIndex();
    if (this.gradeGroup === 1) return LGG_SPECS[k].label;
    if (this.gradeGroup === 3) {
      return `${HSL_BAND_LABELS[k]} · ${HSL_ATTR_LABELS[this.hslAttr]}`;
    }
    if (this.gradeGroup === GRADE_GROUP_BALANCE) {
      return `${BALANCE_ZONE_LABELS[k]} · ${BALANCE_ATTR_LABELS[this.balanceAttr]}`;
    }
    return GRADE_SPECS[k].label;
  }

  /**
   * v0.44.1：读数排版。
   * - 最多 2 位小数，去掉尾随 0（0 显示 `0`、不是 `0.00`；1.20 显示 `1.2`）；
   * - 非 0 时带符号（正数 `+`、负数 `-`，负数本身自带 `-`），0 不带符号；
   * - 颜色：中性 #8E8E93，改动后 #E8A317（与圆钮描边同一强调色）。
   */
  private formatGradeUi(ui: number): string {
    let v = ui;
    if (Math.abs(v) < 1e-6) v = 0;
    const abs = Math.abs(v).toFixed(2).replace(/\.?0+$/, '');
    const body = abs.length > 0 ? abs : '0';
    if (v > 0) return `+${body}`;
    if (v < 0) return `-${body}`;
    return body;
  }

  private gradeKnobValueText(): string {
    const spec: SliderSpec = this.gradeKnobSpec();
    // v0.59.13：黑场 / 白场 / 暗角范围没有负半轴，读数不带符号（与 `formatGrade` 同一口径）。
    if (this.gradeGroup === 0 || this.gradeGroup === GRADE_GROUP_BALANCE) {
      return `${formatGrade(this.gradeKnobKey(), this.gradeKnobValue())}${spec.unit}`;
    }
    return `${this.formatGradeUi(this.gradeKnobValue())}${spec.unit}`;
  }

  private gradeKnobHint(): string {
    const k = this.knobIndex();
    if (this.gradeGroup === 1) {
      const g = Math.floor(k / 3);
      if (g === 0) return 'Lift：黑位，整体抬高/压低暗部';
      if (g === 1) return 'Gamma：中间调，改变明暗过渡';
      return 'Gain：白位，增益高光';
    }
    if (this.gradeGroup === 3) {
      const a = this.hslAttr;
      if (a === 0) return '色相：该色带往相邻色偏';
      if (a === 1) return '饱和：该色带的浓度';
      return '明度：该色带的亮暗';
    }
    if (this.gradeGroup === GRADE_GROUP_BALANCE) {
      const a = this.balanceAttr;
      if (a === 0) return '色相：该明暗区间偏向的颜色';
      if (a === 1) return '饱和：该区间染色浓度';
      return '明暗：该区间整体提亮或压暗';
    }
    if (k === 0) return '色温：整体冷暖';
    if (k === 1) return '色调：绿/品红偏移';
    if (k === 2) return '对比：明暗反差';
    if (k === 3) return '亮度：整体明暗';
    if (k === 4) return '饱和：整体浓度';
    if (k === 5) return '鲜艳度：优先提亮低饱和区';
    // v0.59.13 / G6：黑白场与暗角。
    if (k === 6) return '黑场：抬暗部端点，白点不动';
    if (k === 7) return '白场：压高光端点，黑点不动';
    if (k === 8) return '暗角：负压暗四角，正提亮四角';
    if (k === 9) return '暗角范围：起始半径，越大越往角上靠';
    // v0.59.16 / G6：高光 / 阴影（−100…100，0 = 中性）。
    if (k === 10) return '高光：亮部压暗或提亮';
    return '阴影：暗部提亮或压暗';
  }

  /** 双击 / 归零按钮：回中性并提交一次。v0.59.13：暗角范围的中性是 50。 */
  private zeroGradeKnob(): void {
    if (this.gradeGroup === 0 || this.gradeGroup === GRADE_GROUP_BALANCE) {
      this.setGradeKnobDraft(neutralOf(this.gradeKnobKey()));
    } else {
      this.setGradeKnobDraft(0);
    }
    this.vm.commitGrade();
  }

  /** 当前子页有没有东西可重置（「重置」两个字的亮暗跟着它走）。范围与 resetGradeScope 一一对应。 */
  private gradeScopeChanged(): boolean {
    if (this.gradeGroup === GRADE_GROUP_CURVE) {
      return !isNeutralCurve(curveOf(this.vm.curves, this.curveChannel as CurveChannel));
    }
    if (this.gradeGroup === 1) return this.lggGroupActive(lggGroupOfKnob(this.knobIndex()));
    if (this.gradeGroup === 3) return !isNeutralHslBand(this.vm.hsl, this.knobIndex());
    // v0.59.17：平衡组「重置」只判当前区的 3 个键。
    if (this.gradeGroup === GRADE_GROUP_BALANCE) {
      return !isNeutralBalanceZone(this.vm.grade, BALANCE_ZONES[this.knobIndex()]);
    }
    // v0.59.16：基础组「重置」只判基础键；平衡组另起判据，避免误清。
    return !isNeutralGradeBase(this.vm.grade);
  }

  /** 重置只作用于当前子页（基础十二键 / LGG 当前组 / HSL 当前带 / 曲线当前通道）。 */
  private resetGradeScope(): void {
    if (!this.tapAllowed('grade:reset')) return;
    if (this.gradeGroup === GRADE_GROUP_CURVE) {
      this.vm.resetCurveChannel(this.curveChannel as CurveChannel);
      return;
    }
    if (this.gradeGroup === 1) {
      this.vm.resetLgg(lggGroupOfKnob(this.knobIndex()));
      return;
    }
    if (this.gradeGroup === 3) {
      // 审计 J：v0.46.0 起 HSL 的二级 chip = 色带（`gradeSecondLabels()` 返回 8 个带），
      // `knobIndex()` 本身就是带号；旧的 `/ 3` 是「8 带 × 3 属性 = 24 颗 chip」时代的换算。
      this.vm.resetHsl(this.knobIndex());
      return;
    }
    if (this.gradeGroup === GRADE_GROUP_BALANCE) {
      // v0.59.17：只清当前区的 3 个键（区 = 二级 chip），三次改草稿后只提交一次。
      const zone = BALANCE_ZONES[this.knobIndex()];
      for (let a = 0; a < BALANCE_ATTRS.length; a++) {
        const key = balanceKeyOf(zone, BALANCE_ATTRS[a]);
        this.vm.setGradeDraft(key, neutralOf(key));
      }
      this.vm.commitGrade();
      return;
    }
    for (let i = 0; i < GRADE_SPECS.length; i++) {
      this.vm.setGradeDraft(GRADE_SPECS[i].key as GradeKey, 0);
    }
    // v0.59.13：暗角范围的中性是 50，不是 0——上面那一圈按 0 清完后单独把它放回 50，
    // 两次都只改草稿，下面 commitGrade() 只提交一次（拖回 50 时 sameGrade 直接短路）。
    this.vm.setGradeDraft('vignette_mid', 50);
    this.vm.commitGrade();
  }

  /**
   * chip 是否选中。★必须在 `pillChip()` **内部**读状态：ForEach 复用同 key 的节点时
   * 不会重新执行 item generator，把 boolean 当参数传进来会永远停在首帧（v0.43.0 踩到：
   * 第二排视觉停在「温度」而标题已换「对比」）。
   * `kind`：0 = 第一排分组，1 = 第二排参数，2 = 材料页子切换（同一套描边语言）。
   */
  private pillOn(kind: number, index: number, label: string): boolean {
    if (kind === 0) return this.gradeGroup === index;
    if (kind === 2) return this.materialSub === index;
    // v0.44.2：印相 / 前期的参数 chip 也走这套胶囊（高 28vp，与调色一致）。
    if (kind === 3) return this.deckChip === chipKeyOf(label);
    // v0.44.5 / FR-126：前期上排「类别」。
    if (kind === 4) return this.shootCat === index;
    // v0.45.0 / FR-130：印相上排「类别」。
    if (kind === 5) return this.printCat === index;
    // v0.46.0：调色曲线通道（RGB / R / G / B）。
    if (kind === 6) return this.curveChannel === CURVE_CHANNELS[index];
    // v0.46.0：背印子项（开关 / 格式 / 位置 / 字号 / 亮度）。
    if (kind === 7) return this.imprintSub === index;
    // v0.49.0：135 半格双帧开关（复用同一套胶囊样式）。
    if (kind === 8) return this.vm.frame.overscan_pair;
    // v0.56.6 / FR-196：胶片品牌二级筛选（按 label 记状态，不是下标——品牌顺序由数据决定）。
    if (kind === 9) return this.filmBrandFilter === label;
    return this.knobIndex() === index;
  }

  /**
   * 调色页统一的胶囊 chip（v0.43.0）。第一排分组与第二排参数选择**只准**用这一个。
   * 选中 = 1vp #F2F2F2 描边 + 白字 + 6% 白底；未选中 = 18% 白描边 + #A1A1A6 字 + 透明底。
   */
  @Builder
  pillChip(label: string, index: number, kind: number, onTap: () => void, disabled: boolean) {
    Text(label)
      .fontFamily(FONT_FAMILY)
      .fontSize(PILL_FONT)
      .fontColor(this.pillOn(kind, index, label) ? pillTextOn() : pillTextOff())
      .height(PILL_H)
      .padding({ left: PILL_PAD, right: PILL_PAD })
      .borderRadius(PILL_R)
      .backgroundColor(this.pillOn(kind, index, label) ? pillFillOn() : pillFillOff())
      .border({ width: 1, color: this.pillOn(kind, index, label) ? pillLineOn() : pillLineOff() })
      .textAlign(TextAlign.Center)
      .maxLines(1)
      // 置灰但保留热区（44vp 高）：点击只解释原因，不改变任何参数。
      // v0.59.35：无胶片下耦合/耦合量/画幅与颗粒/光晕一致（0.35 灰），点击只提示。
      .opacity(this.shootPillLocked(kind, label) ? 0.35 : (disabled ? 0.4 : 1))
      .enabled(!disabled)
      .responseRegion({ x: 0, y: -8, width: '100%', height: 44 })
      .onClick(() => {
        if (this.shootPillLocked(kind, label)) {
          promptAction.showToast({ message: '需要选择胶片' });
          return;
        }
        if (!disabled) onTap();
      })
  }

  /**
   * v0.45.1 / FR-131：类别行的紧凑胶囊（前期 8 项 / 印相 6 项必须**一屏全部可见**）。
   * 普通 `pillChip` 是 12fp + 10vp 内边距 + 8vp 间距，8 项合计 ≈448vp > 可用的 345vp，
   * 「旋转 / 裁切」会被推出屏幕。这里统一降为 10fp + 7vp 内边距 + 4vp 间距，
   * 实测 8 项合计 ≈330vp（最后一项 right ≈ 屏宽 − 26vp），不再横滑。
   */
  @Builder
  catChip(label: string, index: number, kind: number, onTap: () => void) {
    Text(label)
      .fontFamily(FONT_FAMILY)
      .fontSize(10)
      .fontColor(this.pillOn(kind, index, label) ? pillTextOn() : pillTextOff())
      .height(PILL_H)
      .padding({ left: 7, right: 7 })
      .borderRadius(PILL_R)
      .backgroundColor(this.pillOn(kind, index, label) ? pillFillOn() : pillFillOff())
      .border({ width: 1, color: this.pillOn(kind, index, label) ? pillLineOn() : pillLineOff() })
      .textAlign(TextAlign.Center)
      .maxLines(1)
      .responseRegion({ x: 0, y: -8, width: '100%', height: 44 })
      .onClick(() => {
        onTap();
      })
  }

  /**
   * 调色页一级行末尾的「重置」：纯文字（不描边、不成圆），与「选中」的圆钮不同形——
   * 动作不是参数（设计文档 §4）。当前子页有改动时用主文字色，没改动时退成次级文字色。
   * 视觉 44×28，热区 44×44（上下各外扩 8vp，仍在 56vp 的行高内）。
   */
  @Builder
  resetChip() {
    Text('重置')
      .fontFamily(FONT_FAMILY)
      .fontSize(PILL_FONT)
      .fontColor(this.gradeScopeChanged() ? DARK.textPrimary : DARK.textSecondary)
      .height(PILL_H)
      .constraintSize({ minWidth: 44 })
      .padding({ left: 8, right: 8 })
      .textAlign(TextAlign.Center)
      .accessibilityText('重置当前调色分项')
      .responseRegion({ x: 0, y: -8, width: '100%', height: 44 })
      .onClick(() => {
        this.resetGradeScope();
      })
  }

  /**
   * v0.44.2：印相 / 前期的参数 chip 行——与调色页第二级 chip 同规格（`PILL_H = 28`）。
   * 原来这两页的 chip 行是照片底部的 56vp 图标行；统一后参数区结构 =
   * 28（chip 行）+ 8（PILL_GAP）+ 46（参数行），三页像素级一致。
   */
  /**
   * v0.44.3 参数行一致性：chip 行左右各 16vp 的「透明 → 底色」渐隐，提示还能继续横滑。
   * 只画不接触摸（整棵子树 `HitTestMode.None`，见 EdgeFade 文件头的踩坑记录），
   * 不做「是否真能滚动」的动态判断——固定压一层，视觉代价只有边缘 16vp。
   */
  /** 单杆调色（基础 / LGG / HSL）：标题 + 「!」在上，参数 chip 在下。 */
  @Builder
  gradeBody() {
    Column() {
      PrintSlider({
        compact: true,
        rowMode: true,
        spec: this.gradeKnobSpec(),
        value: this.gradeKnobValue(),
        // v0.59.13：暗角范围的中性是 50，不是 0——双击归零要回到该键自己的中性值。
        neutralUi: this.gradeGroup === 0 || this.gradeGroup === GRADE_GROUP_BALANCE
          ? neutralOf(this.gradeKnobKey()) : 0,
        valueText: this.gradeKnobValueText(),
        onDraft: (value: number) => {
          this.setGradeKnobDraft(value);
        },
        onCommit: () => {
          this.vm.commitGrade();
        }
      })
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
  }

  /**
   * G9：前期 › 光学 的二级 chip 动态多两项。非 RAW 源（8bit / 真正 16bit TIFF）不显示，
   * 也不改 `model/shootCategories.ets` 的静态表——那张表被别的页签与说明页共用。
   */
  private shootChipsDynamic(): string[] {
    const base: string[] = shootChipsOf(this.shootCat).slice();
    if (this.vm.rawSource && SHOOT_CATEGORY_LABELS[this.shootCat] === '光学') {
      base.push('白平衡');
      base.push('色调');
    }
    return base;
  }

  /** 色温滑杆的显示值：temp=0（相机）停在日光参考位，读数单独显示「相机」。 */
  private rawWbTempUi(): number {
    return this.vm.rawWbTemp > 0 ? this.vm.rawWbTemp : RAW_WB_UI_DEFAULT_TEMP;
  }

  private rawWbTempText(): string {
    if (this.wbBusy) return '解码…';
    return this.vm.rawWbTemp > 0 ? `${this.vm.rawWbTemp} K` : '相机';
  }

  private rawWbTintText(): string {
    if (this.wbBusy) return '解码…';
    const tint = this.vm.rawWbTint;
    return tint > 0 ? `+${tint}` : `${tint}`;
  }

  /** 拖动只改 VM 显示值；松手后 400 ms 内只保留最后一次，串行排队重解码。 */
  private onRawWbDraft(temp: number, tint: number): void {
    this.vm.setRawWbDraft(temp, tint);
  }

  private commitRawWb(): void {
    if (!this.vm.rawSource) return;
    if (this.wbTimer >= 0) clearTimeout(this.wbTimer);
    const seq = ++this.wbSeq;
    this.wbTimer = setTimeout(() => {
      this.wbTimer = -1;
      // 串行链：前一次还没解完时，这一次排队等它；执行时若已有更新的 seq 就直接作废。
      this.wbChain = this.wbChain.then(() => this.runRawWb(seq)).catch(() => {
        // runRawWb 自己处理错误；链本身不能断。
      });
    }, 400);
  }

  /**
   * 重解码一次 RAW 并替换会话输入。
   *
   * 并发/防抖约定：
   * - `wbSeq` 是版本号，解码前后各比一次；旧任务的结果 `disposePrepared()` 后丢弃；
   * - `wbChain` 串行化，避免两次 LibRaw 同时写同一个 preview 临时文件；
   * - 解码在 taskpool（`prepareRawNative`），UI 线程只 await；离开页面立即作废。
   */
  private async runRawWb(seq: number): Promise<void> {
    if (seq !== this.wbSeq || this.leaving || !this.vm.rawSource) return;
    const id = this.openedProjectId;
    const context = getContext(this) as common.UIAbilityContext;
    const logPath = `${context.filesDir}/latent.log`;
    const store = projectStore(context, logPath);
    const rawPath = `${store.rootDir}/${id}/source.tif`;
    const wb: RawWb = this.vm.rawWb();
    if (id.length === 0 || !fs.accessSync(rawPath)) {
      LogService.append(logPath, 'raw-wb',
        `skip id=${id} reason=${id.length === 0 ? 'no-project' : 'source-missing'}`);
      return;
    }
    this.wbBusy = true;
    let prepared: PreparedImage | null = null;
    try {
      prepared = await prepareRaw(context, rawPath, logPath, openPixelBudget(), wb);
      // 解码期间用户又拖了 / 离开页面：这个结果已经不是最后一次，还掉缓冲。
      if (seq !== this.wbSeq || this.leaving) {
        await disposePrepared(prepared);
        LogService.append(logPath, 'raw-wb', `discard seq=${seq}/${this.wbSeq} wb=${wb.temp}K/${wb.tint}`);
        return;
      }
      const decodedWb = normalizeRawWb(wb);
      LogService.append(logPath, 'raw-wb',
        `apply id=${id} seq=${seq} wb=${decodedWb.temp > 0 ? `${decodedWb.temp}K/${decodedWb.tint}` : `camera/${decodedWb.tint}`} ` +
          `out=${prepared.width}x${prepared.height}`);
      await this.vm.replacePreparedForRawWb(prepared);
      prepared = null;   // 所有权已交给 VM
    } catch (error) {
      if (prepared !== null) await disposePrepared(prepared);
      LogService.append(logPath, 'raw-wb',
        `FAILED seq=${seq} error=${error instanceof Error ? error.message : `${error}`}`);
      if (!this.leaving) promptAction.showToast({ message: '白平衡解码失败，已保留上一版' });
    } finally {
      if (seq === this.wbSeq) this.wbBusy = false;
    }
  }

  @Builder
  shootDeck() {
    // ★ 2026-11-04 用户要求：**一个 chip 只管一件事**。
    //   「颗粒」与「分层颗粒」拆成两个按钮；
    //   「光晕」打开后才出现「光晕量」「光晕提升」，关了就隐藏；
    //   耦合 / 宽容度同理。这样每个 chip 的内容高度一致，切 chip 时照片不会被顶动。
    Column() {
      if (this.deckChip === CHIP_GRAIN) {
        this.shootSwitchRow('颗粒', 'grain_active', '银盐颗粒 · 重建 +0.6 s')
      } else if (this.deckChip === CHIP_GRAIN_AMOUNT) {
        this.shootSlider('grain_amount', 1)
      } else if (this.deckChip === CHIP_GRAIN_SUBLAYERS) {
        this.shootSwitchRow('分层颗粒', 'grain_sublayers_active', '按银盐层深度分层')
      } else if (this.deckChip === CHIP_HALATION) {
        this.shootSwitchRow('光晕', 'halation_active', '高光溢出到感光层')
      } else if (this.deckChip === CHIP_HALATION_AMOUNT) {
        this.shootSlider('halation_amount', 0.35)
      } else if (this.deckChip === CHIP_HALATION_BOOST) {
        this.shootSlider('halation_boost_ev', 0)
      } else if (this.deckChip === CHIP_HALATION_SCATTER) {
        this.shootSlider('halation_scatter_amount', 1)
      } else if (this.deckChip === CHIP_ANTIHALATION) {
        this.shootSwitchRow('去防光晕层', 'antihalation_removed', '背反射光晕 · 重建 +1.1 s')
      } else if (this.deckChip === CHIP_COUPLERS) {
        this.shootSwitchRow('DIR 耦合', 'dir_couplers_active', '层间抑制 · 影响饱和')
      } else if (this.deckChip === CHIP_COUPLERS_AMOUNT) {
        this.shootSlider('dir_couplers_amount', 1)
      } else if (this.deckChip === CHIP_LATITUDE) {
        this.shootSwitchRow('宽容度', 'scene_latitude_active', '场景动态范围收容 · 重建 +0.4 s')
        // FR-14（M4）：一键测量放在开关下面——测完就是一次 SHOOT 提交，
        // 而「宽容度」打开时这两个控件是一回事，分开两个 chip 会多一次跳转。
        this.latitudeMeasureRow()
      } else if (this.deckChip === CHIP_LATITUDE_HIGH) {
        this.shootSlider('scene_latitude_highlight_room', 1.5)
      } else if (this.deckChip === CHIP_LATITUDE_SHADOW) {
        this.shootSlider('scene_latitude_shadow_room', 1)
      } else if (this.deckChip === CHIP_LATITUDE_ROLLOFF) {
        this.shootSlider('scene_latitude_rolloff', 2)
      } else if (this.deckChip === CHIP_EXPOSURE_COMP) {
        this.shootSlider('exposure_compensation_ev', 0)
      } else if (this.deckChip === CHIP_DENSITY_GAMMA) {
        this.shootSlider('density_curve_gamma', 1)
      } else if (this.deckChip === CHIP_LENS_BLUR) {
        this.shootSlider('lens_blur_um', 0)
      } else if (this.deckChip === CHIP_FORMAT) {
        // v0.48.0：画幅长边（mm）决定颗粒尺度；三颗预设覆盖 135 / 120 / 4×5。
        this.filmFormatRow()
      } else if (this.deckChip === CHIP_METERING) {
        // v0.48.0：自动测光方法（引擎 7 枚举，默认 center_weighted）。
        this.exposureMethodRow()
      } else if (this.deckChip === CHIP_OVERSCAN_F) {
        // v0.48.0：0 = 按 f/5.6 自动；滑杆显示当前值。
        this.shootSlider('overscan_f_number', 0)
      } else if (this.deckChip === CHIP_EDR) {
        // v0.49.x：EDR 是印相层布尔键（extended_dynamic_range），默认关；
        // 相纸没有 edr_tone_map 标定时引擎会直接报错，副标题写清楚。
        this.shootSwitchRow('高动态范围', 'extended_dynamic_range', '10-bit 高光 · 需相纸 EDR 标定')
      } else if (this.deckChip === CHIP_CAMERA_FILTER) {
        // v0.52.x：镜头彩色滤镜（Wratten），只走 SHOOT 层，不需要重建几何。
        this.cameraFilterRow()
      } else if (this.deckChip === CHIP_RAW_WB_TEMP) {
        // G9：RAW 解码白平衡。temp=0 = 相机；拖动/长按归零都走重解码（不是引擎参数）。
        this.rawWbTempSlider()
      } else if (this.deckChip === CHIP_RAW_WB_TINT) {
        this.rawWbTintSlider()
      } else if (this.deckChip === CHIP_LOCAL_ACTIVE) {
        this.switchRow('局部调整', '只调整蒙版内的亮度与颜色 · 需重建', this.vm.localOn(), (on: boolean) => {
          this.vm.setLocalActive(on);
          this.vm.commitLocal();
        })
      } else if (this.deckChip === CHIP_LOCAL_LINEAR || this.deckChip === CHIP_LOCAL_RADIAL) {
        this.localShapePanel()
      } else if (this.deckChip === CHIP_LOCAL_ANGLE) {
        if (!localAngleEnabled(this.vm.localShape())) {
          this.localAngleDisabledRow()
        } else {
          this.localSlider('angle')
        }
      } else if (this.deckChip === CHIP_LOCAL_EV) {
        this.localSlider('ev')
      } else if (this.deckChip === CHIP_LOCAL_TEMP) {
        this.localSlider('temp')
      } else if (this.deckChip === CHIP_LOCAL_SAT) {
        this.localSlider('sat')
      } else if (this.deckChip === CHIP_LOCAL_CENTER_X) {
        this.localSlider('centerX')
      } else if (this.deckChip === CHIP_LOCAL_CENTER_Y) {
        this.localSlider('centerY')
      } else if (this.deckChip === CHIP_LOCAL_LENGTH) {
        this.localSlider('length')
      } else if (this.deckChip === CHIP_LOCAL_FEATHER) {
        this.localSlider('feather')
      } else if (this.deckChip === CHIP_IMPRINT) {
        // v0.46.0 / FR-135：背印改成内联（二级药丸 开关/格式/位置/字号/亮度 + 内容槽）。
        this.imprintContent()
      } else if (this.deckChip === CHIP_CROP) {
        // v0.46.0 / FR-131：裁切内联，参数区放取消 / 应用裁切 / 重置。
        this.cropActions()
      } else if (this.deckChip === CHIP_PERSPECTIVE) {
        // v0.56.0 / A2：透视内联，参数区放取消 / 应用透视 / 重置。
        this.perspActions()
      } else if (this.deckChip === CHIP_ROTATE) {
        this.rotatePanel()
      } else {
        Text('选一项开始调节')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
          .width('100%')
      }
    }
    .width('100%')
  }

  /** 一个开关 chip：只提交开关本身。 */
  @Builder
  shootSwitchRow(label: string, key: ShootKey, note: string) {
    this.switchRow(label, note, this.vm.shootValue(key) !== 0, (on: boolean) => {
      this.commitShootSwitch(key, on);
    })
  }

  /** 印相层的开关 chip（v0.34.0）：走 setPrintSwitch + commitPrint，与其他印相控件同一条重印路径。 */
  @Builder
  printSwitchRow(label: string, key: PrintToggleKey, note: string) {
    this.switchRow(label, note, this.vm.printSwitch(key), (on: boolean) => {
      this.vm.setPrintSwitch(key, on);
      this.vm.commitPrint();
    })
  }

  /**
   * FR-14「一键测量场景」：一行可点的按钮（与开关行等高，切 chip 不会把照片顶动）。
   * 测过一次就变「撤销测量」——回退不靠撤销栈，而是 VM 里存下的改前值，
   * 因为 undo 快照不含引擎解出来的 knee。
   */
  @Builder
  latitudeMeasureRow() {
    Row({ space: SPACE.m }) {
      Column({ space: 2 }) {
        Text(this.vm.latitudeMeasured ? '撤销测量' : '一键测量场景')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.captionSize)
          .fontColor(this.vm.latitudeMeasured ? DARK.textPrimary : DARK.accentInk)
        Text(this.vm.latitudeMeasured ? '恢复测量前的宽容度' : '按当前照片测宽容度，可撤销')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
          .maxLines(1)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Text(this.vm.latitudeBusy ? '测量中…' : (this.vm.latitudeMeasured ? '恢复' : '测量'))
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(this.vm.latitudeBusy ? DARK.textTertiary : DARK.accentInk)
    }
    .width('100%')
    .height(40)
    .responseRegion({ x: 0, y: -2, width: '100%', height: 44 })
    .onClick(() => {
      if (!this.tapAllowed('latitude')) return;
      this.onLatitudeTap();
    })
  }

  /**
   * 测量 / 撤销的派发。两个调用都要 0.4～0.6 s，期间靠 `latitudeBusy` 顶住连点；
   * 结果由 VM 写进 `notice`（状态行，见 `statusLine()`），这里不等。
   */
  private onLatitudeTap(): void {
    if (this.vm.latitudeBusy) return;
    if (this.vm.latitudeMeasured) {
      this.vm.undoLatitude();
    } else {
      this.vm.measureLatitude();
    }
  }

  /**
   * 局部调整形状：两个互斥 chip（线性渐变 / 圆形渐变）。
   * 视觉 36vp，热区 44×44；选中态用琥珀字 + 描边，未选中用次级文字。
   * 显示的是 VM 里的真实 shape，而不是 deckChip——切到「局部曝光」时形状仍然一眼可见。
   */
  @Builder
  localShapePanel() {
    Row({ space: SPACE.m }) {
      this.localShapeChip(LOCAL_SHAPE_LABELS[0], LOCAL_SHAPE_LINEAR)
      this.localShapeChip(LOCAL_SHAPE_LABELS[1], LOCAL_SHAPE_RADIAL)
    }
    .width('100%')
    .height(40)
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  localShapeChip(label: string, shape: number) {
    Text(label)
      .fontFamily(FONT_FAMILY)
      .fontSize(TYPE.captionSize)
      .fontColor(this.vm.localShape() === shape ? DARK.accentInk : DARK.textSecondary)
      .textAlign(TextAlign.Center)
      .layoutWeight(1)
      .height(36)
      .borderRadius(RADIUS.control)
      .border({
        width: 1,
        color: this.vm.localShape() === shape ? DARK.accentInk : DARK.lineStrong
      })
      .backgroundColor(this.vm.localShape() === shape ? DARK.accentGhost : DARK.wash)
      .responseRegion({ x: 0, y: -4, width: '100%', height: 44 })
      .onClick(() => {
        this.vm.setLocalShape(shape);
        this.vm.commitLocal();
      })
  }

  /** 圆形渐变用中心 + 半径 + 羽化，不用角度：滑杆位置改画一行灰字，布局不跳。 */
  @Builder
  localAngleDisabledRow() {
    Row({ space: SPACE.m }) {
      Text('圆形不需要方向')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.captionSize)
        .fontColor(DARK.textTertiary)
        .layoutWeight(1)
      Text(`${this.vm.localValue('angle').toFixed(0)}°`)
        .fontFamily(FONT_TABULAR)
        .fontFeature(FONT_TABULAR)
        .fontSize(TYPE.captionSize)
        .fontColor(DARK.textTertiary)
    }
    .width('100%')
    .height(40)
    .opacity(0.55)
    .alignItems(VerticalAlign.Center)
  }

  /** 局部调整的六个滑杆：UI 单位 = 引擎单位，读数由 `localValueText` 转百分比/EV。 */
  @Builder
  localSlider(key: LocalAdjustSliderKey) {
    PrintSlider({
      compact: true,
      rowMode: true,
      spec: localSpecOf(key),
      value: this.vm.localValue(key),
      neutralUi: this.vm.localNeutral(key),
      valueText: localValueText(key, this.vm.localValue(key)),
      onDraft: (value: number) => {
        this.vm.setLocalDraft(key, value);
      },
      onCommit: () => {
        this.vm.commitLocal();
      }
    })
  }

  /** G9：RAW 色温（2000–12000K / step 50；temp=0 时读数显示「相机」）。 */
  @Builder
  rawWbTempSlider() {
    PrintSlider({
      compact: true,
      rowMode: true,
      spec: RAW_WB_TEMP_SPEC,
      value: this.rawWbTempUi(),
      // 长按/双击「归零」回到相机白平衡，而不是 2000K。
      neutralUi: 0,
      valueText: this.rawWbTempText(),
      onDraft: (value: number) => {
        this.onRawWbDraft(value, this.vm.rawWbTint);
      },
      onCommit: () => {
        this.commitRawWb();
      }
    })
  }

  /** G9：RAW 色调（−100…100 / step 1；正偏绿、负偏品红）。 */
  @Builder
  rawWbTintSlider() {
    PrintSlider({
      compact: true,
      rowMode: true,
      spec: RAW_WB_TINT_SPEC,
      value: this.vm.rawWbTint,
      neutralUi: 0,
      valueText: this.rawWbTintText(),
      onDraft: (value: number) => {
        this.onRawWbDraft(this.vm.rawWbTemp, value);
      },
      onCommit: () => {
        this.commitRawWb();
      }
    })
  }

  /** 一个滑杆 chip：只提交这一个参数。 */
  @Builder
  shootSlider(key: ShootKey, neutralUi: number) {
    PrintSlider({
      compact: true,
      rowMode: true,
      spec: this.shootSpecFor(key),
      value: this.vm.shootValue(key),
      neutralUi: neutralUi,
      onDraft: (value: number) => {
        this.vm.setShootDraft(key, value);
      },
      onCommit: () => {
        this.vm.commitShoot();
      }
    })
  }

  /**
   * v0.44.4：开关行不再重复参数名——参数名与「!」已在参数区最上面的标题行（paramTitle）。
   * 这里只留说明短句 + 开关，高度仍是 40vp，切 chip 时照片不被顶动。
   */
  @Builder
  switchRow(label: string, note: string, on: boolean, onChange: (on: boolean) => void) {
    Row({ space: SPACE.m }) {
      Text(note)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.captionSize)
        .fontColor(DARK.textSecondary)
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      Toggle({ type: ToggleType.Switch, isOn: on })
        .selectedColor(DARK.accent)
        .onChange((value: boolean) => {
          onChange(value);
        })
    }
    .width('100%')
    .height(40)
  }

  // ── v0.32.0 日期背印（§2）─────────────────────────────────────────────
  //  引擎键（engine-ohos/upstream/engine/src/pipeline/overscan.cpp 的 date_imprint 段）：
  //    date_imprint_active / date_imprint_text / date_imprint_style(lcd|dots|data)
  //    date_imprint_corner(br|bl|tr|tl) / date_imprint_size(0.4–3.0) / date_imprint_ev(-2–8)
  //  ★ 颜色**没有键**：字色由胶片自身的 date_rgb 决定（Portra 暖橙、E100 紫色…），
  //   所以这里不摆一个假的「颜色」控件。
  //  ★ style=dots/data 引擎支持，但 model/frameParams.ets 的 asStyle() 只能产出 lcd，
  //   本页不许改那个文件 → 本版只暴露 lcd 面的三种**日期写法**，已在报告 §2 记缺口。
  /** 三种日期写法都用 lcd 七段能画的字符（数字/空格/撇号），否则引擎直接跳过该字。 */
  private datePresets(): string[] {
    return [DEFAULT_DATE_TEXT, "'26 09 28", '26 9 28'];
  }

  /** v0.45.4 / FR-134：每个日期写法下方的 11fp 快捷说明（用途 / 快慢），与 datePresets() 同序。 */
  private dateFormatHints(): string[] {
    return ['默认 · 快', '补零 · 规整', '无撇号 · 简洁'];
  }

  private dateCornerIds(): string[] {
    return ['br', 'bl', 'tr', 'tl'];
  }

  private dateCornerLabels(): string[] {
    return ['右下', '左下', '右上', '左上'];
  }

  /** 引擎 in-frame 字形高 h = 1.3 × k mm（lcd 面）→ 0.7 / 1.0 / 1.6 ≈ 0.9 / 1.3 / 2.1 mm。 */
  private dateSizePresets(): number[] {
    return [0.7, 1.0, 1.6];
  }

  private dateSizeLabels(): string[] {
    return ['小', '中', '大'];
  }

  /** 曝光 e = kMidGrey × 2^ev：ev 3.5 是白字基准，1.5 发灰、5.5 烛死（片边也更咬）。 */
  private dateEvPresets(): number[] {
    return [1.5, 3.5, 5.5];
  }

  private dateEvLabels(): string[] {
    return ['暗', '标准', '亮'];
  }

  /** 没写字时给个看的见的默认值（引擎拿空串不画）。 */
  private imprintText(): string {
    const text: string = this.vm.frame.date_imprint_text;
    return text.length > 0 ? text : DEFAULT_DATE_TEXT;
  }

  private imprintSummary(): string {
    if (!this.vm.frameOn('date_imprint_active')) {
      return this.vm.frameSupported ? '片边日期字码 · 可设格式/位置/字号' : '当前引擎未启用背印';
    }
    const corners: string[] = this.dateCornerIds();
    const corner: number = corners.indexOf(this.vm.frame.date_imprint_corner);
    const sizes: number[] = this.dateSizePresets();
    const size: number = sizes.indexOf(this.vm.frame.date_imprint_size);
    return `${this.imprintText()} · ${corner >= 0 ? this.dateCornerLabels()[corner] : '右下'} · ` +
      `${size >= 0 ? this.dateSizeLabels()[size] : '中'}`;
  }

  /** v0.46.0 / FR-135：背印二级药丸行 = 开关 / 格式 / 位置 / 字号 / 亮度。 */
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
      // v0.54.0 审计：28vp 开关药丸热区外扩到 44vp。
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
          this.pillChip(label, index, 7, () => {
            this.imprintSub = index;
          }, false)
        }
      }, (label: string) => `is:${label}`)
    }
    .width('100%')
    .height(PILL_ROW_H)
    .alignItems(VerticalAlign.Center)
  }

  /** 背印内容槽（64vp）：开关摘要 / 3 张格式卡 / 位置 / 字号 / 亮度。 */
  @Builder
  imprintContent() {
    if (this.imprintSub === 0) {
      this.switchRow('日期背印', this.imprintSummary(),
        this.vm.frameOn('date_imprint_active'), (on: boolean) => {
          if (!this.tapAllowed('imprint:switch:row')) return;
          this.vm.setFrameDraft('date_imprint_active', on);
          if (on && this.vm.frame.date_imprint_text.length === 0) {
            this.vm.setFrameDraft('date_imprint_text', DEFAULT_DATE_TEXT);
          }
          this.vm.commitFrame();
        })
    } else if (this.imprintSub === 1) {
      Row({ space: PILL_GAP }) {
        ForEach(this.imprintFormats(), (fmt: FrameFormat, index: number) => {
          this.imprintFormatCard(fmt, index)
        }, (fmt: FrameFormat) => fmt.id)
      }
      .width('100%')
      .height(64)
      .alignItems(VerticalAlign.Center)
    } else if (this.imprintSub === 2) {
      // v0.48.0：位置 = 画面内四角 + 片边（frame / rebate）同一行横滑。
      this.imprintPlacementRow()
    } else if (this.imprintSub === 3) {
      this.imprintOptionRow(this.dateSizeLabels(),
        this.dateSizePresets().indexOf(this.vm.frame.date_imprint_size), (index: number) => {
          this.commitImprint('date_imprint_size', this.dateSizePresets()[index]);
        })
    } else if (this.imprintSub === 4) {
      this.imprintOptionRow(this.dateEvLabels(),
        this.dateEvPresets().indexOf(this.vm.frame.date_imprint_ev), (index: number) => {
          this.commitImprint('date_imprint_ev', this.dateEvPresets()[index]);
        })
    } else {
      // v0.48.0：边距（水平 / 垂直 mm）两支滑杆放半屏浮层，槽内给摘要 + 设置入口。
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
            this.fadeLayer(() => {
              this.imprintOpen = true;
            });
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
        ForEach(this.dateCornerIds(), (id: string, index: number) => {
          this.imprintChip(this.dateCornerLabels()[index],
            this.vm.frame.date_imprint_placement === 'frame' && this.vm.frame.date_imprint_corner === id,
            () => {
              // 选四角 = 回到片门内（frame）；否则上一步选了「片边」时，
              // corner 改了也不会离开片基上的 rebate 位置，看起来像没反应。
              this.vm.setFrameDraft('date_imprint_placement', 'frame');
              this.commitImprint('date_imprint_corner', id);
            })
        }, (id: string) => `pc:${id}`)
        this.imprintChip('片边', this.vm.frame.date_imprint_placement === 'rebate', () => {
          this.commitImprint('date_imprint_placement', 'rebate');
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
      Text(this.imprintFormatName(fmt))
        .fontFamily(FONT_FAMILY)
        .fontSize(12)
        // token-exempt：选中底色 pillFill 在父卡片 Column 上（见本 builder 末尾），不在本条链。
        .fontColor(this.imprintFormatOn(fmt) ? DARK.pillText : DARK.textPrimary)
        .maxLines(1)
      Text(`${this.imprintFormatName(fmt)} · 1:${this.ratioText(fmt.ratio)}`)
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

  private imprintFormatName(fmt: FrameFormat): string {
    if (fmt.id === '135_xpan') return 'Xpan';
    if (fmt.id === '135') return '135';
    return fmt.label;
  }

  private imprintFormatOn(fmt: FrameFormat): boolean {
    return this.vm.frame.overscan_format === fmt.id;
  }

  /** 比例文案：≥2 保留两位（2.71 / 2.00 / 3.00），否则一位（1.5 / 1.0）。 */
  private ratioText(ratio: number): string {
    return ratio >= 2 ? ratio.toFixed(2) : ratio.toFixed(1);
  }

  private imprintFormats(): FrameFormat[] {
    const out: FrameFormat[] = [];
    for (let i = 0; i < FRAME_FORMATS.length; i++) {
      const f = FRAME_FORMATS[i];
      if (f.id === '135' || f.id === '135_xpan' || f.id === '120_6x6') out.push(f);
    }
    return out;
  }

  /** 背印某项的提交：写草稿 → 提交 SHOOT（重渲染）→ 关面板（渲染期整页上锁）。 */
  private commitImprint(key: FrameKey, value: number | string): void {
    this.vm.setFrameDraft(key, value);
    this.vm.commitFrame();
    this.fadeLayer(() => {
      this.imprintOpen = false;
    });
  }

  /** v0.48.0：浮层内改背印项不关面板（连续调位置 / 边距）。 */
  private commitFrameValue(key: FrameKey, value: number | string): void {
    this.vm.setFrameDraft(key, value);
    this.vm.commitFrame();
  }

  @Builder
  imprintSettingsRow() {
    Row({ space: SPACE.m }) {
      Column({ space: 2 }) {
        Row({ space: 5 }) {
          Text('格式 · 位置 · 字号')
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.captionSize)
            .fontColor(DARK.textPrimary)
          this.helpBadge('背印格式')
        }
        .alignItems(VerticalAlign.Center)
        Text('引擎按片边日期字码烧在底片上')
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
          if (!this.tapAllowed('imprint:open')) return;
          this.fadeLayer(() => {
            this.imprintOpen = true;
          });
        })
    }
    .width('100%')
    .height(40)
  }

  /** 一枚选项胶囊：没选中就是描边，选中是琥珀填充。 */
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

  /**
   * v0.45.4 / FR-134：两行选项胶囊（背印 → 格式）。
   * 第一行 = 格式本身（日期写法），第二行 = 11fp 灰字快捷说明（用途 / 快慢）。
   * minWidth 96：三颗并排 = 3×96 + 2×8 = 304 ≤ 328（360vp 屏 − pageH 两侧），不挤不截断。
   */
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
        .fontSize(11)
        .lineHeight(14)
        .fontColor(selected ? DARK.onAccent : DARK.textTertiary)
        .maxLines(1)
        .textAlign(TextAlign.Center)
    }
    .constraintSize({ minWidth: 96 })
    .padding({ left: SPACE.s, right: SPACE.s, top: 5, bottom: 5 })
    .borderRadius(RADIUS.pill)
    .backgroundColor(selected ? DARK.accent : DARK.wash)
    .border({ width: 1, color: selected ? DARK.accentInk : DARK.lineStrong })
    // v0.54.0 审计：约 38vp 高的格式卡，热区补到 44vp。
    .responseRegion({ x: 0, y: -3, width: '100%', height: 44 })
    .onClick(() => {
      if (!this.tapAllowed(`imprint:${label}`)) return;
      onTap();
    })
  }

  @Builder
  imprintGroupTitle(title: string, help: string) {
    Row({ space: 5 }) {
      Text(title)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textTertiary)
      if (this.hasHelp(help)) {
        this.helpBadge(help)
      }
    }
    .width('100%')
    .margin({ top: SPACE.s })
  }

  /**
   * 背印设置面板（半屏浮层）。
   * 不用 `.bindSheet`：说明弹框（helpSheet）也是 bindSheet，两层 sheet 会抢同一个槽位；
   * 自己画一层反而能盖上它。每次改动都 commit + 关闭——因为渲染期整页上锁（§1）。
   */
  @Builder
  imprintLayer() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(DARK.overlay)
        .onClick(() => {
          this.fadeLayer(() => {
            this.imprintOpen = false;
          });
        })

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
              this.fadeLayer(() => {
                this.imprintOpen = false;
              });
            })
        }
        .width('100%')

        this.imprintGroupTitle('格式', '背印格式')
        Row({ space: SPACE.s }) {
          ForEach(this.datePresets(), (value: string, index: number) => {
            // v0.45.4 / FR-134：两行 chip（格式名 + 快捷说明），minWidth 96。
            this.imprintChip2(value, this.dateFormatHints()[index],
              this.imprintText() === value, () => {
                this.commitImprint('date_imprint_text', value);
              })
          }, (value: string) => value)
        }
        .width('100%')

        this.imprintGroupTitle('位置', '背印位置')
        Row({ space: SPACE.s }) {
          ForEach(this.dateCornerIds(), (id: string, index: number) => {
            this.imprintChip(this.dateCornerLabels()[index],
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
          ForEach(this.dateSizePresets(), (value: number, index: number) => {
            this.imprintChip(this.dateSizeLabels()[index],
              this.vm.frame.date_imprint_size === value, () => {
                this.commitImprint('date_imprint_size', value);
              })
          }, (value: number) => `${value}`)
        }
        .width('100%')

        this.imprintGroupTitle('亮度', '背印亮度')
        Row({ space: SPACE.s }) {
          ForEach(this.dateEvPresets(), (value: number, index: number) => {
            this.imprintChip(this.dateEvLabels()[index],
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
      .padding({ left: SPACE.pageH, right: SPACE.pageH, top: SPACE.l, bottom: SPACE.xl })
      .backgroundColor(DARK.bgRaised)
      .borderRadius({ topLeft: RADIUS.sheetTop, topRight: RADIUS.sheetTop })
      .border({ width: 1, color: DARK.lineStrong })
    }
    .width('100%')
    .height('100%')
    // v0.59.28：纯透明度开合；状态翻转由 `fadeLayer()` 包 animateTo，否则这条不会播。
    .transition(TransitionEffect.OPACITY.animation({ duration: LAYER_FADE_MS, curve: pageCurve() }))
  }

  /**
   * v0.48.0 / C1-c：配方库浮层。
   * ★ 自绘遮罩，不用 bindSheet（根节点槽位已被参数说明占用，见 materialLayer 注释）。
   * ★ 套用只在页面侧调一次 `vm.applyPreset()`：弹层只产出 applyPlan 的 merged Recipe。
   */
  @Builder
  presetLayer() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(DARK.overlay)
        .onClick(() => {
          this.fadeLayer(() => {
            this.presetOpen = false;
          });
        })

      Column() {
        PresetSheet({
          current: this.vm.currentRecipe(),
          captureThumb: () => this.vm.getPixelMap(),
          onApply: async (recipe: Recipe): Promise<void> => {
            // 一次重建：EditorVM.applyPreset → applyRecipe + rebuildShoot（syncParams 一份 delta）。
            // v0.48.2 M4：await 失败会抛到 PresetSheet，弹层不关闭并显示原因。
            await this.vm.applyPreset(recipe);
          },
          onClose: () => {
            this.fadeLayer(() => {
              this.presetOpen = false;
            });
          }
        })
      }
      .width('100%')
      .backgroundColor(DARK.bgRaised)
      .borderRadius({ topLeft: RADIUS.sheetTop, topRight: RADIUS.sheetTop })
      .padding({ bottom: safeBottomInset() })
    }
    .width('100%')
    .height('100%')
    // v0.59.28：同 imprintLayer（纯透明度，250ms）。
    .transition(TransitionEffect.OPACITY.animation({ duration: LAYER_FADE_MS, curve: pageCurve() }))
  }

  /**
   * 材料详情浮层（v0.33.0）：卡片右上角那颗「!」点开就是它。
   * ★ 用自绘遮罩而不是 `.bindSheet`：本页根节点的 bindSheet 槽位已经被参数说明（helpSheet）占了，
   *   两层 sheet 会互相顶掉（与 imprintLayer 同一条结论，见其注释）。
   * ★ 文案不在这里：全部由 MaterialDetailSheet 去 `model/marketData.ets` 查表，
   *   市场详情与这里的字永远一致。
   */
  @Builder
  materialLayer() {
    Stack({ alignContent: Alignment.Bottom }) {
      // 遮罩与内容是**兄弟**：挂在包着内容的 Column 上时，点内容也会冒泡到遮罩把浮层关掉。
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(DARK.overlay)
        .onClick(() => {
          this.fadeLayer(() => {
            this.materialOpen = false;
          });
        })

      Column() {
        MaterialDetailSheet({
          kind: this.materialKind,
          materialId: this.materialId,
          previewPath: this.materialPreview,
          onClose: () => {
            this.fadeLayer(() => {
              this.materialOpen = false;
            });
          }
        })
      }
      .width('100%')
      .backgroundColor(DARK.bgRaised)
      .borderRadius({ topLeft: RADIUS.sheetTop, topRight: RADIUS.sheetTop })
      .border({ width: 1, color: DARK.lineStrong })
      // 不写死 16：没有手势条的设备上 safeBottomInset 退成最小值，不会多出一条黑带。
      .padding({ bottom: safeBottomInset() })
    }
    .width('100%')
    .height('100%')
    // v0.59.28：用户反馈点卡片右上角「!」时浮层瞬现；纯透明度 250ms 开合。
    .transition(TransitionEffect.OPACITY.animation({ duration: LAYER_FADE_MS, curve: pageCurve() }))
  }

  @Builder
  exportDrop() {
    Column() {
      Text('导出')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textTertiary)
        .width('100%')
        .margin({ bottom: SPACE.xs })

      ForEach(this.exportModes(), (mode: string, index: number) => {
        Row({ space: SPACE.s }) {
          Column()
            .width(8)
            .height(8)
            .borderRadius(4)
            .backgroundColor(this.exportMode === index ? DARK.accent : DARK.lineStrong)
          Text(mode)
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.captionSize)
            .fontColor(DARK.textPrimary)
            .layoutWeight(1)
        }
        .width('100%')
        .height(36)
        .responseRegion({ x: 0, y: -4, width: '100%', height: 44 })
        .onClick(() => {
          if (!this.tapAllowed(`exportMode:${index}`)) return;
          this.exportMode = index;
        })
      }, (mode: string) => mode)

      // v0.34.5 / FR-103：16bit TIFF 的色彩标签。只在选到 TIFF 时出现，行样式与上面
      // 的档位行一致（小圆点 + 主标题 + 副标题），不另造视觉。
      if (this.exportMode === 3) {
        Text('TIFF 色彩标签')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textTertiary)
          .width('100%')
          .margin({ top: SPACE.s, bottom: SPACE.xs })

        ForEach(DI_TAG_ROWS, (row: DiTagRow) => {
          Row({ space: SPACE.s }) {
            Column()
              .width(8)
              .height(8)
              .borderRadius(4)
              .backgroundColor(this.diTagging === row.mode ? DARK.accent : DARK.lineStrong)
            Column({ space: 1 }) {
              Text(row.title)
                .fontFamily(FONT_FAMILY)
                .fontSize(TYPE.captionSize)
                .fontColor(DARK.textPrimary)
              Text(row.sub)
                .fontSize(TYPE.microSize)
                .fontColor(DARK.textTertiary)
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
          .height(40)
          .responseRegion({ x: 0, y: -2, width: '100%', height: 44 })
          .onClick(() => {
            if (!this.tapAllowed(`diTag:${row.mode}`)) return;
            this.pickDiTagging(row.mode);
          })
        }, (row: DiTagRow) => row.mode)
      }

      // 前三档是图库导出，必须是 SaveButton：只有安全控件的点击能拿到一次性临时授权。
      // 安全控件不支持 margin，所以要外垫一层 Column。
      // FR-15 的 DI / LUT 不写图库（staging 后走保存选择器），所以用普通 Button——
      // 否则会假装在建图库资产，实际又没有资产可删。
      if (this.diMode()) {
        Button(this.exportMode === 3 ? '导出 16bit TIFF'
          : (this.exportMode === 4 ? '导出线性 DNG' : '导出 .cube'))
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.onAccent)
          .backgroundColor(DARK.accent)
          .borderRadius(RADIUS.control)
          .height(40)
          .width('100%')
          .margin({ top: SPACE.s })
          .responseRegion({ x: 0, y: -2, width: '100%', height: 44 })
          .onClick(() => {
            if (!this.tapAllowed('export:di')) return;
            this.runDIExport();
          })
      } else {
      Column() {
        SaveButton({ icon: SaveIconStyle.FULL_FILLED, text: SaveDescription.SAVE, buttonType: ButtonType.Normal })
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.captionSize)
          .fontColor(DARK.onAccent)
          .backgroundColor(DARK.accent)
          .borderRadius(RADIUS.control)
          .height(44)
          .width('100%')
          .onClick((event: ClickEvent, result: SaveButtonOnClickResult) => {
            if (result !== SaveButtonOnClickResult.SUCCESS) {
              promptAction.showToast({ message: '保存授权失败，请重试' });
              return;
            }
            if (!this.tapAllowed('export:save')) return;
            this.runExportMode();
          })
      }
      .width('100%')
      .margin({ top: SPACE.s })
      }
      if (!this.diMode()) {
        this.shareDropRow()
      }
    }
    .width(300)
    .padding(SPACE.m)
    .borderRadius(RADIUS.card)
    .backgroundColor(DARK.bgRaised)
    .border({ width: 1, color: DARK.lineStrong })
    .margin({ top: 62, right: SPACE.pageH })
  }

  /** 导出下拉里的分享入口：与「保存」并列，走 prepareShareJpeg（无成片时按需渲染）。 */
  @Builder
  shareDropRow() {
    Text('分享当前成片')
      .fontFamily(FONT_FAMILY)
      .fontSize(TYPE.captionSize)
      .fontColor(DARK.accentInk)
      .height(44)
      .width('100%')
      .textAlign(TextAlign.Center)
      .borderRadius(RADIUS.control)
      .border({ width: 1, color: DARK.accentInk })
      .margin({ top: SPACE.s })
      .onClick(() => {
        this.shareFromMenu();
      })
  }

  /**
   * MA-1：分享必须用当前画面。先走 `prepareShareJpeg()`；VM 在每次参数/材料/几何/
   * 调色/裁切提交后都会 `invalidateShare()`，所以改过参数后这里必然重新渲染。
   */
  private async shareFromMenu(): Promise<void> {
    if (this.shareBusy) return;
    this.shareBusy = true;
    try {
      let uri = this.vm.shareUri;
      let name = this.vm.shareName;
      if (shouldPrepareShare(uri, this.vm.exportState)) {
        const prepared = await this.vm.prepareShareJpeg();
        if (!prepared.ok) {
          promptAction.showToast({ message: `分享准备失败：${prepared.reason}` });
          return;
        }
        uri = prepared.uri;
        name = prepared.name;
        this.vm.shareUri = prepared.uri;
        this.vm.shareName = prepared.name;
      }
      if (uri.length === 0) {
        promptAction.showToast({ message: '分享文件不可用，请重新导出' });
        return;
      }
      const context = getContext(this) as common.UIAbilityContext;
      await shareImage(context, uri, name, shareUtdFor(name));
      LogService.append(this.vm.logPath, 'share', `share requested uri=${uri}`);
    } catch (error) {
      promptAction.showToast({ message: `分享失败：${error}` });
    } finally {
      this.shareBusy = false;
    }
  }

  /** 导出进度层：整屏遮罩 + 卡片，`onClick` 空实现用来吞掉点击（导出期间不许操作）。 */
  @Builder
  exportOverlay() {
    Column() {
      Column({ space: SPACE.m }) {
        Row() {
          Text('正在导出')
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.bodySize)
            .fontColor(DARK.textPrimary)
          Blank()
          Text(`${this.vm.exportPct}%`)
            .fontFamily(FONT_FAMILY)
            .fontFeature(FONT_TABULAR)
            .fontSize(TYPE.bodySize)
            .fontColor(DARK.accentInk)
        }
        .width('100%')

        // 进度条：底轨 + 琥珀填充。宽度用百分比，永远是整数，不会抖。
        Stack({ alignContent: Alignment.Start }) {
          Row()
            .width('100%')
            .height(4)
            .borderRadius(2)
            .backgroundColor(DARK.lineStrong)
          Row()
            .width(`${Math.min(100, Math.max(0, this.vm.exportPct))}%`)
            .height(4)
            .borderRadius(2)
            .backgroundColor(DARK.accent)
        }
        .width('100%')
        .height(4)

        Row() {
          Text(this.exportLabel())
            .fontFamily(FONT_FAMILY)
            .fontSize(TYPE.microSize)
            .fontColor(DARK.textTertiary)
          Blank()
          Text(`${this.exportElapsed} s`)
            .fontFamily(FONT_FAMILY)
            .fontFeature(FONT_TABULAR)
            .fontSize(TYPE.microSize)
            .fontColor(DARK.textTertiary)
        }
        .width('100%')

        // v0.56.6：取消导出。视觉 28vp 药丸（与 PILL 同一语言），热区外扩 44×44（§1.2）。
        // 点击即刻收遮罩并作废在途任务（native 渲染会跑完，结果由 job 守卫丢弃，见 EditorVM#cancelExport）。
        Text('取消')
          .fontFamily(FONT_FAMILY)
          .fontSize(PILL_FONT)
          .fontColor(pillTextOff())
          .height(PILL_H)
          .constraintSize({ minWidth: 64 })
          .padding({ left: PILL_PAD, right: PILL_PAD })
          .borderRadius(PILL_R)
          .border({ width: 1, color: pillLineOff() })
          .backgroundColor(pillFillOff())
          .textAlign(TextAlign.Center)
          .maxLines(1)
          .responseRegion({ x: 0, y: -8, width: '100%', height: 44 })
          .onClick(() => {
            this.cancelExportNow();
          })
      }
      .width(240)
      .padding(SPACE.l)
      .borderRadius(RADIUS.card)
      .backgroundColor(DARK.bgRaised)
      .border({ width: 1, color: DARK.lineStrong })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor(DARK.overlay)
    .onClick(() => {
      // 故意留空：把点击吞掉，避免导出期间误触画布/胶囊。
    })
  }

  /**
   * 显影期的**内容区**拦截层（FR-102，v0.34.7 恢复全内容锁）。
   *
   * ★ 范围：照片区（含两颗浮钮、分屏拖拽、长按对比）+ 信息/状态行 + 参数 chip + 滑杆 +
   *   胶片/边框/相纸卡片行 + 分屏缩略图行——即 `build()` 里 topBar 之下的那个 Stack。
   *   顶栏左「返回」与底部胶囊在锁**之外**，因为它们在 Stack 之上/外边（用户说的「都不能动」除外两个）。
   * ★ 为什么是一层 Block 而不是逐个 `.enabled()`：可点入口有 20+ 个（卡片 27 张、chip 十几支、
   *   滑杆 8 支、缩略图带、浮钮…），逐个禁用漏一个就是「按了没反应」；一层 Block 是结构性保证。
   * ★ 不画圈：唯一一颗「显影中」圈在 `CanvasStage#developingOverlay()`（P0-A），
   *   这里只留一行提示（防死锁第 ④ 条：告诉用户为什么点不动、什么时候能继续）。
   */
  @Builder
  renderingLock() {
    Column() {
      Text('显影中，完成后可继续调整')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textSecondary)
        .textAlign(TextAlign.Center)
        .padding({ left: 10, right: 10, top: 4, bottom: 4 })
        .borderRadius(RADIUS.control)
        .backgroundColor(DARK.bgRaised)
        .border({ width: 1, color: DARK.lineSubtle })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Start)
    .alignItems(HorizontalAlign.Center)
    .padding({ top: SPACE.s })
    .backgroundColor(Color.Transparent)
    // 参数区的 Column 带 zIndex(2)，遮罩必须比它高才能在绘制/命中两层都盖住它。
    .zIndex(3)
    .hitTestBehavior(HitTestMode.Block)
    .onClick(() => {
      // 故意留空：吞掉点击，显影期间不允许任何操作。
    })
    .accessibilityText('显影中，内容区暂不可操作，完成后可继续调整')
  }

  /**
   * `unsupported` 态的照片区面板（FR-102）：本机跑不了引擎（模拟器缺 Vulkan / 驱动不兼容）。
   * ★ 为什么与 failed 分开：failed 是「这台机器能跑，这次没跑成」（可重试），
   *   unsupported 是「这台机器就没有引擎可跑」——后者若继续显示「显影中」或一片黑，
   *   用户会以为在加载，而实际永远不会有帧（v0.34.2 模拟器死锁的观感）。
   */
  @Builder
  unsupportedNotice() {
    Column({ space: SPACE.s }) {
      Text('当前设备不支持引擎渲染')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.bodySize)
        .fontColor(DARK.textPrimary)
        .textAlign(TextAlign.Center)
      // v0.56.x：按 engineDetail 错误族分流（math probe ≠ 缺少 Vulkan），
      // 分流逻辑是 model/errorText.ets 的纯函数 explainUnsupported()，Node 侧有回归。
      Text(explainUnsupported(this.vm.engineDetail).head)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textSecondary)
        .textAlign(TextAlign.Center)
        .maxLines(4)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(explainUnsupported(this.vm.engineDetail).note)
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textTertiary)
        .textAlign(TextAlign.Center)
        .maxLines(2)
      Row({ space: SPACE.s }) {
        Text('重试')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textPrimary)
          .padding({ left: 12, right: 12, top: 4, bottom: 4 })
          .borderRadius(RADIUS.control)
          .backgroundColor(DARK.bgRaised)
          // v0.54.0 审计：约 22vp 高的文字按钮，热区外扩到 44vp。
          .responseRegion({ x: 0, y: -11, width: '100%', height: 44 })
          .onClick(() => {
            if (!this.tapAllowed('unsupported:retry')) return;
            this.retryBoot();
          })
        Text('查看诊断')
          .fontFamily(FONT_FAMILY)
          .fontSize(TYPE.microSize)
          .fontColor(DARK.textPrimary)
          .padding({ left: 12, right: 12, top: 4, bottom: 4 })
          .borderRadius(RADIUS.control)
          .border({ width: 1, color: DARK.lineStrong })
          // v0.54.0 审计：约 22vp 高的文字按钮，热区外扩到 44vp。
          .responseRegion({ x: 0, y: -11, width: '100%', height: 44 })
          .onClick(() => {
            if (!this.tapAllowed('unsupported:diag')) return;
            router.pushUrl({ url: 'pages/DiagnosticsPage' }).catch(() => {
            });
          })
      }
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .padding({ left: SPACE.l, right: SPACE.l })
    .backgroundColor(DARK.bgSurface)
    .accessibilityText(explainUnsupported(this.vm.engineDetail).a11y)
  }

  /** 重跑一遍 openProject（引擎初始化/资源部署失败后的唯一修复路径）。 */
  private retryBoot(): void {
    this.openProject(true).catch(() => {
    });
  }

  /**
   * 失败态「载入示例照片」：样张（CC0）落盘并登记为待导入图片，然后离开编辑器。
   * 回到首页后由现有的 `consumePendingImage → createFrom → openEditor` 接住，
   * 与首页空态、设置 › 关于三个入口共用 services/bundledSample 同一份实现。
   */
  private loadBundledSampleFromEditor(): void {
    try {
      stageBundledSample(getContext(this) as common.UIAbilityContext, 'editor-sample.jpg');
    } catch (error) {
      const reason = error instanceof Error ? error : new Error(`${error}`);
      promptAction.showToast({ message: `示例照片载入失败：${reason.message}` });
      return;
    }
    this.leaveEditor();
  }

  private statusNote(): string {
    // v0.34.8 P0-2：读设备能力事实（`unsupportedNow`），不读一次性的 `renderState`——
    // 改材料引发的一次渲染失败不能把「本机没有 Vulkan」这句话换掉。
    if (this.vm.unsupportedNow) {
      // v0.56.x：族名走 explainUnsupported 分流——真机 Maleoon 被 math probe 精度门禁拒绝时
      // 不能再武断喊「缺少 Vulkan」（engineDetail 含 "Vulkan math probe" 的那类）。
      return `当前设备不支持引擎渲染（${explainUnsupported(this.vm.engineDetail).family}）`;
    }
    if (this.vm.renderState === 'failed') {
      return friendlyError(this.vm.renderError);
    }
    if (this.vm.notice.length > 0) return this.vm.notice;
    if (this.vm.busy) return `正在重建负片 · ${Math.round(this.vm.progressPct)}%`;
    if (this.vm.pendingShoot) return '参数已改 · 松手后重建负片';
    if (this.vm.pendingMark) return '参数已改 · 松手后重印（不重跑负片）';
    if (this.vm.renderState === 'full') {
      return `${this.vm.film.brand} ${this.vm.film.name} × ${this.vm.paper.name} · ` +
        `重印 ${this.vm.reprintLabel.replace('重印 ', '')} · 总 ${Math.round(this.vm.lastRenderMs)} ms`;
    }
    return '等待引擎';
  }
}
