# v0.59.37 滤镜密度 · 对抗性审核

> 日期：2026-11-30 · 版本：0.59.37 / versionCode 5937 · 分支：master
> 对象：A 案（Wratten 镜头滤镜 0–100% 密度），实现报告 `qa_tmp/report-0.59.37-filter-density.md`
> 方法：源码逐段核对 + 宿主 Node 动态调用 + 上一轮门禁/产物结果复核
> 边界：未接真机（`hdc list targets` 为空）；本轮不改代码、不提交，只新增本报告
>
> **P1–P9/N1 已全部修复，见 `qa_tmp/report-0.59.38-filter-density-fixes.md`。**

## 1 结论

A 案的核心物理路径和接线成立，不是“只有一个滑杆”的空壳。
但按“可验收”标准还差三件事：导入侧没有类型/范围校验（P1）、导出参数卡缺密度（P2）、
引擎级没有 0/0.5/1 的密度测试（P3）。

建议状态仍为“宿主已验·真机待补”，不要升级为“已验收”。P1 不一定会被日常 UI 触发，
但会破坏导入边界；P2 会让导出的配方凭证丢失本轮新增参数；P3 让“逐字节等价”
只有代码阅读支撑。

## 2 我尝试推翻但成立的（正向）

| 检查 | 证据 | 结论 |
|---|---|---|
| 引擎 s=1 走原表 | `engine-ohos/upstream/engine/src/core/hanatos.cpp:178-191`；diff 中 s>=1 分支直接用 `f.t[i]`，不做 pow | 默认路径逐字节等价（源码级） |
| 引擎 s=0 光学恒等 | 同上：`t=1`，`num=den`，`factor=1`，`out *= 1` | 恒等成立（源码级） |
| 绿层归一 | `factor = num/den`，权重是 `out[3*i+1] * light[i]` | 绿层总曝光不变；红/蓝按各自 t 变 |
| schema/范围/层/非 live | `params.cpp:212` kFields 行；`params.cpp:486-540` `validate_delta`；`is_live` 不含密度；`delta_touches_shoot` 按 SHOOT 层 | 越界整包拒绝；密度改动触发负片重建 |
| LUT 缓存失效 | `setup_cache.cpp:29-34` 的 `tc_lut_key` 含 `digest(sensitivity)`；`pipeline.cpp:209-220` 用带密度的 sensitivity | 不会复用旧 LUT |
| Windows/OHOS 未移植守卫 | `windows_unported.hpp:97-102` 只查五个键；`json.cpp:11-14` 缺失键返回静态 null，`as_bool` 取 fallback false | 密度 delta 不会被误判为未移植 |
| 编辑器全量/增量 | `engineDelta.ets:102` 的 `shootJson(normalizeShoot(...))`；`EditorVM.ets:3325` 的 `shootDelta` | 两条路径都带密度 |
| 批量/配方预览 | `batchExport.ets:563`；`presetPreviewService.ets:344` | 都走 `normalizeShoot`，带密度 |
| 样张矩阵/诊断 | `sampleMatrixService.ets:319`、`diagnosticsRunner.ets:166` 固定 1.0 | 有意为之，不是漏接 |
| 旧数据补 1.0 | `shootParams.ets:586`；`preset.ets:340`、`projectStore.ets:556`、`editorHistoryStore.ets:309` | 缺字段回 1.0；无效值见 P1 |
| 直出判定 | `sourceDirect.ets:117` | 滤镜 + 密度 0 视为中性；0.5/1.0 不走直出 |
| 重建判定 | `EditorVM.ets:4368` 的 `sameShoot` 含密度；`currentSignature` 不含 shoot 但 `canSkipRebuild` 单独比较 | 只改密度不会被跳过 |
| UI 入口/提示/说明 | `S2Editor.ets:5862-5871`、`:6130`；`chipKeys.ets:67`；`shootCategories.ets:41`；`editorGuide.ets:415,1299` | chip 可达、两级提示、说明页有条目 |
| 色值/对比度 | `S2Editor.ets` 字面量 10 -> 10；提示行 `DARK.textSecondary` 在四皮肤三底上 6.11–7.68:1 | 未新增字面量；对比度达标 |
| 包内证据 | HAP `ets/modules.abc` 命中“滤镜密度”1 次、“需要选择胶片”3 次、“先选一档 Wratten 滤镜”1 次、`camera_filter_density` 2 次；`liblatent.so` 命中 `camera_filter_density` 1 次、`camera.filter_density` 2 次 | 不是只改源码 |
| 上一轮门禁 | ArkTS 1726 ok / 0 failed；`verify-release --submit` PASS 22/0；check-invisibles 0；FR 815/0；UI 合规 67/0/0，badge 2.030；SPIR-V 45/45 | 引用上一轮报告 §4，本轮未重跑完整构建 |

