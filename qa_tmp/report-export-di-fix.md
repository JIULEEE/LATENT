# 导出 16bit TIFF / 3D LUT 失败修复报告

- 日期：2026-11-09
- 设备：华为 Pura 80 Ultra / HarmonyOS 7.0 (API 26)，中文环境（审核反馈机型）
- 本轮范围：失败可诊断化 + 路径兜底 + API 26 静态排查；**不改 UI 布局、不改版本号、不构建正式包**

## 1. 结论先行

1. **`.cube` 有一个确定性根因**：`exportService.exportCube()` 用中文文件名 `潜影_<stamp>_<stock>_lut33.cube` 调 NAPI，而 `app/entry/src/main/cpp/napi_init.cpp:1998` 的 `ExportCube` 要求 `is_ascii_path(cube_path)`，非 ASCII 直接在 `stage:"args"` 返回。旧 toast 只会显示原始异常，且中文路径**每次必失败**。
2. **16bit TIFF 在 API 26 上没有已证实的单一根因**：路径本身是 ASCII，引擎失败会走既有回退。本轮把所有失败分支改成可读原因 + 原始 code 落日志，并把相册失败明确降级为「已存到应用目录：<路径>」，不再表现为「导出失败」。
3. **`showAssetsCreationDialog` 当前全仓 0 处引用**：0.40.0 记录中的路径已在后续重构中被 `SaveButton + createAsset` 取代，API 26 排查不需要为它准备降级。

## 2. 失败分支清单（原 toast → 新 toast）

| 入口 | 分支 | 原 toast / 行为 | 新 toast / 行为 |
|---|---|---|---|
| 16bit TIFF | 上下文未就绪 | `导出失败 · 应用上下文未就绪`，无日志 | `导出失败：应用上下文未就绪` + `DI failed reason=context code=-1` |
| 16bit TIFF | 模拟渲染 | `导出失败 · 模拟渲染没有引擎会话…` | 同文案 + `reason=mock` 日志 |
| 16bit TIFF | 会话重建失败 | `导出失败 · 会话未建立，先等首帧渲染完再导出 DI` | `导出失败：引擎会话未建立，请等首帧渲染完再导出` + `reason=session` |
| 16bit TIFF | NAPI `stage=args` | `导出失败 · args: tiffPath/logPath must be ASCII` | `导出失败：导出参数不合法（输出路径必须为纯 ASCII）` |
| 16bit TIFF | NAPI `stage=digital_intermediate` | `导出失败 · digital_intermediate: <原文>` | `导出失败：引擎渲染 16bit 中间片失败` |
| 16bit TIFF | NAPI `stage=tiff` / 0 字节 | `导出失败 · tiff: …` / `engine wrote 0 bytes` | `导出失败：TIFF 文件写入失败` / `导出失败：引擎没有写出 TIFF 内容` |
| 16bit TIFF | `filesDir/exports` 不可写 | 原始异常，原因丢失 | `导出失败：临时文件写入失败（应用目录不可写）` |
| 16bit TIFF | 写盘 errno 异常 | 原始异常 | `导出失败：临时文件写入失败` |
| 16bit TIFF | 相册失败 | 成功但 toast 只写「已存到应用目录…」 | 成功；`相册保存失败（相册未授权 code=…），已存到应用目录：<绝对路径>` |
| `.cube` | 路径非 ASCII | `导出失败 · args: printStock must be non-empty and cubePath ASCII`（必现） | 已修复文件名；若再出现→`导出失败：导出参数不合法（输出路径必须为纯 ASCII）` |
| `.cube` | 引擎失败 | `导出失败 · cube: <原文>` | `导出失败：引擎生成 3D LUT 失败` |
| `.cube` | 写盘失败 | 原始异常 | `导出失败：临时文件写入失败（应用目录不可写）` |
| `.cube` | 成功 | `已导出到应用目录 · 文件名` | `已导出到应用目录：<绝对路径>` |

页面统一把 `导出失败 · X` 改成 `导出失败：X`（`S2Editor.runExportMode` / `runDIExport`）。

## 3. 日志字段

新增/统一（全部写入 `latent.log` 的 `export:` 段）：

```
export: DI failed reason=<中文原因> code=<errno> error=<原始异常> target=<路径> tagging=<linear|srgb>
export: CUBE failed reason=<中文原因> code=<errno> error=<原始异常> stock=<相纸 id> target=<路径>
export: DI gallery FAILED uri=<uri|none> 相册未授权 code=<errno> <原文> src=<staging> srcBytes=<n>
export: DI start ... target=<路径>
export: CUBE start stock=<id> target=<路径>
```

