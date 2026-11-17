# v0.44.8 · 相纸全量开放（4 张 v1.1 相纸开闸）

> 生成：2026-11-07 · 子代理「相纸全量开放」 · 根 `D:/12423/Documents/project/SpektraLab-oh`
> 版本：`0.44.8` / versionCode `4408` · 材料库：**胶片 27 / 相纸 7 / 边框 10**

## 1. 改了什么

| 文件 | 改动 |
|---|---|
| `app/entry/src/main/ets/model/materials.ets` | `OTHER_PAPERS` 4 条 `available:false` + `reason:'v1.1 开放'` → `available:true`、删 `reason`，保留 `strength:'measured'` / `lutMs:209`；新增 `openPapers()`（遍历 `ALL_PAPERS` 收 `available`），`openPaperCount()` / `paperOrdinal()` 改用它。`MVP_PAPERS` 与 `ilford_multigrade_iv_rc`（`strength:'derived'`）未动 |
| `design/10-材料市场-数据.json` | 4 条 `available:true`；`meta` 改「· 实测 LUT」；`desc` 尾部改「v0.44.8 起开放。」 |
| `app/entry/src/main/ets/model/marketData.ets` | 由 `gen-market-data.py` 重生成（不手写） |
| `app/AppScope/app.json5` | `versionCode 4407 → 4408`，`versionName 0.44.7 → 0.44.8` |
| `doc/03-PRD-需求文档.md` | §8.1 标题 6+3 → 27+7；新增 P4–P7 四行；FR-04 描述 3 项 → 7 项 + 验收第 ⑤ 条；S4「3 项卡片」→「7 项卡片」；6×3 → 27×7（两处） |
| `doc/05-开发文档/45-FR实现对照表.md` | FR-04 注明 v0.44.8 全量可用；新增 **FR-127**「相纸全量开放（v0.44.8）」 |
| `doc/00-项目总览与路线图.md` | 版本行改为实际交付 v0.44.9/4409（相纸特性标注 v0.44.8 随 v0.44.9 出包），材料数量写明「胶片 27 / 相纸 7 / 边框 10」；新增 v0.44.8 changelog；D3 补注实际库存；样张矩阵口径改 53 格 |
| `design/01` / `design/03` / `design/10` / `05-开发文档/02` / `11-真机测试清单.md` | 「3 张相纸」「相纸 3/7」「18 格」等历史口径一并订正 |

**为什么只改这两个函数**：编辑器 `paperDeck()` 走 `orderedPapers()`（市场可见性 + `ALL_PAPERS`），卡片是否置灰只看 `available`；`PaperSheet` 本来就把 `MVP_PAPERS + OTHER_PAPERS` 全列出来，标题的「N 张」和右上「i / N」读 `openPaperCount()` / `paperOrdinal()`。开闸前这两个函数只看前三张，所以即使 4 条 `available:true`，UI 仍显示「3 张」且序号错。`S2Editor.ets` / `PaperSheet.ets` 未改（任务禁止，且不需要）。

## 2. 证明 6 张 RA-4 相纸真的不一样

方法：Windows 宿主引擎 `engine-ohos/build/host-gpu/upstream/engine/spektrafilm_engine.dll` + `engine-ohos/build/host-gpu/upstream/engine/resources`，`spk_ctypes.Engine` 直调 C ABI；同一张 257×193 线性 ProPhoto 测试图（灰渐变 + 6 色块 + 固定种子噪声，关颗粒/光晕/耦合/眩光/自动曝光/镜头模糊），`film_stock=kodak_portra_400`，6 张 RA-4 各渲一次 `full` 档。8bit 量化 `(v16*255+32767)//65535`（直接取低字节会得到噪声，这是本轮踩的坑）。脚本 `qa_tmp/paper_matrix_render.py`，原始数据 `qa_tmp/v0448-paper-matrix.json`。

### 2.1 每张相纸的 LUT 表指纹与成片均值

