/**
 * 做什么：导出时给照片右下角（可换角）压一行白字水印，黑描边保证任何底色可读。
 * 依赖谁：@kit.ImageKit（OffscreenCanvas）、@kit.ArkData（preferences）、@kit.AbilityKit。
 * 被谁用：services/exportService 的 JPEG 分支；设置面板下一轮接入。
 *
 * ★ 只在导出时应用：编辑预览拿到的还是原 PixelMap，本模块返回的是**副本**，
 *   调用方必须把返回值当作本次导出用图，并在用完后 release（原图不释放）。
 * ★ 纯函数 `watermarkLayout` 与 ArkUI 无关，宿主 node 测试直接跑它。
 * ★ 默认关闭：`loadWatermark` 读不到 / 读坏都返回 enabled=false，升级用户行为不变。
 */
import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { preferences } from '@kit.ArkData';

export type WatermarkPosition = 'br' | 'bl' | 'tr' | 'tl';
export type WatermarkSize = 'sm' | 'md' | 'lg';

/** 水印参数：开关/文字另存单键，其余整体存成一条 JSON（键 `watermark`）。 */
export interface WatermarkOptions {
  enabled: boolean;
  text: string;
  position: WatermarkPosition;
  size: WatermarkSize;
  /** 0..1；文字与描边共用。 */
  opacity: number;
}

/** 与 DI 标签共用 `latent_export` 库。 */
export const WATERMARK_STORE = 'latent_export';
export const WATERMARK_KEY = 'watermark';
export const WATERMARK_ENABLED_KEY = 'watermark_enabled';
export const WATERMARK_TEXT_KEY = 'watermark_text';

/** 默认值：关闭、右下角、中号、85% 不透明度；默认文字与产品名一致（潜影）。 */
export const DEFAULT_WATERMARK: WatermarkOptions = {
  enabled: false,
  text: '潜影',
  position: 'br',
  size: 'md',
  opacity: 0.85
};

/** 字号占短边比例；太小在 4K 图上会糊成一团。 */
const SIZE_RATIO_SM = 0.025;
const SIZE_RATIO_MD = 0.035;
const SIZE_RATIO_LG = 0.05;
const MIN_FONT = 12;
/** 距边 = 3% 短边（Sprint C1-b 约定）。 */
const MARGIN_RATIO = 0.03;

export interface WatermarkLayout {
  /** px。 */
  fontSize: number;
  /** 文字锚点（配合 align/baseline 使用）。 */
  x: number;
  y: number;
  margin: number;
  align: 'left' | 'right';
  baseline: 'top' | 'bottom';
}

function clamp01(v: number): number {
  if (!Number.isFinite(v)) return DEFAULT_WATERMARK.opacity;
  if (v < 0) return 0;
  if (v > 1) return 1;
  return v;
}

function positionOf(v: string): WatermarkPosition {
  return v === 'bl' || v === 'tr' || v === 'tl' || v === 'br' ? v : DEFAULT_WATERMARK.position;
}

function sizeOf(v: string): WatermarkSize {
  return v === 'sm' || v === 'lg' || v === 'md' ? v : DEFAULT_WATERMARK.size;
}

/** 清洗任意来源的参数（旧版本 / 手改 JSON / undefined 字段）。 */
export function sanitizeWatermark(raw: WatermarkOptions | null): WatermarkOptions {
  if (raw === null) return DEFAULT_WATERMARK;
  const text = typeof raw.text === 'string' && raw.text.trim().length > 0
    ? raw.text : DEFAULT_WATERMARK.text;
  return {
    enabled: raw.enabled === true,
    text: text,
    position: positionOf(`${raw.position}`),
    size: sizeOf(`${raw.size}`),
    opacity: clamp01(raw.opacity)
  };
}

function watermarkStore(context: common.UIAbilityContext): preferences.Preferences {
  return preferences.getPreferencesSync(context, { name: WATERMARK_STORE });
}

