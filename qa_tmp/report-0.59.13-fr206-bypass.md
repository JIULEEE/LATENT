# report · 0.59.13 FR-206 无胶片旁路：宿主脚本修复 + 三组复测

- 日期：2026-11-17
- 口径：宿主 GPU（RTX 3060 Ti / Vulkan），**未上真机**；未改生产引擎/App 源码、未升版本、未打包
- 数据：`qa_tmp/fr206-20261117/`（`stats.json`、`host-run.log`、`handshake-check.log`、6 张 PNG、`grid17.npz`、`plan_b_opt*.npz`、`separability.json`）
- 复测入口：`python engine-ohos/tests/film_bypass/probe_fr206_three.py [--only app|host]`

## 1 握手失败的真正根因（`stdout closed at 0/8 bytes`）

不是协议/管道问题，而是宿主子进程**根本没进 `main`**，两条都能稳定复现空 stdout + 空 stderr：

| 场景 | 退出码 | 含义 |
|---|---|---|
| PATH 无 MinGW 运行库 | `3221225781` = `0xC0000135` | `STATUS_DLL_NOT_FOUND` |
| PATH 首位是 Git 自带 `D:\Software\Git\ucrt64\bin` | `3221225785` = `0xC0000139` | `STATUS_ENTRYPOINT_NOT_FOUND`（同名 `libstdc++-6.dll` 另一套 ABI 遮蔽了 mingw64 那份） |

旧 `ensure_host_runtime_on_path()` 用 `shutil.which` 找 DLL；`which` 走 `PATHEXT`，只解析可执行文件，**永远找不到 `.dll`**。于是「运行库缺失」被读线程误报成「对端关管道」。

修法（`engine-ohos/tests/film_bypass/run_host_bypass.py`）：

- `:47` `_runtime_dir()` 用 `os.path.isfile` 实查三份 DLL，不再依赖 `which`；
- `:54` `_candidate_dirs()` 优先取 `CMakeCache.txt` 的 `CMAKE_CXX_COMPILER` 目录，再 `C:\msys64\mingw64\bin`、`ucrt64`、exe 目录、PATH；
- `:87` `_launches()` 用 `--version` 真启动一次并解码退出码，只有真能起来的目录才被接受（避免「找到了 DLL 但 ABI 不对」）；
- `:171-197` `_exit_diagnosis()` 把退出码/十六进制/最后 4 行 stderr 带进异常；`:204-211` 不再是裸的 "stdout closed"；`:227-242` `close()` 补 kill/wait/join/关流；
- 宿主二进制按当前树重编：`ninja -C engine-ohos/build/host-film` EXIT 0，exe 时间 2026-11-17 20:36:33。

验证（PATH 首位仍是 Git ucrt64 的 shell 里）：

```
runtime_dir: C:/msys64/mingw64/bin
backend: NVIDIA GeForce RTX 3060 Ti
[launcher] MinGW runtime from C:/msys64/mingw64/bin
```

## 2 三组重测（App 真实口径）

输入 `default_scene.jpg`，长边 1600，`kodak_portra_400` + `kodak_portra_endura`，前期全中性。
App 口径 = `input_color_space="sRGB"`（`model/colorSpace.ets:64`、`EditorVM.ets:5441-5453`），
RGBA8 先做 sRGB EOTF 成线性 f32 再 `spk_open`（`napi_init.cpp:478-488`）。

| 帧 | mean (R/G/B) | median (R/G/B) | std | p01/p99 | AE EV |
|---|---|---|---|---|---|
| 默认态直出 `source_direct` | 78.551 (68.208/73.945/93.500) | 55/65/85 | 54.78 | 1/219 | — |
| 无胶片 AE-on | 71.890 (55.794/72.787/87.089) | 16/21/24 | 80.22 | 0/225 | +0.73311 |
| 无胶片 AE-off | 48.886 (40.797/46.987/58.875) | 15/18/20 | 61.86 | 0/226 | — |

