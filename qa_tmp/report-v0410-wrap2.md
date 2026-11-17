# LATENT/潜影 · v0.41.0 收口报告（wrap2）

- 子代理：v0.41.0 收口（wrap2，接 OOM 死掉的收口代理）
- 根：`D:/12423/Documents/project/SpektraLab-oh`
- 时间线：2026-11-07 09:33 接手 → 09:56 收口完成（约 23 分钟，限额 110 分钟）
- 结论：**编译与门禁全绿；版本统一已核对；Recipe `grade/lgg/curves/hsl` 四处对称独立核对通过（无缺漏、无需补齐）；`.app` 已按要求重出并核对；F4 相册 201 授权仍需用户侧同意（设备离线，本轮不复验）。**

## 进度记录（每 20 分钟）

### 09:33 — 接手、先建本报告
- 读任务书与项目现状：`app/AppScope/app.json5` 已 4100/0.41.0；`doc/00` 头部已 v0.41.0、v0.40.0/v0.41.0 两条版本条目已存在；`dist/` 已有 v0.41.0 hap/app。
- 立即后台启动 `build-hap.sh --app`，并行通读 `projectStore.ets` / `EditorVM.ets` 的 Recipe 相关函数。

### 09:53 — 门禁与核对完成
- `build-hap.sh --app` PASS；`verify-release.sh`（含 --submit）PASS；`arkts/run.sh` 全绿；`check-invisibles.py` / `check-fr-table.py` / `check-market-data.py` 全 exit 0 / PASS。
- Recipe 对称逐字段核对完毕，四处齐全一致，无缺漏。
- `build-app-release.sh` 重出 `.app` 成功；`unzip -l` / `sha256sum` / `verify-app` / manifest 全核对通过。
- 仅对 `doc/00` 第 3 行做一处最小编辑：把交付包/邀测包的字节数与 sha256 刷新为本轮重出产物。

### 09:56 — 报告成文
- 补齐 §1–§5 与末尾 12 行摘要，任务收口。

---

## §1 编译与门禁（原始输出）

> 说明：任务书写 `python engine-ohos/scripts/verify-release.sh <hap>`，但该文件是 **bash 脚本**（`#!/usr/bin/env bash`，第 7 行 `set -uo pipefail`），用 `python` 直跑报 `SyntaxError: invalid syntax`（原样保留于 §1.2）。按脚本头注释的用法以 `bash` 执行才 PASS，且另跑 `--submit` 提审模式。其余脚本按任务书原样执行。

### 1.1 `bash engine-ohos/scripts/build-hap.sh --app` → PASS
日志 `qa_tmp/build-v0410.log`（09:35）：
```
> hvigor Finished :latent:assembleHap... after 1 ms
> hvigor BUILD SUCCESSFUL in 3 s 737 ms
11-07 09:35:17.452  INFO - Digest verify result: true, DigestAlgorithm: SHA-256
11-07 09:35:17.457  INFO - verify-app success
  dist/LATENT-v0.41.0-arm64-unsigned.hap                 27503157  b388bc76 27M
  dist/LATENT-v0.41.0-arm64-sign.hap                     27617798  f9ab8f4e 27M
  HAP 内 .spv: 44（期望 44）
  1426120  2026-11-07 00:40   libs/arm64-v8a/liblatent.so
```
- 编译无失败，**未做任何最小修复**，未用 `--rebuild-engine`，未触碰 `engine-ohos/upstream/**`。
- 注意：此步产出的是 debug-profile 的 27,617,798 B 包；§3 的 `build-app-release.sh` 会以 release 签名重签并覆盖 `LATENT-v0.41.0-arm64-sign.hap`（最终 24,812,308 B），故 §1.2/§4 均针对最终 release 包核对。

