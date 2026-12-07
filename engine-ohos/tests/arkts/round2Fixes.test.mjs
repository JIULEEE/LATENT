// 做什么：v0.54.0 第二批审计修复 + 性能速赢的回归门禁。
// 覆盖：性能（-O3 / 日志缓冲 / memoryReport 异步）、导出（E1 会话重建 / E2 ICC / E3 批量写回时机）、
//       首页（H2 市场套用 / H3 不重复复制 / H4 多选上限 / H5 套完退出多选 / H1 边框设置）、
//       编辑器（F1 局部对比提交 / F2 无边框死循环 / F5 量程 / B2–B9 / B13–B14）、数据（A9 宽容度 / A10 位深）。
// 方法：纯函数直接测；接线读源码，盯 App 真实代码（项目约定 §4）。
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '../../..');
const ETS = join(ROOT, 'app/entry/src/main/ets');
// Windows 工作树是 CRLF（core.autocrlf=true）：跨行标记（'\n  }\n'）会失配、
// 误报「找不到」。读入即归一成 LF，断言逻辑不动。
const read = (rel) => readFileSync(join(ETS, rel), 'utf8').replace(/\r\n/g, '\n');
const FR = await import(pathToFileURL(join(HERE, '.build', 'frameParams.ts')).href);
const L = await import(pathToFileURL(join(HERE, '.build', 'localAdjust.ts')).href);
const VM = read('viewmodels/EditorVM.ets');
const ED = read('pages/S2Editor.ets');
const HOME = read('pages/S1Home.ets');
const MKT = read('pages/S7Market.ets');
const EXP = read('services/exportService.ets');
const EXP_JPEG_CODEC = read('services/export/jpegCodec.ets');
const EXP_COORD = read('viewmodels/editorExportCoordinator.ets');
const BATCH = read('services/batchExport.ets');
const PREV = read('services/presetPreviewService.ets');
const STORE = read('services/projectStore.ets');
const LOG = read('services/logService.ets');
const ENGINE = read('services/engineService.ets');
const ABILITY = read('entryability/EntryAbility.ets');
const LOGEXP = read('services/logExportService.ets');
const CMAKE = readFileSync(join(ROOT, 'app/entry/src/main/cpp/CMakeLists.txt'), 'utf8');

