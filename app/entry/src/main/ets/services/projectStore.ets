/**
 * 做什么：项目库（FR-23）。每张照片一个目录 `filesDir/projects/<id>/`，四个文件：
 *         `source.jpg`（导入时按像素预算缩过的原图）、`thumb.jpg`（480 长边，网格用）、
 *         `recipe.json`（配方元数据）、`preview.jpg`（可选，最近一次成片）。
 * 依赖谁：@kit.CoreFileKit、@kit.ImageKit、services/logService、model/printParams、model/shootParams。
 * 被谁用：pages/S1Home（列表/导入/删除/分享）、pages/S2Editor + viewmodels/EditorVM（恢复/存配方）。
 *
 * 首页冷启动只读 `recipe.json` + 拼缩略图路径，**不解码原图**（FR-23 验收 ⑥：50 张 ≤600 ms）。
 * 上限 50，超出时 `createProject` 抛 `PROJECT_LIMIT` 错误码，**不自动删**（用户的东西不能替他扔）。
 */

import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { fileIo as fs, hash } from '@kit.CoreFileKit';
import { PrintParams, normalizePrint, printCorrections } from '../model/printParams';
import { ShootParams, normalizeShoot, shootCorrections } from '../model/shootParams';
import { FrameParams, NEUTRAL_FRAME, normalizeFrame } from '../model/frameParams';
import {
  CurvesParams,
  GradeParams,
  HslParams,
  LggParams,
  parseCurves,
  parseGrade,
  parseHsl,
  parseLgg
} from '../model/gradeParams';
import { GeometryParams, parseGeometry } from '../model/geometryParams';
import { LocalAdjustParams, normalizeLocalAdjust } from '../model/localAdjust';
import { LogService } from './logService';
import type { SourceExif } from './exifReader';
import { parseExifDateTime } from '../model/photoGroups';
import { DRAFT_VERSION, DraftMeta } from '../model/draftPolicy';
import { keepSourceFields } from '../model/recipeSource';
import type { RawWb } from '../model/rawGuard';

/** 项目数上限（FR-23）。 */
export const PROJECT_LIMIT = 50;
/** 孤儿目录的「保鲜期」：一分钟内动过的目录不当孤儿删（见 `sweepOrphans`）。 */
const ORPHAN_MIN_AGE_MS = 60_000;
/** 超限错误码：`Error.message` 以它开头，UI 用 `isProjectLimitError` 判断。 */
export const PROJECT_LIMIT_CODE = 'PROJECT_LIMIT';

/** 网格缩略图长边。 */
const THUMB_LONG_EDGE = 480;
const THUMB_QUALITY = 85;
/** source.jpg：像素预算内的高质量副本，进编辑器时只解码它，不再碰相册原图。 */
const SOURCE_QUALITY = 92;
/** preview.jpg：首页卡片显示成片、长按「分享」也用它，1600 长边够看又不会让网格解码变慢。 */
const PREVIEW_LONG_EDGE = 1600;
const PREVIEW_QUALITY = 85;
const ID_ALPHABET = 'abcdefghijklmnopqrstuvwxyz0123456789';

/** v0.54.0 / #51：`draft.json` 的结构 = 元数据 + 一份完整配方快照。 */
export interface DraftFile {
  meta: DraftMeta;
  recipe: Recipe;
}

