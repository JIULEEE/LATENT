# report-v0550-device

> 来源：真机验证代理的交付内容，由主会话核对证据后落盘（子代理环境不允许写 .md）。
> 设备：HBN-AL00（`2NP0224A10015764`，arm64-v8a）。包：**debug**（`.so` 为 -O0），日志里的 ms 只作存在性证据，**不作性能结论**。
> **验收没有做完**：设备约 20:08 变成 USB Offline，之后未恢复。G 全项、F 的一部分、D/H/B 各一小项没验。
> 证据目录：`qa_tmp/device-v0550/`（155 个文件，过程记录 `notes.txt`）。全程没有改代码。

## 包与安装

| 项 | 数值 |
|---|---|
| 安装前 → 安装后 | 0.54.2 / 5402 → 0.55.0 / 5500，签名指纹相同（`C345651E…8582`） |
| HAP | `engine-ohos/dist/v0550-device-sign.hap`，29177902 B，sha256 `420f9132fcf3963ba2191f1162f9f876f8354cdce8a33cad7e5b56a2debc5067`（主会话复算一致） |
| HAP 内 `liblatent.so` | 1324888 B，sha256 `604fc6d4e68a799a11da1c50392f164138ea56392f87d615a6d2f7a80e95eeda` |
| HAP 内 `.spv` | 45/45 与 `build-verify/arm64` 一致 |
| 安装方式 | `hdc install -r`，未卸载、未清数据 |

`device-regression.sh` 未跑：它第 09 步会点应用内「一键清缓存」并切换沉浸设置，不适合在用户手机上跑。

## 结果

### A 重置：全部通过

| 项 | 结果 | 证据（日志原文） |
|---|---|---|
| A1 全量重置 | PASS | `reset: to default film=kodak_portra_400->none paper=kodak_portra_endura->kodak_portra_endura frame=135->off geometry=edited->neutral redigest=0`；`picture rect: none (border off)`；成片 1600x1067；重置钮 enabled true→false |
| A2 撤销 / 重做 | PASS | `undo: shoot 重置` 回到 1545x1672 带边框帧；`redo: shoot 重置` 回到 1600x1067 |
| A3 只动调色再重置 | PASS | 饱和 +8 → 重置后读数 0；成品半区平均饱和度 0.2641 → 0.2691 → 0.2640 |
| A4 调色撤销后调回原值 | PASS | +6 → 撤销（+5）→ 再 `+`，`graded: reason=grade` 触发，饱和度 0.2712 |
| A5 退出重进 | PASS | 默认态重进后重置钮 `enabled=false`；改胶片后重进仍 `enabled=true` |
| A6 中性滤镜读数 | PASS | 手调 Y 53→56 后重置（`redigest=1`），读数回 0/52/53；换纸后重置读数回 0/52/53 |

### B 带边框对比对齐（N1）

| 场景 | `picture rect` 原文 | 结果 |
|---|---|---|
| 边框关 | `none (border off)` | PASS |
| 135 横幅 | `cx=0.49684 cy=0.50117 w=0.95694 h=0.69061 tilt=-0.210deg canvas=1672x1545 gates=1 vertical=0` | PASS |
| 135 + 旋转 90° | `cx=0.49883 cy=0.49684 w=0.69061 h=0.95694 tilt=-0.210deg canvas=1545x1672 gates=1 vertical=1` | PASS |
| 135 + 旋转 + 裁切 | compare key `p1\|1600x1067\|1\|00\|0,0,0.74381,0.67011` | PASS |
| 135 半格单格 | `cx=0.49899 cy=0.49365 w=0.68563 h=0.95353 tilt=-0.210deg canvas=2074x1119 gates=1 vertical=1` | PASS |
| 135 半格双帧 | `cx=0.49683 cy=0.50081 w=0.97680 h=0.68494 tilt=-0.210deg canvas=1638x1514 gates=2 vertical=0` | PASS（主会话看过 `B-pair-cmp.png`，原图与成片取景一致） |
| 645 | `cx=0.50582 cy=0.50168 w=0.91944 h=0.92221 tilt=0.039deg canvas=1564x1157 gates=1 vertical=1` | PASS |
| 重印路径（只改印相曝光） | `frame: pixelmap 1638x1514 via=memory reprint=1` | PASS，仍对齐 |
| 16bit + 135 全画幅 | `cx=0.49684 cy=0.50117 w=0.95694 h=0.68932 tilt=-0.210deg canvas=1672x1545 gates=1 vertical=0` | PASS |
| 16bit + 135 半格 | 重建失败 | **FAIL**，见 BUG-C |
| 翻转 + 边框 | — | 未验（断连） |

16bit 素材是仓库的 `engine-ohos/tests/fixtures/sample-raw.dng`（3474x2314，bits=16）。对齐是看截图判断的，没有量像素差。

### C 曲线横向拖动（N2）：通过，成片对比仅定性

- 中点横向 + 纵向拖动后 `graded: reason=grade … curves=[0,0,0.25,0.25,0.401,0.699,…]`，画面明显变化。
- 应用内「分享当前成片」导出成功；成片平均亮度无曲线 87.3 → 有曲线 103.4，预览截图成品区约 107.6（含圆角和按钮）。方向一致，没有做逐像素比对。

