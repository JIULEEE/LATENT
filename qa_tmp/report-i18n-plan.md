# report-i18n-plan · 英文多语言改造规划（只读）

- 日期：2026-11-08
- 角色：C1-e 只读规划子代理
- 交付：`design/17-英文多语言方案.md`（496 行）+ 本报告
- 约束遵守：**未修改任何源码 / 资源 / 构建产物**，仅新建 2 个文档。

## 现象

App 全中文硬编码：`app/entry/src/main/ets/**/*.ets` 中文字面量 2086 条（唯一 1467 条），55 个文件；
`app/entry/src/main/resources/base/element/string.json` 只有 5 条系统占位文案，`resources/en_US/` 不存在，
全仓 `$r('app.string.…')` 与 `getStringSync` 各 0 处 —— 等于 i18n 从零起步。

## 调查结论（摘要）

1. **规模**：2086 条 / 唯一 1467 条 / 55 文件；`model/` 1015（702 唯一，主要是数据表），`pages/` 775，`components/` 122，`services/` 91，`viewmodels/` 83。Top1 是 `model/editorGuide.ets`（596 条），Top2 `pages/S2Editor.ets`（285 条）。
2. **机制**：建议 **base=英文 + `zh_CN`=中文**（非中文 locale 兜底英文，与 `model/cardStrings.ets:5` 口径一致）。UI 直出用 `$r`，拼接 / `Error` / toast / 持久化默认值必须 `getStringSync`。
3. **数据表**：`editorGuide` 走「加 `id` + 同序 `guide.en.ets`」，市场走「JSON 加 `en` + 新字段 `groupKey` 后重新生成」，材料/片门/规格/错误加 `*En` 字段，chip 类走 `model/i18n/labels.en.ets` 旁路表。
4. **最大坑**：中文串同时是状态键（`deckChip`、`findGuideEntry`、`shootCategoryOfChip`、`lggGroupOfLabel`、`group.indexOf('黑白')`）—— 只能翻显示层。
5. **门禁**：新增 `engine-ohos/scripts/check-i18n.py`（C1–C11：键集相等 / base 无 CJK / 数据表 id 对齐 / 漏翻基线只许降），接进 `verify-release.sh:279` 之后。

## 改法（批次）

B0 基础设施 2d → B1 叶子页面 3d → B2 数据表 4d → B3 S2Editor/EditorVM 4d → B4 门禁文档 2d。

## 验收数值口径

`uitest dumpLayout` 读 chip `bounds.width` ≤ 屏宽−32vp；`S6Settings` 行高 英文 56 / 中文 48；`DECK_TOTAL` 高度恒 196vp；同页中/英截图像素差非零；`hilog -T I18N` 出现 `[I18N] lang=en-US`。

---

## 结论数字（末 8 行）

1. 中文字面量总数：**2086 条**（唯一 1467 条）
2. 涉及文件数：**55 个 .ets**（86 个中 31 个无中文）
3. 建议批次数：**5 批**（B0 基础设施 / B1 叶子页面 / B2 数据表 / B3 S2Editor+EditorVM / B4 门禁文档）
4. 预计总工作量：**15 人日**（含翻译审校 3 人日）
5. 风险一：中文串即状态键，翻译显示层会断链（`S2Editor.ets:788/2235`、`editorGuide.ets:1016`、`S7Market.ets:672`）
6. 风险二：英文变长导致 chip 溢出 / 截断（`PILL_H=28`、`catChip` 8 项已占 330/345vp）
7. 风险三：700+ 键 + 670 条数据表翻译遗漏，静默回落中文（需 check-i18n.py 强制键集相等）
8. 备注：以上为只读规划，未改动任何源码或资源文件
