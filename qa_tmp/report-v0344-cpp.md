# v0.34.4 · C++ 侧审查修复（M1/M2/M3）

> 根：`D:/12423/Documents/project/SpektraLab-oh` · 版本 **0.34.4 / 3404**
> 输入：`qa_tmp/review-v0341-round2.md` 的 **M1 / M2 / M3**（三条全在 C++ 侧）
> 改动面：`app/entry/src/main/cpp/**`（含 `tests/`）、`services/imageService.ets`（仅 `prepareRaw` 入参）、`services/engineService.ets`（仅 `renderDI` 透传）、`services/exportService.ets`（仅导出选项）、`app/AppScope/app.json5`、`doc/**`、宿主测试 `engine-ohos/tests/{di_encode_kernel,tiff16_reader}`
> **未动** `engine-ohos/upstream/**`、`pages/S2Editor.ets`、`pages/S1Home.ets`、`pages/S7Market.ets`、`components/**`、`model/**`

---

## §1 M1 · RAW 半尺寸预算：45 MP 不再「先全解再丢」

### 根因

`raw_source.cpp:118` 的半尺寸判据是 `half_size_for(raw_pixels, opts)`，而它的实现是

```cpp
return raw_pixels > 2 * opts.max_pixels;   // v0.34.3
```

于是「24 MP 预算 + 45.4 MP RAW」落在 `45.4 < 48` 这一侧 → **全解**：LibRaw `mem_image` 一张
45 MP × 3 通道 × 2 B = **270 MB**，`to_linear_rgb` 再出一份 45 MP × 3 × 4 B = **545 MB** float，
`box_downscale` 缩到预算内之后前面那两块的像素**一个都不用**。峰值 ≈1.3 GB。

唯一的逃生口在 `napi_init.cpp:818`：

```cpp
if (opts.find("\"allowHalfSize\":false") != std::string::npos) ropts.allow_half_size = false;
```

是**子串匹配**（拼写、空格、字段顺序一改就静默失效），而且全树**没有任何 ArkTS 调用方传这个键**——
等于这条分支从未被执行过。

### 修法（把决定提前，而不是解码后补救）

| 位置 | 改动 |
| --- | --- |
| `raw_source.h` | 删 `bool allow_half_size`，换显式枚举 `enum class HalfSize : uint8_t { kAuto = 0, kForce = 1, kOff = 2 };`，进 `Options`（`half_size = HalfSize::kAuto`） |
| `raw_source.cpp:185` | `half_size_for()` 阈值 2× → **1×**：`if (opts.max_pixels == 0) return false; return raw_pixels > opts.max_pixels;`，`kForce` 恒真、`kOff` 恒假、`kAuto` 走预算 |
| `raw_source.cpp:115-172` | 无需改解码顺序：`finish()` 本来就在 `raw.unpack()` **之前**设 `params.half_size`，所以改阈值即是「先半解」 |
| `napi_init.cpp#PrepareRaw` | 子串匹配 → `json_string_field(opts, "halfSize")`，取 `force` / `off` / 其余（含拼错）回落 `auto`；日志 `half_size=%s`，返回 JSON 加 `"halfSizeMode"` |
| `services/imageService.ets#prepareRaw` | `const halfSize = maxPixels > 0 ? 'auto' : 'off';` 拼进 opts；`rawHalfSizeNote()` 文案的阈值从「2× 预算」改成「预算」（否则 UI 说 48 MP 降、实际 24 MP 就降） |

`HalfSize::kAuto` 语义 = 「文件比预算大就先半解」；真机 24 MP 预算下 45 MP 走 4128×2752，
比旧路径少算 3/4 的像素，也少一次全尺寸 float 分配。

### 验收（宿主 `app/entry/src/main/cpp/tests/run.sh`）

新增 `test_half_size_rss()`：`--rss <mode>` 子进程模式（峰值只能一个实现一个进程量），
`peak_rss_mb_now()` 在 Windows 走 `GetProcessMemoryInfo`/`PeakWorkingSetSize`、POSIX 走 `getrusage`。

