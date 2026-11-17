# report-v0550-diagfix（诊断页读取中卡住）

> 来源：修复代理的交付内容，由主会话复跑门禁、拆包核对后落盘（子代理环境不允许写 .md）。
> 包：debug，arm64（`build-hap.sh --app`），用于真机验证；最终正式包另行重打（见文末）。

## 根因（代理给出，非猜测）

`app/entry/src/main/ets/pages/DiagnosticsPage.ets` 的带参数 `@Builder readout(label, value)`（修复前约 :1107）与 `reason(text)`（约 :1128）在 **ArkUI V2 下不会随实参依赖的 `@Local` 重建**。

- 项 4 把 `refresh()` 改成异步后，首帧 build 时 `envGpu/envSpv/status` 仍是空值，行按「读取中…」占位渲染；
- 约 10 ms 后异步结果写进 `@Local`，但带参 builder 的实参只在首次 build 求值一次，**行内容冻结**。

真机探针证明：同一屏里直接绑定的 `PROBE_DIRECT gpu=Maleoon 910 spv=45 statusNull=false` 已更新，而 `readout` 四行仍是「读取中…」；taskpool 任务同秒 resolve、无 JS 异常，排除 `countSpvAsync` / taskpool 卡死。

## 改法

- **根因**：新增 `@ComponentV2 struct DiagRow`（`@Param label/value/warn`）与 `DiagReason`，复刻原标题/值样式；全文 25 处 `this.readout(...)`、8 处 `this.reason(...)` 改为子组件调用，删除旧带参 builder。`card(title)` 实参是字面量，保留。
- **`refresh()` 收口**（:222）：`try/catch/finally`，任何退出路径（含提前 return、异常）都复位 `refreshing`；`finally` 只在 `ownRefresh(seq, this.refreshSeq)` 时复位，被后一次刷新超车的那次不清新一次的加载态。
- **超时兜底**：新增 `model/asyncGuard.ets`（`withTimeout` 一次性定时器，settle 即 `clearTimeout`；`ownRefresh`；`spvCountNote`；`statusNote`）。`engineStatus` 3 s、`memoryReport` 3 s、资源解包 8 s、`listFile` 3 s；失败写 `spvError` / `failed` / `memFail`，界面显示「读取失败：…」。
- **`ensureResourcesAsync`**（`services/resourceService.ets`）：单飞加 8 s 超时，超时释放并 `hilog.warn`；新增 `asyncDeployGen` 代次，被放弃的那趟在下一个 `await` 自行退出，避免与新一趟并发写。
- **重复日志前缀**：`EditorVM.ets` 10 处 `frame: …`、2 处 `migrate: …` 去掉重复前缀。
- 所有临时探针（`DIAGPROBE` / `PROBE_DIRECT` / `PROBE_STATUS`）已清除。

## 验收

### 门禁（主会话复跑）

| 门禁 | 结果 |
|---|---|
| `tests/arkts/run.sh` | exit 0；新增 `diagRefresh.test.mjs` 13 passed |
| `check-ui-compliance.py` | 66 处图标，FAIL 0 / WARN 0 |
| `check-fr-table.py` | 215 个引用，问题 0 |
| `check-invisibles.py .` | exit 0 |
| `S2Editor.ets` 色值字面量 | 75（不变） |
| `DiagnosticsPage.ets` 新增 `#hex`/`rgba(`/`fontSize(数字)` | 0 |
| arm64 hvigor 编译 | BUILD SUCCESSFUL，ArkTS ERROR 0（代理执行） |
| HAP 内 `.spv` | 45/45 与 `build-verify/arm64` 一致（代理核对） |

### 真机（`2NP0224A10015764`，`install -r` 覆盖，未卸载/未清数据）

| 场景 | 结果 | 证据 |
|---|---|---|
| 修复前现场复现 | 四行全「读取中…」 | `R5-01-prefix-repro` |
| 进入诊断页 0.6 s | Maleoon 910 / spv 45 / spektrafilm-native 0.1.0 / render_core=native-vulkan；「读取中…」0 次 | `R5-02-enter-0.6s.json`、`R5-03` |
| 引擎块 | 状态=正常、创建=75.3 ms、预热=747.1 ms、内存=0.4 MB | `R5-04-enter-scrolled` |
| 刷新 ×3 | 每次 1 s 内有值，0 处「读取中…」 | `R5-05…R5-08` |
| 退出重进 | 2 s 有值，0 处「读取中…」 | `R5-09` |
| 编辑器渲一帧后再进 | latent.log `frame: pixelmap 1600x1067 … elapsed_ms=215.4`；诊断页 2 s 有值 | `R5-10…R5-14` |

## 设备与工作区

- 手机保持安装新 debug 包。新增 `/data/.../projects/mwdpic9x447o/`（验证用内置样张项目）。
- 既有 12 个项目 / 46 个文件 size 全部未变，未打开/修改/删除任何既有项目；未改设置开关。
- 未碰模拟器、无 git 操作、未碰 `app/AppScope/app.json5`。
- 文档：`doc/00-项目总览与路线图.md` 版本行追加本轮说明（版本号仍 v0.55.0）、`doc/05-开发文档/45-FR实现对照表.md` FR-87 追加实现说明。

## 最终正式包（主会话重打）

诊断页修复在上一份 release 包之后，故重打：

| 文件 | 大小 | sha256 |
|---|---|---|
| `engine-ohos/dist/LATENT-v0.55.0-arm64-sign.hap` | 26014569 B | `61e78ad6faa001cfa07bb7a55e808336329689b44c8ca46bd1d19b64fdb9e163` |
| `engine-ohos/dist/LATENT-v0.55.0.app` | 14889292 B | `bda74a9c44c88780bc644a7e95b643afab8e484b1261a11516c96508c2610826` |

- `verify-release --submit` RESULT: PASS。
- 主会话拆包核对：`ets/modules.abc` 含 `DiagRow`、`withTimeout`、`ownRefresh`、`planGateFrame`、`migrateStaleGateCrop`、`splitBarLayout`、`regradeCacheTag`；HAP 内 45 个 `.spv` 与 `build-verify/arm64` 逐个一致；`liblatent.so` sha256 `1cf4c01e…e32b5`。
- 上一份 release 包已移入 `engine-ohos/dist/archive-0.55.0-pre-diagfix-20261112-2335/`。

## 仍未覆盖

- 安全模式提示、失败提示的触发路径未在真机验证。
- 裁切框双帧、全尺寸导出的扫描虚化未验。
- 诊断页在 Vulkan 不可用 / 引擎未初始化时的三张降级截图仍未拍。
