/**
 * 做什么：**液态玻璃的唯一出口**（设计文档 §2.1）。
 *
 * 「液态玻璃」在这份代码里只指两种东西，不许混用：
 * 1. `@kit.UIDesignKit` 的官方沉浸材质（`hdsMaterial` IMMERSIVE + EXQUISITE）——
 *    **只有** `HdsNavigation.titleBar` 与 `HdsTabs.barFloatingStyle` 能用；
 * 2. 官方材质拿不到时的兜底模糊 —— 白色描边的 `COMPONENT_THICK` + 随皮肤的兜底底色。
 *
 * 之所以必须收成一处：审计（设计文档 §0）数出 5 种玻璃写法、4 种底色 alpha
 * （0.30 / 0.34 / 0.55 / 0.92）。用户看到的就是「同一个 App 有时是真玻璃、有时是黑条」。
 *
 * 规矩：页面里**禁止**直接写 `backgroundBlurStyle` / `backgroundEffect` / `BlurStyle.*`；
 * 只传 kind 进来。门禁脚本 `check-ui-compliance.py` 规则 10 会拦。
 *
 * ★ v0.57.2 口径（`design/18 §1.4`）：`overlay` 档兜底底色**跟随皮肤**
 *   （`glassFillColor('overlay')` 读当前皮肤 `DARK.bgRaised`）。固定深色底只留给
 *   `DARK.overlay` 的全屏压暗遮罩与照片标注，页面内浮层/菜单/提示不得再写死深色。
 *
 * ★ v0.59.4 新增 `acrylic`（亚克力）档：**只给照片上的三颗浮钮/徽标用**
 *   （`S2Editor#statsButton / splitToggle / materialHelpBadge`）。
 *   单层 `backgroundEffect`（模糊 + 半透染色），**禁止**再叠 `backgroundColor`
 *   —— 双层染色是 0.58.1 被驳回的「灰泥圆」根因。参数见 `acrylicFill()`。
 *   **v0.59.8 起染色固定为 `DARK.stage@0.70`（四皮肤同一块板）**，不再按皮肤
 *   `bgRaised` 走；理由见 `ACRYLIC_ALPHA` 上方注释（浅色皮肤压暗照片 = 硬白贴纸）。
 *
 * 依赖谁：theme/tokens（DARK / RADIUS）。
 * 被谁用：pages/MainPage.ets、pages/S2Editor.ets、pages/S7Market.ets、components/*。
 */
import { hdsMaterial } from '@kit.UIDesignKit';
import { DARK } from './tokens';
import { currentThemeId, isDarkTheme } from './active';

export type GlassKind = 'titleBar' | 'tabBar' | 'capsule' | 'panel' | 'badge' | 'roundBtn' | 'overlay' | 'acrylic';

/**
 * `#RRGGBB` → `rgba(r,g,b,a)`：玻璃描边/高光要按当前皮肤的主文字色算 alpha。
 * 输入只接受 6 位 hex（本文件调用点是 `DARK.textPrimary` / `DARK.bgRaised`），与 EdgeFade 同算法。
 */
function withAlphaLocal(hex: string, alpha: number): string {
  const r = Number.parseInt(hex.substring(1, 3), 16);
  const g = Number.parseInt(hex.substring(3, 5), 16);
  const b = Number.parseInt(hex.substring(5, 7), 16);
  return `rgba(${r},${g},${b},${alpha})`;
}

/**
 * 兜底玻璃的底色：**一个值**（设计文档 §3 / 设计文档 §2.1 规则 1）。
 * 0.92 那个不透明档是 v0.47 为了「别透出照片」临时加的，v0.54 起作废 ——
 * 胶囊与底栏同一透明度，磨砂交给材质/模糊。
 *
 * ★ 必须每次现读 `DARK.glassFill`：模块级常量会在切皮肤后变成旧皮的颜色。
 */
export function glassFill(): string {
  return DARK.glassFill;
}

/**
 * 面板/圆钮的描边（`DARK.glassBorder`，6% 主文字色；浅色两档在 palettes 里是 10%），随皮肤。
 * 描边色一共三档，**不要混用**，分档理由各不相同：
 * - `glassBorder()`（本函数，6%）：面板 / 圆钮 —— 面积大，收边轻一点就够；
 * - `glassBorderLit()`（18%）：胶囊 / 底栏 —— 黑底上 6% 等于没有边；
 * - `glassBorderBadge()`（36%）：18vp 小圆徽标 —— 18% 在这么小的圆上仍看不出边。
 * 尺寸越小、底下越不可控，收边越要重。
 */
