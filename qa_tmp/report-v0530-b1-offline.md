# report-v0530-b1-offline · 交接批次 B1（离线四张卡）

日期：2026-11-10 · 根 `D:/12423/Documents/project/SpektraLab-oh` · 依据 `doc/05-开发文档/156 §2.5`
版本号：**未动**（5300 / 0.53.0）。`pages/S2Editor.ets` 本轮由主会话单独持有。没有执行 `git checkout` / `git stash`。
验收环境：Node 单测 + 静态门禁 + release 构建与 `verify-release --submit`。**没有真机**（真机锁屏、无 PIN），所有界面观感类结论待 B2 真机批补。

| 卡片 | 结论 | 单测 |
|---|---|---|
| A2 换胶片不生效 | 已修 | `filmSwitch.test.mjs` 16/16，变异检查 15/16 FAIL（能抓住回退） |
| #5 诊断页复制拿不到探针原因 | 已修 | `probeText.test.mjs` 8/8 |
| #67 尾巴 5/8、6/8 无高亮 | 已修（代码），真机 bounds 待补 | `tour.test.mjs` 16 组（原 14） |
| #51 未保存编辑自动恢复 | 已实现（代码），真机杀进程测试待补 | `draft.test.mjs` 21/21 |

A2 的细节见 `qa_tmp/report-v0530-a2-film-switch.md`，本文只写另外三张。

---

## #5 诊断页「复制全部」

**现象**：自检有 FAIL 时点「复制全部」，粘出来的文本里没有任何探针行。

**根因**：`DiagnosticsPage.fullText()` 只拼了图片、会话、渲染、环境、capabilities、audit 六段，没有自检段。

**改法**：
- 新增纯函数 `model/probeText.ets#probeSection(rows, summary, chainError, running)`，输出 `--- 自检 ---`、汇总行、链路异常原文、14 行 `stage N  PASS/FAIL · name · detail`。
- 没跑过时写「未运行」，运行中复制时标「结果不完整」，避免读的人分不清「没跑」和「漏拼」。
- `fullText()` 在 memory 行之后调用它。

**验收**：

```
$ node probeText.test.mjs
  ok   FAIL 行与错误原文原样出现在复制文本里
  ok   14 行全部输出，编号 1..14
  ok   链路级异常（probeError）原文带出
  ok   只有链路异常、没有逐项结果时也输出异常
  ok   没跑过 → 明确写「未运行」
  ok   运行中复制 → 标注结果不完整
  ok   DiagnosticsPage.fullText 调用 probeSection 并传入四个探针状态
  ok   copyAll 仍复制 fullText()
PASS 8/8
```

真机待补：跑一次自检后点「复制全部」，粘到备忘录里确认能看到 `stage N` 行。

---

## #67 尾巴：教程 5/8、6/8 的高亮

**现象**：5/8「材料：胶片 · 边框 · 相纸」、6/8「参数怎么调」只出气泡，没有高亮框。

**根因**：`services/tour.ets` 这两步的 `target` 是 `'none'`，`TourOverlay.holeNow()` 走到 `return null`。

**改法**：

| 文件 | 改动 |
|---|---|
| `services/tour.ets` | 5/8 → `editor_material`，6/8 → `editor_params` |
| `components/TourOverlay.ets` | `anchorId()` 映射到 `tour_material` / `tour_params`；`holeNow()` 用实测矩形 + 4vp 内边距，取不到时退回只出气泡 |
| `pages/S2Editor.ets` | 材料子切换行加 `.id('tour_material')`；196vp 参数区本体加 `.id('tour_params')`（不含曲线展开面板） |
| 同上 | 新增 `syncTourTab(index)`，接在 `onStepChange` 上：讲材料前切到材料页「胶片」子页，讲参数前切到印相页。已在目标页签就不切，避免重置用户选的类别 |

不切页签的话，用户停在调色页时，5/8 的锚点根本没挂载，高亮仍会缺。

**验收**：
- `tour.test.mjs` 由 14 组增到 16 组，全部通过。
- 新断言 1：8 步里不允许再有 `target='none'`。
- 新断言 2：编辑器 5 个 target 都同时具备 `anchorId()` 映射、`holeNow()` 分支、S2Editor 里的组件 id。
- 新断言 3：`syncTourTab` 接在 `onStepChange` 上，并分别 `launch(0)` / `launch(1)`。

**真机待补**（B2 批）：8 步逐步 `uitest dumpLayout`，高亮框与锚点 bounds 相交面积 ≥ 90%。卡片里另外两项（4/8 胶囊、7/8 导出的真机 bounds；宽容度档两行不相交的 dump）本轮没有真机，不能做。

---

## #51 未保存编辑自动恢复

**现状**：已提交的参数会防抖写进 `recipe.json`，不会丢。会丢的是拖动中还没松手的值，以及崩溃前最后一个防抖窗口。

**设计**：
- 草稿单独存成 `<工程>/draft.json`，内容是元数据加一份完整配方快照。
- 元数据里记下写草稿那一刻盘上 `recipe.json` 的 `updatedAt`。
- 判定规则在纯函数 `model/draftPolicy.ets#draftVerdict` 里：

| 情况 | 结论 |
|---|---|
| 没有草稿 | 不提示 |
| 版本号不对、不是这个工程、时间戳非法 | 删草稿 |
| 草稿之后 `recipe.json` 又被写过（批量套配方、另一次编辑） | 删草稿，不能用旧值覆盖新配方 |
| 超过 7 天，或时钟回拨导致草稿在未来 60 秒以上 | 删草稿 |
| 其余 | 弹「继续上次编辑？」 |