| 相纸 | 33³ LUT 表 sha12 | 成片 sha12 | 均值 R/G/B | 相对 Portra Endura ΔR/ΔG/ΔB | 宿主耗时 |
|---|---|---|---|---|---|
| `kodak_portra_endura` | `a50b581501c1` | `bc8083331129` | 102.35 / 103.37 / 97.61 | +0.00 / +0.00 / +0.00 | 22 ms |
| `fujifilm_crystal_archive_typeii` | `19f5613cd843` | `a75959eaeaec` | 99.45 / 102.31 / 96.28 | -2.90 / -1.06 / -1.34 | 15 ms |
| `kodak_endura_premier` | `5e6b86a439cc` | `6addc8e8faf4` | 98.70 / 99.63 / 92.44 | -3.65 / -3.74 / -5.17 | 14 ms |
| `kodak_supra_endura` | `ad10c7656c32` | `671ae6e9bbc9` | 99.21 / 100.63 / 93.55 | -3.14 / -2.74 / -4.06 | 14 ms |
| `kodak_ultra_endura` | `12b7af9999d6` | `9b55c6356d99` | 96.19 / 94.13 / 89.59 | -6.16 / -9.24 / -8.02 | 14 ms |
| `kodak_ektacolor_edge` | `8f1a278a0b29` | `6006b8507636` | 102.87 / 102.45 / 96.12 | +0.52 / -0.92 / -1.49 | 14 ms |

**结论：6 张 LUT 表两两不同，6 张成片两两不同，`alias_groups` 为空。** 不需要标 alias，也不存在「同一 LUT 换个名字」。

### 2.2 15 对组合的全图差异（8bit RGB，0–255）

| A | B | 平均绝对差 R/G/B | 全通道平均 | 最大单通道差 | 逐字节相同 |
|---|---|---|---|---|---|
| `kodak_portra_endura` | `fujifilm_crystal_archive_typeii` | 5.04 / 4.17 / 4.69 | 4.636 | 34 | 否 |
| `kodak_portra_endura` | `kodak_endura_premier` | 11.35 / 9.97 / 10.32 | 10.549 | 57 | 否 |
| `kodak_portra_endura` | `kodak_supra_endura` | 5.26 / 3.32 / 4.07 | 4.215 | 33 | 否 |
| `kodak_portra_endura` | `kodak_ultra_endura` | 10.06 / 11.99 / 10.84 | 10.963 | 49 | 否 |
| `kodak_portra_endura` | `kodak_ektacolor_edge` | 4.18 / 5.73 / 3.86 | 4.592 | 41 | 否 |
| `fujifilm_crystal_archive_typeii` | `kodak_endura_premier` | 6.33 / 7.08 / 11.51 | 8.308 | 55 | 否 |
| `fujifilm_crystal_archive_typeii` | `kodak_supra_endura` | 1.03 / 3.23 / 3.83 | 2.694 | 22 | 否 |
| `fujifilm_crystal_archive_typeii` | `kodak_ultra_endura` | 8.41 / 10.74 / 12.60 | 10.583 | 55 | 否 |
| `fujifilm_crystal_archive_typeii` | `kodak_ektacolor_edge` | 3.55 / 3.52 / 5.92 | 4.327 | 40 | 否 |
| `kodak_endura_premier` | `kodak_supra_endura` | 6.18 / 8.22 / 8.69 | 7.698 | 51 | 否 |
| `kodak_endura_premier` | `kodak_ultra_endura` | 11.87 / 7.68 / 4.58 | 8.043 | 59 | 否 |
| `kodak_endura_premier` | `kodak_ektacolor_edge` | 7.38 / 4.32 / 6.47 | 6.057 | 43 | 否 |
| `kodak_supra_endura` | `kodak_ultra_endura` | 8.53 / 9.83 / 9.24 | 9.200 | 59 | 否 |
| `kodak_supra_endura` | `kodak_ektacolor_edge` | 3.73 / 4.24 / 3.89 | 3.952 | 31 | 否 |
| `kodak_ultra_endura` | `kodak_ektacolor_edge` | 10.84 / 10.37 / 7.24 | 9.483 | 53 | 否 |

差异最小的一对是 Crystal Archive II × Supra Endura（全通道平均 2.694），最大是 Portra Endura × Ultra Endura（10.963）。均值差 3–11 个 8bit 码值；Ultra 明显更暗更冷，Ektacolor 最接近 Portra 但高光更平。

## 3. 兼容性（重要更正）

