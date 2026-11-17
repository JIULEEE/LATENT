/**
 * 做什么：材料库唯一数据源。条目 id 必须等于 `rawfile/spk/profiles/<id>.json` 的文件名，
 *         引擎不认识的名字会让 spk_open 直接失败，所以这里不写"理想清单"。
 * 依赖谁：无（纯数据 + 纯函数）。
 * 被谁用：FilmSheet、PaperSheet、EditorVM、单元测试。
 *
 * 盘点结论（rawfile/spk/profiles/ 共 34 个 profile = 上游 28 + SpektraLab 自有 6）：
 * - 27 支胶片（含 4 支 B&W：Tri-X 400 / T-Max 100 / HP5 Plus 400 / Neopan Acros II）、7 支相纸；
 * - `cinestill_800t.json` 只有 833 B，但**不是空壳**：它是 `derived_from: kodak_vision3_500t` 的别名，
 *   引擎在 `core/profile.cpp:235` 把基片的数组整份继承、只覆盖 `info.antihalation: "no"`（去掉 rem-jet）。
 *   它正是「光晕」这个卖点的来源，v1 必须可选；卡片状态点显示「推导」。
 * - B&W 胶片 `target_print` 都是 `ilford_multigrade_iv_rc`，该相纸没有 LUT（print_luts.json 只有彩色 6 支），
 *   所以黑白走"直接重印"，彩色走 LUT 重印。
 */

export type FilmKind = 'none' | 'color-negative' | 'color-reversal' | 'bw-negative' | 'cine' | 'print-film';

/** 卡片底部状态点：已选由 UI 叠加，这里只描述数据本身的成色。 */
export type MaterialStrength = 'measured' | 'derived' | 'alias';

export interface FilmStock {
  id: string;        // profile 文件名
  brand: string;     // "Kodak" / "Fujifilm" / "Ilford"
  name: string;      // "Portra 400"
  iso: number;       // 印片类材料为 0，界面显示 "—"
  kind: FilmKind;
  kindLabel: string; // "彩色负片" / "黑白负片" / "彩色反转" / "电影负片" / "印片正片"
  balanceK: number;  // 5500 / 3200 / 5000；黑白材料不显示
  available: boolean;
  reason?: string;   // 置灰原因
  defaultGrain: number;
  defaultHalation: number;
  strength: MaterialStrength;
}

export interface PaperStock {
  id: string;
  brand: string;
  name: string;
  kindLabel: string;      // "彩色相纸" / "黑白相纸"
  process: 'RA-4' | 'B&W';
  available: boolean;
  reason?: string;
  strength: MaterialStrength;
  lutMs: number;          // LUT 重印耗时；0 = 无 LUT（黑白直接重印）
  note: string;           // 卡片 meta 行
}

export const NONE_FILM_ID = 'none';

export const MVP_FILMS: FilmStock[] = [
  {
    // v0.47：不是一支胶片，而是"不冲洗负片"的选择。引擎收到 `film_bypass=true`
    // 后跳过负片的感光/曲线/颗粒/光晕/染料耦合，线性曝光直接变成中性密度，
    // 印相、相纸、边框/背印、几何与调色全部照常。它排在最前，且是新建项目的默认。
    id: 'none', brand: 'LATENT', name: '无', iso: 0,
    kind: 'none', kindLabel: '不使用胶片', balanceK: 5500,
    available: true, defaultGrain: 0.0, defaultHalation: 0.0, strength: 'measured'
  },
  {
    id: 'kodak_portra_400', brand: 'Kodak', name: 'Portra 400', iso: 400,
    kind: 'color-negative', kindLabel: '彩色负片', balanceK: 5500,
    available: true, defaultGrain: 1.0, defaultHalation: 0.35, strength: 'measured'
  },
  {
    id: 'kodak_portra_160', brand: 'Kodak', name: 'Portra 160', iso: 160,
    kind: 'color-negative', kindLabel: '彩色负片', balanceK: 5500,
    available: true, defaultGrain: 0.7, defaultHalation: 0.2, strength: 'measured'
  },
  {
    id: 'kodak_gold_200', brand: 'Kodak', name: 'Gold 200', iso: 200,
    kind: 'color-negative', kindLabel: '彩色负片', balanceK: 5500,
    available: true, defaultGrain: 1.1, defaultHalation: 0.45, strength: 'derived'
  },
  {
    id: 'cinestill_800t', brand: 'CineStill', name: '800T', iso: 800,
    kind: 'cine', kindLabel: '电影负片', balanceK: 3200,
    available: true, defaultGrain: 1.5, defaultHalation: 0.9, strength: 'derived'
  },
  {
    id: 'kodak_ektar_100', brand: 'Kodak', name: 'Ektar 100', iso: 100,
    kind: 'color-negative', kindLabel: '彩色负片', balanceK: 5500,
    available: true, defaultGrain: 0.5, defaultHalation: 0.15, strength: 'measured'
  },
  {
    id: 'kodak_tri_x_400', brand: 'Kodak', name: 'Tri-X 400', iso: 400,
    kind: 'bw-negative', kindLabel: '黑白负片', balanceK: 5500,
    available: true, defaultGrain: 1.6, defaultHalation: 0.0, strength: 'measured'
  }
];

