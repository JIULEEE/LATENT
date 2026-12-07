/**
 * 做什么：引擎参数 JSON 拼接与开会话参数序列化的单一真相源。
 * 依赖谁：model/materials、model/shootParams、model/frameParams、model/geometryParams、
 *         model/localAdjust、model/renderLifecycle、model/types（纯函数，零 @kit 依赖）。
 * 被谁用：`viewmodels/EditorVM.ets`、`services/batchExport.ets`、
 *         `services/presetPreviewService.ets`、`services/engineService.ets`。
 *
 * 为什么收口到这里：此前 4 处各自手拼 JSON（`syncParams` / `fullDelta` / `applyDelta` / `paramsJson`），
 * 导致 `scan_film`、`film_bypass`、`source_direct`、`latitudeCurve`、`isNoFilm` 口径漂移。
 * 收口后所有调用方共享同一份纯函数，并由 `engineDelta.test.mjs` 在 Node 端直接回归。
 */

import { DEFAULT_FILM_ID, findFilm, isNoFilm, isPositiveFilmId } from './materials';
import { normalizeShoot, shootJson } from './shootParams';
import type { ShootParams } from './shootParams';
import { frameJson } from './frameParams';
import type { FrameParams } from './frameParams';
import { geometryJson, isNeutralGeometry } from './geometryParams';
import type { GeometryParams } from './geometryParams';
import { localJson, normalizeLocalAdjust } from './localAdjust';
import type { LocalAdjustParams } from './localAdjust';
import { filmStockDelta } from './renderLifecycle';
import type { RenderParams } from './types';

/** 胶片 id 经统一口径解析后的引擎三元组。 */
export interface ResolvedFilmFlags {
  /** 传给引擎的 film_stock（无胶片时退回 DEFAULT_FILM_ID，引擎不认 'none'）。 */
  engineFilmId: string;
  /** 是否旁路负片成像链（无胶片 = true）。 */
  filmBypass: boolean;
  /** 是否彩色反转片（无胶片时必为 false）。 */
  scanFilm: boolean;
}

/** 单一口径解析胶片标志：统一替代散落各处的 `filmId === 'none'` 与 `film.kind === 'color-reversal'`。 */
export function resolveFilmFlags(filmId: string): ResolvedFilmFlags {
  const film = findFilm(filmId);
  const bypass = isNoFilm(film);
  const engineFilmId = bypass ? DEFAULT_FILM_ID : filmId;
  const scanFilm = !bypass && isPositiveFilmId(engineFilmId);
  return {
    engineFilmId: engineFilmId,
    filmBypass: bypass,
    scanFilm: scanFilm
  };
}

/** 引擎全量/会话同步 delta 的输入描述。 */
export interface EngineParamsDeltaInput {
  /** 当前选中的胶片 id（如 `'none'` / `'kodak_portra_400'` / `'fujifilm_velvia_100'`）。 */
  filmId: string;
  /** 印相层 JSON 片段（如 `buildDelta(...)` 或 `sessionPrintJson(...)`）。 */
  printDeltaJson?: string;
  /** 前期层参数（内部自动 `normalizeShoot` 后序列化）。 */
  shoot?: ShootParams;
  /** 边框与背印参数（应先按实验开关做 `frameForEngine` 归一）。 */
  frame?: FrameParams;
  /** 若调用方已自行序列化边框（如 EditorVM 需检查 `frameSupported`），优先使用。 */
  frameDeltaJson?: string;
  /** 几何参数。 */
  geometry?: GeometryParams;
  /** 几何为中性时是否跳过（默认 false，始终下发；仅一次性预览新会话可按需开启）。 */
  skipNeutralGeometry?: boolean;
  /** 局部调整参数（内部自动 `normalizeLocalAdjust` 后序列化）。 */
  localAdjust?: LocalAdjustParams;
  /** 场景宽容度解算曲线 JSON（空串或非 `{...}` 忽略）。 */
  latitudeCurve?: string;
  /**
   * 复用会话时已提交的引擎侧 film_stock id。
   * 未传 `filmStockDeltaJson` 时，用 `filmStockDelta(engineFilmId, committedFilmId)` 计算。
   */
  committedFilmId?: string;
  /** 若调用方已自行算出 `filmStockDelta(...)`，直接合入。 */
  filmStockDeltaJson?: string;
  /**
   * 显式下发 `source_direct`（批量 / 配方预览填 boolean；EditorVM 已在 `printDeltaJson`
   * 里按差异发出时省略，避免重复键）。
   */
  sourceDirect?: boolean;
  /** 强制追加 `print_stock`（例如重置触发 neutralRedigest 且 delta 尚未包含 `print_stock`）。 */
  forcePrintStock?: string;
}

