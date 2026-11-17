# 87 · FR-20b · LibRaw 接入（RAW 直读）

> 时间：2026-11-06 · 范围：app 侧 C++（`app/entry/src/main/cpp/**`）+ 三条 ArkTS 接线
> （`services/imageService.ets`、`services/engineService.ets`、`model/types.ets`、`model/rawGuard.ets`）。
> 本文只负责**第三方库的入库与合规**；接口/接线细节见 `qa_tmp/report-libraw-impl.md`，
> 分流/文案/许可登记/性能/出包回读见 `qa_tmp/report-libraw-impl2.md`。
> 未动引擎（`engine-ohos/`）、未升版本号、未改 `module.json5`/`app.json5`/`EntryAbility`。
>
> 状态（v0.33.0）：库、封装、NAPI、host 单测、HAP 出包、应用内登记均已落地；
> **页面上还差两处一行改动**（`pages/S1Home.ets` 的 `decodeOne()` / `importExternal()`，
> 该文件不在本卡的允许改动清单内），补丁写在 `qa_tmp/report-libraw-impl2.md` §6。

---

## 0 一句话结论

App 侧直接解码 RAW（DNG/CR2/CR3/NEF/ARW/RAF/ORF/RW2/…）改用 **LibRaw 0.22.2**，
以 **LGPL-2.1** 授权、**独立动态库 `libraw.so`**、**源码逐字入库、零改动**的方式引入；
瘦身为「去掉 X3F 与集成层 + `-DNODEPS -DUSE_ZLIB`」，不用 OpenMP。
满足 LGPL-2.1 §6 的「可替换」义务（应用内登记见 §2.4），因此本项目 GPL-3.0 的对外许可不受影响。

---

## 1 版本与来源（逐字可复核）

| 项 | 值 |
|---|---|
| 版本 | **0.22.2**（`libraw/libraw_version.h:23-26`：`MAJOR=0 MINOR=22 PATCH=2 TAIL=Release`） |
| 版本串（运行时） | **`0.22.2-Release`**（`libraw_version()`；已从 HAP 内 `libraw.so` 用 `llvm-strings` 回读确认） |
| 上游发布 | https://www.libraw.org/download → `https://www.libraw.org/data/LibRaw-0.22.2.zip` |
| 归档 sha256 | `02275a04cf0d1477ab9fd7ee231ddea59e7b14497458da6e3ba957517d6655c7` |
| 上游 git commit | `b93f6e45c194f5df9b02a43b1af9a54b4f41f33f` |
| 上游 git tree | `0fd7d10c62714db90d9fa922230916a030c2d6d3` |
| 落盘位置 | `app/entry/src/main/cpp/third_party/libraw/` |
| 体积 | 101 个文件 / 2.1 MB（`src/*.cpp` 78 个，含 3 个 `*_ph.cpp`） |

**为什么钉死 0.22.2 而不是最新的 0.22.3**：引擎侧 `engine-ohos/upstream/engine/setup-libraw.sh`
已经把 0.22.2 的 zip sha256 / commit / tree 三个哈希钉死（`engine-ohos/upstream/engine/cmake/LibRaw.cmake:8-13`
甚至对非 0.22.2 直接 `FATAL_ERROR`）。App 与引擎跑同一个版本，同一张 DNG 在两条路上
出来的颜色/尺寸才能对照；两边版本漂开会让「引擎侧回归」这类问题无法复现。

### 1.1 保留了哪些上游文件

```
third_party/libraw/
├── COPYRIGHT            # 授权声明原文（LGPL-2.1 / CDDL-1.0 双许可）
├── LICENSE.LGPL         # LGPL-2.1 全文
├── LICENSE.CDDL         # CDDL-1.0 全文（未选用，但按上游要求一起保留）
├── Changelog.txt        # 版本变更（可追溯 0.22.2 的改动）
├── README.md            # 上游 README
├── libraw/              # 公开头（7 个，含 libraw.h / libraw_types.h / libraw_version.h）
├── internal/            # 内部头（11 个）
└── src/                 # 实现（78 个 .cpp + 子目录）
```

`COPYRIGHT`、`LICENSE.LGPL`、`LICENSE.CDDL` 一律**逐字**保留，未做任何修改、未加前缀、
未改换行符 —— 这是 LGPL §1（「keep intact all the notices」）与再分发的最低要求。

---

## 2 许可与合规（本节是这份文档的重点）

### 2.1 选了哪一半双许可，为什么

`COPYRIGHT:5-11` 给的是双许可：**LGPL-2.1** 或 **CDDL-1.0**，二选一。
本项目选 **LGPL-2.1**，理由：

