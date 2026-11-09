// solveMath.ets 的离线回归（Node 22 --experimental-strip-types）
// 用法：bash engine-ohos/tests/arkts/run.sh
import { pathToFileURL } from 'node:url';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const { solvedFrom, pickSolved, hasSolved, solvedKeys, solveFailure, solvableKeys } =
  await import(pathToFileURL(join(HERE, '.build', 'solveMath.ts')).href);
const { NEUTRAL_PRINT } = await import(pathToFileURL(join(HERE, '.build', 'printParams.ts')).href);

let n = 0;
let fail = 0;
function ok(cond, label) {
  n += 1;
  if (!cond) {
    fail += 1;
    console.log('  FAIL', label);
  }
}
function eq(actual, expected, label) {
  n += 1;
  if (actual !== expected) {
    fail += 1;
    console.log(`  FAIL ${label}: got ${JSON.stringify(actual)} want ${JSON.stringify(expected)}`);
  }
}
function near(actual, expected, label, eps = 1e-9) {
  n += 1;
  if (!(Math.abs(actual - expected) <= eps)) {
    fail += 1;
    console.log(`  FAIL ${label}: got ${actual} want ${expected}`);
  }
}

const base = {
  ...NEUTRAL_PRINT,
  print_exposure: 1.0,
  contrast_mask_active: true,
  contrast_mask_highlights: 1.5,
  contrast_mask_shadows: 0.5,
  contrast_mask_core: 2.0
};

// 1. 没有 result / 没有 solved_params → 原样返回 base
eq(solvedFrom({ ok: true }, base), base, '无 result 返回 base');
eq(solvedFrom({ ok: true, result: {} }, base), base, '空 result 返回 base');
ok(!hasSolved({ ok: true }), 'hasSolved: 无 result');
ok(!hasSolved({ ok: false, result: { solved_params: { print_exposure: 1.2 } } }), 'hasSolved: ok=false 不算');
ok(hasSolved({ ok: true, result: { solved_params: {} } }), 'hasSolved: 空对象也算给了');

// 2. 完整解 → 四个字段都换掉，遮罩四项保持
const full = solvedFrom(
  { ok: true, result: { solved_params: { print_exposure: 1.37, m_filter_shift: 0.12, y_filter_shift: -0.08, preflash_exposure: 0.25 } } },
  base
);
near(full.print_exposure, 1.37, '曝光');
near(full.m_filter_shift, 0.12, 'M');
near(full.y_filter_shift, -0.08, 'Y');
near(full.preflash_exposure, 0.25, '预闪');
eq(full.contrast_mask_active, base.contrast_mask_active, '遮罩开关保留');
near(full.contrast_mask_highlights, 1.5, '遮罩高光保留');
near(full.contrast_mask_shadows, 0.5, '遮罩阴影保留');
near(full.contrast_mask_core, 2.0, '遮罩范围保留');

// 3. 部分解 → 缺的逐字段回落 base（不是整包丢弃）
const partial = solvedFrom({ ok: true, result: { solved_params: { print_exposure: 2.0 } } }, base);
near(partial.print_exposure, 2.0, '部分解: 曝光');
near(partial.m_filter_shift, base.m_filter_shift, '部分解: M 回落');
near(partial.preflash_exposure, base.preflash_exposure, '部分解: 预闪回落');

// 4. NaN / Infinity / null 一律回落（引擎解不出来时真的会回 NaN）
const bad = solvedFrom(
  { ok: true, result: { solved_params: { print_exposure: NaN, m_filter_shift: Infinity, y_filter_shift: null, preflash_exposure: 0 } } },
  base
);
near(bad.print_exposure, base.print_exposure, 'NaN 回落');
near(bad.m_filter_shift, base.m_filter_shift, 'Infinity 回落');
near(bad.y_filter_shift, base.y_filter_shift, 'null 回落');
near(bad.preflash_exposure, 0, '0 是合法解，不能当缺失');

// 5. pickSolved 语法糖
eq(pickSolved(undefined, 3), 3, 'pickSolved undefined');
eq(pickSolved(0, 3), 0, 'pickSolved 0');
eq(pickSolved(NaN, 3), 3, 'pickSolved NaN');

// 6. solvedKeys：只为「真的变了」的字段记账
eq(solvedKeys({ ok: true, result: { solved_params: { print_exposure: 1.0 } } }, base).length, 0, '同值不计');
eq(
  solvedKeys({ ok: true, result: { solved_params: { print_exposure: 1.2, m_filter_shift: 0.1 } } }, base).join(','),
  'print_exposure,m_filter_shift',
  '变化字段与顺序'
);
eq(solvedKeys({ ok: true }, base).length, 0, '无 result 不计');

// 7. 不可变：base 不被改写
const before = JSON.stringify(base);
solvedFrom({ ok: true, result: { solved_params: { print_exposure: 9 } } }, base);
eq(JSON.stringify(base), before, 'base 未被改写');
ok(solvedFrom({ ok: true, result: { solved_params: { print_exposure: 9 } } }, base) !== base, '返回新对象');

// 8. solveFailure 的四种情形
eq(solveFailure({ ok: false, stage: 'solve', error: 'solver diverged' }), 'solver diverged', '失败带原因');
eq(solveFailure({ ok: false }), '求解失败', '失败无原因');
eq(solveFailure({ ok: true }), '求解未返回参数', '成功但没参数');
eq(solveFailure({ ok: true, result: { solved_params: {} } }), '', '成功有参数');
eq(solveFailure(undefined), '求解无响应', 'null report');

// 9. 键名契约：这四个必须都是真实存在的 PrintParams 字段
for (const key of solvableKeys()) {
  ok(Object.prototype.hasOwnProperty.call(NEUTRAL_PRINT, key), `键存在: ${key}`);
}
eq(solvableKeys().length, 4, '可解字段恰好 4 个');

if (fail > 0) {
  console.log(`solveMath: ${n - fail}/${n} 通过，${fail} 失败`);
  process.exit(1);
}
console.log(`solveMath: ${n}/${n} 通过`);