| 比较 | RMSE | 均值差 | 通道均值差 | 通道中位差 | 8 箱最大 |
|---|---|---|---|---|---|
| 直出 vs 源图 | **0.000** | 0.000 | [0,0,0] | [0,0,0] | 0.0 |
| 无胶片 AE-on vs 直出 | **39.683** | −6.661 | [−12.415, −1.158, −6.411] | [−39,−44,−61] | **75.996** |
| 无胶片 AE-off vs 直出 | **44.782** | −29.665 | [−27.412, −26.958, −34.625] | [−40,−47,−65] | 77.107 |
| 无胶片 AE-off vs AE-on | **43.828** | −23.004 | [−14.997, −25.801, −28.214] | [−1,−3,−4] | 110.636 |

8 箱（箱 0→7，R/G/B）AE-on−直出：
`(+0.1,−3.0,−9.3) (−23.6,−30.5,−45.5) (−45.4,−47.0,−50.9) (−26.4,+20.4,+35.9) (+54.9,+76.0,+52.8) (+18.6,+53.7,+38.7) (−17.6,+20.3,+17.6) (−34.3,−2.5,+3.0)`

**宿主旧口径对照**（`ProPhoto RGB`→`sRGB`）：AE-on `78.552`、EV +0.745、AE-off `51.022`；
AE-on−直出 RMSE **41.825**、均值 −0.006、通道 [2.216, 1.631, −3.867]、8 箱 +77.986…−51.701。
FR 表里旧的 `41.826 / +0.007` 就是这一组，在当前树可复现 —— 它只属于宿主口径。

**旧数据作废**：老报告的「8 箱 +32.40…−101.58」在当前树两种口径都复现不出（现为 +77.99…−51.70 / +76.00…−50.91）。

## 3 口径问题（为什么以前一直「测不出来」）

- 宿主把任何栅格都解成线性 ProPhoto（`engine-ohos/upstream/engine/host/image_io.cpp`），所以 `ProPhoto RGB` 串实际是 **ProPhoto→sRGB**；App 是 **sRGB→sRGB**。用 App 口径时「直出 vs 源图」RMSE 0.000、8 箱全 0，这才是合法锚点；宿主口径直出自身有 0.325 往返差。
- 老门槛（`11-真机测试清单.md:752`：总均值差 ≤12、|R−G|/|G−B| ≤6）在宿主口径下是**假绿**：宿主 today 0.59/5.50 过，App 口径 **11.26**/5.25 的 |R−G| 不过。
- 老门槛只看均值，RMSE 39.7 / 8 箱 76 完全测不到。**建议**：
  - 档 1「与原图一致」：全局 RMSE ≤3 DN 且每个 8 箱 |Δ| ≤2 DN（FR-213 已有 0.955 / ≤2 DN 先例）；
  - 档 2「可接受的中性印相」：老均值门槛 + RMSE ≤12 DN 且 8 箱 |Δ| ≤15 DN。
  - FR-206 一律用 `probe_fr206_three.py --only app` 的数字。

## 4 方案 A vs B

### 方案 A：`film_bypass` 直接走 `run_source_direct`

- 已存在：`pipeline.cpp:2587-2680`（FR-219）。App 口径对源图 **RMSE 0.000**；边框/日期由 `node_overscan` + `node_overscan_light` 在直出内画（FR-213），几何仍生效。
- 真正要改的是 5 个**派发层**判定点，不是删节点：`pipeline.cpp:441`（`source_direct_matrix_` 构建条件）、`:534`（direct `node_count_`）、`:2681`/`:2939`（`run_film`/`run_film_striped` 派发）、`:3005`/`:3038`（`run_print`/`run_print_striped` 早退）。**不能**在 `print_spectral` 等节点函数里就地短路（真实胶片/反转片/DI 共用）。
- 跳过：`film_prefix`（含 `node_auto_exposure`）、`film_scale_and_expose`（含宽容度/曝光补偿）、`film_boost`、`film_local_adjust`、`film_overscan`、`film_blurs`（halation/虚化）、`film_log_and_curves`、`film_couplers`、`film_grain`、五段印相。保留：input_cast、decode_input、geometry、overscan/日期、直出矩阵、cctf。
- 必须显式排除 `di_active_`（`pipeline.cpp:345`，DI 分支在 `print_spectral:2445-2449`）与 `scan_film`，否则无胶片下 16bit DI / 反转片会失去印相编码（App 侧 `exportService` 目前无 noFilm 门控，DI 在「无」下可达）。
- 产品代价：无胶片时相纸、印相 15 项、C/M/Y 中性滤镜、黑白场、曝光补偿、镜头虚化、宽容度、密度伽马、EDR、彩色滤镜全部 no-op；AE 不再运行（`last_ae_ev_.reset()`），AE-on 的 71.890 会变成 78.551 的「原图」。受影响调用方：`EditorVM.ets:5447`、`batchExport.ets:537,590`、`filmPreviewService.ets:348`、`marketPreviewService.ets:344`、`presetPreviewService.ets:310,396`。UI 需在「无胶片」隐藏/禁用印相页签与相纸（与现有「颗粒/光晕置灰 + toast」同一模式）。

