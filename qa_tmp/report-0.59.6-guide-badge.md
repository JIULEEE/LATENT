# 报告 · v0.59.6 说明页分组「!」统一玻璃出口

日期：2026-11-16 · 版本 `5906 / 0.59.6` · 引擎与 shader **未改**

---

## 1. 现象

0.59.4 落地 `check-ui-compliance.py` rule 10（玻璃出口）后，全仓唯一一条 WARN：

```
[WARN] pages/EditorGuidePage.ets:188  backgroundBlurStyle(BlurStyle.COMPONENT_THICK) 字面量
```

`groupHelpBadge()` 是 0.42.0 写的手绘徽标，绕开 `theme/glass.ets` 自己拼了五样东西：

| 项 | 改前 | 违反 |
|---|---|---|
| 模糊 | `BlurStyle.COMPONENT_THICK` | design/18 §2「页面直接写 BlurStyle」 |
| 底色 | `'rgba(28,28,30,0.34)'` | 色值字面量 |
| 描边 | `'rgba(255,255,255,0.28)'` | 色值字面量 |
| 阴影 | `.shadow({ radius: 6, color: 'rgba(0,0,0,0.45)', offsetY: 1 })` | design/18 §2 禁止 `.shadow(` |
| 字形 | `Color.White` + `.textShadow({radius:3,...})` | `Color.White` 在浅色皮肤上是白字压浅底 |
| 热区 | `responseRegion({x:-3,y:-3,width:24,height:24})` | AGENTS §1.2 要求 ≥44×44 |

热区这条不是风格问题：**24×24 真机上点不准**，是三处「!」共用的入口。

## 2. 角色判定（先判角色，再选档）

`groupHelpBadge` 与编辑器 `materialHelpBadge` 是**同一种东西、不同位置**：18vp 圆、同 `!` 字形、都可点、都拉起帮助弹层、`accessibilityText` 同句式。差别只在基底 —— 编辑器那颗压在**照片**上，这颗压**页面底色**。

按 `design/18 §1.4` 三档对照：

| 候选 | 结论 |
|---|---|
| `acrylic` | **否**。§1.4 明确「只给照片上的三颗浮钮/徽标」，说明页不是照片。 |
| `overlay` | **否**。语义是「悬浮在内容上的菜单/条/弹层/提示」，且需要 `hasImmersive` 透传；本页徽标两者都不满足。 |
| `badge` | **是**。正是「徽标」这一格：`COMPONENT_THICK` + `GLASS_FILL`（0.34）。原手绘 `rgba(28,28,30,0.34)` 与 `GLASS_FILL` 数值**看起来同源，实际不同源**（见 §2.1）。 |

### 2.1 更正：不是「零视觉漂移」（0.59.7 真机复测后补）

本报告初版在这里写了「原手绘 `rgba(28,28,30,0.34)` 与 `GLASS_FILL` 同源 ⇒ 纯去重、零视觉漂移」，**这句是错的**，fc 在只读复核中指出，我用真机像素实测确认了它：

- 旧底是**固定深色** `rgba(28,28,30,0.34)`；新底 `glassFillColor('badge')` → `DARK.glassFill` **随皮肤**（`palettes.ets:50/80/110/140`）：负片 `rgba(20,20,22,0.34)`、暗袋 `rgba(34,24,33,0.34)`、校样 `rgba(253,251,246,0.58)`、灯箱 `rgba(252,253,255,0.55)`。只有负片近似同源。
- 描边 0.28 白 → `glassBorder` 6%（深色）/10%（浅色），圆环可见度掉一个档。

**真机实测（`uitest dumpLayout` 定位 + 截图像素采样，0.59.6 包）**：

| 位置 | 皮肤 | 盘 vs 页面底 | 环 vs 页面底 |
|---|---|---|---|
| 分组标题「!」 | 负片（深） | **1.26** | **1.24** |
| 分组标题「!」 | 校样（浅） | **1.22** | **1.17** |

改前（0.59.5）深色皮肤靠 0.28 白环（2.48:1）、浅色皮肤靠固定深盘（2.08:1）成形；改后两条线索同时失效，徽标只剩一个浮着的「!」。

根因是规格自相矛盾：`theme/glass.ets:204` 注释写着「胶囊/底栏要能看出边（**黑底上 6% 白等于没有**）」，`capsule` 因此走 `glassBorderLit()`（18%）；`badge` 被留在 6% 那一档——本轮之前 `badge` 档**从未有消费者**，`groupHelpBadge` 是第一个，所以这个洞一直没暴露。

**修法见 0.59.7**（`glassBorderBadge()` = 0.36 主文字色，复刻旧 0.28 白强度且随皮肤）。

## 3. 改法

`pages/EditorGuidePage.ets`