export const OTHER_FILMS: FilmStock[] = [
  {
    id: 'kodak_portra_800', brand: 'Kodak', name: 'Portra 800', iso: 800,
    kind: 'color-negative', kindLabel: '彩色负片', balanceK: 5500,
    available: true, defaultGrain: 1.4, defaultHalation: 0.5,
    strength: 'measured'
  },
  {
    id: 'kodak_ultramax_400', brand: 'Kodak', name: 'UltraMax 400', iso: 400,
    kind: 'color-negative', kindLabel: '彩色负片', balanceK: 5500,
    available: true, defaultGrain: 1.2, defaultHalation: 0.4,
    strength: 'derived'
  },
  {
    id: 'ilford_hp5_plus_400', brand: 'Ilford', name: 'HP5 Plus 400', iso: 400,
    kind: 'bw-negative', kindLabel: '黑白负片', balanceK: 5500,
    available: true, defaultGrain: 1.7, defaultHalation: 0.0,
    strength: 'measured'
  },
  {
    id: 'kodak_tmax_100', brand: 'Kodak', name: 'T-Max 100', iso: 100,
    kind: 'bw-negative', kindLabel: '黑白负片', balanceK: 5500,
    available: true, defaultGrain: 0.8, defaultHalation: 0.0,
    strength: 'measured'
  },
  {
    id: 'fujifilm_neopan_acros_100_ii', brand: 'Fujifilm', name: 'Neopan Acros II', iso: 100,
    kind: 'bw-negative', kindLabel: '黑白负片', balanceK: 5500,
    available: true, defaultGrain: 0.7, defaultHalation: 0.0,
    strength: 'measured'
  },
  {
    id: 'kodak_ektachrome_100', brand: 'Kodak', name: 'Ektachrome 100', iso: 100,
    kind: 'color-reversal', kindLabel: '彩色反转', balanceK: 5500,
    available: true, defaultGrain: 0.5, defaultHalation: 0.1,
    strength: 'measured'
  },
  {
    id: 'kodak_kodachrome_64', brand: 'Kodak', name: 'Kodachrome 64', iso: 64,
    kind: 'color-reversal', kindLabel: '彩色反转', balanceK: 5500,
    available: true, defaultGrain: 0.8, defaultHalation: 0.1,
    strength: 'derived'
  },
  {
    id: 'kodak_verita_200d', brand: 'Kodak', name: 'Verita 200D', iso: 200,
    kind: 'color-negative', kindLabel: '彩色负片', balanceK: 5500,
    available: true, defaultGrain: 1.0, defaultHalation: 0.3,
    strength: 'measured'
  },
  {
    id: 'kodak_portra_800_push1', brand: 'Kodak', name: 'Portra 800 Push +1', iso: 800,
    kind: 'color-negative', kindLabel: '彩色负片', balanceK: 5500,
    available: true, defaultGrain: 1.6, defaultHalation: 0.55,
    strength: 'alias'
  },
  {
    id: 'kodak_portra_800_push2', brand: 'Kodak', name: 'Portra 800 Push +2', iso: 800,
    kind: 'color-negative', kindLabel: '彩色负片', balanceK: 5500,
    available: true, defaultGrain: 1.8, defaultHalation: 0.6,
    strength: 'alias'
  },
  {
    id: 'fujifilm_c200', brand: 'Fujifilm', name: 'C200', iso: 200,
    kind: 'color-negative', kindLabel: '彩色负片', balanceK: 5500,
    available: true, defaultGrain: 1.2, defaultHalation: 0.35,
    strength: 'measured'
  },
  {
    id: 'fujifilm_xtra_400', brand: 'Fujifilm', name: 'X-TRA 400', iso: 400,
    kind: 'color-negative', kindLabel: '彩色负片', balanceK: 5500,
    available: true, defaultGrain: 1.3, defaultHalation: 0.4,
    strength: 'measured'
  },
  {
    id: 'fujifilm_pro_400h', brand: 'Fujifilm', name: 'Pro 400H', iso: 400,
    kind: 'color-negative', kindLabel: '彩色负片', balanceK: 5500,
    available: true, defaultGrain: 1.1, defaultHalation: 0.3,
    strength: 'measured'
  },
  {
    id: 'fujifilm_velvia_100', brand: 'Fujifilm', name: 'Velvia 100', iso: 100,
    kind: 'color-reversal', kindLabel: '彩色反转', balanceK: 5500,
    available: true, defaultGrain: 0.4, defaultHalation: 0.05,
    strength: 'measured'
  },
  {
    id: 'fujifilm_provia_100f', brand: 'Fujifilm', name: 'Provia 100F', iso: 100,
    kind: 'color-reversal', kindLabel: '彩色反转', balanceK: 5500,
    available: true, defaultGrain: 0.4, defaultHalation: 0.05,
    strength: 'measured'
  },
  {
    id: 'kodak_vision3_50d', brand: 'Kodak', name: 'Vision3 50D', iso: 50,
    kind: 'cine', kindLabel: '电影负片', balanceK: 5500,
    available: true, defaultGrain: 0.5, defaultHalation: 0.25,
    strength: 'measured'
  },
  {
    id: 'kodak_vision3_250d', brand: 'Kodak', name: 'Vision3 250D', iso: 250,
    kind: 'cine', kindLabel: '电影负片', balanceK: 5500,
    available: true, defaultGrain: 1.0, defaultHalation: 0.3,
    strength: 'measured'
  },
  {
    id: 'kodak_vision3_200t', brand: 'Kodak', name: 'Vision3 200T', iso: 200,
    kind: 'cine', kindLabel: '电影负片', balanceK: 3200,
    available: true, defaultGrain: 1.0, defaultHalation: 0.3,
    strength: 'measured'
  },
  {
    id: 'kodak_vision3_500t', brand: 'Kodak', name: 'Vision3 500T', iso: 500,
    kind: 'cine', kindLabel: '电影负片', balanceK: 3200,
    available: true, defaultGrain: 1.4, defaultHalation: 0.45,
    strength: 'measured'
  },
  {
    id: 'kodak_2383', brand: 'Kodak', name: '2383 印片正片', iso: 0,
    kind: 'print-film', kindLabel: '印片正片', balanceK: 3200,
    available: true, defaultGrain: 0.3, defaultHalation: 0.0,
    strength: 'measured'
  },
  {
    id: 'kodak_2393', brand: 'Kodak', name: '2393 印片正片', iso: 0,
    kind: 'print-film', kindLabel: '印片正片', balanceK: 3200,
    available: true, defaultGrain: 0.3, defaultHalation: 0.0,
    strength: 'measured'
  }
];