| 场景 | 全解（kOff） | 半尺寸（kAuto） | 比值 | 断言 |
| --- | --- | --- | --- | --- |
| **45.4 MP 合成 CFA**（`make_cfa(8256, 5504, 0, 1)`，预算 24 MP） | **1306.5 MB**（8256×5504，scale=1） | **461.2 MB**（4128×2752，scale=2） | **0.353** | `< 0.60` ✅ |
| **8.04 MP 真样张**（`sample-raw.dng`，强制预算 2 MP） | **221.6 MB**（3474×2314） | **71.9 MB**（1737×1157） | **0.324** | `< 0.60` ✅ |

`test_boundaries()` 也按新阈值重写：24 MP 不降 / 24 MP+1 降 / 2×24 MP 降 / 45 MP 降 /
8256×5504 降 / `kOff` 永不降 / `kForce` 必降 / `max_pixels=0` 永不降。

> 仓库没有 45 MP 真样张，所以第一档用 `decode_bayer` 直接喂 8256×5504 的合成 CFA——这不只是
> 「模拟预算」：解包、半尺寸 box、`to_linear_rgb`、缩放四条路径都是生产代码，只是省掉了 DNG 封装。

---

## §2 M2 · 16bit TIFF 写盘器改流式

### 根因

`di_writer.h:38-182` 的 `write_tiff16()` 把整张图装进 `std::vector<unsigned char> out`，
**没有 `reserve`**（同文件 `cube_text()` 在 213 行有 reserve），24 MP 就是 144 MB 且倍增扩容时
瞬时 2×（216 MB 那一刻要一次 72 MB 的拷贝）；再逐字节 `put16()` → `push_back`。
它和 M1 的病同源：**在写之前就要一份完整副本**。

### 修法

- `out` 只装 header：`out.reserve(size_t(data_offset))`（`data_offset` 在写 header 之前就由
  `value_base + vals.size()` 算定，**不需要**事后 `seekp` 回填，偏移天然正确）；
- 像素按行写：一块 `std::vector<unsigned char> line(size_t(w) * 6u)` 复用，逐行 `file.write()`，
  峰值降到「一行 strip」级（6000×4000 → 一行 36 KB）；
- 累加 `sum[c]`/`mean_code[c]` 逻辑与输出字节完全不变；`*out_bytes = out.size() + image_bytes`
  （与旧值相等，仍 144000158）。

### 验收（`engine-ohos/tests/di_encode_kernel/run.sh`）

`legacy_v0330_write_tiff16()` 保留 v0.33.0 的整帧 vector 写法作为**原文基准**，同一帧各写一次后比 sha256：

| 帧 | v0.33.0 (legacy) | v0.34.4（流式） | 结论 |
| --- | --- | --- | --- |
| 无 meta，512×256 | `5158126120948b71bc91c63345ffd3561883e0e7db420af50e63186096c2f2b5`（786590 B） | 同左 | **逐字节相同** |
| 有 meta，512×256 | `19b3d01ba5472f5c4316efe8705fa1e5cebe5823663f6c388b8882b5b199af5f`（786866 B） | 同左 | **逐字节相同** |

峰值内存（24 MP = 6000×4000，`--write-rss old|new` 各起一个进程）：

| 实现 | 峰值 RSS | 输出 |
| --- | --- | --- |
| v0.33.0（整帧 vector） | **324.9 MB** | 144000158 B |
| v0.34.4（流式） | **187.7 MB** | 144000158 B |
| 差 | **−137.2 MB（58%）** | 相同 |

剩下的 187.7 MB 是 `result.rgba16`（引擎侧那张 24 MP × 4 通道 × 2 B 的帧，192 MB）——
写盘器已经不再是峰值贡献者，这符合预期。

---

## §3 M3 · TIFF 线性语义：8bit 显示参考不能当线性，线性 DI 不能标 sRGB

### 根因（两处，方向相反）

