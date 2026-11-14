/**
 * 做什么：首页「同组多帧」分组算法（B 选片的纯函数部分）。
 * 依赖谁：无（不 import @kit、不用 ArkTS 装饰器；Node 单测直接跑同一份代码）。
 * 被谁用：services/projectStore（把 `sourceExif.dateTime` 落成 `ProjectMeta.shotAt`）、
 *         pages/S1Home（卡片徽标 + 对比面板）。
 *
 * 为什么只有一轨（v0.54.0）：之前「无拍摄时间 → 按导入时间同一天同一小时归批」会把
 * 一次导入的 5 张重复照片显示成 ×5（用户：「我导入了五张重复的，你展示 X5 是为了什么」）。
 * 现在只认**真连拍**：必须有拍摄时间、相邻间隔 ≤ 1.5 s、且时间不全相同；
 * 无拍摄时间的一律单张。内容完全相同（文件字节数 + SHA-256 都相同）的副本不计数。
 *
 * 聚类是**链式**的：排序后只和上一张比。A/B 差 0.8s、B/C 差 0.8s、A/C 差 1.6s 时三张同组，
 * 这是连拍的正常形态；反过来若两张之间断了 1.5 秒以上，就开新组。
 */

/** 两张照片的拍摄时间差 ≤ 该值视为同一次拍摄（毫秒）。 */
export const SHOT_GROUP_WINDOW_MS = 1500;

/** 分组输入：首页 `ProjectMeta` 里只需要这几个字段。 */
export interface PhotoTimeInput {
  id: string;
  /** 拍摄时间（epoch ms）。0 = 源图没有拍摄时间（RAW / TIFF / 老项目）。 */
  shotAt: number;
  /** 导入（建项）时间（epoch ms）：只用于组间排序兜底。 */
  importedAt: number;
  /** 源图字节数；与 `hash` 一起判「内容完全相同」。0 = 老项目没有这个信息。 */
  bytes?: number;
  /** 源图 SHA-256；与 `bytes` 一起判「内容完全相同」。空串 = 老项目没有这个信息。 */
  hash?: string;
}

/** `shot` = 按拍摄时间聚类；`import` = 无拍摄时间的单张（不再按导入时间归批）。 */
export type PhotoGroupKind = 'shot' | 'import';

export interface PhotoGroup {
  /** 稳定键：`shot:<首张拍摄毫秒>` / `import:<照片 id>`；只用于日志与测试断言。 */
  key: string;
  kind: PhotoGroupKind;
  /** 组内最晚时间（拍摄或导入），组间排序用。 */
  latestAt: number;
  /** 组内排序：有拍摄时间按拍摄时间，否则按导入时间；同一时刻按 id，保证可复现。 */
  items: PhotoTimeInput[];
}

/** 首页徽标需要的信息：组大小 + 这张在组内的序号（从 0 开始）。 */
export interface GroupBadge {
  key: string;
  count: number;
  index: number;
}

function hasShotTime(item: PhotoTimeInput): boolean {
  return item.shotAt > 0;
}

/** 组内排序用的时间：有拍摄时间就按它，否则退回导入时间。 */
export function photoSortTime(item: PhotoTimeInput): number {
  return hasShotTime(item) ? item.shotAt : item.importedAt;
}

function compareItems(a: PhotoTimeInput, b: PhotoTimeInput): number {
  const ta = photoSortTime(a);
  const tb = photoSortTime(b);
  if (ta !== tb) return ta - tb;
  if (a.id === b.id) return 0;
  return a.id < b.id ? -1 : 1;
}

/**
 * EXIF `DateTimeOriginal`（`YYYY:MM:DD HH:MM:SS`，本地时间）→ epoch ms。
 * 格式不合法 / 年份荒谬 → 0（调用方按「没有拍摄时间」处理，不抛错、不编造）。
 */
export function parseExifDateTime(text: string | undefined): number {
  if (text === undefined || text.length < 19) return 0;
  if (!/^\d{4}:\d{2}:\d{2} \d{2}:\d{2}:\d{2}$/.test(text)) return 0;
  const year = Number(text.substring(0, 4));
  const month = Number(text.substring(5, 7));
  const day = Number(text.substring(8, 10));
  const hour = Number(text.substring(11, 13));
  const minute = Number(text.substring(14, 16));
  const second = Number(text.substring(17, 19));
  if (year < 1900 || year > 2200) return 0;
  if (month < 1 || month > 12 || day < 1 || day > 31) return 0;
  if (hour > 23 || minute > 59 || second > 59) return 0;
  const ts = new Date(year, month - 1, day, hour, minute, second).getTime();
  return Number.isFinite(ts) && ts > 0 ? ts : 0;
}

/** 内容指纹：字节数 + SHA-256 都齐才算「同一份内容」；缺任一项返回空串（不参与去重）。 */
function contentKey(item: PhotoTimeInput): string {
  const bytes = item.bytes !== undefined ? item.bytes : 0;
  const hash = item.hash !== undefined ? item.hash : '';
  if (bytes <= 0 || hash.length === 0) return '';
  return `${bytes}:${hash}`;
}

