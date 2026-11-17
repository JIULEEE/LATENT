# v0.34.2 应用层审查修复报告（第二轮 · ArkTS）

> 任务书：`qa_tmp/review-v0341-round2.md`（第二轮审查）里**应用层（ArkTS）**的 3 blocker + 7 major。
> C++ 侧 M1/M2/M3 由另一子代理处理，本轮**未碰** `app/entry/src/main/cpp/**`。
> 版本：`app/AppScope/app.json5` → `versionName 0.34.2` / `versionCode 3402`。
> 允许改动范围：`pages/S1Home.ets`、`pages/S8Storage.ets`、`services/{imageService,intentService,exportService,storageService,projectStore,marketConfig}.ets`、`module.json5`（仅 B3）、`app.json5`、`doc/**`、`engine-ohos/tests/arkts/**`。
> 未越界：`pages/S2Editor.ets`、`pages/S7Market.ets`、`pages/EditorGuidePage.ets`、`components/GlassTopBar.ets`、`model/marketData.ets`、`cpp/**` 一行未改。
> 限制说明：`EntryAbility.ets` 也不在允许清单里，所以「多图整批」的传递**没有**改 Ability，而是放进 `intentService` 的模块级队列（`parseIncoming` 与 `S1Home` 消费在同一个 ArkTS 进程、同一份模块实例）。

---

## §1 B1（blocker）：导入路径从不 `disposePrepared`，native `g_prepared` 无界增长

**根因（一句）**：native 的 `g_prepared` 是**无界 map**，只有 `ReleasePrepared`（`napi_init.cpp:1019-1025`）会 erase，而 ArkTS 侧唯一的归还入口 `imageService.disposePrepared()` 在**导入链路上 0 调用点**——`S1Home` 把 `PreparedImage` 交给 `createProject` 之后就把对象丢了，于是每导一张照片就永久漏一份 144–288 MB 线性缓冲。

**改前（`app/entry/src/main/ets/pages/S1Home.ets`，多选/文件/分享/单张 RAW 都是这个形状）**

```
        const id = await this.createFrom(imported.prepared, defaultFilm, imported.tifPath);
        created += 1;
...
    const meta = await this.store().createProject(prepared.rgba, prepared.width, prepared.height,
      recipe, tifPath);
    return meta.id;
```

**改后（`S1Home.ets#createFrom`，`finally` 是唯一的回收点）**

```
    try {
      const meta = await this.store().createProject(prepared.rgba, prepared.width, prepared.height,
        recipe, tifPath);
      return meta.id;
    } finally {
      // 顺序无所谓：token 还给 native，副本从缓存里删掉。两个都是「用完即弃」。
      await disposePrepared(prepared);
      this.discardTemps(temps);
    }
```

覆盖的路径（全部经过 `createFrom`，所以全部有回收）：相册多选 `pickAndCreate`、长按「+」选文件 `pickRawDocument`、分享/打开方式 `importExternalBatch`、样张/换胶片 `createWithFilm`（`nativeToken: ''`，`disposePrepared` 内部直接 return，不误伤）。

**附加：让「没泄漏」变成可验证的**

- `imageService.ets` 增加 native 计数镜像：`let preparedLive: number = 0;` + `trackPrepared(token)` / `untrackPrepared(token)`，每建/还一个槽写一行 `prepared +1 live=N tokenLen=…` / `prepared -1 live=N tokenLen=…`（`logImport` → `latent.log`），并导出 `preparedLiveCount()`。
- `disposePrepared()`、`releaseTokenQuietly()` 两条归还路径都减计数，所以「导入 3 次后 live 回到 0」是真机上一条 grep 就能确认的证据：

```
hdc shell "grep -c 'prepared +1' /data/app/el2/100/base/com.latentfilm.app/haps/entry/files/latent.log"   # 期望 3
hdc shell "grep 'prepared' .../latent.log | tail -3"                                                        # 期望 live=0
```

**代码级证明（无真机也能查）**：`grep -rn "disposePrepared(" app/entry/src/main/ets` → `pages/S1Home.ets` **0 → 3**（`createFrom` 的 finally、bogus 分支、`createWithFilm` 之外的 bogus 清理）；`modules.abc` 里 `disposePrepared` 符号存在（字符串池 1 条，源里 3 个调用点）。

