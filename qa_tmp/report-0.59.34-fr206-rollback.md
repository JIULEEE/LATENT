# report · 0.59.34 —— 回退 FR-206 方案 A：无胶片下参数重新生效

- 日期：2026-11-20
- 版本：`0.59.34 / 5934`
- 来源：用户 2026-11-20「现在这个版本调节曝光等等参数都没有用」

## 1. 现象

0.59.33 上，新建项目（默认胶片 = 无）进入编辑器后：

- 印相页第一个类别「曝光」是死的：整个「印相」页签被置灰，点进不去；
- 前期的「曝光补偿」、相纸、测光、滤镜等同样被置灰/只弹 toast，拖动没有画面变化；
- 用户表述为「调节曝光等等参数都没有用」。

## 2. 根因

v0.59.26 落地了 FR-206「方案 A」：引擎侧 `pipeline.hpp` 新增 `direct_wanted()`，

```cpp
bool direct_wanted() const {
    if (di_active_ || params_.io.scan_film || params_.film.info.is_positive()) return false;
    return params_.io.source_direct || params_.io.film_bypass;   // ← 问题在这一行
};
```

`io.film_bypass` 就是「胶片 = 无」，而「无」**正是新建项目的默认值**。于是只要选了无胶片，
不管 App 有没有发 `source_direct=false`，引擎都把整场渲染派发到 `run_source_direct`
（只有 input_cast / decode / geometry / overscan / cctf，**没有** exposure / print / paper /
滤镜 / 测光）。UI 侧 0.59.26 同步把这些控件整块置灰，等于默认状态下编辑器大部分参数失效。

这与 v0.47 的设计决定和用户原话冲突：`doc/05-开发文档/120-v0.47-胶片无与引擎旁路.md §2`
记着用户 m16178「应该是只是没有一键的胶片效果，其他的都要能操作边框什么的都要可以用」，
正是当年**否决**整体旁路（方案 A）的理由。

## 3. 改法

**引擎**：`engine-ohos/upstream/engine/src/pipeline/{pipeline.hpp,pipeline.cpp,engine.cpp}`
整段还原到 v0.59.18（HEAD）——`direct_wanted()` 删除，六处派发恢复为只看 `io.source_direct`，
`direct_negative_params` 的隐藏路径（`prepare_lut` / `medium_probe_params` / `spk_export_di`）
一并还原。

**UI**：`pages/S2Editor.ets` 删除 0.59.26 的方案 A 置灰，只保留 v0.47 的颗粒/光晕锁定：

- 常量 `NO_FILM_LOCKED_SHOOT_CATS` / `NO_FILM_LOCKED_SHOOT_CHIPS` / `NO_FILM_NOTICE` 删除；
- `launcherNoFilmLocked()`、`chipNoFilmLocked()` / `catNoFilmLocked()` / `shootChipNoFilmLocked()`
  / `shootFirstUsableChipOf()` / `firstUsableShootCat()` / `noFilmShootReason()` /
  `noFilmChipReason()` 删除；`shootCatLocked()` 回到「只锁 颗粒 / 光晕」；
- `launch()`、`pickMaterialSub()`、`pickChip()`、`pickPaper()`、`normalizeDeckChip()`、
  `closeCompose()`、`catCircle()`、`pillChip()`、测光行、滤镜行、相纸卡片的「无胶片」拦截删除；
- 补回 `model/shootCategories.ets#shootFirstChipOf` 的 import（0.59.26 用 `shootChipsOf` 替换掉了，
  还原后重新需要）。

**默认态「无胶片 = 原图」不变**：`model/sourceDirect.ets#shouldSourceDirect` 仍在全中性时发
`source_direct=true`，引擎直出路径不变（0.59.26 实测直出 vs 源图 RMSE 0.000 沿用）；一旦调印相 /
相纸 / 曝光 / 滤镜，`source_direct=false`，经 `film_bypass` + 印相链正常成像。

