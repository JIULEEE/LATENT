# report · v0.48.3 小修批次（B1 残留 / FR-141 / FR-143 / FR-140）

> 分支状态：**只改 ArkTS，未构建、未安装 HAP、未改 `app/AppScope/app.json5`**（真机被验收代理占用）。
> 改动文件：`pages/S1Home.ets`、`components/PrintSlider.ets`、`model/printParams.ets`、`model/materials.ets`、
> `viewmodels/EditorVM.ets`、`services/imageService.ets`、`engine-ohos/tests/arkts/compat.test.mjs`（新）、
> `engine-ohos/tests/arkts/run.sh`、`doc/05-开发文档/139-v0.48.3-小修批次.md`（新）、`doc/05-开发文档/87-FR20b-LibRaw接入.md`（一行指针）。
> 未触碰：`components/PresetSheet.ets`、`services/batchExport.ets`、`services/presetService.ets`、`pages/S2Editor.ets`、引擎 C++。

---

## 1. ① B1 残留：结果页「完成」后多选态不复位

### 改法

| file:line | 改动 |
|---|---|
| `app/entry/src/main/ets/pages/S1Home.ets:449` | 新增 `private closeBatchResult(): void`：一次复位 `batchResultVisible / batchOk / batchFailures / batchDir / batchFirstPath / batchCancelled / batchDirFailed / batchDirError`，并调 `this.exitSelect()`（内部 `homeSel.reset()` → `active=false` + `ids.clear()`） |
| `app/entry/src/main/ets/pages/S1Home.ets:1674` | 结果页「完成」按钮：原内联复位 → `this.closeBatchResult()` |
| `app/entry/src/main/ets/pages/S1Home.ets:2234` | 结果 sheet 的 `onDisappear`（下滑关闭）同样走 `closeBatchResult()` |

顶栏「已选 N / 全不选 / 删除 / 完成」与底部「套用配方 / 导出 / 删除」都读 `homeSel.active` / `homeSel.ids`，
所以清这两项即可同时收掉按钮组与卡片勾圈（卡片勾圈条件 `homeSel.active && homeSel.ids.has(id)`）。

### 验收（模拟器 127.0.0.1:5555，`uitest dumpLayout` 前后对比）

前置：设备上装的是 **0.48.2（`bm dump` updateTime=2026-11-08 19:22:26）**，**不含**本批修复，
因此本轮只能取到「修复前」的 dump；修复后 dump 需安装 20:25:57 那份 `latent-default-signed.hap` 后重跑同一流程。

**修复前（0.48.2，实机复现缺陷）**

1. 首页多选 6 张 → 点「导出」`[460,2335][861,2489]` → 画质面板 → 「预览画质」→ 12s 后结果页出现：
   `成功 6 张` `[56,2433][1264,2503]`、`已保存到：/data/storage/el2/base/haps/latent/files/exports/batch`、
   `完成` 按钮 `[56,2632][1264,2800]`。
2. 点「完成」(660,2716) → 结果页消失，**dump 里仍然存在**：

| 残留控件 | bounds（px） | 应为 |
|---|---|---|
| `已选 6` | `[56,180][318,287]` | 消失 |
| `全不选` | `[564,164][844,304]` | 消失 |
| `删除`（顶栏） | `[1040,164]` 右侧按钮 | 消失 |
| `完成`（顶栏） | `[1040,164][1264,304]` | 消失 |
| `套用配方` | `[31,2335][432,2489]` | 消失 |
| `导出` | `[460,2335][861,2489]` | 消失 |
| `删除`（底栏） | `[888,2335][1289,2489]` | 消失 |

dump 存档：`qa_tmp/v0483-before.json`（多选态）、`qa_tmp/v0483-q.json`（画质面板）、
`qa_tmp/v0483-q2.json`（结果页）、`qa_tmp/v0483-after.json`（点完成后仍残留多选条）。

**修复后期望（安装后复测脚本，逐条比对上面 7 行是否全部消失 + 卡片无勾圈）**

```bash
HDC="/d/Software/DevEco Studio/sdk/default/openharmony/toolchains/hdc.exe"
"$HDC" -t 127.0.0.1:5555 shell "aa force-stop com.latentfilm.app; aa start -b com.latentfilm.app -a EntryAbility"
# 多选 2 张 → 导出 → 预览画质 → 等结果页 → 点「完成」
MSYS2_ARG_CONV_EXCL='*' "$HDC" -t 127.0.0.1:5555 shell "uitest dumpLayout -p /data/local/tmp/after.json"
MSYS2_ARG_CONV_EXCL='*' "$HDC" -t 127.0.0.1:5555 file recv /data/local/tmp/after.json qa_tmp/v0483-after-fixed.json
python -c "import io,json;d=json.load(io.open('qa_tmp/v0483-after-fixed.json',encoding='utf-8'));t=[];f=lambda n:[t.append(n['attributes'].get('text','')) or [f(c) for c in n.get('children',[])]][0];f(d);print([x for x in t if x])"
# 期望：列表里不再出现 已选/全不选/套用配方/导出/删除
```

> ⚠️ 结论标注：① 的**代码修复已落地并编进 20:25:57 的 HAP**（`ets/modules.abc` 内含 `closeBatchResult`），
> **设备端 after dump 待装后补**（本轮禁止安装）。修复前缺陷 dump 已实测取证。

---

## 2. ② FR-141 读数单击弹输入 / 长按归零 / 越界夹取

