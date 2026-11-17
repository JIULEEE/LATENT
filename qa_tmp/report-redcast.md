# v0.29.1 引擎诊断：成片整体暗红（渲染回归）

根 `D:/12423/Documents/project/SpektraLab-oh`。诊断/修复子代理，2026-11-05。
范围：**只改 `engine-ohos/`**；不动 `doc/`、`design/`、`app/`（`app/AppScope/app.json5` 由 app worker 改，版本号待合并后统一升 0.29.1）。
设备：只有模拟器在线、无 Vulkan ⇒ 一切真机项标「未验证」，全部验证在宿主 Vulkan（RTX 3060 Ti，`engine-ohos/build/host-gpu`）上做。

## 0 进度日志（边做边追加）

- [ ] 读既有报告与宿主构建/探针工具（`qa_tmp/s5_probe.py`、`engine-ohos/upstream/engine/tests/spk_ctypes.py`）

- [x] 读既有报告与宿主构建/探针工具（`qa_tmp/s5_probe.py`、`engine-ohos/upstream/engine/tests/spk_ctypes.py`）。
      宿主 GPU 构建 = `cd engine-ohos/build/host-gpu && ninja`（**没有** `build-host-gpu.sh`）。
- [x] E1/E2/E3 在宿主全跑通：**全部中性、复现不出暗红** ⇒ 问题不在参数、不在胶片、不在输入色域。
- [x] 找到根因并**在宿主原样复现**：HAP 里 9 个旧 SPIR-V 与新 C++ 不匹配，其中 `spk_sep_fir_acc.spv` 一个就够毁掉整张图。
- [x] 修 + 证明 + 重跑回归脚本（见 §4）。

## 1 现象与截图证据

用户真机 v0.28.0 截图（`C:\Users\12423\Downloads\_cgi-bin_mmwebwx-bin_webwxgetmsgimg__&MsgID=1257821484971867140&skey=@crypt_dc167996_7264e79099b07cdbfbab70313ad8ce52&mmweb_appid=wx_webfilehelper.jpg`）：

| 位置 | 观察 |
|---|---|
| 左「原图」 | 正常：绿色树下儿童游乐场，白平衡正常 |
| 右「成品」 | **整体暗红/橙红，几乎红黑**；不是过饱和，而是整体压暗后只剩红通道有量 |
| 底部 5 张胶片缩略图（Portra 160/400、Ektar 100、Portra 800、UltraMax 4） | **全部同样暗红**，与选哪支胶片/相纸无关 |

用户原话：「现在不管怎么切换色彩空间都是红的要死」。

代码侧交叉印证（只读 app）：`app/entry/src/main/ets/services/filmPreviewService.ets:280-300` 的缩略图是**每支胶片重开会话后真跑 `renderSession(token,'live')`**；`app/entry/src/main/ets/viewmodels/EditorVM.ets:2357-2364` 主渲染只额外传 `input_color_space`/`output_color_space`/`film_stock`/`print_stock`/`preview_long_edge`。⇒ 缩略图与成品**共用同一条管线、同一份输入、同一份资源**，所以症状必然出在「与胶片无关的公共环节」：输入/输出/公共 kernel 二进制。

另外 `app/entry/src/main/cpp/napi_init.cpp` 的 `rgba8_to_linear()` 已把 RGBA8 按 sRGB EOTF 解成线性 float 交给引擎（引擎 `input_cctf_decoding=False` 默认，口径一致），`qa_tmp/report-v0280.md` 也证明 `input_color_space=sRGB` 时纯红只到 R=1.000 ⇒ **不是输入色域**。

## 2 E1–E4：宿主实验与结论

探针：`qa_tmp/redcast_probe.py`（新建）。固定测试卡 592×448，12 个色块（灰 25/50/75/90、纯红/绿/蓝、肤色 (0.87,0.68,0.55)、青/品/黄、白），每块取内 64×64 的 16bit 中位数；参数 `film_stock=kodak_portra_160`、`print_stock=kodak_supra_endura`、`input_color_space=sRGB`、`output_color_space=sRGB`、`preview_long_edge=1600`、`tier=live`，宿主 Vulkan（RTX 3060 Ti）。

