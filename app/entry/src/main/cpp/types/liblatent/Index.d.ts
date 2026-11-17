/**
 * liblatent.so type declarations.
 * 做什么：声明引擎 NAPI 的入口——M1 的一次性调用，加 M2b 的会话化调用。
 * 依赖谁：app/entry/src/main/cpp/napi_init.cpp。
 * 被谁用：services/engineService.ets。
 *
 * 所有函数返回 JSON 字符串，任何情况下都不跨 NAPI 抛异常；出错也是 JSON
 * （`{ok:false, stage, error}`），调用方只看 `ok`。
 */
export const engineInit: (resourcesDir: string) => string;
export const engineStatus: () => string;
export const engineCapabilities: () => string;
export const renderSample: (rgba: ArrayBuffer, width: number, height: number, logPath: string, paramsJson?: string) => string;
export const memoryReport: () => string;
export const exportLog: (targetPath: string) => number;

/** 会话：一次 spk_open 之后同一份负片可以反复重印。 */
export const openSession: (
  rgba: ArrayBuffer, width: number, height: number, paramsJson: string, logPath: string) => string;
export const setParams: (token: string, paramsJson: string) => string;
/**
 * `grade`（6…24 个数，`GRADE_KEYS` 顺序：前 6 个必填 temperature/tint/contrast/brightness/
 * saturation/vibrance；v0.59.13 起可选的 6…9 是 black_point, white_point, vignette,
 * vignette_mid；v0.59.16 起可选的 10…11 是 highlights, shadows；v0.59.17 起可选的 12…23 是
 * 4 区平衡 balance_hue/sat/lum × master/shadows/midtones/highlights——不足对应长度时缺的键按中性算）、`lgg`（9 个数，v0.38.0，`LGG_KEYS` 顺序：
 * liftR/G/B, gammaR/G/B, gainR/G/B）、`curves`（40 个数 = 4 通道 × 5 控制点的 x,y 交错，v0.55.0；仍收 v0.39.0 的 20 个 y，`curveToArray()` 顺序：
 * rgb 5 / r 5 / g 5 / b 5）、`hsl`（24 个数，v0.41.0，`hslToArray()` 顺序：
 * [红橙黄绿青蓝紫品红] × [色相, 饱和, 明度]，色相 ±30°、后两者 −100…100）都是可选；
 * 缺哪个按哪个全中性算（老调用方不用改，字节不变）。
 */
export const render: (token: string, tier: string, reprint: boolean, logPath: string,
  grade?: number[], lgg?: number[], curves?: number[], hsl?: number[],
  inMemory?: boolean) => string;
/**
 * FR-105②：只重跑调色。用 `render` 时留在内存里的 16bit 帧就地重算，写回同一个
 * `<logPath>.rgba`，**不调 setParams、不重建负片**。
 * 返回 `{ok,width,height,rgba_path,elapsed_ms,grade_ms,grade_enabled,total_bytes}`；
 * 没有 16bit 缓存时 `{ok:false,stage:"cache",error:...}`（调用方应降级成一次重印）。
 */
export const regrade: (token: string, tier: string, grade: number[], logPath: string,
  lgg?: number[], curves?: number[], hsl?: number[], inMemory?: boolean) => string;
/**
 * 模拟器专用（无 Vulkan）：对 ArkTS 手里那张 RGBA8 就地过一遍同一支调色核。
 * 8bit → 16bit（`v<<8`）→ 调色 → 8bit（`(q+128)>>8`），中性时逐字节不变。同步、无返回值。
 */
export const gradeRgba8: (rgba: ArrayBuffer, width: number, height: number, grade: number[],
  lgg?: number[], curves?: number[], hsl?: number[]) => void;
/**
 * v0.54.0 / B1：渲染**进行中**读真实进度（不拿 native 的 `g_mu`，所以不会等渲染结束）。
 * 返回引擎快照原样：`{ok:true, stage, pct, node_times, ...}`；没有在途渲染时
 * `{ok:false, stage:"idle"}`（调用方保留上一帧进度，不要归零）。
 * 只能在 UI 线程按 ~150 ms 轮询；返回值里 `pct` 是 0…100 的**引擎节点进度**，
 * 不含 open/convert 那段（那段由 ArkTS 的 phase 权重补）。
 */
