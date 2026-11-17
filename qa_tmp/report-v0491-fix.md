# report · v0.49.1 真机 5 项 FAIL 修复

- 依据：`qa_tmp/acc0490/report.md`（v0.49.0 真机复验，5 FAIL）
- 范围：只改 ArkTS + 单测 + 文档；**未构建、未安装、未改 `app/AppScope/app.json5`**
- 门禁：`bash engine-ohos/tests/arkts/run.sh` → **EXIT=0**（日志 `qa_tmp/acc0491-tests.log`）

---

## F1 半格双帧成片 3606×3332 = 1.082

### 根因（不是拼版公式错）

由引擎片门常量反推：

- `engine-ohos/upstream/engine/src/pipeline/overscan.cpp:123`：`135_half = 35 / 24 / 18`
- `overscan.cpp:79`：`kPairAdvanceMM = 19.0`
- 双窗闸：`gate_long = 18 + 19 = 37`、`gate_short = 24` → **37:24**

拼版画布实测 **3522×2284**，`3522/2284 = 1.54168`（37:24 误差 0.001%）。
导出 3606×3332 是 `overscan.cpp` 的**整条 35 mm 胶片画布**：

| 区域 | 像素 | mm |
|---|---|---|
| 片门内容 | 3522×2284 | 37×24 = **1.5417** |
| 沿片黑边 ×2 | 42+42 | 0.44×2 |
| 片基/齿孔 ×2 | 524+524 | 5.5×2 |
| 导出整幅 | **3606×3332** | 37.88×35 = **1.082** |

`3606−84 = 3522`、`3332−1048 = 2284`；真机窗宽 1721/87/1722（±8px 量测）也落在 3522 上，
单窗 1721.5/2284 = 0.754 ≈ 18/24。**送进引擎的画布本来就是严格 37:24，1.082 是含片基的成片。**

### 改法

- 不改拼版公式（改了会把片边/齿孔效果裁掉）；
- 把 37:24 变成运行期硬断言：`app/entry/src/main/ets/services/pairCompose.ets:70`
  `const err = halfPairRatioError(geo.width, geo.height); if (err > 0.005) throw …`
- 日志追加 `ratio_err=0.000%`，验收看这行，不看 JPEG 整幅比例。

> 若产品口径坚持「导出的 JPEG 必须 37:24」，那是导出侧裁掉片基（另一项产品决策），
> 不属于本轮 bug；已写入遗留。

---

## F2 关闭「半格双帧」不回单窗

### 根因

1. `setFrameDraft('overscan_pair', false)` 只把 `frame.overscan_pair` 置 false；
   开启时 `fitCropToAspect(..., 37:24)` 写进 `geometry.crop` 的 `crop_h=0.8647` 原样残留。
2. `prepareBorderFrame()` 见 `!isNeutralGeometry(geometry)` 就 `return false`（设计上几何由引擎裁），
   于是既没复位裁切，也没把 `prepared` 从拼版图换回源图 → 引擎拿 24×18 单窗片门量 37:24 图：
   `render: FAILED status=-5 … gate's shape (24 x 18)`。

### 改法

- `app/entry/src/main/ets/viewmodels/EditorVM.ets:2763` 新增 `resetCropToGate(format)`：
  `centeredCrop(dims, gateAspect(..., frameRatioFor(format)), 0)`，保留旋转/镜像/锁门。
- `EditorVM.ets:2742` 起：`overscan_pair=false` 或「双帧状态下换画幅」时调用它。
- `EditorVM.ets:2954 prepareBorderFrame()`：检测到 `cropPair` 且不再双帧时，
  先 `adoptPrepared(uncroppedPrepared)` 并清 `cropPair/cropFormat`，返回 true 触发重建。

单测：`3574×2681` 上 37:24 残留 `crop_h=0.8647` → 复位后 `crop_h≈0.9998`（源比 4:3 窄 0.02%），
`(w×3574)/(h×2681) = 4/3`（误差 <1e-9）。

---

## F3 16bit 源 + 双帧 → 单窗「画幅比例不匹配」

### 根因

`prepareBorderFrame()` 的 16bit 分支清掉 `overscan_pair` 后**直接 `return false`**；
后面的单窗裁切又因 `nativeToken` 跳过（避免退回 8bit 预览）。
结果 3:2 的 16bit 源原样送引擎，单窗片门 24:18 拒绝。

### 改法

- 清 pair 后**继续走单窗分支**（`EditorVM.ets:2966` 起不再 return）。
- 16bit 单窗改用**引擎原生几何裁切**：把 `geometry.crop` 设为居中的片门矩形
  （`halfGateCrop(dims, frameRatioFor(format))`），`node_geometry`（`pipeline.cpp:644`）
  在 overscan（`pipeline.cpp:2246`）之前完成裁切，`nativeToken`/位深不变。
- 已对齐时（±1%）只记 `cropFormat`，不重建。

单测：16bit 单窗裁到 4:3，双窗裁到 37:24，两者裁切框宽度差 >1%。

---

## F4 批量双帧

### 根因

与 F1/F3 同根：批量只拼版、不预裁单窗，16bit 项直接把 3696×2477（3:2）送进 135_half
片门 → `3696 x 2477 frame is not the 135_half gate's shape`；8bit 成功件同样带 1.082 的
整幅（内容区仍是 37:24）。

