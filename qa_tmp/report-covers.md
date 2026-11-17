# 素材：边框 / 相纸卡片重画（v0.20.1 素材侧）

生成脚本：`engine-ohos/scripts/gen-material-covers.py`（PIL + numpy，固定种子，可重复）
产出：`app/entry/src/main/resources/rawfile/spk/covers/{frame,paper}_*.png` 共 17 张，320×400
目检拼图：`qa_tmp/covers-sheet.png`（5 列，17 张）

只动了素材与生成脚本；`app/entry/src/main/ets/` 下一个字节都没碰（卡片接线是另一个子代理的事）。

---

## §1 每张卡画什么（一句话表）

### 边框卡（10）

| 卡 | 片窗比例 | 画面 |
| --- | --- | --- |
| `frame_135` | 3:2 横（1.492） | 竖向黑白片基条几乎满幅，左右各 **4 个**齿孔，横构图片窗 216px 宽，边码 `KODAK 400TX 135` + 底部帧号 `12` |
| `frame_135_half` | 4:3 竖（0.75） | 同一条片基但片窗是**竖构图**（140px），左右各 7 孔、孔距更密，边码 `ILFORD HP5 135` + 帧号 `18A`，用来和全画幅一眼分开 |
| `frame_135_xpan` | 2.708:1（XPAN） | 极扁片窗 + 棕调片基，齿孔列被片窗高度限制压成 6 孔，边码 `KODAK XPAN 135` + 右侧竖条条码 + 帧号 `7` |
| `frame_120_645` | 4:3（1.349） | **120 版式：没有齿孔**，棕褐片基 + 上下细边线/边刻，片窗上留白处印大数字 `645`（上标 `120`），左边码 `120 645 FORMAT 12` |
| `frame_120_6x6` | 1:1 正方 | 中性深灰片基 + 正方片窗，大数字 `6x6`，边码 `120 6x6 SQUARE`，与 `6x12` 靠片窗比例 + 片基冷暖区分 |
| `frame_120_6x7` | 1.241（6×7） | 暖棕片基（120 里最偏红的一张）+ 近方横片窗，大数字 `6x7` |
| `frame_120_6x8` | 1.357（6×8） | 墨绿灰片基（唯一带绿的一张）+ 横片窗，大数字 `6x8` |
| `frame_120_6x9` | 1.5（6×9） | 灰橄榄片基 + 3:2 横片窗，大数字 `6x9` |
| `frame_120_6x12` | 2:1 宽幅 | 近黑中性片基 + 2:1 片窗，大数字 `6x12`，片基最暗、片窗最宽，一眼区别于 `6x9` |
| `frame_120_6x17` | 3:1 超宽 | 棕褐片基 + 3:1 只有一条带子的片窗，大数字 `6x17`，上下大面积留片基（真实 6×17 就是这样） |

所有边框卡的共同构件：3px 黑片窗边框、片窗内**中性灰影像占位**（极淡天光渐变 + 一道软地平线 + 一点太阳光斑，绝不用纯白）、片窗上下露出的**邻格残影**（压暗 55% 并模糊，读作「同一条底片上的相邻格」）、旋转 90° 的边码/条码、片条两侧的深色投影。

### 相纸卡（7）

| 卡 | 纸基 | 画面 |
| --- | --- | --- |
| `paper_kodak_portra_endura` | 暖白 (243,231,206) | 米白纸样 + 斜向柔光 + 云斑/纤维，中上部 176px 暖调小印样（下沿留宽白边 + 投影），右下 `PORTRA ENDURA / RA-4 F` |
| `paper_fujifilm_crystal_archive_typeii` | 冷白偏青 (222,234,238) | 青白纸样 + 冷调印样（青灰天 + 深灰地面），右下 `CRYSTAL ARCHIVE II / RA-4 CA` |
| `paper_ilford_multigrade_iv_rc` | 中性白 (231,231,225) | 中性白纸 + **灰度**印样（黑白纸就该是灰的），右下 `MULTIGRADE IV RC / B&W RC` |
| `paper_kodak_endura_premier` | 暖白 (246,236,213) | 最亮的暖白纸 + 暖调印样居中偏下，右下 `ENDURA PREMIER / RA-4 F` |
| `paper_kodak_supra_endura` | 中性偏暖 (237,235,226) | 中性纸 + 印样压在偏下位置（hint 0.54），右下 `SUPRA ENDURA / RA-4 N` |
| `paper_kodak_ultra_endura` | 高饱和暖白 (249,234,205) | 最黄的一张纸样（模拟 Ultra 的高饱和基色），右下 `ULTRA ENDURA / RA-4 F` |
| `paper_kodak_ektacolor_edge` | 冷白 (223,231,240) | 偏蓝的纸样 + 最宽的印样（182px）+ 最暗的印样影调，右下 `EKTACOLOR EDGE / RA-4 E` |

