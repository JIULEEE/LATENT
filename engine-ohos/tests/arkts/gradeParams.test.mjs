// 做什么：调色层参数模型（`model/gradeParams.ets`）的契约测试——中性值、夹取、
//         delta 往返、序列化兼容（老 recipe.json 没有 `grade` 键），以及**下标顺序**与
//         native `read_grade()` 是否一致。
// 为什么：这 6 个数跨三道边界（ArkTS → taskpool → NAPI → 逐像素核）。顺序错一位，
//         画面会「调温度变成调饱和」，而且编译期、运行期都不报错；老工程缺键没兜住，
//         升级用户一开项目就崩。这两类都能在 Node 上二十秒查完。
// 跑法：node engine-ohos/tests/arkts/gradeParams.test.mjs
//       （.build/gradeParams.ts 由本文件自己生成，不依赖 run.sh 先跑过）
import assert from 'node:assert/strict';
import { copyFileSync, mkdirSync, readFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '../../..');
const SRC = join(ROOT, 'app/entry/src/main/ets/model');
const BUILD = join(HERE, '.build');
mkdirSync(BUILD, { recursive: true });
// `gradeParams.ets` 只有 `import type`（擦除即可），所以不需要改写 import 路径。
copyFileSync(join(SRC, 'gradeParams.ets'), join(BUILD, 'gradeParams.ts'));
const G = await import(pathToFileURL(join(BUILD, 'gradeParams.ts')).href);

let pass = 0;
const fails = [];
function ok(name, fn) {
  try {
    fn();
    pass++;
    console.log(`  ok   ${name}`);
  } catch (e) {
    fails.push(name);
    console.log(`  FAIL ${name}\n       ${e.message}`);
  }
}

const N = G.NEUTRAL_GRADE;

console.log('\n1. 中性 = 恒等');
ok('NEUTRAL_GRADE 二十四项都等于各自中性值（暗角范围是 50）', () => {
  for (const k of G.GRADE_KEYS) assert.equal(G.getGrade(N, k), G.neutralOf(k), k);
});
ok('isNeutralGrade(neutral) === true', () => assert.equal(G.isNeutralGrade(N), true));
ok('GRADE_BASE_KEYS 是前 12 支、GRADE_KEYS 是 24 支且前 12 个不变', () => {
  assert.equal(G.GRADE_BASE_KEYS.length, 12);
  assert.equal(G.GRADE_KEYS.length, 24);
  assert.deepEqual(G.GRADE_KEYS.slice(0, 12), G.GRADE_BASE_KEYS);
  assert.deepEqual(G.GRADE_KEYS.slice(12), G.GRADE_BALANCE_KEYS);
});
ok('isNeutralGradeBase：中性 true、基础键偏离 false、与 isNeutralGrade 同义', () => {
  assert.equal(G.isNeutralGradeBase(N), true);
  assert.equal(G.isNeutralGradeBase(G.withGrade(N, 'highlights', 1)), false);
  assert.equal(G.isNeutralGradeBase(G.withGrade(N, 'shadows', -1)), false);
  for (const k of G.GRADE_BASE_KEYS) {
    const p = G.withGrade(N, k, G.neutralOf(k) + 1);
    assert.equal(G.isNeutralGradeBase(p), G.isNeutralGrade(p), k);
  }
});
ok('只改平衡时：isNeutralGradeBase 仍 true、isNeutralGrade false', () => {
  for (const k of G.GRADE_BALANCE_KEYS) {
    const p = G.withGrade(N, k, G.neutralOf(k) + 1);
    assert.equal(G.isNeutralGradeBase(p), true, k);
    assert.equal(G.isNeutralGrade(p), false, k);
  }
});
ok('gradeJson(neutral) === "{}"（中性不进配方）', () => assert.equal(G.gradeJson(N), '{}'));
ok('gradeToArray(neutral) 是长度 24（0×9 + 50 + 0×2 + 0×12）', () =>
  assert.deepEqual(G.gradeToArray(N), [
    0, 0, 0, 0, 0, 0, 0, 0, 0, 50, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
  ]));
ok('neutralGradeArray() 与 gradeToArray(neutral) 同一份（长度 24）', () =>
  assert.deepEqual(G.neutralGradeArray(), G.gradeToArray(N)));
ok('gradeToArray 下标：arr[10] === highlights、arr[11] === shadows、12…23 平衡', () => {
  const p = G.withGrade(G.withGrade(N, 'highlights', 34), 'shadows', -21);
  const arr = G.gradeToArray(p);
  assert.equal(arr.length, 24);
  assert.equal(arr[10], 34, 'arr[10] 必须是 highlights');
  assert.equal(arr[11], -21, 'arr[11] 必须是 shadows');
  // 12…23 精确顺序：master(h,s,l) → shadows → midtones → highlights
  const vals = [111, 22, 33, 144, 55, -66, 177, 77, 88, 200, 99, -100];
  let q = N;
  G.GRADE_BALANCE_KEYS.forEach((k, i) => { q = G.withGrade(q, k, vals[i]); });
  const b = G.gradeToArray(q);
  assert.deepEqual(b.slice(12), vals);
});
ok('任一偏离中性即非中性（24 支逐个试；暗角范围的中性值是 50）', () => {
  for (const k of G.GRADE_KEYS) {
    const neutral = G.neutralOf(k);
    const away = neutral + 1;
    const one = G.withGrade(N, k, away);
    assert.equal(G.isNeutralGrade(one), false, `${k}=${away} 仍被判中性`);
    assert.equal(G.getGrade(one, k), away, k);
    // 只动了这一支
    for (const other of G.GRADE_KEYS) {
      if (other === k) continue;
      assert.equal(G.getGrade(one, other), G.neutralOf(other), `${k} 的改动漏到了 ${other}`);
    }
  }
});
ok('暗角范围：App 判「改过」（撤销 / 直出判据），native 判「画面未变」（强度 0）——两边各管一头', () => {
  const only = G.withGrade(N, 'vignette_mid', 30);
  assert.equal(G.getGrade(only, 'vignette_mid'), 30, '值要留住');
  assert.equal(G.isNeutralGrade(only), false, 'App 侧：拖过就是改过（与 sameGrade 同口径）');
  const h = readFileSync(join(ROOT, 'app/entry/src/main/cpp/grade_kernel.h'), 'utf8');
  assert.equal(/vignette_mid - 50\.0\) > 1e-6/.test(h), false, 'native normalise 不看 mid');
});
ok('neutralOf：前 6 支与暗角是 0，暗角范围是 50', () => {
  for (const k of G.GRADE_KEYS) assert.equal(G.neutralOf(k), k === 'vignette_mid' ? 50 : 0, k);
});

console.log('\n2. 夹取与步进');
ok('越界夹到各自量程（前 6 支 ±100 / 黑白场 0…50 / 暗角 ±100 / 暗角范围 0…100）', () => {
  for (const k of G.GRADE_KEYS) {
    const spec = G.gradeSpecOf(k);
    assert.equal(G.clampGrade(k, 1e9), spec.max, k);
    assert.equal(G.clampGrade(k, -1e9), spec.min, k);
    assert.equal(G.clampGrade(k, spec.max + 1), spec.max, k);
    assert.equal(G.clampGrade(k, spec.min - 1), spec.min, k);
  }
});
ok('NaN / ±Infinity → 该键的中性值（暗角范围是 50，不是 0）', () => {
  for (const k of G.GRADE_KEYS) {
    for (const bad of [Number.NaN, Number.POSITIVE_INFINITY, Number.NEGATIVE_INFINITY]) {
      assert.equal(G.clampGrade(k, bad), G.neutralOf(k), `${k} + ${bad}`);
      assert.ok(Number.isFinite(G.gradeToArray(G.withGrade(N, k, bad))[0]));
    }
  }
});
ok('吸到 step（1）：12.4 → 12，12.6 → 13', () => {
  assert.equal(G.clampGrade('contrast', 12.4), 12);
  assert.equal(G.clampGrade('contrast', 12.6), 13);
  assert.equal(G.clampGrade('contrast', -12.6), -13);
  assert.equal(G.clampGrade('black_point', 12.6), 13);
  assert.equal(G.clampGrade('vignette_mid', 49.4), 49);
});
ok('withGrade 不改原对象（快照靠不可变）', () => {
  const base = G.withGrade(N, 'saturation', 30);
  const next = G.withGrade(base, 'vibrance', 10);
  assert.equal(base.vibrance, 0, '原对象被原地改了');
  assert.equal(next.saturation, 30);
  assert.equal(next.vibrance, 10);
});
ok('GRADE_SPECS 量纲：12 支、key 与前 12 个 GRADE_KEYS 同序、各自量程', () => {
  assert.equal(G.GRADE_SPECS.length, 12);
  assert.deepEqual(G.GRADE_SPECS.map((s) => s.key), G.GRADE_KEYS.slice(0, 12));
  const want = {
    temperature: [-100, 100],
    tint: [-100, 100],
    contrast: [-100, 100],
    brightness: [-100, 100],
    saturation: [-100, 100],
    vibrance: [-100, 100],
    black_point: [0, 50],
    white_point: [0, 50],
    vignette: [-100, 100],
    vignette_mid: [0, 100],
    highlights: [-100, 100],
    shadows: [-100, 100]
  };
  for (const s of G.GRADE_SPECS) {
    assert.equal(s.min, want[s.key][0], s.key);
    assert.equal(s.max, want[s.key][1], s.key);
    assert.equal(s.step, 1, s.key);
    assert.equal(s.majorStep, 10, s.key);
    assert.equal(s.decimals, 0, s.key);
    assert.equal(s.scale, 1, s.key);
  }
});
ok('BALANCE_SPECS 量纲：12 支、key 与 GRADE_KEYS 后 12 个同序、量程正确', () => {
  assert.equal(G.BALANCE_SPECS.length, 12);
  assert.deepEqual(G.BALANCE_SPECS.map((s) => s.key), G.GRADE_KEYS.slice(12));
  for (let i = 0; i < G.BALANCE_SPECS.length; i++) {
    const s = G.BALANCE_SPECS[i];
    const attr = G.BALANCE_ATTRS[i % 3];
    assert.equal(s.min, attr === 'lum' ? -100 : 0, s.key);
    assert.equal(s.max, attr === 'hue' ? 360 : (attr === 'sat' ? 100 : 100), s.key);
    assert.equal(s.step, 1, s.key);
    assert.equal(s.scale, 1, s.key);
  }
  assert.deepEqual(G.BALANCE_ATTR_SPECS.map((s) => s.label), G.BALANCE_ATTR_LABELS);
  assert.deepEqual(G.BALANCE_ATTR_SHORT, ['色', '饱', '明']);
});
ok('balanceKeyOf：4 区 × 3 属性 = 12 个键，顺序与 GRADE_BALANCE_KEYS 一致', () => {
  const keys = [];
  for (const z of G.BALANCE_ZONES) {
    for (const a of G.BALANCE_ATTRS) keys.push(G.balanceKeyOf(z, a));
  }
  assert.deepEqual(keys, G.GRADE_BALANCE_KEYS);
  assert.deepEqual(G.BALANCE_ZONE_LABELS, ['全局', '阴影', '中间调', '高光']);
});
ok('gradeSpecOf 每支都查得到自己的定义（含平衡 12 项）', () => {
  for (const k of G.GRADE_KEYS) assert.equal(G.gradeSpecOf(k).key, k);
});

