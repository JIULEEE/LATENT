# report · 0.59.19 —— 刻度尺溢出修复、加号右移、读数下划线（收口）

- 日期：2026-11-18
- 版本：`0.59.19 / 5919`（`app/AppScope/app.json5:5-6`）
- 产物（`engine-ohos/dist/`，主会话独立复核 sha256）
  | 文件 | 大小 (B) | sha256 |
  |---|---:|---|
  | `LATENT-v0.59.19-arm64-device-sign.hap` | 30,025,366 | `D44B62BFBC8F6FB773EA7CB1079D5D60192C803A684E926111E8B7724487BD4C` |
  | `LATENT-v0.59.19-arm64-sign.hap`（release） | 26,491,699 | `E7134F5B7625191047A28D37FD0F1CA22CC9B1853955D06C755843326FE59664` |
  | `LATENT-v0.59.19.app` | 15,257,265 | `CC8C3710097CBF821635A08749F4E53AAF4782F473509D63E098476CB06058DB` |
- `app/build-profile.json5` 已还原，sha256 `db0653b2b9202be9cbcb0410decdf4689787cd42081d4f1bbfd35c72729ab778`（主会话复核）。

## 0 本轮包含的两处修复

1. **读数下划线**（0.59.18 轮被打断的修复，本轮收口）：`PrintSlider.ets` 两处读数 `Text` 的 `.border({ width: { bottom: … } })` 改 `.decoration({ type: TextDecorationType.Underline, color: DARK.lineStrong })`。旧写法线横跨整个布局宽度（固定 56vp），短读数线远长于文字；装饰线与字形严格等宽。
2. **刻度尺溢出 + 加号位置**（用户 2026-11-18 反馈）：见 §1。

## 1 刻度尺溢出（根因与改法）

### 现象（用户真机截图）
- 「加号都到滑杆的滑块里面去了」「滑块这个横太长了，直接是一排的」。
- 0.59.18 真机截图像素证据（`qa_tmp/device-05918/readout-hue-120-05918.jpeg`）：刻度竖线出现在读数区（`x=889…1078`）与 `归零` 区（`1105…1206`）内，最右到 `x=1211`；主刻度间距 101px。

### 根因（数值定位）
- `PrintSlider.ets#rebuildTicks()` 按 `spec.step` 生成全量刻度：调色「温度」`step:1`、`−100…100` = **201 根**；平衡「色相」`step:1`、`0…360` = **361 根**，每根 1vp。
- 刻度 `Row().width('100%')` 在 `Column(){ruler()}.layoutWeight(1)` 内，轨道实测 **155.5–156vp**；Row 被按行剩余宽（约 301vp）测量，361vp 的刻度**向右溢出约 144vp（≈488px）**，正好盖住 `+`(34)、读数(56)、`归零`(30) 与间距。
- 溢出的细刻度彼此紧贴，在截图里连成贯穿整行的浅灰横带（≈rgb(220,218,206)）。

### 改法（`components/PrintSlider.ets`，本轮唯一代码改动）
- `:79` 新增 `@Local visibleTicks: TickMark[] = []`；`rebuildTicks()`（`:116`）建全量表后调 `rebuildVisibleTicks()`。
- `:135-158` `rebuildVisibleTicks()`：`maxTicks = Math.max(8, Math.floor(this.trackW / 4))`（每根 ≥4vp）；超量 `stride = Math.ceil(all.length / maxTicks)`，保留 `index % stride === 0 || major || zero`；`trackW ≤ 0` 先保留全部。
- `:160-163` `@Monitor('trackW') onTrackChanged()` 重算（轨道宽变化即重抽，不用重建全量表）。
- `:411` `ruler()` 的 `ForEach` 改遍历 `visibleTicks`；`:448` 刻度 `Stack` 加 `.clip(true)` 兜底。
- `:327-332` `stepZone`：`+` 盒 `34 → 26`（`−` 仍 34），热区 `x: sign > 0 ? -9 : -5`、`44×44`。行模式轨道 +8vp、`+` 字形右移约 4vp；非行模式同样右移。

### 抽稀结果（真机布局树实数）
| 参数 | 全量 | maxTicks | stride | 可见刻度 |
|---|---:|---:|---:|---:|
| 温度 `−100…100` step1 | 201 | 38 | 6 | 48（21 主 + 27 细） |
| 色相 `0…360` step1 | 361 | 38 | 10 | 37（13 主 + 24 细） |
| 曝光 `0.80…1.20` step0.01 | 41 | 38 | 2 | 21（5 主 + 16 细） |

### 真机验收（`2NP0224A10015764`，`install -r`，未卸载/清数据）
- 温度页：读数 `[889,2039][1078,2100]`、`归零` `[1105,2039][1206,2100]` 与 0.59.18 逐像素相同；刻度最右 x=748 恰在轨道右缘，读数区（889 起）、`归零` 区（1105 起）无任何刻度；轨道 525px → **552px（+8vp）**，`+` 字形 x `784…824` → `798…838`（右移 14px ≈4vp）。
- 色相页：读数 `[889,2059][1078,2120]`、`归零` `[1105,2059][1206,2120]` 与 0.59.18 基准一致；刻度右端 x=748，间距 15–17px（≈4.4–5vp），未连成横带。
- 曝光页：`1.00 ×` 读数、`归零` 同基线，刻度 21 根无回退。
- 截图：`qa_tmp/device-05919/ticks-temp-05919.png`、`ticks-hue-05919.png`、`ticks-exp-05919.png`（各 3× 裁切，另有 `-full.png`），布局 `layout-color/hue/exp.json`。
- 主会话复核：`ticks-hue-05919.png` 肉眼确认刻度在 `+` 左侧结束、读数下划线与文字等宽、无整行横带。

## 2 门禁（主会话独立复跑）

| 门禁 | 结果 |
|---|---|
| `tests/arkts/run.sh` | **EXIT=0，45 passed / 0 failed**（主会话独立复跑） |
| `check-invisibles.py .` | 0 |
| `check-fr-table.py` | **754 引用 / 0 问题** |
| `check-ui-compliance.py` | 69 图标 FAIL 0 / WARN 0 · RESULT: PASS |
| `verify-release.sh <hap> --submit` | PASS，SPIR-V 45/45（代理跑） |

## 3 版本与文档

- `app.json5`：5918 → **5919**，`0.59.18 → 0.59.19`。
- `changelog.ets`：头部插入 0.59.19（`2026-11-18`，`current: true`），0.59.18 改 `false`，三条 ≤22 字。
- FR 表：0.59.18 段后新增 `## v0.59.19 追加（缺陷修复…）`，实现位置 token 用 `PrintSlider.ets#visibleTicks / #rebuildVisibleTicks / #onTrackChanged / #ruler / #stepZone`；无新增 FR 编号。
- `design/15 §274`：读数描述同步为文字下划线装饰线。
- 新建 `doc/06-上架材料/10-版本说明-0.59.19.md`。

## 4 未做到 / 风险

1. **横屏两帧未补齐**：验收中途设备 USB 掉线（`hdc list targets` → Offline/Empty），`safelight-settings-landscape-05918.jpeg`、`safelight-editor-landscape-05918.jpeg` 真机待补（另一代理在设备回连后重拍）。
2. 性能为宿主 -O2；真机包仍 debug `-O0`，真机只验观感/交互。
3. 抽稀按轨道宽度动态决定 stride：同屏不同参数的刻度密度不同，但都不溢出，属预期。
