/**
 * 做什么：编辑器卡片行的「显示哪些材料、按什么顺序」+「卡片实时预览」开关的持久化。
 *
 * 为什么单独一个 service：
 * - 顺序和显隐是**用户数据**，必须落盘（preferences），不能只活在页面 state 里；
 * - 编辑器（S2Editor）和市场配置页（S7Market）都要读同一份，两边各写一套必然不同步；
 * - 材料表（`model/materials.ets`）会随版本增删，所以读取时必须做**并集修补**：
 *   存档里没有的新材料补到末尾，存档里有但代码里已经删掉的 id 直接丢掉。
 *
 * 键：`latent_market` 库
 *   order_films / order_papers / order_frames ：逗号分隔的 id 串（顺序即显示顺序，缺省=全部可见）
 *   live_cards                                ：是否用当前照片实时渲染卡片（缺省 true，等同 v0.14 行为）
 *
 * 依赖谁：@kit.ArkData(preferences)、model/marketData.ets。
 * 被谁用：pages/S7Market.ets（读写）、pages/S2Editor.ets（读）、pages/S6Settings.ets（读写开关）。
 */
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { MARKET_FILMS, MARKET_FRAMES, MARKET_PAPERS } from '../model/marketData';
import { APP_KEY, marketHiddenKey, marketOrderKey } from '../model/appKeys';

const STORE = 'latent_market';
const KEY_ORDER_FILMS = 'order_films';
const KEY_ORDER_PAPERS = 'order_papers';
const KEY_ORDER_FRAMES = 'order_frames';
const KEY_LIVE_CARDS = 'live_cards';

/**
 * 顺序键之外**必须**再有一个隐藏键。
 * 曾经想用「顺序数组里没有 = 隐藏」一个数组表达两件事，那是错的：
 * `loadOrder` 的并集修补会把存档里缺失的 id 当成「版本新增」补回末尾，
 * 于是用户隐藏的胶片重启后又冒出来（子代理 2026-11-04 23:44 指出）。
 * 现在 order 只表达顺序（永远是全量），hidden 单独表达显隐。
 */
function hiddenKeyOf(kind: MarketKind): string {
  if (kind === 'film') return 'hidden_films';
  if (kind === 'paper') return 'hidden_papers';
  return 'hidden_frames';
}

/** 三类材料共用一套逻辑，靠这个标签区分——写成字符串是为了进 preferences 时不用转换。 */
export type MarketKind = 'film' | 'paper' | 'frame';

/** 材料表里的全部 id，按设计稿的分组顺序（= 出厂顺序）。 */
export function canonicalIds(kind: MarketKind): string[] {
  const out: string[] = [];
  if (kind === 'film') {
    for (let i = 0; i < MARKET_FILMS.length; i++) out.push(MARKET_FILMS[i].id);
  } else if (kind === 'paper') {
    for (let i = 0; i < MARKET_PAPERS.length; i++) out.push(MARKET_PAPERS[i].id);
  } else {
    for (let i = 0; i < MARKET_FRAMES.length; i++) out.push(MARKET_FRAMES[i].id);
  }
  return out;
}

function keyOf(kind: MarketKind): string {
  if (kind === 'film') return KEY_ORDER_FILMS;
  if (kind === 'paper') return KEY_ORDER_PAPERS;
  return KEY_ORDER_FRAMES;
}

function store(context: common.UIAbilityContext): preferences.Preferences {
  return preferences.getPreferencesSync(context, { name: STORE });
}

/**
 * 写盘队列（M10）。
 *
 * 为什么需要：`preferences.flush()` 是异步的，v0.34.1 之前三处调用都没 await。
 * 连续两次保存（比如在市场页拖两下顺序、或关开关的同时又排一次序）会变成两次并行的
 * `flush()`，后一次可能先落盘——结果就是「刚看到的新顺序，重启后又回去了」。
 * 更阴的是：`loadHidden` 如果中间被调一次，它可能读到只落了一半的库。
 *
 * 所以这里只做一件事：把 flush 串成一条链，谁先调用谁先写完。
 * `putSync` 本身是同步写内存的（同一进程里 `getSync` 立刻就能读到新值），
 * 所以「写完之后 `loadHidden` 一定读到新值」对内存视图天然成立，
 * 这里保证的是**落盘顺序**与页面读数之间不会交叉串台。
 */