1. **入口**：`linear_input.h:34-37` 的 `code_to_unit()` 只是 `code / max`，没有传递函数；
   `tiff16_reader.cpp:206` 又接受 `bits == 8`。于是 8bit 的**显示参考** TIFF（Photoshop 之类
   存出来的 sRGB 8bit）被当线性光送进引擎——0.5 的灰变成 0.502 线性，实际应是 0.216，
   整张图中间调整体抬亮、黑场发灰。
2. **出口**：`di_writer.h:139` 给线性 DI 打 `ColorSpace(40961) = 1`（sRGB），等于向外宣称
   「这份 16bit 数据是 sRGB 编码的」，下游按 sRGB 解就会再压一次暗部。

### 修法

**① 输入侧判定**（`linear_input.h`，纯函数，napi 与宿主单测共用一份）：

```cpp
enum class Transfer { kLinear = 0, kSrgb = 1 };
inline float srgb_eotf(float c);      // IEC 61966-2-1：0.04045 / 12.92 / 2.4 精确分段
inline Transfer transfer_of(uint32_t bits, bool has_transfer_function, uint32_t transfer_value) {
    if (bits >= 16 && has_transfer_function && transfer_value == 1) return Transfer::kLinear;
    return Transfer::kSrgb;
}
inline const char* transfer_reason(uint32_t bits, bool has_tf, uint32_t tf, bool has_icc);
inline std::vector<float> to_linear_rgb(const latent_tiff16::Image&, Transfer);
```

`to_linear_rgb(..., Transfer::kSrgb)` 先在归一化码值上套 `srgb_eotf` 再进引擎；旧的 3 参 / 1 参版本
保留为 `kLinear`（RAW 的 `mem_image` 本来就是线性，不走这条）。用精确公式而不是 gamma 2.2：
两者在暗部差 ~5%，恰好是胶片阴影最难对的地方。

**② 解码器提供判据**（`tiff16_reader.{h,cpp}`）：`Info` 加 `has_transfer_function` /
`transfer_function` / `has_icc`；tag 收集区读 `301`（TransferFunction），`34675`（ICC profile）
**只记存在**（type 7 UNDEFINED 在 `type_size()` 之前 `continue`，载荷几十 KB 不解）；
TIFF 6.0 的缺省是「未指定」而不是「线性」，所以只有明写 `301=1` 才敢说线性。

**③ 导出侧**（`di_writer.h`）：新增 `enum class Tagging : uint8_t { kLinearDi = 0, kSrgbLegacy = 1 };`，
`write_tiff16(..., Tagging tagging = Tagging::kLinearDi)`；线性档打 `ColorSpace = 0xFFFF`（未校准）
并补 `TransferFunction(301) = 1`（`kFields` 11/21 → 12/22）；`kSrgbLegacy` 保持 v0.33.0 字节。
ArkTS：`exportDiTiff(..., tagging: DiTagging = 'linear')` → `renderDigitalIntermediate(..., tagging)`
→ `renderDiTask` → `latent.renderDI(token, tiffPath, logPath, meta, tagging)`，`'srgb'` 时退回旧字节。

### 验收（`engine-ohos/tests/tiff16_reader/run.sh`，三种输入各断言一次）

```
== FR-103 输入语义：8bit sRGB / 16bit 线性 / 无标签
       8bit 无 301（显示参考）   bits= 8 301=-1 icc=0 → srgb   code 128 → 0.215861
       8bit 无 301 + ICC               bits= 8 301=-1 icc=1 → srgb   code 128 → 0.215861
       16bit + 301=1（声明线性）  bits=16 301=1  icc=0 → linear code 32768 → 0.500008
       16bit 无 301 无 ICC（无标签） bits=16 301=-1 icc=0 → srgb   code 32768 → 0.214048
       16bit 无 301 + ICC（只记存在） bits=16 301=-1 icc=1 → srgb   code 32768 → 0.214048
       16bit + 301=2（非 identity）  bits=16 301=2  icc=0 → srgb   code 32768 → 0.214048
```

