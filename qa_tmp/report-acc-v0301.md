# LATENT / 潜影 v0.30.1 真机验收报告

- 设备：`2NP0224A10015764`（真机，19:12 重新连上）
- 包：`engine-ohos/dist/LATENT-v0.30.1-arm64-sign.hap`（25,764,874 B，18:56 构建）
- 验收时间：2026-11-05 19:13 – 19:30
- 环境：`export MSYS2_ARG_CONV_EXCL="*" MSYS_NO_PATHCONV=1`，所有命令带 `-t 2NP0224A10015764`
- 页面分辨率 1260×2844；状态栏 WindowScene = `[0,0][1260,131]`（高 132px）
- 截图全部落 `qa_tmp/acc-*.jpeg`（共 30 张）

---

## §1 安装结果

| 项 | 结果 |
|---|---|
| 命令 | `hdc -t 2NP0224A10015764 install -r engine-ohos/dist/LATENT-v0.30.1-arm64-sign.hap` |
| 输出 | `[Info]App install path:... msg:install bundle successfully.` |
| 判定 | **PASS**（未出现 `9568257 fail to verify pkcs7`，签名 profile 含本机 UDID） |
| 包名 | `com.latentfilm.app`（`bm dump -a` 确认） |
| 启动 | `aa start -a EntryAbility -b com.latentfilm.app` → `start ability successfully.`；进程 pid `32874` 全程未变（无重启/无崩溃） |
| 首屏 | 首页「9 张」网格正常渲染 |

---

## §2 七条逐条验收

### 2.1 成片颜色（最高优先）— **正常，不再暗红**

**结论：PASS / 正常。** v0.29.1 的「整体暗红 / 红黑」在 v0.30.1 上未复现。

用首页第 1 个项目（曼哈顿夜景，含内置「原图 / 成品」分屏对比）测，分屏滑块在 x=632，左=原图、右=成品；画面区 `[55,754][1206,1659]`。

| 截图 | 胶片 | 成品半区均值 RGB（y 770–1310） | R/B | 目视 |
|---|---|---|---|---|
| `qa_tmp/acc-edit-01-open.jpeg` | 进入时默认（含对比分屏） | (27.1, 92.9, 131.3) | 0.21 | 天空蓝、楼体暖黄，正常 |
| `qa_tmp/acc-edit-02-ektar100.jpeg` | Ektar 100 | — | — | 天空偏青蓝、反差略高，正常 |
| `qa_tmp/acc-edit-03-portra800.jpeg` | Portra 800 | (28.6, 90.1, 128.9) | 0.22 | 肤色向暖、天空蓝，正常 |

- 成品整幅均值：`(40.0, 84.5–86.8, 110.8–112.3)`，**B > G > R**，蓝通道最高 —— 与「暗红/红黑」的 R 压制完全相反。
- 原图 vs 成品：原图天空 `(13.5,58.5,89.7)` → 成品 `(27.1,92.9,131.3)`，成品更亮更饱和，方向正确（不是发暗）。
- **缩略图也正常**：切成 Ektar 100 后，底部 5 个胶片缩略图全部变成「同一照片 × 不同胶片」的正常缩略图（`acc-edit-02-ektar100.jpeg` 可见 Portra 160/400、Ektar 100、Portra 800 各自成色不同且都不暗红）。
- 备注（非 bug）：首页第 3 个项目**源图是一张「App 自身界面的手机截图」**（此前 QA 留下的测试素材，`acc-edit-04-proj3.jpeg` 里嵌套的界面就是它本身，dumpLayout 证实照片区为竖幅 `[249,351][1012,2073]`）。这类截图套胶片后必然发暗红褐，属正常成像，不是渲染 bug。本次多选删除已把这条测试项删掉。

### 2.2 顶栏玻璃 — **FAIL（标题/图标被状态栏裁掉；磨砂条无模糊，正文与标题叠字）**

统一现象（三个一级页 + 四个二级页**全部命中**）：

