# 135 半格双帧（half-frame pair）可行性调研

调研范围：`engine-ohos/upstream/engine` + `app/entry/src/main/ets`。只读，未改任何代码。
一句话结论：**引擎已经完整支持 pair（Vulkan + Metal 都有），App 侧一个键都没接**；难点不在引擎，而在「送进去的那张图必须是 37:24 的两格拼版图」。

## 0 速览

| 问题 | 结论 |
|---|---|
| 引擎是否支持 | 支持，`overscan_pair` 已在 schema，布局/双窗/逐窗背印/geometry_json 全有；仅允许 `135_half` |
| 是否需要改引擎 | **不需要**（单图双窗、两张拼一格都不需要） |
| App 是否已接 | **未接**。`app/entry/src/main/ets` 里 `overscan_pair` 只出现在 `frameParams.ets:10-11` 的"未暴露"注释里 |
| `135_half` 是否已有 | 有，但只是**单窗**半格（`frameParams.ets:83`，卡片第 2 张） |
| 主要工作量 | 拼版图（compose）+ 比例（ratio）+ 预览服务 + UI 开关 |
| 推荐 | 先做 A 档「同一张照片印两格」，B 档「两张不同照片」等 A 真机验过再说 |

## 1 引擎侧

### 1.1 `overscan_pair` 注册

| 项 | 值 | 证据 |
|---|---|---|
| 类型 | `B`（bool） | `engine-ohos/upstream/engine/src/core/params.cpp:186` |
| 分组/层 | `SHOOT`（曝光层，改动需重开发负片） | 同上 |
| 默认 | `false` | 同上（`has_range=false, live=false`） |
| wire path | `film_render.overscan.pair` | 同上 |
| getter | `if (path == "film_render.overscan.pair") return &p.film_render.overscan.pair;` | `params.cpp:313` |
| 结构体 | `bool pair = false;`（注释：输入自带两张，第二张沿片前进 19.00 mm） | `engine-ohos/upstream/engine/src/core/params.hpp:215`（结构 184-217） |
| 同族第二帧日期 | `std::string text_b;` | `params.hpp:224`（结构 222-240），注册 `params.cpp:187` |

`live=false` ⇒ 写这个键不能就地生效，必须重建（App 的 frame 提交本来就走重建链，`EditorVM.ets:2810 frameJsonForSession()`）。
App 直接 `setSessionParams(token, json)` 即可，**napi 不用动**。

### 1.2 双窗几何（数值全在这）

| 量 | 公式 | 证据 |
|---|---|---|
| 片门长边（含前进量） | `along + 19 = 18 + 19 = 37 mm` | `engine-ohos/upstream/engine/src/pipeline/overscan.cpp:481-488`（`kPairAdvanceMM=19.0` 在 `:77`） |
| pair 合法性 | 格式必须是 `135_half`，否则报 `"a pair is two half frames; overscan_pair needs overscan_format = 135_half"` | `overscan.cpp:527-530` |
| 画幅形状校验 | `gate_long=37, gate_short=24`；要求 `|max(w,h)/min(w,h) / (37/24) - 1| <= 0.05`，**不分横竖** | `overscan.cpp:532-545` |
| 胶片走向 | 比较 `img_w` 与 `fmt->across(24)` 谁更接近；相等/方形走横向 | `overscan.cpp:547-552` |
| pair 分支 | `L.pair_adv=19; L.gate_along -= 19` ⇒ 单窗 **18 mm**，`gate_across=24 mm` | `overscan.cpp:556-562` |
| 像素尺 | `px = gate_long_mm(37) / long_edge`（pair 时自动 37） | `engine-ohos/upstream/engine/src/pipeline/pipeline.cpp:121`、`:2162` |
| 画布尺寸 | `along_px = 输入长边px + 2*m_px`（pair 的画布自然变长 37 mm） | `overscan.cpp:621-645` |

