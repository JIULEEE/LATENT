# v0.43.0 发布收口进度报告

更新时间：2026-11-07 · 版本 0.43.0 / 4300 · 纪律：**未改功能代码**（仅文档 + FR 表 + 本报告）

## 状态总览

| # | 任务 | 状态 | 一句话 |
|---|---|---|---|
| 1 | 出邀测 `.app` | ✅ | `dist/LATENT-v0.43.0.app` 14,314,277 B / sha256 `0cd9004f…302076` / code 4300 / debug=False / Root CA G2 → DevRel CA G2 |
| 2 | 门禁全跑 | ✅ | run.sh 285 ok / 0 failed；verify-release RESULT: PASS；4 个 python 门禁全 PASS；S2Editor 5531 行、LAUNCHERS 仍 4 项 |
| 3 | 真机点验 | ⛔ 不可执行 | 真机 PIN 锁屏（未解锁）→ 随后 `hdc` 掉线 `E001005`；转模拟器完成 5 项 |
| 3b | 模拟器点验 | ✅ 4 项 + 1 缺陷 | 四页签/90°/两排 chip/15 行全过；裁切框变小但**网格与 L 手柄不跟随**（FR-111 缺陷） |
| 4 | 文档回填 | ✅ | FR-110~119（10 行）、`00-项目总览` 版本行、新建 `107-v0.43.0-发布收口.md` |

## 关键数字

- `.app`：14,314,277 B，sha256 `0cd9004f4e5d7b2ddf277cc61d7dccc533aa21d875ae8c9fea3bace934302076`；内含 `latent-default.hap` 24,880,812 B。
- arm64 交付：`LATENT-v0.43.0-arm64-sign.hap` 24,880,812 B，sha256 `9217dc68b404c07057151b9d8448e3f7cc85fcc5825be702e1762badc4cf8c55`。
- 门禁：`tests/arkts/run.sh` **285 ok / 0 failed**（geometryParams 46、cropMath 21、gradeParams 83、frameParams 30、delta+clamp 13、errorText 43、solveMath 38、colorSpace 32、printui 25、iccInject 18、paramsContract 8）。
- `check-fr-table` 151 引用 0 问题；`check-invisibles` 0 处；`check-market-data` PASS（27/7/10）；`gen-market-data --check` PASS。
- 模拟器：chip 98px(=28vp)、设置行 168px(=48vp)、白框拖动 `(56,744,1264,1549)` → `(56,744,1044,1374)`。

## 缺陷（未修，按纪律记录）

**FR-111 裁切覆盖层**：白边框跟随 `pendingCrop`，九宫格线与四角 L 手柄固定在满幅坐标。
- 证据：拖动右下角后白框变 `(56,744,1044,1374)`，网格仍 `(459,744,462,1549)` / `(56,1012,1264,1015)` / `(861,744,864,1549)` / `(56,1281,1264,1284)`，L 手柄仍 `(56,744,133,821)` 等四角。
- 根因：`app/entry/src/main/ets/components/CropOverlay.ets:130-142`，`ForEach(GRID_STEPS)` 与 `cornerL()` 的 `.position` 未随 `crop` 重算（ForEach 复用节点不重跑 item generator；同源坑见 FR-113 chip 的 `pillOn()` 修法）。
- 影响：邀测包里裁切交互「边框在动、辅助线不动」，属观感问题，不影响提交结果（`composeCrop()` 用的是数值）。

## 未验证

真机 5 项（锁屏 + 掉线）、45MP 时延、仪器级描边对比度、调色第二排横滑手感、说明页「!」弹层手感。复现步骤见 `doc/05-开发文档/107-v0.43.0-发布收口.md` §5。

## 产物

- `qa_tmp/v0430/gates-final.txt`（门禁原文）、`qa_tmp/v0430/fr-append.md`（追加块原文）、`qa_tmp/v0430/emu-*.jpeg`（模拟器 5 项）、`qa_tmp/v0430/lock0430.jpeg`（真机锁屏）、`qa_tmp/build-app-v0430.log`。
- 文档：`doc/05-开发文档/45-FR实现对照表.md`（+10 行 / 151 引用）、`doc/00-项目总览与路线图.md`（版本行 + 邀测包指纹）、`doc/05-开发文档/107-v0.43.0-发布收口.md`（新建）。
