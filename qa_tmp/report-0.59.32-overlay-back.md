# 报告 · v0.59.32 编辑器返回键先关浮层

日期：2026-11-18 存档 / 2026-11-19 真机补验 · 版本 `5932 / 0.59.32`（真机在 0.59.33 上验，见 §3.4）· 真机：**已验**

## 1 现象

编辑器页的页内浮层（配方库 / 材料详情 / 背印设置）以及说明弹框、直方图 sheet 打开时，
按系统返回键会**直接 `leaveEditor()` 退回首页**，而不是先关浮层。
`onBackPress()` 里只有 `vm.busy` / `exporting` / `fullscreen` / `exportOpen` / `exportMenu` 五个分支，
之后无条件离开；用户只能点浮层外的遮罩关闭。

发现与责任：0.59.31 真机复核时由并行会话 **31 上报**（`qa_tmp/report-0.59.28-transitions.md`）；
用户确认「继续」后由本轮修复。不是用户提出的需求。

## 2 改法

只改 `pages/S2Editor.ets#onBackPress()`：在 `exportMenu` 分支之后、无条件 `leaveEditor()` 之前，
按**视觉最上层优先**逐层关闭，每个分支 `return true`。

| 顺序 | 标志 | 关闭写法 | 理由 |
|---|---|---|---|
| 1 | `helpOpen` | 裸赋值（同 `onDisappear`） | 参数说明是 `bindSheet`，可压在背印之上 |
| 2 | `histoOpen` | 裸赋值 | 直方图同为 `bindSheet` |
| 3 | `presetOpen` | `fadeLayer()` | 自绘浮层，关闭侧必须留在动画上下文里 |
| 4 | `materialOpen` | `fadeLayer()` | 同上 |
| 5 | `imprintOpen` | `fadeLayer()` | 同上；`build()` 挂载顺序 imprint(4470) → material(4477) → preset(4482)，后挂在上 |

- 关闭路径**逐字镜像现有遮罩关闭**：三个自绘浮层现有路径只置 false，本轮不额外清 `selectedId`、不加节流。
  `onBackPress` 本来就不经过 `tapAllowed`，无需处理。
- `fadeLayer()`（`S2Editor.ets:5091` 附近）是页内浮层开合唯一出口，保证关闭侧仍有 250 ms 纯淡入淡出（AGENTS §1.4）。
- 未改布局、未改动画时长；新增色值/字号/圆角字面量 **0**。
- `tourOn` 新手教程浮层不在本轮范围。

## 3 验收数值

### 3.1 新测试 `engine-ohos/tests/arkts/editorBackKeys.test.mjs`

花括号配对截出 `onBackPress()` 函数体后逐项断言。**14 项通过 / 0 失败**
（单独运行：`node engine-ohos/tests/arkts/editorBackKeys.test.mjs`）。

覆盖：五个标志都在函数体出现且被置 false；五个分支都 `return true`；三个自绘浮层都调用 `fadeLayer`；
分支顺序 = help → histo → preset → material → imprint；全部落在末尾无条件 `leaveEditor()` 之前。
实现过程中测试自身暴露过一个提取器缺陷（从签名末尾找 `{` 会跳过函数开括号），已修正。

### 3.2 门禁（全部通过）

| 脚本 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | **rc=0**，全部 suite `0 failed`（含新 suite 14/0） |
| `build-app-release.sh`（含 `verify-release --submit`） | **BUILD_RC=0 / RESULT: PASS**，versionName 0.59.32、versionCode 5932、release profile |
| `check-invisibles.py .` | rc=0，无不可见字符 |
| `check-fr-table.py` | **803 个引用，问题 0**（原 800，FR-237 新增 3 个 token） |
| `check-ui-compliance.py` | 69 处图标 · **FAIL 0 / WARN 0**；徽标环 12 组 PASS（最低 2.030:1，门槛 2.0） |

`S2Editor.ets` 字面量（本轮 diff 前后）：`#hex`/`rgba(` **18 → 18**；`fontSize(数字)` **22 → 22**。
`app/build-profile.json5` 复原后 sha256 = `db0653b2b9202be9cbcb0410decdf4689787cd42081d4f1bbfd35c72729ab778`。

### 3.3 产物

| 产物 | 大小 | sha256 |
|---|---|---|
| `engine-ohos/dist/LATENT-v0.59.32-arm64-sign.hap` | 26,762,620 B | `286ea9f246e6008476c4f759ef1d09cab10608ee4dffdbb62403bb9cfed1bc9b` |
| `engine-ohos/dist/LATENT-v0.59.32.app` | 15,486,937 B | `d435447f0a17b4536a74b935efd7cfd4ed08d5835f98e2b481da08608b4de96b` |

未改引擎/shader，不需要 `--rebuild-engine` 或 `sync-shaders.sh`；上架包不含设备签名产物（设备包另见 §3.5）。

### 3.4 真机返回键实测（0.59.33，零安装）

设备 `2NP0224A10015764`，`bm dump` 根对象：**versionCode 5933 / versionName 0.59.33**，
installTime 1795093419950（2026-11-19 21:56）。设备包由并行会话安装；其源码树含本修复
（`S2Editor.ets` 改于 11-18 21:41，0.59.33 包构建于 11-19 20:43）。**未安装、未卸载、未清数据。**

判据：每次操作后 `uitest dumpLayout` 统计页面文字节点数，并检查浮层特征文案是否还在、编辑器 tab 是否仍在。
证据全部在 `qa_tmp/device-05932/`。