1. **CDDL-1.0 与 GPL 互不兼容**（FSF 的判定，双向都不兼容）。本项目整体是 GPL-3.0，
   走 CDDL 分支会在分发时直接构成许可冲突，没有讨论空间。
2. LGPL-2.1 明确是「为被别的程序使用而设计」的许可（§6 就是为此写的），与本项目的
   使用方式天然吻合。
3. 与既有文档一致：`doc/05-开发文档/31-第三方许可清单.md:30` 早就登记了 LibRaw 行
   （「LGPL-2.1，v1 未启用；启用时必须动态链接 `libraw.so`、单独 .so、可替换、关于页登记」），
   `doc/01-可行性评估与风险.md:199` 也把这条列为启用前提。本次接入正是按那两行做的。

### 2.2 GPL-3.0 与 LGPL-2.1 的兼容性（一段话讲清）

我们**没有**修改 LibRaw 源码，也**没有**把 LibRaw 编进 `liblatent.so`：HAP 里是两个独立的
`.so`，`liblatent.so` 的 `DT_NEEDED` 里写着 `libraw.so`，运行时由动态链接器装载。这种「
用库」的关系由 **LGPL-2.1 §6** 管辖（而不是 §2 的「基于库的作品」），§6 允许发行方
**按自己的条件**分发使用该库的作品，只要做到四件事：①随附 LGPL-2.1 全文；
②保留版权与无担保声明；③告知使用者「本作品使用了 LibRaw，且适用 LGPL-2.1」；
④让使用者能够用自己修改过的 LibRaw 替换本库并重新运行。本项目的做法逐条对应：

| §6 要求 | 本项目的落地 | 复核方式 |
|---|---|---|
| ① 附许可全文 | `LICENSE.LGPL` 随源码入库；`关于` 页第三方许可清单登记 | 文件存在 |
| ② 保留声明 | 源码零改动，`COPYRIGHT` 原文在 | `COPYRIGHT` 逐字未改 |
| ③ 告知使用关系 | 本文 + `关于` 页 + 本文件第 2.3 节 | 文档 |
| ④ **可替换** | 独立 `libraw.so` + `DT_NEEDED` 动态依赖 + 未静态链接 + 未改源码 | `llvm-readelf -d` 见 §3.3 |

因此：**本项目整体仍可按 GPL-3.0 分发**，LibRaw 部分按 LGPL-2.1 分发，二者不冲突。
反过来说，一旦有人把 `add_library(raw SHARED)` 改成 `STATIC`、或把 `raw_source.cpp` 里
直接内联 LibRaw 源文件，**合规性立刻失效**（静态链会形成「基于库的作品」，就要按 §2(2)
放源码 + 允许重链接）。`app/entry/src/main/cpp/CMakeLists.txt:45-60` 与
`qa_tmp/report-libraw-impl.md §2` 都把这条写成了硬约束。

> 注：`doc/05-开发文档/31-第三方许可清单.md:30` 那一行**已同步**（v0.33.0 起写「已启用，
> 独立动态库 `libs/<abi>/libraw.so`」），同文件待办里「LibRaw 若在 M8 启用…」也已勾掉。
> 应用内登记见 §2.4。

### 2.3 用户怎么行使「替换库」的权利（可操作说明）

HAP 交付形态下用户拿不到可写的 `libs/`，所以严格意义的「换一个 .so 重跑」要在开发侧完成，
这一点在 `关于` 页与本文里都照实写，不粉饰：

- 开发/自建渠道：替换 `app/entry/src/main/cpp/third_party/libraw/`（或直接替换构建产物
  `libs/<abi>/libraw.so`）后重新打包，`liblatent.so` 无需重编（ABI 未变）；
- 源码可得：LibRaw 是公开源码，本项目所用版本与哈希见 §1，任何人可自行构建替换；
- 应用内：`关于` 页登记 LibRaw 0.22.2 / LGPL-2.1 与源码链接（见 §2.4）。

### 2.4 应用内的开源组件登记（LGPL-2.1 §6「知悉」义务）

LGPL-2.1 §6 要求使用者能**看出**「这个程序用了该库、并且是动态链接的」，所以登记不能只写
「包含 LibRaw」。落地位置是 `app/entry/src/main/ets/pages/AboutDetailPage.ets`（设置 →「关于」）
新增的「开源组件」卡，数组 `OPEN_SOURCE_LINES` 逐行一条：

