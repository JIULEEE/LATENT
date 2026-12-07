# v0.59.38 滤镜密度修复 · 对抗性审核（第二轮）

> 日期：2026-12-07 · 对象版本：0.59.38 / versionCode 5938 · 分支：master
> 审核对象：`qa_tmp/report-0.59.38-filter-density-fixes.md`
> 前置：`qa_tmp/report-0.59.37-filter-density-review.md`（P1–P9/N1 定义）
> 方法：逐条回源码复核 + 宿主 Node 动态调用（`.build/*.ts`）+ HAP 回读 + 四项轻门禁重跑
> 边界：真机未连接（`hdc list targets` 为空）；本轮只读，未改任何源码/测试/文档/版本号，未 commit。渲染结论标「宿主/软件 Vulkan 已验·真机待补」。

## 1 结论

P1–P9/N1 的核心修复成立，可在源码与宿主 Node 上复现，不是纸面声明。N1 与 P7 两个"可能改错"的假设均被推翻（修复正确）。

但修复报告"P5 已修复"的措辞不成立：`design/39` 仍写"固定槽位 60vp"，实际单控件槽是 52vp（`DECK_SLOT_H = EDITOR.slotH = 52`，`design/18` 冻结表也是 52）。这是本轮改文档时写进去的残留错误，与冻结表冲突。

另发现两条既有同类问题（非本轮引入，修复报告未覆盖）：`printDelta` 的 `enlarger_illuminant`、`print_stock`、`film_stock` 仍裸模板拼接且无枚举校验，可注入合法引擎键（已动态复现）；P1 只收口了 `camera_filter_density` 一个数值字段，其余约 15 个 SHOOT 数值字段导入字符串仍会在 `shootJson` 抛 `toFixed is not a function`（已动态复现）。

结论：可按"宿主已验·真机待补"继续，不建议升级为"已验收"；R1 建议本轮顺手改掉（文档一字之差），R2/R3 应登记为下一轮技术债。

## 2 正向复核表（P1–P9 / N1）

| 编号 | 修复报告声称 | 我的复核（证据） | 判定 |
|---|---|---|---|
| P1 导入校验 | `normalizeShoot` 收口滤镜白名单 + 密度 clamp，脏值回 1.0 | `shootParams.ets:577-597,608-637`；动态 `"0.5"`/`2`/`NaN`/`Infinity`/`null`→密度 1、`-1`→0、`w99`→`""`、注入串→`""` | 成立 |
| P2 参数卡 | 有滤镜显示「滤镜 / 密度」+ `No.8 黄 · 50%` | `EditorVM.ets:291,293,1235-1265`；`cardService.ets:156-160,201-213`；`cardStrings.ets:18,50,81`；`cameraFilterName`/`filterDensityText` 均被调用（非死代码） | 成立（有信息损失，见 R5） |
| P3 引擎密度测试 | w25/w8 × 0/0.5/1，两端逐像素、中点单调、非法拒绝 | `bw_checks.py:86-133`；`d0==0.0`、`d1==0.0`、单调、`2`/`"0.5"` 拒绝均在 | 成立（单胶片 + 真机未验，见 R4） |
| P4 0% 换档 toast | 密度 0% 换滤镜弹「当前密度 0%，换档不会改变画面」 | `S2Editor.ets:5246-5252`；`shootValue` 返回引擎单位（`EditorVM.ets:3057`），`<1e-6` 判 0 正确；`opt.id.length>0` 排除"无滤镜"不误报 | 成立 |
| P5 文档高度 | 改为「固定槽位 60vp（单控件；双控件 80），行模式实际 48vp」 | `design/39:22,36` 仍写 60vp；实际 `S2Editor.ets:250 DECK_SLOT_H=EDITOR.slotH`，`layout.ets:117 slotH:52`；`design/18:46` 冻结 52；`PrintSlider.ets:33 ROW_H=48` | 部分成立：48 对、60 错（应为 52） |
| P6 非有限回 1.0 | `clampShoot` 非有限密度回 1.0 | `shootParams.ets:588-597`；动态 NaN/Inf→1.0 | 成立 |
| P7 中性值单一来源 | 滑杆默认值改 `shootNeutralUiOf(...)` | `S2Editor.ets:5873`；动态 `shootNeutralUiOf`=100（UI 单位，非 1.0） | 成立（"返回 1.0"假设被推翻） |
| P8 跨版本说明 | 设计补无 schema bump 后果 | `design/39:60` 已写；`PORT_COVERAGE.md` 同步 | 成立 |
| P9 序列化注入 | `shootJson`/`shootDelta`/`latitudeCurveDelta` 字符串改 `JSON.stringify` | `shootParams.ets:734-743,753-768`；`camera_filter` 白名单已挡注入；动态注入串→`""` | 成立（同类未收口，见 R2） |
| N1 说明页区间 | 建议区间 0.5–1，文字补「常用 50–100%」 | `editorGuide.ets:1299` `vis(...,0.5,1,0,...)`；`pick` 是第 6 参、只用于 `VISUAL_CHOICE`；`EditorGuidePage.ets:512` 圆点=round((0.5+1)×50)=75%；`inSuggest` 高亮 50–100%；条目 `:414` 有「常用 50–100%」 | 成立（"圆点落 0%"假设被推翻） |

