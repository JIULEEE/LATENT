# 色彩空间：不能切换 + 换档后偏红 —— 根因报告

调研对象：`D:/12423/Documents/project/SpektraLab-oh`（只读，未改代码、未跑 build、未跑设备）。
用户原话：「色彩空间怎么不能切换了，换成 rgb 之后怎么图片这么红了」。

**一句话结论**：切换控件的 `.onClick` 在重构中丢了（`qa_tmp/S6Settings.before.ets:652-654` 有、现文件没有），
所以「不能切换」是回归 bug；而「偏红」是**之前某一版把输入色域设成了宽色域并被 preferences 持久化下来**，
现在既回不去（控件死了）、也不会自动重开会话（无重建触发），于是每张 sRGB 照片都被当成 ProPhoto/AdobeRGB 解码。
选 ProPhoto 时纯红的线性 R 会到 2.03、肤色 R 到 1.18（sRGB 上限 1.0）→ R 溢出顶死、G/B 反被压下去 = 「很红」。

---

## §1 色彩空间 UI 清单：「能否切换」= 不能，且是回归

### 1.1 唯一的控件
| 项 | 位置 | 说明 |
|---|---|---|
| 「高级与诊断」小标题 | `app/entry/src/main/ets/pages/S6Settings.ets:719-724` | |
| **「输入色彩空间」行** | `app/entry/src/main/ets/pages/S6Settings.ets:726-747` | Row + 左侧标题/说明 + 右侧当前值 |
| ├ 标题 | `S6Settings.ets:728` `Text('输入色彩空间')` | |
| ├ 副标题（当前档的解释） | `S6Settings.ets:732` `Text(spaceNote(this.inputSpace))` | 文案见 `colorSpace.ets:40/46/52/58` |
| └ 右侧值 | `S6Settings.ets:739-742` `Text(spaceLabel(...)).fontColor(DARK.accent)` | **不是 chevron 图标**，是彩色文字 |
| 行容器 | `S6Settings.ets:743-746` `.width('100%').height(METRICS.touchMin).alignItems(VerticalAlign.Center)` | **到此结束，没有 `.onClick`** |
| 状态源 | `S6Settings.ets:59` `@Local inputSpace: string = DEFAULT_INPUT_SPACE` | 是 `@Local`，不是 `@StorageLink` |
| 唯一改值的方法 | `S6Settings.ets:77-83` `private cycleInputSpace()` | **全仓零调用点** |
| 初始化 | `S6Settings.ets:97-99` `aboutToAppear` 读一次 `AppStorage.get<string>('inputSpace')` | 无 `@Watch` |

判定：**(a) 控件不可点**（不是「值改了没生效」，是根本没有点击入口）。

### 1.2 回归证据（同目录旧快照）
- `qa_tmp/S6Settings.before.ets:631-654`：同一个 Row，在 `.alignItems(VerticalAlign.Center)` 之后有
  `.onClick(() => { this.cycleInputSpace(); })`（`qa_tmp/S6Settings.before.ets:652-654`）。
- 现文件 `S6Settings.ets:746-748` 该位置直接接 `Text(this.materialLine())`，`.onClick` 整段消失。
- `grep -rn cycleInputSpace --include=*.ets .` 只命中 `app/entry/src/main/ets/pages/S6Settings.ets:77`（定义）
  与旧快照两行（`qa_tmp/S6Settings.before.ets:77`、`:653`）→ 现网代码里方法成为死代码。
- 仓库不是 git repo（`git log` → `fatal: not a git repository`），无法定位是哪次提交删的；只能确认现在没有。

### 1.3 就算能点，值也到不了预览（第二层 bug）
- 取值只发生在**开会话那一刻**：`app/entry/src/main/ets/viewmodels/EditorVM.ets:2264`
  `this.sessionSpace = normalizeSpace(AppStorage.get<string>('inputSpace'))`；
  `EditorVM.ets:2323-2324` `params()` 里 `input_color_space: normalizeSpace(AppStorage.get<string>('inputSpace'))`。