function appendJsonObject(parts: string[], json: string | undefined): void {
  if (json === undefined || json.length <= 2) return;
  if (json[0] !== '{' || json[json.length - 1] !== '}') return;
  const inner = json.slice(1, json.length - 1);
  if (inner.length > 0) parts.push(inner);
}

/**
 * 拼装发给 `setSessionParams` 的统一 JSON delta。
 * 保证 `film_bypass`、`scan_film`、`latitudeCurve`、`source_direct` 等高危键口径一致。
 */
export function buildEngineParamsDelta(input: EngineParamsDeltaInput): string {
  const flags = resolveFilmFlags(input.filmId);
  const parts: string[] = [];

  appendJsonObject(parts, input.printDeltaJson);

  if (input.shoot !== undefined) {
    appendJsonObject(parts, shootJson(normalizeShoot(input.shoot)));
  }

  if (input.frameDeltaJson !== undefined) {
    appendJsonObject(parts, input.frameDeltaJson);
  } else if (input.frame !== undefined) {
    appendJsonObject(parts, frameJson(input.frame));
  }

  if (input.geometry !== undefined) {
    const skip = input.skipNeutralGeometry === true && isNeutralGeometry(input.geometry);
    if (!skip) appendJsonObject(parts, geometryJson(input.geometry));
  }

  appendJsonObject(parts, input.latitudeCurve);

  if (input.localAdjust !== undefined) {
    appendJsonObject(parts, localJson(normalizeLocalAdjust(input.localAdjust)));
  }

  parts.push(`"film_bypass":${flags.filmBypass}`);

  if (input.filmStockDeltaJson !== undefined) {
    appendJsonObject(parts, input.filmStockDeltaJson);
  } else if (input.committedFilmId !== undefined) {
    appendJsonObject(parts, filmStockDelta(flags.engineFilmId, input.committedFilmId));
  }

  parts.push(`"scan_film":${flags.scanFilm}`);

  if (input.sourceDirect !== undefined) {
    parts.push(`"source_direct":${input.sourceDirect}`);
  }

  let result = `{${parts.join(',')}}`;

  if (input.forcePrintStock !== undefined && input.forcePrintStock.length > 0 &&
    !result.includes('"print_stock"')) {
    const inner = result.length > 2 ? `${result.slice(1, result.length - 1)},` : '';
    // 审核 R2：相纸 id 走 JSON.stringify，手改配方里的引号不能注入额外引擎键。
    result = `{${inner}"print_stock":${JSON.stringify(input.forcePrintStock)}}`;
  }

  return result;
}

/**
 * 开会话参数序列化：扁平 key，与 `spk_open` 期望一致。
 * 反转片必须 `scan_film=true`，无胶片（`film_bypass=true`）必须 `scan_film=false`；
 * 调用方显式给了 `scan_film` 就不覆盖。
 */
export function serializeRenderParams(params: RenderParams): string {
  if (params.scan_film !== undefined) return JSON.stringify(params);
  // ArkTS 不支持对象展开，用 JSON 复制一份再补键。
  const out: RenderParams = JSON.parse(JSON.stringify(params)) as RenderParams;
  out.scan_film = out.film_bypass === true ? false : isPositiveFilmId(out.film_stock);
  return JSON.stringify(out);
}
