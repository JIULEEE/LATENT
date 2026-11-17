# report-v0.46.3 · 编辑器修复（A–F）

- 基线 v0.46.2（4602）→ **v0.46.3（4603）**
- 设备：模拟器 `127.0.0.1:5555`（x86_64，`--ps mockRender true`）
- 项目：`mw7ao6hp2pjo`（900×600 测试图）

## A · HSL 属性段控

| 控件 | bounds（px） | 尺寸 |
|---|---|---|
| 色 | [907,1897][1012,1978] | 105×81 ≈ 33×25vp |
| 饱 | [1033,1897][1138,1978] | 105×81 |
| 明 | [1159,1897][1264,1978] | 105×81 |
| 滑杆 − | [99,2045][133,2115] | 行宽 1208px=377vp |
| 滑杆 + | [893,2045][927,2115] | |
| 读数 | [997,2048][1130,2111] | |
| 归零 | [1158,2048][1264,2111] | |

- 段控 y 1897–1978 与滑杆 y 2045–2115 **无交叠**；提示「该色带往相邻色偏」x 338–886 与段控 907– **无交叠**。
- 点击三颗标题：`红 · 色相` / `红 · 饱和` / `红 · 明度`；饱和拖到 `+77` 后切明度读数 `0`、切色相 `0°`、切回饱和 `+77`。
- 截图：`qa_tmp/v0463/hsl.jpeg`

## B · 二级 chip 刷新

| 一级 | 下排 chip（dump 文案） | 与 SHOOT_CATEGORIES 比对 |
|---|---|---|
| 曝光 | 曝光补偿 / 显影伽马 | 逐字相等 |
| 颗粒 | 颗粒 / 颗粒量 / 分层颗粒 | 逐字相等 |
| 光晕 | 光晕 / 光晕量 / 光晕提升 / 光晕扩散 / 去防光晕层 | 逐字相等 |
| 光学 | 耦合 / 耦合量 / 镜头虚化 | 逐字相等 |

- 调色：基础 6 颗、LGG 9 颗、曲线 RGB/R/G/B、HSL 8 色带，均随一级切换刷新。
- 截图：`qa_tmp/v0463/shoot-chips.jpeg`

## C · LGG Gain R/G

- 根因：二级行横向 Scroll 裁剪（初始视口只有 Lift R/G/B + Gamma R/G 共 5 颗）。
- 横滑后：Gain R `[782,2230][987,2328]`、Gain G `[1015,2230][1222,2328]`。
- 命中：中心 (884,2280)/(1118,2280)、左右缘 2vp 内均可选中。
- 读数：Gain R `+77`、Gain G `+93`、Gain B `+61`。

## D · 裁切隐藏分屏钮

- 裁切前圆钮 `[602,1052][721,1171]`（119×119px=44×44vp）+「原图/成品」。
- 裁切态 dump：无该 Stack、无「原图/成品」，只有「取消/应用裁切/重置」+ 比例 chip。
- 退出裁切（点光晕）后圆钮与标签回归。

## E · 重置到初始状态

| 项 | 重置后 | 撤销后 |
|---|---|---|
| film | kodak_portra_400 | kodak_portra_160 |
| paper | kodak_portra_endura | fujifilm_crystal_archive_typeii |
| print_exposure | 1 | 1 |
| quarterTurns | 0 | 2 |
| lgg | lift 0 / gamma 1 / gain 1 | gainR 1.7053 / gainG 1.9053 / gainB 1.5263 |
| hsl band0 | sat 0 | sat 77 |

- 日志：`history: push shoot/重置 depth=17` → `undo: reset to initial snapshot` → `undo: shoot 重置`。
- 截图：`qa_tmp/v0463/reset.jpeg`（重置后）、`undo2.jpeg`（撤销后旋转回归）。

## F · 历史跨重启

force-stop 后重开项目，顶栏 undo 可用；连续撤销 5 次：

| step | film | paper | turns | shootEV | gainR | hsl0.sat |
|---|---|---|---|---|---|---|
| 起始 | portra_160 | crystal_archive_typeii | 2 | 1.5 | 1.7053 | 77 |
| 1 | portra_160 | crystal_archive_typeii | 3 | 1.5 | 1.7053 | 77 |
| 2 | portra_160 | crystal_archive_typeii | 0 | 1.5 | 1.7053 | 77 |
| 3 | portra_160 | crystal_archive_typeii | 0 | 1.3 | 1.7053 | 77 |
| 4 | portra_160 | kodak_portra_endura | 0 | 0 | 1.7053 | 77 |
| 5 | kodak_portra_400 | kodak_portra_endura | 0 | 0 | 1.7053 | 77 |

- `history.json` 上限 30 步；缺失/损坏静默空栈。
- 截图：`qa_tmp/v0463/history.jpeg`

## 门禁

- `bash engine-ohos/tests/arkts/run.sh` → 83 passed / 0 failed · ALL OK
- `check-ui-compliance.py` → 44 处图标 · FAIL 0 · WARN 0 · PASS
- `check-invisibles.py .` → 0
- `check-fr-table.py` → 175 引用 · 问题 0
- `build-app-release.sh` → RESULT: PASS

## 产物

- `engine-ohos/dist/LATENT-v0.46.3-arm64-sign.hap` 24,980,253 B · sha256 `b2320d2c9020f218e75ab8beb6efd4f9cac18b5a6210b9acf97608ddb3f8c186`
- `engine-ohos/dist/LATENT-v0.46.3.app` 14,349,451 B · sha256 `bda6f3f55be0d4e19817348f558dd7a9de276fa2771966c43acef4d480db5c6e`
- HAP 内 `.spv` 44/44；`libs/arm64-v8a/liblatent.so` 1,425,856 B

---

**摘要（14 行）**

1. A HSL：三属性段控 105×81px（33×25vp，热区 44×44），滑杆行 1208px=377vp。
2. A 无交叠：段控 y1897–1978 vs 滑杆 y2045–2115；提示 x338–886 vs 段控 907–。
3. A 交互：色/饱/明切换标题与提示正确；饱和 +77 独立保持。
4. B 前期四类下排与 SHOOT_CATEGORIES 逐字相等（曝光2/颗粒3/光晕5/光学3）。
5. B 调色 基础6/LGG9/曲线4/HSL8 随一级刷新；Scroller 切类回最左。
6. C 根因=横向 Scroll 裁剪，非 tapAllowed/越界；Gain 三颗横滑后全部可见。
7. C 读数：Gain R +77、Gain G +93、Gain B +61；中心与边缘 2vp 均命中。
8. D 裁切态分屏圆钮 [602,1052][721,1171] 消失，退出后回归，标签同步。
9. E 重置后 film portra400/paper endura/turns0/lgg 中性/hsl 0。
10. E 撤销后 film portra160/paper crystal/turns2/gainR1.7053/sat77。
11. E 重置压入 undo 层（label=重置），显影中禁用，toast 已恢复。
12. F force-stop 重开 undo 仍可用；连撤 5 步 turns 3→0、EV 1.5→1.3→0、paper→endura、film→portra400。
13. 门禁全绿：单测 83/83、UI FAIL0/WARN0、invisibles 0、FR 0、release PASS。
14. 产物：arm64-sign.hap 24,980,253 B / .app 14,349,451 B（sha256 见上）。