### 1.2 `verify-release.sh` → PASS
任务书字面 `python engine-ohos/scripts/verify-release.sh <hap>` 的原始报错（`qa_tmp/gates-wrap2-a.log`）：
```
  File "engine-ohos/scripts/verify-release.sh", line 7
    set -uo pipefail
            ^
SyntaxError: invalid syntax
PY_EXIT=1
```
正确调用 `bash engine-ohos/scripts/verify-release.sh engine-ohos/dist/LATENT-v0.41.0-arm64-sign.hap --submit` 全量原始输出（09:52）：
```
==> engine-ohos/dist/LATENT-v0.41.0-arm64-sign.hap
       大小 24812308 B
  ok   SPIR-V 44 个（与 build-verify 一致）
  ok   profiles 34 个（≥34）
  ok   字体 5 个（≥5）
  ok   光谱 blob 9450196 B
  ok   versionName 0.41.0（与 app.json5 一致）
  ok   bundleName com.latentfilm.app
       versionCode 4100
  ok   权限解析自检 5/5（坏输入 3 个报错 · 空数组/单项放行）
  ok   权限 ohos.permission.DETECT_GESTURE：system_grant / normal（自动握持检测，安装即授予，无弹窗）
       reason: $string:permission_reason_detect_gesture（…仅在本机识别姿态，不采集或上传任何数据。）
  ok   权限 ohos.permission.VIBRATE：system_grant / normal（触感反馈，安装即授予，无弹窗）
       reason: $string:permission_reason_vibrate（…不涉及任何个人数据。）
       requestPermissions 2 项（白名单上限 2 项，逐项见上）
  ok   源码无运行期权限申请
  ok   含 arm64-v8a
       lib: libs/arm64-v8a/liblatent.so
  ok   符号 spk_overscan_canvas
  ok   符号 spk_overscan_light
  ok   符号 spk_mask_reduce
  ok   符号 spk_scene_latitude
       covers: 胶片 27/27 · 相纸 7/7 · 相框 10
       profiles: 胶片 27/27 有对应 json
  ok   材料封面图齐全
       spk/covers/film_${film.id}.png             模板命中 27 个
       spk/covers/paper_${paper.id}.png           模板命中 7 个
       spk/covers/frame_${frameId}.png            模板命中 10 个
       $rawfile 引用 6 个（含模板），无匹配 0 个
  ok   rawfile 引用齐全
  ok   源码与文档无不可见字符
  ok   FR 对照表实现位置可解析
  ok   签名验签通过（hap-sign-tool verify-app）
       profile type=release bundle=com.latentfilm.app acls=0 项
  ok   profile 类型 release
  ok   带签名且证书链可验（LATENT-v0.41.0-arm64-sign.hap）

RESULT: PASS
```
- `VR_EXIT=0`；不带 `--submit` 亦 `RESULT: PASS / VR_EXIT=0`（见 `qa_tmp/gates-wrap2-b.log`）。`--submit` 模式 `profile 类型 release` 为 ok（debug 签名会在此 FAIL）。

### 1.3 `bash engine-ohos/tests/arkts/run.sh` → 全绿
日志 `qa_tmp/arkts-tests-v0410.log`；`RUN_EXIT=0`。各组：30 / 21 / `rawGuard: all passed` / `splitMath: all passed` / 9 / 13(delta+clamp) / 18 / `printui: 25 passed` / 8 / `pageMotionMath: all passed` / 35(geometryParams) / **76(gradeParams)**；末尾：
```
  ok   段内单调：主带权重递减、次带递增，且无跳变（无硬边）
  ok   首尾环绕：350° 落在 320–360 段，且越过 360° 等价于 0°

76 passed, 0 failed
ALL OK (gradeParams)
```
- `gradeParams.test.mjs` 含 HSL 八带 35 条、`argc` 槽位断言、以及「三处持久化与恢复都带上 hsl（且补齐 lgg 的不对称）」用例，与 §2 的代码核对相互印证。

### 1.4 三个 Python 静态门禁（原始输出，`qa_tmp/gates-wrap2-b.log`）
```
===== [4] check-invisibles.py . =====
       没有不可见字符
INV_EXIT=0
===== [5] check-fr-table.py =====
  FR 表实现位置：检查 130 个引用，问题 0 个
FRT_EXIT=0
===== [6] check-market-data.py =====
films: 27 / 27
papers: 7 / 7
frames: 10 / 10
RESULT: PASS
MKT_EXIT=0
```
（`check-invisibles.py` 与 `check-market-data.py` 控制台为 GBK，个别中文字显示为乱码，退出码均为 0，判据以 `RESULT: PASS` / 数值 27/27、7/7、10/10 为准。）

