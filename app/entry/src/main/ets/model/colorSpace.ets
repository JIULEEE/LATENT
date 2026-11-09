/**
 * 输入色彩空间：**只能手选，不能自动识别**。
 *
 * 为什么不能自动识别（这条是查过 SDK 的结论，不是偷懒）：
 * HarmonyOS `image.PropertyKey` 枚举只暴露 `BitsPerSample / Orientation / ImageLength /
 * ImageWidth / GPS*`（`@ohos.multimedia.image.d.ts:560-620`），**没有色彩空间**，
 * 因此拿不到 JPEG 的 ICC profile 名字。旧的 `getImageProperty(key: string)` 重载
 * 自 API 11 起已废弃。→ 无法从文件读出色域。
 *
 * 为什么必须能选：iPhone 拍的 HEIC/JPEG 多为 **Display P3**，桌面截图多为 sRGB。
 * 引擎按 `io.input_color_space` 做 RGB↔XYZ 换算（`colour.cpp` 的 `cctf_table()` 与
 * blob 里的 `colour/cs/<name>/...`），把 P3 当 sRGB 读会让高饱和红/绿**变暗发闷**
 * ——这是真机上能被用户看出来的偏差，不是理论问题。
 *
 * 名字必须与引擎逐字一致（引擎按名在 blob 里查表，查不到就报错），
 * 所以本文件的 `id` 由 `engine-ohos/tests/arkts/colorSpace.test.mjs`
 * 对着 `colour.cpp` 的源码做断言，改错名字单测立刻红。
 */

/** 一个可选输入色彩空间。`id` 就是发给引擎的字符串。 */
export interface ColorSpaceOption {
  id: string;
  /** 设置页显示的中文短名 */
  label: string;
  /** 一行解释，说明"什么照片属于这一类" */
  note: string;
  /** 是否是显示设备的原生宽色域（用于文案"更艳"） */
  wide: boolean;
}

/**
 * 顺序 = 常见程度：sRGB 永远排第一且是默认。
 * 只列 4 个：引擎虽支持 BT.2020/ACES，但手机相册里不会出现，
 * 列出来只会让用户困惑（PRD FR-12「设置项必须可判断该选哪个」）。
 */
export const INPUT_SPACES: ColorSpaceOption[] = [
  {
    id: 'sRGB',
    label: 'sRGB',
    note: '安卓截图、多数网页图、老照片',
    wide: false
  },
  {
    id: 'Display P3',
    label: 'Display P3',
    note: 'iPhone 拍摄的照片、部分新机型',
    wide: true
  },
  {
    id: 'Adobe RGB (1998)',
    label: 'Adobe RGB',
    note: '相机拍的 Adobe RGB、部分相机直出',
    wide: true
  },
  {
    id: 'ProPhoto RGB',
    label: 'ProPhoto',
    note: 'Lightroom 导出的 ProPhoto 图',
    wide: true
  }
];

/** 默认值：sRGB。选错的代价是「整幅偏红/偏艳」（不是偏一点），所以保守取 sRGB。 */
export const DEFAULT_INPUT_SPACE: string = 'sRGB';

/** 输出色彩空间固定 sRGB：屏幕是 sRGB，导出 JPEG 也按 sRGB 写，不在这一层做转换。 */
export const OUTPUT_COLOR_SPACE: string = 'sRGB';

/** 这个名字引擎认不认。 */
export function isSupportedSpace(id: string): boolean {
  for (const option of INPUT_SPACES) {
    if (option.id === id) return true;
  }
  return false;
}

/**
 * 把任意来路的值（preferences 里过期字符串、老版本写的空值）收敛成合法 id。
 * **不允许把未知名字透传给引擎**——引擎会整次渲染失败，用户只看到"显影失败"。
 */
export function normalizeSpace(raw: string | undefined | null): string {
  if (raw === undefined || raw === null) return DEFAULT_INPUT_SPACE;
  const text = raw.trim();
  if (text.length === 0) return DEFAULT_INPUT_SPACE;
  return isSupportedSpace(text) ? text : DEFAULT_INPUT_SPACE;
}

/** 设置页按钮上的短名。 */
export function spaceLabel(id: string): string {
  const safe = normalizeSpace(id);
  for (const option of INPUT_SPACES) {
    if (option.id === safe) return option.label;
  }
  return DEFAULT_INPUT_SPACE;
}

/** 设置页副标题：解释"当前选的是什么照片"。 */
export function spaceNote(id: string): string {
  const safe = normalizeSpace(id);
  for (const option of INPUT_SPACES) {
    if (option.id === safe) return option.note;
  }
  return INPUT_SPACES[0].note;
}

/**
 * 一句人话提醒，挂在选择器底部（v0.28.0）。
 * 为什么必须提醒：选错不是「稍微偏一点」，而是整幅偏红/偏艳——sRGB 数据按 ProPhoto 解码时
 * 纯红的线性 R 会到 2.03（sRGB 上限 1.0），R 顶死、肤色糊成一片，用户原话是「图片这么红」。
 */
export const SPACE_MISMATCH_HINT: string = '选错会整体偏红或偏艳，要和照片的实际色域一致';

/**
 * 下一个色域。v0.28.0 起设置页改成四选一列表（不再让用户点三次才知道自己在哪档），
 * 这里保留是给 `engine-ohos/tests/arkts/colorSpace.test.mjs` 的离线回归用。
 */
export function nextSpace(id: string): string {
  const safe = normalizeSpace(id);
  for (let i = 0; i < INPUT_SPACES.length; i++) {
    if (INPUT_SPACES[i].id === safe) {
      return INPUT_SPACES[(i + 1) % INPUT_SPACES.length].id;
    }
  }
  return DEFAULT_INPUT_SPACE;
}

/**
 * 切了档之后要不要重建会话（v0.28.0）。
 * 为什么要抽成纯函数：这是「切档后画面不变」这次 bug 的判定核心，放进 UI/VM 里
 * 就没法离线回归（`engine-ohos/tests/arkts` 只能跑无 @kit import 的纯函数）。
 * 参数都是调用方从 AppStorage/会话状态里取好的值，函数自身不读全局。
 */
export function needsSpaceRebuild(sessionSpace: string, desired: string,
                                  sessionOpen: boolean, mock: boolean): boolean {
  if (mock) return false;
  if (!sessionOpen) return false;
  return normalizeSpace(desired) !== normalizeSpace(sessionSpace);
}

/** 是否为宽色域（文案用）。 */
export function isWideSpace(id: string): boolean {
  const safe = normalizeSpace(id);
  for (const option of INPUT_SPACES) {
    if (option.id === safe) return option.wide;
  }
  return false;
}
