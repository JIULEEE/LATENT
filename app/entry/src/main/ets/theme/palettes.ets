/**
 * 做什么：四套皮肤（负片 / 暗袋 / 校样 / 灯箱）的纯数据调色板与元信息。
 * 依赖谁：只有 `./tokens` 的 `ColorTokens` 接口（`import type`，零运行期依赖）。
 * 被谁用：theme/active.ets（应用皮肤）、engine-ohos/tests/arkts/palette.test.mjs（逐字段/对比度门禁）。
 *
 * ★ 本文件是纯数据：不得 import 任何 `@kit/*`、不得 import ArkUI。
 * ★ 新增皮肤 = 在 ThemeId / THEME_ORDER / THEME_META / 四个具名导出 / paletteOf 里各加一处，
 *   调用点不用改。负片 NEGATIVE 必须与 tokens.ets 的 DARK 逐字段相等（现网默认零变化）。
 */
import type { ColorTokens } from './tokens';

export type ThemeId = 'negative' | 'safelight' | 'proof' | 'lightbox';

export interface ThemeMeta {
  id: ThemeId;
  name: string;
  /** 色温角标：负片不标，其余按观感。 */
  tempLabel: string;
  dark: boolean;
}

export const THEME_ORDER: ThemeId[] = ['negative', 'safelight', 'proof', 'lightbox'];

export const THEME_META: ThemeMeta[] = [
  { id: 'negative', name: '负片', tempLabel: '—', dark: true },
  { id: 'safelight', name: '暗袋', tempLabel: '2400K', dark: true },
  { id: 'proof', name: '校样', tempLabel: '5000K', dark: false },
  { id: 'lightbox', name: '灯箱', tempLabel: '6500K', dark: false }
];

/** 负片：现网默认皮肤，必须与 tokens.ets#DARK 完全一致。 */
export const NEGATIVE: ColorTokens = {
  bgBase: '#0B0B0C',
  bgSurface: '#141416',
  bgRaised: '#1B1B1E',
  lineSubtle: '#242427',
  lineStrong: '#3A3A3E',
  textPrimary: '#EDEDEF',
  textSecondary: '#9BA3A8',
  textTertiary: '#9CA2A8',
  accent: '#E8A33D',
  accentPressed: '#C98528',
  accentGhost: 'rgba(232,163,61,0.12)',
  warn: '#C9584A',
  warnText: '#D26354',
  overlay: 'rgba(0,0,0,0.72)',
  overlayText: '#EDEDEF',
  overlayTextDim: '#9CA2A8',
  scrim: 'rgba(0,0,0,0.32)',
  glassFill: 'rgba(20,20,22,0.34)',
  glassBorder: 'rgba(255,255,255,0.06)',
  glassFallback: '#0B0B0C',
  accentInk: '#E8A33D',
  onAccent: '#0B0B0C',
  pillFill: '#FFFFFF',
  pillText: '#0B0B0C',
  wash: 'rgba(255,255,255,0.06)',
  stage: '#0F0F11'
};

/**
 * 暗袋：中性暖黑 + 安全灯红（v0.59.18）。
 * 用户 2026-11-17 在 `qa_tmp/safelight-v2-preview.html` 四版预览里选定「A 底 + B 强调色」：
 * 底色改走暖灰阶（红紫全部退掉，只留暖调），强调色单独换成本档的安全灯红 `#FF8A70`
 * —— 这是**第一套与其他皮肤 accent 不同**的调色板（负片仍用琥珀；校样蓝晒靛、灯箱青碧
 *    在 v0.59.21 各自独立，见各自具名导出）。
 * 旧值（暖红黑 `#0B0709` / 灰玫瑰次字 `#C8969A`）用户判「偏红发紫、太闷太暗」，已整档替换。
 */