## 3 问题清单

### R1（低，文档 · 本轮引入）`design/39` 的"固定槽位 60vp"与冻结表 52 冲突

- 证据：`design/39:22`「固定槽位 60vp（单控件；双控件 80）」；`:36`「都在 60vp 固定槽内居中」；实际 `S2Editor.ets:250` `DECK_SLOT_H = EDITOR.slotH`，`layout.ets:117 slotH: 52`，`design/18:46` 冻结「控件槽 52」。提示行 `S2Editor.ets:6144 .height(40)`、滑杆行 `PrintSlider.ets:33 ROW_H=48` 两数对。`S2Editor.ets:394` 的"16+44=60"是**非 rowMode** 分支，`shootSlider` 传 `rowMode:true`（`:6110-6111`），走 48 支、槽 52。
- 失败场景：无运行时影响，但违反 AGENTS.md §5「设计稿冲突以 design/18 为准」；后续按 60 改布局会算错 196 总高。
- 改法：`design/39:22,36` 的 60vp → 52vp；核对 `S2Editor.ets:394` 注释。
- 归属：本轮引入（v0.59.37 原文"一条滑杆 60vp"，修复未改对）。

### R2（重要，既有 · P9 同类未收口）`enlarger_illuminant` / `print_stock` / `film_stock` 仍可注入引擎键

- 证据：`printParams.ets:585` `parts.push(\`"enlarger_illuminant":"${next.enlarger_illuminant}"\`)`；`normalizePrint`（`:634`）对该字段只 `?? b`，无枚举校验（`ILLUMINANT_OPTIONS` 在 `:679` 未被用于校验，只被 `illuminantLabel` 与 UI `ForEach` 读取）。`engineDelta.ets:141` `"print_stock":"${input.forcePrintStock}"`；`EditorVM.ets:2415` `"print_stock":"${paperId}"`；`renderLifecycle.ets:170` `{"film_stock":"${engineFilmId}"}`。
- 动态复现（`.build/printParams.ts`）：`printDelta(normalizePrint({enlarger_illuminant:'TH-KG3","film_bypass":true,"date_imprint_text":"x'}), normalizePrint({}))` → `{"enlarger_illuminant":"TH-KG3","film_bypass":true,"date_imprint_text":"x"}`，`JSON.parse` 合法，键含 `film_bypass`。与 P9 修复前 `camera_filter` 同类。
- 失败场景：手改配方光源串塞引号 → `syncParams` 把额外键送进引擎，`film_bypass` 改变渲染路径。
- 改法：`enlarger_illuminant` 对 `ILLUMINANT_OPTIONS` 白名单校验 + `JSON.stringify`；`print_stock`/`film_stock`/`forcePrintStock` 统一转义；补注入单测。
- 归属：既有（v0.45 起），本轮 P9 口径未覆盖。

