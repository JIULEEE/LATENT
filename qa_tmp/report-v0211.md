# v0.21.1 — `date_imprint` date-only 分支输出 0 像素（宿主缺陷）

子代理：实现子代理 · 根 `D:/12423/Documents/project/SpektraLab-oh` · 2026-11-05

## 0. 结论

非 Apple 平台（Windows 宿主 / HarmonyOS）的 `ovs_rasterise()` 把「恒等布局」整条挡掉了：
`engine-ohos/upstream/engine/src/pipeline/overscan_host.cpp` 的守卫里带 `!L.valid ||`，
而 date-only（只印日期、无片边）走的是恒等布局，`L.valid` 恒 `false`。
去掉这一个条件后，`overscan_checks.py` 的该条从 `FAIL … 0 px at (0, 0)` 变为
`PASS … 3077 px at (1003, 697)`，并**连带修好另外 9 条 date-only 检查**（修前 13 FAIL → 修后 3 FAIL，
剩下的 3 条修前修后都在，与本改动无关，见 §7）。

没有改 `overscan.cpp` 的任何几何、没有给恒等布局设 `L.valid = true`（理由见 §3.2），
没有动 Apple 路径。回归面 = 只影响「`valid == false` 且 `px>0`」的布局，即 date-only。

## 1. 缺陷现象

```
FAIL the date lands lower right -- 0 px at (0, 0)      # 修前，宿主 dll
PASS the date lands lower right -- 3077 px at (1003, 697)   # 修后
```
macOS 上游无此问题（Apple 的 `rasterise()` 从不看 `valid`）。

## 2. 根因

`engine-ohos/upstream/engine/src/pipeline/overscan_host.cpp`（原 :537，加注释后 :543）：

```cpp
bool ovs_rasterise(const OverscanLayout& L, const Group& g, std::vector<float>& cov,
                   int& x0, int& y0, int& w, int& h) {
    ...
    if (!L.valid || L.px <= 0.0 || L.canvas_w == 0 || L.canvas_h == 0 || g.ops.empty()) return false;
```

`L.valid` 的语义是「有片边可描述」，不是「布局可用」。恒等布局（date-only）的
`px / canvas_w / canvas_h` 全部已填好，只有 `valid` 刻意留 `false`；守卫在第一个条件上
就 `return false`，于是画布上一像素也没有。上游 Apple 的 `rasterise()` 完全不看 `valid`，
所以 macOS 没事——这不是移植引入的回归，是移植时多加的一条守卫（既有 bug）。

## 3. 修法

### 3.1 唯一的行为改动（1 行 + 6 行注释）

```cpp
    // `valid` 只表示"有片边可描述"，不表示"能画"：date-only 走恒等布局，
    // px/canvas_w/canvas_h 都是真值，valid 刻意留 false（A7 的 date alone 就是这条）。
    // 早先这里带 `!L.valid ||`，把恒等布局整条挡掉，非 Apple 平台上一个日期都印不出来
    // （宿主 overscan_checks.py 报 "0 px at (0, 0)"，macOS 上游的 rasterise() 从不看它）。
    // 不要改成"在 overscan.cpp 里给恒等布局设 valid = true"：那会让 imprint_groups 走
    // L.valid 分支，而它的 gate_along/gate_across/gate_s0 全为 0，排版会退化。
    if (L.px <= 0.0 || L.canvas_w == 0 || L.canvas_h == 0 || g.ops.empty()) return false;
```

### 3.2 为什么**不**在 `overscan.cpp:2268` 之后补 `L.valid = true`

`imprint_groups()` 里 `valid` 是分支开关：`valid == true` 时用
`gate_along / gate_across / gate_s0`（`overscan.cpp:2087-2089, 2133-2141`）来排版，
恒等布局这三个量全是 0，日期会被排到画布外或全部被 `gate_*` 裁掉——像素数回来了、位置却错。
`valid` 表达的是「有没有片边」，不该为了绕过守卫去撒谎；正确的做法是让守卫只问它真正关心的事
（能否画：`px / canvas / ops`）。

## 4. 改动清单

| 文件 | 改动 |
| --- | --- |
| `engine-ohos/upstream/engine/src/pipeline/overscan_host.cpp:543` | 守卫去掉 `!L.valid \|\|`，加 6 行注释说明语义与「不要设 valid=true」的原因 |
| `engine-ohos/tests/overscan_raster/main.cpp` | 新增第 8 节用例「identity layout, valid == false (date alone)」：恒等布局 + `valid = false` + 一个 `Text` op，断言字体加载、`ok != 0`、`max > 0.5`、质心落在右下 |
| `app/AppScope/app.json5` | `versionCode 2100 → 2110`、`versionName "0.21.0" → "0.21.1"` |