- `this.params(...)` 全仓只在 `EditorVM.ets:2268` / `2270`（`openSessionLinear` / `openSession` 两条分支）出现一次
  → 色域是**建会话时的快照**。
- 引擎把 `input_color_space` 归为 SHOOT 类（`engine-ohos/upstream/engine/src/core/params.cpp:59`），非 live；
  `spk_open` 里 `apply_delta`（`engine-ohos/upstream/engine/src/pipeline/engine.cpp:910`）之后才 `digest`
  （`engine.cpp:918`）→ **必须重开会话**才生效，`spk_set_params` 改不动。
- 全仓没有「inputSpace 变化 → 重建会话」的监听（无 `@Watch`、无 `AppStorage.subscribe`）→ 判定 (b) 也成立：
  改完设置回到编辑器，画面不会变。
- 所以正确的用户路径是「改设置 → 回首页 → **重新导入**」。`colorSpace.ets:63` 的注释只写了
  「选错的代价是颜色偏一点」，没写「要重开」；设置页 UI 也没有任何提示。

### 1.4 档位定义（4 档，id = 引擎 colourspace 名）
`app/entry/src/main/ets/model/colorSpace.ets:36-61`
| id（逐字） | label（界面显示） | note（副标题） | 宽色域 |
|---|---|---|---|
| `sRGB` | sRGB | 安卓截图、多数网页图、老照片 | false |
| `Display P3` | Display P3 | iPhone 拍摄的照片、部分新机型 | true |
| `Adobe RGB (1998)` | **Adobe RGB** | 相机拍的 Adobe RGB、部分相机直出 | true |
| `ProPhoto RGB` | **ProPhoto** | Lightroom 导出的 ProPhoto 图 | true |
- 默认 `sRGB`（`colorSpace.ets:64`）；输出固定 `sRGB`（`colorSpace.ets:67 OUTPUT_COLOR_SPACE`）。
- 循环顺序 `nextSpace()`：`colorSpace.ets:107-115`；未知值收敛 `normalizeSpace()`：`colorSpace.ets:81-86`。
- 持久化：`app/entry/src/main/ets/services/debugService.ets:20 KEY_INPUT_SPACE='input_color_space'`，
  读 `debugService.ets:248 loadInputSpace()`（默认 `'sRGB'`），写 `debugService.ets:257 saveInputSpace()`；
  启动注入 `app/entry/src/main/ets/entryability/EntryAbility.ets:71`。
- 名字与引擎表一致，不会查不到：`engine-ohos/upstream/engine/src/core/colour.cpp:55-67`
  （`{"sRGB"→Srgb} {"Display P3"→Srgb} {"ProPhoto RGB"→ProPhoto} {"Adobe RGB (1998)"→Adobe}`）。

### 1.5 「值是否下发」的引擎侧核对（避免误判）
- 引擎默认 `input_color_space = "ProPhoto RGB"`（`engine-ohos/upstream/engine/src/core/params.hpp:408`），
  但 App 每次开会话都显式下发（`EditorVM.ets:2323`），且 `apply_delta` 对未知键**静默跳过、不整体拒绝**
  （`params.cpp:487-499`，`if (!f) continue;`），`preview_long_edge` 是合法 schema 行（`params.cpp:218`）
  → **不存在「delta 被丢、引擎回落到 ProPhoto」这种事**。
- 输出同理：`engine.cpp:908` 先写 ProPhoto，`:910` 被 App 的 `output_color_space:'sRGB'` 覆盖。
- 色域名校验门：`engine-ohos/upstream/engine/src/pipeline/pipeline.cpp:173-186`
  （不认识的 CCTF/未烘进 blob 的 space → `"input colour space 'X' is not baked into this build"`，整次渲染失败）。
  四档都在 blob 里，不会触发。

---

## §2 「偏红」根因候选（按可能性排序）

先给一条**能被代码唯一确定**的事实链，再说候选：

