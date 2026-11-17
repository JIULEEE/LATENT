# 报告 · 市场 › 配方（官方 + 我的 + 导入导出）

> 时间：2026-11-09 11:57 · 根：`D:/12423/Documents/project/SpektraLab-oh`
> 约束遵守：**未改 `pages/S2Editor.ets`**（并行代理持有，mtime 11:44 为其自身改动）、
> 未构建发布包、未改 `app/AppScope/app.json5`、未写版本号。

## 1 新增文件

| 文件 | 行数 / 大小 | 说明 |
|---|---|---|
| `app/entry/src/main/resources/rawfile/presets/official.json` | 8,621 B | 7 条官方配方，`{id,name,desc,body}`，`body` 与 `PresetBody` 同构 |
| `app/entry/src/main/ets/model/officialPresets.ets` | 98 行 | 纯模型：`parseOfficialPresets()` 永不抛、坏条目跳过、`normalizePresetBody` 补齐、强制 `schema=1`；`findOfficialPreset()`；**不 import 任何 @kit**（Node 单测可直跑） |
| `app/entry/src/main/ets/services/officialPresetService.ets` | 42 行 | 读 rawfile（`getRawFileContentSync` + UTF-8 解码），进程内缓存，坏文件返回 `[]` |
| `app/entry/src/main/ets/services/presetPreviewService.ets` | 460 行 | 官方缩略图渲染：任务队列串行、同 key 去重、内容哈希缓存键、失败回退样张 |
| `doc/05-开发文档/148-官方配方.md` | — | 7 条参数摘要 + 设计意图 + 数据形状 + 新增流程 |
| `qa_tmp/report-market-presets.md` | — | 本报告 |

## 2 修改文件（file:line）

### 2.1 `pages/S7Market.ets`（原 1554 → 2455 行）

| 位置 | 改动 |
|---|---|
| `:21-49` | imports：`utd`、`fileUri/picker`、`PresetBody/PresetMeta`、`presetService`、`officialPresets/officialPresetService`、`findFilm/findPaper`、`FRAME_FORMATS`、`presetPreviewService`、`shareImage` |
| `:112-135` | `PresetCard` / `PresetSection` 接口 + `PRESET_THUMB_H=104`、`PRESET_CARD_GAP` |
| `:180-200` | `@Local official / mine / presetThumbs / presetDetailKey / renameId / renameText / menuCardKey` |
| `:246-262` | `aboutToAppear` 分支（配方页 `loadPresets`）、`aboutToDisappear` 追加 `presetPreviewService.cancel()` |
| `:270-290` | `@Monitor` 覆盖层键增加 `presetDetailKey/renameId/menuCardKey`；`closeOverlays()` 顺序 |
| `:294` | `onMenuAction(label)` 长按菜单分发（避免 builder 传函数参数） |
| `:355` | `isPreset()`（`kind === 3`） |
| `:435` | `loadPresets()`（官方 rawfile + `presetService.list` + 缩略图 Map + 排队渲染） |
| `:449` / `:459` / `:466` | `requestOfficialPreviews()` / `onPresetPreview()` / `presetThumbOf()` |
| `:472-556` | `officialCard()` / `mineCard()` / `presetSections()` / `presetRows()` / `presetCardByKey()` / `presetParamLines()` |
| `:600-646` | `importPreset()`（`DocumentViewPicker.select`）/ `exportPreset()`（`.save`）/ `sharePreset()`（`shareService.shareImage`） |
| `:630-640` | `copyToMine()` / `applyPreset()`（落 `AppStorage.pendingPresetApply`）/ `hasProject()` |
| `:652-700` | `startRename/confirmRename/confirmDelete/doDelete` |
| `:1211` | 标题下拉第 4 项 `kindMenuItem(3, sys.symbol.paintpalette, '配方')` |
| `:1230-1240` | `titleMenu()`：配方页只返回页签下拉（隐藏「配置」） |
| `:1884` | `presetHead()`（玻璃条让位 + 说明 + 「导入配方」胶囊，视觉 32 / 热区 44） |
| `:1990` | `presetList()`（官方组 + 我的组 + 空态 + `GlassBottomTail`） |
| `:2047` | `presetMenuLayer()`（自绘底部动作条） |
| `:2111` | `presetDetailPanel()`（返回钮 40×40 热区 44、4:3 大图、参数摘要、按钮组） |
| `:2200` | `renameLayer()`（自绘 TextInput 弹层） |
| `:2371` | `build()`：`configMode ? configList : (isPreset ? presetList : marketList)`，标题副文案「官方配方与我的配方」 |
| `:2407-2416` | 覆盖层：配方详情 / 长按菜单 / 重命名 |
| `:2452` | 模块函数 `frameLabelOf(frameId)` |

