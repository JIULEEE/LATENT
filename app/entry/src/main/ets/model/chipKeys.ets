/**
 * 做什么：把编辑器参数 chip 的「状态键」与「显示文案」拆开。
 *         状态（S2Editor 的 `deckChip` / 配方库 / 未来 i18n）只认稳定英文 key；
 *         中文文案只在这里出现一次，UI 显示时用 `chipLabelOf(key)` 取。
 * 依赖谁：无（纯数据 + 纯函数，可在 Node 直接单测）。
 * 被谁用：pages/S2Editor.ets（参数 chip 选中态 / 标题 / 说明查找）、
 *         model/editorGuide.ets（按 key 查「!」文案与图形）。
 *
 * ★ 为什么不直接在页面里比较中文：中文串既是状态又是文案，改文案就改行为，
 *   翻译 / 换词时必然漏改（v0.48.0 技术债，见 设计文档）。
 * ★ key 一旦发布不得改名：配方文件、日志、后续 i18n 都会依赖它。
 */

/** 材料页的 tab 标识（不是 deckChip，但同一套状态命名习惯）。 */
export const CHIP_NONE = '';

// ---- 印相（PRINT）----
export const CHIP_EXPOSURE = 'exposure';
export const CHIP_M_FILTER = 'm_filter';
export const CHIP_Y_FILTER = 'y_filter';
export const CHIP_C_NEUTRAL = 'c_neutral';
export const CHIP_M_NEUTRAL = 'm_neutral';
export const CHIP_Y_NEUTRAL = 'y_neutral';
export const CHIP_ILLUMINANT = 'illuminant';
export const CHIP_PREFLASH = 'preflash';
export const CHIP_CONTRAST_MASK = 'contrast_mask';
export const CHIP_CM_HIGHLIGHTS = 'cm_highlights';
export const CHIP_CM_SHADOWS = 'cm_shadows';
export const CHIP_CM_CORE = 'cm_core';
export const CHIP_CM_SCALE = 'cm_scale';
export const CHIP_GLARE = 'glare';
export const CHIP_GLARE_SWITCH = 'glare_switch';
export const CHIP_SCAN_BLUR = 'scan_blur';
export const CHIP_SCAN_WHITE = 'scan_white';
export const CHIP_SCAN_BLACK = 'scan_black';

// ---- 前期（SHOOT）----
export const CHIP_EXPOSURE_COMP = 'exposure_comp';
export const CHIP_DENSITY_GAMMA = 'density_gamma';
export const CHIP_GRAIN = 'grain';
export const CHIP_GRAIN_AMOUNT = 'grain_amount';
export const CHIP_GRAIN_SUBLAYERS = 'grain_sublayers';
export const CHIP_HALATION = 'halation';
export const CHIP_HALATION_AMOUNT = 'halation_amount';
export const CHIP_HALATION_BOOST = 'halation_boost';
export const CHIP_HALATION_SCATTER = 'halation_scatter';
export const CHIP_ANTIHALATION = 'antihalation';
export const CHIP_LATITUDE = 'latitude';
export const CHIP_LATITUDE_HIGH = 'latitude_high';
export const CHIP_LATITUDE_SHADOW = 'latitude_shadow';
export const CHIP_LATITUDE_ROLLOFF = 'latitude_rolloff';
export const CHIP_COUPLERS = 'couplers';
export const CHIP_COUPLERS_AMOUNT = 'couplers_amount';
export const CHIP_LENS_BLUR = 'lens_blur';
export const CHIP_FORMAT = 'format';
export const CHIP_METERING = 'metering';
export const CHIP_OVERSCAN_F = 'overscan_f';
export const CHIP_IMPRINT = 'imprint';
export const CHIP_ROTATE = 'rotate';
export const CHIP_CROP = 'crop';
/** A2 透视（梯形校正）：四角拖动面板，无下排参数（整块面板）。 */
export const CHIP_PERSPECTIVE = 'perspective';
/** v0.49.x：印相 EDR（引擎键 extended_dynamic_range），UI 放在前期 › 光学。 */
export const CHIP_EDR = 'edr';
// 镜头彩色滤镜（Wratten）：deckChip 状态键，取值域见 model/cameraFilters。
export const CHIP_CAMERA_FILTER = 'camera_filter';
/** Wratten 滤镜的染料浓度（引擎键 camera_filter_density）：0 = 不装，1 = 该档标称浓度。 */
export const CHIP_CAMERA_FILTER_DENSITY = 'camera_filter_density';
/** G9：RAW 解码白平衡（只在 RAW 源图上出现，见 EditorVM.rawSource）。 */
export const CHIP_RAW_WB_TEMP = 'raw_wb_temp';
export const CHIP_RAW_WB_TINT = 'raw_wb_tint';