console.log('\n3. delta 往返');
ok('单支改动只出一个键（12 支逐个试）', () => {
  for (const k of G.GRADE_KEYS) {
    const neutral = G.neutralOf(k);
    const next = G.withGrade(N, k, neutral + 25 <= G.gradeSpecOf(k).max ? neutral + 25 : neutral + 10);
    const json = G.gradeDelta(next, N);
    assert.deepEqual(Object.keys(JSON.parse(json)), [k], json);
    assert.equal(JSON.parse(json)[k], G.getGrade(next, k));
  }
});
ok('24 支都改：delta 二十四个键，读回来逐字段相等', () => {
  let p = N;
  const vals = {
    temperature: 12, tint: -8, contrast: 20, brightness: -15, saturation: 35, vibrance: 40,
    black_point: 18, white_point: 22, vignette: -30, vignette_mid: 65,
    highlights: -22, shadows: 16,
    balance_hue_master: 111, balance_sat_master: 22, balance_lum_master: 33,
    balance_hue_shadows: 144, balance_sat_shadows: 55, balance_lum_shadows: -66,
    balance_hue_midtones: 177, balance_sat_midtones: 77, balance_lum_midtones: 88,
    balance_hue_highlights: 200, balance_sat_highlights: 99, balance_lum_highlights: -100
  };
  for (const k of G.GRADE_KEYS) p = G.withGrade(p, k, vals[k]);
  const back = G.parseGrade(JSON.parse(G.gradeJson(p)));
  assert.equal(G.sameGrade(back, p), true, JSON.stringify(back));
  for (const k of G.GRADE_KEYS) assert.equal(G.getGrade(back, k), vals[k], k);
});
ok('delta(同一份, 同一份) === "{}"', () =>
  assert.equal(G.gradeDelta(N, N), '{}'));
ok('sameGrade：只差 1 以内算不同，1e-7 算同（12 支逐个试）', () => {
  for (const k of G.GRADE_KEYS) {
    assert.equal(G.sameGrade(N, G.withGrade(N, k, G.neutralOf(k) + 1)), false, k);
    const tiny = { ...N, [k]: G.neutralOf(k) + 1 + 1e-7 };
    const base = { ...N, [k]: G.neutralOf(k) + 1 };
    assert.equal(G.sameGrade(tiny, base), true, k);
  }
});

console.log('\n4. 序列化兼容（升级用户）');
ok('老 recipe.json 没有 grade 键 → 中性，不抛', () => {
  const back = G.parseGrade(undefined);
  assert.equal(G.isNeutralGrade(back), true);
  assert.equal(G.sameGrade(back, N), true);
});
ok('null / {} / 只写了一部分键 → 缺的按中性补（暗角范围补 50）', () => {
  assert.equal(G.isNeutralGrade(G.parseGrade(null)), true);
  assert.equal(G.isNeutralGrade(G.parseGrade({})), true);
  const half = G.parseGrade({ contrast: 18 });
  assert.equal(half.contrast, 18);
  assert.equal(half.temperature, 0);
  assert.equal(half.vibrance, 0);
  assert.equal(half.black_point, 0);
  assert.equal(half.vignette, 0);
  assert.equal(half.vignette_mid, 50, '缺 vignette_mid 必须补 50（不是 0）');
  assert.equal(half.highlights, 0, '缺 highlights 必须补 0');
  assert.equal(half.shadows, 0, '缺 shadows 必须补 0');
});
ok('老配方（v0.59.12 的 6 键）读回 = 中性，且不抛', () => {
  const old = { temperature: 10, tint: -5, contrast: 12, brightness: 3, saturation: 20, vibrance: 8 };
  const back = G.parseGrade(old);
  assert.equal(back.black_point, 0);
  assert.equal(back.white_point, 0);
  assert.equal(back.vignette, 0);
  assert.equal(back.vignette_mid, 50);
  assert.equal(back.highlights, 0);
  assert.equal(back.shadows, 0);
  assert.equal(G.isNeutralGrade(G.parseGrade({})), true);
  // 老配方整体仍带原来的 6 个值
  for (const k of ['temperature', 'tint', 'contrast', 'brightness', 'saturation', 'vibrance']) {
    assert.equal(G.getGrade(back, k), old[k], k);
  }
});
ok('脏值（字符串 / 越界 / NaN）→ 不会崩，落回范围或中性', () => {
  const dirty = G.parseGrade({
    temperature: '20',
    tint: 1e9,
    contrast: Number.NaN,
    brightness: -1e9,
    saturation: 12.7,
    vibrance: null,
    black_point: 999,
    white_point: -5,
    vignette: Number.NaN,
    vignette_mid: 'x',
    highlights: 1e9,
    shadows: -1e9
  });
  assert.equal(dirty.temperature, 0, '字符串当 0');
  assert.equal(dirty.tint, 100, '越界夹到 100');
  assert.equal(dirty.contrast, 0, 'NaN 当 0');
  assert.equal(dirty.brightness, -100);
  assert.equal(dirty.saturation, 13, '吸到 step');
  assert.equal(dirty.vibrance, 0);
  assert.equal(dirty.black_point, 50, '越界夹到 50');
  assert.equal(dirty.white_point, 0, '负数夹到 0');
  assert.equal(dirty.vignette, 0, 'NaN 当中性');
  assert.equal(dirty.vignette_mid, 50, '字符串当中性 50');
  assert.equal(dirty.highlights, 100, '越界夹到 100');
  assert.equal(dirty.shadows, -100, '越界夹到 -100');
});
ok('parseGrade 之后 gradeToArray 全是有限数', () => {
  const back = G.parseGrade({ temperature: Number.NaN, contrast: 1e9 });
  for (const v of G.gradeToArray(back)) assert.ok(Number.isFinite(v), String(v));
});