export function glassBorder(): string {
  return DARK.glassBorder;
}

/** 胶囊/底栏：深色皮肤用 18% 白，浅色皮肤用 18% 墨，保证两种底上都能看出边。 */
export function glassBorderLit(): string {
  return withAlphaLocal(DARK.textPrimary, 0.18);
}

/**
 * 小圆徽标的收边强度：18% 是胶囊的下限，但 18vp 的小圆靠 18% 仍然看不见
 * （线性模型值四皮肤 1.32–1.63:1，真机未单独测 18% 档）。0.36 复刻 0.59.5 之前手写 0.28 白的强度，
 * 且随皮肤（深色=亮环，浅色=墨环）：负片 2.95 / 暗袋 2.87 / 校样 2.03 / 灯箱 2.06
 * （取 `bgBase`/`bgSurface`/`bgRaised` 三底最小值，由 `check-ui-compliance.py` rule 21 守；
 * 该门槛 2.0 低于 design/18 的 3:1 装饰线门槛，是明确接受的取舍，门禁只防回退）。
 * 为什么不直接加大到 0.5：浅色皮肤上会变成一圈很重的灰边，观感像脏了。
 */
export const BADGE_RING_ALPHA = 0.36;
export function glassBorderBadge(): string {
  return withAlphaLocal(DARK.textPrimary, BADGE_RING_ALPHA);
}

/** 有内容压在玻璃上时需要更实的底（顶栏兜底使用）。 */
export function glassFallbackBg(): string {
  return DARK.glassFallback;
}

/**
 * `overlay` 档深色皮肤两色（design/18 §1.4 冻结，原 S7Market 页内私有实现等价迁入）：
 * 有材质半透 0.55、无材质近实 0.92。浅色皮肤不再用固定深色 —— 底色取当前皮肤
 * `DARK.bgRaised`（有材质 0.72 / 无材质 0.92），见 `glassFillColor()`。
 * （旧常量 `GLASS_OVERLAY_FILL_LIT_LIGHT = 'rgba(24,24,26,0.72)'` 自 v0.57.2 起作废。）
 */
export const GLASS_OVERLAY_FILL_LIT = 'rgba(24,24,26,0.55)';
export const GLASS_OVERLAY_FILL_DARK = 'rgba(20,20,22,0.92)';

/** 官方沉浸材质的形状（ArkTS 不允许无类型对象字面量，所以显式声明）。 */
export interface HdsGlassMaterial {
  readonly materialType: hdsMaterial.MaterialType;
  readonly materialLevel: hdsMaterial.MaterialLevel;
}

