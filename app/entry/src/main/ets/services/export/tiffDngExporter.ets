/**
 * 做什么：FR-15 / FR-103 / G7——16bit 数字中间片（TIFF）与线性 DNG 导出，以及 `di_tagging` 偏好读写。
 * 依赖谁：@kit.ArkData、@kit.AbilityKit、@kit.CoreFileKit、services/engineService、
 *         services/exifReader、services/saveDialog、model/types、services/export/{exportCommon,galleryAssets}。
 * 被谁用：viewmodels/editorExportCoordinator、pages/S2Editor、services/exportService。
 */
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { exportLinearDng, renderDigitalIntermediate } from '../engineService';
import type { SourceExif } from '../exifReader';
import { bindSaveDialogContext, copyFileToUri, saveToUserLocation } from '../saveDialog';
import type { DiReport } from '../../model/types';
import { APP_KEY } from '../../model/appKeys';
import {
  DiExportResult,
  DiTagMode,
  DiTagging,
  asciiFileStem,
  errnoOf,
  exportFailReason,
  exportLogError,
  exportLogInfo,
  messageOf,
  stagingDir,
  tiffMeta,
  timeStamp,
  uniquePath,
  unlinkQuietly
} from './exportCommon';
import { saveDiTiffToGallery } from './galleryAssets';

/** 导出偏好的 preferences 文件名与键名（`di_tagging` 同时是排查日志里的字段名）。 */
const DI_TAGGING_STORE = 'latent_export';
export const DI_TAGGING_KEY = 'di_tagging';

function diTaggingStore(context: common.UIAbilityContext): preferences.Preferences {
  return preferences.getPreferencesSync(context, { name: DI_TAGGING_STORE });
}

/**
 * 读「TIFF 色彩标签」偏好：没存过 / 值不合法 / 读失败都当 `linear`，
 * 这样从 0.34.4 升级上来的用户行为完全不变。
 */
export function loadDiTagging(context: common.UIAbilityContext): DiTagMode {
  try {
    const stored = diTaggingStore(context).getSync(DI_TAGGING_KEY, 'linear');
    return stored === 'display' ? 'display' : 'linear';
  } catch (error) {
    return 'linear';
  }
}

/** 写回偏好（面板点选时调用）；写不进去也不影响本次导出，只是下次回到默认。 */
export function saveDiTagging(context: common.UIAbilityContext, mode: DiTagMode): void {
  try {
    const prefs = diTaggingStore(context);
    prefs.putSync(DI_TAGGING_KEY, mode);
    prefs.flush();
  } catch (error) {
    // 存不下就用本次选择
  }
}

/**
 * UI 语义 → 引擎标签：`display` 走 `kSrgbLegacy`（显示参考字节），`linear` 走线性 DI
 * 新语义（tag 301=identity + ColorSpace=0xFFFF）。映射只在这里做一次，NAPI 边界只认
 * `linear` / `srgb` 两个词。
 */
export function engineTaggingOf(mode: DiTagMode): DiTagging {
  return mode === 'display' ? 'srgb' : 'linear';
}

function emptyDiResult(
  started: number,
  tagging: DiTagging,
  via: string,
  galleryError: string,
  error?: string,
  canceled?: boolean,
  report?: DiReport
): DiExportResult {
  const engine = report?.engine;
  return {
    ok: error === undefined,
    path: '',
    name: '',
    bytes: 0,
    width: report?.width ?? 0,
    height: report?.height ?? 0,
    elapsedMs: Date.now() - started,
    meanCode: report?.mean_code ?? [],
    encoding: engine?.encoding ?? '',
    primaries: engine?.primaries ?? '',
    paper: engine?.printing_density_paper ?? '',
    tagging: tagging,
    via: via,
    uri: '',
    galleryError: galleryError,
    canceled: canceled,
    error: error
  };
}

