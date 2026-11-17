# v0.43.0 对比基准与调色样式 · 进度报告

> 角色：对比基准 + 调色 chip 样式子代理
> 根：`D:/12423/Documents/project/SpektraLab-oh`；模拟器 `127.0.0.1:5555`；真机 `2NP0224A10015764`
> 版本：**0.43.0 / 4300**
> 构建互斥：`while ps -ef | grep -E "hvigor|build-hap|build-app-release" | grep -v grep; do sleep 20; done` —— 每次构建前均判定空闲。

## 进度日志

- **12:52 (T+0)** 建报告；读 `S2Editor.ets` CanvasStage / `EditorVM.ets` 原图与几何状态机 / `geometryParams.ets`。
- **12:53 (T+1)** `EditorVM` 落几何预览缓存 `geoSourcePixmap`：限长边 1600 → `sourceCropFor` 裁切 → `rotate(90*n)` → `flip`；显影期 pending、`endRender` 补建；`beginOpen`/`closeProject` 释放。
- **12:56 (T+4)** `S2Editor` 的 `CanvasStage` 左窗/长按/缩略图带改读 `getGeoSourcePixelMap()`，新增 `@Monitor('vm.geoSourceVersion')`。
- **12:57 (T+5)** 调色 chip 统一为 `pillChip()`：28vp / 14vp 圆角 / 12fp / 10vp 内边距 / 8vp 间距；描边选中态，去掉满色药丸。
- **12:59 (T+7)** x86_64 构建成功（`LATENT-v0.43.0-x86_64-sign.hap` 27,935,826 B），装模拟器。
- **13:04 (T+12)** 模拟器复验 A：0°/90°/180° 左右同向，撤销同步，裁切后左窗同步；输出 `12/13/14/16` 截图。
- **13:09 (T+17)** 发现并修复第二排选中态不刷新：ForEach 复用节点不重跑 item generator，改为 builder 内 `pillOn(kind,index)` 读状态；材料子切换也接入同一 builder。
- **13:12 (T+20)** 第二排加 8vp 纵向间距；x86_64 重构建 `bc10f990`。
- **13:18 (T+26)** arm64 构建 `a1765e35`；`verify-release.sh` PASS；真机安装成功但锁屏。
- **13:21 (T+29)** 全量单测全绿；`check-invisibles` / `check-fr-table` 0 问题；写 `doc/00` 与 `doc/05-开发文档/106`。

## §1 几何预览实现与失效时机

**数据流**：`prepared source / source.jpg / mock frame` →（长边限 1600）→ `crop` → `rotate(90×turns)` → `flip(h,v)` → `geoSourcePixmap`。左窗、长按看原图、左缩略图、`startCompare()` 判据全部读它；右窗仍是引擎成片 `getPixelMap()`。两边只差胶片/印相/调色。

**代码位置**：

- `app/entry/src/main/ets/viewmodels/EditorVM.ets:361` `GEO_PREVIEW_LONG_EDGE = 1600`。
- `EditorVM.ets:816` 字段 `geoSourcePixmap / geoSourceKey / geoSourceSeq / geoSourceBusy / geoSourcePending` + `@Trace geoSourceVersion`。
- `EditorVM.ets:917` `getGeoSourcePixelMap()`（无缓存回落 `originalPixmap`，首帧不空）。
- `EditorVM.ets:3787` `geoSourceKeyOf()`（源尺寸 + `quarterTurns`/`flipH`/`flipV`/裁切矩形指纹）。
- `EditorVM.ets:3801` `invalidateGeoSource()`、`:3807` `flushGeoSource()`、`:3823` `buildGeoSource()`。
- `buildGeoSource()`：mock/prepared 空 → `mockFrame(900,600,NEUTRAL_PRINT,false)` + `mockGeometryFrame`；真机 → `preparedToPixelMap`，长边 >1600 `scaleSync(k,k)`；裁切 → `sourceCropFor(quarterTurns,crop)` → `await pm.crop(...)` → `await pm.rotate(90*turns)` → `await pm.flip(flipH,flipV)`；`seq` 丢弃过期结果；成功后替换、`geoSourceVersion++`、旧图 `setTimeout(0)` 释放。
- `S2Editor.ets:364/374` CanvasStage 的 `aboutToAppear` 与 `@Monitor('vm.originalVersion','vm.geoSourceVersion','vm.frameVersion')` 都读几何版；`:1434` `startCompare()`、`:1849` 长按、`:1852` 左窗 Image 全部改用。