| 行 | 内容 |
|---|---|
| 1 | `LibRaw 0.22.2 · LGPL-2.1 · github.com/LibRaw/LibRaw` |
| 2 | （缩进）`以独立动态库 libraw.so 分发（arm64-v8a），未静态链接、未修改源码；` |
| 3 | （缩进）`按 LGPL-2.1 §6，可用自建的 LibRaw 替换该 .so 后重新打包运行（源码随包提供）。` |
| 4 | `volk · MIT` / `stb_image_write / stb_truetype · MIT / Public Domain` / `Nimbus Sans / Nimbus Mono PS（URW base35）· AGPL-3.0` / `spektrafilm 数据 · CC BY-SA 4.0` / `libc++_shared.so · Apache-2.0 with LLVM exceptions` |
| 5 | `除 LibRaw 外，以上代码组件静态链入 liblatent.so，源码与补丁随包提供。` |

第 4 行是**顺带核对**的既有清单（`31-第三方许可清单.md` §1 逐条对照）：原来 `关于` 页只列了
GPL-3.0 主体、spektrafilm 数据、Nimbus 字体三条，缺 volk / stb / libc++_shared / LibRaw。

回读证据（HAP 内字节码，`llvm-strings` 取不到中文，用 UTF-8 直接搜）：

```
$ python -c "d=open('ets/modules.abc','rb').read(); print(d.count('开源组件'.encode()))"
1                          # 卡片标题在包内
$ … `LibRaw 0.22.2 · LGPL-2.1 · github.com/LibRaw/LibRaw` → 1
$ … `  以独立动态库 libraw.so 分发（arm64-v8a），未静态链接、未修改源码；` → 1
$ … `除 LibRaw 外，以上代码组件静态链入 liblatent.so，源码与补丁随包提供。` → 1
```

> 坑：`build-hap.sh --app`（增量 ArkTS）**曾静默复用旧页面字节码** —— 改了 `.ets` 之后
> HAP 里搜不到新串、`modules.abc` 大小不变。改动页面后必须 `--clean` 重打一次，再用上面的
> 字节码回读确认，不能只看「构建成功」。

---

## 3 瘦身与构建宏（为什么是这几个）

### 3.1 宏

| 宏 | 为什么必须有 |
|---|---|
| `NODEPS` | HarmonyOS NDK sysroot 里**没有** `jpeglib.h` / `lcms2.h` / `jasper`。LibRaw 的 `USE_JPEG`/`USE_LCMS`/`USE_JASPER` 只要被定义就会 `#include` 这些头并链接对应库，NDK 上直接编译不过。 |
| `USE_ZLIB` | NDK **有** `zlib.h` 与 `libz.so`（`sysroot/usr/lib/<abi>/libz.so`）。DNG 的 deflate 压缩帧要靠它，关掉会少解一类文件。 |
| `LIBRAW_NODLL` | 只在 Windows 上有意义（禁 `__declspec(dllexport)`），但保持与引擎侧一致，避免两套编译配置分叉。 |
| `_GNU_SOURCE` | **踩过坑**：`src/decoders/decoders_dcraw.cpp:780,794` 用到 `M_PI` / `M_SQRT1_2`，`-std=c++11`（strict ANSI）下不声明，编译直接报 `'M_PI' was not declared in this scope`。加这个宏即可，无需改源码。 |
| ~~`LIBRAW_USE_OPENMP`~~ | **绝对不加**。OpenMP 只由这一个宏开启，NDK 里没有 `libomp`，一开就链接失败。LibRaw 用它并行的只有 debayer 循环，收益远小于两套 ABI 的构建风险。CMake 里也没有任何 `-fopenmp`。 |
| ~~`LIBRAW_NOTHREADS`~~ | 第一版不加：`std::thread` 在 OHOS 正常，去掉线程池只会更慢。留作调试手段（怀疑线程问题时再开）。 |

### 3.2 源码瘦身（删了什么、为什么安全）

| 目录/文件 | 行数量级 | 删除理由 |
|---|---|---|
| `src/x3f/`（4 个 .cpp） | ~2.9 k | Foveon X3F（适马 DP/SD 系列）。`-DNODEPS` 下本来也解不了（依赖 x3f 工具链），且没有样张可验。删掉省 6% 编译时间。 |
| `src/integration/`（2 个 .cpp） | ~0.9 k | DNG SDK / RawSpeed 集成胶水，未启用任何集成时是空壳。 |
| `src/*_ph.cpp`（3 个） | 极少 | 「占位实现」（`empty_ph.cpp` 等）与真实现**同名同类**，同时编进来会 `multiple definition`。CMake 用正则剔除：`if(_src MATCHES "_ph\\.cpp$")`。 |

