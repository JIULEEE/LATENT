# R4 · filter_density_checks 覆盖彩色负片 + 阈值化

版本：0.59.39（引擎测试轮）
范围：`engine-ohos/upstream/engine/tests/bw_checks.py`、`engine-ohos/upstream/engine/PORT_COVERAGE.md`
引擎源码未改，复用既有 `engine-ohos/build/bw-linux/spektrafilm_engine.so`（x86-64，2026-11-30）。

## 现象

`qa_tmp/report-0.59.38-filter-density-review.md` 指出：
- `filter_density_checks` 只跑黑白 Tri-X 400 + Multigrade，未覆盖彩色负片；
- 断言 `d0 == 0.0` / `d1 == 0.0` 严格相等，仅适用于宿主软件 Vulkan（lavapipe），真机跨驱动不成立。

## 改法

1. `bw_checks.py`
   - `main()` 新增 `color_pack = lambda g, film: {"film_stock": film, "print_stock": "kodak_portra_endura", "c_filter_neutral": 0.0}`（忽略 `g`，保持签名一致；彩色相纸无 Multigrade 档位）。
   - 新增调用 `filter_density_checks(e, check, color_pack, "kodak_portra_400")`，保留原 `filter_density_checks(e, check, pack)`（Tri-X + Multigrade）。
   - 彩色片只复用密度 0 / 0.5 / 1 与非法值拒绝，不复用「黑白中性」类断言（中性断言在 `main` 的 `FILMS` 循环内，未触及）。
   - 严格相等放宽为阈值：`d0 <= 1e-4`、`d1 <= 1e-4`；detail 仍打印 `max abs diff {:.6f}`。docstring 注明宿主 lavapipe 期望 0、真机用阈值。
2. `PORT_COVERAGE.md`：更新 `camera_filter_density` 行，写明黑白 + 彩色负片两种，PASS 总数 46 → 56。

## 验收数值（软件 Vulkan · lavapipe）

命令：

```
docker run --rm -v /home/jiulee/project/SpektraLab-oh:/w -w /w spk-bw-test:latest bash -lc \
 'VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json python3 engine-ohos/upstream/engine/tests/bw_checks.py --dylib engine-ohos/build/bw-linux/spektrafilm_engine.so'
```

汇总：**56 PASS / 0 FAIL**，`0 failure(s)`，`rc=0`。

密度相关逐行：

### 黑白 Tri-X 400（Multigrade）
| 检查 | 数值 |
|---|---|
| w25 density 0 = no filter | max abs diff 0.000000 |
| w25 density 1 = omitted default | max abs diff 0.000000 |
| w25 density 0.5 moves | vs 0 mean 0.17637 max 0.38975；vs 1 mean 0.02544 max 0.09108 |
| w25 monotonic 0→0.5→1 | blue ch1 0.5658 → 0.2340 → 0.1861 |
| w8 density 0 = no filter | max abs diff 0.000000 |
| w8 density 1 = omitted default | max abs diff 0.000000 |
| w8 density 0.5 moves | vs 0 mean 0.13313 max 0.35659；vs 1 mean 0.01189 max 0.03627 |
| w8 monotonic 0→0.5→1 | blue ch1 0.5658 → 0.2726 → 0.2496 |

### 彩色负片 Kodak Portra 400（Kodak Portra Endura）
| 检查 | 数值 |
|---|---|
| w25 density 0 = no filter | max abs diff 0.000000 |
| w25 density 1 = omitted default | max abs diff 0.000000 |
| w25 density 0.5 moves | vs 0 mean 0.24738 max 0.61276；vs 1 mean 0.08103 max 0.29148 |
| w25 monotonic 0→0.5→1 | blue ch0 0.0941 → 0.6525 → 0.7692 |
| w8 density 0 = no filter | max abs diff 0.000000 |
| w8 density 1 = omitted default | max abs diff 0.000000 |
| w8 density 0.5 moves | vs 0 mean 0.20205 max 0.41033；vs 1 mean 0.04759 max 0.14810 |
| w8 monotonic 0→0.5→1 | sky ch2 0.7274 → 0.3404 → 0.2049 |

### 非法值拒绝（两种胶片各一次）
- `camera_filter_density=2` → `'camera_filter_density'=2.000000 is outside [0.000000, 1.000000]`
- `camera_filter_density='0.5'` → `'camera_filter_density' expects float`

彩色负片未额外补 `auto_exposure` / `grain_active` 等参数：`QUIET` 已在 `render()` 中固定，渲染未报错，无需追加。

## 环境

- Ubuntu（Docker 镜像 `spk-bw-test:latest`，numpy 1.26.4）
- Vulkan：lavapipe（`/usr/share/vulkan/icd.d/lvp_icd.json`）
- 引擎：`engine-ohos/build/bw-linux/spektrafilm_engine.so`（x86-64，2026-11-30 构建，源码本轮未改）

## 结论

- 软件 Vulkan 已验：56 PASS / 0 FAIL，两种胶片密度 0/1 差值均 0.000000。
- **真机待补**：阈值放宽为 1e-4 是为跨驱动，真机数值尚未采集。
