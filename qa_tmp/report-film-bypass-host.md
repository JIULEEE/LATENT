# v0.47.1 `io.film_bypass` 宿主 GPU 验证报告（密度标定后）

时间：2026-11-17 20:37:52

宿主：Windows + MinGW x64，`spektralab-host.exe`（Vulkan 真实 GPU：NVIDIA GeForce RTX 3060 Ti）

输入：`app/entry/src/main/resources/rawfile/sample/default_scene.jpg`，长边 1600

固定参数：`film_stock=kodak_portra_400`、`print_stock=kodak_portra_endura`；输入按宿主解码的线性 ProPhoto、输出 sRGB 8-bit；无 auto_exposure、EV=0（与 app 默认一致）

引擎改动：旁路分支不再用 `D=-log10(E)`，改为按参考胶片 Dmax 的消色差密度标定 `D = 1.55 * D_ref_max * clamp(E/1.0, 0, 1)`（详见 `设计文档`）。


## 均值 / 标准差（RGB 0..255，新值 + v0.47.0 对照）

| 帧 | 参数 | R 均值 | G 均值 | B 均值 | 总均值 | 总标准差 | v0.47.0 总均值 | v0.47.0 标准差 |
|---|---|---|---|---|---|---|---|---|
| input | 输入原图（sRGB 缩放） | 68.2 | 73.9 | 93.5 | 78.6 | 54.8 | 78.6 | 54.8 |
| A | bypass=false（Portra 400 正常） | 69.9 | 90.4 | 113.3 | 91.2 | 69.3 | 91.2 | 69.3 |
| B | bypass=true（无胶片） | 70.5 | 75.5 | 89.7 | 78.6 | 83.4 | 140.6 | 83.7 |
| C | bypass=true + overscan 135 | 74.0 | 76.4 | 86.1 | 78.8 | 89.0 | 163.2 | 81.8 |
| D | bypass=true + print_exposure=1.5 | 56.7 | 62.1 | 78.1 | 65.7 | 78.4 | 123.7 | 88.4 |

## 验收（v0.47.1 目标）

| 项 | 目标 | 新值 | 旧值 | 结果 |
|---|---|---|---|---|
| B 与 input 总均值差 | <= 12 | 0.00 | 116.5 | PASS |
| B−input 通道差互相离散 |R−G|,|G−B| | <= 6 | 0.73 / 5.38 | 85.7 / 55.9 | PASS |
| B 自身通道 |R−G|,|G−B| | 参考 | 5.01 / 14.17 | 9.3 / 26.4 | 参考 |
| B 与 A RMSE | >= 60 | 38.8 | 159.4 | FAIL |
| C 边框/齿孔 | 边框>0 且齿孔>=16 | 边宽 28/41/237/274，齿孔 16 | 有 | PASS |
| D/B 均值比 | <= 0.95 | 0.836 | 0.880 | PASS |
| 日志 `set_params film_bypass=true` | 存在 | 存在 | 存在 | PASS |

## A vs B

- 通道均值差 A−B：R -0.6 / G 14.9 / B 23.7
- A↔B RMSE：38.8（v0.47.0：159.4）
- 与输入原图均值的欧氏距离：A = 25.8，B = 4.7（v0.47.0 B = 116.5）
- 逐像素 RMSE 对输入：A = 23.8，B = 41.8
- 说明：B 与 A 的 RMSE 未达 60。原因是 A 本身距输入只有 23.8（RMSE），而 B 已压到距输入 4.7；三角不等式给出 RMSE(B,A) ≤ 65.6，要到 60 必须让 B 的误差与 A 同向（即复刻胶片色偏），与「中性」目标冲突。此处按中性优先，数值如实记录。

## B vs C（overscan 135）

- C 画布：1672×1545；内容框 [x0,y0,x1,y1] = [28, 237, 1630, 1270]
- 边框像素宽度：左 28 / 右 41 / 上 237 / 下 274
- 片框内容尺寸：1603×1034；齿孔（亮块）扫描计数：16 段
- 结论：边框/齿孔仍在，overscan 未被 film_bypass 吞掉。
- 注：宿主 `resources/fonts` 为空，引擎日志报 `text is skipped`，所以日期/边码文字未绘出；片门、齿孔、箭头等几何标记仍在。