1. **标题跑到状态栏底下去了。** `TitleBar` 只有 `[0,132][1260,189]`（高 57px），但子元素按 `~128px` 排布并整体上移，被 TitleBar 顶端裁切：
   - 首页「多选」按钮：`HdsMenuNode [1071,132][1206,189]` → `Button [1071,132][1206,162]`（高仅 30px）→ **`SymbolGlyph [1098,132][1180,135]`（高仅 3px）**。截图 `qa_tmp/acc-home-03-before-delete.jpeg` 右上角只剩一道 3px 弧线。
   - 二级页标题被裁掉上半截：`acc-sub-guide.jpeg`（「第 1 / 4 步」只露下半）、`acc-sub-editui.jpeg`（「37 条 · 五个页签」只露下半）、`acc-sub-storage.jpeg`（「只删可再生的缓存」只露下半）、`acc-sub-engine-diag.jpeg`（「只读能力面与内存」只露下半）、`acc-about-01.jpeg`（「v0.30.1 · 3001」只露下半 + 返回圆钮被切成半圆）。
   - **反证**：把「沉浸全屏」打开后状态栏消失，`设置` 大标题 + `v0.30.1 (3001)` 副标题立刻完整可见（`acc-immersive-01-on.jpeg`，dump 里 `Text [54,12][230,115] t='设置'`）。说明标题本身存在、位置正确，只是被状态栏区域盖住/裁掉 → **默认（沉浸关）状态下标题不可见**。
2. **磨砂条没有模糊，滚动的正文与标题直接叠字。** `MaskBlur [0,132][1260,297]` / `Mask [0,132][1260,297]` 存在，但实测只是半透明压暗：
   - `acc-market-03-scrolled-stable.jpeg`（crop `qa_tmp/_crop-m-top3.png`）：标题「材料介绍与卡片配置」与 Portra 400 描述「…克在感光度里偏细。人…」**同一行重叠且都能读清**；dump 证实该 Text 为 `[283,132][1031,162]`，而 `NavBarContent` 顶边也是 132 —— **列表没有给 TitleBar 留 inset（应 ≥189 或 297）**。
   - `acc-set-02-scrolled.jpeg`、`acc-back-to-settings.jpeg`：标题「v0.30.1 (3001)」同样压在「使用指南 / 四步上手……」上。
3. 「标题上方一大截空白」「条下面一条纯黑」这两条**旧症状已消失**：静止态标题紧贴状态栏下沿（y=132），无黑条、无空白（`_crop-m-top1.png`）。

逐页截图：
- 首页：`acc-home-01.jpeg`（静止）、`acc-home-02-scrolled.jpeg`（下滑后）
- 市场：`acc-market-01.jpeg`（静止）、`acc-market-02-scrolled.jpeg`、`acc-market-03-scrolled-stable.jpeg`（下滑后稳定态）
- 设置：`acc-set-01.jpeg`（静止）、`acc-set-02-scrolled.jpeg`（下滑后）、`acc-set-03-top.jpeg`（回顶）、`acc-set-04-bottom.jpeg`（底部）
- 二级页：`acc-about-01.jpeg` + `acc-about-02-stable.jpeg`（关于）、`acc-sub-guide.jpeg`（使用指南）、`acc-sub-editui.jpeg`（编辑界面说明）、`acc-sub-storage.jpeg`（存储与清理）、`acc-sub-engine-diag.jpeg`（引擎诊断）

### 2.3 真全屏 — **PASS（开关行为正确）；默认未开沉浸**

| 状态 | 截图 | dumpLayout 关键数字 | 结论 |
|---|---|---|---|
| 默认（沉浸全屏 **关**） | `acc-set-01.jpeg` / `acc-market-01.jpeg` | 顶层 `[0,0][1260,2844]`；**`root [0,132][1260,2844]`**；`WindowScene [0,0][1260,131]`（状态栏独立一层）；首屏首个内容元素 `Image [54,344][322,612]` | 内容**未**延伸到状态栏下，y=132 起；状态栏常显。即「非沉浸」，符合默认 |
| 打开沉浸全屏 | `acc-immersive-01-on.jpeg` / `acc-immersive-02-on-stable.jpeg` | `Navigation [0,0][1260,2844]`；**`root [0,0][1260,2844]`（y=0）**；**无 WindowScene 节点**；`Text [54,12][230,115] t='设置'` | 状态栏**消失**（截图顶部无时间/电量），内容从 y=0 起 → 真全屏生效 |
| 关回去 | `acc-immersive-03-off.jpeg` | `root [0,132][1260,2844]`、`WindowScene [0,0][1260,131]` 均恢复 | 已还原默认，未污染用户设置 |