### 改法

- `app/entry/src/main/ets/services/batchExport.ets:263`：**单窗出片前一律先按片门居中裁切**：
  - 8bit：`cropPreparedToAspect(prepared, gateRatio)`（`pairCompose.ets:99`，同一份实现）；
  - 16bit：写 `recipe.geometry.crop = halfGateCrop(...)`，走引擎原生裁切、不降位深；
  - 已合片门（±0.5%）则跳过，避免无谓重编码。
- 拼版仍调用 `composePairPrepared()`，与编辑器唯一入口相同；单测用源码断言
  `EditorVM.ets` / `batchExport.ets` 都含 `composePairPrepared(`，且 `pairCompose.ets`
  只定义一次。

---

## F5-R1 批量套配方后缩略图不刷新

### 根因

`S1Home.applyPresetToSelection()` 只 `saveRecipe()`；`thumb.jpg` 是导入时生成的 480px 图，
时间戳停在 22:13（recipe 22:46），首页 `Image` URI 未变 → 看起来没生效。

### 改法

- `app/entry/src/main/ets/services/projectStore.ets:341` 新增 `refreshThumb(id)`：
  从 `source.jpg` 重写 `thumb.jpg`（同 `writeThumb` 尺寸/质量），失败只记日志不阻断。
- `app/entry/src/main/ets/pages/S1Home.ets:530`：`saveRecipe` 之后 `await refreshThumb(id)`。
- `reload()` 已走 `rowSource.setRows()` → `notifyDataReload()`，无需再改。

---

## F5-R2 JPEG 导出后紧接 TIFF 报「会话未建立」

### 根因

JPEG 导出成功后会销毁会话（A-2）；`exportDI()` 开头直接以 `!sessionOpen` 报错返回，无 TIFF 落盘。

### 改法

- `app/entry/src/main/ets/model/exportPolicy.ets:8`：`needsSessionRebuild(sessionOpen, token)`。
- `app/entry/src/main/ets/viewmodels/EditorVM.ets:3452 exportDI()`：
  无会话 → `markPendingRebuild()` + `await rebuildShoot()`，成功再继续；
  重建失败才报「会话重建失败：<renderError>」。与 `pushPrintCommit()` 同模式。

单测 `export_di.test.mjs`：真值表 3 种；并断言 `exportDI` 源码块中
`await this.rebuildShoot()` 出现在错误文案 `'会话未建立，先等首帧渲染完再导出 DI'` 之前。

---

## 单测证明

`bash engine-ohos/tests/arkts/run.sh`（EXIT=0）：

- `half_frame.test.mjs`：**22 → 28 passed, 0 failed**
- `export_di.test.mjs`（新增）：**3 passed, 0 failed**
- 其余全部套件通过（geometryParams 52、gradeParams 83、printui 31、compat 6 …）

关键断言（贴实际数值）：

```
ok 37:24：4000×2681 拼版 = 4134×2681，比例误差 <0.05%
   4134/2681 = 1.54203，相对 37:24 误差 0.020%
ok 单窗 18:24：横幅裁成 4:3、竖幅裁成 3:4（引擎 gate 24×18）
ok 缝宽 = 整幅的 1/37（3600×2400 → 3700×2400，缝 100px）
   100/3700 = 0.027027 = 1/37
ok 关闭双帧复位：37:24 的 crop_h=0.8647 → 单片门 4:3（h=1）
   reset.h = 0.9998135, resetAspect = 1.3333333
ok 16bit 预裁：居中裁到片门形状（单窗 24:18），不再用 37:24
ok 批量与编辑器同函数
```

## 验证方式（下一轮出包后）

1. 真机设 135 半格 + 双帧，导出后量**内容区**：`左右黑边各 ≈42px、上下片基各 ≈524px`，
   `(W-84)/(H-1048) = 1.5417`；日志应含 `frame: pair compose … ratio_err=0.000%`。
2. 关双帧：`grep camera_hal | grep geometry_crop_h` 应为 1（或 0.9998），
   不再出现 `status=-5 … gate's shape (24 x 18)`。
3. 16bit TIFF 开/关双帧各导一次，均无「画幅比例不匹配」。
4. 批量选双帧 + 16bit 混排：成功件内容区 37:24，16bit 件自动按单窗 24:18。
5. 套配方后 `ls -l 项目/thumb.jpg` 时间应晚于本次操作；首页卡片刷新。
6. 先导 JPEG 再立刻导 TIFF，应成功落盘，日志含 `DI session missing -> rebuildShoot`。

## 遗留

- **真机验收待补**：本轮未构建/未安装，以上均为静态 + Node 单测结论。
- **F1 口径**：若要求导出 JPEG 本体就是 37:24，需要导出侧再裁片基（产品决策，未做）。
- `halfPairRatioError` 的 0.5% 硬断言对极端小图（short < 100）可能因取偶超限，
  正常照片（≥1000）远低于阈值。
- 编辑器 8bit 单窗仍从 `source.jpg` 重解码裁切（质量优先），批量用 `prepared.rgba`；
  两者算法同源（`cropToRatio` + 居中裁），但重采样路径不同，像素级可能有 ±1 LSB 差异。
