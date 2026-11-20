/**
 * imageBudget 单测（G4/G5）：峰值内存公式、档位换算、超引擎上限拦截、缩图计划。
 *
 * 参考值来源（与 imageBudget.ets 头注释同一套）：
 * - 12 MP 非边框：1,056,000,036 B = 1007 MiB（设计文档 §R2 真机 spk_memory_report）
 * - 24 MP 非边框：2,016,000,192 B = 1923 MiB（同上）
 * - 12 MP 边框：1421 MB = 1355 MiB（imageService.BORDER_PIXELS 注释）
 * - 45 MP 分带：峰值池 2622 MiB（设计文档 §S4 / v0.21.0 FR-19 S4）
 * 误差断言 ≤15%，因为公式是两点连线的预算，不是逐帧回归。
 */
import assert from 'node:assert/strict';
import {
  clampToEngineSize,
  ENGINE_MAX_HEIGHT,
  ENGINE_MAX_PIXELS,
  ENGINE_MAX_WIDTH,
  IMPORT_LIMIT_MEMORY,
  IMPORT_LIMIT_STANDARD,
  estimatePeakMiB,
  importLimitPixels,
  normalizeImportLimit,
  planImport,
  ramThresholdMiB,
  RAM_FALLBACK_MB,
  ramMbFromKb,
  overRamBudget,
  multiImportBudget,
  ramCapNote,
  importEmptyKind,
  resolveImportLimit,
  retry75Size,
  IMPORT_RETRY_SCALE,
  IMPORT_PREFS_STORE,
  IMPORT_LIMIT_PREF_KEY
} from './.build/imageBudget.ts';

const MIB = 1024 * 1024;
let passed = 0;
function ok(name, cond) {
  assert.ok(cond, name);
  passed += 1;
}
function near(name, actual, expected, tolerance = 0.15) {
  const err = Math.abs(actual - expected) / Math.max(1, expected);
  assert.ok(err <= tolerance,
    `${name}: actual=${actual} expected=${expected} err=${(err * 100).toFixed(1)}% > ${(tolerance * 100)}%`);
  passed += 1;
}

// ---- 1. 实测点回归：12 / 24 / 45 MP × 边框开关 × 8bit ----
near('12MP no-border = 1007 MiB', estimatePeakMiB(4000, 3000, false, 8), 1007);
near('12MP border = 1355 MiB', estimatePeakMiB(4000, 3000, true, 8), 1355);
near('24MP no-border = 1923 MiB', estimatePeakMiB(6000, 4000, false, 8), 1923);
near('45MP no-border = 2622 MiB', estimatePeakMiB(6000, 7500, false, 8), 2622);
near('45MP border = 2622 MiB', estimatePeakMiB(6000, 7500, true, 8), 2622);
near('12MP direct byte ref = 1007 MiB', estimatePeakMiB(4000, 3000, false, 8),
  1056000036 / MIB);

// ---- 2. 16bit / RAW：比 8bit 多一份 native 线性缓冲（≈12 MiB/MP） ----
const p12_8 = estimatePeakMiB(4000, 3000, false, 8);
const p12_16 = estimatePeakMiB(4000, 3000, false, 16);
near('12MP 16bit adds 144 MiB', p12_16 - p12_8, 144);
ok('12MP 16bit > 8bit', p12_16 > p12_8);
near('24MP 16bit adds 288 MiB', estimatePeakMiB(6000, 4000, false, 16) -
  estimatePeakMiB(6000, 4000, false, 8), 288);
near('45MP 16bit adds 540 MiB', estimatePeakMiB(6000, 7500, false, 16) -
  estimatePeakMiB(6000, 7500, false, 8), 540);

// ---- 3. 单调性：像素↑ 峰值↑；边框↑ 峰值↑；bit↑ 峰值↑ ----
const pixels = [
  [2000, 1500], [4000, 3000], [5000, 3000], [6000, 4000], [8000, 5000], [6000, 7500]
];
for (let i = 1; i < pixels.length; i++) {
  const prev = estimatePeakMiB(pixels[i - 1][0], pixels[i - 1][1], false, 8);
  const cur = estimatePeakMiB(pixels[i][0], pixels[i][1], false, 8);
  ok(`monotonic pixels #${i}: ${prev} < ${cur}`, cur > prev);
}
for (const [w, h] of pixels) {
  const plain = estimatePeakMiB(w, h, false, 8);
  ok(`border >= plain ${w}x${h}`, estimatePeakMiB(w, h, true, 8) >= plain);
  ok(`16bit >= 8bit ${w}x${h}`, estimatePeakMiB(w, h, false, 16) >= plain);
}