**单窗/双窗的分叉点只有三处**，没有第二套代码路径：
1. 布局 `overscan.cpp:556-562`（`gate_along -= 19`）；
2. 参数上传 `overscan.cpp:834` `P[P_PAIR_ADV] = float(L.pair_adv)`；
3. 画布 kernel `engine-ohos/upstream/engine/src/shaders/vulkan/spk_overscan_canvas.comp:187-193`：`st.x` 越过第一格中点后 `sg.x -= 19`（只移 gate SDF），而**采样坐标 `fx/fy` 仍用 `st.x`**（`:195-206`）⇒ 第二窗看到的是输入图沿片方向的**第二段 18 mm**，不是第一段的复制。
   Metal 同款：`engine-ohos/upstream/engine/src/shaders/overscan.metal:34,162-165`。

### 1.3 逐窗背印

| 行为 | 证据 |
|---|---|
| 边码/片边字放**外侧页边**，`between()` 用 `gs+gw+pair_adv+gap/2`（第二格之后），**不占两窗之间那 1 mm 缝** | `overscan.cpp:2118-2124`（`gap` 计算 `:2094`） |
| 第一格日期照旧画在 gate 内角 | `overscan.cpp:2126-2160`（`135_half` 的 `turned` 判据 `:2146`） |
| 第二格日期：`second.gate_s0 += pair_adv`，用 `date_imprint_text_b`，且**清掉 data 行**（数据行只画一次） | `overscan.cpp:2304-2334` |
| `text_b` 为空 ⇒ 第二格**没有日期**（默认就是空） | `params.hpp:224` + `:2316` 判空 |
| 无边框只有日期（`date_only`）时的 pair：按两张 18×24 各自排版 | `overscan.cpp:2304-2322`（`bare_pair`） |

### 1.4 `overscan_canvas` 与 `overscan_pair` 互斥吗？

**不互斥，也不存在 `overscan_canvas` 这个参数。** `overscan_canvas` 是 shader kernel 名（`vulkan_gpu.cpp:99`、`shaders/vulkan/spk_overscan_canvas.comp`），所有边框渲染（单窗/双窗）都走它。
真正的互斥只有一条：`pair=true` 必须配 `overscan_format="135_half"`（`overscan.cpp:527-530`）。
`pair=true` + `overscan_active=false` 是合法的（只影响日期排版，走 `bare_pair`），但不会有胶片窗。

## 2 约束：送进来的画幅

### 2.1 形状要求

- 单窗 `135_half`：`long/short = 24/18 = 1.3333`（±5%），横竖都收 —— 这就是现在 App 的 `frameRatio()` 返回 `1/0.75 = 1.3333` 的原因（`filmPreviewService.ets:508-516`）。
- **pair：`long/short = 37/24 = 1.5417`（±5%）**，横送 37×24、竖送 24×37 都收。所以「按 1/ratio 竖送」这条经验在 pair 下变成「按 37:24（或 24:37）送」。
- 输入图沿片方向被切成 `[0,18mm] 第一格 | 18–19mm 缝 | [19,37mm] 第二格`（kernel `:195-206`）⇒ **必须是拼好的两格图，不能整图复制**。

### 2.2 两张图还是同一张复制两窗

| 方案 | 引擎侧 | App 侧 |
|---|---|---|
| 同一张印两格 | 合法：把「裁到 24:18 的半格」拼两次，中间留 1 mm（37 mm 的 1/37 ≈ 2.7%），得到 37:24 | 需新增 CPU 拼版函数（`cropPrepared` 同款，纯 RGBA 搬运，见 `filmPreviewService.ets:519-552`） |
| 两张不同照片 | **API 不支持两路输入**：`spk_open_session` / `openSession(rgba,w,h,paramsJson,logPath)` 只有一份 RGBA（`app/entry/src/main/cpp/napi_init.cpp:435`、`:643`；`openSessionLinear(token,...)` `:743`；`g_prepared` 单 token `:761`） | 仍可做：App 端先把两张各自处理/裁切，拼成一张 37:24 再送。引擎侧**无需改动** |
| 逐格测光/宽容度 | 已支持：`scene_latitude_split` + `b_*`（`params.hpp:300-311`） | 未接（App 目前不写这些键） |

