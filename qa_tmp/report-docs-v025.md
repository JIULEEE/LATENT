# 文档回填 v0.25.0（转场动画 + 隐私合规）

> 文档子代理 · 2026-11-05 · 只改 `doc/`（未触 `app/` `engine-ohos/` `design/`）

## 新增
- `doc/05-开发文档/79-转场动画与隐私合规.md`（213 行，7 节 + §0 结论）：
  §1 全项目零 `NavPathStack`/`NavDestination`/`pageTransition`，`HdsTabs` 无 `animationDuration` 即 0ms 瞬切；§2 `MotionTokens.tab = 220`（**不复用 `MOTION.quick` 160ms** 的两条理由）+ `components/motion.ets` + 六页落点；§3 诚实边界（`HdsNavigation` 只是标题栏壳、首启四跳未做及原因）；§4 `@ohos.privacyStatement` 在 API 24 不存在的核实 + AGC `requestAppPrivacyConsent`（@since 5.0.2(14)）/`1006700003`/全 try-catch 降级；§5 键迁移；§6 **7 项待用户字段 + 占位 URL = 假入口**；§7 验收与 7 项未验证。

## 修改
- `doc/03-PRD-需求文档.md`：头 v0.7→v0.8；§14 加 v0.8 变更行；新增 **§8.6**（FR-61 ✅ 结构已做 / FR-62 🟡 待 AGC+URL）+ 实现位置 + 共同边界。
- `doc/05-开发文档/45-FR实现对照表.md`：新增「v0.25.0 追加」段，FR-61/FR-62 两行（带 `.ets#func` 落点）。
- `doc/05-开发文档/11-真机测试清单.md`：§15.26 转场 4 条（底栏切 / push / 返回+旧键迁移 / 首启链仍瞬切）、§15.27 隐私 4 条（AGC 弹窗 / 降级 1006700003 / 旧键只迁一次 / 入口=假入口判 FAIL）。
- `doc/00-项目总览与路线图.md`：版本头 v0.25.0；新增 v0.25.0 一段（含交付包 25,187,273 B / `28a11fd3`）；文档地图加 79 号。

## 验收
- `python engine-ohos/scripts/check-fr-table.py .` → 检查 54 个引用、问题 0、**EXIT 0**
- `python engine-ohos/scripts/check-invisibles.py .` → 无不可见字符、**EXIT 0**

## 留给下一轮（本次未写）
`51-隐私确认与首启门.md`、`06-上架材料/01-隐私政策.md`、`06-上架材料/04-上架检查清单.md:23` 需同步「AGC 模式 + 公网 URL」——等正式 URL 到位再写，否则只能写「待填」。
