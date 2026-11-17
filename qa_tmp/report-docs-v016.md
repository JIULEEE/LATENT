# v0.16.0 文档改动报告（LATENT · 潜影）

> 日期：2026-11-05 · 范围：只改 `doc/`，未触碰 `app/`、`engine-ohos/`（本文件在 `qa_tmp/`）
> 事实来源：`qa_tmp/report-v0160.md`（M1/M2/M3 实测）、`design/11-v1.1-v2-规划.md` §2（M1–M7 口径）、`qa_tmp/report-docs-v015.md`（上一轮改动，去重）
> 所有 `path:line` 均以 2026-11-05 10:1x 的树 `grep -n` 复核（另一子代理正在改 M4，部分行号已漂移，文中已标注）

## 1. 改动清单

| 文件 | 改动 | 行数 |
|---|---|---:|
| `doc/05-开发文档/45-FR实现对照表.md` | FR-57 ⬜→✅（代码完成/真机待验，补 `openFilms` + 5 处遍历 + `migrateUnlockedFilms`）；FR-14 →🟡 M4 进行中（kernel/NAPI 已落地、UI 缺）；FR-16 🟡→✅（`contrast_mask_scale` 进「范围」chip，`contrast_mask_scheme` 不做并给理由）；新增 **FR-60 引擎库重编与符号完整性** ✅；表头图例补「✅ 可带真机待验后缀」；M1 未完成的前置警告改成已完成；顺带修正 FR-05/FR-41 的 `printui` 19→21 条、FR-15 的 NAPI 导出 10→11 个 | 158 → 163（+5） |
| `doc/05-开发文档/72-M1-引擎库重编与符号核对.md` | **新建**：为什么必须重编（`CMakeLists.txt:18` 的 `ENGINE_LIB_DIR`）、两套 ABI 命令与耗时（arm64 8.0 s / x86_64 7.3 s）、踩坑三条（MSYS 无 `strings` 假阴性 / `kKernels[]` 字符串不是 C 符号 / `EXPECTED_SPV` 与 `EXPECTED_FILES` 两套断言）、可照抄核对清单、未验边界 | 新增 131 |
| `doc/05-开发文档/73-M2-21支胶片开放.md` | **新建**：只改 `available` 为何无效（5 处 `MVP_FILMS` 遍历，逐处当前行号）、`openFilms()` 语义、`hidden_films` 一次性迁移与理由、未验证风险（2383/2393 `stage="printing"`、4 支 `derived`、2 支 `alias`）、样张矩阵仍 6 支的原因、残留与债（`FilmSheet.ets:51` 死代码、`gen-market-data.py --check` 漂移） | 新增 94 |
| `doc/05-开发文档/11-真机测试清单.md` | 新增 `## 15.25 v0.16.0（8 条）`：21 支可选出图（抽 6 支含 2383）、胶片顺序跟随市场、局部对比滑杆 ±20 步、样张矩阵 18 格全绿、首装资源部署数 129/130、`LIVE` 徽标、导出、内存峰值 | 511 → 526（+15） |
| `doc/00-项目总览与路线图.md` | 版本行 v0.15.4→**v0.16.0**（并加一条 v0.16.0 版本线）；「当前交付包」换成 `dist/LATENT-v0.16.0-arm64-sign.hap`；§4.2 路线图 M1/M2/M3 标 ✅、M4 标 🟡 进行中（M2 描述改为「置 available + 改遍历」的实况）；文档地图补 72、73 | 206 → 209（+3） |

## 2. 关键事实核对（写进文档前逐条复核）

