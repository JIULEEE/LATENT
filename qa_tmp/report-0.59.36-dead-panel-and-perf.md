# report · 0.59.36 —— 清理不可达的旧构图面板 + 真机渲染耗时实测

- 日期：2026-11-20
- 版本：`0.59.36 / 5936`
- 来源：用户 2026-11-20「第三点修复一下，然后第二点到真机测试」

## 1. 第三点：先纠正一个误判

0.59.35 的收尾清单里，我把「`closeCompose()` 关闭构图后无条件停在颗粒类别」列为待修。
**这是误判**：该路径在当前 UI 不可达。

全仓 grep 证据（`app/entry/src/main/ets`）：

| 符号 | 引用 | 结论 |
|---|---|---|
| `composeDeck()` | 仅定义（`:3504`） | **零调用方** |
| `composeSubRow()` | 仅被 `composeDeck`（`:3506`） | 死 |
| `cropPanel()` | 仅被 `composeDeck`（`:3508`） | 死 |
| `closeCompose()` | 仅被 `composeSubRow`（`:3327`） | 死 |
| `rotatePanel()` | `:3510`（死）+ **`:7302`（活）** | **保留** |

真实 UI 走的是 `cropActions()` / `perspActions()` → `cancelCrop()` / `cancelPerspective()` /
`resetComposePage()`，它们只复位提案，不切换类别，所以用户会停在「裁切 / 透视」上，
而这两个类别本来就没有被 v0.47 / 0.59.35 的锁定规则覆盖。

**处置**：不保留「修死代码」，改为删除这块死面板，0.59.36 定性为内部维护。

## 2. 改法

`app/entry/src/main/ets/pages/S2Editor.ets` 删除：

- `composeDeck()`、`composeSubRow()`、`cropPanel()`、`closeCompose()`
- 只被上述块引用的 `ratioBoxW()` / `ratioBoxH()`、`COMPOSE_SUB_LABELS` / `COMPOSE_SUB_CROP`、
  `@Local composeSub` 字段及其两处赋值、`shootCategoryOfChip` 的 import

删除后：

```
grep -n "composeDeck|composeSubRow|closeCompose|cropPanel|composeSub|COMPOSE_SUB|ratioBoxW|shootCategoryOfChip"
→ 0 命中
```

文件从 8530 行降到 8421 行。`rotatePanel()`、`composeCircle()`、`cropActions()` /
`perspActions()` / `cancelCrop()` / `cancelPerspective()` / `applyCrop()` / `resetComposePage()`、
`ratioCards()` 等 live 符号全部保留。

`doc/05-开发文档/45-FR实现对照表.md` FR-110 的实现位置 token 由
`pages/S2Editor.ets#composeSubRow` 改为 `pages/S2Editor.ets#rotatePanel`（旧 token 随删除腐化，
门禁如实报出后修正）。

版本：`5936 / 0.59.36`；changelog 三条改为内部维护口径；`doc/00` 版本行同步。

## 3. 第二点：真机渲染耗时实测

设备 `2NP0224A10015764`，工程 `1600 × 1067`（示例图），预览档 `LIVE 1600`，
debug 签名包（**native 库为 debug 构建**）。数据来源是 App 自己的日志
`/data/app/el2/100/base/com.latentfilm.app/haps/latent/files/latent.log`（`hdc shell cat` 可读）。

| 场景 | 日志实测 |
|---|---|
| 曝光补偿每次改动 | `render: OK 1600x1067 engine 201.8–213.1 ms wall 222–232 ms`（5 次） |
| 扫描光圈（参数区） | 信息面板「耗时」`274 ms`，与 `wall_ms` 一致 |
| 换胶片 Portra 400（负片全量重建） | 信息面板「耗时」`740 ms` |
| 冷启动打开工程（全量） | `frame: pixelmap ... elapsed_ms=681.3 wall_ms=1271`，面板 `1271 ms` |
| 连续 15 次快速点「+」 | 合并成约 4 次渲染（每次 ≈202–213 ms），**日志无 `watchdog` 记录** |
| 搜索 `watchdog` | `grep -c watchdog latent.log` = **0** |

