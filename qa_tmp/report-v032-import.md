# v0.32.0 · 导入来源选择（图库 / 文件）

需求原文（用户 m13883）：**「导入的时候，让用户可以选择是从图库导入还是从文件导入」**

版本号不动（仍 0.32.0）。改动文件只有两个：
`app/entry/src/main/ets/pages/S1Home.ets`、`app/entry/src/main/ets/services/imageService.ets`。
`module.json5` **没有改**：`PhotoViewPicker` / `DocumentViewPicker` 都是系统 UI（picker 走临时授权），
不需要任何 `requestPermissions`，零权限承诺不变。

---

## §1 交互

```
点 FAB（或空态的「导入照片」）
        │
        ▼
  bindSheet「导入照片」  ← 每次都弹（不记忆直接跳转）
   ┌──────────────────────────────────────┐
   │ ▣ 从图库   相册里选，最多 9 张   [上次] │  ← 上次用过的那条：accent 色 + accentGhost 底 + 「上次」
   │ ▤ 从文件   文件管理里选 · JPG / PNG /  │
   │            HEIC / DNG / TIFF          │
   └──────────────────────────────────────┘
        │ 选中一条 → 面板关 → onDisappear 之后才拉 picker
        ▼
  系统图库（多选 ≤9）  或  系统文件选择器（多选 ≤9，后缀过滤「图片」）
        │
        ▼
  逐张：判格式 → （文件来源先拷进 cacheDir）→ 解码 → 落盘项目
        │
        ├── 单张：直接进编辑器（FR-24，不弹选胶片）
        └── 多张：留在首页，toast「已导入 N 张」
```

要点：

- **不是**「记住上次就直接跳」：面板每次弹（用户只要求「能选」）。记忆只用来高亮，
  键是 preferences `import_source`（库 `latent_import`），默认 `gallery`。
- 面板挂在 FAB 外面那层 `Row` 上（`S1Home.ets:1507`），因为 `fab()` 自己已经有一个
  `bindSheet`（选胶片），同一组件挂两个会互相覆盖。
- 选完不立刻拉 picker，而是置 `pendingSource` 关面板，在 `onDisappear`（`S1Home.ets:1516`）
  里再拉——否则 sheet 的收起动画会和系统 picker 抢窗口。
- 长按 FAB 仍是 RAW 专用入口（`pickRawDocument`，未改），`accessibilityText` 已改成
  「导入照片（图库或文件），长按导入 RAW」。

---

## §2 两条链路表

两条路径**只有前两格不同**，从 `decodeOne` 开始完全共用同一份代码（没有第二套解码逻辑）。

| 步骤 | 从图库 | 从文件 |
| --- | --- | --- |
| ① 入口 | FAB `onClick` → `S1Home.ets:963` → `openImportSheet()` `S1Home.ets:409` | 同一入口（空态按钮 `S1Home.ets:1005` 也走它） |
| ② 读上次来源 | `loadImportSource()` `imageService.ets:556` | 同左 |
| ③ 选择面板 | `importSourceSheet()` `S1Home.ets:1376` / `sourceRow()` `S1Home.ets:1338` | 同左 |
| ④ 落选择 + 关面板 | `chooseImportSource()` `S1Home.ets:421` → `saveImportSource()` `imageService.ets:565` | 同左 |
| ⑤ 真正拉 picker | `pickAndCreate('gallery')` `S1Home.ets:442` → `pickImportUris()` `imageService.ets:512` → `pickFromGallery()` `imageService.ets:473` → `PhotoViewPicker` `imageService.ets:478`（`MIMEType = IMAGE_TYPE`, `maxSelectNumber = 9`） | `pickAndCreate('files')` → `pickImportUris()` → `pickFromFiles()` `imageService.ets:484` → `DocumentViewPicker(context)` `imageService.ets:488`（`fileSuffixFilters = ['图片\|.jpg,.jpeg,.png,.heic,.heif,.dng,.tif,.tiff,.webp']`, `maxSelectNumber = 9`） |
| ⑥ 格式预判 | `isSupportedImageUri()` `imageService.ets:537`（`S1Home.ets:484` 调用） | 同左（后缀过滤有的机型不生效，这里兜一层） |
| ⑦ 拷贝到沙箱 | **不拷**：直接读 picker 给的可读 uri | `stageIncoming()` `S1Home.ets:492` → `imageService.ets:244`（`fs.openSync` + 写 `cacheDir/incoming_<ts><ext>`） |
| ⑧ 读字节 | `readPhoto()` `S1Home.ets:611` | 读的是沙箱路径，同一个 `readPhoto()` |
| ⑨ 解码 | `decodeOne()` `S1Home.ets:635` → `prepareImage()` `imageService.ets:187`（像素预算 `openPixelBudget()`） | 同左 |
| ⑨' 16bit TIFF 分支 | `isTiffUri()` `S1Home.ets:624` → `stageTiff()` `imageService.ets:215` → `prepareTiff()` `imageService.ets:292` | 同样命中（沙箱文件名保留 `.tif` 后缀，`stageTiff` 再拷一次到固定名） |
| ⑩ 超上限判定 | `sourcePixels > OPEN_PIXELS_HIGH`（24 MP）`S1Home.ets:502` | 同左 |
| ⑪ 落盘 | `createFrom()` `S1Home.ets:648` → `createProject()` `projectStore.ets:132` | 同左 |
| ⑫ 打开编辑器 | `openEditor()` `S1Home.ets:785`（单张时；多张留在首页） | 同左 |

