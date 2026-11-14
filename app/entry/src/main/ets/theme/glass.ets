/**
 * 做什么：**液态玻璃的唯一出口**（设计文档 §2.1）。
 *
 * 「液态玻璃」在这份代码里只指两种东西，不许混用：
 * 1. `@kit.UIDesignKit` 的官方沉浸材质（`hdsMaterial` IMMERSIVE + EXQUISITE）——
 *    **只有** `HdsNavigation.titleBar` 与 `HdsTabs.barFloatingStyle` 能用；
 * 2. 官方材质拿不到时的兜底模糊 —— 白色描边的 `COMPONENT_THICK` + 深色半透明底。
 *
 * 之所以必须收成一处：审计（设计文档 §0）数出 5 种玻璃写法、4 种底色 alpha
 * （0.30 / 0.34 / 0.55 / 0.92）。用户看到的就是「同一个 App 有时是真玻璃、有时是黑条」。
 *
 * 规矩：页面里**禁止**直接写 `backgroundBlurStyle` / `backgroundEffect` / `BlurStyle.*`；
 * 只传 kind 进来。门禁脚本 `check-ui-compliance.py` 规则 10 会拦。
 *
 * 依赖谁：theme/tokens（DARK / RADIUS）。
 * 被谁用：pages/MainPage.ets、pages/S2Editor.ets、pages/S7Market.ets、components/*。
 */
import { hdsMaterial } from '@kit.UIDesignKit';
import { DARK } from './tokens';

export type GlassKind = 'titleBar' | 'tabBar' | 'capsule' | 'panel' | 'badge' | 'roundBtn';

/**
 * 兜底玻璃的底色：**一个值**（设计文档 §3 / 设计文档 §2.1 规则 1）。
 * 0.92 那个不透明档是 v0.47 为了「别透出照片」临时加的，v0.54 起作废 ——
 * 胶囊与底栏同一透明度，磨砂交给材质/模糊。
 */
export const GLASS_FILL = 'rgba(20,20,22,0.34)';
/** 面板/徽标/圆钮的描边（唯一的一份白描边）。 */
export const GLASS_BORDER = 'rgba(255,255,255,0.06)';
/** 胶囊/底栏：黑底上 6% 白看不出边，抬到 18%。 */
export const GLASS_BORDER_LIT = 'rgba(255,255,255,0.18)';
/** 有内容压在玻璃上时需要更实的底（顶栏兜底使用，见 `GLASS_FALLBACK_BG`）。 */
export const GLASS_FALLBACK_BG = DARK.glassFallback;

/** 官方沉浸材质的形状（ArkTS 不允许无类型对象字面量，所以显式声明）。 */
export interface HdsGlassMaterial {
  readonly materialType: hdsMaterial.MaterialType;
  readonly materialLevel: hdsMaterial.MaterialLevel;
}

/** 官方沉浸材质：能拿到就必须用这一份（参数从此不再在页面里出现）。 */
export const HDS_GLASS_MATERIAL: HdsGlassMaterial = {
  materialType: hdsMaterial.MaterialType.IMMERSIVE,
  materialLevel: hdsMaterial.MaterialLevel.EXQUISITE
};

/** 兜底模糊的模糊档：胶囊/面板/徽标/圆钮统一 `COMPONENT_THICK`。 */
export function glassBlur(kind: GlassKind): BlurStyle {
  switch (kind) {
    case 'titleBar':
    case 'tabBar':
      // 这两处由 HDS 材质负责；没有材质时由页面给不透明底色（`glassTitleBar` 的兜底），
      // 再叠一层模糊只会发灰。
      return BlurStyle.NONE;
    default:
      return BlurStyle.COMPONENT_THICK;
  }
}

/**
 * 兜底模糊的参数（只有 `radius/saturation/brightness/color` 四个量，且只在这里写一次）。
 * `radius 34 / saturation 1.5 / brightness 1.04` 是 设计文档 §3 的数值：
 * `MainPage` 之前写的 36/1.45/1.05 与 `S2Editor` 的 36/1.45/1.05 都是手抄漂移，已作废。
 */
export function glassEffect(kind: GlassKind): BackgroundEffectOptions {
  return {
    radius: 34,
    saturation: 1.5,
    brightness: 1.04,
    color: GLASS_FILL
  };
}

/** 描边：胶囊/面板/徽标/圆钮统一 1px 白 6%；顶栏与底栏不描边。 */
export function glassBorderWidth(kind: GlassKind): number {
  return kind === 'titleBar' || kind === 'tabBar' ? 0 : 1;
}

/** 描边色：胶囊/底栏要能看出边（黑底上 6% 白等于没有），其余保持 6%。 */
export function glassBorderColor(kind: GlassKind): string {
  if (kind === 'capsule' || kind === 'tabBar') return GLASS_BORDER_LIT;
  return GLASS_BORDER;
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
  if (kind === 'capsule' || kind === 'tabBar') {
    return {
      angle: 180,
      colors: [['rgba(255,255,255,0.16)', 0.0], ['rgba(255,255,255,0.05)', 0.45],
        ['rgba(255,255,255,0.00)', 1.0]]
    };
  }
  return { angle: 180, colors: [['rgba(255,255,255,0.06)', 0.0], ['rgba(255,255,255,0.00)', 1.0]] };
}
