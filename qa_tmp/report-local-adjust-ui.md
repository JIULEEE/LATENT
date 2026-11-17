# report-local-adjust-ui · 局部调整 UI 接线

日期：2026-11-09　范围：UI / 持久化 / 单测 / 编译（不构建发布包、不改版本号）

## 1. 前期页签新增「局部」

| 位置 | 改动 |
|---|---|
| `app/entry/src/main/ets/model/shootCategories.ets:43` | 「光学」后插入类别 `局部`，9 个 chip：局部调整 / 线性 / 径向 / 局部曝光 / 中心 X / 中心 Y / 局部角度 / 局部范围 / 局部羽化 |
| `app/entry/src/main/ets/model/chipKeys.ets:63-141` | 9 个 key（`local_active`…`local_feather`）+ 中文文案 |
| `app/entry/src/main/ets/pages/S2Editor.ets:4531-4541` | 第 6 个类别图标 `sys.symbol.circle_grid_2x2`，36vp 圆容器（图标实际 ≥16vp） |
| `app/entry/src/main/ets/pages/S2Editor.ets:5942-5964` | 参数区分支：启用开关 / 形状 / 角度置灰 / 局部曝光 / 中心 X/Y / 范围 / 羽化 |
| `app/entry/src/main/ets/pages/S2Editor.ets:6056-6130` | `localShapePanel` / `localShapeChip` / `localAngleDisabledRow` / `localSlider` |

形状用两个互斥 chip（线性 / 径向），视觉高 36vp，热区
`.responseRegion({x:0,y:-4,width:'100%',height:44})`；径向时角度滑杆位置改为灰字
「径向不使用角度」，行高仍是 40vp，切形状布局不跳。

## 2. 参数规格

唯一规格表：`app/entry/src/main/ets/model/localAdjust.ets:70-99`。

| 参数 | 引擎键 | 范围 | 步进 | 默认 | 读数 |
|---|---|---|---|---|---|
| 局部曝光 | `local_adjust_ev` | −3…+3 | 0.05 | 0 | `+1.00 EV` |
| 中心 X | `local_mask_center_x` | 0…1 | 0.01 | 0.5 | 百分比 |
| 中心 Y | `local_mask_center_y` | 0…1 | 0.01 | 0.5 | 百分比 |
| 角度 | `local_mask_angle` | −180…180° | 1 | 0 | `0°` |
| 范围 | `local_mask_length` | 0.02…1 | 0.01 | 0.5 | 百分比 |
| 羽化 | `local_mask_feather` | 0…1 | 0.01 | 0.3 | 百分比 |
| 形状 | `local_mask_shape` | 0 线性 / 1 径向 | 互斥 chip | 0 | — |
| 启用 | `local_adjust_active` | 开 / 关 | 开关 | 关 | — |

`localAngleEnabled()`（`model/localAdjust.ets:101`）是角度置灰的唯一判断；
UI 单位 = 引擎单位，百分比 / EV 格式化只在 `localValueText()` 一处。

## 3. 工程与配方持久化

| 位置 | 内容 |
|---|---|
| `services/projectStore.ets:86` | `Recipe.localAdjust?: LocalAdjustParams` |
| `services/projectStore.ets:242,293,499` | 建项 / 保存 / 读取三处 `normalizeLocalAdjust`；读取不写盘 |
| `model/preset.ets:76,238,305,372` | `PresetBody.localAdjust?`、导入补默认、`applyPlan` 缺块保留当前值 |
| `services/presetService.ets:361` | 配方保存 / 复制带上 `localAdjust` |
| `components/PresetSheet.ets:114` | 当前配方 → `PresetBody` 带上 `localAdjust` |
| `viewmodels/EditorVM.ets:319` | `Snapshot.localAdjust` |
| `viewmodels/EditorVM.ets:1294` | `applyRecipe()` 读回局部参数 |
| `viewmodels/EditorVM.ets:1385-1391` | `currentRecipe()` 写入 `localAdjust` |
| `viewmodels/EditorVM.ets:3941` | 撤销 / 重做恢复局部参数 |
| `viewmodels/EditorVM.ets:4860` | `sameSnapshot` 纳入 `sameLocalAdjust` |
| `services/batchExport.ets:462` | 批量导出全量下发（关闭时为空对象） |

撤销层新增 `UndoLayer='local'`；`runLocalCommit()` 成功后
`pushHistory({layer:'local',label:'局部'})`，可回退开关、形状与六个参数。
旧工程 / 旧配方 / 旧快照缺 `localAdjust`：`normalizeLocalAdjust(undefined)` 补中性，
不抛错；`projectStore.readRecipe()` 只在内存里补，不主动改写 `recipe.json`。

## 4. 说明页

`app/entry/src/main/ets/model/editorGuide.ets:486-521` 在「前期」新增 6 条：

1. 局部调整（开关）
2. 局部形状 · 线性 / 径向
3. 局部中心 / 范围
4. 局部羽化
5. 局部曝光（EV）
6. 局部调整 · 使用时机

