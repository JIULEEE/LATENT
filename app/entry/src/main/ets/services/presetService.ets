/**
 * 做什么：配方库（Preset）的存储、导入导出与套用入口（Sprint C1-a，**不含 UI**）。
 * 依赖谁：@kit.ArkData（preferences 索引）、@kit.CoreFileKit、@kit.ImageKit、@kit.ArkTS（UTF-8 解码）、
 *         model/preset（纯函数内核）、services/projectStore 的 `Recipe` 类型。
 * 被谁用：下一阶段的 S1Home / S2Editor 配方面板、`engine-ohos/tests/arkts/preset_test.mjs`（只测 model）。
 *
 * 存储布局：
 *   filesDir/presets/<id>/preset.json   → `{ meta, body }`（body.schema = 1）
 *   filesDir/presets/<id>/thumb.jpg     → 长边 ≤ 320px
 *   preferences `latent_presets`：
 *     `ids`    = JSON 数组，顺序即用户排序（列表按它遍历）
 *     `schema` = 1
 *
 * 健壮性：
 * - `preset.json` 损坏 → `list()` 跳过并 `console.error('[PRESET] corrupt id=…')`，整页不崩；
 * - 所有写操作走同一条 Promise 队列（参照 `filmPreviewService` / `marketConfig` 的做法），
 *   避免两次保存/排序并发落盘后顺序错乱；
 * - `remove` 连目录一起删，并顺手清掉空的 `presets/` 根目录。
 */
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { fileIo as fs } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { util } from '@kit.ArkTS';
import {
  PresetBody,
  PresetFile,
  PresetMeta,
  PRESET_SCHEMA,
  PRESET_THUMB_LONG_EDGE,
  NO_THUMB,
  assertPresetName,
  decodePresetFile,
  mergeOrder,
  newPresetId,
  normalizePresetName,
  parsePresetFile,
  shareFileName,
  uniquePresetName
} from '../model/preset';
import {
  DEFAULT_FILM_ID,
  DEFAULT_PAPER_ID,
  defaultPaperFor,
  findFilm,
  findPaper
} from '../model/materials';
import { NEUTRAL_FRAME } from '../model/frameParams';
import { printCorrections } from '../model/printParams';
import { shootCorrections } from '../model/shootParams';
import { beginTempWrite, endTempWrite } from './storageService';

/** preferences 库名与键。 */
const STORE = 'latent_presets';
const KEY_IDS = 'ids';
const KEY_SCHEMA = 'schema';
const TAG = '[PRESET]';
/** 缩略图 JPEG 质量：卡片尺寸，85 足够。 */
const THUMB_QUALITY = 85;

/** 缩略图入参：调用方可以给已缩好的 PixelMap，也可以给现成文件路径。 */
export type PresetThumb = image.PixelMap | string;

/** 写操作串行队列：一次只落一个，后一个看到的一定是前一个写完的索引。 */
let writeChain: Promise<void> = Promise.resolve();

function serial<T>(task: () => Promise<T>): Promise<T> {
  const result: Promise<T> = writeChain.then(task);
  writeChain = result.then((): void => {
    // 成功：队列继续
  }, (): void => {
    // 失败也不让队列断掉
  });
  return result;
}

function store(context: common.UIAbilityContext): preferences.Preferences {
  return preferences.getPreferencesSync(context, { name: STORE });
}

/** 读索引顺序；没存过 / 读坏都返回空数组（第一次保存会补上）。 */
function readIds(context: common.UIAbilityContext): string[] {
  try {
    const text = store(context).getSync(KEY_IDS, '[]') as string;
    const parsed = JSON.parse(text) as string[];
    return Array.isArray(parsed) ? parsed : [];
  } catch (error) {
    return [];
  }
}

async function writeIds(context: common.UIAbilityContext, ids: string[]): Promise<void> {
  const prefs = store(context);
  prefs.putSync(KEY_IDS, JSON.stringify(ids));
  prefs.putSync(KEY_SCHEMA, PRESET_SCHEMA);
  await prefs.flush();
}

function messageOf(error: Object): string {
  return error instanceof Error ? error.message : `${error}`;
}

