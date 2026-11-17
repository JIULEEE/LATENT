# report-v0550-device-r4（12 项修复真机验证）

> 来源：真机测试代理的交付内容，由主会话抽查证据后落盘（子代理环境不允许写 .md）。
> 包：`LATENT-v0.55.0-leftover-arm64-sign.hap`，29223743 B，sha256 `67ab8948…957a`（debug 签名、原生库 -O3）。**耗时数字仅供参照，不作性能结论。**
> 设备：HBN-AL00（`2NP0224A10015764`）。证据 `qa_tmp/device-v0550/R4-*`（254 个文件），过程在 `notes.txt`。

## 结论

12 项修复逐项真机验证：**10 项 PASS、1 项未触发、1 项 FAIL（新问题）、1 项未验**。

| 项 | 结果 | 关键数值（主会话抽查过日志） |
|---|---|---|
| 1 A 边框 + 非中性几何 | **PASS**（9 组合） | `gate bake 120_645 / 135_half / 135_xpan` × 裁切 / 翻转 / 旋转；via=`rgba`（8bit）/`centered`（中性几何）；全部 `render: end full -> full`，`is not the` 0 条 |
| 2 C 16bit | **PASS** | `via=native-f32 … bits=16`；`openSessionLinear: gate crop x=194 -→ 3085x2314 (f32 rows copied, bits kept)`；6×6、6×17 也成功；带边框退出重开正常 |
| 3 回退 | **PASS** | `gate off (off) -> restore 1600x1067`；关边框成片 848x723 = 用户自己裁的框，不是片门尺寸 |
| 4 对比 | **PASS**（看图） | 分屏 25/50/75 石块、冰川跨分割线连续；按住对比原图只盖画面区 |
| 5 B 失败提示 | **未触发** | 修复后 9 组合全成功，没造出失败；界面 grep `is not the` 0 条 |
| 6 D 批量 | **PASS** | 16bit 那张 `batch: gate … kind=bake … native=1` → `fit long edge 3400 → 3400x1833`；8bit → `3400x3144`；无 FAILED |
| 7 重置提示 | **PASS** | 顶栏重置后 +0.8 / +1.1 / 3 s 三次 dump 状态行均为「整体冷暖」，无「参数已改」 |
| 8 裁切框 | **PASS**（单格） | 框 = 画面区（0.686 × 0.949），片基不压暗；拖角后成片内容与框内一致；关边框整框与旧版一致 |
| 9 扫描虚化 | **PASS（限同档）** | 1600 预览与分享成片同尺寸灰度梯度比 **1.014** |
| 10 分屏缩略图条 | **PASS** | 开边框时原图半边从画面区左缘起，不铺到片基；关边框与旧版一致 |
| 11 旧裁切迁移 | **PASS**（grep） | 新 DNG 项目：`migrate: stale gate crop kept … reason=full-frame`；`cleared` **0 条**；`gateCropMigrated=1` |
| 12 诊断页 | **FAIL** | 见下 |
| 13 安全模式提示 | **未验** | 没有自然进入安全模式，按规则没强造崩溃 |
| 14 regrade 日志 | **PASS** | `regrade:live:hit` **5** 次 / `miss` 1 次；分享后出现一次 `live 16-bit cache empty (expected after …)` |
| 15 回归抽查 | **PASS** | 印相、调色四分项及各自重置、裁切、旋转、翻转、顶栏重置、撤销都出片；成品半区均值 RGB 85/92/103（无暗红）；首页 / 市场 / 配方面板正常 |

## 新问题：诊断页环境块永远停在「读取中…」

- **复现**：设置 › 关于 › 引擎诊断。首屏立即出现「读取中…」，之后不再变化；点「刷新」只重发任务，仍不更新。两次进入（20:23、22:49）都复现，持续 4 分钟 / 50 秒。
- **日志**：`taskpool::Task Perform: engineStatusTask / memoryReportTask` → `Task PerformTask End`（同一秒内结束），30 s 后 `taskpool:: A:2, R:0, I:2, O:0`，**无 JS 异常**。
- **主会话分析**：环境块显示「读取中…」的条件是 `refreshing === true` 且 caps 为空（`fillEnv()` 里）。状态行、内存行也用 `this.refreshing` 决定是否显示「读取中…」，三处同时卡住 ⇒ `refresh()` 的 await 链没走到底、`refreshing` 一直为 true。
  - 两个 taskpool 任务都在同一秒 `End`，说明 `engineStatusAsync` / `memoryReportAsync` 已结算。
  - 因此嫌疑落在 `DiagnosticsPage.ets:179` 的 `spvTask`（`countSpvAsync` → `ensureResourcesAsync` → `fs.listFile`）不返回；且日志里没有任何 `resource: async deploy done` 行。
  - 另外 `refresh()` 的各段都有 `if (seq !== this.refreshSeq) return;`，一旦被后发起的刷新顶掉就会直接返回、**不重置 `refreshing`**；`aboutToAppear`、菜单「刷新」、`runPipeline` 前后都调用它，存在并发顶替的可能。
- **未确认**：代理只读了 `DiagnosticsPage.ets:165-200` 与 `engineService.ets` 的两个 async 函数，没有逐行调试；主会话读了 `refresh()` / `countSpvAsync()` / `ensureResourcesAsync()` / `deployAsync()`，也没能定死是哪一步。**根因待查。**

## 轻微问题（仅日志）

- 重复前缀：`frame: frame: gate bake …`、`migrate: migrate: stale gate crop kept …`。功能无影响。

## 覆盖缺口

- 裁切框只测了半格**单格**，双帧没测。
- 扫描虚化只验了同一档位（分享路径固定 `tier=preview`）；「长边变大模糊不变」这半条需要 full / 24mp 档，要写图库，本轮禁止，未验。
- 失败提示与安全模式提示都没有触发条件，未验。
- 旧裁切迁移路径真机无法复现（旧项目已被用户删除），只有单测。

## 设备状态

- 安装：`install -r` 成功，指纹 `934353…F26F` → `C345651E…8582`，`installTime` 不变（数据保留），`updateTime` 1794482326421。
- 设备停在「设置 › 关于」页。
- 开测前已有 10 个项目，结束时 stat + md5 逐行一致，未被改动。
- 代理新建 2 个项目：`mwdizkrysjk5`（内置样张）、`mwdnc5khx41n`（导入的 sample-raw.dng，16bit）。
- 设备上留下：`cache/share/` 新增 2 张 jpg；`/data/local/tmp/dv*.json|jpeg`；`Download/latent_qa_r4_sample-raw.dng/`（`hdc file send` 又把文件建成目录，需手动删）；旧 `Download/latent_qa_v0550_sample-raw.dng/` 仍在。
- 未写图库、未进相册、未向用户文档目录保存文件。
- 外部输入 3 次：21:29 系统自动更新小艺、22:14 机主手指解锁、早上 19:30 协同远程反控（续做前已确认后重启）。本轮没有别的 hdc 客户端驱动手机。
