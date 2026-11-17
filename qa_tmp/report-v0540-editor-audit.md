# report-v0540-editor-audit · 编辑页对抗性审核（参数链路 + 交互）

日期：2026-11-10 · 基线 0.53.0 + 工作区未提交改动 · **只读审核，未改代码**
用户原话：「全量审核一下编辑里面的操作的代码，看看是否还有漏洞，或者不生效的地方，对抗性审核」
方法：代理逐段读代码，每条 P0/P1 由主会话回读源码复核。标「已复核」= 本人读过所引行；标「代理报告」= 未逐行复核。
**无真机验证**。每条都给出真机自证方法。

引擎两条前提（决定下面多条 bug 是否成立，已复核）：
- 复用会话时 `spk_set_params` **只覆盖收到的键**（`engine.cpp:1823 apply_delta`），没发的键保留旧值。
- 未知键会让**整个 delta 被拒**（`params.cpp:471`），不是静默跳过。App 发送的键全部在 `kFields` 内，无拼写错误。

---

## A 参数不生效 / 值错误

| # | 级别 | 现象 | 根因 | 修法 | 状态 |
|---|---|---|---|---|---|
| A1 | **P0** | 换胶片后画面仍是旧胶片的色彩，只有颗粒/光晕变了 | 快路径 `syncParams`→`buildDelta`（`EditorVM.ets:2136`）从不发 `film_stock`；唯一的 `film_stock` 在 `params()`（`:4601`），只给 `openSession` 用 | `syncParams` 合并 `{"film_stock":"${engineFilmId()}"}`（与 committed 比较后再发，避免无谓重建） | 已复核 |
| A2 | **P0** | 重开会话后（导出 12/24MP 后、换图、换画幅、色域变、快路径回退）印相参数悄悄回到引擎默认，滑杆仍显示用户值 | `buildDelta` 与 `committedPrint` 比较；`closeCurrent()`（`EditorVM.ets` closeCurrent）不重置 `committedPrint`，新会话是默认值但 App 以为已提交 | `closeCurrent()` 里 `this.committedPrint = NEUTRAL_PRINT`，或慢路径改发全量 `printJson` | 已复核 |
| A3 | **P0** | 「高动态范围」开着，重建/批量导出/配方预览出来是关的 | `shootJson`（`shootParams.ets:684-707`）没有 `extended_dynamic_range`，只有增量 `shootDelta` 有 | `shootJson` 加该键 | 已复核 |
| A4 | **P0** | 撤销/重做/套配方把滤镜去掉后，画面仍带滤镜色 | `shootJson:706` 空滤镜时**不发** `camera_filter`，复用会话保留旧值 | 始终发 `"camera_filter":"${...}"`（含空串） | 已复核 |
| A5 | **P0** | 撤销「打开局部调整」后，局部效果仍在 | `localJson`（`localAdjust.ets:209`）关闭时返回 `'{}'`，复用会话保留 `local_adjust_active=true` | 关闭时返回 `{"local_adjust_active":false}` | 已复核 |
| A6 | **P0** | 换相纸后，用户调过的 C/M/Y 中性滤镜值被丢弃 | 换相纸触发引擎 `digest()`，按内置滤镜表覆盖 `c/m/y_filter_neutral`（`params.cpp:665-676`）；App 的 `committedPrint` 仍记着用户值，不会再发 | 含 `print_stock` 的 delta 之后再补发一次中性滤镜值 | 代理报告 |
| A7 | **P1** | M/Y 滤镜滑杆标 ±40 CC，实际只有 ±1 CC 效果 | UI `scale:40`（`printParams.ets:126,137`）→ 引擎收 ±1；引擎按 `neutral + shift × filter_shift_scale` 计算（`printing.cpp:100`），`filter_shift_scale` 默认 1.0（`params.hpp:350`），App 全程未设 | 开会话 `params()` 里加 `"filter_shift_scale":40`（编辑器、批量、配方预览三处） | 已复核（公式与默认值）；效果量级需真机看 |
| A8 | **P1** | 中性滤镜滑杆显示 M65/Y55，引擎实际用表值（如 Portra400+Endura ≈ 49.9/49.5）；第一次轻推跳约 16 CC | `NEUTRAL_PRINT` 硬编码 65/55（`printParams.ets:96-98`），开会话后未回读 | 开会话后回读引擎值作基线（`runSolve('filter_pack')` 已有回读逻辑可复用） | 代理报告 |
| A9 | **P1** | 测过宽容度的项目，重开/批量/配方预览效果和编辑时不同 | `latitudeCurve`（`EditorVM.ets:773`）不进 recipe、preset、undo 快照；`applyRecipe` 也不重置，可能带到下一个项目 | recipe/preset 增加 `latitude` 块并恢复 | 代理报告 |
| A10 | P2 | 16bit/RAW 项目编辑一次后，再打开变成 8bit 源 | `currentRecipe()` 不写 `sourceBits`，`saveRecipe`（`projectStore.ets:325`）无回落 | `recipe.sourceBits ?? existing?.sourceBits` | 代理报告 |
| A11 | P2 | 配方预览色域与编辑器不一致；批量导出遇旧数据坏裁切会整批被拒 | `presetPreviewService.ets:242` 写死 `sRGB`；`batchExport.ets:493` 未 `parseGeometry` | 读用户 `inputSpace`；加 `parseGeometry` | 代理报告 |

