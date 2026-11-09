/**
 * RAW 导入的合理性判定（纯函数，可离线测试）。
 *
 * 为什么需要它：系统 Image Kit 对某些 RAW（实测富士 RAF 样本）**不报错但返回 8×8**，
 * 直接按成功导入会得到一张几乎全黑的图，用户以为应用坏了。所以对 RAW 后缀的导入，
 * 先看解出来的尺寸是否像一个画面。
 *
 * 判定分三档，而不是"能/不能"两档：
 *   ok      —— 正常，按当前预览档位导入
 *   preview —— 尺寸偏小，多半是文件内嵌预览而不是全分辨率：**允许导入**，但要告知
 *   bogus   —— 尺寸荒谬（8×8 这种）/ 比例荒谬：拒绝，并给出实际尺寸
 *
 * 阈值刻意保守：宁可放过一个偏小的图，也不要拦掉用户真正想导入的照片。
 */

/** 小于这个边长视为"不可能是照片"（实测 8×8 就是这种）。 */
const MIN_SIDE = 200;
/** 长边小于这个值就提示"这只是预览尺寸"（135 片门 1318×882 这类不算小）。 */
const PREVIEW_LONG_EDGE = 1200;
/** 比这个更扁/更长的比例不可能是一张照片（全景接片最宽也就 6×17 ≈ 0.35）。 */
const MIN_RATIO = 0.12;
const MAX_RATIO = 8.5;

export type RawVerdictKind = 'ok' | 'preview' | 'bogus';

export interface RawVerdict {
  kind: RawVerdictKind;
  /** 给用户看的一句话；ok 时为空串。 */
  message: string;
}

/** RAW 家族后缀（小写，含点）。JPG 不在内：JPEG 走普通导入，不需要这层判断。 */
export const RAW_EXTENSIONS: string[] = [
  '.dng', '.cr2', '.cr3', '.nef', '.arw', '.srf', '.sr2',
  '.orf', '.raf', '.rw2', '.pef', '.srw', '.tif', '.tiff', '.heic', '.heif'
];

/** 从 uri / 文件名里取小写后缀（含点）；取不到返回空串。 */
export function extensionOf(nameOrUri: string): string {
  if (nameOrUri.length === 0) return '';
  const cut = nameOrUri.split('?')[0];
  const slash = Math.max(cut.lastIndexOf('/'), cut.lastIndexOf(String.fromCharCode(92)));
  const base = slash >= 0 ? cut.substring(slash + 1) : cut;
  const dot = base.lastIndexOf('.');
  if (dot < 0 || dot === base.length - 1) return '';
  return base.substring(dot).toLowerCase();
}

/** 是否是 RAW 家族（用于决定要不要做尺寸合理性判定）。 */
export function isRawName(nameOrUri: string): boolean {
  const ext = extensionOf(nameOrUri);
  if (ext.length === 0) return false;
  return RAW_EXTENSIONS.indexOf(ext) >= 0;
}

/**
 * LibRaw 真正能 open 的后缀（FR-20b）。与 `RAW_EXTENSIONS` 的差别正是这两组：
 * - `.tif/.tiff` → 走我们自己的 `tiff16_reader`（线性 16bit TIFF），不经 LibRaw；
 * - `.heic/.heif` → 是 HEIF 容器不是 RAW，LibRaw 解不开，交给系统解码。
 * 分开是为了不让导入分流口把 TIFF 误送进 LibRaw（那样会白白多吃一次解马赛克）。
 */
export const LIBRAW_EXTENSIONS: string[] = [
  '.dng', '.cr2', '.cr3', '.nef', '.arw', '.srf', '.sr2',
  '.orf', '.raf', '.rw2', '.pef', '.srw'
];

/** 是否应该交给 LibRaw 解（FR-20b 的导入分流依据）。 */
export function isLibRawName(nameOrUri: string): boolean {
  const ext = extensionOf(nameOrUri);
  if (ext.length === 0) return false;
  return LIBRAW_EXTENSIONS.indexOf(ext) >= 0;
}

/**
 * 判定解出来的画面尺寸。
 * @param width 解码后的宽（像素）
 * @param height 解码后的高（像素）
 */
export function probeVerdict(width: number, height: number): RawVerdict {
  if (!Number.isFinite(width) || !Number.isFinite(height) || width <= 0 || height <= 0) {
    return { kind: 'bogus', message: '这个文件解不出画面' };
  }
  const w = Math.floor(width);
  const h = Math.floor(height);
  const shortSide = Math.min(w, h);
  const longSide = Math.max(w, h);
  const ratio = shortSide / longSide;
  if (shortSide < MIN_SIDE) {
    return { kind: 'bogus', message: `这个 RAW 只解出 ${w}×${h}，不是有效画面` };
  }
  if (ratio < MIN_RATIO || ratio > MAX_RATIO) {
    return { kind: 'bogus', message: `这个 RAW 的尺寸比例不正常（${w}×${h}）` };
  }
  if (longSide < PREVIEW_LONG_EDGE) {
    return { kind: 'preview', message: `按预览尺寸导入 · ${w}×${h}（不是全分辨率）` };
  }
  return { kind: 'ok', message: '' };
}