let writeChain: Promise<void> = Promise.resolve();

/** 把一次 flush 排到写队列尾。前一次真正落完之后才开始下一次，且永不 reject。 */
function enqueueFlush(prefs: preferences.Preferences): void {
  writeChain = writeChain.then((): Promise<void> => {
    let done: Promise<void>;
    try {
      done = prefs.flush();
    } catch (error) {
      done = Promise.resolve();
    }
    return done;
  }).catch((): void => {
    // 队列不因单次失败断掉
  });
}

/**
 * 读顺序（已做并集修补）。
 * - 没存过 → 返回出厂全量顺序；
 * - 存过但少了新材料 → 新材料按出厂顺序追加到末尾（用户不会被"新胶片看不见"坑到）；
 * - 存过但多了已删除的 id → 丢掉。
 */
export function loadOrder(context: common.UIAbilityContext, kind: MarketKind): string[] {
  const all = canonicalIds(kind);
  let saved: string[] = [];
  try {
    const raw = store(context).getSync(keyOf(kind), '') as string;
    if (raw.length > 0) saved = raw.split(',');
  } catch (error) {
    saved = [];
  }
  if (saved.length === 0) return all;
  const seen = new Set<string>();
  const out: string[] = [];
  for (let i = 0; i < saved.length; i++) {
    const id = saved[i];
    if (id.length === 0 || seen.has(id)) continue;
    if (all.indexOf(id) < 0) continue;
    seen.add(id);
    out.push(id);
  }
  for (let i = 0; i < all.length; i++) {
    if (!seen.has(all[i])) out.push(all[i]);
  }
  return out;
}

/**
 * 存「可见集合 + 顺序」（市场页就调这一个）。
 *
 * `fullOrder` = 含隐藏项的完整顺序（市场页的 `orderFull`）。隐藏项**原地**留在里面，
 * hidden 只是它相对可见集合的补集——这样重启后勾回隐藏项，它会回到原位而不是队尾。
 * 老调用方（只给三个参数、没有完整顺序）仍然可用：按「可见在前、隐藏沿用旧顺序」拼一份。
 */
export function saveOrder(context: common.UIAbilityContext, kind: MarketKind, ids: string[],
  fullOrder?: string[]): void {
  const all = canonicalIds(kind);
  const prev = loadOrder(context, kind);
  const order: string[] = [];
  const source: string[] = fullOrder !== undefined && fullOrder.length > 0 ? fullOrder : ids;
  for (let i = 0; i < source.length; i++) {
    const id = source[i];
    if (all.indexOf(id) < 0) continue;
    if (order.indexOf(id) >= 0) continue;
    order.push(id);
  }
  // 兼容旧调用方 / 版本新增：source 里缺的 id 按上一次的顺序补在后面。
  for (let i = 0; i < prev.length; i++) {
    if (order.indexOf(prev[i]) < 0) order.push(prev[i]);
  }
  for (let i = 0; i < all.length; i++) {
    if (order.indexOf(all[i]) < 0) order.push(all[i]);
  }
  const hidden: string[] = [];
  for (let i = 0; i < order.length; i++) {
    if (ids.indexOf(order[i]) < 0) hidden.push(order[i]);
  }
  try {
    const prefs = store(context);
    prefs.putSync(keyOf(kind), order.join(','));
    prefs.putSync(hiddenKeyOf(kind), hidden.join(','));
    enqueueFlush(prefs);
  } catch (error) {
    // 存不下不影响本次会话
  }
  syncAppStorage(kind, order);
  syncHiddenAppStorage(kind, hidden);
  // 配置变了：敲一下 marketRev，编辑器据此重建卡片行（否则要等页面重进）。
  bumpMarketRev();
}

/** 配置修改计数器：S2Editor 在 onPageShow 读它，作为卡片行 builder 的显式依赖。 */
export function bumpMarketRev(): void {
  const next = (AppStorage.get<number>(APP_KEY.MARKET_REV) ?? 0) + 1;
  AppStorage.setOrCreate<number>(APP_KEY.MARKET_REV, next);
}

export function marketRev(): number {
  return AppStorage.get<number>(APP_KEY.MARKET_REV) ?? 0;
}