### E1 带 vs 整帧（`strip_rows` 0/512/1024）

| 色块 | strip=0 | strip=512 | strip=1024 |
|---|---|---|---|
| grey50 | (44482,44783,43956) | 同左 | 同左 |
| grey90 | (56086,56301,55642) | 同左 | 同左 |
| red | (47649,12858,8621) | 同左 | 同左 |
| skin | (58205,50854,44917) | 同左 | 同左 |

差值 **max 0/65535、0 px**，三档逐位相同 ⇒ 分块/带化（S1–S7 引入的 `strip_rows` 路径）**没有**回归。注：本卡只有 448 行，512/1024 实际没切出多带，多带等价性以 `qa_tmp/report-v0230.md` §4 的 45MP 三档（8bit sha1 `7d0fbc49286b72ab` 全同、16bit 最大差 1/65535）为准。

### E2 中性灰是否变红

输入 (128,128,128)：输出 **(44482,44783,43956)**，8bit ≈ (173,174,171) —— 近中性、G 略高 0.7%，**没有变红**。灰 90% 输入 (230,230,230) 输出 (44724,44988,44348) 同样中性。

### E3 最短链路基线

`film_stock` 与 `print_stock` 是引擎内建枚举（`engine-ohos/upstream/engine/src/core/params.cpp` 的 `set_params` 直接跳过这两个键，不存在 `none`）。改用「5 胶片 × 2 相纸」全矩阵代替，全部正常（grey50 中性、skin 正常），`fujifilm_crystal_archive` 报无 profile 属正常（引擎只有 28 个 profile）。⇒ 引擎的正常链路本身没坏。

顺带排除的两个参数嫌疑：
- `auto_exposure=True`（引擎默认，app 不覆盖）只让整幅**变暗但保持中性**：grey50 = (33945,34143,34248) vs `False` 时 (47950,48294,47461)。
- `tier=live` + `preview_long_edge=1600` 与整帧结果一致。

### E4 老版本像素对照

仓库不是 git，且 `qa_tmp` 里没有历史 PNG；但拿到了更硬的对照物：**今天 17:18 出的 `engine-ohos/dist/LATENT-v0.28.0-arm64-sign.hap` 本体**。直接解包比对：

| 项 | 值 |
|---|---|
| HAP 内 `.spv` 数量 | 44 |
| 与 `engine-ohos/build-verify/arm64/engine/resources/vulkan/`（本次构建产物）**不一致的** | **9 个** |
| HAP 内 `libs/arm64-v8a/liblatent.so` | size 1324536、sha256 `a34a210ecfe2…`（今天新构建，链接 `build-verify/arm64/engine/libspektralab_engine.a`，该 `.a` mtime 2026-11-05 15:33） |

不一致清单（HAP 内 sha256[:12] / 构建产物）：

```
spk_grain_layer_one.spv       6cea99029052 / 7cb63c638b6e   18784 / 18920 B
spk_grain_layers.spv          86b9ff248d29 / a3b862cca299
spk_grain_simple.spv          9b3b5db5dd8f / ab67e20802c5
spk_iir_df_acc.spv            338568a0301a / 96383e0e75d5   16276 / 16864 B
spk_lognormal_field.spv       b31158c19e7e / 4d48ae5cc906
spk_overscan_canvas.spv       31029e288db8 / 67a9c5a6793d
spk_overscan_film_present.spv 037394b4944a / ea46b32d0b2d
spk_overscan_light.spv        b6d239df7835 / d06b59c69d3b
spk_sep_fir_acc.spv           d1affdf24d1a / 171ab8551519    8924 / 9220 B
```

**用这份 HAP 的资源在宿主重放**（把 9 个 HAP 版 `.spv` 覆盖进宿主资源副本，C++ 不变）：

