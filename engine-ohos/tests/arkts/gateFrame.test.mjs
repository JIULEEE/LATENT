// 做什么：v0.55.0 borderfix（真机 BUG-A / BUG-C / BUG-B）的回归单测。
// 为什么：引擎片门形状闸量的是「会话输入图」的形状（overscan.cpp:2251 + :535），几何裁切救不了；
//         修法是 App 先把取景烘进送引擎的图。规则在 model/gateCrop.ets#planGateFrame，这里钉死，
//         接线部分读源码字符串盯 EditorVM 真实代码（项目约定 §4：不能只测抽出来的函数）。
// 跑法：node --experimental-strip-types --no-warnings engine-ohos/tests/arkts/gateFrame.test.mjs
import assert from 'node:assert/strict';
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '../../..');
const ETS = join(ROOT, 'app/entry/src/main/ets');
const SRC = join(ETS, 'model');
const BUILD = join(HERE, '.build');
mkdirSync(BUILD, { recursive: true });
for (const name of ['gateCrop', 'perspectiveMath', 'geometryParams', 'frameParams', 'paramSpec', 'errorText',
  'renderLifecycle', 'splitMath']) {
  let text = readFileSync(join(SRC, `${name}.ets`), 'utf8');
  text = text.replace(/from '\.\/([A-Za-z0-9_]+)'/g, "from './$1.ts'");
  text = text.replace(/^import \{ SliderSpec \}/m, 'import type { SliderSpec }');
  writeFileSync(join(BUILD, `${name}.ts`), text);
}
const load = (name) => import(pathToFileURL(join(BUILD, `${name}.ts`)).href);
const GATE = await load('gateCrop');
const GEO = await load('geometryParams');
const FR = await load('frameParams');
const ERR = await load('errorText');
const RL = await load('renderLifecycle');
const SPLIT = await load('splitMath');
const VM = readFileSync(join(ETS, 'viewmodels/EditorVM.ets'), 'utf8').replace(/\r\n/g, '\n');
const GEO_WORKER = readFileSync(join(ETS, 'viewmodels/editorGeoPreviewWorker.ets'), 'utf8').replace(/\r\n/g, '\n');
const PAGE = readFileSync(join(ETS, 'pages/S2Editor.ets'), 'utf8').replace(/\r\n/g, '\n');
const OVERLAY = readFileSync(join(ETS, 'components/CropOverlay.ets'), 'utf8').replace(/\r\n/g, '\n');
const PAIR = readFileSync(join(ETS, 'services/pairCompose.ets'), 'utf8').replace(/\r\n/g, '\n');
const BATCH = readFileSync(join(ETS, 'services/batchExport.ets'), 'utf8').replace(/\r\n/g, '\n');
const NAPI = readFileSync(join(ROOT, 'app/entry/src/main/cpp/napi_session.cpp'), 'utf8')
  .replace(/\r\n/g, '\n');

let pass = 0;
const ok = (name, fn) => { fn(); pass++; console.log(`  ok ${name}`); };
const between = (text, a, b) => {
  const i = text.indexOf(a);
  assert.ok(i >= 0, `找不到锚点: ${a}`);
  const j = text.indexOf(b, i + a.length);
  assert.ok(j > i, `找不到结束锚点: ${b}`);
  return text.slice(i, j);
};
const NEUTRAL = () => ({ quarterTurns: 0, rotationDeg: 0, flipH: false, flipV: false,
  crop: { x: 0, y: 0, w: 1, h: 1 }, lockGate: true });
const geo = (patch) => Object.assign(NEUTRAL(), patch);

// 引擎形状闸的原样复刻（overscan.cpp:529-541，单窗）：长/短 对 片门长/短，偏差 > 5% 即拒。
const GATE_MM = { '135': [36.25, 24.3], '135_half': [24, 18], '120_645': [56, 41.5],
  '120_6x6': [56, 56], '135_xpan': [65, 24], '120_6x7': [69.5, 56] };
const engineAccepts = (w, h, format) => {
  const mm = GATE_MM[format];
  const ratio = (Math.max(w, h) / Math.max(1, Math.min(w, h))) /
    (Math.max(mm[0], mm[1]) / Math.min(mm[0], mm[1]));
  return Math.abs(ratio - 1) <= 0.05;
};
// 会话输入图 = 烘过的像素矩形；引擎量的画幅 = 它按 90° 步进换轴（pipeline.cpp:670-671）。
const sessionFrame = (plan, w, h, turns) => {
  const px = plan.kind === 'bake' ? GATE.gatePixelRect(plan.rect, w, h) : { x: 0, y: 0, w, h };
  return turns % 2 === 1 ? [px.h, px.w] : [px.w, px.h];
};

