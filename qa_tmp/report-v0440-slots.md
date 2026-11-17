# v0.44.0 槽位与圆钮 · 验证报告（续）

## 2026-11-07 起步核查
- app.json5 = 4400 / 0.44.0 ✅
- S2Editor.ets：slotHeader():2535（tab3=gradeGroupRow+statusLine；tab0=materialSubSwitch+statusLine；else infoRow）
  statusLine():2559 固定 SLOT_STATUS_H=18、右对齐；slotStatusText():2572
  gradeGroupRow():4544（族 chip + Blank + 重置），PILL_H=28，与 materialSubSwitch() 的 MATERIAL_SUB_H=28 同高
  gradeDeck(): 参数 chip 行 → paramKnob():4409（GEO_BTN_SIZE=46，borderRadius 23，点击 zeroGradeKnob）→ 滑杆+数值+归零
  materialCards():2514 只放卡片行（子切换已上移）
- CropOverlay.ets:130-142 已改为直接调用 gridLine()/cornerL() 四次/四次（不用 ForEach），坐标每次重建现算 → 需 dump 复验
- 未见 doc/108；qa_tmp/report-v0440-slots.md 本次创建
