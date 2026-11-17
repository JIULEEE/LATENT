/**
 * 做什么：唯一直接 import liblatent.so 的 ArkTS 文件；所有 NAPI 调用集中在此。
 * 依赖谁：liblatent.so、model/types。
 * 被谁用：EditorVM、S6Settings、单元测试。
 *
 * 线程约定：`engineInit` 里有 970 ms 的 warm_up，必须留在 taskpool；
 * UI 线程只 await Promise，否则首屏会卡住三次心跳。
 */
import { taskpool } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import latent from 'liblatent.so';
import { logRender } from './engineLog';
import { regradeCacheTag } from '../model/renderLifecycle';
import { isPositiveFilmId } from '../model/materials';
import {
  CubeReport,
  DiReport,
  InitReport,
  InspectReport,
  MemoryReport,
  OpenReport,
  ProbeReport,
  RawPrepareReport,
  RawProbeReport,
  RenderParams,
  RenderReport,
  SceneLatitudeReport,
  RenderProgress,
  SetParamsReport,
  SolveReport,
  TiffPrepareReport
} from '../model/types';

/**
 * 原生模块守卫。
 *
 * `import latent from 'liblatent.so'` 在某些环境下会得到 `undefined`（ABI 不匹配、
 * 依赖库缺失、原生注册失败）。此时 `latent.engineStatus()` 抛的是
 * `Cannot read property engineStatus of undefined` —— 这句话对用户毫无意义，
 * 诊断页还会显示成一堆 `?`。统一在这里换成人话。
 */
function assertNative(): void {
  if (latent === undefined || latent === null) {
    throw new Error('原生模块 liblatent.so 未加载（当前设备 ABI 或依赖不满足）');
  }
}

@Concurrent
export function engineInitTask(resourcesDir: string): string {
  return latent.engineInit(resourcesDir);
}

export async function initEngine(resourcesDir: string): Promise<InitReport> {
  const text = await taskpool.execute(engineInitTask, resourcesDir) as string;
  return JSON.parse(text) as InitReport;
}

/**
 * v0.54.1 / B4：首页空闲时先把引擎 create+warm_up（实测约 1 s）跑掉。
 *
 * native 侧 `engineInit` 是幂等的（`napi_init.cpp` 里 `if (g_engine != nullptr) return g_init_json;`），
 * 所以预热之后再进编辑器，`initEngine` 只是 taskpool 里的一次早退。
 * 失败不缓存（下次真正进编辑器还会重试），也不弹任何提示 —— 预热是纯优化。
 */
let prewarmPromise: Promise<void> | null = null;

export function prewarmEngine(resourcesDir: string): Promise<void> {
  if (prewarmPromise !== null) return prewarmPromise;
  prewarmPromise = initEngine(resourcesDir).then((report: InitReport): void => {
    // hilog 的格式串只认 `%{public}s`：`%{public}.1f` 会被原样打出来（真机日志里是 `create=}.1f`），
    // 所以数值先 toFixed 再当字符串传。
    hilog.info(0xD005, 'LatentM1', 'engine prewarm done ok=%{public}s create=%{public}s',
      `${report.ok}`, (report.create_ms ?? 0).toFixed(1));
    if (!report.ok) prewarmPromise = null;
  }).catch((): void => {
    prewarmPromise = null;
  });
  return prewarmPromise;
}

export function engineStatus(): InitReport {
  assertNative();
  return JSON.parse(latent.engineStatus()) as InitReport;
}

@Concurrent
function engineStatusTask(): string {
  return latent.engineStatus();
}

/**
 * v0.55.0 审计 10b：`engineStatus` 在 native 里同样要拿 `g_mu`（`napi_init.cpp` EngineStatus）。
 * 首页预热 `engineInit` 整段持锁约 1 s，这时用户进批量 / 市场 / 配方抽屉，UI 线程同步调一次
 * 就卡到预热结束。批量与两个预览服务改用这个：在 TaskPool 里等锁，UI 线程只拿 Promise。
 */
export async function engineStatusAsync(): Promise<InitReport> {
  assertNative();
  const text = await taskpool.execute(engineStatusTask) as string;
  return JSON.parse(text) as InitReport;
}

export function memoryReport(): MemoryReport {
  assertNative();
  return JSON.parse(latent.memoryReport()) as MemoryReport;
}

@Concurrent
function memoryReportTask(): string {
  return latent.memoryReport();
}