console.log('gateFrame: BUG-A（8bit，用户裁切 + 645）');
ok('复现前提：真机那组数在旧做法下必被引擎拒（1600x1067 对 56x41.5）', () => {
  assert.equal(engineAccepts(1600, 1067, '120_645'), false);
  assert.equal(engineAccepts(1600, 1067, '135'), true);   // 同状态选 135 成功
});
ok('BUG-A：1600x1067，旋转页重置后的裁切 0.35735,0,0.64265,0.57731，选 645', () => {
  const g = geo({ crop: { x: 0.35735, y: 0, w: 0.64265, h: 0.57731 } });
  const p = GATE.planGateFrame(true, '120_645', 1600, 1067, g);
  assert.equal(p.kind, 'bake');
  assert.equal(p.centered, false);
  assert.equal(p.refit, true);                       // 1028x616=1.669 不是 1.349，要收
  assert.ok(Math.abs(p.aspect - 1.349) < 1e-9);
  // 在用户框内居中收：高不动、宽收窄，中心不动
  assert.ok(Math.abs(p.display.h - 0.57731) < 1e-9);
  assert.ok(Math.abs(p.display.y - 0) < 1e-9);
  assert.ok(Math.abs((p.display.x + p.display.w / 2) - (0.35735 + 0.64265 / 2)) < 1e-9);
  assert.ok(p.display.x >= 0.35735 - 1e-9 && p.display.x + p.display.w <= 1 + 1e-9);
  const px = GATE.gatePixelRect(p.rect, 1600, 1067);
  assert.deepEqual([px.w, px.h], [831, 616]);
  assert.ok(Math.abs(px.w / px.h / 1.349 - 1) < 0.005);
  const [fw, fh] = sessionFrame(p, 1600, 1067, 0);
  assert.equal(engineAccepts(fw, fh, '120_645'), true);
  // 引擎几何：裁切发满幅（不再叠乘），旋转/翻转原样
  assert.deepEqual(p.session.crop, { x: 0, y: 0, w: 1, h: 1 });
  assert.equal(GEO.isNeutralGeometry(p.session), true);
  // 用户参数没被改写
  assert.deepEqual(g.crop, { x: 0.35735, y: 0, w: 0.64265, h: 0.57731 });
});
ok('只翻转（无裁切）+ 半格 / XPAN / 645（真机 R2 旁证的三次失败）都能过闸，翻转留给引擎', () => {
  for (const f of ['135_half', '135_xpan', '120_645']) {
    const p = GATE.planGateFrame(true, f, 1600, 1067, geo({ flipH: true }));
    assert.equal(p.kind, 'bake', f);
    assert.equal(p.session.flipH, true, f);
    assert.deepEqual(p.session.crop, { x: 0, y: 0, w: 1, h: 1 }, f);
    const [fw, fh] = sessionFrame(p, 1600, 1067, 0);
    assert.equal(engineAccepts(fw, fh, f), true, f);
    // 居中框翻转后还是同一块
    assert.ok(Math.abs(p.rect.x + p.rect.w / 2 - 0.5) < 1e-9, f);
  }
});
ok('只右转 90°（无裁切、无翻转）+ 半格 / XPAN / 645 / 6x6：旋转不丢，片门居中收，过闸', () => {
  for (const turns of [1, 3]) {
    for (const f of ['135_half', '135_xpan', '120_645', '120_6x6']) {
      const g = geo({ quarterTurns: turns });
      const p = GATE.planGateFrame(true, f, 1600, 1067, g);
      assert.equal(p.kind, 'bake', f);
      assert.equal(p.session.quarterTurns, turns, f);
      assert.equal(p.session.flipH, false, f);
      assert.deepEqual(p.session.crop, { x: 0, y: 0, w: 1, h: 1 }, f);
      // 显示帧是竖的（1067x1600）→ 竖片门；居中
      assert.ok(p.aspect <= 1, f);
      assert.ok(Math.abs(p.display.x + p.display.w / 2 - 0.5) < 1e-9, f);
      assert.ok(Math.abs(p.display.y + p.display.h / 2 - 0.5) < 1e-9, f);
      assert.ok(Math.abs(p.rect.x + p.rect.w / 2 - 0.5) < 1e-9, f);
      const [fw, fh] = sessionFrame(p, 1600, 1067, turns);
      assert.equal(engineAccepts(fw, fh, f), true, `${f} ${fw}x${fh}`);
      assert.ok(fh >= fw, f);                       // 引擎看到的画幅也是竖的
      assert.equal(g.quarterTurns, turns);
    }
  }
});
ok('右转 90° + 偏心裁切 + 645：源帧矩形 = 显示框逆着转回去，片门朝向跟着用户的框', () => {
  // 真机 E-H：turns=1，显示框 0.42269,0.35735,0.57731,0.64265（显示帧 1067x1600）
  const g = geo({ quarterTurns: 1, crop: { x: 0.42269, y: 0.35735, w: 0.57731, h: 0.64265 } });
  const p = GATE.planGateFrame(true, '120_645', 1600, 1067, g);
  assert.equal(p.kind, 'bake');
  assert.ok(p.aspect < 1);                           // 616x1028 是竖框 → 竖片门
  assert.deepEqual(p.rect, GEO.sourceCropFor(1, p.display, false, false));
  assert.equal(p.session.quarterTurns, 1);
  const [fw, fh] = sessionFrame(p, 1600, 1067, 1);
  assert.equal(engineAccepts(fw, fh, '120_645'), true);
  // 显示帧里仍在用户框内
  assert.ok(p.display.x >= g.crop.x - 1e-9 && p.display.y >= g.crop.y - 1e-9);
  assert.ok(p.display.x + p.display.w <= g.crop.x + g.crop.w + 1e-9);
  assert.ok(p.display.y + p.display.h <= g.crop.y + g.crop.h + 1e-9);
});
ok('用户裁切已经是片门形状（3% 内）：原样烘，不再收', () => {
  const crop = GEO.centeredRatioCrop(1600, 1067, 1.349);
  const moved = { x: 0.02, y: crop.y, w: crop.w, h: crop.h };
  const p = GATE.planGateFrame(true, '120_645', 1600, 1067, geo({ crop: moved }));
  assert.equal(p.kind, 'bake');
  assert.equal(p.refit, false);
  assert.deepEqual(p.display, moved);
});

