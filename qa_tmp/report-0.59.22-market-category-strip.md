# 0.59.22 · 市场分类条（按类型与品牌直接筛选）

> 版本：**0.59.22 / 5922**（`app/AppScope/app.json5` 由本轮收口写入；开工前与收口前各查一次，
> 无并行会话占用）。日期 2026-11-18。设备：**离线**（`hdc list targets` = 空），真机项全部待补。
> 设计：`design/37-v0.59.22-市场分类条.md`；冻结表新增行：`design/18 §1.2`。

---

## 1 需求与收敛过程

用户在同一天先后给了六句，最终口径是第 6 句：

1. 「官方配置这种每一个分类右边最好加一个收起的按钮，或者在顶部 tab 的下面弄一个分类的按钮可以切换的那种」
2. 「我说的不止配方整个市场最好这个样做」
3. 「胶片可以分为，他所属的品牌例如富士什么的还有彩色负片这种」
4. （方案选择）「切换条 + 分组收起」
5. 「我不是要这种按类型按品牌的我是要直接展示哪些类型和品牌」
6. **「不要那个收起的东西了，直接在上面展示类型和品牌用户自己切换」**

⇒ 第 5 句否决「按类型 / 按品牌」两级切换（多一次点击才看到品牌），第 6 句否决分组折叠。
落地方案：**一条可横向滑动的胶囊分类条，所有类型与品牌同时平铺**，点一下只看这一类。

## 2 现象（改之前）

- 市场四个页签（胶片 / 边框 / 相纸 / 配方）的列表按 `group` 分组，用户找「柯达的黑白卷」
  要跨组滑动；品牌只能从卡片副标题里读，不能作为筛选条件。
- 配方页签把「官方配方 / 我的配方」画成两个分组标题，「只看我的配方」要滑到第二段。
- 分组标题不可点，没有任何筛选入口。

## 3 改法

| # | 位置 | 改动 |
|---|---|---|
| 1 | `pages/S7Market.ets:171,173` | 新增 `FILTER_STRIP_H = 40`、`PRESET_SECTION_TITLES = ['官方配方','我的配方']` |
| 2 | `pages/S7Market.ets:200-204` | 新增 `@Local filterGroup` / `@Local filterBrand`（空串 = 不过滤） |
| 3 | `pages/S7Market.ets:1177-1232` | 新增 `filteredRows()`（类型与品牌各自精确匹配）、`groupOptions()` / `brandOptions()`（顺序 = 数据里第一次出现）、`clearFilter()` / `selectGroup()` / `selectBrand()`（三者都 `hapticTick()`；再点已选项 = 取消；类型与品牌互斥） |
| 4 | `pages/S7Market.ets:1235-1249` | `sections()` 改为从 `filteredRows()` 取行，分组顺序与计数随筛选变化 |
| 5 | `pages/S7Market.ets:739-749` | `presetSections()` 先构造「官方配方 / 我的配方」两段，再按 `filterGroup` 过滤 |
| 6 | `pages/S7Market.ets:517-534` | `switchKind()` 换页签时清空 `filterGroup` / `filterBrand`（筛选是这一页的视图，不是全局偏好） |
| 7 | `pages/S7Market.ets:1622-1685` | 新增 `filterChip()` 与 `categoryStrip()`：`全部 → 类型 → 竖线 1×14 → 品牌`；配方页是 `全部 → 官方配方 → 我的配方` |
| 8 | `pages/S7Market.ets:1552-1558` | 材料页 `headBlock()` 在提示行下挂分类条；`configMode`（排序与显隐）不显示，避免筛掉要拖的行 |
| 9 | `pages/S7Market.ets:2301-2306` | 配方页 `presetHead()` 同一条分类条 |
| 10 | `design/18 §1.2` | 冻结表新增「市场分类条」行（28/r14/11fp/内距 12/间距 8；条高 40；热区 44） |
| 11 | `design/37-…md` | 新增设计说明（结构、交互、尺寸、对比度复算、门禁） |

尺寸全部取 `theme/layout.ets#PILL` 与 `SPACE.*`；颜色只用 `DARK.*`（选中 `pillFill` + `pillText`，
未选中 `DARK.wash` + `lineStrong` 描边 + `textSecondary`）；无新增 `#hex` / `rgba(` / 字面量字号。
点击热区：视觉 28vp，`responseRegion({ y: -8, height: 44 })` → **44vp**。

## 4 验收数值

### 4.1 数据覆盖（分类条一定有选项）

| 页签 | 类型数 / 选项 | 品牌数 / 选项 |
|---|---|---|
| 胶片（28 项） | 7：不使用胶片、彩色负片、曝光档别名、黑白负片、彩色反转、电影负片、印片正片 | 5：LATENT、Kodak、Fujifilm、Ilford、CineStill |
| 相纸（7 项） | 2：彩色相纸、黑白相纸 | 3：Kodak、Fujifilm、Ilford |
| 边框（10 项） | 2：135 画幅、120 画幅 | 0（`brand` 恒为空串 → 不画品牌段与竖线） |
| 配方 | 2：官方配方、我的配方 | — |

选项来自 `model/marketData.ets` 现有字段，不另维护清单；`brandOptions()` 为空时自动省略品牌段。

### 4.2 对比度复算（门槛文字 4.5；背景为 `wash` 合成到 `bgBase` 后的实际像素）

