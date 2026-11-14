// 做什么：在 Node 里直接跑 `app/entry/src/main/ets/model/frameParams.ets`（纯函数、无 import），
//         并把它的键名/值域与引擎的 `params.cpp: kFields[]` 对账。
// 为什么：这些函数的错误表现为「点了没反应」——delta 里多一个不存在的键，引擎 `validate_delta`
//         直接拒绝，UI 只看到一次失败的重建；少一个键，改了不生效。真机才能发现，成本太高。
// 用法：bash engine-ohos/tests/arkts/run.sh
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '../../..');

// run.sh 会把 .ets 复制成同名 .ts 放到 build 目录，再从这里 import
// Windows 上动态 import 必须是 file:// URL，直接给路径会被当成协议 `d:`
const MOD = await import(pathToFileURL(join(HERE, '.build/frameParams.ts')).href);
const {
  FRAME_FORMATS, NEUTRAL_FRAME, getFrame, withFrame, normalizeFrame, sameFrame,
  frameDelta, frameJson, frameRatioFor, frameLabelFor, frameFormatOf,
  sanitizeEdgeText, sanitizeDateText
} = MOD;

let pass = 0;
const failures = [];
function ok(name, fn) {
  try { fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { failures.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
}

// ---------------------------------------------------------------- 引擎侧真值
const PARAMS_CPP = readFileSync(join(ROOT, 'engine-ohos/upstream/engine/src/core/params.cpp'), 'utf8');

/** 从 params.cpp 抽出 kFields[] 里所有 overscan_/date_imprint_ 字段：名字 -> {layer, min, max} */
function engineFields() {
  const out = new Map();
  const re = /\{"((?:overscan|date_imprint)_[a-z_]+)",\s*"[^"]*",\s*([A-Z]),\s*(SHOOT|PRINT),\s*(true|false),\s*(-?[0-9.]+),\s*(-?[0-9.]+)/g;
  let m;
  while ((m = re.exec(PARAMS_CPP)) !== null) {
    out.set(m[1], { layer: m[3], min: Number(m[5]), max: Number(m[6]) });
  }
  return out;
}

const ENGINE = engineFields();
const APP_KEYS = Object.keys(NEUTRAL_FRAME);

console.log('\n1. 键名与引擎 kFields[] 对账');
ok('params.cpp 里能解析到 ≥25 个边框/背印字段', () => assert.ok(ENGINE.size >= 25, `只解析到 ${ENGINE.size}`));
ok('App 的 19 个键全部存在于 kFields[]', () => {
  const missing = APP_KEYS.filter((k) => !ENGINE.has(k));
  assert.deepEqual(missing, [], `引擎里没有：${missing.join(', ')}`);
});
ok('App 的 19 个键全部是 SHOOT 层', () => {
  const wrong = APP_KEYS.filter((k) => ENGINE.get(k)?.layer !== 'SHOOT');
  assert.deepEqual(wrong, [], `不是 SHOOT：${wrong.join(', ')}`);
});

console.log('\n2. 取值范围与引擎一致');
const RANGES = {
  overscan_leaks: [0, 4], overscan_fog: [0, 4], overscan_frame_number: [0, 99],
  overscan_camera_seed: [0, 2147483647], overscan_frame_seed: [0, 2147483647],
  date_imprint_ev: [-2, 8], date_imprint_size: [0.4, 3.0],
  date_imprint_inset_x: [0, 30], date_imprint_inset_y: [0, 30]
};
for (const [k, [lo, hi]] of Object.entries(RANGES)) {
  ok(`${k} 量程 [${lo}, ${hi}]`, () => {
    const e = ENGINE.get(k);
    assert.ok(e, '引擎侧没有这个字段');
    assert.equal(e.min, lo, `引擎下界 ${e.min}`);
    assert.equal(e.max, hi, `引擎上界 ${e.max}`);
  });
}
ok('中性值与引擎默认一致（fog 1.0 / ev 3.5 / size 1.0 / format 135 / corner br / inset 3.0·2.4）', () => {
  assert.equal(NEUTRAL_FRAME.overscan_fog, 1.0);
  assert.equal(NEUTRAL_FRAME.date_imprint_ev, 3.5);
  assert.equal(NEUTRAL_FRAME.date_imprint_size, 1.0);
  assert.equal(NEUTRAL_FRAME.overscan_format, '135');
  assert.equal(NEUTRAL_FRAME.date_imprint_corner, 'br');
  assert.equal(NEUTRAL_FRAME.date_imprint_placement, 'frame');
  assert.equal(NEUTRAL_FRAME.date_imprint_inset_x, 3.0);
  assert.equal(NEUTRAL_FRAME.date_imprint_inset_y, 2.4);
});

console.log('\n3. frameDelta 只发变化键');
ok('无变化 → "{}"', () => assert.equal(frameDelta(NEUTRAL_FRAME, NEUTRAL_FRAME), '{}'));
ok('改一个键 → 只有一个键', () => {
  const next = withFrame(NEUTRAL_FRAME, 'overscan_active', true);
  const d = frameDelta(next, NEUTRAL_FRAME);
  assert.equal(d, '{"overscan_active":true}');
});
ok('delta 里出现的键名全部存在于引擎', () => {
  let cur = NEUTRAL_FRAME;
  const steps = [['overscan_active', true], ['overscan_format', '120_6x6'], ['overscan_holes', 'black'],
    ['overscan_leaks', 2], ['overscan_fog', 3], ['overscan_edge_text', 'KODAK'],
    ['overscan_frame_number', 12], ['overscan_camera_seed', 7], ['overscan_frame_seed', 9],
    ['date_imprint_active', true], ['date_imprint_text', "'26 10 1"], ['date_imprint_style', 'dots'],
    ['date_imprint_corner', 'bl'], ['date_imprint_ev', 1.5], ['date_imprint_size', 2.0],
    ['date_imprint_placement', 'rebate'], ['date_imprint_inset_x', 4.5], ['date_imprint_inset_y', 1.2],
    // v0.49.0：135 半格双帧（先切回 135_half，否则 withFrame 会按规则清掉 pair）。
    ['overscan_format', '135_half'], ['overscan_pair', true]];
  for (const [k, v] of steps) {
    const next = withFrame(cur, k, v);
    const d = frameDelta(next, cur);
    const keys = [...d.matchAll(/"([a-z_]+)":/g)].map((m) => m[1]);
    assert.deepEqual(keys, [k], `${k} 的 delta 发了 ${keys.join(',')}`);
    assert.ok(ENGINE.has(k), `${k} 不在引擎里`);
    assert.doesNotThrow(() => JSON.parse(d), `${k} 的 delta 不是合法 JSON：${d}`);
    cur = next;
  }
});
ok('浮点用 4 位定长（避免 0.30000000000000004 这类串）', () => {
  const next = withFrame(NEUTRAL_FRAME, 'date_imprint_ev', 0.1 + 0.2);
  const d = frameDelta(next, NEUTRAL_FRAME);
  assert.match(d, /"date_imprint_ev":0\.3000\}/, d);
});
ok('字符串里的引号会被转义', () => {
  const next = withFrame(NEUTRAL_FRAME, 'overscan_edge_text', 'A"B');
  const d = frameDelta(next, NEUTRAL_FRAME);
  assert.equal(JSON.parse(d).overscan_edge_text, 'A"B');
});

console.log('\n4. frameJson 是完整 19 键、且能被 JSON.parse');
ok('恰好 19 个键且都能在引擎里找到', () => {
  const o = JSON.parse(frameJson(NEUTRAL_FRAME));
  assert.equal(Object.keys(o).length, 19);
  const missing = Object.keys(o).filter((k) => !ENGINE.has(k));
  assert.deepEqual(missing, []);
});

console.log('\n5. withFrame 不修改入参 + 逐键取值');
ok('返回新对象，入参不变', () => {
  const before = JSON.stringify(NEUTRAL_FRAME);
  const next = withFrame(NEUTRAL_FRAME, 'overscan_leaks', 9);
  assert.equal(JSON.stringify(NEUTRAL_FRAME), before);
  assert.equal(next.overscan_leaks, 4, '超上界应被夹到 4');
});
ok('getFrame 与 withFrame 往返一致', () => {
  const next = withFrame(NEUTRAL_FRAME, 'overscan_frame_number', 42);
  assert.equal(getFrame(next, 'overscan_frame_number'), 42);
});
ok('非法枚举值被收敛（holes/style/corner）', () => {
  const a = withFrame(NEUTRAL_FRAME, 'overscan_holes', 'pink');
  assert.equal(a.overscan_holes, 'white');
  const b = withFrame(NEUTRAL_FRAME, 'date_imprint_style', 'vfd');
  assert.equal(b.date_imprint_style, 'lcd');
  const c = withFrame(NEUTRAL_FRAME, 'date_imprint_corner', 'center');
  assert.equal(c.date_imprint_corner, 'br');
});
ok('非有限数被夹到下界（NaN 不能进 JSON）', () => {
  const a = withFrame(NEUTRAL_FRAME, 'date_imprint_size', Number.NaN);
  assert.equal(a.date_imprint_size, 0.4);
});

console.log('\n6. normalizeFrame 兼容老配方');
ok('空对象 → 全中性值', () => {
  const n = normalizeFrame({});
  assert.equal(sameFrame(n, NEUTRAL_FRAME), true);
});
ok('只有部分键时其余补中性', () => {
  const n = normalizeFrame({ overscan_active: true, overscan_format: '6x6' });
  assert.equal(n.overscan_active, true);
  assert.equal(n.overscan_format, '6x6');
  assert.equal(n.date_imprint_size, 1.0);
});
ok('越界值被夹回', () => {
  const n = normalizeFrame({ date_imprint_ev: 99 });
  assert.equal(n.date_imprint_ev, 8);
});

console.log('\n7. 画幅表');
ok('10 种画幅', () => assert.equal(FRAME_FORMATS.length, 10));
ok('比例与引擎一致（135 1.492 / 6x6 1.0 / xpan 2.708）', () => {
  assert.ok(Math.abs(frameRatioFor('135') - 1.492) < 0.01);
  assert.equal(frameRatioFor('120_6x6'), 1.0);
  assert.ok(Math.abs(frameRatioFor('135_xpan') - 2.708) < 0.01);
});
ok('未知 id 退回 135，比例不为 0', () => {
  assert.equal(frameFormatOf('no_such').id, '135');
  assert.ok(frameRatioFor('no_such') > 1);
});
ok('每个画幅都有中文标签', () => {
  for (const f of FRAME_FORMATS) assert.ok(frameLabelFor(f.id).length > 0, f.id);
});

console.log('\n8. 文本过滤');
ok('片边字只留字母数字空格连字符，≤16', () => {
  assert.equal(sanitizeEdgeText('KODAK 400TX'), 'KODAK 400TX');
  assert.equal(sanitizeEdgeText('柯达 400TX!'), ' 400TX');
  assert.equal(sanitizeEdgeText('A'.repeat(40)).length, 16);
});
ok('日期串保留 - / . : 空格，≤24', () => {
  // 撇号被丢弃是**有意的**：`date_imprint_text` 为空时引擎自己排日期（LCD 风格会带撇号），
  // 用户在输入框里手打撇号没有意义，留着只会在参数卡上多一个字符的位置。
  assert.equal(sanitizeDateText("'26 10 1"), '26 10 1');
  assert.equal(sanitizeDateText('2026-10-01 12:30'), '2026-10-01 12:30');
  assert.equal(sanitizeDateText('中文'), '');
});

console.log(`\n${pass} passed, ${failures.length} failed`);
if (failures.length) { console.log('FAILED:', failures.join(' | ')); process.exit(1); }
console.log('ALL OK');
