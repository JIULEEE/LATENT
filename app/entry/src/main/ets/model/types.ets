/**
 * 做什么：NAPI 返回 JSON 的类型化视图，以及参数对象。
 * 依赖谁：无。
 * 被谁用：engineService、EditorVM、S2Editor、单元测试。
 */

export interface InitReport {
  ok: boolean;
  stage?: string;
  create_ms?: number;
  warm_up_ms?: number;
  error?: string;
  capabilities?: Object;
}

export interface RenderTimings {
  convert_ms?: number;
  open_ms?: number;
  engine_ms?: number;
  render_wall_ms?: number;
  materialise_ms?: number;
  grade_ms?: number;
  total_ms?: number;
}

export interface RenderStripSpan {
  y0?: number;
  rows?: number;
}

export interface RenderStripRun {
  stage?: string;
  passes?: number;
  runs?: number;
  crossings?: number;
  plan?: RenderStripSpan[];
}

export interface RenderProgress {
  progress_id?: string;
  stage?: string;
  pct?: number;
  strips?: RenderStripRun[];
}

export interface RenderReport {
  ok: boolean;
  stage?: string;
  status?: number;
  tier?: string;
  width?: number;
  height?: number;
  elapsed_ms?: number;
  reprint?: number;
  total_bytes?: number;
  rgba_path?: string;
  log_path?: string;
  /** 'rendered' = 引擎刚出的新帧；'cache' = 调色快路径复用了缓存的 16bit 帧。 */
  cache?: string;
  /** 调色那一趟的耗时（没有调色时为 0）。 */
  grade_ms?: number;
  /** 调色用的 16bit 缓存文件（之后撤销/改滑杆可以只重跑调色）。 */
  source_path?: string;
  /** v0.47.5：分阶段耗时（convert/open/engine/materialise/grade）。 */
  timings?: RenderTimings;
  /** v0.47.5：引擎进度快照；strips 非空即走了分段（striped）路径。 */
  progress?: RenderProgress;
  error?: string;
}

export interface MemoryReport {
  total_bytes?: number;
  audit?: Object;
}

export interface RenderParams {
  input_color_space: string;
  output_color_space: string;
  film_stock: string;
  print_stock: string;
  /** v0.47：旁路负片成像（曲线/颗粒/光晕/耦合），印相/相纸/边框照常。 */
  film_bypass?: boolean;
  preview_long_edge: number;
  // 可选：打印/冲洗层的显影参数。编辑器按每支胶片的默认值下发，
  // 预览会话也必须下发，否则 27 张缩略图共用引擎默认值 → 看起来「没什么区别」。
  grain_active?: boolean;
  grain_amount?: number;
  grain_sublayers_active?: boolean;
  halation_active?: boolean;
  halation_amount?: number;
  halation_boost_ev?: number;
  /**
   * 镜头彩色滤镜（SHOOT 层，`params.cpp` 的 `camera_filter`）：'' = 无，其余为
   * `camera_filters.hpp` 的 Wratten 名（w8/w11/w12/w15/w21/w25/w47/w58）。
   * 只有样张矩阵用它；编辑器目前不暴露这组 UI。
   */
  camera_filter?: string;
  /**
   * 片门/边框（SHOOT 层）：`overscan_active` + `overscan_format`（id 必须与
   * `FRAME_FORMATS` 与引擎 `overscan_format` 枚举名逐字一致）。
   * 只给「边框」页签的缩略图用——把当前照片真实套进每个片门渲一张。
   */
  overscan_active?: boolean;
  overscan_format?: string;
  /** 135 半格双帧（仅 `overscan_format = '135_half'` 合法）：同一张照片印两格。 */
  overscan_pair?: boolean;
}

/** openSession 的回包：token 之后所有调用都要带上。 */
export interface OpenReport {
  ok: boolean;
  stage?: string;
  error?: string;
  token?: string;
  width?: number;
  height?: number;
  open_ms?: number;
  caps?: string;
}

/** setParams 的回包。`invalidated` 是引擎说的"哪一层坏了"：print | shoot。 */
export interface SetParamsReport {
  ok: boolean;
  stage?: string;
  error?: string;
  param?: string;
  applied?: string[];
  invalidated?: string;
  ms?: number;
}

/** spk_solve 的回包。`result` 是引擎原样给出的嵌套对象。 */
export interface SolvedParams {
  print_exposure?: number;
  m_filter_shift?: number;
  y_filter_shift?: number;
  preflash_exposure?: number;
}

export interface EvByMethod {
  spot?: number;
  average?: number;
  manual?: number;
}

export interface SolveResult {
  solved_params?: SolvedParams;
  exposure_ev_by_method?: EvByMethod;
}

export interface SolveReport {
  ok: boolean;
  stage?: string;
  error?: string;
  target?: string;
  ms?: number;
  result?: SolveResult;
}

/**
 * FR-14 / RFC-023：`spk_scene_latitude` 的返回。
 * 只声明界面用到的字段——引擎还给了 ramp / 直方图 / 斜率，v0.16.1 的按钮不画图，
 * 所以不把它们搬进类型（少一份要跟着引擎改的声明）。
 * 键名以 `engine/src/pipeline/engine.cpp:2140-2192` 的 JSON 为准。
 */
export interface LatitudeDelta {
  scene_latitude_active?: boolean;
  scene_latitude_norm?: string;
  scene_latitude_highlight_knee?: number;
  scene_latitude_highlight_room?: number;
  scene_latitude_shadow_knee?: number;
  scene_latitude_shadow_room?: number;
  scene_latitude_rolloff?: number;
  scene_latitude_max_lift?: number;
}

export interface LatitudeFitSide {
  on?: boolean;
  pull_back?: number;
  room?: number;
  knee?: number;
}