---

## §3 失败文案（每种原因不同的一句 + 一行 `[IMPORT]` 日志）

| 场景 | 判定点 | toast | 日志（hilog `LatentImport`，`[IMPORT]` 前缀） |
| --- | --- | --- | --- |
| 用户取消 | `pickImportUris` 空数组 / 错误文案含 cancel（`imageService.ets:512`） | 「已取消」 | `[IMPORT] cancel source=gallery\|files` |
| 权限被拒 | `code === 13900012` 或文案含 permission/denied（`classifyPickError` `imageService.ets:497`） | 「没有访问权限，请在系统设置里允许后再试」 | `[IMPORT] pick error source=… code=13900012 msg=…` |
| 选择器打不开 | 其它异常 | 「打开相册失败」/「打开文件失败」 | 同上一行（code/msg 原样） |
| 不是图片 | `isSupportedImageUri()` 为 false（`S1Home.ets:484`） | 「不是支持的图片格式」 | `[IMPORT] reject not-image source=files` |
| 拷贝失败 | `stageIncoming()` 返回空串（`S1Home.ets:492`） | 「读取失败，换个位置再试」 | `[IMPORT] copy failed source=files` |
| 解码失败 | `decodeOne()` 抛错（`S1Home.ets:514`） | 「这张照片读不出来」（单张） | `[IMPORT] decode failed source=… msg=<真原因>` |
| 项目到 50 张上限 | `isProjectLimitError()` | 「已到 50 张上限，先删几张旧照片（本次导入 N 张）」 | 无（沿用旧逻辑） |
| 原图超引擎上限 | `sourcePixels > OPEN_PIXELS_HIGH`（`S1Home.ets:502`） | **系统 toast**「原图 N MP 超过 24 MP 上限，已缩图导入」 | `[IMPORT] oversize srcPx=… budget=…` |

超上限那条为什么用系统 toast：单张导入会立刻 `router.pushUrl` 进编辑器，页内 `this.toast`
会被编辑器盖住（等于没提示），所以走 `this.getUIContext().getPromptAction().showToast()`
（`showImportNotice()` `S1Home.ets:432`），它挂在窗口上，跳页后仍然可见。

多选时只有「一张都没成」才报具体原因；部分成功报「已导入 N 张，M 张失败」，
其中 M 把「非图片 / 拷不动 / 解码失败」都算进去（`S1Home.ets:539` 的 `bad`）。

---

## §4 编译与静态证据

### 4.1 编译（`bash engine-ohos/scripts/build-hap.sh --app`）

```
> hvigor BUILD SUCCESSFUL in 10 s 557 ms
==> verify-app
11-06 08:38:22.238  INFO - verify: Verify success
11-06 08:38:22.238  INFO - verify-app success
  dist/LATENT-v0.32.0-arm64-unsigned.hap   25147191  01b25bc6 24M
  dist/LATENT-v0.32.0-arm64-sign.hap       25242053  28bb9b2c 25M   ← 签名包 25,242,053 B
  HAP 内 .spv: 44（期望 44）
  1324536  libs/arm64-v8a/liblatent.so
```

### 4.2 静态 grep

```
$ grep -n "PhotoViewPicker\|DocumentViewPicker\|import_source\|\[IMPORT\]" \
    app/entry/src/main/ets/pages/S1Home.ets app/entry/src/main/ets/services/imageService.ets
app/entry/src/main/ets/pages/S1Home.ets:575:      const documentPicker = new picker.DocumentViewPicker(getContext(this));
app/entry/src/main/ets/pages/S1Home.ets:1374:  /** 导入来源面板（v0.32.0）：两行，图库（现状）/ 文件（DocumentViewPicker）。 */
app/entry/src/main/ets/services/imageService.ets:442:const IMPORT_SOURCE_KEY = 'import_source';
app/entry/src/main/ets/services/imageService.ets:457:/** 一行 `[IMPORT]` 日志：真机上 `hdc hilog | grep IMPORT` 就能把整条导入链路串起来。 */
app/entry/src/main/ets/services/imageService.ets:459:  hilog.info(IMPORT_LOG_DOMAIN, IMPORT_LOG_TAG, '[IMPORT] %{public}s', line);
app/entry/src/main/ets/services/imageService.ets:478:  const viewPicker = new picker.PhotoViewPicker();
app/entry/src/main/ets/services/imageService.ets:488:  const documentPicker = new picker.DocumentViewPicker(context);
```

（`S1Home.ets:575` 是**原本就有**的 RAW 入口 `pickRawDocument`，不是本次新增；
本次新增的两条 picker 都在 `imageService.ets:478` / `imageService.ets:488`。）

### 4.3 产物自检：HAP 里的两条文案