**文档**：`app/AppScope/app.json5` 5933→5934 / 0.59.33→0.59.34；`model/changelog.ets` 新增 0.59.34
（当前 = 0.59.34）；`doc/00-项目总览与路线图.md` 版本行、`doc/05-开发文档/45-FR实现对照表.md`
FR-206 行与节标题、`doc/05-开发文档/152-未完成与差距清单.md` 第 6 条同步回退说明。

## 4. 验收数值

### 4.1 门禁（主会话独立复跑）

| 命令 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | **rc=0**（含 `changelog`、`sourceDirect`、`editorBackKeys` 等套件 0 失败） |
| `bash engine-ohos/scripts/verify-release.sh <hap> --submit` | **RESULT PASS**（SPIR-V 45/45、profile release、签名验签通过） |
| `python engine-ohos/scripts/check-invisibles.py .` | **rc=0** |
| `python engine-ohos/scripts/check-fr-table.py` | **801 个引用，问题 0 个** |
| `python engine-ohos/scripts/check-ui-compliance.py` | **69 处图标 · FAIL 0 · WARN 0 · PASS** |

### 4.2 编译与产物

- 引擎：`build-hap.sh --app --rebuild-engine` 阶段重建
  `engine-ohos/build-verify/arm64/engine/libspektralab_engine.a`（2026-11-20 21:29:11）；
  本轮**未改 shader**，`.spv` 哈希不变（verify 45/45 通过）。
- `build-app-release.sh`：EXIT=0，`RESULT: PASS`。
- 产物（`engine-ohos/dist/`）：

| 文件 | 大小 (B) | sha256 |
|---|---:|---|
| `LATENT-v0.59.34-arm64-sign.hap` | 26,759,123 | `34d959f8a128ccf5187b37ee82e924ee9a0d5cc956360a99a0317b1fd4f680a7` |
| `LATENT-v0.59.34-arm64-unsigned.hap` | 30,241,350 | `24ed2c42eee2e5fe81109ee0dba9297cb7fe3480cc3212a00575da42f9f4e66e` |
| `LATENT-v0.59.34.app` | 15,484,139 | `f391857671f2b79f2993df231996134a6d3ca22e9b8da58bc8a54ee957e51c36` |

- `app/build-profile.json5` 构建后无残留改动。
- 包内引擎与新构建一致：HAP 内 `libs/arm64-v8a/liblatent.so` sha256
  `232a4233…7981`（1,338,816 B）= `app/entry/build/release/intermediates/stripped_native_libs/.../liblatent.so`，
  其 mtime **晚于**引擎静态库 `libspektralab_engine.a`（21:29:11）——回退后的引擎确实进了包。

### 4.3 数值口径

- 默认态（无胶片 + 全中性）：App 发 `source_direct=true`，走 `run_source_direct`，成片与源图
  逐像素一致 —— 沿用 0.59.26 宿主实测 **RMSE 0.000 / maxabs 0**。
- 改动印相曝光 / 曝光补偿 / 相纸 / 滤镜后：`source_direct=false`，
  `film_bypass=true` + 印相链 —— `pipeline.cpp#film_scale_and_expose` 的 `node_exposure`
  在 `film_bypass` 下仍运行（`film_boost` / `film_grain` / `film_couplers` 才旁路），
  `node_local_adjust` 与 `node_lens_blur` 也不受旁路影响。

## 4.4 真机验收（2026-11-20，`2NP0224A10015764` / Pura 70 Pro）

**装的是 debug 签名包**：零售机拒收本地 release HAP（`9568322 not trusted app source`）。
用 `.git/build-profile.local.json5` 临时替换 `app/build-profile.json5`（DevEco 自动签名，
bundle `com.latentfilm.app`，profile type=debug，`device-ids` 含本机
`491D…C394`，与 `bm get --udid` 一致），
`build-hap.sh --app` 出 `latent-default-signed.hap`（30,356,649 B，verify-app PASS），
`hdc install -r` 成功；装完已还原 `app/build-profile.json5`（`git diff` 为空）。

