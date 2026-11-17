# 78 · 宿主 date-only 背印修复（v0.21.1）

> 版本：**v0.21.1**（versionCode 2110，2026-11-05） · 状态：**宿主已修、HAP 已重打；真机未验**（构建时 `hdc list targets` 为空）
> 前置：`34-M7e-日期背印解封.md`（date-only 恒等布局从哪来）、`28-M7c-overscan覆盖率光栅器.md`（`ovs_rasterise` 本体）、`42-离线回归与发货检查.md`（`engine-ohos/tests/overscan_raster/run.sh`）
> 产物：`engine-ohos/upstream/engine/src/pipeline/overscan_host.cpp:543`（**1 行条件 + 6 行注释**）＋ `engine-ohos/tests/overscan_raster/main.cpp` 第 8 节新用例
> 原始报告：`qa_tmp/report-v0211.md`（本文所有数字出自它）
> 编号说明：`77` 已被 `77-M7-45MP分块导出.md` 占用，本文顺延为 **78**。

---

## 0 一句话结论

非 Apple 平台（Windows 宿主 / HarmonyOS）上一个日期都印不出来，因为 `ovs_rasterise()` 的守卫里多了
`!L.valid ||`：date-only 走**恒等布局**，而恒等布局的 `L.valid` 刻意保持 `false`。
去掉这一个条件后，同一条检查从 `FAIL … 0 px at (0, 0)` 变成 `PASS … 3077 px at (1003, 697)`，
并**连带修好另外 9 条 date-only 检查**（13 FAIL → 3 FAIL）。**这不是移植引入的回归，是移植时多加的一条守卫——既有 bug。**
macOS 上游从不看 `valid`，所以那里一直正常，也因此这个 bug 在宿主跑测之前无人发现。

---

## 1 现象与复现命令

宿主 dll 上跑 `overscan_checks.py`，date-only 那一条报零像素：

```
FAIL the date lands lower right -- 0 px at (0, 0)              # 修前
PASS the date lands lower right -- 3077 px at (1003, 697)      # 修后
```

复现（Windows 下必须先 `add_dll_directory`，否则 `spektrafilm_engine.dll` 的依赖 DLL 找不到）：

```bash
python -c "import os,sys,runpy; os.add_dll_directory(r'C:/msys64/mingw64/bin'); \
  sys.argv=['overscan_checks.py','--dylib',r'D:/12423/Documents/project/SpektraLab-oh/engine-ohos/build/host-gpu/upstream/engine/spektrafilm_engine.dll']; \
  runpy.run_path(r'D:/12423/Documents/project/SpektraLab-oh/engine-ohos/upstream/engine/tests/overscan_checks.py', run_name='__main__')"
```

判据是「日期组的覆盖率之和」：`0 px` 说明**一个像素也没画**，不是位置偏了。

---

## 2 根因：`!L.valid` 把恒等布局整条挡掉

`engine-ohos/upstream/engine/src/pipeline/overscan_host.cpp:543`（修前是 `:537`，加注释后下移）：

```cpp
bool ovs_rasterise(const OverscanLayout& L, const Group& g, std::vector<float>& cov,
                   int& x0, int& y0, int& w, int& h) {
    ...
    if (!L.valid || L.px <= 0.0 || L.canvas_w == 0 || L.canvas_h == 0 || g.ops.empty()) return false;
```

- `L.valid` 的语义是「**有片边可描述**」，不是「布局可用」。恒等布局（date-only）的
  `px / canvas_w / canvas_h` 全部已填好，只有 `valid` 刻意留 `false`——它表达的是「没有片边」，
  这是 `34` 号文档 §2.2 有意为之的设计。
- 守卫在**第一个条件**上就 `return false`，于是画布上一像素也没有；后面的 `px / canvas / ops`
  一个都没被问到。