| 色块 | 正常资源（fresh） | HAP 资源（stale） | stale 8bit |
|---|---|---|---|
| grey50 | (33945,34143,34248) | **(7398,4252,3925)** | (29,17,15) |
| grey25 | (20131,21068,20633) | (5528,4017,3916) | (22,16,15) |
| grey75 | (41428,41626,41397) | (8800,4427,3929) | (34,17,15) |
| grey90 | (44724,44988,44348) | (9533,4509,3920) | (37,18,15) |
| red | (36244,9787,6564) | (16244,4782,3730) | (63,19,15) |
| green | (21227,34554,12315) | (5196,5977,4158) | (20,23,16) |
| blue | (5690,22289,37077) | (2183,4239,7818) | (8,16,30) |
| skin | (44294,38704,34181) | (10503,4556,3870) | (41,18,15) |
| white | (45543,45817,45110) | (9770,4542,3923) | (38,18,15) |

**整幅压暗 + R≈2–3×G、R≈2.5×B、所有色块一并塌陷** —— 与用户截图「暗红/红黑」完全一致，且与胶片无关（换胶片只是换 profile，红黑来自公共 kernel）。

**单文件二分**（每次只把一个 HAP 版 `.spv` 塞回 fresh 资源，grey50 输出）：

| 替换的旧 kernel | grey50 输出 |
|---|---|
| 无（全 fresh） | (30214,30239,30249) |
| `spk_grain_layer_one` / `spk_grain_layers` / `spk_grain_simple` / `spk_iir_df_acc` / `spk_lognormal_field` / `spk_overscan_canvas` / `spk_overscan_film_present` / `spk_overscan_light` | (30214,30239,30249) 不变 |
| **`spk_sep_fir_acc`** | **(6934,4222,3935)** 复现暗红 |

⇒ 9 个旧 SPIR-V 里只要 `spk_sep_fir_acc.spv` 一个过旧，整张成片就暗红。

## 3 根因

**一句话：HAP 打包时用的是仓库里 2026-11-02 14:35 提交的旧 SPIR-V，而 `liblatent.so` 是今天用新 C++ 静态链接的 —— 旧 `spk_sep_fir_acc` 会把「无累加器平面」的 `accumulate==2` 模式当成「读累加器」，于是读一块 S1 起就不再分配/清零的池 buffer，把胶片模糊平面（`film_blurs`）写成垃圾，负片密度整体塌陷，印相出来就是压暗的红黑。**

### 3.1 打包链路为什么让它漏过去

- `engine-ohos/scripts/build-hap.sh:100` 起：`--app` 分支 `RAW="${HAP_DIR}/entry/src/main/resources/rawfile/spk"`。
- 同文件 `:118-136` 的 `--app` 分支**只数数量**：
  `raw_spv="$(find "$RAW/vulkan" -name '*.spv' | wc -l)"`，然后 `[[ "$raw_spv" == "$EXPECTED_SPV" ]] || die ...`（44 == 44 通过），`raw_count`、`raw_profiles` 同理。**从不比对内容，也不从 `$SPV_DIR`（= `build-verify/<abi>/engine/resources/vulkan`）同步**。
- 只有旧的 `hap/` 分支（`:138-163`）才 `cp "${SPV_DIR}"/*.spv "$tmp/vulkan/"`。
- 结果：v0.22–v0.28 每次只跑 `build-hap.sh --app` 的包都是「新 C++ + 9 个旧 SPIR-V」；44 这个数字还恰好一直对得上（S5 之后没再增删 kernel），所以数量校验收不到任何信号。

### 3.2 旧 kernel 到底做错了什么（机制，逐指令级）

现行源码 `engine-ohos/upstream/engine/src/shaders/vulkan/spk_sep_fir_acc.comp`（可分离三通道 FIR，被 `blur.cpp` 的 `film_blurs`/降采样共用）：

