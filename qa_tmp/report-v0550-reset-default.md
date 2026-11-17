# report-v0550-reset-default

> 来源：重置/编辑器修复代理的交付内容，由主会话落盘（子代理环境不允许写 .md）。
> 包：debug（`build-hap.sh --app --no-sign`，arm64 与 x86_64 各编一次）。
> 设备：只有两台 x86_64 模拟器，无真机。模拟器无 Vulkan，编辑器停在「当前设备不支持引擎渲染」。
> **重置与对比对齐的运行时行为一条都没验证过，全部真机待补。**

## 现象与根因

用户 2026-11-11 反馈：点顶栏「重置」后，对比的原图和成品不是同一张图；预期重置 = 所有操作回默认。

1. `resetToInitial()` 恢复的是「打开项目那一刻的快照」，项目存盘时带的胶片、边框、裁切、调色在重置后都还在。
2. VM 单例，`beginOpen()` 不清 `initialSnapshot`，样张路径会沿用上一个项目的快照。
3. 对比基准取 `uncroppedPrepared ?? prepared`；开边框后引擎用的是裁成片门比例的 `prepared`，左边显示的却是未裁源图。
4. `latitudeCurve`、`neutralManual` 不在快照里，重置/撤销带不回来。

## 各项：改法与状态

| 项 | 状态 | 改法 |
|---|---|---|
| A 重置回默认 | 完成 | 新文件 `model/editorDefaults.ets` 是默认态唯一来源（新建项目与重置同源）。VM 删掉 `initialSnapshot`、`canResetInitial`、`resetToInitial`，新增 `defaultSnapshot`、`isDefaultState`、`canReset`、`resetToDefault`。已是默认态不压历史；否则压一层可撤销的 'shoot' 历史。中性滤镜不写死，靠 `neutralRedigest` 强制带 `print_stock` 让引擎重查表 |
| B 文案 | 完成 | 无障碍文本「重置全部参数」，toast「已重置为默认」/「重置失败，请重试」；默认态下按钮置灰；`editorGuide.ets` 加「重置」条目 |
| C 快照补字段 | 完成 | `Snapshot` 加 `latitudeCurve`、`neutralManual`，取/还/比/历史补缺四处都接了。老 `history.json` 缺项补当前工程值，不抛。曲线变了强制进引擎，`canSkipRebuild` 也比较曲线 |
| D 对比同取景 | 完成，**有残留** | `buildGeoSource` 与 `geoSourceKeyOf` 改从 `this.prepared` 出发，键加 `preparedGen` 前缀，`adoptPrepared` 时失效 |
| E 只动调色时重置被跳过 | 已修 | 复核属实。跳过重建的分支在调色不一致时补 `regradeLive` 并回写基线 |
| F 调色撤销后拖回原值不生效 | 已修 | 复核属实。`applySnapshot` 的 grade 分支成功后回写 committed 四组 |
| G 曲线横向移动 | **未改代码** | 不是「忽略 x」，是按真实 x 求值后在 5 个等距点重采样，只有精度损失。见残留 |
| H 旋转页重置/翻转不换算裁切 | 已修 | 复核属实（shader 先镜像再反解旋转）。新增 `recropFor`，`composeFlip`、`resetComposePage`、VM 的 `setMirrorH/V` 都走它 |
| I 套配方不准备边框底图 | 已修 | `applyPreset` 在重建前先 `prepareBorderFrame()` |
| J 调色分项重置 | **只修了索引** | `resetHsl(this.knobIndex())`。入口去留待用户定 |
| K 背印样式 `led` | 已修 | `FrameStyle` 收成 `lcd / dots / data`，`led` 和未知值归一到 `lcd` |
| L 低优先级四条 | 已修 | `sameSnapshot` 比 LGG/曲线/HSL；`flushPendingEdits` 冲刷边框和几何定时器；`handlePageHide` 清几何定时器；`committedFrameOn` 挪到 set_params 成功后才写 |
| M boot 异步解包 | 完成 | `await ensureResourcesAsync(context)`，try 与 catch 里 await 之后都查 `dropStale(bootJob)`，失败语义不变 |

### 残留

- **D**：边框开着时成品画布含片边黑框，左图只有画面，无法逐像素对齐。引擎有 `spk_overscan_geometry`，但 NAPI 没暴露，彻底对齐要改 native。16bit 加边框时左右取景是否一致没有验证。
- **G**：控制点横向挪离 0.25 网格时曲线形状会偏。实测一例（中间点挪到 (0.4, 0.7)）最大偏差 **0.1716**（满幅 1.0）；`gradeParams.ets:947` 注释里「视觉上不可分辨」偏乐观。加密采样要同时改 native 内核、NAPI、host 测试和调用方，还要 `--rebuild-engine`，本轮没动。
- **扫描虚化 sigma**：`scanner_blur_sigma()` 直接返回像素值，是同文件三个 sigma 里唯一没按分辨率缩放的，预览与全尺寸导出的模糊相对强度会不一致。按要求未改。

## 验收数值

