# 报告 · v0.59.15 官方配方 15 → 23 条（人像 4 + 日常 4）

日期：2026-11-17 · 版本 `5915 / 0.59.15` · 真机：**已装复验（2NP0224A10015764）**

## 1 现象

官方配方只有 15 条，人像只有 2 条（Portra 人像 / 黑白 T-Max 棚拍），日常只有 2 条
（Gold 日常 / 半格复古）。缺常见的人像光线与日常场景（暖调、白棚、霓虹、窗光、快照、
阴雨）。

## 2 改法

### 2.1 新增 8 条（原 15 条与顺序不变）

| # | id | 名称 | 胶片 × 相纸 | 片门 | 演示点 |
|---|---|---|---|---|---|
| 16 | `official_portrait_golden_hour` | 人像 · 黄金时刻 | Portra 400 × Endura Premier | 135 | 暖金高光、暗部留细节 |
| 17 | `official_portrait_studio_clean` | 人像 · 棚拍干净 | Portra 160 × Portra Endura | 645 | 中性白棚、低饱和、高光平滑 |
| 18 | `official_portrait_neon_night` | 人像 · 霓虹夜 | CineStill 800T × Ultra Endura | 135 | 3200K 钨丝底 + 青品霓虹、光晕拉满 |
| 19 | `official_portrait_bw_soft` | 人像 · 黑白柔光 | HP5 Plus 400 × Multigrade IV RC | 6×7 | 柔反差、提亮暗部当反光板 |
| 20 | `official_daily_cafe` | 日常 · 咖啡馆 | Gold 200 × Crystal Archive II | 135 | 暖木色 + 奶泡高光 |
| 21 | `official_daily_home_window` | 日常 · 居家窗光 | Portra 400 × Portra Endura | 135 | 阴天窗光、低反差高调 |
| 22 | `official_daily_commute` | 日常 · 通勤快照 | UltraMax 400 × Ektacolor Edge | 135 | 消费级硬度与颗粒 |
| 23 | `official_daily_rainy_walk` | 日常 · 雨天散步 | Fuji C200 × Crystal Archive II | 135 | 青灰冷调、低饱和 |

彩色胶片只配 RA-4 相纸，黑白只配 Ilford Multigrade IV RC；23 条全部通过
`isCompatible`。黑白条目 `halation_active=false`，与现有黑白配方一致。

### 2.2 数据

`app/entry/src/main/resources/rawfile/presets/official.json`：
**23 条 / 26,928 B** / sha256
`1423562403e75814317243cfbcfa2d7b3fd731c65ec169dfbf5d5f6ab5431f70`。

### 2.3 随包封面（8 张，全部 render，无 fallback）

| id | 尺寸 | 字节 |
|---|---|---|
| official_portrait_golden_hour | 320×213 | 17,931 |
| official_portrait_studio_clean | 320×237 | 18,990 |
| official_portrait_neon_night | 320×213 | 17,787 |
| official_portrait_bw_soft | 320×266 | 16,224 |
| official_daily_cafe | 320×213 | 17,715 |
| official_daily_home_window | 320×213 | 19,277 |
| official_daily_commute | 320×213 | 17,433 |
| official_daily_rainy_walk | 320×213 | 18,277 |

均长边 320、≤60 KB。目检拼图 `qa_tmp/preset-covers-sheet-05915.jpg`：
黄金时刻暖橙高光、棚拍中性、霓虹夜蓝品、黑白柔光正常灰阶；日常四张区分清楚，无过曝发红。

### 2.4 测试与文档

- `preset_test.mjs`：官方条数 15 → 23，唯一 id / 字段 / 兼容性断言随动（44/0）。
- `batchPresetFixes.test.mjs`：随包封面一一对应 15 → 23（45/0）。
- `doc/148`：表格补 8 行，正文 15 → 23。
- `doc/45 FR-172`：同步 23 条；**保留 0.59.14 的 FR-223 / FR-224**。
- `doc/06`：15 套 → 23 套，补 8 条文案。
- `doc/00`：新增 v0.59.15 版本行；配方库表版本与条数更新。
- `changelog.ets`：新增 0.59.15 四条；0.59.14 三条原样保留并置 `current: false`。