### 2.3 坑

- **16bit 源**：`EditorVM.ets:2871-2876` 对 16bit 直接跳过裁切（"已按原画幅继续"）。pair 若不拼版，形状不符会被引擎整段拒（`overscan.cpp:532-545`）。A 档必须显式处理：16bit 时禁用 pair 并提示，或补一条 16bit 拼版路径（native float 缓冲，工作量大）。
- **几何**：`node_overscan` 把裁过的图**拉伸回整张 frame**（`overscan.cpp:2245-2252`），所以裁切/旋转是「整张拼版图」的，不是每格独立的。A 档没问题；B 档两张图各自的构图只能 App 端预变换。
- **画幅比例 5% 容差**：37:24 若做成 1.50（36:24），引擎仍收，但 `gate_along = 36-19 = 17mm`，两格会窄 1 mm，片边字位置跟着偏 —— 拼版必须按 37 精确算。

## 3 App 侧接线点

| # | 文件 | 现状 | 要改什么 | 约行数 |
|---|---|---|---|---|
| 1 | `app/entry/src/main/ets/model/frameParams.ets` | `FrameKey` 18 键（`:16-44`）、`FrameParams`（`:46-79`）、`NEUTRAL_FRAME`（`:95-114`）都没有 pair | `FrameKey`+1、`FrameParams`+1、`NEUTRAL`+1、`normalizeFrame`（`:246-268`）+1、`sameFrame`（`:270-287`）+1、`frameDelta`（`:310-359`）+1、`frameJson`（`:370-380`）+1 | ~25 |
| 2 | 同上 | `frameRatioFor()` 返回 `across/along`（`:124-127`） | 新增 `frameGateRatio(format, pair)`：pair 返回 `24/37`；**不要**直接改 `frameRatioFor`（其余 4 处单窗调用会一起变） | ~12 |
| 3 | `app/entry/src/main/ets/model/types.ets` | `RenderParams` 只有 `overscan_active/format`（`:99-104`） | +`overscan_pair?: boolean`（预览服务要用） | ~2 |
| 4 | `app/entry/src/main/ets/viewmodels/EditorVM.ets` | `gateAspect()`（`:2822-2830`）、`prepareBorderFrame()`（`:2844-2930`，`aspect` 在 `:2864`）、`geometryAspect()`（`:2050`） | 3 处比例改走 `frameGateRatio(..., this.frame.overscan_pair)`；`prepareBorderFrame` 加拼版分支（`tilePairPrepared` ~45 行）+ 16bit 守卫 | ~60 |
| 5 | `app/entry/src/main/ets/services/filmPreviewService.ets` | `frameRatio(id)`（`:508-516`）、`cropPrepared`（`:519-552`）、frame 分支（`:285`）、会话参数（`:343-346`） | 比例 + 拼版 + `params.overscan_pair=true`；`revOf`/cache key 加 pair（`:445` 一带），否则切开关看到旧图 | ~55 |
| 6 | `app/entry/src/main/ets/services/marketPreviewService.ets` | `frameCropRatio`（`:468-474`）、frame 分支（`:202`）、参数（`:352-355`） | 同上（市场卡片预览） | ~40 |
| 7 | `app/entry/src/main/ets/services/sampleMatrixService.ets` | `frameRatio`（`:251-258`）、`cropToFrame`（`:260-261`）、参数（`:385-389`） | 同上（样张矩阵） | ~35 |
| 8 | `app/entry/src/main/ets/pages/S2Editor.ets` | 边框行 `frameDeck()`（`:4975-5105`）、`orderedFrames()`（`:3667-3683`）、`gateMmText()`（`:2322-2329`）、背印格式卡 `imprintFormats()`（`:6242-6250`） | 双格开关/徽章、`gateMmText` 显示 24×37、把 `135_half` 加进背印格式卡 | ~60 |

合计 **8 个文件、约 290 行**（不含文档与测试）。

## 4 UI：放哪

