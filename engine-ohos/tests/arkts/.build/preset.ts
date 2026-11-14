/**
 * 做什么：配方库（Preset）的数据模型 + 纯函数内核（Sprint C1-a）。
 * 依赖谁：`services/projectStore` 的 `Recipe`（仅类型）、各参数层的默认值/解析函数。
 *         **不 import 任何 @kit**——本文件必须能在 Node 上 `--experimental-strip-types` 直跑，
 *         否则 `applyPlan` / 导入校验这些最该被单测覆盖的逻辑就只能连设备才能验。
 * 被谁用：`services/presetService.ets`（读写/导入导出）、`engine-ohos/tests/arkts/preset_test.mjs`。
 *
 * 关键约定：
 * - `PresetBody` **复用** `Recipe` 的字段（不另造一套），只多一个 `schema`；
 * - 保存时不把 `undefined` 的块补成中性——`applyPlan` 的「undefined 保留当前值」靠它；
 * - 导入时才逐字段补默认值（`normalizePresetBody`），缺字段不整体失败；
 * - `applyPlan` 一次算完全部差异，UI 只 rebuild 一次。
 */
import type { Recipe } from '../services/projectStore';
import { DEFAULT_FILM_ID, DEFAULT_PAPER_ID, defaultPaperFor, findFilm, findPaper } from './materials.ts';
import { NEUTRAL_PRINT } from './printParams.ts';
import type { PrintParams } from './printParams.ts';
import { NEUTRAL_SHOOT, normalizeShoot } from './shootParams.ts';
import type { ShootParams } from './shootParams.ts';
import { FRAME_FORMATS, NEUTRAL_FRAME, normalizeFrame } from './frameParams.ts';
import type { FrameParams } from './frameParams.ts';
import { parseCurves, parseGrade, parseHsl, parseLgg } from './gradeParams.ts';
import type { CurvesParams, GradeParams, HslParams, LggParams } from './gradeParams.ts';
import { parseGeometry } from './geometryParams.ts';
import type { GeometryParams } from './geometryParams.ts';
import { normalizeLocalAdjust } from './localAdjust.ts';
import type { LocalAdjustParams } from './localAdjust.ts';

/** 当前配方文件格式版本。读到别的版本一律拒绝（导入）或跳过（列表）。 */
export const PRESET_SCHEMA = 1;
/** 名称上限：24 个 Unicode 码点（不是 UTF-16 码元，emoji 只算 1 个）。 */
export const PRESET_NAME_MAX = 24;
/** 缩略图长边（px）。调用方传 PixelMap 时由 presetService 等比缩到这里。 */
export const PRESET_THUMB_LONG_EDGE = 320;
/** 列表里 `thumbPath` 为空串时表示没有缩略图（UI 画占位）。 */
export const NO_THUMB = '';
/** 导入文件缺失名称时的兜底名。 */
export const FALLBACK_PRESET_NAME = '未命名配方';

const ID_ALPHABET = 'abcdefghijklmnopqrstuvwxyz0123456789';

/** 配方元数据：列表页只读这些，不解码缩略图、不碰参数块。 */
export interface PresetMeta {
  id: string;
  name: string;
  createdAt: number;
  updatedAt: number;
  filmId: string;
  paperId: string;
  /** 片门 id（`frameParams.FRAME_FORMATS` 里的 `id`，不是 label）。 */
  frameId: string;
  /** `filesDir/presets/<id>/thumb.jpg` 的绝对路径；空串 = 没有缩略图。 */
  thumbPath: string;
}

/**
 * 配方正文：与 `Recipe` 同构复用，外加 `schema`。
 * 项目专属字段（`sourceWidth` / `sourceHeight` / `createdAt` / `updatedAt`）虽然存在，
 * 但 `applyPlan` **不会**用配方里的值覆盖当前项目——它们只是为了让类型与 `Recipe` 对齐。
 *
 * v0.48.2 M1：参数块全部可选。缺字段的配方在 `applyPlan` 里保留当前值，
 * 不得因为缺块就被补成中性值而清空 LGG/曲线/HSL/几何。
 */
