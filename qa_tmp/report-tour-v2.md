# 新手教程重构 v2 · 跨页引导

版本：`v0.53.0 (5300)`（**未升版本号**）
日期：2026-11-09
设备：Pura 80 Pro+（`2NP0224A10015764`），1260×2844 px，density ≈3.375
产物：`app/entry/build/default/outputs/default/latent-default-signed.hap` / `engine-ohos/dist/LATENT-v0.53.0-arm64-sign.hap`
HAP sha256：`0c7def55…`，29,744,123 B，HAP 内 `.spv` 45/45

---

## 1. 新步骤表（8 步）

| # | 页 | 锚点 | 标题 / 文案 |
|---|---|---|---|
| 1 | home | `home_import`（右上「＋」） | 导入照片 / 首页右上角的「＋」就是入口：从相册或文件里挑图，一次可以选多张。 |
| 2 | home | `home_sample`（示例照片卡） | 用示例照片试试 / 没有照片也能先试：点下面的按钮，会用内置样张直接进编辑器。**主按钮：用示例照片开始** |
| 3 | editor | `editor_photo`（照片区中心 60%×50%） | 长按照片看原图 / 在照片上按住不放 = 临时看原图，松手回到成片；用来对比调色前后。 |
| 4 | editor | 无（居中偏上） | 底部四颗药丸 / 材料 / 印相 / 前期 / 调色：点哪一颗就换哪一块参数区，照片始终停在上方。 |
| 5 | editor | 无 | 材料：胶片 · 边框 · 相纸 / 子切换在参数区最底行。换胶片会重算整张照片；边框和相纸只换外框与纸基。 |
| 6 | editor | 无 | 参数怎么调 / 滑杆拖动改数值，点右侧读数可以直接输入精确值，长按参数名归零。 |
| 7 | editor | 无 | 导出与分享 / 右上「导出」：JPEG 三档、16bit TIFF、3D LUT、参数卡；导完可以直接分享或存图库。 |
| 8 | market | `market_config`（右上配置钮） | 右上角「配置」/ 这里决定哪些胶片 / 相纸 / 边框出现在编辑器里；进入后还能拖动排序。 |

行为：
- 每页只渲染自己的步骤；切页跟随，不消耗、不丢进度（`TourFlow` 每页独立游标）。
- 首页第 2 步主按钮 → `openBundledSample()` 建项目进编辑器，游标直接落到编辑器第 3 步。
- 市场第 8 步：若当前在「配方」页签，先自动切到「胶片」页签（配方页签没有配置钮），再锚定右上配置图标。
- `x/8`、跳过/上一步/下一步、`latent_tour` seen 语义保持：完成/跳过写 true，中途退出不写。

---

## 2. 改动 file:line

| 文件 | 行 | 改动 |
|---|---|---|
| `app/entry/src/main/ets/services/tour.ets` | 27 | 新增 `TourPage = 'home' \| 'editor' \| 'market'` |
| 同上 | 41, 47 | `TourStep` 增加 `page` 字段与构造参数 |
| 同上 | 65–148 | `TOUR_STEPS` 扩为 8 步，带页面归属；新增长按原图、市场配置两步 |
| 同上 | 149–187 | `firstStepOfPage / lastStepOfPage / hasStepsForPage / nextStepOfPage / prevStepOfPage` |
| 同上 | 190–250 | `TourFlow` 每页独立游标 + `homeDone/editorDone/marketDone`；`tourFlow` 单例 |
| `app/entry/src/main/ets/model/tourGeometry.ets` | 137 | `photoAnchorRect()`：照片区中心 60%×50%，最小 120vp，夹在照片内 |
| 同上 | 148 | `marketConfigRect()`：右上 44×44 热区 |
| `app/entry/src/main/ets/components/TourOverlay.ets` | 55–70 | 新增 `page / photoRect / configRect / onPrimaryAction` |
| 同上 | 141–150 | `holeNow()` 支持 `editor_photo`、`market_config` |
| 同上 | 171–210 | `goTo` 写回页游标；`nextStep/prevStep` 按页取下一步/上一步，页末 `onLeavePage` |
| 同上 | 273–283 | 第 2 步渲染主按钮「用示例照片开始」→ `onPrimaryAction` |
| `app/entry/src/main/ets/pages/S1Home.ets` | 373–375 | 教程排期：仅首页步骤、首页未完成 |
| 同上 | 403 | 显示时同步 `tourFlow.indexFor('home')` |
| 同上 | 412–414 | `startTourSample()`：首页游标落盘 → 编辑器首步 → 关首页气泡 → `openBundledSample()` |
| 同上 | 2871–2890 | 首页挂 `TourOverlay(page:'home')`，接 CTA / 完成 |
| `app/entry/src/main/ets/pages/S2Editor.ets` | 1053–1057 | 编辑器 700ms 后按页排期 |
| 同上 | 2392–2409 | `photoStage.onAreaChange` 写 `tourPhotoRect`（globalPosition + 尺寸） |
| 同上 | 3771–3775 | 编辑器挂 `TourOverlay(page:'editor', photoRect)` |
| `app/entry/src/main/ets/pages/S7Market.ets` | 236 | 新增 `@Param active` |
| 同上 | 287–296 | 市场前台且未完成时 500ms 排期 |
| 同上 | 300–323 | `showTour()`；**配方页签先 `switchKind(0)` 切到胶片**，配置钮才出现 |
| 同上 | 2782–2786 | 市场挂 `TourOverlay(page:'market', configRect)` |
| `app/entry/src/main/ets/pages/MainPage.ets` | 204 | `S7Market({ active: pageVisible && currentTab === 1 })` |
| `engine-ohos/tests/arkts/tour.test.mjs` | 83, 168, 200, 217 | 8 步计数、页面归属、TourFlow、照片/配置锚点断言 |

