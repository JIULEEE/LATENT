# v0.59.36 第一性原理根因修复与历史包袱清理报告

- **基准版本**：`v0.59.36`（`versionCode: 5936`，`app/AppScope/app.json5` 本轮未改动）
- **日期**：2026-11-26

---

## 一、第一性原理根因定位

1. **构建基建与早期原型未解耦**：
   - `engine-ohos/scripts/build-engine.sh` 仍通过 `.gitignore` 忽略的 `engine-ohos/hap/entry/src/main/cpp` 间接配置引擎，导致全新克隆仓库无法执行引擎编译，并被迫保留冻结的 P0.5 `spike/` 包装链。
   - `engine-ohos/scripts/wait-no-build.sh` 在 `while` 循环外一次性抓取 `snapshot="$(ps -ef)"`，循环体内 `others()` 复用静态快照，导致若启动时存在构建进程则会永久死循环。
2. **迭代重构缺少路由可达性与权限使用门禁**：
   - 随界面与协议演进（弹层内联化、AGC 隐私托管、移除右手握持切边），旧入口虽从 UI 移除，但在系统边界（`main_pages.json`、`EntryAbility.ets`、`module.json5`、`napi_init.cpp`）仍保留注册与运行时订阅，且无自动化门禁拦截。

---

## 二、修复内容