- 上游 Apple 的 `rasterise()` **完全不看 `valid`**，所以 macOS 无此问题。宿主移植版多加了这条守卫，
  且在宿主跑测之前没有任何东西能发现它（编译过、接口对、只输出空白）。

在恒等布局下各字段的真值（`overscan.cpp:2251-2260` 填的）：

| 字段 | 值 | 是否可用 |
|---|---|---|
| `L.px` | `pixel_size_um_/1000.0`（mm/px） | ✅ 真值 |
| `L.canvas_w` / `L.canvas_h` | `in.w` / `in.h` | ✅ 真值 |
| `L.A` | `{1,0,0,1}`（恒等） | ✅ 真值 |
| `L.valid` | `false`（无片边） | ❌ **此时不该被问** |

---

## 3 为什么**不能**改成在 `overscan.cpp` 里设 `L.valid = true`

看起来「让布局合法」最省事，但 `valid` 在 `imprint_groups()` 里是**分支开关**，不是形容词：

- `valid == true` 时排版走 `gate_along / gate_across / gate_s0`（`overscan.cpp:2087-2089`、`:2133-2141`）；
- 恒等布局这三个量**全为 0**（`overscan.cpp:2251-2260` 只填 `px/canvas/A/cu..ct`），
  日期会被排到画布外，或整组被 `gate_*` 裁掉——**像素数回来了、位置却错**，比 0 像素更难查；
- 顺带还会打开 `rebate` 位（`:2120`）、`data_drawn`（`:2118`）、`fmt = L.format` / `is120`（`:2029`、`:2089`）
  三条本不该在裸帧上成立的分支——正是 `34` 号文档 §2.3 花一整节说明「三处真依赖」要显式报错的东西。

`valid` 表达的是「有没有片边」，**不该为了绕过守卫去撒谎**。正确做法是让守卫只问它真正关心的事
（能否画：`px / canvas / ops`）。

---

## 4 修法

### 4.1 唯一的行为改动（1 行 + 6 行注释）

```cpp
    // `valid` 只表示"有片边可描述"，不表示"能画"：date-only 走恒等布局，
    // px/canvas_w/canvas_h 都是真值，valid 刻意留 false（A7 的 date alone 就是这条）。
    // 早先这里带 `!L.valid ||`，把恒等布局整条挡掉，非 Apple 平台上一个日期都印不出来
    // （宿主 overscan_checks.py 报 "0 px at (0, 0)"，macOS 上游的 rasterise() 从不看它）。
    // 不要改成"在 overscan.cpp 里给恒等布局设 valid = true"：那会让 imprint_groups 走
    // L.valid 分支，而它的 gate_along/gate_across/gate_s0 全为 0，排版会退化。
    if (L.px <= 0.0 || L.canvas_w == 0 || L.canvas_h == 0 || g.ops.empty()) return false;
```

### 4.2 新增单测：把「恒等布局必须出墨」钉进 `run.sh`

`engine-ohos/tests/overscan_raster/main.cpp` 第 8 节 **「identity layout, valid == false (date alone)」**：
恒等布局 + `valid = false` + 一个 `Text` op，断言字体已加载、`ok != 0`、`max > 0.5`、质心落在右下。

```
8. identity layout, valid == false (date alone)
  ok   valid == false still rasterises                          ok=1 w=206 h=72
  ok   the date has ink                                         ink=1952.0 max=1
  ok   it lands lower right of the frame                        centroid=(1032, 680)
ALL OK (0 failures)
```

这条用例的作用是**防回退**：任何人再把 `!L.valid` 加回守卫，宿主 `run.sh` 立刻红。

### 4.3 改动清单

| 文件 | 改动 |
| --- | --- |
| `engine-ohos/upstream/engine/src/pipeline/overscan_host.cpp:543` | 守卫去掉 `!L.valid \|\|`，加 6 行注释说明语义与「不要设 `valid = true`」的理由 |
| `engine-ohos/tests/overscan_raster/main.cpp` | 新增第 8 节用例（见上） |
| `app/AppScope/app.json5` | `versionCode 2100 → 2110`、`versionName "0.21.0" → "0.21.1"` |

