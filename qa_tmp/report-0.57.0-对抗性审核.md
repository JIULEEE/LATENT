# report-0.57.0-对抗性审核（主题系统）

> 审核日期：2026-11-16 · 基线：工作区（0.57.0 未提交）· 性质：**只审不改**
> 方法：逐调用点人工复核 + 重新计算 WCAG 与半透明合成后的实际底色；**不以 token 表 PASS 代替页面可达性**
> 相关：`report-0.57.0-主题系统.md`、`theme-contrast.py`、`check-ui-compliance.py`

## 结论

主题架构成立（活对象 + 纯数据注册表、负片逐字段不变、1086 调用点零改动），
但**浅色两档有系统性可读性缺口**：4 类根因、约 45 个调用点。

| 级别 | 数量 | 说明 |
|---|---|---|
| P0 阻断 | 3 类 | 浅色档文字级琥珀、 overlay 上主题色文字、签名口令可提交 |
| P1 设计/合规 | 4 类 | 冻结表与实现冲突、硬编码色在浅色档失效、选择器无预览、重复落盘 |
| P2 清洁度 | 3 类 | 门禁缺口、重复常量、报告口径 |
| 非本轮 | 2 类 | 导出取消、镜像校正（会话开始前工作区已有，不计入主题责任） |

## 修复进展（2026-11-16 12:45，0.57.1）

| 项 | 状态 | 证据 |
|---|---|---|
| P0-1 文字/描边琥珀 | 编辑器页外全部改 `accentInk`（含三元/数组/多行/对话框）；编辑器页 21 处待该文件释放 | `check-ui-compliance.py`：S7Market 等 0 FAIL |
| P0-2 overlay 文字 | 新增 `overlayText/overlayTextDim`（26 字段）；浅色 overlay/scrim 回 0.72/0.32；玻璃 overlay 浅色 0.72；页面已改 15 处；编辑器页 3 处待释放 | `theme-contrast.py` 56 组 ALL PASS（0.72/0.92 合成） |
| P0-3 签名口令 | `signingConfigs` 恢复 `[]`，`signingConfig: default` 删除 | `grep C:\Users/storePassword` 无输出 |
| P1 冻结表/字面量/选择器 | `design/18` 已改表；format 卡/滑杆/chip/对话框/舞台已改 token；ThemePicker 点色与去重已改 | `design/24-v0.57.1-主题可读性修复.md` |
| 单测 | **134 项通过，0 项失败**（含 palette 26 字段 49 项） | `bash engine-ohos/tests/arkts/run.sh` EXIT=0；changelog 断言同步为 0.57.1 |
| 其它门禁 | invisibles 0；FR 表 229 引用 0 问题 | `check-invisibles` / `check-fr-table` 均 exit 0 |
| UI 门禁 | **FAIL 0 · WARN 0 · RESULT: PASS**（69 处图标、15 个 @Entry 转场页） | `check-ui-compliance.py` 收口输出 |
| 对比度 | **56 组 FAIL 0 / ALL PASS**（含 0.55/0.72/0.92 半透明合成） | `theme-contrast.py` |
| 编辑器页字面量 | `grep -cE "#[0-9A-Fa-f]{6}\|rgba\("`：**75（HEAD）→ 37（工作区）** | 只减不增，满足 `design/18 §3.6` |
| 构建 | **RESULT: PASS**（签名验签 / arm64 / 符号 / 封面 / rawfile / UI 静态自检全过） | `build-app-release.sh` → `verify-release.sh --submit` |
| 产物 | `LATENT-v0.57.1-arm64-sign.hap` 26,121,687 B<br>`sha256 580980da…31ee794`<br>`LATENT-v0.57.1.app` 14,930,630 B<br>`sha256 79ca16ca…ef228d0` | `modules.abc` 内含 `0.57.1`；HAP `module.json` = versionName 0.57.1 / versionCode 5701 |

编辑器页 24 处门禁项由 3d 的透视代理在释放前改完（含 2204 保留琥珀 + `token-exempt`），
另有 9 处非门禁项由本轮代理收尾：直方图三柱 → `overlayText`；两处滑杆 track → `lineSubtle`；
全屏底 → `stage`；缩放按钮描边 → `overlayTextDim`；局部形状 chip 底 → `accentGhost/wash`；
背印格式卡副标题 → `pillText`；背印胶囊提示 → `onAccent`；对话框两按钮 → `accentInk/textSecondary`。
复核 grep 无残留（`trackColor(WHITE`、`#0FFFFFFF`、`#1AE8A317`、`rgba(20,20,22,0.72)`、
`backgroundColor('#000000')`、`color: '#E8A33D'`、`color: '#9A9A9F'` 均无输出）。