// ---- 4. 档位换算与迁移 ----
assert.equal(importLimitPixels('memory'), IMPORT_LIMIT_MEMORY); passed += 1;
assert.equal(importLimitPixels('standard'), IMPORT_LIMIT_STANDARD); passed += 1;
assert.equal(importLimitPixels('original'), ENGINE_MAX_PIXELS); passed += 1;
assert.equal(normalizeImportLimit('memory'), 'memory'); passed += 1;
assert.equal(normalizeImportLimit('original'), 'original'); passed += 1;
assert.equal(normalizeImportLimit('bogus'), 'standard'); passed += 1;
assert.equal(normalizeImportLimit(undefined), 'standard'); passed += 1;
near('RAM threshold 4096MB = 1433.6 MiB', ramThresholdMiB(4096), 1433.6, 0.001);
near('RAM threshold 8192MB doubles', ramThresholdMiB(8192), 2867.2, 0.001);

// ---- 5. planImport：超出当前档位就缩，不超不动 ----
const within = planImport(4000, 3000, { limitPixels: IMPORT_LIMIT_STANDARD });
ok('12MP within 24MP limit not scaled', within.scaledTo === undefined &&
  within.sessionWidth === 4000 && within.sessionHeight === 3000);
assert.equal(within.exceededEngine, false); passed += 1;

const shrunk = planImport(6000, 4000, { limitPixels: IMPORT_LIMIT_MEMORY });
ok('24MP shrunk under 12MP limit', shrunk.scaledTo !== undefined &&
  shrunk.sessionWidth * shrunk.sessionHeight <= IMPORT_LIMIT_MEMORY * 1.001);
ok('shrink reason mentions 12MP limit', shrunk.reason.includes('导入上限'));
near('shrunk session peak matches 12MP ref', shrunk.estPeakMiB,
  estimatePeakMiB(shrunk.sessionWidth, shrunk.sessionHeight, false, 8));

const original = planImport(6000, 4000, { limitPixels: importLimitPixels('original') });
ok('24MP allowed by original tier', original.scaledTo === undefined &&
  original.exceededEngine === false);

// ---- 6. 超引擎硬上限：必须拦下并给半尺寸建议（两边取偶） ----
const tooWide = planImport(ENGINE_MAX_WIDTH + 1, 8000, { limitPixels: ENGINE_MAX_PIXELS });
assert.equal(tooWide.exceededEngine, true); passed += 1;
assert.deepEqual(tooWide.suggestedHalf,
  { width: 7104, height: 4000 }); passed += 1;

const tooTall = planImport(8000, ENGINE_MAX_HEIGHT + 1, { limitPixels: ENGINE_MAX_PIXELS });
assert.equal(tooTall.exceededEngine, true); passed += 1;

const tooManyPixels = planImport(8000, 6000, { limitPixels: ENGINE_MAX_PIXELS });
assert.equal(tooManyPixels.exceededEngine, true); passed += 1;
assert.deepEqual(tooManyPixels.suggestedHalf, { width: 4000, height: 3000 }); passed += 1;

const edge = planImport(ENGINE_MAX_WIDTH, ENGINE_MAX_HEIGHT, {});
assert.equal(edge.exceededEngine, ENGINE_MAX_WIDTH * ENGINE_MAX_HEIGHT > ENGINE_MAX_PIXELS);
passed += 1;

// ---- 5b. G4「按 75% 导入」：长边 ×0.75、两边取偶、面积 ≈56.25%，且 75% 计划必须能过预算 ----
assert.equal(IMPORT_RETRY_SCALE, 0.75); passed += 1;
assert.deepEqual(retry75Size(4000, 3000), { width: 3000, height: 2250 }); passed += 1;
// 6001×4001 ×0.75 = 4500.75/3000.75 → 向上取偶 4502/3002。
assert.deepEqual(retry75Size(6001, 4001), { width: 4502, height: 3002 }); passed += 1;
assert.deepEqual(retry75Size(1, 1), { width: 2, height: 2 }); passed += 1;
const r75 = retry75Size(8000, 6000);
ok('75% area = 56.25%', Math.abs(r75.width * r75.height / (8000 * 6000) - 0.5625) < 0.002);
const over = planImport(8000, 6000, { limitPixels: ENGINE_MAX_PIXELS });
const over75 = planImport(r75.width, r75.height, { limitPixels: ENGINE_MAX_PIXELS });
ok('48MP source exceeds engine, 75% fits', over.exceededEngine && !over75.exceededEngine);
near('75% peak < source peak', over75.estPeakMiB, estimatePeakMiB(r75.width, r75.height), 0.0001);
ok('75% peak decreases', over75.estPeakMiB < over.estPeakMiB);

