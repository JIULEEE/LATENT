/**
 * 做什么：存储占用统计与清理（设置 → 存储与清理二级页，v0.15.3 从设置页搬出来）。
 * 依赖谁：@kit.CoreFileKit（fileIo）、services/logService（只清空当前日志）、
 *         services/resourceService（重建引擎资源）。
 * 被谁用：pages/S8Storage（逐项统计/清理）、pages/S6Settings（入口行的一个数字）。
 *
 * 什么算缓存（**白名单**：只认下面这几条路径/名字规则）：
 * - `filesDir/film-previews/` —— 胶片/边框/相纸卡片缩略图，换照片自动失效，纯可再生；
 * - `filesDir/sample-matrix/` —— 样张矩阵的诊断图，重新进页面就会重渲；
 * - `filesDir/staging/` —— 导出中转；正常结束会删，保存失败/取消时也可能残留；
 * - `cacheDir/` —— **按名字白名单**（`import_*.tif` 导入中转、`incoming_*` 分享落地、
 *   `tiff16_preview.rgba` / `raw_preview.rgba` 解码预览缓冲、`latent-crash.log` 崩溃日志）；
 *   整个 `cacheDir` **不再**当作可清目标——
 *   里面同时放着正在导入/正在渲染要用的文件，一扫就会把在用的临时文件删掉（v0.34.1 审查 M5）；
 * - `filesDir` 下的 `crash-*.log` / `probe-stage*.log` / `*.log.bak` —— 历史崩溃日志。
 *
 * 什么**不算**缓存，永远不删：
 * - `filesDir/projects/` —— 用户的照片与配方，删了就是丢数据；
 * - `filesDir/spk/` —— 引擎必需的 131 个资源，只能「重建」（重解包），不能删除；
 * - `filesDir/latent.log` —— 当前日志，引擎还持有它的 fd，只能清空内容（truncate）；
 * - preferences（`latent_debug` / `latent_market` / `latent_card`）—— 用户的偏好设置。
 *
 * ★ 为什么要写成白名单而不是「遍历 filesDir 全清」：v0.15.2 之前 `collect()` 漏了
 *   `film-previews/` 与 `sample-matrix/` 两个大头（设计稿点名的「缩略图缓存」「预览缓存」
 *   其实都没覆盖到）；反过来若图省事改成遍历 filesDir，就会连 `projects/` 和 `spk/`
 *   一起清掉。所以这里每一类都显式列出路径或名字规则。
 */
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { LogService } from './logService';
import { ensureResourcesAsync } from './resourceService';

/** 一类可清理/可查看的数据。 */
export type CacheTargetId =
  'previews' | 'matrix' | 'exports' | 'temps' | 'crashLogs' | 'log' | 'resources' | 'projects' |
  'share' | 'presetPreviews';

/** 右侧动作：清理 / 清空文件内容 / 重建资源 / 只读。 */
export type CacheAction = 'clear' | 'truncate' | 'rebuild' | 'none';

export interface CacheTarget {
  id: CacheTargetId;
  /** 行标题，例如「预览缓存」。 */
  label: string;
  /** 副行说明（给用户看的一句话）。 */
  note: string;
  /** 绝对路径（目录或单文件），只用于统计与日志。 */
  path: string;
  action: CacheAction;
  /** 是否计入「可清理」总量：spk（要重建）与 projects（不能动）为 false。 */
  clearable: boolean;
  bytes: number;
  files: number;
}

export interface CacheReport {
  /** 可清理的总字节数。 */
  bytes: number;
  /** 可清理的文件数。 */
  files: number;
  /** 给人看的短描述，例如「预览缓存 12 个 · 导出副本 3 个」。 */
  detail: string;
}

/** 崩溃残留日志的判定：设置页与二级页共用这一份，避免两处口径漂。 */
export function isCrashLogName(name: string): boolean {
  if (name === 'latent.log') return false;
  return name.startsWith('crash-') || name.startsWith('probe-stage') || name.endsWith('.log.bak');
}

