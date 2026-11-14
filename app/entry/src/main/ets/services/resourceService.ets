/**
 * 做什么：把 rawfile/spk 的 73 个引擎资源部署到 filesDir/spk，幂等且可复验。
 * 依赖谁：@kit.AbilityKit、@kit.CoreFileKit、util/path、model/resourceStamp。
 * 被谁用：EditorVM（启动阶段）、批量导出、各预览服务（同步 `ensureResources`）；
 *         首页引擎预热（异步 `ensureResourcesAsync`）。
 *
 * ★ v0.55.0 三条硬约束（审计第 1 / 10a 条）：
 *   1. **不截断旧文件**：每个文件先写 `<目标>.<tag>.tmp` 再 rename。旧实现直接 `TRUNC` 目标，
 *      而 `spektrafilm_constants.bin` 可能正被引擎 mmap —— 截断它等于改掉引擎脚下的常量表。
 *   2. **版本戳带 versionCode + updateTime**（见 model/resourceStamp）：同版本号重装也会重新解包，
 *      不会出现「旧 SPIR-V 配新 .so」（AGENTS §4 全图暗红）。解包开始前先删戳、全部写完才落戳，
 *      中途被杀 = 没有戳 = 下次重来。
 *   3. **UI 线程不做大 I/O**（AGENTS §6.1）：`ensureResourcesAsync` 用异步 fs（I/O 在系统线程池）
 *      并且单飞；首页稳定 1.2 s 后跑它，等它完成才允许预热引擎。同步版 `ensureResources` 保留原签名
 *      （调用方不用改），正常情况下只走「戳相同 → 立即返回」；只有异步解包还没跑完用户就进了
 *      编辑器时才会同步解包一次（与旧行为相同，不比旧行为差）。
 */
import { common, bundleManager } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { resourceManager } from '@kit.LocalizationKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { isAsciiPath, isAsciiRelativePath } from '../util/path';
import { needsDeploy, resourceStamp, resourceTempPath } from '../model/resourceStamp';
import { withTimeout } from '../model/asyncGuard';

const DOMAIN = 0xA100;
const TAG = 'LatentResource';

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
//
// 与 `engine-ohos/scripts/build-hap.sh` 的 RES_BASE + EXPECTED_SPV 必须相等
// （当前 90 + 45 = 135）。这个数字只是**下界**：多随包一个资源不该让启动失败，
// 少一个才会 —— 见 manifestOf 的下界 + 关键文件双检查。
const EXPECTED_FILES = 135;

/** 下界之外再保证这些关键文件存在（缺任一个引擎/字体/ICC 就不可用）。 */
const REQUIRED_FILES: string[] = [
  'spk/spektrafilm_constants.bin',
  'spk/profiles/kodak_portra_400.json',
  'spk/fonts/NimbusSans-Regular.ttf',
  'spk/io/DisplayP3.icc',
  'spk/vulkan/spk_geometry_resample_df.spv',
];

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

/** 一次解包要用到的全部不变量：rawfile 清单与版本戳在进程内不会变，只算一次。 */
interface ResourceManifest {
  targetDir: string;
  markerPath: string;
  rawFiles: string[];
  stamp: string;
}

let manifestCache: ResourceManifest | null = null;

function manifestOf(context: common.UIAbilityContext): ResourceManifest {
  const targetDir = `${context.filesDir}/${TARGET_NAME}`;
  if (manifestCache !== null && manifestCache.targetDir === targetDir) return manifestCache;
  if (!isAsciiPath(targetDir)) {
    throw new Error(`resource path must be ASCII: ${targetDir}`);
  }
  const rawFiles = listRawFiles(context.resourceManager, RAW_ROOT);
  rawFiles.sort((a: string, b: string) => a < b ? -1 : (a > b ? 1 : 0));
  // 下界检查：少了就是打包缺文件，必须失败；多了只是随包资源变多，无害。
  if (rawFiles.length < EXPECTED_FILES) {
    throw new Error(`resource count ${rawFiles.length} < ${EXPECTED_FILES}`);
  }
  if (rawFiles.length > EXPECTED_FILES) {
    hilog.warn(DOMAIN, TAG, 'resource: extra files n=%{public}d (expected %{public}d)',
      rawFiles.length - EXPECTED_FILES, EXPECTED_FILES);
  }
  const present: Set<string> = new Set<string>();
  for (const file of rawFiles) present.add(file);
  for (const required of REQUIRED_FILES) {
    if (!present.has(required)) {
      throw new Error(`resource missing required file: ${required}`);
    }
  }
  for (const relative of rawFiles) {
    if (!isAsciiRelativePath(relative)) {
      throw new Error(`non-ASCII rawfile path: ${relative}`);
    }
  }
  const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
  const manifest: ResourceManifest = {
    targetDir: targetDir,
    markerPath: `${targetDir}/VERSION`,
    rawFiles: rawFiles,
    stamp: resourceStamp(info.versionName, info.versionCode, info.updateTime, rawFiles.length)
  };
  manifestCache = manifest;
  return manifest;
}