**失效时机**：

| 事件 | 行为 |
| --- | --- |
| 几何提交（旋转/翻转/裁切） | `invalidateGeoSource()`，指纹变化 → 重建 |
| 换图 / 开项目 / 关项目 | 清 key、`seq++`、释放旧图，按新源重建 |
| 显影中 | 只置 `geoSourcePending=true`，不重建（不与引擎抢内存/线程） |
| `endRender()` | `flushGeoSource()`，显影结束才重建 |
| 几何未变 | key 相同直接返回，不重复解码/缩放 |

长边 1600：预览实际显示约 1047px 宽，1600 足够；1600×1067 RGBA 约 6.8 MB，远小于 12MP 原图。

## §2 对比验收数值

模拟器 1320×2856、density 3.5，mock 渲染（`--ps mockRender true`）。

| 状态 | 截图 | 图片节点 bounds | 宽高比 | 结论 |
| --- | --- | --- | --- | --- |
| 0° | `qa_tmp/shots-v0430/34-rot0-final.jpeg` | 1572×1047（横） | 1.501（3:2） | 左右同为 3:2 |
| 右转 90° | `32-rot90-final.jpeg` | `[137,365][1184,1937]` = 1047×1572 | **0.6663（2:3）** | 左右都竖图，对角线方向一致 |
| 再转 180° | `33-rot180-final.jpeg` | 1572×1047（倒置） | 1.501 | 左右都倒置，渐变左右反转一致 |
| 撤销两次回 0° | `34-rot0-final.jpeg` | 1572×1047 | 1.501 | 左窗同步回退 |
| 1:1 裁切 | `16-crop-applied.jpeg` | 636×635 | 1.002 | 左窗是裁切后构图，LIVE 600 |

90° 时左窗/右窗各约 **523.5×1572**（窗口比例 ≈0.333），左右窗内图像比例均 2:3。

## §3 chip 规格表

| 项 | 值 | 代码 |
| --- | --- | --- |
| 高度 | 28vp | `PILL_H`（`S2Editor.ets:154`） |
| 圆角 | 14vp | `PILL_R` |
| 字号 | 12fp | `PILL_FONT` |
| 左右内边距 | 10vp | `PILL_PAD` |
| 横向间距 | 8vp | `PILL_GAP`（Row/Scroll `space`） |
| 两排纵向间距 | 8vp | 第二排 `.margin({ top: PILL_GAP })` |
| 选中 | 1vp `#F2F2F2` 描边 + `#F2F2F2` 字 + `rgba(255,255,255,0.06)` 底 | `PILL_LINE_ON/TEXT_ON/FILL_ON` |
| 未选中 | 1vp `rgba(255,255,255,0.18)` 描边 + `#A1A1A6` 字 + 透明 | `PILL_LINE_OFF/TEXT_OFF` |
| 重置 | 12fp `#8E8E93`，与第一排同基线，高 28、minWidth 40 | `resetChip()` |

两排 + 材料子切换共用 `@Builder pillChip(label,index,kind,onTap,disabled)`（`S2Editor.ets:4402`）；`kind`：0=分组、1=参数、2=材料子切换。

**踩坑**：第一版 `pillChip(label, selected, ...)` 把 boolean 当参数，点「对比」后标题/滑杆更新但 chip 停在「温度」。根因：ForEach 用 key 复用节点时不重跑 item generator。修法 `S2Editor.ets:4391` 的 `pillOn(kind,index)` 在 builder 内部读状态：

```ts
private pillOn(kind: number, index: number): boolean {
  if (kind === 0) return this.gradeGroup === index;
  if (kind === 2) return this.materialSub === index;
  return this.knobIndex() === index;
}
```

## §4 dump / 截图

`qa_tmp/layout-grade-final2.json`：

```
第一排 [56,2128][217,2226] h=98   [245,…] [430,…] [619,…] [1123,…]
第二排 [86,2254][247,2352] h=98   [275,…] [464,…] [653,…] [842,…] [1031,…]
两排间距 2254-2226 = 28px = 8vp
```