// ---------------------------------------------------------------------------
// cacheDir 白名单（M5）
// ---------------------------------------------------------------------------
//
// 为什么不再是「整个 cacheDir」：cacheDir 里同时躺着导入中转（`import_*.tif`，一张 RAW 上百 MB，
// 建项目时正被 `copyFileSync` 读）、分享落地（`incoming_*`，正被解码）、解码预览缓冲
// （`tiff16_preview.rgba` / `raw_preview.rgba`，native 刚写完、ArkTS 马上要读）。
// 一律递归删 = 一次清理就能把正在导入的那张图删掉，导入直接失败。
// 所以这里列的是**可以删**的名字：删了最坏是这次导入/导出白做，不会伤到别的数据。

/** cacheDir 里可以直接删的固定文件名。 */
const TEMP_FILE_NAMES: string[] = [
  'tiff16_preview.rgba', 'raw_preview.rgba', 'latent-crash.log'
];

/** cacheDir 里可以直接删的名字前缀（时间戳/序号在后）。 */
const TEMP_FILE_PREFIXES: string[] = ['import_', 'incoming_'];

/** cacheDir 顶层名字是否属于「临时文件」这一类。 */
export function isTempFileName(name: string): boolean {
  if (name.length === 0) return false;
  for (let i = 0; i < TEMP_FILE_NAMES.length; i++) {
    if (name === TEMP_FILE_NAMES[i]) return true;
  }
  for (let i = 0; i < TEMP_FILE_PREFIXES.length; i++) {
    if (name.startsWith(TEMP_FILE_PREFIXES[i])) return true;
  }
  // 日志导出/引擎调试会在 cacheDir 留 `.log`，都是写完就不再读的
  return name.endsWith('.log');
}

/**
 * 正在用临时文件的任务计数（导入/解码/导出各自包一层）。
 *
 * 为什么要这个：白名单解决的是「删错文件」，但正在写的那个文件也在白名单里
 * （`import_xxx.tif` 刚拷一半）。计数 >0 时存储页的清理动作直接跳过，
 * 把「并发删」变成「等一下再删」。计数是尽力而为的（只在本进程内），但导入/导出都在同一个 ArkTS 进程。
 */
let tempWriters: number = 0;

export function beginTempWrite(): void {
  tempWriters += 1;
}

export function endTempWrite(): void {
  if (tempWriters > 0) tempWriters -= 1;
}

/** 现在是否有任务在读写 cacheDir 里的临时文件。 */
export function tempWriteBusy(): boolean {
  return tempWriters > 0;
}

interface TargetSpec {
  id: CacheTargetId;
  label: string;
  note: string;
  path: string;
  /** 'dir' 递归目录 / 'crash' filesDir 顶层按名字规则 / 'file' 单个文件 / 'temps' cacheDir 白名单。 */
  kind: 'dir' | 'crash' | 'file' | 'temps';
  action: CacheAction;
  clearable: boolean;
}

/**
 * 全部目标的静态描述（顺序 = 二级页的行顺序）。
 * 单独抽成函数而不是常量：`cacheDir` / `filesDir` 都要从 context 取。
 */
