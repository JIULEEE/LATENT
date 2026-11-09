/**
 * 做什么：FR-143 的 X-Trans 机型判定（纯函数，Node 单测覆盖）。
 * 依赖谁：无。
 * 被谁用：services/imageService（RAW probe 阶段给「颜色可能与富士官方有差」的提示）。
 *
 * v0.49.0 审查 M6：旧实现只看 `make` 是否含 FUJIFILM，把 X-A / X-T100 这类 Bayer 富士
 * 也当成 X-Trans。现在只认机型白名单；**未知机型不拦**（宁可少提示，不误伤）。
 */

/** 机型白名单（归一化后：大写、去掉空格/连字符/下划线）。 */
const XTRANS_MODELS: string[] = [
  // X-T 系列（X-T1…X-T5）
  'XT1', 'XT2', 'XT3', 'XT4', 'XT5',
  // X-Pro
  'XPRO1', 'XPRO2', 'XPRO3',
  // X-E
  'XE1', 'XE2', 'XE2S', 'XE3', 'XE4',
  // X100 系列
  'X100', 'X100S', 'X100T', 'X100F', 'X100V', 'X100VI',
  // X-H
  'XH1', 'XH2', 'XH2S',
  // GFX 50 / 100
  'GFX50S', 'GFX50R', 'GFX50SII',
  'GFX100', 'GFX100S', 'GFX100II', 'GFX100SII'
];

function normalizeModel(model: string | undefined): string {
  return (model ?? '').toUpperCase().replace(/[^A-Z0-9]/g, '');
}

/** `make` 必须是富士，且 `model` 命中白名单；未知机型返回 false（不拦）。 */
export function isXTransModel(make: string | undefined, model: string | undefined): boolean {
  const mk = (make ?? '').toUpperCase();
  if (mk.indexOf('FUJIFILM') < 0 && mk.indexOf('FUJI') < 0) return false;
  const normalized = normalizeModel(model);
  if (normalized.length === 0) return false;
  return XTRANS_MODELS.indexOf(normalized) >= 0;
}
