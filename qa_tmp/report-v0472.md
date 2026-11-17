# v0.47.2 · 材料卡「!」徽标贴边 — 报告

日期：2026-11-08 · 设备：模拟器 `127.0.0.1:5555`（x86_64、mockRender、density 3.5、377×816vp）

## 1. 现象

用户原话：「这个感叹号，最好贴图片的边缘，现在还是过于往左往下了」。
截图 `paste-41c966981e94783b.png`：材料卡（无 / Portra 400 / Portra 160）右上角 18vp 圆「!」
离卡片右边、上边各有一段明显空隙，看起来浮在卡内。

## 2. 根因

`app/entry/src/main/ets/pages/S2Editor.ets:310` `BADGE_INSET = 8`（v0.35.2 为把圆从负偏移拉回图片内
而设的正偏移）。8vp 在 48–96vp 宽的卡片图上就是 1/6~1/12 的留白，用户感知为「没贴边」。

## 3. 改法（仅徽标位置，未动其它布局）

| 项 | 改前 | 改后 |
|---|---|---|
| `BADGE_INSET` | 8vp | **3vp** |
| `BADGE_SIZE` | 18vp | 18vp（不变） |
| `responseRegion` | `{x:-3,y:-3,w:24,h:24}` | `{x:-13,y:-13,w:44,h:44}` |
| 叠放 | Stack 内 `position` + `clip(true)` | 不变（正偏移，圆完整在图片区内） |

三类卡片（胶片 `#filmCards` / 边框 `#frameDeck` / 相纸 `#paperDeck`）共用 `#materialHelpBadge()`，
一处改动三处生效。`components/MaterialDetailSheet.ets` 内**没有**徽标（只有封面+文案），无需同步。

## 4. 验收（`uitest dumpLayout`，1vp = 3.5px）

| 卡片 | 图片 Stack | 徽标容器 | 尺寸 | 右边距 | 上边距 |
|---|---|---|---|---|---|
| 胶片 Portra 400 | `[441,2121][777,2422]` | `[704,2132][767,2195]` | 63×63px = 18.0×18.0vp | 10px = **2.86vp** | 11px = **3.14vp** |
| 边框（第 2 张） | `[358,2121][600,2422]` | `[526,2132][589,2195]` | 63×63px = 18.0×18.0vp | 11px = **3.14vp** | 11px = **3.14vp** |
| 相纸（第 1 张） | `[67,2121][309,2422]` | `[235,2132][298,2195]` | 63×63px = 18.0×18.0vp | 11px = **3.14vp** | 11px = **3.14vp** |

- 要求右边距 ≤4vp、上边距 ≤4vp、徽标高宽 ≥18vp → **全部满足**，三类卡片位置一致。
- 徽标完整可见（无裁切）：`clip(true)` 只在图片 Stack 上，徽标距边 3vp > 0。
- 交互：点 Portra 400 徽标中心 `(735,2163)` → 弹出「材料详情 / Kodak Portra 400」（`qa_tmp/v0472/badge.jpeg`）；
  关闭后回到胶片页签，「无」仍为选中态（橙色描边未移动）→ 点徽标未冒泡切换材料。
- 热区不吞卡片点击：点 Portra 160 卡片中部 `(1000,2350)`（徽标热区之外）→ 选中态切到 Portra 160（`switch.jpeg`），
  说明 44×44 热区没有盖住整张卡片的切换点击。
- 证据：`qa_tmp/v0472/{badge,frame,paper,film_after,switch}.jpeg`、`layout.json`、`lay_frame.json`、`lay_paper.json`、`lay_switch.json`。

## 5. 产物

| 文件 | 字节 | sha256 |
|---|---|---|
| `engine-ohos/dist/LATENT-v0.47.2-arm64-sign.hap` | 25,022,356 | `7db4c4da000eff9e3e78ab391f943b8329e6c6adf572fea48a655bc5b2aaffef` |
| `engine-ohos/dist/LATENT-v0.47.2.app` | 14,385,827 | `d3aa16c773d35cc58d8b0744a57d56164dad8750b0d2e67350132b1c19007186` |
| `engine-ohos/dist/LATENT-v0.47.2-x86_64-sign.hap`（模拟器） | 28,237,424 | `79d32225a287dff807122d075709a7bf71446827816b5e8b2de7f864dce9f8ab` |

版本：`app/AppScope/app.json5` → versionCode **4702** / versionName **0.47.2**。

## 6. 文档

- 新增 `doc/05-开发文档/121-v0.47.2-徽标贴边.md`；
- `doc/00-项目总览与路线图.md` 版本行 → v0.47.2；
- `doc/05-开发文档/45-FR实现对照表.md` 新增 FR-160；
- `doc/05-开发文档/11-真机测试清单.md` 新增 §15.40（4 条）。

## 7. 末 8 行：边距实测 + 门禁

1. 胶片 Portra 400 徽标 `[704,2132][767,2195]`：右边距 10px=2.86vp、上边距 11px=3.14vp，63×63px=18.0vp。
2. 边框卡片徽标 `[526,2132][589,2195]`：右边距 11px=3.14vp、上边距 11px=3.14vp，63×63px=18.0vp。
3. 相纸卡片徽标 `[235,2132][298,2195]`：右边距 11px=3.14vp、上边距 11px=3.14vp，63×63px=18.0vp。
4. 点击 Portra 400 徽标中心 → 材料详情弹层打开；关闭后「无」仍选中，材料未被切换。
5. `bash engine-ohos/tests/arkts/run.sh` → 全绿（83 passed / 0 failed）。
6. `check-ui-compliance.py` → 44 处图标 · FAIL 0 · WARN 0 · PASS；`check-invisibles.py` 0 问题；`check-fr-table.py` 176 引用 / 0 问题。
7. `verify-release.sh LATENT-v0.47.2-arm64-sign.hap --submit` → RESULT: PASS（release profile、证书链可验）。
8. 结论：徽标已贴图片右上角（≤4vp），热区 44×44，三类卡片一致；模拟器验收，真机观感待补。