---

## 3. 真机验收（截图 + bounds）

截图目录：`qa_tmp/`

### 3.1 首页（只出首页步骤）

`qa_tmp/tour-home.jpeg`（1/8）、`qa_tmp/tour-home-step2.jpeg`（2/8）

| 控件 | bounds (px) |
|---|---|
| 1/8 | [1092,379][1149,423] |
| 下一步（1/8） | [893,637][1150,786] |
| 跳过（1/8） | [111,637][327,786] |
| 2/8 | [1092,842][1149,886] |
| 主按钮「用示例照片开始」 | [111,1100][1149,1249] |
| 上一步 / 下一步（2/8） | [650,1289][866,1438] / [893,1289][1150,1438] |

日志：`[TOUR] home show 373.3333333333333x842.6666666666666 step=1/8` → `next page=home idx=0 same=1` → `home onStepChange 1`。

### 3.2 示例照片 → 编辑器（气泡切到编辑器步骤）

`qa_tmp/tour-editor-step3.jpeg`（3/8，照片区挖孔）

| 控件 | bounds (px) |
|---|---|
| 标题「长按照片看原图」 | [111,423][1065,490] |
| 3/8 | [1092,435][1149,479] |
| 跳过 / 下一步 | [111,693][327,842] / [893,693][1150,842] |
| 照片 Image | [55,732][1206,1498] |
| 照片中心挖孔（推导） | [285,924]-[976,1307] |

- 气泡底 842 < 挖孔顶 924，间隔 **82 px（≈24 vp）**。
- 气泡/挖孔与底部胶囊行（y≈2130–2508）交集为 **空**。
- 日志：`[TOUR] editor show … step=3`；3/8→4/8→5/8→6/8→7/8 连续 `next page=editor idx=2..5`。
- 4/8–7/8 气泡：`4/8 [1092,997][1149,1041]`，上一步 `[650,1255][866,1404]`，下一步 `[893,1255][1150,1404]`；无锚点步骤居中偏上，不越底部 96vp。
- 第 7/8（导出）日志：`next page=editor idx=5 same=6` → `editor step 7`。

### 3.3 市场（配置步骤）

`qa_tmp/tour-market-step8.jpeg`（8/8，胶片页签 + 右上配置钮）

| 控件 | bounds (px) |
|---|---|
| 标题「右上角「配置」」 | [111,367][1065,434] |
| 8/8 | [1092,379][1149,423] |
| 跳过 / 完成 | [111,637][327,786] / [893,637][1150,786] |
| 右上配置按钮 | [1071,155][1206,290] |
| 配置挖孔（`marketConfigRect` 推导） | [1064,155]-[1212,303] |

- 气泡顶 367 − 配置钮底 290 = **77 px（≈23 vp）**；挖孔覆盖配置图标。
- 进入市场时当前为「配方」页签，`showTour()` 自动 `switchKind(0)` 切到「胶片」，dump 同时出现 `胶片 ▾ [779,155][1044,290]` 与配置钮，避免锚到「配方 ▾」造成文案错位。
- 点「完成」日志 `[TOUR] next page=market idx=7 same=-1`，`latent_tour` 落盘 `value="true"`。

---

## 4. 门禁

| 门禁 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | **PASS**；tour 14 组断言全过，其它套件全过 |
| `python engine-ohos/scripts/check-ui-compliance.py` | **PASS**；111 个 `.ets`，63 处图标，FAIL 0 / WARN 0 |
| `python engine-ohos/scripts/check-invisibles.py .` | **PASS**，无不可见字符 |
| `python engine-ohos/scripts/check-fr-table.py` | **PASS**；211 个引用，问题 0 |
| `bash engine-ohos/scripts/verify-release.sh … --submit` | 除 `profile type=debug` 外全过；**提审需 release 签名**（本轮未升版本，沿用调试签名） |
| 构建 | `build-hap.sh --app` BUILD SUCCESSFUL；HAP 内 `.spv` 45/45 |

---

## 5. 备注

- 真机合成点击偶发不中（同一坐标有时中、有时不中），已用「重新 dump → 点按钮中心 → 重试」完成验收；不是代码逻辑问题。
- 设备处于「浏览器协同」会话，偶发被系统切后台/重启；验收以日志 + 当帧 dump 为准。
- 市场第 8 步会主动切到「胶片」页签：配方页签没有配置钮，这是让锚点与文案一致的必要行为。
