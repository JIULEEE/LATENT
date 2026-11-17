# FR-20b · LibRaw 接入（步骤 5–8）实施报告

> 交接对象：下一位代理 / 审核者。上一位代理的步骤 1–4 见 `qa_tmp/report-libraw-impl.md`，
> 方案见 `qa_tmp/report-libraw-plan.md`，合规长文见 `doc/05-开发文档/87-FR20b-LibRaw接入.md`。
> 本报告只写**这一轮新做的**：导入分流、失败语义、许可登记、性能实测、出包回读。
> 版本仍 **0.33.0**；`pages/S1Home.ets`（另一个子代理在改多选/设置清理）、
> `S2Editor/S7Market/S6Settings/EditorGuidePage/SampleMatrixPage`、`app.json5`、`module.json5`、
> `EntryAbility` **一律没动**。真机离线，所以「设备上的行为」全部标了「未上机/推算」。

---

## 1 分流接线

### 1.1 结论先说

`services/imageService.ets` 这一层的分流**已经通了**，页面层还差两处一行改动（§6）。
现状矩阵：

| 入口 | 现在的路径 | RAW 能不能进 LibRaw |
|---|---|---|
| 相册/文件多选（`S1Home` :465-497） | `isSupportedImageUri` → `stageIncoming` → `decodeOne(path)` | **要一行**：`decodeOne` 只把 `.tif` 送 native |
| 「打开文件」单张（`pickRawDocument` :572 → `decodeOne`） | 同上 | 同上 |
| 分享 /「打开方式」（`importExternal` :726-748） | `localizeIncoming` → `readPhoto` → `prepareImage(buffer)` | **要改**：拿不到路径也走 Image Kit |
| 重开项目（`S2Editor.ets:660`） | `prepareTiff(context, source.tif)` | **已通**：`prepareTiff` 失败后按内容回退 `prepareRaw` |
| 引擎/host 直调 | `prepareRaw()` / `prepareImported()` | 已通（步骤 1–4） |

### 1.2 这一轮在 `services/imageService.ets` 落地的四件事

1. **`IMAGE_EXTS` 补齐 RAW 家族**（原来只有 `.dng`）：

```ts
const IMAGE_EXTS: string[] = [
  '.jpg', '.jpeg', '.png', '.heic', '.heif', '.webp',
  '.dng', '.cr2', '.cr3', '.nef', '.arw', '.srf', '.sr2',
  '.orf', '.raf', '.rw2', '.pef', '.srw',
  '.tif', '.tiff'
];
```

为什么这是硬伤：`S1Home` 多选循环在 `decodeOne` **之前**就调 `isSupportedImageUri(path)`，
它只查这张表。表里没有 `.cr2`，于是 `CR2/NEF/ARW/RAF` 在用户的机器上直接计成
「不是支持的图片格式」（`notImage += 1`），连 native 都到不了。这个函数在允许改动的文件里，
所以直接修了；与 `model/rawGuard.ets:62` 的 `LIBRAW_EXTENSIONS` 现在同集（漏一个就会出现
「相册能选、导入说不支持」）。`.tif/.tiff` 保留，交给 `prepareTiff` 再按内容分流。

2. **`prepareTiff` 拆成 `prepareTiffOnly` + 带 RAW 回退的 wrapper**：

```ts
export async function prepareTiff(context, tiffPath, logPath, gamut = 'srgb',
  maxPixels = openPixelBudget()): Promise<PreparedImage> {
  try {
    return await prepareTiffOnly(context, tiffPath, logPath, gamut, maxPixels);
  } catch (err) {
    const reason = err instanceof Error ? err.message : 'TIFF 读取失败';
    let rawUsable = false;
    try { const raw = await probeRawFile(tiffPath); rawUsable = raw.ok === true; }
    catch (probeErr) { rawUsable = false; }
    if (!rawUsable) throw new Error(reason);
    logImport(`tiff fallback -> raw path=${tiffPath} reason=${reason}`);
    return prepareRaw(context, tiffPath, logPath, maxPixels);
  }
}
```

为什么必须这么做（这轮最大的一个发现）：`services/projectStore.ets:151` 把导入的源统一存成
`<project>/source.tif`，`pages/S2Editor.ets:658-660` 在 `sourceBits >= 16` 时**无条件**
`prepareTiff(source.tif)`。RAW 项目的这份文件其实是 DNG/CR2 字节 —— 后缀骗人，内容不骗人。
两处都在禁改清单里，所以把「按内容再问一次」放进允许改的 `imageService`：TIFF 失败路径多一次
`libraw_open_file`（宿主毫秒级），正常 16bit TIFF 一步都不多走。
**副产品**：因为 `S1Home` 的 TIFF 分支用的是 `stageTiff`（强改 `.tif` 后缀），RAW 走进去也
照样落到 `prepareRaw`，所以 §6 的 H1 补丁只需要改一个 `if` 条件。