let pass = 0;
const fails = [];
function ok(name, fn) {
  try { fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { fails.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
}
const between = (src, a, b) => {
  const i = src.indexOf(a);
  assert.ok(i >= 0, `找不到 ${a}`);
  const j = src.indexOf(b, i + a.length);
  assert.ok(j > i, `找不到 ${b}`);
  return src.slice(i, j);
};
const code = (src) => src.split('\n').filter((l) => !/^\s*(\/\/|\*|\/\*)/.test(l)).join('\n');

console.log('\n性能速赢');
ok('P1 liblatent 与 libraw 在所有构建模式下 -O3（debug 包原来是 -O0）', () => {
  assert.ok(CMAKE.includes('target_compile_options(latent PRIVATE -O3)'));
  assert.ok(CMAKE.includes('target_compile_options(raw PRIVATE -O3)'));
  const cmakeCode = CMAKE.split(/\r?\n/).filter((l) => !/^\s*#/.test(l)).join(' ');
  assert.ok(!/ffast-math/.test(cmakeCode), '不得 -ffast-math（调色锚点逐字节）');
});
ok('P2 LogService 不再逐行 fsync，改为缓冲批量写', () => {
  assert.ok(!code(LOG).includes('fsyncSync'), 'append 路径仍有 fsync');
  assert.ok(LOG.includes('static flushAll(): void'));
  assert.ok(LOG.includes('FLUSH_LINES') && LOG.includes('FLUSH_MS'));
});
ok('P2 读日志前 / 进后台前先 flushAll', () => {
  assert.ok(LOGEXP.includes('LogService.flushAll();'), '导出日志前未写盘');
  assert.ok(between(ABILITY, 'onBackground(): void {', '\n  }').includes('LogService.flushAll();'));
});
ok('P3 编辑器每帧内存统计改 TaskPool，不再同步等 g_mu', () => {
  assert.ok(ENGINE.includes('export async function memoryReportAsync()'));
  const body = between(VM, 'private trackMemory(edge: number): void {', 'private recordMemory(');
  assert.ok(body.includes('memoryReportAsync()') && !/[^A-Za-z]memoryReport\(\)/.test(code(body)));
});

console.log('\n导出');
ok('E1 JPEG 导出前会话不在就先重建（12/24MP 导出后再导一张）', () => {
  assert.ok(VM.includes('this.exporter.exportJpeg(tier, gallery)'), 'EditorVM 未委托 exportJpeg');
  const body = between(EXP_COORD, '  async exportJpeg(', '      await this.host.flushPendingEdits();');
  assert.ok(body.includes('needsSessionRebuild(this.host.isSessionOpen(), this.host.getToken())'));
  assert.ok(body.includes('await this.host.rebuildShoot();'));
});
ok('E2 ICC 标签按输出色域（sRGB），不按输入色域', () => {
  assert.ok(EXP.includes('iccForExport'), 'exportService 门面须重导出 iccForExport');
  const body = between(EXP_JPEG_CODEC, 'function iccForExport(', '\n}\n');
  assert.ok(body.includes('profileForSpace(context, OUTPUT_COLOR_SPACE)'));
  assert.ok(!code(body).includes("AppStorage.get<string>('inputSpace')"));
});
ok('E3 批量：配方写回推迟到文件保存成功之后', () => {
  const one = between(BATCH, 'private async runOne(', 'private async ');
  assert.ok(!code(one).includes('.saveRecipe(id, recipe)'), 'runOne 里仍在渲染后立刻写回');
  assert.ok(BATCH.includes('private async commitRecipes(ids: string[])'));
  assert.ok(BATCH.includes('await this.commitRecipes(this.outputs.map('), '用户位置保存成功后写回');
  assert.ok(BATCH.includes('await this.commitRecipes(savedIds);'), '回退目录只写回复制成功的');
});

console.log('\n首页 / 市场 / 设置');
ok('H1 frameForEngine：开关关闭时边框与背印都关', () => {
  const f = { ...FR.NEUTRAL_FRAME, overscan_active: true, date_imprint_active: true, date_imprint_placement: 'rebate' };
  const off = FR.frameForEngine(f, false);
  assert.equal(off.overscan_active, false);
  assert.equal(off.date_imprint_active, false);
  assert.deepEqual(FR.frameForEngine(f, true), f, '开着时原样');
});
ok('H1 编辑器 / 批量 / 配方预览下发边框都过 frameForEngine', () => {
  assert.ok(VM.includes('frameJson(this.engineFrame(this.frame))'));
  assert.ok(VM.includes('frameForEngine(this.committedFrame, this.committedFrameOn)'));
  assert.ok(BATCH.includes("frameForEngine(frame, AppStorage.get<boolean>('experimentalUi') ?? true)"));
  assert.ok(PREV.includes("frameForEngine(frame, AppStorage.get<boolean>('experimentalUi') ?? true)"));
  assert.ok(ED.includes('this.vm.syncFrameSetting();'), '从设置页回来要补提交');
});
ok('H2 编辑器写 editorProjectId 并消费 pendingPresetApply', () => {
  assert.ok(ED.includes("AppStorage.setOrCreate<string>('editorProjectId', id);"));
  assert.ok(ED.includes("AppStorage.setOrCreate<string>('editorProjectId', '');"));
  const body = between(ED, 'private consumePendingPreset(): void {', '\n  }\n');
  assert.ok(body.includes("AppStorage.get<string>('pendingPresetApply')"));
  assert.ok(body.includes('applyPlan(this.vm.currentRecipe(), body)') && body.includes('this.vm.applyPreset(plan.merged)'));
});
ok('H3 市场：我的配方不再重复复制', () => {
  const body = between(MKT, 'private async applyPreset(card: PresetCard)', 'private hasProject()');
  assert.ok(body.includes('card.official ? await this.copyToMine(card, true) : card.key'));
});
ok('H4 多选不再在勾选时卡 9 张；9 张只在分享时判', () => {
  const sel = between(HOME, 'private toggleSelect(id: string): void {', 'private toggleSelectAll(');
  assert.ok(!sel.includes('SHARE_MAX'));
  const all = between(HOME, 'private toggleSelectAll(): void {', '\n  }\n');
  assert.ok(!all.includes('slice(0, SHARE_MAX)'));
  assert.ok(between(HOME, 'private async shareSelected()', 'const records').includes('ids.length > SHARE_MAX'));
});
ok('H5 批量套配方完成后退出多选', () => {
  // v0.55.0 遗留项 5：只写 recipe 的 applyPresetToSelection 无调用点，已删除；
  // 首页唯一的批量套配方入口是 startPresetBatch → startBatch（套+导出），收尾同样退出多选。
  assert.ok(!HOME.includes('applyPresetToSelection'));
  const reset = between(HOME, '// 多选态复位：底部操作条', '\n  }\n');
  assert.ok(reset.includes('this.exitSelect();'));
});

console.log('\n编辑器');
ok('F1 局部对比开关会提交重印', () => {
  const i = ED.indexOf('this.vm.setContrastMaskActive(on);');
  assert.ok(i > 0 && ED.slice(i, i + 200).includes('this.vm.commitPrint();'));
});
ok('F2 片边背印时点「无边框」能真正关掉边框（不再被强制打开）', () => {
  const f = FR.withFrame({ ...FR.NEUTRAL_FRAME, overscan_active: true, date_imprint_active: true },
    'date_imprint_placement', 'rebate');
  assert.equal(f.date_imprint_placement, 'rebate');
  const off = FR.withFrame(f, 'overscan_active', false);
  assert.equal(off.overscan_active, false, '无边框后边框应关闭');
  assert.notEqual(off.date_imprint_placement, 'rebate', '位置应退回四角');
});
ok('F2 不变式仍成立：选片边会自动开边框', () => {
  const f = FR.withFrame(FR.NEUTRAL_FRAME, 'date_imprint_placement', 'rebate');
  assert.equal(f.overscan_active, true);
});
ok('F5 局部调整夹取与滑杆一致（ev ±3、范围 ≤1）', () => {
  const d = L.normalizeLocalAdjust({ ...L.NEUTRAL_LOCAL_ADJUST, active: true, ev: 6, length: 1.8 });
  assert.equal(d.ev, 3);
  assert.equal(d.length, 1);
  const ev = L.LOCAL_SLIDER_SPECS.find((s) => s.key === 'ev');
  assert.equal(ev.max, 3);
});
ok('F5 背印边距滑杆 0…30 mm，与夹取一致', () => {
  for (const spec of FR.FRAME_SPECS.filter((s) => s.key.startsWith('date_imprint_inset'))) {
    assert.equal(spec.max, 30, spec.key);
    assert.equal(FR.withFrame(FR.NEUTRAL_FRAME, spec.key, 99)[spec.key], 30);
  }
});
ok('B2 全屏期间新帧到达时换成新 PixelMap', () => {
  const body = between(ED, 'onFrameForFullscreen(): void {', '\n  }\n');
  assert.ok(body.includes('this.fullPixmap = next;'));
});
ok('B3 回前台重新排期教程', () => {
  assert.ok(between(ED, '  onPageShow(): void {', '  private consumePendingPreset').includes('this.scheduleTour();'));
});
ok('B4 首帧前按返回直接离开（不留死屏）', () => {
  const body = between(ED, '  onBackPress(): boolean {', '  private leaveEditor(): void {');
  assert.ok(body.includes('if (!hadFrame) {') && body.includes('this.leaveEditor();'));
});
ok('B6 撤销 / 重做失败有提示', () => {
  // A2 起链上多了 `.then(resetPendingKeystone)`，失败提示仍在 catch 里。
  assert.match(ED, /this\.vm\.undo\(\)\.then\([\s\S]{0,240}?\.catch\(\(\) => \{ promptAction\.showToast\(\{ message: '撤销失败，请重试' \}\); \}\);/);
  assert.match(ED, /this\.vm\.redo\(\)\.then\([\s\S]{0,240}?\.catch\(\(\) => \{ promptAction\.showToast\(\{ message: '重做失败，请重试' \}\); \}\);/);
});
ok('B7 aboutToDisappear 不重复关会话', () => {
  assert.ok(ED.includes('if (!this.leaving) this.vm.closeSession().catch(() => {});'));
});
ok('B9 返回键先收导出菜单', () => {
  const body = between(ED, '  onBackPress(): boolean {', '  private leaveEditor(): void {');
  assert.ok(body.includes('if (this.exportMenu) {'));
});
ok('B13 / 热区：编辑器里不再有固定 44 宽的 responseRegion', () => {
  assert.ok(!ED.includes("responseRegion({ x: 0, y: -8, width: 44, height: 44 })"));
  const crop = between(ED, '  cropRatioPills() {', '  /** 旋转');
  assert.ok(crop.includes('.responseRegion('));
});
ok('B14 灰卡点击有提示', () => {
  assert.ok(ED.includes('暂不可用'));
});

console.log('\n数据');
ok('A9 宽容度曲线随配方保存、读回，批量也下发', () => {
  assert.ok(STORE.includes('latitudeCurve?: string;') && STORE.includes('latitudeCurve: recipe.latitudeCurve,'));
  assert.ok(between(VM, '  currentRecipe(): Recipe {', '  async closeSession()').includes('latitudeCurve:'));
  assert.ok(VM.includes('isLatitudeCurve(recipe.latitudeCurve)'));
  assert.ok(BATCH.includes('latitudeCurve: recipe.latitudeCurve'));
});
ok('A10 saveRecipe 没带 sourceBits 时沿用盘上的值', () => {
  const body = between(STORE, 'async saveRecipe(', 'async savePreview(');
  // v0.55.0：回填收进纯函数 keepSourceFields（行为单测见 batchPresetFixes.test.mjs），这里只盯接线。
  assert.ok(body.includes('const kept = keepSourceFields(recipe, existing);'));
  assert.ok(body.includes('sourceBits: kept.sourceBits,'));
});

// v0.59.5：画布左下角的胶片类型标签已移除（FR-197 作废）。加回来就会红，
// 失败信息直接指到「谁把 filmKindText 加回来了」。锚点是标识符本身，不扫注释；
// `ED` 已在顶部按 CRLF→LF 归一。
ok('画布不再有 filmKindText（FR-197 已于 0.59.5 移除）', () => {
  assert.equal((ED.match(/filmKindText/g) || []).length, 0,
    '画布左下角的胶片类型标签（FR-197）已在 0.59.5 移除，不要加回来；' +
    '材料卡左下角的 filmKindBadge（0.58.2）是另一处，不在本条范围内');
});

// v0.59.6：说明页分组「!」统一走 theme/glass 出口，热区 24 → 44。
// 三条分开断言，失败信息各指各的：出口（别写 BlurStyle/色值）、档位（不是照片浮钮，不许 acrylic）、
// 热区（AGENTS §1.2 的 44×44）。锚点是标识符与字面量，不扫注释以外的东西。
ok('说明页分组「!」走 glass 出口，不写 BlurStyle/色值/阴影', () => {
  const GUIDE = read('pages/EditorGuidePage.ets');
  const body = between(GUIDE, '  groupHelpBadge(title: string, align: Alignment) {', '  private openGroupHelp(');
  assert.ok(body.includes("glassBlur('badge')"), '模糊必须走 glassBlur(\'badge\')');
  assert.ok(body.includes("glassFillColor('badge')"), '底色必须走 glassFillColor(\'badge\')');
  assert.ok(body.includes("glassBorderColor('badge')") && body.includes("glassBorderWidth('badge')"),
    '描边必须走 glassBorderColor/glassBorderWidth');
  assert.ok(!/BlurStyle\./.test(body), '页面里不许直接写 BlurStyle 档位');
  assert.ok(!/\.shadow\(/.test(body), 'design/18 §2 禁止 .shadow(');
  assert.ok(!/rgba\(/.test(body), '页面里不许写 rgba( 字面量');
});
ok('说明页分组「!」用 badge 档，不用 acrylic（acrylic 只给照片浮钮）', () => {
  const GUIDE = read('pages/EditorGuidePage.ets');
  const body = between(GUIDE, '  groupHelpBadge(title: string, align: Alignment) {', '  private openGroupHelp(');
  assert.ok(!body.includes('acrylic'), 'design/18 §1.4：acrylic 只给照片上三颗浮钮，说明页不是照片');
});
ok('说明页分组「!」热区是真实 44×44 容器，不靠 responseRegion 外扩', () => {
  const GUIDE = read('pages/EditorGuidePage.ets');
  const body = between(GUIDE, '  groupHelpBadge(title: string, align: Alignment) {', '  private openGroupHelp(');
  // 热区 = 真实布局尺寸（AGENTS §1.2）：Stack 本身就占 44×44，父 Row 裁不掉。
  assert.ok(body.includes('.width(GROUP_HELP_HIT)') && body.includes('.height(GROUP_HELP_HIT)'),
    '44×44 必须写在 Stack 的 width/height 上，才是父 Row 裁不掉的真实热区');
  assert.match(GUIDE, /const GROUP_HELP_HIT: number = METRICS\.touchMin;/,
    'GROUP_HELP_HIT 必须取 METRICS.touchMin，别写死数字');
  const TOKENS = read('theme/tokens.ets');
  assert.match(TOKENS, /touchMin:\s*44\b/, 'METRICS.touchMin 必须是 44（AGENTS §1.2）');
  assert.ok(!body.includes('responseRegion('),
    '不要再退回 responseRegion 外扩：真机上会被父 Row 裁到约 24vp');
  // 视觉仍是 18vp 圆，且圆本身必须不吃触摸，否则圆外那圈热区点不到。
  assert.match(GUIDE, /const GROUP_HELP_BADGE: number = 18;/,
    '视觉圆必须仍是 18vp');
  assert.ok(body.includes('.width(GROUP_HELP_BADGE)') && body.includes('.height(GROUP_HELP_BADGE)'),
    '18vp 圆子节点应放在 44vp 容器里');
  const circle = between(body, '.width(GROUP_HELP_BADGE)', '.width(GROUP_HELP_HIT)');
  assert.ok(circle.includes('.hitTestBehavior(HitTestMode.None)'),
    '18vp 圆子节点必须 hitTestBehavior(HitTestMode.None)，否则圆会吃掉自身范围内的点击');
});

// v0.59.7：badge 档描边 6% → 36%（18vp 小圆上 6%/18% 实测 1.17–1.63:1，等于没有）。
// 锚点是标识符与常量，不扫注释；capsule/tabBar 的 18% 必须原样保留。
ok('badge 档描边走 glassBorderBadge（36%），capsule/tabBar 仍是 18%', () => {
  const GLASS = read('theme/glass.ets');
  assert.match(GLASS, /export const BADGE_RING_ALPHA = 0\.36;/,
    'BADGE_RING_ALPHA 必须是 0.36（design/18 §1.4 v0.59.7 冻结）');
  assert.match(GLASS, /export function glassBorderBadge\(\): string \{\s*return withAlphaLocal\(DARK\.textPrimary, BADGE_RING_ALPHA\);/,
    'glassBorderBadge 必须用当前皮肤 textPrimary + BADGE_RING_ALPHA（随皮肤，不是固定白）');
  const body = between(GLASS, 'export function glassBorderColor(kind: GlassKind): string {', '\n}');
  assert.match(body, /if \(kind === 'capsule' \|\| kind === 'tabBar'\) return glassBorderLit\(\);/,
    'capsule/tabBar 必须仍走 glassBorderLit() 18%');
  assert.match(body, /if \(kind === 'badge'\) return glassBorderBadge\(\);/,
    'badge 必须走 glassBorderBadge()');
});

const total = pass + fails.length;
console.log(`\nPASS ${pass}/${total}`);
if (fails.length > 0) { console.log(`FAILED: ${fails.join(', ')}`); process.exit(1); }
console.log('ALL OK (round 2 fixes)');
