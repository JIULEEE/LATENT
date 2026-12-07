/**
 * 做什么：生产级用户偏好的持久化读写与冷启动 AppStorage 统一回填。
 * 依赖谁：@kit.ArkData(preferences)、@kit.AbilityKit(common)、@kit.PerformanceAnalysisKit(hilog)、
 *         model/colorSpace、model/imageBudget、services/systemBars。
 * 被谁用：EntryAbility（冷启动统一回填）、debugService（兼容转发）、imageService（导入上限委托）、S6Settings 等。
 *
 * ★ 严禁 import `liblatent.so`、`engineService`、`imageService`：冷启动期间必须保持纯轻量。
 * ★ 兼容红线：沿用既有 preferences 库名 `'latent_debug'` 与 `IMPORT_PREFS_STORE`（`'latent_import'`）
 *   及全部既有键名，确保覆盖升级不丢失用户已保存的偏好。
 */
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { normalizeSpace } from '../model/colorSpace';
import { IMPORT_LIMIT_PREF_KEY, IMPORT_PREFS_STORE, resolveImportLimit } from '../model/imageBudget';
import type { ImportLimit } from '../model/imageBudget';
import { APP_KEY } from '../model/appKeys';

const DOMAIN = 0xD005;
const TAG = 'LatentM1';

const STORE = 'latent_debug';
const KEY_24MP = 'allow24mp';
const KEY_STRIP = 'show_split_strip';
const KEY_KEEP_COPY = 'keep_export_copy';
const KEY_IMPORT_ORIGINAL = 'import_original';
const KEY_EXPERIMENTAL = 'experimental_ui';
const KEY_INPUT_SPACE = 'input_color_space';
const KEY_IMMERSIVE = 'immersive_fullscreen';
const KEY_PENDING_ASSETS = 'pending_gallery_assets';

/** 四步首用指南只看一次的键（v0.26.0）。 */
export const KEY_ONBOARDING = 'latent_onboarding_seen_v1';
/** v0.25.0 及以前的三步引导键；只读来迁移，不再写入。 */
const KEY_GUIDE_LEGACY = 'guide_done';

function settingsStore(context: common.UIAbilityContext): preferences.Preferences {
  return preferences.getPreferencesSync(context, { name: STORE });
}

function flushQuietly(prefs: preferences.Preferences): void {
  prefs.flush().catch((): void => {
    // 落盘失败只影响下次冷启动，不影响本次会话
  });
}

function readBool(context: common.UIAbilityContext, key: string, fallback: boolean): boolean {
  try {
    return settingsStore(context).getSync(key, fallback) as boolean;
  } catch (error) {
    return fallback;
  }
}

function writeBool(context: common.UIAbilityContext, key: string, value: boolean): void {
  try {
    const prefs = settingsStore(context);
    prefs.putSync(key, value);
    flushQuietly(prefs);
  } catch (error) {
    // 存不下也不影响本次会话
  }
}

/** 「允许高像素处理（24MP）」的持久化。 */
export function loadAllow24mp(context: common.UIAbilityContext): boolean {
  return readBool(context, KEY_24MP, false);
}

export function saveAllow24mp(context: common.UIAbilityContext, enabled: boolean): void {
  writeBool(context, KEY_24MP, enabled);
}

/** 编辑器分屏缩略图带的显隐（默认关）。 */
export function loadShowStrip(context: common.UIAbilityContext): boolean {
  return readBool(context, KEY_STRIP, false);
}

export function saveShowStrip(context: common.UIAbilityContext, on: boolean): void {
  writeBool(context, KEY_STRIP, on);
}

/** 「导出同时保留文件副本」的持久化（默认关）。 */
export function loadKeepExportCopy(context: common.UIAbilityContext): boolean {
  return readBool(context, KEY_KEEP_COPY, false);
}

export function saveKeepExportCopy(context: common.UIAbilityContext, enabled: boolean): void {
  writeBool(context, KEY_KEEP_COPY, enabled);
}

/** 「导入保留原图」旧布尔键（默认开），仅用于向三档导入上限迁移。 */
export function loadImportOriginal(context: common.UIAbilityContext): boolean {
  return readBool(context, KEY_IMPORT_ORIGINAL, true);
}

/**
 * 首用指南是否看过。看完或跳过都置 true —— 不反复打扰。
 * 旧键 `guide_done` 命中即迁移到新键：看过旧三步引导的用户升级后不会再被四步指南拦一次。
 */
export function loadOnboardingSeen(context: common.UIAbilityContext): boolean {
  try {
    const prefs = settingsStore(context);
    if (prefs.hasSync(KEY_ONBOARDING)) {
      return prefs.getSync(KEY_ONBOARDING, false) as boolean;
    }
    if (prefs.hasSync(KEY_GUIDE_LEGACY)) {
      const legacy = prefs.getSync(KEY_GUIDE_LEGACY, false) as boolean;
      prefs.putSync(KEY_ONBOARDING, legacy);
      prefs.deleteSync(KEY_GUIDE_LEGACY);
      flushQuietly(prefs);
      return legacy;
    }
    return false;
  } catch (error) {
    return false;
  }
}

