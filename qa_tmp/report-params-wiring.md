# report-params-wiring · 参数接线补全（v0.33.0，未升版本）

真机离线。交付物 = 代码 + 编译成功 + 字节码字符串回读 + 引擎参数对象的 sha256 等价证明。
详细文档：`doc/05-开发文档/88-参数接线补全.md`。

---

## §1 对账表（数字必须对得上）

真值表：`engine-ohos/upstream/engine/src/core/params.cpp` 的 `kFields[]`。

| 口径 | 数量 | 说明 |
|---|---|---|
| `kFields[]` 总数 | **99** | 正则提取，`count=99` |
| 改动前已接 | **46** | 真正下发到引擎的键 |
| 本次新接 | **9** | 见 §2 |
| 已声明不开放 | **44** | 见 §6，逐条理由 |
| 校验 | 46 + 9 + 44 = **99** ✅ | 改前「未接 53」= 9 新接 + 44 不开放 |

45… 逐键核对脚本（一次跑完，`doc §5` 的键集合与 `rest` 集合差集为空）：

```text
kFields 99 / before 46 / new 9 / rest 44 / sum 99
doc §5 missing: []      ← 不开放清单一个都没漏
```

### §1.1 本次新接的 9 个键

| 键 | 类型 | 层 | 引擎范围 | 引擎默认 | 引擎影响（消费点） | UI |
|---|---|---|---|---|---|---|
| `exposure_compensation_ev` | F | SHOOT | −8…8 | 0 | `printing.cpp:172` 中灰乘 `2^ev`；`pipeline.cpp:905` | 曝光补偿 |
| `density_curve_gamma` | F | SHOOT | 0.2…4 | 1.0 | `printing.cpp:136`、`digital_intermediate.cpp:98` 除 log 曝光；`pipeline.cpp:224` | 显影伽马 |
| `lens_blur_um` | F | SHOOT | 0…200 | 0 | `pipeline.cpp:1006` `blur_um/pixel_size_um_`；`:454` 节点数 | 镜头虚化 |
| `halation_scatter_amount` | F | SHOOT | 0…1 | 1.0 | `pipeline.cpp:1034`、`:1311-1312` 散射图混合权重 | 光晕扩散 |
| `antihalation_removed` | B | SHOOT | — | false | `engine.cpp:1811` → `apply_halation_preset()`（`params.cpp:533`） | 去防光晕层 |
| `glare_amount` | F | PRINT | 0…30 | 1.0 | `pipeline.cpp:1276` `percent*amount`、`:1283` sigma、`:1922` | 眩光 |
| `scanner_lens_blur` | F | PRINT | 0…20 | 0 | `pipeline.cpp:1010`（**输出像素**）；`:470` 节点数 | 扫描虚化 |
| `scanner_white_correction` | B | PRINT | — | false | `printing.cpp:229-233`；`pipeline.cpp:434` | 白点校正 |
| `scanner_black_correction` | B | PRINT | — | false | `printing.cpp:229-233`；`pipeline.cpp:434` | 黑点校正 |

### §1.2 改动前的 46 个（含 6 个「接了但没手动入口」）

`overscan_leaks` / `overscan_fog` / `overscan_edge_text` / `overscan_frame_number` 由
`frameParams.frameJson()` 下发但编辑器无滑杆；`camera_filter` 只由 `sampleMatrixService` 发；
`scene_latitude_norm` / `*_knee` / `max_lift` 由「一键测量场景」解算后下发（`latitudeCurveDelta`）。
判定标准是「有没有到引擎」，不是「有没有滑杆」——所以这 6 个算已接。

---

## §2 新控件（9 个，全在允许改的文件里）

| chip | 页签 | 形态 | UI 量程 | 步进 | 默认 |
|---|---|---|---|---|---|
| 曝光补偿 | 前期 | 滑杆 | −3.0…+3.0 EV | 0.1 | 0 |
| 显影伽马 | 前期 | 滑杆 | 0.50…2.00 | 0.01 | 1.00 |
| 镜头虚化 | 前期 | 滑杆 | 0…60 µm | 1 | 0 |
| 光晕扩散 | 前期 | 滑杆 | 0…1.00× | 0.05 | 1.00 |
| 去防光晕层 | 前期 | 开关 | — | — | 关 |
| 眩光 | 印相 | 滑杆 | 0…3.00× | 0.05 | 1.00 |
| 扫描虚化 | 印相 | 滑杆 | 0…8 px | 0.1 | 0 |
| 白点校正 | 印相 | 开关 | — | — | 关 |
| 黑点校正 | 印相 | 开关 | — | — | 关 |

每个控件的四件套（验收要求）：

