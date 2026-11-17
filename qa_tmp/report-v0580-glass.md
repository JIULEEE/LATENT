# report-v0580-glass（S7Market 模糊收口 theme/glass）

> 来源：UI 收口代理交付，主会话抽查后落盘。目标版本 **0.58.0**（并入）。

## 现象

`pages/S7Market.ets` 自带私有 `glassBlur(): BlurStyle` / `glassColor(): string`（:1355-1361），8 处 `.backgroundBlurStyle(this.glassBlur())` 绕过 `theme/glass.ets` 单一来源，违反 `design/18` D 轮与 AGENTS §5.4（一个视觉一个出口）。

## 改法

- `theme/glass.ets`：`GlassKind` 增加 `'overlay'`；`glassBlur(kind, withMaterial?)` 支持两档（有材质 `COMPONENT_THICK` / 无材质 `COMPONENT_ULTRA_THICK`）；新增 `glassFillColor(kind, withMaterial?)`（有材质 `rgba(24,24,26,0.55)`、无材质 `rgba(20,20,22,0.92)`，逐字符等价旧页内实现）。
- `S7Market.ets`：删除私有 `glassBlur()/glassColor()`，8 处改 `glassBlur('overlay', this.hasImmersive)` + `glassFillColor('overlay', this.hasImmersive)`（菜单、分组头、底部计数条、返回圆钮 ×2、卡片菜单、重命名弹层、提示药丸）。
- `design/18`：先落 §1.4 冻结表（overlay 两档）再动代码（AGENTS §5.2）；§2 出口表 kind 枚举加 `overlay`；§2.1 规则 5。
- 后续 5d 主题轮在同一文件上把 overlay 改为随皮肤取 alpha（浅色档 0.72），本轮的 kind 与两档参数保留。

## 验收（主会话抽查）

| 项 | 结果 |
|---|---|
| `check-ui-compliance.py` | 69 处图标 FAIL 0 / WARN 0 / PASS |
| S7Market `BlurStyle.` 字面量 | **0**；`glassBlur('overlay'` 8 处 |
| 页内私有方法 | 已删（grep 无 `private glassBlur/glassColor`） |
| `check-invisibles.py .` | exit 0 |
| arkts | 当时 109/109 全绿（后续透视轮增至 1179 ok） |
| arm64 编译 | BUILD SUCCESSFUL，ArkTS ERROR 0，.spv 45/45 |

观感依据：两档（有/无官方材质）的 `BlurStyle` 与底色与旧页内实现逐字符相同；默认深色皮肤无变化。

## 遗留（未扩面，备案）

- 该页仍有 1 处 `.shadow({...})`（设计的「阴影=无」专项）、遮罩类 `rgba(0,0,0,0.45/0.55)`、`borderRadius` 数字面量；属颜色/阴影 token 专项，留给后续轮。