- 98px ÷ 3.5 = **28vp**，两排一致；圆角同为 14vp。
- 材料页 `layout-material-final.json` 子 chip 同样 h=98。
- `qa_tmp/shots-v0430/30-grade-final.jpeg`：第一排第 1 项「基础」+ 第二排第 3 项「对比」均白描边，标题「对比」、hint「对比：明暗反差」。
- `qa_tmp/shots-v0430/31-material-final.jpeg`：材料页「胶片」选中，同一套描边胶囊（旧版满色琥珀已移除）。
- `26-grade-final.jpeg`：ForEach 修复前对照（选中态错位）。

## §5 回归

- `bash engine-ohos/tests/arkts/run.sh`：**全绿**。crop math 21、splitMath 全过、geometryParams 46、gradeParams 83；所有模块 `ALL OK`，exit 0。
- 模拟器 x86_64 sign HAP 27,936,271 B，sha256 `bc10f990`；0/90/180、撤销、裁切、两排 chip、材料子切换全部复验。
- 真机 arm64 sign HAP 27,789,631 B，sha256 `a1765e35`，`hdc install -r` 成功；`aa start` 后 PIN 锁屏（`40-device-home.jpeg` 仅指纹图标），未进入应用。

## §6 门禁

| 项 | 结果 |
| --- | --- |
| 单测 `run.sh` | 全绿 |
| arm64 + `verify-release.sh` | **RESULT: PASS**（在 `engine-ohos/` 内执行：`bash scripts/verify-release.sh dist/LATENT-v0.43.0-arm64-sign.hap`） |
| `check-invisibles.py .` | exit 0（0 处） |
| `check-fr-table.py` | 检查 130 个引用，问题 0 个 |
| `doc/00` | v0.43.0 |
| 版本号 | `versionCode 4300` / `versionName 0.43.0` |
| 新文档 | `doc/05-开发文档/106-v0.43-对比基准与调色样式.md` |

## §7 未验证

1. **真机锁屏**：PIN/指纹导致无法进入；真实 12MP JPEG 的几何预览解码耗时、内存峰值未测（模拟器仅 900×600 mock + prepared 小图）。
2. **超大图**：长边 1600 前仍要解码整图，45MP 首次入几何页可能有一帧回落原图，未测时延。
3. **裁切+旋转叠加**：`sourceCropFor()` 有 21 条单测，但真机 PixelMap 像素边界未逐像素比对。
4. **长按对比**：代码已切几何版，只验证了分屏左窗，长按手势截图未单独出。
5. **材料页 chip**：超出用户逐字范围（只点名调色两排），为兑现「与材料子切换同一套语言」而改；回滚点仅 `materialSubSwitch()` 一个 builder。
6. **颜色观感**：`#F2F2F2` / 18% 白描边未做仪器对比度测量，仅截图目检。

## 最后 14 行摘要

1. v0.43.0 完成两件事：对比基准跟随几何、调色 chip 统一描边胶囊。
2. 任务 A：`EditorVM` 新增 `geoSourcePixmap`，长边 1600，裁切→旋转→翻转。
3. 左窗、长按、缩略图、`startCompare()` 全部改用 `getGeoSourcePixelMap()`。
4. 失效：几何/换图/换项目失效；显影中 pending，`endRender()` 后重建。
5. 90° 验收：图片节点 1047×1572=0.6663（2:3），左右窗各约 523.5×1572。
6. 0°/180°/撤销/1:1 裁切均同步，截图 `32/33/34/16`。
7. 任务 B：chip 28vp 高、14vp 圆角、12fp、10vp 内边距、8vp 间距。
8. 选中 1vp #F2F2F2 描边+白字+6% 白底；未选中 18% 白描边+#A1A1A6。
9. 两排 + 材料子切换共用 `pillChip()`；修复 ForEach 不重跑导致的选中态卡住。
10. dump 两排 chip 高度均 98px=28vp，纵向间距 28px=8vp。
11. 截图：`30-grade-final`、`31-material-final`；对照 `26`。
12. 单测全绿；`verify-release.sh` PASS；`check-invisibles`/`check-fr-table` 0。
13. `doc/00` 升 v0.43.0，新增 `doc/05-开发文档/106`。
14. 未验：真机锁屏、12MP/45MP 时延、长按截图、描边对比度仪器测量。
