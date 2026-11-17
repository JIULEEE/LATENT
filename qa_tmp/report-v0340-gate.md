# report · v0.34.0 发布门禁（R13）

> 一句话：包出来了，**但门禁两条红，按口径不可签收**。红的两条都不是本版新写的代码，是「权限口径过期」和「设计稿 JSON 滞后」；两条都不在本版允许改的文件里，所以只报告不修。
> 真机离线，全程没有任何真机结论。

## §1 版本

| 项 | 值 |
|---|---|
| 改前 | `versionCode: 3300` / `versionName: "0.33.0"` |
| 改后 | `versionCode: 3400` / `versionName: "0.34.0"`（`app/AppScope/app.json5`，只动这两行） |
| AboutDetailPage | **未改**：`app/entry/src/main/ets/pages/AboutDetailPage.ets:97-98` 已是 `this.versionName = info.versionName; this.buildNo = \`${info.versionCode}\``，读 bundleInfo，无硬编码 |
| HAP 内实证 | `module.json`: `"versionName":"0.34.0","versionCode":3400` |
| verify-release | `ok versionName 0.34.0（与 app.json5 一致）` / `versionCode 3400` |

## §2 构建

```
$ bash engine-ohos/scripts/sync-shaders.sh --check
ERROR: 缺少 --raw            # exit 1；该 --check 必须带 --raw/--spv（命令写法问题）

$ bash engine-ohos/scripts/sync-shaders.sh --raw app/entry/src/main/resources/rawfile/spk \
      --spv engine-ohos/build-verify/arm64/engine/resources/vulkan --check
  SPIR-V: rawfile 44 / 构建产物 44，本次同步 0，不一致 0，缺失 0，多余 0     # exit 0

$ bash engine-ohos/scripts/build-hap.sh --app --rebuild-engine
==> 构建引擎（arm64）   configure 0.2 s / build 0.2 s，ninja 只跑 [1/1] copy_directory resources
==> hvigor 打包         CompileArkTS 3s974 · PackageHap 371ms · SignHap 1s820 · BUILD SUCCESSFUL in 10s484
==> verify-app          Digest verify result: true / Verify success
  dist/LATENT-v0.34.0-arm64-unsigned.hap   27066930  0e873d44 26M
  dist/LATENT-v0.34.0-arm64-sign.hap       27185597  f88e264a 26M
  HAP 内 .spv: 44（期望 44）
```

- `--rebuild-engine` **带了**。引擎脚本跑了但判定无需重编：`libspektralab_engine.a` 时间戳 2026-11-05_15:33:03，引擎源码树里没有比它更新的 `.cpp/.h/.comp`（`find -newer` 只命中 2 个测试 `main.cpp` + 1 个生成头）。
- 未出现「改了 ArkTS 但行为没变」的迹象：`haptics.ets`（11:23 写入）在 `modules.abc` 里命中 7 次，见 §3；无需 `--clean`。
- 全量日志：`qa_tmp/gate-v0340/build.log`。

## §3 产物回读

| 项 | 实测 |
|---|---|
| sign HAP 大小 | **27,185,597 B** |
| sign HAP sha256 | `f88e264a609eaa281c20552bf71ba3178947e750191f4d9db6ac80790eb3a6a2` |
| unsigned 大小 / sha256 | 27,066,930 B / `0e873d441b96b2606844f8b2a07c8bbb3702cef2f53383b1c8ea856a21f8dd73` |
| `libs/arm64-v8a/liblatent.so` | 1,392,728 B / `7e4f0ce050085360588dffa0df5efcae0686dc3313889a8e9d6de9ecea3774eb` |
| `libs/arm64-v8a/libraw.so` | 1,943,400 B / `5c5535fc53a6bf73d2728fe2cfc42b05427d207735f7a378b26dee522126b3a1` |
| `libs/arm64-v8a/libc++_shared.so` | 1,262,504 B / `388e0df23d7bfddc2ea01b4e87f8dc359e33df1a7a44705e0a672609ee45b2f9` |
| `rawfile/spk/vulkan/*.spv` | **44**（与 `build-verify/arm64` 逐文件 sha256 全等 44/44） |
| `rawfile/spk/` 总文件数 | **132**（44 资源 + 44 spv + 44 封面） |
| `ets/modules.abc` | 1,721,364 B |
| ↳ `renderLifecycle` | 3 |
| ↳ `haptics` | **7**（本版新增模块确实进包） |
| ↳ `MaterialDetailSheet` | 5 |
| ↳ `EdgeFade` | 7 |
| ↳ `bindToScrollable` | 1 |
| ↳ `bindSheet` | 1 |
| HAP `module.json` | `versionName 0.34.0` / `versionCode 3400`；`requestPermissions: [DETECT_GESTURE, VIBRATE]`；`buildMode debug`；`minAPIVersion 60100023` / `targetAPIVersion 60101024` |
| `ohos.permission.VIBRATE` | **存在**（`module.json5:18-22`） |