`overscan.cpp` 的几何、`imprint_groups()` 的排版、Apple 路径：**一个字没动**。

---

## 5 证据

### 5.1 整表：13 FAIL → 3 FAIL

同一 dll、同一脚本、修前修后各跑一遍：

| | PASS | FAIL |
| --- | --- | --- |
| 修前（`qa_tmp/_overscan-checks-prefix-export.log`） | 122 | 13 |
| 修后（`qa_tmp/_overscan-checks-v0211.log`） | **132** | **3** |

翻转的 10 条（**全部落在 date-only 路径**）：

1. `the date lands lower right`
2. `dots style draws in the lower right`
3. `corner tl moves the date to the upper left`
4. `size 2 roughly quadruples the date's area`
5. `a turned full frame carries the date along the film (tall, lower left)`
6. `a half frame held level carries the date upright (wide, lower right)`
7. `the date at size 3 at inset 0 stays inside the frame`
8. `the date at inset 30 mm stays inside the frame`
9. `a pair without a film edge carries a date in each frame`（→ `3058 px: 1330 left, 1728 right`）
10. `with no second text only the first frame is dated`（→ `1330 px, x up to 378`）

其余 122 条 PASS 修前修后逐条一致——回归面就是 date-only。

### 5.2 反向验证：开关开/关差 3077 像素

`qa_tmp/_v0211_probe.py`，同一 session、同尺寸 800×1200：

```
date vs {}: shape (800, 1200) == off (800, 1200) | px over threshold: 3077
centroid (1003, 697)  x-range 889..1105  y-range 676..719
```

修前同一脚本是 `0`。日期落在右下、宽 216 px、高 44 px（`size 1.0` 的合理量级）。

### 5.3 机器码差分：`ldrb w8,[x0]` 消失

本批改动是「一个条件 + 注释」，**没有新增任何运行期字符串**，所以字符串证据在这里不可用（见 §7）。
改用机器码差分，直接看守卫没了——arm64 目标文件 `_prefix_ovs_host_arm64.o`（91592 B）/ `_postfix_ovs_host_arm64.o`（91432 B）：

`spk::ovs_rasterise(...)` 符号大小 **`0x1894` → `0x2128`**，函数头第一条分支正是守卫：

```
# 改前
7efc:  ldrb  w8, [x0]            ; L.valid
7f00:  cbz   w8, 0x7f94          ; -> return false
7f04:  ldr   d0, [x0, #32]       ; L.px
# 改后
7f00:  ldr   d0, [x0, #32]       ; L.px —— valid 的读取整条消失
7f08:  fcmp  d0, #0.0
```

**真正打进 HAP 的那份 .so 里也是新的**：HAP 内 `libs/arm64-v8a/liblatent.so`（1309184 B，
sha256 `fa5c4ee51ecb131e…`）与 `app/entry/build/default/intermediates/stripped_native_libs/default/arm64-v8a/liblatent.so`
逐字节相同；其未 strip 版里 `spk::ovs_rasterise` @`0xef310` 大小 `0x2128`，函数头同样是
`ef35c: ldr d0, [x0, #32]`，`ldrb w8, [x0]` 出现 **0 次**（`grep -c` → 0）。
该 .so 由 `app/entry/src/main/cpp/CMakeLists.txt:18,41` 静态链接
`${LATENT_ROOT}/build-verify/${ENGINE_ABI}/engine/libspektralab_engine.a`，而这个 .a 正是 13:42 重编
`overscan_host.cpp` 之后打出来的。

### 5.4 构建可复现：两次构建 sha256 一致

同一棵树连续两次 `bash engine-ohos/scripts/build-hap.sh --app --rebuild-engine`：