/** 一个项目的配方。`print` / `shoot` 直接复用引擎侧类型，避免两套字段名。 */
export interface Recipe {
  filmId: string;
  paperId: string;
  print: PrintParams;
  shoot: ShootParams;
  /** 边框 / 日期背印（v0.7.0 起）；老 recipe.json 没有这个键，读回来按中性补齐。 */
  frame?: FrameParams;
  /**
   * 调色层六滑杆（v0.35.0 / FR-105①）：中性 = 六个 0。
   * 老 recipe.json 没有这个键 → `parseGrade` 补中性，**不能**让它报错（FR-105 验收）。
   */
  grade?: GradeParams;
  /**
   * LGG 三色轮 9 参数（v0.38.0 / Sprint B2-1）：中性 = lift 0 / gamma 1 / gain 1。
   * 老 recipe.json 没有这个键 → `parseLgg` 补中性，**不能**让它报错（与 `grade` 同一条约定）。
   */
  lgg?: LggParams;
  /**
   * 曲线（v0.39.0 / Sprint B2-2）：四条通道各 5 个固定控制点，中性 = y = x。
   * 老 recipe.json 没有这个键 → `parseCurves` 补中性，**不能**报错（与 `grade`/`lgg` 同一条约定）。
   */
  curves?: CurvesParams;
  /**
   * HSL 八带（v0.41.0 / Sprint B2-3）：8 个带 × 色相/饱和/明度，中性 = 24 个 0。
   * 老 recipe.json 没有这个键 → `parseHsl` 补中性，**不能**报错（与 `grade`/`lgg`/`curves` 同一条约定）。
   * ★ v0.41.0 顺带补了 `lgg` 的不对称：三层参数从此在「建项 / 保存 / 恢复」三处都齐。
   */
  hsl?: HslParams;
  /**
   * 几何层（v0.37.0 / FR-107）：旋转 / 镜像 / 裁切，对应引擎八条 `io.geometry.*`。
   * 老 recipe.json 没有这个键 → `parseGeometry` 补中性，**不能**报错；也不写进
   * `set_params`（中性 = 引擎默认值，写与不写像素一致，见 A4）。
   */
  geometry?: GeometryParams;
  /** 局部调整（LOCAL 层）：老 recipe.json 缺这个键 → 补中性，不报错、不改写盘。 */
  localAdjust?: LocalAdjustParams;
  /**
   * v0.54.0 审计 A6：用户手动调过 C/M/Y 中性滤镜。true 时 print.*_filter_neutral 是用户值，
   * 开会话 / 换相纸后要补发；false（老配方缺省）= 跟着引擎按相纸查表的值走。
   */
  neutralManual?: boolean;
  /**
   * v0.54.0 审计 A9：「一键测量场景」解出来的宽容度曲线（norm / knee / max_lift 四键的 JSON 片段）。
   * 原来只活在内存里：重开工程、批量导出、配方预览都按默认曲线算，效果与编辑时不同。
   * 缺省 = 没测过（用引擎默认曲线）。
   */
  latitudeCurve?: string;
  sourceWidth: number;
  sourceHeight: number;
  /**
   * 源图内部位深（v0.18.0 起）：16 = 导入的是 16bit TIFF，项目里有 `source.tif`，
   * 打开时要走 `prepareTiff` 重新解码，而不是解开 8bit 的 `source.jpg`。
   * 老 recipe.json 没有这个键 → undefined，按 8 处理。
   */
  sourceBits?: number;
  /**
   * 源图拍摄参数（v0.49.0 / 源图 EXIF 保留）：导入时从原图 APP1 读出。
   * 老 recipe.json 没有这个键 → undefined，导出时回落到 `readExifFromSource` 或默认值。
   */
  sourceExif?: SourceExif;
  /** 原图在图库/文件系统的 uri，仅记录不复制；老项目为 undefined。 */
  sourceUri?: string;
  /**
   * G9（v0.60.0）：true = `source.tif` 里其实是相机 RAW 字节，重新打开 / 改白平衡时
   * 必须走 `prepareRaw` 而不是 16bit TIFF 解码器。老项目没有这个键 → undefined，
   * 打开时由 `prepareTiff` 的「按内容回退」发现并补写。
   */
  sourceRaw?: boolean;
  /**
   * G9：RAW 解码白平衡。temp=0 / 缺省 = 沿用相机白平衡（旧项目与老版本行为一致）。
   */
  rawWb?: RawWb;
  /**
   * v0.55.0 leftover / 项 3：「16bit 旧片门裁切」一次性迁移已做过（值 = `GATE_CROP_MIGRATION`）。
   * 有值就不再识别（无论当时清没清），之后用户或新代码再写出同值裁切也不会被动。老项目为 undefined。
   */
  gateCropMigrated?: number;
  /**
   * `source.jpg` 的字节数与 SHA-256（v0.54.0）：首页用它判「内容完全相同的重复导入」，
   * 重复副本不参与 ×N 连拍分组。老 recipe.json 没有这两个键 → 按「不知道」处理。
   */
  sourceBytes?: number;
  sourceHash?: string;
  createdAt: number;
  updatedAt: number;
}