**§1 小结：编译 0 失败、门禁 6/6 全绿，无最小修复。**

---

## §2 版本统一与 Recipe 对称独立核对（文件:行）

### 2.1 版本统一
- `app/AppScope/app.json5:5-7`：`"versionCode": 4100` / `"versionName": "0.41.0"`，`bundleName "com.latentfilm.app"`、`vendor "latentfilm"`。**确认当前确为 4100 / 0.41.0**。
- `doc/00-项目总览与路线图.md:3` 头部：`> 版本：**v0.41.0（2026-11-07）** … versionCode 4100 / versionName 0.41.0`（对齐 v0.41.0（4100），头部不再是 0.40.0）。
- 两批改动的**版本条目均在且内容完整**：
  - `doc/00-项目总览与路线图.md:32` `> **v0.41.0**（Sprint B2-3 HSL 八带：红橙黄绿青蓝紫品红 × 色相/饱和/明度，2026-11-07，**门禁全绿 / 模拟器已验 / 真机未验**）` —— 含八带中心角 0/30/60/120/180/240/280/320、性能 3400 192.0ms、argc 槽位修复、A1/A3/A6、单测 76 / 核测 74。
  - `doc/00-项目总览与路线图.md:34` `> **v0.40.0（F4/F5 部分：16bit TIFF 导出落盘 + 引擎日志，2026-11-06）**` —— 含 F4 根因（`napi_init.cpp:86`）、ASCII 文件名、staging→相册→回退、`LatentExport` 日志，及 F5 `services/engineLog.ets`。
- **本轮唯一文档编辑**：`doc/00:3` 的交付包/邀测包字节数与 sha 刷新为本轮重出产物（旧值 24,812,309 B / `749a9b64`、14,282,968 B / `588e3674` → 新值 24,812,308 B / `8654c578`、14,282,957 B / `0e0c2156`）。原因：`build-app-release.sh` 每次重出包内嵌时间戳，逐次 sha 不同，旧哈希已不对应盘上文件。头部版本与两条版本条目**无需改写**（此前代理已对齐）。
- 另观察到历史残留段 `doc/00:50` `> 当前交付包 **v0.34.2（2026-11-06）**`（v0.34.2 时代的存档记录，非头部、非版本条目）。按「最小改动」纪律未动，仅在 §5 记为已观察项。

### 2.2 Recipe 对称独立核对（结论：**四处齐全一致，无缺漏，无需补齐**）
逐字段核对 `grade / lgg / curves / hsl`（附带 `geometry`）在「写盘 / 读回 / Snapshot / Undo」四处：

**写盘（persistRecipeNow → ProjectStore）**
- `app/entry/src/main/ets/viewmodels/EditorVM.ets:1173` `persistRecipeNow(): void`，构造 `Recipe` 对象：
  - `:1187` `grade: this.grade`
  - `:1191` `lgg: copyLgg(this.lgg)`（此行注释即 v0.41.0 补齐点：「v0.38.0 到 v0.39.1 这里一直漏了 `lgg`：不是存不下去，而是压根没写」）
  - `:1193` `curves: copyCurves(this.curves)`
  - `:1195` `hsl: copyHsl(this.hsl)`（「HSL（v0.41.0）：同样中性也写 24 个 0」）
  - `:1197` `geometry: this.geometry`
  - `:1203` `store.saveRecipe(id, recipe)`；`:1163` `scheduleRecipeSave()` 500ms 防抖、`:1211` `closeSession()` 立即写。