### 方案 B：三通道 + 端点约束中性直印

- 纯数据改动：旁路表 `pipeline.cpp:255-285` 的三通道独立，`curve_interp`（`:2399`）现成；端点约束 `h(0)=0`、`h(1)=1` + 灰轴中性。
- 17³ 曝光网格拟合：无约束最优 **26.85 DN**；加灰轴中性 **28.68 DN**（灰阶 max |R−B| 3.94、|R−G| 1.01、mid 127.1/127.1/127.2）。
- 代回本场景（AE-off）：无约束 13.29、中性约束 **9.70**；均值差 +2.53，|R−G| 4.15、|G−B| 3.53，8 箱最大 **34.3**（当前 76.0）。
- **但 App 默认 AE 开**：把 +0.733 EV 代进去，同一静态表 RMSE 升到 **29.59**、均值 +23.3、|R−G| 10.81，老均值门槛都不过。原因是直出目标无 AE、旁路有 AE，EV 逐图变化，静态表无法同时抵消。B 要成立必须同时关掉无胶片下的 AE（又一处行为变化）。
- 结构上限：印相链强不可分 —— 固定 R=128 扫 G/B，R 输出跨 **189.92 DN**（29.1…219）；G=B=255 时 R 只从 218 到 219。3 条一维曲线无交叉项，反解不了 3×3 耦合。3D LUT 放旁路之后 = 绕开印相（等于 A）；放印相之后纸白把高光压到 219，天花板 [237,219,225]，本场景 1.13% 像素超 ceiling，硬下限 RMSE 0.77，8 箱高光仍差 30+ DN。

### 结论

- 目标「无胶片 = 原图」（RMSE ≤3 / 8 箱 ≤2）：**B 达不到，A 是唯一达标解**（0.000 / 0.0）。
- 目标退到老门槛（均值 ≤12、通道离散 ≤6）：B 在 AE-off 能过、AE-on 不过，且 8 箱 34 DN 的色调差肉眼可见。
- **推荐 A**；仅当产品坚持「无胶片仍要能调印相」才选 B，并接受「不等原图 + 必须关 AE」。

> Plan B 的场景数字是 17³ 网格三线性回代预测（网格重建误差 0.319 DN），不是引擎实渲；要成为结论需把三条曲线烘进旁路表再跑一次（碰引擎，本轮未做）。

## 5 未做到 / 存疑

- Plan B 未实渲；AE-on 的 B 数字基于本图 +0.733 EV，换图会变（结构性问题）。
- 真机未验；所有数字是宿主 GPU。
- `probe_fr206.py:73`、`run_source_direct.py:49`、`run_host_bypass.py:354` 的内置场景仍用 `ProPhoto RGB`；本轮只加了共享 App 口径 helper（`run_host_bypass.py:272-312` `srgb_decode` / `app_linear_srgb_input` / `write_linear_srgb_tiff`），未改既有基线。
- 方案 A 的 App 侧 UX 门控未实现（无胶片隐藏印相/相纸、DI 导出排除），只给了落点。

## 6 改动文件

- `engine-ohos/tests/film_bypass/run_host_bypass.py`（改：loader 根因修复 + App 口径 helper）
- `engine-ohos/tests/film_bypass/probe_fr206_three.py`（新增：三组 × 两口径）
- `qa_tmp/fr206-20261117/*`（数据；`qa_tmp/` 在 `.gitignore` 内）
