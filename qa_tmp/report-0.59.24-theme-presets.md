# 报告 · v0.59.24 官方配方 23 → 33 条（冷白皮人像 + 风景 / 建筑 / 静物）

日期：2026-11-18 · 版本 `5924 / 0.59.24` · 真机：**未验（`hdc list targets` 为空）**

## 1 需求

用户 2026-11-18 两次追加：

1. 「弄那种什么人像冷白皮，就是那种调色方面的不用一定是胶片的」——要偏调色的人像肤色配方，不被胶片类型限制；
2. 「再弄点景色的那种，风景房屋什么的其他的几种类型的」——补风景、建筑等类型。

## 2 改法

### 2.1 新增 10 条（原 23 条与顺序不动，官方共 33 条）

| # | id | 名称 | 胶片 × 相纸 | 演示点 |
|---|---|---|---|---|
| 24 | `official_portrait_cool_white` | 人像 · 冷白皮 | **无** × Portra Endura | 纯调色提亮、暗部抬青、肤色留粉 |
| 25 | `official_portrait_cream_cool` | 人像 · 奶油冷白 | Portra 400 × Portra Endura | 低反差奶油肤、高光偏冷 |
| 26 | `official_portrait_porcelain` | 人像 · 瓷白清透 | Pro 400H × Crystal Archive II | 提亮中间调、压泛红、日系通透 |
| 27 | `official_portrait_blue_cool` | 人像 · 蓝调冷白 | **无** × Portra Endura | 青蓝阴影 + 低饱和，弱光人像 |
| 28 | `official_landscape_mist` | 风景 · 晨雾青峦 | Portra 160 × Portra Endura | 低反差、抬青的雾感 |
| 29 | `official_landscape_coast_dusk` | 风景 · 海岸黄昏 | Ektar 100 × Endura Premier | 暖金高光压青蓝海面 |
| 30 | `official_landscape_forest_light` | 风景 · 林间光影 | Velvia 100 × Crystal Archive II | 苔绿浓、叶隙高光暖 |
| 31 | `official_architecture_white_blue` | 建筑 · 白墙蓝天 | Portra 160 × Portra Endura | 白墙不脏、蓝天不紫 |
| 32 | `official_architecture_warm_brick` | 建筑 · 老巷暖砖 | Gold 200 × Ektacolor Edge | 砖墙偏暖、阴影带褐 |
| 33 | `official_stilllife_window` | 静物 · 窗边慢光 | Portra 400 × Portra Endura | 柔和窗光、低反差 |

「无胶片」两条（24、27）走 `filmId="none"`：引擎侧 `film_bypass=true`，仍跑印相 / 相纸 / 调色，
只是跳过负片感光与染料耦合，正是用户要的「不用一定是胶片、全看调色」。

### 2.2 数据

`app/entry/src/main/resources/rawfile/presets/official.json`：
**33 条 / 37,016 B** / sha256
`eb1364b3c0a75048eb934bf39752504b345e9032f9e1ff405742af267085286b`
（原 23 条逐字段 deep-equal，未重排）。

### 2.3 封面

`engine-ohos/scripts/preset-covers/gen_preset_covers.py` 补「无胶片」分支：
`filmId == "none"` 时 `film_stock="kodak_portra_400"`、`film_bypass=True`、`scan_film=False`；
其它配方走原分支，零改动。这是必要的——引擎只认真实 profile，旁路必须显式给 `film_bypass`。

10 张新封面全部 `render`，**无 FALLBACK、无 apply_grade 报错**：

| id | 尺寸 | 字节 |
|---|---|---|
| official_portrait_cool_white | 320×213 | 18,875 |
| official_portrait_cream_cool | 320×213 | 20,128 |
| official_portrait_porcelain | 320×213 | 21,438 |
| official_portrait_blue_cool | 320×213 | 19,259 |
| official_landscape_mist | 320×213 | 20,469 |
| official_landscape_coast_dusk | 320×213 | 20,817 |
| official_landscape_forest_light | 320×213 | 19,853 |
| official_architecture_white_blue | 320×213 | 22,909 |
| official_architecture_warm_brick | 320×213 | 18,453 |
| official_stilllife_window | 320×213 | 20,858 |