// ---- 5c. 75% 结果再夹引擎硬上限：fitPixelBudgetSize 向上取偶的溢出必须削掉 ----
// 真机 0.59.29：12000×9000 按原始尺寸导入 → 75% = 9000×6750 → 预算缩到
// 7780×5836 = 45,404,080，比 ENGINE_MAX_PIXELS 多 4,080，弹窗承诺的尺寸却被拒绝。
const withinEngine = (s) => s.width <= ENGINE_MAX_WIDTH && s.height <= ENGINE_MAX_HEIGHT &&
  s.width * s.height <= ENGINE_MAX_PIXELS;
const aspectOk = (s, ratio) => Math.abs((s.width / s.height) / ratio - 1) < 0.005;

for (const [w, h, tag] of [[12000, 9000, '12000x9000'], [9000, 6750, '9000x6750']]) {
  const c = clampToEngineSize(w, h);
  ok(`clamp ${tag} within all caps: ${c.width}x${c.height}`, withinEngine(c));
  ok(`clamp ${tag} both dims even`, c.width % 2 === 0 && c.height % 2 === 0);
  ok(`clamp ${tag} keeps >99% of 45.4MP (${c.width * c.height})`,
    c.width * c.height > ENGINE_MAX_PIXELS * 0.99);
  ok(`clamp ${tag} keeps 4:3 within 0.5%`, aspectOk(c, 4 / 3));
}
const raw75 = retry75Size(12000, 9000);
ok('retry75(12000,9000) = 9000x6750', raw75.width === 9000 && raw75.height === 6750);
const plan75 = planImport(raw75.width, raw75.height, { limitPixels: ENGINE_MAX_PIXELS });
ok('pre-clamp 75% scaledTo overshoots 45.4MP by 4080',
  plan75.scaledTo.width * plan75.scaledTo.height === 45_404_080);
const fixed75 = clampToEngineSize(plan75.scaledTo.width, plan75.scaledTo.height);
ok(`clamp fixes 7780x5836 -> ${fixed75.width}x${fixed75.height}`, withinEngine(fixed75));
ok('clamped 75% still >99% of 45.4MP', fixed75.width * fixed75.height > ENGINE_MAX_PIXELS * 0.99);
// 已在限内：原样返回（不取偶、不放大）。
assert.deepEqual(clampToEngineSize(4000, 3000), { width: 4000, height: 3000 }); passed += 1;
// 边长正好在上限、像素 151 MP：三条上限都要收。
const dimCapped = clampToEngineSize(ENGINE_MAX_WIDTH, ENGINE_MAX_HEIGHT);
ok(`clamp ${ENGINE_MAX_WIDTH}x${ENGINE_MAX_HEIGHT} within all caps`,
  withinEngine(dimCapped));
ok('clamp does not enlarge', dimCapped.width <= ENGINE_MAX_WIDTH &&
  dimCapped.height <= ENGINE_MAX_HEIGHT);

// ---- 6. v0.55.0 设备内存：MemTotal(KB) -> MB，异常读数回落 4096 ----
assert.equal(ramMbFromKb(11_712_000), 11438); passed += 1;      // 12 GB 机型的典型 MemTotal
assert.equal(ramMbFromKb(7_800_000), 7617); passed += 1;        // 8 GB 机型
assert.equal(ramMbFromKb(0), RAM_FALLBACK_MB); passed += 1;
assert.equal(ramMbFromKb(-1), RAM_FALLBACK_MB); passed += 1;
assert.equal(ramMbFromKb(Number.NaN), RAM_FALLBACK_MB); passed += 1;
assert.equal(ramMbFromKb(100_000), RAM_FALLBACK_MB); passed += 1; // 97 MB：不可信