console.log('gateFrame: BUG-C（16bit + 135 半格单格）');
ok('复现前提：1600x1065 对 24x18 必拒；6x6 同（真机 R2-2）', () => {
  assert.equal(engineAccepts(1600, 1065, '135_half'), false);
  assert.equal(engineAccepts(1600, 1065, '120_6x6'), false);
});
ok('BUG-C：DNG 3474x2314（引擎 1600 档 = 1600x1065），中性几何，选 135 半格', () => {
  const g = NEUTRAL();
  const p = GATE.planGateFrame(true, '135_half', 3474, 2314, g);
  assert.equal(p.kind, 'bake');
  assert.equal(p.centered, true);
  assert.equal(p.refit, false);
  assert.ok(Math.abs(p.aspect - 4 / 3) < 1e-9);
  assert.equal(p.rect.w.toFixed(3), '0.888');        // 与真机日志 crop=0.888x1.000 同一块
  assert.equal(p.rect.h, 1);
  const px = GATE.gatePixelRect(p.rect, 3474, 2314);
  assert.deepEqual([px.w, px.h], [3085, 2314]);
  assert.equal(engineAccepts(px.w, px.h, '135_half'), true);
  // 引擎 1600 档按长边缩：1600 x 1200
  assert.equal(engineAccepts(1600, Math.round(1600 * px.h / px.w), '135_half'), true);
  // 关键差别：片门裁切不再写进用户几何（旧做法 setGeometryDraft({crop: gate}) 改写了项目参数）
  assert.equal(GEO.isNeutralGeometry(p.session), true);
  assert.deepEqual(g.crop, { x: 0, y: 0, w: 1, h: 1 });
  // 同一组数换 1600x1065 口径也一样过
  const q = GATE.planGateFrame(true, '135_half', 1600, 1065, NEUTRAL());
  const qx = GATE.gatePixelRect(q.rect, 1600, 1065);
  assert.equal(engineAccepts(qx.w, qx.h, '135_half'), true);
});
ok('16bit 其它画幅（645 / 6x6 / XPAN）同样过闸', () => {
  for (const f of ['120_645', '120_6x6', '135_xpan']) {
    const p = GATE.planGateFrame(true, f, 3474, 2314, NEUTRAL());
    const px = GATE.gatePixelRect(p.rect, 3474, 2314);
    assert.equal(engineAccepts(px.w, px.h, f), true, f);
  }
});