相纸卡共同构件：纸样本体（占据卡片 264×344，四角留出深底 → 有「一张纸」的边缘感）、四边内侧压暗 + 顶部高光、低频云斑（σ≈1.2%）、纤维短线、一道斜向柔光，中上部 55%~57% 宽的小印样（暖色太阳高光 + 中性灰渐变 + 地平线），印样下方投影，纸种英文名 ≤14px（字高实测 9–11px）。

---

## §2 脚本改了什么

`engine-ohos/scripts/gen-material-covers.py` 从「色块 + 灰框」重写为参数表驱动：

1. **常量表**（改观感只改这里）
   - `FRAME_CARDS`：10 条，字段 `id / ratio / win_w / family / base / holes / edge / note`。`ratio` 直接抄 `model/frameParams.ets` 的 `FRAME_FORMATS.ratio`，片窗高 =`win_w / ratio` 反算，所以「片窗比例 = 该画幅比例」是数据保证的，不是手画的。
   - `PAPER_CARDS`：7 条，字段 `id / base / tone / size / hint / label / sub`（`tone` 决定印样调子 warm/cool/neutral/bw，`size` 印样宽，`hint` 印样纵向位置）。
2. **可重复性**：`seed_of()`（不能用内置 `hash()`，字符串 hash 每进程都变）+ `rng_for()` 按卡片 id 派生随机流；`font()` 用 Pillow 自带可缩放字体，不依赖系统字体。同一份脚本每次产出**逐字节一致**。
3. **省体积的画法**（PNG 对逐像素噪声极其敏感）
   - `grain(sigma=0.06~0.07)`：颗粒压到 1 以下，8bit 真彩不产生色带；
   - `soft_noise()`：低频斑块（低分辨率噪声放大），比全分辨率噪声省一个量级；
   - 相纸卡走 `palette_first=True` 路径：真彩要 61–66 KB（超限），256 色调色板 46–48 KB 且肉眼无差；边框卡真彩只要 38–50 KB，保真彩。
   - `shrink_png()` 兜底：真彩 >58 KB 才降色深，>60 KB 直接报错让 `--check` 失败。
4. **构件函数**：`backdrop()`（深底 + 顶部光晕）、`photo_patch()`（灰渐变 + 地平线 + 山脊 + 太阳光斑，`tone` 参数出暖/冷/灰三种）、`vtext()`（旋转 90° 边码）、`draw_frame_card()` / `draw_paper_card()` / `contact_sheet()`。
5. **齿孔间距**：`pitch = max(hole_h + 6, (win_h + 18) / holes)`。没有这个下限时，XPAN 那种扁片窗会把 6 个孔挤成一列（孔距 16.2 < 孔高 15）——第一次目检抓到的 bug。齿孔也改成「亮色冲孔 + 冲孔内阴影」而不是深色块。
6. **CLI**：`--check` 只校验尺寸/体积/齐全（不写文件，可进 CI）；`--sheet` 只重拼拼图；默认全量重画 + 拼图。

---

## §3 验收证据

```
$ python engine-ohos/scripts/gen-material-covers.py
frames 10 · papers 7 · bytes ok YES
$ python engine-ohos/scripts/gen-material-covers.py --check   → 同样输出，退出码 0

$ ls -la --time-style=+%H:%M app/entry/src/main/resources/rawfile/spk/covers/frame_*.png | wc -l   → 10
$ ls -la --time-style=+%H:%M app/entry/src/main/resources/rawfile/spk/covers/paper_*.png | wc -l   → 7
```

单张体积（全部 320×400，最大 50.0 KB / 预算 60 KB，全部同一次运行写出）：

| 文件 | 体积 | 文件 | 体积 |
| --- | --- | --- | --- |
| `frame_135` | 38.8 KB | `paper_kodak_portra_endura` | 46.3 KB |
| `frame_135_half` | 48.8 KB | `paper_fujifilm_crystal_archive_typeii` | 47.6 KB |
| `frame_135_xpan` | 43.2 KB | `paper_ilford_multigrade_iv_rc` | 47.8 KB |
| `frame_120_645` | 48.0 KB | `paper_kodak_endura_premier` | 46.0 KB |
| `frame_120_6x6` | 49.5 KB | `paper_kodak_supra_endura` | 47.1 KB |
| `frame_120_6x7` | 50.0 KB | `paper_kodak_ultra_endura` | 45.5 KB |
| `frame_120_6x8` | 44.3 KB | `paper_kodak_ektacolor_edge` | 47.8 KB |
| `frame_120_6x9` | 46.7 KB | | |
| `frame_120_6x12` | 41.7 KB | | |
| `frame_120_6x17` | 46.5 KB | | |

可重复性（连跑两次，md5 一致）：

```
run1: 71c413612760cbae9772d7758f26bf4e frame_135.png   090677a8801280941f865ffdae7c275d paper_kodak_portra_endura.png
run2: 71c413612760cbae9772d7758f26bf4e frame_135.png   090677a8801280941f865ffdae7c275d paper_kodak_portra_endura.png
```