export interface PresetBody {
  schema: number;
  filmId: string;
  paperId: string;
  print?: PrintParams;
  shoot?: ShootParams;
  frame?: FrameParams;
  grade?: GradeParams;
  lgg?: LggParams;
  curves?: CurvesParams;
  hsl?: HslParams;
  geometry?: GeometryParams;
  localAdjust?: LocalAdjustParams;
  sourceWidth: number;
  sourceHeight: number;
  sourceBits: number;
  createdAt: number;
  updatedAt: number;
}

/** `preset.json` 的完整内容。 */
export interface PresetFile {
  meta: PresetMeta;
  body: PresetBody;
  /** 兼容：也接受把 schema 写在顶层的老文件。 */
  schema?: number;
}

/** `applyPlan` 的结果：UI 拿着 `merged` 一次性 rebuild，三个布尔决定哪些页签要刷新。 */
export interface ApplyPlan {
  merged: Recipe;
  shootChanged: boolean;
  printChanged: boolean;
  gradeChanged: boolean;
  /** m4：几何/局部调整也要通知 UI（此前改了却没人刷新）。 */
  geometryChanged: boolean;
  localChanged: boolean;
}

// ---------------------------------------------------------------------------
// 名称 / id
// ---------------------------------------------------------------------------

/**
 * 去首尾空白并截到 24 个码点。
 * 注意：空串不在这里抛——`assertPresetName` 才负责拒绝，UI 可以先实时显示净化后的名字。
 */
/** 按 Unicode 码点切分：emoji 只算 1 个「字」，与用户直觉一致。 */
function codePointsOf(text: string): string[] {
  const out: string[] = [];
  for (let i = 0; i < text.length; i++) {
    const cp = text.codePointAt(i);
    if (cp !== undefined && cp > 0xFFFF) {
      out.push(text.substring(i, i + 2));
      i++;
    } else {
      out.push(text.charAt(i));
    }
  }
  return out;
}

export function normalizePresetName(raw: string): string {
  if (raw === null || raw === undefined) return '';
  const trimmed = raw.trim();
  const chars: string[] = codePointsOf(trimmed);
  if (chars.length <= PRESET_NAME_MAX) return trimmed;
  return chars.slice(0, PRESET_NAME_MAX).join('');
}

/** 保存/重命名入口用：空名抛中文 Error，返回净化后的名字。 */
export function assertPresetName(raw: string): string {
  const name = normalizePresetName(raw);
  if (name.length === 0) throw new Error('配方名称不能为空');
  return name;
}

/** 同名检测只给 UI 提示用；保存**不**拒绝同名（用户允许有多个「Portra 暖调」）。 */
export function hasSameName(metas: PresetMeta[], name: string): boolean {
  const key = normalizePresetName(name);
  if (key.length === 0) return false;
  for (let i = 0; i < metas.length; i++) {
    if (normalizePresetName(metas[i].name) === key) return true;
  }
  return false;
}

/**
 * 导入/复制时给重名让路：`名字` → `名字(1)` → `名字(2)`…
 * 后缀计入 24 字上限，emoji 仍按码点算；`taken` 里是已存在的名字（大小写/空白不敏感）。
 * 找不到可用名（>999 条重名）时返回原名，交给调用方自行处理。
 */
export function uniquePresetName(raw: string, taken: string[]): string {
  const base = normalizePresetName(raw);
  if (base.length === 0) return '';
  const keys: string[] = [];
  for (let i = 0; i < taken.length; i++) {
    keys.push(normalizePresetName(taken[i]));
  }
  if (keys.indexOf(base) < 0) return base;
  const baseChars: string[] = codePointsOf(base);
  for (let n = 1; n < 1000; n++) {
    const suffix = `(${n})`;
    const keep = Math.max(1, PRESET_NAME_MAX - suffix.length);
    const candidate = `${baseChars.slice(0, keep).join('')}${suffix}`;
    if (keys.indexOf(candidate) < 0) return candidate;
  }
  return base;
}

/** 时间戳 + 6 位随机后缀；同毫秒连续保存也不会撞。 */
/**
 * 分享/落盘文件名：去掉路径分隔符与文件系统非法字符，保留中文，补 `.latentpreset`。
 * 长名按 `PRESET_NAME_MAX` 截断（m1），避免 picker 拒绝超长文件名。
 * 放这里（而不是 presetService）是为了让 Node 单测能直接覆盖。
 */
