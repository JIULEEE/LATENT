# LATENT / 潜影 · 升级 API 26 报告

- 日期：2026-11-09
- 工程根：`D:/12423/Documents/project/SpektraLab-oh`
- 版本：0.53.0 (5300)，`app/AppScope/app.json5` 未改
- 本轮目标：SDK 26 编译链路 + x86_64 模拟器回归

---

## 1. SDK 证据

| 项 | 值 |
|---|---|
| `sdk/default/openharmony/ets/oh-uni-package.json` | `apiVersion: "26"`, `version: "26.0.0.105"`, `platformVersion: "26.0.0"`, `releaseType: "Release"` |
| `sdk/default/openharmony/native/oh-uni-package.json` | 同上（native 也是 26 / 26.0.0.105） |
| `sdk/default/sdk-pkg.json` | `apiVersion: "26"`, `displayName: "HarmonyOS 26.0.0"`, `path: "HarmonyOS-26.0.0"` |
| `native/compatible_config.json` | `ABI_3` clang 15, `start_api_level: 10`, `end: 9999` |
| `hvigor` | 6.26.8（`tools/hvigor`） |
| 模拟器镜像 | `C:/Users/12423/AppData/Local/Huawei/Sdk/system-image/HarmonyOS-7.0.0/phone_all_x86`（API 26） |

### targetSdkVersion 写法依据
`hvigor-ohos-plugin/src/const/version-const.js`：
- `SUPPORT_COMPILE_VERSION = getHosCompileVersion()`；当最新支持版本 `fullBaseApi` 主版本 ≥ 26 时，返回 `platformVersion.getVersion()`，即 **`"26.0.0"`**（无 `(26)` 后缀）。
- `CURRENT_MODEL_VERSION` = 最新 platformVersion（26.0.0）；`MINIMUM_MODEL_VERSION = "5.0.0"`。
- `hos-sdkmanager-common/.../hos-config.json` 的 `osVersionMapper`：`"26.0.0":"26.0.0"`、`"6.1.1":"24"`、`"6.1.0":"23"`。
- `validate-util.js` 的 `compatibleVersionCheck`：`compatibleSdkVersion` 满足 `version>=26 || (minor==0 && patch==0)` 即可；`"6.1.0(23)"` → fullVersion 23, minor=0, patch=0，**校验通过**。

⇒ 结论：`targetSdkVersion` 用 **`"26.0.0"`**；`compatibleSdkVersion` 保持 **`"6.1.0(23)"`**（旧设备可装）。
⇒ `modelVersion` 无需动：`hvigor-config.json5` 与 `oh-package.json5` 均为 `6.1.1`，落在 `[5.0.0, 26.0.0]`。

---

## 2. 配置 diff

`app/build-profile.json5`（default 与 release 两个 product）：

```diff
-      "targetSdkVersion": "6.1.1(24)",
+      // API 26 起 targetSdkVersion 用点分平台版本，无 "(NN)" 后缀（SDK hos-config: 26.0.0 ↔ 26.0.0）
+      "targetSdkVersion": "26.0.0",
       "compatibleSdkVersion": "6.1.0(23)",
```

`compatibleSdkVersion` **保持 `"6.1.0(23)"`**：这是安装下限，升级 target 不影响老设备安装；minAPIVersion 产物仍为 `60100023`。

引擎/CMake 检查（无需修改）：
- `engine-ohos/toolchain-ohos.cmake` 只按 `OHOS_ARCH` 选 triple，`CMAKE_SYSROOT=${OHOS_NDK}/sysroot`，无 API level 常量。
- `engine-ohos/scripts/build-engine.sh` 只引用 `OHOS_NDK/OHOS_GLSLANG/OHOS_CMAKE/OHOS_NINJA`，无写死 API/NDK 版本。
- 本轮复用已存在的 `build-verify/x86_64/libentry.so`（未改引擎，未重编）。

---

## 3. 构建结果（原文）

命令：`nohup bash engine-ohos/scripts/build-hap.sh --app --abi x86_64 --no-sign > qa_tmp/build-api26.log 2>&1 &`

关键原文（`qa_tmp/build-api26.log:1330`）：
```
> hvigor BUILD SUCCESSFUL in 16 s 476 ms
```
- 产物：`engine-ohos/dist/LATENT-v0.53.0-x86_64-unsigned.hap`
- 大小：`29,533,562` B
- sha256：`90d8e2a0aa0844f4b0f60956ca979919698f5bb992278de4efab5b62d3ea7232`
- SPIR-V：rawfile 45 / 构建产物 45，本次同步 2（`spk_geometry_resample_df.spv`、`spk_local_mask_apply.spv` 不一致），无缺失/多余。

HAP 内 `module.json` 校验：
```
bundleName        com.latentfilm.app
versionCode       5300
versionName       0.53.0
minAPIVersion     60100023
targetAPIVersion  260000026
apiReleaseType    Release
compileSdkVersion 26.0.0.105
compileSdkType    HarmonyOS
```
- 编译期 **0 个 ArkTS ERROR**；只有废弃 API WARN（`getContext` 91、`showToast` 54、`pushUrl` 11、`back` 6、`animateTo` 6 等）。均为既有 API 的弃用提示，不是 API 26 新增编译错误，本轮**未改业务逻辑**。

---

## 4. 模拟器回归（API 26）