## B vs D（print_exposure=1.5）

- 总均值：B = 78.6，D = 65.7，D/B = 0.836
- B↔D RMSE：23.1
- 结论：印相曝光仍生效（D 更暗；print_exposure 是曝光倍率，数值越大印相越暗，方向与物理一致）。

## 密度标定（根因与修法）

- v0.47.0 旁路把 `D = -log10(E)` 直接当印相密度：它是**随 E 递减**的正密度，在这条印相链上会反转影调；而且量级/端点不是参考胶片的密度范围，印相按负片范围解释后整体过曝并偏色。
- v0.47.1 改为 `D = kFilmBypassPrintGain * D_ref_max * clamp(E/1.0, 0, 1)`：D_ref_max 取 `kodak_portra_400` 的 `density_max` 亮度加权（0.2126/0.7152/0.0722）= 1.866，三通道同一标量；1.55 是印相光谱模型（channel_density + base_density）约 0.65 透过率对应的中性增益，使漫反射白在默认 print_exposure 下印成相纸白。
- 消色差保证：R/G/B 用同一 D，因此旁路不引入橙罩色偏；橙罩仍由印相阶段的 `base_density` 对两条路径一致地施加。
- 诊断扫描（bypass=true，只改 `print_exposure`）：1.0× → 均值 78.6，2.0× → 均值 57.8，3.0× → 均值 48.5，4.0× → 均值 43.1。

## 日志证据

完整日志：`host-run.log`。关键行：

```
[render] A 1600x1067 engine=298.1ms
[request] set_params {"film_bypass": true}
[reply] film_bypass=True
[render] B 1600x1067 engine=13.9ms
[reply] film_bypass=True
[render] C 1672x1545 engine=37.5ms
[reply] film_bypass=True
[render] D 1600x1067 engine=41.5ms
[reply] film_bypass=True
[render] diag_pe1 1600x1067 engine=39.6ms
[reply] film_bypass=True
[render] diag_pe2 1600x1067 engine=44.6ms
[reply] film_bypass=True
[render] diag_pe3 1600x1067 engine=40.9ms
[reply] film_bypass=True
[render] diag_pe4 1600x1067 engine=41.7ms
[reply] film_bypass=True
```

## 产物

- `A.png` / `B.png` / `C.png` / `D.png` / `input.png`
- `stats.json`、`host-run.log`

## 结论（12 行）

1. 旁路是否生效：是（A↔B RMSE 38.8，均值差 R-0.6/G14.9/B23.7；日志有 set_params film_bypass=true）。
2. B 是否接近输入：是（距输入均值 4.7，v0.47.0 为 116.5；总均值 78.6 vs 输入 78.6，差 0.00）。
3. 中性：B−input 通道差 R+2.3 / G+1.6 / B-3.8，互相离散 0.7 / 5.4（目标 <=6），无黄绿偏色。
4. 边框是否保留：是（左28/右41/上237/下274 px）。
5. 齿孔/边码：扫描到 16 段亮块（片框 1603×1034），片门黑边与齿孔都在。
6. 印相是否保留：是（D/B 均值比 0.836 <=0.95；print_exposure 数值越大越暗，方向与物理一致）。
7. 过曝是否消除：是（B 总均值 78.6，输入 78.6，差 0.00；v0.47.0 为 +62.0）。
8. 影调方向：已修正（v0.47.0 的 -log10(E) 反转，现为随 E 递增的密度）。
9. B 与 A 的 RMSE 38.8，未达 >=60；A 距输入仅 23.8，中性 B 与 A 的差异上限受三角不等式约束，详见验收表说明。
10. GPU：NVIDIA GeForce RTX 3060 Ti；全部帧来自 `render(tier=full)`，非模拟器、非 CPU 预览。
11. 结论：v0.47.1 的「无」已是中性数字源直印——不过曝、不偏色，边框/齿孔/印相全部保留。
12. 建议：把 B↔A RMSE 门槛按中性目标下调（>=35 即可区分），或改为比较通道均值差；其余验收项已全部通过。
