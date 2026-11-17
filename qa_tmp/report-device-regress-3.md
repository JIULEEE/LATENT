# 真机回归报告 · latent-default-signed.hap（v0.53.0 / 5300）

- 设备：`2NP0224A10015764`（真机，非模拟器）
- 屏幕：1260×2844 px @ density 3.375（≈373×843 vp）
- 包：`app/entry/build/default/outputs/default/latent-default-signed.hap`（hvigor 自动签名）
- 时间：2026-11-09 20:25–21:10
- 证据目录：`qa_tmp/regress3/shots/`（截图）、`qa_tmp/regress3/dumps/`（uitest dumpLayout）、`qa_tmp/regress3/hilog_all.txt`
- 方法：`hdc install` + `aa start` + `uitest dumpLayout` 读 bounds + `snapshot_display` 截图 + `hilog -T LatentEngine/LatentExport`；点击前 dump、点后 dump 复核（首启有 Onboarding + 编辑器 Tour 两层浮层，盲点坐标会点错）

---

## 1. 启动与首启（PASS）

| 项 | 结果 | 证据 |
|---|---|---|
| 安装 | PASS，2.1 s | `hdc uninstall com.latentfilm.app` → `hdc install …latent-default-signed.hap`（Success） |
| 冷启动 | PASS，`aa start` 返回 0.56 s | `aa start -a EntryAbility -b com.latentfilm.app` |
| 首启指南 | **多一步 4 步「使用指南」轮播**（产品事实成立） | t+1 s dump 含 `使用指南 / 跳过 / 第 1 步 / 4 / 下一步`；截图 `01-guide-step1.jpeg` |
| 跳过 → 首页 | PASS，**≈1.7 s** | 点「跳过」后 dump 含 `还没有照片 / 导入一张，开始显影 / 用示例照片试试 / 首页 / 市场 / 设置`；截图 `02-home.jpeg` |
| 首启总耗时 | ≈3.0 s（0.56 进程起 + ~1.0 首帧 + 1.7 跳过→首页） | 同上 |

**新发现（超出已知三条事实）**：首次进入编辑器还会再弹 **6 步交互教程**（`components/TourOverlay.ets`，`S2Editor.ets:1124 scheduleTour` 400 ms 后弹；只有点「完成/跳过」才写 seen）。即首启实际是「4 步 Onboarding + 6 步 Tour」两层指南，用户需要跳过两次。

---

## 2. 出图与材料（PASS）

| 项 | 结果 | 证据（`hilog -T LatentEngine`） |
|---|---|---|
| 导入示例 → 出图 | PASS | 首次进编辑器 `render render:live 551ms`；后续 live 预览 48–104 ms；截图 `03-editor.jpeg` |
| 胶片「无」 | PASS | `render render:live 210ms`；`params {"film_bypass":true…}` |
| 胶片 Portra 400 | PASS | `render render:live 650ms`；`params …"film_bypass":false, grain=1.0, halation=0.35` |
| 胶片 Portra 160 | PASS | `render render:live 636ms`；`grain=0.7, halation=0.2` |
| 胶片 Gold 200 | PASS | `render render:live 673ms` |
| 相纸 Endura Premier | PASS | `render render:live:reprint 187ms` |
| 相纸 Supra Endura | PASS | `render render:live:reprint 184ms` |

截图：`18-film-*.jpeg`、`21-paper-enduraPremier.jpeg`、`22-paper-supra.jpeg`

---

## 3. 页签参数区 bounds（PASS，口径修正）

任务写的「六个页签」是旧口径；当前底栏实际 **4 个页签**：材料 / 印相 / 前期 / 调色（`材料 173,2687` `印相 453,2687` `前期 733,2687` `调色 1013,2687`）。

四个页签切换后参数区容器 bounds **完全一致**：

```
外层 Column  [0,1900][1260,2582]
内层 Column  [0,1920][1260,2582]     // 底 2582 恒定，高 682/662 px ≈ 194.9/189.1 vp
```

截图：`23-tab-材料.jpeg` / `23-tab-印相.jpeg` / `23-tab-前期.jpeg` / `23-tab-调色.jpeg`

---

## 4. 几何撤销（裁切 PASS / 旋转 FAIL）

### 4.1 裁切 → 撤销：**PASS**