console.log('gateFrame: 原本成功的路径不变');
ok('边框关：off，几何原样（含用户裁切）', () => {
  const g = geo({ quarterTurns: 1, crop: { x: 0.1, y: 0.2, w: 0.5, h: 0.6 } });
  const p = GATE.planGateFrame(false, '120_645', 1600, 1067, g);
  assert.equal(p.kind, 'off');
  assert.equal(p.session, g);
  assert.equal(p.key, '');
});
ok('135 全画幅配 3:2 源图：engine，不换图，裁切仍交给引擎（中性 / 旋转 / 自由裁切都一样）', () => {
  for (const g of [NEUTRAL(), geo({ quarterTurns: 1 }), geo({ flipH: true }),
    geo({ crop: { x: 0.35735, y: 0, w: 0.64265, h: 0.57731 } })]) {
    for (const [w, h] of [[1600, 1067], [3474, 2314], [1067, 1600]]) {
      const p = GATE.planGateFrame(true, '135', w, h, g);
      assert.equal(p.kind, 'engine');
      assert.equal(p.session, g);
      assert.equal(p.key, '');
    }
  }
});
ok('8bit 中性几何配别的画幅：centered=true，比例与旧 prepareBorderFrame 单窗分支同值', () => {
  // 旧代码：aspect = gateAspect(prepared.w, prepared.h, frameRatioFor(format)) → cropPrepared(base, aspect)
  let n = 0;
  for (const f of ['135_half', '120_645', '120_6x6', '135_xpan', '120_6x7']) {
    for (const [w, h] of [[1600, 1067], [1067, 1600], [4000, 3000]]) {
      const old = GEO.gateAspect(w, h, FR.frameRatioFor(f));
      if (Math.abs(w / h / old - 1) <= 0.05) continue;
      const p = GATE.planGateFrame(true, f, w, h, NEUTRAL());
      assert.equal(p.kind, 'bake');
      assert.equal(p.centered, true);
      assert.equal(p.aspect, old);
      assert.ok(Math.abs(p.rect.x + p.rect.w / 2 - 0.5) < 1e-9);
      assert.ok(Math.abs(p.rect.y + p.rect.h / 2 - 0.5) < 1e-9);
      n++;
    }
  }
  assert.ok(n >= 12);
});
ok('与批量 planGateCrop 的判定对照：中性档逐项一致（none ↔ engine，prepared ↔ centered bake）', () => {
  for (const f of ['135', '135_half', '120_645', '120_6x6']) {
    for (const [w, h] of [[1600, 1067], [1067, 1600], [4000, 3000]]) {
      const b = GATE.planGateCrop(true, f, w, h, NEUTRAL(), false);
      const e = GATE.planGateFrame(true, f, w, h, NEUTRAL());
      assert.equal(b.kind === 'none', e.kind === 'engine', `${f} ${w}x${h}`);
      assert.equal(b.kind === 'prepared', e.kind === 'bake' && e.centered, `${f} ${w}x${h}`);
      if (e.kind === 'bake') assert.equal(b.aspect, e.aspect);
    }
  }
});
ok('指纹：同一取景同 key，换画幅 / 挪裁切换 key（决定要不要重开会话）', () => {
  const g = geo({ crop: { x: 0.35735, y: 0, w: 0.64265, h: 0.57731 } });
  const a = GATE.planGateFrame(true, '120_645', 1600, 1067, g);
  const b = GATE.planGateFrame(true, '120_645', 1600, 1067, geo({ crop: g.crop }));
  assert.equal(a.key, b.key);
  assert.notEqual(a.key, GATE.planGateFrame(true, '135_half', 1600, 1067, g).key);
  assert.notEqual(a.key, GATE.planGateFrame(true, '120_645', 1600, 1067,
    geo({ crop: { x: 0.2, y: 0, w: 0.64265, h: 0.57731 } })).key);
  // 只改翻转：居中框的源帧矩形不变 → 不必换图
  const c = GATE.planGateFrame(true, '120_645', 1600, 1067, geo({ flipH: true }));
  const d = GATE.planGateFrame(true, '120_645', 1600, 1067, geo({ flipH: true, flipV: true }));
  assert.equal(c.key, d.key);
});

console.log('gateFrame: 像素');
ok('gatePixelRect 夹在图内，cropRgba 按行拷出同一块', () => {
  assert.deepEqual(GATE.gatePixelRect({ x: 0.9, y: 0.9, w: 0.5, h: 0.5 }, 10, 10),
    { x: 9, y: 9, w: 1, h: 1 });
  const w = 4, h = 3;
  const src = new Uint8Array(w * h * 4);
  for (let i = 0; i < w * h; i++) src.set([i, i + 100, i + 200, 255], i * 4);
  const out = new Uint8Array(GATE.cropRgba(src.buffer, w, h, { x: 1, y: 1, w: 2, h: 2 }));
  assert.equal(out.length, 16);
  assert.deepEqual([out[0], out[4], out[8], out[12]], [5, 6, 9, 10]);
  assert.deepEqual([out[1], out[3]], [105, 255]);
});

console.log('gateFrame: 接线（读 EditorVM / native 源码）');
const PBF = between(VM, 'private async prepareBorderFrame(): Promise<boolean> {',
  '\n  /** 片门取景状态归零');
