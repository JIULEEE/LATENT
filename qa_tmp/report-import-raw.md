# FR-20b · 导入接线收尾（页面侧 H1/H2 + 三条导入路径）

> 上一轮：`qa_tmp/report-libraw-impl2.md`（§6 列了 `pages/S1Home.ets` 的待补丁，当时该文件被占用）。
> 本轮只做「让 RAW 真的能从三个入口进来 + 失败/半尺寸说得出口」，真机仍离线，**设备行为全部未上机**。
> 改动文件只有两个：`app/entry/src/main/ets/pages/S1Home.ets`、`app/entry/src/main/ets/services/imageService.ets`。
> **版本仍是 0.33.0**；`S2Editor / S7Market / S6Settings / EditorGuidePage / SampleMatrixPage / AboutDetailPage / app.json5 / EntryAbility / module.json5` 一律未动。
> 改前备份：`qa_tmp/S1Home.before-importraw.ets`、`qa_tmp/imageService.before-importraw.ets`。

---

## 1 H1 / H2 diff（已落地）

### 1.1 H1 —— `decodeOne` 放行 RAW 后缀（必须）

`app/entry/src/main/ets/pages/S1Home.ets:33`
```diff
-import { probeVerdict } from '../model/rawGuard';
+import { isLibRawName, probeVerdict } from '../model/rawGuard';
```

`app/entry/src/main/ets/pages/S1Home.ets:664-667`（doc 注释同步改写，说明 RAW 与 TIFF 同路）
```diff
-  private async decodeOne(uri: string): Promise<Imported> {
-    if (!this.isTiffUri(uri)) {
+  private async decodeOne(uri: string): Promise<Imported> {
+    // FR-20b：RAW 与 16bit TIFF 走同一条路——都要先拷进沙箱交给 native 解。
+    if (!(this.isTiffUri(uri) || isLibRawName(uri))) {
       return { prepared: prepareImage(this.readPhoto(uri), 0), tifPath: '' };
     }
```

为什么一行就够：放行后 RAW 走 `stageTiff()`（`imageService.ets:223`，会把沙箱文件名改成
`import_<ts>.tif`）→ `prepareTiff()`（`:349`）→ 失败后按内容回退 `prepareRaw()`（`:355-365`）。
后缀骗人、内容不骗人，所以只有这一处 `if` 需要改。

### 1.2 H2 —— 分享 /「打开方式」入口（必须）

`app/entry/src/main/ets/pages/S1Home.ets:25-35`：`prepareRaw` 加进 imageService 的 import 列表。

`app/entry/src/main/ets/pages/S1Home.ets:769-792`
```diff
     let id = '';
+    let note = '';
     try {
-      const raw = this.readPhoto(this.localizeIncoming(uri));
-      const prepared: PreparedImage = prepareImage(raw, 0);
-      id = await this.createFrom(prepared, defaultFilm);
+      const local = this.localizeIncoming(uri);
+      const isRaw = isLibRawName(local);
+      const context = getContext(this) as common.UIAbilityContext;
+      const prepared: PreparedImage = isRaw
+        ? await prepareRaw(context, local, `${context.filesDir}/latent.log`)
+        : prepareImage(this.readPhoto(local), 0);
+      id = await this.createFrom(prepared, defaultFilm, isRaw ? local : '');
+      note = prepared.scaledNote ?? '';
     } catch (error) {
-      this.showToast('无法打开这张图片');
+      const reason = error instanceof Error ? error.message : '';
+      this.showToast(isLibRawName(uri) && reason.length > 0 ? reason : '无法打开这张图片');
     }
     ...
     if (id.length > 0) {
       await this.reload();
+      if (note.length > 0) this.showImportNotice(note);
       this.openEditor(id);
     }
```
与报告 §6 的差异（都是为了少调一次 `isLibRawName` / 把半尺寸提示带过页面跳转）：
报告写的是就地两次 `isLibRawName(local)`，这里提成 `const isRaw`；`note` 单独提出 try，
因为 `scaledNote` 的 toast 必须在 `reload()` 之后、`openEditor()` 之前用**系统 toast** 弹
（页内 toast 会被编辑器盖掉，见 `S1Home.ets:435 showImportNotice`）。

### 1.3 顺手补的两处（同一目标，各 1 行）

