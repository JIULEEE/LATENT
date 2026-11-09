/**
 * 做什么：读出随包携带的 ICC profile（`rawfile/spk/io/*.icc`），给导出用。
 * 依赖谁：@kit.LocalizationKit? 不需要；只用 resourceManager + model/iccInject。
 * 被谁用：services/exportService。
 *
 * ★ sRGB：`sRGB.icc`（Pillow/LittleCMS 生成，见同目录 README.txt）。
 * ★ Display P3：`DisplayP3.icc`（saucecontrol/Compact-ICC-Profiles 的
 *   `DisplayP3-v2-micro.icc`，MIT，原样随包 —— 不是运行时"造"的 profile）。
 *   Adobe RGB / ProPhoto 仓库里没有对应文件，返回 null（宁可没有标签也不谎报）。
 * ★ 读一次就缓存：profile 不到 4 KB，但导出是热路径，别每次都摸磁盘。
 */
import { common } from '@kit.AbilityKit';

const RAW_SRGB = 'spk/io/sRGB.icc';
const RAW_P3 = 'spk/io/DisplayP3.icc';

/** 一个 profile 的缓存槽：成功存字节，失败置 failed（避免每张图都重试）。 */
class ProfileSlot {
  private cache: Uint8Array | null = null;
  private failed: boolean = false;

  load(context: common.UIAbilityContext, path: string): Uint8Array | null {
    if (this.cache !== null) {
      return this.cache;
    }
    if (this.failed) {
      return null;
    }
    try {
      const raw = context.resourceManager.getRawFileContentSync(path);
      const bytes = new Uint8Array(raw.buffer.slice(raw.byteOffset, raw.byteOffset + raw.byteLength));
      // 合法 ICC 头必然以 `acsp` 标识（偏移 36）+ 首 4 字节声明总长。
      if (bytes.length < 128 || bytes.length > 4 * 1024 * 1024) {
        this.failed = true;
        return null;
      }
      const declared = (bytes[0] << 24) | (bytes[1] << 16) | (bytes[2] << 8) | bytes[3];
      if (declared !== bytes.length) {
        this.failed = true;
        return null;
      }
      this.cache = bytes;
      return this.cache;
    } catch (error) {
      this.failed = true;
      return null;
    }
  }

  reset(): void {
    this.cache = null;
    this.failed = false;
  }
}

const srgbSlot = new ProfileSlot();
const p3Slot = new ProfileSlot();

/** 取 sRGB ICC 字节；读不到返回 null（导出照常进行，只是不带 ICC）。 */
export function srgbProfile(context: common.UIAbilityContext): Uint8Array | null {
  return srgbSlot.load(context, RAW_SRGB);
}

/** 取 Display P3 ICC 字节；读不到返回 null。 */
export function displayP3Profile(context: common.UIAbilityContext): Uint8Array | null {
  return p3Slot.load(context, RAW_P3);
}

/**
 * 按工作色域取对应 profile。只有仓库里真有 profile 的两个色域会给字节，
 * 其它色域返回 null —— 贴错标签比不带标签更糟。
 */
export function profileForSpace(context: common.UIAbilityContext, space: string): Uint8Array | null {
  if (space === 'sRGB') {
    return srgbProfile(context);
  }
  if (space === 'Display P3') {
    return displayP3Profile(context);
  }
  return null;
}

/** 测试/诊断用：清掉缓存。 */
export function resetIccCache(): void {
  srgbSlot.reset();
  p3Slot.reset();
}

/** 把字节转成可交给 `fs.writeSync` / NAPI 的 ArrayBuffer（避免 subarray 视图问题）。 */
export function toBuffer(bytes: Uint8Array): ArrayBuffer {
  const copy = new ArrayBuffer(bytes.length);
  new Uint8Array(copy).set(bytes);
  return copy;
}
