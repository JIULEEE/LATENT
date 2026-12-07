/**
 * 做什么：FR-15——33³ 3D LUT（`.cube`）导出，引擎写 ASCII staging 后由保存选择器复制到用户位置。
 * 依赖谁：@kit.AbilityKit、services/logService、services/engineService、services/saveDialog、
 *         services/export/exportCommon。
 * 被谁用：viewmodels/editorExportCoordinator、services/exportService。
 */
import { common } from '@kit.AbilityKit';
import { LogService } from '../logService';
import { exportPrintCube } from '../engineService';
import { bindSaveDialogContext, copyFileToUri, saveToUserLocation } from '../saveDialog';
import {
  CubeExportResult,
  asciiFileStem,
  errnoOf,
  exportFailReason,
  exportLogError,
  exportLogInfo,
  messageOf,
  stagingDir,
  timeStamp,
  uniquePath,
  unlinkQuietly
} from './exportCommon';

/**
 * FR-15：导出 33³ 的 `.cube`（给调色软件用）。
 *
 * 选的是「复用引擎现成表」而不是「ArkTS 按 profile 复算」：`spk_print_lut_table`
 * 回的就是引擎烘焙并校验过的那张 33³ 打印 LUT，数值不可能和预览版偏差，
 * 也不需要把 35937 个格点当成一张假图塞进带颗粒/光晕的空间 pipeline。
 */
export async function exportCube(
  context: common.UIAbilityContext,
  printStock: string,
  logPath: string,
  isCanceled?: () => boolean
): Promise<CubeExportResult> {
  const stamp = timeStamp();
  bindSaveDialogContext(context);
  // 文件名必须 ASCII：NAPI `ExportCube` 走 `is_ascii_path()`，中文名会在 `stage:"args"`
  // 直接返回（与 0.40.0 修的 DI 同一根因）。界面显示名保留中文。
  const stem = `latent_${stamp}_${asciiFileStem(printStock)}_lut33`;
  const name = `潜影_${stamp}_${printStock}_lut33.cube`;
  let path = '';
  try {
    path = uniquePath(`${stagingDir(context)}/${stem}.cube`);
    exportLogInfo(logPath, `CUBE start stock=${printStock} target=${path}`);
    const report = await exportPrintCube(printStock, path);
    if (!report.ok) throw new Error(`${report.stage ?? 'cube'}: ${report.error ?? 'failed'}`);
    const bytes = report.bytes ?? 0;
    // v0.56.6 导出取消：staging 已写完、还没弹保存选择器——删 staging 返回 canceled，
    // 不弹选择器（与 picker 取消同一口径）。
    if (isCanceled !== undefined && isCanceled()) {
      unlinkQuietly(path);
      LogService.append(logPath, 'export', `CUBE canceled before save stock=${printStock}`);
      return { ok: true, path: '', name: '', uri: '', bytes: 0, size: report.size ?? 0,
        first: report.first ?? [], canceled: true };
    }
    // 引擎只能写 ASCII 沙箱路径；成品必须由用户选位置落盘。
    let picked = '';
    const outcome = await saveToUserLocation(name, 'text/plain', async (uri: string): Promise<void> => {
      picked = uri;
      copyFileToUri(path, uri);
    }, logPath);
    // 无论成功/取消，staging 都不再保留：它不能成为用户看不见的"导出结果"。
    unlinkQuietly(path);
    if (outcome === 'canceled') {
      LogService.append(logPath, 'export', `CUBE canceled stock=${printStock}`);
      return { ok: true, path: '', name: '', uri: '', bytes: 0, size: report.size ?? 0,
        first: report.first ?? [], canceled: true };
    }
    if (outcome === 'failed') throw new Error('保存到所选位置失败');
    const result: CubeExportResult = {
      ok: true,
      path: '',
      name: name,
      uri: picked,
      bytes: bytes,
      size: report.size ?? 0,
      first: report.first ?? []
    };
    LogService.append(logPath, 'export',
      `CUBE saved uri=${picked} stock=${printStock} size=${result.size} bytes=${bytes}`);
    return result;
  } catch (error) {
    unlinkQuietly(path);
    const message = messageOf(error);
    const reason = exportFailReason(error);
    exportLogError(logPath,
      `CUBE failed reason=${reason} code=${errnoOf(error)} error=${message} ` +
      `stock=${printStock} target=${path.length > 0 ? path : '<none>'}`);
    return { ok: false, path: '', name: '', bytes: 0, size: 0, first: [], error: reason };
  }
}
