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
  TourRect, TourScreen, capsuleRect, exportRect, homeImportRect, marketConfigRect, photoAnchorRect,
  bubbleRect, maskRects, editorCapsuleBottom, TOUR_EDGE_PAD, TOUR_GAP, TOUR_BOTTOM_SAFE,
  TOUR_CENTER_RATIO, EDITOR_CAPSULE_H
} = geo;
const {
  TOUR_STEPS, TourSession, TourFlow, tourSeen, setTourSeen, resetTour, TOUR_SEEN_KEY,
  firstStepOfPage, lastStepOfPage, hasStepsForPage, nextStepOfPage, prevStepOfPage
} = tour;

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
  assert.equal(TOUR_STEPS.length, 8, '八步流程（首页 2 + 编辑器 5 + 市场 1）');
  assert.equal(session.index, 0);
  assert.equal(session.label(), '1/8');
  assert.equal(session.prev(), false, '第一步不能再退');
  assert.equal(session.next(), true);
  assert.equal(session.label(), '2/8');
  assert.equal(session.prev(), true);
  assert.equal(session.label(), '1/8');
});

// ---- 5. 末步判定与「下一步」不再前进 ----
ok('最后一步 isLast=true，next() 返回 false', () => {
  const session = new TourSession(TOUR_STEPS, 99); // 越界开步 → 夹到末步
  assert.equal(session.index, 7);
  assert.equal(session.isLast(), true);
  assert.equal(session.next(), false);
  assert.equal(session.index, 7);
  assert.equal(session.label(), '8/8');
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

// ---- 8. 气泡落点：上方优先 / 下方兜底 / 无洞居中偏上 / 永不压底栏 ----
ok('气泡贴锚点 8vp，且任何情况下不越过「屏高 − 96vp」', () => {
  const screen = new TourScreen(360, 780, 38, 28);
  const bubbleH = 160;
  const bottomSafe = 780 - TOUR_BOTTOM_SAFE;

  // 锚点在顶部（首页＋）：上方放不下 → 下方 8vp
  const imp = homeImportRect(screen);
  const below = bubbleRect(screen, imp, bubbleH);
  assert.equal(below.x, TOUR_EDGE_PAD);
  assert.equal(below.width, 360 - TOUR_EDGE_PAD * 2);
  assert.equal(below.y, imp.y + imp.height + TOUR_GAP);
  assert.equal(TOUR_GAP, 8, '锚点上下间距 8vp');

  // 锚点在底部（旧编辑器胶囊矩形）→ 上方 8vp，且不压底栏
  const cap = capsuleRect(screen);
  const above = bubbleRect(screen, cap, bubbleH);
  // 上方 8vp 会越过安全线时，夹到安全线（524 = 684 − 160），而不是压到底栏。
  assert.equal(above.y, Math.min(cap.y - TOUR_GAP - bubbleH, bottomSafe - bubbleH));
  assert.ok(above.y + above.height <= bottomSafe, '不越过屏高 − 96vp');

  // 无锚点 → 垂直居中偏上（centerY = 屏高 × 0.42），绝不贴底
  const noHole = bubbleRect(screen, null, bubbleH);
  assert.equal(noHole.y, 780 * TOUR_CENTER_RATIO - bubbleH / 2);
  assert.ok(noHole.y + noHole.height <= bottomSafe, '无锚点也不压底栏');

  // 洞占满整屏、气泡比可用空间高 → 夹到顶边 16vp 内
  const huge = new TourRect(0, 0, 360, 780);
  const clamped = bubbleRect(screen, huge, 2000);
  assert.equal(clamped.y, 38 + TOUR_EDGE_PAD, '夹到 topInset + 16');
});

// ---- 8b. 步骤页面归属：首页 2 步 / 编辑器 5 步 / 市场 1 步 ----
ok('步骤 1/2 属首页，3–7 属编辑器，8 属市场', () => {
  assert.equal(TOUR_STEPS[0].page, 'home');
  assert.equal(TOUR_STEPS[0].target, 'home_import');
  assert.equal(TOUR_STEPS[1].page, 'home');
  assert.equal(TOUR_STEPS[1].target, 'home_sample');
  assert.equal(TOUR_STEPS[1].action, 'sample', '第 2 步主按钮：用示例照片开始');
  assert.equal(TOUR_STEPS[2].page, 'editor');
  assert.equal(TOUR_STEPS[2].target, 'editor_photo', '长按照片看原图锚定照片区');
  assert.equal(TOUR_STEPS[3].target, 'editor_capsule', '底部四颗药丸锚定整条胶囊');
  // v0.54.0 / #67：5/8、6/8 原来是 'none'（只有气泡），现在各自锚定实测控件。
  assert.equal(TOUR_STEPS[4].page, 'editor');
  assert.equal(TOUR_STEPS[4].target, 'editor_material', '材料步锚定子切换行');
  assert.equal(TOUR_STEPS[5].page, 'editor');
  assert.equal(TOUR_STEPS[5].target, 'editor_params', '参数步锚定参数区');
  for (let i = 0; i < TOUR_STEPS.length; i++) {
    assert.notEqual(TOUR_STEPS[i].target, 'none', `第 ${i + 1} 步不能没有高亮`);
  }
  assert.equal(TOUR_STEPS[6].target, 'editor_export', '导出锚定右上角导出钮');
  assert.equal(TOUR_STEPS[7].page, 'market');
  assert.equal(TOUR_STEPS[7].target, 'market_config');
});

// ---- 8c. 同页步骤游标：跨页不串台，页边界返回 -1 ----
ok('同页前进/回退在页边界停住', () => {
  assert.equal(firstStepOfPage('home'), 0);
  assert.equal(lastStepOfPage('home'), 1);
  assert.equal(firstStepOfPage('editor'), 2);
  assert.equal(lastStepOfPage('editor'), 6);
  assert.equal(firstStepOfPage('market'), 7);
  assert.equal(hasStepsForPage('market'), true);
  assert.equal(nextStepOfPage('home', 1), -1, '首页讲完不串到编辑器');
  assert.equal(prevStepOfPage('editor', 2), -1, '编辑器首步不退回首页');
  assert.equal(nextStepOfPage('editor', 6), -1, '编辑器末步不串到市场');
  assert.equal(prevStepOfPage('market', 7), -1);
  assert.equal(nextStepOfPage('editor', 2), 3);
});

// ---- 8d. 跨页进度：各页独立保存，完成标记只影响本页 ----
ok('TourFlow 每页独立进度，markDone 不重置其它页', () => {
  const flow = new TourFlow();
  flow.start();
  assert.equal(flow.indexFor('home'), 0);
  assert.equal(flow.indexFor('editor'), 2);
  assert.equal(flow.indexFor('market'), 7);
  flow.setIndex('editor', 4);
  assert.equal(flow.indexFor('editor'), 4);
  assert.equal(flow.indexFor('home'), 0, '编辑器进度不影响首页');
  flow.markDone('home');
  assert.equal(flow.isPageDone('home'), true);
  assert.equal(flow.isPageDone('editor'), false);
  flow.stop();
  assert.equal(flow.active, false);
});

// ---- 8e. 新锚点：照片区中心框不出照片、配置按钮贴右上 ----
ok('照片锚点居中且不越界，配置锚点贴右上 44 热区', () => {
  const photo = new TourRect(16, 120, 328, 400);
  const anchor = photoAnchorRect(photo);
  assert.ok(anchor.x >= photo.x && anchor.x + anchor.width <= photo.x + photo.width, '横向不出照片');
  assert.ok(anchor.y >= photo.y && anchor.y + anchor.height <= photo.y + photo.height, '纵向不出照片');
  assert.equal(anchor.x + anchor.width / 2, photo.x + photo.width / 2, '水平居中');
  assert.equal(anchor.y + anchor.height / 2, photo.y + photo.height / 2, '垂直居中');

  const screen = new TourScreen(360, 780, 38, 28);
  const cfg = marketConfigRect(screen);
  assert.equal(cfg.width, 44);
  assert.equal(cfg.height, 44);
  assert.equal(cfg.x + cfg.width, 360 - TOUR_EDGE_PAD + 2, '44 热区贴右边');
  assert.equal(cfg.y, 38 + (56 - 40) / 2 - 2, '标题栏 56 内 40 按钮居中后外扩 2');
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

// ---- 11. v0.54.0 / #67：编辑器每个 target 都要有「量测 id → 页面组件 id → 挖孔分支」三段接线 ----
ok('编辑器 5 个 target 在 TourOverlay 与 S2Editor 两边都接上', () => {
  const root = join(HERE, '..', '..', '..', 'app', 'entry', 'src', 'main', 'ets');
  const ov = readFileSync(join(root, 'components', 'TourOverlay.ets'), 'utf8');
  const ed = readFileSync(join(root, 'pages', 'S2Editor.ets'), 'utf8');
  const map = { editor_photo: 'tour_photo', editor_capsule: 'tour_capsule', editor_export: 'tour_export',
    editor_material: 'tour_material', editor_params: 'tour_params' };
  for (const step of TOUR_STEPS.filter((x) => x.page === 'editor')) {
    const id = map[step.target];
    assert.ok(id, `编辑器步骤 ${step.id} 的 target ${step.target} 没有对应组件 id`);
    assert.ok(ov.includes(`if (target === '${step.target}') return '${id}';`), `anchorId() 缺 ${step.target}`);
    assert.ok(ov.includes(`'${step.target}'`) && new RegExp(`step\.target === '${step.target}'`).test(ov),
      `holeNow() 缺 ${step.target} 分支`);
    const idHit = ed.includes(`.id('${id}')`) || (id === 'tour_export' && ed.includes("'tour_export'"));
    assert.ok(idHit, `S2Editor 没有 .id('${id}')`);
  }
});
ok('教程讲材料/参数前先切到对应页签（syncTourTab 接在 onStepChange 上）', () => {
  const root = join(HERE, '..', '..', '..', 'app', 'entry', 'src', 'main', 'ets');
  const ed = readFileSync(join(root, 'pages', 'S2Editor.ets'), 'utf8');
  assert.ok(ed.includes('this.syncTourTab(index);'), 'onStepChange 没调 syncTourTab');
  const body = ed.slice(ed.indexOf('private syncTourTab('), ed.indexOf('private launch('));
  assert.ok(body.includes("'editor_material'") && body.includes('this.launch(0)'), '材料步要切到材料页');
  assert.ok(body.includes("'editor_params'") && body.includes('this.launch(1)'), '参数步要切到印相页');
});

console.log(`tour: ${checks} 组断言全部通过`);