每个用例断言 5 条：`301` 存在性、`301` 的值、`34675` 存在性、`transfer_of()` 的判定、
`transfer_reason()` 的依据串，再加数值判定（线性路径直接除满量程、sRGB 路径等于 `srgb_eotf(code/255)`
且 `< 0.25`——这一条正是「没被当线性」的直接证据）。

输出 TIFF 的 header hexdump（线性 DI，无 meta，242 B = 170 B header + 72 B 像素）：

```
0000: 49 49 2a 00 08 00 00 00 0c 00 00 01 04 00 01 00
0016: 00 00 04 00 00 00 01 01 04 00 01 00 00 00 03 00
0032: 00 00 02 01 03 00 03 00 00 00 9e 00 00 00 03 01
0048: 03 00 01 00 00 00 01 00 00 00 06 01 03 00 01 00
0064: 00 00 02 00 00 00 11 01 04 00 01 00 00 00 aa 00
0080: 00 00 15 01 03 00 01 00 00 00 03 00 00 00 16 01
```

读法：`49 49 2a 00` = `II*`，`08 00 00 00` = IFD0 在 8，`0c 00` = **12 个 tag**（v0.33.0 是 11，
多出来的就是 301）；`00 01`=256、`01 01`=257、`02 01`=258、`03 01`=259、`06 01`=262(=2 RGB)、
`11 01`=273、`15 01`=277、`16 01`=278、接着 279/284/**301**/339。
带 meta 时 Exif 子 IFD 的 `40961` 从 `01 00 00 00` 变成 `ff ff 00 00`（`0xFFFF` 未校准）。

---

## §4 测试数字（全部宿主，`bash …/run.sh`）

| 套件 | 命令 | 结果 |
| --- | --- | --- |
| RAW | `bash app/entry/src/main/cpp/tests/run.sh` | **`== 81 项检查，0 项失败 ==`** |
| DI 写盘 + kernel | `bash engine-ohos/tests/di_encode_kernel/run.sh` | **`== 2021 项断言，0 项失败`** |
| TIFF 解码 + 语义 | `bash engine-ohos/tests/tiff16_reader/run.sh` | **`== 结果：159 passed, 0 failed`** |

关键数字：

- **M1**：45.4 MP 合成 1306.5 → **461.2 MB（35.3%）**；8.04 MP 样张强制 2 MP 预算 221.6 → **71.9 MB（32.4%）**
- **M2**：24 MP 峰值 324.9 → **187.7 MB（58%）**；sha256 `51581261…6c2f2b5` / `19b3d01b…b199af5f` **新旧相等**
- **M3**：8bit sRGB `0.215861`、16bit 线性 `0.500008`、16bit 无标签 `0.214048`（各有断言 + 依据串）
- 既有断言无回归：`16bit TIFF header (writer) 24 checks`、`16bit TIFF EXIF tags (v0.33.0) 19 checks`、
  `65536 个 16bit 码值往返相等`、`.cube vs engine table 6 checks / 35949 lines`、
  libtiff 外部真值 6 个 fixture、`P3 纯红 clamp`、`box_downscale` 均匀性

---

## §5 门禁

`bash engine-ohos/scripts/build-hap.sh --app --rebuild-engine` → **BUILD SUCCESSFUL**（`--rebuild-engine` 已跑，引擎两套库重编）：

| 产物 | 大小 | sha256 |
| --- | --- | --- |
| `dist/LATENT-v0.34.4-arm64-unsigned.hap` | 27,129,323 B | `b387b75f13ec0a9fb7b6522ce308c48617441025bcffba24d67c1e6efeac34cd` |
| `dist/LATENT-v0.34.4-arm64-sign.hap` | 27,237,637 B | `acaa1827abb5abdad145e63c052cd84400ac4a2c75d5d7d139f9b60fb58b871d` |

- HAP 内 `.spv`：**44（期望 44）**
- `libs/arm64-v8a/liblatent.so` = 1,396,288 B
- `versionCode 3404`（`verify-release.sh` 回读确认）

