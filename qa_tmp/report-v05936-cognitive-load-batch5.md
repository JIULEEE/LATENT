# v0.59.36 认知成本治理第五批验收报告（`EditorVM` 历史/直方图、`exportService` 拆分、文档与补丁归档）

- **日期**：2026-11-26
- **目标**：继续推进剩余高收益模块治理——剥离 `EditorVM.ets` 历史撤销栈与异步直方图采样、拆分 `services/exportService.ets`（1,734 行）为门面 + 6 个职责子模块、为 `doc/00-项目总览与路线图.md` 减负并归档废弃的 `engine-ohos/patches/`（全程未触碰 `app/AppScope/app.json5` 与 `pages/S2Editor.ets`）。

---

## 一、改法与改动清单

1. **剥离 `EditorVM` 历史撤销/重做栈与异步直方图采样**：
   - 新增 `app/entry/src/main/ets/viewmodels/editorHistoryStore.ets`（330 行）：承接 30 步撤销/重做、`history.json` 600ms 防抖持久化、`defaultSnapshot`、`sanitizeHistory`、`sameSnapshot` 与 `EditorHistoryStore`。
   - 新增 `app/entry/src/main/ets/viewmodels/editorHistogramWorker.ets`（215 行）：承接分带像素直方图异步采样、`histoTimer`、`histoJob` 与 RGB 分箱计算。
   - `viewmodels/EditorVM.ets`：**5,591 → 5,241 行（-350 行）**，保留原 `@Trace` 字段、方法签名及 `HistoryEntry`/`PersistedHistory`/`Snapshot`/`UndoLayer` 导出作为薄委托；修复 `hvigor` 真编译捕获的 `arkts-no-misplaced-imports`（将 `export type` 移至所有 `import` 之后）。
   - 同步更新 `resetDefault.test.mjs`、`v0541.test.mjs` 中的源码接线断言。

2. **拆分 `services/exportService.ets`（1,734 → 56 行门面 + 6 个域子模块，全部 ≤404 行）**：
   - `services/exportService.ets`（56 行）：纯兼容门面，原封不动 re-export 原文件全部公开符号与 FR 表引用符号，外部调用方零改动。
   - `services/export/exportCommon.ets`（395 行）、`galleryAssets.ets`（215 行）、`jpegCodec.ets`（318 行）、`jpegExporter.ets`（404 行）、`tiffDngExporter.ets`（345 行）、`lutExporter.ets`（94 行）。
   - 同步更新 `round2Fixes.test.mjs` 中 `E2 iccForExport` 源码接线断言。

3. **文档减负、过时横幅与废弃补丁归档**：
   - `doc/00-项目总览与路线图.md`：**215,698 B / 373 行 → 42,175 B / 237 行（-80.4%）**，顶部 71 条流水账完整迁至 `doc/CHANGELOG-v0.md`（174,592 B），`## 1. 一句话定位` 回到第 11 行首屏。
   - 为 `doc/05-开发文档/02-应用结构与编码规范.md` 及 `design/{00,01,03,06,16}*.md` 顶部补充醒目提示横幅。
   - `git mv` 将 11 个死补丁 `engine-ohos/patches/*.patch` 归档至 `doc/archive/engine-patches/`（附 `README.md`），删除空目录 `engine-ohos/patches/`。

---

## 二、验收数值

| 验收项 | 命令 | 结果 |
|---|---|---|
| ArkTS Node 单测全集 | `bash engine-ohos/tests/arkts/run.sh` | **全量 PASS（exit 0）**：`resetDefault` 25/25、`v0541` 17/17、`round2Fixes` 33/33、`share` 14/14、`export_di` 3/3、`exif_passthrough` 2/2、`engineDelta` 12/12 等全部通过 |
| 不可见字符门禁 | `python engine-ohos/scripts/check-invisibles.py .` | **PASS**（没有不可见字符） |
| FR 对照表门禁 | `python engine-ohos/scripts/check-fr-table.py` | **PASS**（799 个引用，0 个问题） |
| UI 合规门禁 | `python engine-ohos/scripts/check-ui-compliance.py` | **PASS**（扫描 140 个 `.ets`，检查 67 处图标 · FAIL 0 · WARN 0） |
| hvigor 真编译 | `bash engine-ohos/scripts/build-hap.sh --app --no-sign` | **exit 0**；`hvigor BUILD SUCCESSFUL in 8 s 512 ms`；HAP 内 `.spv` **45/45**；产出 `dist/LATENT-v0.59.36-arm64-unsigned.hap`（sha256 `effcb1ce`） |
| `app.json5` | `git diff app/AppScope/app.json5` | **0 行改动** |
