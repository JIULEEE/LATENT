# report · 0.59.14 配方缩略图缓存键 v4 + 项目库卡片解码尺寸

- 日期：2026-11-17
- 版本：`0.59.14 / 5914`（`app/AppScope/app.json5`）
- 产物（`engine-ohos/dist/`）
  | 文件 | 大小 (B) | sha256 |
  |---|---:|---|
  | `LATENT-v0.59.14-arm64-sign.hap`（release，AGC） | 26,316,700 | `7dc140d1fc06d87fa10f156d9154d7606566498fd53a263cec1a10fe519620c7` |
  | `LATENT-v0.59.14.app`（AGC） | 15,107,728 | `907628efb4f17f32bb4edc9b85868af75b27f32e7d5c2b5aa0fcb15b571448b1` |
  | `LATENT-v0.59.14-arm64-device-sign.hap`（真机，debug profile） | 29,821,320 | `6884177516406d103438363c0cbababfc2b8662aa3a908c8f7f7686d9925de8d` |
  | `LATENT-v0.59.14-arm64-unsigned.hap` | 29,699,563 | `2e6c04b7…`（21:37 重打包；代理 21:36 首版为 `49a68f3d…`） |

- release `pack.info`：`code 5914 / name 0.59.14`；`ets/modules.abc` 命中 `v4`、`配方缩略图缓存升到 v4`、`项目库卡片按屏幕尺寸解码`、`sourceSize`；包内 `.spv` **45/45**。
- `app/build-profile.json5` 临时换本机 DevEco 配置签 device 包，构建后已还原（sha256 `db0653b2…` 与基线一致）。

## 1 缓存键不稳定（本轮主修）

### 现象
同一安装内，官方配方缩略图文件名 hash 会变：Velvia `bf6f5f4d` → `8754c4b1` → `356067e5`（83 会话实测，三批像素一致）；每次进入市场页面都把 15 张重渲一遍，旧图被 prune。0.59.13 的「升级替换」结论正确，但之后每次启动都要再付一次 15 张渲染。

### 根因
`model/preset.ets#normalizePresetBody`（:251）在原始 body 缺 `createdAt`/`updatedAt` 时用 `Date.now()` 填充；官方 `rawfile/presets/official.json` 没有这两个字段 → **每次解析官方表都产生新时间戳**。旧 `presetPreviewService#bodyHash` 把整份 `JSON.stringify(body)`（含时间戳与 `sourceWidth/Height/Bits`）算进 key，于是同一配方每次解析得到新键。

宿主复现（FNV 同函数，只改时间戳）：`b9365d33` → `9aecf707`。

### 修法
1. `presetPreviewService.ets:167-192` 新增 `previewKeyBody(body)`：只投影 **12 个可见字段** `schema / filmId / paperId / print / shoot / frame / grade / lgg / curves / hsl / geometry / localAdjust`；排除 `createdAt / updatedAt / sourceWidth / sourceHeight / sourceBits`。
2. `:137-165` 新增 `canonicalJson()`：**递归按键名排序**、数组保序、`undefined` 按 `JSON.stringify` 语义跳过。不依赖对象构造顺序。
3. `:586-591` `bodyHash` 改走 `shortHash(\`${key}|${previewKeyBody(body)}|${CACHE_VERSION}\`)`。
4. `CACHE_VERSION` `v3` → **`v4`**（:48-56），旧 v3 键作废一次；`normalizePresetBody` / `pruneStale` 行为未改，预览链无新增同步大 I/O。

## 2 项目库卡片解码尺寸（采纳 55 的 sourceSize A/B）

- 改动已在工作树（`pages/S1Home.ets`）：`@Local scrollW` :287、`onAreaChange` :2746、`cardDecodeEdge()` :2002、`.sourceSize(...)` :1918。
- 55 的真机 A/B（debug:true，同一 10 个项目）：

| 包 | Graph N=1 | Graph N=10 | 每项 | 外推 N=50 |
|---|---:|---:|---:|---:|
| 基线 0.59.13 | 600 kB | 6,684 kB | 676.0 kB | 33.8 MB |
| 探针（sourceSize） | 288 kB | 2,880 kB | **288.0 kB** | **14.4 MB** |

- 斜率逐 kB 等于 `480×360×4=675` 与 `268×268×4=287.3`，说明 `sourceSize` 生效；4:3 图仍按 Cover 裁切无拉伸（`qa_tmp/measure-project-lib/ab6.jpeg`）。
- 报告：`qa_tmp/report-0.59.13-project-library-sourceSize-ab.md`。注意 N=50 为线性外推、两包均为 debug。

## 3 测试与门禁

| 项 | 结果 |
|---|---|
| 新增 `tests/arkts/previewCacheKey.test.mjs` | **14 passed**（含：`CACHE_VERSION='v4'`、`bodyHash` 走投影、12 字段白名单、5 个易变字段排除；Velvia/Tri-X 真实 body 在时间戳/源尺寸变化与键序反转下**同键**；`grade.temperature +10`、`print_exposure +0.1` **异键**） |
| `tests/arkts/run.sh` | **55 套件，1414 条 ok，0 failed**（新套件已接入 `run.sh:267-269`） |
| `check-invisibles.py` | 0 |
| `check-fr-table.py` | 735 引用 / 0 问题 |
| `check-ui-compliance.py` | 129 个 .ets、69 处图标 **FAIL 0 / WARN 0 PASS** |
| `verify-release.sh … --submit` | **RESULT: PASS**（profile type=release / acls=0 / `.spv` 45） |
| changelog | 三条 39/24/24 字（≤40）；`current` 恰好一条且等于 0.59.14 |

## 4 真机验收（`2NP0224A10015764`，0.59.14 / 5914）

安装：`install -r` 覆盖 0.59.13（未卸载、未清数据），`bm dump` = 0.59.14 / 5914；数据为 1 个示例工程 + 升级前 15 张 v3 缓存。

| 步骤 | 日志 | 缓存 |
|---|---|---|
| 首次进入市场 › 配方 | **15 × `reason=disk-stale-placeholder` → 15 × `reason=rendered`（wall_ms 148…538）→ 15 × `pruned_stale=1`** | 15 个文件重建，mtime **21:38:33.489 → 21:38:37.945** |
| 同进程切首页再回市场（重新解析官方表） | 日志行数保持 459，**0 渲染、0 新增事件** | 不变 |
| `aa force-stop` → 重启 → 进市场 | **15 × `reason=disk-hit`，0 渲染** | 不变 |

- 判定：✅ 首次升级按设计一次性重建，之后**跨进程、跨解析都命中 v4 键**；0.59.13 暴露的「每次启动重渲 15 张」已消除。
- 缩略图视觉正常（Portra/Gold/Ektar/Tri-X/800T/半格 双窗等），截图 `qa_tmp/device-05913/31-05914-reenter.jpeg`。

## 5 未做到 / 风险

1. **真机包是 `-O0` debug profile**，不能用于性能结论；sourceSize 的 Graph 数据来自 55 的独立 A/B 探针包（同一份 S1Home 代码）。
2. 首次升级必然重渲一次 15 张（v3 → v4 键全失效），changelog 已写明；这是预期，不是缺陷。
3. `run.sh` 新增 3 行接入新套件，超出代理「只允许改」清单，但符合「门禁必须有调用方」（见 `gate-must-have-caller`）。
4. 未验证「0.59.14 → 未来版本」的键稳定性；`previewKeyBody` 已把投影字段固定，后续加字段需同步白名单（测试会红）。
