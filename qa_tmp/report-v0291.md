# v0.29.1 发布修复报告：HAP 内 9 个过时 SPIR-V 换新 + 出包证明配套

根 `D:/12423/Documents/project/SpektraLab-oh`。发布修复子代理，2026-11-05 17:54–18:01。
范围：`app/AppScope/app.json5`（版本号）+ 跑打包/门禁脚本。**未改**引擎 C++/GLSL、未改 `design/`。
设备：仅模拟器 `127.0.0.1:5555`（x86_64，无 Vulkan）⇒ 真机项标「未验证」。

---

## 1. 同步器自检

### 1.1 任务书要求的命令（对当前工作树）

```
$ bash engine-ohos/scripts/sync-shaders.sh \
    --raw app/entry/src/main/resources/rawfile/spk \
    --spv engine-ohos/build-verify/arm64/engine/resources/vulkan --check
  SPIR-V: rawfile 44 / 构建产物 44，本次同步 0，不一致 0，缺失 0，多余 0
exit=0
```

**与任务书预期的「不一致 9，exit=1」不同**，原因不是同步器坏了，而是**工作树已经被同步过**：
9 个 `.spv` 的 mtime 是 `2026-11-05 17:46`（`spk_sep_fir_acc.spv` 9220 B、`171ab8551519…`），
且 17:50 出的 `dist/LATENT-v0.29.0-arm64-sign.hap` 里 `spk_sep_fir_acc.spv` 已经是 `171ab8551519…`
—— 即引擎侧那次发布构建走的 `build-hap.sh --app` 已经把 `sync-shaders.sh` 跑过了。
本子代理没有（也不需要）再改 app 的 `.spv`。

### 1.2 复现任务书预期的「9 不一致 / exit=1」

用 **v0.28.0 的 HAP 快照**（就是报告 `qa_tmp/report-redcast.md` §3 里那 9 个旧文件）填进临时 rawfile：

```
$ mkdir -p $TMP/vulkan && unzip -q -j dist/LATENT-v0.28.0-arm64-sign.hap \
    'resources/rawfile/spk/vulkan/*.spv' -d $TMP/vulkan     # 44 个
$ bash engine-ohos/scripts/sync-shaders.sh --raw $TMP --spv <arm64 build-verify> --check
  内容不一致 spk_grain_layer_one.spv: rawfile 6cea99029052 / 构建产物 7cb63c638b6e
  内容不一致 spk_grain_layers.spv: rawfile 86b9ff248d29 / 构建产物 a3b862cca299
  内容不一致 spk_grain_simple.spv: rawfile 9b3b5db5dd8f / 构建产物 ab67e20802c5
  内容不一致 spk_iir_df_acc.spv: rawfile 338568a0301a / 构建产物 96383e0e75d5
  内容不一致 spk_lognormal_field.spv: rawfile b31158c19e7e / 构建产物 4d48ae5cc906
  内容不一致 spk_overscan_canvas.spv: rawfile 31029e288db8 / 构建产物 67a9c5a6793d
  内容不一致 spk_overscan_film_present.spv: rawfile 037394b4944a / 构建产物 ea46b32d0b2d
  内容不一致 spk_overscan_light.spv: rawfile b6d239df7835 / 构建产物 d06b59c69d3b
  内容不一致 spk_sep_fir_acc.spv: rawfile d1affdf24d1a / 构建产物 171ab8551519
  SPIR-V: rawfile 44 / 构建产物 44，本次同步 0，不一致 9，缺失 0，多余 0
exit=1
```

### 1.3 单文件负向用例（确认它真会报）

把 **只有** `spk_sep_fir_acc.spv` 换回旧版（v0.28.0 HAP 里的 `d1affdf24d1a`），其余 43 个用新包：

```
  内容不一致 spk_sep_fir_acc.spv: rawfile d1affdf24d1a / 构建产物 171ab8551519
  SPIR-V: rawfile 44 / 构建产物 44，不一致 1
ERROR: rawfile SPIR-V 与构建产物不一致（1 个不同、0 个缺失）；跑一次不带 --check 的同步
exit=1
```