| file:line | 改动 |
|---|---|
| `app/entry/src/main/ets/model/printParams.ets:459` | `export interface UiInputResult { ok; value; clamped; message }` |
| `app/entry/src/main/ets/model/printParams.ets:475` | `export function parseUiInput(spec: SliderSpec, text: string): UiInputResult`：只取数字/`.`/`-`/`+`（容忍 `1.00×`、`65 CC`）；非法 → `ok=false, message='请输入 min – max'`；越界 → `snapUi` 夹到 min/max 且 `clamped=true, message='超出范围，已夹到 X'`；合法 → `snapUi` 吸附 |
| `app/entry/src/main/ets/components/PrintSlider.ets:138` | `commitInput()`：`!ok` → toast + **不关面板**；`clamped` → toast 后照常 `emitDraft`+`onCommit`+关面板；合法直接 `onCommit` |
| `app/entry/src/main/ets/components/PrintSlider.ets`（`readout()`） | 读数 `Text` 换手势：`GestureGroup(Exclusive, LongPressGesture({duration:600})→zero(), TapGesture({count:1})→openInputSheet())`；**单击不再归零**；非行模式读数同样接入并加 `.responseRegion({x:-8,y:-12,width:60,height:44})`（44vp 热区） |
| `app/entry/src/main/ets/components/PrintSlider.ets`（`inputSheet()`） | `bindSheet(FIT_CONTENT)` 面板：标题 + 当前值/单位后缀 + `TextInput(NUMBER_DECIMAL)` 自动聚焦 + `取消 / 确认`，深色（`DARK.bgSurface`），约 45 行（< 200 行上限）；取消不调 `onCommit`，不改值 |

保留原「双击刻度尺归零」与「归零」标签，长按 600ms 归零。

**验证**：`compat.test.mjs` 3 条纯函数单测（合法 / 越界夹取 / 非法输入）。

---

## 3. ③ FR-143 RAW 提示前置

| file:line | 改动 |
|---|---|
| `app/entry/src/main/ets/services/imageService.ets:494` | 新增 `export function isXTransProbe(make, decoder): boolean`（机型含 `FUJIFILM` 或 decoder 含 `xtrans`） |
| `app/entry/src/main/ets/services/imageService.ets:520` | `prepareRaw()` 在 `probeRawFile()` 之后、`prepareRawNative()` **之前**：`lossyDng` → 抛 `RAW_LOSSY_DNG`；`xtrans` → 立即 `logImport('raw xtrans probe make=... decoder=... note=<RAW_XTRANS_NOTE>')`，并把 `RAW_XTRANS_NOTE` 作为 `scaledNote` 交给导入页 toast |

文案表落在 `doc/05-开发文档/139-v0.48.3-小修批次.md` §3.1（6 条：`RAW_LOSSY_DNG` / `RAW_XTRANS_NOTE` /
`RAW_NOT_RAW` / `RAW_DECODE_FAILED` / `rawHalfSizeNote` / `probeVerdict().message`），
`87-FR20b-LibRaw接入.md` §4.1 加了指向该表的指针。

**验证**：静态（本批不构建），模拟器无 Vulkan 不做渲染类结论。

---

## 4. ④ FR-140 无效「胶片 × 相纸」闸统一

| file:line | 改动 |
|---|---|
| `app/entry/src/main/ets/model/materials.ets:411` | 新增纯函数 `ensureCompatiblePaper(filmId, paperId): CompatResult{paperId,changed,message}`：不兼容 → **自动切该胶片默认相纸**（`defaultPaperFor`）并给中文 message；相纸 id 不存在 → 兜底默认相纸；film 不认识 → 相纸有效则不动 |
| `app/entry/src/main/ets/viewmodels/EditorVM.ets:1802` | 新增 `private ensureCompatible(filmId, paperId, toast=true)`：调用纯函数 + toast/`notice`/`LogService('auto_pair ...')` |
| `app/entry/src/main/ets/viewmodels/EditorVM.ets:1817` | `switchFilm`：不再拒绝，自动落到新胶片默认相纸并 toast |
| `app/entry/src/main/ets/viewmodels/EditorVM.ets:1858` | `switchPaper`：不再直接 return；默认纸恰好是当前纸时只提示不改值 |
| `app/entry/src/main/ets/viewmodels/EditorVM.ets`（`applyRecipe`） | 单张套配方 / 打开旧项目：`toast=false` 静默修，`notice` 留原因 |
| `app/entry/src/main/ets/pages/S1Home.ets:508` | 批量套配方：`applyPlan` 之后、**`saveRecipe` 之前**修好（写盘不留非法组合），`console.info` 记一条 |

规则表（`isCompatible`）：`bw-negative` × `RA-4` → 不兼容（切 `ilford_multigrade_iv_rc`）；
`color-*` × `B&W` → 不兼容（Fujifilm → `fujifilm_crystal_archive_typeii`，其余 → `kodak_portra_endura`）；
`none` 胶片 → 任意相纸；未知胶片 → 相纸有效则不动。完整表见 `139-...md` §4.2。
提示文案：`「Tri-X 400」不支持彩纸，已切到 Multigrade IV RC` / `「Portra 400」不支持黑白纸，已切到 Portra Endura` /
`「X」没有可用相纸，已切到 Y`。

**验证**：`compat.test.mjs` 3 条（黑白×彩纸切黑白纸 / 彩色×黑白纸切彩纸 + 相纸不存在兜底 / 合法组合原样返回不改写不出提示）。

---

## 5. 门禁与单测

| 命令 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | 全绿；新增 `compat.test.mjs` **6 passed, 0 failed**（②3 + ④3），其余套件（128 / 32 / 21 / 31 …）全过 |
| `python engine-ohos/scripts/check-ui-compliance.py` | 扫描 92 个 `.ets`、47 处图标、13 个 `@Entry` → **FAIL 0 · WARN 0 · RESULT: PASS** |
| `python engine-ohos/scripts/check-invisibles.py .` | 通过（无不可见字符） |

未执行（本轮禁止）：`build-hap.sh` / `verify-release.sh --submit` / HAP 安装。