未做：任务书可选第 4 项（`overscan.cpp:2213` 的 `ovs_text_ready()` 闸收窄），理由见 §8。

## 5. 验收逐条

### 5.1 `overscan_checks.py`：该条 FAIL → PASS

Windows 下必须先 `os.add_dll_directory("C:/msys64/mingw64/bin")`，用 `runpy` 包装跑：

```
qa_tmp/_overscan-checks-prefix-export.log:9:FAIL the date lands lower right -- 0 px at (0, 0)
qa_tmp/_overscan-checks-v0211.log:28:      PASS the date lands lower right -- 3077 px at (1003, 697)
```

修前 / 修后整表（同一 dll、同一脚本）：

| | PASS | FAIL |
| --- | --- | --- |
| 修前 | 122 | 13 |
| 修后 | 132 | 3 |

翻转的 10 条（全是 date-only 路径）：
`the date lands lower right`、`dots style draws in the lower right`、
`corner tl moves the date to the upper left`、`size 2 roughly quadruples the date's area`、
`a turned full frame carries the date along the film (tall, lower left)`、
`a half frame held level carries the date upright (wide, lower right)`、
`the date at size 3 at inset 0 stays inside the frame`、
`the date at inset 30 mm stays inside the frame`、
`a pair without a film edge carries a date in each frame`（→ `3058 px: 1330 left, 1728 right`）、
`with no second text only the first frame is dated`（→ `1330 px, x up to 378`）。

### 5.2 `overscan_raster` 全绿 + 新用例

`bash engine-ohos/tests/overscan_raster/run.sh` → `EXIT=0`

```
8. identity layout, valid == false (date alone)
  ok   valid == false still rasterises                          ok=1 w=206 h=72
  ok   the date has ink                                         ink=1952.0 max=1
  ok   it lands lower right of the frame                        centroid=(1032, 680)
ALL OK (0 failures)
```

### 5.3 反向验证（差分像素数）

`qa_tmp/_v0211_probe.py`（同一 session、同尺寸 800×1200）：

```
date vs {}: shape (800, 1200) == off (800, 1200) | px over threshold: 3077
centroid (1003, 697)  x-range 889..1105  y-range 676..719
```

开关打开与否**差 3077 像素**（修前同一脚本是 `0`），落在右下、宽度 216 px。

### 5.4 `build-hap.sh --app --rebuild-engine`

`qa_tmp/_build-v0211-final.log`，末尾三段 + EXIT：

```
  dist/LATENT-v0.21.1-arm64-unsigned.hap                 25051740  ce3f5dee 24M
  dist/LATENT-v0.21.1-arm64-sign.hap                     25138625  c887db02 24M
  HAP 内 .spv: 43（期望 43）
  1309184  2026-11-05 13:42   libs/arm64-v8a/liblatent.so
安装: hdc install -r ".../LATENT-v0.21.1-arm64-sign.hap"
EXIT=0
```
（`.spv` 43 / 43；引擎段 `build-verify/arm64/libentry.so 1294632 B 607bc020`；
`verify-release.sh` 另外核到 `profiles 34 个`、`字体 5 个`、`spk/covers` 模板 27/7。）

**回读 HAP 内 `.so` 确认新引擎。** 这条不能靠字符串，理由与取代证据如下：

- 本批改动是「一个条件 + 注释」，**没有新增任何运行期字符串**；
  唯一的时间戳字符串来自 `engine.cpp:556-565` 的 `spk_build_info()`
  （`__DATE__ " " __TIME__`），而 `engine.cpp` 本批没重编，里面的戳还是 `Nov  5 2026 13:09:13`
  ——它证明不了 `overscan_host.cpp` 是新的，拿它当证据会自欺。
- 所以改用「机器码差分」，直接看守卫没了：
  arm64 目标文件 `qa_tmp/_prefix_ovs_host_arm64.o`（改前 91592 B）/ `_postfix_ovs_host_arm64.o`（改后 91432 B），
  `spk::ovs_rasterise(...)` 符号大小 **0x1894 → 0x2128**，其函数头第一条分支正是守卫：

  ```
  # 改前
  7efc:  ldrb  w8, [x0]            ; L.valid
  7f00:  cbz   w8, 0x7f94          ; -> return false
  7f04:  ldr   d0, [x0, #32]       ; L.px
  # 改后
  7f00:  ldr   d0, [x0, #32]       ; L.px —— valid 的读取整条消失
  7f08:  fcmp  d0, #0.0
  ```
