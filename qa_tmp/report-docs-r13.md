# report-docs-r13 — 文档回填（v0.33.0 质量批次）

日期：2026-11-06 · 范围：`doc/**` 只读改四份文档 + 本报告 · 未编译、未构建、未触碰 `app/**` / `engine-ohos/**` / `design/**`。

## §1 抽取事实（从 `qa_tmp/` 报告 + 代码回读）

**可读报告 8 份**：`report-card-help.md`、`report-market-detail-gap.md`、`report-r9-stress.md`、`report-r10-glass.md`、`report-guide-audit.md`、`report-guide-layout.md`、`report-guide-polish.md`、`report-r11-interrupt.md`。

**缺失报告 3 份（从未落盘）**：`report-home-topbar.md`、`report-haptic-motion.md`、`report-engineering.md`。这三项的事实由代码与 `modules.abc` 回读取得，不是报告证据——已在 FR 表备注第 6 条与本文 §6 记明。

| 能力 | 硬事实 | 证据 |
|---|---|---|
| 顶栏图标 | `#EDEDEF` 对 `#0B0B0C` = 16.83:1（纯白 19.67 未采用）；`modules.abc` 里 `#EDEDEF`×1 | `report-card-help.md§1` |
| 顶栏根因 | AppStorage 两套键：读 `hasImmersive` 6 处 / 读 `materialTypes` 8 处；`EntryAbility.ets:72-73` 改为两键同写 | `grep -rn "AppStorage.get.*hasImmersive"` |
| 材料卡「!」 | 16vp 圆 + 12vp 字形、热区 24×24、`position` 绝对定位不改卡宽、300ms `mat:` 节流、文案全查 `marketData`（组件内 `findMarket` 15 处、字面量 0） | `report-card-help.md§3/§4` |
| 市场详情间距 | `COMPARE_GAP = SPACE.s` = **8vp**（任务书写 10vp）；像素 左 `[54,616.5]` / 间距 27px / 右 `[643.5,1206]`；病根 `previewAspect()` 用片门比例 0.6702 装 0.923 画布 | `report-market-detail-gap.md` |
| 转场/弹簧 | `springCurve(0,1,228,30)`、`PAGE_MS 220/250/300`、删位移；`EdgeEffect.Spring` 25 处 / 13 文件 | `motion.ets`、`pageMotionMath.ets`、`motion.test.mjs` |
| 玻璃统一 | 15 页 = 13 真 + 1 自绘（`SettingsPage` 已改）+ 1 无底色（`S2Editor` 补兜底）；`EdgeFade` `EDGE_FADE_H=14`、6 接入点、`modules.abc` ×7 | `report-r10-glass.md` |
| 压测 | `OVERALL PASS 4/4 pass, 0 skip`（64s）；45MP 地板 **1536.75 MiB** ⇒ `≤1.5 GiB` 结构性不可达 | `report-r9-stress.md` |
| 说明页 | 50 → **57 条**（15/2/13/22/3/2）；改 4 处事实错误 + 3 处过期 + 3 条改名；`guideEntryCount()` 现算 | `report-guide-audit.md` |
| 渲染中断 | `DEBOUNCE_MS 180` / `RETRY_CAP 3` / `8000ms` 去重 / `64 MiB` 预算；`renderLifecycle.test.mjs` PASS 29/29 | `report-r11-interrupt.md` |

**触感不存在**：`grep -rn "haptic\|Haptic\|vibrat\|触感" app/` **0 命中**，无 `@ohos.vibrator` import。任务书把它列为已落地项，实测无代码。

## §2 FR 新增（`doc/05-开发文档/45-FR实现对照表.md`）

新增段 `## v0.33.0 追加（FR-91 ~ FR-99，2026-11-06）`，**9 行 / FR-91–FR-99 连续**（`:240-254`，文件 239 → 263 行）：

| FR | 内容 | 状态 |
|---|---|---|
| FR-91 | 首页顶栏 `[多选][＋]` 与白色图标（含 AppStorage 单复数键根因） | 🟡 |
| FR-92 | 材料卡「!」+ `MaterialDetailSheet`（文案复用 `marketData`） | 🟡 |
| FR-93 | 市场详情分屏 8vp 真间距 + 边框 `Contain` | 🟡 |
| FR-94 | 滚动 `EdgeEffect.Spring` + 转场 220/250/300ms 弹簧曲线 | 🟡 |
| FR-95 | 全应用真玻璃统一（`SettingsPage` 去自绘）+ `EdgeFade` 软边 | 🟡 |
| FR-96 | 引擎压测四脚本（45MP 1.5 GiB 不可达） | 🟡 |
| FR-97 | 说明页 57 条（图标与事实校订） | 🟡 |
| FR-98 | 渲染中断（epoch/单飞/防抖 180/重试 3/内存告警） | 🟡 |
| FR-99 | 系统触感六类 | **⬜ 未开始** |

**与任务书的三处偏差（故意的）**：
1. 任务书说「当前到 FR-95，从 FR-96 起」，实际表内最大是 **FR-90**（`grep -rn "FR-9[1-9]" --include=*.md` 无命中），故从 **FR-91** 起排，避免空洞造成编号不连续。
2. 任务书写「市场详情间距 10vp」，代码是 `COMPARE_GAP = SPACE.s` = **8vp**（对齐 `SPACE` 标度 4/8/12/16），文档按代码写。
3. 触感单列 FR-99 标 ⬜ 而不是并入 FR-94，理由：它没有一行代码，混进「已实现」的行里就是造假。