1. **`specOf()` 缩放**：全部 `scale = 1`，走的是同一套 `printSpecFor()` / `shootSpecFor()`；
   印相新键**追加在 `PRINT_SPECS` 末尾**（`PRINT_SPECS[1..3]` 仍是 M/Y/预闪，下标不漂），并另导出
   `PRINT_EXTRA_SPECS`。chip→spec 用 `specOf('glare_amount')` 按 key 取，不用下标。
2. **`!` 说明**：`model/editorGuide.ets` 新增 9 条 `GuideEntry`（名字与 chip **逐字一致**，
   所以 `findGuideEntry()` 不需要别名）+ 9 条 `GUIDE_VISUALS`（建议区间由 advice 里的数字换算成比例）。
3. **默认值 == 引擎默认**，且与 `shootDefaultsFor()` 一致（见 §4.4）。
4. **进撤销栈**：9 个键都进 `PrintParams`/`ShootParams` → `stateSnapshot()` / `samePrint|sameShoot` /
   `printDelta|shootDelta` / `applySnapshot()` 自动覆盖；印相走 `commitPrint()` 的 80 ms 防抖，
   前期走 `commitShoot()` 的重建路径。开关走新增的 `vm.setPrintSwitch()`，与滑杆同一条重印路径。

UI 布局约束**未回退**（另一子代理刚定的）：`SPLIT_KNOB = 34`（S2Editor.ets:119）、
`FILM_CARD_W = 100`（:95）、`DECK_PARAMS_H = PARAM_SLOT_2H + 4 = 84`（:124-125）。
新增 chip 只是往同一行横向滚动里追加，参数区高度仍是一档（开关行 40 / 滑杆行 ≤ 84）。

---

## §3 单位换算（UI ↔ 引擎）

公式：`engine = ui / spec.scale`，`ui = engine * spec.scale`。

| 键 | scale | 换算 | 测试样例 |
|---|---|---|---|
| `exposure_compensation_ev` | 1 | `engine = ui` | 输入 **−1.5** → 引擎 **−1.5** |
| `density_curve_gamma` | 1 | `engine = ui` | 输入 **1.20** → 引擎 **1.2** |
| `lens_blur_um` | 1 | `engine(µm) = ui` | 输入 **8** → 引擎 **8 µm**（再 `/pixel_size_um_` 成像素） |
| `halation_scatter_amount` | 1 | `engine = ui` | 输入 **0.35** → 引擎 **0.35** |
| `glare_amount` | 1 | `engine = ui` | 输入 **1.5** → 引擎 **1.5** |
| `scanner_lens_blur` | 1 | `engine(px) = ui` | 输入 **0.4** → 引擎 **0.4 px** |

这 9 个键**没有一个是「UI 单位 ≠ 引擎单位」**（对比 v0.14 的 M/Y：UI 用 CC、引擎收 −1…1、`scale = 40`）。
单测覆盖：`printui.test.mjs` 对 10 条印相 spec 跑「写 UI → 引擎 → 读回同一 UI」，
其中 `glare_amount`(61 步) 与 `scanner_lens_blur`(81 步) 是新加的。

---

## §4 默认值等价（sha256，逐字节）

### §4.1 等价链

真机离线 + 无 Vulkan 设备 ⇒ 不比出图，比**引擎解出的参数对象**：
`read_params(Params{})`（`params.cpp:501`，全量序列化）的 dump 逐字节相同，
则同一 `.so` + 同一输入 + 同一随机种子 ⇒ 出图必然逐字节相同。这比像素比对更强（不含采样噪声）。

工具：`qa_tmp/params_equiv.cpp`（不进包）

```bash
export PATH="/c/msys64/mingw64/bin:$PATH"
g++ -std=c++17 -O0 -I engine-ohos/upstream/engine/src qa_tmp/params_equiv.cpp \
    engine-ohos/build/host-tests/libspektralab_core.a -o qa_tmp/params_equiv.exe
```

走的是与 `spk_set_params` 相同的 `validate_delta` → `apply_delta` 路径。

### §4.2 结果

delta = App 现在一定会多发的 9 键、全部取默认值：

```json
{"exposure_compensation_ev":0,"density_curve_gamma":1.0,"lens_blur_um":0.0,
 "halation_scatter_amount":1.0,"antihalation_removed":false,"glare_amount":1.0,
 "scanner_lens_blur":0.0,"scanner_white_correction":false,"scanner_black_correction":false}
```

| 输入 | 字节 | sha256 |
|---|---|---|
| 空 delta（改动前的引擎状态） | 2595 | `3daea4e278b0fd7d61a0873cbef9b8318c2846366932ba651909e59a6cfde6b4` |
| 9 键默认值 delta | 2595 | `3daea4e278b0fd7d61a0873cbef9b8318c2846366932ba651909e59a6cfde6b4` |

