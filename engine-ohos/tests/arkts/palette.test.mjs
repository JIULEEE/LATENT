// 做什么：四套皮肤（负片 / 暗袋 / 校样 / 灯箱）的数据契约门禁。
// 为什么：负片必须与现网默认色板（theme/default.ets#NEGATIVE_DEFAULT）逐字段相等（默认零变化）；
//         浅色皮肤的琥珀/灰字最容易低于 4.5:1，必须在数据层就拦住；
//         overlayText / overlayTextDim 是压在深色遮罩上的固定浅色字，四套皮肤都不能缺。
// 用法：由 run.sh 拷成 .build/{default,palettes}.ts 后 `node palette.test.mjs`。
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));
const PALETTES_TS = join(HERE, '.build/palettes.ts');
// palettes.ets 复用 ./default 的 NEGATIVE_DEFAULT；Node ESM 需显式 .ts 扩展名。
writeFileSync(PALETTES_TS,
  readFileSync(PALETTES_TS, 'utf8').replace(/from '\.\/default'/g, "from './default.ts'"));
const { NEGATIVE_DEFAULT } = await import(pathToFileURL(join(HERE, '.build/default.ts')).href);
const {
  THEME_ORDER, THEME_META, paletteOf, NEGATIVE, SAFELIGHT, PROOF, LIGHTBOX
} = await import(pathToFileURL(PALETTES_TS).href);

let passed = 0;
const fails = [];
function ok(name, fn) {
  try { fn(); passed++; console.log(`  ok   ${name}`); }
  catch (e) { fails.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
}

/** ColorTokens 的全部字段（接口新增字段时必须同步这里，否则漏测会直接挂）。 */
const FIELDS = [
  'bgBase', 'bgSurface', 'bgRaised', 'lineSubtle', 'lineStrong',
  'textPrimary', 'textSecondary', 'textTertiary',
  'accent', 'accentPressed', 'accentGhost', 'warn', 'warnText',
  'overlay', 'overlayText', 'overlayTextDim', 'scrim',
  'glassFill', 'glassBorder', 'glassFallback',
  'accentInk', 'onAccent', 'pillFill', 'pillText', 'wash', 'stage'
];

const PALETTES = {
  negative: NEGATIVE,
  safelight: SAFELIGHT,
  proof: PROOF,
  lightbox: LIGHTBOX
};

// ---------------------------------------------------------------- WCAG 工具
function channel(v) {
  const c = v / 255;
  return c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
}
function luminance(hex) {
  assert.match(hex, /^#[0-9A-Fa-f]{6}$/, `不是 #RRGGBB：${hex}`);
  const r = Number.parseInt(hex.slice(1, 3), 16);
  const g = Number.parseInt(hex.slice(3, 5), 16);
  const b = Number.parseInt(hex.slice(5, 7), 16);
  return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b);
}
function contrast(fg, bg) {
  const a = luminance(fg);
  const b = luminance(bg);
  const hi = Math.max(a, b);
  const lo = Math.min(a, b);
  return (hi + 0.05) / (lo + 0.05);
}

const RGBA_RE = /^rgba\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*,\s*([0-9.]+)\s*\)$/;

console.log('1. 皮肤清单与元信息一一对应');
ok('THEME_ORDER 恰好四项且顺序固定', () => {
  assert.deepEqual(THEME_ORDER, ['negative', 'safelight', 'proof', 'lightbox']);
});
ok('THEME_META 与 THEME_ORDER 一一对应', () => {
  assert.equal(THEME_META.length, THEME_ORDER.length);
  for (let i = 0; i < THEME_ORDER.length; i++) {
    assert.equal(THEME_META[i].id, THEME_ORDER[i], `第 ${i} 项 id 不一致`);
    assert.ok(THEME_META[i].name.trim().length > 0, `${THEME_META[i].id} 名称空`);
    assert.ok(THEME_META[i].tempLabel.trim().length > 0, `${THEME_META[i].id} 色温角标空`);
    assert.equal(typeof THEME_META[i].dark, 'boolean', `${THEME_META[i].id} dark 非布尔`);
  }
});
ok('id 无重复', () => {
  assert.equal(new Set(THEME_ORDER).size, THEME_ORDER.length);
  assert.equal(new Set(THEME_META.map((m) => m.id)).size, THEME_META.length);
});
ok('paletteOf 与四个具名导出一致', () => {
  for (const id of THEME_ORDER) {
    assert.deepEqual(paletteOf(id), PALETTES[id], id);
  }
});

console.log('2. 四套调色板字段完整性（ColorTokens 26 字段）');
for (const id of THEME_ORDER) {
  ok(`${id} 的 ${FIELDS.length} 个字段都是非空字符串`, () => {
    const p = PALETTES[id];
    assert.ok(p !== undefined, `${id} 没有具名导出`);
    for (const field of FIELDS) {
      assert.equal(typeof p[field], 'string', `${id}.${field} 不是字符串`);
      assert.ok(p[field].trim().length > 0, `${id}.${field} 为空`);
    }
    assert.deepEqual(Object.keys(p).sort(), [...FIELDS].sort(), `${id} 字段集合与 ColorTokens 不一致`);
  });
}

console.log('3. 负片 = 现网默认色板（逐字段）');
ok('NEGATIVE 与 theme/default.ets#NEGATIVE_DEFAULT 完全相等', () => {
  assert.deepEqual(Object.keys(NEGATIVE).sort(), Object.keys(NEGATIVE_DEFAULT).sort(),
    'NEGATIVE 与 NEGATIVE_DEFAULT 字段集合不一致');
  for (const field of FIELDS) {
    assert.equal(NEGATIVE[field], NEGATIVE_DEFAULT[field], `字段 ${field} 不一致`);
  }
});

