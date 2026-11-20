# report · 0.59.35 —— 无胶片下锁掉「耦合 / 耦合量 / 画幅」

- 日期：2026-11-20
- 版本：`0.59.35 / 5935`
- 来源：用户 2026-11-20 真机全参数巡检后确认「按 A 做」（见 `report-0.59.34-fr206-rollback.md §4.5`）

## 1. 现象

0.59.34 回退 FR-206 方案 A 后，无胶片（新建项目默认）下 24 项参数里 21 项正常，三项拖了完全没反应：

| 参数 | 改前 RMSE（等满 13 s） |
|---|---:|
| 光学 › 耦合 开→关 | 0.00 |
| 光学 › 耦合量 1.0→1.5× | 0.00 |
| 光学 › 画幅 135→4×5 | 0.68 |

## 2. 根因（引擎按设计旁路，不是回退缺陷）

- `pipeline.cpp:2418` `film_couplers()`：`if (params_.io.film_bypass) { out = in; return true; }`
- `pipeline.cpp:2432` `grain_demand()`：同上，颗粒整段跳过
- `画幅`（`camera.film_format_mm`）唯一去处是 `pixel_size_um_` → 只喂 `node_grain`；
  且边框打开时被 `overscan_gate_long_mm()` 取代（`pipeline.cpp:122 / 2616`），所以开边框也无效
- `film_bypass` 就是「胶片 = 无」，即新建项目默认态

结论：这三项是胶片自身的物理量，无胶片下没有作用对象；要它们生效等于重新启用胶片链，即 0.59.26 方案 A 的错误。

## 3. 改法

沿用 v0.47 对 颗粒/光晕 的既有判据：灰显 + 点击 toast「需要选择胶片」，不新增文案/色值。

`app/entry/src/main/ets/pages/S2Editor.ets`：

| 位置 | 内容 |
|---|---|
| `:6712-6715` | `shootChipLocked(key)`：`vm.noFilm` 且 key ∈ {`CHIP_COUPLERS`, `CHIP_COUPLERS_AMOUNT`, `CHIP_FORMAT`} |
| `:6718-6724` | `shootFirstUsableChipOf(index)`：类别内第一颗未锁 chip，全锁返回 `''` |
| `:6731-6733` | `shootPillLocked(kind, label)`：仅 `kind===3 && activeTab===2` 生效，供 `@Builder` 内部现场读 |
| `:4903-4907` | `pickChip()`：锁定时 toast 并 return，发生在 `deckChip` 赋值之前 |
| `:7004-7011` | `pillChip()`：锁定项 `opacity 0.35`，点击只 toast、不调 `onTap()` |
| `:6747` | `pickShootCat()` 默认落点改用 usable-first（光学第一项正是「耦合」） |
| `:2045` | 切到前期页签的初值同样 usable-first |
| `:5185-5193` | `normalizeDeckChip()`：停在锁定 chip 时挪到第一颗可用项，全锁退回类别名 |
| `:2227-2228` | `onFilmChanged()`：切到「无」后跑一次 normalize |

版本/文档：`app.json5` 5934→5935 / 0.59.34→0.59.35；`model/changelog.ets` 新增 0.59.35；
`doc/05-开发文档/120` 新增 §8；`doc/05-开发文档/152` 第 6 条补记；`doc/00` 版本行；
`45-FR实现对照表.md` FR-206 行补说明 + 新增 `pages/S2Editor.ets#shootChipLocked` token。

`shootCatLocked()`、印相/调色/材料逻辑均未改动。

## 4. 验收数值

### 4.1 门禁（主会话独立复跑）

| 命令 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | **RC=0**；6 套 44+176+454+49+70+14 = **807 项通过，0 失败** |
| `python engine-ohos/scripts/check-invisibles.py .` | RC=0 |
| `python engine-ohos/scripts/check-fr-table.py` | **802 个引用，问题 0 个**（新增 `#shootChipLocked` 后 801→802） |
| `python engine-ohos/scripts/check-ui-compliance.py .` | **69 处图标 · FAIL 0 · WARN 0 · PASS**；12 组徽标环 2.030–3.047 |
| `grep -cE "#[0-9A-Fa-f]{6}\|rgba\(" pages/S2Editor.ets` | **18 → 18** |

