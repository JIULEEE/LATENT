// 做什么：在 Node 里跑 135 半格双帧（`overscan_pair`）的纯函数：
//         拼版几何（37:24 / 18×24 单格 / 1 mm 缝）、像素搬运、开关往返、配方往返。
// 为什么：拼版尺寸错一点，引擎的 `overscan.cpp` 形状闸（容差 5%）就直接拒渲染；
//         整图不拼版则两窗错位。这两类错误都只在真机看得见，先用单测钉死。
// 用法：bash engine-ohos/tests/arkts/run.sh
import assert from 'node:assert/strict';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';
import { readFileSync } from 'node:fs';

const HERE = dirname(fileURLToPath(import.meta.url));
const half = await import(pathToFileURL(join(HERE, '.build/halfFrame.ts')).href);
const fp = await import(pathToFileURL(join(HERE, '.build/frameParams.ts')).href);
const {
  halfPairGeometry, halfPairCanvas, halfPairRatioError,
  halfSingleAspect, halfPairAspect, halfCenteredCrop, halfGateCrop
} = half;
const {
  NEUTRAL_FRAME, withFrame, normalizeFrame, sameFrame, frameJson, frameGateRatio,
  frameRatioFor, PAIR_PORTRAIT_RATIO, PAIR_ACROSS_MM, PAIR_ALONG_MM, PAIR_GATE_ALONG_MM, PAIR_GAP_MM
} = fp;