**门禁为什么全绿**：rule 16 只匹配字面量 `fontColor(DARK.accent)`，漏掉三元/数组/`color:` 形式；
contrast 脚本只校验「token×token」，不校验「调用点×实际底色（含半透明合成）」。
所以 24 组 token 对比度全 PASS，页面仍有 1.1–2.1:1 的组合。**这是验收方法问题，不是数值问题。**

---

## P0-1 文字级琥珀未收口：27 处（浅色档 1.79–2.09:1）

不变量写的是「琥珀只做填充，文字级一律 `accentInk`」，D 轮只清了**字面量形式**（39 → 0），
三元/数组形式仍在。深色档 `accentInk === accent === #E8A33D`，所以默认皮肤看不出问题；**切到校样/灯箱立刻不可读**。

实测对比度：

| 组合 | 比值 | 门槛 |
|---|---|---|
| `#E8A33D` on `#ECE9E2`（校样 bgBase） | **1.79** | 4.5 |
| `#E8A33D` on `#FDFBF6`（校样 bgRaised） | **2.09** | 4.5 |
| `#E8A33D` on `#E7ECF3`（灯箱 bgBase） | **1.82** | 4.5 |
| `#7C4E0C`（accentInk）on `#ECE9E2` | 5.91 | 4.5 |
| `#7C4E0C` on `#FDFBF6` | 6.87 | 4.5 |
| `#8A5A10`（accentInk）on `#E7ECF3` | 4.98 | 4.5 |

**最严重**：底部页签选中态 `MainPage.ets:172/177` —— 整个 App 的最高频控件，浅色档选中页签近乎隐形。

完整清单（文字级，全部应改 `accentInk`）：

| 文件 | 行 |
|---|---|
| `pages/MainPage.ets` | 172, 177（页签图标 + 文字） |
| `pages/AboutDetailPage.ets` | 167 |
| `pages/EditorGuidePage.ets` | 371, 413 |
| `pages/PrivacyPage.ets` | 95 |
| `pages/S1Home.ets` | 1329（系统对话框按钮）、2561、2566 |
| `pages/S6Settings.ets` | 385 |
| `pages/S7Market.ets` | 1371, 1375, 2244, 2404, 2534 |
| `pages/S8Storage.ets` | 230, 335 |
| `components/ExportPanel.ets` | 612 |
| `components/sheets/FilmSheet.ets` | 399 |
| `components/sheets/PaperSheet.ets` | 181 |
| `pages/S2Editor.ets` | 3024, 3659, 3788, 3798, 6622, 6635, 6680 |

**描边级琥珀**（`border color: DARK.accent`，浅色档 1.8–2.1:1，低于装饰线 3.0 门槛；深色档改 `accentInk` 视觉无差）：
`S2Editor` 2204/3016/4999/5851/7143/7178、`EditorGuidePage` 278/515、`S1Home` 237、
`S6Settings` 492、`S7Market` 1567、`OnboardingPage` 211、`ExportPanel` 616、`PresetSheet` 746。

**改法**：统一换成 `DARK.accentInk`（文字与描边都换；两档深色下与现琥珀完全相同，零视觉回归）。
**门禁补强**：rule 16 改为「`fontColor`/`color:` 表达式中出现 `DARK.accent` 即 FAIL」，不再只匹配字面量。

---

## P0-2 overlay 上的主题色文字：14 处（1.13–4.03:1）

`DARK.overlay` / `glassFillColor('overlay')` 在四套皮肤里**都是深色**（0.55 / 0.72 / 0.92），
但压在上面的文字用 `textPrimary/textSecondary/textTertiary` —— 浅色档这些 token 变墨色，**深墨压深底**。

| 场景 | 组合 | 比值 |
|---|---|---|
| 浅色档 overlay alpha 0.55 合成底上放墨字 | `#1B1A16` on `#78766F` | **3.82** |
| 无官方材质档（0.92，模拟器/无 Vulkan 走这档） | `#1B1A16` on `#252522` | **1.13** |
| 浅色档 0.55 上放固定浅字 `#F2F2F4` | `#F2F2F4` on `#78766F` | **4.03**（仍差一点） |
| 浅色档若按冻结表 0.72 合成 | `#F2F2F4` on `#55534E` | **6.85** |