- `reason` 只给用户看；`code` / `error` 保存原始 errno 与 NAPI 文本，互不替代。
- 相册错误码归类：`201` / `401` / `13900012` → 相册未授权；`13900001` / `13900011` → 相册服务不可用；其余 → 相册不可写。
- `target=` 能区分「路径拼接前失败」与「引擎写盘后失败」。

## 4. 兜底顺序

1. **16bit TIFF**：引擎先写 `filesDir/exports/*.tif` → 尝试 `photoAccessHelper.createAsset('tif')` → 成功默认删 staging（`keepExportCopy` 调试开关保留）→ 失败则 staging 原地成为回退文件，toast 给出绝对路径。
2. **`.cube`**：直接写 `filesDir/exports/*.cube`，**不经过相册、不经过 DocumentViewPicker、不需要 picker 授权**；VM 置 `via='file'`，分享用 `fileUri.getUriFromPath(path)`。
3. `exportsDir()` 现在 `mkdir` 后 `accessSync` 复验；目录不可写时抛 `exports dir unavailable`，由失败分支翻译为中文原因。

## 5. API 26 风险评估（静态）

| 调用点 | 现状 | 结论 |
|---|---|---|
| `SaveButton`（S2Editor / ExportPanel / S1Home） | JPG 保存唯一入口 | 未废弃；DI/LUT 不使用它 |
| `photoAccessHelper.createAsset`（JPG 预留、TIFF 尝试入相册） | `exportService.ets` 两处 | 无临时授权时旧版本返回 201/13900012；TIFF 处失败已降级 filesDir，不会冒成导出失败 |
| `MediaAssetChangeRequest.deleteAssets` | 清理空资产 | 现行推荐静态方法，未发现 API 26 移除 |
| `picker.DocumentViewPicker` | 仅导入 / 预设 / 日志导出 | 与 DI/LUT 导出无关 |
| `showAssetsCreationDialog` | 全仓 0 处引用 | 已被 `SaveButton + createAsset` 取代，无需降级 |

**最大不确定点**：API 26 对「非 SaveButton 点击窗口内 `createAsset`」的拦截时机与错误码。若改为弹窗或长时间挂起，TIFF 的相册尝试会拖慢回退；本轮未在 26 上量化该等待时间。

## 6. 验证

- **真机**：`hdc list targets` 返回 `[Empty]`，设备 `2NP0224A10015764` 不在线，**未实测**，无 `export:` 真机日志可贴。
- **ArkTS 编译**：`hvigorw default@CompileArkTS --no-daemon` → `COMPILE RESULT:FAIL {ERROR:4 WARN:344}`，4 个错误全部在未触碰的 `app/entry/src/main/ets/components/GlassTopBar.ets:197/203`（既有 `arkts-no-untyped-obj-literals` / `PaddingOptions.top`）；`exportService.ets` / `EditorVM.ets` / `S2Editor.ets` 无错误（仅既有风格 WARN）。
- **完整 HAP 构建**：`assembleHap` 在 native 链接阶段因 `undefined symbol: spk_trim_pool` 失败（`engine-ohos/build-verify` 预编译引擎库与 `napi_init.cpp` 不同步），与本轮 ArkTS 改动无关；按约束未执行 `--rebuild-engine`。

## 7. 建议的真机复测步骤

1. 首页 → 打开样张 → 右上导出 → `16bit TIFF`：预期 toast 为「已保存到相册…」或「相册保存失败（相册未授权 code=…），已存到应用目录：/data/.../files/exports/latent_..._di16.tif」。
2. 同面板 → `导出 .cube`：预期「已导出到应用目录：/data/.../files/exports/latent_..._lut33.cube」。
3. 抓 `hilog -T LatentExport` 与 `hdc file recv /data/app/el2/100/base/com.latentfilm.app/haps/latent/files/exports/<file>`，贴 `export:` 行原文。

---

- 改动失败分支数：17 个（16bit TIFF 11 个 + `.cube` 4 个 + 页面 toast 2 处）
- 新增日志字段：`reason`、`code`、`target`、`stock`、`srcBytes`（并统一 `DI/CUBE failed` 行格式）
- 兜底顺序：16bit TIFF 相册 → `filesDir/exports`（staging 原地回退）→ toast 绝对路径；`.cube` 直接 `filesDir/exports`
- 真机是否实测：**否**（`hdc list targets` 为空，仅静态 + ArkTS 编译）
- API 26 最大不确定点：非 SaveButton 窗口内 `createAsset` 在 API 26 的拦截时机/错误码，可能拖慢 TIFF 回退