### 2.2 `model/preset.ets`

- `:153` `uniquePresetName(raw, taken)`：重名追加 `(1)`/`(2)`，后缀计入 24 字上限（按码点截断）。
- `:176` `shareFileName(name)`：清洗 `/ \ : * ? " < > |`，补 `.latentpreset`（从 service 移入 model 以便单测）。

### 2.3 `services/presetService.ets`

- `:316` `names(ctx)`；`:323` `importFromUri` 改用 `uniquePresetName`（**不再静默覆盖**）；
- `:335` `saveFromOfficial()`；`:345` `exportBodyToFile()`；`:360` `fileForShare()`；`:368` `fileForBodyShare()`；`:386` `copyForShare()`；
- 末尾删除原 `shareFileName`（改为从 `model/preset` 导入）。

### 2.4 `components/PresetSheet.ets`（原 784 → 约 900 行）

- imports 增加官方配方与预览服务；
- `:45-52` `@Local officials` / `@Local officialThumbs`；`refresh()` 载入官方并排队预览；
- `:80-135` `requestOfficialPreviews()` / `officialThumbOf()` / `applyOfficial()`；
- `:472` `officialCard()`（104 宽、72 高缩略图、'官方' 角标、单击直接套用、`accessibilityText`）；
- `:521` `officialStrip()`；`build()` 中「官方配方 · 点一下直接套用」横条 + 「我的配方」小标题。

## 3 关键设计决定

1. **官方配方只读，套用不复制**（PresetSheet 直接 `applyPlan`）。理由：套用本身可撤销（`onApply`），
   每次双击都复制会污染「我的配方」；想保存时再点「存为当前配方」。官方条目没有任何写入口 → 天然不可删。
2. **缩略图真实渲染而非静态图**：复用引擎与 `default_scene.jpg`，配方改了图就变（缓存键含内容哈希）。
   渲染失败回退样张原图（`ok=false`），卡片不会是白块。
3. **市场侧「套用到当前照片」受限**：市场页拿不到编辑器会话，且 `S2Editor.ets` 本轮禁改。
   现在的行为 = 复制进「我的」+ 写 `AppStorage.pendingPresetApply`，编辑器打开后可套用。
   按钮仅在 `AppStorage.editorProjectId` 存在时出现（否则显示「加入我的配方」）。
4. **长按菜单自绘**：项目统一不用系统 `bindContextMenu`/sheet（历史上被 sheet 槽位互相顶掉过），
   同时避免 `@Builder` 传函数参数。菜单行 44 vp。
5. **FR 编号顺延**：FR-160/161 已被占用，本轮用 **FR-172 / FR-173**，已在 FR 表注明。

## 4 UI 合规（AGENTS §1）

| 项 | 数值 |
|---|---|
| 图标 | 新增 2 处 `SymbolGlyph`（`plus` 16 fp 在 32 vp 高胶囊内、`chevron_left` 18 fp 在 40×40 容器内）；`check-ui-compliance` 53 处图标 **FAIL 0 / WARN 0** |
| 热区 | 导入胶囊 32 vp → `responseRegion` 44 vp；详情返回钮 40×40 → 44；菜单行 44；卡片整体可点 |
| 对比度 | `#EDEDEF`/`#1B1B1E` 14.7:1；`#9BA3A8`/`#1B1B1E` 6.71:1；`#9CA2A8`/`#0B0B0C` 7.63:1；官方角标 `#E8A33D` 于 12% 强调底 6.43:1；危险 `#D26354`/`#0B0B0C` 5.3:1（均 ≥4.5） |
| 转场 | 详情/菜单/重命名层均为 `TransitionEffect.OPACITY.animation({duration:250})`；无位移 |

## 5 四个页签切换实测

**未测**：`hdc list targets` 返回 `[Empty]`（本机无连接的真机/模拟器），本轮不构建 HAP。
静态证据：