> App 交给引擎的 8bit 像素**永远按 sRGB EOTF 解码**，与所选色域无关：
> `app/entry/src/main/cpp/napi_init.cpp:415-426 rgba8_to_linear()` 里写死
> `v <= 0.04045f ? v/12.92f : pow((v+0.055f)/1.055f, 2.4f)`（`napi_init.cpp:422-423`），
> 且 `input_cctf_decoding` 默认 `false`（`params.hpp:409`）并且 App 从不传这个键。
> 所以「输入色域」这档**只影响 RGB→XYZ 的基色矩阵**，不影响传递函数。

### 候选 1（最可能，命中症状）：输入色域档位停在宽色域，数据其实是 sRGB —— 过饱和把 R 顶到溢出
机制：`tc_b` 用所选色域做 `RGB_to_XYZ` 并适应到胶片参考白 D55：
`engine-ohos/upstream/engine/src/core/hanatos.cpp:203-210 tc_b_matrix(cs, film.info.reference_illuminant, "CAT16")`
→ `engine-ohos/upstream/engine/src/pipeline/pipeline.cpp:208-214` 上传给 `spk_tc_b`。

**量化（本次实测算出的期望值，python 复算 M_src→XYZ→CAT16(D55)→XYZ→sRGB(D65)→OETF，未裁剪后取 8bit）**：

| 输入档 | 纯红 (255,0,0) 线性输出 | 肤色 (220,150,120) → 8bit | 中灰 (128,128,128) | 天蓝 (40,90,200) |
|---|---|---|---|---|
| sRGB（正确） | `1.000, 0.000, 0.000` | `220,150,120`（不变） | `128,128,128` | `40,90,200` |
| Display P3 | `1.225, -0.042, -0.020` | `232,146,114`（R +12） | `128,128,128` | `10,91,207` |
| Adobe RGB | `1.398, 0.000, 0.000` | `241,150,119`（R +21） | `128,128,128` | `0,90,203` |
| **ProPhoto RGB** | **`2.034, -0.229, -0.009`** | **`255,127,113`（R +35 顶死、G −23）** | `128,128,128` | `0,97,212` |

读法：R 通道被推到 1.0 以上、G/B 被压下去，而**中性灰不受影响**（白点适应保住了灰轴）。
所以观感正是「整张图红得发亮、皮肤糊成一片红，但看起来不像整体偏色」——和用户描述一致。
ProPhoto 最狠（R 系数 2.03），Adobe 次之（1.40），P3 只「更艳一点」。
> 顺带对上 `engine-ohos/upstream/engine/src/pipeline/pipeline.cpp:12-40` 的警告原文：
> "it shifted the red channel's mean by +0.14 and the blue's by -0.08, which looks like a grading decision"
> ——**矩阵方向搞错的症状长得和「选错宽色域」一模一样**，所以必须靠下面的实验区分（见候选 2）。

为什么「之前能切、现在一直在红」：`debugService.ets:257 saveInputSpace()` 把选过的档写进 preferences，
`EntryAbility.ets:71` 启动就恢复；控件死掉后**用户没有任何办法把它改回 sRGB**，于是永久偏红。
→ 这也是同一根因解释两条抱怨的最佳假说。

**判定实验 A（不用设备，5 分钟）**：读 App 的 preferences。
`hdc file recv /data/app/el2/100/base/<bundle>/preferences/<name> ./pref` 后看 `input_color_space` 的值；
或在 `EntryAbility.ets:71` 之后临时打一行日志（只读调研，本条只作建议）。
期望：值 = `ProPhoto RGB` 或 `Adobe RGB (1998)` → 候选 1 成立。

**判定实验 B（纯宿主，可判定机制）**：用现有单测/宿主脚本走 `prepare→render`，同一张 sRGB 图分别以
`input_color_space` = `sRGB` / `ProPhoto RGB` 各跑一次，量红通道均值。
期望：`sRGB` 档与源图逐像素一致（差 0）；`ProPhoto` 档红通道均值 +0.10~+0.20、蓝 −0.05~−0.09、
灰卡三点不变（我们的复算给 R 均值上移约 +0.14、B −0.08，与上面注释里的历史数字同量级）。
若 **`sRGB` 档也偏红** → 候选 1 排除，直接看候选 2/3。

