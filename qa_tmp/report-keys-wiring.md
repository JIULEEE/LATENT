# report-keys-wiring · Sprint C1-f 引擎已有键接线（第一批）

日期：2026-11-08
范围：11 键接线 + `experimentalUi` 默认值改 true
约束：未构建、未改 `app/AppScope/app.json5`（导出链路另一代理在改）

## 1 改动文件与行

| 文件 | 关键行 | 改动 |
|---|---|---|
| `app/entry/src/main/ets/model/printParams.ets` | 21/29、66–72、97–101、227–240、315、350、381–385、407–411、431、434–440、473、515–516、562 | `PrintKey`/`PrintToggleKey` 加 4 键；`PrintParams`/`NEUTRAL_PRINT` 加 5 字段；`PRINT_SPECS` 加 C/M/Y 中性；`getPrint`/`withPrint`/`withPrintFlag`/`samePrint`/`printDelta` 全链路；`ILLUMINANT_OPTIONS` + `withPrintIlluminant`/`getPrintIlluminant`；`PRINT_CATEGORIES` 加「光源」「眩光开关」 |
| `app/entry/src/main/ets/model/shootParams.ets` | 39–41、67–72、101–103、241–262、317–350 | `ShootKey`/`ShootParams` 加 3 键；`SHOOT_SPECS` 加画幅/扫描光圈；`getShoot`/`withShoot`/`normalizeShoot`/`sameShoot`/`shootDelta`/`shootJson` 全链路；`EXPOSURE_METHOD_OPTIONS` / `FILM_FORMAT_OPTIONS` |
| `app/entry/src/main/ets/model/frameParams.ets` | 9–15、33–34、62–63、111–113、148–155、237–244、约 280+ | 18 键；`FramePlacement`；`getFrame`/`withFrame`/`normalizeFrame`/`sameFrame`/`frameDelta`/`frameJson`；`FRAME_SPECS` + `frameSpecOf`/`frameNeutralUiOf` |
| `app/entry/src/main/ets/viewmodels/EditorVM.ets` | 250–253、718–722、1126、1151–1153、1180–1184、1236–1240、1869–1871、1885、1890–1894、2586、3602–3606 | `@Trace` 5 字段；printParams/applyRecipe/applySnapshot/setPrintDraft/setPrintSwitch；`setPrintIlluminant`；`shootText`；`setShootDraft` 支持 string；`RecipeSnapshot` 加 filmFormat/enlarger/filterNeutral |
| `app/entry/src/main/ets/pages/S2Editor.ets` | 5150–5156、5186–5278、5772–5780、6045、6097–6120、6209–6214、6379–6383、6390–6415 | 印相光源药丸、眩光开关；前期画幅/测光/扫描光圈；背印位置加片边；背印边距摘要 + 浮层两支滑杆；`commitFrameValue` |
| `app/entry/src/main/ets/model/shootCategories.ets` | 14–16、40 | 光学组加「画幅 / 测光 / 扫描光圈」 |
| `app/entry/src/main/ets/model/editorGuide.ets` | 243–267、349–367、558–564、1058 | 新增 7 条说明 + `眩光开关 → 眩光` 别名 |
| `app/entry/src/main/ets/services/cardService.ets` | 156 | 参数卡空槽显示「画幅 · 光源」 |
| `app/entry/src/main/ets/model/cardStrings.ets` | cameraFilter 文案 | 改为「画幅 / 光源」/「Format / Light」 |
| `app/entry/src/main/ets/pages/S6Settings.ets` | 139、202、577 | `experimentalUi` 初值/回填 true；文案「默认开启」 |
| `app/entry/src/main/ets/services/debugService.ets` | 222、224 | preferences 兜底与 catch 都返回 true |
| `engine-ohos/tests/arkts/run.sh` | 首组前 | 提前拷 `paramSpec` 并给 `frameParams.ts` 补 `.ts` 扩展名 / `import type` |
| `engine-ohos/tests/arkts/frameParams.test.mjs` | 49–58、61–63、72–77、92–95、115–119 | 15 → 18 键；补 inset 量程/默认值/三条 delta |
| `engine-ohos/tests/arkts/printui.test.mjs` | 23–24 | `PRINT_SPECS` 10 → 13 键 |

## 2 键名核对 11/11

脚本：`qa_tmp/check_keys_wiring.py`（从 `params.cpp` 抽 `kFields[]`，并确认键名出现在 App 源码）。

```
OK   enlarger_illuminant        engine=Y app=Y
OK   c_filter_neutral           engine=Y app=Y
OK   m_filter_neutral           engine=Y app=Y
OK   y_filter_neutral           engine=Y app=Y
OK   date_imprint_placement     engine=Y app=Y
OK   date_imprint_inset_x       engine=Y app=Y
OK   date_imprint_inset_y       engine=Y app=Y
OK   film_format_mm             engine=Y app=Y
OK   auto_exposure_method       engine=Y app=Y
OK   overscan_f_number          engine=Y app=Y
OK   glare_active               engine=Y app=Y

11/11 命中，拼写错误 0
```

## 3 单测

- `bash engine-ohos/tests/arkts/run.sh` → exit 0。
- 合计 326 条 `ok` 断言全绿；重点：frameParams 32 条（18 键）、delta 13 条、printui 31 条（13 spec）、paramsContract 8 条、preset 83 条。
- `python engine-ohos/scripts/check-ui-compliance.py` → PASS（44 处图标，FAIL 0 / WARN 0）。

## 4 未做项

- 135 半格双帧（按要求下一轮）。
- 未构建、未真机；UI bounds/观感待收口代理在真机补。
- 未改 `doc/05-开发文档/45-FR实现对照表.md` 与 `doc/00-项目总览与路线图.md`（版本号单一写入者规则，留给收口代理）。
- `filterNeutral` 已进 `RecipeSnapshot`，但参数卡只画「画幅 · 光源」，未把 C/M/Y 中性值画进固定网格（避免 34px 数字溢出）。

## 5 收尾

- 接了 11 个键：`enlarger_illuminant`、`c_filter_neutral`、`m_filter_neutral`、`y_filter_neutral`、`date_imprint_placement`、`date_imprint_inset_x`、`date_imprint_inset_y`、`film_format_mm`、`auto_exposure_method`、`overscan_f_number`、`glare_active`。
- 键名核对：11/11 命中，0 拼写错误。
- 单测：326 条断言全绿，exit 0。
- `experimentalUi` 新默认值：`true`。
