# v0.58.2 报告：胶片卡左下角类型徽标

工作树 master，仅增量修改，未 commit。本轮只改编辑器页面一个文件，引擎 / shader / 导出链路未动。

## 1 现象（用户反馈）

用户真机追问：「胶片的图片左下角反转的这种标签没弄吗？就是和右上角的感叹号一样的」。

v0.56.6 / FR-197 做的是**画布**左下角类型标签（当前照片的胶片类型），不是材料页**胶片卡片缩略图**。卡片上只有下方的胶片名字，卡面本身没有类型标识；用户希望像右上角「!」那样，在卡片图片内左下角显示类型徽标。

## 2 改法与文件

| 文件 | 行 | 改动 |
|---|---|---|
| `app/entry/src/main/ets/pages/S2Editor.ets` | 4835–4866 | 新增 `@Builder filmKindBadge(film: FilmStock)`：`DARK.bgRaised` + 1vp `DARK.lineStrong` + `TYPE.microSize` / `FontWeight.Medium` / `DARK.textSecondary`，与图片等大的透明 `Column`、`FlexAlign.End` / `HorizontalAlign.Start` + `BADGE_INSET` 压左下角，`HitTestMode.None` |
| 同上 | 5204 | `filmCards()` 图片 `Stack` 内、`materialHelpBadge` 之前调用 `this.filmKindBadge(film)` |
| 同上 | 5195–5197 | 更新卡片叠层注释（右上「!」+ 左下类型徽标） |

内容：`FilmStock.kindLabel`；`id === 'none'` 特判为「无胶片」。卡片宽度 `FILM_IMG_W`、图片尺寸、标题行、品牌行、材料 deck 232 均未变；右上「!」的位置 / 热区 / 点击行为未变。

## 3 验收数值

- 静态：`filmKindBadge` 定义 1 处（L4843）、字重 L4848、调用 1 处（L5204）；`filmCards()` 现为 L5171–5256。
- 页面色值字面量：`grep -cE "#[0-9A-Fa-f]{6}|rgba\("` 改前 **18** → 改后 **18**（无新增）。
- 徽标尺寸：`TYPE.microSize` 11fp、四字标签约 40vp + 左右内距 8 + 描边 2 ≈ 50vp，远小于卡宽 `FILM_IMG_W`；`maxLines(1)` 兜底。
- 对比度（`textSecondary` on `bgRaised`）：负片 6.71 / 暗袋 6.79 / 校样 7.32 / 灯箱 7.29，均 ≥4.5:1。
- 真机 bounds / 截图：待补（本轮按 AGENTS §2.5 不在模拟器下最终判定）。

## 4 门禁

| 门禁 | 结果 |
|---|---|
| `bash engine-ohos/scripts/build-app-release.sh`（release + 发布签名，只跑一次） | **EXIT 0**，日志末尾 **RESULT: PASS** |
| `dist/LATENT-v0.58.2-arm64-sign.hap` | **26,131,129 B**，sha256 `d283fe86ac21b3ff2202df2e8b901eef4ef45cf6ec3bc8cd2278e0b8bdc4828f` |
| `dist/LATENT-v0.58.2.app` | **14,933,524 B**，sha256 `1c2cd0f5a984032115fdcd843d3c4fec2e8639ac423242e551ebea6a134b0c84` |
| HAP 内 `.spv` / 架构 | **45/45**；`x86_64` 命中 **0**；`libs/` 仅 `arm64-v8a`（`libc++_shared` / `liblatent` / `libraw`） |
| 包内 `module.json` | `versionCode 5802` / `versionName "0.58.2"` |
| 包内文案 | `ets/modules.abc` 命中「胶片卡片左下角显示胶片类型」×1 |
| `verify-release.sh … --submit`（主会话独立复跑） | **RESULT: PASS**（release profile、证书链、验签、`.spv`、rawfile、UI 合规全 ok） |
| `bash engine-ohos/tests/arkts/run.sh` | **EXIT 0**，49 项通过 / 0 失败 |
| `python engine-ohos/scripts/check-ui-compliance.py` | **PASS**，69 处图标 · FAIL 0 · WARN 0 |
| `python engine-ohos/scripts/check-invisibles.py .` | **0** |
| `python engine-ohos/scripts/check-fr-table.py` | **248 引用 / 0 问题** |

## 5 真机待复验

**模拟器旁证（5d，x86_64 联调包，无 GPU 渲染）**：在「无 / Portra 400 / Portra 160」三张卡左下角实测，校样（浅色）与暗袋、灯箱（深色）下均可读，压在亮黄 Kodak 缩略图上不发糊；rawfile SPIR-V 打完后已还原（`spk_math_probe.spv` = `4aec9766…3fec388`，`sync-shaders --check` 0 不一致）。截图：`qa_tmp/emu-shots/07-editor-proof.jpeg`、`10-paper-proof.jpeg`、`13-editor-darkbag.jpeg`（暗袋：无 → 「无胶片」、Portra 400/160 → 「彩色负片」，品牌行独立成排同时可见）。模拟器照片区不渲染，真实照片上的观感仍需真机。

1. 四皮肤 × 亮 / 暗缩略图：徽标可读、描边不发灰、不压住卡片主体。
2. 「无胶片」卡显示「无胶片」；选中卡（1.5vp `accentInk` 边框）与徽标描边不冲突。
3. 点卡片中部、右上「!」行为不变；左下徽标区域点击应穿透到卡片（`HitTestMode.None`）。
4. 小屏卡片图高 86vp 时，11fp 徽标 + 3vp 内缩不越出图片圆角。

## 6 未改 / 风险

- 仅胶片卡加徽标；边框 / 相纸卡没有 `kindLabel`，本轮不加。
- 画布左下角 FR-197 类型标签保留，与卡片徽标并存。
- 徽标宽度随 `kindLabel` 变化；当前文案最长 4 字，未来若加长标签需复查 `FILM_IMG_W` 内是否仍完整显示。
- `app.json5` / changelog / 版本断言未在本文件改动中；版本收口见报告末尾「发布」节。