产物（上一轮报告 §4.1）：HAP 26,759,060 B
`aae5eaff9252654ae9152a83ca3e19824dfd8d7e34335f3489b32d6a5815832c`；
`.app` 15,481,821 B
`9db4fd056a49d23a7cc1be8d0326a4c54c9afb2ffad2fd0e9f7384a93f18560c`；
HAP 内 `liblatent.so` 1,332,576 B
`1bbad5e57a17466eb12da0e2f68425304c87dcd8094887f425259d9c8708a5ce`。

## 3 问题清单

### P1（重要，本轮新增）导入侧 `camera_filter_density` 没有类型/范围校验

**证据**

- `normalizeShoot` 只做 `raw.camera_filter_density ?? base.camera_filter_density`：
  `app/entry/src/main/ets/model/shootParams.ets:586`。
- 导入/工程/历史都走它：
  `app/entry/src/main/ets/model/preset.ets:340`、
  `app/entry/src/main/ets/services/projectStore.ets:556`、
  `app/entry/src/main/ets/viewmodels/editorHistoryStore.ets:309`、
  `app/entry/src/main/ets/viewmodels/EditorVM.ets:1391`。
- 序列化直接 `.toFixed(4)`：`app/entry/src/main/ets/model/shootParams.ets:743`。
- 引擎 `validate_delta` 对 0…1 之外整包拒绝：
  `engine-ohos/upstream/engine/src/core/params.cpp:486-540`；kFields 行在
  `engine-ohos/upstream/engine/src/core/params.cpp:212`。

**动态结果（宿主 Node，`.build/shootParams.ts`）**

| 输入 | normalize 后 | shootJson |
|---|---|---|
| `"0.5"` | `"0.5"`（string） | 抛 `TypeError: params.camera_filter_density.toFixed is not a function` |
| `2` | `2` | `"camera_filter_density":2.0000`，引擎整包拒绝 |
| `NaN` | `NaN` | `"camera_filter_density":NaN`（非法 JSON） |
| `Infinity` | `Infinity` | `"camera_filter_density":Infinity`（非法 JSON） |

**失败场景**

用户导入一个手改/旧版/第三方配方，密度写成字符串 `"0.5"` 或数值 `2`。
`applyPlan` 后第一次 `syncParams` / 导出 / 批量就会抛错，或引擎拒绝整份 SHOOT delta，
连带同一份里的滤镜、画幅等都不生效。UI 滑杆不会产生这些值，所以这是导入边界，
不是日常拖动；但导入边界正是最容易被外部数据击穿的地方。

**建议**

在 `normalizeShoot` 统一收口：`typeof number && Number.isFinite`，clamp 0…1；
非有限值回中性 1.0（与旧配方缺键一致）；补 `"0.5"` / 2 / NaN / Infinity / null 的单测。
若产品选择“拒绝导入”，也要在导入时给明确错误，不能等到渲染抛 TypeError。

### P2（中，本轮新增密度缺失；裸 id 为 v0.52 遗留）导出参数卡缺密度，且滤镜格显示裸 id

**证据**

- `snapshotRecipe()` 只写 `cameraFilter: shoot.camera_filter`，没有密度：
  `app/entry/src/main/ets/viewmodels/EditorVM.ets:1249`；`RecipeSnapshot` 也没有该字段：
  `EditorVM.ets:278-305`。
- 卡片绘制：`snapshot.cameraFilter.length > 0 ? snapshot.cameraFilter : format · enlarger`：
  `app/entry/src/main/ets/services/cardService.ets:156-157`；标签是“画幅 / 光源”：
  `app/entry/src/main/ets/model/cardStrings.ets:16`。
- 注释仍写“当前版本没有机内滤镜 UI”：`EditorVM.ets:290`，已过期。

**后果**

