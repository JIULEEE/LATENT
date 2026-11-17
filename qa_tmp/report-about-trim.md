# 关于页文案清理（用户 m15026：「这些文字都删了吧」）

日期：2026-11-06 · 版本：0.39.0 → **0.39.1 / 3901**（顺手升版跑门禁）

## 删了哪些行

### `app/entry/src/main/ets/pages/AboutDetailPage.ets`（关于详情页）
- 「应用」卡删除 2 行：
  - `渲染 Vulkan 1.0 compute · 单帧一引擎`
  - `胶片 25 支 · 相纸 9 张`
- 「高级与诊断」组删除 4 行：
  - `构建号 ${buildNo}`
  - `包名 com.latentfilm.app`
  - `内部位深 ${bufferBits}bit · …`
  - `液态玻璃 types=N · immersive=…`（连同 `materialLine()` 私有方法）
- 「应用」分组标题一并删除：删完只剩 `版本` 一行，分组标题无意义（卡片保留，现仅一行版本）。
- 「高级与诊断」分组标题**保留**：该组仍有引擎诊断 / 样张矩阵 / 导出日志 / 导出异常日志 / 内置样张联调入口。
- 顺带清掉只被上述行引用的死状态：`buildNo`、`bufferBits`、`materialTypes`、`immersive`（`hasImmersive` 保留，`glassTitleBar` 仍用）；`aboutToAppear` 相应精简。

### `app/entry/src/main/ets/pages/AboutPage.ets`（文档与许可页）
- 应用信息卡删除 4 行：`包名`、`渲染`、`内部位深`、`胶片`（红框圈的是渲染/胶片两行，但包名/位深同属开发者诊断文案且验收 grep 要求清零，一并删除）。
- 保留 `版本` 一行（用户没让删）。
- 顺带清掉死状态 `bufferBits`（`hasImmersive` 保留，`glassTitleBar` 仍用）。

## 数据源未动
- `immersive=` 探测逻辑只在 `entryability/EntryAbility.ets` 的 hilog 里（诊断日志），与关于页展示解耦，未改动。
- `AppStorage` 的 `bufferBits` / `materialTypes` 写入方（EditorVM boot 等）未动，S2Editor 的 16bit 徽标仍读它们。

## 保留项（用户没让删）
版本行、GPL / CC BY-SA 许可与致谢、隐私政策、文档与许可、开源组件（LibRaw）、高级与诊断的动作入口全部原样。

## 门禁
| 步骤 | 结果 |
|---|---|
| `build-hap.sh --app` | BUILD SUCCESSFUL → `dist/LATENT-v0.39.1-arm64-sign.hap`（27M，.spv 44/44） |
| `verify-release.sh <hap>` | **PASS**（签名验签、rawfile 引用、FR 表、无不可见字符全过；profile 为 debug，仅调试装机） |
| `check-invisibles.py .` | exit 0 |

## grep 验收
`grep -n "构建号\|包名\|内部位深\|液态玻璃\|Vulkan 1.0\|单帧一引擎\|相纸 9 张" pages/*.ets`
→ 剩余命中全部是历史注释（变更记录）与其他页面自身的取值（S6Settings 一级页 `关于` 行的 `v${versionName} · ${buildNo}` 属其原有展示，不在红框范围；S2Editor 位深徽标是数据消费）。目标 6 行的 UI 展示全部清零。

---

## 摘要（6 行）
1. 删 AboutDetailPage「应用」卡渲染/胶片 2 行 + 「高级与诊断」构建号/包名/位深/液态玻璃 4 行。
2. 删 AboutPage 信息卡包名/渲染/位深/胶片 4 行，两页各留版本一行。
3. 「应用」分组标题随空删除；「高级与诊断」标题保留（仍有 5 个入口）。
4. 清掉死状态 buildNo/bufferBits/materialTypes/immersive 及 materialLine()；数据源未动。
5. 版本升 0.39.1 / 3901；build-hap、verify-release PASS、check-invisibles exit 0 全过。
6. 报告：qa_tmp/report-about-trim.md。