3. **`PreparedImage.scaledNote?: string`**：native 的 `halfSize`（LibRaw 隔行取样，scale=2）
   与后级 `box_downscale` 的 `scaled` 是两件事，提示文案必须分开说。见 §2。

4. **`prepareRaw` 的失败/提示语义**重写（四类文案 + `[IMPORT]` 日志），见 §2。

### 1.3 `prepareImported` 的正名

步骤 1–4 已经写了「按后缀分流」的口：

```ts
export async function prepareImported(context, filePath, logPath, gamut = 'srgb',
  maxPixels = openPixelBudget()): Promise<PreparedImage> {
  if (isLibRawName(filePath)) return prepareRaw(context, filePath, logPath, maxPixels);
  return prepareTiff(context, filePath, logPath, gamut, maxPixels);
}
```

它现在**没有页面调用者**：`S1Home` 的三个入口都是「先 `stageTiff` 再 `prepareTiff`」或
「`prepareImage(buffer)`」。这一轮没删它，因为 §6 的 H1 补丁如果改用「`stageIncoming` +
`prepareImported`」这个更干净的变体，它就是入口；用当前的最小补丁则它保持未被调用（死代码
但有单行注释说明用途）。**下一个人如果决定改 `S1Home` 的更多行，优先用它。**

---

## 2 失败语义（四类文案 + `[IMPORT]` 日志）

### 2.1 四类，各一句最终文案

| # | 类 | `kind=` | 触发条件（判据是 native 原文） | toast 文案（`imageService.ets` 常量） |
|---|---|---|---|---|
| 1 | 不是 RAW | `not-raw` | reason 含 `Unsupported file format or not RAW file` / `not raw file` | `RAW_NOT_RAW`：**「这不是相机原始文件（RAW）· 换一份 DNG / CR2 / CR3 / NEF / ARW / ORF / RAF / RW2 再试」** |
| 2 | 有损 DNG | `lossy-dng` | `probe.lossyDng === true`（`tiff_compress == 34892`），或 reason 含 `34892`/`lossy dng` | `RAW_LOSSY_DNG`：**「这张 DNG 是有损压缩（iPhone ProRAW 这类）· 本版解不了，请转成无损 DNG 或导出 TIFF 再导入」** |
| 3 | 解码失败 | `decode` | 其余一切（`-100009` I/O、`-6` internal errors、异常…） | `RAW_DECODE_FAILED`：**「这个 RAW 解不开 · 文件可能不完整，请从相机或存储卡重新拷一份」** |
| 4 | 尺寸荒谬 | `bogus` | 先按 3 归类，再 `probeRawFile` 成功且 `probeVerdict()` 判 bogus | 沿用 `rawGuard`：**「这个 RAW 只解出 W×H，不是有效画面」** / **「这个 RAW 的尺寸比例不正常（W×H）」** |
| 附 | 超预算已缩图 | 不是错误 | `report.halfSize === 1`（`raw_pixels > 2 × maxPixels`） | `rawHalfSizeNote()`：**「这个 RAW 超过 48 MP，已按半尺寸解码 · 成品长边只有原图一半」**（24 MP 预算） |

第 4 类为什么不是第五类错误：`rawGuard` 的最小边过滤只在**失败路径**上用（正常解码的尺寸是
LibRaw 从文件结构读的，比猜的准，没理由再拿阈值挡一次）；但一个 100×80 的东西声称自己是 RAW，
用户需要的是「这不是有效画面」而不是 LibRaw 的英文。

### 2.2 `[IMPORT]` 日志样例（真实）

native 侧是真实跑出来的（`raw_source` + 真样张/坏样本）；ArkTS 侧不可在宿主运行，所以用
**脚本从 `imageService.ets` 里机械抽出**三个常量 + `classifyRawFailure()` 原文（未改写一个字）
在 node 里跑同一批 reason：

