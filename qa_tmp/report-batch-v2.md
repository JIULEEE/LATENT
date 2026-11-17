# 批量套配方与批量导出（v0.52.2 收口）

日期：2026-11-09
范围：首页多选 → 选官方/我的配方 → 串行渲染 3400 长边 → 一次 picker 写 N 个 → 进度/取消/结果摘要
版本：v0.52.2（**未升版本号**，**未打 arm64**）

## 1. 重复实现判定：保留哪套、删了哪些

仓库原先已有 11-08 的 C1-d 批量导出（`BatchExporter` + `batchMath` + `PresetPickerSheet`），本轮又建了 `batchService` + `BatchSheet`。收口结论：

**保留**
- `services/batchExport.ets`：已具备串行会话、一次 picker 批量落盘、进度、取消、失败清单、`files/exports` 回退；本轮只加 `fitLongEdge`、`presetBody`、调试副本。
- `model/batchMath.ets`：文件名/进度/阶段/结果文案，新增 `mergeBatchRecipe` 和取消语义纯函数。
- `components/BatchSheet.ets`：唯一配方抽屉，官方 + 我的两段，选中后显示「将套用到 N 张」+「3400 长边 JPEG」+ 开始。
- `pages/S1Home.ets`：只保留 `BatchSheet` 一个引用。

**删除**
- `components/PresetPickerSheet.ets`：被 `BatchSheet` 完全取代（旧版只有「我的配方」，没有官方配方、数量确认和 3400 档位）。
- `services/batchService.ets`：其 `summarizeBatch` 与 `batchMath.batchSummary` 重复，`mergeBatchRecipe` 属于 `BatchExporter` 的合并职责；逻辑已并入 `batchMath`，不再保留第二份服务。
- `engine-ohos/tests/arkts/batch_service.test.mjs`：随重复服务删除；合并/取消断言并入既有 `batch.test.mjs`。

**为什么保留旧核心**：`BatchExporter` 是唯一已经打通「引擎会话 → 渲染 → 一次 picker 写 N 个 uri → 回退目录」的实现，重写风险高；新 `BatchSheet` 只补 UI 与官方配方入口，不复制队列。

## 2. 合并策略（用户几何/裁切不被覆盖）

`model/batchMath.ets::mergeBatchRecipe(current, preset)`：

1. 先走既有 `applyPlan(current, preset)`：配方替换胶片/相纸/印相/前期/边框/调色等显影参数；
2. **强制保留项目专属字段**：`geometry`（含 crop）、`localAdjust`、`sourceWidth/sourceHeight/sourceBits`、`createdAt/updatedAt`；
3. 胶片与相纸工艺不兼容时 `ensureCompatiblePaper` 落回默认相纸，返回 `paperNote`，由结果清单逐项标注「相纸已改为 X」；
4. 渲染成功后才 `saveRecipe` 写回，渲染失败 recipe 不动。

对应单测：`批量合并保留项目几何/裁切与局部调整，不被配方覆盖`。

## 3. 并发模型

- **严格串行**：`for (let i = 0; i < total; i++) { await this.runOne(...) }`，不并发开引擎会话；峰值内存 ≈ 一张 prepared + 一个会话。
- 单项 `finally` 必关会话、释放 prepared；单项异常只写 `failed`，继续下一项。
- 取消：`cancel()` 只置标记；下一项开始前 `batchShouldStop()` 检查。当前项完整跑完，已完成文件保留，剩余跳过；最后一项期间取消不算取消（`batchCancelled()`）。
- 批量期间 `batchLocked()` 拦首页卡片、顶栏、底栏入口；跨页编辑器互斥仍沿用 `engineLock`（编辑器活跃时拒绝开批量）。

## 4. 失败处理

- 单项失败：`failed[{id,name,reason}]`，不中断整批；结果页「项目名 + 原因」。
- 保存到用户位置失败：`dirFailed=true`，回退 `${filesDir}/exports`，逐项复制；复制失败的项才进失败清单。
- 调试副本：设置「导出同时保留文件副本」开启时，成功保存后再复制一份到 `files/exports`，复制失败只加 note，不影响用户文件。
- 批量档位固定 3400 长边：`upscaleToLongEdge: 3400` + `fitLongEdge: 3400`，mock/小图放大，超大图压回；`exportService.pixelMapFromRgba` 之后以 `getImageInfo()` 实际尺寸为准，避免平台按缓冲区大小生成像素图时误判。