三项合起来：同步器对「旧内容」判 FAIL（1 个或 9 个都能抓）、对「已同步」判 PASS，且不误报。

---

## 2. 版本与产物

### 2.1 版本号（唯一的 app 代码改动）

`app/AppScope/app.json5`（mtime `2026-11-05 17:55`，234 B）：

```diff
-    "versionCode": 2900,
-    "versionName": "0.29.0",
+    "versionCode": 2901,
+    "versionName": "0.29.1",
     "buildVersion": "1",
```

`bundleName` 保持 `com.latentfilm.app`（HAP 内 `module.json` 回读确认，见 §3.3）。

### 2.2 打包（两条链）

| 步 | 命令 | 结果 |
|---|---|---|
| 1 | `bash engine-ohos/scripts/build-hap.sh --app` | BUILD SUCCESSFUL 10 s 860 ms，arm64，17:56 出包 |
| 2 | `bash engine-ohos/scripts/build-engine.sh --abi x86_64` | 重新编出 44 个 SPIR-V（**修掉一个坑，见下**） |
| 3 | `bash engine-ohos/scripts/build-hap.sh --app --abi x86_64` | 17:58，模拟器冒烟用 |
| 4 | `rm -rf app/entry/build/default/intermediates/{libs,stripped_native_libs,merged_native_libs}` + `build-hap.sh --app` | 18:00，**最终 arm64 包**（避免 report-v0230 那个「重建了但没重打包」的坑） |

**打包途中发现并规避的坑（重要）**：`engine-ohos/build-verify/x86_64/engine/resources/vulkan/` 是
`2026-11-05 09:27` 的旧产物，9 个 kernel 与 arm64 不一致（`spk_sep_fir_acc` = `d1affdf24d1a`）。
`build-hap.sh --app --abi x86_64` 会拿 **x86_64 的 spv** 去 `sync-shaders.sh`，等于把刚修好的 rawfile
又写回旧 kernel（18:04 前若直接跑 x86_64 打包就会复现暗红）。所以先重编 x86_64 引擎；
重编后 arm64 与 x86_64 的 44 个 `.spv` **逐字节相同（不一致 0）**——SPIR-V 本身与 ABI 无关，
这正说明旧 x86_64 只是没重跑 glslang。

### 2.3 产物清单

| 文件 | 大小(B) | sha256 |
|---|---|---|
| `engine-ohos/dist/LATENT-v0.29.1-arm64-sign.hap` | 25714952 | `72f546be733187ef34e2c04c08695363e0ee28d23e87764a1edfd427ce4f9411` |
| `engine-ohos/dist/LATENT-v0.29.1-arm64-unsigned.hap` | 25629891 | `a56a931d…` |
| `engine-ohos/dist/LATENT-v0.29.1-x86_64-sign.hap`（模拟器用） | 25944617 | `5b5cfe5e…` |
| `libs/arm64-v8a/liblatent.so`（HAP 内） | 1324536 | `a34a210ecfe20cfae17c3eeea59223864ae5f73c09318024b8ccf86232dca0e2` |

`liblatent.so` 与 v0.29.0 包里那颗**同哈希**（`a34a210e…`，链接 `build-verify/arm64/engine/libspektralab_engine.a`，
该 `.a` mtime 15:33）——本轮没重编引擎 C++，符合「只换 SPIR-V」的范围。

构建日志：`qa_tmp/_build-v0291.log`、`qa_tmp/_build-v0291-x86.log`、`qa_tmp/_build-v0291-final.log`。

---

## 3. 配套证明（最终包 `72f546be…`）

### 3.1 `spk_sep_fir_acc.spv`：HAP 内 sha256 前缀 = `171ab8551519`（暗红的那个 kernel）

```
$ unzip -p engine-ohos/dist/LATENT-v0.29.1-arm64-sign.hap \
    'resources/rawfile/spk/vulkan/spk_sep_fir_acc.spv' | sha256sum
171ab85515190b7abe056deaceacae49b9ebac081657b42aef781b55f0218bd9 *-
```

