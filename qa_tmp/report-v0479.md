# v0.47.9 合并出包与三条驳回复测报告

> 根：`D:/12423/Documents/project/SpektraLab-oh` · 2026-11-08
> 本轮只做合并 / 版本 / 重编引擎 / 门禁 / 实测，未改功能逻辑，未动 `pages/S2Editor.ets`。

## 1 合并清单

| 批次 | 内容 | 报告 | 状态 |
|---|---|---|---|
| 引擎 | 帧级命令缓冲（113 → 1 submit） | `qa_tmp/report-v0477.md` | 已含 |
| 首启转场 | `pushUrl + 300ms clear()` + `[MOTION]` 日志 | `qa_tmp/report-transition-firstrun.md` | 已含 |
| 折叠屏图高 | `compareMaxH()` 上限 + 首页/矩阵列数自适应 | `qa_tmp/report-fold-image.md`、`report-fold-image2.md` | 已含 |
| 版本 | `app/AppScope/app.json5` = 4709 / 0.47.9 | — | 本轮唯一写入者 |

## 2 构建

| 步骤 | 命令 | 结果 |
|---|---|---|
| arm64 | `build-hap.sh --app --rebuild-engine` | EXIT 0，SPIR-V 44/44，`qa_tmp/build-v0479-arm64.log` |
| x86_64 | `--app --abi x86_64 --rebuild-engine` | EXIT 0，SPIR-V 44/44，`qa_tmp/build-v0479-x64.log` |
| 出包 | `build-app-release.sh` | EXIT 0，`verify-release --submit` PASS，`qa_tmp/build-v0479-app.log` |

> `build-hap.sh` 用 DevEco debug 签名，`verify-release --submit` 会在「profile 类型 debug」一项 FAIL —— 预期行为；release 签名与 `.app` 由 `build-app-release.sh` 产出后通过。

## 3 门禁逐条

| 门禁 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | 83 passed / 0 failed / ALL OK |
| `verify-release.sh engine-ohos/dist/LATENT-v0.47.9-arm64-sign.hap --submit` | **RESULT: PASS**（SPIR-V 44 · profiles 34 · 字体 5 · blob 9450196 B · 0.47.9 · 4709 · release · acls=0） |
| `python engine-ohos/scripts/check-ui-compliance.py` | `检查 44 处图标 · FAIL 0 · WARN 0 · RESULT: PASS` |
| `check-invisibles.py .` | 0 |
| `check-fr-table.py` | 176 引用 · 0 问题 |
| `check-market-data.py` | 28/28 · 7/7 · 10/10 · PASS |

## 4 模拟器实测（127.0.0.1:5555，1320×2856px，density 3.5）

### a. 首启「使用指南 → 首页」

`hdc uninstall` → 重装 → 启动 → 隐私同意 → 点「跳过」；`hilog | grep MOTION`：

```
[MOTION] onboarding finish tap t=1794129536706
[MOTION] exit OnboardingPage start t=1794129536874
[MOTION] enter MainPage start t=1794129536875
[MOTION] enter MainPage end   t=1794129537167   → 292 ms
```

另一轮：`1794129029930 → 1794129030157` = **227 ms**。均 **≥200 ms** ✅
（对照 v0.47.8 报告 232/238/247 ms，同一机制，同量级。）

### b. 渲染 `[gpu] submits=1 waits=1`

模拟器**无可用 Vulkan**：`Vulkan math probe: fma is not fused on a GPU device`（引擎只接受 `VK_PHYSICAL_DEVICE_TYPE_CPU` 的未融合 fma），编辑器显示「当前设备不支持引擎渲染」，材料详情右图显示「本机渲染失败」。⇒ 按 AGENTS §2.5，渲染数字取宿主 Vulkan 二进制：

```
[gpu] hello: NVIDIA GeForce RTX 3060 Ti
[gpu] submits=1 waits=1        (hello / warm-up)
[gpu] submits=2 waits=2        (open)
[gpu] submits=1 waits=1        (render)
live reprint: engine_ms=8.9553
```

日志：`qa_tmp/v0479-host-gpu.log`。宿主打印格式是 `render #N … ms`，不是设备侧 `render: OK … engine X ms`；后者需真机补测。

### c. 市场 › 材料详情两图 bounds

`uitest dumpLayout`（`qa_tmp/v0479-market-detail.json`）：

| 节点 | bounds | 宽×高 |
|---|---|---|
| 左「原图」Stack/Image | `[56,332][618,707]` | 562 × **375 px** |
| 右「成片」Stack（渲染失败占位） | `[646,332][1208,707]` | 562 × **375 px** |

375px ÷ 3.5 = **107.14vp** = `compareMaxH()`（3:2 CAP 107vp）。
该 377vp 宽屏下不加 CAP 的公式同样得 375px ⇒ **与 v0.47.8 同高**，CAP 只在 ≥446vp 宽时生效；审核机 319px 是同一 107vp 在 density 3.0 下的值。
截图：`qa_tmp/v0479/market-detail.png`。

### d. 首页一行卡片数

`qa_tmp/v0479-home4.json`：同一行 4 个 `Image`，各 **281×281 px = 80.29vp**

```
[56,360][337,641]  [365,360][646,641]  [674,360][955,641]  [983,360][1264,641]
```

`calcColumns(377) = floor((345.14+8)/84) = 4`；单卡 80.29vp 落在设计区间 [76,84)。
截图：`qa_tmp/v0479/home.png`。

转场截图：`qa_tmp/v0479/transition-0ms.png`（指南）、`transition-120ms.png`（仍是指南，`snapshot_display` 延迟 ~500ms）、`transition-250ms.png`（首页）。PIL 通道差：0 vs 120 = 0.01，0 vs 250 = 15.09。

## 5 产物

| 文件 | 大小 (B) | sha256 前 8 |
|---|---|---|
| `engine-ohos/dist/LATENT-v0.47.9-arm64-sign.hap` | 25,059,347 | `7767dd64` |
| `engine-ohos/dist/LATENT-v0.47.9-arm64-unsigned.hap` | 28,060,159 | `188191ad` |
| `engine-ohos/dist/LATENT-v0.47.9-x86_64-sign.hap` | 28,326,104 | `9d5d9066` |
| `engine-ohos/dist/LATENT-v0.47.9-x86_64-unsigned.hap` | 28,207,037 | `edc73fbe` |
| `engine-ohos/dist/LATENT-v0.47.9.app` | 14,401,238 | `8127c941` |

`.app`：`pack.info` → `com.latentfilm.app` / 4709 / 0.47.9 / build 1；内层 `module.json` → `debug=false`、`buildMode=release`。

## 6 未验证

1. 模拟器无 Vulkan ⇒ `submits/waits` 与 `engine ms` 为宿主数据，真机待复测。
2. 折叠屏展开态：模拟器不能折叠，倍数由 `127` §4 数学口径给出，真机折叠/展开各测一次待补。
3. 转场中间帧：截图工具延迟大于转场时长，只能证明起止态。