| # | 操作 | 结果（文字节点数） | 结论 |
|---|---|---|---|
| 1 | 顶栏「配方」→ 返回 | 打开 55 → 关闭 **33**（编辑器基线） | 配方层 ✓ |
| 2 | 胶片卡片「!」→ 返回 | 打开 42 → 关闭 **33** | 材料详情 ✓（与 63 的 34-13 PASS 一致） |
| 3 | 画布直方图钮 `(156,759)` → 返回 | 打开 52 → 关闭 **33** | 直方图层 ✓ |
| 4 | 调色「温度」旁「!」→ 返回 | 打开 40 → 关闭 **32** | 说明弹框 ✓ |
| 5 | 背印 › 边距 ›「设置」→ 返回 | 打开 71 → 关闭 **32**（仍在编辑器） | 背印层 ✓ |
| 6 | **叠层**：背印浮层里点「位置」旁「!」→ 返回 ×1 | 79 → **71**：说明消失、**背印浮层仍在**、仍在编辑器 | 最上层优先 ✓ |
| 7 | 同上再返回 ×1 | 71 → **32**：背印关闭、仍在编辑器 | 逐层关 ✓ |
| 8 | 无浮层时在编辑器按返回 | 回到首页（12 个文字节点） | 兜底 `leaveEditor()` 未被破坏 ✓ |

说明：第 3/4 项是 `bindSheet`，真机表现为「按返回即关且不退出编辑器」，符合预期；
但从 UI 层分不出是系统消费返回键还是进了页面 `onBackPress()`——两种落点都算对，如实记录。

截图（`qa_tmp/device-05932/`）：`shot1-preset.jpeg`、`shot2-material.jpeg`、`shot3-histo.jpeg`、`shot4-help.jpeg`；
背印与叠层（需要临时切胶片）只留 dump，没有补截图。

环境处置：第 5–7 项需要一个有胶片的工程（无胶片时「印相」tab 不可用），
临时在该工程选了 Portra 400，测完**已切回「无胶片」并 dump 复核**（`z3-nofilm.json`，33 节点、提示行在），
离开编辑器后首页正常（`z4-home.json`，12 节点）。未改任何参数，背印开关保持「关」。

### 3.5 设备签名包（冗余产物，已归档）

真机已装 0.59.33，无需再装，但构建代理仍按要求出过一次设备包用于核对签名链路：

| 产物 | 大小 | sha256 |
|---|---|---|
| `dist/archive-v0.59.33-20261119/device/LATENT-v0.59.33-arm64-device-sign.hap` | 30,381,238 B | `9d8e0c28ccdded7eb5b59059afbb1657e987e6a678997a882719b9e713be2359` |
| 同名 `-device-unsigned.hap` | 30,255,249 B | `0f6536d870884937bbbfd5bd5bcdd4a8af281b2bd918842f9a9fa74fc498a14e` |

构建 rc=0、`Verify success`、SPIR-V **45/45**、`app/build-profile.json5` 复原后 sha256 `db0653b2…`、源码零改动。
两个设备包已移入归档，`dist/` 顶层只留 0.59.33 的上架三件（`-sign.hap` / `-unsigned.hap` / `.app`）。

**构建互斥脚本隐患（建议修 AGENTS §0.3）**：在含 `build-hap` 字样的脚本里调用
`while ps -ef | grep -E "hvigor|build-hap|..." | grep -v grep` 会**匹配到自身 argv 而永久自锁**
（本轮实测空等 30 分钟）。建议排除自身 PID，或在交互式 shell 里单独跑互斥检查。

## 4 文档与版本

- `app/AppScope/app.json5`：5931/0.59.31 → **5932/0.59.32**（本轮唯一写入者）。
- `model/changelog.ets`：头部插入 0.59.32（current true，3 条），0.59.31 改回 false。
- `doc/06-上架材料/21-版本说明-0.59.32.md`（新）：完整/精简/一句话 + 包信息。
- `doc/05-开发文档/45-FR实现对照表.md`：`## v0.59.32 追加` + **FR-237**。
- `doc/00-项目总览与路线图.md`：0.59.32 版本行。
- `design/38-v0.59.28-转场补齐.md`：追加 `## 6 v0.59.32 补`（该文讲编辑器浮层开合与 `fadeLayer`）。

## 5 未做 / 待补

1. **真机已补验（2026-11-19 22:33–22:39，设备 `2NP0224A10015764`）**：见 §3.4。零安装 —— 设备当时装的是
   `0.59.33（5933）`，其源码树包含本修复（`S2Editor.ets` 改于 11-18 21:41，0.59.33 包 11-19 20:43 构建），
   故直接在该包上验行为；未 uninstall、未清数据。
2. `helpOpen` / `histoOpen` 是 `bindSheet`：真机上「按返回即关闭且仍停在编辑器」**行为已验证**，
   但无法从 UI 层区分是系统先消费返回键还是进了页面 `onBackPress()`；两种落点都符合预期，如实记录。
3. **本轮不验「淡入中间帧」**：`dumpLayout` 节点数只证明开/关落点，不能证明 250ms 内的透明度逐帧变化；
   设备 `snapshot_display` 落盘 0.6–0.7s，抓不到中间帧。该项仍挂「真机待补」，等 `fadeLayer` 有 `[MOTION]` 日志或可录帧再补。
4. `tourOn` 教程浮层未处理。
5. `design/38-*.md` 与 `doc/06/…/21-*.md` 命中仓库 `.gitignore` 的 `/*` 规则，后续入库需 `git add -f`。
6. 未提交 git。

## 6 协作

- 0.59.32 与 `S2Editor.ets` 由本轮独占；31 明确本轮不碰这两处、不再抓 0.59.32。
- 未触碰 `EditorVM.ets`、`PresetSheet.ets`、`S7Market.ets`、`presetCategory.ets`、`official.json`、引擎 C++。
- 版本说明口径按事实写：**0.59.31 上报 / 0.59.32 修复**，不写成用户提出。