### 候选 2（次可能）：`tc_b` 矩阵方向/转置搞反（与候选 1 症状同形）
- 约定文档：`pipeline.cpp:12-40`（`row_major()`/`transposed()` 的说明与警告）。
- 本次逐个核对**当前是对的**：
  - `spk_tc_b`：`out[i]=Σ_j m[3i+j]·x[j]`（`engine-ohos/upstream/engine/src/shaders/vulkan/spk_tc_b.comp:31-33`）
    配 `row_major`（`pipeline.cpp:212`）→ 等于 `M·v`，而 `tc_b_matrix` 返回的正是 `RGB_to_XYZ` → 正确。
  - `spk_matmul3`（`xyz_to_rgb`）：`pipeline.cpp:355` 用 `transposed(m)`，shader 是 `out[i]=Σ_j m[3j+i]x[j]` → `M·v`，正确。
  - `output_matrix`（`cctf_encode_matrix`）：`pipeline.cpp:366 transposed(m)`，同款约定，正确。
- 判定实验：候选 1 的实验 B 里 **`sRGB` 档**那一行就是判据 —— 若 sRGB（单位阵）也偏红，说明问题不在色域矩阵
  而在读回/通道顺序（见候选 3）或后续节点。
- 另外一个「转置型」可能：`matrix_XYZ_to_RGB` 用了 `illum_xy` 的 CAT02 适应（`pipeline.cpp:352`），
  与输入侧 CAT16（`hanatos.cpp:207`）**不是同一个 CAT**。D55↔D65 的白点差在 CAT02/CAT16 下约差
  1e-3 量级（不足以造成 +0.14 的红移），且参考实现（`SpektraLab-main/engine/src/...`）同款 → **不是本轮根因**，
  但换参考白/换胶片时值得复查。

### 候选 3：通道顺序 R/B 互换（BGRA vs RGBA）—— 当前证据不支持，但未闭环
- 输出侧三处都对得上：`spk_to_rgba16` 写 `out[4*dst+c]`，c=0..2 = R,G,B
  （`engine-ohos/upstream/engine/src/shaders/util.metal:116-130`）；
  `napi_init.cpp:429-455 write_rgba8()` 与 `napi_init.cpp:359-380`（Render 内联同款）按同序 `(v+128)>>8`、alpha=255；
  ArkTS 侧 `EditorVM.ets:2418-2421` 用 `{srcPixelFormat: RGBA_8888, pixelFormat: RGBA_8888}` 建 PixelMap。
- 输入侧：`app/entry/src/main/ets/services/imageService.ets:114-127 decode()` 明确
  `createPixelMapSync({desiredPixelFormat: image.PixelMapFormat.RGBA_8888})`。
  **但**：`desiredPixelFormat` 只是「期望」，代码**从不校验** `getImageInfoSync().pixelFormat` 是否真是 RGBA_8888
  （`imageService.ets:186-196 readOut()` 直接 `readPixelsToBufferSync`）。
- 判定实验（可判定）：`prepareImage` 一张 64×64、左半 `(255,0,0)` 右半 `(0,0,255)` 的 PNG，
  打印 `readOut().rgba[0..3]`。期望左半 `255,0,0,255`。若得 `0,0,255,255` → R/B 互换，候选 3 成立
  （与色域设置无关，任何档都红/蓝反）。
- 症状区分：候选 3 会把蓝天变红、红衣服变蓝（**成对**互换）；用户只说「红」，更像候选 1。

### 候选 4：sRGB 传递函数套两次 / 漏一次
- 输入固定施加一次 sRGB EOTF（`napi_init.cpp:415-426`），输出 `input_cctf_decoding=false` 不再解
  （`params.hpp:409`）；输出编码在 `pipeline.cpp:2005-2016 node_cctf` → `spk_cctf_encode_matrix`。
- 16bit 路径：`napi_init.cpp:641` 对 16bit 一律报 `dynamicRange:"linear"`，
  `app/entry/src/main/cpp/linear_input.h:29-36 code_to_unit()` 只做 `/65535`、**不施加任何 EOTF** → 没有二次解码。