长边均 320、≤60 KB；封面目录共 33 张。目检拼图：
`qa_tmp/covers-05924-colds-skin.jpg`（4 条人像）、`qa_tmp/covers-05924-landscape-arch.jpg`
（6 条风景 / 建筑 / 静物）。四张冷白皮可区分（冷白偏蓝、奶油偏亮、瓷白偏灰、蓝调最深）；
六张风景/建筑可按冷暖与绿色区分，均非全黑。

### 2.4 测试与文档

- `preset_test.mjs`：官方条数 23 → 33（44/0）。
- `batchPresetFixes.test.mjs`：随包封面一一对应 23 → 33（45/0）。
- `doc/05/148-官方配方.md`：表格补 10 行、正文与字节数更新。
- `doc/05/45-FR实现对照表.md`：FR-172 计数 23 → 33，未新增节、未整表重写。
- `doc/06/03-应用市场文案.md`：23 套 → 33 套，补 10 条文案。
- `doc/06/14-版本说明-0.59.24.md`：新增（完整 / 精简 / 一句话 / 包信息）。
- `doc/00`：新增 v0.59.24 版本行；配方库表更新为 33 条、版本 `v0.59.24`。
- `changelog.ets`：新增 0.59.24 六条，0.59.23 置 `current: false`。
- `app.json5`：5924 / 0.59.24。

## 3 验收数值

### 3.1 单测

`bash engine-ohos/tests/arkts/run.sh` → **EXIT 0**；日志 `qa_tmp/run-05924.log`，
21 个 suite 汇总行全部 `0 failed`（`grep -cE '[1-9][0-9]* failed'` = **0**）。

### 3.2 静态门禁（全部 EXIT 0）

| 脚本 | 结果 |
|---|---|
| `check-invisibles.py .` | EXIT 0 |
| `check-fr-table.py` | **778 个引用，问题 0** |
| `check-ui-compliance.py` | 69 处图标 · FAIL 0 · WARN 0 · PASS |
| `check-market-data.py .` | films 28/28 · papers 7/7 · frames 10/10 · PASS |

### 3.3 产物

`bash engine-ohos/scripts/build-app-release.sh` → EXIT 0（日志 `qa_tmp/build-05924.log`），
`verify-release --submit` **PASS**（`qa_tmp/verify-05924.log`）。

| 产物 | 大小 | sha256 |
|---|---|---|
| `engine-ohos/dist/LATENT-v0.59.24-arm64-sign.hap` | 26,728,186 B | `59d4650ac6c94d34a6850532f30ab2c067e53521d95036e014f6bc18c8041878` |
| `engine-ohos/dist/LATENT-v0.59.24.app` | 15,469,620 B | `d8dfe651bc42056520b7ac3324af1a39174cab89a347b07cef1af5fb09bac5ef` |

versionCode 5924 / versionName 0.59.24；profile type=release；acls=0；**SPIR-V 45/45**；
`app/build-profile.json5` 已还原（sha256 `db0653b2…`，git 无改动）。
HAP 比 0.59.23 增加 222,212 B，与 10 张封面（约 200 KB）相符。

## 4 未做 / 待补

1. **真机（部分已验 / 部分待补）**：
   - 已验：配方页 **33 条** —— 0.59.31 真机验收时市场页标题读到「官方配方 **33** 条」
     （`qa_tmp/device-05931/01-market.json`）。
   - 待补：10 条新配方首进市场各出现一次 `reason=rendered`、原有 23 条为 `disk-hit`
     （未改 `CACHE_VERSION`，缓存键仍 v4）。这条要看预设缩略图服务的日志，本轮没采。
2. 未提交 git。
3. 封面采样仍用 `rawfile/sample/default_scene.jpg`（雪山冰川），与其余 23 条一致；
   「冷白皮」的肤色效果需在真实人像上复核，封面只能表达冷调方向。

## 5 协作

- 版本号：0.59.24 由本会话收口；`spektralab-oh-31` 在 0.59.23 出包后明确交接
  `app.json5` / `changelog.ets` 写权，`spektralab-oh-bd` 预定 0.59.25，无冲突。
- 未触碰 `S2Editor.ets`（31 持有）、`EditorVM.ets`、`PrintSlider.ets`、主题 / 市场页面。
- 本报告落盘后，工作区 `app.json5` / `changelog.ets` 已被下一轮改为 **0.59.25**
  （导入内存预算 + 说明页图标），本版 0.59.24 的产物、哈希与门禁结论不受影响；
  0.59.25 的收口不在本报告范围。