---

## §2 B2：预览读短写时 token 已建未释放，回退再叠一份

**根因（一句）**：`prepareTiffOnly` / `prepareRaw` 在 `prepareTiffNative`/`prepareRawNative` 成功之后才读预览缓冲，读短了直接 `throw`——**token 从那一行起就没人管了**；`prepareTiff` 的算术回退还会在同一张图上再建一个 token，一次失败叠两份。

**改前（`services/imageService.ets`，两条路同构）**

```
    const rgba = new ArrayBuffer(width * height * 4);
    const file = fs.openSync(previewPath, fs.OpenMode.READ_ONLY);
    try {
      const got = fs.readSync(file.fd, rgba);
      if (got < rgba.byteLength) throw new Error(`预览缓冲不完整 ${got}/${rgba.byteLength}`);
    } finally { fs.closeSync(file); }
    return { rgba, width, height, ..., nativeToken: token };
```

**改后**

```
  beginTempWrite();
  try {
    const rgba = new ArrayBuffer(width * height * 4);
    ...  // 读预览 + 尺寸闸门
    trackPrepared(token);
    return { rgba, width, height, ..., nativeToken: token };
  } catch (error) {
    await releaseTokenQuietly(token);   // ← 先归还，再往外抛（回退不会叠第二份）
    throw (error instanceof Error ? error : new Error(`${error}`));
  } finally {
    endTempWrite();
  }
```

配套：`releaseTokenQuietly(token)` 统一「native 侧已经不在也当成功」，`prepare*` 系列现在语义一致——**函数抛错时绝不带走一个活着的 token**。

---

## §3 B3：`module.json5` 声明 9 张，`intentService` 只取 `stream[0]`

**根因（一句）**：`parseIncoming` 用 `firstString(params[PARAMS_STREAM])` 只读数组第一个元素，而 `module.json5` 三条 `uris` 都写了 `maxFileSupported: 9`——系统把 9 张交进来，应用只处理 1 张，另外 8 张**既不报错也不提示**。

**选择：取全部（不是改成单张）**。理由三条：
1. 批量导入入口**已经存在**（`S1Home#pickAndCreate` 就是「解一张、落一张、下一张」的逐张循环，带 `MAX_IMPORT = 9` 与超上限提示），只是分享那条路没接上；
2. 「改单张」会让用户在图库里多选 9 张分享时被系统截成 1 张，且要连带删掉 `maxFileSupported` 与多文件 action，能力净减；
3. 声明与行为对齐后，`maxFileSupported: 9` 才是真话，`verify-release.sh` 的 manifest 检查也不必再打折扣。

**改前（`services/intentService.ets`）**

```
  const uri = firstString(params[wantConstant.Params.PARAMS_STREAM]);
  if (uri.length === 0) return null;
  return { uri: uri, source: want.action === ACTION_SEND_DATA ? 'share' : 'open' };
```

**改后**

```
  const all = pickUris(want);                 // want.uri + stream 全部，去重，上限 MAX_INCOMING = 9
  if (all.length === 0) return null;
  if (!isImage(want.type, all[0])) return null;
  pendingUris = all;                          // 模块级队列，S1Home 用 takePendingUris() 取走即清
  return { uri: all[0], source: ..., uris: all };
```

`S1Home` 侧：`consumePendingImage()` → `takePendingUris(first)` → 新入口 `importExternalBatch(uris)`（逐张 `localizeIncoming` → `prepareImported`/`prepareImage` → `createFrom`，每张各自 dispose/删中转；单张仍 `openEditor`，多张只提示「已导入 N 张」）。

`module.json5`（同一 B3）：`sendData` / `sendMultipleData` / 无 `linkFeature` 的 `viewData` 各补一条 `{ "scheme": "file", "utd": "general.raw-image" }`——RAW 虽然在 `image/*` 下，但按 UTD 精确匹配的入口不会把 DNG/RAF 当 `general.image`，不写就看不到本应用。