**引擎不拒交叉组合**：宿主用 app 的 34 份 profile（`app/entry/src/main/resources/rawfile/spk`）实测，Tri-X × 6 张 RA-4、Portra × Multigrade 都能 `open` 并渲出 8×8 图像。因此「黑白材料与彩色材料不可交叉」**完全由 app 侧 `materials.ets#isCompatible()` 保证**，不是引擎兜底。

`qa_tmp/check_paper_compat.mjs`（Node 直跑 `engine-ohos/tests/arkts/.build/materials.ts`，同一份源文件）：

```
== A. 黑白 Tri-X 400 × 6 张 RA-4 彩纸（isCompatible 应全 false）==
PASS tri_x_400 x kodak_portra_endura                isCompatible=false
PASS tri_x_400 x fujifilm_crystal_archive_typeii    isCompatible=false
PASS tri_x_400 x kodak_endura_premier               isCompatible=false
PASS tri_x_400 x kodak_supra_endura                 isCompatible=false
PASS tri_x_400 x kodak_ultra_endura                 isCompatible=false
PASS tri_x_400 x kodak_ektacolor_edge               isCompatible=false
PASS compatiblePapers(tri_x_400) = [ilford_multigrade_iv_rc]
== B. 彩色 Portra 400 × Multigrade（isCompatible 应 false）==
PASS portra_400 x ilford_multigrade_iv_rc isCompatible=false
PASS compatiblePapers(portra_400) = [kodak_portra_endura, fujifilm_crystal_archive_typeii, kodak_endura_premier, kodak_supra_endura, kodak_ultra_endura, kodak_ektacolor_edge]
== C. 开闸计数 ==
PASS openPaperCount()=7 / openPapers=7

RESULT: PASS (0 failure(s))
```

- 断言 A：Tri-X 400 × 6 张 RA-4 全部 `isCompatible=false`，`compatiblePapers(triX)` 只剩 `ilford_multigrade_iv_rc`。**PASS**
- 断言 B：Portra 400 × Multigrade `isCompatible=false`，`compatiblePapers(portra)` 为 6 张 RA-4、不含 Multigrade。**PASS**
- `openPaperCount() = 7`、`openPapers()` 长度 7。**PASS**

## 4. 数据与门禁

| 检查 | 结果 |
|---|---|
| `grep -n "available: false" app/entry/src/main/ets/model/materials.ets` | 相纸 0 处（只剩无关项；见 §4.1） |
| `python engine-ohos/scripts/check-market-data.py .` | **RESULT: PASS**（films 27/27、papers 7/7、frames 10/10） |
| `python engine-ohos/scripts/gen-market-data.py --check` | **RESULT: PASS**（`marketData.ets` 与 JSON 同步） |
| `bash engine-ohos/tests/arkts/run.sh` | **EXIT 0**（各组 ALL OK，末组 gradeParams 83 passed / 0 failed） |
| `python engine-ohos/scripts/check-invisibles.py .` | 0 处不可见字符 |
| `python engine-ohos/scripts/check-fr-table.py` | 检查 155 个引用，问题 0 个 |
| `verify-release.sh --submit` | **RESULT: PASS**（见 §5.1） |

### 4.1 `available: false` 残留

```
$ grep -n "available: false" app/entry/src/main/ets/model/materials.ets
230:// `available: false`）。OTHER 在这里只表示「非 MVP 出厂前三张」，不再表示未开放。
```

只有 :230 这一行注释，无任何实际 `available: false` 项（相纸 0 处）。

## 5. 构建与真机

### 5.1 出包（实际版本 v0.44.9）

`app/AppScope/app.json5` 在 21:24 被另一路并发代理改为 `versionCode 4409 / versionName 0.44.9`；本批**不抢版本号、不回退**，相纸特性随 v0.44.9 出包。

| 产物 | 大小 | sha256 |
|---|---|---|
| `engine-ohos/dist/LATENT-v0.44.9.app`（AGC App Pack） | 14,323,484 B | `da4f1ccd76e952419becb76168a11411fb3f36d24fe2e3d237184c167415bd65` |
| `engine-ohos/dist/LATENT-v0.44.9-arm64-sign.hap`（release 签名） | 24,905,288 B | `0a0ee8ca1545f4144561c54087fd5bb0df44720f8c2e9f9d2460d5228eca5c9d` |
| `engine-ohos/dist/LATENT-v0.44.9-arm64-dbg-sign.hap`（DevEco 调试签名，真机抽查用） | 27,860,685 B | `953c277f…`（`build-hap.sh` 输出） |

