# v0.56.6 报告：导出取消 + 胶片品牌筛选 + 照片胶片类型标签

版本 5606 / 0.56.6；工作区 master，仅增量修改，未 commit。

## 1 现象（用户反馈）

1. 「点击导出按钮不能取消弹框」——导出进度遮罩整屏吞点击、无取消入口，返回键也只 toast「正在导出，请稍候」。
2. 「胶片弄个二级选项，例如富士的、kodak 的」——胶片卡片行无品牌筛选。
3. 「图片左下角加上是否是反转什么的标签」——照片上看不出当前材料种类。
4. 「导出的数据就 1M」——核实为 **3D LUT 的 .cube**（33³×3 float ≈ 1MB，与照片分辨率无关，属正常）；16bit TIFF / DNG 历史真机证据 52–56MB 无问题。本条不改代码。

## 2 改法与文件

| 文件 | 改动 |
|---|---|
| `app/entry/src/main/ets/pages/S2Editor.ets` | 遮罩「取消」按钮（`cancelExportNow()` 4959 行、按钮 7648 行）、`@Local exportCanceledByUser`（用户点取消时抑制误导 toast）、返回键文案改「正在导出，可点击"取消"按钮」、`closeGalleryTarget` import；`@Local filmBrandFilter` + `filmBrands()/filmCardData()/filmBrandStrip()`（品牌药丸进 28vp 子切换行内横滑，沿用「半格双帧」同行先例；当前胶片不在所选品牌时 unshift 保持可见；`launch()` 复位「全部」）；`filmKindText()`（571 行）+ 左下角标签（748 行） |
| `app/entry/src/main/ets/viewmodels/EditorVM.ets` | 新增 `cancelExport()`（4537 行，仅 `running` 时 `exportSeq++` + `stopExportCreep()` + 状态 `canceled`；native 渲染在 taskpool 会跑完，由 job 守卫丢弃结果——不做引擎真中断）；4 个导出调用点传 `() => job !== this.exportSeq` |
| `app/entry/src/main/ets/services/exportService.ets` | `exportJpeg/exportDiTiff/exportDngLinear/exportCube` 新增可选 `isCanceled`；引擎写完 staging、进相册/picker **之前**检查，命中则删 staging 并返回 `canceled:true`（JPG 另 `closeGalleryTarget(gallery)`，0 字节相册条目留给下次 `cleanupPendingAssets`） |
| `app/entry/src/main/ets/model/geometryParams.ets` | 补 `KeystonePoint`/`KeystoneCorners` interface：工作区**既有未完成草稿**引用了未定义类型导致首次构建失败；纯类型定义，无行为改动 |
| `app/AppScope/app.json5` | 5605/0.56.5 → **5606/0.56.6**（本轮唯一写入者） |
| `model/changelog.ets` + `.build/changelog.ts` + `changelog.test.mjs` | 0.56.6 三条（可取消导出 / 品牌筛选 / 类型标签），0.56.5 改 `current:false`，断言同步 |
| `engine-ohos/tests/arkts/batchPresetFixes.test.mjs` | 1 行：`GLASS_FILL` → `glassFill()` 断言（该断言在本轮改动前已红，属工作区既有漂移） |
| `doc/00-项目总览与路线图.md`、`doc/05-开发文档/45-FR实现对照表.md`（FR-196/197/198）、`design/23-v0.56.6-差异说明.md` | 版本行 / FR 表 / 设计差异说明（doc、design、qa_tmp 在本仓库被 `.gitignore` 的 `/*` 规则排除，文件在盘上不入 git） |

未改：引擎、shader、`app/build-profile.json5`、其它未提交改动。

## 3 验收数值

**导出取消**
- 按钮视觉 **64 × 28vp**（`PILL_FONT 11`/`PILL_H 28`/`PILL_R 14`/`PILL_PAD 12`，minWidth 64）；热区 `.responseRegion({x:0,y:-8,width:'100%',height:44})` → **64 × 44vp**（§1.2 达标，真机 bounds 待补）。
- 日志锚点：`export: canceled by user`、`jpeg canceled before save`、`DI canceled before save film=`、`DNG canceled before save film=`、`CUBE canceled before save stock=`。
- HAP 内 `ets/modules.abc` 命中：`export: canceled by user` ×1、`正在导出，可点击` ×1（主会话复核一致）。

**胶片品牌筛选（FR-196）**
- deck 冻结值未变：196 = 18 + 8 + 28 + 8 + 112 + 22；卡图 112 − 26 = **86vp**（≥80）。
- 单独加一排药丸会把卡图压到 50vp < 80，故药丸进**28vp 子切换行内**横滑；已写入 design/23。
- 品牌从 `orderedFilms()` 去重生成、`全部` 恒第一、`none` 不进列表、无硬编码。