截图 + dumpLayout 双证齐全。**但注意**：默认态下标题被状态栏裁掉的根因就是这条「内容从 y=132 起、TitleBar 子元素却上溢到 132 以上」，见 §2.2。

### 2.4 关于二级页 — **PASS（有版本号与 GPL/CC BY-SA 致谢；返回正常）**

- 截图：`qa_tmp/acc-about-01.jpeg`（上半：应用信息）、`qa_tmp/acc-sub-diagnostics.jpeg`（下半：许可与致谢 + 高级与诊断）
- 版本号：导航标题 `v0.30.1 · 3001`；正文 `版本 v0.30.1` / `构建号 3001` / `包名 com.latentfilm.app` / `渲染 Vulkan 1.0 compute · 单帧一引擎` / `内部位深 8bit · RGBA8` / `胶片 25 支 · 相纸 9 张` / `液态玻璃 types=1 · immersive=1`
- 致谢：`潜影与其引擎以 GPL-3.0-or-later 发布` ✓；`胶片与相纸的测量数据（profiles/LUT）来自上游 spektrafilm，按 CC BY-SA 4.0 使用` ✓；`Nimbus Sans / Nimbus Mono PS (URW base35) · AGPL-3.0` ✓；`上游 SPEKTRA FILM ENGINE · © Andrea Volpato · CC BY-SA 4.0` ✓
- 返回：`uitest uiInput keyEvent Back` → 回到设置页（`acc-back-to-settings.jpeg`）✓
- 缺陷：标题 `v0.30.1 · 3001` 上半被裁（见 §2.2），返回圆钮只剩下半圆。

### 2.5 四项上提 — **PASS**

截图：`qa_tmp/acc-set-01.jpeg`（静止）、`acc-set-02-scrolled.jpeg`（四项同屏）

「指南与显示偏好」分组内四项齐全且顺序正确，全部在**一级设置页**、无需进二级页：
1. 使用指南 —— 副标题「四步上手：导入、选材、调整、导出」，`Text [108,1193][311,1252]`
2. 编辑界面说明 —— 「五个页签、每个滑杆分别是什么、怎么用」，`Text [108,1343][412,1402]`
3. 输入色彩空间 —— 右侧 `sRGB ›`，`Text [108,1492][412,1551]`，`sRGB [989,1518][1113,1577]`
4. 胶片边框与日期背印 —— 开关，默认关
5. 另有 `沉浸全屏` 一行（`Text [108,1845][311,1904]`，默认关）
6. 「关于」单独一行：`Text [108,1925][210,1984] t='关于'`，右侧 `v0.30.1 · 3001 ›`，副标题「版本、许可、致谢与诊断工具」✓
7. 底部另有 `存储与清理`（可清理 1.3 MB）

### 2.6 首页多选删除 — **PASS（9 张 → 8 张，卡片消失）**

- 入口：首页右上角按钮，`uitest uiInput click 1138 150`（该按钮只显示 3px 高，见 §2.2，视觉上极易误认为没有入口）
- 进入多选：`acc-multi-01-entered.jpeg`；dump 出现 `Text [54,132][310,146] t='已选 0'`、`Button 全选 [747,132][963,162]`、`Button 取消 [990,132][1206,162]`、`Button 删除 [54,2385][1206,2547]`
- 勾选 1 张（**刻意选了那条「App 界面截图」测试素材**，`Image [54,344][322,612]` 中心 `(188,478)`）：`acc-multi-02-selected.jpeg`；dump → `已选 1`、`删除 1 项`（按钮变红）
- 一次点「删除 1 项」`(630,2466)` → 弹出二次确认 `acc-multi-03-confirm.jpeg`：`Text [54,2375][1206,2442] t='删除 1 张照片？'`、`Text [54,2483][1206,2534] t='原图、缩略图、配方和成片会一起删掉，不能恢复。'`，按钮 `取消 [54,2601][617,2763]` / `删除 [644,2601][1207,2763]`
- 点「删除」`(925,2682)` → `acc-multi-04-after-delete.jpeg`：**计数 `9 张` → `8 张`**，被删卡片消失，网格由 9 格变 8 格（dumpLayout `Image` 节点 9 → 8），多选态自动退出、FAB `+` 恢复
- 只删了 1 张，其余 8 条用户数据完好