export const SAFELIGHT: ColorTokens = {
  bgBase: '#0C0B0A',
  bgSurface: '#171513',
  bgRaised: '#221F1B',
  lineSubtle: '#2E2A25',
  lineStrong: '#4A443B',
  textPrimary: '#EDE6DC',
  textSecondary: '#A99C8C',
  textTertiary: '#918676',
  accent: '#FF8A70',
  accentPressed: '#E06E56',
  accentGhost: 'rgba(255,138,112,0.14)',
  warn: '#C9584A',
  warnText: '#D5695A',
  overlay: 'rgba(12,11,10,0.72)',
  overlayText: '#EDE6DC',
  overlayTextDim: '#A99C8C',
  scrim: 'rgba(12,11,10,0.32)',
  glassFill: 'rgba(34,31,27,0.34)',
  glassBorder: 'rgba(255,255,255,0.07)',
  glassFallback: '#0C0B0A',
  accentInk: '#FF8A70',
  onAccent: '#2A0E08',
  pillFill: '#F6EFE6',
  pillText: '#2A0E08',
  wash: 'rgba(255,255,255,0.07)',
  stage: '#0F0F11'
};

/** 校样：纸面暖白的样张；强调色为专属的蓝晒靛（v0.59.21）。 */
export const PROOF: ColorTokens = {
  bgBase: '#ECE9E2',
  bgSurface: '#F6F3EC',
  bgRaised: '#FDFBF6',
  lineSubtle: '#DDD8CD',
  lineStrong: '#7E7A6F',
  textPrimary: '#1B1A16',
  textSecondary: '#57544B',
  textTertiary: '#6A665C',
  accent: '#7FB3EA',
  accentPressed: '#5F96D4',
  accentGhost: 'rgba(127,179,234,0.22)',
  warn: '#A6402F',
  warnText: '#A6402F',
  overlay: 'rgba(26,24,20,0.72)',
  overlayText: '#F5F3EE',
  overlayTextDim: '#D8D5CE',
  scrim: 'rgba(26,24,20,0.32)',
  glassFill: 'rgba(253,251,246,0.58)',
  glassBorder: 'rgba(26,24,20,0.10)',
  glassFallback: '#ECE9E2',
  accentInk: '#1B4B8F',
  onAccent: '#0B0B0C',
  pillFill: '#1B1A16',
  pillText: '#FDFBF6',
  wash: 'rgba(26,24,20,0.06)',
  stage: '#0F0F11'
};

/** 灯箱：冷白观片台；强调色为专属的青碧（v0.59.21）。 */
export const LIGHTBOX: ColorTokens = {
  bgBase: '#E7ECF3',
  bgSurface: '#F2F6FB',
  bgRaised: '#FBFDFF',
  lineSubtle: '#D3DAE3',
  lineStrong: '#83878B',
  textPrimary: '#131A23',
  textSecondary: '#4C5665',
  textTertiary: '#5C6674',
  accent: '#68C7B4',
  accentPressed: '#4AAC99',
  accentGhost: 'rgba(104,199,180,0.22)',
  warn: '#B23A28',
  warnText: '#A6402F',
  overlay: 'rgba(19,26,35,0.72)',
  overlayText: '#F3F6FA',
  overlayTextDim: '#D3DAE3',
  scrim: 'rgba(19,26,35,0.32)',
  glassFill: 'rgba(252,253,255,0.55)',
  glassBorder: 'rgba(19,26,35,0.10)',
  glassFallback: '#E7ECF3',
  accentInk: '#0B6055',
  onAccent: '#0B0B0C',
  pillFill: '#131A23',
  pillText: '#FBFDFF',
  wash: 'rgba(19,26,35,0.06)',
  stage: '#0F0F11'
};

/** 按 id 取调色板；switch 穷举，未知值按负片处理（与 currentThemeId 的回落一致）。 */
export function paletteOf(id: ThemeId): ColorTokens {
  switch (id) {
    case 'safelight':
      return SAFELIGHT;
    case 'proof':
      return PROOF;
    case 'lightbox':
      return LIGHTBOX;
    case 'negative':
      return NEGATIVE;
    default:
      return NEGATIVE;
  }
}
