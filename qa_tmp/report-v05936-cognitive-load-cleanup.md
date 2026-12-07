# v0.59.36 认知成本治理与静默炸弹清理验收报告

- **日期**：2026-11-26
- **目标**：遵循第一性原理与最小爆破半径原则（保留 `.gitignore` 的 `/*` Fail-Closed 防火墙、不触碰 39 个源码扫描单测与 `check-ui-compliance.py` 的路径/符号假设、不改 `app/AppScope/app.json5` 与 `pages/S2Editor.ets`），消除高危静默 Bug 炸弹、构建脚本陷阱与 Day-1 入口文档漂移。

---

## 一、现象与根因

1. **同名异义数学炸弹 `PAIR_RATIO`**：
   - `model/geometryParams.ets` 定义 `PAIR_RATIO = 37/24`（≈1.5417），而 `model/frameParams.ets` 同名导出 `PAIR_RATIO = 24/37`（≈0.6486），互为倒数，极易误用。
2. **4 处引擎参数 JSON 拼接漂移**：
   - `EditorVM.syncParams`、`batchExport.fullDelta`、`presetPreviewService.applyDelta`、`engineService.paramsJson` 各自手工拼装引擎参数 JSON；`presetPreviewService` 漏传 `latitudeCurve`、`source_direct`、`scan_film` 且手写 `filmId === 'none'`；`batchExport` 依赖 `openSession` 隐式补 `scan_film`。
3. **`run.sh` 脆弱的接口 `sed` 改写**：
   - `frameParams.ets`/`shootParams.ets`/`printParams.ets`/`localAdjust.ets` 使用值语法导入纯 `interface`（`SliderSpec`/`FilmStock`），迫使 `engine-ohos/tests/arkts/run.sh` 维护脆弱的 `sed` 符号改写。
4. **构建脚本 4 大暗坑**：
   - `env.sh` 硬编码个人本机 `D:/Software/...` 路径；
   - `build-hap.sh` 与 `build-app-release.sh` 未自动调用 `wait-no-build.sh`，且改 C++/shader 后若忘传 `--rebuild-engine` 会静默链入旧 `.a`/`.spv`；
   - `build-hap.sh` 源码 mtime 门禁在日常开发时直接 `die`，与 `AGENTS.md §0.4`（版本号单一写入者）冲突。
5. **入口文档与元数据漂移**：
   - 缺少 Day-1 速查入口；`README.md`/`README.en.md` 版本停在 `0.58.0`、SPIR-V 写 `36`（实测 `0.59.36` / `45`）；`app/entry/oh-package.json5` 协议写 `Apache-2.0`（根目录为 `GPL-3.0`）；`engine-ohos/CMakeLists.txt` 顶部仍写 "unmodified upstream" 和不存在的 `build-ohos.sh`；空目录 `app/engine-ohos/` 残留。

---

## 二、改法

1. **消除 `PAIR_RATIO` 同名异义**：
   - `model/geometryParams.ets` 改名为 `PAIR_LANDSCAPE_RATIO`，`model/frameParams.ets` 改名为 `PAIR_PORTRAIT_RATIO`；同步更新所有引用点（`halfFrame.ets`、`half_frame.test.mjs`、`gen_preset_covers.py`、`45-FR实现对照表.md`），不留旧别名。
2. **收口引擎参数单一真相源 `model/engineDelta.ets`**：
   - 新增纯函数模块 `app/entry/src/main/ets/model/engineDelta.ets`（导出 `resolveFilmFlags`、`buildEngineParamsDelta`、`serializeRenderParams`），零 `@kit.*` 依赖。
   - 收口 `EditorVM.ets`、`services/batchExport.ets`、`services/presetPreviewService.ets`、`services/engineService.ets` 4 处入口；在 `PresetBody` 补齐可选字段 `latitudeCurve?: string`。
   - 新增 12 项单测 `engine-ohos/tests/arkts/engineDelta.test.mjs` 并接入 `run.sh`。
3. **源文件改用标准 `import type`**：
   - 将 `frameParams.ets`、`shootParams.ets`、`printParams.ets`、`localAdjust.ets` 的纯接口导入改为 `import type { ... }`，删除 `run.sh` 中对应 `sed` 符号改写。
4. **构建脚本防呆升级**：
   - `env.sh` 改为「环境变量覆盖 > PATH/常见安装目录探测 > 原默认路径」，缺失时输出具体环境变量修复提示。
   - `build-hap.sh` 与 `build-app-release.sh` 内置 `wait-no-build.sh`，并拆分为两条独立增量过期检测（C++ 源码 vs `libspektralab_engine.a`；Shader 源码 vs `SPV_DIR` 最新 `.spv`）。
   - `build-hap.sh` 新增 `--dev`（默认，版本 mtime 落后仅 `[WARN]`）与 `--strict-version` / `--release`（严格 `die`）。
5. **文档与仓库卫生**：
   - 新增 60 行 `CONTRIBUTING.md` 并在 `.gitignore` 保留 `/*` 防火墙的前提下加入白名单 `!/CONTRIBUTING.md`；删除 0 文件空目录 `app/engine-ohos/`。
   - 同步 `README.md`、`README.en.md`、`app/entry/oh-package.json5`、`engine-ohos/CMakeLists.txt` 漂移元数据。

---

## 三、验收数值

| 验收项 | 命令 | 结果 |
|---|---|---|
| `PAIR_RATIO` 残余检查 | `git grep -n "PAIR_RATIO" -- app/ engine-ohos/ "doc/05-开发文档/45-FR实现对照表.md"` | **0 处命中** |
| ArkTS Node 单测 | `bash engine-ohos/tests/arkts/run.sh` | **全部通过（exit 0）**；新增 `engineDelta.test.mjs` **12/12 PASS** |
| 不可见字符门禁 | `python engine-ohos/scripts/check-invisibles.py .` | **通过（没有不可见字符）** |
| FR 对照表门禁 | `python engine-ohos/scripts/check-fr-table.py` | **793 个引用，0 个问题（exit 0）** |
| UI 合规门禁 | `python engine-ohos/scripts/check-ui-compliance.py` | **扫描 126 个 `.ets`，检查 67 处图标 · FAIL 0 · WARN 0 · PASS** |
| 构建脚本语法与环境 | `bash -n` (3 脚本) + `bash engine-ohos/scripts/env.sh` | **exit 0**；7 项工具链组件全部 `OK` |
| hvigor 真编译 + 增量防呆 | `bash engine-ohos/scripts/build-hap.sh --app --no-sign` | **exit 0**；未误触发引擎重编；SPIR-V **45/45 一致（0 不一致/0 缺失）**；`hvigor BUILD SUCCESSFUL in 2 s 28 ms`；产出 `dist/LATENT-v0.59.36-arm64-unsigned.hap`（sha256 `d975dedf`） |
| `S2Editor.ets` / `app.json5` | `git diff --stat` | 均 **0 行改动**（色值字面量计数未变） |
