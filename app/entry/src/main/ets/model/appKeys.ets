/**
 * 做什么：全应用跨模块 `AppStorage` 键名唯一真相源。
 * 依赖谁：无（纯 TypeScript 常量与纯函数，禁止 `@kit.*` 导入，Node 可直接单测）。
 * 被谁用：entryability/EntryAbility、services/*、components/GlassTopBar、
 *         viewmodels/*、pages/*。
 *
 * 规矩：
 * - ArkTS 1.1 不支持 `as const` 与无类型对象字面量，故用显式 `interface + const`；
 * - 键字符串是进程内跨模块契约（且部分被测试/日志引用），已发布键名不可随意改写。
 */

export interface AppKeyMap {
  /** 本机是否具备官方 HDS 沉浸材质（EntryAbility 探测写入）。 */
  readonly HAS_IMMERSIVE: string;
  /** HDS 探测到的系统材质种类数（-1 = 未知/失败）。 */
  readonly MATERIAL_TYPES: string;
  /** 底部导航/手势安全区高度（vp）。 */
  readonly SAFE_BOTTOM_VP: string;
  /** 顶部状态栏高度（vp）。 */
  readonly STATUS_BAR_VP: string;
  /** 顶部挖孔避让高度（vp）。 */
  readonly CUTOUT_TOP_VP: string;
  /** 左侧挖孔避让宽度（vp）。 */
  readonly CUTOUT_LEFT_VP: string;
  /** 沉浸全屏（隐藏系统状态栏与底部导航指示条）。 */
  readonly IMMERSIVE_FULLSCREEN: string;
  /** 外部入口（图库分享 / 打开方式 / 内置样张）待处理的图片 URI。 */
  readonly PENDING_IMAGE_URI: string;
  /** 待处理图片的来源标识（'share' | 'open'）。 */
  readonly PENDING_IMAGE_SOURCE: string;
  /** 市场材料顺序/显隐配置版本号。 */
  readonly MARKET_REV: string;
  /** 市场页内详情/配置面板是否打开（系统返回键拦截用）。 */
  readonly MARKET_PANEL_OPEN: string;
  /** 存储页清理后自增版本号，设置页入口行据此重算大小。 */
  readonly STORAGE_REV: string;
  /** 输入色彩空间变更版本号，驱动编辑器重建会话。 */
  readonly INPUT_SPACE_REV: string;
  /** 当前输入色彩空间 id（sRGB / DisplayP3 / AdobeRGB / ProPhotoRGB）。 */
  readonly INPUT_SPACE: string;
  /** 胶片边框与日期背印总开关。 */
  readonly EXPERIMENTAL_UI: string;
  /** 三档导入上限（memory | standard | original）。 */
  readonly IMPORT_LIMIT: string;
  /** 导入保留原图旧布尔开关镜像（与 IMPORT_LIMIT 同步）。 */
  readonly IMPORT_ORIGINAL: string;
  /** 允许高像素（24MP）导出开关。 */
  readonly ALLOW_24MP: string;
  /** 编辑器分屏缩略图带显隐开关。 */
  readonly SHOW_SPLIT_STRIP: string;
  /** 导出同时在应用内保留调试副本开关。 */
  readonly KEEP_EXPORT_COPY: string;
  /** 导出同时保存参数卡开关。 */
  readonly CARD_ON_EXPORT: string;
  /** 编辑器材料卡片实时预览开关。 */
  readonly LIVE_CARDS: string;
  /** 引擎是否支持边框/背印能力。 */
  readonly FRAME_SUPPORTED: string;
  /** 当前编辑器源图实际缓冲位深（8 / 16）。 */
  readonly BUFFER_BITS: string;
  /** 原生 JPEG 4:4:4 编码开关（默认开）。 */
  readonly NATIVE_JPEG: string;
  /** 模拟渲染标志（仅自动化启动参数写入）。 */
  readonly MOCK_RENDER: string;
  /** 首页批量删除的项目 id 列表（逗号分隔）。 */
  readonly DELETED_PROJECT_IDS: string;
  /** 首页跳转编辑器期间的教程状态信号。 */
  readonly TOUR_EDITOR_OPENING: string;
  /** 教程从编辑器切回市场页签的信号。 */
  readonly TOUR_GO_MARKET: string;
  /** 当前编辑器打开的项目 id。 */
  readonly EDITOR_PROJECT_ID: string;
  /** 市场页「套用到当前照片」待消费的配方 id。 */
  readonly PENDING_PRESET_APPLY: string;
  /** 当前应用皮肤 id。 */
  readonly THEME_ID: string;
}

export const APP_KEY: AppKeyMap = {
  HAS_IMMERSIVE: 'hasImmersive',
  MATERIAL_TYPES: 'materialTypes',
  SAFE_BOTTOM_VP: 'safeBottomVp',
  STATUS_BAR_VP: 'statusBarVp',
  CUTOUT_TOP_VP: 'cutoutTopVp',
  CUTOUT_LEFT_VP: 'cutoutLeftVp',
  IMMERSIVE_FULLSCREEN: 'immersiveFullscreen',
  PENDING_IMAGE_URI: 'pendingImageUri',
  PENDING_IMAGE_SOURCE: 'pendingImageSource',
  MARKET_REV: 'marketRev',
  MARKET_PANEL_OPEN: 'marketPanelOpen',
  STORAGE_REV: 'storageRev',
  INPUT_SPACE_REV: 'inputSpaceRev',
  INPUT_SPACE: 'inputSpace',
  EXPERIMENTAL_UI: 'experimentalUi',
  IMPORT_LIMIT: 'importLimit',
  IMPORT_ORIGINAL: 'importOriginal',
  ALLOW_24MP: 'allow24mp',
  SHOW_SPLIT_STRIP: 'showSplitStrip',
  KEEP_EXPORT_COPY: 'keepExportCopy',
  CARD_ON_EXPORT: 'cardOnExport',
  LIVE_CARDS: 'liveCards',
  FRAME_SUPPORTED: 'frameSupported',
  BUFFER_BITS: 'bufferBits',
  NATIVE_JPEG: 'nativeJpeg',
  MOCK_RENDER: 'mockRender',
  DELETED_PROJECT_IDS: 'deletedProjectIds',
  TOUR_EDITOR_OPENING: 'tourEditorOpening',
  TOUR_GO_MARKET: 'tourGoMarket',
  EDITOR_PROJECT_ID: 'editorProjectId',
  PENDING_PRESET_APPLY: 'pendingPresetApply',
  THEME_ID: 'themeId'
};

/** 市场材料顺序镜像键（按材料类别区分）。 */
export function marketOrderKey(kind: string): string {
  return `market_order_${kind}`;
}

/** 市场材料隐藏集合镜像键（按材料类别区分）。 */
export function marketHiddenKey(kind: string): string {
  return `market_hidden_${kind}`;
}
