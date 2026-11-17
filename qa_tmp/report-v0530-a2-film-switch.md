# report-v0530-a2-film-switch · 换胶片不生效（快路径漏发 film_stock）

日期：2026-11-10 · 根 `D:/12423/Documents/project/SpektraLab-oh` · 交接卡片：`doc/05-开发文档/156 §2.5 A2`
版本号：**未动**（仍 5300 / 0.53.0；`app/AppScope/app.json5` 只由收口代理写）。`pages/S2Editor.ets` **未动**。
验收环境：离线单测 + 静态门禁 + release 构建。**没有真机**（`2NP0224A10015764` 锁屏、无 PIN）。

---

## ① 现象

编辑器里换胶片（例如 Portra 400 → Gold 200）后，胶片名变了，`latent.log` 里也有 `set_params`，但画面色彩不变。退出再进同一工程（走慢路径重开会话）才正常。

## ② 根因（已逐行复核）

1. `EditorVM.canReuseSession()` 不看胶片变没变。只要图、色域、会话都在，就走快路径 `runFastRebuild()` → `syncParams()`。
2. `syncParams()` 的 delta 由 `buildDelta()` + `shootJson()` + … 拼成。`buildDelta` 只在相纸变化时带 `print_stock`，整条链**从不带 `film_stock`**。
3. 全文件唯一的 `film_stock` 出口是 `params()`，只在开会话时用。
4. 引擎 `engine.cpp:1783`：`stock_change = delta.has("film_stock") || delta.has("print_stock")`。不带 `film_stock` 就不重读胶片 profile、不丢负片。
5. v0.47.6 引入快路径时的「7/7 sha256 等价」验收用主机脚本 `qa_tmp/perf/rebuildcost.py` 直接发 `{"film_stock":…}`，没走 App 的 delta 拼装，所以没测出来。

附带发现的第二个缺陷：快路径不经 `openNegative`，所以 `sessionSignature` 不更新。A →（快路径）B → A 时，`canSkipRebuild()` 拿旧指纹 A 判「会话已经是 A」而跳过重建，引擎停在 B。修 A2 后这条路径会真实出现，所以一起修。

## ③ 改法

选交接卡片的方案 a，加一条「与已提交值比较」的护栏：只在胶片真变了时发，只调滑杆不会触发重建。

| 文件 | 改动 |
|---|---|
| `model/renderLifecycle.ets` | 新增纯函数 `filmStockDelta(engineFilmId, committedEngineFilmId)`：相同或空返回 `''`，否则返回 `{"film_stock":"<id>"}` |
| `viewmodels/EditorVM.ets` | 新字段 `committedFilmId`，记录会话里引擎实际用的胶片（引擎侧 id，无胶片模式下为 `DEFAULT_FILM_ID`） |
| 同上 `openNegative()` | 真机与 mock 两条开会话出口都写 `committedFilmId = engineFilmId()` |
| 同上 `closeCurrent()` | 清空 `committedFilmId` |
| 同上 `syncParams()` | delta 链末尾合并 `filmStockDelta(engineFilm, this.committedFilmId)`；两条出口都更新 `committedFilmId`；成功后刷新 `sessionSignature` |
| 同上 `canSkipRebuild()` | 增加条件 `engineFilmId() === committedFilmId` |
| `tests/arkts/filmSwitch.test.mjs`（新） | 16 条断言：纯函数 5 条、引擎前提 2 条、EditorVM 源码接线 9 条 |
| `tests/arkts/run.sh` | 在 renderLifecycle 之后挂上新测试 |

不变的部分：
- `film_bypass` 仍按 `noFilm` 单独发，「无胶片」开关不受影响（有断言）。
- 印相增量提交 `buildDelta` 不带 `film_stock`，滑杆不会掉进冷重建（有断言）。
- 非注释的 `film_stock` 字面量仍只有 `params()` 一处，新出口走函数（有断言，防止以后有人再手拼一份）。

## ④ 验收数值

### 单测门禁

```
$ bash engine-ohos/tests/arkts/run.sh
==> node filmSwitch.test.mjs
PASS 16/16
ALL OK (filmSwitch / A2)
...
all 7 checks passed            (EXIT=0)
```

完整日志：`qa_tmp/_arkts-v0540-a2.log`。

### 变异检查（证明测试真能抓住这个 bug）