| 位置 | 改动 | 为什么 |
|---|---|---|
| `imageService.ets:630` | `FILE_IMAGE_FILTER` 只含 `.dng` → 补全 RAW 家族（`.cr2,.cr3,.nef,.arw,.srf,.sr2,.orf,.raf,.rw2,.pef,.srw`） | v0.32 的「打开文件」走 `pickFromFiles()`（`:678`）；过滤器里没有后缀 = 用户在文件管理器里**根本看不到**那份 CR2 |
| `S1Home.ets:583-595` | `pickRawDocument` 的 `fileSuffixFilters` 补 `.CR3/.RW2/.PEF/.SRW/.SRF/.SR2` | 长按入口同理；报告 §6 H4 的可选项，顺手做掉 |

`module.json5` **未改**：分享/打开方式已有 `"type": "image/*"` 与 `"utd": "general.image"`
（`module.json5` 的 sendData / sendMultipleData / viewData 三个 skill），`general.raw-image` 的
父类型就是 `general.image`，且 `intentService.ets:95 isImage()` 对非图片 MIME 还有后缀兜底
（`IMAGE_SUFFIXES` 含 `.cr2/.nef/.arw/...`）。真机若发现 RAW 不出现在「打开方式」里，再补
`{"scheme":"file","utd":"general.raw-image"}` 一条（一行 JSON，不需要改代码）。

---

## 2 三条导入路径（URI → 拷贝 → probe → prepare → 打开编辑器）

### 2.1 相册多选（PhotoViewPicker）

| 步 | 代码 |
|---|---|
| 选源 | `S1Home.ets:1316 chooseImportSource('gallery')` → `:1495 this.pickAndCreate(next)` |
| 拉 picker | `S1Home.ets:449` → `imageService.ets:706 pickImportUris()` → `:667 pickFromGallery()`（`PhotoSelectOptions.MIMEType = IMAGE_TYPE`，`maxSelectNumber=9`） |
| 后缀闸门 | `S1Home.ets:493 isSupportedImageUri(path)` → `imageService.ets:731` + `IMAGE_EXTS:641-646`（**已含 RAW 家族**；这是上一轮修的硬伤） |
| 拷贝 | gallery 分支不预拷贝；`decodeOne` 里的 `stageTiff()` 负责拷进 `cacheDir`（`imageService.ets:223`） |
| probe | `imageService.ets:387 probeRaw()`（`libraw_open_file` 头部探测：make/model/位深/CFA/`lossyDng`） |
| prepare | `S1Home.ets:672 stageTiff` → `:673 prepareTiff` → 失败 -> `imageService.ets:364 [IMPORT] tiff fallback` → `:365 prepareRaw` → native `prepareRawNative` |
| 落盘 | `S1Home.ets:519 createFrom(prepared, film, imported.tifPath)` → `projectStore.ets:152 copyFileSync(→<project>/source.tif)` |
| 编辑器 | 单张 `S1Home.ets:562 openEditor(firstId)`（多张只回网格） |

### 2.2 打开文件（DocumentViewPicker，v0.32）

| 步 | 代码 |
|---|---|
| 选源 | `S1Home.ets:1316 chooseImportSource('files')` → `:1495 pickAndCreate('files')` |
| 拉 picker | `imageService.ets:706 pickImportUris(source='files')` → `:678 pickFromFiles()`，`options.fileSuffixFilters = [FILE_IMAGE_FILTER]`（`:630`，**本轮补全 RAW**） |
| 后缀闸门 | 同上 `S1Home.ets:493` → `imageService.ets:731` |
| 拷贝 | `S1Home.ets:501 stageIncoming(context, path)`（`imageService.ets:252`，保留原后缀 `incoming_<ts>.<ext>`） |
| probe/prepare | `S1Home.ets:510 decodeOne(path)` → 同 2.1（RAW 再被 `stageTiff` 拷一次成 `.tif`） |
| 落盘/编辑器 | 同 2.1 |

### 2.3 RAW / 16bit TIFF 专列（导入面板第三行「相机原始格式」，M8-R1）

| 步 | 代码 |
|---|---|
| 入口 | `S1Home.ets:1352`（`pendingSource='raw'`）→ `:1492 this.pickRawDocument()` |
| 拉 picker | `S1Home.ets:583 pickRawDocument()`，`DocumentViewPicker` + 后缀白名单（`:588-593`，本轮补 CR3/RW2/PEF/SRW） |
| probe/prepare | `S1Home.ets:611 decodeOne(uri)` → 同 2.1；之后 `:615 probeVerdict` 挡 8×8（`rawGuard.ets:79-93`） |
| 提示 | bogus → `:617 showToast(verdict.message)`；半尺寸 → `:624 showImportNotice(halfNote)` |
| 落盘/编辑器 | `:620 createFrom` → `:621 openEditor` |

