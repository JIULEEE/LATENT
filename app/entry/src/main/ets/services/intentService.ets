/**
 * 做什么：解析外部入口（图库分享 / 文件管理器「打开方式」）带进来的 Want，取出**全部**图片 uri。
 * 依赖谁：@kit.AbilityKit（Want、wantConstant）。
 * 被谁用：entryability/EntryAbility（把结果写进 AppStorage）、pages/S1Home（取整批 uri 后逐张解码）。
 *
 * 只解析、不读文件、不解码：跨应用分享进来的 uri 只有在拿到授权的页面上下文里才稳定可读，
 * 解码也必须和相册导入共用同一条路径（见 S1Home.importExternalBatch）。
 */
import { Want, wantConstant } from '@kit.AbilityKit';

/** 图库「分享」的 action：@ohos.ability.wantConstant.d.ts ACTION_SEND_DATA。 */
const ACTION_SEND_DATA = 'ohos.want.action.sendData';
// 「打开方式」是 ohos.want.action.viewData，其余 action 也一律按 open 处理。

/**
 * 能接受的图片标准化数据类型，取自 @ohos.data.uniformTypeDescriptor.d.ts 的 UniformDataType。
 * 注意：本 SDK 的枚举里没有 webp / heif，所以只能按后缀兜底，不能写死 UTD。
 */
const IMAGE_TYPES: string[] = [
  'general.image',
  'general.jpeg',
  'general.png',
  'general.tiff',
  'general.raw-image',
  'general.gif',
  'com.microsoft.bmp',
  'com.adobe.photoshop-image'
];

/** want.type 不是图片类型时，再看 uri 后缀（有的文件管理器只给通配类型）。 */
const IMAGE_SUFFIXES: string[] = [
  '.jpg', '.jpeg', '.png', '.tif', '.tiff', '.dng', '.heic', '.heif', '.webp', '.bmp', '.gif',
  '.arw', '.cr2', '.nef', '.raf', '.orf', '.rw2'
];

export interface IncomingImage {
  /** 第一张（EntryAbility 只存这一个字符串，保持调用方不变）。 */
  uri: string;
  source: 'share' | 'open';
  /** 同一次 want 里的全部图片，顺序不变，已去重；不少于 1 张（B3）。 */
  uris: string[];
}

/**
 * 多选分享一次最多收几张。与 `module.json5` 的 `maxFileSupported: 9` 对齐：
 * 声明多少就收多少，声明之外的多余 uri 丢掉（导入链路另有 `MAX_IMPORT` 兜底）。
 */
const MAX_INCOMING = 9;

/**
 * 最近一次解析出来的整批 uri。
 *
 * 为什么要这个模块级变量：EntryAbility 只把 `incoming.uri`（第一张）写进 AppStorage，
 * 页面拿不到 `Want` 本身。解析与消费在同一个 ArkTS 进程/同一份模块实例里（AppStorage 也靠这一点），
 * 所以这里留一份整批，`S1Home.consumePendingImage()` 用 `takePendingUris()` 取走。
 */
let pendingUris: string[] = [];

/**
 * 取出整批待处理 uri（取走即清空）。
 * @param firstUri AppStorage 里的那张（已经处理过一次启动的兜底）
 */
export function takePendingUris(firstUri: string): string[] {
  const out: string[] = [];
  for (let i = 0; i < pendingUris.length; i++) {
    if (pendingUris[i].length > 0) out.push(pendingUris[i]);
  }
  pendingUris = [];
  if (out.length === 0 && firstUri.length > 0) out.push(firstUri);
  return out;
}

/**
 * 外部入口的 Want → 待处理图片（`uri` = 第一张，`uris` = 整批）。
 * 拿不到 uri 或明确不是图片时返回 null。
 */
export function parseIncoming(want: Want): IncomingImage | null {
  const all = pickUris(want);
  if (all.length === 0) {
    return null;
  }
  if (!isImage(want.type, all[0])) {
    return null;
  }
  pendingUris = all;
  return { uri: all[0], source: want.action === ACTION_SEND_DATA ? 'share' : 'open', uris: all };
}

/**
 * 整批 uri：优先 want.uri（单文件），再取 ability.params.stream（分享多选时的 file uri 数组）。
 *
 * B3：v0.34.1 之前这里只返回 `stream[0]`，而 `module.json5` 声明了 `maxFileSupported: 9` ——
 * 用户选 9 张分享，另外 8 张静默丢掉。声明了的数量必须真的收下。
 */
function pickUris(want: Want): string[] {
  const out: string[] = [];
  const direct = want.uri;
  if (direct !== undefined && direct.length > 0) out.push(direct);
  const params = want.parameters;
  if (params !== undefined) {
    // @ohos.app.ability.Want.d.ts:266 —— 「-ability.params.stream: File URIs to be authorized
    // to the target ability. The value is a file URI array of the string type.」
    pushStrings(params[wantConstant.Params.PARAMS_STREAM], out);
  }
  // 去重（同一个 uri 既在 want.uri 又在 stream 里的情况见过），并守住上限。
  const unique: string[] = [];
  for (let i = 0; i < out.length; i++) {
    const uri = out[i];
    if (uri.length === 0 || unique.indexOf(uri) >= 0) continue;
    unique.push(uri);
    if (unique.length >= MAX_INCOMING) break;
  }
  return unique;
}

/** stream 参数实际是 string[]，但不同来源偶尔给单个 string，两种都认。 */
function pushStrings(value: Object | undefined, out: string[]): void {
  if (value === undefined || value === null) {
    return;
  }
  if (typeof value === 'string') {
    if (value.length > 0) out.push(value);
    return;
  }
  if (Array.isArray(value)) {
    const list = value as string[];
    for (let i = 0; i < list.length; i++) {
      const item = list[i];
      if (typeof item === 'string' && item.length > 0) out.push(item);
    }
  }
}

/**
 * 是不是图片：want.type 说了算；没给 type 时交给 skill 过滤（能进来就说明匹配了图片 uri）；
 * 给了但不是图片类型（比如通配类型）时退回后缀判断。
 */
function isImage(type: string | undefined, uri: string): boolean {
  if (type === undefined || type.length === 0) {
    return true;
  }
  if (type.startsWith('image/')) {
    return true;
  }
  if (IMAGE_TYPES.indexOf(type) >= 0) {
    return true;
  }
  return hasImageSuffix(uri);
}

function hasImageSuffix(uri: string): boolean {
  const lower = uri.toLowerCase();
  for (let i = 0; i < IMAGE_SUFFIXES.length; i++) {
    if (lower.endsWith(IMAGE_SUFFIXES[i])) {
      return true;
    }
  }
  return false;
}
