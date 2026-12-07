# v0.59.39 收口报告

- 日期：2026-12-07
- 版本：versionName `0.59.39` / versionCode `5939`
- 构建：release（AGC release 证书 + `hap-sign-tool`），引擎未重编，复用 `build-verify/arm64` 静态库与 45 个 SPIR-V
- 说明：本轮所有渲染 / 观感类结论均为宿主验证，**真机待补**

## 1 现象

第二轮对抗性审核（`qa_tmp/report-0.59.38-filter-density-review.md`）R1–R6 遗留问题，需在收口轮统一落版本、文档、打包与门禁：

- R1：`design/39` 槽位写 60vp，与 `design/18` 冻结表 52vp 冲突。
- R2：`enlarger_illuminant` / `print_stock` / `film_stock` 三处裸模板拼接，手改配方可注入额外引擎键。
- R2b：`applyRecipe` 对未知相纸直接写 `selectedPaperId`，`print_stock` 让引擎整包拒绝。
- R3：`normalizeShoot` / `normalizePrint` 只做 `??`，字符串数值让 `.toFixed` 抛错；未知 `auto_exposure_method` 整包拒绝。
- R4：引擎密度测试只覆盖黑白 Tri-X，且断言严格 `== 0.0`，真机跨驱动不成立。
- R5：参数卡有滤镜时整格替换成「滤镜 / 密度」，画幅与放大机光源被挤掉。
- R6：上述静默修正没有任何留痕。

## 2 改法

| 项 | 改动 |
|---|---|
| R1 | `design/39-v0.59.37-滤镜密度.md` :22 / :36 改 52vp；:61 新增修订行说明 60 来自 `S2Editor.ets:394` 的非 rowMode 分支 |
| R2 | `printParams.ets:586`、`engineDelta.ets:142`、`renderLifecycle.ets:171`、`EditorVM.ets:2419` 四处改 `JSON.stringify`；新增 `normalizeIlluminant`（10 个 `ILLUMINANT_OPTIONS` id + `^BB\d{3,5}$`）；`preset.ets:213` 的重复 `normalizePrint` 改为委托 `printParams` |
| R2b | `EditorVM.applyRecipe`：`paperKnown = findPaper(...) !== null`，未知相纸回落 `compat.paperId`，合法不兼容仍只 toast（v0.49.0 M4 保留）；日志追加 `known=` / `use=` |
| R3 | `shootParams.numOr` 收 14 个数值字段、`printParams.numOr` 收 13 个；新增 `normalizeExposureMethod` 7 方法白名单；先 `Number.isFinite` 再 `clamp`，避免非有限值被夹到量程下界 |
| R4 | `bw_checks.py` 新增 `color_pack`（Portra 400 + Portra Endura），黑白 + 彩色各跑一组；`d0 / d1` 断言改 `<= 1e-4`；`PORT_COVERAGE.md:70` 同步 |
| R5 | `cardService.ets#drawGrid` 右列第 2 格永远画「画幅 · 光源」，有滤镜时同格下方追加 18px「滤镜 <名称> · <浓度>%」；`cardStrings.ets` 新增 `filterPrefix` |
| R6 | 新增 `shootCorrections` / `printCorrections` 纯函数；`projectStore.readRecipe` / `loadDraft` 写 `LogService`，`presetService.importFromUri` 写 `console.warn`；不弹 toast |
| 版本 | `app/AppScope/app.json5` versionCode 5938→5939、versionName 0.59.38→0.59.39（单一写入者） |
| changelog | 数组首位插 0.59.39（`2026-12-07`、`current: true`），0.59.38 改 `current: false` |
| 文档 | `doc/00` 新增 v0.59.39 摘要行；FR-239 行 46→56 PASS 并补 R2/R2b/R3/R5/R6；`design/39` P2 行改为新卡片行为 + R5 修订行 |

`pages/S2Editor.ets` 全程未碰。引擎 `src/**` 本轮未改。

## 3 验收数值

### 3.1 产物

| 产物 | 大小 | sha256 |
|---|---|---|
| `engine-ohos/dist/LATENT-v0.59.39-arm64-sign.hap` | **26,766,763 B** | `594b55ebb4bcbc9a3036b14f6c484c6065341d677479e63ced466af46f623919` |
| `engine-ohos/dist/LATENT-v0.59.39-arm64-unsigned.hap` | 30,253,552 B | — |
| `engine-ohos/dist/LATENT-v0.59.39.app` | 15,486,450 B | `68ed7acb6f07150f519a4ba6d34ac87a66d3f3000859f8aba718c6192dd3d04d` |

独立回读 HAP（`zipfile` 解 `module.json`）：

- `versionName 0.59.39` / `versionCode 5939` / `bundleName com.latentfilm.app`
- `.spv` **45** 个
- `ets/modules.abc` 含 `0.59.39`、`参数卡保留画幅与光源信息`、`修复手改配方可注入额外渲染参数`（新 changelog 文案已进包）

### 3.2 五道门禁（主会话独立复跑）