| 门禁 | 结果 |
| --- | --- |
| `bash engine-ohos/scripts/verify-release.sh engine-ohos/dist/LATENT-v0.34.4-arm64-sign.hap` | **RESULT: PASS**（权限解析自检 5/5、2 项权限逐项 ok、符号 4 个齐、covers 27/27·7/7·10、rawfile 0 缺、签名验签通过、profile debug） |
| `python engine-ohos/scripts/check-invisibles.py .` | exit 0 · **没有不可见字符** |
| `python engine-ohos/scripts/check-fr-table.py` | **检查 103 个引用，问题 0 个** |

FR 表新增 **FR-103「RAW 半尺寸预算与 TIFF 线性语义」**（`doc/05-开发文档/45-FR实现对照表.md`，含 5 条实现点 +
证据列 + 脚注 9）；`doc/00-项目总览与路线图.md` 版本行 → **v0.34.4**（27,129,323 B / `b387b75f`）并加 v0.34.4 段落。

---

## §6 未验证 / 已知边界

1. **45 MP 真样张缺失**：第一档 RSS 用 `make_cfa(8256,5504)` 合成 CFA 走 `decode_bayer`，不是真 DNG 解包。
   真 45 MP RAW 的 LibRaw 半尺寸路径（含 `half_size` 的像素合并算法、X-Trans 分支）未在样张上验过。
2. **RSS 只在宿主 Windows 量过**（`PeakWorkingSetSize`）。鸿蒙侧的内存行为（ArkTS 堆与 native 堆分开计、
   系统低内存回收）未上真机；`461.2 MB` 是「Windows 峰值」，鸿蒙上的绝对值会不同，**比值**才是可迁移的结论。
3. **X-Trans 仍不做半尺寸**：`half_size_for()` 的调用点保留了 `!is_xtrans(raw)`，X-Trans 46 MP 依旧全解
   （LibRaw 对 X-Trans 的 `half_size` 支持有已知坑）。M1 的修法对它无效，这是**留着的**边界，不是漏改。
4. **ICC 不解**：`34675` 只记存在，`TransferFunction` 只认 `1`。ICC v4 里 `rTRC` 是 parametric curve 的文件
   仍按 sRGB 处理——比「当线性」错得近，但不是精确解。
5. **线性 DI 的规范写法**：`ColorSpace=0xFFFF` + `TransferFunction(301)=1` 是「未校准 + identity TRC」，
   没有内嵌 ICC，所以严格按 ICC 解的下游仍会把 `0xFFFF` 当「未定义」而回落到 sRGB 假设。
   要彻底消除歧义得嵌一个线性 sRGB ICC profile（本轮没做，`qa_tmp` 里也没有既有的 ICC 字节可复用）。
6. **导出选项只有 API 层**：`exportDiTiff(..., tagging)` 已通到 native，但 UI（`pages/S2Editor.ets` 的导出面板）
   **没加开关**——本轮禁改该文件，所以用户在界面上还选不了「显示参考」，
   默认值 `'linear'` 是唯一可达路径。这是本轮的**功能缺口**，需下一轮在 UI 补。
7. **`DiExportResult.tagging` 是新增必填字段**：`model/types.ets` 的 `DiReport` 没声明它（`model/**` 禁改），
   所以 `exportService` 写的是入参本身而不是读 `report.tagging`。若后续给 `DiReport` 加上同名字段，
   需确认二者一致。
8. **真机未验**：45 MP RAW 导入 → 半尺寸提示文案、线性 TIFF 导入的观感（本次改的是**中间调抬亮**，
   肉眼可见但需要样张对照）、线性 DI 在第三方软件（Photoshop / Capture One）里的读法，全部待上设备。
   `hdc list targets` 本机为空。
9. **`.spv` 44 与 liblatent.so 的 ABI 未做真机装载验证**：`--rebuild-engine` 已编过、符号在、`verify-app` 通过，
   但没有设备起过引擎。
