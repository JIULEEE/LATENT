# report · 0.59.10 真机验收（设备 2NP0224A10015764）

- 日期：2026-11-17
- 安装包：`engine-ohos/dist/LATENT-v0.59.10-device-sign.hap`
  - sha256 `5197ec7792b1f978aff9197f8f2bbf73681ded4ae9a6b0dae00152169bc6976e`
  - 包内 `.spv` 45/45
- 应用版本：设置页显示 `v0.59.10 (5910)`；`bm dump` versionCode=5910

## 0 前置事件：真机被换成市场版

- 开工时 `bm dump -n com.latentfilm.app`：versionCode **5603 / 0.56.3**，
  `installSource=com.huawei.hmsapp.appgallery`，installTime 2026-11-17 14:13。
- 覆盖安装 0.59.10-device-sign 失败：`install sign info inconsistent`；
  改用 `LATENT-v0.56.3-arm64-sign.hap` 也失败：`not trusted app source`
  （发布证书只对 AGC 渠道有效）。
- 期间量到的「测光置灰不生效（opacity=1、点击直接选中）」**是 0.56.3 的旧行为**，作废。
- 经用户确认后卸载市场版并安装 0.59.10 开发包（`uninstall` → `install -r` 成功）。
  数据被清空，App 回到首启流程。

## 1 AGENTS §1.4 首启「使用指南 → 首页」转场（0.59.10）

操作：首启引导页点「跳过」；`hilog -r` 后抓 `MOTION`。

| 事件 | 时间戳 (ms) | 耗时 |
|---|---:|---:|
| `[MOTION] onboarding finish tap` | 1794915165716 | — |
| `[MOTION] exit OnboardingPage start` | 1794915165781 | — |
| `[MOTION] enter MainPage start` | 1794915165782 | — |
| `[MOTION] enter MainPage end` | 1794915166030 | **248 ms** |
| `[MOTION] exit OnboardingPage end` | 1794915166030 | **249 ms** |

- router 同时打印 `pages/MainPage finish inPage transition` / `pages/OnboardingPage finish out page transition`。
- 结论：✅ 首启路径转场 ≥200 ms，纯淡入淡出。

## 2 0.59.2 直出态测光方式置灰

环境：新示例工程（`无胶片`，全默认 → `sourceDirectActive()===true`）。
取样：`snapshot_display` 截图，`平均/中央重点` 药丸区域 `[54,2021][637,2116]`、
`[664,2021][1033,2116]` 的 p50 / p99（RGB）。

| 状态 | 选中药丸盘面 p50 | 未选中文字 p99 | 说明 |
|---|---:|---:|---|
| 直出默认态 | **96** | **70** | 0.35 不透明度：0.35×255+0.65×11≈96；0.35×155+0.65×16≈65 |
| 点「平均」 | — | — | 弹 toast「默认状态直出，改动任一参数后可选测光方式」，选中不变 |
| 曝光补偿 +（2 次） | **255** | **165** | 恢复全不透明（文字 #9BA3A8） |
| 点「平均」 | 平均盘面 **255** | 中央重点 163 | 正常切换 |
| 曝光补偿「归零」 | 平均盘面 **96** | 中央重点 **70** | 重新置灰 |

- 结论：✅ 0.59.2 验收通过（视觉置灰 = 0.35 opacity；点击只解释原因；参数改动后恢复可选）。

## 3 0.59.3 直出内渲染边框（颜色不变）

环境：同一默认直出工程，材料 › 边框，切到 `135 全画幅`。

- 成品区中位色（100×100 采样，各取中位）：
  - 开边框前 `(35,44,64)` → 开后 `(35,43,62)`，**|Δ| 合计 3 DN**
  - 右侧大区 `(44,52,68)` → `(42,51,70)`，**|Δ| 合计 5 DN**
- 边框由直出路径渲染：齿孔 + 片号（`1 A` / `2`）可见；状态行 `sRGB · LIVE 1672`。
- 日期背印（前期 › 背印 › 开关「开」）：片边烤印 `'26  9 28` 直接画在直出画面上（截图 95），
  未回到印相链，画面其余部分颜色不变。
- 结论：✅「无胶片时开边框不再改变画面颜色」「边框与日期直接画在原始画面上」。