ok('A/C prepareBorderFrame：单窗分支走 planGateFrame，不再「非恒等放手」也不再改写用户几何', () => {
  assert.match(PBF, /planGateFrame\(this\.frame\.overscan_active, format, base\.width, base\.height,\s+this\.geometry\)/);
  assert.equal(/if \(!isNeutralGeometry\(this\.geometry\)\) return false;/.test(PBF), false);
  // 旧 16bit 分支把片门裁切写进 this.geometry（真机：关边框后成片仍是 4:3 1421x1065）
  assert.equal(/setGeometryDraft\(/.test(PBF), false);
  assert.equal(/this\.geometry = /.test(PBF), false);
  assert.equal(/native gate crop/.test(PBF), false);
});
ok('C 16bit 保持 16bit：共用 nativeToken + nativeCrop，开会话把矩形交给 native', () => {
  assert.match(PBF, /if \(base\.nativeToken\.length > 0\) \{[\s\S]*?gatePreparedRect\(base, plan\.rect, this\.logPath\)/);
  const nat = between(PAIR, 'export function gatePreparedRect(base: PreparedImage, rect: CropRect,', '\n}\n');
  assert.match(nat, /nativeToken: base\.nativeToken,/);
  assert.match(nat, /cut\.nativeCrop = `\$\{px\.x\},\$\{px\.y\},\$\{px\.w\},\$\{px\.h\}`;/);
  assert.match(nat, /bits: base\.bits,/);
  // 16bit 分支在 12 MP 预算缩小（会过 8bit PixelMap）之前就返回
  assert.ok(nat.indexOf('cut.nativeCrop') < nat.indexOf('fitPixelBudgetForBorder('));
  const open = between(VM, 'private async openNegative(job: number)', 'private async syncParams(job: number)');
  assert.match(open, /openSessionLinear\(prepared\.nativeToken, this\.logPath, this\.params\(LIVE_EDGE\),\s+prepared\.nativeCrop \?\? ''\)/);
  // native：第 4 参解析 + float 行拷贝，裁后的尺寸进 spk_image
  const n = between(NAPI, 'napi_value OpenSessionLinear(napi_env env, napi_callback_info info) {', '\n}\n');
  assert.match(n, /latent_linear::crop_rect\(slot\.rgb, slot\.width, slot\.height, cx, cy, cw, ch,/);
  assert.match(n, /spk_image image\{pixels, open_w, open_h, 3\};/);
});
ok('取景烘进图之后发给引擎的裁切是满幅：全量同步 / delta / committed 基线 / 对比图都读 sessionGeometry()', () => {
  const sg = between(VM, 'private sessionGeometry(): GeometryParams {', '\n  }\n');
  assert.match(sg, /if \(!this\.gateBaked\) return this\.geometry;/);
  assert.match(sg, /crop: \{ x: 0, y: 0, w: 1, h: 1 \}/);
  assert.match(between(VM, 'private geometryJsonForSession(): string {', '\n  }\n'),
    /geometryJson\(this\.sessionGeometry\(\)\)/);
  assert.ok(VM.includes('geometryDelta(this.sessionGeometry(), this.committedGeometry)'));
  assert.equal(VM.includes('this.committedGeometry = this.geometry;'), false);
  assert.ok(VM.split('this.committedGeometry = this.sessionGeometry();').length - 1 >= 5);
  assert.ok(VM.includes('sameGeometry(this.sessionGeometry(), this.committedGeometry)'));
  assert.match(VM, /private geoSourceKeyOf\(\): string \{\s*return this\.geoPreview\.geoSourceKeyOf\(\);/);
  assert.match(VM, /private async buildGeoSource\(\): Promise<void> \{\s*await this\.geoPreview\.buildGeoSource\(\);/);
  const key = between(GEO_WORKER, '  geoSourceKeyOf(): string {', '\n  }\n');
  assert.match(key, /clampGeometry\(this\.host\.getSessionGeometry\(\)\)/);
  const build = between(GEO_WORKER, 'const builtKey = this.geoSourceKeyOf();', 'this.geoSourceBusy = false;');
  assert.match(build, /const geom = clampGeometry\(this\.host\.getSessionGeometry\(\)\);/);
  assert.equal(/clampGeometry\(this\.geometry\)/.test(build), false);
});
ok('写项目 / 撤销快照仍是用户几何（不被片门取景改写）', () => {
  assert.ok(VM.includes('geometry: clampGeometry(this.geometry),'));     // recipe
  assert.match(between(VM, 'private clearGateFrame(): void {', '\n  }\n'), /this\.gateBaked = false;/);
});
ok('所有入口都先 prepareBorderFrame：开项目 / 换照片 / 边框提交 / 几何提交 / 撤销重做重置 / 套配方', () => {
  const boot = between(VM, '  async boot(', 'this.restoreHistory();');
  const a = boot.indexOf('await this.prepareBorderFrame();');
  const b = boot.indexOf('await this.rebuildShoot(bootJob);');
  assert.ok(a > 0 && b > a, 'boot：先取景后开会话（项目存盘就带边框时，打开即走这条路）');
  const r = boot.indexOf('this.applyRecipe(session.recipe)');
  assert.ok(r > 0 && r < a, 'boot：先读配方（边框 / 几何）再取景');
  const geo = between(VM, 'private async runGeometryCommit(): Promise<void> {', '\n  }\n\n');
  assert.ok(geo.indexOf('await this.prepareBorderFrame();') > 0 &&
    geo.indexOf('await this.prepareBorderFrame();') < geo.indexOf('await this.pushShootCommit();'));
  assert.match(geo, /if \(reframed\) \{[\s\S]*?await this\.rebuildShoot\(\);/);
  const fr = between(VM, 'private async runFrameCommit(): Promise<void> {', '\n  }\n\n');
  assert.ok(fr.includes('await this.prepareBorderFrame();'));
  const snap = between(VM, 'this.geometry = parseGeometry(snap.geometry);', 'await this.rebuildShoot();');
  assert.ok(snap.includes('const reframed = await this.prepareBorderFrame();'));
  assert.ok(VM.split('await this.prepareBorderFrame()').length - 1 >= 6);
});
ok('换项目 / 换照片 / 进双帧时片门取景状态归零；取景进会话指纹', () => {
  assert.ok(VM.split('this.clearGateFrame();').length - 1 >= 4);
  assert.match(between(VM, 'private currentSignature(): string {', '\n  }\n'), /\|gate=\$\{this\.gateKey\}/);
});
ok('裁切页：提案乘在眼前这块取景上（appliedCrop），不是直接乘用户裁切', () => {
  // A2 透视起：取景 = effectiveCrop()（quad 的自动内接框）；烘片门时再映射回显示帧。
  const body = between(VM, '  appliedCrop(): CropRect {', '\n  }\n');
  assert.ok(body.includes('effectiveCrop(this.geometry)'));
  assert.match(body, /mapCropFromUnit\(this\.gateDisplay, effectiveCrop\(this\.sessionGeometry\(\)\)\)/);
  assert.ok(PAGE.includes('composeCrop(this.vm.appliedCrop(), this.pendingCrop)'));
});

console.log('gateFrame: BUG-D（批量同根）');
ok('D 复现前提：真机那组数（3474x2314 + 残留 4:3 裁切 + 135_half）旧判定给 engine，引擎必拒', () => {
  // 旧版本写进项目的片门裁切：w=0.888121 居中（真机 set_params geometry_crop_x=0.055939 w=0.888121）
  const dirty = geo({ crop: { x: 0.055939, y: 0, w: 0.888121, h: 1 } });
  const old = GATE.planGateCrop(true, '135_half', 3474, 2314, dirty, true);
  assert.equal(old.kind, 'engine');                 // batch: gate … kind=engine refit=false aspect=1.333
  assert.equal(engineAccepts(3474, 2314, '135_half'), false);
  const p = GATE.planGateFrame(true, '135_half', 3474, 2314, dirty);
  assert.equal(p.kind, 'bake');
  assert.equal(p.refit, false);                     // 4:3 裁切本身就是片门形状，原样烘
  const px = GATE.gatePixelRect(p.rect, 3474, 2314);
  assert.deepEqual([px.x, px.y, px.w, px.h], [194, 0, 3085, 2314]);
  assert.equal(engineAccepts(px.w, px.h, '135_half'), true);
  assert.deepEqual(p.session.crop, { x: 0, y: 0, w: 1, h: 1 });
  assert.deepEqual(dirty.crop, { x: 0.055939, y: 0, w: 0.888121, h: 1 });
});
ok('D 批量接线：bake 档走 planGateFrame + gatePreparedRect，nativeCrop 进 openSessionLinear；其余档原判定不动', () => {
  const one = between(BATCH, 'private async runOne(', 'private emit(');
  assert.match(one, /const gate = planGateFrame\(frame\.overscan_active, frame\.overscan_format,\s+prepared\.width, prepared\.height, geometry\);/);
  assert.match(one, /gate\.centered && !native\s+\? await cropPreparedToAspect\(prepared, gate\.aspect, this\.logPath\)\s+: gatePreparedRect\(prepared, gate\.rect, this\.logPath\);/);
  assert.match(one, /geometry = gate\.session;/);
  assert.match(one, /openSessionLinear\(prepared\.nativeToken, this\.logPath, params,\s+prepared\.nativeCrop \?\? ''\)/);
  assert.ok(one.includes('planGateCrop(frame.overscan_active, frame.overscan_format,'));
  assert.equal(/recipe\.geometry\s*=[^=]/.test(one), false);
  assert.equal(/recipe\.frame\s*=[^=]/.test(one), false);
  // 烘过的那份进 item.prepared：finally 里按它释放（与源共用 token，只释放一次）
  assert.ok(one.indexOf('prepared = baked;') < one.indexOf('item.prepared = prepared;'));
});
ok('D 原本成功的批量路径：判定输出不变（8bit 中性仍是居中预裁同一比例；源图合片门仍走 planGateCrop）', () => {
  for (const f of ['135_half', '120_645', '120_6x6']) {
    for (const [w, h] of [[6000, 4000], [3000, 4000], [4000, 3000]]) {
      const b = GATE.planGateCrop(true, f, w, h, NEUTRAL(), false);
      const e = GATE.planGateFrame(true, f, w, h, NEUTRAL());
      if (b.kind === 'prepared') {
        assert.equal(e.kind === 'bake' && e.centered, true);
        assert.equal(e.aspect, b.aspect);
      } else {
        assert.notEqual(e.kind, 'bake');             // → 落回 planGateCrop，逐字原逻辑
      }
    }
  }
  assert.notEqual(GATE.planGateFrame(false, '135_half', 4000, 3000, NEUTRAL()).kind, 'bake');
  assert.notEqual(GATE.planGateFrame(true, '135', 6000, 4000,
    geo({ crop: { x: 0.1, y: 0.2, w: 0.5, h: 0.4 } })).kind, 'bake');
});

console.log('gateFrame: BUG-B（失败提示）');
const RAW_A = "render: overscan: a 1600 x 1067 frame is not the 120_645 gate's shape (56 x 41.5); " +
  "crop the picture to the gate first";
ok('B 写入走 friendlyError：真机那句英文原话 → 中文，不含引擎原文', () => {
  const say = ERR.friendlyError(RAW_A);
  assert.equal(say, '重建失败 · 画幅比例不匹配');
  assert.equal(/overscan|gate|frame is not/.test(say), false);
  const fail = between(VM, '  private fail(stage: string, message: string, logPath: string): void {', '\n  }\n');
  assert.match(fail, /this\.failNotice = friendlyError\(message\);\s+this\.notice = this\.failNotice;/);
  assert.equal(/this\.notice = message;/.test(VM), false);
  assert.match(fail, /LogService\.append\(logPath, stage, `FAILED \$\{message\}`\);/);   // 原话仍进日志
});
ok('B noticeAfterSuccess：只清失败提示这一种来源', () => {
  const f = ERR.friendlyError(RAW_A);
  assert.equal(RL.noticeAfterSuccess(f, f), '');
  assert.equal(RL.noticeAfterSuccess('16bit 源暂不支持双帧，已按单格导出', f), '16bit 源暂不支持双帧，已按单格导出');
  assert.equal(RL.noticeAfterSuccess('已测 9.3 档', ''), '已测 9.3 档');
  assert.equal(RL.noticeAfterSuccess('', ''), '');
});
ok('B 清除点：渲染成功 / 换项目（beginOpen）/ 离开编辑器（closeSession）', () => {
  const end = between(VM, '  endRender(reason: RenderEndReason): void {', '\n  }\n');
  assert.match(end, /if \(reason === 'full'\) this\.clearFailNotice\(\);/);
  // 换项目的复位块在 beginOpen()（VM 是单例，每次打开项目都先走它）
  const begin = between(VM, '  beginOpen(id: string, logPath: string): number {', '  async boot(');
  assert.ok(begin.includes('this.clearFailNotice();'));
  assert.ok(begin.includes('this.clearGateFrame();'));
  const close = between(VM, '  async closeSession(): Promise<void> {', '\n  }\n\n');
  assert.ok(close.includes('this.clearFailNotice();'));
  const clr = between(VM, '  private clearFailNotice(): void {', '\n  }\n');
  assert.match(clr, /this\.notice = noticeAfterSuccess\(this\.notice, this\.failNotice\);/);
  assert.match(clr, /this\.lastFailKey = '';/);
});

console.log('gateFrame: 重置后「参数已改」不消失（obs-2）');
ok('pendingShoot 的两个输入都被追踪：shoot 与 committedShoot 都是 @Trace', () => {
  assert.match(VM, /\n  @Trace shoot: ShootParams = defaultShoot\(\);/);
  assert.match(VM, /\n  @Trace private committedShoot: ShootParams = defaultShoot\(\);/);
  const get = between(VM, '  get pendingShoot(): boolean {', '\n  }\n');
  assert.match(get, /return !sameShoot\(this\.shoot, this\.committedShoot\);/);
  // 回写都是整份换引用（触发一次重算），没有逐键写
  assert.equal(/this\.committedShoot\.[a-zA-Z_]+\s*=[^=]/.test(VM), false);
  assert.ok(VM.split('this.committedShoot = ').length - 1 >= 3);
});
ok('其它由 committed* 派生、被页面读的 getter 只有 pendingShoot 一个（pendingMark 读的是 @Trace 的 dirty / renderState）', () => {
  const getters = [...VM.matchAll(/\n  get ([a-zA-Z]+)\(\): [a-zA-Z]+ \{\n([\s\S]*?)\n  \}\n/g)]
    .filter((m) => /this\.committed[A-Z]/.test(m[2])).map((m) => m[1]);
  assert.deepEqual(getters, ['pendingShoot']);
  assert.match(VM, /\n  @Trace dirty: boolean = false;/);
  assert.match(VM, /\n  @Trace renderState: RenderState = 'idle';/);
  // 页面里那两处「先读 pendingShoot 就 return」的写法还在：修的是追踪，不是顺序
  assert.ok(PAGE.split("if (this.vm.pendingShoot) return '参数已改 · 松手后重建负片';").length - 1 >= 3);
});

console.log('gateFrame: 项 6（开边框时裁切层落在画面区）');
ok('6 边框关（pictureRect=null）：裁切层 = 整框，逐位不变', () => {
  assert.deepEqual(SPLIT.cropLayerBox(328, 218, null), { x: 0, y: 0, w: 328, h: 218 });
  assert.deepEqual(SPLIT.cropLayerBox(0, 0, null), { x: 0, y: 0, w: 0, h: 0 });
});
ok('6 边框开：裁切层 = 画面区（与对比视图 placePicture 同一矩形）', () => {
  const pr = { cx: 0.5, cy: 0.52, w: 0.8, h: 0.7, angle: 0 };
  const box = SPLIT.cropLayerBox(400, 300, pr);
  const pic = SPLIT.placePicture({ x: 0, y: 0, w: 400, h: 300 }, pr);
  assert.ok(Math.abs(box.x - 40) < 1e-9 && Math.abs(box.y - 51) < 1e-9);
  assert.ok(Math.abs(box.w - 320) < 1e-9 && Math.abs(box.h - 210) < 1e-9);
  assert.deepEqual([box.x, box.y, box.w, box.h], [pic.x, pic.y, pic.w, pic.h]);
});
ok('6 归一化 crop 相对画面：框的屏幕位置 ↔ crop 往返一致，满幅框正好贴画面四边', () => {
  const box = SPLIT.cropLayerBox(400, 300, { cx: 0.5, cy: 0.52, w: 0.8, h: 0.7, angle: 0 });
  // 屏幕 → crop：画面区内 (120,93)-(280,198) 这一块
  const crop = { x: (120 - box.x) / box.w, y: (93 - box.y) / box.h, w: 160 / box.w, h: 105 / box.h };
  assert.ok(Math.abs(crop.x - 0.25) < 1e-9 && Math.abs(crop.y - 0.2) < 1e-9);
  assert.ok(Math.abs(crop.w - 0.5) < 1e-9 && Math.abs(crop.h - 0.5) < 1e-9);
  // crop → 屏幕（CropOverlay 画框用的式子：ox + crop.x * w）
  assert.ok(Math.abs(box.x + crop.x * box.w - 120) < 1e-9);
  assert.ok(Math.abs(box.y + (crop.y + crop.h) * box.h - 198) < 1e-9);
  // 命中：按下点换到画面坐标系后，画面左上角 (40,51) 命中 TL，片基角 (0,0) 不命中任何手柄
  const full = { x: 0, y: 0, w: 1, h: 1 };
  assert.equal(GEO.cropHitMode(40 - box.x, 51 - box.y, full, box.w, box.h), GEO.CROP_DRAG_TL);
  assert.equal(GEO.cropHitMode(360 - box.x, 261 - box.y, full, box.w, box.h), GEO.CROP_DRAG_BR);
  assert.equal(GEO.cropHitMode(0 - box.x, 0 - box.y, full, box.w, box.h), GEO.CROP_DRAG_NONE);
  // 拖动位移按画面宽归一：右下角向左上拖 (−32,−21)vp = 画面的 10%
  const next = GEO.applyCropDrag(full, GEO.CROP_DRAG_BR, -32 / box.w, -21 / box.h, box.w, box.h, 0);
  assert.ok(Math.abs(next.w - 0.9) < 1e-9 && Math.abs(next.h - 0.9) < 1e-9);
  // 手柄命中半径 30vp ⇒ 热区直径 60vp ≥ 44vp（项目约定 §1.2），本轮未改
  assert.ok(GEO.CROP_HIT_VP * 2 >= 44);
});
ok('6 兜底：画面区出框夹回框内；小到不可用 / 框未量出时退回整框', () => {
  const out = SPLIT.cropLayerBox(400, 300, { cx: 0.5, cy: 0.5, w: 1.02, h: 1.01, angle: 0.4 });
  assert.deepEqual(out, { x: 0, y: 0, w: 400, h: 300 });
  assert.deepEqual(SPLIT.cropLayerBox(400, 300, { cx: 0.5, cy: 0.5, w: 0.05, h: 0.05, angle: 0 }),
    { x: 0, y: 0, w: 400, h: 300 });
  assert.deepEqual(SPLIT.cropLayerBox(0, 300, { cx: 0.5, cy: 0.5, w: 0.8, h: 0.7, angle: 0 }),
    { x: 0, y: 0, w: 0, h: 300 });
});
ok('6 接线：S2Editor 裁切层 / 比例卡都用 cropRectValue()；CropOverlay 全部坐标带 rect 偏移', () => {
  assert.match(PAGE, /CropOverlay\(\{\s+rect: this\.cropRectValue\(\),/);
  const fn = between(PAGE, 'private cropRectValue(): ImageRect {', '\n  }\n');
  assert.match(fn, /if \(this\.vm\.pictureRect === null\) return full;/);
  assert.match(fn, /cropLayerBox\(full\.right, full\.bottom, this\.vm\.pictureRect\)/);
  // imageRectValue() 只剩定义 + cropRectValue() 里那一次
  assert.equal(PAGE.split('this.imageRectValue()').length - 1, 1);
  assert.equal(PAGE.split('this.cropRectValue()').length - 1, 5);
  // 应用时仍与「已生效的取景」合成（bake 档 = 片门取景）：与 A/C 的设计同一套语义
  assert.match(PAGE, /composeCrop\(this\.vm\.appliedCrop\(\), this\.pendingCrop\)/);
  const build = between(OVERLAY, 'export struct CropOverlay {', '.hitTestBehavior(HitTestMode.Transparent)');
  const body = build.slice(build.indexOf('  build() {'));
  const xs = body.split('\n').filter((l) => /^\s+x: /.test(l) || /\{ x: /.test(l));
  assert.ok(xs.length >= 13);
  // 裁切分支写 this.ox()；透视分支走 kx()/ky()（内部同样先加 this.ox()/this.oy()，见 CropOverlay 注释）。
  for (const l of xs) assert.ok(l.includes('this.ox()') || l.includes('this.kx('), l);
  const ys = body.split('\n').filter((l) => /^\s+y: /.test(l));
  for (const l of ys) assert.ok(l.includes('this.oy()') || l.includes('this.ky('), l);
  assert.match(OVERLAY, /this\.downX = Number\(t\.x\) - this\.ox\(\);\n\s+this\.downY = Number\(t\.y\) - this\.oy\(\);/);
  assert.match(OVERLAY, /private ox\(\): number \{\n    return this\.rect\.left;/);
});

console.log(`gateFrame: ${pass} passed`);
