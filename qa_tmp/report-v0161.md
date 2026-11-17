# v0.16.1 · M4 FR-14 Scene Latitude（场景宽容度一键测量）实现报告

- 起始版本：v0.16.0 → 目标 v0.16.1（versionCode 1601 / versionName 0.16.1）
- 执行者：实现子代理（唯一构建者）
- 设备 `2NP0224A10015764`：**掉线**，真机项一律标「未验证」
- 本文件按步骤追加，避免中断丢结论。

---

## Step 0 · 改前事实确认

- `engine-ohos/upstream/engine/src/pipeline/scene_latitude.cpp:65` 有派发
  `gpu_->dispatch("spk_scene_latitude", {in, p, n, out}, ...)`；`p` 是 19 个 float。
- `src/gpu/vulkan_gpu.cpp:56` 的 `kKernels[]` **无** `spk_scene_latitude` → 真机会报
  `Vulkan kernel not ported: spk_scene_latitude`（`vulkan_gpu.cpp:513`）。
- `src/shaders/scene_latitude.metal:43-85` 是 Metal 参考；`src/core/latitude_fit.cpp:40`
  的 `slm::delta()` 是 double 精度的同一曲线，`src/core/latitude_fit.hpp:20` 给
  `kMidgray = 0.184`、`kDomainStops = 24.0`。
- C ABI 已存在：`include/spektrafilm/spk_engine.h:234`
  `spk_scene_latitude(session, request_json, out_json)`；`host/main.cpp:656` 已有
  `scene_latitude` probe 命令；`src/pipeline/engine.cpp:2000-2192` 返回
  `fit.params_delta` 的 8 个 `scene_latitude_*` 键（`params.cpp:121-128` 的 `kFields` 真名）。
- 计数现状：`scripts/build-engine.sh:147` 断言 41，`scripts/build-hap.sh:73`
  `EXPECTED_SPV=41`，`resourceService.ets:27` `EXPECTED_FILES = 129`。

（后续步骤在此追加）

---

## Step 1 · Vulkan kernel：`src/shaders/vulkan/spk_scene_latitude.comp`（新建，120 行）

对照两处写的：Metal `src/shaders/scene_latitude.metal:43-85`（求值顺序）与 CPU
`src/pipeline/scene_latitude.cpp`（`p[]` 的 19 个槽位、norm 三分支、split 的 along）。
数值以 CPU 的 `slm::delta()` 为准（kernel 里的驻留量只有 `2^d`，所以只要 d 一致，增益就一致）。

要点（都是踩过的坑，不是随手写的）：

- **4 个 storage buffer**：`binding 0` in（3 float/px）、`1` parameters（19 float）、
  `2` count（uint）、`3` out。与 `spk_highlight_headroom` / `spk_boost` 同一套布局；
  `vulkan_gpu.cpp` 的描述符全是 `VK_DESCRIPTOR_TYPE_STORAGE_BUFFER`，**没有 push constant**，
  所以 19 个 float 走 buffer 而不是 `layout(push_constant)`。
- `local_size_x = 256`，与 `kWorkgroup`（`vulkan_gpu.cpp:49`）一致。
- `spk_global_index()` 折行：`gl_GlobalInvocationID.y * (gl_NumWorkGroups.x * gl_WorkGroupSize.x)
  + gl_GlobalInvocationID.x` —— 超过 `maxComputeWorkGroupCount[0]` 的派发会被
  `vulkan_gpu.cpp` 折成多行工作组，不折行就会重复/漏像素。
- `slm_departure()` 三个分支照抄 `core/latitude_fit.cpp:14`（m==2 的闭式、m==1、一般 pow），
  包括 `if (!(D > 0.0)) return 0.0;` 这个 NaN 友好的写法。
- `isfinite(v)` 在 GLSL 里没有，拆成 `!isnan(v) && !isinf(v)`。
- `uint norm = uint(parameters.value[6])`；`exp2(-24.0)` 的域下界、`clamp(log2(...), -24, 24)`、
  `clamp(exp2(d), exp2(-30), exp2(30))` 三层夹取都保留。
- split：`w >= h ? (i%w + 0.5)/w : (i/w + p[18] + 0.5)/h`，`p[18]` 是条带渲染的首行偏移
  （整帧渲染时为 0）。

## Step 2 · 注册（5 处，全在下面这段里）

