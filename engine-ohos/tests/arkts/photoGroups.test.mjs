/**
 * 同组多帧分组（model/photoGroups.ets）的离线验收（B 选片）。
 *
 * v0.54.0 口径：只认真连拍 —— 有拍摄时间、相邻间隔 ≤1.5s、且整组时间不全相同。
 * 无拍摄时间的一律单张（不再按「导入同一天同一小时」归批）；
 * 内容完全相同（bytes + SHA-256）的重复导入不计数。
 */
import assert from 'node:assert/strict';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const load = (f) => import(pathToFileURL(join(HERE, '.build', f)).href);

const G = await load('photoGroups.ts');

let pass = 0;
const fails = [];
function ok(name, fn) {
  try { fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { fails.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
}

const t0 = new Date(2026, 10, 9, 18, 0, 0).getTime();
const shot = (id, at, bytes, hash) => ({ id, shotAt: at, importedAt: t0, bytes, hash });
const imported = (id, at, bytes, hash) => ({ id, shotAt: 0, importedAt: at, bytes, hash });

console.log('\n1. parseExifDateTime');
ok('标准 EXIF 时间 → 本地 epoch', () => {
  assert.equal(G.parseExifDateTime('2026:11:09 18:01:04'), new Date(2026, 10, 9, 18, 1, 4).getTime());
});
ok('undefined → 0', () => assert.equal(G.parseExifDateTime(undefined), 0));
ok('空串 → 0', () => assert.equal(G.parseExifDateTime(''), 0));
ok('垃圾串 → 0', () => assert.equal(G.parseExifDateTime('not-a-date'), 0));
ok('非法月份 → 0', () => assert.equal(G.parseExifDateTime('2026:13:09 18:01:04'), 0));
ok('年份荒谬 → 0', () => assert.equal(G.parseExifDateTime('1899:01:01 00:00:00'), 0));

console.log('\n2. 拍摄时间 1.5 秒阈值');
ok('相差正好 1500ms → 同组', () => {
  const groups = G.groupPhotos([shot('a', t0), shot('b', t0 + 1500)]);
  assert.equal(groups.length, 1);
  assert.equal(groups[0].kind, 'shot');
  assert.deepEqual(groups[0].items.map((x) => x.id), ['a', 'b']);
});
ok('相差 1501ms → 两组', () => {
  const groups = G.groupPhotos([shot('a', t0), shot('b', t0 + 1501)]);
  assert.equal(groups.length, 2);
});
ok('链式连拍：a→b 1.2s、b→c 1.2s、a→c 2.4s → 三张同组', () => {
  const groups = G.groupPhotos([shot('a', t0), shot('b', t0 + 1200), shot('c', t0 + 2400)]);
  assert.equal(groups.length, 1);
  assert.deepEqual(groups[0].items.map((x) => x.id), ['a', 'b', 'c']);
});
ok('输入乱序也按拍摄时间重排', () => {
  const groups = G.groupPhotos([shot('c', t0 + 1200), shot('a', t0), shot('b', t0 + 600)]);
  assert.deepEqual(groups[0].items.map((x) => x.id), ['a', 'b', 'c']);
});
ok('组键取首张拍摄毫秒', () => {
  const groups = G.groupPhotos([shot('a', t0), shot('b', t0 + 1000)]);
  assert.equal(groups[0].key, `shot:${t0}`);
});
ok('时间完全相同的多张 → 不成组（重复导入，不是连拍）', () => {
  const groups = G.groupPhotos([shot('a', t0), shot('b', t0), shot('c', t0)]);
  assert.equal(groups.length, 3);
  for (const g of groups) assert.equal(g.items.length, 1);
});

console.log('\n3. 无拍摄时间 → 一律单张（不再按导入小时归批）');
ok('同小时导入 5 张 → 5 个单张组', () => {
  const input = [0, 1, 2, 3, 4].map((i) => imported(`i${i}`, t0 + i * 1000));
  const groups = G.groupPhotos(input);
  assert.equal(groups.length, 5);
  for (const g of groups) assert.equal(g.items.length, 1);
  assert.equal(G.groupBadges(input).size, 0);
});
ok('跨小时同样各自单张', () => {
  const groups = G.groupPhotos([imported('a', t0), imported('b', t0 + 60 * 60 * 1000)]);
  assert.equal(groups.length, 2);
  assert.equal(groups[0].kind, 'import');
  assert.equal(groups[1].kind, 'import');
});

console.log('\n4. 内容完全相同的重复导入不计数');
ok('同 shotAt 且同 bytes+hash 的 5 张 → 无徽标', () => {
  const input = [0, 1, 2, 3, 4].map((i) => shot(`d${i}`, t0, 123456, 'samehash'));
  const badges = G.groupBadges(input);
  assert.equal(badges.size, 0);
});
ok('真连拍中夹一张重复副本：只数不同的两张', () => {
  const input = [
    shot('a', t0, 100, 'h1'),
    shot('b', t0 + 500, 200, 'h2'),
    shot('c', t0 + 900, 100, 'h1')
  ];
  const badges = G.groupBadges(input);
  assert.equal(badges.size, 2);
  assert.equal(badges.get('a').count, 2);
  assert.equal(badges.get('b').count, 2);
  assert.equal(badges.get('c'), undefined);
});
ok('老项目缺 bytes/hash → 不参与去重', () => {
  const groups = G.groupPhotos([shot('a', t0), shot('b', t0 + 800)]);
  assert.equal(groups.length, 1);
  assert.equal(groups[0].items.length, 2);
});

console.log('\n5. 徽标只收 ≥2 张的组');
ok('单张组不出徽标，组内每张都有 index', () => {
  const badges = G.groupBadges([shot('a', t0), shot('b', t0 + 1000), shot('solo', t0 + 100000)]);
  assert.equal(badges.size, 2);
  assert.equal(badges.get('solo'), undefined);
  assert.deepEqual(badges.get('a'), { key: `shot:${t0}`, count: 2, index: 0 });
  assert.deepEqual(badges.get('b'), { key: `shot:${t0}`, count: 2, index: 1 });
});
ok('全部单张 → 空 Map', () => {
  const badges = G.groupBadges([shot('a', t0), shot('b', t0 + 5000)]);
  assert.equal(badges.size, 0);
});

console.log('\n6. 边界');
ok('空输入 → 空数组', () => assert.deepEqual(G.groupPhotos([]), []));
ok('不修改入参数组', () => {
  const input = [shot('b', t0 + 1000), shot('a', t0)];
  const before = input.map((x) => x.id);
  G.groupPhotos(input);
  assert.deepEqual(input.map((x) => x.id), before);
});
ok('相同拍摄时间按 id 稳定排序', () => {
  const groups = G.groupPhotos([shot('z', t0), shot('a', t0)]);
  assert.deepEqual(groups.map((g) => g.items.map((x) => x.id)), [['a'], ['z']]);
});
ok('groupTimeLabel 0 → 空串，正常时间 → MM-DD HH:mm', () => {
  assert.equal(G.groupTimeLabel(0), '');
  assert.equal(G.groupTimeLabel(new Date(2026, 10, 9, 18, 1).getTime()), '11-09 18:01');
});

console.log(`\n${fails.length === 0 ? 'PASS' : 'FAIL'} ${pass}/${pass + fails.length}`);
if (fails.length > 0) {
  console.log('failed: ' + fails.join(', '));
  process.exit(1);
}
