# report-v0565-top-edge-fade

## 现象

用户真机截图：设置页玻璃标题栏下沿有一条很明显的黑线，黑线下方还有一段发黑的渐变阴影。静态存在，不随滚动内容变化，也不是投影。使用同一顶栏的首页、市场、存储、关于、样张矩阵、版本更新记录等页面同样有该观感。

## 根因

`components/EdgeFade.ets` 的 `EdgeFadeTop()`：

- 起点 `edgeFadeTopInset() = max(0, glassBarInset() - GLASS_BAR_BREATH)`，正好等于玻璃条下沿；
- 画 14vp `linearGradient({ angle: 180, colors: [[FADE_SOLID, 0], [FADE_CLEAR, 1]] })`；
- `FADE_SOLID = withAlpha(DARK.bgBase, 1)`，**完全不透明**（`#0B0B0C`）。

因此紧贴玻璃条下沿就是一档实心黑，往下才渐隐，观感为「黑线 + 阴影」。这是应用自绘蒙层，不是 HDS 组件自带效果。HDS 沉浸材质 + `IMMERSIVE_GRADIENT_BLUR` 已负责条子边界过渡，无需再压一层。

## 改法（逐文件）

1. **7 个页面删除顶部接入**：`S1Home`、`S7Market`、`S6Settings`、`S8Storage`、`AboutPage`、`SampleMatrixPage`、`VersionLogPage`。删除 `EdgeFadeTop()` 调用及 import 中的 `EdgeFadeTop`，保留 `EdgeFadeBottom()`；相关注释「上下滚动软边」改为「底部滚动软边」。
2. **`EdgeFade.ets`**：删除 `EdgeFadeTop` Builder 与 `edgeFadeTopInset()` 导出，删除不再使用的 `GLASS_BAR_BREATH` / `glassBarInset` import；保留 `EDGE_FADE_H`、`EdgeFadeBottom`、`withAlpha`、`FADE_SOLID` / `FADE_CLEAR`；文件头记录 v0.56.5 根因与保留底部软边的理由。
3. **`EditorGuidePage.ets`**：本地复制算式的注释改为「组件内置软边（v0.56.5 已删顶部软边）」，代码未动。
4. **版本/记录**：`app.json5` → 5605 / 0.56.5；`changelog.ets` 首位插入 0.56.5 三条，0.56.4 `current` 改 `false`；同步 `.build/changelog.ts` 与 `changelog.test.mjs` 断言。
5. **文档**：`doc/00` 新增 v0.56.5 版本段（置顶）；FR-95 补充顶部软边删除原因、底部保留与「`EdgeFadeTop`/`edgeFadeTopInset` 源码 0 引用」验收；新增 `design/22-v0.56.5-差异说明.md`。

## 验收数值

- 源码树 `EdgeFadeTop` / `edgeFadeTopInset` 代码引用：**0**（`build/` 缓存除外）。
- 7 个页面调用点：仅 `EdgeFadeBottom()`，共 7 处；`EditorGuidePage` 另有既有底部软边 1 处。
- 产物（engine-ohos/dist/）：
  - `LATENT-v0.56.5-arm64-sign.hap` **26,038,856 B** sha256 `035f4c36009afc9fe50fca691bf1be05cee49c4cefe68033ecb137a2c574803d`
  - `LATENT-v0.56.5.app` **14,900,092 B** sha256 `ee6b330ffb0c1f65226e1321d92a6d21698725a22cf0ace273caa3abce17da14`
- HAP 内 `module.json`：`versionCode=5605`、`versionName=0.56.5`。
- `modules.abc`（1,912,728 B）二进制子串计数：`0.56.5` ×1、`EdgeFade` ×5、`EdgeFadeTop` ×0、`EdgeFadeBottom` ×2。
- verify-release --submit：**23 ok / 0 FAIL / 0 WARN / RESULT: PASS**。
- SPIR-V：rawfile 与 `engine-ohos/build-verify/arm64/.../spk_math_probe.spv` 均为 `4aec9766f46ae7459f6939c30cf0ec3acca8767656ff99b85bf8874393fec388`（一致，45/45）。
- `S2Editor.ets` 色值字面量：75 → 75（未改动）。

## 门禁

- `bash engine-ohos/tests/arkts/run.sh` — EXIT 0，109 项通过 / 0 失败
- `python engine-ohos/scripts/check-invisibles.py .` — EXIT 0，没有不可见字符
- `python engine-ohos/scripts/check-fr-table.py` — EXIT 0，218 个引用 / 问题 0
- `python engine-ohos/scripts/check-ui-compliance.py` — EXIT 0，69 处图标 / FAIL 0 / WARN 0 / PASS
- `build-app-release.sh` 退出码 0，`BUILD SUCCESSFUL`，无 x86_64/模拟器构建

## 遗留

- **真机待复验**：设置页及另外 6 页顶栏下沿应只剩 HDS 材质边界，无实心黑线/阴影；建议滚动到顶部与中部各截图一次对比，并覆盖折叠/展开/转屏。模拟器不能作为渲染结论。
- 引擎、shader、SPIR-V 未改；底部软边行为未变。