**代码级证明「9 张都进流程」**：`parseIncoming` 返回 `uris.length = min(9, stream 条数)`；`importExternalBatch` 对 `uris` 做 `for (let i = 0; i < uris.length; i++)` 全量循环（无 break 除「50 张上限」与异常外），每张独立 `try/catch` 计数 `created/failNote`，收尾 toast `已导入 N 张，M 张失败`。真机确认项见 §6。

---

## §4 M4–M10

### M4 `writeSync` 返回值不检查 + 秒级文件名 `TRUNC` 覆盖（`services/exportService.ets`）

**根因（一句）**：`fs.writeSync` 返回「实际写了多少」，旧代码完全不看；磁盘满/配额被掐时短写不抛错，于是把半截 JPEG 当成功（`exports/` 里是坏文件、图库里是打不开的图）；同时文件名只到秒且 `openSync` 带 `TRUNC`，同一秒内两次导出后者覆盖前者。

改前 / 改后：

```
-  if (bytes.byteOffset === 0 && ...) { fs.writeSync(fd, bytes.buffer); } else { ... fs.writeSync(fd, buf); }
+  if (bytes.byteOffset === 0 && ...) { writeSyncChecked(fd, bytes.buffer as ArrayBuffer); } else { ... writeSyncChecked(fd, buf); }

-  fs.writeSync(file.fd, buf);
-  return fs.statSync(path).size;
+  writeSyncChecked(file.fd, buf);
+  const size = fs.statSync(path).size;
+  if (size !== bytes.length) throw new Error(`落盘字节不符 ${size}/${bytes.length}`);
+  return size;
```

新增 `writeSyncChecked(fd, buf)`（短写即 `throw new Error(\`写入不完整 ${wrote}/${buf.byteLength}\`)`，走既有的「关 fd + unlink 半截文件 + 抛出」回滚）；`timeStamp()` 加毫秒 `pad3(now.getMilliseconds())`；`writeFilesCopy` 用新 `uniquePath()`（存在则 `_2…_99`）并在 `FileCopy` 里带回最终 `name`，`SavedFile.name` 与磁盘一致。

### M5 「临时文件」= 整个 cacheDir，只保护 `exports`（`services/storageService.ets` + `pages/S8Storage.ets`）

**根因（一句）**：`temps` 目标是 `cacheDir` 整目录递归删，只在「导出中」跳过 `exports`——导入进行中清一次临时文件，就把正在被 `copyFileSync` 读的 `import_*.tif` 或 native 刚写完的 `*_preview.rgba` 删掉。

```
- { id:'temps', ..., path: context.cacheDir, kind:'dir', action:'clear', clearable:true }
+ { id:'temps', ..., path: context.cacheDir, kind:'temps', action:'clear', clearable:true }

- if (spec.kind === 'crash') return await purgeCrashLogs(spec.path);
+ if (spec.kind === 'crash') return await purgeCrashLogs(spec.path);
+ if (spec.kind === 'temps') { if (tempWriteBusy()) return 0; return await purgeTemps(spec.path); }
```

白名单：`TEMP_FILE_NAMES = ['tiff16_preview.rgba','raw_preview.rgba','latent-crash.log']`、`TEMP_FILE_PREFIXES = ['import_','incoming_']`、并以 `.log` 结尾兜底；`isTempFileName()` 只对 cacheDir **顶层**生效（不递归）。并发保护：`beginTempWrite()/endTempWrite()` 计数（`stageTiff`、`stageIncoming`、`prepareTiffOnly`、`prepareRaw`、`S1Home#decodeOne` 各自包一层），`tempWriteBusy()` 为真时 `clearTarget('temps')` 直接返回 0；`S8Storage` 加 `cacheBusy()`（导出中或临时文件在用）挡按钮与「全部清理」，并给出「正在导入或导出，稍后再清临时文件」的状态文案。

### M6 多选导入缺尺寸闸门（`pages/S1Home.ets`）

**根因（一句）**：尺寸闸门只写在「单张 RAW」那条路（`pickRawDocument` 的 `probeVerdict`），相册多选/分享进来的 8×8「不报错假图」会当成正常项目落盘；那条 `return` 分支还既不 `disposePrepared` 也不删 staged。