export const renderProgress: (token: string) => string;
/**
 * v0.54.0 / B2：取消在途渲染。引擎在下一个节点边界退出，`render` 返回
 * `{ok:false, stage:"render", status:-4（SPK_ERR_CANCELLED）}`；没有在途渲染时是空操作。
 */
export const cancelRender: (token: string) => string;
/**
 * v0.54.1 / B3：把 `render` 留在内存里的 live 帧（RGBA8）以 **external ArrayBuffer**
 * 零拷贝交出来；没有帧时返回 null。取走之后同一帧不会再给第二次。
 */
export const takeFrame: (token: string) => ArrayBuffer | null;
/** 当前内存帧的尺寸（无帧时 width/height/bytes 全 0）。 */
export const frameSize: (token: string) => string;
export const closeSession: (token: string) => string;
/**
 * v0.49.2：显式归还引擎空闲显存池，返回 `{ok, freed_bytes, ms}`。
 * `spk_session_release` 默认保留池（同尺寸重开首帧省 ~962 ms），所以在真正
 * 离开编辑器时调一次，避免 773 MB 在 Vulkan 后端长期常驻（无内存压力回调）。
 */
export const trimPool: () => string;
export const solve: (token: string, target: string) => string;
/** FR-14：量一次场景宽容度，返回 `{ok, ms, result:{medium,scene,fit}}`。只读不写参数。 */
export const sceneLatitude: (token: string, requestJson: string) => string;
/**
 * FR-15：把会话负片渲成数字中间片并落成 16bit TIFF（小端、RGB、无 ICC）。
 * 返回 `{ok, width, height, bytes, path, elapsed_ms, mean_code[3], tagging, engine}`；
 * `tagging`（v0.34.4 / FR-103）是 `linear`（默认：tag 301=identity + Exif ColorSpace=0xFFFF）
 * 或 `srgb`（v0.33.0 的显示参考字节）；`engine` 是引擎原始 JSON（encoding/primaries）。
 */
export const renderDI: (token: string, tiffPath: string, logPath: string, meta: string,
  tagging: string) => string;
/**
 * G7：线性 DNG 导出（Adobe DNG 1.4、未压缩、16bit、3 通道、LinearRaw）。
 * 像素来源与 `renderDI` 相同（`spk_render_digital_intermediate` 的 rgba16），
 * 写盘前用 Cineon 反函数解回线性光（不做 sRGB 编码）。
 * `mode` 缺省 `linear`；`code` 把 Cineon 码原样装进 DNG（仅供对照）。
 * 返回 `{ok,width,height,bytes,path,elapsed_ms,mean_code[3],linear,mode,log,engine}`。
 */
export const exportDng: (token: string, dngPath: string, logPath: string, meta: string,
  mode: string) => string;
/**
 * FR-15：把某支相纸的 33³ 烘焙表写成 `.cube`（域 0..1，带 CC BY-SA 4.0 头）。
 * 返回 `{ok, stock, size, bytes, path, first[3]}`；`first` 是第一个格点，用于和引擎读数对照。
 */
export const exportCube: (printStock: string, cubePath: string) => string;

/**
 * FR-20 / M6：16bit 输入。
 * `probeImage` 只读文件头，不解像素，用来回答「这张 TIFF 能不能进」：
 * `{ok:true,width,height,channels,bitDepth,dynamicRange,transfer,transferReason,compression,photometric,predictor,reason}`，
 * 拒绝时 `{ok:false,reason}`，reason 原文写明是哪个 tag 为什么不行。
 */
export const probeImage: (path: string) => string;
/**
 * 解码 16bit TIFF → 线性光 float 缓冲，留在 native 侧只回一个 token。
 * optsJson: `{"inputGamut":"srgb|p3|adobergb|rec2020|linear","maxPixels":24000000,"previewPath":"..."}`
 * 返回 `{ok,token,width,height,fileBits,bufferBits,dynamicRange,transfer,transferReason,gamut,levels,scaled,previewPath,trace}`；
 * `trace.codes`/`trace.floats` 是缓冲前 4 个像素，用于自证没有 /255 截断。
 * `previewPath` 只是给 UI 看的 8bit 预览，引擎输入永远是那份 float。
 */