```
params {"overscan_format":"120_6x6","geometry_crop_x":0.165934,"geometry_crop_w":0.668132} layer=shoot
render render:live 709ms
undo pop geometry 几何
render render:live 1043ms
```

像素对比（裁剪区 55,700–1206,1500）：

| 状态 | sha256(前 16) | mean abs diff vs before |
|---|---|---|
| before | `54a6867bc45d02b5` | — |
| after 1:1 | `afecf4912705aad9` | 35.97 |
| undo | `54a6867bc45d02b5` | **0.00**（逐像素完全一致） |

截图：`35-crop-before.jpeg` / `36-crop-after.jpeg` / `37-crop-undo.jpeg`

### 4.2 旋转 90° → 撤销：**FAIL**

```
tap 右转 90°  → render render:live 1141ms
tap 撤销       → undo pop geometry 几何 → render render:live 665ms
```

| 状态 | sha256(前 16) | mean abs diff vs before |
|---|---|---|
| before（横幅） | `303f9190900670d9` | — |
| after 右转 90°（竖幅） | `b6e57a4737f33789` | 72.39 |
| undo（仍竖幅） | `5edb081810f5146c` | **72.93**（max 254） |

复现细节：
- 连续再撤销 5 次：`undo pop print 相纸`（reprint 191ms）→ `undo pop shoot 胶片` ×4（640/649/263/655ms），画面**始终竖幅**；
- 点「左转 90°」→ `render render:live 1033ms`，仍竖幅（`32-left90.jpeg`）；
- `aa force-stop` + 重启再进编辑器，**仍竖幅**（`33-reenter.jpeg`）⇒ 旋转状态已写入 `recipe.json`，撤销没有回滚它。

**根因初判**：`undo()` 走 `applySnapshot(entry.snapshot, 'geometry')`（`EditorVM.ets:3263-3281`），日志证明 geometry 快照确实被弹出且触发了整条重建（`needsShoot` 含 `layer==='geometry'`，`EditorVM.ets:4234`），但重建前的 `prepareBorderFrame()`（`EditorVM.ets:3095`）用的是旋转后已缓存的 `this.prepared`/`cropFormat` 帧，`rotateQuarter()`（`EditorVM.ets:2214`）换源帧坐标后没有把 prepared 帧回退到「原始 source + 0°」状态，导致 `quarterTurns=0` 的快照与竖幅 prepared 帧不匹配 → 出片仍是竖幅。重启后仍竖幅说明 `recipe.json` 保存了旋转后的 geometry（预期），但撤销路径没有真正回到 before 快照。

**严重度：高**（用户可感知的数据/几何正确性问题，且撤销是唯一回退手段）。

---

## 5. 导出 JPEG（PASS）

```
jpeg mode=444 size=1030747 icc=588
```

- 路径：编辑器顶栏导出（1142,229）→ 面板默认「分享 · 3400 长边」→「保存」→ 系统授权「允许」；
- 面板选项齐全：分享·3400 长边 / 原尺寸·最多 12 MP / 高像素·24 MP / 16bit TIFF / DNG / 3D LUT / 分享当前成片。
- 截图：`38-export-panel.jpeg`、`40-export-done.jpeg`

---

## 6. 市场（PASS）

「配方 ▾」下拉四个类别（`S7Market.ets:172` 注释：0 胶片 / 1 相纸 / 2 边框 / 3 配方）：

| 页签 | 结果 | dump 首行 |
|---|---|---|
| 胶片 | PASS | `胶片 ▾ / 按分组列出全部胶片 · 勾选框 = 是否出现在编辑器 / 不使用胶片 / 彩色负片 10 支` |
| 相纸 | PASS | `相纸 ▾ / 相纸按工艺分组 / 彩色相纸 6 种 / Kodak Portra Endura` |
| 边框 | PASS | `边框 ▾ / 边框缩略图按真实片门比例 / 135 画幅 3 个 / 135 全画幅` |
| 配方 | PASS | `配方 ▾ / 官方配方 7 条 / 我的配方 1 条` |

截图：`59-dropdown.jpeg`、`60-market-film.jpeg`、`61-market-paper.jpeg`、`62-market-border.jpeg`、`63-market-recipe.jpeg`

### 6.1 配方卡「⋯」26 vp 磨砂（PASS）

