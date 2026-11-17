# v0.42.0 — 设置行高 + 曲线 X 拖动（验收报告）

子代理：设置行高 + 曲线 X 拖动。设备：模拟器 `127.0.0.1:5555`（x86_64，1320×2856，1vp=3.5px）+ 真机 `2NP0224A10015764`（arm64，1260×2844，1vp≈3.37px）。
代码：`SETTINGS_ROW_HEIGHT 56→48`、曲线点 `[x,y]` 交错 + 双向拖动、NAPI 重采样。版本号未动（UX 代理已升到 4200 / 0.42.0）。

## 1. 设置行高：实测与定值

旧值 `pages/S6Settings.ets:72` `SETTINGS_ROW_HEIGHT = 56`（v0.41.0 统一值）。用户反馈「关于 / 存储与清理两行太高，应与带开关的行等高」，56 作废。

内容实测（旧 dump，去掉行内边距后）：

| 组成 | 高度 |
| --- | --- |
| 标题 Text（15fp） | 62px = 17.7vp |
| 单行副标题 Text（11fp） | 45px = 12.9vp |
| 标题/副标题 Column 间距 | 7px = 2vp |
| **单行内容合计** | **114px = 32.6vp** |
| 「卡片实时预览」两行副标题 | 90px，内容合计 **159px = 45.4vp**（全页最高） |

定值 **48vp**：容纳最高内容 45.4vp 并留 2.6vp 呼吸；56vp 时最高行有 10.6vp 死白。

实测（v0.42.0，模拟器，`uitest dumpLayout`，行容器 = 卡片内 `Row`，宽 1096px）：

- 两轮不同滚动位置，各 11 行，覆盖全部 15 行：`导入保留原图 / 卡片实时预览 / 显示分屏缩略图带 / 使用指南 / 编辑界面说明 / 输入色彩空间 / 胶片边框与日期背印 / 沉浸全屏 / 触感反馈 / 允许高像素处理（24MP） / 导出时生成参数卡 / 导出格式自检 / 导出同时保留文件副本 / 存储与清理 / 关于`
- **高度集合 `{168px}` = 48vp，最大差 0px**。dump 里出现过的 91px 行是被屏幕顶边裁切的半行，不是第二档高度。
- 原始 JSON：`qa_tmp/r0420_settings_s0.json` … `s3.json`、`qa_tmp/r0420_sc2_0.json`、`qa_tmp/r0420_settings_top.json`。
- 截图：`qa_tmp/r0420_rows_bottom.jpeg` —— 同一屏里「导出同时保留文件副本」（带开关）、「存储与清理」、「关于」三行等高，无裁字；`qa_tmp/r0420_rows_top.jpeg` 因另一代理同时操作设备拍到了别的页面，未采用（顶部 5 行以 dump 为准）。

## 2. 曲线 X 拖动：实现与 NAPI 方案

- **数据**（`model/gradeParams.ets`）：每通道 5 点，`[x0,y0, x1,y1, …, x4,y4]` 共 10 个数，仍是 `number[]`（不改 `EditorVM.curvePoints()` 返回类型、JSON 直穿）。
- **约束**：首点 x=0、末点 x=1（x 锁定，y 可动）；中间点 x 夹在 `[左邻+0.05, 1−(剩余点×0.05)]`，严格单调；y∈[0,1] 且非递减。全部夹取集中在 `clampCurve()`：先右→左把越界点压回（拖动点被右邻夹住，而不是推走邻居），再左→右补齐最小间距；量化 1/1000 保证序列化往返不掉位。
- **UI**（`components/CurveEditor.ets`）：5 个点都挂 PanGesture（44×44 命中区），同时读 `offsetX/offsetY`；`dotX=points[2i]*PLOT`、`dotY=(1−points[2i+1])*PLOT`；拖动中只喂 draft 实时连线（不提交、不重渲整页），`onActionEnd` 才 `onCommit()`；`clearStagedCurveX()` 避免串帧。端点画小一号的暗圆提示「只上下」。
- **x 如何进模型**：宿主 `S2Editor.ets` 的 `onDraft(index, y)` 没有 x 参数位且本轮禁改该页，控件在每帧 `onDraft` 前 `stageCurveX(ch,index,x)`，`withCurvePoint()` 消费一次（侧信道，注释标明是过渡方案；宿主回调加 x 参数后可删）。
- **NAPI（最小可行方案）**：native `curve_at()/make_lut()` 只认等距 5 点，改网格要动 upstream LUT。因此 `curveToArray()` 先在 `0/.25/.5/.75/1` 上 `evalCurve()` 重采样，再下发同样的 20 个数 —— **NAPI 参数格式与长度完全不变**。唯一 native 改动：`read_curves()` 删除 `y[0]=0 / y[4]=1` 两行（端点现在允许抬升），单调循环 `i<4` 改 `i<5`；仍做 0…1 夹取与单调修正。误差只来自「折线在 5 个采样点间再折一次」，视觉不可分辨。

## 3. 兼容

- 老 `recipe.json` 通道是 5 个纯 y（`[0,.25,.5,.75,1]`）：`clampCurve()` 见到长度 5 按 `CURVE_X` 补 x，读回数据与旧曲线逐点等价（单测有专门一例）。
- 长度 10 的新数据直接读；缺失通道 / NaN / 脏数组回落中性，绝不抛（沿用 `parseCurves` 约定）。
- native 侧 20 数顺序（rgb→r→g→b）未变；`curves_on` 仍按「每通道 `i*0.25`」判中性，中性时走旧字节路径，A1 不受影响。
- 撤销/快照：曲线仍是纯数组，`copyCurves()` 深拷贝，旧快照（5-y）与新快照（10 数）都能被同一条 `clampCurve()` 读。