export const MVP_PAPERS: PaperStock[] = [
  {
    id: 'kodak_portra_endura', brand: 'Kodak', name: 'Portra Endura', kindLabel: '彩色相纸',
    process: 'RA-4', available: true, strength: 'measured', lutMs: 209,
    note: '彩色 RA-4 · LUT 可用'
  },
  {
    id: 'fujifilm_crystal_archive_typeii', brand: 'Fujifilm', name: 'Crystal Archive II',
    kindLabel: '彩色相纸', process: 'RA-4', available: true, strength: 'alias', lutMs: 964,
    note: '近似 LUT · 964 ms 后替换为真实重印'
  },
  {
    id: 'ilford_multigrade_iv_rc', brand: 'Ilford', name: 'Multigrade IV RC',
    kindLabel: '黑白相纸', process: 'B&W', available: true, strength: 'derived', lutMs: 0,
    note: '无 LUT · 直接重印 0.4–1.2 s'
  }
];

// v0.44.8：4 张 RA-4 相纸全部开放（profile 与市场文案早已就位，此前只是产品闸门
// `available: false`）。OTHER 在这里只表示「非 MVP 出厂前三张」，不再表示未开放。
export const OTHER_PAPERS: PaperStock[] = [
  {
    id: 'kodak_endura_premier', brand: 'Kodak', name: 'Endura Premier', kindLabel: '彩色相纸',
    process: 'RA-4', available: true, strength: 'measured', lutMs: 209,
    note: '彩色 RA-4 · LUT 可用'
  },
  {
    id: 'kodak_supra_endura', brand: 'Kodak', name: 'Supra Endura', kindLabel: '彩色相纸',
    process: 'RA-4', available: true, strength: 'measured', lutMs: 209,
    note: '彩色 RA-4 · LUT 可用'
  },
  {
    id: 'kodak_ultra_endura', brand: 'Kodak', name: 'Ultra Endura', kindLabel: '彩色相纸',
    process: 'RA-4', available: true, strength: 'measured', lutMs: 209,
    note: '彩色 RA-4 · LUT 可用'
  },
  {
    id: 'kodak_ektacolor_edge', brand: 'Kodak', name: 'Ektacolor Edge', kindLabel: '彩色相纸',
    process: 'RA-4', available: true, strength: 'measured', lutMs: 209,
    note: '彩色 RA-4 · LUT 可用'
  }
];