// ---- 局部调整（LOCAL）----
export const CHIP_LOCAL_ACTIVE = 'local_active';
export const CHIP_LOCAL_LINEAR = 'local_linear';
export const CHIP_LOCAL_RADIAL = 'local_radial';
export const CHIP_LOCAL_EV = 'local_ev';
// FR-30：局部调色（与局部曝光同一张蒙版、同一个权重）。
export const CHIP_LOCAL_TEMP = 'local_temp';
export const CHIP_LOCAL_SAT = 'local_sat';
export const CHIP_LOCAL_CENTER_X = 'local_center_x';
export const CHIP_LOCAL_CENTER_Y = 'local_center_y';
export const CHIP_LOCAL_ANGLE = 'local_angle';
export const CHIP_LOCAL_LENGTH = 'local_length';
export const CHIP_LOCAL_FEATHER = 'local_feather';

class ChipEntry {
  key: string;
  label: string;

  constructor(key: string, label: string) {
    this.key = key;
    this.label = label;
  }
}

/**
 * key ↔ 界面文案。顺序 = 文档里的对照表顺序。
 * ★ 同名只登记一次：`曝光` 在印相页与前期「类别」里是同一个词，key 也复用 `exposure`；
 *   前期参数 chip 的「曝光补偿」另有 key。
 */
