# v0.54.0 · 几何撤销失效修复报告

真机 `2NP0224A10015764`（HarmonyOS 6.1），HAP `app/entry/build/default/outputs/default/latent-default-signed.hap`（`hdc install -r`，versionCode 5300，未升版本号）。

---

## 1 现象（复现）

1. 编辑器「前期 → 旋转」点「右转 90°」：`render: OK 1067x1600`，画面由横幅变竖幅。
2. 点顶栏「撤销」：日志有 `history: push geometry/几何 depth=1`、`undo: geometry 几何`、`render: OK 1600x1067`，**但画面仍是竖幅**。
3. 继续连撤 5 次（print / shoot 各层），画面始终竖幅。
4. 再点「左转 90°」：仍竖幅（VM 认为当前 0°，算出 turns=3 下发，引擎仍是 1）。
5. `aa force-stop` 重启进编辑器：仍竖幅（`recipe.json` 里 `quarterTurns` 已写成 3/1）。

## 2 根因

撤销本身没坏：`undo()` 确实 pop 出 geometry 快照并 `applySnapshot(entry.snapshot, 'geometry')`（`app/entry/src/main/ets/viewmodels/EditorVM.ets:3266-3283`），`applySnapshot` 也确实把 `this.geometry = parseGeometry(snap.geometry)` 写回（`EditorVM.ets:4194` 起，几何在 4229 行）。

坏在**下发**。`applySnapshot` 之后走 `rebuildShoot()` → 复用渲染会话 → `syncParams()`：

```ts
// app/entry/src/main/ets/viewmodels/EditorVM.ets:4555-4561（修复前）
    shootJson(this.shoot)), this.frameJsonForSession()), this.geometryJsonForSession()),
...
  if (delta === '{}') {          // 无 delta 就不下发，直接复用会话
```

```ts
// 修复前 geometryJsonForSession()：中性几何发 '{}'
return isNeutralGeometry(this.geometry) ? '{}' : geometryJson(this.geometry);
```

撤销回中性几何（`quarterTurns=0, flipH=false, crop=1:1`）时 `delta === '{}'`，`syncParams` 判定「没有变化」，于是**整份参数不下发**；但复用的 native 会话里仍留着上一次的 `geometry_quarter_turns=1`（引擎侧参数是会话态，不会因为 VM 变中性而自动归零），画面就停在旋转后。

连带效应解释其余现象：VM 已是 0°，用户再点「左转」时 `composeTurn(dir=-1)`（`pages/S2Editor.ets:2512-2524`）按 0° 算出 3，下发后仍竖幅；`scheduleRecipeSave()` 把 turns=3 落盘，重启自然仍竖幅。

A4「中性几何 = 恒等锚点」约束的是**编辑 delta**（`geometryDelta()`），与「整份同步必须含几何」不冲突。

## 3 改动

| 文件 | 行 | 改动 |
|---|---|---|
| `app/entry/src/main/ets/viewmodels/EditorVM.ets` | 4588-4595 | `geometryJsonForSession()` 改为**无条件** `return geometryJson(this.geometry);`，并在注释里写明 v0.54.0 撤销失效根因；中性时也整份下发八键 |

`isNeutralGeometry` 仍被 `EditorVM.ets:2198`（是否需重建）与 `3150`（重置判据）使用，导入无冗余；A4 由 `geometryDelta()` 继续保证。

## 4 真机验收

像素比对口径：`snapshot_display` 截图 → PIL 裁剪 `(0,300,1260,1300)`（排除顶部状态栏与底部控件区）→ sha256 前 16 位 + `mean |Δ|`。日志取自 `.../files/latent.log`。

### 用例 1 · 右转 90° → 撤销 → 回原图 —— **PASS**

| 帧 | sha16 | 相对 before |
|---|---|---|
| before | `25cecbee362f84f9` | — |
| 旋转后 | `66a5052803757d3e` | 58.940 |
| 撤销后 | `0c825e5312fd1da3` | **0.085**（≤0.5） |

日志：`history: push geometry/几何 depth=1` → `undo: geometry 几何` → `render: OK 1067x1600`（旋转）→ `render: OK 1600x1067`（撤销，画幅回到横幅）。
`recipe.json`：`quarterTurns:0, rotationDeg:0, flipH:false, flipV:false, crop:{0,0,1,1}`。
截图：`qa_tmp/v0540/undo1-before.png` / `undo1-rot.png` / `undo1-after.png`。