`cmp base.json new9.json` → 无差异；9 键**逐个单独**取默认值再跑 9 次 → 9/9 SAME。

### §4.3 负对照（证明不是空转）

`glare_amount=1.1`、`scanner_lens_blur=0.5`、`scanner_white_correction=true`、
`density_curve_gamma=1.05`、`lens_blur_um=5.0`、`exposure_compensation_ev=1.0`、
`halation_scatter_amount=0.5`、`antihalation_removed=true` → **8/8 DIFF** ✅
（说明键名没写错、引擎真的读到了这些键，只是默认值等于原值）。

### §4.4 静态断言（App 默认 == 引擎默认）

`NEUTRAL_SHOOT` / `NEUTRAL_PRINT` / `shootDefaultsFor(film)` 三个来源对新 9 键全部等于
`base.json` 里的引擎默认值（9/9 OK，逐键打印见构建日志）。

> 旧键里有 5 处本来就不等于引擎默认（`grain_active`/`halation_active`/`dir_couplers_active` 默认开、
> `grain_amount`/`halation_amount` 跟胶片走）。这是 2026-10 的既有设计、且本次未改动其取值。

---

## §5 门禁

| 门禁 | 结果 |
|---|---|
| `bash engine-ohos/scripts/build-hap.sh --app` | ✅ BUILD SUCCESSFUL；`verify-app` SHA-256 通过；44 个 `.spv` 齐全 |
| `bash engine-ohos/tests/arkts/run.sh` | ✅ 全绿：`delta` 8/8、`printui` 25/25、`paramsContract` 8/8、`solveMath`/`frameParams`/`selection`/… 全过 |
| `python engine-ohos/scripts/check-invisibles.py .` | ✅ 0 个不可见字符 |
| `python engine-ohos/scripts/check-fr-table.py` | ✅ 检查 88 个引用，问题 0 个 |
| 字节码回读 `ets/modules.abc` | ✅ 9 个键名 + 9 个中文 chip 名全部命中（`glare_amount` 2 / `scanner_lens_blur` 2 / `antihalation_removed` 3 / `halation_scatter_amount` 2 / `density_curve_gamma` 2 / `lens_blur_um` 2 / `exposure_compensation_ev` 2 / 光晕扩散 1 / 去防光晕层 1 / 显影伽马 1 / 镜头虚化 1 / 眩光 2 / 扫描虚化 1 / 白点校正 1 / 黑点校正 2） |
| 布局常量未回退 | ✅ `SPLIT_KNOB=34`、`FILM_CARD_W=100`、`DECK_PARAMS_H=84` |

改了两个单测（都属于「口径随参数变」，不是放宽断言）：
`printui.test.mjs` 8→10 条 spec；`delta.test.mjs` 的探针值在「中性 == 量程端点」时改用另一端点
（`halation_scatter_amount` 默认 1.0 正好是引擎上界）。

---

## §6 不接清单（44 个，分组理由）

| 组 | 数量 | 键 | 理由 |
|---|---|---|---|
| 成像范式 | 5 | `auto_exposure`、`auto_exposure_method`、`input_cctf_decoding`、`output_cctf_encoding`、`extended_dynamic_range` | 关掉/换掉等于换一套成像或色彩管线；App 已有 `spk_solve("exposure")` 与固定 ICC 路径 |
| 与现有控件重叠 | 6 | `film_format_mm`、`c_filter_neutral`、`m_filter_neutral`、`y_filter_neutral`、`filter_shift_scale`、`glare_active` | 改零点/灵敏度会重定义现有 M/Y 滑杆；`glare_active` 引擎默认开、做了开关必炸老项目（只接乘子 `glare_amount`） |
| 导出/存储内部 | 6 | `striped`、`strip_rows`、`strip_budget_bytes`、`digital_intermediate`、`digital_intermediate_blue_compensation`、`scan_film` | 已由 `SPK_BAND_ROWS=512` 与导出面板控制，做成 UI 只会让用户搞崩渲染 |
| 几何/裁切 | 8 | `geometry_crop_x/y/w/h`、`geometry_rotation_deg`、`geometry_quarter_turns`、`geometry_flip_h/v` | App 侧已用 `cropMath.ets` + `imageService.cropRectFor()` 裁好像素，再发就是二次裁切 |
| 边框/片边 | 16 | `overscan_gate`、`overscan_carrier`、`overscan_pair`、`overscan_mode`、`overscan_f_number`、`date_imprint_placement`、`date_imprint_inset_x`、`date_imprint_inset_y`、`date_imprint_text_b`、`date_imprint_data_text`、`scene_latitude_split`、`scene_latitude_b_active`、`scene_latitude_b_*`(4) | `frameParams.ets` 头注释已写 v1 不暴露；片边做成滑杆会变参数表；B 通道需半格对语义 |
| 专家参数 | 3 | `contrast_mask_scheme`、`enlarger_illuminant`、`halation_headroom_ev` | 换算法/换光谱/只对背反射模型生效，UI 无法自解释 |

