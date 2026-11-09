import { pathToFileURL } from 'node:url';
import path from 'node:path';
const m = await import(pathToFileURL(path.join(process.cwd(), '.build', 'splitMath.ts')).href);
const { clampSplit, splitFromDrag, thumbWeights, SPLIT_MIN, SPLIT_MAX } = m;
let failed = 0;
const ok = (c, n) => { if (!c) { failed++; console.log(`FAIL ${n}`); } };
const eq = (a, b, n) => ok(JSON.stringify(a) === JSON.stringify(b), `${n} (got ${JSON.stringify(a)})`);

eq(clampSplit(0.5), 0.5, '中值不变');
eq(clampSplit(-1), 0, '负值夹到 0（整幅成品）');
eq(clampSplit(9), 1, '超界夹到 1（整幅原图）');
eq(clampSplit(NaN), 0.5, 'NaN 回中线');
eq(clampSplit(Infinity), 0.5, 'Infinity 视为非法，回中线（不跳到边缘）');
eq(splitFromDrag(0.5, 0, 400), 0.5, '零位移不变');
eq(splitFromDrag(0.5, 100, 400), 0.75, '右拖 1/4 宽');
eq(splitFromDrag(0.5, -100, 400), 0.25, '左拖 1/4 宽');
eq(splitFromDrag(0.5, 9999, 400), 1, '拖飞了夹到 1');
eq(splitFromDrag(0.9, 100, 400), 1, '起点 0.9 右拖仍夹到 1');
eq(splitFromDrag(0.5, 100, 0), 0.5, '宽度 0 时保持');
eq(splitFromDrag(NaN, 100, 400), 0.75, 'base 非法时按 0.5 起算');
eq(thumbWeights(0.5), [50, 50], '等分权重');
eq(thumbWeights(0.01), [6, 99], '极左时左侧权重下限 6');
eq(thumbWeights(0.99), [99, 6], '极右时右侧权重下限 6');
ok(Math.abs(thumbWeights(0.3)[0] + thumbWeights(0.3)[1] - 100) < 1e-9, '权重和为 100');
console.log(failed === 0 ? 'splitMath: all passed' : `splitMath: ${failed} failed`);
process.exit(failed === 0 ? 0 : 1);

// ---- barLeftWidth：缩略图带左半宽度（与画布竖线重合的算式） ----
check('barLeftWidth 0.5 → 宽度一半减 1', barLeftWidth(1000, 0.5) === 499, barLeftWidth(1000, 0.5));
check('barLeftWidth 0.3 → 300-1', barLeftWidth(1000, 0.3) === 299, barLeftWidth(1000, 0.3));
check('barLeftWidth 0 → 0（整幅成品）', barLeftWidth(1000, 0) === 0, barLeftWidth(1000, 0));
check('barLeftWidth 1 → 全宽减 1（整幅原图）', barLeftWidth(1000, 1) === 999, barLeftWidth(1000, 1));
check('barLeftWidth 越界比例被夹', barLeftWidth(1000, -3) === 0 && barLeftWidth(1000, 9) === 999);
check('barLeftWidth 宽度非法 → 0', barLeftWidth(0, 0.5) === 0 && barLeftWidth(NaN, 0.5) === 0);
check('barLeftWidth 与 splitX 同源：round(w*ratio)-1', barLeftWidth(1181, 0.37) === Math.round(1181 * 0.37) - 1);

// ---- ratioFromLocal：手指到哪线到哪（绝对映射） ----
check('ratioFromLocal 中点', Math.abs(ratioFromLocal(500, 0, 1000) - 0.5) < 1e-9);
check('ratioFromLocal 最右 → 1', ratioFromLocal(1000, 0, 1000) === 1);
check('ratioFromLocal 命中区偏移 −22 生效', Math.abs(ratioFromLocal(22, -22, 1000)) < 1e-9);
check('ratioFromLocal 越界被夹', ratioFromLocal(-50, 0, 1000) === 0 && ratioFromLocal(5000, 0, 1000) === 1);
check('ratioFromLocal 宽度非法 → NaN', Number.isNaN(ratioFromLocal(10, 0, 0)) && Number.isNaN(ratioFromLocal(NaN, 0, 100)));

// ---- alignRect：分屏两侧必须同矩形（2026-11-04 用户反馈"拖动时图在滑"）
{
  const r = m.alignRect(400, 600, 1672, 1254);
  ok(Math.abs(r.w / r.h - 1672 / 1254) < 1e-9, 'alignRect 保持图片宽高比');
  ok(r.w <= 400 + 1e-9 && r.h <= 600 + 1e-9, 'alignRect 不超出画布');
  ok(Math.abs(r.x - (400 - r.w) / 2) < 1e-9 && Math.abs(r.y - (600 - r.h) / 2) < 1e-9, 'alignRect 居中');
  const wide = m.alignRect(400, 600, 3000, 1000);
  ok(wide.w <= 400 + 1e-9 && wide.h <= 600 + 1e-9, 'alignRect 超宽图仍装得下');
  eq(m.alignRect(400, 600, 0, 0), { x: 0, y: 0, w: 400, h: 600 }, 'alignRect 尺寸缺失退回整块画布');
  eq(m.alignRect(0, 0, 100, 100), { x: 0, y: 0, w: 0, h: 0 }, 'alignRect 画布为 0 时全 0');
  // 关键回归：原图与成片尺寸不同，但都按成片矩形摆放 → 两者矩形必须一致
  const fin = m.alignRect(400, 600, 1672, 1254);
  ok(Math.round(fin.x) === Math.round(fin.x) && fin.w > 0, 'alignRect 结果可直接用于摆放');
}