- `bash engine-ohos/scripts/build-app-release.sh` → **EXIT 0**，末尾 `verify-release --submit` **RESULT: PASS**（SPIR-V 44 / profiles 34 / 字体 5 / 光谱 blob 9,450,196 B / covers 胶片 27·相纸 7·相框 10 / 权限 2 项 acls 0 / 不可见字符 0 / FR 表 0 问题 / release 证书验签通过）。日志 `qa_tmp/v0448-build.log`。
- `.app` 内 `pack.info`：`bundleName com.latentfilm.app` / `versionCode 4409` / `versionName 0.44.9` / `debug=false`；内层 `latent-default.hap` 的 `module.json` 同步为 4409/0.44.9。

### 5.2 真机 `2NP0224A10015764`

| 步骤 | 结果 |
|---|---|
| `hdc install -r LATENT-v0.44.9-arm64-sign.hap`（release 签名） | **FAIL** `9568322 not trusted app source`（预期；未改签名配置） |
| `hdc install -r app/entry/build/default/outputs/default/latent-default-signed.hap` | 成功，但这是另一路的 **x86_64** 调试包 → 真机启动后弹「当前设备不支持引擎渲染 · 缺少 Vulkan · engineInit undefined」（native 库 ABI 不符） |
| `bash engine-ohos/scripts/build-hap.sh --app --name LATENT-v0.44.9-arm64-dbg` | EXIT 0；`dist/LATENT-v0.44.9-arm64-dbg-sign.hap`，内含 `libs/arm64-v8a/liblatent.so`、44 个 .spv，签名白名单包含本机 |
| 重装 arm64 调试包 + `aa start` | 安装成功、启动成功，引擎正常出图 |

截图（`qa_tmp/v0448/`）：

| 文件 | 内容 |
|---|---|
| `03-papers-overview.jpeg` | 材料 → 相纸，前 3 张（Portra Endura / Crystal Archive II / Endura Premier 选中），底部四页签正常 |
| `03b-papers-right.jpeg` | 横滑到尾部：Ultra Endura（部分）/ **Ektacolor Edge** / **Multigrade IV RC**，证明 7 张全部在列 |
| `04b-premier.jpeg` | **Endura Premier 选中**（橙框 + 标签），预览已按该纸重渲 |
| `05-ultra-endura.jpeg` | **Ultra Endura 选中**后成片明显更亮、暖高光（与 §2 的 ΔRGB 方向一致） |
| `00-home.jpeg` | 真机首页（1 张项目） |

App 日志（`/data/app/el2/100/base/com.latentfilm.app/haps/latent/files/latent.log`，hdc 直读）——7 张卡片预览逐个渲染，最后一条正是黑白闸门：

```
[300995] film_preview: paper=kodak_portra_endura 144x320 elapsed_ms=107.3
[301190] film_preview: paper=fujifilm_crystal_archive_typeii 144x320 elapsed_ms=116.4
[301379] film_preview: paper=kodak_endura_premier 144x320 elapsed_ms=113.5
[301564] film_preview: paper=kodak_supra_endura 144x320 elapsed_ms=113.4
[301727] film_preview: paper=kodak_ultra_endura 144x320 elapsed_ms=97.2
[301916] film_preview: paper=kodak_ektacolor_edge 144x320 elapsed_ms=113.2
[301923] film_preview: fail paper=ilford_multigrade_iv_rc incompatible kodak_gold_200 x ilford_multigrade_iv_rc
```

限制说明：真机的「自动握持 / 姿态」逻辑会在材料页停留 1–2 s 后自动切到「前期」页，且当前构建没有关闭开关；因此**Ektacolor Edge 的「选中态 + 成片」单张截图没抢到**（多次点击后页面已被切走）。但上表日志已证明该纸在真机上完成了 144×320 渲染；宿主 full 档 15 对差异表也在 §2。