| 皮肤 | pillText / pillFill | textSecondary / wash | pillFill / wash（选中与未选中的实心差） |
|---|---|---|---|
| 负片 | 19.67 | 6.79 | 17.39 |
| 暗袋 | 15.80 | 6.34 | 14.92 |
| 校样 | 16.84 | 5.53 | 12.73 |
| 灯箱 | 17.17 | 5.55 | 13.08 |

文字两组四皮肤全部 ≥4.5。`lineStrong / wash` 为 1.54 / 1.77 / 3.13 / 2.70 —— 描边是装饰线
（既有 token，选中态不靠描边区分，靠实心差 12.7–17.4），按 `design/37 §5` 记录；本轮不改 `lineStrong`。

### 4.3 门禁

```
bash engine-ohos/tests/arkts/run.sh            → EXIT=0（1487 ok / 0 failed；qa_tmp/runsh-05922.log）
check-ui-compliance.py --selftest              → SELFTEST 29/29
check-ui-compliance.py                         → 检查 69 处图标 · FAIL 0 · WARN 0 · RESULT: PASS
check-fr-table.py                              → 检查 774 个引用，问题 0 个
check-invisibles.py .                          → 干净
bash engine-ohos/scripts/build-app-release.sh  → EXIT=0
  LATENT-v0.59.22-arm64-sign.hap  26,506,505 B  sha256 5ea0e093…b446bc
  LATENT-v0.59.22.app             15,262,087 B  sha256 eceeef1f…5c634c
  SPIR-V 45 个（与 build-verify 一致）
  verify-release --submit         → RESULT: PASS（profile type=release、acls 0）
  app/build-profile.json5         → 无残留改动（git status 干净）
```

本版未改引擎与 shader（`engine-ohos/` 下只有 Gate 脚本），HAP 内 SPIR-V 仍为 45 个且与
`build-verify` 一致；不需要 `--rebuild-engine` / `sync-shaders.sh`。

## 5 门禁回归的修复（同批）

改分类条时 `check-ui-compliance.py` 被一次错误的行替换改坏了两处（由 `--selftest` 暴露）：

| 症状 | 根因 | 修复 |
|---|---|---|
| `SELFTEST 14 accent_ink_rules ERROR no such group` | `ACCENT_BG_RE` 被误写成非捕获组 `(?:…)`，而 `check_accent_ink` 用 `m.group(1)` | 恢复原式 `backgroundColor\(\s*\[?\s*DARK\.(accent\|pillFill)\s*\]?\s*\)`（含捕获组） |
| selftest 28/29；`filterChip` 的三元底被 rule 22 误报 | `OWN_THEMED_BG_RE` 的字符类写成 `[\n]`（缺 `^`），只能匹配 `backgroundColor(DARK.x)` 直写 | 放宽为 `[^\n]*`：同一行 `backgroundColor(` 参数里出现主题底即可（三元 / 函数参数写法）。按字节核对 `0x5b 0x5e 0x5c 0x6e 0x5d` |

修复后 `--selftest` **29/29**、仓库扫描 **FAIL 0 / WARN 0**；rule 22 的两条 `imprintFormatCard`
豁免仍保留（底在父卡片上，已标 `// token-exempt`）。

## 6 未验 / 待办

1. **真机未验**（设备离线）。上机后补：
   - 胶片 / 相纸 / 边框 / 配方四个页签各截一条分类条（确认品牌段、竖线、无品牌的边框页）；
   - 选「黑白负片」后列表只剩该组、计数与分组标题一致；再点一次回到全部；
   - 选品牌后类型胶囊自动取消（互斥），换页签后筛选复位；
   - `uitest dumpLayout` 读一颗胶囊的 `bounds`：高 28、热区 44（含 responseRegion 的命中测试）；
   - 配置模式（排序与显隐）下确认分类条不出现。
2. 0.59.18 横屏两帧、0.59.21 的真机三项（长按「已归零」、全屏 0/150/300ms、四皮肤名字取色）仍待设备。
3. 正式包已出（§4.3）；市场文案 `doc/06-上架材料/12-版本说明-0.59.22.md`。

## 7 改动文件

```
app/AppScope/app.json5                          5921/0.59.21 → 5922/0.59.22
app/entry/src/main/ets/model/changelog.ets      新增 0.59.22 条（0.59.21 改 current:false）
app/entry/src/main/ets/pages/S7Market.ets       分类条：状态 / 筛选 / 生成器 / 两处挂载
design/18-UI硬约束与单一来源.md                  §1.2 新增「市场分类条」冻结行
design/37-v0.59.22-市场分类条.md                 新增
doc/00-项目总览与路线图.md                       新增 v0.59.22 版本行
doc/05-开发文档/45-FR实现对照表.md               新增 v0.59.22 追加节 + FR-232
doc/06-上架材料/12-版本说明-0.59.22.md           新增
engine-ohos/scripts/check-ui-compliance.py       恢复 ACCENT_BG_RE、放宽 OWN_THEMED_BG_RE
qa_tmp/report-0.59.22-market-category-strip.md   本报告
```

## 8 收口文本

```
0.59.22 · 市场按类型与品牌直接筛选
- 胶片、相纸、边框、配方四个页签的标题下都有分类条，点一下只看这一类
- 胶片可按彩色负片、黑白负片、彩色反转等类型，也可按柯达、富士等品牌筛选
- 配方页可在「官方配方 / 我的配方」之间切换；换页签筛选自动复位
```
