# 文档校正报告 · v0.44.2（FR-20b / 真机待验汇总 / 邀测清单 / 路线图 / §15.35）

> 2026-11-07 · 只改文档，未碰任何代码与构建。门禁：`check-fr-table.py` 150 引用 0 问题（exit 0）；`check-invisibles.py .` exit 0。

## 1 改了什么（5 个文件 + 1 个脚本）

| 文件 | 改动 | 校验 |
|---|---|---|
| `doc/05-开发文档/45-FR实现对照表.md` | FR-20b 行整行重写（⬜→✅）；第 62 行拆行说明同步；文末新增「真机待验汇总」小节（79 行 🟡 归类计数） | `check-fr-table` 0 问题 |
| `doc/00-项目总览与路线图.md` | 版本行 v0.44.1 → v0.44.2，补「M1–M7 全部交付；剩余为真机验证与上架流程」 | 人工核对第 3 行 |
| `doc/05-开发文档/109-邀测提交清单.md` | **新建**（10 节，AGC 侧可勾选） | 文件存在、无不可见字符 |
| `doc/05-开发文档/11-真机测试清单.md` | 文末新增 `## §15.35 …`（10 条，全部「设备锁屏未执行」） | 计数核对 |
| `qa_tmp/classify_fr.py` | **新建**（解析 45 表 + 归类 + 打印计数），报告里的数字由它产出，可复跑 | `PYTHONUTF8=1 python qa_tmp/classify_fr.py` |

未改动：`app/**`、`engine-ohos/**`（除只读脚本调用）、`doc/06-上架材料/**`（07 的「零权限」过期口径在本轮只标注、不修改，避免范围膨胀）。

## 2 FR-20b 新行原文（逐字，5 列）