页面上的组计数读 `group.entries.length`，总计数读 `GUIDE_ITEMS.length`，没有硬编码。
当前实际统计：界面 21 / 胶片 6 / 印相 17 / **前期 41（新增 6 前为 35）** /
边框 4 / 相纸 2 / 调色 16，合计 **107**（另有 1 条 `EMPTY_GUIDE_ENTRY` 占位）。
仓库里 FR 对照表写的「前期 22 条」是更早版本的快照，与当前源码不一致；本轮按源码实际数
41 / 107 记录，未为凑旧数字删除既有条目。

## 5. 单测

新增 `engine-ohos/tests/arkts/localAdjust.test.mjs`（11 项）：

- 中性状态完整 JSON 为 `{}`，不出现任何 LOCAL 键；
- 从未开启 → 关闭：delta 为 `{}`（零开销）；
- 开启：严格 8 个键，键名与引擎逐字一致；
- 开启 → 关闭：只发 `local_adjust_active:false`，其余 7 键不发；
- 开着改一个参数：delta 只含该键；
- 线性角度可调 / 径向角度置灰；
- EV 与百分比读数格式；
- 老配方缺 `localAdjust` → 中性，不抛错；
- 脏数据夹取；
- 撤销快照 JSON 深拷贝后恢复开启状态与六参数；
- `sameLocalAdjust` 自等 / 任一键变化不等。

其它测试同步更新：

- `chipKeys.test.mjs`：条数 41 → 50，新增 9 个 key 往返；
- `preset_test.mjs` / `batch.test.mjs`：构建清单加入 `localAdjust`，测试 Recipe 加 `localAdjust`。

结果：`bash engine-ohos/tests/arkts/run.sh` **全绿**：
`localAdjust 11 passed`、`chipKeys 155 passed`、`preset 35 passed`、`batch 8 passed`，
其余既有套件无 FAIL。

## 6. 编译

```text
DEVECO_SDK_HOME="D:/Software/DevEco Studio/sdk" \
JAVA_HOME="D:/Software/DevEco Studio/jbr" \
"D:/Software/DevEco Studio/tools/hvigor/bin/hvigorw" assembleHap --no-daemon
> hvigor BUILD SUCCESSFUL in 10 s 342 ms
```

未构建发布包、未改 `app/AppScope/app.json5` 版本号。

## 7. 零开销走查（grep）

```text
$ grep -rn "local_adjust_active|local_mask_shape|...|local_adjust_ev" \
    app/entry/src/main/ets --include=*.ets
```

命中只有：

- `app/entry/src/main/ets/model/localAdjust.ets:200-242`（唯一键名出处）；
- `app/entry/src/main/ets/model/editorGuide.ets:487-488`（说明页文案）。

调用点：

- `viewmodels/EditorVM.ets:2959` → `localDelta()`；从未开启时返回 `'{}'`，
  开启 → 关闭只返回 `{"local_adjust_active":false}`；
- `viewmodels/EditorVM.ets:4276` → `localJson()`；`active=false` 第一行返回 `'{}'`；
- `services/batchExport.ets:462` → 同样 `localJson()`；
- 页面 / 服务没有第二处手写 LOCAL 键。

结论：`local_adjust_active=false` 时，`pushShootCommit()` 与 `syncParams()` 拼出的
`set_params` 都不包含这 8 个键（关闭那一次只带 `active:false` 一笔）。

## 8. 合规

- 新形状 chip：视觉 36vp，热区 44×44vp；不是图标字形，不受 8vp 图标规则影响。
- 新类别图标：放在 36vp 圆容器内，图标字号 `CAT_ICON`（现有类别同规格）。
- 新配色：选中文字 `DARK.accent` 对深色底沿用现有 chip 配色；未引入新的低对比度组合。
  选中底色 `#1AE8A317`（琥珀 9% 透明叠加），文字仍是现有 accent，未改变既有对比度档位。
- 未新增页面 / 转场，无需 `pageTransition` 变更。

## 9. 遗留

1. 图上直接拖拽中心点、画面内蒙版可视化 / 画笔未做（下一轮）。
2. 真机渲染、触感、观感未验（设备掉线，本轮只有编译 + 纯函数/静态验收）。
3. 说明页历史文档里的「前期 22 条」与源码实际 41 条不一致，需文档维护者统一口径。

---

新增条目数：说明页 +6，前期组 35→41；chip +9，类别 +1。  
单测数：新增 11 项；全量 `run.sh` 全绿（localAdjust 11 / chipKeys 155 / preset 35 / batch 8）。  
编译是否通过：`hvigorw assembleHap --no-daemon` → BUILD SUCCESSFUL。  
零开销证明结论：关闭时 `localJson()`/`localDelta()` 返回 `{}`，8 键只存在于 `model/localAdjust.ets`。  
遗留：图上拖拽中心点、蒙版可视化 / 画笔未做；真机未验。  
是否改了 Recipe/Preset 格式：是，`Recipe.localAdjust?` 与 `PresetBody.localAdjust?` 为**可选新增字段**，旧文件缺字段补中性、不报错；未改 schema 版本。
