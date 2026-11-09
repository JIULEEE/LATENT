// 做什么：R11「渲染中断」这一层的三个（其实是六个）纯函数（model/renderLifecycle.ets）。
// 为什么：epoch 超车、防抖阈值、重试上限错一个，真机表现都是「显影中卡死」或
//         「中间那次换片白烧 2.3 s」——编译不报，只能靠这二十秒的 Node 单测盯住。
import assert from 'node:assert/strict';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const load = (f) => import(pathToFileURL(join(HERE, '.build', f)).href);

const R = await load('renderLifecycle.ts');

let pass = 0;
const fails = [];
function ok(name, fn) {
  try { fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { fails.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
}

console.log('\n1. epoch 超车（A→B→A 只让最后一次出片）');
ok('nextEpoch 单调自增', () => {
  assert.equal(R.nextEpoch(0), 1);
  assert.equal(R.nextEpoch(7), 8);
});
ok('最新 epoch 不算被超车', () => assert.equal(R.isSuperseded(5, 5), false));
ok('被更新的 epoch 顶掉 → 跳过', () => assert.equal(R.isSuperseded(5, 6), true));
ok('A→B→A：三次请求只留最后一个 epoch', () => {
  let epoch = 0;
  const seen = [];
  for (let i = 0; i < 3; i++) { epoch = R.nextEpoch(epoch); seen.push(epoch); }
  // 第一次（A）与第二次（B）都必须跳过，只有第三次（A 回来）出片。
  assert.deepEqual(seen.map((e) => R.isSuperseded(e, epoch)), [true, true, false]);
});
ok('旧 epoch 不会因为反向比较而误判', () => assert.equal(R.isSuperseded(9, 5), true));

console.log('\n2. 单飞合并（不并发、不排队）');
ok('没有链在跑 → 直接开链', () => assert.equal(R.shouldCoalesce(false, 0), false));
ok('链在跑 + 普通请求 → 只记 pending', () => assert.equal(R.shouldCoalesce(true, 0), true));
// ★ v0.34.1 M1：旧语义（ownerJob>0 旁路）会开第二条链、双份 16bit 缓冲，已被禁用。
ok('链在跑 + 页面级打开（ownerJob=42）→ 仍然只记 pending（同 owner 也不可并发）',
  () => assert.equal(R.shouldCoalesce(true, 42), true));
ok('链在跑 + 任意 ownerJob → 一律合并（1..5 逐个查）', () => {
  for (const j of [1, 2, 3, 42, 999]) {
    assert.equal(R.shouldCoalesce(true, j), true, `ownerJob=${j} 不应通过闸门`);
  }
});
ok('链没在跑 + 页面级打开 → 原地执行', () => assert.equal(R.shouldCoalesce(false, 42), false));
ok('ownerJob 默认 0：单飞判定与不传参一致',
  () => assert.equal(R.shouldCoalesce(true), R.shouldCoalesce(true, 0)));

console.log('\n3. 参数防抖阈值（拖动期间不渲染，松手才渲）');
ok('阈值 ≥ 180 ms（R11 硬要求）', () => assert.ok(R.DEBOUNCE_MS >= 180, `DEBOUNCE_MS=${R.DEBOUNCE_MS}`));
ok('阈值不超过 400 ms（再长就"松手不显影"）', () => assert.ok(R.DEBOUNCE_MS <= 400));
ok('commitDelayMs 死代码已删（提交延时只由 DEBOUNCE_MS 一个口径定义）',
  () => assert.equal(R.commitDelayMs, undefined));

console.log('\n4. 失败重试上限');
ok('0 次失败 → 允许重试', () => assert.equal(R.retryAllowed(0), true));
ok(`重试上限是 ${R.RETRY_CAP}`, () => assert.equal(R.RETRY_CAP, 3));
ok('第 2 次 → 仍允许', () => assert.equal(R.retryAllowed(2), true));
ok('到第 3 次 → 不再自动重试', () => assert.equal(R.retryAllowed(3), false));
ok('超过 3 次 → 仍然不允许', () => assert.equal(R.retryAllowed(9), false));

console.log('\n5. 失败文案去重（同一句不反复弹）');
const W = R.FAIL_NOTICE_WINDOW_MS;
ok('新的失败 key → 播', () => assert.equal(R.shouldAnnounceFailure('', 'render|boom', 0, 1000), true));
ok('同一 key 窗口内 → 不播', () => assert.equal(R.shouldAnnounceFailure('render|boom', 'render|boom', 1000, 1000 + W - 1), false));
ok('同一 key 过了窗口 → 再播一次', () => assert.equal(R.shouldAnnounceFailure('render|boom', 'render|boom', 1000, 1000 + W), true));
ok('不同 key → 立刻播', () => assert.equal(R.shouldAnnounceFailure('render|boom', 'open|boom', 1000, 1001), true));
ok('空 key 永远不播', () => assert.equal(R.shouldAnnounceFailure('', '', 0, 1), false));

console.log('\n6. 内存回归预算（连续换片 64 MiB）');
const MIB = 1024 * 1024;
ok('预算就是 64 MiB', () => assert.equal(R.MEM_GROWTH_BUDGET_BYTES, 64 * MIB));
ok('峰值不涨 → 不超预算', () => assert.equal(R.memoryGrowthExceeded(100 * MIB, 100 * MIB), false));
ok('涨 64 MiB 整 → 没超（要 > 预算才算超）', () => assert.equal(R.memoryGrowthExceeded(164 * MIB, 100 * MIB), false));
ok('涨 65 MiB → 超预算（FAIL）', () => assert.equal(R.memoryGrowthExceeded(165 * MIB, 100 * MIB), true));
ok('基线为 0（还没量到）→ 不误报', () => assert.equal(R.memoryGrowthExceeded(500 * MIB, 0), false));
ok('自定义预算生效', () => assert.equal(R.memoryGrowthExceeded(20 * MIB, 0 + MIB, 8 * MIB), true));

console.log('\n7. 渲染看门狗（FR-102：8 s 无进度自动解锁）');
const WD = R.RENDER_WATCHDOG_MS;
ok('窗口就是 8 s', () => assert.equal(WD, 8000));
ok('刚上表 → 不开火', () => assert.equal(R.watchdogExpired(1000, 1000), false));
ok('差 1 ms 没到窗口 → 不开火', () => assert.equal(R.watchdogExpired(1000, 1000 + WD - 1), false));
ok('正好到窗口 → 开火', () => assert.equal(R.watchdogExpired(1000, 1000 + WD), true));
ok('没上表（armedAt=0）→ 永不开火', () => assert.equal(R.watchdogExpired(0, 1e9), false));
ok('时钟回拨（now<armedAt）→ 不误杀', () => assert.equal(R.watchdogExpired(5000, 100), false));
ok('窗口传 0 → 不开火（防误用）', () => assert.equal(R.watchdogExpired(1, 1e6, 0), false));
ok('有进度就续期：每 7 s 一跳 → 永远不超时', () => {
  let armed = 1000;
  for (let i = 1; i <= 5; i++) {
    const now = armed + 7000;
    assert.equal(R.watchdogExpired(armed, now), false);
    armed = now;   // 进度变了 → 续期
  }
});
ok('进度不动 16 s → 一定超时', () => {
  const armed = 1000;
  assert.equal(R.watchdogExpired(armed, armed + 8000), true);
  assert.equal(R.watchdogExpired(armed, armed + 16000), true);
});

console.log('\n8. 失败必解锁（endStateFor / canEnterRender）');
ok('失败 → failed（不是 render）', () => assert.equal(R.endStateFor('failed', true), 'failed'));
ok('没成片也失败 → failed', () => assert.equal(R.endStateFor('failed', false), 'failed'));
ok('成功 → full', () => assert.equal(R.endStateFor('full', true), 'full'));
ok('取消 + 有上一帧 → full', () => assert.equal(R.endStateFor('cancelled', true), 'full'));
ok('取消 + 没帧 → idle（不停在「显影中」）', () => assert.equal(R.endStateFor('cancelled', false), 'idle'));
ok('任何原因都不可能回到 render', () => {
  for (const reason of ['full', 'failed', 'cancelled', 'unsupported']) {
    for (const hasFrame of [true, false]) {
      const s = R.endStateFor(reason, hasFrame);
      assert.notEqual(s, 'render');
      assert.notEqual(s, 'reprint');
    }
  }
});
ok('引擎就绪 → 可以进 render', () => assert.equal(R.canEnterRender(true, false), true));
ok('引擎没起来 + 没开模拟 → 不许进 render', () => assert.equal(R.canEnterRender(false, false), false));
ok('引擎没起来 + 模拟渲染 → 可以进（不过引擎）', () => assert.equal(R.canEnterRender(false, true), true));

console.log('\n9. unsupported 不进 render（模拟器无 Vulkan）');
ok('unsupported 终态就是 unsupported（有帧也一样）', () => {
  assert.equal(R.endStateFor('unsupported', true), 'unsupported');
  assert.equal(R.endStateFor('unsupported', false), 'unsupported');
});
ok('unsupported 不是 render/failed（页面不显示「显影中」、也不冒充可重试的失败）', () => {
  const s = R.endStateFor('unsupported', false);
  assert.notEqual(s, 'render');
  assert.notEqual(s, 'failed');
});
ok('模拟器路径：引擎失败 + 未开模拟 → 进不了 render', () => {
  const engineReady = false;   // initEngine 失败（VK_ERROR_INCOMPATIBLE_DRIVER）
  const mock = false;
  assert.equal(R.canEnterRender(engineReady, mock), false);
  // 进不去就必须落一个能点的终态，而不是留在 render 上把整页锁死。
  assert.notEqual(R.endStateFor('unsupported', false), 'render');
});

console.log('\n10. 排队期也算显影中（v0.34.8 P0-1）');
ok('置位 pendingRebuild 就在显影中（此时仍是 full/idle）', () => {
  assert.equal(R.isDeveloping(true, 'full'), true);
  assert.equal(R.isDeveloping(true, 'idle'), true);
});
ok('未置位时 open / render 仍算', () => {
  assert.equal(R.isDeveloping(false, 'open'), true);
  assert.equal(R.isDeveloping(false, 'render'), true);
});
ok('reprint（348 ms 重印）/ full / failed / unsupported 不算', () => {
  for (const s of ['reprint', 'full', 'failed', 'unsupported', 'idle']) {
    assert.equal(R.isDeveloping(false, s), false, s);
  }
});
ok('保险丝是 4 s：长于防抖 180 ms，短于 8 s 看门狗', () => {
  assert.ok(R.PENDING_REBUILD_FUSE_MS > R.DEBOUNCE_MS * 10);
  assert.ok(R.PENDING_REBUILD_FUSE_MS < R.RENDER_WATCHDOG_MS);
});

const total = pass + fails.length;
console.log(`\nPASS ${pass}/${total}`);
if (fails.length > 0) {
  console.log(`FAILED: ${fails.join(', ')}`);
  process.exit(1);
}