function specs(context: common.UIAbilityContext): TargetSpec[] {
  const filesDir = context.filesDir;
  return [
    {
      id: 'previews', label: '预览缓存',
      note: '胶片/边框/相纸的卡片缩略图 · 换照片自动失效',
      path: `${filesDir}/film-previews`, kind: 'dir', action: 'clear', clearable: true
    },
    {
      id: 'matrix', label: '样张矩阵',
      note: '诊断用测试图 × 全部材料，18 格 · 重进页面会自动重渲',
      path: `${filesDir}/sample-matrix`, kind: 'dir', action: 'clear', clearable: true
    },
    {
      id: 'exports', label: '导出中转',
      note: '导出过程中的临时副本；正常结束会自动删除',
      path: `${filesDir}/staging`, kind: 'dir', action: 'clear', clearable: true
    },
    {
      id: 'temps', label: '临时文件',
      note: '导入中转与解码预览缓冲 · 只清白名单文件，正在导入时跳过',
      path: context.cacheDir, kind: 'temps', action: 'clear', clearable: true
    },
    {
      id: 'share', label: '分享临时文件',
      note: '按需分享生成的 latent_share_*.jpg · 删掉不影响相册成片',
      path: `${context.cacheDir}/share`, kind: 'dir', action: 'clear', clearable: true
    },
    {
      id: 'presetPreviews', label: '配方预览缓存',
      note: '配方市场卡片预览 · 重进页面会自动重渲',
      path: `${filesDir}/preset-previews`, kind: 'dir', action: 'clear', clearable: true
    },
    {
      id: 'crashLogs', label: '崩溃日志',
      note: '上次闪退残留的 crash-*.log / probe-stage*.log',
      path: filesDir, kind: 'crash', action: 'clear', clearable: true
    },
    {
      id: 'log', label: '当前日志',
      note: 'latent.log · 引擎正在写入，只能清空不能删',
      path: `${filesDir}/latent.log`, kind: 'file', action: 'truncate', clearable: true
    },
    {
      id: 'resources', label: '引擎资源',
      note: '131 个渲染资源（约 19 MB）· 只怀疑资源损坏时才重建',
      path: `${filesDir}/spk`, kind: 'dir', action: 'rebuild', clearable: false
    },
    {
      id: 'projects', label: '项目数据',
      note: '照片与配方，属于你的作品，不会被清理',
      path: `${filesDir}/projects`, kind: 'dir', action: 'none', clearable: false
    }
  ];
}

function specOf(context: common.UIAbilityContext, id: CacheTargetId): TargetSpec | null {
  const all = specs(context);
  for (let i = 0; i < all.length; i++) {
    if (all[i].id === id) return all[i];
  }
  return null;
}

// ---------------------------------------------------------------------------
// 统计
// ---------------------------------------------------------------------------

interface Usage {
  bytes: number;
  files: number;
}

/**
 * 递归累加目录占用。
 * 为什么用异步 `listFile`/`stat`：`projects/` 满 50 张时是上千个文件、上百 MB，
 * 同步扫会直接把 UI 线程卡住（v0.15.2 的 `sizeOf()` 就是同步的）。
 */
async function accumulate(dir: string, usage: Usage): Promise<void> {
  let names: string[] = [];
  try {
    names = await fs.listFile(dir);
  } catch (error) {
    return;
  }
  for (let i = 0; i < names.length; i++) {
    const path = `${dir}/${names[i]}`;
    try {
      const stat = await fs.stat(path);
      if (stat.isDirectory()) {
        await accumulate(path, usage);
      } else {
        usage.bytes += stat.size;
        usage.files += 1;
      }
    } catch (error) {
      // 统计期间被删掉/被占用的条目跳过，不能让一行坏文件毁掉整页数字
    }
  }
}

/** filesDir 顶层按崩溃日志名字规则统计（不递归，别的文件一概不看）。 */
async function accumulateCrashLogs(filesDir: string, usage: Usage): Promise<void> {
  let names: string[] = [];
  try {
    names = await fs.listFile(filesDir);
  } catch (error) {
    return;
  }
  for (let i = 0; i < names.length; i++) {
    if (!isCrashLogName(names[i])) continue;
    try {
      const stat = await fs.stat(`${filesDir}/${names[i]}`);
      if (stat.isDirectory()) continue;
      usage.bytes += stat.size;
      usage.files += 1;
    } catch (error) {
      // 同上
    }
  }
}

