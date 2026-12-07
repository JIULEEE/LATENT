# v0.59.37 滤镜密度（Wratten 0–100%）验收报告

> 日期：2026-11-30 · 版本：0.59.37 / versionCode 5937 · 分支：master
> 构建：release（`build-app-release.sh`，引擎 `--build-type Release`）
> 真机：未连接（`hdc list targets` 为空）→ 本报告为宿主验收，真机待补
>
> **v0.59.38 已补引擎 A/B 与全部审核修复，见 `qa_tmp/report-0.59.38-filter-density-fixes.md`。**

## 1 现象与需求

「光学 › 滤镜」自 v0.52 起只能整档选择 Wratten 滤镜（w8 / w11 / … / w58），
无法表达「半浓度」或「淡到几乎没有」。摄影上的滤镜浓度就是染料的光学密度，
应当可连续缩放，而不是只有「装上 / 不装」。

本轮实现 A 案：**Wratten 镜头滤镜 0–100% 密度**。
B 案（整张胶片/配方强度）未开工，排在 A 验收之后。

## 2 方案：为什么是 `T^s` 而不是线性不透明度

- 光学密度定义 `D(λ) = -log10 T(λ)`；浓度缩放 `D_s = s·D`，等价于 `T_s = T^s`。
- `s = 1`：直接使用 `f.t[i]` 原表，**不做 pow**，默认路径逐字节不变。
- `s = 0`：所有波长 `T^0 = 1`，光学恒等，等同 `camera_filter = ""`。
- 表中存在硬零，取 `kFilterDensityFloor = 1e-4` 再 pow，避免 `0^s` 在中间浓度把整段波长直接归零。
- 滤镜因数按绿层重新归一，18% 灰的曝光不随浓度漂移。
- 只乘在负片光谱灵敏度上；颗粒、光晕、相纸、扫描链不变。
- 不做「整张照片叠一层滤镜色」的线性 mix，符合 PRD §2.2「不是加了滤镜的照片」。

## 3 改法

### 3.1 引擎（SHOOT 层，需重打包）

| 文件 | 改动 |
|---|---|
| `engine-ohos/upstream/engine/src/core/params.hpp:338` | `CameraParams::filter_density = 1.0`（0…1，native only） |
| `engine-ohos/upstream/engine/src/core/params.cpp:212` | `kFields` 新增 `camera_filter_density` → `camera.filter_density`（F / SHOOT / 0…1 / 默认 1.0） |
| `engine-ohos/upstream/engine/src/core/params.cpp:283` | `float_slot()` 返回 `&p.camera.filter_density` |
| `engine-ohos/upstream/engine/src/core/hanatos.cpp:23,178-191` | `kFilterDensityFloor = 1e-4`；`film_sensitivity` 按 `s` 选原表或 `pow(max(t, floor), s)`，并用绿层归一滤镜因数 |
| `engine-ohos/upstream/engine/tests/parity_schema.py` | `NATIVE_ONLY["camera_filter_density"]` |
| `engine-ohos/upstream/engine/PORT_COVERAGE.md` | 记录已实现 |

### 3.2 App 模型

| 文件 | 改动 |
|---|---|
| `app/entry/src/main/ets/model/shootParams.ets:47,85,122,284,428,462,508,545,586,613,688,743` | `ShootKey` / `ShootParams` / 默认 1.0 / `SHOOT_SPECS`（0–100%，step 1，scale 100）/ `SHOOT_RANGE` 0…1 / get / with / normalize / same / delta / json |
| `app/entry/src/main/ets/model/types.ets:131-134` | `RenderParams.camera_filter_density?: number` |
| `app/entry/src/main/ets/model/sourceDirect.ets:117` | 密度为 0 时视为直出中性，与「无滤镜」同路径 |
| `app/entry/src/main/ets/services/sampleMatrixService.ets`、`diagnosticsRunner.ets` | 传 `camera_filter_density: 1.0` |
| 旧配方 / 旧项目 | 缺字段 → `normalizeShoot` 补 1.0；无 schema bump |

### 3.3 UI

| 文件 | 改动 |
|---|---|
| `app/entry/src/main/ets/model/chipKeys.ets:67-68` | `CHIP_CAMERA_FILTER_DENSITY = 'camera_filter_density'`，文案「滤镜密度」 |
| `app/entry/src/main/ets/model/shootCategories.ets:41` | 「光学」chips 追加「滤镜密度」，紧跟「滤镜」 |
| `app/entry/src/main/ets/pages/S2Editor.ets:5862-5871` | `shootDeck` 分支：无胶片 →「需要选择胶片」；无滤镜 →「先选一档 Wratten 滤镜」；否则 `shootSlider('camera_filter_density', 100)` |
| `app/entry/src/main/ets/pages/S2Editor.ets:6107-6125` | `shootSlider` 用 `shootUiOf` / `shootEngineOf` 做 UI 百分比 ↔ 引擎 0…1 换算 |
| `app/entry/src/main/ets/pages/S2Editor.ets:6130` | `shootHintRow()`，40vp，切 chip 时照片不顶动 |
| `app/entry/src/main/ets/model/editorGuide.ets:415,1299` | 说明页条目与 `vis('滤镜密度', … '0 – 100 %', '默认 100 %')` |

参数区高度仍为 `DECK_PARAMS_H = 84`；未新增色值、字号、圆角、图标、模糊或阴影。
`S2Editor.ets` 色值字面量 10 → 10（`design/39-v0.59.37-滤镜密度.md §4`）。