```
| FR-20b | **完整 RAW**（CR3/NEF/ARW/DNG…，LibRaw 0.22.2 直读） | **已实装**（v0.33.0 起，实现记录 `doc/05-开发文档/87-FR20b-LibRaw接入.md`）：上游 `app/entry/src/main/cpp/third_party/libraw/`（0.22.2 / LGPL-2.1 分支，独立 `libraw.so` 动态分发，应用内可替换）；解码器 `app/entry/src/main/cpp/raw_source.h` / `app/entry/src/main/cpp/raw_source.cpp`（open → unpack → `dcraw_process` → 16bit → float，`half_size_for()` 是半尺寸的唯一判定点）；NAPI `app/entry/src/main/cpp/napi_init.cpp:947`（`probeRaw`，只读头部）/ `:990`（`prepareRaw`，地址与参数校验），注册 `:1957-1958`；ArkTS 全链 `app/entry/src/main/ets/services/imageService.ets#probeRaw`（`:483`）、`#prepareRaw`（`:497`）、`#prepareImported`（`:611`，按后缀分流；TIFF 解不动时按内容回退 RAW `:452-461`）、`#prepareTiff`（`:445`）、`#disposePrepared`（`:617`）；四类结局文案 `RAW_NOT_RAW` / `RAW_LOSSY_DNG` / `RAW_DECODE_FAILED`（`:466-472`）+ 超预算提示 `rawHalfSizeNote()`（`:477`），分类器 `classifyRawFailure()`（`:573`）；关于页「开源组件」卡 `app/entry/src/main/ets/pages/AboutDetailPage.ets:49-51`（LibRaw 0.22.2 · LGPL-2.1 · 源码地址 + 三行可替换 `.so` 说明），渲染点 `:307` | 宿主单测 `bash app/entry/src/main/cpp/tests/run.sh` → **`== 73 项检查，0 项失败 ==`**（非法/截断文件不崩、合成 CFA 四布局线性性 2.000、`sample-raw.dng` 逐项、`half_size` 边界）；`libs/arm64-v8a/libraw.so` **1,943,400 B（1.94 MB）**、版本串 `0.22.2-Release`、`liblatent.so` NEEDED 含 `libraw.so`；HAP 内 `.spv` **44**、`resources/rawfile/spk/` 132；`check-fr-table` / `check-invisibles` / `check-rawrefs` EXIT 0；性能（宿主 x86_64）8 MP 769 ms/222 MB、24 MP 1540 ms/693 MB、45 MP 2994 ms/1306 MB，半尺寸 477 ms/461 MB | ✅ 代码完成（真机待验）· **M6** · 备注/遗留：① **X-Trans（RAF）全解走 LibRaw 默认 CFA 路径**，没有做特殊处理（X3F 已从源码删除，X-Trans 解码器仍在 `src/decoders/`）；② **Adobe 有损 DNG（`compression=34892` / iPhone ProRAW）必须提前判**——`probeRaw` 读头部即判、`prepareRaw` 直接抛 `RAW_LOSSY_DNG`，不能等 unpack 之后猜英文；③ **45 MP 走 `half_size`**（`raw_pixels > max_pixels` 即降，`raw_source.cpp` 的 `half_size_for()`），成品长边只有原图一半，UI 用 `rawHalfSizeNote()` 如实告知；真机全项未验（设备 `2NP0224A10015764` 锁屏） |
```

要点：实现位置写全（`third_party/libraw/` → `raw_source.{h,cpp}` → NAPI `probeRaw/prepareRaw` → `imageService` 五个函数 → 四类文案 → 关于页卡片）；离线证据写「73 项宿主单测 + libraw.so 1.94 MB + .spv 44」；状态列末尾的「备注/遗留」三条：X-Trans 走 LibRaw 默认、有损 DNG 必须提前判、45MP 走 `half_size`。

## 3 真机待验汇总（归类计数）

统计口径：逐行解析表格（`| FR-…` 开头），取最后一个含状态 emoji 的单元格；含 🟡 即计入；**按行计、不合并同号两代**（FR-33/34/36 各两行）。

| 主题 | 条数 | 涉及 FR |
|---|---:|---|
| 导入 | 4 | FR-01、FR-24、FR-43、FR-90 |
| 选择 | 4 | FR-03、FR-04、FR-54、FR-55 |
| 参数 | 13 | FR-02、FR-05、FR-06、FR-07、FR-09、FR-14、FR-34×2、FR-35、FR-37、FR-44、FR-80、FR-85 |
| 导出 | 10 | FR-10、FR-11、FR-21、FR-33×2、FR-42、FR-96、FR-101、FR-103、FR-109 |
| 分享 | 3 | FR-27、FR-28、FR-29 |
| 设置 | 5 | FR-26、FR-62、FR-77、FR-87、FR-99 |
| 市场 | 10 | FR-36、FR-53、FR-79、FR-81、FR-82、FR-83、FR-86、FR-88、FR-92、FR-93 |
| 玻璃顶栏 | 6 | FR-36、FR-56、FR-70、FR-76、FR-91、FR-95 |
| 几何 | 5 | FR-106、FR-107、FR-110、FR-111、FR-112 |
| 调色 | 7 | FR-104、FR-105、FR-108、FR-113、FR-114、FR-115、FR-116 |
| 说明页 | 3 | FR-89、FR-97、FR-119 |
| 其他 | 9 | FR-13、FR-32、FR-45、FR-66、FR-84、FR-94、FR-98、FR-100、FR-102 |
| **合计** | **79** | 全表 127 行 = 79 🟡 + 37 ✅ + 11 行历史 6 列格式未标状态；⬜ 已归零 |

归类规则写在脚本 `RULES`（关键词）+ `OVERRIDE`（撞车行人工归位，共 19 条，例如 FR-77 自动握持被「镜像」撞到几何、FR-94 转场被「曲线」撞到调色、FR-102 渲染锁被「顶栏」撞到玻璃）。报告与文档里的 12 类数字均由脚本输出，改表后可复跑。

## 4 109 清单结构（10 节）

| 节 | 内容 | 关键约束 |
|---|---|---|
| 0 前置 | 版本号 0.44.2/4402、出 `.app`、记 sha256 | **当前未做**：`app.json5` 仍是 0.44.1/4401，`dist/` 最新是 v0.44.1 |
| 1 应用卡片 | 名称/包名/分类/语言 | 包名一旦建错不可改 |
| 2 版本与包 | 上传 `.app`、仅手机 | 与 `deviceTypes: ["phone"]` 一致 |
| 3 隐私表单 | 相机「不使用」/ 存储「用户主动选择」/ 震动 `VIBRATE` / 运动感知 `DETECT_GESTURE` | 每项带 system_grant 说明与「数据不出设备」措辞 |
| 4 内容分级 | 摄影工具，全选无 | 误勾 UGC 会限龄 |
| 5 隐私政策外链 | 指定 URL | 需匿名可访问、主体与邮箱可见 |
| 6 GPL 源码地址 | 仓库公开 + 关于页同链接 | GPL-3.0 强著佐权，只发二进制即违约 |
| 7 软著 | 登记号/受理号，可后补 | 缺资质挂「待补充」不阻塞提审 |
| 8 邀测名单 | 10–20 个华为账号 + 反馈模板 | 绑定的包一换要重建测试版本 |
| 9–10 | 顺序依赖、本清单不做什么 | 不构建、不替真机签字 |

每项固定三行：**在哪做 / 需要什么 / 卡住会怎样**。

## 5 §15.35 十条（全部「设备锁屏未执行」）

1 参数行四块共线（≤1px / 0px，三页签各量） · 2 圆钮点归零 + 描边 `#E8A317`（连点 5 次不漂移） · 3 圆钮不吃滑杆手势（1.5× 命中） · 4「1 杆 N 参」切换不残影 · 5 槽位两行等高不跳 · 6 窄屏 360vp 不挤爆 · 7 两排 chip 规格一致 · 8 对比基准跟随几何（四处一起看） · 9 滑杆跟手 + 撤销回上一档 · 10 120Hz 拖 60s 不漂移 / 发热后仍共线。