export function shareFileName(name: string): string {
  const limited = normalizePresetName(name);
  let out = '';
  for (let i = 0; i < limited.length; i++) {
    const ch = limited.charAt(i);
    out += '/\\:*?"<>|'.indexOf(ch) >= 0 ? '_' : ch;
  }
  return `${out.length > 0 ? out : '配方'}.latentpreset`;
}

export function newPresetId(now: number = Date.now()): string {
  let suffix = '';
  for (let i = 0; i < 6; i++) {
    suffix += ID_ALPHABET.charAt(Math.floor(Math.random() * ID_ALPHABET.length));
  }
  return `${now.toString(36)}-${suffix}`;
}

// ---------------------------------------------------------------------------
// 导入解析 / 默认值补齐
// ---------------------------------------------------------------------------

function knownFrameId(id: string): boolean {
  for (let i = 0; i < FRAME_FORMATS.length; i++) {
    if (FRAME_FORMATS[i].id === id) return true;
  }
  return false;
}

function normalizePrint(raw: PrintParams | null | undefined): PrintParams {
  if (raw === null || raw === undefined) return NEUTRAL_PRINT;
  const b = NEUTRAL_PRINT;
  return {
    print_exposure: raw.print_exposure ?? b.print_exposure,
    m_filter_shift: raw.m_filter_shift ?? b.m_filter_shift,
    y_filter_shift: raw.y_filter_shift ?? b.y_filter_shift,
    preflash_exposure: raw.preflash_exposure ?? b.preflash_exposure,
    contrast_mask_active: raw.contrast_mask_active ?? b.contrast_mask_active,
    contrast_mask_highlights: raw.contrast_mask_highlights ?? b.contrast_mask_highlights,
    contrast_mask_shadows: raw.contrast_mask_shadows ?? b.contrast_mask_shadows,
    contrast_mask_core: raw.contrast_mask_core ?? b.contrast_mask_core,
    contrast_mask_scale: raw.contrast_mask_scale ?? b.contrast_mask_scale,
    glare_amount: raw.glare_amount ?? b.glare_amount,
    scanner_lens_blur: raw.scanner_lens_blur ?? b.scanner_lens_blur,
    scanner_white_correction: raw.scanner_white_correction ?? b.scanner_white_correction,
    scanner_black_correction: raw.scanner_black_correction ?? b.scanner_black_correction,
    c_filter_neutral: raw.c_filter_neutral ?? b.c_filter_neutral,
    m_filter_neutral: raw.m_filter_neutral ?? b.m_filter_neutral,
    y_filter_neutral: raw.y_filter_neutral ?? b.y_filter_neutral,
    enlarger_illuminant: raw.enlarger_illuminant ?? b.enlarger_illuminant,
    glare_active: raw.glare_active ?? b.glare_active
  };
}

/** 片门块：缺字段补中性，并把未知的 `overscan_format` 拉回 135。 */
function normalizeFrameBlock(raw: FrameParams | null | undefined): FrameParams {
  const frame = normalizeFrame(raw === null || raw === undefined ? NEUTRAL_FRAME : raw);
  if (!knownFrameId(frame.overscan_format)) {
    frame.overscan_format = NEUTRAL_FRAME.overscan_format;
  }
  return frame;
}

/**
 * 导入用：缺什么补什么，**从不整体失败**。
 * 规则（与 `projectStore.readRecipe` 的宽松读法一致，但更完整）：
 * - `filmId` 不存在于 `materials.ets` → 默认胶片；
 * - `paperId` 不存在 → 该胶片配对的默认相纸；
 * - `frame` 缺失/片门未知 → 中性边框（135）；
 * - `print` / `shoot` / `grade` / `lgg` / `curves` / `hsl` / `geometry` 缺失或脏 → 各层中性。
 */
