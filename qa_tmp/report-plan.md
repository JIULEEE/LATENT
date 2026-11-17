# 规划文档子代理 · 交付报告

时间：2026-11-05 · 范围：只写 `design/` 与 `doc/`，未改 `app/`、`engine-ohos/` 任何代码。

## 改动清单

| 文件 | 类型 | 新增行 | 说明 |
|---|---|---:|---|
| `design/11-v1.1-v2-规划.md` | 新建 | **128** | §1 一页结论（四类：现在能做 / 要移植 kernel / 要重写 / 不做）；§2 里程碑表 M1–M7（覆盖 FR / 依赖 / 人日 / 交付物 / 验收口径 / 状态）；§3 每个里程碑可测验收口径；§4 风险表 R1–R10（每条带 `path:line`）；§5 不做清单 N1–N8 |
| `doc/03-PRD-需求文档.md` | 追加 | **+17**（含分隔空行 +18） | 文末新增 `### 8.5 v1.1 / v2 里程碑拆分`，紧接 §8.4；与 A 同构的表 + 「以 `design/11-v1.1-v2-规划.md` 为准」；未改任何已有 FR 正文 |
| `doc/05-开发文档/45-FR实现对照表.md` | 修改 | **+15**（1 行改写 + 新节 14 行） | 修正原「FR-14 ~ FR-20 留作 v1.2，尚未定义」的过期说法（改为指向 PRD §8.5 / design/11）；新增「后续版本」表：FR-14 ⬜M4、FR-15 ⬜M5、FR-16 🟡M3、FR-19 ⬜M7、FR-20 ⬜M6、**FR-57 21 支 v1.1 胶片开放 ⬜M2**（每行含缺口位置与离线证据） |
| `doc/00-项目总览与路线图.md` | 修改 | **+14**（新节）+ 1 行替换 | §4.2「v1.1 / v2 路线图（七个里程碑）」一里程碑一行、带人日与合计（M1–M6 15–20 + M7 23–35 = **38–55** 人日），链接 `design/11-v1.1-v2-规划.md`；文档地图的 `design/` 条目补上 `11-v1.1-v2-规划.md` |

合计新增约 **174 行**。

## 关键结论（写进 design/11）

1. **M1 是硬前置**：`engine-ohos/build-verify/x86_64/` 预编译库是 2026-11-02 的，二进制里没有 `spk_mask_reduce` / `spk_overscan_canvas`，而 app 链接的正是它（`app/entry/src/main/cpp/CMakeLists.txt:16-41`）。不重编，模拟器上验 v1.1 全是假信号。
2. **纯 UI/数据即可交付的只有 3 件**：21 支胶片（M2，0.5 人日）、`contrast_mask_scale` 滑杆（M3，0.5 人日）、`marketData.ets:96,101` 文案修正。21 支只改 `available` **无效**——5 处遍历只走 `MVP_FILMS`（`pages/S2Editor.ets:2005-2006`/`:2309-2311`、`pages/S1Home.ets:703`、`model/materials.ets:275,284`）。
3. **只需补 kernel 的是 FR-14 / FR-15**：`spk_scene_latitude`（`src/pipeline/scene_latitude.cpp:65`）与 `spk_di_encode`（`src/pipeline/pipeline.cpp:1677`）都有派发点、缺 `kKernels[]` 条目 → `vulkan_gpu.cpp:511-512` 报 `Vulkan kernel not ported`。FR-16 的两个 mask kernel 已经齐（`vulkan_gpu.cpp:94-95`），只差滑杆。
4. **要重写的是 FR-19 / FR-20**：C ABI 只有整帧 `spk_render`/`spk_reprint`（`spk_engine.h:246-247`，无 region/tile/roi/offset）；16bit 被入口 `/255.0f` 拍成 8bit（`napi_init.cpp:296-306`）+ Image Kit 固定 `RGBA_8888`（`imageService.ets:66`）。
5. **M7 单列**：23–35 人日，契约改动（新增 `spk_render_region`），期间不接受并行引擎改动。

## 校验

- `python engine-ohos/scripts/check-fr-table.py` → `检查 47 个引用，问题 0 个`
- `python engine-ohos/scripts/check-invisibles.py .` → 0 问题
- 新/改表格列数一致性自查：本代理新增的表格全部齐列；`doc/00:79-80`、`doc/03:378`、`doc/05:117` 存在**既有**的单元格内含未转义 `|`（历史遗留，未在本次范围内改动）。

## 未做 / 留给代码侧

- M2 的 `materials.ets` 迁移、M3 滑杆、M4/M5 kernel 移植、M6 解码器抽取、M7 契约——均在 `design/11` 有验收口径，代码由另一子代理负责。
- R9：`kodak_2383`/`2393` 的 `info.stage = "printing"` 当 film_stock 用时画面语义未真机确认，已列为 M2 的一个真机用例，不是阻塞项。
