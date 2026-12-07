# v0.59.38 滤镜密度审核修复（验收报告）

> 日期：2026-11-30 · 版本：0.59.38 / versionCode 5938 · 分支：master
> 构建：release（`build-app-release.sh`，引擎 `build-engine.sh --build-type Release`）
> 真机：未连接（`hdc list targets` 为空）→ **宿主已验·真机待补**
> 前置：实现 `qa_tmp/report-0.59.37-filter-density.md` · 审核 `qa_tmp/report-0.59.37-filter-density-review.md`

## 1 审核问题与修复对照

| 编号 | 现象 | 改法 | 验收数值 / 文件 |
|---|---|---|---|
| P1 | 导入侧 `camera_filter_density` 无类型 / 范围校验：字符串 `"0.5"` 令 `shootJson` 抛 `toFixed` 错误，`2` / `NaN` / `Infinity` 产生非法或越界 delta，引擎整包拒绝 | `normalizeShoot` 统一收口：`camera_filter` 只放行 `''/w8/w11/w12/w15/w21/w25/w47/w58`，未知 → `''`；密度只接受有限 number 并 clamp [0,1]，字符串 / `null` / 非有限值 → 1.0 | 动态表见 §3.4；`normalize.test.mjs` P1 用例通过；`app/entry/src/main/ets/model/shootParams.ets:577-600`、`:608-637` |
| P2 | 参数卡缺密度：W8 100% 与 W8 50% 卡片相同；有滤镜时「画幅 / 光源」被挤掉；未收录 id 显示裸 id | `RecipeSnapshot.cameraFilterDensity`；有滤镜时卡片显示「滤镜 / 密度」+ `No.8 黄 · 50%`；未收录 id 原样回落；非有限密度按 100% | HAP `modules.abc` 命中「滤镜 / 密度」1 次、`camera_filter_density` 2 次（§4.3）；`EditorVM.ets:293,1252`、`cardStrings.ets:18,50,81`、`cardService.ets:156-160,201-213` |
| P3 | 引擎没有 density 0/0.5/1 的像素测试，「逐字节等价」只有源码阅读支撑 | `bw_checks.py` 新增 `filter_density_checks`：w25/w8 各测 0/0.5/1，两端逐像素、中点单调、非法值拒绝 | **46 PASS / 0 FAIL，rc=0**；数值见 §2；`engine-ohos/upstream/engine/tests/bw_checks.py:86-133` |
| P4 | 密度 0% 时换滤镜画面不变，用户以为换档未生效 | 换档时若当前密度 < 1e-6，toast「当前密度 0%，换档不会改变画面」；不强制重置密度 | HAP `grep -a` 命中「当前密度 0%」1 次；`S2Editor.ets:5250-5251` |
| P5 | 设计文档写「一条滑杆 60vp」「提示行与滑杆同高」，与实测 48/40 不符 | 改为「固定槽位 60vp（单控件；双控件 80），`PrintSlider` 行模式实际 48vp」「提示行 40vp；滑杆行 48vp；都在 60vp 固定槽内居中」 | `design/39-v0.59.37-滤镜密度.md` §2 / §3 |
| P6 | `clampShoot` 对非有限值回量程下限 0，等于静默关滤镜 | 密度单独指定非有限回落 1.0（`SHOOT_NONFINITE_FALLBACK`）；有限越界仍 clamp [0,1] | 动态表 `NaN` / `Infinity` / `-Infinity` → 1.0；`shootParams.ets:462-471`；`auditFixes.test.mjs` A4c |
| P7 | 滑杆默认值硬编码 100 | 改用 `shootNeutralUiOf(this.shootSpecFor('camera_filter_density'))` | `S2Editor.ets:5873`；默认值单一来源 |
| P8 | 无 schema bump 的跨版本后果未写 | 设计说明补：旧 App 读含密度的新配方会丢字段按 100% 渲染，新 App 读旧配方补 1.0；跨版本分享需注意 | `design/39-v0.59.37-滤镜密度.md` §6；`PORT_COVERAGE.md:70` |
| P9 | `shootJson` / `shootDelta` 字符串模板拼接，手改滤镜 id 可注入额外引擎键 | `camera_filter` 走白名单；`shootJson` / `shootDelta` / `latitudeCurveDelta` 的字符串字段改 `JSON.stringify` | 注入串归一化后 `camera_filter=""`，`shootJson` 仍 23 键，`film_bypass` / `date_imprint_text` 均不存在；`shootParams.ets:734-743`；`delta.test.mjs` P9 |
| N1 | 说明页圆点在 50%，文字却说「默认 100%」 | 建议区间改为 0.5–1，文字补「常用 50–100%」 | `editorGuide.ets:1299` 与「滤镜密度」条目 |

## 2 引擎密度测试