```glsl
layout(set = 0, binding = 4, std430) readonly buffer Meta { uint value[]; } meta;
// hint/weight/accumulate 语义（当前版本）
if (accumulate == 1u)      sum = acc + sum * mix_weights;   // 累加
else if (accumulate == 2u) sum = sum * mix_weights;         // 无累加器平面（S1 优化）
```

C++ 侧 `engine-ohos/upstream/engine/src/pipeline/blur.cpp:63-85`：

```cpp
const uint32_t meta_v[6] = {img.h, img.w, uint32_t(R), 0, 0, 0};              // 首遍：plain
const uint32_t meta_h[6] = {img.h, img.w, uint32_t(R), 1, acc_mode, 0};       // 次遍：acc_mode==2
```

`acc_mode == 2` 是 **S1（`qa_tmp/report-m7-plan.md:159,188`）** 引入的内存优化：mixture 的首组件**不再 `alloc_zeroed` 一块累加器平面**，用 `out = wt*conv` 代替 `0 + wt*conv`。前提是 shader 认得 2。

把 HAP 里那份旧 `.spv` 反汇编（自写 SPIR-V word 解析；宿主无 `spirv-dis`）后，旧 kernel 的收尾逻辑是：

```
Load   %accumulate
INotEqual  317 $0            // accumulate != 0
BranchConditional -> 读 accumulator[]   ← 只要非 0 就读累加器
   sum = acc + sum * mix_weights
```

即旧版把 `accumulate` 当**布尔**：`0 = plain，非 0 = 读累加器`。于是 `acc_mode==2` 在旧 kernel 下**照样去读 `Accumulator` buffer**——而 S1 之后这块平面根本没分配/没清零，拿到的是池里上一轮残留或未初始化内存（`engine-ohos/upstream/engine/src/gpu/gpu.hpp` 的尺寸分档池在 S6 又改过一次，更容易被别的角色复用）。垃圾值直接写进 `film_blurs` 的输出平面。

新鲜 `.spv` 的同一段多出 S1 的第二分支（指令级差异：fresh 比 stale 多 `Branch/Label/Load/IEqual/SelectionMerge/BranchConditional/Label/Load/AccessChain×4/Load/CompositeConstruct/FMul/Store`），即 `accumulate == 2u → sum = sum * wt`。

下游后果：胶片模糊平面（halation/glow 的扩散量）是负片密度的组成部分，它被写成垃圾后 `log_e_film`/`film_couplers` 的密度整体失真，印相阶段反演后**只剩红通道有量、整体压暗**。这也解释了为什么「换色彩空间没用」：色偏发生在印相之前的密度域。

### 3.3 为什么宿主测不出来

宿主 `engine-ohos/build/host-gpu` 每次 `ninja` 都从 `.comp` 重新编译 `.spv` 到 `build/host-gpu/upstream/engine/resources/vulkan/`，永远是 fresh 的；只有 HAP 打包走「app rawfile 里那份提交过的旧文件」。所以宿主一切正常、真机全红。

## 4 修法与证明

### 4.1 改了什么

只动 `engine-ohos/`，**引擎源码一行没改**（S1–S6 的 C++ 是对的，错的是打进 HAP 的二进制）。

| 文件 | 改动 |
|---|---|
| `engine-ohos/scripts/sync-shaders.sh` | **新增**。`--raw <rawfile>/spk --spv <build-verify>/<abi>/engine/resources/vulkan`：逐文件 `cmp` 比对，缺/异则用构建产物覆盖（`cp` 后回读校验），报多余文件、数量不符；`--check` 只校验、不一致退出 1。 |
| `engine-ohos/scripts/build-hap.sh:123-131` | `--app` 分支在原有「只数数量」之前调用 `sync-shaders.sh --raw "$RAW" --spv "$SPV_DIR"`，并加注释说明这条回归；`:76-78` 的 `EXPECTED_SPV` 注释补一句「数量只是兜底，内容靠 sync-shaders.sh」。 |

