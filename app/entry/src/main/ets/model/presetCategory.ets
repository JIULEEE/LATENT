/**
 * 做什么：把一条配方归到市场 › 配方页的题材分类（人像 / 风景 / 建筑 / 静物 / 日常 / 街拍 / 夜景 / 其他）。
 * 依赖谁：无。不 import 任何 UI / 系统能力，方便 Node 单测直接跑。
 * 被谁用：pages/S7Market.ets（市场 › 配方的分类条与分组过滤）、
 *         components/PresetSheet.ets（编辑器配方浮层的题材条）、
 *         tests/arkts/presetCategory.test.mjs。
 *
 * 为什么官方 id 要显式映射：名字里不一定带题材（「Portra 人像」「半格 复古」），
 * 靠关键词猜会把官方配方归错，且以后改名就改行为。官方 33 条是随包只读数据，
 * id 稳定，所以按 id 写死；只有「我的配方 / 导入」才退回名称关键词。
 */

export const PRESET_CATEGORIES: string[] = ['人像', '风景', '建筑', '静物', '日常', '街拍', '夜景', '其他'];

/**
 * 官方 33 条的 id → 题材。新增官方配方时必须同时补这里与
 * `engine-ohos/tests/arkts/presetCategory.test.mjs` 的逐条断言。
 * ArkTS 不允许「对象字面量 + 元组」，所以用 Map 逐条 set。
 */
const OFFICIAL_CATEGORY: Map<string, string> = new Map<string, string>();
// 人像（12）
OFFICIAL_CATEGORY.set('official_portra_portrait', '人像');
OFFICIAL_CATEGORY.set('official_pro400h_airy', '人像');
OFFICIAL_CATEGORY.set('official_tmax_studio', '人像');
OFFICIAL_CATEGORY.set('official_portra160_soft', '人像');
OFFICIAL_CATEGORY.set('official_portrait_golden_hour', '人像');
OFFICIAL_CATEGORY.set('official_portrait_studio_clean', '人像');
OFFICIAL_CATEGORY.set('official_portrait_neon_night', '人像');
OFFICIAL_CATEGORY.set('official_portrait_bw_soft', '人像');
OFFICIAL_CATEGORY.set('official_portrait_cool_white', '人像');
OFFICIAL_CATEGORY.set('official_portrait_cream_cool', '人像');
OFFICIAL_CATEGORY.set('official_portrait_porcelain', '人像');
OFFICIAL_CATEGORY.set('official_portrait_blue_cool', '人像');
// 风景（7）
OFFICIAL_CATEGORY.set('official_ektar_landscape', '风景');
OFFICIAL_CATEGORY.set('official_velvia_vivid', '风景');
OFFICIAL_CATEGORY.set('official_xpan_cinema', '风景');
OFFICIAL_CATEGORY.set('official_acros_red', '风景');
OFFICIAL_CATEGORY.set('official_landscape_mist', '风景');
OFFICIAL_CATEGORY.set('official_landscape_coast_dusk', '风景');
OFFICIAL_CATEGORY.set('official_landscape_forest_light', '风景');
// 建筑（2）
OFFICIAL_CATEGORY.set('official_architecture_white_blue', '建筑');
OFFICIAL_CATEGORY.set('official_architecture_warm_brick', '建筑');
// 静物（1）
OFFICIAL_CATEGORY.set('official_stilllife_window', '静物');
// 日常（6）
OFFICIAL_CATEGORY.set('official_gold_daily', '日常');
OFFICIAL_CATEGORY.set('official_half_frame_retro', '日常');
OFFICIAL_CATEGORY.set('official_daily_cafe', '日常');
OFFICIAL_CATEGORY.set('official_daily_home_window', '日常');
OFFICIAL_CATEGORY.set('official_daily_commute', '日常');
OFFICIAL_CATEGORY.set('official_daily_rainy_walk', '日常');
// 街拍（2）
OFFICIAL_CATEGORY.set('official_trix_street', '街拍');
OFFICIAL_CATEGORY.set('official_vision3_500t', '街拍');
// 夜景（2）
OFFICIAL_CATEGORY.set('official_800t_night', '夜景');
OFFICIAL_CATEGORY.set('official_hp5_night', '夜景');
// 其他（1）
OFFICIAL_CATEGORY.set('official_kodachrome_memory', '其他');

function includesAny(text: string, words: string[]): boolean {
  for (let i = 0; i < words.length; i++) {
    if (text.indexOf(words[i]) >= 0) return true;
  }
  return false;
}

/**
 * 题材兜底：只用于「我的配方 / 导入」这类没有官方 id 的条目。
 * 优先级从上到下（先街拍后夜景，避免「夜街」被夜景抢走）：
 * 街拍 → 夜景 → 人像 → 风景 → 建筑 → 静物 → 日常 → 其他。
 * 英文关键词忽略大小写；空名落「其他」。
 */
export function presetCategoryOf(id: string, name: string): string {
  const official = OFFICIAL_CATEGORY.get(id);
  if (official !== undefined) return official;
  const text = name.toLowerCase();
  if (includesAny(text, ['街拍', '街头', 'street'])) return '街拍';
  if (includesAny(text, ['夜景', '夜行', '霓虹', '夜'])) return '夜景';
  if (includesAny(text, ['人像', 'portrait', '肤', '肖像'])) return '人像';
  if (includesAny(text, ['风景', '山', '海', '森林', 'landscape', '雾', '黄昏'])) return '风景';
  if (includesAny(text, ['建筑', '房', '楼', '墙', 'architecture'])) return '建筑';
  if (includesAny(text, ['静物', '咖啡', '书', '桌', 'still'])) return '静物';
  if (includesAny(text, ['日常', '居家', '通勤', '生活'])) return '日常';
  return '其他';
}
