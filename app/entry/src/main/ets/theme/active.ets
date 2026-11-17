/**
 * 做什么：皮肤「生效层」——把所选调色板逐字段写进 `tokens.ets#DARK` 这个活对象，
 *         并把选择记到 AppStorage（供页面刷新）与 preferences（跨启动保留）。
 * 依赖谁：@kit.AbilityKit（common）、@kit.ArkData（preferences）、theme/tokens、theme/palettes。
 * 被谁用：后续皮肤选择 UI；页面仍只读 `DARK.*`，不需要关心当前是哪套皮肤。
 *
 * ★ 现网默认 = 负片：启动时 `loadThemeId()` 读不到一律回落 'negative'，
 *   而 NEGATIVE 与 DARK 逐字段相等，所以默认视觉与行为零变化。
 * ★ ArkTS 严格模式：不用 Object.assign、不用动态索引、不写无类型对象字面量。
 */
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { DARK } from './tokens';
import type { ColorTokens, LiveTokens } from './tokens';
import { paletteOf, THEME_META, THEME_ORDER } from './palettes';
import type { ThemeId } from './palettes';

/** AppStorage 键：当前皮肤 id；rev 每次切换自增，页面靠它触发刷新。 */
const ID_KEY = 'themeId';
const REV_KEY = 'themeRev';

/** preferences 库与键（仿 services/watermark.ets）。 */
const THEME_STORE = 'latent_theme';
const THEME_ID_KEY = 'theme_id';

function isThemeId(v: string): boolean {
  return v === 'negative' || v === 'safelight' || v === 'proof' || v === 'lightbox';
}

/** 逐字段显式拷贝：ArkTS 严格模式不认 Object.assign / 动态属性。目标必须是 @Trace 活对象。 */
function copyInto(dst: LiveTokens, src: ColorTokens): void {
  dst.bgBase = src.bgBase;
  dst.bgSurface = src.bgSurface;
  dst.bgRaised = src.bgRaised;
  dst.lineSubtle = src.lineSubtle;
  dst.lineStrong = src.lineStrong;
  dst.textPrimary = src.textPrimary;
  dst.textSecondary = src.textSecondary;
  dst.textTertiary = src.textTertiary;
  dst.accent = src.accent;
  dst.accentPressed = src.accentPressed;
  dst.accentGhost = src.accentGhost;
  dst.warn = src.warn;
  dst.warnText = src.warnText;
  dst.overlay = src.overlay;
  dst.overlayText = src.overlayText;
  dst.overlayTextDim = src.overlayTextDim;
  dst.scrim = src.scrim;
  dst.glassFill = src.glassFill;
  dst.glassBorder = src.glassBorder;
  dst.glassFallback = src.glassFallback;
  dst.accentInk = src.accentInk;
  dst.onAccent = src.onAccent;
  dst.pillFill = src.pillFill;
  dst.pillText = src.pillText;
  dst.wash = src.wash;
  dst.stage = src.stage;
}

/** AppStorage 里的当前皮肤；没设过 / 非法值都回落负片。 */
export function currentThemeId(): ThemeId {
  const stored = AppStorage.get<string>(ID_KEY);
  if (stored !== undefined && isThemeId(stored)) {
    return stored as ThemeId;
  }
  return 'negative';
}

/** 应用皮肤：写活对象 → 记 id → rev 自增（页面据此刷新）。 */
export function applyTheme(id: ThemeId): void {
  copyInto(DARK, paletteOf(id));
  AppStorage.setOrCreate(ID_KEY, id);
  const rev = AppStorage.get<number>(REV_KEY);
  AppStorage.setOrCreate<number>(REV_KEY, (rev ?? 0) + 1);
}

/** 该皮肤是否为深色（从 THEME_META 查，未知值按深色处理）。 */
export function isDarkTheme(id: ThemeId): boolean {
  for (let i = 0; i < THEME_META.length; i++) {
    if (THEME_META[i].id === id) {
      return THEME_META[i].dark;
    }
  }
  return true;
}

/** 展示名（未知值回落负片）。 */
export function themeName(id: ThemeId): string {
  for (let i = 0; i < THEME_META.length; i++) {
    if (THEME_META[i].id === id) {
      return THEME_META[i].name;
    }
  }
  return THEME_META[0].name;
}

/** 皮肤顺序（返回副本，调用方改不到常量表）。 */
export function themeOrder(): ThemeId[] {
  return THEME_ORDER.slice();
}

/** 读偏好：没存过 / 读坏 / 读失败一律回落负片。 */
export function loadThemeId(context: common.UIAbilityContext): ThemeId {
  try {
    const prefs = preferences.getPreferencesSync(context, { name: THEME_STORE });
    const raw = prefs.getSync(THEME_ID_KEY, '') as string;
    if (typeof raw === 'string' && isThemeId(raw)) {
      return raw as ThemeId;
    }
    return 'negative';
  } catch (error) {
    return 'negative';
  }
}

/** 写回偏好；写不进去只影响下次启动，不影响本次生效。 */
export function saveThemeId(context: common.UIAbilityContext, id: ThemeId): void {
  try {
    const prefs = preferences.getPreferencesSync(context, { name: THEME_STORE });
    prefs.putSync(THEME_ID_KEY, id);
    prefs.flush();
  } catch (error) {
    // 存不下就用本次选择
  }
}