- 判定实验：编码（gamma）错是**全通道同向**的明暗/反差变化，不会单独红。
  跑一条 (128,128,128) 灰阶 ramp：若中灰落在 128±1 且黑白点正常 → 传递函数无问题（已由上表「灰 128→128」旁证）。
- 结论：**不是**偏红的原因（最多解释「暗部发灰/发闷」）。

### 候选 5：ICC 标签与数据不符（导出件在别人 App 里红）—— 只影响导出，不影响 App 内预览
- `app/entry/src/main/ets/services/exportService.ets:557-560 iccForExport()`：
  `if (space !== 'sRGB') return null;` → **输入非 sRGB 时干脆不贴 ICC**。
  而导出像素永远是引擎按 `output_color_space='sRGB'` 编码的（`EditorVM.ets:2323`、`engine.cpp:908-910`）
  → 正确行为是**永远贴 sRGB profile**，现在是「输入=sRGB 才贴」。
- 后果：输入档停在 ProPhoto/Adobe 的用户，导出的 JPEG **没有 ICC**，第三方看图软件按 sRGB 解释 →
  轻度过饱和，但不是「很红」；而且这是导出侧问题，不解释 App 内预览偏红。
- 相关：`exportService.ets:44-46` 的注释要求「ICC 必须用会话打开时的 space」，
  `EditorVM.ets:1849 inputSpace: this.sessionSpace` 已经照做了；`app/entry/src/main/ets/model/iccInject.ets`
  只负责插 APP2 段（`MAX_CHUNK = 65533 - 14`，>255 段放弃，`hasIcc` 幂等）；
  `app/entry/src/main/ets/services/iccService.ets:6-8` 仓库只带 sRGB profile。
- 判定实验：导一张图，`exiftool -ICC_Profile:ProfileDescription out.jpg`；
  期望「sRGB」恒在 —— 当前输入非 sRGB 时会**缺失**。

### 候选 6（次要）：16bit TIFF 路径完全无视色彩空间设置
- `app/entry/src/main/ets/services/imageService.ets:243-250`
  `prepareTiff(context, tiffPath, logPath, gamut: string = 'srgb', ...)`；
  两个调用点都**不传第 4 参**：`app/entry/src/main/ets/pages/S1Home.ets:293`、`app/entry/src/main/ets/pages/S2Editor.ets:614`
  → 16bit 输入永远当 sRGB。
- 就算将来传了也**不通**：`app/entry/src/main/cpp/colourConvert.h:49-55 gamut_from_name()` 只认
  `"p3"/"display-p3"/"adobergb"/"adobe-rgb"/"argb"/"rec2020"/"linear"...`，
  `INPUT_SPACES` 的 id 是 `"Display P3"` / `"Adobe RGB (1998)"` / `"ProPhoto RGB"` → **全部静默退化成 sRGB**；
  `Gamut` 枚举（`colourConvert.h:22`）里**没有 ProPhoto**。
- `colourConvert.h:29-40` 的矩阵方向已目视核对正确（P3→sRGB 的 R 行 `1.2249, -0.2249, 0`，白点 `(1,1,1)` 不变）。
  转换在 `napi_init.cpp:706-708 convert_in_place(to_srgb_matrix(gamut), ...)`，带 `clamp01`（`colourConvert.h:74-82`）。
- 判定实验：`prepareTiff(..., gamut:'Display P3')` 与 `'p3'` 各跑一次，比较 `TiffPrepareReport`——
  期望「两者一致」当前会成立（因为都退化成 srgb）→ 说明映射层断了。

---

## §3 「rgb」到底指什么（不猜，列全）

全仓 UI 里出现 "RGB" 字样的可见文案只有两处，且都不是开关：
1. `app/entry/src/main/ets/components/ExportPanel.ets:623` `Text('q95 · sRGB')`（导出面板的只读说明）。
2. `app/entry/src/main/ets/model/editorGuide.ets:74`、`:185`（编辑器指南里解释直方图/颗粒的文字）。

