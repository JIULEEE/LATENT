/**
 * 做什么：预览缩略图磁盘缓存的**文件名规则**与「哪张算命中、哪张只是旧图」的判定——纯函数。
 * 依赖谁：无。
 * 被谁用：services/presetPreviewService（配方卡片）、services/marketPreviewService（市场详情）。
 *
 * 为什么：两处原来都用 `startsWith(prefix)` 找文件，前缀匹配会认错人：
 *   - 配方：精确键没命中时取任意 `<id>_*.jpg` 当**正式缓存**返回并写内存表，不再重渲——
 *     配方正文改过之后卡片永远是旧效果；`abc` 还会捡到 `abc_def` 的图。
 *   - 市场：`film_kodak_portra_800_` 是 `film_kodak_portra_800_push1_560x373_<rev>.jpg` 的前缀，
 *     Portra 800 的详情会显示 push1 的成片。
 * 这里把文件名严格拆成字段再比，旧图只算「占位」（stale），由调用方先显示、同时重渲、渲完删掉。
 */

export interface PreviewFile {
  name: string;
  width: number;
  height: number;
}

export interface PreviewPick {
  /** 精确键命中的那张；没有就是 null。 */
  exact: PreviewFile | null;
  /** 同一 id、键不同的旧图（正文改过 / 实现版本变了）。只能当占位，不能当正式缓存。 */
  stale: PreviewFile[];
}

const SIZE_RE = /^([0-9]{1,5})x([0-9]{1,5})$/;
const HASH_RE = /^[0-9a-f]{8}$/;

function sizeOf(text: string): number[] | null {
  const m = SIZE_RE.exec(text);
  if (m === null) return null;
  const w = Number.parseInt(m[1], 10);
  const h = Number.parseInt(m[2], 10);
  if (!(w > 0) || !(h > 0)) return null;
  return [w, h];
}

/**
 * 配方预览：文件名 = `<safeKey>_<8 位十六进制指纹>_<W>x<H>.jpg`。
 * @param names   缓存目录的文件名列表
 * @param safeKey 配方 id 清洗后的文件名主干
 * @param hash    当前正文的指纹（`keyStem` 的后半段）
 */
export function pickPresetPreview(names: string[], safeKey: string, hash: string): PreviewPick {
  const pick: PreviewPick = { exact: null, stale: [] };
  const prefix = `${safeKey}_`;
  for (let i = 0; i < names.length; i++) {
    const name = names[i];
    if (!name.startsWith(prefix) || !name.endsWith('.jpg')) continue;
    // 余下必须**恰好**是 `<hash>_<W>x<H>`：多一段就是别的 id（`abc_def_…`），不是这张卡的图。
    const rest = name.substring(prefix.length, name.length - 4).split('_');
    if (rest.length !== 2 || !HASH_RE.test(rest[0])) continue;
    const size = sizeOf(rest[1]);
    if (size === null) continue;
    const file: PreviewFile = { name: name, width: size[0], height: size[1] };
    if (rest[0] === hash) {
      if (pick.exact === null) pick.exact = file;
    } else {
      pick.stale.push(file);
    }
  }
  return pick;
}

/**
 * 市场详情：文件名 = `<kind>_<id>_<W>x<H>_<rev>.jpg`。只认精确键，
 * `rev` 不同的是别的源图世代，直接当没有（市场没有「先显旧图」这一档）。
 */
export function pickMarketPreview(names: string[], kind: string, id: string, rev: string): PreviewFile | null {
  if (rev.length === 0) return null;
  const prefix = `${kind}_${id}_`;
  const suffix = `_${rev}.jpg`;
  for (let i = 0; i < names.length; i++) {
    const name = names[i];
    if (!name.startsWith(prefix) || !name.endsWith(suffix)) continue;
    if (name.length < prefix.length + suffix.length) continue;
    const size = sizeOf(name.substring(prefix.length, name.length - suffix.length));
    if (size === null) continue;
    return { name: name, width: size[0], height: size[1] };
  }
  return null;
}
