/**
 * 做什么：FR-11 参数卡——把导出那一刻的配方快照画成 1080×1350 的分享图。
 * 依赖谁：@kit.ImageKit（OffscreenCanvas / ImagePacker）、@kit.CoreFileKit、@kit.ArkData、
 *         @kit.LocalizationKit（系统语言）、viewmodels/EditorVM 的纯数据类型、model/cardStrings。
 * 被谁用：EditorVM（快照 + 开关）、ExportPanel（生成 / 分享）。
 *
 * 硬约束：
 * - 纯 Canvas 绘制，不调引擎、不重渲染照片，目标 ≤300 ms；
 * - 参数只来自传入的 RecipeSnapshot，绘制过程中不再读 EditorVM；
 * - 视觉照 设计文档：无阴影、无渐变，强调色只用在标题左侧竖线。
 */
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { i18n } from '@kit.LocalizationKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { preferences } from '@kit.ArkData';
import { RecipeSnapshot } from '../viewmodels/EditorVM';
import { CardStrings, cardStrings, filmTypeLabel, paperTypeLabel } from '../model/cardStrings';
import { CAMERA_FILTERS } from '../model/cameraFilters';
import { SaveOutcome } from '../model/saveOutcome';
import { bindSaveDialogContext, saveToUserLocation } from './saveDialog';

const DOMAIN = 0xA100;
const TAG = 'LatentCard';

/** 卡片尺寸：4:5，社交平台竖版。 */
const CARD_W = 1080;
const CARD_H = 1350;

/** 设计文档 §2 中性炭黑 + §6 唯一强调色。 */
const BG = '#0B0B0C';
const PANEL = '#141416';
const LINE = '#242427';
const TEXT_PRIMARY = '#EDEDEF';
const TEXT_SECONDARY = '#9BA3A8';
const TEXT_TERTIARY = '#9CA2A8';
const ACCENT = '#E8A33D';

const FONT = 'HarmonyOS Sans';

/** 设置开关在 AppStorage / preferences 里的键。 */
export const CARD_ON_EXPORT_KEY = 'cardOnExport';
const CARD_STORE = 'latent_card';
const CARD_STORE_KEY = 'card_on_export';

let cardContext: common.UIAbilityContext | null = null;

/** EditorVM.boot 里调用一次，给 saveCard 提供 filesDir。 */
export function bindCardContext(context: common.UIAbilityContext): void {
  cardContext = context;
}

function store(context: common.UIAbilityContext): preferences.Preferences {
  return preferences.getPreferencesSync(context, { name: CARD_STORE });
}

/** 默认关：没存过 / 读失败都当关，保证关掉后不产生额外文件。 */
export function loadCardOnExport(context: common.UIAbilityContext): boolean {
  try {
    return store(context).getSync(CARD_STORE_KEY, false) as boolean;
  } catch (error) {
    return false;
  }
}

export function saveCardOnExport(context: common.UIAbilityContext, enabled: boolean): void {
  try {
    const prefs = store(context);
    prefs.putSync(CARD_STORE_KEY, enabled);
    prefs.flush();
  } catch (error) {
    // 存不下也不影响本次会话
  }
}

/** 卡片语言跟随系统；只分中/英，其余回落英文。 */
export function systemLanguage(): string {
  try {
    return i18n.System.getSystemLanguage();
  } catch (error) {
    return 'zh';
  }
}

/**
 * 绘制参数卡并返回 PixelMap。
 * 本 SDK（API 24）的 `OffscreenCanvasRenderingContext2D` 继承 `CanvasRenderer`，
 * 声明里有 `getPixelMap()`（本次工程编译通过），所以不需要
 * `transferToImageBitmap()` + `image.createPixelMap` 的兜底；真机运行未验证。
 */
export async function renderCard(snapshot: RecipeSnapshot, lang: string): Promise<image.PixelMap> {
  const started = Date.now();
  const s = cardStrings(lang);
  const off = new OffscreenCanvas(CARD_W, CARD_H);
  const ctx = off.getContext('2d');

  // 底：整张纯色，外面再叠一块圆角内区。
  ctx.fillStyle = BG;
  ctx.fillRect(0, 0, CARD_W, CARD_H);
  ctx.beginPath();
  ctx.roundRect(36, 36, 1008, 1278, 8);
  ctx.fillStyle = PANEL;
  ctx.fill();

  drawHeader(ctx, snapshot, s);
  drawGrid(ctx, snapshot, s);
  drawFooter(ctx, snapshot, s);

  const pixelMap = ctx.getPixelMap(0, 0, CARD_W, CARD_H);
  hilog.info(DOMAIN, TAG, 'render %{public}dx%{public}d %{public}dms film=%{public}s',
    CARD_W, CARD_H, Date.now() - started, snapshot.filmTitle);
  return pixelMap;
}