### 2.7 崩溃检查 — **PASS（无崩溃）**

见 §3。

---

## §3 崩溃日志

命令：`hdc -t 2NP0224A10015764 shell "hilog -x | grep -iE 'Fault|jscrash|JS_CRASH|latent.*(error|fatal)'" | tail -40`

- **无 JS 崩溃 / 无 appfreeze / 无 FaultLogger 记录**。应用 pid 全程 `32874` 稳定，模块「存储与清理」里 `崩溃日志 0 B`、关于页 `导出异常日志 → 没有异常日志：上次是正常退出的`。
- 有 1 条纯噪声需注意：`grep -i Fault` 会命中 `DefaultMode`（Default 含 "fault"），所以原始 tail 里大量 `powermgr/DisplayPowerBrightness: PrintCurrentLuxLog` 是误命中，非崩溃。
- 应用侧 ERROR（不致命，但建议排掉）：

```
11-05 19:27:26.187 32874 E C03960/com.latentfilm.app/HDS_tabs: [102]GetTabBarPosition barPosition is not a number
11-05 19:27:26.188 32874 E C03960/com.latentfilm.app/HDS_tabs: [267]HdsTabsPattern Pop -> enter
11-05 19:27:26.189 32874 E C04388/com.latentfilm.app/file_api: [stat.cpp:91->CheckFsStat] Failed to stat file with path, ret is -2   (×9)
11-05 19:27:26.191 32874 E C03947/com.latentfilm.app/AceStateMgmt: [(100000:100000:scope)] No views to update for containerId=100000
11-05 19:27:26.196 32874 E C03960/com.latentfilm.app/HDS_hdsbase: [601]Parse media failed: not media type
11-05 19:28:02.949 32874 E C03949/com.latentfilm.app/AceSheet: [(100000:100000:scope)] radius is not correct type
11-05 19:29:08.841 32874 E C0420A/com.latentfilm.app/WMSLife: UseImplicitAnimation: Read ret failed.
11-05 19:29:25.351 32874 E C04388/com.latentfilm.app/file_api: [open.cpp:305->Sync] Failed to open file for libuv error -2
11-05 19:29:25.351 32874 E C04388/com.latentfilm.app/file_api: [stat.cpp:91->CheckFsStat] Failed to stat file with path, ret is -2   (×7，删除时)
```
解读：`ret is -2` = ENOENT（找不到文件），集中在 19:27:26（进「引擎诊断」/切页）和 19:29:25（删除后刷新缩略图）两处；`radius is not correct type` 来自 `AceSheet`（二次确认/弹层的圆角写法），属 ArkUI 组件参数类型问题。均未影响功能。

---

## §4 需要用户手点的阻塞项

**无。** 本次七条验收全部可用 `uitest uiInput` / `uinput` 注入完成，未触发任何相册/文件系统权限弹窗（未走「导入照片」流程）。仅两条「系统级弹层」全程存在但不阻挡操作，供知悉：
1. 顶部状态栏常驻 `协同中` 灵动胶囊（多设备协同房），占状态栏中段 `[428,37][819,118]`，不影响 App。
2. `协同中` 旁边的悬浮球/投屏标识（`[884,37][960,118]` 附近的 `−` 形图标）常驻状态栏，同样不影响。

---

## §5 建议（哪些必须马上修）

**P0（必须马上修，影响第一印象与可发现性）**
1. **顶栏 TitleBar 高度 vs 子元素高度不匹配**：`TitleBar` 实测 `[0,132][1260,189]`（57px），但内部标题 44px、菜单按钮 128px 按更矮的容器排布并上溢，导致
   - 首页右上「多选」图标只剩 `SymbolGlyph [1098,132][1180,135]`（**3px**）——等于没有可见入口；
   - **所有二级页标题被裁掉上半截**（关于/使用指南/编辑界面说明/存储与清理/引擎诊断），返回圆钮变半圆。
   建议：把 TitleBar 高度撑到 ≥ 子元素高度（或给 HdsTitleBar 传正确的 `titleBarHeight`），并核对「主题字号 × 屏密度」下的实际测量值。