/**
 * v0.54.0 性能审计 1.4：`memoryReport` 在 native 里要拿全局锁 `g_mu`，而后台的胶片卡 / 配方预览
 * 渲染整段持锁。编辑器每出一帧在 UI 线程同步调一次，就会把界面冻住到后台那一帧渲完。
 * 编辑器改用这个：在 TaskPool 里等锁，UI 线程只拿 Promise。
 */
export async function memoryReportAsync(): Promise<MemoryReport> {
  assertNative();
  const text = await taskpool.execute(memoryReportTask) as string;
  return JSON.parse(text) as MemoryReport;
}

/**
 * v0.47.5：渲染后重新读能力面。`engineInit` 返回的 caps 是冷启动快照，
 * 那时 `session_cache.hits/misses` 必然为 0；要显示「本次渲染」的命中数必须再读一次。
 */
export function engineCapabilities(): Object {
  assertNative();
  return JSON.parse(latent.engineCapabilities()) as Object;
}

/**
 * 导出 JPEG 的 4:4:4 编码（v0.33.0）。
 *
 * 为什么必须走原生：系统 `ImagePacker` 的 `PackingOption` 只有 quality，没有
 * 色度采样因子——OHOS 上一律 4:2:0，颗粒和染料云所在的色度被丢掉四分之三。
 * `latent_jpeg` 是自写的 baseline 编码器：量化表随质量 1..100 缩放，采样因子恒为
 * 1×1，可选把 ICC 写进 APP2、把 TIFF 块写进 APP1。
 *
 * 24MP 一档 9600 万字节，编码是纯 CPU 活儿（数百毫秒），必须在 taskpool 里跑，
 * 否则 UI 线程会掉帧。
 */
@Concurrent
export function encodeJpeg444Task(
  rgba: ArrayBuffer, width: number, height: number, quality: number,
  icc: ArrayBuffer | null, exif: ArrayBuffer | null
): ArrayBuffer {
  return latent.encodeJpeg444(rgba, width, height, quality, icc, exif);
}

export async function encodeJpeg444Native(
  rgba: ArrayBuffer, width: number, height: number, quality: number,
  icc?: ArrayBuffer | null, exif?: ArrayBuffer | null
): Promise<ArrayBuffer> {
  assertNative();
  return await taskpool.execute(encodeJpeg444Task, rgba, width, height, quality,
    icc !== undefined ? icc : null, exif !== undefined ? exif : null) as ArrayBuffer;
}

export function exportLog(targetPath: string): number {
  assertNative();
  return latent.exportLog(targetPath);
}

/** 扁平参数 key，与 spk_open 的期望一致；不要嵌套、不要改 key 名。 */
export function paramsJson(params: RenderParams): string {
  // 反转片必须 scan_film=true；调用方显式给了就不覆盖。
  if (params.scan_film !== undefined) return JSON.stringify(params);
  // ArkTS 不支持对象展开（EditorVM.ets:328 有注），用 JSON 复制一份再补键。
  const out: RenderParams = JSON.parse(JSON.stringify(params)) as RenderParams;
  out.scan_film = isPositiveFilmId(out.film_stock);
  return JSON.stringify(out);
}

/**
 * taskpool 入口。同步 NAPI 在 worker 线程跑，UI 线程只等待 Promise。
 * 参数与返回值都必须是可序列化的基础类型。
 */
@Concurrent
export function renderSampleTask(
  rgba: ArrayBuffer,
  width: number,
  height: number,
  logPath: string,
  params: string
): string {
  return latent.renderSample(rgba, width, height, logPath, params);
}

/**
 * ArrayBuffer 不能当普通参数序列化给 taskpool：必须走 transfer list。
 * transfer 会 detach 原 buffer，所以传的是 `rgba.slice(0)` 副本——VM 里
 * `prepared.rgba` 之后还要复用（每次重建/换图都拿它开会话）。
 */
function transferableRgba(rgba: ArrayBuffer): ArrayBuffer {
  if (rgba.byteLength === 0) throw new Error('image buffer detached');
  return rgba.slice(0);
}

export async function renderSample(
  rgba: ArrayBuffer,
  width: number,
  height: number,
  logPath: string,
  params: RenderParams
): Promise<RenderReport> {
  const copy = transferableRgba(rgba);
  const task = new taskpool.Task(renderSampleTask, copy, width, height, logPath, paramsJson(params));
  task.setTransferList([copy]);
  const text = await taskpool.execute(task) as string;
  return JSON.parse(text) as RenderReport;
}

