# report-0.57.0-主题系统（四皮肤）

> 验收日期：2026-11-16 · 版本：0.57.0（5700）· 状态：**已实现并构建通过，真机观感待补**
> 交互预览：`qa_tmp/latent-theme-booth.html` · 对比度脚本：`qa_tmp/theme-contrast.py`
> 提案报告：`qa_tmp/report-提案-主题系统四皮肤.md`

## 现象 / 需求

全站只有黑色模式（`DARK` 是冻结常量、`setColorMode` 钉死 `COLOR_MODE_DARK`、窗口底色硬编码 `#0A0A0C`）。
用户要求：增加主题；能做组件就做组件；颜色抽出来，**以后加主题只加方案、不改过多代码**；不影响现有功能。

## 改法（最终实现）

### 架构：活对象 + 纯数据注册表（1086 处调用点零改动）

| 文件 | 职责 |
|---|---|
| `theme/default.ets`（新） | `NEGATIVE_DEFAULT`：负片皮肤纯数据快照（24 字段），单测可见、无装饰器 |
| `theme/palettes.ets`（新） | 四套 `ColorTokens` + `THEME_ORDER` / `THEME_META` / `paletteOf()`，纯数据 |
| `theme/tokens.ets` | `DARK` 由冻结常量改为 `@ObservedV2 class LiveTokens` 单例，24 个 `@Trace` 字段；新增 `accentInk` / `onAccent` / `stage` / `pillFill` / `pillText` / `wash` |
| `theme/active.ets`（新） | `applyTheme`（21→24 字段显式 copyInto）、`currentThemeId`、preferences 持久化（`latent_theme` / `theme_id`） |
| `services/themeApply.ets`（新） | `bootTheme`（冷启动回填）、`applyAppTheme`（活对象 + 落盘 + setColorMode + 窗口底色 + 系统栏） |
| `components/ThemePicker.ets`（新） | `@ComponentV2` 外观选择器，四枚 chip（色点 + 名称 + 色温角标），热区 44vp |
| `theme/glass.ets` | 常量改函数，读活对象；浅色档描边白→墨、高光 flip |

**关键机制**：全仓除 `TourOverlay`（V1 引导遮罩）外都是 `@ComponentV2`。它们读取 `DARK.xxx` 时自动建立 V2 依赖，`applyTheme` 原地改字段即全站重绘 —— 不需要给任何页面加订阅代码。模块级 `const X = DARK.y` 会冻结旧皮肤，已全部改函数（门禁 rule 18 守卫）。

### 皮肤

| 皮肤 | bgBase | 定位 |
|---|---|---|
| 负片（默认） | #0B0B0C | 原黑色模式，逐字段不变 |
| 暗袋 | #0B0709 | 暖偏红深色（钨丝 2400K） |
| 校样 | #ECE9E2 | 暖白纸面（5000K） |
| 灯箱 | #E7ECF3 | 冷白观片台（6500K） |

不变量：琥珀 `#E8A33D` 只做填充（`onAccent` 为字色），文字级一律 `accentInk`；判片舞台 `DARK.stage` 固定 #0F0F11。
药丸选中态改为 `pillFill` × `pillText`（选中态反转律：深色档退化为白底黑字，浅色档自动墨底纸字）。

### 色值收口（D 轮）

- 字面量形式 `fontColor(DARK.accent)` 39 → 0；琥珀填充上的字 22 → 0（全改 `onAccent`）。
- **勘误（2026-11-16 对抗性审核）**：三元/数组形式未覆盖，实测仍有 **27 处文字级琥珀 + 14 处描边琥珀**，
  浅色档 1.79–2.09:1。清单与改法见 `qa_tmp/report-0.57.0-对抗性审核.md` P0-1。
- `S2Editor` 6 个 `PILL_*` 模块常量 → 访问函数（49 处调用点）。
- 字面量：`S2Editor.ets` **75 → 43**；全站 pages+components **140 → 100**。
- 保留白色：叠在照片上的「!」徽标、裁切四角手柄（`// token-exempt`，4 处）。

## 验收数值

| 项目 | 结果 |
|---|---|
| `tests/arkts/run.sh` | 19 套件 **453 passed / 0 failed**；palette 33/33（含 24 条对比度） |
| 对比度（六组 × 四套） | 全部 ≥4.5；`pillText/pillFill`：19.67 / 16.45 / 16.84 / 17.17 |
| `check-ui-compliance.py` | FAIL 0 / WARN 0 / PASS（69 图标；新增 rule 16/17/18 自测 10/10） |
| `check-invisibles.py` | exit 0 |
| `check-fr-table.py` | 221 引用 / 0 问题 |
| `qa_tmp/theme-contrast.py` | ALL PASS |
| 构建 | `LATENT-v0.57.0-arm64-sign.hap` 26,072,190 B，sha256 `0702fe0c…`；`.app` 14,908,883 B，`3d1b1804…` |
| HAP 内 `.spv` | 45/45 |
| `verify-release.sh --submit` | PASS（release / 5700 / 0.57.0） |

## 新增皮肤的方法（以后只做这一步）

1. `theme/palettes.ets` 加一个 `ColorTokens` 对象（24 字段，值必须过对比度脚本）；
2. `ThemeId` 联合类型 + `THEME_ORDER` + `THEME_META` 各加一项（名称/色温角标/深浅标记）；
3. 跑 `run.sh` 与 `check-ui-compliance.py`。选择器会自动出现第五枚 chip，页面零改动。

## 真机待补 / 已知边界

- **HDS IMMERSIVE 液态玻璃在浅色档的观感**：需真机逐皮肤验收（模拟器无 Vulkan，§2.5 不判）。
- **`TourOverlay`（V1）不随皮肤实时重绘**：它只在打开时读取当前皮肤色；主题切换发生在设置页，实际不可达，已在代码注释写明。
- 切皮肤不影响渲染管线/ICC/导出/引擎，无需 `--rebuild-engine`；`.spv` 哈希已核对 45/45。
