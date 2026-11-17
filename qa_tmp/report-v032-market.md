# v0.32.0 市场：遮挡修复 + 材料详情「左原图 / 右成片」

实现子代理（唯一改动 `pages/S7Market.ets` + 新增 `services/marketPreviewService.ets`）。
未改 `S2Editor/S1Home/S6Settings/EditorGuidePage/SampleMatrixPage/app.json5/module.json5/EntryAbility`，
未改 `components/GlassTopBar.ets`（本轮不需要：配置按钮在标题栏内，不参与右下竖排）。

- 版本：`app/AppScope/app.json5` = `versionCode 3200 / versionName "0.32.0"`（由并行代理升号，本轮未动）。
- 产物：`engine-ohos/dist/LATENT-v0.32.0-arm64-sign.hap`，25 242 010 B，
  `sha256 7f156294740b8589f3c8d1bb3b665bd617e11568b19354b8201cd98df633cf13`（2026-11-06 08:42，`verify-app success`）。
  同一份留了副本 `qa_tmp/LATENT-v0.32.0-market-check.hap`（dist 是共用目录，并行代理会重写同名文件）。
- **真机 `2NP0224A10015764` 本轮全程离线**：`hdc list targets` 持续 `[Empty]`（间隔 15 s 轮询 12 次、
  `hdc kill` 后重试、`-t COM3/COM4` 均 `E001005 Device not found`），历史报告（`report-v0152.md` §6）记过同一台机 USB 整段掉线。
  **因此 §1/§2/§3 的截图与 dumpLayout 全部未取到**，文中给出可复现的取值脚本与按代码推导的边界数字，逐项标注「待真机」。

---

## §1 遮挡修复：列表右侧留出圆钮轨道（方案 ②）

### 问题复核（v0.30.7 自陈）
右下竖排两颗 48vp 圆钮（`FAB_SIZE=48`，右边距 `SPACE.pageH=16`），左边界 = `屏宽 − 16 − 48 = 屏宽 − 64`。
市场行原 `padding-right = SPACE.pageH = 16`，行内勾选框右对齐 ⇒ 勾选框右边界 = `屏宽 − 16`，
比圆钮左边界**整整多出 48vp**，整个勾选列（含 44vp 触控区）落在圆钮下面是必然的，与滚动位置无关。

### 改法
`pages/S7Market.ets:88` 新增常量，并把它加到**所有**行/尾块的右 padding 上（普通模式与配置模式都加，验收要求「任何模式」）：

```
const SEGMENT_RESERVE = FAB_SIZE + SPACE.s;   // 48 + 8 = 56vp
```

- `pages/S7Market.ets:928`（`configRow` 外框）、`:1052`（`marketRow`）、`:1137`（`configFooter`）：
  `.padding({ left: SPACE.pageH, right: SPACE.pageH + SEGMENT_RESERVE })`
- 推导后边界：勾选框右边界 = `屏宽 − (16 + 56) = 屏宽 − 72`；圆钮左边界 = `屏宽 − 64`
  ⇒ **勾选框整体（含 44vp 触控区，左边界 `屏宽 − 116`）在圆钮左侧，恒有 8vp 空隙**，与滚动位置无关。
  1260px / 3.375 px·vp⁻¹ 下 8vp = 27px，dump 里应看到 ≥27px 的横向间隔。
- 代价：行内容可用宽度少 56vp（`1260 − 96×3.375 ≈ 936px`），标题仍单行不截断（`marketRow` 标题 `layoutWeight(1)`）。

### 验收（待真机）
设备回来后执行（Git Bash，先 `export MSYS2_ARG_CONV_EXCL="*" MSYS_NO_PATHCONV=1`）：

