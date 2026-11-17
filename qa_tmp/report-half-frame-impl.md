# 135 半格双帧（A 档）实现报告 · v0.49.0

调研依据：`qa_tmp/report-half-frame.md`（引擎侧已具备 `overscan_pair` / 双窗 / 逐窗背印 / `date_imprint_text_b`）。
本轮只做 App 侧：**同一张照片**印两格（18×24 ×2 + 1 mm 缝，整幅 37:24）。

## 1. 改动文件与行数

| 文件 | 性质 | 行数（约） |
|---|---|---|
| `app/entry/src/main/ets/model/frameParams.ets` | 改 | +30 / −2（`overscan_pair` 键、`PAIR_*` 常量、`frameGateRatio()`、6 个序列化函数） |
| `app/entry/src/main/ets/model/halfFrame.ets` | **新增** | 120 |
| `app/entry/src/main/ets/model/types.ets` | 改 | +2（`RenderParams.overscan_pair?`） |
| `app/entry/src/main/ets/viewmodels/EditorVM.ets` | 改 | +62 / −20（pair 分支、`cropPair`、`composePairPrepared()`、`getPreviewPrepared()`、signature） |
| `app/entry/src/main/ets/services/filmPreviewService.ets` | 改 | +46 / −4（`pair` 参数、`pairPrepared()`、rev 与 `overscan_pair` 下发） |
| `app/entry/src/main/ets/pages/S2Editor.ets` | 改 | +26 / −4（`pillOn` kind=8、子选项胶囊、预览表重渲、预览源图改 `getPreviewPrepared()`） |
| `engine-ohos/tests/arkts/run.sh` | 改 | +7 |
| `engine-ohos/tests/arkts/frameParams.test.mjs` | 改 | +5 / −4（18 → 19 键；delta 步骤补 `135_half` + `overscan_pair`） |
| `engine-ohos/tests/arkts/half_frame.test.mjs` | **新增** | 174 |
| `doc/05-开发文档/140-135半格双帧.md` | **新增** | 84 |

未改动：`design/10-材料市场-数据.json`、`model/marketData.ets`、`app/AppScope/app.json5`、
`pages/S1Home.ets`、`components/PresetSheet.ets`、`services/batchExport.ets`。

## 2. 拼版几何推导（`model/halfFrame.ets`）

```
short     = min(srcW, srcH)                 // 短边不缩放
long      = evenUp(short × 37 / 24)         // 整幅沿片方向
tileAlong = evenDown(short × 18 / 24)       // 单格沿片方向 = 0.75 × short
gap       = long − 2 × tileAlong            // ≈ short / 24（1 mm）
```

- 横幅：画布 `long × short`，两格左右并排；竖幅：`short × long`，两格上下叠放；
- 裁切矩形 == 单格尺寸（1:1 中心裁、偏移取偶）⇒ 纯行拷贝、零重采样；
- 缝写 0，引擎不采样缝，但杜绝画面渗入第二格。

**实测误差**（单测 `.build/halfFrame.ts`，源图 3000×2000 与 2000×3000）：

| 量 | 值 | 期望 | 误差 |
|---|---|---|---|
| 整幅（横幅） | 3084 × 2000 | 37:24 = 1.541667 | 0.0216% |
| 整幅（竖幅） | 2000 × 3084 | 24:37 = 0.648649 | 0.0216% |
| 单格（横幅） | 1500 × 2000 | 18:24 = 0.75 | 0.000% |
| 单格（竖幅） | 2000 × 1500 | 24:18 = 1.3333 | 0.000% |
| 缝 | 84 px | 1 mm = 83.33 px | 0.8%（引擎容差 5%） |

## 3. 接线要点

1. **`overscan_pair` 是子开关，不是第 11 张卡**：卡片 id 直接当 `overscan_format` 用，
   引擎只认 `135_half`；加卡会引入引擎不认识的 id 并打乱 `check-market-data.py` 对账。
   UI 在「边框 · 135 半格」选中时，材料子切换行右侧出现胶囊「半格双帧」（`pillChip`，28vp，kind=8）。