export function normalizePresetBody(raw: PresetBody | null | undefined): PresetBody {
  const has = raw !== null && raw !== undefined;
  const rawFilmId = has ? raw.filmId : '';
  const filmId = findFilm(rawFilmId) !== null ? rawFilmId : DEFAULT_FILM_ID;
  const film = findFilm(filmId);
  const rawPaperId = has ? raw.paperId : '';
  const paperId = findPaper(rawPaperId) !== null
    ? rawPaperId
    : (film !== null ? defaultPaperFor(film).id : DEFAULT_PAPER_ID);
  const now = Date.now();
  const sourceWidth = has && typeof raw.sourceWidth === 'number' ? raw.sourceWidth : 0;
  const sourceHeight = has && typeof raw.sourceHeight === 'number' ? raw.sourceHeight : 0;
  const sourceBits = has && typeof raw.sourceBits === 'number' ? raw.sourceBits : 8;
  const createdAt = has && typeof raw.createdAt === 'number' ? raw.createdAt : now;
  const updatedAt = has && typeof raw.updatedAt === 'number' ? raw.updatedAt : now;
  const body: PresetBody = {
    schema: PRESET_SCHEMA,
    filmId: filmId,
    paperId: paperId,
    print: normalizePrint(has ? raw.print : undefined),
    shoot: normalizeShoot(has && raw.shoot !== null && raw.shoot !== undefined
      ? raw.shoot : NEUTRAL_SHOOT),
    frame: normalizeFrameBlock(has ? raw.frame : undefined),
    grade: parseGrade(has ? raw.grade : undefined),
    lgg: parseLgg(has ? raw.lgg : undefined),
    curves: parseCurves(has ? raw.curves : undefined),
    hsl: parseHsl(has ? raw.hsl : undefined),
    geometry: parseGeometry(has ? raw.geometry : undefined),
    localAdjust: normalizeLocalAdjust(has ? raw.localAdjust : undefined),
    sourceWidth: sourceWidth,
    sourceHeight: sourceHeight,
    sourceBits: sourceBits,
    createdAt: createdAt,
    updatedAt: updatedAt
  };
  return body;
}

function normalizeMeta(raw: PresetMeta | null | undefined): PresetMeta {
  const now = Date.now();
  const has = raw !== null && raw !== undefined;
  const name = has ? normalizePresetName(raw.name) : '';
  const frameId = has && knownFrameId(raw.frameId) ? raw.frameId : NEUTRAL_FRAME.overscan_format;
  return {
    id: has ? raw.id : '',
    name: name.length > 0 ? name : FALLBACK_PRESET_NAME,
    createdAt: has && typeof raw.createdAt === 'number' ? raw.createdAt : now,
    updatedAt: has && typeof raw.updatedAt === 'number' ? raw.updatedAt : now,
    filmId: has ? raw.filmId : DEFAULT_FILM_ID,
    paperId: has ? raw.paperId : DEFAULT_PAPER_ID,
    frameId: frameId,
    thumbPath: has && typeof raw.thumbPath === 'string' ? raw.thumbPath : NO_THUMB
  };
}

/**
 * 导入专用：解析 + 校验 `schema` / 必填字段，失败抛**带原因的中文 Error**。
 * 列表/加载不要用它——那边要的是「坏文件静默跳过」，用 `parsePresetFile`。
 */
