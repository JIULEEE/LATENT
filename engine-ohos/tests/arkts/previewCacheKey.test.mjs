// 做什么：钉住 v0.59.14「配方缩略图缓存键不含时间戳 / 源图尺寸」的修法。
// 为什么：官方配方 JSON 没有 createdAt/updatedAt，normalizePresetBody 每次解析都用
//         Date.now() 补；旧 bodyHash 直接 JSON.stringify(body)，导致同一安装内每次进
//         配方页都得到新键，15 张缩略图全部重渲、旧图被 prune。
// 怎么测：读源码字符串确认接线（`bodyHash` 走 `previewKeyBody`、CACHE_VERSION=v4）
//         + 独立 Node 复算确定性投影，用真实 official.json 的 Velvia / Tri-X 做同键/异键断言。
// 用法：node --experimental-strip-types --no-warnings engine-ohos/tests/arkts/previewCacheKey.test.mjs
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '../../..');
const ETS = join(ROOT, 'app/entry/src/main/ets');
const PREV = readFileSync(join(ETS, 'services/presetPreviewService.ets'), 'utf8').replace(/\r\n/g, '\n');
const OFFICIAL = JSON.parse(
  readFileSync(join(ROOT, 'app/entry/src/main/resources/rawfile/presets/official.json'), 'utf8')
);