export interface LatitudeFitIssue {
  code?: string;
  side?: string;
  message?: string;
}

export interface LatitudeFit {
  valid: boolean;
  issues?: LatitudeFitIssue[];
  warnings?: LatitudeFitIssue[];
  highlight?: LatitudeFitSide;
  shadow?: LatitudeFitSide;
  /** 只在 `valid` 时存在：可以直接喂给 `setParams` 的那 8 个键。 */
  params_delta?: LatitudeDelta;
}

export interface LatitudeMedium {
  shadow_ev: number;
  highlight_ev: number;
  latitude_stops: number;
}

export interface LatitudeScene {
  norm?: string;
  samples?: number;
  p1?: number;
  p99?: number;
  p99_9?: number;
}

export interface SceneLatitudeResult {
  medium?: LatitudeMedium;
  scene?: LatitudeScene;
  fit?: LatitudeFit;
}

export interface SceneLatitudeReport {
  ok: boolean;
  stage?: string;
  error?: string;
  ms?: number;
  result?: SceneLatitudeResult;
}

/**
 * FR-15：「DI 的 `engine` 字段」——引擎 `spk_render_digital_intermediate` 原样回的 JSON
 * （`pipeline/engine.cpp:1712-1718`，只有这三个键；不写索引签名，ArkTS 不支持）。
 */
export interface DiEngineReport {
  encoding?: string;
  primaries?: string;
  printing_density_paper?: string;
}

/**
 * FR-15：`renderDI` 的返回。`mean_code` 是落盘时顺手统计的三通道平均 Cineon 码
 * （0..1 的 float），用来证明文件里装的是对数码而不是显示图。
 */
export interface DiReport {
  ok: boolean;
  stage?: string;
  status?: number;
  width?: number;
  height?: number;
  bytes?: number;
  path?: string;
  elapsed_ms?: number;
  mean_code?: number[];
  engine?: DiEngineReport;
  error?: string;
}

/** FR-15：`exportCube` 的返回。`first` 是第一个格点，用来和引擎读数对照。 */
export interface CubeReport {
  ok: boolean;
  stage?: string;
  status?: number;
  stock?: string;
  size?: number;
  bytes?: number;
  path?: string;
  first?: number[];
  error?: string;
}

/**
 * FR-20：单行注释里说清楚「这张 TIFF 能不能进」的结果。
 * `dynamicRange` 是 `linear`（16bit 线性光）或 `sdr8`；`reason` 拒绝时是原文，
 * 形如 `tag 322 (TileWidth): tiled TIFF is not supported (strip-based only)`。
 */
export interface ProbeReport {
  ok: boolean;
  width?: number;
  height?: number;
  channels?: number;
  bitDepth?: number;
  dynamicRange?: string;
  compression?: number;
  photometric?: number;
  predictor?: number;
  reason?: string;
}

/** 16bit 保真自证：缓冲前几个像素的码值与浮点值。 */
export interface TiffTrace {
  codes: number[];
  floats: number[];
}

/**
 * FR-20：`prepare` 的返回。`token` 指向 native 里那份 0..1 线性 float 缓冲，
 * `previewPath` 只是给 UI 看的 8bit 预览（不是引擎输入）。
 * `bufferBits` 是「跑一遍往返验证后」缓冲真正保住的位数，不写死。
 */
export interface TiffPrepareReport {
  ok: boolean;
  stage?: string;
  token?: string;
  width?: number;
  height?: number;
  fileBits?: number;
  bufferBits?: number;
  dynamicRange?: string;
  gamut?: string;
  levels?: number;
  scaled?: number;
  previewPath?: string;
  previewBytes?: number;
  trace?: TiffTrace;
  reason?: string;
  error?: string;
}

/** FR-20：读回 native 缓冲（验收用）。`codes` 与 `floats` 必须互相符合。 */
/**
 * FR-20b / M7：RAW（LibRaw）头部探测结果。
 *
 * `cfa` 是数字（0=RGGB 1=BGGR 2=GRBG 3=GBRG，-1=非 2x2 Bayer 如 X-Trans / 线性 DNG）；
 * `cfaPattern` 是同一个值的人读形式，UI 上直接用后者。
 * `bitDepth` 报的是**传感器**位深（12/14/16），不是缓冲位深。
 */
export interface RawProbeReport {
  ok: boolean;
  width?: number;
  height?: number;
  rawWidth?: number;
  rawHeight?: number;
  bitDepth?: number;
  cfa?: number;
  cfaPattern?: string;
  whiteLevel?: number;
  blackLevel?: number;
  make?: string;
  model?: string;
  decoder?: string;
  libraw?: string;
  lossyDng?: boolean;
  reason?: string;
}

/**
 * FR-20b / M7：`prepareRaw` 的返回。字段与 TiffPrepareReport 完全同形（两条路最后都落
 * 同一个 PreparedSlot），多一个 `halfSize`：LibRaw 的半尺寸解码（bayer 隔行取样）
 * 与后级 `box_downscale` 的 `scaled` 是两件事，UI 的提示文案要分开说。
 */
export interface RawPrepareReport extends TiffPrepareReport {
  halfSize?: number;
}

export interface InspectReport {
  ok: boolean;
  width?: number;
  height?: number;
  fileBits?: number;
  bufferBits?: number;
  gamut?: string;
  levels?: number;
  codes?: number[];
  floats?: number[];
  reason?: string;
}

export const LIVE_PARAMS: RenderParams = {
  input_color_space: 'sRGB',
  output_color_space: 'sRGB',
  film_stock: 'kodak_portra_400',
  print_stock: 'kodak_portra_endura',
  preview_long_edge: 1600
};