命令（D 代理在 Linux x86_64 容器执行）：

```bash
VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json \
python3 engine-ohos/upstream/engine/tests/bw_checks.py \
    --dylib engine-ohos/build/bw-linux/spektrafilm_engine.so
```

环境：Ubuntu 24.04 容器 / GCC 13.3 / Release / Vulkan **lavapipe 软件 ICD**。
**这不是真机、也不是真实 GPU**；渲染结论只代表软件 Vulkan 路径。

| 断言 | w25 | w8 |
|---|---|---|
| density 0 vs 无滤镜 max abs diff | **0.000000** | **0.000000** |
| density 1 vs 省略参数 max abs diff | **0.000000** | **0.000000** |
| density 0.5 vs 0（mean / max） | 0.17637 / 0.38975 | 0.13313 / 0.35659 |
| density 0.5 vs 1（mean / max） | 0.02544 / 0.09108 | 0.01189 / 0.03627 |
| 单调（blue ch1，0 → 0.5 → 1） | 0.5658 → 0.2340 → 0.1861 | 0.5658 → 0.2726 → 0.2496 |
| 非法 `2` | `outside [0.000000, 1.000000]` | 同左 |
| 非法 `"0.5"` | `expects float` | 同左 |

汇总：**46 PASS / 0 FAIL，rc=0**。真机 A/B 仍待补。

## 3 App 侧改动

### 3.1 A：导入与序列化

- `normalizeShoot` 收口 `camera_filter` 白名单与 `camera_filter_density` 有限值 clamp；非有限回落 1.0。
- `shootJson` / `shootDelta` / `latitudeCurveDelta` 字符串字段改 `JSON.stringify`。
- 新增 / 更新单测：`normalize.test.mjs`（P1）、`delta.test.mjs`（P9、A4b）、`sourceDirect.test.mjs`（密度 0 / 0.5）、`auditFixes.test.mjs`（P6）、`chipKeys.test.mjs`（chip 数）。

### 3.2 B：参数卡

- `RecipeSnapshot.cameraFilterDensity` 由 `snapshotRecipe()` 写入。
- 有滤镜时参数卡显示「滤镜 / 密度」+ `No.8 黄 · 50%`；无滤镜仍显示「画幅 / 光源」。
- 未收录 id 原样返回；非有限密度按 100%。

### 3.3 C：编辑器与说明页

- 密度 0% 换滤镜 toast；默认值走 `shootNeutralUiOf(...)`。
- 说明页「滤镜密度」建议区间 0.5–1，条目补「常用 50–100%」。
- `S2Editor.ets` 色值字面量 **10 → 10**、`fontSize(数字)` **15 → 15**（本轮未新增）。

### 3.4 导入前后动态表（宿主 Node，`.build/shootParams.ts`）

| 输入 | normalize 后密度 | `shootJson` 密度 |
|---|---|---|
| `"0.5"`（字符串） | 1 | 1.0000 |
| `2` | 1 | 1.0000 |
| `-1` | 0 | 0.0000 |
| `NaN` | 1 | 1.0000 |
| `Infinity` | 1 | 1.0000 |
| `-Infinity` | 1 | 1.0000 |
| `null` | 1 | 1.0000 |
| `undefined` | 1 | 1.0000 |
| `0.5`（合法） | 0.5 | 0.5000 |
| `0`（合法） | 0 | 0.0000 |

- 未知滤镜 `w99` → `camera_filter = ""`（密度保持 0.5）。
- 注入串 `w8","film_bypass":true,"date_imprint_text":"x` → `camera_filter = ""`；解析 `shootJson` 后 **23 键**，`film_bypass` / `date_imprint_text` 均不存在。

## 4 门禁与产物

### 4.1 门禁

| 门禁 | 命令 | 结果 |
|---|---|---|
| ArkTS 单测 | `bash engine-ohos/tests/arkts/run.sh` | **rc=0，1743 ok / 0 failed，60 suites**（任务书 1734 为 A 代理阶段数，B/C 测试并入后为 1743） |
| 发布校验 | `bash engine-ohos/scripts/.verify-release-lf.sh <hap> --submit` | **RESULT: PASS，22 ok / 0 FAIL** |
| 不可见字符 | `python3 engine-ohos/scripts/check-invisibles.py .` | **0 处** |
| FR 对照表 | `python3 engine-ohos/scripts/check-fr-table.py` | **819 引用 / 0 问题** |
| UI 合规 | `python3 engine-ohos/scripts/check-ui-compliance.py` | **PASS：67 图标 / FAIL 0 / WARN 0**；badge 环最小对比度 **2.030**（proof/bgBase，门槛 2.0） |
| SPIR-V | `verify-release` 内 | **45/45**；profiles 34、字体 5、光谱 blob 9,450,196 B |