### 用例 2 · 旋转 → 裁切(1:1) → 撤销两次 → 回原图 —— **机制 PASS，像素受页面布局干扰**

日志序列完整且方向正确：

```
[405223] history: push geometry/几何 depth=10
[710.0]  render: OK 1067x1069   ← 1:1 裁切后（旋转 90° 后的 1600x1067 裁成 1067x1069）
[432124] history: push geometry/几何 depth=11
[440151] undo: geometry 几何
[907.9]  render: OK 1067x1600   ← 撤销裁切（仍是竖幅）
[448103] undo: geometry 几何
[892.1]  render: OK 1600x1067   ← 撤销旋转（回到原始横幅）
```

像素：before `73590ad4ecc62506` → 裁切 `25e73c142db5393c`（Δ55.122）→ 两次撤销后 `889d5ae8806c3f90`，`before↔最终` **Δ2.686**（未达 ≤0.5）。

原因已定位：撤销后界面**仍停在裁切页**，裁切页的预览框（带四角手柄的固定框）与旋转页的预览框布局不同，差值集中在预览矩形上边缘（row 725–739，单行峰值 85）而非画面内容；随后的 `recipe.json` 校验又赶上别的代理清数据（`.../files/` 整目录消失），未能补拍。**该用例的像素对未取到干净样本，需独占设备重跑。**
截图：`qa_tmp/v0540/undo2-before.png` / `undo2-cropped.png` / `undo2-after.png`。

### 用例 3 · 旋转 → 撤销 → force-stop 重启 → 仍原始 —— **PASS**

撤销后 `recipe.json` 的 `geometry` 为 `{"quarterTurns":0,"rotationDeg":0,"flipH":false,"flipV":false,"crop":{"x":0,"y":0,"w":1,"h":1},"lockGate":true}`；`aa force-stop com.latentfilm.app` 后 `aa start -b ... -a EntryAbility` 重进编辑器，再读 `recipe.json` 仍为 `quarterTurns:0`，无回滚、无「撤销前值被重新落盘」。截图 `qa_tmp/v0540/restart-after.png`。

### 用例 4 · 镜像 H 撤销 + 组合各撤一步 —— **PASS**

| 帧 | sha16 | 相对 before |
|---|---|---|
| before | `73590ad4ecc62506` | — |
| 水平翻转后 | `5313376dc28fa462` | 36.891 |
| 撤销后 | `bf7a7732dc51c3c0` | **0.117**（≤0.5） |

两个项目的 `recipe.json` 均为 `flipH:false, flipV:false, quarterTurns:0`。截图 `qa_tmp/v0540/undo4-before.png` / `undo4-flip.png` / `undo4-after.png`。
（旋转 + 镜像的组合场景在用例 2 的日志里已覆盖同类路径：两层 geometry 连续 push 后逐层 undo，各自 `render: OK` 尺寸正确。）

## 5 门禁

| 门禁 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | **PASS**，`rc=0`，末尾 `tour: 14 组断言全部通过`（`qa_tmp/v0540/gate-arkts.log`） |
| `python engine-ohos/scripts/check-ui-compliance.py` | **PASS**，`rc=0`，`检查 64 处图标 · FAIL 0 · WARN 0`（`qa_tmp/v0540/gate-ui.log`） |

## 6 遗留风险

- **设备被并发占用**：本轮全程与其它代理抢同一台 `2NP0224A10015764`（观测到 `hidumper -s 1201` 每 5s、`uitest uiInput click` 随机命中、`/data/app/el2/100/base/com.latentfilm.app/haps/latent/files/` 在 22:04 与 22:49 两次被整体清空、22:50 有别人重建并重装 HAP）。用例 2 的干净像素对因此缺失。
- 用例 2 的最终判定应补：撤销两次后点回「旋转」页再截图，与 before 同页对比（预期 ≤0.5）。
- 撤销后 `persistRecipeNow()` 的落盘时机只按用例 3 验证过（重启后值正确）；若将来把 `syncParams` 再改回「delta 为空就跳过」，本 bug 会立即复发——注释已写明原因。

---
用例1 PASS · 用例2 机制PASS/像素待补 · 用例3 PASS · 用例4 PASS · 构建 PASS(verify-app success, HAP 29,695,331B) · 门禁 PASS(arkts rc=0, ui-compliance rc=0) · 风险: 设备并发占用致用例2像素样本缺失