/**
 * FR-15：导出一张 16bit TIFF（小端、RGB、无 ICC、无 EXIF）。
 *
 * 真正的算术与写盘都在原生层（`spk_render_digital_intermediate` +
 * `napi_init.cpp` 的 `write_tiff16`）：ArkTS 只递一个 ASCII 输出路径。
 * 会话不被破坏——引擎那条 DI pipeline 是临时对象，导完切回相纸只是 `reprint`。
 *
 * `tagging` 是导出面板的「TIFF 色彩标签」偏好（v0.34.5 / FR-103）：
 * `linear`（默认，线性中间片语义）或 `display`（显示参考，给看图软件）。
 * `display` 在 NAPI 边界译成 `srgb`（= 写 `Tagging::kSrgbLegacy`），日志打 `di_tagging=`。
 *
 * v0.40.0 / F4 两处结构变化：
 * 1. 文件名全 ASCII（`latent_<stamp>_<film>_di16.tif`）——中文名会被 `is_ascii_path` 拒掉；
 * 2. 落点变成「引擎先写 filesDir 作 staging → 尝试存相册 → 成功则删 staging（默认不留副本，
 *    调试开关 `keepExportCopy` 打开才留）→ 失败则 staging 原地变成回退文件」。
 *    staging 兼任回退路径的好处：相册失败时不用再写一遍几十 MB。
 */