/**
 * 亚克力档参数（v0.59.4 引入，**v0.59.8 改为固定深色板**，`design/18 §1.3/§1.4` 冻结）：
 * **只给照片上的三颗浮钮/徽标**（`statsButton` / `splitToggle` / `materialHelpBadge`），
 * 其它任何地方不许用。
 *
 * ★ 为什么染色固定为 `DARK.stage` 而**不**随皮肤（v0.59.8，用户 2026-11-16「这种就比较突兀」）：
 * 0.59.4–0.59.7 用的是「本皮肤 `bgRaised` @ 0.80」。照片的明暗是随机的，而 `bgRaised`
 * 极性跟着皮肤走 —— 浅色皮肤（校样 #FDFBF6 / 灯箱 #FBFDFF）压在**暗照片**上是
 * **12.67:1 的硬白圆**，深色皮肤压在**亮照片**上是 8.98:1 的硬黑圆。一半场合必然硬撞，
 * 且**一个常量调不了两个方向**（深色降 alpha 对、浅色降 alpha 反而更白）。
 *
 * 固定深板（`DARK.stage` #0F0F11 @ 0.70，四皮肤同一块）后，盘面 vs 照片：
 *   纯白 7.22 / 浅天 6.71 / 中灰 3.29 / 暗山 1.59 / 纯黑 1.06 / 亮黄 5.95
 *   用户截图实测：天空 4.62 → **2.35**，暮色 5.89 → **1.90**
 * 最坏值 12.67 → 7.22（-43%）。
 *
 * ★ 为什么 alpha 是 0.70（过线且留得下余量的最低档）：
 *
 * | alpha | 主字 overlayText | 次字 overlayText@0.66 | 选中 accent | 盘 vs 纯白 |
 * |---|---|---|---|---|
 * | 0.66 | 4.87 | 3.09 | **2.87 ✗** | 6.19 |
 * | 0.68 | 5.26 | 3.30 | 3.10（余量 0.10） | 6.68 |
 * | **0.70** | **5.68** | **3.48** | **3.35（余量 0.35）** | **7.22** |
 *
 * 0.66 时 `accent` 2.87 跌破 3.0（选中态不合格）；0.68 的 3.10 只高出门槛 0.10，
 * **没有余量**（真机抗锯齿会吃掉这一点）；0.72 只让盘面更突兀（7.80）。
 * 取 0.70：`accent` 3.35 留 0.35 余量。**alpha 不许低于 0.70**，
 * 调它必须重跑 `qa_tmp/acrylic-final-probe.py`。
 *
 * ★ 字形为什么用 `overlayText` 家族而**不**用 `textPrimary`：
 * 板是固定的深色，字也必须固定浅色；`overlayText` / `overlayTextDim` 在四套皮肤里
 * **本来就是浅色**（tokens.ets 注释：「四档都是浅色，不随深浅反转」），正是为
 * 「压在照片/遮罩上」准备的。四皮肤最差值：主字 5.68、次字 3.48、选中 3.35，全 PASS。
 * 若仍用 `textPrimary`，浅色皮肤会得到**深墨字压深板**（对比度崩掉）。
 *
 * ★ 选中态由**盘面**承担，不能只染字形：
 * 只把字形染成 `accent` 时，琥珀 vs 板面最差 3.35，**低于未选中次字形的 3.48** ——
 * 选中反而更弱（正是用户反复驳回的「选中不明显」）。所以选中 = 实心 `DARK.accent` 盘
 * + `DARK.onAccent` 字形（9.12:1，与照片无关），沿用 §1.3 药丸选中态反转律。
 *
 * 单层：`backgroundEffect` 自己带 `color` 染色，页面**不许**再叠 `backgroundColor`
 * —— 双层染色就是 0.58.1 那颗「灰泥圆」的成因。
 *
 * 关于描边：hairline 压任意照片**无法**用数值保证 3:1，所以描边只负责「收边」。
 * 固定板有一个皮肤染色方案没有的**自校正**特性：盘越融进照片（P 小），环也越弱；
 * 盘越突兀（P 大），环反而越亮（纯白 3.74 / 纯黑 2.53）。这一条真机验收，
 * 不写进对比度结论。
 */
export const ACRYLIC_RADIUS = 20;
export const ACRYLIC_SATURATION = 1.4;
export const ACRYLIC_BRIGHTNESS = 1.04;
/** 板面不透明度下限 0.70：0.66 时选中 `accent` 掉到 2.87，0.68 的 3.10 没有余量。见上方表。 */
export const ACRYLIC_ALPHA = 0.7;
/** 未选中字形 = `overlayText` 按此 alpha 压到板面（四皮肤最差 3.48，图形门槛 3.0）。 */
export const ACRYLIC_DIM_ALPHA = 0.66;
/** 未选中描边 = `overlayText` 按此 alpha（只收边，不承诺 3:1）。 */
export const ACRYLIC_RIM_ALPHA = 0.3;

/**
 * 亚克力染色：`DARK.stage` 的 RGB + 0.70 alpha —— **四皮肤同值**（`stage` 的语义就是
 * 「不随皮肤漂移」，见 `theme/tokens.ets`），所以这里不需要按皮肤分支。
 * ★ 仍写成函数：与其它 kind 的取色方式保持一致，也便于将来换板色只改一处。
 */
export function acrylicFill(): string {
  return withAlphaLocal(DARK.stage, ACRYLIC_ALPHA);
}

/** 亚克力主字形（「!」、直方图三柱）：四皮肤都是浅色，与板面对比最差 5.68。 */
export function acrylicGlyph(): string {
  return DARK.overlayText;
}

/** 亚克力未选中字形（分屏双柱）：`overlayText` @ 0.66，与板面对比最差 3.48。 */
export function acrylicGlyphDim(): string {
  return withAlphaLocal(DARK.overlayText, ACRYLIC_DIM_ALPHA);
}

/** 亚克力选中态：**实心** `DARK.accent` 盘（不透明，压任意照片 1.43–9.74，与板无关）。 */
export function acrylicSelectedFill(): string {
  return DARK.accent;
}

/**
 * 亚克力**选中态**的 `backgroundEffect` 参数：染色是不透明的 `DARK.accent`，
 * 所以模糊半径已无意义（`color` 完全不透明，底下照片透不过来），保留同一组参数只为
 * 「选中/未选中走同一个机制」，避免页面写 `backgroundColor` 触发双层染色禁令。
 * 选中环用实色 `DARK.accent`（见 `S2Editor#splitToggle`）。
 */