状态列没有一行 ✅：本轮八项全部只有构建/宿主证据，真机未装。表尾加了 6 条「边界」说明，第 6 条明写三份缺失报告。

## §3 `doc/00-项目总览与路线图.md`

- `:3` 版本行 `v0.32.0` → **`v0.33.0（2026-11-06）`**，段末补一句本轮定性（自检修复批次、八项、真机未验、§15.34 有 27 条待验）。
- 版本线新增 `:29` 一行为 **v0.33.0**，六条要点一句一条：① 顶栏图标与键名根因；② 材料卡「!」+ 详情；③ 市场详情 8vp + `Contain`；④ 转场分档去位移 + 25 处弹簧（并明写触感未实现、FR-99 ⬜）；⑤ 15 页玻璃统一 + `EdgeFade` 6 接入点；⑥ 压测四脚本 / 说明页 57 条 / 渲染中断九场景。
- 「当前交付包」段（`:31`）改为 `LATENT-v0.33.0-arm64-sign.hap` **27,165,618 B**（未签 27,046,506 B、x86_64 27,171,777 B），v0.32.0 的三个包体降级为「上一版」保留。
- **「最近变更」小节在 doc00 里不存在**（全文无此标题），变更记录本来就由版本线 blockquote 承担，所以六条要点写进了 v0.33.0 版本行——这是与任务书措辞的唯一结构性偏差。

## §4 `doc/05-开发文档/11-真机测试清单.md`

新增 `## §15.34 v0.33.0 自检修复批次（27 条）`（`:644-696`，+53 行），每条「怎么操作 + 期望现象 + `设备离线未执行`」：顶栏与玻璃 5 条、EdgeFade 3 条、材料卡与详情 5 条、市场详情分屏 3 条、转场与滚动 4 条（含触感 1 条，期望是「无振动」以确认缺口）、说明页 3 条、渲染中断 4 条。

开头加了两条**替代声明**：本节 14 条取代 §15.33 第 24 条（「1vp 发丝线」已作废），本节 21 条取代 §15.33 第 26 条（「41 条」已作废）。旧节未改（历史记录）。

## §5 `doc/05-开发文档/42-离线回归与发货检查.md`

- `§2.5` 前端纯函数单测：43 条 → **14 套件 / 130+ 条**，加表说明 `motion.test.mjs` 与 `renderLifecycle.test.mjs`（六个纯函数逐个列名），并写「为什么必须进必跑」。
- `§3 还缺什么` 的划线条同步更新（点明 `renderLifecycle.ets` 写成无 `@kit` 纯函数就是为了让中断逻辑能离线测）。
- 新增 **§2.14 引擎压测**：命令、`OVERALL PASS 4/4 pass, 0 skip`、四组脚本表、两条判读规则（`SKIP` 不等于通过；`--strict` 的 1 LSB 差是预期的）、45MP 否定结论。
- 新增 **§2.15 渲染中断的现场判据**：三条真机判据与 `hilog` 观测项。
- 新增 **§2.16 发布前必跑（总表）**：12 行「命令 → 预期输出原样匹配」，第 5/6 项即 `run.sh` 与 `stress/run_all.sh`。
- `建议流程` 行从四步扩到六步（`build-engine` → `build-hap` → `verify-release` → `run.sh` → `stress/run_all.sh` → 打包），指向 §2.14/§2.15/§2.16。

## §6 未做 / 未验

1. **三份报告缺失**（`report-home-topbar.md`、`report-haptic-motion.md`、`report-engineering.md`）——没有补写：文档子代理不该替实现子代理造报告；相应事实已标来源为代码/`modules.abc`。
2. **触感（FR-99）无实现**，文档只记 ⬜，未提任何「已实现」措辞。
3. **零 ✅ 行**：没有一行真机验过，不给 ✅。
4. **条数一致性已修**：doc00 初稿写「25 条」，定稿是 27 条，已回填为「27 条」（`grep -c "27 条"` = 2）。
5. **未跑构建/未跑 `hvigor`/未跑 `run.sh` 全量**（限制所限）：门禁只跑了 `check-fr-table.py`（95 引用 0 问题）、`check-invisibles.py`（exit 0）、`check-rawrefs.py`（用法确认，需 HAP 参数故未执行）。
6. **`11-真机测试清单.md` 标题仍是「（v0.3.0）」**，本轮没动——不是本轮范围，但迟早要改。
7. 旧节 §15.33 的过时数字（41 条、1vp 发丝线）原地保留，只在新节写了替代声明。

---
摘要（末 10 行）
1. 新增 FR-91–FR-99 共 9 行，编号连续；`check-fr-table.py` 95 引用 0 问题，`check-invisibles.py` exit 0。
2. FR 起点是 91 不是 96：表内实际最大编号是 FR-90，任务书信息过时。
3. 市场详情间距按代码写 8vp（非 10vp）。
4. 系统触感六类**无代码**（全仓 0 命中），单列 FR-99 标 ⬜。
5. doc00 版本行与交付包更新到 v0.33.0（27,165,618 B），版本线新增六条要点一行。
6. doc00 无「最近变更」小节，六条要点写进了 v0.33.0 版本行。
7. doc11 新增 §15.34 共 27 条可执行真机项（含九种渲染中断拆分与触感缺口条）。
8. doc42 新增 §2.14 压测 / §2.15 中断判据 / §2.16 发布前必跑总表（12 行），§2.5 补两个套件。
9. doc00 与 §15.34 的条数已统一为 27 条（初稿 25 条的错误已回填）。
10. 三份缺失报告未补写；本轮零 ✅、未构建、未达真机。
