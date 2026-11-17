# 40 · 胶片边框与日期背印的 App 侧接入计划（M7-UI / Stage G）

> 引擎侧：`doc/05-开发文档/19`（A/B/C/D/E/F 六阶段）+ `20/23/25/28/32/34/39` 七份落地记录。
> 本文只谈 **App 侧**：`overscan_*` 14 个字段 + `date_imprint_*` 11 个字段怎么进界面、画幅比怎么处理、什么时候放开。
> 状态：**设计与计划（未实现）**。

## 0 三条硬事实（决定 UI 形状）

| 事实 | 证据 | 后果 |
|---|---|---|
| 所有字段都是 **SHOOT 层** | `src/core/params.cpp:151-190` 全部 `B/S/F/I, SHOOT` | 改任一项 = **重建负片**（2.3 s），不是重印（348 ms）。UI 必须用「重建」话术与撤销分级（`design/03` D7） |
| 开启边框要求画面已经是片门形状 | `overscan.cpp:530` `overscan: a W x H frame is not the <fmt> gate's shape (a x b); crop the picture to the gate first`（`|ratio-1| > 0.05` 即拒） | 用户选 6×6 而照片是 3:2 时，**必须先把照片裁成 1:1**，否则 `spk_open` 直接报错 |
| 画布是 float32 三通道 | `src/pipeline/image.hpp:27` `bytes() = w*h*c*4` | 24 MP 画布 ≈ 300 MB，叠加负片/中间缓冲可能 > 1 GB → **边框只承诺到 12 MP**（同 `doc/19` R2） |

`kFormats[]`（`overscan.cpp:113-133`）的画幅比（across : along）：

| 格式名 | 片门 mm | 比例 | 备注 |
|---|---|---|---|
| `135` | 24.3 × 36.25 | 1.492 | 默认 |
| `135_half` | 24.0 × 18.0 | 0.750 | 竖构图；`overscan_pair` 只允许这一种（`:522`） |
| `120_645` | 56 × 41.5 | 1.349 | |
| `120_6x6` | 56 × 56 | 1.000 | |
| `120_6x7` | 56 × 69.5 | 1.241 | |
| `120_6x8` | 56 × 76 | 1.357 | |
| `120_6x9` | 56 × 84 | 1.500 | |
| `135_xpan` | 24 × 65 | 2.708 | |
| `120_6x12` | 56 × 112 | 2.000 | |
| `120_6x17` | 56 × 168 | 3.000 | |

（引擎里 `vertical` 由实际像素尺寸反推，所以**横竖都能用同一比例**：只要 `w:h` 或 `h:w` 等于比例即可，`overscan.cpp:543-547`。）

## 1 决策：开启边框 = 自动居中裁到片门比例

**方案 A（采用）**：用户点开「胶片边框」并选画幅时，App 把当前照片**居中裁切**到该比例（`min(w, h*ratio)` / `min(h, w/ratio)`），并把裁切作为**一次 SHOOT 修改**进撤销栈（撤销即恢复原图与关闭边框）。

- 理由 1：不裁就报错，报错信息是英文引擎串（`crop the picture to the gate first`），不该出现在成品 UI 里。
- 理由 2：胶片模拟本来就该是「片门决定构图」，裁切是这个产品的正确行为，不是损失。
- 理由 3：可逆 —— 撤销栈 + 「关闭边框」都会还原，不写回源文件（项目里存 `source.jpg` 原样）。
- 代价：与 M4 的「不做用户裁切工具」不冲突（那是自由裁切），但需要在文档里写清两者的区别。

**方案 B（否决）**：只允许「照片比例已匹配」时才让开关有效 —— 用户拿到一张 3:2 却想用 6×6 时无能为力，等于功能废掉一半。

## 2 界面位置

放在 **前期 Tab** 的第四组（现有三组：颗粒 / 光晕 / 耦合），新增两组：

```
前期 · SHOOT 层
├─ 颗粒            [开关] ▸ 数量 / 分层
├─ 光晕            [开关] ▸ 数量 / 提升(仅电影负片)
├─ 耦合            [开关] ▸ 数量
├─ 宽容度          [开关] ▸ 高光 / 阴影 / 滚降
├─ 胶片边框  实验性 [开关] ▸ 画幅 / 孔 / 漏光 / 雾化 / 片边字
└─ 日期背印  实验性 [开关] ▸ 文本 / 样式 / 位置
```

- 两组默认**收起**，标题右侧带 `实验性` 小徽章（`textTertiary`，不抢琥珀）。
- 两组都受设置页 `实验性功能` 总开关控制（默认关）；关着时这两组**不渲染**（不是置灰 —— 未验证的功能不该出现在默认路径上）。
- 展开后第一行是**说明行**（`textTertiary`，12sp）：`胶片边框：按片门比例居中裁切照片 · 重建 +2.3 s`。

## 3 字段与控件映射

### 3.1 胶片边框（`overscan_*`）

