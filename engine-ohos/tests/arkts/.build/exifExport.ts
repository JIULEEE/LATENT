/**
 * 做什么：导出 EXIF 元数据的**纯装配层**——ExportSource 的可见字段 + 源图 EXIF
 *        → 写进 APP1 的 `ExifMeta`。单张导出（EditorVM → exportService）与批量导出
 *        （BatchExporter → exportService）共用这一条路径，保证同一份 `SourceExif`
 *        输入产出同一段 APP1 字节。
 * 依赖谁：model/materials（纯数据）、services/exifInject（纯字节拼装）。
 * 被谁用：services/exportService.buildExifMeta、tests/arkts/exif_passthrough.test.mjs。
 *
 * ★ 这里不 import 任何 @kit：Node 单测直接跑同一份代码（`tests/arkts/run.sh`）。
 * ★ 读图库 uri 的异步动作由调用方以 `readUri` 回调传入：`sourceExif` 存在时根本不调用，
 *   与旧逻辑「recipe 里存过就优先」一致。
 */

import { findFilm, findPaper } from './materials.ts';
import { exifMetaFromSource } from './exifInject.ts';
import type { ExifMeta } from './exifInject.ts';
import type { SourceExif } from './exifReader.ts';

/** 写进 EXIF Software 的固定串（与旧导出链一致）。 */
export const EXPORT_SOFTWARE = 'LATENT 0.48';

/** 装配 EXIF 需要的导出上下文：与 `ExportSource` / `ExportRequest` 的字段一一对应。 */
export interface ExifExportInput {
  filmId: string;
  paperId?: string;
  frameFormat?: string;
  width: number;
  height: number;
  /** 引擎渲染耗时（写进 UserComment）；模拟导出为 0。 */
  renderMs: number;
  tier: string;
  quality: number;
  /** recipe.json 里的源图 EXIF；存在时优先，缺省时走 `readUri`。 */
  sourceExif?: SourceExif;
}

/** 源图给的日期必须是 `YYYY:MM:DD HH:MM:SS`，否则用导出时刻。 */
export function isExifDate(value: string | undefined): boolean {
  if (value === undefined || value.length !== 19) return false;
  return /^\d{4}:\d{2}:\d{2} \d{2}:\d{2}:\d{2}$/.test(value);
}

/**
 * 组装最终写进 APP1 的 `ExifMeta`。
 * `readUri` 只在 `sourceExif` 缺省时调用；`now` 只在源图没有合法拍摄时间时使用。
 */
export async function buildExportExifMeta(
  input: ExifExportInput,
  readUri: () => Promise<ExifMeta>,
  now: string
): Promise<ExifMeta> {
  const film = input.filmId.length > 0 ? findFilm(input.filmId) : null;
  const filmName = film !== null ? `${film.brand} ${film.name}` : input.filmId;
  let description = `胶片: ${filmName}`;
  const paperId = input.paperId !== undefined ? input.paperId : '';
  const paper = paperId.length > 0 ? findPaper(paperId) : null;
  if (paper !== null) {
    description += ` × 相纸: ${paper.brand} ${paper.name}`;
  }
  const frameFormat = input.frameFormat !== undefined ? input.frameFormat : '';
  if (frameFormat.length > 0) {
    description += ` · 画幅: ${frameFormat}`;
  }

  const empty: ExifMeta = { make: '', model: '', software: '' };
  const stored = input.sourceExif;
  const fromSource = stored !== undefined ? exifMetaFromSource(stored, empty) : await readUri();
  const dateTime = isExifDate(fromSource.dateTimeOriginal)
    ? fromSource.dateTimeOriginal : now;
  return {
    make: fromSource.make.length > 0 ? fromSource.make : 'HUAWEI',
    model: fromSource.model.length > 0 ? fromSource.model : 'HUAWEI',
    software: EXPORT_SOFTWARE,
    description: description,
    dateTimeOriginal: dateTime,
    exposureTime: fromSource.exposureTime,
    fNumber: fromSource.fNumber,
    iso: fromSource.iso,
    focalLength: fromSource.focalLength,
    lensModel: fromSource.lensModel,
    width: input.width,
    height: input.height,
    userComment: `render ${Math.round(input.renderMs)} ms · tier=${input.tier} · ` +
      `quality=${input.quality} · 4:4:4`
  };
}