- `app/entry/src/main/ets/services/projectStore.ets`：
  - `:49` `export interface Recipe`，字段 `grade?` `:60`、`lgg?` `:65`、`curves?` `:70`、`hsl?` `:76`、`geometry?` `:82`（均可选，旧配方缺键由 `parse*` 补中性）。
  - `:226-230` `createProject` 的 `stored`：`grade: parseGrade(recipe.grade)` / `lgg: parseLgg(...)` / `curves: parseCurves(...)` / `hsl: parseHsl(...)` / `geometry: parseGeometry(...)`；`:238` `this.writeRecipe(id, stored)`。
  - `:273-277` `saveRecipe` 的 `next`：同五字段逐项写入；`:283` `this.writeRecipe(id, next)`。
  - `:449-450` `writeRecipe` = `this.writeText(\`${this.dir(id)}/recipe.json\`, JSON.stringify(recipe))` —— **整对象序列化，无任何字段被过滤或遗漏**。

**读回（readRecipe → applyRecipe）**
- `app/entry/src/main/ets/services/projectStore.ets:435` `private readRecipe(id): Recipe | null`，`:440` `JSON.parse(text) as Recipe`（整对象读回，不丢字段）。
- `app/entry/src/main/ets/viewmodels/EditorVM.ets:1115` `applyRecipe(recipe: Recipe): void`：
  - `:1136` `this.grade = parseGrade(recipe.grade ?? NEUTRAL_GRADE)`
  - `:1139` `this.curves = parseCurves(recipe.curves)`
  - `:1143` `this.lgg = parseLgg(recipe.lgg)`（注释：「v0.38.0 到 v0.39.1 的 applyRecipe 从来没读回来（重开工程时 LGG 静默失效）」—— v0.41.0 补齐）
  - `:1146` `this.hsl = parseHsl(recipe.hsl)`
  - `:1149` `this.geometry = parseGeometry(recipe.geometry)`
  - 并逐个同步 `committedGrade/committedCurves/committedLgg/committedHsl/committedGeometry`。

**Snapshot（快照结构 + 生成）**
- `app/entry/src/main/ets/viewmodels/EditorVM.ets:273` `export interface Snapshot`：`grade` `:285`、`lgg` `:291`、`curves` `:296`、`hsl` `:302`、`geometry` `:307`（五字段皆在接口中）。
- `app/entry/src/main/ets/viewmodels/EditorVM.ets:3200` `private stateSnapshot(): Snapshot`：`:3207` `grade: this.grade`、`lgg` `:3208`、`curves` `:3209`、`hsl` `:3210`、`geometry` `:3211` —— 五字段全采入快照。

**Undo（applySnapshot 复原）**
- `app/entry/src/main/ets/viewmodels/EditorVM.ets:3236` `private async applySnapshot(snap: Snapshot, layer)`：
  - `:3256` `this.grade = parseGrade(snap.grade)`、`:3258` `lgg = parseLgg(snap.lgg)`、`:3260` `curves = parseCurves(snap.curves)`、`:3262` `hsl = parseHsl(snap.hsl)`、`:3264` `geometry = parseGeometry(snap.geometry)`；末尾 `:3281` `this.scheduleRecipeSave()`（撤销后重新落盘，闭环）。
  - `:2728` / `:2741` undo/redo 均 `this.undoStack.push({ snapshot: this.stateSnapshot(), … })`；`:2733` / `:2746` `applySnapshot(...)`。

**逐字段四处矩阵（✓ = 该处有该字段）**

| 字段 | 写盘 `persistRecipeNow` + `projectStore` | 读回 `applyRecipe` + `readRecipe` | Snapshot `interface`/`stateSnapshot` | Undo `applySnapshot` |
|---|---|---|---|---|
| `grade` | ✓ EditorVM:1187 · projectStore:226/273 | ✓ :1136 | ✓ :285/:3207 | ✓ :3256 |
| `lgg` | ✓ EditorVM:1191 · projectStore:227/274 | ✓ :1143 | ✓ :291/:3208 | ✓ :3258 |
| `curves` | ✓ EditorVM:1193 · projectStore:228/275 | ✓ :1139 | ✓ :296/:3209 | ✓ :3260 |
| `hsl` | ✓ EditorVM:1195 · projectStore:229/276 | ✓ :1146 | ✓ :302/:3210 | ✓ :3262 |
| `geometry` | ✓ EditorVM:1197 · projectStore:230/277 | ✓ :1149 | ✓ :307/:3211 | ✓ :3264 |