export function availableIds(kind: MarketKind): string[] {
  const out: string[] = [];
  if (kind === 'film') {
    for (let i = 0; i < MARKET_FILMS.length; i++) if (MARKET_FILMS[i].available) out.push(MARKET_FILMS[i].id);
  } else if (kind === 'paper') {
    for (let i = 0; i < MARKET_PAPERS.length; i++) if (MARKET_PAPERS[i].available) out.push(MARKET_PAPERS[i].id);
  } else {
    // 边框没有开放状态：全部可用。
    for (let i = 0; i < MARKET_FRAMES.length; i++) out.push(MARKET_FRAMES[i].id);
  }
  return out;
}

/**
 * 读隐藏集合（没存过 = 只隐藏未开放的材料）。
 * 首启默认值放在这里，是因为编辑器和市场页都经 `warmUp`/`loadHidden` 读同一份：
 * 只要一处给默认，就不会出现「市场页未开放没勾、编辑器里却全冒出来」的分裂。
 */
export function loadHidden(context: common.UIAbilityContext, kind: MarketKind): string[] {
  let raw = '';
  try {
    raw = store(context).getSync(hiddenKeyOf(kind), '') as string;
  } catch (error) {
    raw = '';
  }
  const all = canonicalIds(kind);
  let out: string[] = [];
  if (raw.length > 0) {
    const parts = raw.split(',');
    for (let i = 0; i < parts.length; i++) {
      if (parts[i].length > 0 && all.indexOf(parts[i]) >= 0) out.push(parts[i]);
    }
  }
  // v0.16.0 一次性迁移：见 migrateUnlockedFilms 的注释。
  if (kind === 'film') out = migrateUnlockedFilms(context, out);
  // 未开放（available=false）的材料永远算隐藏：首启不给勾，旧存档（v0.15.0 可能把它们存成可见）
  // 也在这里用补集纠回来——否则升包后未开放项会以「已勾」状态混进编辑器（v0.15.1）。
  // v0.16.0 只剩相纸是这种情况（胶片已全部开放）。
  const usable = availableIds(kind);
  for (let i = 0; i < all.length; i++) {
    if (usable.indexOf(all[i]) < 0 && out.indexOf(all[i]) < 0) out.push(all[i]);
  }
  return out;
}

const KEY_UNLOCK_160 = 'unlock_v0160_done';

/** v0.16.0 开放的 21 支胶片（= v0.15.x 的 OTHER_FILMS）。 */
const UNLOCKED_V0160: string[] = [
  'kodak_portra_800', 'kodak_ultramax_400', 'ilford_hp5_plus_400', 'kodak_tmax_100',
  'fujifilm_neopan_acros_100_ii', 'kodak_ektachrome_100', 'kodak_kodachrome_64', 'kodak_verita_200d',
  'kodak_portra_800_push1', 'kodak_portra_800_push2', 'fujifilm_c200', 'fujifilm_xtra_400',
  'fujifilm_pro_400h', 'fujifilm_velvia_100', 'fujifilm_provia_100f',
  'kodak_vision3_50d', 'kodak_vision3_250d', 'kodak_vision3_200t', 'kodak_vision3_500t',
  'kodak_2383', 'kodak_2393'
];

/**
 * 做什么：v0.16.0 一次性迁移——把刚开放的 21 支从 `hidden_films` 里剔掉。
 *
 * 为什么需要：`loadHidden` 会把「未开放」的 id 算进隐藏集合，用户只要在市场页按过一次保存，
 * 这 21 个 id 就落进了 `hidden_films`。升包后它们 `available: true`，却因为还在隐藏集合里
 * 而**依旧看不见**——数据改了、代码也改成遍历全量了，用户还是只有 6 支，这是最难查的那种 bug。
 * 也不能等价成「用户主动隐藏」：v0.15.x 的市场页对未开放项禁止打勾（S7Market 置灰），
 * 所以这份隐藏不可能是用户的意思。
 *
 * 为什么用一次性标记而不是每次过滤：用户在 v0.16.0 里**故意**隐藏其中某支时，
 * 每次过滤都会把它强行放回来（隐藏失效）。标记落盘后就不再干预。
 */