/** 首页网格只需要元数据：不碰原图、不解码。 */
export interface ProjectMeta {
  id: string;
  filmId: string;
  paperId: string;
  thumbPath: string;
  /** 空串 = 还没导出过成片。 */
  previewPath: string;
  createdAt: number;
  updatedAt: number;
  sourceWidth: number;
  sourceHeight: number;
  /**
   * 拍摄时间（epoch ms），来自 `sourceExif.dateTime`（JPEG APP1 的 DateTimeOriginal）。
   * 0 = 没有拍摄时间：TIFF/RAW 目前不读 EXIF（见 `155-透视与多帧方案.md` §B1），老项目也没有。
   * 首页「同组多帧」只对 `shotAt > 0` 且相邻 ≤1.5s 的真连拍出 ×N（见 model/photoGroups）。
   */
  shotAt: number;
  /** `source.jpg` 字节数；0 = 老项目没有记录。 */
  sourceBytes: number;
  /** `source.jpg` 的 SHA-256；空串 = 老项目没有记录。 */
  sourceHash: string;
}

/** `loadProject` 的产物：元数据 + 完整配方。 */
export interface LoadedProject {
  meta: ProjectMeta;
  recipe: Recipe;
}

/** 超限判定：错误码放在 message 前缀里（ArkTS 的 Error 没有 code 字段）。 */
export function isProjectLimitError(error: Error): boolean {
  return error.message.startsWith(PROJECT_LIMIT_CODE);
}

export class ProjectStore {
  private root: string;
  private logPath: string;

  constructor(context: common.UIAbilityContext, logPath: string = '') {
    this.root = `${context.filesDir}/projects`;
    this.logPath = logPath;
  }

  /** 数据根目录，报告与排查用。 */
  get rootDir(): string {
    return this.root;
  }

  /** 项目数（只数目录，不读文件）。 */
  async countProjects(): Promise<number> {
    try {
      const names: string[] = fs.listFileSync(this.root);
      let count = 0;
      for (const name of names) {
        if (this.isDir(`${this.root}/${name}`)) count++;
      }
      return count;
    } catch (error) {
      // 目录还不存在 = 0 个项目
      return 0;
    }
  }

  /** 按 `updatedAt` 倒序。只读 recipe.json 元数据 + 拼缩略图路径。 */
  async listProjects(): Promise<ProjectMeta[]> {
    let names: string[] = [];
    try {
      names = fs.listFileSync(this.root);
    } catch (error) {
      return [];
    }
    const list: ProjectMeta[] = [];
    for (const name of names) {
      if (!this.isDir(`${this.root}/${name}`)) continue;
      const recipe = this.readRecipe(name);
      if (recipe === null) continue;
      list.push(this.metaOf(name, recipe));
    }
    list.sort((a: ProjectMeta, b: ProjectMeta) => b.updatedAt - a.updatedAt);
    return list;
  }