```
$ node --experimental-strip-types engine-ohos/build-verify/rawclass/classify.ts
[IMPORT] raw fail kind=not-raw path=…/cache/x.raw reason=libraw: Unsupported file format or not RAW file (-2)
  toast> 这不是相机原始文件（RAW）· 换一份 DNG / CR2 / CR3 / NEF / ARW / ORF / RAF / RW2 再试
[IMPORT] raw fail kind=decode path=…/cache/x.raw reason=libraw: Input/output error (-100009)
  toast> 这个 RAW 解不开 · 文件可能不完整，请从相机或存储卡重新拷一份
[IMPORT] raw fail kind=decode path=…/cache/x.raw reason=libraw: unpack/postprocess reported internal errors (file is probably truncated)
  toast> 这个 RAW 解不开 · 文件可能不完整，请从相机或存储卡重新拷一份
[IMPORT] raw fail kind=lossy-dng path=…/cache/x.raw reason=compression 34892 (lossy DNG / JPEG): …
  toast> 这张 DNG 是有损压缩（iPhone ProRAW 这类）· 本版解不了，请转成无损 DNG 或导出 TIFF 再导入
hint(24MP)> 这个 RAW 超过 48 MP，已按半尺寸解码 · 成品长边只有原图一半
hint(12MP)> 这个 RAW 超过 24 MP，已按半尺寸解码 · 成品长边只有原图一半
```

那两个 reason 的来源是**真的解出来的**（不是编的字符串）：

```
$ /tmp/raw_fail_probe.exe fixtures/CanonRaw.cr2 fixtures/FujiFilm.raf fixtures/sample-raw.dng
[probe]  CanonRaw.cr2   -> ok=0 reason=libraw: Unsupported file format or not RAW file (-2)      → kind=not-raw
[probe]  FujiFilm.raf   -> ok=1 raw=4352x1444 make=Fujifilm model=S5Pro    （头能读！）
[decode] FujiFilm.raf   -> ok=0 reason=libraw: Input/output error (-100009) → kind=decode
[decode] sample-raw.dng -> ok=1
```

`FujiFilm.raf` 这一条正好说明为什么要**两段判定**：`probe` 成功不代表能解（截断文件头完整），
`decode` 失败才是真相 —— 于是 `prepareRaw` 里 probe 与 decode 各自走一遍 `rawFailureMessage`，
`kind` 会落 `decode`，文案是「文件可能不完整」，与事实相符。

成功路径的日志（同一行序列，供 `hdc hilog | grep IMPORT` 对照）：

```
[IMPORT] RAW Canon EOS 350D DIGITAL 3516x2328 12bit RGGB -> 3474x2314 half=0
[IMPORT] raw half-size raw=8256x5504 budget=12000000 out=4128x2752          （仅触发半尺寸时）
[IMPORT] tiff fallback -> raw path=…/source.tif reason=…                     （重开 RAW 项目时）
```

### 2.3 一处语义变更（审核请注意）

`rawFailureMessage()` 以前在「probe 成功但 verdict=bogus」时替换文案、否则**原样返回英文
reason**（英文会直接进 toast）。现在**一律落到上面四类中文文案**，英文只进 `[IMPORT]` 日志
（`reason=`）。这与 `doc/05-开发文档/11-真机测试清单.md:638` 第 29 条「导入失败文案要具体」一致，
但确实是行为变更：以前用户会看到 `libraw: Input/output error (-100009)`，现在看到
「这个 RAW 解不开 · 文件可能不完整…」。

---

## 3 许可登记（LGPL-2.1 §6）

### 3.1 应用内：`pages/AboutDetailPage.ets` 新增「开源组件」卡

设置 →「关于」页（`S6Settings` 的一级「关于」行推的就是这一页）在「许可与致谢」卡之后新增
`this.section('开源组件')` + `ForEach(OPEN_SOURCE_LINES, …)`，9 行：

```
LibRaw 0.22.2 · LGPL-2.1 · github.com/LibRaw/LibRaw
  以独立动态库 `libraw.so` 分发（arm64-v8a），未静态链接、未修改源码；
  按 LGPL-2.1 §6，可用自建的 LibRaw 替换该 .so 后重新打包运行（源码随包提供）。
volk · MIT · github.com/zeux/volk
stb_image_write / stb_truetype · MIT / Public Domain · github.com/nothings/stb
Nimbus Sans / Nimbus Mono PS（URW base35）· AGPL-3.0 · urw-base35-fonts
spektrafilm 胶片/相纸数据 · CC BY-SA 4.0 · github.com/andreavolpato/spektrafilm
libc++_shared.so · Apache-2.0 with LLVM exceptions · HarmonyOS NDK
除 LibRaw 外，以上代码组件静态链入 `liblatent.so`，源码与补丁随包提供。
```