### 3.4 测试与文档

- `engine-ohos/tests/arkts/delta.test.mjs`：`shootJson` 必带密度；0.5 / 0 的 delta。
- `normalize.test.mjs`：旧数据补 1.0。
- `sourceDirect.test.mjs`：密度 0 / 0.5 的直出判定。
- `auditFixes.test.mjs`：复用会话不残留上一档浓度。
- `chipKeys.test.mjs`：chip 数 57 → 58。
- `doc/05-开发文档/45-FR实现对照表.md:816-820`：FR-239。
- `doc/00-项目总览与路线图.md`：v0.59.37 版本行。
- `design/39-v0.59.37-滤镜密度.md`：UI 差异说明。
- `app/entry/src/main/ets/model/changelog.ets:20-29`：0.59.37 更新记录（current）。

## 4 验收数值

| 门禁 | 命令 | 结果 |
|---|---|---|
| ArkTS 单测 | `bash engine-ohos/tests/arkts/run.sh` | **rc=0，1726 ok / 0 failed** |
| 发布校验 | `bash engine-ohos/scripts/verify-release.sh <hap> --submit` | **RESULT: PASS，22 ok / 0 FAIL** |
| 不可见字符 | `python engine-ohos/scripts/check-invisibles.py .` | **0 处**（源码与文档无不可见字符） |
| FR 对照表 | `python engine-ohos/scripts/check-fr-table.py` | **815 引用 / 0 问题** |
| UI 合规 | `python engine-ohos/scripts/check-ui-compliance.py` | **PASS：67 图标 / FAIL 0 / WARN 0**；badge 环最小对比度 **2.030**（门槛 2.0） |
| SPIR-V | `verify-release` 内 | **45/45** 与 build-verify 一致 |
| 签名 | `hap-sign-tool verify-app` | 证书链可验 |

### 4.1 产物

| 产物 | 大小 | sha256 |
|---|---|---|
| `engine-ohos/dist/LATENT-v0.59.37-arm64-sign.hap` | 26,759,060 B | `aae5eaff9252654ae9152a83ca3e19824dfd8d7e34335f3489b32d6a5815832c` |
| `engine-ohos/dist/LATENT-v0.59.37.app` | 15,481,821 B | `9db4fd056a49d23a7cc1be8d0326a4c54c9afb2ffad2fd0e9f7384a93f18560c` |
| HAP 内 `libs/arm64-v8a/liblatent.so` | 1,332,576 B | `1bbad5e57a17466eb12da0e2f68425304c87dcd8094887f425259d9c8708a5ce` |

- `app/AppScope/app.json5`：versionCode **5937** / versionName **0.59.37**。
- 回读 HAP 内 `liblatent.so`：`strings` 命中 `camera_filter_density` 1 次、`camera.filter_density` 2 次，确认新字段已进包，不是只改源码。

### 4.2 默认路径

`s = 1` 走原表、不做 pow，默认 100% 与旧版整档滤镜逐字节等价。
该 A/B 需要真实引擎出图，宿主无编译产物，**留给真机补**。

## 5 真机待补

设备接入后按以下顺序验收，截图与 `uitest dumpLayout` 数值回填本节：

1. 选 W8 → 光学 › 滤镜密度，100% / 50% / 0% 各截一张，确认 0% 与「无滤镜」肉眼一致。
2. `uitest dumpLayout` 读「滤镜密度」滑杆 bounds，热区高度 ≥44vp。
3. 无胶片时点「滤镜密度」，确认提示「需要选择胶片」；有胶片未选滤镜时确认「先选一档 Wratten 滤镜」。
4. 保存含 50% 密度的配方 → 重启 → 重新打开，确认读回 50%。
5. 旧配方（无该字段）打开后按 100% 渲染，画面与升级前一致。
6. 折叠 / 展开、转屏各测一次参数区不跳动、标题不被挖孔压住。

## 6 构建异常与处理（如实记录）

- `build-hap.sh --app --rebuild-engine --release` 引擎与 hvigor 均成功，末段版本一致性检查的
  `find | sort | head` 管道触发 **SIGPIPE，退出 141**；随后用 `build-app-release.sh` 重新
  `build-engine.sh --build-type Release` 并 `hvigor product=release` 产出签名包，最终
  `verify-release --submit` PASS。产物以 4.1 的哈希为准。
- 工作区 `verify-release.sh` 为 CRLF，直接 `bash` 会报 `pipefail\r` / `env.sh` 路径带 `\r`；
  本次用 `tr -d '\r'` 的临时副本 + `python3` 的临时 `python` 垫片执行，**未修改任何受控文件**，临时文件已删除。
- 工作区有 301 个会话前已存在的未提交改动；本轮未 commit、未 revert。
  `app/AppScope/app.json5` 由本轮收口单一写入者修改。

## 7 未做 / 下一步

- **B 案（整张胶片/配方强度）未开工**：预计 3–5 人日，需要在图像空间做扫描混合，
  0% 不再是物理路径，需先确认产品口径（0% = 原图，非物理）。
- **C 案（全局 look 不透明度）不做**：与 PRD §2.2「不是加滤镜的照片」冲突。
- 建议顺序：A 真机验收 → 再决定 B。

## 8 结论

A 案在宿主侧完成：引擎、App 模型、UI、测试、FR 表、设计说明、更新记录、签名包全部落地，
5 项门禁全过。**真机未验，状态为「宿主已验·真机待补」**。