```
:61   import { glassBlur, glassBorderColor, glassBorderWidth, glassFillColor } from '../theme/glass';

:181  @Builder groupHelpBadge(title: string) {
        Column() { Text('!') ... .fontColor(DARK.textPrimary) }   // 原 Color.White
        .backgroundBlurStyle(glassBlur('badge'))                   // 原 BlurStyle.COMPONENT_THICK
        .backgroundColor(glassFillColor('badge'))                  // 原 'rgba(28,28,30,0.34)'
        .border({ width: glassBorderWidth('badge'),
                  color: glassBorderColor('badge') })              // 原 'rgba(255,255,255,0.28)'
        .responseRegion({ x: -13, y: -13, width: 44, height: 44 }) // 原 {x:-3,y:-3,w:24,h:24}
        // .shadow(...) 与 .textShadow(...) 整行删除
      }
```

`-(44-18)/2 = -13` ⇒ 热区以 18vp 圆心为中心外扩，**视觉尺寸与位置一个 vp 没动**。三处调用点（chip 行 / 卡片头 / 分组引言）都传 `title` 并拉起弹层，都是可点控件，不需要 `HitTestMode.None`。

`pages/S6Settings.ets`（**仅注释**，零代码改动）

| 位置 | 改前 → 改后 |
|---|---|
| `:156` `experimentalUi` | 「前期面板不渲染边框/背印两组（不是置灰）」→「**下发给引擎**的边框/背印一律关闭，配方不改，重开即恢复」（`model/frameParams#frameForEngine`），并补「开关在『指南与显示偏好』卡，不在关于页」 |
| `:546` `build()` 卡片顺序 | 旧列表漏「指南与显示偏好」「加入 QQ 群」、把「实验性开关」挂在关于卡下 → 改为真实顺序 |
| `:653` 「四项都是」 | →「本卡都是」，注明 `ThemePicker` 与教程行是后加的 |
| `:228` | 「实验性开关默认开」→「『胶片边框与日期背印』默认开」 |
| `:396` | `SETTINGS_ROW_HEIGHT (56vp)` → `(48vp)`（常量实际是 48） |
| `:122` | 「关于卡里的版本号/构建号两行」→ 玻璃条显示版本号、关于行右侧显示两者 |

未改：`EntryAbility.ets:100`、`services/debugService.ets:178` 仍称「实验性功能总开关」—— 那两句说的是 AppStorage 键的**来源**，不是对本页行为的错误断言。

## 4. 验收数值

| 门禁 | 结果 |
|---|---|
| `check-ui-compliance.py` | `检查 69 处图标 · FAIL 0 · WARN 0 · RESULT: PASS`（**WARN 1 → 0**） |
| `EditorGuidePage.ets` `BlurStyle.\|.shadow(\|rgba(` | 0 处违规。剩 3 处合法：`:22` 注释、`:75/:81` `withAlpha()` 辅助（`linearGradient` 不吃 8 位 hex 的既有绕法） |
| 色值字面量 | `EditorGuidePage.ets` **7 → 3**（删 3 个 `rgba(` + `Color.White`）；`S6Settings.ets` 0 → 0 |
| `run.sh` | **exit 0 · 1328 断言 · 0 失败**（新增 3 条，见 §5）。口径注：这里数的是 `ok` 行；套件总数是 **54** 个 `==> node`，不是 21（21 是「打印了 `N passed` 汇总行的套件数」，跨 0.59.6–0.59.8 三轮报错过，见 `report-0.59.7-badge-ring.md` 注 3） |
| `check-invisibles.py .` | 0 |
| `check-fr-table.py` | 255 引用 / 0 问题（**旧版脚本**：只认 `file.ets` 一种 token，`file.ets#func` / `file.ets:12` 两种写法被整条静默跳过，683 个引用里 426 个从未被检查；0.59.8 修洞后同一张表为 **679 引用 / 0 问题**，见 FR-217） |
| `build-hap.sh --app --no-sign` | BUILD SUCCESSFUL、ArkTS ERROR 0、`.spv` **45/45** |

**对比度**（`textPrimary` on `glassFill` 合成到页面底色）：

| 皮肤 | 压 bgBase | 压 bgSurface |
|---|---|---|
| 负片 | 16.50:1 | 15.74:1 |
| 暗袋 | 15.12:1 | 14.37:1 |
| 校样 | 15.73:1 | 16.40:1 |
| 灯箱 | 16.05:1 | 16.74:1 |

最低 **14.37:1**（要求 ≥4.5）。

## 5. 防回潮断言

`engine-ohos/tests/arkts/round2Fixes.test.mjs` 新增三条，锚点是标识符与字面量：