  /**
   * 新建项目：写 source.jpg + thumb.jpg + recipe.json。
   * `buffer` 是 `prepareImage()` 出来的 RGBA8（已按像素预算缩过），宽高同 `prepared`。
   */
  async createProject(
    buffer: ArrayBuffer,
    width: number,
    height: number,
    recipe: Recipe,
    sourceTifPath: string = ''
  ): Promise<ProjectMeta> {
    if (width <= 0 || height <= 0) throw new Error('图片尺寸无效');
    const count = await this.countProjects();
    if (count >= PROJECT_LIMIT) {
      throw new Error(`${PROJECT_LIMIT_CODE}: 已达 ${PROJECT_LIMIT} 张上限，请先删除旧项目`);
    }
    const id = this.newId();
    const dir = this.dir(id);
    fs.mkdirSync(dir, true);
    // M7：目录建好之后的任何一步失败，都要把这个半成品目录删掉。
    // 留下的目录没有 recipe.json：`listProjects` 会跳过它（看不见），`deleteProject` 也够不着它
    // （没有入口），于是永久占着空间——这正是 v0.34.1 审查发现的「孤儿目录」。
    try {
      const sourcePath = `${dir}/source.jpg`;
      const thumbPath = `${dir}/thumb.jpg`;
      // 16bit 源另存一份原文件：`source.jpg` 只是预览，重新打开项目时要用它重建
      // 线性缓冲。拷贝（不是移动）——原文件可能是用户相册里的东西。
      const tifPath = `${dir}/source.tif`;
      if (sourceTifPath.length > 0) fs.copyFileSync(sourceTifPath, tifPath);
      const started = Date.now();
      let pixelMap: image.PixelMap | null = null;
      try {
        pixelMap = image.createPixelMapSync(buffer, {
          size: { width: width, height: height },
          srcPixelFormat: image.PixelMapFormat.RGBA_8888,
          pixelFormat: image.PixelMapFormat.RGBA_8888,
          alphaType: image.AlphaType.OPAQUE,
          editable: false
        });
        await this.packToPath(pixelMap, sourcePath, SOURCE_QUALITY);
      } finally {
        if (pixelMap !== null) {
          try {
            pixelMap.release();
          } catch (error) {
            // 已经释放
          }
        }
      }
      // 缩略图从刚落盘的 source.jpg 解码：峰值内存只多一份 480 长边的小图。
      await this.writeThumb(sourcePath, thumbPath);
      const now = Date.now();
      const stored: Recipe = {
        filmId: recipe.filmId,
        paperId: recipe.paperId,
        print: recipe.print,
        shoot: recipe.shoot,
        frame: recipe.frame ?? NEUTRAL_FRAME,
        grade: parseGrade(recipe.grade),
        lgg: parseLgg(recipe.lgg),
        curves: parseCurves(recipe.curves),
        hsl: parseHsl(recipe.hsl),
        geometry: parseGeometry(recipe.geometry),
        localAdjust: normalizeLocalAdjust(recipe.localAdjust),
        sourceWidth: width,
        sourceHeight: height,
        // 落盘时才写：8bit 项目不写这个键，老版本读回来行为不变。
        sourceBits: recipe.sourceBits !== undefined ? recipe.sourceBits : 8,
        // 老项目/无 EXIF 的源图不写这两个键（JSON.stringify 会跳过 undefined）。
        sourceExif: recipe.sourceExif,
        sourceUri: recipe.sourceUri,
        // G9：RAW 标记与白平衡跟着项目走。非 RAW 不写这两个键（行为与旧版本一致）。
        sourceRaw: recipe.sourceRaw === true ? true : undefined,
        rawWb: recipe.sourceRaw === true ? recipe.rawWb : undefined,
        // v0.54.0：内容指纹，首页用来把「重复导入」从 ×N 里剔掉。
        sourceBytes: this.sizeOf(sourcePath),
        sourceHash: await this.hashOf(sourcePath),
        createdAt: recipe.createdAt > 0 ? recipe.createdAt : now,
        updatedAt: now
      };
      this.writeRecipe(id, stored);
      LogService.append(this.logPath, 'project',
        `create id=${id} ${width}x${height} film=${stored.filmId} paper=${stored.paperId} ` +
          `source=${this.sizeOf(sourcePath)} thumb=${this.sizeOf(thumbPath)} ` +
          `tif=${sourceTifPath.length > 0 ? this.sizeOf(tifPath) : 0} ` +
          `bits=${stored.sourceBits ?? 8} ms=${Date.now() - started}`);
      return this.metaOf(id, stored);
    } catch (error) {
      this.removeDir(dir);
      const reason = error instanceof Error ? error.message : `${error}`;
      LogService.append(this.logPath, 'project', `create FAILED id=${id} rolled-back error=${reason}`);
      throw (error instanceof Error ? error : new Error(reason));
    }
  }

  /** 读元数据 + 配方；recipe.json 缺失或损坏时返回 null（列表里就当它不存在）。 */
  async loadProject(id: string): Promise<LoadedProject | null> {
    const recipe = this.readRecipe(id);
    if (recipe === null) return null;
    return { meta: this.metaOf(id, recipe), recipe: recipe };
  }