**两个错要一起改**：既有「文字用错 token」，也有「浅色档 overlay alpha 被改成 0.55，低于冻结表 0.72」。

清单（`DARK.overlay` 底 7 处，其上文字）：

| 文件 | 位置 | 文字 token |
|---|---|---|
| `S2Editor.ets` | 756–757 胶片种类标签 | `textPrimary` |
| `S2Editor.ets` | 3877 / 3895 全屏查看器「点按退出」「1×/2.5×」 | `textTertiary` / `textSecondary` |
| `components/PresetSheet.ets` | 581–583「示例」 | `textSecondary` |
| `pages/AboutPage.ets` | 238–240 toast | `textPrimary` |
| `pages/S1Home.ets` | 1950–1954 计数徽标 | `textPrimary` |
| `pages/S1Home.ets` | 2856–2858 toast | `textPrimary` |

另：`S7Market.ets` 9 处 `glassFillColor('overlay')`（1426/1544/1876/1987/2387/2429/2721/2797 等）
上的 1371/1375/2244/2404/2534 —— 其中 1371/2244/2404/2534 同时属于 P0-1，改 `accentInk`；
1375 应改固定 `overlayText`。

编辑器直方图按钮（`S2Editor.ets:2163–2165`）同类：三根柱用 `textPrimary` 压在
`rgba(18,18,20,0.34)` 固定深玻璃上，暗部照片下约 **1.2:1** 不可见。柱色应为固定浅色（`#F2F2F4`）。

**改法**（一个出口）：
1. `ColorTokens` 增加两个**固定浅色**字段 `overlayText`（`#F2F2F4`）、`overlayTextDim`（`#B9B9BE`），四套皮肤同值
   （overlay 语义 = 判片暗底遮罩，不随皮肤反转）；
2. 上述 14 处文字改 `overlayText` / `overlayTextDim`；直方图柱改 `overlayText`；
3. 浅色档 `overlay/scrim` 恢复冻结表 `0.72 / 0.32`（见 P1-1）。
**验收**：`theme-contrast.py` 增加「合成后底色」计算（0.55/0.72/0.92 × 各 bgBase），四组 ≥4.5。

---

## P0-3 `app/build-profile.json5`：明文签名口令 + 个人绝对路径（**不可提交**）

工作区当前把 `signingConfigs: []` 改成了一份真实签名配置，包含
`C:\Users\12423\.ohos\config\default_app_vvrw…` 绝对路径与**明文口令字段**（本报告不转录口令值）。
文件头注释原文就写着「开源版本不包含任何签名材料」——这是会话开始前就存在的未提交改动，**不是本轮引入**，
但会跟随本轮提交一起进仓库。同一 hunk 还把 `targetSdkVersion` 从 `6.1.1(24)` 升到 `26.0.0`，与本轮无关。

**动作**：提交前只保留 `targetSdkVersion`（若确需），`signingConfigs` 恢复 `[]`；
若该口令曾进过任何远端，按已泄露处理并轮换。

---

## P1-1 冻结表与实现冲突（AGENTS §5.1 要求同轮改表）

| 项 | design/18 冻结值 | 实现 | 冲突 |
|---|---|---|---|
| `overlay` 模态遮罩 | 0.72（§1.3 第 69 行） | 浅色档 0.55（`palettes.ets:102/130`） | 未改表先改码 |
| `scrim` 非模态 | 0.32 | 浅色档 0.24（`:103/131`） | 同上 |
| 判片舞台 `stage` | `#0F0F11`（§1.5 第 85–88 行，四档同值） | 全仓 **0 处引用**；全屏查看器用 `#000000`（`S2Editor.ets:3910`） | 字段死代码 + 实现偏离 |

**改法**：浅色档要么回 0.72/0.32，要么把 §1.3 第 69 行改成四档表并写理由（同一提交）；
全屏查看器底色改 `DARK.stage`（顺带让字段活过来），与冻结表一致。

---

## P1-2 硬编码色在浅色档失效

| 位置 | 问题 | 浅色档后果 |
|---|---|---|
| `S2Editor.ets:7037, 7170` | 副标题写死 `rgba(20,20,22,0.72)`，底色是 `DARK.pillFill` | 浅色档 `pillFill` 是墨色，**墨字压墨底 ≈1:1** |
| `S2Editor.ets:3142, 5679` | `Slider.trackColor(WHITE.w12)` | 白 12% 压在米白/浅蓝底上看不见 |
| `S2Editor.ets:6689` | 未选中块 `'#0FFFFFFF'`、选中块 `'#1AE8A317'` | 两块在浅色档都近似透明，选中态消失 |
| `S2Editor.ets:1834–1835` | 系统对话框按钮 `'#E8A33D'` / `'#9A9A9F'` | 浅色系统对话框上 1.79 / 2.75:1 |