## 3.1 0.59.4 / 0.59.5 顺带核对（视觉）

- 照片上的信息/对比/材料提示为磨砂底（截图 63/72 可见），按钮为胶囊形。
- 画布左下角没有胶片类型标签，只剩「原图 / 成品」；材料页卡片上的类型徽标（「彩色负片」）保留。
- 结论：✅（观感项，未做像素级量化）。

## 4 0.59.6 / AGENTS §1.2 说明页分组「!」热区（**不合格**）

页面：设置 › 编辑界面说明。徽标节点 `Column` bounds `[368,685][429,746]`（≈18vp 圆），
代码 `EditorGuidePage.ets:212` 写 `responseRegion({x:-13,y:-13,width:44,height:44})`。

| 点击位置（圆心 (398,715)） | 偏移 | 帮助弹层是否打开 |
|---|---:|---|
| 圆心 | 0 | ✅（两次都开） |
| 正下方 | +40 px ≈ 12 vp | ✅ |
| 正下方 | +60 px ≈ 18 vp | ❌（两次） |
| 正右方 | +60 px ≈ 18 vp | ❌（两次） |
| 正下方 | +75 px ≈ 22 vp（44vp 区边缘） | ❌（两次） |

- 实测有效热区约 **±40 px（≈24vp 见方）**，不是 44×44vp；`responseRegion` 的
  外扩在祖先布局/裁剪边界处被截断。
- 结论：❌ 违反 AGENTS §1.2（可点热区 ≥44×44vp），需修（把徽标放进 ≥44vp 容器，
  而不是只靠 `responseRegion` 外扩）。

### 4.1 0.59.7 徽标收边对比度（rule 21 口径外的真机采样）

- 取样：圆心 (398.5,715.5)，圆内 r≤20px、环带 27–34px、页面底 (200..340,560..640)。
- 盘面 `#080808` vs 页面底 `#0C0C0C` = **1.02:1**（与文档一致：浅/深盘面几乎不提供形状线索）
- 环带中位 `#191919` = 1.11:1（1px 线被抗锯齿摊薄）；环带 90 分位 `#5C5C5C` = **2.93:1**
- rule 21 门槛 2.0：按最亮环像素 2.93 通过；中位 1.11 属 1px 线固有摊薄，
  报告里按「环 vs 底」记录，不改门槛。

## 5 FR-107 退化裁切（0.59.10 复验：原 FAIL 项已修，5% 下界仍是最低档）

1. 默认直出工程 › 前期 › 裁切（`uitest uiInput swipe` 把子行滑到「裁切」）。
2. `uitest uiInput drag 1183 1456 130 780 800`：把右下角手柄拖到左上，裁切框缩成角上小方块。
3. 点「应用裁切」→ 画布被放大成一小块天空。
4. 返回首页再打开该工程：裁切**已持久化**，状态行 **`sRGB · LIVE 140`**（正常 1600）。
   - 对比 0.56.3 上同一操作得到 `LIVE 80`；0.59.10 上为 140。
5. **G1 回归项（历史 FAIL）复验**：裁切页点「重置」→「应用裁切」→ 退出裁切页，
   状态行 **`sRGB · LIVE 1600`**，旧裁切**没有**被写回 ⇒ 历史缺陷「重置→应用写回旧裁切」已修。
6. **下界夹取**：把手柄拖到相反角之外（`drag 1183 1456 40 690`），框停在约 5% 见方的角块；
   `MIN_CROP=0.05` 生效，拖到 0 不可能。1600 预览下的 5% ≈ 80px。

- 结论：✅ FR-107 的历史 FAIL（`w=0.000319` → 渲染 1×1、重置写回旧裁切）已修复；
  合法裁切（≥5%）会持久化，属设计内。**遗留质量项**：5% 裁切在 1600 预览下只有 80–140px，
  放大后很糊；建议评估是否把 UI 下界抬到 10%（`MIN_CROP`/`CROP_MIN` 一处）。

## 6 FR-142 应用内探针自检（stage 1–14）

入口：设置 › 关于 › 高级与诊断 › 引擎诊断 › 「探针自检（stage 1–14）」。
`hilog | grep LatentLog`（19:51:06–07）：

