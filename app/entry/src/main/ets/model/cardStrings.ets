/**
 * 参数卡（FR-11）文案。
 *
 * 只有卡片做 i18n：界面其余部分仍是中文，所以这里不接 resources 的 string.json，
 * 而是按 `i18n.System.getSystemLanguage()` 直接选一套常量，避免为一张图新增资源键。
 */

export interface CardStrings {
  /** 卡片顶部字标：`潜影 · LATENT`（主名中文，英文作副标） */
  title: string;
  film: string;
  paper: string;
  printExposure: string;
  mycc: string;
  preflash: string;
  cameraFilter: string;
  /** 装了镜头滤镜时的格子标签：滤镜名 + 密度。 */
  cameraFilterDensity: string;
  /** 画幅 / 光源格下方追加的滤镜行前缀。 */
  filterPrefix: string;
  grain: string;
  halation: string;
  couplers: string;
  latitude: string;
  date: string;
  source: string;
  /** 底部一句话，英文用 `Shot on LATENT`。 */
  tagline: string;
  credit: string;
  off: string;
  noFilm: string;
  highlight: string;
  shadow: string;
  none: string;
  colorNegative: string;
  colorReversal: string;
  bwNegative: string;
  cine: string;
  printFilm: string;
  paperColor: string;
  paperBw: string;
}

const ZH: CardStrings = {
  title: '潜影 · LATENT',
  film: '胶片',
  paper: '相纸',
  printExposure: '印相曝光',
  mycc: 'M·Y CC',
  preflash: '预闪',
  cameraFilter: '画幅 / 光源',
  cameraFilterDensity: '滤镜 / 密度',
  filterPrefix: '滤镜',
  grain: '颗粒',
  halation: '光晕',
  couplers: '耦合',
  latitude: '宽容度',
  date: '日期',
  source: '源尺寸',
  tagline: '潜影 · LATENT',
  credit: 'spektrafilm · © Andrea Volpato · CC BY-SA 4.0',
  off: '关',
  none: '无',
  highlight: '高光',
  shadow: '阴影',
  noFilm: '不使用胶片',
  colorNegative: '彩色负片',
  colorReversal: '彩色反转',
  bwNegative: '黑白负片',
  cine: '电影负片',
  printFilm: '印片正片',
  paperColor: '彩色相纸',
  paperBw: '黑白相纸'
};

const EN: CardStrings = {
  title: '潜影 · LATENT',
  film: 'Film',
  paper: 'Paper',
  printExposure: 'Print exposure',
  mycc: 'M·Y CC',
  preflash: 'Pre-flash',
  cameraFilter: 'Format / Light',
  cameraFilterDensity: 'Filter / Density',
  filterPrefix: 'Filter',
  grain: 'Grain',
  halation: 'Halation',
  couplers: 'Couplers',
  latitude: 'Latitude',
  date: 'Date',
  source: 'Source',
  tagline: 'Shot on LATENT',
  credit: 'spektrafilm · © Andrea Volpato · CC BY-SA 4.0',
  off: 'Off',
  none: 'None',
  highlight: 'Highlights',
  shadow: 'Shadows',
  noFilm: 'No film',
  colorNegative: 'Color negative',
  colorReversal: 'Color reversal',
  bwNegative: 'B&W negative',
  cine: 'Cine negative',
  printFilm: 'Print film',
  paperColor: 'Color paper',
  paperBw: 'B&W paper'
};

/** `lang` 形如 `zh-Hans` / `en-US`；只区分中/英，其余一律英文。 */
export function cardStrings(lang: string): CardStrings {
  return lang.toLowerCase().startsWith('zh') ? ZH : EN;
}

/** 胶片类型的本地化名称；未知类型原样返回，避免卡片出现空行。 */
export function filmTypeLabel(strings: CardStrings, kind: string): string {
  if (kind === 'none') return strings.noFilm;
  if (kind === 'color-negative') return strings.colorNegative;
  if (kind === 'color-reversal') return strings.colorReversal;
  if (kind === 'bw-negative') return strings.bwNegative;
  if (kind === 'cine') return strings.cine;
  if (kind === 'print-film') return strings.printFilm;
  return kind;
}

/** 相纸工艺的本地化名称。 */
export function paperTypeLabel(strings: CardStrings, process: string): string {
  return process === 'B&W' ? strings.paperBw : strings.paperColor;
}