合计 5+6+6+8+16+3 = **44** ✅（脚本核对：`doc §5` 的键集合 = 44 个不开放键，差集为空）

---

## §7 未验证 / 偏差

1. **无真机截图**：观感（+2 EV 是否过、眩光 1.5 是否够）只能真机目视，本报告不做判断。
2. **无 32×32 / 320 px 出图比对**：`spk_render` 要 Vulkan 设备，真机离线、主机无 GPU 上下文；
   用 §4 的参数对象等价代替（更强：参数相同 ⇒ 输出相同）。
3. **`antihalation_removed` 对部分胶片无效**：`apply_halation_preset()`（`params.cpp:560-570`）
   只认胶片档案的 `antihalation` 标签，缺失/未知时 `else return;` 不动参数 → UI 上「开了没反应」。
   向导文案已写明这一点。
4. **`halation_scatter_amount` 默认值 = 引擎上界**（0…1，默认 1.0）：滑杆只能往下调。区间照抄 kFields，
   不是抄错。
5. **`glare_amount` 是乘子不是强度**：1.0 = 这张纸自带的眩光，所以 UI 只给 0…3（引擎 0…30）。
6. **必要偏差：改了 `model/solveMath.ets` 与两个测试文件**（不在任务给的允许清单里）。
   `solveMath.solvedFrom()` 的对象字面量少 4 个新键就**编译不过**（`PrintParams` 是必填字段）；
   注释里写明了「自动曝光不该把眩光/扫描参数清零」。测试文件是口径跟随（8→10 条 spec、探针值）。
7. **`EditorVM.ets` 也改了**（任务正文提到「EditorVM 的 setter」，但文件清单里没列它）。改动有 7 处，
   全部是参数接线本身（4 个 `@Trace`、`printParams()`、`applyRecipe`、`setPrintDraft`、`applySnapshot`、
   新增 `setPrintSwitch()` / `printSwitch()` / 新 import）。
8. **chip 行变长**：印相 +4、前期 +5。未改 chip 行高度与滚动实现，小屏上要横滑更多。
9. **`paramSpec.ets` 未改**：`SliderSpec` 已够用，新键只复用 `scale` 字段。
10. **没有回归旧照片的 recipe 兼容性真机验证**：`applyRecipe()` 对新 4 个印相键用了 `?? 默认`，
    老 `recipe.json` 缺字段时走引擎默认（代码路径已读，但没有真机加载旧项目）。

---

## 摘要（14 行）

1. `kFields[]` 99 键：改前已接 46、本次新接 9、明确不开放 44，46+9+44=99 对得上。
2. 新接：`exposure_compensation_ev`、`density_curve_gamma`、`lens_blur_um`、`halation_scatter_amount`、`antihalation_removed`（前期）。
3. 新接（印相）：`glare_amount`、`scanner_lens_blur`、`scanner_white_correction`、`scanner_black_correction`。
4. 前期页签 +5 chip（4 滑杆 + 1 开关），印相页签第二组 +4 chip（2 滑杆 + 2 开关）。
5. 全部走现有 `specOf()`/`PrintSlider`：6 支滑杆 `scale=1`，UI 值就是引擎值（例：−1.5 EV → 引擎 −1.5）。
6. 印相新 spec 追加在 `PRINT_SPECS` 末尾，M/Y/预闪下标不漂；chip→spec 用 `specOf(key)`。
7. 9 条 `GuideEntry` + 9 条 `GUIDE_VISUALS`，name 与 chip 逐字一致，`!` 弹框自动可用。
8. 默认值等价：`read_params()` dump 空 delta vs 9 键默认 delta → sha256 均为 `3daea4e2…6cfde6b4`。
9. 逐键单独验证 9/9 SAME；负对照 8/8 DIFF（键真的被引擎读到，只是默认等于原值）。
10. 静态断言：`NEUTRAL_*` 与 `shootDefaultsFor()` 对新 9 键全等于引擎结构体默认值。
11. 门禁：`build-hap.sh --app` ✅、`tests/arkts/run.sh` 全绿、`check-invisibles` 0、`check-fr-table` 0。
12. 字节码回读：`ets/modules.abc` 里 9 个键名与 9 个中文 chip 名全部命中。
13. 布局未回退：分屏圆钮 34vp、胶片卡 100vp、参数区 84vp 仍在（S2Editor.ets:119/95/124）。
14. 不接 44 个已逐条给理由；未验证项 10 条（含真机观感、出图比对、旧 recipe 兼容）。