```
probe: stage 1  PASS 资源部署 + 引擎 init · create 137ms · warm 719ms
probe: stage 2  PASS 内置样张解码（prepareImage） · 1600×1067 · 8bit · sdr8
probe: stage 3  PASS 像素预算缩放（scalePrepared） · 800×534
probe: stage 4  PASS 开会话（openSession） · open 26.9ms
probe: stage 5  PASS 整帧渲染（renderSession live） · 800×534 · 230.8ms
probe: stage 6  PASS 重印（renderSession 第二次） · 126.3ms · cache=rendered
probe: stage 7  PASS solve 曝光 · 0.2ms
probe: stage 8  PASS solve 滤镜组 · 0.1ms
probe: stage 9  FAIL 调色快路径（regradeSession） · stage=args status=?
probe: stage 10 PASS 场景宽容度 · lat_ms=71.4
probe: stage 11 PASS 数字中间片 · 800×534 · 2503.29KB
probe: stage 12 PASS JPEG 4:4:4 编码 · 225.8KB
probe: stage 13 PASS 内存审计（memoryReport） · 55.1MB
probe: stage 14 PASS 关会话（closeSession） · ok
probe: summary 13/14 PASS
```

- **根因（已定位）**：`DiagnosticsPage.ets:1053` 传 `grade=[0.5,0.5,0.5,0.5]`（4 个数），
  native `Regrade` 的 `read_grade` 要求 **6 个数**（`napi_init.cpp:1771`），返回
  `stage=args`。探针参数是调色杆从 4→6 之前的旧形态。
- 结论：🟡 13/14；stage 9 属探针自身参数过期，引擎调色快路径本身上午已在编辑链路用过。
  已交修复（诊断页 4→6 参数）。

## 7 已作废/待测清单（更新）

| 项 | 状态 |
|---|---|
| FR-219 source_direct 高光修复 | ✅ 上午已验（bands 241/246/251/253/254/255/255，PNG 探针） |
| 首启转场 | ✅ 249/248 ms（本文 §1） |
| 0.59.2 测光置灰 | ✅（本文 §2） |
| 0.59.3 直出边框 + 日期背印 | ✅ 颜色 |Δ|≤5 DN、日期 `'26  9 28`（本文 §3） |
| 0.59.4 / 0.59.5 视觉 | ✅（本文 §3.1） |
| 0.59.6 徽标热区 | ❌ 0.59.10 实测 ±40px ≈ 24vp（本文 §4）→ **0.59.11 已修并复验通过**（§11） |
| 0.59.7 徽标收边 | 🟡 环 2.93:1（p90），盘 1.02:1，按 rule 21 记 |
| FR-107 退化裁切 | ✅ 历史 FAIL 已修；5% 下界保留（本文 §5） |
| FR-142 探针自检 | ✅ **0.59.11 复验 14/14 PASS**（stage 9 18.1ms cache=hit，§11.2） |
| FR-155 film_bypass | 🟡 线上字段 + UI 锁定已验；像素 A/B 不可构造（本文 §8） |
| FR-172 市场配方 | ✅ **0.59.11 复验**：15/15 缩略图出真图、详情大图正常、0 GetAsset / 0 overscan（§11.3） |

## 8 FR-155 `io.film_bypass`（无胶片直出）

设备 `2NP0224A10015764`、包 0.59.10 / 5910，示例工程（无胶片，全默认）。

1. **线上字段**：直出渲染时 `set_params` 含 `"film_bypass":true`，同一次渲染状态行
   `sRGB · LIVE 1600`，画面为原始照片（§3 中边框/日期直接画在画面上）。
2. **UI 层锁定（本轮新证据）**：无胶片时「前期」的 11 个类别中只有 **颗粒 / 光晕**
   被置灰——`uitest dumpLayout` 读到两个 chip `Column` 的 `opacity=0.350000`，
   其余（曝光/高光阴影/光学/局部…）为 `1.000000`。点颗粒 → `promptAction.showToast`
   弹「需要选择胶片」，面板不切换（截图 `qa_tmp/device-05910/110-grain-toast.jpeg`）。
   代码：`pages/S2Editor.ets#shootCatLocked()`（仅 `noFilm` 时锁 `颗粒`/`光晕`）、
   `pages/S2Editor.ets:5602,6460`（0.35 opacity + toast）。这与
   `model/sourceDirect.ets:109` 的注释一致：「grain / halation / 耦合在 `film_bypass`
   下本来就不跑」。
