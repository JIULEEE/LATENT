/**
 * 做什么：调试/导出开关的持久化：模拟渲染、允许高像素处理（24MP）。
 * 依赖谁：@kit.ArkData(preferences)。
 * 被谁用：EditorVM（读）、S6Settings（写）。
 *
 * 模拟器上 `spk_engine_create` 必然失败，成功路径（重印、撤销、进度条）在
 * 真机外无法验证。开关打开后 EditorVM 完全绕开 NAPI，用本地生成的渐变帧
 * 走同一条状态机。默认关，随卸载一起消失。
 */
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';

const STORE = 'latent_debug';
const KEY_MOCK = 'mock_render';
const KEY_24MP = 'allow24mp';
const KEY_STRIP = 'show_split_strip';
const KEY_KEEP_COPY = 'keep_export_copy';
const KEY_IMPORT_ORIGINAL = 'import_original';
const KEY_EXPERIMENTAL = 'experimental_ui';
const KEY_INPUT_SPACE = 'input_color_space';
const KEY_IMMERSIVE = 'immersive_fullscreen';
const KEY_PENDING_ASSETS = 'pending_gallery_assets';

function store(context: common.UIAbilityContext): preferences.Preferences {
  return preferences.getPreferencesSync(context, { name: STORE });
}

export function loadMockRender(context: common.UIAbilityContext): boolean {
  try {
    const prefs = store(context);
    return prefs.getSync(KEY_MOCK, false) as boolean;
  } catch (error) {
    return false;
  }
}

export function saveMockRender(context: common.UIAbilityContext, enabled: boolean): void {
  try {
    const prefs = store(context);
    prefs.putSync(KEY_MOCK, enabled);
    prefs.flush();
  } catch (error) {
    // 存不下也不影响本次会话
  }
}

/**
 * 「允许高像素处理（24MP）」的持久化。AppStorage 只在进程内有效，重启后必须从
 * preferences 把它捞回来，否则用户在设置里打开、下次开 App 又变回关。
 */
export function loadAllow24mp(context: common.UIAbilityContext): boolean {
  try {
    const prefs = store(context);
    return prefs.getSync(KEY_24MP, false) as boolean;
  } catch (error) {
    return false;
  }
}

export function saveAllow24mp(context: common.UIAbilityContext, enabled: boolean): void {
  try {
    const prefs = store(context);
    prefs.putSync(KEY_24MP, enabled);
    prefs.flush();
  } catch (error) {
    // 存不下也不影响本次会话
  }
}

/** 编辑器分屏缩略图带的显隐（默认关：用户 2026-11-04 明确说不想要它）。 */
export function loadShowStrip(context: common.UIAbilityContext): boolean {
  try {
    const prefs = store(context);
    return prefs.getSync(KEY_STRIP, false) as boolean;
  } catch (error) {
    return false;
  }
}

export function saveShowStrip(context: common.UIAbilityContext, on: boolean): void {
  try {
    const prefs = store(context);
    prefs.putSync(KEY_STRIP, on);
    prefs.flush();
  } catch (error) {
    // 存不下也不影响本次会话
  }
}

/**
 * 「导出同时保留文件副本」的持久化：图库写入成功后再额外写一份到
 * 应用内 staging 目录，方便 hdc 拉回验证。默认关（相册才是唯一用户可见出口）。
 */
export function loadKeepExportCopy(context: common.UIAbilityContext): boolean {
  try {
    const prefs = store(context);
    return prefs.getSync(KEY_KEEP_COPY, false) as boolean;
  } catch (error) {
    return false;
  }
}

export function saveKeepExportCopy(context: common.UIAbilityContext, enabled: boolean): void {
  try {
    const prefs = store(context);
    prefs.putSync(KEY_KEEP_COPY, enabled);
    prefs.flush();
  } catch (error) {
    // 存不下也不影响本次会话
  }
}

/**
 * 「导入保留原图」的持久化，**默认开**。
 *
 * 打开时按 24 MP 预算导入（真机实测 24 MP 峰值 2.71 GB 可用），关闭时按 12 MP。
 * 默认开的理由：缩过的图永远大不了——引擎 `full` 档就是会话里那份负片的分辨率，
 * 导入时缩一次，之后所有导出都跟着缩（真机首跑踩过：1318×1036 被放大成 1600）。
 */