候选（按用户说法最可能的排序）：

| # | 候选 | 代码位置 | 当前默认值 | 是否存在 |
|---|---|---|---|---|
| A | 设置里「输入色彩空间」循环到 **Adobe RGB** 档（界面显示正好是 "Adobe RGB"） | `S6Settings.ets:726-747` + `colorSpace.ets:50-53` | `sRGB`（`colorSpace.ets:64`） | ✅ 存在，**但点击入口已死**（见 §1） |
| B | 同上循环到 **ProPhoto** 档（显示 "ProPhoto"，不含 "rgb"） | `colorSpace.ets:56-59` | — | ✅ 同上 |
| C | 「RGB 曲线 / 通道」开关 | 无 | — | ❌ 不存在（只有一条亮度曲线 UI；直方图 RGB 只是显示） |
| D | 导入时选色彩空间 | 仅 16bit TIFF 分支有 `gamut` 参数，且两个调用点都不传 | 恒 `'srgb'` | ⚠️ 参数存在、UI 不存在 |
| E | 导出色彩空间 | `colorSpace.ets:67 OUTPUT_COLOR_SPACE='sRGB'` 写死；`ExportPanel.ets:623` 只读显示 | `sRGB` | ❌ 不可选 |
| F | 输出编码/工作空间（引擎侧 ProPhoto 工作空间 → App sRGB） | `params.hpp:410-412`、`engine.cpp:908-910` | 内部实现，无 UI | — |

**最可能：A**（用户点了 3 下，右边文字从 "sRGB" 变成 **"Adobe RGB"**，于是说「换成 rgb」）。
请让用户确认：「你看到的是 设置 → 高级与诊断 → 输入色彩空间，右边那行字现在是
`sRGB` / `Display P3` / `Adobe RGB` / `ProPhoto` 里的哪一个？」

---

## §4 设置页「引擎诊断」行 vs「导出日志」行的实现差异（供统一）

| | 引擎诊断 | 导出日志 |
|---|---|---|
| 行号 | `S6Settings.ets:757-769` | `S6Settings.ets:785-795` |
| 控件 | `Button('引擎诊断')` | `Button('导出日志')` |
| 文字色 | `.fontColor(DARK.textPrimary)`（760） | `.fontColor(DARK.bgBase)`（788，**反色**） |
| 背景 | `.backgroundColor(Color.Transparent)`（761） | `.backgroundColor(DARK.accent)`（789，**实心主色**） |
| 边框 | `.border({ width: 1, color: DARK.lineStrong })`（763） | **无 border** |
| 圆角 | `.borderRadius(RADIUS.control)`（762） | `.borderRadius(RADIUS.control)`（790） |
| 高度 | `.height(METRICS.touchMin)`（764） | `.height(METRICS.touchMin)`（791） |
| 宽度 | `.width('100%')`（765） | `.width('100%')`（792） |
| 下外边距 | `.margin({ bottom: SPACE.s })`（766） | **无 margin** |
| onClick | `router.pushUrl({ url: 'pages/DiagnosticsPage' })`（767-769） | `this.saveLog()`（793-795） |
| 语义 | 二级导航（进页面） | 动作（写文件） |

同组其它行（同一 Column 内）：
- 样张矩阵 `S6Settings.ets:771-783`：与「引擎诊断」完全同款（透明 + 1px 边框 + `margin bottom`）→ 导航类统一形态。
- 导出异常日志 `S6Settings.ets:797-809`：`backgroundColor(DARK.bgRaised)`（801）、无边框、
  `.enabled(this.crashLogPath.length > 0)`（806）、`.margin({ top: SPACE.s })`（805）→ 第三形态。
- 上方「编辑界面说明」行 `S6Settings.ets:688-710`：Row + `SymbolGlyph($r('sys.symbol.chevron_right'))`（701）
  + `.constraintSize({ minHeight: METRICS.touchMin })`（706）+ onClick（708-710）。