export function decodePresetFile(text: string): PresetFile {
  let parsed: PresetFile;
  try {
    parsed = JSON.parse(text) as PresetFile;
  } catch (error) {
    throw new Error('不是有效的配方文件：JSON 解析失败');
  }
  if (parsed === null || parsed === undefined) {
    throw new Error('不是有效的配方文件：内容为空');
  }
  if (parsed.body === null || parsed.body === undefined) {
    throw new Error('不是有效的配方文件：缺少 body');
  }
  const schema = parsed.body.schema !== undefined ? parsed.body.schema : parsed.schema;
  if (schema !== PRESET_SCHEMA) {
    throw new Error(`不支持的配方版本：${schema === undefined ? '缺失' : `${schema}`}（需要 ${PRESET_SCHEMA}）`);
  }
  if (parsed.meta === null || parsed.meta === undefined ||
    typeof parsed.meta.id !== 'string' || parsed.meta.id.length === 0) {
    throw new Error('不是有效的配方文件：缺少配方 id');
  }
  const raw = parsed.body;
  const defaults = normalizePresetBody(raw);
  // v0.48.2 M1：缺块保持 undefined（applyPlan 会保留当前值），只在块存在时补块内默认。
  const body: PresetBody = {
    schema: PRESET_SCHEMA,
    filmId: defaults.filmId,
    paperId: defaults.paperId,
    print: raw.print !== null && raw.print !== undefined ? normalizePrint(raw.print) : undefined,
    shoot: raw.shoot !== null && raw.shoot !== undefined ? normalizeShoot(raw.shoot) : undefined,
    frame: raw.frame !== null && raw.frame !== undefined ? normalizeFrameBlock(raw.frame) : undefined,
    grade: raw.grade !== null && raw.grade !== undefined ? parseGrade(raw.grade) : undefined,
    lgg: raw.lgg !== null && raw.lgg !== undefined ? parseLgg(raw.lgg) : undefined,
    curves: raw.curves !== null && raw.curves !== undefined ? parseCurves(raw.curves) : undefined,
    hsl: raw.hsl !== null && raw.hsl !== undefined ? parseHsl(raw.hsl) : undefined,
    geometry: raw.geometry !== null && raw.geometry !== undefined ? parseGeometry(raw.geometry) : undefined,
    localAdjust: raw.localAdjust !== null && raw.localAdjust !== undefined
      ? normalizeLocalAdjust(raw.localAdjust) : undefined,
    sourceWidth: typeof raw.sourceWidth === 'number' ? raw.sourceWidth : 0,
    sourceHeight: typeof raw.sourceHeight === 'number' ? raw.sourceHeight : 0,
    sourceBits: typeof raw.sourceBits === 'number' ? raw.sourceBits : 8,
    createdAt: typeof raw.createdAt === 'number' ? raw.createdAt : Date.now(),
    updatedAt: typeof raw.updatedAt === 'number' ? raw.updatedAt : Date.now()
  };
  // 老文件可能只把片门放在 meta.frameId：body.frame 缺失时用它兜一下。
  if (body.frame === undefined) {
    if (typeof parsed.meta.frameId === 'string' && knownFrameId(parsed.meta.frameId)) {
      const frame = normalizeFrame(NEUTRAL_FRAME);
      frame.overscan_format = parsed.meta.frameId;
      body.frame = frame;
    }
  }
  const meta = normalizeMeta(parsed.meta);
  // 元数据里的材料 id 以补齐后的 body 为准，避免 meta/body 各说各话。
  meta.filmId = body.filmId;
  meta.paperId = body.paperId;
  meta.frameId = body.frame !== undefined
    ? body.frame.overscan_format : NEUTRAL_FRAME.overscan_format;
  return { meta: meta, body: body };
}

/** 列表/加载用：任何解析/校验失败都返回 null，由调用方决定跳过还是记日志。 */
export function parsePresetFile(text: string): PresetFile | null {
  try {
    return decodePresetFile(text);
  } catch (error) {
    return null;
  }
}

// ---------------------------------------------------------------------------
// 套用语义
// ---------------------------------------------------------------------------

function sameJson(a: Object | undefined, b: Object | undefined): boolean {
  if (a === undefined && b === undefined) return true;
  if (a === undefined || b === undefined) return false;
  return JSON.stringify(a) === JSON.stringify(b);
}

/**
 * 一次算完「把配方套到当前项目」的全部差异。
 *
 * 规则（逐条对应验收）：
 * 1. `preset` 里为 `undefined` 的字段 → 保留 `current` 的值；
 * 2. `grade` / `lgg` / `curves` / `hsl` → **整块覆盖**，不做逐键合并；
 * 3. 项目专属字段（`sourceWidth` / `sourceHeight` / `sourceBits` / 时间戳，以及
 *    `sourceExif` / `sourceUri` / `sourceBytes` / `sourceHash`）永远用 `current`——
 *    配方只管「怎么显影」，不管「这张照片是谁」；漏带会让批量套配方把相机 EXIF 永久抹掉；
 * 3b. `neutralManual` 跟着印相块走、`latitudeCurve` 跟着前期块走：配方给了那一块就回到
 *    「没手调 / 没测过」（配方正文里没有这两个键，与编辑器套用后的状态一致），
 *    配方没给那一块（保留 `current` 的参数）就连同它的标记一起保留；
 * 4. 三个布尔分别表示：前期层（shoot）、印相层（print）、调色层（grade+lgg+curves+hsl）是否变化。
 *
 * UI 只应拿 `merged` 做一次 rebuild，**绝不**按字段逐个 set。
 */