为什么这样修：症状源头是**打包链路**，不是渲染算法。数量断言（44 == 44）在 S5 之后永远不会失败，所以必须在 `--app` 分支做内容级同步/校验。同步对象就是 `SPV_DIR`＝`engine-ohos/build-verify/<abi>/engine/resources/vulkan`，与 `liblatent.so` 同一次 `build-engine.sh` 产出，天然配套。

（`edit` 采用「写 `.new` 再 `os.replace`」的原子替换：正在跑的 `build-hap.sh` 仍持旧 inode，不会被截断成半截脚本。）

### 4.2 证明

**(a) 同步器在 app rawfile 的副本上有效**（不碰 `app/`：先 `cp -R app/entry/src/main/resources/rawfile/spk/vulkan qa_tmp/_raw_copy/`，再按下面的顺序跑）。
复现/修复两份资源图已存 `qa_tmp/_redcast/`：`e4_stale_kernels.png`（HAP 旧 kernel → 暗红）、`e4_fresh_kernels.png`（修后 → 正常），同一张 12 色块卡、同一组参数，肉眼即见回归与修复。

```
sync-shaders.sh --check   → 9 个「内容不一致」，exit=1
sync-shaders.sh           → 本次同步 9，exit=0
sync-shaders.sh --check   → 不一致 0，exit=0
sync-shaders.sh（再跑一遍） → 本次同步 0，exit=0（幂等）
```

**(b) 守卫能抓到当前仓库状态**（只读）：

```
$ bash engine-ohos/scripts/sync-shaders.sh --raw app/entry/src/main/resources/rawfile/spk \
      --spv engine-ohos/build-verify/arm64/engine/resources/vulkan --check
  SPIR-V: rawfile 44 / 构建产物 44，本次同步 0，不一致 9，缺失 0，多余 0
ERROR: rawfile SPIR-V 与构建产物不一致（9 个不同、0 个缺失）；跑一次不带 --check 的同步   # exit=1
```

**(c) 用「修好之后会打进去的」资源重跑 E1/E2**（`kodak_portra_160` + `kodak_supra_endura`，宿主 Vulkan）：

| 色块 | 修前（HAP 里的旧 kernel） | 修后（fresh kernel） | 8bit |
|---|---|---|---|
| grey50 (128,128,128 in) | (7398,4252,3925) | **(44482,44783,43956)** | (173,174,171) |
| grey25 | (5528,4017,3916) | (20131,21068,20633) | (78,82,80) |
| grey75 | (8800,4427,3929) | (41428,41626,41397) | (161,162,161) |
| grey90 | (9533,4509,3920) | (44724,44988,44348) | (174,175,173) |
| red | (16244,4782,3730) | (36244,9787,6564) | (141,38,26) |
| green | (5196,5977,4158) | (21227,34554,12315) | (83,134,48) |
| blue | (2183,4239,7818) | (5690,22289,37077) | (22,87,144) |
| skin | (10503,4556,3870) | (44294,38704,34181) | (172,151,133) |
| white | (9770,4542,3923) | (45543,45817,45110) | (177,178,176) |

- E2 判据：灰 50% 的 R/G/B 差 (44482,44783,43956) —— **max 通道差 1.1%，无 R 高于 G/B 的现象**（修前 R/G = 1.74）。
- E1 判据：`strip_rows=0/512/1024` 三档逐位相同（见 §2 E1），修前修后都是 0 px 差异。
- 底色/肤色/纯色全部回到正常色域，整幅亮度回到 16bit 的 ~68%（0.68 线性 ≈ 8bit 176），并且与胶片无关的特性消失。

**(d) 回归脚本全绿**（宿主，`engine-ohos/build/host-gpu`，Vulkan on RTX 3060 Ti）：