export async function exportDiTiff(
  context: common.UIAbilityContext,
  token: string,
  filmId: string,
  logPath: string,
  paperId: string = '',
  frameFormat: string = '',
  tagging: DiTagMode = 'linear',
  sourceExif?: SourceExif,
  isCanceled?: () => boolean
): Promise<DiExportResult> {
  const started = Date.now();
  bindSaveDialogContext(context);
  // v0.34.5 / FR-103：面板选的是 UI 语义（linear|display），NAPI 只认 linear|srgb。
  const engineTag = engineTaggingOf(tagging);
  const stem = `latent_${timeStamp()}_${asciiFileStem(filmId)}_di16`;
  const name = `${stem}.tif`;
  let path = '';
  try {
    path = uniquePath(`${stagingDir(context)}/${name}`);
    exportLogInfo(logPath,
      `DI start film=${filmId} tagging=${tagging} engine_tag=${engineTag} target=${path}`);
    const report = await renderDigitalIntermediate(token, path, logPath,
      tiffMeta(filmId, paperId, frameFormat, sourceExif), engineTag);
    if (!report.ok) {
      // 真机验收要的就是这一行：native 的 stage / status / error 原文 + 我们传的路径。
      exportLogError(logPath,
        `DI engine FAILED stage=${report.stage ?? 'di'} status=${report.status ?? -1} ` +
        `error=${report.error ?? 'failed'} target=${path} tagging=${tagging}`);
      throw new Error(`${report.stage ?? 'di'}: ${report.error ?? 'failed'}`);
    }
    const bytes = fs.statSync(path).size;
    if (bytes <= 0) {
      exportLogError(logPath, `DI engine reported ok but wrote 0 bytes target=${path}`);
      throw new Error('engine wrote 0 bytes');
    }
    const engine = report.engine;
    // v0.56.6 导出取消：staging 已写完、还没进相册/picker——用户按了「取消」就删掉 staging，
    // 绝不留下用户看不见的「导出结果」，也不弹保存选择器（与 picker 取消路径同一口径）。
    if (isCanceled !== undefined && isCanceled()) {
      exportLogInfo(logPath, `DI canceled before save film=${filmId}`);
      unlinkQuietly(path);
      return emptyDiResult(started, engineTag, 'canceled', '', undefined, true, report);
    }
    const gallery = await saveDiTiffToGallery(context, path, `${stem}`, logPath);
    // 默认不留副本（用户要求删掉「导出同时保留文件副本」）；开关是调试用的。
    const keepCopy = AppStorage.get<boolean>(APP_KEY.KEEP_EXPORT_COPY) ?? false;
    let keepPath = '';
    let via = gallery.ok ? 'gallery' : 'picker';
    let uri = gallery.uri;
    let canceled = false;
    let failure = '';
    if (!gallery.ok) {
      // 图库不可用 → 必须让用户选保存位置；取消就删掉 staging，绝不偷偷留在沙箱。
      let picked = '';
      const outcome = await saveToUserLocation(name, 'image/tiff', async (target: string): Promise<void> => {
        picked = target;
        copyFileToUri(path, target);
      }, logPath);
      if (outcome === 'saved') {
        uri = picked;
        keepPath = keepCopy ? path : '';
      } else if (outcome === 'canceled') {
        canceled = true;
        via = 'canceled';
      } else {
        failure = '保存到所选位置失败';
      }
    } else if (keepCopy) {
      keepPath = path;
    }
    if (canceled || failure.length > 0) {
      unlinkQuietly(path);
      if (failure.length > 0) {
        return emptyDiResult(started, engineTag, '', gallery.detail, failure);
      }
    } else if (!keepCopy) {
      try {
        fs.unlinkSync(path);
      } catch (error) {
        exportLogError(logPath, `DI staging unlink FAILED code=${errnoOf(error)} ${messageOf(error)}`);
      }
    }
    const result: DiExportResult = {
      ok: true,
      path: keepPath,
      name: canceled ? '' : name,
      bytes: canceled ? 0 : bytes,
      width: report.width ?? 0,
      height: report.height ?? 0,
      elapsedMs: Date.now() - started,
      meanCode: report.mean_code ?? [],
      encoding: engine?.encoding ?? '',
      primaries: engine?.primaries ?? '',
      paper: engine?.printing_density_paper ?? '',
      tagging: engineTag,
      via: via,
      uri: uri,
      galleryError: gallery.ok ? '' : gallery.detail,
      canceled: canceled
    };
    exportLogInfo(logPath,
      `DI OK ${result.width}x${result.height} bytes=${bytes} encoding=${result.encoding} ` +
      `primaries=${result.primaries} paper=${result.paper} di_tagging=${tagging} ` +
      `tagging=${result.tagging} via=${result.via} uri=${result.uri.length > 0 ? result.uri : '-'} ` +
      `path=${result.path.length > 0 ? result.path : '-'} copy=${keepCopy ? 1 : 0} ` +
      `ms=${result.elapsedMs}` +
      (result.galleryError.length > 0 ? ` gallery_error=${result.galleryError}` : ''));
    return result;
  } catch (error) {
    // 半截 TIFF 不能留（PRD §7.6：不留半张图）。
    unlinkQuietly(path);
    const message = messageOf(error);
    const reason = exportFailReason(error);
    exportLogError(logPath,
      `DI failed reason=${reason} code=${errnoOf(error)} error=${message} ` +
      `target=${path.length > 0 ? path : '<none>'} tagging=${tagging}`);
    return emptyDiResult(started, engineTag, '', '', reason);
  }
}

/**
 * G7：导出线性 DNG（给 Lightroom / Photoshop / 其他 RAW 工具继续处理）。
 *
 * 与 `exportDiTiff` 的区别只有三处：
 *   1. 落盘器换成 `dng_writer.h`：Cineon 码用精确反函数解回**线性光**（不做 sRGB 编码），
 *      16bit、未压缩、3 通道、PhotometricInterpretation=LinearRaw、RowsPerStrip=64 流式写；
 *   2. 不进图库（相册会把 DNG 当坏图缩略），一律走保存选择器；
 *   3. 文件名后缀 `.dng`，颜色标签「线性」是文件语义本身，不随 `di_tagging` 偏好走。
 * 会话与参数提交由调用方（EditorVM）负责；这里只做「渲一帧 → 落 DNG → 让用户选位置」。
 */