/** 上 1/3：字标 + 胶片 / 相纸两行大字，左侧一条 4px 琥珀竖线（全卡唯一强调色）。 */
function drawHeader(ctx: OffscreenCanvasRenderingContext2D, snapshot: RecipeSnapshot, s: CardStrings): void {
  ctx.fillStyle = ACCENT;
  ctx.fillRect(112, 120, 4, 140);

  drawText(ctx, s.title, 136, 116, 22, TEXT_SECONDARY, 600);
  drawText(ctx, snapshot.filmTitle, 136, 150, 52, TEXT_PRIMARY, 600);
  drawText(ctx, `${snapshot.filmBrand} · ${snapshot.iso} · ${filmTypeLabel(s, snapshot.filmType)}`,
    136, 218, 24, TEXT_SECONDARY);

  drawText(ctx, s.paper, 112, 282, 18, TEXT_TERTIARY);
  drawText(ctx, snapshot.paperTitle, 112, 306, 40, TEXT_PRIMARY, 600);
  drawText(ctx, `${snapshot.paperBrand} · ${paperTypeLabel(s, snapshot.paperProcess)}`,
    112, 356, 22, TEXT_SECONDARY);

  drawRule(ctx, 112, 408, 856);
}

/** 中 1/3：2 列 × 4 行参数网格，数字用固定宽度格位手绘保证对齐。 */
function drawGrid(ctx: OffscreenCanvasRenderingContext2D, snapshot: RecipeSnapshot, s: CardStrings): void {
  const left = 112;
  const right = 548;
  const rows: number[] = [452, 574, 696, 818];

  // 行分隔线：极细，只做分组，不抢文字。
  for (let i = 0; i < rows.length - 1; i++) {
    drawRule(ctx, left, rows[i] + 104, 856);
  }
  // 列分隔线。
  ctx.strokeStyle = LINE;
  ctx.lineWidth = 1;
  ctx.beginPath();
  ctx.moveTo(520, rows[0] - 6);
  ctx.lineTo(520, rows[rows.length - 1] + 96);
  ctx.stroke();

  drawCell(ctx, left, rows[0], s.printExposure, `${snapshot.printExposure.toFixed(2)}×`, true, s);
  drawCell(ctx, right, rows[0], s.mycc,
    `M ${signed(snapshot.mShift * 40)} · Y ${signed(snapshot.yShift * 40)}`, true, s);
  drawCell(ctx, left, rows[1], s.preflash, snapshot.preflash.toFixed(2), true, s);
  // v0.48.0：这一格显示「画幅 / 光源」。
  // R5 修复——画幅/光源常显，滤镜信息追加为第二行，避免信息损失：
  // v0.59.37/38 曾把整格换成「滤镜 / 密度」，导致画幅与放大机光源被挤掉。
  drawCell(ctx, right, rows[1], s.cameraFilter,
    `${snapshot.filmFormat} · ${snapshot.enlarger}`, false, s);
  if (snapshot.cameraFilter.length > 0) {
    // 值行 24px 占 y+38..y+62，此处从 y+68 起，距下一行标签（y+122）仍有余量。
    drawText(ctx, `${s.filterPrefix} ${cameraFilterName(snapshot.cameraFilter)} · ${filterDensityText(snapshot.cameraFilterDensity)}`,
      right, rows[1] + 68, 18, TEXT_SECONDARY, 600);
  }
  drawCell(ctx, left, rows[2], s.grain,
    snapshot.grain.length > 0 ? snapshot.grain : s.off, snapshot.grain.length > 0, s);
  drawCell(ctx, right, rows[2], s.halation,
    snapshot.halation.length > 0 ? snapshot.halation : s.off, snapshot.halation.length > 0, s);
  drawCell(ctx, left, rows[3], s.couplers,
    snapshot.couplers.length > 0 ? snapshot.couplers : s.off, snapshot.couplers.length > 0, s);
  drawCell(ctx, right, rows[3], s.latitude, latitudeText(snapshot.latitude, s), false, s);
}

function drawCell(
  ctx: OffscreenCanvasRenderingContext2D,
  x: number,
  y: number,
  label: string,
  value: string,
  mono: boolean,
  s: CardStrings
): void {
  drawText(ctx, label, x, y, 20, TEXT_TERTIARY);
  if (mono) {
    drawTabular(ctx, value, x, y + 30, 34, TEXT_PRIMARY, 600);
  } else {
    const size = value === s.off || value === s.none ? 34 : 24;
    drawText(ctx, value, x, y + (size === 34 ? 30 : 38), size, TEXT_PRIMARY, 600);
  }
}

/** `1.5/1.0` → `高光 1.5 · 阴影 1.0` / `Highlights 1.5 · Shadows 1.0`；空串 = 关。 */
function latitudeText(latitude: string, s: CardStrings): string {
  if (latitude.length === 0) return s.off;
  const parts = latitude.split('/');
  if (parts.length !== 2) return latitude;
  return `${s.highlight} ${parts[0]} · ${s.shadow} ${parts[1]}`;
}