### D 调色分项重置（N3）：通过，1 项未验

| 族 | 重置后 | 其它分项 | 撤销 |
|---|---|---|---|
| 曲线 | 回恒等 | 不变 | 能回来 |
| LGG（选中 Lift R） | 只清 Lift 组，Gamma G 1.021 保留 | 不变 | 能回来 |
| 基础（饱和 +11） | 读数 0 | 不变 | 能回来 |
| HSL（橙带 sat=4） | 全 0 | 不变 | 能回来 |

- 「重置」节点 bounds `[810,2413][959,2508]` = 149×95 px，约 43.9×28 vp（密度 3.39 是按 28vp 高反推的，没查到系统值）。
- 44×44 热区只有代码依据（`responseRegion`），没做边缘点按实测。
- 「显影中点击被拦」未验（断连）。

### E 旋转裁切 / 套配方：通过

- 右转 90° 后偏心裁切，水平翻转和旋转页重置后裁到的都是同一块画面（`E-H-cmp.png`，主会话看过）。
- 645 边框工程套「半格 复古」配方：`pair compose 1646x1067`、`gates=2`，没有新的画幅不匹配报错。

### F 首页 / 启动：部分通过

覆盖安装后首次冷启动（日志原文）：

- `import limit restored=original stored=original`
- `resource: async deploy done files=135 ms=1409 stamp=0.55.0:5500:1794394438508:135`
- `engine prewarm done ok=true create=92.8`
- 编辑器画面正常，不暗红。

未验：`device ram totalKb=…`（只在导入普通 JPEG 时打印，需人工从相册导一张）、新手教程重置、导入取消提示。

### G 批量 / 配方：未验（断连）

## 发现的 bug（均未修）

### BUG-A 自由比例裁切后选 645 边框，重建失败

- **复现**：样张 → 右转 90° → 自由裁切 → 旋转页重置 → 边框选 645。同状态选 135 全画幅成功。
- **日志**：`render: FAILED render: overscan: a 1600 x 1067 frame is not the 120_645 gate's shape (56 x 41.5); crop the picture to the gate first`
- **代理的根因判断**：`EditorVM.prepareBorderFrame()` 在几何非恒等时直接返回，把裁切交给引擎；但引擎的片门形状校验用的是裁切前的画幅，几何裁切救不了它。主会话未独立读代码确认。

### BUG-C 16bit 源选 135 半格单格必失败（与 BUG-A 同根）

- **复现**：导入 DNG → 选 Portra 400 → 边框选「135 半格」（未开双帧）。
- **日志**：`render: FAILED … a 1600 x 1065 frame is not the 135_half gate's shape (24 x 18)`，回退重开后再次失败。
- **影响**：16bit 源配比例不同于源图的画幅（半格、645、6×6、XPAN 等）大概率都失败；只实测了半格。

### BUG-B 失败后的英文原话一直留在副标题

- **现象**：BUG-A 之后，材料页副标题一直显示 `render: overscan: a 1600 x 1067 frame is not the 120_645 gate's …`。之后渲染成功、顶栏重置、退出重进、甚至新建的 DNG 项目里都还在（`E-stale-error.jpeg`，主会话看过）。
- **代理的根因判断**：`fail()` 把引擎原话写进 `notice`，成功路径和切项目都不清；显示时也没走 `friendlyError`。

### 待定观察

1. 边框开着时，裁切框盖住整张带片基的画布，而裁切实际作用在画面上，框和画面区域不重合（`A1-crop.jpeg`）。
2. 顶栏重置后，调色页仍显示「参数已改 · 松手后重建负片」（`A1-after-reset.jpeg`）。怀疑某条路径没同步 `committedShoot`，根因没定位。
3. 每次 regrade 都有 `regrade:live:miss`；曲线提交后有 `no 16-bit cache, falling back to one reprint`。含义未核实。

## 手机上的遗留

- 应用停在 0.55.0 / 5500 debug 包。
- 新建项目 2 个，都没删：`mwc0azjl3yiz`（内置样张，「半格 复古」配方态）、`mwc2lyrq8sni`（推送的 DNG，停在 135 半格失败态）。用户原有的 7 个项目没打开过。
- `Download/latent_qa_v0550_sample-raw.dng/` 文件夹（6.4 MB），shell 没权限删，需在文件管理里手动删。
- 应用 `cache/share/` 下 2 个 `latent_share_*.jpg`。
- 导入 DNG 时进过系统文件选择器的「下载」视图，能看到用户其它文件的缩略图；只勾选了推送的那一张，没打开其它文件。相册没进，图库没写入。

## 设备重连后要补

- B：翻转 + 边框。
- D：显影中点「重置」被拦；「重置」热区边缘点按。
- F：新手教程重置后重播；导入 JPEG 取 `device ram` 行（需人工）；导入取消提示（需人工）。
- G：全部（批量套配方保留 EXIF、片门裁切、预览档 ≤1600、预览缓存换图、编辑器与批量导出像素差、圆钮观感）。
- 把 DNG 项目切回无边框。
