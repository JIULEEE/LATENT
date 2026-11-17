# 报告 · 配方（Preset）内核 · Sprint C1-a

日期：2026-11-08
范围：只做内核（模型 / 存储 / 导入导出 / 套用语义 / 单测），**未做 UI、未构建、未改版本号**。

## 1. 文件清单

| 文件 | 行数 | 说明 |
|---|---:|---|
| `app/entry/src/main/ets/model/preset.ets` | 372 | 数据模型 + 纯函数内核（零 `@kit` import） |
| `app/entry/src/main/ets/services/presetService.ets` | 439 | 存储 / 索引 / 缩略图 / 导入导出 |
| `engine-ohos/tests/arkts/preset_test.mjs` | 278 | 27 项单测 |
| `engine-ohos/tests/arkts/run.sh` | +4 | 末尾追加 preset_test |
| `doc/05-开发文档/130-配方库内核.md` | 新建 | 数据结构 / 存储布局 / 校验规则 / applyPlan 语义表 / 单测清单 |

未改：`pages/S2Editor.ets`、`pages/S1Home.ets`、`services/exportService.ets`、引擎 C++、
`app/AppScope/app.json5`、`services/projectStore.ets`（`Recipe` 原样复用，未加字段）。

## 2. API 签名

### model/preset.ets（纯函数）

```ts
const PRESET_SCHEMA = 1;
const PRESET_NAME_MAX = 24;
const PRESET_THUMB_LONG_EDGE = 320;

interface PresetMeta { id; name; createdAt; updatedAt; filmId; paperId; frameId; thumbPath }
interface PresetBody extends Recipe { schema: number }
interface PresetFile { meta: PresetMeta; body: PresetBody; schema?: number }
interface ApplyPlan { merged: Recipe; shootChanged: boolean; printChanged: boolean; gradeChanged: boolean }

normalizePresetName(raw: string): string
assertPresetName(raw: string): string                 // 空名抛「配方名称不能为空」
hasSameName(metas: PresetMeta[], name: string): boolean
newPresetId(now?: number): string
normalizePresetBody(raw: PresetBody | null | undefined): PresetBody
decodePresetFile(text: string): PresetFile            // 导入：失败抛中文 Error
parsePresetFile(text: string): PresetFile | null      // 列表：坏文件静默 null
applyPlan(current: Recipe, preset: PresetBody): ApplyPlan
mergeOrder(current: string[], order: string[]): string[]
```

### services/presetService.ets

```ts
class PresetService {
  list(ctx): PresetMeta[]
  load(ctx, id): PresetBody | null
  metaOf(ctx, id): PresetMeta | null
  save(ctx, name, body, thumb?: image.PixelMap | string): Promise<PresetMeta>
  rename(ctx, id, name): Promise<PresetMeta>
  remove(ctx, id): Promise<void>
  reorder(ctx, ids: string[]): Promise<void>
  duplicate(ctx, id): Promise<PresetMeta>
  exportToFile(ctx, id, destUri): Promise<void>
  importFromUri(ctx, uri): Promise<PresetMeta>
}
presetService(): PresetService   // 单例
```

## 3. 关键实现

- **同构复用**：`PresetBody extends Recipe`，只加 `schema`；保存时不补 `undefined` 块，
  保证 `applyPlan` 的「undefined 保留当前值」成立。
- **存储**：`filesDir/presets/<id>/preset.json` + `thumb.jpg`；
  preferences `latent_presets` 的 `ids`（JSON 数组，顺序即用户排序）+ `schema`。
- **并发**：save/rename/remove/reorder 全部走模块级 Promise 队列，单飞落盘。
- **健壮性**：`list()` 对损坏 `preset.json` 跳过并 `console.error('[PRESET] corrupt id=…')`；
  `remove()` 删目录后清理空 `presets/` 根目录。
- **导入校验**：schema≠1、缺 body、缺 meta.id、JSON 坏 → 抛中文原因；
  材料/片门/参数块缺失或非法 → 逐项补默认，不整体失败。
- **套用**：`applyPlan` 一次算完 `merged` + 三个 changed；项目专属字段（尺寸/时间戳）永远取当前项目。
- **缩略图**：PixelMap 等比缩到 320 长边后编码 JPEG(85)；字符串路径直接拷贝。

## 4. 单测结果

```
bash engine-ohos/tests/arkts/run.sh
exit=0
preset_test：27 项通过，0 项失败
```

覆盖：

1. 名称：去空白 / 空名拒绝 / 24 码点截断 / 同名允许 / id 唯一 — 5 项
2. 损坏文件与版本：坏 JSON、空、缺 body、schema≠1、导入抛错 — 7 项
3. 导入补默认：film/paper/frame/print/shoot/调色块、未知材料、未知片门、部分 print、meta.frameId — 5 项
4. `applyPlan`：全同 / 仅印相变 / 仅调色变 / undefined 保留 / 全变 / 项目字段不被覆盖 — 6 项
5. `reorder`：正常 / 未知丢弃 / 缺失追加 / 重复去重 / 幂等 — 4 项

同时跑过静态门禁：

- `python engine-ohos/scripts/check-invisibles.py .` → 0
- `python engine-ohos/scripts/check-fr-table.py` → 176 个引用，0 问题
- `python engine-ohos/scripts/check-ui-compliance.py` → 44 处图标，FAIL 0 / WARN 0 / PASS

## 5. 未做项 / 交接

1. **UI 全部未做**：首页配方入口、保存命名弹窗、列表拖拽、套用确认、导入导出 picker 接线。
2. **未构建 HAP**（按任务约束，另有代理改导出链路与版本号）。
3. **真机验收未做**：本轮纯逻辑，Node 单测 + 静态门禁通过；渲染/触感无关。
4. `applyPlan` 只算差异，不负责调用引擎；UI 拿到 `merged` 后按现有 EditorVM 的 rebuild 路径提交。
5. 导入的 `.latentpreset` 不含缩略图（按规格只写 `preset.json` 文本）；导入后列表显示占位图，
   可由 UI 在首次套用/打开时补生成。

## 6. 末 6 行

- 新增文件：`model/preset.ets`、`services/presetService.ets`、`engine-ohos/tests/arkts/preset_test.mjs`、`doc/05-开发文档/130-配方库内核.md`、`qa_tmp/report-preset-core.md`
- 修改文件：`engine-ohos/tests/arkts/run.sh`（+4 行）
- 单测通过数：27 / 27
- `applyPlan` 覆盖组合数：5（全同 / 仅印相变 / 仅调色变 / undefined 保留 / 全变）+ 项目字段保护 1 项
- 门禁：`run.sh` exit 0；invisibles 0；fr-table 0；ui-compliance PASS
- 未做：UI、构建、真机验收（按范围约束）
