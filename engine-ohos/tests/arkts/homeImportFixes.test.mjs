/**
 * 做什么：v0.55.0 首页导入修复（审计第 1 / 2 / 6 / 7 / 9 / 10a / 11 / 12b / 14a 条）的单测。
 *         纯函数部分直接跑同一份代码（model/resourceStamp、services/tour）；
 *         接线部分读源码字符串（Node 里没有 ArkUI，只能钉「有没有接上、顺序对不对」）。
 * 依赖谁：./.build/resourceStamp.ts、./.build/tour.ts（由 run.sh 从 .ets 拷来）。
 * 被谁用：engine-ohos/tests/arkts/run.sh（门禁）。
 *
 * 注意：读源码字符串抓不到「漏 import / 类型不对」（AGENTS §6.4），所以这份单测通过
 * 不等于能编译，hvigor 编译另算。
 */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));
const ETS = join(HERE, '..', '..', '..', 'app', 'entry', 'src', 'main', 'ets');
const read = (p) => readFileSync(join(ETS, p), 'utf8').replace(/\r\n/g, '\n');

const stamp = await import('./.build/resourceStamp.ts');
const tour = await import('./.build/tour.ts');
const { resourceStamp, needsDeploy, resourceTempPath, RESOURCE_TMP_SUFFIX } = stamp;
const { TourFlow, tourFlow, restartTourFlow, tourSeen, firstStepOfPage } = tour;

const HOME = read('pages/S1Home.ets');
const PIPE = read('services/importPipeline.ets');
const RES = read('services/resourceService.ets');
const IMG = read('services/imageService.ets');
const ABILITY = read('entryability/EntryAbility.ets');
const SETTINGS = read('pages/S6Settings.ets');
const MAIN = read('pages/MainPage.ets');

let pass = 0;
const fails = [];
function ok(name, fn) {
  try {
    fn();
    pass += 1;
    console.log(`  ok   ${name}`);
  } catch (e) {
    fails.push(name);
    console.log(`  FAIL ${name}\n       ${e.message}`);
  }
}
/** 取 `from` 到 `to` 之间的源码片段；任一锚点不在就失败（防止锚点改名后断言空跑）。 */
function between(text, from, to) {
  const a = text.indexOf(from);
  assert.ok(a >= 0, `锚点不存在: ${from}`);
  const b = text.indexOf(to, a + from.length);
  assert.ok(b > a, `锚点不存在: ${to}`);
  return text.slice(a, b);
}

console.log('\n1. 资源版本戳（第 1 / 10a 条）');
ok('戳 = versionName:versionCode:updateTime:文件数', () => {
  assert.equal(resourceStamp('0.55.0', 5500, 1762800000000, 135), '0.55.0:5500:1762800000000:135');
});
ok('同版本号重装（updateTime 变了）必须重新解包', () => {
  const before = resourceStamp('0.55.0', 5500, 1762800000000, 135);
  const after = resourceStamp('0.55.0', 5500, 1762800999000, 135);
  assert.equal(needsDeploy(before, after), true);
});
ok('旧格式戳 `versionName:文件数` 一律重新解包（升级后首启）', () => {
  assert.equal(needsDeploy('0.55.0:135', resourceStamp('0.55.0', 5500, 1, 135)), true);
});
ok('没有戳（首装 / 解包中途被杀）重新解包；戳相同不解包', () => {
  const now = resourceStamp('0.55.0', 5500, 1, 135);
  assert.equal(needsDeploy('', now), true);
  assert.equal(needsDeploy(now, now), false);
});
ok('中间文件：同步 / 异步两条路径后缀不同，且都以 .tmp 结尾', () => {
  const s = resourceTempPath('/data/spk/a.bin', 's');
  const a = resourceTempPath('/data/spk/a.bin', 'a');
  assert.equal(s, '/data/spk/a.bin.s.tmp');
  assert.equal(a, '/data/spk/a.bin.a.tmp');
  assert.ok(s.endsWith(RESOURCE_TMP_SUFFIX) && a.endsWith(RESOURCE_TMP_SUFFIX));
});

