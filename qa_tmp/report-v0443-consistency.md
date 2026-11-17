# v0.44.3 参数行一致性收尾（进行中）

> 起点：模拟器装 v0.44.2（`qa_tmp/v0442/pr-s.png` / `pr.txt`）。三处不一致：`!` 位置、状态行前缀、chip 行右端硬切。
> 纪律：不整读 `pages/S2Editor.ets` / `components/PrintSlider.ets`；每 15 分钟追加。

## 2026-11-07 19:20 现状核对（源码）

- 三页参数行都走 `components/PrintSlider.ets` 的 `rowMode`：当前顺序 `圆钮 | − | 刻度尺 | + | 读数 | ! | 归零`。
- 调色页 `S2Editor.gradeDeck()` 传 `showHelp: false` → 调色没有「!」。
- 印相/前期 `paramHint()` 拼 `${label}：${short}`；调色 `gradeKnobHint()` 硬写 `色温：整体冷暖` → 状态行重复前缀。
- chip 行无左右渐隐：`paramChipRow()` / `gradeDeck()` 的横滑 `Scroll` 直接贴着屏幕边缘。

处理方向：`!` 收进 `PrintSlider` 圆钮右侧（18vp 圆 / 12fp / 24×24 热区，`showHelp=false` 不占位），
三页共用；状态行统一剥前缀；横滑 chip 行套 16vp 渐隐遮罩。