function reportOf(manifest: ResourceManifest, copied: boolean, start: number): ResourceDeployReport {
  return {
    dir: manifest.targetDir, version: manifest.stamp, fileCount: manifest.rawFiles.length,
    copied: copied, elapsedMs: Date.now() - start
  };
}

/** rawfile 相对路径 → 落点；顺手把父目录建好（目录很少，同步 mkdir 不算大 I/O）。 */
function destinationOf(manifest: ResourceManifest, relative: string): string {
  const destination = `${manifest.targetDir}/${relative.substring(RAW_ROOT.length + 1)}`;
  const slash = destination.lastIndexOf('/');
  if (slash > 0) ensureDir(destination.substring(0, slash));
  return destination;
}

/** rawfile 给的是 Uint8Array 视图：整块就是它自己的 buffer 时不再拷一份（constants.bin 9.4 MB）。 */
function bufferOf(bytes: Uint8Array): ArrayBuffer {
  if (bytes.byteOffset === 0 && bytes.byteLength === bytes.buffer.byteLength) {
    return bytes.buffer as ArrayBuffer;
  }
  return bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer;
}

/** 解包开始前先删戳：从这一刻到全部写完之间被杀，下次启动一定重来。 */
function dropMarker(markerPath: string): void {
  try {
    fs.unlinkSync(markerPath);
  } catch (error) {
    // 本来就没有戳（首次安装）
  }
}

function discardTemp(path: string): void {
  try {
    fs.unlinkSync(path);
  } catch (error) {
    // 没写出来 / 已经 rename 走了
  }
}

/**
 * 同步解包每完成一次就 +1。异步解包每写一个文件前看一眼：变了说明同步路径已经把整套
 * 资源写完并落了戳，自己不必再写（也绝不能再去动戳）。
 */
let syncDeployCount = 0;

/**
 * 异步解包代次：超时被放弃的那趟在下一个 await 处自行退出，避免与新一趟并发写同一目标。
 * 内容同源，最坏只是多写一次 tmp；rename 仍是原子替换，旧 inode 不受影响。
 */
let asyncDeployGen = 0;

/**
 * 同步版（签名与返回值不变）。戳相同 → 立即返回；否则在调用线程上解包。
 * 新代码请用 `ensureResourcesAsync`：这条同步路径在 UI 线程上是 1–3 秒的 I/O。
 */