export class PresetService {
  // -------------------------------------------------------------------------
  // 读
  // -------------------------------------------------------------------------

  /**
   * 按用户排序返回全部配方元数据。
   * 损坏 / 缺失的 `preset.json` 跳过：列表是只读操作，不能因为一个坏文件整页空白。
   */
  list(context: common.UIAbilityContext): PresetMeta[] {
    const ids = readIds(context);
    const out: PresetMeta[] = [];
    for (let i = 0; i < ids.length; i++) {
      const id = ids[i];
      const file = this.readFile(context, id);
      if (file === null) {
        if (this.isDir(this.dirOf(context, id))) {
          console.error(`${TAG} corrupt id=${id}`);
        }
        continue;
      }
      const meta = file.meta;
      const thumb = this.thumbPath(context, id);
      meta.thumbPath = this.exists(thumb) ? thumb : NO_THUMB;
      out.push(meta);
    }
    return out;
  }

  /**
   * v0.48.2 M12：异步分批版 `list`。每 8 条让出一次事件循环，避免打开抽屉时
   * 主线程一次性同步读完全部 preset.json 造成卡顿；壳与骨架由调用方先渲染。
   */
  async listAsync(context: common.UIAbilityContext): Promise<PresetMeta[]> {
    const ids = readIds(context);
    const out: PresetMeta[] = [];
    for (let i = 0; i < ids.length; i++) {
      if (i > 0 && i % 8 === 0) {
        await new Promise<void>((resolve: () => void) => {
          setTimeout(resolve, 0);
        });
      }
      const id = ids[i];
      const file = this.readFile(context, id);
      if (file === null) {
        if (this.isDir(this.dirOf(context, id))) {
          console.error(`${TAG} corrupt id=${id}`);
        }
        continue;
      }
      const meta = file.meta;
      const thumb = this.thumbPath(context, id);
      meta.thumbPath = this.exists(thumb) ? thumb : NO_THUMB;
      out.push(meta);
    }
    return out;
  }

  /** 读完整配方正文；损坏 / 不存在返回 null。 */
  load(context: common.UIAbilityContext, id: string): PresetBody | null {
    const file = this.readFile(context, id);
    return file === null ? null : file.body;
  }

  /** 单个元数据（含实时 thumbPath）；不存在返回 null。 */
  metaOf(context: common.UIAbilityContext, id: string): PresetMeta | null {
    const file = this.readFile(context, id);
    if (file === null) return null;
    const meta = file.meta;
    const thumb = this.thumbPath(context, id);
    meta.thumbPath = this.exists(thumb) ? thumb : NO_THUMB;
    return meta;
  }

  // -------------------------------------------------------------------------
  // 写
  // -------------------------------------------------------------------------

  /**
   * 新建配方。`name` 去首尾空白并截到 24 字；空名抛 `配方名称不能为空`。
   * 同名**允许**（`hasSameName` 只给 UI 做提示）。
   */
  async save(context: common.UIAbilityContext, name: string, body: PresetBody,
    thumb?: PresetThumb): Promise<PresetMeta> {
    return serial<PresetMeta>(async (): Promise<PresetMeta> => {
      const cleanName = assertPresetName(name);
      const now = Date.now();
      const id = newPresetId(now);
      const dir = this.dirOf(context, id);
      const stored = this.copyBody(body);
      const meta: PresetMeta = {
        id: id,
        name: cleanName,
        createdAt: now,
        updatedAt: now,
        filmId: stored.filmId,
        paperId: stored.paperId,
        frameId: stored.frame !== undefined && stored.frame !== null
          ? stored.frame.overscan_format : NEUTRAL_FRAME.overscan_format,
        thumbPath: NO_THUMB
      };
      try {
        fs.mkdirSync(dir, true);
        if (thumb !== undefined && thumb !== null) {
          try {
            const ok = await this.writeThumb(thumb, this.thumbPath(context, id));
            if (ok) meta.thumbPath = this.thumbPath(context, id);
          } catch (error) {
            // 缩略图失败不影响配方本身：列表用占位图。
            console.error(`${TAG} thumb FAILED id=${id} ${messageOf(error)}`);
          }
        }
        this.writeText(`${dir}/preset.json`, JSON.stringify({ meta: meta, body: stored }));
        const ids = readIds(context);
        if (ids.indexOf(id) < 0) ids.push(id);
        await writeIds(context, ids);
        return meta;
      } catch (error) {
        this.removeDir(dir);
        throw new Error(`保存配方失败：${messageOf(error)}`);
      }
    });
  }