console.log('\n2. 解包不截断旧文件、异步单飞（第 1 / 10a 条，接线）');
ok('同步解包：只对临时文件 TRUNC，写完 rename 到目标', () => {
  const body = between(RES, 'export function ensureResources(', 'async function deployAsync(');
  assert.match(body, /const temp = resourceTempPath\(destination, 's'\);/);
  assert.match(body, /fs\.openSync\(temp, /);
  assert.match(body, /fs\.renameSync\(temp, destination\);/);
  assert.equal(/fs\.openSync\(destination/.test(body), false, '仍在直接打开目标文件写');
});
ok('异步解包：全程异步 fs，没有任何 *Sync 写 / fsync', () => {
  const body = between(RES, 'async function deployAsync(', 'let deployInFlight');
  assert.match(body, /await context\.resourceManager\.getRawFileContent\(relative\)/);
  assert.match(body, /await fs\.write\(file\.fd, /);
  assert.match(body, /await fs\.fsync\(file\.fd\)/);
  assert.match(body, /await fs\.rename\(temp, destination\)/);
  for (const banned of ['writeSync', 'fsyncSync', 'openSync', 'renameSync', 'getRawFileContentSync']) {
    assert.equal(body.includes(banned), false, `异步路径里出现了 ${banned}`);
  }
});
ok('两条路径都是「先删戳 → 写文件 → 最后落戳」', () => {
  for (const [from, to] of [['export function ensureResources(', 'async function deployAsync('],
    ['async function deployAsync(', 'let deployInFlight']]) {
    const body = between(RES, from, to);
    const drop = body.indexOf('dropMarker(manifest.markerPath);');
    const loop = body.indexOf('for (const relative of manifest.rawFiles)');
    const mark = body.lastIndexOf('manifest.markerPath)');
    assert.ok(drop > 0 && loop > drop && mark > loop, `${from} 顺序不对`);
  }
});
ok('ensureResourcesAsync 单飞：在飞就返回同一个 Promise', () => {
  const body = RES.slice(RES.indexOf('export function ensureResourcesAsync('));
  assert.match(body, /if \(deployInFlight !== null\) return deployInFlight;/);
  assert.match(body, /if \(deployInFlight === flight\) deployInFlight = null;/);
});
ok('同步版签名没变（EditorVM / batchExport / 预览服务不用改）', () => {
  assert.match(RES, /export function ensureResources\(context: common\.UIAbilityContext\): ResourceDeployReport \{/);
});

console.log('\n3. 首页预热必须排在资源就绪之后（第 1 条，接线）');
ok('预热先 await ensureResourcesAsync，再用它返回的目录 prewarmEngine', () => {
  const body = between(HOME, 'private async prewarmAfterResources(', '/** 教程排期');
  const res = body.indexOf('await ensureResourcesAsync(context)');
  const warm = body.indexOf('await prewarmEngine(report.dir)');
  assert.ok(res > 0 && warm > res, '顺序不对或没接上');
});
ok('首页不再绕过解包直接 initEngine(filesDir/spk)', () => {
  assert.equal(HOME.includes('prewarmEngine(`${context.filesDir}/spk`)'), false);
  assert.equal((HOME.match(/prewarmEngine\(/g) ?? []).length, 1, 'prewarmEngine 只允许一个调用点');
});

console.log('\n4. 真实设备内存 + 多选降档必须有提示（第 2 条，接线）');
ok('设备内存读 hidebug.getSystemMemInfo().totalMem，失败回落', () => {
  const body = between(IMG, 'export function deviceRamMb(', '/** 持久化导入上限');
  assert.match(body, /hidebug\.getSystemMemInfo\(\)\.totalMem/);
  assert.match(body, /ramMbFromKb\(totalKb\)/);
  assert.match(body, /return RAM_FALLBACK_MB;/);
  assert.match(IMG, /import \{ hidebug, hilog \} from '@kit\.PerformanceAnalysisKit';/);
});
ok('首页不再有写死 4096 的 deviceRamMb', () => {
  assert.equal(HOME.includes('private deviceRamMb('), false);
  assert.equal(HOME.includes('return 4096;'), false);
});
ok('多选降档走 multiImportBudget 并计数，两个入口结尾都带 ramCapNote', () => {
  // S1Home 薄委托到 services/importPipeline
  assert.match(HOME, /importPickedUris\(context, this\.store\(\), from, picked\.uris, defaultFilm,/);
  assert.match(HOME, /importExternalUris\(context, this\.store\(\), uris, defaultFilm,/);
  assert.match(HOME, /return evaluateBudgetGate\(path, multi,/);
  const gate = between(PIPE, 'export async function evaluateBudgetGate(', 'export async function decodeImportOne(');
  assert.match(gate, /const budget = multiImportBudget\(dims\.width, dims\.height, limit, ramMb\);/);
  assert.match(gate, /if \(budget\.capped\) callbacks\.onRamCapped\(\);/);
  assert.equal((PIPE.match(/ramCapNote\(ramCapped\)/g) ?? []).length, 2);
  assert.equal((PIPE.match(/let ramCapped = 0;/g) ?? []).length, 2, '每批开始都要清零');
});

console.log('\n5. 冷启动回填导入上限（第 6 条，接线）');
const SETTINGS_SVC = read('services/settingsService.ets');
ok('EntryAbility.onCreate 通过 settingsService 回填 importLimit / importOriginal', () => {
  const create = between(ABILITY, 'AppStorage.setOrCreate<number>(\'marketRev\', 0);', 'this.applyIncoming(want, false);');
  assert.match(create, /hydrateSettingsToAppStorage\(this\.context\);/);
  const hydrate = SETTINGS_SVC.slice(SETTINGS_SVC.indexOf('export function hydrateSettingsToAppStorage('));
  assert.match(hydrate, /loadImportOriginal\(context\)/);
  assert.match(hydrate, /loadImportLimit\(context, legacyOriginal\)/);
  assert.match(hydrate, /AppStorage\.setOrCreate<string>\('importLimit', limit\);/);
  assert.match(hydrate, /AppStorage\.setOrCreate<boolean>\('importOriginal', limit !== 'memory'\);/);
  const loader = between(SETTINGS_SVC, 'export function loadImportLimit(', 'export function saveImportLimit(');
  assert.match(loader, /getPreferencesSync\(context, \{ name: IMPORT_PREFS_STORE \}\)/);
  assert.match(loader, /prefs\.getSync\(IMPORT_LIMIT_PREF_KEY, ''\)/);
  assert.match(loader, /resolveImportLimit\(stored, legacyOriginal\)/);
});
ok('imageService 与 settingsService 用的是同一份库名 / 键名常量并委托读写', () => {
  assert.match(IMG, /export const IMPORT_LIMIT_KEY = IMPORT_LIMIT_PREF_KEY;/);
  assert.match(IMG, /const IMPORT_STORE = IMPORT_PREFS_STORE;/);
  assert.match(IMG, /from '\.\/settingsService';/);
});

console.log('\n6. 取消不是失败 + 早退路径清副本（第 7 条，接线）');
ok('相册 / 文件入口：取消置位、删副本、文案走 importEmptyKind', () => {
  const homeBody = between(HOME, 'private async pickAndCreate(', 'private async pickRawDocument(');
  assert.match(homeBody, /await importPickedUris\(/);
  assert.match(homeBody, /this\.showToast\(outcome\.toast\);/);
  const body = between(PIPE, 'export async function importPickedUris(', 'export async function importRawDocument(');
  const cancel = between(body, 'if (gate.maxPixels < 0) {', 'if (gate.maxPixels === 0) {');
  assert.match(cancel, /cancelled = true;/);
  assert.match(cancel, /discardStaged\(context, path\);/);
  const reject = between(body, 'if (gate.maxPixels === 0) {', 'const imported = await decodeImportOne(');
  assert.match(reject, /discardStaged\(context, path\);/);
  assert.match(body, /importEmptyKind\(cancelled, readFailed, notImage, failNote\.length, budgetRejected\)/);
  assert.match(body, /if \(kind === 'cancelled'\) \{[\s\S]{0,80}toast = '已取消导入';/);
  // 解码抛错的副本也要删
  const caught = between(body, 'logImport(`decode failed source=', 'if (isProjectLimitError(reason)) {');
  assert.match(caught, /discardStaged\(context, path\);/);
});
ok('分享 / 打开方式入口：取消不提示「无法打开这张图片」，副本删掉', () => {
  const homeBody = between(HOME, 'private async importExternalBatch(', 'private localizeIncoming(');
  assert.match(homeBody, /await importExternalUris\(/);
  const homeCancel = between(homeBody, "} else if (outcome.kind === 'cancelled') {", '} else if (outcome.notice.length > 0) {');
  assert.match(homeCancel, /this\.showToast\(outcome\.toast\);/);
  assert.equal(homeCancel.includes('showImportNotice'), false);
  const body = PIPE.slice(PIPE.indexOf('export async function importExternalUris('));
  const cancel = between(body, 'if (gate.maxPixels < 0) {', 'if (gate.maxPixels === 0) {');
  assert.match(cancel, /cancelled = true;/);
  assert.match(cancel, /discardStaged\(context, local\);/);
  const reject = between(body, 'if (gate.maxPixels === 0) {', 'const special =');
  assert.match(reject, /discardStaged\(context, local\);/);
  // 只看 `cancelled` 分支体：里面必须是「已取消导入」，且不带失败 notice。
  const branch = between(body, 'if (cancelled) {', 'return {\n    kind: \'error\'');
  assert.match(branch, /toast: '已取消导入',/);
  assert.match(branch, /notice: '',/);
});

console.log('\n7. 教程重置后无需重启即可重放（第 9 条）');
class MemoryStore {
  constructor(initial) {
    this.seen = initial;
  }

  read() {
    return this.seen;
  }

  write(seen) {
    this.seen = seen;
  }
}
ok('教程走到编辑器后中途退出，再重置：首页进度回到第一步', () => {
  tourFlow.start();
  // 模拟「首页第 2 步 → 进编辑器 → 编辑器把 home 标成讲完」然后用户直接退回首页。
  tourFlow.setIndex('home', 1);
  tourFlow.current = firstStepOfPage('editor');
  tourFlow.markDone('home');
  assert.equal(tourFlow.active, true);
  assert.equal(tourFlow.isPageDone('home'), true);
  // 旧实现只清 seen：首页排期条件 `!tourFlow.active` 才 start()，这里 active 还是 true →
  // isPageDone('home') 仍为真 → 不重放。这就是审计第 9 条。
  const store = new MemoryStore(false);
  restartTourFlow(store);
  assert.equal(tourSeen(store), false);
  assert.equal(tourFlow.active, true);
  assert.equal(tourFlow.isPageDone('home'), false);
  assert.equal(tourFlow.isPageDone('editor'), false);
  assert.equal(tourFlow.indexFor('home'), firstStepOfPage('home'));
  assert.equal(tourFlow.current, 0);
});
ok('看完（seen=true、flow 已 stop）之后重置同样能重放', () => {
  const store = new MemoryStore(true);
  tourFlow.markDone('home');
  tourFlow.stop();
  restartTourFlow(store);
  assert.equal(tourSeen(store), false);
  assert.equal(tourFlow.isPageDone('home'), false);
  assert.equal(tourFlow.active, true);
});
ok('TourFlow 仍是独立类（restart 只动模块级单例）', () => {
  const other = new TourFlow();
  assert.equal(other.active, false);
});
ok('设置页与 MainPage 都走 restartTourFlow，文案不再说「再进一次编辑器」', () => {
  assert.match(MAIN, /restartTourFlow\(prefsTourStore\(context\)\);/);
  assert.match(SETTINGS, /restartTourFlow\(prefsTourStore\(context\)\);/);
  assert.equal(SETTINGS.includes('再进一次编辑器'), false);
});

console.log('\n8. 定时器清理 / ImageSource 释放 / 色值出口（第 11 / 12b / 14a 条，接线）');
ok('S1Home.aboutToDisappear 清四个定时器', () => {
  const body = between(HOME, 'aboutToDisappear(): void {', 'private schedulePrewarm(');
  for (const name of ['prewarmTimer', 'tourTimer', 'toastTimer', 'compareTimer']) {
    assert.ok(body.includes(`clearTimeout(this.${name});`), `没清 ${name}`);
  }
  const del = between(HOME, 'private deleteFromCompare(', 'private async share(');
  assert.match(del, /this\.compareTimer = setTimeout\(/);
});
ok('decodeAsync：release 在 finally 里（reject 也释放）', () => {
  const body = between(IMG, 'async function decodeAsync(', 'function decode(buffer');
  const fin = body.indexOf('} finally {');
  assert.ok(fin > 0 && body.indexOf('source.release()') > fin, 'release 不在 finally 里');
  assert.ok(body.indexOf('await source.createPixelMap(') < fin);
});
ok('内存预告弹窗与同组徽标不再用色值字面量', () => {
  const dialog = between(HOME, 'private async askBudgetDialog(', 'private async budgetGate(');
  assert.equal(/#[0-9A-Fa-f]{6}|rgba\(/.test(dialog), false);
  // G4 按钮分档：超引擎上限只给「按 75% / 取消」；仅超内存门槛时恢复「继续导入」。
  assert.match(dialog, /if \(req\.exceededEngine\) \{/);
  assert.match(dialog, /\{ text: '按 75% 导入', color: DARK\.accentInk \}/);
  assert.match(dialog, /\{ text: '继续导入', color: DARK\.accentInk \}/);
  assert.match(dialog, /\{ text: '按 75% 导入', color: DARK\.textSecondary \}/);
  assert.match(dialog, /\{ text: '取消', color: DARK\.textSecondary \}/);
  assert.match(dialog, /if \(choice\.index === 0\) return 'continue';/);
  assert.match(dialog, /if \(choice\.index === 1\) return 'retry75';/);
  assert.match(dialog, /return 'cancel';/);
  const gate = between(PIPE, 'export async function evaluateBudgetGate(', 'export async function decodeImportOne(');
  assert.equal(/#[0-9A-Fa-f]{6}|rgba\(/.test(gate), false);
  // 「继续导入」必须走全尺寸路径，不能被当作取消；75% 尺寸与复核走 importPipeline。
  assert.match(gate, /budget continue-full/);
  assert.match(gate, /return budgetGateResult\(limit\);/);
  assert.match(gate, /retry75Size\(dims\.width, dims\.height\)/);
  assert.match(gate, /budgetGateResult\(limit, retryWidth, retryHeight\)/);
  // 75% 后仍高于档位时，decode 目标取 planImport 的最终 session 尺寸（不先解大图再缩）。
  assert.match(gate, /retryPlan\.scaledTo !== undefined/);
  assert.match(PIPE, /prepareImageAtSizeAsync\(buffer, targetWidth, targetHeight, maxPixels\)/);
  const badge = between(HOME, 'if (this.groupCount(meta.id) >= 2) {', '.markAnchor(');
  assert.equal(/#[0-9A-Fa-f]{6}|rgba\(|BlurStyle\./.test(badge), false);
  assert.match(badge, /\.backgroundColor\(DARK\.overlay\)/);
  assert.match(badge, /glassBorderColor\('capsule'\)/);
});

console.log(`\nhomeImportFixes: ${pass} passed, ${fails.length} failed`);
if (fails.length > 0) {
  console.log(fails.map((name) => `  - ${name}`).join('\n'));
  process.exit(1);
}