- 同一条函数在**真正打进 HAP 的那份 .so** 里也是新的：
  HAP 内 `libs/arm64-v8a/liblatent.so` sha256 `fa5c4ee51ecb131e…`（1309184 B）与
  `app/entry/build/default/intermediates/stripped_native_libs/default/arm64-v8a/liblatent.so`
  **逐字节相同**；其未 strip 版 `app/entry/build/default/intermediates/cmake/default/obj/arm64-v8a/liblatent.so`
  里 `spk::ovs_rasterise` @`0xef310` 大小 `0x2128`，函数头同样是
  `ef35c: ldr d0, [x0, #32]`，`ldrb w8, [x0]` 出现 **0 次**（`grep -c` → 0）。
  该 .so 由 `app/entry/src/main/cpp/CMakeLists.txt:18,41` 从
  `${LATENT_ROOT}/build-verify/${ENGINE_ABI}/engine/libspektralab_engine.a` 静态链接，
  而这个 .a 正是 13:42 重编 `overscan_host.cpp` 后打出来的。
- `llvm-strings` 侧的可核项（证明引擎侧 date 通路确实在包里）：
  ```
  date_imprint: no text rasteriser (no readable font under <resources>/fonts)
  date_imprint: unknown style '
  spektrafilm-native 0.1.0 (
  ```
- 附加证据：整包构建**可复现**——同一棵树连续两次 `--app --rebuild-engine`，
  signed/unsigned HAP 的 sha256（`c887db02` / `ce3f5dee`）与 `libentry.so`（`607bc020`）完全一致，
  说明最终树 = 包里那棵树。

### 5.5 其余检查全绿

| 检查 | 结果 |
| --- | --- |
| `engine-ohos/scripts/check-fr-table.py` | `FR 表实现位置：检查 53 个引用，问题 0 个`，EXIT 0 |
| `engine-ohos/scripts/check-invisibles.py .` | `没有不可见字符`，EXIT 0 |
| `engine-ohos/scripts/check-market-data.py` | `RESULT: PASS`，EXIT 0 |
| `engine-ohos/scripts/check-rawrefs.py . <hap>` | `$rawfile 引用 2 个（含模板），无匹配 0 个`，EXIT 0 |
| `engine-ohos/scripts/check-covers.py . <hap>` | `profiles: 胶片 27/27 有对应 json`，EXIT 0 |
| `engine-ohos/tests/arkts/run.sh` | `printui: 21 passed, 0 failed` + `paramsContract 8 passed`，EXIT 0 |
| `tests/band_purity.py`（`PYTHONUTF8=1`） | `P4 holds: no band-able stage can reach a plane-wide read`，EXIT 0；`--self-test` → `0 failed` |
| `tests/strip_executor.py --dylib <host dll>` | `0 failed`（hash 与 un-striped 一致：`421a000c136345e1`、`d757bc6c5696c9ad`、`b44e2ff0186ed8d8`），EXIT 0 |
| `engine-ohos/scripts/verify-release.sh <signed hap>` | `RESULT: PASS`（`ok versionName 0.21.1`、`versionCode 2110`、签名验签通过） |

### 5.6 版本

`app/AppScope/app.json5` → `"versionCode": 2110` / `"versionName": "0.21.1"`，
`verify-release.sh` 已核：`ok versionName 0.21.1（与 app.json5 一致）`。

## 6. 回归面

- 只放宽了一条**早退条件**：`valid == false` 且 `px/canvas/ops` 齐全的布局以前画不出，现在能画。
  `valid == true` 的路径（所有 overscan / pair / carrier 用例）走的代码一个字没变。
- 被这一改影响的用例完全落在 date-only 上（§5.1 翻转的 10 条），其余 122 条 PASS 修前修后一致。
- 新用例把「恒等布局 + `valid == false` 必须出墨且落右下」钉进了 `run.sh`，防止有人再把守卫加回去。

## 7. 修前修后都存在的 3 条 FAIL（与本改动无关）

1. `FAIL striped overscan: 4 canvas bands, the same film as one -- (1159, 1254, 4) vs (1159, 1254, 4)`
   —— 量化后是**浮点末位**：5,813,544 个样本里**仅 1 个**差 1 LSB（row 521 / col 1016），
   `striped reproducible across runs: True`（两次运行逐字节一致，不是竞争）。
   修前修后结论、数字完全相同。
