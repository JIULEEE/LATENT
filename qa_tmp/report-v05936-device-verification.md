# v0.59.36 真机实测验收报告（HBN-AL00 · 2NP0224A10015764）

- **日期**：2026-11-26
- **设备**：`HBN-AL00`（`2NP0224A10015764`，`1260×2844`，API 26，`Maleoon 910` Vulkan GPU）
- **产物**：
  - 正式提审包：`engine-ohos/dist/LATENT-v0.59.36-arm64-sign.hap`（26,688,978 B）+ `LATENT-v0.59.36.app`（`verify-release.sh --submit` PASS）
  - 真机调试包：`engine-ohos/dist/LATENT-v0.59.36-refactor-sign.hap`（30,179,966 B，sha256 `1b3e37fd`，含本机 UDID `491DA621…`，`verify-app success`）

---

## 一、实测结果汇总（全部重构受影响链路均真机 PASS）

1. **冷启动、引导持久化与首页导入（`settingsService` + `EntryAbility` + `S1Home` + `importPipeline`）**：
   - `--fresh` 安装后冷启正常进入 `OnboardingPage`（`使用指南`），跳过引导与 `TourOverlay` 后重启直达 `首页`，确认 `settingsService` 对 `'latent_debug'` 持久化 100% 兼容。
   - `device-regression.sh` 实测 `[S0] PASS`、`[A] PASS`（首页 `潜影` + 顶栏双图标）、`[B] PASS`（`用示例照片试试` → `S2Editor` Vulkan 首帧出图 `render:live 73ms`，`显影中` 正常消退）、`[G] PASS`（沉浸全屏截图切换 + `S8Storage` 清理）、`[H] PASS`（`hilog` 与 `faultlogger` 0 崩溃）。
   - 顺带发现并修复 `engine-ohos/scripts/device-regression.sh` 中 `wpath()` 使用 `cygpath -m` 导致新版 `hdc.exe file recv` 误拼相对路径的 Bug（改为 `cygpath -w`）。
   - 备注：`device-regression.sh` 的 `[C][D][E][F]` 为脚本自身基于旧版 UI 的陈旧选择器（`Portra 800` 横滚、材料 vs 印相 deck 高度差 61px、前期已移除旋转/裁切、顶栏导出改图标），已通过直接驱动真机实操全部补测验证通过（见下）。

2. **`CanvasStage`（`components/CanvasStage.ets`）画布与分屏手势**：
   - `B_editor.json` 实测画布 `bounds=[55,658][1206,1424]`，切胶片 `Portra 400`（`691ms`）/ `Portra 160`（`639ms`），切相纸 `Portra Endura`（`42ms`）/ `Endura Premier`（`reprint 188ms`）正常渲染。
   - 手势滑动 `(630,1040) → (900,1040)` 后，`uitest dumpLayout` 实测分屏竖线 `Column` 精确移动至 `[889,658][895,1424]`，手势拖拽与 `splitX()` 正常。

3. **导出与 JPEG 元数据链路（`EditorExportCoordinator` + `engineDelta` + `jpegBinary` + `iccInject` + `exifInject`）**：
   - 顶栏导出图标弹出完整导出面板，点击 `分享当前成片` 后在设备端 `/data/app/el2/100/base/com.latentfilm.app/haps/latent/cache/share/latent_share_1795704324430.jpg` 生成成片。
   - 拉回二进制校验：`1,245,738 B`（`SOI ffd8` / `EOI ffd9`）、`SOF0 1600×1067`、`0xFFE1` EXIF APP1 **434 B**（`Exif\0\0II*\0`）、`0xFFE2` ICC APP2 **604 B**（`ICC_PROFILE`），字节结构完整。

4. **引擎诊断与 14 步 GPU 探针（`DiagnosticsPage` + `diagnosticsRunner.ets`）**：
   - 进入 `设置 › 关于 › 引擎诊断`，显示 `Vulkan 设备: Maleoon 910`、`spv 数量: 45 个`、`spektrafilm-native 0.1.0 · render_core=native-vulkan`。
   - 点击 `内置样张`：`sample/default_scene.jpg`（`1600×1067`）解码 + `open 24.3 ms · render 200.8 ms · total 225.9 ms` → `800×534` 成功。
   - 点击 `探针自检（stage 1–14）`：真机 Vulkan 实测 **`14/14 PASS`**（stage 1–10：`create 50ms / warm 486ms`、`prepareImage 1600×1067`、`scalePrepared 800×534`、`open 23.4ms`、`renderSession live 183.4ms`、`reprint 126.6ms`、`solve exposure 0.2ms`、`solve filter_pack 0.1ms`、`regradeSession 33.0ms`、`measureSceneLatitude 74.9ms` 等全部通过）。

5. **稳定性扫描**：
   - 全程实操后复查 `hilog`：`NO_CRASH_IN_HILOG`（0 `JSCRASH` / `SIGSEGV` / `CPP_CRASH` / `faultlogger` 新条目）。

---

## 二、第五批真机复验与正式提审预检（2026-11-26 23:02）

- **真机调试包**：`engine-ohos/dist/LATENT-v0.59.36-b5-sign.hap`（30,199,621 B，sha256 `7d87cb42`，`verify-app success`），覆盖安装至 `HBN-AL00`（`install bundle successfully`）。
- **核心路径实测**：
  1. **编辑器与切胶片（`S2Editor` + `CanvasStage` + `engineDelta`）**：打开工程并切至 `Portra 160`，`LatentEngine` 实测 `render:live 47–71ms` 出图无卡顿。
  2. **历史撤销与曲线直方图（`editorHistoryStore` + `editorHistogramWorker`）**：调色「温度」连续 `+` 两次显示 `+2`（`[889,2039][1078,2100]`）→ 点击顶栏「撤销」两次精准回退至 `0`；切换「曲线」页签 `RGB / R / G / B` 通道组件正常加载。
  3. **拆分后导出链路（`services/export/*` + `jpegBinary`）**：清空 `cache/share` 后点击「分享当前成片」，生成 `latent_share_1795705285688.jpg`（`1,245,738 B`，`SOF0 1600×1067`，含 `0xFFE1` EXIF **434 B** 与 `0xFFE2` ICC **604 B**）。
  4. **稳定性**：全程 `hilog` 扫崩溃返回 `NO_CRASH_IN_HILOG`。
- **正式提审包与门禁**：`bash engine-ohos/scripts/build-app-release.sh` 产出 `LATENT-v0.59.36-arm64-sign.hap`（26,692,273 B）与 `LATENT-v0.59.36.app`（15 MB，sha256 `5ac31653...`），`verify-release.sh --submit` **`RESULT: PASS`**（SPIR-V 45/45、profiles 34、fonts 5、UI 合规 67 处图标 FAIL 0/WARN 0、FR 表 0 问题、`verify-app` 验签通过）。
