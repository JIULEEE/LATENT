# report-提案-主题系统（四皮肤）

> 状态：**设计提案，未落码**。本轮不改任何 `.ets`，不动版本号。
> 交互提案页：`qa_tmp/latent-theme-booth.html`（整页可换肤预览）。
> 验算脚本：`qa_tmp/theme-contrast.py`（38 组全部 PASS，退出码 0）。

## 现象 / 需求

当前全站只有黑色模式：`theme/tokens.ets` 的 `DARK` 是唯一 `ColorTokens` 实例（32 文件、1086 处 `DARK.*`），
`EntryAbility` 钉死 `COLOR_MODE_DARK`。用户要求新增若干主题。

## 改法（提案）

### 主题 = 暗房的四盏灯（色温阶梯，非随意换色）

| 皮肤 | 定位 | bgBase | 关键差异 |
|---|---|---|---|
| 负片 NEGATIVE | 默认 = 现黑色模式 | #0B0B0C | 现状原样保留 |
| 暗袋 SAFELIGHT | 暖偏红深色（钨丝 2400K） | #0B0709 | 灰向红偏，warn 提亮为 #FF7A5C |
| 校样 PROOF | 暖白纸面（5000K） | #ECE9E2 | 灰向米偏；accentInk #7C4E0C |
| 灯箱 LIGHTBOX | 冷白观片台（6500K） | #E7ECF3 | 灰向蓝偏；accentInk #8A5A10 |

三条裁决：
1. **不变量**：琥珀 `#E8A33D` 只做填充、文字级换 `accentInk`（新字段）；照片舞台固定 `stage #0F0F11`（新字段），判色环境不随皮肤漂移。
2. **选中态反转律**：design/18 冻结的「白底黑字」改写为「textPrimary 底 × bgBase 字」，深色档退化为现状，浅色档自动变墨底纸字。
3. **浅色 ≠ 反色**：warn/遮罩/玻璃描边全部重新定调（白描边→墨描边），不是简单取反。

### 落地路线（0/A–F 轮，逐轮验收见提案页）

关键工程事实（本轮 grep 实测，非估算）：
- `DARK.*`：1086 处 / 32 文件 → B 轮起禁新增 `DARK.` 引用（rule 16），逐文件迁移到 `@ObservedV2` 单例。
- 色值字面量绕过 token：全站 142 处，`S2Editor.ets` 独占 75 处 → D 轮收编（基线只减不增）。
- `S2Editor.ets:3814` 硬编码 `#000000` 舞台 → 改读 `P.stage`。
- `EntryAbility.ets:246` 窗口底色硬编码 `#0A0A0C` → 改读 `P.bgBase`；`setColorMode(COLOR_MODE_DARK)`（:71）按皮肤切换。
- `glass.ets` 的 `GLASS_FILL/EDGE/FALLBACK_BG` 是模块级常量 → C 轮改为从单例取值。
- 页面大量 `const X = withAlpha(DARK.y, k)` 模块级派生 → B/D 轮改函数或 build 内计算（皮肤切换才能即时重绘）。

## 验收数值

- **对比度**：`python -X utf8 -I qa_tmp/theme-contrast.py` → 38 组 PASS / 0 FAIL（WCAG 相对亮度公式；文字组 ≥4.5，装饰线 ≥3.0）。
  各组比值已贴进提案页 Token 全表（如 textPrimary/bgBase：负片 16.8 / 暗袋 15.8 / 校样 14.4 / 灯箱 14.8）。
- **真机待补项**：HDS IMMERSIVE 材质在 `COLOR_MODE_LIGHT` 下的实际观感（浅色两档），模拟器不判（AGENTS §2.5）。
- 转场/图标/挖孔合规不受影响：本提案不改 UI 结构，皮肤切换动画按 §1.4 走 ≥200ms 纯淡入淡出。

## 若立项，下一轮动作

1. 把「皮肤」节写入 `design/18 §1` 冻结表（先落表再动码，§5.2）。
2. 派 A 轮代理改 `tokens.ets`（纯新增，风险最低）；`S2Editor.ets` 直到 D 轮才碰。