| 脚本 | 结果 |
|---|---|
| `engine-ohos/tests/arkts/run.sh` | 8 passed / 0 failed |
| `engine-ohos/tests/di_encode_kernel/run.sh` | 1975 项断言 / 0 失败 |
| `engine-ohos/tests/overscan_raster/run.sh` | ALL OK (0 failures) |
| `engine-ohos/tests/scene_latitude_kernel/run.sh` | 24117 项断言 / 0 失败 |
| `engine-ohos/tests/tiff16_reader/run.sh` | 110 passed / 0 failed |
| `strip_executor.py --dylib <host dll>` | 0 failed（`strip_rows=1` 与整帧 byte-identical；overscan 画布分带重规划正常） |
| `iir_band.py --dylib` | 0 failed（strip 512/256 与整帧 16bit max|Δ|=0，8bit sha1 同为 `37bd33d2a3956af9`） |
| `strip_fir.py --dylib` | 0 failed（6 个高度、5 个带边界全部 `beb19627b327eb58`） |
| `pool_invariants.py --dylib` | 29 项 ok / 0 failed（复用与不复用两例可比：8 fresh/145 reused vs 0 fresh/153 reused） |
| `band_purity.py`（静态 P4 探针） | `P4 holds: no band-able stage can reach a plane-wide read`、`--self-test` 0 failed |

注：这些脚本在 Windows 上需要 `PYTHONUTF8=1`（否则 `band_purity.py` 读 `pipeline.cpp` 会撞 GBK 解码错误），并把 `C:/msys64/mingw64/bin` 加入 PATH 才能加载宿主 dll — 与本次回归无关。

### 4.3 生效前提（重要）

`app/` 不归本代理改，所以**仓库里 `app/entry/src/main/resources/rawfile/spk/vulkan/` 的 9 个旧 `.spv` 仍是旧的**；修好的是「下次 `build-hap.sh --app` 会自动同步」。因此：

- 今天 17:18 出的 `LATENT-v0.28.0-arm64-sign.hap` **仍是坏的**（§2 E4 直接从它里面取到了 9 个旧 kernel）。
- 必须用打了补丁的脚本重新 `bash engine-ohos/scripts/build-hap.sh --app` 出一次包（app worker 合并 0.29.1 时一起做即可），产物里 44 个 `.spv` 才会与 `liblatent.so` 配套。
- 想手工确认：`unzip -p <hap> 'resources/rawfile/spk/vulkan/spk_sep_fir_acc.spv' | sha256sum` 应为 `171ab8551519…`。

## 5 未验证项与回滚面

未验证（模拟器无 Vulkan，无法上真机）：
1. **真机复验**：需要在真机上装重打的包，看①Portra 160/400、Ektar 100、Portra 800、UltraMax 4 五张缩略图是否恢复正常色；②同一张游乐场照片是否不再暗红。这是本报告唯一缺的证据链。
2. 另外 8 个旧 kernel（`spk_grain_*`、`spk_iir_df_acc`、`spk_lognormal_field`、`spk_overscan_*`）在真机 v0.22–v0.28 上一直按旧逻辑跑。同步后会**同时**改这些阶段的行为：颗粒强度/尺寸（S5 的 `grain_layer_one`）、halation IIR 的 bit-exact 边界（`iir_df_acc` 的 DF 进位）、画布/`film_present`/`light`（overscan）、`lognormal_field`。宿主侧这些路径的等价性单测（`iir_band.py`、`strip_fir.py`、`overscan_raster`）全绿，但**真机画面会与 v0.28.0 有可见差异**（属于「回到设计值」，不是新回归）。
3. 模拟器（x86_64）不跑 Vulkan，`--abi x86_64` 的打包路径只做了 `bash -n` 语法检查，未实跑。

回滚面（很小）：
- 引擎 C++/GLSL 零改动，回滚只需还原 `engine-ohos/scripts/build-hap.sh` 的两处（`:76-78` 注释、`:123-131` 调用）并删除 `engine-ohos/scripts/sync-shaders.sh`；此后 `--app` 又回到「只数 44 个文件」的行为，即重新带回本 bug。
- 不涉及 `strip_rows`/池/带化逻辑，故 §2 E1 的三档等价性、§4(d) 全部脚本结论不受回滚影响。
- `app/AppScope/app.json5` 未动；版本号待 app worker 合并后统一升 v0.29.1。