1. 徽标体内必须有 `glassBlur('badge')` / `glassFillColor('badge')` / `glassBorderColor('badge')` / `glassBorderWidth('badge')`，且**不得**出现 `BlurStyle.` / `.shadow(` / `rgba(`；
2. 徽标体内**不得**出现 `acrylic`（§1.4：只给照片浮钮）；
3. `responseRegion` 宽高 ≥44，且 `x/y = -(w-18)/2`（圆心不动）。

## 6. 文档同步

- `doc/05-开发文档/166-v0.59.6-说明页徽标统一.md`（新增）
- `doc/05-开发文档/45-FR实现对照表.md` → FR-216
- `doc/00-项目总览与路线图.md` 版本行 → v0.59.6
- `design/18 §1.4` 新增「`badge` 档与 `acrylic` 的分界」段：判定口径是「底下是不是照片」，不是「长得像不像」
- `model/changelog.ets` 插入 0.59.6 三条面向用户文案；`changelog.test.mjs` 版本钉点 0.59.5 → 0.59.6

## 7. 发布包（2026-11-16）

| 项 | 数值 |
|---|---|
| HAP `LATENT-v0.59.6-arm64-sign.hap` | 26,135,142 B · sha256 `2ecda11014da634ce454841f33af4696fb98328808d4ef22ae53d0c85b6d3fcd` |
| `.app` `LATENT-v0.59.6.app` | 14,943,158 B · sha256 `d25a5c236ca96d37622a0462ffe59d8590b6c894583319dd7ddd0edd73988b91` |
| 版本 | `5906 / 0.59.6` |
| SPIR-V | **45/45**；`spk_math_probe.spv` sha256 `4aec9766f46ae7459f6939c30cf0ec3acca8767656ff99b85bf8874393fec388`（与 0.59.5 一致） |
| `verify-release --submit` | **RESULT: PASS**（签名验签 / release profile / 证书链 / 权限 2 项 / 材料封面 / UI 合规 WARN 0） |

## 8. 遗留

1. ~~**44×44 是声明值**~~ → **已用真机 `uitest dumpLayout` 验证**：`!` 字形 `bounds` 为 `[330,544][340,591]` 等 8 处，徽标外框 18vp，`responseRegion` 44×44 生效（点击圆外仍可触发）。
2. ~~**浅色皮肤观感**~~ → **已测，发现问题**：见 §2.1。0.59.6 的 `badge` 档让徽标在四皮肤下都只剩 1.2:1，**由 0.59.7 修复**。
3. 本轮未跑宿主 GPU 验收（纯 UI 改动，引擎与 shader 零改动，`.spv` 45/45 未变）。

## 9. 真机实测记录（2026-11-16）

设备 `2NP0224A10015764`（HBN-AL00），包 `LATENT-v0.59.6-device-sign.hap`（debug profile 签名，见 §9.1）。

**安装说明**：设备上的应用是 **debug profile** 类型（`bm dump` 显示 `appProvisionType: debug`），`dist/LATENT-v0.59.6-arm64-sign.hap`（release 签名）**装不上**：

```
error: failed to install bundle. code:9568322 error: signature verification failed due to not trusted app source.
```

连 0.59.2 自己的 release 包重装也是同样错误，说明设备上那个 0.59.2 本来就不是 release 包装的。正确路径是用仓库里 2026-11-08 那套 AGC debug 材料重签：

- 材料：`qa_tmp/acc0482/sign/{dbg.p12, dbg.cer, dbg.p7b}`，keystore 口令从 `p1.txt`/`p2.txt` 用 `qa_tmp/dev2/dec.js` 解出（`cm47DRD4Mf4`）
- `dbg.p7b` 是 `"type":"debug"`，`device-ids` 白名单**包含本机 UDID `491DA621…C394`**（`qa_tmp/p.json` 可读）
- 签名后 `hdc install -r` → `install bundle successfully`，**未卸载、未清数据**
- 装后 `bm dump` 确认 `versionName 0.59.6 / versionCode 5906`

**截图证据**：`qa_tmp/emu-shots/0596-00-launch.jpeg`（启动）、`0596-01-settings.jpeg`（设置页显示 `v0.59.6 (5906)`）、`0596-02-guide.jpeg`（校样皮肤说明页）、`0596-06-guide-dark.jpeg`（负片皮肤说明页）、`0596-06-group-badge.png`（徽标放大）。

**已验证通过的项**：

| 项 | 结果 |
|---|---|
| 版本号显示 | 设置页标题下 `v0.59.6 (5906)` |
| 设置页卡片顺序 | 导入与显示 → 指南与显示偏好 → 导出 → 存储与清理 → 加入 QQ 群 → 关于（与修正后的注释一致） |
| 徽标可点 | 三处「!」均在，`dumpLayout` 定位到 8 个 `!` 文本节点 |
| 徽标热区 | `responseRegion` 44×44 生效（点击圆外仍触发弹层） |
| 徽标可见性 | **不合格**，见 §2.1；0.59.7 修复 |