排布细节：缩进两行（第 2/3 行）用 `DARK.textTertiary`、其余 `textSecondary`，字号 `TYPE.microSize`，
与上一张卡的 `LICENSE_LINES` 同规格。**LibRaw 单独占三行**是刻意的：只写「包含 LibRaw」
不能满足 §6 的「知悉是动态链接、且我能替换」。

**为什么改在这里而不是 `pages/AboutPage.ets`**：任务文字说「关于 › 文档与许可」页，但那份允许
改动清单里只有 `AboutDetailPage.ets`，而 `AboutPage.ets`（标题正是「文档与许可」）不在清单里。
用户从设置点进「关于」第一眼看到的是 `AboutDetailPage`（含免责与许可卡），所以先落这里；
`AboutPage` 的同步补丁写在 §6 H5（一行 `LICENSE_LINES` 追加 + 一段 `ForEach`）。

### 3.2 回读证据（离线条件下的「截图」）

`modules.abc` 是 UTF-8 存字符串（`llvm-strings` 只能捞 ASCII，中文要按字节搜）：

```
$ unzip -o LATENT-v0.33.0-arm64-unsigned.hap 'ets/*' 'libs/arm64-v8a/*'
$ python - <<'PY'
d=open('ets/modules.abc','rb').read()
for s in ['开源组件','LibRaw 0.22.2 · LGPL-2.1 · github.com/LibRaw/LibRaw',
          '  以独立动态库 `libraw.so` 分发（arm64-v8a），未静态链接、未修改源码；',
          '  按 LGPL-2.1 §6，可用自建的 LibRaw 替换该 .so 后重新打包运行（源码随包提供）。',
          '除 LibRaw 外，以上代码组件静态链入 `liblatent.so`，源码与补丁随包提供。']:
    print(d.count(s.encode('utf-8')), s[:40])
PY
1 开源组件
1 LibRaw 0.22.2 · LGPL-2.1 · github.com/LibRaw/LibRaw
1   以独立动态库 `libraw.so` 分发（arm64-v8a），未静态链接、未修改源码；
1   按 LGPL-2.1 §6，可用自建的 LibRaw 替换该 .so 后重新打包运行（源码随包提供）。
1 除 LibRaw 外，以上代码组件静态链入 `liblatent.so`，源码与补丁随包提供。
```

（volk / stb / urw-base35 / libc++_shared / spektrafilm 五行同样逐条回读到 1，未贴全。）

> **踩坑记录（很重要）**：第一次 `build-hap.sh --app --rebuild-engine` 之后，HAP 里
> **搜不到「开源组件」**，而 `imageService` 的新串（`raw half-size raw=`）却在 —— 说明增量
> ArkTS 编译静默复用了 `AboutDetailPage.ets` 的旧字节码（`modules.abc` 1,625,292 B 未变）。
> `--clean` 重打后变成 1,628,348 B，全部串命中。**结论：改 `.ets` 页面后必须 `--clean`，
> 且必须做字节码回读，"构建成功" 不算证据。** 这条也写进了 doc/87 §2.4。

### 3.3 文档侧

- `doc/05-开发文档/87-FR20b-LibRaw接入.md`
  - §2.2 那条「doc/31 还写着未启用、需要单独一次编辑」的旧注 → 改成「已同步」；
  - 新增 **§2.4 应用内的开源组件登记**（表格 + 回读命令 + 增量编译的坑）；
  - §4 限制 4 的「真机上需要实测」→ 换成宿主实测数字与 45 MP OOM 的处置建议；
  - §4 限制清单新增第 6 条「导入分流要页面配合一行」；新增 **§4.7 宿主实测（耗时/峰值 RSS/半尺寸触发）**；
  - §6 相关文件补 `raw_perf.*`、`AboutDetailPage.ets`、`31-第三方许可清单.md`、本报告。
- `doc/05-开发文档/31-第三方许可清单.md`
  - §1 LibRaw 行：`v1 未启用` → **已启用**，写明「独立动态库 `libs/<abi>/libraw.so`（1.94 MB）、
    `liblatent.so` 的 `DT_NEEDED` 指向它、源码逐字未改」；
  - §1 新增 **zlib（系统 `libz.so`，不随包）** —— 之前漏了，而两个 .so 都 `NEEDED` 它；
  - §5 待办：「LibRaw 若在 M8 启用…」→ `[x]`，并新增一条 `[ ] pages/AboutPage.ets 未同步
    「开源组件」（不在允许改动清单），补丁见 report-libraw-impl2.md §6`。

### 3.4 既有清单核对结果（顺带做的）