## 6 遗留与风险

1. **v0.44.2 产物不存在**：`app/AppScope/app.json5:5-6` 仍是 `0.44.1` / `4401`，`engine-ohos/dist/` 最新只有 `LATENT-v0.44.1.app`。109 的第 0 节把这件事写成「给人执行」的勾选项，不是已完成项。
2. `doc/06-上架材料/07-隐私声明-AGC版.md` 与 `04-上架检查清单.md` 的「零权限」口径已过期（`DETECT_GESTURE` / `VIBRATE` 是 v0.30.7 / v0.34.0 加的），本轮只在 109 §3 标注并给出正确填法。
3. 79 条 🟡 的归类是启发式：主题边界本身有重叠（如 FR-36 材料图卡 vs 顶栏按钮尺寸），已在表内用「（两代）/（…那行）」注明，数字不必当审计口径。
4. GPL 源码地址目前**没有**确定 URL，109 §6 只写了「需要一个匿名可访问仓库 + 应含哪些目录」，没有编造链接。

## 7 最后 10 行摘要

1. FR-20b 从「⬜ 待产品决定」改为「✅ 代码完成（真机待验）」，实现位置/证据/遗留三项写全。
2. 45 表文末新增「真机待验汇总」：79 行 🟡，12 类，合计与分类都有脚本可复跑。
3. 计数口径写明「按表格行、不合并同号两代」，并解释 127 = 79 + 37 + 11。
4. 新增 `109-邀测提交清单.md`：10 节、每项「在哪做/需要什么/卡住会怎样」。
5. 隐私四项照实填：相机不用、存储走 Picker/SaveButton、`VIBRATE` 与 `DETECT_GESTURE` 均为 system_grant 且不出设备。
6. 路线图版本行升 v0.44.2，并补「M1–M7 全部交付；剩余为真机验证与上架流程」。
7. `11-真机测试清单.md` 新增 §15.35 十条，全部标注「设备锁屏未执行」。
8. 门禁：`check-fr-table.py` 150 引用 0 问题；`check-invisibles.py .` exit 0。
9. 未碰代码/构建；v0.44.2 包尚不存在，这一点在清单与报告里都写明，没有假装已出包。
10. 遗留：上架材料 07/04 的「零权限」口径待单独修订；GPL 源码 URL 待定。
