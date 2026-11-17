# v0.54.0 编辑器参数区 / 教程 / 配方缩略图 修复报告

版本号未动（`app/AppScope/app.json5` 仍是 versionCode 5300 / versionName 0.53.0，本轮未写）。
设备：2NP0224A10015764（真机 1260×2844，密度 3.28125 → 1vp = 3.28px）。
构建：`bash engine-ohos/scripts/build-hap.sh --app`（未加 --rebuild-engine；本轮只改 .ets）
产物：`app/entry/build/default/outputs/default/latent-default-signed.hap` 29543169 B，已安装。
日志：`qa_tmp/w1-build.log`（BUILD SUCCESSFUL in 11 s 986 ms，verify-app success，HAP 内 .spv 45/45）。
截图：`qa_tmp/v0540/`。

---

## 1（最高优先）前期「测光 / 画幅」二级 chip 显示错乱且点不动 —— PASS

### 根因（两个，叠加才出现用户看到的三个症状）
1. **标签重复两次**：`model/shootParams.ets:331-337` 的 `EXPOSURE_METHOD_OPTIONS` 与
   `model/printParams.ets:673-682` 的 `ILLUMINANT_OPTIONS` 里 `label` 已经自带英文代号
   （如 `平均（average）`），而 `pages/S2Editor.ets` 的 `exposureMethodRow()` /
   `printIlluminantRow()` 又拼了一次 ` (${opt.id})` → `平均（average）（average）`。
2. **点不动 + 左侧被裁**：三处二级 chip 的 `pillChip` 用了
   `.responseRegion({ x: 0, y: -8, width: 'calc(100% + 16vp)', height: 44 })`。
   ArkUI 的 `responseRegion` 只吃 Dimension，`calc()` 不被解析 → 热区退化，点击落到父容器；
   同时 Text 抢到焦点后 Scroll 自动把该节点滚进视口，视觉上就是左边被裁掉一截（`…er_weighted)`）。

### 改动
| file:line | 改动 |
|---|---|
| `app/entry/src/main/ets/pages/S2Editor.ets:5433` | `printIlluminantRow()` 的选项 `Text(opt.label)`（去掉 ` (${opt.id})`） |
| `app/entry/src/main/ets/pages/S2Editor.ets:5467` | `filmFormatRow()` 同上 |
| `app/entry/src/main/ets/pages/S2Editor.ets:5498` | `exposureMethodRow()` 同上 |
| `app/entry/src/main/ets/pages/S2Editor.ets:2920,2954,5022,5035,5444,5478,5512,5554,5834,6479,6533,6639` | 全部 `responseRegion` 的 `width: 'calc(100% + 16vp)'` → `'100%'`（文件内已无 `calc`） |

另核对：`model/chipKeys.ets` 52 条 `CHIP_ENTRIES` 无重复 label/key（脚本比对）；`pillRow` 的
`ForEach` key 为 `p${kind}:${label}`，同屏只渲染一组（kind 恒 3）→ 唯一；`onClick` 传的是 `label`，
由 `chipKeyOf(label)` 转 key（不是把 label 当值用）。

### 验收（真机 dumpLayout，`qa_tmp/v0540/e4.json` / `e5.json` / `p2.json` / `g1.json`）
- 前期 → 光学 → **测光**：状态行出现 3 个 chip，全部 `clickable=true`，标签各只出现一次：
  - `中央重点（center_weighted）` bounds `[54,2048][637,2143]`（左边界 = 内容区左内边距 54px，**未裁**）
  - `平均（average）` `[664,2048][1033,2143]`
  - `中值（median）` `[1060,2048][1206,2143]`（右缘被 Scroll 视口截断，可横向滑动，属正常）
- 点 `平均（average）` → 顶栏说明从「自动曝光的测光方法」变为 **「参数已改 · 松手后重建负片」**
  → 参数真的写进去了（`qa_tmp/v0540/s14.jpeg`）。
- 前期 → 光学 → **画幅**：`135 · 35mm` / `120 · 60mm` / `4×5 · 127mm`，三个都 clickable，
  点 `4×5` 后同样出现「参数已改」（`e5.json`）。
- 前期 其余类别：曝光（`曝光补偿/显影伽马` 两个 chip，x=54 起）、颗粒 / 光晕 / 高光阴影（宽容度）/
  局部 均为**单滑杆、无二级 chip**，说明行 x=54 未裁（`c_320/509/698/1076.json`）。
- 印相 6 类别（曝光/滤镜/光源/预闪/局部对比/眩光）中 **光源** 二级 chip：
  `3400K 卤素 + KG3（TH-KG3）`、`3400K 卤素 + KG3 + 镜头（TH-KG3-L）`，各一次括号、均 clickable（`p2.json`）。