| 文件 | 行 | 改动 |
|---|---|---|
| `engine-ohos/upstream/engine/src/gpu/vulkan_gpu.cpp` | 109 | `{"spk_scene_latitude", 4, kWorkgroup},`（`spk_highlight_headroom` 之后） |
| `engine-ohos/upstream/engine/CMakeLists.txt` | 149 | `SPEKTRALAB_VULKAN_KERNELS` 末行 `spk_highlight_headroom spk_scene_latitude` |
| `engine-ohos/scripts/build-engine.sh` | 147 | 断言 `spv_count == "42"`（原 41），die 文案同步 |
| `engine-ohos/scripts/build-hap.sh` | 74 | `EXPECTED_SPV=42`（原 41） |
| `app/entry/src/main/ets/services/resourceService.ets` | 28 | `EXPECTED_FILES = 130`（原 129）——漏了就是启动即「资源部署失败」 |

用户可见的计数也一起改了（否则设置页/存储页会显示「129/129」而实际 130）：
`app/entry/src/main/ets/services/storageService.ets:16,117,329`、
`app/entry/src/main/ets/pages/S8Storage.ets:104,129`。

新 `.spv` 已同步进 `app/entry/src/main/resources/rawfile/spk/vulkan/spk_scene_latitude.spv`
（9772 B，两个 ABI 的 md5 相同：`120093637db8042e55b66419c063ec14`）。

## Step 3 · NAPI：`app/entry/src/main/cpp/napi_init.cpp`

C ABI **不用新增**：`include/spektrafilm/spk_engine.h:234` 早就有
`spk_scene_latitude(session, request_json, out_json)`，`host/main.cpp:656` 也早有
`scene_latitude` probe 命令，所以只补了 NAPI 这一层：

- `napi_value SceneLatitude(env, info)`（`:766-797`）：`(token, requestJson)`，`g_mu` 锁、
  查 `g_sessions`、调 `spk_scene_latitude`；失败回
  `{"ok":false,"stage":"scene_latitude","status":N,"error":"..."}`，成功回
  `{"ok":true,"ms":N,"result":<引擎 JSON>}`（与 `SolveSession` 同一形状）。
- 注册 `{"sceneLatitude", nullptr, SceneLatitude, ...}`（`:835`）。
- 类型声明 `app/entry/src/main/cpp/types/liblatent/index.d.ts`：
  `export const sceneLatitude: (token, requestJson) => string;` + `latent` 对象里一行。

## Step 4 · ArkTS：按钮 + VM

新建/改动 5 个文件：

1. `model/types.ets`（+76 行）`LatitudeDelta / LatitudeFitSide / LatitudeFitIssue /
   LatitudeFit / LatitudeMedium / LatitudeScene / SceneLatitudeResult / SceneLatitudeReport`
   —— 只声明界面真用到的字段，键名以 `engine.cpp:2140-2192` 的 JSON 为准。
2. `model/solveMath.ets`：`latitudeFailure(report)`（`ok` 为假时的错误原文）+
   `latitudeRefusal(report)`（被拒时取 `fit.issues` 前两条人话）。
3. `model/shootParams.ets`：`latitudeCurveDelta(delta)` —— 把**界面没有滑杆**的四个键
   （`scene_latitude_norm` / `highlight_knee` / `shadow_knee` / `max_lift`）拼成 delta。
   为什么必须发：`shootDelta` 只发 four 个界面键，knee 是引擎解出来的；
   只发 room 会让引擎用旧 knee 跑（`shootParams.ets:385` 那条注释说的是同一件事）。