  /** 写配方并刷新 `updatedAt`。`createdAt` 以盘上的为准（调用方传 0 即可）。 */
  async saveRecipe(id: string, recipe: Recipe): Promise<void> {
    const existing = this.readRecipe(id);
    let createdAt = recipe.createdAt;
    if (createdAt <= 0) {
      createdAt = existing !== null ? existing.createdAt : Date.now();
    }
    // 调用方（EditorVM / 批量套配方 / 首页多选套配方）只带配方字段，不一定带「这张照片是谁」
    // 的那几项（位深 / EXIF / 原始 uri / 内容指纹）；没带就从盘上补，不能冲掉。
    const kept = keepSourceFields(recipe, existing);
    const next: Recipe = {
      filmId: recipe.filmId,
      paperId: recipe.paperId,
      print: recipe.print,
      shoot: recipe.shoot,
      frame: recipe.frame ?? NEUTRAL_FRAME,
      grade: parseGrade(recipe.grade),
      lgg: parseLgg(recipe.lgg),
      curves: parseCurves(recipe.curves),
      hsl: parseHsl(recipe.hsl),
      geometry: parseGeometry(recipe.geometry),
      localAdjust: normalizeLocalAdjust(recipe.localAdjust),
      neutralManual: recipe.neutralManual === true,
      latitudeCurve: recipe.latitudeCurve,
      sourceWidth: recipe.sourceWidth,
      sourceHeight: recipe.sourceHeight,
      // v0.48.0 / C1-d：批量套配方会重写 recipe.json；sourceBits 丢了，16bit/RAW 项目
      // 下次打开会退回 8bit source.jpg，线性缓冲白丢。这里原样保留。
      // v0.54.0 审计 A10：编辑器的 currentRecipe() 不带 sourceBits，原来这里直接写 undefined，
      // 16bit/RAW 工程编辑一次后再打开就退回 8bit source.jpg。没带就沿用盘上的值。
      // 回填规则在 model/recipeSource.ets#keepSourceFields：调用方给了用调用方的，没给沿用盘上的。
      sourceBits: kept.sourceBits,
      // v0.55.0 审计 3：这两项原来是「调用方给什么写什么」，批量套一次配方就把相机 EXIF /
      // 拍摄时间永久抹掉（shotAt 变 0，首页连拍分组消失）。现在与 sourceBits 同规则回填。
      sourceExif: kept.sourceExif,
      sourceUri: kept.sourceUri,
      // v0.54.0 内容指纹同理：重写配方不能让它丢失，否则重复导入又会被算进 ×N。
      sourceBytes: kept.sourceBytes,
      sourceHash: kept.sourceHash,
      // G9：批量套配方 / 编辑器保存时不能把 RAW 标记与白平衡冲掉（同 sourceBits 规则）。
      sourceRaw: kept.sourceRaw,
      rawWb: kept.rawWb,
      gateCropMigrated: kept.gateCropMigrated,
      createdAt: createdAt,
      updatedAt: Date.now()
    };
    this.writeRecipe(id, next);
    // v0.54.0 / #51：配方已经落盘，草稿就是过期的那一版，删掉。
    this.clearDraft(id);
    LogService.append(this.logPath, 'project',
      `save id=${id} film=${next.filmId} paper=${next.paperId}`);
  }

  /**
   * 写 `preview.jpg`：`buffer` 是导出链编好的 JPEG 字节，这里只缩到 1600 长边再落盘，
   * 首页卡片和长按「分享」都用它。返回路径。
   */
  async savePreview(id: string, buffer: ArrayBuffer): Promise<string> {
    const dir = this.dir(id);
    try {
      fs.mkdirSync(dir, true);
    } catch (error) {
      // 已存在
    }
    const path = `${dir}/preview.jpg`;
    let pixelMap: image.PixelMap | null = null;
    try {
      pixelMap = await this.decodeLongEdge(buffer, PREVIEW_LONG_EDGE);
      await this.packToPath(pixelMap, path, PREVIEW_QUALITY);
    } finally {
      if (pixelMap !== null) {
        try {
          pixelMap.release();
        } catch (error) {
          // 已经释放
        }
      }
    }
    LogService.append(this.logPath, 'project', `preview id=${id} bytes=${this.sizeOf(path)}`);
    return path;
  }

  /** 删项目：整个目录递归删（source/thumb/recipe/preview 一起没）。 */
  async deleteProject(id: string): Promise<void> {
    const dir = this.dir(id);
    try {
      fs.rmdirSync(dir);
      LogService.append(this.logPath, 'project', `delete id=${id}`);
    } catch (error) {
      LogService.append(this.logPath, 'project',
        `delete FAILED id=${id} error=${error instanceof Error ? error.message : `${error}`}`);
      throw new Error(`删除失败：${error instanceof Error ? error.message : `${error}`}`);
    }
  }