- **发现：无缺漏**。HSL 代理自称「补齐 lgg/curves/hsl 持久化对称性」经独立核对**成立**：`lgg` 的历史不对称（v0.38.0–v0.39.1 `persistRecipeNow` 不写、`applyRecipe` 不读）已在 `:1191` / `:1143` 补齐；`hsl` 自 v0.41.0 起四处同步齐全；`curves`/`grade`/`geometry` 亦齐全。因此**未改任何 app 侧代码**。
- **设备 `recipe.json` 应包含的字段结论**：`{ filmId, paperId, print, shoot, frame, grade, lgg, curves, hsl, geometry, sourceWidth, sourceHeight, createdAt, updatedAt }` —— 其中调色五字段 `grade / lgg / curves / hsl / geometry` **均为中性也写**（`copyLgg/copyCurves/copyHsl` 全量拷贝、geometry 直接写），由 `writeRecipe` 整对象 `JSON.stringify` 落盘；读回时 `parse*` 幂等且兼容老配方缺键（补中性、不抛）。单测 `gradeParams.test.mjs` 的「三处持久化与恢复都带上 hsl（且补齐 lgg 的不对称）」用例（§1.3）亦从行为侧印证。

---

## §3 导出落盘（F4/F5）复述

> 按要求**不真机复验**（设备离线）。以下为对 v0.40.0（F4/F5）已落地改动的复述与代码核对，非本轮新验证。

- **F4 根因**：`app/entry/src/main/cpp/napi_init.cpp:86` `bool is_ascii_path(const std::string& s)` 逐字节要求 `0x20..0x7e`（`if (c < 0x20 || c > 0x7e) return false;`）。旧 DI 文件名 `潜影_<时间戳>_<胶片>_di16.tif` 的中文 UTF-8 字节全部 `>0x7e`，引擎在 `stage:"args"` 直接返回、**0 字节落盘**；ArkTS 侧 catch 只写会话日志文件、没有 hilog，真机表现「点了没反应、也没有日志」。
- **修复（三件）**：
  1. **ASCII 文件名**：`app/entry/src/main/ets/services/exportService.ets:1125` `const stem = \`latent_${timeStamp()}_${asciiFileStem(filmId)}_di16\``（`asciiFileStem()` 定义在 `:1004`），与 `:1108-1111` 注释「文件名全 ASCII」一致。
  2. **落盘链 staging → 相册 → `filesDir/exports/` 回退**：`exportDiTiff()` `:1116` 引擎先写 `filesDir/exports` staging（`:607` 目录、`:978` `exportsDir()`）→ `saveDiTiffToGallery()` `:1043`（`:1053` `createAsset(PhotoType.IMAGE,'tif')`、`:1014` `COPY_CHUNK = 1 << 20` 1 MiB 分块、`statSync` 字节数校验、失败 `abandonGalleryAsset()` 收拾空条目）→ 成功且 `keepExportCopy` 关则 `fs.unlinkSync(path)` 删 staging（**默认不留副本**，用户曾要求删「导出同时保留文件副本」）→ 失败 staging 原地回退为 `filesDir` 文件、`galleryError='code=… 原文'` 进 toast 与日志。staging 兼任回退文件，相册失败时不必重写几十 MB。
  3. **`LatentExport` 日志**：`app/entry/src/main/ets/services/exportService.ets:47` `const EXPORT_TAG = 'LatentExport'`（DOMAIN `0xA100`，`:51` INFO / `:58` ERROR），记 native 返回码、目标路径、`saveDocument`/`createAsset` 抛错原文、`fs` errno；一条 `hdc shell hilog -T LatentExport` 可抓全链。