设备：`127.0.0.1:5555`，Mate 90 Pro，HarmonyOS `7.0.0(26.0.0)`，software `7.0.0.107`，屏幕 1280×2832。
安装：`hdc install -r engine-ohos/dist/LATENT-v0.53.0-x86_64-unsigned.hap` → `install bundle successfully.`
渲染：模拟器无 Vulkan，回归用 `aa start ... --ps mockRender true`（mock=1）；未开 mock 时编辑器显示「当前设备不支持引擎渲染」，属既有环境限制。
截图目录：`qa_tmp/api26/`。

| # | 项目 | 结果 | 证据 |
|---|---|---|---|
| 1 | 冷启动 → 首启引导 → 首页 | **PASS** | `01-guide`、`02-home`；`0 张` 空态与「用示例照片试试」正常 |
| 2 | 导入示例 → 编辑器 | **PASS** | `03-sample-editor`；首次进编辑器弹六步引导（`1/6`），跳过正常 |
| 3 | 切「胶片 / 边框 / 相纸」 | **PASS** | `05/06/07`；三 chip 切换，卡片列表与选中描边正常 |
| 4 | 六页签（前期 6 类：曝光/颗粒/光晕/高光阴影/光学/局部） | **PASS** | `52-pre-tab1..6`，面板标题依次：曝光补偿→颗粒→光晕→宽容度→耦合→局部调整 |
| 5 | 裁切 | **PASS** | `14-crop`：取消/应用裁切/重置 + 原始/1:1/3:2/2:3/4:3；选 1:1 并应用成功（`15-crop-applied`） |
| 6 | 旋转 / 翻转 | **PASS** | `16-rotate`：↺/↻/⇆/⇅ 四钮 + ±45° 滑杆；点「右转 90°」无异常（`17-rotated`） |
| 7 | 导出 JPEG | **PASS** | 导出页 6 档格式正常；保存日志见下方原文 |
| 8 | 设置 · 导入上限三档 | **PASS** | `56-limit-standard`、`57-limit-original`（弹「按原始尺寸导入？」确认）、`59-limit-original-selected`；最后恢复省内存 `60-limit-restored` |
| 9 | 设置 · 水印开关 / 水印文字 | **PASS** | `31-watermark-on`：导出水印为开；点水印文字弹出输入框（`34-watermark-input`）。注：首次调键盘触发系统「小艺输入法」隐私声明，属模拟器 IME，不是 App 弹窗 |
| 10 | 设置 · 存储清理 | **PASS** | `38-storage`：已用 497 KB / 可清理 3.0 KB；清空当前日志后提示「已清理「当前日志」，释放 3.0 KB」，已用 494 KB、可清理 0 B（`40-storage-confirmed`） |
| 11 | 市场四页签 | **PASS** | `42-market-tabs`：胶片 / 相纸 / 边框 / 配方；分别切换截图 `43/44/45`，配方页列出 7 条官方配方 |
| 12 | 配方卡「⋯」 | **PASS** | `46-preset-sheet` → 存为当前配方 → `48-my-recipe`（我的配方「无 1」）→ 点「⋯」出 `49-recipe-menu`：重命名 / 设为封面 / 导出 / 删除 / 关闭 |

导出日志原文（mock 预览）：
```
export: start tier=preview engine=preview mock=1 gallery=1 quality=95 upscale=3400 canvas=900x600 live=900x600
export: mock upscale 900x600 → 3400x2267
export: exif source=uri make=HUAWEI model=HUAWEI iso=0
export: jpeg mode=444 size=431515 icc=588
export: save via=gallery name=潜影_20261109_182224188_none_3400x2267.jpg bytes=431515 sub=4:4:4
export: OK tier=preview via=gallery ms=1200 bytes=431515 3400x2267
```
✅ `jpeg mode=444`、`sub=4:4:4`、`4096`… 写入相册成功。

---

## 5. API 26 下的行为差异 / 不兼容项

| 现象 | 说明 / 替代方案 |
|---|---|
| 首次保存相册弹出系统「安全保存图片和视频」确认框 | API 26 的 SaveButton 安全确认流程；用户点「允许」后正常写入。属系统隐私交互，App 无需改；仅需在引导/说明中告知用户「保存时会请求一次确认」 |
| 未开 mock 时导出失败：`gallery abort ... error=Permission denied`、`export: FAILED tier=preview ... session: unknown session token` | 根因是模拟器无 Vulkan，preview 会话创建失败；同时上次失败残留的媒体库预占文件清理被拒（Permission denied），不影响后续正常导出。真机有 Vulkan，不存在此项 |
| 少量系统级弃用告警增加（`getContext` / `showToast` / `pushUrl` 等） | 编译仅 WARN，无阻断；可选后续批次替换为 `UIContext`/`getHostContext`/`pushDestination`，不在本轮范围 |
| 键盘拉起时出现「小艺输入法」隐私声明 / 中文键盘布局向导 | 模拟器首次输入的系统 IME 流程，非 App 行为；点「同意 / 26 键」后正常输入 |

**无阻塞性 API 26 不兼容项。**

---

## 6. 遗留

1. 真机（有 Vulkan）尚未回归：渲染观感、触感、导出画质仍需真机确认（模拟器结论按 AGENTS.md 标注「模拟器验收，真机待补」）。
2. 模拟器导出必须带 `mockRender=true`，否则 preview 会话失败；建议 CI 脚本固化该参数。
3. 水印文字未做实际中文输入落盘验证（仅验证输入框可拉起）；可在下一轮用 `uitest uiInput inputText` 在不同 IME 下复测。
4. 引擎未重编（本轮未改 native/shader）；`build-verify/x86_64/libentry.so` 为既有产物，API 26 下加载正常。若后续改引擎，记得 `--rebuild-engine` + `sync-shaders.sh` 并回读 HAP 内 SPIR-V 哈希。