- 位置：编辑器 → 顶栏书签（463,229）→「配方」sheet →「我的配方」卡右上角；
- 实测 bounds：`⋯ [495,1461][583,1549]` = **88×88 px ÷ 3.375 = 26.1×26.1 vp**（与 `PresetSheet.ets:34 DOTS_SIZE=26` 一致），外层 44 vp 热区；
- 点开后菜单：`Ektar 100 1 / 关闭 / 重命名 / 设为封面 / 导出 / 删除`（删除为红色）。
- 截图：`69-preset-again.jpeg`（26 vp 圆可见）、`72-menu-fast.jpeg`（菜单展开，磨砂底）

---

## 7. 对比选片（PASS）

- 造组：从图库重复导入同一张导出图 4 次（同 `shotAt` → 同组），首页出现 4 张卡，右下角 `×4` 徽标（88 px 热区 44 vp）；
- 点徽标 → sheet 标题 `同一次拍摄 · 4 张`，模式胶囊 `2 格` / `4 格`；
- 2 格：2 个格子 + `第 1 / 2 页`；4 格：4 个格子（序号 1–4）、单页。
- 截图：`56-home-5.jpeg`（×4 徽标）、`57-compare-2up.jpeg`、`58-compare-4up.jpeg`

---

## 8. 设置 › 导入预算三档（PASS）

dump 原文：

```
导入上限
省内存 12MP / 标准 24MP / 按原始尺寸（危险）
省内存  12MP
标准    24MP
按原始尺寸  危险
```

截图：`78-settings.jpeg`（另有早期 `09-settings-import-budget.jpeg`）

---

## 9. 崩溃扫描（PASS，无崩溃）

```
grep -icE "JSCRASH|SIGSEGV|CPP_CRASH|Fault thread"  → 0
```

- 扫描 128,480 行完整 hilog（`qa_tmp/regress3/hilog_all.txt`），0 命中；
- 唯一 `crash` 字样是 `AceScrollable … HandleCrashBottom/HandleCrashTop`（滚动边缘回弹，非崩溃）；
- `/data/log/faultlog/faultlogger/` 无权限（`Permission denied`），无法读系统崩溃归档，只能以 hilog 为准。

**待观察**：20:36 点最右 Gold 200 芯片（x≈1204）曾回首页一次；因当时清过 hilog 无法判定是崩溃还是边缘手势返回，同坐标复测未复现。建议后续所有点击避开屏幕最右 60 px。

---

## 10. 遗留（按严重度）

1. **[高] 旋转 90° 撤销无效且方向持久化**（§4.2）——唯一 FAIL，需修 `undo → prepareBorderFrame/rebuildShoot` 的 prepared 帧回退。
2. **[中] 首启两步指南**（4 步 Onboarding + 6 步 Tour），用户要跳过两次；建议合并或只在首次进编辑器时合并提示，并在 `doc/` 登记这条产品事实。
3. **[中] 文档口径**：任务书「六个页签」与实现「4 页签」不一致，需更新 `doc/05-开发文档/45-FR实现对照表.md`。
4. **[低] 市场下拉偶发**：点「配方 ▾」→「胶片」曾出现回到首页（1/3 次），未复现；怀疑是点击落在下拉已收起后的卡片区域，建议下拉加 300 ms 关闭保护/点击热区校验。
5. **[低] 真机系统崩溃归档不可读**（无 root），崩溃结论只能依赖 hilog。

---

启动是否成功：是（`aa start` 0.56 s，首帧 ~1.0 s，跳过指南后 ~1.7 s 到首页）
PASS/FAIL 计数：12 PASS / 1 FAIL（FAIL = 旋转 90° 撤销）
出图耗时：首次 551 ms；胶片 636–673 ms；相纸 reprint 184–187 ms；裁切重建 709 ms；旋转重建 1033–1141 ms
崩溃有无：无（hilog 128,480 行，JSCRASH/SIGSEGV/CPP_CRASH 0 命中）
最严重问题：旋转 90° 后撤销不回滚几何方向，且竖幅状态写入 recipe.json（重启仍在）
建议下一步：先修 undo 的 geometry 重建路径（强制从原始 source 帧重算 prepared），补一条「旋转→撤销→像素差=0」真机用例，再合并首启两层指南