- **F5**：`app/entry/src/main/ets/services/engineLog.ets`（`logParams/logRender/logOverscan/logUndo`，tag `LatentEngine`、DOMAIN `0xA100`，仅 `hilog.isLoggable` 为真才拼串），接点在 `EditorVM` 三处 `set_params`、`engineService` 的 `render/regrade/di` 收尾、`fail()` overscan 识别、`undo/redo`。（该文件与 `exportService.ets` 均在禁改清单，本轮只读核对、未改。）
- **真机证据（F4 代理已验，本轮不重复）**：`qa_tmp/report-v0400-export.md` —— 真机 `2NP0224A10015764`，23:51–23:53 导出两档成功（线性 56,148,194 B / 显示 56,148,182 B，`hdc file recv` 拉回 `qa_tmp/di/`），`via=filesDir`（回退）。
  - 该报告 §7 第 217 行明示：**「相册落地没成功过一次」** —— 真机 `createAsset` 返回 **`code=201 Permission denied`**（`PhotoAccessHelper` 需用户授权，或该机型对 `tif` 扩展名的 CREATE 有限制），所以只验证了**回退路径**，`via=gallery` 成功路径一次未跑通。

> **结论标注（按任务书要求）**：**F4 回退路径已由 F4 代理在真机验证**（`via=filesDir`，两份 TIFF 字节数齐全）；**相册 `code=201` 授权需用户侧同意**（系统授权弹窗需手点），另有 `tif` 扩展名 CREATE 限制的机型假设待排除。本轮设备离线，不碰模拟器/真机、不二次确认成功路径，见 §5。

---

## §4 `.app` 重出与产物核对

### 4.1 `bash engine-ohos/scripts/build-app-release.sh` → 成功
日志 `qa_tmp/build-app-v0410.log`（09:39），关键原始行：
```
==> 预检 release profile
    type=release  bundle=com.latentfilm.app  acls=0 项
==> hvigor release 构建（product=release, buildMode=release）
> hvigor WARN: No signingConfig found for product release      ← 非致命告警，脚本随后 hap-sign-tool 手工签
> hvigor BUILD SUCCESSFUL in 8 s 685 ms
    24M  sha256 8654c57847ffa1ff070549d9f0c3a904b6c862dd7734e79cca688335c5daefad
==> 打 App Pack（assembleApp）
> hvigor BUILD SUCCESSFUL in 3 s 895 ms
==> 签整包（hap-sign-tool sign-app）
    14M  sha256 0e0c21565e234aa152c60a931f4aba02cb07762ace0abf464e8f03043808238b
    versionCode 3901 -> 4100（递增，OK）
==> verify-release --submit
  ok   profile type=release bundle=com.latentfilm.app acls=0 项
  ok   profile 类型 release
RESULT: PASS
```
- 前置 `app/signing/latent-release.{p12,cer,p7b}` 齐全，**本轮无 AGC 侧证书/profile 不匹配报错**，无需伪造记录。脚本自校验 release profile、bundle 名、0 ACL、versionCode 递增、内层 hap 已签名，末尾带 `--submit` 门禁 PASS。
- 副作用：release 签名覆盖 `dist/LATENT-v0.41.0-arm64-sign.hap`（27,617,798 B debug → **24,812,308 B release**），并以已签 hap 覆盖 `.app` 内层；`.app` 亦重签。

### 4.2 产物清单与哈希
```
$ ls -l engine-ohos/dist/LATENT-v0.41.0-arm64-sign.hap engine-ohos/dist/LATENT-v0.41.0.app
24812308  Nov 7 09:39  LATENT-v0.41.0-arm64-sign.hap
14282957  Nov 7 09:39  LATENT-v0.41.0.app

$ sha256sum …
8654c57847ffa1ff070549d9f0c3a904b6c862dd7734e79cca688335c5daefad *LATENT-v0.41.0-arm64-sign.hap
0e0c21565e234aa152c60a931f4aba02cb07762ace0abf464e8f03043808238b *LATENT-v0.41.0.app
```