let pass = 0;
const failures = [];
function ok(name, fn) {
  try { fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { failures.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
}

// 引擎 `overscan.cpp` 的形状闸：整幅 37:24、单窗 18×24，容差 5%。
const SHAPE_TOL = 0.005; // 本实现取偶后误差应远小于 0.5%

console.log('\n1. 常量与引擎几何一致');
ok('37 × 24 mm、单窗 18 mm、缝 1 mm', () => {
  assert.equal(PAIR_ALONG_MM, 37);
  assert.equal(PAIR_ACROSS_MM, 24);
  assert.equal(PAIR_GATE_ALONG_MM, 18);
  assert.equal(PAIR_GAP_MM, 1);
  assert.equal(PAIR_PORTRAIT_RATIO, 24 / 37);
});
ok('frameGateRatio：pair 走 24/37，非 pair 退回画幅表', () => {
  assert.equal(frameGateRatio('135_half', true), PAIR_PORTRAIT_RATIO);
  assert.equal(frameGateRatio('135_half', false), frameRatioFor('135_half'));
  assert.equal(frameGateRatio('135', true), frameRatioFor('135'), 'pair 只对 135_half 生效');
});

console.log('\n2. 拼版几何（3:2 源图）');
const LAND = halfPairGeometry(3000, 2000);
ok('横幅：画布 37:24，误差 <0.5%', () => {
  assert.equal(LAND.vertical, false);
  assert.ok(halfPairRatioError(LAND.width, LAND.height) < SHAPE_TOL,
    `误差 ${(halfPairRatioError(LAND.width, LAND.height) * 100).toFixed(3)}%`);
  assert.equal(LAND.height, 2000, '短边不缩放');
});
ok('单格 18×24（宽/高 = 0.75），误差 <0.5%', () => {
  const r = LAND.tileWidth / LAND.tileHeight;
  assert.ok(Math.abs(r / 0.75 - 1) < SHAPE_TOL, `单格比例 ${r.toFixed(4)}`);
});
ok('缝 ≈ 1 mm（画布长边 − 2 × 单格）', () => {
  assert.equal(LAND.gap, LAND.width - 2 * LAND.tileWidth);
  assert.ok(LAND.gap > 0);
  const expected = 2000 / PAIR_ACROSS_MM; // 1 mm 对应像素
  assert.ok(Math.abs(LAND.gap / expected - 1) < 0.05, `缝 ${LAND.gap}px，期望 ${expected.toFixed(1)}px`);
});
ok('裁切矩形与单格等大（1:1 中心裁，无重采样）', () => {
  assert.equal(LAND.cropWidth, LAND.tileWidth);
  assert.equal(LAND.cropHeight, LAND.tileHeight);
  assert.equal(LAND.cropHeight, 2000);
});

const PORT = halfPairGeometry(2000, 3000);
ok('竖幅：画布 24:37，误差 <0.5%', () => {
  assert.equal(PORT.vertical, true);
  assert.equal(PORT.width, 2000);
  assert.ok(halfPairRatioError(PORT.width, PORT.height) < SHAPE_TOL,
    `误差 ${(halfPairRatioError(PORT.width, PORT.height) * 100).toFixed(3)}%`);
});
ok('竖幅单格 = 24×18（宽/高 = 4/3）', () => {
  assert.ok(Math.abs(PORT.tileWidth / PORT.tileHeight / (4 / 3) - 1) < SHAPE_TOL,
    `${PORT.tileWidth}x${PORT.tileHeight}`);
  // 朝向不同但片门一致：单格面积恒等于 0.75 × 短边²。
  const area = PORT.tileWidth * PORT.tileHeight;
  const want = 0.75 * PORT.width * PORT.width;
  assert.ok(Math.abs(area / want - 1) < SHAPE_TOL);
});

console.log('\n3. 像素搬运：两格同图、缝留黑');
// 600×900 竖幅：短边 600，画布 600×926，单格 600×450，缝 26。
const W = 600, H = 900;
const G = halfPairGeometry(W, H);
function pattern(x, y) {
  return [x & 255, y & 255, 7, 255];
}
const src = new Uint8Array(W * H * 4);
for (let y = 0; y < H; y++) {
  for (let x = 0; x < W; x++) {
    src.set(pattern(x, y), (y * W + x) * 4);
  }
}
const dst = new Uint8Array(halfPairCanvas(src.buffer, W, H));
function at(x, y) {
  const i = (y * G.width + x) * 4;
  return [dst[i], dst[i + 1], dst[i + 2], dst[i + 3]];
}
ok('画布尺寸 = geometry', () => {
  assert.equal(dst.length, G.width * G.height * 4);
  assert.equal(G.width, 600);
  assert.equal(G.height, 926);
  assert.equal(G.tileHeight, 450);
  assert.equal(G.gap, 26);
});
ok('第一格 = 源图中心裁切', () => {
  assert.deepEqual(at(5, 5), pattern(5, G.cropY + 5));
  assert.deepEqual(at(595, 445), pattern(595, G.cropY + 445));
});
ok('第二格 = 同一张图的同一裁切（沿片方向偏移 单格+缝）', () => {
  const dy = G.tileHeight + G.gap;
  assert.deepEqual(at(5, dy + 5), pattern(5, G.cropY + 5));
  assert.deepEqual(at(595, dy + 445), pattern(595, G.cropY + 445));
});
ok('缝整行黑（引擎不采样，但不能带画面）', () => {
  for (let y = G.tileHeight; y < G.tileHeight + G.gap; y++) {
    for (let x = 0; x < G.width; x += 97) {
      assert.deepEqual(at(x, y), [0, 0, 0, 0], `缝 (${x},${y}) 不是黑`);
    }
  }
});
ok('画布没有越界写入（最后一格下方仍为黑）', () => {
  const last = G.tileHeight + G.gap + G.tileHeight;
  assert.ok(last <= G.height, `${last} > ${G.height}`);
  for (let y = last; y < G.height; y++) {
    assert.deepEqual(at(3, y), [0, 0, 0, 0]);
  }
});

console.log('\n4. 开关往返恒等（关 → 开 → 关）');
const HALF = withFrame(NEUTRAL_FRAME, 'overscan_format', '135_half');
const ON = withFrame(HALF, 'overscan_pair', true);
const OFF = withFrame(ON, 'overscan_pair', false);
ok('默认关', () => assert.equal(NEUTRAL_FRAME.overscan_pair, false));
ok('开 → delta 只有 overscan_pair', () => {
  assert.equal(fp.frameDelta(ON, HALF), '{"overscan_pair":true}');
});
ok('关回来与初始完全相等', () => assert.equal(sameFrame(OFF, HALF), true));
ok('画幅离开 135_half 时 pair 自动清掉', () => {
  const other = withFrame(ON, 'overscan_format', '135');
  assert.equal(other.overscan_pair, false);
  assert.equal(sameFrame(other, withFrame(NEUTRAL_FRAME, 'overscan_format', '135')), true);
});
ok('normalizeFrame：老配方没有 pair 键 → false', () => {
  assert.equal(normalizeFrame({ overscan_format: '135_half' }).overscan_pair, false);
});
ok('normalizeFrame：非 135_half 带 pair=true 被收敛', () => {
  const n = normalizeFrame({ overscan_format: '135', overscan_pair: true });
  assert.equal(n.overscan_pair, false);
});

console.log('\n5. 配方往返');
ok('frameJson → parse → normalize 恒等（pair 保留）', () => {
  const text = frameJson(ON);
  const back = normalizeFrame(JSON.parse(text));
  assert.equal(back.overscan_pair, true);
  assert.equal(sameFrame(back, ON), true);
});
ok('frameJson 是 19 键完整对象', () => {
  assert.equal(Object.keys(JSON.parse(frameJson(ON))).length, 19);
});
ok('pair 的 geometry 与引擎形状闸一致（24/37）', () => {
  const ratio = ON.overscan_pair ? frameGateRatio(ON.overscan_format, true) : 0;
  assert.equal(ratio, 24 / 37);
  assert.ok(Math.abs(1 / ratio - 37 / 24) < 1e-9);
});

console.log('\n6. v0.49.1 真机 FAIL 回归（37:24 拼版 / 单窗 18:24 / 缝宽 / 关闭复位 / 16bit 预裁 / 批量同函数）');
// 真机 4000×2681 的工程：拼版输出必须严格 37:24（不是导出图的 37.9×35 胶片画布）。
const REAL = halfPairGeometry(4000, 2681);
ok('37:24：4000×2681 拼版 = 4134×2681，比例误差 <0.05%', () => {
  assert.equal(REAL.width, 4134, `实际 ${REAL.width}`);
  assert.equal(REAL.height, 2681);
  assert.equal(REAL.vertical, false);
  assert.ok(halfPairRatioError(REAL.width, REAL.height) < 0.0005,
    `误差 ${(halfPairRatioError(REAL.width, REAL.height) * 100).toFixed(4)}%`);
  assert.ok(Math.abs(REAL.width / REAL.height - 37 / 24) < 0.001,
    `${REAL.width}/${REAL.height}=${(REAL.width / REAL.height).toFixed(4)}`);
});
ok('单窗 18:24：横幅裁成 4:3、竖幅裁成 3:4（引擎 gate 24×18）', () => {
  const land = halfGateCrop(4000, 2681, 0.75);
  const landPx = (land.w * 4000) / (land.h * 2681);
  assert.ok(Math.abs(landPx / (4 / 3) - 1) < 1e-9, `横幅 ${landPx.toFixed(4)}`);
  assert.equal(land.h, 1);
  assert.ok(land.x > 0 && land.y === 0);
  const port = halfGateCrop(2000, 3000, 0.75);
  const portPx = (port.w * 2000) / (port.h * 3000);
  assert.ok(Math.abs(portPx / (3 / 4) - 1) < 1e-9, `竖幅 ${portPx.toFixed(4)}`);
  assert.equal(port.w, 1);
  assert.equal(halfSingleAspect(3000, 2000), 4 / 3);
  assert.equal(halfSingleAspect(2000, 3000), 3 / 4);
  assert.equal(halfPairAspect(3000, 2000), 37 / 24);
});
ok('缝宽 = 整幅的 1/37（3600×2400 → 3700×2400，缝 100px）', () => {
  const g = halfPairGeometry(3600, 2400);
  assert.equal(g.width, 3700);
  assert.equal(g.height, 2400);
  assert.equal(g.tileWidth, 1800);
  assert.equal(g.gap, 100);
  assert.ok(Math.abs(g.gap / g.width - 1 / 37) < 1e-9,
    `缝占比 ${(g.gap / g.width).toFixed(6)}`);
});
ok('关闭双帧复位：37:24 的 crop_h=0.8647 → 单片门 4:3（h=1）', () => {
  // 真机残留值：已裁成 4:3 的 3574×2681 再按 37:24 拟合 → 0.8647。
  const stale = halfCenteredCrop(3574, 2681, 37 / 24);
  assert.ok(Math.abs(stale.h - 0.8647) < 0.0001, `stale.h=${stale.h.toFixed(4)}`);
  assert.equal(stale.w, 1);
  const reset = halfGateCrop(3574, 2681, 0.75);
  // 源图 3574×2681 比 4:3 窄 0.02%，所以按 4:3 拟合只会裁掉 0.02% 的高度。
  assert.ok(Math.abs(reset.h - 1) < 1e-3, `reset.h=${reset.h}`);
  assert.ok(Math.abs(reset.w - 1) < 1e-9, `reset.w=${reset.w}`);
  const resetAspect = (reset.w * 3574) / (reset.h * 2681);
  assert.ok(Math.abs(resetAspect / (4 / 3) - 1) < 1e-9, `${resetAspect.toFixed(4)}`);
});
ok('16bit 预裁：居中裁到片门形状（单窗 24:18），不再用 37:24', () => {
  const single = halfGateCrop(4000, 2681, 0.75);
  const pair = halfCenteredCrop(4000, 2681, 37 / 24);
  assert.equal(single.h, 1);
  assert.ok(single.w < 1 && single.x > 0);
  assert.ok(Math.abs((single.w * 4000) / (single.h * 2681) - 4 / 3) < 1e-9);
  assert.ok(Math.abs((pair.w * 4000) / (pair.h * 2681) - 37 / 24) < 1e-9);
  assert.ok(Math.abs(single.w - pair.w) > 0.01, '单窗与双窗裁切必须不同');
});
ok('批量与编辑器同函数：composePairPrepared / cropPreparedToAspect 唯一入口', () => {
  const root = join(HERE, '..', '..', '..', 'app', 'entry', 'src', 'main', 'ets');
  const vm = readFileSync(join(root, 'viewmodels', 'EditorVM.ets'), 'utf8');
  const batch = readFileSync(join(root, 'services', 'batchExport.ets'), 'utf8');
  const compose = readFileSync(join(root, 'services', 'pairCompose.ets'), 'utf8');
  // 拼版：编辑器和批量都必须走 composePairPrepared（同一份实现）。
  for (const src of [vm, batch]) {
    assert.ok(src.includes('composePairPrepared('), '缺 composePairPrepared');
  }
  // 单窗预裁：批量走 cropPreparedToAspect。
  // v0.55.0 borderfix：编辑器 16bit 不再走 halfGateCrop 原生几何裁切（引擎形状闸量的是裁切前的
  // 画幅，那条路必败：真机 BUG-C），改为与批量共用 planGateFrame + gatePreparedRect。
  assert.ok(batch.includes('cropPreparedToAspect('), '批量缺 cropPreparedToAspect');
  for (const src of [vm, batch]) {
    assert.ok(src.includes('planGateFrame('), '缺 planGateFrame');
    assert.ok(src.includes('gatePreparedRect('), '缺 gatePreparedRect');
  }
  assert.equal(vm.includes('halfGateCrop('), false, '编辑器不应再用 halfGateCrop 写用户几何');
  assert.equal((compose.match(/export function gatePreparedRect\b/g) || []).length, 1);
  assert.equal((compose.match(/export async function composePairPrepared\b/g) || []).length, 1);
  assert.equal((compose.match(/export async function cropPreparedToAspect\b/g) || []).length, 1);
});

console.log(`\n${pass} passed, ${failures.length} failed`);
if (failures.length) { console.log('FAILED:', failures.join(' | ')); process.exit(1); }
console.log('ALL OK');