  /** 重命名；只改 meta.name / updatedAt，不动正文与缩略图。 */
  async rename(context: common.UIAbilityContext, id: string, name: string): Promise<PresetMeta> {
    return serial<PresetMeta>(async (): Promise<PresetMeta> => {
      const cleanName = assertPresetName(name);
      const file = this.readFile(context, id);
      if (file === null) throw new Error('配方不存在或已损坏');
      file.meta.name = cleanName;
      file.meta.updatedAt = Date.now();
      this.writeText(`${this.dirOf(context, id)}/preset.json`,
        JSON.stringify({ meta: file.meta, body: file.body }));
      return file.meta;
    });
  }

  /**
   * C1-c：用当前画面重新生成缩略图（「设为封面」）。
   * 只改 `thumb.jpg` 与 `updatedAt`，不动正文、名字与排序；
   * 复用 `writeThumb` 的 320 长边压缩，与保存时的口径一致。
   */
  async setThumb(context: common.UIAbilityContext, id: string, thumb: PresetThumb): Promise<PresetMeta> {
    return serial<PresetMeta>(async (): Promise<PresetMeta> => {
      const file = this.readFile(context, id);
      if (file === null) throw new Error('配方不存在或已损坏');
      const target = this.thumbPath(context, id);
      const ok = await this.writeThumb(thumb, target);
      if (!ok) throw new Error('生成缩略图失败');
      file.meta.thumbPath = target;
      file.meta.updatedAt = Date.now();
      this.writeText(`${this.dirOf(context, id)}/preset.json`,
        JSON.stringify({ meta: file.meta, body: file.body }));
      return file.meta;
    });
  }

  /** 删除配方目录 + 索引项；`presets/` 空了就连根目录一起清掉。 */
  async remove(context: common.UIAbilityContext, id: string): Promise<void> {
    return serial<void>(async (): Promise<void> => {
      const dir = this.dirOf(context, id);
      try {
        fs.rmdirSync(dir);
      } catch (error) {
        // 目录本来就不在：仍然要把索引里的脏 id 清掉。
        console.error(`${TAG} remove dir missing id=${id} ${messageOf(error)}`);
      }
      const ids = readIds(context).filter((item: string) => item !== id);
      await writeIds(context, ids);
      this.pruneRoot(context);
    });
  }

  /** 按用户拖拽结果重排；未知 id 丢掉、缺失 id 追加到末尾。重复调用结果不变（幂等）。 */
  async reorder(context: common.UIAbilityContext, ids: string[]): Promise<void> {
    return serial<void>(async (): Promise<void> => {
      const next = mergeOrder(readIds(context), ids);
      await writeIds(context, next);
    });
  }

  /** 复制一份：名字加「副本」，缩略图直接复用旧文件（不重新编码）。 */
  async duplicate(context: common.UIAbilityContext, id: string): Promise<PresetMeta> {
    const file = this.readFile(context, id);
    if (file === null) throw new Error('配方不存在或已损坏');
    const base = normalizePresetName(`${file.meta.name} 副本`);
    const thumb = this.thumbPath(context, id);
    return this.save(context, base, file.body, this.exists(thumb) ? thumb : undefined);
  }

  // -------------------------------------------------------------------------
  // 导入 / 导出
  // -------------------------------------------------------------------------