const CHIP_ENTRIES: ChipEntry[] = [
  // 印相
  new ChipEntry(CHIP_EXPOSURE, '曝光'),
  new ChipEntry(CHIP_M_FILTER, 'M 滤镜'),
  new ChipEntry(CHIP_Y_FILTER, 'Y 滤镜'),
  new ChipEntry(CHIP_C_NEUTRAL, 'C 中性'),
  new ChipEntry(CHIP_M_NEUTRAL, 'M 中性'),
  new ChipEntry(CHIP_Y_NEUTRAL, 'Y 中性'),
  new ChipEntry(CHIP_ILLUMINANT, '光源'),
  new ChipEntry(CHIP_PREFLASH, '预闪'),
  new ChipEntry(CHIP_CONTRAST_MASK, '局部对比'),
  new ChipEntry(CHIP_CM_HIGHLIGHTS, '高光提亮'),
  new ChipEntry(CHIP_CM_SHADOWS, '阴影压暗'),
  new ChipEntry(CHIP_CM_CORE, '保护范围'),
  new ChipEntry(CHIP_CM_SCALE, '范围'),
  new ChipEntry(CHIP_GLARE, '眩光'),
  new ChipEntry(CHIP_GLARE_SWITCH, '眩光开关'),
  new ChipEntry(CHIP_SCAN_BLUR, '扫描虚化'),
  new ChipEntry(CHIP_SCAN_WHITE, '白点校正'),
  new ChipEntry(CHIP_SCAN_BLACK, '黑点校正'),
  // 前期
  new ChipEntry(CHIP_EXPOSURE_COMP, '曝光补偿'),
  new ChipEntry(CHIP_DENSITY_GAMMA, '显影伽马'),
  new ChipEntry(CHIP_GRAIN, '颗粒'),
  new ChipEntry(CHIP_GRAIN_AMOUNT, '颗粒量'),
  new ChipEntry(CHIP_GRAIN_SUBLAYERS, '分层颗粒'),
  new ChipEntry(CHIP_HALATION, '光晕'),
  new ChipEntry(CHIP_HALATION_AMOUNT, '光晕量'),
  new ChipEntry(CHIP_HALATION_BOOST, '光晕提升'),
  new ChipEntry(CHIP_HALATION_SCATTER, '光晕扩散'),
  new ChipEntry(CHIP_ANTIHALATION, '去防光晕层'),
  new ChipEntry(CHIP_LATITUDE, '宽容度'),
  new ChipEntry(CHIP_LATITUDE_HIGH, '高光收容'),
  new ChipEntry(CHIP_LATITUDE_SHADOW, '阴影提升'),
  new ChipEntry(CHIP_LATITUDE_ROLLOFF, '滚降'),
  new ChipEntry(CHIP_COUPLERS, '耦合'),
  new ChipEntry(CHIP_COUPLERS_AMOUNT, '耦合量'),
  new ChipEntry(CHIP_LENS_BLUR, '镜头虚化'),
  new ChipEntry(CHIP_FORMAT, '画幅'),
  new ChipEntry(CHIP_METERING, '测光'),
  new ChipEntry(CHIP_OVERSCAN_F, '扫描光圈'),
  new ChipEntry(CHIP_IMPRINT, '背印'),
  new ChipEntry(CHIP_ROTATE, '旋转'),
  new ChipEntry(CHIP_CROP, '裁切'),
  new ChipEntry(CHIP_PERSPECTIVE, '透视'),
  new ChipEntry(CHIP_EDR, '高动态范围'),
  new ChipEntry(CHIP_CAMERA_FILTER, '滤镜'),
  new ChipEntry(CHIP_CAMERA_FILTER_DENSITY, '滤镜密度'),
  // G9：RAW 白平衡（temp=0 时读作「相机」）。
  new ChipEntry(CHIP_RAW_WB_TEMP, '白平衡'),
  new ChipEntry(CHIP_RAW_WB_TINT, '色调'),
  // 局部调整
  new ChipEntry(CHIP_LOCAL_ACTIVE, '局部调整'),
  new ChipEntry(CHIP_LOCAL_LINEAR, '线性渐变'),
  new ChipEntry(CHIP_LOCAL_RADIAL, '圆形渐变'),
  new ChipEntry(CHIP_LOCAL_EV, '局部曝光'),
  new ChipEntry(CHIP_LOCAL_TEMP, '局部色温'),
  new ChipEntry(CHIP_LOCAL_SAT, '局部饱和'),
  new ChipEntry(CHIP_LOCAL_CENTER_X, '中心 X'),
  new ChipEntry(CHIP_LOCAL_CENTER_Y, '中心 Y'),
  new ChipEntry(CHIP_LOCAL_ANGLE, '局部角度'),
  new ChipEntry(CHIP_LOCAL_LENGTH, '局部范围'),
  new ChipEntry(CHIP_LOCAL_FEATHER, '局部羽化')
];

/** 显示文案 → 状态 key；未知文案返回空串（调用方据此回退第一项，绝不把中文当状态存）。 */
export function chipKeyOf(label: string): string {
  for (let i = 0; i < CHIP_ENTRIES.length; i++) {
    if (CHIP_ENTRIES[i].label === label) return CHIP_ENTRIES[i].key;
  }
  return CHIP_NONE;
}

/** 状态 key → 显示文案；未知 key 返回空串（不抛异常，UI 显示为空即可）。 */
export function chipLabelOf(key: string): string {
  for (let i = 0; i < CHIP_ENTRIES.length; i++) {
    if (CHIP_ENTRIES[i].key === key) return CHIP_ENTRIES[i].label;
  }
  return '';
}

/** 对照表条数，供单测 / 文档核对。 */
export function chipEntryCount(): number {
  return CHIP_ENTRIES.length;
}