**共同根因**：A2–A5 是同一个设计缺陷——「全量同步」函数（`shootJson` / `localJson` / `buildDelta`）在值为默认/关闭时**省略键**，而复用会话依赖「没发 = 不变」。修法统一为：**全量同步必须发全部键，包括关闭态与空值**。建议加单测：对每个 `*Json()`，断言输出键集合恒等于该层在 `kFields` 中的键集合。

**为什么以前没测出**：v0.47.6 快路径验收用主机脚本直接发 JSON（`qa_tmp/perf/rebuildcost.py`），绕过了 App 的 delta 构造。已写入 `AGENTS.md §4` 事故表。

### 真机自证（一次覆盖 A1–A5）

```
1. 打开一张图，前期开 W8 滤镜 + 局部调整 + 高动态范围，印相曝光 +1
2. 换胶片 Portra 400 → Ektar 100
3. hdc shell cat /data/app/el2/100/base/com.latentfilm.app/files/<project>/latent.log | grep set_params | tail -3
   期望：含 "film_stock"；实际（预测）：没有
4. 撤销三次（滤镜、局部、HDR），再看 set_params 行
   期望：含 "camera_filter":"" 与 "local_adjust_active":false；实际（预测）：没有
5. 导出 12MP 后回编辑，看曝光滑杆值与画面亮度是否一致
```

---

## B 交互层（S2Editor 第 1–3700 行，代理报告，未逐行复核）

0 条 P0，4 条 P1，7 条 P2。