export function acrylicSelectedEffect(): BackgroundEffectOptions {
  return {
    radius: ACRYLIC_RADIUS,
    saturation: ACRYLIC_SATURATION,
    brightness: ACRYLIC_BRIGHTNESS,
    color: acrylicSelectedFill()
  };
}

/** 亚克力选中态字形：`DARK.onAccent` 压在实心琥珀盘上 = 9.12:1，与照片无关。 */
export function acrylicSelectedGlyph(): string {
  return DARK.onAccent;
}

/** 官方沉浸材质：能拿到就必须用这一份（参数从此不再在页面里出现）。 */
export const HDS_GLASS_MATERIAL: HdsGlassMaterial = {
  materialType: hdsMaterial.MaterialType.IMMERSIVE,
  materialLevel: hdsMaterial.MaterialLevel.EXQUISITE
};

/**
 * 兜底模糊的模糊档：胶囊/面板/徽标/圆钮统一 `COMPONENT_THICK`。
 * `overlay`（悬浮在内容上的菜单/条/弹层/提示）按本机有没有官方材质分两档：
 * 有材质 `COMPONENT_THICK`，无材质 `COMPONENT_ULTRA_THICK` 顶到底色的透明度不足
 * （设计文档 §1.4；`withMaterial` 由页面传 `hasImmersive`，与 `glassTitleBar` 同惯例）。
 * ★ 皮肤无关：这里只按 kind / 有无官方材质选档，不读色板，切皮肤不需要重算。
 */
export function glassBlur(kind: GlassKind, withMaterial?: boolean): BlurStyle {
  switch (kind) {
    case 'titleBar':
    case 'tabBar':
      // 这两处由 HDS 材质负责；没有材质时由页面给不透明底色（`glassTitleBar` 的兜底），
      // 再叠一层模糊只会发灰。
      return BlurStyle.NONE;
    case 'overlay':
      return withMaterial ? BlurStyle.COMPONENT_THICK : BlurStyle.COMPONENT_ULTRA_THICK;
    case 'acrylic':
      // 亚克力走 `backgroundEffect`（自带 radius/saturation/brightness/color 四量），
      // 与 `backgroundBlurStyle` 二选一；这里返回 NONE 表示「不要再叠一层 BlurStyle」。
      return BlurStyle.NONE;
    default:
      return BlurStyle.COMPONENT_THICK;
  }
}

/**
 * 兜底玻璃的底色：其它 kind 都是唯一一份 `glassFill()`；
 * `overlay` **跟随皮肤**（design/18 §1.4）：
 * - 深色皮肤：有材质 0.55、无材质 0.92（固定深色，叠在暗底上对比度足够）；
 * - 浅色皮肤：取当前皮肤 `DARK.bgRaised` 的 RGB，有材质 0.72、无材质 0.92。
 *   浅色页面若用固定深底，合成后是中灰，浅色文字达不到 4.5:1。
 * ★ 必须函数内现读 `DARK.bgRaised`：模块级常量会冻结皮肤。
 */
export function glassFillColor(kind: GlassKind, withMaterial?: boolean): string {
  if (kind === 'overlay') {
    if (isDarkTheme(currentThemeId())) {
      return withMaterial ? GLASS_OVERLAY_FILL_LIT : GLASS_OVERLAY_FILL_DARK;
    }
    return withAlphaLocal(DARK.bgRaised, withMaterial ? 0.72 : 0.92);
  }
  if (kind === 'acrylic') {
    // 亚克力染色只走 `acrylicEffect()` 的 `color`，**不要**再拿来当 `backgroundColor`
    // （双层染色 = 0.58.1 的灰泥圆）。这里返回值只给「需要读色值做别的事」的场合。
    return acrylicFill();
  }
  return glassFill();
}

/**
 * 兜底模糊的参数（只有 `radius/saturation/brightness/color` 四个量，且只在这里写一次）。
 * `radius 34 / saturation 1.5 / brightness 1.04` 是 设计文档 §3 的数值：
 * `MainPage` 之前写的 36/1.45/1.05 与 `S2Editor` 的 36/1.45/1.05 都是手抄漂移，已作废。
 */