  /**
   * 把配方写成 `.latentpreset` 文本（内容就是 `preset.json`，UTF-8，带 schema:1）。
   * `destUri` 来自系统 picker（DocumentViewPicker.save 的返回值）。
   */
  async exportToFile(context: common.UIAbilityContext, id: string, destUri: string): Promise<void> {
    // m2：不直接复制盘上的 preset.json —— 其中的 meta.thumbPath 是发送方沙箱绝对路径，
    // 导出/分享出去既泄露路径又对接收方无意义。用 metaForBody 重建 meta（thumbPath 置空）。
    const file = this.readFile(context, id);
    if (file === null) throw new Error('配方不存在或已损坏');
    const text = JSON.stringify({
      meta: this.metaForBody(file.meta.name, file.body),
      body: this.copyBody(file.body)
    });
    const dest = fs.openSync(destUri, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    try {
      fs.writeSync(dest.fd, text);
    } finally {
      fs.closeSync(dest);
    }
  }

  /**
   * 从 `.latentpreset` 导入：读文本 → 校验 schema / 必填字段 → 缺字段补默认 → 新建一条。
   * 校验失败抛带原因的中文 Error，供 UI 直接显示。
   */
  /** 现有名字快照（导入/官方配方复制时去重用）。 */
  names(context: common.UIAbilityContext): string[] {
    const metas = this.list(context);
    const out: string[] = [];
    for (let i = 0; i < metas.length; i++) out.push(metas[i].name);
    return out;
  }

  async importFromUri(context: common.UIAbilityContext, uri: string): Promise<PresetMeta> {
    const text = this.readTextFromUri(uri);
    const file: PresetFile = decodePresetFile(text);
    // R6（v0.59.39）：导入时 normalize 静默修正的字段留一条日志（没有 UI 上下文，不弹 toast）。
    const printFix = printCorrections(file.body.print);
    const shootFix = file.body.shoot !== undefined ? shootCorrections(file.body.shoot) : '';
    if (printFix.length > 0 || shootFix.length > 0) {
      console.warn(`${TAG} corrections print=${printFix} shoot=${shootFix}`);
    }
    // 导入不允许悄悄覆盖：重名加「(1)」，用户看得到两条不同来源。
    const name = uniquePresetName(file.meta.name, this.names(context));
    return this.save(context, name, file.body);
  }

  /**
   * 把官方配方复制成「我的配方」：正文深拷贝、名字去重，缩略图可选（传路径则原样复用）。
   * 官方配方本身只读，必须复制后才能改名 / 删封面 / 删除。
   */
  async saveFromOfficial(context: common.UIAbilityContext, name: string, body: PresetBody,
    thumb?: PresetThumb): Promise<PresetMeta> {
    const unique = uniquePresetName(name, this.names(context));
    return this.save(context, unique, body, thumb);
  }

  /**
   * 导出「官方配方」这类还没有落盘目录的配方：把同一个 `{meta, body}` 形状写到用户选的位置。
   * 与 `exportToFile` 的区别只是内容来自入参而不是 `preset.json`。
   */
  async exportBodyToFile(context: common.UIAbilityContext, name: string, body: PresetBody,
    destUri: string): Promise<void> {
    const meta = this.metaForBody(name, body);
    const text = JSON.stringify({
      meta: meta,
      body: this.copyBody(body)
    });
    const dest = fs.openSync(destUri, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    try {
      fs.writeSync(dest.fd, text);
    } finally {
      fs.closeSync(dest);
    }
  }

  /** 分享用：把已有配方的 `preset.json` 复制成 `cacheDir/share/<name>.latentpreset`，返回路径。 */
  async fileForShare(context: common.UIAbilityContext, id: string): Promise<string> {
    const path = `${this.dirOf(context, id)}/preset.json`;
    if (!this.exists(path)) throw new Error('配方不存在或已损坏');
    const meta = this.metaOf(context, id);
    return this.copyForShare(context, path, meta !== null ? meta.name : '配方');
  }

  /** 分享用：官方配方没有落盘目录，直接按 body 写一份到 cacheDir 再分享。 */
  async fileForBodyShare(context: common.UIAbilityContext, name: string, body: PresetBody): Promise<string> {
    const dir = `${context.cacheDir}/share`;
    beginTempWrite();
    try {
      try {
        fs.mkdirSync(dir, true);
      } catch (error) {
        // 已存在
      }
      const path = `${dir}/${shareFileName(name)}`;
      const meta = this.metaForBody(name, body);
      const text = JSON.stringify({
        meta: meta,
        body: this.copyBody(body)
      });
      this.writeText(path, text);
      return path;
    } finally {
      endTempWrite();
    }
  }

  private copyForShare(context: common.UIAbilityContext, src: string, name: string): string {
    const dir = `${context.cacheDir}/share`;
    beginTempWrite();
    try {
      try {
        fs.mkdirSync(dir, true);
      } catch (error) {
        // 已存在
      }
      const dest = `${dir}/${shareFileName(name)}`;
      fs.copyFileSync(src, dest);
      return dest;
    } finally {
      endTempWrite();
    }
  }

  // -------------------------------------------------------------------------
  // 内部：路径 / 文件
  // -------------------------------------------------------------------------

  private dirOf(context: common.UIAbilityContext, id: string): string {
    return `${context.filesDir}/presets/${id}`;
  }

  private thumbPath(context: common.UIAbilityContext, id: string): string {
    return `${this.dirOf(context, id)}/thumb.jpg`;
  }

  /** 官方配方没有落盘目录，导出/分享时按正文临时造一份完整 meta。 */
  private metaForBody(name: string, body: PresetBody): PresetMeta {
    const now = Date.now();
    return {
      id: newPresetId(now),
      name: assertPresetName(name),
      createdAt: now,
      updatedAt: now,
      filmId: body.filmId,
      paperId: body.paperId,
      frameId: body.frame !== undefined && body.frame !== null
        ? body.frame.overscan_format : NEUTRAL_FRAME.overscan_format,
      thumbPath: NO_THUMB
    };
  }

  private readFile(context: common.UIAbilityContext, id: string): PresetFile | null {
    try {
      const text = fs.readTextSync(`${this.dirOf(context, id)}/preset.json`);
      return parsePresetFile(text);
    } catch (error) {
      return null;
    }
  }

  /** 保存时只强制 schema，不把 undefined 的块补成中性（applyPlan 的「undefined 保留」靠它）。 */
  private copyBody(body: PresetBody): PresetBody {
    const rawFilmId = body.filmId;
    const filmId = findFilm(rawFilmId) !== null ? rawFilmId : DEFAULT_FILM_ID;
    const film = findFilm(filmId);
    const rawPaperId = body.paperId;
    const paperId = findPaper(rawPaperId) !== null
      ? rawPaperId
      : (film !== null ? defaultPaperFor(film).id : DEFAULT_PAPER_ID);
    return {
      schema: PRESET_SCHEMA,
      filmId: filmId,
      paperId: paperId,
      print: body.print,
      shoot: body.shoot,
      frame: body.frame,
      grade: body.grade,
      lgg: body.lgg,
      curves: body.curves,
      hsl: body.hsl,
      geometry: body.geometry,
      localAdjust: body.localAdjust,
      sourceWidth: body.sourceWidth,
      sourceHeight: body.sourceHeight,
      sourceBits: body.sourceBits,
      createdAt: body.createdAt,
      updatedAt: body.updatedAt
    };
  }

  private writeText(path: string, text: string): void {
    const file = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    try {
      fs.writeSync(file.fd, text);
    } finally {
      fs.closeSync(file);
    }
  }

  private readTextFromUri(uri: string): string {
    // m3：上限 8 MB（正常配方只有几 KB）；超限直接给中文提示，不一次性吃满 ArkTS 堆。
    const MAX_BYTES = 8 * 1024 * 1024;
    const file = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    try {
      const size = fs.statSync(file.fd).size;
      if (size <= 0) throw new Error('配方文件为空');
      if (size > MAX_BYTES) throw new Error('配方文件过大（上限 8 MB）');
      const view = new Uint8Array(size);
      let read = 0;
      while (read < size) {
        const want = Math.min(65536, size - read);
        const chunk = new ArrayBuffer(want);
        const n = fs.readSync(file.fd, chunk);
        if (n <= 0) break;
        view.set(new Uint8Array(chunk, 0, n), read);
        read += n;
      }
      if (read <= 0) throw new Error('配方文件读取失败');
      const decoder = new util.TextDecoder('utf-8');
      return decoder.decodeToString(view.subarray(0, read));
    } finally {
      fs.closeSync(file);
    }
  }

  /** 缩略图：PixelMap 等比缩到 320 长边；字符串路径直接拷贝（调用方保证已是小图）。
   *  v0.48.2 M5：先写 `thumb.jpg.tmp`，成功后再 rename；失败保留旧封面。 */
  private async writeThumb(thumb: PresetThumb, target: string): Promise<boolean> {
    const tmp = `${target}.tmp`;
    if (typeof thumb === 'string') {
      if (!this.exists(thumb)) return false;
      try {
        fs.copyFileSync(thumb, tmp);
        fs.renameSync(tmp, target);
        return true;
      } catch (error) {
        this.removeFile(tmp);
        console.error(`${TAG} thumb copy FAILED ${messageOf(error)}`);
        return false;
      }
    }
    const info = thumb.getImageInfoSync();
    const width = info.size.width;
    const height = info.size.height;
    if (width <= 0 || height <= 0) return false;
    const factor = Math.min(1, PRESET_THUMB_LONG_EDGE / Math.max(width, height));
    let encoded: image.PixelMap = thumb;
    let scaled: image.PixelMap | null = null;
    try {
      if (factor < 1) {
        const buffer = new ArrayBuffer(thumb.getPixelBytesNumber());
        await thumb.readPixelsToBuffer(buffer);
        const copy = await image.createPixelMap(buffer, {
          size: { width: width, height: height },
          srcPixelFormat: info.pixelFormat,
          pixelFormat: info.pixelFormat,
          alphaType: image.AlphaType.OPAQUE,
          editable: true
        });
        copy.scaleSync(factor, factor);
        scaled = copy;
        encoded = copy;
      } else {
        // m11：源图长边已 ≤320 时也不能把**共享的 live PixelMap** 交给 packToFile ——
        // 编码期间编辑器可能继续往里渲染帧。先读像素建一份独立 copy。
        const buffer = new ArrayBuffer(thumb.getPixelBytesNumber());
        await thumb.readPixelsToBuffer(buffer);
        const copy = await image.createPixelMap(buffer, {
          size: { width: width, height: height },
          srcPixelFormat: info.pixelFormat,
          pixelFormat: info.pixelFormat,
          alphaType: image.AlphaType.OPAQUE,
          editable: true
        });
        scaled = copy;
        encoded = copy;
      }
      await this.packToPath(encoded, tmp);
      fs.renameSync(tmp, target);
      return true;
    } catch (error) {
      // 保留旧 thumb.jpg：tmp 清掉，target 未被 TRUNC 过。
      this.removeFile(tmp);
      console.error(`${TAG} thumb pack FAILED ${messageOf(error)}`);
      return false;
    } finally {
      if (scaled !== null) {
        try {
          scaled.release();
        } catch (error) {
          // 已释放
        }
      }
    }
  }

  private async packToPath(pixelMap: image.PixelMap, path: string): Promise<void> {
    const packer = image.createImagePacker();
    let file: fs.File | null = null;
    try {
      file = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      await packer.packToFile(pixelMap, file.fd, { format: 'image/jpeg', quality: THUMB_QUALITY });
    } finally {
      if (file !== null) fs.closeSync(file);
      await packer.release();
    }
  }

  private removeFile(path: string): void {
    try {
      fs.unlinkSync(path);
    } catch (error) {
      // 临时文件可能没建出来
    }
  }

  private exists(path: string): boolean {
    try {
      return fs.statSync(path).size >= 0;
    } catch (error) {
      return false;
    }
  }

  private isDir(path: string): boolean {
    try {
      return fs.statSync(path).isDirectory();
    } catch (error) {
      return false;
    }
  }

  private removeDir(path: string): void {
    try {
      fs.rmdirSync(path);
    } catch (error) {
      // 目录可能没建出来
    }
  }

  /** `presets/` 空了就删掉根目录，别在 filesDir 里留空壳。 */
  private pruneRoot(context: common.UIAbilityContext): void {
    const root = `${context.filesDir}/presets`;
    try {
      const names = fs.listFileSync(root);
      if (names.length === 0) fs.rmdirSync(root);
    } catch (error) {
      // 根目录不在 / 不可读：无需处理
    }
  }
}

let sharedService: PresetService | null = null;

/** 单例：同一个 filesDir，不需要每页各建一份。 */
export function presetService(): PresetService {
  if (sharedService === null) sharedService = new PresetService();
  return sharedService;
}