```
- const id = await this.createFrom(imported.prepared, defaultFilm, imported.tifPath);
+ // 闸门下沉到 createFrom（四条导入路径的唯一汇合点），bogus 分支先 release 再抛
+ const shortSide = Math.min(prepared.width, prepared.height);
+ if (shortSide < MIN_IMPORT_SIDE) { await disposePrepared(prepared); this.discardTemps(temps);
+   throw new Error(`只解出 ${prepared.width}×${prepared.height}，不是有效画面`); }
```

阈值 `MIN_IMPORT_SIDE = 16` 而**不是** `probeVerdict` 的 `MIN_SIDE = 200`：200 是 RAW 预览判定口径，直接拿来做通用闸门会把用户 150×150 的小图判死（v0.34.1 能导）。RAW/TIFF 的 8×8 假图已在 `imageService` 里按 RAW 口径拦掉，这里只挡「根本不成图」。`pickRawDocument` 的 bogus 分支补 `await disposePrepared(prepared); this.discardTemps(imported.temps);`。

### M7 `createProject` 失败无回滚 → 孤儿目录不可见不可删（`services/projectStore.ets`）

**根因（一句）**：`mkdirSync` 之后任一步抛错（缩略图编码、写 `recipe.json`、容量上限），函数直接往外抛，目录留在 `filesDir/projects/` 下；`listProjects` 只列出 `readRecipe !== null` 的，于是这些目录**既不在界面上、也没有入口删**。

```
- fs.mkdirSync(dir, true);
- ...（建 source.jpg / thumb / source.tif / writeRecipe，没有 try）
- return this.metaOf(id, stored);
+ fs.mkdirSync(dir, true);
+ try { ...  return this.metaOf(id, stored); }
+ catch (error) { this.removeDir(dir); LogService.append(this.logPath, 'project',
+   `create FAILED id=${id} rolled-back error=${reason}`); throw ...; }
```

另加清理入口 `sweepOrphans()`（`listFileSync(root)` → 跳过非目录、跳过 `readRecipe !== null`、`ORPHAN_MIN_AGE_MS = 60_000` 保鲜期内不动 → `removeDir`），由 `S1Home.aboutToAppear` 调一次。**保鲜期**是必须的：刚 `mkdirSync` 还没写 `recipe.json` 的目录「长得和孤儿一模一样」，撞上正在进行的导入就会被误删。

### M8 `cacheDir/import_*.tif` 永不删，RAW 双份拷贝（`pages/S1Home.ets`）

**根因（一句）**：`stageTiff` 把源拷成 `cacheDir/import_<ts>.tif` 交给 native，`createProject` 又把同一份拷成 `<project>/source.tif`——原缓存那份从来没人删，一张 RAW 就是「项目目录一份 + 缓存一份」。

```
- const staged = stageTiff(context, uri, `${Date.now()}`);
- const prepared = await prepareTiff(context, staged, logPath);
- return { prepared: prepared, tifPath: staged };
+ const staged = stageTiff(context, uri, `${Date.now()}`);
+ const temps: string[] = []; if (staged.length > 0) temps.push(staged);
+ if (sourceTemp.length > 0) temps.push(sourceTemp);
+ try { const prepared = await prepareTiff(context, staged, logPath);
+   return { prepared: prepared, tifPath: staged, temps: temps }; }
+ catch (error) { this.discardTemps(temps); throw ...; }
```

`Imported` 增 `temps: string[]`；`createFrom(..., temps)` 在 `finally` 里 `discardTemps`（成功删、失败也删）；`decodeOne` 失败分支先删再抛；`importExternalBatch` 把 `incoming_*` 那份也记进 `temps`。删除走 `imageService#discardStaged`（只认 `cacheDir` 下 `import_`/`incoming_` 前缀，别的一概不碰）。

### M9 `isTiffUri` 用 `includes('.tif')` 子串匹配（`pages/S1Home.ets`）

**根因（一句）**：`lower.includes('.tif')` 会把 `notes.tif.txt`、`photo.tiff.bak`、目录名带 `.tif` 的普通 JPEG 都当成 16bit TIFF，白拷一份进 cacheDir、送进 TIFF 解码器失败、再在 RAW 回退里白解一遍。