console.log('4. overlay 文字 token（overlayText / overlayTextDim）');
const DARK_IDS = THEME_META.filter((m) => m.dark).map((m) => m.id);
const LIGHT_IDS = THEME_META.filter((m) => !m.dark).map((m) => m.id);
// 四套皮肤的期望值（qa_tmp/theme-contrast.py 的合成底色校验用的同一份数值）。
const OVERLAY_TEXT = {
  negative: ['#EDEDEF', '#9CA2A8'],
  safelight: ['#EDE6DC', '#A99C8C'],
  proof: ['#F5F3EE', '#D8D5CE'],
  lightbox: ['#F3F6FA', '#D3DAE3']
};
for (const id of THEME_ORDER) {
  ok(`${id}: overlayText / overlayTextDim 均非空且等于约定值`, () => {
    const p = PALETTES[id];
    assert.ok(p.overlayText.trim().length > 0, `${id}.overlayText 为空`);
    assert.ok(p.overlayTextDim.trim().length > 0, `${id}.overlayTextDim 为空`);
    assert.equal(p.overlayText, OVERLAY_TEXT[id][0], `${id}.overlayText 与约定值不一致`);
    assert.equal(p.overlayTextDim, OVERLAY_TEXT[id][1], `${id}.overlayTextDim 与约定值不一致`);
  });
}
// 默认皮肤（负片）零变化：overlay 文字必须复用原有的 textPrimary / textTertiary。
ok('negative: overlayText === textPrimary（默认皮肤零变化）', () => {
  assert.equal(NEGATIVE.overlayText, NEGATIVE.textPrimary);
});
ok('negative: overlayTextDim === textTertiary（默认皮肤零变化）', () => {
  assert.equal(NEGATIVE.overlayTextDim, NEGATIVE.textTertiary);
});
// 暗袋（深色档）：overlayText 复用 textPrimary；Dim 复用既有深色正文 token
// （当前值为 #A99C8C = textSecondary；不引入新颜色，也不随浅色档反转）。
ok('safelight: overlayText === textPrimary（深色档零变化）', () => {
  assert.equal(SAFELIGHT.overlayText, SAFELIGHT.textPrimary);
});
ok('safelight: overlayTextDim 复用既有深色 text token', () => {
  assert.ok(
    SAFELIGHT.overlayTextDim === SAFELIGHT.textSecondary ||
    SAFELIGHT.overlayTextDim === SAFELIGHT.textTertiary,
    `safelight.overlayTextDim=${SAFELIGHT.overlayTextDim} 既不是 textSecondary 也不是 textTertiary`
  );
});
// 浅色两档的遮罩仍是深色，overlay 上的字必须是浅色（亮度高于自身 textPrimary）。
for (const id of LIGHT_IDS) {
  ok(`${id}: overlayText 是固定浅色（亮度 > textPrimary）`, () => {
    const p = PALETTES[id];
    assert.ok(luminance(p.overlayText) > luminance(p.textPrimary),
      `${p.overlayText} 不比 textPrimary ${p.textPrimary} 亮（浅色档会变成墨字压深底）`);
  });
  ok(`${id}: overlayTextDim 是固定浅色（亮度 > textPrimary）`, () => {
    const p = PALETTES[id];
    assert.ok(luminance(p.overlayTextDim) > luminance(p.textPrimary),
      `${p.overlayTextDim} 不比 textPrimary ${p.textPrimary} 亮（浅色档会变成墨字压深底）`);
  });
  // 浅色档 overlay/scrim 必须回到冻结表 0.72 / 0.32，且形状是 rgba(...)。
  ok(`${id}: overlay 为 rgba alpha 0.72`, () => {
    const m = RGBA_RE.exec(PALETTES[id].overlay);
    assert.ok(m, `${id}.overlay 不是 rgba(r,g,b,a)：${PALETTES[id].overlay}`);
    assert.equal(Number(m[4]), 0.72, `${id}.overlay alpha = ${m[4]}，应为 0.72`);
  });
  ok(`${id}: scrim 为 rgba alpha 0.32`, () => {
    const m = RGBA_RE.exec(PALETTES[id].scrim);
    assert.ok(m, `${id}.scrim 不是 rgba(r,g,b,a)：${PALETTES[id].scrim}`);
    assert.equal(Number(m[4]), 0.32, `${id}.scrim alpha = ${m[4]}，应为 0.32`);
  });
}

console.log('5. WCAG 对比度（门槛 4.5:1，不放宽）');
const PAIRS = [
  ['textPrimary', 'bgBase'],
  ['textSecondary', 'bgRaised'],
  ['textTertiary', 'bgBase'],
  ['accentInk', 'bgBase'],
  ['onAccent', 'accent'],
  ['pillText', 'pillFill']
];
let contrastChecks = 0;
for (const id of THEME_ORDER) {
  const p = PALETTES[id];
  for (const [fg, bg] of PAIRS) {
    contrastChecks++;
    ok(`${id}: ${fg} / ${bg} ≥ 4.5`, () => {
      const ratio = contrast(p[fg], p[bg]);
      assert.ok(ratio >= 4.5, `${p[fg]} on ${p[bg]} = ${ratio.toFixed(3)} < 4.5`);
    });
  }
}

// 汇总数字全部从变量来，避免新增字段/对比度组后文案漂移。
console.log(`\n结果：${passed} 项通过，${fails.length} 项失败`
  + `（对比度 ${contrastChecks} 条，ColorTokens ${FIELDS.length} 字段）`);
if (fails.length > 0) process.exit(1);
