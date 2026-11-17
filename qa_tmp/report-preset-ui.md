# 报告 · 配方库 UI（C1-c / v0.48.0）

## 结论

配方库弹层、顶栏入口、缩略图、状态键解耦 4 处全部落地；单测全绿、UI 合规 FAIL 0。
按任务要求**未构建、未写 `app/AppScope/app.json5`**，观感与真机热区待合并后统一验。

## 改动文件

| 文件 | 改动 |
|---|---|
| `app/entry/src/main/ets/components/PresetSheet.ets` | **新增**（730 行）：底部弹层，存 / 套用 / 改名 / 导出 / 删除 / 设封面 / 导入 / 空态 / 错误态 |
| `app/entry/src/main/ets/model/chipKeys.ets` | **新增**（142 行）：41 条 chip `key ↔ 中文文案` + `chipKeyOf` / `chipLabelOf` / `chipEntryCount` |
| `app/entry/src/main/ets/pages/S2Editor.ets` | 顶栏入口（1893 `presetButton`、1741 插入）；弹层（6513 `presetLayer`、3510 挂载、6524 传参）；`deckChip` 全量英文化（803-804 声明，及 launch / isComposePage / showCropOverlay / resetComposePage / closeCompose / paramTitleLabel / paramHint / hasHelp / openHelp / chipSelected / pickChip / normalizeDeckChip / deckGap / deckSlotH / deckContent / deckSecondRow / printDeck / shootDeck 共 23 处） |
| `app/entry/src/main/ets/model/editorGuide.ets` | 1027 `resolveGuideName`；1039 `findGuideEntryByKey`；1046 `guideVisualByKey`；1095 `findGuideEntry` 复用别名解析 |
| `app/entry/src/main/ets/viewmodels/EditorVM.ets` | 1279 `applyPreset()`（一次 `rebuildShoot`）；1303 `persistRecipeNow` 改用 `currentRecipe()`；1315 `currentRecipe()` |
| `app/entry/src/main/ets/services/presetService.ets` | 212 `setThumb()`（复用 `writeThumb`，只改 thumb/updatedAt；既有方法语义未动） |
| `app/entry/src/main/ets/pages/S7Market.ets` | 672 `paper.groupKey === 'bw'` |
| `app/entry/src/main/ets/model/marketData.ets` | 生成文件：`MarketPaper.groupKey` + 7 条数据 |
| `engine-ohos/scripts/gen-market-data.py` | 51 interface 加 `groupKey`；91 emit（`color`/`bw`） |
| `engine-ohos/tests/arkts/chipKeys.test.mjs` | **新增**：101 项契约测试 |
| `engine-ohos/tests/arkts/run.sh` | 拷贝 `chipKeys.ets` → `.build/chipKeys.ts` 并执行新测试 |
| `doc/05-开发文档/134-配方库UI.md` | **新增**：交互流程、解耦对照表、空态/错误态文案 |

## 状态键解耦 4 处 before / after

1. `S2Editor.ets` 声明（原 788，现 804）
   - before：`@Local deckChip: string = '曝光';`
   - after：`@Local deckChip: string = CHIP_EXPOSURE;`（`'exposure'`）
2. `S2Editor.ets` 组合页判断（原 2235，现 2278）
   - before：`this.deckChip === '裁切' || this.deckChip === '旋转'`
   - after：`this.deckChip === CHIP_CROP || this.deckChip === CHIP_ROTATE`
3. `model/editorGuide.ets:1016`（原 `guideVisual` 中文查表）
   - before：`GUIDE_VISUALS[i].name === name`（页面只能传中文）
   - after：新增 `guideVisualByKey(key)`（key → `chipLabelOf` → 别名 → `guideVisual`）；
     `guideVisual(name)` 保留，`findGuideEntry` 的别名解析抽成 `resolveGuideName`
4. `pages/S7Market.ets:672`
   - before：`paper.group.indexOf('黑白') >= 0`
   - after：`paper.groupKey === 'bw'`（生成器写入稳定键，页面不碰中文 group）

行为与文案不变：`chipKeys.ets` 的 label 与原字符串逐字一致；`deckLabel()` 只负责显示；
`paramHint/hasHelp/openHelp` 先按 key 查、再回退中文（调色页参数名仍走中文）。

## 验收数值

- `bash engine-ohos/tests/arkts/run.sh`
  - 结果：**128 项通过，0 项失败**
  - 新增 `chipKeys.test.mjs`：41 条 key 唯一性 + 41 组 key→文案→key 往返 + 3 项未知输入 = **101 项**
  - 既有配方内核 27 项仍全绿（未回归）
- `python engine-ohos/scripts/check-ui-compliance.py`
  - 扫描 91 个 `.ets`，检查 47 处图标：**FAIL 0 · WARN 0 · RESULT: PASS**
  - 新增 `bookmark` 为 `SymbolGlyph` 无窄字形问题；按钮视觉 40×40vp，`responseRegion` 44×44vp
- `sys.symbol.bookmark` 存在性：`grep -a bookmark` 命中
  `DevEco Studio/sdk/default/openharmony/previewer/common/resources/resources.index`
  （含 `bookmark` / `bookmark_fill` 等条目）
- `python engine-ohos/scripts/gen-market-data.py --check`：PASS（marketData 与 JSON 同步）

## 未做项 / 待合并后验

1. **未构建**（按要求）。`PresetSheet` 的 ArkTS 编译级检查、模拟器观感、真实热区 bounds 未测。
2. **未跑 `uitest` 点一遍切换**（任务 §3 要求）：本轮禁止构建，无新 HAP 可装；状态键切换逻辑已由
   `chipKeys.test.mjs` 的 41 组往返覆盖，真机点击待合并出包后补 `uitest dumpLayout`。
3. 「设为封面」/「保存」的缩略图实际像素（320 长边）待真机截图核对。
4. 导出走 `DocumentViewPicker.save`，未接 `SaveButton` 安全控件（任务允许二选一）。