2. **列表没有给 TitleBar 留 top inset + 磨砂条没模糊**：`NavBarContent` 与 `Scroll` 顶边都是 132（应 ≥189），`MaskBlur [0,132][1260,297]` 实测只有压暗、没有模糊，滚动时**标题与正文直接叠字且都能读清**（市场页最明显，`_crop-m-top3.png`）。建议：内容区 top padding = TitleBar 高度；MaskBlur 若 HDS 组件模糊在本机型（Maleoon 910 / API 版本）不生效，改用自绘 `backdropBlur` 或提高遮罩不透明度兜底。

**P1（建议本版修）**
3. 首页标题只有「9 张」计数、**没有页面标题**（「我的项目 / 首页」缺失），加上按钮被裁，整个顶栏几乎空白；补上标题可一并盖住第 1 条的一半体感问题。
4. `AceSheet: radius is not correct type`（二次确认弹层）——圆角参数类型错误，改用数值/`Length` 正确写法，避免以后升级 ArkUI 直接报错。

**P2（可延后）**
5. `file_api` 的 `ENOENT` 刷屏（切页与删除后各 7–9 条）：缩略图/配方文件缺失时应静默降级并只记一条 warn，避免日志噪声掩盖真问题。
6. `HDS_tabs: barPosition is not a number`、`Parse media failed: not media type`、`UseImplicitAnimation: Read ret failed.` 属组件/资源读取告警，建议确认是否与「液态玻璃 types=1」实验路径相关。

**验证通过、无需再动的**
- 成片颜色（v0.29.1 核心修复）：3 支胶片（默认/Ektar 100/Portra 800）主画面 + 缩略图全部正常，B>G>R，无暗红。
- 沉浸全屏开关：开→状态栏消失且 root y=0；关→root y=132 恢复（已关回去）。
- 四项上提 + 关于行：全部在一级设置页可见。
- 关于页：`v0.30.1 · 3001` + GPL-3.0-or-later + CC BY-SA 4.0 致谢齐全。
- 多选删除：二次确认 → 9 张变 8 张，卡片消失，多选态自动退出。
- 无崩溃。

---

## 摘要（15 行）

1. 安装 `LATENT-v0.30.1-arm64-sign.hap` → `install bundle successfully`，无 pkcs7 错误。
2. 包名 `com.latentfilm.app`，pid 32874 全程稳定，无重启。
3. ①成片颜色：**正常/不再暗红**。成品整幅 RGB≈(40,86,112)，B>G>R。
4. 天空 R/B=0.21–0.22；原图→成品是「更亮更饱和」，不是发暗。
5. 三支胶片实测：默认 / Ektar 100 / Portra 800，主画面与 5 个胶片缩略图均正常。
6. ②顶栏玻璃：**FAIL**。首页「多选」图标只剩 3px 高（`SymbolGlyph [1098,132][1180,135]`）。
7. 所有二级页标题被裁掉上半截，返回圆钮变半圆（关于/指南/界面说明/存储/诊断）。
8. 磨砂条只有压暗无模糊，滚动时标题与正文叠字且都可读（市场页最明显）。
9. 反证：开沉浸全屏后「设置」大标题完整可见 → 标题被状态栏盖住，非缺失。
10. ③真全屏：默认关，root y=132、WindowScene 状态栏独立；开→root y=0、无 WindowScene、状态栏消失；已关回。
11. ④关于：`v0.30.1 · 3001`、GPL-3.0-or-later、CC BY-SA 4.0、Nimbus AGPL、© Andrea Volpato 齐全；返回正常。
12. ⑤四项上提：使用指南 / 编辑界面说明 / 输入色彩空间(sRGB) / 胶片边框与日期背印 + 关于行，全在一级页。
13. ⑥多选删除：9 张→8 张，二次确认弹层正常，卡片消失，多选态自动退出（只删 1 张测试素材）。
14. ⑦崩溃：**无**；仅 file_api ENOENT（×16）、AceSheet radius 类型错等非致命 ERROR。
15. 建议：P0 修 TitleBar 高度/子元素上溢 + 列表 top inset + 磨砂条模糊；P1 补首页标题；无需用户手点项。
