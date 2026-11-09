/**
 * 做什么：首页 / 市场 / 设置三页列表末尾的「沉浸尾巴」，**同时是底栏几何的唯一来源**。
 *
 * 为什么需要它（v0.30.3）：胶囊浮在列表上，列表底部原来只留 padding 的空档。滚到最底时
 * 最后一行正好停在胶囊上沿，胶囊下方到屏幕底就成了一块和内容无关的死黑（用户 2026-11-05 截图圈出）。
 * 现在末尾是一条等高的品牌尾巴：最后一行停在胶囊上方，胶囊下沿到手势条之间露一行字。
 *
 * ★ v0.35.3 几何重算（模拟器 1276×2848，1vp = 3.5px；用户 m14761 更正：**条高不变、只贴底**）：
 *   胶囊高 `TAB_BAR_HEIGHT` = 56vp（v0.35.1 把它误减到 28，v0.35.3 恢复）；
 *   胶囊下沿 = 屏底 − (`TAB_BAR_LIFT` 8 + `safeBottomInset()` 28) = 126px = 36vp；
 *   胶囊顶   = 屏底 − `tabBarReserve()` 92vp = 2848 − 322 = **2526px**；
 *   最后一行停在胶囊顶 − `TAIL_BREATH` 8vp ⇒ 尾巴总高 = 92 + 8 = **100vp**（350px）。
 *   品牌字落在**胶囊下沿（2722）与手势条可见条（顶 ≈ 2800）之间**：
 *     字底 = 屏底 − (`safeBottomInset()` − 10) = 2848 − 63 = 2785px，
 *     字顶 = 2785 − 45 = 2740px ⇒ 距胶囊下沿 18px、距手势条 15px，两头都不压。
 *
 * v0.35.1 的两个缺陷（`测试报告` §5.3：尾巴文字与胶囊重叠 17px、页尾多约 44vp
 * 空白）根因同一个：尾巴仍按旧 56vp 胶囊写死的 108vp，胶囊却被减到 28vp。
 * ⇒ **条高 / 下沿距一变，`GLASS_TAIL_HEIGHT` 与文字下沿必须跟着重算**，别再写死。
 *
 * 依赖谁：theme/tokens、components/GlassTopBar（`safeBottomInset` / `GLASS_BAR_BOTTOM_MIN`）。
 * 被谁用：pages/S1Home.ets、pages/S7Market.ets、pages/S6Settings.ets；
 *         常量被 pages/MainPage.ets（条高 / 抬升）、pages/S7Market.ets（`TAB_BAR_RESERVE`）读。
 */
import { DARK, FONT_FAMILY, TYPE } from '../theme/tokens';
import { GLASS_BAR_BOTTOM_MIN, safeBottomInset } from './GlassTopBar';

/** 底栏胶囊条高（vp）：`pages/MainPage.ets` 的 `.barHeight()` 直接用它，别再写第二份。 */
export const TAB_BAR_HEIGHT = 56;
/**
 * 胶囊下沿到安全区顶的距离（vp）：对齐 GlintPlayer `DlnaControlBar.ets:167` 的 `safeBottom + 8`。
 * 用户 m14761 要「tab 距离底部的高度减半」——减的是这个 16 → 8，不是条高。
 */
export const TAB_BAR_LIFT = 8;
/** 列表最后一行与胶囊顶之间留的呼吸（vp）。 */
export const TAIL_BREATH = 8;
/**
 * 列表末尾要让出的总高度（vp）= 胶囊让位 + 呼吸 = 56 + 8 + 28 + 8 = 100。
 * 用 `GLASS_BAR_BOTTOM_MIN` 而不是直接写 28：`safeBottomInset()` 的下限就是它。
 */
export const GLASS_TAIL_HEIGHT = TAB_BAR_HEIGHT + TAB_BAR_LIFT + GLASS_BAR_BOTTOM_MIN + TAIL_BREATH;

/** 胶囊顶到屏幕底的距离（vp）：列表底部让位、详情面板/提示条的底部 padding 都读它。 */
export function tabBarReserve(): number {
  return TAB_BAR_HEIGHT + TAB_BAR_LIFT + safeBottomInset();
}

@ComponentV2
export struct GlassBottomTail {
  build() {
    Column() {
      Text('潜影 · SPEKTRA FILM ENGINE')
        .fontFamily(FONT_FAMILY)
        .fontSize(TYPE.microSize)
        .fontColor(DARK.textTertiary)
        .letterSpacing(1.0)
        .width('100%')
        .textAlign(TextAlign.Center)
    }
    .width('100%')
    .height(GLASS_TAIL_HEIGHT)
    .justifyContent(FlexAlign.End)
    // 字底比 safeBottom 再往里收 10vp：手势条的**可见条**顶边在屏底上方约 14vp
    // （实测 2800px），留在 18vp 处正好落在胶囊下沿与它之间的中段。
    .padding({ bottom: safeBottomInset() - 10 })
  }
}