### 2.4 分享 /「打开方式」（EntryAbility → stageIncoming → 首页）

| 步 | 代码 |
|---|---|
| want 解析 | `EntryAbility.ets:104/114 applyIncoming()` → `intentService.ets:45 parseIncoming()`（`:95 isImage`：`image/*` 或 `general.*` 或后缀兜底，`:31-35` 含 `.cr2/.nef/.arw/.raf/.orf/.rw2`） |
| 交棒 | `EntryAbility.ets:146 AppStorage.setOrCreate(KEY_PENDING_IMAGE_URI, ...)` |
| 接收 | `S1Home.ets:747 consumePendingImage()`（由 `:233` / `:241` 触发）→ `:753 importExternal(uri)` |
| 拷贝 | `S1Home.ets:779 localizeIncoming()` → `:807` → `imageService.ets:252 stageIncoming`（**保留原后缀**，这是 H2 能按名字分流的前提） |
| probe/prepare | `S1Home.ets:780 isLibRawName(local)` → `:783 prepareRaw`（含 probe → native）|
| 落盘 | `S1Home.ets:785 createFrom(prepared, defaultFilm, isRaw ? local : '')` → `projectStore.ets:152` |
| 编辑器 | `S1Home.ets:797 showImportNotice(note)` → `:798 openEditor(id)` |

三条路最终都汇到 `imageService.ets:401 prepareRaw()` → `prepared.nativeToken` / `rgba`，
再由 `createFrom` 写 `source.jpg`（预览）+ `source.tif`（原始字节）。**没有第四条解码实现。**

---

## 3 重开项目（`projects/` 里存的源图是 RAW）

调用链（无需改代码，上一轮 `prepareTiff` 的回退已闭合）：

1. 导入时 `projectStore.ets:152` 把 RAW 原始字节拷成 `<project>/source.tif`（后缀骗人、内容不骗人）；
   `recipe.sourceBits = prepared.bits`，RAW 的 native `bufferBits` 报 16
   （`napi_init.cpp:873-902`，`representable_bits(bit_depth)`，12/14bit 传感器 → 16bit 缓冲）。
2. 重开：`S2Editor.ets:659 if ((recipe.sourceBits ?? 8) >= 16 && fs.accessSync(tifPath))` →
   `S2Editor.ets:660 prepareTiff(context, tifPath, logPath)`。
3. `imageService.ets:352-366`：`prepareTiffOnly` 失败（RAW 字节不是 TIFF）→ `probeRawFile` 能 open
   → `logImport('tiff fallback -> raw ...')` → `prepareRaw()`。
4. `S2Editor` 拿到同一形状的 `PreparedImage`（`nativeToken` 非空 → `openSessionLinear`），位深不降。

页面侧唯一新增义务是「把源文件一起交出去」，H1/H2 都已做到：
H1 的 `tifPath` 来自 `stageTiff`，H2 直接把 `local`（`incoming_*.cr2`）当 `sourceTifPath` 传入。

---

## 4 失败文案 / 半尺寸提示的落点（UI 可见性）

### 4.1 文案常量与分类（`imageService.ets`）

| # | 类 | 常量/函数 | 行 |
|---|---|---|---|
| 1 | 不是 RAW | `RAW_NOT_RAW` | `:370` |
| 2 | 有损 DNG | `RAW_LOSSY_DNG` | `:372` |
| 3 | 解不开 | `RAW_DECODE_FAILED` | `:374` |
| 4 | 尺寸荒谬 | `rawGuard.ets:81/89/92`（`probeVerdict`） | `:79-93` |
| 附 | 半尺寸 | `rawHalfSizeNote()`（`> ${mp*2} MP`，24 MP 预算 → 「超过 48 MP」） | `:381-384` |
| 分类器 | `classifyRawFailure()` / `rawFailureMessage()`（英文 reason 只进 `[IMPORT]`） | `:457-494` |

### 4.2 UI 落点（本轮新增/改动的行）