```
dist/LATENT-v0.21.1-arm64-unsigned.hap   25051740  ce3f5dee 24M
dist/LATENT-v0.21.1-arm64-sign.hap       25138625  c887db02 24M
HAP 内 .spv: 43（期望 43）
  1309184  2026-11-05 13:42   libs/arm64-v8a/liblatent.so
EXIT=0
```

signed/unsigned HAP 的 sha256 与 `libentry.so`（`607bc020`）两次完全一致——最终树 = 包里那棵树。

### 5.5 其余检查全绿

`check-fr-table.py`（53 引用 / 0 问题）、`check-invisibles.py`、`check-market-data.py`、`check-rawrefs.py`、
`check-covers.py`（27/27）、`tests/arkts/run.sh`（printui 21 + paramsContract 8）、`tests/band_purity.py`
（需 `PYTHONUTF8=1`）、`tests/strip_executor.py`、`verify-release.sh`（`ok versionName 0.21.1` / `versionCode 2110`）
——全部 EXIT 0。

---

## 6 遗留的 3 条 FAIL：与本改动无关

修前修后**同名、同数字**存在，且都不在 date-only 路径上：

| # | FAIL 原文 | 为什么与本改动无关 |
| --- | --- | --- |
| 1 | `striped overscan: 4 canvas bands, the same film as one -- (1159, 1254, 4) vs (1159, 1254, 4)` | 量化后的**浮点末位**：5,813,544 个样本里仅 1 个差 1 LSB（row 521 / col 1016）；`striped reproducible across runs: True`（两次逐字节一致，不是竞争）。修前修后结论与数字完全相同 |
| 2 | `135_xpan: the carrier changes nothing on the film` | 走 `valid == true` 的载体排版，不经过恒等布局 |
| 3 | `Kodak 120: the maker's word, a gap, then the stock's words -- 3` | 同上，120 排版要求 `valid == true`（`overscan.cpp:2089`），本改动不触及 |

两条跑测工具在 Windows 上的坑也在修前修后都在，不是本批引入：`overscan_checks.py:242` 要的
`spk_overscan_geometry` 没在 `windows_exports.def` 里导出（本次临时加过一行拿对照表，**跑完已还原**）；
`:768`/`:850` 的 `os.symlink` 在未开开发者模式的 Windows 报 `WinError 1314`。

---

## 7 教训

1. **`build-hap.sh --app` 不重建引擎。** 只改 `engine-ohos/upstream/` 下的源码时，必须带
   `--rebuild-engine`；否则 HAP 里链接的还是旧 `libspektralab_engine.a`，打包会「成功」、
   版本号会「对」、`.so` 会「在」，而改动一行都没进包。这是本项目第三次踩「包能装、跑起来才炸」这一类坑
   （前两次：SPIR-V 少一个、rawfile 少 profile，见 `42` 号文档开篇）。
2. **只改条件时，不能用 `llvm-strings` 当证据。** 字符串证据的前提是「改动引入了新字符串」；
   本批只删了一个布尔条件，`.so` 里可读字符串**一个没变**。更糟的是 `spk_build_info()`
   （`engine.cpp:556-565`，`__DATE__ " " __TIME__`）里的时间戳来自 `engine.cpp`，而它本批没重编，
   戳还是旧的 `Nov  5 2026 13:09:13`——**拿它当证据会自欺**。这类改动只能看机器码（符号大小 + 
   `ldrb w8,[x0]` 是否消失）或行为（差分像素数）。
3. **上游「不看某个字段」时，移植版也不要看。** `valid` 在 macOS 版里从不参与能否绘制的判断;
   移植时把它读进来当守卫，等于给恒等布局加了一条上游没有的否决权。写守卫前先问：这个字段
   在参考实现里是谁在读、读来干什么。
4. **零像素缺陷必须由「出墨/不出墨」的断言捕获。** 编译通过、接口正确、无异常、输出一张纯画布——
   所有「正常」信号都在，只有「覆盖率之和 > 0」能把它抓出来。新用例进 `run.sh` 就是为此。