// ---- 7. 多选降档：只在真实内存不够时压，且「压了」必须可见 ----
// 旧行为（写死 4096 MB）：阈值 1434 MiB，24 MP(1923 MiB) 越线 -> 静默压到 12 MP。
ok('4GB fallback: 24MP over budget', overRamBudget(estimatePeakMiB(6000, 4000), RAM_FALLBACK_MB));
// 12 GB 真机：阈值 4003 MiB，24 MP / 45 MP 都不越线 -> 档位原样生效。
const m12_24 = multiImportBudget(6000, 4000, IMPORT_LIMIT_STANDARD, 11438);
assert.deepEqual(m12_24, { pixels: IMPORT_LIMIT_STANDARD, capped: false }); passed += 1;
const m12_45 = multiImportBudget(8000, 5600, ENGINE_MAX_PIXELS, 11438);
assert.deepEqual(m12_45, { pixels: ENGINE_MAX_PIXELS, capped: false }); passed += 1;
// 8 GB 真机：阈值 2666 MiB，24 MP(1923) 不越线。
const m8_24 = multiImportBudget(6000, 4000, IMPORT_LIMIT_STANDARD, 7617);
assert.deepEqual(m8_24, { pixels: IMPORT_LIMIT_STANDARD, capped: false }); passed += 1;
// 4 GB：24 MP 越线 -> 压到 12 MP，并且 capped=true（调用方据此提示）。
const m4_24 = multiImportBudget(6000, 4000, IMPORT_LIMIT_STANDARD, 4096);
assert.deepEqual(m4_24, { pixels: IMPORT_LIMIT_MEMORY, capped: true }); passed += 1;
// 4 GB + 12 MP 源图：不越线，不压。
const m4_12 = multiImportBudget(4000, 3000, IMPORT_LIMIT_STANDARD, 4096);
assert.deepEqual(m4_12, { pixels: IMPORT_LIMIT_STANDARD, capped: false }); passed += 1;
// 当前档位已经是 12 MP：压不压都一样，不算降档、不提示。
const m4_mem = multiImportBudget(6000, 4000, IMPORT_LIMIT_MEMORY, 4096);
assert.deepEqual(m4_mem, { pixels: IMPORT_LIMIT_MEMORY, capped: false }); passed += 1;
// 越线临界点（4 GB、标准档）：17.5 MP 不压、17.7 MP 压。
assert.equal(multiImportBudget(5000, 3500, IMPORT_LIMIT_STANDARD, 4096).capped, false); passed += 1;
assert.equal(multiImportBudget(5000, 3540, IMPORT_LIMIT_STANDARD, 4096).capped, true); passed += 1;
assert.equal(ramCapNote(0), ''); passed += 1;
assert.equal(ramCapNote(3), '3 张因本机内存不足已缩到 12 MP'); passed += 1;

// ---- 8. 「一张都没导入」的文案分支：用户取消排第一，不许落到「读不出来」 ----
assert.equal(importEmptyKind(true, 0, 0, 0, 0), 'cancelled'); passed += 1;
assert.equal(importEmptyKind(true, 1, 1, 5, 1), 'cancelled'); passed += 1;
assert.equal(importEmptyKind(false, 1, 1, 5, 1), 'readFailed'); passed += 1;
assert.equal(importEmptyKind(false, 0, 1, 5, 1), 'notImage'); passed += 1;
assert.equal(importEmptyKind(false, 0, 0, 5, 1), 'failNote'); passed += 1;
assert.equal(importEmptyKind(false, 0, 0, 0, 1), 'budget'); passed += 1;
assert.equal(importEmptyKind(false, 0, 0, 0, 0), 'unreadable'); passed += 1;

// ---- 9. 档位回填（冷启动 EntryAbility 与设置页共用同一条规则 / 同一个库与键） ----
assert.equal(resolveImportLimit('memory', true), 'memory'); passed += 1;
assert.equal(resolveImportLimit('original', false), 'original'); passed += 1;
assert.equal(resolveImportLimit('', false), 'memory'); passed += 1;    // 老布尔键迁移
assert.equal(resolveImportLimit('', true), 'standard'); passed += 1;
assert.equal(resolveImportLimit('garbage', false), 'standard'); passed += 1;
assert.equal(IMPORT_PREFS_STORE, 'latent_import'); passed += 1;         // 改了就等于丢老用户的设置
assert.equal(IMPORT_LIMIT_PREF_KEY, 'import_limit'); passed += 1;

console.log(`imageBudget: ${passed} assertions passed`);
