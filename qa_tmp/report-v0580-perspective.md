# report-v0580-perspective（透视 / 梯形校正 · App 侧全链）

> 来源：透视代理交付，由主会话复跑门禁与编译后落盘（子代理环境不允许写 .md）。
> 目标版本 **0.58.0**（大改，升第二位；版本号由收口轮统一写）。分支状态：未提交。

## 现象 / 目标

- 引擎侧早就有 `geometry_keystone_tl_x … bl_y` 八个 F/SHOOT 键与 `core/keystone.hpp#keystone_homography`，但 App 侧 `grep geometry_keystone` = 0 命中：没有入口、没有重采样后的取景处理，等于功能不存在。
- 目标：把透视做成可用的编辑器功能——四角拖拽、自动避免黑角、可持久化、与裁切/旋转/翻转/片门取景兼容。

## 语义（实现口径）

| 环节 | 做法 |
|---|---|
| 数据 | `GeometryParams.keystone` 可选，四个角 `tl/tr/br/bl`，**未旋转/未镜像源帧**归一化坐标，identity = 单位方框；identity 时不落字段（老配方字节兼容），缺字段/脏值回 identity 不抛 |
| 合法性 | 与引擎 `keystone_valid` 同口径：坐标 ∈ [-0.5,1.5]、严格凸、面积 ≥25%；拖角非法时沿线二分回退 |
| 自动内接裁切 | 下发裁切 = `quad ∩ 用户裁切` 的最大轴对齐内接矩形；存盘仍存用户裁切（非破坏性），显示/预览走 `effectiveCrop()` |
| 片门取景兼容 | `planGateFrame()` bake 分支把 quad 重表达进烘过的片门图；`session.crop` 发满幅，超角由内接裁切兜住 |
| UI | 前期新增类别「透视」；复用 `CropOverlay` 的 `CROP_MODE_KEYSTONE`：四边形轮廓 + 3×3 网格 + 四角手柄（命中半径 32vp = 64×64 ≥44）；应用一次 SHOOT 提交；取消只丢提案；重置回单位方框 |
| 持久化 | 配方存 8 角；撤销/重做快照含 keystone；顶栏重置回 `NEUTRAL_GEOMETRY` |

## 改法（文件与关键点）

- `model/perspectiveMath.ets`（新增 664 行）：`persQuadValid:77`、`persDragCorner:148`、`persHomography:223`、`maxInscribedRectInPoly:445`、`maxInscribedForQuad:655`（96×96 网格 + 上升法；284 组随机 quad 对 3000 步暴力搜索，最坏相对误差 0.12%）。
- `model/geometryParams.ets`：`KEYSTONE_KEY_NAMES:155`、`identityKeystone:167`、`normalizeKeystone:223`、`keystoneInCrop:590`、`dragKeystoneInCrop:604`、`engineCropOf:660`、`effectiveCrop:674`、`toEngineKeys:695`；中性/相等/JSON/解析全部感知 quad。
- `model/gateCrop.ets`：`planGateCrop` 保留 quad，`planGateFrame` bake 分支 `rebaseKeystone`。
- `viewmodels/EditorVM.ets`：`GeometryPatch.keystone:320`、`sessionGeometry()` 重表达:3571、`appliedCrop()`:3585、几何预览跟随内接:5561/5631。
- `components/CropOverlay.ets`：`CROP_MODE_KEYSTONE:49`、`KEYSTONE_HIT_RADIUS=32:52`、keystone 渲染 367-445、手势分派 451-490；裁切分支行为未改。
- `pages/S2Editor.ets`：`pendingKeystone:1000`、overlay 挂载 2595、透视助手 2753-2852、撤销/重做/重置回读 2280-2310、类别图标与 deck。
- `model/chipKeys.ets` / `model/shootCategories.ets`：新增「透视」类别。
- `services/batchExport.ets`：无需改（走 `gate.session`/`plan.geometry` 全 16 键）。

## 验收（主会话复跑）

| 门禁 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | **exit 0**；`perspective` 35/35，末套件 49/49 |
| `check-ui-compliance.py` | **69 处图标，FAIL 0 / WARN 0，PASS** |
| `check-invisibles.py .` | exit 0 |
| `check-fr-table.py` | 229 个引用，问题 0 |
| `build-hap.sh --app --no-sign` | **BUILD SUCCESSFUL，ArkTS ERROR 0**；HAP 内 `.spv` **45/45**；产物 `dist/LATENT-v0.57.0-arm64-unsigned.hap` 29,458,846 B |
| `S2Editor.ets` 色值字面量 | 43（代理新增代码 0 个字面量；改动前为 75，因其他轮次收口下降） |

单测覆盖：中性判据、16 键 JSON 与老配方容忍、delta 增减、内接闭式解、随机 40 组四角、退化 quad、`effectiveCrop` 幂等/四朝向一致、片门 bake 重表达、视图↔拖动互逆 4×4×4、`displayCornerOrder` 8 组合、源码接线。

性能（桌面 Node）：`effectiveCrop` 单次 1.5 ms、`toEngineKeys` 0.75 ms；只在提交/预览重建时调用，拖动帧内不做求解。

## 已知限制（如实记录）

1. 模拟器不做 warp（`mockGeometryFrame` 只复刻裁剪/旋转/镜像），**透视观感只能真机判定**。
2. 对比左窗不做 warp，只跟随内接裁切（ArkTS 逐像素单应会卡 UI 线程）。
3. bake 时 quad 超出片门图的角会走边缘 clamp（拉伸）而非黑角；典型流程不触发。
4. 手柄基准是「用户裁切框」而非自动内接框：温和梯形与可见画面角差 <5%，激进校正可到 10% 量级。
5. 裁切提案乘在内接框上，叠加时二次收缩通常几 %。
6. 双帧 37:24 未接透视（按单窗处理）。

## 真机验收清单

1. 前期 › 透视：四角手柄跟手、不乱跳/不穿越。
2. 应用后日志含 8 个 `geometry_keystone_*` + `geometry_crop_*`，且只有一次 SHOOT 重建。
3. 导出后四边各量 4×N 像素：黑像素比例 = 0。
4. 透视 + 旋转 90° + 翻转 + 裁切组合，校正方向贴合内容。
5. 透视 + 135 半格边框：过片门形状闸、无黑角。
6. 撤销 / 重做 / 顶栏重置：手柄与成片同步回退。
7. 批量导出 2 张与单张一致。
8. 裁切页手感与 v0.56.x 一致（回归）。