/** 去掉注释再查（AGENTS §6.4：判断「已接线」时不能匹配到注释里的同名词）。 */
function code(text) {
  return text.replace(/\/\*[\s\S]*?\*\//g, '').replace(/(^|[^:])\/\/.*$/gm, '$1');
}
function between(text, from, to) {
  const a = text.indexOf(from);
  assert.ok(a >= 0, `找不到起点：${from}`);
  const b = text.indexOf(to, a + from.length);
  assert.ok(b > a, `找不到终点：${to}`);
  return text.slice(a, b);
}

// ---- 独立复算：与 presetPreviewService.ets 里的实现保持同一算法（不 import 服务文件） ----
function canonicalJson(value) {
  if (value === null || value === undefined) return 'null';
  if (Array.isArray(value)) return `[${value.map(canonicalJson).join(',')}]`;
  const kind = typeof value;
  if (kind === 'string' || kind === 'number' || kind === 'boolean') return JSON.stringify(value);
  const keys = Object.keys(value).sort();
  const parts = [];
  for (const key of keys) {
    if (value[key] === undefined) continue;
    parts.push(`${JSON.stringify(key)}:${canonicalJson(value[key])}`);
  }
  return `{${parts.join(',')}}`;
}
const KEY_FIELDS = [
  'schema', 'filmId', 'paperId', 'print', 'shoot', 'frame',
  'grade', 'lgg', 'curves', 'hsl', 'geometry', 'localAdjust'
];
const VOLATILE_FIELDS = ['createdAt', 'updatedAt', 'sourceWidth', 'sourceHeight', 'sourceBits'];
function previewKeyBody(body) {
  const projected = {};
  for (const key of KEY_FIELDS) projected[key] = body[key];
  return canonicalJson(projected);
}
function shortHash(text) {
  let hash = 0x811c9dc5;
  for (let i = 0; i < text.length; i++) {
    hash = hash ^ text.charCodeAt(i);
    hash = Math.imul(hash, 0x01000193) >>> 0;
  }
  return hash.toString(16).padStart(8, '0');
}
const bodyHash = (key, body) => shortHash(`${key}|${previewKeyBody(body)}|v4`);

/** 深层反转对象键顺序，模拟「同一份参数换一个构造路径」。 */
function reverseKeys(value) {
  if (Array.isArray(value)) return value.map(reverseKeys);
  if (value === null || typeof value !== 'object') return value;
  const out = {};
  for (const key of Object.keys(value).reverse()) out[key] = reverseKeys(value[key]);
  return out;
}

const official = (id) => {
  const item = OFFICIAL.find((p) => p.id === id);
  assert.ok(item, `official.json 缺 ${id}`);
  return item;
};
const normalized = (body, { createdAt = 1, updatedAt = 2, source = [0, 0, 8] } = {}) => ({
  ...body,
  createdAt,
  updatedAt,
  sourceWidth: source[0],
  sourceHeight: source[1],
  sourceBits: source[2]
});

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

// ---------------------------------------------------------------------------
console.log('1. 源码接线');
const CODE = code(PREV);
ok("CACHE_VERSION 升到 'v4'", () => {
  assert.ok(CODE.includes("const CACHE_VERSION = 'v4';"));
});
ok('previewKeyBody 已导出', () => {
  assert.ok(CODE.includes('export function previewKeyBody(body: PresetBody): string'));
});
ok('bodyHash 走 previewKeyBody，不再直接 stringify(body)', () => {
  const bodyHash = between(CODE, 'private bodyHash(', '  }');
  assert.ok(bodyHash.includes('previewKeyBody(body)'), bodyHash);
  assert.ok(!bodyHash.includes('JSON.stringify(body)'), bodyHash);
});
ok('源码里不存在以 JSON.stringify(body) 作键的残留', () => {
  assert.ok(!CODE.includes('JSON.stringify(body)'));
});
ok('确定性序列化：递归按键名排序且数组保序', () => {
  const canonical = between(CODE, 'function canonicalJson(', '\n}');
  assert.ok(canonical.includes('Object.keys(record).sort()'), canonical);
  assert.ok(canonical.includes('canonicalJson(list[i])'), canonical);
  assert.ok(canonical.includes("Array.isArray(value)"), canonical);
});

console.log('2. 投影字段清单');
const projection = between(CODE, 'const projected: PreviewKeyBody = {', '  };');
const projectionKeys = [...projection.matchAll(/^\s{4}([A-Za-z_][A-Za-z0-9_]*):/gm)].map((m) => m[1]);
ok('投影恰好 12 个字段', () => {
  assert.equal(projectionKeys.length, 12, projectionKeys.join(','));
  assert.deepEqual(projectionKeys.slice().sort(), KEY_FIELDS.slice().sort());
});
ok('5 个易变字段全部排除在投影之外', () => {
  for (const key of VOLATILE_FIELDS) {
    assert.ok(!projectionKeys.includes(key), `${key} 不应进缓存键`);
  }
});

console.log('3. 真实官方配方：时间戳 / 源尺寸变化键不变');
for (const id of ['official_velvia_vivid', 'official_trix_street']) {
  const body = official(id).body;
  ok(`${id}：createdAt/updatedAt/source* 不同 → 同一缓存键`, () => {
    const a = bodyHash(id, normalized(body, { createdAt: 1000, updatedAt: 1000, source: [0, 0, 8] }));
    const b = bodyHash(id, normalized(body, { createdAt: 9_999_999, updatedAt: 8_888_888, source: [4032, 3024, 16] }));
    assert.equal(a, b);
  });
  ok(`${id}：顶层与嵌套键顺序反转 → 同一缓存键`, () => {
    const a = bodyHash(id, normalized(body));
    const b = bodyHash(id, normalized(reverseKeys(body)));
    assert.equal(a, b);
  });
}

console.log('4. 真实官方配方：真正影响出图的字段变化键必须不同');
ok('Velvia：grade.temperature +10 → 键不同', () => {
  const body = official('official_velvia_vivid').body;
  const base = bodyHash('official_velvia_vivid', normalized(body));
  const changed = bodyHash('official_velvia_vivid',
    normalized({ ...body, grade: { ...body.grade, temperature: body.grade.temperature + 10 } }));
  assert.notEqual(base, changed);
});
ok('Tri-X：print.print_exposure +0.1 → 键不同', () => {
  const body = official('official_trix_street').body;
  const base = bodyHash('official_trix_street', normalized(body));
  const changed = bodyHash('official_trix_street',
    normalized({ ...body, print: { ...body.print, print_exposure: body.print.print_exposure + 0.1 } }));
  assert.notEqual(base, changed);
});
ok('不同官方配方之间键不撞车', () => {
  const velvia = bodyHash('official_velvia_vivid', normalized(official('official_velvia_vivid').body));
  const trix = bodyHash('official_trix_street', normalized(official('official_trix_street').body));
  assert.notEqual(velvia, trix);
});

console.log(`\npreviewCacheKey: ${pass} passed${fails.length > 0 ? `, ${fails.length} failed` : ''}`);
if (fails.length > 0) process.exit(1);