### 摘要（20 行）

1. 现象：真机 v0.28.0 成片整体暗红/红黑，5 支胶片缩略图同样暗红，换色彩空间无效。
2. 宿主（Vulkan，同一引擎源码）跑 E1/E2/E3 全部正常、灰度中性 ⇒ 不是参数、不是输入色域、不是带化。
3. E1：`strip_rows` 0/512/1024 三档逐位相同（0 px 差异）⇒ 分块/池没有回归。
4. E4：直接解包 `dist/LATENT-v0.28.0-arm64-sign.hap`，44 个 `.spv` 里 **9 个**与本次 `build-verify/arm64` 产物不一致。
5. 这 9 个是 2026-11-02 14:35 的旧文件；同期 `liblatent.so` 却是今天新编译（静态链 `build-verify/arm64/engine/libspektralab_engine.a`，mtime 15:33）。
6. 用 HAP 里那份旧资源在宿主重放：灰 50% (128,128,128) → **(7398,4252,3925)**（8bit (29,17,15)），全部色块塌成红黑，与用户截图一致。
7. 单文件二分：9 个里只有 **`spk_sep_fir_acc.spv`** 一个就足以复现；其余 8 个单独换不影响。
8. 机制：旧 kernel 把 meta 的 `accumulate` 当布尔（`!=0` 就读累加器）；现 C++（S1，`blur.cpp:63-85`）用 `acc_mode=2` 表示「**不分配**累加器平面，直接 `wt*conv`」。
9. 于是旧 kernel 去读一块 S1 起不再分配/清零的池 buffer → `film_blurs` 平面被写垃圾 → 负片密度塌陷 → 印相后只剩红通道。
10. 为什么宿主测不出：宿主每次 `ninja` 都重编 `.spv`，只有 HAP 打包走「app rawfile 里提交过的旧文件」。
11. 为什么漏检：`build-hap.sh:118-136` 的 `--app` 分支**只数 `.spv` 个数**（44==44 恒真），从不比对内容，也不从 `$SPV_DIR` 同步；只有旧 `hap/` 分支才 `cp`。
12. 修：新增 `engine-ohos/scripts/sync-shaders.sh`（逐文件 `cmp`/覆盖/回读校验，`--check` 只校验退出 1）。
13. 修：`engine-ohos/scripts/build-hap.sh:123-131` 在 `--app` 分支调用它；`:76-78` 注释说明「数量只是兜底」。
14. 引擎源码/GLSL 零改动 —— S1–S6 的实现是对的，错的是打进 HAP 的二进制。
15. 证明：同步器在 app rawfile 副本上「9 修 → check 通过 → 再跑幂等」；对当前仓库 `--check` 退出 1 并列出 9 个文件。
16. 证明：fresh 资源重跑，灰 50% → (44482,44783,43956)，R/G=0.99（修前 1.74），全部色块回到正常色域。
17. 证明：`tests/*/run.sh` 5 个全绿（8 / 1975 / ALL OK / 24117 / 110 项）；`strip_executor`、`iir_band`、`strip_fir`、`pool_invariants`、`band_purity` 全 0 failed。
18. 生效前提：仓库里 app rawfile 的 9 个 `.spv` 仍是旧的（`app/` 不归本代理改），必须用补丁后的脚本重新 `build-hap.sh --app` 出包；17:18 的 v0.28.0 HAP 仍是坏的。
19. 未验证：真机复验（模拟器无 Vulkan）；同步后另外 8 个 kernel 的行为也会回到设计值，真机画面会有可见但正确的差异。
20. 回滚：还原 `build-hap.sh` 两处 + 删 `sync-shaders.sh` 即可（会把 bug 带回来）。`app/AppScope/app.json5` 未动，版本号待 app worker 合并后统一升 v0.29.1。