export const prepare: (tiffPath: string, optsJson: string, logPath: string) => string;
/** 用 `prepare` 留下的缓冲开会话——**不经过** ArkTS 的 8bit ArrayBuffer。 */
/**
 * 可选 `cropRect = "x,y,w,h"`（像素）：片门取景，在进引擎前从 float 缓冲里裁出（位深不变，
 * 槽里的完整缓冲不动）。返回的 width/height 是裁后的。
 */
export const openSessionLinear: (token: string, paramsJson: string, logPath: string,
  cropRect?: string) => string;
/** 读回内部缓冲：`{ok,width,height,fileBits,bufferBits,gamut,levels,codes[],floats[]}`。 */
export const inspectPrepared: (token: string) => string;
export const releasePrepared: (token: string) => string;

/**
 * FR-20b / M7：RAW（DNG/CR2/CR3/NEF/ARW/RAF/ORF/RW2…）。
 * `probeRaw` 只 open 不解：
 * `{ok,width,height,rawWidth,rawHeight,bitDepth,cfa,cfaPattern,whiteLevel,blackLevel,make,model,decoder,libraw,lossyDng,reason}`；
 * `cfa` 0=RGGB 1=BGGR 2=GRBG 3=GBRG，-1=非 2x2 Bayer（X-Trans / 线性 DNG）。
 * `bitDepth` 是**传感器**位深（12/14/16），不是缓冲位深。
 */
export const probeRaw: (path: string) => string;
/**
 * LibRaw 解码 RAW → 线性 sRGB float 缓冲（去马赛克 + 相机白平衡 + 恒等 gamma），
 * 留在 native 侧只回 token，与 `prepare` 共用同一套 `openSessionLinear`/`inspectPrepared`。
 * optsJson: `{"inputGamut":"linear","maxPixels":24000000,"halfSize":"auto|force|off","previewPath":"..."}`
 * （`inputGamut` 被忽略：RAW 输出恒为线性 sRGB。`halfSize` 缺省 = `auto`：预算不足时先半解，v0.34.4 / FR-103。）
 * 返回 `{ok,token,width,height,fileBits,bufferBits,dynamicRange,gamut,levels,scaled,halfSize,halfSizeMode,previewPath,trace}`。
 */
export const prepareRaw: (rawPath: string, optsJson: string, logPath: string) => string;

/**
 * RGBA8 → baseline JPEG，**固定 4:4:4**（系统 ImagePacker 只会 4:2:0，会吃掉
 * 颗粒与染料云的色度）。`rgba` 必须正好 `width*height*4` 字节；质量 1..100。
 * 可选 `icc` 写 APP2(ICC_PROFILE)，可选 `exif`（TIFF 块，不带 "Exif\0\0"）写 APP1。
 * 失败抛 Error（编码器异常/尺寸超限），调用方应回落 ImagePacker 而不是让导出失败。
 */
export const encodeJpeg444: (rgba: ArrayBuffer, width: number, height: number, quality: number,
  icc?: ArrayBuffer | null, exif?: ArrayBuffer | null) => ArrayBuffer;

declare const latent: {
  engineInit: typeof engineInit;
  engineStatus: typeof engineStatus;
  engineCapabilities: typeof engineCapabilities;
  renderSample: typeof renderSample;
  memoryReport: typeof memoryReport;
  exportLog: typeof exportLog;
  openSession: typeof openSession;
  setParams: typeof setParams;
  render: typeof render;
  regrade: typeof regrade;
  gradeRgba8: typeof gradeRgba8;
  renderProgress: typeof renderProgress;
  cancelRender: typeof cancelRender;
  takeFrame: typeof takeFrame;
  frameSize: typeof frameSize;
  closeSession: typeof closeSession;
  trimPool: typeof trimPool;
  solve: typeof solve;
  sceneLatitude: typeof sceneLatitude;
  renderDI: typeof renderDI;
  exportDng: typeof exportDng;
  encodeJpeg444: typeof encodeJpeg444;
  exportCube: typeof exportCube;
  probeImage: typeof probeImage;
  prepare: typeof prepare;
  openSessionLinear: typeof openSessionLinear;
  inspectPrepared: typeof inspectPrepared;
  releasePrepared: typeof releasePrepared;
  probeRaw: typeof probeRaw;
  prepareRaw: typeof prepareRaw;
};
export default latent;