/** 引擎 id → 人类可读滤镜名；未收录的 id 原样返回，避免卡片出现空行。 */
function cameraFilterName(id: string): string {
  for (let i = 0; i < CAMERA_FILTERS.length; i++) {
    if (CAMERA_FILTERS[i].id === id) return CAMERA_FILTERS[i].name;
  }
  return id;
}

/** 密度 → 百分比：非有限值按 100%，再 clamp [0,1]；如 `50%` / `0%` / `100%`。 */
function filterDensityText(density: number): string {
  if (!Number.isFinite(density)) return '100%';
  const clamped = density < 0 ? 0 : density > 1 ? 1 : density;
  return `${Math.round(clamped * 100)}%`;
}

/** 下 1/3：日期、源尺寸、字标与上游署名。 */
function drawFooter(ctx: OffscreenCanvasRenderingContext2D, snapshot: RecipeSnapshot, s: CardStrings): void {
  drawRule(ctx, 112, 984, 856);

  drawText(ctx, s.date, 112, 1016, 18, TEXT_TERTIARY);
  drawText(ctx, snapshot.date, 112, 1042, 26, TEXT_PRIMARY, 600);
  drawText(ctx, s.source, 548, 1016, 18, TEXT_TERTIARY);
  drawText(ctx, snapshot.sourceDims, 548, 1042, 26, TEXT_PRIMARY, 600);

  drawText(ctx, s.tagline, 112, 1122, 30, TEXT_SECONDARY, 600);
  drawText(ctx, s.credit, 112, 1176, 20, TEXT_TERTIARY);
}

function drawRule(ctx: OffscreenCanvasRenderingContext2D, x: number, y: number, w: number): void {
  ctx.strokeStyle = LINE;
  ctx.lineWidth = 1;
  ctx.beginPath();
  ctx.moveTo(x, y);
  ctx.lineTo(x + w, y);
  ctx.stroke();
}

function drawText(
  ctx: OffscreenCanvasRenderingContext2D,
  text: string,
  x: number,
  y: number,
  size: number,
  color: string,
  weight: number = 400
): void {
  ctx.font = `${weight} ${size}px ${FONT}`;
  ctx.fillStyle = color;
  ctx.textAlign = 'left';
  ctx.textBaseline = 'top';
  ctx.fillText(text, x, y);
}

/**
 * 等宽数字：ArkTS Canvas 没有 `font-variant-numeric: tabular-nums`，
 * 所以把每个字符画进固定宽度的格位，位数变化时小数点和单位仍然对齐。
 * 返回整段宽度，方便以后做右对齐。
 */
function drawTabular(
  ctx: OffscreenCanvasRenderingContext2D,
  text: string,
  x: number,
  y: number,
  size: number,
  color: string,
  weight: number
): number {
  const cell = Math.round(size * 0.62);
  ctx.font = `${weight} ${size}px ${FONT}`;
  ctx.fillStyle = color;
  ctx.textAlign = 'center';
  ctx.textBaseline = 'top';
  for (let i = 0; i < text.length; i++) {
    ctx.fillText(text.charAt(i), x + cell * (i + 0.5), y);
  }
  ctx.textAlign = 'left';
  return cell * text.length;
}

function signed(value: number): string {
  const rounded = Math.round(value);
  return rounded > 0 ? `+${rounded}` : `${rounded}`;
}

/**
 * 编码 JPEG（质量 92）到调用方已打开的 fd。
 * 给「导出时参数卡随照片一起进相册」用：fd 来自 `reserveGalleryAsset`，
 * 必须仍然在 SaveButton 那次点击的临时授权窗口内创建（写字节时不再校验）。
 */
export async function saveCardToFd(pixelMap: image.PixelMap, fd: number): Promise<void> {
  const packer = image.createImagePacker();
  try {
    await packer.packToFile(pixelMap, fd, { format: 'image/jpeg', quality: 92 });
  } finally {
    await packer.release();
  }
}

/** 参数卡落盘结果：`uri` 只在 `saved` 时有值。 */
export interface CardSaveResult {
  outcome: SaveOutcome;
  uri: string;
}

/**
 * 编码 JPEG（质量 92）并由用户选择保存位置（参数卡不能悄悄写应用沙箱）。
 * 图库可用时走 `saveCardToFd`，只有图库不可用才调这里。
 */
export async function saveCard(pixelMap: image.PixelMap, name: string): Promise<CardSaveResult> {
  const context = cardContext;
  if (context === null) throw new Error('参数卡上下文未就绪');
  bindSaveDialogContext(context);
  const packer = image.createImagePacker();
  try {
    let picked = '';
    const outcome = await saveToUserLocation(name, 'image/jpeg', async (uri: string): Promise<void> => {
      picked = uri;
      const file = fs.openSync(uri, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      try {
        await packer.packToFile(pixelMap, file.fd, { format: 'image/jpeg', quality: 92 });
      } finally {
        fs.closeSync(file);
      }
    });
    return { outcome: outcome, uri: outcome === 'saved' ? picked : '' };
  } finally {
    await packer.release();
  }
}