| 结论 | 复核方式 | 结果 |
|---|---|---|
| 可选胶片 6→27、`available:false` 只剩相纸 | `grep -c "available: false" materials.ets` / `"available: true"` | 4 / 30（4 条全在 `OTHER_PAPERS`，`:232/237/242/247`） |
| 5 处遍历确实改走 `openFilms()` | `grep -rn "openFilms()" app/entry/src/main/ets` | `S2Editor.ets:2007`、`S2Editor.ets:2313`、`S1Home.ets:753`、`materials.ets:290`、`materials.ets:299` |
| 已无「只遍历 6 支」的列表源 | `grep -rn "MVP_FILMS" app/entry/src/main/ets --include=*.ets` | 仅定义 `:49`、拼接 `:254`、`EditorVM.ets:454/2335` 兜底、`FilmSheet.ets:10/51`（死代码） |
| 2383/2393 是印片正片 | `grep -n '"stage"' profiles/kodak_2383.json kodak_2393.json` | 两者 `:15` 均 `"printing"`；`materials.ets:198/204` `iso: 0` |
| 局部对比新键的量程/默认 | `grep -n contrast_mask_scale printParams.ets` | spec `:135-148`、夹紧 `:223`、delta `:305-317`（`scale` 在 `:316`）、默认 0.03 在 `:49` |
| `contrast_mask_scheme` 唯一合法值 | `grep -n is_known_contrast_mask_scheme params.cpp` | `:368` 只认 `"gaussian"`，`:450-451` 报错文案 |
| `printui` 21 条 / `paramsContract` 8 条 | `bash engine-ohos/tests/arkts/run.sh` | `printui: 21 passed, 0 failed`；`paramsContract 8 passed` |
| 两套库/`libentry.so` 时间戳与大小 | `ls -l --time-style=long-iso build-verify/{arm64,x86_64}` | 09:27 全套；`libentry.so` 1279104 B（arm64） |
| `llvm-strings` 命中数「2」的来历 | 逐个 `.o` 拆出来查 | 每个名字 2 份：`vulkan_gpu.cpp.o`（`kKernels[]`）+ 派发处 `contrast_mask.cpp.o` / `overscan.cpp.o` / `pipeline.cpp.o` |
| spv 与资源计数的关系 | `build-engine.sh:147`、`build-hap.sh:74/79`、`resourceService.ets:28` | v0.16.0：41 / 41 / 129 = 88+41；M4 后：42 / 42 / 130 |

## 3. 偏离与说明

1. **✅ 的含义改了（并写进表头图例）**：原图例是「✅ 离线证据齐 · 🟡 代码完成、真机待验」，两条与本次任务书「FR-57/FR-16 标 ✅（代码完成、真机待验）」冲突。处理：`✅` 后面允许跟「代码完成（真机待验）」后缀，并说明理由（旧口径把「有门禁的成品」与「只有代码、无门禁的半成品」混成一个符号；🟡 现只留给 FR-14 这种代码在写的行）。核心表 FR-01~FR-13 的旧用法不受影响。
2. **M4 并发开发，行号会漂**：写文档期间另一子代理已把 `spk_scene_latitude.comp`、`vulkan_gpu.cpp:109` 登记、`napi_init.cpp:835` 的 `sceneLatitude` 落地，spv 41→42、`EXPECTED_FILES` 129→130。FR-14 行按「kernel + NAPI 已落地、缺一键测量 UI」的 10:10 现场写，并标注了时间戳；FR-60 的 41 与 §15.25 第 5 条的 129 都注明了「v0.16.0 验收现场值，M4 后为 42/130」。
3. **FR-15/19/20 维持规划状态**（⬜ M5/M7/M6），只顺手把 FR-15 里「`napi_init.cpp:789-800` 只导出 10 个函数」改成现况（`:826-838`，11 个，新增的是 M4 的 `sceneLatitude`，与 DI 无关）。
4. **`contrast_mask_scheme` 不做的理由**写成一句可引用的话：唯一合法值是 `gaussian`（`params.cpp:368`），做下拉/分段控件等于假交互——接进参数面只增加一个恒等映射与一条错误分支。
5. **`gen-market-data.py --check` 现在是 EXIT=1**（实测）：`design/10-材料市场-数据.json` 仍有 25 个 `available:false`，而 `marketData.ets` 已手改。这不在本轮授权范围内（`design/` 数据 + 生成器都属另一条线），只在 `73` §6 记为隐性债并写明「在此之前别跑生成器」，未改数据。
6. **发现但未改的两处预存在表格错列**（与本轮无关，避免扩大范围）：`45-FR实现对照表.md:122`（FR-47 多一格 `v0.14.3`）、`00-项目总览与路线图.md:81-82`（M7/M8 行多一格）。

## 4. 校验输出

```
$ python engine-ohos/scripts/check-fr-table.py
  FR 表实现位置：检查 52 个引用，问题 0 个
  EXIT=0

$ python engine-ohos/scripts/check-invisibles.py .
       没有不可见字符
  EXIT=0
```

> 改动前 `check-fr-table` 是「检查 53 个引用，问题 0 个」，现为 52；差额来自 FR-14/FR-16/FR-57 三行重写（部分 `path:line` 形态的引用不再以 `.ets` 结尾，脚本本就不计数），52 条全部解析成功。
