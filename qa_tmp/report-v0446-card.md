# v0.44.6 参数卡落盘修复 — 验收记录

## 结论
参数卡已随导出写入系统相册；开关关闭时不产生卡片文件。核心修复集中在 `EditorVM.exportJpeg`，因此 S2Editor 与 ExportPanel 两条导出入口都生效。

## 根因
旧 `cardService.saveCard()` 只写 `${filesDir}/exports/潜影-card-*.jpg`，应用沙箱目录在图库/文件管理器不可见。参数卡内容来自 `snapshotRecipe()`，不依赖导出结果，缺的只是 SaveButton 授权窗口内的第二个图库资产。

## 实现
- `EditorVM.exportJpeg`：开关开且照片拿到 gallery 时，同一授权窗口内 `reserveGalleryAsset(context, '潜影-参数卡_…', logPath)`；成功导出后 `autoSaveCard`；失败/被顶掉在 finally `abandonGalleryAsset`。
- `cardService.saveCardToFd(pixelMap, fd)`：ImagePacker `packToFile` JPEG q=92。
- `autoSaveCard`：图库写成功 → `参数卡已存到相册`；失败/无授权 → `saveCard()` 回退 + `参数卡存到应用目录（图库未授权）`；两次都失败 → `参数卡生成失败`。
- `ExportPanel` 不再生成第二份，仅保留导出后的 `cardSnapshot`。
- 设置副标题：`导出同时把参数卡存到相册`。
- 日志：hilog `LatentCard` + `LatentCard` 的 `card:` 行。

## 模拟器证据（x86_64，mockRender true）
1. 开关开：导出保存后
   - `latent.log`: `card: auto card gallery uri=file://media/Photo/14/IMG_1794058382_013/%E6%BD%9C%E5%BD%B1-%E5%8F%82%E6%95%B0%E5%8D%A1_1794058282249.jpg`
   - `files/exports` 目录文件数：0（未走回退）
   - 截图：`qa_tmp/card-toast2.jpeg`（成片 toast）、`qa_tmp/settings-card-on.jpeg`
2. 开关关：
   - 导出前 `auto card gallery` 行 = 0，`files/exports` = 0
   - 导出后 `auto card gallery` 行 = 0，`files/exports` = 0
   - 成片日志：`export: OK tier=preview via=gallery ...`
   - 截图：`qa_tmp/settings-card-off.jpeg`
3. 日志路径：`/data/app/el2/100/base/com.latentfilm.app/haps/latent/files/latent.log`

## 注意
- 验收期间同一工作区有其他并行任务在改 S2Editor / app.json5 并共用模拟器，版本号被推进到 0.44.9；功能代码与证据不受影响。
- 回退分支在模拟器正常授权下不触发；真机拒绝图库授权时应出现 `auto card fallback path=…` 与对应 toast。

## 追加：toast 可见性
页面在 `exportJpeg` 返回后立刻弹成片 toast，而卡片在导出完成后约 1.3 s 才写完；两个 toast 同时弹会只剩成片那条。已把卡片 toast 延迟 2.2 s（`toastCard()`），dump 实测先出现「已保存到相册 · …」，随后出现「参数卡已存到相册」（截图 `qa_tmp/card-toast5.jpeg`）。

## 交付
- `engine-ohos/dist/LATENT-v0.44.6.app` 14,323,xxx B，sha256 `918cdffc4af709c9a0467900cecb79fa0f84a13d34c488112c9d928cd6377145`
- 内含 hap 24,905,134 B，sha256 `1109ea9bf2b18d32bf68d353761ea82b28440c4b1f07b2e167be1916709bbf3c`
- pack.info：versionCode 4406 / versionName 0.44.6 / build 1；debug=False
- `engine-ohos/dist/LATENT-v0.44.6-arm64-sign.hap` 同 sha256
- `verify-release.sh --submit`：PASS