// ---------------------------------------------------------------------------
// 会话 API（M2b）。
//
// 全部走 taskpool：NAPI 在 native 里持有 `g_mu`，一次 348 ms 的重印如果留在
// UI 线程，同一帧内的 setParams 会把主线程一起锁住。
// ---------------------------------------------------------------------------

@Concurrent
export function openSessionTask(
  rgba: ArrayBuffer,
  width: number,
  height: number,
  params: string,
  logPath: string
): string {
  return latent.openSession(rgba, width, height, params, logPath);
}

export async function openSession(
  rgba: ArrayBuffer,
  width: number,
  height: number,
  logPath: string,
  params: RenderParams
): Promise<OpenReport> {
  const copy = transferableRgba(rgba);
  const task = new taskpool.Task(openSessionTask, copy, width, height, paramsJson(params), logPath);
  task.setTransferList([copy]);
  const text = await taskpool.execute(task) as string;
  return JSON.parse(text) as OpenReport;
}


// ---------------------------------------------------------------------------
// FR-20 / M6：16bit TIFF 输入
//
// `prepare` 把解码后的 0..1 线性 float 缓冲**留在 native 侧**，只回一个 token；
// `openSessionLinear` 再用这份缓冲开会话。这样 24 MP 的图全程不会先被打包成
// 一个 96 MB 的 RGBA8 ArrayBuffer 再送回来——正是 FR-20 要省掉的那一步。
// ---------------------------------------------------------------------------

@Concurrent
export function probeImageTask(path: string): string {
  return latent.probeImage(path);
}

/** 只读文件头：不解像素，用来判断这张 TIFF 能不能进。 */
export async function probeImageFile(path: string): Promise<ProbeReport> {
  const text = await taskpool.execute(probeImageTask, path) as string;
  return JSON.parse(text) as ProbeReport;
}

@Concurrent
export function prepareTiffTask(tiffPath: string, opts: string, logPath: string): string {
  return latent.prepare(tiffPath, opts, logPath);
}

export async function prepareTiffNative(
  tiffPath: string,
  opts: string,
  logPath: string
): Promise<TiffPrepareReport> {
  const text = await taskpool.execute(prepareTiffTask, tiffPath, opts, logPath) as string;
  return JSON.parse(text) as TiffPrepareReport;
}

// ---------------------------------------------------------------------------
// FR-20b / M7：RAW 输入（LibRaw 0.22.2，独立的 libraw.so）
//
// 与 TIFF 那条路的差别只在「谁来解」：RAW 由 LibRaw 解（含去马赛克与相机白平衡），
// 出来的同样是 0..1 线性 sRGB float，所以后面接的还是同一个 PreparedSlot。
// `probeRaw` 只 open 不解，够快；`prepareRaw` 一次给够 UI 要报的全部字段。
// ---------------------------------------------------------------------------

@Concurrent
export function probeRawTask(path: string): string {
  return latent.probeRaw(path);
}

/** 只读文件头（<50ms）：机型 / 位深 / CFA / 是否是有损 DNG。 */
export async function probeRawFile(path: string): Promise<RawProbeReport> {
  const text = await taskpool.execute(probeRawTask, path) as string;
  return JSON.parse(text) as RawProbeReport;
}

@Concurrent
export function prepareRawTask(rawPath: string, opts: string, logPath: string): string {
  return latent.prepareRaw(rawPath, opts, logPath);
}

export async function prepareRawNative(
  rawPath: string,
  opts: string,
  logPath: string
): Promise<RawPrepareReport> {
  const text = await taskpool.execute(prepareRawTask, rawPath, opts, logPath) as string;
  return JSON.parse(text) as RawPrepareReport;
}

@Concurrent
export function openSessionLinearTask(token: string, params: string, logPath: string,
  cropRect: string): string {
  return cropRect.length > 0 ? latent.openSessionLinear(token, params, logPath, cropRect)
    : latent.openSessionLinear(token, params, logPath);
}

/** 用 `prepare` 留下的缓冲开会话：参数顺序与 `openSession` 不同，别混。 */
export async function openSessionLinear(
  token: string,
  logPath: string,
  params: RenderParams,
  cropRect: string = ''
): Promise<OpenReport> {
  // `cropRect`（"x,y,w,h" 像素）= 片门取景：native 在进引擎前从 float 缓冲里裁出，位深不变。
  const text = await taskpool.execute(
    openSessionLinearTask, token, paramsJson(params), logPath, cropRect) as string;
  return JSON.parse(text) as OpenReport;
}