export async function exportDngLinear(
  context: common.UIAbilityContext,
  token: string,
  filmId: string,
  logPath: string,
  paperId: string = '',
  frameFormat: string = '',
  sourceExif?: SourceExif,
  isCanceled?: () => boolean
): Promise<DiExportResult> {
  const started = Date.now();
  bindSaveDialogContext(context);
  const stem = `latent_${timeStamp()}_${asciiFileStem(filmId)}_linear`;
  const name = `${stem}.dng`;
  let path = '';
  try {
    path = uniquePath(`${stagingDir(context)}/${name}`);
    exportLogInfo(logPath, `DNG start film=${filmId} mode=linear target=${path}`);
    const report = await exportLinearDng(token, path, logPath,
      tiffMeta(filmId, paperId, frameFormat, sourceExif), 'linear');
    if (!report.ok) {
      exportLogError(logPath,
        `DNG engine FAILED stage=${report.stage ?? 'dng'} status=${report.status ?? -1} ` +
        `error=${report.error ?? 'failed'} target=${path} mode=linear`);
      throw new Error(`${report.stage ?? 'dng'}: ${report.error ?? 'failed'}`);
    }
    const bytes = fs.statSync(path).size;
    if (bytes <= 0) {
      exportLogError(logPath, `DNG engine reported ok but wrote 0 bytes target=${path}`);
      throw new Error('engine wrote 0 bytes');
    }
    // 写盘器自报的条带/峰值内存行（`dng: rows=64 peak_mb=…`）——真机排内存时就看这一行。
    if (report.log !== undefined && report.log.length > 0) {
      exportLogInfo(logPath, report.log);
    }
    // v0.56.6 导出取消：staging 已写完、还没弹保存选择器——按 picker 取消同一口径：
    // 删 staging、返回 canceled 形态，绝不弹选择器。
    if (isCanceled !== undefined && isCanceled()) {
      unlinkQuietly(path);
      exportLogInfo(logPath, `DNG canceled before save film=${filmId}`);
      return emptyDiResult(started, 'linear', 'canceled', '', undefined, true, report);
    }
    let picked = '';
    const outcome = await saveToUserLocation(name, 'image/x-adobe-dng',
      async (target: string): Promise<void> => {
        picked = target;
        copyFileToUri(path, target);
      }, logPath);

    if (outcome === 'canceled') {
      unlinkQuietly(path);
      exportLogInfo(logPath, `DNG canceled film=${filmId}`);
      return emptyDiResult(started, 'linear', 'canceled', '', undefined, true, report);
    }
    if (outcome === 'failed') throw new Error('保存到所选位置失败');

    // staging 不保留：它不能成为用户看不见的「导出结果」。
    try {
      fs.unlinkSync(path);
    } catch (error) {
      exportLogError(logPath, `DNG staging unlink FAILED code=${errnoOf(error)} ${messageOf(error)}`);
    }
    const result: DiExportResult = {
      ok: true,
      path: '',
      name: name,
      bytes: bytes,
      width: report.width ?? 0,
      height: report.height ?? 0,
      elapsedMs: Date.now() - started,
      meanCode: report.mean_code ?? [],
      encoding: report.engine?.encoding ?? '',
      primaries: report.engine?.primaries ?? '',
      paper: report.engine?.printing_density_paper ?? '',
      tagging: 'linear',
      via: 'picker',
      uri: picked,
      galleryError: ''
    };
    exportLogInfo(logPath,
      `DNG OK ${result.width}x${result.height} bytes=${bytes} linear=${report.linear === true ? 1 : 0} ` +
      `mode=${report.mode ?? 'linear'} encoding=${result.encoding} uri=${result.uri} ` +
      `ms=${result.elapsedMs}`);
    return result;
  } catch (error) {
    unlinkQuietly(path);
    const message = messageOf(error);
    const reason = exportFailReason(error);
    exportLogError(logPath,
      `DNG failed reason=${reason} code=${errnoOf(error)} error=${message} ` +
      `target=${path.length > 0 ? path : '<none>'}`);
    return emptyDiResult(started, 'linear', '', '', reason);
  }
}
