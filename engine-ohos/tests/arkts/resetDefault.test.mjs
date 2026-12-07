// v0.55.0「重置 = 回默认值」+ 审计 E–M：默认态纯函数、裁切重投影、背印字形归一，以及 VM / 页面接线。
// 跑法：bash engine-ohos/tests/arkts/run.sh（依赖前面几组已经生成的 .build/*.ts）。
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '..', '..', '..');
const ETS = join(ROOT, 'app/entry/src/main/ets');
const read = (rel) => readFileSync(join(ETS, rel), 'utf8').replace(/\r\n/g, '\n');

const D = await import('./.build/editorDefaults.ts');
const MAT = await import('./.build/materials.ts');
const P = await import('./.build/printParams.ts');
const SH = await import('./.build/shootParams.ts');
const F = await import('./.build/frameParams.ts');
const G = await import('./.build/gradeParams.ts');
const GEO = await import('./.build/geometryParams.ts');
const L = await import('./.build/localAdjust.ts');

let passed = 0;
function ok(name, fn) {
  fn();
  passed++;
  console.log(`  ok  ${name}`);
}
/** 去掉注释后再查接线：AGENTS §6.4 的教训是「匹配到了注释里的同名词」。 */
function code(src) {
  return src.replace(/\/\*[\s\S]*?\*\//g, '').replace(/^\s*\/\/.*$/gm, '');
}
function between(src, from, to) {
  const a = src.indexOf(from);
  assert.notEqual(a, -1, `找不到起点 ${from}`);
  const b = src.indexOf(to, a + from.length);
  assert.notEqual(b, -1, `找不到终点 ${to}`);
  return src.slice(a, b);
}

const VM = code(read('viewmodels/EditorVM.ets'));
const GEO_WORKER = code(read('viewmodels/editorGeoPreviewWorker.ets'));
const HIST = code(read('viewmodels/editorHistoryStore.ets'));
const S2 = code(read('pages/S2Editor.ets'));
const S1 = code(read('pages/S1Home.ets'));
const PIPE = code(read('services/importPipeline.ets'));

// ---------- A：默认态 ----------
ok('A 默认态 = 无胶片 + 其默认相纸 + 印相中性 + 该胶片前期默认', () => {
  const d = D.defaultEditState();
  const none = MAT.findFilm(MAT.NONE_FILM_ID);
  assert.notEqual(none, null);
  assert.equal(d.filmId, MAT.NONE_FILM_ID);
  assert.equal(d.paperId, MAT.defaultPaperFor(none).id);
  assert.deepEqual(d.print, P.NEUTRAL_PRINT);
  assert.deepEqual(d.shoot, SH.shootDefaultsFor(none));
});
ok('A 默认态其余各层全中性，曲线为默认宽容度曲线，中性滤镜不是手调', () => {
  const d = D.defaultEditState();
  assert.deepEqual(d.frame, F.NEUTRAL_FRAME);
  assert.equal(d.frame.overscan_active, false);
  assert.deepEqual(d.grade, G.NEUTRAL_GRADE);
  assert.deepEqual(d.lgg, G.neutralLgg());
  assert.deepEqual(d.curves, G.neutralCurves());
  assert.deepEqual(d.hsl, G.neutralHsl());
  assert.deepEqual(d.geometry, GEO.NEUTRAL_GEOMETRY);
  assert.equal(GEO.isNeutralGeometry(d.geometry), true);
  assert.deepEqual(d.localAdjust, L.NEUTRAL_LOCAL_ADJUST);
  assert.equal(d.latitudeCurve, D.LATITUDE_DEFAULT_CURVE_DELTA);
  assert.equal(d.neutralManual, false);
});
ok('A 新建项目与重置同源：materialDefaultsFor(无) 就是默认态的材料四项', () => {
  const m = D.materialDefaultsFor(D.defaultEditFilm());
  const d = D.defaultEditState();
  assert.deepEqual([m.filmId, m.paperId, m.print, m.shoot], [d.filmId, d.paperId, d.print, d.shoot]);
  for (const film of MAT.openFilms()) {
    const x = D.materialDefaultsFor(film);
    assert.equal(x.filmId, film.id);
    assert.equal(x.paperId, MAT.defaultPaperFor(film).id);
    assert.deepEqual(x.shoot, SH.shootDefaultsFor(film));
  }
});
ok('A S1Home.createFrom() 用 materialDefaultsFor，不再手写四项', () => {
  assert.match(S1, /return createProjectFromPrepared\(context, this\.store\(\), prepared, film,/);
  assert.match(PIPE, /const defaults: MaterialDefaults = materialDefaultsFor\(film\);/);
  assert.match(PIPE, /filmId: defaults\.filmId,\s+paperId: defaults\.paperId,\s+print: defaults\.print,\s+shoot: defaults\.shoot,/);
  assert.equal(/paperId: defaultPaperFor\(film\)\.id/.test(S1), false);
  assert.equal(/paperId: defaultPaperFor\(film\)\.id/.test(PIPE), false);
});
ok('A VM：initialSnapshot / resetToInitial 已删除，重置走 defaultEditState + 可撤销的 shoot 层', () => {
  assert.equal(/initialSnapshot/.test(VM), false, 'initialSnapshot 残留');
  assert.equal(/resetToInitial|canResetInitial/.test(VM), false);
  const body = between(VM, 'async resetToDefault(): Promise<boolean> {', '\n  }\n');
  assert.match(body, /await this\.flushPendingEdits\(\);/);
  assert.match(body, /if \(sameSnapshot\(before, target\)\) \{[\s\S]*?return false;/, '已是默认态必须早退');
  assert.match(body, /this\.pushHistory\(\{ snapshot: before, layer: 'shoot', label: '重置' \}\);/);
  assert.match(body, /await this\.applySnapshot\(target, 'shoot'\);/);
  assert.ok(body.indexOf('return false;') < body.indexOf('this.pushHistory('), '早退必须在压历史之前');
  assert.match(VM, /private defaultSnapshot\(\): Snapshot \{\s*return this\.history\.defaultSnapshot\(\);/);
  const snap = between(HIST, '  defaultSnapshot(): Snapshot {', '\n  }\n');
  assert.match(snap, /const d = defaultEditState\(\);/);
  assert.match(snap, /print: engineBaselinePrint\(this\.host\.getCNeutral\(\), this\.host\.getMNeutral\(\), this\.host\.getYNeutral\(\)\)/, '中性滤镜不写死');
  assert.equal(/sourceExif|sourceUri|sourceWidth/.test(snap), false, '源图信息不进快照');
});
ok('A 重置后引擎重查中性滤镜表：neutralRedigest 强制带 print_stock 且阻止跳过重建', () => {
  const sync = between(VM, 'const sentCurve = this.latitudeCurve;', "if (delta === '{}') {");
  assert.match(sync, /forcePrintStock: this\.neutralRedigest \? this\.selectedPaperId : ''/);
  assert.match(sync, /this\.neutralRedigest = false;/);
  const skip = between(VM, 'private canSkipRebuild(): boolean {', '\n  }\n');
  assert.match(skip, /!this\.neutralRedigest/);
  assert.match(skip, /this\.latitudeCurve === this\.committedLatitudeCurve/);
});

// ---------- B：文案 ----------
ok('B 页面文案与入口换成新语义', () => {
  assert.equal(/重置到初始状态|已恢复到初始状态|onResetToInitial|canResetInitial/.test(S2), false);
  assert.match(S2, /kind === 'reset' \? '重置全部参数'/);
  assert.match(S2, /if \(kind === 'reset'\) return this\.vm\.canReset\(\);/);
  assert.match(S2, /message: '已重置为默认'/);
  const guide = read('model/editorGuide.ets');
  assert.match(guide, /new GuideEntry\(\s+'重置',/);
});

// ---------- C：快照字段 ----------
ok('C latitudeCurveOr / isLatitudeCurve：老数据缺项或损坏一律落默认，不抛', () => {
  for (const bad of [undefined, null, '', '{', 'abc', '{}', '{"scene_latitude_norm":"power"}', 42, {}]) {
    assert.equal(D.isLatitudeCurve(bad), false, `应判非法：${String(bad)}`);
    assert.equal(D.latitudeCurveOr(bad), D.LATITUDE_DEFAULT_CURVE_DELTA);
  }
  assert.equal(D.isLatitudeCurve(D.LATITUDE_DEFAULT_CURVE_DELTA), true);
  const custom = '{"scene_latitude_norm":"power","scene_latitude_highlight_knee":1.5,' +
    '"scene_latitude_shadow_knee":-1.2,"scene_latitude_max_lift":3}';
  assert.equal(D.latitudeCurveOr(custom), custom);
  const o = JSON.parse(D.LATITUDE_DEFAULT_CURVE_DELTA);
  assert.deepEqual(Object.keys(o).sort(), ['scene_latitude_highlight_knee', 'scene_latitude_max_lift',
    'scene_latitude_norm', 'scene_latitude_shadow_knee']);
});
ok('C Snapshot 带 latitudeCurve / neutralManual，取 / 还 / 比 / 历史补缺四处都接了', () => {
  assert.match(VM, /from '\.\/editorHistoryStore'/);
  assert.match(VM, /export type \{[^}]*\bSnapshot\b[^}]*\};/);
  const iface = between(HIST, 'export interface Snapshot {', '\n}\n');
  assert.match(iface, /latitudeCurve: string;/);
  assert.match(iface, /neutralManual: boolean;/);
  const take = between(VM, 'private stateSnapshot(): Snapshot {', '\n  }\n');
  assert.match(take, /latitudeCurve: /);
  assert.match(take, /neutralManual: /);
  const apply = between(VM, 'private async applySnapshot(', 'private gradeCommitted(): boolean {');
  assert.match(apply, /const nextCurve = latitudeCurveOr\(snap\.latitudeCurve\);/);
  assert.match(apply, /this\.latitudeCurvePending = curveChanged \? nextCurve : '';/, '增量路径要把曲线带进引擎');
  assert.match(apply, /this\.neutralManual = snap\.neutralManual === true;/);
  assert.match(apply, /\|\| reframed \|\| curveChanged;/, '曲线变了必须进引擎');
  const same = between(HIST, 'export function sameSnapshot(', '\n}\n');
  assert.match(same, /latitudeCurveOr\(a\.latitudeCurve\) === latitudeCurveOr\(b\.latitudeCurve\)/);
  assert.match(same, /\(a\.neutralManual === true\) === \(b\.neutralManual === true\)/);
  assert.match(VM, /private restoreHistory\(\): void \{\s*this\.history\.restore\(\);/);
  const san = between(HIST, 'private sanitizeHistory(', '\n  }\n');
  assert.match(san, /latitudeCurve/);
  assert.match(san, /neutralManual/);
});

// ---------- D：对比基准 ----------
ok('D 对比基准从 prepared 出发，换图即失效', () => {
  assert.match(VM, /private geoSourceKeyOf\(\): string \{\s*return this\.geoPreview\.geoSourceKeyOf\(\);/);
  assert.match(VM, /private async buildGeoSource\(\): Promise<void> \{\s*await this\.geoPreview\.buildGeoSource\(\);/);
  const key = between(GEO_WORKER, 'geoSourceKeyOf(): string {', '\n  }\n');
  assert.equal(/uncroppedPrepared/.test(key), false);
  assert.match(key, /const src = this\.host\.getPrepared\(\);/);
  assert.match(key, /`p\$\{this\.host\.getPreparedGen\(\)\}\|/);
  const build = between(GEO_WORKER, 'const builtKey = this.geoSourceKeyOf();', 'this.geoSourceBusy = false;');
  assert.equal(/uncroppedPrepared/.test(build), false);
  assert.match(build, /const src = this\.host\.getPrepared\(\);/);
  assert.match(build, /this\.geoSourceKey = builtKey;/);
  const adopt = between(VM, 'private adoptPrepared(prepared: PreparedImage): void {', '\n  }\n');
  assert.match(adopt, /this\.preparedGen\+\+;/);
  assert.match(adopt, /this\.geoPreview\.clearKey\(\);/);
  const clearKey = between(GEO_WORKER, 'clearKey(): void {', '\n  }\n');
  assert.match(clearKey, /this\.geoSourceKey = '';/);
});

// ---------- E / F：调色基线 ----------
ok('E 跳过重建的分支在调色不一致时补一次 regradeLive 并回写基线', () => {
  const skip = between(VM, 'if (ownerJob <= 0 && this.canSkipRebuild()) {', "this.endRender('full');\n      this.dirty = false;\n      return;");
  assert.match(skip, /if \(!this\.gradeCommitted\(\)\) \{/);
  assert.match(skip, /await this\.regradeLive\('skip-rebuild'\);/);
  assert.match(skip, /this\.syncCommittedGrade\(\);/);
  const gc = between(VM, 'private gradeCommitted(): boolean {', '\n  }\n');
  for (const k of ['sameGrade(this.grade, this.committedGrade)', 'sameLgg(this.lgg, this.committedLgg)',
    'sameCurves(this.curves, this.committedCurves)', 'sameHsl(this.hsl, this.committedHsl)']) {
    assert.ok(gc.includes(k), k);
  }
});
ok('F 撤销 grade 层成功后回写 committed 四组', () => {
  const apply = between(VM, "} else if (layer === 'grade') {", 'this.scheduleRecipeSave();');
  assert.match(apply, /const ok = await this\.regradeLive\('undo'\);\s+if \(ok\) this\.syncCommittedGrade\(\);/);
  const sync = between(VM, 'private syncCommittedGrade(): void {', '\n  }\n');
  for (const k of ['committedGrade = this.grade', 'committedLgg = this.lgg', 'committedCurves = this.curves',
    'committedHsl = this.hsl']) {
    assert.ok(sync.includes(k), k);
  }
});

// ---------- G：曲线桥是「求值后重采样」 ----------
ok('G（N2 已修）curveToArray 原样下发控制点，横向挪过的点不再被重采样抹平', () => {
  const c = G.neutralCurves();
  const moved = G.neutralCurves();
  // 把中间点从 (0.5, 0.5) 挪到 (0.4, 0.7)。
  moved.rgb = [0, 0, 0.25, 0.25, 0.4, 0.7, 0.75, 0.75, 1, 1];
  const a = G.curveToArray(moved);
  assert.equal(a.length, 40);
  assert.deepEqual(a.slice(0, 10), moved.rgb);
  // 下发的控制点还原出的线与界面画的线逐点相同（两端对拍见 curveParity.test.mjs 与宿主 C++ 测试）。
  let worst = 0;
  for (let i = 0; i <= 1000; i++) {
    const x = i / 1000;
    worst = Math.max(worst, Math.abs(G.evalCurve(a.slice(0, 10), x) - G.evalCurve(moved.rgb, x)));
  }
  assert.equal(worst, 0);
  assert.deepEqual(G.curveToArray(c).slice(0, 10), [0, 0, 0.25, 0.25, 0.5, 0.5, 0.75, 0.75, 1, 1]);
});

// ---------- H：翻转 / 重置朝向时裁的仍是源图同一块 ----------
ok('H recropFor：偏心裁切在翻转 / 旋转 / 回正前后指向同一块源图', () => {
  const crop = { x: 0.1, y: 0.2, w: 0.3, h: 0.4 };
  for (const turns of [0, 1, 2, 3]) {
    for (const fh of [false, true]) {
      for (const fv of [false, true]) {
        const g = { ...GEO.NEUTRAL_GEOMETRY, quarterTurns: turns, flipH: fh, flipV: fv, crop };
        const src = GEO.sourceCropFor(turns, crop, fh, fv);
        for (const t2 of [0, 1, 2, 3]) {
          for (const h2 of [false, true]) {
            for (const v2 of [false, true]) {
              const next = GEO.recropFor(g, t2, h2, v2);
              const back = GEO.sourceCropFor(t2, next, h2, v2);
              for (const k of ['x', 'y', 'w', 'h']) {
                assert.ok(Math.abs(back[k] - src[k]) < 1e-9, `${turns}${fh}${fv}->${t2}${h2}${v2} ${k}`);
              }
            }
          }
        }
      }
    }
  }
});
ok('H 水平翻转会把偏心框镜像到另一侧；居中 / 满幅是恒等', () => {
  const g = { ...GEO.NEUTRAL_GEOMETRY, crop: { x: 0.1, y: 0.2, w: 0.3, h: 0.4 } };
  const f = GEO.recropFor(g, 0, true, false);
  assert.ok(Math.abs(f.x - 0.6) < 1e-9 && Math.abs(f.y - 0.2) < 1e-9);
  const full = GEO.recropFor(GEO.NEUTRAL_GEOMETRY, 0, true, true);
  for (const k of ['x', 'y', 'w', 'h']) assert.ok(Math.abs(full[k] - GEO.NEUTRAL_GEOMETRY.crop[k]) < 1e-9);
  // 不改任何朝向 = 恒等
  const same = GEO.recropFor(g, g.quarterTurns, g.flipH, g.flipV);
  for (const k of ['x', 'y', 'w', 'h']) assert.ok(Math.abs(same[k] - g.crop[k]) < 1e-9);
  // 与既有的 recropForTurns 在「只转不翻」时一致
  const a = GEO.recropFor(g, 1, false, false);
  const b = GEO.recropForTurns(g, 1);
  for (const k of ['x', 'y', 'w', 'h']) assert.ok(Math.abs(a[k] - b[k]) < 1e-12);
});
ok('H 页面与 VM 的翻转 / 回正都走 recropFor', () => {
  const flip = between(S2, 'private composeFlip(horizontal: boolean): void {', '\n  }\n');
  assert.match(flip, /crop: recropFor\(g, g\.quarterTurns, flipH, flipV\),/);
  assert.match(S2, /crop: recropFor\(g, 0, false, false\),/);
  assert.equal((VM.match(/crop: recropFor\(this\.geometry, this\.geometry\.quarterTurns,/g) ?? []).length, 2);
});

// ---------- I / J / K / L / M ----------
ok('I applyPreset 在重建前先 prepareBorderFrame', () => {
  const body = between(VM, 'async applyPreset(', '\n  }\n');
  const a = body.indexOf('await this.prepareBorderFrame();');
  const b = body.indexOf('await this.rebuildShoot();');
  assert.ok(a > 0 && b > a, '顺序：prepareBorderFrame → rebuildShoot');
});
ok('J HSL 重置传的是带号本身', () => {
  assert.match(S2, /this\.vm\.resetHsl\(this\.knobIndex\(\)\);/);
  assert.equal(/resetHsl\(Math\.floor\(this\.knobIndex\(\) \/ 3\)\)/.test(S2), false);
});
ok('K 背印字形：led 与未知值归一到 lcd，引擎认识的三种原样', () => {
  const style = (v) => F.normalizeFrame({ ...F.NEUTRAL_FRAME, date_imprint_style: v }).date_imprint_style;
  assert.equal(style('led'), 'lcd');
  assert.equal(style('whatever'), 'lcd');
  assert.equal(style('lcd'), 'lcd');
  assert.equal(style('dots'), 'dots');
  assert.equal(style('data'), 'data');
});
ok('L sameSnapshot 比 LGG / 曲线 / HSL；冲刷与切后台覆盖边框 / 几何定时器；开关基线成功后才写', () => {
  const same = between(HIST, 'export function sameSnapshot(', '\n}\n');
  assert.match(same, /sameLgg\(parseLgg\(a\.lgg\), parseLgg\(b\.lgg\)\)/);
  assert.match(same, /sameCurves\(parseCurves\(a\.curves\), parseCurves\(b\.curves\)\)/);
  assert.match(same, /sameHsl\(parseHsl\(a\.hsl\), parseHsl\(b\.hsl\)\)/);
  const flush = between(VM, 'async flushPendingEdits(', '\n  }\n');
  assert.match(flush, /if \(framePending\) await this\.runFrameCommit\(\);/);
  assert.match(flush, /if \(geometryPending\) await this\.runGeometryCommit\(\);/);
  assert.match(VM, /if \(this\.geometryTimer >= 0\) \{ clearTimeout\(this\.geometryTimer\); this\.geometryTimer = -1; \}\s+this\.endRender\('cancelled'\);/);
  const fd = between(VM, 'private frameDeltaOrEmpty(', '\n  }\n');
  assert.equal(/this\.committedFrameOn = /.test(fd), false, 'frameDeltaOrEmpty 只算不写');
  assert.match(VM, /this\.committedFrame = this\.frame;\s+this\.committedFrameOn = frameOn;/);
});
ok('M EditorVM 开项目走 ensureResourcesAsync，await 之后查 dropStale', () => {
  assert.equal(/\bensureResources\(/.test(VM), false, '同步版不得再出现在 VM');
  assert.match(VM, /const resources = await ensureResourcesAsync\(context\);\s+if \(this\.dropStale\(bootJob\)\) return;/);
  assert.match(VM, /\} catch \(error\) \{\s+if \(this\.dropStale\(bootJob\)\) return;\s+this\.fail\('resource'/);
});

// ---------- N3：调色分项重置入口 ----------
ok('N3 lggGroupOfKnob：二级 chip 下标 → 组，按表读，越界夹住', () => {
  const want = ['lift', 'lift', 'lift', 'gamma', 'gamma', 'gamma', 'gain', 'gain', 'gain'];
  assert.equal(G.LGG_SPECS.length, 9);
  for (let i = 0; i < 9; i++) {
    assert.equal(G.lggGroupOfKnob(i), want[i], `knob ${i}`);
    assert.equal(G.lggGroupOfKnob(i), G.LGG_SPECS[i].group);
  }
  assert.equal(G.lggGroupOfKnob(-3), 'lift');
  assert.equal(G.lggGroupOfKnob(99), 'gain');
  assert.equal(G.lggGroupOfKnob(NaN), 'lift');
  assert.equal(G.lggGroupOfKnob(4.9), 'gamma');
});
ok('N3 四个分项的重置各只动自己那一块（纯函数层）', () => {
  let lgg = G.neutralLgg();
  lgg = G.withLgg ? G.withLgg(lgg, 'liftR', 10) : { ...lgg, liftR: 10 };
  lgg = G.withLgg ? G.withLgg(lgg, 'gainB', -7) : { ...lgg, gainB: -7 };
  const afterLift = G.resetLggGroup(lgg, G.lggGroupOfKnob(1));
  assert.equal(G.isNeutralLggGroup(afterLift, 'lift'), true);
  assert.equal(G.isNeutralLggGroup(afterLift, 'gain'), false, '别的组不动');
  let hsl = G.neutralHsl();
  hsl = G.withHslBand(hsl, 2, 'sat', 30);
  hsl = G.withHslBand(hsl, 5, 'hue', -12);
  const afterBand = G.resetHslBand(hsl, 2);
  assert.equal(G.isNeutralHslBand(afterBand, 2), true);
  assert.equal(G.isNeutralHslBand(afterBand, 5), false, '别的色带不动');
  let cur = G.neutralCurves();
  cur = G.withCurvePoint(cur, 'r', 2, 0.7, 0.5);
  cur = G.withCurvePoint(cur, 'rgb', 1, 0.1, 0.25);
  const afterCh = G.resetCurve(cur, 'r');
  assert.equal(G.isNeutralCurve(G.curveOf(afterCh, 'r')), true);
  assert.equal(G.isNeutralCurve(G.curveOf(afterCh, 'rgb')), false, '别的通道不动');
});
ok('N3 入口接回：调色一级行末尾渲染 resetChip，走 resetGradeScope，主题色 + 44vp 热区', () => {
  const row = between(S2, 'catCircleRow(labels: string[], icons: Resource[], kind: number', '.scrollable(ScrollDirection.Horizontal)');
  assert.match(row, /if \(kind === 0\) \{\s+this\.resetChip\(\)\s+\}/);
  assert.match(S2, /this\.catCircleRow\(GRADE_GROUP_LABELS, this\.gradeCatIcons\(\), 0,/, '调色页的 kind 就是 0');
  const chip = between(S2, '  resetChip() {', '\n  }\n');
  assert.match(chip, /this\.resetGradeScope\(\);/);
  assert.match(chip, /\.fontColor\(this\.gradeScopeChanged\(\) \? DARK\.textPrimary : DARK\.textSecondary\)/);
  assert.match(chip, /\.constraintSize\(\{ minWidth: 44 \}\)/);
  assert.match(chip, /\.responseRegion\(\{ x: 0, y: -8, width: '100%', height: 44 \}\)/);
  assert.equal(/#[0-9A-Fa-f]{6}|rgba\(/.test(chip), false, '不得有色值字面量');
  const scope = between(S2, 'private resetGradeScope(): void {', '\n  }\n');
  assert.match(scope, /if \(!this\.tapAllowed\('grade:reset'\)\) return;/);
  assert.match(scope, /this\.vm\.resetCurveChannel\(this\.curveChannel as CurveChannel\);/);
  assert.match(scope, /this\.vm\.resetLgg\(lggGroupOfKnob\(this\.knobIndex\(\)\)\);/);
  assert.match(scope, /this\.vm\.resetHsl\(this\.knobIndex\(\)\);/);
  assert.match(scope, /this\.vm\.setGradeDraft\(GRADE_SPECS\[i\]\.key as GradeKey, 0\);/);
  assert.equal(/hslDeck\(|lggDeck\(/.test(S2), false, '被单滑杆布局取代的两个面板已删');
});
ok('N3 VM：分项重置走 commitGrade → regradeLive，成功后回写四组基线并压一层 grade 历史', () => {
  for (const name of ['resetLgg(group: LggGroup): void {', 'resetCurveChannel(ch: CurveChannel): void {',
    'resetHsl(band: number): void {']) {
    const body = between(VM, name, '\n  }\n');
    assert.match(body, /if \(this\.gradePending === null\) this\.gradePending = this\.stateSnapshot\(\);/, name);
    assert.match(body, /this\.commitGrade\(\);/, name);
  }
  const run = between(VM, 'private async runGradeCommit(): Promise<void> {', '\n  }\n');
  assert.match(run, /const ok = await this\.regradeLive\('grade'\);/);
  for (const k of ['this.committedGrade = next;', 'this.committedLgg = nextLgg;', 'this.committedCurves = nextCurves;',
    'this.committedHsl = nextHsl;', "this.pushHistory({ snapshot: before, layer: 'grade', label: '调色' });"]) {
    assert.ok(run.includes(k), k);
  }
});

console.log(`resetDefault.test.mjs: ${passed} passed`);