@Concurrent
export function inspectPreparedTask(token: string): string {
  return latent.inspectPrepared(token);
}

/** 读回 native 缓冲里的码值/浮点：报告里的「未截断」证据就取这条。 */
export async function inspectPrepared(token: string): Promise<InspectReport> {
  const text = await taskpool.execute(inspectPreparedTask, token) as string;
  return JSON.parse(text) as InspectReport;
}

@Concurrent
export function releasePreparedTask(token: string): string {
  return latent.releasePrepared(token);
}

export async function releasePrepared(token: string): Promise<void> {
  if (token.length === 0) return;
  await taskpool.execute(releasePreparedTask, token) as string;
}

/** delta 只含发生变化的 key，不要整份参数重发。 */
@Concurrent
export function setParamsTask(token: string, delta: string): string {
  return latent.setParams(token, delta);
}

export async function setSessionParams(token: string, delta: string): Promise<SetParamsReport> {
  const text = await taskpool.execute(setParamsTask, token, delta) as string;
  return JSON.parse(text) as SetParamsReport;
}

/**
 * 调色参数过线程边界时永远是数字数组：
 * - `grade`：**长度 6…24**（下标见 `model/gradeParams.GRADE_KEYS`；v0.59.16 起 10/11 是 highlights/shadows，
 *   v0.59.17 起 12…23 是 4 区平衡）；
 * - `lgg`（v0.38.0）：**长度 9**（lift R/G/B, gamma R/G/B, gain R/G/B，见 `LGG_KEYS`）；
 * - `curves`：**长度 40**（rgb / r / g / b 各 5 个控制点的 x,y 交错，v0.55.0，见 `curveToArray()`；native 仍收 v0.39.0 的 20 个 y）；
 * - `hsl`（v0.41.0）：**长度 24**（八带 × 色相/饱和/明度，见 `hslToArray()`）。
 * ★ 为什么用数组不用对象：taskpool 与 NAPI 两跳都要序列化，数组是最不容易走神的形态；
 *   全中性时也照发（native 靠 `enabled` 短路，应用层不做"省一次传输"的优化）。
 * ★ `lgg` / `curves` / `hsl` 缺省是空数组：native 的 `read_lgg()` / `read_curves()` / `read_hsl()` 见不到足够的数
 *   就当全中性 ⇒ 向后兼容（v0.37.0 只传 6 个数的调用方一个字节都不变）。
 */
@Concurrent
export function sessionRenderTask(
  token: string,
  tier: string,
  reprint: boolean,
  logPath: string,
  grade: number[] = [],
  lgg: number[] = [],
  curves: number[] = [],
  hsl: number[] = [],
  inMemory: boolean = false
): string {
  return latent.render(token, tier, reprint, logPath, grade, lgg, curves, hsl, inMemory);
}

/**
 * v0.54.1 / B3：取走 live 帧的原始 RGBA8（不读盘）。
 * 与 `renderSession(..., inMemory=true)` 成对使用：native 在渲染里把帧留在内存，
 * 这里零拷贝拿出来直接喂 `image.createPixelMapSync`。
 * 为什么在 TaskPool 之外：`takeFrame` 只做一次指针交接（不碰 `g_mu` 之外的像素），
 * 放主线程调用不会卡；真正的拷贝发生在 `createPixelMapSync` 内部，一次而非两次。
 */
export function takeLiveFrame(token: string): ArrayBuffer | null {
  return latent.takeFrame(token);
}

export async function renderSession(
  token: string,
  tier: string,
  reprint: boolean,
  logPath: string,
  grade: number[] = [],
  lgg: number[] = [],
  curves: number[] = [],
  hsl: number[] = [],
  inMemory: boolean = false
): Promise<RenderReport> {
  const started = Date.now();
  const text =
    await taskpool.execute(sessionRenderTask, token, tier, reprint, logPath, grade, lgg, curves,
      hsl, inMemory) as string;
  const report = parseRender(text);
  // F5：`hdc shell hilog -T LatentEngine` 的 render 判据就在这里取证。
  logRender(`render:${tier}${reprint ? ':reprint' : ''}${report.ok ? '' : ':fail'}`,
    report.elapsed_ms ?? (Date.now() - started));
  return report;
}

/** `latent.cancelRender` 的回包。 */
interface CancelReport {
  ok?: boolean;
  cancelled?: boolean;
  stage?: string;
}