  // -------------------------------------------------------------------------
  // 内部：路径 / 读写 / 编码
  // -------------------------------------------------------------------------

  /**
   * M7：冷启动扫一遍孤儿目录（没有可读 `recipe.json` 的）。
   *
   * 为什么可以直接删：列表本来就不显示它们（`listProjects` 跳过 readRecipe=null），
   * 容量又按目录算——留着只会白占空间，用户既看不见也没入口删。
   * 只在打开首页时调一次（`S1Home.aboutToAppear`），不与正在进行中的导入交叉。
   *
   * `ORPHAN_MIN_AGE_MS`：刚 `mkdirSync` 但还没写完 `recipe.json` 的目录**长得和孤儿一模一样**，
   * 扫的时候正好撞上一次正在进行的导入就会把它删掉。所以只收「一分钟前就没动过」的目录。
   */
  async sweepOrphans(): Promise<number> {
    let names: string[] = [];
    try {
      names = fs.listFileSync(this.root);
    } catch (error) {
      return 0;
    }
    let removed = 0;
    const now = Date.now();
    for (const name of names) {
      if (name.length === 0) continue;
      const path = `${this.root}/${name}`;
      if (!this.isDir(path)) continue;
      if (this.readRecipe(name) !== null) continue;
      try {
        if (now - fs.statSync(path).mtime * 1000 < ORPHAN_MIN_AGE_MS) continue;
      } catch (error) {
        // 统计不到 mtime 就当它是新鲜的，留给下次
        continue;
      }
      this.removeDir(path);
      removed += 1;
    }
    if (removed > 0) {
      LogService.append(this.logPath, 'project', `sweep orphans=${removed}`);
    }
    return removed;
  }

  /** 递归删目录（尽力而为：失败只记日志，不回抛——回滚失败不能盖住原始错误）。 */
  private removeDir(path: string): void {
    try {
      fs.rmdirSync(path);
    } catch (error) {
      LogService.append(this.logPath, 'project',
        `rmdir FAILED path=${path} error=${error instanceof Error ? error.message : `${error}`}`);
    }
  }

  private dir(id: string): string {
    return `${this.root}/${id}`;
  }

  private newId(): string {
    let suffix = '';
    for (let i = 0; i < 4; i++) {
      suffix += ID_ALPHABET.charAt(Math.floor(Math.random() * ID_ALPHABET.length));
    }
    return `${Date.now().toString(36)}${suffix}`;
  }

  private isDir(path: string): boolean {
    try {
      return fs.statSync(path).isDirectory();
    } catch (error) {
      return false;
    }
  }

  private exists(path: string): boolean {
    try {
      return fs.statSync(path).size > 0;
    } catch (error) {
      return false;
    }
  }

  private sizeOf(path: string): number {
    try {
      return fs.statSync(path).size;
    } catch (error) {
      return 0;
    }
  }

  /** `source.jpg` 的 SHA-256（原生实现，不把整文件读进 ArkTS 内存）；失败返回空串。 */
  private async hashOf(path: string): Promise<string> {
    try {
      return await hash.hash(path, 'sha256');
    } catch (error) {
      return '';
    }
  }

  private metaOf(id: string, recipe: Recipe): ProjectMeta {
    const dir = this.dir(id);
    const previewPath = `${dir}/preview.jpg`;
    return {
      id: id,
      filmId: recipe.filmId,
      paperId: recipe.paperId,
      thumbPath: `${dir}/thumb.jpg`,
      previewPath: this.exists(previewPath) ? previewPath : '',
      createdAt: recipe.createdAt,
      updatedAt: recipe.updatedAt,
      sourceWidth: recipe.sourceWidth,
      sourceHeight: recipe.sourceHeight,
      shotAt: parseExifDateTime(recipe.sourceExif !== undefined ? recipe.sourceExif.dateTime : undefined),
      sourceBytes: recipe.sourceBytes ?? 0,
      sourceHash: recipe.sourceHash ?? ''
    };
  }