export function ensureResources(context: common.UIAbilityContext): ResourceDeployReport {
  const start = Date.now();
  const manifest = manifestOf(context);
  ensureDir(manifest.targetDir);
  if (!needsDeploy(readMarker(manifest.markerPath), manifest.stamp)) {
    return reportOf(manifest, false, start);
  }
  dropMarker(manifest.markerPath);
  for (const relative of manifest.rawFiles) {
    const destination = destinationOf(manifest, relative);
    const temp = resourceTempPath(destination, 's');
    // 上次被杀留下的另一条路径的半成品（最多一个文件，最大 9.4 MB）顺手清掉。
    discardTemp(resourceTempPath(destination, 'a'));
    const buffer = bufferOf(context.resourceManager.getRawFileContentSync(relative));
    try {
      const file = fs.openSync(temp, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      try {
        fs.writeSync(file.fd, buffer);
        fs.fsyncSync(file.fd);
      } finally {
        fs.closeSync(file);
      }
      // rename 是原子替换：正 mmap 着旧文件的引擎继续看到旧 inode，不会读到半截内容。
      fs.renameSync(temp, destination);
    } catch (error) {
      discardTemp(temp);
      throw (error instanceof Error ? error : new Error(`${error}`));
    }
  }
  const markerTemp = resourceTempPath(manifest.markerPath, 's');
  const marker = fs.openSync(markerTemp, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
  try {
    fs.writeSync(marker.fd, manifest.stamp);
    fs.fsyncSync(marker.fd);
  } finally {
    fs.closeSync(marker);
  }
  fs.renameSync(markerTemp, manifest.markerPath);
  syncDeployCount += 1;
  return reportOf(manifest, true, start);
}

async function deployAsync(context: common.UIAbilityContext): Promise<ResourceDeployReport> {
  const start = Date.now();
  const manifest = manifestOf(context);
  ensureDir(manifest.targetDir);
  if (!needsDeploy(readMarker(manifest.markerPath), manifest.stamp)) {
    return reportOf(manifest, false, start);
  }
  const syncGen = syncDeployCount;
  const generation = ++asyncDeployGen;
  const superseded = (): boolean => syncDeployCount !== syncGen || asyncDeployGen !== generation;
  dropMarker(manifest.markerPath);
  for (const relative of manifest.rawFiles) {
    // 同步路径（用户在解包中途进了编辑器）已经整套写完：收工，戳由它落。
    if (superseded()) return reportOf(manifest, false, start);
    const destination = destinationOf(manifest, relative);
    const temp = resourceTempPath(destination, 'a');
    discardTemp(resourceTempPath(destination, 's'));
    try {
      const bytes = await context.resourceManager.getRawFileContent(relative);
      const file = await fs.open(temp, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      try {
        await fs.write(file.fd, bufferOf(bytes));
        await fs.fsync(file.fd);
      } finally {
        await fs.close(file);
      }
      // 同步路径在这次 await 期间写完了：它的文件更新，别用自己这份去覆盖（内容相同，但没必要）。
      if (superseded()) {
        discardTemp(temp);
        return reportOf(manifest, false, start);
      }
      await fs.rename(temp, destination);
    } catch (error) {
      discardTemp(temp);
      throw (error instanceof Error ? error : new Error(`${error}`));
    }
  }
  if (superseded()) return reportOf(manifest, false, start);
  const markerTemp = resourceTempPath(manifest.markerPath, 'a');
  const marker = await fs.open(markerTemp, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
  try {
    await fs.write(marker.fd, manifest.stamp);
    await fs.fsync(marker.fd);
  } finally {
    await fs.close(marker);
  }
  await fs.rename(markerTemp, manifest.markerPath);
  const report = reportOf(manifest, true, start);
  hilog.info(DOMAIN, TAG, 'resource: async deploy done files=%{public}d ms=%{public}d stamp=%{public}s',
    report.fileCount, report.elapsedMs, report.version);
  return report;
}

let deployInFlight: Promise<ResourceDeployReport> | null = null;
/** 解包兜底超时：真机首装约 300–800 ms；到点说明某步卡住，按失败处理，别让调用方永远挂着。 */
const DEPLOY_TIMEOUT_MS = 8000;

/**
 * 异步 + 单飞版：同一时刻只有一趟解包，后来者拿同一个 Promise。
 * I/O 全部走异步 fs（系统线程池），UI 线程只剩清单枚举与逐文件的 await 调度。
 * resolve = 资源已是当前版本（此后才允许 `initEngine`）；reject = 不可用，调用方不得预热。
 */
export function ensureResourcesAsync(context: common.UIAbilityContext): Promise<ResourceDeployReport> {
  if (deployInFlight !== null) return deployInFlight;
  // 超时后释放单飞位；被放弃的那趟由 asyncDeployGen 在下一个 await 处自行退出。
  const flight = withTimeout(deployAsync(context), DEPLOY_TIMEOUT_MS, '资源解包超时');
  deployInFlight = flight;
  const release = (): void => {
    if (deployInFlight === flight) deployInFlight = null;
  };
  flight.then((report: ResourceDeployReport): void => release(), (error: Error): void => {
    hilog.warn(DOMAIN, TAG, 'resource: async deploy guarded %{public}s',
      error instanceof Error ? error.message : `${error}`);
    release();
  });
  return flight;
}