/** cacheDir 顶层按白名单统计（不递归：临时文件都在顶层）。 */
async function accumulateTemps(dir: string, usage: Usage): Promise<void> {
  let names: string[] = [];
  try {
    names = await fs.listFile(dir);
  } catch (error) {
    return;
  }
  for (let i = 0; i < names.length; i++) {
    if (!isTempFileName(names[i])) continue;
    try {
      const stat = await fs.stat(`${dir}/${names[i]}`);
      if (stat.isDirectory()) continue;
      usage.bytes += stat.size;
      usage.files += 1;
    } catch (error) {
      // 同上
    }
  }
}

async function usageOf(spec: TargetSpec): Promise<Usage> {
  const usage: Usage = { bytes: 0, files: 0 };
  if (spec.kind === 'crash') {
    await accumulateCrashLogs(spec.path, usage);
    return usage;
  }
  if (spec.kind === 'temps') {
    await accumulateTemps(spec.path, usage);
    return usage;
  }
  if (spec.kind === 'file') {
    try {
      const stat = await fs.stat(spec.path);
      usage.bytes = stat.size;
      usage.files = 1;
    } catch (error) {
      // 文件不存在 = 0
    }
    return usage;
  }
  await accumulate(spec.path, usage);
  return usage;
}

function toTarget(spec: TargetSpec, usage: Usage): CacheTarget {
  return {
    id: spec.id, label: spec.label, note: spec.note, path: spec.path,
    action: spec.action, clearable: spec.clearable,
    bytes: usage.bytes, files: usage.files
  };
}

/** 统计全部可清理/可重建项（不含 `projects/`，那一行单独异步补）。 */
export async function scanTargets(context: common.UIAbilityContext): Promise<CacheTarget[]> {
  const list = specs(context);
  const out: CacheTarget[] = [];
  for (let i = 0; i < list.length; i++) {
    if (list[i].id === 'projects') continue;
    out.push(toTarget(list[i], await usageOf(list[i])));
  }
  return out;
}

/** 统计「项目数据」一行；单独一趟是因为它可能上百 MB，不能挡首屏。 */
export async function scanProjects(context: common.UIAbilityContext): Promise<CacheTarget | null> {
  const spec = specOf(context, 'projects');
  if (spec === null) return null;
  return toTarget(spec, await usageOf(spec));
}

// ---------------------------------------------------------------------------
// 清理
// ---------------------------------------------------------------------------

/** 递归删目录里的文件，返回释放字节（目录本身留着，下次 mkdir 会复用）。 */
async function purgeDir(dir: string): Promise<number> {
  let names: string[] = [];
  try {
    names = await fs.listFile(dir);
  } catch (error) {
    return 0;
  }
  let freed = 0;
  for (let i = 0; i < names.length; i++) {
    const path = `${dir}/${names[i]}`;
    try {
      const stat = await fs.stat(path);
      if (stat.isDirectory()) {
        freed += await purgeDir(path);
        continue;
      }
      try {
        await fs.unlink(path);
        freed += stat.size;
      } catch (error) {
        // 单个文件删不掉（被占用）不影响其他文件
      }
    } catch (error) {
      // 统计/删除期间消失的条目直接跳过
    }
  }
  return freed;
}

/** cacheDir 顶层按白名单删（不递归，白名单之外的东西一概不碰）。 */
async function purgeTemps(dir: string): Promise<number> {
  let names: string[] = [];
  try {
    names = await fs.listFile(dir);
  } catch (error) {
    return 0;
  }
  let freed = 0;
  for (let i = 0; i < names.length; i++) {
    if (!isTempFileName(names[i])) continue;
    const path = `${dir}/${names[i]}`;
    try {
      const stat = await fs.stat(path);
      if (stat.isDirectory()) continue;
      try {
        await fs.unlink(path);
        freed += stat.size;
      } catch (error) {
        // 正在被写（被占用）就下次再清
      }
    } catch (error) {
      // 同上
    }
  }
  return freed;
}