**没有改一行源码**：所有裁剪都在 CMake 的源文件列表层面完成，`third_party/libraw/` 里
除删掉 `src/Makefile`（上游的 GNU make 脚本，与 CMake 无关）外与 0.22.2 原包逐字一致。

### 3.3 动态链接方式的实证（HAP 内回读）

```
$ unzip -l LATENT-v0.33.0-arm64-sign.hap | grep libs/
   libs/arm64-v8a/libc++_shared.so
   libs/arm64-v8a/liblatent.so      1,392,728 B
   libs/arm64-v8a/libraw.so         1,943,400 B     ← 独立 .so

$ llvm-readelf -d libs/arm64-v8a/liblatent.so | grep NEEDED
   NEEDED  libraw.so                                  ← 动态依赖，不是静态链入
   NEEDED  libace_napi.z.so / libhilog_ndk.z.so / libz.so / libc++_shared.so / libc.so

$ llvm-readelf -d libs/arm64-v8a/libraw.so
   SONAME  libraw.so
   NEEDED  libz.so / libc++_shared.so / libc.so       ← 没有 libomp、没有 libm
```

`libraw.so` 导出 611 个动态符号；`liblatent.so` 里是**未定义**的 LibRaw 符号
（`_ZN6LibRaw13dcraw_processEv`、`_ZN6LibRaw10open_bayerEPKhjtttttthhjjj` 等），
由加载期解析 —— 这就是「可替换」的技术形态。

---

## 4 已知限制（照实写）

1. **Adobe 有损 DNG（compression=34892）解不了**：那是内嵌 JPEG，`NODEPS` 下没有 JPEG 解码器。
   `raw_source.cpp` 在 `probe` 阶段就查 `unpacker_data.tiff_compress == 34892` 并明确拒绝，
   文案让用户「转存为无损 DNG 或导出 TIFF」。iPhone ProRAW 属此类。
   > 0.48.3 起这条提示**前置到 probe 阶段**（`services/imageService.ets#prepareRaw`），
   > 文案表见 `139-v0.48.3-小修批次.md` §3.1。
2. **Nikon HE / HE\*（`nikon_he_load_raw`）**：0.22.2 走 `supported_compression()` 判定，
   命中就直接失败并给明原因（不会返回一张花图）。
3. **X-Trans（RAF）**：源码里 x3f 被删，但 X-Trans 的 CFA 在 `src/decoders/` 里，**仍然支持**；
   `cfa=-1` 表示「不是 2×2 Bayer」，去马赛克由 LibRaw 内部完成，我们只报事实。
4. **45 MP 全解的峰值内存**：`half_size` 的触发条件是 `raw_pixels > 2 × max_pixels`
   （24 MP 预算 → 48 MP 阈值），所以 45 MP 机身（8256×5504）**不触发**半尺寸。宿主实测
   峰值 RSS 1.31 GB（见 §4.7）—— 手机侧 45 MP 全解有 OOM 风险，目前的做法是**不拦**
   （用户会先看到「超 24 MP 已缩图」那类提示的下游行为），若真机上出现 OOM，把阈值改成
   `raw_pixels > max_pixels`（一处常量，`raw_source.cpp` 的 `half_size_for`），代价是 24 MP→
   36 MP 这一段也开始降半尺寸。
5. **不参与色彩管理**：`output_color=1`（sRGB 基色）+ `gamm=(1,1)`（恒等），交给引擎自己的
   `colourConvert.h`（`Gamut::Linear` = 单位阵）。因此同一张照片的 RAW 与 JPEG 在应用里
   显色一致；代价是不能直接用 LibRaw 的 ProPhoto/ICC 输出（那是桌面端的 `output_color=4` 路线）。
6. **导入分流要页面配合一行**：`services/imageService.ets` 侧已经按后缀分流
   （`prepareImported()` → `isLibRawName()` → `prepareRaw()`，且 `prepareTiff()` 在
   「后缀是 .tif 但内容是 RAW」时回退到 LibRaw），但 `pages/S1Home.ets` 的 `decodeOne()`
   只把 `.tif` 送进 native 分支、`importExternal()` 直接 `prepareImage(buffer)`，
   **这两处不在本卡的允许改动清单内**，补丁写在 `qa_tmp/report-libraw-impl2.md` §6。
   在补丁落下之前：多选/相册里选 `.dng` 仍会在 Image Kit 处失败。

### 4.7 宿主实测：耗时 / 峰值 RSS / 半尺寸触发

