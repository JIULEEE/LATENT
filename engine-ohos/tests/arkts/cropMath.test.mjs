// 做什么：钉住 `model/cropMath.ets` 的四条算式——取偶、按长边缩、按面积预算缩、按片门比例居中裁。
// 为什么：这些错了不会崩，只会静默错位（引擎报 `not the gate's shape` / 导出永远大不了 / 奇数边走慢路径）。
import assert from 'node:assert/strict';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const M = await import(pathToFileURL(join(HERE, '.build/cropMath.ts')).href);
const { evenUp, evenDown, fitLongEdgeSize, fitPixelBudgetSize, cropRectFor } = M;

let pass = 0;
const failures = [];
function ok(name, fn) {
  try { fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { failures.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
}

const isEven = (n) => n % 2 === 0;

console.log('\n1. 取偶');
ok('evenUp: 奇数进偶数出，最小 2', () => {
  assert.equal(evenUp(3), 4); assert.equal(evenUp(2), 2); assert.equal(evenUp(1), 2);
  assert.equal(evenUp(0), 2); assert.equal(evenUp(-5), 2);
});
ok('evenDown: 奇数进偶数出，最小 2', () => {
  assert.equal(evenDown(3), 2); assert.equal(evenDown(4), 4); assert.equal(evenDown(1), 2);
  assert.equal(evenDown(0), 2);
});
ok('evenUp 与 evenDown 结果都是偶数', () => {
  for (let i = 2; i < 200; i++) { assert.ok(isEven(evenUp(i))); assert.ok(isEven(evenDown(i))); }
});

console.log('\n2. 按长边缩：只缩不放');
ok('长边已在上限内 → null（绝不放大）', () => {
  assert.equal(fitLongEdgeSize(1318, 1036, 1600), null);
  assert.equal(fitLongEdgeSize(1600, 1200, 1600), null);
});
ok('maxLongEdge <= 0 表示不限 → null', () => {
  assert.equal(fitLongEdgeSize(8000, 6000, 0), null);
  assert.equal(fitLongEdgeSize(8000, 6000, -1), null);
});
ok('横图：长边=上限，短边等比且取偶', () => {
  const t = fitLongEdgeSize(4000, 3000, 1600);
  assert.equal(t.width, 1600);
  assert.equal(t.height, 1200);
  assert.ok(isEven(t.width) && isEven(t.height));
});
ok('竖图：高=上限，宽等比且取偶', () => {
  const t = fitLongEdgeSize(3000, 4000, 1600);
  assert.equal(t.height, 1600);
  assert.equal(t.width, 1200);
  assert.ok(isEven(t.width) && isEven(t.height));
});
ok('比例不被改变（±1px 以内）', () => {
  const t = fitLongEdgeSize(4032, 3024, 1600);
  assert.ok(Math.abs(t.width / t.height - 4032 / 3024) < 0.005, `${t.width}x${t.height}`);
});
ok('边界：源长边 = 上限 + 1 就缩', () => {
  assert.notEqual(fitLongEdgeSize(1601, 1200, 1600), null);
});

console.log('\n3. 按面积预算缩');
ok('在预算内 → null', () => {
  assert.equal(fitPixelBudgetSize(4000, 3000, 12_000_000), null);   // 12.0 MP
  assert.equal(fitPixelBudgetSize(3264, 2448, 12_000_000), null);   // 8 MP
});
ok('超预算 → 面积落到预算内（取偶允许极小越界）', () => {
  const t = fitPixelBudgetSize(6000, 4000, 12_000_000);             // 24 MP → 12 MP
  const px = t.width * t.height;
  assert.ok(px <= 12_000_000 * 1.001, `${px} 超预算太多`);
  assert.ok(px > 11_900_000, `${px} 缩过头`);
  assert.ok(isEven(t.width) && isEven(t.height));
});
ok('24 MP 预算下 6000×4000 不动', () => {
  assert.equal(fitPixelBudgetSize(6000, 4000, 24_000_000), null);
});
ok('竖图等比', () => {
  const t = fitPixelBudgetSize(3000, 4000, 6_000_000);
  assert.ok(Math.abs(t.width / t.height - 0.75) < 0.005, `${t.width}x${t.height}`);
});
ok('预算非法 → null（不缩不炸）', () => {
  assert.equal(fitPixelBudgetSize(6000, 4000, 0), null);
  assert.equal(fitPixelBudgetSize(6000, 4000, -1), null);
  assert.equal(fitPixelBudgetSize(0, 4000, 12_000_000), null);
});

console.log('\n4. 按片门比例居中裁');
ok('135 片门 1.492：1318×1036 → 1318×882（裁上下，x 不动）', () => {
  const r = cropRectFor(1318, 1036, 1.492);
  assert.equal(r.size.width, 1318);
  assert.equal(r.size.height, 882);
  assert.equal(r.x, 0);
  assert.equal(r.y, 76);            // evenDown((1036-882)/2)=evenDown(77)=76
  assert.ok(isEven(r.size.height));
});
ok('裁完的比例与片门一致（±0.5%）', () => {
  for (const ratio of [1.492, 1.0, 1.5, 1.241, 2.708]) {
    const r = cropRectFor(4032, 3024, ratio);
    const got = r.size.width / r.size.height;
    assert.ok(Math.abs(got - ratio) / ratio < 0.005, `${ratio} → ${got}`);
  }
});
ok('比例已匹配 → null（不做无意义裁切）', () => {
  assert.equal(cropRectFor(1500, 1000, 1.5), null);
  assert.equal(cropRectFor(1000, 1000, 1.0), null);
});
ok('绝不超出原图', () => {
  for (const [w, h, ratio] of [[1318, 1036, 1.492], [1000, 1000, 3.0], [4000, 3000, 0.75]]) {
    const r = cropRectFor(w, h, ratio);
    if (r === null) continue;
    assert.ok(r.x + r.size.width <= w, `x 越界 ${w}x${h}@${ratio}`);
    assert.ok(r.y + r.size.height <= h, `y 越界 ${w}x${h}@${ratio}`);
    assert.ok(r.x >= 0 && r.y >= 0);
  }
});
ok('居中：左右/上下留边相差 ≤2px', () => {
  const r = cropRectFor(4032, 3024, 1.0);
  const leftGap = r.x, rightGap = 4032 - r.x - r.size.width;
  assert.ok(Math.abs(leftGap - rightGap) <= 2, `${leftGap} vs ${rightGap}`);
});
ok('ratio 非法 → null', () => {
  assert.equal(cropRectFor(1000, 1000, 0), null);
  assert.equal(cropRectFor(1000, 1000, -1), null);
  assert.equal(cropRectFor(1000, 1000, Number.NaN), null);
  assert.equal(cropRectFor(0, 1000, 1.5), null);
});
ok('幂等：裁第二次不再动', () => {
  const r1 = cropRectFor(1318, 1036, 1.492);
  assert.equal(cropRectFor(r1.size.width, r1.size.height, 1.492), null);
});

console.log(`\n${pass} passed, ${failures.length} failed`);
if (failures.length) { console.log('FAILED:', failures.join(' | ')); process.exit(1); }
console.log('ALL OK (crop math)');