10. **未跑 `--submit`**：profile 是 debug 类型（`verify-release.sh` 已提示），提审前需换 release profile 再跑一次。
11. **改动面比清单多一个文件**：除允许的 `imageService.ets` / `exportService.ets` 外，还改了
    `services/engineService.ets`（`renderDiTask` / `renderDigitalIntermediate` 两个签名加 `tagging` 参数并透传）。
    理由：`tagging` 要走 `@Concurrent` 的 worker 入口才能到 native，而它是 `exportService` 的唯一调用链，
    属于任务书里的「必要的 ArkTS 调用方」；除此以外没有第三个文件被改。

---

## 摘要（14 行）

1. v0.34.4 / 3404：修 `qa_tmp/review-v0341-round2.md` 的 C++ 三条（M1/M2/M3），不动 `upstream/**` 与三个页面。
2. **M1** 根因：`half_size_for()` 阈值是「2× 预算」，45.4 MP 在 24 MP 预算下落进全解分支，270 MB mem + 545 MB float 白算后再 `box_downscale` 丢掉。
3. M1 修法：阈值降到「1× 预算」，`params.half_size` 本来就在 `unpack()` 前设，所以改阈值即「先半解」；`allowHalfSize` 的子串匹配换成 `HalfSize{kAuto,kForce,kOff}` + `prepareRaw` 的 `halfSize` 字段（ArkTS 依 `maxPixels` 传）。
4. M1 数字：45.4 MP 合成 CFA 峰值 **1306.5 → 461.2 MB（35.3%）**；8 MP 样张强制 2 MP 预算 **221.6 → 71.9 MB（32.4%）**，两档都过 `< 60%`。
5. **M2** 根因：`write_tiff16()` 整帧进 `std::vector`（无 reserve、逐字节 push_back），24 MP=144 MB、倍增扩容瞬时 2×。
6. M2 修法：header 只占 `data_offset`（偏移预先算定，不用 seekp 回填），像素按行 `file.write`；`kFields`/tag 语义不变。
7. M2 数字：24 MP 峰值 **324.9 → 187.7 MB（58%）**，同一帧新旧输出 **sha256 逐字节相同**（`51581261…` / `19b3d01b…`）。
8. **M3** 根因：`code_to_unit()` 没有传递函数 + `tiff16_reader` 接受 8bit，于是显示参考的 sRGB 8bit 被当线性（0.5 → 0.502 而非 0.216）；同时线性 DI 打了 `ColorSpace=1`(sRGB)。
9. M3 修法：`transfer_of()` 只在「16bit + `301=1`」认线性，其余走 `srgb_eotf`；`34675` 只记存在；DI 打 `ColorSpace=0xFFFF` + `301=1`，导出参数给「线性/显示参考」（`Tagging::kSrgbLegacy` 保住旧字节）。
10. M3 数字：8bit `128 → 0.215861`、16bit 无标签 `32768 → 0.214048`、16bit+301=1 `32768 → 0.500008`；header `0c 00` = 12 tag。
11. 测试：`cpp/tests` **81 项 / 0 失败**、`di_encode_kernel` **2021 项 / 0 失败**、`tiff16_reader` **159/0 失败**；既有 header/EXIF/cube/65536 往返断言无回归。
12. 构建：`build-hap.sh --app --rebuild-engine` 通过，unsigned 27,129,323 B（`b387b75f`）、signed 27,237,637 B（`acaa1827`）、`.spv` **44**、liblatent.so 1,396,288 B。
13. 门禁：`verify-release.sh` **RESULT: PASS**、`check-invisibles.py` 0、`check-fr-table.py` 103 引用 0 问题；FR-103 已入表，`doc/00` 版本行 → v0.34.4。
14. 未验证：45 MP 真样张与鸿蒙侧 RSS、X-Trans 仍全解、ICC 不解、导出「显示参考」的 UI 开关（`S2Editor.ets` 禁改）与真机观感。