export function loadImportOriginal(context: common.UIAbilityContext): boolean {
  try {
    const prefs = store(context);
    return prefs.getSync(KEY_IMPORT_ORIGINAL, true) as boolean;
  } catch (error) {
    return true;
  }
}

export function saveImportOriginal(context: common.UIAbilityContext, enabled: boolean): void {
  try {
    const prefs = store(context);
    prefs.putSync(KEY_IMPORT_ORIGINAL, enabled);
    prefs.flush();
  } catch (error) {
    // 存不下也不影响本次会话
  }
}

/** 四步首用指南只看一次的键（v0.26.0）。 */
export const KEY_ONBOARDING = 'latent_onboarding_seen_v1';
/** v0.25.0 及以前的三步引导键；只读来迁移，不再写入。 */
const KEY_GUIDE_LEGACY = 'guide_done';

/**
 * 首用指南是否看过。看完或跳过都置 true —— 不反复打扰。
 * 旧键 `guide_done` 命中即迁移到新键：看过旧三步引导的用户升级后不会再被四步指南拦一次。
 */
export function loadOnboardingSeen(context: common.UIAbilityContext): boolean {
  try {
    const prefs = store(context);
    if (prefs.hasSync(KEY_ONBOARDING)) {
      return prefs.getSync(KEY_ONBOARDING, false) as boolean;
    }
    if (prefs.hasSync(KEY_GUIDE_LEGACY)) {
      const legacy = prefs.getSync(KEY_GUIDE_LEGACY, false) as boolean;
      prefs.putSync(KEY_ONBOARDING, legacy);
      prefs.deleteSync(KEY_GUIDE_LEGACY);
      prefs.flush();
      return legacy;
    }
    return false;
  } catch (error) {
    return false;
  }
}

export function saveOnboardingSeen(context: common.UIAbilityContext): void {
  try {
    const prefs = store(context);
    prefs.putSync(KEY_ONBOARDING, true);
    prefs.flush();
  } catch (error) {
    // 存不下最多下次再看一遍，无害
  }
}

/**
 * 「实验性功能」总开关的持久化：胶片边框 / 日期背印两组控件受它控制。
 * 与 24MP 同理，AppStorage 只在进程内有效 —— 必须由 EntryAbility 冷启动时
 * 从 preferences 捞回来写进 AppStorage，否则用户打开后一重启又变回关。
 */
export function loadExperimentalUi(context: common.UIAbilityContext): boolean {
  try {
    const prefs = store(context);
    return prefs.getSync(KEY_EXPERIMENTAL, true) as boolean;
  } catch (error) {
    return true;
  }
}

export function saveExperimentalUi(context: common.UIAbilityContext, enabled: boolean): void {
  try {
    const prefs = store(context);
    prefs.putSync(KEY_EXPERIMENTAL, enabled);
    prefs.flush();
  } catch (error) {
    // 存不下也不影响本次会话
  }
}

/**
 * 「沉浸全屏」的持久化：打开后系统栏（状态栏 + 底部导航条）真的不画。
 *
 * ★ v0.30.1：默认 **false** —— 隐藏栏之后 `getWindowAvoidArea(TYPE_SYSTEM).topRect` 大概率归零，
 *   而 HDS 玻璃条（`avoidLayoutSafeArea: false`）正是靠那 39vp 才没贴到屏幕最上沿。
 *   所以栏的显隐是**用户可选**的观感项，不是默认行为；同理截屏不含状态栏也由用户自己承担。
 * 与 experimentalUi 同一个教训：必须落 preferences + EntryAbility 冷启动回填。
 */
export function loadImmersiveFullscreen(context: common.UIAbilityContext): boolean {
  try {
    const prefs = store(context);
    return prefs.getSync(KEY_IMMERSIVE, false) as boolean;
  } catch (error) {
    return false;
  }
}

export function saveImmersiveFullscreen(context: common.UIAbilityContext, enabled: boolean): void {
  try {
    const prefs = store(context);
    prefs.putSync(KEY_IMMERSIVE, enabled);
    prefs.flush();
  } catch (error) {
    // 存不下也不影响本次会话
  }
}