拼图目检：`qa_tmp/covers-sheet.png`（1600×~1730，5 列 + 文件名标签）。逐张放大复核过
`frame_135` / `frame_135_half` / `frame_135_xpan` / `frame_120_645` / `frame_120_6x6` /
`paper_kodak_portra_endura` / `paper_fujifilm_crystal_archive_typeii` /
`paper_ilford_multigrade_iv_rc`，确认：无纯白块、10 张边框的片窗比例/齿孔/片基各不相同、7 张纸样的纸基色可区分。

---

## §4 未做 / 风险

1. **相纸卡是 8bit 调色板（P 模式），边框卡是真彩（RGB）**。相纸真彩 61–66 KB 超预算，只能调色板。风险：大色域屏上极浅渐变可能有轻微色阶（已在调色板里开 Floyd–Steinberg 抖动缓解）；纸面云斑在 256 色下被量化成很淡的云影，属可接受。
2. **齿孔不是真实 35mm 几何**（真实是 8 孔/帧、孔距 4.75mm）。这里按「一帧高度内 4 孔（135 全画幅）/7 孔（半格）/6 孔（XPAN，被扁片窗限制）」的**示意**比例画，视觉上成立但不是可测量的标准件。
3. `135_half` 的帧号 `18A`、`120` 系的 `12` 是装饰性边码，不对应真实卷内计数。
4. **接线未做**（按任务边界）：`frame_*.png` 目前仍未被任何 `.ets` 引用，`paper_*.png` 的引用路径不变（`components/sheets/PaperSheet.ets:65`、`pages/OnboardingPage.ets:211`、`pages/S2Editor.ets:2358`），所以不会因本次重画而挂图。HAP 内的完整性由 `engine-ohos/scripts/check-covers.py` 负责（它只认 10 张 frame 图，本次数量未变）。
5. 云斑强度是眼调参数（`0.012`）：0.022 时调色板下会出现明显色块（试过，退回）；若以后想让纸纹更明显，需要先放弃调色板（得把预算放宽到 ~66 KB 或改 WebP/JPEG）。
6. 没有做「深色主题/浅色主题两套」——任务只要求深底好看；卡片图本身带深底，浅色页面上会出现方形深底块（与现状一致，未回归）。

---

## 摘要（15 行）

1. 重写了 `engine-ohos/scripts/gen-material-covers.py`：从「色块 + 灰框」变成参数表驱动的真实素材生成器。
2. 10 张边框卡现在真的画了**底片条**：竖向片基、齿孔（135 系）/无边孔 120 版式、片窗按 `FRAME_FORMATS.ratio` 反算高度。
3. 片窗里是**中性灰影像占位**（天光渐变 + 软地平线 + 太阳光斑），不是纯白，17 张里没有一块纯白。
4. 每张边框卡的片窗上下露出**邻格残影**（压暗 + 模糊），读作「同一条底片上的相邻格」。
5. 边码是旋转 90° 的 `KODAK 400TX 135` / `ILFORD HP5 135` / `KODAK XPAN 135` 等 + 帧号 `12 / 18A / 7`，120 系换成大数字牌 `645 / 6x6 / … / 6x17`（上标 `120`）。
6. 10 张之间靠**片窗比例 + 齿孔形态 + 片基色**三重区分：全画幅 4 孔、半格 7 孔竖构图、XPAN 6 孔棕调、120 系无孔但片基从棕褐到墨绿到近黑。
7. 7 张相纸卡做成**纸样 + 小印样**：纸基按纸种配色（暖白 / 冷白 / 中性白 / 青白 / 高饱和暖白），中上部 55%~57% 宽的小印样，下沿留宽白边 + 投影。
8. 印样调子随纸种走（Portra 暖、Crystal 冷、Multigrade 纯灰），右下角极小英文纸种名（字高 9–11px）。
9. 纸面有低频云斑 + 纤维短线 + 斜向柔光 + 四边内侧压暗，读作「一张纸」而不是色块。
10. 可重复：`seed_of()` 派生固定随机流（内置 `hash()` 每进程都变，不能用），字体用 Pillow 自带，两次运行逐字节一致。
11. 体积：全部 320×400 PNG，38.8–50.0 KB（预算 60 KB）；边框卡保真彩，相纸卡走 256 色调色板（真彩 61–66 KB 超限）。
12. 修了两个自检抓到的 bug：XPAN 片窗太扁把齿孔挤成一条（孔距加了 `hole_h + 6` 下限）、135 半格的边码压到齿孔列（孔位内移 4px + 边码让位）。
13. `--check` 只校验尺寸/体积/齐全，退出码 0；默认运行一次重画 17 张 + 拼 `qa_tmp/covers-sheet.png`。
14. 目检：拼图 + 8 张单独放大复核，确认无纯白块、10 张边框互不相同、7 张纸样可区分。
15. 未做：`frame_*.png` 的 `.ets` 接线（属另一个子代理）、真实 35mm 齿孔几何、浅色主题版本；风险主要是相纸卡的 8bit 调色板在大色域屏上可能极轻微色阶。
