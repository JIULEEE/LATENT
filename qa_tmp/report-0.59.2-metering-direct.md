# v0.59.2 直出态测光方式置灰 · 收口报告

> 版本 **5902 / 0.59.2**（2026-11-16）· 规格 `doc/05-开发文档/164-v0.59.2-直出态测光置灰.md` · FR-212 · 规则 `design/18 §1.3`

## 1 现象

0.59.0 起默认态会话 `io.source_direct=true`，引擎链没有测光节点，但「前期 › 光学 › 测光」的 7 个药丸仍可点；点了写草稿并提交，画面却不会变——用户会以为设置生效。0.58.2 的无胶片路径跑测光，因此属 0.59.0 引入的回归。

## 2 改法

- `EditorVM.ets:1423` 新增 public `sourceDirectActive()`，返回草稿态 `sourceDirectWanted()`。
- `S2Editor.ets:6343` `exposureMethodRow()`：直出态 `.opacity(0.35)`；`onClick` 首行 toast + return，不再 `setShootDraft` / `commitShoot`。
- 非直出态路径逐字节不变；几何 / 热区 / 配色 / 布局均未改。
- 邻接控件核查：画幅 / 扫描光圈 / 耦合在无胶片路径本来就无效（既有行为），未扩大改动。

## 3 验收

| 门禁 | 结果 |
|---|---|
| `run.sh` | 54 套件 / **1290 ok / 0 failed / exit 0**（sourceDirect 38 条；含 0.59.2 changelog 断言） |
| `check-ui-compliance.py` | 69 处图标 / FAIL 0 / WARN 0 / PASS |
| `check-invisibles.py .` | 0 |
| `check-fr-table.py` | 249 引用 / 0 问题 |
| 页面色值字面量 | 18 → 18 |
| `build-hap.sh --app --no-sign` | BUILD SUCCESSFUL / ArkTS ERROR 0 / `.spv` 45/45 |

## 4 发布包

| 项 | 数值 |
|---|---|
| HAP `LATENT-v0.59.2-arm64-sign.hap` | **26,135,846 B** · sha256 `73173aa6affa7699db73a69a9532c5669d791b19fa299a38cab970c3ad4b34d2` |
| `.app` `LATENT-v0.59.2.app` | **14,941,427 B** · sha256 `e361cd1e0cd4ee86e231b80652e05f8ae858dabccd91f2580312e2887b722b12` |
| 版本回读 | `versionCode 5902` / `versionName 0.59.2`（日志确认 5901 → 5902 递增） |
| HAP 内 SPIR-V | 45 个，与 build-verify 一致；`spk_math_probe.spv` `4aec9766…3fec388` |
| `verify-release --submit` | **RESULT: PASS** |

## 5 已知限制

- 只处理「0.59.0 才失效」的控件；画幅 / 扫描光圈 / 耦合在无胶片下本来就无效，保持既有行为，不做统一置灰。
- 真机项见 `qa_tmp/device-checklist-v0592.md`（P1–P5）。

## 6 fc 轻量复核（只读）

**结论：可发。** 核过四点：① 接线圈（`EditorVM` 只暴露一个方法，页面仅 6343/6346 两处引用，全仓 grep=2）；② 反应性（页面 @ComponentV2，`sourceDirectState()` 读的字段均为 @Trace，最多 ≤1 帧视觉延迟，点击取最新值，不会出现「灰但提交」）；③ 测试确实钉住两个分支（含 toast 文案与 `tapAllowed` 顺序）；④ 遗漏检查——画幅 / 扫描光圈 / 宽容度三支 / 颗粒光晕耦合均无第二个「0.59.0 才失效」的控件。

唯一观察（非阻断，本轮未改）：直出分支的 toast 在 `tapAllowed` 之前，显影锁定时会弹「默认状态直出……」而不是渲染锁提示；直出渲染很快，影响可忽略，留待以后统一交互锁提示时再调。