**胶片类型标签（FR-197）**
- 彩色负片 / 彩色反转 / 黑白负片 / 电影负片 / 印片正片 / 无胶片（none 特判）；11fp、`DARK.textPrimary` on `DARK.overlay`、`RADIUS.control`、`HitTestMode.None`、无动画；`{x:8, y:stageH−24}`，分屏 `stageH−48` 避开「原图」。
- 对比度（前景, 合成背景, 比值）：(#EDEDEF, #474747, **7.95:1**)、(#EDEDEF, #242424, 13.28:1)、(#EDEDEF, #000000, 17.96:1)——最坏 7.95 ≥ 4.5（§1.3 达标）。

**色值字面量**：S2Editor.ets `grep -cE "#[0-9A-Fa-f]{6}|rgba\("` 改前 75 → 改后 **75**（主会话复核一致，新增 UI 0 字面量）。

## 4 门禁

子代理首轮全过后，主会话 2026-11-16 对**磁盘现状**复跑复核：

| 门禁 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | EXIT 0，全组通过（含 lightbox 33/33、对比度 24 条） |
| `python engine-ohos/scripts/check-ui-compliance.py` | PASS，69 处图标 FAIL 0 WARN 0 |
| `python engine-ohos/scripts/check-invisibles.py .` | PASS，0 |
| `python engine-ohos/scripts/check-fr-table.py` | PASS，218 引用 / 0 问题 |
| SPIR-V（主会话直读 HAP） | `spk_math_probe.spv` = `4aec9766…` 与 build-verify/arm64 一致，无 x86_64 污染；`libs/` 仅 arm64-v8a |
| `verify-release.sh engine-ohos/dist/LATENT-v0.56.6-arm64-sign.hap --submit` | **1 FAIL：profile 类型是 debug，提审必须是 release**（其余全 ok，含验签） |

⚠️ **签名问题（收口前必须解决）**：今天工作区 `app/build-profile.json5` 的 `signingConfigs` 是 IDE 自动签名材料（`~/.ohos/config/default_app_*.p7b`，alias `debugKey`），所以今天出的 0.56.6 包与**被覆盖后的 0.56.5 包**都是 debug profile。昨天 12:54 出的 release 包（0.56.5，26,038,856 B `035f4c36…`）已被今天 11:14 的构建覆盖，sha 现为 `79fc3517…`。提审前需换回 release 证书/profile 重签，或恢复昨日签名配置。

## 5 产物（磁盘实测，11:23 构建）

| 文件 | 字节 | sha256 |
|---|---|---|
| `LATENT-v0.56.6-arm64-sign.hap` | 29,396,530 | `5affd598bfda17cb27e61abacb3c85005dccbe9fa2957508e06aadb220fa7021` |
| `LATENT-v0.56.6.app` | 14,905,794 | `6962976e667b69eb9a58362bf6b6a6422412bd97c07c0747669352c7f0346468` |

（子代理报告曾记 sign.hap 26,064,854 B `be619bfe…`，为 release profile 时期产物，已被后续 debug 重签覆盖；以磁盘 sha 为准。）

## 6 真机待复验

1. 导出取消四条链路（JPG / TIFF / DNG / LUT）：点取消 → 遮罩收、**不再弹系统保存选择器**、`staging` 无残留；JPG 路径复查相册无新增 0 字节条目。
2. 取消按钮 `uitest dumpLayout` 实测热区 ≥ 64×44；品牌药丸热区 ≥ 44。
3. 品牌横滑/选中/切页签复位；当前胶片被品牌过滤时是否仍第一张可见。
4. 左下角标签：默认位 `{8, stageH−24}`、分屏位 `{8, stageH−48}` 与「原图」不叠字；黑白/反转/电影各看一种文案。
5. v0.56.5 遗留项（顶栏黑线真机复验）仍挂着，与本轮一起上机。

## 7 后续修正（v0.58.0，2026-11-16）

本报告第 18 行与「真机待复验」第 1 条里“0 字节条目留给下次 `cleanupPendingAssets` 清理”的说法**不成立**：`cleanupPendingAssets` 只处理 `abandonGalleryAsset` 入队的 URI，`createAsset` 不入队，因此只 `closeGalleryTarget` 会留下永久空条目。v0.58.0 已把 JPG 取消检查点、页面 reserve 窗口取消以及 EditorVM 的 running/shareBusy/rebuild/flush 早退统一改为 `abandonGalleryAsset`；同时补上 `jobInFlight` 锁、页面 run id 与 cleanup 窗口取消检查。详见 `qa_tmp/report-v0580-export-cancel-hardening.md`。