解包路径：`qa_tmp/gate-v0340/readback/`。

## §4 门禁表

| # | 命令 | 结果 | 备注（真实输出摘录） |
|---|---|---|---|
| 1 | `bash engine-ohos/scripts/sync-shaders.sh --check` | 用法错 exit 1 | `ERROR: 缺少 --raw`（见 §2，正确形式 PASS） |
| 2 | `sync-shaders.sh --raw <spk> --spv <build>/vulkan --check` | PASS | 原文：`rawfile 44 / 构建产物 44，本次同步 0，不一致 0，缺失 0，多余 0` |
| 3 | `bash engine-ohos/scripts/build-hap.sh --app --rebuild-engine` | PASS | `BUILD SUCCESSFUL in 10 s 484 ms` + `verify-app success` |
| 4 | `bash engine-ohos/scripts/verify-release.sh engine-ohos/dist/LATENT-v0.34.0-arm64-sign.hap` | **FAIL ×2** | `FAIL requestPermissions 2 项，应为 0` · `FAIL module.json 出现 ohos.permission 字样（应保持零声明）` · `RESULT: 2 FAIL`（其余 17 项 ok） |
| 5 | `bash engine-ohos/tests/arkts/run.sh` | PASS | 14 套件；`PASS 12/12`、`PASS 29/29`，exit 0 |
| 6 | `bash engine-ohos/tests/stress/run_all.sh` | PASS | `OVERALL PASS 4/4 pass, 0 skip`：20/20 · 217/217 · 30/30 · 50/50（12s/8s/7s/36s），**未 SKIP** |
| 7 | `python engine-ohos/scripts/check-fr-table.py` | PASS | `检查 102 个引用，问题 0 个` |
| 8 | `python engine-ohos/scripts/check-invisibles.py .` | PASS | `没有不可见字符` |
| 9 | `python engine-ohos/scripts/check-market-data.py` | PASS | `films 27/27 · papers 7/7 · frames 10/10`，`RESULT: PASS` |
| 10 | `python engine-ohos/scripts/gen-market-data.py --check` | **FAIL** | `ERROR: marketData.ets 与 10-材料市场-数据.json 不同步`，exit 1，21 条胶片差异 |
| 11 | `python engine-ohos/scripts/check-covers.py . <hap>` | PASS | `胶片 27/27 · 相纸 7/7 · 相框 10` + `profiles 27/27`（不带参数只打用法 exit 2） |
| 12 | `python engine-ohos/scripts/check-rawrefs.py . <hap>` | PASS | 模板 27/7/10 命中，`$rawfile 引用 6 个，无匹配 0 个`（不带参数 exit 2） |
| 13 | `bash engine-ohos/tests/overscan_raster/run.sh` | PASS | `ALL OK (0 failures)`；`8189x482 11.0 ms (358.83 Mpx/s)` |

**PASS 10 / FAIL 2 / 用法错 1。**

### §4.1 FAIL ① 权限口径（最小复现）

```bash
unzip -p engine-ohos/dist/LATENT-v0.34.0-arm64-sign.hap module.json \
  | python -c "import json,sys;d=json.load(sys.stdin);print([p['name'] for p in d['module']['requestPermissions']])"
# ['ohos.permission.DETECT_GESTURE', 'ohos.permission.VIBRATE']
```
门禁判定在 `engine-ohos/scripts/verify-release.sh:89-98`，期望 0 项；口径文档 `doc/06-上架材料/06-零权限与ACL核验.md`。
两条都是 `system_grant`，`profile acls=0`，不会触发 `9568289`。**是口径过期，不是构建缺陷。** 修法需人定：改口径文档+脚本，或撤掉功能。

### §4.2 FAIL ② 市场数据不同步（最小复现）

```bash
python engine-ohos/scripts/gen-market-data.py --check
# ERROR: ...marketData.ets 与 10-材料市场-数据.json 不同步，请运行 gen-market-data.py
```
- `design/10-材料市场-数据.json`：`films 27 / available 6`；`marketData.ets`：`MARKET_FILMS 27 / available:true 27` → **21 条差异**，形态为 `desc` 去掉「v1.1 开放。」+ `available false→true`。
- 时间戳：JSON 2026-11-04_23:06:56 < ets 2026-11-05_17:33:24（v0.33.0 开片时漏回写设计稿）。
- **禁止**用 `python engine-ohos/scripts/gen-market-data.py` 直接"修"——那会把 21 支胶片回退成不可用。正确修法是更新 JSON 后重跑 `--check`，JSON 不在本版允许改动范围。
- 差异全量：`qa_tmp/gate-v0340/gen-market-data.diff.txt`。

