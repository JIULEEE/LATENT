# v0.49.0 审查修复报告

> 范围：`qa_tmp/review-v049.md` 的 2 阻断 + 10 重要 + 低成本建议。
> 约束：本轮**不构建、不改 `app/AppScope/app.json5`、不安装**（真机被验收代理占用）。

## 0. 门禁

| 项 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | 全绿（新增 normalize 4 / input 4 / xtrans 2；既有 128 + 22 + 其余套件全过） |
| `python engine-ohos/scripts/check-ui-compliance.py` | PASS，FAIL 0（97 个 .ets / 47 处图标 / 13 个 @Entry） |
| `python engine-ohos/scripts/check-invisibles.py .` | 通过 |
| `python engine-ohos/scripts/check-fr-table.py` | 180 个引用，问题 0 |

## 1. 阻断

### B1 老工程缺 `overscan_pair` → 非法 JSON

- **改法**：读取侧统一补齐，而不是在序列化处打补丁。
  - `app/entry/src/main/ets/services/projectStore.ets:462-469`：`readRecipe()` 返回前统一
    `normalizePrint` / `normalizeShoot` / `normalizeFrame`，并重跑 grade/lgg/curves/hsl/geometry 解析。
  - `app/entry/src/main/ets/services/batchExport.ets:415-421`：批量 `fullDelta()` 对
    `frame` / `print` / `shoot` 全部 normalize。
  - `app/entry/src/main/ets/viewmodels/EditorVM.ets:3712`、`:3755-3756`：历史快照与撤销回放同样 normalize。
- **为什么**：`undefined` 进 `JSON.stringify` 会直接丢键或写出非法片段；只在写盘侧补，
  仍会有「历史/配方/批量」三条入口漏网。
- **验证**：`normalize.test.mjs` 第 1 条断言 `frameJson()` 不含 `undefined` 且恰好 19 键；
  第 2 条断言 `135_half` 保留 true、其它画幅强制 false。

### B2 批量导出双帧不拼版

- **改法**：新增 `app/entry/src/main/ets/services/pairCompose.ets:53` 的
  `composePairPrepared()`，编辑器 `EditorVM.ets:2951` 与批量 `batchExport.ets:251` 都调它；
  `filmPreviewService.ets:574` 复用同一 `pairCanvasRgba()`。
- **为什么**：旧批量只把原图交给引擎，引擎按 37:24 切成两窗 → 两格各是半张照片。
- **验证**：`batchExport.prepare()` 在 `pairWanted` 时先拼版再 `item.prepared = composed`；
  拼版失败直接抛 `双帧拼版失败`，不再静默降级。

## 2. 重要项

| # | 位置 | 改法 | 验证 |
|---|---|---|---|
| M1 | `EditorVM.ets:2945-2951` | 16bit + 双帧：清 `overscan_pair`，提示「16bit 源暂不支持双帧，已按单格导出」 | 代码路径 + 文案；不再出现「说单格、发 pair=true」 |
| M2 | `EditorVM.ets:2737`；`S2Editor.ets:2292-2345,2565,4946`；`geometryParams.ets:541-580` | 双帧锁 37:24：比例卡只留「整幅 / 37:24」，手柄不降自由比例；开启时 `fitCropToAspect()` 夹回越界裁切 | 静态检查 + 单测 `fitCropToAspect` 由 geometry 套件覆盖 |
| M3 | `pairCompose.ets:26,53-70`；`halfFrame.ets:121` | 拼版前按 `BORDER_PIXELS*24/37`（≈7.78MP）压源图，输出 ≤12MP；`halfPairCanvasAsync()` 每 128 行让出 | 代码审查；`half_frame.test.mjs` 仍 22 条全过 |
| M4 | `EditorVM.ets:1238-1245` | 打开工程只提示不改：保留配方相纸，toast「此工程用了不兼容的相纸，已按当前设置显示」；仅用户换胶片/相纸时才自动切 | 代码路径；`ensureCompatible` 仍只服务主动切换 |
| M5 | `batchExport.ets:235,249`；`S1Home.ets:542,585,1663` | 批量结果 `notes[]` 标注「相纸已改为 X」；套配方成功 toast 追加「N 张相纸已改为 X」 | 结果清单新增「说明」区 |
| M6 | `model/xtrans.ets:1-36`；`imageService.ets:525-526,550` | 按 Model 精确白名单（X-T1..T5 / X-Pro1..3 / X-E1..4 / X100 / X-H1/H2 / GFX 50/100）；未知机型不拦 | `xtrans.test.mjs` 2 条 |
| M7 | `PrintSlider.ets:167`；`printParams.ets:475` | `spec.min < 0` 时 `InputType.Normal`，允许前导 `-` | `input.test.mjs` 负数 2 条 |
| M8 | `printParams.ets:475-505` | 只接受 `.` / `,` 小数点；`/[0-9][eE]/` 拒绝科学计数法并提示「请输入数字」 | `input.test.mjs` 逗号/科学计数法 2 条 |
| M9 | `EditorVM.ets:3712,3755-3756` | 读历史/撤销回放走 `normalizeFrame()` | `normalize.test.mjs` 第 2 条 |
| M10 | `projectStore.ets:462-469`；`batchExport.ets:415-421` | 同一 normalize 覆盖 `shoot` / `frame` / `print` / `grade` | `normalize.test.mjs` 第 3/4 条 |

## 3. 建议项（做了 4 条 + 1 条纯注释）

- **S1** `halfFrame.ets` 拼版 stride 改用取整后的 `sw*4`。
- **S2** `filmPreviewService.ets` 切双帧时清 `paths/failedIds/rev`，避免旧 rev 预览残留。
- **S3** `PrintSlider.ets` 值未变不 `emitDraft` / 不 `onCommit`（确认、归零、步进三处）。
- **S4** `PrintSlider.ets` 软键盘「完成」直接提交（`onSubmit` + `EnterKeyType.Done`）。
- 另：`frameParams.ets` 注释 18→19 键（S5，纯注释，不计入建议项）。

## 4. 未做 / 说明

- S6（批量 sheet 竞态）、S7（X-Trans 说明被半尺寸覆盖）、S8（裁切预览）未做：
  都涉及交互流程重排，超出本轮「审查修复」范围，建议下轮单独处理。
- 未构建、未安装，真机渲染/键盘/转场观感待验收代理补测。
- 文档已同步：`doc/05-开发文档/140-135半格双帧.md` §7；`doc/05-开发文档/139-v0.48.3-小修批次.md` §6。

---

B1 已修好：读取侧统一 normalizeFrame，缺 overscan_pair 不再产生 undefined JSON。
B2 已修好：批量与编辑器共用 composePairPrepared，双帧工程批量导出会拼版。
M1–M10 完成 10/10，均有 file:line 与验证方式。
新增单测 10 条：normalize 4、input 4、xtrans 2，run.sh 全绿。
S 做了 S1/S2/S3/S4 四条（另修一条纯注释 S5）。
静态门禁：check-ui-compliance FAIL 0；invisibles / FR 表通过。
本轮未构建、未改 app.json5、未安装。
真机观感与性能结论待验收代理补测。