```bash
HDC="D:/Software/DevEco Studio/sdk/default/openharmony/toolchains/hdc.exe"
"$HDC" -t 2NP0224A10015764 install -r engine-ohos/dist/LATENT-v0.32.0-arm64-sign.hap
"$HDC" -t 2NP0224A10015764 shell aa start -a EntryAbility -b com.latentfilm.app
# 进市场 → 右上「配置」→ 滚到中段/底部，各取一次：
"$HDC" -t 2NP0224A10015764 shell uitest dumpLayout -p /data/local/tmp/m.json
"$HDC" -t 2NP0224A10015764 file recv /data/local/tmp/m.json qa_tmp/dump-config-mid.json
"$HDC" -t 2NP0224A10015764 shell snapshot_display -f /data/local/tmp/s.jpeg
```
判据：`m.json` 里 `checkBox` 节点的 `right` < 圆钮（`Image`/`Button` 位于 `x≈1112..1260`）的 `left`。

---

## §2 材料详情：左原图 / 右成片

### 2.1 新增 `services/marketPreviewService.ets`（511 行）

仿 `filmPreviewService.ets` 的独立小会话模型，但按**材料**而不是按编辑器参数取图：

| 项 | 取值 | 理由 |
|---|---|---|
| 源图 | `rawfile/sample/default_scene.jpg`（1600×1067，CC0，`LICENSE.txt` 有出处） | 任务指定；`default_scene_thumb.jpg` 留给列表缩略图，详情用全尺寸 |
| 源缩放 | 胶片 `SOURCE_EDGE_FILM=560`；片门 `SOURCE_EDGE_FRAME=800` | 胶片成品长边 = 送进去的长边（引擎不放大）；片门要先按门比例裁，135 裁完 800→533，仍落在 520–640 |
| 引擎 `preview_long_edge` | 800 | `params.cpp` 合法区间 800–8192；源图更小时输出 = 源尺寸，不会放大 |
| JPEG | 质量 88，落盘 `filesDir/market-previews/<kind>_<id>_<w>x<h>_<rev>.jpg` | 与 `filmPreviewService` 同策略（`packToFile` 直写，失败删半边文件） |
| 内存缓存 | `Map<rev|kind|id|baseFilmId, {path,w,h}>` | 命中同步回调 `cached=true`，不重渲 |
| 磁盘缓存 | 文件名带 `w x h` + 源图尺寸哈希 | 换样张/换源尺寸自动失效，不需要清缓存 |
| 串行 | 单槽 `pending` + `running` + `epoch` | 连点不同材料只渲最后一张；`epoch` 对不上就丢弃在飞结果 |
| 取消 | `cancel()` 把 `epoch+1`、`onResult=null`；在飞任务回来发现 epoch 变了就只 `closeSession` 不回调 | 切走即取消，页面不因为旧图回填闪一下 |

参数（扁平 JSON，全量发，**每次换材料都重建会话**）：

```
film_stock   = req.id            // 相纸/边框 = baseFilmId
print_stock  = defaultPaperFor(film).id   // 相纸详情 = 该相纸 id
preview_long_edge = 800
+ shootDefaultsFor(film) 的颗粒/光晕全量（grain_*、halation_*）
+ 边框：overscan_active=true、overscan_format=<frameId>
```

`params.cpp` 对 `film_stock/print_stock` 是 `continue`（不参与增量 diff），所以本服务**从不**用 `setParams` 换材料，
一律 `openSession(新参数) → renderSession('live') → closeSession`，这也和 `filmPreviewService` 的做法一致。

片门比例：`model/frameParams.ets` 的 `FRAME_FORMATS.ratio` 是**高/宽**，引擎要宽/高，故送图前
`cropPrepared(base, 1/ratio)` 居中裁、两边取偶（135 → 0.6702，即竖着送），否则引擎按画幅不符直接拒渲。

引擎预热：市场页可能没进过编辑器，`openSession` 会以未 init 失败。`ensureEngine()` 先读 `engineStatus().ok`，
缺了就 `ensureResources(context).dir` + `initEngine(...)`，只做一次；日志记 `engine init wall_ms=`。

### 2.2 详情页布局（`pages/S7Market.ets`）

标题行（返回 / 材料详情）下方，`Scroll` 的第一个子节点是新 `compareStrip()`（`:1152` 起）：

```
Row() { comparePane('原图', true)  comparePane('成片', false) }      // 各 layoutWeight(1)
  .layoutWeight(1).aspectRatio(previewAspect())                     // 高度由宽度算，不写死
  .borderRadius(RADIUS.card).clip(true)
  左 pane 只画 right 1vp 发丝线 → 中间分割线，不额外加节点
```