## 4. 单测

`engine-ohos/tests/arkts/gradeParams.test.mjs` §8–§11 重写为新格式，新增/覆盖：

1. **单调夹取**：点 1 向左右邻居拖动，输出 x 被夹到 `邻居∓0.05`，不越过、不推走邻居；两方向各一例。
2. **首尾锁定**：点 0/4 传任意 x 仍为 0/1，只有 y 生效。
3. **序列化兼容**：旧 5-y 输入 → 新交错对；`sameCurve(旧, 新中性)` 为 true；`parseCurves` 混合通道不抛。
4. **坐标换算**：非等距 x 的 `evalCurve()` 分段值正确；`curveToArray()` 重采样示例 `[0,0.417,0.5,0.75,1]`（中点左移后 0.25 处取样）；`stageCurveX` 只消费一次。

结果：`bash engine-ohos/tests/arkts/run.sh` → **83 passed, 0 failed / ALL OK (gradeParams)**。

## 5. dump / 截图

行高（模拟器 x86_64）：

- dump：见 §1 的 JSON 列表；全集高度 `{168px}`。
- `qa_tmp/r0420_rows_bottom.jpeg`（关于 / 存储与清理 / 带开关行同屏等高）。

曲线（真机 arm64，模拟器缺 Vulkan 且被另一代理占用）：

- `qa_tmp/r0420_curve_initial.jpeg`（中性，5 点）
- `qa_tmp/r0420_curve_left.jpeg`（中点从 x=0.5 拖到 0.35、y 0.5→0.64；dump 圆点 `(631,1972)→(504,1854)`）
- `qa_tmp/r0420_curve_right.jpeg`（中点拖到 x=0.66、y 0.52；dump `(774,1901)`）
- `qa_tmp/r0420_curve_clamp.jpeg`（点 1 向右猛拖，被夹在 x=0.45：dump 由 `(411,2191)` 变为 `(587,2191)`，紧贴 x=0.5 的点 2 但不重叠）
- 对应 dump：`qa_tmp/rd12.json`、`rd13.json`、`rd15.json`、`rd16.json`、`rd17.json`、`rd18.json`（`rd17` = 重置回中性，`rd18` = 夹取后）。

## 6. 门禁

| 项 | 结果 |
| --- | --- |
| `build-hap.sh --app --abi x86_64` | 成功，已装模拟器；dump 即该包 |
| `build-hap.sh --app --abi arm64` | 成功，`dist/LATENT-v0.42.0-arm64-sign.hap`（27 777 258 B） |
| `verify-release.sh …arm64-sign.hap` | **RESULT: PASS**（SPIR-V 44、profiles 34、字体 5、versionName 0.42.0、arm64-v8a、符号全、签名可验） |
| `check-invisibles.py .` | exit 0 |
| `check-fr-table.py` | 检查 130 个引用，**问题 0** |
| `tests/arkts/run.sh` | **83 passed / 0 failed** |

## 7. 未验证

- 曲线拖动只在真机 arm64 上做了手势验收；模拟器 x86_64 因缺 Vulkan 出不了图，且测试时段被另一个 UX 代理占用前台，未在模拟器上重复手势（行高 dump 是模拟器的）。
- 「拖动中不提交、松手才提交」由代码路径 + 单测保证；没有对撤销栈做逐帧截图对比（拖动帧只走 `setCurveDraft`，`commitGrade` 仅在 `onActionEnd`）。
- 顶部设置页截图未采用（设备被并发操作拍到别的页面），顶部 5 行只以 dump 证据为准。
- 老工程（含旧 5-y `recipe.json`）只在单测层面验证，未在真机回放真实工程文件。

---

## 摘要（12 行）

1. 设置行高 56→**48vp**（`S6Settings.ets:72`），依据是最高内容 45.4vp（两行副标题）。
2. 模拟器 dump 全部 15 行 **168px**，集合 `{168}`，差 0px。
3. 截图 `qa_tmp/r0420_rows_bottom.jpeg`：关于 / 存储与清理 / 带开关行同屏等高。
4. 曲线每通道改为 `[x,y]`×5 交错 10 数，仍是 `number[]`。
5. 首末点 x 锁 0/1（y 可拖），中间点 x 严格单调、最小间距 0.05。
6. 夹取统一在 `clampCurve()`：越界点被邻居夹住，不推走邻居。
7. CurveEditor 5 点全部双向拖动，拖动只喂 draft，松手才 `onCommit`。
8. 宿主回调无 x 参数位 → `stageCurveX()` 侧信道（过渡方案，已注释）。
9. NAPI 方案：按固定 5 个 x 重采样成 20 数，格式不变；仅去掉端点 y 钉死。
10. 旧 5-y 配方自动补 x，向后兼容；单测覆盖 4 类新用例，83 passed。
11. 门禁：verify-release **PASS**、invisibles 0、FR 0、run.sh 83 passed。
12. 未验证：模拟器上的曲线手势（真机已验）、拖动帧的撤销栈逐帧对比、真实旧工程回放。
