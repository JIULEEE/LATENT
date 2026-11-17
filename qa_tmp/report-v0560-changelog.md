# report-v0560-changelog（关于 › 版本更新记录）

> 来源：版本更新记录代理的交付内容，由主会话核实现、复跑门禁、重打正式包后落盘（子代理环境不允许写 .md）。
> 版本 **5600 / 0.56.0**，追加在 v0.56.0 收口之后；只动 App 层，引擎未重编。
> 用户需求：「关于里面加一个版本更新记录」「点击具体的版本后才展示更新的内容」。

## 现象 / 目标

- 关于页只有版本号，用户看不到每一版改了什么。
- 列表默认信息密度要低：只显示版本号与日期；点某一版后才展开该版条目，再点收起。

## 改法

| 文件 | 内容 |
|---|---|
| `model/changelog.ets`（新增，80 行） | `ReleaseNote { version, date, current, items[] }` + `RELEASE_NOTES`（0.56.0 当前版 / 0.55.0 / 0.54.2 / 0.53.0 / 0.52.2）；纯数据，不 import UI / 系统能力 |
| `pages/VersionLogPage.ets`（新增，183 行） | `@Local expandedVersion: string = ''`；`toggleVersion()` 用 `animateTo({ duration: 250, curve: pageCurve() })` 切换；条目区 `if (expandedVersion === note.version)` + `.transition(TransitionEffect.OPACITY.animation({ duration: 250, curve: pageCurve() }))`；行头 44vp 热区；chevron 包 16×16 `Stack`；`pageTransition()` 250ms 纯淡入淡出；顶栏 `glassTitleBar('版本更新记录','每一版改了什么')` |
| `pages/AboutPage.ets` | 版本卡内新增「版本更新记录」一行（44vp，右侧 chevron 在 16×16 `Stack`），`router.pushUrl({ url: 'pages/VersionLogPage' })` |
| `resources/base/profile/main_pages.json` | 注册 `pages/VersionLogPage` |
| `tests/arkts/changelog.test.mjs`（新增） | 77 项断言，已接入 `run.sh` |

- 折叠语义：一次只展开一版（`expandedVersion` 是单值，点另一版自动收起前一版）；当前版带「当前版本」`Pill`。
- 动效只改透明度，无 `translate` / `offset`；与 AGENTS §1.4 一致。

## 门禁（最终工作区，主会话复跑）

| 门禁 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | exit 0；`changelog` **77 项通过 / 0 失败**，其余套件 `0 failed` |
| `python engine-ohos/scripts/check-ui-compliance.py` | **69 处图标，FAIL 0 / WARN 0，RESULT: PASS**（`VersionLogPage` 已挂 `pageTransition`） |
| `python engine-ohos/scripts/check-fr-table.py` | 218 个引用，问题 0（新增 FR-193） |
| `python engine-ohos/scripts/check-invisibles.py .` | exit 0 |
| `VersionLogPage.ets` 新增 `#hex` / `rgba(` / `fontSize(数字)` / `BlurStyle.` / `.shadow(` | 0 |
| `grep -cE "#[0-9A-Fa-f]{6}\|rgba\(" pages/S2Editor.ets` | 75（未变，只减不增） |
| arm64 `build-app-release.sh` | BUILD SUCCESSFUL；`verify-release --submit` **RESULT: PASS** |

## 产物（最终正式包）

| 文件 | 大小 | sha256 |
|---|---|---|
| `engine-ohos/dist/LATENT-v0.56.0-arm64-sign.hap` | 26,024,170 B | `b96313f63321dcc2fcd3b4bfcba22db0babbdfbbaa963b57cece66de6a130a05` |
| `engine-ohos/dist/LATENT-v0.56.0.app` | 14,895,988 B | `095eb0fb79702a2b2fa532840f19fb2769b784a5cc8623b36b9f663324cc1402` |

- 主会话拆包核对：`module.json` 为 `5600 / 0.56.0 / debug false`；`main_pages.json` 含 `pages/VersionLogPage`；`ets/modules.abc` 含 `expandedVersion` / `VersionLogPage` / `版本更新记录`；`.spv` **45/45** 与 `build-verify/arm64` 一致。
- 上一份同版本包（不含版本更新记录）移入 `engine-ohos/dist/archive-0.56.0-pre-changelog-20261113-1539/`，未删除。

## 文档同步

- `doc/00-项目总览与路线图.md`：v0.56.0 版本行追加 ⑩ 版本更新记录；产物大小 / sha256 前缀更新为 `b96313f6…` / `095eb0fb…`；图标检查 66 → 69。
- `doc/05-开发文档/160-v0.56.0-边框与稳定性修复.md`：交付物表换最终哈希；§5 门禁、§6 改动文件同步；新增 **§9 版本更新记录**。
- `doc/05-开发文档/45-FR实现对照表.md`：新增 **FR-193**。
- `design/20-v0.56.0-差异说明.md`：新增 **§4 新增页面：版本更新记录**（入口 / 默认态 / 展开态 / 顶栏 / 转场 / 字面量核对）。

## 仍未覆盖

- 真机未验：入口行 bounds、点按展开 / 收起、一次只展一版、chevron 实际宽高（需 `uitest dumpLayout`）、250ms 转场实测。
- 本轮未安装到手机；用户自测时按下方清单执行。

## 真机自测清单

1. 设置 › 关于 › 点「版本更新记录」→ 页面 250ms 淡入，顶栏标题不被挖孔压住。
2. 首屏只看到 `v0.56.0` + 「当前版本」+ 日期，以及下面几版的版本号与日期，**没有**条目正文。
3. 点 `v0.56.0` → 条目展开；点 `v0.55.0` → 0.56.0 收起、0.55.0 展开（同一时间只有一版展开）。
4. 再点已展开的版本 → 收起，列表回到只显示版本号与日期。
5. 返回关于页正常，无残留黑幕 / 闪烁。