## 3 验收数值

### 3.1 单测

`bash engine-ohos/tests/arkts/run.sh` → **EXIT 0**；全部套件 `0 failed`
（1423 条 ok 断言；21 个 suite 汇总行均 `0 failed`）。日志 `qa_tmp/run-05915.log`。

### 3.2 静态门禁（全部 EXIT 0）

| 脚本 | 结果 |
|---|---|
| `check-invisibles.py .` | EXIT 0 |
| `check-fr-table.py` | **738 个引用，问题 0** |
| `check-ui-compliance.py` | 69 处图标 · FAIL 0 · WARN 0 · PASS |
| `check-market-data.py .` | films 28/28 · papers 7/7 · frames 10/10 · PASS |

### 3.3 产物

`bash engine-ohos/scripts/build-app-release.sh` → EXIT 0，`verify-release --submit` **PASS**。

| 产物 | 大小 | sha256 |
|---|---|---|
| `engine-ohos/dist/LATENT-v0.59.15-arm64-sign.hap` | 26,476,973 B | `8484d9d291e352a2ee8831c04e4b9f723fc051ca1880d7bd8a77d78c3a2c5651` |
| `engine-ohos/dist/LATENT-v0.59.15.app` | 15,251,309 B | `d723c1efab37b3973ff079e8174f9edb16c4c2654ab39989219641ddb4bd9e7f` |

versionCode 5915 / versionName 0.59.15；profile type=release；acls=0；**SPIR-V 45/45**。
HAP 比 0.59.14 增加约 160 KB，与 8 张封面（约 145 KB）相符。

## 4 真机复验

`install -r LATENT-v0.59.15-arm64-device-sign.hap`（29,973,398 B `e3900457…`，未卸载、未清数据），
`bm dump` = **5915 / 0.59.15**。

| 项 | 实测 |
|---|---|
| 配方页计数 | **23 条** |
| 市场缩略图 | 23 个缓存文件；旧 15 条全部 `reason=disk-hit`（v4 键稳定，未重渲） |
| 新 8 条 | 各一次 `reason=rendered`：1077 / 517 / 361 / 226 / 247 / 248 / 235 / 274 ms |
| 封面 | 8 张全部真实渲染图，无 fallback / 无空白 |
| 截图 | `qa_tmp/device-05915/00-market.jpeg`（23 条）、`01-scroll1.jpeg`（黄金时刻）、`02-scroll2.jpeg`（其余 7 条） |
| 日志 | `qa_tmp/device-05915/latent.log` |

> 时序澄清：上表数据采集于 21:52–21:53（当时 `bm dump` = 5915）。**22:10:50 另一会话用
> `bm install -r -d` 装入了版本号同为 5913 的 0.59.13 探针包**（`updateTime`
> 1794924650350），把设备降回 0.59.13。该覆盖发生在本轮全部取证之后，不影响上表；
> 「配方页 23 条」这一判据 0.59.13（15 条）也无法伪造。设备未卸载、未清数据
> （`installTime` 保持 1794921422312，preview 缓存 23 个文件仍在）。

## 5 未做 / 待补

1. 未提交 git。
2. 出 device-sign 包时 `build-hap.sh --app` 会覆盖同名 release HAP；本轮已把 device-sign
   重命名为 `-arm64-device-sign.hap`，并重跑 `build-app-release.sh` 恢复 release HAP/.app。
   还原后 `app/build-profile.json5` sha256 与备份一致（`db0653b2…`）。

## 5 协作

- 本轮与 `spektralab-oh-2c` 的 0.59.16（G6 调色）错开：0.59.15 由本会话收口，
  `app.json5` / `changelog.ets` 单一写入；对方期间不改进包源码。
- 新增配方首进市场会各出现一次 `reason=rendered`（8 张），属预期，不是缓存回归
  （0.59.14 已把缓存键固定为 v4）。
