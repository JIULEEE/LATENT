/**
 * 做什么：把 rawfile/spk 的 73 个引擎资源部署到 filesDir/spk，幂等且可复验。
 * 依赖谁：@kit.AbilityKit、@kit.CoreFileKit、util/path。
 * 被谁用：EditorVM（启动阶段）。
 */
import { common, bundleManager } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { resourceManager } from '@kit.LocalizationKit';
import { isAsciiPath, isAsciiRelativePath } from '../util/path';

export interface ResourceDeployReport {
  dir: string;
  version: string;
  fileCount: number;
  copied: boolean;
  elapsedMs: number;
}

const RAW_ROOT = 'spk';
const TARGET_NAME = 'spk';
// 44 资源（34 profile + constants + filters + luts + icc + README + 5 个字体）
// + 41 SPIR-V = 85
// 40 = 上游 34 + P-02 的 spk_mask_reduce/spk_mask_epilogue + M7 的
// spk_overscan_canvas/spk_overscan_add_mask/spk_overscan_film_present/
// spk_overscan_light（不带上就会被 capabilities 报成已支持、真跑时找不到 .spv）。
// 41 = 上面的 40 + 2026-11-04 补的 spk_highlight_headroom（CineStill 800T 无抗光晕层时必走）。
// 42 = 上面的 41 + v0.16.1 的 spk_scene_latitude（RFC-023 一键测量打开后必走）。
// 43 = 上面的 42 + v0.17.0 的 spk_di_encode（FR-15 DI 导出必走，缺了就是
// `Vulkan kernel not ported: spk_di_encode`）。
// 44 = 上面的 43 + v0.22.0 的 spk_iir_df_carry（M7 S5 的 carried IIR，缺了就是
// `Vulkan kernel not ported: spk_iir_df_carry`，45MP 的 film_couplers 必走）。
const EXPECTED_FILES = 134;

function listRawFiles(mgr: resourceManager.ResourceManager, dir: string): string[] {
  const files: string[] = [];
  const names = mgr.getRawFileListSync(dir);
  for (const name of names) {
    const child = `${dir}/${name}`;
    try {
      mgr.getRawFileListSync(child);
      const children = listRawFiles(mgr, child);
      for (const item of children) files.push(item);
    } catch (error) {
      files.push(child);
    }
  }
  return files;
}

function readMarker(path: string): string {
  try {
    return fs.readTextSync(path).trim();
  } catch (error) {
    return '';
  }
}

function ensureDir(path: string): void {
  if (path.length === 0) return;
  try {
    fs.mkdirSync(path, true);
  } catch (error) {
    // 13900015 / EEXIST：目录已存在，继续。
  }
}

export function ensureResources(context: common.UIAbilityContext): ResourceDeployReport {
  const start = Date.now();
  const targetDir = `${context.filesDir}/${TARGET_NAME}`;
  if (!isAsciiPath(targetDir)) {
    throw new Error(`resource path must be ASCII: ${targetDir}`);
  }
  ensureDir(targetDir);

  const rawFiles = listRawFiles(context.resourceManager, RAW_ROOT);
  rawFiles.sort((a: string, b: string) => a < b ? -1 : (a > b ? 1 : 0));
  if (rawFiles.length !== EXPECTED_FILES) {
    throw new Error(`resource count ${rawFiles.length} != ${EXPECTED_FILES}`);
  }

  const versionName = bundleManager.getBundleInfoForSelfSync(
    bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT).versionName;
  const version = `${versionName}:${rawFiles.length}`;
  const markerPath = `${targetDir}/VERSION`;
  if (readMarker(markerPath) === version) {
    return { dir: targetDir, version, fileCount: rawFiles.length, copied: false, elapsedMs: Date.now() - start };
  }

  for (const relative of rawFiles) {
    if (!isAsciiRelativePath(relative)) {
      throw new Error(`non-ASCII rawfile path: ${relative}`);
    }
    const rest = relative.substring(RAW_ROOT.length + 1);
    const destination = `${targetDir}/${rest}`;
    const slash = destination.lastIndexOf('/');
    if (slash > 0) ensureDir(destination.substring(0, slash));

    const bytes = context.resourceManager.getRawFileContentSync(relative);
    const buffer = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer;
    const file = fs.openSync(destination, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
    try {
      fs.writeSync(file.fd, buffer);
      fs.fsyncSync(file.fd);
    } finally {
      fs.closeSync(file);
    }
  }

  const marker = fs.openSync(markerPath, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
  try {
    fs.writeSync(marker.fd, version);
    fs.fsyncSync(marker.fd);
  } finally {
    fs.closeSync(marker);
  }

  return { dir: targetDir, version, fileCount: rawFiles.length, copied: true, elapsedMs: Date.now() - start };
}