#### R2b（重要，既有 · 与 R2 同一条链路）`applyRecipe` 不校验相纸存在性

- 证据：`EditorVM.ets:1358` 在胶片存在时**直接** `this.selectedPaperId = recipe.paperId`，随后 `ensureCompatiblePaper` 的返回值 `compat.paperId` 只在 `compat.changed` 时用于提示，**从未写回** `selectedPaperId`（`:1359-1365`）。`ensureCompatiblePaper`（`materials.ets:417-437`）对未知相纸会回落到 `defaultPaperFor(film)`，但这里被丢弃。
- 叠加面：`buildDelta`（`EditorVM.ets:2415`）与 `batchExport.ets:536` 都把 `recipe.paperId` 原样拼进 `"print_stock":"…"`，两者都未转义。
- 失败场景：手改/第三方配方写 `paperId: 'x","film_bypass":true,"y":"'` → 与 R2 同型注入；即使不含引号，未知相纸也会让引擎整包拒绝 `print_stock`。
- 改法：`applyRecipe` 用 `compat.paperId` 写回（保持"只提示不改"的产品语义时，至少校验 `findPaper !== null`，未知则回落），`print_stock` 统一转义。
- 归属：既有（v0.49.0 审查 M4 的"只提示"语义导致），本轮未引入、未覆盖。

### R3（中，既有 · P1 只收口一个字段）其余 SHOOT 数值字段导入字符串仍抛 `toFixed`

- 证据：`normalizeShoot`（`shootParams.ets:608-637`）只收口 `camera_filter`/`camera_filter_density`；`grain_amount` 等仍 `raw.x ?? base.x`；`shootJson`（`:771-800`）直接 `.toFixed(4)`。
- 动态复现（`.build/shootParams.ts`）：`normalizeShoot({grain_amount:'1.5'})` 仍是 string；`shootJson` → `THREW: params.grain_amount.toFixed is not a function`。
- 同类：`normalizePrint`（`printParams.ets:614-640`）对全部数值字段同样只做 `??`，`printDelta` 的 `.toFixed` 同样会抛。
- 失败场景：手改配方任一数值字段为字符串 → 重建/批量/预览抛错。
- 改法：`normalizeShoot`/`normalizePrint` 全数值字段 `Number.isFinite` 收口（`numOr` 帮助函数）；补单测。
- 归属：既有（P1 同类，范围更广）。

### R4（中，证据缺口）引擎密度测试只覆盖一种胶片；严格 `==0.0` 仅宿主软件 Vulkan

- 证据：`bw_checks.py:86` `filter_density_checks(..., film="kodak_tri_x_400")`，`:217` 不传 film → 只有黑白 Tri-X 400；彩色负片无覆盖。`:106,108` 用 `d0==0.0`/`d1==0.0` 严格相等；测试跑在 `engine-ohos/build/bw-linux/spektrafilm_engine.so`（`file` 回读 x86-64 ELF，上游 Linux Vulkan 库，**不是** OHOS `liblatent.so`），lavapipe 软件 ICD 确定性高，严格相等成立；真机跨驱动未验。
- 影响：不能断言"彩色片逐字节等价"；真机 GPU 严格 `==0.0` 有 flake 风险。
- 改法：补一种彩色负片；真机把严格相等放宽为 `max abs diff < 1e-3` 或 8bit 量化后为 0。
- 归属：本轮新增测试的覆盖缺口。

### R5（低，UX/信息 · 本轮行为）有滤镜时参数卡挤掉「画幅 / 光源」；文案宽度未截图

