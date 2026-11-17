# report-crop-fix · G1 裁切退化修复（v0.52.2 / 5202）

模拟器 `127.0.0.1:5555`（`1276×2848`）· 2026-11-09 14:40–15:10 · 根 `D:/12423/Documents/project/SpektraLab-oh`
**模拟器验收，渲染观感真机待补**（模拟器为 mock 引擎，画面呈紫色占位，不代表最终观感）。

## 0. 结论

- 「重置 → 应用裁切」现在写回**满幅** `{0,0,1,1}`，不再写回旧裁切。
- 拖到极小被夹在 `MIN_CROP=0.05`：实测落盘 `w=0.05593803786574869, h=0.10407239819004521`，无 `0.000319`。
- 旧配方 `w=0.000319` 读取时修复为 `0.05`，日志原文 `crop: repaired 0.000319 -> 0.05`，只打一次。
- `geometryParams` 单测 58 passed / 0 failed；全量 `run.sh` EXIT=0。
- x86_64 HAP 构建/安装/启动成功：`LATENT-v0.52.2-x86_64-sign.hap` 29,398,826 B / sha256 `3792e0cf`，45 个 `.spv`。

## 1. 根因（file:line）

### 1.1 重置后应用写回旧裁切
- 修复前 `pages/S2Editor.ets` 的 `resetComposePage()`（现 `S2Editor.ets:2592-2599`）在 `CHIP_CROP` 分支只调 `resetPendingCrop()`，**没有动 `vm.geometry.crop`**。
- `applyCrop()`（现 `S2Editor.ets:2524-2553`）用的是 `composeCrop(g.crop, pendingCrop)`；提案满幅时 `composeCrop(旧crop, {0,0,1,1})` 数学上等于旧 crop，于是旧裁切原样写回。单测第 7 组用 `composeCrop(oldCrop, full) === oldCrop` 明确记录了这条旧行为。
- `components/CropOverlay.ets:266` 的 `onDraft = applyCropDrag(...)` 只产生提案，提交权在 `applyCrop()`，Draft/Commit 两份状态本身没有不同步；问题在“重置”只清了 Draft。

### 1.2 退化裁切可持久化
- 修复前 `model/geometryParams.ets:109` 的 `MIN_CROP = 1e-4`、`:505` 的 `CROP_MIN = 0.04`；`parseGeometry()` 只按 `1e-4` 兜底，`EditorVM.currentRecipe()` 直接把内存里的 `this.geometry` 写进 `recipe.json`，没有任何出口 clamp。
- 结果：历史配方里的 `w=0.000319` 能通过反序列化，并可在后续保存中继续落盘，重开后按 1×1 渲染。

## 2. 改法

| 文件 | 改动 |
|---|---|
| `app/entry/src/main/ets/model/geometryParams.ets` | `MIN_CROP = 0.05`；新增 `normalizeCrop(rect, logRepair)`（进/出统一不变量：`x,y ∈ [0,1)`、`w,h ∈ [MIN_CROP,1]`、`x+w≤1`、`y+h≤1`）；`clampCrop = normalizeCrop(..., false)`；新增 `isDegenerateCrop()`（`w*h < MIN_CROP²`，含 NaN）；`parseGeometry` 用 `normalizeCrop(..., true)` 并在值变化时打一次性 `crop: repaired …`（模块级 Set 去重）；`CROP_MIN = MIN_CROP`；引擎契约下界单独保留 `ENGINE_MIN_CROP = 1e-4` |
| `app/entry/src/main/ets/pages/S2Editor.ets` | 新增 `resetCrop()`：同时清 `pendingCrop` 和 `vm.geometry.crop`（满幅）并 `commitCompose()`；`resetComposePage()` 的裁切分支改调 `resetCrop()`；`applyCrop()` 在 `composeCrop` 后加 `isDegenerateCrop()` 兜底（拒绝提交 + 提示“至少保留 5% 宽高” + 日志 `crop: skip degenerate …`） |
| `app/entry/src/main/ets/viewmodels/EditorVM.ets` | `currentRecipe()` 的 `geometry` 改为 `clampGeometry(this.geometry)`，持久化出口再过一层 |
| `engine-ohos/tests/arkts/geometryParams.test.mjs` | 第 7 组 6 个用例：退化抬升、越界夹取、`clampCrop` 往返幂等、`isDegenerateCrop`、重置后再应用、旧退化配方修复 + 日志去重 |
| `engine-ohos/scripts/build-hap.sh` | `RES_BASE`（`--app`）89 → 90：另一代理新增 `rawfile/spk/io/DisplayP3.icc`（`services/iccService.ets:15` 引用），否则 rawfile 135 与期望 134 不符、构建中止。未改版本号 |

未触碰 `services/exportService.ets` 与 `app/entry/src/main/cpp/**`。

## 3. 单测原文（节选，`geometryParams.test.mjs:481-530`）