方法：`app/entry/src/main/cpp/tests/raw_perf.cpp`（`tests/raw_perf.sh` 一键跑），量的是同一份
`latent_raw::decode()` / `decode_bayer()`，**每档单独起进程**（峰值 RSS 是进程高水位，
同进程连跑会把小档位的峰值吞掉）。宿主 = MINGW64_NT-10.0-26200 x86_64 / g++ 16.1.0 / `-O2`。

| 档位 | 输入 | 输出 | 半尺寸 | unpack | dcraw_process | 转 float | 合计 | 峰值 RSS |
|---|---|---|---|---|---|---|---|---|
| 真样张 | DNG 3516×2328（Canon EOS 350D） | 3474×2314 | 否 | 104 ms | 586 ms | 56 ms | **769 ms** | **222 MB** |
| 12 MP | 合成 CFA 4000×3000 | 4000×3000 | 否 | 4 ms | 672 ms | 79 ms | **792 ms** | **350 MB** |
| 24 MP | 合成 CFA 6000×4000 | 6000×4000 | 否 | 7 ms | 1329 ms | 140 ms | **1540 ms** | **693 MB** |
| 45 MP | 合成 CFA 8256×5504 | 8256×5504 | 否（45.4 M < 48 M） | 12 ms | 2597 ms | 278 ms | **2994 ms** | **1306 MB** |
| 45 MP | 同上，预算降到 12 MP | 4128×2752 | **是**（2× 缩放） | 13 ms | 370 ms | 67 ms | **477 ms** | **461 MB** |

读法：

- 耗时几乎全在 `dcraw_process`（去马赛克 + 白平衡），随像素线性增长（每 MP ≈ 57 ms）；
- 内存 ≈ `raw 缓冲 2 B/px + LibRaw 图像 8 B/px（4 通道×16bit）+ 我们的 float 12 B/px`，
  半尺寸把后两项按 4 倍缩掉，所以 45 MP 那一行从 1.31 GB 掉到 461 MB；
- 真机（arm64、Cortex-A7xx）按经验是宿主的 2–3 倍耗时、内存同量级：24 MP ≈ 3–5 s / 0.7 GB
  （**推算**，未上机）。

可复跑：`bash app/entry/src/main/cpp/tests/raw_perf.sh --log /tmp/raw_perf.log`
（前置 `bash app/entry/src/main/cpp/tests/run.sh` 一次，编译产物 `libraw_host.a` 会命中缓存）。

---

## 5 升级 LibRaw 的手册（下一个人照做）

1. 换 `third_party/libraw/` 整目录（保留 `COPYRIGHT`/`LICENSE.LGPL`/`LICENSE.CDDL`/`Changelog.txt`）；
2. 确认新版本删了哪些 `src/` 子目录（编译列表是 `GLOB_RECURSE`，删目录不用改 CMake；
   但 `x3f/`、`integration/` 要重新排除，`*_ph.cpp` 的剔除规则要重新核对）；
3. `bash app/entry/src/main/cpp/tests/run.sh --force` 跑宿主单测（真实 DNG 的尺寸/位深/CFA 断言会挡回归）；
4. `bash engine-ohos/scripts/build-hap.sh --app` 两套 ABI 各打一次，用 §3.3 的命令回读版本串；
5. 同步更新本文 §1 的哈希与本文 §4 的限制清单。

---

## 6 相关文件

- 封装层：`app/entry/src/main/cpp/raw_source.h` / `raw_source.cpp`
- 构建：`app/entry/src/main/cpp/CMakeLists.txt`（LibRaw 段在 `add_library(latent …)` 之前）
- 宿主单测：`app/entry/src/main/cpp/tests/raw_source_test.cpp` + `tests/run.sh`（73 项）
- 宿主性能：`app/entry/src/main/cpp/tests/raw_perf.cpp` + `tests/raw_perf.sh`（每档一个进程，量峰值 RSS）
- NAPI：`app/entry/src/main/cpp/napi_init.cpp`（`ProbeRaw` / `PrepareRaw`）、
  `app/entry/src/main/cpp/types/liblatent/index.d.ts`
- ArkTS：`services/engineService.ets`、`services/imageService.ets`（`prepareRaw` / `prepareImported` /
  四类文案常量 `RAW_NOT_RAW` / `RAW_LOSSY_DNG` / `RAW_DECODE_FAILED` / `rawHalfSizeNote`）、
  `model/types.ets`、`model/rawGuard.ets`
- 应用内登记：`pages/AboutDetailPage.ets` 的 `OPEN_SOURCE_LINES`（§2.4）；清单口径
  `doc/05-开发文档/31-第三方许可清单.md`
- 实施报告：`qa_tmp/report-libraw-impl.md`（步骤 1–4）、`qa_tmp/report-libraw-impl2.md`（步骤 5–8）