W8 100% 与 W8 50% 导出的参数卡完全相同；卡片显示 `w8` 而不是 `No.8 黄`，
并且选了滤镜时“画幅 / 光源”被挤掉。参数卡是 FR-11 的配方凭证，
这等于把本轮新增的渲染参数从导出物里抹掉。

**建议**

给 `RecipeSnapshot` 加 `cameraFilterDensity`（可选加 `cameraFilterLabel`），
卡片格显示 `No.8 黄 · 50%`，或单独一行；同步更新 `design/39` 与过期注释。
如果决定不显示，必须在设计说明里写“参数卡刻意不记录密度”，不能静默丢失。

### P3（中，证据缺口）引擎级没有 0/0.5/1 的密度测试

**证据**

- `bw_checks.py` 只测了 `camera_filter: w25/w47` 和未知滤镜拒绝：
  `engine-ohos/upstream/engine/tests/bw_checks.py:119-153`；全文件没有
  `camera_filter_density`。
- `parity_schema.py:329` 只校验 schema 行；`parity_session.py:80` 只带
  `camera_filter: w8`；ArkTS 单测只测序列化/归一化。
- `PORT_COVERAGE.md:70` 写“default 1 renders bit-identically”，
  `design/39-v0.59.37-滤镜密度.md:19` 写“逐字节等价”，
  但实现报告 §4.2 承认 A/B 未在宿主执行。

**判断**

代码阅读上 s=1 确实走原表、不做 pow（`hanatos.cpp` diff），s=0 时 `t=1`、
`num=den`、`factor=1` 也是恒等；但“绿层归一”“硬零 floor”“缓存失效”
都没有数值证据。门禁全绿不等于物理正确。

**建议**

`build.sh dylib` 后用现成 `bw_checks.py`/`spk_ctypes` 加三档：w25（硬截止）与 w8（平滑）
各测 0/0.5/1；`density=0` 与 `camera_filter=""` 的像素差应为 0；`density=1`
与旧基线逐像素一致；0.5 落在两者之间且单调；再断言 `validate_delta` 拒绝 2.0/字符串、
`delta_needs_rebuild` 为 true。把数值写进报告，替换“逐字节等价”的裸声明。

### P4（中/低，UX）0% 时换滤镜仍然不可见

`cameraFilterRow` 换档保留密度（`app/entry/src/main/ets/pages/S2Editor.ets:5239-5261`）；
密度 0% 时换成 W25，引擎光学恒等，画面不变；UI 只有 0% 读数，没有提示。
用户很容易以为“换滤镜没生效”。

建议产品二选一：换档时把 0% 重置为 100%（最符合“换了一档滤镜”的预期），
或保留 0% 但在滑杆上方加一行“当前浓度 0%，改档不会改变画面”。
写进 `design/39` 并加一条 UI 测试/真机步骤。

### P5（低，文档/注释数值不准）

`design/39-v0.59.37-滤镜密度.md:20` 写“一条滑杆 60vp”，
`design/39:30/34` 写提示行 40vp“与滑杆同高”；实际 `PrintSlider` 行模式
`ROW_H = 48`（`app/entry/src/main/ets/components/PrintSlider.ets:33`），
提示行 40（`S2Editor.ets:6130`），`S2Editor.ets:6127` 的注释也说同高。
固定槽位保证照片不被顶动，但 `design/18` 要求冻结数值可追溯，这里的 60/同高是错的。
建议改成“槽位 60 / 滑杆 48 / 提示 40，居中不位移”，并用真机 `dumpLayout`
回填实际 bounds。

### P6（低）非有限值回退到 0%，不是中性 100%

`clampShoot` 对 `!Number.isFinite` 返回 `r.lo`（`shootParams.ets:465-472`），
密度就是 0%（关滤镜），而不是中性 1.0。滑杆正常不会给 NaN；
但导入/其它调用方一旦给 NaN，会静默把滤镜关掉。建议与 P1 一起改为
“非有限值回中性 1.0”，或至少在导入处拒绝。

### P7（低）中性值硬编码

`S2Editor.ets:5869` 写 `shootSlider('camera_filter_density', 100)`；
`shootNeutralUiOf` 已存在（`shootParams.ets:400`）。改成
`shootNeutralUiOf(this.shootSpecFor('camera_filter_density'))`，默认值以后只改一处。

### P8（低，兼容性）没有 schema bump 的后果