### 4.3 `unzip -l` 内部 hap
```
Archive:  engine-ohos/dist/LATENT-v0.41.0.app
  Length      Date    Time    Name
---------  ---------- -----   ----
 24812308  2026-11-07 09:39   latent-default.hap
       36  2026-11-07 09:39   pac.json
      789  2026-11-07 09:39   pack.info
---------                     -------
 24813133                     3 files
```
（内层为单个 `latent-default.hap`，即 arm64 release 包；`pac.json` 36 B、`pack.info` 789 B。）

### 4.4 `verify-app` + manifest（bundleName / versionCode 4100 / debug=False）
独立 `hap-sign-tool verify-app`（JAVA `D:\Software\Java\jdk-17\bin\java`，SIGN_TOOL `…/toolchains/lib/hap-sign-tool.jar`），退出 0：
```
INFO - Signature Algorithm: SHA384withECDSA
INFO - Key: EC, key length: 384 bits
INFO - Cert Version: V3
INFO - Digest verify result: true, DigestAlgorithm: SHA-256
INFO - Write certificate chain success!
INFO - verify: Verify success
INFO - verify-app success
VA_EXIT=0
```
解 `.app` 核对清单（python `zipfile` 读 `pack.info` 与内层 `latent-default.hap` 的 `module.json`）：
```
pack.info summary.app : bundleName com.latentfilm.app
                        version.code 4100 · name 0.41.0 · build 1
inner module.json app : bundleName  com.latentfilm.app
                        versionCode 4100
                        versionName 0.41.0
                        debug       False          ← 任务书要求 debug=False ✓
                        buildMode   release
                        bundleType  app · vendor latentfilm
                        minAPIVersion 60100023 · targetAPIVersion 60101024
                        compileSdkVersion 6.1.1.125
RESULT: PASS
```
- **核对结论**：`.app` = `engine-ohos/dist/LATENT-v0.41.0.app` 14,282,957 B / sha256 `0e0c2156…`；内含 3 文件、内层 1 个 hap；bundleName `com.latentfilm.app`、versionCode `4100`、versionName `0.41.0`、`debug=False`（release）；`verify-app` 与 `verify-release --submit` 均 PASS。

---

## §5 未解决 / 未验证

1. **相册 `code=201` 授权（TIFF 真机回退路径的二次确认）— 未完成**：任务书列为三处收尾之一，但设备离线（`hdc list targets` 无真机；`doc/00:4` 记 `2NP0224A10015764` PIN 锁屏后掉线），本轮**未独立二次确认**。`qa_tmp/report-v0400-export.md` §7 记 F4 代理真机 `createAsset` 返回 `code=201 Permission denied`，只跑通 `via=filesDir` 回退、成功路径 `via=gallery` 一次未验证。**需用户侧同意系统授权弹窗**（并在有相册写权限/支持 `tif` CREATE 的机型）后复验。
2. **真机四项验收未执行**：v0.41.0 的 HSL 出图、TIFF 落盘、`LatentEngine` 日志、A6 撤销计数均只有构建/宿主/模拟器证据（见 `qa_tmp/report-v0410-hsl.md` §8、`qa_tmp/report-v0410-wrap.md` §2/§5）；`11-真机测试清单.md` §15.33(29 条)/§15.34(27 条) 共 54 条真机项待跑。
3. **`verify-release.sh` 调用方式**：任务书写 `python …verify-release.sh`，实为 bash 脚本；`python` 直跑 `SyntaxError`（原样见 §1.2），已改用 `bash` 并 PASS。属任务书笔误，非代码缺陷，未改脚本。
4. **`doc/00:50` 历史残留**：`> 当前交付包 v0.34.2（2026-11-06）` 为 v0.34.2 时代存档段，与头部 v0.41.0 并置；非头部、非版本条目，按最小改动纪律未动，仅记录。
5. **`.app` 字节数/sha 逐次不同**：`build-app-release.sh` 每次重出内嵌时间戳，sha 必然变化（`report-v0410-hsl.md` 的 24,812,305 B / `04f1d9bc`、doc/00 旧值 24,812,309 B / `749a9b64`、本轮 24,812,308 B / `8654c578` 皆不同）；已把 `doc/00:3` 刷新为本轮值，属预期，非异常。
6. **构建告警（非阻断）**：`build-app-release.sh` 两次 `WARN: No signingConfig found for product release`（脚本随后用 `hap-sign-tool` 手工签，已 `verify-app success`）、`ArkTS:WARN S8Storage.ets:154/164 'getContext' deprecated`（存量告警，禁改清单外但与本轮无关，未动）。
7. **AGC 侧证书/profile**：本轮 `latent-release.{p12,cer,p7b}` 与 release profile 匹配正常，**无报错可记**；若他机出现不匹配，按脚本预检输出（`type=`/`bundle=`/`acls=`）定位，本轮不伪造。
8. **未触碰清单核对**：`engine-ohos/upstream/**`、`pages/{MainPage,S7Market,S6Settings,About,AboutDetail}.ets`、`model/geometryParams.ets`、`services/{exportService,engineLog}.ets` 全部只读核对、mtime 均 ≤ 2026-11-06 23:40（早于本轮 09:33），**未改**；唯一写入为 `doc/00:3` 与本报告/日志。`app/entry/build-profile.json5` `abiFilters` 仍为 `["arm64-v8a"]`（构建脚本临时改写已还原）。