3. **未执行项（诚实记录）**：原本想用「无胶片下开关颗粒 → 像素不变」做 A/B，
   但 UI 直接禁止该操作，无法在无胶片态构造 grain 非零的输入；**像素级 bypass A/B 未做**。
   替代计划（0.59.11 包上做）：选 film → 颗粒设高 → 切「无」→ 抓 `set_params` 的
   grain 值 + 截图；再把 grain 设 0 → 切「无」→ 同条件截图；若两次下发 grain 值不同
   而像素差 ≤1 DN，即证明旁路跳过 grain。
4. 结论：🟡 引擎旁路字段、直出链路、UI 锁定三者一致；像素 A/B 待补。

## 9 FR-172 市场官方配方缩略图（真机 FAIL → 已修，待 0.59.11 复验）

真机 0.59.10「市场 › 配方」：7 条官方配方中 **6 张缩略图全黑**，仅「半格复古」显示
（还是错的单帧样张）。`hilog` 同时出现：

```
GetAsset failed: /data/storage/el2/.../preset-previews/official_ektar_landscape_..._320x214.jpg
preset_preview fail ... overscan: a 284 x 214 frame is not the 135_half gate's shape (37 x 24)
```

两个独立根因（已交修复代理，代码已落盘）：

| # | 根因 | 修法 | 文件 |
|---|---|---|---|
| 1 | 沙箱**裸路径**直接喂 `Image()`，ArkUI 当 `$rawfile` 资源查找 → 6 张全黑 | 卡片与详情大图补 `file://` 前缀（同文件其它三处早已这么写） | `pages/S7Market.ets:2171,2460` |
| 2 | 135 半格双帧按**单片门** 24:18 裁，引擎要求整幅 37:24，偏差 13.9% 被形状闸拒 | `frameCropRatio` 改走 `frameGateRatio(format, pair)`；`135_half + pair` 走 `pairCanvasRgba` 拼 330×214（1.5421 vs 37/24=1.5417，偏差 0.039%） | `services/presetPreviewService.ets:107-115,284-300` |

顺带：`CACHE_VERSION v1 → v2`（旧缓存自然失配重渲）；`invalidate()` 现在**连盘上文件一起删**
（原来只删内存表，坏图 >1 KB 会被 `disk-hit` 反复命中形成 onError 循环）。
代理验收：`run.sh` 全绿（除 3 条被下表徽标改签名打断的锚点，已交收口代理修）；hvigor
`BUILD SUCCESSFUL` 0 errors；`check-ui-compliance.py` FAIL 0 / WARN 0；SPIR-V 45/45。
真机复验项：6 张卡片出真图、日志不再出现 `overscan ... gate's shape`、缓存名 `..._330x214.jpg`。

## 10 本轮修复两处真机 FAIL（已改代码，0.59.11 待验）

| 项 | 真机现象 | 改法 | 复验判据 |
|---|---|---|---|
| 说明页「!」热区（§4） | 有效热区 ≈±40 px（约 24vp） | `responseRegion` 外扩改为**真实 44×44 Stack**（`GROUP_HELP_HIT = METRICS.touchMin`），18vp 圆作子节点并 `hitTestBehavior(None)`；`Alignment` 参数回填圆心位置 | `dumpLayout` 读到徽标外层 Stack bounds 宽高均 = 44vp；圆心 ±60 px 点击仍开弹层 |
| 探针 stage 9（§6） | 恒 FAIL `stage=args`（4 个数，native 要 6） | `DiagnosticsPage.ets:1056` 改 6 个数 | 探针自检 14/14，stage 9 `PASS ... regradeSession` |

## 11 0.59.11 复验（设备 `2NP0224A10015764`）

- 包：`engine-ohos/dist/LATENT-v0.59.11-device-sign.hap` · 29,639,462 B ·
  sha256 `5f686fdb6ce63b26067210185e2d6cf14e26bf9274175e04c20b980502ac717a`
- 安装：`hdc install -r` 成功；`bm dump` versionCode **5911** / versionName **0.59.11**；
  设置页实测 `v0.59.11 · 5911`（应用数据保留，首页仍有 1 个项目）。
