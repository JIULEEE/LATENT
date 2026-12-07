# report · 0.59.29 —— FR-166 缩略图链收尾（口径收敛）

- 日期：2026-11-18
- 版本：`0.59.29 / 5929`
- 性质：内部维护，**无行为变化**（编译产物文本差异仅来自删注释/删方法）
- 产物（`engine-ohos/dist/`）
  | 文件 | 大小 (B) | sha256 |
  |---|---:|---|
  | `LATENT-v0.59.29-arm64-sign.hap`（release） | 26,752,774 | `2aa45f02070fd880d9d41eeb759f74a6fff1719da3e3feefcb510b2a1d346805` |
  | `LATENT-v0.59.29.app` | 15,481,585 | `a12767eed306a099e5fa71ea27b866f1d01725b9247657b5fd7ee7d070d82f5f` |
- HAP 内 `module.json`：`versionName 0.59.29` / `versionCode 5929` / `.spv` **45 个**
- `app/build-profile.json5`：`db0653b2b9202be9cbcb0410decdf4689787cd42081d4f1bbfd35c72729ab778`（无残留）

## 1 现象

- `services/projectStore.ets#refreshThumb` 在**全仓零调用方**：v0.49.1 的调用点 `S1Home.ets:530` 随 v0.56.0 删除 `applyPresetToSelection` 一起消失（`160-v0.56.0-…md:94` 只记了「未删」）。
- 该方法的实现只是把 `source.jpg` 重新缩成 `thumb.jpg`，**本就不反映配方**；批量套配方走 `batchExport#commitRecipes → saveRecipe`，只写 `recipe.json`。
- 因此「套配方后卡片影像更新」这个预期不成立；卡片图数据源 `S1Home#cardImage` 只取 `thumbPath`，为空才回落 `previewPath`。

## 2 改法

1. **删死代码**：`services/projectStore.ets` 删除 `refreshThumb` 共 23 行（含注释）；确认无 import / 私有辅助因此变孤儿。
2. **固口径**：在 `pages/S1Home.ets#cardImage` 补文档注释——
   - 卡片图 = 导入时按源图缩的 `thumb.jpg`（480 长边），**不反映配方**；
   - 批量套配方只写 `recipe.json`；导出成功后 `EditorVM` 调 `savePreview` 更新 `preview.jpg`；
   - `thumbPath` 为空（老项目/缺失）才回落 `previewPath`；
   - **不要按 `thumb.jpg` 原尺寸解码**：50 张 × ≈675 kB ≈27 MB Graph 是项目库 50 上限的已知瓶颈，`card()` 的 `.sourceSize(cardDecodeEdge())` 不能删。
3. 未改测试：删的是无调用私有方法，测试套件无引用。

## 3 验收数值

| 项 | 结果 |
|---|---|
| `grep -rn "refreshThumb" app/entry/src engine-ohos/tests engine-ohos/scripts` | **0 命中** |
| `bash engine-ohos/tests/arkts/run.sh` | **45 passed / 0 failed** |
| `python engine-ohos/scripts/check-invisibles.py .` | 0（干净） |
| `python engine-ohos/scripts/check-fr-table.py` | **796 引用 / 0 问题** |
| `python engine-ohos/scripts/check-ui-compliance.py` | 69 图标 **FAIL 0 / WARN 0** · PASS |
| `verify-release.sh <hap> --submit` | **PASS**（SPIR-V 45/45、versionName 0.59.29、签名验签通过、profile type=release） |
| `S2Editor.ets` 色值字面量 | **18 → 18**（未增） |
| hvigor | `CompileArkTS` BUILD SUCCESSFUL |

## 4 已知口径 / 风险

1. **卡片图不反映配方**是既定产品口径（导入源缩略图）；若日后要做「套配方后卡片显示成片」，应更新 `preview.jpg` 并让 `cardImage` 优先取它，而不是复活 `refreshThumb`。
2. 历史取证文档（`doc/…160-v0.56.0-…`、`qa_tmp/report-*`）中仍出现 `refreshThumb` 字样，属历史记录，**不回改**；`check-fr-table` 对 `doc/` 不检查代码 token。
3. 真机未验：本版无行为变化，不新增真机项；沿用 0.59.28 包的既有待验项（设备 `2NP0224A10015764` 离线）。