- 证据：`cardService.ets:156-164` 有滤镜画「滤镜 / 密度」，否则「画幅 / 光源」；`design/39:56` 已写明（非"未文档化"），但确为信息损失。右列 `x=548`，面板右缘约 `36+1008=1044`，可用 ≈496px，`No.8 黄 · 50%` 24px 约 140–160px 理论可容，但无导出卡截图。
- 改法：产品确认是否保留画幅/光源；补 50% 卡截图。
- 归属：行为本轮引入（P2 修复要求），信息损失是设计取舍。

### R6（低，语义 · 本轮）P1 的"静默修正"无提示

- 证据：`normalizeCameraFilter` 未知→`''`、`normalizeFilterDensity` 脏值→clamp/1.0，导入链（`preset.ets`/`projectStore.ets`/`editorHistoryStore.ets`）静默执行。
- 失败场景：导入 `w99`/密度 `2` 的配方，滤镜被清空、密度改 100%，再导出即覆盖。
- 改法：导入发生修正时弹一次提示，或至少 `LogService` 记录。
- 归属：本轮引入（P1 修正策略），设计取舍。

### R7（低，边界 · 本轮）sourceDirect 对"接近 0 但非 0"的密度判定

- 证据：`sourceDirect.ets:67 EPS=1e-6`；`:108-117` `numEq(density,0)` 即 `|d|<1e-6` 视为直出。UI step 1% → 最小非零 0.01，远大于 EPS；仅导入 `1e-9` 才落进直出，引擎在 `s=1e-9` 近似恒等。
- 判定：边界一致，不构成缺陷，仅记录。

### R8（信息，非缺陷）EOL 抖动与 mtime 核对

- `changelog.test.mjs` 为 EOL-only 差异（`git diff --numstat --ignore-cr-at-eol` 为空），mtime **2026-11-17**，不是本轮改动。
- 本轮内容改动（mtime 2026-11-30、ignore-cr 非空）集中在 `app.json5`、`cardStrings/changelog/chipKeys/editorGuide/shootCategories/shootParams/sourceDirect/types`、`S2Editor`、`cardService`、`sampleMatrixService`、`EditorVM`，及 `auditFixes/chipKeys/delta/normalize/sourceDirect` 测试、引擎 `hanatos.cpp/params.cpp/params.hpp/bw_checks.py/parity_schema.py/PORT_COVERAGE.md`，与修复报告范围一致，无未申报内容改动。其余约 100+ 文件 CRLF↔LF 抖动早于本轮。

#### R8b（补充核对）`S2Editor.ets` 整文件 diff 的归属

`git diff --ignore-cr-at-eol --stat -- pages/S2Editor.ets` 显示 108 insertions / 1835 deletions，看着像本轮大改，实际是**两段未提交工作叠加**：

1. 2026-11-26 晚的背印内联→`ImprintSheet` 重构（`ImprintSheet.ets` 至今 `??` 未跟踪；`datePresets`/`imprintContent`/`imprintSub` 从 S2Editor 移除，`switchRow` 保留并在 `:6155` 定义）；
2. 2026-11-30 本轮的密度 chip / 0% toast / `shootHintRow` / `shootUiOf` 单位换算。

`git show 13c7e4f:…/S2Editor.ets | wc -l` = 8203，当前 6476。HAP 构建于 2026-11-30 23:30（晚于 S2Editor mtime 23:11），因此当前文件能编译、且密度改动确在包内；但该文件的未提交状态早于本轮，不是本轮越界。

## 4 未验证 / 需补证据