### 1. 构建与互斥脚本根因修复
- [wait-no-build.sh](file:///D:/12423/Documents/project/SpektraLab-oh/engine-ohos/scripts/wait-no-build.sh)：保留初始祖先链 `$chain` 计算，`others()` 改为每次循环实时执行 `ps -ef`。
- [build-engine.sh](file:///D:/12423/Documents/project/SpektraLab-oh/engine-ohos/scripts/build-engine.sh)：`build_one()` 改为直接指向 `${ROOT}/upstream/engine` 并传入对应 CMake 参数，产出于 `build-verify/<abi>/engine/`，不再依赖 `hap/` 与 `spike/`。

### 2. 拆除僵尸运行时与多余系统权限
- 删除 [handSide.ets](file:///D:/12423/Documents/project/SpektraLab-oh/app/entry/src/main/ets/services/handSide.ets)（自 v0.32.2 起 0 UI 消费者却持续订阅 `motion.on('holdingHandChanged')`）。
- 移除 [EntryAbility.ets](file:///D:/12423/Documents/project/SpektraLab-oh/app/entry/src/main/ets/entryability/EntryAbility.ets) 中的 `initHandSide`/`startHoldingWatch`/`stopHoldingWatch`/`loadFabSide` 钩子。
- 移除 [debugService.ets](file:///D:/12423/Documents/project/SpektraLab-oh/app/entry/src/main/ets/services/debugService.ets) 的 `FAB_SIDE_KEY`/`loadFabSide`/`saveFabSide`。
- 移除 [module.json5](file:///D:/12423/Documents/project/SpektraLab-oh/app/entry/src/main/module.json5) 的 `ohos.permission.DETECT_GESTURE` 声明及 [string.json](file:///D:/12423/Documents/project/SpektraLab-oh/app/entry/src/main/resources/base/element/string.json) 中未被引用的 `permission_reason_detect_gesture`。

### 3. 清理不可达页面、废弃弹窗、死 NAPI 与零引用导出
- 删除不可达页面 `PrivacyPage.ets`、`SettingsPage.ets`，同步更新 [main_pages.json](file:///D:/12423/Documents/project/SpektraLab-oh/app/entry/src/main/resources/base/profile/main_pages.json)（13 → 11 个页面）、移除 [S6Settings.ets](file:///D:/12423/Documents/project/SpektraLab-oh/app/entry/src/main/ets/pages/S6Settings.ets) 死属性 `showBack`、取消导出 `openUrl.ets#OPEN_URL_FAILED`。
- 删除废弃弹窗目录 `app/entry/src/main/ets/components/sheets/`（`FilmSheet.ets`、`PaperSheet.ets`）。
- 从 [napi_init.cpp](file:///D:/12423/Documents/project/SpektraLab-oh/app/entry/src/main/cpp/napi_init.cpp)、[Index.d.ts](file:///D:/12423/Documents/project/SpektraLab-oh/app/entry/src/main/cpp/types/liblatent/Index.d.ts) 与 [engineService.ets](file:///D:/12423/Documents/project/SpektraLab-oh/app/entry/src/main/ets/services/engineService.ets) 移除 0 调用的死 NAPI 接口 `renderSample` 与 `frameSize`。
- 删除 [S2Editor.ets](file:///D:/12423/Documents/project/SpektraLab-oh/app/entry/src/main/ets/pages/S2Editor.ets) 中 16 个零引用私有/`@Builder` 方法（`dimensionLabel`、`signed`、`isComposePage`、`infoRow`、`metaText`、`exportView`、`frameHidden`、`paperLabels`、`chipSelected`、`pickPaper`、`chipGroupActive`、`gradeSpecFor`、`commitSceneLatitude`、`filmDeck`、`zeroGradeKnob`、`imprintSettingsRow`）。
- 移除其余模块 19 个零引用非测试导出（`GlassTopBar`、`motion`、`TourOverlay`、`cameraFilters`、`shootCategories`、`debugService#saveImportOriginal`、`exportService`、`iccService`、`imageService`、`sampleMatrixService`、`theme/active`、`theme/glass`、`theme/tokens`）。
- 删除废弃探针脚本 `engine-ohos/tests/film_bypass/probe_fr206.py` 与 `probe_fr206_three.py`，并清理根目录 41 个未跟踪临时杂物（0 字节乱码文件、`NUL`、`鐒cc*`、`dump.txt` 等）。

### 4. 预防性门禁与 FR 表同步
- 在 [check-ui-compliance.py](file:///D:/12423/Documents/project/SpektraLab-oh/engine-ohos/scripts/check-ui-compliance.py) 中新增 `check_main_pages_reachability` 与 `check_module_permissions` 两项静态门禁。
- 同步更新 [45-FR实现对照表.md](file:///D:/12423/Documents/project/SpektraLab-oh/doc/05-%E5%BC%80%E5%8F%91%E6%96%87%E6%A1%A3/45-FR%E5%AE%9E%E7%8E%B0%E5%AF%B9%E7%85%A7%E8%A1%A8.md) 中已移除符号引用。

---

## 三、验收数值

| 检查项 | 结果 | 实测数值 |
|---|---|---|
| `python engine-ohos/scripts/check-invisibles.py .` | PASS | `没有不可见字符`（exit 0） |
| `python engine-ohos/scripts/check-fr-table.py` | PASS | `检查 793 个引用，问题 0 个`（exit 0） |
| `python engine-ohos/scripts/check-fr-table.py --selftest` | PASS | `SELFTEST 18/18`（exit 0） |
| `python engine-ohos/scripts/check-ui-compliance.py --selftest` | PASS | `SELFTEST 29/29`（exit 0） |
| `python engine-ohos/scripts/check-ui-compliance.py` | PASS | `扫描 125 个 .ets · 检查 67 处图标 · FAIL 0 · WARN 0`（exit 0） |
| `bash engine-ohos/tests/arkts/run.sh` | PASS | 56 套单测全绿（exit 0） |
| `bash engine-ohos/scripts/wait-no-build.sh` | PASS | 无构建 `0.212s` 返回（exit 0），`bash -n` 通过 |
| `build-engine.sh` 直指 `upstream/engine` 配置测试 | PASS | CMake 3.28.2 / Clang 15.0.4 配置耗时 `1.6s`（exit 0） |
| `hvigor assembleHap`（经 `build-hap.sh --app` 触发） | PASS | `BUILD SUCCESSFUL in 16 s 364 ms`（33/33 tasks；含 `BuildNativeWithNinja` 5.96s 与 `CompileArkTS` 12.42s；末尾版本号 mtime 提示因本轮未改 `app.json5`） |
| `S2Editor.ets` `#hex`/`rgba(` 行数（含注释） | 记录 | `21`（未新增） |