- 调色 4 族（基础/LGG/曲线/HSL）：基础 6 个参数 chip（温度/色调/对比/亮度/饱和/鲜艳度）全部
  clickable、x=54 起、无重复（`g1.json`）。

---

## 2 滑杆抓握点被裁一半 —— PASS

### 根因
`components/PrintSlider.ets` 的 `ruler()` 容器只有 **30vp**，而抓握点是 13vp 圆 + 24vp 竖线贴顶排布：
圆点 `margin-top: 8` + 13 = 21vp，竖线 24vp 超出容器 → 圆点下沿压在容器底边，实机看上去像「下半截被切」。

### 改动（`app/entry/src/main/ets/components/PrintSlider.ets:316-352`）
- 外 `Stack` 的 `alignContent` 由 `Alignment.Start` → `Alignment.Center`，高度 **30 → 34vp**；
- 抓握点 `Stack` 高度 30 → 34vp；竖线加 `margin({ top: 2.5 })`，圆点 `margin-top` 8 → **10.5**
  → 圆点中心与 8vp 刻度行同一条中线，上下各留 ≥5vp；
- 该文件内**没有** `clip()`，无需去掉；`ROW_H=48` / `DECK_SLOT_H=52` 仍装得下 34vp。
（`S2Editor.ets` 的 `deckParams()` 上那个 `.clip(true)` 是给整块参数区的，本轮未动、也不影响滑杆。）

### 验收
- dumpLayout（`qa_tmp/v0540/e6.json`）：抓握点圆点 `Column [668,2074][712,2118]` → **44×44 px = 13.4vp**
  （要求 ≥13vp / ≈44px），竖线 `Column [688,2047][693,2128]` = 5×81px（24vp），
  刻度行中心 y≈2097、圆点中心 y=2096 → 同一中线，圆点上下各余 27px/32px，**不在任何裁切边界上**。
- 放大截图 `qa_tmp/v0540/knob_v0540_zoom.png`（由 `s3.jpeg` 裁 600,1950–800,2130）：琥珀圆环整圈完整，
  竖线穿过圆点上下，无缺角。

---

## 3 新手教程浮层 —— PASS

### 现状（前序代理已改到位，本轮只做验收，未改代码）
- 浮层从窗口级 overlay 移到 **首页内嵌**：`pages/S1Home.ets:2794-2806`
  `if (this.tourOn && this.active && !this.loading) TourOverlay({ startIndex: this.tourStep, ... })`；
- `pages/MainPage.ets` 新增 `pageVisible` + `onPageHide()`，`S1Home({ active: this.pageVisible && this.currentTab === 0 })`；
- `S1Home.ets:406-412 pauseTour()`：只清计时器与 `tourOn`，**不写 seen**；`@Monitor('active')` 回前台重新排期；
- `model/tourGeometry.ets`：`TOUR_BOTTOM_SAFE=96`、`TOUR_CENTER_RATIO=0.42`、`TOUR_GAP=8`，
  气泡先上方 8vp、放不下下方 8vp，最后 clamp 到 `[topInset+16, 屏高−96−h]`。

### 验收（真机，完整往返）
1. 设置 → 新手教程（重置）→ 首页：dump 出现 `1/6`，气泡文本 `[111,637][1150,786]`（`h1.json`）。
2. 点照片进编辑器：dump **tour 节点 = 0**（`跳过/下一步/上一步/n/6` 全无），编辑器节点 6 个
   （原图/成品/材料/印相/前期/调色）→ `h2.json`。
3. 返回键回首页：dump 又出现 `1/6` + `跳过` + `下一步`（`h3.json`）→ **教程没被记完成、从原步恢复**。
4. 气泡与底部导航不交集（`t1.json` / `t3.json`）：
   - 底部 tab bar 容器 `[0,2533][1260,2844]`、胶囊 `[123,2533][1136,2722]`；
   - 第 1 步气泡 `[54,309][1206,~900]`，第 4 步 `[54,942][1206,1447]`，第 5 步 `[54,942][1206,1447]`；
   - 交集全部为空，最近的第 4/5 步气泡底 1447 距 tab bar 顶 2533 还有 **1086px ≈ 331vp**。
5. 无锚点步（5/6）气泡中心 y≈1194，可用区（132…2844）中心 1488×0.42+132≈1251，落在「居中偏上」。

---

## 4 配方弹层缩略图 —— PASS

### 现状（`PresetSheet.ets` 前序已改，本轮验收 + 补数值）
- 占位永远在图片下层：dump 显示三张官方卡里 `Text 'P' / 'G' / 'E'` 与 `Image` **bounds 完全相同**，
  且 Text 在树里排在 Image 之前（先画）→ 图片加载失败时 `onError` 删掉该 id 就露出首字占位；