async function purgeCrashLogs(filesDir: string): Promise<number> {
  let names: string[] = [];
  try {
    names = await fs.listFile(filesDir);
  } catch (error) {
    return 0;
  }
  let freed = 0;
  for (let i = 0; i < names.length; i++) {
    if (!isCrashLogName(names[i])) continue;
    const path = `${filesDir}/${names[i]}`;
    try {
      const stat = await fs.stat(path);
      if (stat.isDirectory()) continue;
      try {
        await fs.unlink(path);
        freed += stat.size;
      } catch (error) {
        // 同上
      }
    } catch (error) {
      // 同上
    }
  }
  return freed;
}

/**
 * 分享成功后只保留最新一份：删除 `cacheDir/share` 下其它 `latent_share_*`。
 * B2：分享是低频动作，一份（3400 长边 JPEG，约 2–4 MB）足够，避免只增不减。
 * 返回释放字节数；任何单文件失败都忽略（被占用就下次再清）。
 */
export async function pruneShareCopies(context: common.UIAbilityContext,
  keepPath: string): Promise<number> {
  // MA-5：有写盘任务在飞时不动分享目录，避免删掉正被写/正被接收端读的文件。
  if (tempWriteBusy()) return 0;
  const dir = `${context.cacheDir}/share`;
  let names: string[] = [];
  try {
    names = await fs.listFile(dir);
  } catch (error) {
    return 0;
  }
  let freed = 0;
  for (let i = 0; i < names.length; i++) {
    if (!names[i].startsWith('latent_share_')) continue;
    const path = `${dir}/${names[i]}`;
    if (path === keepPath) continue;
    try {
      const stat = await fs.stat(path);
      if (stat.isDirectory()) continue;
      await fs.unlink(path);
      freed += stat.size;
    } catch (error) {
      // 被占用/已删除：跳过
    }
  }
  return freed;
}

/**
 * 清一类，返回实际释放的字节。
 * `log` 走 `LogService.truncate`（引擎持有 fd，删文件会写出空洞）；
 * `resources` 不在这里清——它只能「重建」，由 `rebuildResources` 负责。
 */
export async function clearTarget(context: common.UIAbilityContext,
  id: CacheTargetId): Promise<number> {
  const spec = specOf(context, id);
  if (spec === null || spec.action === 'rebuild' || spec.action === 'none') return 0;
  if (spec.action === 'truncate') {
    const usage = await usageOf(spec);
    LogService.truncate(spec.path);
    return usage.bytes;
  }
  if (spec.kind === 'crash') return await purgeCrashLogs(spec.path);
  if (spec.kind === 'temps') {
    // M5：正在导入/渲染时整类跳过 —— 白名单里的文件此刻可能正被读写。
    if (tempWriteBusy()) return 0;
    return await purgeTemps(spec.path);
  }
  if (spec.kind === 'file') {
    const usage = await usageOf(spec);
    try {
      await fs.unlink(spec.path);
      return usage.bytes;
    } catch (error) {
      return 0;
    }
  }
  // MA-5：B2 新增的两条 dir（分享副本 / 配方预览）都是异步渲染写盘的落点，
  // 有任务在写时整类跳过，避免 tmp+rename 失败或删掉接收端正要读的分享文件。
  if ((spec.id === 'share' || spec.id === 'presetPreviews') && tempWriteBusy()) return 0;
  return await purgeDir(spec.path);
}

/**
 * 重建引擎资源：删掉 VERSION 标记后让 `ensureResources` 把 131 个文件重解包一遍。
 * 为什么是「重建」而不是「清理」：`spk/` 是引擎必需的，清空了编辑器根本起不来。
 * 返回是否成功（解包失败时资源目录可能处于半成品状态，必须如实告诉用户）。
 */
