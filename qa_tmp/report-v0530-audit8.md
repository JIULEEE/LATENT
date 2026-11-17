# report-v0530-audit8 · 审计 8 条修复（参数到不了引擎 / 量程 / 刻度 / 分屏长按）

日期：2026-11-10 · 根 `D:/12423/Documents/project/SpektraLab-oh`
来源：`qa_tmp/report-v0540-editor-audit.md` 的 A2–A7、B1、B12，用户 2026-11-10 要求「全部修复」。
版本号：**未动**（5300 / 0.53.0）。`pages/S2Editor.ets` 本轮由主会话单独持有。
验收：Node 单测 + 静态门禁 + release 构建与 `verify-release --submit`。**没有真机**，画面类结论待真机复核。

---

## ① 共同根因

A2–A5 是同一种缺陷：「全量同步」函数在关闭态或默认值时**省略键**。而复用会话时引擎只覆盖收到的键（`engine.cpp:1823`），没发的键保持旧值。于是撤销、套配方、重开会话之后，引擎停在旧状态，界面显示的却是新值。

修法统一成一句话：**全量同步必须发全部键，关闭态和空值也要发**。增量函数（`shootDelta` / `localDelta` / `printDelta`）不变，滑杆拖动的开销不受影响。

## ② 逐条改法

| # | 现象 | 改法 | 文件 |
|---|---|---|---|
| A2 | 重开会话后印相参数悄悄回到默认值，滑杆仍显示用户值 | 开会话后把 `committedPrint` 重置为「引擎基线」，之后的同步会补发所有与基线不同的键 | `EditorVM.resetPrintBaseline()`；`printParams.engineBaselinePrint()` |
| A3 | 「高动态范围」开着，重建、批量导出、配方预览都按关渲 | `shootJson` 增加 `extended_dynamic_range` | `model/shootParams.ets` |
| A4 | 撤销或套配方去掉滤镜后，画面仍带滤镜色 | `shootJson` 无滤镜时也发 `"camera_filter":""`。已确认引擎接受空串 | 同上 |
| A5 | 撤销「打开局部调整」后，局部效果仍在 | `localJson` 关闭时返回 `{"local_adjust_active":false}` | `model/localAdjust.ets` |
| A6 | 换相纸后，手调过的 C/M/Y 中性滤镜被引擎表值覆盖 | 新增 `neutralManual` 标记，手调中性滤镜时置位并随配方落盘。换相纸、换胶片、换光源后读回引擎新值：手调过就补发用户值，没调过就让界面跟随引擎 | `EditorVM.reconcileNeutral()`；`printParams.neutralResyncDelta()`；`projectStore` |
| A7 | M/Y 滤镜标 ±40 CC，实际只有约 ±1 CC | 开会话时发 `filter_shift_scale: 40`，与滑杆 `scale: 40` 一致。编辑器、批量导出、配方预览三处都加了 | `printParams.FILTER_SHIFT_SCALE`；`EditorVM` / `batchExport` / `presetPreviewService` |
| A8 | 中性滤镜滑杆显示 65/55，引擎实际用表值（约 49.9/49.5），第一次轻推跳约 16 CC | 原生 `openSession` / `openSessionLinear` / `setParams` 的回包增加 `neutral:{c,m,y}`，取自 `spk_get_params`。没手调过时，界面读数用这个真值 | `napi_init.cpp#neutral_fragment()`；`types.ets` |
| B1 | 分屏（默认开启）下长按看原图、点照片进全屏都不响应 | 分屏命中层用 `Block` 会挡住父节点手势，所以让它自己接：长按看原图，中线 ±40vp 外单击进全屏。顺带修了拖动标记 `dragActive` 不复位 | `pages/S2Editor.ets` CanvasStage |
| B12 | 印相页从「曝光」切到「C 中性」后，滑杆刻度仍是上一个参数的 | `PrintSlider` 加 `@Monitor('spec', 'neutralUi')` 重建刻度，刻度 `ForEach` 的 key 带上主刻度和零点标记 | `components/PrintSlider.ets` |

A6 / A8 需要改原生代码，因为引擎按「相纸 × 光源 × 胶片」查表算中性值，ArkTS 侧没有这张表。这次只是加了一次只读的 `spk_get_params` 调用，没有改引擎源码（`engine-ohos/upstream/` 未动）。

## ③ 两条旧测试的断言改了

这两条断言锁定的正是 bug 本身，所以改成了新规则，并在测试里写了原因：