  private readRecipe(id: string): Recipe | null {
    const path = `${this.dir(id)}/recipe.json`;
    try {
      const text = fs.readTextSync(path);
      if (text.length === 0) return null;
      const parsed = JSON.parse(text) as Recipe;
      if (parsed.filmId === undefined || parsed.paperId === undefined) return null;
      if (parsed.print === undefined || parsed.shoot === undefined) return null;
      // v0.49.0 审查 B1/M10：读取侧唯一补齐入口。老工程缺 `overscan_pair` 等键时，
      // 以前会把 `"overscan_pair": undefined` 写进 set_params（非法 JSON，必失败）。
      // R6（v0.59.39）：静默修正留一条日志，便于排查「导入后参数变了」。
      const printFix = printCorrections(parsed.print);
      const shootFix = shootCorrections(parsed.shoot);
      if (printFix.length > 0 || shootFix.length > 0) {
        LogService.append(this.logPath, 'import',
          `recipe id=${id} print=${printFix} shoot=${shootFix}`);
      }
      parsed.print = normalizePrint(parsed.print);
      parsed.shoot = normalizeShoot(parsed.shoot);
      parsed.frame = normalizeFrame(parsed.frame ?? NEUTRAL_FRAME);
      parsed.grade = parseGrade(parsed.grade);
      parsed.lgg = parseLgg(parsed.lgg);
      parsed.curves = parseCurves(parsed.curves);
      parsed.hsl = parseHsl(parsed.hsl);
      parsed.geometry = parseGeometry(parsed.geometry);
      parsed.localAdjust = normalizeLocalAdjust(parsed.localAdjust);
      return parsed;
    } catch (error) {
      return null;
    }
  }

  private writeRecipe(id: string, recipe: Recipe): void {
    this.writeText(`${this.dir(id)}/recipe.json`, JSON.stringify(recipe));
  }

  /**
   * v0.54.0 / 卡片 #51：未提交编辑的草稿 `draft.json`（与 `recipe.json` 分开）。
   * `recipe` 是 EditorVM.currentRecipe() 的整份快照；`meta.baseUpdatedAt` 是写草稿时盘上配方的版本。
   * 写失败不抛：草稿丢了只是少一层保险，不能打断编辑。
   */
  saveDraft(id: string, recipe: Recipe, savedAt: number): void {
    try {
      const existing = this.readRecipe(id);
      const meta: DraftMeta = {
        version: DRAFT_VERSION,
        projectId: id,
        baseUpdatedAt: existing !== null ? existing.updatedAt : 0,
        savedAt: savedAt
      };
      const body: DraftFile = { meta: meta, recipe: recipe };
      this.writeText(`${this.dir(id)}/draft.json`, JSON.stringify(body));
    } catch (error) {
      LogService.append(this.logPath, 'draft',
        `write FAILED id=${id} error=${error instanceof Error ? error.message : `${error}`}`);
    }
  }

  /** 读草稿；缺失 / 损坏 / 结构不对一律返回 null（调用方按「没有草稿」处理）。 */
  loadDraft(id: string): DraftFile | null {
    try {
      const path = `${this.dir(id)}/draft.json`;
      if (!fs.accessSync(path)) return null;
      const text = fs.readTextSync(path);
      if (text.length === 0) return null;
      const parsed = JSON.parse(text) as DraftFile;
      if (parsed.meta === undefined || parsed.recipe === undefined) return null;
      const r = parsed.recipe;
      if (r.filmId === undefined || r.paperId === undefined || r.print === undefined || r.shoot === undefined) {
        return null;
      }
      // 与 readRecipe 同一套读取侧补齐：老字段缺失时补中性，不让 undefined 进 set_params。
      // R6（v0.59.39）：静默修正留一条日志。
      const printFix = printCorrections(r.print);
      const shootFix = shootCorrections(r.shoot);
      if (printFix.length > 0 || shootFix.length > 0) {
        LogService.append(this.logPath, 'import',
          `draft id=${id} print=${printFix} shoot=${shootFix}`);
      }
      r.print = normalizePrint(r.print);
      r.shoot = normalizeShoot(r.shoot);
      r.frame = normalizeFrame(r.frame ?? NEUTRAL_FRAME);
      r.grade = parseGrade(r.grade);
      r.lgg = parseLgg(r.lgg);
      r.curves = parseCurves(r.curves);
      r.hsl = parseHsl(r.hsl);
      r.geometry = parseGeometry(r.geometry);
      r.localAdjust = normalizeLocalAdjust(r.localAdjust);
      return parsed;
    } catch (error) {
      return null;
    }
  }