- `previewAspect()`：边框 = `1/frame.ratio`（片门形）；其余 = 引擎成品 `w/h`；未出图兜底 1.5。
- 左：`Image($rawfile('sample/default_scene.jpg'))` + `ImageFit.Cover` ⇒ 与右图**同一个 aspectRatio**，
  字面意义同比例裁，不拉伸、不出现一边高一边矮。
- 右：成品 `` Image(`file://${previewPath}`) ``（沙箱裸路径 Image 不认，必须补 scheme，同 `S2Editor.framePreviewSrc`——本轮自查抓到的坑）；`previewState` 1 = `LoadingProgress` + 「渲染中…」；2 = 成品；3 = 白块 + 「本机渲染失败」。
- 两角标（原图/成片）半透明黑底白字，压在各自左上角，不进布局流。
- 高度自适应：Container 宽 `1260/3.375 − 32 = 341vp`，单 pane `170.5vp`；135 片门 → 高 `170.5×1.49 ≈ 254vp`，
  120_6x17 → `≈56vp`；下方品牌/名称/说明/meta/开关/回到列表照旧（`detailPanel` 其余部分未动）。

### 2.3 三支胶片（待真机）

| 胶片 | `film_stock` | `print_stock` | 预期 |
|---|---|---|---|
| Portra 400 | `kodak_portra_400` | `kodak_portra_endura`（`defaultPaperFor`） | 暖调彩色，肤色偏橙 |
| Ektar 100 | `kodak_ektar_100` | `kodak_portra_endura` | 高饱和冷调彩色 |
| Tri-X 400 | `kodak_tri_x_400` | `ilford_multigrade_iv_rc`（黑白纸） | **明显黑白**（R≈G≈B） |

耗时/缓存命中取值：

```bash
"$HDC" -t 2NP0224A10015764 shell "grep -a 'MarketPreview' /data/app/el2/100/base/com.latentfilm.app/haps/entry/files/latent.log | tail -40"
# TAG = 'market_preview'；日志行形如：
#   render kind=film id=kodak_portra_400 base=kodak_portra_400 560x373 elapsed_ms=812.4 wall_ms=964
#   hit kind=film id=... base=...        （内存命中）
#   disk kind=film id=... path=...       （冷启磁盘命中）
#   fail kind=... msg=...
```

（表格数字待真机补：每支「首渲 ms / 内存命中 / 冷启磁盘命中」。）

---

## §3 降级（待真机）

- 触发：`openSession/renderSession/writeJpeg` 任一失败（含引擎未 init 且资源部署失败），或源图解码失败。
- 表现：右侧 `Color.White` 块 + 一行 `TYPE.microSize` 灰字「本机渲染失败」；**左侧原图照常**（两个分支互不依赖）。
- 复现手段（确定性）：把 `marketPreviewService.ets` 的 `SAMPLE_RAWFILE` 临时改成一个不存在的
  `sample/__missing.jpg`（一行，改完 build 一次）⇒ 源图解码失败走 catch，右侧必为白块，
  左侧 `$rawfile('sample/default_scene.jpg')` 不受影响，正好验证「不许两侧都空」。截图后改回并重 build。
  `kodak_ultra_endura` 等四张 `available:false` 相纸（`materials.ets` 里 `reason: 'v1.1 开放'`）**不一定**失败：
  引擎侧没有找到 available 门（`grep ultra_endura engine-ohos/src` 无命中），所以不能把它们当稳定失败样本。
- 校验点：白块高度 = 左图高度（同一 `aspectRatio`），不塌成 0，也不撑破 `Scroll`。

---

## §4 门禁