`PRESET_SCHEMA` 没变；旧版 App 读到含密度的新配方时会丢掉该字段并按 100% 渲染，
且不会提示。A 案是“加字段不改语义”的典型，项目也一直这么做；
如果配方只在本机/同版本流转，可以接受；如果要跨版本分享，
建议在配方 meta 里加版本提示或在下一次 schema bump 时处理。
至少写进设计说明，别让“无 schema bump”只被当成优点。

### P9（既有，非本轮引入）`camera_filter` 未转义，可注入合法引擎键

`shootJson` 用模板拼字符串：`"camera_filter":"${params.camera_filter}"`
（`shootParams.ets:741`；`shootDelta` 同，`:685`），`normalizeShoot` 也不校验滤镜 id
（`:584`）。动态构造：

```text
camera_filter = 'w8","film_bypass":true,"date_imprint_text":"x'
```

得到合法 JSON，解析后多出 `film_bypass: true` 和 `date_imprint_text: "x"`，
都是引擎认识的键；按 kFields 的类型/范围判断，`validate_delta` 没有理由拒绝。
恶意/手改配方可以借此改引擎参数（例如 `film_bypass`），不需要 UI 暴露。

这不是 A 引入的（v0.52 的 `camera_filter` 就有），但 A 正在改同一段序列化，
建议顺手收口：滤镜 id 先对 `CAMERA_FILTERS`/引擎白名单校验，
所有字符串用 `JSON.stringify`（或构造对象后 dump），补一条注入测试。
新增的密度是数值 + `.toFixed`，本身不是注入向量。

### N1（nit）说明页圆点在 50%，文字写“默认 100%”

`editorGuide.ets:1299` 的 `vis(..., 0, 1, 0, '0 – 100 %', '默认 100 %')`
让 `sliderFigure` 把建议区间中点画在 50%（`EditorGuidePage.ets:512-513`），
并且整条刻度都是建议色；文字却说默认 100%。圆点在组件语义里是“建议区间中点”
不是“默认值”，所以不是代码错误，但图里唯一的数字线索与文字相反。
建议把建议区间收窄（如 50–100%）或把 `suggest` 改成“全量程 · 默认 100%”，
避免误读。

## 4 未验证 / 需要补的证据

- 真机：`hdc list targets` 为空；没有 `uitest dumpLayout` 的滑杆/标题 bounds，
  没有 0/50/100% 截图，没有折叠/转屏/挖孔复测。实现报告 §5 的 6 步仍未执行。
- 宿主 A/B：没有 `build.sh dylib` 产物；s=1 逐字节等价目前只有源码 diff 支撑（P3）。
- 视觉：4 字 chip“滤镜密度”在 28vp 药丸里是否截断、9 颗 chip 横滑的发现性、
  40vp 提示行在窄屏是否省略号，均无截图。
- 物理假设：`kFilterDensityFloor = 1e-4` 低于表内最小正值 0.0008（w11），
  能保持“硬零波段不亮于最暗实测波段”的排序；但 50% 下 W25/W47 的可见漏光
  没有图像证据。真机至少补一张 W25 50% 与 W8 50% 的对比。
- 卡片：P2 是静态缺口，没有实际导出卡对比图；修复后应加一张 50% 卡的截图/像素检查。
- 构建路径：上一轮 `build-hap.sh` 末段 SIGPIPE 141，最终包由 `build-app-release.sh`
  产出并通过 `verify-release --submit`；这不影响本轮代码判断，但 canonical 构建路径
  的 SIGPIPE 应另开一轮修掉。

## 5 建议修复顺序

1. P1 + P6 + P9：`shootParams.ets` 统一校验/转义 + 单测（不碰 S2Editor）。
2. P3：引擎宿主测试（`bw_checks.py` 或 C++ 单测），补 0/0.5/1 数值。
3. P2：`EditorVM` + `cardService` 卡片补密度/人类可读滤镜名。
4. P4 + P5 + P7 + N1：UX 决策 + `S2Editor`/`design/39`/说明页，
   **S2Editor 单一持有者**。
5. 重跑五门禁、重打签名 HAP、更新 FR/设计/报告，再上真机 §5。

## 6 本轮边界

- 未改任何代码，未 commit；工作区原有未提交改动保持不动。
- 本报告只新增 `qa_tmp/report-0.59.37-filter-density-review.md`。
- 结论不是“A 案失败”，而是“核心路径成立，验收证据链还差 P1–P3”。