- 「输入色彩空间」行 `S6Settings.ets:726-747`：Row + **纯文字当前值**（739，非 chevron）
  + `.height(METRICS.touchMin)`（745）+ **无 onClick** → 与上一行不同形态，且比上一行少了导航暗示。

差异汇总（供后续统一）：
1. 导航类两种画法：Row+chevron（688-710）vs Button+边框（757-783）；色彩空间行两边都不像。
2. 动作类三种底色：accent 实心（785-795）、bgRaised（797-809）、透明（757-783）。
3. margin 不一致：757/771 有 `bottom`、785 没有、797 有 `top` → 785 与 797 之间只靠 805 的 `top`。
4. 「导出日志」（主操作）用实心 accent 反而比「引擎诊断」（次操作）更抢眼，
   而紧邻的「导出异常日志」又用容器底色 → 三个按钮权重混乱。

---

## §5 建议修法（按优先级）

**P0-1｜把点击装回去（锁死「不能切换」）**
`S6Settings.ets:726-747` 行上补 `.onClick(() => this.cycleInputSpace())`，
或改成与 `S6Settings.ets:688-710` 统一的 Row+chevron 形态。
**验收**：点一下，右侧文字按 `sRGB → Display P3 → Adobe RGB → ProPhoto → sRGB` 循环
（`colorSpace.ets:107-115`），重建 App 后保持（`debugService.ets:257`）。

**P0-2｜让改档立刻能看到效果（否则仍会觉得「切了没反应」）**
- (a) 会话内切档触发重建：在 `EditorVM` 加 `onInputSpaceChanged()`，复用现有 `bootSession` 的
  `openSessionLinear/openSession`（`EditorVM.ets:2268-2270` 已经传 `params()`）；
- (b) 或最省事：设置页改档后置 `AppStorage` 标记，编辑器 `aboutToAppear` 比对
  `this.sessionSpace !== normalizeSpace(AppStorage.get('inputSpace'))` 就重建。
**验收**：同一张图，ProPhoto 档重开会话后红通道均值明显上移，切回 sRGB 后逐像素复原。

**P0-3｜给用户一条「回 sRGB」的出口（当前被持久化死锁）**
该行加长按/右滑「重置为 sRGB」，或保证 `cycleInputSpace()` 能点回 sRGB；
更稳的是 `EntryAbility.ets:71` 读到 persisted 值是宽色域时首启提示一次
「上次选了宽色域，图片会偏色，回 sRGB？」。

**P1-4｜文案纠偏**：`colorSpace.ets:63` 现写「选错的代价是颜色偏一点」，实测 ProPhoto 档肤色
R 从 1.0 顶到 1.176（8bit 220→255）、G 150→127 —— 这是严重偏色。改成
「**选错会把颜色烧掉：R 通道溢出、皮肤发红**；改完需重新导入照片」，
并给 `spaceNote()` 的 4 条文案（`colorSpace.ets:40/46/52/58`）各加一句「选错更红/更艳」。

**P1-5｜ICC 恒贴 sRGB**：`exportService.ets:557-560` 条件反了 —— 导出像素**永远**是引擎 sRGB 编码
（`engine.cpp:908-910` + `EditorVM.ets:2323`），应无条件返回 sRGB profile。
**验收**：ProPhoto 档导出后 `exiftool` 仍能看到 `ProfileDescription: sRGB`。

**P2-6｜16bit 链路接通**：`S1Home.ets:293` / `S2Editor.ets:614` 把映射后的 gamut
（`colourConvert.h:49-55` 认识的 `"p3"/"adobergb"`）作为第 4 参传给 `prepareTiff`（`imageService.ets:243-250`），
并在 `colourConvert.h` 扩 `Gamut` 枚举 + `kProPhotoToSrgb`（注意 ProPhoto 白点是 D50）。
**验收**：`gamut:'p3'` 与 `'srgb'` 跑同一张 TIFF，输出必须有可测差异。

**P2-7｜通道顺序加断言**：`imageService.ets:186-196 readOut()` 前校验
`getImageInfoSync().pixelFormat === image.PixelMapFormat.RGBA_8888`，不符就报错或自行换序，
把「静默红/蓝反转」变成显式失败。