测试对象：内置示例照片（`default_scene.jpg` 1600×1067，胶片 = **无**，即新建项目默认态）。

| 操作 | 读数 | 成品区（截图 RMSE / 均值变化） | 原图对照区 |
|---|---|---|---|
| 印相 › 曝光 | 1.00× → 1.12× | **RMSE 35.76**，亮部上冲、暗部压黑，对比大幅拉开（均值 -1.47 基本持平） | RMSE 0.87（参考层不变） |
| 前期 › 曝光补偿 | 0 → -1.2 EV | **RMSE 31.68**，右半均值 **-16.22** | RMSE 0.81 |
| 材料 › 相纸 | Portra Endura → Crystal Archive II | **RMSE 38.58**，全画布均值 -8.35 | — |
| 印相 › 滤镜 | M 滤镜 0 → + | **RMSE 8.45**；R -2.92 / G **+4.60** / B -1.49（品红滤光片吸收绿，方向正确） | — |
| 前期 › 光学 › 测光 | 点开 | 出现 中央重点 / 平均 / 中值 三项，可切换（不再弹 toast） | — |

- 默认态（无胶片 + 全部中性）「成品」与「原图」对照：整幅截图 signed mean **+0.25 DN**，
  p5/p95 = -10.3 / +11.0；同一状态连拍两张 RMSE 0.00（截图无噪声）——差异来自「原图」层
  与引擎成片各自的重采样路径，肉眼不可分辨；逐像素 0.000 的精确结论仍以宿主实测为准。
- v0.47 锁定保留：前期「颗粒」「光晕」仍为 `opacity 0.35` 且点击提示「需要选择胶片」，
  与本轮回退目标一致。
- 截图/布局落盘：`qa_tmp/05934-device/`（s3 打开、s4/s5 印相曝光、s6/s7 曝光补偿、
  s8/s9 相纸、s10/s11 滤镜、s12/s13 光学与测光、g2/g3 重启后默认态对照）。
- 画布坐标取自截图检测：x 56–1204、y 658–1423（1148×765，比例 1.5006 ≈ 3:2）。

## 4.5 全参数巡检（2026-11-20，同机同包，无胶片默认态）

方法：关掉对比分屏，用全画布截图（x 56–1204 / y 719–1484）做改动前后 RMSE；
每次改动后等渲染真正完成（**当时按 12–15 s 保守等待**；2026-11-20 23:20 读设备日志更正：
1600×1067 LIVE 单帧实际 `engine 202–213 ms / wall 222–232 ms`，冷启全量 `wall 1271 ms`，
详见 `report-0.59.36-dead-panel-and-perf.md §3`）。短截图仍会读到旧帧——
第一次测「扫描光圈」就是这么误判成 0 的，重测 15 s 后 RMSE 53.41。

| 页签 | 参数 | 读数变化 | RMSE | 结论 |
|---|---|---|---:|---|
| 印相 | 曝光 | 1.00×→1.12× | 37.44 | ✅ |
| 印相 | 滤镜（M） | 0→+ | 37.82（R−17.1 G+6.5 B−9.8） | ✅ |
| 印相 | 光源 | 3400K→Kinoton 75P | 41.55（R+28.4 B−15.4） | ✅ |
| 印相 | 预闪 | 0→+ | 88.31 | ✅ |
| 印相 | 局部对比 | 关→开 | 37.01 | ✅ |
| 印相 | 眩光 | 0→+ | 36.74 | ✅ |
| 前期 | 曝光补偿 | 0→−1.2 EV | 31.68 | ✅ |
| 前期 | 显影伽马 | 0→+ | 36.98 | ✅ |
| 前期 | 高光阴影·宽容度 | 关→开 | 37.01 | ✅ |
| 前期 | 高光阴影·高光收容 | 0→3.5 档 | **0.90**（max 25） | ◐ 极弱，非零 |
| 前期 | 光学·镜头虚化 | 0→+ | 36.07 | ✅ |
| 前期 | 光学·扫描光圈 | 0→22.0 f | 53.41 | ✅ |
| 前期 | 光学·高动态范围 | 关→开 | 41.79 | ✅ |
| 前期 | 光学·测光 | 三项切换 | — | ✅ 可切换 |
| 前期 | 光学·耦合 | 开→关 | **0.00** | ❌ 完全无变化 |
| 前期 | 光学·耦合量 | 1.0×→1.5× | **0.00** | ❌ 完全无变化 |
| 前期 | 光学·画幅 | 135→4×5 | **0.68** | ❌ 视觉无变化 |
| 前期 | 局部·局部曝光 | 0→+ | 56.69 | ✅ |
| 前期 | 局部·局部色温 | 0→+ | 37.41 | ✅ |
| 前期 | 颗粒 / 光晕 | 点击 | 不切换 | 设计锁定（v0.47「需要选择胶片」） |
| 调色 | 温度 | 0→+ | 39.79 | ✅ |
| 调色 | 饱和 | 0→+83 | 肉眼明显变浓 | ✅ |
| 材料 | 相纸 | Portra Endura→Crystal Archive II | 38.58 | ✅ |
| 材料 | 边框 | 无→135 全画幅 | 53.39（齿孔边框画上） | ✅ |