| 场景 | 代码 | 说明 |
|---|---|---|
| 相册/文件单张全失败 | `S1Home.ets:549-550` `else if (failNote.length > 0) this.showImportNotice(failNote)` | `failNote` 只在 `isLibRawName(path)` 时收集（`:534`），非 RAW 的英文/系统码仍走 `:552` 的「这张照片读不出来」 |
| 相册/文件成功 + 半尺寸 | `S1Home.ets:563-568`（`halfNote` 优先于「超 24 MP 已缩图」） | `halfNote` 来源 `:509-511`（`prepared.scaledNote`） |
| RAW 专列失败 | `S1Home.ets:627-631`：RAW 直接 `showToast(reason)`（四类中文），非 RAW 保留「这个文件解不开 · 」前缀 | 不再出现 `这个文件解不开 · 这个 RAW 解不开 · …` 的双重句式 |
| RAW 专列半尺寸 | `S1Home.ets:622-624` | |
| RAW 专列尺寸荒谬 | `S1Home.ets:615-618` | |
| 分享/打开方式失败 | `S1Home.ets:787-792` | RAW → 四类文案；其它 → 「无法打开这张图片」 |
| 分享/打开方式半尺寸 | `S1Home.ets:796-797`（reload 后系统 toast） | |

多选场景的取舍：只有 `created === 0` 时才把 `failNote` 说出来（`:544-556`）；部分成功仍用
`:573` 的「已导入 N 张，M 张失败（超 24 MP 的已缩图）」——一张 20 字的中文长句塞进多选汇总会读不懂，
完整原因仍在 `[IMPORT] raw fail kind=... reason=...` 日志里。

### 4.3 离线回读（HAP 内 `ets/modules.abc`，`--clean` 全量构建后）

```
size 1,629,980 B
不是相机原始文件（RAW）: 1
有损压缩（iPhone ProRAW: 1
这个 RAW 解不开: 1
已按半尺寸解码: 1
这个 RAW 只解出: 1
尺寸比例不正常: 1
超过 24 MP 上限: 1
```
即四类文案 + 半尺寸提示都真的进了字节码（不是只躺在源码里）。中间产物也可逐行核对：
`app/entry/build/default/cache/default/default@CompileArkTS/esmodule/debug/latent/src/main/ets/pages/S1Home.ts:17`
（import 了 `prepareRaw`）、`:19`（`isLibRawName`）、`:609-611`（halfNote）、`:634`（failNote）、
`:889`（`prepareRaw(context, local, …)`）。

---

## 5 门禁 + 构建

| 项 | 命令 | 结果 |
|---|---|---|
| ArkTS 单测 | `bash engine-ohos/tests/arkts/run.sh` | exit 0；13 个测试文件全绿（`30/21/9/13 passed`、`errorText 43/43`、`solveMath 38/38`、`colorSpace 32/32`、`printui 21`、`rawGuard`/`splitMath` all passed、`selection 12/12`），日志 `qa_tmp/_arkts-importraw.log` |
| 不可见字符 | `python engine-ohos/scripts/check-invisibles.py .` | exit 0（无输出=无不可见字符） |
| FR 表 | `python engine-ohos/scripts/check-fr-table.py` | 「检查 88 个引用，问题 0 个」 |
| 出包 | `unset MSYS2_ARG_CONV_EXCL MSYS_NO_PATHCONV && bash engine-ohos/scripts/build-hap.sh --app --clean` | exit 0，`BUILD SUCCESSFUL in 20 s 880 ms`，`Verify success`，日志 `qa_tmp/_build-importraw.log` |

产物（版本未升）：

```
dist/LATENT-v0.33.0-arm64-unsigned.hap   26,923,977 B
dist/LATENT-v0.33.0-arm64-sign.hap       27,035,327 B   sha256 ea86119e…
HAP 内 .spv: 44（期望 44）   libs/arm64-v8a/liblatent.so 1,392,728 B
```

**用了 `--clean`**：上一轮踩过「增量编译复用旧页面字节码，改了 `S1Home` 但 HAP 里搜不到新串」
（`report-libraw-impl2.md` §8）。这次构建日志里 `:latent:clean` 在前（`qa_tmp/_build-importraw.log:7-9`）。
构建只剩一条**既有**告警 `S2Editor.ets:1742 Duplicate '@Builder'`（禁改文件，本轮未触碰，非本次引入）。

---

## 6 未验证 / 遗留