4. `services/engineService.ets`：`sceneLatitudeTask`（`@Concurrent`）+ `measureSceneLatitude`。
5. `viewmodels/EditorVM.ets`：
   - `@Trace latitudeBusy / latitudeMeasured`；私有 `latitudeCurve`（引擎里当前那份解算键）、
     `latitudeCurvePending`（下一次提交要带上、发完清空）、`latitudePrevShoot/PrevCurve`。
   - `measureLatitude()`：`measureSceneLatitude(token,'{}')` → `fit.valid` 为假就提示
     「无需压缩 · <issues>」；为真则把 4 个界面键塞进 `this.shoot`、解算键塞进
     `latitudeCurvePending`，然后**直接** `pushShootCommit()`（不走 80 ms 防抖：一次
     测量的四项是一份，防抖会被下一次点击切碎）。
   - `undoLatitude()`：把测量前的 `shoot` 与解算键原样写回，同样一次提交。
   - `pushShootCommit()` 的 delta 现在是 `mergeDelta(shootDelta, frameDelta, curve)`，
     `curve` 只在测量/撤销那一次非空。
   - `syncParams()`（新会话）也带上 `latitudeCurve`：换胶片/换照片会重开 session，
     引擎参数回默认值，不补这一份的话「量过 → 换胶片」会让 knee 静默回 ±2。
   - `setShootDraft()` 里：手改任何 `scene_latitude*` 键就清掉 `latitudeMeasured` +
     `latitudePrevShoot` —— 用户接管了曲线，再点「撤销测量」不该默默抹掉手改值。
   - 常量 `LATITUDE_DEFAULT_CURVE_DELTA`（`norm=power, K=±2, L_max=4`，抄
     `params.hpp:298-314`）：撤销时**显式**写回默认值，而不是只把 room 归 0。
6. `pages/S2Editor.ets`：「前期（shoot）」→「宽容度」chip 里，开关下面加一行可点按钮
   `latitudeMeasureRow()`：主标题「一键测量场景」、副标题「按当前照片测宽容度，可撤销」
   （测过之后变成「撤销测量 / 恢复测量前的宽容度」），行高 40 与开关行一致（切 chip
   不顶动照片），右侧「测量 / 恢复 / 测量中…」。结果写 `vm.notice`，由既有
   `statusLine()`（`S2Editor.ets:3055`）显示。

## Step 5 · 宿主侧数值对照（新建 `engine-ohos/tests/scene_latitude_kernel/`）

`main.cpp` 把 `.comp` 的 `main()` **逐行镜像**成 C++（float，同精度、同求值顺序，
含 split 的 `along` 与 `i%w / i/w` 两条路径），参考实现是 CPU 的
`spk::slm::delta()`（double，`core/latitude_fit.cpp:40`，包含 `bound_lift`）。
`run.sh` 照 `tests/overscan_raster/run.sh` 的写法（`pick_cxx`、钉 `TMPDIR/TMP/TEMP`、
mingw 的 DLL 路径）。

```
==> spk_scene_latitude：kernel 镜像 vs CPU slm::delta（相对误差上限 1e-3）
PASS rooms off (k must be 1)                        checks= 2408 max_rel_err=0.000e+00
PASS highlight only, m=2                            checks= 2410 max_rel_err=3.527e-06
PASS shadow only, m=2                               checks= 2408 max_rel_err=3.381e-07
PASS both sides, m=1                                checks= 2408 max_rel_err=1.591e-06
PASS both sides, m=3                                checks= 2408 max_rel_err=1.751e-06
PASS both sides, bound L=0.5                        checks= 2408 max_rel_err=2.252e-06
PASS norm=Y                                         checks= 2411 max_rel_err=2.645e-06
PASS norm=max                                       checks= 2410 max_rel_err=3.053e-07
PASS split 0.5, landscape 8x2                       checks= 2423 max_rel_err=3.527e-06
PASS split 0.4, portrait 2x8, row0=4                checks= 2423 max_rel_err=3.019e-06
==> 24117 项断言，0 项失败
```

最差相对误差 **3.527e-06**，比验收要求的 1e-3 小三个数量级——也就是 float kernel 与
double 参考之间的差就是浮点舍入本身（这条曲线没有相减相消的地方可炸）。

⚠️ **这里跑的不是 SPIR-V**：宿主（Windows/mingw）没有 Vulkan ICD，起不了 compute
pipeline。`run.sh` 证明的是「kernel 的算术 == CPU 参考」；「同一份 SPIR-V 在 Vulkan 上
跑出来的像素 == CPU」这一条只能在真机上验证，见文末「未验证」。

---

# 验收（逐条对应用户给的 6 项）

## 1) `.comp` + `kKernels[]` + CMake + 两处计数断言的 diff 摘要

