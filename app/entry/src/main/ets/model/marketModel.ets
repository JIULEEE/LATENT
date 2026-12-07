/**
 * 做什么：材料市场与配方页的纯数据模型与纯计算函数（无任何 @kit / @ohos 依赖）。
 * 依赖谁：model/marketData、model/materials、model/presetCategory、model/frameParams、
 *         model/preset、model/officialPresets。
 * 被谁用：pages/S7Market.ets、components/MarketDetailOverlay.ets、components/MarketConfigList.ets、
 *         components/MarketPresetView.ets、services/marketPresetOps.ets、
 *         engine-ohos/tests/arkts/marketModel.test.mjs。
 */
import { findMarketFilm, findMarketFrame, findMarketPaper } from './marketData';
import type { MarketFilm, MarketFrame, MarketPaper } from './marketData';
import { findFilm, findPaper } from './materials';
import { PRESET_CATEGORIES, presetCategoryOf } from './presetCategory';
import { FRAME_FORMATS } from './frameParams';
import type { PresetBody, PresetMeta } from './preset';
import type { OfficialPreset } from './officialPresets';

/** 配方页的两个分组标题：分类条与列表分组共用一份，避免两处各写一套中文。 */
export const PRESET_SECTION_TITLES: string[] = ['官方配方', '我的配方'];

/** 折叠屏合规的基准屏宽（vp）：华为审核以「最窄手机宽度」量折叠态，取 360vp。 */
export const REF_PHONE_W = 360;

/** 一行材料：把三类材料的差异抹平成同一个形状，列表与详情只认它。 */
export interface MarketRow {
  id: string;
  name: string;
  brand: string;
  meta: string;
  desc: string;
  group: string;
  available: boolean;
  on: boolean;
}

/** 一个分组：组名 + 组内材料（顺序 = 用户顺序里它们出现的先后）。 */
export interface MarketSection {
  title: string;
  rows: MarketRow[];
}

/** 配方卡片：官方与我的共用同一形状，`official` 只决定角标与可用操作。 */
export interface PresetCard {
  key: string;
  name: string;
  meta: string;
  desc: string;
  official: boolean;
  /** 题材分类（v0.59.31）：官方按 id 显式映射，我的/导入按名称关键词兜底。 */
  category: string;
  body: PresetBody;
}

/** 配方分组：官方 / 我的，各一组。 */
export interface PresetSection {
  title: string;
  official: boolean;
  cards: PresetCard[];
}

/** 拖拽挪位结果：新可见数组与新全量顺序数组。 */
export interface ReorderResult {
  orderFull: string[];
  visible: string[];
}

/** 构造单行材料数据（kind: 0 胶片 / 1 相纸 / 2 边框）。 */
export function buildMarketRow(kind: number, id: string, on: boolean): MarketRow | null {
  if (kind === 0) {
    const film: MarketFilm | null = findMarketFilm(id);
    if (film === null) return null;
    return {
      id: film.id,
      name: film.name,
      brand: film.brand,
      meta: film.meta,
      desc: film.desc,
      group: film.group,
      available: film.available,
      on: on
    };
  }
  if (kind === 1) {
    const paper: MarketPaper | null = findMarketPaper(id);
    if (paper === null) return null;
    return {
      id: paper.id,
      name: paper.name,
      brand: paper.brand,
      meta: paper.meta,
      desc: paper.desc,
      group: paper.group,
      available: paper.available,
      on: on
    };
  }
  const frame: MarketFrame | null = findMarketFrame(id);
  if (frame === null) return null;
  // 边框没有厂商与开放状态：全部可读。
  return {
    id: frame.id,
    name: frame.name,
    brand: '',
    meta: frame.meta,
    desc: frame.desc,
    group: frame.group,
    available: true,
    on: on
  };
}

/** 按全量顺序投影出当前类别的材料行列表。 */
export function projectMarketRows(kind: number, orderFull: string[], visible: string[]): MarketRow[] {
  const out: MarketRow[] = [];
  for (let i = 0; i < orderFull.length; i++) {
    const id = orderFull[i];
    const row = buildMarketRow(kind, id, visible.indexOf(id) >= 0);
    if (row !== null) out.push(row);
  }
  return out;
}

/** 分类条筛选后的行：类型与品牌各自精确匹配，空则不过滤。 */
export function filterMarketRows(rows: MarketRow[], filterGroup: string, filterBrand: string): MarketRow[] {
  if (filterGroup.length === 0 && filterBrand.length === 0) return rows;
  const out: MarketRow[] = [];
  for (let i = 0; i < rows.length; i++) {
    const row = rows[i];
    if (filterGroup.length > 0 && row.group !== filterGroup) continue;
    if (filterBrand.length > 0 && row.brand !== filterBrand) continue;
    out.push(row);
  }
  return out;
}