2. **主会话**（`EditorVM.prepareBorderFrame`）：pair 分支在几何恒等判断**之前**（拼版不是“裁到片门比例”，
   引擎 `node_geometry` 再按 37:24 裁是恒等）；16bit 源跳过并提示，不静默降位深；`cropPair` 并入
   `currentSignature()` 保证开关切换会走重建路径；关边框时一并还原未裁原图。
3. **卡片预览**（`filmPreviewService`）：`135_half` + pair 时先拼版再渲，`overscan_pair` 只对
   `135_half` 下发；rev 加 `pair=`，开关切换换文件名不串味。
4. **预览源图**：新增 `EditorVM.getPreviewPrepared()`（返回 `uncroppedPrepared ?? prepared`），
   胶片/边框/相纸三处预览改用它 —— 否则主会话拼成两格后，其它片门会拿“两格图”再裁一次。
5. **撤销/配方**：`overscan_pair` 进 `frameDelta` / `frameJson`；`withFrame` / `normalizeFrame` 在
   `overscan_format ≠ 135_half` 时强制清 false，老配方缺键补 false。

## 4. 门禁结果

| 命令 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | 全绿（含新增 `half_frame` 22 项；`frameParams` 32 项） |
| `python engine-ohos/scripts/check-market-data.py` | PASS（films 28/28、papers 7/7、frames 10/10） |
| `python engine-ohos/scripts/gen-market-data.py --check` | PASS（marketData.ets 与 JSON 同步） |
| `python engine-ohos/scripts/check-ui-compliance.py` | FAIL 0 · WARN 0 · RESULT: PASS（47 处图标） |

新增单测覆盖：
1. 常量与 `frameGateRatio`（24/37，非 135_half 不生效）；
2. 横幅/竖幅画布 37:24 与单格 18×24 误差 <0.5%、缝 1 mm、裁切矩形==单格；
3. 像素搬运：第一格/第二格内容一致且等于源图中心裁切、缝整行黑、无越界写；
4. 开关往返：默认 false、开 → delta 只有 `{"overscan_pair":true}`、关回与初始 `sameFrame`、
   换画幅自动清 pair、`normalizeFrame` 收敛；
5. 配方往返：`frameJson → parse → normalize` 恒等、19 键、`1/ratio == 37/24`。

## 5. 与调研报告的差异

- 报告建议“必要时同步 `FRAME_FORMATS` 计数与 `design/10-材料市场-数据.json`”——本轮**未新增画幅卡**，
  `FRAME_FORMATS` 仍是 10 项，故市场数据与 `marketData.ets` 无需变更（两脚本 PASS 佐证）。
- 报告建议“卡片下加一行子选项”——材料页底部行高固定（`MATERIAL_SUB_H`），加行会挤压卡片区；
  改为**同一行右侧的胶囊**，仍是 28vp 的 `pillChip` 视觉，热区 44vp（`responseRegion`）。
- 额外发现并修掉一个报告未提的坑：预览服务原本吃 `vm.getPrepared()`，主会话拼版后会污染其它片门预览，
  已改用 `getPreviewPrepared()`。

## 6. 遗留

- B 档（两张不同照片）未做，需要第二个源图通道与 `date_imprint_text_b` 独立输入。
- 16bit 源暂不支持拼版（同既有边框裁切策略：跳过 + 提示）。
- 真机/模拟器被验收代理占用，**本轮未构建、未安装**；渲染观感与帧率待真机补测。

---
新增/改动文件数：10（新增 3：`halfFrame.ets`、`half_frame.test.mjs`、`140-135半格双帧.md`；改 7）
单测数：新增 22 项（`half_frame.test.mjs`），`frameParams.test.mjs` 32 项同步到 19 键
几何误差：整幅 0.0216%，单格 0.000%，缝 0.8%（容差 5% / 验收线 0.5%）
开关默认值：`overscan_pair = false`（仅 `overscan_format === '135_half'` 时可见可开）
遗留项：B 档双图、16bit 拼版、真机观感验收