// 名字里的 OTHER 是历史包袱：v0.16.0 起这 21 支全部 available，两份表只表达「出厂顺序
// = 前 6 支优先」，不再表达「开放 / 未开放」。选谁不选谁看 `FilmStock.available`。
export const ALL_FILMS: FilmStock[] = MVP_FILMS.concat(OTHER_FILMS);
export const ALL_PAPERS: PaperStock[] = MVP_PAPERS.concat(OTHER_PAPERS);

/**
 * 做什么：**已开放**的胶片（有 profile 且 available），顺序 = 出厂顺序。
 * 为什么单独一个函数：卡片行 / chip 行 / 序号三处必须指向同一清单，
 *   否则「改了 available 却还选不到」——v0.15.x 的 5 处 `MVP_FILMS` 遍历就是这么错位的。
 */
export function openFilms(): FilmStock[] {
  const out: FilmStock[] = [];
  for (const film of ALL_FILMS) {
    if (film.available) out.push(film);
  }
  return out;
}

export const DEFAULT_FILM_ID = 'kodak_portra_400';
export const DEFAULT_PAPER_ID = 'kodak_portra_endura';
export const BW_PAPER_ID = 'ilford_multigrade_iv_rc';

/** v0.47：这一项是否"不使用胶片"（引擎旁路负片成像链）。 */
export function isNoFilm(film: FilmStock | null): boolean {
  return film !== null && film.id === NONE_FILM_ID;
}

export function findFilm(id: string): FilmStock | null {
  for (const film of ALL_FILMS) {
    if (film.id === id) return film;
  }
  return null;
}

/** 彩色反转片（profile type=positive）：开会话时必须 scan_film=true。 */
export function isPositiveFilmId(id: string): boolean {
  const film = findFilm(id);
  return film !== null && film.kind === 'color-reversal';
}

export function findPaper(id: string): PaperStock | null {
  for (const paper of ALL_PAPERS) {
    if (paper.id === id) return paper;
  }
  return null;
}

/** 开放胶片数量（v0.16.0 = 27），抽屉标题的 "27 支" 用这个值。 */
export function openFilmCount(): number {
  return openFilms().length;
}

/** 已开放相纸（v0.44.8 = 7：MVP 3 + OTHER 4），顺序 = 出厂顺序。 */
export function openPapers(): PaperStock[] {
  const out: PaperStock[] = [];
  for (const paper of ALL_PAPERS) {
    if (paper.available) out.push(paper);
  }
  return out;
}

export function openPaperCount(): number {
  return openPapers().length;
}

/** 已选胶片在开放列表里的序号（1 起），抽屉右上角 "1 / 27"。 */
export function filmOrdinal(id: string): number {
  const films = openFilms();
  for (let i = 0; i < films.length; i++) {
    if (films[i].id === id) return i + 1;
  }
  return 0;
}

export function paperOrdinal(id: string): number {
  const papers = openPapers();
  for (let i = 0; i < papers.length; i++) {
    if (papers[i].id === id) return i + 1;
  }
  return 0;
}

export function strengthLabel(strength: MaterialStrength): string {
  if (strength === 'measured') return '实测';
  if (strength === 'derived') return '推导';
  return '别名';
}

/** ISO 为 0 的印片类材料不显示数字。 */
export function isoLabel(film: FilmStock): string {
  return film.iso > 0 ? `${film.iso}` : '—';
}

/** 卡片第二行："彩色负片 5500K"；黑白没有色温，只写 "黑白负片"。 */
export function balanceLabel(film: FilmStock): string {
  if (film.kind === 'none') return film.kindLabel;
  if (film.kind === 'bw-negative') return film.kindLabel;
  return `${film.kindLabel} ${film.balanceK}K`;
}

/** 黑白/彩色不可交叉：这里按 film.kind 决定相纸工艺。 */
export function paperProcessFor(film: FilmStock): 'RA-4' | 'B&W' {
  return film.kind === 'bw-negative' ? 'B&W' : 'RA-4';
}

export function isCompatible(film: FilmStock, paper: PaperStock): boolean {
  // 无胶片没有负片染料工艺，任何相纸都只是"纸 + 印相"，因此全兼容。
  if (film.kind === 'none') return true;
  return paper.process === paperProcessFor(film);
}