```js
console.log('\n7. G1 裁切退化修复：normalizeCrop / 退化保护 / 重置后再应用 / 旧配方修复');
ok('normalizeCrop：w=0.000319 抬到 MIN_CROP，x/y/w/h 全部满足不变量', () => {
  const c = G.normalizeCrop({ x: -0.2, y: 0.99, w: 0.000319, h: 0.000319 });
  assert.equal(c.w, G.MIN_CROP); assert.equal(c.h, G.MIN_CROP);
  assert.ok(c.x >= 0 && c.y >= 0);
  assert.ok(c.x + c.w <= 1 + 1e-12 && c.y + c.h <= 1 + 1e-12);
});
ok('normalizeCrop：越界 w/h 夹到 1，x/y 连带收回（x+w<=1）', () => { ... });
ok('clampCrop 与 normalizeCrop 同一组不变量，且往返幂等', () => { ... });
ok('isDegenerateCrop：w*h < MIN_CROP² 为 true，正常框为 false', () => { ... });
ok('重置后再应用：清掉生效裁切后 composeCrop(满幅, 满幅) == 满幅（旧逻辑会写回旧裁切）', () => {
  const oldCrop = { x: 0.2, y: 0.3, w: 0.4, h: 0.3 };
  assert.deepEqual(G.composeCrop(oldCrop, { x: 0, y: 0, w: 1, h: 1 }), oldCrop);
  assert.deepEqual(G.composeCrop({ x: 0, y: 0, w: 1, h: 1 }, { x: 0, y: 0, w: 1, h: 1 }),
    { x: 0, y: 0, w: 1, h: 1 });
});
ok('旧退化配方修复：parseGeometry 把 w=0.000319 读成 MIN_CROP 并打一次性日志', () => {
  // console.info 捕获 → 断言 'crop: repaired 0.000319 -> 0.05'，第二次读日志数不变
});
```

输出（`qa_tmp/g1/run-final.log`）：

```
==> node .../.build/geometryParams.ts
58 passed, 0 failed
ALL OK (geometryParams)
...
EXIT=0
```

`bash engine-ohos/tests/arkts/run.sh` 全量 EXIT=0；`check-invisibles.py`、`check-ui-compliance.py` 本轮此前均 PASS。

## 4. 模拟器三连证据

### A. 拖到极小 → 应用 → 退出重进（项目 `mw8woelfzekx`）

| 步骤 | dump/文件 | 数值 |
|---|---|---|
| 进裁切，初始框 | `qa_tmp/g1/crop-open.json` | `[57,720][1219,1494]`（1162×774px） |
| BR 角从 `(1180,1455)` 拖到 `(80,760)` 后 | `qa_tmp/g1/crop-degen.json` | 白框 `[57,720][122,801]`；网格 `x=79/100, y=747/774` |
| 点「应用裁切」后 `recipe.json` | 设备 `.../projects/mw8woelfzekx/recipe.json` | `crop={"x":0,"y":0,"w":0.05593803786574869,"h":0.10407239819004521}`（**非 0.000319，w/h ≥0.05**） |
| force-stop → 重启 → 点左侧缩略图重进 | `qa_tmp/g1/reenter-editor.json`、`reenter-editor.jpeg` | 编辑器正常加载，`sRGB · LIVE 62`，进程存活，无崩溃（画面为模拟器紫色 mock） |

### B. 「重置 → 应用」写回初始满幅（同一项目，先带 A 的 5.6% 裁切）

| 步骤 | dump/文件 | 数值 |
|---|---|---|
| 重进后进裁切（提案满幅） | `qa_tmp/g1/reset-crop-open.json` | 框 `[57,386][1219,1825]` |
| 点「重置」 | `qa_tmp/g1/reset-after-reset.json` | 框回到满幅 `[57,720][1219,1494]` |
| 点「应用裁切」 | `qa_tmp/g1/reset-after-apply.json` | 框仍 `[57,720][1219,1494]` |
| `recipe.json` | 设备 `.../mw8woelfzekx/recipe.json` | `crop={"x":0,"y":0,"w":1,"h":1}`，`updatedAt=1794207707530`（写盘已更新） |

### C. 旧退化配方读取修复（项目 `mw8vbpah3lwd`）

- 用 `hdc file recv/send` 把该项目的 `recipe.json` 中 crop 改成 `{"x":0,"y":0,"w":0.000319,"h":1.0}`，force-stop 后重启。
- `hilog` 原文：
  ```
  11-09 15:03:16.249 16191 16191 I A03d00/JSAPP: crop: repaired 0.000319 -> 0.05
  ```
  之后打开该项目（`qa_tmp/g1/repair-editor2.json`）再读同类配方，**没有第二条** `crop: repaired` → 一次性日志去重成立。
- 打开后日志 `recipe: restored … geometry={… "crop":{"x":0,"y":0,"w":0.05,"h":1} …}`（15:04:38.272），编辑器 `sRGB · LIVE 600`，无崩溃（`qa_tmp/g1/repair-editor2.jpeg`）。
- 注意：盘上 `recipe.json` 仍是旧值 `0.000319`，直到该项目下一次保存才被 `currentRecipe()` 的 clamp 写回 `0.05`；读取链路已修复，未做“读即回写”的额外磁盘写。

## 5. 构建/安装

```
bash engine-ohos/scripts/build-hap.sh --app --abi x86_64
BUILD SUCCESSFUL
verify-app success
dist/LATENT-v0.52.2-x86_64-unsigned.hap  29,287,292 B  sha256 96f4f33d
dist/LATENT-v0.52.2-x86_64-sign.hap      29,398,826 B  sha256 3792e0cf
HAP 内 .spv: 45（期望 45）
hdc install -r ...sign.hap → install bundle successfully
```

## 6. 遗留 / 交接

1. **文档收口**：`45-FR实现对照表.md` FR-107 仍标 🟡（真机 FAIL），`152-未完成与差距清单.md` G1 仍列为 P0；本报告可作收口依据，未直接改共享文档以免与并行代理冲突。
2. **真机待补**：模拟器无 Vulkan，紫色 mock 画面的最终渲染观感需真机复验；裁切退化的持久化/日志链已由 dump + `recipe.json` 数值证明。
3. **旁支现象**：`mw8vbpah3lwd` 的 `sourceWidth/sourceHeight=0`，点「应用裁切」未触发写盘（与该项目的源图尺寸缺失有关，与 G1 无关）；其读取修复日志正常。
4. **构建计数**：`RES_BASE=90` 是配合另一代理新增 `DisplayP3.icc` 的必要改动；若该代理后续再加 ICC，需要同步调整。