/** 读偏好：没存过 / JSON 坏 / 读失败都回落默认（关闭）。 */
export function loadWatermark(context: common.UIAbilityContext): WatermarkOptions {
  try {
    const prefs = watermarkStore(context);
    const text = prefs.getSync(WATERMARK_KEY, '') as string;
    const base = text.length === 0
      ? DEFAULT_WATERMARK : sanitizeWatermark(JSON.parse(text) as WatermarkOptions);
    const enabled = prefs.getSync(WATERMARK_ENABLED_KEY, base.enabled) as boolean;
    const label = prefs.getSync(WATERMARK_TEXT_KEY, base.text) as string;
    return sanitizeWatermark({
      enabled: enabled === true,
      text: typeof label === 'string' ? label : base.text,
      position: base.position,
      size: base.size,
      opacity: base.opacity
    });
  } catch (error) {
    return DEFAULT_WATERMARK;
  }
}

/** 写回偏好；写不进去只影响下次，不影响本次导出。 */
export function saveWatermark(context: common.UIAbilityContext, options: WatermarkOptions): void {
  try {
    const prefs = watermarkStore(context);
    const clean = sanitizeWatermark(options);
    prefs.putSync(WATERMARK_KEY, JSON.stringify(clean));
    prefs.putSync(WATERMARK_ENABLED_KEY, clean.enabled);
    prefs.putSync(WATERMARK_TEXT_KEY, clean.text);
    prefs.flush();
  } catch (error) {
    // 存不下就用本次选择
  }
}

/**
 * 计算字号与锚点。字号按**短边**取比例，横竖图观感一致；
 * 距边 3% 短边，文字用 top/bottom + left/right 对齐，避免依赖字体度量。
 */
export function watermarkLayout(width: number, height: number,
  options: WatermarkOptions): WatermarkLayout {
  const w = Math.max(1, Math.round(width));
  const h = Math.max(1, Math.round(height));
  const short = Math.min(w, h);
  const ratio = options.size === 'sm' ? SIZE_RATIO_SM
    : (options.size === 'lg' ? SIZE_RATIO_LG : SIZE_RATIO_MD);
  const fontSize = Math.max(MIN_FONT, Math.round(short * ratio));
  const margin = Math.max(1, Math.round(short * MARGIN_RATIO));
  const left = options.position === 'bl' || options.position === 'tl';
  const top = options.position === 'tl' || options.position === 'tr';
  return {
    fontSize: fontSize,
    x: left ? margin : w - margin,
    y: top ? margin : h - margin,
    margin: margin,
    align: left ? 'left' : 'right',
    baseline: top ? 'top' : 'bottom'
  };
}

/** 描边宽度：1px 基准，按字号等比放大（4K 图上 1px 会被缩放吃掉）。 */
function strokeWidthOf(fontSize: number): number {
  return Math.max(1, Math.round(fontSize * 0.06));
}

/**
 * 把水印画到 PixelMap 的**副本**上并返回副本。
 * `options.enabled === false` 时原样返回入参（调用方不要重复 release）。
 */
export async function applyWatermark(pixelMap: image.PixelMap,
  options: WatermarkOptions): Promise<image.PixelMap> {
  if (!options.enabled) return pixelMap;
  const opts = sanitizeWatermark(options);
  const info = await pixelMap.getImageInfo();
  const w = Math.max(1, Math.round(info.size.width));
  const h = Math.max(1, Math.round(info.size.height));
  const layout = watermarkLayout(w, h, opts);

  const off = new OffscreenCanvas(w, h);
  const ctx = off.getContext('2d');
  // 先铺原图，再画字——原 PixelMap 只读，不会被改。
  ctx.drawImage(pixelMap, 0, 0, w, h);
  ctx.globalAlpha = opts.opacity;
  ctx.font = `${layout.fontSize}px HarmonyOS Sans`;
  ctx.textAlign = layout.align;
  ctx.textBaseline = layout.baseline;
  ctx.lineWidth = strokeWidthOf(layout.fontSize);
  ctx.strokeStyle = '#000000';
  ctx.strokeText(opts.text, layout.x, layout.y);
  ctx.fillStyle = '#FFFFFF';
  ctx.fillText(opts.text, layout.x, layout.y);
  ctx.globalAlpha = 1;
  return ctx.getPixelMap(0, 0, w, h);
}