export function glassEffect(kind: GlassKind): BackgroundEffectOptions {
  if (kind === 'acrylic') {
    return {
      radius: ACRYLIC_RADIUS,
      saturation: ACRYLIC_SATURATION,
      brightness: ACRYLIC_BRIGHTNESS,
      color: acrylicFill()
    };
  }
  return {
    radius: 34,
    saturation: 1.5,
    brightness: 1.04,
    color: glassFill()
  };
}

/**
 * 描边**宽度**：除 `titleBar` / `tabBar` 为 0（不描边）外，其余 kind 统一 1px。
 * 这里只管宽度，**不管颜色**；颜色一律由 `glassBorderColor(kind)` 决定
 * （6% / 18% / 36% 三档，分档理由见该函数与 `glassBorder()`）。
 */
export function glassBorderWidth(kind: GlassKind): number {
  return kind === 'titleBar' || kind === 'tabBar' ? 0 : 1;
}

/**
 * 描边色：胶囊/底栏要能看出边（黑底上 6% 白等于没有），其余保持 6%。
 * `badge`（18vp 小圆）单独走 36%：18% 在这么小的圆上仍看不出来（见 `BADGE_RING_ALPHA`）。
 */
export function glassBorderColor(kind: GlassKind): string {
  if (kind === 'capsule' || kind === 'tabBar') return glassBorderLit();
  if (kind === 'badge') return glassBorderBadge();
  return glassBorder();
}

/**
 * 亚克力档的**未选中**描边色（v0.59.4 引入，v0.59.8 改口径）：
 * `DARK.overlayText @ ACRYLIC_RIM_ALPHA`（0.30），**不是** `glassBorder()` 的 6%。
 *
 * 为什么换：0.59.7 的 6% 主文字色环压照片只有 1.15–1.31:1，用户截图 4× 放大后
 * 可见「边缘只有 1px 抗锯齿过渡，等于没有边」—— 盘面直接硬切在照片上，像贴纸。
 * 换 0.30 `overlayText` 后环 vs 照片：纯白 3.74 / 浅天 3.38 / 亮黄 2.87 / 纯黑 2.53。
 *
 * 为什么不用实色：亚克力是**半透**的，实色描边会与模糊边叠成 0.58.1 那种「双圈」。
 * 30% 半透明只做收边，**不承诺** 3:1（深照片上盘本身已融进去，不需要强边）。
 * 选中态**不走这个函数** —— 选中是实心 `DARK.accent` 盘 + 实色琥珀环，见 `acrylicSelectedFill()`。
 */
export function acrylicBorderColor(): string {
  return withAlphaLocal(DARK.overlayText, ACRYLIC_RIM_ALPHA);
}

/** 「液」的那层光：上下渐变（顶部亮、中段收、底部透）。 */
export interface GlassSheen {
  readonly angle: number;
  readonly colors: Array<[string, number]>;
}

/**
 * 线性高光的唯一出口。为什么需要它：`backgroundEffect` 只负责「糊」，糊在黑底上
 * 与纯色没有区别；玻璃的观感来自**上沿那一圈反光 + 描边**，这两样在 ArkUI 里只能靠
 * 渐变叠层与描边色做出来，所以一并收在这里，页面不许自己写 `linearGradient`。
 */
export function glassSheen(kind: GlassKind): GlassSheen {
  // 深色皮肤用白光提亮，浅色皮肤换成墨色高光（白光压在纸面上看不见）。
  const dark = isDarkTheme(currentThemeId());
  if (kind === 'acrylic') {
    // 亚克力是**半透**压在照片上：再加一层白/黑高光会在照片上糊成一块塑料片。
    // 固定深板（v0.59.8）本身已经靠 0.70 的实度 + 模糊与照片分开，不需要高光补亮。
    return { angle: 180, colors: [['rgba(255,255,255,0.00)', 0.0], ['rgba(255,255,255,0.00)', 1.0]] };
  }
  if (kind === 'capsule' || kind === 'tabBar') {
    return {
      angle: 180,
      colors: dark
        ? [['rgba(255,255,255,0.16)', 0.0], ['rgba(255,255,255,0.05)', 0.45],
          ['rgba(255,255,255,0.00)', 1.0]]
        : [['rgba(0,0,0,0.10)', 0.0], ['rgba(0,0,0,0.04)', 0.45],
          ['rgba(0,0,0,0.00)', 1.0]]
    };
  }
  return dark
    ? { angle: 180, colors: [['rgba(255,255,255,0.06)', 0.0], ['rgba(255,255,255,0.00)', 1.0]] }
    : { angle: 180, colors: [['rgba(0,0,0,0.06)', 0.0], ['rgba(0,0,0,0.00)', 1.0]] };
}