| 门禁 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | **rc=0，1765 ok / 0 failed**（0.59.38 基线 1743；+13 来自 R2/R3/R6 单测，+9 来自 0.59.39 changelog 断言） |
| `verify-release.sh <sign HAP> --submit` | **RESULT: PASS，22 ok / 0 FAIL**（SPIR-V 45、blob 9,450,196 B、profiles 34、covers 胶片 28/28 · 相纸 7/7 · 相框 10、rawfile 引用 13 无失配、profile type=release / acls=0、验签通过） |
| `python3 check-invisibles.py .` | **rc=0**，「没有不可见字符」 |
| `python3 check-fr-table.py` | **rc=0**，819 引用 / 0 问题 |
| `python3 check-ui-compliance.py` | **rc=0**，67 处图标 · FAIL 0 / WARN 0 · badge 环最小 2.058:1（门槛 2.0） |

> 环境注记：本机 `engine-ohos/scripts/*.sh` 工作区副本是 CRLF，直接 `bash` 会报 `set: pipefail: invalid option name`；复跑时用 `tr -d '\r'` 的同目录临时副本，跑完删除，三个受控脚本 sha256 与开工前一致（`build-hap.sh 4d451ed9…`、`verify-release.sh 2b3505c8…`、`sync-shaders.sh d37c355e…`）。`python` 不存在，用 `python3` shim。

### 3.3 逐条对应

- R1：`design/39:22` / `:36` = 52vp；`:61` 修订行。
- R2：四处 `JSON.stringify` 已逐处读源码确认（`printParams.ets:586`、`engineDelta.ets:142`、`renderLifecycle.ets:171`、`EditorVM.ets:2419`）。
- R2b：`EditorVM.ets:1358-1372` 回落 + `known=` / `use=` 日志。
- R3：`shootParams.ets:606` `numOr`、`:615` `normalizeExposureMethod`；`printParams.ets:621` `numOr`。
- R4：`bw_checks.py:109/:111` 阈值 `<= 1e-4`，`:146` `color_pack`，`:225/:226` 两次调用；Docker lavapipe 复跑 **56 PASS / 0 FAIL**，Portra 400 w25 d0/d1 均 `0.000000`，0.5 vs0 mean 0.24738 / vs1 mean 0.08103，单调 blue ch0 `0.0941 → 0.6525 → 0.7692`。
- R5：`cardService.ets` 追加行 y+68、18px、`TEXT_SECONDARY`；色值字面量 7 → 7。
- R6：`shootCorrections` / `printCorrections` 返回形如 `filter:"w99"->"";density:2->1;grain_amount:"1.5"->1`。

### 3.4 分项报告

- `qa_tmp/report-0.59.39-r1-doc.md`（R1）
- `qa_tmp/report-0.59.39-r2r3-fixes.md`（R2 / R2b / R3 / R6）
- `qa_tmp/report-0.59.39-r4-engine.md`（R4）
- `qa_tmp/report-0.59.39-r5-card.md`（R5）

## 4 真机待补

- 参数卡「画幅 / 光源」常显 + 滤镜追加行的实际排版与可读性：**真机待补**（宽度为理论估算，右列约 496px，最长文案 `滤镜 No.8 黄 · 50%` 约 150–170px）。
- 引擎密度测试为 Linux x86_64 / Vulkan lavapipe 软件 ICD，非真机：**真机待补**（阈值 1e-4 正是为跨驱动留的余量，真机数值尚未采集）。
- 导入脏数据修正后的 toast / 日志在真机上的可读性：**真机待补**。

## 5 收口复核补正（主会话发现 → 已修）

主会话在验收收口产出时发现三处遗留，已由收口代理补正并逐项回读：

| 位置 | 补正前 | 补正后 |
|---|---|---|
| `doc/05-开发文档/45-FR实现对照表.md:820` | `26,757,776 B` / `3650e37b…` / `0.59.38 / 5938` / `1756 ok` | `26,766,763 B` / `594b55eb…` / `0.59.39 / 5939` / `1765 ok` |
| `doc/00-项目总览与路线图.md:4` | `ArkTS **1756 项通过**` | `ArkTS **1765 项通过**` |
| `app/entry/src/main/ets/model/changelog.ets` | 被编辑工具写成 CRLF（19,277 B） | 还原 LF（18,661 B，616 行不变，`git diff --stat` = 33 插入 / 1 删除） |

补正后复跑：

- `python3 check-fr-table.py` → rc=0，819 引用 / 0 问题
- `python3 check-invisibles.py .` → rc=0，没有不可见字符
- `bash engine-ohos/tests/arkts/run.sh` → rc=0，**1765 ok / 0 failed**
- `git ls-files --eol app/entry/src/main/ets/model/changelog.ets` → `i/lf w/lf`
- `app/AppScope/app.json5` 保持 `i/lf w/crlf`（会话开始前即是工作区 CRLF 副本，本轮未触碰）

补正只动文档与 changelog 的换行，**不重打包**；HAP 与上表 sha256 不受影响（源码无变化）。

## 6 纪律确认

- 未 commit / 未 `git add` / 未 revert / 未 stash。
- 未改 `pages/S2Editor.ets`、`engine-ohos/upstream/engine/src/**`、`design/18`、`theme/layout.ets`。
- 未删 `qa_tmp/` 任何既有报告。