**接线**：

| 位置 | 改动 |
|---|---|
| `EditorVM` | 原来 23 处 `this.dirty = true` 全部改成 `markDirty()`，它在置脏后排一次 4 秒草稿写盘。排期中不重置，所以持续拖动时 4 秒内一定落一次 |
| 同上 | 内容与上次相同就不写；切工程时清定时器和缓存，A 的草稿不会写进 B |
| `projectStore` | 新增 `saveDraft / loadDraft / clearDraft / hasDraft`。`loadDraft` 复用 `readRecipe` 的整套补齐函数。`saveRecipe` 写成功后删草稿 |
| `S2Editor.openProject` | 在 boot 之前调用 `resolveDraft`。选「继续」就用草稿配方起会话，并立刻写回 `recipe.json`。源图宽高、位深、EXIF、uri 以盘上为准。选「放弃」或弹窗失败就删草稿，不阻塞打开 |

正常切后台不需要草稿：`onPageHide` 已经调用 `persistRecipeNow()`，而 `currentRecipe()` 读的是界面值，包括没松手的拖动。草稿只兜底「没走到 `onPageHide` 就被杀」的情况。

**没做**：卡片里提到的首页「继续上次编辑」入口没做。草稿在用户打开该工程时才会提示。首页入口要改 `S1Home.ets`，属于新的 UI，需要按 `design/18` 先定样式再做。

**验收**：

```
$ node draft.test.mjs
1. draftVerdict           11 条（含 7 天边界、配方被改过、未来草稿）
2. EditorVM 接线           4 条（this.dirty = true 只剩 markDirty 里 1 处；markDirty 调用 ≥23 处）
3. projectStore 接线       3 条（clearDraft 在 writeRecipe 之后）
4. S2Editor 接线           3 条（resolveDraft 在 boot 之前；放弃分支也删草稿）
PASS 21/21
```

真机待补（卡片验收原文）：拖动滑杆不松手超过 4 秒 → `hdc shell kill <pid>` → 重进工程 → 弹窗选「继续编辑」→ 数值回到拖动中的值；选「放弃」后 `ls` 确认 `draft.json` 已删除。

---

## 门禁

```
$ bash engine-ohos/tests/arkts/run.sh
ALL OK (filmSwitch / A2)
ALL OK (probeText / #5)
ALL OK (draft / #51)
all 7 checks passed
tour: 16 组断言全部通过
EXIT=0

$ python engine-ohos/scripts/check-ui-compliance.py
检查 64 处图标 · FAIL 0 · WARN 0 · RESULT: PASS
$ python engine-ohos/scripts/check-invisibles.py .        EXIT=0
$ python engine-ohos/scripts/check-fr-table.py
  FR 表实现位置：检查 211 个引用，问题 0 个
```

## 构建

```
$ bash engine-ohos/scripts/build-app-release.sh
> hvigor BUILD SUCCESSFUL in 11 s 107 ms     (assembleHap, product=release)
> hvigor BUILD SUCCESSFUL in 3 s 28 ms       (assembleApp)
  ok   UI 合规静态自检（检查 64 处图标 · FAIL 0 · WARN 0 · RESULT: PASS）
RESULT: PASS
```

- ArkTS 编译警告数与上一包相同，都是 443 条，新文件没有引入警告。
- 日志：`qa_tmp/_build-v0530-round2-release.log`。

## 产物

| 文件 | 字节 | sha256 |
|---|---:|---|
| `engine-ohos/dist/LATENT-v0.53.0-arm64-sign.hap` | 25,777,759 | `ce8d721c168c9c4d9e2a29edb690a39f06d80279a0690b8932134e79d945564e` |
| `engine-ohos/dist/LATENT-v0.53.0.app` | 14,792,294 | `b2521ea478990368c9868ed6e3c85ddb5511b21958106533068e33e2a7b89453` |

- 签名：AGC 发布证书 + release profile，`.app` 内为 `latent-default.hap`、`pac.json`、`pack.info`。`.app` 里层 hap 与签名 hap 字节一致。
- `ets/modules.abc` 内能找到本轮全部新符号：`filmStockDelta`、`probeSection`、`draftVerdict`、`resolveDraft`、`saveDraft`、`syncTourTab`、`tour_material`、`tour_params`。
- 版本号没变，所以文件名仍是 0.53.0。旧包都已归档，没有删除：
  - `engine-ohos/dist/archive-v0.53.0-20261109/`：昨天的原始 0.53.0 包；
  - `engine-ohos/dist/archive-v0.53.0-a2-20261110/`：今天只含 A2 的中间包（hap `aa7abdab…`、app `ece54bfd…`）。

## 遗留

- B2 真机批：本轮四张卡的真机验收都没做，见各节「真机待补」。
- B3 收口：升 0.54.0、同步 `45-FR实现对照表.md` 与 `00-项目总览与路线图.md` 版本行，由收口代理一次完成。
- 审计发现但不在卡片内的同类参数问题（重开会话印相回默认、EDR/滤镜/局部关闭不下发、M/Y 滤镜量程 ±1 CC 等）见 `qa_tmp/report-v0540-editor-audit.md`，建议下一张卡处理。