| 字段 | 控件 | 值域 | 默认 | 说明 |
|---|---|---|---|---|
| `overscan_active` | 开关 | — | `false` | 打开时执行 §1 的裁切 |
| `overscan_format` | 分段/下拉（10 项） | `kFormatNames` | `"135"` | 切换即重新裁切 + 重建 |
| `overscan_holes` | 二选一 chip | `white` / `black` | `white` | 「孔是白的」= 扫描透光；`black` = 印相纸上看孔 |
| `overscan_leaks` | 滑杆 | 0 – 4 | 0 | 漏光强度 |
| `overscan_fog` | 滑杆 | 0 – 4 | 1.0 | 雾化（片基灰雾） |
| `overscan_edge_text` | 文本框（限 16 字符、ASCII） | — | 胶片短名 | **非 ASCII 走点阵回退**（`doc/19` R9），输入框旁提示「仅英文数字」 |
| `overscan_gate` | 不暴露 | `auto` | `auto` | 片门形状由格式族决定，用户不需要选 |
| `overscan_carrier` | 不暴露（v1） | `none` | `none` | 扫描仪托架黑边，属扫描视图；留到 v1.2 |
| `overscan_pair` | 不暴露（v1） | `false` | `false` | 半格对画，只有 `135_half` 可用；v1.2 |
| `overscan_frame_number` | 数字步进 | 0 – 99 | 0 | 片边帧号；0 = 由 `frame_seed` 抽取 |
| `overscan_camera_seed` / `frame_seed` | 「换一组随机」按钮 | 0 – 2^31 | 随机 | 两个种子一起换，给「同一张照片不同颗粒/字码」 |

### 3.2 日期背印（`date_imprint_*`）

| 字段 | 控件 | 值域 | 默认 |
|---|---|---|---|
| `date_imprint_active` | 开关 | — | `false` |
| `date_imprint_text` | 文本框（限 24 字符） | — | 空 → 用拍摄日期 `'YY MM DD` |
| `date_imprint_style` | 二选一 | `lcd` / `led`（按上游枚举） | `lcd` |
| `date_imprint_corner` | 四象限 | `bl`/`br`/`tl`/`tr` | `br` |
| `date_imprint_exposure_ev` | 滑杆 | −2 … +8 | 3.5 |
| `date_imprint_size` | 滑杆 | 0.4 … 3.0 | 1.0 |
| `date_imprint_inset_x` / `_y` | 不暴露（v1） | 0 … 30 | 3.0 / 2.4 |
| `date_imprint_placement` | 不暴露（v1） | `frame` | `frame` |
| `date_imprint_text_b` / `data_text` | 不暴露（v1.2，半格对画/拍摄数据） | — | — |

**不暴露的理由**：`placement` 是 `frame / rebate / data / 120` 四值，后三者依赖边框画布（`rebate` 还依赖 `overscan_active`，否则上游会报 `date_imprint: placement 'rebate' requires overscan`）。v1 只做 `frame`（印在画面内角），信息量够、组合最少。

## 4 与引擎的交互契约

1. 开启边框时必须**先裁后开**：`overscan_active=true` 与新的 `prepared.width/height` 必须在**同一次** `openSession` 里生效，否则引擎按旧尺寸校验失败。
2. 错误透传：若引擎仍返回 `overscan: ...`，UI 显示中文摘要 + 完整英文串（可复制），不要静默吞掉。
3. 能力探测：`capabilities.unsupported_features` 里出现 `overscan` / `date_imprint` 时，这两组连入口都不给（说明装的是没打补丁的引擎）。
4. 像素上限：开启边框后若 `sourcePixels > 12 MP`，**先缩到 12 MP** 并提示「边框上限 12 MP」（依据 `doc/19` R2：24 MP 画布 ≈ 300 MB）。这是唯一允许的静默降采样，且必须提示。

## 5 实施拆分（每步可独立构建与回滚）

| 步 | 内容 | 依赖 | 验收 |
|---|---|---|---|
| G1 | `model/frameParams.ets`（14+11 字段常量、`NEUTRAL`、`normalize`、`delta`） | 无 | 单测式自检：默认值 delta 为空 |
| G2 | `services/imageService.ets` 加 `cropToRatio(prepared, ratio)`（居中裁、偶数边） | G1 | 宿主不可测；模拟器用 mock 图看尺寸 |
| G3 | `ShootPanel` 加两组（开关 + 基础控件），受 `实验性功能` 总开关控制 | G1/G2 | 截图 |
| G4 | `EditorVM` 接线：`frameParams` 进 `shootJson`/`shootDelta`/`normalizeShoot`，切换画幅触发裁切 + 重建 | G3 | 模拟器日志出现 `open 135 ... crop` |
| G5 | 设置页 `实验性功能` 总开关 + 关于页说明 | G3 | 截图 |
| G6 | 12 MP 上限与提示 | G4 | 日志 `frame: downscaled to 12 MP for overscan` |

## 6 风险与判据

| # | 风险 | 判据 / 缓解 |
|---|---|---|
| G-R1 | 裁切后用户找不到「原图」 | 撤销栈可回退；项目源文件永不覆写 |
| G-R2 | 画布内存 300 MB+ 导致 OOM（12 MP 也 ≈ 144 MB + 负片） | 12 MP 上限 + 真机 `pool` 读数必须 < 1 GB |
| G-R3 | 每组换画幅都要重建 2.3 s，来回切换很慢 | 画幅选择器**选完不立刻重建**，等用户松开/点确认（一次） |
| G-R4 | 字体缺失时片边字变方块 | `ovs_text_ready()` 为 false 时 UI 提示「字体未就绪，片边字改为点阵」 |
| G-R5 | `135_half` 竖构图让布局错位 | 画布 Contain + `design/06` 的 46% 上限已覆盖 |

## 7 未决问题（需要用户拍板）

1. **开启边框的裁切是否要二次确认？**（我的建议：不确认，但要能一眼撤销，且提示「已裁到 3:2」）
2. **`实验性功能` 总开关放设置页还是放这两组内部各一个？**（建议：设置页一个总开关，组内只显示徽章）
3. **v1 是否要 `overscan_pair`（半格对画）？**（建议：不要，等边框主体在真机验过）