对照：v0.28.0 HAP 里同一路径是 `d1affdf24d1a57581f0419dd06900d70139d81388085d1b72f56f0a5595ef47d`。

### 3.2 9 个「问题 kernel」逐个 `cmp`（HAP 解包 vs `engine-ohos/build-verify/arm64/engine/resources/vulkan/`）

| 文件 | HAP 内 sha256[:12] | build-verify sha256[:12] | `cmp` |
|---|---|---|---|
| `spk_sep_fir_acc.spv` | `171ab8551519` | `171ab8551519` | EQUAL |
| `spk_grain_layer_one.spv` | `7cb63c638b6e` | `7cb63c638b6e` | EQUAL |
| `spk_grain_layers.spv` | `a3b862cca299` | `a3b862cca299` | EQUAL |
| `spk_grain_simple.spv` | `ab67e20802c5` | `ab67e20802c5` | EQUAL |
| `spk_iir_df_acc.spv` | `96383e0e75d5` | `96383e0e75d5` | EQUAL |
| `spk_lognormal_field.spv` | `4d48ae5cc906` | `4d48ae5cc906` | EQUAL |
| `spk_overscan_canvas.spv` | `67a9c5a6793d` | `67a9c5a6793d` | EQUAL |
| `spk_overscan_film_present.spv` | `ea46b32d0b2d` | `ea46b32d0b2d` | EQUAL |
| `spk_overscan_light.spv` | `d06b59c69d3b` | `d06b59c69d3b` | EQUAL |

全量兜底：**44 个 `.spv` 全部 `cmp`，不一致 0 个**（含上面 9 个之外的 35 个）。

### 3.3 计数、独立 `--check`、`module.json`

```
$ unzip -l <hap> | grep -c '\.spv$'
44
$ bash engine-ohos/scripts/sync-shaders.sh \
    --raw qa_tmp/_v0291_unpack/resources/rawfile/spk \
    --spv engine-ohos/build-verify/arm64/engine/resources/vulkan --check
  SPIR-V: rawfile 44 / 构建产物 44，本次同步 0，不一致 0，缺失 0，多余 0
exit=0
$ python -c "…json.load(<hap 内 module.json>)['app']…"
module.json: 2901 0.29.1 com.latentfilm.app
```

即：**HAP 内 44 个 `.spv`，解包后的 rawfile 用同步器独立复核 exit=0，版本/包名 2901 / 0.29.1 / com.latentfilm.app。**
模拟器那颗 x86_64 包同样带 `171ab8551519…`、`2901 / 0.29.1`。

---

## 4. 门禁输出

| 门禁 | 命令 | 结果 |
|---|---|---|
| 发布体检 | `bash engine-ohos/scripts/verify-release.sh dist/LATENT-v0.29.1-arm64-sign.hap` | **RESULT: PASS**（exit=0） |
| ArkTS 单测 | `bash engine-ohos/tests/arkts/run.sh` | **exit=0，全绿** |
| 不可见字符 | `python engine-ohos/scripts/check-invisibles.py .` | 没有不可见字符（exit=0） |
| FR 对照表 | `python engine-ohos/scripts/check-fr-table.py` | 检查 64 个引用，**问题 0 个** |
| 市场数据 | `python engine-ohos/scripts/check-market-data.py` | **RESULT: PASS**（27/27、7/7、10/10） |
| 市场生成器同步 | `python engine-ohos/scripts/gen-market-data.py --check` | **EXIT=1（既有欠债，非本轮引入，见下）** |

`verify-release.sh` 逐项（完整日志 `qa_tmp/_v0291_verify-release.log`）：