**改法**：`pillText`（已存在）、`DARK.lineSubtle` + `DARK.accentGhost`、`DARK.accentInk` / `DARK.textSecondary`。

---

## P1-3 `ThemePicker` 四个色点完全相同，皮肤不可预览

`ThemePicker.ets:60` 用 `paletteOf(meta.id).accent` —— 按不变量四套都是 `#E8A33D`，所以四枚 chip 的点一模一样，
选择器退化成四行字。**改法**：点色用 `paletteOf(id).accentInk`（负片/暗袋 `#E8A33D`，校样 `#7C4E0C`，灯箱 `#8A5A10`），
或用 `bgBase` 打底 + `accentInk` 环。

## P1-4 切肤重复应用

`ThemePicker.select()`（45–51 行）先 `applyTheme` + `saveThemeId`，再调 `applyAppTheme` —— 后者内部又做了一遍
`applyTheme` + `saveThemeId`（`themeApply.ets:40–42`）。每次点选 = 2 次 24 字段 copyInto + 2 次 preferences 写。
**改法**：`select` 只留 `this.selected = id; applyAppTheme(context, id);`（异步未 await 但内部逐项 try/catch，可接受；
若想即时重绘，可在 await 前保持 `applyTheme` 一次即可）。

---

## P2 清洁度

1. **系统栏色两份**：`themeApply.ets:20–21` 与 `EntryAbility.ets` 各有一份 `#F2F2F4/#1B1A16`；应由 `themeApply` 导出唯一 `barContentColor()`。
2. **`glassBorderLit`**（`glass.ets:52–54`）从「白 18%」变成 `textPrimary` 18%：浅色档这是对的，深色档从 `#FFFFFF` 变 `#EDEDEF`（肉眼无差），但注释与默认档不再逐字一致，建议在报告里注明以免被当成回归。
3. **报告口径**：`report-0.57.0` 写「文字级琥珀 39 → 0」只统计了字面量形式；真实剩余 27 处（见 P0-1）。已在该报告加勘误。

---

## 非本轮（工作区既有未提交改动，仅登记，不归主题系统）

| # | 位置 | 问题 |
|---|---|---|
| 1 | `services/exportService.ets:426`、`S2Editor.ets:4868` | 保存前取消：关掉图库 fd，但留下 0 字节资产未追踪 |
| 2 | `services/exportService.ets:435` | 取消只在 `saveJpeg` 前采样一次；写入中取消仍会保存 |
| 3 | `S2Editor.ets:4857` | `beginExportClock()` 在 `cleanupPendingAssets` 后重置 `exportCanceledByUser`，丢一次取消 |
| 4 | `model/perspectiveMath.ets:197` | `clipHalfPlane` 漏 `keepLess=false` 分支（`bv <= c` 两侧都取） |
| 5 | `model/perspectiveMath.ets:335` | 边选择拿 `lo` 比较，应为 `lo + ll * mid` |
| 6 | `model/geometryParams.ets:86` | `keystone` 未被 `toEngineKeys` / `parseGeometry` / `sameGeometry` 读取，A2 校正静默丢失 |

建议单独开一轮修，勿与主题混提交。

---

## 建议修复顺序

1. **P0-3** 先清理 `build-profile.json5`（安全，且与本轮无关）。
2. **P0-1** 27 处 + 14 处描边一次性换 `accentInk`（机械替换，深色档零视觉变化）。
3. **P0-2** 新增 `overlayText/overlayTextDim` + 14 处替换 + 浅色 overlay 回 0.72/0.32。
4. **P1** 冻结表对齐（stage/overlay）、4 处硬编码、`ThemePicker` 点色与去重。
5. **门禁**：扩 rule 16（三元/描边）、新增 rule 19（overlay 底上的文字必须用 overlayText）、
   `theme-contrast.py` 增加合成底色组。
6. 全部改完按 `report-0.57.0` 的验收方式重跑：`run.sh`、`check-ui-compliance.py`、
   `theme-contrast.py`、`check-invisibles.py`、`check-fr-table.py`、release 构建 + `verify-release.sh --submit`。

> 本轮未改任何 `.ets`；以上数值均可按文件行号复现。