| 门禁 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh`（代理当时） | exit 1，仅 `preset_test.mjs` 2 项失败（另一代理在途改动所致） |
| `bash engine-ohos/tests/arkts/run.sh`（**主会话在三路都交回后复跑**） | **exit 0** |
| 新增 `resetDefault.test.mjs` | 21 passed |
| `frameParams.test.mjs` | 32 passed, 0 failed（第 96 行的 `'led'` 步改成 `'dots'`，因 `led` 归一后不再产生 delta） |
| `check-ui-compliance.py` | 检查 62 处图标，FAIL 0，WARN 0，PASS |
| `check-invisibles.py .` | exit 0 |
| `check-fr-table.py` | 217 个引用，问题 0 个 |
| hvigor arm64（`--app --no-sign`） | BUILD SUCCESSFUL 14 s，`CompileArkTS` 8 s，0 ERROR |
| hvigor x86_64（`--app --abi x86_64`） | BUILD SUCCESSFUL 17 s，签名通过 |
| `grep -cE "#[0-9A-Fa-f]{6}\|rgba\(" pages/S2Editor.ets` | 前 77，后 77 |
| `verify-release.sh --submit` | **未跑**（留给收口） |

新增单测是纯函数加读源码字符串查接线，只证明代码写成了这样且能编译。

### 最终工作区补充（三路全部交回后）

- 代理为上模拟器打过一次 `--abi x86_64` 包，把 x86_64 版 `.spv` 同步进了 rawfile；之后重跑 arm64 构建恢复。rawfile 45 个 `.spv` 与 `build-verify/arm64` 逐个比对差异 0 个。
- 最终 arm64 HAP 内回读（HAP、工作区 rawfile、`build-verify/arm64` 三处一致，主会话独立核对了后两处）：
  - `spk_local_mask_apply.spv` 7840 B，sha256 `81e29aba01ece065fc62cce9a47130becffe71506fb58d4b283bc38547857f65`
  - `spk_geometry_resample_df.spv` 21732 B，sha256 `675a0f990bbddca716f4a33edd5d04d5e580aa64900dd583f95ca22b96b9eb0d`
- 最终 `run.sh` exit 0（`preset_test` 44 过 0 败，`v0550` ALL OK）。中途有一次停在 `localAdjust.test.mjs` 的 Windows `UNKNOWN copyfile`，非断言失败，重跑即过。
- 最终 arm64 编译 BUILD SUCCESSFUL，`CompileArkTS` 为 UP-TO-DATE（`.ets` 自上一次实际编译、0 ERROR 以来无变化）。
- `planGateCrop()`（批量侧新增）未与 `prepareBorderFrame()` 统一：后者带 `cropFormat/cropPair/uncroppedPrepared` 状态迁移，且 16bit「已合片门」容差 0.01 对 0.05，直接替换会改行为，无真机不敢动。两份实现并存。

## 设备验证

- 模拟器 5555：已装的包签名与本次构建不一致，覆盖安装被拒；卸载会清掉项目数据，未动。
- 模拟器 5557：装包后走了首启、跳过引导、「用示例照片试试」、进编辑器，进程全程存活（经过改过的 `S1Home.createFrom()` 和 M 的异步解包）。默认态下重置钮 `enabled=false`，符合预期。验证后已卸载。

### 真机待补

1. 重置后画面回到无胶片、无边框、不裁切，且撤销能回去。
2. 重置后 C/M/Y 中性滤镜读数回到引擎表值。
3. 对比视图左右取景一致（8bit 加边框、135 半格、16bit 加边框各一次）。
4. E/F 的调色回写、H 的偏心裁切翻转、I 的套配方换画幅。
5. 老 `history.json` 读入。

日志锚点：`[reset] to default …`、`[geo] compare base rebuilt key=p…`。

## 待决定

1. **J 入口**：`resetChip()`、`hslDeck()`、`lggDeck()` 无调用方，分组级调色重置目前无入口；`design/16`、`design/18` 没说是取消了还是漏接了。接回要动 deck 布局；删掉可让 hex 计数 77 → 76。
2. **G**：是否加密曲线采样（需改 native + `--rebuild-engine`）。
3. **D**：是否暴露 `overscanGeometry` 让带边框的对比完全对齐（需改 native）。
4. `closeCurrent()` 没清 `committedLatitudeCurve`；新会话必经 `syncParams()` 重写它，目前看不出问题，未验证。
5. `doc/` 版本行、FR 对照表、`design/` 差异说明未写；B 的文案和按钮置灰属 UI 变更，收口时要补。

## 改动文件

- 新增：`app/entry/src/main/ets/model/editorDefaults.ets`、`engine-ohos/tests/arkts/resetDefault.test.mjs`
- 修改：`viewmodels/EditorVM.ets`、`pages/S2Editor.ets`、`pages/S1Home.ets`（import 三项替换；`createFrom()` 四个字段改读 `defaults.*`；三处 `findFilm(NONE_FILM_ID)` 未动）、`model/geometryParams.ets`、`model/frameParams.ets`、`model/editorGuide.ets`、`engine-ohos/tests/arkts/run.sh`（末尾追加 6 行）、`engine-ohos/tests/arkts/frameParams.test.mjs`（第 96 行）
- `app/AppScope/app.json5` 未触碰，无 git 提交。临时文件在 `qa_tmp/reset-default-tmp/`，可整目录删除。
