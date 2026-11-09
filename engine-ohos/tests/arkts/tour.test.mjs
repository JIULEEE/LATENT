/**
 * 做什么：新手教程的纯逻辑单测 —— `tour_seen` 读写、步骤推进/回退、跳过即写 seen、
 *         以及 model/tourGeometry 的挖孔四块与气泡落点。
 * 依赖谁：../.build/tourGeometry.ts、../.build/tour.ts（由 run.sh 从 .ets 拷来并去掉 @kit import）。
 * 被谁用：engine-ohos/tests/arkts/run.sh（门禁）。
 *
 * 为什么用内存实现替掉 preferences：Node 里没有 @kit.ArkData，而这里要验的是
 * 「什么时候写、写什么值」，不是 preferences 本身。PrefsTourSeenStore 的那层 try/catch
 * 只能在真机上验（报告里标「真机待补」）。
 */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));

const geo = await import('./.build/tourGeometry.ts');
const tour = await import('./.build/tour.ts');

const {
  TourRect, TourScreen, capsuleRect, exportRect, bubbleRect, maskRects, editorCapsuleBottom,
  TOUR_EDGE_PAD, TOUR_GAP, EDITOR_CAPSULE_H
} = geo;
const { TOUR_STEPS, TourSession, tourSeen, setTourSeen, resetTour, TOUR_SEEN_KEY } = tour;

/** preferences 的内存替身：记录写入次数，用来钉「跳过也写 seen」与「不重复写」。 */
class MemoryStore {
  constructor(initial = false) {
    this.seen = initial;
    this.writes = 0;
  }

  read() {
    return this.seen;
  }

  write(seen) {
    this.seen = seen;
    this.writes += 1;
  }
}

let checks = 0;
function ok(name, fn) {
  fn();
  checks += 1;
  console.log(`  ok ${name}`);
}

// ---- 1. 持久化键与默认值 ----
ok('seen 键是 tour_seen_v1，默认未看过', () => {
  assert.equal(TOUR_SEEN_KEY, 'tour_seen_v1');
  const store = new MemoryStore();
  assert.equal(tourSeen(store), false);
  assert.equal(store.writes, 0, '只读不写');
});

// ---- 2. 写 / 读往返 ----
ok('setTourSeen(true) 之后 tourSeen 为 true', () => {
  const store = new MemoryStore();
  setTourSeen(store, true);
  assert.equal(tourSeen(store), true);
  assert.equal(store.writes, 1);
});

// ---- 3. 重置（设置页「新手教程」那一行） ----
ok('resetTour 把 seen 写回 false', () => {
  const store = new MemoryStore(true);
  resetTour(store);
  assert.equal(tourSeen(store), false);
});

// ---- 4. 步骤推进 / 回退 / n/N ----
ok('步骤推进与回退在两端夹取', () => {
  const session = new TourSession(TOUR_STEPS);
  assert.equal(TOUR_STEPS.length, 6, '六步流程');
  assert.equal(session.index, 0);
  assert.equal(session.label(), '1/6');
  assert.equal(session.prev(), false, '第一步不能再退');
  assert.equal(session.next(), true);
  assert.equal(session.label(), '2/6');
  assert.equal(session.prev(), true);
  assert.equal(session.label(), '1/6');
});

// ---- 5. 末步判定与「下一步」不再前进 ----
ok('最后一步 isLast=true，next() 返回 false', () => {
  const session = new TourSession(TOUR_STEPS, 99); // 越界开步 → 夹到末步
  assert.equal(session.index, 5);
  assert.equal(session.isLast(), true);
  assert.equal(session.next(), false);
  assert.equal(session.index, 5);
  assert.equal(session.label(), '6/6');
});

// ---- 6. 跳过 / 完成都写 seen（中途不算看过） ----
ok('跳过即写 seen，且中途不写', () => {
  const store = new MemoryStore();
  const session = new TourSession(TOUR_STEPS);
  session.next();
  session.next(); // 走到第 3 步：此时还没写
  assert.equal(store.writes, 0, '中途不写 seen');
  assert.equal(tourSeen(store), false);
  session.finish(store); // 模拟「跳过」
  assert.equal(store.writes, 1);
  assert.equal(tourSeen(store), true);
});