console.log('\n4b. 4 区色彩平衡（v0.59.17 / G6）');
ok('12 个新键单项改：getGrade 读回、其它 23 键不动、isNeutralGrade=false、sameGrade 不同', () => {
  for (const k of G.GRADE_BALANCE_KEYS) {
    const away = 7;
    const one = G.withGrade(N, k, away);
    assert.equal(G.getGrade(one, k), away, k);
    for (const other of G.GRADE_KEYS) {
      if (other === k) continue;
      assert.equal(G.getGrade(one, other), G.neutralOf(other), `${k} 的改动漏到了 ${other}`);
    }
    assert.equal(G.isNeutralGrade(one), false, k);
    assert.equal(G.sameGrade(one, N), false, k);
    assert.equal(G.formatGrade(k, away), k.indexOf('balance_lum_') === 0 ? '+7' : '7', k);
  }
});
ok('balanceKeyOf 的键都在 GRADE_KEYS 且下标 = 12 + z*3 + a', () => {
  G.BALANCE_ZONES.forEach((zone, z) => {
    G.BALANCE_ATTRS.forEach((attr, a) => {
      const key = G.balanceKeyOf(zone, attr);
      assert.equal(G.GRADE_KEYS.indexOf(key), 12 + z * 3 + a, `${zone}/${attr}`);
    });
  });
});
ok('isNeutralBalanceZone：只反映本区 3 键', () => {
  for (let z = 0; z < G.BALANCE_ZONES.length; z++) {
    const zone = G.BALANCE_ZONES[z];
    assert.equal(G.isNeutralBalanceZone(N, zone), true, zone);
    for (const attr of G.BALANCE_ATTRS) {
      const p = G.withGrade(N, G.balanceKeyOf(zone, attr), 9);
      assert.equal(G.isNeutralBalanceZone(p, zone), false, `${zone}/${attr}`);
      for (let other = 0; other < G.BALANCE_ZONES.length; other++) {
        if (other === z) continue;
        assert.equal(G.isNeutralBalanceZone(p, G.BALANCE_ZONES[other]), true,
          `${zone}/${attr} 漏到了 ${G.BALANCE_ZONES[other]}`);
      }
    }
  }
});
ok('resetBalanceZone：只清当前区 3 键，其余区原样', () => {
  let p = N;
  for (const k of G.GRADE_BALANCE_KEYS) p = G.withGrade(p, k, 11);
  const reset = G.resetBalanceZone(p, 'midtones');
  assert.equal(G.isNeutralBalanceZone(reset, 'midtones'), true);
  for (const zone of ['master', 'shadows', 'highlights']) {
    assert.equal(G.isNeutralBalanceZone(reset, zone), false, zone);
  }
  // 基础 12 键也不动（暗角范围的中性是 50）
  for (const k of G.GRADE_BASE_KEYS) assert.equal(G.getGrade(reset, k), G.neutralOf(k), k);
});
ok('parseGrade：v0.59.16 的老配方缺 12 个平衡键 → 全中性且不抛', () => {
  const old = {
    temperature: 10, tint: -5, contrast: 12, brightness: 3, saturation: 20, vibrance: 8,
    black_point: 4, white_point: 6, vignette: -12, vignette_mid: 60, highlights: -8, shadows: 9
  };
  const back = G.parseGrade(old);
  assert.equal(G.isNeutralBalanceZone(back, 'master'), true);
  assert.equal(G.isNeutralBalanceZone(back, 'shadows'), true);
  assert.equal(G.isNeutralBalanceZone(back, 'midtones'), true);
  assert.equal(G.isNeutralBalanceZone(back, 'highlights'), true);
  assert.equal(back.highlights, -8);
  assert.equal(back.shadows, 9);
});