2. `FAIL 135_xpan: the carrier changes nothing on the film`（`_overscan-checks-v0211-export.log:78`）。
3. `FAIL Kodak 120: the maker's word, a gap, then the stock's words -- 3`（同日志 :132）。
   两条都在 `valid == true` 的载体/120 排版路径上，与本次守卫无关。

另有两处**跑测工具**在 Windows 上的坑（修前修后都在，不是本批引入）：

- `overscan_checks.py:242` 调 `spk_overscan_geometry`，而宿主 dll 的
  `engine-ohos/upstream/engine/windows_exports.def` 没导出它 →
  `AttributeError: function 'spk_overscan_geometry' not found`，脚本在「孔边缘」一段中止。
  本次为了拿到完整对照表，临时在 .def 里加过一行，跑完**已还原**（`grep -c` 现为 0）。
  建议下一批把该符号补进 .def（宿主侧真实缺口）。
- `:768` / `:850` `product_overlay` 里 `os.symlink` 报
  `OSError: [WinError 1314] 客户端没有所需的特权`（Windows 未开开发者模式），那几段在宿主上跑不了。
- `band_purity.py` 用 `Path.read_text()` 读带中文的源码，Windows 默认 GBK 会
  `UnicodeDecodeError: 'gbk' codec can't decode byte 0x94`；加 `PYTHONUTF8=1` 即可（没改脚本）。

## 8. 可选第 4 项：`ovs_text_ready()` 闸为何没动

任务书的前提是「`lcd` / `dots` 面是纯多边形，只有 `data` 面用字体」。查证结果**相反**：

- `grep -n "kind = Op" engine-ohos/upstream/engine/src/pipeline/overscan.cpp` 只有
  `Op::Poly` 与 `Op::Circle`（:269, 1119, 1346, 1421, 1514, 1873, 1976, 2064, 2072），**没有任何 `Op::Text`**；
- `imprint_groups()` 里 `draw()` 对 `lcd` 走 `seven_seg_polys`、对 `dots`/`data` 走 `dot_matrix`，
  三者都是多边形。

也就是说「字体闸拦住了多边形」这个冗余**并不存在**（或至少不在 `data` 面），
把闸收窄到 `data` 会在一处本不需要闸的地方保留闸，同时牵动 `lcd`/`dots` 两面。
按任务书「若会牵动多面，先不做并在报告说明」——**未改动**。

## 9. 未验证 / 真机

- 设备掉线（`hdc list targets` 空），**真机项未验证**：未 `hdc install`、未在机上目视日期、
  未跑设备侧 `overscan`。
- 因此「HAP 内引擎确实是新的」只能用 §5.4 的机器码/哈希链证明，不能在机上复现日期像素。

## 10. 后续 TODO（建议，不在本批范围）

1. 宿主 `.def` 补 `spk_overscan_geometry`，让 `overscan_checks.py` 在 Windows 上能整段跑完。
2. `striped overscan` 那 1 个 LSB：要么给比对留 1 LSB 容差，要么查 `spk_reduce_*` 的分块求和顺序。
3. `135_xpan: the carrier changes nothing on the film` 与 `Kodak 120: the maker's word…` 两条待查
   （都是 `valid == true` 的载体排版）。

## 11. 复现命令

```bash
# 宿主引擎
cd engine-ohos/build/host-gpu && export PATH="/c/msys64/mingw64/bin:$PATH" \
  && "D:/Software/Python/Python38/Scripts/ninja.exe"

# 宿主 raster 用例
bash engine-ohos/tests/overscan_raster/run.sh

# 宿主 overscan 检查（必须 add_dll_directory，见 §5.1）
python -c "import os,sys,runpy; os.add_dll_directory(r'C:/msys64/mingw64/bin'); \
  sys.argv=['overscan_checks.py','--dylib',r'D:/12423/Documents/project/SpektraLab-oh/engine-ohos/build/host-gpu/upstream/engine/spektrafilm_engine.dll']; \
  runpy.run_path(r'D:/12423/Documents/project/SpektraLab-oh/engine-ohos/upstream/engine/tests/overscan_checks.py', run_name='__main__')"

# 打包（必须带 --rebuild-engine）
bash engine-ohos/scripts/build-hap.sh --app --rebuild-engine
bash engine-ohos/scripts/verify-release.sh engine-ohos/dist/LATENT-v0.21.1-arm64-sign.hap
```