### 4.2 构建

`build-hap.sh --app` 首次被**版本一致性门禁**拦下：代理先写 `app.json5`（22:59:46）、后写
`changelog.ets`（23:00:01），mtime 顺序反了 → 误报「改了代码没改版本号」。
确认 `versionCode=5935 / versionName=0.59.35` 后 `touch app/AppScope/app.json5` 重跑：

- hvigor `BUILD SUCCESSFUL`，`verify-app` PASS，profile 白名单含本机 `491D…`
- 调试签名 HAP：`dist/LATENT-v0.59.35-arm64-sign.hap` 30,366,590 B，sha256 前缀 `8a421490`；
  unsigned 30,245,437 B `f1f57372`；HAP 内 `.spv` 45/45；`liblatent.so` 1,338,832 B
- `app/build-profile.json5` 构建后无残留（`git diff` 为空）

调试包装完后 `dist/` 的 `-sign.hap` 已被 debug 签名覆盖，按惯例重跑 `build-app-release.sh`
（EXIT=0 / `RESULT: PASS`，含 `verify-release <hap> --submit` 全项：SPIR-V、profile `type=release`、
签名链可验、材料封面 28/28 · 7/7 · 10、rawfile 引用 0 缺失、FR 表可解析、UI 合规 PASS）：

| 文件 | 大小 (B) | sha256 |
|---|---:|---|
| `LATENT-v0.59.35-arm64-sign.hap` | 26,757,662 | `1174fecda649a874b2073ce1c0e078f103fe816a75e4d1bbd7b95d1d21f17ea5` |
| `LATENT-v0.59.35.app` | 15,485,011 | `2da9e9db40e5c97644e417e8aa2936893b87eb81ddf02d75efab3393ad6c7b21` |

（`-unsigned.hap` 30,245,437 B 为 23:03 那次 hvigor 产物，与签名包同源，未被 release 脚本重写。）

### 4.3 真机（`2NP0224A10015764`，debug 包，`hdc install -r` 覆盖，未卸载）

| 步骤 | dumpLayout 实测 |
|---|---|
| 新增工程默认态（胶片=无）→ 前期 | 类别行 `曝光/颗粒/光晕/高光阴影/光学/局部`；默认 chip `曝光补偿` |
| 点「光学」 | **默认落在「镜头虚化」**（不是被锁的「耦合」） |
| 光学 chip 行 `opacity` | `耦合 0.350000`、`耦合量 0.350000`、`画幅 0.350000`；`镜头虚化 / 测光 / 扫描光圈 1.000000` |
| 点「画幅」 | 标题仍为「镜头虚化」；截图 `s3` 中可见 toast「需要选择胶片」 |
| 材料 › 选 `Portra 400` 后回光学 | 三枚 chip **全部 1.000000**，默认落「耦合」（类别第一项，属性已解除锁定） |
| 材料 › 切回「无」后回前期 | 落 `曝光补偿`（页签切换复位路径） |

截图/布局落盘：`qa_tmp/05935-device/`（`d1`–`d9` dump，`s1` 首页 / `s2` 光学锁定态 / `s3` toast）。

## 5. 未做 / 待补

1. **release 包性能未测**：debug 包单帧 10–14 s，8 s 看门狗会稳定误报「显影超时，已解锁」
   （`EditorVM#armWatchdog`）。下轮用 release 包复测后再定阈值/文案。
2. **`closeCompose()`（`S2Editor.ets:3222-3225`）**：关闭构图后无条件停在「颗粒」类别，
   无胶片下会进入类别锁、但不走 `pickChip` 判断。属既有路径，本轮未改，待真机确认是否需要处理。
3. `高光收容 / 阴影提升 / 滚降` 只在「宽容度」打开后参与，且 3.5 档 RMSE 仅 0.90，属设计内弱参数，未动。
4. 三枚 chip 的 toast 文案与热区无法由 dumpLayout 直接断言，已用截图 `s3` + 标题未变作为证据。