1. **全部未上机**。三条路径的「用户能不能选到 RAW」依赖系统 picker：
   `PhotoViewPicker` 用 `PhotoViewMIMETypes.IMAGE_TYPE`，部分机型/相册版本不把 `.cr3/.rw2` 列出来。
   代码侧已放宽到后缀闸门（`IMAGE_EXTS`），但 picker 本身不列就选不到 —— 这类机型请用
   「打开文件」或 RAW 专列（DocumentViewPicker 按后缀过滤，可控）。
2. **分享 URI 无后缀**：`stageIncoming` 的 `extOf()`（`imageService.ets:279`）对无后缀 uri 给 `.img`，
   于是 H2 的 `isLibRawName(local)` 为 false → 退回 Image Kit。真实图库分享通常带后缀，
   但没有设备无法确认；如遇「分享 DNG 只出一张预览」，先看 `[LATENT-WANT] suffix=` 日志。
3. **两次拷贝**：文件选择器 → `stageIncoming`（`incoming_*.cr2`）→ `decodeOne` → `stageTiff`
   （`import_*.tif`），50 MB 的 RAW 会短暂占 100 MB cache。H1 采用最小补丁（只放行后缀）；
   要省这一次，可让 `decodeOne` 对已在 cacheDir 的路径跳过 `stageTiff`（未做）。
4. **多选部分失败**只给汇总句（见 §4.2 取舍），逐张原因仅在 `[IMPORT]` 日志。
5. 有损 DNG / bogus（100×80）无真样张，四类文案只在代码与抽出运行的分类器里验证过（同上一轮）。
6. `prepareImported()`（`imageService.ets:497`）仍无调用者：三条路径都用
   `stageTiff → prepareTiff → fallback` 或 `prepareRaw` 直达，它继续留作下一步重构的分流口。
7. `pickRawDocument` 的 `verdict.kind === 'preview'` 提示仍在 `openEditor` 之后用页内 toast
   （`S1Home.ets:626`，既有行为，跳页后可能被盖）；与本次 RAW 半尺寸提示不是同一句话，未合并。
8. 真机待验：`hdc hilog | grep IMPORT` 是否出现 `tiff fallback -> raw`、`raw half-size`、
   `raw fail kind=...` 三类行；三入口各自的耗时与峰值内存。

---

## 摘要（12 行）

1. H1 已落地：`S1Home.ets:666` 的闸门改成 `!(isTiffUri || isLibRawName)`，RAW 与 16bit TIFF 同路。
2. H2 已落地：`S1Home.ets:779-797` 分享/打开方式按 `isLibRawName` 分流到 `prepareRaw`，并把源文件落成 `source.tif`。
3. 三条路径全部闭合到 `imageService.prepareRaw()`，没有新增第四条解码实现（链路见 §2 表，带 file:line）。
4. 相册多选：`IMAGE_EXTS`（`:641`）已含 RAW 家族，`decodeOne → stageTiff → prepareTiff → fallback` 通。
5. 打开文件：`FILE_IMAGE_FILTER`（`:630`）从只有 `.dng` 补到 RAW 全家族——这是「选不到文件」的真正卡点。
6. RAW 专列：`pickRawDocument` 的后缀白名单补 `.CR3/.RW2/.PEF/.SRW/.SRF/.SR2`（`:588-593`）。
7. 分享/打开方式：`stageIncoming` 保留原后缀（`:252`/`:279`），是 H2 能按名字分流的前提；`module.json5` 无需改。
8. 重开 RAW 项目：`source.tif` 存 RAW 字节 + `sourceBits=16`（native `bufferBits`）→ `S2Editor.ets:659-660` → TIFF 失败回退 `prepareRaw`，已闭。
9. 失败可见：四类文案在 `S1Home.ets:549/617/630/791` 四处真正弹出；RAW 失败不再被「这张照片读不出来」吞掉。
10. 半尺寸可见：`scaledNote` 在 `:563-568 / :624 / :796` 三处提示，`PreparedImage.scaledNote` 不再是死字段。
11. 门禁全绿 + `--clean` 全量出包：`modules.abc` 回读四类文案与「已按半尺寸解码」各命中 1 次，`prepareRaw` 命中 6 次。
12. 版本仍 0.33.0；真机全项未验（picker 对 RAW 的列出行为、无后缀分享 uri、E2E 耗时/内存），遗留见 §6。