// ---- 7. 高亮矩形：底部胶囊 / 右上导出 ----
ok('胶囊矩形贴底、导出矩形贴右上', () => {
  // 360×780，底部避让 28（= safeBottomInset 的下限）
  const screen = new TourScreen(360, 780, 38, 28);
  const bottom = editorCapsuleBottom(28);
  assert.equal(bottom, 28, 'halved 22 < raw 28 → 取 28，与 S2Editor.capsuleBottom() 同值');

  const cap = capsuleRect(screen);
  assert.equal(cap.x, TOUR_EDGE_PAD);
  assert.equal(cap.width, 360 - TOUR_EDGE_PAD * 2);
  assert.equal(cap.height, EDITOR_CAPSULE_H);
  assert.equal(cap.y + cap.height + bottom, 780, '下沿 = 屏高 − capsuleBottom');

  const exp = exportRect(screen);
  // v0.52.1 m16：高亮框按 44 热区画，视觉 38 圆钮居中 → 右/下各外扩 3vp。
  assert.equal(exp.x + exp.width, 360 - TOUR_EDGE_PAD + 3, '44 热区贴右边 + 外扩 3');
  assert.equal(exp.width, 44);
  assert.equal(exp.height, 44);
  assert.equal(exp.y, 38 + 11 - 3, '顶栏 60 内 38 圆钮居中后再外扩 3');
});

// ---- 8. 气泡落点：下方 / 上方 / 夹取 / 无洞贴底 ----
ok('气泡按洞的位置自动上/下，且不出屏', () => {
  const screen = new TourScreen(360, 780, 38, 28);
  const bubbleH = 160;

  // 洞在上半屏（顶栏导出）→ 气泡在下
  const exp = exportRect(screen);
  const below = bubbleRect(screen, exp, bubbleH);
  assert.equal(below.x, TOUR_EDGE_PAD);
  assert.equal(below.width, 360 - TOUR_EDGE_PAD * 2);
  assert.equal(below.y, exp.y + exp.height + TOUR_GAP);

  // 洞在下半屏（底部胶囊）→ 气泡在上
  const cap = capsuleRect(screen);
  const above = bubbleRect(screen, cap, bubbleH);
  assert.equal(above.y, cap.y - TOUR_GAP - bubbleH);
  assert.ok(above.y + above.height <= 780, '不出屏底');

  // 无洞 → 贴底：先按「屏高 − 气泡高 − 32」算，再被「底部避让 + 16vp」夹住（这里夹到了 736）
  const bottomOnly = bubbleRect(screen, null, bubbleH);
  assert.equal(bottomOnly.y + bottomOnly.height, 780 - 28 - TOUR_EDGE_PAD, '贴底但不进手势区');
  const noInset = bubbleRect(new TourScreen(360, 780, 38, 0), null, bubbleH);
  assert.equal(noInset.y + noInset.height, 780 - 32, '无底部避让时留 32vp');

  // 洞占满整屏、气泡比可用空间高 → 夹到顶边 16vp 内
  const huge = new TourRect(0, 0, 360, 780);
  const clamped = bubbleRect(screen, huge, 2000);
  assert.equal(clamped.y, 38 + TOUR_EDGE_PAD, '夹到 topInset + 16');
});

// ---- 9. 四块遮罩拼孔：不重叠、总面积 = 屏幕 − 洞 ----
ok('四块遮罩拼出挖孔，面积守恒', () => {
  const screen = new TourScreen(360, 780, 38, 28);
  const hole = new TourRect(100, 200, 160, 50);
  const blocks = maskRects(screen, hole);
  assert.equal(blocks.length, 4, '上/下/左/右');
  const area = blocks.reduce((sum, r) => sum + r.width * r.height, 0);
  assert.equal(area, 360 * 780 - 160 * 50, '不重叠、不缺角');
  // 越界的洞也不能产生负尺寸
  const outOfRange = maskRects(screen, new TourRect(300, 700, 200, 200));
  for (const r of outOfRange) {
    assert.ok(r.width >= 0 && r.height >= 0, '尺寸非负');
  }
});

// ---- 10. MA-4：气泡命中不能 Block（Block 连子节点一起阻塞），也不能让根吃掉洞口 ----
ok('气泡显式 Default、遮罩/描边 None、根 Transparent', () => {
  const root = join(HERE, '..', '..', '..', 'app', 'entry', 'src', 'main', 'ets');
  const src = readFileSync(join(root, 'components', 'TourOverlay.ets'), 'utf8');
  const bubble = src.slice(src.indexOf('Column({ space: SPACE.m })'));
  assert.ok(bubble.includes('.hitTestBehavior(HitTestMode.Default)'), '气泡必须 Default（子按钮可点）');
  assert.ok(!bubble.includes('.hitTestBehavior(HitTestMode.Block)'), '气泡不得用 Block（会阻塞按钮）');
  assert.ok(src.includes(".hitTestBehavior(HitTestMode.Transparent)"),
    '根层仍须 Transparent（洞口穿透）');
});

console.log(`tour: ${checks} 组断言全部通过`);