- `loadTab()` 接受 `0..3`，旧偏好 0–2 语义不变；
- 下拉 `kindMenuLayer()` 渲染 4 行（胶片/相纸/边框/配方）；
- `switchKind()`：`index === 3` → `configMode=false`、`draggingId=''`、`loadPresets()`；否则 `loadKind()`；
- 配方页 `titleMenu()` 只返回页签下拉（配置钮消失）；
- 切页签清 `presetDetailKey`（详情不会串页）。

→ 需真机补：四页签各切一次截图、`market_tab` 重启回读、官方卡片出图时间、详情 bounds。

## 6 单测

```
node engine-ohos/tests/arkts/preset_test.mjs
结果：41 项通过，0 项失败
```

新增 6 条（原 35 条不变）：

1. `official.json` 解析出 7 条，`id` 唯一、`schema=1`、`filmId/paperId` 在材料表存在、`print_exposure>0`；
2. 官方只读：模型不导出任何 `save/write/delete/remove/rename`；解析两次互不影响；
3. 导入重名：`Portra 人像(1)`、`(2)`，大小写不同不算重名；
4. 非法 json：`decodePresetFile` 给中文原因（解析失败 / 缺 body / 版本缺失 / 缺 id），`parsePresetFile` 宽松返回 null，`parseOfficialPresets` 返回 `[]`；
5. 导出文件名：`a/b:c*?"<>|` → `a_b_c______.latentpreset`，空名回退 `配方.latentpreset`；
6. 官方 body → `applyPlan`：`printChanged=true`、胶片/相纸/曝光/反差被覆盖、`sourceWidth/Height` 保留、原 Recipe 不被就地修改。

## 7 门禁

| 命令 | 结果 |
|---|---|
| `node engine-ohos/tests/arkts/preset_test.mjs` | 41 通过 / 0 失败 |
| `python engine-ohos/scripts/check-ui-compliance.py` | 104 个 .ets、53 处图标，FAIL 0 WARN 0 PASS |
| `python engine-ohos/scripts/check-invisibles.py .` | 0 处不可见字符 |
| `python engine-ohos/scripts/check-fr-table.py` | 187 个引用，0 问题 |
| `python engine-ohos/scripts/check-market-data.py` | 28/28 · 7/7 · 10/10 PASS |
| `bash engine-ohos/tests/arkts/run.sh` | 未跑（其中 `run.sh` 的其余套件与本轮无关；本轮只跑配方套件，避免与并行代理的引擎改动互相等待） |
| `verify-release.sh` | 未跑（不构建发布包，按任务约束） |

## 8 遗留

1. **真机/模拟器未验**：四页签切换、官方卡片出图、详情/菜单/重命名三层、picker 导入导出、系统分享面板。
2. **市场侧套用是「半自动」**：只落库 + 写 `AppStorage.pendingPresetApply`，真正渲染仍由编辑器发起；
   要做到市场内一键套用必须改 `S2Editor.ets`（本轮禁改）。
3. **官方缩略图首屏成本**：7 张 × 一次引擎会话（串行），首次进页签约数秒；缓存命中后同步出图。
   若真机太慢，可考虑 4 张一组 + 懒加载（当前按需求一次全渲）。
4. **「设为封面」在市场侧不可用**：需要当前渲染的 PixelMap，提示用户去编辑器配方库操作。

## 9 收尾六行

1. 官方配方条数：**7**（`official.json`，8,621 B）。
2. 页签是否四档：**是**（胶片/相纸/边框/配方，`market_tab` 兼容 0–3，配方页隐藏「配置」）。
3. 缩略图方案：**引擎真实渲染 320 px**（`presetPreviewService` 队列串行 + 内容哈希磁盘缓存 + 失败回退样张），我的配方用 `thumb.jpg`。
4. 导入导出是否走官方 API：**是**（`DocumentViewPicker.save/select` + `ShareKit.shareImage`，无自写协议）。
5. 单测数：**41 通过 / 0 失败**（新增 6 条，专测官方解析、重名、非法 json、导出名、applyPlan、只读）。
6. 遗留：真机全链路未验；市场内「套用到当前照片」受 `S2Editor.ets` 禁改限制，仅落库 + 待编辑器应用。