/** 按 group 分组，组间顺序 = 各组第一项在用户顺序里的先后。 */
export function groupMarketSections(rows: MarketRow[]): MarketSection[] {
  const out: MarketSection[] = [];
  for (let i = 0; i < rows.length; i++) {
    const row = rows[i];
    let found = -1;
    for (let k = 0; k < out.length; k++) {
      if (out[k].title === row.group) {
        found = k;
        break;
      }
    }
    if (found < 0) {
      out.push({ title: row.group, rows: [row] });
    } else {
      out[found].rows.push(row);
    }
  }
  return out;
}

/** 分类条上的「类型」：顺序 = 用户顺序里第一次出现的先后（与分组顺序同源）。 */
export function extractGroupOptions(rows: MarketRow[]): string[] {
  const out: string[] = [];
  for (let i = 0; i < rows.length; i++) {
    const g = rows[i].group;
    if (g.length > 0 && out.indexOf(g) < 0) out.push(g);
  }
  return out;
}

/** 分类条上的「品牌」：同上；边框没有品牌，返回空数组（不画那一段）。 */
export function extractBrandOptions(rows: MarketRow[]): string[] {
  const out: string[] = [];
  for (let i = 0; i < rows.length; i++) {
    const b = rows[i].brand;
    if (b.length > 0 && out.indexOf(b) < 0) out.push(b);
  }
  return out;
}

/** 官方卡片：meta = `胶片 × 相纸`，desc 显示设计意图。 */
export function buildOfficialPresetCard(preset: OfficialPreset): PresetCard {
  const film = findFilm(preset.body.filmId);
  const paper = findPaper(preset.body.paperId);
  const filmName = film !== null ? film.name : preset.body.filmId;
  const paperName = paper !== null ? paper.name : preset.body.paperId;
  return {
    key: preset.id,
    name: preset.name,
    meta: `${filmName} × ${paperName}`,
    desc: preset.desc,
    official: true,
    category: presetCategoryOf(preset.id, preset.name),
    body: preset.body
  };
}

/** 我的卡片：meta 与官方同一口径；正文损坏时传 null 则不显示该卡。 */
export function buildMinePresetCard(meta: PresetMeta, body: PresetBody | null): PresetCard | null {
  if (body === null) return null;
  const film = findFilm(meta.filmId);
  const paper = findPaper(meta.paperId);
  const filmName = film !== null ? film.name : meta.filmId;
  const paperName = paper !== null ? paper.name : meta.paperId;
  return {
    key: meta.id,
    name: meta.name,
    meta: `${filmName} × ${paperName}`,
    desc: '',
    official: false,
    category: presetCategoryOf(meta.id, meta.name),
    body: body
  };
}

/** 按来源（官方/我的）与题材（正交过滤）构造配方分组。 */
export function filterPresetSections(
  cards: PresetCard[],
  filterGroup: string,
  presetGenre: string
): PresetSection[] {
  const officialCards: PresetCard[] = [];
  const mineCards: PresetCard[] = [];
  for (let i = 0; i < cards.length; i++) {
    const card = cards[i];
    if (presetGenre.length > 0 && card.category !== presetGenre) continue;
    if (card.official) {
      officialCards.push(card);
    } else {
      mineCards.push(card);
    }
  }
  const onlyOfficial = filterGroup === PRESET_SECTION_TITLES[0];
  const onlyMine = filterGroup === PRESET_SECTION_TITLES[1];
  const all: PresetSection[] = [];
  if (!onlyMine) {
    all.push({ title: PRESET_SECTION_TITLES[0], official: true, cards: officialCards });
  }
  if (!onlyOfficial) {
    all.push({ title: PRESET_SECTION_TITLES[1], official: false, cards: mineCards });
  }
  if (presetGenre.length === 0) return all;
  const out: PresetSection[] = [];
  for (let i = 0; i < all.length; i++) {
    if (all[i].cards.length > 0) out.push(all[i]);
  }
  return out;
}

/** 分类条上的题材胶囊，只列当前卡片里实际出现的分类，顺序固定按 PRESET_CATEGORIES。 */
export function presetCategoryOptionsFrom(cards: PresetCard[]): string[] {
  const present: string[] = [];
  for (let i = 0; i < cards.length; i++) {
    const category = cards[i].category;
    if (category.length > 0 && present.indexOf(category) < 0) present.push(category);
  }
  const out: string[] = [];
  for (let i = 0; i < PRESET_CATEGORIES.length; i++) {
    if (present.indexOf(PRESET_CATEGORIES[i]) >= 0) out.push(PRESET_CATEGORIES[i]);
  }
  return out;
}

/** 两列一组；奇数张补半行，避免最后一张被拉伸成整行。 */
export function chunkPresetRows(cards: PresetCard[]): PresetCard[][] {
  const rows: PresetCard[][] = [];
  for (let i = 0; i < cards.length; i += 2) {
    const pair: PresetCard[] = [cards[i]];
    if (i + 1 < cards.length) pair.push(cards[i + 1]);
    rows.push(pair);
  }
  return rows;
}

