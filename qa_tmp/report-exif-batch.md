# 批量导出 EXIF 透传小修

## 现象

`qa_tmp/report-exif-source.md` 遗留 3：源图 EXIF 已在单张导出落地（`sourceExif` → APP1），
但 `services/batchExport.ets` 组 `ExportSource` 时没传 `recipe.sourceExif`，
批量导出仍只写 `Make=HUAWEI`。同时批量路径漏了 `frameFormat`，EXIF 描述比单张少一段「画幅」。

## 改法（file:line）

| 文件 | 行 | 改动 |
|---|---|---|
| `app/entry/src/main/ets/services/exifExport.ets`（新） | 23 / 38 / 47 | 新增纯装配层：`ExifExportInput`、`isExifDate`、`buildExportExifMeta`。把原 `exportService.buildExifMeta` 里的描述拼接、源图优先/回落、日期校验、UserComment 原样搬出，不 import 任何 `@kit`，Node 可直跑 |
| `app/entry/src/main/ets/services/exportService.ets` | 37 | 改为 `import { buildExportExifMeta, isExifDate } from './exifExport'`，删除本地 `isExifDate` 与 `exifMetaFromSource` 直接依赖 |
| `app/entry/src/main/ets/services/exportService.ets` | 730-746 | `buildExifMeta` 只剩「解析 uri / 日志」两件事，元数据装配统一走 `buildExportExifMeta`；`sourceExif` 存在时 `readUri` 回调不执行（行为与旧版一致） |
| `app/entry/src/main/ets/services/batchExport.ets` | 18 | import 补 `frameLabelFor` |
| `app/entry/src/main/ets/services/batchExport.ets` | 284 | 传 `frameFormat: frameLabelFor((recipe.frame ?? NEUTRAL_FRAME).overscan_format)`，与 EditorVM 对齐 |
| `app/entry/src/main/ets/services/batchExport.ets` | 287 | **核心修复**：传 `sourceExif: recipe.sourceExif`（无值为 `undefined`，`exportService` 保持旧回落） |
| `engine-ohos/tests/arkts/exif_passthrough.test.mjs`（新） | 全文 | 2 条用例：① 同一份 `SourceExif`，按 EditorVM / BatchExporter 两处调用点的字段列表各构造一次输入，断言 APP1 字节逐字节相等；② 无 `sourceExif` 时回落 `readUri`，不编造 ISO/时间 |
| `engine-ohos/tests/arkts/run.sh` | 29-30 / 90-91 | 拷贝 `exifExport.ets` 并修正 import 扩展名；纳入新测试 |

`exportService.exportJpeg` 的签名**无需改动**：`ExportSource.sourceExif?: SourceExif`
早已存在（`exportService.ets:160`），本次只是把调用方漏传的参数补上，向后兼容。

## 两条路径一致性证明

两条链最终都走：

```
EditorVM.ets:3266  ExportSource ─┐
                                 ├─→ exportService.exportJpeg
batchExport.ets:runOne  ExportSource ─┘   → buildExifMeta
                                          → exifExport.buildExportExifMeta
                                          → exifInject.injectExif / buildExifSegment
```

`exif_passthrough.test.mjs` 用固定输入：

- `SourceExif = { make: FUJIFILM, model: X-T5, dateTime: 2026:11:08 19:20:30,
  exposureTime: 1/250, fNumber: 1.8, iso: 400, focalLength: 35, lens: XF 35mmF1.4 R }`
- `now = 2030:01:01 00:00:00`（固定，避免导出时刻影响）
- 两处输入同 film/paper/画幅/尺寸/`renderMs`/`tier`/`quality`

结果：

```
exif passthrough: APP1 540 字节，两路径逐字节相等
exif passthrough: 无 sourceExif 时回落 uri 读取，2 项断言通过
exif passthrough: 2 条用例通过
```

即同一份 `SourceExif` 输入 → 单张与批量产出的 APP1 段字节数组 `deepEqual`。
修复前批量路径不传 `sourceExif`，`make` 会落回 `HUAWEI`，该断言必然失败。

## 验证

```
bash engine-ohos/tests/arkts/run.sh        # ALL OK（含新 exif_passthrough 2 条）
python engine-ohos/scripts/check-invisibles.py .   # exit=0，无不可见字符
```

未构建、未改版本号、未安装。

## 遗留

1. 老项目（`recipe.json` 无 `sourceExif`）批量路径的 `sourceUri` 仍是
   `projects/<id>/source.jpg`（导入时重新编码，已无原始 APP1）；单张路径用
   `EditorVM.sourceUri`（原始 uri）。此时批量读不到原图参数而单张可能读到——
   本次未改，需回填 `sourceExif` 或保留原始 uri 才能消除。
2. `userComment` 里的 `renderMs`/`tier` 是运行时值，两次导出的 APP1 不可能逐字节相同；
   一致性结论仅针对「相同 `SourceExif` + 相同导出上下文」。
3. 未在真机跑批量导出读回 EXIF（本轮要求不构建）。

---
改动文件：`services/exifExport.ets`（新）、`services/exportService.ets`、`services/batchExport.ets`、`tests/arkts/exif_passthrough.test.mjs`（新）、`tests/arkts/run.sh`
单测数：2 条用例（exif_passthrough），run.sh 全绿
是否一致：是——同一 `SourceExif` 两条路径 APP1 540 字节逐字节相等
遗留：老项目批量仍读 `source.jpg` 无原始 EXIF；真机未验