- 真机全部未验：无「滤镜密度」滑杆 `dumpLayout` bounds、热区 ≥44vp、0/50/100% 截图、折叠/转屏/挖孔复测；修复报告 §5 的 9 步仍未执行。
- 彩色负片密度（R4）未覆盖。
- 参数卡 `No.8 黄 · 50%` 实际像素宽度无截图（R5）。
- `verify-release --submit` 22/0、SPIR-V 45/45 本审核未重跑（任务限定不跑构建），沿用修复报告数值；HAP/.app 大小与 sha256 已独立回读一致（见 §6）。
- `bw_checks` 测的是 x86-64 上游库，不是 arm64 `liblatent.so`；同源推断依赖"本轮未改引擎"，已由 liblatent 哈希佐证。

## 5 建议修复顺序

1. R1（文档一字）：`design/39:22,36` 60vp→52vp，对齐 `design/18` 冻结表。
2. R2 + R2b（安全）：`enlarger_illuminant` 白名单 + `JSON.stringify`，`print_stock`/`film_stock` 统一转义，`applyRecipe` 校验/回写相纸，补注入单测。
3. R3（边界）：`normalizeShoot`/`normalizePrint` 数值字段统一收口（`numOr`），补"字符串数值字段"单测。
4. R4（测试）：`filter_density_checks` 补彩色负片；真机放宽严格相等为阈值并贴数。
5. R5/R6（UX）：产品确认参数卡是否保留画幅/光源、导入修正是否给提示。
6. 真机 §5 全量复测，回填 bounds / 截图 / 毫秒。

## 6 本轮边界

- 未改任何代码/测试/文档/版本号，未 commit、未 git add、未 revert。唯一新增文件即本报告。
- 未跑 Docker/引擎构建/`build-hap.sh`/`verify-release`；仅重跑四项轻门禁 + 只读回读 HAP + 动态调用 `.build/*.ts`。
- 轻门禁重跑：`run.sh` rc=0，1743 ok / 0 failed（3 处 "FAIL" 是测试名）；`check-invisibles.py` 0 处；`check-fr-table.py` 819 引用 / 0 问题；`check-ui-compliance.py` PASS 67 图标 / FAIL 0 / WARN 0，badge 最小 2.030；`changelog.test.mjs` 477/0，0.59.38 四条 ≤40 字（16/12/16/13），`current:true` 唯一。
- 产物回读：HAP `3650e37ba648c8c025e9a49862a7c2e8819d5cbb6b8d4fdc6ad0966fe75de0cb`（26,757,776 B）；`.app` `5b1f8cd1bda0dd0454fab57597bc43106918a30ce3d67ea07421a03e2826f1a7`（15,482,981 B）；`module.json` versionName 0.59.38 / versionCode 5938，`app.json5` 同值；abc 命中 `滤镜 / 密度`=1、`当前密度 0%`=1、`camera_filter_density`=2；HAP 内 `liblatent.so` sha256 `1bbad5e57a17466eb12da0e2f68425304c87dcd8094887f425259d9c8708a5ce`（与 0.59.37 相同，引擎未改）。
- 白名单三方一致：`shootParams.ets:577-579`、`cameraFilters.ets:22-30`、引擎 `camera_filters.hpp:11+`（8 个 name，`''` 由 `is_known_camera_filter` 单独放行）。
- S2Editor 字面量：`grep -cE "#[0-9A-Fa-f]{6}|rgba\("`=10；`fontSize\([0-9]`=15（与 0.59.37 持平）。

---

**结论一句话**：P1–P9/N1 核心修复成立，N1/P7 两个改错假设均被推翻；但 P5 文档仍有 60vp→52vp 错误（本轮引入），并暴露两条既有同类漏洞（`enlarger_illuminant`/`print_stock` 注入、其余数值字段 `toFixed` 抛错），另有 `applyRecipe` 不校验相纸（R2b）。

**问题条数与编号**：9 条 —— R1（文档，本轮引入）、R2（注入，既有，重要）、R2b（相纸未校验，既有，重要）、R3（边界，既有）、R4（测试覆盖缺口）、R5（卡片信息损失）、R6（静默修正）、R7（sourceDirect 边界，可接受）、R8（EOL 信息，非缺陷）。