`strings` 在本机 git-bash 不存在，改用等价的字节查找（UTF-8 字面量在 `modules.abc` 里的出现次数/偏移）：

```
$ unzip -o -q engine-ohos/dist/LATENT-v0.32.0-arm64-sign.hap -d qa_tmp/hapx
$ python -c "data=open('qa_tmp/hapx/ets/modules.abc','rb').read(); ..."
modules.abc 1594664 bytes
  从图库             count=1 offset=314888
  从文件             count=1 offset=314928
  相册里选            count=1 offset=314899
  文件管理里选          count=1 offset=314939
  上次              count=5 offset=269981
  import_source    count=1 offset=328677
  [IMPORT]         count=1 offset=328317
  已取消             count=1 offset=315046
  没有访问权限          count=1 offset=315065
  不是支持的图片格式       count=1 offset=315392
  读取失败            count=5 offset=308152
  超过 24 MP 上限       count=1 offset=315490
```

（「上次」「读取失败」的 5 次命中含其它页面的同名字串，非本次新增的多份副本。）

### 4.4 门禁

```
$ bash engine-ohos/tests/arkts/run.sh
  30 passed, 0 failed
  21 passed, 0 failed
  rawGuard: all passed
  splitMath: all passed
  9 passed, 0 failed
  13 passed, 0 failed
  12 passed
  printui: 21 passed, 0 failed
  8 passed

$ python engine-ohos/scripts/check-invisibles.py .
  没有不可见字符            (exit 0)

$ python engine-ohos/scripts/check-fr-table.py
  FR 表实现位置：检查 86 个引用，问题 0 个   (exit 0)
```

---

## §5 未验证（**设备不在**：`hdc list targets` → `[Empty]`）

以下全部只做了代码级 / 编译级验证，真机项一律未跑：

1. **文件选择器是否真的列出图片**：`fileSuffixFilters = ['图片|.jpg,…']` 在 EMUI/HarmonyOS
   各版本的表现（描述串是否显示、`.DNG/.TIF` 是否被过滤掉）未在真机确认。
2. **面板收起 → picker 拉起的时序**：`onDisappear` 后才拉 picker 是否彻底消除「picker 被
   sheet 压住」的现象，需要在真机看一次动画（模拟器无动画参考价值）。
3. **系统 toast 能否盖住编辑器**：`getPromptAction().showToast()` 在 `router.pushUrl` 之后
   是否仍然可见（预期可以，但未在真机看过）。
4. **取消/权限失败的返回形态**：真机取消是「空数组」还是「抛 13900042」，以及
   `classifyPickError` 的文案兜底是否覆盖真机语言包（中文 `已取消` 不含 `cancel`）。
   还要确认 `[IMPORT]` 日志能在 `hdc hilog` 里按 tag `LatentImport` 过滤出来。
5. **超 24 MP 的真实照片**：手头没有 >24 MP 的样本文件，`oversize` 分支只验证了逻辑路径
   （`sourcePixels > OPEN_PIXELS_HIGH`），没有真机跑过一张 45 MP 的 DNG。
6. **多选 9 张文件的拷贝耗时**：`stageIncoming` 是同步读写，9 张 25 MB 的 HEIC 会不会
   在 `busy` 遮罩期间卡住 UI 线程，未测。

---

## 摘要（12 行）

1. 需求：导入时让用户选「从图库」还是「从文件」（用户 m13883），版本号不动。
2. 首页导入 FAB / 空态按钮改为先弹 `bindSheet`「导入照片」，两行：从图库、从文件。
3. 面板每次弹，不记忆跳转；只把上次来源高亮成「上次」（preferences `import_source`，默认图库）。
4. 选完先关面板，在 `onDisappear` 再拉 picker，避免收起动画和系统 picker 抢窗口。
5. 两条来源的 picker 差异全部收进 `imageService` 新增段（`ImportSource`/`pickImportUris`/`isSupportedImageUri`/`load|saveImportSource`/`logImport`）。
6. 文件来源多一步：`stageIncoming()` 把 `file://` uri 拷进 `cacheDir`，之后与图库路径**共用** `readPhoto → decodeOne → prepareImage/prepareTiff → createFrom → openEditor`。
7. 失败分四类文案：已取消 / 没有访问权限 / 不是支持的图片格式 / 读取失败，另加解码失败兜底。
8. 每类失败都打一行 `[IMPORT]` hilog（tag `LatentImport`，domain 0xA102），带 source 和真原因。
9. 超 24 MP 不再静默缩图：`sourcePixels > OPEN_PIXELS_HIGH` 时给系统 toast「原图 N MP 超过 24 MP 上限，已缩图导入」并落日志。
10. 编译通过：`verify-app success`，签名 HAP 25,242,053 B（v0.32.0-arm64）。
11. 静态证据：`modules.abc` 里能查到「从图库」「从文件」「import_source」「[IMPORT]」等字面量；三套门禁全绿。
12. 未验证 6 项（摘要节同 §5）：真机 picker 过滤/时序、系统 toast 跨页、取消返回形态、超 24 MP 实拍样本、9 张同步拷贝耗时。
