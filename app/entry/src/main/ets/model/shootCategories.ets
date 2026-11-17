/**
 * 做什么：前期层（SHOOT）的两级 chip 分类表。
 * 依赖谁：无（纯文案表）；参数本身仍由 `model/shootParams.ets` 的 SHOOT_SPECS 驱动。
 * 被谁用：pages/S2Editor.ets（前期页上排「类别」、下排「类别参数」）。
 *
 * v0.44.5 / FR-126：把原来一行的前期 chip 拆成两级。
 * - 上排 = 类别（曝光 / 颗粒 / 光晕 / 高光阴影 / 光学 / 背印 / 构图）；
 * - 下排 = 该类别下的参数 chip，顺序即这里 `chips` 的顺序。
 *
 * ★ 不漏不重：11 支 SHOOT_SPECS 的 label + 6 个开关 key（grain_active /
 *   grain_sublayers_active / halation_active / dir_couplers_active /
 *   scene_latitude_active / antihalation_removed）= 17，必须全部出现在下列类别里，
 *   且只出现一次（背印 / 旋转 / 裁切 是整块入口，不占二级参数 chip）。
 *   v0.48.0：光学组新增「画幅 / 测光 / 扫描光圈」三颗（film_format_mm /
 *   auto_exposure_method / overscan_f_number）。
 *   v0.45.0 / FR-129：构图拆成「旋转」「裁切」两类，删掉「裁切/旋转·翻转」子切换。
 * ★ 类别名与「编辑说明」一致：沿用说明页已有的「颗粒 / 光晕 / 宽容度 / 构图 / 背印」
 *   词汇，只把宽容度三项收进更容易扫读的「高光阴影」。
 */

export interface ShootCategory {
  /** 上排 chip 文案。 */
  label: string;
  /** 下排 chip 文案（第一项即切到该类别时默认选中的参数）。 */
  chips: string[];
}

/** 类别顺序 = 上排 chip 顺序；第一项是进前期页的默认类别。 */
export const SHOOT_CATEGORY_LABELS: string[] = [
  '曝光', '颗粒', '光晕', '高光阴影', '光学', '局部', '背印', '旋转', '裁切', '透视'
];

export const SHOOT_CATEGORIES: ShootCategory[] = [
  // 曝光补偿 + 显影伽马（density_curve_gamma，说明页叫「显影伽马」）。
  { label: '曝光', chips: ['曝光补偿', '显影伽马'] },
  // 开关在前，展开后的滑杆/子开关在后（与 v0.44.4 的先后一致）。
  { label: '颗粒', chips: ['颗粒', '颗粒量', '分层颗粒'] },
  { label: '光晕', chips: ['光晕', '光晕量', '光晕提升', '光晕扩散', '去防光晕层'] },
  { label: '高光阴影', chips: ['宽容度', '高光收容', '阴影提升', '滚降'] },
  { label: '光学', chips: ['耦合', '耦合量', '镜头虚化', '画幅', '测光', '扫描光圈', '高动态范围', '滤镜'] },
  // v0.49.x 局部调整：启用 + 两种互斥形状 + 六个可调项（圆形渐变不用角度）。
  {
    label: '局部',
    // FR-30：色温 / 饱和排在局部曝光之后——三个颜色项挨着，拖滑杆时对比最方便。
    chips: ['局部调整', '线性渐变', '圆形渐变', '局部曝光', '局部色温', '局部饱和',
      '中心 X', '中心 Y', '局部角度', '局部范围', '局部羽化']
  },
  // v0.45.0 / FR-129：背印与旋转 / 裁切不再摊二级 chip（背印本身就是开关入口，
  // 旋转 / 裁切是整块面板）。下排 chip 行保留等高空行，参数区总高不变。
  { label: '背印', chips: [] },
  { label: '旋转', chips: [] },
  { label: '裁切', chips: [] },
  // A2 透视（梯形校正）：四角拖动 + 重置 + 应用，整块面板，无下排参数。
  { label: '透视', chips: [] }
];

/** 当前类别下的 chip 文案；越界时回第一类。 */
export function shootChipsOf(index: number): string[] {
  const i = index >= 0 && index < SHOOT_CATEGORIES.length ? index : 0;
  return SHOOT_CATEGORIES[i].chips;
}

/** chip → 所属类别下标；空 chip 的类别（背印/旋转/裁切）用类别名本身也能反查。 */
export function shootCategoryOfChip(chip: string): number {
  for (let i = 0; i < SHOOT_CATEGORIES.length; i++) {
    if (SHOOT_CATEGORIES[i].label === chip) return i;
    const chips = SHOOT_CATEGORIES[i].chips;
    for (let k = 0; k < chips.length; k++) {
      if (chips[k] === chip) return i;
    }
  }
  return 0;
}

/** 切到某类别时默认选中的参数（= 该类别第一颗 chip）。 */
export function shootFirstChipOf(index: number): string {
  const chips = shootChipsOf(index);
  return chips.length > 0 ? chips[0] : '';
}