export function applyPlan(current: Recipe, preset: PresetBody): ApplyPlan {
  const merged: Recipe = {
    filmId: preset.filmId ?? current.filmId,
    paperId: preset.paperId ?? current.paperId,
    print: preset.print ?? current.print,
    shoot: preset.shoot ?? current.shoot,
    frame: preset.frame ?? current.frame,
    grade: preset.grade ?? current.grade,
    lgg: preset.lgg ?? current.lgg,
    curves: preset.curves ?? current.curves,
    hsl: preset.hsl ?? current.hsl,
    geometry: preset.geometry ?? current.geometry,
    localAdjust: preset.localAdjust ?? current.localAdjust,
    sourceWidth: current.sourceWidth,
    sourceHeight: current.sourceHeight,
    sourceBits: current.sourceBits,
    createdAt: current.createdAt,
    updatedAt: current.updatedAt
  };
  // 可选键只在有值时才写：`merged` 会被整份 JSON 序列化 / 深比较，凭空多出
  // `sourceExif: undefined` 这类键会让「套回原配方 = 还原」不再成立。
  // 源图信息（规则 3）：永远是当前项目的。
  if (current.sourceExif !== undefined) merged.sourceExif = current.sourceExif;
  if (current.sourceUri !== undefined) merged.sourceUri = current.sourceUri;
  if (current.sourceBytes !== undefined) merged.sourceBytes = current.sourceBytes;
  if (current.sourceHash !== undefined) merged.sourceHash = current.sourceHash;
  // v0.55.0 leftover / 项 3：迁移标记描述的是这个项目，不是配方。
  if (current.gateCropMigrated !== undefined) merged.gateCropMigrated = current.gateCropMigrated;
  // 规则 3b：标记跟着它所描述的那一块参数走。
  if (preset.print === undefined) {
    if (current.neutralManual !== undefined) merged.neutralManual = current.neutralManual;
  } else if (current.neutralManual === true) {
    merged.neutralManual = false;
  }
  if (preset.shoot === undefined && current.latitudeCurve !== undefined) {
    merged.latitudeCurve = current.latitudeCurve;
  }
  const shootChanged = !sameJson(merged.shoot, current.shoot);
  const printChanged = !sameJson(merged.print, current.print);
  const gradeChanged = !sameJson(merged.grade, current.grade) ||
    !sameJson(merged.lgg, current.lgg) ||
    !sameJson(merged.curves, current.curves) ||
    !sameJson(merged.hsl, current.hsl);
  const geometryChanged = !sameJson(merged.geometry, current.geometry);
  const localChanged = !sameJson(merged.localAdjust, current.localAdjust);
  return {
    merged: merged,
    shootChanged: shootChanged,
    printChanged: printChanged,
    gradeChanged: gradeChanged,
    geometryChanged: geometryChanged,
    localChanged: localChanged
  };
}

// ---------------------------------------------------------------------------
// 索引顺序
// ---------------------------------------------------------------------------

/**
 * 把用户拖拽后的 `order` 与现有 `current` 合并成新的 id 顺序：
 * - 只保留 `current` 里存在的 id（已删除的脏 id 丢掉）；
 * - `order` 里重复的 id 只留第一次；
 * - `current` 里没出现在 `order` 的 id 按原顺序追加到末尾（用户不会丢配方）。
 *
 * 幂等：`mergeOrder(mergeOrder(cur, order), order)` 与 `mergeOrder(cur, order)` 相同。
 */
export function mergeOrder(current: string[], order: string[]): string[] {
  const seen: Set<string> = new Set<string>();
  const out: string[] = [];
  for (let i = 0; i < order.length; i++) {
    const id = order[i];
    if (seen.has(id)) continue;
    if (current.indexOf(id) < 0) continue;
    seen.add(id);
    out.push(id);
  }
  for (let i = 0; i < current.length; i++) {
    const id = current[i];
    if (seen.has(id)) continue;
    seen.add(id);
    out.push(id);
  }
  return out;
}