/**
 * v0.54.0 / B1：渲染**进行中**读引擎的真实进度。
 *
 * 为什么不进 taskpool：这是 UI 线程每 150 ms 一次的轻量读（native 只做一次快照拷贝 +
 * 一个 JSON 序列化），走 taskpool 反而多两跳队列与两次字符串跨线程拷贝。native 侧
 * 刻意不拿渲染那把 `g_mu`，所以这个同步调用**不会**被在途渲染堵住。
 * 没有在途渲染（`ok:false, stage:'idle'`）时返回 null，调用方保留上一帧进度。
 */
export function renderProgress(token: string): RenderProgress | null {
  assertNative();
  const report: RenderProgress = JSON.parse(latent.renderProgress(token)) as RenderProgress;
  if (report.ok !== true) return null;
  return report;
}

/**
 * v0.54.0 / B2：取消在途渲染。返回 true 表示确实打到了在途的那一帧。
 * 引擎在下一个节点边界退出，`render` 会以 `status=-4`（SPK_ERR_CANCELLED）失败返回。
 */
export function cancelRender(token: string): boolean {
  assertNative();
  const report: CancelReport = JSON.parse(latent.cancelRender(token)) as CancelReport;
  return report.cancelled === true;
}

/**
 * 调色快路径：拿**上一帧的 16bit 缓存**重跑调色，让引擎一步都不跑（锚点 A6）。
 * `tier='live'` 时才可能命中缓存；缓存不在（或上次是导出档）→ 返回 `ok:false,
 * stage:'cache'`，调用方降级成一次普通的 `render(reprint)`。
 */
@Concurrent
export function regradeTask(token: string, tier: string, grade: number[], logPath: string,
  lgg: number[] = [], curves: number[] = [], hsl: number[] = [],
  inMemory: boolean = false): string {
  return latent.regrade(token, tier, grade, logPath, lgg, curves, hsl, inMemory);
}

export async function regradeSession(
  token: string,
  tier: string,
  grade: number[],
  logPath: string,
  lgg: number[] = [],
  curves: number[] = [],
  hsl: number[] = [],
  inMemory: boolean = false
): Promise<RenderReport> {
  const started = Date.now();
  const text = await taskpool.execute(regradeTask, token, tier, grade, logPath, lgg, curves,
    hsl, inMemory) as string;
  const report = parseRender(text);
  // 快路径：引擎一步都不跑，只重跑调色，所以单独标 `regrade` 以免误读成整帧重建。
  // 6b：回包没有 `cache` 字段，按 ok/stage 判（见 regradeCacheTag）。
  logRender(`regrade:${tier}:${regradeCacheTag(report.ok, report.stage)}`,
    report.grade_ms ?? report.elapsed_ms ?? (Date.now() - started));
  return report;
}

/**
 * 8bit 就地调色（**同步**，只给 mock 预览用）：模拟器没有 Vulkan，引擎跑不了，
 * 那张假图必须也过一遍同一支核，否则模拟器上拖滑杆画面不会变。
 * 8→16 用 `v << 8`，`(256v+128)>>8 == v`，所以全中性时这张图逐字节不变。
 * ★ 不进 taskpool：900×600 只有 ~10 ms，多一跳反而多两个 ArrayBuffer 拷贝。
 */
export function gradeRgba8(
  buffer: ArrayBuffer,
  width: number,
  height: number,
  grade: number[],
  lgg: number[] = [],
  curves: number[] = [],
  hsl: number[] = []
): void {
  assertNative();
  latent.gradeRgba8(buffer, width, height, grade, lgg, curves, hsl);
}

/**
 * 解析 render 的返回。单独包一层是因为**空字符串/截断**在宿主上只报
 * `Unexpected end Text in JSON`，看不出是哪一步、返回了多长——把长度和前 120 字带出来。
 */
function parseRender(text: string): RenderReport {
  if (text.length === 0) {
    throw new Error('render: 原生层返回空串');
  }
  try {
    return JSON.parse(text) as RenderReport;
  } catch (e) {
    throw new Error(`render: 返回不是合法 JSON（len=${text.length}）${text.substring(0, 120)}`);
  }
}

@Concurrent
export function closeSessionTask(token: string): string {
  return latent.closeSession(token);
}

export async function closeSession(token: string): Promise<void> {
  await taskpool.execute(closeSessionTask, token) as string;
}

// v0.49.2 / P-C：离开编辑器时归还空闲显存池。不 await 结果（调用方 fire-and-forget），
// 但必须在 closeSession 之后 —— 池里还有活句柄时 trim 不会释放它们。
@Concurrent
export function trimPoolTask(): string {
  return latent.trimPool();
}