| 方案 | 可行性 | 评价 |
|---|---|---|
| 材料 → 边框卡片行加第 11 张「135 半格 ×2」 | 可行但**有 id 陷阱**：卡片 id 直接当 `overscan_format` 用（`S2Editor.ets:5077`、`filmPreviewService.ets:345`），引擎只认 `135_half`（`overscan.cpp:527-530`） | 需要合成 id + `frameEngineFormat(id)` 翻译，且 4 处调用点都要过翻译；封面图要新画 |
| 边框卡片行**不加卡**，135_half 卡片点开后详情/背印面板里加「双格」开关 | 可行，改动最小 | **推荐**。语义也对：pair 是「同一片门曝两次」，不是第 11 种片门 |
| 前期 → 构图 族（`SHOOT_CATEGORIES`，`shootCategories.ets:33-47`） | 技术可行，但 pair 改的是片门形状/裁切比例，放「裁切」旁边会和 `geometry` 的裁切手柄打架 | 不推荐；至少不该和 135_half 的裁切比例分家 |

缩略图/预览：**不需要新增 `filmPreviewService` 的 mode**。现成 `mode='frame'` 已按 `id` 渲一张（`filmPreviewService.ets:285,343-346`），只要在该 mode 里加 pair 拼版 + 参数即可；`setSource()` 的 `sourceTag`/`revOf` 需把 pair 计入缓存键。

## 5 工作量

| 档 | 内容 | 人数×天 | 风险 |
|---|---|---|---|
| **A. 单图双窗**（同一张照片印两格） | 参数 2 键 + 比例 + 4 个预览/裁切点拼版 + 1 个 UI 开关 + 文档/测试 | 1 人 × **4 天**（含真机验收） | 中：拼版 1 mm 缝与 37:24 精度；16bit 源需显式降级；预览缓存键；出图（`exportJpeg` 走同一 token，`EditorVM.ets:3106`，无需改但必须验） |
| **B. 两张不同照片拼一格** | A 的全部 + 第二张图选择/裁切 UI + 拼版服务 + 工程持久化 + 每格独立几何（App 端预变换）+ 逐格测光（`scene_latitude_split`） | 2 人 × **7-9 天**（≈15-18 人天） | 高：单 session 单 prepared 是硬约束（`napi_init.cpp:435`）；两张 12MP + 16bit 内存；两张各自裁切/旋转只能 App 侧做，和现有 geometry/裁切手柄语义冲突；UX 未定义（哪张是第 1/2 格、日期 text_b 怎么填） |

## 6 结论

1. **先做 A 档**。引擎零改动，App 约 8 文件 / 290 行，4 人天可到真机验收；它能把「pair 键 + 拼版 + 比例 + 预览」整条链路先跑通，B 档绝大部分复用。
2. **B 档后置**。等 A 在真机验过（`doc/05-开发文档/40-M7g-边框与背印UI计划.md:127` 也是这个口径：「v1 不要 pair，等边框主体在真机验过」），且必须先定 UX（第二张图入口、每格几何归谁）。
3. UI 走**开关**不走第 11 张卡，避免 id 与 `overscan_format` 的耦合。
4. 若只做 A，`date_imprint_text_b` 可先不接（第二格无日期），等 B 档再一起做；`scene_latitude_split` 同理。

---

- 推荐档位：**A 档（单图双窗，同一张照片印两格）**，B 档（两张不同照片）后置。
- 涉及文件数：**8 个 App 文件**（+ `doc/05-开发文档/40`、`45-FR实现对照表` 同步；引擎 0 个）。
- 工作量：**A 档 1 人 × 4 天（约 290 行）**；B 档约 15-18 人天。
- 最大风险：**送进引擎的拼版图必须精确 37:24 且两格各 18 mm、中间 1 mm 缝**——只把整图复制两窗会得到错位窗与错位片边字；其次是 16bit 源当前整段跳过裁切，pair 会被引擎直接拒渲染。
- 是否需要引擎改动：**不需要**（pair/双窗/逐窗背印/`text_b`/`scene_latitude_split` 均已实现，Vulkan 与 Metal 都有）。