console.log('\n5. 下标顺序 = native `read_grade()`');
ok('GRADE_KEYS 顺序固定为 12 基础 + 12 平衡（master→shadows→midtones→highlights）', () => {
  assert.deepEqual(G.GRADE_KEYS, [
    'temperature',
    'tint',
    'contrast',
    'brightness',
    'saturation',
    'vibrance',
    'black_point',
    'white_point',
    'vignette',
    'vignette_mid',
    'highlights',
    'shadows',
    'balance_hue_master',
    'balance_sat_master',
    'balance_lum_master',
    'balance_hue_shadows',
    'balance_sat_shadows',
    'balance_lum_shadows',
    'balance_hue_midtones',
    'balance_sat_midtones',
    'balance_lum_midtones',
    'balance_hue_highlights',
    'balance_sat_highlights',
    'balance_lum_highlights'
  ]);
});
ok('napi_init.cpp 的 `out->x = v[i]` 下标与前 12 个 GRADE_KEYS 一致', () => {
  const cpp = readFileSync(join(ROOT, 'app/entry/src/main/cpp/napi_session.cpp'), 'utf8');
  const re = /out->(temperature|tint|contrast|brightness|saturation|vibrance|black_point|white_point|vignette|vignette_mid|highlights|shadows) =\s*(?:std::clamp\()?v\[(\d+)\]/g;
  const seen = [];
  let m;
  while ((m = re.exec(cpp)) !== null) {
    assert.equal(Number(m[2]), seen.length, `${m[1]} 的下标是 ${m[2]}，应为 ${seen.length}`);
    seen.push(m[1]);
  }
  assert.deepEqual(seen, G.GRADE_KEYS.slice(0, 12));
  // v0.59.17：平衡 12 个从 12 开始、按 h/s/l × z 逐个读。
  assert.equal(/if \(take >= 24u\)/.test(cpp), true, '≥24 才读平衡');
  assert.equal(/out->balance_hue\[z\] = std::clamp\(v\[12 \+ z \* 3 \+ 0\], 0\.0, 360\.0\);/.test(cpp), true);
  assert.equal(/out->balance_sat\[z\] = std::clamp\(v\[12 \+ z \* 3 \+ 1\], 0\.0, 100\.0\);/.test(cpp), true);
  assert.equal(/out->balance_lum\[z\] = std::clamp\(v\[12 \+ z \* 3 \+ 2\], -100\.0, 100\.0\);/.test(cpp), true);
});
ok('napi_init.cpp 的 `read_grade()` 收 6…24 个：n<6 拒、grade_take 分档、≥10/≥12/≥24 才读新键', () => {
  const cpp = readFileSync(join(ROOT, 'app/entry/src/main/cpp/napi_session.cpp'), 'utf8');
  assert.equal(/if \(n < 6\) return false;/.test(cpp), true, '不足 6 个数必须拒');
  assert.equal(/const uint32_t take = latent_grade::grade_take\(n\);/.test(cpp), true, '用 grade_take 分档');
  assert.equal(/if \(take >= 10u\)/.test(cpp), true, '≥10 才读黑白场/暗角');
  assert.equal(/if \(take >= 12u\)/.test(cpp), true, '≥12 才读高光/阴影');
  assert.equal(/out->black_point = std::clamp\(v\[6\], 0\.0, 50\.0\);/.test(cpp), true, 'black 下标/量纲');
  assert.equal(/out->white_point = std::clamp\(v\[7\], 0\.0, 50\.0\);/.test(cpp), true, 'white 下标/量纲');
  assert.equal(/out->vignette = std::clamp\(v\[8\], -100\.0, 100\.0\);/.test(cpp), true, 'vignette 下标/量纲');
  assert.equal(/out->vignette_mid = std::clamp\(v\[9\], 0\.0, 100\.0\);/.test(cpp), true, 'mid 下标/量纲');
  assert.equal(/out->highlights = std::clamp\(v\[10\], -100\.0, 100\.0\);/.test(cpp), true, 'highlights 下标/量纲');
  assert.equal(/out->shadows = std::clamp\(v\[11\], -100\.0, 100\.0\);/.test(cpp), true, 'shadows 下标/量纲');
  assert.equal(/double v\[24\] = \{\};/.test(cpp), true, 'v 扩到 24 槽');
  assert.equal(/v\[9\] = 50\.0;/.test(cpp), true, 'vignette_mid 初值 50');
});
ok('grade_kernel.h：黑白场折进 tone_at、暗角在内层且顺序在 HSL 之后', () => {
  const h = readFileSync(join(ROOT, 'app/entry/src/main/cpp/grade_kernel.h'), 'utf8');
  assert.equal(/double black_point = 0\.0;/.test(h), true, 'Grade::black_point');
  assert.equal(/double vignette_mid = 50\.0;/.test(h), true, 'Grade::vignette_mid 中性 50');
  assert.equal(/if \(t\.do_black\) c = \(c - t\.black\) \/ std::max\(1\.0 - t\.black, 0\.05\);/.test(h), true,
    '黑场公式');
  assert.equal(/if \(t\.do_white\) c = c \/ std::max\(1\.0 - t\.white, 0\.05\);/.test(h), true, '白场公式');
  assert.equal(/inline void apply_vignette\(double& cr, double& cg, double& cb, uint32_t x, uint32_t y, uint32_t w,/.test(h), true,
    'apply_vignette 存在');
  assert.equal(/if \(!t\.do_vignette\) return;/.test(h), true, '全中性整段跳过');
  // v0.59.16 / G6：高光 / 阴影。
  assert.equal(/double highlights = 0\.0;/.test(h), true, 'Grade::highlights');
  assert.equal(/double shadows = 0\.0;/.test(h), true, 'Grade::shadows');
  assert.equal(/std::fabs\(g->highlights\) > 1e-6/.test(h), true, 'normalise 看 highlights');
  assert.equal(/std::fabs\(g->shadows\) > 1e-6/.test(h), true, 'normalise 看 shadows');
  assert.equal(/inline void apply_shadow_highlight\(double& cr, double& cg, double& cb, const Tap& t, double l\)/.test(h),
    true, 'apply_shadow_highlight 存在');
  assert.equal(/if \(!t\.do_shadow && !t\.do_highlight\) return;/.test(h), true, '全中性整段跳过');
  assert.equal(/inline uint32_t grade_take\(uint32_t n\)/.test(h), true, 'grade_take 存在');
  // 顺序：tone_at 里黑/白场在 LGG gain 之后；内层里 apply_vignette 在 apply_hsl 之后。
  const toneIdx = h.indexOf('if (t.do_gain) c *= t.gain_lgg[channel];');
  const blackIdx = h.indexOf('if (t.do_black) c = (c - t.black)');
  assert.ok(toneIdx > 0 && blackIdx > toneIdx, '黑场必须在 LGG gain 之后');
  const hslIdx = h.indexOf('detail::apply_hsl(c0, c1, c2, tap);');
  const vigIdx = h.indexOf('detail::apply_vignette(c0, c1, c2, x, y, w, h, tap);');
  assert.ok(hslIdx > 0 && vigIdx > hslIdx, '暗角必须在 HSL 之后');
  // v0.59.16：LUT → 阴影/高光 → apply_tone。
  const shIdx = h.indexOf('detail::apply_shadow_highlight(c0, c1, c2, tap, detail::luma(c0, c1, c2));');
  const toneCallIdx = h.indexOf('detail::apply_tone(c0, c1, c2, tap);');
  assert.ok(shIdx > 0 && toneCallIdx > shIdx, '阴影/高光必须在 apply_tone 之前');
  // v0.59.17 / G6：4 区平衡。
  assert.equal(/double balance_hue\[4\] = \{0, 0, 0, 0\};/.test(h), true, 'Grade::balance_hue');
  assert.equal(/double balance_sat\[4\] = \{0, 0, 0, 0\};/.test(h), true, 'Grade::balance_sat');
  assert.equal(/double balance_lum\[4\] = \{0, 0, 0, 0\};/.test(h), true, 'Grade::balance_lum');
  assert.equal(/std::fabs\(g->balance_sat\[z\]\) > 1e-6 \|\| std::fabs\(g->balance_lum\[z\]\) > 1e-6/.test(h), true,
    'normalise 只看 sat / lum，不看 hue');
  assert.equal(/inline void apply_balance\(double& cr, double& cg, double& cb, const Tap& t, double l\)/.test(h), true,
    'apply_balance 存在');
  assert.equal(/if \(!t\.do_balance\) return;/.test(h), true, '平衡全中性整段跳过');
  const balIdx = h.indexOf('detail::apply_balance(c0, c1, c2, tap, detail::luma(c0, c1, c2));');
  assert.ok(balIdx > toneCallIdx, '平衡必须在 apply_tone 之后');
  assert.ok(hslIdx > balIdx, '平衡必须在 HSL 之前');
  assert.equal(/if \(n >= 24\) return 24;/.test(h), true, 'grade_take 有 24 档');
});
ok('grade_kernel.h 里没有出现 `set_params` / 引擎键（调色不改引擎）', () => {
  const h = readFileSync(join(ROOT, 'app/entry/src/main/cpp/grade_kernel.h'), 'utf8');
  assert.equal(/set_params/.test(h), false);
});

console.log('\n5b. formatGrade：带符号 / 无符号');
ok('前 6 支、暗角、高光、阴影：带符号，0 显示 0', () => {
  for (const k of ['temperature', 'tint', 'contrast', 'brightness', 'saturation', 'vibrance', 'vignette',
    'highlights', 'shadows']) {
    assert.equal(G.formatGrade(k, 12), '+12', k);
    assert.equal(G.formatGrade(k, -5), '−5', k);
    assert.equal(G.formatGrade(k, 0), '0', k);
  }
});
ok('黑场 / 白场 / 暗角范围 / 平衡色相与饱和：无符号整数，0 仍显示 0', () => {
  for (const k of ['black_point', 'white_point', 'vignette_mid',
    'balance_hue_master', 'balance_sat_master', 'balance_hue_shadows', 'balance_sat_shadows',
    'balance_hue_midtones', 'balance_sat_midtones', 'balance_hue_highlights', 'balance_sat_highlights']) {
    assert.equal(G.formatGrade(k, 12), '12', k);
    assert.equal(G.formatGrade(k, 50), '50', k);
    assert.equal(G.formatGrade(k, 0), '0', k);
  }
  for (const k of ['balance_lum_master', 'balance_lum_shadows', 'balance_lum_midtones', 'balance_lum_highlights']) {
    assert.equal(G.formatGrade(k, 12), '+12', k);
    assert.equal(G.formatGrade(k, -5), '−5', k);
    assert.equal(G.formatGrade(k, 0), '0', k);
  }
  assert.equal(G.formatGrade('vignette_mid', 49.6), '50', '吸到 step 再显示');
});

console.log('\n6. LGG 三色轮（v0.38.0 / B2-1）');
const L = G.neutralLgg();
ok('neutralLgg() = lift 0 / gamma 1 / gain 1（9 项逐个查）', () => {
  for (const k of G.LGG_KEYS) {
    const want = k.startsWith('lift') ? 0 : 1;
    assert.equal(G.getLgg(L, k), want, k);
  }
});
ok('isNeutralLgg(neutral) === true', () => assert.equal(G.isNeutralLgg(L), true));
ok('lggJson(neutral) === "{}"（中性不进配方）', () => assert.equal(G.lggJson(L), '{}'));
ok('lggToArray(neutral) = [0,0,0,1,1,1,1,1,1]', () =>
  assert.deepEqual(G.lggToArray(L), [0, 0, 0, 1, 1, 1, 1, 1, 1]));
ok('neutralLggArray() 与 lggToArray(neutralLgg()) 同一份', () =>
  assert.deepEqual(G.neutralLggArray(), G.lggToArray(L)));
ok('任一键偏离中性即非中性，且不串到别的键（9 支逐个试）', () => {
  for (const k of G.LGG_KEYS) {
    const away = G.withLggUi(L, k, 40);
    assert.equal(G.isNeutralLgg(away), false, `${k}=+40 仍被判中性`);
    assert.equal(G.lggValueToUi(k, G.getLgg(away, k)), 40, k);
    for (const other of G.LGG_KEYS) {
      if (other === k) continue;
      assert.equal(G.getLgg(away, other), G.getLgg(L, other), `${k} 的改动漏到了 ${other}`);
    }
  }
});
ok('UI(−100..100) ↔ 引擎量纲往返稳定（9 支 × 5 个刻度）', () => {
  for (const k of G.LGG_KEYS) {
    for (const ui of [-100, -25, 0, 50, 100]) {
      const native = G.lggUiToValue(k, ui);
      assert.ok(Number.isFinite(native), `${k}@${ui} → ${native}`);
      assert.equal(G.lggValueToUi(k, native), ui, `${k}@${ui} 往返丢精度`);
    }
  }
});
ok('换算方向：liftR +100 = +0.25、gammaR −100 = 0.5、gainR +100 = 2.0', () => {
  assert.equal(G.lggUiToValue('liftR', 100), 0.25);
  assert.equal(G.lggUiToValue('liftR', -100), -0.25);
  assert.equal(G.lggUiToValue('gammaR', -100), 0.5);
  assert.equal(G.lggUiToValue('gainR', 100), 2.0);
  // gamma 是倍率 → 中点 50 应为 √2，而不是 1.5（线性化是本版最容易犯的错）。
  assert.equal(G.lggUiToValue('gammaB', 50), 1.4142);
});
ok('边界夹取：lift ±0.25、gamma/gain 0.5..2.0，NaN 落回中性', () => {
  assert.equal(G.clampLgg('liftR', 9), 0.25);
  assert.equal(G.clampLgg('liftG', -9), -0.25);
  assert.equal(G.clampLgg('gammaG', 9), 2);
  assert.equal(G.clampLgg('gammaB', 0.01), 0.5);
  assert.equal(G.clampLgg('gainR', 9), 2);
  assert.equal(G.clampLgg('gainB', 0.1), 0.5);
  assert.equal(G.clampLgg('gainB', Number.NaN), 1);
  assert.equal(G.clampLgg('liftB', Number.POSITIVE_INFINITY), 0);
});
ok('serialization 兼容：null / undefined / {} / 缺键 / 脏值', () => {
  assert.equal(G.isNeutralLgg(G.parseLgg(null)), true);
  assert.equal(G.isNeutralLgg(G.parseLgg(undefined)), true);
  assert.equal(G.isNeutralLgg(G.parseLgg({})), true);
  assert.equal(G.isNeutralLgg(G.parseLgg({ liftR: 'x', gammaG: Number.NaN })), true);
  const half = G.parseLgg({ gammaB: 1.4142 });
  assert.equal(half.gammaB, 1.4142);
  assert.equal(half.liftR, 0);
  assert.equal(half.gainB, 1);
  const dirty = G.parseLgg({ liftR: 5, gammaR: -1, gainB: 'zzz' });
  assert.equal(dirty.liftR, 0.25, '越界夹到上限');
  assert.equal(dirty.gammaR, 0.5, 'gamma 越界夹到 0.5');
  assert.equal(dirty.gainB, 1, '字符串当中性');
  for (const v of G.lggToArray(G.parseLgg({ liftR: Number.NaN, gainG: 1e9 }))) {
    assert.ok(Number.isFinite(v), String(v));
  }
});
ok('lggJson 只写偏离中性的键', () => {
  const j = JSON.parse(G.lggJson(G.withLggUi(L, 'liftG', 20)));
  assert.deepEqual(Object.keys(j), ['liftG']);
  assert.equal(j.liftG, 0.05);
});
ok('sameLgg：同值 true / 差一个键 false / 容差 1e-4', () => {
  const a = G.withLggUi(L, 'gammaR', 30);
  assert.equal(G.sameLgg(a, G.withLggUi(L, 'gammaR', 30)), true);
  assert.equal(G.sameLgg(a, G.withLggUi(L, 'gammaG', 30)), false);
  // 1e-5 与 1e-3 都小于一格 UI（lift 一格 = 0.0025），所以都吸成 0 → 仍算同值。
  assert.equal(G.sameLgg(a, { ...a, liftR: 1e-5 }), true, '1e-5 吸到 0 后同值');
  assert.equal(G.sameLgg(a, { ...a, liftR: 1e-3 }), true, '1e-3 不足一格，也吸到 0');
  assert.equal(G.sameLgg(a, { ...a, liftR: 0.01 }), false, '0.01 = 4 格，必须算不同');
});
ok('组：lift/gamma/gain 各 3 支，分组判中性 + resetLggGroup 只清这一组', () => {
  assert.deepEqual(G.LGG_GROUP_KEYS, ['lift', 'gamma', 'gain']);
  for (const g of G.LGG_GROUP_KEYS) {
    assert.equal(G.lggSpecsOfGroup(g).length, 3, g);
    for (const spec of G.lggSpecsOfGroup(g)) assert.equal(spec.group, g);
  }
  const touched = G.withLggUi(G.withLggUi(L, 'liftR', 15), 'gainB', -15);
  assert.equal(G.isNeutralLggGroup(touched, 'lift'), false);
  assert.equal(G.isNeutralLggGroup(touched, 'gain'), false);
  assert.equal(G.isNeutralLggGroup(touched, 'gamma'), true);
  const after = G.resetLggGroup(touched, 'lift');
  assert.equal(G.isNeutralLggGroup(after, 'lift'), true);
  assert.equal(G.isNeutralLggGroup(after, 'gain'), false, 'reset 不该动别的组');
  // `after` 的 lift 已清，再清 gain 就整份回到中性；只清一组则不是（上面两条已验）。
  assert.equal(G.isNeutralLgg(after), false, 'lift 清了但 gain 还动着');
  assert.equal(G.isNeutralLgg(G.resetLggGroup(after, 'gain')), true);
});
ok('LGG_SPECS：9 条、label 唯一、顺序 = LGG_KEYS、UI 范围 −100..100', () => {
  assert.equal(G.LGG_SPECS.length, 9);
  assert.deepEqual(G.LGG_SPECS.map((s) => s.key), G.LGG_KEYS);
  assert.equal(new Set(G.LGG_SPECS.map((s) => s.label)).size, 9);
  for (const spec of G.LGG_SPECS) {
    assert.equal(spec.min, -100, spec.key);
    assert.equal(spec.max, 100, spec.key);
    assert.equal(spec.step, 1, spec.key);
    assert.ok(spec.channel === 'R' || spec.channel === 'G' || spec.channel === 'B', spec.key);
  }
});

console.log('\n7. LGG 下标顺序 = native `read_lgg()`');
ok('LGG_KEYS 顺序固定为 lift RGB / gamma RGB / gain RGB', () => {
  assert.deepEqual(G.LGG_KEYS, [
    'liftR', 'liftG', 'liftB',
    'gammaR', 'gammaG', 'gammaB',
    'gainR', 'gainG', 'gainB'
  ]);
});
ok('napi_init.cpp 的 `read_lgg()` 下标与 LGG_KEYS 一致（v[c] / v[3+c] / v[6+c]）', () => {
  const cpp = readFileSync(join(ROOT, 'app/entry/src/main/cpp/napi_session.cpp'), 'utf8');
  assert.equal(/out->lift\[c\] = std::clamp\(v\[c\]/.test(cpp), true, 'lift 下标');
  assert.equal(/out->gamma\[c\] = std::clamp\(v\[3 \+ c\]/.test(cpp), true, 'gamma 下标');
  assert.equal(/out->gain\[c\] = std::clamp\(v\[6 \+ c\]/.test(cpp), true, 'gain 下标');
  assert.equal(/n < 9\) return false;/.test(cpp), true, '不足 9 个数必须当中性');
});
ok('grade_kernel.h 的 Grade 有 lift/gamma/gain 且中性是 0/1/1', () => {
  const h = readFileSync(join(ROOT, 'app/entry/src/main/cpp/grade_kernel.h'), 'utf8');
  assert.equal(/double lift\[3\]\s*=\s*\{0\.0, 0\.0, 0\.0\}/.test(h), true, 'lift 默认');
  assert.equal(/double gamma\[3\]\s*=\s*\{1\.0, 1\.0, 1\.0\}/.test(h), true, 'gamma 默认');
  assert.equal(/double gain\[3\]\s*=\s*\{1\.0, 1\.0, 1\.0\}/.test(h), true, 'gain 默认');
});

console.log('\n8. 曲线：中性 = 恒等（v0.39.0；v0.42.0 起 x/y 交错）');
ok('neutralCurve() = 5 点 × (x, y)，x = y = 0 / .25 / .5 / .75 / 1', () => {
  assert.deepEqual(G.neutralCurve(), [0, 0, 0.25, 0.25, 0.5, 0.5, 0.75, 0.75, 1, 1]);
  assert.equal(G.neutralCurve().length, G.CURVE_VALUES);
});
ok('neutralCurves() 四条通道都判中性', () => {
  const c = G.neutralCurves();
  assert.equal(G.isNeutralCurves(c), true);
  for (const ch of G.CURVE_CHANNELS) {
    assert.deepEqual(G.curveOf(c, ch), G.neutralCurve(), ch);
    assert.equal(G.isNeutralCurve(G.curveOf(c, ch)), true, ch);
  }
  assert.equal(G.isCurveTouched(c), false);
});
ok('CURVE_CHANNELS / 标签 / 最小 x 间距', () => {
  assert.deepEqual(G.CURVE_CHANNELS, ['rgb', 'r', 'g', 'b']);
  assert.deepEqual(G.CURVE_CHANNEL_LABELS, ['RGB', 'R', 'G', 'B']);
  assert.deepEqual(G.CURVE_X, [0, 0.25, 0.5, 0.75, 1]);
  assert.equal(G.CURVE_POINTS, 5);
  assert.equal(G.CURVE_MIN_GAP, 0.05);
});

console.log('\n9. 单调、夹取与 X 拖动');
ok('旧格式（5 个纯 y）被 clampCurve() 补 x 并修成单调（首末 x 仍是 0 / 1）', () => {
  const fixed = G.clampCurve([0, 0.9, 0.1, 0.95, 1]);
  assert.equal(fixed.length, G.CURVE_VALUES);
  assert.deepEqual([fixed[0], fixed[2], fixed[4], fixed[6], fixed[8]], G.CURVE_X);
  assert.deepEqual([fixed[1], fixed[3], fixed[5], fixed[7], fixed[9]], [0, 0.9, 0.9, 0.95, 1]);
  assert.equal(G.isMonotoneCurve(fixed), true);
});
ok('越界 y 夹到 0…1；越界 x 被邻居按 GAP 夹住', () => {
  const fixed = G.clampCurve([-1, 2, 0.5, 0.5, 3]);
  assert.equal(fixed[1], 0);
  assert.equal(fixed[9], 1);
  for (const y of [fixed[1], fixed[3], fixed[5], fixed[7], fixed[9]]) {
    assert.ok(y >= 0 && y <= 1, String(y));
  }
  assert.equal(G.isMonotoneCurve(fixed), true);
});
ok('X 拖动：中点拖过右邻居被夹在 neighborX − 0.05', () => {
  const moved = G.clampCurve([0, 0, 0.9, 0.25, 0.5, 0.5, 0.75, 0.75, 1, 1]);
  assert.equal(moved[2], 0.45, '点 1 被点 2（x=0.5）夹住');
  assert.equal(moved[4], 0.5, '点 2 没被推走');
  assert.deepEqual([moved[0], moved[2], moved[4], moved[6], moved[8]], [0, 0.45, 0.5, 0.75, 1]);
});
ok('X 拖动：中点拖过左邻居被夹在 neighborX + 0.05', () => {
  const moved = G.clampCurve([0, 0, 0.2, 0.25, 0.1, 0.5, 0.75, 0.75, 1, 1]);
  assert.deepEqual([moved[0], moved[2], moved[4], moved[6], moved[8]], [0, 0.05, 0.1, 0.75, 1]);
  assert.equal(G.isMonotoneCurve(moved), true);
});
ok('X 拖动：首尾点 x 锁 0 / 1（只动 y）', () => {
  const c0 = G.neutralCurves();
  const head = G.curveOf(G.withCurvePoint(c0, 'rgb', 0, 0.1, 0.5), 'rgb');
  assert.equal(head[0], 0, '首点 x 仍 0');
  assert.equal(head[1], 0.1, '首点 y 可动');
  const tail = G.curveOf(G.withCurvePoint(c0, 'rgb', 4, 0.9, 0.5), 'rgb');
  assert.equal(tail[8], 1, '末点 x 仍 1');
  assert.equal(tail[9], 0.9, '末点 y 可动');
});
ok('X 显式参数：withCurvePoint(..., x, y) 不再有模块级侧信道', () => {
  assert.equal('stageCurveX' in G, false, '侧信道函数已删除');
  assert.equal('clearStagedCurveX' in G, false, '侧信道清理函数已删除');
  const c0 = G.neutralCurves();
  const m = G.curveOf(G.withCurvePoint(c0, 'rgb', 1, 0.25, 0.9), 'rgb');
  assert.equal(m[2], 0.45, 'x 显式传入并被邻居夹住');
  assert.equal(m[3], 0.25);
  const again = G.curveOf(G.withCurvePoint(c0, 'rgb', 1, 0.25), 'rgb');
  assert.equal(again[2], 0.25, '不传 x 时回落到原点 x（无残留状态）');
});
ok('withCurvePoint()：y 被左右邻居夹住、保持单调', () => {
  const c0 = G.neutralCurves();
  const up = G.curveOf(G.withCurvePoint(c0, 'rgb', 1, 0.9), 'rgb');
  assert.equal(up[3], 0.5, '被右侧邻居（0.5）夹住');
  const dn = G.curveOf(G.withCurvePoint(c0, 'rgb', 3, 0.1), 'rgb');
  assert.equal(dn[7], 0.5, '被左侧邻居（0.5）夹住');
  assert.equal(G.isMonotoneCurve(up), true);
  assert.equal(G.isMonotoneCurve(dn), true);
  const moved = G.withCurvePoint(c0, 'r', 2, 0.6);
  assert.equal(G.curveOf(moved, 'r')[5], 0.6);
  assert.equal(G.isNeutralCurve(G.curveOf(moved, 'rgb')), true, '只动 R 通道');
  assert.equal(G.isNeutralCurves(moved), false);
});
ok('resetCurve() 只重置本通道', () => {
  const c = G.withCurvePoint(G.neutralCurves(), 'g', 2, 0.62);
  assert.equal(G.isNeutralCurves(c), false);
  assert.equal(G.isNeutralCurves(G.resetCurve(c, 'g')), true);
});
ok('非有限 / 长度不对 ⇒ 回落中性（不抛异常）', () => {
  const fixed = G.clampCurve([0, 0.1, NaN, 0.9, 1]);
  assert.deepEqual(fixed, [0, 0, 0.25, 0.1, 0.5, 0.5, 0.75, 0.9, 1, 1]);
  assert.deepEqual(G.clampCurve([0, 0.5]), G.neutralCurve());
  assert.deepEqual(G.clampCurve([]), G.neutralCurve());
  assert.deepEqual(G.clampCurve(null), G.neutralCurve());
});

console.log('\n10. 序列化兼容（老配方没有 curves 键）');
ok('parseCurves(undefined / null / {} / 脏值) 一律中性', () => {
  for (const raw of [undefined, null, {}, 'nonsense', 0, []]) {
    const c = G.parseCurves(raw);
    assert.equal(G.isNeutralCurves(c), true, JSON.stringify(raw));
  }
});
ok('老格式兼容：只有 5 个 y 的通道按 x = 0/.25/.5/.75/1 读回，y 不丢', () => {
  const c = G.parseCurves({ rgb: [0, 0.1, 0.5, 0.9, 1] });
  const pts = G.curveOf(c, 'rgb');
  assert.deepEqual(pts, [0, 0, 0.25, 0.1, 0.5, 0.5, 0.75, 0.9, 1, 1]);
  assert.equal(G.sameCurve(pts, [0, 0.1, 0.5, 0.9, 1]), true, '新老格式等价');
  assert.equal(G.isNeutralCurve(G.curveOf(c, 'r')), true);
  assert.equal(G.isNeutralCurve(G.curveOf(c, 'g')), true);
  assert.equal(G.isNeutralCurve(G.curveOf(c, 'b')), true);
});
ok('脏配方（字符串 / NaN / 逆序 / 超范围）被修成合法单调曲线', () => {
  const c = G.parseCurves({
    rgb: 'x',
    r: [0, NaN, 0.9, 0.1, 1],
    g: [-5, 9, 0.5, 0.5, 7],
    b: [0, 0.25, 0.5, 0.75, 1]
  });
  for (const ch of G.CURVE_CHANNELS) {
    const pts = G.curveOf(c, ch);
    assert.equal(pts.length, G.CURVE_VALUES, ch);
    assert.equal(pts[0], 0, ch);
    assert.equal(pts[8], 1, ch);
    assert.equal(G.isMonotoneCurve(pts), true, ch);
  }
});
ok('往返：parseCurves(neutralCurves()) 仍判中性，同一份真值 sameCurves', () => {
  const c = G.neutralCurves();
  assert.equal(G.sameCurves(G.parseCurves(c), c), true);
  assert.equal(G.isNeutralCurves(G.parseCurves(c)), true);
  const s = G.withCurvePoint(c, 'b', 2, 0.4);
  assert.equal(G.sameCurves(G.parseCurves(s), s), true);
});

console.log('\n11. 坐标换算 + 20 数映射 = native `read_curves()`');
ok('evalCurve() 按真实 x 找段（x 不等距）', () => {
  const s = [0, 0, 0.2, 0.2, 0.5, 0.5, 0.9, 0.9, 1, 1];
  assert.ok(Math.abs(G.evalCurve(s, 0.1) - 0.1) < 1e-9);
  assert.ok(Math.abs(G.evalCurve(s, 0.35) - 0.35) < 1e-9);
  assert.ok(Math.abs(G.evalCurve(s, 0.6) - 0.6) < 1e-9);
  assert.equal(G.evalCurve(s, 0), 0);
  assert.equal(G.evalCurve(s, 1), 1);
  assert.equal(G.evalCurve(s, -1), 0, 'x<0 夹到 y0');
  assert.equal(G.evalCurve(s, 2), 1, 'x>1 夹到 y4');
});
ok('sampleCurve() 在非等距 x 上仍然单调、端点不变', () => {
  const s = [0, 0, 0.2, 0.4, 0.5, 0.5, 0.9, 0.9, 1, 1];
  const pts = G.sampleCurve(s, 41);
  assert.equal(pts.length, 41);
  assert.equal(pts[0], 0);
  assert.equal(pts[40], 1);
  for (let i = 1; i < pts.length; i++) assert.ok(pts[i] >= pts[i - 1], `采样 ${i} 逆序`);
});
ok('curveToArray() 把可变 x 的曲线原样下发（v0.55.0：不再重采样到等距 x）', () => {
  // x1 被拖到 0.2：控制点 (0.2, 0.4) 原样进 native，由 curve_at_xy() 按真实 x 求值。
  const c = { rgb: [0, 0, 0.2, 0.4, 0.5, 0.5, 0.9, 0.9, 1, 1], r: [], g: [], b: [] };
  const a = G.curveToArray(c);
  assert.equal(a.length, 40);
  assert.deepEqual(a.slice(0, 10), [0, 0, 0.2, 0.4, 0.5, 0.5, 0.9, 0.9, 1, 1]);
  assert.deepEqual(a.slice(10, 20), [0, 0, 0.25, 0.25, 0.5, 0.5, 0.75, 0.75, 1, 1], '缺字段按中性');
});
ok('curveToArray() 顺序 rgb / r / g / b，共 40 个数（老格式 y 原样映射、x 补等距）', () => {
  const c = {
    rgb: [0, 0.1, 0.5, 0.9, 1],
    r: [0, 0.2, 0.5, 0.8, 1],
    g: [0, 0.3, 0.5, 0.7, 1],
    b: [0, 0.4, 0.5, 0.6, 1]
  };
  const a = G.curveToArray(c);
  assert.equal(a.length, 40);
  const ysOf = (ch) => [1, 3, 5, 7, 9].map((k) => a[ch * 10 + k]);
  const xsOf = (ch) => [0, 2, 4, 6, 8].map((k) => a[ch * 10 + k]);
  assert.deepEqual(ysOf(0), c.rgb);
  assert.deepEqual(ysOf(1), c.r);
  assert.deepEqual(ysOf(2), c.g);
  assert.deepEqual(ysOf(3), c.b);
  for (let ch = 0; ch < 4; ch++) assert.deepEqual(xsOf(ch), [0, 0.25, 0.5, 0.75, 1], '老格式的 x 就是等距网格');
  assert.deepEqual(G.neutralCurvesArray(),
    new Array(40).fill(0).map((_v, i) => Math.floor((i % 10) / 2) * 0.25));
});
ok('napi_init.cpp 的 `read_curves()` 与 curveToArray() 同序（40 个数 ch*10+i*2；仍收旧的 20 个 ch*5+i）', () => {
  const cpp = readFileSync(join(ROOT, 'app/entry/src/main/cpp/napi_session.cpp'), 'utf8');
  assert.equal(/if \(n < 20\) return false;/.test(cpp), true, '不足 20 个数必须当中性');
  assert.equal(/const bool with_x = n >= 40;/.test(cpp), true, '≥ 40 才按带 x 读');
  assert.equal(/x\[i\] = std::clamp\(v\[ch \* 10 \+ i \* 2\]/.test(cpp), true, 'x 下标');
  assert.equal(/y\[i\] = std::clamp\(v\[ch \* 10 \+ i \* 2 \+ 1\]/.test(cpp), true, 'y 下标');
  assert.equal(/y\[i\] = std::clamp\(v\[ch \* 5 \+ i\]/.test(cpp), true, '旧 ABI：ch*5+i 下标');
  assert.equal(/y\[0\] = 0\.0;/.test(cpp), false, '首点 y 不再钉 0（v0.42.0）');
  assert.equal(/y\[4\] = 1\.0;/.test(cpp), false, '末点 y 不再钉 1（v0.42.0）');
  assert.equal(/for \(int i = 1; i < 5; \+\+i\) \{/.test(cpp), true, 'native 侧单调修正覆盖末点');
  assert.equal(/if \(y\[i\] < y\[i - 1\]\) y\[i\] = y\[i - 1\];/.test(cpp), true, 'native 侧单调修正');
});
ok('grade_kernel.h：4×5 中性默认 + curve_at 折表', () => {
  const h = readFileSync(join(ROOT, 'app/entry/src/main/cpp/grade_kernel.h'), 'utf8');
  assert.equal(/double curve\[4\]\[5\]/.test(h), true, 'Grade::curve');
  assert.equal(/inline double curve_at_grid\(const double y\[5\], double x\)/.test(h), true, '等距旧公式保留');
  assert.equal(/inline double curve_at\(const Tap& t, int ch, double v\)/.test(h), true, 'curve_at');
  assert.equal(/v = curve_at\(t, 0, v\);/.test(h), true, '主曲线先');
  assert.equal(/v = curve_at\(t, ch \+ 1, v\);/.test(h), true, '再单通道');
});
ok('S 曲线样例：sampleCurve() 严格非递减、阴影暗 / 高光亮的形状', () => {
  const s = [0, 0.14, 0.5, 0.86, 1];
  assert.equal(G.isMonotoneCurve(s), true);
  const pts = G.sampleCurve(s, 41);
  assert.equal(pts.length, 41);
  assert.equal(pts[0], 0);
  assert.equal(pts[40], 1);
  for (let i = 1; i < pts.length; i++) assert.ok(pts[i] >= pts[i - 1], `采样 ${i} 逆序`);
  assert.ok(pts[8] < 8 / 40, '0.2 处被压暗');
  assert.ok(pts[32] > 32 / 40, '0.8 处被提亮');
  assert.ok(Math.abs(G.evalCurve(s, 0.5) - 0.5) < 1e-9, '中间调不动');
  assert.equal(G.evalCurve(s, -1), 0, 'x<0 夹到 y0');
  assert.equal(G.evalCurve(s, 2), 1, 'x>1 夹到 y4');
});

console.log('\n12. HSL 八带：中性 = 恒等');
ok('neutralHsl() 八带 × 三属性全 0，且判中性', () => {
  const h = G.neutralHsl();
  assert.equal(h.bands.length, G.HSL_BAND_COUNT);
  assert.equal(G.HSL_BAND_COUNT, 8);
  assert.equal(G.HSL_ATTRS.length, 3);
  for (let b = 0; b < 8; b++) {
    for (const a of G.HSL_ATTRS) assert.equal(G.getHsl(h, b, a), 0, `${b}/${a}`);
    assert.equal(G.isNeutralHslBand(h, b), true, `band ${b}`);
  }
  assert.equal(G.isNeutralHsl(h), true);
});
ok('hslToArray() 长 24、全 0；neutralHslArray() 与之逐项相等', () => {
  const a = G.hslToArray(G.neutralHsl());
  assert.equal(a.length, 24);
  assert.deepEqual(a, new Array(24).fill(0));
  assert.deepEqual(G.neutralHslArray(), a);
});
ok('往返：parseHsl(neutralHsl()) 仍判中性，sameHsl 真值', () => {
  const h = G.neutralHsl();
  assert.equal(G.isNeutralHsl(G.parseHsl(h)), true);
  assert.equal(G.sameHsl(G.parseHsl(h), h), true);
});

console.log('\n13. HSL 夹取（色相 ±30° / 饱和·明度 −100…100）');
ok('withHslBand 越界夹到量程，且四舍五入到 1', () => {
  let h = G.withHslBand(G.neutralHsl(), 0, 'hue', 45);
  assert.equal(G.getHsl(h, 0, 'hue'), 30, '色相上限 30');
  h = G.withHslBand(h, 0, 'sat', -300);
  assert.equal(G.getHsl(h, 0, 'sat'), -100, '饱和下限 -100');
  h = G.withHslBand(h, 0, 'lum', 1000);
  assert.equal(G.getHsl(h, 0, 'lum'), 100, '明度上限 100');
  h = G.withHslBand(h, 1, 'hue', 12.6);
  assert.equal(G.getHsl(h, 1, 'hue'), 13, '四舍五入');
  h = G.withHslBand(h, 1, 'hue', -12.6);
  assert.equal(G.getHsl(h, 1, 'hue'), -13, '四舍五入（负）');
});
ok('NaN / Infinity → 中性 0（不会把 NaN 带进 native）', () => {
  let h = G.withHslBand(G.neutralHsl(), 2, 'sat', Number.NaN);
  assert.equal(G.getHsl(h, 2, 'sat'), 0);
  h = G.withHslBand(G.neutralHsl(), 2, 'lum', Number.POSITIVE_INFINITY);
  assert.equal(G.getHsl(h, 2, 'lum'), 0);
  assert.equal(G.clampHslValue('hue', Number.NEGATIVE_INFINITY), 0);
});
ok('带号越界不报错也不改（withHslBand / resetHslBand 对 8 / -1 原样返回）', () => {
  const base = G.withHslBand(G.neutralHsl(), 3, 'sat', 20);
  assert.equal(G.sameHsl(G.withHslBand(base, 8, 'sat', 50), base), true);
  assert.equal(G.sameHsl(G.withHslBand(base, -1, 'sat', 50), base), true);
  assert.equal(G.sameHsl(G.resetHslBand(base, 9), base), true);
  assert.equal(G.getHsl(base, 9, 'sat'), 0, '越界读回 0');
});
ok('clampHsl 形状不对（不是数组 / 少于 8 项 / 脏值）→ 缺的补中性、多的丢掉', () => {
  for (const raw of [null, undefined, {}, { bands: [] }, { bands: 'x' }]) {
    const c = G.clampHsl(raw);
    assert.equal(c.bands.length, 8);
    assert.equal(G.isNeutralHsl(c), true, JSON.stringify(raw));
  }
  const dirty = G.clampHsl({ bands: [{ hue: 999, sat: Number.NaN, lum: Number.POSITIVE_INFINITY }] });
  assert.equal(dirty.bands.length, 8);
  assert.equal(G.getHsl(dirty, 0, 'hue'), 30);
  assert.equal(G.getHsl(dirty, 0, 'sat'), 0);
  assert.equal(G.getHsl(dirty, 0, 'lum'), 0);
  assert.equal(G.isNeutralHslBand(dirty, 1), true, '补上来的带是中性');
});
ok('不可变：withHslBand / resetHslBand / copyHsl 都不能改到原对象', () => {
  const base = G.withHslBand(G.neutralHsl(), 4, 'hue', -20);
  const before = JSON.stringify(base);
  G.withHslBand(base, 4, 'sat', 60);
  G.resetHslBand(base, 4);
  G.copyHsl(base).bands[4].hue = 999;
  assert.equal(JSON.stringify(base), before);
  assert.equal(G.resetHslBand(base, 4).bands[4].hue, 0);
  assert.equal(G.getHsl(base, 4, 'sat'), 0, '只动了一个属性');
});

console.log('\n14. 24 数映射 = native `read_hsl()`');
ok('hslToArray() 顺序 band 大序 × (hue, sat, lum)，共 24 个数', () => {
  let h = G.neutralHsl();
  for (let b = 0; b < 8; b++) {
    h = G.withHslBand(h, b, 'hue', b * 3);
    h = G.withHslBand(h, b, 'sat', -b * 5);
    h = G.withHslBand(h, b, 'lum', b * 10);
  }
  const a = G.hslToArray(h);
  assert.equal(a.length, 24);
  for (let b = 0; b < 8; b++) {
    assert.equal(a[b * 3 + 0], b * 3, `band ${b} hue`);
    assert.equal(a[b * 3 + 1], -b * 5, `band ${b} sat`);
    assert.equal(a[b * 3 + 2], b * 10, `band ${b} lum`);
  }
});
ok('napi_init.cpp 的 `read_hsl()` 与 hslToArray() 同序（b*3+0/1/2），且不足 24 个当中性', () => {
  const cpp = readFileSync(join(ROOT, 'app/entry/src/main/cpp/napi_session.cpp'), 'utf8');
  assert.equal(/if \(n < 24\) return false;/.test(cpp), true, '不足 24 个数必须当中性');
  assert.equal(/out->hsl\[b\]\[0\] = std::clamp\(v\[b \* 3 \+ 0\]/.test(cpp), true, 'hue = b*3+0');
  assert.equal(/out->hsl\[b\]\[1\] = std::clamp\(v\[b \* 3 \+ 1\]/.test(cpp), true, 'sat = b*3+1');
  assert.equal(/out->hsl\[b\]\[2\] = std::clamp\(v\[b \* 3 \+ 2\]/.test(cpp), true, 'lum = b*3+2');
});
ok('三个入口都接上了 hsl（render args[7] / regrade args[6] / gradeRgba8 args[6]）', () => {
  const cpp = readFileSync(join(ROOT, 'app/entry/src/main/cpp/napi_session.cpp'), 'utf8');
  assert.equal((cpp.match(/read_hsl\(env, args\[/g) || []).length, 3, 'read_hsl 调用点');
  assert.equal(/if \(argc >= 8\) read_hsl\(env, args\[7\], &grade\);/.test(cpp), true);
  assert.equal((cpp.match(/if \(argc >= 7\) read_hsl\(env, args\[6\], &grade\);/g) || []).length, 2);
  const dts = readFileSync(join(ROOT, 'app/entry/src/main/cpp/types/liblatent/Index.d.ts'), 'utf8');
  assert.equal((dts.match(/hsl\?: number\[\]/g) || []).length, 3, 'Index.d.ts 三个方法都有 hsl');
});
ok('入口的 argc 槽位够放下 hsl（否则 napi 静默丢参，args[6/7] 永远是 undefined）', () => {
  const cpp = readFileSync(join(ROOT, 'app/entry/src/main/cpp/napi_session.cpp'), 'utf8');
  const body = (name) => {
    const i = cpp.indexOf('napi_value ' + name + '(');
    assert.ok(i > 0, name + ' 找不到');
    return cpp.slice(i, i + 600);
  };
  // render: token,tier,reprint,logPath,grade,lgg,curves,hsl,inMemory = 9（v0.54.1 / B3 +1）
  assert.equal(/size_t argc = 9;/.test(body('RenderSession')), true, 'render argc=9');
  assert.equal(/napi_value args\[9\]/.test(body('RenderSession')), true, 'render args[9]');
  // regrade: token,tier,grade,logPath,lgg,curves,hsl,inMemory = 8（v0.54.1 / B3 +1）
  assert.equal(/size_t argc = 8;/.test(body('Regrade')), true, 'regrade argc=8');
  assert.equal(/napi_value args\[8\]/.test(body('Regrade')), true, 'regrade args[8]');
  // gradeRgba8: buf,w,h,grade,lgg,curves,hsl = 7
  assert.equal(/size_t argc = 7;/.test(body('GradeRgba8')), true, 'gradeRgba8 argc=7');
  assert.equal(/napi_value args\[7\]/.test(body('GradeRgba8')), true, 'gradeRgba8 args[7]');
});

ok('B3：live 帧走内存（render/regrade 的 inMemory 形参与 takeFrame 成对存在）', () => {
  const cpp = ['napi_init.cpp', 'napi_session.cpp']
    .map((f) => readFileSync(join(ROOT, 'app/entry/src/main/cpp', f), 'utf8')).join('\n');
  // 提交给 JS 的入口必须真的注册，否则 ArkTS 侧 `latent.takeFrame` 是 undefined。
  assert.equal(/\{"takeFrame", nullptr, TakeFrame,/.test(cpp), true, 'takeFrame 已注册');
  // render：只有 live 档留在内存，其它档（导出）仍要落盘给 exportService 用。
  assert.equal(/keep_in_memory = in_memory && tier == "live"/.test(cpp), true,
    'render 只对 live 去文件化');
  // 交接是零拷贝：external ArrayBuffer + 释放 finalizer，不是 memcpy 一份回去。
  assert.equal(/napi_create_external_arraybuffer\(/.test(cpp), true, 'external ArrayBuffer');
  assert.equal(/free_owned_frame/.test(cpp), true, '有 finalizer 释放持有者');
  // 交出去之后同一帧不能再给第二次。
  assert.equal(cpp.includes('std::move(slot.frame8)'), true, '取走即清空（move 进持有者）');
});
ok('grade_kernel.h：Grade::hsl[8][3] + apply_hsl + do_hsl 快速路径 + 带中心与 ArkTS 一致', () => {
  const h = readFileSync(join(ROOT, 'app/entry/src/main/cpp/grade_kernel.h'), 'utf8');
  assert.equal(/double hsl\[8\]\[3\]/.test(h), true, 'Grade::hsl');
  assert.equal(/inline void apply_hsl\(double& cr, double& cg, double& cb, const Tap& t\)/.test(h), true,
    'apply_hsl');
  assert.equal(/if \(!t\.do_hsl\) return;/.test(h), true, '全中性整段跳过（A1）');
  assert.equal(
    /kHslCenters\[8\] = \{0\.0, 30\.0, 60\.0, 120\.0, 180\.0, 240\.0, 280\.0, 320\.0\}/.test(h),
    true, '带中心与 ArkTS 一致');
});

console.log('\n15. HSL 序列化与老配方兼容');
ok('parseHsl: 缺键 / null / 空对象 → 中性，不抛', () => {
  for (const raw of [null, undefined, {}, { bands: null }]) {
    assert.equal(G.isNeutralHsl(G.parseHsl(raw)), true, JSON.stringify(raw));
  }
});
ok('往返：parseHsl(withHslBand(…)) 与原值逐项相等（JSON 一轮也一样）', () => {
  let h = G.neutralHsl();
  h = G.withHslBand(h, 0, 'hue', 12);
  h = G.withHslBand(h, 4, 'sat', -35);
  h = G.withHslBand(h, 7, 'lum', 8);
  assert.equal(G.sameHsl(G.parseHsl(h), h), true);
  const viaJson = G.parseHsl(JSON.parse(JSON.stringify(h)));
  assert.equal(G.sameHsl(viaJson, h), true);
  assert.deepEqual(G.hslToArray(G.parseHsl(JSON.parse(JSON.stringify(h)))), G.hslToArray(h));
});
ok('三处持久化与恢复都带上 hsl（且补齐了 lgg 的不对称）', () => {
  const vm = readFileSync(join(ROOT, 'app/entry/src/main/ets/viewmodels/EditorVM.ets'), 'utf8');
  assert.equal(/this\.hsl = parseHsl\(recipe\.hsl\);/.test(vm), true, 'applyRecipe');
  assert.equal(/hsl: copyHsl\(this\.hsl\),/.test(vm), true, 'persistRecipeNow');
  assert.equal(/this\.hsl = parseHsl\(snap\.hsl\);/.test(vm), true, 'applySnapshot');
  // v0.39.0 的不对称：lgg 写盘与读回都漏了，v0.41.0 补上。
  assert.equal(/lgg: copyLgg\(this\.lgg\),/.test(vm), true, 'persistRecipeNow 写 lgg');
  assert.equal(/this\.lgg = parseLgg\(recipe\.lgg\);/.test(vm), true, 'applyRecipe 读 lgg');
  const store = readFileSync(join(ROOT, 'app/entry/src/main/ets/services/projectStore.ets'), 'utf8');
  assert.equal((store.match(/hsl: parseHsl\(recipe\.hsl\),/g) || []).length, 2, '建项 + 保存');
  assert.equal(/hsl\?: HslParams;/.test(store), true, 'Recipe.hsl');
});

console.log('\n16. HSL 带边界混合单调（与 native band_weights 同构）');
ok('任意角度：只有两带有权重、权重和恒为 1、t ∈ [0,1)', () => {
  for (let d = 0; d < 3600; d++) {
    const hue = d / 10;
    const w = G.hslBandWeights(hue);
    assert.ok(w.t >= 0 && w.t < 1, `t=${w.t} @${hue}`);
    assert.ok(w.i0 >= 0 && w.i0 < 8 && w.i1 >= 0 && w.i1 < 8, `bands @${hue}`);
    let sum = 0;
    for (let b = 0; b < 8; b++) sum += G.hslBandWeightOf(hue, b);
    assert.ok(Math.abs(sum - 1) < 1e-9, `sum=${sum} @${hue}`);
    assert.ok(Math.abs(G.hslBandWeightOf(hue, w.i0) - (1 - w.t)) < 1e-12);
    assert.ok(Math.abs(G.hslBandWeightOf(hue, w.i1) - w.t) < 1e-12);
  }
});
ok('带中心处自己权重恰 1，中点处两带各 0.5', () => {
  for (let b = 0; b < 8; b++) {
    assert.equal(G.hslBandWeightOf(G.HSL_BAND_CENTERS[b], b), 1, `center ${b}`);
  }
  assert.ok(Math.abs(G.hslBandWeightOf(15, 0) - 0.5) < 1e-12);
  assert.ok(Math.abs(G.hslBandWeightOf(15, 1) - 0.5) < 1e-12);
  assert.ok(Math.abs(G.hslBandWeightOf(90, 2) - 0.5) < 1e-12, '黄 60 → 绿 120 中点');
});
ok('段内单调：主带权重递减、次带递增，且无跳变（无硬边）', () => {
  const centers = G.HSL_BAND_CENTERS.concat([360]);
  for (let k = 0; k < 8; k++) {
    const lo = centers[k];
    const hi = centers[k + 1];
    let prevA = 1;
    let prevB = 0;
    for (let i = 1; i <= 40; i++) {
      const hue = lo + (hi - lo) * (i / 40);
      const a = G.hslBandWeightOf(hue, k);
      const b = G.hslBandWeightOf(hue, k === 7 ? 0 : k + 1);
      assert.ok(a < prevA + 1e-12 && b > prevB - 1e-12, `段 ${k} @${hue} 非单调`);
      assert.ok(prevA - a < 0.51, `段 ${k} @${hue} 跳变 ${prevA - a}`);
      prevA = a;
      prevB = b;
    }
  }
});
ok('首尾环绕：350° 落在 320–360 段，且越过 360° 等价于 0°', () => {
  assert.ok(Math.abs(G.hslBandWeightOf(350, 0) - 0.75) < 1e-12, '品红→红');
  assert.deepEqual(G.hslBandWeights(-10), G.hslBandWeights(350));
  assert.deepEqual(G.hslBandWeights(370), G.hslBandWeights(10));
  assert.equal(G.hslBandWeights(Number.NaN).t, 0, 'NaN → 0°');
});

console.log(`\n${pass} passed, ${fails.length} failed`);
if (fails.length) process.exit(1);
console.log('ALL OK (gradeParams)');