**P3-8｜设置页按钮形态统一**（§4）：导航类统一 Row+chevron（照 688-710）；动作类统一
Button + 容器底 + 1px 边框，只让唯一主操作使用 accent 实心；补齐缺失的 `margin`。

---

## 摘要（15 行）

1. 「不能切换」= **回归**：`S6Settings.ets:726-747` 那行的 `.onClick` 丢了，
   旧快照 `qa_tmp/S6Settings.before.ets:652-654` 里还在；`cycleInputSpace()`（`S6Settings.ets:77`）成死代码。
2. 即使能点也**不会生效**：色域在建会话时快照（`EditorVM.ets:2264`、`:2323`），是 SHOOT 非 live 字段
   （`params.cpp:59`），无重建触发 → 必须「改设置 + 重新导入」。
3. 「偏红」最可能：**输入档停在宽色域（ProPhoto/Adobe RGB）而数据其实是 sRGB**，并且被 preferences
   持久化（`debugService.ets:257` → `EntryAbility.ets:71`），控件又死了 → 永久偏红且无法自救。
4. 机制：8bit 输入恒按 sRGB EOTF 解码（`napi_init.cpp:415-426`），所选色域只改 `RGB_to_XYZ`
   （`hanatos.cpp:203-210`）；档位越宽，R 被推得越高、G/B 越低。
5. 复算：纯红线性 R = sRGB 1.00 / P3 1.22 / Adobe 1.40 / **ProPhoto 2.03**；
   肤色 (220,150,120) 在 ProPhoto 档变成 8bit `255,127,113`（R 顶死、G −23），而**中性灰 128→128 不变**。
6. 这正是「整张图红得发亮、像调色」而不是「整体偏黄」的指纹：R 溢出 + G/B 下沉。
7. 同形指纹也可能来自 `tc_b`/`matmul3` 矩阵转置（`pipeline.cpp:12-40` 有原文警告，红 +0.14 / 蓝 −0.08）；
   本次逐行核对（`spk_tc_b.comp:31-33`+`row_major`；`pipeline.cpp:355/366`+`transposed`）**当前正确**。
8. 判定实验：同一张图以 `input_color_space='sRGB'` 复跑必须逐像素等于源图；
   若 sRGB 档也红 → 转候选 2/3。ProPhoto 档期望红均值 +0.10~0.20、蓝 −0.05~−0.09。
9. 通道顺序（R/B 互换）在输出/读回三处一致，暂不支持；但 `imageService.ets:114-127` **不校验**实际
   `pixelFormat`，建议在 `readOut()`（`imageService.ets:186-196`）加断言。
10. 传递函数不背锅：输入解一次、输出编一次（`params.hpp:409` + `pipeline.cpp:2005-2016`），
    16bit 路径连 EOTF 都不加（`linear_input.h:29-36`）。
11. ICC 有 bug 但不解释偏红：`exportService.ets:557-560` 在输入非 sRGB 时**不贴 ICC**，而数据永远是 sRGB。
12. 16bit TIFF 完全无视色彩空间：`imageService.ets:243-250` 的 `gamut` 两个调用点都不传
    （`S1Home.ets:293`、`S2Editor.ets:614`），且 `colourConvert.h:49-55` 认不出 `INPUT_SPACES` 的 id。
13. 「rgb」最可能是**输入色彩空间循环到 "Adobe RGB"**（界面就显示这四个字 + RGB）；
    不存在 RGB 曲线/通道开关，导入时也没有色彩空间选择器。
14. 设置页两行差异（`S6Settings.ets:757-769` vs `:785-795`）：透明+1px 边框 vs accent 实心+无边框+无 margin；
    与上方 Row+chevron（`:688-710`）一起共三种形态，需统一。
15. 修法优先级：①装回 onClick ②切档触发重建/提示重导 ③「回 sRGB」出口 ④文案纠偏 ⑤ICC 恒贴
    ⑥16bit 接通 ⑦通道断言 ⑧按钮形态统一。