| 文件 | 改动 | 说明 |
| --- | --- | --- |
| `engine-ohos/upstream/engine/src/shaders/vulkan/spk_scene_latitude.comp` | **新建** 120 行 | Metal `src/shaders/scene_latitude.metal:43-85` 的逐行移植；4 buffer（in/p/n/out）、`local_size_x=256`、`spk_global_index()` 折行、无 push constant |
| `engine-ohos/upstream/engine/src/gpu/vulkan_gpu.cpp:104-109` | +5 行 | `{"spk_scene_latitude", 4, kWorkgroup},` + 4 行注释（binding 数与 `scene_latitude.cpp:38` 的 4 个 `buf()` 一致） |
| `engine-ohos/upstream/engine/CMakeLists.txt:149` | 1 行 | `spk_highlight_headroom spk_scene_latitude` |
| `engine-ohos/scripts/build-engine.sh:147` | 1 行 | `[[ "$spv_count" == "42" ]] || die "SPIR-V 数量应为 42，实际 ${spv_count}…"` |
| `engine-ohos/scripts/build-hap.sh:73-74` | 2 行 | `EXPECTED_SPV=42` + 注释 `rawfile set must match exactly. v0.16.1 / M4 added spk_scene_latitude (41 -> 42).` |
| `app/entry/src/main/ets/services/resourceService.ets:28` | 1 行 | `const EXPECTED_FILES = 130;` + 注释说明「42 = 上面的 41 + spk_scene_latitude.spv」 |
| `app/entry/src/main/ets/services/storageService.ets:16,117,329`、`pages/S8Storage.ets:104,129` | 5 处 | 用户可见的「129 个文件」文案同步成 130（漏改会显示错数字） |
| `app/entry/src/main/resources/rawfile/spk/vulkan/spk_scene_latitude.spv` | 新增 9772 B | 与两 ABI 产物 md5 一致 `120093637db8042e55b66419c063ec14` |

kernel 与 Metal 的唯一**有意**差异：
- `isfinite(v)` → `!isnan(v) && !isinf(v)`（GLSL 450 没有 `isfinite`，等价）；
- `p[6]` 取 norm 用 `uint(parameters.value[6])`（GLSL 的显式转换；Metal 是 `(uint)p[6]`）；
- 索引一律走 `spk_global_index()`（折行分派，与 `spk_highlight_headroom.comp` 同一套写法规避超大图的 65535 组上限）。

## 2) `llvm-strings` 证明新库里有 `spk_scene_latitude`

工具：`D:/Software/DevEco Studio/sdk/default/openharmony/native/llvm/bin/llvm-strings.exe`（MSYS 无 `strings`）。

```
== engine-ohos/build-verify/x86_64/libentry.so (1461016 B)
spk_scene_latitude
== engine-ohos/build-verify/arm64/libentry.so (1279104 B)
spk_scene_latitude
```

两个 ABI 各一次（引擎 lib 由 `build-engine.sh --abi all` 产出，`--abi all` 里两边的 spv 计数断言都过）。
另外 HAP 里真正跑的 `libs/arm64-v8a/liblatent.so`（1163352 B，10:14）也含该串，且
`^sceneLatitude$` 命中 1 次 —— 说明 NAPI 注册真的进了包，不是只改了源码。

## 3) 三处 spv 计数 = 42，HAP 内 42

```
engine-ohos/build-verify/x86_64/engine/resources/vulkan: 42 spv
engine-ohos/build-verify/arm64/engine/resources/vulkan: 42 spv
app/entry/src/main/resources/rawfile/spk/vulkan:        42 spv
```

HAP 解包：
```
spv: 42
['resources/rawfile/spk/vulkan/spk_scene_latitude.spv']
['libs/arm64-v8a/libc++_shared.so', 'libs/arm64-v8a/liblatent.so']
```
`build-hap.sh` 自己也打了一行 `HAP 内 .spv: 42（期望 42）`，rawfile 校验行是
`130 files (19M), 42 spv`。

## 4) 单测输出

见 Step 5（`bash engine-ohos/tests/scene_latitude_kernel/run.sh`）：**24117 项断言 0 失败**，
最差相对误差 **3.527e-06** < 1e-3。10 组覆盖：rooms 关、高光/阴影单侧、双侧 × m∈{1,2,3}、
`max_lift=0.5`（bound_lift 生效）、norm∈{Y,max}、半帧对横向 8×2、纵向 2×8（`i/w + row0` 那条路径）。

## 5) build 末尾三段 + `check-invisibles.py`

