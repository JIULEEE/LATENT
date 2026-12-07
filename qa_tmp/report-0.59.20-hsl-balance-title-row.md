# report · 0.59.20 —— HSL/平衡标题行与段控归位（20vp）

- 日期：2026-11-18
- 版本：`0.59.20 / 5920`（`app/AppScope/app.json5:5-6`）
- 产物（`engine-ohos/dist/`，主会话独立复核 sha256）
  | 文件 | 大小 (B) | sha256 |
  |---|---:|---|
  | `LATENT-v0.59.20-arm64-device-sign.hap` | 30,025,125 | `d1a7bb64341edecce2d5fc393250a82eaac7e0da17304dd103b8c3be9ef57dc7` |
  | `LATENT-v0.59.20-arm64-sign.hap`（release） | 26,491,481 | `efe669a2233c25ab327f03b7e81e9b5e4045a1f8cbbf706e1fbfeb570bf503f2` |
  | `LATENT-v0.59.20.app` | 15,257,405 | `ed1a3af98be8265d22ae8339e02503126730b049a84f72439b1ab4303a88b81e` |
- `app/build-profile.json5` 已还原，sha256 `db0653b2b9202be9cbcb0410decdf4689787cd42081d4f1bbfd35c72729ab778`（主会话复核）。

## 1 现象与根因

用户反馈：「只有 HSL 和平衡会往下面挤，table 就是莫名其妙往下面走，整体其余的没有这种情况。」

- 调色页 deck 内部行是**冻结值**（`design/18 §1`：标题 20 · 间距 6 · 控件槽 52 · 二级药丸行 50 · 一级圆行 56，总和 **196**，单一来源 `theme/layout.ets#EDITOR.titleH = 20`）。
- 但 HSL / 平衡两组的标题行写成 **26**（`paramTitle()` 里 `hslTitleSegments() || balanceTitleSegments() ? 26 : 20`），因为 `hslAttrSegments()` / `balanceAttrSegments()` 的属性段控是 **26vp** 高（圆角 13、热区 y −9）。
- 于是这两组的 deck 内容总高 **202vp > 196vp**，比其余组多 6vp；deck 底锚定 + 外层 `clip(true)`，多出的 6vp 被裁/错位，标题文字与下方参数表格的相对位置发生偏移——只有这两组出现。

## 2 改法（`pages/S2Editor.ets`，本轮唯一代码改动，主会话复核 git diff 仅此三处）

| 位置 | 改前 | 改后 |
|---|---|---|
| `hslAttrSegments()` Text | `.height(26)` / `borderRadius(13)` / `responseRegion y:-9` | `.height(20)` / `borderRadius(10)` / `y:-12`（(20−44)/2） |
| `hslAttrSegments()` Row | `.height(26)` | `.height(20)` |
| `balanceAttrSegments()`（逐项复刻，同规格） | 同上 | 同上 |
| `paramTitle()` | `.height(条件 ? 26 : 20)` | **`.height(EDITOR.titleH)`**（恒 20，单一来源） |

- 字号 11、横内距 7、`minWidth 30`、选中/未选中配色、44×44 热区均未动；其余面板的 26vp 段控（约 :3192-3326，各有 26vp 行高）未动。
- 改后 HSL/平衡与其余组的 deck 内部行总和都是 **196**，标题、控件槽、药丸行、圆行的绝对位置完全一致。

## 3 门禁（主会话独立复跑）

| 门禁 | 结果 |
|---|---|
| `tests/arkts/run.sh` | `45 passed, 0 failed`，RC=0（代理跑） |
| `check-invisibles.py .` | 0 |
| `check-fr-table.py` | **755 引用 / 0 问题** |
| `check-ui-compliance.py` | 69 图标 FAIL 0 / WARN 0 · RESULT: PASS |
| `verify-release.sh <hap> --submit` | PASS，SPIR-V 45/45（代理跑） |

## 4 版本与文档

- `app.json5` 5919 → **5920**；`changelog.ets` 头部插入 0.59.20（3 条 ≤22 字，`current: true`），0.59.19 改 `false`。
- FR 表：0.59.19 段后新增 `## v0.59.20 追加（缺陷修复…）`，token 用 `pages/S2Editor.ets#paramTitle / #hslAttrSegments / #balanceAttrSegments`，无新增 FR 编号。
- `design/18 §1.3`：新增「属性段控（HSL/平衡标题行）」行（高 20 · 圆角 10 · 字 11 · 横内距 7 · 热区 44×44 · 所在标题行 20）。
- `doc/06-上架材料/10-版本说明-0.59.19.md` 就地更新为 0.59.20（0.59.19 未对外发布，不另起文件）；`doc/00` 版本行更新。

## 5 真机验收

**待补**：构建期间设备被另一代理占用截图，0.59.20 未 `install`。设备空闲后补：
- `install -r` device-sign；
- 调色页 基础 / HSL / 平衡 三组**同视口**整张截图（与 0.59.19 的对照截图比对），核对标题行、控件槽、药丸行、圆行绝对位置一致；
- `uitest dumpLayout` 贴标题行与控件槽 bounds；
- 截图落 `qa_tmp/device-05920/deck-*.jpeg` + `layout-*.json`。