/** 配方分组 ForEach key：把组内卡片 key 并入，题材切换才真正换图换文案。 */
export function presetSectionKey(sec: PresetSection): string {
  let key = sec.title;
  for (let i = 0; i < sec.cards.length; i++) {
    key += `_${sec.cards[i].key}`;
  }
  return key;
}

/** 配方两列行 ForEach key。 */
export function presetRowKey(title: string, pair: PresetCard[], index: number): string {
  let key = `${title}_${index}`;
  for (let i = 0; i < pair.length; i++) {
    key += `_${pair[i].key}`;
  }
  return key;
}

/** 配方胶片显示名。 */
export function presetFilmName(card: PresetCard): string {
  const film = findFilm(card.body.filmId);
  return film !== null ? film.name : card.body.filmId;
}

/** 配方相纸显示名。 */
export function presetPaperName(card: PresetCard): string {
  const paper = findPaper(card.body.paperId);
  return paper !== null ? paper.name : card.body.paperId;
}

/** 片门 id → 中文短名（配方详情用；与 `FRAME_FORMATS.label` 同一来源）。 */
export function frameLabelOf(frameId: string): string {
  for (let i = 0; i < FRAME_FORMATS.length; i++) {
    if (FRAME_FORMATS[i].id === frameId) return FRAME_FORMATS[i].label;
  }
  return frameId;
}

/** 详情参数摘要（6 行）：胶片/相纸/曝光/反差/饱和/颗粒/片门。 */
export function formatPresetParamLines(card: PresetCard): string[] {
  const body = card.body;
  const grade = body.grade;
  const shoot = body.shoot;
  const print = body.print;
  const signed = (v: number): string => (v > 0 ? `+${v}` : `${v}`);
  const frameId = body.frame !== undefined && body.frame !== null
    ? body.frame.overscan_format : '135';
  const exposure = print !== undefined && print !== null ? print.print_exposure : 1;
  const contrast = grade !== undefined && grade !== null ? grade.contrast : 0;
  const saturation = grade !== undefined && grade !== null ? grade.saturation : 0;
  const vibrance = grade !== undefined && grade !== null ? grade.vibrance : 0;
  const grainOn = shoot !== undefined && shoot !== null ? shoot.grain_active : false;
  const grain = shoot !== undefined && shoot !== null ? shoot.grain_amount : 0;
  return [
    `胶片  ${presetFilmName(card)}`,
    `相纸  ${presetPaperName(card)}`,
    `曝光  ${exposure.toFixed(2)}×`,
    `反差  ${signed(Math.round(contrast))}   饱和  ${signed(Math.round(saturation))}   自然  ${signed(Math.round(vibrance))}`,
    `颗粒  ${grainOn ? grain.toFixed(2) : '关'}`,
    `片门  ${frameLabelOf(frameId)}`
  ];
}

/** 详情对比图的宽高比（宽/高）：引擎实际返回的尺寸优先，未出图时边框用门形状、其余 3:2。 */
export function previewAspectOf(
  kind: number,
  detailId: string,
  previewW: number,
  previewH: number
): number {
  if (previewW > 0 && previewH > 0) return previewW / previewH;
  if (kind === 2) {
    const frame = findMarketFrame(detailId);
    if (frame !== null && frame.ratio > 0) return 1 / frame.ratio;
  }
  return 3 / 2;
}

/** 对比图高度上限（vp）：按最窄手机宽度 360vp 推导，保证折叠/展开态图高不超 1.2×。 */
export function calcCompareMaxH(
  aspect: number,
  pageH: number = 16,
  compareGap: number = 8,
  refPhoneW: number = REF_PHONE_W
): number {
  const safeAspect = aspect > 0 ? aspect : 3 / 2;
  const paneW = (refPhoneW - pageH * 2 - compareGap) / 2;
  return Math.ceil(paneW / safeAspect);
}

/**
 * 在可见数组中把 `draggingId` 挪 `step` 格，再按原可见槽位填回 `orderFull`（隐藏项原地不动）。
 * 到边界或找不到时返回 null。
 */
export function moveVisibleInOrder(
  orderFull: string[],
  visible: string[],
  draggingId: string,
  step: number
): ReorderResult | null {
  const from = visible.indexOf(draggingId);
  const to = from + step;
  if (from < 0 || to < 0 || to >= visible.length) return null;
  const vis = visible.slice();
  const moved = vis[from];
  vis.splice(from, 1);
  vis.splice(to, 0, moved);
  const slots: number[] = [];
  for (let i = 0; i < orderFull.length; i++) {
    if (visible.indexOf(orderFull[i]) >= 0) slots.push(i);
  }
  const full = orderFull.slice();
  for (let i = 0; i < slots.length && i < vis.length; i++) {
    full[slots[i]] = vis[i];
  }
  return { orderFull: full, visible: vis };
}

/** 材料缩略图 rawfile 路径。 */
export function marketCoverPath(kind: number, id: string): string {
  let prefix = 'film';
  if (kind === 1) prefix = 'paper';
  else if (kind === 2) prefix = 'frame';
  return `spk/covers/${prefix}_${id}.png`;
}