- 包内 `.spv` 45/45；`modules.abc` 命中本轮文案（`这一组干什么` ×3、`整块 44×44 都可点`）。
- **内容提醒**：打包时工作区含另一会话（0.59.12）未提交的 `rawfile/presets/official.json`
  （15 条）与 9 张 `covers/*.jpg`，因此本包的市场已显示 15 条官方配方。功能验证不受影响，
  但版本归属需在提交时区分。

### 11.1 说明页「!」热区（修 §4 的 FAIL）

`uitest dumpLayout`：三处 chip 行/卡片标题/分组标题的徽标，可点祖先均为
**149×149 px** Stack。密度 3.386 px/vp（18vp 圆 = 61px），149 / 3.386 = **44.0 vp**。

首个徽标圆心 (398.5, 756.5)，Stack bounds `[324,682][473,831]`：

| 点击偏移 | 坐标 | 间距 | 弹层打开 |
|---|---|---:|---|
| 圆心 | (398,757) | 0 | ✅ |
| 正下方 | (398,815) | +58 px | ✅ |
| 正下方 | (398,837) | +80 px（框外 6px） | ❌ |
| 正右方 | (470,757) | +71 px | ✅ |
| 正右方 | (483,757) | +85 px（框外 10px） | ❌ |

- 判定：✅ 真实热区 44×44vp（旧版 ±40px≈24vp 的失败已消失）；
  `responseRegion` 外扩被父 Row 裁剪的问题不再存在。

### 11.2 探针自检 stage 1–14

`hilog -T LatentLog`（20:08:10–11）：

```
probe: stage 9  PASS 调色快路径（regradeSession） · 18.1ms · cache=hit
probe: stage 11 PASS 数字中间片 · 800×534 · 2503.291KB
probe: stage 12 PASS JPEG 4:4:4 编码 · 225.8KB
probe: stage 13 PASS 内存审计 · 55.1MB
probe: summary 14/14 PASS
```

- 其余：create 101ms / warm 685ms / render live 205.5ms / 重印 118.7ms cache=rendered /
  solve 1.1ms / 0.5ms / latitude 46.9ms。✅ 14/14。

### 11.3 市场官方配方缩略图（修 §9 的 FAIL）

市场 › 配方，等待 15 张预览渲完（约 20 s）：

- 截图 `qa_tmp/device-05910/121-presets.jpeg`：首屏可见的 8 张卡片**全部是真实渲染图**
  （Portra 人像 / Gold 日常 / Ektar 风景 / Tri-X 街拍 / 800T 夜景 / 半格复古 / Velvia / Kodachrome），
  半格复古显示左右两格拼版，不再空白。
- 磁盘缓存（`.../haps/latent/files/preset-previews/`，全部 20:05 生成）：目录共 **16 个文件**
  = 15 条配方各一张 + 1 张 `_fallback.jpg`。其中 11 张 `320x214`，3 张按片门比例
  （`228x233` / `188x224` / `115x220`），1 张半格 `official_half_frame_retro_..._338x312.jpg`
  （引擎返回的整幅尺寸，画面里左右两格 + 齿孔边框均可见，不再出现形状闸拒绝）。
  逐 id 落盘即证明 15 条都渲染成功（失败会退 `_fallback.jpg` 或不写文件）。
- 详情大图（`S7Market.ets:2460` 的 `file://`）：点 Tri-X 卡片 → 大图正常显示（截图 `122-preset-detail.jpeg`）。
- 错误计数（当前 hilog 缓冲）：`GetAsset failed` **0**、`gate's shape` **0**、`preset_preview fail` **0**。
- 判定：✅ 两个根因均已消除。

### 11.4 FR-155 补充（同一包）

0.59.11 未改旁路代码；真机继续验证了「无胶片 → 颗粒/光晕 chip 0.35 + toast」的 UI 锁定。
线上字段实测：Portra 400 时 `grain_active=true / grain_amount=1.0 / film_bypass=false`；
切「无」后 `grain_active=false / grain_amount=0.0 / film_bypass=true / source_direct=true`。
即 App 在无胶片时会主动把颗粒置 0，无法构造「grain 非零 + bypass」的像素 A/B；
引擎侧旁路仍以 `qa_tmp/film_bypass/report.md` 的宿主数据为准。