```
==> 签名 HAP

==> 使用 hvigor 产物（DevEco 自动签名的 profile）: latent-default-signed.hap

==> verify-app
11-05 10:14:41.281  INFO - Digest verify result: true, DigestAlgorithm: SHA-256
11-05 10:14:41.287  INFO - verify: Verify success
11-05 10:14:41.289  INFO - verify-app success

==> 产物
  文件                                                大小(B)  sha256   备注
  dist/LATENT-v0.16.1-arm64-unsigned.hap                 25408833  227c2fb2 25M
  dist/LATENT-v0.16.1-arm64-sign.hap                     25499520  b9f913b6 25M
  HAP 内 .spv: 42（期望 42）
  1163352  2026-11-05 10:14   libs/arm64-v8a/liblatent.so
```

`python engine-ohos/scripts/check-invisibles.py .` → `没有不可见字符`，EXIT 0（第一次
不带参数跑过是 usage 报错 EXIT 2，脚本要 repo-root 参数）。

版本号：`app/AppScope/app.json5:5-6` = `"versionCode": 1601` / `"versionName": "0.16.1"`，
产物名 `LATENT-v0.16.1-arm64-sign.hap` 已如实反映。

## 6) 真机未验证（明确列出）

设备掉线（`hdc list targets` → `[Empty]`），`hdc install` 没执行，因此下面这些**只有代码与
宿主证据，没有真机证据**：

1. **`Vulkan kernel not ported: spk_scene_latitude` 是否真的消失**——kernel 已注册且 spv 进包，
   但「pipeline 真跑到这条 dispatch 且不再报错」只在 Vulkan 上能证。
2. **SPIR-V 与 CPU 的逐像素一致**（设计 §3.4 要求 Metal/lavapipe 最大绝对误差 ≤ 1/65535）。
   宿主单测证的是「kernel 的算术 == `slm::delta`」，不是「这份 SPIR-V 编出来的机器码 == CPU」。
   宿主是 Windows/mingw，没有 Vulkan ICD，起不了 compute pipeline。
3. **单次 ≤600 ms / 第二次 <50 ms** 的性能验收——要真机 + 真实照片。
4. **高光裁切像素比例降 ≥50%**——同样的原因（要渲染真图统计）。
5. **按钮在真机上的手感**：「一键测量场景」进入「撤销测量」的两态、测量中禁用、
   以及「撤销后 `scene_latitude_*` 归零、像素差 = 0」。代码路径上撤销是把改前 4 个界面键
   + 3 个解算键原样写回，且 `active=false` 时 knee 不参与像素计算，所以理应成立，但没跑过。
6. `taskpool` 里跨线程调 `latent.sceneLatitude` 的实际耗时与是否触发 V8 序列化瓶颈。

---

# 实现要点与自评

- **为什么不发 `scene_latitude_norm` 之外的键给引擎**：`fit.params_delta` 里给了 8 个键，界面
  只管 4 个（active/hi_room/sh_room/rolloff），另外 3 个（两个 knee + max_lift）是解算结果、
  界面既没有滑杆也不该让人手改；`norm` app 从不改（session 恒为 `"power"`，与 fit 的 base 相同），
  所以真的不发（`latitudeCurveDelta` 里只发 norm/knee/knee/max_lift 四个，active 走 `shootDelta` 那条路）。
- **为什么两半分开记**：`ShootParams` 是界面的唯一真值来源，`shootDelta` 只认它；把解算值塞进
  `ShootParams` 会让「界面显示的值」和「引擎里的值」被两套精度（滑杆 step 0.1 vs `toFixed(4)`）
  来回截断。所以解算键走 `latitudeCurvePending`，提交时在 `pushShootCommit` 里 `mergeDelta`
  到一次 `setSessionParams`（**一次**提交，不是两次重建）。
- **撤销为什么不只靠 undo 栈**：`Snapshot` 里的 `shoot` 不含 knee，单靠 undo 会把 knee 留在
  解算值上；显式记 `latitudePrevShoot` + `latitudePrevCurve` 才能把 7 个键都恢复到测量前。
- **手滑改滑杆会清掉撤销点**（`setShootDraft` 里判 `key.indexOf('scene_latitude') === 0`），
  否则「撤销测量」会把用户后来手动调的宽容度也一起回滚。

## 没做 / 故意不做的

- 没加 knee 滑杆（设计已决定，`shootParams.ets:385` 的注释保持了原意）。
- 没改 `doc/`、`design/`。
- 没有在 `errorText.ets` 加 `spk_scene_latitude` 的专门文案：kernel 已 port，这条规则
  现在不该再触发；真触发说明 spv 没部署，那时 `资源部署失败` 的报错先到。
- 设备安装跳过（掉线）。
