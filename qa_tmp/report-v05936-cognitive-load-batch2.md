# v0.59.36 认知成本治理第二批验收报告（JPEG 元数据去重 & 生产配置收口）

- **日期**：2026-11-26
- **目标**：继续遵循第一性原理与零路径破坏原则，消除双套 JPEG EXIF/IFD 二进制编码器、收口分散在 `debugService` / `imageService` / `EntryAbility` 中的生产偏好配置与冷启动回填，并去重 `theme/palettes.ets` 的 26 字段默认色板与死代码 `themeRev`（全程未碰 `app/AppScope/app.json5`、`pages/S2Editor.ets`、`viewmodels/EditorVM.ets`）。

---

## 一、现象与根因

1. **双套 JPEG EXIF/APP1/IFD 编码器并存（1,327 行）**：
   - `model/iccInject.ets`（729 行）与 `services/exifInject.ets`（598 行）各自独立实现了 `isJpeg` / `forEachSegment` / `utf8Bytes` / `asciiZ` / `le16` / `le32` / `serializeIfd` / `ifdSize` / `buildExifSegment` 等底层二进制逻辑，改动一处极易遗漏另一处。
2. **`debugService.ets` 承载 10+ 项生产配置 + `EntryAbility.ets` 重复拷贝**：
   - `services/debugService.ets` 挂着 debug 之名却持久化了几乎全部核心生产偏好；`entryability/EntryAbility.ets` 为避免冷启动拉起 `liblatent.so` 被迫复制粘贴 `imageService.ets` 的 `loadImportLimit` 逻辑，同时手工分散回填大量 `AppStorage` 键，并残留过期日志 `build 0.7.4-debug1`。
3. **主题色板重复与死代码**：
   - `theme/palettes.ets` 逐字段手抄了 `theme/default.ets` 的 26 个 `NEGATIVE_DEFAULT` 字段；`theme/active.ets` 中的 `themeRev` 在全仓 0 处读取。

---

## 二、改法

1. **抽取纯字节公共底层 `app/entry/src/main/ets/model/jpegBinary.ets`（405 行，零 `@kit.*` 依赖）**：
   - 统一收口 JPEG 段链、字节序读写、UTF-8/UserComment 编码、TIFF/IFD 序列化与 EXIF 解析原语。
   - `model/iccInject.ets`（729 → 394 行，-335）与 `services/exifInject.ets`（598 → 369 行，-229）均改为复用 `model/jpegBinary.ets`，完整保留原文件路径与全部导出符号签名，**三文件净减少 159 行**。
   - 接入 `engine-ohos/tests/arkts/run.sh` 拷贝与相对路径映射。
2. **新建零 `liblatent.so` 依赖的 `app/entry/src/main/ets/services/settingsService.ets`（223 行）**：
   - 接管原 `debugService.ets` 全部生产配置读写与 `imageService.ets` 的 `loadImportLimit`/`saveImportLimit`（100% 保持原有 Preferences store 名称与全部 key 不变，兼容用户存量数据）。
   - 提供单一入口 `hydrateSettingsToAppStorage(context)`，收口 `EntryAbility.ets` 的零散回填并删除复制粘贴的 `restoreImportLimit()` 与过时 `build 0.7.4-debug1` 日志。
   - `services/debugService.ets` 精简为薄兼容转发层（仅保留 `mockRender` 在本文件，原名 re-export 其余 17 个生产配置函数，净减 214 行）；`services/imageService.ets` 委托给 `settingsService.ets`。
   - 同步更新 `engine-ohos/tests/arkts/homeImportFixes.test.mjs` 与 `doc/05-开发文档/45-FR实现对照表.md`（FR-71）。
3. **主题去重与合规脚本适配**：
   - `theme/palettes.ets` 改为 `export const NEGATIVE: ColorTokens = NEGATIVE_DEFAULT`（净减 26 行）；清理 `theme/active.ets` 全仓 0 读取的死代码 `themeRev`/`REV_KEY`。
   - 扩展 `engine-ohos/scripts/check-ui-compliance.py` 的 `parse_palettes` 支持解析 `NEGATIVE_DEFAULT` 别名，同步适配 `palette.test.mjs`。

---

## 三、验收数值

| 验收项 | 命令 | 结果 |
|---|---|---|
| ArkTS Node 单测全集 | `bash engine-ohos/tests/arkts/run.sh` | **全部通过（exit 0）**：`iccInject` 18/18、`exifInject` 10/10、`exif_reader` 8/8、`exif_passthrough` 2/2、`homeImportFixes` 26/26、`palette` 49/49、`engineDelta` 12/12 |
| 不可见字符门禁 | `python engine-ohos/scripts/check-invisibles.py .` | **PASS**（没有不可见字符） |
| FR 对照表门禁 | `python engine-ohos/scripts/check-fr-table.py` | **PASS**（795 个引用，0 个问题） |
| UI 合规门禁 | `python engine-ohos/scripts/check-ui-compliance.py` | **PASS**（扫描 128 个 `.ets`，检查 67 处图标 · FAIL 0 · WARN 0 · 12 组徽标环 PASS） |
| UI 合规脚本自测 | `python engine-ohos/scripts/check-ui-compliance.py --selftest` | **SELFTEST 29/29 PASS** |
| hvigor 真编译 | `bash engine-ohos/scripts/build-hap.sh --app --no-sign` | **exit 0**；`hvigor BUILD SUCCESSFUL in 12 s 284 ms`；HAP 内 `.spv` **45/45**；产出 `dist/LATENT-v0.59.36-arm64-unsigned.hap`（sha256 `a883a41b`） |
| `S2Editor.ets` / `EditorVM.ets` / `app.json5` | `git diff --stat` | 本批均 **0 行改动** |