| 组件 | 表里原来 | 关于页原来 | 现在 |
|---|---|---|---|
| LibRaw 0.22.2 (LGPL-2.1) | 有（但写「未启用」） | 无 | 两处都更新 |
| volk (MIT) | 有 | **无** | 已补 |
| stb_image / stb_image_write / stb_truetype (MIT/PD) | 有 | **无** | 已补（`stb_image_write / stb_truetype`） |
| Nimbus Sans / Nimbus Mono PS (AGPL-3.0) | 有 | 有 | 保留 |
| spektrafilm 数据 (CC BY-SA 4.0) | 有 | 有 | 保留 |
| libc++_shared (Apache-2.0 w/ LLVM exceptions) | 有 | **无** | 已补 |
| zlib | **表里也没有** | 无 | 表已补；关于页归入「系统库、不随包」，未单列 |
| Vulkan-Headers / metal-cpp | 有（不随包/不编译） | — | 不动 |

---

## 4 性能与内存（宿主实测）

### 4.1 方法

- 程序：`app/entry/src/main/cpp/tests/raw_perf.cpp`（新建），一键脚本 `tests/raw_perf.sh`（新建）。
- 量的是**和真机同一份代码**：`latent_raw::decode()`（走文件）与 `latent_raw::decode_bayer()`
  （走合成 CFA，避开"没有样张"的问题，但走完全相同的 `dcraw_process` + float 转换）。
- **每个档位单独起一个进程**：峰值 RSS 是进程生命周期高水位，同进程连跑 45 MP 再跑 12 MP，
  12 MP 的峰值会被前一次吞掉。
- RSS 采集：Windows `<psapi.h>` `GetProcessMemoryInfo().PeakWorkingSetSize`；
  非 Windows 走 `getrusage(RUSAGE_SELF).ru_maxrss`。
- 预算固定 24 MP（= `imageService.openPixelBudget()` 默认）；`mp45half` 一档故意降到 12 MP
  来量「半尺寸到底省多少」。
- 宿主：MINGW64_NT-10.0-26200 x86_64，g++ 16.1.0 `-O2`，x86_64 桌面 CPU（**不是** arm64 手机）。

### 4.2 结果

| 档位 | 输入 | 输出 | 半尺寸 | unpack | dcraw_process | 转 float | wall | 峰值 RSS |
|---|---|---|---|---|---|---|---|---|
| 真样张 8 MP | DNG 3516×2328（Canon EOS 350D，12bit RGGB，white=4095 black=257） | 3474×2314 | 否 | 104–110 ms | 569–586 ms | 46–56 ms | **745–769 ms** | **221.6 MB** |
| 12 MP | 合成 CFA 4000×3000 | 4000×3000 | 否 | 4–5 ms | 672–721 ms | 71–79 ms | **792–827 ms** | **349.7 MB** |
| 24 MP | 合成 CFA 6000×4000 | 6000×4000 | 否 | 7 ms | 1329–1351 ms | 140–155 ms | **1540–1575 ms** | **693.0 MB** |
| 45 MP | 合成 CFA 8256×5504（45,441,024 px） | 8256×5504 | 否（45.4 M < 48 M） | 12–13 ms | 2597–2601 ms | 274–278 ms | **2994–3000 ms** | **1306.4 MB** |
| 45 MP（预算 12 MP） | 同上 | 4128×2752 | **是**（scale=2） | 12.6 ms | 370 ms | 67 ms | **477 ms** | **461.1 MB** |

（两轮实测，区间来自 2026-11-06 10:01 与 10:02 两次运行；`probe` 本身 1.0–1.1 ms。）

### 4.3 结论与推算

1. **耗时几乎全在 `dcraw_process`**（去马赛克 + 相机白平衡），≈ **57 ms/MP**；unpack 只占 2–4%。
2. **内存模型**：`raw 2 B/px`（LibRaw 解包缓冲）+ `LibRaw 图像 8 B/px`（4 通道 ×16bit）+
   `我们的 float 12 B/px`（3 通道）。24 MP ≈ 528 MB 理论、693 MB 实测（含分配器碎片与线程栈）。
3. **半尺寸的收益是 6.3× 时间 / 2.8× 内存**（45 MP：3000 ms/1306 MB → 477 ms/461 MB）。
   代价是成品长边只有一半，所以只在 `raw_pixels > 2 × max_pixels`（>48 MP）时自动降。
4. **45 MP 全解在手机上大概率 OOM**（1.3 GB 单进程），但按 24 MP 预算它**不触发**半尺寸
   —— 这是已知风险，处置写在 doc/87 §4 限制 4（要么不拦、要么把阈值改成 `raw_pixels > max_pixels`）。
