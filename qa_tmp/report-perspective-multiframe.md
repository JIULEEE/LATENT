# 简报 · 透视与多帧（只读规划 · 2026-11-09）

方案全文：`doc/05-开发文档/155-透视与多帧方案.md`（12.0 KB）。**未改代码、未构建**。

## 裁决（一页）

| 项 | 值不值得 | 先做哪档 | 人日 |
|---|---|---|---|
| A 透视/梯形 | 值得，但排在 FR-107 之后 | **引擎档 A2**（引擎键+kernel + 应用侧自动内接裁切） | S1 1.5–2；全量 8–10 |
| B 多帧选片 | 值得 | **先做对比选片**，RAW WB 重解码后置 | 2–3；WB 另 3–4 |

## 关键依据
- 几何九键 `src/core/params.cpp:61-68`、`src/core/params.hpp:372-382`；kernel 在 `pipeline.cpp:645-708`（Metal `nodes.metal:307`，Vulkan `spk_geometry_resample_df.comp`，注册 `vulkan_gpu.cpp:91`）。
- **不能放应用侧**三条硬证据：`imageService.ets:304` 8bit 源只有 rgba（会 sRGB 域量化）；`pipeline.cpp:661`/`:670-675` 输入尺寸一变，颗粒 µm 尺度与 `overscan.cpp:535-538` 片门±5% 同形全被牵动；`pairCompose.ets:99-101` 对 nativeToken 直接 null（16bit 链卡死）。
- 引擎档之所以干净：warp **不改输出尺寸**，黑角交给已有 `geometry_crop_*` 裁掉 → 计量/颗粒/边框零改动，`pipeline.cpp:670-675` 注释已声明「裁切换的是片门里放什么」。
- 必须改的应用侧缓存键：`EditorVM.ets:4675-4683` `geoSourceKeyOf()` 只含 8 项，要补透视 8 值。
- B：**只有 JPEG 存了拍摄时间**（`exifReader.ets:20-21`、`S1Home.ets:1161`），TIFF/RAW 不写（`S1Home.ets:1176-1180`），`ProjectMeta`/`ProbeInfo` 均无时间字段 → 分组需 3 处元数据小改（LibRaw `other.timestamp`、TIFF 306、`metaOf` 加 `shotAt`）；不新增冷启动 IO。
- B 性能：`thumb.jpg` 480 长边（`projectStore.ets:41`），4 格 ≈3.7MB；**禁止**用 `preview.jpg`（1600 长边 7.7MB/张）。
- B-WB 有现成交互：Android `MainActivity.java:3167-3196`、`:3590-3650`；本仓钩子是 `raw_source.cpp:231` 的 `use_camera_wb=1` → 改 `params.user_mul[4]`（同文件 55-70 段）。

## 必须先跑的实验（阻断项）
E5 `Image.transform(matrix4x4)` 真机是否真透视（非平行四边形）→ 决定拖动预览走客户端还是 480px 引擎预览。
E2 8bit 源 rgba8 warp 是否出 code 台阶 → 若出了，A1 方案永久否决。
E4 ±15° 内接面积损失 >35% → A 功能砍。
E8 RAW/TIFF 时间戳在 ≥2 机型可读 → 否则 B 分组退化为「同批导入」。

## 建议排期
0 修 FR-107（0.5–1）→ 1 B 选片（2–3，可与 2 并行）→ 2 A 引擎 S1（1.5–2）→ 3 A UI（3–4）→ 4 B WB（3–4）。