### 4.2 产物

| 产物 | 大小 | sha256 |
|---|---|---|
| `engine-ohos/dist/LATENT-v0.59.38-arm64-sign.hap` | 26,757,776 B | `3650e37ba648c8c025e9a49862a7c2e8819d5cbb6b8d4fdc6ad0966fe75de0cb` |
| `engine-ohos/dist/LATENT-v0.59.38.app` | 15,482,981 B | `5b1f8cd1bda0dd0454fab57597bc43106918a30ce3d67ea07421a03e2826f1a7` |
| HAP 内 `libs/arm64-v8a/liblatent.so` | 1,332,576 B | `1bbad5e57a17466eb12da0e2f68425304c87dcd8094887f425259d9c8708a5ce` |

- `versionName 0.59.38` / `versionCode 5938`（HAP `module.json` 回读）。
- `liblatent.so` 哈希与 v0.59.37 相同：本轮未改引擎源码，符合预期。
- 版本递增：`versionCode 5937 -> 5938（递增，OK）`。

### 4.3 HAP 字符串回读

| 查询 | 次数 |
|---|---|
| `unzip -p <hap> ets/modules.abc \| grep -a '滤镜 / 密度'` | **1** |
| `unzip -p <hap> ets/modules.abc \| grep -a '当前密度 0%'` | **1** |
| `unzip -p <hap> ets/modules.abc \| grep -a 'camera_filter_density'` | **2** |
| `unzip -p <hap> libs/arm64-v8a/liblatent.so \| strings \| grep -c 'camera_filter_density'` | **1** |
| `unzip -p <hap> libs/arm64-v8a/liblatent.so \| strings \| grep -c 'camera.filter_density'` | **2** |

说明：任务书给的 `strings | grep -c '滤镜 / 密度'` 实际为 **0**，因为 `strings` 默认只输出 ASCII，而 `modules.abc` 的中文是 UTF-8 字节流；改用 `grep -a` 得到上表 1 次。两条命令都已如实记录。

## 5 真机待补

设备接入后按以下顺序验收，截图与 `uitest dumpLayout` 数值回填：

1. 选 W8 → 光学 › 滤镜密度，100% / 50% / 0% 各截一张，确认 0% 与「无滤镜」肉眼一致。
2. `uitest dumpLayout` 读「滤镜密度」滑杆 bounds，热区高度 ≥44vp。
3. 无胶片时点「滤镜密度」，确认「需要选择胶片」；有胶片未选滤镜时确认「先选一档 Wratten 滤镜」。
4. 保存含 50% 密度的配方 → 重启 → 重新打开，确认读回 50%。
5. 旧配方（无该字段）打开后按 100% 渲染，画面与升级前一致。
6. 折叠 / 展开、转屏各测一次参数区不跳动、标题不被挖孔压住。
7. 导出含 50% 密度的参数卡，截图 / 像素检查 `No.8 黄 · 50%` 与「滤镜 / 密度」。
8. 密度 0% 时换滤镜，确认 toast「当前密度 0%，换档不会改变画面」。
9. 说明页「滤镜密度」：圆点落在 50–100% 区间，文字含「常用 50–100%」。

## 6 构建异常与边界

- `sync-shaders.sh` 与 `verify-release.sh` 工作区均为 CRLF，直接 `bash` 报 `set: pipefail: invalid option name`。本轮对 `sync-shaders.sh` 做**临时 LF 副本**、构建后按原字节恢复（sha256 `d37c355e...` 一致）；`verify-release.sh` 按任务书用同目录 `.verify-release-lf.sh` 临时副本，跑完立即删除。两份受控文件最终均未改动。
- 首次构建因 `DEVECO_SDK_HOME=D:/Software/DevEco Studio/sdk`（Windows 路径）在预检阶段退出；建立 `/tmp/spk-deveco` 符号链接树映射 Linux 命令行工具后成功。未改仓库配置。
- 本轮无 SIGPIPE；无编译错误，未对源码做任何额外修复。
- 工作区有 302 个会话前已存在的未提交改动；本轮未 commit、未 git add、未 revert。
- 未触碰 `app/signing/`、`engine-ohos/dist` 旧产物、`engine-ohos/build/bw-linux`（D 的测试产物）。
- 真机未连接，所有渲染 / 触感 / 观感结论均为宿主验收。

## 7 结论

审核 P1–P9 / N1 全部修复：导入边界、JSON 转义、参数卡密度、0% 换档提示、中性值单一来源、说明页区间、引擎 0/0.5/1 密度测试与跨版本说明均已落地。五项门禁全过（ArkTS 1743/0、verify PASS 22/0、invisibles 0、FR 819/0、UI 67/0/0），签名 HAP / .app 已产出。**状态：宿主已验·真机待补。**