5. **真机推算**（未上机，按 arm64 Cortex-A7xx 经验 2–3× 宿主）：12 MP ≈ 1.8–2.5 s / 350 MB；
   24 MP ≈ 3.5–4.7 s / 700 MB；45 MP 全解 ≈ 7–9 s / 1.3 GB（不建议）。
6. 冷启动第一条导入会额外带上 `libraw.so` 的加载与初始化（约 30–60 ms，宿主 `probe` 1 ms 之外
   没有额外可测量项）。

复跑：

```bash
bash app/entry/src/main/cpp/tests/run.sh            # 一次，产出 libraw_host.a（命中缓存）
bash app/entry/src/main/cpp/tests/raw_perf.sh --log /tmp/raw_perf.log
```

---

## 5 构建回读（HAP）

### 5.1 出包

```bash
bash engine-ohos/scripts/build-hap.sh --app --rebuild-engine   # 第一次（引擎重编）
bash engine-ohos/scripts/build-hap.sh --app --clean            # 第二次（见 §3.2 的增量坑）
```

产物（第二次为准）：

```
dist/LATENT-v0.33.0-arm64-unsigned.hap   26,920,613 B   sha256 cd69703f…
dist/LATENT-v0.33.0-arm64-sign.hap       27,032,863 B   sha256 d5abab9e…
HAP 内 .spv: 44（期望 44）
签名 verify-app: Verify success
```

### 5.2 `libraw.so` 与依赖

```
$ unzip -l …-unsigned.hap | grep libs/arm64-v8a/
   libs/arm64-v8a/libc++_shared.so   1,262,504
   libs/arm64-v8a/liblatent.so       1,392,728
   libs/arm64-v8a/libraw.so          1,943,400     ← 1.94 MB，与步骤 1–4 一致

$ llvm-strings libs/arm64-v8a/libraw.so | grep -x '0.22.2-Release'
0.22.2-Release

$ llvm-readelf -d libs/arm64-v8a/liblatent.so | grep NEEDED
   NEEDED  libraw.so        ← 动态依赖成立
   NEEDED  libace_napi.z.so / libhilog_ndk.z.so / libz.so / libc++_shared.so / libc.so

$ llvm-readelf -d libs/arm64-v8a/libraw.so
   SONAME  libraw.so
   NEEDED  libz.so / libc++_shared.so / libc.so      ← 无 libomp / 无 libm
```

### 5.3 资源数与 `.spv`（LibRaw 不该影响，仍逐一核对）

```
$ unzip -l HAP | awk '$4 ~ /^resources\/rawfile\//'          # 全部 rawfile
   files=136      ← 132（spk/）+ 4（sample/ 三件 + sample_matrix.jpg）
$ … /^resources\/rawfile\/spk\//                            → 132 = EXPECTED_RAW(88+44) ✓
$ … '\.spv$'                                               → 44 ✓
$ … 'profiles/.*\.json$'                                    → 34 ✓（期望 34）
```

`EXPECTED_FILES / RES_BASE` 的断言在 `build-hap.sh` 里是 `die` 级（`raw_count == EXPECTED_RAW`），
构建能过就说明 132 成立；上面的 unzip 是**独立复核**，不是引用脚本自己的输出。

### 5.4 门禁（全绿）

| 门禁 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | 全部通过（`30 passed 0 failed` / `21 passed` / `rawGuard: all passed` / `splitMath` / `9 passed` / `13 passed` / `errorText 43/43` / `18 passed` / `printui 21 passed` / `8 passed` / `pageMotionMath all passed` / `selection 12/12`） |
| `python engine-ohos/scripts/check-invisibles.py .` | `没有不可见字符` |
| `python engine-ohos/scripts/check-fr-table.py` | `检查 88 个引用，问题 0 个` |
| `bash app/entry/src/main/cpp/tests/run.sh` | `== 73 项检查，0 项失败 ==` |

---

## 6 待打补丁（`pages/S1Home.ets`，禁改文件，请由负责它的代理落地）

### H1（必须）`decodeOne` 放行 RAW 后缀 —— 2 行

`app/entry/src/main/ets/pages/S1Home.ets:33`

```ts
// oldText
import { probeVerdict } from '../model/rawGuard';
// newText
import { isLibRawName, probeVerdict } from '../model/rawGuard';
```

`app/entry/src/main/ets/pages/S1Home.ets:637-640`