| # | 级别 | 现象 | 根因 | 修法 |
|---|---|---|---|---|
| B1 | **P1** | 分屏（默认开启）下，长按看原图、点照片进全屏都不响应；教程第 3 步「长按照片看原图」实际做不到 | 分屏拖拽层铺满画布且 `.hitTestBehavior(HitTestMode.Block)`（`S2Editor.ets:758`），Block 会连祖先节点一起挡住，父 Stack 上的 `LongPressGesture` 与 `onClick` 收不到 | 改 `HitTestMode.Default`，或把长按/单击挂到拖拽层本身，用已有 `dragMoved` 吞掉拖后的 click |
| B2 | **P1** | 全屏看图时若后台出了新帧，全屏图可能变黑或花屏 | 进全屏时一次性取 `fullPixmap`（`:1332`），之后无 `@Monitor('vm.frameVersion')` 刷新；`publishFrame` 下一 tick `release()` 旧帧（`EditorVM.ets` publishFrame） | 全屏 Image 直接读 `vm.getPixelMap()`，或加 frameVersion 监听 |
| B3 | **P1** | 教程中途切后台再回来，教程消失且不再出现 | `onPageHide` → `pauseTour()`；`scheduleTour()` 只在 `aboutToAppear` 调一次（`:1060`） | `onPageShow` 末尾调 `scheduleTour()` |
| B4 | **P1** | 首次加载中按返回，留在一个模糊缩略图、无转圈、无重试的死屏 | 无帧时 `cancelRender()` → 状态 `idle`，boot 被 `jobSeq++` 作废，`onPageShow` 也不会重开（`:1220-1235`） | 无帧时直接 `leaveEditor()`，或 `failImage('已取消')` 给出重试卡片 |
| B5 | P2 | 直方图浮层可能在渲染结束后自己弹出 | `bindSheet` 挂在 `interactive()` 为假时会卸载的按钮上（`:2340`） | 挂到常驻节点 |
| B6 | P2 | 撤销/重做失败时无提示，按钮状态与画面不一致 | `vm.undo()/redo()` 未 `.catch`（`:2087-2090`），重置有 | 加 `.catch` + toast |
| B7 | P2 | 快速 A→首页→B 时可能误关 B 的会话 | 正常退出时 `finishLeave` 与 `aboutToDisappear` 各 `closeSession()` 一次（`:1281,1320`） | `aboutToDisappear` 只在 `!this.leaving` 时关 |
| B8 | P2 | 离开后的失败仍写单例 VM，可能把下一个工程标成降级 | `failImage` 在 `leaving` 检查之前（`:1150-1167`） | 先判 `leaving` |
| B9 | P2 | 导出下拉菜单开着时按返回，直接退出编辑器而不是先关菜单 | `exportOpen` 从未被置 true，相关分支是死代码；实际用的是 `exportMenu`（`:858,1250,2109`） | `onBackPress` 改判 `exportMenu` |
| B10 | P2 | 无用户可见影响 | `dragActive` 只置 true 不复位，`dragBase` 写而不读（`:471-776`） | 清理 |
| B11 | P2 | 无用户可见影响 | `histoStrip()`、`compareButton()` 从未被调用，但仍每帧画 `histoCtx`（`:1756,1996,1847`） | 删除 |

## B2 交互层（S2Editor 第 3700–5400 行 + PrintSlider）

| # | 级别 | 现象 | 根因 | 修法 | 状态 |
|---|---|---|---|---|---|
| B12 | **P1** | 印相页从「曝光」切到「C 中性」等量程不同的参数后，滑杆刻度仍是上一个参数的：41 格而不是 201 格，零点刻度在中间而不在左端。调色页「基础」与「HSL 色相」之间切换同理 | `PrintSlider.aboutToAppear()`（`PrintSlider.ets:76-89`）只在首次挂载时建 `ticks`；印相页（`S2Editor.ets:5611`）与调色页（`:6105`）都在同一个分支里只换 `spec`，组件实例被复用，`aboutToAppear` 不再执行 | 把刻度构建移进 `@Monitor('spec', 'neutralUi')`，同时复位 `lastHapticBucket` | 已复核 |
| B13 | P2 | 裁切比例药丸上下边缘点不中 | `cropRatioPills`（`:5277-5290`）高 28vp，没有 `.responseRegion`，违反 AGENTS §1.2 的 44vp 热区 | 加 `.responseRegion({ x: 0, y: -8, width: '100%', height: 44 })` | 代理报告 |
| B14 | P2 | 点灰掉的胶片/相纸卡没有任何反馈 | `if (film.available) {...}` 无 else（`:4695`、`:5536`） | 加 toast，与类别圆锁定时的提示一致 | 代理报告 |

已确认无问题：滑杆被系统取消拖动时会提交（`onActionCancel` → `onCommit`）；旋转/翻转/裁切/边框/曲线按钮都接到 VM；角度滑杆 UI 范围 ±45 与 VM 夹取一致；印相、调色两侧单位一致；渐隐蒙层不吃触摸。

未覆盖：第 5400 行之后（背印 `imprintPills`、前期 `shootDeck`）。它们的 `PrintSlider` 调用（`:6457`、`:6476`）很可能有 B12 同样的问题，未确认。

---

## C 验证

- `bash engine-ohos/tests/arkts/run.sh`：**EXIT=0**（tour 14 组断言全部通过；参数代理执行）。现有单测**不覆盖** A1–A11，测试通过不代表这些问题不存在。
- 本轮未出包、未上真机。