```
- const lower = uri.toLowerCase();
- return lower.includes('.tif');
+ const ext = extensionOf(uri);            // rawGuard：剥查询串 → 取最后一段 → 小写
+ return ext === '.tif' || ext === '.tiff';
```

### M10 `preferences.flush()` 未 await（`services/marketConfig.ets`）

**根因（一句）**：`flush()` 是异步的，三处（`saveOrder` / `migrateUnlockedFilms` / `saveLiveCards`）都没等；连续两次保存会并行落盘，后发起的可能先写完——页面看到的顺序在重启后「回去了」，中间插一次 `loadHidden` 还可能是半截值。

```
- prefs.flush();
+ enqueueFlush(prefs);   // 串成一条链，前一次 flush() resolve 之后才发下一次
```

实现：`let writeChain: Promise<void> = Promise.resolve();` + `enqueueFlush(prefs)`（`writeChain = writeChain.then(() => prefs.flush()).catch(() => {})`，同步 `putSync` 之后入队）。**「写完之后 `loadHidden` 读到新值」**由 `putSync` 的同步内存语义保证（同进程 `getSync` 立即可见），队列保证的是**落盘顺序**不交叉；`saveOrder` 的三个形参未变，调用方（S7Market/S6Settings）都不用改。

---

## §5 门禁

| 门禁 | 命令 | 结果 |
|---|---|---|
| 构建 | `bash engine-ohos/scripts/build-hap.sh --app` | **BUILD SUCCESSFUL**（15s），产物 `dist/LATENT-v0.34.2-arm64-sign.hap` 27,224,543 B / 未签名 27,107,200 B |
| 发布 | `bash engine-ohos/scripts/verify-release.sh engine-ohos/dist/LATENT-v0.34.2-arm64-sign.hap` | **RESULT: PASS**（SPIR-V 44、profiles 34、字体 5、`versionName 0.34.2`、`versionCode 3402`、权限解析自检 5/5、2 项权限 reason 逐项、源码无运行期权限申请、arm64-v8a、4 个符号、材料封面/rawfile 引用齐全、**源码与文档无不可见字符**、**FR 对照表实现位置可解析**、验签通过） |
| 单测 | `bash engine-ohos/tests/arkts/run.sh` | 全 PASS（末组 `renderLifecycle` **PASS 30/30**，其余组同 v0.34.1） |
| 不可见字符 | `python engine-ohos/scripts/check-invisibles.py .` | exit 0 |
| FR 表 | `python engine-ohos/scripts/check-fr-table.py` | `检查 102 个引用，问题 0 个` |
| 字节码回读 | `grep -o <sym> modules.abc \| wc -l` | `disposePrepared` 1（字符串池；源里 S1Home 调用点 0→3）、`discardStaged` 1、`isStagedCopy` 1、`sweepOrphans` 1、`writeSyncChecked` 1、`importExternalBatch` 1、`takePendingUris` 1、`purgeTemps` 1、`isTempFileName` 1、`tempWriteBusy` 1、`uniquePath` 1、`enqueueFlush` 1、`preparedLiveCount` 1、`MIN_IMPORT_SIDE` 1 |

> 说明：`modules.abc` 的字符串池会去重，所以「次数」体现为符号存在 + 源码调用点数；旧包里这批符号**一个都没有**（都是本轮新增），可直接对比。

---

## §6 未验证 / 已知取舍