export async function rebuildResources(context: common.UIAbilityContext): Promise<boolean> {
  try {
    fs.unlinkSync(`${context.filesDir}/spk/VERSION`);
  } catch (error) {
    // 标记不在也要重解包，不算失败
  }
  try {
    await ensureResourcesAsync(context);
    return true;
  } catch (error) {
    return false;
  }
}

// ---------------------------------------------------------------------------
// 设置页入口行：一个数字，毫秒级
// ---------------------------------------------------------------------------

/** 同步列目录（入口行只统计小目录，几毫秒；大目录走 `scanTargets`）。 */
function listFilesSync(dir: string): string[] {
  const out: string[] = [];
  let names: string[] = [];
  try {
    names = fs.listFileSync(dir);
  } catch (error) {
    return out;
  }
  for (let i = 0; i < names.length; i++) {
    const path = `${dir}/${names[i]}`;
    try {
      const stat = fs.statSync(path);
      if (stat.isDirectory()) {
        out.push(...listFilesSync(path));
      } else {
        out.push(path);
      }
    } catch (error) {
      // 统计期间被删掉的条目跳过
    }
  }
  return out;
}

function sizeOf(path: string): number {
  try {
    return fs.statSync(path).size;
  } catch (error) {
    return 0;
  }
}

/**
 * 设置页入口行用的快速统计：只算可清理项，同步但很小。
 * 口径必须与二级页一致，否则「入口行显示 3 MB、进去全是 0」会被当成 bug。
 */
export function quickReport(context: common.UIAbilityContext): CacheReport {
  const list = specs(context);
  let bytes = 0;
  let files = 0;
  const parts: string[] = [];
  for (let i = 0; i < list.length; i++) {
    const spec = list[i];
    if (!spec.clearable) continue;
    let count = 0;
    let size = 0;
    if (spec.kind === 'crash') {
      try {
        const names = fs.listFileSync(spec.path);
        for (let j = 0; j < names.length; j++) {
          if (!isCrashLogName(names[j])) continue;
          count += 1;
          size += sizeOf(`${spec.path}/${names[j]}`);
        }
      } catch (error) {
        // filesDir 读不到就算 0
      }
    } else if (spec.kind === 'file') {
      size = sizeOf(spec.path);
      count = size > 0 ? 1 : 0;
    } else if (spec.kind === 'temps') {
      // MA-3：口径必须与 purgeTemps 一致 —— 只数 cacheDir 顶层的白名单文件，
      // 不递归（否则会把 cacheDir/share 里的分享副本算进来，与 share spec 重复统计）。
      try {
        const names = fs.listFileSync(spec.path);
        for (let j = 0; j < names.length; j++) {
          if (!isTempFileName(names[j])) continue;
          const path = `${spec.path}/${names[j]}`;
          try {
            const stat = fs.statSync(path);
            if (stat.isDirectory()) continue;
            count += 1;
            size += stat.size;
          } catch (error) {
            // 统计期间被删掉的条目跳过
          }
        }
      } catch (error) {
        // cacheDir 读不到就算 0
      }
    } else {
      const paths = listFilesSync(spec.path);
      count = paths.length;
      for (let j = 0; j < paths.length; j++) size += sizeOf(paths[j]);
    }
    bytes += size;
    files += count;
    if (count > 0) parts.push(`${spec.label} ${count} 个`);
  }
  return { bytes: bytes, files: files, detail: parts.join(' · ') };
}

/** 字节数转人话：1.2 MB / 340 KB / 0 B。 */
export function formatBytes(bytes: number): string {
  if (bytes <= 0) return '0 B';
  if (bytes < 1024) return `${bytes} B`;
  const kb = bytes / 1024;
  if (kb < 1024) return `${kb < 10 ? kb.toFixed(1) : Math.round(kb)} KB`;
  const mb = kb / 1024;
  if (mb < 1024) return `${mb < 10 ? mb.toFixed(1) : Math.round(mb)} MB`;
  return `${(mb / 1024).toFixed(2)} GB`;
}