```
  ok   SPIR-V 44 个（与 build-verify 一致）
  ok   profiles 34 个（≥34）
  ok   字体 5 个（≥5）
  ok   光谱 blob 9450196 B
  ok   versionName 0.29.1（与 app.json5 一致）
  ok   bundleName com.latentfilm.app        versionCode 2901
  ok   requestPermissions 0 项（零权限，不需要 ACL）
  ok   含 arm64-v8a          lib: libs/arm64-v8a/liblatent.so
  ok   符号 spk_overscan_canvas / spk_overscan_light / spk_mask_reduce / spk_scene_latitude
  ok   材料封面图齐全（胶片 27/27 · 相纸 7/7 · 相框 10，profiles 27/27）
  ok   rawfile 引用齐全 / 源码与文档无不可见字符 / FR 对照表实现位置可解析
  ok   签名验签通过（hap-sign-tool verify-app，profile type=debug，acls=0）
```

`run.sh`（日志 `qa_tmp/_v0291_arkts.log`）：11 个用例文件，逐个 `ALL OK` / `0 failed` ——
`frameParams 30 passed`、`cropMath 21 passed`、`rawGuard all passed`、`splitMath all passed`、
`delta 9 + 13 passed`、`errorText` / `solveMath` / `colorSpace` 全过、`iccInject 12 passed`、
`printui 21 passed`、`paramsContract 8 passed`。

**唯一非绿项：`gen-market-data.py --check`。** 这是 **v0.16.0 起就存在的已知欠债**，有文档记录：

- `qa_tmp/report-docs-v016.md:38`：「`gen-market-data.py --check` 现在是 EXIT=1 …… `design/10-材料市场-数据.json` 仍有 25 个 `available:false`，而 `marketData.ets` 已手改。这不在本轮授权范围内（`design/` 数据 + 生成器都属另一条线）」。
- 现状对得上：`marketData.ets` 有 **30 个 `available: true` / 4 个 `false`**，JSON 是 **9 个 `true` / 25 个 `false`**，另外 21 条 desc 还差「v1.1/v1.2 开放」尾巴与 2 条 push 档文案。
- 本轮**未触碰**这两个文件（`marketData.ets` mtime 17:33 来自 v0.29.0 的中文名任务，JSON mtime 11-04 23:06）。修它等于把 21 支胶片改回「未开放」，是产品决策，超出「只动版本号 + 跑脚本」的授权，因此**只在报告里记为欠债，不擅自生成**。

---

## 5. 模拟器冒烟（x86_64，无 Vulkan，出图走 mock）

arm64 包装不上模拟器（`install parse native so failed, code:9568347`，ABI 不匹配），故用 §2.2 步 3 的
`LATENT-v0.29.1-x86_64-sign.hap` 装（`install bundle successfully`），`aa start -a EntryAbility -b com.latentfilm.app`。

| 检查 | 证据 |
|---|---|
| 装机版本 | `bm dump -n com.latentfilm.app` → `"versionCode": 2901, "versionName": "0.29.1"` |
| 设置页显示 | 关于卡「版本号 v0.29.1 / 构建号 2901」（截图 + `uitest dumpLayout` 文本） |
| 进程存活 | 全程 `pidof com.latentfilm.app` = `23733`，未重启/未闪退 |
| 首页 | 顶栏「潜影 / 0 张」、空状态「还没有照片 / 导入一张，开始显影 / 导入照片」、底部胶囊三 tab 都在 |
| 市场 | tab 正常（胶片/相纸/边框/配置），分组「彩色负片 10 支」，卡片封面与勾选圈齐全 |
| 设置 | 四张卡（导入与显示 / 导出 / 存储与清理 / 关于）齐全，开关状态正常 |

截图与布局快照（均在 `qa_tmp/`）：

| 文件 | 内容 |
|---|---|
| `qa_tmp/v0291-home.jpeg` | 首页空状态（1320×2856） |
| `qa_tmp/v0291-market.jpeg` | 市场·胶片 tab |
| `qa_tmp/v0291-settings.jpeg` | 设置（含 v0.29.1 / 2901） |
| `qa_tmp/v0291-market-layout.json`、`qa_tmp/v0291-settings-layout.json` | `uitest dumpLayout` 原始 bounds |

结论：**UI 与版本号正确，无崩溃**；顶栏与卡片排版正常（与 v0.29.0 的「四数」一致：标题 148 px、tab 行 2520–2688 px）。
模拟器无 Vulkan，**无法**验证成片颜色。