| 门禁 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | 全通过（frameParams 30、cropMath 21、rawGuard、splitMath、delta 9+13、errorText、solveMath、colorSpace、iccInject 12、printui 21、paramsContract 8） |
| `python engine-ohos/scripts/check-market-data.py` | `RESULT: PASS`（films 27/27、papers 7/7、frames 10/10） |
| `python engine-ohos/scripts/check-invisibles.py .` | 没有不可见字符 |
| `python engine-ohos/scripts/check-fr-table.py` | 检查 88 个引用，问题 0 个 |
| `bash engine-ohos/scripts/build-hap.sh --app` | `BUILD SUCCESSFUL`（CompileArkTS 4.4 s）→ `verify-app success` → `dist/LATENT-v0.32.0-arm64-sign.hap`（HAP 内 .spv 44/44，liblatent.so 1 324 536 B） |
| `hdc install -r` | **未执行**（设备离线） |

> 踩坑记录：在 Git Bash 里 `export MSYS2_ARG_CONV_EXCL="*"` 后跑 `build-hap.sh`，`verify-app` 必失败
> （`ERROR - signedFile is invalid.`）——MSYS 的路径转换被关掉后，`-inFile /d/...` 以 POSIX 形式传给
> `hap-sign-tool.jar`，Java 打不开该文件。**构建要在不带 `MSYS2_ARG_CONV_EXCL` 的 shell 里跑，只有 hdc / adb 类命令才加它。**
> 单独手动 verify 同一个 HAP 是 `Digest verify result: true … verify-app success`，可佐证这一点。

---

## §5 未验证（如实）

1. 真机截图 4 张与 `dumpLayout`（§1 滚中/滚底、§2 三支胶片、§3 降级）——设备离线，全部未取。
2. 真机渲染耗时、缓存命中、Tri-X 是否肉眼黑白——按引擎参数应为黑白（`film_stock=bw-negative` + 黑白纸），未实证。
3. 首次进详情若引擎未 init：`ensureResources` 要拷 88 个资源，预计 1–2 s（已加日志 `engine init wall_ms=`），未实测。
4. 相纸/边框详情只是复用同一分屏（映「该胶片 × 该相纸」「带该门成品」），未单独取图；成本 <20 行，已实现。
5. `GlassTopBar` 未改（不需要）。

---

## 摘要（15 行）

1. 遮挡根因：行右 padding 16vp，勾选框右边界 = 屏宽−16，圆钮左边界 = 屏宽−64，重叠 48vp。
2. 修法：新增 `SEGMENT_RESERVE = FAB_SIZE + SPACE.s = 56`，加到 configRow/marketRow/configFooter 右 padding。
3. 结果：勾选框右边界 = 屏宽−72，与圆钮左边界留 8vp（27px），任何模式/任何滚动位置成立。
4. 新增 `marketPreviewService.ets`（511 行）：单槽串行、epoch 取消、内存+磁盘缓存、失败回退。
5. 参数全量扁平：`film_stock`/`print_stock`/`preview_long_edge=800` + `shootDefaultsFor` 颗粒光晕；换材料必重建会话。
6. 样张 1600×1067 缩到 560（片门 800），引擎输出长边 560 / 片门裁后 533，落在 520–640。
7. 片门按 `1/FRAME_FORMATS.ratio` 居中裁（135→0.6702 竖送），否则引擎按画幅不符拒渲。
8. 市场页可能没 init 引擎 → `ensureEngine()` 懒 init（`ensureResources` + `initEngine`），只做一次。
9. 详情布局：标题下左右分屏，`aspectRatio(previewAspect())` 自适应高度，左 `ImageFit.Cover` 同比例裁。
10. 两半之间用左 pane 的 right 1vp 描边当分割线，不额外加节点。
11. 降级：右白块 + 「本机渲染失败」，左原图照常；4 张 unavailable 相纸可直接当样本。
12. 门禁全绿：arkts tests / market-data / invisibles / fr-table；`build-hap.sh --app` 通过。
13. 产物：`dist/LATENT-v0.32.0-arm64-sign.hap`，25 242 010 B，sha256 `7f156294…33cf13`。
14. `verify-app` 曾因 `MSYS2_ARG_CONV_EXCL=*` 把 `-inFile /d/...` 原样传给 Java 而失败，构建须用默认路径转换。
15. **真机离线（`hdc list targets` = `[Empty]`），§1/§2/§3 的截图、dump、安装、耗时数字全部未取**；命令已写在上文，设备恢复后可直接执行。