1. **真机内存**（B1 的最终证据）：需要装 `LATENT-v0.34.2-arm64-sign.hap`，导 3 张 24MP 后 `grep 'prepared' latent.log`，期望 `+1` 三次、`-1` 三次、末行 `live=0`。本轮只做到「代码级：所有导入路径都经 `createFrom` 的 finally」+「符号回读」。
2. **真机多图分享**（B3）：9 张从图库分享，期望 toast「已导入 9 张」而不是 1 张；还需确认机型图库是否按 `sendData`/`sendMultipleData` 把 `PARAMS_STREAM` 填满 9 条（不同 ROM 行为不同）。
3. **RAW 分享可见性**：新增的 `general.raw-image` UTD 是否让 DNG/RAF 出现在分享面板，只能真机点。
4. **TIFF 尺寸闸门副作用**：`prepareTiffOnly` 现在用 `probeVerdict`（`MIN_SIDE = 200`）拦 bogus，因此**短边 < 200px 的 16bit TIFF 会被拒**（旧版能进）。判断是按「够不够印一张」取的；若后续要收小图，应改成与 `MIN_IMPORT_SIDE` 同口径。
5. **M5 的并发保护是进程内计数**：跨进程（如系统清理）无法拦；且 `tempWriteBusy()` 为真时「临时文件」行会灰掉，若导入卡住用户可能等不到按钮可用（有状态文案提示，但没有强制解锁）。
6. **M7 扫孤儿的时机**：只在首页 `aboutToAppear`；若用户长期不进首页，孤儿目录会留到下次启动。
7. **M4 的字节校验只在 `filesDir/exports` 副本与 `writeJpeg` 路径**；图库 fd 直写路径（`packToFd`）只有短写检查，没有「关闭后 stat」校验（图库 fd 不可 stat）。
8. **M10 没有单测**：`preferences` 只能在设备上跑，串行化的效果（两次快速保存后重启仍为新顺序）本轮未做真机回归。

---

## 摘要（14 行）

1. 版本 `0.34.2 / 3402`；`build-hap.sh --app` + `verify-release.sh` + `tests/arkts/run.sh` + `check-invisibles.py` + `check-fr-table.py` 全绿。
2. B1：`S1Home#createFrom` 的 `finally` 统一 `disposePrepared` + 删中转副本，导入四条路全覆盖；`grep -c "disposePrepared(" pages/S1Home.ets` 从 0 → 3。
3. B1 证据链：`imageService` 新增 `prepared +1/-1 live=N` 日志镜像 native `g_prepared`，真机导 3 次后 `live` 必须回到 0（本报告 §6.1 待跑）。
4. B2：`prepareTiffOnly`/`prepareRaw` 的预览读整段包 try/catch，失败先 `releaseTokenQuietly` 再抛，RAW 回退不再叠第二份。
5. B3：选「取全部」——`pickUris` 收整批 + `takePendingUris` 模块队列 + `S1Home#importExternalBatch` 逐张落盘，`maxFileSupported: 9` 从谎话变真话。
6. B3 附带：`module.json5` 三条 `uris` 各补 `general.raw-image`（无新增权限，隐私项不受影响）。
7. M4：`writeSyncChecked` 核短写 + 落盘字节与编码长度对齐 + 文件名加毫秒 + `uniquePath` 序号兜底，半截 JPEG 不可能再被当成功。
8. M5：`temps` 从「整个 cacheDir」改成名字白名单（`import_*`/`incoming_*`/`*_preview.rgba`/`latent-crash.log`，仅顶层），并发由 `tempWriteBusy()` 挡。
9. M6：尺寸闸门下沉到 `createFrom`（`MIN_IMPORT_SIDE = 16`，刻意不用 `probeVerdict` 的 200 以免误杀小图），bogus 分支 release + 删 staged。
10. M7：`createProject` 失败即 `removeDir` 回滚；新增 `sweepOrphans()`（60s 保鲜期）在首页启动时扫孤儿。
11. M8：`Imported.temps[]` 贯穿导入，落盘成功/失败都在 `finally` 删 `import_*.tif` / `incoming_*`，RAW 不再双份常驻。
12. M9：`isTiffUri` 改 `rawGuard.extensionOf` 精确比对 `.tif`/`.tiff`；M10：`enqueueFlush` 把三处 `flush()` 串成一条链。
13. 文档：新增 **FR-101**（导入/导出/存储三链路的资源与孤儿清理）+ `doc/00` 版本行与交付包 sha 更新；FR 表校验 102 引用 0 问题。
14. 未验证集中在真机三项（`live=0`、9 张分享进流程、RAW 分享可见性）+ 一处有意取舍（短边 <200px 的 TIFF 现在会被拒，见 §6.4）。