---

## 6. 未验证项

1. **真机成片颜色**（本次修复的靶心）：模拟器没有 Vulkan，出图走 mock。必须由用户在真机上用 v0.29.1 渲一张，
   确认「暗红」消失（可对照 `qa_tmp/report-redcast.md` §1 的症状：整幅暗红/橙红、缩略图同样红）。**未验证。**
2. **arm64 包的装机**：当前只有 x86_64 模拟器在线，`dist/LATENT-v0.29.1-arm64-sign.hap` 只做了离线证明
   （SPIR-V 逐字节、module.json、验签），没在 arm64 真机上 `install`。**未验证。**
3. **真机性能/导出/24MP** 等 Vulkan 相关项：同 1，全部未验证。
4. **`gen-market-data.py --check` 的 EXIT=1**：已知欠债（§4），需 `design/` 那条线决定「21 支是否正式开放」后
   改 JSON 再重生成，本轮未动。
5. **模拟器上没有做编辑器内实际渲染**（`report-v0290.md` 已说明 mock 出图只能看结构）：本轮只覆盖三个一级页。

---

## 摘要（15 行）

1. 同步器自检：当前工作树 `--check` = 0 不一致 / exit=0 —— rawfile 的 9 个 `.spv` 已在 17:46 被引擎侧打包脚本同步过（mtime 与 0.29.0 包内容为证）。
2. 用 v0.28.0 HAP 快照复现出任务书预期的「不一致 9，exit=1」；单文件负向用例（只换回旧 `spk_sep_fir_acc`）= 不一致 1 / exit=1。
3. 版本号：`app/AppScope/app.json5` → `versionCode 2901` / `versionName "0.29.1"`，bundleName 不变。
4. 打包：arm64 两次（17:56、18:00 最终），最终包前删了 `intermediates/{libs,stripped_native_libs,merged_native_libs}` 强制重打包。
5. 途中发现 `build-verify/x86_64` 的 9 个 spv 是 09:27 旧货，若直接 `--abi x86_64 --app` 会把旧 kernel 写回 rawfile；先重编 x86_64 引擎规避。
6. 重编后 arm64 vs x86_64 的 44 个 spv 逐字节相同（不一致 0），符合 SPIR-V 与 ABI 无关。
7. 最终产物：`dist/LATENT-v0.29.1-arm64-sign.hap` 25714952 B，sha256 `72f546be733187ef34e2c04c08695363e0ee28d23e87764a1edfd427ce4f9411`。
8. `spk_sep_fir_acc.spv` HAP 内 sha256 = `171ab85515190b7abe056deaceacae49b9ebac081657b42aef781b55f0218bd9`，前缀 `171ab8551519` ✔。
9. 另外 8 个 kernel 全部 `cmp` EQUAL；44 个 spv 全量 `cmp` 不一致 0。
10. HAP 内 `.spv` = 44；解包 rawfile 独立 `sync-shaders.sh --check` = exit 0；`module.json` = 2901 / 0.29.1 / com.latentfilm.app。
11. 门禁：`verify-release.sh` PASS；arkts `run.sh` 全绿（11 个文件 0 failed）；invisibles / fr-table / market-data 均 0 问题。
12. `gen-market-data.py --check` 仍 EXIT=1：v0.16.0 起的已记录欠债（`qa_tmp/report-docs-v016.md:38`），本轮未动 `design/` 与 `marketData.ets`。
13. 模拟器冒烟：x86_64 包安装成功、`bm dump` 读到 2901/0.29.1、进程 23733 全程存活；首页/市场/设置三张截图 `qa_tmp/v0291-*.jpeg` 正常。
14. 未验证：真机成片颜色（靶心项）、arm64 真机装机、Vulkan 相关性能/导出、编辑器内实际渲染。
15. 请用户在真机装 v0.29.1 渲一张确认「暗红」消失；若仍红，下一步查 `liblatent.so` 与 SPIR-V 之外的因素（本轮已排除 SPIR-V 配套）。