| 测试 | 原断言 | 新断言 |
|---|---|---|
| `localAdjust.test.mjs` | 中性时 `localJson` 为 `'{}'` | 中性时只有 `local_adjust_active:false`，其余七键不发 |
| `preset_test.mjs` | 同上 | 同上 |
| `delta.test.mjs` | `shootJson` 的键全是 SHOOT 层 | 允许唯一的 PRINT 乘客 `extended_dynamic_range`，并断言必须带它和 `camera_filter` |

`filmSwitch.test.mjs` 的「`film_stock` 只有一个出口」断言也调整了：现在只数产出键，不数 `delta.includes('"film_stock"')` 这种只读判断。

## ④ 验收

```
$ bash engine-ohos/tests/arkts/run.sh
==> node auditFixes.test.mjs
A3 / A4 shootJson 全量同步        3 条
A5 localJson 关闭态               2 条
A2 / A8 印相基线                  5 条
A6 换相纸保留手调中性滤镜          4 条
A7 M/Y 滤镜量程                   3 条
B1 分屏长按 / 全屏                 2 条
B12 滑杆刻度随 spec 重建           2 条
PASS 21/21
ALL OK (audit fixes A2–A7 / B1 / B12)
...
all 7 checks passed
tour: 16 组断言全部通过
EXIT=0

$ python engine-ohos/scripts/check-ui-compliance.py
检查 64 处图标 · FAIL 0 · WARN 0 · RESULT: PASS
$ python engine-ohos/scripts/check-invisibles.py .        EXIT=0
$ python engine-ohos/scripts/check-fr-table.py           检查 211 个引用，问题 0 个
```

```
$ bash engine-ohos/scripts/build-app-release.sh
> hvigor BUILD SUCCESSFUL in 11 s 304 ms     (assembleHap，含 liblatent.so 重编)
> hvigor BUILD SUCCESSFUL in 2 s 802 ms      (assembleApp)
RESULT: PASS
```

ArkTS 编译警告仍是 443 条，与上一包相同。日志在 `qa_tmp/_build-v0530-audit8-release.log`。

## ⑤ 产物

| 文件 | 字节 | sha256 |
|---|---:|---|
| `engine-ohos/dist/LATENT-v0.53.0-arm64-sign.hap` | 25,779,755 | `c584abf5052edad92dac4522e0f3cc0bade73cd3d7e61bb6785726c7dfc2ffa0` |
| `engine-ohos/dist/LATENT-v0.53.0.app` | 14,795,220 | `61f171ee37c685fb8c6ce2dd8ebc57871d37fe90a8c5dc3e9c2d06affd05458c` |

- 包内能找到本轮新符号：`resetPrintBaseline`、`reconcileNeutral`、`neutralResyncDelta`、`FILTER_SHIFT_SCALE`、`rebuildTicks`。上一轮的 `filmStockDelta`、`draftVerdict`、`probeSection` 也都在。`liblatent.so` 里有新的 `"neutral"` 回包字段。
- `.app` 里层 hap 与签名 hap 字节一致。
- 上一个包（B1 批）归档在 `engine-ohos/dist/archive-v0.53.0-b1-20261110/`。

## ⑥ 真机待验（一次上机全部覆盖）

1. **A7**：M 滤镜拖到 +40，画面应明显偏品红。修复前同样拖到 +40 几乎看不出变化。
2. **A8**：Portra 400 + Endura 打开后，中性滤镜读数应约为 0 / 50 / 49，不是 0 / 65 / 55。
3. **A6**：手调 M 中性到 60 → 换相纸 → `latent.log` 应有 `reason=neutral_resync` 一行，读数仍是 60。
4. **A2**：曝光 +0.5 档 → 导出 12MP（会关会话）→ 回编辑 → 画面亮度不变；`set_params` 行含 `print_exposure`。
5. **A3/A4/A5**：开 HDR + W8 滤镜 + 局部 → 逐个撤销 → 每次撤销后画面都应变化；`set_params` 行分别含 `"camera_filter":""`、`"local_adjust_active":false`。
6. **B1**：默认分屏下长按照片应显示原图，点照片空白处应进全屏，点中线附近应退出分屏。
7. **B12**：印相页「曝光」切到「C 中性」，刻度应从 41 格变成 201 格，零点在最左。

## ⑦ 注意

- A7 改变了 M/Y 滤镜的实际效果量。用户以前保存的配方如果调过 M/Y，打开后偏色会是以前的 40 倍。这才是标签上写的量，但老配方的观感会变。
- A8 改变了中性滤镜的界面读数：以前显示 65/55，现在显示引擎实际值。画面本身不变，因为引擎一直用的就是表值。