**结论**：debug 包在这台机、这张图上并不慢；上报的「显影超时，已解锁」**本轮复现不出来**，
日志里也没有对应的 watchdog 记录。早先会话里出现的状态大概率是「多次改动排队 + 截图轮询」
造成的观感，而不是单帧渲染耗时。

**更正**：`report-0.59.34-fr206-rollback.md §4.5` 原写「debug 包单帧 10–14 s」，
那是截图等待时间，已在原报告就地更正并指向本文件。

**仍未闭合**：没有触发条件，就无法判定看门狗阈值（8 s 无进度）是否合理。
要真正定论，需要拿到一次「显影中」停留超过 8 s 的现场（例如导入 45 MP 大图后首次全量重建），
届时对照同一份日志的 `wall_ms` 再决定改阈值还是改文案。

## 4. 门禁与产物

| 命令 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | RC=0；6 套 **44+176+461+49+70+14 = 814 项，0 失败** |
| `python engine-ohos/scripts/check-invisibles.py .` | RC=0 |
| `python engine-ohos/scripts/check-fr-table.py` | **802 个引用，问题 0 个**（FR-110 token 修正后） |
| `python engine-ohos/scripts/check-ui-compliance.py .` | **69 处图标 · FAIL 0 · WARN 0 · PASS** |
| `grep -cE "#[0-9A-Fa-f]{6}\|rgba\(" pages/S2Editor.ets` | **18 → 18** |
| hvigor 编译 | `BUILD SUCCESSFUL in 9 s 881 ms`（删除后首次编译通过） |

调试签名包（装机用）：`dist/LATENT-v0.59.36-arm64-sign.hap` 30,342,364 B，sha256 前缀 `2e8df450`；
unsigned 30,222,040 B `c3fe5691`；HAP 内 `.spv` 45/45。

调试包装完后 `dist/` 的 `-sign.hap` 被 debug 签名覆盖，已按惯例重跑 `build-app-release.sh`
（EXIT=0 / `RESULT: PASS`，含 `verify-release --submit` 全项；profile `type=release`、
签名链可验、SPIR-V、材料封面、rawfile 引用、FR 表、UI 合规均 ok）：

| 文件 | 大小 (B) | sha256 |
|---|---:|---|
| `LATENT-v0.59.36-arm64-sign.hap` | 26,750,382 | `b0cd7767f40b4fee0b61fd25e196fe88c7e04aa8967495c3a341d1a24c8991dd` |
| `LATENT-v0.59.36.app` | 15,482,510 | `5a501d5c96b2ea6965a45423de218615ec14ab1909dcad9f9a3422d0901cec10` |

（`-unsigned.hap` 30,222,040 B 为 23:22 hvigor 产物，release 脚本不重写它。）

## 5. 装机冒烟（23:36，设备重连后完成）

装的不是 `dist/` 里的 release 包，而是构建输出里的 debug 签名包
`app/entry/build/default/outputs/default/latent-default-signed.hap`（30,342,364 B，与 23:22 的
debug 产物一致），避免再次覆盖已还原的 release 产物。`hdc install -r` 覆盖安装，未卸载。

| 检查项 | 实测 |
|---|---|
| 冷启动 → 打开工程 | 正常进入编辑器，`sRGB · LIVE 1600` |
| 前期 › 光学 | 默认落「镜头虚化」；`耦合 / 耦合量 / 画幅 opacity=0.350000`，其余 `1.000000`（0.59.35 行为未回退） |
| 前期 › 旋转 | 面板正常：`↺ 左转 90° / ↻ 右转 90° / ⇆ 水平翻转 / ⇅ 垂直翻转`（`rotatePanel` 仍活） |
| 前期 › 裁切 › 取消 | 仍停在裁切面板（`取消 / 应用裁切 / 重置`），与删除前一致；进程存活 `pidof=64151` |
| 本次会话日志 | 54 行，`grep -ciE 'error|watchdog'` = **0**；冷启首帧 `engine 229.9 ms / wall 229.9 ms` |
| 截图/dump | `qa_tmp/05935-device/f1`–`f5` |

## 6. 未做 / 待补

1. `watchdog` 的触发条件未拿到现场，见 §3。
3. `doc/05-开发文档/113-v0.45-参数区总改造.md` 与 `design/18` 仍有历史叙述提到 `composeSubRow`
   （不是门禁 token），本轮未改，避免扩大文档改动面。