## §5 文档

| 文件 | 改了什么 |
|---|---|
| `doc/00-项目总览与路线图.md` | `:3` 版本行 `v0.33.0`→`v0.34.0` + 交付包 27,185,597 B / sha256 `f88e264a609eaa28` + 不可签收提示；`:29` 新增 v0.34.0 历史条目；`:32` 「当前交付包」换成本版数字（保留 v0.33.0 作为上一版） |
| `doc/05-开发文档/45-FR实现对照表.md` | **`:254` FR-99 状态列 `⬜` → `🟡`**，实现位置 `—` → `services/haptics.ets#hapticTick` / `#hapticSelect` / `#hapticBoundary` + 6 处接入点；离线证据 → `modules.abc` 回读 `haptics ×7`、`VIBRATE`、SDK 依据（`@kit.SensorServiceKit` 无 `hapticFeedback`，走 `vibrator.startVibration`，`@ohos.vibrator.d.ts:190`）；真机列写明「六类只落地三类（缺长按/成功/失败），待真机」。另同步 `:242` 小节导语与 `:258`/`:259` 两条脚注（原文断言「FR-99 连代码都没有」，与本版冲突） |
| `doc/05-开发文档/93-v0.34.0-发布门禁.md` | 新建：构建参数 / 产物表 / 回读清单 / 13 条门禁表 / 文件改动 / 7 条遗留风险 |
| `qa_tmp/report-v0340-gate.md` | 本文件 |

改完复跑：`check-fr-table.py` → `检查 102 个引用，问题 0 个`（改前 95）；`check-invisibles.py .` → `没有不可见字符`；`verify-release.sh` 复跑仍 `RESULT: 2 FAIL`（两条 FAIL 未因文档改动变化，其余 ok 项全部保持）。

## §6 风险

1. 触感全部真机未验：是否真振、`usage:'touch'` 审核口径、无马达/关振动静默、`MIN_GAP_MS=30` 拖动是否仍吵。
2. `buildMode: debug` + `profile type=debug`：本包只能调试装机，提审须 release 变体 + `--submit`。
3. 引擎本轮未重编（源码无变更）。以后改引擎必须重跑并比对 `liblatent.so` sha256，否则重演 v0.22–v0.28「新 so + 旧 spv」暗红。
4. 权限债务：`DETECT_GESTURE` + `VIBRATE` 让「零权限」卖点失效，口径不更新则**每版必红两条**。
5. 市场数据双源（ets / design JSON）必须同批改，否则 `--check` 必红——本次即漏改。
6. debug profile 白名单只有模拟器 UDID，零售机装机会 `9568257`。
7. 45MP `≤1.5 GiB` 内存目标仍结构性不可达（`92-引擎压测与内存基线.md`），本版无变化。

---

### 12 行摘要

1. 版本已升：`versionCode 3400` / `versionName "0.34.0"`（`app/AppScope/app.json5`），AboutDetailPage 已读 bundleInfo，未改。
2. 构建：`build-hap.sh --app --rebuild-engine` 成功，`hvigor BUILD SUCCESSFUL 10s484`，`verify-app success`。
3. 引擎带 `--rebuild-engine` 跑了但无需重编（无源码更新，ninja 只 copy resources）。
4. 产物：`dist/LATENT-v0.34.0-arm64-sign.hap` 27,185,597 B / sha256 `f88e264a…a6a2`；未签名 27,066,930 B。
5. HAP 回读：spv 44（与 build-verify 逐字节同）、`rawfile/spk` 132 文件、`module.json` 版本与 `VIBRATE` 均在。
6. `modules.abc` 关键词：renderLifecycle 3 / haptics 7 / MaterialDetailSheet 5 / EdgeFade 7 / bindToScrollable 1 / bindSheet 1，全 ≥1。
7. 门禁 13 条：**PASS 10 / FAIL 2 / 用法错 1**。
8. FAIL①：`verify-release.sh` 判 `requestPermissions 2 项`（DETECT_GESTURE + VIBRATE），零权限口径过期。
9. FAIL②：`gen-market-data.py --check` 报 ets 与 `design/10-材料市场-数据.json` 不同步，21 支胶片 `available` 差异。
10. 其余全绿：arkts 14 套件、stress `OVERALL PASS 4/4`、fr-table 102 引用 0 问题、invisibles、market-data、covers、rawrefs、overscan `ALL OK`。
11. 文档已同步：总览版本行 + FR-99 `⬜→🟡`（`:254`，附 6 处接入与 SDK 依据），门禁记录落 `doc/05-开发文档/93-v0.34.0-发布门禁.md`。
12. **结论：本构建不可签收**（按门禁口径）；两条 FAIL 均非本版业务缺陷，修法都需人定且超出本版允许改动范围。