```ts
// oldText
  private async decodeOne(uri: string): Promise<Imported> {
    if (!this.isTiffUri(uri)) {
      return { prepared: prepareImage(this.readPhoto(uri), 0), tifPath: '' };
    }
// newText
  private async decodeOne(uri: string): Promise<Imported> {
    // FR-20b：RAW 与 16bit TIFF 走同一条路——都要先拷进沙箱交给 native 解。
    // RAW 落进下面这段时 stageTiff 会把后缀写成 .tif，但 prepareTiff 失败后会按内容
    // 回退到 prepareRaw（services/imageService.ets 的 tiff fallback），所以只改这一行。
    if (!(this.isTiffUri(uri) || isLibRawName(uri))) {
      return { prepared: prepareImage(this.readPhoto(uri), 0), tifPath: '' };
    }
```

改完后 DNG/CR2/… 会走 `stageTiff → prepareTiff → (fallback) prepareRaw`，`tifPath` 落成
`<project>/source.tif`，重开项目时由 S2Editor 那条老路径再经 fallback 重新解码 —— 全链路闭合。

### H2（必须）分享 /「打开方式」入口 —— 5 行

`app/entry/src/main/ets/pages/S1Home.ets:745-747`

```ts
// oldText
      const raw = this.readPhoto(this.localizeIncoming(uri));
      const prepared: PreparedImage = prepareImage(raw, 0);
      id = await this.createFrom(prepared, defaultFilm);
// newText
      const local = this.localizeIncoming(uri);
      const context = getContext(this) as common.UIAbilityContext;
      const prepared: PreparedImage = isLibRawName(local)
        ? await prepareRaw(context, local, `${context.filesDir}/latent.log`)
        : prepareImage(this.readPhoto(local), 0);
      id = await this.createFrom(prepared, defaultFilm, isLibRawName(local) ? local : '');
```

需要把 `prepareRaw` 加进该文件顶部 `from '../services/imageService'` 的 import 列表
（现在导入的是 `prepareTiff / stageIncoming / stageTiff / …`）。

### H3（可选）把 `scaledNote` 说出来 —— 3 处小改

`PreparedImage.scaledNote` 目前**没有任何页面消费**（RAW 超 48 MP 半尺寸解码时用户不会被告知）。
建议：