在临时目录里把修复从 EditorVM 源码中去掉（恢复修复前的快路径），只跑新测试：

```
  FAIL syncParams 调用 filmStockDelta(engineFilmId, committedFilmId)
PASS 15/16
EXIT=1
```

临时目录已删除，工作区未受影响。

### 静态门禁

| 门禁 | 结果 |
|---|---|
| `check-ui-compliance.py` | 检查 64 处图标 · FAIL 0 · WARN 0 · RESULT: PASS |
| `check-invisibles.py .` | EXIT 0 |
| `check-fr-table.py` | 检查 211 个引用，问题 0 个 |

### 构建与 `verify-release --submit`

```
$ bash engine-ohos/scripts/build-app-release.sh
> hvigor BUILD SUCCESSFUL in 12 s 846 ms          (assembleHap, product=release)
> hvigor BUILD SUCCESSFUL in 2 s 733 ms           (assembleApp)
==> verify-release --submit
  ok   SPIR-V 45 个（与 build-verify 一致）
  ok   profiles 34 个（≥34）
  ok   versionName 0.53.0（与 app.json5 一致）
  ok   UI 合规静态自检（检查 64 处图标 · FAIL 0 · WARN 0 · RESULT: PASS）
  ok   签名验签通过（hap-sign-tool verify-app）
  ok   profile 类型 release
  ok   带签名且证书链可验（LATENT-v0.53.0-arm64-sign.hap）
RESULT: PASS
```

完整日志：`qa_tmp/_build-v0540-a2-release.log`。ArkTS 编译只有既有的 WARN（`S8Storage.ets:164`），无 ERROR。

## ⑤ 产物

| 文件 | 字节 | sha256 |
|---|---:|---|
| `engine-ohos/dist/LATENT-v0.53.0-arm64-sign.hap` | 25,768,777 | `aa7abdab9fedfae3a120e73e6d4bd1baddfcfee77f47e6b2794eb65d1e351dbe` |
| `engine-ohos/dist/LATENT-v0.53.0.app` | 14,787,278 | `ece54bfd12672b4f3e36f4b0738fa2ad583a30856dfd0cc254f8ff01b23c29f5` |

- 签名：AGC 发布证书 + release profile（`build-app-release.sh`），与历次提审包同一套流程。
- `.app` 内条目：`latent-default.hap`、`pac.json`、`pack.info`。
- 修复已编进包：`ets/modules.abc` 中 `filmStockDelta` 出现 2 次、`committedFilmId` 1 次。
- 原生库优化级别：release 编译 `napi_init.cpp` 为 `-O2 -DNDEBUG`。
- 版本号仍是 0.53.0，所以文件名与昨天的包相同。昨天的三个 0.53.0 产物已移到 `engine-ohos/dist/archive-v0.53.0-20261109/`，没有删除：

| 旧文件 | sha256 前 16 位 |
|---|---|
| `LATENT-v0.53.0-arm64-sign.hap` | `eb97f86b25a644fc` |
| `LATENT-v0.53.0-arm64-unsigned.hap` | `e7ca750b454143a7` |
| `LATENT-v0.53.0.app` | `3562f9f863be6c1e` |

## ⑥ 未做 / 待补

- **真机复核未做**。方法：换胶片前后各导一帧，两份 sha256 必须不同；`latent.log` 的 `set_params` 行必须含 `"film_stock"`。只拖曝光时 `set_params` 行不得含 `film_stock`，`invalidated` 应为 `print`。
- 同一轮审计发现的同类问题**没有修**，因为不在 A2 卡片范围内，已记入 `qa_tmp/report-v0540-editor-audit.md` §A：
  - 重开会话后印相参数悄悄回到引擎默认（`committedPrint` 不随 `closeCurrent` 重置）；
  - `shootJson` 漏 `extended_dynamic_range`；空滤镜时不发 `camera_filter`；
  - `localJson` 关闭时返回 `{}`；
  - M/Y 滤镜 `filter_shift_scale` 未设，±40 CC 实际只有 ±1 CC。
  这几条和 A2 是同一类根因：全量同步省略了键，而复用会话依赖「没发 = 不变」。建议作为下一张卡片一起改。
- 文档同步（`45-FR实现对照表.md`、`00-项目总览与路线图.md` 版本行）属于收口代理的工作。本轮没有升版本号，所以不写版本行。