export function compatiblePapers(film: FilmStock): PaperStock[] {
  const out: PaperStock[] = [];
  for (const paper of ALL_PAPERS) {
    if (paper.available && isCompatible(film, paper)) out.push(paper);
  }
  return out;
}

/** 切换胶片时自动落到的相纸：黑白 → Multigrade；Fuji → Crystal Archive；其余 → Portra Endura。 */
export function defaultPaperFor(film: FilmStock): PaperStock {
  const candidates = compatiblePapers(film);
  let wanted = DEFAULT_PAPER_ID;
  if (film.kind === 'bw-negative') {
    wanted = BW_PAPER_ID;
  } else if (film.brand === 'Fujifilm') {
    wanted = 'fujifilm_crystal_archive_typeii';
  }
  for (const paper of candidates) {
    if (paper.id === wanted) return paper;
  }
  return candidates.length > 0 ? candidates[0] : MVP_PAPERS[0];
}

/**
 * v0.48.3 / FR-140：兼容闸的统一结果。
 * `paperId` 一定是**可写盘**的合法相纸；`changed` = 原组合被改过；`message` 是给用户的一句话。
 */
export interface CompatResult {
  paperId: string;
  changed: boolean;
  message: string;
}

/**
 * 统一兼容闸：给一对 (filmId, paperId)，返回可落盘的相纸。
 *
 * 为什么放在 model 层：换胶片、换相纸、套配方（单张 / 批量）四条路径都要同一口径，
 * 而批量套配方在 S1Home 里直接写盘、根本不经过 EditorVM —— 规则写在纯函数里，
 * 两条路径才可能真的一致（并且能在 Node 上单测）。
 *
 * 不兼容时不报错、不返回 null：自动落到该胶片的默认相纸，由调用方决定是否 toast。
 */
export function ensureCompatiblePaper(filmId: string, paperId: string): CompatResult {
  const film = findFilm(filmId);
  const paper = findPaper(paperId);
  if (film === null) {
    // 胶片不认识（旧配方 / 数据损坏）：相纸本身有效就不动它。
    return { paperId: paper !== null ? paper.id : DEFAULT_PAPER_ID, changed: false, message: '' };
  }
  if (paper !== null && isCompatible(film, paper)) {
    return { paperId: paper.id, changed: false, message: '' };
  }
  const fallback = defaultPaperFor(film);
  if (paper === null) {
    return {
      paperId: fallback.id, changed: true,
      message: `「${film.name}」没有可用相纸，已切到 ${fallback.name}`
    };
  }
  const paperLabel = paper.process === 'RA-4' ? '彩纸' : '黑白纸';
  return {
    paperId: fallback.id, changed: true,
    message: `「${film.name}」不支持${paperLabel}，已切到 ${fallback.name}`
  };
}

/** 相纸在当前胶片下的可用性：数据可开放 + 工艺匹配，缺一不可。 */
export function paperSelectable(film: FilmStock, paper: PaperStock): boolean {
  return paper.available && isCompatible(film, paper);
}

/** 置灰原因：材料本身没开放，或者黑白/彩色交叉了。 */
export function paperReason(film: FilmStock, paper: PaperStock): string {
  if (paper.available && !isCompatible(film, paper)) return '黑白材料与彩色材料不可交叉';
  return paper.reason ?? '未开放';
}

/** 卡片与配对行里的短名："Kodak Portra Endura" -> "Endura"。 */
export function shortPaperName(paper: PaperStock): string {
  if (paper.process === 'B&W') return paper.name;
  const words = paper.name.split(' ');
  if (words.length < 2) return paper.name;
  // 罗马数字只是版本后缀，先剥掉再取末词：Crystal Archive II → Crystal Archive。
  const lastIsVersion = words[words.length - 1] === 'II' || words[words.length - 1] === 'III' ||
    words[words.length - 1] === 'IV';
  const base = lastIsVersion ? words.slice(0, words.length - 1) : words;
  const tail = base[base.length - 1];
  // "Archive" 单独不成词（Crystal Archive），要带上前一个词。
  return tail === 'Archive' ? base.slice(-2).join(' ') : tail;
}

/** 配对提示行的"近似"一侧：给出另一支同工艺且可用的相纸。 */
export function approximationFor(film: FilmStock, paper: PaperStock): PaperStock | null {
  for (const candidate of MVP_PAPERS) {
    if (candidate.id !== paper.id && isCompatible(film, candidate) && candidate.available) {
      return candidate;
    }
  }
  return null;
}