## 5. 单测原文（`engine-ohos/tests/arkts/batch.test.mjs`）

```js
ok('取消语义：当前项跑完，剩余项跳过；最后一项期间取消不算取消', () => {
  assert.equal(B.batchShouldStop(false), false);
  assert.equal(B.batchShouldStop(true), true);
  assert.equal(B.batchCancelled(true, 2, 5), true);
  assert.equal(B.batchCancelled(true, 5, 5), false);
  assert.equal(B.batchCancelled(false, 2, 5), false);
});

ok('批量合并保留项目几何/裁切与局部调整，不被配方覆盖', () => {
  const cur = recipe();
  cur.geometry.crop = { x: 0.123, y: 0.2, width: 0.5, height: 0.4 };
  cur.localAdjust = { ...cur.localAdjust, radial: { amount: 0.7 } };
  const preset = presetBody('kodak_portra_400', 'kodak_portra_endura');
  preset.geometry = { ...cur.geometry, crop: { x: 0.9, y: 0.9, width: 0.1, height: 0.1 } };
  preset.localAdjust = { ...cur.localAdjust, radial: { amount: -0.7 } };
  const merged = B.mergeBatchRecipe(cur, preset).recipe;
  assert.equal(merged.filmId, 'kodak_portra_400');
  assert.equal(merged.geometry, cur.geometry);
  assert.equal(merged.localAdjust, cur.localAdjust);
  assert.equal(merged.geometry.crop.x, 0.123);
});
```

结果：`batch.test.mjs` **10 passed, 0 failed**；`bash engine-ohos/tests/arkts/run.sh` **EXIT=0**。
`python engine-ohos/scripts/check-ui-compliance.py`：**PASS，57 处图标，FAIL 0 / WARN 0**。

## 6. 模拟器验收（127.0.0.1:5555）

- 造 3 个项目：设置 → 关于 →「用内置样张打开编辑器」重复 3 次；首页多选「全选」显示「已选 3」。
- `BatchSheet`：官方配方 + 我的配方两段；选 `Portra 400` 后显示「将套用到 3 张」「Portra 400 · 3400 长边 JPEG」「开始」。
- 进度截图：`qa_tmp/batch-v2-progress1.jpeg`（1/3 · 正在导出）、`qa_tmp/batch-v2-progress2.jpeg`（2/3）、`qa_tmp/batch-v2-progress3.jpeg`（3/3）。
- 一次系统保存框：`qa_tmp/batch-v2-picker.jpeg`（将 3 项文件保存至“我的手机”）。
- 结果：`qa_tmp/batch-v2-result.jpeg` / 最终包 `qa_tmp/batch-final-v2-result.jpeg`，文案「成功 3 张」+「已由你选择位置保存 3 张」+「调试副本已保存到 .../files/exports」。
- `files/exports` 目录当前共 **12 个文件**（含 16:15 的 3 个修复前 1600 档、16:24/16:26 的 6 个 3400 档、16:30 最终包 3 个）。**最终一轮新增 3 个**：
  - `Portra_400_1109_20261109_163009803.jpg` — 3,091,371 B — **3400×2267**
  - `Portra_400_1109_20261109_163012992.jpg` — 3,091,371 B — **3400×2267**
  - `Portra_400_1109_20261109_163015691.jpg` — 3,091,371 B — **3400×2267**
- 日志：`export: mock upscale 1600x1067 → 3400x2267`（3 次）。
- 最终签名 HAP：`engine-ohos/dist/LATENT-v0.52.2-x86_64-sign.hap`，29,464,493 B，sha256 `ce7cd7e4a136741bbc2087c16ed531803e26a9b0da766ca97e5710a9c4df8943`，HAP 内 `.spv` 45/45。

## 7. 遗留

1. `files/exports` 里保留了修复前的 3 个 1600×1067 旧文件（模拟器 shell 无写权限，无法直接删）；最终产物以 16:30 的 3 个 3400×2267 为准。
2. mock 渲染不经过真实 Vulkan，帧率/显影观感未验；真机待补。
3. 批量只落 `files/exports` / 用户选择位置，不自动写系统相册（沿用旧设计，避免几十张触发媒体扫描）。
4. 取消不立即中断当前项（native render 无中途丢弃接口），UI 已提示「正在完成当前项」。
5. 未升版本号、未打 arm64；模拟器用 release 证书本地签名（DevEco 自动签名产物缺失时的手动兜底）。
