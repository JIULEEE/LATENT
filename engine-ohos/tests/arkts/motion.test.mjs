/**
 * 做什么：钉住「页面转场时长按设备尺寸分档」这张表（应用市场审核第 3 条）。
 * 依赖谁：`.build/pageMotionMath.ts`（由 run.sh 从 app/entry/src/main/ets/model/pageMotionMath.ets 拷来）。
 * 为什么：审核下限是 <8.5" ≥200ms / 8.5–12" ≥250ms / >12" ≥300ms；这条规则以前只活在
 *         components/motion.ets 的字面量里，谁把它改回 160ms 都不会有东西报错。
 */
import { pathToFileURL } from 'node:url';
import path from 'node:path';

const m = await import(pathToFileURL(path.join(process.cwd(), '.build', 'pageMotionMath.ts')).href);
const { pageMotionDurationForWidth, PAGE_MS_SMALL, PAGE_MS_MEDIUM, PAGE_MS_LARGE } = m;

let failed = 0;
const ok = (c, n) => { if (!c) { failed++; console.log(`FAIL ${n}`); } };
const eq = (a, b, n) => ok(a === b, `${n} (got ${JSON.stringify(a)})`);
const dur = (w) => pageMotionDurationForWidth(w);

// ---- 三档的常量本身 ----
eq(PAGE_MS_SMALL, 220, '小屏档 220ms（审核下限 200，留 20ms 余量）');
eq(PAGE_MS_MEDIUM, 250, '中屏档 250ms');
eq(PAGE_MS_LARGE, 300, '大屏档 300ms');

// ---- 分档边界（vp 宽度） ----
eq(dur(360), 220, '手机竖屏 360vp → 220ms');
eq(dur(599), 220, '599vp 仍是小屏档');
eq(dur(600), 250, '600vp 进入中屏档');
eq(dur(840), 250, '840vp 仍在中屏档');
eq(dur(841), 300, '841vp 进入大屏档');
eq(dur(1280), 300, '大平板 1280vp → 300ms');

// ---- 非法输入不许落成 0（0ms 就是审核禁止的「单帧切换」） ----
eq(dur(0), 220, '宽度 0 → 最小档');
eq(dur(-5), 220, '负宽度 → 最小档');
eq(dur(NaN), 220, 'NaN → 最小档');
eq(dur(Infinity), 220, 'Infinity 视为非法 → 最小档');

// ---- 审核下限的机器可验版本：任何宽度都要过得了三条硬线 ----
for (const w of [0, 200, 320, 360, 480, 599, 600, 720, 840, 841, 1000, 2000]) {
  const d = dur(w);
  ok(d >= 200, `宽度 ${w}vp 的转场 ${d}ms 必须 ≥200ms（<8.5" 下限）`);
  if (w >= 600) ok(d >= 250, `宽度 ${w}vp 的转场 ${d}ms 必须 ≥250ms（8.5–12" 下限）`);
  if (w > 840) ok(d >= 300, `宽度 ${w}vp 的转场 ${d}ms 必须 ≥300ms（>12" 下限）`);
  ok(Number.isFinite(d), `宽度 ${w}vp 必须返回有限数（AnimateParam.duration）`);
}

console.log(failed === 0 ? 'pageMotionMath: all passed' : `pageMotionMath: ${failed} failed`);
process.exit(failed === 0 ? 0 : 1);