/**
 * 「导入 / 删除圆钮在哪只手」（v0.30.6，用户 m13727）的 AppStorage 键。
 * 值与 preferences 的 `fab_side` 同义（v0.30.7 起三态）：'auto' | 'left' | 'right'。
 * ★ 生效侧不存这里：这里只是**用户选择**，`auto` 时真实落位由 services/handSide.ets
 *   写进 `fabLeft` 布尔键。把识别结果写回本键会把「自动」吃成固定侧。
 */
export const FAB_SIDE_KEY = 'fabSide';
const KEY_FAB_SIDE = 'fab_side';

/**
 * 握持方式的持久化（v0.30.7 三态）：默认 `auto`（跟随握持手）。
 *
 * 为什么不直接存布尔：v0.30.7 起要加「自动」；键名保持不变，旧的 `right` / `left`
 * 原样可读，只是默认值从 `right` 变成 `auto`。
 */
export function loadFabSide(context: common.UIAbilityContext): string {
  try {
    const prefs = store(context);
    const raw = prefs.getSync(KEY_FAB_SIDE, 'auto') as string;
    if (raw === 'left' || raw === 'right') return raw;
    return 'auto';
  } catch (error) {
    return 'auto';
  }
}

export function saveFabSide(context: common.UIAbilityContext, side: string): void {
  try {
    const prefs = store(context);
    prefs.putSync(KEY_FAB_SIDE, side === 'left' ? 'left' : (side === 'right' ? 'right' : 'auto'));
    prefs.flush();
  } catch (error) {
    // 存不下：本次会话仍然生效
  }
}

/**
 * 「输入色彩空间」的持久化，默认 `sRGB`。
 *
 * 为什么需要用户手选：HarmonyOS 拿不到图片的 ICC profile（`image.PropertyKey` 没有色彩空间项），
 * 而 iPhone 拍的多是 Display P3，按 sRGB 读会明显发闷。详见 `model/colorSpace.ets` 文件头。
 * 与 experimentalUi 同样的教训：**用户设置必须落 preferences + EntryAbility 冷启动回填**，
 * 只写 AppStorage 的话重启就丢。
 */
export function loadInputSpace(context: common.UIAbilityContext): string {
  try {
    const prefs = store(context);
    return prefs.getSync(KEY_INPUT_SPACE, 'sRGB') as string;
  } catch (error) {
    return 'sRGB';
  }
}

export function saveInputSpace(context: common.UIAbilityContext, id: string): void {
  try {
    const prefs = store(context);
    prefs.putSync(KEY_INPUT_SPACE, id);
    prefs.flush();
  } catch (error) {
    // 存不下也不影响本次会话
  }
}

/**
 * 「建了资产但没写成功的空图库条目」清单。
 *
 * 为什么要跨启动留着：`createAsset` 的临时授权只在 SaveButton 点击的那几秒有效，
 * 而渲染要 2–35 s，失败时授权窗口早过了，当场删不掉。留到**下一次**点击（新的授权窗口）
 * 再补删，就不必为此申请 `WRITE_IMAGEVIDEO` 常驻权限。
 *
 * 上限 20 条：再多说明一直失败，留着也没意义，避免 preferences 无限增长。
 */
export function loadPendingAssets(context: common.UIAbilityContext): string[] {
  try {
    const prefs = store(context);
    const raw = prefs.getSync(KEY_PENDING_ASSETS, '') as string;
    if (raw.length === 0) return [];
    const parsed = JSON.parse(raw) as string[];
    return Array.isArray(parsed) ? parsed : [];
  } catch (error) {
    return [];
  }
}

export function savePendingAssets(context: common.UIAbilityContext, uris: string[]): void {
  try {
    const prefs = store(context);
    const kept = uris.length > 20 ? uris.slice(uris.length - 20) : uris;
    prefs.putSync(KEY_PENDING_ASSETS, kept.length === 0 ? '' : JSON.stringify(kept));
    prefs.flush();
  } catch (error) {
    // 存不下就只丢一次清理机会
  }
}