**唯一仍「调了没反应」的三项：耦合、耦合量、画幅。** 三者都是胶片侧属性：
`film_couplers` 与 `film_grain` 在 `film_bypass`（胶片=无）下按设计旁路，
`画幅`（`camera.film_format_mm`）只决定颗粒的物理尺度。也就是说它们不是回退没修好，
而是「无胶片时本来就该无效」；但 UI 上它们和颗粒/光晕不一样——颗粒/光晕会拦截并提示
「需要选择胶片」，这三个可以拖、数值会变、画面不动。属于 UX 不一致，非回退缺陷。
`高光收容` 只在 `宽容度` 打开后才参与（关着时 RMSE 0.00），打开后 3.5 档仅 0.90，属于本来就弱的参数。

**另记（debug 包性能，已更正）**：本报告初稿写「debug 包单帧 10–14 s」是**错的**——
那是截图轮询的等待时间，不是渲染耗时。2026-11-20 23:20 读设备日志
`/data/app/el2/100/base/com.latentfilm.app/haps/latent/files/latent.log`：1600×1067 LIVE
单帧 `engine 201.8–213.1 ms / wall 222–232 ms`，冷启全量 `wall 1271 ms`；
连续 15 次点「+」被合并成约 4 次渲染，**全程无 `watchdog` 日志**。
早先会话里出现的「显影超时，已解锁」本轮未能复现，日志里也没有对应记录，待有触发条件时再查。
详见 `report-0.59.36-dead-panel-and-perf.md`。

## 5. 未做 / 待补

1. ~~**真机待补**~~ ✅ 2026-11-20 已完成，见 §4.4。设备上安装的是 **debug 签名包**（零售机不接受
   release 签名）；装上后 `dist/` 里的 `LATENT-v0.59.34-arm64-sign.hap` 被 debug 包覆盖，已重跑
   `build-app-release.sh` 还原（EXIT 0 / RESULT PASS）：`-sign.hap` 26,759,125 B
   sha256 `56e570fc9074c0c9…f13fd639`，`.app` 15,484,282 B sha256 `f727ea65f311d492…bec2b7a6`
   —— 与 §4.2 的旧哈希不同属正常（重编译产物非比特级可复现）。
2. ~~未逐个复验其余无胶片控件~~ ✅ 2026-11-20 已补，见 §4.5 全参数巡检（24 项）。
   其中耦合 / 耦合量 / 画幅 在无胶片下按设计无效，已在 **0.59.35** 与颗粒/光晕一致锁掉，
   见 `qa_tmp/report-0.59.35-no-film-chip-lock.md`。
3. `qa_tmp/fr206-20261118/stats.json` 是方案 A 时期的验收数据，本轮仅作为「默认态仍直出」的
   历史依据引用，不再作为改动验收。
