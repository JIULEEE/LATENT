/**
 * 做什么：设置压栈页（设计文档 §1/§4、PRD FR-25/FR-26）。内容直接内嵌 S6Settings，
 *          顶栏就是 S6Settings 自带的那条液态玻璃条（`showHeader: true` + `showBack: true`）。
 * 依赖谁：pages/S6Settings、components/motion。
 * 被谁用：编辑器 `⋯` 菜单 → `设置`（返回回到编辑器，不是回首页）。
 *
 * ★ R10（v0.30.9）：删掉本页原来的自绘「← 设置」行（`DARK.bgSurface` + `BlurStyle.COMPONENT_THICK`
 *   + 自己算的 `56 + statusBarInset()`）。那是全站最后一条「假玻璃」顶栏：材质不是 HDS 的
 *   IMMERSIVE_GRADIENT_BLUR，条高与状态栏让位也是本页单算的。现在整条拆掉：
 *   条子、材质、让位（`glassBarInset()` 103/64 双分支）全部走 `components/GlassTopBar.ets` 一个出口，
 *   本页只负责把 showHeader/showBack 打开（S6Settings 在 MainPage 的 Tab 里必须藏返回键）。
 */
import { S6Settings } from './S6Settings';
import { pageCurve } from '../components/motion';
import { DARK } from '../theme/tokens';

@Entry
@ComponentV2
struct SettingsPage {
  /** 「存储与清理」清完写的版本号：S6Settings 是 V2 非 @Entry 组件，没有 onPageShow，只能靠这里传。 */
  @Local storageRev: number = 0;

  /** 从「存储与清理」返回时重算入口行的「可清理 X」；首次进入由 S6Settings 自己读。 */
  onPageShow(): void {
    this.storageRev = AppStorage.get<number>('storageRev') ?? 0;
  }

  // 页面级转场：纯淡入淡出（审核禁位移切换），时长/曲线只在 components/motion.ets 一处。
  pageTransition() {
    PageTransitionEnter({ duration: 320, curve: pageCurve() }).opacity(0);
    PageTransitionExit({ duration: 320, curve: pageCurve() }).opacity(0);
  }

  build() {
    // 压栈页没有悬浮胶囊，S6Settings 自己知道（`GlassBottomTail` 的让位由它内部处理）。
    // 为什么还包一层 Stack：`@Entry` 的 build 根节点必须是容器组件，不能直接是自定义组件。
    Stack() {
      S6Settings({ showHeader: true, showBack: true, storageRev: this.storageRev })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(DARK.bgBase)
  }
}
