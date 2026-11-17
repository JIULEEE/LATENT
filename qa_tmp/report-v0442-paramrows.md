# v0.44.2 参数行统一 + 曲线侧信道清理 报告

## 交付
- `components/PrintSlider.ets`：新增 `rowMode`（46vp 圆钮 | − | 刻度尺 | + | 读数 | ! | 归零），
  刻度尺/手势/触感/`onDraft`·`onCommit` 全保留；± 热区 44×44；读数 38vp·13fp。
- `pages/S2Editor.ets`：印相/前期 chip 行改 28vp 胶囊（`paramChipRow`）、参数行改 `PrintSlider rowMode`；
  调色 `gradeDeck` 也改用同一组件（去掉 ArkUI Slider）；状态行 18vp 显示参数说明；
  `paramKnobLabel()` 短名映射（局部对比→局对…）；删除 56vp 图标 chip 行。
- 关键修复：材料页不再复用 `deckChip` 显示印相提示（仍走诊断/空间标签）。
- 曲线侧信道：`CurveEditor.onDraft(index,x,y)` → `EditorVM.setCurveDraft(ch,index,x,y)` →
  `withCurvePoint(...,y,x)`；删除 `stageCurveX/clearStagedCurveX/takeStagedCurveX` 与模块级变量。
  NAPI 曲线入口本就收 20 个数，未改，因此未 `--rebuild-engine`（HAP 内 `liblatent.so` 仍为 19:01 构建产物）。
- 版本：`app/AppScope/app.json5` → 4402 / 0.44.2。

## 验收（模拟器 127.0.0.1:5555，x86_64，density 3.4，1vp=3.4px）
dump 文件 `qa_tmp/v0442/{pr,pr2,pr3,mf,mf2,sh2,gr,cv2}.json`。

| 参数行 | chip 行 | chip 底→圆钮顶 | 圆钮/滑杆中心 | 读数中心 | 归零中心 | 最大差 |
| --- | --- | --- | --- | --- | --- | --- |
| 印相·曝光 | [56,2191][1264,2289] | 2320-2289=31px(9.1vp) | 2398 | 2397.5 (`1.00`) | 2397.5 | 0.5px |
| 印相·M滤镜 | [56,2191][1264,2289] | 31px(9.1vp) | 2398 | 2397.5 (`0`) | 2397.5 | 0.5px |
| 前期·颗粒量 | [56,2191][1264,2289] | 31px(9.1vp) | 2398 | 2397.5 (`1.00`) | 2397.5 | 0.5px |
| 调色·温度 | [56,2195][1264,2293] | 2324-2293=31px(9.1vp) | 2402 | 2401.5 (`0`) | 2401.5 | 0.5px |

- chip 行高 98px ≈ 28.8vp；圆钮 46vp=156px。
- 点印相「曝光」圆钮：`1.18 → 1.00`；状态行由「参数已改 · 松手后重印（不重跑负片）」回到
  「曝光：印相曝光的倍率」。
- 状态行：`曝光：印相曝光的倍率` / `M 滤镜：品红（magenta）校色` / `颗粒量：颗粒强度倍率` / `色温：整体冷暖`。
- 曲线 x：RGB 中点 (660,1950)→(478,1950)，松手后中点圆心 482 → x≈0.304；状态「参数已改…」，引擎无侧信道
  （`grep stageCurveX app/entry/src/main/ets` = 0）。
- 撤销/重做：1.00→1.18（拖动）→撤销 1.00→重做 1.20，可撤销未坏。
- 截图：`qa_tmp/v0442/pr3.jpeg`、`sh2.jpeg`、`gr.jpeg`（同 `t.jpeg`）、`cv2.jpeg`。

## 门禁
- `bash engine-ohos/tests/arkts/run.sh` rc=0（含 gradeParams 83/83；侧信道用例改写为显式 x + 断言函数已删）。
- arm64：`bash engine-ohos/scripts/build-hap.sh --app --abi arm64` → `dist/LATENT-v0.44.2-arm64-sign.hap` 27,815,604 B（x86_64 sign 27,962,238 B）。
- `verify-release.sh` → **RESULT: PASS**。
- `check-invisibles.py .` 0 问题；`check-fr-table.py` 150 引用 0 问题。
- 版本码回读：4402 / 0.44.2；HAP 内 x86_64 `liblatent.so` 2026-11-07 18:59，arm64 19:01；module.json versionCode=4402。

## 遗留
- 真机锁屏（2NP0224A10015764）无 Vulkan 的模拟器只能验排版/读数/交互，不能验出图。
- 撤销后 `dirty` 不清，「参数已改」会保留（v0.44.1 已记录的既有行为，不在本批范围）。