export async function trimPool(): Promise<string> {
  return await taskpool.execute(trimPoolTask) as string;
}

/** target: 'exposure' | 'filter_pack' | 'both'。 */
@Concurrent
export function solveTask(token: string, target: string): string {
  return latent.solve(token, target);
}

export async function solveSession(token: string, target: string): Promise<SolveReport> {
  const text = await taskpool.execute(solveTask, token, target) as string;
  return JSON.parse(text) as SolveReport;
}

/**
 * FR-14：量一次场景宽容度（`spk_scene_latitude`）。
 * `requestJson` 传 `{}` 就是默认一套（跟随会话语境）；引擎侧有缓存，
 * 同一张片子第二次叫会直接命中（设计 §3.4 的 <50 ms 那条）。
 * 它**不写**任何参数：返回的 `fit.params_delta` 由调用方当一次 SHOOT 提交。
 */
@Concurrent
export function sceneLatitudeTask(token: string, requestJson: string): string {
  return latent.sceneLatitude(token, requestJson);
}

export async function measureSceneLatitude(
  token: string,
  requestJson: string
): Promise<SceneLatitudeReport> {
  assertNative();
  const text = await taskpool.execute(sceneLatitudeTask, token, requestJson) as string;
  return JSON.parse(text) as SceneLatitudeReport;
}

/**
 * FR-15：数字中间片。引擎 `spk_render_digital_intermediate` 跑完直接把 16bit TIFF
 * 写在原生层（`napi_init.cpp` 的 `write_tiff16`）——像素不出 NAPI（24 MP 的 rgba16
 * 是 96 MB，过一趟 ArkTS 只会多两份拷贝）。
 */
@Concurrent
export function renderDiTask(token: string, tiffPath: string, logPath: string, meta: string,
  tagging: string = 'linear'): string {
  return latent.renderDI(token, tiffPath, logPath, meta, tagging);
}

/**
 * `meta` 是 v0.33.0 的 TIFF 元数据：`make|model|software|description|date_time`，
 * 空串 = 不写（IFD 与旧版逐字节一致）。TIFF 没有"段"，元数据只能建 IFD 时一起写，
 * 所以这里必须是参数而不是事后补一段。
 */
export async function renderDigitalIntermediate(
  token: string,
  tiffPath: string,
  logPath: string,
  meta: string = '',
  tagging: string = 'linear'
): Promise<DiReport> {
  assertNative();
  const started = Date.now();
  const text = await taskpool.execute(renderDiTask, token, tiffPath, logPath, meta,
    tagging) as string;
  const report = JSON.parse(text) as DiReport;
  logRender(`di:${tagging}${report.ok ? '' : `:${report.stage ?? 'fail'}`}`,
    report.elapsed_ms ?? (Date.now() - started));
  return report;
}

/**
 * G7：线性 DNG。引擎侧同样跑 `spk_render_digital_intermediate`，但落盘器是
 * `dng_writer.h`：解码 Cineon → 线性光、16bit、未压缩、RowsPerStrip=64 流式写。
 * 24 MP 的 rgba16 不过 NAPI（与 renderDI 同理），只递一个 ASCII 沙箱路径。
 */
@Concurrent
export function exportDngTask(token: string, dngPath: string, logPath: string, meta: string,
  mode: string): string {
  return latent.exportDng(token, dngPath, logPath, meta, mode);
}

export async function exportLinearDng(
  token: string,
  dngPath: string,
  logPath: string,
  meta: string = '',
  mode: string = 'linear'
): Promise<DiReport> {
  assertNative();
  const started = Date.now();
  const text = await taskpool.execute(exportDngTask, token, dngPath, logPath, meta,
    mode) as string;
  const report = JSON.parse(text) as DiReport;
  logRender(`dng:${mode}${report.ok ? '' : `:${report.stage ?? 'fail'}`}`,
    report.elapsed_ms ?? (Date.now() - started));
  return report;
}

/** FR-15：`.cube`（33³）。只需要引擎（不需要会话），但写 1.3 MB 文本也要出 UI 线程。 */
@Concurrent
export function exportCubeTask(printStock: string, cubePath: string): string {
  return latent.exportCube(printStock, cubePath);
}

export async function exportPrintCube(printStock: string, cubePath: string): Promise<CubeReport> {
  assertNative();
  const text = await taskpool.execute(exportCubeTask, printStock, cubePath) as string;
  return JSON.parse(text) as CubeReport;
}