function finishGroup(key: string, kind: PhotoGroupKind, items: PhotoTimeInput[]): PhotoGroup {
  const sorted = items.slice();
  sorted.sort(compareItems);
  let latestAt = 0;
  for (let i = 0; i < sorted.length; i++) {
    const at = photoSortTime(sorted[i]);
    if (at > latestAt) latestAt = at;
  }
  return { key: key, kind: kind, latestAt: latestAt, items: sorted };
}

/**
 * 把照片分组。返回值包含所有组（含只有 1 张的组）；调用方用 `items.length >= 2`
 * 决定是否显示「对比」入口。
 *
 * 规则（v0.54.0）：
 * 1. 只有 `shotAt > 0` 的照片参与连拍聚类；无拍摄时间的一律单张。
 * 2. 相邻间隔 ≤ 1.5 s 才算同一次连拍；**整组时间完全相同时不成组**（那是重复导入，不是连拍）。
 * 3. 内容完全相同（bytes + SHA-256）的副本只保留一张参与聚类，其余落为单张（不计 ×N）。
 */
export function groupPhotos(items: PhotoTimeInput[]): PhotoGroup[] {
  const timed: PhotoTimeInput[] = [];
  const untimed: PhotoTimeInput[] = [];
  for (let i = 0; i < items.length; i++) {
    if (hasShotTime(items[i])) timed.push(items[i]);
    else untimed.push(items[i]);
  }

  const groups: PhotoGroup[] = [];
  const singletons: PhotoTimeInput[] = [];

  // 1) 有拍摄时间：排序后链式聚类，相邻差 ≤ 1.5s 归同组；同内容副本不进组。
  timed.sort(compareItems);
  let shotBucket: PhotoTimeInput[] = [];
  let bucketContent: Set<string> = new Set<string>();
  const flushShotBucket = (): void => {
    if (shotBucket.length >= 2 && !allSameShotTime(shotBucket)) {
      groups.push(finishGroup(`shot:${shotBucket[0].shotAt}`, 'shot', shotBucket));
    } else {
      for (let i = 0; i < shotBucket.length; i++) singletons.push(shotBucket[i]);
    }
    shotBucket = [];
    bucketContent = new Set<string>();
  };

  for (let i = 0; i < timed.length; i++) {
    const item = timed[i];
    const key = contentKey(item);
    if (shotBucket.length === 0) {
      shotBucket.push(item);
      if (key.length > 0) bucketContent.add(key);
      continue;
    }
    const prev = shotBucket[shotBucket.length - 1];
    if (item.shotAt - prev.shotAt > SHOT_GROUP_WINDOW_MS) {
      flushShotBucket();
      shotBucket.push(item);
      if (key.length > 0) bucketContent.add(key);
      continue;
    }
    if (key.length > 0 && bucketContent.has(key)) {
      // 同一张图被重复导入：不增加组内帧数，单独落为单张。
      singletons.push(item);
      continue;
    }
    shotBucket.push(item);
    if (key.length > 0) bucketContent.add(key);
  }
  flushShotBucket();

  // 2) 没有拍摄时间：不再按导入时间归批，每张自成一单张组。
  for (let i = 0; i < untimed.length; i++) {
    singletons.push(untimed[i]);
  }
  for (let i = 0; i < singletons.length; i++) {
    groups.push(finishGroup(`import:${singletons[i].id}`, 'import', [singletons[i]]));
  }

  // 组间按「最新一张」倒序：与首页 `updatedAt` 排序方向一致，面板标题也读得懂。
  groups.sort((a: PhotoGroup, b: PhotoGroup): number => {
    if (a.latestAt !== b.latestAt) return b.latestAt - a.latestAt;
    if (a.key === b.key) return 0;
    return a.key < b.key ? -1 : 1;
  });
  return groups;
}

/** 整组拍摄时间是否完全相同：重复导入（同一 EXIF 时间）不算连拍。 */
function allSameShotTime(bucket: PhotoTimeInput[]): boolean {
  for (let i = 1; i < bucket.length; i++) {
    if (bucket[i].shotAt !== bucket[0].shotAt) return false;
  }
  return true;
}

/**
 * 照片 id → 徽标信息。只收「组内 ≥2 张」的组：单张不显示对比入口。
 * 同一张照片只会出现在一个组里，所以后写不会覆盖前写。
 */
export function groupBadges(items: PhotoTimeInput[]): Map<string, GroupBadge> {
  const map = new Map<string, GroupBadge>();
  const groups = groupPhotos(items);
  for (let g = 0; g < groups.length; g++) {
    const group = groups[g];
    if (group.items.length < 2) continue;
    for (let i = 0; i < group.items.length; i++) {
      const badge: GroupBadge = { key: group.key, count: group.items.length, index: i };
      map.set(group.items[i].id, badge);
    }
  }
  return map;
}

/** 面板里显示的时间：`MM-DD HH:mm`（本地时间）；0 → 空串。 */
export function groupTimeLabel(ts: number): string {
  if (!Number.isFinite(ts) || ts <= 0) return '';
  const d = new Date(ts);
  const pad2 = (n: number): string => (n < 10 ? `0${n}` : `${n}`);
  return `${pad2(d.getMonth() + 1)}-${pad2(d.getDate())} ${pad2(d.getHours())}:${pad2(d.getMinutes())}`;
}