```ts
// 1) :480 `let oversizePx = 0;` 之后
    let halfNote = '';
// 2) :504 `if (imported.prepared.sourcePixels > OPEN_PIXELS_HIGH) {` 之前
    const note = imported.prepared.scaledNote ?? '';
    if (note.length > 0 && halfNote.length === 0) halfNote = note;
// 3) :549 单张分支（跳页后 toast 会被盖，所以用系统 toast）
      if (oversized > 0 || halfNote.length > 0) {
        const mp = Math.round(oversizePx / 1_000_000);
        this.showImportNotice(halfNote.length > 0 ? halfNote
          : `原图 ${mp} MP 超过 24 MP 上限，已缩图导入`);
      }
```

### H4（可选）`pickRawDocument` 的后缀过滤

`:573-576` 的 `fileSuffixFilters` 有 `.DNG/.CR2/.NEF/.ARW/.ORF/.RAF/.TIF`，缺
`.CR3/.RW2/.PEF/.SRW`。`LIBRAW_EXTENSIONS` 里都有，补上四个即可（不影响已选中的文件，
只影响文件选择器里能不能看见）。

### H5（可选）`pages/AboutPage.ets`（「文档与许可」全文页）同步「开源组件」

`LICENSE_LINES` 之后追加：

```ts
const OPEN_SOURCE_LINES: string[] = [
  'LibRaw 0.22.2 · LGPL-2.1 · github.com/LibRaw/LibRaw（以独立 libraw.so 动态链接，可替换）',
  'volk · MIT · github.com/zeux/volk',
  'stb_image_write / stb_truetype · MIT / Public Domain · github.com/nothings/stb',
  'libc++_shared.so · Apache-2.0 with LLVM exceptions · HarmonyOS NDK'
];
```

并在「许可」卡里 `ForEach(OPEN_SOURCE_LINES, (line: string) => { Text(line)… }, (line: string) => line)`
（与 `AboutDetailPage` 同规格；这两处文案要一起改，否则两份清单会漂）。

---

## 7 未验证 / 遗留

1. **真机全部未验**（设备离线）：`hdc hilog | grep IMPORT` 的真实行、导入耗时、峰值内存、
   45 MP 是否 OOM、toast 在编辑器覆盖下是否可见。
2. **有损 DNG 未实测**：手头没有 iPhone ProRAW/Adobe 有损 DNG 样张。`lossyDng` 分支靠
   `tiff_compress == 34892` 判定，宿主单测覆盖了 `is_lossy_dng()` 的判定路径，但没有真实文件
   走完整链路。这一类的 toast 文案**只在代码与抽出运行的分类器里验证过**。
3. **bogus（尺寸荒谬）未实测**：需要一个「能 open 但解出 100×80」的 RAW，没有样张。
   文案来自 `rawGuard.ets:89/92`，逻辑由 `rawGuard.test.mjs` 覆盖。
4. **arm64 真机性能**：§4 的数字全是 x86_64 宿主；真机那一列是推算（2–3×）。
5. **CR3**：LibRaw 0.22.2 的 CR3 支持是部分的（`LIBRAW_EXTENSIONS` 里已放行），没有样张验证；
   如果用户环境里 CR3 大量失败，第一件事是升 LibRaw 而不是改判定。
6. **`prepareImported()` 没有调用者**（见 §1.3）：当前最小补丁路线用不到它，留着给下一步重构。
7. **两套 ABI**：本轮只出 arm64 HAP。`--abi x86_64`（模拟器）没有重打，`libraw.so` 的
   x86_64 产物与 `.spv` 一致性未复核。
8. **`AboutPage.ets` 未同步**（H5），两份清单暂时不一致：`AboutDetailPage` 9 行 vs
   `AboutPage` 3 行。
9. **上架合规**：应用市场对 LGPL 动态链接的审核口径没有确认（华为审核通常接受「独立 .so +
   应用内声明 + 源码可得」，但这是外部流程，不在代码里）。

---

### 摘要（14 行）

1. 分流接线：`imageService` 侧通了（`IMAGE_EXTS` 补 RAW 家族、`prepareTiff` 失败按内容回退 `prepareRaw`），页面侧差 `S1Home` 两处一行改动（§6 H1/H2）。
2. 发现并修掉一个真硬伤：`IMAGE_EXTS` 原先只有 `.dng`，CR2/NEF/ARW/RAF 在多选时被当成「不是图片」直接丢掉，native 都到不了。
3. 导入链路四条：相册多选 / 打开文件 / 分享 / 重开项目；其中「重开项目」已由 `prepareTiff` 回退覆盖，另三条见 §6。
4. 四类失败文案定稿：不是 RAW / 有损 DNG / 解不开 / 尺寸荒谬，外加「超预算已半尺寸」提示；英文 reason 只进 `[IMPORT]` 日志。
5. 日志样例是真跑出来的：`CanonRaw.cr2` → `not-raw`，`FujiFilm.raf`（头能读、解不动）→ `decode`，分类器由脚本从源码机械抽出在 node 执行。
6. 合规登记落在 `AboutDetailPage.ets` 的「开源组件」卡（LibRaw 三行，含动态链接 + 可替换说明），并在 `modules.abc` 里逐串回读命中。
7. 顺带核对既有清单：补了 volk / stb / libc++_shared 进关于页，`31-第三方许可清单.md` 补 zlib 行、LibRaw 改「已启用」。
8. 踩坑：增量 ArkTS 编译会静默复用旧页面字节码（改完 `AboutDetailPage` 后 HAP 里搜不到新串），必须 `--clean` + 字节码回读。
9. 性能实测（宿主 x86_64，`tests/raw_perf.cpp`）：8 MP 769 ms/222 MB，12 MP 792 ms/350 MB，24 MP 1540 ms/693 MB，45 MP 2994 ms/1306 MB。
10. 半尺寸对照：45 MP 在 12 MP 预算下触发 half_size，477 ms / 461 MB —— 快 6.3×、省 2.8× 内存；触发线是 `raw_pixels > 2 × max_pixels`。
11. 出包回读：`libs/arm64-v8a/libraw.so` 1,943,400 B、版本串 `0.22.2-Release`、`liblatent.so` NEEDED 含 `libraw.so`、`libraw.so` 只 NEEDED libz/libc++/libc。
12. 资源面未受影响：`.spv` 44、`resources/rawfile/spk/` 132 = 88+44、profiles 34，独立 unzip 复核（不只信脚本断言）。
13. 门禁全绿：arkts 套件全过、`check-invisibles` 无不可见字符、`check-fr-table` 88 引用 0 问题、宿主 `raw_source_test` 73/73。
14. 未验证清单已列（真机全项、有损 DNG、bogus、arm64 性能、CR3、x86_64 包、`AboutPage` 同步、上架口径），版本仍 0.33.0。