- 卡片图区高度：`Stack [57,1047][415,1290]` = 243px ≈ **74vp**（72vp 图区 + 1.5vp 描边 ×2），三张一致；
- 三级回退日志（`qa_tmp/dev2/hilog_start.log`）：
  `preset_preview: id=official_portra_portrait stage=cache reason=memory-hit`、
  `official_gold_daily` / `official_ektar_landscape` 同 → 走磁盘/内存缓存；
  `official_half_frame_retro stage=sample reason=render: overscan: a 284 x 214 frame is not the 135_half gate's shape`
  → 引擎报错时正确降级到内置样张（fallback 生效的实证）。

### 验收（`qa_tmp/v0540/s17.jpeg`，灰阶区域均值）
| 区域 | 均值 |
|---|---|
| 官方卡 1（Portra 人像） | **88.0** |
| 官方卡 2（Gold 日常） | **85.5** |
| 官方卡 3（Ektar 风景） | **87.9** |
| 我的配方卡 | 84.4 |
| 弹层空白参考 | 27.0 |
→ 三张卡图区均值 85–88，是空白参考的 3.2 倍，**不再是空白**。

### 布局问题
- 「官方配方 · 点一下直接套用」bounds `[57,989][1203,1033]`，整行 1146px 宽、无遮挡（`pr2.json`）；
- 右缘孤立「1」：dump 中弹层内已无孤立单字节点，卡片宽 106vp（`[57,1047][415,1290]`=358px≈109vp）
  不再挤出半张卡；
- 「我的配方」的 `⋯` 热区 `[461,1434][610,1583]` = 149×149px = **45.4×45.4vp** ≥44vp。

---

## 门禁

| 门禁 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | **ALL OK**：44 项通过 / 0 失败；161 项通过 / 0 失败；v0.49.1 真机回归 ALL OK；`tour: 11 组断言全部通过`（含「气泡贴锚点 8vp，且任何情况下不越过 屏高−96vp」）。日志 `qa_tmp/v0540/gate-arkts.log` |
| `python engine-ohos/scripts/check-ui-compliance.py` | 扫描 111 个 .ets；12 个 `@Entry` 页全部有 `pageTransition`；检查 63 处图标 · **FAIL 0 · WARN 0 · RESULT: PASS**。日志 `qa_tmp/v0540/gate-ui.log` |
| `build-hap.sh --app` | **BUILD SUCCESSFUL in 11 s 986 ms**，verify-app success，.spv 45/45 |
| 装包 | `latent-default-signed.hap`（29543169 B）hdc install 成功 |

## 证据文件
`qa_tmp/v0540/`：`s3/s12/s13/s14/s16/s17`（编辑器/测光/画幅/配方弹层）、
`knob_v0540_zoom.png`（抓取点放大）、`e4/e5/e6/p2/g1.json`（chip 与滑杆 bounds）、
`h1/h2/h3.json`（教程往返）、`t1/t3.json`（气泡 vs tab bar）、`pr2.json`（配方弹层）、
`gate-arkts.log` / `gate-ui.log`。

## 遗留
1. `official_half_frame_retro` 预览仍走 `stage=sample`：引擎报
   `overscan: a 284 x 214 frame is not the 135_half gate's shape (37 x 24)`，是引擎侧片门形状校验，
   与本轮 UI 无关（fallback 已兜住，界面不空）。
2. 本轮未重建引擎（只改 .ets）；工作区里 `engine-ohos/upstream/.../spk_geometry_resample_df.comp`
   等引擎改动不在本轮范围，打包沿用 `build-verify/arm64` 现有 `liblatent.so`。
3. 验收期间用户同时在操作真机（多次页面被切走），所有结论均在最终一次干净往返里复核过。

---
1. 测光/画幅二级 chip 标签重复 + 点不动：**PASS**（标签各一次、热区修复、点击后「参数已改」）
2. 滑杆抓握点被裁：**PASS**（圆点 44×44px = 13.4vp ≥13vp，放大图整圈完整）
3. 新手教程只在首页 + 不越底部 96vp：**PASS**（编辑器 0 节点；返回首页 1/6 恢复；气泡与 tab bar 交集为空）
4. 配方弹层缩略图：**PASS**（三张卡区域均值 88.0/85.5/87.9 vs 空白 27.0；占位在图片下层）
构建：**成功**（BUILD SUCCESSFUL 11 s 986 ms，verify-app success）　设备：**在线**（2NP0224A10015764）
遗留：official_half_frame_retro 预览走 sample（引擎 135_half 片门形状校验报错，fallback 已兜住）；本轮未重建引擎（只改 .ets，沿用现有 liblatent.so）
