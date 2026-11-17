# report · v0.47.4 线性化转换提速

> 子代理：线性化提速 · 2026-11-08 · 只改 `app/entry/src/main/cpp/`（新 `srgb_lut.h` + `napi_init.cpp` 接线 + `linear_input.h` 16bit 分支），未动 `engine-ohos/upstream/engine/**`，未动 ArkTS UI。

## 1. 现象与根因

真机 `qa_tmp/device.log`（16.1 MP = 4640×3472，8bit）：

```
[0.0]    convert: RGBA8 -> linear f32 in 1651.3 ms
[158.2]  openSession: OK token=13 in 158.1 ms
[2355.6] render: OK 1600x1197 engine 1978.2 ms
```

每次 `openSession`（含每次 rebuild 的 close→open）重跑一遍 1.6 秒的
`RGBA8 → linear f32`。v0.47.3 在 `app/entry/src/main/cpp/napi_init.cpp:427-438`
（以及 `:305-315` 一段完全相同的内联循环）里逐像素做

```cpp
const float v = float(src[i*4+c]) / 255.0f;
linear[i*3+c] = v <= 0.04045f ? v/12.92f : std::pow((v+0.055f)/1.055f, 2.4f);
```

4640×3472×3 = **48 M 次 `std::pow`** —— 输入只有 256 种字节值，48 M 次里只有
256 种结果。16bit TIFF 的 sRGB 分支（`linear_input.h:143` → `srgb_eotf`）同理，
65536 种取值、逐样本 pow。

## 2. 改法

| 文件 | 改动 |
|---|---|
| `app/entry/src/main/cpp/srgb_lut.h`（新增） | `table8()` 256 项 / `table16()` 65536 项，函数内 `static const std::vector<float>`，首次调用用**原公式**建表；`rgba8_to_linear()` 按行分带 `std::thread`（`min(hardware_concurrency,4)`，最后一带留在调用线程）；`height<64` 不开线程；不用 OpenMP（NDK 无 libomp） |
| `napi_init.cpp` | `#include "srgb_lut.h"`；`renderSample` 的内联循环与 `rgba8_to_linear()` 统一走 `latent_srgb::rgba8_to_linear()`（前置声明一处）；`convert` 行末尾追加 `px=%zu threads=%d` |
| `linear_input.h` | 16bit sRGB 分支 `srgb_eotf(code_to_unit(...))` → `latent_srgb::srgb_eotf_code(code, bits)`（65536 表，**不插值**，保证逐位等价）；`srgb_eotf` 公式保留为唯一真相与兜底 |
| `engine-ohos/tests/linear_lut/`（新增） | `main.cpp` + `run.sh`：v0.47.3 循环照抄做对照 |

输出仍是紧凑 linear f32 RGB 三通道（`w*h*3`），`spk_image` 构造与语义不变。

## 3. 逐位等价

- 表项 = `srgb_eotf_ref(code_to_unit(c, 8|16))`，与原公式同一段代码、同一 float。
- 分带只改"写哪几行"，行区间不相交，结果与线程数无关。

单测输出（`bash engine-ohos/tests/linear_lut/run.sh`，g++ -O2，宿主）：

```
[1] 256 个 8bit 码值
  ok   256 values bit-exact
[2] 65536 个 16bit 码值
  ok   65536 values bit-exact
[3] 4640x3472 随机图（16.1 M 像素）
      legacy    2838.3 ms  sha256=ad3f8b3d2bde0fbea0681180ce0f06a91273f16fb845b15f8807edae57f3771b
      new         48.1 ms  sha256=ad3f8b3d2bde0fbea0681180ce0f06a91273f16fb845b15f8807edae57f3771b
  ok   memcmp equal
  ok   sha256 equal
  ok   threads=1 / 2 / 4 bit-exact
[4] 计时（3 次中位数，4640x3472）
      old 2819.8 ms  new 10.4 ms  speedup 270.58x  threads=4
结果：9 passed, 0 failed
```

## 4. 门禁

| 门禁 | 结果 |
|---|---|
| `bash engine-ohos/tests/linear_lut/run.sh` | **9 passed, 0 failed** |
| `bash engine-ohos/tests/arkts/run.sh` | **83 passed, 0 failed · ALL OK (gradeParams)** |
| `bash engine-ohos/tests/tiff16_reader/run.sh` | **159 passed, 0 failed**（16bit LUT 未破坏原有断言） |
| `bash engine-ohos/scripts/verify-release.sh ... --submit` | **RESULT: PASS**（profile type=release） |
| `python engine-ohos/scripts/check-invisibles.py .` | 无不可见字符 |
| `python engine-ohos/scripts/check-fr-table.py` | 176 个引用，问题 **0** |
| `python engine-ohos/scripts/check-ui-compliance.py` | 44 处图标 · **FAIL 0 · WARN 0 · PASS** |

## 5. 出包

- `app/AppScope/app.json5` = **4704 / 0.47.4**
- `build-hap.sh --app --rebuild-engine` → 调试签名 HAP（构建 OK，HAP 内 `.spv` 44/44，`liblatent.so` 1 461 656 B）
- `build-app-release.sh`（release profile）：
  - `engine-ohos/dist/LATENT-v0.47.4-arm64-sign.hap` **25 030 656 B** · sha256 `64f8de61798d4f8702477c9880887ba0824959dc4b65f1f66810219dcf1054e5`
  - `engine-ohos/dist/LATENT-v0.47.4.app` **14 389 531 B** · sha256 `b5cb23b8ff29d43ad2d75b3a99b15cb524aeafce14a8df3c39be7c00929f3022`

## 6. 文档

- 新增 `doc/05-开发文档/123-v0.47.4-线性化提速.md`（根因、LUT 方案、逐位等价证明、前后数字、出包哈希）
- `doc/00-项目总览与路线图.md` 顶部新增 v0.47.4 版本行
- `doc/05-开发文档/11-真机测试清单.md` 新增 §15.42（3 条：`convert` ≤250 ms / 出图 sha256 不变 / 16bit TIFF 导入）

## 7. 未做 / 待补

- 真机复测未做（无设备连接）：目标 `convert` ≤250 ms，需按 §15.42 抓 `convert ... px=16110080 threads=4` 回填。
- 宿主数字（2819.8 → 10.4 ms）只是**等价性与量级**证据，不作为真机结论（`AGENTS.md` §2.5）。

## 8. 关键数字（末 8 行）

```
old  = 2819.8 ms  (4640x3472, 宿主 g++ -O2, v0.47.3 逐像素 std::pow)
new  =   10.4 ms  (同尺寸, 4 线程查表)
speedup = 270.58x  (要求 >=5x)
bit-exact: 256 码值 memcmp=0 / 65536 码值 memcmp=0 / 4640x3472 memcmp=0
sha256(4640x3472 linear buffer) = ad3f8b3d2bde0fbea0681180ce0f06a91273f16fb845b15f8807edae57f3771b
真机基线 convert = 1651.3 ms -> 目标 <=250 ms（待 §15.42 复测）
linear_lut 9 passed 0 failed / arkts 83 passed / tiff16_reader 159 passed
verify-release --submit = PASS / invisibles 0 / fr-table 0 / ui-compliance FAIL 0 WARN 0
HAP 25 030 656 B sha256 64f8de61... / .app 14 389 531 B sha256 b5cb23b8...
```