function migrateUnlockedFilms(context: common.UIAbilityContext, hidden: string[]): string[] {
  let prefs: preferences.Preferences | null = null;
  try {
    prefs = store(context);
    if ((prefs.getSync(KEY_UNLOCK_160, false) as boolean) === true) return hidden;
  } catch (error) {
    // 读不到标记就当没迁移过，本次照常返回原集合（不阻塞启动）。
    return hidden;
  }
  const out: string[] = [];
  for (let i = 0; i < hidden.length; i++) {
    if (UNLOCKED_V0160.indexOf(hidden[i]) < 0) out.push(hidden[i]);
  }
  try {
    prefs.putSync(hiddenKeyOf('film'), out.join(','));
    prefs.putSync(KEY_UNLOCK_160, true);
    enqueueFlush(prefs);
  } catch (error) {
    // 落盘失败不影响本次会话，下次启动还会再试一次。
  }
  return out;
}

export function syncHiddenAppStorage(kind: MarketKind, ids: string[]): void {
  AppStorage.setOrCreate<string>(marketHiddenKey(kind), ids.join(','));
}

/** 该材料是否被用户隐藏（编辑器用：隐藏项仍在行里，画虚线）。 */
export function isHidden(kind: MarketKind, id: string): boolean {
  const cached = AppStorage.get<string>(marketHiddenKey(kind));
  if (cached === undefined || cached.length === 0) return false;
  return cached.split(',').indexOf(id) >= 0;
}

/** 把顺序镜像到 AppStorage，让编辑器换页签时不必每次都碰 preferences。 */
export function syncAppStorage(kind: MarketKind, ids: string[]): void {
  AppStorage.setOrCreate<string>(marketOrderKey(kind), ids.join(','));
}

/** 编辑器用：当前应该显示的 id 列表（顺序 = 用户顺序，内容 = 可见集合）。 */
export function visibleIds(kind: MarketKind): string[] {
  const cached = AppStorage.get<string>(marketOrderKey(kind));
  if (cached !== undefined && cached.length > 0) {
    const out: string[] = [];
    const parts = cached.split(',');
    const hidden = AppStorage.get<string>(marketHiddenKey(kind)) ?? '';
    for (let i = 0; i < parts.length; i++) {
      const id = parts[i];
      if (id.length === 0) continue;
      if (hidden.length > 0 && hidden.split(',').indexOf(id) >= 0) continue;
      out.push(id);
    }
    // 极端情况：用户把某一类全隐藏了（市场页已经拦住，这里再兜一层）
    if (out.length === 0) return canonicalIds(kind);
    return out;
  }
  return canonicalIds(kind);
}

/** 启动时（EntryAbility 或页面 aboutToAppear）调一次，把三份顺序灌进 AppStorage。 */
export function warmUp(context: common.UIAbilityContext): void {
  syncAppStorage('film', loadOrder(context, 'film'));
  syncAppStorage('paper', loadOrder(context, 'paper'));
  syncAppStorage('frame', loadOrder(context, 'frame'));
  syncHiddenAppStorage('film', loadHidden(context, 'film'));
  syncHiddenAppStorage('paper', loadHidden(context, 'paper'));
  syncHiddenAppStorage('frame', loadHidden(context, 'frame'));
  AppStorage.setOrCreate<boolean>(APP_KEY.LIVE_CARDS, loadLiveCards(context));
}

// ---------------------------------------------------------------------------
// 卡片实时预览开关
// ---------------------------------------------------------------------------

/**
 * 是否用当前照片实时渲染胶片/边框/相纸卡片。
 * 默认 **true**：v0.14 本来就是这行为，升级后不应突然变样。
 * 关掉只是**不再入队**——已经落盘的缩略图仍可用，不主动删缓存。
 */
export function loadLiveCards(context: common.UIAbilityContext): boolean {
  try {
    return store(context).getSync(KEY_LIVE_CARDS, true) as boolean;
  } catch (error) {
    return true;
  }
}

export function saveLiveCards(context: common.UIAbilityContext, on: boolean): void {
  try {
    const prefs = store(context);
    prefs.putSync(KEY_LIVE_CARDS, on);
    enqueueFlush(prefs);
  } catch (error) {
    // 存不下不影响本次会话
  }
  AppStorage.setOrCreate<boolean>(APP_KEY.LIVE_CARDS, on);
  // 预览开关也是配置：关掉后编辑器要重建卡片行，不能等下次进页面。
  bumpMarketRev();
}

/** 页面内部用：AppStorage 里没有值时按"开"处理（与 loadLiveCards 缺省一致）。 */
export function liveCardsEnabled(): boolean {
  return AppStorage.get<boolean>(APP_KEY.LIVE_CARDS) ?? true;
}