---

## 摘要（12 行）

1. 接手 OOM 收口代理，110 分钟限额内约 23 分钟完成；先建本报告并每 20 分钟记进度（09:33 / 09:53 / 09:56）。
2. `build-hap.sh --app` BUILD SUCCESSFUL（3 s 737 ms），编译 0 失败、无最小修复、未 `--rebuild-engine`、未碰 upstream。
3. `verify-release.sh` 用 `bash`（非任务书 `python`，后者 SyntaxError）跑 PASS，另 `--submit` 亦 PASS：SPIR-V 44、versionCode 4100、release profile、验签通过。
4. `tests/arkts/run.sh` 全绿（`76 passed, 0 failed` / `ALL OK (gradeParams)`），三个 Python 门禁 invisibles=0 / FR 表 130 引用 0 问题 / market-data 27-7-10 PASS。
5. 版本统一：`app.json5` 确为 4100/0.41.0；`doc/00:3` 头部 v0.41.0（4100）；v0.40.0(F4/F5)@`:34`、v0.41.0(HSL 八带)@`:32` 两条版本条目均在且完整。
6. `doc/00:3` 唯一编辑：交付包/邀测包字节数与 sha 刷新为本轮重出值（24,812,308 B/`8654c578`、14,282,957 B/`0e0c2156`）。
7. Recipe 对称独立核对：`projectStore.ets:49/226-230/273-277/435/449` 与 `EditorVM.ets:1115/1173/3200/3236` 逐字段核对 `grade/lgg/curves/hsl`（+`geometry`）在写盘/读回/Snapshot/Undo **四处齐全一致**。
8. **无缺漏、无需补齐**：HSL 代理「补齐 lgg/curves/hsl 对称」自称成立（历史 lgg 不对称已在 `:1191`/`:1143` 补齐）；设备 `recipe.json` 应含五调色字段，中性也写、`parse*` 幂等兼容老配方。
9. F4 复述：`napi_init.cpp:86 is_ascii_path` 拒中文名 → ASCII 名 + staging→相册→`filesDir/exports` 回退 + `LatentExport` 日志；F5 `engineLog.ets`（禁改、只读核对）。
10. `build-app-release.sh` 重出 `.app` 成功（无 AGC 证书/profile 报错）；`unzip -l` 3 文件（内层 `latent-default.hap` 24,812,308 B），`sha256 .app=0e0c2156…`，`verify-app success`。
11. manifest 核对 PASS：`bundleName com.latentfilm.app` / `versionCode 4100` / `versionName 0.41.0` / **`debug=False`**（release）；`verify-release --submit` RESULT: PASS。
12. 未解决：相册 `code=201` 授权需用户侧同意、设备离线本轮不真机复验（F4 回退路径已由 F4 代理真机验证）；真机四项验收与 54 条清单待跑；`doc/00:50` v0.34.2 历史残留按最小改动未动。