export function saveOnboardingSeen(context: common.UIAbilityContext): void {
  writeBool(context, KEY_ONBOARDING, true);
}

/** 「实验性功能」总开关的持久化（默认开）：控制胶片边框 / 日期背印两组控件。 */
export function loadExperimentalUi(context: common.UIAbilityContext): boolean {
  return readBool(context, KEY_EXPERIMENTAL, true);
}

export function saveExperimentalUi(context: common.UIAbilityContext, enabled: boolean): void {
  writeBool(context, KEY_EXPERIMENTAL, enabled);
}

/** 「沉浸全屏」的持久化（默认关）。 */
export function loadImmersiveFullscreen(context: common.UIAbilityContext): boolean {
  return readBool(context, KEY_IMMERSIVE, false);
}

export function saveImmersiveFullscreen(context: common.UIAbilityContext, enabled: boolean): void {
  writeBool(context, KEY_IMMERSIVE, enabled);
}

/** 「输入色彩空间」的持久化，默认 `sRGB`。 */
export function loadInputSpace(context: common.UIAbilityContext): string {
  try {
    return settingsStore(context).getSync(KEY_INPUT_SPACE, 'sRGB') as string;
  } catch (error) {
    return 'sRGB';
  }
}

export function saveInputSpace(context: common.UIAbilityContext, id: string): void {
  try {
    const prefs = settingsStore(context);
    prefs.putSync(KEY_INPUT_SPACE, id);
    flushQuietly(prefs);
  } catch (error) {
    // 存不下也不影响本次会话
  }
}

/** 「建了资产但没写成功的空图库条目」清单（上限 20 条）。 */
export function loadPendingAssets(context: common.UIAbilityContext): string[] {
  try {
    const raw = settingsStore(context).getSync(KEY_PENDING_ASSETS, '') as string;
    if (raw.length === 0) return [];
    const parsed = JSON.parse(raw) as string[];
    return Array.isArray(parsed) ? parsed : [];
  } catch (error) {
    return [];
  }
}

export function savePendingAssets(context: common.UIAbilityContext, uris: string[]): void {
  try {
    const prefs = settingsStore(context);
    const kept = uris.length > 20 ? uris.slice(uris.length - 20) : uris;
    prefs.putSync(KEY_PENDING_ASSETS, kept.length === 0 ? '' : JSON.stringify(kept));
    flushQuietly(prefs);
  } catch (error) {
    // 存不下就只丢一次清理机会
  }
}

/**
 * 读持久化的导入上限三档（`memory | standard | original`）。
 * 没有新键时按老布尔键迁移；库名与键名均来自 `model/imageBudget`。
 */
export function loadImportLimit(context: common.UIAbilityContext, legacyOriginal: boolean): ImportLimit {
  try {
    const prefs = preferences.getPreferencesSync(context, { name: IMPORT_PREFS_STORE });
    const stored = prefs.getSync(IMPORT_LIMIT_PREF_KEY, '') as string;
    return resolveImportLimit(stored, legacyOriginal);
  } catch (error) {
    // 读不到就按迁移规则走，不影响本次会话
  }
  return resolveImportLimit('', legacyOriginal);
}

/** 持久化导入上限；失败不影响本次会话。 */
export function saveImportLimit(context: common.UIAbilityContext, limit: ImportLimit): void {
  try {
    const prefs = preferences.getPreferencesSync(context, { name: IMPORT_PREFS_STORE });
    prefs.putSync(IMPORT_LIMIT_PREF_KEY, limit);
    flushQuietly(prefs);
  } catch (error) {
    // 存不下也不影响本次会话
  }
}

/**
 * 冷启动统一回填：把所有持久化的生产配置一次性写进 AppStorage。
 * 页面只信任 AppStorage，新增持久化设置项必须在此处登记，避免重启丢值。
 */
export function hydrateSettingsToAppStorage(context: common.UIAbilityContext): void {
  AppStorage.setOrCreate<boolean>(APP_KEY.EXPERIMENTAL_UI, loadExperimentalUi(context));
  AppStorage.setOrCreate<string>(APP_KEY.INPUT_SPACE, normalizeSpace(loadInputSpace(context)));
  AppStorage.setOrCreate<boolean>(APP_KEY.IMMERSIVE_FULLSCREEN, loadImmersiveFullscreen(context));
  const legacyOriginal = loadImportOriginal(context);
  const limit = loadImportLimit(context, legacyOriginal);
  AppStorage.setOrCreate<string>('importLimit', limit);
  AppStorage.setOrCreate<boolean>('importOriginal', limit !== 'memory');
  hilog.info(DOMAIN, TAG, 'settings hydrated: importLimit=%{public}s', limit);
}