  /** 删草稿；不存在也算成功。 */
  clearDraft(id: string): void {
    try {
      const path = `${this.dir(id)}/draft.json`;
      if (fs.accessSync(path)) fs.unlinkSync(path);
    } catch (error) {
      LogService.append(this.logPath, 'draft',
        `clear FAILED id=${id} error=${error instanceof Error ? error.message : `${error}`}`);
    }
  }

  /** 草稿是否存在（首页 / 诊断用，不解析内容）。 */
  hasDraft(id: string): boolean {
    try {
      return fs.accessSync(`${this.dir(id)}/draft.json`);
    } catch (error) {
      return false;
    }
  }

  /**
   * v0.46.3：撤销历史独立文件 `history.json`。
   * 与 `recipe.json` 分开：30 步快照体积大，首页列表不需要读它；缺失/损坏返回空串。
   */
  readHistoryText(id: string): string {
    try {
      return fs.readTextSync(`${this.dir(id)}/history.json`);
    } catch (error) {
      return '';
    }
  }

  /** 写历史文件；失败不抛（历史丢失不应影响编辑/保存配方）。 */
  writeHistoryText(id: string, text: string): void {
    try {
      this.writeText(`${this.dir(id)}/history.json`, text);
    } catch (error) {
      LogService.append(this.logPath, 'history',
        `write FAILED id=${id} error=${error instanceof Error ? error.message : `${error}`}`);
    }
  }

  private writeText(path: string, text: string): void {
    const file = fs.openSync(path,
      fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    try {
      fs.writeSync(file.fd, text);
    } finally {
      fs.closeSync(file);
    }
  }

  /** 解码到目标长边（只缩不放）。 */
  private async decodeLongEdge(buffer: ArrayBuffer, longEdge: number): Promise<image.PixelMap> {
    const source = image.createImageSource(buffer);
    try {
      const info = await source.getImageInfo();
      const width = info.size.width;
      const height = info.size.height;
      const factor = Math.min(1, longEdge / Math.max(width, height));
      return await source.createPixelMap({
        desiredSize: {
          width: Math.max(1, Math.round(width * factor)),
          height: Math.max(1, Math.round(height * factor))
        }
      });
    } finally {
      await source.release();
    }
  }

  /** source.jpg → thumb.jpg（480 长边，quality 85）。 */
  private async writeThumb(sourcePath: string, thumbPath: string): Promise<void> {
    const file = fs.openSync(sourcePath, fs.OpenMode.READ_ONLY);
    let buffer: ArrayBuffer;
    try {
      const size = fs.statSync(sourcePath).size;
      buffer = new ArrayBuffer(size);
      fs.readSync(file.fd, buffer);
    } finally {
      fs.closeSync(file);
    }
    let pixelMap: image.PixelMap | null = null;
    try {
      pixelMap = await this.decodeLongEdge(buffer, THUMB_LONG_EDGE);
      await this.packToPath(pixelMap, thumbPath, THUMB_QUALITY);
    } finally {
      if (pixelMap !== null) {
        try {
          pixelMap.release();
        } catch (error) {
          // 已经释放
        }
      }
    }
  }

  /** 编码到文件（先截断，失败就删半截文件）。 */
  private async packToPath(
    pixelMap: image.PixelMap,
    path: string,
    quality: number
  ): Promise<number> {
    const packer = image.createImagePacker();
    const file = fs.openSync(path,
      fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    try {
      await packer.packToFile(pixelMap, file.fd, { format: 'image/jpeg', quality: quality });
      return fs.statSync(path).size;
    } catch (error) {
      try {
        fs.unlinkSync(path);
      } catch (inner) {
        // 文件可能还没建出来
      }
      throw new Error(error instanceof Error ? error.message : `${error}`);
    } finally {
      fs.closeSync(file);
      await packer.release();
    }
  }
}

let sharedStore: ProjectStore | null = null;

/** 单例：同一个 filesDir，不需要每页各建一份。 */
export function projectStore(context: common.UIAbilityContext, logPath: string = ''): ProjectStore {
  if (sharedStore === null) {
    sharedStore = new ProjectStore(context, logPath);
  }
  return sharedStore;
}
